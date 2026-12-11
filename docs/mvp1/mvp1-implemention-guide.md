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
| 4.7 | Asset registry | Register, list, retrieve, update assets, search/filter/paginate, and preserve asset lifecycle/status history | Partial — source implementation is present. Historical service/DB results: update/lifecycle 14/14 PASS and listing 6/6 PASS. The listing suite is now expanded to 10 scenarios (four new filter/search/pagination tests) and is pending rerun; registration HTTP (9), fixture-dependent listing/detail cases, and asset update HTTP coverage still need execution. JWT route protection is implemented but API-level security tests are pending |
| 4.8 | Asset assignments | Assign parking and storage assets to contracts; retain assignment history | Partial — schema, type/period triggers, service operations, listing/close operations, API routes, a 14-scenario PostgreSQL harness/runner, and a new 10-scenario Development HTTP runner are implemented. Both suites require runtime execution. The product decision on whether one physical asset may serve multiple contracts during overlapping periods remains unresolved |
| 4.9 | Expiration notifications | 60-day reminder, every 10 days through expiry, durable provider dispatch/retry, 24-month retention, and in-app failure alert | Partial — migration 009, outbox, 5-minute hosted worker, building-local 60/50/40/30/20/10/0-day scheduler, HTTPS provider adapter/idempotency header, six-hour retries/24-hour terminal failure, BR-107 retention, and user-scoped alerts are implemented in source. Migration 009 is not applied; provider is not selected/configured; 5 provider unit tests and 17 DB-backed worker scenarios are defined but pending execution; provider sandbox and HTTP tests remain open |
| 4.10 | API | Contract create/read/renew/history/revocation; asset registry and assignment operations; notification failure-alert operations | Partial — endpoints exist under `/api/v1`; asset registration and parking/storage assignment `201 Location` responses use versioned paths. A 21-case Development contract lifecycle runner and HTTP runners for asset/assignment operations are implemented but pending execution. API error DTO/OpenAPI consistency, deployment configuration, notification alert HTTP tests, and end-to-end provider verification remain outstanding |
| 4.11 | Authorization | Restrict contract and asset operations to the authenticated local user and active Building Administrator assignment for that building | Partial — production JWT bearer validation, issuer+subject-to-active-local-user resolution, `BlueSkyUser` policy, protected `/api/v1` group, and service-level BA checks are implemented. A six-case non-Development JWT HTTP runner is added and requires valid admin/non-admin access tokens; execution and wrong-issuer/audience, expiry, disabled/unmapped identity tests remain pending. Platform Administrator role/provisioning remains a separate gap |
| 4.12 | Testing | Uniqueness, concurrency, renewal, revocation, notification, asset lifecycle/assignment, HTTP API, and security regression | Partial — historical asset update/lifecycle 14/14 and original listing 6/6 PASS remain valid for their tested commits. New listing service suite (10), listing HTTP query cases (5), assignment service/DB suite (14), assignment HTTP suite (10), asset update HTTP suite (7 required + optional duplicate-code case + restoration), contract lifecycle HTTP suite (21), production JWT HTTP suite (6), identity resolver (9), revocation integration (7), provider client unit tests (5), and notification DB-backed suite (17) are defined but not yet executed. Worker concurrency stress, wrong-issuer/audience/expired/unmapped-token cases, provider sandbox, and end-to-end regression remain open |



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
- Contract, asset, assignment, and notification failure-alert operations are mapped under `/api/v1`. In non-Development environments the route group requires validated JWT Bearer authentication, issuer+subject resolution to an active local user, and the `BlueSkyUser` policy. Development continues to use `X-Development-Acting-User-Id` as a test-only identity mechanism. `tools/contract/runner-contract-api-user.ps1` now defines 21 lifecycle HTTP scenarios; `tools/identity/runner-production-api-authorization.ps1` defines six non-Development bearer/JWT boundary checks. Both are pending execution. The JWT runner does not yet cover wrong issuer/audience, expiry, disabled local accounts, or unmapped external identity.
- Step 4.8 adds separate `contract_parking_assignments` and `contract_storage_assignments` history tables, same-building composite foreign keys, asset-type and contract-period triggers, effective contract lifecycle validation, assignment create/list/close service operations, and API routes. A 14-scenario service/database runner and a 10-scenario HTTP runner (`tools/asset/runner-asset-assignment-api-user.ps1`) are available; neither current suite has confirmed execution evidence. The asset-wide overlapping-assignment policy needs explicit product approval. See `docs/development/asset-assignment-tests.md`.
- Asset lifecycle changes append to `asset_status_history` in the same transaction as the `assets` row update. The history is append-only at the database layer, and records the status before/after, acting Building Administrator, and change timestamp. Migration 008 creates the table and trigger.
- The asset update/lifecycle service and status-history database suite passed 14/14 on 2026-12-12 using source commit `60b4a7f99fdbd24832a623445a7b70307e6b4253`, database `bluesky`, and .NET SDK `10.0.404`. The original listing suite passed 6/6 on 2026-12-12 at source commit `c94a211a08e089b2d2283c97b669f9e6a7a75086`. The listing service has since been extended to 10 scenarios; the four new cases and the updated runner are awaiting execution. Registration HTTP (9), fixture-enabled optional listing/detail HTTP cases, and asset update HTTP tests are now defined in `tools/asset/runner-asset-update-api.ps1` but remain unexecuted. The runner temporarily writes mutable non-lifecycle fields to one existing asset and restores them in `finally`; it also advances `UpdatedAt`, so it must run only against Development with the explicit confirmation flag. See `docs/development/test-result-asset.md`.
- No destructive asset-delete operation has been introduced. The schema provides lifecycle statuses, including `Retired`; any future lifecycle operation must preserve assignment and audit history.
- Contract services now include creation, renewal, history, and authorized terminal revocation. The API exposes create, detail, history, renew, and revoke operations. Seven PostgreSQL revocation integration tests were added but have not been run. The 21-case Development lifecycle runner exercises create, duplicate, retrieve, history, renew, and revoke behavior; it creates a test contract and retains the terminal record/audit history. The six-case production JWT runner is read-only and requires real linked admin/non-admin tokens. Both need runtime evidence. See `docs/development/contract-api-tests.md` and `docs/development/authorization-tests.md`.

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
| Asset assignment service/database | 14 scenarios defined | Dedicated 14-scenario runner added; runtime execution not yet confirmed |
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

### 7.1 Contract expiration notification schedule — resolved

BR-155 is the canonical confirmed rule: notify residents at 60, 50, 40, 30, 20, 10, and 0 building-local calendar days before/at the inclusive expiry date. The earlier 45-day wording in this guide was stale and has been superseded. The source scheduler implements the BR-155 cadence. Migration 009, the 17-case database-backed suite, and provider sandbox verification remain pending; see `docs/development/contract-expiry-notifications.md`.

BR-107 also requires notification events and delivery attempts to be retained for 24 months from original creation. The outbox processor now includes that retention cleanup, with an associated PostgreSQL test pending execution.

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
