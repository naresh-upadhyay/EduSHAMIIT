-- ============================================================================
-- Migration 599: Leaderboard & XP Platform — Core Stored Procedures & Functions
-- Covers:
--   - Dynamic Filters & Universal Lookup Resolution
--   - Overview Aggregation (KPIs, Recipient Panels, Distributions, Top Lists)
--   - Fair, Role-Scoped & Normalized Leaderboards + Rank Snapshots
--   - Atomic Centralized XP Engine (award, cap enforcement, approve/reject, reverse)
--   - Recipient 360° Detail (including Radar & Activity Timeline)
--   - XP Rules & XP Levels Full CRUD
-- ============================================================================

-- 1. Permission & Role Helpers
CREATE OR REPLACE FUNCTION public.fn_xp_has_permission(
    p_role TEXT,
    p_perm TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_role TEXT := LOWER(COALESCE(TRIM(p_role), ''));
    v_perms TEXT[];
BEGIN
    IF v_role IN ('super_admin', 'superadmin', 'admin', 'school_admin', 'director') THEN
        RETURN TRUE;
    END IF;
    SELECT permissions INTO v_perms FROM public.app_roles WHERE LOWER(name) = v_role LIMIT 1;
    IF v_perms IS NOT NULL AND p_perm = ANY(v_perms) THEN
        RETURN TRUE;
    END IF;
    IF v_role IN ('principal', 'department_head') AND p_perm IN (
        'xp.view', 'xp.award', 'xp.approve', 'xp.competitions.manage',
        'xp.goals.manage', 'xp.achievements.manage', 'xp.rewards.manage', 'xp.analytics.export'
    ) THEN
        RETURN TRUE;
    END IF;
    IF v_role = 'teacher' AND p_perm IN (
        'xp.view', 'xp.award', 'xp.goals.manage', 'xp.competitions.manage', 'xp.achievements.manage'
    ) THEN
        RETURN TRUE;
    END IF;
    IF v_role = 'hr' AND p_perm IN ('xp.view', 'xp.award', 'xp.approve', 'xp.goals.manage', 'xp.rewards.manage', 'xp.analytics.export') THEN
        RETURN TRUE;
    END IF;
    IF v_role IN ('student', 'staff', 'library', 'finance', 'transport', 'hostel', 'support', 'sports') AND p_perm IN ('xp.view', 'xp.rewards.redeem') THEN
        RETURN TRUE;
    END IF;
    RETURN FALSE;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_resolve_recipient_type(p_role TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_r TEXT := LOWER(COALESCE(TRIM(p_role), ''));
BEGIN
    IF v_r = 'student' THEN
        RETURN 'STUDENT';
    ELSIF v_r IN ('teacher', 'department_head', 'principal') THEN
        RETURN 'TEACHER';
    ELSIF v_r IN ('school', 'institution') THEN
        RETURN 'INSTITUTION';
    ELSE
        RETURN 'NON_TEACHING_STAFF';
    END IF;
END;
$$;

-- 2. Universal Filters & Lookups Options RPC
CREATE OR REPLACE FUNCTION public.fn_xp_get_filter_options(
    p_school_id UUID,
    p_role TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_keys TEXT[] := ARRAY[
        'XP_ACTIVITY_CATEGORY', 'RECIPIENT_TYPE', 'COMPETITION_CATEGORY',
        'COMPETITION_STATUS', 'COMPETITION_TYPE', 'GOAL_CATEGORY', 'GOAL_STATUS',
        'ACHIEVEMENT_CATEGORY', 'ACHIEVEMENT_RARITY', 'REWARD_CATEGORY',
        'REWARD_TYPE', 'REWARD_STATUS', 'RANKING_PERIOD', 'ACADEMIC_TERM',
        'DEPARTMENT', 'DESIGNATION', 'ACADEMIC_YEAR', 'FINANCIAL_YEAR', 'PRIORITY_LEVEL'
    ];
    v_lookups JSONB := '{}'::JSONB;
    v_k TEXT;
    v_arr JSONB;
    v_institutions JSONB;
    v_campuses JSONB;
    v_classes JSONB;
    v_sections JSONB;
    v_levels JSONB;
    v_competitions JSONB;
    v_roles JSONB;
    v_eff_school UUID;
BEGIN
    FOREACH v_k IN ARRAY v_keys LOOP
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', lv.id::TEXT,
            'code', lv.value_code,
            'label', lv.value_name,
            'description', COALESCE(lv.description, '')
        ) ORDER BY lv.sort_order ASC, lv.value_name ASC), '[]'::JSONB)
        INTO v_arr
        FROM public.lookup_keys lk
        JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        WHERE lk.school_id = p_school_id AND lk.deleted_at IS NULL AND lk.status = 'ACTIVE' AND lk.key_code = v_k;

        -- Fallback cleanly to first active institution lookup definition if new tenant hasn't seeded yet
        IF jsonb_array_length(v_arr) = 0 THEN
            SELECT lk.school_id INTO v_eff_school
            FROM public.lookup_keys lk
            JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
            WHERE lk.key_code = v_k AND lk.deleted_at IS NULL AND lk.status = 'ACTIVE'
            LIMIT 1;

            IF v_eff_school IS NOT NULL THEN
                SELECT COALESCE(jsonb_agg(jsonb_build_object(
                    'id', lv.id::TEXT,
                    'code', lv.value_code,
                    'label', lv.value_name,
                    'description', COALESCE(lv.description, '')
                ) ORDER BY lv.sort_order ASC, lv.value_name ASC), '[]'::JSONB)
                INTO v_arr
                FROM public.lookup_keys lk
                JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
                WHERE lk.school_id = v_eff_school AND lk.deleted_at IS NULL AND lk.status = 'ACTIVE' AND lk.key_code = v_k;
            END IF;
        END IF;

        v_lookups := v_lookups || jsonb_build_object(v_k, v_arr);
    END LOOP;

    IF LOWER(COALESCE(p_role, '')) IN ('super_admin', 'superadmin', 'director') THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id::TEXT, 'name', name, 'board', COALESCE(board, 'School')) ORDER BY name ASC), '[]'::JSONB)
        INTO v_institutions FROM public.schools;
    ELSE
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id::TEXT, 'name', name, 'board', COALESCE(board, 'School'))), '[]'::JSONB)
        INTO v_institutions FROM public.schools WHERE id = p_school_id;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id::TEXT, 'name', name, 'code', code) ORDER BY name ASC), '[]'::JSONB)
    INTO v_campuses FROM public.campuses WHERE school_id = p_school_id AND deleted_at IS NULL AND status = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id::TEXT, 'name', name, 'code', code, 'stage', stage, 'academic_year', academic_year) ORDER BY display_order ASC, name ASC), '[]'::JSONB)
    INTO v_classes FROM public.academic_classes WHERE school_id = p_school_id AND deleted_at IS NULL AND status = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', s.id::TEXT, 'class_id', s.class_id::TEXT, 'class_name', c.name, 'name', s.name, 'code', s.code) ORDER BY s.display_order ASC, s.name ASC), '[]'::JSONB)
    INTO v_sections FROM public.academic_sections s JOIN public.academic_classes c ON c.id = s.class_id WHERE s.school_id = p_school_id AND s.deleted_at IS NULL AND s.status = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id::TEXT, 'recipient_type_code', recipient_type_code, 'level_number', level_number, 'level_name', level_name, 'min_xp', min_xp, 'max_xp', max_xp, 'badge_icon', badge_icon, 'badge_color', badge_color) ORDER BY recipient_type_code, level_number ASC), '[]'::JSONB)
    INTO v_levels FROM public.xp_levels WHERE school_id = p_school_id AND is_active = TRUE;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id::TEXT, 'title', title, 'recipient_type_code', recipient_type_code, 'status', status) ORDER BY created_at DESC), '[]'::JSONB)
    INTO v_competitions FROM (SELECT id, title, recipient_type_code, status, created_at FROM public.xp_competitions WHERE school_id = p_school_id AND deleted_at IS NULL ORDER BY created_at DESC LIMIT 50) sub;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', name, 'display_name', COALESCE(display_name, name)) ORDER BY display_order ASC, name ASC), '[]'::JSONB)
    INTO v_roles FROM public.app_roles;

    RETURN jsonb_build_object(
        'lookups', v_lookups,
        'institutions', v_institutions,
        'campuses', v_campuses,
        'classes', v_classes,
        'sections', v_sections,
        'levels', v_levels,
        'competitions', v_competitions,
        'roles', v_roles
    );
END;
$$;

-- 3. Overview Dashboard Aggregation Procedure
CREATE OR REPLACE FUNCTION public.fn_xp_get_overview(
    p_school_id UUID,
    p_campus_id UUID DEFAULT NULL,
    p_academic_year TEXT DEFAULT NULL,
    p_term TEXT DEFAULT NULL,
    p_recipient_type TEXT DEFAULT 'ALL',
    p_department TEXT DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
    p_category_code TEXT DEFAULT NULL,
    p_start_date TEXT DEFAULT NULL,
    p_end_date TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_total_xp_issued BIGINT := 0;
    v_total_profiles INT := 0;
    v_active_participants INT := 0;
    v_xp_redeemed BIGINT := 0;
    v_prev_xp BIGINT := 0;
    v_curr_xp BIGINT := 0;
    v_xp_growth_pct NUMERIC := NULL;
    v_part_rate NUMERIC := 0.0;
    v_counts JSONB;
    v_rec_students JSONB;
    v_rec_teachers JSONB;
    v_rec_staff JSONB;
    v_rec_inst JSONB;
    v_by_category JSONB;
    v_by_department JSONB;
    v_by_class JSONB;
    v_monthly_growth JSONB;
    v_top_students JSONB;
    v_top_teachers JSONB;
    v_top_staff JSONB;
    v_top_institutions JSONB;
    v_active_competitions JSONB;
    v_recent_goals JSONB;
    v_recent_activity JSONB;
    v_rtype TEXT := UPPER(COALESCE(p_recipient_type, 'ALL'));
BEGIN
    SELECT COALESCE(SUM(CASE WHEN t.amount > 0 THEN t.amount ELSE 0 END), 0)::BIGINT
    INTO v_total_xp_issued
    FROM public.xp_transactions t
    JOIN public.profiles p ON p.id = t.student_id
    WHERE (p_school_id IS NULL OR t.school_id = p_school_id)
      AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE
      AND (p_campus_id IS NULL OR t.campus_id = p_campus_id)
      AND (p_academic_year IS NULL OR p_academic_year IN ('', 'all', 'ALL') OR t.academic_year = p_academic_year)
      AND (p_term IS NULL OR p_term IN ('', 'all', 'ALL', 'CURRENT_TERM') OR t.term_code = p_term)
      AND (v_rtype IN ('ALL', 'INSTITUTION') OR (v_rtype = 'STAFF_ALL' AND t.recipient_type IN ('TEACHER', 'NON_TEACHING_STAFF')) OR t.recipient_type = v_rtype)
      AND (p_category_code IS NULL OR p_category_code IN ('', 'all', 'ALL') OR t.category_code = UPPER(p_category_code))
      AND (p_department IS NULL OR p_department IN ('', 'all', 'ALL') OR p.department ILIKE '%' || p_department || '%')
      AND (p_class_name IS NULL OR p_class_name IN ('', 'all', 'ALL') OR p.class ILIKE '%' || p_class_name || '%')
      AND (p_start_date IS NULL OR p_start_date = '' OR t.created_at >= (p_start_date || 'T00:00:00Z')::TIMESTAMPTZ)
      AND (p_end_date IS NULL OR p_end_date = '' OR t.created_at <= (p_end_date || 'T23:59:59Z')::TIMESTAMPTZ);

    SELECT COUNT(*)::INT,
           COUNT(*) FILTER (WHERE COALESCE(w.lifetime_xp, p.xp_points, 0) > 0)::INT,
           GREATEST(v_total_xp_issued, COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT),
           COALESCE(SUM(COALESCE(w.spent_xp, 0)), 0)::BIGINT
    INTO v_total_profiles, v_active_participants, v_total_xp_issued, v_xp_redeemed
    FROM public.profiles p
    LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id
    WHERE (p_school_id IS NULL OR p.school_id = p_school_id)
      AND p.role NOT IN ('parent')
      AND (p_department IS NULL OR p_department IN ('', 'all', 'ALL') OR p.department ILIKE '%' || p_department || '%')
      AND (p_class_name IS NULL OR p_class_name IN ('', 'all', 'ALL') OR p.class ILIKE '%' || p_class_name || '%')
      AND (
          v_rtype IN ('ALL', 'INSTITUTION')
          OR (v_rtype = 'STUDENT' AND p.role = 'student')
          OR (v_rtype = 'TEACHER' AND p.role IN ('teacher', 'department_head', 'principal'))
          OR (v_rtype = 'NON_TEACHING_STAFF' AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal'))
          OR (v_rtype = 'STAFF_ALL' AND p.role NOT IN ('student', 'parent'))
      );

    IF v_total_profiles > 0 THEN
        v_part_rate := ROUND((v_active_participants::NUMERIC / v_total_profiles::NUMERIC) * 100.0, 1);
    END IF;

    SELECT COALESCE(SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END), 0)::BIGINT INTO v_prev_xp
    FROM public.xp_transactions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND approval_status = 'APPROVED' AND is_reversed = FALSE AND created_at >= NOW() - INTERVAL '60 days' AND created_at < NOW() - INTERVAL '30 days';

    SELECT COALESCE(SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END), 0)::BIGINT INTO v_curr_xp
    FROM public.xp_transactions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND approval_status = 'APPROVED' AND is_reversed = FALSE AND created_at >= NOW() - INTERVAL '30 days';

    IF v_prev_xp > 0 THEN
        v_xp_growth_pct := ROUND(((v_curr_xp - v_prev_xp)::NUMERIC / v_prev_xp::NUMERIC) * 100.0, 1);
    END IF;

    SELECT jsonb_build_object(
        'total_competitions', (SELECT COUNT(*)::INT FROM public.xp_competitions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL),
        'active_competitions', (SELECT COUNT(*)::INT FROM public.xp_competitions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL AND status IN ('ACTIVE', 'REGISTRATION_OPEN')),
        'active_goals', (SELECT COUNT(*)::INT FROM public.xp_goals WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL AND status_code NOT IN ('COMPLETED', 'CANCELLED')),
        'achieved_goals', (SELECT COUNT(*)::INT FROM public.xp_goals WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL AND status_code = 'COMPLETED'),
        'at_risk_goals', (SELECT COUNT(*)::INT FROM public.xp_goals WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL AND status_code = 'AT_RISK'),
        'avg_goal_progress', COALESCE((SELECT ROUND(AVG(progress_pct), 1) FROM public.xp_goals WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL), 0),
        'achievements_unlocked', (SELECT COUNT(*)::INT FROM public.student_achievements WHERE (p_school_id IS NULL OR school_id = p_school_id) AND status = 'UNLOCKED' AND progress >= 100),
        'rewards_issued', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND status_code IN ('APPROVED', 'DELIVERED')),
        'xp_converted_rewards', COALESCE((SELECT SUM(xp_cost_total) FROM public.xp_reward_redemptions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND status_code IN ('APPROVED', 'DELIVERED')), 0)::BIGINT
    ) INTO v_counts;

    -- Recipient panels
    SELECT jsonb_build_object(
        'total_count', COUNT(*)::INT,
        'active_count', COUNT(*) FILTER (WHERE COALESCE(w.lifetime_xp, p.xp_points, 0) > 0)::INT,
        'total_xp', COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT,
        'avg_xp', COALESCE(ROUND(AVG(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0), 0)::INT
    ) INTO v_rec_students FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role = 'student';

    SELECT jsonb_build_object(
        'total_count', COUNT(*)::INT,
        'active_count', COUNT(*) FILTER (WHERE COALESCE(w.lifetime_xp, p.xp_points, 0) > 0)::INT,
        'total_xp', COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT,
        'avg_xp', COALESCE(ROUND(AVG(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0), 0)::INT
    ) INTO v_rec_teachers FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role IN ('teacher', 'department_head', 'principal');

    SELECT jsonb_build_object(
        'total_count', COUNT(*)::INT,
        'active_count', COUNT(*) FILTER (WHERE COALESCE(w.lifetime_xp, p.xp_points, 0) > 0)::INT,
        'total_xp', COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT,
        'avg_xp', COALESCE(ROUND(AVG(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0), 0)::INT
    ) INTO v_rec_staff FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal');

    SELECT jsonb_build_object(
        'total_count', COUNT(DISTINCT s.id)::INT,
        'total_xp', COALESCE(SUM(COALESCE(p.xp_points, 0)), 0)::BIGINT,
        'avg_xp', CASE WHEN COUNT(DISTINCT s.id) > 0 THEN ROUND(COALESCE(SUM(COALESCE(p.xp_points, 0)), 0)::NUMERIC / COUNT(DISTINCT s.id)::NUMERIC, 0)::INT ELSE 0 END
    ) INTO v_rec_inst FROM public.schools s LEFT JOIN public.profiles p ON p.school_id = s.id AND p.role NOT IN ('parent');

    -- Distributions
    SELECT COALESCE(jsonb_agg(t_cat ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_category FROM (
        SELECT COALESCE(t.category_code, 'ACADEMIC') AS category, COALESCE(SUM(t.amount), 0)::BIGINT AS total_xp, COUNT(*)::INT AS tx_count
        FROM public.xp_transactions t WHERE (p_school_id IS NULL OR t.school_id = p_school_id) AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.amount > 0 GROUP BY 1 ORDER BY 2 DESC LIMIT 8
    ) t_cat;

    SELECT COALESCE(jsonb_agg(t_dep ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_department FROM (
        SELECT COALESCE(NULLIF(TRIM(p.department), ''), 'General') AS department, COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT AS total_xp, COUNT(*)::INT AS participants
        FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role NOT IN ('parent') GROUP BY 1 ORDER BY 2 DESC LIMIT 8
    ) t_dep;

    SELECT COALESCE(jsonb_agg(t_cls ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_class FROM (
        SELECT COALESCE(NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name, COALESCE(ROUND(AVG(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0), 0)::INT AS avg_xp, COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT AS total_xp, COUNT(*)::INT AS students
        FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role = 'student' GROUP BY 1 ORDER BY 3 DESC LIMIT 8
    ) t_cls;

    SELECT COALESCE(jsonb_agg(t_mo ORDER BY dt ASC), '[]'::JSONB) INTO v_monthly_growth FROM (
        SELECT TO_CHAR(DATE_TRUNC('month', t.created_at), 'Mon YY') AS month_label, DATE_TRUNC('month', t.created_at) AS dt, COALESCE(SUM(t.amount), 0)::BIGINT AS total_xp
        FROM public.xp_transactions t WHERE (p_school_id IS NULL OR t.school_id = p_school_id) AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.amount > 0 GROUP BY 1, 2 ORDER BY 2 ASC LIMIT 12
    ) t_mo;

    -- Top lists
    SELECT COALESCE(jsonb_agg(ts), '[]'::JSONB) INTO v_top_students FROM (
        SELECT p.id::TEXT, p.full_name, p.class, p.avatar_url, COALESCE(w.lifetime_xp, p.xp_points, 0)::INT AS total_xp, COALESCE(w.current_level_name, 'Bronze') AS level_name
        FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role = 'student' ORDER BY total_xp DESC, p.full_name ASC LIMIT 5
    ) ts;

    SELECT COALESCE(jsonb_agg(tt), '[]'::JSONB) INTO v_top_teachers FROM (
        SELECT p.id::TEXT, p.full_name, p.department, p.designation, p.avatar_url, COALESCE(w.lifetime_xp, p.xp_points, 0)::INT AS total_xp, COALESCE(w.current_level_name, 'Bronze') AS level_name
        FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role IN ('teacher', 'department_head', 'principal') ORDER BY total_xp DESC, p.full_name ASC LIMIT 5
    ) tt;

    SELECT COALESCE(jsonb_agg(tf), '[]'::JSONB) INTO v_top_staff FROM (
        SELECT p.id::TEXT, p.full_name, p.role, p.department, p.designation, p.avatar_url, COALESCE(w.lifetime_xp, p.xp_points, 0)::INT AS total_xp, COALESCE(w.current_level_name, 'Bronze') AS level_name
        FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal') ORDER BY total_xp DESC, p.full_name ASC LIMIT 5
    ) tf;

    SELECT COALESCE(jsonb_agg(ti), '[]'::JSONB) INTO v_top_institutions FROM (
        SELECT s.id::TEXT, s.name, COALESCE(s.board, 'School') AS institution_type, COUNT(p.id)::INT AS participant_count, COALESCE(SUM(COALESCE(p.xp_points, 0)), 0)::BIGINT AS total_xp,
               CASE WHEN COUNT(p.id) > 0 THEN ROUND(COALESCE(SUM(COALESCE(p.xp_points, 0)), 0)::NUMERIC / COUNT(p.id)::NUMERIC, 1) ELSE 0 END AS normalized_score
        FROM public.schools s LEFT JOIN public.profiles p ON p.school_id = s.id AND p.role NOT IN ('parent') GROUP BY s.id, s.name, s.board ORDER BY normalized_score DESC, total_xp DESC LIMIT 5
    ) ti;

    SELECT COALESCE(jsonb_agg(ac), '[]'::JSONB) INTO v_active_competitions FROM (
        SELECT c.id::TEXT, c.title, c.category_code, c.recipient_type_code, c.start_at, c.end_at, c.max_xp, c.status, c.icon,
               COUNT(cp.id)::INT AS participants_count, COALESCE(ROUND(AVG(cp.progress_pct), 0), 0)::INT AS completion_pct
        FROM public.xp_competitions c LEFT JOIN public.xp_competition_participants cp ON cp.competition_id = c.id AND cp.status <> 'LEFT'
        WHERE (p_school_id IS NULL OR c.school_id = p_school_id) AND c.deleted_at IS NULL AND c.status IN ('ACTIVE', 'REGISTRATION_OPEN')
        GROUP BY c.id ORDER BY c.is_featured DESC, c.created_at DESC LIMIT 6
    ) ac;

    SELECT COALESCE(jsonb_agg(rg), '[]'::JSONB) INTO v_recent_goals FROM (
        SELECT g.id::TEXT, g.title, g.icon, g.category_code, g.progress_pct, g.status_code, g.xp_reward
        FROM public.xp_goals g WHERE (p_school_id IS NULL OR g.school_id = p_school_id) AND g.deleted_at IS NULL ORDER BY g.is_featured DESC, g.created_at DESC LIMIT 5
    ) rg;

    SELECT COALESCE(jsonb_agg(ra), '[]'::JSONB) INTO v_recent_activity FROM (
        SELECT t.id::TEXT, t.student_id::TEXT AS recipient_id, p.full_name AS recipient_name, p.role AS recipient_role,
               t.amount, t.source_type, t.category_code, t.description, t.approval_status, t.created_at
        FROM public.xp_transactions t JOIN public.profiles p ON p.id = t.student_id
        WHERE (p_school_id IS NULL OR t.school_id = p_school_id) ORDER BY t.created_at DESC LIMIT 12
    ) ra;

    RETURN jsonb_build_object(
        'kpis', jsonb_build_object(
            'total_xp_issued', v_total_xp_issued,
            'active_participants', v_active_participants,
            'total_participants', v_total_profiles,
            'total_competitions', (v_counts ->> 'total_competitions')::INT,
            'active_competitions', (v_counts ->> 'active_competitions')::INT,
            'active_goals', (v_counts ->> 'active_goals')::INT,
            'achieved_goals', (v_counts ->> 'achieved_goals')::INT,
            'at_risk_goals', (v_counts ->> 'at_risk_goals')::INT,
            'avg_goal_progress', (v_counts ->> 'avg_goal_progress')::NUMERIC,
            'achievements_unlocked', (v_counts ->> 'achievements_unlocked')::INT,
            'rewards_issued', (v_counts ->> 'rewards_issued')::INT,
            'xp_redeemed', GREATEST(v_xp_redeemed, (v_counts ->> 'xp_converted_rewards')::BIGINT),
            'participation_rate', v_part_rate,
            'avg_engagement_score', v_part_rate,
            'xp_growth_pct', v_xp_growth_pct
        ),
        'recipient_overview', jsonb_build_object(
            'students', COALESCE(v_rec_students, '{}'::JSONB),
            'teachers', COALESCE(v_rec_teachers, '{}'::JSONB),
            'non_teaching_staff', COALESCE(v_rec_staff, '{}'::JSONB),
            'institutions', COALESCE(v_rec_inst, '{}'::JSONB)
        ),
        'distributions', jsonb_build_object(
            'by_category', v_by_category,
            'by_department', v_by_department,
            'by_class', v_by_class,
            'monthly_growth', v_monthly_growth
        ),
        'top_performers', jsonb_build_object(
            'students', v_top_students,
            'teachers', v_top_teachers,
            'staff', v_top_staff,
            'institutions', v_top_institutions
        ),
        'active_competitions', v_active_competitions,
        'recent_goals', v_recent_goals,
        'recent_activity', v_recent_activity
    );
END;
$$;

-- 4. Unified Leaderboard Procedure (Role-Scoped + Normalized Institutions + Privacy Guard)
CREATE OR REPLACE FUNCTION public.fn_xp_get_leaderboard(
    p_school_id UUID,
    p_user_id UUID,
    p_role TEXT,
    p_recipient_type TEXT DEFAULT 'STUDENT',
    p_campus_id UUID DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_designation TEXT DEFAULT NULL,
    p_category_code TEXT DEFAULT NULL,
    p_level_name TEXT DEFAULT NULL,
    p_period TEXT DEFAULT 'CURRENT_TERM',
    p_sort_mode TEXT DEFAULT 'total_xp',
    p_search TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_rtype TEXT := UPPER(COALESCE(NULLIF(TRIM(p_recipient_type), ''), 'STUDENT'));
    v_settings RECORD;
    v_user_role TEXT := LOWER(COALESCE(TRIM(p_role), ''));
    v_search TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_offset INT := GREATEST(0, (COALESCE(p_page, 1) - 1) * COALESCE(p_page_size, 10));
    v_use_period BOOLEAN := FALSE;
    v_hide_names BOOLEAN := FALSE;
    v_cat_code TEXT := NULLIF(UPPER(TRIM(COALESCE(p_category_code, ''))), '');
    v_items JSONB := '[]'::JSONB;
    v_total INT := 0;
BEGIN
    SELECT public_student_ranking, show_full_names_public, leaderboard_enabled
    INTO v_settings FROM public.xp_module_settings WHERE school_id = p_school_id;

    IF v_settings.leaderboard_enabled IS FALSE AND v_user_role NOT IN ('super_admin', 'superadmin', 'admin', 'school_admin', 'director', 'principal') THEN
        RAISE EXCEPTION 'Leaderboards are currently disabled by administrator.';
    END IF;

    IF v_rtype = 'INSTITUTION' THEN
        SELECT COUNT(*)::INT INTO v_total FROM public.schools WHERE (v_search IS NULL OR name ILIKE '%' || v_search || '%');
        SELECT COALESCE(jsonb_agg(row_data ORDER BY rank ASC, name ASC), '[]'::JSONB) INTO v_items
        FROM (
            WITH inst_agg AS (
                SELECT s.id::TEXT AS id, s.name, COALESCE(s.board, 'School') AS institution_type, COALESCE(s.address, 'Main Campus') AS region, s.logo_url,
                       COUNT(p.id) FILTER (WHERE p.role = 'student')::INT AS student_count,
                       COUNT(p.id) FILTER (WHERE p.role NOT IN ('student', 'parent'))::INT AS staff_count,
                       COUNT(p.id) FILTER (WHERE p.role NOT IN ('parent'))::INT AS total_users,
                       COUNT(p.id) FILTER (WHERE p.role NOT IN ('parent') AND COALESCE(w.lifetime_xp, p.xp_points, 0) > 0)::INT AS active_users,
                       COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT AS total_xp,
                       (SELECT COUNT(*)::INT FROM public.student_achievements sa WHERE sa.school_id = s.id AND sa.status = 'UNLOCKED') AS achievements_count,
                       (SELECT COUNT(*)::INT FROM public.xp_goals g WHERE g.school_id = s.id AND g.deleted_at IS NULL AND g.status_code = 'COMPLETED') AS goals_achieved,
                       (SELECT COUNT(*)::INT FROM public.xp_competitions c WHERE c.school_id = s.id AND c.deleted_at IS NULL AND c.status = 'COMPLETED') AS competitions_completed,
                       (SELECT COALESCE(SUM(t.amount), 0)::BIGINT FROM public.xp_transactions t WHERE t.school_id = s.id AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.created_at >= NOW() - INTERVAL '30 days') AS gain_30d
                FROM public.schools s
                LEFT JOIN public.profiles p ON p.school_id = s.id
                LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = s.id
                GROUP BY s.id, s.name, s.board, s.address, s.logo_url
            ),
            scored AS (
                SELECT *,
                       CASE WHEN total_users > 0 THEN ROUND((active_users::NUMERIC / total_users::NUMERIC) * 100.0, 1) ELSE 0.0 END AS participation_rate,
                       CASE WHEN total_users > 0 THEN ROUND((total_xp::NUMERIC / total_users::NUMERIC) + (achievements_count * 5.0) + (goals_achieved * 20.0), 1) ELSE 0.0 END AS normalized_score
                FROM inst_agg
                WHERE (v_search IS NULL OR name ILIKE '%' || v_search || '%')
            ),
            ranked AS (
                SELECT *, DENSE_RANK() OVER (ORDER BY normalized_score DESC, total_xp DESC)::INT AS rank
                FROM scored
            )
            SELECT to_jsonb(ranked.*) AS row_data, rank, name FROM ranked ORDER BY rank ASC, name ASC LIMIT COALESCE(p_page_size, 10) OFFSET v_offset
        ) q;

        RETURN jsonb_build_object('recipient_type', 'INSTITUTION', 'items', v_items, 'total_records', v_total, 'page', p_page, 'page_size', p_page_size);
    END IF;

    IF v_rtype = 'STUDENT' AND v_user_role = 'student' AND v_settings.public_student_ranking IS FALSE THEN
        v_search := p_user_id::TEXT;
    END IF;
    v_hide_names := (v_rtype = 'STUDENT' AND v_user_role = 'student' AND v_settings.show_full_names_public IS FALSE);
    IF v_cat_code IN ('ALL', 'OVERALL', 'OVERALL_XP') THEN v_cat_code := NULL; END IF;
    v_use_period := (v_cat_code IS NOT NULL OR UPPER(COALESCE(p_period, '')) IN ('LAST_7_DAYS', 'THIS_MONTH', 'PREVIOUS_TERM'));

    SELECT COUNT(*)::INT INTO v_total
    FROM public.profiles p
    LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id
    WHERE (p_school_id IS NULL OR p.school_id = p_school_id)
      AND p.role NOT IN ('parent')
      AND (
          v_rtype = 'ALL'
          OR (v_rtype = 'STUDENT' AND p.role = 'student')
          OR (v_rtype = 'TEACHER' AND p.role IN ('teacher', 'department_head', 'principal'))
          OR (v_rtype = 'NON_TEACHING_STAFF' AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal'))
          OR (v_rtype = 'STAFF_ALL' AND p.role NOT IN ('student', 'parent'))
      )
      AND (p_class_name IS NULL OR LOWER(p_class_name) IN ('', 'all', 'all classes') OR p.class ILIKE '%' || TRIM(p_class_name) || '%')
      AND (p_department IS NULL OR LOWER(p_department) IN ('', 'all', 'all departments') OR p.department ILIKE '%' || TRIM(p_department) || '%')
      AND (p_designation IS NULL OR LOWER(p_designation) IN ('', 'all', 'all roles') OR p.designation ILIKE '%' || TRIM(p_designation) || '%')
      AND (p_level_name IS NULL OR LOWER(p_level_name) IN ('', 'all') OR COALESCE(w.current_level_name, 'Bronze') ILIKE TRIM(p_level_name))
      AND (v_search IS NULL OR (p.full_name ILIKE '%' || v_search || '%' OR p.admission_number ILIKE '%' || v_search || '%' OR p.employee_id ILIKE '%' || v_search || '%' OR p.id::TEXT = v_search));

    SELECT COALESCE(jsonb_agg(to_jsonb(f.*) ORDER BY f.rank ASC, f.full_name ASC), '[]'::JSONB) INTO v_items
    FROM (
        WITH tx_agg AS (
            SELECT t.student_id AS recipient_id,
                   COALESCE(SUM(t.amount) FILTER (
                       WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE
                         AND (v_cat_code IS NULL OR t.category_code = v_cat_code)
                         AND (
                             UPPER(COALESCE(p_period, '')) NOT IN ('LAST_7_DAYS', 'THIS_MONTH', 'PREVIOUS_TERM')
                             OR (UPPER(p_period) = 'LAST_7_DAYS' AND t.created_at >= NOW() - INTERVAL '7 days')
                             OR (UPPER(p_period) = 'THIS_MONTH' AND t.created_at >= DATE_TRUNC('month', NOW()))
                             OR (UPPER(p_period) = 'PREVIOUS_TERM' AND t.created_at >= NOW() - INTERVAL '180 days' AND t.created_at < NOW() - INTERVAL '90 days')
                         )
                   ), 0)::INT AS period_xp,
                   COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.created_at >= NOW() - INTERVAL '7 days'), 0)::INT AS xp_7d,
                   COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.category_code IN ('EXAMS_TESTS', 'TEACHING_EXCELLENCE', 'SERVICE_QUALITY', 'ACADEMIC')), 0)::INT AS cat1_xp,
                   COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.category_code IN ('ASSIGNMENTS', 'MENTORSHIP', 'PROF_DEVELOPMENT')), 0)::INT AS cat2_xp,
                   COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.category_code IN ('ATTENDANCE', 'PARTICIPATION', 'DIGITAL_INNOVATION')), 0)::INT AS cat3_xp,
                   COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.category_code IN ('COMPETITIONS', 'GOALS_OKRS', 'COLLABORATION')), 0)::INT AS cat4_xp
            FROM public.xp_transactions t
            WHERE (p_school_id IS NULL OR t.school_id = p_school_id)
            GROUP BY t.student_id
        ),
        ach_agg AS (SELECT student_id, COUNT(*)::INT AS achievements_count FROM public.student_achievements WHERE status = 'UNLOCKED' AND progress >= 100 GROUP BY student_id),
        rew_agg AS (SELECT recipient_id, COUNT(*)::INT AS rewards_count FROM public.xp_reward_redemptions WHERE status_code IN ('APPROVED', 'DELIVERED') GROUP BY recipient_id),
        comp_agg AS (SELECT participant_id, COUNT(*)::INT AS competitions_count FROM public.xp_competition_participants WHERE status <> 'LEFT' GROUP BY participant_id),
        snap_prev AS (SELECT DISTINCT ON (recipient_id) recipient_id, rank AS prev_rank FROM public.xp_leaderboard_snapshots WHERE recipient_type_code = v_rtype ORDER BY recipient_id, snapshot_date DESC),
        base AS (
            SELECT p.id::TEXT AS id, p.school_id::TEXT AS school_id,
                   CASE WHEN v_hide_names AND p.id <> p_user_id THEN LEFT(p.full_name, 1) || '***' ELSE p.full_name END AS full_name,
                   p.role,
                   public.fn_xp_resolve_recipient_type(p.role) AS recipient_type,
                   p.class, p.department, p.designation, p.admission_number, p.employee_id, p.avatar_url,
                   COALESCE(p.learning_streak, 0) AS learning_streak,
                   CASE WHEN v_use_period THEN GREATEST(0, COALESCE(ta.period_xp, 0)) ELSE GREATEST(0, COALESCE(w.lifetime_xp, p.xp_points, 0)) END AS total_xp,
                   COALESCE(w.available_xp, p.xp_points, 0) AS available_xp,
                   COALESCE(w.current_level_number, 1) AS level_number,
                   COALESCE(w.current_level_name, 'Bronze') AS level_name,
                   COALESCE(ta.xp_7d, 0) AS xp_7d,
                   COALESCE(ta.cat1_xp, 0) AS cat1_xp, COALESCE(ta.cat2_xp, 0) AS cat2_xp, COALESCE(ta.cat3_xp, 0) AS cat3_xp, COALESCE(ta.cat4_xp, 0) AS cat4_xp,
                   COALESCE(aa.achievements_count, 0) AS achievements_count,
                   COALESCE(ra.rewards_count, 0) AS rewards_count,
                   COALESCE(ca.competitions_count, 0) AS competitions_count,
                   sp.prev_rank
            FROM public.profiles p
            LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id
            LEFT JOIN tx_agg ta ON ta.recipient_id = p.id
            LEFT JOIN ach_agg aa ON aa.student_id = p.id
            LEFT JOIN rew_agg ra ON ra.recipient_id = p.id
            LEFT JOIN comp_agg ca ON ca.participant_id = p.id
            LEFT JOIN snap_prev sp ON sp.recipient_id = p.id
            WHERE (p_school_id IS NULL OR p.school_id = p_school_id)
              AND p.role NOT IN ('parent')
              AND (
                  v_rtype = 'ALL'
                  OR (v_rtype = 'STUDENT' AND p.role = 'student')
                  OR (v_rtype = 'TEACHER' AND p.role IN ('teacher', 'department_head', 'principal'))
                  OR (v_rtype = 'NON_TEACHING_STAFF' AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal'))
                  OR (v_rtype = 'STAFF_ALL' AND p.role NOT IN ('student', 'parent'))
              )
              AND (p_class_name IS NULL OR LOWER(p_class_name) IN ('', 'all', 'all classes') OR p.class ILIKE '%' || TRIM(p_class_name) || '%')
              AND (p_department IS NULL OR LOWER(p_department) IN ('', 'all', 'all departments') OR p.department ILIKE '%' || TRIM(p_department) || '%')
              AND (p_designation IS NULL OR LOWER(p_designation) IN ('', 'all', 'all roles') OR p.designation ILIKE '%' || TRIM(p_designation) || '%')
              AND (p_level_name IS NULL OR LOWER(p_level_name) IN ('', 'all') OR COALESCE(w.current_level_name, 'Bronze') ILIKE TRIM(p_level_name))
              AND (v_search IS NULL OR (p.full_name ILIKE '%' || v_search || '%' OR p.admission_number ILIKE '%' || v_search || '%' OR p.employee_id ILIKE '%' || v_search || '%' OR p.id::TEXT = v_search))
        ),
        ranked AS (
            SELECT *,
                   DENSE_RANK() OVER (
                       ORDER BY
                           CASE WHEN p_sort_mode = 'improvers' THEN xp_7d WHEN p_sort_mode = 'consistent' THEN learning_streak ELSE total_xp END DESC,
                           total_xp DESC,
                           learning_streak DESC,
                           full_name ASC
                   )::INT AS rank
            FROM base
        )
        SELECT * FROM ranked ORDER BY rank ASC, full_name ASC LIMIT COALESCE(p_page_size, 10) OFFSET v_offset
    ) f;

    RETURN jsonb_build_object(
        'recipient_type', v_rtype,
        'items', v_items,
        'total_records', v_total,
        'page', p_page,
        'page_size', p_page_size
    );
END;
$$;

-- 5. Recipient 360 Detail Procedure
CREATE OR REPLACE FUNCTION public.fn_xp_get_recipient_detail(
    p_school_id UUID,
    p_recipient_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_profile JSONB;
    v_rtype TEXT;
    v_levels JSONB;
    v_breakdown JSONB;
    v_history JSONB;
    v_achievements JSONB;
    v_competitions JSONB;
    v_goals JSONB;
    v_redemptions JSONB;
BEGIN
    SELECT jsonb_build_object(
        'id', p.id::TEXT, 'full_name', p.full_name, 'role', p.role, 'class', p.class,
        'department', p.department, 'designation', p.designation, 'avatar_url', p.avatar_url,
        'learning_streak', COALESCE(p.learning_streak, 0), 'best_streak', COALESCE(p.best_streak, 0),
        'xp_points', COALESCE(p.xp_points, 0),
        'available_xp', COALESCE(w.available_xp, p.xp_points, 0),
        'lifetime_xp', COALESCE(w.lifetime_xp, p.xp_points, 0),
        'spent_xp', COALESCE(w.spent_xp, 0),
        'pending_xp', COALESCE(w.pending_xp, 0),
        'reserved_xp', COALESCE(w.reserved_xp, 0),
        'level_number', COALESCE(w.current_level_number, 1),
        'level_name', COALESCE(w.current_level_name, 'Bronze')
    ), public.fn_xp_resolve_recipient_type(p.role)
    INTO v_profile, v_rtype
    FROM public.profiles p
    LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id
    WHERE p.id = p_recipient_id AND p.school_id = p_school_id;

    IF v_profile IS NULL THEN RETURN NULL; END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'level_number', level_number, 'level_name', level_name, 'min_xp', min_xp, 'max_xp', max_xp, 'badge_icon', badge_icon, 'badge_color', badge_color
    ) ORDER BY level_number ASC), '[]'::JSONB)
    INTO v_levels FROM public.xp_levels WHERE school_id = p_school_id AND recipient_type_code = v_rtype AND is_active = TRUE;

    SELECT COALESCE(jsonb_agg(b), '[]'::JSONB) INTO v_breakdown FROM (
        SELECT COALESCE(category_code, 'ACADEMIC') AS category_code, COALESCE(SUM(amount), 0)::INT AS total_xp, COUNT(*)::INT AS tx_count
        FROM public.xp_transactions WHERE student_id = p_recipient_id AND school_id = p_school_id AND approval_status = 'APPROVED' AND is_reversed = FALSE AND amount > 0 GROUP BY 1 ORDER BY 2 DESC
    ) b;

    SELECT COALESCE(jsonb_agg(h), '[]'::JSONB) INTO v_history FROM (
        SELECT t.id::TEXT, t.amount, t.source_type, t.category_code, t.description, t.approval_status, t.is_reversed, t.created_at, aw.full_name AS awarded_by_name
        FROM public.xp_transactions t LEFT JOIN public.profiles aw ON aw.id = t.awarded_by
        WHERE t.student_id = p_recipient_id AND t.school_id = p_school_id ORDER BY t.created_at DESC LIMIT 60
    ) h;

    SELECT COALESCE(jsonb_agg(a), '[]'::JSONB) INTO v_achievements FROM (
        SELECT sa.achievement_id::TEXT, a.name, a.icon, a.xp_reward, a.rarity, sa.status, sa.progress, sa.earned_at
        FROM public.student_achievements sa JOIN public.achievements a ON a.id = sa.achievement_id
        WHERE sa.student_id = p_recipient_id AND sa.school_id = p_school_id ORDER BY sa.earned_at DESC
    ) a;

    SELECT COALESCE(jsonb_agg(c), '[]'::JSONB) INTO v_competitions FROM (
        SELECT cp.competition_id::TEXT, c.title, c.category_code, cp.status, cp.progress_pct, cp.score, cp.rank, cp.xp_awarded
        FROM public.xp_competition_participants cp JOIN public.xp_competitions c ON c.id = cp.competition_id
        WHERE cp.participant_id = p_recipient_id AND cp.school_id = p_school_id ORDER BY cp.joined_at DESC
    ) c;

    SELECT COALESCE(jsonb_agg(g), '[]'::JSONB) INTO v_goals FROM (
        SELECT g.id::TEXT, g.title, g.category_code, g.status_code, g.progress_pct, g.xp_reward, g.end_date
        FROM public.xp_goals g LEFT JOIN public.xp_goal_assignments ga ON ga.goal_id = g.id
        WHERE g.school_id = p_school_id AND g.deleted_at IS NULL AND (g.owner_id = p_recipient_id OR ga.assignee_id = p_recipient_id)
        GROUP BY g.id ORDER BY g.end_date ASC NULLS LAST
    ) g;

    SELECT COALESCE(jsonb_agg(r), '[]'::JSONB) INTO v_redemptions FROM (
        SELECT rr.id::TEXT, rr.reward_id::TEXT, rw.title AS reward_title, rw.icon, rr.xp_cost_total, rr.status_code, rr.created_at
        FROM public.xp_reward_redemptions rr JOIN public.xp_rewards rw ON rw.id = rr.reward_id
        WHERE rr.recipient_id = p_recipient_id AND rr.school_id = p_school_id ORDER BY rr.created_at DESC
    ) r;

    RETURN jsonb_build_object(
        'profile', v_profile,
        'levels', v_levels,
        'xp_breakdown', v_breakdown,
        'xp_history', v_history,
        'achievements', v_achievements,
        'competitions', v_competitions,
        'goals', v_goals,
        'redemptions', v_redemptions
    );
END;
$$;

-- 6. Capture Leaderboard Snapshots
CREATE OR REPLACE FUNCTION public.fn_xp_capture_leaderboard_snapshot(
    p_school_id UUID,
    p_period_code TEXT DEFAULT 'CURRENT_TERM'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_rtype TEXT;
    v_captured INT := 0;
BEGIN
    FOREACH v_rtype IN ARRAY ARRAY['STUDENT', 'TEACHER', 'NON_TEACHING_STAFF'] LOOP
        DELETE FROM public.xp_leaderboard_snapshots
        WHERE school_id = p_school_id
          AND recipient_type_code = v_rtype
          AND period_code = COALESCE(p_period_code, 'CURRENT_TERM')
          AND snapshot_date = CURRENT_DATE;

        INSERT INTO public.xp_leaderboard_snapshots (school_id, recipient_type_code, period_code, snapshot_date, recipient_id, rank, total_xp)
        SELECT p_school_id, v_rtype, COALESCE(p_period_code, 'CURRENT_TERM'), CURRENT_DATE, id, rank, total_xp
        FROM (
            SELECT p.id, COALESCE(w.lifetime_xp, p.xp_points, 0)::INT AS total_xp,
                   DENSE_RANK() OVER (ORDER BY COALESCE(w.lifetime_xp, p.xp_points, 0) DESC, p.full_name ASC)::INT AS rank
            FROM public.profiles p
            LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id
            WHERE p.school_id = p_school_id
              AND (
                  (v_rtype = 'STUDENT' AND p.role = 'student')
                  OR (v_rtype = 'TEACHER' AND p.role IN ('teacher', 'department_head', 'principal'))
                  OR (v_rtype = 'NON_TEACHING_STAFF' AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal'))
              )
        ) t;
        v_captured := v_captured + 1;
    END LOOP;
    RETURN jsonb_build_object('success', TRUE, 'captured_groups', v_captured);
END;
$$;

-- 7. Centralized Atomic XP Engine Stored Procedures (Award, Approve/Reject, Reverse)
CREATE OR REPLACE FUNCTION public.fn_xp_award_event(
    p_school_id UUID,
    p_recipient_id UUID,
    p_amount INT DEFAULT NULL,
    p_source_type TEXT DEFAULT 'manual',
    p_source_id UUID DEFAULT NULL,
    p_description TEXT DEFAULT '',
    p_rule_code TEXT DEFAULT NULL,
    p_category_code TEXT DEFAULT NULL,
    p_awarded_by UUID DEFAULT NULL,
    p_idempotency_key TEXT DEFAULT NULL,
    p_requires_approval BOOLEAN DEFAULT FALSE,
    p_academic_year TEXT DEFAULT NULL,
    p_term_code TEXT DEFAULT NULL,
    p_percentage_ratio NUMERIC DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_settings RECORD;
    v_existing RECORD;
    v_prof RECORD;
    v_rule RECORD;
    v_rule_id UUID := NULL;
    v_rule_max_day INT := NULL;
    v_rule_max_wk INT := NULL;
    v_rule_max_mo INT := NULL;
    v_rtype TEXT;
    v_eff_amount INT := p_amount;
    v_approval_status TEXT := 'APPROVED';
    v_cat_code TEXT := p_category_code;
    v_used INT;
    v_rem INT;
    v_wallet RECORD;
    v_new_avail INT;
    v_new_life INT;
    v_new_pend INT;
    v_lvl_num INT := 1;
    v_lvl_name TEXT := 'Bronze';
    v_leveled_up BOOLEAN := FALSE;
    v_tx_id UUID;
BEGIN
    SELECT xp_enabled INTO v_settings FROM public.xp_module_settings WHERE school_id = p_school_id;
    IF v_settings.xp_enabled IS FALSE THEN
        RETURN jsonb_build_object('success', FALSE, 'skipped', TRUE, 'reason', 'XP engine disabled for institution.');
    END IF;

    IF p_idempotency_key IS NOT NULL AND p_idempotency_key <> '' THEN
        SELECT id, amount, approval_status INTO v_existing
        FROM public.xp_transactions WHERE school_id = p_school_id AND idempotency_key = p_idempotency_key LIMIT 1;
        IF v_existing.id IS NOT NULL THEN
            RETURN jsonb_build_object('success', TRUE, 'duplicate_prevented', TRUE, 'transaction_id', v_existing.id::TEXT, 'amount', v_existing.amount, 'approval_status', v_existing.approval_status);
        END IF;
    END IF;

    SELECT id, role, full_name, xp_points INTO v_prof FROM public.profiles WHERE id = p_recipient_id AND school_id = p_school_id;
    IF v_prof.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Recipient not found in institution');
    END IF;
    v_rtype := public.fn_xp_resolve_recipient_type(v_prof.role);

    IF p_rule_code IS NOT NULL AND p_rule_code <> '' THEN
        SELECT * INTO v_rule FROM public.xp_rules WHERE school_id = p_school_id AND rule_code = p_rule_code LIMIT 1;
        IF FOUND THEN
            IF NOT COALESCE(v_rule.is_active, TRUE) THEN
                RETURN jsonb_build_object('success', FALSE, 'skipped', TRUE, 'reason', 'Rule is inactive');
            END IF;
            v_rule_id := v_rule.id;
            v_rule_max_day := v_rule.max_per_day;
            v_rule_max_wk := v_rule.max_per_week;
            v_rule_max_mo := v_rule.max_per_month;
            IF UPPER(COALESCE(v_rule.calculation_mode, 'FIXED')) = 'PERCENTAGE' AND p_percentage_ratio IS NOT NULL THEN
                v_eff_amount := GREATEST(0, ROUND(v_rule.xp_amount * LEAST(2.0, GREATEST(0.0, p_percentage_ratio)))::INT);
            ELSIF v_eff_amount IS NULL THEN
                v_eff_amount := v_rule.xp_amount;
            END IF;
            v_cat_code := COALESCE(v_cat_code, v_rule.activity_category_code);
            IF v_rule.requires_approval THEN v_approval_status := 'PENDING'; END IF;
        END IF;
    END IF;

    IF COALESCE(v_eff_amount, 0) = 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'skipped', TRUE, 'reason', 'Zero XP amount');
    END IF;

    IF p_requires_approval THEN v_approval_status := 'PENDING'; END IF;
    v_cat_code := COALESCE(NULLIF(v_cat_code, ''), 'ACADEMIC');

    -- Cap checks
    IF v_rule_id IS NOT NULL AND v_eff_amount > 0 THEN
        IF COALESCE(v_rule_max_day, 0) > 0 THEN
            SELECT COALESCE(SUM(amount), 0)::INT INTO v_used FROM public.xp_transactions
            WHERE school_id = p_school_id AND student_id = p_recipient_id AND rule_id = v_rule_id AND approval_status = 'APPROVED' AND is_reversed = FALSE AND created_at >= NOW() - INTERVAL '1 day';
            v_rem := GREATEST(0, v_rule_max_day - v_used);
            IF v_rem <= 0 THEN RETURN jsonb_build_object('success', FALSE, 'skipped', TRUE, 'reason', 'Daily XP cap reached'); END IF;
            v_eff_amount := LEAST(v_eff_amount, v_rem);
        END IF;
        IF COALESCE(v_rule_max_wk, 0) > 0 THEN
            SELECT COALESCE(SUM(amount), 0)::INT INTO v_used FROM public.xp_transactions
            WHERE school_id = p_school_id AND student_id = p_recipient_id AND rule_id = v_rule_id AND approval_status = 'APPROVED' AND is_reversed = FALSE AND created_at >= NOW() - INTERVAL '7 days';
            v_rem := GREATEST(0, v_rule_max_wk - v_used);
            IF v_rem <= 0 THEN RETURN jsonb_build_object('success', FALSE, 'skipped', TRUE, 'reason', 'Weekly XP cap reached'); END IF;
            v_eff_amount := LEAST(v_eff_amount, v_rem);
        END IF;
        IF COALESCE(v_rule_max_mo, 0) > 0 THEN
            SELECT COALESCE(SUM(amount), 0)::INT INTO v_used FROM public.xp_transactions
            WHERE school_id = p_school_id AND student_id = p_recipient_id AND rule_id = v_rule_id AND approval_status = 'APPROVED' AND is_reversed = FALSE AND created_at >= NOW() - INTERVAL '30 days';
            v_rem := GREATEST(0, v_rule_max_mo - v_used);
            IF v_rem <= 0 THEN RETURN jsonb_build_object('success', FALSE, 'skipped', TRUE, 'reason', 'Monthly XP cap reached'); END IF;
            v_eff_amount := LEAST(v_eff_amount, v_rem);
        END IF;
    END IF;

    -- Ensure wallet exists and lock it
    INSERT INTO public.recipient_xp_wallets (school_id, recipient_id, recipient_type_code, available_xp, lifetime_xp)
    VALUES (p_school_id, p_recipient_id, v_rtype, GREATEST(0, COALESCE(v_prof.xp_points, 0)), GREATEST(0, COALESCE(v_prof.xp_points, 0)))
    ON CONFLICT (school_id, recipient_id) DO NOTHING;

    SELECT * INTO v_wallet FROM public.recipient_xp_wallets WHERE school_id = p_school_id AND recipient_id = p_recipient_id FOR UPDATE;
    IF v_eff_amount < 0 AND (v_wallet.available_xp + v_eff_amount) < 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Insufficient XP balance for deduction');
    END IF;

    INSERT INTO public.xp_transactions (
        school_id, student_id, amount, source_type, source_id, description, recipient_type,
        category_code, rule_id, awarded_by, approval_status, approved_by, approved_at,
        academic_year, term_code, idempotency_key
    ) VALUES (
        p_school_id, p_recipient_id, v_eff_amount, p_source_type, p_source_id, COALESCE(p_description, ''), v_rtype,
        v_cat_code, v_rule_id, p_awarded_by, v_approval_status, CASE WHEN v_approval_status = 'APPROVED' THEN p_awarded_by ELSE NULL END,
        CASE WHEN v_approval_status = 'APPROVED' THEN NOW() ELSE NULL END,
        COALESCE(p_academic_year, '2026-27'), COALESCE(p_term_code, 'CURRENT_TERM'), p_idempotency_key
    ) RETURNING id INTO v_tx_id;

    IF v_approval_status = 'PENDING' THEN
        UPDATE public.recipient_xp_wallets SET pending_xp = pending_xp + GREATEST(0, v_eff_amount), updated_at = NOW() WHERE id = v_wallet.id;
        RETURN jsonb_build_object('success', TRUE, 'transaction_id', v_tx_id::TEXT, 'amount', v_eff_amount, 'approval_status', 'PENDING');
    END IF;

    v_new_avail := GREATEST(0, v_wallet.available_xp + v_eff_amount);
    v_new_life := GREATEST(0, v_wallet.lifetime_xp + CASE WHEN v_eff_amount > 0 THEN v_eff_amount ELSE 0 END);

    SELECT level_number, level_name INTO v_lvl_num, v_lvl_name
    FROM public.xp_levels WHERE school_id = p_school_id AND recipient_type_code = v_rtype AND is_active = TRUE AND min_xp <= v_new_life
    ORDER BY min_xp DESC LIMIT 1;
    v_lvl_num := COALESCE(v_lvl_num, 1);
    v_lvl_name := COALESCE(v_lvl_name, 'Bronze');
    v_leveled_up := (v_lvl_num > COALESCE(v_wallet.last_level_notified, 1));

    UPDATE public.recipient_xp_wallets
    SET available_xp = v_new_avail, lifetime_xp = v_new_life, current_level_number = v_lvl_num,
        current_level_name = v_lvl_name, last_level_notified = GREATEST(last_level_notified, v_lvl_num), updated_at = NOW()
    WHERE id = v_wallet.id;

    UPDATE public.profiles SET xp_points = GREATEST(0, COALESCE(xp_points, 0) + v_eff_amount), updated_at = NOW()
    WHERE id = p_recipient_id AND school_id = p_school_id;

    IF v_eff_amount > 0 THEN
        INSERT INTO public.institution_xp_wallets (school_id, available_xp, lifetime_xp)
        VALUES (p_school_id, v_eff_amount, v_eff_amount)
        ON CONFLICT (school_id) DO UPDATE SET available_xp = institution_xp_wallets.available_xp + EXCLUDED.available_xp, lifetime_xp = institution_xp_wallets.lifetime_xp + EXCLUDED.lifetime_xp, updated_at = NOW();
    END IF;

    INSERT INTO public.notifications (school_id, user_id, title, message, type, reference_id, reference_type)
    VALUES (p_school_id, p_recipient_id,
        CASE WHEN v_eff_amount > 0 THEN '⚡ +' || v_eff_amount || ' XP Awarded' ELSE '⚡ ' || v_eff_amount || ' XP Adjusted' END,
        COALESCE(NULLIF(p_description, ''), 'XP activity recorded'), 'xp_award', v_tx_id, 'xp_transaction');

    INSERT INTO public.audit_logs (school_id, user_id, event_type, module, action, resource, resource_type, status, changes)
    VALUES (p_school_id, COALESCE(p_awarded_by, p_recipient_id), 'XP APPROVED', 'Leaderboard & XP', 'Create', v_prof.full_name || ' (' || v_eff_amount || ' XP)', 'XPTransaction', 'Success', jsonb_build_object('transaction_id', v_tx_id, 'amount', v_eff_amount));

    RETURN jsonb_build_object('success', TRUE, 'transaction_id', v_tx_id::TEXT, 'amount', v_eff_amount, 'approval_status', 'APPROVED', 'level_number', v_lvl_num, 'level_name', v_lvl_name, 'leveled_up', v_leveled_up);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_approve_reject_tx(
    p_school_id UUID,
    p_tx_id UUID,
    p_reviewer_id UUID,
    p_decision TEXT,
    p_comments TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_tx RECORD;
    v_wallet RECORD;
    v_rtype TEXT;
    v_new_avail INT;
    v_new_life INT;
    v_lvl_num INT := 1;
    v_lvl_name TEXT := 'Bronze';
BEGIN
    SELECT t.*, p.role INTO v_tx FROM public.xp_transactions t JOIN public.profiles p ON p.id = t.student_id WHERE t.id = p_tx_id AND t.school_id = p_school_id FOR UPDATE OF t;
    IF v_tx.id IS NULL THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Transaction not found'); END IF;
    IF v_tx.approval_status <> 'PENDING' THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Transaction already ' || v_tx.approval_status); END IF;

    SELECT * INTO v_wallet FROM public.recipient_xp_wallets WHERE school_id = p_school_id AND recipient_id = v_tx.student_id FOR UPDATE;

    IF UPPER(p_decision) = 'REJECTED' THEN
        UPDATE public.xp_transactions SET approval_status = 'REJECTED', approved_by = p_reviewer_id, approved_at = NOW(), updated_at = NOW() WHERE id = p_tx_id;
        IF v_wallet.id IS NOT NULL THEN
            UPDATE public.recipient_xp_wallets SET pending_xp = GREATEST(0, pending_xp - GREATEST(0, v_tx.amount)), updated_at = NOW() WHERE id = v_wallet.id;
        END IF;
        INSERT INTO public.xp_approval_records (school_id, entity_type, entity_id, reviewer_id, decision, comments, previous_status, new_status)
        VALUES (p_school_id, 'XP_TRANSACTION', p_tx_id, p_reviewer_id, 'REJECTED', p_comments, 'PENDING', 'REJECTED');
        RETURN jsonb_build_object('success', TRUE, 'status', 'REJECTED');
    END IF;

    v_rtype := public.fn_xp_resolve_recipient_type(v_tx.role);
    v_new_avail := GREATEST(0, COALESCE(v_wallet.available_xp, 0) + v_tx.amount);
    v_new_life := GREATEST(0, COALESCE(v_wallet.lifetime_xp, 0) + GREATEST(0, v_tx.amount));
    SELECT level_number, level_name INTO v_lvl_num, v_lvl_name FROM public.xp_levels WHERE school_id = p_school_id AND recipient_type_code = v_rtype AND is_active = TRUE AND min_xp <= v_new_life ORDER BY min_xp DESC LIMIT 1;
    v_lvl_num := COALESCE(v_lvl_num, 1); v_lvl_name := COALESCE(v_lvl_name, 'Bronze');

    UPDATE public.xp_transactions SET approval_status = 'APPROVED', approved_by = p_reviewer_id, approved_at = NOW(), updated_at = NOW() WHERE id = p_tx_id;
    UPDATE public.recipient_xp_wallets SET available_xp = v_new_avail, lifetime_xp = v_new_life, pending_xp = GREATEST(0, pending_xp - GREATEST(0, v_tx.amount)), current_level_number = v_lvl_num, current_level_name = v_lvl_name, updated_at = NOW() WHERE id = v_wallet.id;
    UPDATE public.profiles SET xp_points = GREATEST(0, COALESCE(xp_points, 0) + v_tx.amount), updated_at = NOW() WHERE id = v_tx.student_id AND school_id = p_school_id;

    INSERT INTO public.xp_approval_records (school_id, entity_type, entity_id, reviewer_id, decision, comments, previous_status, new_status)
    VALUES (p_school_id, 'XP_TRANSACTION', p_tx_id, p_reviewer_id, 'APPROVED', p_comments, 'PENDING', 'APPROVED');
    RETURN jsonb_build_object('success', TRUE, 'status', 'APPROVED', 'level_name', v_lvl_name);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_reverse_tx(
    p_school_id UUID,
    p_tx_id UUID,
    p_reversed_by UUID,
    p_reason TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_tx RECORD;
    v_wallet RECORD;
    v_rtype TEXT;
    v_rev_amt INT;
    v_rev_id UUID;
    v_new_avail INT;
    v_new_life INT;
    v_lvl_num INT := 1;
    v_lvl_name TEXT := 'Bronze';
BEGIN
    SELECT t.*, p.role INTO v_tx FROM public.xp_transactions t JOIN public.profiles p ON p.id = t.student_id WHERE t.id = p_tx_id AND t.school_id = p_school_id FOR UPDATE OF t;
    IF v_tx.id IS NULL THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Transaction not found'); END IF;
    IF v_tx.is_reversed THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Transaction already reversed'); END IF;

    v_rev_amt := -v_tx.amount;
    UPDATE public.xp_transactions SET is_reversed = TRUE, updated_by = p_reversed_by, updated_at = NOW() WHERE id = p_tx_id;

    INSERT INTO public.xp_transactions (school_id, student_id, amount, source_type, source_id, description, recipient_type, category_code, awarded_by, approval_status, approved_by, approved_at, reversal_of_id, is_reversed)
    VALUES (p_school_id, v_tx.student_id, v_rev_amt, 'reversal', v_tx.source_id, 'Reversal: ' || COALESCE(p_reason, ''), v_tx.recipient_type, v_tx.category_code, p_reversed_by, 'APPROVED', p_reversed_by, NOW(), p_tx_id, TRUE)
    RETURNING id INTO v_rev_id;

    IF v_tx.approval_status = 'APPROVED' THEN
        SELECT * INTO v_wallet FROM public.recipient_xp_wallets WHERE school_id = p_school_id AND recipient_id = v_tx.student_id FOR UPDATE;
        v_rtype := public.fn_xp_resolve_recipient_type(v_tx.role);
        v_new_avail := GREATEST(0, COALESCE(v_wallet.available_xp, 0) + v_rev_amt);
        v_new_life := GREATEST(0, COALESCE(v_wallet.lifetime_xp, 0) - CASE WHEN v_tx.amount > 0 THEN v_tx.amount ELSE 0 END);
        SELECT level_number, level_name INTO v_lvl_num, v_lvl_name FROM public.xp_levels WHERE school_id = p_school_id AND recipient_type_code = v_rtype AND is_active = TRUE AND min_xp <= v_new_life ORDER BY min_xp DESC LIMIT 1;
        v_lvl_num := COALESCE(v_lvl_num, 1); v_lvl_name := COALESCE(v_lvl_name, 'Bronze');

        IF v_wallet.id IS NOT NULL THEN
            UPDATE public.recipient_xp_wallets SET available_xp = v_new_avail, lifetime_xp = v_new_life, current_level_number = v_lvl_num, current_level_name = v_lvl_name, updated_at = NOW() WHERE id = v_wallet.id;
        END IF;
        UPDATE public.profiles SET xp_points = GREATEST(0, COALESCE(xp_points, 0) + v_rev_amt), updated_at = NOW() WHERE id = v_tx.student_id AND school_id = p_school_id;
    END IF;

    INSERT INTO public.audit_logs (school_id, user_id, event_type, module, action, resource, resource_type, status, changes)
    VALUES (p_school_id, p_reversed_by, 'XP Reversed', 'Leaderboard & XP', 'Delete', COALESCE(p_reason, ''), 'XPTransaction', 'Success', jsonb_build_object('original_tx_id', p_tx_id, 'reversal_tx_id', v_rev_id));

    RETURN jsonb_build_object('success', TRUE, 'reversal_transaction_id', v_rev_id::TEXT, 'reversed_amount', v_rev_amt);
END;
$$;

-- 8. XP Transactions Listing & Rules / Levels Full CRUD
CREATE OR REPLACE FUNCTION public.fn_xp_list_transactions(
    p_school_id UUID,
    p_recipient_id UUID DEFAULT NULL,
    p_recipient_type TEXT DEFAULT NULL,
    p_approval_status TEXT DEFAULT NULL,
    p_category_code TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_offset INT := GREATEST(0, (COALESCE(p_page, 1) - 1) * COALESCE(p_page_size, 20));
    v_total INT := 0;
    v_items JSONB := '[]'::JSONB;
BEGIN
    SELECT COUNT(*)::INT INTO v_total FROM public.xp_transactions t
    WHERE t.school_id = p_school_id
      AND (p_recipient_id IS NULL OR t.student_id = p_recipient_id)
      AND (p_recipient_type IS NULL OR UPPER(p_recipient_type) = 'ALL' OR t.recipient_type = UPPER(p_recipient_type))
      AND (p_approval_status IS NULL OR UPPER(p_approval_status) = 'ALL' OR t.approval_status = UPPER(p_approval_status))
      AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR t.category_code = UPPER(p_category_code));

    SELECT COALESCE(jsonb_agg(row_data ORDER BY created_at DESC), '[]'::JSONB) INTO v_items FROM (
        SELECT jsonb_build_object(
            'id', t.id::TEXT, 'recipient_id', t.student_id::TEXT, 'amount', t.amount, 'source_type', t.source_type,
            'category_code', t.category_code, 'description', t.description, 'approval_status', t.approval_status,
            'is_reversed', t.is_reversed, 'created_at', t.created_at, 'recipient_name', p.full_name,
            'recipient_role', p.role, 'awarded_by_name', aw.full_name
        ) AS row_data, t.created_at
        FROM public.xp_transactions t
        JOIN public.profiles p ON p.id = t.student_id
        LEFT JOIN public.profiles aw ON aw.id = t.awarded_by
        WHERE t.school_id = p_school_id
          AND (p_recipient_id IS NULL OR t.student_id = p_recipient_id)
          AND (p_recipient_type IS NULL OR UPPER(p_recipient_type) = 'ALL' OR t.recipient_type = UPPER(p_recipient_type))
          AND (p_approval_status IS NULL OR UPPER(p_approval_status) = 'ALL' OR t.approval_status = UPPER(p_approval_status))
          AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR t.category_code = UPPER(p_category_code))
        ORDER BY t.created_at DESC LIMIT COALESCE(p_page_size, 20) OFFSET v_offset
    ) q;

    RETURN jsonb_build_object('items', v_items, 'total_records', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_list_rules(p_school_id UUID, p_recipient_type TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(to_jsonb(r.*) ORDER BY r.sort_order ASC, r.activity_name ASC), '[]'::JSONB)
    FROM public.xp_rules r
    WHERE r.school_id = p_school_id AND (p_recipient_type IS NULL OR UPPER(p_recipient_type) = 'ALL' OR r.recipient_type_code = UPPER(p_recipient_type));
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_upsert_rule(
    p_school_id UUID, p_user_id UUID, p_id UUID DEFAULT NULL, p_payload JSONB DEFAULT '{}'::JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row RECORD;
    v_code TEXT := UPPER(REPLACE(COALESCE(NULLIF(p_payload ->> 'rule_code', ''), 'CUSTOM_' || SUBSTRING(gen_random_uuid()::TEXT, 1, 8)), ' ', '_'));
BEGIN
    IF p_id IS NOT NULL THEN
        UPDATE public.xp_rules SET
            activity_name = COALESCE(NULLIF(p_payload ->> 'activity_name', ''), activity_name),
            description = COALESCE(p_payload ->> 'description', description),
            activity_category_code = COALESCE(NULLIF(p_payload ->> 'activity_category_code', ''), activity_category_code),
            recipient_type_code = COALESCE(NULLIF(p_payload ->> 'recipient_type_code', ''), recipient_type_code),
            xp_amount = COALESCE((p_payload ->> 'xp_amount')::INT, xp_amount),
            calculation_mode = COALESCE(NULLIF(p_payload ->> 'calculation_mode', ''), calculation_mode),
            conditions = COALESCE(p_payload -> 'conditions', conditions),
            max_per_day = CASE WHEN p_payload ? 'max_per_day' THEN NULLIF(p_payload ->> 'max_per_day', '')::INT ELSE max_per_day END,
            max_per_week = CASE WHEN p_payload ? 'max_per_week' THEN NULLIF(p_payload ->> 'max_per_week', '')::INT ELSE max_per_week END,
            max_per_month = CASE WHEN p_payload ? 'max_per_month' THEN NULLIF(p_payload ->> 'max_per_month', '')::INT ELSE max_per_month END,
            frequency_code = COALESCE(NULLIF(p_payload ->> 'frequency_code', ''), frequency_code),
            requires_approval = COALESCE((p_payload ->> 'requires_approval')::BOOLEAN, requires_approval),
            is_active = COALESCE((p_payload ->> 'is_active')::BOOLEAN, is_active),
            updated_by = p_user_id, updated_at = NOW()
        WHERE id = p_id AND school_id = p_school_id RETURNING * INTO v_row;
        IF v_row.id IS NULL THEN RETURN NULL; END IF;
        RETURN to_jsonb(v_row);
    END IF;

    INSERT INTO public.xp_rules (
        school_id, rule_code, activity_name, description, activity_category_code,
        recipient_type_code, xp_amount, calculation_mode, conditions,
        max_per_day, max_per_week, max_per_month, frequency_code, requires_approval, is_active, created_by
    ) VALUES (
        p_school_id, v_code, p_payload ->> 'activity_name', COALESCE(p_payload ->> 'description', ''),
        COALESCE(NULLIF(p_payload ->> 'activity_category_code', ''), 'ACADEMIC'),
        COALESCE(NULLIF(p_payload ->> 'recipient_type_code', ''), 'STUDENT'),
        COALESCE((p_payload ->> 'xp_amount')::INT, 25),
        COALESCE(NULLIF(p_payload ->> 'calculation_mode', ''), 'FIXED'),
        COALESCE(p_payload -> 'conditions', '{}'::JSONB),
        NULLIF(p_payload ->> 'max_per_day', '')::INT, NULLIF(p_payload ->> 'max_per_week', '')::INT, NULLIF(p_payload ->> 'max_per_month', '')::INT,
        COALESCE(NULLIF(p_payload ->> 'frequency_code', ''), 'PER_EVENT'),
        COALESCE((p_payload ->> 'requires_approval')::BOOLEAN, FALSE),
        COALESCE((p_payload ->> 'is_active')::BOOLEAN, TRUE), p_user_id
    ) RETURNING * INTO v_row;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_delete_rule(p_school_id UUID, p_id UUID)
RETURNS BOOLEAN LANGUAGE plpgsql AS $$
DECLARE v_cnt INT;
BEGIN
    DELETE FROM public.xp_rules WHERE id = p_id AND school_id = p_school_id;
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    RETURN v_cnt > 0;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_list_levels(p_school_id UUID, p_recipient_type TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(to_jsonb(l.*) ORDER BY l.recipient_type_code ASC, l.level_number ASC), '[]'::JSONB)
    FROM public.xp_levels l
    WHERE l.school_id = p_school_id AND (p_recipient_type IS NULL OR UPPER(p_recipient_type) = 'ALL' OR l.recipient_type_code = UPPER(p_recipient_type));
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_upsert_level(p_school_id UUID, p_payload JSONB)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_row RECORD;
BEGIN
    INSERT INTO public.xp_levels (school_id, recipient_type_code, level_number, level_name, min_xp, max_xp, badge_icon, badge_color, description, benefits, is_active)
    VALUES (
        p_school_id, COALESCE(NULLIF(p_payload ->> 'recipient_type_code', ''), 'STUDENT'),
        COALESCE((p_payload ->> 'level_number')::INT, 1), p_payload ->> 'level_name',
        COALESCE((p_payload ->> 'min_xp')::INT, 0), NULLIF(p_payload ->> 'max_xp', '')::INT,
        COALESCE(NULLIF(p_payload ->> 'badge_icon', ''), '⭐'), COALESCE(NULLIF(p_payload ->> 'badge_color', ''), '#6366F1'),
        COALESCE(p_payload ->> 'description', ''), COALESCE(p_payload -> 'benefits', '[]'::JSONB), COALESCE((p_payload ->> 'is_active')::BOOLEAN, TRUE)
    )
    ON CONFLICT (school_id, recipient_type_code, level_number) DO UPDATE SET
        level_name = EXCLUDED.level_name, min_xp = EXCLUDED.min_xp, max_xp = EXCLUDED.max_xp,
        badge_icon = EXCLUDED.badge_icon, badge_color = EXCLUDED.badge_color, description = EXCLUDED.description,
        benefits = EXCLUDED.benefits, is_active = EXCLUDED.is_active, updated_at = NOW()
    RETURNING * INTO v_row;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_delete_level(p_school_id UUID, p_id UUID)
RETURNS BOOLEAN LANGUAGE plpgsql AS $$
DECLARE v_cnt INT;
BEGIN
    DELETE FROM public.xp_levels WHERE id = p_id AND school_id = p_school_id;
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    RETURN v_cnt > 0;
END;
$$;
