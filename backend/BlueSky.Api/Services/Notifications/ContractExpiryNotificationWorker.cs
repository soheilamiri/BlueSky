namespace BlueSky.Api.Services.Notifications;

/// <summary>
/// Runs reminder scheduling and outbox delivery in a bounded polling loop.
/// The durable outbox survives process restarts and multiple worker instances.
/// </summary>
public sealed class ContractExpiryNotificationWorker(
    IServiceScopeFactory scopeFactory,
    ILogger<ContractExpiryNotificationWorker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromMinutes(5));

        do
        {
            try
            {
                using var scope = scopeFactory.CreateScope();
                var processor = scope.ServiceProvider
                    .GetRequiredService<ContractExpiryNotificationProcessor>();
                await processor.ProcessBatchAsync(20, stoppingToken);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                break;
            }
            catch (Exception exception)
            {
                logger.LogError(
                    exception,
                    "Contract expiry notification processing failed. The worker will retry on its next polling cycle.");
            }
        }
        while (await timer.WaitForNextTickAsync(stoppingToken));
    }
}
