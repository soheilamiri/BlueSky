/*
BlueSky building creation API validation suite — database verification

Template instructions:
1. Run Run-BuildingValidationTests.ps1 from Windows PowerShell.
2. The PowerShell script generates a run-specific SQL copy in tools/ApiValidationTests/results/ and inserts the Run ID automatically.
3. Open the generated Verify-BuildingValidationTests-<RunId>.sql file in Jam SQL Studio and execute the entire query.
4. Do not execute this template directly; its <RUN_ID> placeholders are replaced in the generated copy.

Expected:
- The valid positive-control request and seven exact-maximum boundary requests: 1 building and 1 physical address each.
- Each invalid request: 0 buildings and 0 physical addresses.
- Exact-maximum positive cases must persist the boundary value at the expected character length.

This query is read-only. It does not delete test data.
*/

WITH test_cases (
    test_id,
    test_name,
    plate_number,
    street_address,
    address_match_by_region,
    expected_building_count,
    expected_address_count,
    boundary_field,
    expected_boundary_length
) AS (
    VALUES
        ('BLD-CRE-001', 'Valid request / positive control', 'AUTOVAL-<RUN_ID>-01', 'Validation Suite <RUN_ID> 01', FALSE, 1, 1, NULL::text, NULL::integer),
        ('BLD-CRE-002', 'Duplicate building plate at same physical address', 'AUTOVAL-<RUN_ID>-01', 'Validation Suite <RUN_ID> 01', FALSE, 1, 1, NULL::text, NULL::integer),
        ('BLD-VAL-001', 'Invalid IANA timezone', 'AUTOVAL-<RUN_ID>-02', 'Validation Suite <RUN_ID> 02', FALSE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-002', 'Missing building name', 'AUTOVAL-<RUN_ID>-03', 'Validation Suite <RUN_ID> 03', FALSE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-003', 'Whitespace-only building name', 'AUTOVAL-<RUN_ID>-04', 'Validation Suite <RUN_ID> 04', FALSE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-004', 'Invalid country-code format', 'AUTOVAL-<RUN_ID>-05', 'Validation Suite <RUN_ID> 05', FALSE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-021', 'Country code has valid format but is not assigned', 'AUTOVAL-<RUN_ID>-22', 'Validation Suite <RUN_ID> 22', FALSE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-005', 'Whitespace-only city', 'AUTOVAL-<RUN_ID>-06', 'Validation Suite <RUN_ID> 06', FALSE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-006', 'Whitespace-only street address', 'AUTOVAL-<RUN_ID>-07', 'Validation Suite <RUN_ID> 07', TRUE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-007', 'Building name at maximum length (150)', 'AUTOVAL-<RUN_ID>-08', 'Validation Suite <RUN_ID> 08', FALSE, 1, 1, 'name', 150),
        ('BLD-VAL-008', 'Building name exceeds maximum length (151)', 'AUTOVAL-<RUN_ID>-09', 'Validation Suite <RUN_ID> 09', FALSE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-009', 'Building plate number at maximum length (50)', 'AUTOVAL-<RUN_ID>-09-' || repeat('P', 50 - length('AUTOVAL-<RUN_ID>-09-')), 'Validation Suite <RUN_ID> 10', FALSE, 1, 1, 'plate', 50),
        ('BLD-VAL-010', 'Building plate number exceeds maximum length (51)', 'AUTOVAL-<RUN_ID>-10-' || repeat('P', 51 - length('AUTOVAL-<RUN_ID>-10-')), 'Validation Suite <RUN_ID> 11', FALSE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-011', 'Postal code at maximum length (20)', 'AUTOVAL-<RUN_ID>-12', 'Validation Suite <RUN_ID> 12', FALSE, 1, 1, 'postal_code', 20),
        ('BLD-VAL-012', 'Postal code exceeds maximum length (21)', 'AUTOVAL-<RUN_ID>-13', 'Validation Suite <RUN_ID> 13', FALSE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-013', 'City at maximum length (120)', 'AUTOVAL-<RUN_ID>-14', 'Validation Suite <RUN_ID> 14', FALSE, 1, 1, 'city', 120),
        ('BLD-VAL-014', 'City exceeds maximum length (121)', 'AUTOVAL-<RUN_ID>-15', 'Validation Suite <RUN_ID> 15', FALSE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-015', 'Street address at maximum length (255)', 'AUTOVAL-<RUN_ID>-16', 'Street <RUN_ID> ' || repeat('S', 255 - length('Street <RUN_ID> ')), FALSE, 1, 1, 'street_address', 255),
        ('BLD-VAL-016', 'Street address exceeds maximum length (256)', 'AUTOVAL-<RUN_ID>-17', 'Validation Suite <RUN_ID> 17', TRUE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-017', 'Region at maximum length (120)', 'AUTOVAL-<RUN_ID>-18', 'Validation Suite <RUN_ID> 18', FALSE, 1, 1, 'region', 120),
        ('BLD-VAL-018', 'Region exceeds maximum length (121)', 'AUTOVAL-<RUN_ID>-19', 'Validation Suite <RUN_ID> 19', FALSE, 0, 0, NULL::text, NULL::integer),
        ('BLD-VAL-019', 'Address line 2 at maximum length (255)', 'AUTOVAL-<RUN_ID>-20', 'Validation Suite <RUN_ID> 20', FALSE, 1, 1, 'address_line2', 255),
        ('BLD-VAL-020', 'Address line 2 exceeds maximum length (256)', 'AUTOVAL-<RUN_ID>-21', 'Validation Suite <RUN_ID> 21', FALSE, 0, 0, NULL::text, NULL::integer)
),
observed AS (
    SELECT
        tc.*,
        (
            SELECT COUNT(*)
            FROM public.buildings AS b
            WHERE b.building_plate_number = tc.plate_number
        ) AS actual_building_count,
        CASE
            WHEN tc.address_match_by_region THEN (
                SELECT COUNT(*)
                FROM public.physical_addresses AS pa
                WHERE pa.region = tc.street_address
            )
            ELSE (
                SELECT COUNT(*)
                FROM public.physical_addresses AS pa
                WHERE pa.street_address = tc.street_address
            )
        END AS actual_address_count,
        CASE
            WHEN tc.boundary_field IS NULL THEN NULL
            ELSE (
                SELECT MAX(
                    CASE tc.boundary_field
                        WHEN 'name' THEN char_length(b.name)
                        WHEN 'plate' THEN char_length(b.building_plate_number)
                        WHEN 'postal_code' THEN char_length(pa.postal_code)
                        WHEN 'city' THEN char_length(pa.city)
                        WHEN 'street_address' THEN char_length(pa.street_address)
                        WHEN 'region' THEN char_length(pa.region)
                        WHEN 'address_line2' THEN char_length(pa.address_line_2)
                    END
                )
                FROM public.buildings AS b
                JOIN public.physical_addresses AS pa
                    ON pa.id = b.physical_address_id
                WHERE b.building_plate_number = tc.plate_number
            )
        END AS actual_boundary_length
    FROM test_cases AS tc
)
SELECT
    test_id,
    test_name,
    expected_building_count,
    actual_building_count,
    expected_address_count,
    actual_address_count,
    expected_boundary_length,
    actual_boundary_length,
    CASE
        WHEN actual_building_count = expected_building_count
         AND actual_address_count = expected_address_count
         AND (
             expected_boundary_length IS NULL
             OR actual_boundary_length = expected_boundary_length
         )
        THEN 'PASS'
        ELSE 'FAIL'
    END AS database_result
FROM observed
ORDER BY test_id;

/*
Expected: twenty-three rows, all database_result = PASS.
For the seven exact-maximum tests, actual_boundary_length must equal the
configured maximum. This query never deletes test data.
*/
