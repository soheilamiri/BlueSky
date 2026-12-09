using BlueSky.Api.Contracts.Contracts;
using BlueSky.Api.Data;
using BlueSky.Api.Domain.Contracts;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace BlueSky.Api.Services.Contracts;

/// <summary>
/// Extends a contract and appends its immutable renewal event atomically.
/// The acting user ID must come from a validated authentication identity.
/// </summary>
public sealed class ContractRenewalService(
    BlueSkyDbContext dbContext,
    ContractLifecycleCalculator lifecycleCalculator,
    TimeProvider timeProvider)
{
    public async Task<ContractRenewalResult> RenewAsync(
        Guid buildingId,
        Guid contractId,
        Guid actingUserId,
        RenewContractRequest request,
        CancellationToken cancellationToken)
    {
        if (buildingId == Guid.Empty ||
            contractId == Guid.Empty ||
            actingUserId == Guid.Empty)
        {
            return ContractRenewalResult.Failure(
                "invalid_request",
                "Building, contract, and acting user identifiers are required.");
        }

        var now = timeProvider.GetUtcNow();

        await using var transaction =
            await dbContext.Database.BeginTransactionAsync(cancellationToken);

        // Keep authorization stable until the transaction commits. This uses
        // the same lock order as contract creation.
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
            await transaction.RollbackAsync(cancellationToken);
            return ContractRenewalResult.Failure(
                "forbidden",
                "The acting user is not an active administrator of this building.");
        }

        // Lock the contract row so concurrent renewals serialize. The second
        // request will read the first request's committed ValidTo value.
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
            await transaction.RollbackAsync(cancellationToken);
            return ContractRenewalResult.Failure(
                "contract_not_found",
                "The contract does not exist in the requested building.");
        }

        if (string.Equals(contract.Status, "Revoked", StringComparison.Ordinal))
        {
            await transaction.RollbackAsync(cancellationToken);
            return ContractRenewalResult.Failure(
                "contract_revoked",
                "A revoked contract cannot be renewed.");
        }

        if (request.NewValidTo <= contract.ValidTo)
        {
            await transaction.RollbackAsync(cancellationToken);
            return ContractRenewalResult.Failure(
                "invalid_renewal_date",
                "NewValidTo must be later than the contract's current ValidTo.");
        }

        var buildingTimeZoneId = await dbContext.Buildings
            .AsNoTracking()
            .Where(building => building.Id == buildingId)
            .Select(building => building.Timezone)
            .SingleOrDefaultAsync(cancellationToken);

        if (buildingTimeZoneId is null)
        {
            await transaction.RollbackAsync(cancellationToken);
            return ContractRenewalResult.Failure(
                "building_not_found",
                "The requested building does not exist.");
        }

        var previousValidTo = contract.ValidTo;
        contract.ValidTo = request.NewValidTo;
        contract.UpdatedAt = now;

        try
        {
            contract.Status = lifecycleCalculator.CalculateStatus(
                contract,
                buildingTimeZoneId);
        }
        catch (TimeZoneNotFoundException)
        {
            await transaction.RollbackAsync(cancellationToken);
            return ContractRenewalResult.Failure(
                "invalid_building_timezone",
                "The building has an unknown timezone configuration.");
        }
        catch (InvalidTimeZoneException)
        {
            await transaction.RollbackAsync(cancellationToken);
            return ContractRenewalResult.Failure(
                "invalid_building_timezone",
                "The building has an invalid timezone configuration.");
        }

        var renewal = new ContractRenewal
        {
            ContractRecordId = contract.Id,
            PreviousValidTo = previousValidTo,
            NewValidTo = request.NewValidTo,
            RenewedAt = now,
            RenewedByUserId = actingUserId
        };

        dbContext.ContractRenewalHistory.Add(renewal);

        try
        {
            await dbContext.SaveChangesAsync(cancellationToken);
            await transaction.CommitAsync(cancellationToken);
        }
        catch (DbUpdateException exception)
            when (exception.GetBaseException() is PostgresException postgresException &&
                  postgresException.SqlState == "23P01" &&
                  postgresException.ConstraintName ==
                  "ex_contracts_apartment_effective_period_no_overlap")
        {
            await transaction.RollbackAsync(cancellationToken);
            return ContractRenewalResult.Failure(
                "overlapping_contract_period",
                "The extended contract period overlaps another contract for this apartment.");
        }

        var contractResponse = new ContractResponse(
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
            contract.UpdatedAt);

        return ContractRenewalResult.Success(new ContractRenewalResponse(
            renewal.Id,
            contract.Id,
            renewal.PreviousValidTo,
            renewal.NewValidTo,
            renewal.RenewedAt,
            renewal.RenewedByUserId,
            contractResponse));
    }
}
