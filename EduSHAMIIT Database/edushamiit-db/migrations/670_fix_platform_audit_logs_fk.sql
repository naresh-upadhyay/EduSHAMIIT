-- ============================================================================
-- Migration 670: Fix platform_audit_logs FK vs Immutability Trigger
-- Description:
--   platform_audit_logs is append-only (UPDATE/DELETE blocked by trigger).
--   Having ON DELETE SET NULL on target_school_id caused PostgreSQL FK cascades
--   to attempt an UPDATE whenever a school row is deleted, breaking school cleanup.
--   Audit logs should retain historical target_school_id UUIDs permanently.
-- ============================================================================

BEGIN;

ALTER TABLE IF EXISTS public.platform_audit_logs
    DROP CONSTRAINT IF EXISTS platform_audit_logs_target_school_id_fkey;

COMMIT;
