# Asset Registration Service Integration Checks

## Purpose

This executable runs integration checks against a PostgreSQL database for
`AssetRegistrationService.RegisterAsync`. It verifies service behavior and
database effects for the scenarios listed below.

These checks are separate from the `BlueSky.Api.Tests` unit-test project because
they require a real PostgreSQL database and exercise EF Core persistence,
database constraints, and authorization queries.

## Prerequisites

- .NET SDK matching the API target framework.
- A reachable PostgreSQL database with the BlueSky MVP1 migrations applied,
  including `006_asset_registry.sql`.
- The database must contain the schema objects used by the check:
  physical addresses, buildings, users, building administrator assignments,
  and assets.
- The following environment variables must be configured:

| Variable | Description |
|---|---|
| `DB_HOST` | PostgreSQL server hostname |
| `DB_PORT` | PostgreSQL server port |
| `DB_NAME` | BlueSky database name |
| `DB_USER` | Database username |
| `DB_PASSWORD` | Database password |

The test creates its own fixture rows inside a database transaction and rolls
that transaction back in a `finally` block. Use a test/development database,
not a production database. The database user needs permission to insert and
read the fixture records and to execute the service's queries.

## Run

From the repository root:

```bash
dotnet build tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj
dotnet run --project tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj
```

From `/workspace/backend/BlueSky.Api`, the equivalent commands are:

```bash
dotnet build ../../tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj
dotnet run --project ../../tools/AssetRegistrationServiceCheck/AssetRegistrationServiceCheck.csproj
```

The executable prints one result per scenario and exits with code `0` when all
scenarios pass, or `1` when one or more scenarios fail.

## Test scenarios

### AST-SVC-001 — Active building administrator registers a valid asset

**Purpose:** Verify the successful registration path for a user with a
currently effective Building Administrator assignment.

**Fixture:**
- Creates a unique physical address and building.
- Creates an active user.
- Creates a Building Administrator assignment whose `effective_from` is in
  the past and whose `effective_to` is open-ended.
- Does not reuse fixture data from another scenario.

**Action:** Calls `RegisterAsync` for the fixture building and administrator
with a valid asset request containing surrounding whitespace and a blank
status.

**Assertions:**
- Registration succeeds.
- The response contains the expected building ID.
- Asset code, name, and description are trimmed.
- Asset type and category are preserved.
- Blank status defaults to `Active`.
- The asset is persisted and belongs to the expected building.
- The normalized asset code is uppercase.
- Exactly one asset exists for the fixture building.
- Response timestamps equal the timestamps read back from PostgreSQL.

### AST-SVC-002 — User without an active building administrator assignment is forbidden

**Purpose:** Verify that asset registration is denied when the acting user
does not have an active Building Administrator assignment for the target
building.

**Fixture:**
- Creates a unique physical address and building.
- Creates an active user.
- Deliberately does not create a Building Administrator assignment for that
  user and building.

**Action:** Calls `RegisterAsync` for the fixture building and user with an
otherwise valid asset request.

**Assertions:**
- Registration does not succeed.
- The result error code is `forbidden`.
- The result contains no asset response.
- No asset row is persisted for the fixture building.

### AST-SVC-003 — Invalid asset fields are rejected

**Purpose:** Verify that invalid request fields are rejected before any asset
row is persisted.

**Fixture:** Creates a unique building and an active user with a currently
effective Building Administrator assignment.

**Actions:** Calls `RegisterAsync` with five separate invalid requests:

| Invalid field | Example | Expected error code |
|---|---|---|
| Asset code | `BAD--CODE` | `invalid_asset_code` |
| Name | Whitespace-only name | `invalid_asset_name` |
| Asset type | `Vehicle` | `invalid_asset_type` |
| Category | `Security` | `invalid_asset_category` |
| Status | `Disposed` | `invalid_asset_status` |

**Assertions for each request:**
- Registration does not succeed.
- The returned error code matches the invalid field.
- No asset response is returned.

After all five requests, the test asserts that no asset row was persisted for
the fixture building.

### AST-SVC-004 — Expired administrator assignment is forbidden

**Purpose:** Verify that an assignment whose `effective_to` is in the past
does not authorize asset registration.

**Fixture:** Creates a unique building and active user with an assignment
whose `effective_from` and `effective_to` are both in the past.

**Action:** Calls `RegisterAsync` with an otherwise valid asset request.

**Assertions:**
- Registration is rejected with error code `forbidden`.
- No asset response is returned.
- No asset row is persisted for the fixture building.

### AST-SVC-005 — Future administrator assignment is forbidden

**Purpose:** Verify that an assignment whose `effective_from` is in the
future does not authorize asset registration.

**Fixture:** Creates a unique building and active user with an assignment
whose `effective_from` is in the future and whose `effective_to` is open-ended.

**Action:** Calls `RegisterAsync` with an otherwise valid asset request.

**Assertions:**
- Registration is rejected with error code `forbidden`.
- No asset response is returned.
- No asset row is persisted for the fixture building.

### AST-SVC-006 — Administrator assigned to another building is forbidden

**Purpose:** Verify that an administrator assignment for one building does
not authorize registration in a different building.

**Fixture:** Creates two unique buildings and one active user. The user receives
a currently effective Building Administrator assignment for the first
building only.

**Action:** Calls `RegisterAsync` for the second building using that user's ID
and an otherwise valid asset request.

**Assertions:**
- Registration is rejected with error code `forbidden`.
- No asset response is returned.
- No asset row is persisted for the second building.

## Implemented behavior not covered by an integration scenario

### Duplicate asset code rejection

**Implementation status:** Implemented in `AssetRegistrationService.RegisterAsync`.
**Integration-test status:** Not exercised by this executable, by explicit
scope decision.

The service relies on the database unique constraint
`uq_assets_building_normalized_asset_code` and catches the corresponding
PostgreSQL unique-violation error. When that specific constraint is violated,
the service returns:

- Error code: `duplicate_asset_code`.
- Message: `This AssetCode is already used in the building.`

The database uniqueness key is `(building_id, normalized_asset_code)`.
The service normalizes the asset code to uppercase before persistence.
Consequently, duplicate codes are rejected within the same building even when
their letter casing differs. The same code may be used in a different building.

This behavior is documented from the current service and migration
implementation; it has not been exercised by AST-SVC-001 through AST-SVC-006.
Do not report duplicate-code rejection as integration-tested.

## Reported execution status

The last user-reported execution before AST-SVC-003 through AST-SVC-006 were
added showed:

| Test ID | Scenario | Last reported result |
|---|---|---|
| AST-SVC-001 | Active administrator registers and persists a valid asset | PASS |
| AST-SVC-002 | User without an active administrator assignment is forbidden | PASS |
| AST-SVC-003 | Invalid asset fields are rejected | Not run after addition |
| AST-SVC-004 | Expired administrator assignment is forbidden | Not run after addition |
| AST-SVC-005 | Future administrator assignment is forbidden | Not run after addition |
| AST-SVC-006 | Administrator assigned to another building is forbidden | Not run after addition |

**Last reported historical result:** 2/2 passed; 0 failed.

The expanded six-scenario executable must be built and run again. Do not
interpret the historical 2/2 result as evidence that the new scenarios pass.

## Current coverage boundary

The expanded executable covers successful registration, missing assignment,
invalid request values, expired and future assignments, and cross-building
authorization. Duplicate asset code rejection is implemented and documented
above but intentionally has no integration scenario.

A nonexistent-building registration case is not listed as a direct service
scenario: under the current authorization flow, a valid administrator
assignment is required before the service checks building existence, and the
database relationship prevents a normal assignment to a nonexistent building.

The executable does not cover:
- Duplicate asset code rejection at runtime.
- Database connectivity failures and other persistence errors.
- HTTP endpoint behavior or API authentication/authorization.
- Asset retrieval or update operations.

Add each additional scenario as a separate test ID and document its fixture,
action, and persisted-state assertions here.
