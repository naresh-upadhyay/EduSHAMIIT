-- =============================================================================
-- Migration 689: Leaderboard & XP Strict Single-Institute Isolation
-- Purpose:
--   1. Completely remove cross-institute XP visibility, institute comparison,
--      and INSTITUTION recipient type across all Leaderboard & XP SPs/lookups.
--   2. Strictly require p_school_id (reject NULL, remove (p_school_id IS NULL OR ...)
--      and FROM public.schools cross-tenant queries).
--   3. Keep only Student & Staff XP data strictly isolated per institute.
-- =============================================================================

BEGIN;

-- 1. Deactivate INSTITUTION lookup values under RECIPIENT_TYPE so UI & validation exclude it
UPDATE public.lookup_values lv
SET status = 'INACTIVE',
    updated_at = NOW()
FROM public.lookup_keys lk
WHERE lv.lookup_key_id = lk.id
  AND lk.key_code = 'RECIPIENT_TYPE'
  AND UPPER(lv.value_code) = 'INSTITUTION'
  AND lv.deleted_at IS NULL;

-- Deactivate any legacy INSTITUTION XP level tiers so they do not clutter settings
UPDATE public.xp_levels
SET is_active = FALSE
WHERE UPPER(recipient_type_code) = 'INSTITUTION';

-- 2. fn_xp_resolve_recipient_type: Strictly map to STUDENT, TEACHER, or NON_TEACHING_STAFF
CREATE OR REPLACE FUNCTION public.fn_xp_resolve_recipient_type(p_role text)
RETURNS text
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
    ELSE
        RETURN 'NON_TEACHING_STAFF';
    END IF;
END;
$$;

-- 3. fn_xp_get_filter_options: Strictly isolated to caller p_school_id; no institutions or campuses dropdowns, no INSTITUTION recipient type
CREATE OR REPLACE FUNCTION public.fn_xp_get_filter_options(p_school_id uuid, p_role text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_keys TEXT[] := ARRAY[
        'XP_ACTIVITY_CATEGORY', 'RECIPIENT_TYPE', 'COMPETITION_CATEGORY',
        'COMPETITION_STATUS', 'COMPETITION_TYPE', 'GOAL_CATEGORY', 'GOAL_STATUS',
        'ACHIEVEMENT_CATEGORY', 'ACHIEVEMENT_RARITY', 'REWARD_CATEGORY',
        'REWARD_TYPE', 'REWARD_STATUS', 'RANKING_PERIOD',
        'DEPARTMENT', 'DESIGNATION', 'ACADEMIC_YEAR', 'PRIORITY_LEVEL'
    ];
    v_lookups JSONB := '{}'::JSONB;
    v_k TEXT;
    v_arr JSONB;
    v_classes JSONB;
    v_sections JSONB;
    v_levels JSONB;
    v_competitions JSONB;
    v_roles JSONB;
    v_settings JSONB;
    v_eff_school UUID;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required for XP filter options';
    END IF;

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
        WHERE lk.school_id = p_school_id
          AND lk.deleted_at IS NULL
          AND lk.status = 'ACTIVE'
          AND lk.key_code = v_k
          AND NOT (v_k = 'RECIPIENT_TYPE' AND UPPER(lv.value_code) = 'INSTITUTION');

        IF jsonb_array_length(v_arr) = 0 THEN
            SELECT lk.school_id INTO v_eff_school
            FROM public.lookup_keys lk
            JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
            WHERE lk.key_code = v_k AND lk.deleted_at IS NULL AND lk.status = 'ACTIVE'
              AND NOT (v_k = 'RECIPIENT_TYPE' AND UPPER(lv.value_code) = 'INSTITUTION')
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
                WHERE lk.school_id = v_eff_school
                  AND lk.deleted_at IS NULL
                  AND lk.status = 'ACTIVE'
                  AND lk.key_code = v_k
                  AND NOT (v_k = 'RECIPIENT_TYPE' AND UPPER(lv.value_code) = 'INSTITUTION');
            END IF;
        END IF;

        v_lookups := v_lookups || jsonb_build_object(v_k, v_arr);
    END LOOP;

    v_lookups := v_lookups || jsonb_build_object('FINANCIAL_YEAR', COALESCE(v_lookups->'ACADEMIC_YEAR', '[]'::JSONB));

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id::TEXT, 'name', name, 'code', code, 'stage', stage, 'academic_year', academic_year) ORDER BY display_order ASC, name ASC), '[]'::JSONB)
    INTO v_classes FROM public.academic_classes WHERE school_id = p_school_id AND deleted_at IS NULL AND status = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', s.id::TEXT, 'class_id', s.class_id::TEXT, 'class_name', c.name, 'name', s.name, 'code', s.code) ORDER BY s.display_order ASC, s.name ASC), '[]'::JSONB)
    INTO v_sections FROM public.academic_sections s JOIN public.academic_classes c ON c.id = s.class_id WHERE s.school_id = p_school_id AND s.deleted_at IS NULL AND s.status = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id::TEXT, 'recipient_type_code', recipient_type_code, 'level_number', level_number, 'level_name', level_name, 'min_xp', min_xp, 'max_xp', max_xp, 'badge_icon', badge_icon, 'badge_color', badge_color) ORDER BY recipient_type_code, level_number ASC), '[]'::JSONB)
    INTO v_levels FROM public.xp_levels WHERE school_id = p_school_id AND is_active = TRUE AND UPPER(recipient_type_code) <> 'INSTITUTION';

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id::TEXT, 'title', title, 'recipient_type_code', recipient_type_code, 'status', status) ORDER BY created_at DESC), '[]'::JSONB)
    INTO v_competitions FROM (SELECT id, title, recipient_type_code, status, created_at FROM public.xp_competitions WHERE school_id = p_school_id AND deleted_at IS NULL AND UPPER(recipient_type_code) <> 'INSTITUTION' ORDER BY created_at DESC LIMIT 50) sub;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'name', r.role_name,
        'display_name', INITCAP(REPLACE(r.role_name, '_', ' '))
    ) ORDER BY r.role_name ASC), '[]'::JSONB)
    INTO v_roles
    FROM (
        SELECT DISTINCT p.role AS role_name
        FROM public.profiles p
        WHERE p.school_id = p_school_id AND p.role IS NOT NULL AND TRIM(p.role) <> ''
    ) r;

    SELECT COALESCE(to_jsonb(s.*), '{}'::JSONB)
    INTO v_settings
    FROM public.xp_module_settings s
    WHERE s.school_id = p_school_id
    LIMIT 1;

    RETURN jsonb_build_object(
        'lookups', v_lookups,
        'institutions', '[]'::JSONB,
        'campuses', '[]'::JSONB,
        'classes', v_classes,
        'sections', v_sections,
        'levels', v_levels,
        'competitions', v_competitions,
        'roles', v_roles,
        'settings', v_settings
    );
END;
$$;

-- 4. fn_xp_get_overview: Strictly p_school_id only; NO public.schools cross-institute queries; NO institution stats/ranking
CREATE OR REPLACE FUNCTION public.fn_xp_get_overview(
    p_school_id uuid,
    p_campus_id uuid DEFAULT NULL::uuid,
    p_academic_year text DEFAULT NULL::text,
    p_term text DEFAULT NULL::text,
    p_recipient_type text DEFAULT 'ALL'::text,
    p_department text DEFAULT NULL::text,
    p_class_name text DEFAULT NULL::text,
    p_category_code text DEFAULT NULL::text,
    p_start_date text DEFAULT NULL::text,
    p_end_date text DEFAULT NULL::text
)
RETURNS jsonb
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
    v_by_category JSONB;
    v_by_department JSONB;
    v_by_class JSONB;
    v_monthly_growth JSONB;
    v_top_students JSONB;
    v_top_teachers JSONB;
    v_top_staff JSONB;
    v_active_competitions JSONB;
    v_recent_goals JSONB;
    v_recent_activity JSONB;
    v_rtype TEXT := UPPER(COALESCE(p_recipient_type, 'ALL'));
    v_fy TEXT := public.fn_xp_normalize_fy(COALESCE(NULLIF(TRIM(p_academic_year), ''), p_term));
    v_active_fy TEXT;
    v_is_active_or_all_fy BOOLEAN;
    v_tx_active INT := 0;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required for XP overview';
    END IF;

    IF v_rtype = 'INSTITUTION' OR v_rtype = '' THEN
        v_rtype := 'ALL';
    END IF;

    SELECT COALESCE(public.fn_xp_normalize_fy(academic_year), '2026-27')
    INTO v_active_fy
    FROM public.xp_module_settings
    WHERE school_id = p_school_id
    LIMIT 1;
    v_active_fy := COALESCE(v_active_fy, '2026-27');
    v_is_active_or_all_fy := (v_fy IS NULL OR v_fy = v_active_fy);

    SELECT COALESCE(SUM(CASE WHEN t.amount > 0 THEN t.amount ELSE 0 END), 0)::BIGINT,
           COUNT(DISTINCT t.student_id) FILTER (WHERE t.amount > 0)::INT
    INTO v_total_xp_issued, v_tx_active
    FROM public.xp_transactions t
    JOIN public.profiles p ON p.id = t.student_id AND p.school_id = p_school_id
    WHERE t.school_id = p_school_id
      AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE
      AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy)
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND t.recipient_type IN ('TEACHER', 'NON_TEACHING_STAFF')) OR t.recipient_type = v_rtype)
      AND (p_category_code IS NULL OR p_category_code IN ('', 'all', 'ALL') OR t.category_code = UPPER(p_category_code))
      AND (p_department IS NULL OR p_department IN ('', 'all', 'ALL') OR p.department ILIKE '%' || p_department || '%')
      AND (p_class_name IS NULL OR p_class_name IN ('', 'all', 'ALL') OR p.class ILIKE '%' || p_class_name || '%')
      AND (p_start_date IS NULL OR p_start_date = '' OR t.created_at >= (p_start_date || 'T00:00:00Z')::TIMESTAMPTZ)
      AND (p_end_date IS NULL OR p_end_date = '' OR t.created_at <= (p_end_date || 'T23:59:59Z')::TIMESTAMPTZ);

    SELECT COUNT(*)::INT,
           CASE WHEN v_is_active_or_all_fy THEN GREATEST(v_tx_active, COUNT(*) FILTER (WHERE COALESCE(w.lifetime_xp, p.xp_points, 0) > 0)::INT) ELSE v_tx_active END,
           CASE WHEN v_is_active_or_all_fy THEN GREATEST(v_total_xp_issued, COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT) ELSE v_total_xp_issued END,
           CASE WHEN v_is_active_or_all_fy THEN COALESCE(SUM(COALESCE(w.spent_xp, 0)), 0)::BIGINT ELSE 0 END
    INTO v_total_profiles, v_active_participants, v_total_xp_issued, v_xp_redeemed
    FROM public.profiles p
    LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id
    WHERE p.school_id = p_school_id
      AND p.role NOT IN ('parent')
      AND (p_department IS NULL OR p_department IN ('', 'all', 'ALL') OR p.department ILIKE '%' || p_department || '%')
      AND (p_class_name IS NULL OR p_class_name IN ('', 'all', 'ALL') OR p.class ILIKE '%' || p_class_name || '%')
      AND (
          v_rtype = 'ALL'
          OR (v_rtype = 'STUDENT' AND p.role = 'student')
          OR (v_rtype = 'TEACHER' AND p.role IN ('teacher', 'department_head', 'principal'))
          OR (v_rtype = 'NON_TEACHING_STAFF' AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal'))
          OR (v_rtype = 'STAFF_ALL' AND p.role NOT IN ('student', 'parent'))
      );

    IF v_total_profiles > 0 THEN
        v_part_rate := ROUND((v_active_participants::NUMERIC / v_total_profiles::NUMERIC) * 100.0, 1);
    END IF;

    SELECT COALESCE(SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END), 0)::BIGINT INTO v_prev_xp
    FROM public.xp_transactions
    WHERE school_id = p_school_id AND approval_status = 'APPROVED' AND is_reversed = FALSE
      AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)
      AND created_at >= NOW() - INTERVAL '60 days' AND created_at < NOW() - INTERVAL '30 days';

    SELECT COALESCE(SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END), 0)::BIGINT INTO v_curr_xp
    FROM public.xp_transactions
    WHERE school_id = p_school_id AND approval_status = 'APPROVED' AND is_reversed = FALSE
      AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)
      AND created_at >= NOW() - INTERVAL '30 days';

    IF v_prev_xp > 0 THEN
        v_xp_growth_pct := ROUND(((v_curr_xp - v_prev_xp)::NUMERIC / v_prev_xp::NUMERIC) * 100.0, 1);
    END IF;

    SELECT jsonb_build_object(
        'total_competitions', (SELECT COUNT(*)::INT FROM public.xp_competitions WHERE school_id = p_school_id AND deleted_at IS NULL AND UPPER(recipient_type_code) <> 'INSTITUTION' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)),
        'active_competitions', (SELECT COUNT(*)::INT FROM public.xp_competitions WHERE school_id = p_school_id AND deleted_at IS NULL AND UPPER(recipient_type_code) <> 'INSTITUTION' AND status IN ('ACTIVE', 'REGISTRATION_OPEN') AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)),
        'active_goals', (SELECT COUNT(*)::INT FROM public.xp_goals WHERE school_id = p_school_id AND deleted_at IS NULL AND UPPER(recipient_type_code) <> 'INSTITUTION' AND status_code NOT IN ('COMPLETED', 'CANCELLED') AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)),
        'achieved_goals', (SELECT COUNT(*)::INT FROM public.xp_goals WHERE school_id = p_school_id AND deleted_at IS NULL AND UPPER(recipient_type_code) <> 'INSTITUTION' AND status_code = 'COMPLETED' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)),
        'at_risk_goals', (SELECT COUNT(*)::INT FROM public.xp_goals WHERE school_id = p_school_id AND deleted_at IS NULL AND UPPER(recipient_type_code) <> 'INSTITUTION' AND status_code = 'AT_RISK' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)),
        'avg_goal_progress', COALESCE((SELECT ROUND(AVG(progress_pct), 1) FROM public.xp_goals WHERE school_id = p_school_id AND deleted_at IS NULL AND UPPER(recipient_type_code) <> 'INSTITUTION' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)), 0),
        'achievements_unlocked', (SELECT COUNT(*)::INT FROM public.student_achievements WHERE school_id = p_school_id AND status = 'UNLOCKED' AND progress >= 100 AND v_is_active_or_all_fy),
        'rewards_issued', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND status_code IN ('APPROVED', 'DELIVERED') AND v_is_active_or_all_fy),
        'xp_converted_rewards', COALESCE((SELECT SUM(xp_cost_total) FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND status_code IN ('APPROVED', 'DELIVERED') AND v_is_active_or_all_fy), 0)::BIGINT
    ) INTO v_counts;

    IF v_is_active_or_all_fy THEN
        SELECT jsonb_build_object(
            'total_count', COUNT(*)::INT,
            'active_count', COUNT(*) FILTER (WHERE COALESCE(w.lifetime_xp, p.xp_points, 0) > 0)::INT,
            'total_xp', COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT,
            'avg_xp', COALESCE(ROUND(AVG(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0), 0)::INT
        ) INTO v_rec_students FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id WHERE p.school_id = p_school_id AND p.role = 'student';

        SELECT jsonb_build_object(
            'total_count', COUNT(*)::INT,
            'active_count', COUNT(*) FILTER (WHERE COALESCE(w.lifetime_xp, p.xp_points, 0) > 0)::INT,
            'total_xp', COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT,
            'avg_xp', COALESCE(ROUND(AVG(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0), 0)::INT
        ) INTO v_rec_teachers FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id WHERE p.school_id = p_school_id AND p.role IN ('teacher', 'department_head', 'principal');

        SELECT jsonb_build_object(
            'total_count', COUNT(*)::INT,
            'active_count', COUNT(*) FILTER (WHERE COALESCE(w.lifetime_xp, p.xp_points, 0) > 0)::INT,
            'total_xp', COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT,
            'avg_xp', COALESCE(ROUND(AVG(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0), 0)::INT
        ) INTO v_rec_staff FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id WHERE p.school_id = p_school_id AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal');
    ELSE
        SELECT jsonb_build_object(
            'total_count', COUNT(*)::INT,
            'active_count', COUNT(*) FILTER (WHERE COALESCE(tx.fy_xp, 0) > 0)::INT,
            'total_xp', COALESCE(SUM(COALESCE(tx.fy_xp, 0)), 0)::BIGINT,
            'avg_xp', COALESCE(ROUND(AVG(COALESCE(tx.fy_xp, 0)), 0), 0)::INT
        ) INTO v_rec_students FROM public.profiles p
        LEFT JOIN (SELECT student_id, SUM(amount) FILTER (WHERE school_id = p_school_id AND approval_status='APPROVED' AND is_reversed=FALSE AND amount>0 AND public.fn_xp_normalize_fy(academic_year)=v_fy) AS fy_xp FROM public.xp_transactions WHERE school_id = p_school_id GROUP BY 1) tx ON tx.student_id = p.id
        WHERE p.school_id = p_school_id AND p.role = 'student';

        SELECT jsonb_build_object(
            'total_count', COUNT(*)::INT,
            'active_count', COUNT(*) FILTER (WHERE COALESCE(tx.fy_xp, 0) > 0)::INT,
            'total_xp', COALESCE(SUM(COALESCE(tx.fy_xp, 0)), 0)::BIGINT,
            'avg_xp', COALESCE(ROUND(AVG(COALESCE(tx.fy_xp, 0)), 0), 0)::INT
        ) INTO v_rec_teachers FROM public.profiles p
        LEFT JOIN (SELECT student_id, SUM(amount) FILTER (WHERE school_id = p_school_id AND approval_status='APPROVED' AND is_reversed=FALSE AND amount>0 AND public.fn_xp_normalize_fy(academic_year)=v_fy) AS fy_xp FROM public.xp_transactions WHERE school_id = p_school_id GROUP BY 1) tx ON tx.student_id = p.id
        WHERE p.school_id = p_school_id AND p.role IN ('teacher', 'department_head', 'principal');

        SELECT jsonb_build_object(
            'total_count', COUNT(*)::INT,
            'active_count', COUNT(*) FILTER (WHERE COALESCE(tx.fy_xp, 0) > 0)::INT,
            'total_xp', COALESCE(SUM(COALESCE(tx.fy_xp, 0)), 0)::BIGINT,
            'avg_xp', COALESCE(ROUND(AVG(COALESCE(tx.fy_xp, 0)), 0), 0)::INT
        ) INTO v_rec_staff FROM public.profiles p
        LEFT JOIN (SELECT student_id, SUM(amount) FILTER (WHERE school_id = p_school_id AND approval_status='APPROVED' AND is_reversed=FALSE AND amount>0 AND public.fn_xp_normalize_fy(academic_year)=v_fy) AS fy_xp FROM public.xp_transactions WHERE school_id = p_school_id GROUP BY 1) tx ON tx.student_id = p.id
        WHERE p.school_id = p_school_id AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal');
    END IF;

    SELECT COALESCE(jsonb_agg(t_cat ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_category FROM (
        SELECT COALESCE(t.category_code, 'ACADEMIC') AS category, COALESCE(SUM(t.amount), 0)::BIGINT AS total_xp, COUNT(*)::INT AS tx_count
        FROM public.xp_transactions t
        WHERE t.school_id = p_school_id AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.amount > 0
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy)
        GROUP BY 1 ORDER BY 2 DESC LIMIT 8
    ) t_cat;

    IF v_is_active_or_all_fy THEN
        SELECT COALESCE(jsonb_agg(t_dep ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_department FROM (
            SELECT COALESCE(NULLIF(TRIM(p.department), ''), 'General') AS department, COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT AS total_xp, COUNT(*)::INT AS participants
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id WHERE p.school_id = p_school_id AND p.role NOT IN ('parent') GROUP BY 1 ORDER BY 2 DESC LIMIT 8
        ) t_dep;

        SELECT COALESCE(jsonb_agg(t_cls ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_class FROM (
            SELECT COALESCE(NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name, COALESCE(ROUND(AVG(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0), 0)::INT AS avg_xp, COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT AS total_xp, COUNT(*)::INT AS students
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id WHERE p.school_id = p_school_id AND p.role = 'student' GROUP BY 1 ORDER BY 3 DESC LIMIT 8
        ) t_cls;
    ELSE
        SELECT COALESCE(jsonb_agg(t_dep ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_department FROM (
            SELECT COALESCE(NULLIF(TRIM(p.department), ''), 'General') AS department, COALESCE(SUM(COALESCE(t.amount, 0)), 0)::BIGINT AS total_xp, COUNT(DISTINCT p.id)::INT AS participants
            FROM public.profiles p LEFT JOIN public.xp_transactions t ON t.student_id = p.id AND t.school_id = p_school_id AND t.approval_status='APPROVED' AND t.is_reversed=FALSE AND t.amount>0 AND public.fn_xp_normalize_fy(t.academic_year)=v_fy
            WHERE p.school_id = p_school_id AND p.role NOT IN ('parent') GROUP BY 1 ORDER BY 2 DESC LIMIT 8
        ) t_dep;

        SELECT COALESCE(jsonb_agg(t_cls ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_class FROM (
            SELECT COALESCE(NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name, COALESCE(ROUND(AVG(COALESCE(t.amount, 0)), 0), 0)::INT AS avg_xp, COALESCE(SUM(COALESCE(t.amount, 0)), 0)::BIGINT AS total_xp, COUNT(DISTINCT p.id)::INT AS students
            FROM public.profiles p LEFT JOIN public.xp_transactions t ON t.student_id = p.id AND t.school_id = p_school_id AND t.approval_status='APPROVED' AND t.is_reversed=FALSE AND t.amount>0 AND public.fn_xp_normalize_fy(t.academic_year)=v_fy
            WHERE p.school_id = p_school_id AND p.role = 'student' GROUP BY 1 ORDER BY 3 DESC LIMIT 8
        ) t_cls;
    END IF;

    SELECT COALESCE(jsonb_agg(t_mo ORDER BY dt ASC), '[]'::JSONB) INTO v_monthly_growth FROM (
        SELECT TO_CHAR(DATE_TRUNC('month', t.created_at), 'Mon YY') AS month_label, DATE_TRUNC('month', t.created_at) AS dt, COALESCE(SUM(t.amount), 0)::BIGINT AS total_xp
        FROM public.xp_transactions t
        WHERE t.school_id = p_school_id AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.amount > 0
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy)
        GROUP BY 1, 2 ORDER BY 2 ASC LIMIT 12
    ) t_mo;

    IF v_is_active_or_all_fy THEN
        SELECT COALESCE(jsonb_agg(ts), '[]'::JSONB) INTO v_top_students FROM (
            SELECT p.id::TEXT, p.full_name, p.class, p.avatar_url, COALESCE(w.lifetime_xp, p.xp_points, 0)::INT AS total_xp, COALESCE(w.current_level_name, 'Bronze') AS level_name
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id WHERE p.school_id = p_school_id AND p.role = 'student' ORDER BY total_xp DESC, p.full_name ASC LIMIT 5
        ) ts;

        SELECT COALESCE(jsonb_agg(tt), '[]'::JSONB) INTO v_top_teachers FROM (
            SELECT p.id::TEXT, p.full_name, p.department, p.designation, p.avatar_url, COALESCE(w.lifetime_xp, p.xp_points, 0)::INT AS total_xp, COALESCE(w.current_level_name, 'Bronze') AS level_name
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id WHERE p.school_id = p_school_id AND p.role IN ('teacher', 'department_head', 'principal') ORDER BY total_xp DESC, p.full_name ASC LIMIT 5
        ) tt;

        SELECT COALESCE(jsonb_agg(tf), '[]'::JSONB) INTO v_top_staff FROM (
            SELECT p.id::TEXT, p.full_name, p.role, p.department, p.designation, p.avatar_url, COALESCE(w.lifetime_xp, p.xp_points, 0)::INT AS total_xp, COALESCE(w.current_level_name, 'Bronze') AS level_name
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id WHERE p.school_id = p_school_id AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal') ORDER BY total_xp DESC, p.full_name ASC LIMIT 5
        ) tf;
    ELSE
        SELECT COALESCE(jsonb_agg(ts), '[]'::JSONB) INTO v_top_students FROM (
            SELECT p.id::TEXT, p.full_name, p.class, p.avatar_url, COALESCE(SUM(t.amount), 0)::INT AS total_xp, COALESCE(w.current_level_name, 'Bronze') AS level_name
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id
            LEFT JOIN public.xp_transactions t ON t.student_id = p.id AND t.school_id = p_school_id AND t.approval_status='APPROVED' AND t.is_reversed=FALSE AND t.amount>0 AND public.fn_xp_normalize_fy(t.academic_year)=v_fy
            WHERE p.school_id = p_school_id AND p.role = 'student' GROUP BY p.id, w.current_level_name ORDER BY total_xp DESC, p.full_name ASC LIMIT 5
        ) ts;

        SELECT COALESCE(jsonb_agg(tt), '[]'::JSONB) INTO v_top_teachers FROM (
            SELECT p.id::TEXT, p.full_name, p.department, p.designation, p.avatar_url, COALESCE(SUM(t.amount), 0)::INT AS total_xp, COALESCE(w.current_level_name, 'Bronze') AS level_name
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id
            LEFT JOIN public.xp_transactions t ON t.student_id = p.id AND t.school_id = p_school_id AND t.approval_status='APPROVED' AND t.is_reversed=FALSE AND t.amount>0 AND public.fn_xp_normalize_fy(t.academic_year)=v_fy
            WHERE p.school_id = p_school_id AND p.role IN ('teacher', 'department_head', 'principal') GROUP BY p.id, w.current_level_name ORDER BY total_xp DESC, p.full_name ASC LIMIT 5
        ) tt;

        SELECT COALESCE(jsonb_agg(tf), '[]'::JSONB) INTO v_top_staff FROM (
            SELECT p.id::TEXT, p.full_name, p.role, p.department, p.designation, p.avatar_url, COALESCE(SUM(t.amount), 0)::INT AS total_xp, COALESCE(w.current_level_name, 'Bronze') AS level_name
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id
            LEFT JOIN public.xp_transactions t ON t.student_id = p.id AND t.school_id = p_school_id AND t.approval_status='APPROVED' AND t.is_reversed=FALSE AND t.amount>0 AND public.fn_xp_normalize_fy(t.academic_year)=v_fy
            WHERE p.school_id = p_school_id AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal') GROUP BY p.id, w.current_level_name ORDER BY total_xp DESC, p.full_name ASC LIMIT 5
        ) tf;
    END IF;

    SELECT COALESCE(jsonb_agg(ac), '[]'::JSONB) INTO v_active_competitions FROM (
        SELECT c.id::TEXT, c.title, c.category_code, c.recipient_type_code, c.start_at, c.end_at, c.max_xp, c.status, c.icon,
               COUNT(cp.id)::INT AS participants_count, COALESCE(ROUND(AVG(cp.progress_pct), 0), 0)::INT AS completion_pct
        FROM public.xp_competitions c LEFT JOIN public.xp_competition_participants cp ON cp.competition_id = c.id AND cp.status <> 'LEFT'
        WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND UPPER(c.recipient_type_code) <> 'INSTITUTION' AND c.status IN ('ACTIVE', 'REGISTRATION_OPEN')
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(c.academic_year) = v_fy)
        GROUP BY c.id ORDER BY c.is_featured DESC, c.created_at DESC LIMIT 6
    ) ac;

    SELECT COALESCE(jsonb_agg(rg), '[]'::JSONB) INTO v_recent_goals FROM (
        SELECT g.id::TEXT, g.title, g.icon, g.category_code, g.progress_pct, g.status_code, g.xp_reward
        FROM public.xp_goals g WHERE g.school_id = p_school_id AND g.deleted_at IS NULL AND UPPER(g.recipient_type_code) <> 'INSTITUTION'
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(g.academic_year) = v_fy)
        ORDER BY g.is_featured DESC, g.created_at DESC LIMIT 5
    ) rg;

    SELECT COALESCE(jsonb_agg(ra), '[]'::JSONB) INTO v_recent_activity FROM (
        SELECT t.id::TEXT, t.student_id::TEXT AS recipient_id, p.full_name AS recipient_name, p.role AS recipient_role,
               t.amount, t.source_type, t.category_code, t.description, t.approval_status, t.created_at
        FROM public.xp_transactions t JOIN public.profiles p ON p.id = t.student_id AND p.school_id = p_school_id
        WHERE t.school_id = p_school_id
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy)
        ORDER BY t.created_at DESC LIMIT 12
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
            'non_teaching_staff', COALESCE(v_rec_staff, '{}'::JSONB)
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
            'institutions', '[]'::JSONB
        ),
        'active_competitions', v_active_competitions,
        'recent_goals', v_recent_goals,
        'recent_activity', v_recent_activity
    );
END;
$$;

-- 5. fn_xp_get_leaderboard: Strictly single-institute Student & Staff standings only; NO INSTITUTION / schools branch
CREATE OR REPLACE FUNCTION public.fn_xp_get_leaderboard(
    p_school_id uuid,
    p_user_id uuid,
    p_role text,
    p_recipient_type text DEFAULT 'STUDENT'::text,
    p_campus_id uuid DEFAULT NULL::uuid,
    p_class_name text DEFAULT NULL::text,
    p_section_name text DEFAULT NULL::text,
    p_department text DEFAULT NULL::text,
    p_designation text DEFAULT NULL::text,
    p_category_code text DEFAULT NULL::text,
    p_level_name text DEFAULT NULL::text,
    p_period text DEFAULT 'CURRENT_TERM'::text,
    p_sort_mode text DEFAULT 'total_xp'::text,
    p_search text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_sort_by text DEFAULT 'rank'::text,
    p_sort_order text DEFAULT 'ASC'::text,
    p_financial_year text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_rtype TEXT := UPPER(COALESCE(NULLIF(TRIM(p_recipient_type), ''), 'STUDENT'));
    v_settings RECORD;
    v_user_role TEXT := LOWER(COALESCE(TRIM(p_role), ''));
    v_search TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_page_size INT := GREATEST(1, LEAST(200, COALESCE(p_page_size, 10)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_use_period BOOLEAN := FALSE;
    v_hide_names BOOLEAN := FALSE;
    v_cat_code TEXT := NULLIF(UPPER(TRIM(COALESCE(p_category_code, ''))), '');
    v_sort_by TEXT := LOWER(COALESCE(NULLIF(TRIM(p_sort_by), ''), 'rank'));
    v_sort_dir TEXT := CASE WHEN UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_fy TEXT := public.fn_xp_normalize_fy(p_financial_year);
    v_active_fy TEXT;
    v_is_active_or_all_fy BOOLEAN;
    v_eff_period TEXT;
    v_tie_mode TEXT;
    v_lvl_filter TEXT := NULLIF(LOWER(TRIM(COALESCE(p_level_name, ''))), '');
    v_items JSONB := '[]'::JSONB;
    v_total INT := 0;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required for leaderboard';
    END IF;

    -- Disallow cross-institute INSTITUTION leaderboard completely
    IF v_rtype = 'INSTITUTION' THEN
        v_rtype := 'STUDENT';
    END IF;

    SELECT public_student_ranking, show_full_names_public, leaderboard_enabled, academic_year,
           tie_handling, default_ranking_period
    INTO v_settings FROM public.xp_module_settings WHERE school_id = p_school_id;

    v_active_fy := COALESCE(public.fn_xp_normalize_fy(v_settings.academic_year), '2026-27');
    v_is_active_or_all_fy := (v_fy IS NULL OR v_fy = v_active_fy);
    v_eff_period := UPPER(COALESCE(NULLIF(TRIM(p_period), ''), v_settings.default_ranking_period, 'CURRENT_TERM'));
    v_tie_mode := UPPER(COALESCE(NULLIF(TRIM(v_settings.tie_handling), ''), 'COMPETITION_RANK'));
    IF v_lvl_filter IN ('all', '') THEN v_lvl_filter := NULL; END IF;

    IF v_settings.leaderboard_enabled IS FALSE AND v_user_role NOT IN ('super_admin', 'superadmin', 'admin', 'school_admin', 'director', 'principal') THEN
        RAISE EXCEPTION 'Leaderboards are currently disabled by administrator.';
    END IF;

    IF v_rtype = 'STUDENT' AND v_user_role = 'student' AND v_settings.public_student_ranking IS FALSE THEN
        v_search := p_user_id::TEXT;
    END IF;
    v_hide_names := (v_rtype = 'STUDENT' AND v_user_role = 'student' AND v_settings.show_full_names_public IS FALSE);
    IF v_cat_code IN ('ALL', 'OVERALL', 'OVERALL_XP') THEN v_cat_code := NULL; END IF;
    v_use_period := (v_cat_code IS NOT NULL OR v_eff_period IN ('LAST_7_DAYS', 'THIS_MONTH', 'PREVIOUS_TERM') OR NOT v_is_active_or_all_fy);

    WITH tx_agg AS (
        SELECT t.student_id AS recipient_id,
               COALESCE(SUM(t.amount) FILTER (
                   WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE
                     AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy)
                     AND (v_cat_code IS NULL OR t.category_code = v_cat_code)
                     AND (
                         v_eff_period NOT IN ('LAST_7_DAYS', 'THIS_MONTH', 'PREVIOUS_TERM')
                         OR (v_eff_period = 'LAST_7_DAYS' AND t.created_at >= NOW() - INTERVAL '7 days')
                         OR (v_eff_period = 'THIS_MONTH' AND t.created_at >= DATE_TRUNC('month', NOW()))
                         OR (v_eff_period = 'PREVIOUS_TERM' AND t.created_at >= NOW() - INTERVAL '180 days' AND t.created_at < NOW() - INTERVAL '90 days')
                     )
               ), 0)::INT AS period_xp,
               COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy) AND t.created_at >= NOW() - INTERVAL '7 days'), 0)::INT AS xp_7d,
               COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy) AND t.category_code IN ('EXAMS_TESTS', 'TEACHING_EXCELLENCE', 'SERVICE_QUALITY', 'ACADEMIC')), 0)::INT AS cat1_xp,
               COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy) AND t.category_code IN ('ASSIGNMENTS', 'MENTORSHIP', 'PROF_DEVELOPMENT')), 0)::INT AS cat2_xp,
               COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy) AND t.category_code IN ('ATTENDANCE', 'PARTICIPATION', 'DIGITAL_INNOVATION')), 0)::INT AS cat3_xp,
               COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy) AND t.category_code IN ('COMPETITIONS', 'GOALS_OKRS', 'COLLABORATION')), 0)::INT AS cat4_xp
        FROM public.xp_transactions t
        WHERE t.school_id = p_school_id
        GROUP BY t.student_id
    ),
    ach_agg AS (
        SELECT student_id, COUNT(*)::INT AS achievements_count
        FROM public.student_achievements
        WHERE school_id = p_school_id AND status = 'UNLOCKED' AND progress >= 100
        GROUP BY student_id
    ),
    rew_agg AS (
        SELECT recipient_id, COUNT(*)::INT AS rewards_count
        FROM public.xp_reward_redemptions
        WHERE school_id = p_school_id AND status_code IN ('APPROVED', 'DELIVERED')
        GROUP BY recipient_id
    ),
    comp_agg AS (
        SELECT cp.participant_id, COUNT(*)::INT AS competitions_count
        FROM public.xp_competition_participants cp
        JOIN public.xp_competitions c ON c.id = cp.competition_id AND c.school_id = p_school_id
        WHERE cp.school_id = p_school_id AND cp.status <> 'LEFT' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(c.academic_year) = v_fy)
        GROUP BY cp.participant_id
    ),
    snap_prev AS (
        SELECT DISTINCT ON (recipient_id) recipient_id, rank AS prev_rank
        FROM public.xp_leaderboard_snapshots
        WHERE school_id = p_school_id AND recipient_type_code = v_rtype
        ORDER BY recipient_id, snapshot_date DESC
    ),
    filtered_profiles AS (
        SELECT p.id::TEXT AS id, p.school_id::TEXT AS school_id,
               CASE WHEN v_hide_names AND p.id <> p_user_id THEN LEFT(p.full_name, 1) || '***' ELSE p.full_name END AS full_name,
               p.role,
               public.fn_xp_resolve_recipient_type(p.role) AS recipient_type,
               p.class, p.department, p.designation, p.admission_number, p.employee_id, p.avatar_url,
               COALESCE(p.learning_streak, 0) AS learning_streak,
               CASE WHEN v_use_period THEN GREATEST(0, COALESCE(ta.period_xp, 0)) ELSE GREATEST(0, COALESCE(w.lifetime_xp, p.xp_points, 0)) END AS total_xp,
               COALESCE(w.available_xp, p.xp_points, 0) AS available_xp,
               COALESCE(w.current_level_number, 1) AS wallet_level_number,
               COALESCE(w.current_level_name, 'Bronze') AS wallet_level_name,
               COALESCE(ta.xp_7d, 0) AS xp_7d,
               COALESCE(ta.cat1_xp, 0) AS cat1_xp, COALESCE(ta.cat2_xp, 0) AS cat2_xp, COALESCE(ta.cat3_xp, 0) AS cat3_xp, COALESCE(ta.cat4_xp, 0) AS cat4_xp,
               COALESCE(aa.achievements_count, 0) AS achievements_count,
               COALESCE(ra.rewards_count, 0) AS rewards_count,
               COALESCE(ca.competitions_count, 0) AS competitions_count,
               sp.prev_rank,
               p.school_id AS raw_school_id
        FROM public.profiles p
        LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id
        LEFT JOIN tx_agg ta ON ta.recipient_id = p.id
        LEFT JOIN ach_agg aa ON aa.student_id = p.id
        LEFT JOIN rew_agg ra ON ra.recipient_id = p.id
        LEFT JOIN comp_agg ca ON ca.participant_id = p.id
        LEFT JOIN snap_prev sp ON sp.recipient_id = p.id
        WHERE p.school_id = p_school_id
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
          AND (v_search IS NULL OR (p.full_name ILIKE '%' || v_search || '%' OR p.admission_number ILIKE '%' || v_search || '%' OR p.employee_id ILIKE '%' || v_search || '%' OR p.department ILIKE '%' || v_search || '%' OR p.class ILIKE '%' || v_search || '%' OR p.id::TEXT = v_search))
    ),
    base AS (
        SELECT fp.id, fp.school_id, fp.full_name, fp.role, fp.recipient_type,
               fp.class, fp.department, fp.designation, fp.admission_number, fp.employee_id, fp.avatar_url,
               fp.learning_streak, fp.total_xp, fp.available_xp,
               COALESCE(lvl.level_number, lvl_low.level_number, fp.wallet_level_number, 1) AS level_number,
               COALESCE(lvl.level_name, lvl_low.level_name, fp.wallet_level_name, 'Bronze') AS level_name,
               COALESCE(lvl.badge_icon, lvl_low.badge_icon, '⭐') AS level_icon,
               COALESCE(lvl.badge_color, lvl_low.badge_color, '#6366F1') AS level_color,
               fp.xp_7d, fp.cat1_xp, fp.cat2_xp, fp.cat3_xp, fp.cat4_xp,
               fp.achievements_count, fp.rewards_count, fp.competitions_count, fp.prev_rank
        FROM filtered_profiles fp
        LEFT JOIN LATERAL (
            SELECT l.level_number, l.level_name, l.badge_icon, l.badge_color
            FROM public.xp_levels l
            WHERE l.school_id = p_school_id
              AND l.recipient_type_code = fp.recipient_type
              AND l.is_active = TRUE
              AND l.min_xp <= fp.total_xp
            ORDER BY l.min_xp DESC, l.level_number DESC
            LIMIT 1
        ) lvl ON TRUE
        LEFT JOIN LATERAL (
            SELECT l2.level_number, l2.level_name, l2.badge_icon, l2.badge_color
            FROM public.xp_levels l2
            WHERE l2.school_id = p_school_id
              AND l2.recipient_type_code = fp.recipient_type
              AND l2.is_active = TRUE
            ORDER BY l2.min_xp ASC, l2.level_number ASC
            LIMIT 1
        ) lvl_low ON TRUE
    ),
    level_filtered AS (
        SELECT * FROM base
        WHERE (v_lvl_filter IS NULL OR LOWER(level_name) = v_lvl_filter)
    ),
    ranked AS (
        SELECT *,
               CASE
                   WHEN v_tie_mode = 'SEQUENTIAL' THEN
                       ROW_NUMBER() OVER (
                           ORDER BY
                               CASE WHEN p_sort_mode = 'improvers' THEN xp_7d WHEN p_sort_mode = 'consistent' THEN learning_streak ELSE total_xp END DESC,
                               total_xp DESC, learning_streak DESC, full_name ASC
                       )::INT
                   WHEN v_tie_mode = 'DENSE_RANK' THEN
                       DENSE_RANK() OVER (
                           ORDER BY
                               CASE WHEN p_sort_mode = 'improvers' THEN xp_7d WHEN p_sort_mode = 'consistent' THEN learning_streak ELSE total_xp END DESC,
                               total_xp DESC, learning_streak DESC
                       )::INT
                   ELSE
                       RANK() OVER (
                           ORDER BY
                               CASE WHEN p_sort_mode = 'improvers' THEN xp_7d WHEN p_sort_mode = 'consistent' THEN learning_streak ELSE total_xp END DESC,
                               total_xp DESC, learning_streak DESC
                       )::INT
               END AS rank
        FROM level_filtered
    ),
    ordered AS (
        SELECT *,
               ROW_NUMBER() OVER (
                   ORDER BY
                       CASE WHEN v_sort_by IN ('name', 'full_name') AND v_sort_dir = 'ASC' THEN LOWER(full_name) END ASC NULLS LAST,
                       CASE WHEN v_sort_by IN ('name', 'full_name') AND v_sort_dir = 'DESC' THEN LOWER(full_name) END DESC NULLS LAST,
                       CASE WHEN v_sort_by IN ('class', 'department') AND v_sort_dir = 'ASC' THEN LOWER(COALESCE(class, department, designation, '')) END ASC NULLS LAST,
                       CASE WHEN v_sort_by IN ('class', 'department') AND v_sort_dir = 'DESC' THEN LOWER(COALESCE(class, department, designation, '')) END DESC NULLS LAST,
                       CASE WHEN v_sort_by = 'level' AND v_sort_dir = 'ASC' THEN level_number END ASC NULLS LAST,
                       CASE WHEN v_sort_by = 'level' AND v_sort_dir = 'DESC' THEN level_number END DESC NULLS LAST,
                       CASE WHEN v_sort_by IN ('badges', 'achievements') AND v_sort_dir = 'ASC' THEN (achievements_count + competitions_count) END ASC NULLS LAST,
                       CASE WHEN v_sort_by IN ('badges', 'achievements') AND v_sort_dir = 'DESC' THEN (achievements_count + competitions_count) END DESC NULLS LAST,
                       CASE WHEN v_sort_by = 'total_xp' AND v_sort_dir = 'ASC' THEN total_xp END ASC NULLS LAST,
                       CASE WHEN v_sort_by = 'total_xp' AND v_sort_dir = 'DESC' THEN total_xp END DESC NULLS LAST,
                       CASE WHEN v_sort_by = 'rank' AND v_sort_dir = 'DESC' THEN rank END DESC NULLS LAST,
                       rank ASC, LOWER(full_name) ASC
               )::INT AS rn,
               COUNT(*) OVER ()::INT AS total_cnt
        FROM ranked
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(o.*) - 'rn' - 'total_cnt' ORDER BY o.rn ASC), '[]'::JSONB),
           COALESCE(MAX(o.total_cnt), 0)
    INTO v_items, v_total
    FROM (SELECT * FROM ordered ORDER BY rn ASC LIMIT v_page_size OFFSET v_offset) o;

    IF v_total = 0 AND v_page > 1 THEN
        SELECT COUNT(*)::INT INTO v_total
        FROM public.profiles p
        WHERE p.school_id = p_school_id
          AND p.role NOT IN ('parent')
          AND (
              v_rtype = 'ALL' OR (v_rtype = 'STUDENT' AND p.role = 'student')
              OR (v_rtype = 'TEACHER' AND p.role IN ('teacher', 'department_head', 'principal'))
              OR (v_rtype = 'NON_TEACHING_STAFF' AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal'))
              OR (v_rtype = 'STAFF_ALL' AND p.role NOT IN ('student', 'parent'))
          )
          AND (p_class_name IS NULL OR LOWER(p_class_name) IN ('', 'all', 'all classes') OR p.class ILIKE '%' || TRIM(p_class_name) || '%')
          AND (p_department IS NULL OR LOWER(p_department) IN ('', 'all', 'all departments') OR p.department ILIKE '%' || TRIM(p_department) || '%')
          AND (p_designation IS NULL OR LOWER(p_designation) IN ('', 'all', 'all roles') OR p.designation ILIKE '%' || TRIM(p_designation) || '%')
          AND (v_search IS NULL OR (p.full_name ILIKE '%' || v_search || '%' OR p.admission_number ILIKE '%' || v_search || '%' OR p.employee_id ILIKE '%' || v_search || '%' OR p.department ILIKE '%' || v_search || '%' OR p.class ILIKE '%' || v_search || '%' OR p.id::TEXT = v_search));
    END IF;

    RETURN jsonb_build_object(
        'recipient_type', v_rtype,
        'tie_handling', v_tie_mode,
        'effective_period', v_eff_period,
        'items', v_items,
        'total_records', v_total,
        'page', v_page,
        'page_size', v_page_size
    );
END;
$$;

-- 6. fn_xp_get_analytics_summary: Strictly p_school_id only + recipient filtering
CREATE OR REPLACE FUNCTION public.fn_xp_get_analytics_summary(
    p_school_id uuid,
    p_recipient_type text DEFAULT 'ALL'::text,
    p_financial_year text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_fy TEXT := public.fn_xp_normalize_fy(p_financial_year);
    v_rtype TEXT := UPPER(COALESCE(NULLIF(TRIM(p_recipient_type), ''), 'ALL'));
    v_trends JSONB; v_lvl JSONB; v_goals JSONB; v_comps JSONB; v_rew JSONB;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required for analytics summary';
    END IF;
    IF v_rtype = 'INSTITUTION' THEN v_rtype := 'ALL'; END IF;

    SELECT COALESCE(jsonb_agg(t ORDER BY dt ASC), '[]'::JSONB) INTO v_trends FROM (
        SELECT TO_CHAR(DATE_TRUNC('month', created_at), 'Mon YY') AS label, DATE_TRUNC('month', created_at) AS dt,
               COALESCE(SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END), 0)::BIGINT AS xp_issued,
               COALESCE(SUM(CASE WHEN amount < 0 THEN ABS(amount) ELSE 0 END), 0)::BIGINT AS xp_reversed
        FROM public.xp_transactions
        WHERE school_id = p_school_id AND approval_status = 'APPROVED'
          AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND recipient_type IN ('TEACHER', 'NON_TEACHING_STAFF')) OR recipient_type = v_rtype)
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)
        GROUP BY 1, 2 ORDER BY 2 ASC LIMIT 12
    ) t;

    SELECT COALESCE(jsonb_agg(l), '[]'::JSONB) INTO v_lvl FROM (
        SELECT COALESCE(w.current_level_name, 'Bronze') AS level_name, COUNT(*)::INT AS cnt
        FROM public.recipient_xp_wallets w
        WHERE w.school_id = p_school_id
          AND UPPER(COALESCE(w.recipient_type_code, '')) <> 'INSTITUTION'
          AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND w.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR w.recipient_type_code = v_rtype)
        GROUP BY 1 ORDER BY cnt DESC
    ) l;

    SELECT COALESCE(jsonb_agg(g), '[]'::JSONB) INTO v_goals FROM (
        SELECT status_code, COUNT(*)::INT AS cnt, COALESCE(ROUND(AVG(progress_pct), 1), 0) AS avg_pct
        FROM public.xp_goals
        WHERE school_id = p_school_id AND deleted_at IS NULL
          AND UPPER(COALESCE(recipient_type_code, '')) <> 'INSTITUTION'
          AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR recipient_type_code = v_rtype)
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)
        GROUP BY status_code
    ) g;

    SELECT COALESCE(jsonb_agg(c), '[]'::JSONB) INTO v_comps FROM (
        SELECT category_code, COUNT(*)::INT AS cnt, COALESCE(SUM(max_xp), 0)::BIGINT AS total_xp
        FROM public.xp_competitions
        WHERE school_id = p_school_id AND deleted_at IS NULL
          AND UPPER(COALESCE(recipient_type_code, '')) <> 'INSTITUTION'
          AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR recipient_type_code = v_rtype)
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)
        GROUP BY category_code
    ) c;

    SELECT COALESCE(jsonb_agg(r), '[]'::JSONB) INTO v_rew FROM (
        SELECT rw.category_code, COUNT(rr.id)::INT AS count, COALESCE(SUM(rr.xp_cost_total), 0)::BIGINT AS xp_spent
        FROM public.xp_reward_redemptions rr JOIN public.xp_rewards rw ON rw.id = rr.reward_id
        WHERE rr.school_id = p_school_id AND rr.status_code IN ('APPROVED', 'DELIVERED')
          AND UPPER(COALESCE(rr.recipient_type_code, '')) <> 'INSTITUTION'
          AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND rr.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR rr.recipient_type_code = v_rtype)
        GROUP BY rw.category_code
    ) r;

    RETURN jsonb_build_object(
        'trends', v_trends,
        'level_distribution', v_lvl,
        'goal_summary', v_goals,
        'competition_summary', v_comps,
        'reward_summary', v_rew
    );
END;
$$;

-- 7. fn_xp_get_export_rows: Strictly single-institute Student & Staff rows only (no schools export)
CREATE OR REPLACE FUNCTION public.fn_xp_get_export_rows(p_school_id uuid, p_recipient_type text DEFAULT 'STUDENT'::text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_rtype TEXT := UPPER(COALESCE(p_recipient_type, 'STUDENT'));
    v_rows JSONB;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required for export';
    END IF;
    IF v_rtype = 'INSTITUTION' OR v_rtype = '' THEN
        v_rtype := 'STUDENT';
    END IF;

    SELECT COALESCE(jsonb_agg(r), '[]'::JSONB) INTO v_rows FROM (
        SELECT p.full_name AS name,
               COALESCE(p.class, p.department, p.role) AS group_name,
               COALESCE(w.lifetime_xp, p.xp_points, 0)::INT AS total_xp,
               COALESCE(w.available_xp, p.xp_points, 0)::INT AS available_xp,
               COALESCE(w.current_level_name, 'Bronze') AS level
        FROM public.profiles p
        LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p_school_id
        WHERE p.school_id = p_school_id
          AND p.role NOT IN ('parent')
          AND (
              v_rtype = 'ALL'
              OR (v_rtype = 'STUDENT' AND p.role = 'student')
              OR (v_rtype = 'TEACHER' AND p.role IN ('teacher', 'department_head', 'principal'))
              OR (v_rtype = 'NON_TEACHING_STAFF' AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal'))
              OR (v_rtype = 'STAFF_ALL' AND p.role NOT IN ('student', 'parent'))
          )
        ORDER BY total_xp DESC, p.full_name ASC
    ) r;

    RETURN v_rows;
END;
$$;

-- 8. fn_xp_list_rewards & fn_xp_list_redemptions & fn_xp_get_settings: Exclude INSTITUTION
CREATE OR REPLACE FUNCTION public.fn_xp_list_rewards(
    p_school_id uuid,
    p_recipient_type text DEFAULT 'ALL'::text,
    p_category_code text DEFAULT NULL::text,
    p_availability text DEFAULT 'ACTIVE'::text,
    p_search text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 20,
    p_sort_by text DEFAULT 'featured'::text,
    p_sort_order text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_rtype TEXT := UPPER(COALESCE(p_recipient_type, 'ALL'));
    v_search TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_page_size INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 20)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_sort_by TEXT := LOWER(COALESCE(NULLIF(TRIM(p_sort_by), ''), 'featured'));
    v_sort_dir TEXT := CASE WHEN UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_total INT := 0;
    v_cat JSONB; v_stats JSONB; v_red JSONB;
BEGIN
    IF v_rtype = 'INSTITUTION' THEN v_rtype := 'ALL'; END IF;

    SELECT COUNT(*)::INT INTO v_total FROM public.xp_rewards r
    WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
      AND UPPER(COALESCE(r.recipient_type_code, '')) <> 'INSTITUTION'
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND r.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR r.recipient_type_code = v_rtype)
      AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR r.category_code = UPPER(p_category_code))
      AND (UPPER(COALESCE(p_availability, 'ACTIVE')) = 'ALL' OR r.availability_status = UPPER(p_availability))
      AND (v_search IS NULL OR (r.title ILIKE '%' || v_search || '%' OR r.description ILIKE '%' || v_search || '%'));

    SELECT COALESCE(jsonb_agg(row_data ORDER BY rn ASC), '[]'::JSONB) INTO v_cat FROM (
        WITH base AS (
            SELECT r.*,
                   CASE WHEN r.stock_quantity IS NULL THEN NULL ELSE GREATEST(0, r.stock_quantity - r.reserved_stock) END AS available_stock,
                   (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions rr WHERE rr.reward_id = r.id AND rr.status_code IN ('APPROVED', 'DELIVERED')) AS redeemed_count
            FROM public.xp_rewards r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
              AND UPPER(COALESCE(r.recipient_type_code, '')) <> 'INSTITUTION'
              AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND r.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR r.recipient_type_code = v_rtype)
              AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR r.category_code = UPPER(p_category_code))
              AND (UPPER(COALESCE(p_availability, 'ACTIVE')) = 'ALL' OR r.availability_status = UPPER(p_availability))
              AND (v_search IS NULL OR (r.title ILIKE '%' || v_search || '%' OR r.description ILIKE '%' || v_search || '%'))
        ),
        ordered AS (
            SELECT *,
                   ROW_NUMBER() OVER (
                       ORDER BY
                           CASE WHEN v_sort_by = 'title' AND v_sort_dir = 'ASC' THEN LOWER(title) END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'title' AND v_sort_dir = 'DESC' THEN LOWER(title) END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'xp_cost' AND v_sort_dir = 'ASC' THEN xp_cost END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'xp_cost' AND v_sort_dir = 'DESC' THEN xp_cost END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'redeemed' AND v_sort_dir = 'ASC' THEN redeemed_count END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'redeemed' AND v_sort_dir = 'DESC' THEN redeemed_count END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'stock' AND v_sort_dir = 'ASC' THEN COALESCE(available_stock, 999999) END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'stock' AND v_sort_dir = 'DESC' THEN COALESCE(available_stock, 999999) END DESC NULLS LAST,
                           is_featured DESC, xp_cost ASC, created_at DESC
                   )::INT AS rn
            FROM base
        )
        SELECT to_jsonb(ordered.*) - 'rn' AS row_data, rn
        FROM ordered
        ORDER BY rn ASC
        LIMIT v_page_size OFFSET v_offset
    ) sub;

    SELECT jsonb_build_object(
        'total_issued', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND status_code IN ('APPROVED', 'DELIVERED') AND UPPER(COALESCE(recipient_type_code, '')) <> 'INSTITUTION'),
        'student_rewards', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND recipient_type_code = 'STUDENT' AND status_code IN ('APPROVED', 'DELIVERED')),
        'staff_rewards', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF') AND status_code IN ('APPROVED', 'DELIVERED')),
        'xp_converted', COALESCE((SELECT SUM(xp_cost_total) FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND status_code IN ('APPROVED', 'DELIVERED')), 0)::BIGINT,
        'pending_approvals', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND status_code = 'PENDING_APPROVAL'),
        'active_rewards', (SELECT COUNT(*)::INT FROM public.xp_rewards WHERE school_id = p_school_id AND deleted_at IS NULL AND availability_status = 'ACTIVE' AND UPPER(COALESCE(recipient_type_code, '')) <> 'INSTITUTION')
    ) INTO v_stats;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', rr.id::TEXT, 'reward_id', rr.reward_id::TEXT, 'reward_title', rw.title, 'icon', rw.icon,
        'recipient_name', COALESCE(p.full_name, 'Participant'), 'xp_cost_total', rr.xp_cost_total,
        'quantity', rr.quantity, 'status_code', rr.status_code, 'rating', rr.rating, 'created_at', rr.created_at
    ) ORDER BY rr.created_at DESC), '[]'::JSONB) INTO v_red FROM (
        SELECT * FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND UPPER(COALESCE(recipient_type_code, '')) <> 'INSTITUTION' ORDER BY created_at DESC LIMIT 20
    ) rr JOIN public.xp_rewards rw ON rw.id = rr.reward_id LEFT JOIN public.profiles p ON p.id = rr.recipient_id;

    RETURN jsonb_build_object(
        'catalogue', v_cat, 'stats', v_stats, 'recent_redemptions', v_red,
        'total_records', v_total, 'page', v_page, 'page_size', v_page_size
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_list_redemptions(p_school_id uuid, p_status_code text DEFAULT 'ALL'::text, p_recipient_id uuid DEFAULT NULL::uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(to_jsonb(rr.*) || jsonb_build_object('reward_title', rw.title, 'icon', rw.icon, 'is_physical', rw.is_physical, 'recipient_name', COALESCE(p.full_name, 'Participant'), 'recipient_role', p.role) ORDER BY rr.created_at DESC), '[]'::JSONB)
    FROM public.xp_reward_redemptions rr
    JOIN public.xp_rewards rw ON rw.id = rr.reward_id
    LEFT JOIN public.profiles p ON p.id = rr.recipient_id
    WHERE rr.school_id = p_school_id
      AND UPPER(COALESCE(rr.recipient_type_code, '')) <> 'INSTITUTION'
      AND (UPPER(COALESCE(p_status_code, 'ALL')) = 'ALL' OR rr.status_code = UPPER(p_status_code))
      AND (p_recipient_id IS NULL OR rr.recipient_id = p_recipient_id);
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_get_settings(p_school_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE v_cfg JSONB; v_lvls JSONB; v_rules JSONB;
BEGIN
    INSERT INTO public.xp_module_settings (school_id) VALUES (p_school_id) ON CONFLICT DO NOTHING;
    SELECT to_jsonb(s.*) INTO v_cfg FROM public.xp_module_settings s WHERE s.school_id = p_school_id;
    SELECT COALESCE(jsonb_agg(to_jsonb(l.*) ORDER BY l.recipient_type_code, l.level_number ASC), '[]'::JSONB)
    INTO v_lvls FROM public.xp_levels l WHERE l.school_id = p_school_id AND UPPER(COALESCE(l.recipient_type_code, '')) <> 'INSTITUTION';
    SELECT COALESCE(jsonb_agg(to_jsonb(r.*) ORDER BY r.sort_order ASC, r.activity_name ASC), '[]'::JSONB)
    INTO v_rules FROM public.xp_rules r WHERE r.school_id = p_school_id AND UPPER(COALESCE(r.recipient_type_code, '')) <> 'INSTITUTION';
    RETURN jsonb_build_object('settings', v_cfg, 'levels', v_lvls, 'rules', v_rules);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_join_competition(
    p_school_id uuid,
    p_user_id uuid,
    p_comp_id uuid,
    p_team_name text DEFAULT NULL::text,
    p_team_id uuid DEFAULT NULL::uuid,
    p_institution_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_comp RECORD;
    v_team_id UUID := p_team_id;
    v_part RECORD;
    v_join_xp INT;
BEGIN
    SELECT * INTO v_comp FROM public.xp_competitions WHERE id = p_comp_id AND school_id = p_school_id AND deleted_at IS NULL;
    IF v_comp.id IS NULL THEN RETURN jsonb_build_object('error', 'Competition not found', 'code', 404); END IF;
    IF UPPER(COALESCE(v_comp.recipient_type_code, '')) = 'INSTITUTION' THEN
        RETURN jsonb_build_object('error', 'Institution-level competitions are disabled', 'code', 400);
    END IF;
    IF v_comp.status NOT IN ('ACTIVE', 'REGISTRATION_OPEN') THEN
        RETURN jsonb_build_object('error', 'Cannot join competition in status ' || v_comp.status, 'code', 400);
    END IF;
    IF p_team_name IS NOT NULL AND TRIM(p_team_name) <> '' AND v_team_id IS NULL THEN
        INSERT INTO public.xp_competition_teams (competition_id, school_id, name, owner_id) VALUES (p_comp_id, p_school_id, TRIM(p_team_name), p_user_id) RETURNING id INTO v_team_id;
    END IF;
    IF v_team_id IS NOT NULL THEN
        INSERT INTO public.xp_competition_team_members (team_id, participant_id, role_in_team) VALUES (v_team_id, p_user_id, 'MEMBER') ON CONFLICT DO NOTHING;
    END IF;

    INSERT INTO public.xp_competition_participants (competition_id, school_id, participant_id, institution_id, participant_type_code, team_id, status)
    VALUES (p_comp_id, p_school_id, p_user_id, NULL, v_comp.recipient_type_code, v_team_id, 'JOINED')
    ON CONFLICT (competition_id, participant_id) WHERE participant_id IS NOT NULL DO UPDATE SET status = 'JOINED', team_id = COALESCE(EXCLUDED.team_id, xp_competition_participants.team_id)
    RETURNING * INTO v_part;

    v_join_xp := COALESCE((v_comp.scoring_config ->> 'participation_xp')::INT, 0);
    IF v_join_xp > 0 THEN
        PERFORM public.fn_xp_award_event(p_school_id, p_user_id, v_join_xp, 'competition_join', p_comp_id, 'Joined competition: ' || v_comp.title, NULL, 'COMPETITIONS', p_user_id, 'comp_join:' || p_comp_id::TEXT || ':' || p_user_id::TEXT);
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_part));
END;
$$;

COMMIT;
