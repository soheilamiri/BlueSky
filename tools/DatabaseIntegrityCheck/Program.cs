using BlueSky.Api.Data;
using BlueSky.Api.Domain.Buildings;
using BlueSky.Api.Services.Buildings;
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

var options = new DbContextOptionsBuilder<BlueSkyDbContext>()
    .UseNpgsql(connectionString)
    .Options;

var runStartedAt = DateTimeOffset.UtcNow;
var runToken = Guid.NewGuid().ToString("N");
Console.WriteLine($"Started at (UTC): {runStartedAt:O}");
var results = new List<(string Id, string Description, string Status, string Detail)>();

await Run("DB-TXN-001", "Address insert is rolled back when the subsequent building write fails",
    TransactionRollbackAsync);
await Run("DB-FK-001", "Reject a building that references a nonexistent physical address",
    ForeignKeyAsync);
await Run("DB-UNI-001", "Reject duplicate building plate numbers at the same address",
    UniquePlateAsync);
await Run("DB-ADDR-001", "Resolve case and whitespace variants to one normalized address",
    AddressNormalizationAsync);
await Run("DB-CON-001", "Resolve eight concurrent equivalent address requests to one row",
    AddressConcurrencyAsync);
await Run("DB-CHK-001", "Reject a physical address with an invalid country-code format",
    CheckConstraintAsync);
await Run("DB-DEL-001", "Prevent deletion of a physical address referenced by a building",
    DeleteRestrictionAsync);

Console.WriteLine();
Console.WriteLine("DATABASE INTEGRITY TEST SUMMARY");
Console.WriteLine("ID             STATUS  DESCRIPTION");
foreach (var result in results)
{
    Console.WriteLine($"{result.Id,-14} {result.Status,-7} {result.Description}");
    if (!string.IsNullOrWhiteSpace(result.Detail))
        Console.WriteLine($"               Detail: {result.Detail}");
}

var passed = results.Count(x => x.Status == "PASS");
var failed = results.Count(x => x.Status == "FAIL");
Console.WriteLine($"TOTAL: {passed}/7 PASS; {failed}/7 FAIL");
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

async Task TransactionRollbackAsync()
{
    var street = $"DBTEST-TXN-{runToken}";
    Guid addressId;
    await using (var db = new BlueSkyDbContext(options))
    {
        await using var tx = await db.Database.BeginTransactionAsync();
        var resolver = new PhysicalAddressResolver(db);
        addressId = await resolver.ResolveIdAsync(Address(street), CancellationToken.None);

        var connection = (NpgsqlConnection)db.Database.GetDbConnection();
        await using var command = new NpgsqlCommand(
            """
            INSERT INTO public.buildings
                (physical_address_id, building_plate_number, name, status, timezone)
            VALUES
                (@addressId, @plate, @name, '', @timezone);
            """,
            connection,
            (NpgsqlTransaction?)db.Database.CurrentTransaction?.GetDbTransaction());
        command.Parameters.AddWithValue("addressId", addressId);
        command.Parameters.AddWithValue("plate", $"TXN-{runToken}");
        command.Parameters.AddWithValue("name", "Database Integrity Rollback");
        command.Parameters.AddWithValue("timezone", "Europe/Helsinki");

        var rejected = false;
        try { await command.ExecuteNonQueryAsync(); }
        catch (PostgresException ex) when (ex.SqlState == PostgresErrorCodes.CheckViolation
                                           && ex.ConstraintName == "ck_buildings_status")
        {
            rejected = true;
        }

        if (!rejected)
            throw new InvalidOperationException("The intentionally invalid building write was not rejected by the CHECK constraint.");

        await tx.RollbackAsync();
    }

    await using var verify = new NpgsqlConnection(connectionString);
    await verify.OpenAsync();
    await using var check = new NpgsqlCommand(
        "SELECT COUNT(*) FROM public.physical_addresses WHERE id = @id;", verify);
    check.Parameters.AddWithValue("id", addressId);
    var count = (long)(await check.ExecuteScalarAsync() ?? -1L);
    if (count != 0)
        throw new InvalidOperationException($"Expected rolled-back address count 0; found {count}.");
}

async Task ForeignKeyAsync()
{
    await using var connection = new NpgsqlConnection(connectionString);
    await connection.OpenAsync();
    await using var tx = await connection.BeginTransactionAsync();
    var rejected = false;
    try
    {
        await using var command = new NpgsqlCommand(
            """
            INSERT INTO public.buildings
                (physical_address_id, building_plate_number, name, status, timezone)
            VALUES (@missingId, @plate, 'FK test', 'active', 'Europe/Helsinki');
            """, connection, tx);
        command.Parameters.AddWithValue("missingId", Guid.NewGuid());
        command.Parameters.AddWithValue("plate", $"FK-{runToken}");
        await command.ExecuteNonQueryAsync();
    }
    catch (PostgresException ex) when (ex.SqlState == PostgresErrorCodes.ForeignKeyViolation
                                       && ex.ConstraintName == "fk_buildings_physical_address")
    {
        rejected = true;
    }
    finally { await tx.RollbackAsync(); }

    if (!rejected)
        throw new InvalidOperationException("The database accepted a building with a nonexistent physical_address_id.");
}

async Task UniquePlateAsync()
{
    await using var connection = new NpgsqlConnection(connectionString);
    await connection.OpenAsync();
    await using var tx = await connection.BeginTransactionAsync();
    try
    {
        var addressId = await InsertAddressAsync(connection, tx, $"DBTEST-UNI-{runToken}");
        await InsertBuildingAsync(connection, tx, addressId, $"UNI-{runToken}");
        var rejected = false;
        try { await InsertBuildingAsync(connection, tx, addressId, $"UNI-{runToken}"); }
        catch (PostgresException ex) when (ex.SqlState == PostgresErrorCodes.UniqueViolation
                                           && ex.ConstraintName == "uq_buildings_address_plate")
        { rejected = true; }

        if (!rejected)
            throw new InvalidOperationException("The duplicate plate was not rejected by uq_buildings_address_plate.");
    }
    finally { await tx.RollbackAsync(); }
}

async Task AddressNormalizationAsync()
{
    var street = $"DBTEST-ADDR-{runToken}";
    await using var db = new BlueSkyDbContext(options);
    await using var tx = await db.Database.BeginTransactionAsync();
    var resolver = new PhysicalAddressResolver(db);
    var first = await resolver.ResolveIdAsync(Address(street), CancellationToken.None);
    var second = await resolver.ResolveIdAsync(new PhysicalAddress
    {
        CountryCode = "fi",
        PostalCode = "00100",
        City = "HELSINKI",
        Region = "",
        StreetAddress = street.ToUpperInvariant(),
        AddressLine2 = "   "
    }, CancellationToken.None);

    if (first != second)
        throw new InvalidOperationException($"Equivalent addresses returned different IDs ({first} vs {second}).");

    var count = await db.PhysicalAddresses.CountAsync(x => x.Id == first);
    if (count != 1)
        throw new InvalidOperationException($"Expected exactly one address row; found {count}.");

    await tx.RollbackAsync();
}

async Task AddressConcurrencyAsync()
{
    var street = $"DBTEST-CON-{runToken}";
    Guid[] ids;
    try
    {
        ids = await Task.WhenAll(Enumerable.Range(0, 8).Select(async index =>
        {
            await using var db = new BlueSkyDbContext(options);
            var resolver = new PhysicalAddressResolver(db);
            return await resolver.ResolveIdAsync(new PhysicalAddress
            {
                CountryCode = index % 2 == 0 ? "FI" : "fi",
                PostalCode = "00100",
                City = index % 2 == 0 ? "Helsinki" : "HELSINKI",
                Region = index % 2 == 0 ? null : "",
                StreetAddress = index % 2 == 0 ? street : street.ToUpperInvariant(),
                AddressLine2 = index % 2 == 0 ? null : " "
            }, CancellationToken.None);
        }));
        if (ids.Distinct().Count() != 1)
            throw new InvalidOperationException("Concurrent requests returned more than one address ID.");

        await using var verify = new NpgsqlConnection(connectionString);
        await verify.OpenAsync();
        await using var command = new NpgsqlCommand(
            "SELECT COUNT(*) FROM public.physical_addresses WHERE id = @id;", verify);
        command.Parameters.AddWithValue("id", ids[0]);
        var count = (long)(await command.ExecuteScalarAsync() ?? -1L);
        if (count != 1)
            throw new InvalidOperationException($"Expected one persisted address row; found {count}.");
    }
    finally
    {
        await using var cleanup = new NpgsqlConnection(connectionString);
        await cleanup.OpenAsync();
        await using var command = new NpgsqlCommand(
            "DELETE FROM public.physical_addresses WHERE lower(btrim(street_address)) = lower(btrim(@street));", cleanup);
        command.Parameters.AddWithValue("street", street);
        await command.ExecuteNonQueryAsync();
    }
}

async Task CheckConstraintAsync()
{
    await using var connection = new NpgsqlConnection(connectionString);
    await connection.OpenAsync();
    await using var tx = await connection.BeginTransactionAsync();
    var rejected = false;
    try
    {
        await using var command = new NpgsqlCommand(
            """
            INSERT INTO public.physical_addresses
                (country_code, city, street_address)
            VALUES ('F1', 'Test City', @street);
            """, connection, tx);
        command.Parameters.AddWithValue("street", $"DBTEST-CHK-{runToken}");
        await command.ExecuteNonQueryAsync();
    }
    catch (PostgresException ex) when (ex.SqlState == PostgresErrorCodes.CheckViolation
                                       && ex.ConstraintName == "ck_physical_addresses_country_code")
    { rejected = true; }
    finally { await tx.RollbackAsync(); }

    if (!rejected)
        throw new InvalidOperationException("Invalid country-code format was not rejected by the expected CHECK constraint.");
}

async Task DeleteRestrictionAsync()
{
    await using var connection = new NpgsqlConnection(connectionString);
    await connection.OpenAsync();
    await using var tx = await connection.BeginTransactionAsync();
    try
    {
        var addressId = await InsertAddressAsync(connection, tx, $"DBTEST-DEL-{runToken}");
        await InsertBuildingAsync(connection, tx, addressId, $"DEL-{runToken}");
        var rejected = false;
        try
        {
            await using var command = new NpgsqlCommand(
                "DELETE FROM public.physical_addresses WHERE id = @id;", connection, tx);
            command.Parameters.AddWithValue("id", addressId);
            await command.ExecuteNonQueryAsync();
        }
        catch (PostgresException ex) when (ex.SqlState == "23001"
                                           && ex.ConstraintName == "fk_buildings_physical_address")
        { rejected = true; }

        if (!rejected)
            throw new InvalidOperationException("Expected PostgreSQL RESTRICT violation (SQLSTATE 23001) from fk_buildings_physical_address when deleting a referenced address.");
    }
    finally { await tx.RollbackAsync(); }
}

async Task<Guid> InsertAddressAsync(NpgsqlConnection connection, NpgsqlTransaction tx, string street)
{
    await using var command = new NpgsqlCommand(
        """
        INSERT INTO public.physical_addresses
            (country_code, postal_code, city, street_address)
        VALUES ('FI', '00100', 'Helsinki', @street)
        RETURNING id;
        """, connection, tx);
    command.Parameters.AddWithValue("street", street);
    return (Guid)(await command.ExecuteScalarAsync())!;
}

async Task InsertBuildingAsync(NpgsqlConnection connection, NpgsqlTransaction tx, Guid addressId, string plate)
{
    await using var command = new NpgsqlCommand(
        """
        INSERT INTO public.buildings
            (physical_address_id, building_plate_number, name, status, timezone)
        VALUES (@addressId, @plate, 'Integrity test building', 'active', 'Europe/Helsinki');
        """, connection, tx);
    command.Parameters.AddWithValue("addressId", addressId);
    command.Parameters.AddWithValue("plate", plate);
    await command.ExecuteNonQueryAsync();
}

PhysicalAddress Address(string street) => new()
{
    CountryCode = "FI",
    PostalCode = "00100",
    City = "Helsinki",
    StreetAddress = street
};

string Required(string name) =>
    Environment.GetEnvironmentVariable(name)
    ?? throw new InvalidOperationException($"Required environment variable '{name}' is not configured.");
