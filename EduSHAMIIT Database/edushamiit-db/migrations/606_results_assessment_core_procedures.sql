-- ============================================================================
-- Migration 606: Results & Assessment Core Stored Procedures (Part A)
-- Bootstrap/Sync, Lookups & Filter Options, Assessment Registry,
-- Student Marks & History, Centralized Calculation Engine, and Gradebook.
-- Zero inline SQL needed in FastAPI.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_ra_normalize_fy(p_val TEXT)
RETURNS TEXT
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_clean TEXT;
BEGIN
    IF p_val IS NULL OR btrim(p_val) = '' THEN
        RETURN NULL;
    END IF;
    v_clean := upper(btrim(p_val));
    IF v_clean IN ('ALL', 'ALL YEARS', 'ALL FINANCIAL YEARS', 'CURRENT_TERM') THEN
        RETURN NULL;
    END IF;
    IF v_clean ~ '^FY_[0-9]{4}_[0-9]{2}$' THEN
        RETURN substr(v_clean, 4, 4) || '-' || substr(v_clean, 9, 2);
    END IF;
    IF v_clean ~ '^AY_[0-9]{4}_[0-9]{4}$' THEN
        RETURN substr(v_clean, 4, 4) || '-' || substr(v_clean, 11, 2);
    END IF;
    IF v_clean ~ '^[0-9]{4}\s*-\s*[0-9]{4}$' THEN
        RETURN substr(replace(v_clean, ' ', ''), 1, 4) || '-' || substr(replace(v_clean, ' ', ''), 8, 2);
    END IF;
    IF v_clean ~ '^[0-9]{4}-[0-9]{2}$' THEN
        RETURN v_clean;
    END IF;
    RETURN btrim(p_val);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_resolve_grade(
    p_school_id UUID,
    p_percentage NUMERIC,
    p_scheme_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_scheme_id UUID := p_scheme_id;
    v_row RECORD;
    v_pct NUMERIC := COALESCE(p_percentage, 0);
BEGIN
    IF v_scheme_id IS NULL THEN
        SELECT id INTO v_scheme_id
        FROM public.exam_grading_schemes
        WHERE school_id = p_school_id AND is_default = TRUE
        ORDER BY updated_at DESC NULLS LAST, created_at DESC
        LIMIT 1;
    END IF;
    IF v_scheme_id IS NULL THEN
        SELECT id INTO v_scheme_id
        FROM public.exam_grading_schemes
        WHERE school_id = p_school_id
        ORDER BY created_at ASC
        LIMIT 1;
    END IF;

    IF v_scheme_id IS NOT NULL THEN
        SELECT grade, grade_point, is_passing, remarks
        INTO v_row
        FROM public.exam_grading_details
        WHERE scheme_id = v_scheme_id
          AND v_pct >= min_percentage
          AND v_pct <= max_percentage + 0.09
        ORDER BY max_percentage DESC
        LIMIT 1;

        IF v_row IS NOT NULL THEN
            RETURN jsonb_build_object(
                'scheme_id', v_scheme_id,
                'grade', v_row.grade,
                'grade_point', COALESCE(v_row.grade_point, 0),
                'is_passing', COALESCE(v_row.is_passing, TRUE),
                'remarks', COALESCE(v_row.remarks, '')
            );
        END IF;
    END IF;

    -- Fallback only if no grading scheme configured for institution yet
    RETURN jsonb_build_object(
        'scheme_id', v_scheme_id,
        'grade', CASE
            WHEN v_pct >= 90 THEN 'A+'
            WHEN v_pct >= 80 THEN 'A'
            WHEN v_pct >= 70 THEN 'B+'
            WHEN v_pct >= 60 THEN 'B'
            WHEN v_pct >= 50 THEN 'C+'
            WHEN v_pct >= 40 THEN 'C'
            ELSE 'D'
        END,
        'grade_point', GREATEST(0, LEAST(10, ROUND(v_pct / 10.0, 1))),
        'is_passing', v_pct >= 40,
        'remarks', CASE WHEN v_pct >= 40 THEN 'Pass' ELSE 'Needs Improvement' END
    );
END;
$$;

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
    v_eval_name TEXT;
    v_role RECORD;
    v_scheme_id UUID;
BEGIN
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object('bootstrapped', FALSE);
    END IF;

    -- 1. Ensure default module settings row
    INSERT INTO public.ra_module_settings (school_id, academic_year)
    VALUES (p_school_id, '2026-27')
    ON CONFLICT (school_id, academic_year) DO NOTHING;

    -- 2. Ensure default Assessment Types
    INSERT INTO public.ra_assessment_type_configs (school_id, type_name, type_code, category, description, icon_name, default_weightage, sort_order, allow_revaluation)
    VALUES
        (p_school_id, 'Unit Test', 'UNIT_TEST', 'Summative', 'Short assessment to measure chapter / unit learning', 'quiz', 10.00, 1, TRUE),
        (p_school_id, 'Assignment', 'ASSIGNMENT', 'Formative', 'Regular academic tasks to reinforce learning', 'assignment', 10.00, 2, FALSE),
        (p_school_id, 'Classwork', 'CLASSWORK', 'Formative', 'In-class activities and exercises', 'menu_book', 5.00, 3, FALSE),
        (p_school_id, 'Project', 'PROJECT', 'Formative', 'Extended task for research, application and creativity', 'layers', 10.00, 4, FALSE),
        (p_school_id, 'Practical', 'PRACTICAL', 'Summative', 'Lab / practical assessment (Science, IT, etc.)', 'science', 15.00, 5, TRUE),
        (p_school_id, 'Term Exam', 'TERM_EXAM', 'Summative', 'Periodic comprehensive examination (Term / Semester)', 'event_note', 50.00, 6, TRUE),
        (p_school_id, 'Oral / Viva', 'ORAL_VIVA', 'Summative', 'Oral assessment / viva voce', 'mic', 0.00, 7, FALSE),
        (p_school_id, 'Online Test', 'ONLINE_TEST', 'Summative', 'Computer-based / online assessment', 'computer', 0.00, 8, TRUE),
        (p_school_id, 'Improvement Exam', 'IMPROVEMENT_EXAM', 'Summative', 'Re-attempt assessment for grade/score improvement', 'trending_up', 0.00, 9, FALSE)
    ON CONFLICT (school_id, type_code) DO NOTHING;

    -- 3. Ensure default Weightage Rules
    IF NOT EXISTS (SELECT 1 FROM public.ra_weightage_rules WHERE school_id = p_school_id) THEN
        INSERT INTO public.ra_weightage_rules (school_id, academic_year, term_code, class_name, subject_name, assessment_type_code, assessment_label, weightage_pct, max_marks, sort_order)
        VALUES
            (p_school_id, '2026-27', 'ALL', 'All Classes', 'All Subjects', 'UNIT_TEST', 'Unit Test 1 & 2', 20.00, 40.00, 1),
            (p_school_id, '2026-27', 'ALL', 'All Classes', 'All Subjects', 'ASSIGNMENT', 'Assignments', 10.00, 10.00, 2),
            (p_school_id, '2026-27', 'ALL', 'All Classes', 'All Subjects', 'PROJECT', 'Project Work', 10.00, 10.00, 3),
            (p_school_id, '2026-27', 'ALL', 'All Classes', 'All Subjects', 'TERM_EXAM', 'Term Exam', 60.00, 40.00, 4);
    END IF;

    -- 4. Ensure default Moderation Workflow
    INSERT INTO public.ra_moderation_workflows (school_id, workflow_name, is_default, is_active)
    VALUES (p_school_id, 'Default Result Approval Workflow', TRUE, TRUE)
    ON CONFLICT (school_id, workflow_name) DO NOTHING;

    -- 5. Ensure default Report Templates
    IF NOT EXISTS (SELECT 1 FROM public.ra_report_templates WHERE school_id = p_school_id) THEN
        INSERT INTO public.ra_report_templates (school_id, template_name, report_type, format, status, is_default)
        VALUES
            (p_school_id, 'Standard Report Card', 'Report Card', 'PDF', 'Active', TRUE),
            (p_school_id, 'Detailed Report Card', 'Report Card', 'PDF', 'Active', FALSE),
            (p_school_id, 'Class Mark Sheet', 'Mark Sheet', 'BOTH', 'Active', FALSE),
            (p_school_id, 'Academic Transcript', 'Transcript', 'PDF', 'Active', FALSE),
            (p_school_id, 'Consolidated Result Gazette', 'Consolidated Result', 'BOTH', 'Active', FALSE);
    END IF;

    -- 6. Ensure default Notification Rules
    INSERT INTO public.ra_notification_rules (school_id, event_trigger, category, channels, recipient_groups, template_name, subject_template, message_template)
    VALUES
        (p_school_id, 'MARKS_ENTRY_COMPLETED', 'Evaluation', '["EMAIL","APP"]'::jsonb, '["TEACHER","HOD"]'::jsonb, 'Marks Entry Completed', 'Marks Entry Completed - {{AssessmentTitle}}', 'Dear {{RecipientName}}, evaluation marks for {{AssessmentTitle}} ({{ClassName}}) have been completed.'),
        (p_school_id, 'SENT_FOR_MODERATION', 'Moderation', '["EMAIL","APP"]'::jsonb, '["HOD","COORDINATOR"]'::jsonb, 'Moderation Pending Review', 'Action Required: Moderate {{AssessmentTitle}}', 'Dear {{RecipientName}}, marks for {{AssessmentTitle}} ({{ClassName}}) have been submitted for moderation.'),
        (p_school_id, 'RESULT_APPROVED', 'Approval', '["EMAIL","APP"]'::jsonb, '["PRINCIPAL","ADMIN"]'::jsonb, 'Result Approved', 'Results Approved for {{TermName}}', 'Moderated results for {{ClassName}} ({{TermName}}) are approved and ready for publication.'),
        (p_school_id, 'RESULT_PUBLISHED', 'Publication', '["EMAIL","SMS","APP"]'::jsonb, '["STUDENT","PARENT"]'::jsonb, 'Result Published - Student', 'Your Result is Now Published', 'Dear {{StudentName}}, your result for {{TermName}} ({{AcademicYear}}) has been published. Log in to view your report card.'),
        (p_school_id, 'REVALUATION_UPDATE', 'Revaluation', '["EMAIL","APP"]'::jsonb, '["REVIEWER","STUDENT","PARENT"]'::jsonb, 'Revaluation Status Update', 'Revaluation Request {{RequestNo}} Update', 'Dear {{StudentName}}, your revaluation request {{RequestNo}} status is now {{Status}}.')
    ON CONFLICT (school_id, event_trigger) DO NOTHING;

    -- 7. Sync Roles into ra_role_scopes from existing app_roles (no duplicate roles table)
    FOR v_role IN
        SELECT name, COALESCE(display_name, initcap(replace(name, '_', ' '))) AS display_name, COALESCE(description, '') AS description, COALESCE(is_custom, FALSE) AS is_custom
        FROM public.app_roles
        WHERE status = 'Active' OR status = 'ACTIVE'
    LOOP
        INSERT INTO public.ra_role_scopes (
            school_id, role_name, display_name, role_type, permission_group, role_scope, description, is_system,
            permissions_matrix
        )
        VALUES (
            p_school_id,
            v_role.name,
            v_role.display_name,
            CASE WHEN v_role.name IN ('super_admin','admin') THEN 'System' ELSE 'Academic' END,
            CASE
                WHEN v_role.name IN ('super_admin','admin') THEN 'Admin - Results & Governance'
                WHEN v_role.name IN ('teacher_admin','hr') THEN 'HOD - Moderation'
                ELSE 'Teacher - Assessment'
            END,
            CASE
                WHEN v_role.name IN ('super_admin','admin','principal','director') THEN 'All Classes & Subjects'
                ELSE 'Own Classes & Subjects'
            END,
            v_role.description,
            NOT v_role.is_custom,
            CASE
                WHEN v_role.name IN ('super_admin','admin','director','principal') THEN
                    '{"evaluation":{"view":true,"create":true,"edit":true,"delete":true,"approve":true,"publish":true,"unlock":true,"export":true},"results":{"view":true,"create":true,"edit":true,"delete":true,"approve":true,"publish":true,"unlock":true,"export":true},"moderation":{"view":true,"create":true,"edit":true,"delete":true,"approve":true,"publish":true,"unlock":true,"export":true},"revaluation":{"view":true,"create":true,"edit":true,"delete":true,"approve":true,"publish":true,"unlock":true,"export":true},"remedial":{"view":true,"create":true,"edit":true,"delete":true,"approve":true,"publish":true,"unlock":true,"export":true}}'::jsonb
                WHEN v_role.name IN ('teacher','teacher_admin') THEN
                    '{"evaluation":{"view":true,"create":true,"edit":true,"delete":false,"approve":false,"publish":false,"unlock":false,"export":true},"results":{"view":true,"create":false,"edit":false,"delete":false,"approve":false,"publish":false,"unlock":false,"export":true},"moderation":{"view":true,"create":false,"edit":false,"delete":false,"approve":false,"publish":false,"unlock":false,"export":false},"revaluation":{"view":true,"create":true,"edit":true,"delete":false,"approve":false,"publish":false,"unlock":false,"export":false},"remedial":{"view":true,"create":true,"edit":true,"delete":false,"approve":false,"publish":false,"unlock":false,"export":true}}'::jsonb
                ELSE
                    '{"evaluation":{"view":true,"create":false,"edit":false,"delete":false,"approve":false,"publish":false,"unlock":false,"export":false},"results":{"view":true,"create":false,"edit":false,"delete":false,"approve":false,"publish":false,"unlock":false,"export":false},"moderation":{"view":false,"create":false,"edit":false,"delete":false,"approve":false,"publish":false,"unlock":false,"export":false},"revaluation":{"view":true,"create":true,"edit":false,"delete":false,"approve":false,"publish":false,"unlock":false,"export":false},"remedial":{"view":true,"create":false,"edit":false,"delete":false,"approve":false,"publish":false,"unlock":false,"export":false}}'::jsonb
            END
        )
        ON CONFLICT (school_id, role_name) DO NOTHING;
    END LOOP;

    -- 8. Sync existing Exams from Exams Management into ra_assessments (idempotent bridge)
    FOR v_exam IN
        SELECT e.*, COALESCE(p.full_name, 'Assigned Teacher') AS teacher_name
        FROM public.exams e
        LEFT JOIN public.profiles p ON p.id = e.teacher_id
        WHERE e.school_id = p_school_id
          AND NOT EXISTS (
              SELECT 1 FROM public.ra_assessments ra
              WHERE ra.school_id = p_school_id AND ra.exam_id = e.id AND ra.is_archived = FALSE
          )
    LOOP
        SELECT name INTO v_sub_name FROM public.subjects WHERE id = v_exam.subject_id LIMIT 1;
        v_cls_name := COALESCE(
            NULLIF(btrim((v_exam.target_classes ->> 0)), ''),
            (SELECT name FROM public.academic_classes WHERE school_id = p_school_id ORDER BY name LIMIT 1),
            'Class 10'
        );
        IF v_cls_name ~ '^[A-Za-z0-9 ]+-[A-Za-z0-9]+$' THEN
            v_sec_name := split_part(v_cls_name, '-', 2);
        ELSE
            v_sec_name := 'All';
        END IF;
        v_type_code := CASE
            WHEN lower(COALESCE(v_exam.exam_category,'')) LIKE '%unit%' THEN 'UNIT_TEST'
            WHEN lower(COALESCE(v_exam.exam_category,'')) LIKE '%practical%' THEN 'PRACTICAL'
            WHEN lower(COALESCE(v_exam.exam_category,'')) LIKE '%mid%' THEN 'UNIT_TEST'
            WHEN lower(COALESCE(v_exam.exam_category,'')) LIKE '%online%' OR lower(COALESCE(v_exam.exam_type,'')) = 'online' THEN 'ONLINE_TEST'
            ELSE 'TERM_EXAM'
        END;
        INSERT INTO public.ra_assessments (
            school_id, exam_id, assessment_source, assessment_code, title, assessment_type_code,
            academic_year, term_code, class_name, section_name, subject_id, subject_name,
            max_marks, passing_marks, weightage_pct, assessment_date, instructions,
            assigned_evaluator_id, assigned_evaluator_name, evaluation_status, moderation_status, created_by
        )
        VALUES (
            p_school_id, v_exam.id, 'EXAM',
            'EX-' || upper(substr(v_exam.id::TEXT, 1, 6)),
            v_exam.title, v_type_code,
            '2026-27', 'TERM_1', v_cls_name, v_sec_name,
            v_exam.subject_id, COALESCE(v_sub_name, 'General'),
            GREATEST(1, COALESCE(v_exam.total_marks, 100))::NUMERIC(8,2),
            GREATEST(0, COALESCE(v_exam.passing_marks, 33))::NUMERIC(8,2),
            CASE WHEN v_type_code = 'TERM_EXAM' THEN 50.00 ELSE 15.00 END,
            COALESCE(v_exam.exam_date, CURRENT_DATE), COALESCE(v_exam.instructions, ''),
            v_exam.teacher_id, v_exam.teacher_name,
            CASE
                WHEN lower(COALESCE(v_exam.status,'')) = 'published' THEN 'APPROVED'
                WHEN lower(COALESCE(v_exam.status,'')) = 'completed' THEN 'SUBMITTED'
                WHEN lower(COALESCE(v_exam.status,'')) = 'draft' THEN 'DRAFT'
                ELSE 'IN_PROGRESS'
            END,
            CASE WHEN lower(COALESCE(v_exam.status,'')) = 'published' THEN 'APPROVED' ELSE 'PENDING' END,
            v_exam.created_by
        )
        ON CONFLICT DO NOTHING;
    END LOOP;

    -- 9. Sync existing Academic / Graded Work Assignments from Work Management into ra_assessments
    FOR v_work IN
        SELECT w.*, b.code AS board_code,
               COALESCE(rep.full_name, 'Academic Faculty') AS reporter_name
        FROM public.work_items w
        JOIN public.work_boards b ON b.id = w.board_id
        LEFT JOIN public.profiles rep ON rep.id = w.reporter_id
        WHERE w.school_id = p_school_id
          AND (b.code = 'ACB' OR upper(COALESCE(w.work_type,'')) IN ('HOMEWORK','ASSIGNMENT') OR COALESCE(w.max_marks, 0) > 0)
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
            WHEN upper(COALESCE(v_work.work_type,'')) = 'HOMEWORK' THEN 'ASSIGNMENT'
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
            'PENDING', v_work.created_by
        )
        ON CONFLICT DO NOTHING;
    END LOOP;

    -- 10. Sync any existing exam_submissions / exam_marks_entries into ra_student_marks
    INSERT INTO public.ra_student_marks (
        school_id, assessment_id, student_id, attendance_status,
        obtained_marks, grace_marks, final_marks, max_marks, percentage, grade, grade_point,
        evaluation_status, remarks, evaluated_at
    )
    SELECT
        p_school_id,
        ra.id,
        es.student_id,
        'PRESENT',
        LEAST(ra.max_marks, GREATEST(0, COALESCE(es.score, 0))),
        0,
        LEAST(ra.max_marks, GREATEST(0, COALESCE(es.score, 0))),
        ra.max_marks,
        ROUND((LEAST(ra.max_marks, GREATEST(0, COALESCE(es.score, 0))) / ra.max_marks) * 100.0, 2),
        COALESCE(NULLIF(es.grade_letter,''), (public.fn_ra_resolve_grade(p_school_id, ROUND((LEAST(ra.max_marks, GREATEST(0, COALESCE(es.score, 0))) / ra.max_marks) * 100.0, 2), NULL) ->> 'grade')),
        COALESCE((public.fn_ra_resolve_grade(p_school_id, ROUND((LEAST(ra.max_marks, GREATEST(0, COALESCE(es.score, 0))) / ra.max_marks) * 100.0, 2), NULL) ->> 'grade_point')::NUMERIC, 0),
        CASE WHEN es.score IS NOT NULL THEN 'EVALUATED' ELSE 'PENDING' END,
        COALESCE(es.remarks, ''),
        COALESCE(es.graded_at, es.submitted_at)
    FROM public.exam_submissions es
    JOIN public.ra_assessments ra ON ra.exam_id = es.exam_id AND ra.school_id = p_school_id AND ra.is_archived = FALSE
    WHERE es.student_id IS NOT NULL
      AND es.score IS NOT NULL
    ON CONFLICT (assessment_id, student_id) DO NOTHING;

    RETURN jsonb_build_object('bootstrapped', TRUE, 'school_id', p_school_id);
END;
$$;

-- Bootstrap all existing schools cleanly on migration run
DO $$
DECLARE
    v_s RECORD;
BEGIN
    FOR v_s IN SELECT id FROM public.schools LOOP
        PERFORM public.fn_ra_bootstrap_school(v_s.id);
    END LOOP;
END $$;

-- ============================================================================
-- FILTER OPTIONS (100% lookup_keys/lookup_values + academic entities SSOT)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ra_get_filter_options(
    p_school_id UUID,
    p_role TEXT DEFAULT '',
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_role TEXT := lower(btrim(COALESCE(p_role,'')));
    v_is_super BOOLEAN := v_role IN ('super_admin','superadmin','director');
    v_settings JSONB;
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
    v_evaluators JSONB;
    v_schemes JSONB;
    v_campuses JSONB;
    v_institutions JSONB;
    v_roles JSONB;
BEGIN
    SELECT jsonb_build_object(
        'general', general_settings,
        'result_publication', result_publication_settings,
        'moderation', moderation_settings,
        'revaluation', revaluation_settings,
        'remedial', remedial_settings,
        'notifications', notification_global_settings,
        'access', access_security_policies,
        'audit', audit_policies
    ) INTO v_settings
    FROM public.ra_module_settings
    WHERE school_id = p_school_id
    ORDER BY updated_at DESC LIMIT 1;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', public.fn_ra_normalize_fy(lv.value_name), 'label', lv.value_name) ORDER BY lv.sort_order, lv.value_name DESC), '[]'::jsonb)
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
        'id', id, 'code', type_code, 'label', type_name, 'category', category,
        'default_weightage', default_weightage, 'default_max_marks', default_max_marks,
        'status', status
    ) ORDER BY sort_order, type_name), '[]'::jsonb)
    INTO v_types
    FROM public.ra_assessment_type_configs
    WHERE school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name) ORDER BY name), '[]'::jsonb)
    INTO v_classes
    FROM public.academic_classes
    WHERE school_id = p_school_id AND deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(DISTINCT jsonb_build_object('name', s.name, 'class_name', c.name) ORDER BY jsonb_build_object('name', s.name, 'class_name', c.name)), '[]'::jsonb)
    INTO v_sections
    FROM public.academic_sections s
    JOIN public.academic_classes c ON c.id = s.class_id AND c.deleted_at IS NULL
    WHERE s.school_id = p_school_id AND s.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name) ORDER BY name), '[]'::jsonb)
    INTO v_subjects
    FROM (
        SELECT DISTINCT ON (lower(name)) id, name
        FROM public.subjects
        WHERE school_id = p_school_id
        ORDER BY lower(name), created_at DESC
    ) sub;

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
        'evaluators', v_evaluators,
        'grading_schemes', v_schemes,
        'campuses', v_campuses,
        'institutions', v_institutions,
        'roles', v_roles,
        'settings', COALESCE(v_settings, '{}'::jsonb)
    );
END;
$$;

-- ============================================================================
-- TAB 1: EVALUATION WORKSPACE & ASSESSMENT REGISTRY
-- ============================================================================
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
    p_actor_role TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_role TEXT := lower(btrim(COALESCE(p_actor_role,'')));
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
                      WHERE sca.school_id = a.school_id AND ac.name = a.class_name
                        AND (a.section_name IS NULL OR a.section_name IN ('All','') OR sec.name = a.section_name OR sec.name LIKE '%' || a.section_name)
            ), 0) AS target_students_count,
            COALESCE((SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> 'PENDING'), 0) AS evaluated_count,
            COALESCE((SELECT ROUND(AVG(sm.percentage),1) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.attendance_status = 'PRESENT' AND sm.percentage IS NOT NULL), 0) AS avg_percentage
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id
          AND a.is_archived = FALSE
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR a.term_code = p_term_code)
          AND (p_assessment_source IS NULL OR upper(btrim(p_assessment_source)) IN ('','ALL') OR a.assessment_source = upper(btrim(p_assessment_source)))
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR a.class_name = p_class_name)
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR a.section_name IN ('All', p_section_name))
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
                   a.assessment_code, a.title, a.assessment_type_code, a.academic_year, a.term_code,
                   a.class_name, a.section_name, a.subject_id, a.subject_name,
                   a.max_marks, a.passing_marks, a.weightage_pct, a.assessment_date,
                   a.evaluation_deadline, a.instructions, a.evaluation_method,
                   a.assigned_evaluator_id, COALESCE(a.assigned_evaluator_name, 'Unassigned') AS assigned_evaluator_name,
                   a.evaluation_status, a.moderation_status, a.is_locked,
                   COALESCE((SELECT COUNT(*) FROM public.student_class_assignments sca
                             JOIN public.academic_classes ac ON ac.id = sca.class_id
                             LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
                             WHERE sca.school_id = a.school_id AND ac.name = a.class_name
                               AND (a.section_name IS NULL OR a.section_name IN ('All','') OR sec.name = a.section_name OR sec.name LIKE '%%' || a.section_name)
                   ), 0) AS total_students,
                   COALESCE((SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> 'PENDING'), 0) AS evaluated_students,
                   COALESCE((SELECT ROUND(AVG(sm.percentage), 1) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.attendance_status = 'PRESENT' AND sm.percentage IS NOT NULL), 0) AS avg_percentage
            FROM public.ra_assessments a
            WHERE a.school_id = $1
              AND a.is_archived = FALSE
              AND ($2 IS NULL OR a.academic_year = $2)
              AND ($3 IS NULL OR btrim($3) IN ('','ALL') OR a.term_code = $3)
              AND ($4 IS NULL OR upper(btrim($4)) IN ('','ALL') OR a.assessment_source = upper(btrim($4)))
              AND ($5 IS NULL OR btrim($5) IN ('','ALL') OR a.assessment_type_code = $5)
              AND ($6 IS NULL OR btrim($6) IN ('','All Classes','ALL') OR a.class_name = $6)
              AND ($7 IS NULL OR btrim($7) IN ('','All','ALL') OR a.section_name IN ('All', $7))
              AND ($8 IS NULL OR btrim($8) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower($8))
              AND ($9 IS NULL OR btrim($9) IN ('','ALL') OR a.evaluation_status = upper(btrim($9)))
              AND ($10 IS NULL OR btrim($10) = '' OR a.title ILIKE '%%' || btrim($10) || '%%' OR a.assessment_code ILIKE '%%' || btrim($10) || '%%' OR a.subject_name ILIKE '%%' || btrim($10) || '%%')
            ORDER BY %s %s, a.created_at DESC
            LIMIT $11 OFFSET $12
        ) t
    $q$, v_sort_col, v_sort_dir);

    EXECUTE v_sql INTO v_rows USING
        p_school_id, v_fy, p_term_code, p_assessment_source, p_assessment_type_code,
        p_class_name, p_section_name, p_subject_name, p_evaluation_status, p_search, v_limit, v_offset;

    -- Charts for Evaluation Dashboard (subquery avoids nested aggregate error)
    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY label), '[]'::jsonb)
    INTO v_by_class
    FROM (
        SELECT class_name AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments WHERE school_id = p_school_id AND is_archived = FALSE GROUP BY class_name
    ) c;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY label), '[]'::jsonb)
    INTO v_by_subject
    FROM (
        SELECT subject_name AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments WHERE school_id = p_school_id AND is_archived = FALSE GROUP BY subject_name
    ) s;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY total DESC), '[]'::jsonb)
    INTO v_by_evaluator
    FROM (
        SELECT COALESCE(assigned_evaluator_name,'Unassigned') AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments WHERE school_id = p_school_id AND is_archived = FALSE GROUP BY COALESCE(assigned_evaluator_name,'Unassigned')
    ) e;

    RETURN jsonb_build_object(
        'items', v_rows,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis,
        'charts', jsonb_build_object(
            'by_class', v_by_class,
            'by_subject', v_by_subject,
            'by_evaluator', v_by_evaluator
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_upsert_assessment(
    p_school_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_source TEXT := upper(COALESCE(NULLIF(p_payload ->> 'assessment_source',''), 'DIRECT'));
    v_title TEXT := btrim(COALESCE(p_payload ->> 'title',''));
    v_code TEXT := btrim(COALESCE(p_payload ->> 'assessment_code',''));
    v_type_code TEXT := COALESCE(NULLIF(p_payload ->> 'assessment_type_code',''), 'TERM_EXAM');
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_payload ->> 'academic_year'), '2026-27');
    v_term TEXT := COALESCE(NULLIF(p_payload ->> 'term_code',''), 'TERM_1');
    v_class_name TEXT := COALESCE(NULLIF(p_payload ->> 'class_name',''), 'Class 10');
    v_section_name TEXT := COALESCE(NULLIF(p_payload ->> 'section_name',''), 'All');
    v_subject_name TEXT := COALESCE(NULLIF(p_payload ->> 'subject_name',''), 'General');
    v_max_marks NUMERIC := GREATEST(1, COALESCE((p_payload ->> 'max_marks')::NUMERIC, 100));
    v_passing NUMERIC := GREATEST(0, COALESCE((p_payload ->> 'passing_marks')::NUMERIC, 40));
    v_weightage NUMERIC := GREATEST(0, LEAST(100, COALESCE((p_payload ->> 'weightage_pct')::NUMERIC, 20)));
    v_date DATE := COALESCE(NULLIF(p_payload ->> 'assessment_date','')::DATE, CURRENT_DATE);
    v_deadline TIMESTAMPTZ := NULLIF(p_payload ->> 'evaluation_deadline','')::TIMESTAMPTZ;
    v_eval_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'assigned_evaluator_id','')), '')::UUID;
    v_eval_name TEXT;
    v_class_id UUID;
    v_subject_id UUID;
    v_row public.ra_assessments%ROWTYPE;
BEGIN
    IF v_title = '' THEN
        RAISE EXCEPTION 'Assessment title is required.';
    END IF;
    IF v_passing > v_max_marks THEN
        RAISE EXCEPTION 'Passing marks (%) cannot exceed maximum marks (%).', v_passing, v_max_marks;
    END IF;
    SELECT id INTO v_class_id FROM public.academic_classes WHERE school_id = p_school_id AND name = v_class_name AND deleted_at IS NULL LIMIT 1;
    SELECT id INTO v_subject_id FROM public.subjects WHERE school_id = p_school_id AND lower(name) = lower(v_subject_name) LIMIT 1;
    IF v_eval_id IS NOT NULL THEN
        SELECT full_name INTO v_eval_name FROM public.profiles WHERE id = v_eval_id LIMIT 1;
    END IF;
    IF v_code = '' THEN
        v_code := 'RA-' || to_char(now(), 'YYMMDD') || '-' || upper(substr(gen_random_uuid()::TEXT, 1, 4));
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.ra_assessments (
            school_id, assessment_source, assessment_code, title, assessment_type_code,
            academic_year, term_code, class_id, class_name, section_name, subject_id, subject_name,
            max_marks, passing_marks, weightage_pct, assessment_date, evaluation_deadline,
            instructions, evaluation_method, assigned_evaluator_id, assigned_evaluator_name,
            evaluation_status, created_by, updated_by
        )
        VALUES (
            p_school_id, v_source, v_code, v_title, v_type_code,
            v_fy, v_term, v_class_id, v_class_name, v_section_name, v_subject_id, v_subject_name,
            v_max_marks, v_passing, v_weightage, v_date, v_deadline,
            COALESCE(p_payload ->> 'instructions',''), COALESCE(NULLIF(p_payload ->> 'evaluation_method',''), 'NUMERICAL'),
            v_eval_id, COALESCE(v_eval_name, p_payload ->> 'assigned_evaluator_name', 'Unassigned'),
            COALESCE(NULLIF(upper(p_payload ->> 'evaluation_status'),''), 'IN_PROGRESS'),
            p_actor_id, p_actor_id
        )
        RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_assessments
        SET title = v_title,
            assessment_code = COALESCE(NULLIF(v_code,''), assessment_code),
            assessment_type_code = v_type_code,
            academic_year = v_fy,
            term_code = v_term,
            class_id = COALESCE(v_class_id, class_id),
            class_name = v_class_name,
            section_name = v_section_name,
            subject_id = COALESCE(v_subject_id, subject_id),
            subject_name = v_subject_name,
            max_marks = v_max_marks,
            passing_marks = v_passing,
            weightage_pct = v_weightage,
            assessment_date = v_date,
            evaluation_deadline = v_deadline,
            instructions = COALESCE(p_payload ->> 'instructions', instructions),
            evaluation_method = COALESCE(NULLIF(p_payload ->> 'evaluation_method',''), evaluation_method),
            assigned_evaluator_id = COALESCE(v_eval_id, assigned_evaluator_id),
            assigned_evaluator_name = COALESCE(v_eval_name, p_payload ->> 'assigned_evaluator_name', assigned_evaluator_name),
            evaluation_status = COALESCE(NULLIF(upper(p_payload ->> 'evaluation_status'),''), evaluation_status),
            is_locked = COALESCE((p_payload ->> 'is_locked')::BOOLEAN, is_locked),
            updated_by = p_actor_id,
            updated_at = now()
        WHERE id = v_id AND school_id = p_school_id
        RETURNING * INTO v_row;
    END IF;

    IF v_row.id IS NULL THEN
        RAISE EXCEPTION 'Assessment not found.';
    END IF;

    -- Keep linked exam or work_item in sync
    IF v_row.exam_id IS NOT NULL THEN
        UPDATE public.exams
        SET total_marks = v_row.max_marks::INTEGER,
            passing_marks = v_row.passing_marks::INTEGER,
            teacher_id = COALESCE(v_row.assigned_evaluator_id, teacher_id),
            updated_at = now()
        WHERE id = v_row.exam_id AND school_id = p_school_id;
    ELSIF v_row.work_item_id IS NOT NULL THEN
        UPDATE public.work_items
        SET max_marks = v_row.max_marks,
            updated_at = now()
        WHERE id = v_row.work_item_id AND school_id = p_school_id;
    END IF;

    RETURN row_to_json(v_row)::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_delete_assessment(
    p_school_id UUID,
    p_assessment_id UUID,
    p_actor_id UUID DEFAULT NULL,
    p_archive_only BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_locked BOOLEAN;
BEGIN
    SELECT is_locked INTO v_locked FROM public.ra_assessments WHERE id = p_assessment_id AND school_id = p_school_id;
    IF v_locked IS NULL THEN
        RAISE EXCEPTION 'Assessment not found.';
    END IF;
    IF p_archive_only THEN
        UPDATE public.ra_assessments
        SET is_archived = TRUE, evaluation_status = 'ARCHIVED', updated_by = p_actor_id, updated_at = now()
        WHERE id = p_assessment_id AND school_id = p_school_id;
    ELSE
        DELETE FROM public.ra_assessments WHERE id = p_assessment_id AND school_id = p_school_id;
    END IF;
    RETURN jsonb_build_object('deleted', TRUE, 'assessment_id', p_assessment_id);
END;
$$;

-- Student Mark Entry Workspace (joins enrolled students in class/section + marks + class analytics donut)
CREATE OR REPLACE FUNCTION public.fn_ra_list_student_marks(
    p_school_id UUID,
    p_assessment_id UUID,
    p_search TEXT DEFAULT NULL,
    p_status_filter TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'roll_number',
    p_sort_order TEXT DEFAULT 'asc',
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_ass public.ra_assessments%ROWTYPE;
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_total INTEGER := 0;
    v_rows JSONB := '[]'::jsonb;
    v_summary JSONB;
    v_grade_dist JSONB;
    v_recent_activity JSONB;
BEGIN
    SELECT * INTO v_ass FROM public.ra_assessments WHERE id = p_assessment_id AND school_id = p_school_id;
    IF v_ass.id IS NULL THEN
        RAISE EXCEPTION 'Assessment not found.';
    END IF;

    WITH class_roster AS (
        -- Prefer formal class assignments; fallback to profiles.class matching class_name
        SELECT DISTINCT ON (p.id)
            p.id AS student_id,
            COALESCE(p.full_name, 'Student') AS student_name,
            COALESCE(p.admission_number, 'ADM-' || upper(substr(p.id::TEXT,1,6))) AS admission_number,
            COALESCE(NULLIF(sca.roll_number,''), p.roll_number::TEXT, '0') AS roll_number,
            COALESCE(p.avatar_url, '') AS avatar_url,
            COALESCE(ac.name, p.class, v_ass.class_name) AS class_name,
            COALESCE(sec.name, 'A') AS section_name
        FROM public.profiles p
        LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
        WHERE p.school_id = p_school_id
          AND p.role = 'student'
          AND (
              lower(COALESCE(ac.name, p.class,'')) = lower(v_ass.class_name)
              OR EXISTS (SELECT 1 FROM public.ra_student_marks sm0 WHERE sm0.assessment_id = v_ass.id AND sm0.student_id = p.id)
          )
          AND (
              v_ass.section_name IS NULL OR v_ass.section_name IN ('All','')
              OR lower(COALESCE(sec.name,'')) = lower(v_ass.section_name)
              OR lower(COALESCE(sec.name,'')) LIKE '%' || lower(v_ass.section_name)
              OR sec.name IS NULL
          )
    ),
    merged AS (
        SELECT
            r.*,
            sm.id AS mark_id,
            COALESCE(sm.attendance_status, 'PRESENT') AS attendance_status,
            sm.obtained_marks,
            COALESCE(sm.grace_marks, 0) AS grace_marks,
            sm.final_marks,
            COALESCE(sm.max_marks, v_ass.max_marks) AS max_marks,
            sm.percentage,
            COALESCE(sm.grade, '—') AS grade,
            COALESCE(sm.grade_point, 0) AS grade_point,
            COALESCE(sm.evaluation_status, 'PENDING') AS evaluation_status,
            COALESCE(sm.remarks, '') AS remarks,
            COALESCE(sm.evidence_url, '') AS evidence_url,
            COALESCE(sm.is_locked, v_ass.is_locked) AS is_locked,
            sm.evaluated_at
        FROM class_roster r
        LEFT JOIN public.ra_student_marks sm ON sm.assessment_id = v_ass.id AND sm.student_id = r.student_id
    ),
    filtered AS (
        SELECT * FROM merged
        WHERE (p_status_filter IS NULL OR btrim(p_status_filter) IN ('','ALL') OR evaluation_status = upper(btrim(p_status_filter)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR student_name ILIKE '%' || btrim(p_search) || '%' OR admission_number ILIKE '%' || btrim(p_search) || '%' OR roll_number ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT
        COUNT(*),
        jsonb_build_object(
            'total_students', COUNT(*),
            'evaluated', COUNT(*) FILTER (WHERE evaluation_status <> 'PENDING'),
            'pending', COUNT(*) FILTER (WHERE evaluation_status = 'PENDING'),
            'avg_marks', COALESCE(ROUND(AVG(final_marks) FILTER (WHERE attendance_status = 'PRESENT' AND final_marks IS NOT NULL), 1), 0),
            'avg_percentage', COALESCE(ROUND(AVG(percentage) FILTER (WHERE attendance_status = 'PRESENT' AND percentage IS NOT NULL), 1), 0),
            'highest', COALESCE(MAX(final_marks) FILTER (WHERE attendance_status = 'PRESENT'), 0),
            'lowest', COALESCE(MIN(final_marks) FILTER (WHERE attendance_status = 'PRESENT'), 0),
            'pass_rate', CASE
                WHEN COUNT(*) FILTER (WHERE evaluation_status <> 'PENDING' AND attendance_status = 'PRESENT') > 0
                THEN ROUND((COUNT(*) FILTER (WHERE evaluation_status <> 'PENDING' AND attendance_status = 'PRESENT' AND COALESCE(final_marks,0) >= v_ass.passing_marks)::NUMERIC /
                            COUNT(*) FILTER (WHERE evaluation_status <> 'PENDING' AND attendance_status = 'PRESENT')) * 100.0, 1)
                ELSE 0 END
        )
    INTO v_total, v_summary
    FROM filtered;

    WITH class_roster AS (
        SELECT DISTINCT ON (p.id)
            p.id AS student_id,
            COALESCE(p.full_name, 'Student') AS student_name,
            COALESCE(p.admission_number, 'ADM-' || upper(substr(p.id::TEXT,1,6))) AS admission_number,
            COALESCE(NULLIF(sca.roll_number,''), p.roll_number::TEXT, '0') AS roll_number,
            COALESCE(p.avatar_url, '') AS avatar_url,
            COALESCE(ac.name, p.class, v_ass.class_name) AS class_name,
            COALESCE(sec.name, 'A') AS section_name
        FROM public.profiles p
        LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
        WHERE p.school_id = p_school_id AND p.role = 'student'
          AND (lower(COALESCE(ac.name, p.class,'')) = lower(v_ass.class_name)
               OR EXISTS (SELECT 1 FROM public.ra_student_marks sm0 WHERE sm0.assessment_id = v_ass.id AND sm0.student_id = p.id))
          AND (v_ass.section_name IS NULL OR v_ass.section_name IN ('All','')
               OR lower(COALESCE(sec.name,'')) = lower(v_ass.section_name)
               OR lower(COALESCE(sec.name,'')) LIKE '%' || lower(v_ass.section_name)
               OR sec.name IS NULL)
    ),
    merged AS (
        SELECT r.*, sm.id AS mark_id, COALESCE(sm.attendance_status, 'PRESENT') AS attendance_status,
               sm.obtained_marks, COALESCE(sm.grace_marks, 0) AS grace_marks, sm.final_marks,
               COALESCE(sm.max_marks, v_ass.max_marks) AS max_marks, sm.percentage,
               COALESCE(sm.grade, '—') AS grade, COALESCE(sm.grade_point, 0) AS grade_point,
               COALESCE(sm.evaluation_status, 'PENDING') AS evaluation_status,
               COALESCE(sm.remarks, '') AS remarks, COALESCE(sm.evidence_url, '') AS evidence_url,
               COALESCE(sm.is_locked, v_ass.is_locked) AS is_locked, sm.evaluated_at
        FROM class_roster r
        LEFT JOIN public.ra_student_marks sm ON sm.assessment_id = v_ass.id AND sm.student_id = r.student_id
        WHERE (p_status_filter IS NULL OR btrim(p_status_filter) IN ('','ALL') OR COALESCE(sm.evaluation_status, 'PENDING') = upper(btrim(p_status_filter)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR r.student_name ILIKE '%' || btrim(p_search) || '%' OR r.admission_number ILIKE '%' || btrim(p_search) || '%' OR r.roll_number ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb), '[]'::jsonb) INTO v_rows
    FROM (
        SELECT * FROM merged
        ORDER BY
            CASE WHEN p_sort_by = 'student_name' AND p_sort_order = 'asc' THEN student_name END ASC,
            CASE WHEN p_sort_by = 'student_name' AND p_sort_order = 'desc' THEN student_name END DESC,
            CASE WHEN p_sort_by = 'final_marks' AND p_sort_order = 'asc' THEN COALESCE(final_marks, -1) END ASC,
            CASE WHEN p_sort_by = 'final_marks' AND p_sort_order = 'desc' THEN COALESCE(final_marks, -1) END DESC,
            CASE WHEN p_sort_by = 'roll_number' AND p_sort_order = 'desc' THEN LPAD(regexp_replace(roll_number, '[^0-9]', '', 'g'), 8, '0') END DESC,
            LPAD(regexp_replace(roll_number, '[^0-9]', '', 'g'), 8, '0') ASC,
            student_name ASC
        LIMIT v_limit OFFSET v_offset
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('grade', grade, 'count', cnt) ORDER BY cnt DESC), '[]'::jsonb)
    INTO v_grade_dist
    FROM (
        SELECT COALESCE(grade,'Pending') AS grade, COUNT(*) AS cnt
        FROM public.ra_student_marks WHERE assessment_id = v_ass.id AND evaluation_status <> 'PENDING'
        GROUP BY COALESCE(grade,'Pending')
    ) g;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', h.id, 'student_id', h.student_id, 'student_name', p.full_name,
        'old_marks', h.old_obtained_marks, 'new_marks', h.new_obtained_marks,
        'change_source', h.change_source, 'reason', h.reason,
        'changed_by', COALESCE(h.changed_by_name,'Faculty'), 'changed_at', h.changed_at
    ) ORDER BY h.changed_at DESC), '[]'::jsonb)
    INTO v_recent_activity
    FROM (SELECT * FROM public.ra_mark_change_history WHERE assessment_id = v_ass.id ORDER BY changed_at DESC LIMIT 8) h
    LEFT JOIN public.profiles p ON p.id = h.student_id;

    RETURN jsonb_build_object(
        'assessment', row_to_json(v_ass)::jsonb,
        'items', v_rows,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'summary', v_summary,
        'grade_distribution', v_grade_dist,
        'recent_activity', v_recent_activity
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_save_student_marks(
    p_school_id UUID,
    p_assessment_id UUID,
    p_entries JSONB,
    p_submit_mode BOOLEAN DEFAULT FALSE,
    p_change_source TEXT DEFAULT 'EVALUATION',
    p_reason TEXT DEFAULT 'Mark entry update',
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_ass public.ra_assessments%ROWTYPE;
    v_entry JSONB;
    v_student_id UUID;
    v_att TEXT;
    v_obt NUMERIC;
    v_grace NUMERIC;
    v_final NUMERIC;
    v_pct NUMERIC;
    v_grade_obj JSONB;
    v_old public.ra_student_marks%ROWTYPE;
    v_mark_id UUID;
    v_actor_name TEXT := 'Faculty';
    v_new_status TEXT;
    v_saved_cnt INTEGER := 0;
BEGIN
    SELECT * INTO v_ass FROM public.ra_assessments WHERE id = p_assessment_id AND school_id = p_school_id;
    IF v_ass.id IS NULL THEN
        RAISE EXCEPTION 'Assessment not found.';
    END IF;
    IF v_ass.is_locked AND upper(COALESCE(p_change_source,'')) NOT IN ('MODERATION','REVALUATION','IMPROVEMENT','UNLOCK_OVERRIDE') THEN
        RAISE EXCEPTION 'Assessment marks are locked and cannot be edited directly.';
    END IF;
    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(full_name, 'Faculty') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;
    END IF;

    FOR v_entry IN SELECT * FROM jsonb_array_elements(COALESCE(p_entries, '[]'::jsonb)) LOOP
        v_student_id := (v_entry ->> 'student_id')::UUID;
        v_att := upper(COALESCE(NULLIF(v_entry ->> 'attendance_status',''), 'PRESENT'));
        v_grace := GREATEST(0, COALESCE(NULLIF(v_entry ->> 'grace_marks','')::NUMERIC, 0));

        IF v_att IN ('ABSENT','EXEMPTED','MEDICAL_LEAVE','MALPRACTICE') THEN
            v_obt := NULL;
            v_final := NULL;
            v_pct := NULL;
            v_grade_obj := jsonb_build_object(
                'grade', CASE v_att WHEN 'ABSENT' THEN 'AB' WHEN 'EXEMPTED' THEN 'EX' WHEN 'MEDICAL_LEAVE' THEN 'ML' ELSE 'MP' END,
                'grade_point', 0
            );
        ELSE
            v_obt := NULLIF(btrim(COALESCE(v_entry ->> 'obtained_marks','')), '')::NUMERIC;
            IF v_obt IS NOT NULL THEN
                IF v_obt < 0 OR v_obt > v_ass.max_marks THEN
                    RAISE EXCEPTION 'Obtained marks (%) must be between 0 and max marks (%).', v_obt, v_ass.max_marks;
                END IF;
                v_final := LEAST(v_ass.max_marks, v_obt + v_grace);
                v_pct := ROUND((v_final / v_ass.max_marks) * 100.0, 2);
                v_grade_obj := public.fn_ra_resolve_grade(p_school_id, v_pct, NULL);
            ELSE
                v_final := NULL;
                v_pct := NULL;
                v_grade_obj := jsonb_build_object('grade', '—', 'grade_point', 0);
            END IF;
        END IF;

        v_new_status := CASE
            WHEN p_submit_mode AND (v_obt IS NOT NULL OR v_att <> 'PRESENT') THEN 'SUBMITTED'
            WHEN COALESCE(NULLIF(v_entry ->> 'evaluation_status',''), '') <> '' THEN upper(v_entry ->> 'evaluation_status')
            WHEN v_obt IS NOT NULL OR v_att <> 'PRESENT' THEN 'EVALUATED'
            ELSE 'PENDING'
        END;

        SELECT * INTO v_old FROM public.ra_student_marks WHERE assessment_id = v_ass.id AND student_id = v_student_id;

        INSERT INTO public.ra_student_marks (
            school_id, assessment_id, student_id, attendance_status,
            obtained_marks, grace_marks, final_marks, max_marks,
            percentage, grade, grade_point, evaluation_status,
            remarks, evidence_url, entered_by, updated_by, evaluated_at, updated_at
        )
        VALUES (
            p_school_id, v_ass.id, v_student_id, v_att,
            v_obt, v_grace, v_final, v_ass.max_marks,
            v_pct, v_grade_obj ->> 'grade', COALESCE((v_grade_obj ->> 'grade_point')::NUMERIC, 0),
            v_new_status, COALESCE(v_entry ->> 'remarks',''), v_entry ->> 'evidence_url',
            p_actor_id, p_actor_id, now(), now()
        )
        ON CONFLICT (assessment_id, student_id) DO UPDATE SET
            attendance_status = EXCLUDED.attendance_status,
            obtained_marks = EXCLUDED.obtained_marks,
            grace_marks = EXCLUDED.grace_marks,
            final_marks = EXCLUDED.final_marks,
            max_marks = EXCLUDED.max_marks,
            percentage = EXCLUDED.percentage,
            grade = EXCLUDED.grade,
            grade_point = EXCLUDED.grade_point,
            evaluation_status = EXCLUDED.evaluation_status,
            remarks = EXCLUDED.remarks,
            evidence_url = COALESCE(NULLIF(EXCLUDED.evidence_url,''), ra_student_marks.evidence_url),
            updated_by = p_actor_id,
            evaluated_at = now(),
            updated_at = now()
        RETURNING id INTO v_mark_id;

        IF v_old.id IS NULL OR v_old.obtained_marks IS DISTINCT FROM v_obt OR v_old.grace_marks IS DISTINCT FROM v_grace OR v_old.evaluation_status IS DISTINCT FROM v_new_status THEN
            INSERT INTO public.ra_mark_change_history (
                school_id, mark_id, assessment_id, student_id,
                old_obtained_marks, new_obtained_marks, old_grace_marks, new_grace_marks,
                old_status, new_status, change_source, reason, changed_by, changed_by_name
            ) VALUES (
                p_school_id, v_mark_id, v_ass.id, v_student_id,
                v_old.obtained_marks, v_obt, v_old.grace_marks, v_grace,
                v_old.evaluation_status, v_new_status, COALESCE(p_change_source,'EVALUATION'),
                COALESCE(NULLIF(p_reason,''), 'Marks updated'), p_actor_id, v_actor_name
            );
        END IF;

        -- Bidirectional sync to linked Exam / Work Assignment
        IF v_ass.exam_id IS NOT NULL THEN
            UPDATE public.exam_submissions
            SET score = v_final, grade_letter = v_grade_obj ->> 'grade',
                is_pass = COALESCE(v_final >= v_ass.passing_marks, FALSE),
                remarks = COALESCE(v_entry ->> 'remarks', remarks),
                status = CASE WHEN v_final IS NOT NULL THEN 'graded' ELSE status END,
                graded_at = now(), updated_by = p_actor_id
            WHERE exam_id = v_ass.exam_id AND student_id = v_student_id;
        ELSIF v_ass.work_item_id IS NOT NULL THEN
            UPDATE public.work_homework_submissions
            SET marks_obtained = v_final,
                teacher_feedback = COALESCE(v_entry ->> 'remarks', teacher_feedback),
                evaluated_by = p_actor_id, evaluated_at = now(), updated_at = now()
            WHERE work_item_id = v_ass.work_item_id AND student_id = v_student_id;
        END IF;

        v_saved_cnt := v_saved_cnt + 1;
    END LOOP;

    IF p_submit_mode THEN
        UPDATE public.ra_assessments
        SET evaluation_status = 'MODERATION', moderation_status = 'PENDING', updated_by = p_actor_id, updated_at = now()
        WHERE id = v_ass.id;

        INSERT INTO public.ra_approval_actions (school_id, entity_type, entity_id, stage_code, action, remarks, actor_id, actor_name)
        VALUES (p_school_id, 'ASSESSMENT', v_ass.id, 'EVALUATION', 'SUBMIT', COALESCE(NULLIF(p_reason,''), 'Submitted evaluation for moderation'), p_actor_id, v_actor_name);
    ELSE
        UPDATE public.ra_assessments
        SET evaluation_status = CASE WHEN evaluation_status = 'DRAFT' THEN 'IN_PROGRESS' ELSE evaluation_status END,
            updated_by = p_actor_id, updated_at = now()
        WHERE id = v_ass.id;
    END IF;

    PERFORM public.fn_record_enterprise_audit_log(
        p_school_id, v_actor_name, 'Faculty', 'EVALUATION', 'Evaluation & Marks',
        CASE WHEN p_submit_mode THEN 'Submit Evaluation' ELSE 'Update Marks' END,
        'Assessment', v_ass.title, v_ass.class_name,
        format('Saved %s student mark entries (%s)', v_saved_cnt, p_change_source),
        'Success', 'Web', '127.0.0.1',
        jsonb_build_object('assessment_id', v_ass.id, 'count', v_saved_cnt, 'submit_mode', p_submit_mode)
    );

    RETURN jsonb_build_object('saved_count', v_saved_cnt, 'assessment_id', v_ass.id, 'submitted', p_submit_mode);
END;
$$;

-- ============================================================================
-- TAB 4: GRADEBOOK MATRIX & CENTRALIZED CALCULATION ENGINE
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ra_get_gradebook_grid(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT '2026-27',
    p_term_code TEXT DEFAULT 'TERM_1',
    p_class_name TEXT DEFAULT 'Class 10',
    p_section_name TEXT DEFAULT 'All',
    p_subject_name TEXT DEFAULT NULL,
    p_assessment_type_code TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_academic_year), '2026-27');
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_columns JSONB;
    v_rows JSONB;
    v_weightages JSONB;
    v_total INTEGER := 0;
    v_kpis JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'assessment_id', a.id, 'title', a.title, 'assessment_code', a.assessment_code,
        'assessment_type_code', a.assessment_type_code,
        'category', COALESCE(atc.category, 'Summative'),
        'max_marks', a.max_marks, 'weightage_pct', a.weightage_pct,
        'subject_name', a.subject_name, 'is_locked', a.is_locked,
        'evaluation_status', a.evaluation_status
    ) ORDER BY COALESCE(atc.sort_order, 9), a.assessment_date), '[]'::jsonb)
    INTO v_columns
    FROM public.ra_assessments a
    LEFT JOIN public.ra_assessment_type_configs atc ON atc.school_id = a.school_id AND atc.type_code = a.assessment_type_code
    WHERE a.school_id = p_school_id AND a.is_archived = FALSE
      AND a.academic_year = v_fy
      AND (p_term_code IS NULL OR p_term_code IN ('','ALL') OR a.term_code = p_term_code)
      AND (p_class_name IS NULL OR p_class_name IN ('','All Classes') OR a.class_name = p_class_name)
      AND (p_section_name IS NULL OR p_section_name IN ('','All') OR a.section_name IN ('All', p_section_name))
      AND (p_subject_name IS NULL OR p_subject_name IN ('','All Subjects') OR lower(a.subject_name) = lower(p_subject_name))
      AND (p_assessment_type_code IS NULL OR p_assessment_type_code IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id, 'assessment_type_code', assessment_type_code, 'assessment_label', assessment_label,
        'weightage_pct', weightage_pct, 'max_marks', max_marks, 'is_included', is_included
    ) ORDER BY sort_order), '[]'::jsonb)
    INTO v_weightages
    FROM public.ra_weightage_rules
    WHERE school_id = p_school_id AND academic_year = v_fy
      AND (class_name IN ('All Classes', COALESCE(p_class_name,'All Classes')))
      AND (subject_name IN ('All Subjects', COALESCE(p_subject_name,'All Subjects')));

    WITH students AS (
        SELECT DISTINCT ON (p.id)
            p.id AS student_id,
            COALESCE(p.full_name, 'Student') AS student_name,
            COALESCE(p.admission_number, 'ADM-' || upper(substr(p.id::TEXT,1,6))) AS admission_number,
            COALESCE(NULLIF(sca.roll_number,''), p.roll_number::TEXT, '0') AS roll_number,
            COALESCE(p.avatar_url, '') AS avatar_url,
            COALESCE(ac.name, p.class, 'Class 10') AS class_name,
            COALESCE(sec.name, 'A') AS section_name
        FROM public.profiles p
        LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
        WHERE p.school_id = p_school_id AND p.role = 'student'
          AND (p_class_name IS NULL OR p_class_name IN ('','All Classes') OR lower(COALESCE(ac.name, p.class,'')) = lower(p_class_name))
          AND (p_section_name IS NULL OR p_section_name IN ('','All') OR lower(COALESCE(sec.name,'')) = lower(p_section_name) OR lower(COALESCE(sec.name,'')) LIKE '%' || lower(p_section_name) OR sec.name IS NULL)
          AND (p_search IS NULL OR btrim(p_search) = '' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR COALESCE(p.admission_number,'') ILIKE '%' || btrim(p_search) || '%')
    ),
    ass_scope AS (
        SELECT a.id, a.max_marks, a.weightage_pct
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND a.academic_year = v_fy
          AND (p_term_code IS NULL OR p_term_code IN ('','ALL') OR a.term_code = p_term_code)
          AND (p_class_name IS NULL OR p_class_name IN ('','All Classes') OR a.class_name = p_class_name)
          AND (p_section_name IS NULL OR p_section_name IN ('','All') OR a.section_name IN ('All', p_section_name))
          AND (p_subject_name IS NULL OR p_subject_name IN ('','All Subjects') OR lower(a.subject_name) = lower(p_subject_name))
          AND (p_assessment_type_code IS NULL OR p_assessment_type_code IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
    ),
    scored AS (
        SELECT s.*,
            COALESCE((
                SELECT jsonb_object_agg(a.id::TEXT, jsonb_build_object(
                    'obtained', sm.obtained_marks,
                    'final', sm.final_marks,
                    'max_marks', a.max_marks,
                    'status', COALESCE(sm.attendance_status,'PRESENT'),
                    'eval_status', COALESCE(sm.evaluation_status,'PENDING'),
                    'is_locked', COALESCE(sm.is_locked, FALSE),
                    'remarks', COALESCE(sm.remarks,'')
                ))
                FROM ass_scope a
                LEFT JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id
            ), '{}'::jsonb) AS marks_map,
            COALESCE((SELECT SUM(sm.final_marks) FROM ass_scope a JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id WHERE sm.attendance_status = 'PRESENT' AND sm.final_marks IS NOT NULL), 0) AS raw_obtained,
            COALESCE((SELECT SUM(a.max_marks) FROM ass_scope a LEFT JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id WHERE COALESCE(sm.attendance_status,'PRESENT') NOT IN ('EXEMPTED')), 0) AS raw_max
        FROM students s
    )
    SELECT COUNT(*) INTO v_total FROM scored;

    WITH students AS (
        SELECT DISTINCT ON (p.id)
            p.id AS student_id,
            COALESCE(p.full_name, 'Student') AS student_name,
            COALESCE(p.admission_number, 'ADM-' || upper(substr(p.id::TEXT,1,6))) AS admission_number,
            COALESCE(NULLIF(sca.roll_number,''), p.roll_number::TEXT, '0') AS roll_number,
            COALESCE(p.avatar_url, '') AS avatar_url,
            COALESCE(ac.name, p.class, 'Class 10') AS class_name,
            COALESCE(sec.name, 'A') AS section_name
        FROM public.profiles p
        LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
        WHERE p.school_id = p_school_id AND p.role = 'student'
          AND (p_class_name IS NULL OR p_class_name IN ('','All Classes') OR lower(COALESCE(ac.name, p.class,'')) = lower(p_class_name))
          AND (p_section_name IS NULL OR p_section_name IN ('','All') OR lower(COALESCE(sec.name,'')) = lower(p_section_name) OR lower(COALESCE(sec.name,'')) LIKE '%' || lower(p_section_name) OR sec.name IS NULL)
          AND (p_search IS NULL OR btrim(p_search) = '' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR COALESCE(p.admission_number,'') ILIKE '%' || btrim(p_search) || '%')
    ),
    ass_scope AS (
        SELECT a.id, a.max_marks, a.weightage_pct
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND a.academic_year = v_fy
          AND (p_term_code IS NULL OR p_term_code IN ('','ALL') OR a.term_code = p_term_code)
          AND (p_class_name IS NULL OR p_class_name IN ('','All Classes') OR a.class_name = p_class_name)
          AND (p_section_name IS NULL OR p_section_name IN ('','All') OR a.section_name IN ('All', p_section_name))
          AND (p_subject_name IS NULL OR p_subject_name IN ('','All Subjects') OR lower(a.subject_name) = lower(p_subject_name))
          AND (p_assessment_type_code IS NULL OR p_assessment_type_code IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
    ),
    scored AS (
        SELECT s.*,
            COALESCE((
                SELECT jsonb_object_agg(a.id::TEXT, jsonb_build_object(
                    'obtained', sm.obtained_marks,
                    'final', sm.final_marks,
                    'max_marks', a.max_marks,
                    'status', COALESCE(sm.attendance_status,'PRESENT'),
                    'eval_status', COALESCE(sm.evaluation_status,'PENDING'),
                    'is_locked', COALESCE(sm.is_locked, FALSE),
                    'remarks', COALESCE(sm.remarks,'')
                ))
                FROM ass_scope a
                LEFT JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id
            ), '{}'::jsonb) AS marks_map,
            COALESCE((SELECT SUM(sm.final_marks) FROM ass_scope a JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id WHERE sm.attendance_status = 'PRESENT' AND sm.final_marks IS NOT NULL), 0) AS total_obtained,
            COALESCE((SELECT SUM(a.max_marks) FROM ass_scope a LEFT JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id WHERE COALESCE(sm.attendance_status,'PRESENT') NOT IN ('EXEMPTED')), 0) AS total_max,
            (SELECT COUNT(*) FROM ass_scope a JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id WHERE sm.evaluation_status <> 'PENDING') AS completed_cells,
            (SELECT COUNT(*) FROM ass_scope) AS total_cells
        FROM students s
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'student_id', student_id,
        'student_name', student_name,
        'admission_number', admission_number,
        'roll_number', roll_number,
        'class_name', class_name,
        'section_name', section_name,
        'marks_map', marks_map,
        'total_obtained', total_obtained,
        'total_max', total_max,
        'percentage', CASE WHEN total_max > 0 THEN ROUND((total_obtained / total_max) * 100.0, 2) ELSE 0 END,
        'grade', (public.fn_ra_resolve_grade(p_school_id, CASE WHEN total_max > 0 THEN ROUND((total_obtained / total_max) * 100.0, 2) ELSE 0 END, NULL) ->> 'grade'),
        'completed_cells', completed_cells,
        'total_cells', total_cells
    ) ORDER BY LPAD(regexp_replace(roll_number, '[^0-9]', '', 'g'), 8, '0'), student_name), '[]'::jsonb)
    INTO v_rows
    FROM (SELECT * FROM scored ORDER BY LPAD(regexp_replace(roll_number, '[^0-9]', '', 'g'), 8, '0'), student_name LIMIT v_limit OFFSET v_offset) page_s;

    v_kpis := jsonb_build_object(
        'total_students', v_total,
        'assessments_count', jsonb_array_length(v_columns),
        'locked_gradebooks', (SELECT COUNT(*) FROM public.ra_assessments a WHERE a.school_id = p_school_id AND a.is_locked = TRUE AND a.is_archived = FALSE),
        'completed_marks', (SELECT COUNT(*) FROM public.ra_student_marks sm JOIN public.ra_assessments a ON a.id = sm.assessment_id WHERE a.school_id = p_school_id AND a.academic_year = v_fy AND sm.evaluation_status <> 'PENDING')
    );

    RETURN jsonb_build_object(
        'columns', v_columns,
        'items', v_rows,
        'weightages', v_weightages,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis
    );
END;
$$;

-- Centralized Deterministic Result Calculation Engine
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
          AND a.academic_year = v_fy
          AND (p_term_code IS NULL OR p_term_code IN ('','ALL') OR a.term_code = p_term_code)
          AND (p_class_name IS NULL OR p_class_name IN ('','All Classes') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR p_section_name IN ('','All') OR a.section_name IN ('All', p_section_name))
    LOOP
        SELECT * INTO v_existing
        FROM public.ra_student_results
        WHERE school_id = p_school_id AND student_id = v_student.student_id
          AND academic_year = v_fy AND term_code = COALESCE(NULLIF(p_term_code,''),'TERM_1')
          AND assessment_type_code = 'ALL';

        -- Never silently overwrite a published result unless explicit revision was authorized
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
              AND a.academic_year = v_fy
              AND (p_term_code IS NULL OR p_term_code IN ('','ALL') OR a.term_code = p_term_code)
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
                v_grade_obj ->> 'grade', COALESCE((v_grade_obj ->> 'grade_point')::NUMERIC, 0),
                COALESCE((v_grade_obj ->> 'grade_point')::NUMERIC, 0),
                v_res_status, CASE WHEN v_pct >= v_min_pass THEN 'PROMOTED / ELIGIBLE' ELSE 'NEEDS REMEDIAL / IMPROVEMENT' END,
                v_subjects, COALESCE(v_settings, '{}'::jsonb), v_scheme_id, v_scheme_ver,
                'APPROVED', 1, p_actor_id, p_actor_id
            )
            RETURNING id INTO v_res_id;
        ELSE
            v_ver_no := v_existing.current_version_no + 1;
            v_res_id := v_existing.id;
            UPDATE public.ra_student_results
            SET total_max_marks = v_tot_max,
                total_obtained_marks = v_tot_obt,
                percentage = v_pct,
                grade = v_grade_obj ->> 'grade',
                grade_point = COALESCE((v_grade_obj ->> 'grade_point')::NUMERIC, 0),
                cgpa = COALESCE((v_grade_obj ->> 'grade_point')::NUMERIC, 0),
                result_status = v_res_status,
                subject_breakdown = v_subjects,
                calculation_config_snapshot = COALESCE(v_settings, '{}'::jsonb),
                grading_scheme_id = v_scheme_id,
                grading_scheme_version = v_scheme_ver,
                approval_status = CASE WHEN p_create_revision AND v_existing.is_published THEN 'REVISED' ELSE approval_status END,
                current_version_no = v_ver_no,
                updated_by = p_actor_id,
                updated_at = now()
            WHERE id = v_res_id;
        END IF;

        INSERT INTO public.ra_student_result_versions (
            result_id, school_id, student_id, version_no, total_max_marks, total_obtained_marks,
            percentage, grade, grade_point, result_status, subject_breakdown,
            calculation_config_snapshot, revision_reason, created_by
        ) VALUES (
            v_res_id, p_school_id, v_student.student_id, v_ver_no, v_tot_max, v_tot_obt,
            v_pct, v_grade_obj ->> 'grade', COALESCE((v_grade_obj ->> 'grade_point')::NUMERIC, 0),
            v_res_status, v_subjects, COALESCE(v_settings, '{}'::jsonb), p_revision_reason, p_actor_id
        )
        ON CONFLICT (result_id, version_no) DO UPDATE SET
            total_obtained_marks = EXCLUDED.total_obtained_marks,
            percentage = EXCLUDED.percentage,
            grade = EXCLUDED.grade,
            subject_breakdown = EXCLUDED.subject_breakdown;

        v_processed := v_processed + 1;
    END LOOP;

    -- Recompute Class & Section ranks deterministically
    WITH ranked AS (
        SELECT id,
               DENSE_RANK() OVER (PARTITION BY school_id, academic_year, term_code, class_name ORDER BY percentage DESC, total_obtained_marks DESC) AS c_rank,
               DENSE_RANK() OVER (PARTITION BY school_id, academic_year, term_code, class_name, section_name ORDER BY percentage DESC, total_obtained_marks DESC) AS s_rank
        FROM public.ra_student_results
        WHERE school_id = p_school_id AND academic_year = v_fy
          AND (p_term_code IS NULL OR p_term_code IN ('','ALL') OR term_code = p_term_code)
    )
    UPDATE public.ra_student_results r
    SET class_rank = rk.c_rank, section_rank = rk.s_rank
    FROM ranked rk WHERE r.id = rk.id;

    RETURN jsonb_build_object('recalculated_students', v_processed, 'academic_year', v_fy, 'term_code', p_term_code);
END;
$$;
