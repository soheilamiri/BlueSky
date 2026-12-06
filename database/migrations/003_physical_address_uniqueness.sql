-- BlueSky
-- Migration: 003_physical_address_uniqueness
-- Purpose: Prevent duplicate physical-address records using normalized address fields.
-- Address comparison is case-insensitive, trims surrounding spaces, and treats
-- NULL and empty optional values as equivalent.

BEGIN;

-- Fail safely if existing data already contains duplicate normalized addresses.
-- Resolve any reported duplicates before applying this migration.
DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM public.physical_addresses
        GROUP BY
            lower(btrim(country_code)),
            COALESCE(NULLIF(lower(btrim(postal_code)), ''), ''),
            lower(btrim(city)),
            COALESCE(NULLIF(lower(btrim(region)), ''), ''),
            lower(btrim(street_address)),
            COALESCE(NULLIF(lower(btrim(address_line_2)), ''), '')
        HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION
            'Migration 003 aborted: duplicate normalized physical addresses exist. Resolve duplicates before retrying.';
    END IF;
END
$$;

CREATE UNIQUE INDEX uq_physical_addresses_normalized
    ON public.physical_addresses (
        lower(btrim(country_code)),
        COALESCE(NULLIF(lower(btrim(postal_code)), ''), ''),
        lower(btrim(city)),
        COALESCE(NULLIF(lower(btrim(region)), ''), ''),
        lower(btrim(street_address)),
        COALESCE(NULLIF(lower(btrim(address_line_2)), ''), '')
    );

COMMENT ON INDEX public.uq_physical_addresses_normalized IS
    'Enforces case-insensitive physical-address uniqueness; surrounding spaces are ignored and NULL/empty optional fields are equivalent.';

COMMIT;
