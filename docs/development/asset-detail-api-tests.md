# BlueSky — Asset Detail API Tests

**Status:** Test runner added; runtime execution pending  
**Branch:** `feature/mvp1-database-foundation`  
**Module:** Asset Registry  
**Endpoint:** `GET /api/v1/buildings/{buildingId}/assets/{assetId}`  
**Runner:** `tools/asset/runner-asset-detail-api.ps1`

## 1. Purpose

Verify that a currently authorized Building Administrator can retrieve one asset
within the requested building, and that the endpoint does not expose assets
belonging to other buildings.

The endpoint is currently mapped only in the Development environment. It uses
`X-Development-Acting-User-Id` for controlled test identity selection. This
header is not production authentication and must not be used as such.

## 2. Run

From the repository root in PowerShell 7:

```powershell
.\tools\asset\runner-asset-detail-api.ps1
```

The runner uses the repository's configured SSH access and defaults. It:

- Verifies the API and PostgreSQL containers are running.
- Verifies the remote checkout is on `feature/mvp1-database-foundation`.
- Verifies the connected database is `bluesky`.
- Discovers a building, an active Building Administrator, and an asset using a
  read-only PostgreSQL transaction.
- Opens an SSH tunnel to the API and checks `/health/live`.
- Executes HTTP GET requests only.
- Writes a timestamped log under `tools/asset/results/`.
- Closes the SSH tunnel when the run finishes.

The runner does not create, update, or delete database records.

## 3. Scenarios

| Test ID | Scenario | Expected result |
|---|---|---|
| AST-API-DETAIL-001 | Active Building Administrator retrieves an asset in the requested building; all fields and timestamps are compared with PostgreSQL | HTTP 200 and exact record match |
| AST-API-AUTH-DETAIL-001 | Missing acting-user header | HTTP 401 |
| AST-API-AUTH-DETAIL-002 | Malformed acting-user header | HTTP 401 |
| AST-API-DETAIL-002 | User without an active Building Administrator assignment for the requested building | HTTP 403, `forbidden` |
| AST-API-DETAIL-003 | Unknown asset ID | HTTP 404, `asset_not_found` |
| AST-API-DETAIL-004 | Asset ID belonging to another building | HTTP 404, `asset_not_found`; optional when another-building asset fixture exists |

## 4. Authorization and data-isolation behavior

The service verifies that the requested building exists, then checks the
acting user's currently effective Building Administrator assignment. The
assignment row is held with a shared lock for the duration of the read
transaction.

The asset query includes both `assetId` and `buildingId`. An asset belonging
to a different building is therefore returned as `asset_not_found`, rather
than disclosing that the identifier exists elsewhere.

## 5. Evidence

No runtime execution result has been recorded in this document yet. Record the
actual execution date, remote source commit, executed/skipped scenarios, final
summary, and evidence-log path after running the PowerShell script.

A source change or a successful build alone is not a passing API test.
