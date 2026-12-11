using System.Net;
using BlueSky.Api.Contracts.Contracts;
using BlueSky.Api.Data;
using BlueSky.Api.Domain.Notifications;
using BlueSky.Api.Services.Contracts;
using BlueSky.Api.Services.Notifications;
using BlueSky.Api.Tests.TestSupport;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using Npgsql;
using NpgsqlTypes;

namespace BlueSky.Api.Tests.Services.Notifications;

public sealed class ContractExpiryNotificationProcessorTests
{
    private static readonly DateTimeOffset FixedNow =
        DateTimeOffset.Parse("2026-12-01T10:00:00Z");
    private static readonly DateOnly LocalToday = new(2026, 12, 1);

    [Fact(DisplayName = "CT-NOT-001: enqueue first expiry reminder at 60 building-local days")]
    public Task ProcessBatchAsync_AtSixtyDays_EnqueuesPendingReminder()
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            var expiry = LocalToday.AddDays(60);
            await SetExpiryAsync(db, fixture.ContractId, expiry);

            var handler = new QueueHandler(HttpStatusCode.Accepted);
            var processor = CreateProcessor(db, clock, handler);

            await processor.ProcessBatchAsync(0, CancellationToken.None);

            var item = await GetOutboxAsync(db, fixture.ContractId);
            Assert.Single(item);
            Assert.Equal(60, item[0].DaysBeforeExpiry);
            Assert.Equal(expiry, item[0].ContractExpiryDate);
            Assert.Equal("Pending", item[0].Status);
            Assert.Equal(0, handler.CallCount);
        });

    [Fact(DisplayName = "CT-NOT-016: scheduler derives the date from the building timezone rather than UTC")]
    public Task ProcessBatchAsync_AtUtcDateBoundary_UsesBuildingLocalDate()
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            // 22:30 UTC on December 1 is 00:30 on December 2 in Helsinki.
            clock.SetUtcNow(DateTimeOffset.Parse("2026-12-01T22:30:00Z"));
            var localExpiry = new DateOnly(2027, 1, 31);
            await SetExpiryAsync(db, fixture.ContractId, localExpiry);
            var processor = CreateProcessor(
                db, clock, new QueueHandler(HttpStatusCode.Accepted));

            await processor.ProcessBatchAsync(0, CancellationToken.None);

            var item = Assert.Single(await GetOutboxAsync(db, fixture.ContractId));
            Assert.Equal(60, item.DaysBeforeExpiry);
            Assert.Equal(localExpiry, item.ContractExpiryDate);
        });

    [Fact(DisplayName = "CT-NOT-002: do not schedule expiry reminders when more than 60 days remain")]
    public Task ProcessBatchAsync_AtSixtyOneDays_DoesNotEnqueue()
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            await SetExpiryAsync(db, fixture.ContractId, LocalToday.AddDays(61));
            var handler = new QueueHandler(HttpStatusCode.Accepted);
            var processor = CreateProcessor(db, clock, handler);

            await processor.ProcessBatchAsync(0, CancellationToken.None);

            Assert.Empty(await GetOutboxAsync(db, fixture.ContractId));
            Assert.Equal(0, handler.CallCount);
        });

    [Theory(DisplayName = "CT-NOT-011: scheduler enqueues every approved 10-day reminder interval")]
    [InlineData(40)]
    [InlineData(30)]
    [InlineData(20)]
    [InlineData(10)]
    [InlineData(0)]
    public Task ProcessBatchAsync_ApprovedInterval_EnqueuesOneReminder(int daysBeforeExpiry)
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            await SetExpiryAsync(
                db, fixture.ContractId, LocalToday.AddDays(daysBeforeExpiry));
            var processor = CreateProcessor(
                db, clock, new QueueHandler(HttpStatusCode.Accepted));

            await processor.ProcessBatchAsync(0, CancellationToken.None);

            var item = Assert.Single(await GetOutboxAsync(db, fixture.ContractId));
            Assert.Equal(daysBeforeExpiry, item.DaysBeforeExpiry);
        });

    [Fact(DisplayName = "CT-NOT-003: repeated scheduler runs do not duplicate one expiry interval")]
    public Task ProcessBatchAsync_RepeatedRuns_UsesUniqueOutboxKey()
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            await SetExpiryAsync(db, fixture.ContractId, LocalToday.AddDays(50));
            var processor = CreateProcessor(db, clock, new QueueHandler(HttpStatusCode.Accepted));

            await processor.ProcessBatchAsync(0, CancellationToken.None);
            await processor.ProcessBatchAsync(0, CancellationToken.None);

            var items = await GetOutboxAsync(db, fixture.ContractId);
            var item = Assert.Single(items);
            Assert.Equal(50, item.DaysBeforeExpiry);
        });

    [Fact(DisplayName = "CT-NOT-004: expiry reminder for an old date is suppressed after renewal")]
    public Task ProcessBatchAsync_ExpiryChanges_MarksOldReminderStale()
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            await SetExpiryAsync(db, fixture.ContractId, LocalToday.AddDays(60));
            var handler = new QueueHandler(HttpStatusCode.Accepted);
            var processor = CreateProcessor(db, clock, handler);
            await processor.ProcessBatchAsync(0, CancellationToken.None);

            await SetExpiryAsync(db, fixture.ContractId, LocalToday.AddDays(90));
            await processor.ProcessBatchAsync(1, CancellationToken.None);

            var item = Assert.Single(await GetOutboxAsync(db, fixture.ContractId));
            Assert.Equal("Stale", item.Status);
            Assert.Equal(0, handler.CallCount);
        });

    [Fact(DisplayName = "CT-NOT-005: queued reminder is suppressed after contract revocation")]
    public Task ProcessBatchAsync_ContractRevoked_MarksReminderStale()
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            await SetExpiryAsync(db, fixture.ContractId, LocalToday.AddDays(60));
            var handler = new QueueHandler(HttpStatusCode.Accepted);
            var processor = CreateProcessor(db, clock, handler);
            await processor.ProcessBatchAsync(0, CancellationToken.None);

            var contract = await db.Contracts.SingleAsync(x => x.Id == fixture.ContractId);
            contract.Status = "Revoked";
            contract.RevokedAt = clock.GetUtcNow();
            contract.RevokedByUserId = fixture.AdminId;
            contract.RevocationReason = "Test revocation";
            await db.SaveChangesAsync();

            await processor.ProcessBatchAsync(1, CancellationToken.None);

            var item = Assert.Single(await GetOutboxAsync(db, fixture.ContractId));
            Assert.Equal("Stale", item.Status);
            Assert.Equal(0, handler.CallCount);
        });

    [Fact(DisplayName = "CT-NOT-006: queued reminder is suppressed after recipient email changes")]
    public Task ProcessBatchAsync_RecipientEmailChanges_MarksReminderStale()
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            await SetExpiryAsync(db, fixture.ContractId, LocalToday.AddDays(60));
            var handler = new QueueHandler(HttpStatusCode.Accepted);
            var processor = CreateProcessor(db, clock, handler);
            await processor.ProcessBatchAsync(0, CancellationToken.None);

            var holder = await db.Users.SingleAsync(x => x.Id == fixture.HolderId);
            holder.Email = "changed-recipient@example.invalid";
            await db.SaveChangesAsync();

            await processor.ProcessBatchAsync(1, CancellationToken.None);

            var item = Assert.Single(await GetOutboxAsync(db, fixture.ContractId));
            Assert.Equal("Stale", item.Status);
            Assert.Equal(0, handler.CallCount);
        });

    [Fact(DisplayName = "CT-NOT-007: provider acceptance marks outbox accepted and stops retries")]
    public Task ProcessBatchAsync_ProviderAccepts_MarksAcceptedAndDoesNotRetry()
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            await SetExpiryAsync(db, fixture.ContractId, LocalToday.AddDays(10));
            var handler = new QueueHandler(HttpStatusCode.Accepted);
            var processor = CreateProcessor(db, clock, handler);

            await processor.ProcessBatchAsync(1, CancellationToken.None);
            await processor.ProcessBatchAsync(1, CancellationToken.None);

            var item = Assert.Single(await GetOutboxAsync(db, fixture.ContractId));
            Assert.Equal("Accepted", item.Status);
            Assert.NotNull(item.ProviderAcceptedAt);
            Assert.Equal(1, handler.CallCount);
        });

    [Fact(DisplayName = "CT-NOT-008: provider rejection schedules next attempt six hours later")]
    public Task ProcessBatchAsync_ProviderRejects_SchedulesSixHourRetry()
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            await SetExpiryAsync(db, fixture.ContractId, LocalToday.AddDays(30));
            var handler = new QueueHandler(HttpStatusCode.ServiceUnavailable);
            var processor = CreateProcessor(db, clock, handler);

            await processor.ProcessBatchAsync(1, CancellationToken.None);

            var item = Assert.Single(await GetOutboxAsync(db, fixture.ContractId));
            Assert.Equal("Pending", item.Status);
            Assert.Equal(1, item.AttemptCount);
            Assert.Equal(FixedNow.AddHours(6), item.NextAttemptAt);
            Assert.Equal(1, handler.CallCount);
        });

    [Fact(DisplayName = "CT-NOT-009: no late provider retry after 24 hours and one in-app failure alert is created")]
    public Task ProcessBatchAsync_RetryWindowElapsed_FailsWithoutLateSendAndCreatesAlert()
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            await SetExpiryAsync(db, fixture.ContractId, LocalToday.AddDays(20));
            var handler = new QueueHandler(HttpStatusCode.ServiceUnavailable);
            var processor = CreateProcessor(db, clock, handler);

            await processor.ProcessBatchAsync(1, CancellationToken.None);
            clock.Advance(TimeSpan.FromHours(24));
            await processor.ProcessBatchAsync(1, CancellationToken.None);

            var item = Assert.Single(await GetOutboxAsync(db, fixture.ContractId));
            Assert.Equal("Failed", item.Status);
            Assert.Equal(1, item.AttemptCount);
            Assert.Equal(1, handler.CallCount);
            var alert = await db.NotificationFailureAlerts
                .SingleAsync(x => x.NotificationOutboxId == item.Id);
            Assert.Equal(fixture.HolderId, alert.RecipientUserId);
            Assert.Null(alert.ReadAt);

            var alertService = new NotificationFailureAlertService(db, clock);
            var holderAlerts = await alertService.ListAsync(
                fixture.HolderId, unreadOnly: true, pageSize: 50, cancellationToken: CancellationToken.None);
            var administratorAlerts = await alertService.ListAsync(
                fixture.AdminId, unreadOnly: false, pageSize: 50, cancellationToken: CancellationToken.None);
            Assert.Single(holderAlerts);
            Assert.Empty(administratorAlerts);

            Assert.False(await alertService.MarkReadAsync(
                fixture.AdminId, alert.Id, CancellationToken.None));
            Assert.True(await alertService.MarkReadAsync(
                fixture.HolderId, alert.Id, CancellationToken.None));
            Assert.False(await alertService.MarkReadAsync(
                fixture.HolderId, alert.Id, CancellationToken.None));
        });

    [Fact(DisplayName = "CT-NOT-010: six-hour retry is attempted while inside the 24-hour window")]
    public Task ProcessBatchAsync_SixHoursElapsed_RetriesBeforeTerminalDeadline()
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            await SetExpiryAsync(db, fixture.ContractId, LocalToday.AddDays(40));
            var handler = new QueueHandler(HttpStatusCode.ServiceUnavailable);
            var processor = CreateProcessor(db, clock, handler);

            await processor.ProcessBatchAsync(1, CancellationToken.None);
            clock.Advance(TimeSpan.FromHours(6));
            await processor.ProcessBatchAsync(1, CancellationToken.None);

            var item = Assert.Single(await GetOutboxAsync(db, fixture.ContractId));
            Assert.Equal("Pending", item.Status);
            Assert.Equal(2, item.AttemptCount);
            Assert.Equal(FixedNow.AddHours(12), item.NextAttemptAt);
            Assert.Equal(2, handler.CallCount);
        });

    [Fact(DisplayName = "CT-NOT-017: notification events and failure alerts are removed after 24-month retention")]
    public Task ProcessBatchAsync_EventOlderThanRetention_RemovesOutboxAndAlert()
        => WithFixtureAsync(async (db, fixture, clock) =>
        {
            await SetExpiryAsync(db, fixture.ContractId, LocalToday.AddDays(90));
            var eventId = Guid.NewGuid();
            var expiredAt = FixedNow.AddMonths(-24).AddSeconds(-1);

            db.NotificationOutbox.Add(new NotificationOutbox
            {
                Id = eventId,
                NotificationType = "ContractExpiryReminder",
                BuildingId = fixture.BuildingId,
                ContractId = fixture.ContractId,
                RecipientUserId = fixture.HolderId,
                RecipientEmail = "notification-holder@example.invalid",
                ContractExpiryDate = LocalToday.AddDays(60),
                DaysBeforeExpiry = 60,
                Status = "Failed",
                AttemptCount = 4,
                FirstAttemptAt = expiredAt,
                NextAttemptAt = expiredAt,
                LastError = "provider_unavailable",
                CreatedAt = expiredAt,
                UpdatedAt = expiredAt
            });
            await db.SaveChangesAsync();

            db.NotificationFailureAlerts.Add(new NotificationFailureAlert
            {
                NotificationOutboxId = eventId,
                RecipientUserId = fixture.HolderId,
                Title = "Old reminder failure",
                Message = "This failure alert is past the retention period.",
                CreatedAt = expiredAt
            });
            await db.SaveChangesAsync();

            var processor = CreateProcessor(
                db, clock, new QueueHandler(HttpStatusCode.Accepted));
            await processor.ProcessBatchAsync(0, CancellationToken.None);

            Assert.False(await db.NotificationOutbox.AnyAsync(item => item.Id == eventId));
            Assert.False(await db.NotificationFailureAlerts.AnyAsync(
                alert => alert.NotificationOutboxId == eventId));
        });

    private static ContractExpiryNotificationProcessor CreateProcessor(
        BlueSkyDbContext db,
        TimeProvider clock,
        QueueHandler handler)
    {
        var client = new EmailProviderClient(
            new HttpClient(handler),
            Options.Create(new EmailProviderOptions
            {
                Endpoint = "https://mail.example.test/v1/messages",
                ApiKey = "unit-test-key",
                FromAddress = "noreply@example.test",
                FromName = "BlueSky Test"
            }));

        return new ContractExpiryNotificationProcessor(
            db, client, clock, NullLogger<ContractExpiryNotificationProcessor>.Instance);
    }

    private static async Task SetExpiryAsync(
        BlueSkyDbContext db,
        Guid contractId,
        DateOnly expiry)
    {
        var contract = await db.Contracts.SingleAsync(x => x.Id == contractId);
        contract.ValidTo = expiry;
        contract.UpdatedAt = DateTimeOffset.UtcNow;
        await db.SaveChangesAsync();
    }

    private static Task<List<NotificationOutbox>> GetOutboxAsync(
        BlueSkyDbContext db,
        Guid contractId)
        => db.NotificationOutbox
            .AsNoTracking()
            .Where(item => item.ContractId == contractId)
            .ToListAsync();

    private static async Task WithFixtureAsync(
        Func<BlueSkyDbContext, Fixture, ManualTimeProvider, Task> assertion)
    {
        var options = new DbContextOptionsBuilder<BlueSkyDbContext>()
            .UseNpgsql(BuildConnectionString())
            .Options;

        await using var db = new BlueSkyDbContext(options);
        await db.Database.OpenConnectionAsync();
        await using var transaction = await db.Database.BeginTransactionAsync();
        var connection = (NpgsqlConnection)db.Database.GetDbConnection();
        var dbTransaction = (NpgsqlTransaction)transaction.GetDbTransaction();
        var clock = new ManualTimeProvider(FixedNow);

        try
        {
            var fixture = await CreateFixtureAsync(connection, dbTransaction, db, clock);
            await assertion(db, fixture, clock);
        }
        finally
        {
            await transaction.RollbackAsync();
        }
    }

    private static async Task<Fixture> CreateFixtureAsync(
        NpgsqlConnection connection,
        NpgsqlTransaction transaction,
        BlueSkyDbContext db,
        TimeProvider clock)
    {
        var suffix = Guid.NewGuid().ToString("N");
        var addressId = await ScalarGuidAsync(connection, transaction, """
            INSERT INTO public.physical_addresses
                (country_code, postal_code, city, street_address)
            VALUES ('FI', '00100', 'Helsinki', @street)
            RETURNING id;
            """, ("street", $"NOTIFICATION-TEST-{suffix}"));

        var buildingId = await ScalarGuidAsync(connection, transaction, """
            INSERT INTO public.buildings
                (physical_address_id, building_plate_number, name, status, timezone)
            VALUES (@address, @plate, 'Expiry notification test', 'active', 'Europe/Helsinki')
            RETURNING id;
            """, ("address", addressId), ("plate", $"NT-{suffix}"));

        var floorId = await ScalarGuidAsync(connection, transaction, """
            INSERT INTO public.floors (building_id, floor_label)
            VALUES (@building, 'Floor 1') RETURNING id;
            """, ("building", buildingId));

        var apartmentId = await ScalarGuidAsync(connection, transaction, """
            INSERT INTO public.apartments (floor_id, apartment_number, status)
            VALUES (@floor, 'A-1', 'active') RETURNING id;
            """, ("floor", floorId));

        var adminId = await InsertUserAsync(
            connection, transaction, $"notification-admin-{suffix}@example.invalid");
        var holderId = await InsertUserAsync(
            connection, transaction, $"notification-holder-{suffix}@example.invalid");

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
            """, ("name", $"Notification test issuer {suffix}"));

        var creation = new ContractCreationService(
            db, new ContractLifecycleCalculator(clock), clock);
        var created = await creation.CreateAsync(
            buildingId,
            adminId,
            new CreateContractRequest
            {
                IssuerId = issuerId,
                ContractId = $"Notify{suffix}",
                ApartmentId = apartmentId,
                HolderUserId = holderId,
                ValidFrom = LocalToday,
                ValidTo = LocalToday.AddDays(60)
            },
            CancellationToken.None);
        Assert.True(created.Succeeded, created.ErrorMessage);

        return new Fixture(buildingId, created.Contract!.Id, holderId, adminId);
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
        Guid ContractId,
        Guid HolderId,
        Guid AdminId);

    private sealed class QueueHandler(HttpStatusCode statusCode) : HttpMessageHandler
    {
        private int _callCount;
        public int CallCount => _callCount;

        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            Interlocked.Increment(ref _callCount);
            return Task.FromResult(new HttpResponseMessage(statusCode));
        }
    }
}
