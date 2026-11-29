-- ============================================================================
-- Migration 612: Deep Work <-> RA Sync, Assignee Edit Fix, Deduplicated FY Results,
--                Include/Exclude Result Calculation, & Weighted Student Marksheet Matrix
-- ============================================================================

BEGIN;

-- 1. Work Items Academic Year, Optional Term, Evaluative Toggle & XP Points
ALTER TABLE public.work_items
    ADD COLUMN IF NOT EXISTS academic_session TEXT DEFAULT '2026-27',
    ADD COLUMN IF NOT EXISTS term_code VARCHAR(40),
    ADD COLUMN IF NOT EXISTS counts_toward_result BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS xp_reward INTEGER NOT NULL DEFAULT 0;

CREATE INDEX IF NOT EXISTS idx_work_items_school_type_ay
    ON public.work_items (school_id, work_type, academic_session)
    WHERE is_archived = FALSE;

-- 2. Live Single Work Item -> RA Assessments Synchronization Function + Trigger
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
    v_term TEXT;
    v_wt NUMERIC;
    v_max_marks NUMERIC;
    v_eval_status TEXT;
    v_existing_id UUID;
BEGIN
    SELECT w.* INTO v_w
    FROM public.work_items w
    WHERE w.id = p_work_item_id;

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
    SELECT COALESCE(full_name, 'Academic Faculty') INTO v_rep_name
    FROM public.profiles WHERE id = v_w.reporter_id LIMIT 1;

    v_type_code := CASE
        WHEN UPPER(COALESCE(v_w.work_type, '')) = 'CLASSWORK'
          OR LOWER(COALESCE(v_w.category, '')) LIKE '%classwork%' THEN 'CLASSWORK'
        WHEN LOWER(COALESCE(v_w.category, '')) LIKE '%project%' THEN 'PROJECT'
        ELSE 'ASSIGNMENT'
    END;

    v_fy := COALESCE(public.fn_ra_normalize_fy(v_w.academic_session), '2026-27');
    v_term := NULLIF(BTRIM(COALESCE(v_w.term_code, '')), '');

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
    ORDER BY created_at DESC
    LIMIT 1;

    IF v_existing_id IS NOT NULL THEN
        UPDATE public.ra_assessments
        SET title = v_w.title,
            assessment_code = COALESCE(NULLIF(v_w.item_number, ''), assessment_code),
            assessment_type_code = v_type_code,
            academic_year = v_fy,
            term_code = v_term,
            class_id = v_w.class_id,
            class_name = COALESCE(v_cls_name, 'Class 10'),
            section_id = v_w.section_id,
            section_name = COALESCE(v_sec_name, 'All'),
            subject_id = v_w.subject_id,
            subject_name = COALESCE(v_sub_name, NULLIF(v_w.category, ''), 'General'),
            max_marks = v_max_marks,
            passing_marks = ROUND(v_max_marks * 0.4, 2),
            assessment_date = COALESCE(v_w.due_date, assessment_date, CURRENT_DATE),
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
            v_fy, v_term, v_w.class_id, COALESCE(v_cls_name, 'Class 10'),
            v_w.section_id, COALESCE(v_sec_name, 'All'),
            v_w.subject_id, COALESCE(v_sub_name, NULLIF(v_w.category, ''), 'General'),
            v_max_marks, ROUND(v_max_marks * 0.4, 2), COALESCE(v_wt, 10.00),
            COALESCE(v_w.due_date, CURRENT_DATE), v_w.submission_deadline,
            COALESCE(v_w.description, ''),
            v_w.reporter_id, COALESCE(v_rep_name, 'Academic Faculty'),
            v_eval_status, 'PENDING', TRUE, COALESCE(v_w.xp_reward, 0), v_w.reporter_id
        )
        ON CONFLICT DO NOTHING;
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.trg_fn_work_items_sync_ra()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $function$
BEGIN
    IF TG_OP = 'DELETE' THEN
        UPDATE public.ra_assessments
        SET is_archived = TRUE, updated_at = NOW()
        WHERE work_item_id = OLD.id AND is_archived = FALSE;
        RETURN OLD;
    END IF;
    PERFORM public.fn_ra_sync_single_work_item(NEW.id);
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_work_items_sync_ra ON public.work_items;
CREATE TRIGGER trg_work_items_sync_ra
AFTER INSERT OR UPDATE OR DELETE ON public.work_items
FOR EACH ROW EXECUTE FUNCTION public.trg_fn_work_items_sync_ra();

-- Update fn_ra_bootstrap_school so Work Assignments reuse fn_ra_sync_single_work_item
CREATE OR REPLACE FUNCTION public.fn_ra_bootstrap_school(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_exam RECORD;
    v_work RECORD;
    v_role RECORD;
BEGIN
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object('bootstrapped', FALSE);
    END IF;

    INSERT INTO public.ra_module_settings (school_id, academic_year)
    VALUES (p_school_id, '2026-27')
    ON CONFLICT (school_id, academic_year) DO NOTHING;

    FOR v_exam IN
        SELECT id FROM public.exams WHERE school_id = p_school_id
    LOOP
        PERFORM public.fn_ra_sync_single_exam(v_exam.id);
    END LOOP;

    FOR v_work IN
        SELECT w.id
        FROM public.work_items w
        JOIN public.work_boards b ON b.id = w.board_id
        WHERE w.school_id = p_school_id
          AND COALESCE(w.is_archived, FALSE) = FALSE
          AND (b.code = 'ACB' OR UPPER(COALESCE(w.work_type, '')) IN ('HOMEWORK', 'ASSIGNMENT', 'CLASSWORK') OR COALESCE(w.max_marks, 0) > 0)
          AND UPPER(COALESCE(w.work_type, '')) NOT IN ('EPIC', 'BUG', 'ISSUE')
        ORDER BY w.updated_at DESC
        LIMIT 100
    LOOP
        PERFORM public.fn_ra_sync_single_work_item(v_work.id);
    END LOOP;

    FOR v_role IN
        SELECT name,
               COALESCE(display_name, INITCAP(REPLACE(name, '_', ' '))) AS display_name,
               COALESCE(description, '') AS description,
               COALESCE(is_custom, FALSE) AS is_custom
        FROM public.app_roles WHERE status IN ('Active', 'ACTIVE')
    LOOP
        INSERT INTO public.ra_role_scopes (
            school_id, role_name, display_name, role_type, permission_group, role_scope, description, is_system
        )
        VALUES (
            p_school_id, v_role.name, v_role.display_name,
            CASE WHEN v_role.name IN ('super_admin', 'admin') THEN 'System' ELSE 'Academic' END,
            'General Access', 'All Classes & Subjects', v_role.description, NOT v_role.is_custom
        ) ON CONFLICT (school_id, role_name) DO NOTHING;
    END LOOP;

    RETURN jsonb_build_object('bootstrapped', TRUE, 'school_id', p_school_id);
END;
$function$;

-- 3. Fix sp_update_work_item_azure to persist Class, Section, Subject, Assignment Mode, Target Role, Max Marks, AY, Term, Evaluative Mode & XP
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
    v_term_code VARCHAR;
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
    IF p_payload ? 'description' THEN
        v_desc := COALESCE(p_payload->>'description', '');
    ELSE
        v_desc := v_old.description;
    END IF;
    v_status := UPPER(COALESCE(NULLIF(p_payload->>'status', ''), v_old.status));
    v_priority := UPPER(COALESCE(NULLIF(p_payload->>'priority', ''), v_old.priority));
    v_category := COALESCE(NULLIF(p_payload->>'category', ''), v_old.category);
    v_work_type := UPPER(COALESCE(NULLIF(p_payload->>'work_type', ''), v_old.work_type));

    IF p_payload ? 'board_id' THEN
        v_board_id := COALESCE(NULLIF(p_payload->>'board_id', '')::UUID, v_old.board_id);
    ELSE
        v_board_id := v_old.board_id;
    END IF;

    IF p_payload ? 'sprint_id' THEN
        v_sprint_id := NULLIF(p_payload->>'sprint_id', '')::UUID;
    ELSE
        v_sprint_id := v_old.sprint_id;
    END IF;

    IF p_payload ? 'parent_id' THEN
        v_parent_id := NULLIF(p_payload->>'parent_id', '')::UUID;
    ELSE
        v_parent_id := v_old.parent_id;
    END IF;

    -- Academic & Assignment Metadata Handling
    v_assignment_mode := COALESCE(NULLIF(BTRIM(p_payload->>'assignment_mode'), ''), v_old.assignment_mode, 'INDIVIDUAL');
    IF p_payload ? 'target_role' THEN
        v_target_role := NULLIF(BTRIM(p_payload->>'target_role'), '');
    ELSE
        v_target_role := v_old.target_role;
    END IF;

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

    v_is_class_wide := COALESCE((p_payload->>'is_class_wide')::BOOLEAN, v_assignment_mode = 'CLASS_SECTION', v_old.is_class_wide, FALSE);
    v_max_marks := COALESCE((p_payload->>'max_marks')::NUMERIC, v_old.max_marks, 0);
    v_academic_session := COALESCE(public.fn_ra_normalize_fy(NULLIF(BTRIM(p_payload->>'academic_session'), '')), v_old.academic_session, '2026-27');
    IF p_payload ? 'term_code' THEN
        IF UPPER(COALESCE(BTRIM(p_payload->>'term_code'), '')) IN ('', 'NONE', 'NULL', 'ALL', 'OPTIONAL') THEN
            v_term_code := NULL;
        ELSE
            v_term_code := BTRIM(p_payload->>'term_code');
        END IF;
    ELSE
        v_term_code := v_old.term_code;
    END IF;
    v_counts_toward_result := COALESCE((p_payload->>'counts_toward_result')::BOOLEAN, v_old.counts_toward_result, TRUE);
    v_xp_reward := GREATEST(0, COALESCE((p_payload->>'xp_reward')::INT, v_old.xp_reward, 0));

    -- Team Handling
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
                IF v_team_name IS NULL THEN
                    v_team_name := BTRIM(p_payload->>'team_name');
                END IF;
            END IF;
        END IF;
        v_team_updated := TRUE;
    END IF;

    -- Effort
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

    IF p_payload ? 'due_date' THEN
        v_due_date := NULLIF(p_payload->>'due_date', '')::DATE;
    ELSE
        v_due_date := v_old.due_date;
    END IF;

    IF p_payload ? 'start_date' THEN
        v_start_date := NULLIF(p_payload->>'start_date', '')::DATE;
    ELSE
        v_start_date := v_old.start_date;
    END IF;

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
        term_code = v_term_code,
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

    -- Audit Logs
    IF UPPER(v_old.status) != v_status THEN
        INSERT INTO public.work_item_activity_logs (
            work_item_id, school_id, actor_id, action_type, field_name, old_value, new_value, message
        ) VALUES (
            p_item_id, p_school_id, p_actor_id, 'STATUS_CHANGE', 'status', v_old.status, v_status,
            v_actor_name || ' changed status from ' || v_old.status || ' to ' || v_status
        );
    END IF;

    IF UPPER(v_old.priority) != v_priority THEN
        INSERT INTO public.work_item_activity_logs (
            work_item_id, school_id, actor_id, action_type, field_name, old_value, new_value, message
        ) VALUES (
            p_item_id, p_school_id, p_actor_id, 'PRIORITY_CHANGE', 'priority', v_old.priority, v_priority,
            v_actor_name || ' changed priority from ' || v_old.priority || ' to ' || v_priority
        );
    END IF;

    IF v_old.title IS DISTINCT FROM v_title THEN
        INSERT INTO public.work_item_activity_logs (
            work_item_id, school_id, actor_id, action_type, field_name, old_value, new_value, message
        ) VALUES (
            p_item_id, p_school_id, p_actor_id, 'FIELD_UPDATE', 'title', v_old.title, v_title,
            v_actor_name || ' updated title'
        );
    END IF;

    IF v_old.description IS DISTINCT FROM v_desc AND p_payload ? 'description' THEN
        INSERT INTO public.work_item_activity_logs (
            work_item_id, school_id, actor_id, action_type, field_name, message
        ) VALUES (
            p_item_id, p_school_id, p_actor_id, 'FIELD_UPDATE', 'description',
            v_actor_name || ' updated description'
        );
    END IF;

    IF v_team_updated AND v_old.team_name IS DISTINCT FROM v_team_name THEN
        INSERT INTO public.work_item_activity_logs (
            work_item_id, school_id, actor_id, action_type, field_name, old_value, new_value, message
        ) VALUES (
            p_item_id, p_school_id, p_actor_id, 'TEAM_CHANGE', 'team_name', v_old.team_name, v_team_name,
            v_actor_name || ' updated team to ' || COALESCE(v_team_name, 'Unassigned')
        );
    END IF;

    IF v_old.sprint_id IS DISTINCT FROM v_sprint_id THEN
        INSERT INTO public.work_item_activity_logs (
            work_item_id, school_id, actor_id, action_type, field_name, message
        ) VALUES (
            p_item_id, p_school_id, p_actor_id, 'MOVED_SPRINT', 'sprint_id',
            v_actor_name || ' moved item to ' || COALESCE((SELECT name FROM public.work_sprints WHERE id = v_sprint_id), 'Backlog')
        );
    END IF;

    IF v_old.board_id IS DISTINCT FROM v_board_id THEN
        INSERT INTO public.work_item_activity_logs (
            work_item_id, school_id, actor_id, action_type, field_name, message
        ) VALUES (
            p_item_id, p_school_id, p_actor_id, 'MOVED_BOARD', 'board_id',
            v_actor_name || ' moved item to board ' || COALESCE((SELECT name FROM public.work_boards WHERE id = v_board_id), 'Default')
        );
    END IF;

    -- Update Assignees if array provided
    IF p_payload ? 'assignee_ids' AND jsonb_typeof(p_payload->'assignee_ids') = 'array' THEN
        DELETE FROM public.work_item_assignees WHERE work_item_id = p_item_id;
        FOR v_assignee_id IN SELECT jsonb_array_elements_text(p_payload->'assignee_ids') LOOP
            IF v_assignee_id IS NOT NULL AND BTRIM(v_assignee_id) != '' THEN
                INSERT INTO public.work_item_assignees (id, work_item_id, user_id, role_type)
                VALUES (uuid_generate_v4(), p_item_id, v_assignee_id::UUID, 'PRIMARY')
                ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;

        SELECT STRING_AGG(p.full_name, ', ' ORDER BY a.assigned_at ASC)
        INTO v_assignee_names
        FROM public.work_item_assignees a
        JOIN public.profiles p ON p.id = a.user_id
        WHERE a.work_item_id = p_item_id;

        INSERT INTO public.work_item_activity_logs (
            work_item_id, school_id, actor_id, action_type, field_name, new_value, message
        ) VALUES (
            p_item_id, p_school_id, p_actor_id, 'ASSIGNEE_CHANGE', 'assignee_ids',
            COALESCE(v_assignee_names, 'Unassigned'),
            v_actor_name || ' updated assignees to ' || COALESCE(v_assignee_names, 'Unassigned')
        );
    END IF;

    -- Update Labels if array provided
    IF p_payload ? 'labels' AND jsonb_typeof(p_payload->'labels') = 'array' THEN
        DELETE FROM public.work_item_labels WHERE work_item_id = p_item_id;
        FOR v_label_str IN SELECT jsonb_array_elements_text(p_payload->'labels') LOOP
            IF v_label_str IS NOT NULL AND BTRIM(v_label_str) != '' THEN
                INSERT INTO public.work_item_labels (id, work_item_id, label)
                VALUES (uuid_generate_v4(), p_item_id, BTRIM(v_label_str))
                ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
    END IF;

    RETURN public.sp_get_work_item_detail(p_item_id);
END;
$function$;

-- 4. Update sp_get_work_item_detail and sp_list_work_items_paged to include subject, marks, term, FY, evaluative flag & XP
CREATE OR REPLACE FUNCTION public.sp_get_work_item_detail(p_item_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_item RECORD;
    v_assignees JSONB;
    v_checklists JSONB;
    v_attachments JSONB;
    v_comments JSONB;
    v_activity JSONB;
    v_dependencies JSONB;
    v_children JSONB;
    v_labels JSONB;
BEGIN
    SELECT
        w.*,
        b.name AS board_name,
        b.code AS board_code,
        s.name AS sprint_name,
        s.sprint_number,
        ac.name AS class_name,
        sec.name AS section_name,
        COALESCE(asub.name, sub.name) AS subject_name,
        p_rep.full_name AS reporter_name,
        p_rep.avatar_url AS reporter_avatar,
        p_parent.item_number AS parent_code,
        p_parent.title AS parent_title,
        to_char(w.start_date, 'Mon DD, YYYY') AS start_date_fmt,
        to_char(w.due_date, 'Mon DD, YYYY') AS due_date_fmt,
        to_char(w.created_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS created_at_iso,
        to_char(w.updated_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS updated_at_iso
    INTO v_item
    FROM public.work_items w
    LEFT JOIN public.work_boards b ON b.id = w.board_id
    LEFT JOIN public.work_sprints s ON s.id = w.sprint_id
    LEFT JOIN public.profiles p_rep ON p_rep.id = w.reporter_id
    LEFT JOIN public.work_items p_parent ON p_parent.id = w.parent_id
    LEFT JOIN public.academic_classes ac ON ac.id = w.class_id
    LEFT JOIN public.academic_sections sec ON sec.id = w.section_id
    LEFT JOIN public.academic_subjects asub ON asub.id = w.subject_id
    LEFT JOIN public.subjects sub ON sub.id = w.subject_id
    WHERE w.id = p_item_id;

    IF v_item.id IS NULL THEN
        RETURN '{}'::jsonb;
    END IF;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', p.id,
                'user_id', p.id,
                'full_name', p.full_name,
                'role', p.role,
                'role_type', a.role_type,
                'avatar_url', p.avatar_url,
                'department', p.department,
                'class_name', COALESCE(ac.name, p.class),
                'section_name', sec.name,
                'roll_number', COALESCE(sca.roll_number, p.roll_number::TEXT)
            ) ORDER BY a.assigned_at ASC
        ), '[]'::jsonb
    ) INTO v_assignees
    FROM public.work_item_assignees a
    JOIN public.profiles p ON p.id = a.user_id
    LEFT JOIN LATERAL (
        SELECT sca.class_id, sca.section_id, sca.roll_number
        FROM public.student_class_assignments sca
        WHERE sca.student_id = p.id AND (sca.status = 'ACTIVE' OR sca.status IS NULL)
        ORDER BY sca.assigned_at DESC NULLS LAST
        LIMIT 1
    ) sca ON TRUE
    LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
    LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
    WHERE a.work_item_id = p_item_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', c.id, 'title', c.title, 'is_completed', c.is_completed, 'sort_order', c.sort_order) ORDER BY c.sort_order ASC, c.created_at ASC), '[]'::jsonb)
    INTO v_checklists FROM public.work_item_checklists c WHERE c.work_item_id = p_item_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', a.id, 'file_name', a.file_name, 'file_url', a.file_url, 'file_size_bytes', a.file_size_bytes,
        'file_size_fmt', CASE WHEN a.file_size_bytes >= 1048576 THEN ROUND(a.file_size_bytes::NUMERIC / 1048576.0, 1)::TEXT || ' MB'
                              WHEN a.file_size_bytes >= 1024 THEN ROUND(a.file_size_bytes::NUMERIC / 1024.0, 1)::TEXT || ' KB'
                              ELSE COALESCE(a.file_size_bytes, 0)::TEXT || ' B' END,
        'file_type', a.file_type, 'uploaded_by', a.uploaded_by, 'uploaded_by_name', COALESCE(p.full_name, 'User'),
        'created_at', to_char(a.created_at, 'Mon DD, YYYY')
    ) ORDER BY a.created_at DESC), '[]'::jsonb)
    INTO v_attachments FROM public.work_item_attachments a LEFT JOIN public.profiles p ON p.id = a.uploaded_by WHERE a.work_item_id = p_item_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id, 'user_id', c.user_id, 'author_name', COALESCE(p.full_name, 'User'),
        'author_avatar', p.avatar_url, 'author_role', p.role, 'comment_text', c.comment_text,
        'created_at', to_char(c.created_at, 'Mon DD, YYYY at HH24:MI'),
        'created_at_iso', to_char(c.created_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    ) ORDER BY c.created_at DESC), '[]'::jsonb)
    INTO v_comments FROM public.work_item_comments c LEFT JOIN public.profiles p ON p.id = c.user_id WHERE c.work_item_id = p_item_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', l.id, 'action_type', l.action_type, 'field_name', l.field_name, 'old_value', l.old_value,
        'new_value', l.new_value, 'message', l.message, 'actor_name', COALESCE(p.full_name, 'System'),
        'actor_avatar', p.avatar_url, 'actor_role', p.role,
        'created_at', to_char(l.created_at, 'Mon DD, YYYY at HH24:MI'),
        'created_at_iso', to_char(l.created_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    ) ORDER BY l.created_at DESC), '[]'::jsonb)
    INTO v_activity FROM public.work_item_activity_logs l LEFT JOIN public.profiles p ON p.id = l.actor_id WHERE l.work_item_id = p_item_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ch.id, 'item_number', ch.item_number, 'title', ch.title, 'work_type', ch.work_type,
        'status', ch.status, 'priority', ch.priority, 'estimated_hours', COALESCE(ch.estimated_hours, 0),
        'remaining_hours', COALESCE(ch.remaining_hours, 0), 'actual_hours', COALESCE(ch.actual_hours, 0),
        'progress_percentage', COALESCE(ch.progress_percentage, 0)
    ) ORDER BY ch.rank ASC, ch.item_number ASC), '[]'::jsonb)
    INTO v_children FROM public.work_items ch WHERE ch.parent_id = p_item_id AND ch.is_archived = FALSE;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', dep.id, 'linked_item_id', rel.id, 'item_number', rel.item_number, 'title', rel.title,
        'work_type', rel.work_type, 'status', rel.status, 'priority', rel.priority, 'dependency_type', dep.dependency_type
    )), '[]'::jsonb)
    INTO v_dependencies FROM public.work_item_dependencies dep JOIN public.work_items rel ON rel.id = dep.depends_on_item_id
    WHERE dep.work_item_id = p_item_id AND rel.is_archived = FALSE;

    SELECT COALESCE(jsonb_agg(l.label), '[]'::jsonb) INTO v_labels FROM public.work_item_labels l WHERE l.work_item_id = p_item_id;

    RETURN jsonb_build_object(
        'id', v_item.id,
        'item_number', v_item.item_number,
        'title', v_item.title,
        'description', v_item.description,
        'work_type', v_item.work_type,
        'priority', v_item.priority,
        'status', v_item.status,
        'category', v_item.category,
        'board_id', v_item.board_id,
        'board_name', v_item.board_name,
        'board_code', v_item.board_code,
        'sprint_id', v_item.sprint_id,
        'sprint_name', v_item.sprint_name,
        'team_id', v_item.team_id,
        'team_name', v_item.team_name,
        'class_id', v_item.class_id,
        'class_name', v_item.class_name,
        'section_id', v_item.section_id,
        'section_name', v_item.section_name,
        'subject_id', v_item.subject_id,
        'subject_name', v_item.subject_name,
        'max_marks', COALESCE(v_item.max_marks, 0),
        'academic_session', COALESCE(v_item.academic_session, '2026-27'),
        'term_code', v_item.term_code,
        'counts_toward_result', COALESCE(v_item.counts_toward_result, TRUE),
        'xp_reward', COALESCE(v_item.xp_reward, 0),
        'target_role', v_item.target_role,
        'assignment_mode', v_item.assignment_mode
    ) || jsonb_build_object(
        'parent_id', v_item.parent_id,
        'parent_code', v_item.parent_code,
        'parent_title', v_item.parent_title,
        'story_points', COALESCE(v_item.story_points, 0),
        'estimated_hours', COALESCE(v_item.estimated_hours, 0),
        'remaining_hours', COALESCE(v_item.remaining_hours, 0),
        'actual_hours', COALESCE(v_item.actual_hours, 0),
        'progress_percentage', COALESCE(v_item.progress_percentage, 0),
        'rank', v_item.rank,
        'reporter_id', v_item.reporter_id,
        'reporter_name', v_item.reporter_name,
        'reporter_avatar', v_item.reporter_avatar,
        'start_date', v_item.start_date,
        'due_date', v_item.due_date,
        'start_date_fmt', v_item.start_date_fmt,
        'due_date_fmt', v_item.due_date_fmt,
        'created_at_iso', v_item.created_at_iso,
        'updated_at_iso', v_item.updated_at_iso,
        'assignees', v_assignees,
        'labels', v_labels,
        'checklists', v_checklists,
        'attachments', v_attachments,
        'comments', v_comments,
        'activity_logs', v_activity,
        'children', v_children,
        'dependencies', v_dependencies
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_list_work_items_paged(
    p_school_id UUID,
    p_board_id UUID DEFAULT NULL::UUID,
    p_sprint_id UUID DEFAULT NULL::UUID,
    p_type VARCHAR DEFAULT 'All',
    p_status VARCHAR DEFAULT 'All',
    p_assignee_id UUID DEFAULT NULL::UUID,
    p_priority VARCHAR DEFAULT 'All',
    p_search VARCHAR DEFAULT NULL::VARCHAR,
    p_sort_col VARCHAR DEFAULT 'created_at',
    p_sort_dir VARCHAR DEFAULT 'DESC',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 100
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_total_count INT;
    v_kpis JSONB;
    v_items JSONB;
    v_offset INT := GREATEST(0, (COALESCE(p_page, 1) - 1) * COALESCE(p_page_size, 100));
    v_clean_type VARCHAR := NULLIF(TRIM(COALESCE(p_type, '')), '');
    v_clean_status VARCHAR := NULLIF(TRIM(COALESCE(p_status, '')), '');
    v_clean_priority VARCHAR := NULLIF(TRIM(COALESCE(p_priority, '')), '');
    v_clean_search VARCHAR := NULLIF(TRIM(COALESCE(p_search, '')), '');
BEGIN
    SELECT COUNT(*) INTO v_total_count
    FROM public.work_items w
    WHERE w.school_id = p_school_id
      AND w.is_archived = FALSE
      AND (p_board_id IS NULL OR w.board_id = p_board_id)
      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
      AND (v_clean_type IS NULL OR LOWER(v_clean_type) = 'all' OR UPPER(w.work_type) = UPPER(v_clean_type))
      AND (
          v_clean_status IS NULL OR LOWER(v_clean_status) = 'all'
          OR (UPPER(v_clean_status) = 'NEW' AND UPPER(w.status) IN ('NEW', 'OPEN', 'PLANNED', 'NOT STARTED', 'NOT_STARTED', 'TODO'))
          OR (UPPER(v_clean_status) IN ('ACTIVE', 'IN_PROGRESS', 'IN PROGRESS') AND UPPER(w.status) IN ('ACTIVE', 'IN_PROGRESS', 'IN PROGRESS', 'DOING', 'CRITICAL'))
          OR (UPPER(v_clean_status) = 'RESOLVED' AND UPPER(w.status) IN ('RESOLVED', 'TESTING', 'QA', 'CODE REVIEW'))
          OR (UPPER(v_clean_status) = 'COMPLETED' AND UPPER(w.status) IN ('COMPLETED', 'CLOSED', 'DONE'))
          OR UPPER(w.status) = UPPER(v_clean_status)
      )
      AND (v_clean_priority IS NULL OR LOWER(v_clean_priority) = 'all' OR UPPER(w.priority) = UPPER(v_clean_priority))
      AND (p_assignee_id IS NULL OR EXISTS (
          SELECT 1 FROM public.work_item_assignees a WHERE a.work_item_id = w.id AND a.user_id = p_assignee_id
      ))
      AND (v_clean_search IS NULL OR (w.title ILIKE '%' || v_clean_search || '%' OR w.item_number ILIKE '%' || v_clean_search || '%'));

    SELECT jsonb_build_object(
        'total', COUNT(*),
        'new_count', COUNT(*) FILTER (WHERE UPPER(w.status) IN ('NEW', 'OPEN', 'PLANNED', 'NOT STARTED', 'NOT_STARTED', 'TODO')),
        'in_progress', COUNT(*) FILTER (WHERE UPPER(w.status) IN ('ACTIVE', 'IN_PROGRESS', 'IN PROGRESS', 'DOING', 'CRITICAL', 'RESOLVED', 'TESTING', 'QA', 'CODE REVIEW')),
        'completed', COUNT(*) FILTER (WHERE UPPER(w.status) IN ('COMPLETED', 'CLOSED', 'DONE')),
        'overdue', COUNT(*) FILTER (WHERE w.due_date IS NOT NULL AND w.due_date < CURRENT_DATE AND UPPER(w.status) NOT IN ('COMPLETED', 'RESOLVED', 'CLOSED', 'DONE'))
    ) INTO v_kpis
    FROM public.work_items w
    WHERE w.school_id = p_school_id
      AND w.is_archived = FALSE
      AND (p_board_id IS NULL OR w.board_id = p_board_id)
      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id);

    SELECT COALESCE(jsonb_agg(sub.item_obj), '[]'::jsonb) INTO v_items
    FROM (
        SELECT (jsonb_build_object(
            'id', w.id,
            'item_number', w.item_number,
            'title', w.title,
            'description', w.description,
            'work_type', w.work_type,
            'priority', w.priority,
            'status', w.status,
            'category', w.category,
            'board_id', w.board_id,
            'board_name', b.name,
            'team_id', w.team_id,
            'team_name', COALESCE(w.team_name, wt.name, 'Digital Campus Team'),
            'sprint_id', w.sprint_id,
            'sprint_name', s.name,
            'parent_id', w.parent_id,
            'parent_number', p.item_number,
            'parent_title', p.title,
            'parent_type', p.work_type,
            'story_points', w.story_points,
            'estimated_hours', w.estimated_hours,
            'actual_hours', w.actual_hours,
            'remaining_hours', w.remaining_hours,
            'progress_percentage', w.progress_percentage,
            'start_date', w.start_date,
            'due_date', w.due_date,
            'is_overdue', (w.due_date IS NOT NULL AND w.due_date < CURRENT_DATE AND UPPER(w.status) NOT IN ('COMPLETED', 'RESOLVED', 'CLOSED', 'DONE'))
        ) || jsonb_build_object(
            'class_id', w.class_id,
            'section_id', w.section_id,
            'subject_id', w.subject_id,
            'subject_name', COALESCE(asub.name, sub2.name),
            'max_marks', COALESCE(w.max_marks, 0),
            'academic_session', COALESCE(w.academic_session, '2026-27'),
            'term_code', w.term_code,
            'counts_toward_result', COALESCE(w.counts_toward_result, TRUE),
            'xp_reward', COALESCE(w.xp_reward, 0),
            'assignment_mode', COALESCE(w.assignment_mode, 'INDIVIDUAL'),
            'target_role', w.target_role,
            'created_at', w.created_at,
            'updated_at', w.updated_at,
            'assignees', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'user_id', pr.id,
                    'full_name', pr.full_name,
                    'role', pr.role,
                    'avatar_url', pr.avatar_url,
                    'department', pr.department,
                    'role_type', wia.role_type,
                    'class_name', cl.name,
                    'section_name', sec.name,
                    'roll_number', sca.roll_number
                ))
                FROM public.work_item_assignees wia
                JOIN public.profiles pr ON pr.id = wia.user_id
                LEFT JOIN LATERAL (
                    SELECT sca_in.class_id, sca_in.section_id, sca_in.roll_number
                    FROM public.student_class_assignments sca_in
                    WHERE sca_in.student_id = pr.id AND (sca_in.status = 'ACTIVE' OR sca_in.status IS NULL)
                    ORDER BY sca_in.assigned_at DESC NULLS LAST
                    LIMIT 1
                ) sca ON TRUE
                LEFT JOIN public.academic_classes cl ON cl.id = sca.class_id
                LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
                WHERE wia.work_item_id = w.id
            ), '[]'::jsonb),
            'comments_count', (SELECT COUNT(*) FROM public.work_item_comments c WHERE c.work_item_id = w.id)
        )) AS item_obj
        FROM public.work_items w
        LEFT JOIN public.work_boards b ON b.id = w.board_id
        LEFT JOIN public.work_teams wt ON wt.id = w.team_id
        LEFT JOIN public.work_sprints s ON s.id = w.sprint_id
        LEFT JOIN public.work_items p ON p.id = w.parent_id
        LEFT JOIN public.academic_subjects asub ON asub.id = w.subject_id
        LEFT JOIN public.subjects sub2 ON sub2.id = w.subject_id
        WHERE w.school_id = p_school_id
          AND w.is_archived = FALSE
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
          AND (v_clean_type IS NULL OR LOWER(v_clean_type) = 'all' OR UPPER(w.work_type) = UPPER(v_clean_type))
          AND (
              v_clean_status IS NULL OR LOWER(v_clean_status) = 'all'
              OR (UPPER(v_clean_status) = 'NEW' AND UPPER(w.status) IN ('NEW', 'OPEN', 'PLANNED', 'NOT STARTED', 'NOT_STARTED', 'TODO'))
              OR (UPPER(v_clean_status) IN ('ACTIVE', 'IN_PROGRESS', 'IN PROGRESS') AND UPPER(w.status) IN ('ACTIVE', 'IN_PROGRESS', 'IN PROGRESS', 'DOING', 'CRITICAL'))
              OR (UPPER(v_clean_status) = 'RESOLVED' AND UPPER(w.status) IN ('RESOLVED', 'TESTING', 'QA', 'CODE REVIEW'))
              OR (UPPER(v_clean_status) = 'COMPLETED' AND UPPER(w.status) IN ('COMPLETED', 'CLOSED', 'DONE'))
              OR UPPER(w.status) = UPPER(v_clean_status)
          )
          AND (v_clean_priority IS NULL OR LOWER(v_clean_priority) = 'all' OR UPPER(w.priority) = UPPER(v_clean_priority))
          AND (p_assignee_id IS NULL OR EXISTS (
              SELECT 1 FROM public.work_item_assignees a WHERE a.work_item_id = w.id AND a.user_id = p_assignee_id
          ))
          AND (v_clean_search IS NULL OR (w.title ILIKE '%' || v_clean_search || '%' OR w.item_number ILIKE '%' || v_clean_search || '%'))
        ORDER BY
            CASE WHEN LOWER(p_sort_col) = 'title' AND UPPER(p_sort_dir) = 'ASC' THEN w.title END ASC,
            CASE WHEN LOWER(p_sort_col) = 'title' AND UPPER(p_sort_dir) != 'ASC' THEN w.title END DESC,
            CASE WHEN LOWER(p_sort_col) = 'item_number' AND UPPER(p_sort_dir) = 'ASC' THEN w.item_number END ASC,
            CASE WHEN LOWER(p_sort_col) = 'item_number' AND UPPER(p_sort_dir) != 'ASC' THEN w.item_number END DESC,
            CASE WHEN LOWER(p_sort_col) = 'priority' AND UPPER(p_sort_dir) = 'ASC' THEN w.priority END ASC,
            CASE WHEN LOWER(p_sort_col) = 'priority' AND UPPER(p_sort_dir) != 'ASC' THEN w.priority END DESC,
            CASE WHEN LOWER(p_sort_col) IN ('work_type', 'type') AND UPPER(p_sort_dir) = 'ASC' THEN LOWER(COALESCE(w.work_type, '')) END ASC,
            CASE WHEN LOWER(p_sort_col) IN ('work_type', 'type') AND UPPER(p_sort_dir) != 'ASC' THEN LOWER(COALESCE(w.work_type, '')) END DESC,
            CASE WHEN LOWER(p_sort_col) = 'due_date' AND UPPER(p_sort_dir) = 'ASC' THEN w.due_date END ASC NULLS LAST,
            CASE WHEN LOWER(p_sort_col) = 'due_date' AND UPPER(p_sort_dir) != 'ASC' THEN w.due_date END DESC NULLS LAST,
            CASE WHEN LOWER(p_sort_col) = 'progress' AND UPPER(p_sort_dir) = 'ASC' THEN COALESCE(w.progress_percentage, 0) END ASC,
            CASE WHEN LOWER(p_sort_col) = 'progress' AND UPPER(p_sort_dir) != 'ASC' THEN COALESCE(w.progress_percentage, 0) END DESC,
            CASE WHEN LOWER(p_sort_col) = 'status' AND UPPER(p_sort_dir) = 'ASC' THEN w.status END ASC,
            CASE WHEN LOWER(p_sort_col) = 'status' AND UPPER(p_sort_dir) != 'ASC' THEN w.status END DESC,
            CASE WHEN LOWER(p_sort_col) = 'created_at' AND UPPER(p_sort_dir) = 'ASC' THEN w.created_at END ASC,
            w.created_at DESC, w.id ASC
        LIMIT COALESCE(p_page_size, 100)
        OFFSET v_offset
    ) sub;

    RETURN jsonb_build_object(
        'success', TRUE,
        'total', v_total_count,
        'page', COALESCE(p_page, 1),
        'page_size', COALESCE(p_page_size, 100),
        'kpis', v_kpis,
        'items', v_items
    );
END;
$function$;

-- 5. Fix fn_ra_get_filter_options: Deduplicate FY ('2026-27' code/label) and Terms
CREATE OR REPLACE FUNCTION public.fn_ra_get_filter_options(
    p_school_id UUID,
    p_role TEXT DEFAULT ''::TEXT,
    p_user_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_role TEXT := LOWER(BTRIM(COALESCE(p_role, '')));
    v_is_super BOOLEAN := v_role IN ('super_admin', 'superadmin', 'platform_admin');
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

    -- Normalize FY codes to canonical 'YYYY-YY' and deduplicate across lookup keys
    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', norm_code, 'label', label) ORDER BY sort_ord, norm_code DESC), '[]'::jsonb)
    INTO v_fy
    FROM (
        SELECT DISTINCT ON (public.fn_ra_normalize_fy(lv.value_name))
               public.fn_ra_normalize_fy(lv.value_name) AS norm_code,
               lv.value_name AS label,
               lv.sort_order AS sort_ord
        FROM public.lookup_keys lk
        JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        WHERE lk.school_id = p_school_id AND lk.key_code = 'FINANCIAL_YEAR' AND lk.deleted_at IS NULL
        ORDER BY public.fn_ra_normalize_fy(lv.value_name), lv.sort_order, lv.created_at DESC
    ) fy_q;

    IF jsonb_array_length(COALESCE(v_fy, '[]'::jsonb)) = 0 THEN
        v_fy := '[{"code":"2026-27","label":"2026-27"},{"code":"2025-26","label":"2025-26"}]'::jsonb;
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

    IF v_is_super THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name) ORDER BY name), '[]'::jsonb)
        INTO v_institutions
        FROM public.schools;
    ELSE
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name)), '[]'::jsonb)
        INTO v_institutions
        FROM public.schools WHERE id = p_school_id;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', role_name, 'display_name', display_name) ORDER BY role_name), '[]'::jsonb)
    INTO v_roles
    FROM public.ra_role_scopes
    WHERE school_id = p_school_id AND status = 'Active';

    RETURN jsonb_build_object(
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

-- 6. Eligible Exams & Work Assignments Selector for Results Generation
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
        'term_code', COALESCE(a.term_code, 'ALL'),
        'class_name', a.class_name,
        'section_name', a.section_name,
        'subject_name', a.subject_name,
        'max_marks', a.max_marks,
        'weightage_pct', COALESCE(wr.weightage_pct, tc.default_weightage, a.weightage_pct, 10.0),
        'is_weightage_included', COALESCE(wr.is_included, tc.include_in_final, TRUE),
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
          AND (w.subject_name IS NULL OR UPPER(w.subject_name) IN ('ALL', 'ALL SUBJECTS') OR LOWER(w.subject_name) = LOWER(a.subject_name))
        ORDER BY
            CASE WHEN LOWER(COALESCE(w.subject_name, '')) = LOWER(a.subject_name) THEN 0 ELSE 1 END,
            CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(a.class_name) THEN 0 ELSE 1 END,
            w.sort_order ASC NULLS LAST
        LIMIT 1
    ) wr ON TRUE
    WHERE a.school_id = p_school_id
      AND COALESCE(a.is_archived, FALSE) = FALSE
      AND COALESCE(a.counts_toward_result, TRUE) = TRUE
      AND a.academic_year = v_fy
      AND (p_term_code IS NULL OR UPPER(BTRIM(p_term_code)) IN ('', 'ALL', 'OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
      AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(a.class_name) = LOWER(p_class_name))
      AND (p_section_name IS NULL OR BTRIM(p_section_name) IN ('', 'All', 'ALL') OR a.section_name IN ('All', p_section_name) OR LOWER(a.section_name) = LOWER(p_section_name));

    RETURN jsonb_build_object(
        'academic_year', v_fy,
        'term_code', COALESCE(NULLIF(BTRIM(p_term_code), ''), 'ALL'),
        'items', v_items
    );
END;
$function$;

-- 7. Upgrade fn_ra_recalculate_results with Included Assessments & Weighted Calculation
DROP FUNCTION IF EXISTS public.fn_ra_recalculate_results(uuid, text, text, text, text, boolean, text, uuid);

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
    v_term_key TEXT := CASE
        WHEN p_term_code IS NULL OR UPPER(BTRIM(p_term_code)) IN ('', 'ALL', 'OPTIONAL') THEN 'ALL'
        ELSE BTRIM(p_term_code)
    END;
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

    FOR v_student IN
        SELECT DISTINCT p.id AS student_id,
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
          AND (v_term_key = 'ALL' OR a.term_code IS NULL OR a.term_code = v_term_key)
          AND (p_included_assessment_ids IS NULL OR a.id = ANY(p_included_assessment_ids))
          AND (p_class_name IS NULL OR p_class_name IN ('', 'All Classes', 'ALL') OR LOWER(a.class_name) = LOWER(p_class_name))
          AND (p_section_name IS NULL OR p_section_name IN ('', 'All', 'ALL') OR a.section_name IN ('All', p_section_name) OR LOWER(a.section_name) = LOWER(p_section_name))
    LOOP
        SELECT * INTO v_existing
        FROM public.ra_student_results
        WHERE school_id = p_school_id AND student_id = v_student.student_id
          AND academic_year = v_fy AND term_code = v_term_key
          AND assessment_type_code = 'ALL';

        IF v_existing.id IS NOT NULL AND v_existing.is_published = TRUE AND NOT p_create_revision THEN
            CONTINUE;
        END IF;

        -- Compute weightage-adjusted breakdown per subject across applicable Assessment Types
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
              AND (v_term_key = 'ALL' OR a.term_code IS NULL OR a.term_code = v_term_key)
              AND (p_included_assessment_ids IS NULL OR a.id = ANY(p_included_assessment_ids))
            GROUP BY BTRIM(a.subject_name), a.assessment_type_code, tc.default_weightage, tc.include_in_final
        ),
        resolved_type_agg AS (
            SELECT
                rta.sub_name,
                rta.type_code,
                rta.raw_obt,
                rta.raw_max,
                COALESCE(
                    (SELECT w.weightage_pct
                     FROM public.ra_weightage_rules w
                     WHERE w.school_id = p_school_id
                       AND w.assessment_type_code = rta.type_code
                       AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
                       AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_student.class_name))
                       AND (w.subject_name IS NULL OR UPPER(w.subject_name) IN ('ALL', 'ALL SUBJECTS') OR LOWER(w.subject_name) = LOWER(rta.sub_name))
                     ORDER BY
                       CASE WHEN LOWER(COALESCE(w.subject_name, '')) = LOWER(rta.sub_name) THEN 0 ELSE 1 END,
                       CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_student.class_name) THEN 0 ELSE 1 END,
                       w.sort_order ASC NULLS LAST
                     LIMIT 1),
                    rta.tc_default_wt,
                    rta.avg_ass_wt,
                    10.0
                ) AS wt_pct,
                COALESCE(
                    (SELECT w.is_included
                     FROM public.ra_weightage_rules w
                     WHERE w.school_id = p_school_id
                       AND w.assessment_type_code = rta.type_code
                       AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
                       AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_student.class_name))
                     ORDER BY CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_student.class_name) THEN 0 ELSE 1 END, w.sort_order ASC NULLS LAST
                     LIMIT 1),
                    rta.tc_include_final,
                    TRUE
                ) AS type_included
            FROM raw_type_agg rta
        ),
        filtered_type_agg AS (
            SELECT *,
                   CASE WHEN COALESCE(raw_max, 0) > 0 THEN (COALESCE(raw_obt, 0) / raw_max) * 100.0 ELSE 0 END AS raw_pct
            FROM resolved_type_agg
            WHERE COALESCE(type_included, TRUE) = TRUE AND COALESCE(raw_max, 0) > 0
        ),
        subj_agg AS (
            SELECT
                sub_name,
                ROUND(SUM(COALESCE(raw_obt, 0)), 2) AS raw_obt,
                ROUND(SUM(COALESCE(raw_max, 0)), 2) AS raw_max,
                CASE
                    WHEN SUM(wt_pct) > 0 THEN ROUND(SUM(raw_pct * wt_pct) / SUM(wt_pct), 2)
                    WHEN SUM(raw_max) > 0 THEN ROUND((SUM(raw_obt) / SUM(raw_max)) * 100.0, 2)
                    ELSE 0
                END AS weighted_pct,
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
            SET total_max_marks = v_tot_max, total_obtained_marks = v_tot_obt, percentage = v_pct,
                grade = v_grade_obj ->> 'grade',
                grade_point = (v_grade_obj ->> 'grade_point')::NUMERIC,
                cgpa = (v_grade_obj ->> 'grade_point')::NUMERIC,
                result_status = v_res_status,
                promotion_status = CASE WHEN v_res_status = 'FAIL' THEN 'REMEDIAL_REQUIRED' ELSE 'PROMOTED / ELIGIBLE' END,
                subject_breakdown = v_subjects,
                calculation_config_snapshot = v_calc_snapshot,
                current_version_no = v_ver_no,
                approval_status = CASE WHEN v_existing.is_published THEN 'REVISED' ELSE approval_status END,
                updated_by = p_actor_id, updated_at = NOW()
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
    )
    UPDATE public.ra_student_results r
    SET class_rank = rk.cr, section_rank = rk.sr
    FROM ranked rk WHERE rk.id = r.id;

    RETURN jsonb_build_object('recalculated_students', v_processed, 'academic_year', v_fy, 'term_code', v_term_key);
END;
$function$;

-- 8. Fix fn_ra_list_results to deduplicate candidate rows per Financial Year (when term is ALL/empty)
CREATE OR REPLACE FUNCTION public.fn_ra_list_results(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT '2026-27'::TEXT,
    p_term_code TEXT DEFAULT 'ALL'::TEXT,
    p_class_name TEXT DEFAULT NULL::TEXT,
    p_section_name TEXT DEFAULT NULL::TEXT,
    p_subject_name TEXT DEFAULT NULL::TEXT,
    p_result_status TEXT DEFAULT NULL::TEXT,
    p_publication_filter TEXT DEFAULT NULL::TEXT,
    p_search TEXT DEFAULT NULL::TEXT,
    p_sort_by TEXT DEFAULT 'percentage'::TEXT,
    p_sort_order TEXT DEFAULT 'desc'::TEXT,
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 10,
    p_exam_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_is_all_terms BOOLEAN := (p_term_code IS NULL OR UPPER(BTRIM(p_term_code)) IN ('', 'ALL', 'OPTIONAL'));
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page, 1) - 1) * GREATEST(1, COALESCE(p_page_size, 10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size, 10)));
    v_total INTEGER := 0;
    v_rows JSONB := '[]'::jsonb;
    v_kpis JSONB;
    v_grade_dist JSONB;
    v_subject_summary JSONB;
    v_term_trend JSONB;
BEGIN
    WITH filtered AS (
        SELECT r.*,
               COALESCE(p.full_name, 'Student') AS student_name,
               COALESCE(p.admission_number, 'ADM-' || UPPER(SUBSTR(r.student_id::TEXT, 1, 6))) AS admission_number,
               COALESCE(p.avatar_url, '') AS avatar_url
        FROM public.ra_student_results r
        JOIN public.profiles p ON p.id = r.student_id
        WHERE r.school_id = p_school_id
          AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (v_is_all_terms OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(r.class_name) = LOWER(p_class_name))
          AND (p_section_name IS NULL OR BTRIM(p_section_name) IN ('', 'All', 'ALL') OR LOWER(r.section_name) = LOWER(p_section_name) OR LOWER(r.section_name) LIKE '%' || LOWER(p_section_name))
          AND (p_subject_name IS NULL OR BTRIM(p_subject_name) IN ('', 'All Subjects', 'ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE LOWER(sb ->> 'subject_name') = LOWER(p_subject_name)))
          AND (p_exam_id IS NULL OR EXISTS (
               SELECT 1 FROM public.ra_assessments a
               WHERE a.exam_id = p_exam_id AND a.school_id = p_school_id AND a.is_archived = FALSE
                 AND (EXISTS (SELECT 1 FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.student_id = r.student_id)
                      OR (LOWER(a.class_name) = LOWER(r.class_name)
                          AND (a.section_name IN ('All', '') OR LOWER(a.section_name) = LOWER(r.section_name) OR LOWER(r.section_name) LIKE '%' || LOWER(a.section_name))))
          ))
          AND (p_result_status IS NULL OR BTRIM(p_result_status) IN ('', 'ALL') OR r.result_status = UPPER(BTRIM(p_result_status)))
          AND (p_publication_filter IS NULL OR BTRIM(p_publication_filter) IN ('', 'ALL')
               OR (UPPER(BTRIM(p_publication_filter)) = 'PUBLISHED' AND r.is_published = TRUE)
               OR (UPPER(BTRIM(p_publication_filter)) = 'PENDING' AND r.is_published = FALSE)
               OR r.approval_status = UPPER(BTRIM(p_publication_filter)))
          AND (p_search IS NULL OR BTRIM(p_search) = '' OR p.full_name ILIKE '%' || BTRIM(p_search) || '%' OR COALESCE(p.admission_number, '') ILIKE '%' || BTRIM(p_search) || '%')
    ),
    base AS (
        SELECT DISTINCT ON (student_id, academic_year) *
        FROM filtered
        ORDER BY student_id, academic_year,
                 CASE WHEN v_is_all_terms AND term_code = 'ALL' THEN 0 ELSE 1 END,
                 is_published DESC, updated_at DESC
    )
    SELECT
        COUNT(*),
        jsonb_build_object(
            'total_students', COUNT(*),
            'results_generated', COUNT(*),
            'results_published', COUNT(*) FILTER (WHERE is_published = TRUE),
            'pending_results', COUNT(*) FILTER (WHERE is_published = FALSE),
            'pass_count', COUNT(*) FILTER (WHERE result_status IN ('PASS', 'DISTINCTION')),
            'fail_count', COUNT(*) FILTER (WHERE result_status = 'FAIL'),
            'distinction_count', COUNT(*) FILTER (WHERE result_status = 'DISTINCTION'),
            'pass_rate', CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE result_status IN ('PASS', 'DISTINCTION'))::NUMERIC / COUNT(*)) * 100.0, 1) ELSE 0 END,
            'fail_rate', CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE result_status = 'FAIL')::NUMERIC / COUNT(*)) * 100.0, 1) ELSE 0 END,
            'avg_percentage', COALESCE(ROUND(AVG(percentage), 1), 0),
            'highest_pct', COALESCE(MAX(percentage), 0),
            'lowest_pct', COALESCE(MIN(percentage), 0),
            'revaluation_requests', (SELECT COUNT(*) FROM public.ra_revaluation_requests rv WHERE rv.school_id = p_school_id),
            'improvement_candidates', (SELECT COUNT(*) FROM public.ra_remedial_assignments ra WHERE ra.school_id = p_school_id)
        )
    INTO v_total, v_kpis
    FROM base;

    WITH filtered AS (
        SELECT r.*,
               COALESCE(p.full_name, 'Student') AS student_name,
               COALESCE(p.admission_number, 'ADM-' || UPPER(SUBSTR(r.student_id::TEXT, 1, 6))) AS admission_number,
               COALESCE(p.avatar_url, '') AS avatar_url
        FROM public.ra_student_results r
        JOIN public.profiles p ON p.id = r.student_id
        WHERE r.school_id = p_school_id
          AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (v_is_all_terms OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(r.class_name) = LOWER(p_class_name))
          AND (p_section_name IS NULL OR BTRIM(p_section_name) IN ('', 'All', 'ALL') OR LOWER(r.section_name) = LOWER(p_section_name) OR LOWER(r.section_name) LIKE '%' || LOWER(p_section_name))
          AND (p_subject_name IS NULL OR BTRIM(p_subject_name) IN ('', 'All Subjects', 'ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE LOWER(sb ->> 'subject_name') = LOWER(p_subject_name)))
          AND (p_exam_id IS NULL OR EXISTS (
               SELECT 1 FROM public.ra_assessments a
               WHERE a.exam_id = p_exam_id AND a.school_id = p_school_id AND a.is_archived = FALSE
                 AND (EXISTS (SELECT 1 FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.student_id = r.student_id)
                      OR (LOWER(a.class_name) = LOWER(r.class_name)
                          AND (a.section_name IN ('All', '') OR LOWER(a.section_name) = LOWER(r.section_name) OR LOWER(r.section_name) LIKE '%' || LOWER(a.section_name))))
          ))
          AND (p_result_status IS NULL OR BTRIM(p_result_status) IN ('', 'ALL') OR r.result_status = UPPER(BTRIM(p_result_status)))
          AND (p_publication_filter IS NULL OR BTRIM(p_publication_filter) IN ('', 'ALL')
               OR (UPPER(BTRIM(p_publication_filter)) = 'PUBLISHED' AND r.is_published = TRUE)
               OR (UPPER(BTRIM(p_publication_filter)) = 'PENDING' AND r.is_published = FALSE)
               OR r.approval_status = UPPER(BTRIM(p_publication_filter)))
          AND (p_search IS NULL OR BTRIM(p_search) = '' OR p.full_name ILIKE '%' || BTRIM(p_search) || '%' OR COALESCE(p.admission_number, '') ILIKE '%' || BTRIM(p_search) || '%')
    ),
    base AS (
        SELECT DISTINCT ON (student_id, academic_year) *
        FROM filtered
        ORDER BY student_id, academic_year,
                 CASE WHEN v_is_all_terms AND term_code = 'ALL' THEN 0 ELSE 1 END,
                 is_published DESC, updated_at DESC
    )
    SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb), '[]'::jsonb) INTO v_rows
    FROM (
        SELECT id, student_id, student_name, admission_number, avatar_url, academic_year, term_code,
               class_name, section_name, total_max_marks, total_obtained_marks, percentage,
               grade, grade_point, cgpa, result_status, promotion_status, class_rank, section_rank,
               approval_status, is_published, is_locked, current_version_no, published_at,
               subject_breakdown, teacher_remarks
        FROM base
        ORDER BY
            CASE WHEN p_sort_by = 'student_name' AND p_sort_order = 'asc' THEN student_name END ASC,
            CASE WHEN p_sort_by = 'student_name' AND p_sort_order = 'desc' THEN student_name END DESC,
            CASE WHEN p_sort_by = 'percentage' AND p_sort_order = 'asc' THEN percentage END ASC,
            CASE WHEN p_sort_by = 'total_obtained_marks' AND p_sort_order = 'asc' THEN total_obtained_marks END ASC,
            CASE WHEN p_sort_by = 'total_obtained_marks' AND p_sort_order = 'desc' THEN total_obtained_marks END DESC,
            percentage DESC, student_name ASC
        LIMIT v_limit OFFSET v_offset
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('grade', grade, 'count', cnt) ORDER BY cnt DESC), '[]'::jsonb)
    INTO v_grade_dist
    FROM (
        SELECT grade, COUNT(*) AS cnt
        FROM (
            SELECT DISTINCT ON (r.student_id, r.academic_year) r.grade
            FROM public.ra_student_results r
            WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
              AND (v_is_all_terms OR r.term_code = p_term_code)
              AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(r.class_name) = LOWER(p_class_name))
            ORDER BY r.student_id, r.academic_year, CASE WHEN v_is_all_terms AND r.term_code = 'ALL' THEN 0 ELSE 1 END, r.updated_at DESC
        ) dedup_g
        GROUP BY grade
    ) gd;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'subject_name', subject_name, 'avg_pct', avg_pct, 'pass_rate', pass_rate, 'total_students', total_students
    ) ORDER BY subject_name), '[]'::jsonb)
    INTO v_subject_summary
    FROM (
        SELECT sub ->> 'subject_name' AS subject_name,
               ROUND(AVG((sub ->> 'percentage')::NUMERIC), 1) AS avg_pct,
               ROUND((COUNT(*) FILTER (WHERE COALESCE((sub ->> 'is_pass')::BOOLEAN, TRUE))::NUMERIC / GREATEST(1, COUNT(*))) * 100.0, 1) AS pass_rate,
               COUNT(*) AS total_students
        FROM (
            SELECT DISTINCT ON (r.student_id, r.academic_year) r.subject_breakdown
            FROM public.ra_student_results r
            WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
              AND (v_is_all_terms OR r.term_code = p_term_code)
              AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(r.class_name) = LOWER(p_class_name))
            ORDER BY r.student_id, r.academic_year, CASE WHEN v_is_all_terms AND r.term_code = 'ALL' THEN 0 ELSE 1 END, r.updated_at DESC
        ) dedup_s, jsonb_array_elements(dedup_s.subject_breakdown) AS sub
        WHERE (p_subject_name IS NULL OR BTRIM(p_subject_name) IN ('', 'All Subjects', 'ALL') OR LOWER(sub ->> 'subject_name') = LOWER(p_subject_name))
        GROUP BY sub ->> 'subject_name'
    ) s_agg;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('term_code', term_code, 'academic_year', academic_year, 'avg_pct', avg_pct, 'students', students) ORDER BY academic_year, term_code), '[]'::jsonb)
    INTO v_term_trend
    FROM (
        SELECT term_code, academic_year, ROUND(AVG(percentage), 1) AS avg_pct, COUNT(*) AS students
        FROM public.ra_student_results WHERE school_id = p_school_id GROUP BY academic_year, term_code
    ) tt_agg;

    RETURN jsonb_build_object(
        'items', v_rows,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis,
        'grade_distribution', v_grade_dist,
        'subject_summary', v_subject_summary,
        'term_trend', v_term_trend
    );
END;
$function$;

-- 9. Upgrade fn_ra_get_result_detail: Full Student Assigned-Subjects x Assessment-Type Weightage Matrix for FY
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
    v_xp_earned INTEGER := 0;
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

    -- Extract included_assessment_ids snapshot if stored during generation
    IF v_res.calculation_config_snapshot ? 'included_assessment_ids'
       AND jsonb_typeof(v_res.calculation_config_snapshot -> 'included_assessment_ids') = 'array' THEN
        SELECT ARRAY(
            SELECT (elem #>> '{}')::UUID
            FROM jsonb_array_elements(v_res.calculation_config_snapshot -> 'included_assessment_ids') elem
        ) INTO v_included_ids;
    END IF;

    -- Resolve student class & section UUIDs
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

    -- Total XP earned by student in this Financial Year
    SELECT COALESCE(SUM(amount), 0)::INTEGER INTO v_xp_earned
    FROM public.xp_transactions
    WHERE school_id = p_school_id AND student_id = v_res.student_id
      AND COALESCE(is_reversed, FALSE) = FALSE
      AND COALESCE(approval_status, 'APPROVED') = 'APPROVED'
      AND (academic_year IS NULL OR public.fn_ra_normalize_fy(academic_year) = v_fy);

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

    -- Build Assessment Type Columns & Unique Assigned Subjects Matrix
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
          AND (v_res.term_code IN ('', 'ALL') OR a.term_code IS NULL OR a.term_code = v_res.term_code)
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
        SELECT DISTINCT ON (tc.type_code)
               tc.type_code,
               tc.type_name AS label,
               COALESCE(
                   (SELECT w.weightage_pct
                    FROM public.ra_weightage_rules w
                    WHERE w.school_id = p_school_id AND w.assessment_type_code = tc.type_code
                      AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
                      AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_res.class_name))
                    ORDER BY CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_res.class_name) THEN 0 ELSE 1 END, w.sort_order ASC NULLS LAST
                    LIMIT 1),
                   tc.default_weightage, 0
               ) AS weightage_pct,
               COALESCE(tc.sort_order, 99) AS sort_order
        FROM public.ra_assessment_type_configs tc
        WHERE tc.school_id = p_school_id
          AND (COALESCE(tc.include_in_final, TRUE) = TRUE
               OR EXISTS (SELECT 1 FROM evaluated_marks em WHERE em.type_code = tc.type_code))
          AND (UPPER(tc.status) = 'ACTIVE' OR EXISTS (SELECT 1 FROM evaluated_marks em WHERE em.type_code = tc.type_code))
    ),
    cell_agg AS (
        SELECT
            LOWER(em.subject_name) AS sub_key,
            em.type_code,
            ROUND(SUM(em.final_marks) FILTER (WHERE em.attendance_status = 'PRESENT'), 2) AS raw_obt,
            ROUND(SUM(em.max_marks) FILTER (WHERE em.attendance_status <> 'EXEMPTED'), 2) AS raw_max,
            COUNT(*) AS cnt,
            BOOL_OR(em.attendance_status = 'ABSENT') AS any_absent
        FROM evaluated_marks em
        GROUP BY LOWER(em.subject_name), em.type_code
    ),
    cell_weighted AS (
        SELECT
            c.sub_key,
            c.type_code,
            COALESCE(c.raw_obt, 0) AS raw_obt,
            COALESCE(c.raw_max, 0) AS raw_max,
            c.cnt,
            c.any_absent,
            COALESCE(ct.weightage_pct, 0) AS wt_pct,
            CASE WHEN COALESCE(c.raw_max, 0) > 0 THEN ROUND((COALESCE(c.raw_obt, 0) / c.raw_max) * 100.0, 2) ELSE 0 END AS pct,
            CASE WHEN COALESCE(c.raw_max, 0) > 0 AND COALESCE(ct.weightage_pct, 0) > 0
                 THEN ROUND(((COALESCE(c.raw_obt, 0) / c.raw_max) * ct.weightage_pct), 2)
                 ELSE 0 END AS weighted_marks
        FROM cell_agg c
        LEFT JOIN col_types ct ON ct.type_code = c.type_code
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
                FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name)
            ), '{}'::jsonb) AS cells,
            COALESCE((SELECT SUM(cw.raw_obt) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name)), 0) AS total_raw_obt,
            COALESCE((SELECT SUM(cw.raw_max) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name)), 0) AS total_raw_max,
            (
                SELECT CASE
                    WHEN SUM(cw.wt_pct) FILTER (WHERE cw.raw_max > 0) > 0 THEN
                        ROUND(SUM(cw.pct * cw.wt_pct) FILTER (WHERE cw.raw_max > 0) / SUM(cw.wt_pct) FILTER (WHERE cw.raw_max > 0), 2)
                    WHEN SUM(cw.raw_max) > 0 THEN
                        ROUND((SUM(cw.raw_obt) / SUM(cw.raw_max)) * 100.0, 2)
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
            'grade', CASE WHEN rt.final_pct IS NULL THEN '—'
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
            'term_code', v_res.term_code,
            'class_name', v_res.class_name,
            'section_name', v_res.section_name,
            'columns', v_columns,
            'rows', v_rows,
            'xp_earned', v_xp_earned
        ),
        'versions', v_versions,
        'revaluations', v_revals,
        'remedial_history', v_remedial
    );
END;
$function$;

COMMIT;
