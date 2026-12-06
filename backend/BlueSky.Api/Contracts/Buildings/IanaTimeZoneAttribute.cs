using System.ComponentModel.DataAnnotations;

namespace BlueSky.Api.Contracts.Buildings;

[AttributeUsage(AttributeTargets.Property | AttributeTargets.Field | AttributeTargets.Parameter)]
public sealed class IanaTimeZoneAttribute : ValidationAttribute
{
    public IanaTimeZoneAttribute()
        : base("The {0} field must contain a valid IANA timezone identifier.")
    {
    }

    public override bool IsValid(object? value)
    {
        // RequiredAttribute handles null, empty and whitespace-only values.
        if (value is not string timezoneId || string.IsNullOrWhiteSpace(timezoneId))
        {
            return true;
        }

        // Require an IANA identifier rather than accepting a Windows timezone ID.
        if (!TimeZoneInfo.TryConvertIanaIdToWindowsId(timezoneId, out _))
        {
            return false;
        }

        try
        {
            _ = TimeZoneInfo.FindSystemTimeZoneById(timezoneId);
            return true;
        }
        catch (TimeZoneNotFoundException)
        {
            return false;
        }
        catch (InvalidTimeZoneException)
        {
            return false;
        }
    }
}
