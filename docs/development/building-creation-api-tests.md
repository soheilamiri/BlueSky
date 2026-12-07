# Building Creation API — Development Test Record

**Branch:** `feature/mvp1-database-foundation`  
**API:** `POST /api/v1/buildings`  
**Environment:** Development  
**Base URL:** `http://localhost:8080`  
**Test date:** 2026-12-06

## 1. Purpose

Record the development-mode HTTP and EF Core integration tests for building creation.

The tests verify that:

- A valid building can be created.
- The API assigns the `active` status; clients do not supply it.
- A physical address is normalized and reused.
- Multiple buildings can share one physical address when their plate numbers differ.
- The same plate number cannot be registered twice at the same physical address.
- PostgreSQL remains the final authority for uniqueness.

## 2. Development-only access boundary

The building creation route is mapped inside:

```csharp
if (app.Environment.IsDevelopment())
{
    app.MapPost("/api/v1/buildings", ...);
}
```

Therefore, this endpoint is available only when ASP.NET Core runs with `ASPNETCORE_ENVIRONMENT=Development`. It is not mapped in Staging or Production by this implementation.

Authentication is intentionally omitted for local development. Before exposing this functionality in a deployed environment, add authentication and a Platform Administrator authorization policy. Do not enable Development mode in a deployed environment as a substitute for authorization.

## 3. Start the API

Run inside the backend container:

```bash
cd /workspace/backend/BlueSky.Api
ASPNETCORE_ENVIRONMENT=Development dotnet run --no-launch-profile
```

Expected startup indicators:

```text
Now listening on: http://[::]:8080
Application started.
Hosting environment: Development
```

The message about overriding `HTTP_PORTS` is informational when `ASPNETCORE_URLS` from Docker Compose is configured.

## 4. HTTP test scenarios

The following commands use `curl.exe` and PowerShell line continuation (backtick). Run them from the Windows host where port 8080 is published.

### Test 1 — API liveness

**Command**

```powershell
curl.exe -i "http://localhost:8080/health/live"
```

**Expected:** `HTTP 200 OK`

**Observed:** `HTTP 200 OK`

Response:

```json
{"status":"Healthy"}
```

**Result:** PASS

### Test 2 — Create the first building

**Purpose:** Verify that a valid request creates a building and a physical address.

**Command**

```powershell
curl.exe -i -X POST "http://localhost:8080/api/v1/buildings" `
  -H "Content-Type: application/json" `
  -d '{
    "name": "BlueSky Test Building",
    "buildingPlateNumber": "TEST-001",
    "timezone": "Europe/Helsinki",
    "address": {
      "countryCode": "FI",
      "postalCode": "00100",
      "city": "Helsinki",
      "region": null,
      "streetAddress": "Testikatu 10",
      "addressLine2": null
    }
  }'
```

**Expected:** `HTTP 201 Created`

**Observed:** `HTTP 201 Created`

Observed identifiers and values:

| Field | Observed value |
|---|---|
| Building ID | `57a7e59c-267f-4a51-bd9f-56bfd3cd1eef` |
| Name | `BlueSky Test Building` |
| Plate number | `TEST-001` |
| Status | `active` |
| Timezone | `Europe/Helsinki` |
| Address ID | `5fa8ef17-974a-4e00-b7c2-985828bdcac7` |
| Created at | `2026-12-06T07:40:12.979961+00:00` |

**Result:** PASS

### Test 3 — Reject a duplicate plate at the same address

**Purpose:** Verify that the same building plate number cannot be registered twice at the same physical address.

**Command**

```powershell
curl.exe -i -X POST "http://localhost:8080/api/v1/buildings" `
  -H "Content-Type: application/json" `
  -d '{
    "name": "Duplicate Test Building",
    "buildingPlateNumber": "TEST-001",
    "timezone": "Europe/Helsinki",
    "address": {
      "countryCode": "FI",
      "postalCode": "00100",
      "city": "Helsinki",
      "streetAddress": "Testikatu 10"
    }
  }'
```

**Expected:** `HTTP 409 Conflict`

**Observed:** `HTTP 409 Conflict`

Response:

```json
{
  "error": "A building with this plate number already exists at this physical address."
}
```

**Result:** PASS

### Test 4 — Allow a different plate at the same address

**Purpose:** Verify that a second building can use the same physical address when its plate number is different.

**Command**

```powershell
curl.exe -i -X POST "http://localhost:8080/api/v1/buildings" `
  -H "Content-Type: application/json" `
  -d '{
    "name": "BlueSky Second Building",
    "buildingPlateNumber": "TEST-002",
    "timezone": "Europe/Helsinki",
    "address": {
      "countryCode": "FI",
      "postalCode": "00100",
      "city": "Helsinki",
      "streetAddress": "Testikatu 10"
    }
  }'
```

**Expected:** `HTTP 201 Created`; the response address ID must equal the address ID returned by Test 2.

**Observed:** `HTTP 201 Created`

Observed identifiers and values:

| Field | Observed value |
|---|---|
| Building ID | `8f2f5172-8ada-418b-b1a0-6b4d0ae5b1e2` |
| Name | `BlueSky Second Building` |
| Plate number | `TEST-002` |
| Status | `active` |
| Address ID | `5fa8ef17-974a-4e00-b7c2-985828bdcac7` |

The address ID matches Test 2, confirming that the second building reused the existing physical-address record.

**Result:** PASS

## 5. EF Core integration test scenarios

The repeatable integration test is located at:

`tools/EfCoreIntegrationCheck/`

Run it inside the backend container:

```bash
cd /workspace/tools/EfCoreIntegrationCheck
dotnet run
```

Observed results on 2026-12-06:

| Test | Observed result |
|---|---|
| User INSERT and PostgreSQL-generated UUID/timestamp | PASS |
| User SELECT | PASS |
| Physical address INSERT/resolve | PASS |
| Case-insensitive address normalization | PASS |
| NULL/empty optional address values normalize equivalently | PASS |
| Eight concurrent address-resolution requests produce one address row | PASS |
| Building creation and server-assigned `active` status | PASS |
| Different plate numbers reuse the same address | PASS |
| Duplicate plate at the same address is rejected | PASS |
| Test data cleanup | PASS |

The integration test reported:

```text
BUILDING CREATION INTEGRATION TESTS: PASSED
Cleanup: test buildings, user and physical address removed
```

## 6. Database rules exercised

The tests exercise these PostgreSQL constraints:

- `uq_physical_addresses_normalized`: prevents duplicate physical-address rows using normalized country code, postal code, city, region, street address and address line 2. Comparison is case-insensitive, surrounding ASCII spaces are ignored, and NULL/empty optional values are equivalent.
- `uq_buildings_address_plate`: prevents duplicate building plate numbers for the same `physical_address_id`.

The building plate uniqueness rule remains case-sensitive because the current database constraint is a conventional unique constraint on the stored plate value. No case-insensitive plate-number rule was introduced.

## 7. Test data created by HTTP tests

Unlike the EF Core integration test, the HTTP cURL tests do not automatically clean up their records.

The two successful HTTP requests created these records:

| Record | ID |
|---|---|
| First building (TEST-001) | `57a7e59c-267f-4a51-bd9f-56bfd3cd1eef` |
| Second building (TEST-002) | `8f2f5172-8ada-418b-b1a0-6b4d0ae5b1e2` |
| Invalid-timezone test building (VALIDATION-003) | `fd4becc7-778e-4405-8867-2a59a329bd45` |
| Invalid-timezone test address | `58f8f988-44ee-4810-9c9f-79fcf78f5723` |
| Shared physical address | `5fa8ef17-974a-4e00-b7c2-985828bdcac7` |

The duplicate request returned HTTP 409 and did not create a third building.

These records remain in the development database until explicitly removed. Do not run cleanup statements against staging or production.

Optional verification query in Jam SQL Studio:

```sql
SELECT
    b.id AS building_id,
    b.name,
    b.building_plate_number,
    b.status,
    pa.id AS physical_address_id,
    pa.country_code,
    pa.city,
    pa.street_address
FROM public.buildings AS b
JOIN public.physical_addresses AS pa
    ON pa.id = b.physical_address_id
WHERE b.id IN (
    '57a7e59c-267f-4a51-bd9f-56bfd3cd1eef',
    '8f2f5172-8ada-418b-b1a0-6b4d0ae5b1e2'
)
ORDER BY b.building_plate_number;
```

Expected: two building rows with different plate numbers and the same `physical_address_id`.

## 8. Overall outcome

**Initial HTTP API scenarios:** 4/4 PASS  
**Validation scenarios:** 6 PASS, 1 historical FAIL (invalid timezone accepted before the fix)  
**EF Core integration scenarios:** PASS

The development building-creation flow has been verified through both the HTTP API and the application/database integration test. The two validation tests confirmed that missing and whitespace-only building names are rejected before database writes.

## 9. Remaining work (not covered by these tests)

- Authentication and Platform Administrator authorization.
- Staging and Production deployment configuration.
- Automated API test project and CI execution.
- Additional validation tests, including malformed JSON, maximum-length boundaries, unsupported country-code membership, and whitespace-only required address fields. The two-letter uppercase country-code format is verified by Test 10; whitespace-only city rejection is verified by Test 11. IANA timezone validation is implemented and verified by Tests 8 and 9. The automated suite's first execution remains pending.
- Controlled cleanup or reset strategy for local development test data.

## 10. Validation test log

### Test 5 — Reject a request with a missing building name

**Test date:** 2026-12-06  
**Objective:** Verify that request validation rejects a missing required `name` before the building creation service writes any data.

**PowerShell command**

```powershell
curl.exe -i -X POST "http://localhost:8080/api/v1/buildings" `
  -H "Content-Type: application/json" `
  -d '{
    "buildingPlateNumber": "VALIDATION-001",
    "timezone": "Europe/Helsinki",
    "address": {
      "countryCode": "FI",
      "postalCode": "00100",
      "city": "Helsinki",
      "streetAddress": "Validation Test Missing Name 001"
    }
  }'
```

**Expected:** `HTTP 400 Bad Request`; the validation response identifies `Name` as required.

**Observed:** `HTTP 400 Bad Request`

Observed response:

```json
{
  "type": "https://tools.ietf.org/html/rfc9110#section-15.5.1",
  "title": "One or more validation errors occurred.",
  "status": 400,
  "errors": {
    "Name": [
      "The Name field is required."
    ]
  }
}
```

**Database verification query (Jam SQL Studio)**

```sql
SELECT
    (SELECT COUNT(*)
     FROM public.buildings
     WHERE building_plate_number = 'VALIDATION-001')
        AS building_count,

    (SELECT COUNT(*)
     FROM public.physical_addresses
     WHERE street_address = 'Validation Test Missing Name 001')
        AS address_count;
```

**Observed database result:**

| building_count | address_count |
|---:|---:|
| 0 | 0 |

**Assessment:** The API returned the expected validation response, and the database check found no building or physical-address row for this invalid request.

**Result:** PASS

### Test 6 — Reject a whitespace-only building name

**Test date:** 2026-12-06  
**Objective:** Verify that request validation rejects a `name` containing only spaces before the building creation service writes any data.

**PowerShell command**

```powershell
curl.exe -i -X POST "http://localhost:8080/api/v1/buildings" `
  -H "Content-Type: application/json" `
  -d '{
    "name": "     ",
    "buildingPlateNumber": "VALIDATION-002",
    "timezone": "Europe/Helsinki",
    "address": {
      "countryCode": "FI",
      "postalCode": "00100",
      "city": "Helsinki",
      "streetAddress": "Validation Test Whitespace Name 002"
    }
  }'
```

**Expected:** `HTTP 400 Bad Request`; the validation response identifies `Name` as required.

**Observed:** `HTTP 400 Bad Request`

Observed response:

```json
{
  "type": "https://tools.ietf.org/html/rfc9110#section-15.5.1",
  "title": "One or more validation errors occurred.",
  "status": 400,
  "errors": {
    "Name": [
      "The Name field is required."
    ]
  }
}
```

**Database verification query (Jam SQL Studio)**

```sql
SELECT
    (SELECT COUNT(*)
     FROM public.buildings
     WHERE building_plate_number = 'VALIDATION-002')
        AS building_count,

    (SELECT COUNT(*)
     FROM public.physical_addresses
     WHERE street_address = 'Validation Test Whitespace Name 002')
        AS address_count;
```

**Observed database result:**

| building_count | address_count |
|---:|---:|
| 0 | 0 |

**Assessment:** The API rejected the whitespace-only name, and the database verification confirmed that neither a building nor a physical-address row was inserted.

**Result:** PASS


### Test 7 — Reject an invalid timezone identifier

**Test date:** 2026-12-06  
**Objective:** Verify that the API rejects a timezone identifier that is not present in the server's timezone database.

**PowerShell command**

```powershell
curl.exe -i -X POST "http://localhost:8080/api/v1/buildings" `
  -H "Content-Type: application/json" `
  -d '{
    "name": "Invalid Timezone Test",
    "buildingPlateNumber": "VALIDATION-003",
    "timezone": "Europe/InvalidCity",
    "address": {
      "countryCode": "FI",
      "postalCode": "00100",
      "city": "Helsinki",
      "streetAddress": "Validation Test Invalid Timezone 003"
    }
  }'
```

**Expected:** `HTTP 400 Bad Request`; the validation response identifies `Timezone` as invalid.

**Observed:** `HTTP 201 Created`

Observed response:

```json
{
  "id": "fd4becc7-778e-4405-8867-2a59a329bd45",
  "name": "Invalid Timezone Test",
  "buildingPlateNumber": "VALIDATION-003",
  "status": "active",
  "timezone": "Europe/InvalidCity",
  "createdAt": "2026-12-06T07:57:30.850323+00:00",
  "address": {
    "id": "58f8f988-44ee-4810-9c9f-79fcf78f5723",
    "countryCode": "FI",
    "postalCode": "00100",
    "city": "Helsinki",
    "region": null,
    "streetAddress": "Validation Test Invalid Timezone 003",
    "addressLine2": null
  }
}
```

**Assessment:** The request was accepted and persisted even though `Europe/InvalidCity` is not a valid timezone identifier. The current request validation checks presence and length but not timezone validity.

**Database impact:** The created building and physical-address records are retained in the development database:

| Record | ID |
|---|---|
| Building | `fd4becc7-778e-4405-8867-2a59a329bd45` |
| Physical address | `58f8f988-44ee-4810-9c9f-79fcf78f5723` |

**Result:** FAIL — timezone identifier validation is not implemented. This test must be rerun after the validation change.


## 11. IANA timezone validation implementation

**Implementation status:** Added; runtime verification pending.

- Added `IanaTimeZoneAttribute` to the building creation request's `Timezone` property.
- The attribute requires an IANA identifier that can be mapped through .NET's IANA-to-Windows timezone conversion and resolved by `TimeZoneInfo.FindSystemTimeZoneById`.
- Missing and whitespace-only timezone values remain the responsibility of the existing `[Required]` attribute.
- Test 7 remains recorded as FAIL based on the observed pre-fix HTTP 201 response. Do not mark it PASS until the updated API is rebuilt and the invalid identifier is rejected, and a valid identifier such as `Europe/Helsinki` is confirmed to remain accepted.


## 12. Post-fix IANA timezone validation

### Test 8 — Reject an invalid IANA timezone and prevent database writes

**Test date:** 2026-12-06  
**Objective:** Retest the invalid timezone after implementing `IanaTimeZoneAttribute`, and verify that request validation prevents both building and physical-address insertion.

**Build and startup:** The updated API build succeeded. The API was restarted in Development mode.

**PowerShell command**

```powershell
curl.exe -i -X POST "http://localhost:8080/api/v1/buildings" `
  -H "Content-Type: application/json" `
  -d '{
    "name": "Invalid Timezone Test After Fix",
    "buildingPlateNumber": "VALIDATION-004",
    "timezone": "Europe/InvalidCity",
    "address": {
      "countryCode": "FI",
      "postalCode": "00100",
      "city": "Helsinki",
      "streetAddress": "Validation Test Invalid Timezone 004"
    }
  }'
```

**Expected:** `HTTP 400 Bad Request`; the validation response identifies `Timezone` as invalid.

**Observed:** `HTTP 400 Bad Request`

Observed response:

```json
{
  "type": "https://tools.ietf.org/html/rfc9110#section-15.5.1",
  "title": "One or more validation errors occurred.",
  "status": 400,
  "errors": {
    "Timezone": [
      "The Timezone field must contain a valid IANA timezone identifier."
    ]
  }
}
```

**Database verification query (Jam SQL Studio)**

```sql
SELECT
    (
        SELECT COUNT(*)
        FROM public.buildings
        WHERE building_plate_number = 'VALIDATION-004'
    ) AS building_count,
    (
        SELECT COUNT(*)
        FROM public.physical_addresses
        WHERE street_address = 'Validation Test Invalid Timezone 004'
    ) AS address_count;
```

**Observed database result:**

| building_count | address_count |
|---:|---:|
| 0 | 0 |

**Assessment:** The API rejected the invalid IANA identifier, and neither the building nor its physical-address row was inserted.

**Result:** PASS

**Historical note:** Test 7 remains FAIL as an accurate record of the pre-fix behavior. Test 8 verifies that the defect is fixed for invalid timezone input.

### Test 9 — Accept a valid IANA timezone

**Test date:** 2026-12-06  
**Objective:** Confirm that a valid IANA timezone such as `Europe/Helsinki` is accepted after the validation change.

**PowerShell command**

```powershell
curl.exe -i -X POST "http://localhost:8080/api/v1/buildings" `
  -H "Content-Type: application/json" `
  -d '{
    "name": "Valid Timezone Test",
    "buildingPlateNumber": "VALIDATION-005",
    "timezone": "Europe/Helsinki",
    "address": {
      "countryCode": "FI",
      "postalCode": "00100",
      "city": "Helsinki",
      "streetAddress": "Validation Test Valid Timezone 005"
    }
  }'
```

**Expected:** `HTTP 201 Created`; the response returns `Europe/Helsinki` unchanged.

**Observed:** `HTTP 201 Created`

Observed response:

```json
{
  "id": "16ee5e38-7b83-469a-8c7e-9559ed5b16da",
  "name": "Valid Timezone Test",
  "buildingPlateNumber": "VALIDATION-005",
  "status": "active",
  "timezone": "Europe/Helsinki",
  "createdAt": "2026-12-06T08:06:57.142729+00:00",
  "address": {
    "id": "1632e8e8-2a8d-4c5d-9158-354d3801d404",
    "countryCode": "FI",
    "postalCode": "00100",
    "city": "Helsinki",
    "region": null,
    "streetAddress": "Validation Test Valid Timezone 005",
    "addressLine2": null
  }
}
```

**Assessment:** The API accepted the valid IANA identifier and returned it unchanged. The building was created with server-assigned `active` status.

**Result:** PASS


## 13. Country-code format validation

### Test 10 — Reject a country code that is not two uppercase letters

**Test date:** 2026-12-06  
**Objective:** Verify that the API rejects a country code that violates the request DTO's `^[A-Z]{2}$` format rule, and that no database rows are created.

**PowerShell command**

```powershell
curl.exe -i -X POST "http://localhost:8080/api/v1/buildings" `
  -H "Content-Type: application/json" `
  -d '{
    "name": "Invalid Country Code Test",
    "buildingPlateNumber": "VALIDATION-006",
    "timezone": "Europe/Helsinki",
    "address": {
      "countryCode": "FIN",
      "postalCode": "00100",
      "city": "Helsinki",
      "streetAddress": "Validation Test Country Code 006"
    }
  }'
```

**Expected:** `HTTP 400 Bad Request`; the validation response identifies `CountryCode` as invalid.

**Observed:** `HTTP 400 Bad Request`

Observed response:

```json
{
  "type": "https://tools.ietf.org/html/rfc9110#section-15.5.1",
  "title": "One or more validation errors occurred.",
  "status": 400,
  "errors": {
    "CountryCode": [
      "The field CountryCode must match the regular expression '^[A-Z]{2}$'."
    ]
  }
}
```

**Database verification query (Jam SQL Studio)**

```sql
SELECT
    (
        SELECT COUNT(*)
        FROM public.buildings
        WHERE building_plate_number = 'VALIDATION-006'
    ) AS building_count,
    (
        SELECT COUNT(*)
        FROM public.physical_addresses
        WHERE street_address = 'Validation Test Country Code 006'
    ) AS address_count;
```

**Observed database result:**

| building_count | address_count |
|---:|---:|
| 0 | 0 |

**Assessment:** The API rejected the three-letter value `FIN`, and the database check confirmed that neither a building nor a physical-address row was inserted.

**Result:** PASS

**Scope note:** This test verifies the two-uppercase-letter format only. It does not establish that every accepted two-letter code is an officially assigned ISO 3166-1 alpha-2 country code; membership validation remains untested.


## 14. Required address-field validation

### Test 11 — Reject a whitespace-only city and prevent database writes

**Test date:** 2026-12-06  
**Objective:** Verify that the required `City` field rejects a whitespace-only value and that request validation prevents both building and physical-address insertion.

**PowerShell command**

```powershell
curl.exe -i -X POST "http://localhost:8080/api/v1/buildings" `
  -H "Content-Type: application/json" `
  -d '{
    "name": "Invalid City Test",
    "buildingPlateNumber": "VALIDATION-007",
    "timezone": "Europe/Helsinki",
    "address": {
      "countryCode": "FI",
      "postalCode": "00100",
      "city": "   ",
      "streetAddress": "Validation Test Empty City 007"
    }
  }'
```

**Expected:** `HTTP 400 Bad Request`; the validation response identifies `City` as required.

**Observed:** `HTTP 400 Bad Request`

Observed response:

```json
{
  "type": "https://tools.ietf.org/html/rfc9110#section-15.5.1",
  "title": "One or more validation errors occurred.",
  "status": 400,
  "errors": {
    "City": [
      "The City field is required."
    ]
  }
}
```

**Database verification query (Jam SQL Studio)**

```sql
SELECT
    (
        SELECT COUNT(*)
        FROM public.buildings
        WHERE building_plate_number = 'VALIDATION-007'
    ) AS building_count,
    (
        SELECT COUNT(*)
        FROM public.physical_addresses
        WHERE street_address = 'Validation Test Empty City 007'
    ) AS address_count;
```

**Observed database result:**

| building_count | address_count |
|---:|---:|
| 0 | 0 |

**Assessment:** The API rejected the whitespace-only city, and the database check confirmed that neither a building nor a physical-address row was inserted.

**Result:** PASS


## 15. Repeatable PowerShell API validation suite

Two repeatable test files were added:

- `tools/ApiValidationTests/Run-BuildingValidationTests.ps1`
- `tools/ApiValidationTests/Verify-BuildingValidationTests.sql`

The PowerShell script submits seven HTTP scenarios to the Development-only building creation endpoint:

1. Valid request using `Europe/Helsinki` — expects HTTP 201 and the same timezone in the response.
2. Invalid IANA timezone — expects HTTP 400 and a `Timezone` validation key.
3. Missing building name — expects HTTP 400 and a `Name` validation key.
4. Whitespace-only building name — expects HTTP 400 and a `Name` validation key.
5. Three-letter country code — expects HTTP 400 and a `CountryCode` validation key.
6. Whitespace-only city — expects HTTP 400 and a `City` validation key.
7. Whitespace-only street address — expects HTTP 400 and a `StreetAddress` validation key.

Each run generates a unique run ID and unique plate/address values. The script saves request bodies, HTTP status codes, response bodies, individual PASS/FAIL results, and a summary to a timestamped text report under `tools/ApiValidationTests/results/`.

Run from Windows PowerShell on the host while the API is running in Development mode:

```powershell
cd ~/BlueSky
.	oolsApiValidationTestsRun-BuildingValidationTests.ps1
```

The generated report prints the Run ID. The PowerShell script also creates a run-specific SQL file under `tools/ApiValidationTests/results/`, named `Verify-BuildingValidationTests-<RunId>.sql`, with the Run ID already substituted. Open that generated SQL file in Jam SQL Studio and execute it; do not execute the template file directly and do not manually replace the Run ID.

The SQL query is read-only. It expects one building and one physical-address row for the positive control, and zero rows for each of the six invalid requests. HTTP test success alone is not sufficient; the database verification must also pass.

**Automation status:** Files added; execution and PowerShell-version compatibility are NOT TESTED yet. Do not treat the suite as verified until the user runs it and reviews both outputs.


## 16. PowerShell response-reading fix

The first user execution of `Run-BuildingValidationTests.ps1` failed while reading an HTTP error response: PowerShell had already disposed the underlying response content. This was a test-runner defect, not evidence of an API failure. The runner now uses `.NET HttpClient`, reads the response body before disposing the response, and handles HTTP 400 responses without treating them as transport exceptions.

**Status:** Fix committed; rerun NOT TESTED. The previous run produced no valid test-suite result.

## 17. Automated validation suite — HTTP execution 2026-12-06

**Run ID:** `202612061640003887`  
**Report:** `BuildingValidation-202612061640003887.txt`  
**Endpoint:** `POST http://localhost:8080/api/v1/buildings`

| Scenario | Expected | Actual | HTTP result |
|---|---:|---:|---|
| Valid request with `Europe/Helsinki` | 201 | 201 | PASS |
| Invalid IANA timezone | 400 | 400 | PASS |
| Missing building name | 400 | 400 | PASS |
| Whitespace-only building name | 400 | 400 | PASS |
| Three-letter country code | 400 | 400 | PASS |
| Whitespace-only city | 400 | 400 | PASS |
| Whitespace-only street address | 400 | 400 | PASS |

**HTTP summary:** 7 passed, 0 failed.

Positive-control response:
- Building ID: `ce550e4e-0029-49b4-89c0-1432296d3e86`
- Physical address ID: `5cb45e5f-3d18-4215-b3d2-4d9c443c10cc`
- Plate: `AUTOVAL-202612061640003887-01`
- Timezone: `Europe/Helsinki`
- Status: `active`

The six invalid requests returned HTTP 400 with the expected validation error keys. No database conclusion is recorded yet: the separate SQL verification for this run is **UNRESOLVED / NOT YET EXECUTED**.

Next action: replace `<RUN_ID>` in `tools/ApiValidationTests/Verify-BuildingValidationTests.sql` with `202612061640003887`, execute it in Jam SQL Studio, and record the seven database results. The expected result is one building and one address for the positive control, and zero rows for each invalid request.


## 18. Automated validation suite — database verification

**Run ID:** `202612061640003887`  
**Verification date:** 2026-12-06  
**Tool:** Jam SQL Studio  
**Query:** `tools/ApiValidationTests/Verify-BuildingValidationTests.sql`

Observed database results:

| Scenario | Expected buildings | Actual buildings | Expected addresses | Actual addresses | Result |
|---|---:|---:|---:|---:|---|
| Valid request / positive control | 1 | 0 | 1 | 0 | FAIL |
| Invalid IANA timezone | 0 | 0 | 0 | 0 | PASS |
| Missing building name | 0 | 0 | 0 | 0 | PASS |
| Whitespace-only building name | 0 | 0 | 0 | 0 | PASS |
| Invalid country-code format | 0 | 0 | 0 | 0 | PASS |
| Whitespace-only city | 0 | 0 | 0 | 0 | PASS |
| Whitespace-only street address | 0 | 0 | 0 | 0 | PASS |

**Database summary:** 6 PASS, 1 FAIL.

The positive-control HTTP request returned HTTP 201 and reported:
- Building ID: `ce550e4e-0029-49b4-89c0-1432296d3e86`
- Physical address ID: `5cb45e5f-3d18-4215-b3d2-4d9c443c10cc`
- Plate: `AUTOVAL-202612061640003887-01`

However, the SQL verification query found zero matching building and address rows. The cause is **UNRESOLVED**. Possible causes to investigate include Jam SQL Studio being connected to a different database/server than the API, or the positive-control data not being present in the database queried.

**Do not mark the automated suite fully PASS.** HTTP results are 7/7 PASS, but database verification is 6/7 PASS and 1 FAIL. The overall run remains **FAIL / INVESTIGATION REQUIRED** until the positive-control discrepancy is explained.

**Next diagnostic action:** In Jam SQL Studio, inspect `current_database()`, `current_user`, server address/port, and query for plate `AUTOVAL-202612061640003887-01`. Do not rerun the suite or delete test records until the discrepancy is resolved.


## 19. Positive-control discrepancy — direct database check

**Run ID:** `202612061640003887`  
**Date:** 2026-12-06

Follow-up diagnostics confirmed that Jam SQL Studio is connected to database `bluesky` as `bluesky_app`. The positive-control building and its address were found by ID and by their exact unique test values.

Direct count query:

```sql
SELECT
    (
        SELECT COUNT(*)
        FROM public.buildings
        WHERE building_plate_number =
            'AUTOVAL-202612061640003887-01'
    ) AS actual_building_count,
    (
        SELECT COUNT(*)
        FROM public.physical_addresses
        WHERE street_address =
            'Validation Suite 202612061640003887 01'
    ) AS actual_address_count;
```

Observed result: `actual_building_count = 1`, `actual_address_count = 1`.

The database records therefore exist and match the expected positive-control values. This confirms that the earlier zero counts from the full verification query were not caused by missing API writes. The exact cause of the discrepancy is still **UNRESOLVED**; a mismatch in the Run ID replacement or query execution is a possibility, not yet proven.

**Current assessment:** Positive-control data existence is verified PASS by the direct query. The full seven-case database verification remains **UNRESOLVED** until the original verification query is rerun with the exact Run ID `202612061640003887` substituted at every placeholder.


## 20. Automated validation suite — final database verification

**Run ID:** `202612061640003887`  
**Verification date:** 2026-12-06  
**Tool:** Jam SQL Studio  
**Query:** `tools/ApiValidationTests/Verify-BuildingValidationTests.sql`

After correcting the Run ID substitution by removing the angle brackets around the value, the complete read-only SQL verification query was executed again.

| Scenario | Expected buildings | Actual buildings | Expected addresses | Actual addresses | Result |
|---|---:|---:|---:|---:|---|
| Valid request / positive control | 1 | 1 | 1 | 1 | PASS |
| Invalid IANA timezone | 0 | 0 | 0 | 0 | PASS |
| Missing building name | 0 | 0 | 0 | 0 | PASS |
| Whitespace-only building name | 0 | 0 | 0 | 0 | PASS |
| Invalid country-code format | 0 | 0 | 0 | 0 | PASS |
| Whitespace-only city | 0 | 0 | 0 | 0 | PASS |
| Whitespace-only street address | 0 | 0 | 0 | 0 | PASS |

**Database summary:** 7 passed, 0 failed.

**Root cause of the earlier apparent failure:** The Run ID had been substituted as `<202612061640003887>`, leaving angle brackets in the SQL string values. The actual stored values do not contain angle brackets. The correct substitution is `202612061640003887` without angle brackets.

**Final automated suite outcome for this run:**
- HTTP API tests: 7/7 PASS.
- PostgreSQL database verification: 7/7 PASS.
- Overall: **PASS**.

The earlier FAIL and UNRESOLVED entries in Sections 18 and 19 are retained as chronological diagnostic history; this Section 20 records their resolution and the final verified outcome. No HTTP test rerun was needed.


## 21. Run-specific database verification SQL generation

The PowerShell runner was updated to remove manual Run ID substitution.

After executing the seven HTTP tests, the script now:
- Generates a unique Run ID.
- Replaces every `<RUN_ID>` token in the SQL template automatically.
- Writes a run-specific SQL file to the configured output directory:
  `Verify-BuildingValidationTests-<RunId>.sql`.
- Prints the Run ID, HTTP summary, generated SQL path, and text-report path in the console.
- Includes the generated SQL path and execution instructions in the text report.

**New workflow:** Run the PowerShell script, open the generated run-specific SQL file in Jam SQL Studio, and execute it. No manual placeholder editing is required.

**Implementation status:** Committed; runtime verification of this runner change is **NOT TESTED**. The next suite execution must confirm that the generated SQL file exists, contains the current Run ID without angle brackets, and returns the expected seven database results.


## 22. Permanent API test IDs and description standard

The PowerShell test catalogue now assigns a permanent ID and a three-line description to every automated API test. The runner includes both in the execution report, and the database verification query displays the matching ID.

| Test ID | Scenario |
|---|---|
| BLD-CRE-001 | Valid building creation / positive control |
| BLD-VAL-001 | Invalid IANA timezone |
| BLD-VAL-002 | Missing building name |
| BLD-VAL-003 | Whitespace-only building name |
| BLD-VAL-004 | Country-code format violation |
| BLD-VAL-005 | Whitespace-only city |
| BLD-VAL-006 | Whitespace-only street address |

**Mandatory rule for future tests:**

1. Every API test must be implemented in `tools/ApiValidationTests/Run-BuildingValidationTests.ps1`.
2. Every test must have a unique, permanent ID and a brief description of 3–4 lines covering the scenario, expected behavior, and purpose.
3. IDs must never be reused or renumbered. Existing IDs remain stable when tests are extended or reorganized.
4. Add corresponding database assertions to `Verify-BuildingValidationTests.sql` whenever the test must verify persistence or absence of writes.
5. Record every execution in this document with actual results. Do not mark tests PASS until the user has executed them and supplied the output.

**Implementation status:** IDs and descriptions added to the seven existing automated API cases and matching database verification rows. Runtime execution of this change is **NOT TESTED**; the next run must confirm that the report prints each ID and description and that the generated SQL displays the matching IDs.


## 23. Automated validation suite — permanent ID execution

**Test date:** 2026-12-06  
**Run ID:** `202612061721444813`  
**PowerShell report:** `tools/ApiValidationTests/results/BuildingValidation-202612061721444813.txt`  
**Generated SQL:** `tools/ApiValidationTests/results/Verify-BuildingValidationTests-202612061721444813.sql`  
**API:** `POST http://localhost:8080/api/v1/buildings`

### HTTP execution

The user executed the updated PowerShell runner after pulling the permanent test-ID changes.

**Observed console summary:** 7 passed, 0 failed.

### PostgreSQL verification

The generated run-specific SQL file was executed in Jam SQL Studio. All seven result rows included their permanent test IDs.

| Test ID | Scenario | Expected buildings | Actual buildings | Expected addresses | Actual addresses | Result |
|---|---|---:|---:|---:|---:|---|
| BLD-CRE-001 | Valid request / positive control | 1 | 1 | 1 | 1 | PASS |
| BLD-VAL-001 | Invalid IANA timezone | 0 | 0 | 0 | 0 | PASS |
| BLD-VAL-002 | Missing building name | 0 | 0 | 0 | 0 | PASS |
| BLD-VAL-003 | Whitespace-only building name | 0 | 0 | 0 | 0 | PASS |
| BLD-VAL-004 | Invalid country-code format | 0 | 0 | 0 | 0 | PASS |
| BLD-VAL-005 | Whitespace-only city | 0 | 0 | 0 | 0 | PASS |
| BLD-VAL-006 | Whitespace-only street address | 0 | 0 | 0 | 0 | PASS |

**HTTP summary:** 7 PASS, 0 FAIL.  
**Database summary:** 7 PASS, 0 FAIL.  
**Overall result:** **PASS** for all seven current automated scenarios.

**Evidence limitation:** The supplied console output confirms the HTTP summary and generated report path. The SQL output confirms the permanent IDs and database results. The contents of the text report were not included in the supplied evidence, so the report's per-test description rendering is not independently verified here.

**Next step:** Extend the test catalogue with maximum-length boundary cases. Keep the existing IDs unchanged; assign new permanent IDs and add matching database assertions where applicable. Do not change `CreateBuildingRequest.cs` as part of this test-only step.


## 24. Maximum-length boundary test catalogue

**Implementation date:** 2026-12-06  
**Status:** Added to the PowerShell runner and SQL verification template; execution is **NOT TESTED**.

Ten new cases test five string properties at their declared maximum and at maximum + 1:

| Test ID | Property | Input length | Expected HTTP | Expected database result |
|---|---|---:|---:|---|
| BLD-VAL-007 | Name | 150 | 201 | 1 building, 1 address; persisted name length 150 |
| BLD-VAL-008 | Name | 151 | 400 | 0 buildings, 0 addresses |
| BLD-VAL-009 | BuildingPlateNumber | 50 | 201 | 1 building, 1 address; persisted plate length 50 |
| BLD-VAL-010 | BuildingPlateNumber | 51 | 400 | 0 buildings, 0 addresses |
| BLD-VAL-011 | PostalCode | 20 | 201 | 1 building, 1 address; persisted postal-code length 20 |
| BLD-VAL-012 | PostalCode | 21 | 400 | 0 buildings, 0 addresses |
| BLD-VAL-013 | City | 120 | 201 | 1 building, 1 address; persisted city length 120 |
| BLD-VAL-014 | City | 121 | 400 | 0 buildings, 0 addresses |
| BLD-VAL-015 | StreetAddress | 255 | 201 | 1 building, 1 address; persisted street-address length 255 |
| BLD-VAL-016 | StreetAddress | 256 | 400 | 0 buildings, 0 addresses |

Each case has a permanent ID and a three-line description. The script creates unique values for each run. The SQL template checks row counts and, for the five accepted boundary values, verifies the persisted character length.

**Timezone exclusion:** The 100-character timezone limit is not included in this batch. A fabricated 100-character timezone would fail IANA identifier validation independently, so it would not isolate the length boundary. Timezone identifier validity remains covered by BLD-VAL-001 and the valid-timezone positive control.

**Files changed:**
- `tools/ApiValidationTests/Run-BuildingValidationTests.ps1`
- `tools/ApiValidationTests/Verify-BuildingValidationTests.sql`

**Next execution:** Pull the changes, run the PowerShell suite, then execute the generated run-specific SQL in Jam SQL Studio. A complete pass requires 17 HTTP tests and 17 database rows to pass. Do not mark this catalogue PASS until both outputs are reviewed. `CreateBuildingRequest.cs` was not changed.


## 25. Automated validation suite — maximum-length boundary execution

**Test date:** 2026-12-06  
**Run ID:** `202612061800511570`  
**PowerShell report:** `tools/ApiValidationTests/results/BuildingValidation-202612061800511570.txt`  
**Generated SQL:** `tools/ApiValidationTests/results/Verify-BuildingValidationTests-202612061800511570.sql`  
**API:** `POST http://localhost:8080/api/v1/buildings`

### HTTP execution

The user supplied the complete generated PowerShell report. All 17 tests returned their expected HTTP status and validation behavior.

| Test ID | Scenario | Expected HTTP | Actual HTTP | Result |
|---|---|---:|---:|---|
| BLD-CRE-001 | Valid request / positive control | 201 | 201 | PASS |
| BLD-VAL-001 | Invalid IANA timezone | 400 | 400 | PASS |
| BLD-VAL-002 | Missing building name | 400 | 400 | PASS |
| BLD-VAL-003 | Whitespace-only building name | 400 | 400 | PASS |
| BLD-VAL-004 | Invalid country-code format | 400 | 400 | PASS |
| BLD-VAL-005 | Whitespace-only city | 400 | 400 | PASS |
| BLD-VAL-006 | Whitespace-only street address | 400 | 400 | PASS |
| BLD-VAL-007 | Building name at maximum length (150) | 201 | 201 | PASS |
| BLD-VAL-008 | Building name exceeds maximum (151) | 400 | 400 | PASS |
| BLD-VAL-009 | Building plate number at maximum length (50) | 201 | 201 | PASS |
| BLD-VAL-010 | Building plate number exceeds maximum (51) | 400 | 400 | PASS |
| BLD-VAL-011 | Postal code at maximum length (20) | 201 | 201 | PASS |
| BLD-VAL-012 | Postal code exceeds maximum (21) | 400 | 400 | PASS |
| BLD-VAL-013 | City at maximum length (120) | 201 | 201 | PASS |
| BLD-VAL-014 | City exceeds maximum (121) | 400 | 400 | PASS |
| BLD-VAL-015 | Street address at maximum length (255) | 201 | 201 | PASS |
| BLD-VAL-016 | Street address exceeds maximum (256) | 400 | 400 | PASS |

**HTTP summary:** 17 PASS, 0 FAIL.

### PostgreSQL verification

The generated run-specific SQL was executed in Jam SQL Studio. All 17 rows returned `database_result = PASS`.

| Test ID | Expected buildings | Actual buildings | Expected addresses | Actual addresses | Expected length | Actual length | Result |
|---|---:|---:|---:|---:|---:|---:|---|
| BLD-CRE-001 | 1 | 1 | 1 | 1 | — | — | PASS |
| BLD-VAL-001 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-002 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-003 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-004 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-005 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-006 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-007 | 1 | 1 | 1 | 1 | 150 | 150 | PASS |
| BLD-VAL-008 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-009 | 1 | 1 | 1 | 1 | 50 | 50 | PASS |
| BLD-VAL-010 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-011 | 1 | 1 | 1 | 1 | 20 | 20 | PASS |
| BLD-VAL-012 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-013 | 1 | 1 | 1 | 1 | 120 | 120 | PASS |
| BLD-VAL-014 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-015 | 1 | 1 | 1 | 1 | 255 | 255 | PASS |
| BLD-VAL-016 | 0 | 0 | 0 | 0 | — | — | PASS |

**Database summary:** 17 PASS, 0 FAIL.

### Overall result

- HTTP API validation: **17/17 PASS**.
- PostgreSQL persistence / no-write verification: **17/17 PASS**.
- Maximum-length acceptance: all five exact-boundary values were persisted at their expected lengths.
- Over-limit rejection: all five maximum + 1 requests returned HTTP 400 and produced no building or address rows.
- Positive control: one building and one physical-address row were created.

**Overall suite result: PASS — 17 HTTP tests and 17 database checks.**

The historical failed timezone test in Section 10 records the pre-fix behavior and remains valid historical evidence. The post-fix timezone checks in this run passed; the historical entry is not a current suite failure.

**Scope note:** This run verifies the DTO's declared string-length boundaries and the tested validation rules. It does not verify ISO 3166-1 country-code membership, authorization, malformed JSON behavior, or production deployment security. No changes were made to `CreateBuildingRequest.cs` for this test execution.


## 26. Optional address-field boundary test catalogue

**Implementation date:** 2026-12-06  
**Status:** Added to the PowerShell runner and SQL verification template; execution is **NOT TESTED**.

Four new cases extend boundary coverage to the two optional address properties that were not covered by the first boundary batch:

| Test ID | Property | Input length | Expected HTTP | Expected database result |
|---|---|---:|---:|---|
| BLD-VAL-017 | Region | 120 | 201 | 1 building, 1 address; persisted region length 120 |
| BLD-VAL-018 | Region | 121 | 400 | 0 buildings, 0 addresses |
| BLD-VAL-019 | AddressLine2 | 255 | 201 | 1 building, 1 address; persisted address_line2 length 255 |
| BLD-VAL-020 | AddressLine2 | 256 | 400 | 0 buildings, 0 addresses |

The PowerShell request builder now supports both properties. The SQL verification template checks the corresponding persisted character lengths for accepted values and verifies no rows for rejected values. Existing test IDs BLD-CRE-001 and BLD-VAL-001 through BLD-VAL-016 remain unchanged.

**Expected suite size:** 21 HTTP tests and 21 database verification rows: eight positive requests (one positive control and seven exact-maximum cases) and thirteen rejected requests.

**Files changed:**
- `tools/ApiValidationTests/Run-BuildingValidationTests.ps1`
- `tools/ApiValidationTests/Verify-BuildingValidationTests.sql`

**Next execution:** Pull the changes, run the PowerShell suite, then execute the generated run-specific SQL in Jam SQL Studio. A complete pass requires all 21 HTTP tests and all 21 database rows to pass. No PASS status is claimed for these four new tests until the user supplies execution evidence. `CreateBuildingRequest.cs` was not changed.


## 27. Automated validation suite — optional address-field database verification

**Verification date:** 2026-12-06  
**Run ID:** `202612061831269454`  
**Tool:** Jam SQL Studio  
**Generated SQL:** `tools/ApiValidationTests/results/Verify-BuildingValidationTests-202612061831269454.sql`

The user supplied the complete 21-row SQL verification result. Every row returned `database_result = PASS`.

| Test ID | Scenario | Expected buildings | Actual buildings | Expected addresses | Actual addresses | Expected length | Actual length | Database result |
|---|---|---:|---:|---:|---:|---:|---:|---|
| BLD-CRE-001 | Valid request / positive control | 1 | 1 | 1 | 1 | — | — | PASS |
| BLD-VAL-001 | Invalid IANA timezone | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-002 | Missing building name | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-003 | Whitespace-only building name | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-004 | Invalid country-code format | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-005 | Whitespace-only city | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-006 | Whitespace-only street address | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-007 | Building name at maximum length (150) | 1 | 1 | 1 | 1 | 150 | 150 | PASS |
| BLD-VAL-008 | Building name exceeds maximum length (151) | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-009 | Building plate number at maximum length (50) | 1 | 1 | 1 | 1 | 50 | 50 | PASS |
| BLD-VAL-010 | Building plate number exceeds maximum length (51) | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-011 | Postal code at maximum length (20) | 1 | 1 | 1 | 1 | 20 | 20 | PASS |
| BLD-VAL-012 | Postal code exceeds maximum length (21) | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-013 | City at maximum length (120) | 1 | 1 | 1 | 1 | 120 | 120 | PASS |
| BLD-VAL-014 | City exceeds maximum length (121) | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-015 | Street address at maximum length (255) | 1 | 1 | 1 | 1 | 255 | 255 | PASS |
| BLD-VAL-016 | Street address exceeds maximum length (256) | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-017 | Region at maximum length (120) | 1 | 1 | 1 | 1 | 120 | 120 | PASS |
| BLD-VAL-018 | Region exceeds maximum length (121) | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-019 | Address line 2 at maximum length (255) | 1 | 1 | 1 | 1 | 255 | 255 | PASS |
| BLD-VAL-020 | Address line 2 exceeds maximum length (256) | 0 | 0 | 0 | 0 | — | — | PASS |

**Database verification summary:** 21 PASS, 0 FAIL.

**Boundary verification:** All seven exact-maximum values were persisted at their expected character lengths: Name 150, BuildingPlateNumber 50, PostalCode 20, City 120, StreetAddress 255, Region 120, and AddressLine2 255. All thirteen invalid cases had zero matching building and address rows.

**Assessment:** PostgreSQL persistence and no-write assertions passed for all 21 cases. The SQL result does not independently report HTTP status codes; therefore this section records the database verification as PASS and does not infer a separate HTTP summary from the SQL output alone.

**Overall database result for Run ID `202612061831269454`: PASS — 21/21 checks.**


## 28. ISO 3166-1 country-code semantic validation — test-first case

**Implementation date:** 2026-12-07  
**Status:** Test added; execution **NOT TESTED**. Application validation is not yet changed.

The current DTO constraint `^[A-Z]{2}$` verifies only the two-uppercase-letter syntax. It does not distinguish officially assigned ISO 3166-1 alpha-2 codes from user-assigned code ranges.

One test was added to isolate that semantic gap:

| Test ID | Input | Expected HTTP | Expected database result |
|---|---|---:|---|
| BLD-VAL-021 | `QQ` — two uppercase letters in an ISO user-assigned range, not an officially assigned country code | 400 | 0 buildings, 0 physical addresses |

The test expects a `CountryCode` validation error. Its plate and street values use the run-specific suffix `22`, so the SQL verifier can confirm that the rejected request created no records.

**Files changed:**
- `tools/ApiValidationTests/Run-BuildingValidationTests.ps1`
- `tools/ApiValidationTests/Verify-BuildingValidationTests.sql`

**Current expected suite size:** 22 HTTP cases and 22 database verification rows: eight positive requests and fourteen rejected requests.

**Important:** The API currently has only the two-letter format annotation. Until semantic validation is implemented, BLD-VAL-021 is expected to expose the gap and may return HTTP 201. Do not treat that expected red test as a regression in the existing 21 cases. Existing test IDs are unchanged.

**Next step:** Execute the suite once to establish the current behavior. Then implement assigned-code validation in a separate code change and rerun the same permanent test ID. Do not change the test's expected behavior to accommodate the current implementation.


### BLD-VAL-021 — baseline execution

**Execution date:** 2026-12-07  
**Evidence supplied:** Jam SQL Studio result for the generated run-specific verification query.

| Test ID | Expected buildings | Actual buildings | Expected addresses | Actual addresses | Database result |
|---|---:|---:|---:|---:|---|
| BLD-VAL-021 | 0 | 1 | 0 | 1 | FAIL |

**Assessment:** The request using country code `QQ` created one building row and one physical-address row. The database evidence confirms that the current application accepted and persisted this syntactically valid but unassigned code. The semantic-validation gap is reproduced.

**Result:** **FAIL — expected baseline failure.** This is the intended red result for the test-first step, not a regression in the other 21 test cases. The supplied SQL output establishes the persistence outcome; it does not independently establish the HTTP status code or validation response.

**Next step:** Implement ISO 3166-1 alpha-2 assigned-code validation without changing BLD-VAL-021's expected behavior. Then rerun the full suite and verify that this case returns HTTP 400 and creates zero building and address rows.

### ISO 3166-1 semantic validation implementation — build pending

**Implementation date:** 2026-12-07  
**Status:** Code committed; build and runtime verification NOT TESTED.

**Changes:**
- Added NuGet dependency `HawkN.Iso.Countries` version `8.0.2` to `backend/BlueSky.Api/BlueSky.Api.csproj`.
- Registered the package's `ICountryCodeService` with dependency injection.
- Injected the service into the development building-creation endpoint's validation flow.
- Retained the existing uppercase two-letter regular expression for syntax validation.
- Added semantic validation through `ValidateByCode` for syntactically valid uppercase Alpha-2 values.
- Invalid/unassigned values add a `CountryCode` validation error before `BuildingCreationService.CreateAsync` is called.
- No database schema, SQL verifier, PowerShell test ID, or expected test result was changed.

**Expected behavior:** `QQ` is rejected with HTTP 400 and creates zero building and physical-address rows. Assigned values such as `US` continue through validation.

**Next step:** Build the API with the package restored. Do not mark BLD-VAL-021 as passed until the build succeeds and the complete 22-case API and SQL verification suite has been rerun.



### ISO 3166-1 semantic validation — build verification

**Verification date:** 2026-12-07  
**Status:** **PASS — build only.** Runtime behavior remains NOT TESTED.

The user ran `dotnet build` inside the backend container from `/workspace/backend/BlueSky.Api` after pulling the ISO country-code validation changes.

**Observed build output:**

```text
Restore complete (109.7s)
  BlueSky.Api net10.0 succeeded (6.7s) → bin/Debug/net10.0/BlueSky.Api.dll

Build succeeded in 117.4s
```

**Assessment:** NuGet restore completed and the .NET 10 API project compiled successfully with `HawkN.Iso.Countries` 8.0.2 and the new dependency-injected validation flow. This confirms compilation and package integration; it does not verify the runtime validation response or database behavior.

**Next step:** Restart the Development API using the newly built assembly, execute the complete 22-case PowerShell suite, then run its generated SQL verifier in Jam SQL Studio. BLD-VAL-021 must return HTTP 400 with a `CountryCode` validation error and zero matching building/address rows. Do not mark the semantic-validation test PASS until both HTTP and database evidence are reviewed.


### BLD-VAL-021 — post-implementation database verification

**Verification date:** 2026-12-07  
**Evidence supplied:** Jam SQL Studio result for BLD-VAL-021.

| Test ID | Scenario | Expected buildings | Actual buildings | Expected addresses | Actual addresses | Database result |
|---|---|---:|---:|---:|---:|---|
| BLD-VAL-021 | Country code has valid format but is not assigned (`QQ`) | 0 | 0 | 0 | 0 | PASS |

**Assessment:** The database contains no building or physical-address row matching the BLD-VAL-021 test fixture. This verifies the no-persistence requirement for the unassigned country code.

**Evidence limitation:** The supplied SQL result does not include the HTTP status or response body. Therefore, the expected HTTP 400 response and `CountryCode` validation error remain **UNVERIFIED**. Results for the other 21 suite cases were not included in this evidence.

**Current status:** BLD-VAL-021 database assertion **PASS**; BLD-VAL-021 HTTP assertion **UNVERIFIED**; complete 22-case suite **UNVERIFIED**.

**Next step:** Provide the PowerShell runner's per-test output or report for BLD-VAL-021 and the overall suite summary. Do not mark the complete suite PASS until all HTTP cases and database assertions have been reviewed.


### BLD-VAL-021 — post-implementation HTTP and database verification

**Execution date:** 2026-12-07  
**Run ID:** `202612070743345139`  
**Test ID:** `BLD-VAL-021`  
**Scenario:** Country code has valid format but is not assigned (`QQ`).

#### HTTP result

The user supplied the PowerShell runner's per-test output.

- Expected HTTP status: `400`
- Actual HTTP status: `400`
- Expected validation key: `CountryCode`
- Actual validation key: `CountryCode`
- Result: **PASS**

Observed response body:

```json
{
  "type": "https://tools.ietf.org/html/rfc9110#section-15.5.1",
  "title": "One or more validation errors occurred.",
  "status": 400,
  "errors": {
    "CountryCode": [
      "The CountryCode field must contain an assigned ISO 3166-1 alpha-2 country code."
    ]
  }
}
```

The request supplied `QQ`, which passes the existing two-uppercase-letter format check but is not an officially assigned ISO 3166-1 alpha-2 code.

#### Database result

The user supplied the Jam SQL Studio verification row:

| Test ID | Expected buildings | Actual buildings | Expected addresses | Actual addresses | Database result |
|---|---:|---:|---:|---:|---|
| BLD-VAL-021 | 0 | 0 | 0 | 0 | PASS |

#### Assessment

- HTTP 400 response: **PASS**
- `CountryCode` validation error: **PASS**
- No building or physical-address persistence: **PASS**
- BLD-VAL-021 overall: **PASS**

This confirms that semantic country-code validation rejects an unassigned two-letter code before the building creation service persists data. The test ID and expected behavior were not changed.

**Suite status:** This evidence closes BLD-VAL-021 only. The complete 22-case suite remains **UNVERIFIED** until the results for the other 21 cases are reviewed.


### Full 22-case API validation — HTTP execution report

**Execution date:** 2026-12-07  
**Evidence supplied:** User-reported PowerShell suite summary.

**HTTP suite result:** 22/22 PASS, 0 FAIL.

The user reports that all 22 permanent API test cases in `Run-BuildingValidationTests.ps1` passed, including BLD-VAL-021 for unassigned country code `QQ`. The detailed per-test HTTP report and run ID were not supplied in this update, so this entry records the reported aggregate result rather than reproducing individual response evidence.

**Database verification:** **PENDING.** The full 22-row SQL verification output for this same execution has not yet been supplied. The previously recorded BLD-VAL-021 SQL result is PASS, but it does not establish database outcomes for the other 21 cases in this run.

**Current milestone status:**
- HTTP API validation: **22/22 PASS (user-reported)**
- PostgreSQL persistence/no-write verification: **PENDING full-run evidence**
- Overall 22-case validation milestone: **NOT CLOSED**

**Next step:** Execute the generated run-specific SQL file for this PowerShell run in Jam SQL Studio and provide the 22-row result table. A full database PASS requires every row to show `database_result = PASS`.


### Full 22-case validation — HTTP and PostgreSQL verification

**Verification date:** 2026-12-07  
**Evidence:** User-reported PowerShell aggregate result and complete 22-row Jam SQL Studio result table.

#### HTTP result

The user confirmed that all 22 API test cases passed.

- HTTP API tests: **22 PASS, 0 FAIL**
- Test catalogue: `tools/ApiValidationTests/Run-BuildingValidationTests.ps1`
- The aggregate HTTP result is user-reported; individual HTTP response details were not included with this verification update.

#### PostgreSQL result

The user supplied the complete 22-row result table for the generated SQL verification. Every row returned `database_result = PASS`.

| Test ID | Expected buildings | Actual buildings | Expected addresses | Actual addresses | Expected length | Actual length | Database result |
|---|---:|---:|---:|---:|---:|---:|---|
| BLD-CRE-001 | 1 | 1 | 1 | 1 | — | — | PASS |
| BLD-VAL-001 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-002 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-003 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-004 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-005 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-006 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-007 | 1 | 1 | 1 | 1 | 150 | 150 | PASS |
| BLD-VAL-008 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-009 | 1 | 1 | 1 | 1 | 50 | 50 | PASS |
| BLD-VAL-010 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-011 | 1 | 1 | 1 | 1 | 20 | 20 | PASS |
| BLD-VAL-012 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-013 | 1 | 1 | 1 | 1 | 120 | 120 | PASS |
| BLD-VAL-014 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-015 | 1 | 1 | 1 | 1 | 255 | 255 | PASS |
| BLD-VAL-016 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-017 | 1 | 1 | 1 | 1 | 120 | 120 | PASS |
| BLD-VAL-018 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-019 | 1 | 1 | 1 | 1 | 255 | 255 | PASS |
| BLD-VAL-020 | 0 | 0 | 0 | 0 | — | — | PASS |
| BLD-VAL-021 | 0 | 0 | 0 | 0 | — | — | PASS |

**Database summary:** 22 PASS, 0 FAIL.

#### Assessment

- Positive control: one building and one physical-address row created.
- Seven exact-maximum values (Name, BuildingPlateNumber, PostalCode, City, StreetAddress, Region, AddressLine2) were persisted at their declared limits.
- All over-limit, malformed, missing, whitespace-only, invalid-timezone, invalid-country-format, and unassigned-country-code cases had zero matching building and address rows.
- BLD-VAL-021 confirms that unassigned country code `QQ` does not persist.

**Overall validation result: PASS — 22/22 HTTP tests and 22/22 PostgreSQL checks.**

**Scope boundary:** This milestone validates the tested request-validation and persistence behavior of the Development building-creation endpoint. It does not establish authentication/authorization, production deployment security, concurrency under this API test suite, or end-to-end frontend behavior.

**Next development stage:** Review and implement the building-creation authorization boundary before exposing the endpoint beyond local Development. The current route is Development-only and has no authentication; production use must not rely on the environment restriction as an authorization control.


## Backend test inventory — Step 1

**Review date:** 2026-12-07  
**Branch:** `feature/mvp1-database-foundation`  
**Review type:** Repository inspection only; no tests were executed during this inventory.

### Existing test and verification assets

| ID | Asset | Type | Current coverage | Assessment |
|---|---|---|---|---|
| INV-001 | `tools/ApiValidationTests/Run-BuildingValidationTests.ps1` | PowerShell HTTP test runner | 22 permanent building-creation API cases covering valid creation, required fields, whitespace, timezone, country-code format/assignment, and string-length boundaries | Existing automated API validation catalogue; latest recorded run is 22/22 HTTP PASS and 22/22 PostgreSQL verification PASS |
| INV-002 | `tools/ApiValidationTests/Verify-BuildingValidationTests.sql` | Manual SQL verification script | Verifies persisted building/address counts and boundary lengths for the API test fixtures | Companion database verifier; executed manually in Jam SQL Studio |
| INV-003 | `tools/EfCoreIntegrationCheck/Program.cs` | Standalone .NET console integration-check utility | User insert/select, physical-address insert/resolve, normalization, eight concurrent address resolutions, building creation, same-address/different-plate behavior, duplicate plate rejection, and cleanup | Existing integration checks; not a test-framework project and no permanent per-case test IDs or structured result catalogue |
| INV-004 | `tools/DbConnectionCheck/Program.cs` | Standalone .NET console smoke-check utility | Opens PostgreSQL connection and reports database/user/server version | Connectivity smoke check only; not an application test |
| INV-005 | `database/README.md` migration smoke-test record | Manual database verification documentation | Fresh isolated database migration smoke test and schema-property inspection | Manual evidence; not an automated migration test |
| INV-006 | `docs/development/backend-container-setup.md` | Environment/setup documentation | Build, run, health endpoint and development environment checks | Documents setup verification; not a test suite |

### Test-framework and CI inventory

- No dedicated .NET test project was found in the repository tree.
- No xUnit, NUnit, or MSTest project/configuration was found.
- The two projects under `tools/` are executable console utilities, not test-framework projects.
- No frontend test project is present in the inspected repository tree.
- No GitHub Actions workflow files were present in the inspected repository tree.
- The PowerShell API suite and SQL verifier are separate assets; the SQL checks are not automatically invoked by the PowerShell runner.

### Known coverage gaps carried into Steps 2–5

| Gap ID | Area | Current evidence | Required follow-up |
|---|---|---|---|
| INV-GAP-001 | Transaction rollback | No explicit rollback/failure-injection test found | Add a deterministic test proving partial building/address writes are rolled back |
| INV-GAP-002 | Building Administrator authorization | No authenticated API test harness or authorization test found | Test authorized access and denial for a non-admin identity |
| INV-GAP-003 | Cross-building isolation | No test found | Prove an administrator assigned to Building A cannot access Building B |
| INV-GAP-004 | Platform Administrator authorization | No platform-role authorization test found | Define and test platform-level access boundaries when the role model is implemented |
| INV-GAP-005 | Platform Administrator transfer | No transfer workflow or test found | Defer until the platform administrator assignment workflow exists |
| INV-GAP-006 | Real Entra External ID authentication | External tenant is not yet provisioned | Deferred until tenant setup; do not simulate this as a real-token test |
| INV-GAP-007 | Automated test framework / CI | No dedicated test project or workflow found | Decide and establish an automated test project and CI execution path after reviewing the existing utilities |
| INV-GAP-008 | Production security configuration | Setup and code exist, but no consolidated production security test/review record found | Review environment-only endpoints, authentication enforcement, secrets, database privileges, and deployment settings |

### Step 1 conclusion

The repository has meaningful manual and executable verification assets, but it does not yet have a conventional automated .NET test suite or CI test pipeline. The existing 22-case building API validation suite is the strongest repeatable test catalogue. The EF Core integration utility already covers several database/service behaviors, but its results are currently grouped into one console run rather than separately identified test cases.

No existing test was changed, removed, or rerun as part of this inventory. Existing test IDs remain permanent and must not be renumbered. New executable tests must follow the repository's permanent-ID convention and be added to the appropriate test catalogue.

**Step 1 status: COMPLETE — repository inventory reviewed.**  
**Next step: Step 2 — database integrity regression.** Begin by reviewing the existing migration constraints and integration utility, then design one explicit rollback test before execution. Do not mark any unexecuted check as PASS.


## 23. Related database-integrity test suite

Database constraint, transaction, referential-integrity, normalization, and concurrency regression tests are maintained separately in:

- \`docs/development/database-integrity-tests.md\` — permanent test catalogue and execution record.
- \`tools/DatabaseIntegrityTests/Run-DatabaseIntegrityTests.ps1\` — PowerShell runner.
- \`tools/DatabaseIntegrityCheck/\` — .NET PostgreSQL integration harness.

The database-integrity suite complements the HTTP API validation suite. Do not treat a successful HTTP response as proof that all database constraints and transaction behaviors are correct; use both test records.


## 24. API regression — Step 3 execution

**Execution date:** 2026-12-07  
**Run ID:** `202612070946266638`  
**Environment:** Development  
**API base URL:** `http://localhost:8080`  
**Endpoint:** `POST /api/v1/buildings`  
**Database:** `bluesky`  
**Execution client:** Windows PowerShell 7  
**HTTP report:** `tools/ApiValidationTests/results/BuildingValidation-202612070946266638.txt`  
**Database verifier:** `tools/ApiValidationTests/results/Verify-BuildingValidationTests-202612070946266638.sql`

### HTTP execution result

The user supplied the complete generated HTTP report.

- Started: 2026-12-07 09:46:26 +03:30
- Finished: 2026-12-07 09:47:11 +03:30
- Total: 22
- Passed: 22
- Failed: 0

**HTTP result: PASS — 22/22.**

### PostgreSQL verification result

The user supplied the complete 22-row result from the run-specific SQL query executed in Jam SQL Studio. All 22 rows returned `database_result = PASS`.

- Positive control and seven exact-maximum boundary cases: 8 building rows and 8 physical-address rows in total, one per successful case.
- Fourteen invalid requests: zero matching building rows and zero matching physical-address rows.
- Exact persisted boundary lengths: Name 150, BuildingPlateNumber 50, PostalCode 20, City 120, StreetAddress 255, Region 120, AddressLine2 255.
- BLD-VAL-021 (`QQ`, unassigned country code): zero building rows and zero address rows.

**Database result: PASS — 22/22.**

### Assessment

Both independent parts of the regression passed for the same Run ID:

| Verification | Result |
|---|---:|
| HTTP API tests | 22/22 PASS |
| PostgreSQL persistence/no-write checks | 22/22 PASS |
| Combined API regression | **PASS** |

This run verifies the Development building-creation endpoint's request validation, successful persistence for valid requests, and absence of matching records for invalid requests. It does not verify authentication/authorization, production configuration, frontend integration, or real Entra External ID token handling.

**Step 3 — API regression status: COMPLETE.**  
**Next step: Step 4 — authorization testing.** First inspect the current identity, role, assignment, and API endpoint implementation; do not assume authorization can be tested until an authenticated test identity and protected endpoint exist.
