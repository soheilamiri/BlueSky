using BlueSky.Api.Data;
using BlueSky.Api.Domain.Notifications;
using Microsoft.EntityFrameworkCore;

namespace BlueSky.Api.Services.Notifications;

/// <summary>
/// Enqueues 60/50/40/30/20/10/0-day expiry reminders and processes the
/// durable outbox. Database uniqueness makes scheduling idempotent.
/// </summary>
public sealed class ContractExpiryNotificationProcessor(
    BlueSkyDbContext dbContext,
    EmailProviderClient emailProvider,
    TimeProvider timeProvider,
    ILogger<ContractExpiryNotificationProcessor> logger)
{
    private static readonly TimeSpan RetryInterval = TimeSpan.FromHours(6);
    private static readonly TimeSpan RetryWindow = TimeSpan.FromHours(24);
    private static readonly TimeSpan LeaseDuration = TimeSpan.FromMinutes(5);

    public async Task ProcessBatchAsync(
        int maximumMessages,
        CancellationToken cancellationToken)
    {
        await PurgeExpiredNotificationDataAsync(cancellationToken);
        await EnqueueDueRemindersAsync(cancellationToken);

        for (var index = 0; index < maximumMessages; index++)
        {
            var item = await ClaimNextAsync(cancellationToken);
            if (item is null)
                break;

            await ProcessClaimedAsync(item, cancellationToken);
        }
    }

    private async Task PurgeExpiredNotificationDataAsync(
        CancellationToken cancellationToken)
    {
        var now = timeProvider.GetUtcNow();
        var retentionCutoff = now.AddMonths(-24);
        var ownsTransaction = dbContext.Database.CurrentTransaction is null;
        var transaction = dbContext.Database.CurrentTransaction
            ?? await dbContext.Database.BeginTransactionAsync(cancellationToken);
        await using var ownedTransaction = ownsTransaction ? transaction : null;

        var expiredRows = await dbContext.NotificationOutbox
            .FromSqlInterpolated($"""
                SELECT *
                FROM public.notification_outbox
                WHERE created_at < {retentionCutoff}
                  AND NOT (
                      status = 'Processing'
                      AND locked_until > {now}
                  )
                FOR UPDATE SKIP LOCKED
                """)
            .AsNoTracking()
            .ToListAsync(cancellationToken);

        var expiredIds = expiredRows.Select(item => item.Id).ToArray();
        if (expiredIds.Length > 0)
        {
            await dbContext.Database.ExecuteSqlInterpolatedAsync($"""
                DELETE FROM public.notification_failure_alerts
                WHERE notification_outbox_id = ANY({expiredIds});
                """, cancellationToken);

            await dbContext.Database.ExecuteSqlInterpolatedAsync($"""
                DELETE FROM public.notification_outbox
                WHERE id = ANY({expiredIds});
                """, cancellationToken);
        }

        if (ownsTransaction)
            await transaction.CommitAsync(cancellationToken);
    }

    private async Task EnqueueDueRemindersAsync(CancellationToken cancellationToken)
    {
        var now = timeProvider.GetUtcNow();
        var contracts = await dbContext.Contracts
            .AsNoTracking()
            .Include(contract => contract.Building)
            .Include(contract => contract.HolderUser)
            .Where(contract =>
                contract.Status != "Revoked" &&
                contract.HolderUserId != null &&
                contract.HolderUser != null &&
                contract.HolderUser.Status == "active")
            .ToListAsync(cancellationToken);

        foreach (var contract in contracts)
        {
            if (string.IsNullOrWhiteSpace(contract.HolderUser!.Email))
                continue;

            DateOnly localDate;
            try
            {
                var zone = TimeZoneInfo.FindSystemTimeZoneById(contract.Building.Timezone);
                localDate = DateOnly.FromDateTime(
                    TimeZoneInfo.ConvertTime(now, zone).DateTime);
            }
            catch (TimeZoneNotFoundException)
            {
                logger.LogError(
                    "Skipping expiry reminder scheduling for contract {ContractId}: unknown building time zone.",
                    contract.Id);
                continue;
            }
            catch (InvalidTimeZoneException)
            {
                logger.LogError(
                    "Skipping expiry reminder scheduling for contract {ContractId}: invalid building time zone.",
                    contract.Id);
                continue;
            }

            var daysBeforeExpiry = contract.ValidTo.DayNumber - localDate.DayNumber;
            if (daysBeforeExpiry is < 0 or > 60 || daysBeforeExpiry % 10 != 0)
                continue;

            await dbContext.Database.ExecuteSqlInterpolatedAsync($"""
                INSERT INTO public.notification_outbox
                    (notification_type, building_id, contract_id, recipient_user_id,
                     recipient_email, contract_expiry_date, days_before_expiry,
                     status, attempt_count, next_attempt_at)
                VALUES
                    ('ContractExpiryReminder', {contract.BuildingId}, {contract.Id},
                     {contract.HolderUserId!.Value}, {contract.HolderUser.Email.Trim()},
                     {contract.ValidTo}, {daysBeforeExpiry}, 'Pending', 0, {now})
                ON CONFLICT
                    (contract_id, recipient_user_id, contract_expiry_date, days_before_expiry)
                DO NOTHING;
                """, cancellationToken);
        }
    }

    private async Task<NotificationOutbox?> ClaimNextAsync(
        CancellationToken cancellationToken)
    {
        var now = timeProvider.GetUtcNow();
        var leaseToken = Guid.NewGuid();

        var ownsTransaction = dbContext.Database.CurrentTransaction is null;
        var transaction = dbContext.Database.CurrentTransaction
            ?? await dbContext.Database.BeginTransactionAsync(cancellationToken);
        await using var ownedTransaction = ownsTransaction ? transaction : null;

        var candidates = await dbContext.NotificationOutbox
            .FromSqlInterpolated($"""
                SELECT *
                FROM public.notification_outbox
                WHERE
                    (status = 'Pending' AND next_attempt_at <= {now})
                    OR
                    (status = 'Processing'
                     AND locked_until <= {now}
                     AND next_attempt_at <= {now})
                ORDER BY next_attempt_at, created_at, id
                LIMIT 1
                FOR UPDATE SKIP LOCKED
                """)
            .AsNoTracking()
            .AsAsyncEnumerable();

        NotificationOutbox? item = null;
        await foreach (var candidate in candidates.WithCancellation(cancellationToken))
        {
            item = candidate;
            break;
        }

        if (item is null)
        {
            if (ownsTransaction)
                await transaction.CommitAsync(cancellationToken);
            return null;
        }

        await dbContext.Database.ExecuteSqlInterpolatedAsync($"""
            UPDATE public.notification_outbox
            SET status = 'Processing',
                locked_until = {now.Add(LeaseDuration)},
                lease_token = {leaseToken},
                updated_at = {now}
            WHERE id = {item.Id};
            """, cancellationToken);

        if (ownsTransaction)
            await transaction.CommitAsync(cancellationToken);

        item.Status = "Processing";
        item.LockedUntil = now.Add(LeaseDuration);
        item.LeaseToken = leaseToken;
        item.UpdatedAt = now;
        return item;
    }

    private async Task ProcessClaimedAsync(
        NotificationOutbox item,
        CancellationToken cancellationToken)
    {
        var current = await dbContext.Contracts
            .AsNoTracking()
            .Where(contract => contract.Id == item.ContractId)
            .Select(contract => new
            {
                contract.Status,
                contract.ValidTo,
                contract.HolderUserId,
                RecipientEmail = contract.HolderUser == null
                    ? null
                    : contract.HolderUser.Email,
                RecipientStatus = contract.HolderUser == null
                    ? null
                    : contract.HolderUser.Status
            })
            .SingleOrDefaultAsync(cancellationToken);

        if (current is null ||
            current.Status == "Revoked" ||
            current.ValidTo != item.ContractExpiryDate ||
            current.HolderUserId != item.RecipientUserId ||
            current.RecipientStatus != "active" ||
            !string.Equals(
                current.RecipientEmail?.Trim(),
                item.RecipientEmail,
                StringComparison.OrdinalIgnoreCase))
        {
            await CompleteAsStaleAsync(item, cancellationToken);
            return;
        }

        if (item.FirstAttemptAt is { } firstAttempt &&
            timeProvider.GetUtcNow() - firstAttempt >= RetryWindow)
        {
            await FailAfterRetryWindowAsync(
                item,
                item.LastError ?? "provider_not_accepted_within_24h",
                cancellationToken);
            return;
        }

        if (!await RegisterDispatchAttemptAsync(item, cancellationToken))
            return;

        EmailProviderResult result;
        try
        {
            result = await emailProvider.SendContractExpiryReminderAsync(
                item,
                cancellationToken);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception exception)
        {
            logger.LogWarning(
                "Expiry reminder {NotificationId} could not be dispatched ({ExceptionType}).",
                item.Id,
                exception.GetType().Name);
            result = EmailProviderResult.Rejected("provider_unexpected_error");
        }

        if (result.Accepted)
        {
            await CompleteAsAcceptedAsync(item, cancellationToken);
            return;
        }

        await RetryOrFailAsync(
            item,
            result.ErrorCode ?? "provider_rejected",
            cancellationToken);
    }

    private async Task<bool> RegisterDispatchAttemptAsync(
        NotificationOutbox item,
        CancellationToken cancellationToken)
    {
        var now = timeProvider.GetUtcNow();
        var updated = await dbContext.Database.ExecuteSqlInterpolatedAsync($"""
            UPDATE public.notification_outbox
            SET attempt_count = attempt_count + 1,
                first_attempt_at = COALESCE(first_attempt_at, {now}),
                next_attempt_at = {now.Add(RetryInterval)},
                updated_at = {now}
            WHERE id = {item.Id}
              AND status = 'Processing'
              AND lease_token = {item.LeaseToken};
            """, cancellationToken);

        if (updated != 1)
        {
            logger.LogWarning(
                "Reminder {NotificationId} could not register a provider attempt because its lease changed.",
                item.Id);
            return false;
        }

        item.AttemptCount++;
        item.FirstAttemptAt ??= now;
        item.UpdatedAt = now;
        return true;
    }

    private async Task CompleteAsStaleAsync(
        NotificationOutbox item,
        CancellationToken cancellationToken)
    {
        var now = timeProvider.GetUtcNow();
        var updated = await dbContext.Database.ExecuteSqlInterpolatedAsync($"""
            UPDATE public.notification_outbox
            SET status = 'Stale', locked_until = NULL, lease_token = NULL,
                last_error = 'contract_or_recipient_changed', updated_at = {now}
            WHERE id = {item.Id} AND lease_token = {item.LeaseToken};
            """, cancellationToken);

        if (updated != 1)
            logger.LogWarning("Stale reminder {NotificationId} lost its outbox lease before completion.", item.Id);
    }

    private async Task CompleteAsAcceptedAsync(
        NotificationOutbox item,
        CancellationToken cancellationToken)
    {
        var now = timeProvider.GetUtcNow();
        var updated = await dbContext.Database.ExecuteSqlInterpolatedAsync($"""
            UPDATE public.notification_outbox
            SET status = 'Accepted', provider_accepted_at = {now},
                locked_until = NULL, lease_token = NULL, last_error = NULL,
                updated_at = {now}
            WHERE id = {item.Id} AND lease_token = {item.LeaseToken};
            """, cancellationToken);

        if (updated == 1)
        {
            logger.LogInformation(
                "Expiry reminder {NotificationId} was accepted by the configured email provider.",
                item.Id);
        }
        else
        {
            logger.LogWarning("Accepted reminder {NotificationId} lost its outbox lease before completion.", item.Id);
        }
    }

    private async Task FailAfterRetryWindowAsync(
        NotificationOutbox item,
        string errorCode,
        CancellationToken cancellationToken)
    {
        var now = timeProvider.GetUtcNow();
        var ownsTransaction = dbContext.Database.CurrentTransaction is null;
        var transaction = dbContext.Database.CurrentTransaction
            ?? await dbContext.Database.BeginTransactionAsync(cancellationToken);
        await using var ownedTransaction = ownsTransaction ? transaction : null;

        var updated = await dbContext.Database.ExecuteSqlInterpolatedAsync($"""
            UPDATE public.notification_outbox
            SET status = 'Failed', locked_until = NULL, lease_token = NULL,
                last_error = {errorCode}, updated_at = {now}
            WHERE id = {item.Id} AND lease_token = {item.LeaseToken};
            """, cancellationToken);

        if (updated != 1)
        {
            if (ownsTransaction)
                await transaction.RollbackAsync(cancellationToken);
            logger.LogWarning(
                "Failure alert for reminder {NotificationId} was suppressed because its outbox lease changed.",
                item.Id);
            return;
        }

        dbContext.NotificationFailureAlerts.Add(new NotificationFailureAlert
        {
            NotificationOutboxId = item.Id,
            RecipientUserId = item.RecipientUserId,
            Title = "A contract expiry reminder could not be sent",
            Message = "BlueSky could not obtain acceptance from the email provider for your contract expiry reminder. Please contact your Building Administrator.",
            CreatedAt = now
        });
        await dbContext.SaveChangesAsync(cancellationToken);
        if (ownsTransaction)
            await transaction.CommitAsync(cancellationToken);

        logger.LogError(
            "Expiry reminder {NotificationId} failed after the 24-hour provider retry window.",
            item.Id);
    }

    private async Task RetryOrFailAsync(
        NotificationOutbox item,
        string errorCode,
        CancellationToken cancellationToken)
    {
        var now = timeProvider.GetUtcNow();
        var firstAttemptAt = item.FirstAttemptAt ?? now;

        if (now - firstAttemptAt < RetryWindow)
        {
            var updated = await dbContext.Database.ExecuteSqlInterpolatedAsync($"""
                UPDATE public.notification_outbox
                SET status = 'Pending', next_attempt_at = {now.Add(RetryInterval)},
                    locked_until = NULL, lease_token = NULL, last_error = {errorCode},
                    updated_at = {now}
                WHERE id = {item.Id} AND lease_token = {item.LeaseToken};
                """, cancellationToken);
            if (updated != 1)
                logger.LogWarning("Retry for reminder {NotificationId} was not scheduled because its outbox lease changed.", item.Id);
            return;
        }

        await FailAfterRetryWindowAsync(item, errorCode, cancellationToken);
    }
}
