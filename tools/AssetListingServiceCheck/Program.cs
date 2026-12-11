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

Console.WriteLine("__TESTS_STARTED__=true");

await Run(
    "AST-LIST-001",
    "Active building administrator receives only the requested building's assets in asset-code order",
    ListsOnlyRequestedBuildingAssets);
await Run(
    "AST-LIST-002",
    "Building administrator receives an empty collection when the building has no assets",
    ReturnsEmptyCollection);
await Run(
    "AST-LIST-003",
    "User without an active building administrator assignment is forbidden",
    RejectsNonAdministrator);
await Run(
    "AST-LIST-004",
    "Administrator of another building cannot list the target building's assets",
    RejectsAdministratorFromAnotherBuilding);
await Run(
    "AST-LIST-005",
    "Listing assets for a nonexistent building returns building_not_found",
    RejectsNonexistentBuilding);
await Run(
    "AST-LIST-006",
    "Empty building or acting-user identifiers are rejected",
    RejectsEmptyIdentifiers);

Console.WriteLine();
Console.WriteLine("ASSET LISTING SERVICE TEST SUMMARY");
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

async Task ListsOnlyRequestedBuildingAssets()
{
    await WithFixture(async (db, connection, transaction, fixture) =>
    {
        var first = await InsertAsset(
            connection, transaction, fixture.BuildingId, "LIST-Z-01", "Zebra Camera");
        var second = await InsertAsset(
            connection, transaction, fixture.BuildingId, "LIST-A-01", "Access Controller");
        var otherBuilding = await CreateFixture(
            connection, transaction, $"OTHER-{Guid.NewGuid():N}");
        await InsertAsset(
            connection, transaction, otherBuilding.BuildingId, "OTHER-01", "Other Building Asset");

        var service = new AssetListingService(db, timeProvider);
        var result = await service.ListAsync(
            fixture.BuildingId, fixture.AdminId, CancellationToken.None);

        Check(result.Succeeded, result.ErrorMessage ?? "Listing did not succeed.");
        var assets = result.Assets!;
        Check(assets.Count == 2, $"Expected 2 assets, received {assets.Count}.");
        Check(assets[0].Id == second && assets[1].Id == first,
            "Assets were not ordered by AssetCode.");
        Check(assets.All(asset => asset.BuildingId == fixture.BuildingId),
            "The result included an asset from another building.");
        Check(assets[0].AssetCode == "LIST-A-01" &&
              assets[0].Name == "Access Controller" &&
              assets[0].Status == "Active",
            "The returned asset fields do not match the stored asset.");
    });
}

async Task ReturnsEmptyCollection()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var service = new AssetListingService(db, timeProvider);
        var result = await service.ListAsync(
            fixture.BuildingId, fixture.AdminId, CancellationToken.None);

        Check(result.Succeeded, result.ErrorMessage ?? "Empty listing did not succeed.");
        Check(result.Assets is not null && result.Assets.Count == 0,
            "An asset-free building must return an empty collection.");
    });
}

async Task RejectsNonAdministrator()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var service = new AssetListingService(db, timeProvider);
        var result = await service.ListAsync(
            fixture.BuildingId, Guid.NewGuid(), CancellationToken.None);

        Check(!result.Succeeded, "A user without an assignment was authorized.");
        Check(result.ErrorCode == "forbidden",
            $"Expected 'forbidden', received '{result.ErrorCode ?? "<null>"}'.");
        Check(result.Assets is null, "A forbidden result unexpectedly contained assets.");
    }, createAdminAssignment: false);
}

async Task RejectsAdministratorFromAnotherBuilding()
{
    await WithFixture(async (db, connection, transaction, fixture) =>
    {
        var otherBuilding = await CreateFixture(
            connection, transaction, $"CROSS-{Guid.NewGuid():N}");
        await InsertAsset(
            connection, transaction, fixture.BuildingId, "CROSS-TARGET-01", "Target Asset");

        var service = new AssetListingService(db, timeProvider);
        var result = await service.ListAsync(
            fixture.BuildingId, otherBuilding.AdminId, CancellationToken.None);

        Check(!result.Succeeded, "An administrator from another building was authorized.");
        Check(result.ErrorCode == "forbidden",
            $"Expected 'forbidden', received '{result.ErrorCode ?? "<null>"}'.");
    });
}

async Task RejectsNonexistentBuilding()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var service = new AssetListingService(db, timeProvider);
        var result = await service.ListAsync(
            Guid.NewGuid(), fixture.AdminId, CancellationToken.None);

        Check(!result.Succeeded, "A nonexistent building unexpectedly succeeded.");
        Check(result.ErrorCode == "building_not_found",
            $"Expected 'building_not_found', received '{result.ErrorCode ?? "<null>"}'.");
    });
}

async Task RejectsEmptyIdentifiers()
{
    var options = new DbContextOptionsBuilder<BlueSkyDbContext>()
        .UseNpgsql(connectionString)
        .Options;

    await using var db = new BlueSkyDbContext(options);
    var service = new AssetListingService(db, timeProvider);

    var emptyBuilding = await service.ListAsync(
        Guid.Empty, Guid.NewGuid(), CancellationToken.None);
    Check(!emptyBuilding.Succeeded && emptyBuilding.ErrorCode == "invalid_request",
        "An empty building ID was not rejected as invalid_request.");

    var emptyUser = await service.ListAsync(
        Guid.NewGuid(), Guid.Empty, CancellationToken.None);
    Check(!emptyUser.Succeeded && emptyUser.ErrorCode == "invalid_request",
        "An empty acting-user ID was not rejected as invalid_request.");
}

async Task WithFixture(
    Func<BlueSkyDbContext, NpgsqlConnection, NpgsqlTransaction, Fixture, Task> action,
    bool createAdminAssignment = true)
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
        var fixture = await CreateFixture(
            connection,
            transaction,
            $"LIST-{Guid.NewGuid():N}",
            createAdminAssignment);
        await action(db, connection, transaction, fixture);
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
        ("street", $"ASSET-LIST-TEST-{suffix}"));

    var buildingId = await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.buildings
            (physical_address_id, building_plate_number, name, status, timezone)
        VALUES (@address, @plate, 'Asset listing test building', 'active', 'Europe/Helsinki')
        RETURNING id;
        """,
        ("address", addressId),
        ("plate", $"AL-{suffix}"));

    var adminId = await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.users (email, status)
        VALUES (@email, 'active')
        RETURNING id;
        """,
        ("email", $"asset-list-admin-{suffix}@example.invalid"));

    if (createAdminAssignment)
    {
        await using var assignment = new NpgsqlCommand(
            """
            INSERT INTO public.building_admin_assignments
                (building_id, user_id, effective_from, effective_to)
            VALUES (@building, @user, @effectiveFrom, NULL);
            """,
            connection,
            transaction);

        assignment.Parameters.AddWithValue("building", buildingId);
        assignment.Parameters.AddWithValue("user", adminId);
        assignment.Parameters.AddWithValue(
            "effectiveFrom", timeProvider.GetUtcNow().AddMinutes(-5));
        await assignment.ExecuteNonQueryAsync();
    }

    return new Fixture(buildingId, adminId);
}

async Task<Guid> InsertAsset(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    Guid buildingId,
    string assetCode,
    string name)
{
    return await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.assets
            (building_id, asset_code, normalized_asset_code, name,
             asset_type, category, description, status)
        VALUES
            (@building, @code, @normalizedCode, @name,
             'General', 'IT', 'Asset listing integration fixture', 'Active')
        RETURNING id;
        """,
        ("building", buildingId),
        ("code", assetCode),
        ("normalizedCode", assetCode.ToUpperInvariant()),
        ("name", name));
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
