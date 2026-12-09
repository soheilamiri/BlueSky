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
var results = new List<(string Id, string Description, string Status, string Detail)>();

Console.WriteLine($"Started at (UTC): {DateTimeOffset.UtcNow:O}");
await Run("CON-ID-001", "Reject case-normalized duplicate Contract IDs within one building", BuildingScopedIdUniquenessAsync);
await Run("CON-ID-002", "Allow the same Contract ID in different buildings", CrossBuildingIdAsync);
await Run("CON-CHK-001", "Reject Contract IDs containing characters other than ASCII letters and digits", ContractIdFormatAsync);
await Run("CON-CHK-002", "Reject a contract whose expiry precedes its start date", ValidityPeriodAsync);
await Run("CON-BLD-001", "Reject a contract whose apartment belongs to another building", ApartmentBuildingIntegrityAsync);
await Run("CON-OVL-001", "Reject overlapping contract periods for the same apartment", ApartmentPeriodOverlapAsync);
await Run("CON-HLD-001", "Reject assigning one holder to two contracts in the same building", HolderUniquenessAsync);
await Run("CON-REN-001", "Reject renewal history whose new expiry is not later than its previous expiry", RenewalDateValidationAsync);
await Run("CON-REN-002", "Prevent updates to append-only contract renewal history", RenewalHistoryImmutabilityAsync);
await Run("CON-GRD-001", "Prevent moving a contracted apartment or floor to another building", BuildingStructureProtectionAsync);

Console.WriteLine();
Console.WriteLine("CONTRACT DATABASE INTEGRITY TEST SUMMARY");
Console.WriteLine("ID             STATUS  DESCRIPTION");
foreach (var result in results)
{
    Console.WriteLine($"{result.Id,-14} {result.Status,-7} {result.Description}");
    if (!string.IsNullOrWhiteSpace(result.Detail))
        Console.WriteLine($"               Detail: {result.Detail}");
}

var passed = results.Count(x => x.Status == "PASS");
var failed = results.Count(x => x.Status == "FAIL");
Console.WriteLine($"TOTAL: {passed}/10 PASS; {failed}/10 FAIL");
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

async Task BuildingScopedIdUniquenessAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction);
        await InsertContractAsync(connection, transaction, fixture, fixture.ApartmentOne,
            "LeaseA100", "LEASEA100");

        await ExpectPostgresAsync(
            () => InsertContractAsync(connection, transaction, fixture, fixture.ApartmentTwo,
                "leasea100", "LEASEA100"),
            "23505",
            "uq_contracts_building_normalized_contract_id");
    });
}

async Task CrossBuildingIdAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction);
        await InsertContractAsync(connection, transaction, fixture, fixture.ApartmentOne,
            "Shared2026", "SHARED2026", buildingId: fixture.BuildingOne);
        await InsertContractAsync(connection, transaction, fixture, fixture.ApartmentThree,
            "Shared2026", "SHARED2026", buildingId: fixture.BuildingTwo);
    });
}

async Task ContractIdFormatAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction);
        await ExpectPostgresAsync(
            () => InsertContractAsync(connection, transaction, fixture, fixture.ApartmentOne,
                "LEASE-100", "LEASE-100"),
            "23514",
            "ck_contracts_contract_id");
    });
}

async Task ValidityPeriodAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction);
        await ExpectPostgresAsync(
            () => InsertContractAsync(connection, transaction, fixture, fixture.ApartmentOne,
                "BADDATE1", "BADDATE1",
                validFrom: new DateOnly(2026, 12, 31),
                validTo: new DateOnly(2026, 12, 30)),
            "23514",
            "ck_contracts_validity_period");
    });
}

async Task ApartmentBuildingIntegrityAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction);
        await ExpectPostgresAsync(
            () => InsertContractAsync(connection, transaction, fixture, fixture.ApartmentThree,
                "WRONGBLD1", "WRONGBLD1", buildingId: fixture.BuildingOne),
            "23514",
            expectedMessage: "does not belong to building");
    });
}

async Task ApartmentPeriodOverlapAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction);
        await InsertContractAsync(connection, transaction, fixture, fixture.ApartmentOne,
            "PERIOD001", "PERIOD001",
            validFrom: new DateOnly(2026, 1, 1),
            validTo: new DateOnly(2026, 12, 31));

        await ExpectPostgresAsync(
            () => InsertContractAsync(connection, transaction, fixture, fixture.ApartmentOne,
                "PERIOD002", "PERIOD002",
                validFrom: new DateOnly(2026, 12, 31),
                validTo: new DateOnly(2027, 12, 31)),
            "23P01",
            "ex_contracts_apartment_effective_period_no_overlap");
    });
}

async Task HolderUniquenessAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction);
        await InsertContractAsync(connection, transaction, fixture, fixture.ApartmentOne,
            "HOLDER001", "HOLDER001", holderUserId: fixture.UserOne);

        await ExpectPostgresAsync(
            () => InsertContractAsync(connection, transaction, fixture, fixture.ApartmentTwo,
                "HOLDER002", "HOLDER002", holderUserId: fixture.UserOne),
            "23505",
            "uq_contracts_building_holder_user");
    });
}

async Task RenewalDateValidationAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction);
        var contractId = await InsertContractAsync(connection, transaction, fixture, fixture.ApartmentOne,
            "RENEW001", "RENEW001",
            validFrom: new DateOnly(2026, 1, 1),
            validTo: new DateOnly(2026, 12, 31));

        await ExpectPostgresAsync(
            () => InsertRenewalAsync(connection, transaction, contractId, fixture.UserOne,
                new DateOnly(2026, 12, 31), new DateOnly(2026, 12, 31)),
            "23514",
            "ck_contract_renewal_history_dates");
    });
}

async Task RenewalHistoryImmutabilityAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction);
        var contractId = await InsertContractAsync(connection, transaction, fixture, fixture.ApartmentOne,
            "RENEW002", "RENEW002",
            validFrom: new DateOnly(2026, 1, 1),
            validTo: new DateOnly(2026, 12, 31));
        var renewalId = await InsertRenewalAsync(connection, transaction, contractId, fixture.UserOne,
            new DateOnly(2026, 12, 31), new DateOnly(2027, 12, 31));

        await ExpectPostgresAsync(async () =>
        {
            await using var command = new NpgsqlCommand(
                "UPDATE public.contract_renewal_history SET new_valid_to = DATE '2028-12-31' WHERE id = @id;",
                connection, transaction);
            command.Parameters.AddWithValue("id", renewalId);
            await command.ExecuteNonQueryAsync();
        }, "55000", expectedMessage: "immutable");
    });
}

async Task BuildingStructureProtectionAsync()
{
    await InTransactionAsync(async (connection, transaction) =>
    {
        var fixture = await CreateFixtureAsync(connection, transaction);
        await InsertContractAsync(connection, transaction, fixture, fixture.ApartmentOne,
            "STRUCT001", "STRUCT001");

        await ExpectPostgresAsync(async () =>
        {
            await using var command = new NpgsqlCommand(
                "UPDATE public.apartments SET floor_id = @targetFloor WHERE id = @apartment;",
                connection, transaction);
            command.Parameters.AddWithValue("targetFloor", fixture.FloorTwo);
            command.Parameters.AddWithValue("apartment", fixture.ApartmentOne);
            await command.ExecuteNonQueryAsync();
        }, "23514", expectedMessage: "cannot be moved to a floor in another building");
    });
}

async Task InTransactionAsync(Func<NpgsqlConnection, NpgsqlTransaction, Task> action)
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

async Task<Fixture> CreateFixtureAsync(NpgsqlConnection connection, NpgsqlTransaction transaction)
{
    var addressOne = await InsertAddressAsync(connection, transaction, $"CONTRACT-TEST-A-{runToken}");
    var addressTwo = await InsertAddressAsync(connection, transaction, $"CONTRACT-TEST-B-{runToken}");
    var buildingOne = await InsertBuildingAsync(connection, transaction, addressOne, $"CA-{runToken}");
    var buildingTwo = await InsertBuildingAsync(connection, transaction, addressTwo, $"CB-{runToken}");
    var floorOne = await InsertFloorAsync(connection, transaction, buildingOne, "Floor 1");
    var floorTwo = await InsertFloorAsync(connection, transaction, buildingTwo, "Floor 1");
    var apartmentOne = await InsertApartmentAsync(connection, transaction, floorOne, "A-1");
    var apartmentTwo = await InsertApartmentAsync(connection, transaction, floorOne, "A-2");
    var apartmentThree = await InsertApartmentAsync(connection, transaction, floorTwo, "B-1");
    var userOne = await InsertUserAsync(connection, transaction, $"contract-test-{runToken}@example.invalid");
    var issuerId = await InsertIssuerAsync(connection, transaction, $"Contract test issuer {runToken}");

    return new Fixture(buildingOne, buildingTwo, floorOne, floorTwo,
        apartmentOne, apartmentTwo, apartmentThree, userOne, issuerId);
}

async Task<Guid> InsertAddressAsync(NpgsqlConnection connection, NpgsqlTransaction transaction, string street)
{
    await using var command = new NpgsqlCommand(
        """
        INSERT INTO public.physical_addresses
            (country_code, postal_code, city, street_address)
        VALUES ('FI', '00100', 'Helsinki', @street)
        RETURNING id;
        """, connection, transaction);
    command.Parameters.AddWithValue("street", street);
    return (Guid)(await command.ExecuteScalarAsync())!;
}

async Task<Guid> InsertBuildingAsync(NpgsqlConnection connection, NpgsqlTransaction transaction, Guid addressId, string plate)
{
    await using var command = new NpgsqlCommand(
        """
        INSERT INTO public.buildings
            (physical_address_id, building_plate_number, name, status, timezone)
        VALUES (@addressId, @plate, 'Contract integrity test', 'active', 'Europe/Helsinki')
        RETURNING id;
        """, connection, transaction);
    command.Parameters.AddWithValue("addressId", addressId);
    command.Parameters.AddWithValue("plate", plate);
    return (Guid)(await command.ExecuteScalarAsync())!;
}

async Task<Guid> InsertFloorAsync(NpgsqlConnection connection, NpgsqlTransaction transaction, Guid buildingId, string label)
{
    await using var command = new NpgsqlCommand(
        "INSERT INTO public.floors (building_id, floor_label) VALUES (@buildingId, @label) RETURNING id;",
        connection, transaction);
    command.Parameters.AddWithValue("buildingId", buildingId);
    command.Parameters.AddWithValue("label", label);
    return (Guid)(await command.ExecuteScalarAsync())!;
}

async Task<Guid> InsertApartmentAsync(NpgsqlConnection connection, NpgsqlTransaction transaction, Guid floorId, string number)
{
    await using var command = new NpgsqlCommand(
        "INSERT INTO public.apartments (floor_id, apartment_number, status) VALUES (@floorId, @number, 'active') RETURNING id;",
        connection, transaction);
    command.Parameters.AddWithValue("floorId", floorId);
    command.Parameters.AddWithValue("number", number);
    return (Guid)(await command.ExecuteScalarAsync())!;
}

async Task<Guid> InsertUserAsync(NpgsqlConnection connection, NpgsqlTransaction transaction, string email)
{
    await using var command = new NpgsqlCommand(
        "INSERT INTO public.users (email, status) VALUES (@email, 'active') RETURNING id;",
        connection, transaction);
    command.Parameters.AddWithValue("email", email);
    return (Guid)(await command.ExecuteScalarAsync())!;
}

async Task<Guid> InsertIssuerAsync(NpgsqlConnection connection, NpgsqlTransaction transaction, string name)
{
    await using var command = new NpgsqlCommand(
        "INSERT INTO public.contract_issuers (name) VALUES (@name) RETURNING id;",
        connection, transaction);
    command.Parameters.AddWithValue("name", name);
    return (Guid)(await command.ExecuteScalarAsync())!;
}

async Task<Guid> InsertContractAsync(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    Fixture fixture,
    Guid apartmentId,
    string contractId,
    string normalizedContractId,
    Guid? buildingId = null,
    Guid? holderUserId = null,
    DateOnly? validFrom = null,
    DateOnly? validTo = null)
{
    await using var command = new NpgsqlCommand(
        """
        INSERT INTO public.contracts
            (building_id, issuer_id, contract_id, normalized_contract_id,
             apartment_id, holder_user_id, valid_from, valid_to, status)
        VALUES
            (@buildingId, @issuerId, @contractId, @normalizedContractId,
             @apartmentId, @holderUserId, @validFrom, @validTo, 'Active')
        RETURNING id;
        """, connection, transaction);

    command.Parameters.AddWithValue("buildingId", buildingId ?? fixture.BuildingOne);
    command.Parameters.AddWithValue("issuerId", fixture.IssuerId);
    command.Parameters.AddWithValue("contractId", contractId);
    command.Parameters.AddWithValue("normalizedContractId", normalizedContractId);
    command.Parameters.AddWithValue("apartmentId", apartmentId);
    command.Parameters.Add("holderUserId", NpgsqlDbType.Uuid).Value = (object?)holderUserId ?? DBNull.Value;
    command.Parameters.Add("validFrom", NpgsqlDbType.Date).Value = validFrom ?? new DateOnly(2026, 1, 1);
    command.Parameters.Add("validTo", NpgsqlDbType.Date).Value = validTo ?? new DateOnly(2026, 12, 31);
    return (Guid)(await command.ExecuteScalarAsync())!;
}

async Task<Guid> InsertRenewalAsync(
    NpgsqlConnection connection,
    NpgsqlTransaction transaction,
    Guid contractId,
    Guid renewedByUserId,
    DateOnly previousValidTo,
    DateOnly newValidTo)
{
    await using var command = new NpgsqlCommand(
        """
        INSERT INTO public.contract_renewal_history
            (contract_id, previous_valid_to, new_valid_to, renewed_by_user_id)
        VALUES (@contractId, @previousValidTo, @newValidTo, @renewedByUserId)
        RETURNING id;
        """, connection, transaction);
    command.Parameters.AddWithValue("contractId", contractId);
    command.Parameters.Add("previousValidTo", NpgsqlDbType.Date).Value = previousValidTo;
    command.Parameters.Add("newValidTo", NpgsqlDbType.Date).Value = newValidTo;
    command.Parameters.AddWithValue("renewedByUserId", renewedByUserId);
    return (Guid)(await command.ExecuteScalarAsync())!;
}

async Task ExpectPostgresAsync(
    Func<Task> action,
    string expectedSqlState,
    string? expectedConstraint = null,
    string? expectedMessage = null)
{
    try
    {
        await action();
    }
    catch (PostgresException exception)
    {
        if (exception.SqlState != expectedSqlState)
            throw new InvalidOperationException(
                $"Expected SQLSTATE {expectedSqlState}; received {exception.SqlState} ({exception.MessageText}).");

        if (expectedConstraint is not null
            && !string.Equals(exception.ConstraintName, expectedConstraint, StringComparison.Ordinal))
            throw new InvalidOperationException(
                $"Expected constraint '{expectedConstraint}'; received '{exception.ConstraintName ?? "<none>"}'.");

        if (expectedMessage is not null
            && !exception.MessageText.Contains(expectedMessage, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException(
                $"Expected database error containing '{expectedMessage}'; received '{exception.MessageText}'.");

        return;
    }

    throw new InvalidOperationException(
        $"Expected PostgreSQL rejection with SQLSTATE {expectedSqlState}, but the statement succeeded.");
}

string Required(string name) =>
    Environment.GetEnvironmentVariable(name)
    ?? throw new InvalidOperationException($"Required environment variable '{name}' is not configured.");

record Fixture(
    Guid BuildingOne,
    Guid BuildingTwo,
    Guid FloorOne,
    Guid FloorTwo,
    Guid ApartmentOne,
    Guid ApartmentTwo,
    Guid ApartmentThree,
    Guid UserOne,
    Guid IssuerId);

