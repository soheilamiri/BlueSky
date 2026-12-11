using BlueSky.Api.Contracts.Assets;
using BlueSky.Api.Data;
using BlueSky.Api.Services.Assets;
using BlueSky.Api.Services.Contracts;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;
using Npgsql;

var connectionString = new NpgsqlConnectionStringBuilder
{
    Host = Required("DB_HOST"),
    Port = int.Parse(Environment.GetEnvironmentVariable("DB_PORT") ?? "5432"),
    Database = Required("DB_NAME"),
    Username = Required("DB_USER"),
    Password = Required("DB_PASSWORD"),
    Timeout = 10,
    CommandTimeout = 30,
    ApplicationName = "BlueSky.AssetAssignmentServiceCheck"
}.ConnectionString;

var timeProvider = TimeProvider.System;
var results = new List<(string Id, string Description, string Status, string Detail)>();
Console.WriteLine("__TESTS_STARTED__=true");

await Run(
    "AST-ASG-SVC-001",
    "Active building administrator assigns a ParkingSpace asset to a same-building contract",
    AssignParking);
await Run(
    "AST-ASG-SVC-002",
    "Active building administrator assigns a StorageUnit asset to a same-building contract",
    AssignStorage);
await Run(
    "AST-ASG-SVC-003",
    "User without an active building administrator assignment is forbidden",
    RejectUnauthorizedUser);
await Run(
    "AST-ASG-SVC-004",
    "General inventory asset cannot be assigned as parking",
    RejectWrongAssetType);
await Run(
    "AST-ASG-SVC-005",
    "Asset belonging to another building is not exposed for assignment",
    RejectCrossBuildingAsset);
await Run(
    "AST-ASG-SVC-006",
    "The same asset cannot have duplicate open assignments to the same contract",
    RejectDuplicateOpenAssignment);
await Run(
    "AST-ASG-SVC-007",
    "Closing an assignment preserves the row and a second close is rejected",
    CloseAssignmentAndPreserveHistory);
await Run(
    "AST-ASG-SVC-008",
    "Contract assignment listing returns both asset types and historical periods",
    ListAssignments);
await Run(
    "AST-ASG-SVC-009",
    "A Scheduled contract accepts an assignment effective within its future validity period",
    AssignScheduledContract);
await Run(
    "AST-ASG-SVC-010",
    "An expired contract is rejected even when its persisted status is stale",
    RejectEffectivelyExpiredContract);
await Run(
    "AST-ASG-SVC-011",
    "A revoked contract cannot receive a new asset assignment",
    RejectRevokedContract);
await Run(
    "AST-ASG-DB-001",
    "Database rejects a StorageUnit in the parking assignment table",
    DatabaseRejectsWrongAssetType);
await Run(
    "AST-ASG-DB-002",
    "Database rejects a cross-building asset reference",
    DatabaseRejectsCrossBuildingReference);
await Run(
    "AST-ASG-DB-003",
    "Database rejects an assignment period outside contract validity",
    DatabaseRejectsInvalidAssignmentPeriod);

Console.WriteLine();
Console.WriteLine("ASSET ASSIGNMENT SERVICE TEST SUMMARY");
Console.WriteLine("ID                 STATUS  DESCRIPTION");
foreach (var result in results)
{
    Console.WriteLine($"{result.Id,-18} {result.Status,-7} {result.Description}");
    if (!string.IsNullOrWhiteSpace(result.Detail))
        Console.WriteLine($"                   Detail: {result.Detail}");
}

var passed = results.Count(result => result.Status == "PASS");
var failed = results.Count(result => result.Status == "FAIL");
Console.WriteLine($"TOTAL: {passed}/{results.Count} PASS; {failed}/{results.Count} FAIL");
Environment.ExitCode = failed == 0 ? 0 : 1;

async Task AssignParking()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var service = new AssetAssignmentService(db, new ContractLifecycleCalculator(timeProvider), timeProvider);
        var result = await service.AssignParkingAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            new CreateAssetAssignmentRequest(fixture.ParkingAssetId, fixture.ValidFrom),
            CancellationToken.None);

        Check(result.Succeeded, result.ErrorMessage ?? "Parking assignment failed.");
        var response = result.Assignment!;

        Check(response.AssetId == fixture.ParkingAssetId, "Response has the wrong parking asset ID.");
        Check(response.AssetType == "ParkingSpace", "Response has the wrong asset type.");
        Check(response.ValidFrom == fixture.ValidFrom && response.ValidTo is null,
            "Response has an unexpected assignment period.");

        var persisted = await db.ContractParkingAssignments
            .AsNoTracking()
            .SingleOrDefaultAsync(item => item.Id == response.AssignmentId);

        Check(persisted is not null, "Parking assignment was not persisted.");
        Check(persisted!.BuildingId == fixture.BuildingId &&
              persisted.ContractId == fixture.ContractId &&
              persisted.ParkingSpaceId == fixture.ParkingAssetId,
            "Persisted parking assignment references incorrect records.");
    });
}

async Task AssignStorage()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var service = new AssetAssignmentService(db, new ContractLifecycleCalculator(timeProvider), timeProvider);
        var result = await service.AssignStorageAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            new CreateAssetAssignmentRequest(fixture.StorageAssetId, fixture.ValidFrom),
            CancellationToken.None);

        Check(result.Succeeded, result.ErrorMessage ?? "Storage assignment failed.");
        Check(result.Assignment!.AssetId == fixture.StorageAssetId,
            "Response has the wrong storage asset ID.");
        Check(result.Assignment.AssetType == "StorageUnit",
            "Response has the wrong asset type.");

        var persisted = await db.ContractStorageAssignments
            .AsNoTracking()
            .SingleOrDefaultAsync(item => item.Id == result.Assignment.AssignmentId);

        Check(persisted is not null &&
              persisted.StorageUnitId == fixture.StorageAssetId,
            "Storage assignment was not persisted correctly.");
    });
}

async Task RejectUnauthorizedUser()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var service = new AssetAssignmentService(db, new ContractLifecycleCalculator(timeProvider), timeProvider);
        var result = await service.AssignParkingAsync(
            fixture.BuildingId,
            fixture.ContractId,
            Guid.NewGuid(),
            new CreateAssetAssignmentRequest(fixture.ParkingAssetId, fixture.ValidFrom),
            CancellationToken.None);

        Check(!result.Succeeded && result.ErrorCode == "forbidden",
            $"Expected forbidden but received '{result.ErrorCode ?? "<null>"}'.");
        Check(!await db.ContractParkingAssignments
                .AnyAsync(item => item.BuildingId == fixture.BuildingId),
            "Unauthorized request created an assignment.");
    });
}

async Task RejectWrongAssetType()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var service = new AssetAssignmentService(db, new ContractLifecycleCalculator(timeProvider), timeProvider);
        var result = await service.AssignParkingAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            new CreateAssetAssignmentRequest(fixture.GeneralAssetId, fixture.ValidFrom),
            CancellationToken.None);

        Check(!result.Succeeded && result.ErrorCode == "asset_type_mismatch",
            $"Expected asset_type_mismatch but received '{result.ErrorCode ?? "<null>"}'.");
        Check(!await db.ContractParkingAssignments
                .AnyAsync(item => item.BuildingId == fixture.BuildingId),
            "Wrong asset type created a parking assignment.");
    });
}

async Task RejectCrossBuildingAsset()
{
    await WithFixture(async (db, connection, transaction, fixture) =>
    {
        var other = await CreateFixture(
            connection,
            transaction,
            $"CROSS-{Guid.NewGuid():N}");

        var service = new AssetAssignmentService(db, new ContractLifecycleCalculator(timeProvider), timeProvider);
        var result = await service.AssignParkingAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            new CreateAssetAssignmentRequest(other.ParkingAssetId, fixture.ValidFrom),
            CancellationToken.None);

        Check(!result.Succeeded && result.ErrorCode == "asset_not_found",
            $"Expected asset_not_found but received '{result.ErrorCode ?? "<null>"}'.");
    });
}

async Task RejectDuplicateOpenAssignment()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var service = new AssetAssignmentService(db, new ContractLifecycleCalculator(timeProvider), timeProvider);
        var request = new CreateAssetAssignmentRequest(
            fixture.ParkingAssetId,
            fixture.ValidFrom);

        var first = await service.AssignParkingAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            request,
            CancellationToken.None);
        Check(first.Succeeded, first.ErrorMessage ?? "First assignment failed.");

        var second = await service.AssignParkingAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            request,
            CancellationToken.None);

        Check(!second.Succeeded &&
              second.ErrorCode == "duplicate_asset_assignment",
            $"Expected duplicate_asset_assignment but received '{second.ErrorCode ?? "<null>"}'.");
        Check(await db.ContractParkingAssignments.CountAsync(
                item => item.BuildingId == fixture.BuildingId) == 1,
            "Duplicate assignment created a second history row.");
    });
}

async Task CloseAssignmentAndPreserveHistory()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var service = new AssetAssignmentService(db, new ContractLifecycleCalculator(timeProvider), timeProvider);
        var created = await service.AssignParkingAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            new CreateAssetAssignmentRequest(fixture.ParkingAssetId, fixture.ValidFrom),
            CancellationToken.None);
        Check(created.Succeeded, created.ErrorMessage ?? "Initial assignment failed.");

        var closeDate = fixture.ValidFrom.AddDays(10);
        var closed = await service.CloseParkingAsync(
            fixture.BuildingId,
            fixture.ContractId,
            created.Assignment!.AssignmentId,
            fixture.AdminId,
            new CloseAssetAssignmentRequest(closeDate),
            CancellationToken.None);

        Check(closed.Succeeded, closed.ErrorMessage ?? "Closing assignment failed.");
        Check(closed.Assignment!.ValidTo == closeDate,
            "The closed assignment has an incorrect ValidTo.");

        var persisted = await db.ContractParkingAssignments
            .AsNoTracking()
            .SingleAsync(item => item.Id == created.Assignment.AssignmentId);

        Check(persisted.ValidTo == closeDate,
            "Closing did not update the existing assignment history row.");
        Check(await db.ContractParkingAssignments.CountAsync(
                item => item.Id == created.Assignment.AssignmentId) == 1,
            "Closing deleted or duplicated the assignment row.");

        var secondClose = await service.CloseParkingAsync(
            fixture.BuildingId,
            fixture.ContractId,
            created.Assignment.AssignmentId,
            fixture.AdminId,
            new CloseAssetAssignmentRequest(closeDate.AddDays(1)),
            CancellationToken.None);

        Check(!secondClose.Succeeded &&
              secondClose.ErrorCode == "assignment_already_closed",
            $"Expected assignment_already_closed but received '{secondClose.ErrorCode ?? "<null>"}'.");
    });
}

async Task ListAssignments()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var service = new AssetAssignmentService(db, new ContractLifecycleCalculator(timeProvider), timeProvider);

        var parking = await service.AssignParkingAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            new CreateAssetAssignmentRequest(fixture.ParkingAssetId, fixture.ValidFrom),
            CancellationToken.None);
        var storage = await service.AssignStorageAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            new CreateAssetAssignmentRequest(fixture.StorageAssetId, fixture.ValidFrom),
            CancellationToken.None);

        Check(parking.Succeeded && storage.Succeeded,
            "Could not create both asset assignment types.");

        var list = await service.ListAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            CancellationToken.None);

        Check(list.Succeeded, list.ErrorMessage ?? "Assignment listing failed.");
        Check(list.Assignments!.Count == 2,
            $"Expected two assignments but received {list.Assignments.Count}.");
        Check(list.Assignments.Any(item =>
                item.AssetType == "ParkingSpace" &&
                item.AssetId == fixture.ParkingAssetId),
            "Parking assignment was absent from the list.");
        Check(list.Assignments.Any(item =>
                item.AssetType == "StorageUnit" &&
                item.AssetId == fixture.StorageAssetId),
            "Storage assignment was absent from the list.");
    });
}

async Task AssignScheduledContract()
{
    await WithFixture(async (db, connection, transaction, fixture) =>
    {
        var scheduledFrom = GetHelsinkiDate().AddDays(10);
        var scheduledTo = scheduledFrom.AddMonths(3);

        await using (var update = new NpgsqlCommand(
            """
            UPDATE public.contracts
            SET valid_from = @valid_from,
                valid_to = @valid_to,
                status = 'Active'
            WHERE id = @contract;
            """,
            connection,
            transaction))
        {
            update.Parameters.AddWithValue("valid_from", scheduledFrom);
            update.Parameters.AddWithValue("valid_to", scheduledTo);
            update.Parameters.AddWithValue("contract", fixture.ContractId);
            await update.ExecuteNonQueryAsync();
        }

        var service = new AssetAssignmentService(
            db, new ContractLifecycleCalculator(timeProvider), timeProvider);
        var result = await service.AssignParkingAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            new CreateAssetAssignmentRequest(fixture.ParkingAssetId, scheduledFrom),
            CancellationToken.None);

        Check(result.Succeeded,
            result.ErrorMessage ?? "A valid scheduled contract assignment was rejected.");
    });
}

async Task RejectEffectivelyExpiredContract()
{
    await WithFixture(async (db, connection, transaction, fixture) =>
    {
        var expiredFrom = GetHelsinkiDate().AddDays(-30);
        var expiredTo = GetHelsinkiDate().AddDays(-1);

        await using (var update = new NpgsqlCommand(
            """
            UPDATE public.contracts
            SET valid_from = @valid_from,
                valid_to = @valid_to,
                status = 'Active'
            WHERE id = @contract;
            """,
            connection,
            transaction))
        {
            update.Parameters.AddWithValue("valid_from", expiredFrom);
            update.Parameters.AddWithValue("valid_to", expiredTo);
            update.Parameters.AddWithValue("contract", fixture.ContractId);
            await update.ExecuteNonQueryAsync();
        }

        var service = new AssetAssignmentService(
            db, new ContractLifecycleCalculator(timeProvider), timeProvider);
        var result = await service.AssignParkingAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            new CreateAssetAssignmentRequest(fixture.ParkingAssetId, expiredFrom),
            CancellationToken.None);

        Check(!result.Succeeded && result.ErrorCode == "contract_not_assignable",
            $"Expected contract_not_assignable but received '{result.ErrorCode ?? "<null>"}'.");
        Check(!await db.ContractParkingAssignments.AnyAsync(
                item => item.ContractId == fixture.ContractId),
            "An assignment was created for an effectively expired contract.");
    });
}

async Task RejectRevokedContract()
{
    await WithFixture(async (db, connection, transaction, fixture) =>
    {
        await using (var update = new NpgsqlCommand(
            """
            UPDATE public.contracts
            SET status = 'Revoked',
                revoked_at = NOW(),
                revoked_by_user_id = @actor,
                revocation_reason = 'Asset assignment integration test'
            WHERE id = @contract;
            """,
            connection,
            transaction))
        {
            update.Parameters.AddWithValue("actor", fixture.AdminId);
            update.Parameters.AddWithValue("contract", fixture.ContractId);
            await update.ExecuteNonQueryAsync();
        }

        var service = new AssetAssignmentService(
            db, new ContractLifecycleCalculator(timeProvider), timeProvider);
        var result = await service.AssignStorageAsync(
            fixture.BuildingId,
            fixture.ContractId,
            fixture.AdminId,
            new CreateAssetAssignmentRequest(fixture.StorageAssetId, fixture.ValidFrom),
            CancellationToken.None);

        Check(!result.Succeeded && result.ErrorCode == "contract_not_assignable",
            $"Expected contract_not_assignable but received '{result.ErrorCode ?? "<null>"}'.");
        Check(!await db.ContractStorageAssignments.AnyAsync(
                item => item.ContractId == fixture.ContractId),
            "An assignment was created for a revoked contract.");
    });
}

async Task DatabaseRejectsWrongAssetType()
{
    await WithFixture(async (_, connection, transaction, fixture) =>
    {
        await using var command = new NpgsqlCommand(
            """
            INSERT INTO public.contract_parking_assignments
                (building_id, contract_id, parking_space_id, valid_from)
            VALUES (@building, @contract, @asset, @valid_from);
            """,
            connection,
            transaction);

        command.Parameters.AddWithValue("building", fixture.BuildingId);
        command.Parameters.AddWithValue("contract", fixture.ContractId);
        command.Parameters.AddWithValue("asset", fixture.StorageAssetId);
        command.Parameters.AddWithValue("valid_from", fixture.ValidFrom);

        var rejected = false;
        try
        {
            await command.ExecuteNonQueryAsync();
        }
        catch (PostgresException exception) when (exception.SqlState == "23514")
        {
            rejected = true;
        }

        Check(rejected,
            "PostgreSQL accepted a StorageUnit in contract_parking_assignments.");
    });
}

async Task DatabaseRejectsCrossBuildingReference()
{
    await WithFixture(async (_, connection, transaction, fixture) =>
    {
        var other = await CreateFixture(
            connection,
            transaction,
            $"FK-CROSS-{Guid.NewGuid():N}");

        await using var command = new NpgsqlCommand(
            """
            INSERT INTO public.contract_parking_assignments
                (building_id, contract_id, parking_space_id, valid_from)
            VALUES (@building, @contract, @asset, @valid_from);
            """,
            connection,
            transaction);

        command.Parameters.AddWithValue("building", fixture.BuildingId);
        command.Parameters.AddWithValue("contract", fixture.ContractId);
        command.Parameters.AddWithValue("asset", other.ParkingAssetId);
        command.Parameters.AddWithValue("valid_from", fixture.ValidFrom);

        var rejected = false;
        try
        {
            await command.ExecuteNonQueryAsync();
        }
        catch (PostgresException exception)
            when (exception.SqlState is "23503" or "23514")
        {
            rejected = true;
        }

        Check(rejected,
            "PostgreSQL accepted an asset from another building.");
    });
}

async Task DatabaseRejectsInvalidAssignmentPeriod()
{
    await WithFixture(async (_, connection, transaction, fixture) =>
    {
        await using var command = new NpgsqlCommand(
            """
            INSERT INTO public.contract_parking_assignments
                (building_id, contract_id, parking_space_id, valid_from)
            VALUES (@building, @contract, @asset, @valid_from);
            """,
            connection,
            transaction);

        command.Parameters.AddWithValue("building", fixture.BuildingId);
        command.Parameters.AddWithValue("contract", fixture.ContractId);
        command.Parameters.AddWithValue("asset", fixture.ParkingAssetId);
        command.Parameters.AddWithValue("valid_from", fixture.ValidFrom.AddYears(2));

        var rejected = false;
        try
        {
            await command.ExecuteNonQueryAsync();
        }
        catch (PostgresException exception) when (exception.SqlState == "23514")
        {
            rejected = true;
        }

        Check(rejected,
            "PostgreSQL accepted an assignment whose start date is after contract expiry.");
    });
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
            Guid.NewGuid().ToString("N"),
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
    var safeSuffix = suffix.Replace("-", "", StringComparison.Ordinal);
    var addressId = await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.physical_addresses
            (country_code, postal_code, city, street_address)
        VALUES ('FI', '00100', 'Helsinki', @street)
        RETURNING id;
        """,
        ("street", $"ASSET-ASSIGNMENT-TEST-{safeSuffix}"));

    var buildingId = await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.buildings
            (physical_address_id, building_plate_number, name, status, timezone)
        VALUES (@address, @plate, 'Asset assignment test building', 'active', 'Europe/Helsinki')
        RETURNING id;
        """,
        ("address", addressId),
        ("plate", $"AA{safeSuffix}"));

    var adminId = await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.users (email, status)
        VALUES (@email, 'active')
        RETURNING id;
        """,
        ("email", $"asset-assignment-admin-{safeSuffix}@example.invalid"));

    if (createAdminAssignment)
    {
        await using var adminCommand = new NpgsqlCommand(
            """
            INSERT INTO public.building_admin_assignments
                (building_id, user_id, effective_from, effective_to)
            VALUES (@building, @user, @effective_from, NULL);
            """,
            connection,
            transaction);

        adminCommand.Parameters.AddWithValue("building", buildingId);
        adminCommand.Parameters.AddWithValue("user", adminId);
        adminCommand.Parameters.AddWithValue(
            "effective_from",
            timeProvider.GetUtcNow().AddMinutes(-5));
        await adminCommand.ExecuteNonQueryAsync();
    }

    var floorId = await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.floors (building_id, floor_label)
        VALUES (@building, '1')
        RETURNING id;
        """,
        ("building", buildingId));

    var apartmentId = await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.apartments (floor_id, apartment_number, status)
        VALUES (@floor, 'A-001', 'Active')
        RETURNING id;
        """,
        ("floor", floorId));

    var issuerId = await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.contract_issuers (name)
        VALUES ('Asset assignment test issuer')
        RETURNING id;
        """);

    var validFrom = GetHelsinkiDate();
    var validTo = validFrom.AddYears(1);
    var contractId = await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.contracts
            (building_id, issuer_id, contract_id, normalized_contract_id,
             apartment_id, valid_from, valid_to, status)
        VALUES
            (@building, @issuer, @contract_code, @normalized_code,
             @apartment, @valid_from, @valid_to, 'Active')
        RETURNING id;
        """,
        ("building", buildingId),
        ("issuer", issuerId),
        ("contract_code", $"TEST{safeSuffix}"),
        ("normalized_code", $"TEST{safeSuffix}".ToUpperInvariant()),
        ("apartment", apartmentId),
        ("valid_from", validFrom),
        ("valid_to", validTo));

    var parkingAssetId = await CreateAsset(
        connection, transaction, buildingId, $"PARK-{safeSuffix}", "ParkingSpace");
    var storageAssetId = await CreateAsset(
        connection, transaction, buildingId, $"STOR-{safeSuffix}", "StorageUnit");
    var generalAssetId = await CreateAsset(
        connection, transaction, buildingId, $"GEN-{safeSuffix}", "General");

    return new Fixture(
        buildingId,
        adminId,
        contractId,
        parkingAssetId,
        storageAssetId,
        generalAssetId,
        validFrom);
}

async Task<Guid> CreateAsset(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    Guid buildingId,
    string assetCode,
    string assetType)
{
    return await ScalarGuid(
        connection,
        transaction,
        """
        INSERT INTO public.assets
            (building_id, asset_code, normalized_asset_code, name,
             asset_type, category, status)
        VALUES
            (@building, @asset_code, @normalized_code, @name,
             @asset_type, 'Other', 'Active')
        RETURNING id;
        """,
        ("building", buildingId),
        ("asset_code", assetCode),
        ("normalized_code", assetCode.ToUpperInvariant()),
        ("name", $"{assetType} assignment test asset"),
        ("asset_type", assetType));
}

DateOnly GetHelsinkiDate()
{
    var timezone = TimeZoneInfo.FindSystemTimeZoneById("Europe/Helsinki");
    var localNow = TimeZoneInfo.ConvertTime(timeProvider.GetUtcNow(), timezone);
    return DateOnly.FromDateTime(localNow.DateTime);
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

record Fixture(
    Guid BuildingId,
    Guid AdminId,
    Guid ContractId,
    Guid ParkingAssetId,
    Guid StorageAssetId,
    Guid GeneralAssetId,
    DateOnly ValidFrom);
