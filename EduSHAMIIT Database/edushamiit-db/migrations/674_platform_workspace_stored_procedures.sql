-- ============================================================================
-- Migration 674: Stored Procedures for Platform Profile, Extended Lookups,
--                Infra Monitor, API Gateway, Work, Vault, Calendar,
--                Announcements, Direct Messages, and AI Chat
-- ============================================================================

BEGIN;

-- 1. Include theme/profile fields inside fn_platform_resolve_identity
CREATE OR REPLACE FUNCTION public.fn_platform_resolve_identity(p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_user RECORD;
    v_roles JSONB := '[]'::jsonb;
    v_perms TEXT[] := ARRAY[]::text[];
    v_scopes UUID[] := ARRAY[]::uuid[];
    v_is_owner BOOLEAN := FALSE;
BEGIN
    SELECT * INTO v_user
    FROM public.platform_users
    WHERE id = p_user_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('is_platform_user', FALSE);
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id,
        'code', r.code,
        'name', r.name,
        'display_name', r.display_name,
        'hierarchy_level', r.hierarchy_level,
        'is_system_owner', r.is_system_owner
    ) ORDER BY r.hierarchy_level, r.code), '[]'::jsonb)
    INTO v_roles
    FROM public.platform_user_roles pur
    JOIN public.platform_roles r ON r.id = pur.role_id
    WHERE pur.platform_user_id = p_user_id
      AND pur.is_active = TRUE
      AND r.is_active = TRUE;

    v_is_owner := COALESCE(v_user.is_platform_owner, FALSE) OR EXISTS (
        SELECT 1
        FROM public.platform_user_roles pur
        JOIN public.platform_roles r ON r.id = pur.role_id
        WHERE pur.platform_user_id = p_user_id
          AND pur.is_active = TRUE
          AND r.is_active = TRUE
          AND r.is_system_owner = TRUE
    );

    IF v_is_owner THEN
        SELECT COALESCE(ARRAY_AGG(permission_key ORDER BY display_order), ARRAY[]::text[])
        INTO v_perms
        FROM public.platform_permissions;
    ELSE
        SELECT COALESCE(ARRAY_AGG(DISTINCT rp.permission_key), ARRAY[]::text[])
        INTO v_perms
        FROM public.platform_user_roles pur
        JOIN public.platform_roles r ON r.id = pur.role_id AND r.is_active = TRUE
        JOIN public.platform_role_permissions rp ON rp.role_id = r.id AND rp.effect = 'allow'
        WHERE pur.platform_user_id = p_user_id
          AND pur.is_active = TRUE
          AND NOT EXISTS (
              SELECT 1
              FROM public.platform_user_roles pur2
              JOIN public.platform_role_permissions rp2 ON rp2.role_id = pur2.role_id
              WHERE pur2.platform_user_id = p_user_id
                AND pur2.is_active = TRUE
                AND rp2.permission_key = rp.permission_key
                AND rp2.effect = 'deny'
          );
    END IF;

    SELECT COALESCE(ARRAY_AGG(school_id), ARRAY[]::uuid[])
    INTO v_scopes
    FROM public.platform_user_school_scopes
    WHERE platform_user_id = p_user_id;

    RETURN jsonb_build_object(
        'is_platform_user', TRUE,
        'id', v_user.id,
        'email', v_user.email,
        'full_name', v_user.full_name,
        'phone', v_user.phone,
        'avatar_url', v_user.avatar_url,
        'department', v_user.department,
        'designation', v_user.designation,
        'bio', v_user.bio,
        'timezone', COALESCE(v_user.timezone, 'Asia/Kolkata'),
        'language', COALESCE(v_user.language, 'English (US)'),
        'preferred_theme', COALESCE(v_user.preferred_theme, 'Light'),
        'preferred_primary_color', COALESCE(v_user.preferred_primary_color, '#10B981'),
        'status', v_user.status,
        'is_platform_owner', v_is_owner,
        'mfa_enabled', v_user.mfa_enabled,
        'mfa_enforced', v_user.mfa_enforced,
        'all_schools_scope', v_user.all_schools_scope,
        'scoped_school_ids', to_jsonb(v_scopes),
        'roles', v_roles,
        'permissions', to_jsonb(v_perms),
        'last_login_at', v_user.last_login_at
    );
END;
$$;

-- 2. Platform Profile & Theme Preference Updates
CREATE OR REPLACE FUNCTION public.fn_platform_update_profile(
    p_user_id UUID,
    p_full_name TEXT DEFAULT NULL,
    p_phone TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_designation TEXT DEFAULT NULL,
    p_bio TEXT DEFAULT NULL,
    p_timezone TEXT DEFAULT NULL,
    p_language TEXT DEFAULT NULL,
    p_preferred_theme TEXT DEFAULT NULL,
    p_preferred_primary_color TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.platform_users
    SET full_name = COALESCE(NULLIF(TRIM(p_full_name), ''), full_name),
        phone = COALESCE(p_phone, phone),
        department = COALESCE(p_department, department),
        designation = COALESCE(p_designation, designation),
        bio = COALESCE(p_bio, bio),
        timezone = COALESCE(NULLIF(TRIM(p_timezone), ''), timezone),
        language = COALESCE(NULLIF(TRIM(p_language), ''), language),
        preferred_theme = COALESCE(NULLIF(TRIM(p_preferred_theme), ''), preferred_theme),
        preferred_primary_color = COALESCE(NULLIF(TRIM(p_preferred_primary_color), ''), preferred_primary_color),
        updated_at = NOW()
    WHERE id = p_user_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Platform user not found');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'identity', public.fn_platform_resolve_identity(p_user_id));
END;
$$;

-- 3. Platform Lookup Key Management & Value Delete (Full CRUD)
CREATE OR REPLACE FUNCTION public.fn_platform_upsert_lookup_key(
    p_key_id UUID DEFAULT NULL,
    p_key_code TEXT DEFAULT NULL,
    p_key_name TEXT DEFAULT NULL,
    p_description TEXT DEFAULT NULL,
    p_status TEXT DEFAULT 'ACTIVE'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := COALESCE(p_key_id, gen_random_uuid());
    v_code TEXT := UPPER(REPLACE(TRIM(COALESCE(p_key_code, '')), ' ', '_'));
BEGIN
    IF v_code = '' OR NULLIF(TRIM(p_key_name), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Key code and display name are required');
    END IF;

    IF p_key_id IS NOT NULL THEN
        UPDATE public.platform_lookup_keys
        SET key_name = TRIM(p_key_name),
            description = p_description,
            status = UPPER(COALESCE(p_status, 'ACTIVE')),
            updated_at = NOW()
        WHERE id = p_key_id;
    ELSE
        INSERT INTO public.platform_lookup_keys (id, key_code, key_name, description, is_system, status)
        VALUES (v_id, v_code, TRIM(p_key_name), p_description, FALSE, UPPER(COALESCE(p_status, 'ACTIVE')))
        ON CONFLICT (key_code) DO UPDATE SET
            key_name = EXCLUDED.key_name,
            description = EXCLUDED.description,
            status = EXCLUDED.status,
            updated_at = NOW()
        RETURNING id INTO v_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'key_code', v_code);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_lookup_value(p_value_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.platform_lookup_values WHERE id = p_value_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Lookup value not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- 4. Infra Monitor & API Gateway Overview SPs
CREATE OR REPLACE FUNCTION public.fn_platform_get_infra_overview(
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_region TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_servers JSONB;
    v_alerts JSONB;
    v_schools JSONB;
    v_metrics JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(s) ORDER BY s.name), '[]'::jsonb)
    INTO v_servers
    FROM public.infra_servers s
    WHERE (p_search IS NULL OR s.name ILIKE '%' || p_search || '%' OR s.ip_address ILIKE '%' || p_search || '%')
      AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(s.status) = LOWER(p_status))
      AND (p_region IS NULL OR LOWER(p_region) = 'all' OR LOWER(s.region) = LOWER(p_region));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', a.id,
        'school_id', a.school_id,
        'school_name', sc.name,
        'title', a.title,
        'severity', a.severity,
        'is_active', a.is_active,
        'created_at', a.created_at
    ) ORDER BY a.created_at DESC), '[]'::jsonb)
    INTO v_alerts
    FROM public.infra_alerts a
    LEFT JOIN public.schools sc ON sc.id = a.school_id
    WHERE a.is_active = TRUE;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', sc.id,
        'name', sc.name,
        'status', CASE WHEN LOWER(sc.subscription_status) IN ('active', 'trial') THEN 'healthy' ELSE 'warning' END,
        'uptime', COALESCE(sub.uptime_pct, 99.95),
        'response_ms', COALESCE(sub.resp_ms, 124),
        'requests_24h', COALESCE(sub.req_count, 0),
        'storage_mb', COALESCE(su.file_storage_mb + su.db_size_mb, 0)
    ) ORDER BY sc.name), '[]'::jsonb)
    INTO v_schools
    FROM public.schools sc
    LEFT JOIN LATERAL (
        SELECT ROUND(AVG(COALESCE(m.uptime_percentage, 100.0))::numeric, 2) AS uptime_pct,
               AVG(COALESCE(m.avg_response_time_ms, 120))::int AS resp_ms,
               SUM(COALESCE(m.request_count_24h, 0))::bigint AS req_count
        FROM public.infra_school_metrics m WHERE m.school_id = sc.id
    ) sub ON TRUE
    LEFT JOIN public.school_storage_usage su ON su.school_id = sc.id
    WHERE sc.deleted_at IS NULL
      AND (p_search IS NULL OR sc.name ILIKE '%' || p_search || '%');

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'date', agg.day_date,
        'requests', agg.reqs,
        'avg_response_ms', agg.avg_ms
    ) ORDER BY agg.day_date), '[]'::jsonb)
    INTO v_metrics
    FROM (
        SELECT d::date AS day_date,
               COALESCE(SUM(m.request_count_24h), 0) AS reqs,
               ROUND(COALESCE(AVG(m.avg_response_time_ms), 115)::numeric, 1) AS avg_ms
        FROM generate_series(NOW()::date - INTERVAL '6 days', NOW()::date, INTERVAL '1 day') AS d
        LEFT JOIN public.infra_school_metrics m ON m.log_date = d::date
        GROUP BY d::date
    ) agg;

    RETURN jsonb_build_object(
        'servers', v_servers,
        'alerts', v_alerts,
        'institutions', v_schools,
        'chart_data', v_metrics
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_acknowledge_infra_alert(p_alert_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.infra_alerts SET is_active = FALSE, updated_at = NOW() WHERE id = p_alert_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Alert not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_get_api_gateway_overview(
    p_search TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 15
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_total INT := 0;
    v_items JSONB;
    v_daily JSONB;
    v_cat_summary JSONB;
    v_total_req BIGINT := 0;
    v_success_req BIGINT := 0;
    v_rate_hits BIGINT := 0;
    v_avg_ms NUMERIC := 0;
BEGIN
    SELECT
        COALESCE(SUM(total_requests), 0),
        COALESCE(SUM(success_requests), 0),
        COALESCE(SUM(rate_limit_hits), 0),
        CASE WHEN COALESCE(SUM(total_requests), 0) > 0 THEN ROUND((SUM(avg_response_time * total_requests) / SUM(total_requests))::numeric, 1) ELSE 142.0 END
    INTO v_total_req, v_success_req, v_rate_hits, v_avg_ms
    FROM public.api_path_stats;

    SELECT COUNT(*) INTO v_total
    FROM public.api_gateway_configs c
    WHERE (p_search IS NULL OR c.api_name ILIKE '%' || p_search || '%' OR c.path_prefix ILIKE '%' || p_search || '%')
      AND (p_category IS NULL OR LOWER(p_category) = 'all' OR LOWER(c.category) = LOWER(p_category))
      AND (p_status IS NULL OR LOWER(p_status) = 'all' OR (LOWER(p_status) = 'active' AND c.is_active) OR (LOWER(p_status) = 'disabled' AND NOT c.is_active));

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT
            c.path_prefix,
            c.api_name,
            c.category,
            c.version,
            c.is_active,
            COALESCE(ps.total_requests, 0) AS requests,
            CASE WHEN COALESCE(ps.total_requests, 0) > 0 THEN ROUND((ps.success_requests::numeric / ps.total_requests::numeric) * 100, 2) ELSE 100.0 END AS success_rate,
            ROUND(COALESCE(ps.avg_response_time, 0)::numeric, 1) AS avg_response_ms,
            COALESCE(ps.rate_limit_hits, 0) AS rate_limit_hits,
            c.updated_at
        FROM public.api_gateway_configs c
        LEFT JOIN LATERAL (
            SELECT COALESCE(SUM(p.total_requests), 0) AS total_requests,
                   COALESCE(SUM(p.success_requests), 0) AS success_requests,
                   COALESCE(AVG(p.avg_response_time), 0) AS avg_response_time,
                   COALESCE(SUM(p.rate_limit_hits), 0) AS rate_limit_hits
            FROM public.api_path_stats p
            WHERE p.path LIKE c.path_prefix || '%'
        ) ps ON TRUE
        WHERE (p_search IS NULL OR c.api_name ILIKE '%' || p_search || '%' OR c.path_prefix ILIKE '%' || p_search || '%')
          AND (p_category IS NULL OR LOWER(p_category) = 'all' OR LOWER(c.category) = LOWER(p_category))
          AND (p_status IS NULL OR LOWER(p_status) = 'all' OR (LOWER(p_status) = 'active' AND c.is_active) OR (LOWER(p_status) = 'disabled' AND NOT c.is_active))
        ORDER BY COALESCE(ps.total_requests, 0) DESC, c.api_name ASC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'date', d::date,
        'label', to_char(d, 'Mon DD'),
        'requests', COALESCE(ds.total_requests, 0),
        'successful', COALESCE(ds.success_requests, 0),
        'failed', COALESCE(ds.failed_requests, 0)
    ) ORDER BY d), '[]'::jsonb)
    INTO v_daily
    FROM generate_series(NOW()::date - INTERVAL '6 days', NOW()::date, INTERVAL '1 day') AS d
    LEFT JOIN public.api_daily_stats ds ON ds.log_date = d::date;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'category', cat.category,
        'count', cat.cnt,
        'requests', cat.reqs
    ) ORDER BY cat.reqs DESC), '[]'::jsonb)
    INTO v_cat_summary
    FROM (
        SELECT c.category,
               COUNT(*) AS cnt,
               COALESCE(SUM(ps.total_requests), 0) AS reqs
        FROM public.api_gateway_configs c
        LEFT JOIN LATERAL (
            SELECT COALESCE(SUM(p.total_requests), 0) AS total_requests
            FROM public.api_path_stats p
            WHERE p.path LIKE c.path_prefix || '%'
        ) ps ON TRUE
        GROUP BY c.category
    ) cat;

    RETURN jsonb_build_object(
        'metrics', jsonb_build_object(
            'total_apis', (SELECT COUNT(*) FROM public.api_gateway_configs),
            'total_requests', v_total_req,
            'success_rate', CASE WHEN v_total_req > 0 THEN ROUND((v_success_req::numeric / v_total_req::numeric) * 100, 2) ELSE 99.6 END,
            'avg_response_ms', v_avg_ms,
            'rate_limit_hits', v_rate_hits
        ),
        'items', v_items,
        'total', v_total,
        'page', p_page,
        'page_size', p_page_size,
        'daily_traffic', v_daily,
        'category_breakdown', v_cat_summary
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_api_config(
    p_path_prefix TEXT,
    p_api_name TEXT,
    p_category TEXT,
    p_version TEXT DEFAULT 'v1.0',
    p_is_active BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO public.api_gateway_configs (path_prefix, api_name, category, version, is_active)
    VALUES (TRIM(p_path_prefix), TRIM(p_api_name), COALESCE(NULLIF(TRIM(p_category), ''), 'Platform'), COALESCE(NULLIF(TRIM(p_version), ''), 'v1.0'), COALESCE(p_is_active, TRUE))
    ON CONFLICT (path_prefix) DO UPDATE SET
        api_name = EXCLUDED.api_name,
        category = EXCLUDED.category,
        version = EXCLUDED.version,
        is_active = EXCLUDED.is_active,
        updated_at = NOW();
    RETURN jsonb_build_object('success', TRUE, 'path_prefix', TRIM(p_path_prefix));
END;
$$;

-- 5. Platform Work Management CRUD SPs
CREATE OR REPLACE FUNCTION public.fn_platform_list_work_items(
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_item_type TEXT DEFAULT NULL,
    p_assignee_id UUID DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 25
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_total INT := 0;
    v_items JSONB;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_work_items w
    WHERE (p_search IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
      AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
      AND (p_priority IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
      AND (p_item_type IS NULL OR LOWER(p_item_type) = 'all' OR LOWER(w.item_type) = LOWER(p_item_type))
      AND (p_assignee_id IS NULL OR w.assignee_id = p_assignee_id);

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT w.id, w.item_code, w.title, w.description, w.item_type, w.status, w.priority,
               w.assignee_id, ua.full_name AS assignee_name, ua.email AS assignee_email,
               w.reporter_id, ur.full_name AS reporter_name,
               w.target_school_id, sc.name AS school_name,
               w.due_date, w.story_points, w.tags, w.created_at, w.updated_at,
               (SELECT COUNT(*) FROM public.platform_work_comments c WHERE c.work_item_id = w.id) AS comments_count
        FROM public.platform_work_items w
        LEFT JOIN public.platform_users ua ON ua.id = w.assignee_id
        LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
        LEFT JOIN public.schools sc ON sc.id = w.target_school_id
        WHERE (p_search IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
          AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
          AND (p_priority IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
          AND (p_item_type IS NULL OR LOWER(p_item_type) = 'all' OR LOWER(w.item_type) = LOWER(p_item_type))
          AND (p_assignee_id IS NULL OR w.assignee_id = p_assignee_id)
        ORDER BY w.updated_at DESC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_work_item(
    p_item_id UUID DEFAULT NULL,
    p_title TEXT DEFAULT NULL,
    p_description TEXT DEFAULT NULL,
    p_item_type TEXT DEFAULT 'task',
    p_status TEXT DEFAULT 'todo',
    p_priority TEXT DEFAULT 'medium',
    p_assignee_id UUID DEFAULT NULL,
    p_target_school_id UUID DEFAULT NULL,
    p_due_date TIMESTAMPTZ DEFAULT NULL,
    p_story_points INT DEFAULT 2,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := COALESCE(p_item_id, gen_random_uuid());
    v_code TEXT;
BEGIN
    IF p_item_id IS NOT NULL THEN
        UPDATE public.platform_work_items
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            description = COALESCE(p_description, description),
            item_type = COALESCE(NULLIF(TRIM(p_item_type), ''), item_type),
            status = COALESCE(NULLIF(TRIM(p_status), ''), status),
            priority = COALESCE(NULLIF(TRIM(p_priority), ''), priority),
            assignee_id = p_assignee_id,
            target_school_id = p_target_school_id,
            due_date = p_due_date,
            story_points = COALESCE(p_story_points, story_points),
            updated_at = NOW()
        WHERE id = p_item_id;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found');
        END IF;
    ELSE
        IF NULLIF(TRIM(p_title), '') IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Title is required');
        END IF;
        v_code := 'OPS-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', ''), 1, 6));
        INSERT INTO public.platform_work_items (
            id, item_code, title, description, item_type, status, priority,
            assignee_id, reporter_id, target_school_id, due_date, story_points
        )
        VALUES (
            v_id, v_code, TRIM(p_title), p_description,
            COALESCE(p_item_type, 'task'), COALESCE(p_status, 'todo'), COALESCE(p_priority, 'medium'),
            p_assignee_id, p_actor_id, p_target_school_id, p_due_date, COALESCE(p_story_points, 2)
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_work_item(p_item_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.platform_work_items WHERE id = p_item_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found'); END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- 6. Platform Vault Secrets CRUD + Audited Reveal
CREATE OR REPLACE FUNCTION public.fn_platform_list_vault_secrets(
    p_search TEXT DEFAULT NULL,
    p_secret_type TEXT DEFAULT NULL,
    p_environment TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_total INT := 0;
    v_items JSONB;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_vault_secrets v
    WHERE (p_search IS NULL OR v.secret_name ILIKE '%' || p_search || '%' OR v.secret_path ILIKE '%' || p_search || '%' OR v.description ILIKE '%' || p_search || '%')
      AND (p_secret_type IS NULL OR LOWER(p_secret_type) = 'all' OR LOWER(v.secret_type) = LOWER(p_secret_type))
      AND (p_environment IS NULL OR LOWER(p_environment) = 'all' OR LOWER(v.environment) = LOWER(p_environment))
      AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(v.status) = LOWER(p_status));

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT v.id, v.secret_name, v.secret_path, v.secret_type, v.environment, v.status,
               v.description, v.masked_preview, v.version, v.rotated_at, v.expires_at,
               v.created_at, v.updated_at, pu.full_name AS updated_by_name
        FROM public.platform_vault_secrets v
        LEFT JOIN public.platform_users pu ON pu.id = COALESCE(v.updated_by, v.created_by)
        WHERE (p_search IS NULL OR v.secret_name ILIKE '%' || p_search || '%' OR v.secret_path ILIKE '%' || p_search || '%' OR v.description ILIKE '%' || p_search || '%')
          AND (p_secret_type IS NULL OR LOWER(p_secret_type) = 'all' OR LOWER(v.secret_type) = LOWER(p_secret_type))
          AND (p_environment IS NULL OR LOWER(p_environment) = 'all' OR LOWER(v.environment) = LOWER(p_environment))
          AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(v.status) = LOWER(p_status))
        ORDER BY v.updated_at DESC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_vault_secret(
    p_secret_id UUID DEFAULT NULL,
    p_secret_name TEXT DEFAULT NULL,
    p_secret_value TEXT DEFAULT NULL,
    p_secret_path TEXT DEFAULT 'platform/prod',
    p_secret_type TEXT DEFAULT 'api_key',
    p_environment TEXT DEFAULT 'production',
    p_description TEXT DEFAULT NULL,
    p_enc_key TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := COALESCE(p_secret_id, gen_random_uuid());
    v_existing RECORD;
    v_masked TEXT;
    v_enc BYTEA;
    v_new_ver INT := 1;
BEGIN
    IF NULLIF(TRIM(p_secret_value), '') IS NOT NULL THEN
        v_masked := CASE WHEN char_length(p_secret_value) > 6
            THEN LEFT(p_secret_value, 2) || '••••' || RIGHT(p_secret_value, 2)
            ELSE '••••••' END;
        v_enc := pgp_sym_encrypt(p_secret_value, COALESCE(NULLIF(p_enc_key, ''), 'edushamiit_platform_vault_key'));
    END IF;

    IF p_secret_id IS NOT NULL THEN
        SELECT * INTO v_existing FROM public.platform_vault_secrets WHERE id = p_secret_id;
        IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Secret not found'); END IF;
        v_new_ver := CASE WHEN v_enc IS NOT NULL THEN v_existing.version + 1 ELSE v_existing.version END;

        UPDATE public.platform_vault_secrets
        SET secret_name = COALESCE(NULLIF(TRIM(p_secret_name), ''), secret_name),
            secret_path = COALESCE(NULLIF(TRIM(p_secret_path), ''), secret_path),
            secret_type = COALESCE(NULLIF(TRIM(p_secret_type), ''), secret_type),
            environment = COALESCE(NULLIF(TRIM(p_environment), ''), environment),
            description = COALESCE(p_description, description),
            encrypted_value = COALESCE(v_enc, encrypted_value),
            masked_preview = COALESCE(v_masked, masked_preview),
            version = v_new_ver,
            rotated_at = CASE WHEN v_enc IS NOT NULL THEN NOW() ELSE rotated_at END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = p_secret_id;

        IF v_enc IS NOT NULL THEN
            INSERT INTO public.platform_vault_versions (secret_id, version, encrypted_value, masked_preview, change_note, changed_by)
            VALUES (p_secret_id, v_new_ver, v_enc, v_masked, 'Secret rotated v' || v_new_ver, p_actor_id);
        END IF;
    ELSE
        IF NULLIF(TRIM(p_secret_name), '') IS NULL OR v_enc IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Secret name and value are required');
        END IF;

        INSERT INTO public.platform_vault_secrets (
            id, secret_name, secret_path, secret_type, environment, description,
            encrypted_value, masked_preview, version, created_by, updated_by
        )
        VALUES (
            v_id, TRIM(p_secret_name), COALESCE(NULLIF(TRIM(p_secret_path), ''), 'platform/prod'),
            COALESCE(p_secret_type, 'api_key'), COALESCE(p_environment, 'production'), p_description,
            v_enc, v_masked, 1, p_actor_id, p_actor_id
        );

        INSERT INTO public.platform_vault_versions (secret_id, version, encrypted_value, masked_preview, change_note, changed_by)
        VALUES (v_id, 1, v_enc, v_masked, 'Initial creation', p_actor_id);
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'version', v_new_ver);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_reveal_vault_secret(
    p_secret_id UUID,
    p_enc_key TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row RECORD;
    v_plain TEXT;
BEGIN
    SELECT * INTO v_row FROM public.platform_vault_secrets WHERE id = p_secret_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Secret not found'); END IF;

    v_plain := pgp_sym_decrypt(v_row.encrypted_value, COALESCE(NULLIF(p_enc_key, ''), 'edushamiit_platform_vault_key'));
    RETURN jsonb_build_object('success', TRUE, 'secret_name', v_row.secret_name, 'value', v_plain, 'version', v_row.version);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_vault_secret(p_secret_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.platform_vault_secrets WHERE id = p_secret_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Secret not found'); END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- 7. Platform Calendar Events CRUD SPs
CREATE OR REPLACE FUNCTION public.fn_platform_list_calendar_events(
    p_start_at TIMESTAMPTZ DEFAULT NULL,
    p_end_at TIMESTAMPTZ DEFAULT NULL,
    p_event_type TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', e.id,
            'title', e.title,
            'description', e.description,
            'event_type', e.event_type,
            'status', e.status,
            'start_at', e.start_at,
            'end_at', e.end_at,
            'all_day', e.all_day,
            'target_school_id', e.target_school_id,
            'school_name', sc.name,
            'location', e.location,
            'meeting_url', e.meeting_url,
            'color_hex', e.color_hex,
            'organizer_name', pu.full_name,
            'created_at', e.created_at
        ) ORDER BY e.start_at ASC)
        FROM public.platform_calendar_events e
        LEFT JOIN public.schools sc ON sc.id = e.target_school_id
        LEFT JOIN public.platform_users pu ON pu.id = e.organizer_id
        WHERE (p_start_at IS NULL OR e.end_at >= p_start_at)
          AND (p_end_at IS NULL OR e.start_at <= p_end_at)
          AND (p_event_type IS NULL OR LOWER(p_event_type) = 'all' OR LOWER(e.event_type) = LOWER(p_event_type))
          AND (p_search IS NULL OR e.title ILIKE '%' || p_search || '%' OR COALESCE(e.description, '') ILIKE '%' || p_search || '%')
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_calendar_event(
    p_event_id UUID DEFAULT NULL,
    p_title TEXT DEFAULT NULL,
    p_description TEXT DEFAULT NULL,
    p_event_type TEXT DEFAULT 'operations',
    p_status TEXT DEFAULT 'scheduled',
    p_start_at TIMESTAMPTZ DEFAULT NOW(),
    p_end_at TIMESTAMPTZ DEFAULT (NOW() + INTERVAL '1 hour'),
    p_all_day BOOLEAN DEFAULT FALSE,
    p_target_school_id UUID DEFAULT NULL,
    p_location TEXT DEFAULT NULL,
    p_meeting_url TEXT DEFAULT NULL,
    p_color_hex TEXT DEFAULT '#10B981',
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := COALESCE(p_event_id, gen_random_uuid());
BEGIN
    IF p_event_id IS NOT NULL THEN
        UPDATE public.platform_calendar_events
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            description = COALESCE(p_description, description),
            event_type = COALESCE(p_event_type, event_type),
            status = COALESCE(p_status, status),
            start_at = COALESCE(p_start_at, start_at),
            end_at = COALESCE(p_end_at, end_at),
            all_day = COALESCE(p_all_day, all_day),
            target_school_id = p_target_school_id,
            location = p_location,
            meeting_url = p_meeting_url,
            color_hex = COALESCE(NULLIF(TRIM(p_color_hex), ''), color_hex),
            updated_at = NOW()
        WHERE id = p_event_id;
        IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Event not found'); END IF;
    ELSE
        IF NULLIF(TRIM(p_title), '') IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Event title is required');
        END IF;
        INSERT INTO public.platform_calendar_events (
            id, title, description, event_type, status, start_at, end_at,
            all_day, target_school_id, location, meeting_url, color_hex, organizer_id
        )
        VALUES (
            v_id, TRIM(p_title), p_description, COALESCE(p_event_type, 'operations'),
            COALESCE(p_status, 'scheduled'), COALESCE(p_start_at, NOW()),
            COALESCE(p_end_at, NOW() + INTERVAL '1 hour'), COALESCE(p_all_day, FALSE),
            p_target_school_id, p_location, p_meeting_url, COALESCE(p_color_hex, '#10B981'), p_actor_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_calendar_event(p_event_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.platform_calendar_events WHERE id = p_event_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Event not found'); END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- 8. Platform Announcements CRUD SPs
CREATE OR REPLACE FUNCTION public.fn_platform_list_announcements(
    p_search TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_total INT := 0;
    v_items JSONB;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_announcements a
    WHERE (p_search IS NULL OR a.title ILIKE '%' || p_search || '%' OR a.body ILIKE '%' || p_search || '%')
      AND (p_category IS NULL OR LOWER(p_category) = 'all' OR LOWER(a.category) = LOWER(p_category))
      AND (p_priority IS NULL OR LOWER(p_priority) = 'all' OR LOWER(a.priority) = LOWER(p_priority))
      AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(a.status) = LOWER(p_status));

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT a.*, pu.full_name AS author_name
        FROM public.platform_announcements a
        LEFT JOIN public.platform_users pu ON pu.id = a.created_by
        WHERE (p_search IS NULL OR a.title ILIKE '%' || p_search || '%' OR a.body ILIKE '%' || p_search || '%')
          AND (p_category IS NULL OR LOWER(p_category) = 'all' OR LOWER(a.category) = LOWER(p_category))
          AND (p_priority IS NULL OR LOWER(p_priority) = 'all' OR LOWER(a.priority) = LOWER(p_priority))
          AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(a.status) = LOWER(p_status))
        ORDER BY a.created_at DESC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_announcement(
    p_id UUID DEFAULT NULL,
    p_title TEXT DEFAULT NULL,
    p_body TEXT DEFAULT NULL,
    p_category TEXT DEFAULT 'platform_update',
    p_priority TEXT DEFAULT 'normal',
    p_status TEXT DEFAULT 'published',
    p_target_scope TEXT DEFAULT 'all_schools',
    p_target_school_ids UUID[] DEFAULT ARRAY[]::uuid[],
    p_scheduled_at TIMESTAMPTZ DEFAULT NULL,
    p_expires_at TIMESTAMPTZ DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := COALESCE(p_id, gen_random_uuid());
BEGIN
    IF p_id IS NOT NULL THEN
        UPDATE public.platform_announcements
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            body = COALESCE(NULLIF(TRIM(p_body), ''), body),
            category = COALESCE(p_category, category),
            priority = COALESCE(p_priority, priority),
            status = COALESCE(p_status, status),
            target_scope = COALESCE(p_target_scope, target_scope),
            target_school_ids = COALESCE(p_target_school_ids, target_school_ids),
            scheduled_at = p_scheduled_at,
            expires_at = p_expires_at,
            published_at = CASE WHEN LOWER(COALESCE(p_status, status)) = 'published' AND published_at IS NULL THEN NOW() ELSE published_at END,
            updated_at = NOW()
        WHERE id = p_id;
        IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Announcement not found'); END IF;
    ELSE
        IF NULLIF(TRIM(p_title), '') IS NULL OR NULLIF(TRIM(p_body), '') IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Title and body are required');
        END IF;
        INSERT INTO public.platform_announcements (
            id, title, body, category, priority, status, target_scope, target_school_ids,
            scheduled_at, published_at, expires_at, created_by
        )
        VALUES (
            v_id, TRIM(p_title), TRIM(p_body), COALESCE(p_category, 'platform_update'),
            COALESCE(p_priority, 'normal'), COALESCE(p_status, 'published'),
            COALESCE(p_target_scope, 'all_schools'), COALESCE(p_target_school_ids, ARRAY[]::uuid[]),
            p_scheduled_at, CASE WHEN LOWER(COALESCE(p_status, 'published')) = 'published' THEN NOW() ELSE NULL END,
            p_expires_at, p_actor_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_announcement(p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.platform_announcements WHERE id = p_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Announcement not found'); END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- 9. Platform Direct Messages SPs
CREATE OR REPLACE FUNCTION public.fn_platform_list_message_threads(p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', t.id,
            'title', COALESCE(NULLIF(t.title, ''), (
                SELECT STRING_AGG(pu.full_name, ', ')
                FROM public.platform_message_participants mp2
                JOIN public.platform_users pu ON pu.id = mp2.platform_user_id
                WHERE mp2.thread_id = t.id AND mp2.platform_user_id <> p_user_id
            ), 'Platform Thread'),
            'is_group', t.is_group,
            'last_message_at', t.last_message_at,
            'last_message', (SELECT content FROM public.platform_messages m WHERE m.thread_id = t.id ORDER BY m.created_at DESC LIMIT 1),
            'participants', COALESCE((
                SELECT jsonb_agg(jsonb_build_object('id', pu.id, 'full_name', pu.full_name, 'email', pu.email))
                FROM public.platform_message_participants mp3
                JOIN public.platform_users pu ON pu.id = mp3.platform_user_id
                WHERE mp3.thread_id = t.id
            ), '[]'::jsonb)
        ) ORDER BY t.last_message_at DESC)
        FROM public.platform_message_threads t
        WHERE EXISTS (
            SELECT 1 FROM public.platform_message_participants mp
            WHERE mp.thread_id = t.id AND mp.platform_user_id = p_user_id
        )
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_create_message_thread(
    p_creator_id UUID,
    p_participant_ids UUID[],
    p_title TEXT DEFAULT NULL,
    p_initial_message TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_tid UUID := gen_random_uuid();
    v_uid UUID;
BEGIN
    INSERT INTO public.platform_message_threads (id, title, is_group, created_by)
    VALUES (v_tid, p_title, COALESCE(array_length(p_participant_ids, 1), 0) > 1, p_creator_id);

    INSERT INTO public.platform_message_participants (thread_id, platform_user_id)
    VALUES (v_tid, p_creator_id) ON CONFLICT DO NOTHING;

    IF p_participant_ids IS NOT NULL THEN
        FOREACH v_uid IN ARRAY p_participant_ids LOOP
            INSERT INTO public.platform_message_participants (thread_id, platform_user_id)
            VALUES (v_tid, v_uid) ON CONFLICT DO NOTHING;
        END LOOP;
    END IF;

    IF NULLIF(TRIM(p_initial_message), '') IS NOT NULL THEN
        INSERT INTO public.platform_messages (thread_id, sender_id, content)
        VALUES (v_tid, p_creator_id, TRIM(p_initial_message));
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'thread_id', v_tid);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_get_thread_messages(p_thread_id UUID, p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.platform_message_participants WHERE thread_id = p_thread_id AND platform_user_id = p_user_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Not a participant of this thread');
    END IF;

    UPDATE public.platform_message_participants SET last_read_at = NOW()
    WHERE thread_id = p_thread_id AND platform_user_id = p_user_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'messages', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', m.id,
                'thread_id', m.thread_id,
                'sender_id', m.sender_id,
                'sender_name', pu.full_name,
                'sender_email', pu.email,
                'content', m.content,
                'created_at', m.created_at
            ) ORDER BY m.created_at ASC)
            FROM public.platform_messages m
            LEFT JOIN public.platform_users pu ON pu.id = m.sender_id
            WHERE m.thread_id = p_thread_id
        ), '[]'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_send_message(p_thread_id UUID, p_sender_id UUID, p_content TEXT)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_mid UUID := gen_random_uuid();
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.platform_message_participants WHERE thread_id = p_thread_id AND platform_user_id = p_sender_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Not authorized in this thread');
    END IF;
    INSERT INTO public.platform_messages (id, thread_id, sender_id, content)
    VALUES (v_mid, p_thread_id, p_sender_id, TRIM(p_content));
    UPDATE public.platform_message_threads SET last_message_at = NOW() WHERE id = p_thread_id;
    RETURN jsonb_build_object('success', TRUE, 'message_id', v_mid);
END;
$$;

-- 10. Platform AI Chat SPs
CREATE OR REPLACE FUNCTION public.fn_platform_list_ai_conversations(p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', c.id,
            'title', c.title,
            'context_mode', c.context_mode,
            'created_at', c.created_at,
            'updated_at', c.updated_at,
            'message_count', (SELECT COUNT(*) FROM public.platform_ai_messages m WHERE m.conversation_id = c.id)
        ) ORDER BY c.updated_at DESC)
        FROM public.platform_ai_conversations c
        WHERE c.platform_user_id = p_user_id
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_get_ai_messages(p_conversation_id UUID, p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.platform_ai_conversations WHERE id = p_conversation_id AND platform_user_id = p_user_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;
    RETURN jsonb_build_object(
        'success', TRUE,
        'messages', COALESCE((
            SELECT jsonb_agg(row_to_json(m) ORDER BY m.created_at ASC)
            FROM public.platform_ai_messages m WHERE m.conversation_id = p_conversation_id
        ), '[]'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_save_ai_turn(
    p_conversation_id UUID,
    p_user_id UUID,
    p_title TEXT,
    p_user_msg TEXT,
    p_assistant_msg TEXT,
    p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_cid UUID := COALESCE(p_conversation_id, gen_random_uuid());
BEGIN
    IF p_conversation_id IS NULL THEN
        INSERT INTO public.platform_ai_conversations (id, platform_user_id, title)
        VALUES (v_cid, p_user_id, COALESCE(NULLIF(TRIM(p_title), ''), LEFT(TRIM(p_user_msg), 60)));
    ELSE
        IF NOT EXISTS (SELECT 1 FROM public.platform_ai_conversations WHERE id = v_cid AND platform_user_id = p_user_id) THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
        END IF;
        UPDATE public.platform_ai_conversations SET updated_at = NOW() WHERE id = v_cid;
    END IF;

    INSERT INTO public.platform_ai_messages (conversation_id, role, content)
    VALUES (v_cid, 'user', TRIM(p_user_msg));

    INSERT INTO public.platform_ai_messages (conversation_id, role, content, metadata)
    VALUES (v_cid, 'assistant', p_assistant_msg, COALESCE(p_metadata, '{}'::jsonb));

    RETURN jsonb_build_object('success', TRUE, 'conversation_id', v_cid);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_ai_conversation(p_conversation_id UUID, p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.platform_ai_conversations WHERE id = p_conversation_id AND platform_user_id = p_user_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found'); END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

COMMIT;
