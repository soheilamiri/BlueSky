# BlueSky Backend — Automated Testing Framework

**Version:** 1.2  
**Status:** xUnit test suites implemented for contract lifecycle/revocation, identity resolution, and contract-expiry notifications; current runtime verification pending  
**Branch:** `feature/mvp1-database-foundation`  
**Target framework:** .NET 10  
**Test framework:** xUnit  
**Last updated:** 2026-12-12

## 1. Purpose

This document defines the standard automated-test structure and tools for the BlueSky backend. It complements, rather than replaces, the existing database-integrity, EF Core integration, and HTTP validation harnesses.

A test is not PASS merely because its source compiles. Record PASS only after the test has actually run and its output has been reviewed.

## 2. Test layers

| Layer | Purpose | Primary tool | Data boundary |
|---|---|---|---|
| Unit | Pure domain rules, date/time calculations, validation and state transitions | xUnit | No database, network or filesystem |
| Service integration | EF Core queries, transaction boundaries and PostgreSQL-specific behaviour | xUnit + Npgsql + PostgreSQL | Dedicated test database only |
| API integration | HTTP routing, request validation, dependency injection and authorization | Not implemented yet; use the documented PowerShell HTTP runners for the existing Development API surface | Current remote Development API; tests must use an explicitly confirmed development database and isolated fixtures |
| Existing database harnesses | Direct PostgreSQL constraint, rollback and concurrency verification | Existing .NET console harnesses | Explicitly selected local development DB; never production |

Do not use EF Core InMemory as evidence that PostgreSQL constraints, exclusion constraints, triggers, locking or transaction behaviour work. It does not reproduce those PostgreSQL semantics.

## 3. Repository layout

```text
backend/
├── BlueSky.Api/
│   └── ...
└── BlueSky.Api.Tests/
    ├── BlueSky.Api.Tests.csproj
    ├── Services/
    │   ├── Contracts/
    │   ├── Identity/
    │   └── Notifications/
    └── TestSupport/
        ├── ManualTimeProvider.cs
        └── ManualTimeProviderTests.cs

docs/development/
├── backend-testing-framework.md
└── contract-lifecycle-test-plan.md

tools/
├── DatabaseIntegrityCheck/
├── DatabaseIntegrityTests/
├── EfCoreIntegrationCheck/
└── ApiValidationTests/
```

Test namespaces should mirror the production module structure as test coverage grows. Keep test-only clocks, builders and fixtures under `TestSupport`; do not add test hooks to production code merely to make a test pass.

## 4. Framework and package set

The initial test project targets .NET 10 and references the API project.

| Package | Pinned version | Responsibility |
|---|---:|---|
| `Microsoft.NET.Test.Sdk` | 17.14.1 | Test discovery and execution |
| `xunit` | 2.9.3 | Test framework and assertions |
| `xunit.runner.visualstudio` | 3.1.5 | Visual Studio / VSTest adapter |
| `coverlet.collector` | 6.0.4 | Optional code coverage collection |

Versions are pinned in the test project so restores are reproducible. Upgrade them deliberately and verify compatibility with the repository's .NET SDK.

### Time control

Business logic that depends on the current instant should receive .NET `TimeProvider` through dependency injection. Tests use `ManualTimeProvider` to set and advance time without sleeping or depending on the machine clock.

Convert an instant to a building-local date using that building's configured timezone. Do not compare UTC calendar dates to `DateOnly` contract dates.

### Assertions and test naming

- Use Arrange / Act / Assert.
- Name tests `Method_Condition_ExpectedResult`.
- One test should prove one behaviour.
- Use explicit dates, offsets, timezone IDs and expected values.
- Do not use `Thread.Sleep` to test time-dependent behaviour.
- Do not catch and ignore unexpected exceptions.
- Keep permanent scenario IDs in the scenario catalogue document.

## 5. Setup and execution

Run from the repository root inside the backend container:

```bash
cd /workspace
dotnet restore backend/BlueSky.Api.Tests/BlueSky.Api.Tests.csproj
dotnet test backend/BlueSky.Api.Tests/BlueSky.Api.Tests.csproj --no-restore
```

Run with detailed test names:

```bash
dotnet test backend/BlueSky.Api.Tests/BlueSky.Api.Tests.csproj --no-restore --logger "console;verbosity=normal"
```

Collect coverage:

```bash
dotnet test backend/BlueSky.Api.Tests/BlueSky.Api.Tests.csproj --collect:"XPlat Code Coverage"
```

Run one category after traits are assigned:

```bash
dotnet test backend/BlueSky.Api.Tests/BlueSky.Api.Tests.csproj --filter "Category=Unit"
```

The current test project defines 50 executable test cases: 9 contract lifecycle, 7 contract revocation, 9 external identity resolver, 17 notification scheduler/worker (including five theory cases), 5 email provider adapter, and 3 controllable-clock test cases. The database-backed suites require PostgreSQL and the corresponding migrations. Their source definitions do not count as passing execution evidence.

## 6. Tool inventory

| Tool | Where | Use |
|---|---|---|
| .NET SDK 10 | Backend container | Restore, build and test |
| xUnit + VSTest | Test project | Unit and later integration tests |
| Coverlet collector | Test project | Coverage collection |
| PostgreSQL | Existing PostgreSQL container | Real database integration tests |
| `psql` | PostgreSQL container | Schema, constraint and data inspection |
| `curl` | Backend container / host | HTTP smoke and manual API checks |
| Docker Compose | Ubuntu host | Start/inspect isolated services |
| Existing PowerShell runners | `tools/` | Repeatable database/API validation workflows |

Do not install PostgreSQL server or `psql` inside the backend container. The existing container setup already documents where these tools belong.

### Tools intentionally deferred

- **Testcontainers for .NET:** defer until a dedicated automated PostgreSQL test environment is selected. Do not point automated tests at the developer's persistent database by default.
- **WebApplicationFactory:** add when the API host is refactored to expose a testable entry point and API integration tests are in scope.
- **Mocking library:** not required for the initial test framework. Prefer small fakes such as `ManualTimeProvider`; add a mocking dependency only for a demonstrated need.

## 7. Database safety rules

1. Unit tests must not open database connections.
2. Database integration tests must use a dedicated test database or disposable PostgreSQL instance.
3. Never run destructive integration tests against production, staging, or the developer's persistent development database.
4. Use unique run identifiers for generated test data.
5. Prefer transaction rollback where the behaviour under test permits it.
6. If cleanup fails, stop and inspect the database before rerunning.
7. Do not run application migrations from the test process. Schema setup must follow the repository's approved SQL-first migration process.
8. Test PostgreSQL-specific behaviour against PostgreSQL, not an in-memory substitute.

## 8. Result and evidence policy

Every test scenario has a permanent ID and one of these states:

- **PLANNED** — defined but no executable test exists.
- **IMPLEMENTED** — executable test exists but has not been run successfully.
- **PASS** — latest recorded execution passed.
- **FAIL** — latest recorded execution failed.
- **BLOCKED** — cannot be executed because a required implementation or environment is missing.

Record execution date/time, commit, command, environment, total passed/failed/skipped, and relevant log path. A later successful run supersedes the current status but does not erase a meaningful failure history.

## 9. Current framework status

- [x] Dedicated .NET 10 xUnit project and pinned test dependencies.
- [x] Controllable `TimeProvider` and three test-support tests.
- [x] Contract lifecycle calculator tests (9 cases).
- [x] Contract revocation PostgreSQL integration tests (7 cases).
- [x] Exact issuer + subject identity resolver PostgreSQL tests (9 cases).
- [x] Contract-expiry notification scheduler/worker PostgreSQL tests (17 cases).
- [x] Email provider adapter unit tests (5 cases).
- [ ] Execute and record the current 50-case suite on the intended development test database.
- [ ] Select and provision a dedicated disposable PostgreSQL test database; the current remote runner still targets the confirmed `bluesky` development database.
- [x] Add remote HTTP runners for asset registration/update/assignment, contract lifecycle, and non-Development JWT authorization (execution remains pending).
- [ ] Add an in-process ASP.NET Core API integration host (`WebApplicationFactory` or equivalent); current HTTP runners exercise the deployed API over loopback/SSH tunnels.

Implementation of several contract, identity and notification test suites has progressed beyond the original scaffold. Do not mark the suite PASS until the remote regression runner records a successful execution.

## 10. Standard remote execution from Windows PowerShell

The current contract/identity/notification xUnit regression runner is:

`tools/contract/runner-contract-service-regression.ps1`

Run it from the repository root in PowerShell 7:

```powershell
.\tools\contract\runner-contract-service-regression.ps1
```

Optional SSH/container overrides:

```powershell
.\tools\contract\runner-contract-service-regression.ps1 -SshHost 172.27.98.92 -SshUser sysadmin -SshPort 22 -ContainerName bluesky_backend -DatabaseContainerName bluesky_postgres
```

The runner:
1. Uses Windows OpenSSH to connect to the Ubuntu Docker host.
2. Verifies Docker Engine and both backend/PostgreSQL containers.
3. Verifies the bind-mounted branch, records the source commit and .NET SDK, and requires the expected `bluesky` database name.
4. Requires an explicit typed confirmation of the development database.
5. Checks that all required `DB_*` values are present.
6. Runs the database migrator in read-only `--status` mode and blocks unless migration 009 is recorded as applied.
7. Runs `dotnet test` inside the backend container and validates a VSTest summary.
8. Requires at least 50 discovered test cases, zero failures and zero skipped cases.
9. Saves timestamped output under `tools/contract/results/`.

The runner does not apply migrations. The log includes start/completion time, SSH target, container, project, branch/commit, .NET SDK, database, migration 009 status, test output, exit code and final summary. Logs are retained locally and are not automatically deleted.

### Result interpretation

- **PASS:** At least 50 test cases were discovered, every case passed, none were skipped, and the remote process returned exit code 0.
- **FAIL:** The test process returned a non-zero exit code, one or more tests failed, a case was skipped, or fewer than 50 cases were discovered.
- **BLOCKED:** SSH, Docker, the database, the expected branch/database, or migration prerequisites could not be verified.
- **INVALID:** The process exited without a single supported, verifiable VSTest summary.


### 10.1 HTTP/API runner inventory

These runners exercise the actual API process rather than only invoking application services:

| Area | Runner | Scope | Current status |
|---|---|---|---|
| Asset registration | `tools/asset/runner-asset-registration-api.ps1` | 9 Development HTTP cases; positive registration is a persistent write | Implemented; runtime evidence pending |
| Asset update | `tools/asset/runner-asset-update-api.ps1` | 7 required + 1 fixture-dependent HTTP cases; restores original mutable fields and selects only `ASTAPI-`/`TEST-` assets | Implemented; runtime evidence pending |
| Asset assignment | `tools/asset/runner-asset-assignment-api-user.ps1` | 10 Development HTTP cases; created assignment rows are closed and retained | Implemented; runtime evidence pending |
| Contract lifecycle | `tools/contract/runner-contract-api-user.ps1` | 21 Development HTTP cases; creates, renews and revokes a dedicated test contract | Implemented; runtime evidence pending |
| Production authorization | `tools/identity/runner-production-api-authorization.ps1` | 6 read-only non-Development JWT cases; tokens entered as secure prompts | Implemented; valid tokens/deployment required |

Write-capable runners are restricted to loopback BaseUrls, require explicit environment/write confirmations, and document their retained test data. Review the individual runner documentation before execution. They are not run by `runner-contract-service-regression.ps1` and their results must be recorded separately.

Typical SSH tunnel for the Development API:

```powershell
ssh -N -L 8080:127.0.0.1:8080 sysadmin@172.27.98.92
```

Typical commands after preparing the named test fixtures are documented in:

- `docs/development/asset-detail-api-tests.md`
- `docs/development/asset-assignment-tests.md`
- `docs/development/contract-api-tests.md`
- `docs/development/authorization-tests.md`

A PASS result covers only the discovered xUnit cases. It does not replace asset API, assignment API, contract HTTP, JWT middleware, provider sandbox, or broader end-to-end testing.

### Remote runner prerequisites

- Windows OpenSSH Client is installed and available as `ssh.exe`.
- Windows can SSH to the Ubuntu host without interactive prompts.
- The SSH account can execute Docker commands.
- Both `bluesky_backend` and `bluesky_postgres` are running and the repository is mounted at `/workspace`.
- The backend container has `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, and `DB_PASSWORD` configured.
- Migration 009 is applied to the confirmed development database.
- The remote source is on `feature/mvp1-database-foundation`.

Do not place database passwords or other secrets in PowerShell arguments or logs. The current runner's default database is the persistent development database `bluesky`; the typed confirmation is a safety gate, not a substitute for provisioning a dedicated test database. Use the runner only while its database-backed tests remain transactionally isolated.

## 11. Test identity and naming convention

All new PowerShell suite runners must use the canonical filename with an optional submodule segment:

`runner-<module>[-<submodule>]-<layer>-<testtype>.ps1`

The dimensions are independent:

- **Module:** product capability, for example `contract`, `notification`, `filemanagement`, `asset`, or `building`.
- **Submodule (optional):** a stable workflow identifier such as `creation`, `history`, or `renewal`; use it only to distinguish separate suites within the same module/layer/test-type combination.
- **Layer:** `build`, `env`, `api`, `db`, `front`, `backend`, or `service`.
- **Test type:** `user`, `integrity`, `security`, `stress`, or `regression`; add another type only for a defined test need.

Use lowercase kebab-case in filenames. The runner filename, console heading, log prefix, and report identity must agree.

Examples:

| Purpose | Canonical runner |
|---|---|
| Contract creation service workflows | `runner-contract-creation-service-user.ps1` |
| Contract history service workflows | `runner-contract-history-service-user.ps1` |
| Contract renewal service workflows | `runner-contract-renewal-service-user.ps1` |
| Contract service regression | `runner-contract-service-regression.ps1` |
| Contract database integrity | `runner-contract-db-integrity.ps1` |
| Contract API security | `runner-contract-api-security.ps1` |
| Notification backend stress | `runner-notification-backend-stress.ps1` |
| File-management frontend user workflows | `runner-filemanagement-front-user.ps1` |
| Asset service integrity | `runner-asset-service-integrity.ps1` |
| Building API user workflows | `runner-building-api-user.ps1` |
| Building database integrity | `runner-building-db-integrity.ps1` |

Layer distinction:

- `service` tests a specific application/domain service and its business behavior.
- `backend` tests broader backend host composition, dependency injection, runtime behavior, and cross-service integration.
- `api` tests the HTTP boundary.
- `db` tests PostgreSQL and SQL behavior directly.
- `env` verifies runtime and deployment prerequisites; it does not replace build or functional tests.

A product-level orchestrator (`tools/runner-all.ps1`) is not present in the repository. Individual module runners remain the source of execution evidence; add an orchestrator only after their inputs, exit codes, and log formats have been standardized.

### Runner path reconciliation

The previous version of this document referenced `tools/ContractTests/test-contract-backend.ps1`. That path is not present in the current `tools/` tree and should be treated as a stale documentation reference. Use `tools/contract/runner-contract-service-regression.ps1` for the current xUnit suite.

### Scenario IDs and result logs

Scenario IDs remain specific to the module and layer. Existing IDs such as `CT-DB-xxx`, `CT-API-xxx`, `CT-LIF-xxx`, `CT-REN-xxx`, `CT-REV-xxx`, `CT-ID-xxx`, and `AST-SVC-xxx` remain valid; do not renumber historical scenarios solely to match runner filenames.

Each result log and report must include the runner identity, timestamp, branch, commit, environment, Passed/Failed/Skipped/Total counts where available, exit code, and log path. A combined run may aggregate separate reports, but it must not replace or obscure per-runner results.


## 12. Change log

| Date | Change |
|---|---|
| 2026-12-10 | Standardized runner filenames, optional submodule identity, layer/test-type dimensions, product orchestrator, and legacy migration policy |
| 2026-12-10 | Recorded the approved standalone PowerShell runner names for contract and building suites |
