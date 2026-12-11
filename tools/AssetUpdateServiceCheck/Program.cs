using BlueSky.Api.Contracts.Assets;
using BlueSky.Api.Data;
using BlueSky.Api.Services.Assets;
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
    ApplicationName = "BlueSky.AssetUpdateServiceCheck"
}.ConnectionString;

var timeProvider = TimeProvider.System;
var results = new List<(string Id, string Description, string Status, string Detail)>();

await Run("AST-UPD-SVC-001", "Active administrator updates mutable asset fields and normalized asset code", UpdateAssetFields);
await Run("AST-UPD-SVC-002", "Lifecycle management accepts each approved asset status", UpdateEveryApprovedStatus);
await Run("AST-UPD-SVC-003", "Invalid status is rejected without changing the asset", RejectInvalidStatus);
await Run("AST-UPD-SVC-004", "Invalid asset code is rejected", RejectInvalidAssetCode);
await Run("AST-UPD-SVC-005", "Blank asset name is rejected", RejectBlankName);
await Run("AST-UPD-SVC-006", "Unsupported asset type is rejected", RejectUnsupportedType);
await Run("AST-UPD-SVC-007", "Unsupported category is rejected", RejectUnsupportedCategory);
await Run("AST-UPD-SVC-008", "User without active building administrator assignment is forbidden", RejectUnauthorizedUser);
await Run("AST-UPD-SVC-009", "Cross-building asset ID is not disclosed", RejectCrossBuildingAsset);
await Run("AST-UPD-SVC-010", "Nonexistent building is not found", RejectNonexistentBuilding);
await Run("AST-UPD-SVC-011", "Duplicate normalized asset code is rejected", RejectDuplicateAssetCode);
await Run("AST-UPD-SVC-012", "Asset type cannot change after assignment history exists", RejectTypeChangeAfterAssignment);
await Run("AST-UPD-DB-001", "Asset status history rejects updates", RejectStatusHistoryUpdate);
await Run("AST-UPD-DB-002", "Asset status history rejects deletes", RejectStatusHistoryDelete);

Console.WriteLine();
Console.WriteLine("ASSET UPDATE SERVICE TEST SUMMARY");
Console.WriteLine("ID                 STATUS  DESCRIPTION");
foreach (var result in results)
{
    Console.WriteLine($"{result.Id,-18} {result.Status,-7} {result.Description}");
    if (!string.IsNullOrWhiteSpace(result.Detail))
        Console.WriteLine($"                   Detail: {result.Detail}");
}

var passed = results.Count(x => x.Status == "PASS");
var failed = results.Count(x => x.Status == "FAIL");
Console.WriteLine($"TOTAL: {passed}/{results.Count} PASS; {failed}/{results.Count} FAIL");
Environment.ExitCode = failed == 0 ? 0 : 1;

async Task UpdateAssetFields()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var before = await db.Assets.AsNoTracking().SingleAsync(x => x.Id == fixture.AssetId);
        var service = new AssetUpdateService(db, timeProvider);
        var result = await service.UpdateAsync(
            fixture.BuildingId,
            fixture.AssetId,
            fixture.AdminId,
            new UpdateAssetRequest
            {
                AssetCode = "  update-cam-01  ",
                Name = "  Updated Entrance Camera  ",
                AssetType = "General",
                Category = "Safety",
                Description = "  Updated test description  ",
                Status = "UnderMaintenance"
            },
            CancellationToken.None);

        Check(result.Succeeded, result.ErrorMessage ?? "Asset update failed.");
        var response = result.Asset!;
        Check(response.AssetCode == "update-cam-01", "AssetCode was not trimmed.");
        Check(response.Name == "Updated Entrance Camera", "Name was not trimmed.");
        Check(response.AssetType == "General", "AssetType was not updated.");
        Check(response.Category == "Safety", "Category was not updated.");
        Check(response.Description == "Updated test description", "Description was not trimmed.");
        Check(response.Status == "UnderMaintenance", "Status was not updated.");
        Check(response.CreatedAt == before.CreatedAt, "CreatedAt changed during update.");
        Check(response.UpdatedAt >= before.UpdatedAt, "UpdatedAt did not advance.");

        var persisted = await db.Assets.AsNoTracking().SingleAsync(x => x.Id == fixture.AssetId);
        Check(persisted.NormalizedAssetCode == "UPDATE-CAM-01",
            "NormalizedAssetCode was not updated to uppercase.");
        Check(persisted.Status == "UnderMaintenance", "Updated status was not persisted.");

        var history = await db.AssetStatusHistory
            .AsNoTracking()
            .SingleOrDefaultAsync(item => item.AssetId == fixture.AssetId);

        Check(history is not null, "The status change was not recorded in asset_status_history.");
        Check(history!.BuildingId == fixture.BuildingId &&
              history.PreviousStatus == "Active" &&
              history.NewStatus == "UnderMaintenance" &&
              history.ChangedByUserId == fixture.AdminId,
            "The status-history row does not match the actual change and administrator.");
        Check(history.ChangedAt == response.UpdatedAt,
            "The history event timestamp does not match the asset update timestamp.");
    });
}

async Task UpdateEveryApprovedStatus()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var service = new AssetUpdateService(db, timeProvider);
        foreach (var status in new[] { "Active", "UnderMaintenance", "Inactive", "Retired" })
        {
            var result = await service.UpdateAsync(
                fixture.BuildingId,
                fixture.AssetId,
                fixture.AdminId,
                ValidRequest(status),
                CancellationToken.None);

            Check(result.Succeeded, result.ErrorMessage ?? $"Status '{status}' was rejected.");
            Check(result.Asset!.Status == status,
                $"Expected status '{status}', received '{result.Asset.Status}'.");
        }

        var persisted = await db.Assets.AsNoTracking().SingleAsync(x => x.Id == fixture.AssetId);
        Check(persisted.Status == "Retired", "Final lifecycle status was not persisted.");

        var history = await db.AssetStatusHistory
            .AsNoTracking()
            .Where(item => item.AssetId == fixture.AssetId)
            .OrderBy(item => item.ChangedAt)
            .ThenBy(item => item.Id)
            .ToListAsync();

        Check(history.Count == 3,
            $"Expected three actual status-change events (the initial Active no-op must not create one), received {history.Count}.");
        Check(history[0].PreviousStatus == "Active" &&
              history[0].NewStatus == "UnderMaintenance" &&
              history[1].PreviousStatus == "UnderMaintenance" &&
              history[1].NewStatus == "Inactive" &&
              history[2].PreviousStatus == "Inactive" &&
              history[2].NewStatus == "Retired",
            "Status-history events do not preserve the actual lifecycle sequence.");
    });
}

async Task RejectInvalidStatus()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var service = new AssetUpdateService(db, timeProvider);
        var result = await service.UpdateAsync(
            fixture.BuildingId,
            fixture.AssetId,
            fixture.AdminId,
            ValidRequest("Disposed"),
            CancellationToken.None);

        Check(!result.Succeeded && result.ErrorCode == "invalid_asset_status",
            $"Expected invalid_asset_status but received '{result.ErrorCode ?? "<null>"}'.");
        var persisted = await db.Assets.AsNoTracking().SingleAsync(x => x.Id == fixture.AssetId);
        Check(persisted.Status == "Active", "Invalid status changed the stored asset.");
    });
}

async Task RejectInvalidAssetCode()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var result = await new AssetUpdateService(db, timeProvider).UpdateAsync(
            fixture.BuildingId, fixture.AssetId, fixture.AdminId,
            ValidRequest("Active") with { AssetCode = "BAD CODE" },
            CancellationToken.None);
        Check(!result.Succeeded && result.ErrorCode == "invalid_asset_code",
            $"Expected invalid_asset_code but received '{result.ErrorCode ?? "<null>"}'.");
    });
}

async Task RejectBlankName()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var result = await new AssetUpdateService(db, timeProvider).UpdateAsync(
            fixture.BuildingId, fixture.AssetId, fixture.AdminId,
            ValidRequest("Active") with { Name = "   " },
            CancellationToken.None);
        Check(!result.Succeeded && result.ErrorCode == "invalid_asset_name",
            $"Expected invalid_asset_name but received '{result.ErrorCode ?? "<null>"}'.");
    });
}

async Task RejectUnsupportedType()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var result = await new AssetUpdateService(db, timeProvider).UpdateAsync(
            fixture.BuildingId, fixture.AssetId, fixture.AdminId,
            ValidRequest("Active") with { AssetType = "Vehicle" },
            CancellationToken.None);
        Check(!result.Succeeded && result.ErrorCode == "invalid_asset_type",
            $"Expected invalid_asset_type but received '{result.ErrorCode ?? "<null>"}'.");
    });
}

async Task RejectUnsupportedCategory()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var result = await new AssetUpdateService(db, timeProvider).UpdateAsync(
            fixture.BuildingId, fixture.AssetId, fixture.AdminId,
            ValidRequest("Active") with { Category = "Miscellaneous" },
            CancellationToken.None);
        Check(!result.Succeeded && result.ErrorCode == "invalid_asset_category",
            $"Expected invalid_asset_category but received '{result.ErrorCode ?? "<null>"}'.");
    });
}

async Task RejectUnauthorizedUser()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var result = await new AssetUpdateService(db, timeProvider).UpdateAsync(
            fixture.BuildingId, fixture.AssetId, Guid.NewGuid(),
            ValidRequest("Inactive"),
            CancellationToken.None);
        Check(!result.Succeeded && result.ErrorCode == "forbidden",
            $"Expected forbidden but received '{result.ErrorCode ?? "<null>"}'.");
        var persisted = await db.Assets.AsNoTracking().SingleAsync(x => x.Id == fixture.AssetId);
        Check(persisted.Status == "Active", "Unauthorized request changed the asset.");
    });
}

async Task RejectCrossBuildingAsset()
{
    await WithFixture(async (db, connection, transaction, fixture) =>
    {
        var other = await CreateFixture(connection, transaction, $"OTHER-{Guid.NewGuid():N}");
        var result = await new AssetUpdateService(db, timeProvider).UpdateAsync(
            fixture.BuildingId, other.AssetId, fixture.AdminId,
            ValidRequest("Inactive"),
            CancellationToken.None);
        Check(!result.Succeeded && result.ErrorCode == "asset_not_found",
            $"Expected asset_not_found but received '{result.ErrorCode ?? "<null>"}'.");
    });
}

async Task RejectNonexistentBuilding()
{
    await WithFixture(async (db, _, _, fixture) =>
    {
        var result = await new AssetUpdateService(db, timeProvider).UpdateAsync(
            Guid.NewGuid(), fixture.AssetId, fixture.AdminId,
            ValidRequest("Inactive"),
            CancellationToken.None);
        Check(!result.Succeeded && result.ErrorCode == "building_not_found",
            $"Expected building_not_found but received '{result.ErrorCode ?? "<null>"}'.");
    });
}

async Task RejectDuplicateAssetCode()
{
    await WithFixture(async (db, connection, transaction, fixture) =>
    {
        await InsertAsset(connection, transaction, fixture.BuildingId, "DUPLICATE-01", "Existing asset");
        var result = await new AssetUpdateService(db, timeProvider).UpdateAsync(
            fixture.BuildingId, fixture.AssetId, fixture.AdminId,
            ValidRequest("Active") with { AssetCode = "duplicate-01" },
            CancellationToken.None);
        Check(!result.Succeeded && result.ErrorCode == "duplicate_asset_code",
            $"Expected duplicate_asset_code but received '{result.ErrorCode ?? "<null>"}'.");
    });
}

async Task RejectTypeChangeAfterAssignment()
{
    await WithFixture(async (db, connection, transaction, fixture) =>
    {
        var parkingAssetId = await InsertAsset(
            connection, transaction, fixture.BuildingId, "ASSIGNED-PARK-01",
            "Assigned parking space", "ParkingSpace");
        var contractId = await CreateContract(connection, transaction, fixture);
        await using (var assignment = new NpgsqlCommand(
            """
            INSERT INTO public.contract_parking_assignments
                (building_id, contract_id, parking_space_id, valid_from)
            VALUES (@building, @contract, @asset, @valid_from);
            """, connection, transaction))
        {
            assignment.Parameters.AddWithValue("building", fixture.BuildingId);
            assignment.Parameters.AddWithValue("contract", contractId);
            assignment.Parameters.AddWithValue("asset", parkingAssetId);
            assignment.Parameters.AddWithValue("valid_from", GetHelsinkiDate());
            await assignment.ExecuteNonQueryAsync();
        }

        var result = await new AssetUpdateService(db, timeProvider).UpdateAsync(
            fixture.BuildingId, parkingAssetId, fixture.AdminId,
            ValidRequest("Active") with { AssetType = "StorageUnit" },
            CancellationToken.None);
        Check(!result.Succeeded && result.ErrorCode == "asset_type_in_use",
            $"Expected asset_type_in_use but received '{result.ErrorCode ?? "<null>"}'.");
    });
}

async Task RejectStatusHistoryUpdate()
{
    await WithFixture(async (db, connection, transaction, fixture) =>
    {
        await InsertHistoryRow(connection, transaction, fixture);

        var rejected = false;
        try
        {
            await using var command = new NpgsqlCommand(
                """
                UPDATE public.asset_status_history
                SET new_status = 'Inactive'
                WHERE asset_id = @asset;
                """,
                connection,
                transaction);
            command.Parameters.AddWithValue("asset", fixture.AssetId);
            await command.ExecuteNonQueryAsync();
        }
        catch (PostgresException exception) when (exception.SqlState == "55000")
        {
            rejected = true;
        }

        Check(rejected, "PostgreSQL allowed an update to append-only asset status history.");
    });
}

async Task RejectStatusHistoryDelete()
{
    await WithFixture(async (db, connection, transaction, fixture) =>
    {
        await InsertHistoryRow(connection, transaction, fixture);

        var rejected = false;
        try
        {
            await using var command = new NpgsqlCommand(
                """
                DELETE FROM public.asset_status_history
                WHERE asset_id = @asset;
                """,
                connection,
                transaction);
            command.Parameters.AddWithValue("asset", fixture.AssetId);
            await command.ExecuteNonQueryAsync();
        }
        catch (PostgresException exception) when (exception.SqlState == "55000")
        {
            rejected = true;
        }

        Check(rejected, "PostgreSQL allowed deletion from append-only asset status history.");
    });
}

async Task InsertHistoryRow(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    Fixture fixture)
{
    await using var command = new NpgsqlCommand(
        """
        INSERT INTO public.asset_status_history
            (building_id, asset_id, previous_status, new_status, changed_by_user_id)
        VALUES
            (@building, @asset, 'Active', 'Inactive', @actor);
        """,
        connection,
        transaction);

    command.Parameters.AddWithValue("building", fixture.BuildingId);
    command.Parameters.AddWithValue("asset", fixture.AssetId);
    command.Parameters.AddWithValue("actor", fixture.AdminId);
    await command.ExecuteNonQueryAsync();
}

UpdateAssetRequest ValidRequest(string status)
    => new()
    {
        AssetCode = "ASSET-UPDATE-01",
        Name = "Asset update test fixture",
        AssetType = "General",
        Category = "IT",
        Description = "Asset update integration fixture",
        Status = status
    };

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
            connection, transaction, Guid.NewGuid().ToString("N"), createAdminAssignment);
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
    var safe = suffix.Replace("-", "", StringComparison.Ordinal);
    var addressId = await ScalarGuid(
        connection, transaction,
        """
        INSERT INTO public.physical_addresses
            (country_code, postal_code, city, street_address)
        VALUES ('FI', '00100', 'Helsinki', @street)
        RETURNING id;
        """,
        ("street", $"ASSET-UPDATE-TEST-{safe}"));

    var buildingId = await ScalarGuid(
        connection, transaction,
        """
        INSERT INTO public.buildings
            (physical_address_id, building_plate_number, name, status, timezone)
        VALUES (@address, @plate, 'Asset update test building', 'active', 'Europe/Helsinki')
        RETURNING id;
        """,
        ("address", addressId),
        ("plate", $"AU{safe}"));

    var adminId = await ScalarGuid(
        connection, transaction,
        """
        INSERT INTO public.users (email, status)
        VALUES (@email, 'active')
        RETURNING id;
        """,
        ("email", $"asset-update-admin-{safe}@example.invalid"));

    if (createAdminAssignment)
    {
        await using var assignment = new NpgsqlCommand(
            """
            INSERT INTO public.building_admin_assignments
                (building_id, user_id, effective_from, effective_to)
            VALUES (@building, @user, @effective_from, NULL);
            """, connection, transaction);
        assignment.Parameters.AddWithValue("building", buildingId);
        assignment.Parameters.AddWithValue("user", adminId);
        assignment.Parameters.AddWithValue("effective_from", timeProvider.GetUtcNow().AddMinutes(-5));
        await assignment.ExecuteNonQueryAsync();
    }

    var assetId = await InsertAsset(
        connection, transaction, buildingId, $"UPDATE-{safe}", "Asset update test fixture");
    return new Fixture(buildingId, adminId, assetId);
}

async Task<Guid> InsertAsset(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    Guid buildingId,
    string assetCode,
    string name,
    string assetType = "General")
{
    return await ScalarGuid(
        connection, transaction,
        """
        INSERT INTO public.assets
            (building_id, asset_code, normalized_asset_code, name,
             asset_type, category, description, status)
        VALUES
            (@building, @code, @normalized, @name,
             @asset_type, 'Other', 'Asset update integration fixture', 'Active')
        RETURNING id;
        """,
        ("building", buildingId),
        ("code", assetCode),
        ("normalized", assetCode.ToUpperInvariant()),
        ("name", name),
        ("asset_type", assetType));
}

async Task<Guid> CreateContract(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    Fixture fixture)
{
    var floorId = await ScalarGuid(
        connection, transaction,
        """
        INSERT INTO public.floors (building_id, floor_label)
        VALUES (@building, '1')
        RETURNING id;
        """,
        ("building", fixture.BuildingId));
    var apartmentId = await ScalarGuid(
        connection, transaction,
        """
        INSERT INTO public.apartments (floor_id, apartment_number, status)
        VALUES (@floor, 'A-001', 'Active')
        RETURNING id;
        """,
        ("floor", floorId));
    var issuerId = await ScalarGuid(
        connection, transaction,
        """
        INSERT INTO public.contract_issuers (name)
        VALUES ('Asset update test issuer')
        RETURNING id;
        """);

    var validFrom = GetHelsinkiDate();
    var contractCode = $"UPDTEST{Guid.NewGuid():N}";
    return await ScalarGuid(
        connection, transaction,
        """
        INSERT INTO public.contracts
            (building_id, issuer_id, contract_id, normalized_contract_id,
             apartment_id, valid_from, valid_to, status)
        VALUES
            (@building, @issuer, @contract_id, @normalized,
             @apartment, @valid_from, @valid_to, 'Active')
        RETURNING id;
        """,
        ("building", fixture.BuildingId),
        ("issuer", issuerId),
        ("contract_id", contractCode),
        ("normalized", contractCode.ToUpperInvariant()),
        ("apartment", apartmentId),
        ("valid_from", validFrom),
        ("valid_to", validFrom.AddYears(1)));
}

DateOnly GetHelsinkiDate()
{
    var timezone = TimeZoneInfo.FindSystemTimeZoneById("Europe/Helsinki");
    return DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(timeProvider.GetUtcNow(), timezone).DateTime);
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
    => Environment.GetEnvironmentVariable(name)
       ?? throw new InvalidOperationException($"Required environment variable '{name}' is not configured.");

record Fixture(Guid BuildingId, Guid AdminId, Guid AssetId);
