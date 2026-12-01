-- ============================================================================
-- Migration 639: Institute Dashboard & Scoped Global Search Stored Procedures
-- Description: Provides school-scoped dashboard metrics + full institute
--              identity card payload and scoped global search via PostgreSQL
--              functions:
--              - public.fn_get_institute_dashboard_summary
--              - public.fn_global_search_scoped
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Scoped Dashboard Summary + Institute Information Payload
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_get_institute_dashboard_summary(
    p_school_id UUID DEFAULT NULL,
    p_days_count INT DEFAULT 7,
    p_user_days_count INT DEFAULT 7,
    p_rev_days_count INT DEFAULT 7
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_now TIMESTAMPTZ := NOW();
    v_range_start TIMESTAMPTZ := v_now - make_interval(days => GREATEST(COALESCE(p_days_count, 7), 1));
    v_rev_start TIMESTAMPTZ := v_now - make_interval(days => GREATEST(COALESCE(p_rev_days_count, 7), 1));
    v_30d TIMESTAMPTZ := v_now - INTERVAL '30 days';
    v_60d TIMESTAMPTZ := v_now - INTERVAL '60 days';

    v_institute JSONB := NULL;
    v_schools_list JSONB := '[]'::jsonb;
    v_inst_overview JSONB := jsonb_build_object('active', 0, 'inactive', 0, 'pending', 0, 'suspended', 0);

    v_total_institutions BIGINT := 0;
    v_institutions_this_week BIGINT := 0;
    v_total_users BIGINT := 0;
    v_users_this_week BIGINT := 0;
    v_total_students BIGINT := 0;
    v_students_this_week BIGINT := 0;
    v_total_staff BIGINT := 0;
    v_staff_this_week BIGINT := 0;

    v_total_revenue NUMERIC := 0;
    v_pending_collections NUMERIC := 0;
    v_refunds NUMERIC := 0;
    v_rev_last_30 NUMERIC := 0;
    v_rev_prev_30 NUMERIC := 0;

    v_pending_schools_count BIGINT := 0;
    v_inactive_staff_count BIGINT := 0;
    v_suspended_schools_count BIGINT := 0;
    v_last_backup_at TIMESTAMPTZ := NULL;
    v_recent_activities JSONB := '[]'::jsonb;
    v_active_sessions BIGINT := 0;
    v_db_size_bytes BIGINT := 0;

    v_att_present BIGINT := 0;
    v_att_total BIGINT := 0;

    v_total_fleet BIGINT := 0;
    v_active_fleet BIGINT := 0;
    v_total_routes BIGINT := 0;
    v_total_distance_km NUMERIC := 0;

    v_total_hostel_beds BIGINT := 0;
    v_occupied_hostel_beds BIGINT := 0;
    v_active_hostellers BIGINT := 0;
    v_hostel_out_count BIGINT := 0;
    v_hostel_overdue_curfew BIGINT := 0;
    v_hostel_complaints_count BIGINT := 0;
    v_hostel_urgent_complaints BIGINT := 0;

    v_active_job_openings BIGINT := 0;
    v_applications_count BIGINT := 0;
    v_interviews_scheduled BIGINT := 0;

    v_visitors_today BIGINT := 0;
    v_visitors_on_campus BIGINT := 0;
    v_visitors_checked_out BIGINT := 0;

    v_user_overview_chart JSONB := '[]'::jsonb;
    v_campuses_count BIGINT := 0;
    v_day_names TEXT[] := ARRAY['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    v_month_names TEXT[] := ARRAY['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    v_i INT;
    v_start_day TIMESTAMPTZ;
    v_end_day TIMESTAMPTZ;
    v_added BIGINT;
    v_active BIGINT;
    v_label TEXT;
BEGIN
    -- Institute metadata when scoped to a school
    IF p_school_id IS NOT NULL THEN
        SELECT COUNT(*) INTO v_campuses_count
        FROM public.campuses
        WHERE school_id = p_school_id;

        SELECT jsonb_build_object(
            'id', s.id,
            'name', s.name,
            'address', s.address,
            'phone', s.phone,
            'board', s.board,
            'logo_url', s.logo_url,
            'owner_name', s.owner_name,
            'owner_email', s.owner_email,
            'subscription_status', s.subscription_status,
            'subscription_tier', s.subscription_tier,
            'subscription_start_date', s.subscription_start_date,
            'subscription_end_date', s.subscription_end_date,
            'pricing_model', s.pricing_model,
            'pricing_rate', s.pricing_rate,
            'max_students', s.max_students,
            'module_toggles', COALESCE(s.module_toggles, '{}'::jsonb),
            'campuses_count', v_campuses_count,
            'created_at', s.created_at
        )
        INTO v_institute
        FROM public.schools s
        WHERE s.id = p_school_id
        LIMIT 1;
    END IF;

    -- 1. Institutions
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE created_at >= v_range_start),
        COUNT(*) FILTER (WHERE LOWER(COALESCE(subscription_status, '')) = 'new'),
        COUNT(*) FILTER (WHERE LOWER(COALESCE(subscription_status, '')) IN ('suspended', 'expired'))
    INTO v_total_institutions, v_institutions_this_week, v_pending_schools_count, v_suspended_schools_count
    FROM public.schools
    WHERE (p_school_id IS NULL OR id = p_school_id);

    SELECT jsonb_build_object(
        'active', COUNT(*) FILTER (WHERE LOWER(COALESCE(subscription_status, '')) = 'active'),
        'inactive', COUNT(*) FILTER (WHERE LOWER(COALESCE(subscription_status, '')) NOT IN ('active', 'new', 'pending_approval', 'suspended', 'expired')),
        'pending', COUNT(*) FILTER (WHERE LOWER(COALESCE(subscription_status, '')) IN ('new', 'pending_approval')),
        'suspended', COUNT(*) FILTER (WHERE LOWER(COALESCE(subscription_status, '')) IN ('suspended', 'expired'))
    )
    INTO v_inst_overview
    FROM public.schools
    WHERE (p_school_id IS NULL OR id = p_school_id);

    IF p_school_id IS NOT NULL THEN
        SELECT COALESCE(
            jsonb_agg(jsonb_build_object('id', id::text, 'name', name)),
            '[]'::jsonb
        )
        INTO v_schools_list
        FROM public.schools
        WHERE id = p_school_id;
    ELSE
        SELECT jsonb_build_array(jsonb_build_object('id', 'all', 'name', 'All Campuses (Enterprise)'))
               || COALESCE(
                   (SELECT jsonb_agg(jsonb_build_object('id', t.id::text, 'name', t.name))
                    FROM (SELECT id, name FROM public.schools ORDER BY name LIMIT 50) t),
                   '[]'::jsonb
               )
        INTO v_schools_list;
    END IF;

    -- 2. Users / Students / Staff
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE created_at >= v_range_start),
        COUNT(*) FILTER (WHERE role = 'student'),
        COUNT(*) FILTER (WHERE role = 'student' AND created_at >= v_range_start),
        COUNT(*) FILTER (WHERE role NOT IN ('student', 'parent', 'super_admin')),
        COUNT(*) FILTER (WHERE role NOT IN ('student', 'parent', 'super_admin') AND created_at >= v_range_start),
        COUNT(*) FILTER (WHERE role NOT IN ('student', 'parent', 'super_admin') AND LOWER(COALESCE(status, 'active')) = 'inactive')
    INTO
        v_total_users, v_users_this_week,
        v_total_students, v_students_this_week,
        v_total_staff, v_staff_this_week,
        v_inactive_staff_count
    FROM public.profiles
    WHERE (p_school_id IS NULL OR school_id = p_school_id);

    IF v_institute IS NOT NULL THEN
        v_institute := v_institute || jsonb_build_object(
            'existing_users', v_total_users,
            'students_count', v_total_students,
            'staff_count', v_total_staff
        );
    END IF;

    -- 3. Revenue & Payments
    SELECT
        COALESCE(SUM(amount) FILTER (WHERE status = 'success' AND COALESCE(paid_at, created_at) >= v_rev_start), 0),
        COALESCE(SUM(amount) FILTER (WHERE status = 'pending' AND created_at >= v_rev_start), 0),
        COALESCE(SUM(refund_amount) FILTER (WHERE COALESCE(refund_status, 'none') <> 'none' AND created_at >= v_rev_start), 0),
        COALESCE(SUM(amount) FILTER (WHERE status = 'success' AND COALESCE(paid_at, created_at) >= v_30d), 0),
        COALESCE(SUM(amount) FILTER (WHERE status = 'success' AND COALESCE(paid_at, created_at) >= v_60d AND COALESCE(paid_at, created_at) < v_30d), 0)
    INTO v_total_revenue, v_pending_collections, v_refunds, v_rev_last_30, v_rev_prev_30
    FROM public.payments
    WHERE (p_school_id IS NULL OR school_id = p_school_id);

    -- 4. User Overview Chart
    IF COALESCE(p_user_days_count, 7) <= 7 THEN
        FOR v_i IN 0..6 LOOP
            v_start_day := date_trunc('day', v_now) - make_interval(days => (6 - v_i));
            v_end_day := v_start_day + INTERVAL '1 day' - INTERVAL '1 microsecond';
            SELECT COUNT(*) INTO v_added
            FROM public.profiles
            WHERE (p_school_id IS NULL OR school_id = p_school_id)
              AND created_at >= v_start_day AND created_at <= v_end_day;

            SELECT COUNT(DISTINCT uas.user_id) INTO v_active
            FROM public.user_active_sessions uas
            LEFT JOIN public.profiles p ON p.id = uas.user_id
            WHERE (p_school_id IS NULL OR p.school_id = p_school_id)
              AND uas.created_at >= v_start_day AND uas.created_at <= v_end_day;

            v_label := v_day_names[EXTRACT(ISODOW FROM v_start_day)::INT];
            v_user_overview_chart := v_user_overview_chart || jsonb_build_object(
                'day', v_label, 'label', v_label, 'added', v_added, 'active', v_active
            );
        END LOOP;
    ELSIF p_user_days_count <= 31 THEN
        FOR v_i IN 0..3 LOOP
            v_start_day := v_now - make_interval(days => (28 - v_i * 7));
            v_end_day := v_now - make_interval(days => (28 - (v_i + 1) * 7));
            SELECT COUNT(*) INTO v_added
            FROM public.profiles
            WHERE (p_school_id IS NULL OR school_id = p_school_id)
              AND created_at >= v_start_day AND created_at <= v_end_day;

            SELECT COUNT(DISTINCT uas.user_id) INTO v_active
            FROM public.user_active_sessions uas
            LEFT JOIN public.profiles p ON p.id = uas.user_id
            WHERE (p_school_id IS NULL OR p.school_id = p_school_id)
              AND uas.created_at >= v_start_day AND uas.created_at <= v_end_day;

            v_label := 'Wk ' || (v_i + 1)::TEXT;
            v_user_overview_chart := v_user_overview_chart || jsonb_build_object(
                'day', v_label, 'label', v_label, 'added', v_added, 'active', v_active
            );
        END LOOP;
    ELSE
        FOR v_i IN 0..11 LOOP
            v_start_day := date_trunc('month', v_now) - make_interval(months => (11 - v_i));
            v_end_day := v_start_day + INTERVAL '1 month' - INTERVAL '1 microsecond';
            SELECT COUNT(*) INTO v_added
            FROM public.profiles
            WHERE (p_school_id IS NULL OR school_id = p_school_id)
              AND created_at >= v_start_day AND created_at <= v_end_day;

            SELECT COUNT(DISTINCT uas.user_id) INTO v_active
            FROM public.user_active_sessions uas
            LEFT JOIN public.profiles p ON p.id = uas.user_id
            WHERE (p_school_id IS NULL OR p.school_id = p_school_id)
              AND uas.created_at >= v_start_day AND uas.created_at <= v_end_day;

            v_label := v_month_names[EXTRACT(MONTH FROM v_start_day)::INT];
            v_user_overview_chart := v_user_overview_chart || jsonb_build_object(
                'day', v_label, 'label', v_label, 'added', v_added, 'active', v_active
            );
        END LOOP;
    END IF;

    -- 5. Recent Audit Activities & Backup Timestamp
    SELECT created_at INTO v_last_backup_at
    FROM public.audit_logs
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND (module ILIKE '%backup%' OR action ILIKE '%backup%' OR event_type ILIKE '%backup%')
    ORDER BY created_at DESC
    LIMIT 1;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'status', status,
        'event_type', event_type,
        'created_at', created_at,
        'user_email', user_email,
        'action', action,
        'resource', resource,
        'module', module
    )), '[]'::jsonb)
    INTO v_recent_activities
    FROM (
        SELECT status, event_type, created_at, user_email, action, resource, module
        FROM public.audit_logs
        WHERE (p_school_id IS NULL OR school_id = p_school_id)
        ORDER BY created_at DESC
        LIMIT 6
    ) a;

    -- 6. Active sessions & DB size
    IF p_school_id IS NOT NULL THEN
        SELECT COUNT(*) INTO v_active_sessions
        FROM public.user_active_sessions uas
        JOIN public.profiles p ON p.id = uas.user_id
        WHERE p.school_id = p_school_id AND uas.expires_at > v_now;
    ELSE
        SELECT COUNT(*) INTO v_active_sessions FROM auth.sessions;
    END IF;
    SELECT pg_database_size(current_database()) INTO v_db_size_bytes;

    -- 7. Attendance
    SELECT
        COALESCE(COUNT(*) FILTER (WHERE status = 'present'), 0),
        COALESCE(COUNT(*), 0)
    INTO v_att_present, v_att_total
    FROM public.attendance_daily_records
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND attendance_date = CURRENT_DATE;

    -- 8. Transport & Fleet
    SELECT COUNT(*), COUNT(*) FILTER (WHERE status = 'active')
    INTO v_total_fleet, v_active_fleet
    FROM public.vehicles
    WHERE (p_school_id IS NULL OR school_id = p_school_id);

    SELECT COUNT(*), COALESCE(SUM(distance_km), 0)
    INTO v_total_routes, v_total_distance_km
    FROM public.transport_routes
    WHERE (p_school_id IS NULL OR school_id = p_school_id);

    -- 9. Hostel
    SELECT COUNT(*), COUNT(*) FILTER (WHERE status = 'occupied')
    INTO v_total_hostel_beds, v_occupied_hostel_beds
    FROM public.hostel_beds
    WHERE (p_school_id IS NULL OR school_id = p_school_id);

    SELECT COUNT(*)
    INTO v_active_hostellers
    FROM public.hostel_allocations
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND allocation_status IN ('allocated', 'active');

    SELECT
        COUNT(*) FILTER (WHERE used_exit_at IS NOT NULL AND used_return_at IS NULL),
        COUNT(*) FILTER (WHERE used_exit_at IS NOT NULL AND used_return_at IS NULL AND valid_until < v_now)
    INTO v_hostel_out_count, v_hostel_overdue_curfew
    FROM public.hostel_gate_passes
    WHERE (p_school_id IS NULL OR school_id = p_school_id);

    SELECT
        COUNT(*) FILTER (WHERE status NOT IN ('resolved', 'closed', 'canceled')),
        COUNT(*) FILTER (WHERE status NOT IN ('resolved', 'closed', 'canceled') AND priority IN ('Urgent', 'High'))
    INTO v_hostel_complaints_count, v_hostel_urgent_complaints
    FROM public.hostel_complaints
    WHERE (p_school_id IS NULL OR school_id = p_school_id);

    -- 10. Recruitment
    SELECT COUNT(*) INTO v_active_job_openings
    FROM public.recruitment_jobs
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND is_deleted = FALSE
      AND (p_school_id IS NULL OR publishing_status = 'published');

    SELECT COUNT(*) INTO v_applications_count
    FROM public.recruitment_applications
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND is_deleted = FALSE;

    SELECT COUNT(*) INTO v_interviews_scheduled
    FROM public.recruitment_interviews
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND status = 'Scheduled';

    -- 11. Visitors
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE check_in_at IS NOT NULL AND actual_check_out_at IS NULL),
        COUNT(*) FILTER (WHERE actual_check_out_at IS NOT NULL)
    INTO v_visitors_today, v_visitors_on_campus, v_visitors_checked_out
    FROM public.visitor_visits
    WHERE (p_school_id IS NULL OR school_id = p_school_id);

    RETURN jsonb_build_object(
        'institute', v_institute,
        'schools_list', v_schools_list,
        'total_institutions', v_total_institutions,
        'institutions_this_week', v_institutions_this_week,
        'institutions_overview', v_inst_overview,
        'total_users', v_total_users,
        'users_this_week', v_users_this_week,
        'total_students', v_total_students,
        'students_this_week', v_students_this_week,
        'total_staff', v_total_staff,
        'staff_this_week', v_staff_this_week,
        'total_revenue', v_total_revenue,
        'pending_collections', v_pending_collections,
        'refunds', v_refunds,
        'rev_last_30', v_rev_last_30,
        'rev_prev_30', v_rev_prev_30,
        'user_overview_chart', v_user_overview_chart,
        'pending_schools_count', v_pending_schools_count,
        'inactive_staff_count', v_inactive_staff_count,
        'suspended_schools_count', v_suspended_schools_count,
        'last_backup_at', v_last_backup_at,
        'recent_activities', v_recent_activities,
        'active_sessions', v_active_sessions,
        'db_size_bytes', v_db_size_bytes,
        'att_present', v_att_present,
        'att_total', v_att_total,
        'total_fleet', v_total_fleet,
        'active_fleet', v_active_fleet,
        'total_routes', v_total_routes,
        'total_distance_km', v_total_distance_km,
        'total_hostel_beds', v_total_hostel_beds,
        'occupied_hostel_beds', v_occupied_hostel_beds,
        'active_hostellers', v_active_hostellers,
        'hostel_out_count', v_hostel_out_count,
        'hostel_overdue_curfew', v_hostel_overdue_curfew,
        'hostel_complaints_count', v_hostel_complaints_count,
        'hostel_urgent_complaints', v_hostel_urgent_complaints,
        'active_job_openings', v_active_job_openings,
        'applications_count', v_applications_count,
        'interviews_scheduled', v_interviews_scheduled,
        'visitors_today', v_visitors_today,
        'visitors_on_campus', v_visitors_on_campus,
        'visitors_checked_out', v_visitors_checked_out
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 2. Scoped Global Search for Super Admin & School Admins
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_global_search_scoped(
    p_query TEXT,
    p_school_id UUID DEFAULT NULL,
    p_is_super_admin BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_q TEXT := '%' || TRIM(COALESCE(p_query, '')) || '%';
    v_res JSONB := '[]'::jsonb;
BEGIN
    IF TRIM(COALESCE(p_query, '')) = '' THEN
        RETURN '[]'::jsonb;
    END IF;

    -- Schools (only their school if not super_admin)
    SELECT v_res || COALESCE(jsonb_agg(jsonb_build_object(
        'title', s.name,
        'type', 'school',
        'subtitle', 'Status: ' || COALESCE(s.subscription_status, 'active'),
        'route', CASE WHEN p_is_super_admin THEN '/admin/schools' ELSE '/admin/dashboard' END
    )), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT id, name, subscription_status
        FROM public.schools
        WHERE name ILIKE v_q
          AND (p_is_super_admin OR id = p_school_id)
        LIMIT 5
    ) s;

    -- Users (scoped by school_id for school admins)
    SELECT v_res || COALESCE(jsonb_agg(jsonb_build_object(
        'title', COALESCE(NULLIF(TRIM(u.full_name), ''), 'No Name'),
        'type', 'user',
        'subtitle', INITCAP(COALESCE(u.role, 'user')) || ' • ' || COALESCE(u.email, ''),
        'route', '/admin/users'
    )), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT id, full_name, email, role
        FROM public.profiles
        WHERE (full_name ILIKE v_q OR email ILIKE v_q)
          AND (p_is_super_admin OR school_id = p_school_id)
        LIMIT 8
    ) u;

    -- Audit logs (scoped by school_id for school admins)
    SELECT v_res || COALESCE(jsonb_agg(jsonb_build_object(
        'title', COALESCE(NULLIF(TRIM(a.action), ''), 'Action'),
        'type', 'system',
        'subtitle', COALESCE(a.user_name, 'System') || ' in module ' || COALESCE(a.module, 'System'),
        'route', '/admin/audit-log'
    )), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT action, user_name, module
        FROM public.audit_logs
        WHERE (action ILIKE v_q OR module ILIKE v_q OR user_name ILIKE v_q)
          AND (p_is_super_admin OR school_id = p_school_id)
        ORDER BY created_at DESC
        LIMIT 5
    ) a;

    RETURN v_res;
END;
$$;

COMMIT;
