-- Migration 603: Reuse existing FINANCIAL_YEAR SSOT lookup key across Performance & XP (zero lookup pollution)

-- 1. Remove redundant ACADEMIC_TERM lookup values and key inserted by migration 598
DELETE FROM public.lookup_values lv
USING public.lookup_keys lk
WHERE lv.lookup_key_id = lk.id
  AND lk.key_code = 'ACADEMIC_TERM';

DELETE FROM public.lookup_keys
WHERE key_code = 'ACADEMIC_TERM';

-- 2. Normalize Financial Year strings ('FY_2026_27' / '2026-27' -> '2026-27', 'ALL' -> NULL)
CREATE OR REPLACE FUNCTION public.fn_xp_normalize_fy(p_val TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE
        WHEN p_val IS NULL OR TRIM(p_val) = '' OR UPPER(TRIM(p_val)) IN ('ALL', 'ALL_YEARS', 'ALL FINANCIAL YEARS', 'CURRENT_TERM') THEN NULL
        ELSE REGEXP_REPLACE(
            REGEXP_REPLACE(UPPER(TRIM(p_val)), '^FY_', ''),
            '_', '-', 'g'
        )
    END;
$$;

-- 3. Update filter options to expose only FINANCIAL_YEAR (no redundant ACADEMIC_TERM / ACADEMIC_YEAR)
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
        'REWARD_TYPE', 'REWARD_STATUS', 'RANKING_PERIOD',
        'DEPARTMENT', 'DESIGNATION', 'FINANCIAL_YEAR', 'PRIORITY_LEVEL'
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

    SELECT COALESCE(jsonb_agg(DISTINCT p.role), '[]'::JSONB) INTO v_roles FROM public.profiles p WHERE p.school_id = p_school_id AND p.role IS NOT NULL;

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

-- 4. Overview Procedure filtered cleanly by normalized Financial Year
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
    v_fy TEXT := public.fn_xp_normalize_fy(COALESCE(NULLIF(TRIM(p_academic_year), ''), p_term));
    v_active_fy TEXT;
    v_is_active_or_all_fy BOOLEAN;
    v_tx_active INT := 0;
BEGIN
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
    JOIN public.profiles p ON p.id = t.student_id
    WHERE (p_school_id IS NULL OR t.school_id = p_school_id)
      AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE
      AND (p_campus_id IS NULL OR t.campus_id = p_campus_id)
      AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy)
      AND (v_rtype IN ('ALL', 'INSTITUTION') OR (v_rtype = 'STAFF_ALL' AND t.recipient_type IN ('TEACHER', 'NON_TEACHING_STAFF')) OR t.recipient_type = v_rtype)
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
    FROM public.xp_transactions
    WHERE (p_school_id IS NULL OR school_id = p_school_id) AND approval_status = 'APPROVED' AND is_reversed = FALSE
      AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)
      AND created_at >= NOW() - INTERVAL '60 days' AND created_at < NOW() - INTERVAL '30 days';

    SELECT COALESCE(SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END), 0)::BIGINT INTO v_curr_xp
    FROM public.xp_transactions
    WHERE (p_school_id IS NULL OR school_id = p_school_id) AND approval_status = 'APPROVED' AND is_reversed = FALSE
      AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)
      AND created_at >= NOW() - INTERVAL '30 days';

    IF v_prev_xp > 0 THEN
        v_xp_growth_pct := ROUND(((v_curr_xp - v_prev_xp)::NUMERIC / v_prev_xp::NUMERIC) * 100.0, 1);
    END IF;

    SELECT jsonb_build_object(
        'total_competitions', (SELECT COUNT(*)::INT FROM public.xp_competitions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)),
        'active_competitions', (SELECT COUNT(*)::INT FROM public.xp_competitions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL AND status IN ('ACTIVE', 'REGISTRATION_OPEN') AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)),
        'active_goals', (SELECT COUNT(*)::INT FROM public.xp_goals WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL AND status_code NOT IN ('COMPLETED', 'CANCELLED') AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)),
        'achieved_goals', (SELECT COUNT(*)::INT FROM public.xp_goals WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL AND status_code = 'COMPLETED' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)),
        'at_risk_goals', (SELECT COUNT(*)::INT FROM public.xp_goals WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL AND status_code = 'AT_RISK' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)),
        'avg_goal_progress', COALESCE((SELECT ROUND(AVG(progress_pct), 1) FROM public.xp_goals WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)), 0),
        'achievements_unlocked', (SELECT COUNT(*)::INT FROM public.student_achievements WHERE (p_school_id IS NULL OR school_id = p_school_id) AND status = 'UNLOCKED' AND progress >= 100 AND v_is_active_or_all_fy),
        'rewards_issued', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND status_code IN ('APPROVED', 'DELIVERED') AND v_is_active_or_all_fy),
        'xp_converted_rewards', COALESCE((SELECT SUM(xp_cost_total) FROM public.xp_reward_redemptions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND status_code IN ('APPROVED', 'DELIVERED') AND v_is_active_or_all_fy), 0)::BIGINT
    ) INTO v_counts;

    IF v_is_active_or_all_fy THEN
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
    ELSE
        SELECT jsonb_build_object(
            'total_count', COUNT(*)::INT,
            'active_count', COUNT(*) FILTER (WHERE COALESCE(tx.fy_xp, 0) > 0)::INT,
            'total_xp', COALESCE(SUM(COALESCE(tx.fy_xp, 0)), 0)::BIGINT,
            'avg_xp', COALESCE(ROUND(AVG(COALESCE(tx.fy_xp, 0)), 0), 0)::INT
        ) INTO v_rec_students FROM public.profiles p
        LEFT JOIN (SELECT student_id, SUM(amount) FILTER (WHERE approval_status='APPROVED' AND is_reversed=FALSE AND amount>0 AND public.fn_xp_normalize_fy(academic_year)=v_fy) AS fy_xp FROM public.xp_transactions GROUP BY 1) tx ON tx.student_id = p.id
        WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role = 'student';

        SELECT jsonb_build_object(
            'total_count', COUNT(*)::INT,
            'active_count', COUNT(*) FILTER (WHERE COALESCE(tx.fy_xp, 0) > 0)::INT,
            'total_xp', COALESCE(SUM(COALESCE(tx.fy_xp, 0)), 0)::BIGINT,
            'avg_xp', COALESCE(ROUND(AVG(COALESCE(tx.fy_xp, 0)), 0), 0)::INT
        ) INTO v_rec_teachers FROM public.profiles p
        LEFT JOIN (SELECT student_id, SUM(amount) FILTER (WHERE approval_status='APPROVED' AND is_reversed=FALSE AND amount>0 AND public.fn_xp_normalize_fy(academic_year)=v_fy) AS fy_xp FROM public.xp_transactions GROUP BY 1) tx ON tx.student_id = p.id
        WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role IN ('teacher', 'department_head', 'principal');

        SELECT jsonb_build_object(
            'total_count', COUNT(*)::INT,
            'active_count', COUNT(*) FILTER (WHERE COALESCE(tx.fy_xp, 0) > 0)::INT,
            'total_xp', COALESCE(SUM(COALESCE(tx.fy_xp, 0)), 0)::BIGINT,
            'avg_xp', COALESCE(ROUND(AVG(COALESCE(tx.fy_xp, 0)), 0), 0)::INT
        ) INTO v_rec_staff FROM public.profiles p
        LEFT JOIN (SELECT student_id, SUM(amount) FILTER (WHERE approval_status='APPROVED' AND is_reversed=FALSE AND amount>0 AND public.fn_xp_normalize_fy(academic_year)=v_fy) AS fy_xp FROM public.xp_transactions GROUP BY 1) tx ON tx.student_id = p.id
        WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal');

        SELECT jsonb_build_object(
            'total_count', COUNT(DISTINCT s.id)::INT,
            'total_xp', COALESCE(SUM(COALESCE(t.amount, 0)), 0)::BIGINT,
            'avg_xp', CASE WHEN COUNT(DISTINCT s.id) > 0 THEN ROUND(COALESCE(SUM(COALESCE(t.amount, 0)), 0)::NUMERIC / COUNT(DISTINCT s.id)::NUMERIC, 0)::INT ELSE 0 END
        ) INTO v_rec_inst FROM public.schools s LEFT JOIN public.xp_transactions t ON t.school_id = s.id AND t.approval_status='APPROVED' AND t.is_reversed=FALSE AND t.amount>0 AND public.fn_xp_normalize_fy(t.academic_year)=v_fy;
    END IF;

    SELECT COALESCE(jsonb_agg(t_cat ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_category FROM (
        SELECT COALESCE(t.category_code, 'ACADEMIC') AS category, COALESCE(SUM(t.amount), 0)::BIGINT AS total_xp, COUNT(*)::INT AS tx_count
        FROM public.xp_transactions t
        WHERE (p_school_id IS NULL OR t.school_id = p_school_id) AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.amount > 0
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy)
        GROUP BY 1 ORDER BY 2 DESC LIMIT 8
    ) t_cat;

    IF v_is_active_or_all_fy THEN
        SELECT COALESCE(jsonb_agg(t_dep ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_department FROM (
            SELECT COALESCE(NULLIF(TRIM(p.department), ''), 'General') AS department, COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT AS total_xp, COUNT(*)::INT AS participants
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role NOT IN ('parent') GROUP BY 1 ORDER BY 2 DESC LIMIT 8
        ) t_dep;

        SELECT COALESCE(jsonb_agg(t_cls ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_class FROM (
            SELECT COALESCE(NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name, COALESCE(ROUND(AVG(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0), 0)::INT AS avg_xp, COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT AS total_xp, COUNT(*)::INT AS students
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role = 'student' GROUP BY 1 ORDER BY 3 DESC LIMIT 8
        ) t_cls;
    ELSE
        SELECT COALESCE(jsonb_agg(t_dep ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_department FROM (
            SELECT COALESCE(NULLIF(TRIM(p.department), ''), 'General') AS department, COALESCE(SUM(COALESCE(t.amount, 0)), 0)::BIGINT AS total_xp, COUNT(DISTINCT p.id)::INT AS participants
            FROM public.profiles p LEFT JOIN public.xp_transactions t ON t.student_id = p.id AND t.approval_status='APPROVED' AND t.is_reversed=FALSE AND t.amount>0 AND public.fn_xp_normalize_fy(t.academic_year)=v_fy
            WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role NOT IN ('parent') GROUP BY 1 ORDER BY 2 DESC LIMIT 8
        ) t_dep;

        SELECT COALESCE(jsonb_agg(t_cls ORDER BY total_xp DESC), '[]'::JSONB) INTO v_by_class FROM (
            SELECT COALESCE(NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name, COALESCE(ROUND(AVG(COALESCE(t.amount, 0)), 0), 0)::INT AS avg_xp, COALESCE(SUM(COALESCE(t.amount, 0)), 0)::BIGINT AS total_xp, COUNT(DISTINCT p.id)::INT AS students
            FROM public.profiles p LEFT JOIN public.xp_transactions t ON t.student_id = p.id AND t.approval_status='APPROVED' AND t.is_reversed=FALSE AND t.amount>0 AND public.fn_xp_normalize_fy(t.academic_year)=v_fy
            WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role = 'student' GROUP BY 1 ORDER BY 3 DESC LIMIT 8
        ) t_cls;
    END IF;

    SELECT COALESCE(jsonb_agg(t_mo ORDER BY dt ASC), '[]'::JSONB) INTO v_monthly_growth FROM (
        SELECT TO_CHAR(DATE_TRUNC('month', t.created_at), 'Mon YY') AS month_label, DATE_TRUNC('month', t.created_at) AS dt, COALESCE(SUM(t.amount), 0)::BIGINT AS total_xp
        FROM public.xp_transactions t
        WHERE (p_school_id IS NULL OR t.school_id = p_school_id) AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.amount > 0
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy)
        GROUP BY 1, 2 ORDER BY 2 ASC LIMIT 12
    ) t_mo;

    IF v_is_active_or_all_fy THEN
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
    ELSE
        SELECT COALESCE(jsonb_agg(ts), '[]'::JSONB) INTO v_top_students FROM (
            SELECT p.id::TEXT, p.full_name, p.class, p.avatar_url, COALESCE(SUM(t.amount), 0)::INT AS total_xp, COALESCE(w.current_level_name, 'Bronze') AS level_name
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id
            LEFT JOIN public.xp_transactions t ON t.student_id = p.id AND t.approval_status='APPROVED' AND t.is_reversed=FALSE AND t.amount>0 AND public.fn_xp_normalize_fy(t.academic_year)=v_fy
            WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role = 'student' GROUP BY p.id, w.current_level_name ORDER BY total_xp DESC, p.full_name ASC LIMIT 5
        ) ts;

        SELECT COALESCE(jsonb_agg(tt), '[]'::JSONB) INTO v_top_teachers FROM (
            SELECT p.id::TEXT, p.full_name, p.department, p.designation, p.avatar_url, COALESCE(SUM(t.amount), 0)::INT AS total_xp, COALESCE(w.current_level_name, 'Bronze') AS level_name
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id
            LEFT JOIN public.xp_transactions t ON t.student_id = p.id AND t.approval_status='APPROVED' AND t.is_reversed=FALSE AND t.amount>0 AND public.fn_xp_normalize_fy(t.academic_year)=v_fy
            WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role IN ('teacher', 'department_head', 'principal') GROUP BY p.id, w.current_level_name ORDER BY total_xp DESC, p.full_name ASC LIMIT 5
        ) tt;

        SELECT COALESCE(jsonb_agg(tf), '[]'::JSONB) INTO v_top_staff FROM (
            SELECT p.id::TEXT, p.full_name, p.role, p.department, p.designation, p.avatar_url, COALESCE(SUM(t.amount), 0)::INT AS total_xp, COALESCE(w.current_level_name, 'Bronze') AS level_name
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id
            LEFT JOIN public.xp_transactions t ON t.student_id = p.id AND t.approval_status='APPROVED' AND t.is_reversed=FALSE AND t.amount>0 AND public.fn_xp_normalize_fy(t.academic_year)=v_fy
            WHERE (p_school_id IS NULL OR p.school_id = p_school_id) AND p.role NOT IN ('student', 'parent', 'teacher', 'department_head', 'principal') GROUP BY p.id, w.current_level_name ORDER BY total_xp DESC, p.full_name ASC LIMIT 5
        ) tf;

        SELECT COALESCE(jsonb_agg(ti), '[]'::JSONB) INTO v_top_institutions FROM (
            SELECT s.id::TEXT, s.name, COALESCE(s.board, 'School') AS institution_type, COUNT(DISTINCT t.student_id)::INT AS participant_count, COALESCE(SUM(t.amount), 0)::BIGINT AS total_xp,
                   COALESCE(SUM(t.amount), 0)::NUMERIC AS normalized_score
            FROM public.schools s LEFT JOIN public.xp_transactions t ON t.school_id = s.id AND t.approval_status='APPROVED' AND t.is_reversed=FALSE AND t.amount>0 AND public.fn_xp_normalize_fy(t.academic_year)=v_fy
            GROUP BY s.id, s.name, s.board ORDER BY normalized_score DESC, total_xp DESC LIMIT 5
        ) ti;
    END IF;

    SELECT COALESCE(jsonb_agg(ac), '[]'::JSONB) INTO v_active_competitions FROM (
        SELECT c.id::TEXT, c.title, c.category_code, c.recipient_type_code, c.start_at, c.end_at, c.max_xp, c.status, c.icon,
               COUNT(cp.id)::INT AS participants_count, COALESCE(ROUND(AVG(cp.progress_pct), 0), 0)::INT AS completion_pct
        FROM public.xp_competitions c LEFT JOIN public.xp_competition_participants cp ON cp.competition_id = c.id AND cp.status <> 'LEFT'
        WHERE (p_school_id IS NULL OR c.school_id = p_school_id) AND c.deleted_at IS NULL AND c.status IN ('ACTIVE', 'REGISTRATION_OPEN')
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(c.academic_year) = v_fy)
        GROUP BY c.id ORDER BY c.is_featured DESC, c.created_at DESC LIMIT 6
    ) ac;

    SELECT COALESCE(jsonb_agg(rg), '[]'::JSONB) INTO v_recent_goals FROM (
        SELECT g.id::TEXT, g.title, g.icon, g.category_code, g.progress_pct, g.status_code, g.xp_reward
        FROM public.xp_goals g WHERE (p_school_id IS NULL OR g.school_id = p_school_id) AND g.deleted_at IS NULL
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(g.academic_year) = v_fy)
        ORDER BY g.is_featured DESC, g.created_at DESC LIMIT 5
    ) rg;

    SELECT COALESCE(jsonb_agg(ra), '[]'::JSONB) INTO v_recent_activity FROM (
        SELECT t.id::TEXT, t.student_id::TEXT AS recipient_id, p.full_name AS recipient_name, p.role AS recipient_role,
               t.amount, t.source_type, t.category_code, t.description, t.approval_status, t.created_at
        FROM public.xp_transactions t JOIN public.profiles p ON p.id = t.student_id
        WHERE (p_school_id IS NULL OR t.school_id = p_school_id)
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

-- 5. Leaderboard Procedure with Financial Year filtering
DROP FUNCTION IF EXISTS public.fn_xp_get_leaderboard(uuid, uuid, text, text, uuid, text, text, text, text, text, text, text, text, text, integer, integer, text, text);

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
    p_page_size INT DEFAULT 10,
    p_sort_by TEXT DEFAULT 'rank',
    p_sort_order TEXT DEFAULT 'ASC',
    p_financial_year TEXT DEFAULT NULL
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
    v_items JSONB := '[]'::JSONB;
    v_total INT := 0;
BEGIN
    SELECT public_student_ranking, show_full_names_public, leaderboard_enabled, academic_year
    INTO v_settings FROM public.xp_module_settings WHERE school_id = p_school_id;

    v_active_fy := COALESCE(public.fn_xp_normalize_fy(v_settings.academic_year), '2026-27');
    v_is_active_or_all_fy := (v_fy IS NULL OR v_fy = v_active_fy);

    IF v_settings.leaderboard_enabled IS FALSE AND v_user_role NOT IN ('super_admin', 'superadmin', 'admin', 'school_admin', 'director', 'principal') THEN
        RAISE EXCEPTION 'Leaderboards are currently disabled by administrator.';
    END IF;

    IF v_rtype = 'INSTITUTION' THEN
        SELECT COUNT(*)::INT INTO v_total FROM public.schools WHERE (v_search IS NULL OR name ILIKE '%' || v_search || '%');
        SELECT COALESCE(jsonb_agg(row_data ORDER BY rn ASC), '[]'::JSONB) INTO v_items
        FROM (
            WITH inst_agg AS (
                SELECT s.id::TEXT AS id, s.name, COALESCE(s.board, 'School') AS institution_type, COALESCE(s.address, 'Main Campus') AS region, s.logo_url,
                       COUNT(p.id) FILTER (WHERE p.role = 'student')::INT AS student_count,
                       COUNT(p.id) FILTER (WHERE p.role NOT IN ('student', 'parent'))::INT AS staff_count,
                       COUNT(p.id) FILTER (WHERE p.role NOT IN ('parent'))::INT AS total_users,
                       CASE WHEN v_is_active_or_all_fy THEN COUNT(p.id) FILTER (WHERE p.role NOT IN ('parent') AND COALESCE(w.lifetime_xp, p.xp_points, 0) > 0)::INT
                            ELSE (SELECT COUNT(DISTINCT t.student_id)::INT FROM public.xp_transactions t WHERE t.school_id = s.id AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.amount > 0 AND public.fn_xp_normalize_fy(t.academic_year) = v_fy) END AS active_users,
                       CASE WHEN v_is_active_or_all_fy THEN COALESCE(SUM(COALESCE(w.lifetime_xp, p.xp_points, 0)), 0)::BIGINT
                            ELSE COALESCE((SELECT SUM(t.amount)::BIGINT FROM public.xp_transactions t WHERE t.school_id = s.id AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.amount > 0 AND public.fn_xp_normalize_fy(t.academic_year) = v_fy), 0)::BIGINT END AS total_xp,
                       (SELECT COUNT(*)::INT FROM public.student_achievements sa WHERE sa.school_id = s.id AND sa.status = 'UNLOCKED' AND v_is_active_or_all_fy) AS achievements_count,
                       (SELECT COUNT(*)::INT FROM public.xp_goals g WHERE g.school_id = s.id AND g.deleted_at IS NULL AND g.status_code = 'COMPLETED' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(g.academic_year) = v_fy)) AS goals_achieved,
                       (SELECT COUNT(*)::INT FROM public.xp_competitions c WHERE c.school_id = s.id AND c.deleted_at IS NULL AND c.status = 'COMPLETED' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(c.academic_year) = v_fy)) AS competitions_completed,
                       (SELECT COALESCE(SUM(t.amount), 0)::BIGINT FROM public.xp_transactions t WHERE t.school_id = s.id AND t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.created_at >= NOW() - INTERVAL '30 days' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy)) AS gain_30d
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
                SELECT *, DENSE_RANK() OVER (ORDER BY normalized_score DESC, total_xp DESC)::INT AS rank FROM scored
            ),
            ordered AS (
                SELECT *,
                       ROW_NUMBER() OVER (
                           ORDER BY
                               CASE WHEN v_sort_by = 'name' AND v_sort_dir = 'ASC' THEN LOWER(name) END ASC NULLS LAST,
                               CASE WHEN v_sort_by = 'name' AND v_sort_dir = 'DESC' THEN LOWER(name) END DESC NULLS LAST,
                               CASE WHEN v_sort_by = 'type' AND v_sort_dir = 'ASC' THEN LOWER(institution_type) END ASC NULLS LAST,
                               CASE WHEN v_sort_by = 'type' AND v_sort_dir = 'DESC' THEN LOWER(institution_type) END DESC NULLS LAST,
                               CASE WHEN v_sort_by = 'students' AND v_sort_dir = 'ASC' THEN student_count END ASC NULLS LAST,
                               CASE WHEN v_sort_by = 'students' AND v_sort_dir = 'DESC' THEN student_count END DESC NULLS LAST,
                               CASE WHEN v_sort_by = 'participation' AND v_sort_dir = 'ASC' THEN participation_rate END ASC NULLS LAST,
                               CASE WHEN v_sort_by = 'participation' AND v_sort_dir = 'DESC' THEN participation_rate END DESC NULLS LAST,
                               CASE WHEN v_sort_by = 'normalized_score' AND v_sort_dir = 'ASC' THEN normalized_score END ASC NULLS LAST,
                               CASE WHEN v_sort_by = 'normalized_score' AND v_sort_dir = 'DESC' THEN normalized_score END DESC NULLS LAST,
                               CASE WHEN v_sort_by = 'total_xp' AND v_sort_dir = 'ASC' THEN total_xp END ASC NULLS LAST,
                               CASE WHEN v_sort_by = 'total_xp' AND v_sort_dir = 'DESC' THEN total_xp END DESC NULLS LAST,
                               CASE WHEN v_sort_by = 'rank' AND v_sort_dir = 'DESC' THEN rank END DESC NULLS LAST,
                               rank ASC, LOWER(name) ASC
                       )::INT AS rn
                FROM ranked
            )
            SELECT to_jsonb(ordered.*) - 'rn' AS row_data, rn
            FROM ordered ORDER BY rn ASC LIMIT v_page_size OFFSET v_offset
        ) q;

        RETURN jsonb_build_object('recipient_type', 'INSTITUTION', 'items', v_items, 'total_records', v_total, 'page', v_page, 'page_size', v_page_size);
    END IF;

    IF v_rtype = 'STUDENT' AND v_user_role = 'student' AND v_settings.public_student_ranking IS FALSE THEN
        v_search := p_user_id::TEXT;
    END IF;
    v_hide_names := (v_rtype = 'STUDENT' AND v_user_role = 'student' AND v_settings.show_full_names_public IS FALSE);
    IF v_cat_code IN ('ALL', 'OVERALL', 'OVERALL_XP') THEN v_cat_code := NULL; END IF;
    v_use_period := (v_cat_code IS NOT NULL OR UPPER(COALESCE(p_period, '')) IN ('LAST_7_DAYS', 'THIS_MONTH', 'PREVIOUS_TERM') OR NOT v_is_active_or_all_fy);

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
      AND (v_search IS NULL OR (p.full_name ILIKE '%' || v_search || '%' OR p.admission_number ILIKE '%' || v_search || '%' OR p.employee_id ILIKE '%' || v_search || '%' OR p.department ILIKE '%' || v_search || '%' OR p.class ILIKE '%' || v_search || '%' OR p.id::TEXT = v_search));

    SELECT COALESCE(jsonb_agg(to_jsonb(f.*) - 'rn' ORDER BY f.rn ASC), '[]'::JSONB) INTO v_items
    FROM (
        WITH tx_agg AS (
            SELECT t.student_id AS recipient_id,
                   COALESCE(SUM(t.amount) FILTER (
                       WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE
                         AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy)
                         AND (v_cat_code IS NULL OR t.category_code = v_cat_code)
                         AND (
                             UPPER(COALESCE(p_period, '')) NOT IN ('LAST_7_DAYS', 'THIS_MONTH', 'PREVIOUS_TERM')
                             OR (UPPER(p_period) = 'LAST_7_DAYS' AND t.created_at >= NOW() - INTERVAL '7 days')
                             OR (UPPER(p_period) = 'THIS_MONTH' AND t.created_at >= DATE_TRUNC('month', NOW()))
                             OR (UPPER(p_period) = 'PREVIOUS_TERM' AND t.created_at >= NOW() - INTERVAL '180 days' AND t.created_at < NOW() - INTERVAL '90 days')
                         )
                   ), 0)::INT AS period_xp,
                   COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy) AND t.created_at >= NOW() - INTERVAL '7 days'), 0)::INT AS xp_7d,
                   COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy) AND t.category_code IN ('EXAMS_TESTS', 'TEACHING_EXCELLENCE', 'SERVICE_QUALITY', 'ACADEMIC')), 0)::INT AS cat1_xp,
                   COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy) AND t.category_code IN ('ASSIGNMENTS', 'MENTORSHIP', 'PROF_DEVELOPMENT')), 0)::INT AS cat2_xp,
                   COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy) AND t.category_code IN ('ATTENDANCE', 'PARTICIPATION', 'DIGITAL_INNOVATION')), 0)::INT AS cat3_xp,
                   COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy) AND t.category_code IN ('COMPETITIONS', 'GOALS_OKRS', 'COLLABORATION')), 0)::INT AS cat4_xp
            FROM public.xp_transactions t
            WHERE (p_school_id IS NULL OR t.school_id = p_school_id)
            GROUP BY t.student_id
        ),
        ach_agg AS (SELECT student_id, COUNT(*)::INT AS achievements_count FROM public.student_achievements WHERE status = 'UNLOCKED' AND progress >= 100 GROUP BY student_id),
        rew_agg AS (SELECT recipient_id, COUNT(*)::INT AS rewards_count FROM public.xp_reward_redemptions WHERE status_code IN ('APPROVED', 'DELIVERED') GROUP BY recipient_id),
        comp_agg AS (SELECT cp.participant_id, COUNT(*)::INT AS competitions_count FROM public.xp_competition_participants cp JOIN public.xp_competitions c ON c.id = cp.competition_id WHERE cp.status <> 'LEFT' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(c.academic_year) = v_fy) GROUP BY cp.participant_id),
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
              AND (v_search IS NULL OR (p.full_name ILIKE '%' || v_search || '%' OR p.admission_number ILIKE '%' || v_search || '%' OR p.employee_id ILIKE '%' || v_search || '%' OR p.department ILIKE '%' || v_search || '%' OR p.class ILIKE '%' || v_search || '%' OR p.id::TEXT = v_search))
        ),
        ranked AS (
            SELECT *,
                   DENSE_RANK() OVER (
                       ORDER BY
                           CASE WHEN p_sort_mode = 'improvers' THEN xp_7d WHEN p_sort_mode = 'consistent' THEN learning_streak ELSE total_xp END DESC,
                           total_xp DESC, learning_streak DESC, full_name ASC
                   )::INT AS rank
            FROM base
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
                   )::INT AS rn
            FROM ranked
        )
        SELECT * FROM ordered ORDER BY rn ASC LIMIT v_page_size OFFSET v_offset
    ) f;

    RETURN jsonb_build_object('recipient_type', v_rtype, 'items', v_items, 'total_records', v_total, 'page', v_page, 'page_size', v_page_size);
END;
$$;

-- 6. Competitions List & Upsert with Financial Year filtering
DROP FUNCTION IF EXISTS public.fn_xp_list_competitions(uuid, uuid, text, text, text, text, text, boolean, integer, integer, text, text);

CREATE OR REPLACE FUNCTION public.fn_xp_list_competitions(
    p_school_id UUID,
    p_user_id UUID,
    p_recipient_type TEXT DEFAULT 'ALL',
    p_status TEXT DEFAULT 'ALL',
    p_category_code TEXT DEFAULT NULL,
    p_competition_type TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_my_only BOOLEAN DEFAULT FALSE,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20,
    p_sort_by TEXT DEFAULT 'featured',
    p_sort_order TEXT DEFAULT 'DESC',
    p_financial_year TEXT DEFAULT NULL
)
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_rtype TEXT := UPPER(COALESCE(p_recipient_type, 'ALL'));
    v_st TEXT := UPPER(COALESCE(p_status, 'ALL'));
    v_search TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_page_size INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 20)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_sort_by TEXT := LOWER(COALESCE(NULLIF(TRIM(p_sort_by), ''), 'featured'));
    v_sort_dir TEXT := CASE WHEN UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_fy TEXT := public.fn_xp_normalize_fy(p_financial_year);
    v_items JSONB := '[]'::JSONB;
    v_stats JSONB;
    v_total INT := 0;
BEGIN
    SELECT COUNT(*)::INT INTO v_total FROM public.xp_competitions c
    WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
      AND (v_fy IS NULL OR public.fn_xp_normalize_fy(c.academic_year) = v_fy)
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND c.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR c.recipient_type_code = v_rtype)
      AND (v_st = 'ALL' OR (v_st = 'ACTIVE' AND c.status IN ('ACTIVE', 'REGISTRATION_OPEN')) OR c.status = v_st)
      AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR c.category_code = UPPER(p_category_code))
      AND (p_competition_type IS NULL OR UPPER(p_competition_type) = 'ALL' OR c.competition_type_code = UPPER(p_competition_type))
      AND (v_search IS NULL OR (c.title ILIKE '%' || v_search || '%' OR c.description ILIKE '%' || v_search || '%'))
      AND (NOT p_my_only OR EXISTS (SELECT 1 FROM public.xp_competition_participants myp WHERE myp.competition_id = c.id AND myp.participant_id = p_user_id AND myp.status <> 'LEFT'));

    SELECT COALESCE(jsonb_agg(row_data ORDER BY rn ASC), '[]'::JSONB) INTO v_items FROM (
        WITH base AS (
            SELECT c.*,
                   (SELECT COUNT(*)::INT FROM public.xp_competition_participants cp WHERE cp.competition_id = c.id AND cp.status <> 'LEFT') AS participants_count,
                   COALESCE((SELECT ROUND(AVG(cp.progress_pct), 0)::INT FROM public.xp_competition_participants cp WHERE cp.competition_id = c.id AND cp.status <> 'LEFT'), 0) AS avg_progress,
                   EXISTS (SELECT 1 FROM public.xp_competition_participants cp2 WHERE cp2.competition_id = c.id AND cp2.participant_id = p_user_id AND cp2.status <> 'LEFT') AS is_joined
            FROM public.xp_competitions c
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (v_fy IS NULL OR public.fn_xp_normalize_fy(c.academic_year) = v_fy)
              AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND c.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR c.recipient_type_code = v_rtype)
              AND (v_st = 'ALL' OR (v_st = 'ACTIVE' AND c.status IN ('ACTIVE', 'REGISTRATION_OPEN')) OR c.status = v_st)
              AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR c.category_code = UPPER(p_category_code))
              AND (p_competition_type IS NULL OR UPPER(p_competition_type) = 'ALL' OR c.competition_type_code = UPPER(p_competition_type))
              AND (v_search IS NULL OR (c.title ILIKE '%' || v_search || '%' OR c.description ILIKE '%' || v_search || '%'))
              AND (NOT p_my_only OR EXISTS (SELECT 1 FROM public.xp_competition_participants myp WHERE myp.competition_id = c.id AND myp.participant_id = p_user_id AND myp.status <> 'LEFT'))
        ),
        ordered AS (
            SELECT *,
                   ROW_NUMBER() OVER (
                       ORDER BY
                           CASE WHEN v_sort_by = 'title' AND v_sort_dir = 'ASC' THEN LOWER(title) END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'title' AND v_sort_dir = 'DESC' THEN LOWER(title) END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'max_xp' AND v_sort_dir = 'ASC' THEN max_xp END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'max_xp' AND v_sort_dir = 'DESC' THEN max_xp END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'participants' AND v_sort_dir = 'ASC' THEN participants_count END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'participants' AND v_sort_dir = 'DESC' THEN participants_count END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'progress' AND v_sort_dir = 'ASC' THEN avg_progress END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'progress' AND v_sort_dir = 'DESC' THEN avg_progress END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'status' AND v_sort_dir = 'ASC' THEN LOWER(status) END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'status' AND v_sort_dir = 'DESC' THEN LOWER(status) END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'created_at' AND v_sort_dir = 'ASC' THEN created_at END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'created_at' AND v_sort_dir = 'DESC' THEN created_at END DESC NULLS LAST,
                           is_featured DESC, created_at DESC
                   )::INT AS rn
            FROM base
        )
        SELECT jsonb_build_object(
            'id', id::TEXT, 'school_id', school_id::TEXT, 'campus_id', campus_id::TEXT,
            'title', title, 'description', description, 'icon', icon,
            'category_code', category_code, 'competition_type_code', competition_type_code,
            'recipient_type_code', recipient_type_code, 'visibility', visibility,
            'academic_year', academic_year,
            'rules_text', rules_text, 'start_at', start_at, 'end_at', end_at,
            'scoring_config', scoring_config, 'max_xp', max_xp, 'participation_mode', participation_mode,
            'evidence_config', evidence_config, 'reward_config', reward_config,
            'status', status, 'is_featured', is_featured, 'created_at', created_at,
            'participants_count', participants_count, 'avg_progress', avg_progress, 'is_joined', is_joined
        ) AS row_data, rn
        FROM ordered ORDER BY rn ASC LIMIT v_page_size OFFSET v_offset
    ) sub;

    SELECT jsonb_build_object(
        'active_count', COUNT(*) FILTER (WHERE c.status IN ('ACTIVE', 'REGISTRATION_OPEN'))::INT,
        'upcoming_count', COUNT(*) FILTER (WHERE c.status = 'UPCOMING')::INT,
        'completed_count', COUNT(*) FILTER (WHERE c.status = 'COMPLETED')::INT,
        'draft_count', COUNT(*) FILTER (WHERE c.status = 'DRAFT')::INT,
        'total_xp_pool', COALESCE(SUM(c.max_xp), 0)::BIGINT,
        'total_participants', (SELECT COUNT(*)::INT FROM public.xp_competition_participants cp JOIN public.xp_competitions c2 ON c2.id = cp.competition_id WHERE c2.school_id = p_school_id AND c2.deleted_at IS NULL AND (v_fy IS NULL OR public.fn_xp_normalize_fy(c2.academic_year) = v_fy) AND cp.status <> 'LEFT')
    ) INTO v_stats
    FROM public.xp_competitions c WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
      AND (v_fy IS NULL OR public.fn_xp_normalize_fy(c.academic_year) = v_fy)
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND c.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR c.recipient_type_code = v_rtype);

    RETURN jsonb_build_object('items', v_items, 'stats', v_stats, 'total_records', v_total, 'page', v_page, 'page_size', v_page_size);
END;
$$;

-- 7. Goals List & Upsert with Financial Year filtering
DROP FUNCTION IF EXISTS public.fn_xp_list_goals(uuid, text, text, text, text, integer, integer, text, text);

CREATE OR REPLACE FUNCTION public.fn_xp_list_goals(
    p_school_id UUID,
    p_recipient_type TEXT DEFAULT 'ALL',
    p_status_code TEXT DEFAULT 'ALL',
    p_category_code TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20,
    p_sort_by TEXT DEFAULT 'featured',
    p_sort_order TEXT DEFAULT 'DESC',
    p_financial_year TEXT DEFAULT NULL
)
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_rtype TEXT := UPPER(COALESCE(p_recipient_type, 'ALL'));
    v_st TEXT := UPPER(COALESCE(p_status_code, 'ALL'));
    v_search TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_page_size INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 20)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_sort_by TEXT := LOWER(COALESCE(NULLIF(TRIM(p_sort_by), ''), 'featured'));
    v_sort_dir TEXT := CASE WHEN UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_fy TEXT := public.fn_xp_normalize_fy(p_financial_year);
    v_items JSONB := '[]'::JSONB;
    v_stats JSONB;
    v_total INT := 0;
BEGIN
    SELECT COUNT(*)::INT INTO v_total FROM public.xp_goals g WHERE g.school_id = p_school_id AND g.deleted_at IS NULL
      AND (v_fy IS NULL OR public.fn_xp_normalize_fy(g.academic_year) = v_fy)
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND g.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR g.recipient_type_code = v_rtype)
      AND (v_st = 'ALL' OR g.status_code = v_st)
      AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR g.category_code = UPPER(p_category_code))
      AND (v_search IS NULL OR (g.title ILIKE '%' || v_search || '%' OR g.description ILIKE '%' || v_search || '%'));

    SELECT COALESCE(jsonb_agg(row_data ORDER BY rn ASC), '[]'::JSONB) INTO v_items FROM (
        WITH base AS (
            SELECT g.*, COALESCE(ow.full_name, 'Admin') AS owner_name, COALESCE(rv.full_name, 'Reviewer') AS reviewer_name
            FROM public.xp_goals g
            LEFT JOIN public.profiles ow ON ow.id = g.owner_id
            LEFT JOIN public.profiles rv ON rv.id = g.reviewer_id
            WHERE g.school_id = p_school_id AND g.deleted_at IS NULL
              AND (v_fy IS NULL OR public.fn_xp_normalize_fy(g.academic_year) = v_fy)
              AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND g.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR g.recipient_type_code = v_rtype)
              AND (v_st = 'ALL' OR g.status_code = v_st)
              AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR g.category_code = UPPER(p_category_code))
              AND (v_search IS NULL OR (g.title ILIKE '%' || v_search || '%' OR g.description ILIKE '%' || v_search || '%'))
        ),
        ordered AS (
            SELECT *,
                   ROW_NUMBER() OVER (
                       ORDER BY
                           CASE WHEN v_sort_by = 'title' AND v_sort_dir = 'ASC' THEN LOWER(title) END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'title' AND v_sort_dir = 'DESC' THEN LOWER(title) END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'progress' AND v_sort_dir = 'ASC' THEN progress_pct END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'progress' AND v_sort_dir = 'DESC' THEN progress_pct END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'xp_reward' AND v_sort_dir = 'ASC' THEN xp_reward END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'xp_reward' AND v_sort_dir = 'DESC' THEN xp_reward END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'end_date' AND v_sort_dir = 'ASC' THEN end_date END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'end_date' AND v_sort_dir = 'DESC' THEN end_date END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'status' AND v_sort_dir = 'ASC' THEN LOWER(status_code) END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'status' AND v_sort_dir = 'DESC' THEN LOWER(status_code) END DESC NULLS LAST,
                           is_featured DESC, created_at DESC
                   )::INT AS rn
            FROM base
        )
        SELECT jsonb_build_object(
            'id', id::TEXT, 'title', title, 'description', description, 'icon', icon,
            'category_code', category_code, 'recipient_type_code', recipient_type_code,
            'academic_year', academic_year,
            'start_date', start_date, 'end_date', end_date, 'baseline_value', baseline_value, 'target_value', target_value,
            'current_value', current_value, 'measurement_unit', measurement_unit, 'progress_pct', progress_pct,
            'xp_reward', xp_reward, 'evidence_required', evidence_required, 'approval_required', approval_required,
            'status_code', status_code, 'is_featured', is_featured, 'owner_id', owner_id::TEXT,
            'owner_name', owner_name, 'reviewer_name', reviewer_name,
            'assignees_count', (SELECT COUNT(*)::INT FROM public.xp_goal_assignments ga WHERE ga.goal_id = id),
            'key_results', COALESCE((SELECT jsonb_agg(to_jsonb(kr.*) ORDER BY kr.sort_order ASC) FROM public.xp_goal_key_results kr WHERE kr.goal_id = id), '[]'::JSONB)
        ) AS row_data, rn
        FROM ordered ORDER BY rn ASC LIMIT v_page_size OFFSET v_offset
    ) sub;

    SELECT jsonb_build_object(
        'total_goals', COUNT(*)::INT,
        'active_okrs', COUNT(*) FILTER (WHERE status_code NOT IN ('COMPLETED', 'CANCELLED'))::INT,
        'achieved_goals', COUNT(*) FILTER (WHERE status_code = 'COMPLETED')::INT,
        'at_risk_goals', COUNT(*) FILTER (WHERE status_code = 'AT_RISK')::INT,
        'overdue_goals', COUNT(*) FILTER (WHERE status_code = 'OVERDUE' OR (end_date < CURRENT_DATE AND status_code NOT IN ('COMPLETED', 'CANCELLED')))::INT,
        'avg_progress', COALESCE(ROUND(AVG(progress_pct), 0), 0)::INT,
        'total_xp_pool', COALESCE(SUM(xp_reward), 0)::BIGINT
    ) INTO v_stats FROM public.xp_goals WHERE school_id = p_school_id AND deleted_at IS NULL
      AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR recipient_type_code = v_rtype);

    RETURN jsonb_build_object('items', v_items, 'stats', v_stats, 'total_records', v_total, 'page', v_page, 'page_size', v_page_size);
END;
$$;

-- Ensure goal upsert normalizes & updates academic_year cleanly from FINANCIAL_YEAR
CREATE OR REPLACE FUNCTION public.fn_xp_upsert_goal(
    p_school_id UUID, p_user_id UUID, p_id UUID DEFAULT NULL, p_payload JSONB DEFAULT '{}'::JSONB
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_goal RECORD;
    v_kr JSONB;
    v_idx INT := 0;
    v_aid TEXT;
    v_fy TEXT := COALESCE(public.fn_xp_normalize_fy(p_payload ->> 'academic_year'), '2026-27');
    v_base NUMERIC; v_tgt NUMERIC; v_curr NUMERIC; v_pct NUMERIC;
BEGIN
    IF p_id IS NOT NULL THEN
        UPDATE public.xp_goals SET
            title = COALESCE(NULLIF(p_payload ->> 'title', ''), title),
            description = COALESCE(p_payload ->> 'description', description),
            icon = COALESCE(NULLIF(p_payload ->> 'icon', ''), icon),
            category_code = COALESCE(NULLIF(p_payload ->> 'category_code', ''), category_code),
            recipient_type_code = COALESCE(NULLIF(p_payload ->> 'recipient_type_code', ''), recipient_type_code),
            academic_year = COALESCE(public.fn_xp_normalize_fy(p_payload ->> 'academic_year'), academic_year),
            start_date = COALESCE(NULLIF(p_payload ->> 'start_date', '')::DATE, start_date),
            end_date = COALESCE(NULLIF(p_payload ->> 'end_date', '')::DATE, end_date),
            target_value = COALESCE((p_payload ->> 'target_value')::NUMERIC, target_value),
            measurement_unit = COALESCE(NULLIF(p_payload ->> 'measurement_unit', ''), measurement_unit),
            xp_reward = COALESCE((p_payload ->> 'xp_reward')::INT, xp_reward),
            evidence_required = COALESCE((p_payload ->> 'evidence_required')::BOOLEAN, evidence_required),
            approval_required = COALESCE((p_payload ->> 'approval_required')::BOOLEAN, approval_required),
            status_code = COALESCE(NULLIF(p_payload ->> 'status_code', ''), status_code),
            is_featured = COALESCE((p_payload ->> 'is_featured')::BOOLEAN, is_featured),
            updated_by = p_user_id, updated_at = NOW()
        WHERE id = p_id AND school_id = p_school_id AND deleted_at IS NULL RETURNING * INTO v_goal;
        IF v_goal.id IS NULL THEN RETURN NULL; END IF;
        RETURN to_jsonb(v_goal);
    END IF;

    INSERT INTO public.xp_goals (
        school_id, campus_id, title, description, icon, category_code, recipient_type_code,
        academic_year, owner_id, reviewer_id, start_date, end_date, priority_code,
        baseline_value, target_value, measurement_unit, update_frequency, xp_reward,
        bonus_conditions, evidence_required, approval_required, visibility, status_code, is_featured, target_scope_config, created_by
    ) VALUES (
        p_school_id, NULLIF(p_payload ->> 'campus_id', '')::UUID, p_payload ->> 'title', COALESCE(p_payload ->> 'description', ''),
        COALESCE(NULLIF(p_payload ->> 'icon', ''), '🎯'), COALESCE(NULLIF(p_payload ->> 'category_code', ''), 'ACADEMIC_EXCELLENCE'),
        COALESCE(NULLIF(p_payload ->> 'recipient_type_code', ''), 'STUDENT'), v_fy,
        NULLIF(p_payload ->> 'owner_id', '')::UUID, NULLIF(p_payload ->> 'reviewer_id', '')::UUID,
        COALESCE(NULLIF(p_payload ->> 'start_date', '')::DATE, CURRENT_DATE), COALESCE(NULLIF(p_payload ->> 'end_date', '')::DATE, CURRENT_DATE + INTERVAL '90 days'),
        COALESCE(NULLIF(p_payload ->> 'priority_code', ''), 'MEDIUM'),
        COALESCE((p_payload ->> 'baseline_value')::NUMERIC, 0), COALESCE((p_payload ->> 'target_value')::NUMERIC, 100),
        COALESCE(NULLIF(p_payload ->> 'measurement_unit', ''), '%'), COALESCE(NULLIF(p_payload ->> 'update_frequency', ''), 'WEEKLY'),
        COALESCE((p_payload ->> 'xp_reward')::INT, 300), COALESCE(p_payload -> 'bonus_conditions', '{}'::JSONB),
        COALESCE((p_payload ->> 'evidence_required')::BOOLEAN, FALSE), COALESCE((p_payload ->> 'approval_required')::BOOLEAN, FALSE),
        COALESCE(NULLIF(p_payload ->> 'visibility', ''), 'PUBLIC'), COALESCE(NULLIF(p_payload ->> 'status_code', ''), 'ON_TRACK'),
        COALESCE((p_payload ->> 'is_featured')::BOOLEAN, FALSE), COALESCE(p_payload -> 'target_scope_config', '{}'::JSONB), p_user_id
    ) RETURNING * INTO v_goal;

    IF p_payload ? 'key_results' AND jsonb_typeof(p_payload -> 'key_results') = 'array' THEN
        FOR v_kr IN SELECT * FROM jsonb_array_elements(p_payload -> 'key_results') LOOP
            v_idx := v_idx + 1;
            v_base := COALESCE((v_kr ->> 'baseline_value')::NUMERIC, 0);
            v_tgt := COALESCE((v_kr ->> 'target_value')::NUMERIC, 100);
            v_curr := COALESCE((v_kr ->> 'current_value')::NUMERIC, 0);
            v_pct := GREATEST(0, LEAST(100, ROUND(((v_curr - v_base) / NULLIF(v_tgt - v_base, 0)) * 100.0, 1)));
            INSERT INTO public.xp_goal_key_results (goal_id, school_id, title, metric_source, erp_filter, baseline_value, target_value, current_value, unit, weight, progress_pct, sort_order)
            VALUES (v_goal.id, p_school_id, v_kr ->> 'title', COALESCE(NULLIF(v_kr ->> 'metric_source', ''), 'MANUAL'), COALESCE(v_kr -> 'erp_filter', '{}'::JSONB), v_base, v_tgt, v_curr, COALESCE(NULLIF(v_kr ->> 'unit', ''), NULLIF(v_kr ->> 'measurement_unit', ''), '%'), COALESCE((v_kr ->> 'weight')::NUMERIC, 1), COALESCE(v_pct, 0), v_idx);
        END LOOP;
    END IF;

    IF p_payload ? 'assignee_ids' AND jsonb_typeof(p_payload -> 'assignee_ids') = 'array' THEN
        FOR v_aid IN SELECT jsonb_array_elements_text(p_payload -> 'assignee_ids') LOOP
            INSERT INTO public.xp_goal_assignments (goal_id, school_id, assignee_id, assignee_type_code) VALUES (v_goal.id, p_school_id, v_aid::UUID, v_goal.recipient_type_code) ON CONFLICT DO NOTHING;
        END LOOP;
    END IF;
    RETURN to_jsonb(v_goal);
END;
$$;

-- 8. Analytics Summary with Financial Year filtering
DROP FUNCTION IF EXISTS public.fn_xp_get_analytics_summary(uuid, text);

CREATE OR REPLACE FUNCTION public.fn_xp_get_analytics_summary(
    p_school_id UUID,
    p_recipient_type TEXT DEFAULT 'ALL',
    p_financial_year TEXT DEFAULT NULL
)
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_xp_normalize_fy(p_financial_year);
    v_trends JSONB; v_lvl JSONB; v_goals JSONB; v_comps JSONB; v_rew JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(t ORDER BY dt ASC), '[]'::JSONB) INTO v_trends FROM (
        SELECT TO_CHAR(DATE_TRUNC('month', created_at), 'Mon YY') AS label, DATE_TRUNC('month', created_at) AS dt,
               COALESCE(SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END), 0)::BIGINT AS xp_issued,
               COALESCE(SUM(CASE WHEN amount < 0 THEN ABS(amount) ELSE 0 END), 0)::BIGINT AS xp_reversed
        FROM public.xp_transactions
        WHERE (p_school_id IS NULL OR school_id = p_school_id) AND approval_status = 'APPROVED'
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)
        GROUP BY 1, 2 ORDER BY 2 ASC LIMIT 12
    ) t;
    SELECT COALESCE(jsonb_agg(l), '[]'::JSONB) INTO v_lvl FROM (
        SELECT COALESCE(current_level_name, 'Bronze') AS level_name, COUNT(*)::INT AS cnt
        FROM public.recipient_xp_wallets WHERE (p_school_id IS NULL OR school_id = p_school_id) GROUP BY 1 ORDER BY cnt DESC
    ) l;
    SELECT COALESCE(jsonb_agg(g), '[]'::JSONB) INTO v_goals FROM (
        SELECT status_code, COUNT(*)::INT AS cnt, COALESCE(ROUND(AVG(progress_pct), 1), 0) AS avg_pct
        FROM public.xp_goals WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)
        GROUP BY status_code
    ) g;
    SELECT COALESCE(jsonb_agg(c), '[]'::JSONB) INTO v_comps FROM (
        SELECT category_code, COUNT(*)::INT AS cnt, COALESCE(SUM(max_xp), 0)::BIGINT AS total_xp
        FROM public.xp_competitions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL
          AND (v_fy IS NULL OR public.fn_xp_normalize_fy(academic_year) = v_fy)
        GROUP BY category_code
    ) c;
    SELECT COALESCE(jsonb_agg(r), '[]'::JSONB) INTO v_rew FROM (
        SELECT rw.category_code, COUNT(rr.id)::INT AS count, COALESCE(SUM(rr.xp_cost_total), 0)::BIGINT AS xp_spent
        FROM public.xp_reward_redemptions rr JOIN public.xp_rewards rw ON rw.id = rr.reward_id
        WHERE (p_school_id IS NULL OR rr.school_id = p_school_id) AND rr.status_code IN ('APPROVED', 'DELIVERED')
        GROUP BY rw.category_code
    ) r;
    RETURN jsonb_build_object('trends', v_trends, 'level_distribution', v_lvl, 'goal_summary', v_goals, 'competition_summary', v_comps, 'reward_summary', v_rew);
END;
$$;
