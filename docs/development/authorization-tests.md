# BlueSky — Authorization Test Readiness and Plan

**Version:** 1.1  
**Status:** Production JWT and local identity mapping implemented in source; authorization and token-validation execution pending  
**Branch:** `feature/mvp1-database-foundation`  
**Review date:** 2026-12-12

## 1. Purpose

Record the current authorization implementation assessment and define permanent, repeatable security test cases for MVP1. This document distinguishes existing database structures from implemented API security. A database assignment row alone does not enforce API access.

## 2. Repository inspection findings

The following files were inspected on `feature/mvp1-database-foundation`:

- `backend/BlueSky.Api/Program.cs`
- `backend/BlueSky.Api/Domain/Identity/User.cs`
- `backend/BlueSky.Api/Domain/Buildings/BuildingAdminAssignment.cs`
- `backend/BlueSky.Api/Data/Configurations/UserConfiguration.cs`
- `backend/BlueSky.Api/Data/Configurations/BuildingAdminAssignmentConfiguration.cs`
- `backend/BlueSky.Api/Data/BlueSkyDbContext.cs`
- `database/migrations/001_identity_and_building_foundation.sql`
- `docs/mvp1/architecture.md`
- `docs/mvp1/erd.md`

### 2.1 Authentication pipeline

**Finding: IMPLEMENTED IN SOURCE; CONFIGURATION AND RUNTIME VERIFICATION PENDING.**

- Non-Development environments register JWT Bearer authentication using `Authentication:Authority` and `Authentication:Audience`.
- Issuer, audience, lifetime, signing key, and HTTPS metadata are validated.
- The validated token must contain exact `iss` and `sub` values. `IExternalIdentityResolver` resolves that pair to an active local user; the resulting `bluesky_user_id` claim is the only actor identifier passed to business services.
- The production `/api/v1` route group requires the `BlueSkyUser` policy, which requires an authenticated principal and a resolved local user claim.
- Development intentionally retains the explicit `X-Development-Acting-User-Id` test header and does not treat it as production authentication.
- Nine PostgreSQL-backed identity-resolver tests are defined, including rejection of disabled local users. They have not yet been rerun after the latest changes. JWT bearer middleware and full HTTP authorization tests have not yet been executed.

### 2.2 Existing endpoint exposure

- Asset registration, list, detail, update, contract assignment, contract creation, contract detail/history, renewal, revocation, and notification failure-alert routes are mapped under `/api/v1`.
- In non-Development environments, the entire `/api/v1` route group requires `BlueSkyUser` authorization.
- In Development, these endpoints use the explicit test-only `X-Development-Acting-User-Id` header to select a local test actor. That header is ignored as an authentication mechanism outside Development.
- Building provisioning and diagnostics remain inside the Development-only block; the Platform Administrator role model and production provisioning operation remain unimplemented.
- `GET /health/live` remains outside the protected route group and is intentionally a liveness endpoint.

**Security interpretation:** Business API authentication is now implemented in source for non-Development environments. Platform-level building provisioning is still not production-enabled because a persisted Platform Administrator role/bootstrap workflow remains a separate prerequisite.

### 2.3 Existing identity and assignment data

- `users` stores a local UUID, email, optional email verification timestamp, status, and creation timestamp.
- The `user_external_identities` table, `UserExternalIdentity` entity, and EF Core mapping have been added in migration 004 and the application model. Migration 004 was executed successfully in Jam SQL Studio. PostgreSQL verification confirms all five expected columns, their data types, NOT NULL requirements, and the `gen_random_uuid()` / `now()` defaults. Constraint inspection confirms the primary key, the `user_id` foreign-key constraint, both issuer/subject CHECK constraints, and all five NOT NULL constraints. Index inspection confirms the expected primary-key index, the unique bytewise/case-sensitive `(issuer COLLATE "C", subject COLLATE "C")` index, and the `user_id` lookup index. Constraint-definition inspection confirms that the foreign key references `public.users(id)` with `ON DELETE RESTRICT`, and that issuer and subject must each contain a non-whitespace character. The primary key, all five NOT NULL constraints, and all three expected indexes are verified. Migration-history recording is also verified: `public.schema_migrations` contains version `004` with filename `004_user_external_identities.sql` and applied timestamp `2026-12-07 06:57:18.730 +00:00`.
- `building_admin_assignments` stores building ID, user ID, effective-from, effective-to, and history.
- Foreign keys connect assignments to a building and a local user.
- The migration's temporal exclusion constraint prevents overlapping assignment periods for the same building in MVP1.
- Contract, asset, and assignment services check that the resolved local user has an active Building Administrator assignment for the requested building. The checks use server time and the half-open interval `effective_from <= now < effective_to`, and hold a shared database lock during the operation. Service-level authorization tests exist in the relevant harnesses; the newly added assignment cases and expanded asset listing cases are still awaiting execution.

### 2.4 Platform Administrator model

**Finding: NOT IMPLEMENTED IN THE DATABASE OR API.**

- The approved business policy requires exactly one active Platform Administrator globally through MVP1–MVP4.
- The current schema has no platform-role assignment table or equivalent persisted privilege model.
- No bootstrap, assignment, or transfer workflow exists in the inspected API.
- A Building Administrator assignment must not be treated as a Platform Administrator privilege.

The exact platform-role schema remains an open design item. Do not invent a table or claim that Platform Administrator access is testable until the model and controlled mutation workflow are designed.

### 2.5 External identity provider

Microsoft Entra External ID remains the approved provider direction. Tenant provisioning and real provider integration are deferred until the Azure subscription/tenant is available. This does not prevent designing and testing provider-independent authorization logic, but a fake test identity must never be reported as a real Entra token test.

**Approved identity-provider scope:** MVP1 will use Microsoft Entra External ID only. The database mapping model intentionally permits a local BlueSky user to have more than one external identity mapping in the future, but additional providers (for example, Google), account linking, and their login flows are out of MVP1 scope. Each external identity is resolved by its exact issuer + subject pair; email is not an identity key.

**Approved MVP1 onboarding policy (2026-12-07):**
- The Platform Administrator creates/invites the initial Building Administrator accounts and assigns them to buildings.
- A Building Administrator may invite residents only within their own building.
- Residents authenticate through Microsoft Entra External ID and are linked to a pre-approved local BlueSky account/invitation using the validated exact issuer + subject pair.
- Unknown identities are denied; login alone must not create a BlueSky account or grant building access.
- Email alone must never link identities or establish authorization.
- Resident invitation lifecycle policy is approved: seven-day expiry, single-use acceptance, secure token handling, one resend per hour, immediate invalidation of prior links after replacement issuance, and immediate revocation on membership rejection/revocation, contract expiry/revocation, or administrative account disablement. These controls are not implemented or tested; BLD-SEC-021 through BLD-SEC-024 cover the invitation lifecycle.

## 3. Testability assessment

| Area | Can it be tested now? | Reason |
|---|---|---|
| PostgreSQL Building Administrator assignment constraints | Yes, at database level | Assignment table, foreign keys, period check, and exclusion constraint exist |
| Current authenticated API access | Implemented in source | JWT Bearer validation and a protected `/api/v1` group are configured outside Development; HTTP verification pending |
| Building Administrator authorization through API | Partially implemented | Production route policy plus service-level active Building Administrator checks exist; HTTP authorization regression is pending |
| Cross-building API isolation | Implemented in service/source; HTTP test pending | Services scope reads and writes by building and check active Building Administrator assignment; cross-building HTTP cases still need execution |
| Expired/future assignment access denial | Implemented at service layer; full API test pending | Service checks the current half-open assignment interval using server time |
| Platform Administrator API access | No | No persisted platform-role model or protected platform operation |
| Real Entra token validation | Deferred for provider verification | JWT middleware is implemented, but real tenant/client settings, signing metadata, and Entra-issued token tests require the approved Entra tenant |
| Provider-independent identity mapping | Implemented in source; runtime tests pending | Exact issuer + subject maps to an active local user; nine PostgreSQL-backed resolver tests are defined and not yet rerun |
| Provider-independent authorization logic | Partially implemented | Services evaluate active Building Administrator assignments; add protected HTTP tests and run the identity/API suites |

## 4. Permanent authorization test catalogue

Test IDs are permanent. Do not reuse or renumber them. Each executable test must be added to the relevant test runner and must record its actual result. Until implementation and execution, all cases remain NOT TESTED.

| Test ID | Description | Expected result | Current status |
|---|---|---|---|
| BLD-SEC-001 | Reject an unauthenticated request to a protected business endpoint | HTTP 401 | IMPLEMENTED IN SOURCE — runtime HTTP test pending |
| BLD-SEC-002 | Allow an active Building Administrator to access an operation for their assigned building | Authorized response | SERVICE IMPLEMENTED — API integration test pending |
| BLD-SEC-003 | Deny a Building Administrator access to a different building | HTTP 403 or consistently selected non-disclosing 404 | SERVICE IMPLEMENTED — API integration test pending; contract lookups deliberately conceal cross-building contract IDs as not found after local building authorization |
| BLD-SEC-004 | Deny an authenticated user with no Building Administrator assignment | HTTP 403 | SERVICE IMPLEMENTED — API integration test pending |
| BLD-SEC-005 | Deny access after a Building Administrator assignment has expired | HTTP 403 | SERVICE IMPLEMENTED — runtime test pending |
| BLD-SEC-006 | Deny access before a future Building Administrator assignment becomes effective | HTTP 403 | SERVICE IMPLEMENTED — runtime test pending |
| BLD-SEC-007 | Permit access only while the assignment is effective at the evaluated instant | Authorized response only within the half-open effective period | SERVICE IMPLEMENTED — runtime test pending |
| BLD-SEC-008 | Allow Platform Administrator access to platform-level building provisioning | Authorized response | NOT TESTED — platform-role model and protected operation absent |
| BLD-SEC-009 | Prevent a Building Administrator from invoking a platform-only operation | HTTP 403 | NOT TESTED — platform-role model and protected operation absent |
| BLD-SEC-010 | Reject invalid, expired, wrong-issuer, or wrong-audience external access tokens | HTTP 401 | JWT validation implemented in source; test against a controlled issuer pending; real Entra verification deferred until tenant provisioning |
| BLD-SEC-011 | Accept a public pre-account membership request without creating a local user account or granting building access | Request accepted as Pending; no user or membership approval/access created | NOT TESTED — request endpoint not implemented |
| BLD-SEC-012 | Ensure a Building Administrator can retrieve and review only membership requests for their currently assigned building | Own-building requests visible; other-building requests denied/not disclosed | NOT TESTED — request routing and protected review endpoint not implemented |
| BLD-SEC-013 | Retain and escalate a Pending membership request when its building has no active Building Administrator assignment | Request remains Pending and is available to Platform Administrator handling; no arbitrary routing | NOT TESTED — routing/escalation workflow not implemented |
| BLD-SEC-014 | Prevent an unverified membership request from appearing in or being reviewed through the Building Administrator dashboard/API | Request remains `EmailVerificationPending` and is not visible/reviewable by any Building Administrator | NOT TESTED — email verification and review filtering not implemented |
| BLD-SEC-015 | After successful email verification, make the membership request reviewable and route it only to the assigned Building Administrator | Request becomes `Pending`; only the currently assigned Building Administrator can see it; no user account, approved membership, or building access is created by email verification | NOT TESTED — email verification and request routing not implemented |
| BLD-SEC-016 | Reject an expired or previously used membership-request email verification link | Verification is rejected; request does not transition to `Pending` through an invalid link | NOT TESTED — verification-token lifecycle not implemented |
| BLD-SEC-017 | Enforce the 24-hour lifetime of a membership-request email verification link | Link is accepted before its expiry instant and rejected at/after expiry; rejected verification does not transition the request to `Pending` | NOT TESTED — verification-token lifecycle not implemented |
| BLD-SEC-018 | Enforce the one-resend-per-hour cooldown, measured from the last successfully issued verification email including the initial email | A resend inside the one-hour cooldown is rejected; a resend at/after the cooldown is permitted; a failed email send does not start/reset the cooldown | NOT TESTED — resend rate limiting not implemented |
| BLD-SEC-019 | Invalidate prior verification links when a replacement link is successfully issued | The newest link is eligible for verification; all previously issued links for that request are rejected | NOT TESTED — replacement-token invalidation not implemented |
| BLD-SEC-020 | Ensure verification tokens are generated securely and only token hashes are persisted | Tokens use a cryptographically secure generator with at least 256 bits of entropy; database records contain only token hashes, and raw tokens are absent from application logs, telemetry, and error messages | NOT TESTED — secure verification-token handling not implemented |
| BLD-SEC-021 | Enforce the seven-day lifetime of a resident account invitation | Invitation is accepted before its expiry instant and rejected at/after expiry, even if unused; expiry does not alter the underlying membership decision | NOT TESTED — resident invitation lifecycle not implemented |
| BLD-SEC-022 | Enforce single-use resident invitation acceptance | First successful acceptance consumes the token; replay from another browser/device is rejected; failed/incomplete acceptance does not consume it; concurrent acceptance cannot activate the account more than once | NOT TESTED — resident invitation lifecycle not implemented |
| BLD-SEC-023 | Enforce resident invitation resend cooldown and replacement invalidation | Resend inside one hour is rejected; resend at/after one hour is permitted; failed email delivery does not start/reset cooldown; successful replacement invalidates prior links and starts a new seven-day validity period; resend does not alter membership approval, account status, or access | NOT TESTED — resident invitation resend workflow not implemented |
| BLD-SEC-024 | Revoke outstanding resident invitations when eligibility or account state changes | Reject an otherwise unexpired invitation after membership rejection/revocation, contract expiry/revocation, or administrative account disablement; no invitation acceptance or account activation occurs | NOT TESTED — invitation revocation workflow not implemented |
| BLD-SEC-025 | Preserve membership and invitation eligibility after a timely contract renewal | When renewal is recorded before the existing contract expires, keep the Approved membership and building access active without a new request, repeat email verification, or repeat administrator approval; do not revoke an outstanding invitation solely due to the superseded expiry date | NOT TESTED — contract renewal workflow and invitation eligibility checks not implemented |
| BLD-SEC-026 | Enforce fresh membership approval after contract expiry | If the existing contract expires before a replacement is recorded, deny building access under the old contract; require a new request, email verification, and Building Administrator verification/approval for the new contract; restore access only after the new contract is active and the new membership is Approved; do not create a duplicate local account for an already activated resident | NOT TESTED — post-expiry membership re-entry workflow not implemented |
| BLD-SEC-027 | Require valid CAPTCHA on every public membership-request submission | A request with a valid provider-verified CAPTCHA may proceed to the email-verification-pending flow; missing, invalid, expired, or provider-rejected CAPTCHA responses are rejected before a membership request is accepted/persisted; CAPTCHA does not create an account or grant access | NOT TESTED — public request endpoint and CAPTCHA provider integration not implemented |
| BLD-SEC-028 | Do not require mobile OTP verification for MVP1 membership requests | After mandatory CAPTCHA and email verification succeed, the request can enter Pending/review flow without SMS OTP; mobile remains an unverified contact detail and cannot establish identity or authorization | NOT TESTED — membership request and email-verification workflow not implemented |
| BLD-SEC-029 | Prevent duplicate active membership requests for the same Contract ID | With an existing request in `EmailVerificationPending` or `Pending`/administrator review, a second submission creates no new request and returns the neutral message “A request for this contract is already being processed.” After the prior request is Rejected or Revoked, a new request may be created; historical records remain preserved | NOT TESTED — membership request lifecycle and duplicate detection not implemented |
| BLD-SEC-030 | Allow immediate resubmission after membership rejection | After a request is Rejected, accept a new request for the Contract ID without a mandatory waiting period, subject to fresh CAPTCHA and email verification and a new Building Administrator review of Contract ID and full name; retain the rejected request as history | NOT TESTED — membership resubmission workflow not implemented |
| BLD-SEC-031 | Allow resident withdrawal of an eligible membership request | The authenticated resident can withdraw their own `EmailVerificationPending` or `Pending` request; the request becomes terminal `Withdrawn`, remains in history, outstanding verification links are rejected, and a later request for the Contract ID can be submitted; another resident cannot withdraw it | NOT TESTED — request ownership and withdrawal workflow not implemented |
| BLD-SEC-032 | Automatically expire unverified membership requests after seven days | An `EmailVerificationPending` request becomes terminal `Expired` seven days after creation if email verification has not succeeded; its verification link is invalid, history is retained, and a later request for the Contract ID is allowed. A `Pending` request must not expire automatically | NOT TESTED — request expiry processing not implemented |
| BLD-SEC-033 | Enforce contact-detail correction and re-verification rules | Before email verification, allow email/mobile correction; changing email requires verification of the new address before the request becomes reviewable. After email verification but before approval, changing email again requires new-address verification. Mobile changes require no verification. After approval, reject public-form changes and permit changes only through an authenticated, authorized account/profile workflow | NOT TESTED — contact correction and profile workflow not implemented |
| BLD-SEC-034 | Enforce onboarding notification recipients and privacy boundaries | Verify resident email notifications for each approved onboarding/contract lifecycle trigger; notify only the currently assigned Building Administrator when a verified request is routed to their building; never notify administrators about unverified requests; ensure public responses do not reveal Contract ID/full-name/management-record matches and email delivery is not treated as identity or authorization evidence | NOT TESTED — onboarding notifications not implemented |
| BLD-SEC-035 | Enforce contract expiry reminder cadence | Send the first reminder 60 days before the current contract expiry date and subsequent reminders every 10 days through the inclusive expiry date (60/50/40/30/20/10/0); do not send reminders based on an expiry date superseded by a recorded renewal or date change | IMPLEMENTED IN SOURCE — 17 PostgreSQL-backed scheduler/worker cases are defined; migration 009 and runtime execution/provider verification remain pending |
| BLD-SEC-036 | Enforce email retry schedule and in-app failure alert | For an unsuccessful email send, retry at six-hour intervals for no longer than 24 hours; after the retry window, notify the initiating Building Administrator for administrator-originated emails, the affected resident for resident-facing lifecycle/contract emails, or the responsible Platform Administrator for Platform Administrator operations; notify all directly responsible users when applicable; prevent unrelated users from seeing the alert or private data and avoid duplicate terminal-failure alerts | NOT TESTED — email retry and in-app alert workflow not implemented |
| BLD-SEC-039 | Restrict pre-account request management link | A valid management link grants access only to its associated membership request and only to permitted pre-account actions; it must not authenticate a user, expose other requests, create an account, approve membership, or grant building access. Raw tokens must not be persisted or logged, and terminal requests must reject management access | NOT TESTED — pre-account request management link not implemented |
| BLD-SEC-040 | Enforce seven-day management-link validity | A management link is accepted before its seven-day expiry instant and rejected at or after expiry, even if it has not been replaced or the request remains non-terminal | NOT TESTED — management-link expiry enforcement not implemented |
| BLD-SEC-041 | Invalidate replaced management links | Issuing a replacement management link immediately invalidates the previous link for the same request; the replacement remains valid for seven days from successful issuance and can be reused for permitted actions until expiry/replacement/terminalization | NOT TESTED — management-link replacement and token rotation not implemented |
| BLD-SEC-042 | Enforce request-management link resend cooldown | Reject a replacement-link request made within one hour of the last successfully issued management-link email, including the initial email; permit at/after one hour; a failed email send must not start/reset the cooldown; opening or validating a link must not consume the resend allowance | NOT TESTED — management-link resend rate limiting not implemented |
| BLD-SEC-043 | Issue request-management link immediately after request creation | After CAPTCHA succeeds and the membership request is persisted as `EmailVerificationPending`, send a separate request-management link without waiting for email verification; verify it permits only approved pre-account actions and does not mark the email verified, expose the request to Building Administrators, create an account, approve membership, or grant access | NOT TESTED — public request creation and management-link issuance not implemented |
| BLD-SEC-044 | Enforce building-scoped Contract ID uniqueness | Submit or register the same Contract ID twice within one building; the second active request or contract registration is rejected without creating a duplicate. Submit or register that same Contract ID in a different building; it is allowed. Uniqueness is scoped to `(building_id, contract_id)`, not global to BlueSky | NOT TESTED — building-scoped Contract ID uniqueness not implemented |
| BLD-SEC-045 | Normalize Contract ID before building-scoped uniqueness checks | Within one building, submit/register Contract IDs that differ only by leading/trailing whitespace or letter case (for example `ABC123`, ` abc123 `); trim outer whitespace, compare case-insensitively, and reject the duplicate. Preserve the originally submitted representation for display/audit. The same normalized Contract ID remains permitted in another building | NOT TESTED — normalized Contract ID uniqueness not implemented |
| BLD-SEC-046 | Validate Contract ID character set | Accept non-empty Contract IDs containing only ASCII English letters and digits (for example `AB12`, `abc123`, `00123`). Reject internal spaces, hyphens, underscores, punctuation, and non-ASCII letters. Leading/trailing whitespace is trimmed before validation; case-insensitive uniqueness still applies | NOT TESTED — Contract ID format validation not implemented |
| BLD-SEC-047 | Enforce one primary resident account per contract | After a contract is associated with one resident account, attempt to approve or associate the same contract with a second resident account; reject the second association and preserve the original association. Do not create a second building membership under the same contract | NOT TESTED — contract-to-resident association is not implemented |
| BLD-SEC-048 | Enforce one contract per resident within a building | Associate a resident account with one contract in a building; reject associating that same resident account with a second contract in the same building. Allow the same resident account to be associated with a contract in a different building. Preserve existing contract and membership records | NOT TESTED — resident-to-contract cardinality is not implemented |
| BLD-SEC-049 | Persist every contract renewal as an immutable record | Renew a contract more than once; verify each renewal creates a distinct history row with the correct previous/new expiry, actor, and timestamp, while the contract row contains the latest expiry. Verify earlier history rows cannot be overwritten/deleted through the renewal workflow. Force a failure during renewal and verify both current expiry and history remain unchanged due to transaction rollback | SERVICE IMPLEMENTED; existing regression harness recorded historically; rerun pending |
| BLD-SEC-050 | Enforce date-driven contract lifecycle | Before `valid_from`, contract is Scheduled and grants no access; from `valid_from` through inclusive `valid_to`, it is Active; the following local date is Expired | IMPLEMENTED; CT-LIF-001–009 were previously recorded PASS; rerun pending |
| BLD-SEC-051 | Enforce authorized, audited, terminal contract revocation | An authorized Building Administrator can revoke a contract before expiry only with a non-empty reason; persist actor, timestamp, and reason. An unauthorized actor or missing reason is rejected. A revoked contract grants no access and cannot be reactivated by renewal or date changes | SERVICE IMPLEMENTED; six PostgreSQL integration tests added; execution pending |
| BLD-SEC-038 | Stop email retries after provider acceptance | When the configured email provider accepts a send request, mark it successfully dispatched and stop further retries; do not represent provider acceptance as confirmed inbox delivery or message reading. For rejected/unaccepted sends, continue the configured six-hour retry cadence up to the 24-hour limit | IMPLEMENTED IN SOURCE; five provider-client unit tests added; scheduler/retry integration tests and execution pending |
| BLD-SEC-037 | Preserve membership requests without automatic retention deletion | Verify that MVP1 does not automatically delete or anonymize membership requests; any future retention/deletion behavior requires a separately approved policy | NOT TESTED — membership-request retention policy is intentionally undefined |

For BLD-SEC-003, the API must choose a consistent response policy. Returning 404 can reduce resource-existence disclosure; returning 403 is also valid if that is the deliberate API convention. Do not implement mixed behavior.

## 5. Recommended implementation and verification sequence

1. **Identity mapping — source implemented.** Migration 004, the EF model, and the exact issuer + subject resolver are in source. The resolver returns only active local users. Nine PostgreSQL-backed resolver tests now cover exact matching, case sensitivity, partial/unknown values, empty values, and disabled users. Execute `tools/identity/runner-identity-resolver-service-user.ps1` and record its actual result.
2. **Production JWT — source implemented; deployment configuration pending.** Set `Authentication__Authority` and `Authentication__Audience` in the deployment secret/configuration store. Verify that the configured authority exposes the expected OpenID Connect signing metadata and that the actual Entra access tokens have the required audience, issuer and `sub` claim. Never use email as the identity key.
3. **Building Administrator authorization — service logic exists.** Contract creation, renewal, history, revocation, asset registration, listing, detail, update, and assignment services validate active Building Administrator assignments using server time and the half-open interval `effective_from <= now < effective_to`. Run each service/database runner after migrations are current.
4. **Protected HTTP authorization — implementation exists; execution pending.** The non-Development `/api/v1` route group requires the `BlueSkyUser` policy. Exercise anonymous 401, valid token/local identity, missing identity mapping, disabled user, no admin assignment, expired/future assignment, and cross-building access. Use a controlled issuer or test authentication handler for provider-independent tests; label those separately from real Entra tests.
5. **Run BLD-SEC-001 through BLD-SEC-007 and BLD-SEC-010.** Capture test results and logs. BLD-SEC-010 must include invalid signature, expired token, wrong issuer and wrong audience. Real Entra token checks remain deferred until tenant provisioning.
6. **Platform Administrator remains a separate authorization gap.** Design the persisted role and controlled bootstrap/transfer workflow before enabling production building provisioning or marking BLD-SEC-008/009 complete.
7. **Membership request, email verification, and invitation security tests remain unimplemented.** The existing BLD-SEC-011 onward catalogue is preserved; do not mark those scenarios complete as part of the current contract/asset work.

Do not expose a test authentication handler or test-only identity bypass in production configuration. Do not use a client-supplied user ID, building ID, email, or role claim as proof of authorization.

## 6. Step 4 current status

**JWT authentication and `/api/v1` group authorization: IMPLEMENTED IN SOURCE; NOT RUNTIME-VERIFIED.** Production startup requires the configured authority and audience; production route handlers use the validated `bluesky_user_id` claim, not a client-supplied actor ID.

**External identity resolver: IMPLEMENTED IN SOURCE; nine PostgreSQL-backed tests defined; execution pending.** The resolver requires exact issuer + subject and an active local user. Existing migration 004 was previously applied and recorded at `2026-12-07 06:57:18.730 +00:00`.

**Building Administrator service authorization: IMPLEMENTED IN SOURCE.** Contract and asset services validate active building assignments. Existing contract service test results are historical; assignment runner and new revocation tests have not yet been executed.

**HTTP authorization/JWT token tests: PENDING.** No recent execution evidence confirms bearer-token validation, anonymous 401, wrong issuer/audience, expiry, disabled identity, or cross-building HTTP behavior.

**Platform Administrator authorization: NOT IMPLEMENTED.** The platform-role model and production provisioning operation remain blocked on a separate schema and bootstrap/transfer design.

**Real Entra token tests: DEFERRED until the approved tenant and application registration are provisioned.**

Contract lifecycle policy is approved: a renewal recorded before the existing contract expires preserves the Approved membership and continuous access without repeating onboarding (BLD-SEC-025). If the contract expires before a replacement is recorded, the old contract no longer grants access; the resident must submit a new request, verify the email again, and obtain Building Administrator verification/approval for the new contract. Access resumes only after the new contract is active and the new membership is Approved. An already activated local account is reused, not duplicated (BLD-SEC-026). Both tests remain NOT TESTED because the workflows are not implemented.

The resident pre-account membership-request form is approved with building, Contract ID, full name, contact email, and contact mobile. Email verification is required before a request becomes visible or reviewable by a Building Administrator: the request starts as `EmailVerificationPending` and becomes `Pending` only after successful verification. Email verification proves mailbox access only and does not create a user account, approve membership, verify Contract ID ownership, or grant building access. Verification links are valid for 24 hours, single-use, and replacement links invalidate prior links. Residents may request one resend per hour, measured from the last successfully issued email including the initial email; invalid link attempts do not consume the resend allowance. These policies are approved but not implemented or tested. The Building Administrator must verify both Contract ID and full name. Server-side routing by canonical building ID is the approved technical design. If no currently effective Building Administrator assignment exists, the verified request must remain Pending and be escalated to the Platform Administrator; this fallback is approved. Before implementation, select and configure the CAPTCHA provider and settle the remaining public-form abuse controls and invitation security/lifecycle details. Then implement request intake, email verification, routing, contract verification/approval, and trusted issuer + subject linking in that order. Do not create accounts from an otherwise valid login. Platform Administrator schema and bootstrap/transfer design remain a separate prerequisite for platform-level authorization tests.
## 7. Non-Development API bearer-token runner

**Runner:** `tools/identity/runner-production-api-authorization.ps1`  
**Current execution status:** Six read-only HTTP security cases are implemented; execution is pending and requires two real access tokens.

The runner targets a non-Development API through a loopback URL/SSH tunnel. It checks that the Development-only `/diagnostics/ef-model` route is not exposed and that `/health/live` responds before testing. It never writes application data.

Required inputs:

- A contract GUID and building GUID the active administrator is authorized to retrieve.
- A compact JWT access token for a linked, active Building Administrator in that building.
- A compact JWT access token for a different linked, active BlueSky user who has no Building Administrator assignment in that building.
- The API deployment must have the intended `Authentication:Authority` and `Authentication:Audience` configuration and the corresponding issuer+subject mapping rows.

Tokens are requested interactively as `SecureString` values. They are not written to the report. The runner also mutates a copy of the administrator token's signature in memory to validate rejection of an invalid signature.

Open a tunnel to the non-Development API and run:

```powershell
ssh -N -L 8080:127.0.0.1:8080 sysadmin@172.27.98.92
```

```powershell
.\tools\identity\runner-production-api-authorization.ps1 `
  -BaseUrl "http://127.0.0.1:8080" `
  -BuildingId "<building-guid>" `
  -ContractId "<contract-guid>" `
  -NonAdminUserId "<linked-active-non-admin-guid>" `
  -ConfirmNonDevelopmentTarget NON_DEVELOPMENT
```

| Test ID | Expected result |
|---|---|
| BLD-SEC-API-001 | Missing bearer token is rejected with 401. |
| BLD-SEC-API-002 | Token with a modified signature is rejected with 401. |
| BLD-SEC-API-003 | Development actor header alone cannot authenticate a non-Development request (401). |
| BLD-SEC-API-004 | Valid linked Building Administrator token resolves to the local user and retrieves the authorized contract (200). |
| BLD-SEC-API-005 | Spoofed `X-Development-Acting-User-Id` cannot override the valid administrator bearer identity (200). |
| BLD-SEC-API-006 | Valid linked local user without Building Administrator rights is authenticated but denied by the service (403 `forbidden`). |

The runner does not prove wrong-audience, wrong-issuer, expired-token, disabled-local-user or unmapped-identity rejection; those need controlled tokens from the configured issuer/test authority. Do not treat Development header tests as production JWT evidence. A successful result is scoped to the exact API deployment, token set, contract and building recorded in the report.
