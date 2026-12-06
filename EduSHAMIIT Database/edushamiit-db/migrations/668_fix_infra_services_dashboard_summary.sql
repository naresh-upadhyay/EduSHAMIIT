-- Migration 668: Fix infra_services column references in fn_platform_get_dashboard_summary
BEGIN;

DO $$
DECLARE
    v_def TEXT;
BEGIN
    SELECT pg_get_functiondef('public.fn_platform_get_dashboard_summary(integer, timestamp with time zone, timestamp with time zone)'::regprocedure)
    INTO v_def;
    v_def := REPLACE(v_def, 'isv.service_name', 'isv.name');
    v_def := REPLACE(v_def, 'isv.uptime_percent', 'isv.uptime_percentage');
    EXECUTE v_def;
END $$;

COMMIT;
