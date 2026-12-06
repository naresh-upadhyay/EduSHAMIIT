-- Migration 679: Single ACADEMIC_YEAR lookup SSOT, academic_year normalization, and strict tenant SP fixes
BEGIN;

-- 1. Canonical Academic Year Normalizer (drop legacy varchar overload that returned YYYY-YYYY)
DROP FUNCTION IF EXISTS public.fn_normalize_academic_year(character varying);
DROP FUNCTION IF EXISTS public.fn_normalize_academic_year(text);

CREATE OR REPLACE FUNCTION public.fn_normalize_academic_year(p_val TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $function$
DECLARE
    v_clean TEXT;
BEGIN
    IF p_val IS NULL OR btrim(p_val) = '' THEN
        RETURN NULL;
    END IF;
    v_clean := upper(btrim(p_val));
    IF v_clean IN ('ALL', 'ALL YEARS', 'ALL FINANCIAL YEARS', 'ALL ACADEMIC YEARS', 'CURRENT_TERM') THEN
        RETURN NULL;
    END IF;
    -- FY_2026_27 or AY_2026_27
    IF v_clean ~ '^(FY|AY)_[0-9]{4}_[0-9]{2}$' THEN
        RETURN substr(v_clean, 4, 4) || '-' || substr(v_clean, 9, 2);
    END IF;
    -- FY_2026_2027 or AY_2026_2027 or 2026_2027
    IF v_clean ~ '^(FY_|AY_)?[0-9]{4}_[0-9]{4}$' THEN
        v_clean := regexp_replace(v_clean, '^(FY_|AY_)', '');
        RETURN substr(v_clean, 1, 4) || '-' || substr(v_clean, 8, 2);
    END IF;
    -- AY 2026-27
    IF v_clean ~ '^AY\s+[0-9]{4}-[0-9]{2}$' THEN
        RETURN regexp_replace(v_clean, '^AY\s+', '');
    END IF;
    -- 2026 - 2027 or 2026-2027
    IF v_clean ~ '^[0-9]{4}\s*-\s*[0-9]{4}$' THEN
        v_clean := replace(v_clean, ' ', '');
        RETURN substr(v_clean, 1, 4) || '-' || substr(v_clean, 8, 2);
    END IF;
    -- Already canonical 2026-27
    IF v_clean ~ '^[0-9]{4}-[0-9]{2}$' THEN
        RETURN v_clean;
    END IF;
    RETURN btrim(p_val);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_ra_normalize_fy(p_val TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT public.fn_normalize_academic_year(p_val);
$$;

-- 2. fn_resolve_academic_year returns canonical 'YYYY-YY' (e.g. '2026-27')
CREATE OR REPLACE FUNCTION public.fn_resolve_academic_year(
    p_date DATE DEFAULT CURRENT_DATE,
    p_school_id UUID DEFAULT NULL::UUID
)
RETURNS CHARACTER VARYING
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_year INT;
    v_month INT;
    v_next INT;
BEGIN
    IF p_date IS NULL THEN
        p_date := CURRENT_DATE;
    END IF;
    v_year := EXTRACT(YEAR FROM p_date)::INT;
    v_month := EXTRACT(MONTH FROM p_date)::INT;
    IF v_month >= 4 THEN
        v_next := (v_year + 1) % 100;
        RETURN v_year::TEXT || '-' || LPAD(v_next::TEXT, 2, '0');
    ELSE
        v_next := v_year % 100;
        RETURN (v_year - 1)::TEXT || '-' || LPAD(v_next::TEXT, 2, '0');
    END IF;
END;
$function$;

-- 3. Remove duplicate FINANCIAL_YEAR lookup key/values and unify on a single ACADEMIC_YEAR SSOT across all schools
DELETE FROM public.lookup_values lv
USING public.lookup_keys lk
WHERE lv.lookup_key_id = lk.id
  AND lk.key_code = 'FINANCIAL_YEAR';

DELETE FROM public.lookup_keys
WHERE key_code = 'FINANCIAL_YEAR';

DELETE FROM public.platform_lookup_values plv
USING public.platform_lookup_keys plk
WHERE plv.lookup_key_id = plk.id
  AND plk.key_code = 'FINANCIAL_YEAR';

DELETE FROM public.platform_lookup_keys
WHERE key_code = 'FINANCIAL_YEAR';

-- Ensure every school has one ACADEMIC_YEAR key with the exact same 4 canonical records
DO $$
DECLARE
    v_sch RECORD;
    v_key_id UUID;
    v_plat_key_id UUID;
BEGIN
    FOR v_sch IN SELECT id FROM public.schools LOOP
        SELECT id INTO v_key_id
        FROM public.lookup_keys
        WHERE school_id = v_sch.id AND key_code = 'ACADEMIC_YEAR'
        ORDER BY deleted_at NULLS FIRST, created_at ASC
        LIMIT 1;

        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_code, key_name, description, key_type, status)
            VALUES (v_sch.id, 'ACADEMIC_YEAR', 'Academic Year', 'Single canonical academic year lookup across all modules', 'SYSTEM', 'ACTIVE')
            RETURNING id INTO v_key_id;
        ELSE
            UPDATE public.lookup_keys
            SET key_name = 'Academic Year',
                description = 'Single canonical academic year lookup across all modules',
                status = 'ACTIVE',
                deleted_at = NULL,
                updated_at = NOW()
            WHERE id = v_key_id;
        END IF;

        -- Remove any extra ACADEMIC_YEAR lookup keys for this school if present
        DELETE FROM public.lookup_values lv
        USING public.lookup_keys lk
        WHERE lv.lookup_key_id = lk.id
          AND lk.school_id = v_sch.id
          AND lk.key_code = 'ACADEMIC_YEAR'
          AND lk.id <> v_key_id;

        DELETE FROM public.lookup_keys
        WHERE school_id = v_sch.id
          AND key_code = 'ACADEMIC_YEAR'
          AND id <> v_key_id;

        -- Replace values with the single canonical set
        DELETE FROM public.lookup_values WHERE lookup_key_id = v_key_id;

        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_code, value_name, description, status, sort_order)
        VALUES
            (v_key_id, v_sch.id, 'AY_2026_27', '2026-27', 'Academic Year 2026-27 (Current)', 'ACTIVE', 1),
            (v_key_id, v_sch.id, 'AY_2025_26', '2025-26', 'Academic Year 2025-26', 'ACTIVE', 2),
            (v_key_id, v_sch.id, 'AY_2024_25', '2024-25', 'Academic Year 2024-25', 'ACTIVE', 3),
            (v_key_id, v_sch.id, 'AY_2027_28', '2027-28', 'Academic Year 2027-28', 'ACTIVE', 4);
    END LOOP;

    -- Also ensure platform_lookup_keys / platform_lookup_values mirror this single canonical key
    SELECT id INTO v_plat_key_id
    FROM public.platform_lookup_keys
    WHERE key_code = 'ACADEMIC_YEAR'
    ORDER BY deleted_at NULLS FIRST, created_at ASC
    LIMIT 1;

    IF v_plat_key_id IS NULL THEN
        INSERT INTO public.platform_lookup_keys (key_code, key_name, description, is_system, status, key_type)
        VALUES ('ACADEMIC_YEAR', 'Academic Year', 'Single canonical academic year lookup across all modules', TRUE, 'ACTIVE', 'SYSTEM')
        RETURNING id INTO v_plat_key_id;
    ELSE
        UPDATE public.platform_lookup_keys
        SET key_name = 'Academic Year', status = 'ACTIVE', deleted_at = NULL, updated_at = NOW()
        WHERE id = v_plat_key_id;
    END IF;

    DELETE FROM public.platform_lookup_values WHERE lookup_key_id = v_plat_key_id;
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, description, status, sort_order)
    VALUES
        (v_plat_key_id, 'AY_2026_27', '2026-27', 'Academic Year 2026-27 (Current)', 'ACTIVE', 1),
        (v_plat_key_id, 'AY_2025_26', '2025-26', 'Academic Year 2025-26', 'ACTIVE', 2),
        (v_plat_key_id, 'AY_2024_25', '2024-25', 'Academic Year 2024-25', 'ACTIVE', 3),
        (v_plat_key_id, 'AY_2027_28', '2027-28', 'Academic Year 2027-28', 'ACTIVE', 4);
END $$;

-- 4. Normalize existing academic_year values in all public tables safely
-- Handle tables with unique constraints on academic_year first so no collisions occur
DELETE FROM public.leave_balances lb
WHERE lb.academic_year IS NOT NULL
  AND lb.academic_year <> COALESCE(public.fn_normalize_academic_year(lb.academic_year), lb.academic_year)
  AND EXISTS (
      SELECT 1 FROM public.leave_balances lb2
      WHERE lb2.school_id = lb.school_id
        AND lb2.user_id = lb.user_id
        AND lb2.leave_type_id = lb.leave_type_id
        AND lb2.academic_year = public.fn_normalize_academic_year(lb.academic_year)
  );

DELETE FROM public.ra_module_settings rms
WHERE rms.academic_year IS NOT NULL
  AND rms.academic_year <> COALESCE(public.fn_normalize_academic_year(rms.academic_year), rms.academic_year)
  AND EXISTS (
      SELECT 1 FROM public.ra_module_settings rms2
      WHERE rms2.school_id = rms.school_id
        AND rms2.academic_year = public.fn_normalize_academic_year(rms.academic_year)
  );

DELETE FROM public.ra_student_results rsr
WHERE rsr.academic_year IS NOT NULL
  AND rsr.academic_year <> COALESCE(public.fn_normalize_academic_year(rsr.academic_year), rsr.academic_year)
  AND EXISTS (
      SELECT 1 FROM public.ra_student_results rsr2
      WHERE rsr2.school_id = rsr.school_id
        AND rsr2.student_id = rsr.student_id
        AND rsr2.term_code = rsr.term_code
        AND rsr2.assessment_type_code = rsr.assessment_type_code
        AND rsr2.academic_year = public.fn_normalize_academic_year(rsr.academic_year)
  );

DO $$
DECLARE
    r RECORD;
BEGIN
    -- Update hostel_student_accounts and hostel_invoices BEFORE hostel_admissions
    -- so trg_hostel_sync_admission_to_fee_account matches existing rows instead of inserting duplicates
    UPDATE public.hostel_student_accounts
    SET academic_year = public.fn_normalize_academic_year(academic_year)
    WHERE academic_year IS NOT NULL
      AND public.fn_normalize_academic_year(academic_year) IS NOT NULL
      AND academic_year <> public.fn_normalize_academic_year(academic_year);

    UPDATE public.hostel_invoices
    SET academic_year = public.fn_normalize_academic_year(academic_year)
    WHERE academic_year IS NOT NULL
      AND public.fn_normalize_academic_year(academic_year) IS NOT NULL
      AND academic_year <> public.fn_normalize_academic_year(academic_year);

    FOR r IN
        SELECT table_name, column_name
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND column_name IN ('academic_year', 'financial_year')
          AND data_type IN ('text', 'character varying')
          AND table_name NOT IN ('hostel_student_accounts', 'hostel_invoices')
        ORDER BY table_name
    LOOP
        EXECUTE format(
            'UPDATE public.%I SET %I = public.fn_normalize_academic_year(%I) WHERE %I IS NOT NULL AND public.fn_normalize_academic_year(%I) IS NOT NULL AND %I <> public.fn_normalize_academic_year(%I)',
            r.table_name, r.column_name, r.column_name, r.column_name, r.column_name, r.column_name, r.column_name
        );
    END LOOP;
END $$;

-- 5. Rewrite Stored Procedures: single ACADEMIC_YEAR lookup + strict school_id scoping + dynamic metadata/trends

-- 5a. fn_xp_get_filter_options: use ACADEMIC_YEAR & strict single-school scoping
CREATE OR REPLACE FUNCTION public.fn_xp_get_filter_options(p_school_id uuid, p_role text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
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

    -- Backwards-compatible key alias while frontend migrates to ACADEMIC_YEAR
    v_lookups := v_lookups || jsonb_build_object('FINANCIAL_YEAR', COALESCE(v_lookups->'ACADEMIC_YEAR', '[]'::JSONB));

    -- Strictly scoped to the logged-in/target institute only
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id::TEXT, 'name', name, 'board', COALESCE(board, 'School'))), '[]'::JSONB)
    INTO v_institutions FROM public.schools WHERE id = p_school_id;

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
$function$;

-- 5b. fn_ra_get_filter_options: use ACADEMIC_YEAR & strict single-school scoping
CREATE OR REPLACE FUNCTION public.fn_ra_get_filter_options(p_school_id uuid, p_role text DEFAULT ''::text, p_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_fy JSONB;
    v_terms JSONB;
    v_modes JSONB;
    v_absent JSONB;
    v_rounding JSONB;
    v_calc JSONB;
    v_reval_types JSONB;
    v_remedial_types JSONB;
    v_result_statuses JSONB;
    v_types JSONB;
    v_classes JSONB;
    v_sections JSONB;
    v_subjects JSONB;
    v_subject_offerings JSONB;
    v_evaluators JSONB;
    v_schemes JSONB;
    v_campuses JSONB;
    v_institutions JSONB;
    v_roles JSONB;
    v_settings JSONB;
BEGIN
    SELECT jsonb_build_object(
        'general', s.general_settings,
        'result_publication', s.result_publication_settings,
        'moderation', s.moderation_settings,
        'revaluation', s.revaluation_settings,
        'remedial', s.remedial_settings,
        'notification', s.notification_global_settings,
        'notifications', s.notification_global_settings,
        'access_security', s.access_security_policies,
        'access', s.access_security_policies,
        'audit', s.audit_policies
    )
    INTO v_settings
    FROM public.ra_module_settings s
    WHERE s.school_id = p_school_id
    ORDER BY s.updated_at DESC
    LIMIT 1;

    -- Read strictly from unified ACADEMIC_YEAR lookup key
    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', norm_code, 'label', norm_code) ORDER BY sort_ord, norm_code DESC), '[]'::jsonb)
    INTO v_fy
    FROM (
        SELECT DISTINCT ON (public.fn_normalize_academic_year(lv.value_name))
               public.fn_normalize_academic_year(lv.value_name) AS norm_code,
               lv.sort_order AS sort_ord
        FROM public.lookup_keys lk
        JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        WHERE lk.school_id = p_school_id AND lk.key_code = 'ACADEMIC_YEAR' AND lk.deleted_at IS NULL
        ORDER BY public.fn_normalize_academic_year(lv.value_name), lv.sort_order, lv.created_at DESC
    ) fy_q;

    IF jsonb_array_length(COALESCE(v_fy, '[]'::jsonb)) = 0 THEN
        v_fy := '[{"code":"2026-27","label":"2026-27"},{"code":"2025-26","label":"2025-26"},{"code":"2024-25","label":"2024-25"},{"code":"2027-28","label":"2027-28"}]'::jsonb;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', value_code, 'label', value_name) ORDER BY sort_order, value_name), '[]'::jsonb)
    INTO v_terms
    FROM (
        SELECT DISTINCT ON (lv.value_code) lv.value_code, lv.value_name, lv.sort_order
        FROM public.lookup_keys lk
        JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        WHERE lk.school_id = p_school_id AND lk.key_code = 'ASSESSMENT_TERM' AND lk.deleted_at IS NULL
        ORDER BY lv.value_code, lv.sort_order
    ) t_q;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', value_code, 'label', value_name) ORDER BY sort_order), '[]'::jsonb)
    INTO v_modes
    FROM (
        SELECT DISTINCT ON (lv.value_code) lv.value_code, lv.value_name, lv.sort_order
        FROM public.lookup_keys lk
        JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        WHERE lk.school_id = p_school_id AND lk.key_code = 'MARKS_ENTRY_MODE' AND lk.deleted_at IS NULL
        ORDER BY lv.value_code, lv.sort_order
    ) q;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', value_code, 'label', value_name) ORDER BY sort_order), '[]'::jsonb)
    INTO v_absent
    FROM (
        SELECT DISTINCT ON (lv.value_code) lv.value_code, lv.value_name, lv.sort_order
        FROM public.lookup_keys lk
        JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        WHERE lk.school_id = p_school_id AND lk.key_code = 'ABSENT_CODE' AND lk.deleted_at IS NULL
        ORDER BY lv.value_code, lv.sort_order
    ) q;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', value_code, 'label', value_name) ORDER BY sort_order), '[]'::jsonb)
    INTO v_rounding
    FROM (
        SELECT DISTINCT ON (lv.value_code) lv.value_code, lv.value_name, lv.sort_order
        FROM public.lookup_keys lk
        JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        WHERE lk.school_id = p_school_id AND lk.key_code = 'ROUNDING_METHOD' AND lk.deleted_at IS NULL
        ORDER BY lv.value_code, lv.sort_order
    ) q;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', value_code, 'label', value_name) ORDER BY sort_order), '[]'::jsonb)
    INTO v_calc
    FROM (
        SELECT DISTINCT ON (lv.value_code) lv.value_code, lv.value_name, lv.sort_order
        FROM public.lookup_keys lk
        JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        WHERE lk.school_id = p_school_id AND lk.key_code = 'CALCULATION_METHOD' AND lk.deleted_at IS NULL
        ORDER BY lv.value_code, lv.sort_order
    ) q;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', value_code, 'label', value_name) ORDER BY sort_order), '[]'::jsonb)
    INTO v_reval_types
    FROM (
        SELECT DISTINCT ON (lv.value_code) lv.value_code, lv.value_name, lv.sort_order
        FROM public.lookup_keys lk
        JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        WHERE lk.school_id = p_school_id AND lk.key_code = 'REVALUATION_TYPE' AND lk.deleted_at IS NULL
        ORDER BY lv.value_code, lv.sort_order
    ) q;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', value_code, 'label', value_name) ORDER BY sort_order), '[]'::jsonb)
    INTO v_remedial_types
    FROM (
        SELECT DISTINCT ON (lv.value_code) lv.value_code, lv.value_name, lv.sort_order
        FROM public.lookup_keys lk
        JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        WHERE lk.school_id = p_school_id AND lk.key_code = 'REMEDIAL_PROGRAM_TYPE' AND lk.deleted_at IS NULL
        ORDER BY lv.value_code, lv.sort_order
    ) q;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', value_code, 'label', value_name) ORDER BY sort_order), '[]'::jsonb)
    INTO v_result_statuses
    FROM (
        SELECT DISTINCT ON (lv.value_code) lv.value_code, lv.value_name, lv.sort_order
        FROM public.lookup_keys lk
        JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        WHERE lk.school_id = p_school_id AND lk.key_code = 'RESULT_STATUS' AND lk.deleted_at IS NULL
        ORDER BY lv.value_code, lv.sort_order
    ) q;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id,
        'code', type_code,
        'type_code', type_code,
        'label', type_name,
        'type_name', type_name,
        'category', category,
        'applies_to', COALESCE(applies_to, 'EXAM'),
        'description', description,
        'default_weightage', default_weightage,
        'default_max_marks', default_max_marks,
        'marks_entry_mode', marks_entry_mode,
        'calculation_mode', calculation_mode,
        'include_in_final', include_in_final,
        'all_classes', all_classes,
        'all_subjects', all_subjects,
        'allow_multiple_instances', allow_multiple_instances,
        'include_in_grade_calculation', include_in_grade_calculation,
        'show_in_report_card', show_in_report_card,
        'allow_remarks', allow_remarks,
        'require_moderation', require_moderation,
        'allow_revaluation', allow_revaluation,
        'sort_order', sort_order,
        'status', status
    ) ORDER BY sort_order, type_name), '[]'::jsonb)
    INTO v_types
    FROM public.ra_assessment_type_configs
    WHERE school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name) ORDER BY display_order, name), '[]'::jsonb)
    INTO v_classes
    FROM public.academic_classes
    WHERE school_id = p_school_id AND deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(DISTINCT jsonb_build_object('name', s.name, 'class_name', c.name) ORDER BY jsonb_build_object('name', s.name, 'class_name', c.name)), '[]'::jsonb)
    INTO v_sections
    FROM public.academic_sections s
    JOIN public.academic_classes c ON c.id = s.class_id AND c.deleted_at IS NULL
    WHERE s.school_id = p_school_id AND s.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'code', code) ORDER BY name), '[]'::jsonb)
    INTO v_subjects
    FROM (
        SELECT DISTINCT ON (LOWER(BTRIM(name))) id, BTRIM(name) AS name, COALESCE(code, '') AS code
        FROM (
            SELECT id, name, COALESCE(code, '') AS code, created_at FROM public.academic_subjects WHERE school_id = p_school_id AND deleted_at IS NULL AND COALESCE(status, 'ACTIVE') = 'ACTIVE'
            UNION ALL
            SELECT id, name, ''::TEXT AS code, created_at FROM public.subjects WHERE school_id = p_school_id
        ) raw_sub
        WHERE BTRIM(COALESCE(name, '')) <> ''
        ORDER BY LOWER(BTRIM(name)), created_at DESC
    ) sub;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'subject_id', subject_id,
        'subject_name', subject_name,
        'subject_code', subject_code,
        'class_name', class_name,
        'section_name', section_name,
        'academic_year', academic_year
    ) ORDER BY class_name, section_name, subject_name), '[]'::jsonb)
    INTO v_subject_offerings
    FROM (
        SELECT DISTINCT ON (LOWER(c.name), LOWER(COALESCE(sec.name, 'ALL_SECTIONS')), LOWER(s.name))
               s.id AS subject_id,
               BTRIM(s.name) AS subject_name,
               COALESCE(s.code, '') AS subject_code,
               BTRIM(c.name) AS class_name,
               COALESCE(BTRIM(sec.name), 'ALL_SECTIONS') AS section_name,
               COALESCE(csa.academic_year, '2026-27') AS academic_year
        FROM public.class_subject_assignments csa
        JOIN public.academic_classes c ON c.id = csa.class_id AND c.deleted_at IS NULL
        LEFT JOIN public.academic_sections sec ON sec.id = csa.section_id AND sec.deleted_at IS NULL
        JOIN public.academic_subjects s ON s.id = csa.subject_id AND s.deleted_at IS NULL
        WHERE csa.school_id = p_school_id
          AND UPPER(COALESCE(csa.status, 'ACTIVE')) = 'ACTIVE'
          AND UPPER(COALESCE(s.status, 'ACTIVE')) = 'ACTIVE'
    ) off_q;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', full_name, 'role', role, 'department', COALESCE(department, '')) ORDER BY full_name), '[]'::jsonb)
    INTO v_evaluators
    FROM public.profiles
    WHERE school_id = p_school_id AND role IN ('teacher', 'teacher_admin', 'admin', 'super_admin', 'hr');

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'is_default', is_default, 'status', status) ORDER BY is_default DESC, name), '[]'::jsonb)
    INTO v_schemes
    FROM public.exam_grading_schemes
    WHERE school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name) ORDER BY name), '[]'::jsonb)
    INTO v_campuses
    FROM public.campuses
    WHERE school_id = p_school_id;

    -- Strictly return only the user's institute
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name)), '[]'::jsonb)
    INTO v_institutions
    FROM public.schools WHERE id = p_school_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', role_name, 'display_name', display_name) ORDER BY role_name), '[]'::jsonb)
    INTO v_roles
    FROM public.ra_role_scopes
    WHERE school_id = p_school_id AND status = 'Active';

    RETURN jsonb_build_object(
        'academic_years', v_fy,
        'financial_years', v_fy,
        'terms', v_terms,
        'marks_entry_modes', v_modes,
        'absent_codes', v_absent,
        'rounding_methods', v_rounding,
        'calculation_methods', v_calc,
        'revaluation_types', v_reval_types,
        'remedial_types', v_remedial_types,
        'result_statuses', v_result_statuses,
        'assessment_types', v_types,
        'classes', v_classes,
        'sections', v_sections,
        'subjects', v_subjects,
        'subject_offerings', v_subject_offerings,
        'evaluators', v_evaluators,
        'grading_schemes', v_schemes,
        'campuses', v_campuses,
        'institutions', v_institutions,
        'roles', v_roles,
        'settings', COALESCE(v_settings, '{}'::jsonb)
    );
END;
$function$;

-- 5c. fn_student_fee_metadata: use ACADEMIC_YEAR only
CREATE OR REPLACE FUNCTION public.fn_student_fee_metadata(p_school_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_classes JSONB;
    v_years JSONB;
    v_fee_types JSONB;
    v_payment_modes JSONB;
    v_concession_types JSONB;
    v_penalty_types JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(DISTINCT c.name ORDER BY c.name ASC), '[]'::jsonb)
    INTO v_classes
    FROM public.academic_classes c
    WHERE c.school_id = p_school_id
      AND c.deleted_at IS NULL
      AND c.status = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(public.fn_normalize_academic_year(v.value_name) ORDER BY v.sort_order), '["2026-27", "2025-26", "2024-25", "2027-28"]'::jsonb)
    INTO v_years
    FROM public.lookup_values v
    JOIN public.lookup_keys k ON v.lookup_key_id = k.id
    WHERE k.key_code = 'ACADEMIC_YEAR'
      AND k.deleted_at IS NULL
      AND v.school_id = p_school_id
      AND v.status = 'ACTIVE'
      AND v.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(v.value_name ORDER BY v.sort_order), '["Tuition Fee", "Admission Fee", "Exam Fee", "Library Fee", "Transport Fee", "Laboratory Fee", "Sports Fee", "Hostel Fee", "Annual Development Charges"]'::jsonb)
    INTO v_fee_types
    FROM public.lookup_values v
    JOIN public.lookup_keys k ON v.lookup_key_id = k.id
    WHERE k.key_code = 'STUDENT_FEE_TYPE'
      AND v.school_id = p_school_id
      AND v.status = 'ACTIVE'
      AND v.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(v.value_name ORDER BY v.sort_order), '["Cash", "UPI", "Net Banking", "Debit Card", "Credit Card", "Cheque", "Demand Draft"]'::jsonb)
    INTO v_payment_modes
    FROM public.lookup_values v
    JOIN public.lookup_keys k ON v.lookup_key_id = k.id
    WHERE k.key_code = 'PAYMENT_MODE'
      AND v.school_id = p_school_id
      AND v.status = 'ACTIVE'
      AND v.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(v.value_name ORDER BY v.sort_order), '["Merit Scholarship", "Staff Ward Concession", "Sibling Discount", "Financial Aid / EWS", "Sports Excellence Waiver"]'::jsonb)
    INTO v_concession_types
    FROM public.lookup_values v
    JOIN public.lookup_keys k ON v.lookup_key_id = k.id
    WHERE k.key_code = 'STUDENT_FEE_CONCESSION_TYPE'
      AND v.school_id = p_school_id
      AND v.status = 'ACTIVE'
      AND v.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(v.value_name ORDER BY v.sort_order), '["Late Fee Surcharge", "Bounced Cheque Penalty", "Library Overdue Fine", "Hostel Property Damage Surcharge"]'::jsonb)
    INTO v_penalty_types
    FROM public.lookup_values v
    JOIN public.lookup_keys k ON v.lookup_key_id = k.id
    WHERE k.key_code = 'STUDENT_FEE_PENALTY_TYPE'
      AND v.school_id = p_school_id
      AND v.status = 'ACTIVE'
      AND v.deleted_at IS NULL;

    RETURN jsonb_build_object(
        'success', true,
        'classes', v_classes,
        'academic_years', v_years,
        'fee_types', v_fee_types,
        'payment_modes', v_payment_modes,
        'concession_types', v_concession_types,
        'penalty_types', v_penalty_types
    );
END;
$function$;

-- 5d. fn_student_fee_dashboard_kpis & fn_hostel_get_kpis canonical default & matching
CREATE OR REPLACE FUNCTION public.fn_student_fee_dashboard_kpis(p_school_id uuid, p_academic_year text DEFAULT '2026-27'::text, p_class_name text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_total_students INT := 0;
    v_total_billed NUMERIC(14,2) := 0.0;
    v_total_collected NUMERIC(14,2) := 0.0;
    v_pending_dues NUMERIC(14,2) := 0.0;
    v_overdue_amount NUMERIC(14,2) := 0.0;
    v_advance_amount NUMERIC(14,2) := 0.0;
    v_paid_count INT := 0;
    v_partial_count INT := 0;
    v_pending_count INT := 0;
    v_overdue_count INT := 0;
    v_overpaid_count INT := 0;
    v_unbilled_count INT := 0;
    v_structures_count INT := 0;
    v_invoices_count INT := 0;
    v_payments_count INT := 0;
    v_coll_rate NUMERIC(5,1) := 0.0;
    v_norm_year TEXT := public.fn_normalize_academic_year(p_academic_year);
BEGIN
    SELECT COUNT(*) INTO v_total_students
    FROM public.profiles
    WHERE school_id = p_school_id
      AND role = 'student'
      AND (p_class_name IS NULL OR p_class_name IN ('All Classes', 'All', '') OR class = p_class_name);

    WITH student_finances AS (
        SELECT
            p.id AS student_id,
            COALESCE(SUM(i.total_billed), 0.0) AS billed,
            GREATEST(0.0,
                COALESCE(SUM(i.paid_amount), 0.0)
                + COALESCE((
                    SELECT SUM(pay.amount_paid)
                    FROM public.student_fee_payments pay
                    WHERE pay.student_id = p.id AND pay.school_id = p.school_id
                      AND pay.invoice_id IS NULL
                      AND NOT public.fn_is_wallet_payment_method(pay.payment_method)
                      AND UPPER(COALESCE(pay.status, 'SUCCESS')) IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS')
                ), 0.0)
                - COALESCE((
                    SELECT SUM(pay.amount_paid)
                    FROM public.student_fee_payments pay
                    WHERE pay.student_id = p.id AND pay.school_id = p.school_id
                      AND public.fn_is_wallet_payment_method(pay.payment_method)
                      AND UPPER(COALESCE(pay.status, 'SUCCESS')) IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS')
                ), 0.0)
            ) AS paid,
            COALESCE(SUM(i.balance_amount), 0.0) AS balance,
            public.fn_get_student_wallet_balance(p_school_id, p.id) AS advance,
            MAX(i.due_date) AS max_due_date
        FROM public.profiles p
        LEFT JOIN public.student_fee_invoices i
            ON p.id = i.student_id
           AND i.school_id = p.school_id
           AND COALESCE(i.status, '') <> 'Cancelled'
           AND (v_norm_year IS NULL OR public.fn_normalize_academic_year(i.academic_year) = v_norm_year)
        WHERE p.school_id = p_school_id
          AND p.role = 'student'
          AND (p_class_name IS NULL OR p_class_name IN ('All Classes', 'All', '') OR p.class = p_class_name)
        GROUP BY p.id, p.school_id
    ),
    classified AS (
        SELECT
            student_id,
            billed,
            paid,
            balance,
            advance,
            CASE
                WHEN billed = 0.0 AND paid = 0.0 AND advance = 0.0 THEN 'Unbilled'
                WHEN advance > 0.0 AND balance <= 0.0 THEN 'Overpaid'
                WHEN balance <= 0.0 AND billed > 0.0 THEN 'Paid'
                WHEN max_due_date < CURRENT_DATE AND balance > 0.0 THEN 'Overdue'
                WHEN paid > 0.0 AND balance > 0.0 THEN 'Partial'
                ELSE 'Pending'
            END AS computed_status
        FROM student_finances
    )
    SELECT
        COALESCE(SUM(billed), 0.0),
        COALESCE(SUM(paid), 0.0),
        COALESCE(SUM(CASE WHEN computed_status IN ('Partial', 'Pending') THEN balance ELSE 0.0 END), 0.0),
        COALESCE(SUM(CASE WHEN computed_status = 'Overdue' THEN balance ELSE 0.0 END), 0.0),
        COALESCE(SUM(advance), 0.0),
        COUNT(CASE WHEN computed_status = 'Paid' THEN 1 END),
        COUNT(CASE WHEN computed_status = 'Partial' THEN 1 END),
        COUNT(CASE WHEN computed_status = 'Pending' THEN 1 END),
        COUNT(CASE WHEN computed_status = 'Overdue' THEN 1 END),
        COUNT(CASE WHEN computed_status = 'Overpaid' THEN 1 END),
        COUNT(CASE WHEN computed_status = 'Unbilled' THEN 1 END)
    INTO
        v_total_billed, v_total_collected, v_pending_dues, v_overdue_amount, v_advance_amount,
        v_paid_count, v_partial_count, v_pending_count, v_overdue_count, v_overpaid_count, v_unbilled_count
    FROM classified;

    SELECT COUNT(*) INTO v_structures_count FROM public.student_fee_structures WHERE school_id = p_school_id;

    SELECT COUNT(*) INTO v_invoices_count
    FROM public.student_fee_invoices inv
    JOIN public.profiles pr ON pr.id = inv.student_id AND pr.school_id = inv.school_id
    WHERE inv.school_id = p_school_id
      AND COALESCE(inv.status, '') <> 'Cancelled'
      AND (v_norm_year IS NULL OR public.fn_normalize_academic_year(inv.academic_year) = v_norm_year)
      AND (p_class_name IS NULL OR p_class_name IN ('All Classes', 'All', '') OR pr.class = p_class_name);

    SELECT COUNT(*) INTO v_payments_count
    FROM public.student_fee_payments pay
    JOIN public.profiles pr ON pr.id = pay.student_id AND pr.school_id = pay.school_id
    WHERE pay.school_id = p_school_id
      AND (p_class_name IS NULL OR p_class_name IN ('All Classes', 'All', '') OR pr.class = p_class_name);

    IF v_total_billed > 0 THEN
        v_coll_rate := ROUND((LEAST(v_total_collected, v_total_billed) / v_total_billed * 100)::numeric, 1);
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'kpis', jsonb_build_object(
            'total_billed', v_total_billed,
            'total_collected', v_total_collected,
            'pending_dues', v_pending_dues,
            'overdue_amount', v_overdue_amount,
            'advance_amount', v_advance_amount,
            'collection_rate', v_coll_rate,
            'collection_rate_formatted', v_coll_rate::text || '% Collection',
            'total_students', v_total_students,
            'paid_students_count', v_paid_count,
            'partial_students_count', v_partial_count,
            'pending_students_count', v_pending_count,
            'overdue_students_count', v_overdue_count,
            'overpaid_students_count', v_overpaid_count,
            'unbilled_students_count', v_unbilled_count,
            'fee_structures_count', v_structures_count,
            'invoices_count', v_invoices_count,
            'payments_count', v_payments_count
        )
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_hostel_get_kpis(p_school_id uuid, p_academic_year character varying DEFAULT '2026-27'::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_total_buildings INT := 0;
    v_total_floors INT := 0;
    v_total_rooms INT := 0;
    v_residential_rooms INT := 0;
    v_total_beds INT := 0;
    v_available_beds INT := 0;
    v_occupied_beds INT := 0;
    v_reserved_beds INT := 0;
    v_maintenance_rooms INT := 0;
    v_occupied_rooms INT := 0;
    v_available_rooms INT := 0;
    v_equipment_faults INT := 0;
    v_occupancy_pct NUMERIC(5,1) := 0.0;
    v_available_pct NUMERIC(5,1) := 0.0;
    v_norm_year TEXT := COALESCE(public.fn_normalize_academic_year(p_academic_year), '2026-27');
BEGIN
    SELECT COUNT(*) INTO v_total_buildings FROM public.hostel_buildings WHERE school_id = p_school_id AND deleted_at IS NULL;
    SELECT COUNT(*) INTO v_total_floors FROM public.hostel_floors WHERE school_id = p_school_id AND deleted_at IS NULL;
    SELECT COUNT(*) INTO v_total_rooms FROM public.hostel_rooms WHERE school_id = p_school_id AND deleted_at IS NULL;
    SELECT COUNT(*) INTO v_residential_rooms FROM public.hostel_rooms WHERE school_id = p_school_id AND deleted_at IS NULL AND is_residential = TRUE;
    SELECT COUNT(*) INTO v_maintenance_rooms FROM public.hostel_rooms WHERE school_id = p_school_id AND deleted_at IS NULL AND operational_status = 'MAINTENANCE';
    SELECT COUNT(*) INTO v_occupied_rooms FROM public.hostel_rooms WHERE school_id = p_school_id AND deleted_at IS NULL AND is_residential = TRUE AND current_occupancy > 0;
    SELECT COUNT(*) INTO v_available_rooms FROM public.hostel_rooms WHERE school_id = p_school_id AND deleted_at IS NULL AND is_residential = TRUE AND operational_status = 'AVAILABLE' AND current_occupancy < target_capacity;
    SELECT COUNT(*) INTO v_total_beds FROM public.hostel_beds WHERE school_id = p_school_id AND deleted_at IS NULL;
    SELECT COUNT(*) INTO v_occupied_beds FROM public.hostel_beds WHERE school_id = p_school_id AND deleted_at IS NULL AND status = 'OCCUPIED';
    SELECT COUNT(*) INTO v_available_beds FROM public.hostel_beds WHERE school_id = p_school_id AND deleted_at IS NULL AND status = 'AVAILABLE';
    SELECT COUNT(*) INTO v_reserved_beds FROM public.hostel_beds WHERE school_id = p_school_id AND deleted_at IS NULL AND status = 'RESERVED';
    SELECT COUNT(*) INTO v_equipment_faults FROM public.hostel_room_equipment WHERE school_id = p_school_id AND deleted_at IS NULL AND status IN ('FAULTY', 'UNDER_REPAIR', 'OUT_OF_SERVICE');

    IF (v_occupied_rooms + v_available_rooms) > 0 THEN
        v_occupancy_pct := ROUND((v_occupied_rooms::NUMERIC / (v_occupied_rooms + v_available_rooms)::NUMERIC) * 100.0, 1);
        v_available_pct := ROUND((v_available_rooms::NUMERIC / (v_occupied_rooms + v_available_rooms)::NUMERIC) * 100.0, 1);
    END IF;

    RETURN jsonb_build_object(
        'total_buildings', v_total_buildings,
        'total_floors', v_total_floors,
        'total_rooms', v_total_rooms,
        'residential_rooms', v_residential_rooms,
        'total_beds', v_total_beds,
        'available_beds', v_available_beds,
        'occupied_beds', v_occupied_beds,
        'reserved_beds', v_reserved_beds,
        'occupied_rooms', v_occupied_rooms,
        'available_rooms', v_available_rooms,
        'occupancy_percentage', v_occupancy_pct,
        'available_percentage', v_available_pct,
        'maintenance_rooms', v_maintenance_rooms,
        'equipment_faults', v_equipment_faults,
        'academic_year', v_norm_year
    );
END;
$function$;

-- 5e. fn_staff_salary_metadata: dynamic current/rolling 12 months + existing payroll months
CREATE OR REPLACE FUNCTION public.fn_staff_salary_metadata(p_school_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_depts JSONB;
    v_roles JSONB;
    v_modes JSONB;
    v_purposes JSONB;
    v_months JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(DISTINCT d), '["Academic & Teaching", "Administration", "Finance & Accounts", "Transport & Fleet", "Security & Safety"]'::jsonb)
    INTO v_depts
    FROM (
        SELECT v.value_name AS d
        FROM public.lookup_values v
        JOIN public.lookup_keys k ON v.lookup_key_id = k.id
        WHERE k.key_code = 'DEPARTMENT' AND v.school_id = p_school_id AND v.status = 'ACTIVE' AND v.deleted_at IS NULL
        UNION
        SELECT department AS d FROM public.profiles WHERE school_id = p_school_id AND department IS NOT NULL AND department != ''
    ) depts;

    SELECT COALESCE(jsonb_agg(DISTINCT r), '["Teacher", "Accountant", "Admin", "Librarian", "Hostel Warden", "Driver", "Staff"]'::jsonb)
    INTO v_roles
    FROM (
        SELECT role AS r FROM public.profiles
        WHERE school_id = p_school_id AND role != 'student' AND role IS NOT NULL AND role != ''
    ) roles;

    SELECT COALESCE(jsonb_agg(v.value_name ORDER BY v.sort_order), '["Direct Bank Transfer (NEFT/RTGS)", "IMPS Instant Transfer", "UPI Auto-Payout", "Company Cheque", "Cash Disbursal"]'::jsonb)
    INTO v_modes
    FROM public.lookup_values v
    JOIN public.lookup_keys k ON v.lookup_key_id = k.id
    WHERE k.key_code = 'STAFF_SALARY_PAYMENT_MODE' AND v.school_id = p_school_id AND v.status = 'ACTIVE' AND v.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(v.value_name ORDER BY v.sort_order), '["Medical Emergency", "Family Event / Wedding", "Home Renovation / Repair", "Education & Higher Learning", "Travel & Urgent Relocation"]'::jsonb)
    INTO v_purposes
    FROM public.lookup_values v
    JOIN public.lookup_keys k ON v.lookup_key_id = k.id
    WHERE k.key_code = 'STAFF_ADVANCE_PURPOSE' AND v.school_id = p_school_id AND v.status = 'ACTIVE' AND v.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(m_str ORDER BY m_str DESC), '[]'::jsonb)
    INTO v_months
    FROM (
        SELECT TO_CHAR(d, 'YYYY-MM') AS m_str
        FROM generate_series(
            DATE_TRUNC('month', CURRENT_DATE) - INTERVAL '11 months',
            DATE_TRUNC('month', CURRENT_DATE),
            INTERVAL '1 month'
        ) d
        UNION
        SELECT DISTINCT month_str AS m_str
        FROM public.staff_salary_payouts
        WHERE school_id = p_school_id AND month_str ~ '^[0-9]{4}-[0-9]{2}$'
    ) m;

    RETURN jsonb_build_object(
        'success', true,
        'departments', v_depts,
        'roles', v_roles,
        'payment_modes', v_modes,
        'advance_purposes', v_purposes,
        'available_months', v_months,
        'current_month', TO_CHAR(CURRENT_DATE, 'YYYY-MM')
    );
END;
$function$;

-- 5f. fn_inventory_get_overview (both overloads): real cumulative movement trend without synthetic multipliers
CREATE OR REPLACE FUNCTION public.fn_inventory_get_overview(p_school_id uuid, p_interval text DEFAULT '6m'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_total_items INT := 0;
    v_total_stock_value NUMERIC(15, 2) := 0.0;
    v_total_stock_qty NUMERIC(15, 2) := 0.0;
    v_available_qty NUMERIC(15, 2) := 0.0;
    v_reserved_qty NUMERIC(15, 2) := 0.0;
    v_pending_purchase NUMERIC(15, 2) := 0.0;
    v_low_stock_count INT := 0;
    v_out_of_stock_count INT := 0;
    v_total_pos INT := 0;
    v_total_po_spend NUMERIC(15, 2) := 0.0;
    v_pending_pos INT := 0;
    v_delivered_pos INT := 0;
    v_total_sos INT := 0;
    v_total_so_rev NUMERIC(15, 2) := 0.0;
    v_pending_sos INT := 0;
    v_delivered_sos INT := 0;
    v_categories JSONB := '[]'::jsonb;
    v_low_stock_list JSONB := '[]'::jsonb;
    v_recent_activities JSONB := '[]'::jsonb;
    v_monthly_trend JSONB := '[]'::jsonb;
    v_palette TEXT[] := ARRAY['#2563EB', '#10B981', '#F59E0B', '#8B5CF6', '#EC4899', '#06B6D4', '#64748B'];
    v_end_month DATE;
    v_start_month DATE;
    v_latest_move_at TIMESTAMPTZ;
BEGIN
    SELECT COUNT(*) INTO v_total_items
    FROM public.inventory_items
    WHERE school_id = p_school_id AND is_active = TRUE;

    SELECT
        COALESCE(SUM(b.quantity_on_hand * i.purchase_price), 0.0),
        COALESCE(SUM(b.quantity_on_hand), 0.0),
        COALESCE(SUM(b.quantity_on_hand - b.quantity_reserved), 0.0),
        COALESCE(SUM(b.quantity_reserved), 0.0)
    INTO v_total_stock_value, v_total_stock_qty, v_available_qty, v_reserved_qty
    FROM public.inventory_stock_balances b
    JOIN public.inventory_items i ON b.item_id = i.id
    WHERE b.school_id = p_school_id AND i.is_active = TRUE;

    SELECT
        COUNT(*),
        COALESCE(SUM(total_amount), 0.0),
        COUNT(*) FILTER (WHERE status IN ('Pending', 'Processing', 'Partial')),
        COUNT(*) FILTER (WHERE status = 'Delivered'),
        COALESCE(SUM(total_amount) FILTER (WHERE status IN ('Pending', 'Processing', 'Partial')), 0.0)
    INTO v_total_pos, v_total_po_spend, v_pending_pos, v_delivered_pos, v_pending_purchase
    FROM public.inventory_purchase_orders
    WHERE school_id = p_school_id;

    SELECT
        COUNT(*),
        COALESCE(SUM(total_amount), 0.0),
        COUNT(*) FILTER (WHERE status IN ('Pending', 'Processing')),
        COUNT(*) FILTER (WHERE status = 'Delivered')
    INTO v_total_sos, v_total_so_rev, v_pending_sos, v_delivered_sos
    FROM public.inventory_sales_orders
    WHERE school_id = p_school_id;

    WITH item_balances AS (
        SELECT item_id, SUM(quantity_on_hand) AS total_qty
        FROM public.inventory_stock_balances
        WHERE school_id = p_school_id
        GROUP BY item_id
    )
    SELECT
        COUNT(CASE WHEN COALESCE(b.total_qty, 0) <= i.min_stock AND COALESCE(b.total_qty, 0) > 0 THEN 1 END),
        COUNT(CASE WHEN COALESCE(b.total_qty, 0) <= 0 THEN 1 END)
    INTO v_low_stock_count, v_out_of_stock_count
    FROM public.inventory_items i
    LEFT JOIN item_balances b ON i.id = b.item_id
    WHERE i.school_id = p_school_id AND i.is_active = TRUE;

    SELECT COALESCE(jsonb_agg(sub.cat), '[]'::jsonb)
    INTO v_categories
    FROM (
        WITH cat_counts AS (
            SELECT
                COALESCE(NULLIF(TRIM(i.category), ''), 'General') AS category,
                COUNT(DISTINCT i.id) AS item_count,
                COALESCE(SUM(b.quantity_on_hand), 0.0) AS total_qty,
                COALESCE(SUM(b.quantity_on_hand * i.purchase_price), 0.0) AS total_val,
                ROW_NUMBER() OVER (ORDER BY COUNT(DISTINCT i.id) DESC) AS rn
            FROM public.inventory_items i
            LEFT JOIN public.inventory_stock_balances b ON i.id = b.item_id AND b.school_id = p_school_id
            WHERE i.school_id = p_school_id AND i.is_active = TRUE
            GROUP BY 1
        ),
        totals AS (
            SELECT COALESCE(SUM(item_count), 0) AS total_items FROM cat_counts
        )
        SELECT jsonb_build_object(
            'category', c.category,
            'item_count', c.item_count,
            'total_qty', c.total_qty,
            'total_val', c.total_val,
            'percentage', CASE WHEN t.total_items > 0 THEN ROUND((c.item_count::NUMERIC / t.total_items) * 100, 1) ELSE 0 END,
            'color', v_palette[((c.rn - 1) % array_length(v_palette, 1)) + 1]
        ) AS cat
        FROM cat_counts c, totals t
        ORDER BY c.item_count DESC
    ) sub;

    SELECT COALESCE(jsonb_agg(sub.alert), '[]'::jsonb)
    INTO v_low_stock_list
    FROM (
        WITH item_balances AS (
            SELECT item_id, SUM(quantity_on_hand) AS total_qty
            FROM public.inventory_stock_balances
            WHERE school_id = p_school_id
            GROUP BY item_id
        )
        SELECT jsonb_build_object(
            'id', i.id,
            'item_name', i.item_name,
            'sku', i.sku,
            'category', i.category,
            'current_stock', COALESCE(b.total_qty, 0),
            'min_stock', i.min_stock,
            'unit', i.unit,
            'alert_text', CASE
                WHEN COALESCE(b.total_qty, 0) <= 0 THEN 'Out of Stock'
                ELSE 'Only ' || COALESCE(b.total_qty, 0)::TEXT || ' ' || COALESCE(i.unit, 'Pcs') || ' Left'
            END,
            'severity', CASE WHEN COALESCE(b.total_qty, 0) <= 0 THEN 'critical' ELSE 'warning' END
        ) AS alert
        FROM public.inventory_items i
        LEFT JOIN item_balances b ON i.id = b.item_id
        WHERE i.school_id = p_school_id AND i.is_active = TRUE
          AND COALESCE(b.total_qty, 0) <= i.min_stock
        ORDER BY COALESCE(b.total_qty, 0) ASC
        LIMIT 6
    ) sub;

    SELECT COALESCE(jsonb_agg(sub.act), '[]'::jsonb)
    INTO v_recent_activities
    FROM (
        SELECT jsonb_build_object(
            'id', m.id,
            'type', m.transaction_type,
            'title', CASE
                WHEN m.transaction_type = 'Purchase' THEN 'Purchase Order Received'
                WHEN m.transaction_type = 'Stock In' THEN 'Stock Added'
                WHEN m.transaction_type = 'Sale' THEN 'Items Sold'
                WHEN m.transaction_type = 'Stock Out' THEN 'Items Issued'
                WHEN m.transaction_type = 'Transfer' THEN 'Stock Transferred'
                ELSE 'Stock Adjusted'
            END,
            'description', i.item_name || ' (' || ABS(m.quantity)::TEXT || ' ' || m.unit || ')',
            'created_at', m.created_at,
            'created_at_raw', m.created_at::TEXT,
            'formatted_time', TO_CHAR(m.created_at, 'DD Mon, HH:MI AM'),
            'color', CASE
                WHEN m.transaction_type IN ('Purchase', 'Stock In') THEN '#10B981'
                WHEN m.transaction_type = 'Sale' THEN '#2563EB'
                WHEN m.transaction_type = 'Stock Out' THEN '#8B5CF6'
                WHEN m.transaction_type = 'Transfer' THEN '#06B6D4'
                ELSE '#F59E0B'
            END
        ) AS act
        FROM public.inventory_stock_movements m
        JOIN public.inventory_items i ON m.item_id = i.id
        WHERE m.school_id = p_school_id
        ORDER BY m.created_at DESC
        LIMIT 6
    ) sub;

    -- Anchor window to recent movements when recent months have activity, else latest active movement month
    SELECT MAX(created_at) INTO v_latest_move_at
    FROM public.inventory_stock_movements
    WHERE school_id = p_school_id;

    IF LOWER(COALESCE(p_interval, '6m')) IN ('1y', 'last 1 year', '1 year', '12m') THEN
        v_end_month := DATE_TRUNC('month', CURRENT_DATE)::DATE;
        v_start_month := (v_end_month - INTERVAL '11 months')::DATE;
    ELSIF LOWER(COALESCE(p_interval, '6m')) IN ('30d', 'last 30 days', '30 days') THEN
        v_end_month := DATE_TRUNC('month', COALESCE(
            CASE WHEN v_latest_move_at >= (CURRENT_DATE - INTERVAL '30 days') THEN CURRENT_DATE ELSE v_latest_move_at END,
            CURRENT_DATE
        ))::DATE;
        v_start_month := (v_end_month - INTERVAL '2 months')::DATE;
    ELSE
        v_end_month := DATE_TRUNC('month', CASE
            WHEN v_latest_move_at IS NOT NULL AND v_latest_move_at < (CURRENT_DATE - INTERVAL '5 months')
                THEN v_latest_move_at
            ELSE CURRENT_DATE
        END)::DATE;
        v_start_month := (v_end_month - INTERVAL '5 months')::DATE;
    END IF;

    -- Back-calculate running stock value from real movements (current stock minus net later movements)
    SELECT COALESCE(jsonb_agg(sub.trend), '[]'::jsonb)
    INTO v_monthly_trend
    FROM (
        WITH months_series AS (
            SELECT
                DATE_TRUNC('month', d)::DATE AS m_date,
                TO_CHAR(d, 'Mon') AS month_name
            FROM generate_series(v_start_month::TIMESTAMPTZ, v_end_month::TIMESTAMPTZ, INTERVAL '1 month') d
        ),
        m_stats AS (
            SELECT
                DATE_TRUNC('month', created_at)::DATE AS m_date,
                COALESCE(SUM(CASE WHEN transaction_type IN ('Stock In', 'Purchase', 'Opening') THEN COALESCE(total_value, 0) ELSE 0 END), 0.0) AS in_val,
                COALESCE(SUM(CASE WHEN transaction_type IN ('Stock Out', 'Sale', 'Issue') THEN COALESCE(total_value, 0) ELSE 0 END), 0.0) AS issued_val
            FROM public.inventory_stock_movements
            WHERE school_id = p_school_id
            GROUP BY 1
        )
        SELECT jsonb_build_object(
            'month', s.month_name,
            'total_stock', ROUND(GREATEST(0.0,
                v_total_stock_value - COALESCE((
                    SELECT SUM(ms.in_val - ms.issued_val)
                    FROM m_stats ms
                    WHERE ms.m_date > s.m_date
                ), 0.0)
            )::NUMERIC, 2),
            'stock_in', ROUND(COALESCE(m.in_val, 0.0)::NUMERIC, 2),
            'issued', ROUND(COALESCE(m.issued_val, 0.0)::NUMERIC, 2)
        ) AS trend
        FROM months_series s
        LEFT JOIN m_stats m ON s.m_date = m.m_date
        ORDER BY s.m_date ASC
    ) sub;

    RETURN jsonb_build_object(
        'success', TRUE,
        'kpis', jsonb_build_object(
            'total_items', v_total_items,
            'total_stock_value', v_total_stock_value,
            'total_stock_quantity', v_total_stock_qty,
            'available_quantity', v_available_qty,
            'reserved_quantity', v_reserved_qty,
            'pending_purchase', v_pending_purchase,
            'pending_purchase_value', v_pending_purchase,
            'low_stock_items', v_low_stock_count,
            'out_of_stock_items', v_out_of_stock_count
        ),
        'total_purchase_orders', v_total_pos,
        'total_purchase_value', v_total_po_spend,
        'pending_purchase_orders', v_pending_pos,
        'delivered_purchase_orders', v_delivered_pos,
        'total_sales_orders', v_total_sos,
        'total_sales_value', v_total_so_rev,
        'pending_sales_orders', v_pending_sos,
        'completed_sales_orders', v_delivered_sos,
        'category_stock', v_categories,
        'categories', v_categories,
        'low_stock_alerts', v_low_stock_list,
        'recent_activities', v_recent_activities,
        'monthly_trend', v_monthly_trend,
        'interval', COALESCE(p_interval, '6m')
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_inventory_get_overview(p_school_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
AS $$
    SELECT public.fn_inventory_get_overview(p_school_id, '6m');
$$;

-- 5g. fn_global_search_scoped: strictly enforce p_school_id whenever present
CREATE OR REPLACE FUNCTION public.fn_global_search_scoped(
    p_query text,
    p_school_id uuid DEFAULT NULL::uuid,
    p_is_super_admin boolean DEFAULT false
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_q TEXT := '%' || TRIM(COALESCE(p_query, '')) || '%';
    v_res JSONB := '[]'::jsonb;
    v_unscoped BOOLEAN := (p_school_id IS NULL AND p_is_super_admin);
BEGIN
    IF TRIM(COALESCE(p_query, '')) = '' THEN
        RETURN '[]'::jsonb;
    END IF;

    -- Schools (only caller's school when p_school_id is set)
    SELECT v_res || COALESCE(jsonb_agg(jsonb_build_object(
        'title', s.name,
        'type', 'school',
        'subtitle', 'Status: ' || COALESCE(s.subscription_status, 'active'),
        'route', CASE WHEN v_unscoped THEN '/platform/schools' ELSE '/admin/dashboard' END
    )), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT id, name, subscription_status
        FROM public.schools
        WHERE name ILIKE v_q
          AND (v_unscoped OR id = p_school_id)
        LIMIT 5
    ) s;

    -- Users (strictly scoped by school_id when p_school_id is set)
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
          AND (v_unscoped OR school_id = p_school_id)
        LIMIT 8
    ) u;

    -- Audit logs (strictly scoped by school_id when p_school_id is set)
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
          AND (v_unscoped OR school_id = p_school_id)
        ORDER BY created_at DESC
        LIMIT 5
    ) a;

    RETURN v_res;
END;
$function$;

-- 6. Replace legacy space-hyphen year literals inside remaining hostel & student_fee SPs
DO $$
DECLARE
    v_sp RECORD;
    v_def TEXT;
BEGIN
    FOR v_sp IN
        SELECT oid, proname
        FROM pg_proc
        WHERE pronamespace = 'public'::regnamespace
          AND proname NOT IN ('fn_normalize_academic_year', 'fn_ra_normalize_fy')
          AND (
              prosrc LIKE '%2026 - 2027%'
              OR prosrc LIKE '%2025 - 2026%'
              OR prosrc LIKE '%2024 - 2025%'
          )
    LOOP
        v_def := pg_get_functiondef(v_sp.oid);
        v_def := replace(v_def, '2026 - 2027', '2026-27');
        v_def := replace(v_def, '2025 - 2026', '2025-26');
        v_def := replace(v_def, '2024 - 2025', '2024-25');
        EXECUTE v_def;
        RAISE NOTICE 'Updated canonical year literals in SP: %', v_sp.proname;
    END LOOP;
END $$;

COMMIT;
