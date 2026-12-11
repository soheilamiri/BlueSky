WITH new_floor AS (
    INSERT INTO public.floors (
        building_id,
        floor_label
    )
    SELECT
        id,
        '1'
    FROM public.buildings
    WHERE id = '8f2f5172-8ada-418b-b1a0-6b4d0ae5b1e2'::uuid
    RETURNING id, building_id, floor_label
),
new_apartment AS (
    INSERT INTO public.apartments (
        floor_id,
        apartment_number,
        status
    )
    SELECT
        id,
        'A-001',
        'Active'
    FROM new_floor
    RETURNING id, floor_id, apartment_number, status
)
SELECT
    b.id AS building_id,
    b.name AS building_name,
    f.id AS floor_id,
    f.floor_label,
    a.id AS apartment_id,
    a.apartment_number,
    a.status AS apartment_status
FROM new_floor f
INNER JOIN new_apartment a
    ON a.floor_id = f.id
INNER JOIN public.buildings b
    ON b.id = f.building_id;
