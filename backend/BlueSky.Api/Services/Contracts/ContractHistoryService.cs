using BlueSky.Api.Contracts.Contracts;
using BlueSky.Api.Data;
using Microsoft.EntityFrameworkCore;

namespace BlueSky.Api.Services.Contracts;

/// <summary>
/// Retrieves a contract and its immutable renewal history for an active
/// administrator of the requested building. The acting user ID must come
/// from a validated authentication identity, never from request data.
/// </summary>
public sealed class ContractHistoryService(
    BlueSkyDbContext dbContext,
    TimeProvider timeProvider)
{
    public async Task<ContractHistoryResult> GetHistoryAsync(
        Guid buildingId,
        Guid contractId,
        Guid actingUserId,
        CancellationToken cancellationToken)
    {
        if (buildingId == Guid.Empty ||
            contractId == Guid.Empty ||
            actingUserId == Guid.Empty)
        {
            return ContractHistoryResult.Failure(
                "invalid_request",
                "Building, contract, and acting user identifiers are required.");
        }

        var now = timeProvider.GetUtcNow();

        // Hold a shared lock on the qualifying assignment so an administrator
        // revocation cannot race this authorization check and history read.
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

            return ContractHistoryResult.Failure(
                "forbidden",
                "The acting user is not an active administrator of this building.");
        }

        // Scope the record by both identifiers. A contract in another building
        // is indistinguishable from a missing contract to this caller.
        var contract = await dbContext.Contracts
            .AsNoTracking()
            .Include(item => item.Renewals)
            .SingleOrDefaultAsync(
                item => item.Id == contractId && item.BuildingId == buildingId,
                cancellationToken);

        if (contract is null)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);

            return ContractHistoryResult.Failure(
                "contract_not_found",
                "The contract does not exist in the requested building.");
        }

        var response = new ContractHistoryResponse(
            new ContractResponse(
                contract.Id,
                contract.BuildingId,
                contract.IssuerId,
                contract.ContractId,
                contract.ApartmentId,
                contract.HolderUserId,
                contract.ValidFrom,
                contract.ValidTo,
                contract.Status,
                contract.CreatedAt,
                contract.UpdatedAt,
                contract.RevokedAt,
                contract.RevokedByUserId,
                contract.RevocationReason),
            contract.RevokedAt,
            contract.RevokedByUserId,
            contract.RevocationReason,
            contract.Renewals
                .OrderBy(renewal => renewal.RenewedAt)
                .ThenBy(renewal => renewal.Id)
                .Select(renewal => new ContractRenewalHistoryItemResponse(
                    renewal.Id,
                    renewal.PreviousValidTo,
                    renewal.NewValidTo,
                    renewal.RenewedAt,
                    renewal.RenewedByUserId))
                .ToArray());

        if (ownsTransaction)
            await transaction.CommitAsync(cancellationToken);

        return ContractHistoryResult.Success(response);
    }
}
