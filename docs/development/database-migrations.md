# BlueSky PostgreSQL Database Migrations

## 1. Purpose and source of truth

This runbook documents the PostgreSQL schema migration sequence, the migration runner, and the safe procedure for inspecting and applying schema changes in BlueSky.

The numbered SQL files in `database/migrations/` are the authoritative database change history. The .NET migrator executes those files and records successful applications in `public.schema_migrations`. EF Core entity configuration describes the application data model, but it does not replace these SQL migrations.

Do not edit or replace a migration that has already been applied to a shared database. Add a new, higher-numbered migration for subsequent schema changes.

## 2. Migration runner

Project: `tools/DatabaseMigrator/DatabaseMigrator.csproj`  
Entry point: `tools/DatabaseMigrator/Program.cs`  
Target framework: .NET 10  
Database driver: Npgsql 10

### 2.1 Required configuration

The migrator reads its connection details from environment variables:

| Variable | Required | Meaning |
|---|---:|---|
| `DB_HOST` | Yes | PostgreSQL server hostname |
| `DB_NAME` | Yes | Target database name |
| `DB_USER` | Yes | Database username |
| `DB_PASSWORD` | Yes | Database password |
| `DB_PORT` | No | TCP port; defaults to `5432` |

Do not put credentials in the command line, commit them to the repository, or paste them into test logs.

### 2.2 How the migrator works

1. It discovers SQL files directly under `database/migrations/` (or the directory supplied with `--migrations-dir`).
2. It validates filenames against the supported patterns `NNN_description.sql` and `NNN-N_description.sql`.
3. It sorts by numeric major version and then numeric revision. For example, `005`, `005-1`, `006`, `007`, `008`.
4. It obtains a PostgreSQL advisory lock using the migrator lock key `(164731, 1)` before applying changes, preventing two migrator instances from applying migrations concurrently.
5. It creates `public.schema_migrations` if it does not exist. The ledger stores the migration version, filename, and application timestamp.
6. It compares available files with the ledger. A recorded version whose file is missing or renamed is treated as an error; the migrator does not silently ignore the mismatch.
7. For each pending migration, it requires a leading `BEGIN;` and a final standalone `COMMIT;`. It inserts the ledger row immediately before that final commit, so the schema changes and ledger record commit together.
8. If execution fails, it attempts `ROLLBACK;` and preserves the original migration error. The advisory lock is released in a `finally` block.

The runner sends each migration as a PostgreSQL multi-statement script. Keep the required transaction wrapper and final standalone `COMMIT;` in every migration file.

### 2.3 Supported commands

Run these commands from the repository root (the current backend container uses `/workspace`):

| Command | Behavior |
|---|---|
| `dotnet run --project tools/DatabaseMigrator -- --help` | Show usage and required environment variables |
| `dotnet run --project tools/DatabaseMigrator -- --status` | Report applied and pending migrations without applying changes |
| `dotnet run --project tools/DatabaseMigrator -- --dry-run` | Print the migration plan without applying changes |
| `dotnet run --project tools/DatabaseMigrator` | Apply all pending migrations in order |

`--status` and `--dry-run` are read-only. Do not combine them in one invocation.

## 3. Current migration inventory

The repository currently contains ten migration files. The latest recorded development-database verification covered the first nine files; migration 009 is newly added and has not yet been applied or verified. The description below records each migration's purpose and the principal integrity rules it adds.

| Version | File | Purpose and principal changes |
|---|---|---|
| 001 | `001_identity_and_building_foundation.sql` | Creates the identity and property foundation: users, physical addresses, buildings, building entrances, Building Administrator assignment history, floors, and apartments. Enables PostgreSQL `btree_gist` for temporal exclusion constraints, including prevention of overlapping administrator assignment periods for the same building. |
| 002 | `002_building_name_validation.sql` | Backfills existing buildings whose names are null or blank, makes the name mandatory, and ensures the building-name validation constraint exists. |
| 003 | `003_physical_address_uniqueness.sql` | Adds a unique index over normalized physical-address fields. Comparison is case-insensitive, trims surrounding whitespace, and treats null and empty optional values equivalently. The migration fails safely when existing duplicate normalized addresses must first be resolved. |
| 004 | `004_user_external_identities.sql` | Adds external identity mappings to local users. The exact `issuer` + `subject` pair is unique and case-sensitive; email is not used as the identity key. |
| 005 | `005_contracts_and_renewal_history.sql` | Adds contract issuers, contracts, apartment/building and holder relationships, contract identifiers and validity/status constraints, effective-period overlap protection for apartments, contract/apartment integrity triggers, and contract renewal history protected against UPDATE and DELETE. |
| 005-1 | `005-1_contract_apartment_building_integrity.sql` | Strengthens apartment/floor move integrity after contracts exist. Serializes contract creation/update against apartment movement and prevents moving an apartment with contract history to a floor in another building. |
| 006 | `006_asset_registry.sql` | Creates the building-scoped asset registry. Adds normalized case-insensitive asset-code uniqueness per building, controlled asset types/categories/statuses, name/code checks, and building/category/status and building/type indexes. |
| 007 | `007_contract_asset_assignments.sql` | Adds historical contract-to-ParkingSpace and contract-to-StorageUnit assignment tables, same-building composite foreign keys, assignment-period checks, asset-type validation triggers, contract-period validation triggers, duplicate-open-assignment prevention for the same contract/asset pair, and protection against changing an asset type after assignment history exists. |
| 008 | `008_asset_status_history.sql` | Adds append-only asset lifecycle status history. Stores building, asset, previous/new status, acting user, and timestamp. Enforces same-building asset association, valid status values, and database rejection of UPDATE, DELETE, and TRUNCATE. |
| 009 | `009_contract_expiry_notifications.sql` | Adds durable contract-expiry notification outbox and in-app failure-alert tables, current-expiry/recipient/interval idempotency, due/retry/lease metadata, same-building contract relationship, and delivery status constraints. |

## 4. Important behavior introduced by migrations 007, 008, and 009

### 4.1 Migration 007 — contract asset assignments

Migration 007 first adds unique composite keys on `assets(id, building_id)` and `contracts(id, building_id)`. These support foreign keys that enforce building consistency at the database layer.

It then creates:

- `contract_parking_assignments`, relating a contract to a `ParkingSpace` asset.
- `contract_storage_assignments`, relating a contract to a `StorageUnit` asset.

Each assignment stores `building_id`, `contract_id`, the relevant asset ID, `valid_from`, optional `valid_to`, and `created_at`.

Integrity behavior:

- Composite foreign keys require the contract and asset to belong to the same building recorded by the assignment.
- A check constraint rejects an end date earlier than the start date.
- A partial unique index prevents duplicate open assignments for the same building + contract + asset combination. It does **not** prevent the same physical asset from being assigned to different contracts over overlapping periods; that product decision remains deferred.
- Asset-type triggers reject a ParkingSpace assignment that references a non-`ParkingSpace` asset and a StorageUnit assignment that references a non-`StorageUnit` asset. The asset row is locked with `FOR SHARE` during validation.
- Contract-period triggers require the assignment period to be contained within the contract's inclusive validity period. The contract row is locked with `FOR SHARE` during validation.
- An asset's `asset_type` cannot be changed after the asset appears in either assignment history table.
- Assignment history is intended to be closed by setting `valid_to`, not by deleting the historical row. The schema comments document this lifecycle expectation.

### 4.2 Migration 008 — asset status history

Migration 008 creates `asset_status_history` with:

- `building_id` and `asset_id`, protected by a composite foreign key to the matching asset/building pair.
- `previous_status` and `new_status`, constrained to `Active`, `UnderMaintenance`, `Inactive`, or `Retired`.
- A check that the old and new statuses differ.
- `changed_by_user_id`, referencing the acting local user.
- `changed_at`, defaulting to the database timestamp.

The migration adds an index for looking up an asset's history in reverse chronological order. A database trigger rejects UPDATE and DELETE on history rows; a statement-level trigger also rejects TRUNCATE.

The database table protects the history once written. The asset update service is responsible for inserting a history row only when the status actually changes, in the same transaction as the corresponding asset update. Re-submitting the current status is not a new lifecycle event.

The allowed status values are enforced, but this migration does not define a transition graph or make `Retired` a terminal state. Those business rules have not been approved.

### 4.3 Migration 009 — contract expiry notification outbox

Migration 009 adds two tables:

- `notification_outbox` records each logical contract-expiry reminder, its current expiry date and interval, the affected building and resident, the provider dispatch state, retry counters/times, a worker lease, provider acceptance timestamp, and last error code.
- `notification_failure_alerts` stores a recipient-scoped in-app alert when the provider has not accepted an email within the 24-hour retry window.

Integrity behavior:

- The outbox uses a composite foreign key to `contracts(id, building_id)`, preventing a reminder from associating a contract with the wrong building.
- A unique key over contract, resident, expiry date, and reminder interval prevents duplicate logical reminders when the worker polls repeatedly.
- Reminder offsets are restricted to 0 through 60 days in 10-day increments, matching BR-155.
- Status and attempt-count checks constrain the worker lifecycle; an Accepted row must have a provider-acceptance timestamp.
- Each failure outbox row can produce at most one failure alert.
- The provider idempotency header is derived from the outbox UUID. Database uniqueness prevents duplicate scheduled records; the selected email provider must separately honor the idempotency key to protect against retries after an accepted request whose response was lost.

Migration 009 is newly added in source control. **It has not yet been applied to the development database.** The latest supplied migration run covered 001 through 008 (nine applied files because versions 005 and 005-1 are separate migration files). Review and apply 009 using the procedure below, then verify the ledger shows ten applied files and zero pending.

## 5. Safe migration procedure

### 5.1 Preflight

Before applying migrations to a shared environment:

1. Confirm that the container/repository checkout is the intended environment and target branch or release commit.
2. Confirm that the database connection variables point to the intended database. Check presence without printing the password.
3. Review the pending migration files and their order.
4. Take or verify a restorable database backup before a production migration.
5. Ensure the application release is compatible with the target schema.

For the current development container:

```bash
cd /workspace
git status --short --branch
git branch --show-current

# Check configuration presence without displaying credentials.
test -n "$DB_HOST" && echo "DB_HOST is set"
test -n "$DB_NAME" && echo "DB_NAME is set"
test -n "$DB_USER" && echo "DB_USER is set"
test -n "$DB_PASSWORD" && echo "DB_PASSWORD is set"
```

### 5.2 Inspect the migration plan

```bash
dotnet run --project tools/DatabaseMigrator -- --status
dotnet run --project tools/DatabaseMigrator -- --dry-run
```

Review the reported applied/pending versions. Stop if the target database, expected migration files, or ledger consistency is uncertain.

### 5.3 Apply pending migrations

```bash
dotnet run --project tools/DatabaseMigrator
```

The runner applies only migrations absent from `public.schema_migrations`, in version order. It does not re-run migrations already recorded as applied.

### 5.4 Verify completion

```bash
dotnet run --project tools/DatabaseMigrator -- --status
```

After migration 009 is applied, the expected final summary is:

```text
Summary: 10 applied; 0 pending.
```

Optionally inspect the ledger directly from PostgreSQL:

```sql
SELECT version, filename, applied_at
FROM public.schema_migrations
ORDER BY applied_at, version;
```

After migration, run the relevant database-backed service and API test suites. A successful migration confirms schema application; it does not prove that application services, authorization, HTTP endpoints, or business workflows pass their tests.

## 6. Failure handling and migration authoring rules

If a migration fails:

1. Preserve the complete error output, including PostgreSQL SQLSTATE and position.
2. Do not immediately rerun arbitrary SQL manually or delete rows from `schema_migrations`.
3. Run `--status` again and establish which migrations the ledger reports as applied.
4. Inspect the failed migration and the target schema before retrying. The migrator attempts to roll back the failed migration, but the actual database state must be verified before continuing.
5. Correct the pending migration in source control, deploy/pull that exact corrected file to the target environment, and rerun the status check before applying again.
6. If the migration has already been applied to a shared environment, do not rewrite it. Create a new forward migration to correct the schema.

Every new migration must:

- Use a unique supported version and filename.
- Start with a standalone `BEGIN;` statement (comments may precede it).
- End with a standalone `COMMIT;` statement and no SQL after it.
- Be safe to execute as one transaction.
- Include database constraints/indexes/triggers for invariants that must hold independently of the API.
- Preserve historical records and follow the approved business rules.
- Be reviewed against the current schema and migration ledger before application.

### 6.1 Recorded correction to migration 007

The first attempt to apply migration 007 returned PostgreSQL error `42601` (syntax error near `$`). Two PL/pgSQL contract-period trigger function bodies had mismatched dollar-quote delimiters: they began with `AS $` and ended with `$;`.

The two bodies were corrected to use matching `AS $$` and `$$;` delimiters. The fix was committed to `feature/mvp1-database-foundation` as `a04c88d` (`Fix dollar-quoted function bodies in migration 007`). After the corrected file was pulled, migrations 007 and 008 both applied successfully.

## 7. Latest recorded database state

**Environment:** Development backend container, repository mounted at `/workspace`  
**Verification date:** 2026-12-12  
**Command:** `dotnet run --project tools/DatabaseMigrator -- --status`

Recorded result:

- Migrations 001, 002, 003, 004, 005, 005-1, 006, 007, and 008 were `[APPLIED]` in the latest recorded development run.
- Recorded summary at that time: **9 applied; 0 pending**.
- Migration 009 has since been added to the repository. It is not included in that historic run and is pending until the migrator is run again.

This records the successful schema migration run in the development environment up to migration 008. It does not claim that migration 009 has been applied. After applying 009, update this section with the actual runner output and timestamp. This is not a substitute for runtime test evidence or production migration approval.
