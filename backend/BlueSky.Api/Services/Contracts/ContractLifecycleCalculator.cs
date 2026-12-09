using BlueSky.Api.Domain.Contracts;

namespace BlueSky.Api.Services.Contracts;

/// <summary>
/// Calculates the effective contract lifecycle status using the building's local calendar date.
/// This class does not persist or mutate the contract.
/// </summary>
public sealed class ContractLifecycleCalculator(TimeProvider timeProvider)
{
    public string CalculateStatus(Contract contract, string buildingTimeZoneId)
    {
        ArgumentNullException.ThrowIfNull(contract);
        ArgumentException.ThrowIfNullOrWhiteSpace(buildingTimeZoneId);

        if (string.Equals(contract.Status, "Revoked", StringComparison.Ordinal))
        {
            return "Revoked";
        }

        if (contract.ValidTo < contract.ValidFrom)
        {
            throw new ArgumentException(
                "Contract ValidTo must be on or after ValidFrom.",
                nameof(contract));
        }

        var buildingTimeZone = TimeZoneInfo.FindSystemTimeZoneById(buildingTimeZoneId);
        var buildingLocalNow = TimeZoneInfo.ConvertTime(
            timeProvider.GetUtcNow(),
            buildingTimeZone);
        var buildingLocalDate = DateOnly.FromDateTime(buildingLocalNow.DateTime);

        if (buildingLocalDate < contract.ValidFrom)
        {
            return "Scheduled";
        }

        if (buildingLocalDate <= contract.ValidTo)
        {
            return "Active";
        }

        return "Expired";
    }
}
