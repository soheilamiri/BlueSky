using System.Net.Http.Headers;
using System.Net.Http.Json;
using BlueSky.Api.Domain.Notifications;
using Microsoft.Extensions.Options;

namespace BlueSky.Api.Services.Notifications;

/// <summary>
/// Provider-neutral HTTP adapter. The configured provider must accept the
/// documented JSON payload and honor Idempotency-Key for safe retries.
/// A 2xx response means provider acceptance, not inbox delivery.
/// </summary>
public sealed class EmailProviderClient
{
    private readonly HttpClient _httpClient;
    private readonly EmailProviderOptions _options;
    private readonly Uri _endpoint;

    public EmailProviderClient(
        HttpClient httpClient,
        IOptions<EmailProviderOptions> options)
    {
        _httpClient = httpClient;
        _options = options.Value;

        if (!Uri.TryCreate(_options.Endpoint, UriKind.Absolute, out var endpoint) ||
            endpoint.Scheme != Uri.UriSchemeHttps)
        {
            throw new InvalidOperationException(
                "Notifications:Email:Endpoint must be an absolute HTTPS URL.");
        }

        _endpoint = endpoint;

        if (string.IsNullOrWhiteSpace(_options.ApiKey) ||
            string.IsNullOrWhiteSpace(_options.FromAddress))
        {
            throw new InvalidOperationException(
                "Notifications:Email:ApiKey and FromAddress are required when notifications are enabled.");
        }

        _httpClient.Timeout = TimeSpan.FromSeconds(30);
    }

    public async Task<EmailProviderResult> SendContractExpiryReminderAsync(
        NotificationOutbox notification,
        CancellationToken cancellationToken)
    {
        var daysText = notification.DaysBeforeExpiry == 0
            ? "today"
            : $"in {notification.DaysBeforeExpiry} days";

        var subject = "Your BlueSky building contract is approaching expiry";
        var body = notification.DaysBeforeExpiry == 0
            ? $"Your building contract expires today ({notification.ContractExpiryDate:yyyy-MM-dd}). Please contact your Building Administrator if you need assistance."
            : $"Your building contract expires {daysText} ({notification.ContractExpiryDate:yyyy-MM-dd}). Please contact your Building Administrator if you need assistance.";

        using var request = new HttpRequestMessage(HttpMethod.Post, _endpoint);
        request.Headers.Authorization =
            new AuthenticationHeaderValue("Bearer", _options.ApiKey);
        request.Headers.TryAddWithoutValidation(
            "Idempotency-Key",
            notification.Id.ToString("N"));
        request.Content = JsonContent.Create(new
        {
            from = new { email = _options.FromAddress, name = _options.FromName },
            to = new[] { new { email = notification.RecipientEmail } },
            subject,
            text = body
        });

        try
        {
            using var response = await _httpClient.SendAsync(
                request,
                HttpCompletionOption.ResponseHeadersRead,
                cancellationToken);

            return response.IsSuccessStatusCode
                ? EmailProviderResult.Success()
                : EmailProviderResult.Rejected(
                    $"provider_http_{(int)response.StatusCode}");
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            return EmailProviderResult.Rejected("provider_timeout");
        }
        catch (HttpRequestException)
        {
            return EmailProviderResult.Rejected("provider_transport_error");
        }
    }
}
