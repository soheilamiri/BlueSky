using BlueSky.Api.Contracts.Contracts;
using BlueSky.Api.Data;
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

var timeProvider = TimeProvider.System;
var timezone = TimeZoneInfo.FindSystemTimeZoneById("Europe/Helsinki");
var localDate = DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(timeProvider.GetUtcNow(), timezone).DateTime);
var token = Guid.NewGuid().ToString("N");
var results = new List<(string Id, string Description, string Status, string Detail)>();

await Run("CRT-SVC-001", "Create and persist a valid active contract", CreateActive);
await Run("CRT-SVC-002", "Calculate Scheduled lifecycle status", CreateScheduled);
await Run("CRT-SVC-003", "Calculate Expired lifecycle status", CreateExpired);
await Run("CRT-SVC-004", "Reject a user without active building-admin assignment", RejectNonAdmin);
await Run("CRT-SVC-005", "Reject an administrator from another building", RejectCrossBuildingAdmin);
await Run("CRT-SVC-006", "Reject invalid Contract ID characters", RejectInvalidContractId);
await Run("CRT-SVC-007", "Reject duplicate normalized Contract ID in one building", RejectDuplicateContractId);
await Run("CRT-SVC-008", "Reject overlapping apartment contract periods", RejectOverlap);
await Run("CRT-SVC-009", "Reject an apartment belonging to another building", RejectForeignApartment);
await Run("CRT-SVC-010", "Reject a nonexistent contract issuer", RejectMissingIssuer);
await Run("CRT-SVC-011", "Prevent a user holding two contracts in one building", RejectDuplicateHolder);
await Run("CRT-SVC-012", "Reject an expiry date earlier than the start date", RejectInvalidPeriod);
await Run("CRT-SVC-013", "Reject a nonexistent contract holder", RejectMissingHolder);

Console.WriteLine();
Console.WriteLine("CONTRACT CREATION SERVICE TEST SUMMARY");
Console.WriteLine("ID             STATUS  DESCRIPTION");
foreach (var result in results)
{
    Console.WriteLine($"{result.Id,-14} {result.Status,-7} {result.Description}");
    if (!string.IsNullOrWhiteSpace(result.Detail))
        Console.WriteLine($"               Detail: {result.Detail}");
}
var passed = results.Count(x => x.Status == "PASS");
var failed = results.Count(x => x.Status == "FAIL");
Console.WriteLine($"TOTAL: {passed}/13 PASS; {failed}/13 FAIL");
foreach (var result in results.Where(x => x.Status == "FAIL"))
    Console.WriteLine($"FAIL DETAIL {result.Id}: {result.Detail}");
Environment.ExitCode = failed == 0 ? 0 : 1;

async Task Run(string id, string description, Func<Task> action)
{
    try { await action(); results.Add((id, description, "PASS", "")); }
    catch (Exception exception) { results.Add((id, description, "FAIL", exception.GetBaseException().Message)); }
}

async Task CreateActive() => await InTransaction(async (db, connection, transaction) =>
{
    var fixture = await CreateFixture(connection, transaction, token + "A");
    var result = await CreateService(db).CreateAsync(
        fixture.BuildingId, fixture.AdminId,
        Request(fixture, " CreateActive01 ", fixture.Apartment1, localDate.AddDays(-1), localDate.AddDays(30)),
        CancellationToken.None);
    Check(result.Succeeded, result.ErrorMessage ?? "Expected contract creation to succeed.");
    Check(result.Contract!.Status == "Active", "Expected Active status.");
    Check(result.Contract.ContractId == "CreateActive01", "Contract ID was not trimmed/preserved.");
    Check(await db.Contracts.CountAsync(x => x.BuildingId == fixture.BuildingId) == 1,
        "Contract was not persisted exactly once.");
});

async Task CreateScheduled() => await InTransaction(async (db, connection, transaction) =>
{
    var f = await CreateFixture(connection, transaction, token + "S");
    var result = await CreateService(db).CreateAsync(f.BuildingId, f.AdminId,
        Request(f, "CreateScheduled01", f.Apartment1, localDate.AddDays(10), localDate.AddDays(40)),
        CancellationToken.None);
    Check(result.Succeeded && result.Contract!.Status == "Scheduled",
        result.ErrorMessage ?? "Scheduled lifecycle status was not calculated.");
});

async Task CreateExpired() => await InTransaction(async (db, connection, transaction) =>
{
    var f = await CreateFixture(connection, transaction, token + "E");
    var result = await CreateService(db).CreateAsync(f.BuildingId, f.AdminId,
        Request(f, "CreateExpired001", f.Apartment1, localDate.AddDays(-40), localDate.AddDays(-1)),
        CancellationToken.None);
    Check(result.Succeeded && result.Contract!.Status == "Expired",
        result.ErrorMessage ?? "Expired lifecycle status was not calculated.");
});

async Task RejectNonAdmin() => await InTransaction(async (db, connection, transaction) =>
{
    var f = await CreateFixture(connection, transaction, token + "N");
    var result = await CreateService(db).CreateAsync(f.BuildingId, f.NonAdminId,
        Request(f, "CreateNonAdmin01", f.Apartment1, localDate, localDate.AddDays(20)),
        CancellationToken.None);
    Check(!result.Succeeded && result.ErrorCode == "forbidden", "Non-admin was not rejected.");
    Check(!await db.Contracts.AnyAsync(x => x.BuildingId == f.BuildingId),
        "Unauthorized request persisted a contract.");
});

async Task RejectCrossBuildingAdmin() => await InTransaction(async (db, connection, transaction) =>
{
    var a = await CreateFixture(connection, transaction, token + "X1");
    var b = await CreateFixture(connection, transaction, token + "X2");
    var result = await CreateService(db).CreateAsync(b.BuildingId, a.AdminId,
        Request(b, "CrossBuilding001", b.Apartment1, localDate, localDate.AddDays(20)),
        CancellationToken.None);
    Check(!result.Succeeded && result.ErrorCode == "forbidden",
        "Administrator of another building was not rejected.");
});

async Task RejectInvalidContractId() => await InTransaction(async (db, connection, transaction) =>
{
    var f = await CreateFixture(connection, transaction, token + "I");
    var request = Request(f, "BAD-ID", f.Apartment1, localDate, localDate.AddDays(20));
    var result = await CreateService(db).CreateAsync(f.BuildingId, f.AdminId, request, CancellationToken.None);
    Check(!result.Succeeded && result.ErrorCode == "invalid_contract_id",
        "Contract ID containing a hyphen was not rejected.");
});

async Task RejectDuplicateContractId() => await InTransaction(async (db, connection, transaction) =>
{
    var f = await CreateFixture(connection, transaction, token + "D");
    var service = CreateService(db);
    var first = await service.CreateAsync(f.BuildingId, f.AdminId,
        Request(f, "DuplicateCode01", f.Apartment1, localDate, localDate.AddDays(10)), CancellationToken.None);
    Check(first.Succeeded, first.ErrorMessage ?? "Initial contract creation failed.");
    var second = await service.CreateAsync(f.BuildingId, f.AdminId,
        Request(f, "duplicatecode01", f.Apartment2, localDate, localDate.AddDays(10)), CancellationToken.None);
    Check(!second.Succeeded && second.ErrorCode == "duplicate_contract_id",
        "Case-insensitive duplicate Contract ID was not rejected.");
    Check(await db.Contracts.CountAsync(x => x.BuildingId == f.BuildingId) == 1,
        "Duplicate Contract ID created an extra row.");
});

async Task RejectOverlap() => await InTransaction(async (db, connection, transaction) =>
{
    var f = await CreateFixture(connection, transaction, token + "O");
    var service = CreateService(db);
    var first = await service.CreateAsync(f.BuildingId, f.AdminId,
        Request(f, "OverlapFirst001", f.Apartment1, localDate, localDate.AddDays(20)), CancellationToken.None);
    Check(first.Succeeded, first.ErrorMessage ?? "Initial contract creation failed.");
    var second = await service.CreateAsync(f.BuildingId, f.AdminId,
        Request(f, "OverlapSecond01", f.Apartment1, localDate.AddDays(15), localDate.AddDays(30)),
        CancellationToken.None);
    Check(!second.Succeeded && second.ErrorCode == "overlapping_contract_period",
        "Overlapping contract period was not rejected.");
    Check(await db.Contracts.CountAsync(x => x.BuildingId == f.BuildingId) == 1,
        "Overlapping contract created an extra row.");
});

async Task RejectForeignApartment() => await InTransaction(async (db, connection, transaction) =>
{
    var a = await CreateFixture(connection, transaction, token + "P1");
    var b = await CreateFixture(connection, transaction, token + "P2");
    var request = Request(a, "ForeignApartment01", b.Apartment1, localDate, localDate.AddDays(20));
    var result = await CreateService(db).CreateAsync(a.BuildingId, a.AdminId, request, CancellationToken.None);
    Check(!result.Succeeded && result.ErrorCode == "apartment_not_in_building",
        "Apartment from another building was accepted.");
});

async Task RejectMissingIssuer() => await InTransaction(async (db, connection, transaction) =>
{
    var f = await CreateFixture(connection, transaction, token + "M");
    var request = new CreateContractRequest
    {
        IssuerId = Guid.NewGuid(),
        ContractId = "MissingIssuer001",
        ApartmentId = f.Apartment1,
        ValidFrom = localDate,
        ValidTo = localDate.AddDays(20)
    };
    var result = await CreateService(db).CreateAsync(f.BuildingId, f.AdminId, request, CancellationToken.None);
    Check(!result.Succeeded && result.ErrorCode == "issuer_not_found", "Missing issuer was not rejected.");
});

async Task RejectDuplicateHolder() => await InTransaction(async (db, connection, transaction) =>
{
    var f = await CreateFixture(connection, transaction, token + "H");
    var service = CreateService(db);
    var first = await service.CreateAsync(f.BuildingId, f.AdminId,
        Request(f, "HolderFirst001", f.Apartment1, localDate, localDate.AddDays(10), f.NonAdminId),
        CancellationToken.None);
    Check(first.Succeeded, first.ErrorMessage ?? "Initial holder contract creation failed.");
    var second = await service.CreateAsync(f.BuildingId, f.AdminId,
        Request(f, "HolderSecond01", f.Apartment2, localDate, localDate.AddDays(10), f.NonAdminId),
        CancellationToken.None);
    Check(!second.Succeeded && second.ErrorCode == "holder_already_has_contract",
        "A user was allowed to hold two contracts in the same building.");
});


async Task RejectInvalidPeriod() => await InTransaction(async (db, connection, transaction) =>
{
    var f = await CreateFixture(connection, transaction, token + "V");
    var result = await CreateService(db).CreateAsync(f.BuildingId, f.AdminId,
        Request(f, "InvalidPeriod001", f.Apartment1, localDate.AddDays(5), localDate),
        CancellationToken.None);
    Check(!result.Succeeded && result.ErrorCode == "invalid_validity_period",
        "A validity period ending before it starts was not rejected.");
});

async Task RejectMissingHolder() => await InTransaction(async (db, connection, transaction) =>
{
    var f = await CreateFixture(connection, transaction, token + "Q");
    var request = new CreateContractRequest
    {
        IssuerId = f.IssuerId,
        ContractId = "MissingHolder001",
        ApartmentId = f.Apartment1,
        HolderUserId = Guid.NewGuid(),
        ValidFrom = localDate,
        ValidTo = localDate.AddDays(20)
    };
    var result = await CreateService(db).CreateAsync(f.BuildingId, f.AdminId, request, CancellationToken.None);
    Check(!result.Succeeded && result.ErrorCode == "holder_not_found",
        "A nonexistent contract holder was not rejected.");
});

ContractCreationService CreateService(BlueSkyDbContext db)
    => new(db, new ContractLifecycleCalculator(timeProvider), timeProvider);

CreateContractRequest Request(
    Fixture f, string code, Guid apartment, DateOnly from, DateOnly to, Guid? holder = null)
    => new() { IssuerId = f.IssuerId, ContractId = code, ApartmentId = apartment,
        HolderUserId = holder, ValidFrom = from, ValidTo = to };

async Task InTransaction(Func<BlueSkyDbContext, NpgsqlConnection, NpgsqlTransaction, Task> action)
{
    var options = new DbContextOptionsBuilder<BlueSkyDbContext>().UseNpgsql(connectionString).Options;
    await using var db = new BlueSkyDbContext(options);
    await using var efTransaction = await db.Database.BeginTransactionAsync();
    var connection = (NpgsqlConnection)db.Database.GetDbConnection();
    var transaction = (NpgsqlTransaction)efTransaction.GetDbTransaction();
    try { await action(db, connection, transaction); }
    finally { await efTransaction.RollbackAsync(); }
}

async Task<Fixture> CreateFixture(NpgsqlConnection connection, NpgsqlTransaction transaction, string suffix)
{
    var addressId = await ScalarGuid(connection, transaction, """
        INSERT INTO public.physical_addresses(country_code, postal_code, city, street_address)
        VALUES ('FI', '00100', 'Helsinki', @street) RETURNING id;
        """, ("street", $"CREATION-TEST-{suffix}"));
    var buildingId = await ScalarGuid(connection, transaction, """
        INSERT INTO public.buildings(physical_address_id, building_plate_number, name, status, timezone)
        VALUES (@address, @plate, 'Creation service test', 'active', 'Europe/Helsinki') RETURNING id;
        """, ("address", addressId), ("plate", $"CR-{suffix}"));
    var floorId = await ScalarGuid(connection, transaction,
        "INSERT INTO public.floors(building_id, floor_label) VALUES(@building, 'Floor 1') RETURNING id;",
        ("building", buildingId));
    var apartment1 = await ScalarGuid(connection, transaction,
        "INSERT INTO public.apartments(floor_id, apartment_number, status) VALUES(@floor, 'A-1', 'active') RETURNING id;",
        ("floor", floorId));
    var apartment2 = await ScalarGuid(connection, transaction,
        "INSERT INTO public.apartments(floor_id, apartment_number, status) VALUES(@floor, 'A-2', 'active') RETURNING id;",
        ("floor", floorId));
    var admin = await InsertUser(connection, transaction, $"creation-admin-{suffix}@example.invalid");
    var nonAdmin = await InsertUser(connection, transaction, $"creation-user-{suffix}@example.invalid");
    await using (var assignment = new NpgsqlCommand("""
        INSERT INTO public.building_admin_assignments(building_id, user_id, effective_from)
        VALUES (@building, @user, @effectiveFrom);
        """, connection, transaction))
    {
        assignment.Parameters.AddWithValue("building", buildingId);
        assignment.Parameters.AddWithValue("user", admin);
        assignment.Parameters.Add("effectiveFrom", NpgsqlDbType.TimestampTz).Value = timeProvider.GetUtcNow().AddDays(-1);
        await assignment.ExecuteNonQueryAsync();
    }
    var issuer = await ScalarGuid(connection, transaction,
        "INSERT INTO public.contract_issuers(name) VALUES(@name) RETURNING id;",
        ("name", $"Creation test issuer {suffix}"));
    return new Fixture(buildingId, apartment1, apartment2, admin, nonAdmin, issuer);
}

async Task<Guid> InsertUser(NpgsqlConnection connection, NpgsqlTransaction transaction, string email)
    => await ScalarGuid(connection, transaction,
        "INSERT INTO public.users(email, status) VALUES(@email, 'active') RETURNING id;",
        ("email", email));

async Task<Guid> ScalarGuid(
    NpgsqlConnection connection, NpgsqlTransaction transaction, string sql,
    params (string Name, object Value)[] parameters)
{
    await using var command = new NpgsqlCommand(sql, connection, transaction);
    foreach (var (name, value) in parameters) command.Parameters.AddWithValue(name, value);
    return (Guid)(await command.ExecuteScalarAsync())!;
}

void Check(bool condition, string message)
{
    if (!condition) throw new InvalidOperationException(message);
}

string Required(string name) => Environment.GetEnvironmentVariable(name)
    ?? throw new InvalidOperationException($"Required environment variable '{name}' is not configured.");

record Fixture(Guid BuildingId, Guid Apartment1, Guid Apartment2, Guid AdminId, Guid NonAdminId, Guid IssuerId);
