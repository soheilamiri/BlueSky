# Asset Registration Service Integration Checks

## Purpose

This executable runs integration checks against a PostgreSQL database for
`AssetRegistrationService.RegisterAsync`. It verifies the service behavior and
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

**What this scenario does not prove:** It does not test duplicate codes,
unauthorized users, invalid request values, or missing buildings.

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

**What this scenario does not prove:** It tests the absence of an assignment.
It does not independently test an expired assignment, a future-dated
assignment, or an assignment belonging to a different building.

## Implemented behavior not yet covered by an integration scenario

### Duplicate asset code rejection

**Implementation status:** Implemented in `AssetRegistrationService.RegisterAsync`.
**Integration-test status:** Not yet verified by this executable.

The service relies on the database unique constraint
`uq_assets_building_normalized_asset_code` and catches the corresponding
PostgreSQL unique-violation error. When that specific constraint is violated,
the service returns:

- Error code: `duplicate_asset_code`.
- Message: `This AssetCode is already used in the building.`.

The database uniqueness key is `(building_id, normalized_asset_code)`.
The service normalizes the asset code to uppercase before persistence.
Consequently, duplicate codes are rejected within the same building even when
their letter casing differs. The same code may be used in a different building.

This behavior is documented from the current service and migration
implementation; it has **not** been exercised by AST-SVC-001 or AST-SVC-002.
Do not report duplicate-code rejection as integration-tested until a dedicated
runtime scenario has been executed.

## Current verified status

The following results were observed after running the executable against the
configured PostgreSQL database:

| Test ID | Scenario | Result |
|---|---|---|
| AST-SVC-001 | Active administrator registers and persists a valid asset | PASS |
| AST-SVC-002 | User without an active administrator assignment is forbidden | PASS |

**Last reported run:** 2/2 passed; 0 failed.

This status records the reported run, not a guarantee about future executions.
Run the checks again after relevant code, schema, or configuration changes.

## Current coverage boundary

The current executable covers the successful registration path and denial
when no active administrator assignment exists. Duplicate asset code rejection
is implemented and documented above, but is not covered by an executed
integration scenario. The executable also does not yet cover:

- Invalid asset code, name, type, category, or status.
- A nonexistent building.
- Expired, future-dated, or wrong-building administrator assignments.
- Database connectivity failures and other persistence errors.

Add each additional scenario as a separate test ID and document its fixture,
action, and persisted-state assertions here.
