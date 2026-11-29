-- ============================================================================
-- Migration 608: Results & Assessment RBAC Stored Procedures & Helper RPCs
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_ra_has_permission(
    p_school_id UUID,
    p_role TEXT,
    p_module TEXT,
    p_action TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_role TEXT := lower(btrim(COALESCE(p_role,'')));
    v_mod TEXT := lower(btrim(COALESCE(p_module,'evaluation')));
    v_act TEXT := lower(btrim(COALESCE(p_action,'view')));
    v_matrix JSONB;
    v_allowed BOOLEAN;
BEGIN
    IF v_role IN ('super_admin','superadmin','director','admin','principal','school_admin') THEN
        RETURN TRUE;
    END IF;

    SELECT permissions_matrix INTO v_matrix
    FROM public.ra_role_scopes
    WHERE school_id = p_school_id AND lower(role_name) = v_role AND status = 'Active'
    LIMIT 1;

    IF v_matrix IS NULL THEN
        -- Default safe teacher/student fallback
        IF v_role IN ('teacher','teacher_admin') AND v_mod IN ('evaluation','results','revaluation','remedial') AND v_act IN ('view','create','edit','export') THEN
            RETURN TRUE;
        ELSIF v_role IN ('student','parent') AND v_mod IN ('results','revaluation') AND v_act IN ('view','create') THEN
            RETURN TRUE;
        END IF;
        RETURN FALSE;
    END IF;

    v_allowed := COALESCE((v_matrix -> v_mod ->> v_act)::BOOLEAN, FALSE);
    RETURN v_allowed;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_duplicate_assessment(
    p_school_id UUID,
    p_assessment_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_src public.ra_assessments%ROWTYPE;
    v_new public.ra_assessments%ROWTYPE;
BEGIN
    SELECT * INTO v_src FROM public.ra_assessments WHERE id = p_assessment_id AND school_id = p_school_id;
    IF v_src.id IS NULL THEN RAISE EXCEPTION 'Source assessment not found.'; END IF;

    INSERT INTO public.ra_assessments (
        school_id, campus_id, assessment_source, assessment_code, title, assessment_type_code,
        academic_year, term_code, class_id, class_name, section_id, section_name,
        subject_id, subject_name, max_marks, passing_marks, weightage_pct,
        assessment_date, evaluation_deadline, instructions, evaluation_method,
        assigned_evaluator_id, assigned_evaluator_name, evaluation_status, moderation_status,
        visibility, created_by, updated_by
    ) VALUES (
        p_school_id, v_src.campus_id, 'DIRECT',
        v_src.assessment_code || '-COPY-' || upper(substr(gen_random_uuid()::TEXT,1,3)),
        v_src.title || ' (Copy)', v_src.assessment_type_code,
        v_src.academic_year, v_src.term_code, v_src.class_id, v_src.class_name, v_src.section_id, v_src.section_name,
        v_src.subject_id, v_src.subject_name, v_src.max_marks, v_src.passing_marks, v_src.weightage_pct,
        CURRENT_DATE, v_src.evaluation_deadline, v_src.instructions, v_src.evaluation_method,
        v_src.assigned_evaluator_id, v_src.assigned_evaluator_name, 'DRAFT', 'PENDING',
        v_src.visibility, p_actor_id, p_actor_id
    ) RETURNING * INTO v_new;

    RETURN row_to_json(v_new)::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_assign_evaluator(
    p_school_id UUID,
    p_assessment_id UUID,
    p_evaluator_id UUID,
    p_deadline TIMESTAMPTZ DEFAULT NULL,
    p_notes TEXT DEFAULT '',
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_eval_name TEXT;
    v_ass public.ra_assessments%ROWTYPE;
BEGIN
    SELECT full_name INTO v_eval_name FROM public.profiles WHERE id = p_evaluator_id AND school_id = p_school_id;
    IF v_eval_name IS NULL THEN RAISE EXCEPTION 'Evaluator not found in institution.'; END IF;

    SELECT * INTO v_ass FROM public.ra_assessments WHERE id = p_assessment_id AND school_id = p_school_id;
    IF v_ass.id IS NULL THEN RAISE EXCEPTION 'Assessment not found.'; END IF;

    INSERT INTO public.ra_evaluator_assignments (
        school_id, assessment_id, evaluator_id, class_name, section_name, subject_id, deadline_at, notes, assigned_by
    ) VALUES (
        p_school_id, p_assessment_id, p_evaluator_id, v_ass.class_name, v_ass.section_name, v_ass.subject_id, p_deadline, COALESCE(p_notes,''), p_actor_id
    )
    ON CONFLICT (assessment_id, evaluator_id) DO UPDATE SET
        deadline_at = COALESCE(EXCLUDED.deadline_at, ra_evaluator_assignments.deadline_at),
        status = 'ASSIGNED',
        notes = EXCLUDED.notes,
        assigned_at = now();

    UPDATE public.ra_assessments
    SET assigned_evaluator_id = p_evaluator_id,
        assigned_evaluator_name = v_eval_name,
        evaluation_deadline = COALESCE(p_deadline, evaluation_deadline),
        updated_by = p_actor_id, updated_at = now()
    WHERE id = p_assessment_id;

    INSERT INTO public.notifications (school_id, user_id, title, body, message, type, category, reference_id, reference_type, priority, created_by)
    VALUES (
        p_school_id, p_evaluator_id,
        format('Evaluator Assigned: %s', v_ass.title),
        format('You have been assigned to evaluate %s (%s - %s).', v_ass.title, v_ass.class_name, v_ass.subject_name),
        format('Assigned evaluation for %s (%s)', v_ass.title, v_ass.class_name),
        'evaluator_assigned', 'Academic', v_ass.id, 'ra_assessment', 'normal', p_actor_id
    );

    RETURN jsonb_build_object('assigned', TRUE, 'evaluator_name', v_eval_name, 'assessment_id', p_assessment_id);
END;
$$;
