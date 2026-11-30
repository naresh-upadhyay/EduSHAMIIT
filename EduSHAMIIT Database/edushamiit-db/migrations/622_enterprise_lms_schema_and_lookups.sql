-- ============================================================================
-- Migration 622: Enterprise LMS Schema Extensions, Transactional Tables & Lookups
-- Reuses existing EduSHAMIIT master tables (courses, course_chapters,
-- course_topics, student_topic_progress, study_materials, exams, exam_questions,
-- student_learning_bookmarks, student_learning_notes, xp_rules, achievements,
-- lookup_keys, lookup_values, academic_classes, academic_sections, subjects).
-- ZERO duplicate lookup or master tables are created.
-- ============================================================================

-- 1. Extend existing `courses` table with enterprise LMS metadata & scope
ALTER TABLE public.courses
    ADD COLUMN IF NOT EXISTS course_code TEXT,
    ADD COLUMN IF NOT EXISTS academic_subject_id UUID REFERENCES public.academic_subjects(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS class_id UUID REFERENCES public.academic_classes(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS section_id UUID REFERENCES public.academic_sections(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS academic_session TEXT DEFAULT '2026-27',
    ADD COLUMN IF NOT EXISTS learning_mode TEXT DEFAULT 'general' CHECK (learning_mode IN ('general', 'subject', 'class_section')),
    ADD COLUMN IF NOT EXISTS category_code TEXT DEFAULT 'GENERAL',
    ADD COLUMN IF NOT EXISTS difficulty_level TEXT DEFAULT 'basic' CHECK (LOWER(difficulty_level) IN ('basic', 'medium', 'hard', 'advance', 'beginner', 'intermediate', 'advanced', 'expert')),
    ADD COLUMN IF NOT EXISTS language_code TEXT DEFAULT 'EN',
    ADD COLUMN IF NOT EXISTS visibility TEXT DEFAULT 'PUBLIC',
    ADD COLUMN IF NOT EXISTS publication_status TEXT DEFAULT 'published' CHECK (LOWER(publication_status) IN ('draft', 'pending_approval', 'approved', 'published', 'unpublished', 'archived')),
    ADD COLUMN IF NOT EXISTS is_featured BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS estimated_duration_minutes INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS xp_reward INTEGER DEFAULT 250,
    ADD COLUMN IF NOT EXISTS rating_avg NUMERIC(3,2) DEFAULT 4.80,
    ADD COLUMN IF NOT EXISTS rating_count INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS enrollment_count INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS learning_objectives JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS prerequisites JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS completion_criteria JSONB DEFAULT '{"min_completion_pct": 100, "require_quizzes": true, "sequential_unlock": false}'::jsonb,
    ADD COLUMN IF NOT EXISTS tags TEXT[] DEFAULT '{}'::text[],
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS deleted_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL;

-- 2. Extend existing `course_chapters` (Modules / Chapters)
ALTER TABLE public.course_chapters
    ADD COLUMN IF NOT EXISTS is_locked BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS unlock_after_chapter_id UUID REFERENCES public.course_chapters(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS xp_reward INTEGER DEFAULT 100,
    ADD COLUMN IF NOT EXISTS estimated_duration_minutes INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS is_published BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- 3. Extend existing `course_topics` (Rich Lessons: video/text/pdf/audio/presentation/image/interactive/quiz/assignment)
ALTER TABLE public.course_topics
    ADD COLUMN IF NOT EXISTS course_id UUID REFERENCES public.courses(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS lesson_type TEXT DEFAULT 'text' CHECK (LOWER(lesson_type) IN ('video', 'text', 'pdf', 'audio', 'presentation', 'image', 'interactive', 'quiz', 'assignment')),
    ADD COLUMN IF NOT EXISTS summary TEXT,
    ADD COLUMN IF NOT EXISTS rich_content_json JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS media_url TEXT,
    ADD COLUMN IF NOT EXISTS media_duration_seconds INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS thumbnail_url TEXT,
    ADD COLUMN IF NOT EXISTS captions_url TEXT,
    ADD COLUMN IF NOT EXISTS captions_json JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS slides_json JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS images_json JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS interactive_config JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS exam_id UUID REFERENCES public.exams(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS homework_id UUID REFERENCES public.homework(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS xp_reward INTEGER DEFAULT 50,
    ADD COLUMN IF NOT EXISTS completion_criteria JSONB DEFAULT '{"min_watch_pct": 80, "min_scroll_pct": 65, "min_reading_seconds": 0, "require_quiz_pass": false}'::jsonb,
    ADD COLUMN IF NOT EXISTS is_mandatory BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS is_locked_by_default BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS unlock_after_topic_id UUID REFERENCES public.course_topics(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS learning_outcomes JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS key_takeaways JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS diagram_url TEXT,
    ADD COLUMN IF NOT EXISTS diagram_caption TEXT,
    ADD COLUMN IF NOT EXISTS is_published BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Backfill course_id onto any existing course_topics from course_chapters
UPDATE public.course_topics ct
SET course_id = ch.course_id
FROM public.course_chapters ch
WHERE ct.chapter_id = ch.id AND ct.course_id IS NULL;

-- 4. Extend existing `student_topic_progress` for granular position, reading & verified completion
ALTER TABLE public.student_topic_progress
    ADD COLUMN IF NOT EXISTS course_id UUID REFERENCES public.courses(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS progress_pct NUMERIC(5,2) DEFAULT 0,
    ADD COLUMN IF NOT EXISTS last_position_seconds INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS last_page INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS last_slide INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS time_spent_seconds INTEGER DEFAULT 0,
    ADD COLUMN IF NOT EXISTS scroll_pct NUMERIC(5,2) DEFAULT 0,
    ADD COLUMN IF NOT EXISTS completed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS last_accessed_at TIMESTAMPTZ DEFAULT NOW(),
    ADD COLUMN IF NOT EXISTS completion_verified BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS xp_awarded BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS xp_amount_awarded INTEGER DEFAULT 0;

-- 5. Extend existing `student_learning_notes` for course, lesson, highlight & video timestamp anchoring
ALTER TABLE public.student_learning_notes
    ADD COLUMN IF NOT EXISTS course_id UUID REFERENCES public.courses(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS topic_id UUID REFERENCES public.course_topics(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS section_anchor TEXT,
    ADD COLUMN IF NOT EXISTS highlight_text TEXT,
    ADD COLUMN IF NOT EXISTS highlight_color TEXT DEFAULT '#FEF08A',
    ADD COLUMN IF NOT EXISTS video_timestamp_sec INTEGER,
    ADD COLUMN IF NOT EXISTS is_pinned BOOLEAN DEFAULT FALSE;

-- 6. New minimal transactional table: `lms_course_enrollments`
CREATE TABLE IF NOT EXISTS public.lms_course_enrollments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    academic_session TEXT DEFAULT '2026-27',
    enrollment_source TEXT DEFAULT 'self' CHECK (enrollment_source IN ('self', 'teacher_assigned', 'class_auto', 'admin')),
    enrolled_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_accessed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_topic_id UUID REFERENCES public.course_topics(id) ON DELETE SET NULL,
    completion_pct NUMERIC(5,2) NOT NULL DEFAULT 0,
    completed_at TIMESTAMPTZ,
    course_xp_awarded BOOLEAN NOT NULL DEFAULT FALSE,
    rating NUMERIC(2,1) CHECK (rating IS NULL OR (rating >= 1.0 AND rating <= 5.0)),
    rating_review TEXT,
    certificate_code TEXT,
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'completed', 'dropped', 'archived')),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ,
    UNIQUE (course_id, student_id)
);

-- 7. New minimal transactional table: `lms_course_resources`
-- Bridges courses/lessons with study_materials, user_documents & external resources
CREATE TABLE IF NOT EXISTS public.lms_course_resources (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
    chapter_id UUID REFERENCES public.course_chapters(id) ON DELETE SET NULL,
    topic_id UUID REFERENCES public.course_topics(id) ON DELETE SET NULL,
    study_material_id UUID REFERENCES public.study_materials(id) ON DELETE SET NULL,
    document_id UUID REFERENCES public.user_documents(id) ON DELETE SET NULL,
    title TEXT NOT NULL,
    description TEXT,
    resource_type TEXT NOT NULL DEFAULT 'pdf',
    file_url TEXT,
    external_url TEXT,
    file_name TEXT,
    file_size_bytes BIGINT DEFAULT 0,
    is_downloadable BOOLEAN NOT NULL DEFAULT TRUE,
    is_published BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);

-- 8. New minimal transactional table: `lms_teacher_assignments`
-- Class/Section/Student-targeted LMS content assignments with deadlines & priority
CREATE TABLE IF NOT EXISTS public.lms_teacher_assignments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    academic_session TEXT NOT NULL DEFAULT '2026-27',
    class_id UUID REFERENCES public.academic_classes(id) ON DELETE CASCADE,
    section_id UUID REFERENCES public.academic_sections(id) ON DELETE CASCADE,
    course_id UUID REFERENCES public.courses(id) ON DELETE CASCADE,
    topic_id UUID REFERENCES public.course_topics(id) ON DELETE CASCADE,
    resource_id UUID REFERENCES public.lms_course_resources(id) ON DELETE SET NULL,
    study_material_id UUID REFERENCES public.study_materials(id) ON DELETE SET NULL,
    teacher_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    instructions TEXT,
    priority TEXT NOT NULL DEFAULT 'NORMAL',
    requirement_type TEXT NOT NULL DEFAULT 'mandatory' CHECK (LOWER(requirement_type) IN ('mandatory', 'recommended', 'optional')),
    start_date TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    due_date TIMESTAMPTZ,
    xp_reward INTEGER NOT NULL DEFAULT 60,
    completion_criteria JSONB NOT NULL DEFAULT '{"min_completion_pct": 100}'::jsonb,
    target_student_ids UUID[] DEFAULT NULL,
    publication_status TEXT NOT NULL DEFAULT 'published' CHECK (LOWER(publication_status) IN ('draft', 'published', 'archived')),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);

-- 9. New transactional tables: `lms_discussions` & `lms_discussion_reactions`
CREATE TABLE IF NOT EXISTS public.lms_discussions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
    topic_id UUID REFERENCES public.course_topics(id) ON DELETE CASCADE,
    parent_id UUID REFERENCES public.lms_discussions(id) ON DELETE CASCADE,
    author_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    post_kind TEXT NOT NULL DEFAULT 'discussion' CHECK (post_kind IN ('discussion', 'qa')),
    title TEXT,
    body TEXT NOT NULL,
    lesson_timestamp_sec INTEGER,
    likes_count INTEGER NOT NULL DEFAULT 0,
    useful_count INTEGER NOT NULL DEFAULT 0,
    is_pinned BOOLEAN NOT NULL DEFAULT FALSE,
    is_answered BOOLEAN NOT NULL DEFAULT FALSE,
    is_useful BOOLEAN NOT NULL DEFAULT FALSE,
    is_reported BOOLEAN NOT NULL DEFAULT FALSE,
    report_count INTEGER NOT NULL DEFAULT 0,
    is_hidden BOOLEAN NOT NULL DEFAULT FALSE,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS public.lms_discussion_reactions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    discussion_id UUID NOT NULL REFERENCES public.lms_discussions(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    reaction_type TEXT NOT NULL CHECK (reaction_type IN ('like', 'useful', 'report')),
    reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (discussion_id, user_id, reaction_type)
);

-- 10. Content issue reports & Student LMS preferences
CREATE TABLE IF NOT EXISTS public.lms_content_issue_reports (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    course_id UUID REFERENCES public.courses(id) ON DELETE CASCADE,
    topic_id UUID REFERENCES public.course_topics(id) ON DELETE CASCADE,
    reporter_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    issue_type TEXT NOT NULL DEFAULT 'content_error',
    description TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'in_review', 'resolved', 'dismissed')),
    resolved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    resolved_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.lms_student_preferences (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    daily_lesson_goal INTEGER NOT NULL DEFAULT 1,
    saved_filters JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (school_id, student_id)
);

-- 11. Performance Indexes for thousands of learners and multi-school isolation
CREATE INDEX IF NOT EXISTS idx_courses_lms_discovery
    ON public.courses (school_id, publication_status, learning_mode, class_id, section_id, subject_id, difficulty_level)
    WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_courses_featured ON public.courses (school_id, is_featured) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_course_chapters_order ON public.course_chapters (course_id, chapter_order) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_course_topics_course_order ON public.course_topics (course_id, chapter_id, topic_order) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_student_topic_progress_lookup ON public.student_topic_progress (student_id, course_id, topic_id, completed);
CREATE INDEX IF NOT EXISTS idx_lms_enrollments_student ON public.lms_course_enrollments (school_id, student_id, status);
CREATE INDEX IF NOT EXISTS idx_lms_resources_course ON public.lms_course_resources (school_id, course_id, topic_id) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_lms_assignments_class ON public.lms_teacher_assignments (school_id, class_id, section_id, publication_status) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_lms_discussions_course ON public.lms_discussions (school_id, course_id, post_kind, parent_id, created_at DESC) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_student_learning_notes_lms ON public.student_learning_notes (school_id, student_id, course_id, topic_id) WHERE deleted_at IS NULL;

-- Attach existing auto_set_updated_at trigger where available
DO $$
DECLARE
    tbl TEXT;
BEGIN
    IF EXISTS (SELECT 1 FROM pg_proc WHERE proname = 'auto_set_updated_at') THEN
        FOREACH tbl IN ARRAY ARRAY[
            'lms_course_enrollments',
            'lms_course_resources',
            'lms_teacher_assignments',
            'lms_discussions',
            'lms_content_issue_reports',
            'lms_student_preferences'
        ] LOOP
            EXECUTE format('DROP TRIGGER IF EXISTS trg_%s_updated_at ON public.%s;', tbl, tbl);
            EXECUTE format('CREATE TRIGGER trg_%s_updated_at BEFORE UPDATE ON public.%s FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();', tbl, tbl);
        END LOOP;
    END IF;
END $$;

-- 12. Register LMS Module in public.modules (reused by enforce_modules_middleware)
INSERT INTO public.modules (id, name, description, icon, screens, endpoints, is_enabled, category, type, version)
VALUES (
    'lms',
    'Learning Management System (LMS)',
    'Enterprise LMS with General, Subject & Class-Section learning modes, multi-format players, quizzes, teacher assignments & XP gamification.',
    'menu_book_rounded',
    '["LmsHomeScreen", "LmsCourseDetailScreen", "LmsTeacherStudioScreen"]'::jsonb,
    '["/api/lms", "/api/v1/lms"]'::jsonb,
    TRUE,
    'Academic',
    'Core',
    'v2.0.0'
)
ON CONFLICT (id) DO UPDATE SET
    endpoints = EXCLUDED.endpoints,
    is_enabled = TRUE,
    updated_at = NOW();

-- 13. Seed Centralized Lookups in existing lookup_keys / lookup_values (NO duplicate lookup tables)
-- Also seed LMS XP rules and Achievements for all schools idempotently
DO $$
DECLARE
    v_school RECORD;
    v_key_id UUID;
    v_item RECORD;
BEGIN
    FOR v_school IN SELECT id FROM public.schools LOOP
        -- A. LMS_COURSE_CATEGORY
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'LMS_COURSE_CATEGORY' LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
            VALUES (v_school.id, 'LMS Course Category', 'LMS_COURSE_CATEGORY', 'Subject and cross-disciplinary course categories', 'SYSTEM', 'category_outlined', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        FOR v_item IN SELECT * FROM (VALUES
            ('SCIENCE', 'Science', 1),
            ('MATHEMATICS', 'Mathematics', 2),
            ('LANGUAGES', 'English & Languages', 3),
            ('SOCIAL_SCIENCE', 'Social Science & Geography', 4),
            ('COMPUTER_SCIENCE', 'Computer Science & Coding', 5),
            ('PHYSICS', 'Physics', 6),
            ('BIOLOGY', 'Biology & Life Sciences', 7),
            ('CHEMISTRY', 'Chemistry', 8),
            ('SKILL_DEV', 'Skill Development', 9)
        ) AS t(code, name, ord) LOOP
            IF NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_item.code) THEN
                INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                VALUES (v_key_id, v_school.id, v_item.name, v_item.code, 'ACTIVE', v_item.ord);
            END IF;
        END LOOP;

        -- B. LMS_LEARNING_LEVEL (Basic / Medium / Hard / Advance matching EduSHAMIIT LMS design)
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'LMS_LEARNING_LEVEL' LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
            VALUES (v_school.id, 'LMS Learning Level', 'LMS_LEARNING_LEVEL', 'Standard learning difficulty levels for LMS courses', 'SYSTEM', 'signal_cellular_alt', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        FOR v_item IN SELECT * FROM (VALUES
            ('basic', 'Basic', 'Build core understanding', 1),
            ('medium', 'Medium', 'Apply concepts with examples', 2),
            ('hard', 'Hard', 'Solve challenging problems', 3),
            ('advance', 'Advance', 'In-depth & higher-order learning', 4)
        ) AS t(code, name, descr, ord) LOOP
            IF NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_item.code) THEN
                INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order)
                VALUES (v_key_id, v_school.id, v_item.name, v_item.code, v_item.descr, 'ACTIVE', v_item.ord);
            END IF;
        END LOOP;

        -- C. LMS_LESSON_TYPE
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'LMS_LESSON_TYPE' LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
            VALUES (v_school.id, 'LMS Lesson Type', 'LMS_LESSON_TYPE', 'Supported interactive and media lesson types', 'SYSTEM', 'play_lesson_outlined', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        FOR v_item IN SELECT * FROM (VALUES
            ('video', 'Video', 1),
            ('text', 'Text / Reading', 2),
            ('pdf', 'PDF Document', 3),
            ('audio', 'Audio', 4),
            ('presentation', 'Presentation', 5),
            ('image', 'Image Gallery', 6),
            ('interactive', 'Interactive', 7),
            ('quiz', 'Quiz', 8),
            ('assignment', 'Assignment', 9)
        ) AS t(code, name, ord) LOOP
            IF NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_item.code) THEN
                INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                VALUES (v_key_id, v_school.id, v_item.name, v_item.code, 'ACTIVE', v_item.ord);
            END IF;
        END LOOP;

        -- D. LMS_COURSE_STATUS
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'LMS_COURSE_STATUS' LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
            VALUES (v_school.id, 'LMS Course Publication Status', 'LMS_COURSE_STATUS', 'Workflow publication statuses for LMS courses', 'SYSTEM', 'published_with_changes', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        FOR v_item IN SELECT * FROM (VALUES
            ('draft', 'Draft', 1),
            ('pending_approval', 'Pending Approval', 2),
            ('approved', 'Approved', 3),
            ('published', 'Published', 4),
            ('unpublished', 'Unpublished', 5),
            ('archived', 'Archived', 6)
        ) AS t(code, name, ord) LOOP
            IF NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_item.code) THEN
                INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                VALUES (v_key_id, v_school.id, v_item.name, v_item.code, 'ACTIVE', v_item.ord);
            END IF;
        END LOOP;

        -- E. LMS_ASSIGNMENT_TYPE
        SELECT id INTO v_key_id FROM public.lookup_keys WHERE school_id = v_school.id AND key_code = 'LMS_ASSIGNMENT_TYPE' LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
            VALUES (v_school.id, 'LMS Assignment Requirement Type', 'LMS_ASSIGNMENT_TYPE', 'Mandatory, Recommended or Optional assignment classification', 'SYSTEM', 'assignment_turned_in', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        FOR v_item IN SELECT * FROM (VALUES
            ('mandatory', 'Mandatory', 1),
            ('recommended', 'Recommended', 2),
            ('optional', 'Optional', 3)
        ) AS t(code, name, ord) LOOP
            IF NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_item.code) THEN
                INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                VALUES (v_key_id, v_school.id, v_item.name, v_item.code, 'ACTIVE', v_item.ord);
            END IF;
        END LOOP;

        -- F. Seed LMS XP Rules in public.xp_rules (reused by xp_engine.award_xp_event)
        INSERT INTO public.xp_rules (school_id, rule_code, activity_name, description, activity_category_code, recipient_type_code, xp_amount, calculation_mode, frequency_code, is_active, sort_order)
        VALUES
            (v_school.id, 'LMS_LECTURE_COMPLETE', 'Complete Video / Audio Lecture', 'Awarded once per verified video or audio LMS lesson completion', 'ACADEMIC', 'STUDENT', 50, 'FIXED', 'PER_EVENT', TRUE, 30),
            (v_school.id, 'LMS_TEXT_COMPLETE', 'Complete Reading / Interactive Lesson', 'Awarded once per verified text, PDF, slide or interactive LMS lesson completion', 'ACADEMIC', 'STUDENT', 100, 'FIXED', 'PER_EVENT', TRUE, 31),
            (v_school.id, 'LMS_MODULE_COMPLETE', 'Complete Course Chapter / Module', 'Awarded once upon finishing all mandatory lessons in a chapter', 'ACADEMIC', 'STUDENT', 100, 'FIXED', 'PER_EVENT', TRUE, 32),
            (v_school.id, 'LMS_QUIZ_PASS', 'Pass Course Quiz / Practice', 'Awarded once upon completing an LMS quiz or practice assessment', 'ACADEMIC', 'STUDENT', 75, 'FIXED', 'PER_EVENT', TRUE, 33),
            (v_school.id, 'LMS_COURSE_COMPLETE', 'Complete LMS Course', 'Awarded once upon 100% completion of a published LMS course', 'ACADEMIC', 'STUDENT', 250, 'FIXED', 'PER_EVENT', TRUE, 34),
            (v_school.id, 'LMS_ASSIGNMENT_COMPLETE', 'Complete Teacher-Assigned Learning', 'Awarded upon completing a teacher-assigned LMS activity before due date', 'ACADEMIC', 'STUDENT', 60, 'FIXED', 'PER_EVENT', TRUE, 35),
            (v_school.id, 'LMS_STREAK_BONUS', 'LMS Daily Learning Streak Bonus', 'Awarded on multi-day continuous LMS learning milestones', 'ACADEMIC', 'STUDENT', 50, 'FIXED', 'PER_EVENT', TRUE, 36)
        ON CONFLICT (school_id, rule_code) DO NOTHING;

        -- G. Seed LMS Achievements in public.achievements
        IF NOT EXISTS (SELECT 1 FROM public.achievements WHERE school_id = v_school.id AND name = 'Course Explorer') THEN
            INSERT INTO public.achievements (school_id, name, description, icon, badge_color, xp_reward, criteria, rarity, category_code, recipient_type, rule_type, rule_params, is_automatic, is_active, is_featured)
            VALUES (v_school.id, 'Course Explorer', 'Complete 3 lessons in any EduSHAMIIT LMS course', 'auto_awesome', '{"bg":"#FEF3C7","fg":"#D97706"}'::jsonb, 100, 'Complete 3 lessons', 'uncommon', 'ACADEMIC', 'STUDENT', 'lms_lessons_completed', '{"min_lessons": 3}'::jsonb, TRUE, TRUE, TRUE);
        END IF;
        IF NOT EXISTS (SELECT 1 FROM public.achievements WHERE school_id = v_school.id AND name = 'Master Learner') THEN
            INSERT INTO public.achievements (school_id, name, description, icon, badge_color, xp_reward, criteria, rarity, category_code, recipient_type, rule_type, rule_params, is_automatic, is_active, is_featured)
            VALUES (v_school.id, 'Master Learner', 'Complete your first full LMS course with 100% mastery', 'workspace_premium', '{"bg":"#DBEAFE","fg":"#2563EB"}'::jsonb, 250, 'Complete 1 full course', 'rare', 'ACADEMIC', 'STUDENT', 'lms_courses_completed', '{"min_courses": 1}'::jsonb, TRUE, TRUE, TRUE);
        END IF;
    END LOOP;
END $$;
