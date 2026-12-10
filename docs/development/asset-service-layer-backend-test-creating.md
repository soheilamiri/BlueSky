# BlueSky — Asset Service Layer / Backend / Creation Tests

**Version:** 1.0  
**Status:** Eight scenarios implemented and passed (8/8)  
**Branch:** `feature/mvp1-database-foundation`  
**Module:** Asset Registry  
**Layer:** Backend service integration (EF Core + PostgreSQL)  
**Topic:** Asset creation / registration  
**Harness:** `tools/AssetRegistrationServiceCheck/`  
**Last updated:** 2026-12-10

## 1. Purpose and scope

This document is the authoritative test specification and execution record for
`AssetRegistrationService.RegisterAsync`.

The harness invokes the application service directly and uses a real PostgreSQL
database. It therefore exercises service validation, building-administrator
authorization queries, EF Core persistence, and database effects. It is not an
HTTP/API test.

The test harness is separate from the xUnit project because these scenarios
require PostgreSQL-specific behavior and a database fixture.

## 2. Run instructions

### Prerequisites

- .NET SDK matching the API target framework.
- PostgreSQL reachable from the execution environment.
- MVP1 migrations applied, including `006_asset_registry.sql`.
- The database schema must include physical addresses, buildings, users,
  building administrator assignments, and assets.
- Configure these environment variables:

| Variable | Description |
|---|---|
| `DB_HOST` | PostgreSQL server hostname |
| `DB_PORT` | PostgreSQL server port |
| `DB_NAME` | BlueSky database name |
| `DB_USER` | Database username |
| `DB_PASSWORD` | Database password |

Use a dedicated test/development database. Never run this harness against
production or staging.

### Execute from repository root

```bash
dotnet build tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj
dotnet run --project tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj
```

### Execute from `/workspace/backend/BlueSky.Api`

```bash
dotnet build ../../tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj
dotnet run --project ../../tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj
```

The executable exits with code `0` when all scenarios pass and `1` when one
or more scenarios fail. Preserve the complete console output when reporting
results.

### Fixture isolation

Each scenario creates uniquely identified fixture data within a database
transaction and rolls the transaction back in a `finally` block. The harness
does not truncate tables, reset the database, or apply migrations. If cleanup
fails, stop and inspect the database before rerunning.

## 3. Scenario catalogue

### AST-SVC-001 — Active building administrator creates a valid asset

**Purpose:** Verify successful registration for a user with a currently
effective Building Administrator assignment.

**Fixture:**
- Create a unique physical address and building.
- Create an active user.
- Create a Building Administrator assignment with `effective_from` in the
  past and `effective_to` open-ended.

**Action:** Call `RegisterAsync` with a valid request containing surrounding
whitespace and a blank status.

**Assertions:**
- Registration succeeds and the response contains the expected building ID.
- Asset code, name, and description are trimmed.
- Asset type and category are preserved.
- Blank status defaults to `Active`.
- The asset is persisted for the expected building.
- The normalized asset code is uppercase.
- Exactly one asset exists for the fixture building.
- Response timestamps equal timestamps read back from PostgreSQL.

### AST-SVC-002 — User without an active building administrator assignment is forbidden

**Purpose:** Verify that registration is denied when the acting user has no
active Building Administrator assignment for the target building.

**Fixture:** Create a unique building and active user; do not create an
administrator assignment for that user and building.

**Action:** Call `RegisterAsync` with an otherwise valid request.

**Assertions:**
- Registration is rejected with error code `forbidden`.
- No asset response is returned.
- No asset row is persisted for the fixture building.

### AST-SVC-003 — Invalid asset fields are rejected

**Purpose:** Verify that invalid request values are rejected before persistence.

**Fixture:** Create a unique building and active user with a currently
effective Building Administrator assignment.

**Actions:** Submit five separate requests:

| Invalid field | Example | Expected error code |
|---|---|---|
| Asset code | `BAD--CODE` | `invalid_asset_code` |
| Name | Whitespace-only name | `invalid_asset_name` |
| Asset type | `Vehicle` | `invalid_asset_type` |
| Category | `Security` | `invalid_asset_category` |
| Status | `Disposed` | `invalid_asset_status` |

**Assertions:** Each request is rejected with its expected error code and
returns no asset response. No asset row is persisted for the fixture building
after all five requests.

### AST-SVC-004 — Expired administrator assignment is forbidden

**Purpose:** Verify that an assignment whose `effective_to` is in the past
does not authorize registration.

**Fixture:** Create a unique building and active user with both
`effective_from` and `effective_to` in the past.

**Action:** Call `RegisterAsync` with an otherwise valid request.

**Assertions:** The result is `forbidden`, no asset response is returned, and
no asset row is persisted.

### AST-SVC-005 — Future administrator assignment is forbidden

**Purpose:** Verify that an assignment whose `effective_from` is in the future
does not authorize registration.

**Fixture:** Create a unique building and active user with
`effective_from` in the future and `effective_to` open-ended.

**Action:** Call `RegisterAsync` with an otherwise valid request.

**Assertions:** The result is `forbidden`, no asset response is returned, and
no asset row is persisted.

### AST-SVC-006 — Administrator assigned to another building is forbidden

**Purpose:** Verify that an administrator assignment for one building does not
authorize registration in a different building.

**Fixture:** Create two unique buildings and one active user. Assign the user
as Building Administrator for the first building only.

**Action:** Call `RegisterAsync` for the second building using that user's ID
and an otherwise valid request.

**Assertions:** The result is `forbidden`, no asset response is returned, and
no asset row is persisted for the second building.

### AST-SVC-007 — Register a ParkingSpace asset

**Purpose:** Verify that the service accepts the approved `ParkingSpace`
asset type and persists it without changing the building scope.

**Fixture:** Create a unique building and an active Building Administrator
assignment.

**Action:** Register an asset with `asset_type = ParkingSpace`.

**Assertions:** Registration succeeds; the response and persisted row both
contain `ParkingSpace`; the persisted row belongs to the fixture building.

**Latest execution status:** PASS.

### AST-SVC-008 — Register a StorageUnit asset

**Purpose:** Verify that the service accepts the approved `StorageUnit`
asset type and persists it without changing the building scope.

**Fixture:** Create a unique building and an active Building Administrator
assignment.

**Action:** Register an asset with `asset_type = StorageUnit`.

**Assertions:** Registration succeeds; the response and persisted row both
contain `StorageUnit`; the persisted row belongs to the fixture building.

**Latest execution status:** PASS.

## 4. Implemented behavior intentionally not covered by an integration scenario

### Duplicate asset code rejection

**Implementation:** `AssetRegistrationService.RegisterAsync` catches the
PostgreSQL unique-violation error for
`uq_assets_building_normalized_asset_code` and returns
`duplicate_asset_code`.

The unique key is `(building_id, normalized_asset_code)`; the service
normalizes codes to uppercase before persistence. Duplicate codes are therefore
rejected within one building regardless of letter casing, while the same code
may be used in another building.

**Test status:** Not exercised by this harness, by explicit scope decision.
Do not report duplicate-code rejection as integration-tested.

### Nonexistent building

A direct nonexistent-building scenario is not included. The service requires
an administrator assignment before checking building existence, while the
database foreign key prevents a normal assignment to a nonexistent building.
Do not add an artificial fixture that bypasses these integrity rules.

## 5. Execution record

**Latest reported execution:** 2026-12-10  
**Environment:** Backend container, working directory `/workspace/backend/BlueSky.Api`  
**Build:** PASS — API and AssetRegistrationServiceCheck projects built successfully.  
**Run command:**

```bash
dotnet run --project ../../tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj
```

**Reported result:** 8 passed, 0 failed.

| Test ID | Scenario | Latest result |
|---|---|---|
| AST-SVC-001 | Valid registration by active building administrator | PASS |
| AST-SVC-002 | No active administrator assignment | PASS |
| AST-SVC-003 | Invalid asset fields | PASS |
| AST-SVC-004 | Expired administrator assignment | PASS |
| AST-SVC-005 | Future administrator assignment | PASS |
| AST-SVC-006 | Assignment belongs to another building | PASS |
| AST-SVC-007 | ParkingSpace registration | PASS |
| AST-SVC-008 | StorageUnit registration | PASS |

**Execution output supplied:**

```text
ASSET REGISTRATION SERVICE TEST SUMMARY
AST-SVC-001    PASS
AST-SVC-002    PASS
AST-SVC-003    PASS
AST-SVC-004    PASS
AST-SVC-005    PASS
AST-SVC-006    PASS
AST-SVC-007    PASS
AST-SVC-008    PASS
TOTAL: 8/8 PASS; 0/8 FAIL
```

The user supplied successful build output and the complete eight-scenario
summary. The database name and source commit used for this execution were not
included in the supplied output, so they are intentionally not inferred.

**Historical executions:** Earlier runs reported 2/2 and 6/6 PASS. The latest
eight-scenario run supersedes those results.

## 6. Coverage boundaries

This suite covers the application service's asset registration path and the
listed PostgreSQL persistence/authorization effects. It does not cover:

- Database constraint enforcement for direct invalid writes and building-delete restriction (not yet covered by this service harness).
- Duplicate asset code rejection at runtime (intentionally excluded).
- Database connectivity failures or general persistence failures.
- HTTP endpoint behavior, authentication middleware, or API authorization.
- Asset retrieval, update, deletion, or contract assignment operations.
- Concurrency stress behavior for simultaneous registrations.

Do not infer coverage of those operations from these service tests.


## 7. Change log

| Date | Change |
|---|---|
| 2026-12-10 | Added AST-SVC-007 and AST-SVC-008 for ParkingSpace and StorageUnit registration; both passed in the latest run |
