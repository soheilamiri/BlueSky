# BlueSky — Contract Lifecycle Test Plan

**Version:** 1.0  
**Status:** Lifecycle calculator CT-LIF-001–009 historically PASS; revocation service tests added (6, pending); reminder scheduling/dispatch implemented in source (integration tests pending)  
**Branch:** `feature/mvp1-database-foundation`  
**Related rules:** BR-014, BR-015, BR-020–BR-025, BR-146, BR-147, BR-155, BR-161–BR-167  
**Last updated:** 2026-12-09

## 1. Purpose and scope

This document defines the permanent test catalogue and execution status for contract lifecycle behaviour. Lifecycle calculation, creation, renewal, history, and revocation services are implemented. Contract HTTP endpoints and a durable expiry-notification outbox/worker have been added. The new revocation/provider/scheduler/API test suites are not yet fully executed.

It covers:
- Building-local date and timezone interpretation.
- Contract status calculation.
- Renewal eligibility and immutable renewal history.
- Revocation terminality.
- Contract ID normalization and building-scoped uniqueness.
- PostgreSQL apartment-period and building-integrity constraints.
- Expiry reminder scheduling and stale-reminder suppression.

Execution evidence is maintained in `docs/development/contract-service-integration-tests.md`. A scenario is marked PASS only when its corresponding test has actually been executed and its result supplied.

## 2. Approved lifecycle rules under test

1. Lifecycle statuses are `Scheduled`, `Active`, `Expired`, and `Revoked`.
2. `valid_from` and `valid_to` are inclusive building-local calendar dates.
3. A contract is Scheduled before `valid_from`, Active from `valid_from` through `valid_to`, and Expired at local midnight at the start of the day after `valid_to`.
4. The building's configured `Timezone` determines the local date.
5. Revocation is terminal and requires `revoked_at`, `revoked_by_user_id`, and a nonblank reason.
6. A renewal recorded before the expiry boundary extends the existing contract and preserves the existing approved membership, subject to other membership/account conditions.
7. At or after the expiry boundary, the expired contract cannot be renewed to preserve membership; a new contract and membership request are required.
8. Renewal updates the contract and inserts one immutable history row in the same database transaction.
9. A revoked contract cannot be renewed or reactivated.
10. Expiry reminders begin 60 days before `valid_to`, repeat every 10 days, and include the expiry date (60/50/40/30/20/10/0 days remaining). A renewal or expiry-date change suppresses reminders made stale by the previous expiry date, as specified by BR-155.

## 3. Date/time test convention

Use a fixed UTC instant supplied through `TimeProvider`. Convert it with `TimeZoneInfo` using the building's configured timezone, then derive the local `DateOnly`.

Do not use the test machine's local timezone. Do not use sleeps. DST cases must use explicit UTC instants and expected local wall-clock values.

For the boundary examples below, use:
- Building timezone: `Europe/Helsinki`
- Contract interval: `2026-12-01` through `2026-12-09`, inclusive
- Expiry boundary: local midnight at the start of `2026-12-10`

## 4. Permanent unit-test catalogue

IDs are permanent. Do not reuse or renumber them. Add implementation and execution evidence without changing the meaning of an existing ID.

| Test ID | Scenario | Expected result | Initial status |
|---|---|---|---|
| CT-LIF-001 | Instant maps to local date before valid_from | Scheduled | PASS — xUnit |
| CT-LIF-002 | Local date equals valid_from | Active | PASS — xUnit |
| CT-LIF-003 | Local date falls inside validity interval | Active | PASS — xUnit |
| CT-LIF-004 | Local date equals inclusive valid_to | Active | PASS — xUnit |
| CT-LIF-005 | Instant is exactly expiry boundary | Expired | PASS — xUnit |
| CT-LIF-006 | Instant one tick before expiry boundary | Active | PASS — xUnit |
| CT-LIF-007 | UTC date differs from building-local date | Status follows building-local date | PASS — xUnit |
| CT-LIF-008 | Two instants map to same building-local date | Same date-derived status | PASS — xUnit |
| CT-LIF-009 | Unknown or invalid timezone ID | Explicit validation failure; no silent UTC fallback | PASS — xUnit |
| CT-LIF-010 | DST spring-forward transition | Correct local date and boundary | PLANNED |
| CT-LIF-011 | DST fall-back repeated local hour | Deterministic result for both UTC instants | PLANNED |
| CT-LIF-012 | Status is calculated for Revoked contract | Remains Revoked regardless of dates | PLANNED |
| CT-REN-001 | Renewal is recorded before expiry boundary | Eligible to renew existing contract | PLANNED |
| CT-REN-002 | Renewal is recorded exactly at expiry boundary | Not eligible to preserve existing membership | PLANNED |
| CT-REN-003 | Renewal is recorded after expiry boundary | Not eligible to preserve existing membership | PLANNED |
| CT-REN-004 | Renewal date does not extend beyond current valid_to | Reject invalid/non-extending renewal | PLANNED |
| CT-REN-005 | Renewal extends valid_to | New valid_to is persisted in the command result | PLANNED |
| CT-REN-006 | Renewal attempted on Revoked contract | Reject; status remains Revoked | PLANNED |
| CT-REN-007 | Renewal command is repeated | No duplicate extension/history row | PLANNED |
| CT-REV-001 | Active Building Administrator revokes an Active contract with a reason | Persist Revoked status, actor, timestamp, and trimmed reason | IMPLEMENTED IN xUnit; execution pending |
| CT-REV-002 | Revocation reason is empty, whitespace, or over 500 characters | `invalid_revocation_reason`; contract remains unchanged | IMPLEMENTED IN xUnit; execution pending |
| CT-REV-003 | User without an active Building Administrator assignment attempts revocation | `forbidden`; contract remains unchanged | IMPLEMENTED IN xUnit; execution pending |
| CT-REV-004 | Already revoked contract is revoked again | `contract_revoked`; original actor, timestamp, and reason remain unchanged | IMPLEMENTED IN xUnit; execution pending |
| CT-REV-005 | Contract is past its inclusive expiry boundary | `contract_expired`; contract remains unchanged | IMPLEMENTED IN xUnit; execution pending |
| CT-REV-006 | Revocation lookup uses a different building from the caller's assignment | Caller receives no cross-building contract or audit data | IMPLEMENTED IN xUnit; execution pending |
| CT-REV-007 | Active Building Administrator revokes a Scheduled contract before its start | Persist Revoked status and audit metadata | IMPLEMENTED IN xUnit; execution pending |
| CT-REV-008 | Date recalculation after revocation | Remains Revoked | Existing lifecycle calculator coverage; re-run/regression confirmation pending |
| CT-REV-009 | Renewal after revocation | Reject with `contract_revoked` | Historical renewal-service coverage; rerun pending |
| CT-ID-001 | Leading/trailing whitespace in Contract ID | Trim before persistence; preserve submitted value for audit/display as approved | PLANNED |
| CT-ID-002 | Contract ID case variants within same building | Normalized duplicate rejected | PLANNED |
| CT-ID-003 | Same normalized Contract ID in different buildings | Allowed | PLANNED |
| CT-ID-004 | Internal whitespace, punctuation, hyphen or non-ASCII letter | Reject | PLANNED |
| CT-ID-005 | Contract ID contains ASCII letters and digits only | Accept | PLANNED |
| CT-ID-006 | Previously used Contract ID in same building is reused | Reject; IDs are never reused | PLANNED |

## 5. PostgreSQL integration-test catalogue

These scenarios must run against PostgreSQL with the actual SQL migrations and constraints. An EF Core InMemory provider is not acceptable evidence.

| Test ID | Scenario | Expected result | Initial status |
|---|---|---|---|
| CT-DB-001 | Duplicate normalized Contract ID in same building | Unique constraint rejects insert | PLANNED |
| CT-DB-002 | Same normalized Contract ID in different buildings | Insert succeeds | PLANNED |
| CT-DB-003 | Overlapping contract periods for same apartment | Exclusion constraint rejects overlap | PLANNED |
| CT-DB-004 | Non-overlapping contract periods for same apartment | Insert succeeds | PLANNED |
| CT-DB-005 | Contract apartment belongs to another building | Trigger rejects insert/update | PLANNED |
| CT-DB-006 | Apartment moved to a floor in a different building while contract exists | Trigger rejects reassignment | PLANNED |
| CT-DB-007 | Revoked status without complete revocation metadata | CHECK constraint rejects write | PLANNED |
| CT-DB-008 | Non-Revoked status with revocation metadata | CHECK constraint rejects write | PLANNED |
| CT-DB-009 | Renewal history UPDATE | Immutable-history trigger rejects update | PLANNED |
| CT-DB-010 | Renewal history DELETE | Immutable-history trigger rejects delete | PLANNED |
| CT-DB-011 | Renewal succeeds | Contract valid_to and exactly one history row commit together | PLANNED |
| CT-DB-012 | Failure inserting renewal history | Contract valid_to update rolls back | PLANNED |
| CT-DB-013 | Concurrent renewal attempts | No lost update or duplicate extension/history; one valid outcome | PLANNED |
| CT-DB-014 | Renewal history previous_valid_to does not match current contract value | Service rejects inconsistent renewal | PLANNED |

## 6. Reminder scheduling and delivery scenarios

The canonical reminder cadence is defined by BR-155: 60 days before the recorded `valid_to`, then every 10 days through the inclusive expiry date.

| Test ID | Scenario | Expected result | Status |
|---|---|---|---|
| CT-NOT-001 | Contract reaches 60 building-local days before `valid_to` | First reminder is enqueued once | IMPLEMENTED IN xUnit; execution pending |
| CT-NOT-002 | Contract has more than 60 days remaining | No reminder is enqueued | IMPLEMENTED IN xUnit; execution pending |
| CT-NOT-003 | Scheduler runs repeatedly for one contract/recipient/expiry interval | Unique outbox key prevents duplicate logical reminders | IMPLEMENTED IN xUnit; execution pending |
| CT-NOT-004 | Renewal changes `valid_to` before an old-expiry reminder is sent | Old-expiry outbox row becomes Stale and is not dispatched | IMPLEMENTED IN xUnit; execution pending |
| CT-NOT-005 | Contract is revoked before a queued reminder is sent | Reminder becomes Stale and is not dispatched | IMPLEMENTED IN xUnit; execution pending |
| CT-NOT-006 | Holder email changes before a queued reminder is sent | Reminder becomes Stale and is not dispatched to the former address | IMPLEMENTED IN xUnit; execution pending |
| CT-NOT-007 | Provider accepts reminder with 2xx response | Outbox becomes Accepted; later retry is not sent | IMPLEMENTED IN xUnit; execution pending |
| CT-NOT-008 | Provider rejects or is unavailable | Outbox is rescheduled six hours later while within the 24-hour window | IMPLEMENTED IN xUnit; execution pending |
| CT-NOT-009 | No provider acceptance within 24 hours | Outbox becomes Failed; one in-app alert is created for the affected resident; only that resident can list/read it | IMPLEMENTED IN xUnit; execution pending |
| CT-NOT-010 | Six hours elapse after a provider rejection but less than 24 hours have elapsed | Another provider attempt is made and next retry is six hours later | IMPLEMENTED IN xUnit; execution pending |
| CT-NOT-011 | Contract expiry is 40, 30, 20, 10, or 0 local days away | Exactly one reminder is enqueued for the matching 10-day interval | IMPLEMENTED IN xUnit theory; execution pending |
| CT-NOT-012 | Worker restarts after the retry window has elapsed | No late retry is sent; terminal failure/alert path is used | Covered by CT-NOT-009; rerun pending |
| CT-NOT-013 | Two workers claim due rows concurrently | Lease token and `FOR UPDATE SKIP LOCKED` prevent concurrent processing of the same active lease | IMPLEMENTED IN SOURCE; concurrency stress test pending |
| CT-NOT-014 | Provider accepted message but worker lost response/restarted | Stable outbox idempotency key prevents duplicate provider dispatch; verify selected provider honors the key | Provider contract documented; sandbox test pending |
| CT-NOT-015 | Recipient email changes before send | Queued message is marked Stale; no message is sent to the former recipient | Covered by CT-NOT-006; rerun pending |
| CT-NOT-016 | UTC date is still the prior day but the building-local date has advanced | Scheduler uses the building timezone's date when calculating reminder offsets | IMPLEMENTED IN xUnit; execution pending |
| CT-NOT-017 | Notification event and associated failure alert are older than 24 months from original creation | Delete both after the retention boundary; do not delete an actively leased dispatch | IMPLEMENTED IN xUnit; execution pending |

## 7. Remaining service/API and deployment coverage

The following work remains outside the currently executed/verified scope:

- Contract creation concurrency and additional edge cases beyond the recorded creation-service suite.
- Renewal concurrency and stale-write handling under competing requests.
- HTTP execution for create, detail, history, renewal, and revocation endpoints.
- JWT 401/403 behaviour, external identity mapping, disabled-user rejection, and cross-building API isolation.
- Notification failure-alert HTTP owner isolation and mark-read behavior.
- Membership continuity integration on timely renewal.
- New membership request requirement after expiry.
- OpenAPI and standardized error DTO review.

Current endpoint contract and test cases are documented in `docs/development/contract-api-tests.md`. Notification provider configuration, migration, and operational procedures are documented in `docs/development/contract-expiry-notifications.md`.

## 8. Test data and execution safety

- Unit tests use fixed clocks and in-memory domain objects only.
- PostgreSQL tests use uniquely tagged fixtures and a dedicated test database.
- Every database scenario must have deterministic setup and cleanup.
- Never truncate shared tables or delete data by broad predicates.
- Use transaction rollback where compatible with the behaviour under test.
- Concurrency tests may require committed fixtures; cleanup must target only IDs created by that test run.
- Do not run these scenarios against production or the persistent developer database.

## 9. Current execution status

CT-LIF-001 through CT-LIF-009 have executable xUnit assertions and were previously recorded PASS in the 12/12 backend xUnit run on 2026-12-09. CT-LIF-010 through CT-LIF-012 remain PLANNED. Seven PostgreSQL-backed contract revocation tests have now been added; execution is pending. Five email-provider adapter unit tests and seventeen PostgreSQL-backed scheduler/worker cases (including five interval theory cases) have been added; execution is pending. The scheduler tests require migration 009 to be applied first. Contract creation, renewal, and history execution evidence is recorded in `docs/development/contract-service-integration-tests.md`. Update any scenario to PASS only after a recorded successful run.

The lifecycle calculator is implemented at `backend/BlueSky.Api/Services/Contracts/ContractLifecycleCalculator.cs`. It uses `TimeProvider`, resolves the building timezone, derives the local calendar date, treats `ValidTo` as inclusive, and preserves `Revoked` as terminal. Contract renewal and revocation services are implemented, as are HTTP endpoints under the JWT-protected `/api/v1` group. Migration 009 and the durable notification worker are in source but are not yet applied/verified against PostgreSQL. Provider selection, DB scheduler tests, API tests, and runtime verification remain open.


## 10. Runner and result naming

The runner and its result file must use the same test identifier:

| Layer | Runner | Timestamped result |
|---|---|---|
| SQL | `tools/ContractTests/test-contract-SQL.ps1` | `test-contract-SQL-<yyyyMMdd-HHmmss>.log` |
| API | `tools/ContractTests/test-contract-API.ps1` | `test-contract-API-<yyyyMMdd-HHmmss>.log` |
| Backend | `tools/ContractTests/test-contract-backend.ps1` | `test-contract-backend-<yyyyMMdd-HHmmss>.log` |

The backend runner is implemented. SQL and API runners are planned and must not be reported as available until implemented and verified.

Every run must print and log the same identifier, for example `test-contract-backend : PASS`, followed by Passed, Failed, Skipped and Total counts. The log must also record timestamp, branch, commit, environment, process exit code and final status.
