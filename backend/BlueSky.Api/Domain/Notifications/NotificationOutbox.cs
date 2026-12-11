using BlueSky.Api.Domain.Buildings;
using BlueSky.Api.Domain.Contracts;
using BlueSky.Api.Domain.Identity;

namespace BlueSky.Api.Domain.Notifications;

public sealed class NotificationOutbox
{
    public Guid Id { get; set; }
    public string NotificationType { get; set; } = null!;
    public Guid BuildingId { get; set; }
    public Guid ContractId { get; set; }
    public Guid RecipientUserId { get; set; }
    public string RecipientEmail { get; set; } = null!;
    public DateOnly ContractExpiryDate { get; set; }
    public int DaysBeforeExpiry { get; set; }
    public string Status { get; set; } = "Pending";
    public int AttemptCount { get; set; }
    public DateTimeOffset? FirstAttemptAt { get; set; }
    public DateTimeOffset NextAttemptAt { get; set; }
    public DateTimeOffset? LockedUntil { get; set; }
    public Guid? LeaseToken { get; set; }
    public DateTimeOffset? ProviderAcceptedAt { get; set; }
    public string? LastError { get; set; }
    public DateTimeOffset CreatedAt { get; set; }
    public DateTimeOffset UpdatedAt { get; set; }

    public Building Building { get; set; } = null!;
    public Contract Contract { get; set; } = null!;
    public User RecipientUser { get; set; } = null!;
}
