-- ============================================================================
-- Migration 638: Performance Stored Procedures & Indexes
-- Description: Replaces expensive unpaginated PostgREST full-table scans and
--              in-Python aggregations with fast indexed PostgreSQL functions:
--              - public.fn_perf_get_users_list
--              - public.fn_perf_get_users_stats
--              - public.fn_perf_get_schools_with_counts
--              - public.fn_perf_get_roles_with_counts
--              - public.fn_perf_get_audit_log_metrics
--              - public.fn_perf_get_active_exam_cleanup_candidates
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- Indexes to eliminate sequential scans on hot admin & auth paths
-- ----------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_profiles_created_at_desc
    ON public.profiles(created_at DESC);

CREATE INDEX IF NOT EXISTS idx_profiles_manager_id
    ON public.profiles(manager_id)
    WHERE manager_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_profiles_status
    ON public.profiles(status);

CREATE INDEX IF NOT EXISTS idx_user_active_sessions_token_expires
    ON public.user_active_sessions(token, expires_at);

CREATE INDEX IF NOT EXISTS idx_exam_sessions_active_status
    ON public.exam_sessions(exam_id, status)
    WHERE status IN ('in_progress', 'active', 'paused');

-- ----------------------------------------------------------------------------
-- 1. Fast Users List with School & Manager Enrichment (Optional Pagination)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_perf_get_users_list(
    p_role TEXT DEFAULT NULL,
    p_school_id UUID DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_limit INT DEFAULT NULL,
    p_offset INT DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_search TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_total BIGINT := 0;
    v_users JSONB := '[]'::jsonb;
BEGIN
    SELECT COUNT(*)
    INTO v_total
    FROM public.profiles p
    WHERE (p_role IS NULL OR p.role = p_role)
      AND (p_school_id IS NULL OR p.school_id = p_school_id)
      AND (p_status IS NULL OR LOWER(COALESCE(p.status, 'Active')) = LOWER(p_status))
      AND (p_department IS NULL OR p.department = p_department)
      AND (
          v_search IS NULL
          OR p.full_name ILIKE '%' || v_search || '%'
          OR p.email ILIKE '%' || v_search || '%'
          OR COALESCE(p.user_id, '') ILIKE '%' || v_search || '%'
          OR COALESCE(p.phone, '') ILIKE '%' || v_search || '%'
      );

    SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb)
    INTO v_users
    FROM (
        SELECT
            jsonb_strip_nulls(jsonb_build_object(
                'id', p.id,
                'user_id', p.user_id,
                'school_id', p.school_id,
                'school_name', CASE WHEN s.name IS NOT NULL THEN s.name WHEN p.role = 'super_admin' THEN 'System-wide' ELSE 'Unknown' END,
                'school_status', s.subscription_status,
                'full_name', p.full_name,
                'email', p.email,
                'phone', p.phone,
                'role', p.role,
                'class', p.class,
                'department', p.department,
                'designation', p.designation,
                'roll_number', p.roll_number,
                'employee_id', p.employee_id,
                'gender', p.gender,
                'date_of_birth', p.date_of_birth,
                'blood_group', p.blood_group,
                'admission_number', p.admission_number,
                'nationality', p.nationality,
                'religion', p.religion,
                'category', p.category,
                'address', p.address,
                'house', p.house,
                'avatar_url', p.avatar_url,
                'father_name', p.father_name,
                'father_phone', p.father_phone,
                'mother_name', p.mother_name,
                'mother_phone', p.mother_phone,
                'local_guardian', p.local_guardian,
                'qualification', p.qualification,
                'experience_years', p.experience_years,
                'rating', p.rating,
                'xp_points', p.xp_points,
                'session', p.session,
                'bio', p.bio,
                'joining_date', p.joining_date,
                'specialization', p.specialization,
                'status', CASE
                    WHEN p.lockout_until IS NOT NULL AND p.lockout_until > NOW() THEN 'Locked'
                    ELSE COALESCE(p.status, 'Active')
                END,
                'lockout_until', p.lockout_until
            ) || jsonb_build_object(
                'two_factor_enabled', p.two_factor_enabled,
                'manager_id', p.manager_id,
                'manager_name', mgr.full_name,
                'manager_email', mgr.email,
                'manager_role', mgr.role,
                'manager_avatar_url', mgr.avatar_url,
                'manager_department', mgr.department,
                'ward_student_id', p.ward_student_id,
                'is_verified', p.is_verified,
                'is_online', p.is_online,
                'last_login', p.last_login,
                'last_seen_at', p.last_seen_at,
                'created_at', p.created_at,
                'updated_at', p.updated_at,
                'city', p.city,
                'state', p.state,
                'country', p.country,
                'pincode', p.pincode
            )) AS row_obj
        FROM public.profiles p
        LEFT JOIN public.schools s ON s.id = p.school_id
        LEFT JOIN public.profiles mgr ON mgr.id = p.manager_id
        WHERE (p_role IS NULL OR p.role = p_role)
          AND (p_school_id IS NULL OR p.school_id = p_school_id)
          AND (p_status IS NULL OR LOWER(CASE WHEN p.lockout_until IS NOT NULL AND p.lockout_until > NOW() THEN 'Locked' ELSE COALESCE(p.status, 'Active') END) = LOWER(p_status))
          AND (p_department IS NULL OR LOWER(COALESCE(p.department, '')) = LOWER(p_department))
          AND (
              v_search IS NULL
              OR p.full_name ILIKE '%' || v_search || '%'
              OR p.email ILIKE '%' || v_search || '%'
              OR COALESCE(p.user_id, '') ILIKE '%' || v_search || '%'
              OR COALESCE(p.phone, '') ILIKE '%' || v_search || '%'
          )
        ORDER BY p.created_at DESC NULLS LAST, p.id
        LIMIT CASE WHEN p_limit IS NOT NULL AND p_limit > 0 THEN p_limit ELSE NULL END
        OFFSET GREATEST(COALESCE(p_offset, 0), 0)
    ) sub;

    RETURN jsonb_build_object(
        'users', v_users,
        'count', v_total
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 2. Fast User Stats Aggregation (Replaces 3 Full-Table Scans)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_perf_get_users_stats(
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_today_start TIMESTAMPTZ := date_trunc('day', NOW() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC';
    v_month_start TIMESTAMPTZ := date_trunc('month', NOW() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC';
    v_total BIGINT := 0;
    v_active BIGINT := 0;
    v_inactive BIGINT := 0;
    v_locked BIGINT := 0;
    v_new_month BIGINT := 0;
    v_regs_today BIGINT := 0;
    v_logins_today BIGINT := 0;
    v_role_breakdown JSONB := '{}'::jsonb;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (
            WHERE NOT ((p.lockout_until IS NOT NULL AND p.lockout_until > NOW()) OR COALESCE(p.status, 'Active') = 'Locked')
              AND COALESCE(p.status, 'Active') <> 'Inactive'
        ),
        COUNT(*) FILTER (
            WHERE NOT ((p.lockout_until IS NOT NULL AND p.lockout_until > NOW()) OR COALESCE(p.status, 'Active') = 'Locked')
              AND COALESCE(p.status, 'Active') = 'Inactive'
        ),
        COUNT(*) FILTER (
            WHERE (p.lockout_until IS NOT NULL AND p.lockout_until > NOW())
               OR COALESCE(p.status, 'Active') = 'Locked'
        ),
        COUNT(*) FILTER (WHERE p.created_at >= v_month_start),
        COUNT(*) FILTER (WHERE p.created_at >= v_today_start)
    INTO v_total, v_active, v_inactive, v_locked, v_new_month, v_regs_today
    FROM public.profiles p
    WHERE (p_school_id IS NULL OR p.school_id = p_school_id);

    SELECT COALESCE(jsonb_object_agg(role_key, role_cnt), '{}'::jsonb)
    INTO v_role_breakdown
    FROM (
        SELECT COALESCE(NULLIF(TRIM(p.role), ''), 'user') AS role_key, COUNT(*) AS role_cnt
        FROM public.profiles p
        WHERE (p_school_id IS NULL OR p.school_id = p_school_id)
        GROUP BY 1
    ) r;

    SELECT COUNT(*)
    INTO v_logins_today
    FROM public.audit_logs a
    WHERE a.created_at >= v_today_start
      AND a.event_type = 'Login'
      AND (p_school_id IS NULL OR a.school_id = p_school_id);

    RETURN jsonb_build_object(
        'total_users', v_total,
        'active_users', v_active,
        'inactive_users', v_inactive,
        'locked_users', v_locked,
        'new_this_month', v_new_month,
        'role_breakdown', v_role_breakdown,
        'activity_summary', jsonb_build_object(
            'logins_today', v_logins_today,
            'new_registrations_today', v_regs_today
        )
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. Schools List with Aggregated User Counts
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_perf_get_schools_with_counts()
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    FROM (
        SELECT
            s.*,
            COALESCE(pc.cnt, 0)::INT AS existing_users
        FROM public.schools s
        LEFT JOIN (
            SELECT school_id, COUNT(*) AS cnt
            FROM public.profiles
            WHERE school_id IS NOT NULL
            GROUP BY school_id
        ) pc ON pc.school_id = s.id
        ORDER BY s.name ASC NULLS LAST
    ) t;
$$;

-- ----------------------------------------------------------------------------
-- 4. Role User Counts Map (Replaces Full Profiles Scan in list_roles)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_perf_get_role_user_counts()
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_object_agg(role_name, cnt), '{}'::jsonb)
    FROM (
        SELECT role AS role_name, COUNT(*)::INT AS cnt
        FROM public.profiles
        WHERE role IS NOT NULL AND TRIM(role) <> ''
        GROUP BY role
    ) t;
$$;

-- ----------------------------------------------------------------------------
-- 5. Fast 7-Day vs Previous-7-Day Audit Log Metrics
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_perf_get_audit_log_metrics(
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_now TIMESTAMPTZ := NOW();
    v_7d TIMESTAMPTZ := v_now - INTERVAL '7 days';
    v_14d TIMESTAMPTZ := v_now - INTERVAL '14 days';
    v_curr_total BIGINT := 0;
    v_curr_failed BIGINT := 0;
    v_curr_critical BIGINT := 0;
    v_curr_users BIGINT := 0;
    v_curr_changes BIGINT := 0;
    v_prev_total BIGINT := 0;
    v_prev_failed BIGINT := 0;
    v_prev_critical BIGINT := 0;
    v_prev_users BIGINT := 0;
    v_prev_changes BIGINT := 0;
BEGIN
    SELECT
        COUNT(*) FILTER (WHERE created_at >= v_7d),
        COUNT(*) FILTER (WHERE created_at >= v_7d AND (status = 'Failed' OR event_type = 'Login Failed')),
        COUNT(*) FILTER (WHERE created_at >= v_7d AND (status = 'Failed' OR event_type = 'Permission Change')),
        COUNT(DISTINCT user_email) FILTER (WHERE created_at >= v_7d AND user_email IS NOT NULL),
        COUNT(*) FILTER (WHERE created_at >= v_7d AND event_type IN ('Create', 'Update', 'Delete', 'Bulk Update')),
        COUNT(*) FILTER (WHERE created_at >= v_14d AND created_at < v_7d),
        COUNT(*) FILTER (WHERE created_at >= v_14d AND created_at < v_7d AND (status = 'Failed' OR event_type = 'Login Failed')),
        COUNT(*) FILTER (WHERE created_at >= v_14d AND created_at < v_7d AND (status = 'Failed' OR event_type = 'Permission Change')),
        COUNT(DISTINCT user_email) FILTER (WHERE created_at >= v_14d AND created_at < v_7d AND user_email IS NOT NULL),
        COUNT(*) FILTER (WHERE created_at >= v_14d AND created_at < v_7d AND event_type IN ('Create', 'Update', 'Delete', 'Bulk Update'))
    INTO
        v_curr_total, v_curr_failed, v_curr_critical, v_curr_users, v_curr_changes,
        v_prev_total, v_prev_failed, v_prev_critical, v_prev_users, v_prev_changes
    FROM public.audit_logs
    WHERE created_at >= v_14d
      AND (p_school_id IS NULL OR school_id = p_school_id);

    RETURN jsonb_build_object(
        'curr_total', v_curr_total,
        'curr_failed', v_curr_failed,
        'curr_critical', v_curr_critical,
        'curr_users', v_curr_users,
        'curr_changes', v_curr_changes,
        'prev_total', v_prev_total,
        'prev_failed', v_prev_failed,
        'prev_critical', v_prev_critical,
        'prev_users', v_prev_users,
        'prev_changes', v_prev_changes
    );
END;
$$;

COMMIT;
