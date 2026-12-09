using BlueSky.Api.Tests.TestSupport;

namespace BlueSky.Api.Tests.TestSupport;

public sealed class ManualTimeProviderTests
{
    [Fact]
    public void GetUtcNow_ReturnsInitialInstantInUtc()
    {
        var clock = new ManualTimeProvider(
            new DateTimeOffset(2026, 12, 9, 15, 0, 0, TimeSpan.FromHours(2)));

        Assert.Equal(
            new DateTimeOffset(2026, 12, 9, 13, 0, 0, TimeSpan.Zero),
            clock.GetUtcNow());
    }

    [Fact]
    public void Advance_MovesClockByRequestedDuration()
    {
        var initial = new DateTimeOffset(2026, 12, 9, 13, 0, 0, TimeSpan.Zero);
        var clock = new ManualTimeProvider(initial);

        clock.Advance(TimeSpan.FromMinutes(10));

        Assert.Equal(initial.AddMinutes(10), clock.GetUtcNow());
    }

    [Fact]
    public void SetUtcNow_ReplacesCurrentInstant()
    {
        var clock = new ManualTimeProvider(
            new DateTimeOffset(2026, 12, 9, 13, 0, 0, TimeSpan.Zero));
        var replacement = new DateTimeOffset(
            2026, 12, 10, 8, 30, 0, TimeSpan.FromHours(2));

        clock.SetUtcNow(replacement);

        Assert.Equal(replacement.ToUniversalTime(), clock.GetUtcNow());
    }
}
