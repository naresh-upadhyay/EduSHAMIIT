-- ============================================================================
-- Migration 611: Exam Management <-> Results & Assessment Deep Integration,
-- Class->Section->Subject Cascading, Unified Assessment Types,
-- Optional Term, XP-Only Improvement Exams, & Date Sheet Cleanup
-- ============================================================================

-- 1. Enrich exams & ra_assessments BEFORE dropping legacy exam_schedules
ALTER TABLE public.exams
    ADD COLUMN IF NOT EXISTS subject_name TEXT,
    ADD COLUMN IF NOT EXISTS term_code TEXT,
    ADD COLUMN IF NOT EXISTS counts_toward_result BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS xp_reward INTEGER NOT NULL DEFAULT 0;

-- Backfill subject_name from subjects / exam_schedules prior to cleanup
UPDATE public.exams e
SET subject_name = COALESCE(
    NULLIF(btrim(e.subject_name), ''),
    (SELECT s.name FROM public.subjects s WHERE s.id = e.subject_id LIMIT 1),
    (SELECT es.subject_name FROM public.exam_schedules es WHERE es.exam_id = e.id ORDER BY es.created_at LIMIT 1),
    'General'
);

-- Normalize legacy category names so Exam Management & Results Assessment match 1:1
UPDATE public.exams
SET exam_category = CASE
    WHEN lower(btrim(COALESCE(exam_category, ''))) IN ('practical exam', 'practical') THEN 'Practical'
    WHEN lower(btrim(COALESCE(exam_category, ''))) IN ('final exam', 'annual examination', 'annual exam', 'term exam') THEN 'Term Exam'
    WHEN lower(btrim(COALESCE(exam_category, ''))) = 'mid term' THEN 'Mid Term'
    WHEN lower(btrim(COALESCE(exam_category, ''))) = 'half yearly' THEN 'Half Yearly'
    WHEN lower(btrim(COALESCE(exam_category, ''))) = 'pre board' THEN 'Pre Board'
    WHEN lower(btrim(COALESCE(exam_category, ''))) = 'quarterly' THEN 'Quarterly'
    WHEN lower(btrim(COALESCE(exam_category, ''))) = 'unit test' THEN 'Unit Test'
    ELSE COALESCE(NULLIF(btrim(exam_category), ''), 'Unit Test')
END;

-- Drop legacy restrictive subject FK so academic_subjects IDs from Class Management work seamlessly
ALTER TABLE public.exams DROP CONSTRAINT IF EXISTS exams_subject_id_fkey;
ALTER TABLE public.ra_assessments DROP CONSTRAINT IF EXISTS ra_assessments_subject_id_fkey;

-- Allow optional term_code on ra_assessments & track counts_toward_result / xp_reward
ALTER TABLE public.ra_assessments ALTER COLUMN term_code DROP NOT NULL;
ALTER TABLE public.ra_assessments
    ADD COLUMN IF NOT EXISTS counts_toward_result BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS xp_reward INTEGER NOT NULL DEFAULT 0;

-- Drop redundant Examination Date Sheet infrastructure
ALTER TABLE public.exam_marks_entries DROP CONSTRAINT IF EXISTS exam_marks_entries_schedule_id_fkey;
ALTER TABLE public.exam_marks_entries DROP COLUMN IF EXISTS schedule_id;
DROP TABLE IF EXISTS public.exam_schedules CASCADE;

-- Drop redundant duplicate EXAM_CATEGORY lookup table entries (now unified under ra_assessment_type_configs)
DELETE FROM public.lookup_values lv
USING public.lookup_keys lk
WHERE lv.lookup_key_id = lk.id AND lk.key_code = 'EXAM_CATEGORY';
DELETE FROM public.lookup_keys WHERE key_code = 'EXAM_CATEGORY';

-- 2. Unify Assessment Types & Exam Categories in ra_assessment_type_configs
ALTER TABLE public.ra_assessment_type_configs
    ADD COLUMN IF NOT EXISTS applies_to VARCHAR(30) NOT NULL DEFAULT 'EXAM';

ALTER TABLE public.ra_assessment_type_configs
    DROP CONSTRAINT IF EXISTS ra_assessment_type_configs_applies_to_check;
ALTER TABLE public.ra_assessment_type_configs
    ADD CONSTRAINT ra_assessment_type_configs_applies_to_check
    CHECK (applies_to IN ('EXAM', 'WORK_ASSIGNMENT', 'BOTH'));

UPDATE public.ra_assessment_type_configs
SET applies_to = CASE
    WHEN type_code IN ('ASSIGNMENT', 'CLASSWORK') THEN 'WORK_ASSIGNMENT'
    WHEN type_code = 'PROJECT' THEN 'BOTH'
    ELSE 'EXAM'
END;

-- Seed all standard Exam categories into ra_assessment_type_configs across every school
INSERT INTO public.ra_assessment_type_configs (
    school_id, type_name, type_code, category, description, icon_name,
    default_weightage, sort_order, allow_revaluation, applies_to
)
SELECT s.id, v.type_name, v.type_code, v.category, v.description, v.icon_name,
       v.default_weightage, v.sort_order, v.allow_revaluation, v.applies_to
FROM public.schools s
CROSS JOIN (
    VALUES
        ('Unit Test',        'UNIT_TEST',        'Summative', 'Short chapter / unit assessment',                        'quiz',        10.00, 1,  TRUE,  'EXAM'),
        ('Mid Term',         'MID_TERM',         'Summative', 'Mid-term examination',                                  'event_note',  25.00, 2,  TRUE,  'EXAM'),
        ('Quarterly',        'QUARTERLY',        'Summative', 'Quarterly examination',                                 'event_note',  20.00, 3,  TRUE,  'EXAM'),
        ('Half Yearly',      'HALF_YEARLY',      'Summative', 'Half-yearly comprehensive examination',                 'event_note',  30.00, 4,  TRUE,  'EXAM'),
        ('Pre Board',        'PRE_BOARD',        'Summative', 'Pre-board preparatory examination',                     'school',      30.00, 5,  TRUE,  'EXAM'),
        ('Term Exam',        'TERM_EXAM',        'Summative', 'Periodic / Final term examination',                     'event_note',  50.00, 6,  TRUE,  'EXAM'),
        ('Practical',        'PRACTICAL',        'Practical', 'Lab / practical examination (Science, IT, etc.)',       'science',     15.00, 7,  TRUE,  'EXAM'),
        ('Oral / Viva',      'ORAL_VIVA',        'Summative', 'Oral assessment / viva voce',                           'mic',         10.00, 8,  FALSE, 'EXAM'),
        ('Online Test',      'ONLINE_TEST',      'Summative', 'Computer-based / online examination',                   'computer',    10.00, 9,  TRUE,  'EXAM'),
        ('Improvement Exam', 'IMPROVEMENT_EXAM', 'Summative', 'Student improvement / practice exam (XP or grade boost)', 'trending_up', 0.00, 10, FALSE, 'EXAM'),
        ('Project',          'PROJECT',          'Project',   'Extended research & practical project work',            'layers',      10.00, 11, FALSE, 'BOTH'),
        ('Assignment',       'ASSIGNMENT',       'Formative', 'Work Assignment task to reinforce learning',            'assignment',  10.00, 12, FALSE, 'WORK_ASSIGNMENT'),
        ('Classwork',        'CLASSWORK',        'Formative', 'In-class exercises & guided work assignment',           'menu_book',    5.00, 13, FALSE, 'WORK_ASSIGNMENT')
) AS v(type_name, type_code, category, description, icon_name, default_weightage, sort_order, allow_revaluation, applies_to)
ON CONFLICT (school_id, type_code) DO UPDATE
SET applies_to = EXCLUDED.applies_to;

-- 3. Resolve Assessment Type Code reliably (handles exact type_name, type_code & legacy aliases)
CREATE OR REPLACE FUNCTION public.fn_ra_resolve_assessment_type_code(
    p_school_id UUID,
    p_raw TEXT
)
RETURNS TEXT
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_clean TEXT := lower(btrim(COALESCE(p_raw, '')));
    v_code TEXT;
BEGIN
    IF v_clean = '' THEN
        RETURN 'UNIT_TEST';
    END IF;

    SELECT type_code INTO v_code
    FROM public.ra_assessment_type_configs
    WHERE school_id = p_school_id
      AND (lower(type_code) = v_clean OR lower(type_name) = v_clean OR lower(replace(type_code, '_', ' ')) = v_clean)
    ORDER BY sort_order
    LIMIT 1;

    IF v_code IS NOT NULL THEN
        RETURN v_code;
    END IF;

    RETURN CASE
        WHEN v_clean LIKE '%practical%' THEN 'PRACTICAL'
        WHEN v_clean LIKE '%unit%' THEN 'UNIT_TEST'
        WHEN v_clean LIKE '%mid%' THEN 'MID_TERM'
        WHEN v_clean LIKE '%half%' THEN 'HALF_YEARLY'
        WHEN v_clean LIKE '%pre%board%' THEN 'PRE_BOARD'
        WHEN v_clean LIKE '%quarter%' THEN 'QUARTERLY'
        WHEN v_clean LIKE '%oral%' OR v_clean LIKE '%viva%' THEN 'ORAL_VIVA'
        WHEN v_clean LIKE '%online%' THEN 'ONLINE_TEST'
        WHEN v_clean LIKE '%improv%' OR v_clean LIKE '%practice%' THEN 'IMPROVEMENT_EXAM'
        WHEN v_clean LIKE '%project%' THEN 'PROJECT'
        WHEN v_clean LIKE '%final%' OR v_clean LIKE '%annual%' OR v_clean LIKE '%term%' THEN 'TERM_EXAM'
        ELSE 'UNIT_TEST'
    END;
END;
$$;

-- 4. Single-Exam Idempotent Real-Time Sync to Results & Assessment
CREATE OR REPLACE FUNCTION public.fn_ra_sync_single_exam(p_exam_id UUID)
RETURNS VOID
LANGUAGE plpgsql AS $$
DECLARE
    v_exam RECORD;
    v_teacher_name TEXT;
    v_sub_name TEXT;
    v_cls_name TEXT;
    v_sec_name TEXT;
    v_type_code TEXT;
    v_fy TEXT;
    v_term TEXT;
    v_wt NUMERIC;
    v_eval_status TEXT;
    v_mod_status TEXT;
    v_existing_id UUID;
BEGIN
    SELECT e.* INTO v_exam FROM public.exams e WHERE e.id = p_exam_id;
    IF NOT FOUND OR v_exam.school_id IS NULL THEN
        RETURN;
    END IF;

    -- XP-Only Student Improvement / Non-Evaluated exams or cancelled exams stay excluded from graded Results & Assessment
    IF COALESCE(v_exam.counts_toward_result, TRUE) = FALSE OR lower(COALESCE(v_exam.status, '')) = 'cancelled' THEN
        UPDATE public.ra_assessments
        SET is_archived = TRUE,
            counts_toward_result = FALSE,
            evaluation_status = CASE WHEN lower(COALESCE(v_exam.status, '')) = 'cancelled' THEN 'CANCELLED' ELSE evaluation_status END,
            updated_at = now()
        WHERE exam_id = p_exam_id;
        RETURN;
    END IF;

    SELECT COALESCE(full_name, 'Assigned Teacher') INTO v_teacher_name
    FROM public.profiles WHERE id = v_exam.teacher_id LIMIT 1;
    v_teacher_name := COALESCE(v_teacher_name, 'Assigned Teacher');

    v_cls_name := COALESCE(
        NULLIF(btrim(v_exam.target_classes ->> 0), ''),
        (SELECT name FROM public.academic_classes WHERE school_id = v_exam.school_id AND deleted_at IS NULL ORDER BY display_order, name LIMIT 1),
        'Class 10'
    );

    v_sec_name := NULLIF(btrim(v_exam.applicable_sections ->> 0), '');
    IF v_sec_name IS NULL THEN
        IF v_cls_name ~ '^[A-Za-z0-9 ]+-[A-Za-z0-9]+$' THEN
            v_sec_name := split_part(v_cls_name, '-', 2);
        ELSE
            v_sec_name := 'All';
        END IF;
    END IF;

    v_sub_name := COALESCE(
        NULLIF(btrim(v_exam.subject_name), ''),
        (SELECT name FROM public.academic_subjects WHERE id = v_exam.subject_id LIMIT 1),
        (SELECT name FROM public.subjects WHERE id = v_exam.subject_id LIMIT 1),
        'General'
    );

    v_type_code := public.fn_ra_resolve_assessment_type_code(
        v_exam.school_id,
        COALESCE(NULLIF(btrim(v_exam.exam_category), ''), NULLIF(btrim(v_exam.paper_type), ''), v_exam.exam_type)
    );

    SELECT COALESCE(default_weightage, 15.00) INTO v_wt
    FROM public.ra_assessment_type_configs
    WHERE school_id = v_exam.school_id AND type_code = v_type_code
    LIMIT 1;

    v_fy := COALESCE(public.fn_ra_normalize_fy(v_exam.academic_session), '2026-27');
    v_term := NULLIF(btrim(COALESCE(v_exam.term_code, '')), '');

    v_eval_status := CASE
        WHEN lower(COALESCE(v_exam.status, '')) = 'published' THEN 'APPROVED'
        WHEN lower(COALESCE(v_exam.status, '')) = 'completed' THEN 'SUBMITTED'
        WHEN lower(COALESCE(v_exam.status, '')) = 'draft' THEN 'DRAFT'
        ELSE 'IN_PROGRESS'
    END;
    v_mod_status := CASE WHEN lower(COALESCE(v_exam.status, '')) = 'published' THEN 'APPROVED' ELSE 'PENDING' END;

    SELECT id INTO v_existing_id
    FROM public.ra_assessments
    WHERE exam_id = p_exam_id
    ORDER BY created_at
    LIMIT 1;

    IF v_existing_id IS NOT NULL THEN
        UPDATE public.ra_assessments
        SET title = COALESCE(NULLIF(btrim(v_exam.title), ''), title),
            assessment_type_code = v_type_code,
            academic_year = v_fy,
            term_code = v_term,
            class_name = v_cls_name,
            section_name = v_sec_name,
            subject_id = v_exam.subject_id,
            subject_name = v_sub_name,
            max_marks = GREATEST(1, COALESCE(v_exam.total_marks, 100))::NUMERIC(8,2),
            passing_marks = GREATEST(0, COALESCE(v_exam.passing_marks, 33))::NUMERIC(8,2),
            assessment_date = COALESCE(v_exam.exam_date, assessment_date),
            instructions = COALESCE(v_exam.instructions, instructions),
            assigned_evaluator_id = COALESCE(v_exam.teacher_id, assigned_evaluator_id),
            assigned_evaluator_name = v_teacher_name,
            counts_toward_result = TRUE,
            xp_reward = COALESCE(v_exam.xp_reward, 0),
            is_archived = FALSE,
            updated_at = now()
        WHERE id = v_existing_id;
    ELSE
        INSERT INTO public.ra_assessments (
            school_id, exam_id, assessment_source, assessment_code, title, assessment_type_code,
            academic_year, term_code, class_name, section_name, subject_id, subject_name,
            max_marks, passing_marks, weightage_pct, assessment_date, instructions,
            assigned_evaluator_id, assigned_evaluator_name, evaluation_status, moderation_status,
            counts_toward_result, xp_reward, created_by
        )
        VALUES (
            v_exam.school_id, v_exam.id, 'EXAM',
            COALESCE(NULLIF(btrim(v_exam.exam_code), ''), 'EX-' || upper(substr(v_exam.id::TEXT, 1, 6))),
            COALESCE(NULLIF(btrim(v_exam.title), ''), 'Examination'),
            v_type_code, v_fy, v_term, v_cls_name, v_sec_name, v_exam.subject_id, v_sub_name,
            GREATEST(1, COALESCE(v_exam.total_marks, 100))::NUMERIC(8,2),
            GREATEST(0, COALESCE(v_exam.passing_marks, 33))::NUMERIC(8,2),
            COALESCE(v_wt, 15.00),
            COALESCE(v_exam.exam_date, CURRENT_DATE), COALESCE(v_exam.instructions, ''),
            v_exam.teacher_id, v_teacher_name, v_eval_status, v_mod_status,
            TRUE, COALESCE(v_exam.xp_reward, 0), v_exam.created_by
        );
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_exams_sync_ra()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        UPDATE public.ra_assessments
        SET is_archived = TRUE, updated_at = now()
        WHERE exam_id = OLD.id;
        RETURN OLD;
    END IF;
    PERFORM public.fn_ra_sync_single_exam(NEW.id);
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_exams_sync_ra ON public.exams;
CREATE TRIGGER trg_exams_sync_ra
    AFTER INSERT OR UPDATE OR DELETE ON public.exams
    FOR EACH ROW EXECUTE FUNCTION public.fn_trg_exams_sync_ra();

-- Backfill / re-sync ALL existing exams cleanly so academic_year, subject_name, practical types match immediately!
DO $$
DECLARE
    v_eid UUID;
BEGIN
    FOR v_eid IN SELECT id FROM public.exams WHERE school_id IS NOT NULL LOOP
        PERFORM public.fn_ra_sync_single_exam(v_eid);
    END LOOP;
END $$;

-- 5. Update fn_ra_upsert_assessment_type to persist applies_to
CREATE OR REPLACE FUNCTION public.fn_ra_upsert_assessment_type(
    p_school_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_name TEXT := btrim(COALESCE(p_payload ->> 'type_name',''));
    v_code TEXT := upper(regexp_replace(btrim(COALESCE(NULLIF(p_payload ->> 'type_code',''), v_name)), '[^A-Za-z0-9]+', '_', 'g'));
    v_applies TEXT := COALESCE(NULLIF(upper(btrim(p_payload ->> 'applies_to')), ''), 'EXAM');
    v_row public.ra_assessment_type_configs%ROWTYPE;
BEGIN
    IF v_name = '' THEN RAISE EXCEPTION 'Assessment Type name is required.'; END IF;
    IF v_applies NOT IN ('EXAM', 'WORK_ASSIGNMENT', 'BOTH') THEN v_applies := 'EXAM'; END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.ra_assessment_type_configs (
            school_id, type_name, type_code, category, applies_to, description, default_weightage,
            marks_entry_mode, calculation_mode, include_in_final, all_classes, all_subjects,
            allow_multiple_instances, include_in_grade_calculation, show_in_report_card,
            allow_remarks, require_moderation, allow_revaluation, status, created_by, updated_by
        ) VALUES (
            p_school_id, v_name, v_code, COALESCE(NULLIF(p_payload ->> 'category',''),'Summative'), v_applies,
            COALESCE(p_payload ->> 'description',''), COALESCE((p_payload ->> 'default_weightage')::NUMERIC, 10),
            COALESCE(NULLIF(p_payload ->> 'marks_entry_mode',''),'NUMERICAL'), COALESCE(NULLIF(p_payload ->> 'calculation_mode',''),'TOTAL'),
            COALESCE((p_payload ->> 'include_in_final')::BOOLEAN, TRUE), COALESCE((p_payload ->> 'all_classes')::BOOLEAN, TRUE),
            COALESCE((p_payload ->> 'all_subjects')::BOOLEAN, TRUE), COALESCE((p_payload ->> 'allow_multiple_instances')::BOOLEAN, TRUE),
            COALESCE((p_payload ->> 'include_in_grade_calculation')::BOOLEAN, TRUE), COALESCE((p_payload ->> 'show_in_report_card')::BOOLEAN, TRUE),
            COALESCE((p_payload ->> 'allow_remarks')::BOOLEAN, TRUE), COALESCE((p_payload ->> 'require_moderation')::BOOLEAN, TRUE),
            COALESCE((p_payload ->> 'allow_revaluation')::BOOLEAN, FALSE), COALESCE(NULLIF(p_payload ->> 'status',''),'Active'),
            p_actor_id, p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_assessment_type_configs
        SET type_name = v_name,
            type_code = v_code,
            category = COALESCE(NULLIF(p_payload ->> 'category',''), category),
            applies_to = v_applies,
            description = COALESCE(p_payload ->> 'description', description),
            default_weightage = COALESCE((p_payload ->> 'default_weightage')::NUMERIC, default_weightage),
            marks_entry_mode = COALESCE(NULLIF(p_payload ->> 'marks_entry_mode',''), marks_entry_mode),
            calculation_mode = COALESCE(NULLIF(p_payload ->> 'calculation_mode',''), calculation_mode),
            include_in_final = COALESCE((p_payload ->> 'include_in_final')::BOOLEAN, include_in_final),
            all_classes = COALESCE((p_payload ->> 'all_classes')::BOOLEAN, all_classes),
            all_subjects = COALESCE((p_payload ->> 'all_subjects')::BOOLEAN, all_subjects),
            allow_multiple_instances = COALESCE((p_payload ->> 'allow_multiple_instances')::BOOLEAN, allow_multiple_instances),
            include_in_grade_calculation = COALESCE((p_payload ->> 'include_in_grade_calculation')::BOOLEAN, include_in_grade_calculation),
            show_in_report_card = COALESCE((p_payload ->> 'show_in_report_card')::BOOLEAN, show_in_report_card),
            allow_remarks = COALESCE((p_payload ->> 'allow_remarks')::BOOLEAN, allow_remarks),
            require_moderation = COALESCE((p_payload ->> 'require_moderation')::BOOLEAN, require_moderation),
            allow_revaluation = COALESCE((p_payload ->> 'allow_revaluation')::BOOLEAN, allow_revaluation),
            status = COALESCE(NULLIF(p_payload ->> 'status',''), status),
            updated_by = p_actor_id, updated_at = now()
        WHERE id = v_id AND school_id = p_school_id RETURNING * INTO v_row;
    END IF;
    RETURN row_to_json(v_row)::jsonb;
END;
$$;

-- 6. Include applies_to inside fn_ra_get_filter_options
DROP FUNCTION IF EXISTS public.fn_ra_get_filter_options(UUID, TEXT, UUID);
CREATE OR REPLACE FUNCTION public.fn_ra_get_filter_options(
    p_school_id UUID,
    p_role TEXT DEFAULT '',
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_role TEXT := lower(btrim(COALESCE(p_role, '')));
    v_is_super BOOLEAN := v_role IN ('super_admin','superadmin','platform_admin');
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

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order, lv.value_name DESC), '[]'::jsonb)
    INTO v_fy
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'FINANCIAL_YEAR' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_terms
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'ASSESSMENT_TERM' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_modes
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'MARKS_ENTRY_MODE' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_absent
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'ABSENT_CODE' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_rounding
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'ROUNDING_METHOD' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_calc
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'CALCULATION_METHOD' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_reval_types
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'REVALUATION_TYPE' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_remedial_types
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'REMEDIAL_PROGRAM_TYPE' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_result_statuses
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'RESULT_STATUS' AND lk.deleted_at IS NULL;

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
        SELECT DISTINCT ON (lower(btrim(name))) id, btrim(name) AS name, COALESCE(code,'') AS code
        FROM (
            SELECT id, name, COALESCE(code,'') AS code, created_at FROM public.academic_subjects WHERE school_id = p_school_id AND deleted_at IS NULL AND COALESCE(status,'ACTIVE') = 'ACTIVE'
            UNION ALL
            SELECT id, name, ''::TEXT AS code, created_at FROM public.subjects WHERE school_id = p_school_id
        ) raw_sub
        WHERE btrim(COALESCE(name,'')) <> ''
        ORDER BY lower(btrim(name)), created_at DESC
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
        SELECT DISTINCT ON (lower(c.name), lower(COALESCE(sec.name, 'ALL_SECTIONS')), lower(s.name))
               s.id AS subject_id,
               btrim(s.name) AS subject_name,
               COALESCE(s.code,'') AS subject_code,
               btrim(c.name) AS class_name,
               COALESCE(btrim(sec.name), 'ALL_SECTIONS') AS section_name,
               COALESCE(csa.academic_year, '2026-27') AS academic_year
        FROM public.class_subject_assignments csa
        JOIN public.academic_classes c ON c.id = csa.class_id AND c.deleted_at IS NULL
        LEFT JOIN public.academic_sections sec ON sec.id = csa.section_id AND sec.deleted_at IS NULL
        JOIN public.academic_subjects s ON s.id = csa.subject_id AND s.deleted_at IS NULL
        WHERE csa.school_id = p_school_id
          AND UPPER(COALESCE(csa.status, 'ACTIVE')) = 'ACTIVE'
          AND UPPER(COALESCE(s.status, 'ACTIVE')) = 'ACTIVE'
    ) off_q;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', full_name, 'role', role, 'department', COALESCE(department,'')) ORDER BY full_name), '[]'::jsonb)
    INTO v_evaluators
    FROM public.profiles
    WHERE school_id = p_school_id AND role IN ('teacher','teacher_admin','admin','super_admin','hr');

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
$$;

-- 7. Support p_exam_id & optional term_code in fn_ra_list_assessments and fn_ra_list_results,
--    and exclude non-academic XP-only exams from fn_ra_recalculate_results
DROP FUNCTION IF EXISTS public.fn_ra_list_assessments(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER, UUID, TEXT);
CREATE OR REPLACE FUNCTION public.fn_ra_list_assessments(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT NULL,
    p_term_code TEXT DEFAULT NULL,
    p_assessment_source TEXT DEFAULT 'ALL',
    p_assessment_type_code TEXT DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL,
    p_subject_name TEXT DEFAULT NULL,
    p_evaluation_status TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'assessment_date',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 10,
    p_actor_id UUID DEFAULT NULL,
    p_actor_role TEXT DEFAULT '',
    p_exam_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_total INTEGER := 0;
    v_rows JSONB := '[]'::jsonb;
    v_kpis JSONB;
    v_by_class JSONB;
    v_by_subject JSONB;
    v_by_evaluator JSONB;
    v_sort_col TEXT;
    v_sort_dir TEXT := CASE WHEN lower(COALESCE(p_sort_order,'desc')) = 'asc' THEN 'ASC' ELSE 'DESC' END;
    v_sql TEXT;
BEGIN
    v_sort_col := CASE lower(COALESCE(p_sort_by,'assessment_date'))
        WHEN 'title' THEN 'a.title'
        WHEN 'max_marks' THEN 'a.max_marks'
        WHEN 'class_name' THEN 'a.class_name'
        WHEN 'subject_name' THEN 'a.subject_name'
        WHEN 'evaluation_status' THEN 'a.evaluation_status'
        WHEN 'moderation_status' THEN 'a.moderation_status'
        ELSE 'a.assessment_date'
    END;

    WITH filtered AS (
        SELECT a.*,
            COALESCE((SELECT COUNT(*) FROM public.student_class_assignments sca
                      JOIN public.academic_classes ac ON ac.id = sca.class_id
                      LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
                      WHERE sca.school_id = a.school_id AND lower(ac.name) = lower(a.class_name)
                        AND (a.section_name IS NULL OR a.section_name IN ('All','') OR lower(sec.name) = lower(a.section_name) OR lower(sec.name) LIKE '%' || lower(a.section_name))
            ), 0) AS target_students_count,
            COALESCE((SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> 'PENDING'), 0) AS evaluated_count
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id
          AND a.is_archived = FALSE
          AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND (p_exam_id IS NULL OR a.exam_id = p_exam_id)
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR upper(btrim(p_term_code)) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
          AND (p_assessment_source IS NULL OR upper(btrim(p_assessment_source)) IN ('','ALL') OR a.assessment_source = upper(btrim(p_assessment_source)))
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL')
               OR lower(a.section_name) IN ('all', lower(p_section_name))
               OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
          AND (p_evaluation_status IS NULL OR btrim(p_evaluation_status) IN ('','ALL') OR a.evaluation_status = upper(btrim(p_evaluation_status)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR a.title ILIKE '%' || btrim(p_search) || '%' OR a.assessment_code ILIKE '%' || btrim(p_search) || '%' OR a.subject_name ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT
        COUNT(*),
        jsonb_build_object(
            'total_assessments', COUNT(*),
            'pending_evaluation', COUNT(*) FILTER (WHERE evaluation_status IN ('DRAFT','IN_PROGRESS','RETURNED')),
            'in_progress', COUNT(*) FILTER (WHERE evaluation_status = 'IN_PROGRESS'),
            'completed_evaluations', COUNT(*) FILTER (WHERE evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')),
            'pending_verification', COUNT(*) FILTER (WHERE evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION')),
            'overdue_evaluations', COUNT(*) FILTER (WHERE evaluation_deadline IS NOT NULL AND evaluation_deadline < now() AND evaluation_status IN ('DRAFT','IN_PROGRESS','RETURNED')),
            'total_mark_entries', COALESCE(SUM(evaluated_count), 0),
            'pending_mark_entries', COALESCE(SUM(GREATEST(0, target_students_count - evaluated_count)), 0),
            'completion_pct', CASE WHEN COALESCE(SUM(target_students_count),0) > 0 THEN ROUND((SUM(evaluated_count)::NUMERIC / SUM(target_students_count)) * 100.0, 1) ELSE 0 END
        )
    INTO v_total, v_kpis
    FROM filtered;

    v_sql := format($q$
        SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb), '[]'::jsonb)
        FROM (
            SELECT a.id, a.school_id, a.exam_id, a.work_item_id, a.assessment_source,
                   a.assessment_code, a.title, a.assessment_type_code, a.academic_year, COALESCE(a.term_code, '') AS term_code,
                   a.class_name, a.section_name, a.subject_id, a.subject_name,
                   a.max_marks, a.passing_marks, a.weightage_pct, a.assessment_date,
                   a.evaluation_deadline, a.instructions, a.evaluation_method,
                   a.assigned_evaluator_id, COALESCE(a.assigned_evaluator_name, 'Unassigned') AS assigned_evaluator_name,
                   a.evaluation_status, a.moderation_status, a.is_locked,
                   COALESCE((SELECT COUNT(*) FROM public.student_class_assignments sca
                             JOIN public.academic_classes ac ON ac.id = sca.class_id
                             LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
                             WHERE sca.school_id = a.school_id AND lower(ac.name) = lower(a.class_name)
                               AND (a.section_name IS NULL OR a.section_name IN ('All','') OR lower(sec.name) = lower(a.section_name) OR lower(sec.name) LIKE '%%' || lower(a.section_name))
                   ), 0) AS total_students,
                   COALESCE((SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> 'PENDING'), 0) AS evaluated_students,
                   COALESCE((SELECT ROUND(AVG(sm.percentage), 1) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.attendance_status = 'PRESENT' AND sm.percentage IS NOT NULL), 0) AS avg_percentage
            FROM public.ra_assessments a
            WHERE a.school_id = $1
              AND a.is_archived = FALSE
              AND COALESCE(a.counts_toward_result, TRUE) = TRUE
              AND ($13 IS NULL OR a.exam_id = $13)
              AND ($2 IS NULL OR a.academic_year = $2)
              AND ($3 IS NULL OR upper(btrim($3)) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = $3)
              AND ($4 IS NULL OR upper(btrim($4)) IN ('','ALL') OR a.assessment_source = upper(btrim($4)))
              AND ($5 IS NULL OR btrim($5) IN ('','ALL') OR a.assessment_type_code = $5)
              AND ($6 IS NULL OR btrim($6) IN ('','All Classes','ALL') OR lower(a.class_name) = lower($6))
              AND ($7 IS NULL OR btrim($7) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower($7)) OR lower(a.section_name) LIKE '%%' || lower($7))
              AND ($8 IS NULL OR btrim($8) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower($8))
              AND ($9 IS NULL OR btrim($9) IN ('','ALL') OR a.evaluation_status = upper(btrim($9)))
              AND ($10 IS NULL OR btrim($10) = '' OR a.title ILIKE '%%' || btrim($10) || '%%' OR a.assessment_code ILIKE '%%' || btrim($10) || '%%' OR a.subject_name ILIKE '%%' || btrim($10) || '%%')
            ORDER BY %s %s, a.created_at DESC
            LIMIT $11 OFFSET $12
        ) t
    $q$, v_sort_col, v_sort_dir);

    EXECUTE v_sql INTO v_rows USING
        p_school_id, v_fy, p_term_code, p_assessment_source, p_assessment_type_code,
        p_class_name, p_section_name, p_subject_name, p_evaluation_status, p_search, v_limit, v_offset, p_exam_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY label), '[]'::jsonb)
    INTO v_by_class
    FROM (
        SELECT a.class_name AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE a.evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND (p_exam_id IS NULL OR a.exam_id = p_exam_id)
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR upper(btrim(p_term_code)) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
        GROUP BY a.class_name
    ) bc;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY label), '[]'::jsonb)
    INTO v_by_subject
    FROM (
        SELECT a.subject_name AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE a.evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND (p_exam_id IS NULL OR a.exam_id = p_exam_id)
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR upper(btrim(p_term_code)) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
        GROUP BY a.subject_name
    ) bs;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY total DESC), '[]'::jsonb)
    INTO v_by_evaluator
    FROM (
        SELECT COALESCE(a.assigned_evaluator_name, 'Unassigned') AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE a.evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND (p_exam_id IS NULL OR a.exam_id = p_exam_id)
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR upper(btrim(p_term_code)) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
        GROUP BY COALESCE(a.assigned_evaluator_name, 'Unassigned')
        LIMIT 8
    ) be;

    RETURN jsonb_build_object(
        'items', v_rows,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis,
        'by_class', v_by_class,
        'by_subject', v_by_subject,
        'by_evaluator', v_by_evaluator
    );
END;
$$;

-- 8. Ensure fn_ra_recalculate_results excludes non-academic XP-only exams
CREATE OR REPLACE FUNCTION public.fn_ra_recalculate_results(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT '2026-27',
    p_term_code TEXT DEFAULT 'TERM_1',
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL,
    p_create_revision BOOLEAN DEFAULT FALSE,
    p_revision_reason TEXT DEFAULT 'Automated result generation',
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_academic_year), '2026-27');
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
BEGIN
    SELECT general_settings INTO v_settings FROM public.ra_module_settings WHERE school_id = p_school_id LIMIT 1;
    v_min_pass := COALESCE((v_settings ->> 'min_pass_percentage')::NUMERIC, 40.0);

    SELECT id, COALESCE(version, 1) INTO v_scheme_id, v_scheme_ver
    FROM public.exam_grading_schemes
    WHERE school_id = p_school_id AND is_default = TRUE
    ORDER BY created_at DESC LIMIT 1;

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
          AND (p_term_code IS NULL OR upper(btrim(p_term_code)) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
          AND (p_class_name IS NULL OR p_class_name IN ('','All Classes') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR p_section_name IN ('','All') OR a.section_name IN ('All', p_section_name))
    LOOP
        SELECT * INTO v_existing
        FROM public.ra_student_results
        WHERE school_id = p_school_id AND student_id = v_student.student_id
          AND academic_year = v_fy AND term_code = COALESCE(NULLIF(p_term_code,''),'TERM_1')
          AND assessment_type_code = 'ALL';

        IF v_existing.id IS NOT NULL AND v_existing.is_published = TRUE AND NOT p_create_revision THEN
            CONTINUE;
        END IF;

        SELECT
            COALESCE(jsonb_agg(jsonb_build_object(
                'subject_name', sub_name,
                'obtained_marks', sub_obt,
                'max_marks', sub_max,
                'percentage', CASE WHEN sub_max > 0 THEN ROUND((sub_obt / sub_max) * 100.0, 2) ELSE 0 END,
                'grade', (public.fn_ra_resolve_grade(p_school_id, CASE WHEN sub_max > 0 THEN (sub_obt / sub_max) * 100.0 ELSE 0 END, v_scheme_id) ->> 'grade'),
                'grade_point', COALESCE((public.fn_ra_resolve_grade(p_school_id, CASE WHEN sub_max > 0 THEN (sub_obt / sub_max) * 100.0 ELSE 0 END, v_scheme_id) ->> 'grade_point')::NUMERIC, 0),
                'is_pass', CASE WHEN sub_max > 0 THEN ((sub_obt / sub_max) * 100.0) >= v_min_pass ELSE TRUE END
            ) ORDER BY sub_name), '[]'::jsonb),
            COALESCE(SUM(sub_obt), 0),
            COALESCE(SUM(sub_max), 0)
        INTO v_subjects, v_tot_obt, v_tot_max
        FROM (
            SELECT a.subject_name AS sub_name,
                   SUM(COALESCE(sm.final_marks, 0)) FILTER (WHERE sm.attendance_status = 'PRESENT') AS sub_obt,
                   SUM(a.max_marks) FILTER (WHERE COALESCE(sm.attendance_status,'PRESENT') <> 'EXEMPTED') AS sub_max
            FROM public.ra_assessments a
            JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = v_student.student_id
            WHERE a.school_id = p_school_id AND a.is_archived = FALSE
              AND COALESCE(a.counts_toward_result, TRUE) = TRUE
              AND a.academic_year = v_fy
              AND (p_term_code IS NULL OR upper(btrim(p_term_code)) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
            GROUP BY a.subject_name
        ) subj_agg;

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
                p_school_id, v_student.student_id, v_fy, COALESCE(NULLIF(p_term_code,''),'TERM_1'), 'ALL',
                v_student.class_name, v_student.section_name, v_tot_max, v_tot_obt, v_pct,
                v_grade_obj ->> 'grade', (v_grade_obj ->> 'grade_point')::NUMERIC, (v_grade_obj ->> 'grade_point')::NUMERIC,
                v_res_status,
                CASE WHEN v_res_status = 'FAIL' THEN 'REMEDIAL_REQUIRED' ELSE 'PROMOTED / ELIGIBLE' END,
                v_subjects, COALESCE(v_settings, '{}'::jsonb), v_scheme_id, v_scheme_ver,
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
                current_version_no = v_ver_no,
                approval_status = CASE WHEN v_existing.is_published THEN 'REVISED' ELSE approval_status END,
                updated_by = p_actor_id, updated_at = now()
            WHERE id = v_existing.id
            RETURNING id INTO v_res_id;
        END IF;

        INSERT INTO public.ra_result_versions (
            result_id, school_id, version_no, reason, trigger_source,
            total_obtained_marks, total_max_marks, percentage, grade, result_status,
            subject_breakdown_snapshot, changed_by
        ) VALUES (
            v_res_id, p_school_id, v_ver_no, p_revision_reason, 'CALCULATION',
            v_tot_obt, v_tot_max, v_pct, v_grade_obj ->> 'grade', v_res_status,
            v_subjects, p_actor_id
        ) ON CONFLICT (result_id, version_no) DO NOTHING;

        v_processed := v_processed + 1;
    END LOOP;

    WITH ranked AS (
        SELECT id,
               DENSE_RANK() OVER (PARTITION BY class_name ORDER BY percentage DESC) AS cr,
               DENSE_RANK() OVER (PARTITION BY class_name, section_name ORDER BY percentage DESC) AS sr
        FROM public.ra_student_results
        WHERE school_id = p_school_id AND academic_year = v_fy
          AND term_code = COALESCE(NULLIF(p_term_code,''),'TERM_1')
          AND assessment_type_code = 'ALL'
    )
    UPDATE public.ra_student_results r
    SET class_rank = rk.cr, section_rank = rk.sr
    FROM ranked rk WHERE rk.id = r.id;

    RETURN jsonb_build_object('recalculated_students', v_processed, 'academic_year', v_fy);
END;
$$;

-- 9. Extend fn_ra_list_results with optional p_exam_id so Exams "Results & Ranking" isolates that exam's scope cleanly
DROP FUNCTION IF EXISTS public.fn_ra_list_results(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER);
CREATE OR REPLACE FUNCTION public.fn_ra_list_results(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT '2026-27',
    p_term_code TEXT DEFAULT 'TERM_1',
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL,
    p_subject_name TEXT DEFAULT NULL,
    p_result_status TEXT DEFAULT NULL,
    p_publication_filter TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'percentage',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 10,
    p_exam_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_total INTEGER := 0;
    v_rows JSONB := '[]'::jsonb;
    v_kpis JSONB;
    v_grade_dist JSONB;
    v_subject_summary JSONB;
    v_term_trend JSONB;
BEGIN
    WITH base AS (
        SELECT r.*,
               COALESCE(p.full_name,'Student') AS student_name,
               COALESCE(p.admission_number, 'ADM-' || upper(substr(r.student_id::TEXT,1,6))) AS admission_number,
               COALESCE(p.avatar_url,'') AS avatar_url
        FROM public.ra_student_results r
        JOIN public.profiles p ON p.id = r.student_id
        WHERE r.school_id = p_school_id
          AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_term_code IS NULL OR upper(btrim(p_term_code)) IN ('','ALL','OPTIONAL') OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE lower(sb ->> 'subject_name') = lower(p_subject_name)))
          AND (p_exam_id IS NULL OR EXISTS (
               SELECT 1 FROM public.ra_assessments a
               WHERE a.exam_id = p_exam_id AND a.school_id = p_school_id AND a.is_archived = FALSE
                 AND (EXISTS (SELECT 1 FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.student_id = r.student_id)
                      OR (lower(a.class_name) = lower(r.class_name)
                          AND (a.section_name IN ('All','') OR lower(a.section_name) = lower(r.section_name) OR lower(r.section_name) LIKE '%' || lower(a.section_name))))
          ))
          AND (p_result_status IS NULL OR btrim(p_result_status) IN ('','ALL') OR r.result_status = upper(btrim(p_result_status)))
          AND (p_publication_filter IS NULL OR btrim(p_publication_filter) IN ('','ALL')
               OR (upper(btrim(p_publication_filter)) = 'PUBLISHED' AND r.is_published = TRUE)
               OR (upper(btrim(p_publication_filter)) = 'PENDING' AND r.is_published = FALSE)
               OR r.approval_status = upper(btrim(p_publication_filter)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR COALESCE(p.admission_number,'') ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT
        COUNT(*),
        jsonb_build_object(
            'total_students', COUNT(*),
            'results_generated', COUNT(*),
            'results_published', COUNT(*) FILTER (WHERE is_published = TRUE),
            'pending_results', COUNT(*) FILTER (WHERE is_published = FALSE),
            'pass_count', COUNT(*) FILTER (WHERE result_status IN ('PASS','DISTINCTION')),
            'fail_count', COUNT(*) FILTER (WHERE result_status = 'FAIL'),
            'distinction_count', COUNT(*) FILTER (WHERE result_status = 'DISTINCTION'),
            'pass_rate', CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE result_status IN ('PASS','DISTINCTION'))::NUMERIC / COUNT(*)) * 100.0, 1) ELSE 0 END,
            'fail_rate', CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE result_status = 'FAIL')::NUMERIC / COUNT(*)) * 100.0, 1) ELSE 0 END,
            'avg_percentage', COALESCE(ROUND(AVG(percentage), 1), 0),
            'highest_pct', COALESCE(MAX(percentage), 0),
            'lowest_pct', COALESCE(MIN(percentage), 0),
            'revaluation_requests', (SELECT COUNT(*) FROM public.ra_revaluation_requests rv WHERE rv.school_id = p_school_id),
            'improvement_candidates', (SELECT COUNT(*) FROM public.ra_remedial_assignments ra WHERE ra.school_id = p_school_id)
        )
    INTO v_total, v_kpis
    FROM base;

    WITH base AS (
        SELECT r.*,
               COALESCE(p.full_name,'Student') AS student_name,
               COALESCE(p.admission_number, 'ADM-' || upper(substr(r.student_id::TEXT,1,6))) AS admission_number,
               COALESCE(p.avatar_url,'') AS avatar_url
        FROM public.ra_student_results r
        JOIN public.profiles p ON p.id = r.student_id
        WHERE r.school_id = p_school_id
          AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_term_code IS NULL OR upper(btrim(p_term_code)) IN ('','ALL','OPTIONAL') OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE lower(sb ->> 'subject_name') = lower(p_subject_name)))
          AND (p_exam_id IS NULL OR EXISTS (
               SELECT 1 FROM public.ra_assessments a
               WHERE a.exam_id = p_exam_id AND a.school_id = p_school_id AND a.is_archived = FALSE
                 AND (EXISTS (SELECT 1 FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.student_id = r.student_id)
                      OR (lower(a.class_name) = lower(r.class_name)
                          AND (a.section_name IN ('All','') OR lower(a.section_name) = lower(r.section_name) OR lower(r.section_name) LIKE '%' || lower(a.section_name))))
          ))
          AND (p_result_status IS NULL OR btrim(p_result_status) IN ('','ALL') OR r.result_status = upper(btrim(p_result_status)))
          AND (p_publication_filter IS NULL OR btrim(p_publication_filter) IN ('','ALL')
               OR (upper(btrim(p_publication_filter)) = 'PUBLISHED' AND r.is_published = TRUE)
               OR (upper(btrim(p_publication_filter)) = 'PENDING' AND r.is_published = FALSE)
               OR r.approval_status = upper(btrim(p_publication_filter)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR COALESCE(p.admission_number,'') ILIKE '%' || btrim(p_search) || '%')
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
        FROM public.ra_student_results
        WHERE school_id = p_school_id AND (v_fy IS NULL OR academic_year = v_fy)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(class_name) = lower(p_class_name))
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
        FROM public.ra_student_results r, jsonb_array_elements(r.subject_breakdown) AS sub
        WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(sub ->> 'subject_name') = lower(p_subject_name))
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
$$;

-- 10. Award configured XP points cleanly upon Student Exam / Improvement Completion
CREATE OR REPLACE FUNCTION public.trigger_exam_xp()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
DECLARE
    v_ex RECORD;
    v_xp INTEGER := 100;
    v_pct NUMERIC := 100.0;
BEGIN
    IF NEW.status IN ('submitted', 'graded') THEN
        SELECT title, xp_reward, counts_toward_result, academic_session, term_code, total_marks
        INTO v_ex
        FROM public.exams WHERE id = NEW.exam_id LIMIT 1;

        IF COALESCE(v_ex.xp_reward, 0) > 0 THEN
            v_xp := v_ex.xp_reward;
        ELSIF COALESCE(v_ex.counts_toward_result, TRUE) = FALSE THEN
            v_xp := 50;
        ELSE
            v_xp := 100;
        END IF;

        IF COALESCE(v_ex.total_marks, 0) > 0 AND NEW.score IS NOT NULL THEN
            v_pct := ROUND((NEW.score::NUMERIC / v_ex.total_marks::NUMERIC) * 100.0, 2);
        END IF;

        BEGIN
            PERFORM public.fn_xp_award_event(
                NEW.school_id,
                NEW.student_id,
                v_xp,
                CASE WHEN COALESCE(v_ex.counts_toward_result, TRUE) = FALSE THEN 'IMPROVEMENT_EXAM' ELSE 'EXAM' END,
                NEW.exam_id,
                COALESCE(v_ex.title, 'Examination Completed'),
                'STU_EXAM_GRADED',
                'EXAMS_TESTS',
                NULL,
                'exam_submit:' || NEW.exam_id::TEXT || ':' || NEW.student_id::TEXT,
                FALSE,
                COALESCE(public.fn_ra_normalize_fy(v_ex.academic_session), '2026-27'),
                COALESCE(NULLIF(btrim(v_ex.term_code), ''), 'TERM_1'),
                v_pct
            );
        EXCEPTION WHEN OTHERS THEN
            PERFORM public.update_student_xp(NEW.school_id, NEW.student_id, v_xp, 'exam_submission');
        END;
    END IF;
    RETURN NEW;
END;
$$;

-- 11. Ensure fn_ra_bootstrap_school uses fn_ra_sync_single_exam instead of hardcoded dates/types
CREATE OR REPLACE FUNCTION public.fn_ra_bootstrap_school(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_exam RECORD;
    v_work RECORD;
    v_sub_name TEXT;
    v_cls_name TEXT;
    v_sec_name TEXT;
    v_type_code TEXT;
    v_role RECORD;
BEGIN
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object('bootstrapped', FALSE);
    END IF;

    INSERT INTO public.ra_module_settings (school_id, academic_year)
    VALUES (p_school_id, '2026-27')
    ON CONFLICT (school_id, academic_year) DO NOTHING;

    -- Sync all existing non-excluded Exams dynamically
    FOR v_exam IN
        SELECT id FROM public.exams WHERE school_id = p_school_id
    LOOP
        PERFORM public.fn_ra_sync_single_exam(v_exam.id);
    END LOOP;

    -- Sync existing graded Work Assignments (Assignment & Classwork & Project)
    FOR v_work IN
        SELECT w.*, b.code AS board_code,
               COALESCE(rep.full_name, 'Academic Faculty') AS reporter_name
        FROM public.work_items w
        JOIN public.work_boards b ON b.id = w.board_id
        LEFT JOIN public.profiles rep ON rep.id = w.reporter_id
        WHERE w.school_id = p_school_id
          AND (b.code = 'ACB' OR upper(COALESCE(w.work_type,'')) IN ('HOMEWORK','ASSIGNMENT','CLASSWORK') OR COALESCE(w.max_marks, 0) > 0)
          AND upper(COALESCE(w.work_type,'')) <> 'EPIC'
          AND NOT EXISTS (
              SELECT 1 FROM public.ra_assessments ra
              WHERE ra.school_id = p_school_id AND ra.work_item_id = w.id AND ra.is_archived = FALSE
          )
        ORDER BY w.updated_at DESC
        LIMIT 30
    LOOP
        SELECT name INTO v_cls_name FROM public.academic_classes WHERE id = v_work.class_id LIMIT 1;
        SELECT name INTO v_sec_name FROM public.academic_sections WHERE id = v_work.section_id LIMIT 1;
        SELECT name INTO v_sub_name FROM public.academic_subjects WHERE id = v_work.subject_id LIMIT 1;
        IF v_sub_name IS NULL THEN
            SELECT name INTO v_sub_name FROM public.subjects WHERE id = v_work.subject_id LIMIT 1;
        END IF;
        v_type_code := CASE
            WHEN upper(COALESCE(v_work.work_type,'')) = 'CLASSWORK' OR lower(COALESCE(v_work.category,'')) LIKE '%classwork%' THEN 'CLASSWORK'
            WHEN lower(COALESCE(v_work.category,'')) LIKE '%project%' THEN 'PROJECT'
            ELSE 'ASSIGNMENT'
        END;
        INSERT INTO public.ra_assessments (
            school_id, work_item_id, assessment_source, assessment_code, title, assessment_type_code,
            academic_year, term_code, class_id, class_name, section_id, section_name,
            subject_name, max_marks, passing_marks, weightage_pct, assessment_date, evaluation_deadline,
            instructions, assigned_evaluator_id, assigned_evaluator_name, evaluation_status, moderation_status, created_by
        )
        VALUES (
            p_school_id, v_work.id, 'WORK_ASSIGNMENT',
            COALESCE(NULLIF(v_work.item_number,''), 'WRK-' || upper(substr(v_work.id::TEXT, 1, 6))),
            v_work.title, v_type_code,
            '2026-27', 'TERM_1', v_work.class_id,
            COALESCE(v_cls_name, 'Class 10'), v_work.section_id, COALESCE(v_sec_name, 'All'),
            COALESCE(v_sub_name, NULLIF(v_work.category,''), 'General'),
            CASE WHEN COALESCE(v_work.max_marks, 0) > 0 THEN v_work.max_marks ELSE 20.00 END,
            CASE WHEN COALESCE(v_work.max_marks, 0) > 0 THEN ROUND(v_work.max_marks * 0.4, 2) ELSE 8.00 END,
            10.00, COALESCE(v_work.due_date, CURRENT_DATE), v_work.submission_deadline,
            COALESCE(v_work.description, ''), v_work.reporter_id, v_work.reporter_name,
            CASE
                WHEN upper(COALESCE(v_work.status,'')) IN ('COMPLETED','DONE','RESOLVED') THEN 'SUBMITTED'
                WHEN upper(COALESCE(v_work.status,'')) = 'NEW' THEN 'DRAFT'
                ELSE 'IN_PROGRESS'
            END,
            'PENDING', v_work.reporter_id
        )
        ON CONFLICT DO NOTHING;
    END LOOP;

    -- Sync Role Scopes
    FOR v_role IN
        SELECT name, COALESCE(display_name, initcap(replace(name, '_', ' '))) AS display_name, COALESCE(description, '') AS description, COALESCE(is_custom, FALSE) AS is_custom
        FROM public.app_roles WHERE status IN ('Active','ACTIVE')
    LOOP
        INSERT INTO public.ra_role_scopes (
            school_id, role_name, display_name, role_type, permission_group, role_scope, description, is_system
        )
        VALUES (
            p_school_id, v_role.name, v_role.display_name,
            CASE WHEN v_role.name IN ('super_admin','admin') THEN 'System' ELSE 'Academic' END,
            'General Access', 'All Classes & Subjects', v_role.description, NOT v_role.is_custom
        ) ON CONFLICT (school_id, role_name) DO NOTHING;
    END LOOP;

    RETURN jsonb_build_object('bootstrapped', TRUE, 'school_id', p_school_id);
END;
$$;

INSERT INTO public.schema_migrations (version) VALUES ('611_exam_ra_deep_integration_and_cleanup.sql') ON CONFLICT DO NOTHING;
SELECT pg_notify('pgrst', 'reload schema');
