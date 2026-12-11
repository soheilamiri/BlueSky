using BlueSky.Api.Domain.Identity;

namespace BlueSky.Api.Domain.Notifications;

public sealed class NotificationFailureAlert
{
    public Guid Id { get; set; }
    public Guid NotificationOutboxId { get; set; }
    public Guid RecipientUserId { get; set; }
    public string Title { get; set; } = null!;
    public string Message { get; set; } = null!;
    public DateTimeOffset CreatedAt { get; set; }
    public DateTimeOffset? ReadAt { get; set; }

    public NotificationOutbox NotificationOutbox { get; set; } = null!;
    public User RecipientUser { get; set; } = null!;
}
