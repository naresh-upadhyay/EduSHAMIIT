-- Migration 054: Benchmark-driven optimizations & missing telemetry RPCs/view (EduSHAMIIT Backend)
-- Eliminates PostgREST 404s on /api/admin/institutes/infra/stats and adds missing RPCs/view.

CREATE OR REPLACE FUNCTION public.get_db_size()
RETURNS BIGINT
LANGUAGE sql
STABLE
SECURITY DEFINER
AS $$
    SELECT pg_database_size(current_database())::bigint;
$$;

CREATE OR REPLACE FUNCTION public.get_db_connections()
RETURNS INT
LANGUAGE sql
STABLE
SECURITY DEFINER
AS $$
    SELECT COUNT(*)::int FROM pg_stat_activity WHERE datname = current_database();
$$;

CREATE OR REPLACE VIEW public.institute_request_stats_24h AS
SELECT
    institute_id,
    COUNT(*)::int AS request_count,
    COALESCE(AVG(response_time_ms), 0.0)::double precision AS avg_response_time
FROM public.api_request_logs
WHERE created_at >= (NOW() - INTERVAL '24 hours')
  AND institute_id IS NOT NULL
GROUP BY institute_id;

GRANT EXECUTE ON FUNCTION public.get_db_size() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_db_connections() TO anon, authenticated, service_role;
GRANT SELECT ON public.institute_request_stats_24h TO authenticated, service_role;

CREATE INDEX IF NOT EXISTS idx_api_request_logs_created_at_inst
    ON public.api_request_logs (created_at DESC, institute_id);

NOTIFY pgrst, 'reload schema';
