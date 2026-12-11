using BlueSky.Api.Contracts;
using BlueSky.Api.Services.Notifications;

namespace BlueSky.Api.Endpoints;

public static class NotificationFailureAlertEndpoints
{
    public static RouteGroupBuilder MapNotificationFailureAlertEndpoints(
        this RouteGroupBuilder endpoints)
    {
        endpoints.MapGet("/me/notification-failure-alerts", async (
            HttpContext httpContext,
            NotificationFailureAlertService service,
            bool unreadOnly = false,
            int pageSize = 50,
            CancellationToken cancellationToken = default) =>
        {
            var userId = ResolveUserId(httpContext);
            if (userId is null)
                return Results.Unauthorized();
            if (pageSize is < 1 or > 100)
                return Results.BadRequest(new ApiErrorResponse("invalid_page_size", "Page size must be between 1 and 100."));

            var alerts = await service.ListAsync(
                userId.Value, unreadOnly, pageSize, cancellationToken);
            return Results.Ok(alerts);
        });

        endpoints.MapPatch("/me/notification-failure-alerts/{alertId:guid}/read", async (
            Guid alertId,
            HttpContext httpContext,
            NotificationFailureAlertService service,
            CancellationToken cancellationToken) =>
        {
            var userId = ResolveUserId(httpContext);
            if (userId is null)
                return Results.Unauthorized();

            var updated = await service.MarkReadAsync(
                userId.Value, alertId, cancellationToken);
            return updated ? Results.NoContent() : Results.NotFound();
        });

        return endpoints;
    }

    private static Guid? ResolveUserId(HttpContext httpContext)
    {
        var environment = httpContext.RequestServices.GetRequiredService<IHostEnvironment>();
        if (environment.IsDevelopment())
        {
            var header = httpContext.Request.Headers[
                "X-Development-Acting-User-Id"].ToString();
            return Guid.TryParse(header, out var developmentUserId) &&
                   developmentUserId != Guid.Empty
                ? developmentUserId
                : null;
        }

        var claim = httpContext.User.FindFirst("bluesky_user_id")?.Value;
        return Guid.TryParse(claim, out var localUserId) &&
               localUserId != Guid.Empty
            ? localUserId
            : null;
    }
}
