# Asset Assignment Service and Database Tests

## Purpose

This catalogue documents the integration checks for Step 4.8. The harness executes the asset-assignment service against PostgreSQL and rolls each scenario back inside its own transaction.

**Current execution status:** 14 scenarios are defined. A dedicated PowerShell runner is available. Runtime execution has not yet been confirmed, so every scenario remains **PENDING** until the runner produces a complete result.

## Test environment

- Backend container: `bluesky_backend`
- PostgreSQL container: `bluesky_postgres`
- Expected database: `bluesky`
- Expected branch: `feature/mvp1-database-foundation`
- Harness: `tools/AssetAssignmentServiceCheck/AssetAssignmentServiceCheck.csproj`
- Runner: `tools/asset/runner-asset-assignment-service-integrity.ps1`
- Evidence directory: `tools/asset/results/`

The runner validates the remote containers, the Git branch behind the backend container's `/workspace` bind mount, the database name, and required database environment variables. It checks that all 14 unique scenario results and exactly one summary are emitted.

## Scenario catalogue

| Test ID | Layer | Expected behavior | Status |
|---|---|---|---|
| AST-ASG-SVC-001 | Service + DB | Active Building Administrator assigns a same-building `ParkingSpace` asset to a contract. | PENDING |
| AST-ASG-SVC-002 | Service + DB | Active Building Administrator assigns a same-building `StorageUnit` asset to a contract. | PENDING |
| AST-ASG-SVC-003 | Service | User without an active Building Administrator assignment is forbidden. | PENDING |
| AST-ASG-SVC-004 | Service | A `General` asset cannot be assigned as parking. | PENDING |
| AST-ASG-SVC-005 | Service | An asset from another building is rejected/not exposed for assignment. | PENDING |
| AST-ASG-SVC-006 | Service + DB | Duplicate open assignment of the same asset to the same contract is rejected. | PENDING |
| AST-ASG-SVC-007 | Service + DB | Closing an assignment preserves its history, and a second close is rejected. | PENDING |
| AST-ASG-SVC-008 | Service + DB | Assignment listing includes parking, storage, and historical periods. | PENDING |
| AST-ASG-SVC-009 | Service + DB | A Scheduled contract accepts an assignment within its future validity period. | PENDING |
| AST-ASG-SVC-010 | Service + DB | An effectively expired contract is rejected even when its stored status is stale. | PENDING |
| AST-ASG-SVC-011 | Service + DB | A revoked contract cannot receive a new asset assignment. | PENDING |
| AST-ASG-DB-001 | Database | The parking assignment table rejects an asset whose type is not `ParkingSpace`. | PENDING |
| AST-ASG-DB-002 | Database | Composite foreign keys reject a cross-building asset reference. | PENDING |
| AST-ASG-DB-003 | Database | Database triggers reject an assignment period outside contract validity. | PENDING |

## Execute

Run from the repository root in PowerShell 7:

```powershell
.\tools\asset\runner-asset-assignment-service-integrity.ps1
```

The runner exits with:

- `0`: all 14 scenarios passed.
- `1`: one or more scenarios failed after harness execution started.
- `2`: execution was blocked before tests started, for example by SSH, container, branch, database, or SDK validation.
- `3`: the harness output was incomplete, duplicated, or otherwise invalid.

After execution, inspect the generated log in `tools/asset/results/`. Record the actual source commit, database, .NET SDK, scenario outcomes, remote exit code, and log path in the test result report. Do not mark Step 4.8 complete based on scenario definitions alone.

## HTTP API coverage

**Runner:** `tools/asset/runner-asset-assignment-api-user.ps1`  
**Current execution status:** 10 HTTP scenarios are implemented; runtime execution is pending. The runner is restricted to a loopback BaseUrl and requires explicit Development and persistent-write confirmations.

The runner requires:

- An active Building Administrator in the target Development API.
- A test contract in the selected building that is Active or Scheduled, plus its exact external Contract ID for confirmation.
- A dedicated `ParkingSpace` asset and a dedicated `StorageUnit` asset in the same building; both asset codes must start with `ASTAPI-` or `TEST-` and must be confirmed exactly.
- No existing open assignment of either selected asset to the selected contract.
- A local SSH tunnel to the Development API if the API is hosted on the remote Docker host.

| Test ID | Expected HTTP behavior | Status |
|---|---|---|
| AST-ASG-API-001 | Missing Development actor header returns 401. | PENDING |
| AST-ASG-API-002 | User without an active Building Administrator assignment receives 403. | PENDING |
| AST-ASG-API-003 | Parking assignment is created with HTTP 201 and a versioned `/api/v1` Location header. | PENDING |
| AST-ASG-API-004 | Duplicate open assignment of the same parking asset to the same contract returns 409. | PENDING |
| AST-ASG-API-005 | Storage assignment is created with HTTP 201 and a versioned `/api/v1` Location header. | PENDING |
| AST-ASG-API-006 | Assignment listing returns both newly created open assignment rows. | PENDING |
| AST-ASG-API-007 | Parking assignment is closed with HTTP 200 and retained as history. | PENDING |
| AST-ASG-API-008 | Storage assignment is closed with HTTP 200 and retained as history. | PENDING |
| AST-ASG-API-009 | Assignment listing returns both closed rows with their inclusive validity dates. | PENDING |
| AST-ASG-API-010 | A second close attempt returns 409. | PENDING |

Create a local SSH tunnel in a separate PowerShell terminal:

```powershell
ssh -N -L 8080:127.0.0.1:8080 sysadmin@172.27.98.92
```

Then run the HTTP suite from the repository root. Replace the sample values with the selected Development fixtures:

```powershell
.\tools\asset\runner-asset-assignment-api-user.ps1 `
  -BaseUrl "http://127.0.0.1:8080" `
  -BuildingId "<building-guid>" `
  -ContractId "<contract-guid>" `
  -ConfirmContractId "<exact-contract-id>" `
  -ActingUserId "<active-building-admin-guid>" `
  -ParkingAssetId "<parking-asset-guid>" `
  -ConfirmParkingAssetCode "<exact-parking-asset-code>" `
  -StorageAssetId "<storage-asset-guid>" `
  -ConfirmStorageAssetCode "<exact-storage-asset-code>" `
  -ConfirmDevelopmentTarget DEVELOPMENT `
  -ConfirmPersistentWrite YES
```

The runner closes any open assignments it created (including unexpected duplicates) and verifies that none remain open for the two test asset IDs in this contract. The closed assignment rows are intentionally retained; the test does not delete history. Review cleanup output and the report under `tools/asset/results/`. Do not mark the HTTP layer PASS until the new 10-case execution log is reviewed.

## Deferred product decision

Migration 007 and the assignment service intentionally do not prevent one physical parking or storage asset from being assigned to different contracts over overlapping periods. The current uniqueness rule only prevents duplicate open assignments for the same asset-contract pair.

Before Step 4.8 can be marked complete, the product owner must either:

1. Approve an asset-wide non-overlap rule and implement/test it in PostgreSQL and the service; or
2. Explicitly approve the current multi-contract overlap behavior as an MVP1 rule and document its operational implications.

This is a business-rule decision, not a test-runner defect.
