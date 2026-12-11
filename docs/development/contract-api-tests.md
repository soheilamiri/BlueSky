# Contract HTTP API Test Plan

## Current API surface

The following operations are mapped in the `/api/v1` route group (JWT-protected in non-Development environments). Shared service-error responses use `ApiErrorResponse` with stable `error` and `message` fields:

| Method | Route | Behavior |
|---|---|---|
| POST | `/api/v1/buildings/{buildingId}/contracts` | Create a contract; returns 201 and a Location header. |
| GET | `/api/v1/buildings/{buildingId}/contracts/{contractId}` | Retrieve the contract scoped to its building, including revocation metadata. |
| GET | `/api/v1/buildings/{buildingId}/contracts/{contractId}/history` | Retrieve contract details, renewal history, and revocation metadata. |
| POST | `/api/v1/buildings/{buildingId}/contracts/{contractId}/renewals` | Extend contract expiry and persist the renewal record. |
| POST | `/api/v1/buildings/{buildingId}/contracts/{contractId}/revocation` | Revoke a contract before its expiry boundary with an audit reason and actor. |

### Authentication and actor identity

- In non-Development environments, the route group requires the `BlueSkyUser` authorization policy.
- JWT bearer validation requires configured `Authentication:Authority` and `Authentication:Audience`. The validated token's issuer + subject are resolved to an active local user; the resulting `bluesky_user_id` claim is passed to the services.
- The API does not accept a client-supplied actor ID as production identity.
- In Development, the route handlers retain the test-only `X-Development-Acting-User-Id` header.
- Service methods independently check the active Building Administrator assignment for the requested building.

**Implementation status:** These routes, production JWT configuration, and local identity mapping are present in source. A Development HTTP runner now exercises the contract lifecycle and requires explicit fixture and persistent-write confirmations. Production JWT/Entra HTTP verification remains separate and pending.

## Required HTTP scenarios

| ID | Request / condition | Expected result |
|---|---|---|
| CON-API-001 | Active Building Administrator creates a valid contract. | 201 Created; response body and Location identify the contract. |
| CON-API-002 | No Development actor header / no production bearer token. | 401 Unauthorized. |
| CON-API-003 | Authenticated local user has no active administrator assignment. | 403 Forbidden. |
| CON-API-004 | Apartment does not belong to the requested building. | 404 Not Found. |
| CON-API-005 | Issuer or supplied holder does not exist. | 404 Not Found. |
| CON-API-006 | Contract ID duplicates another contract in the same building. | 409 Conflict. |
| CON-API-007 | Contract validity dates are invalid or Contract ID has invalid characters. | 400 Bad Request. |
| CON-API-008 | Administrator retrieves a contract in the same building. | 200 OK; contract response includes nullable revocation audit fields. |
| CON-API-009 | Contract ID is missing or belongs to another building. | 404 Not Found after building authorization; no cross-building data is exposed. |
| CON-API-010 | Administrator retrieves contract history. | 200 OK; contract, ordered renewal history, and revocation audit fields are present. |
| CON-API-011 | Administrator renews a valid contract to a later date. | 200 OK; renewal event and updated contract are present. |
| CON-API-012 | Renewal date is not later than the current expiry. | 400 Bad Request. |
| CON-API-013 | Renewal would overlap another contract for the apartment. | 409 Conflict. |
| CON-API-014 | A revoked contract is renewed. | 409 Conflict with `contract_revoked`. |
| CON-API-015 | User from another building attempts retrieval, history, create, or renewal. | 403/404 according to the service lookup contract; no cross-building data is exposed. |
| CON-API-016 | Active Building Administrator revokes a Scheduled or Active contract with a reason. | 200 OK; status `Revoked`, timestamp, actor, and reason are returned. |
| CON-API-017 | Revocation request omits or supplies blank/oversized reason. | 400 Bad Request with `invalid_revocation_reason`. |
| CON-API-018 | User without an active Building Administrator assignment attempts revocation. | 403 Forbidden. |
| CON-API-019 | Revocation is attempted after the inclusive expiry date has ended. | 409 Conflict with `contract_expired`. |
| CON-API-020 | Contract is revoked a second time. | 409 Conflict; original revocation actor, timestamp, and reason remain unchanged. |
| CON-API-021 | Request uses a contract ID belonging to another building. | Not found after caller authorization; no cross-building contract or audit data is disclosed. |
| CON-API-022 | Token has no external identity mapping, maps to disabled local user, or issuer/subject does not match exactly. | 401 Unauthorized before service execution. |
| CON-API-023 | Token has invalid signature, expired lifetime, wrong issuer, or wrong audience. | 401 Unauthorized. |

## Executable Development HTTP runner

**Runner:** `tools/contract/runner-contract-api-user.ps1`  
**Current execution status:** 21 HTTP cases are implemented; runtime execution is pending.

The runner is deliberately write-capable. On a successful run it creates one unique contract, creates one renewal history event, and revokes the contract with an audit reason. It never deletes the contract or renewal history. Its fixture parameters must identify a dedicated test apartment and a valid contract issuer in the same building; the supplied IDs are confirmed twice by mandatory exact-match parameters.

Required fixture conditions:

- An active Building Administrator for the selected building.
- A valid `contract_issuers` row and an apartment belonging to the selected building.
- A `NonAdminUserId` that has no active Building Administrator assignment for that building.
- A validity period whose `ValidTo` is not earlier than the runner host's local date; choose a current/future period so the contract can be renewed and revoked.
- A renewal date later than the initial `ValidTo`.
- The selected apartment must not already have another contract overlapping the requested validity range.

First open an SSH tunnel to the remote Development API:

```powershell
ssh -N -L 8080:127.0.0.1:8080 sysadmin@172.27.98.92
```

Then run the suite from the repository root in PowerShell 7. The following dates are examples only; choose dates appropriate to the building timezone and current date:

```powershell
.\tools\contract\runner-contract-api-user.ps1 `
  -BaseUrl "http://127.0.0.1:8080" `
  -BuildingId "<building-guid>" `
  -ConfirmBuildingId "<same-building-guid>" `
  -ActingUserId "<active-building-admin-guid>" `
  -NonAdminUserId "<non-admin-guid>" `
  -IssuerId "<contract-issuer-guid>" `
  -ConfirmIssuerId "<same-issuer-guid>" `
  -ApartmentId "<dedicated-test-apartment-guid>" `
  -ConfirmApartmentId "<same-apartment-guid>" `
  -ValidFrom "2027-01-15" `
  -ValidTo "2027-02-15" `
  -RenewalValidTo "2027-03-15" `
  -ConfirmDevelopmentTarget DEVELOPMENT `
  -ConfirmPersistentWrite YES
```

The runner first requires the Development-only `/diagnostics/ef-model` and `/health/db` endpoints to return HTTP 200. It is restricted to a loopback BaseUrl and validates that the created `Location` header points to `/api/v1`. It records the generated external ContractId and internal contract GUID in the local report under `tools/contract/results/`.

| Runner scenario | Coverage |
|---|---|
| CON-API-001 | Active Building Administrator creates a contract; 201 Location must use `/api/v1`. | PENDING |
| CON-API-002 | Missing Development actor header returns 401. | PENDING |
| CON-API-003 | User without active Building Administrator assignment cannot create a contract (403). | PENDING |
| CON-API-004 | Apartment does not belong to the requested building (404). | PENDING |
| CON-API-005 | Unknown issuer returns 404. | PENDING |
| CON-API-006 | Duplicate ContractId in the same building returns 409. | PENDING |
| CON-API-007 | ContractId containing punctuation returns 400. | PENDING |
| CON-API-008 | Retrieve the created contract in its building (200). | PENDING |
| CON-API-009 | Unknown contract ID returns 404 after building authorization. | PENDING |
| CON-API-010 | Contract history contains the ordered renewal event. | PENDING |
| CON-API-011 | Valid later expiry creates a renewal event (200). | PENDING |
| CON-API-012 | Renewal date not later than current expiry returns 400. | PENDING |
| CON-API-014 | Renewal of a revoked contract returns 409. | PENDING |
| CON-API-016 | Revoke renewed contract and return audit metadata (200). | PENDING |
| CON-API-017 | Blank revocation reason returns 400. | PENDING |
| CON-API-018 | Non-administrator cannot revoke a contract (403). | PENDING |
| CON-API-020 | Second revocation returns 409 and preserves original audit data. | PENDING |
| CON-API-DEV-001 | Malformed Development actor header returns 401. | PENDING |
| CON-API-DEV-002 | ValidTo earlier than ValidFrom returns 400. | PENDING |
| CON-API-DEV-003 | Initial contract history contains no renewal events. | PENDING |
| CON-API-DEV-004 | Final history retains renewal and revocation audit details. | PENDING |

The runner includes a `finally` cleanup attempt: if it created a contract but did not complete revocation, it attempts to revoke the contract and retain the audit history. If cleanup cannot be verified, the report identifies the contract GUID; inspect it before rerunning. The HTTP runner does not exercise production JWT signature, issuer, audience, expiration, or Entra identity mapping. Those scenarios remain pending under authorization testing.

## Additional HTTP coverage

- Add an integration host/test authentication handler or a controlled test issuer so BLD-SEC authorization behaviour can be exercised without pretending to perform real Entra tests.
- Test malformed JSON, missing body fields, empty GUIDs, cancellation, and unexpected database failures.
- Asset, contract, and assignment service errors now use the shared `BlueSky.Api.Contracts.ApiErrorResponse` payload with `error` and `message` fields. Verify the runtime serialization and add explicit OpenAPI `Produces` metadata for the supported error status codes.
- Add a list-contracts endpoint only if contract list/retrieval scope is approved for MVP1; this plan currently covers contract detail and history.
- Verify the created contract Location header points to the fully qualified `/api/v1/buildings/...` route.

## Execution evidence

**Status:** The 18-case Development contract lifecycle HTTP runner is implemented but has not been executed. The remaining production JWT/Entra scenarios (CON-API-022–023 and the identity-mapping failure cases) are not yet covered by an executable HTTP test harness. The PostgreSQL service tests for contract revocation are not substitutes for HTTP tests.

Do not mark contract API or authorization complete based on endpoint mappings alone.
