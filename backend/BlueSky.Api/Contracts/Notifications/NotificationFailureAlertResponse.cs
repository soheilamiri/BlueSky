namespace BlueSky.Api.Contracts.Notifications;

public sealed record NotificationFailureAlertResponse(
    Guid Id,
    string Title,
    string Message,
    DateTimeOffset CreatedAt,
    DateTimeOffset? ReadAt);
