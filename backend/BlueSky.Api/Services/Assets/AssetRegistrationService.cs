using System.Text.RegularExpressions;
using BlueSky.Api.Contracts.Assets;
using BlueSky.Api.Data;
using BlueSky.Api.Domain.Assets;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace BlueSky.Api.Services.Assets;

/// <summary>
/// Registers an asset for a building after checking the acting user's active
/// building-administrator assignment. The caller must supply the user ID
/// resolved from a validated authentication identity, never from request data.
/// </summary>
public sealed class AssetRegistrationService(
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

    public async Task<AssetRegistrationResult> RegisterAsync(
        Guid buildingId,
        Guid actingUserId,
        CreateAssetRequest request,
        CancellationToken cancellationToken)
    {
        if (buildingId == Guid.Empty || actingUserId == Guid.Empty)
        {
            return AssetRegistrationResult.Failure(
                "invalid_request",
                "Building and acting user identifiers are required.");
        }

        var assetCode = request.AssetCode?.Trim();
        if (string.IsNullOrEmpty(assetCode) ||
            assetCode.Length > 50 ||
            !AssetCodePattern.IsMatch(assetCode))
        {
            return AssetRegistrationResult.Failure(
                "invalid_asset_code",
                "AssetCode must be 1-50 English letters or digits, with optional single hyphens between groups.");
        }

        var name = request.Name?.Trim();
        if (string.IsNullOrWhiteSpace(name) || name.Length > 150)
        {
            return AssetRegistrationResult.Failure(
                "invalid_asset_name",
                "Name is required and must not exceed 150 characters.");
        }

        var assetType = request.AssetType?.Trim();
        if (string.IsNullOrEmpty(assetType) || !AssetTypes.Contains(assetType))
        {
            return AssetRegistrationResult.Failure(
                "invalid_asset_type",
                "AssetType must be General, ParkingSpace, or StorageUnit.");
        }

        var category = request.Category?.Trim();
        if (string.IsNullOrEmpty(category) || !Categories.Contains(category))
        {
            return AssetRegistrationResult.Failure(
                "invalid_asset_category",
                "Category is not a supported asset category.");
        }

        var status = string.IsNullOrWhiteSpace(request.Status)
            ? "Active"
            : request.Status.Trim();

        if (!Statuses.Contains(status))
        {
            return AssetRegistrationResult.Failure(
                "invalid_asset_status",
                "Status is not a supported asset status.");
        }

        // PostgreSQL timestamptz stores microsecond precision (10 .NET ticks).
        // Normalize once so the API response matches the persisted timestamp exactly.
        var utcNow = timeProvider.GetUtcNow();
        var now = new DateTimeOffset(
            utcNow.Ticks - utcNow.Ticks % 10,
            TimeSpan.Zero);

        // Keep the authorization decision stable until this registration commits.
        // Reuse an ambient transaction when the caller or integration test owns it.
        var ownsTransaction = dbContext.Database.CurrentTransaction is null;
        var transaction = dbContext.Database.CurrentTransaction
            ?? await dbContext.Database.BeginTransactionAsync(cancellationToken);
        await using var ownedTransaction = ownsTransaction ? transaction : null;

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
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);

            return AssetRegistrationResult.Failure(
                "forbidden",
                "The acting user is not an active administrator of this building.");
        }

        var buildingExists = await dbContext.Buildings
            .AsNoTracking()
            .AnyAsync(building => building.Id == buildingId, cancellationToken);

        if (!buildingExists)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);

            return AssetRegistrationResult.Failure(
                "building_not_found",
                "The requested building does not exist.");
        }

        var asset = new Asset
        {
            BuildingId = buildingId,
            AssetCode = assetCode,
            NormalizedAssetCode = assetCode.ToUpperInvariant(),
            Name = name,
            AssetType = assetType,
            Category = category,
            Description = string.IsNullOrWhiteSpace(request.Description)
                ? null
                : request.Description.Trim(),
            Status = status,
            CreatedAt = now,
            UpdatedAt = now
        };

        dbContext.Assets.Add(asset);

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
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);

            return AssetRegistrationResult.Failure(
                "duplicate_asset_code",
                "This AssetCode is already used in the building.");
        }

        return AssetRegistrationResult.Success(new AssetResponse(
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
}
