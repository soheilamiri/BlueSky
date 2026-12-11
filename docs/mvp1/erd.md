# BlueSky — MVP1 Entity Relationship Model

**Version:** 1.5  
**Status:** Logical data model; physical PostgreSQL design baseline  
**Date:** 2026-12-11

## 1. Purpose and design principles

This document translates the approved MVP1 business rules into a logical relational model. It is the basis for the later PostgreSQL migration design; it is not itself a migration.

Design principles:
- Preserve business history rather than overwriting or deleting it.
- Enforce tenant/building isolation in backend authorization and with relational constraints where practical.
- Use PostgreSQL transactions for multi-record business operations.
- Keep resident-visible maintenance history separate from administrative audit history.
- Use an Outbox pattern for reliable asynchronous email delivery.
- Store photo binaries in private object storage; PostgreSQL stores metadata and ownership.
- Do not introduce chat, general messaging, configurable notification preferences, or microservices.

## 2. Core entity groups

### 2.1 Identity, building, and physical structure

Identity mapping rules:
- `user_external_identities` maps a local BlueSky user to one or more external identities.
- The exact `(issuer, subject)` pair is unique and case-sensitive.
- Email is a contact attribute, not an external identity key. Never auto-link accounts by matching email.
- Identity mappings are created only after the external identity has been authenticated and its issuer/subject claims validated by a trusted authentication layer.

| Entity | Purpose | Important attributes |
|---|---|---|
| users | Local BlueSky account | id, email, email_verified_at, status, created_at |
| user_external_identities | External identity mapping | id, user_id, issuer, subject, created_at |
| physical_addresses | Physical street address | id, address fields |
| buildings | Managed building | id, physical_address_id, building_plate_number, name, status, timezone |
| building_entrances | Entrances belonging to one building | id, building_id, name, portal_access_code_secret_reference |
| building_admin_assignments | Current and historical administrator assignment | id, building_id, user_id, effective_from, effective_to |
| floors | Floors within a building | id, building_id, floor_label |
| apartments | Apartments on a floor | id, floor_id, apartment_number, status |

MVP1 authorization cardinality decisions:
- Exactly one active Platform Administrator must exist globally through MVP1–MVP4; the founder/operator is the initial Platform Administrator. Multiple active Platform Administrators may be permitted in MVP5 or MVP6, subject to a deliberate policy and authorization change.
- A Platform Administrator transfer closes the outgoing assignment and creates the incoming assignment atomically; the platform must never have zero or two active Platform Administrators while the single-admin policy is in force.
- Exactly one active Building Administrator exists per building in MVP1. Multiple active Building Administrators per building are planned for MVP3 or MVP4.
- A separate Platform Operator role for future service-desk support is planned, but is not an MVP1 role and is distinct from Platform Administrator.
- Preserve assignment history for all administrator roles.

These are approved business-policy decisions, not approval of a physical platform-role schema. A PostgreSQL temporal exclusion constraint is the approved approach for preventing overlapping Platform Administrator assignment periods while the single-admin policy applies. An exclusion constraint alone cannot guarantee that at least one administrator always exists; an atomic replacement workflow and restricted mutation path must prevent a vacancy. This ERD intentionally does not define a platform-role assignment table or its exact constraints. The table structure, role-assignment history model, and detailed database enforcement remain open for separate design review.

**Building Administrator database evolution:**
- MVP1's current temporal exclusion constraint is scoped to `building_id`, so overlapping active assignments for the same building are prevented.
- Before enabling multiple active Building Administrators in MVP3 or MVP4, a numbered SQL migration must replace that constraint with a temporal exclusion constraint scoped to `(building_id, user_id)`. Different users may then have overlapping assignments for one building, while one user's own assignment periods for that building cannot overlap.
- The API authorization model must recognize all currently effective Building Administrator assignments after that migration. The MVP1 single-administrator rule remains enforced by the existing database constraint until the planned migration is applied.

A physical address may contain multiple buildings. A building belongs to exactly one physical address. Building plate number is unique within the physical address, not globally. Each building may have multiple entrances. Portal access codes are secrets: store using an appropriate secret-protection mechanism, restrict access, audit changes, and never include them in ordinary resident API responses.

Floor label and apartment-number formats remain implementation decisions. Do not infer that apartments are associated with entrances; that relationship has not been approved.

### 2.2 Contracts, memberships, and assets

| Entity | Purpose | Important attributes |
|---|---|---|
| contract_issuers | Scope for externally issued Contract IDs | id, name |
| contracts | Contract for exactly one apartment and at most one primary resident account | id, building_id, issuer_id, contract_id, normalized_contract_id, apartment_id, nullable holder_user_id, valid_from, inclusive valid_to, status, nullable revoked_at, nullable revoked_by_user_id, nullable revocation_reason, created_at, updated_at |
| contract_renewal_history | One immutable record for every successful contract renewal event | id, contract_id, previous_valid_to, new_valid_to, renewed_at, renewed_by_user_id |
| membership_requests | Pre-account request and administrator decision history | id, building_id, submitted contract ID and normalized value, nullable contract_id after verification/approval, submitted full name/contact details, request status, submission/email-verification/review/terminal timestamps, reviewer, rejection reason |
| membership_request_history | Append-only request lifecycle history | id, membership_request_id, actor/reference, action, old_status, new_status, created_at |
| membership_request_access_tokens | Hashed, request-scoped pre-account management capability | id, membership_request_id, token_hash, issued_at, expires_at, revoked_at |
| building_memberships | Activated resident-to-building membership/access record | id, user_id, building_id, contract reference, status, activated_at, revoked_at |
| assets | Unified building-scoped registry for general assets, parking spaces, and storage units | id, building_id, asset_code, normalized_asset_code, name, asset_type, category, description, status, created_at, updated_at |
| asset_status_history | Append-only audit history of actual asset lifecycle status changes | id, building_id, asset_id, previous_status, new_status, changed_by_user_id, changed_at |
| contract_parking_assignments | Historical contract-to-parking assignments; references an asset whose asset_type is ParkingSpace | id, building_id, contract_id, parking_space_id (assets.id), valid_from, nullable valid_to, created_at |
| contract_storage_assignments | Historical contract-to-storage assignments; references an asset whose asset_type is StorageUnit | id, building_id, contract_id, storage_unit_id (assets.id), valid_from, nullable valid_to, created_at |

Rules:
- Contract ID must be unique within its building. Enforce uniqueness using `(building_id, contract_id)` for registered contracts and prevent more than one active membership request for the same Contract ID within the same building. The same Contract ID may exist in different buildings. Do not enforce global uniqueness across BlueSky. Contract IDs are not reused for a different contract within the same building. Normalize Contract ID for comparison by trimming leading and trailing whitespace and comparing case-insensitively. Preserve the submitted/original value for display and audit, but enforce uniqueness against its normalized form within the building. Contract IDs may contain only ASCII English letters (`A-Z`, `a-z`) and digits (`0-9`), with at least one character; reject internal whitespace, hyphens, and all other characters. The normalized comparison value is the trimmed value converted to uppercase using invariant/ASCII rules.
- Each contract may be associated with at most one primary resident account in MVP1; `holder_user_id` remains nullable until an approved resident invitation is accepted, then identifies the sole account holder. A resident account may hold at most one contract within the same building. Enforce both directions with a unique constraint/index on the contract's non-null holder and a building-scoped unique index on `(building_id, holder_user_id)` for non-null holders. The same resident account may hold a contract in a different building. A Contract ID cannot be used to establish building membership for multiple resident accounts. Household/family member access under one contract is outside MVP1 and requires a separately approved future feature.
- Each contract has exactly one holder and one apartment. A user may hold multiple contracts.
- Contract states are `Scheduled`, `Active`, `Expired`, and `Revoked`. Renewal is an operation recorded in `contract_renewal_history`, not a status. `valid_from` and `valid_to` are building-local calendar dates, and `valid_to` is inclusive: before the local date `valid_from`, status is `Scheduled`; from `valid_from` through `valid_to`, inclusive, status is `Active`; beginning at local midnight on the day after `valid_to`, status is `Expired`. Convert the current instant to the building's configured time zone before evaluating the date-driven status; do not compare a date-only value directly with a UTC timestamp. `Revoked` is an explicit action by an authorized Building Administrator before the contract's expiry boundary and requires `revoked_at`, `revoked_by_user_id`, and a mandatory `revocation_reason`. `Revoked` is terminal; date changes or renewals must not reactivate it. Every successful renewal must insert a separate immutable `contract_renewal_history` row. In the same database transaction, update `contracts.valid_to` to the new inclusive expiry date and insert the history row containing the previous and new expiry dates and renewal actor/time. If either operation fails, roll back both. Never overwrite or delete earlier renewal-history rows; the `contracts` row represents the current contract state, while the history table preserves each renewal event.
- Contract effective periods for the same apartment must not overlap. For database range enforcement, represent the inclusive business-date period as the half-open PostgreSQL date range `[valid_from, valid_to + 1 day)`. This allows a succeeding contract to begin on the calendar day after the prior contract's inclusive `valid_to` date. Use a transaction-safe PostgreSQL exclusion constraint or equivalent robust enforcement; do not rely only on a status-based partial unique index.
- A Scheduled contract grants no access before valid_from. Expired or Revoked contracts grant no access.
- Every registered asset belongs directly to exactly one building; asset registration does not reference a floor, apartment, or contract.
- Asset codes accept ASCII English letters and digits with single internal hyphens as separators. Compare codes case-insensitively after converting to uppercase, and enforce uniqueness within the building. The same code may be used in another building.
- Asset types are `General`, `ParkingSpace`, and `StorageUnit`. Categories are `Infrastructure`, `Safety`, `Electrical`, `Mechanical`, `IT`, `Furniture`, `Appliance`, and `Other`. Categories are independent of asset type.
- Asset statuses are `Active`, `UnderMaintenance`, `Inactive`, and `Retired`.
- Every actual asset status change is recorded in `asset_status_history` in the same database transaction as the `assets.status` update. Re-submitting the existing status does not create a history event. The history table is append-only; direct UPDATE, DELETE, and TRUNCATE are rejected by PostgreSQL. The actor is the authorized Building Administrator who performed the change.
- In MVP1, only `ParkingSpace` and `StorageUnit` assets are eligible for contract assignment. `General` assets are inventory-only and cannot be assigned to contracts. The assignment tables must validate asset type and same-building ownership.
- A contract may have multiple parking and storage assignments. Whether the same parking space or storage unit may be assigned to different contracts over overlapping active periods is explicitly deferred (see business-rules.md). Do not enforce an asset-wide one-active-assignment constraint until that decision is approved. Assigned assets must belong to the same building as the contract apartment.
- Asset assignment changes close the prior row by setting its inclusive `valid_to` date and create a new row; preserve history. A null `valid_to` denotes an open assignment period.
- Each assignment carries `building_id`; composite foreign keys require its contract and asset to belong to that same building. Database triggers require `ParkingSpace` in `contract_parking_assignments` and `StorageUnit` in `contract_storage_assignments`; an asset's type cannot change after assignment history exists.
- One open assignment for the same asset/contract pair is allowed. Whether the same physical asset may have overlapping open assignments to different contracts remains a deferred decision; no asset-wide uniqueness/exclusion constraint is applied until that decision is approved.
- Assignment `valid_from` must fall within the contract's validity period; PostgreSQL triggers enforce the same rule for direct writes and require a closed assignment's `valid_to` to be on/after `valid_from` and no later than the contract's inclusive `valid_to`. Assignment creation calculates effective contract lifecycle status using the building's configured timezone; Scheduled contracts may receive future-dated assignments, while Expired and Revoked contracts are rejected.
- A pre-account `membership_requests` record exists independently of `users`; it must not require a local user ID at submission. It records the request and approval workflow, while `building_memberships` represents the activated local user's access relationship after invitation acceptance. Do not treat request approval alone as an activated membership or building access.
- A separate request-scoped management capability is used for permitted pre-account actions. Store only a token hash and do not treat it as an authenticated user identity. Each link is reusable for permitted actions for seven days from successful issuance. Issuing a replacement immediately revokes the previous link for that request. Terminal request states revoke any outstanding management link. Model the expiry as `expires_at` and revocation/replacement as `revoked_at`; ensure at most one non-revoked token exists per request. Issue the initial management link immediately after the CAPTCHA-validated membership request is persisted, while it is still `EmailVerificationPending`; send it separately from the email-verification link. This timing does not verify the contact email or make the request reviewable. The exact token-row persistence and provider-acceptance timestamps must be designed so failed email sends do not start the one-hour resend cooldown.
- A contract may have at most one Approved membership at a time. Preserve Pending, Rejected, and Revoked attempts. Enforce concurrent approval safely.

### 2.3 Maintenance

| Entity | Purpose | Important attributes |
|---|---|---|
| maintenance_categories | Building-specific configurable categories | id, building_id, name, description, is_enabled, sort_order |
| maintenance_requests | Original request and current workflow state | id, building_id, submitted_by_user_id, category_id, description, status, priority, submitted_at, resolution_description, resolved_by_user_id, resolved_at, rejection_reason, rejected_by_user_id, rejected_at |
| maintenance_request_locations | Exactly one controlled problem location per request | id, maintenance_request_id, location_type, common_area_type, apartment_id |
| maintenance_request_history | Resident-visible chronological workflow history | id, maintenance_request_id, actor_user_id, action_type, old_status, new_status, old_priority, new_priority, note, created_at |
| maintenance_request_updates | Append-only supplementary comments/photos | id, maintenance_request_id, author_user_id, update_type, comment_text, created_at |
| maintenance_attachments | Photo metadata and original ownership context | id, maintenance_request_id (nullable), maintenance_request_update_id (nullable), storage_key, file_name, content_type, size_bytes, uploaded_by_user_id, created_at |
| maintenance_request_merges | Duplicate-to-master relationship | id, master_request_id, duplicate_request_id, merged_by_user_id, merged_at |

Location model:
- location_type is PrivateArea or CommonArea.
- PrivateArea requires apartment_id and requires common_area_type to be null.
- CommonArea requires common_area_type and requires apartment_id to be null.
- Common-area types: FloorCorridor, Elevator, Staircase, Parking, BuildingExterior, OtherCommonArea.
- A private-area apartment must belong to the request's building. The resident must hold an eligible contract for that apartment when submitting.
- Each request has exactly one location row. Create request and location atomically.

Priority:
- Low, Normal, High, Urgent; priority is initially null.
- Only the Building Administrator assigns or changes priority.
- Urgent is reserved exclusively for an immediate safety risk.
- Every priority change creates a history row and an audit event.

Workflow:
- Statuses: Submitted, UnderReview, Approved, InProgress, Resolved, Rejected, Merged.
- Resolved, Rejected, and Merged are terminal.
- Residents and administrators cannot add ordinary updates to terminal requests.
- Residents cannot cancel requests. Resolved requests cannot be reopened.
- Resolution requires resolution_description, resolved_by_user_id, and resolved_at. Resolution photos are optional.
- Rejection requires rejection_reason, rejected_by_user_id, and rejected_at.
- A duplicate can be merged only from Submitted, UnderReview, Approved, or InProgress. Master request retains its own status and history. A merge cannot create cycles.
- Resident-visible request history and supplementary updates are append-only. There are no internal notes and no private conversation threads.
- Residents can add a comment, photos, or both to eligible requests. Administrators can do the same for requests in their building. Each update allows at most five photos; original submission also allows at most five. Each photo is at most 10 MB and must be JPEG, PNG, or WebP. No cumulative request photo cap is imposed.
- Original submission content is immutable; supplementary updates are separate records.

Privacy and duplicate merging:
- A resident linked to a master request through a duplicate merge can see the master request's resident-visible description, attachments, status, priority, history, updates, and resolution.
- Master submitter identity/contact details remain private.
- Duplicate request descriptions, attachments, and updates remain private to their respective submitters and authorized administrators.
- Audit records and security metadata are never resident-visible.
- Attachment authorization must use original ownership context and merge-sharing rules; never infer access from a request ID alone.

### 2.4 Notifications and audit

| Entity | Purpose | Important attributes |
|---|---|---|
| notification_outbox | Durable notification event and current delivery state | id, event_type, building_id, aggregate_type, aggregate_id, recipient_user_id, payload, status, attempt_count, retry_cycle, next_attempt_at, created_at, processed_at, skip_reason |
| notification_delivery_attempts | Immutable record of each provider attempt | id, notification_outbox_id, retry_cycle, attempt_number, recipient_email, started_at, completed_at, outcome, provider_message_id, error_message, initiated_by_user_id |
| audit_events | Security and administrative audit trail | id, actor_user_id, building_id, entity_type, entity_id, action, occurred_at, before_after_data |

Notification design:
- Email is the MVP1 notification channel. In-app maintenance request history is authoritative; there is no separate general messaging or notification-preference system.
- Events include request submitted, approved, rejected, priority changed, work started, merged, and resolved. A new Urgent request or a change to Urgent sends an immediate email to the Building Administrator only. Residents receive no additional Urgent email.
- Contract lifecycle emails include the approved reminder beginning 60 days before inclusive expiry and repeating every 10 days through the expiry date, expiration confirmation, early revocation, and successful renewal notices.
- The Outbox payload is minimal: event ID/type, building ID, aggregate/request ID, recipient user ID, and event creation timestamp. Do not store rendered email bodies or unnecessary personal data in the payload.
- The worker loads current recipient data at processing time, verifies account status and eligibility, then captures the current email address for that attempt. An in-progress attempt is not interrupted by a later email change; a later retry loads the latest address.
- If the recipient is no longer eligible, mark delivery Skipped with a reason and timestamp. Skipped deliveries are not automatically retried.
- Save the business change and Outbox event in the same PostgreSQL transaction. Email sending occurs asynchronously after commit. Email failure never rolls back the business action.
- Automatic retry policy: five attempts total, with delays of 1, 5, 15, and 60 minutes after failures. After five failed attempts, status is Failed.
- Building Administrator may manually retry Failed notifications for their own building. Preserve previous attempts; manual retry starts a new retry cycle and is audited. Do not reset original event creation time or retention.
- Monitoring is available only to the Building Administrator of the associated building. It shows notification ID, event type, related request, recipient email, status, attempt count, last attempt, and last error, with detail/attempt views and manual retry for Failed records.
- Retain Outbox events and delivery attempts for 24 months from original event creation. Manual retry does not reset retention.
- Delivery attempts record the recipient email captured at the start of that attempt, outcome, timestamps, and provider error/reference where available.

Administrative audit events are separate from resident-visible maintenance_request_history. Never expose audit_events or notification delivery internals through resident APIs.

## 3. PostgreSQL implementation constraints

Implement important invariants in PostgreSQL as well as application services where practical:

1. Foreign keys must prevent cross-building relationships. For example, use composite unique keys and composite foreign keys where needed to guarantee that a request category, apartment, or asset belongs to the same building as its parent operation.
2. Use CHECK constraints for location field combinations, allowed enum/status values where appropriate, nonnegative sizes/attempt counts, and required resolution/rejection fields for terminal states.
3. Use a unique constraint on maintenance_request_locations.maintenance_request_id to enforce one location row per request.
4. Use a CHECK constraint on maintenance_attachments so exactly one of maintenance_request_id and maintenance_request_update_id is populated.
5. Use indexes for building-scoped request queues, request chronology, pending Outbox polling, and notification monitoring.
6. Use transaction-safe constraints/locking for contract non-overlap, one Approved membership per contract, and exclusive asset assignments.
7. Use unique/idempotency keys for Outbox event creation and delivery processing so retries do not create duplicate business notifications.
8. Use TIMESTAMPTZ for instants. Contract date boundaries must be evaluated in the building's configured timezone; a contract remains valid through its expiration date and becomes ineligible at the following local midnight.
9. Keep storage keys private; authorize every upload and download. Validate actual file content, not only extension or declared MIME type.
10. Preserve historical rows; use status/validity closure rather than destructive deletion for business records.

## 4. Mermaid relationship overview

```mermaid
erDiagram
    PHYSICAL_ADDRESS ||--o{ BUILDING : contains
    BUILDING ||--o{ BUILDING_ENTRANCE : has
    BUILDING ||--o{ FLOOR : contains
    FLOOR ||--o{ APARTMENT : contains
    BUILDING ||--o{ BUILDING_ADMIN_ASSIGNMENT : assignment_history
    USER ||--o{ USER_EXTERNAL_IDENTITY : authenticates_as
    USER ||--o{ BUILDING_ADMIN_ASSIGNMENT : assigned

    CONTRACT_ISSUER ||--o{ CONTRACT : issues
    APARTMENT ||--o{ CONTRACT : contract_history
    USER ||--o{ CONTRACT : holds
    CONTRACT ||--o{ CONTRACT_RENEWAL_HISTORY : renewals
    CONTRACT ||--o{ BUILDING_MEMBERSHIP : membership_attempts

    BUILDING ||--o{ PARKING_SPACE : owns
    BUILDING ||--o{ STORAGE_UNIT : owns
    CONTRACT ||--o{ CONTRACT_PARKING_ASSIGNMENT : assigned
    PARKING_SPACE ||--o{ CONTRACT_PARKING_ASSIGNMENT : history
    CONTRACT ||--o{ CONTRACT_STORAGE_ASSIGNMENT : assigned
    STORAGE_UNIT ||--o{ CONTRACT_STORAGE_ASSIGNMENT : history

    BUILDING ||--o{ MAINTENANCE_CATEGORY : configures
    BUILDING ||--o{ MAINTENANCE_REQUEST : receives
    USER ||--o{ MAINTENANCE_REQUEST : submits
    MAINTENANCE_REQUEST ||--|| MAINTENANCE_REQUEST_LOCATION : located_at
    MAINTENANCE_REQUEST ||--o{ MAINTENANCE_REQUEST_HISTORY : history
    MAINTENANCE_REQUEST ||--o{ MAINTENANCE_REQUEST_UPDATE : updates
    MAINTENANCE_REQUEST ||--o{ MAINTENANCE_ATTACHMENT : original_photos
    MAINTENANCE_REQUEST_UPDATE ||--o{ MAINTENANCE_ATTACHMENT : update_photos
    MAINTENANCE_REQUEST ||--o{ MAINTENANCE_REQUEST_MERGE : master_or_duplicate

    BUILDING ||--o{ NOTIFICATION_OUTBOX : scopes
    NOTIFICATION_OUTBOX ||--o{ NOTIFICATION_DELIVERY_ATTEMPT : attempts
    USER ||--o{ AUDIT_EVENT : acts
```

## 5. Deliberately deferred physical details

The following do not block the logical model and should be resolved during implementation without expanding MVP1:
- Exact floor-label and apartment-number formats.
- Apartment-to-entrance relationship.
- Final authentication provider and email provider.
- Exact production object-storage provider.
- Exact audit-event retention period and legal deletion policy.
- Final PostgreSQL enum-versus-lookup-table convention.
- Final index names and migration ordering.

Do not add chat, internal notes, resident-configurable notification preferences, general announcements, or a separate notification inbox to MVP1.

## 6. Related documentation

- [Product Roadmap — MVP2 to MVP5](../product-roadmap.md)
- [MVP1 Scope](mvp1-scope.md)
- [Feature Catalogue](feature-catalogue.md)
- [Business Rules](business-rules.md)
- [Architecture](architecture.md)
