-- ============================================================================
-- Migration 619: Post-Exam Review, Security Policies, Analytics, Bookmarks,
-- Notes, Issue Reports, Learning Progress, Personalized Study Plans,
-- Topic Practice Attempts & AI Study Assistant
-- ============================================================================

BEGIN;

-- 1. Extend existing `exams` with server-enforced Review Visibility Policies
ALTER TABLE public.exams
    ADD COLUMN IF NOT EXISTS review_policy TEXT NOT NULL DEFAULT 'after_window_closes',
    ADD COLUMN IF NOT EXISTS review_published_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS review_expires_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS review_visibility_config JSONB NOT NULL DEFAULT '{
        "show_student_answer": true,
        "show_correct_answer": true,
        "show_explanation": true,
        "show_marks_awarded": true,
        "show_negative_marks": true,
        "show_teacher_remarks": true,
        "show_question_performance": true,
        "show_topic_performance": true,
        "show_answer_key": true,
        "allow_download": true,
        "allow_print": true
    }'::jsonb;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'chk_exams_review_policy'
    ) THEN
        ALTER TABLE public.exams
            ADD CONSTRAINT chk_exams_review_policy
            CHECK (review_policy IN (
                'immediate',
                'after_window_closes',
                'after_evaluation',
                'after_teacher_approval',
                'restricted'
            ));
    END IF;
END $$;

-- 2. Extend existing `exam_submissions` with timing, flags, submission_type & detailed evaluation
ALTER TABLE public.exam_submissions
    ADD COLUMN IF NOT EXISTS submission_type TEXT DEFAULT 'manual',
    ADD COLUMN IF NOT EXISTS question_timings JSONB NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS flagged_question_ids JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS evaluation_details JSONB NOT NULL DEFAULT '{}'::jsonb;

-- 3. Extend existing `exam_questions` with structured topic & pedagogical explanation fields
ALTER TABLE public.exam_questions
    ADD COLUMN IF NOT EXISTS topic TEXT,
    ADD COLUMN IF NOT EXISTS formula TEXT,
    ADD COLUMN IF NOT EXISTS important_concept TEXT,
    ADD COLUMN IF NOT EXISTS common_mistake TEXT,
    ADD COLUMN IF NOT EXISTS step_by_step_solution JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS image_url TEXT;

-- Backfill exam_questions.topic from linked question_bank.topic or chapter when null
UPDATE public.exam_questions eq
SET topic = COALESCE(
    NULLIF(BTRIM(eq.topic), ''),
    (SELECT NULLIF(BTRIM(qb.topic), '') FROM public.question_bank qb WHERE qb.id = eq.question_bank_id LIMIT 1),
    NULLIF(BTRIM(eq.chapter), '')
)
WHERE eq.topic IS NULL OR BTRIM(eq.topic) = '';

-- 4. Question Issue / Complaint Reports (Student -> Reviewer Moderation Workflow)
CREATE TABLE IF NOT EXISTS public.exam_question_issue_reports (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    exam_id UUID NOT NULL REFERENCES public.exams(id) ON DELETE CASCADE,
    submission_id UUID REFERENCES public.exam_submissions(id) ON DELETE SET NULL,
    question_id UUID NOT NULL REFERENCES public.exam_questions(id) ON DELETE CASCADE,
    question_bank_id UUID REFERENCES public.question_bank(id) ON DELETE SET NULL,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    issue_type VARCHAR(60) NOT NULL DEFAULT 'incorrect_answer_key',
    description TEXT NOT NULL,
    status VARCHAR(40) NOT NULL DEFAULT 'open',
    resolution_notes TEXT,
    resolved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    resolved_at TIMESTAMPTZ,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    deleted_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_eq_issue_reports_school_exam
    ON public.exam_question_issue_reports(school_id, exam_id, status) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_eq_issue_reports_student
    ON public.exam_question_issue_reports(school_id, student_id) WHERE deleted_at IS NULL;

-- 5. Student Learning Bookmarks (Questions, Topics, Learning Resources)
CREATE TABLE IF NOT EXISTS public.student_learning_bookmarks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    item_type VARCHAR(40) NOT NULL, -- 'question', 'topic', 'resource'
    item_id TEXT NOT NULL,
    exam_id UUID REFERENCES public.exams(id) ON DELETE SET NULL,
    title TEXT,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_student_learning_bookmarks
    ON public.student_learning_bookmarks(school_id, student_id, item_type, item_id);

-- 6. Student Personal Revision Notes (Student-Scoped)
CREATE TABLE IF NOT EXISTS public.student_learning_notes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    exam_id UUID REFERENCES public.exams(id) ON DELETE SET NULL,
    question_id UUID REFERENCES public.exam_questions(id) ON DELETE SET NULL,
    topic_name TEXT,
    resource_id TEXT,
    collection_name TEXT DEFAULT 'General Revision',
    title TEXT,
    note_text TEXT NOT NULL,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    deleted_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_student_learning_notes_student
    ON public.student_learning_notes(school_id, student_id, exam_id) WHERE deleted_at IS NULL;

-- 7. Student Resource Engagement & Completion Progress (Unifies study_materials, library_books, course_topics)
CREATE TABLE IF NOT EXISTS public.student_resource_progress (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    resource_source VARCHAR(40) NOT NULL, -- 'study_material', 'library_book', 'course_topic', 'practice_quiz'
    resource_id TEXT NOT NULL,
    topic_name TEXT,
    subject_name TEXT,
    status VARCHAR(30) NOT NULL DEFAULT 'not_started', -- 'not_started', 'in_progress', 'completed'
    progress_pct NUMERIC(5,2) NOT NULL DEFAULT 0.0,
    playback_position_sec INTEGER NOT NULL DEFAULT 0,
    time_spent_sec INTEGER NOT NULL DEFAULT 0,
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_student_resource_progress
    ON public.student_resource_progress(school_id, student_id, resource_source, resource_id);

-- 8. Personalized Study Plans & Tasks
CREATE TABLE IF NOT EXISTS public.student_study_plans (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    exam_id UUID REFERENCES public.exams(id) ON DELETE CASCADE,
    subject_name TEXT,
    title TEXT NOT NULL DEFAULT 'Personalized Study Plan',
    target_date DATE,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    deleted_at TIMESTAMPTZ
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_student_study_plan_exam
    ON public.student_study_plans(school_id, student_id, exam_id) WHERE deleted_at IS NULL AND exam_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.student_study_plan_tasks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    plan_id UUID NOT NULL REFERENCES public.student_study_plans(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    resource_type VARCHAR(50) NOT NULL DEFAULT 'study_notes',
    resource_source VARCHAR(40),
    resource_id TEXT,
    topic_name TEXT,
    estimated_minutes INTEGER NOT NULL DEFAULT 10,
    priority VARCHAR(20) NOT NULL DEFAULT 'medium',
    sort_order INTEGER NOT NULL DEFAULT 1,
    status VARCHAR(30) NOT NULL DEFAULT 'pending', -- 'pending', 'in_progress', 'completed'
    due_date DATE,
    is_personal BOOLEAN NOT NULL DEFAULT FALSE,
    completed_at TIMESTAMPTZ,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    deleted_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_study_plan_tasks_plan
    ON public.student_study_plan_tasks(plan_id, sort_order) WHERE deleted_at IS NULL;

-- 9. Topic-Specific Practice Attempts (Backed by existing question_bank)
CREATE TABLE IF NOT EXISTS public.student_topic_practice_attempts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    source_exam_id UUID REFERENCES public.exams(id) ON DELETE SET NULL,
    subject_name TEXT,
    topic_name TEXT NOT NULL,
    difficulty VARCHAR(30) DEFAULT 'mixed',
    mode VARCHAR(40) DEFAULT 'topic_practice',
    question_ids JSONB NOT NULL DEFAULT '[]'::jsonb,
    questions_snapshot JSONB NOT NULL DEFAULT '[]'::jsonb,
    answers JSONB NOT NULL DEFAULT '{}'::jsonb,
    evaluation_details JSONB NOT NULL DEFAULT '{}'::jsonb,
    score NUMERIC(8,2),
    max_marks NUMERIC(8,2),
    correct_count INTEGER DEFAULT 0,
    incorrect_count INTEGER DEFAULT 0,
    unanswered_count INTEGER DEFAULT 0,
    accuracy_pct NUMERIC(5,2),
    status VARCHAR(30) NOT NULL DEFAULT 'in_progress', -- 'in_progress', 'completed'
    started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    completed_at TIMESTAMPTZ,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_topic_practice_student_topic
    ON public.student_topic_practice_attempts(school_id, student_id, topic_name, created_at DESC);

-- 10. AI Study Assistant Conversations & Messages (Exam & Topic Scoped)
CREATE TABLE IF NOT EXISTS public.study_assistant_conversations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    exam_id UUID REFERENCES public.exams(id) ON DELETE CASCADE,
    topic_name TEXT,
    title TEXT DEFAULT 'AI Study Assistant',
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    deleted_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_study_ai_conv_student_exam
    ON public.study_assistant_conversations(school_id, student_id, exam_id) WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS public.study_assistant_messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    conversation_id UUID NOT NULL REFERENCES public.study_assistant_conversations(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    role VARCHAR(20) NOT NULL, -- 'user', 'assistant'
    content TEXT NOT NULL,
    topic_name TEXT,
    suggestions JSONB NOT NULL DEFAULT '[]'::jsonb,
    feedback VARCHAR(20), -- 'helpful', 'not_helpful'
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_study_ai_msgs_conv
    ON public.study_assistant_messages(conversation_id, created_at ASC);

-- 11. Seed Lookup Keys & Values (reusing existing lookup_keys / lookup_values engine)
DO $$
DECLARE
    v_school RECORD;
    v_key_id UUID;
BEGIN
    FOR v_school IN SELECT id FROM public.schools LOOP
        -- REVIEW_POLICY
        SELECT id INTO v_key_id FROM public.lookup_keys
        WHERE school_id = v_school.id AND key_code = 'REVIEW_POLICY' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
            VALUES (v_school.id, 'Exam Review Visibility Policy', 'REVIEW_POLICY', 'Controls when and how students see exam answers and explanations', 'SYSTEM', 'visibility', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order)
        SELECT v_key_id, v_school.id, v.val_name, v.val_code, v.val_desc, v.ord
        FROM (VALUES
            ('Immediate After Submission', 'immediate', 'Students can view answers immediately after submission', 1),
            ('After Exam Window Closes', 'after_window_closes', 'Answers unlock only after full exam time window ends', 2),
            ('After Evaluation', 'after_evaluation', 'Answers unlock once grading is complete', 3),
            ('After Teacher Approval', 'after_teacher_approval', 'Answers unlock only when published by teacher/admin', 4),
            ('Restricted (Score Only)', 'restricted', 'Students see score & analytics only without answer key', 5)
        ) AS v(val_name, val_code, val_desc, ord)
        WHERE NOT EXISTS (
            SELECT 1 FROM public.lookup_values lv
            WHERE lv.lookup_key_id = v_key_id AND lv.value_code = v.val_code AND lv.deleted_at IS NULL
        );

        -- QUESTION_ISSUE_TYPE
        SELECT id INTO v_key_id FROM public.lookup_keys
        WHERE school_id = v_school.id AND key_code = 'QUESTION_ISSUE_TYPE' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
            VALUES (v_school.id, 'Question Issue Report Type', 'QUESTION_ISSUE_TYPE', 'Categories for student exam question complaints', 'SYSTEM', 'flag', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order)
        SELECT v_key_id, v_school.id, v.val_name, v.val_code, v.val_desc, v.ord
        FROM (VALUES
            ('Incorrect Answer Key', 'incorrect_answer_key', 'Marked answer key does not match correct solution', 1),
            ('Ambiguous Question', 'ambiguous_question', 'Question wording or options are unclear', 2),
            ('Incorrect Explanation', 'incorrect_explanation', 'Explanation contains conceptual or calculation error', 3),
            ('Typographical Error', 'typographical_error', 'Spelling, formatting or symbol error', 4),
            ('Missing Diagram / Image', 'missing_diagram', 'Referenced figure or attachment is missing', 5),
            ('Other Issue', 'other', 'Other feedback regarding this question', 6)
        ) AS v(val_name, val_code, val_desc, ord)
        WHERE NOT EXISTS (
            SELECT 1 FROM public.lookup_values lv
            WHERE lv.lookup_key_id = v_key_id AND lv.value_code = v.val_code AND lv.deleted_at IS NULL
        );

        -- LEARNING_RESOURCE_TYPE
        SELECT id INTO v_key_id FROM public.lookup_keys
        WHERE school_id = v_school.id AND key_code = 'LEARNING_RESOURCE_TYPE' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
            VALUES (v_school.id, 'Learning Resource Type', 'LEARNING_RESOURCE_TYPE', 'Categories for post-exam learning resources', 'SYSTEM', 'menu_book', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order)
        SELECT v_key_id, v_school.id, v.val_name, v.val_code, v.val_desc, v.ord
        FROM (VALUES
            ('Video Lesson', 'video', 'Video lectures and concept walkthroughs', 1),
            ('Study Notes', 'notes', 'Concise notes, summaries and PDFs', 2),
            ('Practice Quiz', 'quiz', 'Topic-specific practice quizzes', 3),
            ('Worksheet', 'worksheet', 'Practice worksheets and assignments', 4),
            ('Interactive Lesson', 'interactive', 'Interactive lessons and models', 5),
            ('Simulation', 'simulation', 'Concept simulations and labs', 6),
            ('Presentation', 'presentation', 'Slide decks and visual guides', 7),
            ('E-book', 'ebook', 'Digital textbooks and reference books', 8),
            ('Audio Lesson', 'audio', 'Audio revision lessons', 9),
            ('Flashcards', 'flashcards', 'Quick recall flashcards', 10)
        ) AS v(val_name, val_code, val_desc, ord)
        WHERE NOT EXISTS (
            SELECT 1 FROM public.lookup_values lv
            WHERE lv.lookup_key_id = v_key_id AND lv.value_code = v.val_code AND lv.deleted_at IS NULL
        );

        -- STUDY_PLAN_STATUS
        SELECT id INTO v_key_id FROM public.lookup_keys
        WHERE school_id = v_school.id AND key_code = 'STUDY_PLAN_STATUS' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
            VALUES (v_school.id, 'Study Plan Task Status', 'STUDY_PLAN_STATUS', 'Progress states for personalized study plan tasks', 'SYSTEM', 'checklist', 'ACTIVE')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order)
        SELECT v_key_id, v_school.id, v.val_name, v.val_code, v.val_desc, v.ord
        FROM (VALUES
            ('Pending', 'pending', 'Task not started yet', 1),
            ('In Progress', 'in_progress', 'Currently working on task', 2),
            ('Completed', 'completed', 'Task finished', 3)
        ) AS v(val_name, val_code, val_desc, ord)
        WHERE NOT EXISTS (
            SELECT 1 FROM public.lookup_values lv
            WHERE lv.lookup_key_id = v_key_id AND lv.value_code = v.val_code AND lv.deleted_at IS NULL
        );
    END LOOP;
END $$;

COMMIT;
