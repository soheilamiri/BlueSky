# BlueSky MVP1 Implementation Guide

## 1. Purpose and delivery workflow

This guide defines the implementation sequence, scope, current status, verification activities, and completion criteria for the BlueSky MVP1 backend and release.

The working delivery workflow is:

**Implement → Build → Test → Document → Commit to GitHub → You pull → Next step**

Work should be completed and verified in small increments. A task should not be treated as complete merely because its entity, service, or endpoint has been started.

## 2. Immediate backend next steps

The following items are the next backend priorities.

### 2.1 Building API validation

**Status:** Next

Add or verify validation for:

- Missing building name.
- Empty or whitespace-only plate number.
- Invalid country code.
- Missing address.
- Values exceeding maximum lengths.
- Invalid timezone.
- Malformed JSON.

**Expected result:** Invalid requests return HTTP 400 and do not cause database corruption or partial writes.

### 2.2 Building API integration tests

Automate HTTP-level tests instead of relying exclusively on manual cURL commands.

### 2.3 Building retrieval

Implement:

- \`GET /api/v1/buildings/{id}\`
- \`GET /api/v1/buildings\`

Include pagination where appropriate and define stable response contracts.

### 2.4 Building administration

Implement Building Administrator assignment and the associated business rules.

### 2.5 Building structure

Implement management of:

- Entrances.
- Floors.
- Apartments.

### 2.6 Security and authentication

Finalize the identity provider, authentication strategy, and Platform Administrator authorization.

### 2.7 MVP1 maintenance module

Start the maintenance module, including requests, categories, locations, attachments, and the request lifecycle.

### 2.8 Recommended implementation order

| Priority | Work item |
|---:|---|
| 1 | Validation and error handling |
| 2 | Automated API tests |
| 3 | Building retrieval |
| 4 | Building Administrator assignment |
| 5 | Entrances, floors, and apartments |
| 6 | Authentication architecture |
| 7 | Maintenance module |

---

## 3. Backend foundation and testing completion

Before expanding business functionality, complete the backend foundation and its verification.

### 3.1 Backend testing workstream

Complete the six testing areas:

1. Test inventory.
2. Database integrity regression.
3. API regression.
4. Authorization testing.
5. Security review.
6. Test documentation.

#### 3.1.1 Test inventory

Inspect existing PowerShell scripts, test projects, and documentation. Identify which tests exist, which are executable, and which have recorded execution evidence.

#### 3.1.2 Database integrity regression

Verify:

- Database constraints.
- Transaction boundaries and rollback behaviour.
- Duplicate handling.
- Concurrency behaviour.

#### 3.1.3 API regression

Rerun existing tests and consolidate their results into a single, traceable report.

#### 3.1.4 Authorization testing

Test building isolation and role boundaries using controlled identities.

Authorization verification should cover:

1. **Identity mapping:** Map a trusted authenticated identity to a local BlueSky user using stable identity claims (\`issuer\` + \`subject\`), not email.
2. **Assignment evaluation:** Check the user's Building Administrator assignment against the requested building and the current time.
3. **Protected API endpoint:** Apply authorization to a building-scoped operation.
4. **Automated test identities:** Use controlled test identities without representing them as real Microsoft Entra tokens.
5. **Execution evidence:** Execute all seven planned authorization tests and record actual HTTP responses and database evidence in the test run report.

#### 3.1.5 Security review

Inspect development-only endpoints and production configuration.

#### 3.1.6 Test documentation

Record every result, including passing, failing, unresolved, and deferred tests. A test should only be reported as passed when its execution evidence is available.

### 3.2 Backend foundation implementation steps

**Objective:** Establish a reliable backend foundation before expanding business functionality.

| Step | Implementation |
|---|---|
| 1.1 | Inspect existing solution structure |
| 1.2 | Review configuration and dependency injection |
| 1.3 | Verify EF Core and database migrations |
| 1.4 | Verify entity relationships and constraints |
| 1.5 | Review global exception handling |
| 1.6 | Verify structured logging |
| 1.7 | Verify health and diagnostic endpoints |
| 1.8 | Run database integrity tests |
| 1.9 | Run API regression tests |
| 1.10 | Complete authorization and security testing |
| 1.11 | Document test evidence |

**Completion criteria:**

- Database integrity is verified.
- Existing APIs pass regression tests.
- Authorization boundaries are tested.
- Development-only endpoints are reviewed.
- Test evidence is documented.

### 3.3 PostgreSQL database migration documentation

The detailed migration inventory, schema behavior, migrator implementation, operational commands, preflight checks, and recovery procedure are maintained in the [PostgreSQL database migration runbook](../development/database-migrations.md). Keep migration-specific operational details in that runbook to avoid duplicating the source of truth in this implementation guide.

---

## 4. MVP1 backend modules

### 4.1 Identity and membership

**Module:** 1

**Objective:** Establish who can access BlueSky and which buildings they can access.

#### Implementation steps

| Step | Component | Scope |
|---|---|---|
| 2.1 | Identity mapping | Map trusted external identity using \`issuer\` + \`subject\` |
| 2.2 | Users | User profile and lifecycle |
| 2.3 | Roles | Platform Administrator, Building Administrator, Resident |
| 2.4 | Building membership | User-to-building relationships |
| 2.5 | Membership requests | Resident membership application |
| 2.6 | Membership approval | Building Administrator approval/rejection |
| 2.7 | Authorization | Enforce role and building isolation |
| 2.8 | User lifecycle | Activate, suspend, and deactivate |
| 2.9 | API | Implement identity and membership endpoints |
| 2.10 | Testing | Test identity, membership, and authorization |

**Important database entities:**

- \`User\`
- \`ExternalIdentity\`
- \`Role\`
- \`BuildingMembership\`
- \`MembershipRequest\`

**Completion criteria:** A user cannot access another building's resources without an authorized membership or platform-level permission.

### 4.2 Buildings, floors, and apartments

**Module:** 2

**Objective:** Establish the physical structure managed by BlueSky.

#### Implementation steps

| Step | Component | Scope |
|---|---|---|
| 3.1 | Buildings | Building registration and management |
| 3.2 | Building configuration | Address, timezone, and metadata |
| 3.3 | Floors | Create and manage floors |
| 3.4 | Apartments | Create and manage apartments |
| 3.5 | Relationships | Building → Floors → Apartments |
| 3.6 | Apartment occupancy | Associate residents with apartments |
| 3.7 | Validation | Prevent invalid or duplicate records |
| 3.8 | API | Building, floor, and apartment endpoints |
| 3.9 | Authorization | Enforce building-level access |
| 3.10 | Testing | Database, API, and authorization tests |

**Important database entities:**

- \`Building\`
- \`Floor\`
- \`Apartment\`
- \`ApartmentOccupancy\`

**Completion criteria:** Building Administrators can manage their buildings without accessing other buildings.

### 4.3 Contracts and asset assignments

**Current development focus**

**Objective:** Manage building contracts and the assets assigned to those contracts.

#### Implementation steps and current status

| Step | Component | Scope | Status |
|---|---|---|---|
| 4.1 | Contract entities | Contract and contract renewal records | Implemented |
| 4.2 | Contract identification | Building-scoped unique contract ID | Implemented |
| 4.3 | Contract lifecycle | Scheduled, active, expired, revoked | Implemented & tested |
| 4.4 | Contract creation | Create and validate contracts | Implemented & tested |
| 4.5 | Contract renewal | Store every renewal as a separate record | Implemented & tested |
| 4.6 | Contract history | Retrieve historical contract records | Implemented & tested |
| 4.7 | Asset registry | Register, list, retrieve, update assets, filtering/search/pagination, and manage the four approved lifecycle statuses | Partial — update/lifecycle service and status-history integrity tests pass 14/14; original listing service suite passed 6/6; filtering/search/pagination and four new listing scenarios are implemented but the expanded 10-scenario suite is pending; nine registration-API scenarios, optional listing/detail HTTP scenarios, update HTTP coverage, and production authentication remain outstanding |
| 4.8 | Asset assignments | Assign parking and storage assets to contracts; retain assignment history | Partial — schema, service, Development API, and a dedicated runner for 14 service/database scenarios are implemented; runtime verification is pending; asset-wide overlapping-assignment policy requires explicit product approval |
| 4.9 | Expiration notifications | 60-day advance reminder, repeated every 10 days until expiry, with durable delivery/retry handling | Not implemented — no notification outbox, scheduler/worker, email-provider adapter, or in-app failure-alert implementation exists |
| 4.10 | API | Contract create/read/renew/history; asset register, list, detail, update, and parking/storage assignment endpoints | Partial — contract create/read/renew/history routes have been added, and asset/assignment routes exist, but all are Development-only; HTTP integration suites, production routing, revocation API decision, and consistent production error/OpenAPI coverage remain outstanding |
| 4.11 | Authorization | Restrict contract and asset access by building using a validated external identity | Partial — services enforce active Building Administrator assignment and building scope; the Development identity header remains in use; JWT validation, issuer+subject mapping into the local user identity, authorization middleware/policies, and production route protection are not implemented |
| 4.12 | Testing | Uniqueness, concurrency, renewal, notification, asset lifecycle, contract/asset HTTP APIs, and authorization regression | Partial — asset update/lifecycle passed 14/14 and the original listing suite passed 6/6; expanded listing suite (10), assignment suite (14), registration HTTP tests (9), contract HTTP tests, authorization tests, and notification tests remain unexecuted or not yet implemented |



#### Important database entities

- \`Contract\`
- \`ContractRenewal\`
- \`Asset\`
- \`ContractParkingAssignment, ContractStorageAssignment\`

#### Previously approved business rules in the implementation plan

- Contract ID uniqueness is scoped to a building.
- Contract IDs contain English letters and digits.
- Contracts and renewals are stored as separate records.
- User data retention policy: 2 years.
- Notifications begin 60 days before the recorded expiry date and repeat every 10 days until expiry, as specified by confirmed BR-155. The current expiry date must be used so renewal/date changes suppress stale reminders.

#### Completion criteria

Contract history, renewals, asset assignments, and expiration notifications work correctly without losing historical records.

#### Contract and asset verification notes

- Asset registration is implemented and its separate service integration suite reports 8/8 passing. This does not establish completion of all registry management operations or contract-to-asset assignment.
- `GET /api/v1/buildings/{buildingId}/assets` passed 5/5 previously executed HTTP scenarios on 2026-12-11; two optional fixture scenarios were skipped. The service and Development endpoint now also support `assetType`, `status`, `search`, `page`, and `pageSize` query parameters. The endpoint preserves its array body and returns `X-Total-Count`, `X-Page`, and `X-Page-Size` headers. The expanded service suite has four additional cases and is pending execution.
- `GET /api/v1/buildings/{buildingId}/assets/{assetId}` has been implemented and passed 5/5 executed HTTP scenarios on 2026-12-11. The optional cross-building asset scenario was skipped because no asset from a second building was available. Evidence: `tools/asset/results/runner-asset-detail-api-20261211-171530.log`.
- Contract, asset, and assignment HTTP routes are currently mapped only in the Development environment and use `X-Development-Acting-User-Id`. This is a test identity mechanism, not production authentication. Contract create/detail/renewal/history routes were added in the current implementation batch; no HTTP runtime evidence exists yet.
- Step 4.8 adds separate `contract_parking_assignments` and `contract_storage_assignments` history tables, same-building composite foreign keys, asset-type and contract-period triggers, effective contract lifecycle validation, assignment creation/listing/closure service operations, and Development API routes. A dedicated 14-scenario runner is now available at `tools/asset/runner-asset-assignment-service-integrity.ps1`; runtime execution remains pending. See `docs/development/asset-assignment-tests.md`.
- Asset lifecycle changes append to `asset_status_history` in the same transaction as the `assets` row update. The history is append-only at the database layer, and records the status before/after, acting Building Administrator, and change timestamp. Migration 008 creates the table and trigger.
- The asset update/lifecycle service and status-history database suite passed all 14 scenarios on 2026-12-12 using branch `feature/mvp1-database-foundation`, tested source commit `60b4a7f99fdbd24832a623445a7b70307e6b4253`, database `bluesky`, and .NET SDK `10.0.404`. Detailed execution record: `docs/development/test-result-asset.md`, including the local evidence-log path and the three prior runner-startup blockers. Registry filtering or pagination, production authentication, registration-API runtime confirmation, and the fixture-enabled optional HTTP scenarios remain incomplete. The listing service itself passed 6/6 on 2026-12-12.
- No destructive asset-delete operation has been introduced. The schema provides lifecycle statuses, including `Retired`; any future lifecycle operation must preserve assignment and audit history.
- Contract service test records cover creation, renewal, history, and database integrity. Development HTTP endpoints now expose create, detail retrieval, renewal, and history operations; their test plan is in `docs/development/contract-api-tests.md`, but no HTTP execution evidence is recorded. Contract revocation remains a separate API/service gap if it is in MVP1 scope.

### 4.4 Maintenance workflow

**Module:** 4

**Objective:** Allow residents to report maintenance problems and Building Administrators to manage their resolution.

#### Implementation steps

| Step | Component | Scope |
|---|---|---|
| 5.1 | Categories | Maintenance categories |
| 5.2 | Requests | Create maintenance requests |
| 5.3 | Request identification | Unique request identifiers |
| 5.4 | Request assignment | Assign requests to responsible persons |
| 5.5 | Status lifecycle | Submitted, approved, assigned, in progress, resolved, closed |
| 5.6 | Comments | Internal and resident-visible comments |
| 5.7 | Priority | Low, normal, high, urgent |
| 5.8 | Resolution | Resolution details and timestamps |
| 5.9 | API | Maintenance endpoints |
| 5.10 | Authorization | Resident and administrator boundaries |
| 5.11 | Testing | Workflow and concurrency tests |

**Important database entities:**

- \`MaintenanceRequest\`
- \`MaintenanceCategory\`
- \`MaintenanceAssignment\`
- \`MaintenanceComment\`
- \`MaintenanceStatusHistory\`

**Completion criteria:** A resident can submit a request, and an authorized administrator can manage and resolve it with a complete history.

### 4.5 File management

**Module:** 5

**Objective:** Manage documents and attachments securely.

#### Implementation steps

| Step | Component | Scope |
|---|---|---|
| 6.1 | File metadata | Database records |
| 6.2 | Storage abstraction | Separate storage from application logic |
| 6.3 | Azure Blob Storage | Production storage provider |
| 6.4 | Upload | Validate size, extension, and content |
| 6.5 | Download | Authorized file access |
| 6.6 | Association | Attach files to contracts and maintenance requests |
| 6.7 | Deletion | Controlled deletion and retention |
| 6.8 | Security | Malware scanning and access controls |
| 6.9 | API | Upload, download, and metadata endpoints |
| 6.10 | Testing | Upload validation and unauthorized access |

**Important database entities:**

- \`FileMetadata\`
- \`FileAssociation\`

**Completion criteria:** Users can access only files they are authorized to access, regardless of whether they know the file identifier.

### 4.6 Notifications and audit

**Module:** 6

**Objective:** Establish reliable communication and traceability.

#### Implementation steps

| Step | Component | Scope |
|---|---|---|
| 7.1 | Notification model | Notification records |
| 7.2 | Templates | Reusable notification templates |
| 7.3 | Notification events | Trigger notifications from business events |
| 7.4 | Background processing | Scheduled and asynchronous processing |
| 7.5 | Email provider | Email delivery integration |
| 7.6 | Retry mechanism | Retry failed delivery |
| 7.7 | User preferences | Notification preferences |
| 7.8 | Audit model | Record important business actions |
| 7.9 | Audit immutability | Prevent ordinary application users from modifying audit history |
| 7.10 | API | Notification and audit endpoints |
| 7.11 | Testing | Delivery, retry, duplicate prevention, and audit tests |

**Important database entities:**

- \`Notification\`
- \`NotificationTemplate\`
- \`NotificationDelivery\`
- \`AuditLog\`

**Completion criteria:** Important business events generate reliable notifications, and sensitive operations have an attributable audit history.

### 4.7 Backend integration and final regression

This is the final backend milestone before frontend development.

| Step | Activity |
|---|---|
| 8.1 | Review module dependencies |
| 8.2 | Verify all database migrations |
| 8.3 | Verify cross-module relationships |
| 8.4 | Run complete API regression |
| 8.5 | Run role-based authorization tests |
| 8.6 | Run building isolation tests |
| 8.7 | Run concurrency and transaction tests |
| 8.8 | Run security regression |
| 8.9 | Verify API documentation |
| 8.10 | Produce backend acceptance report |

---

## 5. Frontend, integration, and release

### 5.1 Frontend development

Build React + TypeScript interfaces for:

- Platform Administrator.
- Building Administrator.
- Resident.

### 5.2 Frontend/backend integration

Connect:

- API endpoints.
- Authentication.
- Authorization.
- Validation.
- File uploads.
- Error handling.

### 5.3 End-to-end testing

Test complete user journeys, including:

- Membership approval.
- Maintenance submission.
- Request resolution.
- Notifications.

### 5.4 Deployment preparation

Prepare:

- Azure infrastructure.
- CI/CD.
- Secrets management.
- Database deployment.
- Monitoring.
- Backups and recovery.

### 5.5 Security and release acceptance

Perform:

- Security testing.
- Performance testing.
- Backup restoration tests.
- MVP1 acceptance testing.

### 5.6 MVP1 release

Deploy to production, monitor the system, resolve release issues, and establish operational procedures.

### 5.7 MVP2 planning and development

Start payments and financial transparency according to the product roadmap.

---

## 6. Recorded test evidence and verification caveats

The following results have been recorded in project test documentation. They are documentation-reported results, not tests rerun as part of writing this guide.

| Area | Recorded result | Interpretation |
|---|---|---|
| Database integrity | 8/8 passing | Recorded database integrity regression run on 2026-12-11 |
| Building creation API | 22/22 HTTP checks passing | Recorded API validation results |
| Building creation database verification | 22/22 passing | Recorded database verification results |
| Contract creation service | 13/13 passing | Service-level test record |
| Contract renewal service | 5/5 passing | Service-level test record |
| Contract history service | 4/4 passing | Service-level test record |
| Contract database integrity | 10/10 passing | Service-level test record |
| Asset service registration | 8/8 passing | Registration service test record; does not establish complete registry management or asset assignment functionality |
| Asset listing API | 5/5 executed | HTTP integration run on 2026-12-11; two optional fixture-dependent scenarios skipped |
| Asset detail API | 5/5 executed | HTTP integration run on 2026-12-11; one optional cross-building asset scenario skipped in that historical run; a new rerun is pending |
| Asset update/lifecycle service and database | 14 scenarios defined | **14/14 executed PASS** on 2026-12-12; tested source commit `60b4a7f99fdbd24832a623445a7b70307e6b4253`; detailed record in `docs/development/test-result-asset.md` |
| Asset listing service | 6 scenarios defined | **6/6 executed PASS** on 2026-12-12 01:03 (+03:30); tested source commit `c94a211a08e089b2d2283c97b669f9e6a7a75086`; details in `docs/development/test-result-asset.md` |
| Asset registration API | 9 scenarios defined | Auto-discovering SSH wrapper added; runtime execution pending; positive POST leaves one development test asset |
| Asset assignment service/database | 10 scenarios defined | New Step 4.8 integration harness; runtime execution not yet confirmed |
| Backend xUnit test record | 12/12 passing | Recorded execution count; inventory reconciliation remains necessary |

### Verification caveats

- Test results in this guide are based on recorded runner output and project evidence supplied on 2026-12-12; this documentation update did not independently rerun the suites.
- Some older contract/asset test documents may still contain inconsistent scope or test-status statements. Use `docs/development/asset-detail-api-tests.md` as the canonical asset test inventory, and `docs/development/test-result-asset.md` as the detailed asset service execution report for update/lifecycle and listing-service runs.
- The xUnit test inventory and recorded execution count need reconciliation.
- Identity resolver test cases exist in source, but their execution is not confirmed by the reviewed evidence.
- Full cross-module regression and unified test orchestration remain incomplete.

---

## 7. Open decisions and documentation reconciliation

These items must be resolved explicitly. Do not silently change the implementation status or business rules while working through the guide.

### 7.1 Contract expiration notification schedule

There are two different schedules in the project documentation:

- The implementation plan in this guide specifies a 45-day advance notification and an approved 10-day recurring interval.
- Business rule BR-155 specifies notification 60 days before expiry and then every 10 days until expiry.

**Decision required:** Confirm the canonical rule and update the conflicting documents and tests consistently before implementing expiration notifications.

### 7.2 Contract cardinality

The project documentation contains different statements:

- MVP1 scope allows a resident to hold multiple contracts.
- Feature catalogue rule F-055 states at most one contract within the same building.

**Decision required:** Clarify whether the restriction is one contract per resident per building, or whether the two statements refer to different contract relationships.

### 7.3 Asset testing coverage

Use `docs/development/asset-detail-api-tests.md` as the canonical asset test inventory, and `docs/development/test-result-asset.md` as the detailed asset service execution report for update/lifecycle and listing-service runs. The latest recorded evidence distinguishes the test layers:

- Asset registration service: 8/8 PASS.
- Asset update/lifecycle service and status-history database checks: 14/14 PASS on 2026-12-12. The tested source commit was `60b4a7f99fdbd24832a623445a7b70307e6b4253`.
- Asset listing API: 5/5 executed scenarios passed on 2026-12-11; two fixture-dependent scenarios were skipped in that run.
- Asset detail API: 5/5 executed scenarios passed on 2026-12-11; one fixture-dependent scenario was skipped in that run.

Runtime evidence is still outstanding for the nine asset-registration HTTP scenarios and 14 contract asset-assignment service/database scenarios. The six asset-listing service scenarios passed 6/6 on 2026-12-12; detailed evidence is in `docs/development/test-result-asset.md`. Migration 007, which establishes the assignment schema, is applied; that does not count as assignment-service test evidence.

**Action:** Keep registry registration, listing, detail, update/lifecycle, HTTP API, and contract-assignment tests tracked separately. Update older test documents to point to the canonical catalogue rather than maintaining conflicting pass/fail summaries.

### 7.4 Identity and authorization documentation

- Authorization test documentation states that issuer/subject resolution is not implemented.
- The identity resolver source and unit test cases exist.
- Resolver implementation is not equivalent to a complete authentication pipeline or building-scoped authorization integration.

**Action:** Update documentation to distinguish identity resolution, authentication integration, and authorization enforcement.

### 7.5 Entrance scope

The physical hierarchy in the MVP1 scope is Building → Floor → Apartment, while an Entrance entity also appears in implementation discussions.

**Decision required:** Confirm whether entrance management is an MVP1 deliverable or whether entrances are only location metadata/common-area references.

---

## 8. Status definitions

Use these definitions consistently across this guide, implementation tracking, and test reports.

| Status | Meaning |
|---|---|
| Implemented | Implementation exists |
| Implemented & tested | Implementation exists and recorded test evidence supports it |
| Partial | A limited implementation exists, but broader scope or verification remains |
| Not implemented | No implementation evidence is recorded for the requested feature |
| Next | The item is the next planned development activity |
| Decision required | Work is blocked pending an explicit product or business-rule decision |
| Deferred | Explicitly planned for a later release or phase |

A passing test for one service or subcomponent does not automatically change the status of a larger feature, its API, its authorization, or its end-to-end workflow.
