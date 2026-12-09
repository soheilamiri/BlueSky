using BlueSky.Api.Contracts.Contracts;
using BlueSky.Api.Data;
using BlueSky.Api.Domain.Contracts;
using BlueSky.Api.Services.Contracts;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;
using Npgsql;
using NpgsqlTypes;

var connectionString = new NpgsqlConnectionStringBuilder
{
    Host = Required("DB_HOST"),
    Port = int.Parse(Required("DB_PORT")),
    Database = Required("DB_NAME"),
    Username = Required("DB_USER"),
    Password = Required("DB_PASSWORD"),
    Timeout = 10,
    CommandTimeout = 20
}.ConnectionString;

var runToken = Guid.NewGuid().ToString("N");
var timeProvider = TimeProvider.System;
var timezone = TimeZoneInfo.FindSystemTimeZoneById("Europe/Helsinki");
var localDate = DateOnly.FromDateTime(
    TimeZoneInfo.ConvertTime(timeProvider.GetUtcNow(), timezone).DateTime);
var results = new List<(string Id, string Description, string Status, string Detail)>();

Console.WriteLine($"Started at (UTC): {DateTimeOffset.UtcNow:O}");
await Run("REN-SVC-001", "Extend a contract and append renewal history atomically", SuccessfulRenewalAsync);
await Run("REN-SVC-002", "Reject renewal by a user without an active building-admin assignment", UnauthorizedRenewalAsync);
await Run("REN-SVC-003", "Reject renewal of a revoked contract", RevokedContractAsync);
await Run("REN-SVC-004", "Reject a renewal date that does not extend the current expiry", InvalidRenewalDateAsync);
await Run("REN-SVC-005", "Reject renewal that overlaps another apartment contract", OverlappingRenewalAsync);

Console.WriteLine();
Console.WriteLine("CONTRACT RENEWAL SERVICE TEST SUMMARY");
Console.WriteLine("ID             STATUS  DESCRIPTION");
foreach (var result in results)
{
    Console.WriteLine($"{result.Id,-14} {result.Status,-7} {result.Description}");
    if (!string.IsNullOrWhiteSpace(result.Detail))
        Console.WriteLine($"               Detail: {result.Detail}");
}
var passed = results.Count(x => x.Status == "PASS");
var failed = results.Count(x => x.Status == "FAIL");
Console.WriteLine($"TOTAL: {passed}/5 PASS; {failed}/5 FAIL");
Console.WriteLine($"Finished at (UTC): {DateTimeOffset.UtcNow:O}");
Environment.ExitCode = failed == 0 ? 0 : 1;

async Task Run(string id, string description, Func<Task> action)
{
    try
    {
        await action();
        results.Add((id, description, "PASS", ""));
    }
    catch (Exception exception)
    {
        results.Add((id, description, "FAIL", exception.GetBaseException().Message));
    }
}

async Task SuccessfulRenewalAsync()
{
    await InTransactionAsync(async (db, connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction, runToken + "S");
        var contractId = await InsertContractAsync(
            connection, transaction, fixture, "RENSUCCESS1", localDate.AddDays(-10), localDate.AddDays(5));

        var service = CreateService(db);
        var newExpiry = localDate.AddDays(365);
        var result = await service.RenewAsync(
            fixture.BuildingId, contractId, fixture.AdminUserId,
            new RenewContractRequest { NewValidTo = newExpiry },
            CancellationToken.None);

        Assert(result.Succeeded, result.ErrorMessage ?? "Expected renewal to succeed.");
        Assert(result.Renewal is not null, "Successful renewal response is missing.");
        Assert(result.Renewal!.PreviousValidTo == localDate.AddDays(5), "Previous expiry is incorrect.");
        Assert(result.Renewal.NewValidTo == newExpiry, "New expiry is incorrect.");
        Assert(result.Renewal.Contract.Status == "Active", "Renewed contract should be Active.");

        var persistedContract = await db.Contracts.SingleAsync(x => x.Id == contractId);
        var history = await db.ContractRenewalHistory
            .Where(x => x.ContractRecordId == contractId)
            .SingleAsync();

        Assert(persistedContract.ValidTo == newExpiry, "Contract expiry was not updated.");
        Assert(history.PreviousValidTo == localDate.AddDays(5), "Renewal history previous expiry is incorrect.");
        Assert(history.NewValidTo == newExpiry, "Renewal history new expiry is incorrect.");
        Assert(history.RenewedByUserId == fixture.AdminUserId, "Renewing administrator was not recorded.");
    });
}

async Task UnauthorizedRenewalAsync()
{
    await InTransactionAsync(async (db, connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction, runToken + "U");
        var contractId = await InsertContractAsync(
            connection, transaction, fixture, "RENAUTH001", localDate.AddDays(-10), localDate.AddDays(5));

        var result = await CreateService(db).RenewAsync(
            fixture.BuildingId, contractId, fixture.NonAdminUserId,
            new RenewContractRequest { NewValidTo = localDate.AddDays(365) },
            CancellationToken.None);

        Assert(!result.Succeeded && result.ErrorCode == "forbidden",
            "A user without an active building-admin assignment was not rejected.");
        Assert(await db.Contracts.Where(x => x.Id == contractId)
            .Select(x => x.ValidTo).SingleAsync() == localDate.AddDays(5),
            "Unauthorized renewal changed the contract expiry.");
        Assert(!await db.ContractRenewalHistory.AnyAsync(x => x.ContractRecordId == contractId),
            "Unauthorized renewal created a history record.");
    });
}

async Task RevokedContractAsync()
{
    await InTransactionAsync(async (db, connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction, runToken + "R");
        var contractId = await InsertContractAsync(
            connection, transaction, fixture, "RENREVOKED1",
            localDate.AddDays(-10), localDate.AddDays(5),
            status: "Revoked",
            revokedAt: timeProvider.GetUtcNow(),
            revokedByUserId: fixture.AdminUserId,
            revocationReason: "Integration test revocation");

        var result = await CreateService(db).RenewAsync(
            fixture.BuildingId, contractId, fixture.AdminUserId,
            new RenewContractRequest { NewValidTo = localDate.AddDays(365) },
            CancellationToken.None);

        Assert(!result.Succeeded && result.ErrorCode == "contract_revoked",
            "A revoked contract was not rejected.");
        Assert(!await db.ContractRenewalHistory.AnyAsync(x => x.ContractRecordId == contractId),
            "Renewing a revoked contract created a history record.");
    });
}

async Task InvalidRenewalDateAsync()
{
    await InTransactionAsync(async (db, connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction, runToken + "D");
        var expiry = localDate.AddDays(5);
        var contractId = await InsertContractAsync(
            connection, transaction, fixture, "RENDATE001", localDate.AddDays(-10), expiry);

        var result = await CreateService(db).RenewAsync(
            fixture.BuildingId, contractId, fixture.AdminUserId,
            new RenewContractRequest { NewValidTo = expiry },
            CancellationToken.None);

        Assert(!result.Succeeded && result.ErrorCode == "invalid_renewal_date",
            "A non-increasing expiry date was not rejected.");
        Assert(!await db.ContractRenewalHistory.AnyAsync(x => x.ContractRecordId == contractId),
            "Invalid renewal created a history record.");
    });
}

async Task OverlappingRenewalAsync()
{
    await InTransactionAsync(async (db, connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction, runToken + "O");
        var currentExpiry = localDate.AddDays(5);
        var contractId = await InsertContractAsync(
            connection, transaction, fixture, "RENOVERLAP1",
            localDate.AddDays(-10), currentExpiry);

        await InsertContractAsync(
            connection, transaction, fixture, "RENOVERLAP2",
            localDate.AddDays(6), localDate.AddDays(100));

        var result = await CreateService(db).RenewAsync(
            fixture.BuildingId, contractId, fixture.AdminUserId,
            new RenewContractRequest { NewValidTo = localDate.AddDays(100) },
            CancellationToken.None);

        Assert(!result.Succeeded && result.ErrorCode == "overlapping_contract_period",
            "A renewal overlapping another apartment contract was not rejected.");
    });
}

ContractRenewalService CreateService(BlueSkyDbContext db)
    => new(db, new ContractLifecycleCalculator(timeProvider), timeProvider);

async Task InTransactionAsync(
    Func<BlueSkyDbContext, NpgsqlConnection, NpgsqlTransaction, Task> action)
{
    var options = new DbContextOptionsBuilder<BlueSkyDbContext>()
        .UseNpgsql(connectionString)
        .Options;
    await using var db = new BlueSkyDbContext(options);
    await using var efTransaction = await db.Database.BeginTransactionAsync();
    var connection = (NpgsqlConnection)db.Database.GetDbConnection();
    var transaction = (NpgsqlTransaction)efTransaction.GetDbTransaction();
    try
    {
        await action(db, connection, transaction);
    }
    finally
    {
        await efTransaction.RollbackAsync();
    }
}

async Task<Fixture> CreateFixtureAsync(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    string suffix)
{
    var addressId = await ScalarGuidAsync(connection, transaction, """
        INSERT INTO public.physical_addresses
            (country_code, postal_code, city, street_address)
        VALUES ('FI', '00100', 'Helsinki', @street)
        RETURNING id;
        """, ("street", $"RENEWAL-TEST-{suffix}"));

    var buildingId = await ScalarGuidAsync(connection, transaction, """
        INSERT INTO public.buildings
            (physical_address_id, building_plate_number, name, status, timezone)
        VALUES (@address, @plate, 'Renewal service test', 'active', 'Europe/Helsinki')
        RETURNING id;
        """, ("address", addressId), ("plate", $"RN-{suffix}"));

    var floorId = await ScalarGuidAsync(connection, transaction,
        "INSERT INTO public.floors (building_id, floor_label) VALUES (@building, 'Floor 1') RETURNING id;",
        ("building", buildingId));

    var apartmentId = await ScalarGuidAsync(connection, transaction,
        "INSERT INTO public.apartments (floor_id, apartment_number, status) VALUES (@floor, 'A-1', 'active') RETURNING id;",
        ("floor", floorId));

    var adminUserId = await InsertUserAsync(connection, transaction, $"renewal-admin-{suffix}@example.invalid");
    var nonAdminUserId = await InsertUserAsync(connection, transaction, $"renewal-user-{suffix}@example.invalid");

    await using (var assignment = new NpgsqlCommand("""
        INSERT INTO public.building_admin_assignments
            (building_id, user_id, effective_from)
        VALUES (@building, @user, @effectiveFrom);
        """, connection, transaction))
    {
        assignment.Parameters.AddWithValue("building", buildingId);
        assignment.Parameters.AddWithValue("user", adminUserId);
        assignment.Parameters.AddWithValue("effectiveFrom", timeProvider.GetUtcNow().AddDays(-1));
        await assignment.ExecuteNonQueryAsync();
    }

    var issuerId = await ScalarGuidAsync(connection, transaction,
        "INSERT INTO public.contract_issuers (name) VALUES (@name) RETURNING id;",
        ("name", $"Renewal test issuer {suffix}"));

    return new Fixture(buildingId, apartmentId, adminUserId, nonAdminUserId, issuerId);
}

async Task<Guid> InsertContractAsync(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    Fixture fixture,
    string contractCode,
    DateOnly validFrom,
    DateOnly validTo,
    string status = "Active",
    DateTimeOffset? revokedAt = null,
    Guid? revokedByUserId = null,
    string? revocationReason = null)
{
    await using var command = new NpgsqlCommand("""
        INSERT INTO public.contracts
            (building_id, issuer_id, contract_id, normalized_contract_id,
             apartment_id, valid_from, valid_to, status,
             revoked_at, revoked_by_user_id, revocation_reason)
        VALUES
            (@building, @issuer, @code, @normalized,
             @apartment, @validFrom, @validTo, @status,
             @revokedAt, @revokedBy, @reason)
        RETURNING id;
        """, connection, transaction);
    command.Parameters.AddWithValue("building", fixture.BuildingId);
    command.Parameters.AddWithValue("issuer", fixture.IssuerId);
    command.Parameters.AddWithValue("code", contractCode);
    command.Parameters.AddWithValue("normalized", contractCode.ToUpperInvariant());
    command.Parameters.AddWithValue("apartment", fixture.ApartmentId);
    command.Parameters.Add("validFrom", NpgsqlDbType.Date).Value = validFrom;
    command.Parameters.Add("validTo", NpgsqlDbType.Date).Value = validTo;
    command.Parameters.AddWithValue("status", status);
    command.Parameters.Add("revokedAt", NpgsqlDbType.TimestampTz).Value = (object?)revokedAt ?? DBNull.Value;
    command.Parameters.Add("revokedBy", NpgsqlDbType.Uuid).Value = (object?)revokedByUserId ?? DBNull.Value;
    command.Parameters.Add("reason", NpgsqlDbType.Text).Value = (object?)revocationReason ?? DBNull.Value;
    return (Guid)(await command.ExecuteScalarAsync())!;
}

async Task<Guid> InsertUserAsync(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    string email)
    => await ScalarGuidAsync(connection, transaction,
        "INSERT INTO public.users (email, status) VALUES (@email, 'active') RETURNING id;",
        ("email", email));

async Task<Guid> ScalarGuidAsync(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    string sql,
    params (string Name, object Value)[] parameters)
{
    await using var command = new NpgsqlCommand(sql, connection, transaction);
    foreach (var (name, value) in parameters)
        command.Parameters.AddWithValue(name, value);
    return (Guid)(await command.ExecuteScalarAsync())!;
}

void Assert(bool condition, string message)
{
    if (!condition)
        throw new InvalidOperationException(message);
}

string Required(string name) =>
    Environment.GetEnvironmentVariable(name)
    ?? throw new InvalidOperationException($"Required environment variable '{name}' is not configured.");

record Fixture(Guid BuildingId, Guid ApartmentId, Guid AdminUserId, Guid NonAdminUserId, Guid IssuerId);
