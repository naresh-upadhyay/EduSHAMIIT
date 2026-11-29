-- Migration 602: DB-wide column sorting & full pagination across Leaderboard, Competitions, Goals & OKRs, Achievements, and Rewards

-- 1. Drop old overloads so defaults resolve cleanly with zero ambiguity
DROP FUNCTION IF EXISTS public.fn_xp_get_leaderboard(uuid, uuid, text, text, uuid, text, text, text, text, text, text, text, text, text, integer, integer);
DROP FUNCTION IF EXISTS public.fn_xp_list_competitions(uuid, uuid, text, text, text, text, text, boolean, integer, integer);
DROP FUNCTION IF EXISTS public.fn_xp_list_goals(uuid, text, text, text, text, integer, integer);
DROP FUNCTION IF EXISTS public.fn_xp_list_achievements(uuid, text, text, text);
DROP FUNCTION IF EXISTS public.fn_xp_list_rewards(uuid, text, text, text, text);

-- 2. Leaderboard (supports global DB sorting across ALL pages + custom page_size)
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
    p_sort_order TEXT DEFAULT 'ASC'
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
        SELECT COALESCE(jsonb_agg(row_data ORDER BY rn ASC), '[]'::JSONB) INTO v_items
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
            FROM ordered
            ORDER BY rn ASC
            LIMIT v_page_size OFFSET v_offset
        ) q;

        RETURN jsonb_build_object('recipient_type', 'INSTITUTION', 'items', v_items, 'total_records', v_total, 'page', v_page, 'page_size', v_page_size);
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
      AND (v_search IS NULL OR (p.full_name ILIKE '%' || v_search || '%' OR p.admission_number ILIKE '%' || v_search || '%' OR p.employee_id ILIKE '%' || v_search || '%' OR p.department ILIKE '%' || v_search || '%' OR p.class ILIKE '%' || v_search || '%' OR p.id::TEXT = v_search));

    SELECT COALESCE(jsonb_agg(to_jsonb(f.*) - 'rn' ORDER BY f.rn ASC), '[]'::JSONB) INTO v_items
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
              AND (v_search IS NULL OR (p.full_name ILIKE '%' || v_search || '%' OR p.admission_number ILIKE '%' || v_search || '%' OR p.employee_id ILIKE '%' || v_search || '%' OR p.department ILIKE '%' || v_search || '%' OR p.class ILIKE '%' || v_search || '%' OR p.id::TEXT = v_search))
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

    RETURN jsonb_build_object(
        'recipient_type', v_rtype,
        'items', v_items,
        'total_records', v_total,
        'page', v_page,
        'page_size', v_page_size
    );
END;
$$;

-- 3. Competitions List (DB sorting + page_size)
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
    p_sort_order TEXT DEFAULT 'DESC'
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
    v_items JSONB := '[]'::JSONB;
    v_stats JSONB;
    v_total INT := 0;
BEGIN
    SELECT COUNT(*)::INT INTO v_total FROM public.xp_competitions c
    WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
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
            'rules_text', rules_text, 'start_at', start_at, 'end_at', end_at,
            'scoring_config', scoring_config, 'max_xp', max_xp, 'participation_mode', participation_mode,
            'evidence_config', evidence_config, 'reward_config', reward_config,
            'status', status, 'is_featured', is_featured, 'created_at', created_at,
            'participants_count', participants_count, 'avg_progress', avg_progress, 'is_joined', is_joined
        ) AS row_data, rn
        FROM ordered
        ORDER BY rn ASC
        LIMIT v_page_size OFFSET v_offset
    ) sub;

    SELECT jsonb_build_object(
        'active_count', COUNT(*) FILTER (WHERE c.status IN ('ACTIVE', 'REGISTRATION_OPEN'))::INT,
        'upcoming_count', COUNT(*) FILTER (WHERE c.status = 'UPCOMING')::INT,
        'completed_count', COUNT(*) FILTER (WHERE c.status = 'COMPLETED')::INT,
        'draft_count', COUNT(*) FILTER (WHERE c.status = 'DRAFT')::INT,
        'total_xp_pool', COALESCE(SUM(c.max_xp), 0)::BIGINT,
        'total_participants', (SELECT COUNT(*)::INT FROM public.xp_competition_participants cp JOIN public.xp_competitions c2 ON c2.id = cp.competition_id WHERE c2.school_id = p_school_id AND c2.deleted_at IS NULL AND cp.status <> 'LEFT')
    ) INTO v_stats
    FROM public.xp_competitions c WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND c.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR c.recipient_type_code = v_rtype);

    RETURN jsonb_build_object('items', v_items, 'stats', v_stats, 'total_records', v_total, 'page', v_page, 'page_size', v_page_size);
END;
$$;

-- 4. Goals & OKRs List (DB sorting + page_size)
CREATE OR REPLACE FUNCTION public.fn_xp_list_goals(
    p_school_id UUID,
    p_recipient_type TEXT DEFAULT 'ALL',
    p_status_code TEXT DEFAULT 'ALL',
    p_category_code TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20,
    p_sort_by TEXT DEFAULT 'featured',
    p_sort_order TEXT DEFAULT 'DESC'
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
    v_items JSONB := '[]'::JSONB;
    v_stats JSONB;
    v_total INT := 0;
BEGIN
    SELECT COUNT(*)::INT INTO v_total FROM public.xp_goals g WHERE g.school_id = p_school_id AND g.deleted_at IS NULL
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
            'category_code', category_code, 'recipient_type_code', recipient_type_code, 'term_code', term_code,
            'start_date', start_date, 'end_date', end_date, 'baseline_value', baseline_value, 'target_value', target_value,
            'current_value', current_value, 'measurement_unit', measurement_unit, 'progress_pct', progress_pct,
            'xp_reward', xp_reward, 'evidence_required', evidence_required, 'approval_required', approval_required,
            'status_code', status_code, 'is_featured', is_featured, 'owner_id', owner_id::TEXT,
            'owner_name', owner_name, 'reviewer_name', reviewer_name,
            'assignees_count', (SELECT COUNT(*)::INT FROM public.xp_goal_assignments ga WHERE ga.goal_id = id),
            'key_results', COALESCE((SELECT jsonb_agg(to_jsonb(kr.*) ORDER BY kr.sort_order ASC) FROM public.xp_goal_key_results kr WHERE kr.goal_id = id), '[]'::JSONB)
        ) AS row_data, rn
        FROM ordered
        ORDER BY rn ASC
        LIMIT v_page_size OFFSET v_offset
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
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR recipient_type_code = v_rtype);

    RETURN jsonb_build_object('items', v_items, 'stats', v_stats, 'total_records', v_total, 'page', v_page, 'page_size', v_page_size);
END;
$$;

-- 5. Achievements List (DB sorting + page/page_size + total_records)
CREATE OR REPLACE FUNCTION public.fn_xp_list_achievements(
    p_school_id UUID,
    p_recipient_type TEXT DEFAULT 'ALL',
    p_category_code TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20,
    p_sort_by TEXT DEFAULT 'featured',
    p_sort_order TEXT DEFAULT 'DESC'
)
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_rtype TEXT := UPPER(COALESCE(p_recipient_type, 'ALL'));
    v_search TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_page_size INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 20)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_sort_by TEXT := LOWER(COALESCE(NULLIF(TRIM(p_sort_by), ''), 'featured'));
    v_sort_dir TEXT := CASE WHEN UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_total INT := 0;
    v_catalog JSONB; v_unlocks JSONB; v_cats JSONB; v_stats JSONB;
BEGIN
    SELECT COUNT(*)::INT INTO v_total FROM public.achievements a
    WHERE a.school_id = p_school_id
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND a.recipient_type IN ('TEACHER', 'NON_TEACHING_STAFF')) OR a.recipient_type = v_rtype)
      AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR a.category_code = UPPER(p_category_code))
      AND (v_search IS NULL OR (a.name ILIKE '%' || v_search || '%' OR a.description ILIKE '%' || v_search || '%' OR a.criteria ILIKE '%' || v_search || '%'));

    SELECT COALESCE(jsonb_agg(row_data ORDER BY rn ASC), '[]'::JSONB) INTO v_catalog FROM (
        WITH base AS (
            SELECT a.*,
                   COUNT(sa.id) FILTER (WHERE sa.status = 'UNLOCKED' AND sa.progress >= 100)::INT AS recipients_count
            FROM public.achievements a
            LEFT JOIN public.student_achievements sa ON sa.achievement_id = a.id
            WHERE a.school_id = p_school_id
              AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND a.recipient_type IN ('TEACHER', 'NON_TEACHING_STAFF')) OR a.recipient_type = v_rtype)
              AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR a.category_code = UPPER(p_category_code))
              AND (v_search IS NULL OR (a.name ILIKE '%' || v_search || '%' OR a.description ILIKE '%' || v_search || '%' OR a.criteria ILIKE '%' || v_search || '%'))
            GROUP BY a.id
        ),
        ordered AS (
            SELECT *,
                   ROW_NUMBER() OVER (
                       ORDER BY
                           CASE WHEN v_sort_by = 'name' AND v_sort_dir = 'ASC' THEN LOWER(name) END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'name' AND v_sort_dir = 'DESC' THEN LOWER(name) END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'xp_reward' AND v_sort_dir = 'ASC' THEN xp_reward END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'xp_reward' AND v_sort_dir = 'DESC' THEN xp_reward END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'unlocked' AND v_sort_dir = 'ASC' THEN recipients_count END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'unlocked' AND v_sort_dir = 'DESC' THEN recipients_count END DESC NULLS LAST,
                           CASE WHEN v_sort_by = 'rarity' AND v_sort_dir = 'ASC' THEN LOWER(COALESCE(rarity, 'common')) END ASC NULLS LAST,
                           CASE WHEN v_sort_by = 'rarity' AND v_sort_dir = 'DESC' THEN LOWER(COALESCE(rarity, 'common')) END DESC NULLS LAST,
                           is_featured DESC, xp_reward DESC, created_at DESC
                   )::INT AS rn
            FROM base
        )
        SELECT to_jsonb(ordered.*) - 'rn' AS row_data, rn
        FROM ordered
        ORDER BY rn ASC
        LIMIT v_page_size OFFSET v_offset
    ) sub;

    SELECT COALESCE(jsonb_agg(u), '[]'::JSONB) INTO v_unlocks FROM (
        SELECT sa.id::TEXT, sa.achievement_id::TEXT, sa.student_id::TEXT AS recipient_id, sa.earned_at, sa.status,
               a.name AS achievement_name, a.icon, a.xp_reward, a.category_code, p.full_name AS recipient_name, p.class, p.department, p.role
        FROM public.student_achievements sa JOIN public.achievements a ON a.id = sa.achievement_id JOIN public.profiles p ON p.id = sa.student_id
        WHERE sa.school_id = p_school_id AND sa.status = 'UNLOCKED' AND sa.progress >= 100 ORDER BY sa.earned_at DESC LIMIT 15
    ) u;

    SELECT COALESCE(jsonb_agg(c), '[]'::JSONB) INTO v_cats FROM (
        SELECT COALESCE(a.category_code, 'SPECIAL_RECOGNITION') AS category_code,
               COUNT(sa.id) FILTER (WHERE sa.status = 'UNLOCKED' AND sa.progress >= 100)::INT AS unlocked_count,
               COUNT(DISTINCT a.id)::INT AS badge_types
        FROM public.achievements a LEFT JOIN public.student_achievements sa ON sa.achievement_id = a.id
        WHERE a.school_id = p_school_id GROUP BY 1 ORDER BY unlocked_count DESC
    ) c;

    SELECT jsonb_build_object(
        'total_unlocked', (SELECT COUNT(*)::INT FROM public.student_achievements WHERE school_id = p_school_id AND status = 'UNLOCKED'),
        'student_unlocked', (SELECT COUNT(*)::INT FROM public.student_achievements sa JOIN public.profiles p ON p.id = sa.student_id WHERE sa.school_id = p_school_id AND sa.status = 'UNLOCKED' AND p.role = 'student'),
        'staff_unlocked', (SELECT COUNT(*)::INT FROM public.student_achievements sa JOIN public.profiles p ON p.id = sa.student_id WHERE sa.school_id = p_school_id AND sa.status = 'UNLOCKED' AND p.role <> 'student'),
        'active_types', (SELECT COUNT(*)::INT FROM public.achievements WHERE school_id = p_school_id AND COALESCE(is_active, TRUE) = TRUE),
        'xp_from_achievements', COALESCE((SELECT SUM(a.xp_reward) FROM public.student_achievements sa JOIN public.achievements a ON a.id = sa.achievement_id WHERE sa.school_id = p_school_id AND sa.status = 'UNLOCKED'), 0)::BIGINT
    ) INTO v_stats;

    RETURN jsonb_build_object(
        'catalog', v_catalog, 'recent_unlocks', v_unlocks, 'categories', v_cats, 'stats', v_stats,
        'total_records', v_total, 'page', v_page, 'page_size', v_page_size
    );
END;
$$;

-- 6. Rewards Catalogue List (DB sorting + page/page_size + total_records)
CREATE OR REPLACE FUNCTION public.fn_xp_list_rewards(
    p_school_id UUID,
    p_recipient_type TEXT DEFAULT 'ALL',
    p_category_code TEXT DEFAULT NULL,
    p_availability TEXT DEFAULT 'ACTIVE',
    p_search TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20,
    p_sort_by TEXT DEFAULT 'featured',
    p_sort_order TEXT DEFAULT 'DESC'
)
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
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
    SELECT COUNT(*)::INT INTO v_total FROM public.xp_rewards r
    WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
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
        'total_issued', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND status_code IN ('APPROVED', 'DELIVERED')),
        'student_rewards', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND recipient_type_code = 'STUDENT' AND status_code IN ('APPROVED', 'DELIVERED')),
        'staff_rewards', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF') AND status_code IN ('APPROVED', 'DELIVERED')),
        'institution_rewards', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND recipient_type_code = 'INSTITUTION' AND status_code IN ('APPROVED', 'DELIVERED')),
        'xp_converted', COALESCE((SELECT SUM(xp_cost_total) FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND status_code IN ('APPROVED', 'DELIVERED')), 0)::BIGINT,
        'pending_approvals', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND status_code = 'PENDING_APPROVAL'),
        'active_rewards', (SELECT COUNT(*)::INT FROM public.xp_rewards WHERE school_id = p_school_id AND deleted_at IS NULL AND availability_status = 'ACTIVE')
    ) INTO v_stats;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', rr.id::TEXT, 'reward_id', rr.reward_id::TEXT, 'reward_title', rw.title, 'icon', rw.icon,
        'recipient_name', COALESCE(p.full_name, s.name, 'Recipient'), 'xp_cost_total', rr.xp_cost_total,
        'quantity', rr.quantity, 'status_code', rr.status_code, 'rating', rr.rating, 'created_at', rr.created_at
    ) ORDER BY rr.created_at DESC), '[]'::JSONB) INTO v_red FROM (
        SELECT * FROM public.xp_reward_redemptions WHERE school_id = p_school_id ORDER BY created_at DESC LIMIT 20
    ) rr JOIN public.xp_rewards rw ON rw.id = rr.reward_id LEFT JOIN public.profiles p ON p.id = rr.recipient_id LEFT JOIN public.schools s ON s.id = rr.institution_id;

    RETURN jsonb_build_object(
        'catalogue', v_cat, 'stats', v_stats, 'recent_redemptions', v_red,
        'total_records', v_total, 'page', v_page, 'page_size', v_page_size
    );
END;
$$;
