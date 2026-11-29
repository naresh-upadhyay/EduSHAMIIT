-- ============================================================================
-- Migration 605: Results & Assessment Enterprise Platform Schema & Lookups
-- Integrates directly with existing exams, work_items, exam_grading_schemes,
-- lookup_keys/lookup_values, student_fee_invoices, notifications, app_roles,
-- and enterprise_audit_logs. Zero duplicate master entities.
-- ============================================================================

-- 1. Seed non-duplicate Assessment & Result lookup keys into existing lookup_keys / lookup_values
DO $$
DECLARE
    v_school RECORD;
    v_key_id UUID;
BEGIN
    FOR v_school IN SELECT id FROM public.schools LOOP
        -- Helper logic per lookup key using partial unique index (school_id, key_code) WHERE deleted_at IS NULL
        -- ASSESSMENT_TERM
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'ASSESSMENT_TERM' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_code, key_name, description, key_type, icon, status)
            VALUES (v_school.id, 'ASSESSMENT_TERM', 'Assessment Term', 'Academic term / semester classification for Results & Assessment', 'SYSTEM', 'date_range', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order, status)
        VALUES
            (v_key_id, v_school.id, 'Term I', 'TERM_1', 'First Academic Term', 1, 'ACTIVE'),
            (v_key_id, v_school.id, 'Term II', 'TERM_2', 'Second Academic Term', 2, 'ACTIVE'),
            (v_key_id, v_school.id, 'Term III', 'TERM_3', 'Third Academic Term', 3, 'ACTIVE'),
            (v_key_id, v_school.id, 'Annual / Final', 'ANNUAL', 'Annual Cumulative Term', 4, 'ACTIVE')
        ON CONFLICT DO NOTHING;

        -- MARKS_ENTRY_MODE
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'MARKS_ENTRY_MODE' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_code, key_name, description, key_type, icon, status)
            VALUES (v_school.id, 'MARKS_ENTRY_MODE', 'Marks Entry Mode', 'Evaluation input mode for assessments', 'SYSTEM', 'edit_note', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order, status)
        VALUES
            (v_key_id, v_school.id, 'Marks (Numerical)', 'NUMERICAL', 'Numeric marks out of maximum marks', 1, 'ACTIVE'),
            (v_key_id, v_school.id, 'Grade Only', 'GRADE_ONLY', 'Direct letter grade evaluation', 2, 'ACTIVE'),
            (v_key_id, v_school.id, 'Rubric Based', 'RUBRIC', 'Criterion-based rubric evaluation', 3, 'ACTIVE'),
            (v_key_id, v_school.id, 'Points / Credit', 'POINTS', 'Credit points based scoring', 4, 'ACTIVE')
        ON CONFLICT DO NOTHING;

        -- ABSENT_CODE
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'ABSENT_CODE' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_code, key_name, description, key_type, icon, status)
            VALUES (v_school.id, 'ABSENT_CODE', 'Absent / Exempt Status Code', 'Attendance & exemption codes during mark entry', 'SYSTEM', 'person_off', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order, status)
        VALUES
            (v_key_id, v_school.id, 'Present (Evaluated)', 'PRESENT', 'Student appeared for assessment', 1, 'ACTIVE'),
            (v_key_id, v_school.id, 'AB (Absent)', 'ABSENT', 'Student did not appear', 2, 'ACTIVE'),
            (v_key_id, v_school.id, 'EX (Exempted)', 'EXEMPTED', 'Student formally exempted', 3, 'ACTIVE'),
            (v_key_id, v_school.id, 'ML (Medical Leave)', 'MEDICAL_LEAVE', 'Approved medical absence', 4, 'ACTIVE'),
            (v_key_id, v_school.id, 'MP (Malpractice)', 'MALPRACTICE', 'Flagged for academic malpractice', 5, 'ACTIVE')
        ON CONFLICT DO NOTHING;

        -- ROUNDING_METHOD
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'ROUNDING_METHOD' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_code, key_name, description, key_type, icon, status)
            VALUES (v_school.id, 'ROUNDING_METHOD', 'Result Rounding Method', 'Rounding rules for result percentages and totals', 'SYSTEM', 'calculate', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order, status)
        VALUES
            (v_key_id, v_school.id, 'Round to Nearest', 'NEAREST', 'Standard half-up rounding', 1, 'ACTIVE'),
            (v_key_id, v_school.id, 'Round to 2 Decimals', 'TWO_DECIMALS', 'Precision to two decimal places', 2, 'ACTIVE'),
            (v_key_id, v_school.id, 'Round Up (Ceil)', 'CEIL', 'Always round up to next integer', 3, 'ACTIVE'),
            (v_key_id, v_school.id, 'Round Down (Floor)', 'FLOOR', 'Truncate fractional remainder', 4, 'ACTIVE')
        ON CONFLICT DO NOTHING;

        -- CALCULATION_METHOD
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'CALCULATION_METHOD' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_code, key_name, description, key_type, icon, status)
            VALUES (v_school.id, 'CALCULATION_METHOD', 'Result Calculation Method', 'Aggregation methods for overall student result calculation', 'SYSTEM', 'functions', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order, status)
        VALUES
            (v_key_id, v_school.id, 'Weightage Based (Recommended)', 'WEIGHTED', 'Weighted contribution across assessment types', 1, 'ACTIVE'),
            (v_key_id, v_school.id, 'Total of All Assessments', 'TOTAL', 'Direct sum of all assessment scores', 2, 'ACTIVE'),
            (v_key_id, v_school.id, 'Best of Attempts', 'BEST_OF_N', 'Use highest qualifying scores per policy', 3, 'ACTIVE'),
            (v_key_id, v_school.id, 'Latest Attempt', 'LATEST', 'Use most recent assessment attempt', 4, 'ACTIVE')
        ON CONFLICT DO NOTHING;

        -- REVALUATION_TYPE
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'REVALUATION_TYPE' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_code, key_name, description, key_type, icon, status)
            VALUES (v_school.id, 'REVALUATION_TYPE', 'Revaluation & Appeal Types', 'Types of result review requests', 'SYSTEM', 'gavel', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order, status)
        VALUES
            (v_key_id, v_school.id, 'Revaluation (Re-evaluation)', 'REVALUATION', 'Full re-evaluation of answer script', 1, 'ACTIVE'),
            (v_key_id, v_school.id, 'Rechecking (Totalling / Unmarked)', 'RECHECKING', 'Verification of marks addition and unmarked answers', 2, 'ACTIVE'),
            (v_key_id, v_school.id, 'Result Appeal (Grade / Policy)', 'APPEAL', 'Formal grade or policy appeal', 3, 'ACTIVE'),
            (v_key_id, v_school.id, 'Practical / Viva Review', 'PRACTICAL_REVIEW', 'Review of practical or oral assessment score', 4, 'ACTIVE')
        ON CONFLICT DO NOTHING;

        -- REMEDIAL_PROGRAM_TYPE
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'REMEDIAL_PROGRAM_TYPE' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_code, key_name, description, key_type, icon, status)
            VALUES (v_school.id, 'REMEDIAL_PROGRAM_TYPE', 'Remedial & Improvement Programs', 'Academic intervention and improvement program categories', 'SYSTEM', 'trending_up', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order, status)
        VALUES
            (v_key_id, v_school.id, 'Remedial Learning', 'REMEDIAL', 'Re-teach and support learning gaps', 1, 'ACTIVE'),
            (v_key_id, v_school.id, 'Improvement Assessment', 'IMPROVEMENT', 'Re-attempt to improve marks or grade', 2, 'ACTIVE'),
            (v_key_id, v_school.id, 'Enrichment Support', 'ENRICHMENT', 'Targeted support for near-threshold students', 3, 'ACTIVE')
        ON CONFLICT DO NOTHING;

        -- RESULT_STATUS
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'RESULT_STATUS' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_code, key_name, description, key_type, icon, status)
            VALUES (v_school.id, 'RESULT_STATUS', 'Student Result Status', 'Outcome classification for student results', 'SYSTEM', 'fact_check', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order, status)
        VALUES
            (v_key_id, v_school.id, 'Pass', 'PASS', 'Cleared all subject and aggregate criteria', 1, 'ACTIVE'),
            (v_key_id, v_school.id, 'Distinction', 'DISTINCTION', 'Achieved distinction threshold', 2, 'ACTIVE'),
            (v_key_id, v_school.id, 'Compartment / Needs Improvement', 'COMPARTMENT', 'Eligible for improvement examination', 3, 'ACTIVE'),
            (v_key_id, v_school.id, 'Fail', 'FAIL', 'Did not meet passing criteria', 4, 'ACTIVE'),
            (v_key_id, v_school.id, 'Withheld', 'WITHHELD', 'Temporarily withheld pending verification', 5, 'ACTIVE')
        ON CONFLICT DO NOTHING;
    END LOOP;
END $$;

-- 2. Extend existing exam_grading_schemes & exam_grading_details cleanly (zero duplicate grading table)
ALTER TABLE public.exam_grading_schemes ADD COLUMN IF NOT EXISTS grade_type VARCHAR(50) NOT NULL DEFAULT 'Letter Grade';
ALTER TABLE public.exam_grading_schemes ADD COLUMN IF NOT EXISTS grade_point_scale VARCHAR(60) NOT NULL DEFAULT '10 Point (A+ = 10)';
ALTER TABLE public.exam_grading_schemes ADD COLUMN IF NOT EXISTS default_pass_percentage NUMERIC(5,2) NOT NULL DEFAULT 40.00;
ALTER TABLE public.exam_grading_schemes ADD COLUMN IF NOT EXISTS status VARCHAR(30) NOT NULL DEFAULT 'Active';
ALTER TABLE public.exam_grading_schemes ADD COLUMN IF NOT EXISTS all_classes BOOLEAN NOT NULL DEFAULT TRUE;
ALTER TABLE public.exam_grading_schemes ADD COLUMN IF NOT EXISTS target_classes JSONB NOT NULL DEFAULT '[]'::jsonb;
ALTER TABLE public.exam_grading_schemes ADD COLUMN IF NOT EXISTS rules_json JSONB NOT NULL DEFAULT '{"calculate_from_pct":true,"apply_rounding":true,"rounding_method":"Round to 2 decimals","use_grade_points":true,"subject_wise_grading":true,"show_gp_in_report":true,"allow_custom_remarks":true}'::jsonb;
ALTER TABLE public.exam_grading_schemes ADD COLUMN IF NOT EXISTS promotion_rules_json JSONB NOT NULL DEFAULT '{"promotion_criteria":"Minimum Overall Percentage","min_pct_to_promote":40,"consider_all_subjects":true,"allow_conditional_promotion":true,"use_grade_based_promotion":false,"same_scheme_all_terms":true,"recalculate_on_marks_update":true,"lock_after_publish":true}'::jsonb;
ALTER TABLE public.exam_grading_schemes ADD COLUMN IF NOT EXISTS version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE public.exam_grading_schemes ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

ALTER TABLE public.exam_grading_details ADD COLUMN IF NOT EXISTS color_hex VARCHAR(20) NOT NULL DEFAULT '#10B981';

-- 3. Unified Module Governance Settings per Institution
CREATE TABLE IF NOT EXISTS public.ra_module_settings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    academic_year VARCHAR(50) NOT NULL DEFAULT '2026-27',
    general_settings JSONB NOT NULL DEFAULT '{
        "module_enabled": true,
        "enforce_moderation": true,
        "auto_grade_calculation": true,
        "lock_after_publish": true,
        "allow_revaluation": true,
        "marks_entry_mode": "NUMERICAL",
        "decimal_places": 2,
        "absent_code": "ABSENT",
        "best_of_attempts": "Disabled",
        "allow_zero_marks": true,
        "min_pass_percentage": 40.0,
        "calculation_method": "WEIGHTED",
        "rounding_method": "NEAREST",
        "percentage_formula": "(Total Obtained / Total Marks) * 100",
        "included_types": ["UNIT_TEST","ASSIGNMENT","PROJECT","TERM_EXAM"],
        "publish_class_wise": true,
        "publish_subject_wise": true,
        "show_percentage_report": true,
        "show_grade_points": true,
        "show_class_rank": true,
        "show_section_rank": false,
        "share_with_parents": true,
        "send_result_notification": true,
        "timezone": "Asia/Kolkata",
        "date_format": "DD MMM YYYY"
    }'::jsonb,
    result_publication_settings JSONB NOT NULL DEFAULT '{
        "default_publication_mode": "Publish to All Selected Classes",
        "allow_scheduled_publication": true,
        "allow_partial_publication": true,
        "publish_only_approved": true,
        "require_lock_before_publish": false,
        "create_result_version": true,
        "enable_revision_after_publish": true,
        "maintain_version_history": true,
        "notify_on_revision": true,
        "require_revision_reason": false,
        "allow_republish_new_version": true,
        "notify_students": true,
        "notify_parents": true,
        "send_summary_email": false,
        "notification_template": "Result Publication",
        "show_subject_wise_portal": true,
        "show_class_rank": true,
        "show_section_rank": true,
        "show_school_rank": false,
        "allow_export": true,
        "visibility_matrix": [
            {"role":"Students","view_results":true,"view_report_card":true,"download_pdf":true,"remarks":"Own results only"},
            {"role":"Parents / Guardians","view_results":true,"view_report_card":true,"download_pdf":true,"remarks":"Own ward(s) only"},
            {"role":"Teachers","view_results":true,"view_report_card":true,"download_pdf":true,"remarks":"Assigned classes"},
            {"role":"Class Teacher","view_results":true,"view_report_card":true,"download_pdf":true,"remarks":"Class & section"},
            {"role":"HOD / Coordinator","view_results":true,"view_report_card":true,"download_pdf":true,"remarks":"Department / subject"},
            {"role":"Principal / Admin","view_results":true,"view_report_card":true,"download_pdf":true,"remarks":"All classes"}
        ]
    }'::jsonb,
    moderation_settings JSONB NOT NULL DEFAULT '{
        "active_workflow_name": "Default Result Approval Workflow",
        "auto_moderation_threshold_pct": 5.0,
        "mandatory_moderation_when": "Marks variation >= 10%",
        "approval_sla_value": 7,
        "approval_sla_unit": "Days",
        "enable_auto_moderation": true,
        "require_stage_remarks": true,
        "block_publication_until_approved": true,
        "enforce_multi_level": true,
        "prevent_self_approval": true,
        "allow_return_correction": true,
        "allow_partial_approval": true,
        "require_100_pct_eval": false,
        "allow_direct_low_risk": false,
        "lock_after_approval": true,
        "maintain_audit_trail": true,
        "allow_return_previous": true,
        "require_return_reason": true,
        "notify_evaluator_return": true,
        "correction_time_limit_value": 3,
        "correction_time_limit_unit": "Days",
        "notify_next_approver": true,
        "notify_final_approval": true
    }'::jsonb,
    revaluation_settings JSONB NOT NULL DEFAULT '{
        "enable_revaluation": true,
        "enable_appeal": true,
        "require_reason": true,
        "allow_fee": true,
        "allow_multiple_per_student": false,
        "eligible_for": "Published Results Only",
        "window_start_days": 5,
        "window_end_days": 10,
        "applicable_terms": "All Terms",
        "max_requests_per_subject": 1,
        "max_subjects": 3,
        "enable_fee_for_requests": true,
        "revaluation_fee": 500.00,
        "revaluation_fee_mode": "Per Subject",
        "appeal_fee": 1000.00,
        "appeal_fee_mode": "Per Subject",
        "rechecking_fee": 250.00,
        "revaluation_method": "Rechecking (Totalling & Unmarked)",
        "max_marks_change_pct": 10.0,
        "require_hod_review": true,
        "require_principal_approval": true,
        "allow_marks_update": true,
        "create_result_revision": true,
        "sla_working_days": 5,
        "allow_fee_waiver": true,
        "refund_on_marks_increase": true
    }'::jsonb,
    remedial_settings JSONB NOT NULL DEFAULT '{
        "policy_name": "Default Remedial & Improvement Policy",
        "is_active": true,
        "all_classes": true,
        "all_subjects": true,
        "academic_terms": "All Terms",
        "at_risk_threshold_pct": 40.0,
        "improvement_eligibility_pct": 50.0,
        "or_grade": "D",
        "include_failed_subjects": true,
        "include_unsatisfactory_grades": true,
        "allow_manual_addition": true,
        "auto_identify_after_finalization": true,
        "improvement_assessment_type": "IMPROVEMENT_EXAM",
        "max_attempts_per_subject": 1,
        "score_policy": "USE_HIGHER",
        "assessment_weightage_pct": 100.0,
        "grade_recalculation_mode": "SUBJECT_ONLY",
        "allow_failed_only": true,
        "allow_any_subject": true,
        "maintain_both_history": true,
        "remedial_duration_value": 4,
        "remedial_duration_unit": "Weeks",
        "sessions_per_week": 2,
        "session_duration_minutes": 60,
        "delivery_mode": "In-Person / On-Campus",
        "require_hod_approval": true,
        "require_principal_approval": true,
        "update_only_after_approval": false
    }'::jsonb,
    notification_global_settings JSONB NOT NULL DEFAULT '{
        "enable_automated": true,
        "allow_multi_channel": true,
        "send_real_time": true,
        "allow_scheduled": true,
        "retry_on_failure": true,
        "max_retries": 3,
        "maintain_history": true,
        "default_send_time": "17:00",
        "timezone": "Asia/Kolkata",
        "quiet_hours_enabled": false,
        "quiet_start": "22:00",
        "quiet_end": "06:00",
        "channels": {"EMAIL": true, "SMS": true, "APP": true, "WHATSAPP": false}
    }'::jsonb,
    access_security_policies JSONB NOT NULL DEFAULT '{
        "enforce_rbac": true,
        "restrict_assigned_classes": true,
        "prevent_self_approval": true,
        "allow_temp_elevation": false,
        "log_permission_changes": true,
        "two_step_critical": true,
        "require_reason": true,
        "maintain_version_history": true,
        "notify_role_changes": true,
        "allow_time_bound": false
    }'::jsonb,
    audit_policies JSONB NOT NULL DEFAULT '{
        "enable_audit_logging": true,
        "log_config_changes": true,
        "log_marks_results_changes": true,
        "log_approvals_publications": true,
        "capture_failed_warnings": false,
        "retain_years": 5,
        "enable_export": true,
        "encrypt_secure": true
    }'::jsonb,
    version INTEGER NOT NULL DEFAULT 1,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (school_id, academic_year)
);

-- 4. Assessment Types Configuration (linked to existing system semantics & EXAM_CATEGORY / ASSESSMENT_TYPE)
CREATE TABLE IF NOT EXISTS public.ra_assessment_type_configs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    type_name VARCHAR(120) NOT NULL,
    type_code VARCHAR(60) NOT NULL,
    category VARCHAR(40) NOT NULL DEFAULT 'Summative' CHECK (category IN ('Formative', 'Summative', 'Co-Scholastic')),
    description TEXT DEFAULT '',
    icon_name VARCHAR(60) DEFAULT 'assignment',
    default_weightage NUMERIC(5,2) NOT NULL DEFAULT 10.00 CHECK (default_weightage >= 0 AND default_weightage <= 100),
    marks_entry_mode VARCHAR(40) NOT NULL DEFAULT 'NUMERICAL',
    calculation_mode VARCHAR(40) NOT NULL DEFAULT 'TOTAL',
    include_in_final BOOLEAN NOT NULL DEFAULT TRUE,
    all_classes BOOLEAN NOT NULL DEFAULT TRUE,
    all_subjects BOOLEAN NOT NULL DEFAULT TRUE,
    target_classes JSONB NOT NULL DEFAULT '[]'::jsonb,
    target_subjects JSONB NOT NULL DEFAULT '[]'::jsonb,
    allow_multiple_instances BOOLEAN NOT NULL DEFAULT TRUE,
    include_in_grade_calculation BOOLEAN NOT NULL DEFAULT TRUE,
    show_in_report_card BOOLEAN NOT NULL DEFAULT TRUE,
    allow_remarks BOOLEAN NOT NULL DEFAULT TRUE,
    require_moderation BOOLEAN NOT NULL DEFAULT TRUE,
    allow_revaluation BOOLEAN NOT NULL DEFAULT FALSE,
    default_max_marks NUMERIC(8,2) NOT NULL DEFAULT 100.00,
    default_passing_marks NUMERIC(8,2) NOT NULL DEFAULT 40.00,
    sort_order INTEGER NOT NULL DEFAULT 1,
    status VARCHAR(20) NOT NULL DEFAULT 'Active' CHECK (status IN ('Active', 'Inactive')),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (school_id, type_code)
);

-- 5. Unified Assessment Registry (bridges Exams, Work Assignments & Direct Assessments)
CREATE TABLE IF NOT EXISTS public.ra_assessments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    exam_id UUID REFERENCES public.exams(id) ON DELETE SET NULL,
    work_item_id UUID REFERENCES public.work_items(id) ON DELETE SET NULL,
    assessment_source VARCHAR(30) NOT NULL DEFAULT 'EXAM' CHECK (assessment_source IN ('EXAM', 'WORK_ASSIGNMENT', 'DIRECT')),
    assessment_code VARCHAR(60) NOT NULL,
    title VARCHAR(255) NOT NULL,
    assessment_type_code VARCHAR(60) NOT NULL DEFAULT 'TERM_EXAM',
    academic_year VARCHAR(50) NOT NULL DEFAULT '2026-27',
    term_code VARCHAR(40) NOT NULL DEFAULT 'TERM_1',
    class_id UUID REFERENCES public.academic_classes(id) ON DELETE SET NULL,
    class_name VARCHAR(120) NOT NULL,
    section_id UUID REFERENCES public.academic_sections(id) ON DELETE SET NULL,
    section_name VARCHAR(60) DEFAULT 'All',
    subject_id UUID REFERENCES public.subjects(id) ON DELETE SET NULL,
    subject_name VARCHAR(150) NOT NULL,
    max_marks NUMERIC(8,2) NOT NULL DEFAULT 100.00 CHECK (max_marks > 0),
    passing_marks NUMERIC(8,2) NOT NULL DEFAULT 40.00 CHECK (passing_marks >= 0),
    weightage_pct NUMERIC(5,2) NOT NULL DEFAULT 100.00 CHECK (weightage_pct >= 0 AND weightage_pct <= 100),
    assessment_date DATE DEFAULT CURRENT_DATE,
    evaluation_deadline TIMESTAMPTZ,
    instructions TEXT DEFAULT '',
    evaluation_method VARCHAR(40) NOT NULL DEFAULT 'NUMERICAL',
    assigned_evaluator_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    assigned_evaluator_name VARCHAR(200),
    evaluation_status VARCHAR(40) NOT NULL DEFAULT 'IN_PROGRESS'
        CHECK (evaluation_status IN ('DRAFT','IN_PROGRESS','SUBMITTED','VERIFICATION','MODERATION','APPROVED','RETURNED','CANCELLED','ARCHIVED')),
    moderation_status VARCHAR(40) NOT NULL DEFAULT 'PENDING'
        CHECK (moderation_status IN ('PENDING','IN_REVIEW','APPROVED','RETURNED','REJECTED')),
    visibility VARCHAR(30) NOT NULL DEFAULT 'INTERNAL',
    is_locked BOOLEAN NOT NULL DEFAULT FALSE,
    is_archived BOOLEAN NOT NULL DEFAULT FALSE,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_ra_assessments_exam ON public.ra_assessments(school_id, exam_id) WHERE exam_id IS NOT NULL AND is_archived = FALSE;
CREATE UNIQUE INDEX IF NOT EXISTS uq_ra_assessments_work ON public.ra_assessments(school_id, work_item_id) WHERE work_item_id IS NOT NULL AND is_archived = FALSE;
CREATE INDEX IF NOT EXISTS idx_ra_assessments_filter ON public.ra_assessments(school_id, academic_year, term_code, class_name, section_name, subject_name) WHERE is_archived = FALSE;

-- 6. Multi-Evaluator Assignments
CREATE TABLE IF NOT EXISTS public.ra_evaluator_assignments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    assessment_id UUID NOT NULL REFERENCES public.ra_assessments(id) ON DELETE CASCADE,
    evaluator_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    class_name VARCHAR(120),
    section_name VARCHAR(60),
    subject_id UUID REFERENCES public.subjects(id) ON DELETE SET NULL,
    deadline_at TIMESTAMPTZ,
    status VARCHAR(30) NOT NULL DEFAULT 'ASSIGNED' CHECK (status IN ('ASSIGNED','IN_PROGRESS','COMPLETED','OVERDUE','REASSIGNED')),
    notes TEXT DEFAULT '',
    assigned_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    assigned_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (assessment_id, evaluator_id)
);

-- 7. Student Marks & Evaluation Workspace
CREATE TABLE IF NOT EXISTS public.ra_student_marks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    assessment_id UUID NOT NULL REFERENCES public.ra_assessments(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    attendance_status VARCHAR(30) NOT NULL DEFAULT 'PRESENT'
        CHECK (attendance_status IN ('PRESENT','ABSENT','EXEMPTED','MEDICAL_LEAVE','MALPRACTICE')),
    theory_marks NUMERIC(8,2) NOT NULL DEFAULT 0.00 CHECK (theory_marks >= 0),
    practical_marks NUMERIC(8,2) NOT NULL DEFAULT 0.00 CHECK (practical_marks >= 0),
    internal_marks NUMERIC(8,2) NOT NULL DEFAULT 0.00 CHECK (internal_marks >= 0),
    obtained_marks NUMERIC(8,2),
    grace_marks NUMERIC(6,2) NOT NULL DEFAULT 0.00 CHECK (grace_marks >= 0),
    final_marks NUMERIC(8,2),
    max_marks NUMERIC(8,2) NOT NULL DEFAULT 100.00 CHECK (max_marks > 0),
    percentage NUMERIC(6,2),
    grade VARCHAR(20),
    grade_point NUMERIC(4,2),
    evaluation_status VARCHAR(40) NOT NULL DEFAULT 'PENDING'
        CHECK (evaluation_status IN ('PENDING','DRAFT','EVALUATED','SUBMITTED','MODERATION_CONFIRMED','RETURNED','LOCKED')),
    remarks TEXT DEFAULT '',
    rubric_scores JSONB NOT NULL DEFAULT '{}'::jsonb,
    evidence_url TEXT,
    is_locked BOOLEAN NOT NULL DEFAULT FALSE,
    entered_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    evaluated_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (assessment_id, student_id),
    CHECK (obtained_marks IS NULL OR obtained_marks >= 0),
    CHECK (final_marks IS NULL OR (final_marks >= 0 AND final_marks <= max_marks))
);
CREATE INDEX IF NOT EXISTS idx_ra_student_marks_lookup ON public.ra_student_marks(school_id, assessment_id, student_id);

-- 8. Mark Change History (Immutable trace for evaluation/gradebook/moderation/revaluation)
CREATE TABLE IF NOT EXISTS public.ra_mark_change_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    mark_id UUID NOT NULL REFERENCES public.ra_student_marks(id) ON DELETE CASCADE,
    assessment_id UUID NOT NULL REFERENCES public.ra_assessments(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    old_obtained_marks NUMERIC(8,2),
    new_obtained_marks NUMERIC(8,2),
    old_grace_marks NUMERIC(6,2),
    new_grace_marks NUMERIC(6,2),
    old_status VARCHAR(40),
    new_status VARCHAR(40),
    change_source VARCHAR(40) NOT NULL DEFAULT 'EVALUATION',
    reason TEXT DEFAULT '',
    approval_ref VARCHAR(100),
    changed_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    changed_by_name VARCHAR(200),
    changed_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ra_mark_history_mark ON public.ra_mark_change_history(mark_id, changed_at DESC);

-- 9. Weightage Configuration Matrix
CREATE TABLE IF NOT EXISTS public.ra_weightage_rules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    academic_year VARCHAR(50) NOT NULL DEFAULT '2026-27',
    term_code VARCHAR(40) NOT NULL DEFAULT 'ALL',
    class_name VARCHAR(120) NOT NULL DEFAULT 'All Classes',
    subject_name VARCHAR(150) NOT NULL DEFAULT 'All Subjects',
    assessment_type_code VARCHAR(60) NOT NULL,
    assessment_label VARCHAR(150) NOT NULL,
    weightage_pct NUMERIC(5,2) NOT NULL DEFAULT 10.00 CHECK (weightage_pct >= 0 AND weightage_pct <= 100),
    max_marks NUMERIC(8,2) NOT NULL DEFAULT 100.00 CHECK (max_marks > 0),
    min_passing_pct NUMERIC(5,2) NOT NULL DEFAULT 40.00 CHECK (min_passing_pct >= 0 AND min_passing_pct <= 100),
    grace_marks_cap NUMERIC(5,2) NOT NULL DEFAULT 5.00 CHECK (grace_marks_cap >= 0),
    rounding_method VARCHAR(30) NOT NULL DEFAULT 'NEAREST',
    missing_policy VARCHAR(40) NOT NULL DEFAULT 'EXCLUDE_EXEMPTED',
    is_included BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 1,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ra_weightage_scope ON public.ra_weightage_rules(school_id, academic_year, term_code, class_name, subject_name);

-- 10. Moderation & Approval Workflows + Action Log
CREATE TABLE IF NOT EXISTS public.ra_moderation_workflows (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    workflow_name VARCHAR(150) NOT NULL,
    applicable_types JSONB NOT NULL DEFAULT '["UNIT_TEST","TERM_EXAM","ASSIGNMENT","PRACTICAL","PROJECT"]'::jsonb,
    stages_json JSONB NOT NULL DEFAULT '[
        {"order":1,"stage":"EVALUATION","label":"Evaluation (Teacher)","roles":["teacher"],"permissions":"Enter marks, submit for moderation","sla_days":5},
        {"order":2,"stage":"MODERATION","label":"Moderation (HOD / Coordinator)","roles":["hod","teacher_admin"],"permissions":"Review marks, verify, return for correction","sla_days":3},
        {"order":3,"stage":"APPROVAL","label":"Approval (Principal)","roles":["principal","admin"],"permissions":"Final approval, authorize publication","sla_days":2},
        {"order":4,"stage":"PUBLICATION","label":"Publication (Results)","roles":["admin","super_admin"],"permissions":"Publish approved results, create version","sla_days":1}
    ]'::jsonb,
    applicable_scope JSONB NOT NULL DEFAULT '{"all_classes":true,"all_subjects":true,"all_terms":true}'::jsonb,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (school_id, workflow_name)
);

CREATE TABLE IF NOT EXISTS public.ra_approval_actions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    entity_type VARCHAR(50) NOT NULL DEFAULT 'ASSESSMENT',
    entity_id UUID NOT NULL,
    stage_code VARCHAR(40) NOT NULL DEFAULT 'MODERATION',
    action VARCHAR(40) NOT NULL CHECK (action IN ('SUBMIT','REVIEW','APPROVE','RETURN','REJECT','FINALIZE','DELEGATE','ESCALATE','REOPEN')),
    remarks TEXT NOT NULL DEFAULT '',
    actor_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    actor_name VARCHAR(200),
    actor_role VARCHAR(60),
    delegated_to_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ra_approval_entity ON public.ra_approval_actions(school_id, entity_type, entity_id, created_at DESC);

-- 11. Versioned Student Results & Immutable Version Snapshots
CREATE TABLE IF NOT EXISTS public.ra_student_results (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    academic_year VARCHAR(50) NOT NULL DEFAULT '2026-27',
    term_code VARCHAR(40) NOT NULL DEFAULT 'TERM_1',
    assessment_type_code VARCHAR(60) NOT NULL DEFAULT 'ALL',
    class_name VARCHAR(120) NOT NULL,
    section_name VARCHAR(60) DEFAULT 'A',
    total_max_marks NUMERIC(10,2) NOT NULL DEFAULT 0.00,
    total_obtained_marks NUMERIC(10,2) NOT NULL DEFAULT 0.00,
    percentage NUMERIC(6,2) NOT NULL DEFAULT 0.00,
    grade VARCHAR(20) NOT NULL DEFAULT 'N/A',
    grade_point NUMERIC(4,2) NOT NULL DEFAULT 0.00,
    cgpa NUMERIC(4,2) NOT NULL DEFAULT 0.00,
    result_status VARCHAR(30) NOT NULL DEFAULT 'PASS' CHECK (result_status IN ('PASS','FAIL','DISTINCTION','COMPARTMENT','WITHHELD')),
    promotion_status VARCHAR(40) NOT NULL DEFAULT 'ELIGIBLE',
    class_rank INTEGER,
    section_rank INTEGER,
    attendance_pct NUMERIC(5,2),
    subject_breakdown JSONB NOT NULL DEFAULT '[]'::jsonb,
    calculation_config_snapshot JSONB NOT NULL DEFAULT '{}'::jsonb,
    grading_scheme_id UUID REFERENCES public.exam_grading_schemes(id) ON DELETE SET NULL,
    grading_scheme_version INTEGER NOT NULL DEFAULT 1,
    approval_status VARCHAR(30) NOT NULL DEFAULT 'DRAFT' CHECK (approval_status IN ('DRAFT','MODERATED','APPROVED','PUBLISHED','REVISED','REVOKED')),
    is_published BOOLEAN NOT NULL DEFAULT FALSE,
    is_locked BOOLEAN NOT NULL DEFAULT FALSE,
    current_version_no INTEGER NOT NULL DEFAULT 1,
    teacher_remarks TEXT DEFAULT '',
    published_at TIMESTAMPTZ,
    published_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (school_id, student_id, academic_year, term_code, assessment_type_code)
);
CREATE INDEX IF NOT EXISTS idx_ra_results_query ON public.ra_student_results(school_id, academic_year, term_code, class_name, section_name, is_published);

CREATE TABLE IF NOT EXISTS public.ra_student_result_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    result_id UUID NOT NULL REFERENCES public.ra_student_results(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    version_no INTEGER NOT NULL,
    total_max_marks NUMERIC(10,2) NOT NULL,
    total_obtained_marks NUMERIC(10,2) NOT NULL,
    percentage NUMERIC(6,2) NOT NULL,
    grade VARCHAR(20) NOT NULL,
    grade_point NUMERIC(4,2) NOT NULL,
    result_status VARCHAR(30) NOT NULL,
    class_rank INTEGER,
    subject_breakdown JSONB NOT NULL DEFAULT '[]'::jsonb,
    calculation_config_snapshot JSONB NOT NULL DEFAULT '{}'::jsonb,
    revision_reason TEXT NOT NULL DEFAULT 'Initial calculation',
    approval_ref VARCHAR(100),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (result_id, version_no)
);

-- 12. Result Publication Batches & Idempotent Dispatch Logs
CREATE TABLE IF NOT EXISTS public.ra_publication_batches (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    publication_code VARCHAR(50) NOT NULL,
    title VARCHAR(255) NOT NULL,
    academic_year VARCHAR(50) NOT NULL DEFAULT '2026-27',
    term_code VARCHAR(40) NOT NULL DEFAULT 'TERM_1',
    assessment_type_code VARCHAR(60) NOT NULL DEFAULT 'TERM_EXAM',
    target_classes JSONB NOT NULL DEFAULT '[]'::jsonb,
    target_sections JSONB NOT NULL DEFAULT '[]'::jsonb,
    target_subjects JSONB NOT NULL DEFAULT '[]'::jsonb,
    publish_scope VARCHAR(30) NOT NULL DEFAULT 'ALL' CHECK (publish_scope IN ('ALL','EVALUATED_ONLY','SELECTED')),
    visibility_config JSONB NOT NULL DEFAULT '{"students":true,"parents":true,"teachers":true}'::jsonb,
    publish_items_config JSONB NOT NULL DEFAULT '{"marks":true,"grades":true,"rank":true,"remarks":true,"attendance":true,"co_scholastic":false,"generate_pdf":true,"update_gradebook":true,"update_history":true,"allow_download":true,"lock_marks":true}'::jsonb,
    notification_config JSONB NOT NULL DEFAULT '{"notify_students":true,"notify_parents":true,"notify_class_teacher":true,"send_report_link":true,"custom_message":""}'::jsonb,
    validation_snapshot JSONB NOT NULL DEFAULT '{}'::jsonb,
    scheduled_at TIMESTAMPTZ,
    published_at TIMESTAMPTZ,
    published_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    published_by_name VARCHAR(200),
    approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    status VARCHAR(30) NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT','VALIDATED','SCHEDULED','PUBLISHED','FAILED','CANCELLED','REVOKED')),
    total_students INTEGER NOT NULL DEFAULT 0,
    published_count INTEGER NOT NULL DEFAULT 0,
    failed_count INTEGER NOT NULL DEFAULT 0,
    revision_count INTEGER NOT NULL DEFAULT 0,
    notifications_dispatched BOOLEAN NOT NULL DEFAULT FALSE,
    idempotency_key VARCHAR(128),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (school_id, publication_code)
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_ra_pub_idempotency ON public.ra_publication_batches(school_id, idempotency_key) WHERE idempotency_key IS NOT NULL;

-- 13. Revaluation & Appeal Requests (integrated with student_fee_invoices)
CREATE TABLE IF NOT EXISTS public.ra_revaluation_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    request_no VARCHAR(50) NOT NULL,
    academic_year VARCHAR(50) NOT NULL DEFAULT '2026-27',
    term_code VARCHAR(40) NOT NULL DEFAULT 'TERM_1',
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    assessment_id UUID REFERENCES public.ra_assessments(id) ON DELETE SET NULL,
    result_id UUID REFERENCES public.ra_student_results(id) ON DELETE SET NULL,
    subject_id UUID REFERENCES public.subjects(id) ON DELETE SET NULL,
    subject_name VARCHAR(150) NOT NULL,
    class_name VARCHAR(120) NOT NULL,
    section_name VARCHAR(60) DEFAULT 'A',
    exam_label VARCHAR(200) NOT NULL DEFAULT 'Term Exam',
    request_type VARCHAR(40) NOT NULL DEFAULT 'REVALUATION',
    original_marks NUMERIC(8,2) NOT NULL DEFAULT 0.00,
    revised_marks NUMERIC(8,2),
    max_marks NUMERIC(8,2) NOT NULL DEFAULT 100.00,
    reason TEXT NOT NULL,
    supporting_doc_url TEXT,
    answer_script_url TEXT,
    fee_amount NUMERIC(10,2) NOT NULL DEFAULT 0.00,
    fee_invoice_id UUID REFERENCES public.student_fee_invoices(id) ON DELETE SET NULL,
    payment_status VARCHAR(30) NOT NULL DEFAULT 'WAIVED' CHECK (payment_status IN ('WAIVED','PENDING','PAID','REFUNDED')),
    assigned_reviewer_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    assigned_reviewer_name VARCHAR(200),
    reviewer_remarks TEXT DEFAULT '',
    decision VARCHAR(30) CHECK (decision IN ('NO_CHANGE','MARKS_UPDATED','GRADE_UPDATED','REJECTED')),
    status VARCHAR(30) NOT NULL DEFAULT 'UNDER_REVIEW' CHECK (status IN ('SUBMITTED','UNDER_REVIEW','RETURNED','APPROVED','REJECTED','ESCALATED')),
    submitted_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    submitted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    reviewed_at TIMESTAMPTZ,
    approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    approved_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (school_id, request_no)
);
CREATE INDEX IF NOT EXISTS idx_ra_reval_school_status ON public.ra_revaluation_requests(school_id, academic_year, status);

-- 14. Remedial & Improvement Programs + Student Interventions
CREATE TABLE IF NOT EXISTS public.ra_remedial_programs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    program_type VARCHAR(40) NOT NULL DEFAULT 'REMEDIAL',
    title VARCHAR(200) NOT NULL,
    purpose TEXT DEFAULT '',
    academic_year VARCHAR(50) NOT NULL DEFAULT '2026-27',
    term_code VARCHAR(40) NOT NULL DEFAULT 'TERM_1',
    class_name VARCHAR(120) DEFAULT 'All Classes',
    subject_name VARCHAR(150) DEFAULT 'All Subjects',
    teacher_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    duration_weeks INTEGER NOT NULL DEFAULT 4,
    sessions_per_week INTEGER NOT NULL DEFAULT 2,
    delivery_mode VARCHAR(60) DEFAULT 'In-Person / On-Campus',
    status VARCHAR(30) NOT NULL DEFAULT 'Active' CHECK (status IN ('Active','Draft','Completed','Archived')),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.ra_remedial_assignments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    program_id UUID NOT NULL REFERENCES public.ra_remedial_programs(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    subject_name VARCHAR(150) NOT NULL,
    original_marks NUMERIC(8,2),
    improved_marks NUMERIC(8,2),
    max_marks NUMERIC(8,2) DEFAULT 100.00,
    improvement_assessment_id UUID REFERENCES public.ra_assessments(id) ON DELETE SET NULL,
    sessions_total INTEGER NOT NULL DEFAULT 8,
    sessions_attended INTEGER NOT NULL DEFAULT 0,
    status VARCHAR(30) NOT NULL DEFAULT 'IDENTIFIED' CHECK (status IN ('IDENTIFIED','ASSIGNED','IN_PROGRESS','ASSESSMENT_SCHEDULED','EVALUATED','APPROVED','COMPLETED')),
    remarks TEXT DEFAULT '',
    approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (program_id, student_id, subject_name)
);

-- 15. Report Templates & Immutable Versions
CREATE TABLE IF NOT EXISTS public.ra_report_templates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    template_name VARCHAR(160) NOT NULL,
    report_type VARCHAR(80) NOT NULL DEFAULT 'Report Card',
    format VARCHAR(20) NOT NULL DEFAULT 'PDF' CHECK (format IN ('PDF','EXCEL','BOTH')),
    layout VARCHAR(20) NOT NULL DEFAULT 'Portrait' CHECK (layout IN ('Portrait','Landscape')),
    paper_size VARCHAR(20) NOT NULL DEFAULT 'A4',
    header_style VARCHAR(80) NOT NULL DEFAULT 'With Institution Logo',
    footer_style VARCHAR(80) NOT NULL DEFAULT 'With Page Number',
    branding_config JSONB NOT NULL DEFAULT '{"logo_url":"","header_text":"","footer_text":"This is a computer generated report.","primary_color":"#1E40AF","accent_color":"#7C3AED","font_family":"Roboto","font_size":"Default","watermark":false,"qr_code":true}'::jsonb,
    content_options JSONB NOT NULL DEFAULT '{"student_details":true,"subject_marks":true,"total_percentage":true,"grade_gp":true,"remarks":true,"attendance_summary":true,"performance_graph":true,"class_rank":true,"section_rank":false,"school_rank":false,"term_comparison":true,"remedial_status":false,"co_scholastic":false}'::jsonb,
    rules_config JSONB NOT NULL DEFAULT '{"default_period":"By Term","include_assessments":"All (as per weightage)","marks_display":"Obtained & Maximum","grade_display":"Grade & Grade Point","rounding":"As per Grading Rule","decimal_places":2,"classes":"All Classes","subjects":"All Subjects","terms":"All Terms","internal_assessments":true,"term_exams":true,"improvement_exams":false}'::jsonb,
    version_label VARCHAR(30) NOT NULL DEFAULT 'v2.1 (Active)',
    version_no INTEGER NOT NULL DEFAULT 1,
    status VARCHAR(20) NOT NULL DEFAULT 'Active' CHECK (status IN ('Active','Draft','Inactive')),
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.ra_report_template_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    template_id UUID NOT NULL REFERENCES public.ra_report_templates(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    version_no INTEGER NOT NULL,
    version_label VARCHAR(40) NOT NULL,
    snapshot_json JSONB NOT NULL,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (template_id, version_no)
);

-- 16. Notification Rules (integrated with existing public.notifications)
CREATE TABLE IF NOT EXISTS public.ra_notification_rules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    event_trigger VARCHAR(80) NOT NULL,
    category VARCHAR(50) NOT NULL DEFAULT 'Evaluation',
    channels JSONB NOT NULL DEFAULT '["EMAIL","APP"]'::jsonb,
    recipient_groups JSONB NOT NULL DEFAULT '["STUDENT","PARENT"]'::jsonb,
    template_name VARCHAR(150) NOT NULL,
    subject_template VARCHAR(255) NOT NULL,
    message_template TEXT NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'Active' CHECK (status IN ('Active','Draft','Inactive')),
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (school_id, event_trigger)
);

-- 17. Role Permissions Matrix & Scope Extensions (integrated with app_roles)
CREATE TABLE IF NOT EXISTS public.ra_role_scopes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    role_name VARCHAR(60) NOT NULL,
    display_name VARCHAR(150) NOT NULL,
    role_type VARCHAR(40) NOT NULL DEFAULT 'Academic',
    permission_group VARCHAR(120) NOT NULL DEFAULT 'Teacher - Assessment',
    role_scope VARCHAR(120) NOT NULL DEFAULT 'Own Classes & Subjects',
    description TEXT DEFAULT '',
    permissions_matrix JSONB NOT NULL DEFAULT '{}'::jsonb,
    data_scope JSONB NOT NULL DEFAULT '{"classes":"Assigned Classes","subjects":"Assigned Subjects","campuses":"All Campuses","sections":"Assigned Sections","terms":"Current & Active Terms","students":"Own Class Students"}'::jsonb,
    is_system BOOLEAN NOT NULL DEFAULT FALSE,
    status VARCHAR(20) NOT NULL DEFAULT 'Active' CHECK (status IN ('Active','Draft','Inactive')),
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (school_id, role_name)
);
