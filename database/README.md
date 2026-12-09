# BlueSky Database

## Database Engine

- PostgreSQL
- Database schema is maintained through version-controlled SQL migrations.

## Migration Structure

All migrations are stored in `database/migrations/`.

Naming convention:

`NNN_description.sql`

Current migrations:

- `001_identity_and_building_foundation.sql`
- `002_building_name_validation.sql`
- `003_physical_address_uniqueness.sql`
- `004_user_external_identities.sql`
- `005_contracts_and_renewal_history.sql`
- `006_prevent_cross_building_apartment_moves_with_contracts.sql`

Migrations are applied in ascending numerical order.

## Current Database Baseline

The current MVP1 database foundation includes the following tables (migrations 005 and 006 are authored but must not be treated as applied until separately executed and verified):

1. `users`
2. `user_external_identities` (migration 004 executed and recorded; schema and migration-history row verified)
3. `physical_addresses`
4. `buildings`
5. `building_entrances`
6. `building_admin_assignments`
7. `floors`
8. `apartments`

### Verified Schema Properties

The current database has been inspected and the following properties verified:

- UUID primary keys with `gen_random_uuid()` defaults.
- Foreign-key relationships with `ON DELETE RESTRICT`.
- Case-insensitive unique user email addresses.
- External identity uniqueness by exact, case-sensitive `(issuer, subject)` pair (migration 004 unique index verified).
- Unique building plate numbers within the same physical address.
- Check constraints for required text fields.
- Exclusion constraint preventing overlapping administrator assignments for the same building.
- `TIMESTAMPTZ` for absolute timestamps.
- Expected indexes for primary keys, foreign-key lookups, and uniqueness rules.
- Building names are mandatory and cannot be empty or whitespace-only.

### Migration Smoke-Test Results

The original migration smoke test covered the initial foundation migrations in a freshly created, isolated PostgreSQL test database. Migration 004 was subsequently executed and verified separately in the main development database using Jam SQL Studio.

The test verified:

- The original smoke test verified the seven foundation tables present at that time.
- `buildings.name` is `NOT NULL`.
- The `ck_buildings_name` check constraint exists.

The temporary test database was removed after verification. This was a manual migration smoke test, not an automated migration test.

### Verification Limitations

- Migration history records in the main database were inserted manually during database reconciliation. They do not independently prove successful execution of each migration.
- Valid IANA timezone values are not currently enforced by a database constraint.
- The exclusion constraint prevents overlapping administrator assignments but does not guarantee continuous administrator coverage for every building.
- The current MVP1 development setup uses `bluesky_app` as its single database login and database owner. Role separation and least-privilege application access remain pre-production security tasks.

The original foundation migration smoke test and the separate migration 004 verification are recorded above, subject to the limitations in this section.

## Migration Rules

1. Migrations execute in ascending numerical order.
2. An applied migration must never be modified.
3. Schema changes require a new migration.
4. Every migration must be reviewed before execution.
5. Destructive operations require explicit justification.
6. Database constraints must enforce critical business invariants.
7. All timestamps representing absolute points in time use `TIMESTAMPTZ`.
8. Primary keys use UUID unless a documented exception exists.
9. Do not mark a migration as applied until it has executed successfully and its tables, constraints, indexes, and migration-history row have been verified.

## Testing

Migrations must be tested against PostgreSQL before being considered validated.

A migration is not considered fully verified merely because its SQL executed successfully or its table columns exist. Verify all expected constraints and indexes, then record the migration in `schema_migrations` using the existing tracking-table structure.

**Migration 004 current status:** SQL execution succeeded in Jam SQL Studio. Inspection confirmed the five expected columns, data types, NOT NULL requirements, and UUID/timestamp defaults. Constraint inspection confirmed the primary key, `user_id` foreign-key constraint, issuer/subject CHECK constraints, and all five NOT NULL constraints. Index inspection confirms the primary-key index, the unique bytewise/case-sensitive `(issuer COLLATE "C", subject COLLATE "C")` index, and the `user_id` lookup index. The constraint definitions confirm that the foreign key references `public.users(id)` with `ON DELETE RESTRICT`, and that issuer and subject each reject whitespace-only values. All three expected indexes are verified. The migration-history query confirms version `004`, filename `004_user_external_identities.sql`, applied at `2026-12-07 06:57:18.730 +00:00`.

## Rollback

Rollback procedures must be documented for migrations that introduce changes requiring recovery.

Production rollback must not destroy business records or historical data.
