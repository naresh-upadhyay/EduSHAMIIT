-- ============================================================================
-- Migration 613: Class > Section > Subject Cascading Weightage Rules,
--                0% Weightage Exclusion, Auto FY from Work Dates,
--                Consolidated FY Results (No Term Split), ASCII Safe Grades
-- ============================================================================

BEGIN;

-- 1. Add section_name to ra_weightage_rules for Class > Section > Subject granularity
ALTER TABLE public.ra_weightage_rules
    ADD COLUMN IF NOT EXISTS section_name VARCHAR(80) NOT NULL DEFAULT 'All';

DROP INDEX IF EXISTS public.idx_ra_weightage_scope;
CREATE INDEX IF NOT EXISTS idx_ra_weightage_scope
    ON public.ra_weightage_rules (school_id, academic_year, class_name, section_name, subject_name, assessment_type_code);

-- Normalize weightage rule upsert & list to support section_name
CREATE OR REPLACE FUNCTION public.fn_ra_list_weightage_rules(p_school_id UUID, p_academic_year TEXT DEFAULT NULL::TEXT)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_items JSONB;
    v_total_wt NUMERIC := 0;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(w)::jsonb ORDER BY
               CASE WHEN LOWER(w.class_name) IN ('all', 'all classes') THEN 0 ELSE 1 END,
               w.class_name, w.section_name, w.subject_name, w.sort_order, w.assessment_label), '[]'::jsonb),
           COALESCE(SUM(w.weightage_pct) FILTER (
               WHERE w.is_included
                 AND LOWER(COALESCE(w.class_name, 'all classes')) IN ('all', 'all classes')
                 AND LOWER(COALESCE(w.section_name, 'all')) IN ('all', 'all sections', '')
                 AND LOWER(COALESCE(w.subject_name, 'all subjects')) IN ('all', 'all subjects')
           ), 0)
    INTO v_items, v_total_wt
    FROM public.ra_weightage_rules w
    WHERE w.school_id = p_school_id AND (v_fy IS NULL OR w.academic_year = v_fy);

    RETURN jsonb_build_object('items', v_items, 'total_included_weightage', v_total_wt);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_ra_upsert_weightage_rule(p_school_id UUID, p_payload JSONB, p_actor_id UUID DEFAULT NULL::UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := NULLIF(BTRIM(COALESCE(p_payload ->> 'id', '')), '')::UUID;
    v_wt NUMERIC := (p_payload ->> 'weightage_pct')::NUMERIC;
    v_row public.ra_weightage_rules%ROWTYPE;
BEGIN
    IF v_id IS NULL THEN
        INSERT INTO public.ra_weightage_rules (
            school_id, academic_year, term_code, class_name, section_name, subject_name,
            assessment_type_code, assessment_label, weightage_pct, max_marks,
            min_passing_pct, grace_marks_cap, rounding_method, missing_policy, is_included, updated_by
        ) VALUES (
            p_school_id, COALESCE(public.fn_ra_normalize_fy(p_payload ->> 'academic_year'), '2026-27'),
            'ALL',
            COALESCE(NULLIF(BTRIM(p_payload ->> 'class_name'), ''), 'All Classes'),
            COALESCE(NULLIF(BTRIM(p_payload ->> 'section_name'), ''), 'All'),
            COALESCE(NULLIF(BTRIM(p_payload ->> 'subject_name'), ''), 'All Subjects'),
            COALESCE(NULLIF(BTRIM(p_payload ->> 'assessment_type_code'), ''), 'UNIT_TEST'),
            COALESCE(NULLIF(BTRIM(p_payload ->> 'assessment_label'), ''), 'Assessment Component'),
            COALESCE(v_wt, 10),
            COALESCE((p_payload ->> 'max_marks')::NUMERIC, 100),
            COALESCE((p_payload ->> 'min_passing_pct')::NUMERIC, 40),
            COALESCE((p_payload ->> 'grace_marks_cap')::NUMERIC, 5),
            COALESCE(NULLIF(BTRIM(p_payload ->> 'rounding_method'), ''), 'NEAREST'),
            COALESCE(NULLIF(BTRIM(p_payload ->> 'missing_policy'), ''), 'EXCLUDE_EXEMPTED'),
            CASE WHEN COALESCE(v_wt, 10) <= 0 THEN FALSE ELSE COALESCE((p_payload ->> 'is_included')::BOOLEAN, TRUE) END,
            p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_weightage_rules
        SET class_name = COALESCE(NULLIF(BTRIM(p_payload ->> 'class_name'), ''), class_name),
            section_name = COALESCE(NULLIF(BTRIM(p_payload ->> 'section_name'), ''), section_name),
            subject_name = COALESCE(NULLIF(BTRIM(p_payload ->> 'subject_name'), ''), subject_name),
            assessment_type_code = COALESCE(NULLIF(BTRIM(p_payload ->> 'assessment_type_code'), ''), assessment_type_code),
            assessment_label = COALESCE(NULLIF(BTRIM(p_payload ->> 'assessment_label'), ''), assessment_label),
            weightage_pct = COALESCE(v_wt, weightage_pct),
            max_marks = COALESCE((p_payload ->> 'max_marks')::NUMERIC, max_marks),
            min_passing_pct = COALESCE((p_payload ->> 'min_passing_pct')::NUMERIC, min_passing_pct),
            grace_marks_cap = COALESCE((p_payload ->> 'grace_marks_cap')::NUMERIC, grace_marks_cap),
            rounding_method = COALESCE(NULLIF(BTRIM(p_payload ->> 'rounding_method'), ''), rounding_method),
            missing_policy = COALESCE(NULLIF(BTRIM(p_payload ->> 'missing_policy'), ''), missing_policy),
            is_included = CASE
                WHEN p_payload ? 'weightage_pct' AND COALESCE(v_wt, weightage_pct) <= 0 THEN FALSE
                ELSE COALESCE((p_payload ->> 'is_included')::BOOLEAN, is_included)
            END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id AND school_id = p_school_id
        RETURNING * INTO v_row;
    END IF;
    RETURN row_to_json(v_row)::jsonb;
END;
$function$;

-- 2. Auto-Compute Financial Year (Apr 1 - Mar 31) from Work Item Dates
CREATE OR REPLACE FUNCTION public.fn_ra_resolve_fy_from_dates(
    p_start DATE,
    p_due DATE,
    p_fallback TEXT DEFAULT NULL
)
RETURNS TEXT
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_ref DATE := COALESCE(p_due, p_start);
    v_yr INT;
    v_mo INT;
    v_start_yr INT;
BEGIN
    IF v_ref IS NULL THEN
        RETURN COALESCE(public.fn_ra_normalize_fy(p_fallback),
            CASE
                WHEN EXTRACT(MONTH FROM CURRENT_DATE)::INT >= 4 THEN
                    EXTRACT(YEAR FROM CURRENT_DATE)::INT::TEXT || '-' || LPAD(((EXTRACT(YEAR FROM CURRENT_DATE)::INT + 1) % 100)::TEXT, 2, '0')
                ELSE
                    (EXTRACT(YEAR FROM CURRENT_DATE)::INT - 1)::TEXT || '-' || LPAD((EXTRACT(YEAR FROM CURRENT_DATE)::INT % 100)::TEXT, 2, '0')
            END
        );
    END IF;
    v_yr := EXTRACT(YEAR FROM v_ref)::INT;
    v_mo := EXTRACT(MONTH FROM v_ref)::INT;
    v_start_yr := CASE WHEN v_mo >= 4 THEN v_yr ELSE v_yr - 1 END;
    RETURN v_start_yr::TEXT || '-' || LPAD(((v_start_yr + 1) % 100)::TEXT, 2, '0');
END;
$function$;

-- Update Work Item Sync to automatically compute FY from start_date / due_date (no Term tag required)
CREATE OR REPLACE FUNCTION public.fn_ra_sync_single_work_item(p_work_item_id UUID)
RETURNS VOID
LANGUAGE plpgsql
AS $function$
DECLARE
    v_w RECORD;
    v_board_code TEXT;
    v_is_academic BOOLEAN := FALSE;
    v_cls_name TEXT;
    v_sec_name TEXT;
    v_sub_name TEXT;
    v_rep_name TEXT;
    v_type_code TEXT;
    v_fy TEXT;
    v_wt NUMERIC;
    v_max_marks NUMERIC;
    v_eval_status TEXT;
    v_existing_id UUID;
BEGIN
    SELECT w.* INTO v_w FROM public.work_items w WHERE w.id = p_work_item_id;

    IF NOT FOUND THEN
        UPDATE public.ra_assessments
        SET is_archived = TRUE, updated_at = NOW()
        WHERE work_item_id = p_work_item_id AND is_archived = FALSE;
        RETURN;
    END IF;

    SELECT code INTO v_board_code FROM public.work_boards WHERE id = v_w.board_id LIMIT 1;

    v_is_academic := (
        COALESCE(v_w.is_archived, FALSE) = FALSE
        AND UPPER(COALESCE(v_w.work_type, '')) IN ('HOMEWORK', 'ASSIGNMENT', 'CLASSWORK')
    ) OR (
        COALESCE(v_w.is_archived, FALSE) = FALSE
        AND (v_board_code = 'ACB' OR COALESCE(v_w.max_marks, 0) > 0)
        AND UPPER(COALESCE(v_w.work_type, '')) NOT IN ('EPIC', 'BUG', 'ISSUE')
        AND (v_w.subject_id IS NOT NULL OR COALESCE(v_w.max_marks, 0) > 0)
    );

    IF NOT v_is_academic OR COALESCE(v_w.counts_toward_result, TRUE) = FALSE THEN
        UPDATE public.ra_assessments
        SET is_archived = TRUE,
            counts_toward_result = COALESCE(v_w.counts_toward_result, FALSE),
            xp_reward = COALESCE(v_w.xp_reward, 0),
            updated_at = NOW()
        WHERE work_item_id = p_work_item_id AND is_archived = FALSE;
        RETURN;
    END IF;

    SELECT name INTO v_cls_name FROM public.academic_classes WHERE id = v_w.class_id LIMIT 1;
    SELECT name INTO v_sec_name FROM public.academic_sections WHERE id = v_w.section_id LIMIT 1;
    SELECT name INTO v_sub_name FROM public.academic_subjects WHERE id = v_w.subject_id LIMIT 1;
    IF v_sub_name IS NULL THEN
        SELECT name INTO v_sub_name FROM public.subjects WHERE id = v_w.subject_id LIMIT 1;
    END IF;
    SELECT COALESCE(full_name, 'Academic Faculty') INTO v_rep_name FROM public.profiles WHERE id = v_w.reporter_id LIMIT 1;

    v_type_code := CASE
        WHEN UPPER(COALESCE(v_w.work_type, '')) = 'CLASSWORK'
          OR LOWER(COALESCE(v_w.category, '')) LIKE '%classwork%' THEN 'CLASSWORK'
        WHEN LOWER(COALESCE(v_w.category, '')) LIKE '%project%' THEN 'PROJECT'
        ELSE 'ASSIGNMENT'
    END;

    -- Derive FY automatically from start_date / due_date (fallback to academic_session/current FY)
    v_fy := public.fn_ra_resolve_fy_from_dates(v_w.start_date, v_w.due_date, v_w.academic_session);

    SELECT COALESCE(default_weightage, 10.00) INTO v_wt
    FROM public.ra_assessment_type_configs
    WHERE school_id = v_w.school_id AND type_code = v_type_code
    LIMIT 1;

    v_max_marks := CASE WHEN COALESCE(v_w.max_marks, 0) > 0 THEN v_w.max_marks ELSE 20.00 END;
    v_eval_status := CASE
        WHEN UPPER(COALESCE(v_w.status, '')) IN ('COMPLETED', 'DONE', 'RESOLVED') THEN 'SUBMITTED'
        WHEN UPPER(COALESCE(v_w.status, '')) = 'NEW' THEN 'DRAFT'
        ELSE 'IN_PROGRESS'
    END;

    SELECT id INTO v_existing_id
    FROM public.ra_assessments
    WHERE work_item_id = p_work_item_id AND school_id = v_w.school_id
    ORDER BY created_at DESC LIMIT 1;

    IF v_existing_id IS NOT NULL THEN
        UPDATE public.ra_assessments
        SET title = v_w.title,
            assessment_code = COALESCE(NULLIF(v_w.item_number, ''), assessment_code),
            assessment_type_code = v_type_code,
            academic_year = v_fy,
            term_code = 'ALL',
            class_id = v_w.class_id,
            class_name = COALESCE(v_cls_name, 'Class 10'),
            section_id = v_w.section_id,
            section_name = COALESCE(v_sec_name, 'All'),
            subject_id = v_w.subject_id,
            subject_name = COALESCE(v_sub_name, NULLIF(v_w.category, ''), 'General'),
            max_marks = v_max_marks,
            passing_marks = ROUND(v_max_marks * 0.4, 2),
            assessment_date = COALESCE(v_w.due_date, v_w.start_date, assessment_date, CURRENT_DATE),
            evaluation_deadline = v_w.submission_deadline,
            instructions = COALESCE(v_w.description, ''),
            assigned_evaluator_id = COALESCE(v_w.reporter_id, assigned_evaluator_id),
            assigned_evaluator_name = COALESCE(v_rep_name, assigned_evaluator_name, 'Academic Faculty'),
            counts_toward_result = TRUE,
            xp_reward = COALESCE(v_w.xp_reward, 0),
            is_archived = FALSE,
            updated_at = NOW()
        WHERE id = v_existing_id;
    ELSE
        INSERT INTO public.ra_assessments (
            school_id, work_item_id, assessment_source, assessment_code, title, assessment_type_code,
            academic_year, term_code, class_id, class_name, section_id, section_name,
            subject_id, subject_name, max_marks, passing_marks, weightage_pct,
            assessment_date, evaluation_deadline, instructions,
            assigned_evaluator_id, assigned_evaluator_name,
            evaluation_status, moderation_status, counts_toward_result, xp_reward, created_by
        )
        VALUES (
            v_w.school_id, v_w.id, 'WORK_ASSIGNMENT',
            COALESCE(NULLIF(v_w.item_number, ''), 'WRK-' || UPPER(SUBSTR(v_w.id::TEXT, 1, 6))),
            v_w.title, v_type_code,
            v_fy, 'ALL', v_w.class_id, COALESCE(v_cls_name, 'Class 10'),
            v_w.section_id, COALESCE(v_sec_name, 'All'),
            v_w.subject_id, COALESCE(v_sub_name, NULLIF(v_w.category, ''), 'General'),
            v_max_marks, ROUND(v_max_marks * 0.4, 2), COALESCE(v_wt, 10.00),
            COALESCE(v_w.due_date, v_w.start_date, CURRENT_DATE), v_w.submission_deadline,
            COALESCE(v_w.description, ''),
            v_w.reporter_id, COALESCE(v_rep_name, 'Academic Faculty'),
            v_eval_status, 'PENDING', TRUE, COALESCE(v_w.xp_reward, 0), v_w.reporter_id
        )
        ON CONFLICT DO NOTHING;
    END IF;
END;
$function$;

-- 3. Update sp_update_work_item_azure to auto-derive academic_session from start_date / due_date when dates change
CREATE OR REPLACE FUNCTION public.sp_update_work_item_azure(
    p_school_id UUID,
    p_item_id UUID,
    p_actor_id UUID DEFAULT NULL::UUID,
    p_payload JSONB DEFAULT '{}'::JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_old RECORD;
    v_actor_name VARCHAR := 'System';
    v_title VARCHAR;
    v_desc TEXT;
    v_status VARCHAR;
    v_priority VARCHAR;
    v_category VARCHAR;
    v_work_type VARCHAR;
    v_board_id UUID;
    v_sprint_id UUID;
    v_parent_id UUID;
    v_class_id UUID;
    v_section_id UUID;
    v_subject_id UUID;
    v_assignment_mode VARCHAR;
    v_target_role VARCHAR;
    v_is_class_wide BOOLEAN;
    v_max_marks NUMERIC;
    v_academic_session TEXT;
    v_counts_toward_result BOOLEAN;
    v_xp_reward INT;
    v_story_points NUMERIC;
    v_estimated_hours NUMERIC;
    v_remaining_hours NUMERIC;
    v_actual_hours NUMERIC;
    v_progress INT;
    v_due_date DATE;
    v_start_date DATE;
    v_assignee_id TEXT;
    v_label_str TEXT;
    v_assignee_names TEXT;
    v_team_id UUID;
    v_team_name VARCHAR;
    v_team_updated BOOLEAN := FALSE;
BEGIN
    SELECT * INTO v_old FROM public.work_items WHERE id = p_item_id AND school_id = p_school_id;
    IF v_old.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found');
    END IF;

    IF p_actor_id IS NOT NULL THEN
        SELECT full_name INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;
        v_actor_name := COALESCE(v_actor_name, 'System');
    END IF;

    v_title := COALESCE(NULLIF(BTRIM(p_payload->>'title'), ''), v_old.title);
    v_desc := CASE WHEN p_payload ? 'description' THEN COALESCE(p_payload->>'description', '') ELSE v_old.description END;
    v_status := UPPER(COALESCE(NULLIF(p_payload->>'status', ''), v_old.status));
    v_priority := UPPER(COALESCE(NULLIF(p_payload->>'priority', ''), v_old.priority));
    v_category := COALESCE(NULLIF(p_payload->>'category', ''), v_old.category);
    v_work_type := UPPER(COALESCE(NULLIF(p_payload->>'work_type', ''), v_old.work_type));

    v_board_id := CASE WHEN p_payload ? 'board_id' THEN COALESCE(NULLIF(p_payload->>'board_id', '')::UUID, v_old.board_id) ELSE v_old.board_id END;
    v_sprint_id := CASE WHEN p_payload ? 'sprint_id' THEN NULLIF(p_payload->>'sprint_id', '')::UUID ELSE v_old.sprint_id END;
    v_parent_id := CASE WHEN p_payload ? 'parent_id' THEN NULLIF(p_payload->>'parent_id', '')::UUID ELSE v_old.parent_id END;

    v_assignment_mode := COALESCE(NULLIF(BTRIM(p_payload->>'assignment_mode'), ''), v_old.assignment_mode, 'INDIVIDUAL');
    v_target_role := CASE WHEN p_payload ? 'target_role' THEN NULLIF(BTRIM(p_payload->>'target_role'), '') ELSE v_old.target_role END;

    IF p_payload ? 'class_id' THEN
        v_class_id := NULLIF(BTRIM(p_payload->>'class_id'), '')::UUID;
    ELSIF p_payload ? 'class_name' AND NULLIF(BTRIM(p_payload->>'class_name'), '') IS NOT NULL THEN
        SELECT id INTO v_class_id FROM public.academic_classes
        WHERE school_id = p_school_id AND LOWER(name) = LOWER(BTRIM(p_payload->>'class_name')) AND deleted_at IS NULL LIMIT 1;
    ELSE
        v_class_id := v_old.class_id;
    END IF;

    IF p_payload ? 'section_id' THEN
        v_section_id := NULLIF(BTRIM(p_payload->>'section_id'), '')::UUID;
    ELSIF p_payload ? 'section_name' AND NULLIF(BTRIM(p_payload->>'section_name'), '') IS NOT NULL THEN
        SELECT id INTO v_section_id FROM public.academic_sections
        WHERE school_id = p_school_id AND (v_class_id IS NULL OR class_id = v_class_id)
          AND LOWER(name) = LOWER(BTRIM(p_payload->>'section_name')) AND deleted_at IS NULL LIMIT 1;
    ELSE
        v_section_id := v_old.section_id;
    END IF;

    IF p_payload ? 'subject_id' THEN
        v_subject_id := NULLIF(BTRIM(p_payload->>'subject_id'), '')::UUID;
    ELSIF p_payload ? 'subject_name' AND NULLIF(BTRIM(p_payload->>'subject_name'), '') IS NOT NULL THEN
        SELECT id INTO v_subject_id FROM public.academic_subjects
        WHERE school_id = p_school_id AND LOWER(name) = LOWER(BTRIM(p_payload->>'subject_name')) AND deleted_at IS NULL LIMIT 1;
    ELSE
        v_subject_id := v_old.subject_id;
    END IF;

    v_due_date := CASE WHEN p_payload ? 'due_date' THEN NULLIF(p_payload->>'due_date', '')::DATE ELSE v_old.due_date END;
    v_start_date := CASE WHEN p_payload ? 'start_date' THEN NULLIF(p_payload->>'start_date', '')::DATE ELSE v_old.start_date END;
    v_is_class_wide := COALESCE((p_payload->>'is_class_wide')::BOOLEAN, v_assignment_mode = 'CLASS_SECTION', v_old.is_class_wide, FALSE);
    v_max_marks := COALESCE((p_payload->>'max_marks')::NUMERIC, v_old.max_marks, 0);
    v_academic_session := public.fn_ra_resolve_fy_from_dates(v_start_date, v_due_date, COALESCE(NULLIF(BTRIM(p_payload->>'academic_session'), ''), v_old.academic_session));
    v_counts_toward_result := COALESCE((p_payload->>'counts_toward_result')::BOOLEAN, v_old.counts_toward_result, TRUE);
    v_xp_reward := GREATEST(0, COALESCE((p_payload->>'xp_reward')::INT, v_old.xp_reward, 0));

    IF p_payload ? 'team_name' OR p_payload ? 'team_id' THEN
        IF p_payload ? 'team_id' AND NULLIF(p_payload->>'team_id', '') IS NOT NULL THEN
            v_team_id := (p_payload->>'team_id')::UUID;
            SELECT name INTO v_team_name FROM public.work_teams WHERE id = v_team_id LIMIT 1;
        ELSIF p_payload ? 'team_name' THEN
            IF UPPER(BTRIM(p_payload->>'team_name')) IN ('NONE', 'NULL', 'UNASSIGN', 'UNASSIGNED', 'ALL', 'NO TEAM', '') THEN
                v_team_id := NULL;
                v_team_name := NULL;
            ELSE
                SELECT id, name INTO v_team_id, v_team_name
                FROM public.work_teams
                WHERE school_id = p_school_id AND LOWER(name) = LOWER(BTRIM(p_payload->>'team_name'))
                LIMIT 1;
                IF v_team_name IS NULL THEN v_team_name := BTRIM(p_payload->>'team_name'); END IF;
            END IF;
        END IF;
        v_team_updated := TRUE;
    END IF;

    v_story_points := COALESCE((p_payload->>'story_points')::NUMERIC, v_old.story_points, 0);
    v_estimated_hours := COALESCE((p_payload->>'estimated_hours')::NUMERIC, v_old.estimated_hours, 0);
    v_remaining_hours := COALESCE((p_payload->>'remaining_hours')::NUMERIC, v_old.remaining_hours, 0);
    v_actual_hours := COALESCE((p_payload->>'actual_hours')::NUMERIC, (p_payload->>'completed_hours')::NUMERIC, v_old.actual_hours, 0);

    IF v_status IN ('COMPLETED', 'RESOLVED') THEN
        v_progress := 100;
        v_remaining_hours := 0;
    ELSIF (v_actual_hours + v_remaining_hours) > 0 THEN
        v_progress := ROUND((v_actual_hours / (v_actual_hours + v_remaining_hours)) * 100);
    ELSIF v_estimated_hours > 0 AND v_remaining_hours > 0 THEN
        v_progress := ROUND(((v_estimated_hours - v_remaining_hours) / v_estimated_hours) * 100);
    ELSE
        v_progress := COALESCE((p_payload->>'progress_percentage')::INT, v_old.progress_percentage, 0);
    END IF;
    v_progress := LEAST(GREATEST(v_progress, 0), 100);

    UPDATE public.work_items
    SET title = v_title,
        description = v_desc,
        status = v_status,
        priority = v_priority,
        category = v_category,
        work_type = v_work_type,
        board_id = v_board_id,
        sprint_id = v_sprint_id,
        parent_id = v_parent_id,
        assignment_mode = v_assignment_mode,
        target_role = v_target_role,
        class_id = v_class_id,
        section_id = v_section_id,
        subject_id = v_subject_id,
        is_class_wide = v_is_class_wide,
        max_marks = v_max_marks,
        academic_session = v_academic_session,
        term_code = NULL,
        counts_toward_result = v_counts_toward_result,
        xp_reward = v_xp_reward,
        team_id = CASE WHEN v_team_updated THEN v_team_id ELSE v_old.team_id END,
        team_name = CASE WHEN v_team_updated THEN v_team_name ELSE v_old.team_name END,
        story_points = v_story_points,
        estimated_hours = v_estimated_hours,
        remaining_hours = v_remaining_hours,
        actual_hours = v_actual_hours,
        progress_percentage = v_progress,
        due_date = v_due_date,
        start_date = v_start_date,
        updated_at = NOW(),
        updated_by = p_actor_id
    WHERE id = p_item_id;

    IF UPPER(v_old.status) != v_status THEN
        INSERT INTO public.work_item_activity_logs (work_item_id, school_id, actor_id, action_type, field_name, old_value, new_value, message)
        VALUES (p_item_id, p_school_id, p_actor_id, 'STATUS_CHANGE', 'status', v_old.status, v_status, v_actor_name || ' changed status from ' || v_old.status || ' to ' || v_status);
    END IF;

    IF p_payload ? 'assignee_ids' AND jsonb_typeof(p_payload->'assignee_ids') = 'array' THEN
        DELETE FROM public.work_item_assignees WHERE work_item_id = p_item_id;
        FOR v_assignee_id IN SELECT jsonb_array_elements_text(p_payload->'assignee_ids') LOOP
            IF v_assignee_id IS NOT NULL AND BTRIM(v_assignee_id) != '' THEN
                INSERT INTO public.work_item_assignees (id, work_item_id, user_id, role_type)
                VALUES (uuid_generate_v4(), p_item_id, v_assignee_id::UUID, 'PRIMARY') ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
        SELECT STRING_AGG(p.full_name, ', ' ORDER BY a.assigned_at ASC)
        INTO v_assignee_names
        FROM public.work_item_assignees a JOIN public.profiles p ON p.id = a.user_id
        WHERE a.work_item_id = p_item_id;
        INSERT INTO public.work_item_activity_logs (work_item_id, school_id, actor_id, action_type, field_name, new_value, message)
        VALUES (p_item_id, p_school_id, p_actor_id, 'ASSIGNEE_CHANGE', 'assignee_ids', COALESCE(v_assignee_names, 'Unassigned'), v_actor_name || ' updated assignees to ' || COALESCE(v_assignee_names, 'Unassigned'));
    END IF;

    IF p_payload ? 'labels' AND jsonb_typeof(p_payload->'labels') = 'array' THEN
        DELETE FROM public.work_item_labels WHERE work_item_id = p_item_id;
        FOR v_label_str IN SELECT jsonb_array_elements_text(p_payload->'labels') LOOP
            IF v_label_str IS NOT NULL AND BTRIM(v_label_str) != '' THEN
                INSERT INTO public.work_item_labels (id, work_item_id, label)
                VALUES (uuid_generate_v4(), p_item_id, BTRIM(v_label_str)) ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
    END IF;

    RETURN public.sp_get_work_item_detail(p_item_id);
END;
$function$;

-- 4. Eligible Assessments Selector with Class > Section > Subject Weightage Match
CREATE OR REPLACE FUNCTION public.fn_ra_list_eligible_assessments_for_results(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT '2026-27',
    p_term_code TEXT DEFAULT 'ALL',
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_academic_year), '2026-27');
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', a.id,
        'assessment_code', a.assessment_code,
        'title', a.title,
        'assessment_source', a.assessment_source,
        'assessment_type_code', a.assessment_type_code,
        'type_label', COALESCE(tc.type_name, a.assessment_type_code),
        'academic_year', a.academic_year,
        'class_name', a.class_name,
        'section_name', a.section_name,
        'subject_name', a.subject_name,
        'max_marks', a.max_marks,
        'weightage_pct', COALESCE(wr.weightage_pct, tc.default_weightage, a.weightage_pct, 10.0),
        'is_weightage_included', (
            COALESCE(wr.is_included, tc.include_in_final, TRUE)
            AND COALESCE(wr.weightage_pct, tc.default_weightage, a.weightage_pct, 10.0) > 0
        ),
        'assessment_date', a.assessment_date,
        'evaluation_status', a.evaluation_status,
        'evaluated_students', (SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.obtained_marks IS NOT NULL)
    ) ORDER BY a.assessment_source, a.assessment_date DESC NULLS LAST, a.title), '[]'::jsonb)
    INTO v_items
    FROM public.ra_assessments a
    LEFT JOIN public.ra_assessment_type_configs tc
        ON tc.school_id = a.school_id AND tc.type_code = a.assessment_type_code
    LEFT JOIN LATERAL (
        SELECT w.weightage_pct, w.is_included
        FROM public.ra_weightage_rules w
        WHERE w.school_id = a.school_id
          AND w.assessment_type_code = a.assessment_type_code
          AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = a.academic_year)
          AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(a.class_name))
          AND (w.section_name IS NULL OR UPPER(w.section_name) IN ('ALL', 'ALL SECTIONS', '')
               OR LOWER(w.section_name) = LOWER(a.section_name)
               OR LOWER(a.section_name) LIKE '%' || LOWER(w.section_name))
          AND (w.subject_name IS NULL OR UPPER(w.subject_name) IN ('ALL', 'ALL SUBJECTS') OR LOWER(w.subject_name) = LOWER(a.subject_name))
        ORDER BY
            CASE WHEN LOWER(COALESCE(w.subject_name, '')) = LOWER(a.subject_name) THEN 0 ELSE 1 END,
            CASE WHEN LOWER(COALESCE(w.section_name, '')) NOT IN ('all', 'all sections', '') THEN 0 ELSE 1 END,
            CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(a.class_name) THEN 0 ELSE 1 END,
            w.sort_order ASC NULLS LAST
        LIMIT 1
    ) wr ON TRUE
    WHERE a.school_id = p_school_id
      AND COALESCE(a.is_archived, FALSE) = FALSE
      AND COALESCE(a.counts_toward_result, TRUE) = TRUE
      AND a.academic_year = v_fy
      AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(a.class_name) = LOWER(p_class_name))
      AND (p_section_name IS NULL OR BTRIM(p_section_name) IN ('', 'All', 'ALL') OR a.section_name IN ('All', p_section_name) OR LOWER(a.section_name) = LOWER(p_section_name));

    RETURN jsonb_build_object(
        'academic_year', v_fy,
        'items', v_items
    );
END;
$function$;

-- 5. Consolidate Per-Term Duplicate Results -> Single Authoritative FY ('ALL') Result per Student
DO $$
DECLARE
    v_dup RECORD;
    v_keep_id UUID;
BEGIN
    -- For every (school_id, student_id, academic_year) that has non-'ALL' rows
    FOR v_dup IN
        SELECT DISTINCT school_id, student_id, academic_year
        FROM public.ra_student_results
        WHERE term_code <> 'ALL'
    LOOP
        SELECT id INTO v_keep_id
        FROM public.ra_student_results
        WHERE school_id = v_dup.school_id AND student_id = v_dup.student_id
          AND academic_year = v_dup.academic_year AND term_code = 'ALL' AND assessment_type_code = 'ALL'
        LIMIT 1;

        IF v_keep_id IS NULL THEN
            UPDATE public.ra_student_results
            SET term_code = 'ALL'
            WHERE id = (
                SELECT id FROM public.ra_student_results
                WHERE school_id = v_dup.school_id AND student_id = v_dup.student_id
                  AND academic_year = v_dup.academic_year AND assessment_type_code = 'ALL'
                ORDER BY is_published DESC, current_version_no DESC, updated_at DESC
                LIMIT 1
            )
            RETURNING id INTO v_keep_id;
        END IF;

        IF v_keep_id IS NOT NULL THEN
            -- Transfer any publish metadata if missing on v_keep_id
            UPDATE public.ra_student_results k
            SET is_published = COALESCE(k.is_published, FALSE) OR EXISTS (
                    SELECT 1 FROM public.ra_student_results o
                    WHERE o.school_id = v_dup.school_id AND o.student_id = v_dup.student_id
                      AND o.academic_year = v_dup.academic_year AND o.is_published = TRUE
                ),
                current_version_no = GREATEST(
                    k.current_version_no,
                    COALESCE((
                        SELECT MAX(o.current_version_no)
                        FROM public.ra_student_results o
                        WHERE o.school_id = v_dup.school_id AND o.student_id = v_dup.student_id
                          AND o.academic_year = v_dup.academic_year
                    ), 1)
                )
            WHERE k.id = v_keep_id;

            -- Delete non-'ALL' duplicate result rows cleanly (recalculation right below rebuilds exact FY marks)
            DELETE FROM public.ra_student_results
            WHERE school_id = v_dup.school_id AND student_id = v_dup.student_id
              AND academic_year = v_dup.academic_year AND term_code <> 'ALL';
        END IF;
    END LOOP;
END $$;

-- 6. Upgrade fn_ra_recalculate_results: Consolidated FY Results + Class>Section>Subject 0% Weightage Exclusion + Real Global Refresh
CREATE OR REPLACE FUNCTION public.fn_ra_recalculate_results(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT '2026-27'::TEXT,
    p_term_code TEXT DEFAULT 'ALL'::TEXT,
    p_class_name TEXT DEFAULT NULL::TEXT,
    p_section_name TEXT DEFAULT NULL::TEXT,
    p_create_revision BOOLEAN DEFAULT FALSE,
    p_revision_reason TEXT DEFAULT 'Automated result generation'::TEXT,
    p_actor_id UUID DEFAULT NULL::UUID,
    p_included_assessment_ids UUID[] DEFAULT NULL::UUID[]
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_academic_year), '2026-27');
    v_term_key TEXT := 'ALL';
    v_settings JSONB;
    v_min_pass NUMERIC;
    v_scheme_id UUID;
    v_scheme_ver INTEGER := 1;
    v_student RECORD;
    v_subjects JSONB;
    v_tot_obt NUMERIC;
    v_tot_max NUMERIC;
    v_pct NUMERIC;
    v_grade_obj JSONB;
    v_res_status TEXT;
    v_res_id UUID;
    v_existing public.ra_student_results%ROWTYPE;
    v_ver_no INTEGER;
    v_processed INTEGER := 0;
    v_calc_snapshot JSONB;
BEGIN
    SELECT general_settings INTO v_settings FROM public.ra_module_settings WHERE school_id = p_school_id LIMIT 1;
    v_min_pass := COALESCE((v_settings ->> 'min_pass_percentage')::NUMERIC, 40.0);

    SELECT id, COALESCE(version, 1) INTO v_scheme_id, v_scheme_ver
    FROM public.exam_grading_schemes
    WHERE school_id = p_school_id AND is_default = TRUE
    ORDER BY created_at DESC LIMIT 1;

    v_calc_snapshot := COALESCE(v_settings, '{}'::jsonb) || jsonb_build_object(
        'weightage_applied', TRUE,
        'term_scope', v_term_key,
        'included_assessment_ids', COALESCE(to_jsonb(p_included_assessment_ids), 'null'::jsonb)
    );

    -- Iterate over ALL students having marks in scope OR existing FY result rows in scope (so exclusions/0% weightage always update!)
    FOR v_student IN
        SELECT DISTINCT student_id, class_name, section_name
        FROM (
            SELECT p.id AS student_id,
                   COALESCE(ac.name, p.class, 'Class 10') AS class_name,
                   COALESCE(sec.name, 'A') AS section_name
            FROM public.profiles p
            JOIN public.ra_student_marks sm ON sm.student_id = p.id
            JOIN public.ra_assessments a ON a.id = sm.assessment_id
            LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
            LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
            LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
            WHERE p.school_id = p_school_id
              AND a.school_id = p_school_id AND a.is_archived = FALSE
              AND COALESCE(a.counts_toward_result, TRUE) = TRUE
              AND a.academic_year = v_fy
              AND (p_included_assessment_ids IS NULL OR a.id = ANY(p_included_assessment_ids))
              AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(a.class_name) = LOWER(p_class_name))
              AND (p_section_name IS NULL OR BTRIM(p_section_name) IN ('', 'All', 'ALL')
                   OR a.section_name IN ('All', p_section_name) OR LOWER(a.section_name) = LOWER(p_section_name))

            UNION

            SELECT r.student_id, r.class_name, r.section_name
            FROM public.ra_student_results r
            WHERE r.school_id = p_school_id
              AND r.academic_year = v_fy
              AND r.term_code = v_term_key
              AND r.assessment_type_code = 'ALL'
              AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(r.class_name) = LOWER(p_class_name))
              AND (p_section_name IS NULL OR BTRIM(p_section_name) IN ('', 'All', 'ALL')
                   OR LOWER(r.section_name) = LOWER(p_section_name) OR LOWER(r.section_name) LIKE '%' || LOWER(p_section_name))
        ) target_students
    LOOP
        SELECT * INTO v_existing
        FROM public.ra_student_results
        WHERE school_id = p_school_id AND student_id = v_student.student_id
          AND academic_year = v_fy AND term_code = v_term_key
          AND assessment_type_code = 'ALL';

        IF v_existing.id IS NOT NULL AND v_existing.is_published = TRUE AND NOT p_create_revision THEN
            CONTINUE;
        END IF;

        -- Compute weightage-adjusted breakdown per subject across Class > Section > Subject rules (excluding 0% / is_included=false)
        WITH raw_type_agg AS (
            SELECT
                BTRIM(a.subject_name) AS sub_name,
                a.assessment_type_code AS type_code,
                SUM(COALESCE(sm.final_marks, 0)) FILTER (WHERE COALESCE(sm.attendance_status, 'PRESENT') = 'PRESENT') AS raw_obt,
                SUM(a.max_marks) FILTER (WHERE COALESCE(sm.attendance_status, 'PRESENT') <> 'EXEMPTED') AS raw_max,
                AVG(a.weightage_pct) AS avg_ass_wt,
                tc.default_weightage AS tc_default_wt,
                tc.include_in_final AS tc_include_final
            FROM public.ra_assessments a
            JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = v_student.student_id
            LEFT JOIN public.ra_assessment_type_configs tc ON tc.school_id = a.school_id AND tc.type_code = a.assessment_type_code
            WHERE a.school_id = p_school_id AND a.is_archived = FALSE
              AND COALESCE(a.counts_toward_result, TRUE) = TRUE
              AND a.academic_year = v_fy
              AND (p_included_assessment_ids IS NULL OR a.id = ANY(p_included_assessment_ids))
            GROUP BY BTRIM(a.subject_name), a.assessment_type_code, tc.default_weightage, tc.include_in_final
        ),
        resolved_type_agg AS (
            SELECT
                rta.sub_name,
                rta.type_code,
                rta.raw_obt,
                rta.raw_max,
                COALESCE(wr.weightage_pct, rta.tc_default_wt, rta.avg_ass_wt, 10.0) AS wt_pct,
                COALESCE(wr.is_included, rta.tc_include_final, TRUE) AS type_included
            FROM raw_type_agg rta
            LEFT JOIN LATERAL (
                SELECT w.weightage_pct, w.is_included
                FROM public.ra_weightage_rules w
                WHERE w.school_id = p_school_id
                  AND w.assessment_type_code = rta.type_code
                  AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
                  AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_student.class_name))
                  AND (w.section_name IS NULL OR UPPER(w.section_name) IN ('ALL', 'ALL SECTIONS', '')
                       OR LOWER(w.section_name) = LOWER(v_student.section_name)
                       OR LOWER(v_student.section_name) LIKE '%' || LOWER(w.section_name))
                  AND (w.subject_name IS NULL OR UPPER(w.subject_name) IN ('ALL', 'ALL SUBJECTS') OR LOWER(w.subject_name) = LOWER(rta.sub_name))
                ORDER BY
                    CASE WHEN LOWER(COALESCE(w.subject_name, '')) = LOWER(rta.sub_name) THEN 0 ELSE 1 END,
                    CASE WHEN LOWER(COALESCE(w.section_name, '')) NOT IN ('all', 'all sections', '') THEN 0 ELSE 1 END,
                    CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_student.class_name) THEN 0 ELSE 1 END,
                    w.sort_order ASC NULLS LAST
                LIMIT 1
            ) wr ON TRUE
        ),
        filtered_type_agg AS (
            SELECT *,
                   CASE WHEN COALESCE(raw_max, 0) > 0 THEN (COALESCE(raw_obt, 0) / raw_max) * 100.0 ELSE 0 END AS raw_pct
            FROM resolved_type_agg
            WHERE COALESCE(type_included, TRUE) = TRUE
              AND COALESCE(wt_pct, 0) > 0
              AND COALESCE(raw_max, 0) > 0
        ),
        subj_agg AS (
            SELECT
                sub_name,
                ROUND(SUM(COALESCE(raw_obt, 0)), 2) AS raw_obt,
                ROUND(SUM(COALESCE(raw_max, 0)), 2) AS raw_max,
                ROUND(SUM(raw_pct * wt_pct) / SUM(wt_pct), 2) AS weighted_pct,
                ROUND(SUM(wt_pct), 2) AS total_weightage_used
            FROM filtered_type_agg
            GROUP BY sub_name
        )
        SELECT
            COALESCE(jsonb_agg(jsonb_build_object(
                'subject_name', sub_name,
                'obtained_marks', weighted_pct,
                'max_marks', 100.0,
                'raw_obtained_marks', raw_obt,
                'raw_max_marks', raw_max,
                'weightage_used', total_weightage_used,
                'percentage', weighted_pct,
                'grade', (public.fn_ra_resolve_grade(p_school_id, weighted_pct, v_scheme_id) ->> 'grade'),
                'grade_point', COALESCE((public.fn_ra_resolve_grade(p_school_id, weighted_pct, v_scheme_id) ->> 'grade_point')::NUMERIC, 0),
                'is_pass', weighted_pct >= v_min_pass
            ) ORDER BY sub_name), '[]'::jsonb),
            COALESCE(ROUND(SUM(weighted_pct), 2), 0),
            COALESCE(COUNT(*) * 100.0, 0)
        INTO v_subjects, v_tot_obt, v_tot_max
        FROM subj_agg;

        IF v_tot_max <= 0 THEN
            IF v_existing.id IS NOT NULL THEN
                v_ver_no := v_existing.current_version_no + CASE WHEN p_create_revision OR v_existing.is_published THEN 1 ELSE 0 END;
                UPDATE public.ra_student_results
                SET total_max_marks = 0,
                    total_obtained_marks = 0,
                    percentage = 0,
                    grade = '-',
                    grade_point = 0,
                    cgpa = 0,
                    result_status = 'WITHHELD',
                    promotion_status = 'PENDING_EVALUATION',
                    subject_breakdown = '[]'::jsonb,
                    calculation_config_snapshot = v_calc_snapshot,
                    current_version_no = v_ver_no,
                    approval_status = CASE WHEN v_existing.is_published THEN 'REVISED' ELSE approval_status END,
                    updated_by = p_actor_id,
                    updated_at = NOW()
                WHERE id = v_existing.id;
                v_processed := v_processed + 1;
            END IF;
            CONTINUE;
        END IF;

        v_pct := ROUND((v_tot_obt / v_tot_max) * 100.0, 2);
        v_grade_obj := public.fn_ra_resolve_grade(p_school_id, v_pct, v_scheme_id);
        v_res_status := CASE
            WHEN v_pct >= 75 THEN 'DISTINCTION'
            WHEN v_pct >= v_min_pass THEN 'PASS'
            ELSE 'FAIL'
        END;

        IF v_existing.id IS NULL THEN
            v_ver_no := 1;
            INSERT INTO public.ra_student_results (
                school_id, student_id, academic_year, term_code, assessment_type_code,
                class_name, section_name, total_max_marks, total_obtained_marks, percentage,
                grade, grade_point, cgpa, result_status, promotion_status,
                subject_breakdown, calculation_config_snapshot, grading_scheme_id, grading_scheme_version,
                approval_status, current_version_no, created_by, updated_by
            ) VALUES (
                p_school_id, v_student.student_id, v_fy, v_term_key, 'ALL',
                v_student.class_name, v_student.section_name, v_tot_max, v_tot_obt, v_pct,
                v_grade_obj ->> 'grade', (v_grade_obj ->> 'grade_point')::NUMERIC, (v_grade_obj ->> 'grade_point')::NUMERIC,
                v_res_status,
                CASE WHEN v_res_status = 'FAIL' THEN 'REMEDIAL_REQUIRED' ELSE 'PROMOTED / ELIGIBLE' END,
                v_subjects, v_calc_snapshot, v_scheme_id, v_scheme_ver,
                'DRAFT', 1, p_actor_id, p_actor_id
            ) RETURNING id INTO v_res_id;
        ELSE
            v_ver_no := v_existing.current_version_no + CASE WHEN p_create_revision OR v_existing.is_published THEN 1 ELSE 0 END;
            UPDATE public.ra_student_results
            SET class_name = v_student.class_name,
                section_name = v_student.section_name,
                total_max_marks = v_tot_max,
                total_obtained_marks = v_tot_obt,
                percentage = v_pct,
                grade = v_grade_obj ->> 'grade',
                grade_point = (v_grade_obj ->> 'grade_point')::NUMERIC,
                cgpa = (v_grade_obj ->> 'grade_point')::NUMERIC,
                result_status = v_res_status,
                promotion_status = CASE WHEN v_res_status = 'FAIL' THEN 'REMEDIAL_REQUIRED' ELSE 'PROMOTED / ELIGIBLE' END,
                subject_breakdown = v_subjects,
                calculation_config_snapshot = v_calc_snapshot,
                current_version_no = v_ver_no,
                approval_status = CASE WHEN v_existing.is_published THEN 'REVISED' ELSE approval_status END,
                updated_by = p_actor_id,
                updated_at = NOW()
            WHERE id = v_existing.id
            RETURNING id INTO v_res_id;
        END IF;

        INSERT INTO public.ra_student_result_versions (
            result_id, school_id, student_id, version_no,
            total_max_marks, total_obtained_marks, percentage, grade, grade_point,
            result_status, subject_breakdown, calculation_config_snapshot,
            revision_reason, created_by
        ) VALUES (
            v_res_id, p_school_id, v_student.student_id, v_ver_no,
            v_tot_max, v_tot_obt, v_pct, v_grade_obj ->> 'grade', (v_grade_obj ->> 'grade_point')::NUMERIC,
            v_res_status, v_subjects, v_calc_snapshot,
            p_revision_reason, p_actor_id
        ) ON CONFLICT (result_id, version_no) DO UPDATE
        SET total_max_marks = EXCLUDED.total_max_marks,
            total_obtained_marks = EXCLUDED.total_obtained_marks,
            percentage = EXCLUDED.percentage,
            grade = EXCLUDED.grade,
            subject_breakdown = EXCLUDED.subject_breakdown,
            calculation_config_snapshot = EXCLUDED.calculation_config_snapshot,
            revision_reason = EXCLUDED.revision_reason;

        v_processed := v_processed + 1;
    END LOOP;

    WITH ranked AS (
        SELECT id,
               DENSE_RANK() OVER (PARTITION BY class_name ORDER BY percentage DESC) AS cr,
               DENSE_RANK() OVER (PARTITION BY class_name, section_name ORDER BY percentage DESC) AS sr
        FROM public.ra_student_results
        WHERE school_id = p_school_id AND academic_year = v_fy
          AND term_code = v_term_key
          AND assessment_type_code = 'ALL'
          AND total_max_marks > 0
    )
    UPDATE public.ra_student_results r
    SET class_rank = rk.cr, section_rank = rk.sr
    FROM ranked rk WHERE rk.id = r.id;

    RETURN jsonb_build_object('recalculated_students', v_processed, 'academic_year', v_fy, 'term_code', v_term_key);
END;
$function$;

-- 7. Upgrade fn_ra_get_result_detail: Exclude 0% weightage types globally and per Class>Section>Subject, ASCII '-' safe, no XP clutter needed on final sheet
CREATE OR REPLACE FUNCTION public.fn_ra_get_result_detail(p_school_id UUID, p_result_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_res RECORD;
    v_versions JSONB;
    v_revals JSONB;
    v_remedial JSONB;
    v_school JSONB;
    v_class_id UUID;
    v_section_id UUID;
    v_fy TEXT;
    v_scheme_id UUID;
    v_min_pass NUMERIC := 40.0;
    v_included_ids UUID[] := NULL;
    v_columns JSONB;
    v_rows JSONB;
BEGIN
    SELECT r.*, p.full_name AS student_name, p.admission_number, p.email, p.roll_number,
           p.father_name, p.mother_name, p.date_of_birth, COALESCE(p.avatar_url, '') AS avatar_url
    INTO v_res
    FROM public.ra_student_results r
    JOIN public.profiles p ON p.id = r.student_id
    WHERE r.id = p_result_id AND r.school_id = p_school_id;

    IF v_res.id IS NULL THEN
        RAISE EXCEPTION 'Student result record not found.';
    END IF;

    v_fy := COALESCE(public.fn_ra_normalize_fy(v_res.academic_year), '2026-27');
    v_scheme_id := v_res.grading_scheme_id;

    SELECT COALESCE((general_settings ->> 'min_pass_percentage')::NUMERIC, 40.0)
    INTO v_min_pass
    FROM public.ra_module_settings WHERE school_id = p_school_id LIMIT 1;

    IF v_res.calculation_config_snapshot ? 'included_assessment_ids'
       AND jsonb_typeof(v_res.calculation_config_snapshot -> 'included_assessment_ids') = 'array' THEN
        SELECT ARRAY(
            SELECT (elem #>> '{}')::UUID
            FROM jsonb_array_elements(v_res.calculation_config_snapshot -> 'included_assessment_ids') elem
        ) INTO v_included_ids;
    END IF;

    SELECT sca.class_id, sca.section_id
    INTO v_class_id, v_section_id
    FROM public.student_class_assignments sca
    WHERE sca.student_id = v_res.student_id AND sca.school_id = p_school_id
      AND COALESCE(sca.status, 'ACTIVE') = 'ACTIVE'
    ORDER BY sca.assigned_at DESC NULLS LAST
    LIMIT 1;

    IF v_class_id IS NULL THEN
        SELECT id INTO v_class_id FROM public.academic_classes
        WHERE school_id = p_school_id AND LOWER(name) = LOWER(v_res.class_name) AND deleted_at IS NULL LIMIT 1;
    END IF;
    IF v_section_id IS NULL THEN
        SELECT id INTO v_section_id FROM public.academic_sections
        WHERE school_id = p_school_id AND (v_class_id IS NULL OR class_id = v_class_id)
          AND (LOWER(name) = LOWER(v_res.section_name) OR LOWER(v_res.section_name) LIKE '%' || LOWER(name))
          AND deleted_at IS NULL
        LIMIT 1;
    END IF;

    SELECT jsonb_build_object('id', id, 'name', name, 'address', COALESCE(address, ''), 'phone', COALESCE(phone, ''))
    INTO v_school FROM public.schools WHERE id = p_school_id;

    SELECT COALESCE(jsonb_agg(row_to_json(v)::jsonb ORDER BY v.version_no DESC), '[]'::jsonb)
    INTO v_versions
    FROM public.ra_student_result_versions v WHERE v.result_id = v_res.id;

    SELECT COALESCE(jsonb_agg(row_to_json(rv)::jsonb ORDER BY rv.submitted_at DESC), '[]'::jsonb)
    INTO v_revals
    FROM public.ra_revaluation_requests rv WHERE rv.student_id = v_res.student_id AND rv.school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(row_to_json(ra)::jsonb ORDER BY ra.created_at DESC), '[]'::jsonb)
    INTO v_remedial
    FROM public.ra_remedial_assignments ra WHERE ra.student_id = v_res.student_id AND ra.school_id = p_school_id;

    WITH assigned_subs AS (
        SELECT DISTINCT ON (LOWER(BTRIM(s.name)))
               s.id AS subject_id,
               BTRIM(s.name) AS subject_name,
               COALESCE(s.code, '') AS subject_code,
               TRUE AS is_assigned
        FROM public.class_subject_assignments csa
        JOIN public.academic_subjects s ON s.id = csa.subject_id AND s.deleted_at IS NULL
        WHERE csa.school_id = p_school_id
          AND v_class_id IS NOT NULL
          AND csa.class_id = v_class_id
          AND (csa.section_id IS NULL OR v_section_id IS NULL OR csa.section_id = v_section_id)
          AND UPPER(COALESCE(csa.status, 'ACTIVE')) = 'ACTIVE'
          AND UPPER(COALESCE(s.status, 'ACTIVE')) = 'ACTIVE'
          AND (csa.academic_year IS NULL OR public.fn_ra_normalize_fy(csa.academic_year) = v_fy)
        ORDER BY LOWER(BTRIM(s.name))
    ),
    evaluated_marks AS (
        SELECT
            a.id AS assessment_id,
            BTRIM(a.subject_name) AS subject_name,
            a.assessment_type_code AS type_code,
            COALESCE(sm.final_marks, 0) AS final_marks,
            a.max_marks,
            COALESCE(sm.attendance_status, 'PRESENT') AS attendance_status
        FROM public.ra_assessments a
        JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = v_res.student_id
        WHERE a.school_id = p_school_id
          AND a.is_archived = FALSE
          AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND a.academic_year = v_fy
          AND (v_included_ids IS NULL OR a.id = ANY(v_included_ids))
    ),
    all_subs AS (
        SELECT DISTINCT ON (LOWER(subject_name))
               subject_id, subject_name, subject_code, is_assigned
        FROM (
            SELECT subject_id, subject_name, subject_code, is_assigned, 0 AS prio FROM assigned_subs
            UNION ALL
            SELECT NULL::UUID AS subject_id, subject_name, '' AS subject_code, FALSE AS is_assigned, 1 AS prio FROM evaluated_marks
        ) u
        WHERE BTRIM(COALESCE(subject_name, '')) <> ''
        ORDER BY LOWER(subject_name), prio ASC
    ),
    col_types AS (
        SELECT tc.type_code, tc.label, tc.weightage_pct, tc.sort_order
        FROM (
            SELECT DISTINCT ON (t.type_code)
                   t.type_code,
                   t.type_name AS label,
                   COALESCE(wr.weightage_pct, t.default_weightage, 0) AS weightage_pct,
                   COALESCE(wr.is_included, t.include_in_final, TRUE) AS type_included,
                   COALESCE(t.sort_order, 99) AS sort_order
            FROM public.ra_assessment_type_configs t
            LEFT JOIN LATERAL (
                SELECT w.weightage_pct, w.is_included
                FROM public.ra_weightage_rules w
                WHERE w.school_id = p_school_id AND w.assessment_type_code = t.type_code
                  AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
                  AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_res.class_name))
                  AND (w.section_name IS NULL OR UPPER(w.section_name) IN ('ALL', 'ALL SECTIONS', '')
                       OR LOWER(w.section_name) = LOWER(v_res.section_name)
                       OR LOWER(v_res.section_name) LIKE '%' || LOWER(w.section_name))
                  AND UPPER(COALESCE(w.subject_name, 'All Subjects')) IN ('ALL', 'ALL SUBJECTS')
                ORDER BY
                    CASE WHEN LOWER(COALESCE(w.section_name, '')) NOT IN ('all', 'all sections', '') THEN 0 ELSE 1 END,
                    CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_res.class_name) THEN 0 ELSE 1 END,
                    w.sort_order ASC NULLS LAST
                LIMIT 1
            ) wr ON TRUE
            WHERE t.school_id = p_school_id
              AND (UPPER(t.status) = 'ACTIVE' OR EXISTS (SELECT 1 FROM evaluated_marks em WHERE em.type_code = t.type_code))
        ) tc
        -- Strictly hide 0% weightage or excluded assessment types!
        WHERE tc.weightage_pct > 0 AND tc.type_included = TRUE
    ),
    cell_agg AS (
        SELECT
            BTRIM(em.subject_name) AS sub_name,
            LOWER(em.subject_name) AS sub_key,
            em.type_code,
            ROUND(SUM(em.final_marks) FILTER (WHERE em.attendance_status = 'PRESENT'), 2) AS raw_obt,
            ROUND(SUM(em.max_marks) FILTER (WHERE em.attendance_status <> 'EXEMPTED'), 2) AS raw_max,
            COUNT(*) AS cnt,
            BOOL_OR(em.attendance_status = 'ABSENT') AS any_absent
        FROM evaluated_marks em
        GROUP BY BTRIM(em.subject_name), LOWER(em.subject_name), em.type_code
    ),
    cell_weighted AS (
        SELECT
            c.sub_key,
            c.type_code,
            COALESCE(c.raw_obt, 0) AS raw_obt,
            COALESCE(c.raw_max, 0) AS raw_max,
            c.cnt,
            c.any_absent,
            COALESCE(sub_wr.weightage_pct, ct.weightage_pct, 0) AS wt_pct,
            COALESCE(sub_wr.is_included, TRUE) AS cell_included,
            CASE WHEN COALESCE(c.raw_max, 0) > 0 THEN ROUND((COALESCE(c.raw_obt, 0) / c.raw_max) * 100.0, 2) ELSE 0 END AS pct,
            CASE WHEN COALESCE(c.raw_max, 0) > 0 AND COALESCE(sub_wr.weightage_pct, ct.weightage_pct, 0) > 0
                 THEN ROUND(((COALESCE(c.raw_obt, 0) / c.raw_max) * COALESCE(sub_wr.weightage_pct, ct.weightage_pct, 0)), 2)
                 ELSE 0 END AS weighted_marks
        FROM cell_agg c
        JOIN col_types ct ON ct.type_code = c.type_code
        LEFT JOIN LATERAL (
            SELECT w.weightage_pct, w.is_included
            FROM public.ra_weightage_rules w
            WHERE w.school_id = p_school_id AND w.assessment_type_code = c.type_code
              AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
              AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_res.class_name))
              AND (w.section_name IS NULL OR UPPER(w.section_name) IN ('ALL', 'ALL SECTIONS', '')
                   OR LOWER(w.section_name) = LOWER(v_res.section_name)
                   OR LOWER(v_res.section_name) LIKE '%' || LOWER(w.section_name))
              AND (w.subject_name IS NULL OR UPPER(w.subject_name) IN ('ALL', 'ALL SUBJECTS') OR LOWER(w.subject_name) = c.sub_key)
            ORDER BY
                CASE WHEN LOWER(COALESCE(w.subject_name, '')) = c.sub_key THEN 0 ELSE 1 END,
                CASE WHEN LOWER(COALESCE(w.section_name, '')) NOT IN ('all', 'all sections', '') THEN 0 ELSE 1 END,
                CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_res.class_name) THEN 0 ELSE 1 END,
                w.sort_order ASC NULLS LAST
            LIMIT 1
        ) sub_wr ON TRUE
    ),
    row_totals AS (
        SELECT
            s.subject_id,
            s.subject_name,
            s.subject_code,
            s.is_assigned,
            COALESCE((
                SELECT jsonb_object_agg(
                    cw.type_code,
                    jsonb_build_object(
                        'raw_obtained', cw.raw_obt,
                        'raw_max', cw.raw_max,
                        'percentage', cw.pct,
                        'weightage_pct', cw.wt_pct,
                        'weighted_score', cw.weighted_marks,
                        'assessments_count', cw.cnt,
                        'any_absent', cw.any_absent
                    )
                )
                FROM cell_weighted cw
                WHERE cw.sub_key = LOWER(s.subject_name)
                  AND cw.wt_pct > 0 AND cw.cell_included = TRUE
            ), '{}'::jsonb) AS cells,
            COALESCE((SELECT SUM(cw.raw_obt) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 0) AS total_raw_obt,
            COALESCE((SELECT SUM(cw.raw_max) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 0) AS total_raw_max,
            (
                SELECT CASE
                    WHEN SUM(cw.wt_pct) FILTER (WHERE cw.raw_max > 0 AND cw.wt_pct > 0 AND cw.cell_included = TRUE) > 0 THEN
                        ROUND(
                            SUM(cw.pct * cw.wt_pct) FILTER (WHERE cw.raw_max > 0 AND cw.wt_pct > 0 AND cw.cell_included = TRUE)
                            / SUM(cw.wt_pct) FILTER (WHERE cw.raw_max > 0 AND cw.wt_pct > 0 AND cw.cell_included = TRUE),
                            2
                        )
                    ELSE NULL
                END
                FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name)
            ) AS final_pct
        FROM all_subs s
    )
    SELECT
        (SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'type_code', ct.type_code,
            'label', ct.label,
            'weightage_pct', ct.weightage_pct
        ) ORDER BY ct.sort_order, ct.label), '[]'::jsonb) FROM col_types ct),
        (SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'subject_id', rt.subject_id,
            'subject_name', rt.subject_name,
            'subject_code', rt.subject_code,
            'is_assigned', rt.is_assigned,
            'cells', rt.cells,
            'raw_obtained', rt.total_raw_obt,
            'raw_max', rt.total_raw_max,
            'percentage', rt.final_pct,
            'grade', CASE WHEN rt.final_pct IS NULL THEN '-'
                          ELSE (public.fn_ra_resolve_grade(p_school_id, rt.final_pct, v_scheme_id) ->> 'grade') END,
            'grade_point', CASE WHEN rt.final_pct IS NULL THEN 0
                                ELSE COALESCE((public.fn_ra_resolve_grade(p_school_id, rt.final_pct, v_scheme_id) ->> 'grade_point')::NUMERIC, 0) END,
            'is_pass', CASE WHEN rt.final_pct IS NULL THEN NULL ELSE rt.final_pct >= v_min_pass END,
            'status', CASE WHEN rt.final_pct IS NULL THEN 'PENDING'
                           WHEN rt.final_pct >= 75 THEN 'DISTINCTION'
                           WHEN rt.final_pct >= v_min_pass THEN 'PASS'
                           ELSE 'FAIL' END
        ) ORDER BY rt.subject_name), '[]'::jsonb) FROM row_totals rt)
    INTO v_columns, v_rows;

    RETURN jsonb_build_object(
        'result', row_to_json(v_res)::jsonb,
        'school', COALESCE(v_school, '{}'::jsonb),
        'marksheet_matrix', jsonb_build_object(
            'academic_year', v_fy,
            'class_name', v_res.class_name,
            'section_name', v_res.section_name,
            'columns', v_columns,
            'rows', v_rows
        ),
        'versions', v_versions,
        'revaluations', v_revals,
        'remedial_history', v_remedial
    );
END;
$function$;

-- 8. Also replace any corrupted non-ASCII '-' / dash grade outputs if any exist & recalculate existing schools cleanly
UPDATE public.ra_assessment_type_configs
SET include_in_final = FALSE
WHERE COALESCE(default_weightage, 0) <= 0;

UPDATE public.ra_weightage_rules
SET is_included = FALSE
WHERE COALESCE(weightage_pct, 0) <= 0;

DO $$
DECLARE
    v_sid UUID;
BEGIN
    FOR v_sid IN SELECT DISTINCT school_id FROM public.ra_student_results LOOP
        PERFORM public.fn_ra_recalculate_results(v_sid, '2026-27', 'ALL', NULL, NULL, TRUE, 'Consolidated FY weighted sync', NULL, NULL);
    END LOOP;
END $$;

COMMIT;
