# Contract HTTP API Test Plan

## Current API surface

The following endpoints have been added to `backend/BlueSky.Api/Program.cs`:

| Method | Route | Behavior |
|---|---|---|
| POST | `/api/v1/buildings/{buildingId}/contracts` | Create a contract; returns 201 and the created contract. |
| GET | `/api/v1/buildings/{buildingId}/contracts/{contractId}` | Retrieve a contract scoped to its building. |
| GET | `/api/v1/buildings/{buildingId}/contracts/{contractId}/history` | Retrieve the contract and its renewal/revocation history. |
| POST | `/api/v1/buildings/{buildingId}/contracts/{contractId}/renewals` | Extend contract expiry and return the renewal record. |

These routes currently reside in the Development-only route block and use `X-Development-Acting-User-Id`. They are not production endpoints and the header is not authentication. Production route exposure is gated on the authentication/authorization implementation.

## Required HTTP scenarios

| ID | Request / condition | Expected result |
|---|---|---|
| CON-API-001 | Active Building Administrator creates a valid contract. | 201 Created; response body contains the created contract. |
| CON-API-002 | Create request omits the development acting-user header. | 401 Unauthorized. |
| CON-API-003 | Authenticated/test identity has no active administrator assignment. | 403 Forbidden. |
| CON-API-004 | Apartment does not belong to the requested building. | 404 Not Found. |
| CON-API-005 | Issuer or supplied holder does not exist. | 404 Not Found. |
| CON-API-006 | Contract ID duplicates another contract in the same building. | 409 Conflict. |
| CON-API-007 | Contract validity dates are invalid or contract ID has invalid characters. | 400 Bad Request. |
| CON-API-008 | Administrator retrieves a contract in the same building. | 200 OK; response is a contract representation. |
| CON-API-009 | Contract ID is missing or belongs to another building. | 404 Not Found. |
| CON-API-010 | Administrator retrieves contract history. | 200 OK; contract and ordered renewal history are present. |
| CON-API-011 | Administrator renews a valid contract to a later date. | 200 OK; renewal event and updated contract are present. |
| CON-API-012 | Renewal date is not later than the current expiry. | 400 Bad Request. |
| CON-API-013 | Renewal would overlap another contract for the apartment. | 409 Conflict. |
| CON-API-014 | A revoked contract is renewed. | 400 Bad Request with `contract_revoked`. |
| CON-API-015 | User from another building attempts retrieval, history, create, or renewal. | 403/404 according to the service's building-scoped authorization and lookup contract; no cross-building data is exposed. |

## Additional API work still required

- Add HTTP integration coverage for all scenarios above, including request validation and the actual status/body mapping.
- Add contract revocation operation and endpoint if contract revocation is in MVP1 scope; BR-167 defines revocation as an administrator-authorized terminal lifecycle transition.
- Move the contract routes out of the Development-only block only after production JWT authentication is integrated and the acting user is derived from the validated identity claim.
- Add API-level OpenAPI descriptions and stable error response DTOs.
- Verify cancellation propagation, malformed JSON, missing fields, and unexpected database failures.

**Execution status:** API routes are implemented for Development, but no HTTP test execution evidence is currently recorded. Do not mark the contract API step complete until the HTTP suite passes and production security requirements are met.
