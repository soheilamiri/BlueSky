
# BlueSky — MVP1 Feature Catalogue

**Version:** 1.1  
**Status:** MVP1 planning baseline  
**Date:** 2026-11-21

## 1. Priority definitions

Future-release planning is maintained in the [Product Roadmap — MVP2 to MVP5](../product-roadmap.md). Items listed as excluded or assigned to a later MVP are not part of MVP1 scope.

- **Must:** Required for MVP1.
- **Supporting:** Required technical or quality capability.
- **Excluded:** Not part of MVP1.
- **Open:** Requires a future decision.

## 2. Feature catalogue

| ID | Feature | Description | Priority | Actor |
|---|---|---|---|---|
| F-001 | Invitation-based account activation | After membership approval, activate a prepared local account through an invitation valid for seven days from successful issuance and Microsoft Entra External ID; no open self-registration or account creation from login alone | Must | Resident / System |
| F-002 | Email verification | Verify email address | Must | Resident |
| F-003 | Authentication | Authenticate through Microsoft Entra External ID; resolve the local account by validated issuer + subject | Must | All |
| F-004 | Building provisioning | Create a building manually | Must | Platform Admin |
| F-005 | Administrator assignment | Assign one Building Administrator | Must | Platform Admin |
| F-006 | Floor management | Create and maintain floors | Must | Building Admin |
| F-007 | Apartment management | Create and maintain apartments | Must | Building Admin |
| F-008 | Parking management | Manage independent parking assets | Must | Building Admin |
| F-009 | Storage management | Manage independent storage assets | Must | Building Admin |
| F-010 | Contract management | Create and maintain contracts | Must | Building Admin |
| F-055 | One-to-one contract and resident association per building | Associate each registered contract with at most one primary resident account and each resident account with at most one contract within the same building; allow the resident to hold a contract in another building; defer household/family-member access | Must | System / Building Admin |
| F-056 | Immutable contract renewal history | Save every successful renewal as a separate immutable history record with previous/new expiry, timestamp, and actor; atomically update the current contract expiry with the history insert | Must | Building Admin / System |
| F-057 | Contract status lifecycle | Automatically evaluate `Scheduled`, `Active`, and `Expired` using building-local dates with inclusive `valid_to`; allow an authorized Building Administrator to revoke a contract with a mandatory reason and audit record; never reactivate a revoked contract | Must | System / Building Admin |
| F-011 | Contract-apartment relationship | One apartment per contract; one active contract per apartment | Must | System |
| F-012 | Contract-parking relationship | Zero or multiple parking assignments | Must | System |
| F-013 | Contract-storage relationship | Zero or multiple storage assignments | Must | System |
| F-014 | Pre-account membership request | Resident submits selected building, Contract ID, full name, contact email, and contact mobile through a public form before account activation; request does not create an account or grant access | Must | Resident |
| F-046 | Duplicate membership request prevention | Enforce one active request per Contract ID; return a neutral response for duplicates, preserve rejected/revoked history, and permit a new request after rejection or revocation | Must | System |
| F-047 | Membership resubmission after rejection | Allow immediate new submission after rejection without a waiting period; require fresh CAPTCHA, email verification, and Building Administrator review while preserving the rejected request | Must | Resident / System |
| F-048 | Membership request withdrawal and expiry | Allow residents to withdraw their own EmailVerificationPending or Pending requests; automatically expire unverified requests after seven days; preserve terminal history and invalidate outstanding verification links | Must | Resident / System |
| F-049 | Membership request contact-detail correction | Allow email/mobile correction before approval; require re-verification when email changes; after approval, require authenticated account/profile workflow for contact changes; do not require SMS verification in MVP1 | Must | Resident / System |
| F-050 | Membership onboarding email notifications | Notify residents of verification, membership decisions, invitation lifecycle, request withdrawal/expiry, and contract expiry events; notify assigned Building Administrators of newly routed verified requests; keep public responses neutral and do not expose verification matches | Must | Resident / Building Admin / System |
| F-051 | Contract expiry reminder schedule | Send the resident a reminder 45 days before contract expiry and every 10 days thereafter until expiry; suppress stale reminders after a recorded renewal or expiry-date change | Must | Resident / System |
| F-052 | Membership request personal-data retention | Retain personal data for Rejected, Withdrawn, and Expired requests for two years from terminal status, then delete or irreversibly anonymize unless a documented legal retention basis applies | Must | System |
| F-054 | Secure pre-account request management | Immediately after CAPTCHA validation and request creation, send a separate request-scoped cryptographically secure management link to the submitted email without waiting for email verification; allow permitted actions while EmailVerificationPending; valid for seven days and reusable; store only a token hash; replacement immediately invalidates the prior link; terminal requests revoke access; allow at most one replacement-link email per hour, measured from the last successfully issued email including the initial email, and do not start/reset cooldown on failed sends | Must | Resident / System |
| F-053 | Email dispatch retry and in-app failure alert | Treat provider acceptance as successful dispatch and stop retries without claiming inbox delivery; retry provider-rejected/unaccepted sends every six hours for up to 24 hours, then create a role-appropriate in-app failure alert for relevant user(s) while protecting unrelated users' data | Must | System / Relevant user |
| F-045 | Unverified mobile contact collection | Collect the resident's mobile number as a contact detail; do not require SMS OTP or mobile ownership verification in MVP1 | Must | Resident / System |
| F-044 | Mandatory public-form CAPTCHA | Require successful server-side CAPTCHA validation for every public pre-account membership-request submission before acceptance; reject missing or invalid challenges | Must | System |
| F-015 | Contract verification | Verify both Contract ID and submitted full name against management records | Must | Building Admin |
| F-016 | Membership approval | Approve or reject membership after contract and full-name verification | Must | Building Admin |
| F-017 | Membership access eligibility | Remove building access when contract expires or is revoked while preserving the historical Approved membership status | Must | System/Admin |
| F-018 | Default categories | Provide initial maintenance categories | Must | System |
| F-019 | Category management | Create, edit, enable, disable, reorder | Must | Building Admin |
| F-020 | Request submission | Submit description, category, exactly one location, and optional photos | Must | Resident |
| F-021 | Request location | Require exactly one private-area or common-area problem location per request | Must | Resident |
| F-022 | Photo upload | Original submission supports up to five JPEG, PNG, or WebP photos, maximum 10 MB each | Must | Resident |
| F-023 | Request review | Review submitted requests | Must | Building Admin |
| F-024 | Request approval/rejection | Approve or reject with reason | Must | Building Admin |
| F-025 | Priority management | Assign and change priority | Must | Building Admin |
| F-026 | Status tracking | Track request lifecycle | Must | Resident/Admin |
| F-027 | Append-only request updates | Residents and Building Administrators add comments, photos, or both to non-terminal requests; no editing, deletion, threads, or chat | Must | Resident/Admin |
| F-028 | Resident-visible request history | Record status transitions and priority changes in chronological history; keep administrative audit events separate | Must | System |
| F-029 | Resolution | Record resolution and resolve request | Must | Building Admin |
| F-030 | Duplicate merging | Merge duplicates while preserving history | Must | Building Admin |
| F-031 | Shared master request | Share all resident-visible details of the master request with residents linked through duplicate merging, while protecting identities, duplicate submissions, and administrative audit data | Must | System |
| F-032 | Notifications | Send request-related notifications | Must | System |
| F-033 | Audit history | Record important administrative actions | Must | System |
| F-034 | Building authorization | Enforce building-level data isolation | Supporting | System |
| F-035 | Resident authorization | Enforce resident-level data isolation | Supporting | System |
| F-036 | Attachment authorization | Authorize attachment retrieval | Supporting | System |
| F-037 | Historical preservation | Preserve contracts, assignments, and request history | Supporting | System |
| F-038 | Automated testing | Test business rules and access controls | Supporting | Development |
| F-039 | Observability | Structured logs and health checks | Supporting | Operations |
| F-040 | Urgent notification | Immediately email the Building Administrator when a request becomes Urgent | Must | System |
| F-041 | Notification Outbox | Persist event and business change atomically; deliver asynchronously with retry and idempotency controls | Supporting | System |
| F-042 | Notification monitoring | Building Administrator views delivery state and manually retries Failed notifications for their building | Must | Building Admin |
| F-043 | Post-expiry membership re-entry | After a contract expires before a replacement is recorded, require a new membership request, email verification, and Building Administrator verification/approval for the new contract; restore access only after approval and an active eligible contract, without duplicating an already activated local account | Must | Resident / Building Admin / System |

## 3. Excluded features

| ID | Feature | Reason |
|---|---|---|
| X-001 | Payments and accounting | MVP2 |
| X-002 | General announcements | MVP3 |
| X-003 | Direct messaging/chat | Not MVP1 |
| X-004 | Contractor portal | Not MVP1 |
| X-005 | Multiple Building Administrators | One administrator per building in MVP1 |
| X-006 | Video attachments | Photos only |
| X-007 | IoT integration | MVP4 |
| X-008 | Self-service building registration | Platform provisioning only |
| X-009 | Household accounts | One contract holder per contract |

## 4. Critical acceptance criteria
- Every resident linked to a master request through duplicate merging
  can access all resident-visible details of that master request.
- The master request's original description and photos are visible
  to linked residents.
- Linked residents can view the master's status, priority, resident-visible
  updates, and resolution details.
- The identities and contact information of other residents remain private.
- Original descriptions, photos, and updates belonging to duplicate
  requests remain private to their respective submitters and authorized
  administrators.
- Administrative audit records and security metadata are never exposed
  through shared access.
- Linked residents can access master-request attachments only after
  backend authorization.
- Linked residents cannot access duplicate-request attachments belonging
  to other residents.
- A maintenance request cannot be created without exactly one problem location.
- A maintenance request cannot be associated with multiple problem locations.
- Each resident account may hold multiple contracts, but each contract has exactly one holder.
- Each photo must be JPEG, PNG, or WebP and no larger than 10 MB; the original submission and each subsequent update may contain up to five photos.
- Maintenance notifications use email for submission, approval/rejection, priority changes, work start, merge, and resolution.
- A common-area location does not require an apartment reference.

### Identity and membership
- MVP1 account onboarding is invitation-based; open self-registration and automatic account creation from login are not permitted.
- The Platform Administrator creates/invites Building Administrator accounts and assigns them to buildings.
- A Building Administrator may invite residents only within their own building.
- Resident submits a pre-account membership request through a public form with selected building, Contract ID, full name, contact email, and contact mobile; the request alone creates no account and grants no access.
- Email and mobile are contact details, not identity credentials.
- The request starts as `EmailVerificationPending`; BlueSky sends a verification link to the submitted email address.
- The request is not visible or reviewable by a Building Administrator until the resident successfully verifies the email. Successful verification proves mailbox access only, not identity, Contract ID ownership, contract eligibility, or authorization.
- After successful verification, the request changes to `Pending`. BlueSky resolves the selected building to its internal building ID and routes the request server-side to that building's currently effective Building Administrator assignment. The resident cannot select an administrator.
- Each verification link is valid for 24 hours from issuance and can be used once.
- Generate verification tokens using a cryptographically secure random-number generator with at least 256 bits of entropy.
- Store only a cryptographic hash of each token in PostgreSQL. Never persist or log the raw token; use it only to construct and send the verification URL.
- A resident may request at most one resend per hour. The cooldown starts when the last verification email is successfully issued, including the initial email; failed sends do not start or reset it.
- Issuing a replacement link invalidates all earlier links for the same request immediately.
- The hourly limit applies to resend requests, not link-opening/validation attempts. Invalid link attempts do not consume the resend allowance.
- The Building Administrator verifies both Contract ID and full name against management records, then approves or rejects the request for their own building.
- If no active Building Administrator assignment exists, the request remains Pending and is escalated to the Platform Administrator; it is not discarded or routed arbitrarily. This fallback is an approved MVP1 business rule.
- BlueSky prepares the pending local account/invitation and sends the resident invitation only after membership approval for an eligible contract.
- A resident account invitation is valid for seven days from successful issuance and is rejected at or after its expiry instant, even if unused. Expiry does not automatically approve, reject, or delete the underlying membership.
- A resident account invitation is single-use. Successful acceptance permanently consumes its token; replay from any browser or device is rejected. Failed or incomplete acceptance does not consume it. Token consumption and account activation occur atomically to prevent concurrent duplicate activation.
- A resident may request at most one invitation resend per hour, measured from the last successfully issued invitation email including the initial invitation. Failed email delivery does not start or reset the cooldown.
- Successfully issuing a replacement invitation immediately invalidates all previous invitation links for that account invitation and starts a new seven-day validity period. Resending does not change membership approval, account status, or building access.
- Immediately revoke any outstanding invitation when the associated membership is rejected or revoked, the associated contract expires or is revoked, or the local account is administratively disabled. Token validation/acceptance must check current revocation state; an unexpired but revoked token is invalid.
- If the existing contract is renewed and the renewal is recorded before expiry, preserve the Approved membership and continuous building access; do not require a new request, repeat email verification, or repeat administrator approval. Do not revoke an outstanding invitation solely because the old expiry date was replaced by the timely renewal.
- The resident accepts the invitation and authenticates through Microsoft Entra External ID; BlueSky links the validated exact issuer + subject pair to the pre-approved local account.
- Unknown external identities are denied; email alone never links accounts or establishes authorization.
- Building access requires an active local account, Approved membership, and an eligible active contract.
- A successful login alone does not create an account, approve membership, or grant building access; unknown identities are denied.
- The Platform Administrator creates/invites Building Administrator accounts and assigns them to buildings; Building Administrators may invite residents only within their own buildings.
- Resident invitation validity is approved as seven days from successful issuance. Invitation revocation, single-use behavior, token security, and resend/rate limiting are approved design requirements but are not yet implemented. Public request-form abuse controls must also be specified before implementation.
- An unverified email cannot enter Building Administrator review or complete membership activation.
- Contract ID submission creates pending membership, not automatic access.
- Only the authorized Building Administrator can approve or reject membership.
- Expired or revoked contracts cannot authorize new membership.
- Concurrent approval attempts for different membership requests referencing
  the same Contract ID cannot create more than one Approved membership.
- Rejected and revoked membership attempts remain available for authorized
  administrative review.
- A historical rejected or revoked membership does not, by itself, prevent
  a later eligible membership from being approved.

### Building and contracts
- A contract must reference exactly one apartment.
- The system prevents two active contracts for one apartment.
- A contract may have no parking or storage assignments.
- A contract may have multiple parking and storage assignments.

### Maintenance
- A resident can report a private-area problem only in their own contracted apartment.
- Residents cannot report problems inside another resident's private apartment.
- Residents cannot cancel maintenance requests.
- Resolved requests cannot be reopened; a recurring issue requires a new request.
- Duplicate requests may be merged only while the duplicate is not Resolved or Rejected.
- Resolution photos are optional.
- Common-area requests do not require an apartment number.
- Residents cannot assign or change priority.
- Rejection requires an explanation.
- Residents cannot edit the original submission after review begins.
- Residents can still add supplementary updates.
- Resident-visible request history is append-only; administrative audit events are never exposed through resident APIs or notifications.
- Merging preserves original request IDs, histories, and attachments.
- Shared progress must not expose other residents' private information.

## 5. Deferred decisions

The following are outside the remaining MVP1 product decisions and must not expand MVP1 implementation:

1. Exact audit and data retention periods.
2. Notification delivery provider implementation details beyond email as the MVP1 channel.
3. Whether parking or storage assets may have overlapping active assignments.

## 6. Traceability

Every feature should eventually link to:
- Business rule IDs.
- User stories.
- Acceptance criteria.
- API endpoints.
- Database entities and constraints.
- Automated tests.
- Development issues or pull requests.

Example:

`F-011 → BR-015 → Contract table constraint → API validation → Integration test`

## 7. Related documentation

- [MVP1 Scope](mvp1-scope.md)
- [Business Rules](business-rules.md)
- [Architecture](architecture.md)
- [ERD](erd.md)
