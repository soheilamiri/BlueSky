/*
BlueSky building creation API validation suite — database verification

Template instructions:
1. Run Run-BuildingValidationTests.ps1 from Windows PowerShell.
2. The PowerShell script generates a run-specific SQL copy in tools/ApiValidationTests/results/ and inserts the Run ID automatically.
3. Open the generated Verify-BuildingValidationTests-<RunId>.sql file in Jam SQL Studio and execute the entire query.
4. Do not execute this template directly; its <RUN_ID> placeholders are replaced in the generated copy.

Expected:
- The valid positive-control request: 1 building and 1 physical address.
- Each invalid request: 0 buildings and 0 physical addresses.

This query is read-only. It does not delete test data.
*/

WITH test_cases (
    test_id,
    test_name,
    plate_number,
    street_address,
    expected_building_count,
    expected_address_count
) AS (
    VALUES
        ('BLD-CRE-001', 'Valid request / positive control', 'AUTOVAL-<RUN_ID>-01', 'Validation Suite <RUN_ID> 01', 1, 1),
        ('BLD-VAL-001', 'Invalid IANA timezone', 'AUTOVAL-<RUN_ID>-02', 'Validation Suite <RUN_ID> 02', 0, 0),
        ('BLD-VAL-002', 'Missing building name', 'AUTOVAL-<RUN_ID>-03', 'Validation Suite <RUN_ID> 03', 0, 0),
        ('BLD-VAL-003', 'Whitespace-only building name', 'AUTOVAL-<RUN_ID>-04', 'Validation Suite <RUN_ID> 04', 0, 0),
        ('BLD-VAL-004', 'Invalid country-code format', 'AUTOVAL-<RUN_ID>-05', 'Validation Suite <RUN_ID> 05', 0, 0),
        ('BLD-VAL-005', 'Whitespace-only city', 'AUTOVAL-<RUN_ID>-06', 'Validation Suite <RUN_ID> 06', 0, 0),
        ('BLD-VAL-006', 'Whitespace-only street address', 'AUTOVAL-<RUN_ID>-07', 'Validation Suite <RUN_ID> 07', 0, 0)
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
            WHEN tc.test_name = 'Whitespace-only street address' THEN (
                SELECT COUNT(*)
                FROM public.physical_addresses AS pa
                WHERE pa.region = tc.street_address
            )
            ELSE (
                SELECT COUNT(*)
                FROM public.physical_addresses AS pa
                WHERE pa.street_address = tc.street_address
            )
        END AS actual_address_count
    FROM test_cases AS tc
)
SELECT
    test_id,
    test_name,
    expected_building_count,
    actual_building_count,
    expected_address_count,
    actual_address_count,
    CASE
        WHEN actual_building_count = expected_building_count
         AND actual_address_count = expected_address_count
        THEN 'PASS'
        ELSE 'FAIL'
    END AS database_result
FROM observed
ORDER BY plate_number;

/*
Expected: seven rows, all database_result = PASS.
If any row is FAIL, inspect the matching request and records before rerunning.
This query never deletes test data.
*/
