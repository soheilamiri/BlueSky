SELECT
    b.name AS building_name,
    f.floor_label,
    a.id AS apartment_id,
    a.apartment_number,
    a.status
FROM public.apartments a
INNER JOIN public.floors f
    ON f.id = a.floor_id
INNER JOIN public.buildings b
    ON b.id = f.building_id
WHERE b.id = '8f2f5172-8ada-418b-b1a0-6b4d0ae5b1e2'::uuid;
