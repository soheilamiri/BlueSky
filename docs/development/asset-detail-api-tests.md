# BlueSky — Asset Registry Test Catalogue

**Branch:** `feature/mvp1-database-foundation`  
**Module:** MVP1 Asset Registry  
**Purpose:** Consolidated catalogue of all asset database, service, and HTTP/API tests currently present in the repository.

This file is the single index for asset test definitions and execution evidence. It includes tests that have passed, tests whose runners exist but have no confirmed execution record, and scenarios intentionally skipped because a suitable database fixture was unavailable.

Do not infer a PASS from source code, a compiled harness, a runner, or an endpoint implementation. Only a recorded execution result is evidence of a test passing.

---

## 1. Current test coverage at a glance

| Layer | Test suite / runner | Defined scenarios | Latest recorded execution |
|---|---|---:|---|
| PostgreSQL constraints and referential integrity | `tools/asset/runner-asset-db-integrity.ps1` | 8 | **8/8 PASS** — 2026-12-11 |
| Registration service + EF Core/PostgreSQL | `tools/AssetRegistrationServiceCheck/` | 8 | **8/8 PASS** — 2026-12-10 |
| Listing service + EF Core/PostgreSQL | `tools/runner-asset-listing-service-integrity.ps1` | 10 | Historical 6/6 PASS on 2026-12-12; four new filter/search/pagination scenarios added after that commit and are pending rerun |
| Registration HTTP API | `tools/asset/runner-asset-registration-api.ps1` (wrapper) + `runner-asset-api-user.ps1` | 9 | Auto-discovering SSH wrapper added; runtime evidence still not confirmed |
| Listing HTTP API | `tools/asset/runner-asset-listing-api.ps1` | 12 (10 required, 2 fixture-dependent) | Historical 5/5 required PASS — 2026-12-11; five new filter/search/pagination HTTP scenarios added after that run and are pending rerun; 2 optional fixture scenarios remain |
| Asset detail HTTP API | `tools/asset/runner-asset-detail-api.ps1` | 6 (5 required, 1 fixture-dependent) | **5/5 executed PASS** — 2026-12-11; 1 optional scenario skipped |\n| Asset update HTTP API | `tools/asset/runner-asset-update-api.ps1` | 8 (7 required, 1 fixture-dependent) | Runner implemented; runtime evidence pending; original fields restored, UpdatedAt advances |
| Asset update/lifecycle service + PostgreSQL | `tools/AssetUpdateServiceCheck/` | 14 | **14/14 PASS** — 2026-12-12 00:45 (+03:30); fourth attempt succeeded after three runner-startup blockers |
| Contract asset assignment service + PostgreSQL | `tools/AssetAssignmentServiceCheck/` | 14 | Migration 007 is applied; runtime evidence still not confirmed |
| Contract asset assignment HTTP API | `tools/asset/runner-asset-assignment-api-user.ps1` | 10 | New runner added; runtime evidence pending; uses confirmed Development fixtures and closes created rows |

The scenario counts above are suite-local. They must not be added together as a count of unique test cases because some test IDs are reused by different endpoint runners.

### Confirmed execution totals

- Database integrity: 8 executed, 8 passed, 0 failed.
- Registration service: 8 executed, 8 passed, 0 failed.
- Listing API historical run: 5 required executed, 5 passed, 0 failed; two optional fixture scenarios were skipped. Five newer required query-contract scenarios have since been added; current run evidence is pending.
- Asset update/lifecycle service and status-history database integrity: 14 executed, 14 passed, 0 failed on 2026-12-12 at 00:45 (+03:30). Three earlier attempts were blocked before test startup; the fourth succeeded using the refactored SSH/Docker runner.
- Asset listing service: 6 executed, 6 passed, 0 failed on 2026-12-12 at 01:03 (+03:30). The preceding 00:59 attempt was blocked before scenario execution by a harness compile error and a runner output-handling issue; both were corrected before the successful rerun. See Section 5.3 and `docs/development/test-result-asset.md`. The registration API (nine scenarios) still has no confirmed runtime result. The detail API suite passed all five executed scenarios on 2026-12-11; its optional cross-building asset scenario was skipped in that historical run. Contract asset assignment now has both a 14-case service/database harness and a 10-case HTTP runner; neither current suite has confirmed execution evidence.

---

## 2. Test environments and execution principles

### 2.1 Environments

The current asset test tooling targets the development setup:

| Component | Current value |
|---|---|
| Git branch | `feature/mvp1-database-foundation` |
| PostgreSQL database | `bluesky` |
| PostgreSQL container | `bluesky_postgres` |
| Backend container | `bluesky_backend` |
| API host binding | `127.0.0.1:8080` on the remote Docker host |
| API development identity header | `X-Development-Acting-User-Id` |

The asset registration, listing, and detail HTTP routes are currently mapped only when the API runs in the Development environment. The development acting-user header is a test identity-selection mechanism, not production authentication. It must not be treated as proof that the production authentication pipeline is complete.

### 2.2 Test layer distinctions

- **Database integrity tests** issue direct PostgreSQL writes and validate named foreign-key, CHECK, and delete-restriction behavior. The current eight-case database suite does not exercise the asset-code unique index.
- **Service integration tests** invoke an application service with EF Core and a real PostgreSQL database. They do not prove HTTP routing or HTTP response behavior.
- **HTTP/API tests** issue requests through the actual API route and validate HTTP status codes and response payloads.
- Read-only listing and detail runners discover fixtures through a PostgreSQL read-only transaction. They do not create or change database records.
- The registration API runner performs persistent writes. Its positive-control registration creates an asset that the runner deliberately does not delete. The positive-control test now also asserts the `201 Location` path is versioned under `/api/v1`. Run it only against a confirmed development database and accept the explicit write confirmation.

Do not run write-capable test runners against production or staging.

---

## 3. PostgreSQL asset database-integrity tests

**Harness:** `tools/AssetDatabaseIntegrityCheck/AssetDatabaseIntegrityCheck.csproj`  
**Runner:** `tools/asset/runner-asset-db-integrity.ps1`  
**Test layer:** Direct PostgreSQL constraint and referential-integrity checks  
**Latest result:** **8/8 PASS — 2026-12-11**

| Test ID | Test name | Expected database behavior | Latest recorded result |
|---|---|---|---|
| `AST-DB-FK-001` | Reject an asset that references a nonexistent building | Insert fails with the expected foreign-key violation on `fk_assets_building` | PASS |
| `AST-DB-CHK-001` | Reject asset codes that contain invalid characters or separators | Insert fails on the asset-code CHECK constraint | PASS |
| `AST-DB-CHK-002` | Reject an asset code whose normalized value is not uppercase | Insert fails on the normalized-code CHECK constraint | PASS |
| `AST-DB-CHK-003` | Reject blank or whitespace-only asset names | Insert fails on the asset-name CHECK constraint | PASS |
| `AST-DB-CHK-004` | Reject unsupported asset types | Insert fails on the asset-type CHECK constraint | PASS |
| `AST-DB-CHK-005` | Reject unsupported asset categories | Insert fails on the asset-category CHECK constraint | PASS |
| `AST-DB-CHK-006` | Reject unsupported asset statuses | Insert fails on the asset-status CHECK constraint | PASS |
| `AST-DB-DEL-001` | Prevent deleting a building that still has registered assets | PostgreSQL prevents deletion because assets reference the building with RESTRICT behavior | PASS |

### 3.1 Database test coverage boundaries

This suite verifies the eight cases above. It does not currently prove:

- Case-insensitive duplicate asset-code rejection through the unique index.
- Concurrent duplicate registrations.
- Asset update or retirement behavior.
- Contract-to-asset assignment constraints.
- API authorization or response behavior.

The unique index `uq_assets_building_normalized_asset_code` exists in the migration. Its duplicate handling is implemented in the registration service, but a passing service/API duplicate test must be recorded separately before calling that behavior integration-tested.

### 3.2 Execution record — 2026-12-11

| Field | Recorded value |
|---|---|
| Result | **8/8 PASS; 0/8 FAIL** |
| Database | `bluesky` |
| Branch | `feature/mvp1-database-foundation` |
| Remote checkout commit | `6e0789bee90a198f01aba93c67d6ce209d79feb8` |
| Evidence log | `tools/asset/results/runner-asset-db-integrity-20261211-163559.log` |

The user supplied the complete successful runner output. The result applies only to the eight database scenarios listed above.

### 3.3 Run command

From the repository root in PowerShell:

~~~powershell
.\tools\asset\runner-asset-db-integrity.ps1
~~~

The runner verifies the remote branch, container, SDK, and configured database, then asks for confirmation of the exact database name before executing the harness.

---

## 4. Asset registration service integration tests

**Harness:** `tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj`  
**Specification and previous execution record:** `docs/development/asset-service-layer-backend-test-creating.md`  
**Test layer:** Application service + EF Core + PostgreSQL  
**Service:** `AssetRegistrationService.RegisterAsync`  
**Latest recorded result:** **8/8 PASS — 2026-12-10**

| Test ID | Test name | Main assertions | Latest recorded result |
|---|---|---|---|
| `AST-SVC-001` | Active building administrator registers and persists a valid asset | Registration succeeds; input whitespace is trimmed; blank status defaults to `Active`; normalized code and persisted values are correct; timestamps match PostgreSQL | PASS |
| `AST-SVC-002` | User without an active building administrator assignment is forbidden from registering an asset | Result is `forbidden`; no asset is returned or persisted | PASS |
| `AST-SVC-003` | Invalid asset fields are rejected without database writes | Invalid asset code, blank name, unsupported type, category, and status are rejected with their respective error codes; no asset is persisted | PASS |
| `AST-SVC-004` | Administrator with an expired assignment is forbidden from registering an asset | Expired assignment does not authorize registration; no asset is persisted | PASS |
| `AST-SVC-005` | Administrator with a future assignment is forbidden from registering an asset | Future assignment does not authorize registration; no asset is persisted | PASS |
| `AST-SVC-006` | Administrator assigned to another building is forbidden from registering an asset | An assignment for a different building does not authorize registration in the target building | PASS |
| `AST-SVC-007` | Building administrator registers and persists a ParkingSpace asset | Registration succeeds and `ParkingSpace` is preserved in the response and database | PASS |
| `AST-SVC-008` | Building administrator registers and persists a StorageUnit asset | Registration succeeds and `StorageUnit` is preserved in the response and database | PASS |

### 4.1 Registration service coverage boundaries

The eight scenarios cover successful registration, field validation, assignment authorization, and the two assignable asset types.

The separate registration test specification explicitly records duplicate asset-code rejection as implemented but **not exercised by this service harness**. It also excludes HTTP behavior, listing, detail retrieval, update, deletion, and contract assignment.

Do not expand the 8/8 result to cover those capabilities.

### 4.2 Execution record — 2026-12-10

| Field | Recorded value |
|---|---|
| Result | **8/8 PASS; 0/8 FAIL** |
| Environment | Backend container, working directory `/workspace/backend/BlueSky.Api` |
| Run command | `dotnet run --project ../../tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj` |
| Database | Not included in the supplied execution output |
| Source commit | Not included in the supplied execution output |

The user supplied successful build output and the complete eight-scenario test summary. Do not infer the missing database name or commit.

### 4.3 Run command

From the repository root inside the backend container:

~~~bash
dotnet build tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj
dotnet run --project tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj
~~~

Use a dedicated development/test database, never production.

---


## 5. Asset listing service integration tests

**Harness:** `tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj`  
**Runner:** `tools/runner-asset-listing-service-integrity.ps1`  
**Service:** `AssetListingService.ListAsync`  
**Test layer:** Application service + EF Core + PostgreSQL  
**Current scenarios:** 10  
**Historical execution:** Original scenarios AST-LIST-001 through AST-LIST-006 passed 6/6 on 2026-12-12 01:03 (+03:30) at source commit `c94a211a08e089b2d2283c97b669f9e6a7a75086`. Four additional cases were added after that run. **The expanded 10-scenario suite has not been executed.**

| Test ID | Test name | Main assertions | Current status |
|---|---|---|---|
| `AST-LIST-001` | Active building administrator receives only the requested building's assets in asset-code order | Result contains only assets whose `BuildingId` matches the requested building, in the defined order | Historical PASS |
| `AST-LIST-002` | Building administrator receives an empty collection when the building has no assets | Existing authorized building with no assets returns an empty collection | Historical PASS |
| `AST-LIST-003` | User without an active building administrator assignment is forbidden | Service returns `forbidden` for a user without a current assignment | Historical PASS |
| `AST-LIST-004` | Administrator of another building cannot list the target building's assets | An administrator assigned to a different building is denied | Historical PASS |
| `AST-LIST-005` | Listing assets for a nonexistent building returns building_not_found | Service returns `building_not_found` | Historical PASS |
| `AST-LIST-006` | Empty building or acting-user identifiers are rejected | Empty GUID input returns `invalid_request` | Historical PASS |
| `AST-LIST-007` | Asset type and lifecycle status filters are applied together | Filter combination returns only matching assets and filtered total count | PENDING — added after historical run |
| `AST-LIST-008` | Search matches asset code and name without case sensitivity | Code and name substring matches are case-insensitive | PENDING — added after historical run |
| `AST-LIST-009` | Pagination returns a stable page and the filtered total count | Page selection uses AssetCode/ID order; metadata reports filtered total | PENDING — added after historical run |
| `AST-LIST-010` | Invalid page, page size, and search length are rejected | Page below 1, page size above 100, or search over 100 characters returns `invalid_request` | PENDING — added after historical run |

### 5.1 Run command

Run from the repository root in PowerShell 7:

~~~powershell
.\tools\runner-asset-listing-service-integrity.ps1
~~~

The harness can also be executed inside the backend container:

~~~bash
dotnet build tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj
dotnet run --project tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj
~~~

The runner now requires exactly one row for each of the ten expected IDs, exactly one TOTAL summary reporting 10/10 PASS and 0/10 FAIL, and remote exit code zero. It validates both Docker containers, branch/commit from the host-side source of the backend `/workspace` bind mount, database name, DB environment variables, and .NET CLI. Logs are written to `tools/asset/results/`.

### 5.2 Historical blocked attempt — 2026-12-12 00:59 (+03:30)

The earlier run emitted no scenario rows and was blocked before test execution by a C# compile error (`GetDbTransaction` extension namespace missing); the PowerShell logger also interrupted on an empty output line. It is not a test failure.

| Field | Recorded value |
|---|---|
| Result | BLOCKED before test execution; 0/6 scenarios executed |
| Source commit | `0e8614d17201bfbf4f2ba96e3a8683f21660c472` |
| Database / SDK | `bluesky` / `10.0.404` |
| Compile error | `Program.cs(185,56): CS1061` — `IDbContextTransaction.GetDbTransaction` extension unavailable without `Microsoft.EntityFrameworkCore.Storage` |
| Log | `tools/asset/results/runner-asset-listing-service-integrity-20261212-005909.log` |

The harness import and runner logging/start-marker handling were corrected. The following successful run executed the original six scenarios.

### 5.3 Historical successful execution — 2026-12-12 01:03 (+03:30)

| Field | Recorded value |
|---|---|
| Result | **6/6 PASS; 0/6 FAIL** for AST-LIST-001 through AST-LIST-006 |
| Remote exit code | `0` |
| Source branch / commit | `feature/mvp1-database-foundation` / `c94a211a08e089b2d2283c97b669f9e6a7a75086` |
| Database / SDK | `bluesky` / `10.0.404` |
| Containers | `bluesky_backend`, `bluesky_postgres` |
| Evidence log | `tools/asset/results/runner-asset-listing-service-integrity-20261212-010352.log` |

This historic result remains valid for the six scenarios and the exact source commit tested. It does not cover the later filtering/search/pagination implementation.

### 5.4 Asset listing query HTTP API scenarios added after the historic run

The listing runner now exercises five additional required cases after the historical 2026-12-11 run. They are defined in source but have not yet been executed.

| Test ID | Expected behavior | Current status |
|---|---|---|
| `AST-API-LIST-006` | Case-insensitive asset type/status filters combined with exact asset-code search return the selected asset only and `X-Total-Count: 1`. | PENDING |
| `AST-API-LIST-007` | `page=1&pageSize=1` returns the first ordered asset with correct `X-Total-Count`, `X-Page`, and `X-Page-Size` headers. | PENDING |
| `AST-API-LIST-008` | `page=0` returns HTTP 400. | PENDING |
| `AST-API-LIST-009` | `pageSize=101` returns HTTP 400. | PENDING |
| `AST-API-LIST-010` | A search term longer than 100 characters returns HTTP 400. | PENDING |

The runner now has ten required scenarios plus the two existing fixture-dependent cases. Its new query tests use an existing active building/listing fixture and do not write persistent asset rows. Run:

~~~powershell
.\tools\asset\runner-asset-listing-api.ps1
~~~

For the two optional cross-building/empty-building cases, run the separately confirmed temporary-fixture mode and inspect cleanup in its log:

~~~powershell
.\tools\asset\runner-asset-listing-api.ps1 -CreateTemporaryFixtures -ConfirmTemporaryFixtureWrites YES
~~~

The historical five-pass result must remain recorded against its 2026-12-11 run. Do not mark the expanded API suite passed until all ten required cases pass in a new run.

### 5.5 Current expanded execution status

The four additional service cases and the runner changes are source-only until the user reruns the current branch. Do not copy the historical 6/6 result into the current 10-case result. The test report in `docs/development/test-result-asset.md` should be extended with the actual new runner output after execution.

---

## 6. Asset registration HTTP API tests

**Runner:** `tools/asset/runner-asset-registration-api.ps1` (auto-discovering SSH wrapper) and `tools/asset/runner-asset-api-user.ps1` (HTTP suite)  
**Endpoint:** `POST /api/v1/buildings/{buildingId}/assets`  
**Test layer:** HTTP integration  
**Defined scenarios:** 9  
**Execution status:** Runtime evidence not confirmed in the reviewed project record.

| Test ID | Test name | Expected HTTP result | Recorded status |
|---|---|---:|---|
| `AST-API-AUTH-001` | Reject missing development acting-user header | 401 | NOT CONFIRMED |
| `AST-API-AUTH-002` | Reject malformed development acting-user header | 401 | NOT CONFIRMED |
| `AST-API-CRE-001` | Register asset as active building administrator | 201; response contains required asset fields, matches requested building/code, and `Location` points to `/api/v1/buildings/{buildingId}/assets/{assetId}` | NOT CONFIRMED |
| `AST-API-CRE-002` | Reject duplicate asset code within the same building | 409 | NOT CONFIRMED |
| `AST-API-AUTH-003` | Reject user without active building administrator assignment | 403 | NOT CONFIRMED |
| `AST-API-RES-001` | Return not found for a nonexistent building | 404 | NOT CONFIRMED |
| `AST-API-VAL-001` | Reject asset code containing invalid characters | 400 | NOT CONFIRMED |
| `AST-API-VAL-002` | Reject unsupported asset type | 400 | NOT CONFIRMED |
| `AST-API-VAL-003` | Reject whitespace-only asset name | 400 | NOT CONFIRMED |

### 6.1 Important write behavior

This runner is not read-only:

- The positive-control request creates one persistent asset.
- The runner deliberately does not delete that asset.
- The duplicate-code scenario reuses the same asset code and should not create a second row.
- The script requires explicit `DEVELOPMENT` and `YES` confirmations for the target and persistent write.

Run only after checking the target database, building ID, administrator ID, and non-administrator ID. Preserve the generated report.

### 6.2 Run command

Run the auto-discovering wrapper from the repository root in PowerShell 7:

~~~powershell
.\tools\asset\runner-asset-registration-api.ps1 `
    -ConfirmDevelopmentTarget DEVELOPMENT `
    -ConfirmPersistentWrite YES
~~~

The wrapper verifies the `bluesky` development database and expected branch, discovers an active Building Administrator using a read-only query, opens an SSH tunnel, and invokes the existing nine-scenario HTTP suite. **The positive-control registration leaves one persistent test asset in the development database.** The explicit confirmations are required; do not run against production or staging.

---

## 7. Asset listing HTTP API tests

**Runner:** `tools/asset/runner-asset-listing-api.ps1`  
**Endpoint:** `GET /api/v1/buildings/{buildingId}/assets`  
**Test layer:** HTTP integration with read-only PostgreSQL fixture discovery  
**Latest execution:** **5/5 executed PASS — 2026-12-11**  
**Optional fixture-dependent scenarios:** 2 skipped because the database did not contain the required fixtures.

| Test ID | Test name | Expected result | 2026-12-11 result |
|---|---|---|---|
| `AST-API-LIST-001` | Active building administrator lists all and only the requested building's assets in database order | HTTP 200; response array, fields, building scope, timestamps, exact database membership, and ordering validated | PASS |
| `AST-API-AUTH-001` | Reject GET request with missing acting-user header | HTTP 401 | PASS |
| `AST-API-AUTH-002` | Reject GET request with malformed acting-user header | HTTP 401 | PASS |
| `AST-API-LIST-002` | Reject a user without an active administrator assignment for this building | HTTP 403, `forbidden` | PASS |
| `AST-API-LIST-003` | Reject administrator assigned only to another building | HTTP 403 | SKIPPED — no suitable cross-building administrator fixture |
| `AST-API-LIST-004` | Return building_not_found for a nonexistent building | HTTP 404, `building_not_found` | PASS |
| `AST-API-LIST-005` | Return an empty array for a building with no assets | HTTP 200 with an empty JSON array | SKIPPED — no suitable asset-free building with active administrator |

### 7.1 Execution evidence — 2026-12-11

| Field | Recorded value |
|---|---|
| Result | **5 executed; 5 passed; 0 failed** |
| Database | `bluesky` |
| Branch | `feature/mvp1-database-foundation` |
| Remote API checkout commit | `6e0789bee90a198f01aba93c67d6ce209d79feb8` |
| Discovered building | `c17734f1-3378-49b8-8701-6d37c32a80e0` |
| Discovered active administrator | `5de47faf-4008-45d0-8d1d-284ca870ab95` |
| Discovered assets | 1 |
| Discovered non-administrator | `0bae22ba-4a93-4d8d-b43b-eee352c7b757` |
| Evidence log | `tools/asset/results/runner-asset-listing-api-20261211-165624.log` |

The run opened an SSH tunnel to the remote API, passed `/health/live`, executed the five scenarios above, and closed the tunnel. The two optional scenarios were skipped, not failed. Do not report this run as seven tests passed.

### 7.2 Run command

From the repository root in PowerShell 7, run with explicit approval for temporary fixture writes:

~~~powershell
.\tools\asset\runner-asset-listing-api.ps1 `
    -CreateTemporaryFixtures `
    -ConfirmTemporaryFixtureWrites YES
~~~

The runner first discovers fixtures read-only. When either optional scenario lacks a fixture, this mode creates one temporary empty building and active administrator. That same administrator enables the cross-building-admin 403 test and the empty-building 200/empty-array test. The runner removes the temporary assignment, user, building, and address in `finally`. Review the cleanup result in the log; if cleanup fails, the log prints the IDs for manual removal. The earlier 2026-12-11 execution remains recorded as 5/5 with two skips; do not change that historic result until this new run is completed.

---

## 8. Asset detail HTTP API tests

**Runner:** `tools/asset/runner-asset-detail-api.ps1`  
**Endpoint:** `GET /api/v1/buildings/{buildingId}/assets/{assetId}`  
**Test layer:** HTTP integration with read-only PostgreSQL fixture discovery  
**Defined scenarios:** 5 required and 1 optional  
**Latest execution:** **5 executed; 5 passed; 0 failed; 1 optional scenario skipped** — 2026-12-11.

| Test ID | Test name | Expected result | 2026-12-11 status |
|---|---|---|---|
| `AST-API-DETAIL-001` | Active building administrator retrieves the exact asset in the requested building | HTTP 200; all response fields and timestamps match the PostgreSQL fixture | PASS |
| `AST-API-AUTH-DETAIL-001` | Missing acting-user header is rejected | HTTP 401 | PASS |
| `AST-API-AUTH-DETAIL-002` | Malformed acting-user header is rejected | HTTP 401 | PASS |
| `AST-API-DETAIL-002` | User without an active building administrator assignment is forbidden | HTTP 403, `forbidden` | PASS |
| `AST-API-DETAIL-003` | Unknown asset ID returns asset_not_found | HTTP 404, `asset_not_found` | PASS |
| `AST-API-DETAIL-004` | Asset belonging to another building is not disclosed | HTTP 404, `asset_not_found` | SKIPPED — no asset from a second building was available |

### 8.1 Response validation

The successful detail test compares these response fields against the PostgreSQL fixture:

- `id`
- `buildingId`
- `assetCode`
- `name`
- `assetType`
- `category`
- `description`
- `status`
- `createdAt`
- `updatedAt`

It validates all ten properties and compares the creation and update timestamps at UTC tick precision.

### 8.2 Authorization and cross-building isolation

The service checks the requested building, verifies the acting user's currently effective Building Administrator assignment, and holds a shared lock on that assignment for the read transaction.

The asset lookup includes both the requested asset ID and building ID. An asset belonging to another building is treated as `asset_not_found`, so its existence is not disclosed to the caller.

### 8.3 Run command

After pulling the latest branch and rebuilding/restarting the API in Development, run from the repository root in PowerShell:

~~~powershell
.\tools\asset\runner-asset-detail-api.ps1
~~~

The runner checks the remote branch, containers, and database; discovers IDs with a read-only SQL transaction; opens an SSH tunnel; tests the liveness endpoint; performs GET requests only; writes a timestamped log under `tools/asset/results/`; and closes the tunnel.

### 8.4 Execution evidence — 2026-12-11

| Field | Recorded value |
|---|---|
| Result | **5 executed; 5 passed; 0 failed; 1 optional scenario skipped** |
| Completion time | 2026-12-11 17:15:35 (+03:30) |
| Database | `bluesky` |
| Branch | `feature/mvp1-database-foundation` |
| Remote source commit reported by runner | `14eb0d58b3817bea4792fc07df293d9c9ccb8f95` |
| Building fixture | `c17734f1-3378-49b8-8701-6d37c32a80e0` |
| Active Building Administrator | `5de47faf-4008-45d0-8d1d-284ca870ab95` |
| Asset fixture | `53976922-3da2-462d-abba-4f2c9776fc8d` |
| Asset code | `ASTAPI-202612110928012875-01` |
| Evidence log | `tools/asset/results/runner-asset-detail-api-20261211-171530.log` |

The runner confirmed the target database, established an SSH tunnel, passed
`/health/live`, and completed all five executed HTTP scenarios. The tunnel
was closed after the run. The optional cross-building asset scenario was
skipped because the database contained no asset belonging to a second building.
This is a skip, not a pass or failure.

The successful detail response matched all ten PostgreSQL fixture properties,
including both timestamps. The authorization and not-found cases returned
their expected HTTP status and error codes.

---

---

## 9. Asset update HTTP API tests

**Endpoint:** `PUT /api/v1/buildings/{buildingId}/assets/{assetId}`  
**Runner:** `tools/asset/runner-asset-update-api.ps1`  
**Current status:** Runner and scenarios are implemented; execution evidence is pending.

The runner requires an explicit Development write confirmation and selects only a dedicated test asset whose code starts with `ASTAPI-` or `TEST-`; it no longer selects an arbitrary inventory asset. It keeps the asset's status and type unchanged, so the run does not create an asset lifecycle status-history event. Its `finally` block restores the original AssetCode, Name, AssetType, Category, Description, and Status. The `UpdatedAt` timestamp will still be advanced by the update operation; this effect is logged. If restoration fails, the runner exits with failure and reports the affected asset ID.

| Test ID | Expected behavior | Status |
|---|---|---|
| `AST-API-UPD-001` | Unsupported lifecycle status returns 400 with `invalid_asset_status`. | PENDING |
| `AST-API-UPD-002` | Missing Development actor header returns 401. | PENDING |
| `AST-API-UPD-003` | Malformed Development actor header returns 401. | PENDING |
| `AST-API-UPD-004` | User without an active Building Administrator assignment receives 403 `forbidden`. | PENDING |
| `AST-API-UPD-005` | Unknown asset ID returns 404 `asset_not_found`. | PENDING |
| `AST-API-UPD-006` | Duplicate asset code in the same building returns 409 `duplicate_asset_code`; skipped if no second asset is available in the selected building. | PENDING |
| `AST-API-UPD-007` | Active Building Administrator updates mutable fields and receives the updated asset representation. | PENDING |
| `AST-API-UPD-008` | Original mutable fields are restored successfully in `finally`. | PENDING |

Run only against the Development API and database:

~~~powershell
.\tools\asset\runner-asset-update-api.ps1 -ConfirmTemporaryAssetWrite YES
~~~

The script verifies the Docker source branch and commit, database name, containers, and API liveness before issuing writes. It logs its source commit and run results in `tools/asset/results/`. Review the log and confirm the original fields were restored before considering the update HTTP gate passed.


## 10. Contract asset assignment service, database, and HTTP API tests

**Layer:** Application service + EF Core + PostgreSQL  
**Harness:** \`tools/AssetAssignmentServiceCheck/\`  
**Defined scenarios:** 14  
**Execution status:** Runtime evidence not confirmed. Apply \`database/migrations/007_contract_asset_assignments.sql\` before running.

| Test ID | Test name | Main assertions | Recorded status |
|---|---|---|---|
| \`AST-ASG-SVC-001\` | Active Building Administrator assigns a ParkingSpace to a same-building contract | Success; assignment, contract, asset, building, and effective date persist correctly | NOT TESTED |
| \`AST-ASG-SVC-002\` | Active Building Administrator assigns a StorageUnit to a same-building contract | Success; storage assignment persists with the correct asset type and references | NOT TESTED |
| \`AST-ASG-SVC-003\` | User without an active Building Administrator assignment is forbidden | \`forbidden\`; no assignment is persisted | NOT TESTED |
| \`AST-ASG-SVC-004\` | General inventory asset cannot be assigned as parking | \`asset_type_mismatch\`; no assignment is persisted | NOT TESTED |
| \`AST-ASG-SVC-005\` | Asset belonging to another building is not exposed for assignment | \`asset_not_found\` | NOT TESTED |
| \`AST-ASG-SVC-006\` | Same asset cannot have duplicate open assignments to the same contract | \`duplicate_asset_assignment\`; one open history row remains | NOT TESTED |
| \`AST-ASG-SVC-007\` | Closing an assignment preserves its row and a second close is rejected | \`valid_to\` is set; row remains; second close returns \`assignment_already_closed\` | NOT TESTED |
| \`AST-ASG-SVC-008\` | Contract assignment listing returns both asset types | Both parking and storage rows are returned with asset details and periods | NOT TESTED |
| `AST-ASG-SVC-009` | Scheduled contract accepts an assignment effective within its future validity period | Assignment succeeds with future `valid_from` | NOT TESTED |
| `AST-ASG-SVC-010` | Effectively expired contract is rejected even when persisted status is stale | Lifecycle calculator returns `Expired`; no assignment is persisted | NOT TESTED |
| `AST-ASG-SVC-011` | Revoked contract cannot receive a new asset assignment | `contract_not_assignable`; no assignment is persisted | NOT TESTED |
| \`AST-ASG-DB-001\` | Database rejects a StorageUnit in the parking assignment table | Asset-type trigger rejects the insert with SQLSTATE \`23514\` | NOT TESTED |
| \`AST-ASG-DB-002\` | Database rejects an asset reference from another building | Composite building relationship / trigger rejects the insert | NOT TESTED |
| `AST-ASG-DB-003` | Database rejects an assignment period outside contract validity | Contract-period trigger rejects an out-of-range start date with SQLSTATE `23514` | NOT TESTED |

The harness creates all fixtures inside a transaction and rolls the transaction back after each scenario. It does not leave permanent test buildings, contracts, users, assets, or assignments.

Run from the repository root in an environment with the API project dependencies and \`DB_HOST\`, \`DB_NAME\`, \`DB_USER\`, and \`DB_PASSWORD\` configured. \`DB_PORT\` defaults to 5432:

\`\`\`powershell
dotnet run --project tools/AssetAssignmentServiceCheck/AssetAssignmentServiceCheck.csproj
\`\`\`

The test suite deliberately does not enforce or test whether one physical parking/storage asset may be assigned to different contracts over overlapping periods; that product decision remains deferred. It does test that the same asset cannot have duplicate open assignments to the same contract.


### 10.1 HTTP API runner

The HTTP runner is `tools/asset/runner-asset-assignment-api-user.ps1`. It defines ten Development API scenarios (`AST-ASG-API-001` through `AST-ASG-API-010`) for missing/non-admin identities, parking/storage creation, versioned Location headers, same-contract duplicate rejection, listing, closing, and retained history.

Execution is **PENDING**. The runner requires an explicitly selected test contract, dedicated ParkingSpace and StorageUnit assets, exact fixture confirmations, and a local loopback URL. It writes assignment rows and closes them; it does not delete historical records. See `docs/development/asset-assignment-tests.md` for prerequisites and the run command.

---

## 11. Asset update and lifecycle service/database tests

**Service:** \`AssetUpdateService.UpdateAsync\`  
**Endpoint:** \`PUT /api/v1/buildings/{buildingId}/assets/{assetId}\` (Development only)  
**Harness:** \`tools/AssetUpdateServiceCheck/AssetUpdateServiceCheck.csproj\`  
**Remote runner:** \`tools/asset/runner-asset-update-service-integrity.ps1\`  
**Defined scenarios:** 14  
**Execution status:** **14/14 PASS** — completed on 2026-12-12 from 00:45:03 to 00:45:16 (+03:30). The first three attempts were blocked before test startup; the fourth completed all 12 service and two database scenarios with exit code 0. Migrations 007 and 008 were already applied.

| Test ID | Test name | Main assertions | Recorded status |
|---|---|---|---|
| \`AST-UPD-SVC-001\` | Active administrator updates mutable asset fields and normalized asset code | Trimming, field updates, preserved CreatedAt, updated UpdatedAt, status history event and actor | PASS |
| \`AST-UPD-SVC-002\` | Lifecycle management accepts each approved asset status | Active, UnderMaintenance, Inactive, Retired accepted; actual transitions recorded; unchanged status produces no event | PASS |
| \`AST-UPD-SVC-003\` | Invalid status is rejected without changing the asset | \`invalid_asset_status\`; persisted asset remains unchanged | PASS |
| \`AST-UPD-SVC-004\` | Invalid asset code is rejected | \`invalid_asset_code\` | PASS |
| \`AST-UPD-SVC-005\` | Blank asset name is rejected | \`invalid_asset_name\` | PASS |
| \`AST-UPD-SVC-006\` | Unsupported asset type is rejected | \`invalid_asset_type\` | PASS |
| \`AST-UPD-SVC-007\` | Unsupported category is rejected | \`invalid_asset_category\` | PASS |
| \`AST-UPD-SVC-008\` | User without an active Building Administrator assignment is forbidden | \`forbidden\`; no asset change | PASS |
| \`AST-UPD-SVC-009\` | Cross-building asset ID is not disclosed | \`asset_not_found\` | PASS |
| \`AST-UPD-SVC-010\` | Nonexistent building is not found | \`building_not_found\` | PASS |
| \`AST-UPD-SVC-011\` | Duplicate normalized asset code is rejected | \`duplicate_asset_code\`; original asset code remains | PASS |
| \`AST-UPD-SVC-012\` | Asset type cannot change after assignment history exists | \`asset_type_in_use\`; assignment history preserved | PASS |
| \`AST-UPD-DB-001\` | Asset status history rejects updates | PostgreSQL append-only trigger rejects UPDATE with SQLSTATE \`55000\` | PASS |
| \`AST-UPD-DB-002\` | Asset status history rejects deletes | PostgreSQL append-only trigger rejects DELETE with SQLSTATE \`55000\` | PASS |

Each harness scenario creates its fixtures inside a transaction and rolls them back. It does not leave permanent test buildings, users, assets, assignments, or status-history rows.

### 11.1 Detailed execution record

The attempt-by-attempt chronology, remote environment metadata, all fourteen scenario outcomes, evidence-log location, and scope limitations are maintained in [docs/development/test-result-asset.md](./test-result-asset.md). The latest successful execution is 14/14 PASS on 2026-12-12 at 00:45 (+03:30). The three earlier attempts were blocked before the harness started and are retained there as troubleshooting history.

## 12. Test ID naming and overlap

The existing test IDs were kept intact to preserve traceability with their current harnesses and logs.

There is one known overlap:

- `AST-API-AUTH-001` and `AST-API-AUTH-002` are used by both the registration API runner and the listing API runner. They represent similar missing/malformed identity-header checks, but they exercise different endpoints and HTTP methods.

When reviewing a result, always identify the test ID together with its suite/runner and endpoint. Do not treat an ID by itself as globally unique.

The detail runner currently uses `AST-API-AUTH-DETAIL-001` and `AST-API-AUTH-DETAIL-002`. Keep that naming in its evidence until a deliberate, coordinated renaming is approved.

Recommended future convention:

| Prefix | Meaning |
|---|---|
| `AST-DB-*` | PostgreSQL asset constraints and referential integrity |
| `AST-SVC-*` | Asset registration service integration |
| `AST-LIST-*` | Asset listing service integration |
| `AST-API-CRE-*` | Asset registration HTTP API |
| `AST-API-LIST-*` | Asset listing HTTP API |
| `AST-API-DETAIL-*` | Asset detail HTTP API |
| `AST-ASG-SVC-*` | Contract parking/storage assignment service integration |
| `AST-ASG-DB-*` | Contract parking/storage assignment database integrity |
| `AST-UPD-SVC-*` | Asset update and lifecycle service integration |
| `AST-UPD-DB-*` | Asset status-history database integrity |
| `AST-API-AUTH-<operation>-*` | Endpoint-specific HTTP authentication/authorization cases |

Do not silently rewrite historical test IDs. A future renaming must update the harness, PowerShell runner, documentation, and evidence references together.

---

## 13. Consolidated coverage gaps

The following capabilities are not proven by the existing passing results:

| Capability / behavior | Current evidence | Gap |
|---|---|---|
| Asset code uniqueness, case-insensitive within one building | Unique database index exists; service catches its unique-violation constraint; registration API runner defines a duplicate-code test | The separate service test specification says duplicate rejection is not covered by its 8-scenario harness; the API duplicate test has no confirmed execution record |
| Listing service behavior | Ten scenarios, transactional fixtures, and remote PowerShell runner are implemented | Historical six-scenario suite passed 6/6; four new filter/search/pagination scenarios and expanded 10-case suite await execution |
| Registration API behavior | Nine HTTP scenarios and an auto-discovering SSH wrapper are implemented | Runtime result not confirmed; successful POST leaves one persistent development test asset |
| Listing API behavior | Historical required run passed 5/5; runner now has ten required cases (five new filter/search/pagination HTTP cases) plus two optional fixture cases | New 10/10 required execution evidence pending; optional fixture cleanup must be confirmed from the new log |
| Detail API behavior | Five required HTTP scenarios passed on 2026-12-11; one optional cross-building scenario skipped in that historical run | Rerun the read-only runner; the database now has assets across multiple buildings, but no new execution evidence is recorded yet |
| Asset update and lifecycle status | Development PUT endpoint, authorized update service, 12 service scenarios, and append-only status-history table are implemented | Service/database suite passed 14/14 on 2026-12-12; see [test-result-asset.md](./test-result-asset.md). HTTP PUT route coverage remains separate; no transition graph or Retired terminal policy is approved |
| Asset status lifecycle management | Four BR-168 statuses accepted by update service; actual changes append an immutable event in the same transaction; history UPDATE/DELETE/TRUNCATE blocked by PostgreSQL | 14/14 service and UPDATE/DELETE database scenarios passed on 2026-12-12; a dedicated TRUNCATE scenario is not part of this harness |
| Asset deletion | Building deletion is restricted while assets exist | No asset deletion operation or lifecycle/history tests |
| Contract-to-asset assignment | Migration, EF entities/configuration, service, protected API routes, and a 14-scenario DB-backed harness/runner are present | Runtime harness execution remains pending; one-asset-to-multiple-contract overlap policy requires product approval |
| Concurrency | No asset registration concurrency scenario appears in the current suites | Concurrency behavior remains unverified |

Important distinction: a status value being accepted at registration does not establish a status-transition workflow. Likewise, a database index existing does not establish that its behavior has been exercised by a test.

---

## 14. Execution evidence maintenance

For every new run, record:

1. Exact date and time, including timezone.
2. Branch and remote source commit.
3. Database name and test environment.
4. Runner and harness path.
5. Every test ID, exact test name, and PASS/FAIL/SKIPPED status.
6. Number of executed, passed, failed, and skipped scenarios.
7. Evidence-log path.
8. Any fixture limitations, setup failures, or transport errors.

Use these status meanings:

| Status | Meaning |
|---|---|
| PASS | The scenario executed and every assertion passed |
| FAIL | The scenario executed and one or more assertions failed |
| SKIPPED | The runner deliberately did not execute an optional scenario, usually because its fixture was unavailable |
| NOT TESTED | The scenario is implemented or specified but has no confirmed execution evidence |
| BLOCKED | Setup, connectivity, target validation, or another precondition prevented execution |
| UNRESOLVED | Evidence is incomplete or insufficient to determine the outcome |

A suite with five PASS and two SKIPPED scenarios is reported as **5 executed / 5 passed / 0 failed / 2 skipped**, not 7/7 PASS.

---

## 15. Related implementation and test files

### Implementations

- `database/migrations/006_asset_registry.sql`
- `database/migrations/007_contract_asset_assignments.sql`
- `database/migrations/008_asset_status_history.sql`
- `backend/BlueSky.Api/Domain/Assets/Asset.cs`
- `backend/BlueSky.Api/Data/Configurations/AssetConfiguration.cs`
- `backend/BlueSky.Api/Services/Assets/AssetRegistrationService.cs`
- `backend/BlueSky.Api/Services/Assets/AssetListingService.cs`
- `backend/BlueSky.Api/Services/Assets/AssetDetailsService.cs`
- `backend/BlueSky.Api/Services/Assets/AssetUpdateService.cs`
- `backend/BlueSky.Api/Domain/Assets/AssetStatusHistory.cs`
- `backend/BlueSky.Api/Data/Configurations/AssetStatusHistoryConfiguration.cs`
- `backend/BlueSky.Api/Contracts/Assets/UpdateAssetRequest.cs`
- `backend/BlueSky.Api/Services/Assets/AssetAssignmentService.cs`
- `backend/BlueSky.Api/Domain/Contracts/ContractParkingAssignment.cs`
- `backend/BlueSky.Api/Domain/Contracts/ContractStorageAssignment.cs`
- `backend/BlueSky.Api/Data/Configurations/ContractParkingAssignmentConfiguration.cs`
- `backend/BlueSky.Api/Data/Configurations/ContractStorageAssignmentConfiguration.cs`
- `backend/BlueSky.Api/Contracts/Assets/AssetResponse.cs`
- `backend/BlueSky.Api/Contracts/Assets/CreateAssetRequest.cs`
- `backend/BlueSky.Api/Program.cs`

### Test harnesses and runners

- `tools/AssetDatabaseIntegrityCheck/`
- `tools/AssetRegistrationServiceCheck/`
- `tools/AssetAssignmentServiceCheck/`
- `tools/AssetUpdateServiceCheck/`
- `tools/AssetListingServiceCheck/`
- `tools/asset/runner-asset-db-integrity.ps1`
- `tools/asset/runner-asset-api-user.ps1`
- `tools/asset/runner-asset-registration-api.ps1`
- `tools/asset/runner-asset-listing-api.ps1`
- `tools/asset/runner-asset-detail-api.ps1`
- `tools/asset/runner-asset-update-service-integrity.ps1`
- `tools/runner-asset-listing-service-integrity.ps1`
- `tools/asset/runner-asset-assignment-service-integrity.ps1`

### Supporting test documentation

- `docs/development/asset-service-layer-backend-test-creating.md` — registration service test specification and its 8/8 execution record.
- `docs/mvp1/business-rules.md` — approved asset business rules.
- `docs/mvp1/erd.md` — asset and contract-assignment data model.
- `docs/mvp1/mvp1-implemention-guide.md` — overall MVP1 implementation status.

This consolidated catalogue is the primary entry point for the complete asset test inventory. The registration-service document remains as its detailed historical test specification and execution record.
