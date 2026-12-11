using BlueSky.Api.Contracts.Contracts;
using BlueSky.Api.Data;
using BlueSky.Api.Domain.Contracts;
using BlueSky.Api.Services.Contracts;
using BlueSky.Api.Tests.TestSupport;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;
using Npgsql;
using NpgsqlTypes;

namespace BlueSky.Api.Tests.Services.Contracts;

public sealed class ContractRevocationServiceTests
{
    private static readonly DateOnly ActiveFrom = new(2026, 12, 1);
    private static readonly DateOnly ActiveTo = new(2026, 12, 31);
    private static readonly DateTimeOffset FixedNow =
        DateTimeOffset.Parse("2026-12-12T10:00:00Z");

    [Fact(DisplayName = "CT-REV-001: active Building Administrator revokes contract with audit metadata")]
    public Task RevokeAsync_ActiveAdministrator_PersistsTerminalRevocation()
        => WithFixtureAsync(async (db, connection, transaction, fixture, clock) =>
        {
            var contract = await CreateContractAsync(db, fixture, clock, ActiveFrom, ActiveTo);
            var service = new ContractRevocationService(
                db, new ContractLifecycleCalculator(clock), clock);

            var result = await service.RevokeAsync(
                fixture.BuildingId,
                contract.Id,
                fixture.AdminId,
                new RevokeContractRequest { Reason = "Resident moved out" },
                CancellationToken.None);

            Assert.True(result.Succeeded, result.ErrorMessage);
            Assert.Equal("Revoked", result.Contract!.Status);
            Assert.Equal(FixedNow, result.Contract.RevokedAt);
            Assert.Equal(fixture.AdminId, result.Contract.RevokedByUserId);
            Assert.Equal("Resident moved out", result.Contract.RevocationReason);
        });

    [Fact(DisplayName = "CT-REV-002: missing or whitespace revocation reason is rejected")]
    public Task RevokeAsync_InvalidReason_ReturnsValidationError()
        => WithFixtureAsync(async (db, connection, transaction, fixture, clock) =>
        {
            var contract = await CreateContractAsync(db, fixture, clock, ActiveFrom, ActiveTo);
            var service = new ContractRevocationService(
                db, new ContractLifecycleCalculator(clock), clock);

            foreach (var reason in new[] { "", "   ", new string('x', 501) })
            {
                var result = await service.RevokeAsync(
                    fixture.BuildingId,
                    contract.Id,
                    fixture.AdminId,
                    new RevokeContractRequest { Reason = reason },
                    CancellationToken.None);
                Assert.False(result.Succeeded);
                Assert.Equal("invalid_revocation_reason", result.ErrorCode);
            }
        });

    [Fact(DisplayName = "CT-REV-003: non-administrator cannot revoke a contract")]
    public Task RevokeAsync_NonAdministrator_ReturnsForbidden()
        => WithFixtureAsync(async (db, connection, transaction, fixture, clock) =>
        {
            var contract = await CreateContractAsync(db, fixture, clock, ActiveFrom, ActiveTo);
            var service = new ContractRevocationService(
                db, new ContractLifecycleCalculator(clock), clock);

            var result = await service.RevokeAsync(
                fixture.BuildingId,
                contract.Id,
                fixture.NonAdminId,
                new RevokeContractRequest { Reason = "Attempted unauthorized revocation" },
                CancellationToken.None);

            Assert.False(result.Succeeded);
            Assert.Equal("forbidden", result.ErrorCode);
        });

    [Fact(DisplayName = "CT-REV-004: already revoked contract cannot have its original audit fields rewritten")]
    public Task RevokeAsync_AlreadyRevoked_PreservesOriginalAudit()
        => WithFixtureAsync(async (db, connection, transaction, fixture, clock) =>
        {
            var contract = await CreateContractAsync(db, fixture, clock, ActiveFrom, ActiveTo);
            var service = new ContractRevocationService(
                db, new ContractLifecycleCalculator(clock), clock);

            var first = await service.RevokeAsync(
                fixture.BuildingId, contract.Id, fixture.AdminId,
                new RevokeContractRequest { Reason = "Original reason" },
                CancellationToken.None);
            Assert.True(first.Succeeded, first.ErrorMessage);

            var second = await service.RevokeAsync(
                fixture.BuildingId, contract.Id, fixture.AdminId,
                new RevokeContractRequest { Reason = "Replacement reason" },
                CancellationToken.None);

            Assert.False(second.Succeeded);
            Assert.Equal("contract_revoked", second.ErrorCode);
            Assert.Equal("Original reason", first.Contract!.RevocationReason);
            Assert.Equal(FixedNow, first.Contract.RevokedAt);
        });

    [Fact(DisplayName = "CT-REV-005: expired contract cannot be revoked")]
    public Task RevokeAsync_ExpiredContract_ReturnsExpired()
        => WithFixtureAsync(async (db, connection, transaction, fixture, clock) =>
        {
            var contract = await CreateContractAsync(
                db, fixture, clock,
                new DateOnly(2026, 11, 1),
                new DateOnly(2026, 12, 11));
            Assert.Equal("Expired", contract.Status);

            var service = new ContractRevocationService(
                db, new ContractLifecycleCalculator(clock), clock);
            var result = await service.RevokeAsync(
                fixture.BuildingId, contract.Id, fixture.AdminId,
                new RevokeContractRequest { Reason = "Late revocation" },
                CancellationToken.None);

            Assert.False(result.Succeeded);
            Assert.Equal("contract_expired", result.ErrorCode);
        });

    [Fact(DisplayName = "CT-REV-006: a caller without an assignment in another building is denied before contract lookup")]
    public Task RevokeAsync_WrongBuildingWithoutAssignment_ReturnsForbidden()
        => WithFixtureAsync(async (db, connection, transaction, fixture, clock) =>
        {
            var contract = await CreateContractAsync(db, fixture, clock, ActiveFrom, ActiveTo);
            var service = new ContractRevocationService(
                db, new ContractLifecycleCalculator(clock), clock);

            var result = await service.RevokeAsync(
                Guid.NewGuid(), contract.Id, fixture.AdminId,
                new RevokeContractRequest { Reason = "Wrong building" },
                CancellationToken.None);

            Assert.False(result.Succeeded);
            Assert.Equal("forbidden", result.ErrorCode);
        });

    [Fact(DisplayName = "CT-REV-007: active Building Administrator can revoke a Scheduled contract")]
    public Task RevokeAsync_ScheduledContract_PersistsTerminalRevocation()
        => WithFixtureAsync(async (db, connection, transaction, fixture, clock) =>
        {
            var contract = await CreateContractAsync(
                db, fixture, clock,
                ActiveFrom.AddDays(20),
                ActiveTo.AddDays(40));
            Assert.Equal("Scheduled", contract.Status);

            var service = new ContractRevocationService(
                db, new ContractLifecycleCalculator(clock), clock);
            var result = await service.RevokeAsync(
                fixture.BuildingId,
                contract.Id,
                fixture.AdminId,
                new RevokeContractRequest { Reason = "Agreement withdrawn before start" },
                CancellationToken.None);

            Assert.True(result.Succeeded, result.ErrorMessage);
            Assert.Equal("Revoked", result.Contract!.Status);
            Assert.Equal("Agreement withdrawn before start", result.Contract.RevocationReason);
        });

    private static async Task<ContractResponse> CreateContractAsync(
        BlueSkyDbContext db,
        Fixture fixture,
        TimeProvider clock,
        DateOnly validFrom,
        DateOnly validTo)
    {
        var service = new ContractCreationService(
            db, new ContractLifecycleCalculator(clock), clock);
        var result = await service.CreateAsync(
            fixture.BuildingId,
            fixture.AdminId,
            new CreateContractRequest
            {
                IssuerId = fixture.IssuerId,
                ContractId = $"Revoke{Guid.NewGuid():N}",
                ApartmentId = fixture.ApartmentId,
                HolderUserId = fixture.NonAdminId,
                ValidFrom = validFrom,
                ValidTo = validTo
            },
            CancellationToken.None);

        Assert.True(result.Succeeded, result.ErrorMessage);
        return result.Contract!;
    }

    private static async Task WithFixtureAsync(
        Func<BlueSkyDbContext, NpgsqlConnection, NpgsqlTransaction, Fixture, TimeProvider, Task> assertion)
    {
        var options = new DbContextOptionsBuilder<BlueSkyDbContext>()
            .UseNpgsql(BuildConnectionString())
            .Options;

        await using var db = new BlueSkyDbContext(options);
        await db.Database.OpenConnectionAsync();
        await using var efTransaction = await db.Database.BeginTransactionAsync();
        var connection = (NpgsqlConnection)db.Database.GetDbConnection();
        var transaction = (NpgsqlTransaction)efTransaction.GetDbTransaction();
        var clock = new ManualTimeProvider(FixedNow);

        try
        {
            var fixture = await CreateFixtureAsync(connection, transaction, clock);
            await assertion(db, connection, transaction, fixture, clock);
        }
        finally
        {
            await efTransaction.RollbackAsync();
        }
    }

    private static async Task<Fixture> CreateFixtureAsync(
        NpgsqlConnection connection,
        NpgsqlTransaction transaction,
        TimeProvider clock)
    {
        var suffix = Guid.NewGuid().ToString("N");
        var addressId = await ScalarGuidAsync(connection, transaction, """
            INSERT INTO public.physical_addresses
                (country_code, postal_code, city, street_address)
            VALUES ('FI', '00100', 'Helsinki', @street)
            RETURNING id;
            """, ("street", $"REVOCATION-TEST-{suffix}"));

        var buildingId = await ScalarGuidAsync(connection, transaction, """
            INSERT INTO public.buildings
                (physical_address_id, building_plate_number, name, status, timezone)
            VALUES (@address, @plate, 'Contract revocation test', 'active', 'Europe/Helsinki')
            RETURNING id;
            """, ("address", addressId), ("plate", $"RV-{suffix}"));

        var floorId = await ScalarGuidAsync(connection, transaction, """
            INSERT INTO public.floors (building_id, floor_label)
            VALUES (@building, 'Floor 1') RETURNING id;
            """, ("building", buildingId));

        var apartmentId = await ScalarGuidAsync(connection, transaction, """
            INSERT INTO public.apartments (floor_id, apartment_number, status)
            VALUES (@floor, 'A-1', 'active') RETURNING id;
            """, ("floor", floorId));

        var adminId = await InsertUserAsync(
            connection, transaction, $"revoke-admin-{suffix}@example.invalid");
        var nonAdminId = await InsertUserAsync(
            connection, transaction, $"revoke-user-{suffix}@example.invalid");

        await using (var assignment = new NpgsqlCommand("""
            INSERT INTO public.building_admin_assignments
                (building_id, user_id, effective_from, effective_to)
            VALUES (@building, @user, @effectiveFrom, NULL);
            """, connection, transaction))
        {
            assignment.Parameters.AddWithValue("building", buildingId);
            assignment.Parameters.AddWithValue("user", adminId);
            assignment.Parameters.Add("effectiveFrom", NpgsqlDbType.TimestampTz)
                .Value = clock.GetUtcNow().AddDays(-1);
            await assignment.ExecuteNonQueryAsync();
        }

        var issuerId = await ScalarGuidAsync(connection, transaction, """
            INSERT INTO public.contract_issuers (name)
            VALUES (@name) RETURNING id;
            """, ("name", $"Revocation test issuer {suffix}"));

        return new Fixture(buildingId, apartmentId, adminId, nonAdminId, issuerId);
    }

    private static Task<Guid> InsertUserAsync(
        NpgsqlConnection connection,
        NpgsqlTransaction transaction,
        string email)
        => ScalarGuidAsync(connection, transaction, """
            INSERT INTO public.users (email, status)
            VALUES (@email, 'active') RETURNING id;
            """, ("email", email));

    private static async Task<Guid> ScalarGuidAsync(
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

    private static string BuildConnectionString()
    {
        static string Required(string name) =>
            Environment.GetEnvironmentVariable(name)
            ?? throw new InvalidOperationException(
                $"Required test database environment variable '{name}' is not configured.");

        return new NpgsqlConnectionStringBuilder
        {
            Host = Required("DB_HOST"),
            Port = int.Parse(Environment.GetEnvironmentVariable("DB_PORT") ?? "5432"),
            Database = Required("DB_NAME"),
            Username = Required("DB_USER"),
            Password = Required("DB_PASSWORD"),
            Timeout = 10,
            CommandTimeout = 30
        }.ConnectionString;
    }

    private sealed record Fixture(
        Guid BuildingId,
        Guid ApartmentId,
        Guid AdminId,
        Guid NonAdminId,
        Guid IssuerId);
}
