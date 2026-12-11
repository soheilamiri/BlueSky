# Contract HTTP API Test Plan

## Current API surface

The following operations are mapped in the protected `/api/v1` route group:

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

**Implementation status:** These routes, production JWT configuration, and local identity mapping are present in source. No contract HTTP or production JWT integration test execution has been recorded for this implementation batch.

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

## Additional HTTP coverage

- Add an integration host/test authentication handler or a controlled test issuer so BLD-SEC authorization behaviour can be exercised without pretending to perform real Entra tests.
- Test malformed JSON, missing body fields, empty GUIDs, cancellation, and unexpected database failures.
- Verify API error response structure and OpenAPI output; current errors are still anonymous objects for several handlers rather than a single versioned error DTO.
- Add a list-contracts endpoint only if contract list/retrieval scope is approved for MVP1; this plan currently covers contract detail and history.
- Verify the created contract Location header points to the fully qualified `/api/v1/buildings/...` route.

## Execution evidence

**Status:** All scenarios in this plan are pending runtime HTTP execution. The six new PostgreSQL service tests for contract revocation are not substitutes for HTTP tests. Run the existing contract regression suite after migration 009 is applied and the API compiles, then run the HTTP suite against the Development API and capture source commit, database, .NET SDK, scenario outcomes, remote exit code, and log file.

Do not mark contract API or authorization complete based on endpoint mappings alone.
