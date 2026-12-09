# BlueSky — Contract Service and Database Integration Test Record

**Version:** 1.0  
**Status:** Latest contract service integration suites PASS — 32/32  
**Branch:** `feature/mvp1-database-foundation`  
**Environment:** Existing local development PostgreSQL database (`bluesky`)  
**Last updated:** 2026-12-09

## 1. Purpose

This is the execution record for contract-related database integrity and application-service tests. It records only results actually supplied from test execution. Test catalogues and source-code presence are not treated as execution evidence.

The record complements:
- `docs/development/contract-lifecycle-test-plan.md` — permanent lifecycle scenario catalogue.
- `docs/development/authorization-tests.md` — security and authorization readiness/test catalogue.
- `docs/development/database-integrity-tests.md` — shared database foundation integrity tests.

## 2. Execution safety and environment

The PostgreSQL integration runners execute through Windows PowerShell, SSH to the Ubuntu Docker host, and run .NET harnesses inside the `bluesky_backend` container. The harnesses use the container's existing `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, and `DB_PASSWORD` environment variables.

Before execution, each runner checks Docker/container availability and requires the operator to type the exact target database name. The reported target was `bluesky`.

The contract service harnesses create uniquely tagged fixtures within a PostgreSQL transaction and roll the transaction back after each scenario. They do not truncate tables, reset the database, or run migrations.

Do not run these scripts against production or staging. The database-name confirmation is a safeguard, not proof that an environment is safe.

## 3. Contract service integration results

### 3.1 Contract creation service — PASS, 13/13

**Runner:** `tools/ContractCreationServiceTests/Run-ContractCreationServiceTests.ps1`  
**Harness:** `tools/ContractCreationServiceCheck/`  
**Execution date:** 2026-12-09  
**Database:** `bluesky`  
**Result supplied:** 13 PASS, 0 FAIL.

| Test ID | Scenario | Result |
|---|---|---|
| CRT-SVC-001 | Create and persist a valid Active contract | PASS |
| CRT-SVC-002 | Calculate Scheduled lifecycle status | PASS |
| CRT-SVC-003 | Calculate Expired lifecycle status | PASS |
| CRT-SVC-004 | Reject a user without an active building-admin assignment | PASS |
| CRT-SVC-005 | Reject an administrator from another building | PASS |
| CRT-SVC-006 | Reject invalid Contract ID characters | PASS |
| CRT-SVC-007 | Reject duplicate normalized Contract ID in one building | PASS |
| CRT-SVC-008 | Reject overlapping apartment contract periods | PASS |
| CRT-SVC-009 | Reject an apartment belonging to another building | PASS |
| CRT-SVC-010 | Reject a nonexistent contract issuer | PASS |
| CRT-SVC-011 | Prevent a user holding two contracts in one building | PASS |
| CRT-SVC-012 | Reject an expiry date earlier than the start date | PASS |
| CRT-SVC-013 | Reject a nonexistent contract holder | PASS |

**Assessment:** The service-level creation path, its building-scoped administrator checks, selected validation rules, lifecycle calculation, and PostgreSQL persistence/constraint outcomes passed these 13 scenarios. This does not verify an HTTP endpoint or authenticated API identity resolution.

### 3.2 Contract renewal service — PASS, 5/5

**Runner:** `tools/ContractRenewalServiceTests/Run-ContractRenewalServiceTests.ps1`  
**Harness:** `tools/ContractRenewalServiceCheck/`  
**Database:** `bluesky`  
**Result supplied:** 5 PASS, 0 FAIL. The execution date was not included in the supplied output.

| Test ID | Scenario | Result |
|---|---|---|
| REN-SVC-001 | Extend a contract and append renewal history atomically | PASS |
| REN-SVC-002 | Reject renewal by a user without an active building-admin assignment | PASS |
| REN-SVC-003 | Reject renewal of a revoked contract | PASS |
| REN-SVC-004 | Reject a renewal date that does not extend the current expiry | PASS |
| REN-SVC-005 | Reject a renewal that overlaps another apartment contract | PASS |

**Assessment:** The renewal service passed the five reported PostgreSQL scenarios, including atomic contract update/history insertion and authorization/validation failures. This does not constitute a concurrency stress-test result.

### 3.3 Contract history service — PASS, 4/4

**Runner:** `tools/ContractHistoryServiceTests/Run-ContractHistoryServiceTests.ps1`  
**Harness:** `tools/ContractHistoryServiceCheck/`  
**Execution date:** 2026-12-09  
**Database:** `bluesky`  
**Result supplied:** 4 PASS, 0 FAIL.

| Test ID | Scenario | Result |
|---|---|---|
| HIST-SVC-001 | Administrator retrieves contract and ordered renewal history | PASS |
| HIST-SVC-002 | Non-administrator is rejected | PASS |
| HIST-SVC-003 | Administrator from another building is rejected | PASS |
| HIST-SVC-004 | Expired administrator assignment is rejected | PASS |

**Assessment:** The service passed retrieval, renewal-history ordering, and the tested building-scoped authorization cases. The test run first exposed nested transaction ownership in the service; the service was corrected to reuse a caller-owned transaction, and the subsequent run passed all four cases.

## 4. Contract database integrity results — PASS, 10/10

**Runner:** `tools/ContractIntegrityTests/Run-ContractIntegrityTests.ps1`  
**Harness:** `tools/ContractIntegrityCheck/`  
**Database:** `bluesky`  
**Result supplied:** 10 PASS, 0 FAIL. The execution date was not included in the supplied output.

| Test ID | Scenario | Result |
|---|---|---|
| CON-ID-001 | Reject case-normalized duplicate Contract IDs within one building | PASS |
| CON-ID-002 | Allow the same Contract ID in different buildings | PASS |
| CON-CHK-001 | Reject Contract IDs containing characters other than ASCII letters and digits | PASS |
| CON-CHK-002 | Reject a contract whose expiry precedes its start date | PASS |
| CON-BLD-001 | Reject a contract whose apartment belongs to another building | PASS |
| CON-OVL-001 | Reject overlapping contract periods for the same apartment | PASS |
| CON-HLD-001 | Reject assigning one holder to two contracts in the same building | PASS |
| CON-REN-001 | Reject renewal history whose new expiry is not later than its previous expiry | PASS |
| CON-REN-002 | Prevent updates to append-only contract renewal history | PASS |
| CON-GRD-001 | Prevent moving a contracted apartment or floor to another building | PASS |

**Assessment:** These tests validate the reported PostgreSQL uniqueness, CHECK, exclusion, trigger, and append-only history behaviours. They complement, but do not replace, service-level tests.

## 5. Other previously reported regression results

The following results were also supplied by the user. They are included for traceability but are not contract-service test cases.

| Suite | Runner / command | Reported result | Scope |
|---|---|---:|---|
| Backend xUnit | `dotnet test backend/BlueSky.Api.Tests/BlueSky.Api.Tests.csproj` | 12/12 PASS | API build and existing unit tests; includes lifecycle-calculator and time-provider tests |
| Shared database integrity | `tools/DatabaseIntegrityTests/Run-DatabaseIntegrityTests.ps1` | 7/7 PASS | Transaction rollback, foreign key, uniqueness, address normalization/concurrency, CHECK constraint, referenced-address delete restriction |
| Building API validation | `tools/ApiValidationTests/Run-BuildingValidationTests.ps1 -BaseUrl "http://localhost:8080"` | 22/22 HTTP PASS | Building request validation and API responses |
| Building API PostgreSQL verification | Run-specific SQL verification | 22/22 PASS | Expected persistence counts and no-write assertions for the 22 API cases |

**Building API run ID:** `202612092130276628`. The user supplied the HTTP summary and SQL verification result: all 22 rows had `database_result = PASS`.

The 12 xUnit tests were reported as: 12 total, 12 passed, 0 failed, 0 skipped. The source test catalogue contains CT-LIF-001 through CT-LIF-009 for lifecycle calculation and three ManualTimeProvider tests.

## 6. Consolidated result summary

| Suite | Passed | Failed | Result |
|---|---:|---:|---|
| Contract creation service | 13 | 0 | PASS |
| Contract renewal service | 5 | 0 | PASS |
| Contract history service | 4 | 0 | PASS |
| Contract database integrity | 10 | 0 | PASS |
| Shared database integrity | 7 | 0 | PASS |
| Backend xUnit | 12 | 0 | PASS |
| Building API HTTP validation | 22 | 0 | PASS |
| Building API PostgreSQL verification | 22 | 0 | PASS |

The 22 HTTP cases and their 22 SQL verification rows are separate assertions for the same API validation run. Do not interpret the aggregate row count as 95 independent business scenarios.

## 7. Database migration state

The user reported the DatabaseMigrator status command returned six applied migrations and zero pending migrations:

- `001_identity_and_building_foundation.sql`
- `002_building_name_validation.sql`
- `003_physical_address_uniqueness.sql`
- `004_user_external_identities.sql`
- `005_contracts_and_renewal_history.sql`
- `005-1_contract_apartment_building_integrity.sql`

This is migration-state evidence, not an additional test-suite PASS count. The API does not execute migrations at startup; the SQL-first migration workflow remains authoritative.

## 8. Coverage boundaries and outstanding work

The results above do not establish that all contract requirements are complete.

- Contract creation, renewal, and history application services have passed their reported integration suites.
- No contract HTTP endpoints are exposed yet.
- Microsoft Entra External ID authentication and validated issuer/subject resolution are not implemented.
- Building-scoped authorization has been exercised inside the creation, renewal, and history services using local user/assignment fixtures. It is not yet enforced through an authenticated HTTP authorization pipeline.
- Contract creation concurrency and renewal concurrency stress tests remain outstanding.
- Contract revocation service/API tests remain outstanding.
- Asset registry and asset-assignment tests are not implemented.
- The 45-day initial expiry reminder and 10-day recurring notification workflow is not implemented or tested.
- The lifecycle catalogue's DST and Revoked-status cases remain outstanding unless separately executed and recorded.

Do not mark 4.10 or 4.11 complete based on service tests. Do not mark 4.9 complete based on the approved reminder policy alone.

## 9. Next verification priorities

1. Add and execute concurrency tests for contract creation and renewal.
2. Implement and test contract revocation, including immutable revocation metadata.
3. Design asset registry and contract-asset assignment behaviours before creating their schema.
4. Implement durable expiration-notification scheduling with deduplication and the approved 45-day / 10-day cadence.
5. Configure Entra External ID authentication when tenant/application registration details are available, then expose authenticated building-scoped API endpoints.
6. Extend this record only when new execution output is available. Preserve existing test IDs and never infer PASS from source inspection or compilation alone.
