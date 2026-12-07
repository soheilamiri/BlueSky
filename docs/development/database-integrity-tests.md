# BlueSky — Database Integrity Test Record

**Version:** 1.0  
**Status:** First remote execution completed; harness correction pending rerun  
**Branch:** \`feature/mvp1-database-foundation\`  
**Environment:** Existing local development PostgreSQL database  
**Test runner:** \`tools/DatabaseIntegrityTests/Run-DatabaseIntegrityTests.ps1\`  
**Execution harness:** \`tools/DatabaseIntegrityCheck/\`  
**Last updated:** 2026-12-07

## 1. Purpose

This document is the living execution record for PostgreSQL database-integrity tests. It follows the permanent-ID, repeatable-execution, and evidence-recording conventions used by the Building Creation API test record.

The suite checks that PostgreSQL preserves valid relationships and data under invalid writes, transaction failures, duplicate requests, and concurrent operations.

**Important:** Creating this catalogue and runner does not mean the tests have passed. Every case starts as **NOT TESTED** until the user runs the script and supplies the actual output. Never convert a planned or compiled test into PASS without execution evidence.

## 2. Scope and safety model

The first execution will use the current local development database, as requested. A separate development/test environment is planned for MVP2 and is recorded as \`MVP2-04\` in \`docs/product-roadmap.md\`.

The current-database test strategy is deliberately conservative:

- Every test uses a unique run token in its test data.
- Tests that can be contained in a transaction roll back their changes.
- The concurrency test creates one uniquely named address outside a shared transaction, verifies the result, and deletes only that exact test address in a cleanup block.
- The test runner asks the operator to type the database name reported by the backend container before executing.
- No test truncates tables, resets sequences, deletes existing buildings/users, or runs migrations.
- A cleanup failure is a test failure and must be investigated; do not rerun blindly if test data may remain.

The confirmation prompt is a safeguard, not a substitute for checking that the selected database is the intended local development database. Do not point this runner at staging or production.

## 3. Test execution

### Prerequisites

1. Docker Compose PostgreSQL and backend containers are running.
2. The backend container is named \`bluesky_backend\`.
3. The backend container has the database environment variables \`DB_HOST\`, \`DB_PORT\`, \`DB_NAME\`, \`DB_USER\`, and \`DB_PASSWORD\`.
4. The repository is pulled to the latest \`feature/mvp1-database-foundation\` branch.

### Run from Windows PowerShell at the repository root

The PowerShell client runs on Windows and uses Windows OpenSSH to connect to the WSL Ubuntu Docker host. Docker commands and the .NET harness execute remotely on Ubuntu; test output and the log are returned to Windows. Docker Desktop, PowerShell inside WSL, and direct PostgreSQL access from Windows are not required.

Prerequisites:
- Windows OpenSSH Client is installed and `ssh.exe` is available in PATH.
- Windows can connect to the Ubuntu host using SSH.
- The SSH account can run Docker commands without interactive `sudo` (for example, through membership in the `docker` group).
- The backend container is running and the repository is mounted at `/workspace` inside it.

Run:

```powershell
.\tools\DatabaseIntegrityTests\Run-DatabaseIntegrityTests.ps1
```

The default SSH target is `sysadmin@172.27.98.92`. Override it when needed:

```powershell
.\tools\DatabaseIntegrityTests\Run-DatabaseIntegrityTests.ps1 -SshHost "172.27.98.92" -SshUser "sysadmin" -SshPort 22
```

The script:
1. Connects to WSL using Windows OpenSSH.
2. Verifies that the remote Docker Engine is reachable and the backend container is running.
3. Reads `DB_NAME` and verifies that the required database environment variables exist without printing credentials.
4. Requires the operator to type the exact database name.
5. Runs the .NET integration harness inside the remote backend container.
6. Validates that exactly the seven expected test IDs each appear once and each reports PASS.
7. Saves the test output and connection metadata beside the PowerShell runner: `tools/DatabaseIntegrityTests/database-integrity-<timestamp>.log`.
8. Returns a non-zero error if SSH, Docker, the harness, or result validation fails.

To target a differently named backend container:

```powershell
.\tools\DatabaseIntegrityTests\Run-DatabaseIntegrityTests.ps1 -ContainerName "your-container-name"
```

Do not pass a database password on the command line. The harness reads the existing container environment variables on Ubuntu. The script intentionally does not use `sudo` or expose an unauthenticated Docker TCP endpoint.

## 4. Permanent test catalogue

Test IDs are permanent. Do not reuse, renumber, or silently change their meaning. Add new tests with new IDs and add them to both the PowerShell catalogue and this document.

| Test ID | Description | Main assertion | Initial status |
|---|---|---|---|
| DB-TXN-001 | Transaction rollback after a later building write fails | Address inserted inside the transaction is absent after rollback | NOT TESTED |
| DB-FK-001 | Reject nonexistent physical-address reference | PostgreSQL raises the expected foreign-key violation | NOT TESTED |
| DB-UNI-001 | Reject duplicate building plate at one address | \`uq_buildings_address_plate\` rejects the duplicate | NOT TESTED |
| DB-ADDR-001 | Normalize equivalent physical addresses | Case/space/NULL variants resolve to one ID and one row | NOT TESTED |
| DB-CON-001 | Resolve concurrent equivalent address requests | Eight concurrent requests return one ID and leave one row | NOT TESTED |
| DB-CHK-001 | Enforce country-code CHECK constraint | Invalid country-code format is rejected by the named CHECK constraint | NOT TESTED |
| DB-DEL-001 | Restrict deletion of a referenced physical address | PostgreSQL rejects deleting an address referenced by a building | NOT TESTED |

### DB-TXN-001 — Transaction rollback

**Implementation detail:** The harness starts a PostgreSQL transaction, resolves/inserts a uniquely named address through the production \`PhysicalAddressResolver\`, then deliberately attempts a building insert that violates \`ck_buildings_status\`. It rolls the transaction back and verifies from a separate connection that the address row does not exist.

**What this proves:** The resolver's raw SQL insert enlists in the active EF Core transaction, and a later database failure followed by rollback removes the earlier address write.

**Limitation:** This is a focused database transaction test. It does not inject a failure into \`BuildingCreationService\` itself. No artificial failure hook is added to production code.

### DB-FK-001 — Foreign-key integrity

Attempts to insert a building with a randomly generated, nonexistent \`physical_address_id\`. The expected constraint is \`fk_buildings_physical_address\`. The transaction is rolled back.

### DB-UNI-001 — Uniqueness integrity

Within one transaction, inserts a unique test address and one building, then attempts a second building with the same address and plate. The expected constraint is \`uq_buildings_address_plate\`. The transaction is rolled back.

### DB-ADDR-001 — Address normalization

Uses \`PhysicalAddressResolver\` twice with the same logical address but differences in letter case, surrounding spaces, and optional NULL/empty values. Both calls must return the same UUID, and exactly one row must exist inside the transaction. The transaction is rolled back.

### DB-CON-001 — Concurrency integrity

Runs eight independent resolver calls concurrently, varying only case and optional empty/NULL values. All eight must return the same UUID, and exactly one matching database row must exist. The uniquely tagged row is deleted by the harness in a \`finally\` cleanup block.

### DB-CHK-001 — CHECK-constraint integrity

Attempts to insert a physical address with country code \`F1\`. PostgreSQL must reject it through \`ck_physical_addresses_country_code\`. The transaction is rolled back.

### DB-DEL-001 — Delete restriction

Creates a unique test address and a building referencing it inside a transaction, then attempts to delete the referenced address. PostgreSQL must reject the delete through \`fk_buildings_physical_address\`. The transaction is rolled back.

## 5. Execution record

### Initial execution

| Field | Result |
|---|---|
| Execution date | Not run |
| Database | Current local development database — exact name to be captured by runner |
| Runner | \`Run-DatabaseIntegrityTests.ps1\` |
| Total | 0/7 executed |
| PASS | 0 |
| FAIL | 0 |
| NOT TESTED | 7 |
| Evidence | Awaiting first PowerShell output and log |

No test has been executed by creating these files. Do not infer success from code review or compilation.

### Per-run evidence template

Append a new dated section after each execution. Preserve previous results rather than overwriting them.

\`\`\`text
Execution date/time:
Git commit:
Database name:
Runner exit code:
Total: __/7 PASS; __/7 FAIL

DB-TXN-001: PASS / FAIL
Actual output:
Database evidence:
Cleanup:

DB-FK-001: PASS / FAIL
Actual output:
Database evidence:
Cleanup:

DB-UNI-001: PASS / FAIL
Actual output:
Database evidence:
Cleanup:

DB-ADDR-001: PASS / FAIL
Actual output:
Database evidence:
Cleanup:

DB-CON-001: PASS / FAIL
Actual output:
Database evidence:
Cleanup:

DB-CHK-001: PASS / FAIL
Actual output:
Database evidence:
Cleanup:

DB-DEL-001: PASS / FAIL
Actual output:
Database evidence:
Cleanup:

Unresolved issues:
Follow-up commit:
\`\`\`

## 6. Result interpretation

- **PASS:** The operation produced the expected database result, and any required cleanup completed.
- **FAIL:** The database accepted invalid data, rejected valid data, produced an unexpected result, or cleanup failed.
- **UNRESOLVED:** Execution was incomplete or evidence was insufficient to determine the outcome.
- **NOT TESTED:** The case has not been executed.

A runner/build/connection failure is not a PASS. Record the affected cases as UNRESOLVED or NOT TESTED and include the actual error.

## 7. Known limitations and follow-up work

- The suite covers the seven listed database-integrity behaviors; it is not a complete database security, backup/restore, performance, or migration test suite.
- DB-TXN-001 verifies transaction enlistment and rollback at the database/service-component boundary; a separate service-level fault-injection test may be added later without introducing production failure hooks.
- The first run must verify the container's actual database name and confirm that it is the local development database.
- A separate isolated development/test environment is planned for MVP2 under roadmap item MVP2-04.
- Authorization, cross-building isolation, Platform Administrator permissions, and Platform Administrator transfer are separate API/security test areas, not part of these seven database cases.

## 8. Change log

| Date | Change |
|---|---|
| 2026-12-07 | Created seven permanent database-integrity test IDs, .NET execution harness, initial PowerShell runner, and NOT TESTED record |
| 2026-12-07 | Changed the PowerShell runner to a Windows SSH client for remote Docker execution on WSL Ubuntu; added result-ID validation and Windows-side logging |\n| 2026-12-07 | Recorded first remote execution: 6/7 PASS; corrected DB-DEL-001 expected SQLSTATE from 23503 to PostgreSQL RESTRICT code 23001; changed logs to the runner directory |
