using BlueSky.Api.Contracts.Assets;
using BlueSky.Api.Data;
using BlueSky.Api.Domain.Contracts;
using BlueSky.Api.Services.Contracts;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace BlueSky.Api.Services.Assets;

/// <summary>
/// Manages historical assignments of ParkingSpace and StorageUnit assets to
/// contracts. The acting user must be the currently effective Building
/// Administrator for the building. Asset-wide concurrent assignment policy
/// remains intentionally unenforced pending the product decision recorded
/// in docs/mvp1/business-rules.md.
/// </summary>
public sealed class AssetAssignmentService(
    BlueSkyDbContext dbContext,
    ContractLifecycleCalculator lifecycleCalculator,
    TimeProvider timeProvider)
{
    public Task<AssetAssignmentResult> AssignParkingAsync(
        Guid buildingId,
        Guid contractId,
        Guid actingUserId,
        CreateAssetAssignmentRequest request,
        CancellationToken cancellationToken)
        => AssignAsync(
            buildingId,
            contractId,
            actingUserId,
            request,
            "ParkingSpace",
            cancellationToken);

    public Task<AssetAssignmentResult> AssignStorageAsync(
        Guid buildingId,
        Guid contractId,
        Guid actingUserId,
        CreateAssetAssignmentRequest request,
        CancellationToken cancellationToken)
        => AssignAsync(
            buildingId,
            contractId,
            actingUserId,
            request,
            "StorageUnit",
            cancellationToken);

    public Task<AssetAssignmentResult> CloseParkingAsync(
        Guid buildingId,
        Guid contractId,
        Guid assignmentId,
        Guid actingUserId,
        CloseAssetAssignmentRequest request,
        CancellationToken cancellationToken)
        => CloseAsync(
            buildingId,
            contractId,
            assignmentId,
            actingUserId,
            request,
            "ParkingSpace",
            cancellationToken);

    public Task<AssetAssignmentResult> CloseStorageAsync(
        Guid buildingId,
        Guid contractId,
        Guid assignmentId,
        Guid actingUserId,
        CloseAssetAssignmentRequest request,
        CancellationToken cancellationToken)
        => CloseAsync(
            buildingId,
            contractId,
            assignmentId,
            actingUserId,
            request,
            "StorageUnit",
            cancellationToken);

    public async Task<AssetAssignmentListResult> ListAsync(
        Guid buildingId,
        Guid contractId,
        Guid actingUserId,
        CancellationToken cancellationToken)
    {
        if (buildingId == Guid.Empty ||
            contractId == Guid.Empty ||
            actingUserId == Guid.Empty)
        {
            return AssetAssignmentListResult.Failure(
                "invalid_request",
                "Building, contract, and acting user identifiers are required.");
        }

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
            return AssetAssignmentListResult.Failure(
                "building_not_found",
                "The requested building does not exist.");
        }

        if (!await IsActiveBuildingAdministratorAsync(
                buildingId,
                actingUserId,
                cancellationToken))
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentListResult.Failure(
                "forbidden",
                "The acting user is not an active administrator of this building.");
        }

        var contractExists = await dbContext.Contracts
            .AsNoTracking()
            .AnyAsync(
                contract => contract.Id == contractId &&
                            contract.BuildingId == buildingId,
                cancellationToken);

        if (!contractExists)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentListResult.Failure(
                "contract_not_found",
                "The contract does not exist in the requested building.");
        }

        var parking = await dbContext.ContractParkingAssignments
            .AsNoTracking()
            .Where(item => item.BuildingId == buildingId &&
                           item.ContractId == contractId)
            .Select(item => new AssetAssignmentResponse(
                item.Id,
                item.ContractId,
                item.ParkingSpaceId,
                "ParkingSpace",
                item.ParkingSpace.AssetCode,
                item.ParkingSpace.Name,
                item.ValidFrom,
                item.ValidTo,
                item.CreatedAt))
            .ToListAsync(cancellationToken);

        var storage = await dbContext.ContractStorageAssignments
            .AsNoTracking()
            .Where(item => item.BuildingId == buildingId &&
                           item.ContractId == contractId)
            .Select(item => new AssetAssignmentResponse(
                item.Id,
                item.ContractId,
                item.StorageUnitId,
                "StorageUnit",
                item.StorageUnit.AssetCode,
                item.StorageUnit.Name,
                item.ValidFrom,
                item.ValidTo,
                item.CreatedAt))
            .ToListAsync(cancellationToken);

        var assignments = parking
            .Concat(storage)
            .OrderBy(item => item.ValidFrom)
            .ThenBy(item => item.AssetType, StringComparer.Ordinal)
            .ThenBy(item => item.AssetCode, StringComparer.Ordinal)
            .ToArray();

        if (ownsTransaction)
            await transaction.CommitAsync(cancellationToken);

        return AssetAssignmentListResult.Success(assignments);
    }

    private async Task<AssetAssignmentResult> AssignAsync(
        Guid buildingId,
        Guid contractId,
        Guid actingUserId,
        CreateAssetAssignmentRequest request,
        string expectedAssetType,
        CancellationToken cancellationToken)
    {
        if (buildingId == Guid.Empty ||
            contractId == Guid.Empty ||
            actingUserId == Guid.Empty ||
            request.AssetId == Guid.Empty)
        {
            return AssetAssignmentResult.Failure(
                "invalid_request",
                "Building, contract, asset, and acting user identifiers are required.");
        }

        var now = NormalizePostgresTimestamp(timeProvider.GetUtcNow());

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
            return AssetAssignmentResult.Failure(
                "building_not_found",
                "The requested building does not exist.");
        }

        if (!await IsActiveBuildingAdministratorAsync(
                buildingId,
                actingUserId,
                cancellationToken))
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "forbidden",
                "The acting user is not an active administrator of this building.");
        }

        // Lock the contract while validating its building and effective dates.
        var contract = await dbContext.Contracts
            .FromSqlInterpolated($"""
                SELECT *
                FROM public.contracts
                WHERE id = {contractId}
                  AND building_id = {buildingId}
                FOR SHARE
                """)
            .SingleOrDefaultAsync(cancellationToken);

        if (contract is null)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "contract_not_found",
                "The contract does not exist in the requested building.");
        }

        var buildingTimeZoneId = await dbContext.Buildings
            .AsNoTracking()
            .Where(item => item.Id == buildingId)
            .Select(item => item.Timezone)
            .SingleOrDefaultAsync(cancellationToken);

        if (buildingTimeZoneId is null)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "building_not_found",
                "The requested building does not exist.");
        }

        string effectiveContractStatus;
        try
        {
            // Status is date-driven in the building's timezone. Do not trust
            // the persisted status alone because it may be stale after expiry.
            effectiveContractStatus = lifecycleCalculator.CalculateStatus(
                contract,
                buildingTimeZoneId);
        }
        catch (TimeZoneNotFoundException)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "invalid_building_timezone",
                "The building has an unknown timezone configuration.");
        }
        catch (InvalidTimeZoneException)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "invalid_building_timezone",
                "The building has an invalid timezone configuration.");
        }

        if (effectiveContractStatus is "Expired" or "Revoked")
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "contract_not_assignable",
                "Assets cannot be assigned to an expired or revoked contract.");
        }

        if (request.ValidFrom < contract.ValidFrom ||
            request.ValidFrom > contract.ValidTo)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "invalid_validity_period",
                "ValidFrom must fall within the contract's validity period.");
        }

        var asset = await dbContext.Assets
            .AsNoTracking()
            .Where(item => item.Id == request.AssetId &&
                           item.BuildingId == buildingId)
            .Select(item => new
            {
                item.Id,
                item.AssetCode,
                item.Name,
                item.AssetType
            })
            .SingleOrDefaultAsync(cancellationToken);

        if (asset is null)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "asset_not_found",
                "The asset does not exist in the requested building.");
        }

        if (!string.Equals(asset.AssetType, expectedAssetType, StringComparison.Ordinal))
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "asset_type_mismatch",
                $"The selected asset must have asset type {expectedAssetType}.");
        }

        if (expectedAssetType == "ParkingSpace")
        {
            var alreadyAssigned = await dbContext.ContractParkingAssignments
                .AsNoTracking()
                .AnyAsync(item =>
                    item.BuildingId == buildingId &&
                    item.ContractId == contractId &&
                    item.ParkingSpaceId == request.AssetId &&
                    item.ValidTo == null,
                    cancellationToken);

            if (alreadyAssigned)
            {
                await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
                return AssetAssignmentResult.Failure(
                    "duplicate_asset_assignment",
                    "This parking space already has an open assignment to this contract.");
            }

            var assignment = new ContractParkingAssignment
            {
                BuildingId = buildingId,
                ContractId = contractId,
                ParkingSpaceId = request.AssetId,
                ValidFrom = request.ValidFrom,
                CreatedAt = now
            };

            dbContext.ContractParkingAssignments.Add(assignment);
            try
            {
                await dbContext.SaveChangesAsync(cancellationToken);
            }
            catch (DbUpdateException exception)
                when (exception.GetBaseException() is PostgresException postgresException &&
                      postgresException.SqlState == PostgresErrorCodes.UniqueViolation &&
                      postgresException.ConstraintName ==
                      "uq_contract_parking_assignments_open_contract_asset")
            {
                await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
                return AssetAssignmentResult.Failure(
                    "duplicate_asset_assignment",
                    "This parking space already has an open assignment to this contract.");
            }

            if (ownsTransaction)
                await transaction.CommitAsync(cancellationToken);

            return AssetAssignmentResult.Success(new AssetAssignmentResponse(
                assignment.Id,
                assignment.ContractId,
                assignment.ParkingSpaceId,
                expectedAssetType,
                asset.AssetCode,
                asset.Name,
                assignment.ValidFrom,
                assignment.ValidTo,
                assignment.CreatedAt));
        }

        var storageAlreadyAssigned = await dbContext.ContractStorageAssignments
            .AsNoTracking()
            .AnyAsync(item =>
                item.BuildingId == buildingId &&
                item.ContractId == contractId &&
                item.StorageUnitId == request.AssetId &&
                item.ValidTo == null,
                cancellationToken);

        if (storageAlreadyAssigned)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "duplicate_asset_assignment",
                "This storage unit already has an open assignment to this contract.");
        }

        var storageAssignment = new ContractStorageAssignment
        {
            BuildingId = buildingId,
            ContractId = contractId,
            StorageUnitId = request.AssetId,
            ValidFrom = request.ValidFrom,
            CreatedAt = now
        };

        dbContext.ContractStorageAssignments.Add(storageAssignment);
        try
        {
            await dbContext.SaveChangesAsync(cancellationToken);
        }
        catch (DbUpdateException exception)
            when (exception.GetBaseException() is PostgresException postgresException &&
                  postgresException.SqlState == PostgresErrorCodes.UniqueViolation &&
                  postgresException.ConstraintName ==
                  "uq_contract_storage_assignments_open_contract_asset")
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "duplicate_asset_assignment",
                "This storage unit already has an open assignment to this contract.");
        }

        if (ownsTransaction)
            await transaction.CommitAsync(cancellationToken);

        return AssetAssignmentResult.Success(new AssetAssignmentResponse(
            storageAssignment.Id,
            storageAssignment.ContractId,
            storageAssignment.StorageUnitId,
            expectedAssetType,
            asset.AssetCode,
            asset.Name,
            storageAssignment.ValidFrom,
            storageAssignment.ValidTo,
            storageAssignment.CreatedAt));
    }

    private async Task<AssetAssignmentResult> CloseAsync(
        Guid buildingId,
        Guid contractId,
        Guid assignmentId,
        Guid actingUserId,
        CloseAssetAssignmentRequest request,
        string expectedAssetType,
        CancellationToken cancellationToken)
    {
        if (buildingId == Guid.Empty ||
            contractId == Guid.Empty ||
            assignmentId == Guid.Empty ||
            actingUserId == Guid.Empty)
        {
            return AssetAssignmentResult.Failure(
                "invalid_request",
                "Building, contract, assignment, and acting user identifiers are required.");
        }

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
            return AssetAssignmentResult.Failure(
                "building_not_found",
                "The requested building does not exist.");
        }

        if (!await IsActiveBuildingAdministratorAsync(
                buildingId,
                actingUserId,
                cancellationToken))
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "forbidden",
                "The acting user is not an active administrator of this building.");
        }

        // Lock the contract while closing an assignment so a concurrent
        // renewal cannot extend its validity between the date check and commit.
        var contractPeriod = await dbContext.Contracts
            .FromSqlInterpolated($"""
                SELECT *
                FROM public.contracts
                WHERE id = {contractId}
                  AND building_id = {buildingId}
                FOR SHARE
                """)
            .AsNoTracking()
            .SingleOrDefaultAsync(cancellationToken);

        if (contractPeriod is null)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "contract_not_found",
                "The contract does not exist in the requested building.");
        }

        if (expectedAssetType == "ParkingSpace")
        {
            var assignment = await dbContext.ContractParkingAssignments
                .FromSqlInterpolated($"""
                    SELECT *
                    FROM public.contract_parking_assignments
                    WHERE id = {assignmentId}
                      AND building_id = {buildingId}
                      AND contract_id = {contractId}
                    FOR UPDATE
                    """)
                .SingleOrDefaultAsync(cancellationToken);

            if (assignment is null)
            {
                await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
                return AssetAssignmentResult.Failure(
                    "assignment_not_found",
                    "The parking assignment does not exist in the requested contract.");
            }

            if (assignment.ValidTo is not null)
            {
                await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
                return AssetAssignmentResult.Failure(
                    "assignment_already_closed",
                    "The parking assignment has already been closed.");
            }

            if (request.ValidTo < assignment.ValidFrom ||
                request.ValidTo > contractPeriod.ValidTo)
            {
                await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
                return AssetAssignmentResult.Failure(
                    "invalid_validity_period",
                    "ValidTo must be on or after assignment ValidFrom and no later than contract ValidTo.");
            }

            assignment.ValidTo = request.ValidTo;
            await dbContext.SaveChangesAsync(cancellationToken);

            var asset = await dbContext.Assets
                .AsNoTracking()
                .Where(item => item.Id == assignment.ParkingSpaceId &&
                               item.BuildingId == buildingId)
                .Select(item => new { item.AssetCode, item.Name })
                .SingleAsync(cancellationToken);

            if (ownsTransaction)
                await transaction.CommitAsync(cancellationToken);

            return AssetAssignmentResult.Success(new AssetAssignmentResponse(
                assignment.Id,
                assignment.ContractId,
                assignment.ParkingSpaceId,
                expectedAssetType,
                asset.AssetCode,
                asset.Name,
                assignment.ValidFrom,
                assignment.ValidTo,
                assignment.CreatedAt));
        }

        var storageAssignment = await dbContext.ContractStorageAssignments
            .FromSqlInterpolated($"""
                SELECT *
                FROM public.contract_storage_assignments
                WHERE id = {assignmentId}
                  AND building_id = {buildingId}
                  AND contract_id = {contractId}
                FOR UPDATE
                """)
            .SingleOrDefaultAsync(cancellationToken);

        if (storageAssignment is null)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "assignment_not_found",
                "The storage assignment does not exist in the requested contract.");
        }

        if (storageAssignment.ValidTo is not null)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "assignment_already_closed",
                "The storage assignment has already been closed.");
        }

        if (request.ValidTo < storageAssignment.ValidFrom ||
            request.ValidTo > contractPeriod.ValidTo)
        {
            await RollbackIfOwnedAsync(ownsTransaction, transaction, cancellationToken);
            return AssetAssignmentResult.Failure(
                "invalid_validity_period",
                "ValidTo must be on or after assignment ValidFrom and no later than contract ValidTo.");
        }

        storageAssignment.ValidTo = request.ValidTo;
        await dbContext.SaveChangesAsync(cancellationToken);

        var storageAsset = await dbContext.Assets
            .AsNoTracking()
            .Where(item => item.Id == storageAssignment.StorageUnitId &&
                           item.BuildingId == buildingId)
            .Select(item => new { item.AssetCode, item.Name })
            .SingleAsync(cancellationToken);

        if (ownsTransaction)
            await transaction.CommitAsync(cancellationToken);

        return AssetAssignmentResult.Success(new AssetAssignmentResponse(
            storageAssignment.Id,
            storageAssignment.ContractId,
            storageAssignment.StorageUnitId,
            expectedAssetType,
            storageAsset.AssetCode,
            storageAsset.Name,
            storageAssignment.ValidFrom,
            storageAssignment.ValidTo,
            storageAssignment.CreatedAt));
    }

    private async Task<bool> IsActiveBuildingAdministratorAsync(
        Guid buildingId,
        Guid actingUserId,
        CancellationToken cancellationToken)
    {
        var now = timeProvider.GetUtcNow();

        var assignment = await dbContext.BuildingAdminAssignments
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

        return assignment is not null;
    }

    private static DateTimeOffset NormalizePostgresTimestamp(DateTimeOffset value)
        => new(value.Ticks - value.Ticks % 10, TimeSpan.Zero);

    private static async Task RollbackIfOwnedAsync(
        bool ownsTransaction,
        Microsoft.EntityFrameworkCore.Storage.IDbContextTransaction transaction,
        CancellationToken cancellationToken)
    {
        if (ownsTransaction)
            await transaction.RollbackAsync(cancellationToken);
    }
}
