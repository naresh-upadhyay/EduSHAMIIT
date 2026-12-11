# Backup, Restore & Data Lifecycle Operations

## 1. Platform Backup Registry (`backup_records` & `fn_platform_create_backup`)

- Supported scopes enforced by PostgreSQL `CHECK` constraint:
  - `full_platform` — Complete multi-tenant PostgreSQL database + control-plane snapshot metadata
  - `single_institute` — Tenant-targeted export metadata linked to `institute_id`
  - `schema_only` — Schema & stored procedure snapshot
- Supported types: `automated`, `manual`, `pre_migration`.
- Retention policy (`retention_days >= 7`, computed `retention_until`), SHA-256 checksum generation, storage location tracking, and audit logging via `fn_platform_record_audit`.

## 2. DPDP & Tenant Data Retention / Deletion Workflows

Implemented in Migration `662`, `666`, and `667` (`app/platform/operations.py`):
- **`data_retention_policies`**: Configurable retention duration (`retention_days`), `post_expiry_action` (`anonymize`, `archive`, `delete`), legal basis, and minor-data applicability (`applies_to_minors`).
- **`data_access_requests`**: Tracks parent/guardian/staff access requests (`guardian_verification_status`, resolution notes).
- **`data_deletion_requests` (`fn_platform_create_deletion_request` & `fn_platform_process_deletion_request`)**: Supports dependency inspection (`check_dependencies`), `legal_hold` gating, approval/rejection, and execution audit trails.
- **`data_breach_incidents`**: Incident severity tracking, `affected_institute_ids`, minor data flags, DPDP Board & principal notification checkboxes.

## 3. PostgreSQL Logical Backup & Restore Commands (Standard Docker Stack)

Pre-migration snapshot:
```bash
docker exec supabase-db pg_dump -U postgres -Fc -d postgres > edushamiit_pre_migration.dump
```

Isolated restore verification on a disposable database:
```bash
docker exec -i supabase-db createdb -U postgres edushamiit_restore_check
docker exec -i supabase-db pg_restore -U postgres -d edushamiit_restore_check < edushamiit_pre_migration.dump
```

> **Note**: Standalone rollback SQL scripts were deleted from the repository per operational policy so automated server deployments only execute forward migrations in `EduSHAMIIT Database/edushamiit-db/migrations/`. Use snapshot/dump restore above for point-in-time recovery.
