using System.Text.RegularExpressions;
using BlueSky.Api.Contracts.Assets;
using BlueSky.Api.Data;
using BlueSky.Api.Domain.Assets;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace BlueSky.Api.Services.Assets;

/// <summary>
/// Updates mutable fields and lifecycle status for an asset after checking
/// the acting user's effective Building Administrator assignment.
/// The four BR-168 statuses are all accepted; no additional transition graph
/// has been approved. Asset type cannot be changed after assignment history
/// exists.
/// </summary>
public sealed class AssetUpdateService(
    BlueSkyDbContext dbContext,
    TimeProvider timeProvider)
{
    private static readonly Regex AssetCodePattern = new(
        "^[A-Za-z0-9]+(-[A-Za-z0-9]+)*$",
        RegexOptions.CultureInvariant | RegexOptions.Compiled);

    private static readonly HashSet<string> AssetTypes =
        new(StringComparer.Ordinal)
        {
            "General",
            "ParkingSpace",
            "StorageUnit"
        };

    private static readonly HashSet<string> Categories =
        new(StringComparer.Ordinal)
        {
            "Infrastructure",
            "Safety",
            "Electrical",
            "Mechanical",
            "IT",
            "Furniture",
            "Appliance",
            "Other"
        };

    private static readonly HashSet<string> Statuses =
        new(StringComparer.Ordinal)
        {
            "Active",
            "UnderMaintenance",
            "Inactive",
            "Retired"
        };

    public async Task<AssetUpdateResult> UpdateAsync(
        Guid buildingId,
        Guid assetId,
        Guid actingUserId,
        UpdateAssetRequest request,
        CancellationToken cancellationToken)
    {
        if (buildingId == Guid.Empty ||
            assetId == Guid.Empty ||
            actingUserId == Guid.Empty)
        {
            return AssetUpdateResult.Failure(
                "invalid_request",
                "Building, asset, and acting user identifiers are required.");
        }

        var assetCode = request.AssetCode?.Trim();
        if (string.IsNullOrEmpty(assetCode) ||
            assetCode.Length > 50 ||
            !AssetCodePattern.IsMatch(assetCode))
        {
            return AssetUpdateResult.Failure(
                "invalid_asset_code",
                "AssetCode must be 1-50 English letters or digits, with optional single hyphens between groups.");
        }

        var name = request.Name?.Trim();
        if (string.IsNullOrWhiteSpace(name) || name.Length > 150)
        {
            return AssetUpdateResult.Failure(
                "invalid_asset_name",
                "Name is required and must not exceed 150 characters.");
        }

        var assetType = request.AssetType?.Trim();
        if (string.IsNullOrEmpty(assetType) || !AssetTypes.Contains(assetType))
        {
            return AssetUpdateResult.Failure(
                "invalid_asset_type",
                "AssetType must be General, ParkingSpace, or StorageUnit.");
        }

        var category = request.Category?.Trim();
        if (string.IsNullOrEmpty(category) || !Categories.Contains(category))
        {
            return AssetUpdateResult.Failure(
                "invalid_asset_category",
                "Category is not a supported asset category.");
        }

        var status = request.Status?.Trim();
        if (string.IsNullOrEmpty(status) || !Statuses.Contains(status))
        {
            return AssetUpdateResult.Failure(
                "invalid_asset_status",
                "Status must be Active, UnderMaintenance, Inactive, or Retired.");
        }

        // PostgreSQL timestamptz stores microsecond precision (10 .NET ticks).
        var utcNow = timeProvider.GetUtcNow();
        var now = new DateTimeOffset(
            utcNow.Ticks - utcNow.Ticks % 10,
            TimeSpan.Zero);

        var ownsTransaction = dbContext.Database.CurrentTransaction is null;
        var transaction = dbContext.Database.CurrentTransaction
            ?? await dbContext.Database.BeginTransactionAsync(cancellationToken);
        await using var ownedTransaction = ownsTransaction ? transaction : null;

        var buildingExists = await dbContext.Buildings
            .AsNoTracking()
            .AnyAsync(building => building.Id == buildingId, cancellationToken);

        if (!buildingExists)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetUpdateResult.Failure(
                "building_not_found",
                "The requested building does not exist.");
        }

        var activeAssignment = await dbContext.BuildingAdminAssignments
            .FromSqlInterpolated($"""
                SELECT *
                FROM public.building_admin_assignments
                WHERE building_id = {buildingId}
                  AND user_id = {actingUserId}
                  AND effective_from <= {now}
                  AND (effective_to IS NULL OR effective_to > {now})
                FOR SHARE
                """)
            .AsNoTracking()
            .SingleOrDefaultAsync(cancellationToken);

        if (activeAssignment is null)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetUpdateResult.Failure(
                "forbidden",
                "The acting user is not an active administrator of this building.");
        }

        // Scope by both IDs and lock the row so concurrent updates serialize.
        var asset = await dbContext.Assets
            .FromSqlInterpolated($"""
                SELECT *
                FROM public.assets
                WHERE id = {assetId}
                  AND building_id = {buildingId}
                FOR UPDATE
                """)
            .SingleOrDefaultAsync(cancellationToken);

        if (asset is null)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetUpdateResult.Failure(
                "asset_not_found",
                "The asset does not exist in the requested building.");
        }

        if (!string.Equals(asset.AssetType, assetType, StringComparison.Ordinal))
        {
            var hasParkingHistory = await dbContext.ContractParkingAssignments
                .AsNoTracking()
                .AnyAsync(item => item.ParkingSpaceId == assetId, cancellationToken);

            var hasStorageHistory = await dbContext.ContractStorageAssignments
                .AsNoTracking()
                .AnyAsync(item => item.StorageUnitId == assetId, cancellationToken);

            if (hasParkingHistory || hasStorageHistory)
            {
                await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
                return AssetUpdateResult.Failure(
                    "asset_type_in_use",
                    "AssetType cannot be changed after the asset has assignment history.");
            }
        }

        var previousStatus = asset.Status;
        var statusChanged = !string.Equals(
            previousStatus,
            status,
            StringComparison.Ordinal);

        asset.AssetCode = assetCode;
        asset.NormalizedAssetCode = assetCode.ToUpperInvariant();
        asset.Name = name;
        asset.AssetType = assetType;
        asset.Category = category;
        asset.Description = string.IsNullOrWhiteSpace(request.Description)
            ? null
            : request.Description.Trim();
        asset.Status = status;
        asset.UpdatedAt = now;

        if (statusChanged)
        {
            // Persist the status event in the same transaction as the asset
            // update. Re-submitting the current status does not add noise.
            dbContext.AssetStatusHistory.Add(new AssetStatusHistory
            {
                BuildingId = buildingId,
                AssetId = assetId,
                PreviousStatus = previousStatus,
                NewStatus = status,
                ChangedByUserId = actingUserId,
                ChangedAt = now
            });
        }

        try
        {
            await dbContext.SaveChangesAsync(cancellationToken);

            if (ownsTransaction)
                await transaction.CommitAsync(cancellationToken);
        }
        catch (DbUpdateException exception)
            when (exception.GetBaseException() is PostgresException postgresException &&
                  postgresException.SqlState == PostgresErrorCodes.UniqueViolation &&
                  postgresException.ConstraintName ==
                  "uq_assets_building_normalized_asset_code")
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetUpdateResult.Failure(
                "duplicate_asset_code",
                "This AssetCode is already used in the building.");
        }
        catch (DbUpdateException exception)
            when (exception.GetBaseException() is PostgresException postgresException &&
                  postgresException.SqlState == "23514")
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetUpdateResult.Failure(
                "asset_type_in_use",
                "The asset type cannot be changed while assignment history exists.");
        }

        return AssetUpdateResult.Success(new AssetResponse(
            asset.Id,
            asset.BuildingId,
            asset.AssetCode,
            asset.Name,
            asset.AssetType,
            asset.Category,
            asset.Description,
            asset.Status,
            asset.CreatedAt,
            asset.UpdatedAt));
    }

    private static async Task RollbackIfOwnedAsync(
        bool ownsTransaction,
        Microsoft.EntityFrameworkCore.Storage.IDbContextTransaction transaction,
        CancellationToken cancellationToken)
    {
        if (ownsTransaction)
            await transaction.RollbackAsync(cancellationToken);
    }
}
