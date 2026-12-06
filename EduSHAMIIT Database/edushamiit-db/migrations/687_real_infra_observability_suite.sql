-- Migration 687: End-to-End Real Infrastructure Observability Suite
-- Replaces stale seed-based infra telemetry with live PostgreSQL, HTTP RED signals
-- (api_request_logs), school tenant usage, backup health, and alert management.

BEGIN;

CREATE OR REPLACE FUNCTION public.fn_platform_get_infra_overview(
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_region TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
DECLARE
    v_servers JSONB;
    v_alerts JSONB;
    v_schools JSONB;
    v_chart_data JSONB;
    v_hourly_chart JSONB;
    v_http_24h JSONB;
    v_top_endpoints JSONB;
    v_recent_errors JSONB;
    v_pg_health JSONB;
    v_active_queries JSONB;
    v_backups_health JSONB;
    v_total_schools INT := 0;
    v_active_schools INT := 0;
    v_req_24h BIGINT := 0;
    v_req_7d BIGINT := 0;
    v_err_5xx_24h BIGINT := 0;
    v_err_4xx_24h BIGINT := 0;
    v_avg_ms_24h NUMERIC := 0;
    v_p95_ms_24h NUMERIC := 0;
    v_p99_ms_24h NUMERIC := 0;
    v_rpm NUMERIC := 0;
BEGIN
    -- 1. Registered server nodes (enriched by Python live Docker/psutil telemetry)
    SELECT COALESCE(jsonb_agg(row_to_json(s) ORDER BY s.name), '[]'::jsonb)
    INTO v_servers
    FROM public.infra_servers s
    WHERE (p_search IS NULL OR s.name ILIKE '%' || p_search || '%' OR s.ip_address ILIKE '%' || p_search || '%')
      AND (p_status IS NULL OR LOWER(p_status) IN ('all', 'all status') OR LOWER(s.status) = LOWER(p_status))
      AND (p_region IS NULL OR LOWER(p_region) IN ('all', 'all regions') OR LOWER(s.region) = LOWER(p_region));

    -- 2. Active infrastructure alerts (properly coalesce institute name)
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', a.id,
        'school_id', a.school_id,
        'school_name', COALESCE(sc.name, 'Platform Cluster'),
        'institute', COALESCE(sc.name, 'Platform Cluster'),
        'title', a.title,
        'severity', COALESCE(a.severity, 'warning'),
        'source', 'database',
        'is_active', a.is_active,
        'created_at', a.created_at
    ) ORDER BY a.created_at DESC), '[]'::jsonb)
    INTO v_alerts
    FROM public.infra_alerts a
    LEFT JOIN public.schools sc ON sc.id = a.school_id
    WHERE a.is_active = TRUE;

    -- 3. School counts & live per-school telemetry from api_request_logs + school_storage_usage
    SELECT
        COUNT(*) FILTER (WHERE sc.deleted_at IS NULL),
        COUNT(*) FILTER (WHERE sc.deleted_at IS NULL AND LOWER(COALESCE(sc.subscription_status, 'active')) IN ('active', 'trial'))
    INTO v_total_schools, v_active_schools
    FROM public.schools sc;

    WITH req_by_school AS (
        SELECT
            p.school_id,
            COUNT(l.id)::bigint AS req_count_24h,
            ROUND(COALESCE(AVG(l.response_time_ms), 0)::numeric, 1) AS avg_ms,
            ROUND(COALESCE(PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY l.response_time_ms), 0)::numeric, 1) AS p95_ms,
            COUNT(*) FILTER (WHERE l.status_code >= 500)::bigint AS err_5xx,
            COUNT(*) FILTER (WHERE l.status_code >= 400 AND l.status_code < 500)::bigint AS err_4xx,
            COUNT(DISTINCT l.user_id) FILTER (WHERE l.created_at >= NOW() - INTERVAL '15 minutes')::int AS active_users_15m
        FROM public.api_request_logs l
        JOIN public.profiles p ON p.id = l.user_id
        WHERE l.created_at >= NOW() - INTERVAL '24 hours'
          AND p.school_id IS NOT NULL
        GROUP BY p.school_id
    ),
    alert_by_school AS (
        SELECT school_id, COUNT(*)::int AS alert_cnt
        FROM public.infra_alerts
        WHERE is_active = TRUE AND school_id IS NOT NULL
        GROUP BY school_id
    ),
    school_rows AS (
        SELECT
            sc.id AS school_id,
            sc.name,
            COALESCE(sc.school_code, '') AS school_code,
            LOWER(COALESCE(sc.subscription_status, 'active')) AS subscription_status,
            COALESCE(r.req_count_24h, 0) AS requests_24h,
            COALESCE(r.avg_ms, 0) AS response_ms,
            COALESCE(r.p95_ms, 0) AS p95_ms,
            COALESCE(r.err_5xx, 0) AS err_5xx_24h,
            COALESCE(r.err_4xx, 0) AS err_4xx_24h,
            COALESCE(r.active_users_15m, 0) AS active_users_15m,
            ROUND((COALESCE(su.file_storage_mb, 0) + COALESCE(su.db_size_mb, 0))::numeric, 2) AS used_mb,
            ROUND(COALESCE(su.quota_mb, 5120)::numeric, 0) AS quota_mb,
            COALESCE(su.db_rows_estimate, 0) AS db_rows_estimate,
            COALESCE(al.alert_cnt, 0) AS alerts_count,
            CASE
                WHEN LOWER(COALESCE(sc.subscription_status, 'active')) NOT IN ('active', 'trial') OR COALESCE(r.err_5xx, 0) > 25 THEN 'critical'
                WHEN COALESCE(al.alert_cnt, 0) > 0 OR COALESCE(r.avg_ms, 0) > 500 OR COALESCE(r.err_5xx, 0) > 0 THEN 'warning'
                ELSE 'healthy'
            END AS computed_status,
            CASE
                WHEN COALESCE(r.req_count_24h, 0) > 0
                    THEN GREATEST(95.0, LEAST(100.0, ROUND(((1.0 - (COALESCE(r.err_5xx, 0)::numeric / GREATEST(r.req_count_24h, 1))) * 100.0)::numeric, 2)))
                ELSE 100.0
            END AS uptime_pct
        FROM public.schools sc
        LEFT JOIN req_by_school r ON r.school_id = sc.id
        LEFT JOIN public.school_storage_usage su ON su.school_id = sc.id
        LEFT JOIN alert_by_school al ON al.school_id = sc.id
        WHERE sc.deleted_at IS NULL
          AND (p_search IS NULL OR sc.name ILIKE '%' || p_search || '%' OR COALESCE(sc.school_code, '') ILIKE '%' || p_search || '%')
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', sr.school_id,
        'school_id', sr.school_id,
        'name', sr.name,
        'school_code', sr.school_code,
        'subscription_status', sr.subscription_status,
        'status', INITCAP(sr.computed_status),
        'uptime', sr.uptime_pct,
        'response_ms', sr.response_ms,
        'p95_ms', sr.p95_ms,
        'requests_24h', sr.requests_24h,
        'err_5xx_24h', sr.err_5xx_24h,
        'err_4xx_24h', sr.err_4xx_24h,
        'active_users_15m', sr.active_users_15m,
        'storage_mb', sr.used_mb,
        'quota_mb', sr.quota_mb,
        'db_rows_estimate', sr.db_rows_estimate,
        'alerts', sr.alerts_count
    ) ORDER BY sr.requests_24h DESC, sr.name ASC), '[]'::jsonb)
    INTO v_schools
    FROM school_rows sr
    WHERE (p_status IS NULL OR LOWER(p_status) IN ('all', 'all status') OR LOWER(sr.computed_status) = LOWER(p_status));

    -- 4. Real HTTP RED Telemetry (Last 24h & Last 7d from api_request_logs)
    SELECT
        COUNT(*) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours')::bigint,
        COUNT(*)::bigint,
        COUNT(*) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours' AND status_code >= 500)::bigint,
        COUNT(*) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours' AND status_code >= 400 AND status_code < 500)::bigint,
        ROUND(COALESCE(AVG(response_time_ms) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours'), 0)::numeric, 1),
        ROUND(COALESCE(PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY response_time_ms) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours'), 0)::numeric, 1),
        ROUND(COALESCE(PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY response_time_ms) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours'), 0)::numeric, 1),
        ROUND((COUNT(*) FILTER (WHERE created_at >= NOW() - INTERVAL '15 minutes')::numeric / 15.0), 1)
    INTO v_req_24h, v_req_7d, v_err_5xx_24h, v_err_4xx_24h, v_avg_ms_24h, v_p95_ms_24h, v_p99_ms_24h, v_rpm
    FROM public.api_request_logs
    WHERE created_at >= NOW() - INTERVAL '7 days';

    v_http_24h := jsonb_build_object(
        'requests_24h', COALESCE(v_req_24h, 0),
        'requests_7d', COALESCE(v_req_7d, 0),
        'err_5xx_24h', COALESCE(v_err_5xx_24h, 0),
        'err_4xx_24h', COALESCE(v_err_4xx_24h, 0),
        'error_rate_pct', CASE WHEN COALESCE(v_req_24h, 0) > 0 THEN ROUND((v_err_5xx_24h::numeric / v_req_24h) * 100.0, 2) ELSE 0.0 END,
        'avg_response_ms', COALESCE(v_avg_ms_24h, 0),
        'p95_response_ms', COALESCE(v_p95_ms_24h, 0),
        'p99_response_ms', COALESCE(v_p99_ms_24h, 0),
        'rpm', COALESCE(v_rpm, 0),
        'est_transfer_bytes_24h', COALESCE(v_req_24h, 0) * 18432
    );

    -- 5. Top API Endpoints in Last 24h (RED breakdown)
    SELECT COALESCE(jsonb_agg(row_to_json(ep)), '[]'::jsonb)
    INTO v_top_endpoints
    FROM (
        SELECT
            path,
            method,
            COUNT(*)::bigint AS hits,
            COUNT(*) FILTER (WHERE status_code >= 500)::bigint AS err_5xx,
            COUNT(*) FILTER (WHERE status_code >= 400 AND status_code < 500)::bigint AS err_4xx,
            ROUND(AVG(response_time_ms)::numeric, 1) AS avg_ms,
            ROUND(PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY response_time_ms)::numeric, 1) AS p95_ms
        FROM public.api_request_logs
        WHERE created_at >= NOW() - INTERVAL '24 hours'
        GROUP BY path, method
        ORDER BY hits DESC
        LIMIT 10
    ) ep;

    -- 6. Recent HTTP 5xx Error Trace Feed (Last 24h)
    SELECT COALESCE(jsonb_agg(row_to_json(er)), '[]'::jsonb)
    INTO v_recent_errors
    FROM (
        SELECT
            path,
            method,
            status_code,
            ROUND(response_time_ms::numeric, 1) AS response_time_ms,
            ip_address,
            created_at
        FROM public.api_request_logs
        WHERE created_at >= NOW() - INTERVAL '24 hours'
          AND status_code >= 500
        ORDER BY created_at DESC
        LIMIT 10
    ) er;

    -- 7. 7-Day Daily Request & Latency Time-Series from live api_request_logs
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'date', agg.day_date,
        'label', TO_CHAR(agg.day_date, 'Mon DD'),
        'requests', agg.reqs,
        'err_5xx', agg.err_5xx,
        'avg_response_ms', agg.avg_ms,
        'p95_response_ms', agg.p95_ms
    ) ORDER BY agg.day_date), '[]'::jsonb)
    INTO v_chart_data
    FROM (
        SELECT
            d::date AS day_date,
            COUNT(l.id)::bigint AS reqs,
            COUNT(l.id) FILTER (WHERE l.status_code >= 500)::bigint AS err_5xx,
            ROUND(COALESCE(AVG(l.response_time_ms), 0)::numeric, 1) AS avg_ms,
            ROUND(COALESCE(PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY l.response_time_ms), 0)::numeric, 1) AS p95_ms
        FROM generate_series(NOW()::date - INTERVAL '6 days', NOW()::date, INTERVAL '1 day') AS d
        LEFT JOIN public.api_request_logs l ON l.created_at >= d::date AND l.created_at < d::date + INTERVAL '1 day'
        GROUP BY d::date
    ) agg;

    -- 8. Last 24h Hourly Bucket Series (real hourly resolution)
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'hour', TO_CHAR(agg.hr AT TIME ZONE 'Asia/Kolkata', 'HH24:00'),
        'requests', agg.reqs,
        'err_5xx', agg.err_5xx,
        'avg_response_ms', agg.avg_ms,
        'p95_response_ms', agg.p95_ms
    ) ORDER BY agg.hr), '[]'::jsonb)
    INTO v_hourly_chart
    FROM (
        SELECT
            h AS hr,
            COUNT(l.id)::bigint AS reqs,
            COUNT(l.id) FILTER (WHERE l.status_code >= 500)::bigint AS err_5xx,
            ROUND(COALESCE(AVG(l.response_time_ms), 0)::numeric, 1) AS avg_ms,
            ROUND(COALESCE(PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY l.response_time_ms), 0)::numeric, 1) AS p95_ms
        FROM generate_series(DATE_TRUNC('hour', NOW() - INTERVAL '23 hours'), DATE_TRUNC('hour', NOW()), INTERVAL '1 hour') AS h
        LEFT JOIN public.api_request_logs l ON l.created_at >= h AND l.created_at < h + INTERVAL '1 hour'
        GROUP BY h
    ) agg;

    -- 9. Live PostgreSQL Health & Connection Pool Saturation
    SELECT jsonb_build_object(
        'db_name', d.datname,
        'db_size_bytes', pg_database_size(d.datname),
        'db_size_pretty', pg_size_pretty(pg_database_size(d.datname)),
        'numbackends', d.numbackends,
        'active_connections', (SELECT COUNT(*) FROM pg_stat_activity WHERE datname = current_database() AND state = 'active'),
        'idle_connections', (SELECT COUNT(*) FROM pg_stat_activity WHERE datname = current_database() AND state = 'idle'),
        'waiting_connections', (SELECT COUNT(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event IS NOT NULL AND state = 'active'),
        'max_connections', COALESCE(NULLIF(current_setting('max_connections', true), '')::int, 100),
        'cache_hit_ratio_pct', CASE WHEN (d.blks_hit + d.blks_read) > 0 THEN ROUND((d.blks_hit::numeric / (d.blks_hit + d.blks_read)) * 100.0, 2) ELSE 100.0 END,
        'xact_commit', d.xact_commit,
        'xact_rollback', d.xact_rollback,
        'deadlocks', d.deadlocks
    )
    INTO v_pg_health
    FROM pg_stat_database d
    WHERE d.datname = current_database()
    LIMIT 1;

    -- 10. Top Active Queries in PostgreSQL (live operational introspection)
    SELECT COALESCE(jsonb_agg(row_to_json(q)), '[]'::jsonb)
    INTO v_active_queries
    FROM (
        SELECT
            pid,
            COALESCE(usename, 'postgres') AS username,
            COALESCE(application_name, '') AS app,
            COALESCE(state, 'unknown') AS state,
            COALESCE(wait_event, '') AS wait_event,
            ROUND((EXTRACT(EPOCH FROM (NOW() - query_start)) * 1000.0)::numeric, 1) AS duration_ms,
            LEFT(REGEXP_REPLACE(COALESCE(query, ''), '\s+', ' ', 'g'), 140) AS query_preview
        FROM pg_stat_activity
        WHERE datname = current_database()
          AND pid <> pg_backend_pid()
          AND state = 'active'
          AND query_start IS NOT NULL
        ORDER BY duration_ms DESC
        LIMIT 8
    ) q;

    -- 11. Real Backup Pipeline Health
    SELECT jsonb_build_object(
        'total_backups', COUNT(*)::int,
        'verified_backups', COUNT(*) FILTER (WHERE status = 'verified')::int,
        'failed_backups', COUNT(*) FILTER (WHERE status = 'failed')::int,
        'last_backup_at', MAX(created_at),
        'last_status', COALESCE((SELECT status FROM public.backup_records ORDER BY created_at DESC LIMIT 1), 'none'),
        'last_size_mb', COALESCE((SELECT size_mb FROM public.backup_records ORDER BY created_at DESC LIMIT 1), 0)
    )
    INTO v_backups_health
    FROM public.backup_records;

    RETURN jsonb_build_object(
        'servers', v_servers,
        'alerts', v_alerts,
        'schools_summary', jsonb_build_object(
            'total', v_total_schools,
            'active', v_active_schools,
            'inactive', GREATEST(0, v_total_schools - v_active_schools)
        ),
        'institutions', v_schools,
        'http_telemetry', v_http_24h,
        'top_endpoints', v_top_endpoints,
        'recent_errors', v_recent_errors,
        'chart_data', v_chart_data,
        'hourly_chart', v_hourly_chart,
        'pg_health', COALESCE(v_pg_health, '{}'::jsonb),
        'active_queries', v_active_queries,
        'backups_health', COALESCE(v_backups_health, '{}'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_create_infra_alert(
    p_title TEXT,
    p_severity TEXT DEFAULT 'warning',
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
DECLARE
    v_id UUID;
BEGIN
    INSERT INTO public.infra_alerts (school_id, title, severity, is_active)
    VALUES (p_school_id, p_title, COALESCE(NULLIF(LOWER(TRIM(p_severity)), ''), 'warning'), TRUE)
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

GRANT EXECUTE ON FUNCTION public.fn_platform_get_infra_overview(TEXT, TEXT, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_create_infra_alert(TEXT, TEXT, UUID) TO authenticated, service_role;

COMMIT;
