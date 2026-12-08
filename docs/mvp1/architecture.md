# BlueSky — MVP1 Architecture

**Version:** 1.4  
**Status:** Approved stack; proposed application structure  
**Date:** 2026-12-07

## 1. Architecture goals

MVP1 architecture should be:
- Simple to develop and maintain.
- Secure by default.
- Testable.
- Suitable for a multi-building SaaS application.
- Cost-conscious.
- Capable of gradual Azure adoption.

Avoid premature infrastructure complexity.

## 2. Approved technology stack

| Layer | Technology | Status |
|---|---|---|
| Backend | .NET 10 / ASP.NET Core | Approved |
| Frontend | React + TypeScript | Approved |
| Database | PostgreSQL | Approved |
| Local development | Docker Compose | Approved |

The exact frontend build tooling, Node.js version, authentication provider, hosting provider, and CI/CD platform remain open.

## 3. Proposed architecture style

**Proposed:** Modular monolith.

MVP1 should use one backend application with clearly separated business modules.

Do not introduce microservices or Kubernetes without a demonstrated requirement.

## 4. System context

~~~mermaid
flowchart LR
    PA[Platform Administrator]
    BA[Building Administrator]
    R[Resident]

    WEB[React Web Application]
    API[ASP.NET Core API]
    DB[(PostgreSQL)]
    FILES[(Object Storage)]
    EMAIL[Email Provider]

    PA --> WEB
    BA --> WEB
    R --> WEB

    WEB --> API
    API --> DB
    API --> FILES
    API --> DB
    WORKER[Notification Worker] --> DB
    WORKER --> EMAIL
~~~

## 5. Logical backend modules

### Identity and Access
- User accounts.
- Authentication integration.
- Roles and authorization policies.
- Email verification and password reset integration.

### Building Management
- Buildings.
- Floors.
- Apartments.
- Building Administrator assignment.

### Asset Management
- Parking spaces.
- Storage units.
- Asset assignment history.

### Contract Management
- Contract IDs.
- Contract validity and status.
- Apartment association.
- Contract holder association.

### Membership
- Membership requests.
- Contract verification.
- Approval and rejection.
- Membership revocation.

### Maintenance
- Categories.
- Maintenance requests.
- Request locations.
- Priorities and status transitions.
- Duplicate merging.
- Resolution records.

### File Management
- Photo metadata.
- File validation.
- Storage abstraction.
- Upload/download authorization.

### Notifications
- Maintenance-related notifications.
- Email verification notifications.
- PostgreSQL-backed Outbox events.
- Background email delivery worker.
- Delivery attempts, retries, manual retry, and monitoring.

### Audit
- Administrative action history.
- Membership decisions.
- Contract and asset changes.
- Maintenance workflow changes.

These are logical modules, not separate deployable services.

## 6. Proposed container architecture

~~~mermaid
flowchart TB
    Browser[React + TypeScript]
    subgraph Backend[ASP.NET Core Modular Monolith]
        API[REST API]
        ID[Identity and Access]
        BUILD[Building Management]
        CONTRACT[Contracts and Membership]
        ASSET[Asset Management]
        MAINT[Maintenance]
        FILE[File Management]
        NOTIFY[Notifications + Outbox Worker]
        AUDIT[Audit]
        API --> ID
        API --> BUILD
        API --> CONTRACT
        API --> ASSET
        API --> MAINT
        API --> FILE
        API --> NOTIFY
        API --> AUDIT
    end
    DB[(PostgreSQL)]
    STORE[(Object Storage)]
    EMAIL[Email Provider]
    Browser --> API
    ID --> DB
    BUILD --> DB
    CONTRACT --> DB
    ASSET --> DB
    MAINT --> DB
    AUDIT --> DB
    FILE --> STORE
    NOTIFY --> DB
    NOTIFY --> EMAIL
~~~

## 7. Database architecture

PostgreSQL stores:
- User and membership records.
- Building and apartment data.
- Contracts and asset assignments.
- Maintenance requests and their histories.
- Attachment metadata.
- Notifications.
- Audit events.

Photo binaries should be stored separately from relational data.

Important database constraints should enforce:
- One active contract per apartment.
- Unique Contract IDs in the appropriate issuer scope.
- Valid foreign-key relationships.
- Building ownership relationships.

Use database transactions for operations that update multiple related records.

### 7.1 Schema change and data access strategy

**Approved: SQL-first schema management with EF Core data access.**

- Numbered PostgreSQL SQL migration files in `database/migrations/` are the single source of truth for schema changes.
- EF Core is used for entity mapping, queries, change tracking, and transactions.
- EF Core migrations must not be used to create or alter the application schema.
- Do not use `EnsureCreated()` or automatic schema creation at application startup.
- Every schema change must be reviewed and committed as a numbered SQL migration.
- PostgreSQL-specific constraints and indexes remain explicit in SQL.
- EF Core entity mappings must match the schema created by the SQL migrations.

This avoids maintaining two competing schema-management mechanisms while preserving PostgreSQL-specific database behavior.

## 8. Authentication and authorization

### 8.1 Approved identity-provider direction

**Approved direction:** Microsoft Entra External ID is the planned customer identity provider for BlueSky.

**Provisioning constraint and implementation timing (2026-12-07):**
- The current Azure subscription/tenant setup is not sufficient for creating the required External ID tenant.
- External tenant provisioning and provider-specific authentication integration are deferred until the Azure subscription is purchased, currently planned for the end of January 2027.
- This dependency does not block development of the provider-independent user model or BlueSky authorization model.
- Before provisioning, verify tenant creation eligibility, current licensing/pricing, and any paid feature requirements. Do not assume that every External ID capability is included at no cost.
- Do not enable paid identity features (for example, premium or SMS-dependent capabilities) without an explicit cost review and approval.

### 8.2 Identity and authorization responsibilities

The architecture separates authentication from application authorization:

- **Microsoft Entra External ID** authenticates customer identities and issues tokens.
- **ASP.NET Core API** will validate access tokens (signature, issuer, audience, and lifetime) after the External ID tenant and application registration are configured.
- **BlueSky PostgreSQL database** remains the source of truth for local user records, external identity mappings, platform-level privileges, and building-scoped assignments.
- BlueSky maps an authenticated external identity to a local `users` record through `user_external_identities`, using the exact issuer plus subject pair (or the provider's documented stable equivalent). The pair is unique and case-sensitive; email is not used for identity resolution.
- Email is a contact and communication attribute, not the external identity key. Email changes must not silently create a new BlueSky user or transfer an account.
- **MVP1 onboarding policy (approved 2026-12-07):** the Platform Administrator creates/invites Building Administrator accounts and assigns them to buildings; a Building Administrator may invite residents only within their own building. A resident must authenticate through Microsoft Entra External ID and activate/link only an approved pre-existing local account or invitation. A valid login alone must not auto-create a BlueSky user or grant building access. Unknown identities are denied. Email alone must never link accounts or establish authorization.
**Approved resident onboarding sequence (2026-12-07):**
  1. The resident submits a pre-account membership request through a public BlueSky form. The form collects the selected building, Contract ID, full name, contact email, and contact mobile. These are membership-request and contact details; email and mobile are not identity credentials.
  2. BlueSky resolves the selected building to its internal `building_id` and creates the request with status `EmailVerificationPending`. The request does not create a user account, approve membership, or grant building access.
  3. BlueSky sends a verification link to the submitted contact email. The resident must complete email verification before the request can enter administrator review. Until verification succeeds, the request is not visible or reviewable by a Building Administrator.
  4. After successful verification, BlueSky changes the request status to `Pending` and routes it server-side to the currently effective Building Administrator assignment for that `building_id`. The resident cannot choose an administrator or supply an administrator ID. The API must evaluate the current effective assignment, not trust client-supplied role or assignment data.
  5. The Building Administrator reviews the request for their own building and verifies both the Contract ID and the submitted full name against management records.
  6. The Building Administrator approves or rejects the request. Approval is permitted only for an eligible, active contract, and one Contract ID may have at most one Approved membership.
  7. After approval, BlueSky creates or prepares the pending local account/invitation and sends the invitation to the resident's verified contact channel.
  8. The resident accepts the invitation and authenticates through Microsoft Entra External ID.
  9. BlueSky validates the token and links the authenticated identity to the pre-approved local account using the exact issuer + subject pair. The invitation must not let the client choose or overwrite that identity mapping.
  10. Building access is granted only when the local account is active, membership is Approved, and the associated contract remains eligible and active.

**Approved server-side request routing behavior (2026-12-07):**
- Every public membership-request submission must include a CAPTCHA challenge. The backend must validate the challenge with the CAPTCHA provider before accepting/persisting the request; missing or invalid CAPTCHA validation must reject the submission. CAPTCHA is an anti-automation control only: it does not verify identity, mailbox ownership, Contract ID ownership, membership eligibility, or authorization. The CAPTCHA provider and integration configuration remain to be selected.
- The public form collects the resident's mobile number as an unverified contact detail. MVP1 does not send SMS OTPs or require mobile ownership verification before administrator review or membership approval. A supplied mobile number must not be treated as proof of identity, contract ownership, or authorization; email verification and Building Administrator verification of full name and Contract ID remain separate required controls.
- The public form should let the resident select an existing building from BlueSky's available building list; the backend resolves that selection to the canonical internal `building_id`. A free-text building name must not be used as the authorization or routing key.
- The backend stores the request with that `building_id` and status `EmailVerificationPending`. The submitted building selection is resolved to the canonical internal ID; a free-text building name is not a routing or authorization key.
- BlueSky sends an email verification link to the submitted contact email. The request is not eligible for administrator review and must not appear in the Building Administrator dashboard/API until the email verification succeeds.
- Successful email verification proves only that the requester can access the submitted mailbox. It does not prove the requester's legal identity, Contract ID ownership, contract eligibility, or entitlement to building access. Email is not an identity credential and must not be used for external identity linking.
- After successful verification, the request status becomes `Pending`; only then does the backend resolve the currently effective Building Administrator assignment for the same `building_id`.
- The administrator dashboard/API must return only verified, reviewable requests belonging to buildings for which the authenticated administrator has a currently effective assignment.
- If no active Building Administrator assignment exists after verification, retain the request as Pending and escalate it to the Platform Administrator for assignment/handling; do not discard it or route it to an arbitrary administrator. This fallback behavior is approved.
- Treat Contract ID as unique within its building, not globally across BlueSky. Enforce one active membership request per `(building_id, contract_id)` across the `EmailVerificationPending` and `Pending` workflow states (including any administrator-review substate); enforce the same building-scoped uniqueness when a contract is registered. The same Contract ID may be used in a different building. Before comparison, trim leading and trailing whitespace and compare case-insensitively. Preserve the submitted value for display/audit, but use the normalized value for uniqueness enforcement. Validate that the trimmed Contract ID contains only ASCII English letters (`A-Z`, `a-z`) and digits (`0-9`), with at least one character; reject internal whitespace, hyphens, punctuation, and non-ASCII letters. Normalize using invariant/ASCII uppercase. If a request already exists in an active state, do not create another request; return the neutral resident-facing message: “A request for this contract is already being processed.” Preserve Rejected and Revoked requests as history, and allow a new request after rejection or revocation, subject to the normal CAPTCHA, email-verification, and administrator-review process.
- In MVP1, associate each registered contract with one primary resident account only. Do not allow one contract to authorize multiple resident accounts; household/family-member access is deferred and requires a future product decision. Also enforce at most one contract per resident account within a building; the same resident may hold a contract in another building.
- After a membership request is Rejected, the resident may submit a new request immediately; MVP1 imposes no mandatory waiting period. The new submission must complete CAPTCHA validation and email verification again and undergo fresh Building Administrator review, including verification of the Contract ID and full name. The rejected request remains preserved as history.
- Because a membership request is submitted before account creation, issue a separate cryptographically secure request-management link to the submitted contact email immediately after the public form passes CAPTCHA validation and the membership request has been successfully created, without waiting for email verification. Send it in a separate email from the email-verification link. The initial management link must be available while the request is still `EmailVerificationPending`, so the resident can use permitted pre-account actions such as correcting a mistyped contact email or withdrawing the request. The management link does not verify the email address; successful email verification remains a separate required step before administrator review. This link provides narrowly scoped access to that one request, including the resident-approved pre-account actions such as viewing request status, correcting contact details under the existing contact-change rules, and withdrawing the request. It does not authenticate a BlueSky user, create an account, verify a contract, approve membership, or grant building access. Store only a cryptographic token hash; never log the raw token. Each management link is valid for seven days from successful issuance and is reusable for permitted actions during that period; it is not a single-use token. When the resident requests a replacement link, issue a new link and immediately invalidate the previous link for that request. Revoke request-management access when the request reaches a terminal state. The resident may request at most one replacement link per hour. Measure the cooldown from the last successfully issued management-link email, including the initial link email; a failed email send does not start or reset the cooldown. Reject a replacement request made within the cooldown and allow it at or after one hour. Link-opening and token-validation attempts do not consume the resend allowance. A link is rejected at or after its expiry instant.
- A resident may withdraw their own membership request while its status is `EmailVerificationPending` or `Pending`. Withdrawal is a terminal `Withdrawn` state, must be enforced server-side, and must preserve the request as history. Any outstanding email-verification link for that request becomes invalid immediately. A withdrawn request no longer blocks a later submission for the same Contract ID.
- An `EmailVerificationPending` request expires automatically seven days after its creation if email verification has not succeeded. Set its terminal status to `Expired`, preserve it as history, and invalidate its outstanding verification link. An expired request no longer blocks a later submission for the same Contract ID. A `Pending` request does not expire automatically; it remains pending until administrator decision or resident withdrawal.
- Before email verification, the resident may correct the request's contact email and mobile number. Changing the email address restarts the email-verification process for the new address; the request remains `EmailVerificationPending` and is not visible to Building Administrators until the new address is verified. Mobile-number changes do not require verification.
- After email verification but before membership approval, changing the contact email requires verification of the new address before the request can proceed to administrator review. Changing the mobile number does not require verification.
- After membership approval, contact details must not be changed through the public membership-request form. Changes must be made through an authenticated account/profile workflow with server-side authorization. Mobile-number changes do not require SMS verification in MVP1.
- Each membership-request email verification link is valid for 24 hours from issuance and is single-use.
- Generate each verification token using a cryptographically secure random-number generator with at least 256 bits of entropy.
- Persist only a cryptographic hash of the token in PostgreSQL; never store the raw token. The raw token exists only long enough to construct and send the verification URL and must not be written to application logs, telemetry, or error messages.
- The resident may request a resend, but no more than one resend request is allowed per hour. The cooldown is measured from the last successfully issued verification email; the initial email starts the cooldown. A failed email send does not start or reset the cooldown.
- A successfully issued replacement link immediately invalidates every earlier verification link for the same membership request. Resending does not change the request status, make it visible to a Building Administrator, create an account, approve membership, or grant building access.
- The one-hour rate limit applies to resend requests, not to attempts to open or validate a link. Invalid link attempts do not consume the resend allowance.
- The resident-facing response should not disclose whether a Contract ID or full name matches management records.
- **Approved MVP1 onboarding notifications:** send email to the resident for the initial email-verification request; membership approval or rejection; resident invitation issuance or resend; invitation revocation; resident-request withdrawal or automatic expiry; and contract expiry approaching or contract expiry. Send an email notification to the currently assigned Building Administrator when a verified membership request becomes `Pending` and is routed to that administrator's building.
- Do not notify Building Administrators about `EmailVerificationPending` requests. Public responses must remain neutral and must not disclose whether a Contract ID, submitted full name, or management record matched. Email notifications must not turn email ownership into proof of identity, contract ownership, membership approval, or authorization.
- Send contract-expiry reminder emails beginning 45 days before the recorded contract expiry date and repeat every 10 days until the expiry date. The exact handling of a reminder date that falls after a contract is renewed or its expiry date changes must use the current contract record and avoid sending stale reminders.
- For rejected, withdrawn, and expired membership requests, retain personal request data for two years from the date the request enters that terminal status. At the end of the period, delete or irreversibly anonymize personal contact details, Contract ID, and other personal data that no longer has a documented legal or operational retention basis. Any legally required records must be handled under a separately documented retention basis and schedule.
- Treat an email as successfully dispatched when the configured email provider accepts the send request and reports acceptance. Once accepted, stop retries; do not interpret provider acceptance as proof that the message reached the recipient's inbox or was read.
- If the provider rejects the send request or reports that it was not accepted, retry every six hours for up to 24 hours. If no successful provider acceptance occurs within that retry window, create an in-app notification about the email-sending problem for the relevant user. Route the alert according to purpose and ownership: notify the initiating Building Administrator for an administrator-originated email, the affected resident for a resident-facing lifecycle or contract email, or the responsible Platform Administrator for a Platform Administrator operation. Notify all directly responsible users when more than one applies. Do not expose unrelated users' private contact details or request data.
- A valid Entra login alone never creates an account, approves membership, or grants building access. Unknown identities and expired, revoked, or otherwise invalid invitations are denied.
- The Platform Administrator creates/invites Building Administrator accounts and assigns them to buildings. A Building Administrator may invite residents only within their own building; they cannot create or assign another Building Administrator.
- Resident account invitations are valid for seven days from successful issuance. The invitation must be rejected at or after its expiry instant, even if it has not been used. Expiry does not automatically approve, reject, or delete the underlying membership.
- Resident account invitations are single-use. Successful acceptance permanently consumes the invitation token; replay from any browser or device must be rejected. An unsuccessful or incomplete acceptance must not consume the token. Token consumption and account activation must be atomic so concurrent acceptance attempts cannot activate the account more than once.
- A resident may request at most one invitation resend per hour. The cooldown starts from the last successfully issued invitation email, including the initial invitation; a failed email send does not start or reset the cooldown. A successfully issued replacement invitation immediately invalidates all earlier invitation links for the same account invitation and starts a new seven-day validity period. Resending does not change membership approval, account status, or building access.
- Revoke any outstanding resident account invitation immediately when the associated membership is rejected or revoked, the associated contract expires or is revoked, or the local user account is administratively disabled. A replacement invitation also immediately invalidates all prior links, as specified above. Revocation must be enforced server-side when the token is validated/accepted; an unexpired token must not override a revoked invitation state.
- Contract lifecycle status is determined from the current validity period. `valid_from` and `valid_to` are building-local calendar dates, and `valid_to` is inclusive: `Scheduled` applies before `valid_from`; `Active` applies from `valid_from` through `valid_to`, inclusive; and `Expired` begins at local midnight on the day after `valid_to`. Evaluate the current instant using the building's configured time zone and its local calendar date; do not compare a date-only value directly with a UTC timestamp. Status evaluation must not depend solely on a background job having run. An authorized Building Administrator may explicitly revoke a contract before its expiry boundary; persist `revoked_at`, `revoked_by_user_id`, and a mandatory `revocation_reason`. Revocation is terminal and takes precedence over date-driven states; renewal or date edits must not reactivate a revoked contract.
- Every successful renewal creates a separate immutable row in `contract_renewal_history`, preserving the previous expiry, new expiry, renewal time, and actor. Update the current contract expiry and insert this history row in one database transaction; failure of either operation must roll back both. Never overwrite or delete earlier renewal records.
- A timely renewal of the existing contract, recorded before its expiry boundary (local midnight at the start of the day after the inclusive `valid_to` date), preserves the existing Approved membership. Do not require a new membership request, repeat email verification, or repeat Building Administrator approval solely because the contract's expiry date was extended. Keep building access continuous when the renewal is recorded before expiry and the account/membership remain active. An outstanding invitation must not be revoked solely because the previous expiry date was superseded by a timely renewal.
- If the existing contract expires before a replacement/new contract is recorded, building access stops because the prior contract is no longer eligible. The resident must submit a new pre-account membership request for the new contract, verify the contact email again, and obtain fresh Building Administrator verification of the new Contract ID and full name plus a new membership approval. The previous expired/revoked contract cannot authorize access. If the resident already has an activated local account, do not create a duplicate account or issue an account invitation merely because the contract changed; restore access only after the new membership is approved and the new contract is active. If the resident has not activated the local account and the previous invitation is revoked or otherwise invalid, issue a new invitation under the approved invitation lifecycle.
- The resident account-invitation lifecycle policies above—including seven-day expiry, single-use acceptance, secure token handling, resend cooldown, replacement invalidation, and revocation triggers—are approved design requirements. They are not yet implemented; define their persistence and transactional enforcement in the implementation design before building onboarding endpoints. The public pre-account membership-request form, its required fields, email-verification gate, and server-side building-ID routing behavior above are approved.
- Building authorization is evaluated by the API against current, effective `building_admin_assignments` for the requested building. A client-supplied building ID or an unverified role claim must never establish building access.
- Platform-level privileges are separate from building assignments and must be explicitly represented and managed by BlueSky. The current schema does not yet contain a platform-role assignment model; its design is a prerequisite to implementation.
- Tenant isolation must be enforced server-side for every building-scoped query and operation.

### 8.3 MVP1 platform roles and future service-desk role

**Approved MVP1 policy (2026-12-07):**
- MVP1 through MVP4 must have exactly one active **Platform Administrator** across the entire BlueSky platform at all times. The initial Platform Administrator is the founder/operator of BlueSky.
- Multiple active Platform Administrators are planned to become permissible in MVP5 or MVP6. Until that release, the single-active-administrator policy remains in force.
- The Platform Administrator is responsible for platform-wide administration, including platform-level building provisioning and the assignment of Building Administrators.
- A Platform Administrator transfer must be performed as one atomic database transaction: close the outgoing assignment and create the incoming assignment together. The platform must not pass through a state with zero or two active Platform Administrators.
- The initial administrator must be established through a controlled bootstrap process; bootstrap must not remain an ordinary public or unauthenticated provisioning endpoint.
- MVP1 does not include a **Platform Operator** role or service-desk operator permissions.
- Platform Administrator privileges and Building Administrator privileges remain distinct. A Building Administrator is scoped to the assigned building and does not gain platform-wide access.

**Future service-desk capability (not part of MVP1):**
- BlueSky may introduce a separate **Platform Operator** role to support service-desk operations.
- Platform Operator must be a distinct least-privilege role, not an alias for Platform Administrator.
- Its permissions, permitted support actions, access to customer/building data, audit requirements, and escalation boundaries must be defined and approved before implementation.
- Support access should be limited to what is necessary to resolve service requests; sensitive actions such as changing platform configuration, granting roles, or assigning Building Administrators remain reserved for explicitly authorized platform administration.
- The future role must not be enabled merely by adding a role name; authorization policies and auditable actions must be implemented with it.

**Data-model decision boundary:**
- The single-active-Platform-Administrator rule is an approved business policy.
- A PostgreSQL temporal exclusion constraint is the approved approach for preventing overlapping active Platform Administrator assignment periods.
- Important limitation: an exclusion constraint prevents overlap (two active assignments) but, by itself, cannot guarantee continuous coverage (at least one active assignment). The transfer workflow and database permissions/transaction boundary must also prevent ending the current assignment without creating its replacement.
- The physical table design and exact database enforcement details for platform-role assignments are **not approved yet**. This document does not authorize a specific table structure, index definition, or migration.
- The provider-independent identity mapping and platform authorization schema must be designed separately and reviewed before a SQL migration is written.
- Preserve role-assignment history when the schema is designed; do not overwrite historical assignments.

**Administrator cardinality and planned evolution:**

- **Platform Administrator:** exactly one active Platform Administrator globally through MVP1–MVP4. Multiple active Platform Administrators may be permitted in MVP5 or MVP6. The transition requires an explicit policy and authorization review; do not relax the single-administrator rule before that release.
- **Building Administrator:** exactly one active Building Administrator per building in MVP1. Multiple active Building Administrators for the same building are planned for MVP3 or MVP4.
- **Platform Operator:** a separate future service-desk role. It is not part of MVP1 and must not be conflated with Platform Administrator. Define its least-privilege permissions, support-access boundaries, and audit requirements before implementation.
- Preserve assignment history for all administrator roles; do not overwrite prior assignment periods.

**Database evolution for multiple Building Administrators:**
- The current MVP1 temporal exclusion constraint is intentionally scoped to `building_id`, preventing overlapping active Building Administrator assignments for the same building.
- Before enabling multiple active Building Administrators in MVP3 or MVP4, add a numbered SQL migration that replaces this constraint with a temporal exclusion constraint scoped to `(building_id, user_id)`. This allows different administrators to have overlapping effective periods for one building while preventing overlapping periods for the same user's assignment to that building.
- Update authorization and administration workflows to recognize every currently effective Building Administrator for the building. Define how concurrent administrative actions and any role/permission differences are handled before enabling the feature.
- This is a planned schema migration, not merely an application-policy toggle. Keep MVP1's existing database enforcement; do not introduce multi-admin complexity before it is needed.

### 8.4 Implementation boundary before External ID is available

Until the External ID tenant is provisioned:
- Continue designing and implementing provider-independent identity mapping and authorization data structures only after their schema and rules are reviewed.
- Do not implement a production login flow, issue self-created production tokens, or expose unauthenticated provisioning endpoints outside Development.
- Keep provider-specific issuer, audience, authority, and client configuration out of business-domain code and source control.
- Defer end-to-end authentication and real-token validation tests until a real External ID tenant and application registration are available. Provider-independent authorization logic can be tested earlier with controlled test identities.

### 8.5 Required authorization boundaries


### Platform Administrator
Can perform platform-level building provisioning and administrator assignment.

### Building Administrator
Can manage only the assigned building.

### Resident
Residents can:

- Access their own private maintenance requests.
- Access resident-visible details of master requests to which
  they are linked through duplicate merging.
- Access master-request attachments when authorized.

Residents must not:

- Access other residents' identities or contact information.
- Access duplicate-request submissions belonging to other residents.
- Access audit records or security metadata.

Backend authorization must enforce these restrictions for both
API responses and attachment downloads.

## 9. API design

**Proposed:**
- REST API.
- Versioned base path: `/api/v1`.
- OpenAPI documentation.
- Request/response DTOs separate from database entities.
- Consistent validation and error responses.
- Pagination for collection endpoints.
- Explicit authorization policies.

Resident-visible request history and updates are separate from administrative audit events. Audit events and security metadata must never be returned in resident-facing API responses.

The final API contract will be created during implementation.

## 10. File storage

**Proposed:** Use a storage abstraction.

Local development can use local-compatible storage. Production can use an object storage service.

Security requirements:
- Validate actual file content.
- Enforce configured file-size and count limits.
- Use non-public storage by default.
- Authorize every download.
- Avoid exposing storage keys.
- Preserve original attachment associations when requests are merged.

Production storage provider remains open. MVP1 photo policy: JPEG, PNG, and WebP; maximum five photos on the original submission and on each subsequent update; maximum 10 MB per photo. Validate file content, not only extension or declared MIME type.

## 11. Notifications

MVP1 uses a PostgreSQL-backed Outbox pattern and a background worker for email delivery.

### Transaction and delivery flow

1. The API performs the business operation.
2. In the same PostgreSQL transaction, it persists the business change and a minimal Outbox event.
3. After commit, a background worker claims pending events and loads current recipient/request data.
4. The worker verifies account status and notification eligibility, captures the current email address for the attempt, and sends through the configured email provider.
5. Every delivery attempt and outcome is persisted separately from the Outbox event.

Email delivery is asynchronous and must never be part of the transaction that commits a maintenance or contract operation. Provider failure must not roll back the business action.

### Approved behavior

- Maintenance email events: request submitted, approved, rejected, priority changed, work started, merged, and resolved.
- A new Urgent request or a change to Urgent triggers an immediate email to the Building Administrator only. Residents receive no additional urgent email.
- Contract lifecycle emails: reminder beginning 45 days before the inclusive expiry date and repeating every 10 days through that date, expiration confirmation, early revocation, and successful renewal.
- Resident notification preferences are not configurable in MVP1; essential maintenance emails cannot be disabled.
- The Outbox payload contains only event metadata and identifiers, not rendered content or unnecessary personal data.
- The worker loads current recipient data at processing time. The email address captured at the start of an attempt remains that attempt's recipient. A retry loads the latest address.
- If a recipient is no longer eligible, mark the delivery Skipped with a reason; do not automatically retry it.
- Automatic retry: five attempts total, with delays of 1, 5, 15, and 60 minutes after failures. After the fifth failed attempt, mark Failed.
- A Building Administrator may manually retry Failed notifications for their own building. Preserve prior attempts; manual retry begins a new retry cycle and creates an audit event.
- A simple administrator-only monitoring page shows notification ID, event type, related request, recipient email, status, attempt count, last attempt, and last error. It supports viewing details/attempts and retrying Failed notifications.
- Outbox events and delivery attempts are retained for 24 months from original event creation. Manual retry does not reset retention.
- The in-app maintenance request history remains the authoritative record. No general chat, messaging, or separate notification inbox is introduced.

The email provider remains an implementation choice. Delivery attempts must be idempotent where supported and must not expose portal access codes, internal audit data, or another resident's private information.

## 12. Local development

Docker Compose is approved for local development.

Expected components:
- Backend API.
- React frontend.
- PostgreSQL.
- Development file storage.

Production secrets must never be committed to Git.

## 13. Testing strategy

### Unit tests
- Business rules.
- Contract rules.
- Membership rules.
- Request status transitions according to the approved MVP1 rules: duplicate merging is permitted only before the duplicate is Resolved or Rejected; Resolved and Rejected are terminal; resident cancellation and reopening are not supported.

### Integration tests
- PostgreSQL constraints.
- Database transactions.
- Repository behavior.

### API tests
- Authentication.
- Role authorization.
- Building isolation.
- Resident request ownership.

### Security and authorization tests
- Cross-building access attempts.
- Access to another resident's private requests.
- A linked resident can access resident-visible master-request details.
- An unlinked resident cannot access master-request details.
- A linked resident cannot access another resident's duplicate submission.
- Master attachment access is independently authorized.
- Duplicate-request attachment access is independently restricted.
- Administrative audit events and security metadata cannot be retrieved through shared request access.
- Concurrent membership approval cannot create multiple Approved
  memberships for the same Contract ID.
- Unauthorized attachment retrieval.

### End-to-end tests
- Resident registration and membership.
- Request submission.
- Administrator request processing.
- Duplicate merging.
- Resident cannot cancel; resolved requests cannot be reopened.
- Duplicate merge eligibility is enforced for Submitted, Under Review, Approved, and In Progress duplicate requests.

## 14. Observability and operations

MVP1 should include:
- Structured logs.
- Request/correlation IDs.
- Health endpoints.
- Error tracking.
- Database backup and restore procedures.
- Basic service health visibility.

Specific SLOs, RPO/RTO, retention, and monitoring providers remain open.

## 15. Architecture decision register

| ID | Decision | Status |
|---|---|---|
| ADR-001 | .NET 10 / ASP.NET Core | Approved |
| ADR-002 | React + TypeScript | Approved |
| ADR-003 | PostgreSQL | Approved |
| ADR-004 | Docker Compose for local development | Approved |
| ADR-005 | Modular monolith | Proposed |
| ADR-006 | REST API under /api/v1 | Proposed |
| ADR-007 | Object storage for photos | Proposed |
| ADR-008 | Microsoft Entra External ID as the planned customer identity provider; tenant provisioning and provider integration deferred until Azure subscription availability | Approved direction; implementation deferred |
| ADR-009 | Production hosting and Azure services | Open |
| ADR-010 | Notification provider | Open |
| ADR-011 | PostgreSQL Outbox and background notification worker | Approved |
| ADR-012 | SQL-first schema management with EF Core data access | Approved |

## 16. Related documentation

- [Product Roadmap — MVP2 to MVP5](../product-roadmap.md)
- [MVP1 Scope](mvp1-scope.md)
- [Feature Catalogue](feature-catalogue.md)
- [Business Rules](business-rules.md)
- [ERD](erd.md)
