using BlueSky.Api.Data;
using BlueSky.Api.Domain.Buildings;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;
using Npgsql;
using NpgsqlTypes;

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

        await dbContext.Database.OpenConnectionAsync(cancellationToken);

        try
        {
            await using var command = new NpgsqlCommand(
                """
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
                    @countryCode,
                    @postalCode,
                    @city,
                    @region,
                    @streetAddress,
                    @addressLine2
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
                RETURNING id;
                """,
                (NpgsqlConnection)dbContext.Database.GetDbConnection(),
                (NpgsqlTransaction?)dbContext.Database.CurrentTransaction?.GetDbTransaction());

            command.Parameters.AddWithValue("countryCode", NpgsqlDbType.Varchar, countryCode);
            command.Parameters.AddWithValue("postalCode", NpgsqlDbType.Varchar, (object?)postalCode ?? DBNull.Value);
            command.Parameters.AddWithValue("city", NpgsqlDbType.Varchar, city);
            command.Parameters.AddWithValue("region", NpgsqlDbType.Varchar, (object?)region ?? DBNull.Value);
            command.Parameters.AddWithValue("streetAddress", NpgsqlDbType.Varchar, streetAddress);
            command.Parameters.AddWithValue("addressLine2", NpgsqlDbType.Varchar, (object?)addressLine2 ?? DBNull.Value);

            var insertedId = await command.ExecuteScalarAsync(cancellationToken);

            if (insertedId is Guid id)
            {
                return id;
            }

            // A concurrent request may have inserted the same normalized address.
            // A separate statement under READ COMMITTED can see that committed row.
            command.CommandText =
                """
                SELECT id
                FROM public.physical_addresses
                WHERE lower(btrim(country_code)) = lower(btrim(@countryCode))
                  AND COALESCE(NULLIF(lower(btrim(postal_code)), ''), '')
                      = COALESCE(NULLIF(lower(btrim(@postalCode)), ''), '')
                  AND lower(btrim(city)) = lower(btrim(@city))
                  AND COALESCE(NULLIF(lower(btrim(region)), ''), '')
                      = COALESCE(NULLIF(lower(btrim(@region)), ''), '')
                  AND lower(btrim(street_address)) = lower(btrim(@streetAddress))
                  AND COALESCE(NULLIF(lower(btrim(address_line_2)), ''), '')
                      = COALESCE(NULLIF(lower(btrim(@addressLine2)), ''), '');
                """;

            var existingId = await command.ExecuteScalarAsync(cancellationToken);

            return existingId is Guid existingAddressId
                ? existingAddressId
                : throw new InvalidOperationException(
                    "The normalized physical address was not found after the insert conflict.");
        }
        finally
        {
            await dbContext.Database.CloseConnectionAsync();
        }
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
