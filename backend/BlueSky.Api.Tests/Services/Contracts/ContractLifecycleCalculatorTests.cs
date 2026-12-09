using BlueSky.Api.Domain.Contracts;
using BlueSky.Api.Services.Contracts;
using BlueSky.Api.Tests.TestSupport;

namespace BlueSky.Api.Tests.Services.Contracts;

public sealed class ContractLifecycleCalculatorTests
{
    private static readonly DateOnly ValidFrom = new(2026, 12, 1);
    private static readonly DateOnly ValidTo = new(2026, 12, 9);
    private const string HelsinkiTimeZone = "Europe/Helsinki";

    [Fact(DisplayName = "CT-LIF-001: instant maps to local date before ValidFrom => Scheduled")]
    public void CalculateStatus_BeforeValidFrom_ReturnsScheduled()
    {
        var calculator = CreateCalculator("2026-11-30T21:59:00Z");

        var result = calculator.CalculateStatus(CreateContract(), HelsinkiTimeZone);

        Assert.Equal("Scheduled", result);
    }

    [Fact(DisplayName = "CT-LIF-002: local date equals ValidFrom => Active")]
    public void CalculateStatus_OnValidFrom_ReturnsActive()
    {
        var calculator = CreateCalculator("2026-11-30T22:00:00Z");

        var result = calculator.CalculateStatus(CreateContract(), HelsinkiTimeZone);

        Assert.Equal("Active", result);
    }

    [Fact(DisplayName = "CT-LIF-003: local date inside validity interval => Active")]
    public void CalculateStatus_InsideValidityInterval_ReturnsActive()
    {
        var calculator = CreateCalculator("2026-12-5T12:00:00Z");

        var result = calculator.CalculateStatus(CreateContract(), HelsinkiTimeZone);

        Assert.Equal("Active", result);
    }

    [Fact(DisplayName = "CT-LIF-004: local date equals inclusive ValidTo => Active")]
    public void CalculateStatus_OnInclusiveValidTo_ReturnsActive()
    {
        var calculator = CreateCalculator("2026-12-09T21:59:00Z");

        var result = calculator.CalculateStatus(CreateContract(), HelsinkiTimeZone);

        Assert.Equal("Active", result);
    }

    [Fact(DisplayName = "CT-LIF-005: instant exactly at expiry boundary => Expired")]
    public void CalculateStatus_AtExpiryBoundary_ReturnsExpired()
    {
        var calculator = CreateCalculator("2026-12-09T22:00:00Z");

        var result = calculator.CalculateStatus(CreateContract(), HelsinkiTimeZone);

        Assert.Equal("Expired", result);
    }

    [Fact(DisplayName = "CT-LIF-006: instant one tick before expiry boundary => Active")]
    public void CalculateStatus_OneTickBeforeExpiryBoundary_ReturnsActive()
    {
        var calculator = CreateCalculator("2026-12-09T21:59:59.9999999Z");

        var result = calculator.CalculateStatus(CreateContract(), HelsinkiTimeZone);

        Assert.Equal("Active", result);
    }

    [Fact(DisplayName = "CT-LIF-007: UTC date differs from building-local date => use building-local date")]
    public void CalculateStatus_WhenUtcAndBuildingDatesDiffer_UsesBuildingLocalDate()
    {
        var calculator = CreateCalculator("2026-11-30T22:30:00Z");

        var result = calculator.CalculateStatus(CreateContract(), HelsinkiTimeZone);

        Assert.Equal("Active", result);
    }

    [Fact(DisplayName = "CT-LIF-008: two instants on same building-local date => same date-derived status")]
    public void CalculateStatus_TwoInstantsOnSameLocalDate_ReturnSameStatus()
    {
        var contract = CreateContract();
        var calculator = CreateCalculator("2026-12-01T00:30:00Z");

        var firstResult = calculator.CalculateStatus(contract, HelsinkiTimeZone);

        ((ManualTimeProvider)calculatorTimeProvider(calculator))
            .SetUtcNow(DateTimeOffset.Parse("2026-12-01T20:00:00Z"));

        var secondResult = calculator.CalculateStatus(contract, HelsinkiTimeZone);

        Assert.Equal("Active", firstResult);
        Assert.Equal(firstResult, secondResult);
    }

    [Fact(DisplayName = "CT-LIF-009: unknown timezone => explicit validation failure")]
    public void CalculateStatus_UnknownTimeZone_ThrowsTimeZoneNotFoundException()
    {
        var calculator = CreateCalculator("2026-12-01T00:00:00Z");

        Assert.Throws<TimeZoneNotFoundException>(
            () => calculator.CalculateStatus(CreateContract(), "Invalid/BlueSky-Timezone"));
    }

    private static ContractLifecycleCalculator CreateCalculator(string utcInstant)
    {
        return new ContractLifecycleCalculator(
            new ManualTimeProvider(DateTimeOffset.Parse(utcInstant)));
    }

    private static Contract CreateContract()
    {
        return new Contract
        {
            ValidFrom = ValidFrom,
            ValidTo = ValidTo,
            Status = "Active"
        };
    }

    private static TimeProvider calculatorTimeProvider(ContractLifecycleCalculator calculator)
    {
        return TestClockAccessor.GetTimeProvider(calculator);
    }
}
