using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using BlueSky.Api.Domain.Notifications;
using BlueSky.Api.Services.Notifications;
using Microsoft.Extensions.Options;

namespace BlueSky.Api.Tests.Services.Notifications;

public sealed class EmailProviderClientTests
{
    [Fact]
    public async Task SendContractExpiryReminderAsync_WhenProviderAccepts_ReturnsAcceptedAndSendsIdempotencyKey()
    {
        string? capturedIdempotencyKey = null;
        string? capturedBody = null;
        var handler = new StubHandler(async (request, cancellationToken) =>
        {
            capturedIdempotencyKey = request.Headers.GetValues("Idempotency-Key").Single();
            capturedBody = await request.Content!.ReadAsStringAsync(cancellationToken);
            return new HttpResponseMessage(HttpStatusCode.Accepted);
        });
        using var httpClient = new HttpClient(handler);
        var client = CreateClient(httpClient);
        var notification = CreateNotification();

        var result = await client.SendContractExpiryReminderAsync(
            notification,
            CancellationToken.None);

        Assert.True(result.Accepted);
        Assert.Null(result.ErrorCode);
        Assert.Equal(notification.Id.ToString("N"), capturedIdempotencyKey);

        using var document = JsonDocument.Parse(capturedBody!);
        Assert.Equal("resident@example.test",
            document.RootElement.GetProperty("to")[0].GetProperty("email").GetString());
        Assert.Contains("10 days",
            document.RootElement.GetProperty("text").GetString());
    }

    [Fact]
    public async Task SendContractExpiryReminderAsync_WhenProviderRejects_ReturnsProviderStatusCode()
    {
        using var httpClient = new HttpClient(
            new StubHandler((_, _) =>
                Task.FromResult(new HttpResponseMessage(HttpStatusCode.ServiceUnavailable))));
        var client = CreateClient(httpClient);

        var result = await client.SendContractExpiryReminderAsync(
            CreateNotification(),
            CancellationToken.None);

        Assert.False(result.Accepted);
        Assert.Equal("provider_http_503", result.ErrorCode);
    }

    [Fact]
    public async Task SendContractExpiryReminderAsync_WhenTransportFails_ReturnsTransportError()
    {
        using var httpClient = new HttpClient(
            new StubHandler((_, _) => throw new HttpRequestException("network error")));
        var client = CreateClient(httpClient);

        var result = await client.SendContractExpiryReminderAsync(
            CreateNotification(),
            CancellationToken.None);

        Assert.False(result.Accepted);
        Assert.Equal("provider_transport_error", result.ErrorCode);
    }

    [Fact]
    public async Task SendContractExpiryReminderAsync_WhenProviderTimesOut_ReturnsTimeout()
    {
        using var httpClient = new HttpClient(
            new StubHandler((_, _) => throw new TaskCanceledException("request timeout")));
        var client = CreateClient(httpClient);

        var result = await client.SendContractExpiryReminderAsync(
            CreateNotification(),
            CancellationToken.None);

        Assert.False(result.Accepted);
        Assert.Equal("provider_timeout", result.ErrorCode);
    }

    [Fact]
    public async Task SendContractExpiryReminderAsync_WhenCallerCancels_PropagatesCancellation()
    {
        using var httpClient = new HttpClient(
            new StubHandler((_, _) => throw new OperationCanceledException()));
        var client = CreateClient(httpClient);
        using var cancellation = new CancellationTokenSource();
        cancellation.Cancel();

        await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
            client.SendContractExpiryReminderAsync(
                CreateNotification(),
                cancellation.Token));
    }

    private static EmailProviderClient CreateClient(HttpClient httpClient)
    {
        var options = Options.Create(new EmailProviderOptions
        {
            Endpoint = "https://mail.example.test/v1/messages",
            ApiKey = "unit-test-key",
            FromAddress = "noreply@example.test",
            FromName = "BlueSky Test"
        });
        return new EmailProviderClient(httpClient, options);
    }

    private static NotificationOutbox CreateNotification()
        => new()
        {
            Id = Guid.Parse("a38ca2aa-6e32-4e16-b9f2-4c45f9d11111"),
            NotificationType = "ContractExpiryReminder",
            RecipientEmail = "resident@example.test",
            DaysBeforeExpiry = 10,
            ContractExpiryDate = new DateOnly(2027, 4, 1)
        };

    private sealed class StubHandler(
        Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> handler)
        : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
            => handler(request, cancellationToken);
    }
}
