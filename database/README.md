# BlueSky Database

## Database Engine

- PostgreSQL
- Database schema is maintained through version-controlled SQL migrations.

## Migration Structure

All migrations are stored in \`database/migrations/\`.

Naming convention:

- \`NNN_description.sql\` for a numbered migration.
- \`NNN-N_description.sql\` for a corrective revision after the numbered migration.

Current migrations:

- \`001_identity_and_building_foundation.sql\`
- \`002_building_name_validation.sql\`
- \`003_physical_address_uniqueness.sql\`
- \`004_user_external_identities.sql\`
- \`005_contracts_and_renewal_history.sql\`
- \`005-1_contract_apartment_building_integrity.sql\`

Migrations execute by numeric major version and then numeric revision. A migration without a revision executes before its corrective revisions; therefore \`005\` executes before \`005-1\`. Do not rely on ordinary lexical filename sorting.

## Running Migrations

The standalone .NET 10 migration runner is located in \`tools/DatabaseMigrator\`. It uses the repository's Npgsql 10.0.4 dependency and the same database environment variables as the API.

Required environment variables:

- \`DB_HOST\`
- \`DB_NAME\`
- \`DB_USER\`
- \`DB_PASSWORD\`

Optional:

- \`DB_PORT\` (defaults to \`5432\`)

From the repository root, apply pending migrations:

\`\`\`bash
dotnet run --project tools/DatabaseMigrator
\`\`\`

Inspect migration status without changing the database:

\`\`\`bash
dotnet run --project tools/DatabaseMigrator -- --status
\`\`\`

Preview the execution plan without changing the database:

\`\`\`bash
dotnet run --project tools/DatabaseMigrator -- --dry-run
\`\`\`

If the runner cannot discover the repository's migration directory automatically, specify it explicitly:

\`\`\`bash
dotnet run --project tools/DatabaseMigrator -- --migrations-dir ./database/migrations
\`\`\`

The runner:

1. Acquires a PostgreSQL advisory lock so two runner instances cannot apply migrations concurrently.
2. Creates \`public.schema_migrations\` if it does not exist, using the existing \`version\`, \`filename\`, and \`applied_at\` ledger contract.
3. Discovers and validates migration filenames and their numeric order.
4. Refuses to proceed if an applied ledger entry has no matching migration file or if a recorded filename differs from the repository.
5. Applies each pending SQL file and inserts its ledger row before that file's final \`COMMIT\`, making the schema change and ledger update atomic.
6. Stops on the first failure. A failed migration is rolled back and is not recorded as applied.

Migration scripts must start with \`BEGIN;\` and end with a standalone \`COMMIT;\`. This requirement preserves atomic execution with the migration ledger. The runner does not execute migrations during API startup.

The runner trusts existing rows in \`schema_migrations\`; it cannot prove that historical migrations were actually executed. In the current development database, historical ledger rows were inserted manually during reconciliation. Verify that database's schema independently before treating those historical rows as proof of execution.

## Current Database Baseline

The current MVP1 database foundation includes the following tables. Migrations 001–005 and corrective migration 005-1 have been executed and their schema objects and migration-history records verified in the main development database:

1. \`users\`
2. \`user_external_identities\` (migration 004 executed and recorded; schema and migration-history row verified)
3. \`physical_addresses\`
4. \`buildings\`
5. \`building_entrances\`
6. \`building_admin_assignments\`
7. \`floors\`
8. \`apartments\`
9. \`contract_issuers\`
10. \`contracts\`
11. \`contract_renewal_history\`

### Verified Schema Properties

The current database has been inspected and the following properties verified:

- UUID primary keys with \`gen_random_uuid()\` defaults.
- Foreign-key relationships with \`ON DELETE RESTRICT\`.
- Case-insensitive unique user email addresses.
- External identity uniqueness by exact, case-sensitive \`(issuer, subject)\` pair (migration 004 unique index verified).
- Unique building plate numbers within the same physical address.
- Check constraints for required text fields.
- Exclusion constraint preventing overlapping administrator assignments for the same building.
- \`TIMESTAMPTZ\` for absolute timestamps.
- Expected indexes for primary keys, foreign-key lookups, and uniqueness rules.
- Building names are mandatory and cannot be empty or whitespace-only.
- Contract IDs are restricted to ASCII letters and digits; normalized IDs are uppercase and unique within each building.
- Contract validity periods for the same apartment cannot overlap; the inclusive \`valid_to\` date is represented with a half-open PostgreSQL date range.
- Contract statuses are restricted to \`Scheduled\`, \`Active\`, \`Expired\`, and \`Revoked\`; revocation metadata consistency is enforced.
- Contract/apartment building consistency is enforced by triggers, including prevention of moving a contracted apartment to a floor in another building.
- Contract renewal history rejects \`UPDATE\` and \`DELETE\` operations.

### Migration Smoke-Test Results

The original migration smoke test covered the initial foundation migrations in a freshly created, isolated PostgreSQL test database. Migrations 004, 005, and 005-1 were subsequently executed and verified separately in the main development database using Jam SQL Studio.

The test verified:

- The original smoke test verified the seven foundation tables present at that time.
- \`buildings.name\` is \`NOT NULL\`.
- The \`ck_buildings_name\` check constraint exists.

The temporary test database was removed after verification. This was a manual migration smoke test, not an automated migration test.

### Verification Limitations

- Migration history records in the main database were inserted manually during database reconciliation. They do not independently prove successful execution of each migration.
- Valid IANA timezone values are not currently enforced by a database constraint.
- The exclusion constraint prevents overlapping administrator assignments but does not guarantee continuous administrator coverage for every building.
- The current MVP1 development setup uses \`bluesky_app\` as its single database login and database owner. Role separation and least-privilege application access remain pre-production security tasks.

The original foundation migration smoke test and the separate main-database verifications for migrations 004, 005, and 005-1 are recorded above, subject to the limitations in this section.

## Migration Rules

1. Migrations execute in numeric major-version and revision order.
2. An applied migration must never be modified or renamed.
3. Schema changes require a new migration.
4. Every migration must be reviewed before execution.
5. Destructive operations require explicit justification.
6. Database constraints must enforce critical business invariants.
7. All timestamps representing absolute points in time use \`TIMESTAMPTZ\`.
8. Primary keys use UUID unless a documented exception exists.
9. Do not mark a migration as applied until it has executed successfully and its tables, constraints, indexes, and migration-history row have been verified.

## Testing

Migrations must be tested against PostgreSQL before being considered validated.

A migration is not considered fully verified merely because its SQL executed successfully or its table columns exist. Verify all expected constraints and indexes, then confirm the migration-history row.

**Migration 004 current status:** SQL execution succeeded in Jam SQL Studio. Inspection confirmed the five expected columns, data types, NOT NULL requirements, and UUID/timestamp defaults. Constraint inspection confirmed the primary key, \`user_id\` foreign-key constraint, issuer/subject CHECK constraints, and all five NOT NULL constraints. Index inspection confirms the primary-key index, the unique bytewise/case-sensitive \`(issuer COLLATE "C", subject COLLATE "C")\` index, and the \`user_id\` lookup index. The constraint definitions confirm that the foreign key references \`public.users(id)\` with \`ON DELETE RESTRICT\`, and that issuer and subject each reject whitespace-only values. All three expected indexes are verified. The migration-history query confirms version \`004\`, filename \`004_user_external_identities.sql\`, applied at \`2026-12-07 06:57:18.730 +00:00\`.

**Migrations 005 and 005-1 current status:** Both SQL migrations executed successfully in the main development database. Verification confirmed the \`contract_issuers\`, \`contracts\`, and \`contract_renewal_history\` tables; expected columns, constraints, indexes, foreign keys, and triggers; the \`btree_gist\` extension; contract/apartment/building integrity enforcement; and immutable renewal history. The migration-history query confirms version \`005\`, filename \`005_contracts_and_renewal_history.sql\`, and version \`005-1\`, filename \`005-1_contract_apartment_building_integrity.sql\`, both recorded at \`2026-12-09 10:03:35.256 +00:00\`. The \`schema_migrations.version\` column was widened from \`VARCHAR(3)\` to \`VARCHAR(10)\` so the corrective migration version \`005-1\` can be represented.

## Rollback

Rollback procedures must be documented for migrations that introduce changes requiring recovery.

Production rollback must not destroy business records or historical data.
