using BlueSky.Api.Contracts.Assets;
using BlueSky.Api.Data;
using Microsoft.EntityFrameworkCore;

namespace BlueSky.Api.Services.Assets;

/// <summary>
/// Lists assets belonging to one building after verifying the acting user's
/// active Building Administrator assignment. The acting user ID must come
/// from a validated authentication identity, never from request data.
/// </summary>
public sealed class AssetListingService(
    BlueSkyDbContext dbContext,
    TimeProvider timeProvider)
{
    public async Task<AssetListResult> ListAsync(
        Guid buildingId,
        Guid actingUserId,
        CancellationToken cancellationToken)
    {
        if (buildingId == Guid.Empty || actingUserId == Guid.Empty)
        {
            return AssetListResult.Failure(
                "invalid_request",
                "Building and acting user identifiers are required.");
        }

        var now = timeProvider.GetUtcNow();

        // Hold a shared lock on the qualifying assignment so authorization
        // cannot be revoked while this building's asset list is being read.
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

            return AssetListResult.Failure(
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

            return AssetListResult.Failure(
                "forbidden",
                "The acting user is not an active administrator of this building.");
        }

        var assets = await dbContext.Assets
            .AsNoTracking()
            .Where(asset => asset.BuildingId == buildingId)
            .OrderBy(asset => asset.AssetCode)
            .ThenBy(asset => asset.Id)
            .Select(asset => new AssetResponse(
                asset.Id,
                asset.BuildingId,
                asset.AssetCode,
                asset.Name,
                asset.AssetType,
                asset.Category,
                asset.Description,
                asset.Status,
                asset.CreatedAt,
                asset.UpdatedAt))
            .ToArrayAsync(cancellationToken);

        if (ownsTransaction)
            await transaction.CommitAsync(cancellationToken);

        return AssetListResult.Success(assets);
    }
}
