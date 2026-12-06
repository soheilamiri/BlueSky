using BlueSky.Api.Data;
using BlueSky.Api.Domain.Buildings;
using Microsoft.EntityFrameworkCore;

namespace BlueSky.Api.Services.Buildings;

public sealed class PhysicalAddressResolver(BlueSkyDbContext dbContext)
{
    public async Task<Guid> ResolveIdAsync(
        PhysicalAddress address,
        CancellationToken cancellationToken)
    {
        var countryCode = NormalizeRequired(address.CountryCode).ToUpperInvariant();
        var postalCode = NormalizeOptional(address.PostalCode);
        var city = NormalizeRequired(address.City);
        var region = NormalizeOptional(address.Region);
        var streetAddress = NormalizeRequired(address.StreetAddress);
        var addressLine2 = NormalizeOptional(address.AddressLine2);

        var insertedId = await dbContext.Database
            .SqlQuery<Guid>($"""
                INSERT INTO public.physical_addresses (
                    id,
                    country_code,
                    postal_code,
                    city,
                    region,
                    street_address,
                    address_line_2
                )
                VALUES (
                    gen_random_uuid(),
                    {countryCode},
                    {postalCode},
                    {city},
                    {region},
                    {streetAddress},
                    {addressLine2}
                )
                ON CONFLICT (
                    lower(btrim(country_code)),
                    COALESCE(NULLIF(lower(btrim(postal_code)), ''), ''),
                    lower(btrim(city)),
                    COALESCE(NULLIF(lower(btrim(region)), ''), ''),
                    lower(btrim(street_address)),
                    COALESCE(NULLIF(lower(btrim(address_line_2)), ''), '')
                )
                DO NOTHING
                RETURNING id AS "Value"
                """)
            .SingleOrDefaultAsync(cancellationToken);

        if (insertedId != Guid.Empty)
        {
            return insertedId;
        }

        // A concurrent request may have inserted the same normalized address.
        // This is a separate SQL statement so READ COMMITTED sees its committed row.
        return await dbContext.Database
            .SqlQuery<Guid>($"""
                SELECT id AS "Value"
                FROM public.physical_addresses
                WHERE lower(btrim(country_code)) = lower(btrim({countryCode}))
                  AND COALESCE(NULLIF(lower(btrim(postal_code)), ''), '')
                      = COALESCE(NULLIF(lower(btrim({postalCode})), ''), '')
                  AND lower(btrim(city)) = lower(btrim({city}))
                  AND COALESCE(NULLIF(lower(btrim(region)), ''), '')
                      = COALESCE(NULLIF(lower(btrim({region})), ''), '')
                  AND lower(btrim(street_address)) = lower(btrim({streetAddress}))
                  AND COALESCE(NULLIF(lower(btrim(address_line_2)), ''), '')
                      = COALESCE(NULLIF(lower(btrim({addressLine2})), ''), '')
                """)
            .SingleAsync(cancellationToken);
    }

    private static string NormalizeRequired(string value)
    {
        return value.Trim(' ');
    }

    private static string? NormalizeOptional(string? value)
    {
        if (value is null)
        {
            return null;
        }

        var normalized = value.Trim(' ');
        return normalized.Length == 0 ? null : normalized;
    }
}
