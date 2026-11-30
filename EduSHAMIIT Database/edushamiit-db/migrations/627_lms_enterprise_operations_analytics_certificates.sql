-- ============================================================================
-- Migration 627: Enterprise LMS Operations, Work Management Assignments Bridge,
-- Enrolments Lifecycle, 7 Independent Progress & Reporting Analytics Engines,
-- Completion & Certificates Engine, and Full Discussions & Q&A System.
-- Strictly reuses existing ERP tables (`work_items`, `work_homework_submissions`,
-- `work_item_assignees`, `lms_course_enrollments`, `lms_discussions`,
-- `ra_report_templates`, `lookup_keys`/`lookup_values`, `enterprise_audit_logs`).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Schema Extensions on Existing Business Entities (No Duplicate Tables)
-- ----------------------------------------------------------------------------

-- 1a. Extend public.work_items so LMS Assignments are powered directly by ERP Work Management
ALTER TABLE public.work_items
    ADD COLUMN IF NOT EXISTS course_id UUID REFERENCES public.courses(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS chapter_id UUID REFERENCES public.course_chapters(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS topic_id UUID REFERENCES public.course_topics(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS assignment_type_code TEXT,
    ADD COLUMN IF NOT EXISTS assignment_mode_code TEXT DEFAULT 'mandatory',
    ADD COLUMN IF NOT EXISTS publication_status TEXT DEFAULT 'published',
    ADD COLUMN IF NOT EXISTS scheduled_publish_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS grace_period_hours INT DEFAULT 0,
    ADD COLUMN IF NOT EXISTS allow_late_submission BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS max_attempts INT DEFAULT 1,
    ADD COLUMN IF NOT EXISTS estimated_minutes INT DEFAULT 45,
    ADD COLUMN IF NOT EXISTS learning_outcomes JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS submission_rules_json JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS evaluation_rules_json JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS xp_rules_json JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS target_section_ids UUID[] DEFAULT '{}'::uuid[],
    ADD COLUMN IF NOT EXISTS target_student_ids UUID[] DEFAULT '{}'::uuid[],
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS idx_work_items_lms_course ON public.work_items(school_id, course_id) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_work_items_lms_type ON public.work_items(school_id, work_type, publication_status) WHERE deleted_at IS NULL;

-- 1b. Extend public.work_homework_submissions for attempts, links, late flags & XP tracking
ALTER TABLE public.work_homework_submissions
    ADD COLUMN IF NOT EXISTS attempt_number INT DEFAULT 1,
    ADD COLUMN IF NOT EXISTS submission_link TEXT,
    ADD COLUMN IF NOT EXISTS is_late BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS xp_awarded BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS xp_amount INT DEFAULT 0;

-- 1c. Sync any legacy lms_teacher_assignments rows into public.work_items once cleanly
INSERT INTO public.work_items (
    id, school_id, board_id, item_number, title, description, work_type, priority, status,
    category, class_id, section_id, subject_id, is_class_wide, max_marks,
    start_date, due_date, academic_session, assignment_mode, xp_reward,
    course_id, topic_id, assignment_type_code, assignment_mode_code, publication_status,
    target_student_ids, reporter_id, created_by, updated_by, created_at, updated_at, deleted_at
)
SELECT
    ta.id,
    ta.school_id,
    COALESCE(
        (SELECT wb.id FROM public.work_boards wb WHERE wb.school_id = ta.school_id AND wb.code = 'ACB' LIMIT 1),
        (SELECT wb.id FROM public.work_boards wb WHERE wb.school_id = ta.school_id LIMIT 1)
    ) AS board_id,
    'LMS-' || UPPER(RIGHT(REPLACE(ta.id::TEXT, '-', ''), 10)),
    ta.title,
    ta.instructions,
    'ASSIGNMENT',
    CASE UPPER(COALESCE(ta.priority, 'MEDIUM'))
        WHEN 'NORMAL' THEN 'MEDIUM'
        WHEN 'CRITICAL' THEN 'CRITICAL'
        WHEN 'URGENT' THEN 'URGENT'
        WHEN 'HIGH' THEN 'HIGH'
        WHEN 'LOW' THEN 'LOW'
        ELSE 'MEDIUM'
    END,
    CASE LOWER(COALESCE(ta.publication_status, 'published'))
        WHEN 'draft' THEN 'NEW'
        WHEN 'archived' THEN 'COMPLETED'
        ELSE 'ACTIVE'
    END,
    'ACADEMIC',
    ta.class_id,
    ta.section_id,
    c.subject_id,
    (COALESCE(array_length(ta.target_student_ids, 1), 0) = 0),
    100,
    COALESCE(ta.start_date::DATE, ta.created_at::DATE),
    ta.due_date::DATE,
    COALESCE(ta.academic_session, '2026-27'),
    CASE WHEN COALESCE(array_length(ta.target_student_ids, 1), 0) > 0 THEN 'INDIVIDUAL' ELSE 'CLASS_SECTION' END,
    COALESCE(ta.xp_reward, 60),
    ta.course_id,
    ta.topic_id,
    'WORKSHEET',
    LOWER(COALESCE(ta.requirement_type, 'mandatory')),
    LOWER(COALESCE(ta.publication_status, 'published')),
    COALESCE(ta.target_student_ids, '{}'::uuid[]),
    ta.teacher_id,
    ta.created_by,
    ta.updated_by,
    ta.created_at,
    ta.updated_at,
    ta.deleted_at
FROM public.lms_teacher_assignments ta
LEFT JOIN public.courses c ON c.id = ta.course_id
WHERE EXISTS (SELECT 1 FROM public.work_boards wb WHERE wb.school_id = ta.school_id)
ON CONFLICT DO NOTHING;

-- 1d. Extend public.lms_course_enrollments for full lifecycle & status support
ALTER TABLE public.lms_course_enrollments
    ADD COLUMN IF NOT EXISTS enrollment_type TEXT DEFAULT 'manual',
    ADD COLUMN IF NOT EXISTS suspended_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS suspended_reason TEXT,
    ADD COLUMN IF NOT EXISTS expired_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS updated_by UUID;

ALTER TABLE public.lms_course_enrollments
    DROP CONSTRAINT IF EXISTS lms_course_enrollments_status_check;

ALTER TABLE public.lms_course_enrollments
    ADD CONSTRAINT lms_course_enrollments_status_check
    CHECK (status IN ('active', 'completed', 'dropped', 'suspended', 'archived', 'pending', 'expired', 'removed'));

ALTER TABLE public.lms_course_enrollments
    DROP CONSTRAINT IF EXISTS lms_course_enrollments_enrollment_source_check;

ALTER TABLE public.lms_course_enrollments
    ADD CONSTRAINT lms_course_enrollments_enrollment_source_check
    CHECK (enrollment_source IN ('self', 'teacher_assigned', 'class_auto', 'admin', 'bulk_import'));

-- Backfill enrollment_type cleanly from enrollment_source
UPDATE public.lms_course_enrollments
SET enrollment_type = CASE LOWER(COALESCE(enrollment_source, 'manual'))
    WHEN 'class_auto' THEN 'automatic'
    WHEN 'bulk_import' THEN 'bulk_import'
    WHEN 'self' THEN 'self'
    ELSE 'manual'
END
WHERE enrollment_type IS NULL OR enrollment_type = 'manual';

-- 1e. Extend public.lms_discussions for enterprise moderation, class/subject scoping & views
ALTER TABLE public.lms_discussions
    ADD COLUMN IF NOT EXISTS discussion_type TEXT DEFAULT 'general',
    ADD COLUMN IF NOT EXISTS subject_id UUID,
    ADD COLUMN IF NOT EXISTS chapter_id UUID REFERENCES public.course_chapters(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS class_id UUID REFERENCES public.academic_classes(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS section_id UUID REFERENCES public.academic_sections(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS views_count INT DEFAULT 0,
    ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'open',
    ADD COLUMN IF NOT EXISTS is_locked BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS tags TEXT[] DEFAULT '{}'::text[],
    ADD COLUMN IF NOT EXISTS attachments JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS resolved_by UUID,
    ADD COLUMN IF NOT EXISTS resolved_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS moderation_notes TEXT;

UPDATE public.lms_discussions
SET discussion_type = CASE WHEN LOWER(COALESCE(post_kind, 'discussion')) = 'qa' THEN 'doubt_qa' ELSE 'general' END,
    status = CASE WHEN is_answered THEN 'resolved' ELSE 'open' END
WHERE discussion_type IS NULL OR discussion_type = 'general';

-- 1f. Extend public.courses with Certificate Eligibility Rules & Template link
ALTER TABLE public.courses
    ADD COLUMN IF NOT EXISTS certificate_eligibility_rules JSONB DEFAULT '{"min_completion_pct":100,"require_quizzes":true,"require_assignments":false,"min_score_pct":0,"min_xp":0}'::jsonb,
    ADD COLUMN IF NOT EXISTS certificate_template_id UUID REFERENCES public.ra_report_templates(id) ON DELETE SET NULL;

-- 1g. Create public.lms_certificates (links lms_course_enrollments + ra_report_templates)
CREATE TABLE IF NOT EXISTS public.lms_certificates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    enrollment_id UUID REFERENCES public.lms_course_enrollments(id) ON DELETE SET NULL,
    template_id UUID REFERENCES public.ra_report_templates(id) ON DELETE SET NULL,
    certificate_number TEXT NOT NULL UNIQUE,
    verification_token TEXT NOT NULL UNIQUE,
    certificate_title TEXT NOT NULL,
    completion_pct NUMERIC(5,2) NOT NULL DEFAULT 100.00,
    final_score_pct NUMERIC(5,2) DEFAULT 0.00,
    xp_earned INT DEFAULT 0,
    eligibility_snapshot JSONB NOT NULL DEFAULT '{}'::jsonb,
    status TEXT NOT NULL DEFAULT 'issued' CHECK (status IN ('issued', 'pending_approval', 'revoked', 'expired')),
    issued_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    issued_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    expires_at TIMESTAMPTZ,
    revoked_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    revoked_at TIMESTAMPTZ,
    revoke_reason TEXT,
    download_count INT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_lms_certificates_school_course ON public.lms_certificates(school_id, course_id, status) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_lms_certificates_student ON public.lms_certificates(school_id, student_id) WHERE deleted_at IS NULL;

-- ----------------------------------------------------------------------------
-- 2. Seed Missing LMS Operational Lookups into Centralized lookup_keys/values
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    v_sch RECORD;
    v_key_id UUID;
BEGIN
    FOR v_sch IN SELECT id FROM public.schools LOOP
        -- LMS_DISCUSSION_TYPE
        INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, status)
        VALUES (v_sch.id, 'LMS Discussion Type', 'LMS_DISCUSSION_TYPE', 'Discussion & Q&A categories', 'SYSTEM', 'ACTIVE')
        ON CONFLICT (school_id, key_code) WHERE deleted_at IS NULL DO NOTHING;
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_sch.id AND key_code = 'LMS_DISCUSSION_TYPE' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NOT NULL THEN
            INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, sort_order, status) VALUES
                (v_key_id, v_sch.id, 'General Discussion', 'general', 1, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Doubt / Q&A', 'doubt_qa', 2, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Assignment Discussion', 'assignment', 3, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Project Discussion', 'project', 4, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Lesson Discussion', 'lesson', 5, 'ACTIVE')
            ON CONFLICT (lookup_key_id, value_code) WHERE deleted_at IS NULL DO NOTHING;
        END IF;

        -- LMS_DISCUSSION_STATUS
        INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, status)
        VALUES (v_sch.id, 'LMS Discussion Status', 'LMS_DISCUSSION_STATUS', 'Thread status values', 'SYSTEM', 'ACTIVE')
        ON CONFLICT (school_id, key_code) WHERE deleted_at IS NULL DO NOTHING;
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_sch.id AND key_code = 'LMS_DISCUSSION_STATUS' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NOT NULL THEN
            INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, sort_order, status) VALUES
                (v_key_id, v_sch.id, 'Open', 'open', 1, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Pending Moderation', 'pending_moderation', 2, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Resolved', 'resolved', 3, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Closed', 'closed', 4, 'ACTIVE')
            ON CONFLICT (lookup_key_id, value_code) WHERE deleted_at IS NULL DO NOTHING;
        END IF;

        -- LMS_ENROLMENT_STATUS
        INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, status)
        VALUES (v_sch.id, 'LMS Enrolment Status', 'LMS_ENROLMENT_STATUS', 'Learner enrolment lifecycle statuses', 'SYSTEM', 'ACTIVE')
        ON CONFLICT (school_id, key_code) WHERE deleted_at IS NULL DO NOTHING;
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_sch.id AND key_code = 'LMS_ENROLMENT_STATUS' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NOT NULL THEN
            INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, sort_order, status) VALUES
                (v_key_id, v_sch.id, 'Active', 'active', 1, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Pending', 'pending', 2, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Completed', 'completed', 3, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Suspended', 'suspended', 4, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Removed', 'removed', 5, 'ACTIVE')
            ON CONFLICT (lookup_key_id, value_code) WHERE deleted_at IS NULL DO NOTHING;
        END IF;

        -- LMS_ENROLMENT_TYPE
        INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, status)
        VALUES (v_sch.id, 'LMS Enrolment Type', 'LMS_ENROLMENT_TYPE', 'Learner enrolment source methods', 'SYSTEM', 'ACTIVE')
        ON CONFLICT (school_id, key_code) WHERE deleted_at IS NULL DO NOTHING;
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_sch.id AND key_code = 'LMS_ENROLMENT_TYPE' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NOT NULL THEN
            INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, sort_order, status) VALUES
                (v_key_id, v_sch.id, 'Automatic', 'automatic', 1, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Manual', 'manual', 2, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Bulk Import', 'bulk_import', 3, 'ACTIVE'),
                (v_key_id, v_sch.id, 'Self Enrolled', 'self', 4, 'ACTIVE')
            ON CONFLICT (lookup_key_id, value_code) WHERE deleted_at IS NULL DO NOTHING;
        END IF;
    END LOOP;
END $$;


-- ----------------------------------------------------------------------------
-- 3. Extend fn_lms_get_filter_options with New Lookups (preserving all existing keys)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lms_get_filter_options(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_categories JSONB;
    v_levels JSONB;
    v_lesson_types JSONB;
    v_languages JSONB;
    v_statuses JSONB;
    v_assign_types JSONB;
    v_priorities JSONB;
    v_completion_criteria JSONB;
    v_interactive_types JSONB;
    v_visibilities JSONB;
    v_academic_sessions JSONB;
    v_departments JSONB;
    v_resource_types JSONB;
    v_question_types JSONB;
    v_question_difficulties JSONB;
    v_discussion_types JSONB;
    v_discussion_statuses JSONB;
    v_enrolment_statuses JSONB;
    v_enrolment_types JSONB;
    v_subjects JSONB;
    v_classes JSONB;
    v_sections JSONB;
    v_instructors JSONB;
    v_courses JSONB;
    v_cert_templates JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name, 'description', lv.description) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_categories FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_COURSE_CATEGORY' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name, 'description', lv.description) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_levels FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_LEARNING_LEVEL' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_lesson_types FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_LESSON_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_languages FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'QUESTION_LANGUAGE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_statuses FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_COURSE_STATUS' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_assign_types FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_ASSIGNMENT_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_priorities FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'PRIORITY_LEVEL' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_completion_criteria FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_COMPLETION_CRITERIA' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_interactive_types FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_INTERACTIVE_CONTENT_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_visibilities FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_COURSE_VISIBILITY' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(DISTINCT jsonb_build_object('code', lv.value_name, 'label', lv.value_name)), '[]'::jsonb)
    INTO v_academic_sessions FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'ACADEMIC_YEAR' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_departments FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'DEPARTMENT' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_resource_types FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LEARNING_RESOURCE_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_question_types FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'QUESTION_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_question_difficulties FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'QUESTION_DIFFICULTY' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_discussion_types FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_DISCUSSION_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_discussion_statuses FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_DISCUSSION_STATUS' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_enrolment_statuses FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_ENROLMENT_STATUS' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_enrolment_types FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_ENROLMENT_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(s_row ORDER BY s_row->>'name'), '[]'::jsonb)
    INTO v_subjects
    FROM (
        SELECT DISTINCT ON (COALESCE(asub.name, s.name))
            jsonb_build_object(
                'id', COALESCE(asub.id, s.id),
                'name', COALESCE(asub.name, s.name),
                'code', COALESCE(asub.code, UPPER(LEFT(s.name, 4))),
                'color', COALESCE(asub.color, s.color, '#4F46E5'),
                'icon', COALESCE(asub.icon, s.icon, 'book'),
                'course_count', (
                    SELECT COUNT(*)::INT FROM public.courses c
                    WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
                      AND LOWER(COALESCE(c.publication_status, 'published')) = 'published'
                      AND (c.subject_id = COALESCE(asub.id, s.id) OR c.academic_subject_id = COALESCE(asub.id, s.id))
                )
            ) AS s_row
        FROM public.subjects s
        FULL OUTER JOIN public.academic_subjects asub ON asub.id = s.id
        WHERE COALESCE(asub.school_id, s.school_id) = p_school_id AND (asub.deleted_at IS NULL)
        ORDER BY COALESCE(asub.name, s.name), (asub.id IS NOT NULL) DESC
    ) subq;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', ac.id, 'name', ac.name, 'code', ac.code, 'academic_year', ac.academic_year) ORDER BY ac.display_order, ac.name), '[]'::jsonb)
    INTO v_classes FROM public.academic_classes ac
    WHERE ac.school_id = p_school_id AND ac.deleted_at IS NULL AND UPPER(COALESCE(ac.status, 'ACTIVE')) = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', sec.id, 'class_id', sec.class_id, 'name', sec.name, 'code', sec.code) ORDER BY sec.display_order, sec.name), '[]'::jsonb)
    INTO v_sections FROM public.academic_sections sec
    WHERE sec.school_id = p_school_id AND sec.deleted_at IS NULL AND UPPER(COALESCE(sec.status, 'ACTIVE')) = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', pr.id, 'name', pr.full_name, 'role', pr.role) ORDER BY pr.full_name), '[]'::jsonb)
    INTO v_instructors FROM public.profiles pr
    WHERE pr.school_id = p_school_id AND LOWER(COALESCE(pr.role, '')) IN ('teacher', 'admin', 'super_admin', 'principal', 'coordinator', 'hod', 'staff');

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id, 'title', c.title, 'subject_id', c.subject_id, 'class_id', c.class_id,
        'enable_certificates', COALESCE(c.enable_certificates, FALSE),
        'certificate_eligibility_rules', COALESCE(c.certificate_eligibility_rules, '{}'::jsonb)
    ) ORDER BY c.title), '[]'::jsonb)
    INTO v_courses FROM public.courses c
    WHERE c.school_id = p_school_id AND c.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', rt.id, 'name', rt.template_name, 'category', rt.document_category
    ) ORDER BY rt.template_name), '[]'::jsonb)
    INTO v_cert_templates FROM public.ra_report_templates rt
    WHERE rt.school_id = p_school_id AND rt.deleted_at IS NULL
      AND UPPER(COALESCE(rt.document_category, '')) LIKE '%CERTIFICATE%';

    RETURN jsonb_build_object(
        'categories', v_categories,
        'levels', v_levels,
        'lesson_types', v_lesson_types,
        'languages', v_languages,
        'publication_statuses', v_statuses,
        'assignment_types', v_assign_types,
        'priorities', v_priorities,
        'completion_criteria', v_completion_criteria,
        'interactive_types', v_interactive_types,
        'visibilities', v_visibilities,
        'academic_sessions', v_academic_sessions,
        'departments', v_departments,
        'resource_types', v_resource_types,
        'question_types', v_question_types,
        'question_difficulties', v_question_difficulties,
        'discussion_types', v_discussion_types,
        'discussion_statuses', v_discussion_statuses,
        'enrolment_statuses', v_enrolment_statuses,
        'enrolment_types', v_enrolment_types,
        'subjects', v_subjects,
        'classes', v_classes,
        'sections', v_sections,
        'instructors', v_instructors,
        'courses', v_courses,
        'certificate_templates', v_cert_templates,
        'sort_options', jsonb_build_array(
            jsonb_build_object('code', 'recently_added', 'label', 'Recently Updated'),
            jsonb_build_object('code', 'most_popular', 'label', 'Most Enrolments'),
            jsonb_build_object('code', 'highest_rated', 'label', 'Highest Rated'),
            jsonb_build_object('code', 'highest_xp', 'label', 'Highest XP'),
            jsonb_build_object('code', 'most_completed', 'label', 'Most Completed')
        )
    );
END;
$$;


-- ----------------------------------------------------------------------------
-- 4. Unified Work Management + LMS Assignments Operations (Single Source of Truth)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lms_work_assignments_ops(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_action TEXT,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) NOT IN ('student', 'parent', 'candidate', 'guest', 'applicant');
    v_act TEXT := LOWER(COALESCE(p_action, 'list'));
    v_id UUID := NULLIF(COALESCE(p_payload->>'assignment_id', p_payload->>'work_item_id', ''), '')::UUID;
    v_scope TEXT := LOWER(COALESCE(p_payload->>'scope', 'all'));
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_chapter_id UUID := NULLIF(p_payload->>'chapter_id', '')::UUID;
    v_topic_id UUID := NULLIF(p_payload->>'topic_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_class_id UUID := NULLIF(p_payload->>'class_id', '')::UUID;
    v_section_id UUID := NULLIF(p_payload->>'section_id', '')::UUID;
    v_teacher_id UUID := NULLIF(p_payload->>'teacher_id', '')::UUID;
    v_atype TEXT := NULLIF(UPPER(TRIM(COALESCE(p_payload->>'assignment_type', ''))), '');
    v_priority TEXT := NULLIF(UPPER(TRIM(COALESCE(p_payload->>'priority', ''))), '');
    v_mode_code TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'assignment_mode_code', ''))), '');
    v_pub_filter TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status_filter', ''))), '');
    v_sort TEXT := LOWER(COALESCE(p_payload->>'sort', 'due_nearest'));
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 15)));
    v_board_id UUID;
    v_existing RECORD;
    v_kpis JSONB;
    v_items JSONB := '[]'::jsonb;
    v_total_count INT := 0;
    v_subs JSONB := '[]'::jsonb;
    v_history JSONB := '[]'::jsonb;
    v_student_id UUID := NULLIF(p_payload->>'student_id', '')::UUID;
    v_sec_ids UUID[];
    v_stu_ids UUID[];
    v_new_id UUID;
    v_sub_id UUID;
    v_xp_reward INT;
    v_impact_cnt INT := 0;
BEGIN
    IF NOT v_is_staff AND v_act NOT IN ('list', 'detail') THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff privileges required';
    END IF;

    IF v_act = 'list' THEN
        WITH base AS (
            SELECT
                wi.*,
                c.title AS course_title,
                ch.title AS module_title,
                COALESCE(sub.name, asub.name) AS subject_name,
                ac.name AS class_name,
                sec.name AS section_name,
                COALESCE(pr.full_name, 'Teacher') AS teacher_name,
                CASE
                    WHEN COALESCE(wi.is_archived, FALSE) OR wi.publication_status = 'archived' THEN 'archived'
                    WHEN wi.publication_status = 'draft' OR wi.status = 'NEW' THEN 'draft'
                    WHEN wi.publication_status = 'scheduled' OR (wi.scheduled_publish_at IS NOT NULL AND wi.scheduled_publish_at > NOW()) THEN 'scheduled'
                    WHEN wi.status IN ('COMPLETED', 'RESOLVED', 'DONE') THEN 'completed'
                    WHEN wi.due_date IS NOT NULL AND wi.due_date < CURRENT_DATE AND wi.status NOT IN ('COMPLETED', 'RESOLVED', 'DONE') THEN 'overdue'
                    ELSE 'in_progress'
                END AS computed_status,
                COALESCE((
                    SELECT COUNT(DISTINCT tgt.sid)::INT
                    FROM (
                        SELECT sca.student_id AS sid
                        FROM public.student_class_assignments sca
                        WHERE sca.school_id = wi.school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
                          AND (wi.class_id IS NULL OR sca.class_id = wi.class_id)
                          AND (wi.section_id IS NULL OR sca.section_id = wi.section_id)
                          AND (COALESCE(array_length(wi.target_student_ids, 1), 0) = 0 OR sca.student_id = ANY(wi.target_student_ids))
                        UNION
                        SELECT wia.user_id AS sid FROM public.work_item_assignees wia
                        JOIN public.profiles tp ON tp.id = wia.user_id AND LOWER(tp.role) = 'student'
                        WHERE wia.work_item_id = wi.id
                        UNION
                        SELECT en.student_id AS sid FROM public.lms_course_enrollments en
                        WHERE wi.course_id IS NOT NULL AND en.course_id = wi.course_id AND en.deleted_at IS NULL AND en.status IN ('active', 'completed')
                    ) tgt
                ), 0) AS assigned_count,
                COALESCE((
                    SELECT COUNT(*)::INT FROM public.work_homework_submissions whs
                    WHERE whs.work_item_id = wi.id AND whs.submission_status IN ('SUBMITTED', 'LATE', 'UNDER_REVIEW', 'EVALUATED', 'NEEDS_REVISION')
                ), 0) AS submitted_count,
                COALESCE((
                    SELECT COUNT(*)::INT FROM public.work_homework_submissions whs
                    WHERE whs.work_item_id = wi.id AND whs.submission_status = 'EVALUATED'
                ), 0) AS evaluated_count
            FROM public.work_items wi
            LEFT JOIN public.courses c ON c.id = wi.course_id
            LEFT JOIN public.course_chapters ch ON ch.id = wi.chapter_id
            LEFT JOIN public.subjects sub ON sub.id = COALESCE(wi.subject_id, c.subject_id)
            LEFT JOIN public.academic_subjects asub ON asub.id = COALESCE(wi.subject_id, c.academic_subject_id)
            LEFT JOIN public.academic_classes ac ON ac.id = COALESCE(wi.class_id, c.class_id)
            LEFT JOIN public.academic_sections sec ON sec.id = COALESCE(wi.section_id, c.section_id)
            LEFT JOIN public.profiles pr ON pr.id = COALESCE(wi.reporter_id, wi.created_by)
            WHERE wi.school_id = p_school_id
              AND wi.deleted_at IS NULL
              AND UPPER(COALESCE(wi.work_type, 'TASK')) IN ('ASSIGNMENT', 'HOMEWORK', 'CLASSWORK')
        ),
        kpis_cte AS (
            SELECT
                COUNT(*)::INT AS total_assignments,
                COUNT(*) FILTER (WHERE computed_status = 'completed')::INT AS completed_assignments,
                COUNT(*) FILTER (WHERE computed_status = 'in_progress')::INT AS in_progress_assignments,
                COUNT(*) FILTER (WHERE publication_status = 'published' AND submitted_count = 0 AND computed_status <> 'overdue')::INT AS not_started_assignments,
                COUNT(*) FILTER (WHERE computed_status = 'overdue')::INT AS overdue_assignments,
                COUNT(*) FILTER (WHERE computed_status = 'draft')::INT AS draft_assignments,
                COUNT(*) FILTER (WHERE publication_status = 'published' AND is_archived = FALSE)::INT AS published_assignments,
                COUNT(*) FILTER (WHERE computed_status = 'scheduled')::INT AS scheduled_assignments,
                COALESCE(SUM(assigned_count), 0)::INT AS total_assigned_students,
                COALESCE(SUM(submitted_count), 0)::INT AS total_submitted,
                COALESCE(SUM(GREATEST(0, submitted_count - evaluated_count)), 0)::INT AS pending_evaluation
            FROM base
        ),
        filtered AS (
            SELECT * FROM base b
            WHERE (v_session IS NULL OR b.academic_session = v_session)
              AND (v_course_id IS NULL OR b.course_id = v_course_id)
              AND (v_chapter_id IS NULL OR b.chapter_id = v_chapter_id)
              AND (v_subject_id IS NULL OR b.subject_id = v_subject_id)
              AND (v_class_id IS NULL OR b.class_id = v_class_id)
              AND (v_section_id IS NULL OR b.section_id = v_section_id)
              AND (v_teacher_id IS NULL OR b.reporter_id = v_teacher_id OR b.created_by = v_teacher_id)
              AND (v_atype IS NULL OR UPPER(COALESCE(b.assignment_type_code, b.work_type)) = v_atype)
              AND (v_priority IS NULL OR UPPER(b.priority) = v_priority)
              AND (v_mode_code IS NULL OR LOWER(COALESCE(b.assignment_mode_code, 'mandatory')) = v_mode_code)
              AND (
                    v_scope = 'all'
                    OR (v_scope = 'my' AND (b.reporter_id = p_actor_id OR b.created_by = p_actor_id))
                    OR (v_scope = 'by_course' AND b.course_id IS NOT NULL)
                    OR (v_scope = 'by_class' AND b.class_id IS NOT NULL)
                    OR (v_scope = 'drafts' AND b.computed_status = 'draft')
                    OR (v_scope = 'published' AND b.publication_status = 'published' AND b.computed_status <> 'archived')
                    OR (v_scope = 'scheduled' AND b.computed_status = 'scheduled')
                    OR (v_scope IN ('ended', 'completed') AND b.computed_status = 'completed')
                    OR (v_scope = 'archived' AND b.computed_status = 'archived')
                  )
              AND (
                    v_pub_filter IS NULL
                    OR (v_pub_filter = 'completed' AND b.computed_status = 'completed')
                    OR (v_pub_filter = 'in_progress' AND b.computed_status = 'in_progress')
                    OR (v_pub_filter = 'overdue' AND b.computed_status = 'overdue')
                    OR (v_pub_filter = 'not_started' AND b.submitted_count = 0)
                  )
              AND (v_search IS NULL OR LOWER(
                    b.title || ' ' || COALESCE(b.course_title, '') || ' ' || COALESCE(b.subject_name, '') || ' ' || COALESCE(b.teacher_name, '') || ' ' || COALESCE(b.item_number, '')
                  ) LIKE '%' || v_search || '%')
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg(row_to_json(pg)::jsonb)
                FROM (
                    SELECT
                        f.id, f.item_number, f.title, f.description, f.work_type,
                        COALESCE(f.assignment_type_code, f.work_type) AS assignment_type,
                        COALESCE(f.assignment_mode_code, 'mandatory') AS requirement_type,
                        f.priority, f.status, f.publication_status, f.computed_status,
                        f.course_id, COALESCE(f.course_title, 'Work Management') AS course_title,
                        f.chapter_id, f.module_title, f.topic_id,
                        f.subject_id, COALESCE(f.subject_name, 'General') AS subject_name,
                        f.class_id, COALESCE(f.class_name, 'All Classes') AS class_name,
                        f.section_id, f.section_name, f.teacher_name,
                        f.academic_session, f.start_date, f.due_date,
                        COALESCE(f.max_marks, 100) AS max_marks,
                        COALESCE(f.xp_reward, 60) AS xp_reward,
                        COALESCE(f.counts_toward_result, TRUE) AS counts_toward_result,
                        f.assigned_count, f.submitted_count, f.evaluated_count,
                        GREATEST(0, f.assigned_count - f.submitted_count) AS pending_count,
                        CASE WHEN f.assigned_count > 0 THEN ROUND(100.0 * f.submitted_count / f.assigned_count)::INT ELSE 0 END AS progress_pct,
                        f.created_at
                    FROM filtered f
                    ORDER BY
                        CASE WHEN v_sort = 'due_nearest' THEN f.due_date END ASC NULLS LAST,
                        CASE WHEN v_sort = 'highest_xp' THEN f.xp_reward END DESC NULLS LAST,
                        CASE WHEN v_sort = 'most_submitted' THEN f.submitted_count END DESC NULLS LAST,
                        f.created_at DESC
                    LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)
                ) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_total_count, v_items;

        RETURN jsonb_build_object(
            'kpis', v_kpis,
            'assignments', v_items,
            'total_count', v_total_count,
            'page', v_page,
            'page_size', v_page_size,
            'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT)
        );

    ELSIF v_act = 'detail' THEN
        SELECT row_to_json(d)::jsonb INTO v_items
        FROM (
            SELECT
                wi.*, c.title AS course_title, ch.title AS module_title, ct.title AS topic_title,
                COALESCE(sub.name, asub.name) AS subject_name,
                ac.name AS class_name, sec.name AS section_name,
                COALESCE(pr.full_name, 'Teacher') AS teacher_name
            FROM public.work_items wi
            LEFT JOIN public.courses c ON c.id = wi.course_id
            LEFT JOIN public.course_chapters ch ON ch.id = wi.chapter_id
            LEFT JOIN public.course_topics ct ON ct.id = wi.topic_id
            LEFT JOIN public.subjects sub ON sub.id = COALESCE(wi.subject_id, c.subject_id)
            LEFT JOIN public.academic_subjects asub ON asub.id = COALESCE(wi.subject_id, c.academic_subject_id)
            LEFT JOIN public.academic_classes ac ON ac.id = COALESCE(wi.class_id, c.class_id)
            LEFT JOIN public.academic_sections sec ON sec.id = COALESCE(wi.section_id, c.section_id)
            LEFT JOIN public.profiles pr ON pr.id = COALESCE(wi.reporter_id, wi.created_by)
            WHERE wi.id = v_id AND wi.school_id = p_school_id AND wi.deleted_at IS NULL
        ) d;

        IF v_items IS NULL THEN
            RAISE EXCEPTION 'NOT_FOUND: Assignment not found';
        END IF;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'student_id', p.id,
            'student_name', p.full_name,
            'admission_number', COALESCE(p.admission_number, ''),
            'class_name', COALESCE(ac.name, p.class, ''),
            'section_name', COALESCE(sec.name, ''),
            'submission_id', whs.id,
            'submission_status', COALESCE(whs.submission_status, 'NOT_SUBMITTED'),
            'submission_text', whs.submission_text,
            'submission_link', whs.submission_link,
            'attachments', COALESCE(whs.attachments, '[]'::jsonb),
            'submitted_at', whs.submitted_at,
            'is_late', COALESCE(whs.is_late, FALSE),
            'marks_obtained', whs.marks_obtained,
            'teacher_feedback', whs.teacher_feedback,
            'evaluated_at', whs.evaluated_at,
            'xp_awarded', COALESCE(whs.xp_awarded, FALSE),
            'xp_amount', COALESCE(whs.xp_amount, 0)
        ) ORDER BY p.full_name), '[]'::jsonb)
        INTO v_subs
        FROM (
            SELECT DISTINCT wi_ref.class_id, wi_ref.section_id, wi_ref.course_id, wi_ref.target_student_ids, sca.student_id
            FROM public.work_items wi_ref
            JOIN public.student_class_assignments sca ON sca.school_id = wi_ref.school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
            WHERE wi_ref.id = v_id
              AND (wi_ref.class_id IS NULL OR sca.class_id = wi_ref.class_id)
              AND (wi_ref.section_id IS NULL OR sca.section_id = wi_ref.section_id)
              AND (COALESCE(array_length(wi_ref.target_student_ids, 1), 0) = 0 OR sca.student_id = ANY(wi_ref.target_student_ids))
            UNION
            SELECT NULL, NULL, NULL, NULL, wia.user_id FROM public.work_item_assignees wia
            JOIN public.profiles tp ON tp.id = wia.user_id AND LOWER(tp.role) = 'student'
            WHERE wia.work_item_id = v_id
            UNION
            SELECT NULL, NULL, NULL, NULL, en.student_id FROM public.work_items w2
            JOIN public.lms_course_enrollments en ON en.course_id = w2.course_id AND en.deleted_at IS NULL
            WHERE w2.id = v_id AND w2.course_id IS NOT NULL
        ) roster
        JOIN public.profiles p ON p.id = roster.student_id
        LEFT JOIN public.student_class_assignments sca2 ON sca2.student_id = p.id AND sca2.school_id = p_school_id AND UPPER(COALESCE(sca2.status, 'ACTIVE')) = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = sca2.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = sca2.section_id
        LEFT JOIN public.work_homework_submissions whs ON whs.work_item_id = v_id AND whs.student_id = p.id;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', al.id, 'action', al.action, 'details', al.details,
            'actor_name', al.actor_name, 'occurred_at', al.occurred_at
        ) ORDER BY al.occurred_at DESC), '[]'::jsonb)
        INTO v_history
        FROM public.enterprise_audit_logs al
        WHERE al.school_id = p_school_id AND al.event_category = 'LMS_STUDIO'
          AND al.metadata->>'work_item_id' = v_id::TEXT
        LIMIT 30;

        RETURN jsonb_build_object('assignment', v_items, 'submissions', v_subs, 'history', v_history);

    ELSIF v_act = 'save' THEN
        SELECT COALESCE(
            NULLIF(p_payload->>'board_id', '')::UUID,
            (SELECT wb.id FROM public.work_boards wb WHERE wb.school_id = p_school_id AND wb.code = 'ACB' LIMIT 1),
            (SELECT wb.id FROM public.work_boards wb WHERE wb.school_id = p_school_id LIMIT 1)
        ) INTO v_board_id;

        IF v_board_id IS NULL THEN
            RAISE EXCEPTION 'PRECONDITION_FAILED: Create an ERP Work Board before creating assignments';
        END IF;

        IF p_payload ? 'target_section_ids' AND jsonb_typeof(p_payload->'target_section_ids') = 'array' THEN
            SELECT COALESCE(array_agg(x::UUID), '{}'::uuid[]) INTO v_sec_ids FROM jsonb_array_elements_text(p_payload->'target_section_ids') x WHERE x <> '';
        END IF;
        IF p_payload ? 'target_student_ids' AND jsonb_typeof(p_payload->'target_student_ids') = 'array' THEN
            SELECT COALESCE(array_agg(x::UUID), '{}'::uuid[]) INTO v_stu_ids FROM jsonb_array_elements_text(p_payload->'target_student_ids') x WHERE x <> '';
        END IF;

        IF v_id IS NULL THEN
            INSERT INTO public.work_items (
                school_id, board_id, item_number, title, description, work_type, priority, status,
                category, class_id, section_id, subject_id, is_class_wide, max_marks,
                start_date, due_date, submission_deadline, academic_session, assignment_mode,
                xp_reward, counts_toward_result, course_id, chapter_id, topic_id,
                assignment_type_code, assignment_mode_code, publication_status, scheduled_publish_at,
                grace_period_hours, allow_late_submission, max_attempts, estimated_minutes,
                learning_outcomes, submission_rules_json, evaluation_rules_json, xp_rules_json,
                target_section_ids, target_student_ids, reporter_id, created_by, updated_by
            )
            VALUES (
                p_school_id, v_board_id,
                COALESCE(NULLIF(TRIM(p_payload->>'item_number'), ''), 'ASG-' || UPPER(LEFT(gen_random_uuid()::TEXT, 6))),
                TRIM(p_payload->>'title'),
                COALESCE(p_payload->>'description', ''),
                COALESCE(NULLIF(UPPER(p_payload->>'work_type'), ''), 'ASSIGNMENT'),
                COALESCE(NULLIF(UPPER(p_payload->>'priority'), ''), 'MEDIUM'),
                CASE WHEN LOWER(COALESCE(p_payload->>'publication_status', 'published')) = 'draft' THEN 'NEW' ELSE 'ACTIVE' END,
                'ACADEMIC',
                v_class_id, v_section_id, v_subject_id,
                (COALESCE(array_length(v_stu_ids, 1), 0) = 0),
                COALESCE((p_payload->>'max_marks')::NUMERIC, 100),
                COALESCE(NULLIF(p_payload->>'start_date', '')::DATE, CURRENT_DATE),
                NULLIF(LEFT(COALESCE(p_payload->>'due_date', ''), 10), '')::DATE,
                NULLIF(p_payload->>'due_date', '')::TIMESTAMPTZ,
                COALESCE(v_session, '2026-27'),
                CASE WHEN COALESCE(array_length(v_stu_ids, 1), 0) > 0 THEN 'INDIVIDUAL' ELSE 'CLASS_SECTION' END,
                COALESCE((p_payload->>'xp_reward')::INT, 75),
                COALESCE((p_payload->>'counts_toward_result')::BOOLEAN, TRUE),
                v_course_id, v_chapter_id, v_topic_id,
                COALESCE(v_atype, 'WORKSHEET'),
                COALESCE(v_mode_code, 'mandatory'),
                COALESCE(NULLIF(LOWER(p_payload->>'publication_status'), ''), 'published'),
                NULLIF(p_payload->>'scheduled_publish_at', '')::TIMESTAMPTZ,
                COALESCE((p_payload->>'grace_period_hours')::INT, 0),
                COALESCE((p_payload->>'allow_late_submission')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'max_attempts')::INT, 1),
                COALESCE((p_payload->>'estimated_minutes')::INT, 45),
                COALESCE(p_payload->'learning_outcomes', '[]'::jsonb),
                COALESCE(p_payload->'submission_rules_json', '{}'::jsonb),
                COALESCE(p_payload->'evaluation_rules_json', '{}'::jsonb),
                COALESCE(p_payload->'xp_rules_json', '{}'::jsonb),
                COALESCE(v_sec_ids, '{}'::uuid[]),
                COALESCE(v_stu_ids, '{}'::uuid[]),
                COALESCE(v_teacher_id, p_actor_id), p_actor_id, p_actor_id
            )
            RETURNING id INTO v_new_id;

            PERFORM public.fn_lms_record_audit(
                p_school_id, p_actor_id, p_actor_role, 'create_assignment', 'work_item',
                TRIM(p_payload->>'title'), 'Created unified Work/LMS Assignment',
                '{}'::jsonb, p_payload, jsonb_build_object('work_item_id', v_new_id)
            );
            RETURN jsonb_build_object('success', TRUE, 'assignment_id', v_new_id, 'work_item_id', v_new_id);
        ELSE
            SELECT * INTO v_existing FROM public.work_items WHERE id = v_id AND school_id = p_school_id AND deleted_at IS NULL;
            IF v_existing.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Assignment not found'; END IF;

            SELECT COUNT(*)::INT INTO v_impact_cnt FROM public.work_homework_submissions WHERE work_item_id = v_id AND submission_status <> 'NOT_SUBMITTED';

            UPDATE public.work_items
            SET title = COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), title),
                description = CASE WHEN p_payload ? 'description' THEN p_payload->>'description' ELSE description END,
                priority = COALESCE(NULLIF(UPPER(p_payload->>'priority'), ''), priority),
                class_id = CASE WHEN p_payload ? 'class_id' THEN v_class_id ELSE class_id END,
                section_id = CASE WHEN p_payload ? 'section_id' THEN v_section_id ELSE section_id END,
                subject_id = CASE WHEN p_payload ? 'subject_id' THEN v_subject_id ELSE subject_id END,
                course_id = CASE WHEN p_payload ? 'course_id' THEN v_course_id ELSE course_id END,
                chapter_id = CASE WHEN p_payload ? 'chapter_id' THEN v_chapter_id ELSE chapter_id END,
                topic_id = CASE WHEN p_payload ? 'topic_id' THEN v_topic_id ELSE topic_id END,
                due_date = CASE WHEN p_payload ? 'due_date' THEN NULLIF(LEFT(COALESCE(p_payload->>'due_date', ''), 10), '')::DATE ELSE due_date END,
                submission_deadline = CASE WHEN p_payload ? 'due_date' THEN NULLIF(p_payload->>'due_date', '')::TIMESTAMPTZ ELSE submission_deadline END,
                max_marks = COALESCE((p_payload->>'max_marks')::NUMERIC, max_marks),
                xp_reward = COALESCE((p_payload->>'xp_reward')::INT, xp_reward),
                counts_toward_result = COALESCE((p_payload->>'counts_toward_result')::BOOLEAN, counts_toward_result),
                assignment_type_code = COALESCE(v_atype, assignment_type_code),
                assignment_mode_code = COALESCE(v_mode_code, assignment_mode_code),
                publication_status = COALESCE(NULLIF(LOWER(p_payload->>'publication_status'), ''), publication_status),
                status = CASE WHEN LOWER(COALESCE(p_payload->>'publication_status', '')) = 'published' AND status = 'NEW' THEN 'ACTIVE'
                              WHEN LOWER(COALESCE(p_payload->>'publication_status', '')) = 'archived' THEN 'COMPLETED'
                              ELSE status END,
                grace_period_hours = COALESCE((p_payload->>'grace_period_hours')::INT, grace_period_hours),
                allow_late_submission = COALESCE((p_payload->>'allow_late_submission')::BOOLEAN, allow_late_submission),
                max_attempts = COALESCE((p_payload->>'max_attempts')::INT, max_attempts),
                estimated_minutes = COALESCE((p_payload->>'estimated_minutes')::INT, estimated_minutes),
                learning_outcomes = COALESCE(p_payload->'learning_outcomes', learning_outcomes),
                submission_rules_json = COALESCE(p_payload->'submission_rules_json', submission_rules_json),
                evaluation_rules_json = COALESCE(p_payload->'evaluation_rules_json', evaluation_rules_json),
                xp_rules_json = COALESCE(p_payload->'xp_rules_json', xp_rules_json),
                target_section_ids = COALESCE(v_sec_ids, target_section_ids),
                target_student_ids = COALESCE(v_stu_ids, target_student_ids),
                updated_by = p_actor_id,
                updated_at = NOW()
            WHERE id = v_id AND school_id = p_school_id;

            PERFORM public.fn_lms_record_audit(
                p_school_id, p_actor_id, p_actor_role, 'update_assignment', 'work_item',
                COALESCE(p_payload->>'title', v_existing.title),
                'Updated assignment (preserving ' || v_impact_cnt || ' existing student submissions)',
                jsonb_build_object('title', v_existing.title, 'max_marks', v_existing.max_marks, 'due_date', v_existing.due_date),
                p_payload, jsonb_build_object('work_item_id', v_id)
            );
            RETURN jsonb_build_object('success', TRUE, 'assignment_id', v_id, 'work_item_id', v_id, 'preserved_submissions', v_impact_cnt);
        END IF;

    ELSIF v_act = 'transition' THEN
        UPDATE public.work_items
        SET publication_status = COALESCE(NULLIF(LOWER(p_payload->>'publication_status'), ''), publication_status),
            is_archived = CASE WHEN LOWER(COALESCE(p_payload->>'publication_status', '')) = 'archived' THEN TRUE
                               WHEN LOWER(COALESCE(p_payload->>'publication_status', '')) IN ('published', 'draft') THEN FALSE ELSE is_archived END,
            status = CASE WHEN LOWER(COALESCE(p_payload->>'publication_status', '')) = 'published' THEN 'ACTIVE'
                          WHEN LOWER(COALESCE(p_payload->>'publication_status', '')) = 'completed' THEN 'COMPLETED'
                          WHEN LOWER(COALESCE(p_payload->>'publication_status', '')) = 'draft' THEN 'NEW' ELSE status END,
            updated_by = p_actor_id, updated_at = NOW()
        WHERE id = v_id AND school_id = p_school_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'transition_assignment', 'work_item', v_id::TEXT, 'Changed status to ' || COALESCE(p_payload->>'publication_status', ''), '{}'::jsonb, p_payload, jsonb_build_object('work_item_id', v_id));
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'duplicate' THEN
        SELECT * INTO v_existing FROM public.work_items WHERE id = v_id AND school_id = p_school_id;
        IF v_existing.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Assignment not found'; END IF;
        INSERT INTO public.work_items (
            school_id, board_id, item_number, title, description, work_type, priority, status, category,
            class_id, section_id, subject_id, is_class_wide, max_marks, start_date, due_date,
            academic_session, assignment_mode, xp_reward, counts_toward_result, course_id, chapter_id, topic_id,
            assignment_type_code, assignment_mode_code, publication_status, grace_period_hours, allow_late_submission,
            max_attempts, estimated_minutes, learning_outcomes, submission_rules_json, evaluation_rules_json, xp_rules_json,
            reporter_id, created_by, updated_by
        )
        VALUES (
            v_existing.school_id, v_existing.board_id, 'ASG-' || UPPER(LEFT(gen_random_uuid()::TEXT, 6)),
            v_existing.title || ' (Copy)', v_existing.description, v_existing.work_type, v_existing.priority, 'NEW',
            v_existing.category, v_existing.class_id, v_existing.section_id, v_existing.subject_id, v_existing.is_class_wide,
            v_existing.max_marks, CURRENT_DATE, v_existing.due_date, v_existing.academic_session, v_existing.assignment_mode,
            v_existing.xp_reward, v_existing.counts_toward_result, v_existing.course_id, v_existing.chapter_id, v_existing.topic_id,
            v_existing.assignment_type_code, v_existing.assignment_mode_code, 'draft', v_existing.grace_period_hours,
            v_existing.allow_late_submission, v_existing.max_attempts, v_existing.estimated_minutes,
            v_existing.learning_outcomes, v_existing.submission_rules_json, v_existing.evaluation_rules_json, v_existing.xp_rules_json,
            p_actor_id, p_actor_id, p_actor_id
        )
        RETURNING id INTO v_new_id;
        RETURN jsonb_build_object('success', TRUE, 'assignment_id', v_new_id);

    ELSIF v_act = 'delete' THEN
        SELECT COUNT(*)::INT INTO v_impact_cnt FROM public.work_homework_submissions WHERE work_item_id = v_id AND submission_status <> 'NOT_SUBMITTED';
        IF v_impact_cnt > 0 THEN
            RAISE EXCEPTION 'CONFLICT: Cannot delete assignment with % active student submissions. Archive or unpublish instead.', v_impact_cnt;
        END IF;
        UPDATE public.work_items SET deleted_at = NOW(), is_archived = TRUE, publication_status = 'archived', updated_by = p_actor_id
        WHERE id = v_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'evaluate_submission' THEN
        SELECT * INTO v_existing FROM public.work_items WHERE id = v_id AND school_id = p_school_id;
        IF v_existing.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Assignment not found'; END IF;

        v_xp_reward := GREATEST(0, COALESCE((p_payload->>'xp_amount')::INT, v_existing.xp_reward, 50));
        INSERT INTO public.work_homework_submissions (
            work_item_id, student_id, submission_status, marks_obtained, teacher_feedback,
            evaluated_by, evaluated_at, feedback_published, xp_amount
        )
        VALUES (
            v_id, v_student_id,
            COALESCE(NULLIF(UPPER(p_payload->>'submission_status'), ''), 'EVALUATED'),
            (p_payload->>'marks_obtained')::NUMERIC,
            p_payload->>'teacher_feedback',
            p_actor_id, NOW(), TRUE, v_xp_reward
        )
        ON CONFLICT (work_item_id, student_id) DO UPDATE
        SET submission_status = COALESCE(NULLIF(UPPER(p_payload->>'submission_status'), ''), 'EVALUATED'),
            marks_obtained = COALESCE((p_payload->>'marks_obtained')::NUMERIC, work_homework_submissions.marks_obtained),
            teacher_feedback = COALESCE(p_payload->>'teacher_feedback', work_homework_submissions.teacher_feedback),
            evaluated_by = p_actor_id,
            evaluated_at = NOW(),
            feedback_published = TRUE,
            xp_amount = CASE WHEN COALESCE(work_homework_submissions.xp_awarded, FALSE) THEN work_homework_submissions.xp_amount ELSE v_xp_reward END,
            updated_at = NOW()
        RETURNING id INTO v_sub_id;

        PERFORM public.fn_lms_record_audit(
            p_school_id, p_actor_id, p_actor_role, 'evaluate_assignment', 'work_homework_submission',
            v_id::TEXT, 'Evaluated student submission (' || COALESCE(p_payload->>'marks_obtained', '0') || ' marks)',
            '{}'::jsonb, p_payload, jsonb_build_object('work_item_id', v_id, 'student_id', v_student_id)
        );
        RETURN jsonb_build_object('success', TRUE, 'submission_id', v_sub_id, 'xp_reward', v_xp_reward, 'student_id', v_student_id);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported work assignment op %', v_act;
END;
$$;


-- ----------------------------------------------------------------------------
-- 5. Complete Enrolments Lifecycle (KPIs, Tabs, Paginated Filters, Transfer, Rules)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lms_studio_enrolments_ops(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_action TEXT,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) NOT IN ('student', 'parent', 'candidate', 'guest', 'applicant');
    v_act TEXT := LOWER(COALESCE(p_action, 'list'));
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_new_course_id UUID := NULLIF(p_payload->>'new_course_id', '')::UUID;
    v_class_id UUID := NULLIF(p_payload->>'class_id', '')::UUID;
    v_section_id UUID := NULLIF(p_payload->>'section_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_scope TEXT := LOWER(COALESCE(p_payload->>'scope', 'all'));
    v_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_etype TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'enrollment_type', ''))), '');
    v_vis TEXT := NULLIF(UPPER(TRIM(COALESCE(p_payload->>'visibility', ''))), '');
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 15)));
    v_kpis JSONB;
    v_items JSONB := '[]'::jsonb;
    v_total_count INT := 0;
    v_added INT := 0;
    v_sid_text TEXT;
    v_enid_text TEXT;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'list' THEN
        WITH base AS (
            SELECT
                en.id, en.course_id, c.title AS course_title,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                c.subject_id, c.visibility, c.academic_session,
                en.student_id, pr.full_name AS student_name,
                COALESCE(pr.admission_number, UPPER(LEFT(pr.id::TEXT, 8))) AS admission_number,
                pr.avatar_url,
                sca.class_id, COALESCE(ac.name, pr.class, '-') AS class_name,
                sca.section_id, COALESCE(sec.name, '-') AS section_name,
                COALESCE(en.enrollment_type, 'manual') AS enrollment_type,
                en.enrollment_source,
                ROUND(COALESCE(en.completion_pct, 0))::INT AS completion_pct,
                en.enrolled_at, en.last_accessed_at, en.completed_at, en.status, en.deleted_at
            FROM public.lms_course_enrollments en
            JOIN public.courses c ON c.id = en.course_id
            JOIN public.profiles pr ON pr.id = en.student_id
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.student_class_assignments sca ON sca.student_id = pr.id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
            LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
            LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
            WHERE en.school_id = p_school_id AND c.deleted_at IS NULL
        ),
        kpis_cte AS (
            SELECT
                COUNT(*) FILTER (WHERE deleted_at IS NULL)::INT AS total_enrolled,
                COUNT(*) FILTER (WHERE deleted_at IS NULL AND status = 'active')::INT AS active_count,
                COUNT(*) FILTER (WHERE deleted_at IS NULL AND status = 'pending')::INT AS pending_count,
                COUNT(*) FILTER (WHERE deleted_at IS NULL AND status = 'suspended')::INT AS suspended_count,
                COUNT(*) FILTER (WHERE deleted_at IS NULL AND status = 'completed')::INT AS completed_count,
                COUNT(*) FILTER (WHERE deleted_at IS NOT NULL OR status IN ('dropped', 'removed'))::INT AS removed_count
            FROM base
        ),
        filtered AS (
            SELECT * FROM base b
            WHERE (v_session IS NULL OR b.academic_session = v_session)
              AND (v_course_id IS NULL OR b.course_id = v_course_id)
              AND (v_subject_id IS NULL OR b.subject_id = v_subject_id)
              AND (v_class_id IS NULL OR b.class_id = v_class_id)
              AND (v_section_id IS NULL OR b.section_id = v_section_id)
              AND (v_etype IS NULL OR b.enrollment_type = v_etype)
              AND (v_vis IS NULL OR UPPER(COALESCE(b.visibility, 'PUBLIC')) = v_vis)
              AND (
                    CASE WHEN v_scope = 'pending' THEN b.deleted_at IS NULL AND b.status = 'pending'
                         WHEN v_scope = 'manual' THEN b.deleted_at IS NULL AND b.enrollment_type = 'manual'
                         WHEN v_scope = 'completed' THEN b.deleted_at IS NULL AND b.status = 'completed'
                         WHEN v_scope = 'suspended' THEN b.deleted_at IS NULL AND b.status = 'suspended'
                         WHEN v_scope = 'history' THEN TRUE
                         ELSE (v_status IS NOT NULL OR b.deleted_at IS NULL)
                    END
                  )
              AND (v_status IS NULL OR (v_status = 'removed' AND (b.deleted_at IS NOT NULL OR b.status IN ('dropped', 'removed'))) OR b.status = v_status)
              AND (v_search IS NULL OR LOWER(b.student_name || ' ' || b.course_title || ' ' || b.admission_number || ' ' || b.class_name) LIKE '%' || v_search || '%')
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg(row_to_json(pg)::jsonb)
                FROM (
                    SELECT * FROM filtered
                    ORDER BY enrolled_at DESC
                    LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)
                ) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_total_count, v_items;

        RETURN jsonb_build_object(
            'kpis', v_kpis,
            'enrolments', v_items,
            'total_count', v_total_count,
            'page', v_page,
            'page_size', v_page_size,
            'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT)
        );

    ELSIF v_act = 'enroll_students' THEN
        FOR v_sid_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'student_ids', '[]'::jsonb)) LOOP
            INSERT INTO public.lms_course_enrollments (school_id, course_id, student_id, academic_session, enrollment_source, enrollment_type, status, created_by)
            VALUES (
                p_school_id, v_course_id, v_sid_text::UUID, COALESCE(v_session, '2026-27'),
                COALESCE(p_payload->>'enrollment_source', 'teacher_assigned'),
                COALESCE(v_etype, 'manual'), 'active', p_actor_id
            )
            ON CONFLICT (course_id, student_id) DO UPDATE
            SET deleted_at = NULL, status = 'active', enrollment_type = COALESCE(v_etype, lms_course_enrollments.enrollment_type), updated_by = p_actor_id, updated_at = NOW();
            v_added := v_added + 1;
        END LOOP;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'enroll_students', 'lms_course', v_course_id::TEXT, 'Enrolled ' || v_added || ' students');
        RETURN jsonb_build_object('success', TRUE, 'enrolled_count', v_added);

    ELSIF v_act = 'enroll_class_section' THEN
        IF v_course_id IS NULL OR v_class_id IS NULL THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Course and Class are required';
        END IF;
        INSERT INTO public.lms_course_enrollments (school_id, course_id, student_id, academic_session, enrollment_source, enrollment_type, status, created_by)
        SELECT p_school_id, v_course_id, sca.student_id, COALESCE(v_session, '2026-27'), 'class_auto', 'automatic', 'active', p_actor_id
        FROM public.student_class_assignments sca
        WHERE sca.school_id = p_school_id AND sca.class_id = v_class_id
          AND (v_section_id IS NULL OR sca.section_id = v_section_id)
          AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
        ON CONFLICT (course_id, student_id) DO UPDATE
        SET deleted_at = NULL, status = 'active', enrollment_type = 'automatic', updated_by = p_actor_id, updated_at = NOW();
        GET DIAGNOSTICS v_added = ROW_COUNT;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'enroll_class_section', 'lms_course', v_course_id::TEXT, 'Auto-enrolled class/section learners (' || v_added || ')');
        RETURN jsonb_build_object('success', TRUE, 'enrolled_count', v_added);

    ELSIF v_act = 'update_status' THEN
        UPDATE public.lms_course_enrollments
        SET status = COALESCE(v_status, 'active'),
            deleted_at = CASE WHEN v_status IN ('removed', 'dropped') THEN NOW() ELSE NULL END,
            suspended_at = CASE WHEN v_status = 'suspended' THEN NOW() ELSE suspended_at END,
            suspended_reason = COALESCE(p_payload->>'reason', suspended_reason),
            completed_at = CASE WHEN v_status = 'completed' AND completed_at IS NULL THEN NOW() ELSE completed_at END,
            updated_by = p_actor_id, updated_at = NOW()
        WHERE id = NULLIF(p_payload->>'enrolment_id', '')::UUID AND school_id = p_school_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'update_enrolment_status', 'lms_course_enrollment', p_payload->>'enrolment_id', 'Status changed to ' || COALESCE(v_status, 'active'));
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'bulk_status' THEN
        FOR v_enid_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'enrolment_ids', '[]'::jsonb)) LOOP
            UPDATE public.lms_course_enrollments
            SET status = COALESCE(v_status, 'active'),
                deleted_at = CASE WHEN v_status IN ('removed', 'dropped') THEN NOW() ELSE NULL END,
                updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_enid_text::UUID AND school_id = p_school_id;
            v_added := v_added + 1;
        END LOOP;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'bulk_enrolment_status', 'lms_course_enrollment', 'Bulk (' || v_added || ')', 'Bulk updated status to ' || COALESCE(v_status, 'active'));
        RETURN jsonb_build_object('success', TRUE, 'updated_count', v_added);

    ELSIF v_act = 'transfer_course' THEN
        IF v_new_course_id IS NULL THEN RAISE EXCEPTION 'VALIDATION_ERROR: Target course is required'; END IF;
        UPDATE public.lms_course_enrollments
        SET course_id = v_new_course_id, updated_by = p_actor_id, updated_at = NOW()
        WHERE id = NULLIF(p_payload->>'enrolment_id', '')::UUID AND school_id = p_school_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'transfer_enrolment', 'lms_course_enrollment', p_payload->>'enrolment_id', 'Transferred learner to course ' || v_new_course_id::TEXT);
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'remove_enrolment' THEN
        UPDATE public.lms_course_enrollments
        SET deleted_at = NOW(), status = 'removed', updated_by = p_actor_id, updated_at = NOW()
        WHERE id = NULLIF(p_payload->>'enrolment_id', '')::UUID AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'list_students' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', pr.id, 'full_name', pr.full_name,
            'admission_number', COALESCE(pr.admission_number, ''),
            'class_id', sca.class_id, 'class_name', COALESCE(ac.name, pr.class, ''),
            'section_id', sca.section_id, 'section_name', COALESCE(sec.name, '')
        ) ORDER BY pr.full_name), '[]'::jsonb)
        INTO v_items
        FROM public.profiles pr
        LEFT JOIN public.student_class_assignments sca ON sca.student_id = pr.id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
        WHERE pr.school_id = p_school_id AND LOWER(COALESCE(pr.role, '')) = 'student'
          AND (v_class_id IS NULL OR sca.class_id = v_class_id)
          AND (v_section_id IS NULL OR sca.section_id = v_section_id)
          AND (v_search IS NULL OR LOWER(pr.full_name || ' ' || COALESCE(pr.admission_number, '')) LIKE '%' || v_search || '%')
        LIMIT 150;
        RETURN jsonb_build_object('students', v_items);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported enrolment action %', v_act;
END;
$$;


-- ----------------------------------------------------------------------------
-- 6. Central Progress & 7-Report Analytics Engine (Real SQL, Parameterized, Paginated)
-- Report kinds: 'course_progress', 'student_progress', 'lesson_module_progress',
--   'assignment_reports', 'quiz_reports', 'engagement_activity', 'completion_certificates'
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lms_reports_overview(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_report_kind TEXT,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) NOT IN ('student', 'parent', 'candidate', 'guest', 'applicant');
    v_kind TEXT := LOWER(COALESCE(p_report_kind, 'course_progress'));
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_class_id UUID := NULLIF(p_payload->>'class_id', '')::UUID;
    v_section_id UUID := NULLIF(p_payload->>'section_id', '')::UUID;
    v_chapter_id UUID := NULLIF(p_payload->>'chapter_id', '')::UUID;
    v_teacher_id UUID := NULLIF(p_payload->>'teacher_id', '')::UUID;
    v_student_id UUID := NULLIF(p_payload->>'student_id', '')::UUID;
    v_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_date_from DATE := NULLIF(LEFT(COALESCE(p_payload->>'date_from', ''), 10), '')::DATE;
    v_date_to DATE := NULLIF(LEFT(COALESCE(p_payload->>'date_to', ''), 10), '')::DATE;
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 12)));
    v_kpis JSONB := '{}'::jsonb;
    v_charts JSONB := '{}'::jsonb;
    v_rows JSONB := '[]'::jsonb;
    v_extra JSONB := '{}'::jsonb;
    v_total_count INT := 0;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff authorization required for institutional LMS reports';
    END IF;

    -- ------------------------------------------------------------------------
    -- REPORT 1: COURSE PROGRESS (Screenshot 3)
    -- ------------------------------------------------------------------------
    IF v_kind = 'course_progress' THEN
        WITH course_rows AS (
            SELECT
                c.id, c.title, c.thumbnail_url, c.academic_session,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COALESCE(ac.name, 'All Classes') AS class_name,
                c.publication_status,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL)::INT AS enrolled_count,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) = 0)::INT AS not_started_count,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) > 0 AND COALESCE(en.completion_pct, 0) < 100)::INT AS in_progress_count,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) >= 100)::INT AS completed_count,
                COALESCE(ROUND(AVG(en.completion_pct) FILTER (WHERE en.deleted_at IS NULL), 1), 0) AS completion_rate,
                COALESCE((
                    SELECT ROUND(AVG(sub_t.tot_sec) / 60.0)::INT
                    FROM (
                        SELECT SUM(stp.time_spent_seconds) AS tot_sec
                        FROM public.student_topic_progress stp
                        WHERE stp.course_id = c.id
                        GROUP BY stp.student_id
                    ) sub_t
                ), 0) AS avg_time_minutes
            FROM public.courses c
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
            LEFT JOIN public.lms_course_enrollments en ON en.course_id = c.id
            LEFT JOIN public.student_class_assignments sca ON sca.student_id = en.student_id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (v_session IS NULL OR c.academic_session = v_session)
              AND (v_course_id IS NULL OR c.id = v_course_id)
              AND (v_subject_id IS NULL OR c.subject_id = v_subject_id OR c.academic_subject_id = v_subject_id)
              AND (v_class_id IS NULL OR c.class_id = v_class_id OR sca.class_id = v_class_id)
              AND (v_section_id IS NULL OR c.section_id = v_section_id OR sca.section_id = v_section_id)
              AND (v_teacher_id IS NULL OR c.teacher_id = v_teacher_id)
              AND (v_status IS NULL OR LOWER(COALESCE(c.publication_status, 'draft')) = v_status)
              AND (v_search IS NULL OR LOWER(c.title || ' ' || COALESCE(sub.name, '')) LIKE '%' || v_search || '%')
            GROUP BY c.id, sub.name, asub.name, ac.name
        ),
        kpis_cte AS (
            SELECT
                COUNT(*)::INT AS total_courses,
                COALESCE(SUM(enrolled_count), 0)::INT AS enrolled_students,
                COALESCE(SUM(in_progress_count + completed_count), 0)::INT AS active_learners,
                COALESCE(SUM(completed_count), 0)::INT AS completed_courses,
                COALESCE(ROUND(AVG(completion_rate), 1), 0) AS avg_completion_rate,
                COALESCE(ROUND(AVG(avg_time_minutes))::INT, 0) AS avg_learning_minutes,
                COALESCE((SELECT COUNT(*) FROM public.lms_course_enrollments e2 WHERE e2.school_id = p_school_id AND e2.deleted_at IS NULL AND COALESCE(e2.completion_pct, 0) < 25 AND (e2.last_accessed_at IS NULL OR e2.last_accessed_at < NOW() - INTERVAL '14 days')), 0)::INT AS at_risk_learners,
                COALESCE((SELECT SUM(amount)::INT FROM public.xp_transactions xt WHERE xt.school_id = p_school_id AND LOWER(COALESCE(xt.source_type, '')) LIKE 'lms%'), 0) AS total_xp_earned
            FROM course_rows
        ),
        content_types AS (
            SELECT
                LOWER(COALESCE(ct.lesson_type, 'text')) AS ctype,
                COALESCE(ROUND(AVG(CASE WHEN stp.completed THEN 100 ELSE COALESCE(stp.progress_pct, 0) END), 1), 0) AS avg_pct
            FROM public.course_topics ct
            JOIN public.courses c ON c.id = ct.course_id
            LEFT JOIN public.student_topic_progress stp ON stp.topic_id = ct.id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ct.deleted_at IS NULL
              AND (v_course_id IS NULL OR c.id = v_course_id)
            GROUP BY LOWER(COALESCE(ct.lesson_type, 'text'))
        ),
        trend AS (
            SELECT
                TO_CHAR(gs::DATE, 'Mon DD') AS label,
                COALESCE((SELECT ROUND(AVG(stp.progress_pct), 1) FROM public.student_topic_progress stp WHERE stp.school_id = p_school_id AND stp.updated_at::DATE <= gs::DATE), 0) AS value
            FROM generate_series(
                COALESCE(v_date_from, CURRENT_DATE - INTERVAL '24 days')::DATE,
                COALESCE(v_date_to, CURRENT_DATE)::DATE,
                INTERVAL '4 days'
            ) gs
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            jsonb_build_object(
                'completion_donut', jsonb_build_object(
                    'completed', COALESCE((SELECT SUM(completed_count) FROM course_rows), 0),
                    'in_progress', COALESCE((SELECT SUM(in_progress_count) FROM course_rows), 0),
                    'not_started', COALESCE((SELECT SUM(not_started_count) FROM course_rows), 0),
                    'avg_rate', COALESCE((SELECT avg_completion_rate FROM kpis_cte), 0)
                ),
                'trend', COALESCE((SELECT jsonb_agg(row_to_json(t)::jsonb) FROM trend t), '[]'::jsonb),
                'by_content_type', COALESCE((SELECT jsonb_agg(row_to_json(ct)::jsonb) FROM content_types ct), '[]'::jsonb)
            ),
            (SELECT COUNT(*)::INT FROM course_rows),
            COALESCE((
                SELECT jsonb_agg(row_to_json(pg)::jsonb)
                FROM (SELECT * FROM course_rows ORDER BY enrolled_count DESC, title ASC LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_charts, v_total_count, v_rows;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'charts', v_charts, 'rows', v_rows, 'total_count', v_total_count, 'page', v_page, 'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT));

    -- ------------------------------------------------------------------------
    -- REPORT 2: STUDENT PROGRESS + INDIVIDUAL STUDENT DETAIL (Screenshot 4)
    -- ------------------------------------------------------------------------
    ELSIF v_kind = 'student_progress' THEN
        IF v_student_id IS NOT NULL THEN
            -- Detailed 7-tab view for one selected student
            RETURN jsonb_build_object(
                'report_kind', v_kind,
                'student_detail', jsonb_build_object(
                    'profile', (
                        SELECT jsonb_build_object(
                            'id', p.id, 'full_name', p.full_name,
                            'admission_number', COALESCE(p.admission_number, UPPER(LEFT(p.id::TEXT, 8))),
                            'avatar_url', p.avatar_url,
                            'class_name', COALESCE(ac.name, p.class, '-'),
                            'section_name', COALESCE(sec.name, '-'),
                            'xp_points', COALESCE(p.xp_points, 0),
                            'learning_streak', COALESCE(p.learning_streak, 0),
                            'status', COALESCE(p.status, 'Active')
                        )
                        FROM public.profiles p
                        LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
                        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
                        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
                        WHERE p.id = v_student_id AND p.school_id = p_school_id LIMIT 1
                    ),
                    'courses', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'course_id', c.id, 'title', c.title,
                            'subject_name', COALESCE(sub.name, asub.name, 'General'),
                            'progress_pct', ROUND(COALESCE(en.completion_pct, 0)),
                            'status', CASE WHEN COALESCE(en.completion_pct, 0) >= 100 THEN 'Completed' WHEN COALESCE(en.completion_pct, 0) > 0 THEN 'In Progress' ELSE 'Not Started' END,
                            'time_spent_minutes', COALESCE((SELECT ROUND(SUM(stp.time_spent_seconds) / 60.0)::INT FROM public.student_topic_progress stp WHERE stp.course_id = c.id AND stp.student_id = v_student_id), 0),
                            'xp_earned', COALESCE((SELECT SUM(stp.xp_amount_awarded)::INT FROM public.student_topic_progress stp WHERE stp.course_id = c.id AND stp.student_id = v_student_id), 0)
                        ) ORDER BY en.last_accessed_at DESC NULLS LAST)
                        FROM public.lms_course_enrollments en
                        JOIN public.courses c ON c.id = en.course_id
                        LEFT JOIN public.subjects sub ON sub.id = c.subject_id
                        LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
                        WHERE en.school_id = p_school_id AND en.student_id = v_student_id AND en.deleted_at IS NULL
                    ), '[]'::jsonb),
                    'lessons', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'topic_id', ct.id, 'title', ct.title, 'course_title', c.title,
                            'lesson_type', ct.lesson_type, 'completed', COALESCE(stp.completed, FALSE),
                            'progress_pct', ROUND(COALESCE(stp.progress_pct, 0)),
                            'time_spent_seconds', COALESCE(stp.time_spent_seconds, 0),
                            'last_accessed_at', stp.last_accessed_at
                        ) ORDER BY stp.last_accessed_at DESC NULLS LAST)
                        FROM public.student_topic_progress stp
                        JOIN public.course_topics ct ON ct.id = stp.topic_id
                        JOIN public.courses c ON c.id = stp.course_id
                        WHERE stp.school_id = p_school_id AND stp.student_id = v_student_id LIMIT 50
                    ), '[]'::jsonb),
                    'assignments', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'work_item_id', wi.id, 'title', wi.title, 'due_date', wi.due_date,
                            'max_marks', COALESCE(wi.max_marks, 100),
                            'submission_status', COALESCE(whs.submission_status, 'NOT_SUBMITTED'),
                            'marks_obtained', whs.marks_obtained,
                            'teacher_feedback', whs.teacher_feedback,
                            'submitted_at', whs.submitted_at
                        ) ORDER BY wi.due_date DESC NULLS LAST)
                        FROM public.work_items wi
                        LEFT JOIN public.work_homework_submissions whs ON whs.work_item_id = wi.id AND whs.student_id = v_student_id
                        WHERE wi.school_id = p_school_id AND wi.deleted_at IS NULL
                          AND UPPER(COALESCE(wi.work_type, '')) IN ('ASSIGNMENT', 'HOMEWORK', 'CLASSWORK')
                        LIMIT 30
                    ), '[]'::jsonb),
                    'quizzes', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'exam_id', e.id, 'title', e.title, 'score', es.score,
                            'total_marks', e.total_marks, 'is_pass', COALESCE(es.is_pass, FALSE),
                            'status', es.status, 'submitted_at', es.submitted_at
                        ) ORDER BY es.submitted_at DESC NULLS LAST)
                        FROM public.exam_submissions es
                        JOIN public.exams e ON e.id = es.exam_id
                        WHERE es.school_id = p_school_id AND es.student_id = v_student_id LIMIT 30
                    ), '[]'::jsonb),
                    'xp_ledger', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'id', xt.id, 'amount', xt.amount, 'source_type', xt.source_type,
                            'description', xt.description, 'created_at', xt.created_at
                        ) ORDER BY xt.created_at DESC)
                        FROM public.xp_transactions xt
                        WHERE xt.school_id = p_school_id AND xt.student_id = v_student_id LIMIT 30
                    ), '[]'::jsonb),
                    'activity_log', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'event', 'Completed / Viewed Lesson: ' || ct.title,
                            'course', c.title, 'timestamp', stp.last_accessed_at,
                            'progress_pct', ROUND(COALESCE(stp.progress_pct, 0))
                        ) ORDER BY stp.last_accessed_at DESC NULLS LAST)
                        FROM public.student_topic_progress stp
                        JOIN public.course_topics ct ON ct.id = stp.topic_id
                        JOIN public.courses c ON c.id = stp.course_id
                        WHERE stp.school_id = p_school_id AND stp.student_id = v_student_id LIMIT 25
                    ), '[]'::jsonb)
                )
            );
        END IF;

        WITH stu AS (
            SELECT
                pr.id, pr.full_name,
                COALESCE(pr.admission_number, UPPER(LEFT(pr.id::TEXT, 8))) AS admission_number,
                pr.avatar_url,
                sca.class_id, COALESCE(ac.name, pr.class, '-') AS class_name,
                sca.section_id, COALESCE(sec.name, '-') AS section_name,
                COUNT(DISTINCT en.course_id) FILTER (WHERE en.deleted_at IS NULL)::INT AS enrolled_courses,
                COUNT(DISTINCT en.course_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) >= 100)::INT AS completed_courses,
                COALESCE(ROUND(AVG(en.completion_pct) FILTER (WHERE en.deleted_at IS NULL), 1), 0) AS overall_progress,
                COALESCE((SELECT ROUND(SUM(stp.time_spent_seconds) / 60.0)::INT FROM public.student_topic_progress stp WHERE stp.student_id = pr.id), 0) AS learning_minutes,
                COALESCE((SELECT ROUND(AVG(es.score * 100.0 / NULLIF(e.total_marks, 0)), 1) FROM public.exam_submissions es JOIN public.exams e ON e.id = es.exam_id WHERE es.student_id = pr.id), 0) AS avg_score,
                COALESCE((SELECT SUM(xt.amount)::INT FROM public.xp_transactions xt WHERE xt.school_id = p_school_id AND xt.student_id = pr.id AND LOWER(COALESCE(xt.source_type, '')) LIKE 'lms%'), 0) AS lms_xp,
                MAX(en.last_accessed_at) AS last_active_at,
                CASE
                    WHEN MAX(en.last_accessed_at) >= NOW() - INTERVAL '14 days' AND COALESCE(AVG(en.completion_pct), 0) >= 40 THEN 'active'
                    WHEN COUNT(en.id) > 0 AND COALESCE(AVG(en.completion_pct), 0) < 25 THEN 'at_risk'
                    ELSE 'needs_attention'
                END AS learner_status
            FROM public.profiles pr
            LEFT JOIN public.student_class_assignments sca ON sca.student_id = pr.id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
            LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
            LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
            LEFT JOIN public.lms_course_enrollments en ON en.student_id = pr.id AND en.deleted_at IS NULL
            WHERE pr.school_id = p_school_id AND LOWER(COALESCE(pr.role, '')) = 'student'
              AND (v_class_id IS NULL OR sca.class_id = v_class_id)
              AND (v_section_id IS NULL OR sca.section_id = v_section_id)
              AND (v_course_id IS NULL OR en.course_id = v_course_id)
              AND (v_search IS NULL OR LOWER(pr.full_name || ' ' || COALESCE(pr.admission_number, '')) LIKE '%' || v_search || '%')
            GROUP BY pr.id, sca.class_id, ac.name, sca.section_id, sec.name
        ),
        kpis_cte AS (
            SELECT
                COUNT(*)::INT AS total_students,
                COUNT(*) FILTER (WHERE enrolled_courses > 0)::INT AS active_learners,
                COUNT(*) FILTER (WHERE completed_courses > 0)::INT AS completed_at_least_one,
                COALESCE(ROUND(AVG(overall_progress), 1), 0) AS avg_course_completion,
                COALESCE(ROUND(AVG(learning_minutes))::INT, 0) AS avg_learning_minutes,
                COALESCE(SUM(lms_xp), 0)::INT AS total_xp_earned,
                COUNT(*) FILTER (WHERE learner_status = 'at_risk')::INT AS at_risk_count
            FROM stu
        ),
        filtered AS (
            SELECT * FROM stu WHERE v_status IS NULL OR learner_status = v_status
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg(row_to_json(pg)::jsonb)
                FROM (SELECT * FROM filtered ORDER BY overall_progress DESC, full_name ASC LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_total_count, v_rows;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'rows', v_rows, 'total_count', v_total_count, 'page', v_page, 'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT));

    -- ------------------------------------------------------------------------
    -- REPORT 3: LESSON & MODULE PROGRESS (Strictly Content-Level Aggregates Only)
    -- ------------------------------------------------------------------------
    ELSIF v_kind = 'lesson_module_progress' THEN
        -- Pick default course if omitted so module hierarchy always populates meaningfully
        IF v_course_id IS NULL THEN
            SELECT c.id INTO v_course_id FROM public.courses c
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
            ORDER BY (SELECT COUNT(*) FROM public.course_chapters ch WHERE ch.course_id = c.id AND ch.deleted_at IS NULL) DESC, c.created_at DESC
            LIMIT 1;
        END IF;

        WITH mod_base AS (
            SELECT
                ch.id, ch.title, ch.chapter_order, ch.course_id, ch.is_published, ch.updated_at,
                COALESCE(ch.estimated_duration_minutes, 30) AS est_minutes,
                COUNT(DISTINCT ct.id) FILTER (WHERE ct.deleted_at IS NULL)::INT AS lesson_count,
                COUNT(DISTINCT ct.id) FILTER (WHERE ct.deleted_at IS NULL AND ct.is_published = TRUE)::INT AS published_lessons,
                COALESCE(ROUND(AVG(CASE WHEN stp.completed THEN 100 ELSE COALESCE(stp.progress_pct, 0) END), 1), 0) AS completion_rate,
                COALESCE(ROUND(AVG(stp.time_spent_seconds) / 60.0)::INT, 0) AS avg_time_minutes,
                COALESCE((
                    SELECT jsonb_agg(jsonb_build_object(
                        'id', t.id, 'title', t.title, 'topic_order', t.topic_order,
                        'lesson_type', LOWER(COALESCE(t.lesson_type, 'text')),
                        'duration_minutes', GREATEST(5, ROUND(COALESCE(t.media_duration_seconds, 600) / 60.0)::INT),
                        'is_published', t.is_published,
                        'views_count', (SELECT COUNT(*)::INT FROM public.student_topic_progress stp2 WHERE stp2.topic_id = t.id),
                        'completions_count', (SELECT COUNT(*)::INT FROM public.student_topic_progress stp2 WHERE stp2.topic_id = t.id AND stp2.completed = TRUE),
                        'completion_pct', COALESCE((SELECT ROUND(AVG(CASE WHEN stp2.completed THEN 100 ELSE COALESCE(stp2.progress_pct, 0) END), 1) FROM public.student_topic_progress stp2 WHERE stp2.topic_id = t.id), 0),
                        'avg_time_minutes', COALESCE((SELECT ROUND(AVG(stp2.time_spent_seconds) / 60.0)::INT FROM public.student_topic_progress stp2 WHERE stp2.topic_id = t.id), 0),
                        'dropoff_pct', COALESCE((SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE stp2.completed = FALSE) / NULLIF(COUNT(*), 0), 1) FROM public.student_topic_progress stp2 WHERE stp2.topic_id = t.id), 0)
                    ) ORDER BY t.topic_order ASC)
                    FROM public.course_topics t
                    WHERE t.chapter_id = ch.id AND t.deleted_at IS NULL
                ), '[]'::jsonb) AS lessons
            FROM public.course_chapters ch
            LEFT JOIN public.course_topics ct ON ct.chapter_id = ch.id AND ct.deleted_at IS NULL
            LEFT JOIN public.student_topic_progress stp ON stp.topic_id = ct.id
            WHERE ch.school_id = p_school_id AND ch.deleted_at IS NULL
              AND (v_course_id IS NULL OR ch.course_id = v_course_id)
            GROUP BY ch.id
            ORDER BY ch.chapter_order ASC
        ),
        kpis_cte AS (
            SELECT
                (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL) AS total_courses,
                COUNT(*)::INT AS total_modules,
                COALESCE(SUM(lesson_count), 0)::INT AS total_lessons,
                COALESCE(SUM(published_lessons), 0)::INT AS published_lessons,
                GREATEST(0, COALESCE(SUM(lesson_count - published_lessons), 0))::INT AS draft_lessons,
                COUNT(*) FILTER (WHERE completion_rate >= 100)::INT AS completed_modules,
                COUNT(*) FILTER (WHERE completion_rate > 0 AND completion_rate < 100)::INT AS in_progress_modules,
                COUNT(*) FILTER (WHERE completion_rate = 0)::INT AS not_started_modules,
                COALESCE(ROUND(AVG(completion_rate), 1), 0) AS module_completion_rate,
                COALESCE(ROUND(AVG(avg_time_minutes))::INT, 0) AS avg_time_minutes
            FROM mod_base
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            COALESCE((SELECT jsonb_agg(row_to_json(m)::jsonb) FROM mod_base m), '[]'::jsonb),
            (SELECT row_to_json(cinfo)::jsonb FROM (
                SELECT c.id, c.title, COALESCE(sub.name, asub.name, 'General') AS subject_name
                FROM public.courses c
                LEFT JOIN public.subjects sub ON sub.id = c.subject_id
                LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
                WHERE c.id = v_course_id
            ) cinfo)
        INTO v_kpis, v_rows, v_extra;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'modules', v_rows, 'course', COALESCE(v_extra, '{}'::jsonb));

    -- ------------------------------------------------------------------------
    -- REPORT 4: ASSIGNMENT REPORTS (Aggregated over Work Management `work_items`)
    -- ------------------------------------------------------------------------
    ELSIF v_kind = 'assignment_reports' THEN
        WITH base AS (
            SELECT
                wi.id, wi.title, wi.course_id, COALESCE(c.title, 'Work Management') AS course_title,
                COALESCE(ch.title, 'General Module') AS module_title,
                COALESCE(wi.assignment_type_code, wi.work_type, 'WORKSHEET') AS assignment_type,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COALESCE(ac.name, 'All Classes') AS class_name,
                wi.due_date, COALESCE(wi.max_marks, 100) AS max_marks,
                COALESCE((
                    SELECT COUNT(DISTINCT sca.student_id)::INT FROM public.student_class_assignments sca
                    WHERE sca.school_id = wi.school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
                      AND (wi.class_id IS NULL OR sca.class_id = wi.class_id)
                      AND (wi.section_id IS NULL OR sca.section_id = wi.section_id)
                ), 0) AS assigned_count,
                COALESCE((SELECT COUNT(*)::INT FROM public.work_homework_submissions whs WHERE whs.work_item_id = wi.id AND whs.submission_status IN ('SUBMITTED', 'LATE', 'UNDER_REVIEW', 'EVALUATED')), 0) AS submitted_count,
                COALESCE((SELECT COUNT(*)::INT FROM public.work_homework_submissions whs WHERE whs.work_item_id = wi.id AND whs.submission_status = 'EVALUATED'), 0) AS evaluated_count,
                COALESCE((SELECT ROUND(AVG(whs.marks_obtained * 100.0 / NULLIF(wi.max_marks, 0)), 1) FROM public.work_homework_submissions whs WHERE whs.work_item_id = wi.id AND whs.marks_obtained IS NOT NULL), 0) AS avg_score_pct,
                (wi.due_date IS NOT NULL AND wi.due_date < CURRENT_DATE AND wi.status NOT IN ('COMPLETED', 'RESOLVED', 'DONE')) AS is_overdue
            FROM public.work_items wi
            LEFT JOIN public.courses c ON c.id = wi.course_id
            LEFT JOIN public.course_chapters ch ON ch.id = wi.chapter_id
            LEFT JOIN public.subjects sub ON sub.id = COALESCE(wi.subject_id, c.subject_id)
            LEFT JOIN public.academic_subjects asub ON asub.id = COALESCE(wi.subject_id, c.academic_subject_id)
            LEFT JOIN public.academic_classes ac ON ac.id = wi.class_id
            WHERE wi.school_id = p_school_id AND wi.deleted_at IS NULL
              AND UPPER(COALESCE(wi.work_type, '')) IN ('ASSIGNMENT', 'HOMEWORK', 'CLASSWORK')
              AND (v_course_id IS NULL OR wi.course_id = v_course_id)
              AND (v_subject_id IS NULL OR wi.subject_id = v_subject_id)
              AND (v_class_id IS NULL OR wi.class_id = v_class_id)
              AND (v_section_id IS NULL OR wi.section_id = v_section_id)
              AND (v_search IS NULL OR LOWER(wi.title || ' ' || COALESCE(c.title, '')) LIKE '%' || v_search || '%')
        ),
        kpis_cte AS (
            SELECT
                COUNT(*)::INT AS total_assignments,
                COALESCE(SUM(assigned_count), 0)::INT AS assigned_students,
                COALESCE(SUM(submitted_count), 0)::INT AS submitted_count,
                COALESCE(SUM(GREATEST(0, assigned_count - submitted_count)), 0)::INT AS pending_count,
                COALESCE(SUM(CASE WHEN is_overdue THEN GREATEST(0, assigned_count - submitted_count) ELSE 0 END), 0)::INT AS overdue_count,
                COALESCE(ROUND(AVG(NULLIF(avg_score_pct, 0)), 1), 0) AS average_score,
                CASE WHEN SUM(assigned_count) > 0 THEN ROUND(100.0 * SUM(submitted_count) / SUM(assigned_count), 1) ELSE 0 END AS completion_rate
            FROM base
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            jsonb_build_object(
                'submission_donut', (SELECT jsonb_build_object('submitted', submitted_count, 'pending', pending_count, 'overdue', overdue_count, 'rate', completion_rate) FROM kpis_cte),
                'performance_bars', COALESCE((SELECT jsonb_agg(jsonb_build_object('label', LEFT(b.title, 18), 'score', b.avg_score_pct, 'completion', CASE WHEN b.assigned_count > 0 THEN ROUND(100.0 * b.submitted_count / b.assigned_count, 1) ELSE 0 END)) FROM (SELECT * FROM base LIMIT 8) b), '[]'::jsonb)
            ),
            (SELECT COUNT(*)::INT FROM base),
            COALESCE((
                SELECT jsonb_agg(row_to_json(pg)::jsonb)
                FROM (
                    SELECT b.*, GREATEST(0, b.assigned_count - b.submitted_count) AS pending_count,
                        CASE WHEN b.assigned_count > 0 THEN ROUND(100.0 * b.submitted_count / b.assigned_count, 1) ELSE 0 END AS completion_pct
                    FROM base b
                    ORDER BY b.due_date DESC NULLS LAST
                    LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)
                ) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_charts, v_total_count, v_rows;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'charts', v_charts, 'rows', v_rows, 'total_count', v_total_count, 'page', v_page, 'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT));

    -- ------------------------------------------------------------------------
    -- REPORT 5: QUIZ & ASSESSMENT REPORTS (Reuses exams, exam_questions, exam_submissions)
    -- ------------------------------------------------------------------------
    ELSIF v_kind = 'quiz_reports' THEN
        WITH qz AS (
            SELECT
                e.id AS exam_id, e.title AS assessment_title,
                COALESCE(e.exam_type, 'quiz') AS assessment_type,
                COALESCE(c.title, 'Standalone / Exam') AS course_title,
                COALESCE(ch.title, 'General Module') AS module_title,
                COALESCE(sub.name, asub.name, e.subject_name, 'General') AS subject_name,
                COALESCE(e.total_marks, 100) AS total_marks,
                (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.exam_id = e.id) AS total_questions,
                COALESCE((SELECT COUNT(DISTINCT en.student_id)::INT FROM public.lms_course_enrollments en WHERE c.id IS NOT NULL AND en.course_id = c.id AND en.deleted_at IS NULL), 0) AS assigned_count,
                COUNT(es.id)::INT AS attempts_count,
                COUNT(es.id) FILTER (WHERE es.is_pass = TRUE)::INT AS pass_count,
                COALESCE(ROUND(AVG(es.score * 100.0 / NULLIF(e.total_marks, 0)), 1), 0) AS avg_score_pct,
                COALESCE(ROUND(100.0 * COUNT(es.id) FILTER (WHERE es.is_pass = TRUE) / NULLIF(COUNT(es.id), 0), 1), 0) AS pass_rate_pct
            FROM public.exams e
            LEFT JOIN public.course_topics ct ON ct.exam_id = e.id AND ct.deleted_at IS NULL
            LEFT JOIN public.course_chapters ch ON ch.id = ct.chapter_id
            LEFT JOIN public.courses c ON c.id = ct.course_id
            LEFT JOIN public.subjects sub ON sub.id = e.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = e.subject_id
            LEFT JOIN public.exam_submissions es ON es.exam_id = e.id
            WHERE e.school_id = p_school_id
              AND (v_course_id IS NULL OR c.id = v_course_id)
              AND (v_subject_id IS NULL OR e.subject_id = v_subject_id)
              AND (v_search IS NULL OR LOWER(e.title || ' ' || COALESCE(c.title, '')) LIKE '%' || v_search || '%')
            GROUP BY e.id, c.id, c.title, ch.title, sub.name, asub.name
        ),
        sub_dist AS (
            SELECT
                COUNT(*) FILTER (WHERE (es.score * 100.0 / NULLIF(e.total_marks, 0)) >= 90)::INT AS excellent,
                COUNT(*) FILTER (WHERE (es.score * 100.0 / NULLIF(e.total_marks, 0)) >= 75 AND (es.score * 100.0 / NULLIF(e.total_marks, 0)) < 90)::INT AS good,
                COUNT(*) FILTER (WHERE (es.score * 100.0 / NULLIF(e.total_marks, 0)) >= 50 AND (es.score * 100.0 / NULLIF(e.total_marks, 0)) < 75)::INT AS average,
                COUNT(*) FILTER (WHERE (es.score * 100.0 / NULLIF(e.total_marks, 0)) < 50)::INT AS needs_support
            FROM public.exam_submissions es
            JOIN public.exams e ON e.id = es.exam_id
            WHERE e.school_id = p_school_id
        ),
        q_analysis AS (
            SELECT
                eq.id, eq.question_text, COALESCE(eq.question_type, 'mcq') AS question_type,
                COALESCE(eq.difficulty, 'Medium') AS difficulty,
                e.title AS exam_title,
                COUNT(es.id)::INT AS attempts_count,
                COUNT(es.id) FILTER (WHERE es.answers ? eq.id::TEXT AND LOWER(TRIM(COALESCE(es.answers->>eq.id::TEXT, ''))) = LOWER(TRIM(COALESCE(eq.correct_answer, ''))))::INT AS correct_count,
                COUNT(es.id) FILTER (WHERE NOT (es.answers ? eq.id::TEXT) OR TRIM(COALESCE(es.answers->>eq.id::TEXT, '')) = '')::INT AS skipped_count
            FROM public.exam_questions eq
            JOIN public.exams e ON e.id = eq.exam_id
            LEFT JOIN public.exam_submissions es ON es.exam_id = e.id
            WHERE e.school_id = p_school_id
            GROUP BY eq.id, e.title
            ORDER BY attempts_count DESC, eq.order_number ASC
            LIMIT 40
        ),
        kpis_cte AS (
            SELECT
                COUNT(*)::INT AS total_assessments,
                COALESCE(SUM(GREATEST(assigned_count, attempts_count)), 0)::INT AS assigned_students,
                COALESCE(SUM(attempts_count), 0)::INT AS completed_attempts,
                COALESCE(SUM(GREATEST(0, assigned_count - attempts_count)), 0)::INT AS not_attempted,
                COALESCE(ROUND(AVG(NULLIF(avg_score_pct, 0)), 1), 0) AS average_score,
                COALESCE(ROUND(AVG(NULLIF(pass_rate_pct, 0)), 1), 0) AS pass_rate,
                COALESCE((SELECT SUM(amount)::INT FROM public.xp_transactions WHERE school_id = p_school_id AND LOWER(COALESCE(source_type, '')) IN ('lms_quiz', 'exam')), 0) AS total_xp_awarded
            FROM qz
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            jsonb_build_object(
                'performance_donut', (SELECT row_to_json(sd)::jsonb FROM sub_dist sd),
                'question_analysis', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                    'id', qa.id, 'question_text', qa.question_text, 'question_type', qa.question_type,
                    'difficulty', qa.difficulty, 'exam_title', qa.exam_title,
                    'attempts', qa.attempts_count, 'correct', qa.correct_count,
                    'skipped', qa.skipped_count,
                    'incorrect', GREATEST(0, qa.attempts_count - qa.correct_count - qa.skipped_count),
                    'accuracy_pct', CASE WHEN qa.attempts_count > 0 THEN ROUND(100.0 * qa.correct_count / qa.attempts_count, 1) ELSE 0 END
                )) FROM q_analysis qa), '[]'::jsonb)
            ),
            (SELECT COUNT(*)::INT FROM qz),
            COALESCE((
                SELECT jsonb_agg(row_to_json(pg)::jsonb)
                FROM (SELECT * FROM qz ORDER BY attempts_count DESC, assessment_title ASC LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_charts, v_total_count, v_rows;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'charts', v_charts, 'rows', v_rows, 'total_count', v_total_count, 'page', v_page, 'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT));

    -- ------------------------------------------------------------------------
    -- REPORT 6: ENGAGEMENT & ACTIVITY (Strictly Real LMS Events)
    -- ------------------------------------------------------------------------
    ELSIF v_kind = 'engagement_activity' THEN
        WITH eng_course AS (
            SELECT
                c.id, c.title AS course_title,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL)::INT AS enrolled,
                COUNT(DISTINCT stp.student_id) FILTER (WHERE stp.last_accessed_at >= NOW() - INTERVAL '30 days')::INT AS active_learners,
                COUNT(stp.id)::INT AS lesson_views,
                COALESCE(ROUND(AVG(stp.time_spent_seconds) / 60.0)::INT, 0) AS avg_minutes_learner,
                COALESCE(SUM(stp.xp_amount_awarded), 0)::INT AS xp_earned,
                CASE WHEN COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL) > 0
                     THEN ROUND(100.0 * COUNT(DISTINCT stp.student_id) FILTER (WHERE stp.last_accessed_at >= NOW() - INTERVAL '30 days') / COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL), 1)
                     ELSE 0 END AS engagement_rate
            FROM public.courses c
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.lms_course_enrollments en ON en.course_id = c.id
            LEFT JOIN public.student_topic_progress stp ON stp.course_id = c.id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (v_course_id IS NULL OR c.id = v_course_id)
              AND (v_search IS NULL OR LOWER(c.title) LIKE '%' || v_search || '%')
            GROUP BY c.id, sub.name, asub.name
        ),
        type_views AS (
            SELECT
                LOWER(COALESCE(ct.lesson_type, 'text')) AS content_type,
                COUNT(stp.id)::INT AS views_count
            FROM public.course_topics ct
            JOIN public.courses c ON c.id = ct.course_id
            LEFT JOIN public.student_topic_progress stp ON stp.topic_id = ct.id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ct.deleted_at IS NULL
            GROUP BY LOWER(COALESCE(ct.lesson_type, 'text'))
        ),
        trend AS (
            SELECT
                TO_CHAR(gs::DATE, 'Mon DD') AS label,
                COALESCE((SELECT COUNT(*)::INT FROM public.student_topic_progress stp WHERE stp.school_id = p_school_id AND stp.last_accessed_at::DATE = gs::DATE), 0) AS value
            FROM generate_series(CURRENT_DATE - INTERVAL '12 days', CURRENT_DATE, INTERVAL '2 days') gs
        ),
        kpis_cte AS (
            SELECT
                COALESCE(SUM(enrolled), 0)::INT AS assigned_learners,
                COALESCE(SUM(active_learners), 0)::INT AS active_learners,
                COALESCE(ROUND(AVG(avg_minutes_learner))::INT, 0) AS avg_learning_minutes,
                COALESCE(SUM(lesson_views), 0)::INT AS total_sessions,
                COALESCE(SUM(lesson_views), 0)::INT AS lesson_views,
                COALESCE(ROUND(AVG(engagement_rate), 1), 0) AS engagement_rate,
                COALESCE(SUM(xp_earned), 0)::INT AS total_xp_earned,
                COALESCE((SELECT COUNT(DISTINCT student_id)::INT FROM public.student_topic_progress WHERE school_id = p_school_id AND last_accessed_at >= CURRENT_DATE - INTERVAL '1 day'), 0) AS daily_active_learners
            FROM eng_course
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            jsonb_build_object(
                'activity_trend', COALESCE((SELECT jsonb_agg(row_to_json(t)::jsonb) FROM trend t), '[]'::jsonb),
                'content_breakdown', COALESCE((SELECT jsonb_agg(row_to_json(tv)::jsonb) FROM type_views tv), '[]'::jsonb),
                'activity_timeline', COALESCE((
                    SELECT jsonb_agg(jsonb_build_object(
                        'activity', 'Lesson ' || CASE WHEN stp.completed THEN 'Completed' ELSE 'Viewed' END,
                        'lesson_title', ct.title, 'course_title', c.title,
                        'event_type', LOWER(COALESCE(ct.lesson_type, 'text')),
                        'student_name', pr.full_name, 'timestamp', stp.last_accessed_at
                    ) ORDER BY stp.last_accessed_at DESC NULLS LAST)
                    FROM public.student_topic_progress stp
                    JOIN public.course_topics ct ON ct.id = stp.topic_id
                    JOIN public.courses c ON c.id = stp.course_id
                    JOIN public.profiles pr ON pr.id = stp.student_id
                    WHERE stp.school_id = p_school_id LIMIT 25
                ), '[]'::jsonb)
            ),
            (SELECT COUNT(*)::INT FROM eng_course),
            COALESCE((
                SELECT jsonb_agg(row_to_json(pg)::jsonb)
                FROM (SELECT * FROM eng_course ORDER BY lesson_views DESC, enrolled DESC LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_charts, v_total_count, v_rows;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'charts', v_charts, 'rows', v_rows, 'total_count', v_total_count, 'page', v_page, 'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT));

    -- ------------------------------------------------------------------------
    -- REPORT 7: COMPLETION & CERTIFICATES (Screenshot 9)
    -- ------------------------------------------------------------------------
    ELSIF v_kind = 'completion_certificates' THEN
        WITH comp_rows AS (
            SELECT
                c.id AS course_id, c.title AS course_title,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COALESCE(ac.name, 'All Classes') AS class_name,
                c.enable_certificates, c.certificate_eligibility_rules, c.certificate_template_id,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL)::INT AS enrolled,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) >= 100)::INT AS completed,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) > 0 AND COALESCE(en.completion_pct, 0) < 100)::INT AS in_progress,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) = 0)::INT AS not_started,
                COALESCE(ROUND(AVG(en.completion_pct) FILTER (WHERE en.deleted_at IS NULL), 1), 0) AS completion_rate,
                (SELECT COUNT(*)::INT FROM public.lms_certificates lc WHERE lc.course_id = c.id AND lc.school_id = p_school_id AND lc.status = 'issued' AND lc.deleted_at IS NULL) AS certificates_issued,
                (SELECT COALESCE(SUM(lc.download_count), 0)::INT FROM public.lms_certificates lc WHERE lc.course_id = c.id AND lc.school_id = p_school_id AND lc.deleted_at IS NULL) AS certificates_downloaded,
                COALESCE(SUM(CASE WHEN COALESCE(en.course_xp_awarded, FALSE) THEN COALESCE(c.xp_reward, 0) ELSE 0 END) FILTER (WHERE en.deleted_at IS NULL), 0)::INT AS xp_earned
            FROM public.courses c
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
            LEFT JOIN public.lms_course_enrollments en ON en.course_id = c.id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (v_course_id IS NULL OR c.id = v_course_id)
              AND (v_search IS NULL OR LOWER(c.title) LIKE '%' || v_search || '%')
            GROUP BY c.id, sub.name, asub.name, ac.name
        ),
        certs_list AS (
            SELECT
                lc.id, lc.certificate_number, lc.verification_token, lc.certificate_title,
                lc.course_id, c.title AS course_title,
                lc.student_id, pr.full_name AS student_name,
                COALESCE(pr.admission_number, '') AS admission_number,
                lc.completion_pct, lc.final_score_pct, lc.xp_earned, lc.status,
                lc.issued_at, lc.revoked_at, lc.revoke_reason, lc.download_count
            FROM public.lms_certificates lc
            JOIN public.courses c ON c.id = lc.course_id
            JOIN public.profiles pr ON pr.id = lc.student_id
            WHERE lc.school_id = p_school_id AND lc.deleted_at IS NULL
              AND (v_course_id IS NULL OR lc.course_id = v_course_id)
            ORDER BY lc.issued_at DESC
            LIMIT 80
        ),
        kpis_cte AS (
            SELECT
                COALESCE(SUM(enrolled), 0)::INT AS enrolled_learners,
                COALESCE(SUM(completed), 0)::INT AS completed_courses,
                COALESCE(SUM(in_progress), 0)::INT AS in_progress,
                COALESCE(SUM(not_started), 0)::INT AS not_started,
                COALESCE((SELECT COUNT(*)::INT FROM public.lms_certificates WHERE school_id = p_school_id AND status = 'issued' AND deleted_at IS NULL), 0) AS certificates_issued,
                COALESCE((SELECT COUNT(*)::INT FROM public.lms_certificates WHERE school_id = p_school_id AND status = 'revoked' AND deleted_at IS NULL), 0) AS certificates_revoked,
                COALESCE((SELECT SUM(download_count)::INT FROM public.lms_certificates WHERE school_id = p_school_id AND deleted_at IS NULL), 0) AS certificates_downloaded,
                COALESCE(SUM(xp_earned), 0)::INT AS total_xp_earned,
                COALESCE(ROUND(AVG(completion_rate), 1), 0) AS overall_completion_rate
            FROM comp_rows
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            jsonb_build_object(
                'completion_donut', (SELECT jsonb_build_object('completed', completed_courses, 'in_progress', in_progress, 'not_started', not_started, 'rate', overall_completion_rate) FROM kpis_cte),
                'certificates', COALESCE((SELECT jsonb_agg(row_to_json(cl)::jsonb) FROM certs_list cl), '[]'::jsonb)
            ),
            (SELECT COUNT(*)::INT FROM comp_rows),
            COALESCE((
                SELECT jsonb_agg(row_to_json(pg)::jsonb)
                FROM (SELECT * FROM comp_rows ORDER BY completed DESC, course_title ASC LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_charts, v_total_count, v_rows;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'charts', v_charts, 'rows', v_rows, 'total_count', v_total_count, 'page', v_page, 'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT));
    END IF;

    RAISE EXCEPTION 'INVALID_REPORT_KIND: Unsupported LMS report %', v_kind;
END;
$$;


-- ----------------------------------------------------------------------------
-- 7. Completion & Certificates Management Stored Procedure
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lms_certificates_ops(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_action TEXT,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) NOT IN ('student', 'parent', 'candidate', 'guest', 'applicant');
    v_act TEXT := LOWER(COALESCE(p_action, 'list'));
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_student_id UUID := NULLIF(p_payload->>'student_id', '')::UUID;
    v_cert_id UUID := NULLIF(p_payload->>'certificate_id', '')::UUID;
    v_course RECORD;
    v_en RECORD;
    v_rules JSONB;
    v_min_pct NUMERIC;
    v_req_quiz BOOLEAN;
    v_failed_quizzes INT := 0;
    v_cert_num TEXT;
    v_token TEXT;
    v_new_id UUID;
    v_issued_cnt INT := 0;
    v_items JSONB := '[]'::jsonb;
BEGIN
    IF v_act = 'verify' THEN
        SELECT row_to_json(v)::jsonb INTO v_items
        FROM (
            SELECT
                lc.certificate_number, lc.certificate_title, lc.status,
                lc.issued_at, lc.revoked_at, lc.revoke_reason,
                lc.completion_pct, lc.xp_earned,
                pr.full_name AS student_name,
                c.title AS course_title,
                sch.name AS school_name
            FROM public.lms_certificates lc
            JOIN public.profiles pr ON pr.id = lc.student_id
            JOIN public.courses c ON c.id = lc.course_id
            JOIN public.schools sch ON sch.id = lc.school_id
            WHERE lc.deleted_at IS NULL
              AND (lc.certificate_number = TRIM(p_payload->>'code') OR lc.verification_token = TRIM(p_payload->>'code'))
            LIMIT 1
        ) v;
        IF v_items IS NULL THEN
            RETURN jsonb_build_object('valid', FALSE, 'message', 'Certificate record not found');
        END IF;
        RETURN jsonb_build_object('valid', (v_items->>'status') = 'issued', 'certificate', v_items);
    END IF;

    IF NOT v_is_staff AND v_act NOT IN ('my_certificates', 'increment_download') THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff privileges required';
    END IF;

    IF v_act = 'issue' THEN
        SELECT * INTO v_course FROM public.courses WHERE id = v_course_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_course.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Course not found'; END IF;

        v_rules := COALESCE(v_course.certificate_eligibility_rules, '{"min_completion_pct":100,"require_quizzes":true}'::jsonb);
        v_min_pct := COALESCE((v_rules->>'min_completion_pct')::NUMERIC, 100);
        v_req_quiz := COALESCE((v_rules->>'require_quizzes')::BOOLEAN, FALSE);

        SELECT * INTO v_en FROM public.lms_course_enrollments
        WHERE school_id = p_school_id AND course_id = v_course_id AND student_id = v_student_id AND deleted_at IS NULL
        LIMIT 1;
        IF v_en.id IS NULL THEN
            RAISE EXCEPTION 'ELIGIBILITY_FAILED: Student is not enrolled in this course';
        END IF;
        IF COALESCE(v_en.completion_pct, 0) < v_min_pct THEN
            RAISE EXCEPTION 'ELIGIBILITY_FAILED: Learner completion % is below required %', ROUND(COALESCE(v_en.completion_pct, 0))::TEXT || '%', ROUND(v_min_pct)::TEXT || '%';
        END IF;

        IF v_req_quiz THEN
            SELECT COUNT(*)::INT INTO v_failed_quizzes
            FROM public.course_topics ct
            WHERE ct.course_id = v_course_id AND ct.deleted_at IS NULL AND LOWER(COALESCE(ct.lesson_type, '')) = 'quiz' AND ct.exam_id IS NOT NULL
              AND NOT EXISTS (
                  SELECT 1 FROM public.exam_submissions es
                  WHERE es.exam_id = ct.exam_id AND es.student_id = v_student_id AND COALESCE(es.is_pass, FALSE) = TRUE
              );
            IF v_failed_quizzes > 0 THEN
                RAISE EXCEPTION 'ELIGIBILITY_FAILED: Student has % unpassed quiz assessment(s) in this course', v_failed_quizzes;
            END IF;
        END IF;

        -- Return existing valid certificate if already issued
        SELECT id INTO v_new_id FROM public.lms_certificates
        WHERE school_id = p_school_id AND course_id = v_course_id AND student_id = v_student_id AND status = 'issued' AND deleted_at IS NULL LIMIT 1;
        IF v_new_id IS NOT NULL THEN
            RETURN jsonb_build_object('success', TRUE, 'certificate_id', v_new_id, 'already_issued', TRUE);
        END IF;

        v_cert_num := 'LMS-' || TO_CHAR(NOW(), 'YYYY') || '-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 8));
        v_token := LOWER(REPLACE(gen_random_uuid()::TEXT, '-', ''));

        INSERT INTO public.lms_certificates (
            school_id, course_id, student_id, enrollment_id, template_id,
            certificate_number, verification_token, certificate_title,
            completion_pct, xp_earned, eligibility_snapshot, status, issued_by
        )
        VALUES (
            p_school_id, v_course_id, v_student_id, v_en.id,
            COALESCE(NULLIF(p_payload->>'template_id', '')::UUID, v_course.certificate_template_id),
            v_cert_num, v_token, 'Certificate of Completion — ' || v_course.title,
            COALESCE(v_en.completion_pct, 100), COALESCE(v_course.xp_reward, 0),
            v_rules, 'issued', p_actor_id
        )
        RETURNING id INTO v_new_id;

        UPDATE public.lms_course_enrollments SET certificate_code = v_cert_num, updated_at = NOW() WHERE id = v_en.id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'issue_certificate', 'lms_certificate', v_cert_num, 'Issued LMS certificate for course ' || v_course.title);
        RETURN jsonb_build_object('success', TRUE, 'certificate_id', v_new_id, 'certificate_number', v_cert_num, 'verification_token', v_token);

    ELSIF v_act = 'bulk_issue_eligible' THEN
        SELECT * INTO v_course FROM public.courses WHERE id = v_course_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_course.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Course not found'; END IF;
        v_min_pct := COALESCE((v_course.certificate_eligibility_rules->>'min_completion_pct')::NUMERIC, 100);

        FOR v_en IN
            SELECT en.* FROM public.lms_course_enrollments en
            WHERE en.school_id = p_school_id AND en.course_id = v_course_id AND en.deleted_at IS NULL
              AND COALESCE(en.completion_pct, 0) >= v_min_pct
              AND NOT EXISTS (SELECT 1 FROM public.lms_certificates lc WHERE lc.course_id = v_course_id AND lc.student_id = en.student_id AND lc.status = 'issued' AND lc.deleted_at IS NULL)
        LOOP
            v_cert_num := 'LMS-' || TO_CHAR(NOW(), 'YYYY') || '-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 8));
            v_token := LOWER(REPLACE(gen_random_uuid()::TEXT, '-', ''));
            INSERT INTO public.lms_certificates (
                school_id, course_id, student_id, enrollment_id, template_id,
                certificate_number, verification_token, certificate_title,
                completion_pct, xp_earned, eligibility_snapshot, status, issued_by
            )
            VALUES (
                p_school_id, v_course_id, v_en.student_id, v_en.id, v_course.certificate_template_id,
                v_cert_num, v_token, 'Certificate of Completion — ' || v_course.title,
                COALESCE(v_en.completion_pct, 100), COALESCE(v_course.xp_reward, 0),
                COALESCE(v_course.certificate_eligibility_rules, '{}'::jsonb), 'issued', p_actor_id
            );
            v_issued_cnt := v_issued_cnt + 1;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE, 'issued_count', v_issued_cnt);

    ELSIF v_act = 'revoke' THEN
        UPDATE public.lms_certificates
        SET status = 'revoked', revoked_by = p_actor_id, revoked_at = NOW(),
            revoke_reason = COALESCE(NULLIF(TRIM(p_payload->>'reason'), ''), 'Revoked by administrator'),
            updated_at = NOW()
        WHERE id = v_cert_id AND school_id = p_school_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'revoke_certificate', 'lms_certificate', v_cert_id::TEXT, 'Revoked certificate: ' || COALESCE(p_payload->>'reason', 'Policy'));
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'save_eligibility_rules' THEN
        UPDATE public.courses
        SET enable_certificates = COALESCE((p_payload->>'enable_certificates')::BOOLEAN, enable_certificates),
            certificate_eligibility_rules = COALESCE(p_payload->'rules', certificate_eligibility_rules),
            certificate_template_id = COALESCE(NULLIF(p_payload->>'template_id', '')::UUID, certificate_template_id),
            updated_at = NOW()
        WHERE id = v_course_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'increment_download' THEN
        UPDATE public.lms_certificates SET download_count = download_count + 1 WHERE id = v_cert_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported certificate action %', v_act;
END;
$$;


-- ----------------------------------------------------------------------------
-- 8. Enterprise Discussions & Q&A Studio Proc (Backwards compatible + Full Pagination/Tabs/Replies)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lms_studio_discussions_ops(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_action TEXT,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) NOT IN ('student', 'parent', 'candidate', 'guest', 'applicant');
    v_act TEXT := LOWER(COALESCE(p_action, 'list'));
    v_scope TEXT := LOWER(COALESCE(p_payload->>'scope', 'all'));
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_class_id UUID := NULLIF(p_payload->>'class_id', '')::UUID;
    v_section_id UUID := NULLIF(p_payload->>'section_id', '')::UUID;
    v_dtype TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'discussion_type', ''))), '');
    v_dstatus TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_only_unresolved BOOLEAN := COALESCE((p_payload->>'unresolved_only')::BOOLEAN, FALSE);
    v_did UUID := NULLIF(p_payload->>'discussion_id', '')::UUID;
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 15)));
    v_posts JSONB := '[]'::jsonb;
    v_issues JSONB := '[]'::jsonb;
    v_kpis JSONB := '{}'::jsonb;
    v_replies JSONB := '[]'::jsonb;
    v_thread JSONB := '{}'::jsonb;
    v_total_count INT := 0;
    v_new_id UUID;
BEGIN
    IF NOT v_is_staff AND v_act NOT IN ('list', 'detail', 'create', 'reply') THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'list' THEN
        WITH base AS (
            SELECT
                d.id, c.id AS course_id, c.title AS course_title,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COALESCE(d.subject_id, c.subject_id) AS subject_id,
                d.topic_id, COALESCE(ct.title, '') AS topic_title,
                d.chapter_id, COALESCE(ch.title, '') AS module_title,
                d.class_id, COALESCE(ac.name, '') AS class_name,
                d.section_id, COALESCE(sec.name, '') AS section_name,
                d.author_id, COALESCE(ap.full_name, 'User') AS author_name,
                COALESCE(ap.role, 'student') AS author_role,
                ap.avatar_url AS author_avatar,
                d.post_kind, COALESCE(d.discussion_type, 'general') AS discussion_type,
                COALESCE(d.title, LEFT(d.body, 80)) AS title, d.body,
                COALESCE(d.views_count, 0) AS views_count,
                d.is_pinned, d.is_answered, d.is_hidden, d.is_reported, COALESCE(d.is_locked, FALSE) AS is_locked,
                COALESCE(d.status, CASE WHEN d.is_answered THEN 'resolved' ELSE 'open' END) AS status,
                COALESCE(d.tags, '{}'::text[]) AS tags,
                (SELECT COUNT(*)::INT FROM public.lms_discussions r WHERE r.parent_id = d.id AND r.deleted_at IS NULL) AS replies_count,
                (SELECT pr2.full_name FROM public.lms_discussions r2 JOIN public.profiles pr2 ON pr2.id = r2.author_id WHERE r2.parent_id = d.id AND r2.deleted_at IS NULL ORDER BY r2.created_at DESC LIMIT 1) AS last_reply_by,
                COALESCE((SELECT MAX(r2.created_at) FROM public.lms_discussions r2 WHERE r2.parent_id = d.id AND r2.deleted_at IS NULL), d.updated_at, d.created_at) AS last_activity_at,
                d.created_at
            FROM public.lms_discussions d
            JOIN public.courses c ON c.id = d.course_id
            LEFT JOIN public.subjects sub ON sub.id = COALESCE(d.subject_id, c.subject_id)
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.course_topics ct ON ct.id = d.topic_id
            LEFT JOIN public.course_chapters ch ON ch.id = COALESCE(d.chapter_id, ct.chapter_id)
            LEFT JOIN public.academic_classes ac ON ac.id = COALESCE(d.class_id, c.class_id)
            LEFT JOIN public.academic_sections sec ON sec.id = COALESCE(d.section_id, c.section_id)
            LEFT JOIN public.profiles ap ON ap.id = d.author_id
            WHERE d.school_id = p_school_id AND d.parent_id IS NULL AND d.deleted_at IS NULL
        ),
        kpis_cte AS (
            SELECT
                COUNT(*)::INT AS total_threads,
                COALESCE(SUM(replies_count), 0)::INT AS total_replies,
                COALESCE((SELECT COUNT(DISTINCT author_id)::INT FROM public.lms_discussions WHERE school_id = p_school_id AND deleted_at IS NULL), 0) AS participants,
                COALESCE(SUM(views_count), 0)::INT AS total_views,
                COUNT(*) FILTER (WHERE status = 'open')::INT AS open_count,
                COUNT(*) FILTER (WHERE replies_count = 0 AND is_answered = FALSE)::INT AS unanswered_count,
                CASE WHEN COUNT(*) > 0 THEN ROUND(100.0 * COUNT(*) FILTER (WHERE replies_count > 0 OR is_answered = TRUE) / COUNT(*))::INT ELSE 100 END AS response_rate
            FROM base
        ),
        filtered AS (
            SELECT * FROM base b
            WHERE (v_course_id IS NULL OR b.course_id = v_course_id)
              AND (v_subject_id IS NULL OR b.subject_id = v_subject_id)
              AND (v_class_id IS NULL OR b.class_id = v_class_id)
              AND (v_section_id IS NULL OR b.section_id = v_section_id)
              AND (v_dtype IS NULL OR b.discussion_type = v_dtype)
              AND (v_dstatus IS NULL OR b.status = v_dstatus)
              AND (NOT v_only_unresolved OR (b.post_kind = 'qa' AND b.is_answered = FALSE))
              AND (
                    v_scope = 'all'
                    OR (v_scope = 'my' AND b.author_id = p_actor_id)
                    OR (v_scope = 'course' AND b.discussion_type IN ('general', 'lesson'))
                    OR (v_scope = 'class' AND b.class_id IS NOT NULL)
                    OR (v_scope = 'qa' AND (b.post_kind = 'qa' OR b.discussion_type = 'doubt_qa'))
                    OR (v_scope = 'unanswered' AND b.replies_count = 0 AND b.is_answered = FALSE)
                    OR (v_scope = 'pinned' AND b.is_pinned = TRUE)
                    OR (v_scope = 'moderation' AND (b.is_reported = TRUE OR b.is_hidden = TRUE OR b.status = 'pending_moderation'))
                  )
              AND (v_search IS NULL OR LOWER(COALESCE(b.title, '') || ' ' || b.body || ' ' || b.course_title || ' ' || b.author_name) LIKE '%' || v_search || '%')
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg(row_to_json(pg)::jsonb)
                FROM (
                    SELECT * FROM filtered
                    ORDER BY is_pinned DESC, last_activity_at DESC
                    LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)
                ) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_total_count, v_posts;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', ir.id, 'course_title', COALESCE(c.title, '-'),
            'topic_title', COALESCE(ct.title, '-'),
            'reporter_name', COALESCE(rp.full_name, 'Student'),
            'issue_type', ir.issue_type, 'description', ir.description,
            'status', ir.status, 'created_at', ir.created_at
        ) ORDER BY ir.created_at DESC), '[]'::jsonb)
        INTO v_issues
        FROM public.lms_content_issue_reports ir
        LEFT JOIN public.courses c ON c.id = ir.course_id
        LEFT JOIN public.course_topics ct ON ct.id = ir.topic_id
        LEFT JOIN public.profiles rp ON rp.id = ir.reporter_id
        WHERE ir.school_id = p_school_id;

        RETURN jsonb_build_object(
            'kpis', v_kpis,
            'posts', v_posts,
            'issue_reports', v_issues,
            'total_count', v_total_count,
            'page', v_page,
            'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT)
        );

    ELSIF v_act = 'detail' THEN
        UPDATE public.lms_discussions SET views_count = COALESCE(views_count, 0) + 1 WHERE id = v_did AND school_id = p_school_id;

        SELECT row_to_json(t)::jsonb INTO v_thread
        FROM (
            SELECT d.*, c.title AS course_title, COALESCE(ct.title, '') AS topic_title,
                   COALESCE(pr.full_name, 'User') AS author_name, COALESCE(pr.role, 'student') AS author_role
            FROM public.lms_discussions d
            JOIN public.courses c ON c.id = d.course_id
            LEFT JOIN public.course_topics ct ON ct.id = d.topic_id
            LEFT JOIN public.profiles pr ON pr.id = d.author_id
            WHERE d.id = v_did AND d.school_id = p_school_id AND d.deleted_at IS NULL
        ) t;
        IF v_thread IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Discussion not found'; END IF;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', r.id, 'body', r.body, 'author_id', r.author_id,
            'author_name', COALESCE(pr.full_name, 'User'), 'author_role', COALESCE(pr.role, 'student'),
            'is_answered', r.is_answered, 'likes_count', r.likes_count, 'useful_count', r.useful_count,
            'attachments', COALESCE(r.attachments, '[]'::jsonb), 'created_at', r.created_at
        ) ORDER BY r.is_answered DESC, r.created_at ASC), '[]'::jsonb)
        INTO v_replies
        FROM public.lms_discussions r
        LEFT JOIN public.profiles pr ON pr.id = r.author_id
        WHERE r.parent_id = v_did AND r.deleted_at IS NULL;

        RETURN jsonb_build_object('thread', v_thread, 'replies', v_replies);

    ELSIF v_act = 'create' THEN
        IF v_course_id IS NULL THEN RAISE EXCEPTION 'VALIDATION_ERROR: Course is required'; END IF;
        INSERT INTO public.lms_discussions (
            school_id, course_id, chapter_id, topic_id, class_id, section_id, subject_id,
            author_id, post_kind, discussion_type, title, body, is_pinned, status, tags, attachments, created_by
        )
        VALUES (
            p_school_id, v_course_id, NULLIF(p_payload->>'chapter_id', '')::UUID, NULLIF(p_payload->>'topic_id', '')::UUID,
            v_class_id, v_section_id, v_subject_id, p_actor_id,
            CASE WHEN COALESCE(v_dtype, 'general') = 'doubt_qa' THEN 'qa' ELSE 'discussion' END,
            COALESCE(v_dtype, 'general'),
            TRIM(p_payload->>'title'),
            TRIM(p_payload->>'body'),
            COALESCE((p_payload->>'is_pinned')::BOOLEAN, FALSE),
            'open',
            COALESCE((SELECT array_agg(x) FROM jsonb_array_elements_text(COALESCE(p_payload->'tags', '[]'::jsonb)) x), '{}'::text[]),
            COALESCE(p_payload->'attachments', '[]'::jsonb),
            p_actor_id
        )
        RETURNING id INTO v_new_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'create_discussion', 'lms_discussion', TRIM(p_payload->>'title'), 'Created discussion thread');
        RETURN jsonb_build_object('success', TRUE, 'discussion_id', v_new_id);

    ELSIF v_act = 'reply' THEN
        IF NOT EXISTS (SELECT 1 FROM public.lms_discussions WHERE id = v_did AND school_id = p_school_id AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'NOT_FOUND: Discussion thread not found';
        END IF;
        INSERT INTO public.lms_discussions (
            school_id, course_id, parent_id, author_id, post_kind, body, attachments, created_by
        )
        SELECT d.school_id, d.course_id, d.id, p_actor_id, d.post_kind, TRIM(p_payload->>'body'), COALESCE(p_payload->'attachments', '[]'::jsonb), p_actor_id
        FROM public.lms_discussions d WHERE d.id = v_did AND d.school_id = p_school_id
        RETURNING id INTO v_new_id;
        UPDATE public.lms_discussions SET updated_at = NOW() WHERE id = v_did;
        RETURN jsonb_build_object('success', TRUE, 'reply_id', v_new_id);

    ELSIF v_act = 'resolve_issue' THEN
        UPDATE public.lms_content_issue_reports
        SET status = COALESCE(NULLIF(LOWER(p_payload->>'status'), ''), 'resolved'), resolved_by = p_actor_id, resolved_at = NOW(), updated_at = NOW()
        WHERE id = NULLIF(p_payload->>'issue_id', '')::UUID AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'moderate' THEN
        UPDATE public.lms_discussions
        SET is_pinned = CASE WHEN p_payload->>'mod_op' = 'pin' THEN NOT is_pinned ELSE is_pinned END,
            is_locked = CASE WHEN p_payload->>'mod_op' = 'lock' THEN NOT COALESCE(is_locked, FALSE) ELSE COALESCE(is_locked, FALSE) END,
            is_hidden = CASE WHEN p_payload->>'mod_op' = 'hide' THEN NOT is_hidden ELSE is_hidden END,
            is_answered = CASE WHEN p_payload->>'mod_op' = 'resolve' THEN TRUE WHEN p_payload->>'mod_op' = 'reopen' THEN FALSE ELSE is_answered END,
            status = CASE WHEN p_payload->>'mod_op' = 'resolve' THEN 'resolved'
                          WHEN p_payload->>'mod_op' = 'reopen' THEN 'open'
                          WHEN p_payload->>'mod_op' = 'close' THEN 'closed' ELSE status END,
            resolved_by = CASE WHEN p_payload->>'mod_op' = 'resolve' THEN p_actor_id ELSE resolved_by END,
            resolved_at = CASE WHEN p_payload->>'mod_op' = 'resolve' THEN NOW() ELSE resolved_at END,
            deleted_at = CASE WHEN p_payload->>'mod_op' = 'delete' THEN NOW() ELSE deleted_at END,
            updated_at = NOW()
        WHERE id = v_did AND school_id = p_school_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'moderate_discussion', 'lms_discussion', v_did::TEXT, 'Moderation: ' || COALESCE(p_payload->>'mod_op', 'update'));
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported discussions op %', v_act;
END;
$$;
