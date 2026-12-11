
# BlueSky — MVP1 Business Rules

**Version:** 1.1  
**Status:** Confirmed decisions and open questions  
**Date:** 2026-11-21

## 1. Status definitions

- **Confirmed:** Explicitly approved for MVP1.
- **Proposed:** Recommended, but not approved.
- **Open:** Requires a decision.

## 2. Roles and building management

| ID | Business rule | Status |
|---|---|---|
| BR-001 | MVP1 has Platform Administrator, Building Administrator, and Resident roles. | Confirmed |
| BR-002 | Each building has exactly one Building Administrator. | Confirmed |
| BR-003 | Platform Administrator manually creates buildings and assigns administrators. | Confirmed |
| BR-004 | Self-service building creation is excluded. | Confirmed |
| BR-005 | Sub-administrators, delegation, and additional building staff roles are excluded. | Confirmed |
| BR-006 | A building must have exactly one active Building Administrator assignment. | Confirmed |
| BR-007 | A Building Administrator replacement must close the previous assignment and create the new assignment atomically. | Confirmed |
| BR-008 | Historical administrator assignments must be retained with their effective dates. | Confirmed |
| BR-009 | Two Building Administrator assignments for the same building must never overlap. | Confirmed |

## 3. Building structure and assets

| ID | Business rule | Status |
|---|---|---|
| BR-010 | Building hierarchy is Building → Floor → Apartment. | Confirmed |
| BR-011 | Building Administrator manages floors and apartments. | Confirmed |
| BR-012 | Parking spaces are independent assets. | Confirmed |
| BR-013 | Storage units are independent assets. | Confirmed |
| BR-014 | Every contract belongs to exactly one apartment. | Confirmed |
| BR-015 | An apartment may have only one active contract at a time. | Confirmed |
| BR-016 | A contract may have zero, one, or multiple parking assignments. | Confirmed |
| BR-017 | A contract may have zero, one, or multiple storage assignments. | Confirmed |
| BR-018 | Building Administrator manages asset assignments. | Confirmed |
| BR-019 | Register all physical assets in one building-scoped asset registry. Each asset belongs directly to one building, has a case-insensitively unique asset code within that building, and has an approved asset type, category, and status. In MVP1, only ParkingSpace and StorageUnit asset types may be assigned to contracts; General assets are inventory-only. | Confirmed |

## 4. Contracts and membership

| ID | Business rule | Status |
|---|---|---|
| BR-020 | Contract IDs are issued and maintained by the management company. | Confirmed |
| BR-021 | Every new contract receives a new Contract ID. | Confirmed |
| BR-022 | Contract IDs are never reused. | Confirmed |
| BR-023 | Expired or revoked contracts cannot authorize new membership. | Confirmed |
| BR-024 | Historical contract records must be preserved. | Confirmed |
| BR-025 | Exactly one contract holder is supported per contract. | Confirmed |
| BR-038 | One resident account may hold multiple contracts. | Confirmed |
| BR-039 | A resident membership request must be verified and approved by the Building Administrator before an account invitation is issued. | Confirmed |
| BR-122 | The Building Administrator may verify and approve/reject membership requests only for their own building. | Confirmed |
| BR-123 | BlueSky sends a resident account invitation only after the Building Administrator approves an eligible contract-backed membership request. | Confirmed |
| BR-124 | The resident must accept the invitation and authenticate through Microsoft Entra External ID before the external identity is linked to the pre-approved local account. | Confirmed |
| BR-125 | External identity linking uses the validated exact issuer + subject pair; email is not an identity key and must not be used to link accounts. | Confirmed |
| BR-126 | A successful external login alone must not create a local account, approve membership, or grant building access; unknown identities are denied. | Confirmed |
| BR-127 | The Platform Administrator creates/invites Building Administrator accounts and assigns them to buildings; Building Administrators may invite residents only within their own building. | Confirmed |
| BR-128 | A resident may submit a pre-account membership request containing the selected building, Contract ID, full name, contact email, and contact mobile. | Confirmed |
| BR-129 | The Building Administrator must verify both the Contract ID and the submitted full name against the building's management records before approving a membership request. | Confirmed |
| BR-130 | Contact email and contact mobile are contact details only; neither is an identity credential or a basis for account linking or building authorization. | Confirmed |
| BR-131 | If a membership request's building has no currently effective Building Administrator assignment, BlueSky must retain the request as Pending and escalate it to the Platform Administrator; it must not discard the request or route it to an arbitrary administrator. | Confirmed |
| BR-132 | A submitted pre-account membership request starts in the `EmailVerificationPending` state and does not create a user account, membership approval, or building access. | Confirmed |
| BR-133 | The requester must verify the submitted contact email before the membership request becomes visible or reviewable by a Building Administrator. | Confirmed |
| BR-134 | Successful email verification changes the request state to `Pending`; only then may BlueSky route it to the currently effective Building Administrator for the selected building. | Confirmed |
| BR-135 | Email verification proves access to the submitted mailbox only; it does not prove identity, Contract ID ownership, contract eligibility, membership approval, or authorization. Email must not be used as an identity key. | Confirmed |
| BR-136 | Membership-request email verification links are valid for 24 hours from issuance and are single-use. | Confirmed |
| BR-137 | A resident may request at most one verification-email resend per hour; the cooldown begins with the last successfully issued email, including the initial email. A failed send does not start or reset the cooldown. | Confirmed |
| BR-138 | Issuing a replacement verification link immediately invalidates every earlier link for the same membership request. | Confirmed |
| BR-139 | The resend rate limit applies to resend requests, not link-opening or link-validation attempts; invalid link attempts do not consume the resend allowance. | Confirmed |
| BR-140 | Verification tokens must be generated with a cryptographically secure random-number generator and at least 256 bits of entropy; PostgreSQL stores only a cryptographic hash, never the raw token. Raw tokens must not be written to logs, telemetry, or error messages. | Confirmed |
| BR-141 | A resident account invitation is valid for seven days from successful issuance and must be rejected at or after its expiry instant, even if unused; expiry does not change the underlying membership decision or delete the membership. | Confirmed |
| BR-142 | A resident account invitation is single-use: successful acceptance permanently consumes its token; unsuccessful or incomplete acceptance does not consume it, and token consumption plus account activation must be atomic to prevent concurrent duplicate activation. | Confirmed |
| BR-143 | A resident may request at most one invitation resend per hour; the cooldown starts from the last successfully issued invitation email, including the initial invitation, and a failed send does not start or reset it. | Confirmed |
| BR-144 | Successfully issuing a replacement invitation immediately invalidates all earlier invitation links for the same account invitation and starts a new seven-day validity period; resending does not change membership approval, account status, or building access. | Confirmed |
| BR-145 | Immediately revoke any outstanding resident account invitation when its membership is rejected or revoked, its associated contract expires or is revoked, or its local user account is administratively disabled. A token must not be accepted after invitation revocation, even if its original expiry time has not been reached. | Confirmed |
| BR-146 | When an existing contract is renewed and the renewal is recorded before its expiry boundary (local midnight at the start of the day after the inclusive `valid_to` date), preserve the existing Approved membership without a new membership request, repeat email verification, or repeat administrator approval. Building access remains continuous if the account and membership are otherwise active; an outstanding invitation is not revoked due solely to the superseded expiry date. | Confirmed |
| BR-147 | If a contract expires before a replacement/new contract is recorded, the resident must submit a new membership request for the new contract, verify the contact email again, and obtain fresh Building Administrator verification of the new Contract ID and full name plus a new membership approval. A prior expired/revoked contract cannot authorize access. Issue a new account invitation only when the resident has not already activated the local account and the previous invitation is revoked or otherwise invalid. | Confirmed |
| BR-148 | Every public pre-account membership-request submission must pass server-side CAPTCHA validation before the request is accepted; missing or invalid CAPTCHA validation is rejected. CAPTCHA is an anti-automation control and does not establish identity, email ownership, contract ownership, membership approval, or authorization. | Confirmed |
| BR-149 | Collect the resident's mobile number as an unverified contact detail in MVP1; do not require SMS OTP/mobile ownership verification. A mobile number is not identity evidence or a basis for contract ownership, membership approval, or authorization. | Confirmed |
| BR-150 | Allow only one active membership request per Contract ID across `EmailVerificationPending` and `Pending` (including administrator review). A duplicate submission must not create another request and must return the neutral message “A request for this contract is already being processed.” Preserve Rejected and Revoked requests as history; a new request may be submitted after rejection or revocation through the normal verification and approval process. | Confirmed |
| BR-151 | After a membership request is Rejected, the resident may submit a new request immediately; no mandatory waiting period applies. The new request must pass CAPTCHA and email verification again and receive fresh Building Administrator review, including verification of the Contract ID and full name. Preserve the rejected request as history. | Confirmed |
| BR-152 | A resident may withdraw their own `EmailVerificationPending` or `Pending` membership request. Withdrawal sets terminal status `Withdrawn`, preserves the record as history, invalidates outstanding verification links, and releases the Contract ID for a later request. An unverified `EmailVerificationPending` request automatically becomes terminal `Expired` seven days after creation; preserve it, invalidate its link, and release the Contract ID. `Pending` requests do not expire automatically and remain pending until administrator decision or resident withdrawal. | Confirmed |
| BR-153 | Before email verification, the resident may correct the request email or mobile; changing email restarts verification for the new address. After email verification but before approval, changing email requires verification of the new address before administrator review can proceed. Mobile changes do not require verification. After approval, contact details may only be changed through an authenticated, authorized account/profile workflow, not the public request form. No SMS verification is required in MVP1. | Confirmed |
| BR-154 | Send resident email notifications for email-verification requests, membership approval/rejection, invitation issuance/resend/revocation, request withdrawal/automatic expiry, and contract expiry approaching/expiry. Notify the currently assigned Building Administrator by email when a verified request becomes `Pending` for their building; do not notify administrators about unverified requests. Public responses must not disclose whether a Contract ID, full name, or management record matched. Email notifications are not identity or authorization evidence. Contract-expiry reminder timing and cadence are specified in BR-155; delivery/retry behavior is specified in BR-157. | Confirmed |
| BR-155 | Notify residents about contract expiry beginning 60 days before the recorded expiry date, then repeat every 10 days until the expiry date. Use the current contract expiry date and suppress reminders made stale by a recorded renewal or expiry-date change. | Confirmed |
| BR-156 | Do not apply an automatic retention period or automatic deletion/anonymization policy to membership requests in MVP1. Retain membership-request records until a separate retention policy is explicitly approved. | Confirmed |
| BR-158 | A pre-account membership request must be manageable only through a separate cryptographically secure request-management link sent to its submitted contact email. The link is scoped to that single request and permits only approved pre-account actions; it is not an authentication credential and must not create an account, verify contract ownership, approve membership, or grant building access. Persist only a cryptographic token hash and never log the raw token. Each link is valid for seven days from successful issuance and is reusable for permitted actions until expiry, replacement, or request terminalization; it is not single-use. Issuing a replacement link immediately invalidates the previous link for that request. Revoke access when the request becomes terminal. | Confirmed |
| BR-159 | Allow at most one replacement request-management link email per hour. Measure the cooldown from the last successfully issued management-link email, including the initial link email. A failed email send does not start or reset the cooldown. Reject replacement requests within the cooldown and permit them at or after one hour; link-opening and token-validation attempts do not consume the resend allowance. | Confirmed |
| BR-160 | Issue the initial request-management link immediately after CAPTCHA validation and successful creation of the pre-account membership request; do not wait for email verification. Send it separately from the email-verification link. It is usable for permitted pre-account actions while the request is `EmailVerificationPending`, but does not verify the email address or permit administrator review, account creation, membership approval, or building access. | Confirmed |
| BR-161 | A Contract ID must be unique within its building. The same Contract ID may be used in a different building, but BlueSky must not register it for another contract or allow more than one active membership request with that Contract ID in the same building. Do not enforce global uniqueness across BlueSky. | Confirmed |
| BR-162 | Compare Contract IDs after trimming leading and trailing whitespace and applying case-insensitive comparison. Preserve the submitted/original value for display and audit; enforce building-scoped uniqueness using the normalized value. | Confirmed |
| BR-163 | A Contract ID must contain one or more ASCII English letters (`A-Z`, `a-z`) and/or digits (`0-9`) only. Reject internal whitespace, hyphens, punctuation, and non-ASCII letters. Trim leading/trailing whitespace before validation; use the trimmed uppercase ASCII value for case-insensitive uniqueness comparison. | Confirmed |
| BR-164 | In MVP1, each registered contract may be associated with only one primary resident account. The same contract cannot authorize membership for multiple resident accounts. Household/family-member access under one contract is excluded from MVP1 and requires a separately approved future feature. | Confirmed |
| BR-165 | In MVP1, a resident account may be associated with at most one contract within the same building. The same resident may hold a contract in another building. Reject a second contract-to-resident association within the same building. | Confirmed |
| BR-166 | Every successful contract renewal must be saved as a separate immutable renewal-history record containing the previous expiry date, new expiry date, renewal timestamp, and responsible actor. Update the contract's current expiry and insert its renewal-history record atomically; preserve all earlier renewal records without overwrite or deletion. | Confirmed |
| BR-167 | Contract lifecycle statuses are `Scheduled`, `Active`, `Expired`, and `Revoked`. `valid_from` and `valid_to` are building-local calendar dates, with `valid_to` inclusive. The system determines `Scheduled` before `valid_from`, `Active` from `valid_from` through `valid_to` inclusive, and `Expired` beginning at local midnight on the day after `valid_to`, using the building's configured time zone. An authorized Building Administrator may revoke a contract before its expiry boundary; revocation requires a timestamp, actor, and reason and is terminal. A revoked contract cannot be reactivated by date changes or renewal. | Confirmed |
| BR-157 | Treat an email as successfully dispatched when the configured provider accepts the send request; provider acceptance does not prove inbox delivery or reading, and retries stop after acceptance. If the provider rejects the request or reports it was not accepted, retry every six hours for up to 24 hours. If no provider acceptance occurs within that window, create an in-app failure alert for the relevant user(s): the initiating Building Administrator for administrator-originated email, the affected resident for resident-facing lifecycle/contract email, or the responsible Platform Administrator for Platform Administrator operations. Notify all directly responsible users when applicable and do not expose unrelated users' personal data. | Confirmed |
| BR-168 | Asset types are General, ParkingSpace, and StorageUnit; categories are Infrastructure, Safety, Electrical, Mechanical, IT, Furniture, Appliance, and Other; statuses are Active, UnderMaintenance, Inactive, and Retired. Category is independent of asset type. | Confirmed |

**Lifecycle implementation note:** BR-168 defines the allowed status values, not a transition matrix or a terminal rule for `Retired`. Until a separate rule is approved, an authorized Building Administrator may set an asset to any of the four allowed statuses. Each actual change is retained in append-only `asset_status_history`.
| BR-026 | Spouse and household accounts are excluded from MVP1. | Confirmed |
| BR-027 | Registration and building membership are separate processes. | Confirmed |
| BR-028 | Contract ID must be verified against management records. | Confirmed |
| BR-029 | Contract ID alone does not grant building access. | Confirmed |
| BR-030 | Membership statuses are Pending, Approved, Rejected, and Revoked. | Confirmed |
| BR-031 | Building access requires both an Approved membership and an eligible contract. Contract expiry or revocation removes building access. | Confirmed |
| BR-032 | The user account may remain active after membership revocation. | Confirmed |
| BR-033 | National ID collection is not a default MVP1 requirement. | Confirmed |
| BR-034 | A Contract ID may have at most one Approved membership at a time. | Confirmed |
| BR-035 | Rejected and revoked membership attempts must be retained as historical records. | Confirmed |
| BR-036 | Multiple historical membership attempts may reference the same Contract ID. | Confirmed |
| BR-037 | The system must enforce at most one Approved membership per Contract ID, including during concurrent approval attempts. | Confirmed |

**Confirmed:** Contract expiry or revocation removes building access immediately. The membership record remains Approved as historical status; every access decision must also verify that the contract is eligible and active.
## 5. Maintenance requests

| ID | Business rule | Status |
|---|---|---|
| BR-040 | A request includes description, category, location, and optional photos. | Confirmed |
| BR-041 | Residents can report apartment/private-area problems. | Confirmed |
| BR-042 | Residents can report common-area problems. | Confirmed |
| BR-043 | Common-area requests do not require an apartment number. | Confirmed |
| BR-044 | Reported problem location is separate from registered apartment. | Confirmed |
| BR-045 | Building Administrator manages the maintenance lifecycle. | Confirmed |
| BR-046 | Rejection requires a reason. | Confirmed |
| BR-047 | Only Building Administrator assigns or changes priority. | Confirmed |
| BR-048 | Priority levels are Low, Normal, High, and Urgent; Urgent is reserved exclusively for immediate safety risk. | Confirmed |
| BR-049 | Residents can view the priority of their own requests. | Confirmed |
| BR-050 | Original request submission content is immutable after submission. | Confirmed |
| BR-051 | Residents cannot edit or delete the original submission. | Confirmed |
| BR-052 | Residents can add append-only comments and photos to non-terminal requests. | Confirmed |
| BR-053 | Every supplementary update preserves author and timestamp and is visible to authorized residents under merge-sharing rules. | Confirmed |
| BR-054 | Building Administrators can add append-only comments and photos to non-terminal requests; no internal notes are supported. | Confirmed |
| BR-055 | Administrative audit events are separate from resident-visible request history and are never exposed to residents. | Confirmed |
| BR-056 | Every maintenance request must have exactly one reported problem location. | Confirmed |
| BR-057 | A private-area location must reference the relevant apartment. | Confirmed |
| BR-058 | A common-area location must identify a valid common-area type. | Confirmed |
| BR-059 | A common-area location must not require an apartment reference. | Confirmed |
| BR-074 | Residents may report private-area problems only in their own contracted apartment or common-area problems. | Confirmed |
| BR-075 | Residents cannot report problems inside another resident's private apartment. | Confirmed |
| BR-076 | Residents cannot cancel maintenance requests in MVP1. | Confirmed |
| BR-077 | Resolved requests cannot be reopened in MVP1; recurring problems require a new request. | Confirmed |
| BR-078 | Duplicate requests may be merged only while the duplicate is not Resolved or Rejected. | Confirmed |

## 6. Request status and merging

Current status vocabulary:

- Submitted
- Under Review
- Approved
- In Progress
- Resolved
- Rejected
- Merged

| ID | Business rule | Status |
|---|---|---|
| BR-060 | Building Administrator can merge duplicate requests. | Confirmed |
| BR-061 | One request becomes the master request. | Confirmed |
| BR-062 | Duplicate requests are linked to the master. | Confirmed |
| BR-063 | Original request IDs and histories are preserved. | Confirmed |
| BR-064 | Original attachments remain associated with their submissions. | Confirmed |
| BR-065 | Merged is a terminal state for a duplicate request. | Confirmed |
| BR-066 | All resident-visible details of a master request are shared with every resident linked to that master through a duplicate merge. | Confirmed |
| BR-067 | Shared master-request details include its original description, original photos, status, priority, resident-visible master updates, and resolution details. | Confirmed |
| BR-068 | Only resident-visible updates belonging to the master request are shared with linked residents. | Confirmed |
| BR-069 | Updates belonging to duplicate requests remain private to their respective submitters and authorized administrators. | Confirmed |
| BR-070 | Administrative audit events and security metadata are never shared with residents, including residents linked through duplicate merging. | Confirmed |
| BR-071 | Master-request submitter identity and contact information remain private to other residents. | Confirmed |
| BR-072 | Original descriptions, photos, and updates belonging to duplicate requests remain private to their respective submitters and authorized administrators. | Confirmed |
| BR-073 | Administrative audit records and security metadata are never visible to residents through shared request access. | Confirmed |

### Status transition rules

The following MVP1 lifecycle constraints are confirmed. Other status changes must be implemented only through the defined administrator workflow operations, not arbitrary client updates.

**Confirmed MVP1 transition constraints:**
- Duplicate requests may be merged only from Submitted, Under Review, Approved, or In Progress.
- Resolved, Rejected, and Merged are terminal states.
- Residents cannot cancel requests.
- Resolved requests cannot be reopened; a recurring problem is submitted as a new request.
- The master request retains its current status when a duplicate is merged.

A Merged request is terminal for the duplicate record. A duplicate may be merged only from Submitted, Under Review, Approved, or In Progress. Resolved and Rejected requests cannot be merged. The master request retains its own status and history.

## 7. Maintenance categories

| ID | Business rule | Status |
|---|---|---|
| BR-080 | Categories are configurable per building. | Confirmed |
| BR-081 | Default categories are provided. | Confirmed |
| BR-082 | Other / Not sure is always available. | Confirmed |
| BR-083 | Building Administrator can create and edit categories. | Confirmed |
| BR-084 | Building Administrator can enable, disable, and reorder categories. | Confirmed |
| BR-085 | Historical requests preserve their original category. | Confirmed |
| BR-086 | Categories referenced by historical requests should be disabled rather than deleted. | Confirmed |

Initial categories:
1. Elevator and lifts
2. Plumbing and water
3. Electrical systems
4. Heating and ventilation
5. Cleaning and common areas
6. Structural and general maintenance
7. Other / Not sure

## 8. Attachments and notifications

| ID | Business rule | Status |
|---|---|---|
| BR-090 | Multiple photos are supported. | Confirmed |
| BR-091 | Video uploads are excluded. | Confirmed |
| BR-092 | JPEG, PNG, and WebP are the accepted image formats. | Confirmed |
| BR-093 | Original submission and each subsequent update may contain at most five photos, each no larger than 10 MB. | Confirmed |
| BR-094 | Accepted photo formats are JPEG, PNG, and WebP. | Confirmed |
| BR-095 | Notifications are limited to maintenance-related events. | Confirmed |
| BR-096 | General messaging and announcements are excluded. | Confirmed |
| BR-097 | Notifications must not expose administrative audit data or other residents' private data. | Confirmed |
| BR-098 | Uploaded files must be validated using file content, not only filename or declared MIME type. | Confirmed |
| BR-099 | Attachments must not be publicly accessible by default. | Confirmed |
| BR-110 | Every attachment retrieval must perform backend authorization. | Confirmed |
| BR-111 | MVP1 maintenance notifications are delivered by email. | Confirmed |
| BR-112 | Email notifications are generated for submission, approval/rejection, priority changes, work starting, merging, and resolution. | Confirmed |
| BR-114 | A new Urgent request or a priority change to Urgent immediately emails the Building Administrator only. | Confirmed |
| BR-115 | Residents cannot disable essential maintenance emails in MVP1. | Confirmed |
| BR-116 | Maintenance email events are written to a PostgreSQL Outbox in the same transaction as the business change and sent asynchronously after commit. | Confirmed |
| BR-117 | Outbox delivery uses five automatic attempts with delays of 1, 5, 15, and 60 minutes; Failed notifications may be manually retried by the Building Administrator for that building. | Confirmed |
| BR-118 | Notification payloads contain minimal identifiers/metadata; the worker loads current recipient data at processing time. | Confirmed |
| BR-119 | Ineligible recipients are marked Skipped with a reason and are not automatically retried. | Confirmed |
| BR-120 | Each delivery attempt records the email address captured at attempt start; a later retry resolves the current address again. | Confirmed |
| BR-121 | Notification monitoring and manual retry are restricted to the Building Administrator of the associated building. | Confirmed |
| BR-113 | Resolution photos are optional. | Confirmed |

## 9. Security and audit

| ID | Business rule | Status |
|---|---|---|
| BR-100 | Contract IDs must not be visible to other residents. | Confirmed |
| BR-101 | Contract verification attempts should be auditable. | Confirmed |
| BR-102 | Membership decisions should be auditable. | Confirmed |
| BR-103 | Backend authorization is mandatory. | Confirmed |
| BR-104 | Building-level data isolation is mandatory. | Confirmed |
| BR-105 | Resident-level access restrictions are mandatory. | Confirmed |
| BR-106 | Important administrative and maintenance actions are audited. | Confirmed |
| BR-107 | Exact audit-event retention period remains open; notification events and delivery attempts are retained for 24 months from original event creation. | Confirmed |

## 10. Deferred decisions

1. Can one parking space be assigned to multiple active contracts?
2. Can one storage unit be assigned to multiple active contracts?
3. What are the exact data and audit retention periods?
4. Which email delivery provider will be used?

These decisions do not block the MVP1 maintenance workflow baseline. Do not silently expand scope to resolve them. Until decisions 1 and 2 are approved, Step 4.8 does not enforce an asset-wide exclusivity rule across different contracts; it only prevents duplicate open assignments for the same asset-and-contract pair. Assignment periods must be contained in the contract's inclusive validity period.

## 11. Implementation requirements

- Enforce confirmed rules in backend logic.
- Use database constraints for important data invariants where practical.
- Never rely on frontend checks as the only authorization control.
- Preserve historical records.
- Record changes to important business data.
- Update this document when a business decision changes.

## 12. Related documentation

- [MVP1 Scope](mvp1-scope.md)
- [Feature Catalogue](feature-catalogue.md)
- [Architecture](architecture.md)
- [ERD](erd.md)
