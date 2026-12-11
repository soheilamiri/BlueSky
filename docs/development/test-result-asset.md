# Asset update and lifecycle test result

**Suite:** Asset update service and status-history database integrity  
**Result:** **14/14 PASS — 0 failures**  
**Execution date:** 2026-12-12  
**Canonical test inventory:** [Asset Registry Test Catalogue](./asset-detail-api-tests.md)

This report is the detailed execution record for the asset update/lifecycle test suite. It records the successful run and the three earlier runner-startup blockers. The catalogue above remains the index for asset test definitions and coverage status.

---

## 1. Successful execution

| Field | Recorded value |
|---|---|
| Result | **PASS — 14/14 scenarios passed; 0 failed** |
| Runner start | 2026-12-12 00:45:03 (+03:30) |
| Runner completion | 2026-12-12 00:45:16 (+03:30) |
| Remote exit code | **0** |
| Git branch | **feature/mvp1-database-foundation** |
| Tested source commit | **60b4a7f99fdbd24832a623445a7b70307e6b4253** |
| Database | **bluesky** |
| .NET SDK | **10.0.404** |
| Backend container | **bluesky_backend** |
| PostgreSQL container | **bluesky_postgres** |
| Runner | **tools/asset/runner-asset-update-service-integrity.ps1** |
| Harness | **tools/AssetUpdateServiceCheck/AssetUpdateServiceCheck.csproj** |
| Evidence log | **tools/asset/results/runner-asset-update-service-integrity-20261212-004503.log** |
| Original Windows evidence path | **C:\Users\Soheil\BlueSky\tools\asset\results\runner-asset-update-service-integrity-20261212-004503.log** |

The runner confirmed that both Docker containers were running, verified the branch and source commit from the Docker /workspace bind-mount source, confirmed the database and .NET SDK inside the backend container, and emitted the test-start marker. It then reported all fourteen expected scenario IDs and the final summary:

~~~text
TOTAL: 14/14 PASS; 0/14 FAIL
~~~

The .log evidence file was written to the user's Windows working copy. It was not uploaded to the repository; this tracked report preserves the run metadata and results.

## 2. Scenario results

### 2.1 Asset update service

| Test ID | Scenario | Verified behavior | Result |
|---|---|---|---|
| AST-UPD-SVC-001 | Active administrator updates mutable asset fields and normalized asset code | Trimming and field updates; CreatedAt preserved; UpdatedAt advanced; normalized code uppercased; status-history event records the old/new status and acting administrator | PASS |
| AST-UPD-SVC-002 | Lifecycle management accepts each approved asset status | Active, UnderMaintenance, Inactive, and Retired accepted; only actual status changes create history events; unchanged Active value creates no event | PASS |
| AST-UPD-SVC-003 | Invalid status is rejected without changing the asset | Returns invalid_asset_status; persisted status remains unchanged | PASS |
| AST-UPD-SVC-004 | Invalid asset code is rejected | Returns invalid_asset_code | PASS |
| AST-UPD-SVC-005 | Blank asset name is rejected | Returns invalid_asset_name | PASS |
| AST-UPD-SVC-006 | Unsupported asset type is rejected | Returns invalid_asset_type | PASS |
| AST-UPD-SVC-007 | Unsupported category is rejected | Returns invalid_asset_category | PASS |
| AST-UPD-SVC-008 | User without an active Building Administrator assignment is forbidden | Returns forbidden; asset remains unchanged | PASS |
| AST-UPD-SVC-009 | Cross-building asset ID is not disclosed | Returns asset_not_found for an asset belonging to another building | PASS |
| AST-UPD-SVC-010 | Nonexistent building is not found | Returns building_not_found | PASS |
| AST-UPD-SVC-011 | Duplicate normalized asset code is rejected | Returns duplicate_asset_code; original asset code remains unchanged | PASS |
| AST-UPD-SVC-012 | Asset type cannot change after assignment history exists | Returns asset_type_in_use; assignment history is preserved | PASS |

### 2.2 Asset status-history database integrity

| Test ID | Scenario | Verified behavior | Result |
|---|---|---|---|
| AST-UPD-DB-001 | Asset status history rejects updates | PostgreSQL append-only trigger rejects UPDATE with SQLSTATE 55000 | PASS |
| AST-UPD-DB-002 | Asset status history rejects deletes | PostgreSQL append-only trigger rejects DELETE with SQLSTATE 55000 | PASS |

### 2.3 Totals

| Metric | Count |
|---|---:|
| Scenarios defined | 14 |
| Scenarios executed | 14 |
| Passed | 14 |
| Failed | 0 |
| Skipped | 0 |
| Blocked after test startup | 0 |

## 3. Earlier startup attempts

The first three attempts occurred before the test harness started. They are infrastructure/runner troubleshooting history, not failed test scenarios.

| Attempt | Start time (+03:30) | Result | Remote exit | Scenarios | Recorded diagnosis |
|---|---|---|---:|---:|---|
| 1 | 2026-12-12 00:16:52 | BLOCKED | 2 | 0/14 | The test-start marker was not received. The output did not identify which preflight stage stopped execution. |
| 2 | 2026-12-12 00:25:50 | BLOCKED | 30 | 0/14 | Docker inspection emitted __DOCKER_INSPECT_ERROR__=true; no container command or test harness started. The recorded output did not establish the underlying Docker/remote-shell cause. |
| 3 | 2026-12-12 00:31:25 | BLOCKED | 2 | 0/14 | Nested SSH/shell quoting caused: bash -c: line 44: syntax error: unexpected end of file from if command on line 37. |
| 4 | 2026-12-12 00:45:03 | **PASS** | **0** | **14/14** | Direct SSH commands, separate Docker inspections, host-side bind-mount Git verification, and Base64-to-stdin docker exec completed successfully. |

The successful fourth attempt used the refactored runner committed in 84104859d2c9a7833dc79e9477c5058548e43ba0. Earlier runner iterations added diagnostics and Base64 transport but still had shell-parsing problems. The working pattern was based on tools/asset/runner-asset-listing-api.ps1.

## 4. Test isolation and scope

Each harness scenario creates its fixtures inside a database transaction and rolls the transaction back. The suite does not intentionally leave permanent test buildings, users, assets, assignments, or status-history rows.

This is a **service integration and database integrity** result. It does not establish that the HTTP PUT /api/v1/buildings/{buildingId}/assets/{assetId} route has passed an HTTP-level test. The route is separately mapped for the Development environment and must be tested through the API runner or an HTTP integration suite.

The database harness executes two append-only checks: UPDATE and DELETE are rejected. It does not execute a separate TRUNCATE scenario, even though the migration also defines a database trigger to reject truncation.

The accepted asset lifecycle values remain Active, UnderMaintenance, Inactive, and Retired. This test result does not approve an additional transition graph or a terminal-state policy for Retired.

## 5. Re-run

Run from the repository root in PowerShell 7 against the configured development environment:

~~~powershell
.\tools\asset\runner-asset-update-service-integrity.ps1
~~~

The relocated runner writes its output under tools/asset/results/. The runner validates the remote branch, backend and PostgreSQL containers, database name, required DB_* environment variables, and .NET availability before launching the harness.

**Status interpretation:** this report records the successful execution at source commit 60b4a7f99fdbd24832a623445a7b70307e6b4253. It does not claim that the current working tree or the HTTP endpoint has been rerun after subsequent documentation and runner-maintenance commits.
