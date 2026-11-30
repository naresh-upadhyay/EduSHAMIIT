-- ============================================================================
-- Migration 625: Enterprise LMS Studio Schema Extensions & Lookup Integration
-- Zero duplicate lookup tables: seeds new Studio lookup keys cleanly into
-- public.lookup_keys / public.lookup_values and reuses public.enterprise_audit_logs,
-- public.xp_rules, public.achievements, public.question_bank, public.exams.
-- ============================================================================

-- 1. Extend public.courses with complete Studio authoring, versioning & settings metadata
ALTER TABLE public.courses
    ADD COLUMN IF NOT EXISTS short_description TEXT,
    ADD COLUMN IF NOT EXISTS banner_url TEXT,
    ADD COLUMN IF NOT EXISTS department_code TEXT,
    ADD COLUMN IF NOT EXISTS extra_instructor_ids UUID[] DEFAULT '{}'::uuid[],
    ADD COLUMN IF NOT EXISTS applicable_class_ids UUID[] DEFAULT '{}'::uuid[],
    ADD COLUMN IF NOT EXISTS applicable_section_ids UUID[] DEFAULT '{}'::uuid[],
    ADD COLUMN IF NOT EXISTS allow_discussions BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS allow_qa BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS allow_bookmarks BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS allow_notes BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS allow_downloads BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS enable_certificates BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS enable_feedback BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS enable_ratings BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS enable_announcements BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS enrollment_start_date TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS enrollment_end_date TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS auto_enroll_rule JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS scheduled_publish_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS published_version_number INTEGER NOT NULL DEFAULT 1,
    ADD COLUMN IF NOT EXISTS current_version_number INTEGER NOT NULL DEFAULT 1,
    ADD COLUMN IF NOT EXISTS approval_notes TEXT,
    ADD COLUMN IF NOT EXISTS approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS published_at TIMESTAMPTZ;

-- Expand courses.publication_status check constraint to support full workflow states
DO $$
DECLARE
    c RECORD;
BEGIN
    FOR c IN
        SELECT conname FROM pg_constraint
        WHERE conrelid = 'public.courses'::regclass AND contype = 'c' AND pg_get_constraintdef(oid) ILIKE '%publication_status%'
    LOOP
        EXECUTE format('ALTER TABLE public.courses DROP CONSTRAINT IF EXISTS %I;', c.conname);
    END LOOP;
END $$;

ALTER TABLE public.courses
    ADD CONSTRAINT chk_courses_publication_status
    CHECK (LOWER(COALESCE(publication_status, 'published')) IN (
        'draft', 'pending_approval', 'in_review', 'changes_requested', 'approved', 'scheduled', 'published', 'unpublished', 'archived'
    ));

-- 2. Extend public.course_chapters (Modules)
ALTER TABLE public.course_chapters
    ADD COLUMN IF NOT EXISTS module_code TEXT,
    ADD COLUMN IF NOT EXISTS thumbnail_url TEXT,
    ADD COLUMN IF NOT EXISTS learning_objectives JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'active',
    ADD COLUMN IF NOT EXISTS visibility TEXT DEFAULT 'VISIBLE',
    ADD COLUMN IF NOT EXISTS is_prerequisite BOOLEAN DEFAULT FALSE;

-- 3. Extend public.course_topics (Lessons) for all 7 content editors & settings
ALTER TABLE public.course_topics
    ADD COLUMN IF NOT EXISTS lesson_code TEXT,
    ADD COLUMN IF NOT EXISTS language_code TEXT DEFAULT 'EN',
    ADD COLUMN IF NOT EXISTS difficulty_level TEXT DEFAULT 'basic',
    ADD COLUMN IF NOT EXISTS instructor_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS allow_comments BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS allow_notes BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS allow_bookmarks BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS allow_downloads BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS is_free_preview BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS award_xp BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS track_completion BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS is_active BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS video_settings JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS pdf_settings JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS quiz_settings JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS estimated_reading_seconds INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS word_count INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS document_id UUID REFERENCES public.user_documents(id) ON DELETE SET NULL;

-- 4. Allow 'suspended' status on public.lms_course_enrollments
DO $$
DECLARE
    c RECORD;
BEGIN
    FOR c IN
        SELECT conname FROM pg_constraint
        WHERE conrelid = 'public.lms_course_enrollments'::regclass AND contype = 'c' AND pg_get_constraintdef(oid) ILIKE '%status%'
    LOOP
        EXECUTE format('ALTER TABLE public.lms_course_enrollments DROP CONSTRAINT IF EXISTS %I;', c.conname);
    END LOOP;
END $$;

ALTER TABLE public.lms_course_enrollments
    ADD CONSTRAINT chk_lms_enrollments_status
    CHECK (LOWER(status) IN ('active', 'completed', 'dropped', 'suspended', 'archived'));

-- 5. Course Versioning & Immutable Snapshot Table (preserves live published copy & student progress)
CREATE TABLE IF NOT EXISTS public.lms_course_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
    version_number INTEGER NOT NULL DEFAULT 1,
    publication_status TEXT NOT NULL DEFAULT 'draft',
    snapshot_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    change_summary TEXT,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    published_at TIMESTAMPTZ,
    UNIQUE (course_id, version_number)
);

CREATE INDEX IF NOT EXISTS idx_lms_course_versions_lookup
    ON public.lms_course_versions (school_id, course_id, version_number DESC);

-- 6. Institution LMS Studio Settings Table (persisted school configuration)
CREATE TABLE IF NOT EXISTS public.lms_studio_settings (
    school_id UUID PRIMARY KEY REFERENCES public.schools(id) ON DELETE CASCADE,
    general_settings JSONB NOT NULL DEFAULT '{"lms_enabled": true, "default_visibility": "PUBLIC", "default_language": "EN", "auto_enroll_by_class": true}'::jsonb,
    course_settings JSONB NOT NULL DEFAULT '{"require_approval_for_publish": false, "allow_course_duplication": true, "min_lessons_to_publish": 1}'::jsonb,
    lesson_settings JSONB NOT NULL DEFAULT '{"allowed_types": ["video","text","pdf","audio","presentation","interactive","quiz"], "default_video_completion_pct": 90, "default_text_completion_pct": 90, "default_pdf_completion_pct": 90}'::jsonb,
    resource_settings JSONB NOT NULL DEFAULT '{"max_upload_mb": 50, "allow_student_downloads": true, "allowed_formats": ["PDF","DOCX","PPTX","MP4","MP3","PNG","JPG","ZIP"]}'::jsonb,
    assignment_settings JSONB NOT NULL DEFAULT '{"allow_late_submissions": true, "allow_resubmission": true, "default_max_marks": 25}'::jsonb,
    quiz_settings JSONB NOT NULL DEFAULT '{"use_question_bank": true, "use_paper_builder": true, "default_passing_pct": 40, "default_max_attempts": 3}'::jsonb,
    xp_settings JSONB NOT NULL DEFAULT '{"xp_enabled": true, "prevent_duplicate_rewards": true, "require_server_validation": true}'::jsonb,
    notification_settings JSONB NOT NULL DEFAULT '{"on_course_publish": true, "on_assignment": true, "on_qa_question": true, "on_completion": true}'::jsonb,
    access_settings JSONB NOT NULL DEFAULT '{"teachers_can_publish_directly": true, "reviewers_can_approve": true, "students_can_discuss": true}'::jsonb,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Initialize default Studio settings for all existing schools
INSERT INTO public.lms_studio_settings (school_id)
SELECT id FROM public.schools
ON CONFLICT (school_id) DO NOTHING;

-- Attach auto_set_updated_at trigger if available
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_proc WHERE proname = 'auto_set_updated_at') THEN
        DROP TRIGGER IF EXISTS trg_lms_studio_settings_updated_at ON public.lms_studio_settings;
        CREATE TRIGGER trg_lms_studio_settings_updated_at
            BEFORE UPDATE ON public.lms_studio_settings
            FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();
    END IF;
END $$;

-- 7. Seed Studio Lookup Keys into existing public.lookup_keys / lookup_values
DO $$
DECLARE
    v_school RECORD;
    v_key_id UUID;
    v_item RECORD;
BEGIN
    FOR v_school IN SELECT id FROM public.schools LOOP
        -- LMS_COMPLETION_CRITERIA
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'LMS_COMPLETION_CRITERIA' LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
            VALUES (v_school.id, 'LMS Completion Criteria', 'LMS_COMPLETION_CRITERIA', 'Standard server-validated lesson completion rules', 'SYSTEM', 'verified_outlined', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        FOR v_item IN SELECT * FROM (VALUES
            ('WATCH_90', 'Watch at least 90% of the video', 1),
            ('READ_90', 'Read at least 90% of the content', 2),
            ('VIEW_PDF_90', 'View at least 90% of the PDF', 3),
            ('LISTEN_90', 'Listen to at least 90% of the audio', 4),
            ('VIEW_ALL_SLIDES', 'View all presentation slides', 5),
            ('COMPLETE_ACTIVITY_100', 'Complete the interactive activity (100%)', 6),
            ('PASS_QUIZ', 'Pass the linked assessment quiz', 7)
        ) AS t(code, name, ord) LOOP
            IF NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_item.code) THEN
                INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                VALUES (v_key_id, v_school.id, v_item.name, v_item.code, 'ACTIVE', v_item.ord);
            END IF;
        END LOOP;

        -- LMS_INTERACTIVE_CONTENT_TYPE
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'LMS_INTERACTIVE_CONTENT_TYPE' LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
            VALUES (v_school.id, 'LMS Interactive Content Type', 'LMS_INTERACTIVE_CONTENT_TYPE', 'Supported interactive formats & packages', 'SYSTEM', 'touch_app_outlined', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        FOR v_item IN SELECT * FROM (VALUES
            ('HTML5_CUSTOM', 'HTML5 Interactive (Custom)', 1),
            ('FLASHCARDS', 'Interactive Flashcards Deck', 2),
            ('HOTSPOTS', 'Clickable Image Hotspots', 3),
            ('DRAG_DROP', 'Drag & Drop Matching', 4),
            ('H5P_PACKAGE', 'H5P Interactive Package', 5),
            ('SCORM_12', 'SCORM 1.2 Package', 6),
            ('SCORM_2004', 'SCORM 2004 Package', 7),
            ('XAPI_TINCAN', 'xAPI (Tin Can) Activity', 8)
        ) AS t(code, name, ord) LOOP
            IF NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_item.code) THEN
                INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                VALUES (v_key_id, v_school.id, v_item.name, v_item.code, 'ACTIVE', v_item.ord);
            END IF;
        END LOOP;

        -- LMS_COURSE_VISIBILITY
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'LMS_COURSE_VISIBILITY' LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
            VALUES (v_school.id, 'LMS Course Visibility', 'LMS_COURSE_VISIBILITY', 'Course student visibility & enrolment scopes', 'SYSTEM', 'visibility_outlined', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        FOR v_item IN SELECT * FROM (VALUES
            ('PUBLIC', 'Public (All Eligible Students)', 1),
            ('CLASS_SECTION', 'Class & Section Specific', 2),
            ('ENROLLED_ONLY', 'Enrolled Students Only', 3),
            ('PRIVATE', 'Private / Staff Only', 4)
        ) AS t(code, name, ord) LOOP
            IF NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_item.code) THEN
                INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                VALUES (v_key_id, v_school.id, v_item.name, v_item.code, 'ACTIVE', v_item.ord);
            END IF;
        END LOOP;

        -- Extend LMS_COURSE_STATUS with additional Studio lifecycle statuses cleanly
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'LMS_COURSE_STATUS' LIMIT 1;
        IF v_key_id IS NOT NULL THEN
            FOR v_item IN SELECT * FROM (VALUES
                ('changes_requested', 'Changes Requested', 7),
                ('scheduled', 'Scheduled', 8)
            ) AS t(code, name, ord) LOOP
                IF NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_item.code) THEN
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    VALUES (v_key_id, v_school.id, v_item.name, v_item.code, 'ACTIVE', v_item.ord);
                END IF;
            END LOOP;
        END IF;
    END LOOP;
END $$;

-- Update registered LMS module screens list in public.modules
UPDATE public.modules
SET screens = '["LmsHomeScreen", "LmsCourseDetailScreen", "LmsTeacherStudioScreen", "LmsCourseEditorScreen"]'::jsonb,
    updated_at = NOW()
WHERE id = 'lms';
