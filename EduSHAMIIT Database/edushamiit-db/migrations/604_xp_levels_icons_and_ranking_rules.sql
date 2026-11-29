-- Migration 604: Repair xp_levels icons, fix filter options roles format, recompute wallet levels on rule CRUD, and enforce level/tie/normalization rules in leaderboard rankings

-- 1. Repair double-encoded UTF-8 mojibake badge_icon values in public.xp_levels across all institutions
UPDATE public.xp_levels
SET badge_icon = CASE
    WHEN encode(convert_to(badge_icon, 'UTF8'), 'hex') = 'c3b0c5b8c28fc2ab' THEN U&'\+01F3EB'
    WHEN encode(convert_to(badge_icon, 'UTF8'), 'hex') LIKE 'c3b0c5b8c28fe280ba%' THEN U&'\+01F3DB\FE0F'
    WHEN encode(convert_to(badge_icon, 'UTF8'), 'hex') = 'c3b0c5b8c28fe280a0' THEN U&'\+01F3C6'
    WHEN encode(convert_to(badge_icon, 'UTF8'), 'hex') = 'c3b0c5b8c2a5e280b0' THEN U&'\+01F949'
    WHEN encode(convert_to(badge_icon, 'UTF8'), 'hex') = 'c3b0c5b8c2a5cb86' THEN U&'\+01F948'
    WHEN encode(convert_to(badge_icon, 'UTF8'), 'hex') = 'c3b0c5b8c2a5e280a1' THEN U&'\+01F947'
    WHEN encode(convert_to(badge_icon, 'UTF8'), 'hex') = 'c3b0c5b8e28098e28098' THEN U&'\+01F451'
    WHEN encode(convert_to(badge_icon, 'UTF8'), 'hex') = 'c3b0c5b8e28099c5bd' THEN U&'\+01F48E'
    WHEN LOWER(level_name) LIKE '%diamond%' THEN U&'\+01F48E'
    WHEN LOWER(level_name) LIKE '%platinum%' OR LOWER(level_name) LIKE '%master%' THEN U&'\+01F451'
    WHEN LOWER(level_name) LIKE '%gold%' OR LOWER(level_name) LIKE '%premier%' THEN U&'\+01F947'
    WHEN LOWER(level_name) LIKE '%silver%' THEN U&'\+01F948'
    WHEN LOWER(level_name) LIKE '%bronze%' THEN U&'\+01F949'
    WHEN LOWER(level_name) LIKE '%emerging%' THEN U&'\+01F3EB'
    WHEN LOWER(level_name) LIKE '%progressive%' THEN U&'\+01F3DB\FE0F'
    ELSE U&'\2B50'
END,
updated_at = NOW()
WHERE badge_icon IS NULL
   OR TRIM(badge_icon) = ''
   OR encode(convert_to(badge_icon, 'UTF8'), 'hex') LIKE 'c3b0c5b8%'
   OR encode(convert_to(badge_icon, 'UTF8'), 'hex') LIKE 'c3a2%'
   OR badge_icon LIKE U&'\00F0\0178%'
   OR badge_icon ~ '[\u0080-\u009F]';

-- 2. Return structured role objects + active settings in fn_xp_get_filter_options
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
    v_settings JSONB;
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
        'institutions', v_institutions,
        'campuses', v_campuses,
        'classes', v_classes,
        'sections', v_sections,
        'levels', v_levels,
        'competitions', v_competitions,
        'roles', v_roles,
        'settings', v_settings
    );
END;
$$;

-- 3. Recompute wallet levels whenever XP level thresholds are created, updated, or deleted
CREATE OR REPLACE FUNCTION public.fn_xp_recompute_wallet_levels(
    p_school_id UUID,
    p_recipient_type TEXT DEFAULT NULL
)
RETURNS INT
LANGUAGE plpgsql
AS $$
DECLARE
    v_updated INT := 0;
    v_filter_rt TEXT := NULLIF(UPPER(TRIM(COALESCE(p_recipient_type, ''))), '');
BEGIN
    WITH resolved AS (
        SELECT w.id AS wallet_id,
               COALESCE(lvl.level_number, base_lvl.level_number, 1) AS new_lvl_num,
               COALESCE(lvl.level_name, base_lvl.level_name, 'Bronze') AS new_lvl_name
        FROM public.recipient_xp_wallets w
        JOIN public.profiles p ON p.id = w.recipient_id
        LEFT JOIN LATERAL (
            SELECT l.level_number, l.level_name
            FROM public.xp_levels l
            WHERE l.school_id = w.school_id
              AND l.recipient_type_code = public.fn_xp_resolve_recipient_type(p.role)
              AND l.is_active = TRUE
              AND l.min_xp <= GREATEST(0, COALESCE(w.lifetime_xp, p.xp_points, 0))
            ORDER BY l.min_xp DESC, l.level_number DESC
            LIMIT 1
        ) lvl ON TRUE
        LEFT JOIN LATERAL (
            SELECT l2.level_number, l2.level_name
            FROM public.xp_levels l2
            WHERE l2.school_id = w.school_id
              AND l2.recipient_type_code = public.fn_xp_resolve_recipient_type(p.role)
              AND l2.is_active = TRUE
            ORDER BY l2.min_xp ASC, l2.level_number ASC
            LIMIT 1
        ) base_lvl ON TRUE
        WHERE w.school_id = p_school_id
          AND (v_filter_rt IS NULL OR v_filter_rt = 'ALL' OR public.fn_xp_resolve_recipient_type(p.role) = v_filter_rt)
    )
    UPDATE public.recipient_xp_wallets w
    SET current_level_number = r.new_lvl_num,
        current_level_name   = r.new_lvl_name,
        updated_at           = NOW()
    FROM resolved r
    WHERE w.id = r.wallet_id;

    GET DIAGNOSTICS v_updated = ROW_COUNT;
    RETURN v_updated;
END;
$$;

-- 4. Level CRUD immediately syncs wallets across the school
CREATE OR REPLACE FUNCTION public.fn_xp_upsert_level(p_school_id UUID, p_payload JSONB)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_id UUID := NULLIF(TRIM(COALESCE(p_payload ->> 'id', '')), '')::UUID;
    v_old_rt TEXT;
    v_rt TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload ->> 'recipient_type_code'), ''), 'STUDENT'));
    v_lvl_num INT := COALESCE((p_payload ->> 'level_number')::INT, 1);
    v_found BOOLEAN := FALSE;
    v_row public.xp_levels%ROWTYPE;
BEGIN
    IF v_id IS NOT NULL THEN
        SELECT recipient_type_code INTO v_old_rt FROM public.xp_levels WHERE id = v_id AND school_id = p_school_id;
        IF v_old_rt IS NOT NULL THEN
            -- Avoid unique key violation if admin reassigned (recipient_type_code, level_number) onto another existing slot
            DELETE FROM public.xp_levels
            WHERE school_id = p_school_id
              AND recipient_type_code = v_rt
              AND level_number = v_lvl_num
              AND id <> v_id;

            UPDATE public.xp_levels SET
                recipient_type_code = v_rt,
                level_number = v_lvl_num,
                level_name = COALESCE(NULLIF(TRIM(p_payload ->> 'level_name'), ''), level_name),
                min_xp = COALESCE((p_payload ->> 'min_xp')::INT, min_xp),
                max_xp = NULLIF(p_payload ->> 'max_xp', '')::INT,
                badge_icon = COALESCE(NULLIF(p_payload ->> 'badge_icon', ''), badge_icon, '⭐'),
                badge_color = COALESCE(NULLIF(p_payload ->> 'badge_color', ''), badge_color, '#6366F1'),
                description = COALESCE(p_payload ->> 'description', description),
                benefits = COALESCE(p_payload -> 'benefits', benefits),
                is_active = COALESCE((p_payload ->> 'is_active')::BOOLEAN, is_active),
                updated_at = NOW()
            WHERE id = v_id AND school_id = p_school_id
            RETURNING * INTO v_row;
            v_found := FOUND;
        END IF;
    END IF;

    IF NOT v_found THEN
        INSERT INTO public.xp_levels (school_id, recipient_type_code, level_number, level_name, min_xp, max_xp, badge_icon, badge_color, description, benefits, is_active)
        VALUES (
            p_school_id, v_rt, v_lvl_num, p_payload ->> 'level_name',
            COALESCE((p_payload ->> 'min_xp')::INT, 0), NULLIF(p_payload ->> 'max_xp', '')::INT,
            COALESCE(NULLIF(p_payload ->> 'badge_icon', ''), '⭐'), COALESCE(NULLIF(p_payload ->> 'badge_color', ''), '#6366F1'),
            COALESCE(p_payload ->> 'description', ''), COALESCE(p_payload -> 'benefits', '[]'::JSONB), COALESCE((p_payload ->> 'is_active')::BOOLEAN, TRUE)
        )
        ON CONFLICT (school_id, recipient_type_code, level_number) DO UPDATE SET
            level_name = EXCLUDED.level_name, min_xp = EXCLUDED.min_xp, max_xp = EXCLUDED.max_xp,
            badge_icon = EXCLUDED.badge_icon, badge_color = EXCLUDED.badge_color, description = EXCLUDED.description,
            benefits = EXCLUDED.benefits, is_active = EXCLUDED.is_active, updated_at = NOW()
        RETURNING * INTO v_row;
    END IF;

    PERFORM public.fn_xp_recompute_wallet_levels(p_school_id, v_row.recipient_type_code);
    IF v_old_rt IS NOT NULL AND v_old_rt <> v_row.recipient_type_code THEN
        PERFORM public.fn_xp_recompute_wallet_levels(p_school_id, v_old_rt);
    END IF;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_delete_level(p_school_id UUID, p_id UUID)
RETURNS BOOLEAN LANGUAGE plpgsql AS $$
DECLARE
    v_cnt INT;
    v_rt TEXT;
BEGIN
    DELETE FROM public.xp_levels WHERE id = p_id AND school_id = p_school_id RETURNING recipient_type_code INTO v_rt;
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    IF v_cnt > 0 THEN
        PERFORM public.fn_xp_recompute_wallet_levels(p_school_id, v_rt);
    END IF;
    RETURN v_cnt > 0;
END;
$$;

-- Sync existing wallets with repaired level definitions
SELECT public.fn_xp_recompute_wallet_levels(id) FROM public.schools;

-- 5. Upgraded Unified Leaderboard Procedure: applies xp_levels dynamically + honors tie_handling, normalize_institution_scores & default_ranking_period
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
    v_eff_period TEXT;
    v_tie_mode TEXT;
    v_norm_inst BOOLEAN := TRUE;
    v_lvl_filter TEXT := NULLIF(LOWER(TRIM(COALESCE(p_level_name, ''))), '');
    v_items JSONB := '[]'::JSONB;
    v_total INT := 0;
BEGIN
    SELECT public_student_ranking, show_full_names_public, leaderboard_enabled, academic_year,
           tie_handling, normalize_institution_scores, default_ranking_period
    INTO v_settings FROM public.xp_module_settings WHERE school_id = p_school_id;

    v_active_fy := COALESCE(public.fn_xp_normalize_fy(v_settings.academic_year), '2026-27');
    v_is_active_or_all_fy := (v_fy IS NULL OR v_fy = v_active_fy);
    v_eff_period := UPPER(COALESCE(NULLIF(TRIM(p_period), ''), v_settings.default_ranking_period, 'CURRENT_TERM'));
    v_tie_mode := UPPER(COALESCE(NULLIF(TRIM(v_settings.tie_handling), ''), 'COMPETITION_RANK'));
    v_norm_inst := COALESCE(v_settings.normalize_institution_scores, TRUE);
    IF v_lvl_filter IN ('all', '') THEN v_lvl_filter := NULL; END IF;

    IF v_settings.leaderboard_enabled IS FALSE AND v_user_role NOT IN ('super_admin', 'superadmin', 'admin', 'school_admin', 'director', 'principal') THEN
        RAISE EXCEPTION 'Leaderboards are currently disabled by administrator.';
    END IF;

    IF v_rtype = 'INSTITUTION' THEN
        SELECT COUNT(*)::INT INTO v_total FROM public.schools WHERE (v_search IS NULL OR name ILIKE '%' || v_search || '%');
        SELECT COALESCE(jsonb_agg(row_data ORDER BY rn ASC), '[]'::JSONB) INTO v_items
        FROM (
            WITH inst_agg AS (
                SELECT s.id AS sid, s.id::TEXT AS id, s.name, COALESCE(s.board, 'School') AS institution_type, COALESCE(s.address, 'Main Campus') AS region, s.logo_url,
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
                SELECT ia.*,
                       CASE WHEN ia.total_users > 0 THEN ROUND((ia.active_users::NUMERIC / ia.total_users::NUMERIC) * 100.0, 1) ELSE 0.0 END AS participation_rate,
                       CASE WHEN NOT v_norm_inst THEN ia.total_xp::NUMERIC
                            WHEN ia.total_users > 0 THEN ROUND((ia.total_xp::NUMERIC / ia.total_users::NUMERIC) + (ia.achievements_count * 5.0) + (ia.goals_achieved * 20.0), 1)
                            ELSE 0.0 END AS normalized_score,
                       COALESCE(ilvl.level_number, ilvl_low.level_number, 1) AS level_number,
                       COALESCE(ilvl.level_name, ilvl_low.level_name, 'Emerging Campus') AS level_name,
                       COALESCE(ilvl.badge_icon, ilvl_low.badge_icon, '🏫') AS level_icon,
                       COALESCE(ilvl.badge_color, ilvl_low.badge_color, '#94A3B8') AS level_color
                FROM inst_agg ia
                LEFT JOIN LATERAL (
                    SELECT l.level_number, l.level_name, l.badge_icon, l.badge_color
                    FROM public.xp_levels l
                    WHERE l.school_id = COALESCE(ia.sid, p_school_id)
                      AND l.recipient_type_code = 'INSTITUTION'
                      AND l.is_active = TRUE
                      AND l.min_xp <= ia.total_xp
                    ORDER BY l.min_xp DESC, l.level_number DESC
                    LIMIT 1
                ) ilvl ON TRUE
                LEFT JOIN LATERAL (
                    SELECT l2.level_number, l2.level_name, l2.badge_icon, l2.badge_color
                    FROM public.xp_levels l2
                    WHERE l2.school_id = COALESCE(ia.sid, p_school_id)
                      AND l2.recipient_type_code = 'INSTITUTION'
                      AND l2.is_active = TRUE
                    ORDER BY l2.min_xp ASC, l2.level_number ASC
                    LIMIT 1
                ) ilvl_low ON TRUE
                WHERE (v_search IS NULL OR ia.name ILIKE '%' || v_search || '%')
            ),
            ranked AS (
                SELECT *,
                       CASE
                           WHEN v_tie_mode = 'SEQUENTIAL' THEN ROW_NUMBER() OVER (ORDER BY normalized_score DESC, total_xp DESC, LOWER(name) ASC)::INT
                           WHEN v_tie_mode = 'DENSE_RANK' THEN DENSE_RANK() OVER (ORDER BY normalized_score DESC, total_xp DESC)::INT
                           ELSE RANK() OVER (ORDER BY normalized_score DESC, total_xp DESC)::INT
                       END AS rank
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
                               CASE WHEN v_sort_by = 'level' AND v_sort_dir = 'ASC' THEN level_number END ASC NULLS LAST,
                               CASE WHEN v_sort_by = 'level' AND v_sort_dir = 'DESC' THEN level_number END DESC NULLS LAST,
                               CASE WHEN v_sort_by = 'rank' AND v_sort_dir = 'DESC' THEN rank END DESC NULLS LAST,
                               rank ASC, LOWER(name) ASC
                       )::INT AS rn
                FROM ranked
            )
            SELECT to_jsonb(ordered.*) - 'rn' - 'sid' AS row_data, rn
            FROM ordered ORDER BY rn ASC LIMIT v_page_size OFFSET v_offset
        ) q;

        RETURN jsonb_build_object('recipient_type', 'INSTITUTION', 'tie_handling', v_tie_mode, 'normalize_institution_scores', v_norm_inst, 'items', v_items, 'total_records', v_total, 'page', v_page, 'page_size', v_page_size);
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
        WHERE (p_school_id IS NULL OR t.school_id = p_school_id)
        GROUP BY t.student_id
    ),
    ach_agg AS (SELECT student_id, COUNT(*)::INT AS achievements_count FROM public.student_achievements WHERE status = 'UNLOCKED' AND progress >= 100 GROUP BY student_id),
    rew_agg AS (SELECT recipient_id, COUNT(*)::INT AS rewards_count FROM public.xp_reward_redemptions WHERE status_code IN ('APPROVED', 'DELIVERED') GROUP BY recipient_id),
    comp_agg AS (SELECT cp.participant_id, COUNT(*)::INT AS competitions_count FROM public.xp_competition_participants cp JOIN public.xp_competitions c ON c.id = cp.competition_id WHERE cp.status <> 'LEFT' AND (v_fy IS NULL OR public.fn_xp_normalize_fy(c.academic_year) = v_fy) GROUP BY cp.participant_id),
    snap_prev AS (SELECT DISTINCT ON (recipient_id) recipient_id, rank AS prev_rank FROM public.xp_leaderboard_snapshots WHERE recipient_type_code = v_rtype ORDER BY recipient_id, snapshot_date DESC),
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
            WHERE l.school_id = COALESCE(fp.raw_school_id, p_school_id)
              AND l.recipient_type_code = fp.recipient_type
              AND l.is_active = TRUE
              AND l.min_xp <= fp.total_xp
            ORDER BY l.min_xp DESC, l.level_number DESC
            LIMIT 1
        ) lvl ON TRUE
        LEFT JOIN LATERAL (
            SELECT l2.level_number, l2.level_name, l2.badge_icon, l2.badge_color
            FROM public.xp_levels l2
            WHERE l2.school_id = COALESCE(fp.raw_school_id, p_school_id)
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
        -- Keep total_cnt accurate if requested page exceeds filtered count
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
                   ), 0)::INT AS period_xp
            FROM public.xp_transactions t WHERE (p_school_id IS NULL OR t.school_id = p_school_id) GROUP BY t.student_id
        )
        SELECT COUNT(*)::INT INTO v_total
        FROM public.profiles p
        LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id
        LEFT JOIN tx_agg ta ON ta.recipient_id = p.id
        WHERE (p_school_id IS NULL OR p.school_id = p_school_id)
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
