SELECT
    b.id AS building_id,
    b.name AS building_name,
    b.building_plate_number,

    a.id AS parking_id,
    a.asset_code,
    a.name AS parking_name,
    a.category,
    a.description,
    a.status,
    a.created_at,
    a.updated_at

FROM public.assets a
INNER JOIN public.buildings b
    ON b.id = a.building_id

WHERE a.asset_type = 'ParkingSpace'

ORDER BY
    b.name,
    a.asset_code;
