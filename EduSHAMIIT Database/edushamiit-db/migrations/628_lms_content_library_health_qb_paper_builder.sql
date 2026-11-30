-- ============================================================================
-- Migration: 628_lms_content_library_health_qb_paper_builder.sql
-- Description:
--   Enterprise LMS Content Library, Overview & Content Health, Question Bank,
--   and Paper / Quiz Builder — deep integration with existing ERP tables:
--     * public.lms_course_resources (+ new multi-course link & version tables)
--     * public.question_bank (+ versions, history, usage)
--     * public.exams, exam_sections, exam_questions, exam_paper_blueprints, exam_paper_versions
--     * public.lookup_keys & public.lookup_values (ZERO duplicate lookup tables)
--     * public.courses, course_chapters, course_topics, user_documents
-- ============================================================================

-- ============================================================================
-- 1. EXTEND EXISTING TABLES SAFELY (NO DUPLICATE BUSINESS TABLES)
-- ============================================================================

-- 1A. Content Library: allow standalone institutional resources (course_id nullable)
ALTER TABLE public.lms_course_resources
    ALTER COLUMN course_id DROP NOT NULL;

ALTER TABLE public.lms_course_resources
    ADD COLUMN IF NOT EXISTS academic_session TEXT DEFAULT '2026-27',
    ADD COLUMN IF NOT EXISTS subject_id UUID REFERENCES public.subjects(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS academic_subject_id UUID,
    ADD COLUMN IF NOT EXISTS category_code TEXT,
    ADD COLUMN IF NOT EXISTS tags TEXT[] NOT NULL DEFAULT '{}'::text[],
    ADD COLUMN IF NOT EXISTS difficulty_level TEXT DEFAULT 'basic',
    ADD COLUMN IF NOT EXISTS language_code TEXT NOT NULL DEFAULT 'EN',
    ADD COLUMN IF NOT EXISTS visibility TEXT NOT NULL DEFAULT 'shared',
    ADD COLUMN IF NOT EXISTS owner_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS copyright_attribution TEXT,
    ADD COLUMN IF NOT EXISTS access_permissions JSONB NOT NULL DEFAULT '{"roles":["teacher","admin","student"],"allow_download":true}'::jsonb,
    ADD COLUMN IF NOT EXISTS publication_status TEXT NOT NULL DEFAULT 'published',
    ADD COLUMN IF NOT EXISTS review_status TEXT NOT NULL DEFAULT 'approved',
    ADD COLUMN IF NOT EXISTS processing_status TEXT NOT NULL DEFAULT 'ready',
    ADD COLUMN IF NOT EXISTS duration_seconds INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS thumbnail_url TEXT,
    ADD COLUMN IF NOT EXISTS checksum_sha256 TEXT,
    ADD COLUMN IF NOT EXISTS mime_type TEXT,
    ADD COLUMN IF NOT EXISTS version_number INTEGER NOT NULL DEFAULT 1,
    ADD COLUMN IF NOT EXISTS usage_count INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS views_count INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS downloads_count INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS is_archived BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS archived_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS archived_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_lms_resources_library_filter
    ON public.lms_course_resources (school_id, resource_type, publication_status, review_status, is_archived)
    WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_lms_resources_checksum
    ON public.lms_course_resources (school_id, checksum_sha256)
    WHERE deleted_at IS NULL AND checksum_sha256 IS NOT NULL;

-- Backfill owner_id & subject_id for existing resources
UPDATE public.lms_course_resources r
SET owner_id = COALESCE(r.owner_id, r.created_by, c.teacher_id),
    subject_id = COALESCE(r.subject_id, c.subject_id),
    academic_subject_id = COALESCE(r.academic_subject_id, c.academic_subject_id),
    academic_session = COALESCE(NULLIF(r.academic_session, ''), c.academic_session, '2026-27'),
    publication_status = CASE WHEN COALESCE(r.is_published, TRUE) THEN 'published' ELSE 'draft' END
FROM public.courses c
WHERE c.id = r.course_id
  AND r.deleted_at IS NULL
  AND (r.owner_id IS NULL OR r.subject_id IS NULL);

-- 1B. Multi-Course / Multi-Lesson Resource Reuse Links (Zero physical file duplication)
CREATE TABLE IF NOT EXISTS public.lms_course_resource_links (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    resource_id UUID NOT NULL REFERENCES public.lms_course_resources(id) ON DELETE CASCADE,
    course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
    chapter_id UUID REFERENCES public.course_chapters(id) ON DELETE SET NULL,
    topic_id UUID REFERENCES public.course_topics(id) ON DELETE SET NULL,
    content_position INTEGER NOT NULL DEFAULT 1,
    usage_type TEXT NOT NULL DEFAULT 'lesson_attachment',
    status TEXT NOT NULL DEFAULT 'active',
    linked_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    linked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_lms_resource_links_unique
    ON public.lms_course_resource_links (
        resource_id,
        course_id,
        COALESCE(chapter_id, '00000000-0000-0000-0000-000000000000'::uuid),
        COALESCE(topic_id, '00000000-0000-0000-0000-000000000000'::uuid)
    )
    WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_lms_resource_links_course
    ON public.lms_course_resource_links (school_id, course_id, topic_id)
    WHERE deleted_at IS NULL;

-- Backfill existing course/chapter/topic resource links cleanly
INSERT INTO public.lms_course_resource_links (
    school_id, resource_id, course_id, chapter_id, topic_id, content_position, usage_type, status, linked_by, linked_at
)
SELECT
    r.school_id, r.id, r.course_id, r.chapter_id, r.topic_id,
    GREATEST(1, COALESCE(r.sort_order, 1)),
    CASE WHEN r.topic_id IS NOT NULL THEN 'lesson_attachment' ELSE 'course_resource' END,
    CASE WHEN COALESCE(r.is_published, TRUE) THEN 'active' ELSE 'inactive' END,
    r.created_by,
    r.created_at
FROM public.lms_course_resources r
WHERE r.course_id IS NOT NULL AND r.deleted_at IS NULL
ON CONFLICT DO NOTHING;

-- 1C. Resource Version History (Non-destructive replacement)
CREATE TABLE IF NOT EXISTS public.lms_resource_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    resource_id UUID NOT NULL REFERENCES public.lms_course_resources(id) ON DELETE CASCADE,
    version_number INTEGER NOT NULL DEFAULT 1,
    file_url TEXT,
    external_url TEXT,
    document_id UUID REFERENCES public.user_documents(id) ON DELETE SET NULL,
    file_name TEXT,
    file_size_bytes BIGINT NOT NULL DEFAULT 0,
    checksum_sha256 TEXT,
    uploaded_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    notes TEXT,
    is_current BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (resource_id, version_number)
);

CREATE INDEX IF NOT EXISTS idx_lms_resource_versions_lookup
    ON public.lms_resource_versions (resource_id, version_number DESC);

INSERT INTO public.lms_resource_versions (
    school_id, resource_id, version_number, file_url, external_url, document_id,
    file_name, file_size_bytes, checksum_sha256, uploaded_by, notes, is_current, created_at
)
SELECT
    r.school_id, r.id, COALESCE(r.version_number, 1), r.file_url, r.external_url, r.document_id,
    r.file_name, COALESCE(r.file_size_bytes, 0), r.checksum_sha256, COALESCE(r.owner_id, r.created_by),
    'Initial version', TRUE, r.created_at
FROM public.lms_course_resources r
WHERE r.deleted_at IS NULL
ON CONFLICT (resource_id, version_number) DO NOTHING;

UPDATE public.lms_course_resources r
SET usage_count = GREATEST(
    COALESCE((SELECT COUNT(*)::INT FROM public.lms_course_resource_links l WHERE l.resource_id = r.id AND l.deleted_at IS NULL), 0),
    CASE WHEN r.course_id IS NOT NULL THEN 1 ELSE 0 END
);

-- 1D. Content Health Validation Rules & Persistent Issue Tracking
CREATE TABLE IF NOT EXISTS public.lms_health_validation_rules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    rule_code TEXT NOT NULL,
    title TEXT NOT NULL,
    description TEXT NOT NULL,
    severity TEXT NOT NULL DEFAULT 'warning' CHECK (severity IN ('critical', 'warning', 'recommendation')),
    pillar TEXT NOT NULL DEFAULT 'content_completion',
    weight_penalty NUMERIC(5,2) NOT NULL DEFAULT 2.0,
    threshold_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (school_id, rule_code)
);

CREATE TABLE IF NOT EXISTS public.lms_content_health_issues (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    rule_code TEXT NOT NULL,
    issue_key TEXT NOT NULL,
    issue_title TEXT NOT NULL,
    description TEXT NOT NULL,
    severity TEXT NOT NULL DEFAULT 'warning' CHECK (severity IN ('critical', 'warning', 'recommendation')),
    pillar TEXT NOT NULL DEFAULT 'content_completion',
    entity_type TEXT NOT NULL CHECK (entity_type IN ('course', 'module', 'lesson', 'resource')),
    entity_id UUID NOT NULL,
    entity_title TEXT NOT NULL,
    course_id UUID REFERENCES public.courses(id) ON DELETE CASCADE,
    chapter_id UUID REFERENCES public.course_chapters(id) ON DELETE CASCADE,
    topic_id UUID REFERENCES public.course_topics(id) ON DELETE CASCADE,
    resource_id UUID REFERENCES public.lms_course_resources(id) ON DELETE CASCADE,
    recommended_action TEXT NOT NULL,
    fix_target_tab TEXT NOT NULL DEFAULT 'curriculum',
    status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'in_review', 'resolved', 'ignored')),
    assigned_to UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ignore_reason TEXT,
    resolved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    resolved_at TIMESTAMPTZ,
    detected_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_checked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    history JSONB NOT NULL DEFAULT '[]'::jsonb,
    UNIQUE (school_id, issue_key)
);

CREATE INDEX IF NOT EXISTS idx_lms_health_issues_filter
    ON public.lms_content_health_issues (school_id, status, severity, entity_type, course_id);

-- 1E. Extend existing public.question_bank with LMS curriculum & evaluation fields (Single Source of Truth)
ALTER TABLE public.question_bank
    ADD COLUMN IF NOT EXISTS course_id UUID REFERENCES public.courses(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS chapter_id UUID REFERENCES public.course_chapters(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS topic_id UUID REFERENCES public.course_topics(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS academic_session TEXT DEFAULT '2026-27',
    ADD COLUMN IF NOT EXISTS category_code TEXT,
    ADD COLUMN IF NOT EXISTS learning_outcome TEXT,
    ADD COLUMN IF NOT EXISTS visibility TEXT NOT NULL DEFAULT 'shared',
    ADD COLUMN IF NOT EXISTS partial_marks NUMERIC(8,2) DEFAULT 0.0,
    ADD COLUMN IF NOT EXISTS evaluation_method TEXT NOT NULL DEFAULT 'auto',
    ADD COLUMN IF NOT EXISTS numeric_tolerance NUMERIC(12,6),
    ADD COLUMN IF NOT EXISTS numeric_unit VARCHAR(50),
    ADD COLUMN IF NOT EXISTS decimal_precision INT,
    ADD COLUMN IF NOT EXISTS case_sensitive BOOLEAN DEFAULT FALSE;

CREATE INDEX IF NOT EXISTS idx_qb_lms_filter
    ON public.question_bank (school_id, course_id, chapter_id, subject_id, question_type, difficulty, status)
    WHERE deleted_at IS NULL;

-- 1F. Extend existing public.exams & public.exam_paper_blueprints (Single Engine for Papers, Quizzes & Templates)
ALTER TABLE public.exams
    ADD COLUMN IF NOT EXISTS course_id UUID REFERENCES public.courses(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS chapter_id UUID REFERENCES public.course_chapters(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS topic_id UUID REFERENCES public.course_topics(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS language_code VARCHAR(20) DEFAULT 'EN',
    ADD COLUMN IF NOT EXISTS difficulty_level VARCHAR(40) DEFAULT 'medium',
    ADD COLUMN IF NOT EXISTS max_attempts INTEGER DEFAULT 1,
    ADD COLUMN IF NOT EXISTS allow_back_navigation BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS show_timer BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS save_answers_auto BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS show_correct_answers BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS show_explanations BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS result_visibility VARCHAR(50) DEFAULT 'after_submit',
    ADD COLUMN IF NOT EXISTS late_access_allowed BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS timezone_name VARCHAR(80) DEFAULT 'Asia/Kolkata',
    ADD COLUMN IF NOT EXISTS is_archived BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS archived_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS archived_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS blueprint_rules JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS paper_sets_json JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS target_section_ids UUID[] DEFAULT '{}'::uuid[],
    ADD COLUMN IF NOT EXISTS target_student_ids UUID[] DEFAULT '{}'::uuid[];

CREATE INDEX IF NOT EXISTS idx_exams_lms_paper_builder
    ON public.exams (school_id, exam_type, paper_status, course_id, subject_id, is_archived)
    WHERE deleted_at IS NULL;

ALTER TABLE public.exam_paper_blueprints
    ADD COLUMN IF NOT EXISTS template_kind VARCHAR(30) DEFAULT 'paper',
    ADD COLUMN IF NOT EXISTS description TEXT,
    ADD COLUMN IF NOT EXISTS difficulty_level VARCHAR(40) DEFAULT 'medium',
    ADD COLUMN IF NOT EXISTS academic_session TEXT DEFAULT '2026-27',
    ADD COLUMN IF NOT EXISTS sections_config JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS settings_config JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS is_shared BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS usage_count INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- ============================================================================
-- 2. SEED CENTRALIZED LOOKUP KEYS/VALUES & VALIDATION RULES PER SCHOOL
-- ============================================================================
DO $$
DECLARE
    s RECORD;
    v_key_id UUID;
    v_admin_id UUID;
BEGIN
    FOR s IN SELECT id FROM public.schools LOOP
        SELECT id INTO v_admin_id FROM public.profiles WHERE school_id = s.id AND LOWER(role) IN ('admin', 'super_admin') LIMIT 1;
        IF v_admin_id IS NULL THEN SELECT id INTO v_admin_id FROM public.profiles LIMIT 1; END IF;

        -- LMS_RESOURCE_TYPE
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = s.id AND key_code = 'LMS_RESOURCE_TYPE';
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status, created_by)
            VALUES (s.id, 'LMS Resource Type', 'LMS_RESOURCE_TYPE', 'Standardized resource media types in Content Library', 'SYSTEM', 'perm_media_outlined', 'ACTIVE', v_admin_id)
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order, created_by)
        VALUES
            (v_key_id, s.id, 'Video', 'video', 'Video lectures and recordings', 'ACTIVE', 1, v_admin_id),
            (v_key_id, s.id, 'Document (PDF/Doc)', 'document', 'PDF notes, worksheets and readings', 'ACTIVE', 2, v_admin_id),
            (v_key_id, s.id, 'Presentation', 'presentation', 'Slide decks and visual lectures', 'ACTIVE', 3, v_admin_id),
            (v_key_id, s.id, 'Image', 'image', 'Diagrams, infographics and charts', 'ACTIVE', 4, v_admin_id),
            (v_key_id, s.id, 'Audio', 'audio', 'Spoken explanations and language tracks', 'ACTIVE', 5, v_admin_id),
            (v_key_id, s.id, 'Interactive', 'interactive', 'Interactive lab, applet or simulator', 'ACTIVE', 6, v_admin_id),
            (v_key_id, s.id, 'SCORM / xAPI', 'scorm_xapi', 'Packaged SCORM or xAPI learning module', 'ACTIVE', 7, v_admin_id)
        ON CONFLICT DO NOTHING;

        -- LMS_RESOURCE_CATEGORY
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = s.id AND key_code = 'LMS_RESOURCE_CATEGORY';
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status, created_by)
            VALUES (s.id, 'LMS Resource Category', 'LMS_RESOURCE_CATEGORY', 'Academic classification of Content Library assets', 'SYSTEM', 'category_outlined', 'ACTIVE', v_admin_id)
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order, created_by)
        VALUES
            (v_key_id, s.id, 'Lecture Notes', 'lecture_notes', 'Core teaching & lecture notes', 'ACTIVE', 1, v_admin_id),
            (v_key_id, s.id, 'Worksheet & Practice', 'worksheet', 'Practice worksheets and problem sets', 'ACTIVE', 2, v_admin_id),
            (v_key_id, s.id, 'Concept Diagram', 'diagram', 'Scientific or structural visual diagram', 'ACTIVE', 3, v_admin_id),
            (v_key_id, s.id, 'Interactive Lab / Sim', 'simulation', 'Interactive classroom simulation', 'ACTIVE', 4, v_admin_id),
            (v_key_id, s.id, 'Reference Material', 'reference', 'Supplemental reading and references', 'ACTIVE', 5, v_admin_id),
            (v_key_id, s.id, 'Revision Summary', 'revision', 'Quick exam revision sheets', 'ACTIVE', 6, v_admin_id)
        ON CONFLICT DO NOTHING;

        -- LMS_REVIEW_STATUS
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = s.id AND key_code = 'LMS_REVIEW_STATUS';
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status, created_by)
            VALUES (s.id, 'LMS Review Status', 'LMS_REVIEW_STATUS', 'Editorial QA and peer review status', 'SYSTEM', 'rate_review_outlined', 'ACTIVE', v_admin_id)
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order, created_by)
        VALUES
            (v_key_id, s.id, 'Approved', 'approved', 'Verified and approved for learners', 'ACTIVE', 1, v_admin_id),
            (v_key_id, s.id, 'Pending Review', 'pending_review', 'Awaiting academic reviewer approval', 'ACTIVE', 2, v_admin_id),
            (v_key_id, s.id, 'Changes Requested', 'changes_requested', 'Needs educator revision before publishing', 'ACTIVE', 3, v_admin_id),
            (v_key_id, s.id, 'Rejected', 'rejected', 'Not approved for publication', 'ACTIVE', 4, v_admin_id)
        ON CONFLICT DO NOTHING;

        -- QUESTION_CATEGORY
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = s.id AND key_code = 'QUESTION_CATEGORY';
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status, created_by)
            VALUES (s.id, 'Question Category', 'QUESTION_CATEGORY', 'Cognitive skill classification for Question Bank', 'SYSTEM', 'psychology_outlined', 'ACTIVE', v_admin_id)
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order, created_by)
        VALUES
            (v_key_id, s.id, 'Conceptual Understanding', 'conceptual', 'Tests understanding of core principles', 'ACTIVE', 1, v_admin_id),
            (v_key_id, s.id, 'Numerical / Problem Solving', 'numerical', 'Quantitative computation & formula application', 'ACTIVE', 2, v_admin_id),
            (v_key_id, s.id, 'Application & Real-World', 'application', 'Applies theory to real-world situations', 'ACTIVE', 3, v_admin_id),
            (v_key_id, s.id, 'Analytical & HOTS', 'analytical', 'Higher-order analysis & reasoning', 'ACTIVE', 4, v_admin_id),
            (v_key_id, s.id, 'Memory & Recall', 'recall', 'Direct fact, definition or formula recall', 'ACTIVE', 5, v_admin_id)
        ON CONFLICT DO NOTHING;

        -- Seed complete QUESTION_TYPE entries if missing
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = s.id AND key_code = 'QUESTION_TYPE';
        IF v_key_id IS NOT NULL THEN
            INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order, created_by)
            VALUES
                (v_key_id, s.id, 'Single Correct MCQ', 'mcq', 'Multiple choice with one correct option', 'ACTIVE', 1, v_admin_id),
                (v_key_id, s.id, 'Multiple Correct MCQ', 'multi_select', 'Multiple choice with multiple correct options', 'ACTIVE', 2, v_admin_id),
                (v_key_id, s.id, 'True / False', 'true_false', 'Binary true or false statement', 'ACTIVE', 3, v_admin_id),
                (v_key_id, s.id, 'Fill in the Blanks', 'fill_blanks', 'Text completion with accepted answers', 'ACTIVE', 4, v_admin_id),
                (v_key_id, s.id, 'Match the Following', 'match_following', 'Pair left and right column items', 'ACTIVE', 5, v_admin_id),
                (v_key_id, s.id, 'Short Answer', 'short_answer', 'Concise written response', 'ACTIVE', 6, v_admin_id),
                (v_key_id, s.id, 'Long Answer / Essay', 'long_answer', 'Extended structured or essay answer', 'ACTIVE', 7, v_admin_id),
                (v_key_id, s.id, 'Numerical', 'numerical', 'Numeric answer with tolerance and unit', 'ACTIVE', 8, v_admin_id),
                (v_key_id, s.id, 'Case Study / Passage', 'case_study', 'Passage or case prompt with linked sub-questions', 'ACTIVE', 9, v_admin_id),
                (v_key_id, s.id, 'Image-Based', 'image_based', 'Visual diagram or specimen question', 'ACTIVE', 10, v_admin_id),
                (v_key_id, s.id, 'Audio-Based', 'audio_based', 'Listening comprehension with attached audio', 'ACTIVE', 11, v_admin_id),
                (v_key_id, s.id, 'Assertion & Reason', 'assertion_reason', 'Evaluate Assertion (A) and Reason (R)', 'ACTIVE', 12, v_admin_id)
            ON CONFLICT DO NOTHING;
        END IF;

        -- Seed QUESTION_STATUS entries if missing
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = s.id AND key_code = 'QUESTION_STATUS';
        IF v_key_id IS NOT NULL THEN
            INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order, created_by)
            VALUES
                (v_key_id, s.id, 'Published / Active', 'approved', 'Approved and ready for papers and quizzes', 'ACTIVE', 1, v_admin_id),
                (v_key_id, s.id, 'Draft', 'draft', 'Authoring in progress', 'ACTIVE', 2, v_admin_id),
                (v_key_id, s.id, 'Under Review', 'under_review', 'Pending moderation check', 'ACTIVE', 3, v_admin_id),
                (v_key_id, s.id, 'Archived', 'archived', 'Retired from active selection', 'ACTIVE', 4, v_admin_id)
            ON CONFLICT DO NOTHING;
        END IF;

        -- Seed configurable Health Validation Rules
        INSERT INTO public.lms_health_validation_rules (school_id, rule_code, title, description, severity, pillar, weight_penalty, threshold_json)
        VALUES
            (s.id, 'COURSE_EMPTY_CURRICULUM', 'Course has empty curriculum', 'Published or active course has zero modules or zero lessons.', 'critical', 'content_completion', 8.0, '{}'::jsonb),
            (s.id, 'COURSE_MISSING_THUMBNAIL', 'Missing course thumbnail', 'Course cover thumbnail image is missing.', 'warning', 'metadata_quality', 2.0, '{}'::jsonb),
            (s.id, 'COURSE_MISSING_OBJECTIVES', 'Missing course learning objectives', 'Course has no documented learning objectives.', 'recommendation', 'metadata_quality', 1.5, '{}'::jsonb),
            (s.id, 'MODULE_EMPTY', 'Empty course module', 'Module exists without any lessons inside it.', 'critical', 'content_completion', 5.0, '{}'::jsonb),
            (s.id, 'LESSON_MISSING_CONTENT', 'Lesson has empty content/media', 'Text lesson lacks body content or Video/PDF/Audio/Presentation lesson lacks media reference.', 'critical', 'file_accessibility', 7.0, '{}'::jsonb),
            (s.id, 'LESSON_MISSING_SUMMARY', 'Missing lesson description', 'Lesson summary/description is blank or too short.', 'warning', 'metadata_quality', 2.0, '{}'::jsonb),
            (s.id, 'LESSON_MISSING_OBJECTIVES', 'Missing lesson learning objectives', 'Lesson has no defined learning outcomes.', 'recommendation', 'metadata_quality', 1.5, '{}'::jsonb),
            (s.id, 'LESSON_QUIZ_INVALID', 'Quiz lesson missing valid questions', 'Quiz lesson has no linked assessment or linked quiz has zero questions.', 'critical', 'link_validity', 7.0, '{}'::jsonb),
            (s.id, 'LESSON_UNPUBLISHED_IN_LIVE_COURSE', 'Unpublished lesson inside published course', 'Published course contains unpublished lessons hidden from students.', 'warning', 'content_completion', 2.5, '{}'::jsonb),
            (s.id, 'RESOURCE_BROKEN_LINK', 'Broken or missing resource file link', 'Resource record has no accessible file URL, external URL or Document ID.', 'critical', 'link_validity', 6.0, '{}'::jsonb),
            (s.id, 'RESOURCE_PROCESSING_FAILED', 'Resource processing failed', 'Uploaded resource failed background validation or transcoding.', 'critical', 'file_accessibility', 6.0, '{}'::jsonb),
            (s.id, 'RESOURCE_LARGE_FILE', 'Large resource file (> 500 MB)', 'Oversized file may impact mobile learner load times.', 'warning', 'file_accessibility', 1.5, '{"max_bytes": 524288000}'::jsonb),
            (s.id, 'RESOURCE_MISSING_METADATA', 'Resource missing description or tags', 'Library resource lacks description or searchable tags.', 'warning', 'metadata_quality', 1.5, '{}'::jsonb),
            (s.id, 'RESOURCE_UNUSED_CONTENT', 'Unused resource (zero links or views)', 'Resource is not linked to any course or has zero learner engagement.', 'recommendation', 'usage_engagement', 1.0, '{}'::jsonb)
        ON CONFLICT (school_id, rule_code) DO NOTHING;
    END LOOP;
END $$;


-- ============================================================================
-- 3. EXTEND fn_lms_get_filter_options (PRESERVING ALL 627 KEYS + ADDING NEW)
-- ============================================================================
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
    v_resource_categories JSONB;
    v_review_statuses JSONB;
    v_question_types JSONB;
    v_question_difficulties JSONB;
    v_question_categories JSONB;
    v_question_statuses JSONB;
    v_question_tags JSONB;
    v_paper_types JSONB;
    v_paper_statuses JSONB;
    v_section_types JSONB;
    v_discussion_types JSONB;
    v_discussion_statuses JSONB;
    v_enrolment_statuses JSONB;
    v_enrolment_types JSONB;
    v_subjects JSONB;
    v_classes JSONB;
    v_sections JSONB;
    v_instructors JSONB;
    v_courses JSONB;
    v_modules JSONB;
    v_lessons JSONB;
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
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_RESOURCE_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_resource_categories FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_RESOURCE_CATEGORY' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_review_statuses FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_REVIEW_STATUS' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_question_types FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'QUESTION_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_question_difficulties FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'QUESTION_DIFFICULTY' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_question_categories FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'QUESTION_CATEGORY' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_question_statuses FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'QUESTION_STATUS' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_question_tags FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'QUESTION_TAGS' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_paper_types FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'PAPER_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_paper_statuses FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'PAPER_STATUS' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_section_types FROM public.lookup_values lv JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'SECTION_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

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
        'academic_session', COALESCE(c.academic_session, '2026-27'),
        'enable_certificates', COALESCE(c.enable_certificates, FALSE),
        'certificate_eligibility_rules', COALESCE(c.certificate_eligibility_rules, '{}'::jsonb)
    ) ORDER BY c.title), '[]'::jsonb)
    INTO v_courses FROM public.courses c
    WHERE c.school_id = p_school_id AND c.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ch.id, 'course_id', ch.course_id, 'title', ch.title, 'chapter_order', ch.chapter_order
    ) ORDER BY ch.chapter_order, ch.title), '[]'::jsonb)
    INTO v_modules FROM public.course_chapters ch
    JOIN public.courses c ON c.id = ch.course_id
    WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ch.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ct.id, 'course_id', ct.course_id, 'chapter_id', ct.chapter_id, 'title', ct.title, 'lesson_type', ct.lesson_type
    ) ORDER BY ct.topic_order, ct.title), '[]'::jsonb)
    INTO v_lessons FROM public.course_topics ct
    JOIN public.courses c ON c.id = ct.course_id
    WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ct.deleted_at IS NULL;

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
        'resource_categories', v_resource_categories,
        'review_statuses', v_review_statuses,
        'question_types', v_question_types,
        'question_difficulties', v_question_difficulties,
        'question_categories', v_question_categories,
        'question_statuses', v_question_statuses,
        'question_tags', v_question_tags,
        'paper_types', v_paper_types,
        'paper_statuses', v_paper_statuses,
        'section_types', v_section_types,
        'discussion_types', v_discussion_types,
        'discussion_statuses', v_discussion_statuses,
        'enrolment_statuses', v_enrolment_statuses,
        'enrolment_types', v_enrolment_types,
        'subjects', v_subjects,
        'classes', v_classes,
        'sections', v_sections,
        'instructors', v_instructors,
        'courses', v_courses,
        'modules', v_modules,
        'lessons', v_lessons,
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


-- ============================================================================
-- 4. ENTERPRISE CONTENT LIBRARY STORED PROCEDURE
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_lms_content_library_ops(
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
    v_act TEXT := LOWER(COALESCE(p_action, 'overview'));
    v_res_id UUID := NULLIF(p_payload->>'resource_id', '')::UUID;
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_chapter_id UUID := NULLIF(p_payload->>'chapter_id', '')::UUID;
    v_topic_id UUID := NULLIF(p_payload->>'topic_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_uploaded_by UUID := NULLIF(p_payload->>'uploaded_by', '')::UUID;
    v_tab TEXT := LOWER(COALESCE(p_payload->>'tab', 'all'));
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_category TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'category_code', ''))), '');
    v_pub_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'publication_status', ''))), '');
    v_rev_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'review_status', ''))), '');
    v_tag TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'tag', ''))), '');
    v_sort TEXT := LOWER(COALESCE(p_payload->>'sort', 'recently_added'));
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 15)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_min_size BIGINT := COALESCE((p_payload->>'min_size_bytes')::BIGINT, 0);
    v_max_size BIGINT := COALESCE((p_payload->>'max_size_bytes')::BIGINT, 0);
    v_date_from TIMESTAMPTZ := NULLIF(p_payload->>'date_from', '')::TIMESTAMPTZ;
    v_date_to TIMESTAMPTZ := NULLIF(p_payload->>'date_to', '')::TIMESTAMPTZ;
    v_types TEXT[];
    v_statuses TEXT[];
    v_tags TEXT[];
    v_kpis JSONB;
    v_items JSONB := '[]'::jsonb;
    v_total INT := 0;
    v_id UUID;
    v_ver INT;
    v_dup_id UUID;
    v_use_cnt INT;
    v_elem JSONB;
    v_rid_text TEXT;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF jsonb_typeof(p_payload->'resource_types') = 'array' AND jsonb_array_length(p_payload->'resource_types') > 0 THEN
        SELECT array_agg(LOWER(x)) INTO v_types FROM jsonb_array_elements_text(p_payload->'resource_types') x;
    ELSIF NULLIF(TRIM(COALESCE(p_payload->>'resource_type', '')), '') IS NOT NULL THEN
        v_types := ARRAY[LOWER(TRIM(p_payload->>'resource_type'))];
    END IF;

    IF jsonb_typeof(p_payload->'statuses') = 'array' AND jsonb_array_length(p_payload->'statuses') > 0 THEN
        SELECT array_agg(LOWER(x)) INTO v_statuses FROM jsonb_array_elements_text(p_payload->'statuses') x;
    END IF;

    IF jsonb_typeof(p_payload->'tags') = 'array' THEN
        SELECT COALESCE(array_agg(TRIM(x)), '{}'::text[]) INTO v_tags FROM jsonb_array_elements_text(p_payload->'tags') x WHERE TRIM(x) <> '';
    ELSE
        v_tags := '{}'::text[];
    END IF;

    IF v_act = 'overview' THEN
        SELECT jsonb_build_object(
            'total_resources', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE)),
            'videos', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('video', 'mp4')),
            'documents', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('document', 'pdf', 'doc', 'docx', 'worksheet')),
            'images', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('image', 'png', 'jpg', 'diagram')),
            'audio', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('audio', 'mp3')),
            'presentations', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('presentation', 'ppt', 'slides')),
            'interactive', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('interactive', 'simulation', 'quiz')),
            'scorm_xapi', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('scorm', 'scorm_xapi', 'xapi')),
            'my_uploads', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND COALESCE(r.owner_id, r.created_by) = p_actor_id),
            'shared_resources', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(COALESCE(r.visibility, 'shared')) IN ('shared', 'public', 'institution')),
            'archived_resources', COUNT(*) FILTER (WHERE COALESCE(r.is_archived, FALSE) OR LOWER(COALESCE(r.publication_status, '')) = 'archived'),
            'storage_used_bytes', COALESCE(SUM(COALESCE(r.file_size_bytes, 0)), 0),
            'recently_added_7d', COUNT(*) FILTER (WHERE r.created_at >= NOW() - INTERVAL '7 days')
        )
        INTO v_kpis
        FROM public.lms_course_resources r
        WHERE r.school_id = p_school_id AND r.deleted_at IS NULL;

        WITH filtered AS (
            SELECT
                r.*,
                COALESCE(pr.full_name, 'Faculty') AS uploader_name,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COALESCE((
                    SELECT COUNT(DISTINCT l.course_id)::INT
                    FROM public.lms_course_resource_links l
                    WHERE l.resource_id = r.id AND l.deleted_at IS NULL
                ), CASE WHEN r.course_id IS NOT NULL THEN 1 ELSE 0 END) AS linked_courses_count,
                COALESCE((
                    SELECT COUNT(*)::INT
                    FROM public.lms_course_resource_links l
                    WHERE l.resource_id = r.id AND l.deleted_at IS NULL
                ), CASE WHEN r.topic_id IS NOT NULL THEN 1 ELSE 0 END) AS linked_lessons_count
            FROM public.lms_course_resources r
            LEFT JOIN public.profiles pr ON pr.id = COALESCE(r.owner_id, r.created_by)
            LEFT JOIN public.subjects sub ON sub.id = r.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = r.academic_subject_id
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
              AND (
                  (v_tab = 'archived' AND (COALESCE(r.is_archived, FALSE) OR LOWER(COALESCE(r.publication_status, '')) = 'archived'))
                  OR (v_tab <> 'archived' AND NOT COALESCE(r.is_archived, FALSE) AND LOWER(COALESCE(r.publication_status, '')) <> 'archived')
              )
              AND (
                  v_tab IN ('all', 'archived')
                  OR (v_tab = 'video' AND LOWER(r.resource_type) IN ('video', 'mp4'))
                  OR (v_tab = 'document' AND LOWER(r.resource_type) IN ('document', 'pdf', 'doc', 'docx', 'worksheet'))
                  OR (v_tab = 'image' AND LOWER(r.resource_type) IN ('image', 'png', 'jpg', 'diagram'))
                  OR (v_tab = 'audio' AND LOWER(r.resource_type) IN ('audio', 'mp3'))
                  OR (v_tab = 'presentation' AND LOWER(r.resource_type) IN ('presentation', 'ppt', 'slides'))
                  OR (v_tab = 'interactive' AND LOWER(r.resource_type) IN ('interactive', 'simulation', 'quiz'))
                  OR (v_tab = 'scorm_xapi' AND LOWER(r.resource_type) IN ('scorm', 'scorm_xapi', 'xapi'))
                  OR (v_tab = 'my_uploads' AND COALESCE(r.owner_id, r.created_by) = p_actor_id)
                  OR (v_tab = 'shared' AND LOWER(COALESCE(r.visibility, 'shared')) IN ('shared', 'public', 'institution'))
              )
              AND (v_session IS NULL OR COALESCE(r.academic_session, '2026-27') = v_session)
              AND (v_subject_id IS NULL OR r.subject_id = v_subject_id OR r.academic_subject_id = v_subject_id)
              AND (v_course_id IS NULL OR r.course_id = v_course_id OR EXISTS (SELECT 1 FROM public.lms_course_resource_links l WHERE l.resource_id = r.id AND l.course_id = v_course_id AND l.deleted_at IS NULL))
              AND (v_chapter_id IS NULL OR r.chapter_id = v_chapter_id OR EXISTS (SELECT 1 FROM public.lms_course_resource_links l WHERE l.resource_id = r.id AND l.chapter_id = v_chapter_id AND l.deleted_at IS NULL))
              AND (v_topic_id IS NULL OR r.topic_id = v_topic_id OR EXISTS (SELECT 1 FROM public.lms_course_resource_links l WHERE l.resource_id = r.id AND l.topic_id = v_topic_id AND l.deleted_at IS NULL))
              AND (v_types IS NULL OR LOWER(r.resource_type) = ANY(v_types))
              AND (v_statuses IS NULL OR LOWER(COALESCE(r.publication_status, 'published')) = ANY(v_statuses))
              AND (v_pub_status IS NULL OR LOWER(COALESCE(r.publication_status, 'published')) = v_pub_status)
              AND (v_rev_status IS NULL OR LOWER(COALESCE(r.review_status, 'approved')) = v_rev_status)
              AND (v_category IS NULL OR LOWER(COALESCE(r.category_code, '')) = v_category)
              AND (v_uploaded_by IS NULL OR COALESCE(r.owner_id, r.created_by) = v_uploaded_by)
              AND (v_tag IS NULL OR EXISTS (SELECT 1 FROM unnest(COALESCE(r.tags, '{}'::text[])) t WHERE LOWER(t) LIKE '%' || v_tag || '%'))
              AND (v_min_size <= 0 OR COALESCE(r.file_size_bytes, 0) >= v_min_size)
              AND (v_max_size <= 0 OR COALESCE(r.file_size_bytes, 0) <= v_max_size)
              AND (v_date_from IS NULL OR r.created_at >= v_date_from)
              AND (v_date_to IS NULL OR r.created_at <= v_date_to)
              AND (
                  v_search IS NULL OR LOWER(
                      r.title || ' ' || COALESCE(r.description, '') || ' ' || COALESCE(r.file_name, '') || ' ' ||
                      COALESCE(array_to_string(r.tags, ' '), '') || ' ' || COALESCE(pr.full_name, '')
                  ) LIKE '%' || v_search || '%'
              )
        )
        SELECT
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg(to_jsonb(p_row))
                FROM (
                    SELECT
                        f.id, f.course_id, f.chapter_id, f.topic_id, f.document_id,
                        f.title, COALESCE(f.description, '') AS description,
                        LOWER(f.resource_type) AS resource_type,
                        COALESCE(f.category_code, '') AS category_code,
                        COALESCE(f.academic_session, '2026-27') AS academic_session,
                        f.subject_id, f.subject_name,
                        COALESCE(f.file_url, f.external_url, '') AS file_url,
                        COALESCE(f.external_url, '') AS external_url,
                        COALESCE(f.file_name, '') AS file_name,
                        COALESCE(f.file_size_bytes, 0) AS file_size_bytes,
                        COALESCE(f.duration_seconds, 0) AS duration_seconds,
                        COALESCE(f.thumbnail_url, '') AS thumbnail_url,
                        COALESCE(f.tags, '{}'::text[]) AS tags,
                        COALESCE(f.difficulty_level, 'basic') AS difficulty_level,
                        COALESCE(f.language_code, 'EN') AS language_code,
                        COALESCE(f.visibility, 'shared') AS visibility,
                        COALESCE(f.copyright_attribution, '') AS copyright_attribution,
                        COALESCE(f.access_permissions, '{}'::jsonb) AS access_permissions,
                        COALESCE(f.publication_status, 'published') AS publication_status,
                        COALESCE(f.review_status, 'approved') AS review_status,
                        COALESCE(f.processing_status, 'ready') AS processing_status,
                        COALESCE(f.version_number, 1) AS version_number,
                        GREATEST(COALESCE(f.usage_count, 0), f.linked_lessons_count) AS usage_count,
                        COALESCE(f.views_count, 0) AS views_count,
                        COALESCE(f.downloads_count, 0) AS downloads_count,
                        f.linked_courses_count,
                        f.linked_lessons_count,
                        f.uploader_name,
                        f.is_downloadable,
                        f.is_published,
                        COALESCE(f.is_archived, FALSE) AS is_archived,
                        f.created_at,
                        f.updated_at
                    FROM filtered f
                    ORDER BY
                        CASE WHEN v_sort = 'title_asc' THEN f.title END ASC,
                        CASE WHEN v_sort = 'most_used' THEN GREATEST(COALESCE(f.usage_count, 0), f.linked_lessons_count) END DESC,
                        CASE WHEN v_sort = 'largest_size' THEN COALESCE(f.file_size_bytes, 0) END DESC,
                        f.created_at DESC
                    LIMIT v_page_size OFFSET v_offset
                ) p_row
            ), '[]'::jsonb)
        INTO v_total, v_items;

        RETURN jsonb_build_object(
            'kpis', v_kpis,
            'items', v_items,
            'total', v_total,
            'page', v_page,
            'page_size', v_page_size
        );

    ELSIF v_act = 'create_resource' THEN
        IF NULLIF(TRIM(COALESCE(p_payload->>'title', '')), '') IS NULL THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Resource title is required';
        END IF;

        IF NULLIF(TRIM(COALESCE(p_payload->>'checksum_sha256', '')), '') IS NOT NULL AND NOT COALESCE((p_payload->>'allow_duplicate')::BOOLEAN, FALSE) THEN
            SELECT id INTO v_dup_id FROM public.lms_course_resources
            WHERE school_id = p_school_id AND deleted_at IS NULL AND checksum_sha256 = TRIM(p_payload->>'checksum_sha256') LIMIT 1;
            IF v_dup_id IS NOT NULL THEN
                RETURN jsonb_build_object('duplicate_detected', TRUE, 'existing_resource_id', v_dup_id);
            END IF;
        END IF;

        INSERT INTO public.lms_course_resources (
            school_id, course_id, chapter_id, topic_id, document_id, title, description, resource_type,
            file_url, external_url, file_name, file_size_bytes, mime_type, duration_seconds, thumbnail_url,
            checksum_sha256, academic_session, subject_id, category_code, tags, difficulty_level,
            language_code, visibility, owner_id, copyright_attribution, access_permissions,
            publication_status, review_status, processing_status, is_downloadable, is_published, created_by
        )
        VALUES (
            p_school_id, v_course_id, v_chapter_id, v_topic_id, NULLIF(p_payload->>'document_id', '')::UUID,
            TRIM(p_payload->>'title'),
            COALESCE(p_payload->>'description', ''),
            COALESCE(NULLIF(LOWER(TRIM(p_payload->>'resource_type')), ''), 'document'),
            NULLIF(TRIM(p_payload->>'file_url'), ''),
            NULLIF(TRIM(p_payload->>'external_url'), ''),
            NULLIF(TRIM(p_payload->>'file_name'), ''),
            COALESCE((p_payload->>'file_size_bytes')::BIGINT, 0),
            NULLIF(TRIM(p_payload->>'mime_type'), ''),
            COALESCE((p_payload->>'duration_seconds')::INT, 0),
            NULLIF(TRIM(p_payload->>'thumbnail_url'), ''),
            NULLIF(TRIM(p_payload->>'checksum_sha256'), ''),
            COALESCE(v_session, '2026-27'),
            v_subject_id,
            NULLIF(LOWER(TRIM(p_payload->>'category_code')), ''),
            v_tags,
            COALESCE(NULLIF(LOWER(p_payload->>'difficulty_level'), ''), 'basic'),
            COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), 'EN'),
            COALESCE(NULLIF(LOWER(p_payload->>'visibility'), ''), 'shared'),
            COALESCE(NULLIF(p_payload->>'owner_id', '')::UUID, p_actor_id),
            NULLIF(TRIM(p_payload->>'copyright_attribution'), ''),
            COALESCE(p_payload->'access_permissions', '{"roles":["teacher","admin","student"],"allow_download":true}'::jsonb),
            COALESCE(v_pub_status, 'published'),
            COALESCE(v_rev_status, 'approved'),
            COALESCE(NULLIF(LOWER(p_payload->>'processing_status'), ''), 'ready'),
            COALESCE((p_payload->>'is_downloadable')::BOOLEAN, TRUE),
            COALESCE(v_pub_status, 'published') = 'published',
            p_actor_id
        )
        RETURNING id INTO v_id;

        INSERT INTO public.lms_resource_versions (
            school_id, resource_id, version_number, file_url, external_url, document_id,
            file_name, file_size_bytes, checksum_sha256, uploaded_by, notes, is_current
        )
        VALUES (
            p_school_id, v_id, 1,
            NULLIF(TRIM(p_payload->>'file_url'), ''),
            NULLIF(TRIM(p_payload->>'external_url'), ''),
            NULLIF(p_payload->>'document_id', '')::UUID,
            NULLIF(TRIM(p_payload->>'file_name'), ''),
            COALESCE((p_payload->>'file_size_bytes')::BIGINT, 0),
            NULLIF(TRIM(p_payload->>'checksum_sha256'), ''),
            p_actor_id,
            'Initial upload',
            TRUE
        );

        IF v_course_id IS NOT NULL THEN
            INSERT INTO public.lms_course_resource_links (
                school_id, resource_id, course_id, chapter_id, topic_id, usage_type, linked_by
            )
            VALUES (
                p_school_id, v_id, v_course_id, v_chapter_id, v_topic_id,
                CASE WHEN v_topic_id IS NOT NULL THEN 'lesson_attachment' ELSE 'course_resource' END,
                p_actor_id
            ) ON CONFLICT DO NOTHING;
            UPDATE public.lms_course_resources SET usage_count = 1 WHERE id = v_id;
        END IF;

        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'create_resource', 'lms_resource', p_payload->>'title', 'Added resource to Content Library');
        RETURN jsonb_build_object('success', TRUE, 'resource_id', v_id);

    ELSIF v_act = 'update_resource' THEN
        UPDATE public.lms_course_resources
        SET title = COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), title),
            description = CASE WHEN p_payload ? 'description' THEN COALESCE(p_payload->>'description', '') ELSE description END,
            resource_type = COALESCE(NULLIF(LOWER(TRIM(p_payload->>'resource_type')), ''), resource_type),
            category_code = CASE WHEN p_payload ? 'category_code' THEN NULLIF(LOWER(TRIM(p_payload->>'category_code')), '') ELSE category_code END,
            academic_session = CASE WHEN p_payload ? 'academic_session' THEN NULLIF(TRIM(p_payload->>'academic_session'), '') ELSE academic_session END,
            subject_id = CASE WHEN p_payload ? 'subject_id' THEN v_subject_id ELSE subject_id END,
            tags = CASE WHEN p_payload ? 'tags' THEN v_tags ELSE tags END,
            difficulty_level = COALESCE(NULLIF(LOWER(p_payload->>'difficulty_level'), ''), difficulty_level),
            language_code = COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), language_code),
            visibility = COALESCE(NULLIF(LOWER(p_payload->>'visibility'), ''), visibility),
            copyright_attribution = CASE WHEN p_payload ? 'copyright_attribution' THEN NULLIF(TRIM(p_payload->>'copyright_attribution'), '') ELSE copyright_attribution END,
            access_permissions = COALESCE(p_payload->'access_permissions', access_permissions),
            publication_status = COALESCE(v_pub_status, publication_status),
            review_status = COALESCE(v_rev_status, review_status),
            duration_seconds = COALESCE((p_payload->>'duration_seconds')::INT, duration_seconds),
            thumbnail_url = CASE WHEN p_payload ? 'thumbnail_url' THEN NULLIF(TRIM(p_payload->>'thumbnail_url'), '') ELSE thumbnail_url END,
            is_downloadable = COALESCE((p_payload->>'is_downloadable')::BOOLEAN, is_downloadable),
            is_published = CASE WHEN v_pub_status IS NOT NULL THEN (v_pub_status = 'published') ELSE is_published END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_res_id AND school_id = p_school_id AND deleted_at IS NULL;
        IF NOT FOUND THEN RAISE EXCEPTION 'NOT_FOUND: Resource not found'; END IF;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'update_resource', 'lms_resource', v_res_id::TEXT, 'Updated resource metadata');
        RETURN jsonb_build_object('success', TRUE, 'resource_id', v_res_id);

    ELSIF v_act = 'replace_file' THEN
        SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_ver
        FROM public.lms_resource_versions WHERE resource_id = v_res_id AND school_id = p_school_id;

        UPDATE public.lms_resource_versions SET is_current = FALSE WHERE resource_id = v_res_id AND school_id = p_school_id;

        INSERT INTO public.lms_resource_versions (
            school_id, resource_id, version_number, file_url, external_url, document_id,
            file_name, file_size_bytes, checksum_sha256, uploaded_by, notes, is_current
        )
        VALUES (
            p_school_id, v_res_id, v_ver,
            NULLIF(TRIM(p_payload->>'file_url'), ''),
            NULLIF(TRIM(p_payload->>'external_url'), ''),
            NULLIF(p_payload->>'document_id', '')::UUID,
            NULLIF(TRIM(p_payload->>'file_name'), ''),
            COALESCE((p_payload->>'file_size_bytes')::BIGINT, 0),
            NULLIF(TRIM(p_payload->>'checksum_sha256'), ''),
            p_actor_id,
            COALESCE(NULLIF(TRIM(p_payload->>'notes'), ''), 'Replaced resource file'),
            TRUE
        );

        UPDATE public.lms_course_resources
        SET file_url = COALESCE(NULLIF(TRIM(p_payload->>'file_url'), ''), file_url),
            external_url = CASE WHEN p_payload ? 'external_url' THEN NULLIF(TRIM(p_payload->>'external_url'), '') ELSE external_url END,
            document_id = COALESCE(NULLIF(p_payload->>'document_id', '')::UUID, document_id),
            file_name = COALESCE(NULLIF(TRIM(p_payload->>'file_name'), ''), file_name),
            file_size_bytes = COALESCE((p_payload->>'file_size_bytes')::BIGINT, file_size_bytes),
            checksum_sha256 = COALESCE(NULLIF(TRIM(p_payload->>'checksum_sha256'), ''), checksum_sha256),
            version_number = v_ver,
            processing_status = 'ready',
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_res_id AND school_id = p_school_id AND deleted_at IS NULL;

        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'replace_resource_file', 'lms_resource', v_res_id::TEXT, 'Uploaded v' || v_ver);
        RETURN jsonb_build_object('success', TRUE, 'version_number', v_ver);

    ELSIF v_act = 'restore_version' THEN
        SELECT MAX(version_number) + 1 INTO v_ver FROM public.lms_resource_versions WHERE resource_id = v_res_id;
        INSERT INTO public.lms_resource_versions (
            school_id, resource_id, version_number, file_url, external_url, document_id,
            file_name, file_size_bytes, checksum_sha256, uploaded_by, notes, is_current
        )
        SELECT school_id, resource_id, COALESCE(v_ver, 1), file_url, external_url, document_id,
               file_name, file_size_bytes, checksum_sha256, p_actor_id, 'Restored from v' || version_number, TRUE
        FROM public.lms_resource_versions WHERE id = NULLIF(p_payload->>'version_id', '')::UUID AND resource_id = v_res_id AND school_id = p_school_id;

        IF NOT FOUND THEN RAISE EXCEPTION 'NOT_FOUND: Version record not found'; END IF;
        UPDATE public.lms_resource_versions SET is_current = FALSE WHERE resource_id = v_res_id AND version_number < COALESCE(v_ver, 1);

        UPDATE public.lms_course_resources r
        SET file_url = v.file_url, external_url = v.external_url, document_id = v.document_id,
            file_name = v.file_name, file_size_bytes = v.file_size_bytes, checksum_sha256 = v.checksum_sha256,
            version_number = v.version_number, updated_by = p_actor_id, updated_at = NOW()
        FROM public.lms_resource_versions v
        WHERE v.resource_id = r.id AND v.version_number = COALESCE(v_ver, 1) AND r.id = v_res_id;

        RETURN jsonb_build_object('success', TRUE, 'version_number', COALESCE(v_ver, 1));

    ELSIF v_act = 'version_history' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', v.id,
            'version_number', v.version_number,
            'file_url', COALESCE(v.file_url, v.external_url, ''),
            'file_name', COALESCE(v.file_name, ''),
            'file_size_bytes', v.file_size_bytes,
            'uploaded_by', COALESCE(pr.full_name, 'Faculty'),
            'notes', COALESCE(v.notes, ''),
            'is_current', v.is_current,
            'created_at', v.created_at
        ) ORDER BY v.version_number DESC), '[]'::jsonb)
        INTO v_items
        FROM public.lms_resource_versions v
        LEFT JOIN public.profiles pr ON pr.id = v.uploaded_by
        WHERE v.resource_id = v_res_id AND v.school_id = p_school_id;
        RETURN jsonb_build_object('versions', v_items);

    ELSIF v_act = 'usage_detail' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'link_id', l.id,
            'course_id', c.id,
            'course_title', c.title,
            'chapter_id', ch.id,
            'chapter_title', COALESCE(ch.title, 'Course Level'),
            'topic_id', ct.id,
            'topic_title', COALESCE(ct.title, '-'),
            'content_position', l.content_position,
            'usage_type', l.usage_type,
            'linked_at', l.linked_at,
            'linked_by', COALESCE(pr.full_name, 'Faculty'),
            'status', l.status
        ) ORDER BY l.linked_at DESC), '[]'::jsonb)
        INTO v_items
        FROM public.lms_course_resource_links l
        JOIN public.courses c ON c.id = l.course_id
        LEFT JOIN public.course_chapters ch ON ch.id = l.chapter_id
        LEFT JOIN public.course_topics ct ON ct.id = l.topic_id
        LEFT JOIN public.profiles pr ON pr.id = l.linked_by
        WHERE l.resource_id = v_res_id AND l.school_id = p_school_id AND l.deleted_at IS NULL AND c.deleted_at IS NULL;
        RETURN jsonb_build_object('usages', v_items);

    ELSIF v_act = 'link_to_lessons' THEN
        IF jsonb_typeof(p_payload->'targets') = 'array' AND jsonb_array_length(p_payload->'targets') > 0 THEN
            FOR v_elem IN SELECT jsonb_array_elements(p_payload->'targets') LOOP
                INSERT INTO public.lms_course_resource_links (
                    school_id, resource_id, course_id, chapter_id, topic_id, usage_type, linked_by
                )
                VALUES (
                    p_school_id, v_res_id,
                    NULLIF(v_elem->>'course_id', '')::UUID,
                    NULLIF(v_elem->>'chapter_id', '')::UUID,
                    NULLIF(v_elem->>'topic_id', '')::UUID,
                    COALESCE(NULLIF(v_elem->>'usage_type', ''), 'lesson_attachment'),
                    p_actor_id
                ) ON CONFLICT DO NOTHING;
            END LOOP;
        ELSIF v_course_id IS NOT NULL THEN
            INSERT INTO public.lms_course_resource_links (
                school_id, resource_id, course_id, chapter_id, topic_id, usage_type, linked_by
            )
            VALUES (
                p_school_id, v_res_id, v_course_id, v_chapter_id, v_topic_id,
                CASE WHEN v_topic_id IS NOT NULL THEN 'lesson_attachment' ELSE 'course_resource' END,
                p_actor_id
            ) ON CONFLICT DO NOTHING;
        END IF;
        SELECT COUNT(*)::INT INTO v_use_cnt FROM public.lms_course_resource_links WHERE resource_id = v_res_id AND deleted_at IS NULL;
        UPDATE public.lms_course_resources SET usage_count = v_use_cnt, updated_at = NOW() WHERE id = v_res_id;
        RETURN jsonb_build_object('success', TRUE, 'usage_count', v_use_cnt);

    ELSIF v_act = 'unlink_from_lesson' THEN
        UPDATE public.lms_course_resource_links SET deleted_at = NOW()
        WHERE id = NULLIF(p_payload->>'link_id', '')::UUID AND resource_id = v_res_id AND school_id = p_school_id;
        SELECT COUNT(*)::INT INTO v_use_cnt FROM public.lms_course_resource_links WHERE resource_id = v_res_id AND deleted_at IS NULL;
        UPDATE public.lms_course_resources SET usage_count = v_use_cnt WHERE id = v_res_id;
        RETURN jsonb_build_object('success', TRUE, 'usage_count', v_use_cnt);

    ELSIF v_act = 'duplicate_metadata' THEN
        INSERT INTO public.lms_course_resources (
            school_id, document_id, title, description, resource_type, file_url, external_url,
            file_name, file_size_bytes, mime_type, duration_seconds, thumbnail_url, checksum_sha256,
            academic_session, subject_id, category_code, tags, difficulty_level, language_code,
            visibility, owner_id, copyright_attribution, access_permissions, publication_status,
            review_status, processing_status, is_downloadable, is_published, created_by
        )
        SELECT school_id, document_id, title || ' (Copy)', description, resource_type, file_url, external_url,
               file_name, file_size_bytes, mime_type, duration_seconds, thumbnail_url, checksum_sha256,
               academic_session, subject_id, category_code, tags, difficulty_level, language_code,
               visibility, p_actor_id, copyright_attribution, access_permissions, 'draft',
               'approved', processing_status, is_downloadable, FALSE, p_actor_id
        FROM public.lms_course_resources WHERE id = v_res_id AND school_id = p_school_id AND deleted_at IS NULL
        RETURNING id INTO v_id;
        RETURN jsonb_build_object('success', TRUE, 'resource_id', v_id);

    ELSIF v_act = 'archive' THEN
        UPDATE public.lms_course_resources SET is_archived = TRUE, publication_status = 'archived', is_published = FALSE, archived_at = NOW(), archived_by = p_actor_id, updated_at = NOW()
        WHERE id = v_res_id AND school_id = p_school_id AND deleted_at IS NULL;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'restore' THEN
        UPDATE public.lms_course_resources SET is_archived = FALSE, publication_status = 'published', is_published = TRUE, archived_at = NULL, updated_at = NOW()
        WHERE id = v_res_id AND school_id = p_school_id AND deleted_at IS NULL;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'delete' THEN
        SELECT COUNT(*)::INT INTO v_use_cnt FROM public.lms_course_resource_links WHERE resource_id = v_res_id AND deleted_at IS NULL;
        IF v_use_cnt > 0 AND NOT COALESCE((p_payload->>'force_unlink')::BOOLEAN, FALSE) THEN
            RAISE EXCEPTION 'PRECONDITION_FAILED: Resource is currently linked to % course/lesson(s). Unlink or archive instead.', v_use_cnt;
        END IF;
        UPDATE public.lms_course_resource_links SET deleted_at = NOW() WHERE resource_id = v_res_id AND school_id = p_school_id;
        UPDATE public.lms_course_resources SET deleted_at = NOW(), updated_by = p_actor_id WHERE id = v_res_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act IN ('track_view', 'track_download') THEN
        UPDATE public.lms_course_resources
        SET views_count = views_count + CASE WHEN v_act = 'track_view' THEN 1 ELSE 0 END,
            downloads_count = downloads_count + CASE WHEN v_act = 'track_download' THEN 1 ELSE 0 END
        WHERE id = v_res_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'bulk_action' THEN
        v_id := NULL;
        FOR v_rid_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'resource_ids', '[]'::jsonb)) LOOP
            IF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'archive' THEN
                UPDATE public.lms_course_resources SET is_archived = TRUE, publication_status = 'archived', is_published = FALSE, archived_at = NOW(), archived_by = p_actor_id WHERE id = v_rid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'restore' THEN
                UPDATE public.lms_course_resources SET is_archived = FALSE, publication_status = 'published', is_published = TRUE, archived_at = NULL WHERE id = v_rid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'categorize' THEN
                UPDATE public.lms_course_resources SET category_code = NULLIF(LOWER(TRIM(p_payload->>'category_code')), ''), updated_at = NOW() WHERE id = v_rid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'tag' THEN
                UPDATE public.lms_course_resources SET tags = (SELECT COALESCE(array_agg(DISTINCT t), '{}'::text[]) FROM unnest(COALESCE(tags, '{}'::text[]) || v_tags) t), updated_at = NOW() WHERE id = v_rid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'link_course' AND v_course_id IS NOT NULL THEN
                INSERT INTO public.lms_course_resource_links (school_id, resource_id, course_id, chapter_id, topic_id, usage_type, linked_by)
                VALUES (p_school_id, v_rid_text::UUID, v_course_id, v_chapter_id, v_topic_id, CASE WHEN v_topic_id IS NOT NULL THEN 'lesson_attachment' ELSE 'course_resource' END, p_actor_id)
                ON CONFLICT DO NOTHING;
                UPDATE public.lms_course_resources r SET usage_count = (SELECT COUNT(*)::INT FROM public.lms_course_resource_links l WHERE l.resource_id = r.id AND l.deleted_at IS NULL) WHERE r.id = v_rid_text::UUID;
            END IF;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported content library operation %', v_act;
END;
$$;


-- ============================================================================
-- 5. OVERVIEW & CONTENT HEALTH ENGINE STORED PROCEDURE
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_lms_content_health_engine(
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
    v_act TEXT := LOWER(COALESCE(p_action, 'scan_and_overview'));
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_days INT := GREATEST(7, COALESCE((p_payload->>'date_range_days')::INT, 30));
    v_issue_id UUID := NULLIF(p_payload->>'issue_id', '')::UUID;
    v_tab TEXT := LOWER(COALESCE(p_payload->>'tab', 'overview'));
    v_sev_filter TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'severity', ''))), '');
    v_status_filter TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_kpis JSONB;
    v_content_by_type JSONB := '[]'::jsonb;
    v_pub_status JSONB := '[]'::jsonb;
    v_pillars JSONB := '[]'::jsonb;
    v_usage_trend JSONB := '[]'::jsonb;
    v_course_health JSONB := '[]'::jsonb;
    v_modules_health JSONB := '[]'::jsonb;
    v_lessons_health JSONB := '[]'::jsonb;
    v_resources_health JSONB := '[]'::jsonb;
    v_issues JSONB := '[]'::jsonb;
    v_alerts JSONB := '[]'::jsonb;
    v_insights JSONB := '[]'::jsonb;
    v_rules JSONB := '[]'::jsonb;
    v_active_keys TEXT[] := '{}'::text[];
    v_health_score INT := 100;
    v_pen_completion NUMERIC := 0;
    v_pen_links NUMERIC := 0;
    v_pen_files NUMERIC := 0;
    v_pen_meta NUMERIC := 0;
    v_pen_usage NUMERIC := 0;
    v_iss RECORD;
    v_still_invalid BOOLEAN;
    v_elem_text TEXT;
    v_resolved_cnt INT := 0;
    v_failed_cnt INT := 0;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'scan_and_overview' THEN
        -- Step 1: Deterministic rule-driven health evaluation into lms_content_health_issues
        WITH detected AS (
            -- Course empty curriculum
            SELECT
                'COURSE_EMPTY_CURRICULUM' AS rule_code,
                'course_empty_' || c.id::TEXT AS issue_key,
                'Empty Course Curriculum' AS issue_title,
                'Course "' || c.title || '" has no modules or lessons.' AS description,
                'critical' AS severity, 'content_completion' AS pillar,
                'course' AS entity_type, c.id AS entity_id, c.title AS entity_title,
                c.id AS course_id, NULL::UUID AS chapter_id, NULL::UUID AS topic_id, NULL::UUID AS resource_id,
                'Add modules and lessons to this course curriculum.' AS recommended_action,
                'curriculum' AS fix_target_tab
            FROM public.courses c
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (SELECT COUNT(*) FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL) = 0

            UNION ALL
            -- Course missing thumbnail
            SELECT
                'COURSE_MISSING_THUMBNAIL', 'course_thumb_' || c.id::TEXT,
                'Missing Course Cover Image',
                'Course "' || c.title || '" has no thumbnail cover image.',
                'warning', 'metadata_quality', 'course', c.id, c.title,
                c.id, NULL::UUID, NULL::UUID, NULL::UUID,
                'Upload or set a cover image in Course Details.', 'details'
            FROM public.courses c
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND COALESCE(TRIM(c.thumbnail_url), '') = ''

            UNION ALL
            -- Course missing learning objectives
            SELECT
                'COURSE_MISSING_OBJECTIVES', 'course_obj_' || c.id::TEXT,
                'Missing Learning Objectives',
                'Course "' || c.title || '" has no documented learning objectives.',
                'recommendation', 'metadata_quality', 'course', c.id, c.title,
                c.id, NULL::UUID, NULL::UUID, NULL::UUID,
                'Add learning objectives in Course Details.', 'details'
            FROM public.courses c
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND COALESCE(jsonb_array_length(c.learning_objectives), 0) = 0

            UNION ALL
            -- Empty module
            SELECT
                'MODULE_EMPTY', 'module_empty_' || ch.id::TEXT,
                'Empty Module Without Lessons',
                'Module "' || ch.title || '" in "' || c.title || '" contains 0 lessons.',
                'critical', 'content_completion', 'module', ch.id, ch.title,
                c.id, ch.id, NULL::UUID, NULL::UUID,
                'Add or import lessons inside this module.', 'curriculum'
            FROM public.course_chapters ch
            JOIN public.courses c ON c.id = ch.course_id
            WHERE ch.school_id = p_school_id AND ch.deleted_at IS NULL AND c.deleted_at IS NULL
              AND (SELECT COUNT(*) FROM public.course_topics ct WHERE ct.chapter_id = ch.id AND ct.deleted_at IS NULL) = 0

            UNION ALL
            -- Lesson missing content / video / pdf media
            SELECT
                'LESSON_MISSING_CONTENT', 'lesson_content_' || ct.id::TEXT,
                CASE LOWER(COALESCE(ct.lesson_type, 'text'))
                    WHEN 'video' THEN 'Missing Video Media'
                    WHEN 'pdf' THEN 'Missing PDF File'
                    WHEN 'audio' THEN 'Missing Audio Track'
                    ELSE 'Lesson Missing Content'
                END,
                'Lesson "' || ct.title || '" (' || UPPER(COALESCE(ct.lesson_type, 'text')) || ') has missing content or media file.',
                'critical', 'file_accessibility', 'lesson', ct.id, ct.title,
                ct.course_id, ct.chapter_id, ct.id, NULL::UUID,
                'Open lesson editor at Content section and upload media or write lesson body.', 'lesson_content'
            FROM public.course_topics ct
            JOIN public.courses c ON c.id = ct.course_id
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL
              AND LOWER(COALESCE(ct.lesson_type, 'text')) <> 'quiz'
              AND (
                  (LOWER(COALESCE(ct.lesson_type, 'text')) IN ('text', 'interactive') AND LENGTH(TRIM(COALESCE(ct.content, ''))) < 15 AND COALESCE(TRIM(ct.media_url), '') = '')
                  OR (LOWER(COALESCE(ct.lesson_type, 'text')) IN ('video', 'pdf', 'audio', 'presentation') AND COALESCE(TRIM(ct.media_url), '') = '' AND ct.document_id IS NULL)
              )

            UNION ALL
            -- Lesson missing summary
            SELECT
                'LESSON_MISSING_SUMMARY', 'lesson_sum_' || ct.id::TEXT,
                'Missing Lesson Description',
                'Lesson "' || ct.title || '" lacks a concise summary/description.',
                'warning', 'metadata_quality', 'lesson', ct.id, ct.title,
                ct.course_id, ct.chapter_id, ct.id, NULL::UUID,
                'Open lesson editor and add a clear description.', 'lesson_description'
            FROM public.course_topics ct
            JOIN public.courses c ON c.id = ct.course_id
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL
              AND LENGTH(TRIM(COALESCE(ct.summary, ''))) < 8

            UNION ALL
            -- Lesson missing learning outcomes
            SELECT
                'LESSON_MISSING_OBJECTIVES', 'lesson_obj_' || ct.id::TEXT,
                'Missing Lesson Learning Objectives',
                'Lesson "' || ct.title || '" has no defined learning outcomes.',
                'recommendation', 'metadata_quality', 'lesson', ct.id, ct.title,
                ct.course_id, ct.chapter_id, ct.id, NULL::UUID,
                'Define learning objectives inside the lesson editor.', 'lesson_objectives'
            FROM public.course_topics ct
            JOIN public.courses c ON c.id = ct.course_id
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL
              AND COALESCE(jsonb_array_length(ct.learning_outcomes), 0) = 0

            UNION ALL
            -- Quiz lesson missing exam / questions
            SELECT
                'LESSON_QUIZ_INVALID', 'lesson_quiz_' || ct.id::TEXT,
                'Quiz Lesson Missing Questions',
                'Quiz lesson "' || ct.title || '" is not linked to an assessment with active questions.',
                'critical', 'link_validity', 'lesson', ct.id, ct.title,
                ct.course_id, ct.chapter_id, ct.id, NULL::UUID,
                'Link a Question Bank quiz or add questions in Paper Builder.', 'lesson_quiz'
            FROM public.course_topics ct
            JOIN public.courses c ON c.id = ct.course_id
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL
              AND LOWER(COALESCE(ct.lesson_type, '')) = 'quiz'
              AND (ct.exam_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.exam_questions eq WHERE eq.exam_id = ct.exam_id))

            UNION ALL
            -- Broken or missing resource link
            SELECT
                'RESOURCE_BROKEN_LINK', 'res_link_' || r.id::TEXT,
                'Broken or Inaccessible Resource File',
                'Resource "' || r.title || '" lacks a valid file URL, external URL or Document Vault reference.',
                'critical', 'link_validity', 'resource', r.id, r.title,
                r.course_id, r.chapter_id, r.topic_id, r.id,
                'Open resource in Content Library and upload or replace its file.', 'resource_library'
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND NOT COALESCE(r.is_archived, FALSE)
              AND COALESCE(TRIM(r.file_url), '') = '' AND COALESCE(TRIM(r.external_url), '') = '' AND r.document_id IS NULL

            UNION ALL
            -- Resource missing metadata
            SELECT
                'RESOURCE_MISSING_METADATA', 'res_meta_' || r.id::TEXT,
                'Incomplete Resource Metadata',
                'Resource "' || r.title || '" has missing description or search tags.',
                'warning', 'metadata_quality', 'resource', r.id, r.title,
                r.course_id, r.chapter_id, r.topic_id, r.id,
                'Edit resource metadata in Content Library to add description and tags.', 'resource_library'
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND NOT COALESCE(r.is_archived, FALSE)
              AND (LENGTH(TRIM(COALESCE(r.description, ''))) < 6 OR COALESCE(array_length(r.tags, 1), 0) = 0)

            UNION ALL
            -- Resource large file > 500MB
            SELECT
                'RESOURCE_LARGE_FILE', 'res_large_' || r.id::TEXT,
                'Large File Size (> 500 MB)',
                'Resource "' || r.title || '" exceeds 500 MB and may slow mobile playback.',
                'warning', 'file_accessibility', 'resource', r.id, r.title,
                r.course_id, r.chapter_id, r.topic_id, r.id,
                'Optimize or compress media file for faster student loading.', 'resource_library'
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND NOT COALESCE(r.is_archived, FALSE)
              AND COALESCE(r.file_size_bytes, 0) > 524288000

            UNION ALL
            -- Unused content
            SELECT
                'RESOURCE_UNUSED_CONTENT', 'res_unused_' || r.id::TEXT,
                'Unused Resource (0 Views & Unlinked)',
                'Resource "' || r.title || '" has 0 views and is not linked to any lesson.',
                'recommendation', 'usage_engagement', 'resource', r.id, r.title,
                r.course_id, r.chapter_id, r.topic_id, r.id,
                'Link this resource to relevant courses or archive it if obsolete.', 'resource_library'
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND NOT COALESCE(r.is_archived, FALSE)
              AND COALESCE(r.views_count, 0) = 0 AND COALESCE(r.usage_count, 0) = 0
              AND r.course_id IS NULL
              AND NOT EXISTS (SELECT 1 FROM public.lms_course_resource_links l WHERE l.resource_id = r.id AND l.deleted_at IS NULL)
        ),
        active_filtered AS (
            SELECT d.*
            FROM detected d
            JOIN public.lms_health_validation_rules r ON r.school_id = p_school_id AND r.rule_code = d.rule_code AND r.is_active = TRUE
        ),
        upserted AS (
            INSERT INTO public.lms_content_health_issues (
                school_id, rule_code, issue_key, issue_title, description, severity, pillar,
                entity_type, entity_id, entity_title, course_id, chapter_id, topic_id, resource_id,
                recommended_action, fix_target_tab, status, last_checked_at
            )
            SELECT
                p_school_id, rule_code, issue_key, issue_title, description, severity, pillar,
                entity_type, entity_id, entity_title, course_id, chapter_id, topic_id, resource_id,
                recommended_action, fix_target_tab, 'open', NOW()
            FROM active_filtered
            ON CONFLICT (school_id, issue_key) DO UPDATE SET
                issue_title = EXCLUDED.issue_title,
                description = EXCLUDED.description,
                severity = EXCLUDED.severity,
                pillar = EXCLUDED.pillar,
                course_id = EXCLUDED.course_id,
                chapter_id = EXCLUDED.chapter_id,
                topic_id = EXCLUDED.topic_id,
                recommended_action = EXCLUDED.recommended_action,
                fix_target_tab = EXCLUDED.fix_target_tab,
                status = CASE WHEN public.lms_content_health_issues.status = 'ignored' THEN 'ignored' ELSE 'open' END,
                resolved_at = CASE WHEN public.lms_content_health_issues.status = 'ignored' THEN public.lms_content_health_issues.resolved_at ELSE NULL END,
                last_checked_at = NOW()
            RETURNING issue_key
        )
        SELECT COALESCE(array_agg(issue_key), '{}'::text[]) INTO v_active_keys FROM upserted;

        -- Auto-resolve issues that are no longer detected!
        UPDATE public.lms_content_health_issues
        SET status = 'resolved',
            resolved_at = COALESCE(resolved_at, NOW()),
            last_checked_at = NOW()
        WHERE school_id = p_school_id
          AND status IN ('open', 'in_review')
          AND NOT (issue_key = ANY(v_active_keys));

        -- Compute KPIs & Pillar scores dynamically
        SELECT jsonb_build_object(
            'total_courses', (
                SELECT COUNT(*)::INT FROM public.courses c
                WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
                  AND (v_session IS NULL OR COALESCE(c.academic_session, '2026-27') = v_session)
                  AND (v_course_id IS NULL OR c.id = v_course_id)
                  AND (v_subject_id IS NULL OR c.subject_id = v_subject_id OR c.academic_subject_id = v_subject_id)
            ),
            'total_modules', (
                SELECT COUNT(*)::INT FROM public.course_chapters ch
                JOIN public.courses c ON c.id = ch.course_id
                WHERE ch.school_id = p_school_id AND ch.deleted_at IS NULL AND c.deleted_at IS NULL
                  AND (v_session IS NULL OR COALESCE(c.academic_session, '2026-27') = v_session)
                  AND (v_course_id IS NULL OR c.id = v_course_id)
                  AND (v_subject_id IS NULL OR c.subject_id = v_subject_id OR c.academic_subject_id = v_subject_id)
            ),
            'total_lessons', (
                SELECT COUNT(*)::INT FROM public.course_topics ct
                JOIN public.courses c ON c.id = ct.course_id
                WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL
                  AND (v_session IS NULL OR COALESCE(c.academic_session, '2026-27') = v_session)
                  AND (v_course_id IS NULL OR c.id = v_course_id)
                  AND (v_subject_id IS NULL OR c.subject_id = v_subject_id OR c.academic_subject_id = v_subject_id)
            ),
            'total_resources', (
                SELECT COUNT(*)::INT FROM public.lms_course_resources r
                WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
                  AND (v_session IS NULL OR COALESCE(r.academic_session, '2026-27') = v_session)
                  AND (v_course_id IS NULL OR r.course_id = v_course_id)
                  AND (v_subject_id IS NULL OR r.subject_id = v_subject_id OR r.academic_subject_id = v_subject_id)
            ),
            'published_content', (
                SELECT COUNT(*)::INT FROM public.lms_course_resources r
                WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND LOWER(COALESCE(r.publication_status, 'published')) = 'published' AND NOT COALESCE(r.is_archived, FALSE)
            ),
            'draft_content', (
                SELECT COUNT(*)::INT FROM public.lms_course_resources r
                WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND LOWER(COALESCE(r.publication_status, '')) = 'draft' AND NOT COALESCE(r.is_archived, FALSE)
            ),
            'under_review_content', (
                SELECT COUNT(*)::INT FROM public.lms_course_resources r
                WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND LOWER(COALESCE(r.review_status, '')) IN ('pending_review', 'changes_requested', 'in_review', 'under_review')
            ),
            'linked_in_courses', (
                SELECT COUNT(*)::INT FROM public.lms_course_resource_links l
                WHERE l.school_id = p_school_id AND l.deleted_at IS NULL
            ),
            'storage_used_bytes', (
                SELECT COALESCE(SUM(COALESCE(r.file_size_bytes, 0)), 0)::BIGINT FROM public.lms_course_resources r
                WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
            ),
            'critical_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.school_id = p_school_id AND i.status IN ('open','in_review') AND i.severity = 'critical'),
            'warnings', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.school_id = p_school_id AND i.status IN ('open','in_review') AND i.severity = 'warning'),
            'recommendations', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.school_id = p_school_id AND i.status IN ('open','in_review') AND i.severity = 'recommendation'),
            'resolved_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.school_id = p_school_id AND i.status = 'resolved')
        ) INTO v_kpis;

        SELECT
            COALESCE(SUM(r.weight_penalty) FILTER (WHERE i.pillar = 'content_completion'), 0),
            COALESCE(SUM(r.weight_penalty) FILTER (WHERE i.pillar = 'link_validity'), 0),
            COALESCE(SUM(r.weight_penalty) FILTER (WHERE i.pillar = 'file_accessibility'), 0),
            COALESCE(SUM(r.weight_penalty) FILTER (WHERE i.pillar = 'metadata_quality'), 0),
            COALESCE(SUM(r.weight_penalty) FILTER (WHERE i.pillar = 'usage_engagement'), 0)
        INTO v_pen_completion, v_pen_links, v_pen_files, v_pen_meta, v_pen_usage
        FROM public.lms_content_health_issues i
        JOIN public.lms_health_validation_rules r ON r.school_id = i.school_id AND r.rule_code = i.rule_code
        WHERE i.school_id = p_school_id AND i.status IN ('open', 'in_review')
          AND (v_course_id IS NULL OR i.course_id = v_course_id);

        v_health_score := GREATEST(20, LEAST(100, ROUND(100 - LEAST(35, v_pen_completion * 0.45) - LEAST(25, v_pen_links * 0.5) - LEAST(20, v_pen_files * 0.4) - LEAST(15, v_pen_meta * 0.3) - LEAST(5, v_pen_usage * 0.2))));
        v_kpis := v_kpis || jsonb_build_object('health_score', v_health_score);

        v_pillars := jsonb_build_array(
            jsonb_build_object('code', 'content_completion', 'label', 'Content Completion', 'score', GREATEST(30, LEAST(100, ROUND(100 - v_pen_completion * 0.8)))),
            jsonb_build_object('code', 'link_validity', 'label', 'Link Validity', 'score', GREATEST(30, LEAST(100, ROUND(100 - v_pen_links * 1.1)))),
            jsonb_build_object('code', 'file_accessibility', 'label', 'File Accessibility', 'score', GREATEST(30, LEAST(100, ROUND(100 - v_pen_files * 0.9)))),
            jsonb_build_object('code', 'metadata_quality', 'label', 'Metadata Quality', 'score', GREATEST(30, LEAST(100, ROUND(100 - v_pen_meta * 0.7)))),
            jsonb_build_object('code', 'usage_engagement', 'label', 'Usage & Engagement', 'score', GREATEST(40, LEAST(100, ROUND(100 - v_pen_usage * 0.6))))
        );

        -- Content by type (Resources + Lessons combined cleanly)
        SELECT COALESCE(jsonb_agg(jsonb_build_object('type', t.rtype, 'count', t.cnt)), '[]'::jsonb)
        INTO v_content_by_type
        FROM (
            SELECT LOWER(COALESCE(r.resource_type, 'document')) AS rtype, COUNT(*)::INT AS cnt
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
            GROUP BY 1 ORDER BY 2 DESC
        ) t;

        -- Publication status distribution
        SELECT jsonb_build_array(
            jsonb_build_object('status', 'published', 'label', 'Published', 'count', (SELECT COUNT(*)::INT FROM public.lms_course_resources WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status,'published')) = 'published' AND NOT COALESCE(is_archived, FALSE))),
            jsonb_build_object('status', 'draft', 'label', 'Draft', 'count', (SELECT COUNT(*)::INT FROM public.lms_course_resources WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status,'')) = 'draft' AND NOT COALESCE(is_archived, FALSE))),
            jsonb_build_object('status', 'under_review', 'label', 'Under Review', 'count', (SELECT COUNT(*)::INT FROM public.lms_course_resources WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(review_status,'')) IN ('pending_review','changes_requested','under_review'))),
            jsonb_build_object('status', 'archived', 'label', 'Archived', 'count', (SELECT COUNT(*)::INT FROM public.lms_course_resources WHERE school_id = p_school_id AND deleted_at IS NULL AND (COALESCE(is_archived,FALSE) OR LOWER(COALESCE(publication_status,'')) = 'archived')))
        ) INTO v_pub_status;

        -- Content usage trend from student_topic_progress & resource activity across days window
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'label', TO_CHAR(d.day, 'Mon DD'),
            'views', COALESCE((SELECT COUNT(*)::INT FROM public.student_topic_progress stp WHERE stp.updated_at::DATE = d.day::DATE), 0) + COALESCE((SELECT COUNT(*)::INT FROM public.lms_course_resources r WHERE r.created_at::DATE = d.day::DATE AND r.school_id = p_school_id), 0),
            'downloads', COALESCE((SELECT COUNT(*)::INT FROM public.lms_course_resource_links l WHERE l.linked_at::DATE = d.day::DATE AND l.school_id = p_school_id), 0)
        ) ORDER BY d.day), '[]'::jsonb)
        INTO v_usage_trend
        FROM generate_series(NOW()::DATE - LEAST(30, v_days), NOW()::DATE, INTERVAL '3 days') AS d(day);

        -- Course Health comparison
        SELECT COALESCE(jsonb_agg(subq.row_obj), '[]'::jsonb)
        INTO v_course_health
        FROM (
            SELECT
                jsonb_build_object(
                    'course_id', c.id,
                    'title', c.title,
                    'subject_name', COALESCE(sub.name, asub.name, 'General'),
                    'publication_status', COALESCE(c.publication_status, 'draft'),
                    'module_count', (SELECT COUNT(*)::INT FROM public.course_chapters ch WHERE ch.course_id = c.id AND ch.deleted_at IS NULL),
                    'lesson_count', (SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL),
                    'open_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review')),
                    'critical_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review') AND i.severity = 'critical'),
                    'health_score', GREATEST(25, 100 - COALESCE((SELECT COUNT(*)::INT * 12 FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review') AND i.severity = 'critical'), 0) - COALESCE((SELECT COUNT(*)::INT * 4 FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review') AND i.severity = 'warning'), 0))
                ) AS row_obj,
                (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review')) AS oi
            FROM public.courses c
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (v_session IS NULL OR COALESCE(c.academic_session, '2026-27') = v_session)
              AND (v_course_id IS NULL OR c.id = v_course_id)
              AND (v_subject_id IS NULL OR c.subject_id = v_subject_id OR c.academic_subject_id = v_subject_id)
            ORDER BY oi DESC, c.title
        ) subq;

        -- Modules Health
        SELECT COALESCE(jsonb_agg(subq.row_obj), '[]'::jsonb)
        INTO v_modules_health
        FROM (
            SELECT
                jsonb_build_object(
                    'module_id', ch.id,
                    'title', ch.title,
                    'course_id', c.id,
                    'course_title', c.title,
                    'lesson_count', (SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.chapter_id = ch.id AND ct.deleted_at IS NULL),
                    'open_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.chapter_id = ch.id AND i.status IN ('open','in_review')),
                    'is_published', COALESCE(ch.is_published, TRUE)
                ) AS row_obj,
                (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.chapter_id = ch.id AND i.status IN ('open','in_review')) AS oi
            FROM public.course_chapters ch
            JOIN public.courses c ON c.id = ch.course_id
            WHERE ch.school_id = p_school_id AND ch.deleted_at IS NULL AND c.deleted_at IS NULL
              AND (v_course_id IS NULL OR c.id = v_course_id)
            ORDER BY oi DESC, ch.chapter_order
        ) subq;

        -- Lessons Health
        SELECT COALESCE(jsonb_agg(subq.row_obj), '[]'::jsonb)
        INTO v_lessons_health
        FROM (
            SELECT
                jsonb_build_object(
                    'topic_id', ct.id,
                    'title', ct.title,
                    'lesson_type', LOWER(COALESCE(ct.lesson_type, 'text')),
                    'course_id', c.id,
                    'course_title', c.title,
                    'chapter_id', ch.id,
                    'chapter_title', ch.title,
                    'is_published', COALESCE(ct.is_published, TRUE),
                    'open_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.topic_id = ct.id AND i.status IN ('open','in_review'))
                ) AS row_obj,
                (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.topic_id = ct.id AND i.status IN ('open','in_review')) AS oi
            FROM public.course_topics ct
            JOIN public.course_chapters ch ON ch.id = ct.chapter_id
            JOIN public.courses c ON c.id = ch.course_id
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL
              AND (v_course_id IS NULL OR c.id = v_course_id)
            ORDER BY oi DESC, ct.topic_order
        ) subq;

        -- Resources Health
        SELECT COALESCE(jsonb_agg(subq.row_obj), '[]'::jsonb)
        INTO v_resources_health
        FROM (
            SELECT
                jsonb_build_object(
                    'resource_id', r.id,
                    'title', r.title,
                    'resource_type', LOWER(r.resource_type),
                    'file_size_bytes', COALESCE(r.file_size_bytes, 0),
                    'processing_status', COALESCE(r.processing_status, 'ready'),
                    'review_status', COALESCE(r.review_status, 'approved'),
                    'open_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.resource_id = r.id AND i.status IN ('open','in_review'))
                ) AS row_obj,
                (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.resource_id = r.id AND i.status IN ('open','in_review')) AS oi
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
              AND (v_course_id IS NULL OR r.course_id = v_course_id)
            ORDER BY oi DESC, r.created_at DESC
        ) subq;

        -- Issues list (filtered by tab/severity/status/search)
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', i.id,
            'rule_code', i.rule_code,
            'issue_title', i.issue_title,
            'description', i.description,
            'severity', i.severity,
            'pillar', i.pillar,
            'entity_type', i.entity_type,
            'entity_id', i.entity_id,
            'entity_title', i.entity_title,
            'course_id', i.course_id,
            'course_title', COALESCE(c.title, '-'),
            'chapter_id', i.chapter_id,
            'chapter_title', COALESCE(ch.title, '-'),
            'topic_id', i.topic_id,
            'resource_id', i.resource_id,
            'recommended_action', i.recommended_action,
            'fix_target_tab', i.fix_target_tab,
            'status', i.status,
            'assigned_to', i.assigned_to,
            'assignee_name', COALESCE(pr.full_name, 'Unassigned'),
            'ignore_reason', COALESCE(i.ignore_reason, ''),
            'detected_at', i.detected_at,
            'resolved_at', i.resolved_at,
            'history', COALESCE(i.history, '[]'::jsonb)
        ) ORDER BY CASE i.severity WHEN 'critical' THEN 1 WHEN 'warning' THEN 2 ELSE 3 END, i.detected_at DESC), '[]'::jsonb)
        INTO v_issues
        FROM public.lms_content_health_issues i
        LEFT JOIN public.courses c ON c.id = i.course_id
        LEFT JOIN public.course_chapters ch ON ch.id = i.chapter_id
        LEFT JOIN public.profiles pr ON pr.id = i.assigned_to
        WHERE i.school_id = p_school_id
          AND (v_course_id IS NULL OR i.course_id = v_course_id)
          AND (
              (v_tab = 'resolved' AND i.status = 'resolved')
              OR (v_tab = 'review_queue' AND i.status = 'in_review')
              OR (v_tab = 'critical' AND i.status IN ('open', 'in_review') AND i.severity = 'critical')
              OR (v_tab = 'warnings' AND i.status IN ('open', 'in_review') AND i.severity = 'warning')
              OR (v_tab NOT IN ('resolved', 'review_queue', 'critical', 'warnings') AND (v_status_filter IS NULL OR i.status = v_status_filter))
          )
          AND (v_sev_filter IS NULL OR i.severity = v_sev_filter)
          AND (v_search IS NULL OR LOWER(i.issue_title || ' ' || i.description || ' ' || i.entity_title || ' ' || COALESCE(c.title, '')) LIKE '%' || v_search || '%');

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'rule_code', a.rule_code,
            'label', a.issue_title,
            'severity', a.sev,
            'count', a.cnt
        ) ORDER BY a.cnt DESC), '[]'::jsonb)
        INTO v_alerts
        FROM (
            SELECT i.rule_code, i.issue_title, MAX(i.severity) AS sev, COUNT(*)::INT AS cnt
            FROM public.lms_content_health_issues i
            WHERE i.school_id = p_school_id AND i.status IN ('open', 'in_review')
            GROUP BY i.rule_code, i.issue_title
        ) a;

        v_insights := jsonb_build_array(
            jsonb_build_object('severity', CASE WHEN v_health_score >= 85 THEN 'success' ELSE 'warning' END, 'text', v_health_score || '% overall curriculum health across active resources and courses.'),
            jsonb_build_object('severity', CASE WHEN COALESCE((v_kpis->>'critical_issues')::INT, 0) > 0 THEN 'critical' ELSE 'success' END, 'text', COALESCE((v_kpis->>'critical_issues')::INT, 0) || ' critical issues require content or link remediation.'),
            jsonb_build_object('severity', 'warning', 'text', COALESCE((v_kpis->>'under_review_content')::INT, 0) || ' resources currently in editorial review queue.'),
            jsonb_build_object('severity', 'info', 'text', COALESCE((v_kpis->>'draft_content')::INT, 0) || ' draft resources pending publication.')
        );

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', r.id, 'rule_code', r.rule_code, 'title', r.title,
            'description', r.description, 'severity', r.severity,
            'pillar', r.pillar, 'weight_penalty', r.weight_penalty, 'is_active', r.is_active
        ) ORDER BY r.severity, r.title), '[]'::jsonb)
        INTO v_rules FROM public.lms_health_validation_rules r WHERE r.school_id = p_school_id;

        RETURN jsonb_build_object(
            'kpis', v_kpis,
            'content_by_type', v_content_by_type,
            'publication_status', v_pub_status,
            'pillars', v_pillars,
            'usage_trend', v_usage_trend,
            'course_health', v_course_health,
            'modules_health', v_modules_health,
            'lessons_health', v_lessons_health,
            'resources_health', v_resources_health,
            'issues', v_issues,
            'alerts', v_alerts,
            'insights', v_insights,
            'rules', v_rules
        );

    ELSIF v_act = 'assign_reviewer' THEN
        UPDATE public.lms_content_health_issues
        SET assigned_to = NULLIF(p_payload->>'reviewer_id', '')::UUID,
            status = CASE WHEN status = 'open' THEN 'in_review' ELSE status END,
            history = COALESCE(history, '[]'::jsonb) || jsonb_build_array(jsonb_build_object('action', 'assigned', 'by', p_actor_id, 'at', NOW())),
            last_checked_at = NOW()
        WHERE id = v_issue_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'ignore_issue' THEN
        IF LENGTH(TRIM(COALESCE(p_payload->>'reason', ''))) < 3 THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Ignore reason is required';
        END IF;
        UPDATE public.lms_content_health_issues
        SET status = 'ignored',
            ignore_reason = TRIM(p_payload->>'reason'),
            history = COALESCE(history, '[]'::jsonb) || jsonb_build_array(jsonb_build_object('action', 'ignored', 'reason', TRIM(p_payload->>'reason'), 'by', p_actor_id, 'at', NOW())),
            last_checked_at = NOW()
        WHERE id = v_issue_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'mark_resolved' THEN
        SELECT * INTO v_iss FROM public.lms_content_health_issues WHERE id = v_issue_id AND school_id = p_school_id LIMIT 1;
        IF v_iss.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Issue not found'; END IF;

        -- Strictly verify the underlying defect is actually fixed!
        v_still_invalid := FALSE;
        IF v_iss.rule_code = 'COURSE_MISSING_THUMBNAIL' THEN
            SELECT COALESCE(TRIM(thumbnail_url), '') = '' INTO v_still_invalid FROM public.courses WHERE id = v_iss.entity_id;
        ELSIF v_iss.rule_code = 'COURSE_MISSING_OBJECTIVES' THEN
            SELECT COALESCE(jsonb_array_length(learning_objectives), 0) = 0 INTO v_still_invalid FROM public.courses WHERE id = v_iss.entity_id;
        ELSIF v_iss.rule_code = 'COURSE_EMPTY_CURRICULUM' THEN
            SELECT (SELECT COUNT(*) FROM public.course_topics ct WHERE ct.course_id = v_iss.entity_id AND ct.deleted_at IS NULL) = 0 INTO v_still_invalid;
        ELSIF v_iss.rule_code = 'MODULE_EMPTY' THEN
            SELECT (SELECT COUNT(*) FROM public.course_topics ct WHERE ct.chapter_id = v_iss.entity_id AND ct.deleted_at IS NULL) = 0 INTO v_still_invalid;
        ELSIF v_iss.rule_code = 'LESSON_MISSING_SUMMARY' THEN
            SELECT LENGTH(TRIM(COALESCE(summary, ''))) < 8 INTO v_still_invalid FROM public.course_topics WHERE id = v_iss.entity_id;
        ELSIF v_iss.rule_code = 'LESSON_MISSING_OBJECTIVES' THEN
            SELECT COALESCE(jsonb_array_length(learning_outcomes), 0) = 0 INTO v_still_invalid FROM public.course_topics WHERE id = v_iss.entity_id;
        ELSIF v_iss.rule_code = 'LESSON_MISSING_CONTENT' THEN
            SELECT (LOWER(COALESCE(lesson_type, 'text')) IN ('text','interactive') AND LENGTH(TRIM(COALESCE(content, ''))) < 15 AND COALESCE(TRIM(media_url), '') = '')
                OR (LOWER(COALESCE(lesson_type, 'text')) IN ('video','pdf','audio','presentation') AND COALESCE(TRIM(media_url), '') = '' AND document_id IS NULL)
            INTO v_still_invalid FROM public.course_topics WHERE id = v_iss.entity_id;
        ELSIF v_iss.rule_code = 'LESSON_QUIZ_INVALID' THEN
            SELECT (exam_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.exam_questions eq WHERE eq.exam_id = course_topics.exam_id)) INTO v_still_invalid FROM public.course_topics WHERE id = v_iss.entity_id;
        ELSIF v_iss.rule_code = 'RESOURCE_BROKEN_LINK' THEN
            SELECT COALESCE(TRIM(file_url), '') = '' AND COALESCE(TRIM(external_url), '') = '' AND document_id IS NULL INTO v_still_invalid FROM public.lms_course_resources WHERE id = v_iss.entity_id;
        ELSIF v_iss.rule_code = 'RESOURCE_MISSING_METADATA' THEN
            SELECT LENGTH(TRIM(COALESCE(description, ''))) < 6 OR COALESCE(array_length(tags, 1), 0) = 0 INTO v_still_invalid FROM public.lms_course_resources WHERE id = v_iss.entity_id;
        END IF;

        IF COALESCE(v_still_invalid, FALSE) THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Cannot mark resolved — underlying content defect still exists for "%". Fix content first.', v_iss.entity_title;
        END IF;

        UPDATE public.lms_content_health_issues
        SET status = 'resolved', resolved_by = p_actor_id, resolved_at = NOW(), last_checked_at = NOW(),
            history = COALESCE(history, '[]'::jsonb) || jsonb_build_array(jsonb_build_object('action', 'resolved_verified', 'by', p_actor_id, 'at', NOW()))
        WHERE id = v_issue_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'update_rule' THEN
        UPDATE public.lms_health_validation_rules
        SET is_active = COALESCE((p_payload->>'is_active')::BOOLEAN, is_active),
            severity = COALESCE(NULLIF(LOWER(p_payload->>'severity'), ''), severity),
            weight_penalty = COALESCE((p_payload->>'weight_penalty')::NUMERIC, weight_penalty),
            updated_at = NOW()
        WHERE school_id = p_school_id AND rule_code = p_payload->>'rule_code';
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'bulk_action' THEN
        FOR v_elem_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'issue_ids', '[]'::jsonb)) LOOP
            IF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'assign' THEN
                UPDATE public.lms_content_health_issues
                SET assigned_to = NULLIF(p_payload->>'reviewer_id', '')::UUID, status = 'in_review', last_checked_at = NOW()
                WHERE id = v_elem_text::UUID AND school_id = p_school_id;
                v_resolved_cnt := v_resolved_cnt + 1;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'review' THEN
                UPDATE public.lms_content_health_issues SET status = 'in_review', last_checked_at = NOW() WHERE id = v_elem_text::UUID AND school_id = p_school_id;
                v_resolved_cnt := v_resolved_cnt + 1;
            END IF;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE, 'updated_count', v_resolved_cnt, 'failed_count', v_failed_cnt);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported content health op %', v_act;
END;
$$;


-- ============================================================================
-- 6. ENTERPRISE QUESTION BANK STORED PROCEDURE (REUSES public.question_bank)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_lms_studio_qb_ops(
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
    v_act TEXT := LOWER(COALESCE(p_action, 'overview'));
    v_qid UUID := NULLIF(p_payload->>'question_id', '')::UUID;
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_chapter_id UUID := NULLIF(p_payload->>'chapter_id', '')::UUID;
    v_topic_id UUID := NULLIF(p_payload->>'topic_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_created_by UUID := NULLIF(p_payload->>'created_by', '')::UUID;
    v_tab TEXT := LOWER(COALESCE(p_payload->>'tab', 'all'));
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_qtype TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'question_type', ''))), '');
    v_diff TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'difficulty', ''))), '');
    v_cat TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'category_code', ''))), '');
    v_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_tag TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'tag', ''))), '');
    v_chapter_txt TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'chapter', ''))), '');
    v_used_filter TEXT := LOWER(TRIM(COALESCE(p_payload->>'used_filter', '')));
    v_sort TEXT := LOWER(COALESCE(p_payload->>'sort', 'recently_added'));
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 15)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_date_from TIMESTAMPTZ := NULLIF(p_payload->>'date_from', '')::TIMESTAMPTZ;
    v_date_to TIMESTAMPTZ := NULLIF(p_payload->>'date_to', '')::TIMESTAMPTZ;
    v_kpis JSONB;
    v_items JSONB := '[]'::jsonb;
    v_total INT := 0;
    v_src RECORD;
    v_new_id UUID;
    v_ver INT;
    v_has_attempts BOOLEAN := FALSE;
    v_use_cnt INT := 0;
    v_qid_text TEXT;
    v_tags_json JSONB;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'overview' THEN
        SELECT jsonb_build_object(
            'total_questions', COUNT(*),
            'published', COUNT(*) FILTER (WHERE LOWER(COALESCE(qb.status, 'approved')) IN ('approved', 'active', 'published')),
            'draft', COUNT(*) FILTER (WHERE LOWER(COALESCE(qb.status, '')) = 'draft'),
            'under_review', COUNT(*) FILTER (WHERE LOWER(COALESCE(qb.status, '')) IN ('under_review', 'pending_review', 'in_review')),
            'archived', COUNT(*) FILTER (WHERE LOWER(COALESCE(qb.status, '')) = 'archived'),
            'categories_count', (SELECT COUNT(DISTINCT COALESCE(NULLIF(qb2.category_code, ''), 'general')) FROM public.question_bank qb2 WHERE qb2.school_id = p_school_id AND qb2.deleted_at IS NULL),
            'subjects_covered', COUNT(DISTINCT qb.subject_id) FILTER (WHERE qb.subject_id IS NOT NULL),
            'used_in_assessments', COUNT(*) FILTER (WHERE GREATEST(COALESCE(qb.usage_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.question_bank_id = qb.id)) > 0),
            'usage_rate_pct', CASE WHEN COUNT(*) = 0 THEN 0 ELSE ROUND((COUNT(*) FILTER (WHERE GREATEST(COALESCE(qb.usage_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.question_bank_id = qb.id)) > 0)::NUMERIC / COUNT(*)) * 100, 1) END
        )
        INTO v_kpis
        FROM public.question_bank qb
        WHERE qb.school_id = p_school_id AND qb.deleted_at IS NULL;

        WITH filtered AS (
            SELECT
                qb.*,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COALESCE(c.title, '') AS course_title,
                COALESCE(ch.title, qb.chapter, '') AS module_title,
                COALESCE(pr.full_name, 'Faculty') AS author_name,
                GREATEST(COALESCE(qb.usage_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.question_bank_id = qb.id)) AS live_usage_count
            FROM public.question_bank qb
            LEFT JOIN public.subjects sub ON sub.id = qb.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = qb.subject_id
            LEFT JOIN public.courses c ON c.id = qb.course_id
            LEFT JOIN public.course_chapters ch ON ch.id = qb.chapter_id
            LEFT JOIN public.profiles pr ON pr.id = COALESCE(qb.created_by, qb.teacher_id)
            WHERE qb.school_id = p_school_id AND qb.deleted_at IS NULL
              AND (
                  (v_tab = 'archived' AND LOWER(COALESCE(qb.status, '')) = 'archived')
                  OR (v_tab <> 'archived' AND LOWER(COALESCE(qb.status, 'approved')) <> 'archived')
              )
              AND (
                  v_tab IN ('all', 'by_subject', 'by_course', 'by_module', 'by_difficulty', 'by_type', 'archived')
                  OR (v_tab = 'my_questions' AND COALESCE(qb.created_by, qb.teacher_id) = p_actor_id)
                  OR (v_tab = 'shared' AND LOWER(COALESCE(qb.visibility, 'shared')) IN ('shared', 'public', 'institution'))
                  OR (v_tab = 'draft' AND LOWER(COALESCE(qb.status, '')) = 'draft')
                  OR (v_tab = 'under_review' AND LOWER(COALESCE(qb.status, '')) IN ('under_review', 'pending_review', 'in_review'))
                  OR (v_tab = 'published' AND LOWER(COALESCE(qb.status, 'approved')) IN ('approved', 'active', 'published'))
              )
              AND (v_session IS NULL OR COALESCE(qb.academic_session, '2026-27') = v_session)
              AND (v_course_id IS NULL OR qb.course_id = v_course_id)
              AND (v_chapter_id IS NULL OR qb.chapter_id = v_chapter_id)
              AND (v_topic_id IS NULL OR qb.topic_id = v_topic_id)
              AND (v_subject_id IS NULL OR qb.subject_id = v_subject_id)
              AND (v_qtype IS NULL OR LOWER(COALESCE(qb.question_type, '')) = v_qtype)
              AND (v_diff IS NULL OR LOWER(COALESCE(qb.difficulty, '')) = v_diff)
              AND (v_cat IS NULL OR LOWER(COALESCE(qb.category_code, '')) = v_cat)
              AND (
                  v_status IS NULL
                  OR (v_status IN ('approved', 'active', 'published') AND LOWER(COALESCE(qb.status, 'approved')) IN ('approved', 'active', 'published'))
                  OR LOWER(COALESCE(qb.status, '')) = v_status
              )
              AND (v_created_by IS NULL OR COALESCE(qb.created_by, qb.teacher_id) = v_created_by)
              AND (v_chapter_txt IS NULL OR LOWER(COALESCE(qb.chapter, '') || ' ' || COALESCE(qb.topic, '')) LIKE '%' || v_chapter_txt || '%')
              AND (v_tag IS NULL OR LOWER(COALESCE(qb.tags::TEXT, '')) LIKE '%' || v_tag || '%')
              AND (v_date_from IS NULL OR qb.created_at >= v_date_from)
              AND (v_date_to IS NULL OR qb.created_at <= v_date_to)
              AND (
                  v_used_filter = '' OR v_used_filter = 'all'
                  OR (v_used_filter = 'used' AND GREATEST(COALESCE(qb.usage_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.question_bank_id = qb.id)) > 0)
                  OR (v_used_filter = 'unused' AND GREATEST(COALESCE(qb.usage_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.question_bank_id = qb.id)) = 0)
              )
              AND (
                  v_search IS NULL OR LOWER(
                      COALESCE(qb.title, '') || ' ' || qb.question_text || ' ' || COALESCE(qb.chapter, '') || ' ' ||
                      COALESCE(qb.topic, '') || ' ' || COALESCE(qb.tags::TEXT, '') || ' ' || COALESCE(sub.name, '')
                  ) LIKE '%' || v_search || '%'
              )
        )
        SELECT
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg(to_jsonb(p_row))
                FROM (
                    SELECT
                        f.id, f.question_code, COALESCE(f.title, '') AS title, f.question_text,
                        LOWER(COALESCE(f.question_type, 'mcq')) AS question_type,
                        COALESCE(f.options, '[]'::jsonb) AS options,
                        f.correct_answer,
                        LOWER(COALESCE(f.difficulty, 'medium')) AS difficulty,
                        COALESCE(f.marks, 1) AS marks,
                        COALESCE(f.negative_marks, 0) AS negative_marks,
                        COALESCE(f.partial_marks, 0) AS partial_marks,
                        COALESCE(f.evaluation_method, 'auto') AS evaluation_method,
                        f.numeric_tolerance, f.numeric_unit, f.decimal_precision, f.case_sensitive,
                        f.subject_id, f.subject_name, f.course_id, f.course_title,
                        f.chapter_id, f.module_title, f.topic_id,
                        COALESCE(f.chapter, '') AS chapter,
                        COALESCE(f.topic, '') AS topic,
                        COALESCE(f.category_code, '') AS category_code,
                        COALESCE(f.academic_session, '2026-27') AS academic_session,
                        COALESCE(f.language_code, 'EN') AS language_code,
                        COALESCE(f.learning_outcome, '') AS learning_outcome,
                        COALESCE(f.visibility, 'shared') AS visibility,
                        COALESCE(f.explanation, '') AS explanation,
                        COALESCE(f.model_answer, '') AS model_answer,
                        COALESCE(f.rubric, '{}'::jsonb) AS rubric,
                        COALESCE(f.tags, '[]'::jsonb) AS tags,
                        COALESCE(f.attachments, '[]'::jsonb) AS attachments,
                        COALESCE(f.child_questions, '[]'::jsonb) AS child_questions,
                        CASE
                            WHEN LOWER(COALESCE(f.status, 'approved')) IN ('approved', 'active', 'published') THEN 'approved'
                            ELSE LOWER(COALESCE(f.status, 'draft'))
                        END AS status,
                        f.version_number,
                        f.live_usage_count AS usage_count,
                        f.author_name AS created_by_name,
                        f.created_at,
                        f.updated_at
                    FROM filtered f
                    ORDER BY
                        CASE WHEN v_sort = 'most_used' THEN f.live_usage_count END DESC,
                        CASE WHEN v_sort = 'marks_desc' THEN COALESCE(f.marks, 1) END DESC,
                        CASE WHEN v_sort = 'difficulty' THEN f.difficulty END ASC,
                        f.created_at DESC
                    LIMIT v_page_size OFFSET v_offset
                ) p_row
            ), '[]'::jsonb)
        INTO v_total, v_items;

        RETURN jsonb_build_object('kpis', v_kpis, 'items', v_items, 'total', v_total, 'page', v_page, 'page_size', v_page_size);

    ELSIF v_act = 'save_question' THEN
        IF LENGTH(TRIM(COALESCE(p_payload->>'question_text', ''))) < 3 THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Question text is required';
        END IF;

        IF jsonb_typeof(p_payload->'tags') = 'array' THEN
            v_tags_json := p_payload->'tags';
        ELSE
            v_tags_json := '[]'::jsonb;
        END IF;

        IF v_qid IS NULL THEN
            INSERT INTO public.question_bank (
                school_id, teacher_id, created_by, subject_id, course_id, chapter_id, topic_id,
                academic_session, class_name, chapter, topic, question_code, title, question_text,
                question_type, options, correct_answer, difficulty, marks, negative_marks, partial_marks,
                evaluation_method, numeric_tolerance, numeric_unit, decimal_precision, case_sensitive,
                language_code, category_code, learning_outcome, visibility, explanation, model_answer,
                rubric, tags, attachments, child_questions, status
            )
            VALUES (
                p_school_id, p_actor_id, p_actor_id, v_subject_id, v_course_id, v_chapter_id, v_topic_id,
                COALESCE(v_session, '2026-27'), NULLIF(TRIM(p_payload->>'class_name'), ''),
                NULLIF(TRIM(p_payload->>'chapter'), ''), NULLIF(TRIM(p_payload->>'topic'), ''),
                COALESCE(NULLIF(TRIM(p_payload->>'question_code'), ''), 'QB-' || UPPER(LEFT(gen_random_uuid()::TEXT, 6))),
                NULLIF(TRIM(p_payload->>'title'), ''),
                TRIM(p_payload->>'question_text'),
                COALESCE(NULLIF(LOWER(TRIM(p_payload->>'question_type')), ''), 'mcq'),
                COALESCE(p_payload->'options', '[]'::jsonb),
                p_payload->>'correct_answer',
                COALESCE(NULLIF(LOWER(TRIM(p_payload->>'difficulty')), ''), 'medium'),
                GREATEST(1, COALESCE((p_payload->>'marks')::INT, 1)),
                COALESCE((p_payload->>'negative_marks')::NUMERIC, 0.0),
                COALESCE((p_payload->>'partial_marks')::NUMERIC, 0.0),
                COALESCE(NULLIF(LOWER(p_payload->>'evaluation_method'), ''), 'auto'),
                NULLIF(p_payload->>'numeric_tolerance', '')::NUMERIC,
                NULLIF(TRIM(p_payload->>'numeric_unit'), ''),
                NULLIF(p_payload->>'decimal_precision', '')::INT,
                COALESCE((p_payload->>'case_sensitive')::BOOLEAN, FALSE),
                COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), 'EN'),
                NULLIF(LOWER(TRIM(p_payload->>'category_code')), ''),
                NULLIF(TRIM(p_payload->>'learning_outcome'), ''),
                COALESCE(NULLIF(LOWER(p_payload->>'visibility'), ''), 'shared'),
                NULLIF(TRIM(p_payload->>'explanation'), ''),
                NULLIF(TRIM(p_payload->>'model_answer'), ''),
                COALESCE(p_payload->'rubric', '{}'::jsonb),
                v_tags_json,
                COALESCE(p_payload->'attachments', '[]'::jsonb),
                COALESCE(p_payload->'child_questions', '[]'::jsonb),
                COALESCE(v_status, 'approved')
            )
            RETURNING id INTO v_new_id;

            INSERT INTO public.question_bank_history (question_id, school_id, action, comments, performed_by)
            VALUES (v_new_id, p_school_id, 'created', 'Created from LMS Studio Question Bank', p_actor_id);

            RETURN jsonb_build_object('success', TRUE, 'question_id', v_new_id, 'version_number', 1);
        ELSE
            SELECT * INTO v_src FROM public.question_bank WHERE id = v_qid AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
            IF v_src.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Question not found'; END IF;

            -- Protect historical examination attempts by snapshotting previous version cleanly!
            SELECT EXISTS(
                SELECT 1 FROM public.exam_questions eq
                JOIN public.exam_submissions es ON es.exam_id = eq.exam_id
                WHERE eq.question_bank_id = v_qid
            ) INTO v_has_attempts;

            v_ver := COALESCE(v_src.version_number, 1) + 1;
            INSERT INTO public.question_bank_versions (question_id, school_id, version_number, snapshot, changed_by, change_summary)
            VALUES (
                v_qid, p_school_id, COALESCE(v_src.version_number, 1),
                to_jsonb(v_src), p_actor_id,
                CASE WHEN v_has_attempts THEN 'Preserved historical attempt snapshot before edit' ELSE 'Edited in LMS Question Bank' END
            );

            UPDATE public.question_bank
            SET subject_id = CASE WHEN p_payload ? 'subject_id' THEN v_subject_id ELSE subject_id END,
                course_id = CASE WHEN p_payload ? 'course_id' THEN v_course_id ELSE course_id END,
                chapter_id = CASE WHEN p_payload ? 'chapter_id' THEN v_chapter_id ELSE chapter_id END,
                topic_id = CASE WHEN p_payload ? 'topic_id' THEN v_topic_id ELSE topic_id END,
                academic_session = COALESCE(v_session, academic_session),
                chapter = CASE WHEN p_payload ? 'chapter' THEN NULLIF(TRIM(p_payload->>'chapter'), '') ELSE chapter END,
                topic = CASE WHEN p_payload ? 'topic' THEN NULLIF(TRIM(p_payload->>'topic'), '') ELSE topic END,
                title = CASE WHEN p_payload ? 'title' THEN NULLIF(TRIM(p_payload->>'title'), '') ELSE title END,
                question_text = TRIM(p_payload->>'question_text'),
                question_type = COALESCE(v_qtype, question_type),
                options = COALESCE(p_payload->'options', options),
                correct_answer = CASE WHEN p_payload ? 'correct_answer' THEN p_payload->>'correct_answer' ELSE correct_answer END,
                difficulty = COALESCE(v_diff, difficulty),
                marks = GREATEST(1, COALESCE((p_payload->>'marks')::INT, marks)),
                negative_marks = COALESCE((p_payload->>'negative_marks')::NUMERIC, negative_marks),
                partial_marks = COALESCE((p_payload->>'partial_marks')::NUMERIC, partial_marks),
                evaluation_method = COALESCE(NULLIF(LOWER(p_payload->>'evaluation_method'), ''), evaluation_method),
                numeric_tolerance = CASE WHEN p_payload ? 'numeric_tolerance' THEN NULLIF(p_payload->>'numeric_tolerance', '')::NUMERIC ELSE numeric_tolerance END,
                numeric_unit = CASE WHEN p_payload ? 'numeric_unit' THEN NULLIF(TRIM(p_payload->>'numeric_unit'), '') ELSE numeric_unit END,
                decimal_precision = CASE WHEN p_payload ? 'decimal_precision' THEN NULLIF(p_payload->>'decimal_precision', '')::INT ELSE decimal_precision END,
                case_sensitive = COALESCE((p_payload->>'case_sensitive')::BOOLEAN, case_sensitive),
                language_code = COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), language_code),
                category_code = CASE WHEN p_payload ? 'category_code' THEN v_cat ELSE category_code END,
                learning_outcome = CASE WHEN p_payload ? 'learning_outcome' THEN NULLIF(TRIM(p_payload->>'learning_outcome'), '') ELSE learning_outcome END,
                visibility = COALESCE(NULLIF(LOWER(p_payload->>'visibility'), ''), visibility),
                explanation = CASE WHEN p_payload ? 'explanation' THEN NULLIF(TRIM(p_payload->>'explanation'), '') ELSE explanation END,
                model_answer = CASE WHEN p_payload ? 'model_answer' THEN NULLIF(TRIM(p_payload->>'model_answer'), '') ELSE model_answer END,
                rubric = COALESCE(p_payload->'rubric', rubric),
                tags = COALESCE(p_payload->'tags', tags),
                attachments = COALESCE(p_payload->'attachments', attachments),
                child_questions = COALESCE(p_payload->'child_questions', child_questions),
                status = COALESCE(v_status, status),
                version_number = v_ver,
                updated_by = p_actor_id,
                updated_at = NOW()
            WHERE id = v_qid AND school_id = p_school_id;

            INSERT INTO public.question_bank_history (question_id, school_id, action, comments, performed_by)
            VALUES (v_qid, p_school_id, 'updated', 'Updated to v' || v_ver, p_actor_id);

            RETURN jsonb_build_object('success', TRUE, 'question_id', v_qid, 'version_number', v_ver, 'preserved_historical_attempts', v_has_attempts);
        END IF;

    ELSIF v_act = 'duplicate' THEN
        SELECT * INTO v_src FROM public.question_bank WHERE id = v_qid AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_src.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Question not found'; END IF;
        INSERT INTO public.question_bank (
            school_id, teacher_id, created_by, subject_id, course_id, chapter_id, topic_id,
            academic_session, class_name, chapter, topic, question_code, title, question_text,
            question_type, options, correct_answer, difficulty, marks, negative_marks, partial_marks,
            evaluation_method, numeric_tolerance, numeric_unit, decimal_precision, case_sensitive,
            language_code, category_code, learning_outcome, visibility, explanation, model_answer,
            rubric, tags, attachments, child_questions, status
        )
        VALUES (
            p_school_id, p_actor_id, p_actor_id, v_src.subject_id, v_src.course_id, v_src.chapter_id, v_src.topic_id,
            v_src.academic_session, v_src.class_name, v_src.chapter, v_src.topic,
            'QB-' || UPPER(LEFT(gen_random_uuid()::TEXT, 6)),
            COALESCE(v_src.title || ' (Copy)', NULL),
            v_src.question_text || ' (Copy)',
            v_src.question_type, v_src.options, v_src.correct_answer, v_src.difficulty, v_src.marks, v_src.negative_marks, v_src.partial_marks,
            v_src.evaluation_method, v_src.numeric_tolerance, v_src.numeric_unit, v_src.decimal_precision, v_src.case_sensitive,
            v_src.language_code, v_src.category_code, v_src.learning_outcome, v_src.visibility, v_src.explanation, v_src.model_answer,
            v_src.rubric, v_src.tags, v_src.attachments, v_src.child_questions, 'draft'
        )
        RETURNING id INTO v_new_id;
        RETURN jsonb_build_object('success', TRUE, 'question_id', v_new_id);

    ELSIF v_act = 'change_status' THEN
        UPDATE public.question_bank
        SET status = COALESCE(v_status, 'approved'),
            approved_by = CASE WHEN v_status = 'approved' THEN p_actor_id ELSE approved_by END,
            approved_at = CASE WHEN v_status = 'approved' THEN NOW() ELSE approved_at END,
            updated_by = p_actor_id, updated_at = NOW()
        WHERE id = v_qid AND school_id = p_school_id AND deleted_at IS NULL;
        INSERT INTO public.question_bank_history (question_id, school_id, action, comments, performed_by)
        VALUES (v_qid, p_school_id, 'status_change', 'Changed status to ' || COALESCE(v_status, 'approved'), p_actor_id);
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'delete' THEN
        SELECT COUNT(*)::INT INTO v_use_cnt FROM public.exam_questions eq WHERE eq.question_bank_id = v_qid;
        IF v_use_cnt > 0 THEN
            RAISE EXCEPTION 'PRECONDITION_FAILED: Question is used in % paper/quiz(zes). Archive it instead to protect historical assessments.', v_use_cnt;
        END IF;
        UPDATE public.question_bank SET deleted_at = NOW(), is_active = FALSE, updated_by = p_actor_id WHERE id = v_qid AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'usage_history' THEN
        SELECT COALESCE(jsonb_agg(row_obj ORDER BY row_obj->>'used_at' DESC), '[]'::jsonb)
        INTO v_items
        FROM (
            SELECT jsonb_build_object(
                'exam_id', e.id,
                'title', e.title,
                'assessment_type', LOWER(COALESCE(e.exam_type, 'paper')),
                'course_title', COALESCE(c.title, '-'),
                'subject_name', COALESCE(sub.name, e.subject_name, 'General'),
                'used_at', COALESCE(eq.created_at, e.created_at),
                'status', COALESCE(e.paper_status, e.status, 'Draft'),
                'attempt_count', (SELECT COUNT(*)::INT FROM public.exam_submissions es WHERE es.exam_id = e.id)
            ) AS row_obj
            FROM public.exam_questions eq
            JOIN public.exams e ON e.id = eq.exam_id
            LEFT JOIN public.courses c ON c.id = e.course_id
            LEFT JOIN public.subjects sub ON sub.id = e.subject_id
            WHERE eq.question_bank_id = v_qid AND e.school_id = p_school_id
        ) u;
        RETURN jsonb_build_object('usages', v_items);

    ELSIF v_act = 'version_history' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', v.id,
            'version_number', v.version_number,
            'change_summary', COALESCE(v.change_summary, ''),
            'changed_by', COALESCE(pr.full_name, 'Faculty'),
            'created_at', v.created_at,
            'question_text', COALESCE(v.snapshot->>'question_text', '')
        ) ORDER BY v.version_number DESC), '[]'::jsonb)
        INTO v_items
        FROM public.question_bank_versions v
        LEFT JOIN public.profiles pr ON pr.id = v.changed_by
        WHERE v.question_id = v_qid AND v.school_id = p_school_id;
        RETURN jsonb_build_object('versions', v_items);

    ELSIF v_act = 'bulk_action' THEN
        FOR v_qid_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'question_ids', '[]'::jsonb)) LOOP
            IF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'publish' THEN
                UPDATE public.question_bank SET status = 'approved', approved_by = p_actor_id, approved_at = NOW(), updated_at = NOW() WHERE id = v_qid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'review' THEN
                UPDATE public.question_bank SET status = 'under_review', updated_at = NOW() WHERE id = v_qid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'archive' THEN
                UPDATE public.question_bank SET status = 'archived', updated_at = NOW() WHERE id = v_qid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'restore' THEN
                UPDATE public.question_bank SET status = 'draft', updated_at = NOW() WHERE id = v_qid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'difficulty' AND v_diff IS NOT NULL THEN
                UPDATE public.question_bank SET difficulty = v_diff, updated_at = NOW() WHERE id = v_qid_text::UUID AND school_id = p_school_id;
            END IF;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported question bank op %', v_act;
END;
$$;


-- ============================================================================
-- 7. ENTERPRISE PAPER / QUIZ BUILDER & TEMPLATE LIBRARY STORED PROCEDURE
--    Reuses public.exams, exam_sections, exam_questions, exam_paper_blueprints
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_lms_studio_paper_builder_ops(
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
    v_act TEXT := LOWER(COALESCE(p_action, 'overview'));
    v_exam_id UUID := NULLIF(p_payload->>'exam_id', '')::UUID;
    v_tpl_id UUID := NULLIF(p_payload->>'template_id', '')::UUID;
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_chapter_id UUID := NULLIF(p_payload->>'chapter_id', '')::UUID;
    v_topic_id UUID := NULLIF(p_payload->>'topic_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_created_by UUID := NULLIF(p_payload->>'created_by', '')::UUID;
    v_tab TEXT := LOWER(COALESCE(p_payload->>'tab', 'all'));
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_assess_type TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'assessment_type', ''))), '');
    v_diff TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'difficulty', ''))), '');
    v_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_sort TEXT := LOWER(COALESCE(p_payload->>'sort', 'recently_updated'));
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 15)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_kpis JSONB;
    v_items JSONB := '[]'::jsonb;
    v_total INT := 0;
    v_exam_row RECORD;
    v_sec RECORD;
    v_sec_json JSONB;
    v_q_json JSONB;
    v_sec_id UUID;
    v_qb RECORD;
    v_q_idx INT := 1;
    v_sec_idx INT := 1;
    v_calc_marks NUMERIC := 0;
    v_ver INT := 1;
    v_new_id UUID;
    v_sub_cnt INT := 0;
    v_arr_ids UUID[];
    v_arr_st UUID[];
    v_exclude_ids UUID[];
    v_pick_cnt INT;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'overview' THEN
        SELECT jsonb_build_object(
            'total_papers', COUNT(*) FILTER (WHERE NOT COALESCE(e.is_archived, FALSE)),
            'total_quizzes', COUNT(*) FILTER (WHERE NOT COALESCE(e.is_archived, FALSE) AND LOWER(COALESCE(e.exam_type, '')) IN ('quiz', 'online_quiz', 'lms_quiz')),
            'question_papers', COUNT(*) FILTER (WHERE NOT COALESCE(e.is_archived, FALSE) AND LOWER(COALESCE(e.exam_type, '')) NOT IN ('quiz', 'online_quiz', 'lms_quiz')),
            'published', COUNT(*) FILTER (WHERE NOT COALESCE(e.is_archived, FALSE) AND (COALESCE(e.is_published, FALSE) OR LOWER(COALESCE(e.paper_status, e.status, '')) = 'published')),
            'drafts', COUNT(*) FILTER (WHERE NOT COALESCE(e.is_archived, FALSE) AND NOT COALESCE(e.is_published, FALSE) AND LOWER(COALESCE(e.paper_status, e.status, 'draft')) IN ('draft', 'in review', 'in_review')),
            'scheduled', COUNT(*) FILTER (WHERE NOT COALESCE(e.is_archived, FALSE) AND LOWER(COALESCE(e.schedule_status, e.status, '')) = 'scheduled'),
            'archived', COUNT(*) FILTER (WHERE COALESCE(e.is_archived, FALSE) OR LOWER(COALESCE(e.paper_status, e.status, '')) = 'archived'),
            'total_attempts', COALESCE((SELECT COUNT(*)::INT FROM public.exam_submissions es JOIN public.exams ex ON ex.id = es.exam_id WHERE ex.school_id = p_school_id AND ex.deleted_at IS NULL), 0)
        )
        INTO v_kpis
        FROM public.exams e
        WHERE e.school_id = p_school_id AND e.deleted_at IS NULL;

        WITH filtered AS (
            SELECT
                e.*,
                COALESCE(sub.name, e.subject_name, 'General') AS resolved_subject_name,
                COALESCE(c.title, '') AS course_title,
                COALESCE(ch.title, '') AS module_title,
                COALESCE(pr.full_name, 'Faculty') AS creator_name,
                GREATEST(COALESCE(e.total_questions_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.exam_id = e.id)) AS live_q_count,
                (SELECT COUNT(*)::INT FROM public.exam_submissions es WHERE es.exam_id = e.id) AS attempt_count
            FROM public.exams e
            LEFT JOIN public.subjects sub ON sub.id = e.subject_id
            LEFT JOIN public.courses c ON c.id = e.course_id
            LEFT JOIN public.course_chapters ch ON ch.id = e.chapter_id
            LEFT JOIN public.profiles pr ON pr.id = COALESCE(e.created_by, e.teacher_id)
            WHERE e.school_id = p_school_id AND e.deleted_at IS NULL
              AND (
                  (v_tab = 'archived' AND (COALESCE(e.is_archived, FALSE) OR LOWER(COALESCE(e.paper_status, e.status, '')) = 'archived'))
                  OR (v_tab <> 'archived' AND NOT COALESCE(e.is_archived, FALSE) AND LOWER(COALESCE(e.paper_status, e.status, '')) <> 'archived')
              )
              AND (
                  v_tab IN ('all', 'archived')
                  OR (v_tab = 'quizzes' AND LOWER(COALESCE(e.exam_type, '')) IN ('quiz', 'online_quiz', 'lms_quiz'))
                  OR (v_tab = 'papers' AND LOWER(COALESCE(e.exam_type, '')) NOT IN ('quiz', 'online_quiz', 'lms_quiz'))
                  OR (v_tab = 'drafts' AND NOT COALESCE(e.is_published, FALSE) AND LOWER(COALESCE(e.paper_status, e.status, 'draft')) = 'draft')
                  OR (v_tab = 'published' AND (COALESCE(e.is_published, FALSE) OR LOWER(COALESCE(e.paper_status, e.status, '')) = 'published'))
                  OR (v_tab = 'scheduled' AND LOWER(COALESCE(e.schedule_status, e.status, '')) = 'scheduled')
              )
              AND (v_session IS NULL OR COALESCE(e.academic_session, '2026-27') = v_session)
              AND (v_course_id IS NULL OR e.course_id = v_course_id)
              AND (v_chapter_id IS NULL OR e.chapter_id = v_chapter_id)
              AND (v_subject_id IS NULL OR e.subject_id = v_subject_id)
              AND (v_assess_type IS NULL OR LOWER(COALESCE(e.exam_type, '')) = v_assess_type OR LOWER(COALESCE(e.paper_type, '')) = v_assess_type)
              AND (v_diff IS NULL OR LOWER(COALESCE(e.difficulty_level, 'medium')) = v_diff)
              AND (v_status IS NULL OR LOWER(COALESCE(e.paper_status, e.status, 'draft')) = v_status)
              AND (v_created_by IS NULL OR COALESCE(e.created_by, e.teacher_id) = v_created_by)
              AND (
                  v_search IS NULL OR LOWER(
                      e.title || ' ' || COALESCE(e.description, '') || ' ' || COALESCE(sub.name, e.subject_name, '') || ' ' || COALESCE(c.title, '')
                  ) LIKE '%' || v_search || '%'
              )
        )
        SELECT
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg(to_jsonb(p_row))
                FROM (
                    SELECT
                        f.id, f.title, COALESCE(f.description, '') AS description,
                        LOWER(COALESCE(f.exam_type, 'paper')) AS exam_type,
                        CASE WHEN LOWER(COALESCE(f.exam_type, '')) IN ('quiz', 'online_quiz', 'lms_quiz') THEN 'Quiz' ELSE 'Paper' END AS kind_label,
                        COALESCE(f.paper_type, 'Unit Test') AS paper_type,
                        COALESCE(f.exam_category, 'Assessment') AS exam_category,
                        f.course_id, f.course_title, f.chapter_id, f.module_title, f.topic_id,
                        f.subject_id, f.resolved_subject_name AS subject_name,
                        COALESCE(f.academic_session, '2026-27') AS academic_session,
                        COALESCE(f.difficulty_level, 'medium') AS difficulty_level,
                        COALESCE(f.duration_minutes, 60) AS duration_minutes,
                        COALESCE(f.total_marks, 100) AS total_marks,
                        COALESCE(f.passing_marks, 40) AS passing_marks,
                        f.live_q_count AS question_count,
                        COALESCE(f.total_sections, 0) AS section_count,
                        f.creator_name AS created_by_name,
                        COALESCE(f.paper_status, INITCAP(COALESCE(f.status, 'draft'))) AS status_label,
                        LOWER(COALESCE(f.status, 'draft')) AS status,
                        COALESCE(f.is_published, FALSE) AS is_published,
                        COALESCE(f.is_archived, FALSE) AS is_archived,
                        f.start_time, f.end_time, f.exam_date,
                        f.attempt_count,
                        COALESCE(f.xp_reward, 0) AS xp_reward,
                        COALESCE(f.updated_at, f.created_at) AS updated_at,
                        f.created_at
                    FROM filtered f
                    ORDER BY
                        CASE WHEN v_sort = 'most_attempts' THEN f.attempt_count END DESC,
                        CASE WHEN v_sort = 'total_marks' THEN COALESCE(f.total_marks, 0) END DESC,
                        COALESCE(f.updated_at, f.created_at) DESC
                    LIMIT v_page_size OFFSET v_offset
                ) p_row
            ), '[]'::jsonb)
        INTO v_total, v_items;

        RETURN jsonb_build_object('kpis', v_kpis, 'items', v_items, 'total', v_total, 'page', v_page, 'page_size', v_page_size);

    ELSIF v_act = 'get_detail' THEN
        SELECT * INTO v_exam_row FROM public.exams WHERE id = v_exam_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_exam_row.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Paper/Quiz not found'; END IF;

        RETURN jsonb_build_object(
            'exam', to_jsonb(v_exam_row),
            'sections', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', s.id,
                    'name', s.name,
                    'section_code', s.section_code,
                    'instructions', COALESCE(s.instructions, ''),
                    'sequence_number', s.sequence_number,
                    'marks_per_question', s.marks_per_question,
                    'max_marks', s.max_marks,
                    'is_optional', s.is_optional,
                    'min_attempt', s.min_attempt,
                    'max_attempt', s.max_attempt
                ) ORDER BY s.sequence_number)
                FROM public.exam_sections s WHERE s.exam_id = v_exam_id
            ), '[]'::jsonb),
            'questions', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', eq.id,
                    'question_bank_id', eq.question_bank_id,
                    'section_id', eq.section_id,
                    'section_name', eq.section_name,
                    'question_text', eq.question_text,
                    'question_type', LOWER(COALESCE(eq.question_type, 'mcq')),
                    'options', COALESCE(eq.options, '[]'::jsonb),
                    'correct_answer', eq.correct_answer,
                    'marks', COALESCE(eq.marks, 1),
                    'negative_marks', COALESCE(eq.negative_marks, 0),
                    'order_number', eq.order_number,
                    'difficulty', COALESCE(eq.difficulty, 'Medium'),
                    'chapter', COALESCE(eq.chapter, ''),
                    'topic', COALESCE(eq.topic, ''),
                    'explanation', COALESCE(eq.explanation, ''),
                    'model_answer', COALESCE(eq.model_answer, ''),
                    'is_mandatory', COALESCE(eq.is_mandatory, TRUE)
                ) ORDER BY eq.order_number)
                FROM public.exam_questions eq WHERE eq.exam_id = v_exam_id
            ), '[]'::jsonb),
            'versions', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', pv.id, 'version_number', pv.version_number,
                    'paper_title', pv.paper_title, 'notes', COALESCE(pv.notes, ''), 'created_at', pv.created_at
                ) ORDER BY pv.version_number DESC)
                FROM public.exam_paper_versions pv WHERE pv.exam_id = v_exam_id
            ), '[]'::jsonb)
        );

    ELSIF v_act = 'auto_pick_questions' THEN
        v_pick_cnt := GREATEST(1, LEAST(50, COALESCE((p_payload->>'count')::INT, 5)));
        IF jsonb_typeof(p_payload->'exclude_ids') = 'array' THEN
            SELECT COALESCE(array_agg(x::UUID), '{}'::uuid[]) INTO v_exclude_ids FROM jsonb_array_elements_text(p_payload->'exclude_ids') x;
        ELSE
            v_exclude_ids := '{}'::uuid[];
        END IF;

        SELECT COALESCE(jsonb_agg(to_jsonb(r_q)), '[]'::jsonb) INTO v_items
        FROM (
            SELECT
                qb.id AS question_bank_id, qb.question_text, LOWER(COALESCE(qb.question_type, 'mcq')) AS question_type,
                COALESCE(qb.options, '[]'::jsonb) AS options, qb.correct_answer,
                COALESCE(qb.marks, 1) AS marks, COALESCE(qb.negative_marks, 0) AS negative_marks,
                COALESCE(qb.difficulty, 'Medium') AS difficulty, COALESCE(qb.chapter, '') AS chapter,
                COALESCE(qb.topic, '') AS topic, COALESCE(qb.explanation, '') AS explanation
            FROM public.question_bank qb
            WHERE qb.school_id = p_school_id AND qb.deleted_at IS NULL
              AND LOWER(COALESCE(qb.status, 'approved')) IN ('approved', 'active', 'published')
              AND NOT (qb.id = ANY(v_exclude_ids))
              AND (v_subject_id IS NULL OR qb.subject_id = v_subject_id)
              AND (v_course_id IS NULL OR qb.course_id = v_course_id)
              AND (v_diff IS NULL OR LOWER(COALESCE(qb.difficulty, '')) = v_diff)
              AND (v_qtype IS NULL OR LOWER(COALESCE(qb.question_type, '')) = v_qtype)
            ORDER BY RANDOM()
            LIMIT v_pick_cnt
        ) r_q;
        RETURN jsonb_build_object('questions', v_items);

    ELSIF v_act = 'save_full_assessment' THEN
        IF LENGTH(TRIM(COALESCE(p_payload->>'title', ''))) < 2 THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Assessment title is required';
        END IF;

        IF jsonb_typeof(p_payload->'target_section_ids') = 'array' THEN
            SELECT COALESCE(array_agg(x::UUID), '{}'::uuid[]) INTO v_arr_ids FROM jsonb_array_elements_text(p_payload->'target_section_ids') x WHERE x <> '';
        ELSE v_arr_ids := '{}'::uuid[];
        END IF;
        IF jsonb_typeof(p_payload->'target_student_ids') = 'array' THEN
            SELECT COALESCE(array_agg(x::UUID), '{}'::uuid[]) INTO v_arr_st FROM jsonb_array_elements_text(p_payload->'target_student_ids') x WHERE x <> '';
        ELSE v_arr_st := '{}'::uuid[];
        END IF;

        IF v_exam_id IS NULL THEN
            v_exam_id := gen_random_uuid();
            INSERT INTO public.exams (
                id, school_id, subject_id, subject_name, teacher_id, created_by, course_id, chapter_id, topic_id,
                title, description, academic_session, exam_type, exam_mode, exam_category, paper_type,
                paper_status, status, schedule_status, instructions, difficulty_level, language_code,
                duration_minutes, total_marks, passing_marks, max_attempts, negative_marking,
                shuffle_questions, shuffle_options, auto_submit_on_timer, allow_back_navigation,
                show_timer, save_answers_auto, show_correct_answers, show_explanations,
                result_visibility, late_access_allowed, timezone_name, start_time, end_time,
                target_classes, target_section_ids, target_student_ids, xp_reward, blueprint_rules,
                is_published, counts_toward_result
            )
            VALUES (
                v_exam_id, p_school_id, v_subject_id, NULLIF(TRIM(p_payload->>'subject_name'), ''),
                p_actor_id, p_actor_id, v_course_id, v_chapter_id, v_topic_id,
                TRIM(p_payload->>'title'),
                COALESCE(p_payload->>'description', ''),
                COALESCE(v_session, '2026-27'),
                COALESCE(NULLIF(LOWER(TRIM(p_payload->>'exam_type')), ''), 'quiz'),
                COALESCE(NULLIF(LOWER(TRIM(p_payload->>'exam_mode')), ''), 'online'),
                COALESCE(NULLIF(TRIM(p_payload->>'exam_category'), ''), 'LMS Assessment'),
                COALESCE(NULLIF(TRIM(p_payload->>'paper_type'), ''), 'Practice Quiz'),
                CASE WHEN COALESCE(p_payload->>'publish_mode', 'draft') = 'publish' THEN 'Published'
                     WHEN COALESCE(p_payload->>'publish_mode', 'draft') = 'schedule' THEN 'Scheduled'
                     ELSE 'Draft' END,
                CASE WHEN COALESCE(p_payload->>'publish_mode', 'draft') = 'publish' THEN 'ongoing'
                     WHEN COALESCE(p_payload->>'publish_mode', 'draft') = 'schedule' THEN 'scheduled'
                     ELSE 'draft' END,
                CASE WHEN COALESCE(p_payload->>'publish_mode', 'draft') = 'publish' THEN 'published'
                     WHEN COALESCE(p_payload->>'publish_mode', 'draft') = 'schedule' THEN 'scheduled'
                     ELSE 'draft' END,
                COALESCE(p_payload->>'instructions', ''),
                COALESCE(v_diff, 'medium'),
                COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), 'EN'),
                GREATEST(5, COALESCE((p_payload->>'duration_minutes')::INT, 30)),
                GREATEST(1, COALESCE((p_payload->>'total_marks')::INT, 20)),
                GREATEST(0, COALESCE((p_payload->>'passing_marks')::INT, 8)),
                GREATEST(1, COALESCE((p_payload->>'max_attempts')::INT, 1)),
                COALESCE((p_payload->>'negative_marking')::BOOLEAN, FALSE),
                COALESCE((p_payload->>'shuffle_questions')::BOOLEAN, FALSE),
                COALESCE((p_payload->>'shuffle_options')::BOOLEAN, FALSE),
                COALESCE((p_payload->>'auto_submit_on_timer')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'allow_back_navigation')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'show_timer')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'save_answers_auto')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'show_correct_answers')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'show_explanations')::BOOLEAN, TRUE),
                COALESCE(NULLIF(p_payload->>'result_visibility', ''), 'after_submit'),
                COALESCE((p_payload->>'late_access_allowed')::BOOLEAN, FALSE),
                COALESCE(NULLIF(p_payload->>'timezone_name', ''), 'Asia/Kolkata'),
                NULLIF(p_payload->>'start_time', '')::TIMESTAMPTZ,
                NULLIF(p_payload->>'end_time', '')::TIMESTAMPTZ,
                COALESCE(p_payload->'target_classes', '[]'::jsonb),
                v_arr_ids, v_arr_st,
                COALESCE((p_payload->>'xp_reward')::INT, 100),
                COALESCE(p_payload->'blueprint_rules', '{}'::jsonb),
                COALESCE(p_payload->>'publish_mode', 'draft') = 'publish',
                COALESCE((p_payload->>'counts_toward_result')::BOOLEAN, FALSE)
            );
        ELSE
            UPDATE public.exams
            SET subject_id = CASE WHEN p_payload ? 'subject_id' THEN v_subject_id ELSE subject_id END,
                subject_name = COALESCE(NULLIF(TRIM(p_payload->>'subject_name'), ''), subject_name),
                course_id = CASE WHEN p_payload ? 'course_id' THEN v_course_id ELSE course_id END,
                chapter_id = CASE WHEN p_payload ? 'chapter_id' THEN v_chapter_id ELSE chapter_id END,
                topic_id = CASE WHEN p_payload ? 'topic_id' THEN v_topic_id ELSE topic_id END,
                title = TRIM(p_payload->>'title'),
                description = COALESCE(p_payload->>'description', description),
                academic_session = COALESCE(v_session, academic_session),
                exam_type = COALESCE(NULLIF(LOWER(TRIM(p_payload->>'exam_type')), ''), exam_type),
                paper_type = COALESCE(NULLIF(TRIM(p_payload->>'paper_type'), ''), paper_type),
                instructions = COALESCE(p_payload->>'instructions', instructions),
                difficulty_level = COALESCE(v_diff, difficulty_level),
                language_code = COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), language_code),
                duration_minutes = GREATEST(5, COALESCE((p_payload->>'duration_minutes')::INT, duration_minutes)),
                passing_marks = GREATEST(0, COALESCE((p_payload->>'passing_marks')::INT, passing_marks)),
                max_attempts = GREATEST(1, COALESCE((p_payload->>'max_attempts')::INT, max_attempts)),
                negative_marking = COALESCE((p_payload->>'negative_marking')::BOOLEAN, negative_marking),
                shuffle_questions = COALESCE((p_payload->>'shuffle_questions')::BOOLEAN, shuffle_questions),
                shuffle_options = COALESCE((p_payload->>'shuffle_options')::BOOLEAN, shuffle_options),
                auto_submit_on_timer = COALESCE((p_payload->>'auto_submit_on_timer')::BOOLEAN, auto_submit_on_timer),
                allow_back_navigation = COALESCE((p_payload->>'allow_back_navigation')::BOOLEAN, allow_back_navigation),
                show_timer = COALESCE((p_payload->>'show_timer')::BOOLEAN, show_timer),
                save_answers_auto = COALESCE((p_payload->>'save_answers_auto')::BOOLEAN, save_answers_auto),
                show_correct_answers = COALESCE((p_payload->>'show_correct_answers')::BOOLEAN, show_correct_answers),
                show_explanations = COALESCE((p_payload->>'show_explanations')::BOOLEAN, show_explanations),
                result_visibility = COALESCE(NULLIF(p_payload->>'result_visibility', ''), result_visibility),
                late_access_allowed = COALESCE((p_payload->>'late_access_allowed')::BOOLEAN, late_access_allowed),
                start_time = CASE WHEN p_payload ? 'start_time' THEN NULLIF(p_payload->>'start_time', '')::TIMESTAMPTZ ELSE start_time END,
                end_time = CASE WHEN p_payload ? 'end_time' THEN NULLIF(p_payload->>'end_time', '')::TIMESTAMPTZ ELSE end_time END,
                target_classes = COALESCE(p_payload->'target_classes', target_classes),
                target_section_ids = CASE WHEN p_payload ? 'target_section_ids' THEN v_arr_ids ELSE target_section_ids END,
                target_student_ids = CASE WHEN p_payload ? 'target_student_ids' THEN v_arr_st ELSE target_student_ids END,
                xp_reward = COALESCE((p_payload->>'xp_reward')::INT, xp_reward),
                blueprint_rules = COALESCE(p_payload->'blueprint_rules', blueprint_rules),
                paper_status = CASE WHEN p_payload->>'publish_mode' = 'publish' THEN 'Published'
                                    WHEN p_payload->>'publish_mode' = 'schedule' THEN 'Scheduled'
                                    ELSE paper_status END,
                status = CASE WHEN p_payload->>'publish_mode' = 'publish' THEN 'ongoing'
                              WHEN p_payload->>'publish_mode' = 'schedule' THEN 'scheduled'
                              ELSE status END,
                is_published = CASE WHEN p_payload->>'publish_mode' = 'publish' THEN TRUE ELSE is_published END,
                updated_by = p_actor_id,
                updated_at = NOW()
            WHERE id = v_exam_id AND school_id = p_school_id AND deleted_at IS NULL;
        END IF;

        -- Sync Sections & Selected Question Bank Questions cleanly (zero duplicate QB records)
        IF jsonb_typeof(p_payload->'sections') = 'array' THEN
            DELETE FROM public.exam_questions WHERE exam_id = v_exam_id AND school_id = p_school_id;
            DELETE FROM public.exam_sections WHERE exam_id = v_exam_id AND school_id = p_school_id;

            v_sec_idx := 1;
            v_q_idx := 1;
            v_calc_marks := 0;

            FOR v_sec_json IN SELECT jsonb_array_elements(p_payload->'sections') LOOP
                v_sec_id := gen_random_uuid();
                INSERT INTO public.exam_sections (
                    id, school_id, exam_id, name, section_code, instructions,
                    sequence_number, marks_per_question, is_optional
                )
                VALUES (
                    v_sec_id, p_school_id, v_exam_id,
                    COALESCE(NULLIF(TRIM(v_sec_json->>'name'), ''), 'Section ' || CHR(64 + v_sec_idx)),
                    COALESCE(NULLIF(TRIM(v_sec_json->>'section_code'), ''), CHR(64 + v_sec_idx)),
                    COALESCE(v_sec_json->>'instructions', ''),
                    v_sec_idx,
                    COALESCE((v_sec_json->>'marks_per_question')::NUMERIC, 1.0),
                    COALESCE((v_sec_json->>'is_optional')::BOOLEAN, FALSE)
                );

                IF jsonb_typeof(v_sec_json->'questions') = 'array' THEN
                    FOR v_q_json IN SELECT jsonb_array_elements(v_sec_json->'questions') LOOP
                        SELECT * INTO v_qb FROM public.question_bank
                        WHERE id = NULLIF(v_q_json->>'question_bank_id', '')::UUID AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;

                        IF v_qb.id IS NOT NULL THEN
                            INSERT INTO public.exam_questions (
                                school_id, exam_id, section_id, section_name, question_bank_id,
                                question_text, question_type, options, correct_answer, marks, negative_marks,
                                order_number, difficulty, chapter, topic, explanation, model_answer, is_mandatory
                            )
                            VALUES (
                                p_school_id, v_exam_id, v_sec_id,
                                COALESCE(NULLIF(TRIM(v_sec_json->>'name'), ''), 'Section ' || CHR(64 + v_sec_idx)),
                                v_qb.id, v_qb.question_text, COALESCE(v_qb.question_type, 'mcq'),
                                COALESCE(v_qb.options, '[]'::jsonb), v_qb.correct_answer,
                                GREATEST(1, COALESCE((v_q_json->>'marks')::INT, COALESCE(v_qb.marks, 1))),
                                COALESCE((v_q_json->>'negative_marks')::NUMERIC, COALESCE(v_qb.negative_marks, 0)),
                                v_q_idx,
                                COALESCE(v_qb.difficulty, 'Medium'), v_qb.chapter, v_qb.topic,
                                v_qb.explanation, v_qb.model_answer,
                                COALESCE((v_q_json->>'is_mandatory')::BOOLEAN, TRUE)
                            );
                            UPDATE public.question_bank SET usage_count = GREATEST(COALESCE(usage_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.question_bank_id = v_qb.id))
                            WHERE id = v_qb.id;

                            INSERT INTO public.question_bank_usage (question_id, school_id, exam_id, paper_title, academic_session)
                            VALUES (v_qb.id, p_school_id, v_exam_id, TRIM(p_payload->>'title'), COALESCE(v_session, '2026-27'))
                            ON CONFLICT DO NOTHING;

                            v_calc_marks := v_calc_marks + GREATEST(1, COALESCE((v_q_json->>'marks')::INT, COALESCE(v_qb.marks, 1)));
                            v_q_idx := v_q_idx + 1;
                        END IF;
                    END LOOP;
                END IF;

                UPDATE public.exam_sections s
                SET max_marks = COALESCE((SELECT SUM(eq.marks) FROM public.exam_questions eq WHERE eq.section_id = s.id), 0)
                WHERE s.id = v_sec_id;

                v_sec_idx := v_sec_idx + 1;
            END LOOP;

            UPDATE public.exams
            SET total_sections = GREATEST(0, v_sec_idx - 1),
                total_questions_count = GREATEST(0, v_q_idx - 1),
                total_marks = GREATEST(1, COALESCE(NULLIF(v_calc_marks::INT, 0), COALESCE((p_payload->>'total_marks')::INT, total_marks)))
            WHERE id = v_exam_id;
        END IF;

        IF v_topic_id IS NOT NULL THEN
            UPDATE public.course_topics
            SET exam_id = v_exam_id, lesson_type = 'quiz', updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_topic_id AND school_id = p_school_id;
        END IF;

        -- Snapshot paper version cleanly
        SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_ver FROM public.exam_paper_versions WHERE exam_id = v_exam_id;
        INSERT INTO public.exam_paper_versions (exam_id, school_id, version_number, paper_title, snapshot, saved_by, notes)
        VALUES (v_exam_id, p_school_id, v_ver, TRIM(p_payload->>'title'), p_payload, p_actor_id, 'Saved in LMS Paper / Quiz Builder');

        RETURN jsonb_build_object('success', TRUE, 'exam_id', v_exam_id, 'total_questions', GREATEST(0, v_q_idx - 1), 'total_marks', v_calc_marks);

    ELSIF v_act IN ('publish', 'schedule', 'unpublish', 'archive', 'restore') THEN
        UPDATE public.exams
        SET is_published = CASE WHEN v_act IN ('publish', 'schedule') THEN TRUE WHEN v_act IN ('unpublish', 'archive') THEN FALSE ELSE is_published END,
            is_archived = CASE WHEN v_act = 'archive' THEN TRUE WHEN v_act = 'restore' THEN FALSE ELSE is_archived END,
            archived_at = CASE WHEN v_act = 'archive' THEN NOW() WHEN v_act = 'restore' THEN NULL ELSE archived_at END,
            paper_status = CASE v_act WHEN 'publish' THEN 'Published' WHEN 'schedule' THEN 'Scheduled' WHEN 'archive' THEN 'Archived' ELSE 'Draft' END,
            status = CASE v_act WHEN 'publish' THEN 'ongoing' WHEN 'schedule' THEN 'scheduled' WHEN 'archive' THEN 'archived' ELSE 'draft' END,
            schedule_status = CASE v_act WHEN 'publish' THEN 'published' WHEN 'schedule' THEN 'scheduled' WHEN 'archive' THEN 'archived' ELSE 'draft' END,
            start_time = CASE WHEN v_act = 'schedule' AND p_payload ? 'start_time' THEN NULLIF(p_payload->>'start_time', '')::TIMESTAMPTZ ELSE start_time END,
            end_time = CASE WHEN v_act = 'schedule' AND p_payload ? 'end_time' THEN NULLIF(p_payload->>'end_time', '')::TIMESTAMPTZ ELSE end_time END,
            updated_by = p_actor_id, updated_at = NOW()
        WHERE id = v_exam_id AND school_id = p_school_id AND deleted_at IS NULL;
        IF NOT FOUND THEN RAISE EXCEPTION 'NOT_FOUND: Assessment not found'; END IF;
        RETURN jsonb_build_object('success', TRUE, 'status', v_act);

    ELSIF v_act = 'duplicate' THEN
        SELECT * INTO v_exam_row FROM public.exams WHERE id = v_exam_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_exam_row.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Assessment not found'; END IF;
        v_new_id := gen_random_uuid();
        INSERT INTO public.exams (
            id, school_id, subject_id, subject_name, teacher_id, created_by, course_id, chapter_id,
            title, description, academic_session, exam_type, exam_mode, exam_category, paper_type,
            paper_status, status, schedule_status, instructions, difficulty_level, language_code,
            duration_minutes, total_marks, passing_marks, max_attempts, negative_marking,
            shuffle_questions, shuffle_options, auto_submit_on_timer, total_sections, total_questions_count,
            is_published
        )
        VALUES (
            v_new_id, p_school_id, v_exam_row.subject_id, v_exam_row.subject_name, p_actor_id, p_actor_id,
            v_exam_row.course_id, v_exam_row.chapter_id, v_exam_row.title || ' (Copy)', v_exam_row.description,
            v_exam_row.academic_session, v_exam_row.exam_type, v_exam_row.exam_mode, v_exam_row.exam_category, v_exam_row.paper_type,
            'Draft', 'draft', 'draft', v_exam_row.instructions, v_exam_row.difficulty_level, v_exam_row.language_code,
            v_exam_row.duration_minutes, v_exam_row.total_marks, v_exam_row.passing_marks, v_exam_row.max_attempts,
            v_exam_row.negative_marking, v_exam_row.shuffle_questions, v_exam_row.shuffle_options, v_exam_row.auto_submit_on_timer,
            v_exam_row.total_sections, v_exam_row.total_questions_count, FALSE
        );
        INSERT INTO public.exam_questions (
            school_id, exam_id, section_name, question_bank_id, question_text, question_type,
            options, correct_answer, marks, negative_marks, order_number, difficulty, chapter, topic, explanation, model_answer
        )
        SELECT p_school_id, v_new_id, section_name, question_bank_id, question_text, question_type,
               options, correct_answer, marks, negative_marks, order_number, difficulty, chapter, topic, explanation, model_answer
        FROM public.exam_questions WHERE exam_id = v_exam_id;
        RETURN jsonb_build_object('success', TRUE, 'exam_id', v_new_id);

    ELSIF v_act = 'delete' THEN
        SELECT COUNT(*)::INT INTO v_sub_cnt FROM public.exam_submissions WHERE exam_id = v_exam_id;
        IF v_sub_cnt > 0 THEN
            RAISE EXCEPTION 'PRECONDITION_FAILED: Assessment has % student submission(s). Archive instead.', v_sub_cnt;
        END IF;
        UPDATE public.exams SET deleted_at = NOW(), is_published = FALSE, updated_by = p_actor_id WHERE id = v_exam_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    -- Template Library (reuses public.exam_paper_blueprints)
    ELSIF v_act = 'list_templates' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', bp.id,
            'title', bp.title,
            'template_kind', COALESCE(bp.template_kind, 'paper'),
            'description', COALESCE(bp.description, ''),
            'class_name', COALESCE(bp.class_name, 'All Classes'),
            'subject_name', COALESCE(bp.subject_name, 'All Subjects'),
            'difficulty_level', COALESCE(bp.difficulty_level, 'medium'),
            'total_marks', bp.total_marks,
            'duration_minutes', bp.duration_minutes,
            'sections_config', COALESCE(bp.sections_config, bp.distribution, '[]'::jsonb),
            'settings_config', COALESCE(bp.settings_config, '{}'::jsonb),
            'usage_count', COALESCE(bp.usage_count, 0),
            'created_at', bp.created_at
        ) ORDER BY bp.created_at DESC), '[]'::jsonb)
        INTO v_items
        FROM public.exam_paper_blueprints bp
        WHERE bp.school_id = p_school_id AND bp.deleted_at IS NULL;
        RETURN jsonb_build_object('templates', v_items);

    ELSIF v_act = 'save_template' THEN
        INSERT INTO public.exam_paper_blueprints (
            school_id, title, template_kind, description, class_name, subject_name,
            difficulty_level, total_marks, duration_minutes, sections_config, distribution, settings_config, created_by
        )
        VALUES (
            p_school_id,
            COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), 'Untitled Template'),
            COALESCE(NULLIF(LOWER(p_payload->>'template_kind'), ''), 'paper'),
            NULLIF(TRIM(p_payload->>'description'), ''),
            NULLIF(TRIM(p_payload->>'class_name'), ''),
            NULLIF(TRIM(p_payload->>'subject_name'), ''),
            COALESCE(v_diff, 'medium'),
            GREATEST(1, COALESCE((p_payload->>'total_marks')::NUMERIC, 50)),
            GREATEST(5, COALESCE((p_payload->>'duration_minutes')::INT, 60)),
            COALESCE(p_payload->'sections_config', '[]'::jsonb),
            COALESCE(p_payload->'sections_config', '[]'::jsonb),
            COALESCE(p_payload->'settings_config', '{}'::jsonb),
            p_actor_id
        )
        RETURNING id INTO v_new_id;
        RETURN jsonb_build_object('success', TRUE, 'template_id', v_new_id);

    ELSIF v_act = 'duplicate_template' THEN
        INSERT INTO public.exam_paper_blueprints (
            school_id, title, template_kind, description, class_name, subject_name,
            difficulty_level, total_marks, duration_minutes, sections_config, distribution, settings_config, created_by
        )
        SELECT school_id, title || ' (Copy)', template_kind, description, class_name, subject_name,
               difficulty_level, total_marks, duration_minutes, sections_config, distribution, settings_config, p_actor_id
        FROM public.exam_paper_blueprints WHERE id = v_tpl_id AND school_id = p_school_id AND deleted_at IS NULL
        RETURNING id INTO v_new_id;
        RETURN jsonb_build_object('success', TRUE, 'template_id', v_new_id);

    ELSIF v_act = 'delete_template' THEN
        UPDATE public.exam_paper_blueprints SET deleted_at = NOW() WHERE id = v_tpl_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported paper builder op %', v_act;
END;
$$;
