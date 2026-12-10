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

var results = new List<(string Id, string Description, string Status, string Detail)>();

await Run(
    "AST-DB-FK-001",
    "Reject an asset that references a nonexistent building",
    RejectMissingBuildingAsync);
await Run(
    "AST-DB-CHK-001",
    "Reject asset codes that contain invalid characters or separators",
    RejectMalformedAssetCodeAsync);
await Run(
    "AST-DB-CHK-002",
    "Reject an asset code whose normalized value is not uppercase",
    RejectInvalidNormalizationAsync);
await Run(
    "AST-DB-CHK-003",
    "Reject blank or whitespace-only asset names",
    RejectBlankAssetNameAsync);
await Run(
    "AST-DB-CHK-004",
    "Reject unsupported asset types",
    RejectUnsupportedAssetTypeAsync);
await Run(
    "AST-DB-CHK-005",
    "Reject unsupported asset categories",
    RejectUnsupportedCategoryAsync);
await Run(
    "AST-DB-CHK-006",
    "Reject unsupported asset statuses",
    RejectUnsupportedStatusAsync);
await Run(
    "AST-DB-DEL-001",
    "Prevent deleting a building that still has registered assets",
    PreventBuildingDeleteWithAssetsAsync);

Console.WriteLine();
Console.WriteLine("ASSET DATABASE INTEGRITY TEST SUMMARY");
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

async Task RejectMissingBuildingAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        await ExpectPostgresAsync(
            async () => await InsertAssetAsync(
                connection,
                transaction,
                Guid.NewGuid(),
                "MISSING-BUILDING-01",
                "MISSING-BUILDING-01"),
            "23503",
            "fk_assets_building");
    });
}

async Task RejectMalformedAssetCodeAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var buildingId = await CreateBuildingAsync(connection, transaction);
        await ExpectPostgresAsync(
            async () => await InsertAssetAsync(
                connection,
                transaction,
                buildingId,
                "BAD--CODE",
                "BAD--CODE"),
            "23514",
            "ck_assets_asset_code");
    });
}

async Task RejectInvalidNormalizationAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var buildingId = await CreateBuildingAsync(connection, transaction);
        await ExpectPostgresAsync(
            async () => await InsertAssetAsync(
                connection,
                transaction,
                buildingId,
                "lowercase-code",
                "lowercase-code"),
            "23514",
            "ck_assets_normalized_asset_code");
    });
}

async Task RejectBlankAssetNameAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var buildingId = await CreateBuildingAsync(connection, transaction);
        await ExpectPostgresAsync(
            async () => await InsertAssetAsync(
                connection,
                transaction,
                buildingId,
                "BLANK-NAME-01",
                "BLANK-NAME-01",
                name: "   "),
            "23514",
            "ck_assets_name");
    });
}

async Task RejectUnsupportedAssetTypeAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var buildingId = await CreateBuildingAsync(connection, transaction);
        await ExpectPostgresAsync(
            async () => await InsertAssetAsync(
                connection,
                transaction,
                buildingId,
                "INVALID-TYPE-01",
                "INVALID-TYPE-01",
                assetType: "Vehicle"),
            "23514",
            "ck_assets_type");
    });
}

async Task RejectUnsupportedCategoryAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var buildingId = await CreateBuildingAsync(connection, transaction);
        await ExpectPostgresAsync(
            async () => await InsertAssetAsync(
                connection,
                transaction,
                buildingId,
                "INVALID-CATEGORY-01",
                "INVALID-CATEGORY-01",
                category: "Security"),
            "23514",
            "ck_assets_category");
    });
}

async Task RejectUnsupportedStatusAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var buildingId = await CreateBuildingAsync(connection, transaction);
        await ExpectPostgresAsync(
            async () => await InsertAssetAsync(
                connection,
                transaction,
                buildingId,
                "INVALID-STATUS-01",
                "INVALID-STATUS-01",
                status: "Disposed"),
            "23514",
            "ck_assets_status");
    });
}

async Task PreventBuildingDeleteWithAssetsAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var buildingId = await CreateBuildingAsync(connection, transaction);
        await InsertAssetAsync(
            connection,
            transaction,
            buildingId,
            "BUILDING-DELETE-01",
            "BUILDING-DELETE-01");

        await ExpectPostgresAsync(async () =>
        {
            await using var command = new NpgsqlCommand(
                "DELETE FROM public.buildings WHERE id = @buildingId;",
                connection,
                transaction);
            command.Parameters.AddWithValue("buildingId", buildingId);
            await command.ExecuteNonQueryAsync();
        }, "23001", "fk_assets_building");
    });
}

async Task InTransactionAsync(
    Func<NpgsqlConnection, NpgsqlTransaction, Task> action)
{
    await using var connection = new NpgsqlConnection(connectionString);
    await connection.OpenAsync();
    await using var transaction = await connection.BeginTransactionAsync();

    try
    {
        await action(connection, transaction);
    }
    finally
    {
        await transaction.RollbackAsync();
    }
}

async Task<Guid> CreateBuildingAsync(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction)
{
    var suffix = Guid.NewGuid().ToString("N");

    await using var addressCommand = new NpgsqlCommand(
        """
        INSERT INTO public.physical_addresses
            (country_code, postal_code, city, street_address)
        VALUES ('FI', '00100', 'Helsinki', @street)
        RETURNING id;
        """,
        connection,
        transaction);
    addressCommand.Parameters.AddWithValue("street", $"ASSET-DB-TEST-{suffix}");
    var addressId = (Guid)(await addressCommand.ExecuteScalarAsync())!;

    await using var buildingCommand = new NpgsqlCommand(
        """
        INSERT INTO public.buildings
            (physical_address_id, building_plate_number, name, status, timezone)
        VALUES (@addressId, @plate, 'Asset database integrity test', 'active', 'Europe/Helsinki')
        RETURNING id;
        """,
        connection,
        transaction);
    buildingCommand.Parameters.AddWithValue("addressId", addressId);
    buildingCommand.Parameters.AddWithValue("plate", $"ADB-{suffix}");

    return (Guid)(await buildingCommand.ExecuteScalarAsync())!;
}

async Task InsertAssetAsync(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    Guid buildingId,
    string assetCode,
    string normalizedAssetCode,
    string name = "Asset database integrity test",
    string assetType = "General",
    string category = "Other",
    string status = "Active")
{
    await using var command = new NpgsqlCommand(
        """
        INSERT INTO public.assets
            (building_id, asset_code, normalized_asset_code, name,
             asset_type, category, status)
        VALUES
            (@buildingId, @assetCode, @normalizedAssetCode, @name,
             @assetType, @category, @status);
        """,
        connection,
        transaction);

    command.Parameters.AddWithValue("buildingId", buildingId);
    command.Parameters.AddWithValue("assetCode", assetCode);
    command.Parameters.AddWithValue("normalizedAssetCode", normalizedAssetCode);
    command.Parameters.AddWithValue("name", name);
    command.Parameters.AddWithValue("assetType", assetType);
    command.Parameters.AddWithValue("category", category);
    command.Parameters.AddWithValue("status", status);

    await command.ExecuteNonQueryAsync();
}

async Task ExpectPostgresAsync(
    Func<Task> action,
    string expectedSqlState,
    string expectedConstraint)
{
    try
    {
        await action();
    }
    catch (PostgresException exception)
    {
        if (!string.Equals(exception.SqlState, expectedSqlState, StringComparison.Ordinal))
            throw new InvalidOperationException(
                $"Expected SQLSTATE {expectedSqlState}; received {exception.SqlState} ({exception.MessageText}).");

        if (!string.Equals(exception.ConstraintName, expectedConstraint, StringComparison.Ordinal))
            throw new InvalidOperationException(
                $"Expected constraint '{expectedConstraint}'; received '{exception.ConstraintName ?? "<none>"}'.");

        return;
    }

    throw new InvalidOperationException(
        $"Expected PostgreSQL to reject the statement with SQLSTATE {expectedSqlState} " +
        $"and constraint '{expectedConstraint}', but it succeeded.");
}

string Required(string name) =>
    Environment.GetEnvironmentVariable(name)
    ?? throw new InvalidOperationException(
        $"Required environment variable '{name}' is not configured.");
