# BlueSky Product Test Roadmap

**Version:** 1.0  
**Status:** Approved roadmap; unified orchestration not implemented yet  
**Branch:** `feature/mvp1-database-foundation`  
**Product:** BlueSky  
**Scope:** Backend automated testing and Windows PowerShell orchestration  
**Last updated:** 2026-12-10
<img width="1035" height="657" alt="image" src="https://github.com/user-attachments/assets/7d94e3c9-0dee-41bd-a2b5-a7ba72619993" />

## 1. Purpose

This document records the agreed direction for executing BlueSky backend tests through one Windows PowerShell entry point.

The objective is to let a developer run all currently implemented backend test suites from the Windows workstation without manually entering the backend container or remembering individual commands.

This roadmap complements [backend-testing-framework.md](backend-testing-framework.md). The framework document defines test layers, safety rules, scenario evidence, and naming conventions. This roadmap defines how the product's separate test suites will be organized, orchestrated, reported, and brought into the unified run.

## 2. Agreement

The following decisions are approved:

1. Provide one PowerShell entry point for the complete backend test run.
2. Keep test suites separated by module and test layer. The orchestrator coordinates suites; it does not merge their test logic into one executable.
3. Build the required backend and test projects once per full run where practical, then execute each registered suite independently.
4. Execute the tests remotely through the existing Windows SSH and Docker workflow, so the developer does not need to enter the backend container manually.
5. Continue running independent suites after a suite fails, unless a prerequisite failure makes further execution unsafe.
6. Produce both per-suite results and one consolidated summary.
7. Return exit code `0` only when every required suite selected for that run has a verifiable successful result. Return non-zero for failures, invalid output, or blocked required suites.
8. Never report a test as PASS merely because its project builds. PASS requires successful execution and verifiable test output.
9. Keep database tests isolated from production, staging, and the developer's persistent database. Use only an explicitly approved test/development database or disposable PostgreSQL environment.
10. Implement and verify the runner incrementally; each step must be tested before adding the next capability.

## 3. Target execution model

### 3.1 Canonical runner filename

Every executable suite runner follows this exact filename pattern:

`runner-<module>[-<submodule>]-<layer>-<testtype>.ps1`

The three dimensions are independent. The optional `<submodule>` segment identifies a distinct workflow within a module when multiple runners would otherwise have the same module, layer, and test type.

- **Module:** the product capability being tested.
- **Layer:** the technical or architectural surface under test.
- **Test type:** the purpose or quality attribute being verified.

Use lowercase kebab-case slugs in filenames. Do not include braces, spaces, or explanatory words in the actual filename.

Examples:

| Module | Layer | Test type | Canonical filename |
|---|---|---|---|
| Contract creation | service | user | `runner-contract-creation-service-user.ps1` |
| Contract history | service | user | `runner-contract-history-service-user.ps1` |
| Contract renewal | service | user | `runner-contract-renewal-service-user.ps1` |
| Contract | db | integrity | `runner-contract-db-integrity.ps1` |
| Contract | api | security | `runner-contract-api-security.ps1` |
| Notification | backend | stress | `runner-notification-backend-stress.ps1` |
| File management | front | user | `runner-filemanagement-front-user.ps1` |
| Building API | api | user | `runner-building-api-user.ps1` |
| Building database | db | integrity | `runner-building-db-integrity.ps1` |
| Contract service regression | service | regression | `runner-contract-service-regression.ps1` |
| Asset | service | integrity | `runner-asset-service-integrity.ps1` |
| Building API | api | user | `runner-building-api-user.ps1` |
| Building database | db | integrity | `runner-building-db-integrity.ps1` |
| Contract service regression | service | regression | `runner-contract-service-regression.ps1` |

### 3.2 Approved naming dimensions

**Module slugs**

Use the established product module names. Initial examples include:

- `contract`
- `notification`
- `filemanagement`
- `asset`
- `building`

Add a module slug only when the corresponding module exists in the product scope. Keep the slug stable after it is used in committed runner names and logs.

**Layer slugs**

| Slug | Scope |
|---|---|
| `build` | Compilation, restore, packaging and build configuration |
| `env` | Runtime prerequisites, container readiness, configuration and deployment environment |
| `api` | HTTP endpoints, request/response contracts, routing and API middleware |
| `db` | PostgreSQL schema, SQL migrations, constraints, indexes, transactions and persistence integrity |
| `front` | Frontend/UI behavior and client-side integration |
| `backend` | Backend host, cross-service integration, dependency injection and backend runtime behavior |
| `service` | Application/domain service methods, business rules, authorization decisions and service-level workflows |

Keep `backend` and `service` distinct: a service suite tests a specific application service contract; a backend suite tests broader backend composition or runtime behavior.

**Test-type slugs**

Initial approved examples:

- `user` — user-facing functional workflows and expected user outcomes.
- `integrity` — data consistency, invariants, constraints and state correctness.
- `security` — authentication, authorization, access boundaries and security controls.
- `stress` — behavior under sustained or high-volume load.

`regression` is also approved for repeatable automated regression suites. Additional types such as `performance`, `recovery`, or `compatibility` may be introduced when a concrete test need exists. Do not create empty placeholder scripts.

### 3.3 Product-level orchestrator

The single entry point for the complete product test run is:

```powershell
.\tools\runner-all.ps1
```

It discovers or explicitly registers the available module-layer-testtype runners and executes the selected set. It does not replace the individual runners.

Examples of selective execution:

```powershell
.\tools\runner-all.ps1
.\tools\runner-all.ps1 -Module contract
.\tools\runner-all.ps1 -Module asset -Layer service
.\tools\runner-all.ps1 -Module contract -Layer db -TestType integrity
.\tools\runner-all.ps1 -Module notification -TestType stress
```

These parameter names define the target interface; they are not implemented yet. The orchestrator must support filtering by any of the three dimensions and an all-suites default.

### 3.4 Orchestration flow

```text
Windows PowerShell
  |
  v
tools/runner-all.ps1
  |
  +-- Validate local tools and requested filters
  |
  +-- Connect to Ubuntu host over SSH
  |
  +-- Verify Docker and backend container
  |
  +-- Verify repository branch, commit and required SDKs
  |
  +-- Resolve registered runner scripts
  |
  +-- Check suite-specific prerequisites
  |
  +-- Execute each matching runner independently
  |     +-- runner-<module>-build-<testtype>.ps1
  |     +-- runner-<module>-env-<testtype>.ps1
  |     +-- runner-<module>-api-<testtype>.ps1
  |     +-- runner-<module>-db-<testtype>.ps1
  |     +-- runner-<module>-front-<testtype>.ps1
  |     +-- runner-<module>-backend-<testtype>.ps1
  |     +-- runner-<module>-service-<testtype>.ps1
  |
  +-- Collect per-runner output and exit codes
  |
  +-- Write timestamped logs and consolidated report
  |
  v
Final PASS / FAIL / BLOCKED / INVALID summary
```

The orchestrator must invoke the matching runner scripts. It must not duplicate suite-specific setup, fixture logic, assertions, or database cleanup. Independent runners should continue after another runner fails unless a prerequisite failure makes further execution unsafe.

### 3.5 Compatibility with existing scripts

Existing scripts such as `tools/ContractTests/test-contract-backend.ps1` are legacy names and must not be renamed or removed until their behavior, callers, and logs have been inspected.

When migrating a legacy runner:
1. Preserve its independently executable behavior.
2. Introduce the canonical runner filename as a thin wrapper or a controlled migration.
3. Verify identical prerequisites, test execution, exit behavior, and log evidence.
4. Update callers and documentation.
5. Retire the legacy filename only after its references are removed and the replacement has passed verification.

## 4. Test structure and naming

All new runner scripts follow the canonical identity defined in Section 3:

`runner-<module>[-<submodule>]-<layer>-<testtype>.ps1`

Examples:

| Module | Layer | Test type | Runner |
|---|---|---|---|
| Contract creation | service | user | `runner-contract-creation-service-user.ps1` |
| Contract history | service | user | `runner-contract-history-service-user.ps1` |
| Contract renewal | service | user | `runner-contract-renewal-service-user.ps1` |
| Contract | db | integrity | `runner-contract-db-integrity.ps1` |
| Contract | api | security | `runner-contract-api-security.ps1` |
| Asset | service | integrity | `runner-asset-service-integrity.ps1` |
| Notification | backend | stress | `runner-notification-backend-stress.ps1` |
| File management | front | user | `runner-filemanagement-front-user.ps1` |

The runner identity must be used consistently in the filename, console heading, log prefix, and report. Permanent scenario IDs remain independent of runner filenames; for example, asset service registration scenarios retain `AST-SVC-xxx`.

Legacy scripts keep their existing names until individually migrated and verified. Do not treat legacy filenames as the naming standard for new runners.

## 5. Current inventory and baseline

This inventory reflects the known repository state when this roadmap was written. It is not a claim that every planned suite already exists or is included in a unified run.

| Suite | Current state | Next action |
|---|---|---|
| Asset registration service harness | Implemented; AST-SVC-001 through AST-SVC-008 reported PASS (8/8) | Add it to the remote PowerShell execution workflow and preserve its scenario output |
| Asset listing service harness | Implemented at `tools/AssetListingServiceCheck/`; AST-LIST-001 through AST-LIST-006 defined; execution not yet verified | Run the harness against the approved development/test database, review all six results, then integrate it into the remote PowerShell execution workflow |
| Contract backend PowerShell runner | Existing runner: `tools/ContractTests/test-contract-backend.ps1` | Inspect and integrate as a delegated suite; preserve its current behavior and logs |
| Backend xUnit project | Scaffold and test support documented in `backend-testing-framework.md` | Verify restore and execution through the remote workflow; expand product tests |
| Asset SQL/database integrity tests | Not yet established as a complete executable suite | Define scenarios and a dedicated harness; do not include unimplemented tests as PASS |
| Asset API tests | Blocked by the relevant asset API endpoints/authentication implementation | Implement API functionality first, then add HTTP tests |
| Contract SQL/API suites | Names and scenario conventions documented; executable status must be verified individually | Inventory existing harnesses and add only missing runners |
| Other module suites | To be inventoried | Register each module/layer suite when it becomes executable |

### Asset registration baseline

The user reported the following successful execution in the backend container:

- Build: PASS.
- AST-SVC-001 through AST-SVC-008: PASS.
- Total: 8/8 PASS; 0/8 FAIL.

The scenarios cover valid general asset registration, administrator authorization boundaries, invalid request fields, and successful ParkingSpace and StorageUnit registration.

This baseline is service-level evidence only. It does not prove SQL direct-write constraints, HTTP/API behavior, duplicate-code handling, or contract assignment behavior. See `asset-service-layer-backend-test-creating.md` for the detailed scenario record.

### Asset listing service test harness

The dedicated .NET 10 console harness is located at:

- `tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj`
- `tools/AssetListingServiceCheck/Program.cs`

It references the backend API project and invokes `AssetListingService.ListAsync` directly against PostgreSQL. It is a service-level integration harness, not an HTTP/API test and not yet a PowerShell runner.

The harness defines these scenarios:

| Scenario ID | Behavior under test | Expected result |
|---|---|---|
| AST-LIST-001 | An active Building Administrator lists assets in the assigned building; another building also contains an asset | Only assets from the requested building are returned, ordered by asset code |
| AST-LIST-002 | An active Building Administrator lists a building with no assets | Successful empty collection |
| AST-LIST-003 | A user without an active Building Administrator assignment lists assets | `forbidden` |
| AST-LIST-004 | An administrator assigned to a different building lists the target building's assets | `forbidden` |
| AST-LIST-005 | The requested building does not exist | `building_not_found` |
| AST-LIST-006 | The building ID or acting-user ID is empty | `invalid_request` |

Each database-backed scenario creates its own fixtures inside a database transaction and rolls the transaction back in a `finally` block. The invalid-identifier scenario does not create database fixtures. The harness requires `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, and `DB_PASSWORD` environment variables.

**Execution status: NOT YET VERIFIED.** The harness files have been committed, but no test execution result has been reported. A successful project build alone does not establish that any AST-LIST scenario passed. The next verification is to run:

```bash
dotnet run --project tools/AssetListingServiceCheck/AssetListingServiceCheck.csproj
```

The expected summary format is `TOTAL: 6/6 PASS; 0/6 FAIL`; record the actual output rather than assuming this result. This harness does not currently verify HTTP routing, headers, or HTTP status-code mapping.

## 6. PowerShell orchestrator requirements

The future `tools/runner-all.ps1` and every canonical suite runner must meet these requirements.

### 6.1 Prerequisite validation

- Confirm `ssh.exe` is available on Windows.
- Confirm the SSH host is reachable and the configured account can run Docker commands.
- Confirm the backend container is running and the repository is mounted at the expected path.
- Confirm the intended branch and record the exact commit.
- Confirm the expected .NET SDK is available in the container.
- Check PostgreSQL reachability only for suites that require it.
- Do not print secrets or place database passwords in command-line arguments or logs.

### 6.2 Build and execution

- Build the required API and test projects before running the relevant suites.
- Avoid rebuilding the same project unnecessarily during one full run.
- Execute every independent registered suite even if an earlier suite fails.
- Stop or mark dependent suites BLOCKED when a prerequisite fails or continuing would be unsafe.
- Preserve each suite's raw output and process exit code.
- Validate suite-specific output. A zero process exit code without a verifiable test summary is not a PASS.
- Distinguish build success from test execution success.

### 6.3 Reporting and logs

Create timestamped results on the Windows workstation under:

`tools/BackendTests/results/`

The final report must include:

- Start and completion timestamps.
- SSH target and backend container.
- Repository branch and commit.
- .NET SDK version.
- Build result.
- Each suite identifier and status.
- Passed, failed, skipped, and total test counts where available.
- Process exit code.
- Log path for each suite and the consolidated run.

Do not automatically delete historical logs.

### 6.4 Exit and status semantics

Use the status definitions in `backend-testing-framework.md` and apply them consistently:

- **PASS:** The suite ran, produced verifiable test output, exited successfully, and had zero failed tests.
- **FAIL:** One or more tests failed or the suite process returned a failure exit code.
- **BLOCKED:** A required dependency or environment was unavailable, or safe execution was not possible.
- **INVALID:** The process appeared successful but did not produce a verifiable result summary.
- **PLANNED:** The suite is documented but no executable test suite is available yet.
- **SKIPPED:** A suite was intentionally excluded by the selected filter. It must not be counted as passed.

For `-Suite All`, report planned suites separately from executed suites. Do not claim complete product coverage while required suites remain PLANNED or BLOCKED. The exit code must reflect the selected run's required executable suites and must never turn a failed or invalid suite into success.

## 7. Database and test-data safety

1. Never execute destructive tests against production or staging.
2. Do not silently use the developer's persistent database as a test database.
3. Require an explicitly configured and approved test/development database or disposable PostgreSQL instance.
4. Use unique fixture identifiers and transaction rollback where appropriate.
5. If cleanup fails, stop and report the affected fixture; do not hide the failure.
6. Do not run migrations automatically from the test runner. Schema setup must follow the approved SQL-first migration process.
7. Keep PostgreSQL-specific tests on PostgreSQL; EF Core InMemory is not a substitute for database constraint or transaction testing.
8. Keep credentials out of source control, process arguments, console output, and logs.

## 8. Implementation roadmap

Implementation will proceed in small, verifiable steps.

| Step | Work | Acceptance criteria | Status |
|---|---|---|---|
| 1 | Inventory existing PowerShell scripts, test projects, and harnesses | A verified suite registry maps legacy scripts to module-layer-testtype identities; no existing runner is duplicated | PLANNED |
| 2 | Define a common suite execution contract | Every suite exposes a command, working directory, prerequisites, result parser, and log identity | PLANNED |
| 3 | Add the top-level PowerShell orchestrator | One command validates SSH/container and invokes registered suites | PLANNED |
| 4 | Integrate the existing contract backend runner | Existing runner still works independently and through the orchestrator | PLANNED |
| 5 | Integrate asset registration service tests | AST-SVC-001 through AST-SVC-008 run remotely and results are captured | PLANNED |
| 6 | Add and integrate SQL/database integrity suites | Direct PostgreSQL integrity scenarios run safely and report individually | PLANNED |
| 7 | Integrate the xUnit unit-test project | Discovered test counts and failures are captured accurately | PLANNED |
| 8 | Add API test suites when endpoints and test host are ready | HTTP and authorization scenarios run through a dedicated suite | PLANNED |
| 9 | Validate aggregate behavior | A deliberately failing suite does not prevent independent suites from running; final exit code is non-zero | PLANNED |
| 10 | Verify the complete developer workflow | A clean full run produces per-suite logs, one consolidated report, and a correct exit code | PLANNED |

Do not skip the inventory step. Existing scripts and their output formats must be inspected before choosing how to invoke or parse them.

## 9. Definition of done

The unified test workflow is complete when:

- One documented PowerShell command runs all registered, implemented backend test suites from Windows.
- The developer does not need to manually enter the backend container.
- Existing suite runners remain independently executable.
- Every suite has an explicit identity, prerequisites, execution command, and result validation.
- Independent suites continue after failures where safe.
- Per-suite logs and a consolidated report are retained on Windows.
- The report identifies branch and commit, so results are traceable to source code.
- A failure, invalid summary, or blocked required suite cannot produce an overall PASS.
- Database safety rules are enforced.
- The workflow has been tested with both successful and deliberately failing suite executions.

## 10. Related documents

- `backend-testing-framework.md` — test layers, xUnit setup, safety policy, result semantics, remote execution conventions, and naming.
- `asset-service-layer-backend-test-creating.md` — asset registration service test scenarios and latest reported execution.
- `contract-service-integration-tests.md` — contract service integration test documentation, where applicable.

## 11. Change log

| Date | Change |
|---|---|
| 2026-12-10 | Created roadmap documenting the agreed single-entry-point PowerShell orchestration model, independent suite structure, reporting requirements, safety controls, and incremental implementation plan |
| 2026-12-10 | Refined runner identity, defined approved dimensions, and selected `tools/runner-all.ps1` as the product orchestrator |
| 2026-12-10 | Approved optional submodule segment for distinct workflows and recorded canonical runner inventory |
| 2026-12-11 | Documented the asset listing service integration harness, its six AST-LIST scenarios, transaction-rollback fixture strategy, execution command, and pending verification status |
