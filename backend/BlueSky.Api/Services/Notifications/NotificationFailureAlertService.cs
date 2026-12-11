using BlueSky.Api.Contracts.Notifications;
using BlueSky.Api.Data;
using Microsoft.EntityFrameworkCore;

namespace BlueSky.Api.Services.Notifications;

/// <summary>
/// Returns and acknowledges only alerts owned by the resolved local user.
/// </summary>
public sealed class NotificationFailureAlertService(
    BlueSkyDbContext dbContext,
    TimeProvider timeProvider)
{
    public async Task<IReadOnlyList<NotificationFailureAlertResponse>> ListAsync(
        Guid recipientUserId,
        bool unreadOnly,
        int pageSize,
        CancellationToken cancellationToken)
    {
        if (recipientUserId == Guid.Empty || pageSize is < 1 or > 100)
            return Array.Empty<NotificationFailureAlertResponse>();

        var query = dbContext.NotificationFailureAlerts
            .AsNoTracking()
            .Where(item => item.RecipientUserId == recipientUserId);

        if (unreadOnly)
            query = query.Where(item => item.ReadAt == null);

        return await query
            .OrderByDescending(item => item.CreatedAt)
            .ThenByDescending(item => item.Id)
            .Take(pageSize)
            .Select(item => new NotificationFailureAlertResponse(
                item.Id,
                item.Title,
                item.Message,
                item.CreatedAt,
                item.ReadAt))
            .ToArrayAsync(cancellationToken);
    }

    public async Task<bool> MarkReadAsync(
        Guid recipientUserId,
        Guid alertId,
        CancellationToken cancellationToken)
    {
        if (recipientUserId == Guid.Empty || alertId == Guid.Empty)
            return false;

        var now = timeProvider.GetUtcNow();
        var affected = await dbContext.NotificationFailureAlerts
            .Where(item =>
                item.Id == alertId &&
                item.RecipientUserId == recipientUserId &&
                item.ReadAt == null)
            .ExecuteUpdateAsync(
                setters => setters.SetProperty(item => item.ReadAt, now),
                cancellationToken);

        return affected == 1;
    }
}
