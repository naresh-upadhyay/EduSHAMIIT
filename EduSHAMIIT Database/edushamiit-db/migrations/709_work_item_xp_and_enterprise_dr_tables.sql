-- ============================================================================
-- Migration 709: Ensure Work Item XP schema, Leaderboard Work XP aggregation,
--                and Enterprise Integrations/Webhooks/Backups DR tables exist
--                and are idempotent across all deployments.
-- ============================================================================

-- 1. Ensure work_items has Work XP tracking columns
ALTER TABLE IF EXISTS public.work_items
    ADD COLUMN IF NOT EXISTS xp_reward INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS xp_rules_json JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS xp_disbursed BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS xp_disbursed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS xp_disbursed_total INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS xp_disbursed_per_member INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS xp_disbursed_count INTEGER DEFAULT 0;

-- 2. Upgrade fn_xp_get_leaderboard to preserve strict school isolation + work_xp metrics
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
               COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy) AND t.category_code IN ('COMPETITIONS', 'GOALS_OKRS', 'COLLABORATION')), 0)::INT AS cat4_xp,
               COALESCE(SUM(t.amount) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.source_type = 'work_item' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy)), 0)::INT AS work_xp,
               COUNT(DISTINCT t.source_id) FILTER (WHERE t.approval_status = 'APPROVED' AND t.is_reversed = FALSE AND t.source_type = 'work_item' AND t.amount > 0 AND (v_fy IS NULL OR public.fn_xp_normalize_fy(t.academic_year) = v_fy))::INT AS work_completed_count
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
               COALESCE(ta.work_xp, 0) AS work_xp,
               COALESCE(ta.work_completed_count, 0) AS work_completed_count,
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
               fp.work_xp, fp.work_completed_count,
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
                               CASE WHEN p_sort_mode = 'improvers' THEN xp_7d WHEN p_sort_mode = 'consistent' THEN learning_streak WHEN p_sort_mode = 'work_xp' THEN work_xp ELSE total_xp END DESC,
                               total_xp DESC, learning_streak DESC, full_name ASC
                       )::INT
                   WHEN v_tie_mode = 'DENSE_RANK' THEN
                       DENSE_RANK() OVER (
                           ORDER BY
                               CASE WHEN p_sort_mode = 'improvers' THEN xp_7d WHEN p_sort_mode = 'consistent' THEN learning_streak WHEN p_sort_mode = 'work_xp' THEN work_xp ELSE total_xp END DESC,
                               total_xp DESC, learning_streak DESC
                       )::INT
                   ELSE
                       RANK() OVER (
                           ORDER BY
                               CASE WHEN p_sort_mode = 'improvers' THEN xp_7d WHEN p_sort_mode = 'consistent' THEN learning_streak WHEN p_sort_mode = 'work_xp' THEN work_xp ELSE total_xp END DESC,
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
                       CASE WHEN v_sort_by = 'work_xp' AND v_sort_dir = 'ASC' THEN work_xp END ASC NULLS LAST,
                       CASE WHEN v_sort_by = 'work_xp' AND v_sort_dir = 'DESC' THEN work_xp END DESC NULLS LAST,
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

-- 3. Ensure fn_xp_get_recipient_detail exposes work_items_summary
CREATE OR REPLACE FUNCTION public.fn_xp_get_recipient_detail(p_school_id uuid, p_recipient_id uuid)
RETURNS jsonb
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
    v_work_recent JSONB;
    v_work_count INT := 0;
    v_work_xp INT := 0;
    v_work_summary JSONB;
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

    SELECT COUNT(*)::INT, COALESCE(SUM(t.amount), 0)::INT
    INTO v_work_count, v_work_xp
    FROM public.xp_transactions t
    WHERE t.school_id = p_school_id
      AND t.student_id = p_recipient_id
      AND t.source_type = 'work_item'
      AND t.approval_status = 'APPROVED'
      AND t.is_reversed = FALSE
      AND t.amount > 0;

    SELECT COALESCE(jsonb_agg(wr), '[]'::JSONB) INTO v_work_recent FROM (
        SELECT t.source_id::TEXT AS id,
               COALESCE(w.item_number, 'WI') AS item_number,
               COALESCE(w.title, t.description) AS title,
               COALESCE(w.work_type, 'TASK') AS work_type,
               GREATEST(1, COALESCE(w.xp_disbursed_count, 1))::INT AS assignees_count,
               COALESCE(w.xp_reward, t.amount)::INT AS total_pool_xp,
               t.amount::INT AS earned_xp,
               t.created_at AS completed_at
        FROM public.xp_transactions t
        LEFT JOIN public.work_items w ON w.id = t.source_id
        WHERE t.school_id = p_school_id
          AND t.student_id = p_recipient_id
          AND t.source_type = 'work_item'
          AND t.approval_status = 'APPROVED'
          AND t.is_reversed = FALSE
          AND t.amount > 0
        ORDER BY t.created_at DESC
        LIMIT 25
    ) wr;

    v_work_summary := jsonb_build_object(
        'completed_count', v_work_count,
        'total_xp', v_work_xp,
        'recent', v_work_recent
    );

    RETURN jsonb_build_object(
        'profile', v_profile,
        'levels', v_levels,
        'xp_breakdown', v_breakdown,
        'xp_history', v_history,
        'achievements', v_achievements,
        'competitions', v_competitions,
        'goals', v_goals,
        'redemptions', v_redemptions,
        'work_items_summary', v_work_summary
    );
END;
$$;

-- 4. Ensure Enterprise Integrations, Webhooks, and Backup/DR tables exist with strict RLS
CREATE TABLE IF NOT EXISTS public.school_integration_connectors (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL,
    connector_code TEXT NOT NULL,
    category TEXT NOT NULL DEFAULT 'GENERAL',
    display_name TEXT NOT NULL,
    is_enabled BOOLEAN NOT NULL DEFAULT FALSE,
    config_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    secrets_enc JSONB NOT NULL DEFAULT '{}'::jsonb,
    health_status TEXT NOT NULL DEFAULT 'unconfigured',
    last_tested_at TIMESTAMPTZ,
    last_error TEXT,
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_school_integration_connector UNIQUE (school_id, connector_code)
);
CREATE INDEX IF NOT EXISTS idx_school_int_conn_school ON public.school_integration_connectors(school_id);

CREATE TABLE IF NOT EXISTS public.school_webhook_endpoints (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL,
    name TEXT NOT NULL,
    endpoint_url TEXT NOT NULL,
    subscribed_events TEXT[] NOT NULL DEFAULT ARRAY['*'::text],
    signing_secret TEXT NOT NULL,
    secondary_secret TEXT,
    rotation_expires_at TIMESTAMPTZ,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    consecutive_failures INTEGER NOT NULL DEFAULT 0,
    circuit_open BOOLEAN NOT NULL DEFAULT FALSE,
    last_delivery_at TIMESTAMPTZ,
    last_status_code INTEGER,
    last_latency_ms INTEGER,
    created_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_school_wh_school ON public.school_webhook_endpoints(school_id, is_active);

CREATE TABLE IF NOT EXISTS public.school_webhook_deliveries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL,
    webhook_id UUID NOT NULL,
    event_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    request_headers JSONB NOT NULL DEFAULT '{}'::jsonb,
    payload_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    status_code INTEGER,
    latency_ms INTEGER,
    response_body TEXT,
    attempt_count INTEGER NOT NULL DEFAULT 1,
    status TEXT NOT NULL DEFAULT 'PENDING',
    error_message TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_school_wh_deliv_school ON public.school_webhook_deliveries(school_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.school_backup_archives (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL,
    backup_code TEXT NOT NULL UNIQUE,
    backup_type TEXT NOT NULL DEFAULT 'manual',
    scope TEXT NOT NULL DEFAULT 'full_institute',
    destination_mode TEXT NOT NULL DEFAULT 'server_and_minio',
    file_name TEXT NOT NULL,
    file_path TEXT,
    minio_object_key TEXT,
    size_bytes BIGINT NOT NULL DEFAULT 0,
    total_tables INTEGER NOT NULL DEFAULT 0,
    total_rows INTEGER NOT NULL DEFAULT 0,
    checksum_sha256 TEXT NOT NULL,
    is_encrypted BOOLEAN NOT NULL DEFAULT FALSE,
    format_version TEXT NOT NULL DEFAULT '2.0',
    manifest_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    status TEXT NOT NULL DEFAULT 'completed',
    notes TEXT,
    created_by UUID,
    verified_at TIMESTAMPTZ,
    verified_by UUID,
    restored_at TIMESTAMPTZ,
    restored_by UUID,
    expires_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_school_bkp_arch_school ON public.school_backup_archives(school_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.school_backup_schedules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL UNIQUE,
    is_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    frequency TEXT NOT NULL DEFAULT 'daily',
    run_hour_utc INTEGER NOT NULL DEFAULT 2,
    run_minute_utc INTEGER NOT NULL DEFAULT 0,
    retention_count INTEGER NOT NULL DEFAULT 14,
    retention_days INTEGER NOT NULL DEFAULT 30,
    destination_mode TEXT NOT NULL DEFAULT 'server_and_minio',
    encrypt_backups BOOLEAN NOT NULL DEFAULT FALSE,
    backup_scope TEXT NOT NULL DEFAULT 'full_institute',
    include_sections TEXT[] NOT NULL DEFAULT ARRAY['core_config'::text, 'identity_auth'::text, 'academics'::text, 'finance'::text, 'hr'::text, 'operations'::text, 'communications'::text],
    auto_verify_checksum BOOLEAN NOT NULL DEFAULT TRUE,
    notify_emails TEXT[] NOT NULL DEFAULT ARRAY[]::text[],
    last_run_at TIMESTAMPTZ,
    next_run_at TIMESTAMPTZ,
    last_status TEXT DEFAULT 'idle',
    last_backup_id UUID,
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY[
        'school_integration_connectors',
        'school_webhook_endpoints',
        'school_webhook_deliveries',
        'school_backup_archives',
        'school_backup_schedules'
    ] LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', tbl);
        EXECUTE format('DROP POLICY IF EXISTS "sr_full_%s" ON public.%I;', tbl, tbl);
        EXECUTE format('CREATE POLICY "sr_full_%s" ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);', tbl, tbl);
        EXECUTE format('DROP POLICY IF EXISTS "tenant_iso_%s" ON public.%I;', tbl, tbl);
        EXECUTE format(
            'CREATE POLICY "tenant_iso_%s" ON public.%I FOR ALL TO authenticated USING (school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))) WITH CHECK (school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid())));',
            tbl, tbl
        );
    END LOOP;
END $$;
