using BlueSky.Api.Contracts.Assets;
using BlueSky.Api.Data;
using BlueSky.Api.Services.Assets;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;
using Npgsql;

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
var results = new List<(string Id, string Description, string Status, string Detail)>();

await Run(
    "AST-SVC-001",
    "Active building administrator registers and persists a valid asset",
    RegisterValidAsset);
await Run(
    "AST-SVC-002",
    "User without an active building administrator assignment is forbidden from registering an asset",
    RejectUserWithoutActiveAssignment);

Console.WriteLine();
Console.WriteLine("ASSET REGISTRATION SERVICE TEST SUMMARY");
Console.WriteLine("ID             STATUS  DESCRIPTION");
foreach (var result in results)
{
    Console.WriteLine($"{result.Id,-14} {result.Status,-7} {result.Description}");
    if (!string.IsNullOrWhiteSpace(result.Detail))
        Console.WriteLine($"               Detail: {result.Detail}");
}

var passed = results.Count(result => result.Status == "PASS");
var failed = results.Count(result => result.Status == "FAIL");
Console.WriteLine($"TOTAL: {passed}/{results.Count} PASS; {failed}/{results.Count} FAIL");
Environment.ExitCode = failed == 0 ? 0 : 1;

async Task RegisterValidAsset()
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
        var suffix = Guid.NewGuid().ToString("N");
        var fixture = await CreateFixture(connection, transaction, suffix);
        var service = new AssetRegistrationService(db, timeProvider);

        var result = await service.RegisterAsync(
            fixture.BuildingId,
            fixture.AdminId,
            new CreateAssetRequest
            {
                AssetCode = "  cam-entrance-01  ",
                Name = "  Main Entrance Camera  ",
                AssetType = "General",
                Category = "IT",
                Description = "  Main entrance security camera  ",
                Status = " "
            },
            CancellationToken.None);

        Check(result.Succeeded, result.ErrorMessage ?? "Asset registration did not succeed.");
        var response = result.Asset!;

        Check(response.BuildingId == fixture.BuildingId,
            "The response contains an incorrect BuildingId.");
        Check(response.AssetCode == "cam-entrance-01",
            "AssetCode was not trimmed before persistence.");
        Check(response.Name == "Main Entrance Camera",
            "Asset name was not trimmed before persistence.");
        Check(response.AssetType == "General", "AssetType was not preserved.");
        Check(response.Category == "IT", "Category was not preserved.");
        Check(response.Description == "Main entrance security camera",
            "Description was not trimmed before persistence.");
        Check(response.Status == "Active", "Blank status did not default to Active.");

        var persisted = await db.Assets
            .AsNoTracking()
            .SingleOrDefaultAsync(asset => asset.Id == response.Id);

        Check(persisted is not null, "The asset row was not persisted.");
        Check(persisted!.BuildingId == fixture.BuildingId,
            "The persisted asset belongs to the wrong building.");
        Check(persisted.AssetCode == "cam-entrance-01",
            "The persisted AssetCode is incorrect.");
        Check(persisted.NormalizedAssetCode == "CAM-ENTRANCE-01",
            "NormalizedAssetCode was not stored in uppercase.");
        Check(persisted.Status == "Active",
            "The persisted default status is not Active.");
        Check(await db.Assets.CountAsync(asset => asset.BuildingId == fixture.BuildingId) == 1,
            "Expected exactly one asset row for the test building.");
        Check(persisted.CreatedAt == response.CreatedAt &&
              persisted.UpdatedAt == response.UpdatedAt,
            "Response timestamps do not match the persisted asset.");

        Console.WriteLine($"Verified asset ID: {response.Id}");
    }
    finally
    {
        await efTransaction.RollbackAsync();
    }
}


async Task RejectUserWithoutActiveAssignment()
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
        var suffix = Guid.NewGuid().ToString("N");
        var fixture = await CreateFixture(
            connection,
            transaction,
            suffix,
            createAdminAssignment: false);
        var service = new AssetRegistrationService(db, timeProvider);

        var result = await service.RegisterAsync(
            fixture.BuildingId,
            fixture.AdminId,
            new CreateAssetRequest
            {
                AssetCode = "UNAUTHORIZED-ASSET-01",
                Name = "Unauthorized Asset",
                AssetType = "General",
                Category = "IT"
            },
            CancellationToken.None);

        Check(!result.Succeeded,
            "Registration unexpectedly succeeded without an active building-admin assignment.");
        Check(result.ErrorCode == "forbidden",
            $"Expected error code 'forbidden' but received '{result.ErrorCode ?? "<null>"}'.");
        Check(result.Asset is null,
            "A forbidden registration unexpectedly returned an asset.");

        var persistedCount = await db.Assets
            .AsNoTracking()
            .CountAsync(asset => asset.BuildingId == fixture.BuildingId);

        Check(persistedCount == 0,
            $"Expected no asset rows after forbidden registration, but found {persistedCount}.");
    }
    finally
    {
        await efTransaction.RollbackAsync();
    }
}

async Task<Fixture> CreateFixture(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    string suffix,
    bool createAdminAssignment = true)
{
    var addressId = await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.physical_addresses
            (country_code, postal_code, city, street_address)
        VALUES ('FI', '00100', 'Helsinki', @street)
        RETURNING id;
        """,
        ("street", $"ASSET-REGISTRATION-TEST-{suffix}"));

    var buildingId = await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.buildings
            (physical_address_id, building_plate_number, name, status, timezone)
        VALUES (@address, @plate, 'Asset registration test building', 'active', 'Europe/Helsinki')
        RETURNING id;
        """,
        ("address", addressId),
        ("plate", $"AS-{suffix}"));

    var adminId = await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.users (email, status)
        VALUES (@email, 'active')
        RETURNING id;
        """,
        ("email", $"asset-admin-{suffix}@example.invalid"));

    if (createAdminAssignment)
    {
        await using var assignment = new NpgsqlCommand(
            """
            INSERT INTO public.building_admin_assignments
                (building_id, user_id, effective_from)
            VALUES (@building, @user, @effectiveFrom);
            """,
            connection,
            transaction);
    
        assignment.Parameters.AddWithValue("building", buildingId);
        assignment.Parameters.AddWithValue("user", adminId);
        assignment.Parameters.AddWithValue(
            "effectiveFrom",
            timeProvider.GetUtcNow().AddMinutes(-5));
    
        await assignment.ExecuteNonQueryAsync();
    }

    return new Fixture(buildingId, adminId);
}

async Task<Guid> ScalarGuid(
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

void Check(bool condition, string message)
{
    if (!condition)
        throw new InvalidOperationException(message);
}

string Required(string name)
{
    return Environment.GetEnvironmentVariable(name)
        ?? throw new InvalidOperationException(
            $"Required environment variable '{name}' is not configured.");
}

record Fixture(Guid BuildingId, Guid AdminId);
