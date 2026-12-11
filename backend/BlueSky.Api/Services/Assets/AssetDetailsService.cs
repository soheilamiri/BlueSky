using BlueSky.Api.Contracts.Assets;
using BlueSky.Api.Data;
using Microsoft.EntityFrameworkCore;

namespace BlueSky.Api.Services.Assets;

/// <summary>
/// Retrieves one asset within the requested building after verifying the
/// acting user's currently effective Building Administrator assignment.
/// The acting user ID must come from a validated authentication identity.
/// </summary>
public sealed class AssetDetailsService(
    BlueSkyDbContext dbContext,
    TimeProvider timeProvider)
{
    public async Task<AssetDetailsResult> GetAsync(
        Guid buildingId,
        Guid assetId,
        Guid actingUserId,
        CancellationToken cancellationToken)
    {
        if (buildingId == Guid.Empty ||
            assetId == Guid.Empty ||
            actingUserId == Guid.Empty)
        {
            return AssetDetailsResult.Failure(
                "invalid_request",
                "Building, asset, and acting user identifiers are required.");
        }

        var now = timeProvider.GetUtcNow();

        // Keep the authorization decision stable until the read transaction
        // completes. Reuse an ambient transaction when one is supplied.
        var ownsTransaction = dbContext.Database.CurrentTransaction is null;
        var transaction = dbContext.Database.CurrentTransaction
            ?? await dbContext.Database.BeginTransactionAsync(cancellationToken);
        await using var ownedTransaction = ownsTransaction ? transaction : null;

        var buildingExists = await dbContext.Buildings
            .AsNoTracking()
            .AnyAsync(building => building.Id == buildingId, cancellationToken);

        if (!buildingExists)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);

            return AssetDetailsResult.Failure(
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
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);

            return AssetDetailsResult.Failure(
                "forbidden",
                "The acting user is not an active administrator of this building.");
        }

        // Include building_id in the predicate so an asset belonging to a
        // different building is indistinguishable from a missing asset.
        var asset = await dbContext.Assets
            .AsNoTracking()
            .Where(item => item.Id == assetId && item.BuildingId == buildingId)
            .Select(item => new AssetResponse(
                item.Id,
                item.BuildingId,
                item.AssetCode,
                item.Name,
                item.AssetType,
                item.Category,
                item.Description,
                item.Status,
                item.CreatedAt,
                item.UpdatedAt))
            .SingleOrDefaultAsync(cancellationToken);

        if (asset is null)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);

            return AssetDetailsResult.Failure(
                "asset_not_found",
                "The asset does not exist in the requested building.");
        }

        if (ownsTransaction)
            await transaction.CommitAsync(cancellationToken);

        return AssetDetailsResult.Success(asset);
    }
}
