using BlueSky.Api.Contracts.Contracts;
using BlueSky.Api.Data;
using Microsoft.EntityFrameworkCore;

namespace BlueSky.Api.Services.Contracts;

/// <summary>
/// Performs an authorized, audited, terminal contract revocation.
/// </summary>
public sealed class ContractRevocationService(
    BlueSkyDbContext dbContext,
    ContractLifecycleCalculator lifecycleCalculator,
    TimeProvider timeProvider)
{
    public async Task<ContractRevocationResult> RevokeAsync(
        Guid buildingId,
        Guid contractId,
        Guid actingUserId,
        RevokeContractRequest request,
        CancellationToken cancellationToken)
    {
        if (buildingId == Guid.Empty || contractId == Guid.Empty || actingUserId == Guid.Empty)
        {
            return ContractRevocationResult.Failure(
                "invalid_request",
                "Building, contract, and acting user identifiers are required.");
        }

        var reason = request?.Reason?.Trim();
        if (string.IsNullOrWhiteSpace(reason) || reason.Length > 500)
        {
            return ContractRevocationResult.Failure(
                "invalid_revocation_reason",
                "A non-empty revocation reason of at most 500 characters is required.");
        }

        var now = timeProvider.GetUtcNow();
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
            return ContractRevocationResult.Failure(
                "forbidden",
                "The acting user is not an active administrator of this building.");
        }

        var contract = await dbContext.Contracts
            .FromSqlInterpolated($"""
                SELECT *
                FROM public.contracts
                WHERE id = {contractId}
                  AND building_id = {buildingId}
                FOR UPDATE
                """)
            .SingleOrDefaultAsync(cancellationToken);

        if (contract is null)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            return ContractRevocationResult.Failure(
                "contract_not_found",
                "The contract does not exist in the requested building.");
        }

        if (contract.Status == "Revoked")
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            return ContractRevocationResult.Failure(
                "contract_revoked",
                "The contract has already been revoked.");
        }

        var timeZoneId = await dbContext.Buildings
            .AsNoTracking()
            .Where(item => item.Id == buildingId)
            .Select(item => item.Timezone)
            .SingleOrDefaultAsync(cancellationToken);

        if (timeZoneId is null)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            return ContractRevocationResult.Failure(
                "building_not_found",
                "The requested building does not exist.");
        }

        string effectiveStatus;
        try
        {
            effectiveStatus = lifecycleCalculator.CalculateStatus(contract, timeZoneId);
        }
        catch (TimeZoneNotFoundException)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            return ContractRevocationResult.Failure(
                "invalid_building_timezone",
                "The building has an unknown timezone configuration.");
        }
        catch (InvalidTimeZoneException)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            return ContractRevocationResult.Failure(
                "invalid_building_timezone",
                "The building has an invalid timezone configuration.");
        }

        if (effectiveStatus == "Expired")
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            return ContractRevocationResult.Failure(
                "contract_expired",
                "An expired contract cannot be revoked.");
        }

        contract.Status = "Revoked";
        contract.RevokedAt = now;
        contract.RevokedByUserId = actingUserId;
        contract.RevocationReason = reason;
        contract.UpdatedAt = now;

        await dbContext.SaveChangesAsync(cancellationToken);
        if (ownsTransaction)
            await transaction.CommitAsync(cancellationToken);

        return ContractRevocationResult.Success(new ContractResponse(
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
            contract.RevocationReason));
    }
}
