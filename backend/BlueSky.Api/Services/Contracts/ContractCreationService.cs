using System.Text.RegularExpressions;
using BlueSky.Api.Contracts.Contracts;
using BlueSky.Api.Data;
using BlueSky.Api.Domain.Contracts;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace BlueSky.Api.Services.Contracts;

/// <summary>
/// Creates contracts for a building after checking the acting user's active
/// building-administrator assignment. The caller must supply the user ID
/// resolved from a validated authentication identity, never from request data.
/// </summary>
public sealed class ContractCreationService(
    BlueSkyDbContext dbContext,
    ContractLifecycleCalculator lifecycleCalculator,
    TimeProvider timeProvider)
{
    private static readonly Regex ContractIdPattern = new(
        "^[A-Za-z0-9]+$",
        RegexOptions.CultureInvariant | RegexOptions.Compiled);

    public async Task<ContractCreationResult> CreateAsync(
        Guid buildingId,
        Guid actingUserId,
        CreateContractRequest request,
        CancellationToken cancellationToken)
    {
        if (buildingId == Guid.Empty || actingUserId == Guid.Empty)
        {
            return ContractCreationResult.Failure(
                "invalid_request",
                "Building and acting user identifiers are required.");
        }

        if (request.IssuerId == Guid.Empty || request.ApartmentId == Guid.Empty)
        {
            return ContractCreationResult.Failure(
                "invalid_request",
                "IssuerId and ApartmentId are required.");
        }

        var contractId = request.ContractId?.Trim();
        if (string.IsNullOrEmpty(contractId) ||
            !ContractIdPattern.IsMatch(contractId))
        {
            return ContractCreationResult.Failure(
                "invalid_contract_id",
                "ContractId must contain English letters and digits only.");
        }

        if (request.ValidTo < request.ValidFrom)
        {
            return ContractCreationResult.Failure(
                "invalid_validity_period",
                "ValidTo must be on or after ValidFrom.");
        }

        var now = timeProvider.GetUtcNow();

        // Reuse a caller-owned transaction (integration tests use this to roll back fixtures).
        // In normal API use, this service creates and owns its transaction.
        var ownsTransaction = dbContext.Database.CurrentTransaction is null;
        var transaction = dbContext.Database.CurrentTransaction
            ?? await dbContext.Database.BeginTransactionAsync(cancellationToken);
        await using var ownedTransaction = ownsTransaction ? transaction : null;

        // Lock the qualifying assignment for the duration of this operation.
        // This prevents a concurrent administrator revocation from racing
        // the authorization check and contract insert.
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
            return ContractCreationResult.Failure(
                "forbidden",
                "The acting user is not an active administrator of this building.");
        }

        var building = await dbContext.Buildings
            .AsNoTracking()
            .Where(item => item.Id == buildingId)
            .Select(item => new { item.Timezone })
            .SingleOrDefaultAsync(cancellationToken);

        if (building is null)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            return ContractCreationResult.Failure(
                "building_not_found",
                "The requested building does not exist.");
        }

        var apartmentBelongsToBuilding = await dbContext.Apartments
            .AsNoTracking()
            .AnyAsync(
                apartment => apartment.Id == request.ApartmentId &&
                             apartment.Floor.BuildingId == buildingId,
                cancellationToken);

        if (!apartmentBelongsToBuilding)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            return ContractCreationResult.Failure(
                "apartment_not_in_building",
                "The selected apartment does not belong to the requested building.");
        }

        var issuerExists = await dbContext.ContractIssuers
            .AsNoTracking()
            .AnyAsync(issuer => issuer.Id == request.IssuerId, cancellationToken);

        if (!issuerExists)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            return ContractCreationResult.Failure(
                "issuer_not_found",
                "The selected contract issuer does not exist.");
        }

        if (request.HolderUserId is { } holderUserId)
        {
            var holderExists = await dbContext.Users
                .AsNoTracking()
                .AnyAsync(user => user.Id == holderUserId, cancellationToken);

            if (!holderExists)
            {
                if (ownsTransaction)
                    await transaction.RollbackAsync(cancellationToken);
                return ContractCreationResult.Failure(
                    "holder_not_found",
                    "The selected contract holder does not exist.");
            }
        }

        var contract = new Contract
        {
            BuildingId = buildingId,
            IssuerId = request.IssuerId,
            ContractId = contractId,
            NormalizedContractId = contractId.ToUpperInvariant(),
            ApartmentId = request.ApartmentId,
            HolderUserId = request.HolderUserId,
            ValidFrom = request.ValidFrom,
            ValidTo = request.ValidTo,
            Status = "Scheduled",
            CreatedAt = now,
            UpdatedAt = now
        };

        try
        {
            contract.Status = lifecycleCalculator.CalculateStatus(
                contract,
                building.Timezone);
        }
        catch (TimeZoneNotFoundException)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            return ContractCreationResult.Failure(
                "invalid_building_timezone",
                "The building has an unknown timezone configuration.");
        }
        catch (InvalidTimeZoneException)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            return ContractCreationResult.Failure(
                "invalid_building_timezone",
                "The building has an invalid timezone configuration.");
        }

        dbContext.Contracts.Add(contract);

        try
        {
            await dbContext.SaveChangesAsync(cancellationToken);
            if (ownsTransaction)
                await transaction.CommitAsync(cancellationToken);
        }
        catch (DbUpdateException exception)
            when (exception.GetBaseException() is PostgresException postgresException &&
                  postgresException.SqlState == PostgresErrorCodes.UniqueViolation)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);

            if (postgresException.ConstraintName ==
                "uq_contracts_building_normalized_contract_id")
            {
                return ContractCreationResult.Failure(
                    "duplicate_contract_id",
                    "This ContractId is already used in the building.");
            }

            if (postgresException.ConstraintName == "uq_contracts_building_holder_user")
            {
                return ContractCreationResult.Failure(
                    "holder_already_has_contract",
                    "The selected user already holds a contract in this building.");
            }

            throw;
        }
        catch (DbUpdateException exception)
            when (exception.GetBaseException() is PostgresException postgresException &&
                  postgresException.SqlState == "23P01" &&
                  postgresException.ConstraintName ==
                  "ex_contracts_apartment_effective_period_no_overlap")
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            return ContractCreationResult.Failure(
                "overlapping_contract_period",
                "The apartment already has a contract covering part of this validity period.");
        }

        return ContractCreationResult.Success(new ContractResponse(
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
            contract.UpdatedAt));
    }
}
