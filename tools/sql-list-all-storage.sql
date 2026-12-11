SELECT
    b.id AS building_id,
    b.name AS building_name,

    a.id AS storage_id,
    a.asset_code,
    a.name AS storage_name,
    a.category,
    a.description,
    a.status,
    a.created_at,
    a.updated_at

FROM public.assets a
INNER JOIN public.buildings b
    ON b.id = a.building_id

WHERE a.asset_type = 'StorageUnit'

ORDER BY
    b.name,
    a.asset_code;
