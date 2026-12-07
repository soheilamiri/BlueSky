# BlueSky — Product Roadmap

**Version:** 1.0  
**Status:** Directional roadmap; detailed scope requires release planning  
**Date:** 2026-12-07

## 1. Purpose and roadmap rules

This document is the central roadmap for releases after MVP1. It records planned capabilities and technical dependencies without expanding the approved MVP1 scope.

- Roadmap item IDs are permanent. Do not reuse or renumber an ID; mark an item Deferred or Cancelled if its plan changes.
- An item marked **Planned direction** records an agreed product direction, not a complete specification.
- An item marked **Technical prerequisite** records work that must happen before the related feature is enabled.
- An item marked **Release TBD** is intentionally not assigned to a specific MVP yet.
- Before implementation, each item needs business rules, acceptance criteria, security/privacy review, data-model impact, migration plan where applicable, and tests.
- A feature listed here is not authorization to add it to MVP1.
- If a capability spans two possible releases, keep its ID stable and update its target release rather than duplicating it.

## 2. MVP2 — Payments and financial transparency

**Theme:** Introduce payment-related capabilities and improve financial transparency for buildings and residents.

1. **MVP2-01 — Payments and financial transparency**  
   **Status:** Planned direction  
   Add a payments and financial-transparency capability to BlueSky. The exact payment lifecycle, supported payment methods, responsible parties, fees, refunds, and accounting boundaries remain to be specified.

2. **MVP2-02 — Financial records and reporting requirements**  
   **Status:** Discovery required  
   Define which financial records are maintained, which balances or transactions are visible to residents and Building Administrators, and how corrections and reconciliation are audited. Do not assume that BlueSky will become a full accounting system without a separate product decision.

3. **MVP2-03 — Payment-provider and compliance assessment**  
   **Status:** Discovery required  
   Evaluate payment providers, supported countries/currencies, fees, settlement, refunds, data protection, and applicable legal/compliance obligations before selecting an integration.

4. **MVP2-04 — Separate development and test environment**  
   **Status:** Planned technical improvement  
   Provision an isolated development/test environment, including a separate PostgreSQL database and environment-specific configuration, secrets, and test data. Move destructive, concurrency, migration, and integration testing away from the shared local development database where appropriate. Define environment provisioning, reset/seed strategy, access controls, and cost ownership before implementation. This is a planned MVP2 item; the MVP1 database-integrity suite initially runs against the current local development database with unique test data, transaction rollback, cleanup, and an explicit database-name confirmation.

## 3. MVP3 — Communication and announcements

**Theme:** Add structured building communication while preserving privacy and role-based access.

1. **MVP3-01 — Building announcements**  
   **Status:** Planned direction  
   Introduce building-scoped announcements with defined authoring permissions, target audience, publication lifecycle, visibility period, and audit history. Detailed behavior remains to be specified.

2. **MVP3-02 — Building communication capabilities**  
   **Status:** Planned direction  
   Define the communication features required by residents and building management. Do not assume that this includes unrestricted direct messaging or chat; those require a separate product and moderation/privacy decision.

3. **MVP3-03 — Multiple active Building Administrators**  
   **Status:** Planned direction; technical prerequisite  
   Permit more than one active Building Administrator for the same building. The release target is MVP3; if implementation is deferred, it must be completed before this capability is enabled in MVP4.

4. **MVP3-04 — Building Administrator database migration**  
   **Status:** Required before MVP3-03  
   Add a numbered PostgreSQL SQL migration that replaces the MVP1 temporal exclusion constraint scoped to `building_id` with one scoped to `(building_id, user_id)`. This permits different users to hold overlapping active assignments in one building while preventing overlapping assignment periods for the same user/building pair. Update EF Core mappings only as needed to match the SQL schema.

5. **MVP3-05 — Multi-administrator authorization and operations**  
   **Status:** Required before MVP3-03  
   Update API authorization, administration screens, notifications, and audit behavior to recognize all currently effective Building Administrators. Define conflict handling for concurrent actions and whether all Building Administrators have identical permissions before release.

## 4. MVP4 — Building services, smart living, and IoT

**Theme:** Extend BlueSky from building administration into connected building services.

1. **MVP4-01 — Building services**  
   **Status:** Planned direction  
   Introduce selected building services beyond the MVP1 maintenance workflow. Service catalogue, service providers, request lifecycle, responsibilities, and resident access rules remain to be defined.

2. **MVP4-02 — Smart-living capabilities**  
   **Status:** Planned direction  
   Identify smart-living use cases that provide measurable value to residents or building management. Do not select devices or vendors before use cases, security requirements, and operating responsibilities are defined.

3. **MVP4-03 — IoT integration**  
   **Status:** Planned direction; discovery required  
   Assess integration architecture, device identity, secure provisioning, telemetry ingestion, command authorization, data retention, network boundaries, and vendor dependency before implementing IoT connectivity.

4. **MVP4-04 — Multi-administrator readiness checkpoint**  
   **Status:** Conditional prerequisite  
   If MVP3-03 and its database migration were deferred, complete MVP3-04 and MVP3-05 before enabling multiple active Building Administrators in MVP4. Do not bypass the migration or authorization work.

## 5. MVP5 — Platform administration evolution

**Theme:** Evolve platform-level operations as BlueSky grows.

1. **MVP5-01 — Multiple active Platform Administrators**  
   **Status:** Planned direction; release window MVP5 or MVP6  
   The current policy remains exactly one active Platform Administrator globally through MVP4. Multiple active Platform Administrators may be permitted in MVP5 or MVP6. The exact release must be selected before implementation. Revisit assignment constraints, transfer/continuity rules, approval workflows, audit, and separation of duties before changing the policy.

2. **MVP5-02 — Platform-level role and permission review**  
   **Status:** Required before MVP5-01  
   Review platform-wide privileges, role assignment, least privilege, administrator lifecycle, recovery, and audit controls before permitting multiple Platform Administrators. Do not simply remove the single-administrator database constraint without defining the replacement authorization model.

## 6. Cross-release backlog — release not assigned

1. **FUT-01 — Platform Operator service-desk role**  
   **Status:** Planned future capability; release TBD  
   Introduce a Platform Operator role separate from Platform Administrator to support service-desk operations. Define least-privilege support actions, customer/building data access, escalation boundaries, impersonation policy (if any), and mandatory audit events before assigning it to a release. This role must not inherit Platform Administrator permissions by default.

## 7. Administrator cardinality summary

| Role | MVP1 | Planned future state |
|---|---|---|
| Platform Administrator | Exactly one active globally | Multiple may be permitted in MVP5 or MVP6 |
| Building Administrator | Exactly one active per building | Multiple active per building in MVP3 or MVP4 |
| Platform Operator | Not included | Separate service-desk role; release TBD |

## 8. Dependencies and implementation guardrails

- MVP1's single-active-Building-Administrator constraint remains in force until the MVP3/MVP4 migration is applied and the multi-administrator authorization work is complete.
- The Building Administrator migration must preserve assignment history and must be tested against existing data before production rollout.
- Platform Administrator cardinality is independent of Building Administrator cardinality. Do not infer that enabling multiple Building Administrators permits multiple Platform Administrators.
- Platform Operator is a separate role, not an additional Platform Administrator.
- Payments, announcements, smart-living, and IoT must each receive their own threat model and data/privacy review.
- Keep provider-specific integrations behind application interfaces where that reduces lock-in, but do not introduce abstractions without a concrete integration requirement.

## 9. Change log

| Date | Change |
|---|---|
| 2026-12-07 | Created roadmap and permanent IDs for MVP2–MVP5 and cross-release role backlog; added MVP2-04 for an isolated development/test environment |
