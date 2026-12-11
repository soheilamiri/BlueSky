WITH floor_summary AS (
    SELECT
        f.building_id,
        COUNT(DISTINCT f.id) AS total_floors,
        COUNT(DISTINCT a.id) AS total_apartments
    FROM public.floors f
    LEFT JOIN public.apartments a
        ON a.floor_id = f.id
    GROUP BY f.building_id
),
entrance_summary AS (
    SELECT
        building_id,
        COUNT(*) AS total_entrances
    FROM public.building_entrances
    GROUP BY building_id
),
asset_summary AS (
    SELECT
        building_id,
        COUNT(*) AS total_assets
    FROM public.assets
    GROUP BY building_id
)
SELECT
    b.id AS building_id,
    b.name AS building_name,
    b.building_plate_number,
    b.status AS building_status,
    b.timezone,
    b.created_at,

    -- Physical address
    pa.country_code,
    pa.city,
    pa.region,
    pa.postal_code,
    pa.street_address,
    pa.address_line_2,

    -- Property inventory
    COALESCE(fs.total_floors, 0) AS total_floors,
    COALESCE(fs.total_apartments, 0) AS total_apartments,
    COALESCE(es.total_entrances, 0) AS total_entrances,
    COALESCE(ast.total_assets, 0) AS total_assets

FROM public.buildings b
INNER JOIN public.physical_addresses pa
    ON pa.id = b.physical_address_id
LEFT JOIN floor_summary fs
    ON fs.building_id = b.id
LEFT JOIN entrance_summary es
    ON es.building_id = b.id
LEFT JOIN asset_summary ast
    ON ast.building_id = b.id

ORDER BY b.name;
