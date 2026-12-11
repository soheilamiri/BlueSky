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
    // Kept for existing service callers. The API uses the query overload.
    public Task<AssetListResult> ListAsync(
        Guid buildingId,
        Guid actingUserId,
        CancellationToken cancellationToken)
        => ListAsync(
            buildingId,
            actingUserId,
            new AssetListQuery(),
            cancellationToken);

    public async Task<AssetListResult> ListAsync(
        Guid buildingId,
        Guid actingUserId,
        AssetListQuery query,
        CancellationToken cancellationToken)
    {
        if (buildingId == Guid.Empty || actingUserId == Guid.Empty)
        {
            return AssetListResult.Failure(
                "invalid_request",
                "Building and acting user identifiers are required.");
        }

        if (query.Page < 1 ||
            query.PageSize is < 1 or > 100 ||
            (long)(query.Page - 1) * query.PageSize > int.MaxValue ||
            (query.SearchTerm?.Trim().Length ?? 0) > 100)
        {
            return AssetListResult.Failure(
                "invalid_request",
                "Page must be positive, PageSize must be between 1 and 100, the page offset must be supported, and SearchTerm cannot exceed 100 characters.");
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

        var assetsQuery = dbContext.Assets
            .AsNoTracking()
            .Where(asset => asset.BuildingId == buildingId);

        if (!string.IsNullOrWhiteSpace(query.AssetType))
        {
            var assetType = query.AssetType.Trim();
            assetsQuery = assetsQuery.Where(asset =>
                asset.AssetType.ToLower() == assetType.ToLower());
        }

        if (!string.IsNullOrWhiteSpace(query.Status))
        {
            var status = query.Status.Trim();
            assetsQuery = assetsQuery.Where(asset =>
                asset.Status.ToLower() == status.ToLower());
        }

        if (!string.IsNullOrWhiteSpace(query.SearchTerm))
        {
            var searchTerm = query.SearchTerm.Trim().ToLowerInvariant();
            assetsQuery = assetsQuery.Where(asset =>
                asset.AssetCode.ToLower().Contains(searchTerm) ||
                asset.Name.ToLower().Contains(searchTerm));
        }

        var totalCount = await assetsQuery.CountAsync(cancellationToken);

        var assets = await assetsQuery
            .OrderBy(asset => asset.AssetCode)
            .ThenBy(asset => asset.Id)
            .Skip((query.Page - 1) * query.PageSize)
            .Take(query.PageSize)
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

        return AssetListResult.Success(assets, totalCount, query.Page, query.PageSize);
    }
}
