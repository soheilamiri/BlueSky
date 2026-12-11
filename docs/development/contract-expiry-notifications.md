# Contract expiry notification delivery

## Status

The source implementation for contract-expiry reminder scheduling, durable delivery, retries, and recipient-scoped failure alerts is present. Five provider adapter unit tests and seventeen PostgreSQL-backed scheduler/worker cases (including five reminder-interval theory cases) have been added, but none has been executed in this session. Migration 009 has **not** yet been applied to the development database. The selected provider must be configured and verified before enabling the worker.

This scope covers contract-expiry reminders only. Other BR-154 membership lifecycle and pending membership-request notifications remain part of the membership notification scope and are not implemented by this contract-expiry worker.

Business-rule sources:
- BR-154: notification events and intended recipients.
- BR-155: first reminder 60 days before the recorded expiry date, then every 10 days through expiry.
- BR-157: provider acceptance is dispatch success; retry unaccepted messages every six hours for up to 24 hours, then create an in-app failure alert.
- BR-167: contract validity dates are inclusive building-local dates.

## Implementation

- Migration: `database/migrations/009_contract_expiry_notifications.sql`.
- Persistence models/configuration: `NotificationOutbox`, `NotificationFailureAlert`.
- Processor: `ContractExpiryNotificationProcessor`.
- Worker: `ContractExpiryNotificationWorker` (polls every five minutes, processes up to 20 due messages per batch).
- Provider adapter: `EmailProviderClient`.
- In-app alert service/endpoints: `NotificationFailureAlertService`, `NotificationFailureAlertEndpoints`.

### Scheduling

The worker derives the current date using each building's configured timezone. For a contract whose current `valid_to` is 60 days away or less, a reminder is enqueued only when the number of remaining calendar days is one of:

`60, 50, 40, 30, 20, 10, 0`.

Each reminder is keyed by contract, current holder, recorded expiry date, and day interval. Repeated scheduler runs do not create a duplicate row for the same key. `valid_to` is inclusive; the 0-day reminder is scheduled on the expiry date, not the following day.

A queued reminder is revalidated immediately before dispatch. It is marked stale rather than sent when the contract is missing/revoked, the expiry date changed, the holder changed, the holder was disabled, or the recipient email changed. The scheduler uses the current contract expiry date, so a recorded renewal stops pending reminders tied to the previous expiry.

### Delivery and retry

- A successful 2xx response from the configured provider marks the outbox row `Accepted`. This means provider acceptance only; it is not proof of inbox delivery or reading.
- Rejected or unaccepted requests are retried after six hours.
- The retry window ends 24 hours after the first attempt.
- If the provider has not accepted the message within 24 hours, the outbox row becomes `Failed` and an in-app alert is created for the affected resident.
- Outbox leases and `FOR UPDATE SKIP LOCKED` allow multiple worker instances to claim different rows.
- BR-107 retention is 24 months from the original notification event creation. The worker removes aged outbox events and associated failure alerts after this boundary, but does not delete a currently leased dispatch.
- The stable `Idempotency-Key` is the notification outbox UUID. The provider **must** honor this key to prevent duplicate email when a worker loses the response after provider acceptance and retries.

### Provider adapter contract

The current adapter is a provider-neutral HTTPS JSON client. It sends a request to the configured endpoint with:
- `Authorization: Bearer <api key>`
- `Idempotency-Key: <outbox UUID>`
- JSON object containing `from`, `to`, `subject`, and `text`.

This is an integration contract, not a claim that a specific provider has been selected or that every provider accepts this payload. Select a provider whose API supports this request shape or implement a provider-specific adapter and test it against that provider's sandbox before enabling production dispatch.

Do not put API keys or secrets in source control or test logs.

## Configuration

Set these environment variables in the backend deployment secret/configuration store:

| Environment variable | Purpose |
|---|---|
| `Notifications__Enabled` | Must be `true` to register the processor and hosted worker. |
| `Notifications__Email__Endpoint` | Absolute HTTPS endpoint for the selected provider. |
| `Notifications__Email__ApiKey` | Secret provider API key. |
| `Notifications__Email__FromAddress` | Verified sender address. |
| `Notifications__Email__FromName` | Optional sender display name; defaults to `BlueSky`. |

Production startup fails when notifications are disabled or required provider settings are missing/invalid. Development can run with notifications disabled; do not enable it against a real provider until the sandbox flow is ready.

## In-app failure alerts

The recipient can list only their own alerts:

- `GET /api/v1/me/notification-failure-alerts?unreadOnly=true&pageSize=50`
- `PATCH /api/v1/me/notification-failure-alerts/{alertId}/read`

The API derives the recipient from the validated BlueSky identity in production. In Development it uses the test-only acting-user header. A user cannot read or acknowledge another user's alert.

## Migration and enablement sequence

1. Review the migration and inspect the development migration plan:
   `dotnet run --project tools/DatabaseMigrator -- --status`
   and
   `dotnet run --project tools/DatabaseMigrator -- --dry-run`.
2. Apply migration 009 to the development database using
   `dotnet run --project tools/DatabaseMigrator`.
3. Re-run `--status` and verify migration 009 is recorded in `public.schema_migrations`.
4. Build and run the API test project.
5. Configure the provider sandbox endpoint and a test mailbox; run provider acceptance, HTTP 4xx/5xx, network failure, timeout, and idempotency scenarios.
6. Run DB-backed processor tests for day calculation, duplicate scheduling, renewal staleness, revoked contract suppression, holder/address change suppression, multi-worker claiming, six-hour retries, 24-hour failure alert, and recovery after worker restart.
7. Only then enable the worker in a shared development/staging deployment. Production enablement requires the approved provider account, verified sender/domain, secrets, monitoring, and operational ownership.

## Test coverage and current execution status

| Test area | Status |
|---|---|
| Email provider adapter unit tests (5 cases) | Implemented; not executed |
| Timezone and 60/50/40/30/20/10/0 scheduling tests | Implemented in `ContractExpiryNotificationProcessorTests`; execution pending |
| Outbox idempotency / duplicate suppression | Implemented in `ContractExpiryNotificationProcessorTests`; execution pending |
| Renewal/expiry change staleness | Implemented in `ContractExpiryNotificationProcessorTests`; execution pending |
| Revocation and recipient-address change suppression | Implemented in `ContractExpiryNotificationProcessorTests`; disabled-user case is implemented in source; execution pending |
| Retry schedule at 6-hour intervals and 24-hour terminal failure | Implemented in `ContractExpiryNotificationProcessorTests`; execution pending |
| Lease contention / multiple worker instances | Lease logic implemented; concurrent-worker stress test remains to be added |
| In-app alert recipient isolation and mark-read | Service-level assertions added to the 24-hour failure test; HTTP endpoint integration tests remain to be added |
| 24-month notification and delivery-attempt retention | Implemented in processor; PostgreSQL test added, execution pending |
| Selected provider sandbox compatibility and idempotency | Pending provider selection/configuration |

Do not mark Step 4.9 complete until the migration is applied, the worker and provider integration tests pass, the real provider's idempotency behaviour is verified, and failure alerts are exercised end-to-end.
