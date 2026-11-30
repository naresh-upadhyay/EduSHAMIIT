-- ============================================================================
-- Migration 626: Enterprise LMS Studio PostgreSQL Stored Procedures (PL/pgSQL)
-- Complete server-side authoring, curriculum builder, Question Bank & Paper
-- Builder bridge, enrolments, publishing/versioning workflow, analytics,
-- discussions moderation, XP rules/achievements & Studio settings.
-- ============================================================================

-- 1. Helper: Record Studio Audit Event into existing public.enterprise_audit_logs
CREATE OR REPLACE FUNCTION public.fn_lms_record_audit(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_action TEXT,
    p_target_type TEXT,
    p_target_name TEXT,
    p_details TEXT,
    p_prev_state JSONB DEFAULT '{}'::jsonb,
    p_new_state JSONB DEFAULT '{}'::jsonb,
    p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_actor_name TEXT;
    v_ev_id TEXT := 'LMS-' || UPPER(REPLACE(gen_random_uuid()::TEXT, '-', ''));
BEGIN
    SELECT COALESCE(full_name, 'Staff User') INTO v_actor_name
    FROM public.profiles WHERE id = p_actor_id LIMIT 1;

    INSERT INTO public.enterprise_audit_logs (
        event_id, correlation_id, school_id, actor_user_id, actor_name, actor_role,
        event_type, event_category, action, target_type, target_name,
        details, result, source, previous_state, new_state, metadata,
        hash, previous_hash
    )
    VALUES (
        LEFT(v_ev_id, 40),
        LEFT('CORR-' || v_ev_id, 40),
        p_school_id,
        p_actor_id,
        COALESCE(v_actor_name, 'Staff User'),
        COALESCE(NULLIF(TRIM(p_actor_role), ''), 'teacher'),
        'LMS_STUDIO_' || UPPER(COALESCE(p_action, 'UPDATE')),
        'LMS_STUDIO',
        COALESCE(p_action, 'update'),
        COALESCE(p_target_type, 'lms_course'),
        COALESCE(LEFT(p_target_name, 180), 'LMS Entity'),
        COALESCE(p_details, 'LMS Studio operation'),
        'Success',
        'Web',
        COALESCE(p_prev_state, '{}'::jsonb),
        COALESCE(p_new_state, '{}'::jsonb),
        COALESCE(p_metadata, '{}'::jsonb),
        MD5(v_ev_id || NOW()::TEXT),
        'LMS-CHAIN'
    );
EXCEPTION WHEN OTHERS THEN
    -- Never fail primary transaction if optional audit metadata hits constraint
    NULL;
END;
$$;


-- 2. Extend fn_lms_get_filter_options with all Studio Lookups & Masters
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
    v_subjects JSONB;
    v_classes JSONB;
    v_sections JSONB;
    v_instructors JSONB;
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
        'subjects', v_subjects,
        'classes', v_classes,
        'sections', v_sections,
        'instructors', v_instructors,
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


-- 3. LMS Studio Overview Dashboard (Real 12 KPIs, Recent Courses, Activity & Health Checks)
CREATE OR REPLACE FUNCTION public.fn_lms_studio_dashboard(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) NOT IN ('student', 'parent', 'candidate', 'guest', 'applicant');
    v_kpis JSONB;
    v_recent_courses JSONB := '[]'::jsonb;
    v_recent_activity JSONB := '[]'::jsonb;
    v_health_alerts JSONB := '[]'::jsonb;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Only teachers, coordinators or administrators can access LMS Studio';
    END IF;

    SELECT jsonb_build_object(
        'total_courses', (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL),
        'published_courses', (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status, 'published')) = 'published'),
        'draft_courses', (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status, '')) IN ('draft', 'changes_requested', 'unpublished')),
        'under_review_courses', (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status, '')) IN ('pending_approval', 'in_review', 'approved', 'scheduled')),
        'archived_courses', (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status, '')) = 'archived'),
        'total_modules', (SELECT COUNT(*)::INT FROM public.course_chapters ch JOIN public.courses c ON c.id = ch.course_id WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ch.deleted_at IS NULL),
        'total_lessons', (SELECT COUNT(*)::INT FROM public.course_topics ct JOIN public.courses c ON c.id = ct.course_id WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ct.deleted_at IS NULL),
        'total_resources', (SELECT COUNT(*)::INT FROM public.lms_course_resources r WHERE r.school_id = p_school_id AND r.deleted_at IS NULL),
        'total_enrolled', (SELECT COUNT(*)::INT FROM public.lms_course_enrollments en WHERE en.school_id = p_school_id AND en.deleted_at IS NULL),
        'active_learners', (SELECT COUNT(DISTINCT en.student_id)::INT FROM public.lms_course_enrollments en WHERE en.school_id = p_school_id AND en.deleted_at IS NULL AND LOWER(en.status) IN ('active', 'completed')),
        'completed_courses', (SELECT COUNT(*)::INT FROM public.lms_course_enrollments en WHERE en.school_id = p_school_id AND en.deleted_at IS NULL AND (LOWER(en.status) = 'completed' OR en.completion_pct >= 100)),
        'pending_assignments', (SELECT COUNT(*)::INT FROM public.lms_teacher_assignments ta WHERE ta.school_id = p_school_id AND ta.deleted_at IS NULL AND LOWER(ta.publication_status) = 'published' AND (ta.due_date IS NULL OR ta.due_date >= NOW())),
        'avg_completion_pct', COALESCE((SELECT ROUND(AVG(en.completion_pct))::INT FROM public.lms_course_enrollments en WHERE en.school_id = p_school_id AND en.deleted_at IS NULL), 0),
        'unresolved_qa_count', (SELECT COUNT(*)::INT FROM public.lms_discussions d WHERE d.school_id = p_school_id AND d.deleted_at IS NULL AND d.post_kind = 'qa' AND d.parent_id IS NULL AND d.is_answered = FALSE),
        'open_issue_reports', (SELECT COUNT(*)::INT FROM public.lms_content_issue_reports ir WHERE ir.school_id = p_school_id AND ir.status IN ('open', 'in_review'))
    ) INTO v_kpis;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id,
        'course_code', c.course_code,
        'title', c.title,
        'thumbnail_url', COALESCE(c.thumbnail_url, ''),
        'subject_name', COALESCE(asub.name, sub.name, 'General'),
        'class_name', COALESCE(ac.name, 'All Classes'),
        'instructor_name', COALESCE(tp.full_name, 'Faculty'),
        'difficulty_level', COALESCE(c.difficulty_level, 'basic'),
        'publication_status', COALESCE(c.publication_status, 'draft'),
        'module_count', (SELECT COUNT(*)::INT FROM public.course_chapters ch WHERE ch.course_id = c.id AND ch.deleted_at IS NULL),
        'lesson_count', (SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL),
        'enrolled_count', (SELECT COUNT(*)::INT FROM public.lms_course_enrollments en WHERE en.course_id = c.id AND en.deleted_at IS NULL),
        'avg_completion_pct', COALESCE((SELECT ROUND(AVG(en.completion_pct))::INT FROM public.lms_course_enrollments en WHERE en.course_id = c.id AND en.deleted_at IS NULL), 0),
        'updated_at', COALESCE(c.updated_at, c.created_at)
    ) ORDER BY COALESCE(c.updated_at, c.created_at) DESC), '[]'::jsonb)
    INTO v_recent_courses
    FROM (
        SELECT * FROM public.courses
        WHERE school_id = p_school_id AND deleted_at IS NULL
        ORDER BY COALESCE(updated_at, created_at) DESC
        LIMIT 6
    ) c
    LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
    LEFT JOIN public.subjects sub ON sub.id = c.subject_id
    LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
    LEFT JOIN public.profiles tp ON tp.id = c.teacher_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', al.id,
        'action', al.action,
        'target_type', al.target_type,
        'target_name', al.target_name,
        'details', al.details,
        'actor_name', al.actor_name,
        'actor_role', al.actor_role,
        'occurred_at', al.occurred_at
    ) ORDER BY al.occurred_at DESC), '[]'::jsonb)
    INTO v_recent_activity
    FROM (
        SELECT * FROM public.enterprise_audit_logs
        WHERE school_id = p_school_id AND event_category = 'LMS_STUDIO'
        ORDER BY occurred_at DESC
        LIMIT 12
    ) al;

    -- Content Completion & Publishing Readiness Alerts
    SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb) INTO v_health_alerts
    FROM (
        SELECT jsonb_build_object(
            'course_id', c.id,
            'course_title', c.title,
            'publication_status', COALESCE(c.publication_status, 'draft'),
            'missing_thumbnail', COALESCE(TRIM(c.thumbnail_url), '') = '',
            'missing_description', LENGTH(TRIM(COALESCE(c.description, ''))) < 10,
            'missing_objectives', COALESCE(jsonb_array_length(COALESCE(c.learning_objectives, '[]'::jsonb)), 0) = 0,
            'empty_curriculum', NOT EXISTS(SELECT 1 FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL),
            'awaiting_approval', LOWER(COALESCE(c.publication_status, '')) IN ('pending_approval', 'in_review'),
            'empty_lessons_count', (
                SELECT COUNT(*)::INT FROM public.course_topics ct
                WHERE ct.course_id = c.id AND ct.deleted_at IS NULL
                  AND COALESCE(TRIM(ct.content), '') = ''
                  AND COALESCE(TRIM(ct.media_url), '') = ''
                  AND ct.exam_id IS NULL
                  AND COALESCE(jsonb_array_length(COALESCE(ct.slides_json, '[]'::jsonb)), 0) = 0
                  AND COALESCE(jsonb_array_length(COALESCE(ct.interactive_config->'blocks', '[]'::jsonb)), 0) = 0
            )
        ) AS row_obj
        FROM public.courses c
        WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND LOWER(COALESCE(c.publication_status, 'draft')) <> 'archived'
        ORDER BY COALESCE(c.updated_at, c.created_at) DESC
        LIMIT 15
    ) h
    WHERE (row_obj->>'missing_thumbnail')::BOOLEAN = TRUE
       OR (row_obj->>'missing_description')::BOOLEAN = TRUE
       OR (row_obj->>'missing_objectives')::BOOLEAN = TRUE
       OR (row_obj->>'empty_curriculum')::BOOLEAN = TRUE
       OR (row_obj->>'awaiting_approval')::BOOLEAN = TRUE
       OR (row_obj->>'empty_lessons_count')::INT > 0;

    RETURN jsonb_build_object(
        'kpis', v_kpis,
        'recent_courses', v_recent_courses,
        'recent_activity', v_recent_activity,
        'content_health', v_health_alerts
    );
END;
$$;


-- 4. Studio Courses Listing (Server-Side Filter, Search, Sort & Pagination)
CREATE OR REPLACE FUNCTION public.fn_lms_studio_courses_list(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_params JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) NOT IN ('student', 'parent', 'candidate', 'guest', 'applicant');
    v_scope TEXT := LOWER(COALESCE(p_params->>'scope', 'all'));
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_params->>'search', ''))), '');
    v_session TEXT := NULLIF(TRIM(COALESCE(p_params->>'academic_session', '')), '');
    v_class_id UUID := NULLIF(p_params->>'class_id', '')::UUID;
    v_section_id UUID := NULLIF(p_params->>'section_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_params->>'subject_id', '')::UUID;
    v_category TEXT := NULLIF(UPPER(TRIM(COALESCE(p_params->>'category_code', ''))), '');
    v_difficulty TEXT := NULLIF(LOWER(TRIM(COALESCE(p_params->>'difficulty_level', ''))), '');
    v_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_params->>'status', ''))), '');
    v_instructor_id UUID := NULLIF(p_params->>'instructor_id', '')::UUID;
    v_sort TEXT := LOWER(COALESCE(p_params->>'sort', 'recently_added'));
    v_page INT := GREATEST(1, COALESCE((p_params->>'page')::INT, 1));
    v_page_size INT := GREATEST(1, LEAST(100, COALESCE((p_params->>'page_size')::INT, 10)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_total INT := 0;
    v_items JSONB := '[]'::jsonb;
    v_counts JSONB := '{}'::jsonb;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    SELECT jsonb_build_object(
        'all', (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status, '')) <> 'archived'),
        'my', (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL AND (teacher_id = p_actor_id OR created_by = p_actor_id OR p_actor_id = ANY(COALESCE(extra_instructor_ids, '{}'::uuid[])))),
        'published', (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status, 'published')) = 'published'),
        'draft', (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status, '')) IN ('draft', 'changes_requested', 'unpublished')),
        'under_review', (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status, '')) IN ('pending_approval', 'in_review', 'approved', 'scheduled')),
        'archived', (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status, '')) = 'archived')
    ) INTO v_counts;

    WITH scoped AS (
        SELECT
            c.*,
            COALESCE(asub.name, sub.name, 'General') AS subject_name,
            COALESCE(ac.name, 'All Classes') AS class_name,
            COALESCE(sec.name, '') AS section_name,
            COALESCE(tp.full_name, 'Faculty') AS instructor_name,
            (SELECT COUNT(*)::INT FROM public.course_chapters ch WHERE ch.course_id = c.id AND ch.deleted_at IS NULL) AS module_count,
            (SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL) AS lesson_count,
            (SELECT COUNT(*)::INT FROM public.lms_course_resources r WHERE r.course_id = c.id AND r.deleted_at IS NULL) AS resource_count,
            (SELECT COUNT(*)::INT FROM public.lms_course_enrollments en WHERE en.course_id = c.id AND en.deleted_at IS NULL) AS enrolled_count,
            COALESCE((SELECT ROUND(AVG(en.completion_pct))::INT FROM public.lms_course_enrollments en WHERE en.course_id = c.id AND en.deleted_at IS NULL), 0) AS avg_completion_pct
        FROM public.courses c
        LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
        LEFT JOIN public.subjects sub ON sub.id = c.subject_id
        LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = c.section_id
        LEFT JOIN public.profiles tp ON tp.id = c.teacher_id
        WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
          AND (
              (v_scope = 'all' AND LOWER(COALESCE(c.publication_status, '')) <> 'archived')
              OR (v_scope = 'my' AND (c.teacher_id = p_actor_id OR c.created_by = p_actor_id OR p_actor_id = ANY(COALESCE(c.extra_instructor_ids, '{}'::uuid[]))))
              OR (v_scope = 'published' AND LOWER(COALESCE(c.publication_status, 'published')) = 'published')
              OR (v_scope = 'draft' AND LOWER(COALESCE(c.publication_status, '')) IN ('draft', 'changes_requested', 'unpublished'))
              OR (v_scope IN ('under_review', 'pending_approval') AND LOWER(COALESCE(c.publication_status, '')) IN ('pending_approval', 'in_review', 'approved', 'scheduled'))
              OR (v_scope = 'archived' AND LOWER(COALESCE(c.publication_status, '')) = 'archived')
          )
          AND (v_session IS NULL OR REPLACE(REPLACE(COALESCE(c.academic_session, '2026-27'), ' ', ''), '_', '-') ILIKE '%' || REPLACE(REPLACE(v_session, ' ', ''), '_', '-') || '%')
          AND (v_class_id IS NULL OR c.class_id = v_class_id OR v_class_id = ANY(COALESCE(c.applicable_class_ids, '{}'::uuid[])))
          AND (v_section_id IS NULL OR c.section_id = v_section_id OR v_section_id = ANY(COALESCE(c.applicable_section_ids, '{}'::uuid[])))
          AND (v_subject_id IS NULL OR c.subject_id = v_subject_id OR c.academic_subject_id = v_subject_id)
          AND (v_category IS NULL OR UPPER(COALESCE(c.category_code, '')) = v_category)
          AND (v_difficulty IS NULL OR LOWER(COALESCE(c.difficulty_level, '')) = v_difficulty)
          AND (v_status IS NULL OR LOWER(COALESCE(c.publication_status, '')) = v_status)
          AND (v_instructor_id IS NULL OR c.teacher_id = v_instructor_id OR v_instructor_id = ANY(COALESCE(c.extra_instructor_ids, '{}'::uuid[])))
          AND (
              v_search IS NULL
              OR LOWER(c.title) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(c.course_code, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(c.description, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(asub.name, sub.name, '')) LIKE '%' || v_search || '%'
              OR EXISTS(SELECT 1 FROM unnest(COALESCE(c.tags, '{}'::text[])) t WHERE LOWER(t) LIKE '%' || v_search || '%')
          )
    )
    SELECT
        (SELECT COUNT(*)::INT FROM scoped),
        COALESCE((SELECT jsonb_agg(row_obj) FROM (
            SELECT jsonb_build_object(
                'id', s.id,
                'course_code', s.course_code,
                'title', s.title,
                'short_description', COALESCE(s.short_description, ''),
                'description', COALESCE(s.description, ''),
                'thumbnail_url', COALESCE(s.thumbnail_url, ''),
                'banner_url', COALESCE(s.banner_url, ''),
                'subject_id', COALESCE(s.academic_subject_id, s.subject_id),
                'subject_name', s.subject_name,
                'class_id', s.class_id,
                'class_name', s.class_name,
                'section_id', s.section_id,
                'section_name', s.section_name,
                'academic_session', COALESCE(s.academic_session, '2026-27'),
                'category_code', COALESCE(s.category_code, 'SCIENCE'),
                'difficulty_level', COALESCE(s.difficulty_level, 'basic'),
                'language_code', COALESCE(s.language_code, 'EN'),
                'visibility', COALESCE(s.visibility, 'PUBLIC'),
                'publication_status', COALESCE(s.publication_status, 'draft'),
                'is_featured', s.is_featured,
                'instructor_id', s.teacher_id,
                'instructor_name', s.instructor_name,
                'module_count', s.module_count,
                'lesson_count', s.lesson_count,
                'resource_count', s.resource_count,
                'estimated_duration_minutes', COALESCE(NULLIF(s.estimated_duration_minutes, 0), 60),
                'xp_reward', COALESCE(s.xp_reward, 250),
                'enrolled_count', s.enrolled_count,
                'avg_completion_pct', s.avg_completion_pct,
                'rating_avg', COALESCE(s.rating_avg, 4.8),
                'current_version_number', COALESCE(s.current_version_number, 1),
                'published_version_number', COALESCE(s.published_version_number, 1),
                'tags', COALESCE(to_jsonb(s.tags), '[]'::jsonb),
                'updated_at', COALESCE(s.updated_at, s.created_at),
                'created_at', s.created_at
            ) AS row_obj
            FROM scoped s
            ORDER BY
                CASE WHEN v_sort IN ('most_popular', 'enrolments') THEN s.enrolled_count END DESC NULLS LAST,
                CASE WHEN v_sort = 'highest_rated' THEN s.rating_avg END DESC NULLS LAST,
                CASE WHEN v_sort = 'highest_xp' THEN s.xp_reward END DESC NULLS LAST,
                CASE WHEN v_sort = 'most_completed' THEN s.avg_completion_pct END DESC NULLS LAST,
                COALESCE(s.updated_at, s.created_at) DESC
            OFFSET v_offset LIMIT v_page_size
        ) q), '[]'::jsonb)
    INTO v_total, v_items;

    RETURN jsonb_build_object(
        'items', v_items,
        'total_count', v_total,
        'page', v_page,
        'page_size', v_page_size,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_page_size::NUMERIC)::INT),
        'scope_counts', v_counts
    );
END;
$$;


-- 5. Full Course Editor Workspace Payload (Details + Curriculum + Versions + Checklist)
CREATE OR REPLACE FUNCTION public.fn_lms_studio_course_workspace(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_course_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) NOT IN ('student', 'parent', 'candidate', 'guest', 'applicant');
    v_c RECORD;
    v_chapters JSONB := '[]'::jsonb;
    v_resources JSONB := '[]'::jsonb;
    v_versions JSONB := '[]'::jsonb;
    v_checklist JSONB;
    v_mod_cnt INT := 0;
    v_les_cnt INT := 0;
    v_empty_les INT := 0;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    SELECT
        c.*,
        COALESCE(asub.name, sub.name, 'General') AS subject_name,
        COALESCE(ac.name, 'All Classes') AS class_name,
        COALESCE(sec.name, '') AS section_name,
        COALESCE(tp.full_name, 'Faculty') AS instructor_name
    INTO v_c
    FROM public.courses c
    LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
    LEFT JOIN public.subjects sub ON sub.id = c.subject_id
    LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
    LEFT JOIN public.academic_sections sec ON sec.id = c.section_id
    LEFT JOIN public.profiles tp ON tp.id = c.teacher_id
    WHERE c.id = p_course_id AND c.school_id = p_school_id AND c.deleted_at IS NULL
    LIMIT 1;

    IF v_c.id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Course not found';
    END IF;

    SELECT COUNT(*)::INT INTO v_mod_cnt FROM public.course_chapters WHERE course_id = p_course_id AND deleted_at IS NULL;
    SELECT COUNT(*)::INT, COUNT(*) FILTER (WHERE COALESCE(TRIM(content), '') = '' AND COALESCE(TRIM(media_url), '') = '' AND exam_id IS NULL AND COALESCE(jsonb_array_length(COALESCE(slides_json, '[]'::jsonb)), 0) = 0 AND COALESCE(jsonb_array_length(COALESCE(interactive_config->'blocks', '[]'::jsonb)), 0) = 0)::INT
    INTO v_les_cnt, v_empty_les
    FROM public.course_topics WHERE course_id = p_course_id AND deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ch.id,
        'title', ch.title,
        'module_code', COALESCE(ch.module_code, ''),
        'description', COALESCE(ch.description, ''),
        'chapter_order', ch.chapter_order,
        'estimated_duration_minutes', COALESCE(NULLIF(ch.estimated_duration_minutes, 0), (SELECT COALESCE(SUM(GREATEST(1, COALESCE(ct.media_duration_seconds, 600)/60)), 0)::INT FROM public.course_topics ct WHERE ct.chapter_id = ch.id AND ct.deleted_at IS NULL)),
        'xp_reward', COALESCE(ch.xp_reward, 100),
        'is_locked', COALESCE(ch.is_locked, FALSE),
        'is_published', COALESCE(ch.is_published, TRUE),
        'is_prerequisite', COALESCE(ch.is_prerequisite, FALSE),
        'unlock_after_chapter_id', ch.unlock_after_chapter_id,
        'visibility', COALESCE(ch.visibility, 'VISIBLE'),
        'learning_objectives', COALESCE(ch.learning_objectives, '[]'::jsonb),
        'lessons', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', ct.id,
                'chapter_id', ct.chapter_id,
                'title', ct.title,
                'lesson_code', COALESCE(ct.lesson_code, ''),
                'topic_order', ct.topic_order,
                'lesson_type', COALESCE(ct.lesson_type, 'text'),
                'summary', COALESCE(ct.summary, ''),
                'content', COALESCE(ct.content, ''),
                'media_url', COALESCE(ct.media_url, ''),
                'media_duration_seconds', COALESCE(ct.media_duration_seconds, 600),
                'duration_minutes', GREATEST(1, COALESCE(ct.media_duration_seconds, 600) / 60),
                'thumbnail_url', COALESCE(ct.thumbnail_url, ''),
                'captions_url', COALESCE(ct.captions_url, ''),
                'diagram_url', COALESCE(ct.diagram_url, ''),
                'diagram_caption', COALESCE(ct.diagram_caption, ''),
                'exam_id', ct.exam_id,
                'homework_id', ct.homework_id,
                'xp_reward', COALESCE(ct.xp_reward, 50),
                'difficulty_level', COALESCE(ct.difficulty_level, 'basic'),
                'language_code', COALESCE(ct.language_code, 'EN'),
                'completion_criteria', COALESCE(ct.completion_criteria, '{}'::jsonb),
                'video_settings', COALESCE(ct.video_settings, '{}'::jsonb),
                'pdf_settings', COALESCE(ct.pdf_settings, '{}'::jsonb),
                'quiz_settings', COALESCE(ct.quiz_settings, '{}'::jsonb),
                'slides_json', COALESCE(ct.slides_json, '[]'::jsonb),
                'images_json', COALESCE(ct.images_json, '[]'::jsonb),
                'interactive_config', COALESCE(ct.interactive_config, '{}'::jsonb),
                'learning_outcomes', COALESCE(ct.learning_outcomes, '[]'::jsonb),
                'key_takeaways', COALESCE(ct.key_takeaways, '[]'::jsonb),
                'rich_content_json', COALESCE(ct.rich_content_json, '{}'::jsonb),
                'allow_comments', COALESCE(ct.allow_comments, TRUE),
                'allow_notes', COALESCE(ct.allow_notes, TRUE),
                'allow_bookmarks', COALESCE(ct.allow_bookmarks, TRUE),
                'allow_downloads', COALESCE(ct.allow_downloads, TRUE),
                'is_free_preview', COALESCE(ct.is_free_preview, FALSE),
                'award_xp', COALESCE(ct.award_xp, TRUE),
                'track_completion', COALESCE(ct.track_completion, TRUE),
                'is_active', COALESCE(ct.is_active, TRUE),
                'is_published', COALESCE(ct.is_published, TRUE),
                'unlock_after_topic_id', ct.unlock_after_topic_id
            ) ORDER BY ct.topic_order ASC, ct.created_at ASC)
            FROM public.course_topics ct
            WHERE ct.chapter_id = ch.id AND ct.deleted_at IS NULL
        ), '[]'::jsonb)
    ) ORDER BY ch.chapter_order ASC, ch.created_at ASC), '[]'::jsonb)
    INTO v_chapters
    FROM public.course_chapters ch
    WHERE ch.course_id = p_course_id AND ch.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id, 'title', r.title, 'description', COALESCE(r.description, ''),
        'resource_type', r.resource_type, 'file_url', COALESCE(r.file_url, r.external_url),
        'file_name', COALESCE(r.file_name, ''), 'file_size_bytes', COALESCE(r.file_size_bytes, 0),
        'is_downloadable', r.is_downloadable, 'is_published', r.is_published,
        'chapter_id', r.chapter_id, 'topic_id', r.topic_id, 'created_at', r.created_at
    ) ORDER BY r.sort_order, r.created_at DESC), '[]'::jsonb)
    INTO v_resources
    FROM public.lms_course_resources r
    WHERE r.course_id = p_course_id AND r.school_id = p_school_id AND r.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', v.id,
        'version_number', v.version_number,
        'publication_status', v.publication_status,
        'change_summary', COALESCE(v.change_summary, 'Course Snapshot'),
        'created_by_name', COALESCE(pr.full_name, 'Author'),
        'created_at', v.created_at,
        'published_at', v.published_at
    ) ORDER BY v.version_number DESC), '[]'::jsonb)
    INTO v_versions
    FROM public.lms_course_versions v
    LEFT JOIN public.profiles pr ON pr.id = v.created_by
    WHERE v.course_id = p_course_id AND v.school_id = p_school_id;

    v_checklist := jsonb_build_object(
        'has_title', LENGTH(TRIM(COALESCE(v_c.title, ''))) >= 3,
        'has_description', LENGTH(TRIM(COALESCE(v_c.description, ''))) >= 10,
        'has_subject', COALESCE(v_c.academic_subject_id, v_c.subject_id) IS NOT NULL,
        'has_thumbnail', COALESCE(TRIM(v_c.thumbnail_url), '') <> '',
        'has_objectives', COALESCE(jsonb_array_length(COALESCE(v_c.learning_objectives, '[]'::jsonb)), 0) > 0,
        'has_modules', v_mod_cnt > 0,
        'has_lessons', v_les_cnt > 0,
        'empty_lessons_count', v_empty_les,
        'can_publish', (LENGTH(TRIM(COALESCE(v_c.title, ''))) >= 3 AND v_mod_cnt > 0 AND v_les_cnt > 0)
    );

    RETURN jsonb_build_object(
        'course', jsonb_build_object(
            'id', v_c.id,
            'course_code', COALESCE(v_c.course_code, ''),
            'title', v_c.title,
            'short_description', COALESCE(v_c.short_description, ''),
            'description', COALESCE(v_c.description, ''),
            'thumbnail_url', COALESCE(v_c.thumbnail_url, ''),
            'banner_url', COALESCE(v_c.banner_url, ''),
            'subject_id', COALESCE(v_c.academic_subject_id, v_c.subject_id),
            'subject_name', v_c.subject_name,
            'class_id', v_c.class_id,
            'class_name', v_c.class_name,
            'section_id', v_c.section_id,
            'section_name', v_c.section_name,
            'academic_session', COALESCE(v_c.academic_session, '2026-27'),
            'department_code', v_c.department_code,
            'category_code', COALESCE(v_c.category_code, 'SCIENCE'),
            'difficulty_level', COALESCE(v_c.difficulty_level, 'basic'),
            'language_code', COALESCE(v_c.language_code, 'EN'),
            'learning_mode', COALESCE(v_c.learning_mode, 'general'),
            'visibility', COALESCE(v_c.visibility, 'PUBLIC'),
            'publication_status', COALESCE(v_c.publication_status, 'draft'),
            'is_featured', COALESCE(v_c.is_featured, FALSE),
            'instructor_id', v_c.teacher_id,
            'instructor_name', v_c.instructor_name,
            'extra_instructor_ids', COALESCE(to_jsonb(v_c.extra_instructor_ids), '[]'::jsonb),
            'applicable_class_ids', COALESCE(to_jsonb(v_c.applicable_class_ids), '[]'::jsonb),
            'applicable_section_ids', COALESCE(to_jsonb(v_c.applicable_section_ids), '[]'::jsonb),
            'estimated_duration_minutes', COALESCE(NULLIF(v_c.estimated_duration_minutes, 0), 60),
            'xp_reward', COALESCE(v_c.xp_reward, 250),
            'learning_objectives', COALESCE(v_c.learning_objectives, '[]'::jsonb),
            'prerequisites', COALESCE(v_c.prerequisites, '[]'::jsonb),
            'completion_criteria', COALESCE(v_c.completion_criteria, '{}'::jsonb),
            'tags', COALESCE(to_jsonb(v_c.tags), '[]'::jsonb),
            'allow_discussions', COALESCE(v_c.allow_discussions, TRUE),
            'allow_qa', COALESCE(v_c.allow_qa, TRUE),
            'allow_bookmarks', COALESCE(v_c.allow_bookmarks, TRUE),
            'allow_notes', COALESCE(v_c.allow_notes, TRUE),
            'allow_downloads', COALESCE(v_c.allow_downloads, TRUE),
            'enable_certificates', COALESCE(v_c.enable_certificates, FALSE),
            'enable_feedback', COALESCE(v_c.enable_feedback, TRUE),
            'enable_ratings', COALESCE(v_c.enable_ratings, TRUE),
            'enable_announcements', COALESCE(v_c.enable_announcements, TRUE),
            'enrollment_start_date', v_c.enrollment_start_date,
            'enrollment_end_date', v_c.enrollment_end_date,
            'scheduled_publish_at', v_c.scheduled_publish_at,
            'current_version_number', COALESCE(v_c.current_version_number, 1),
            'published_version_number', COALESCE(v_c.published_version_number, 1),
            'approval_notes', COALESCE(v_c.approval_notes, ''),
            'updated_at', COALESCE(v_c.updated_at, v_c.created_at),
            'created_at', v_c.created_at
        ),
        'chapters', v_chapters,
        'resources', v_resources,
        'versions', v_versions,
        'checklist', v_checklist
    );
END;
$$;


-- 6. Course Lifecycle, Full Save, Duplicate, Review/Approval, Versioning & Bulk Actions
CREATE OR REPLACE FUNCTION public.fn_lms_studio_course_lifecycle(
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
    v_is_reviewer BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) IN ('admin', 'super_admin', 'principal', 'coordinator', 'hod', 'reviewer', 'teacher');
    v_act TEXT := LOWER(COALESCE(p_action, 'save_course_full'));
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_src RECORD;
    v_new_cid UUID;
    v_new_chid UUID;
    v_old_ch RECORD;
    v_old_top RECORD;
    v_ver_id UUID := NULLIF(p_payload->>'version_id', '')::UUID;
    v_ver RECORD;
    v_next_ver INT := 1;
    v_snap JSONB;
    v_mod_cnt INT := 0;
    v_les_cnt INT := 0;
    v_cid_text TEXT;
    v_sub_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_acad_sub_id UUID;
    v_sub_name TEXT;
    v_tags TEXT[];
    v_cls_ids UUID[];
    v_sec_ids UUID[];
    v_inst_ids UUID[];
    v_notify_students JSONB := '[]'::jsonb;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff privileges required';
    END IF;

    IF v_act = 'save_course_full' THEN
        v_acad_sub_id := NULL;
        IF v_sub_id IS NOT NULL THEN
            SELECT id, name INTO v_acad_sub_id, v_sub_name FROM public.academic_subjects WHERE id = v_sub_id LIMIT 1;
            IF v_sub_name IS NOT NULL THEN
                INSERT INTO public.subjects (id, school_id, name) VALUES (v_sub_id, p_school_id, v_sub_name) ON CONFLICT (id) DO NOTHING;
            ELSE
                SELECT name INTO v_sub_name FROM public.subjects WHERE id = v_sub_id LIMIT 1;
                IF v_sub_name IS NOT NULL THEN
                    SELECT id INTO v_acad_sub_id
                    FROM public.academic_subjects
                    WHERE school_id = p_school_id AND LOWER(TRIM(name)) = LOWER(TRIM(v_sub_name))
                    LIMIT 1;
                ELSE
                    v_sub_id := NULL;
                END IF;
            END IF;
        END IF;

        IF p_payload ? 'tags' AND jsonb_typeof(p_payload->'tags') = 'array' THEN
            SELECT COALESCE(array_agg(x), '{}'::text[]) INTO v_tags FROM jsonb_array_elements_text(p_payload->'tags') x;
        END IF;
        IF p_payload ? 'applicable_class_ids' AND jsonb_typeof(p_payload->'applicable_class_ids') = 'array' THEN
            SELECT COALESCE(array_agg(x::UUID), '{}'::uuid[]) INTO v_cls_ids FROM jsonb_array_elements_text(p_payload->'applicable_class_ids') x WHERE x <> '';
        END IF;
        IF p_payload ? 'applicable_section_ids' AND jsonb_typeof(p_payload->'applicable_section_ids') = 'array' THEN
            SELECT COALESCE(array_agg(x::UUID), '{}'::uuid[]) INTO v_sec_ids FROM jsonb_array_elements_text(p_payload->'applicable_section_ids') x WHERE x <> '';
        END IF;
        IF p_payload ? 'extra_instructor_ids' AND jsonb_typeof(p_payload->'extra_instructor_ids') = 'array' THEN
            SELECT COALESCE(array_agg(x::UUID), '{}'::uuid[]) INTO v_inst_ids FROM jsonb_array_elements_text(p_payload->'extra_instructor_ids') x WHERE x <> '';
        END IF;

        IF v_course_id IS NULL THEN
            INSERT INTO public.courses (
                school_id, subject_id, academic_subject_id, class_id, section_id, teacher_id,
                course_code, title, short_description, description, thumbnail_url, banner_url,
                academic_session, department_code, learning_mode, category_code, difficulty_level,
                language_code, visibility, publication_status, is_featured, estimated_duration_minutes,
                xp_reward, learning_objectives, prerequisites, completion_criteria,
                tags, applicable_class_ids, applicable_section_ids, extra_instructor_ids,
                allow_discussions, allow_qa, allow_bookmarks, allow_notes, allow_downloads,
                enable_certificates, enable_feedback, enable_ratings, enable_announcements,
                enrollment_start_date, enrollment_end_date, status, created_by
            )
            VALUES (
                p_school_id, v_sub_id, v_acad_sub_id, NULLIF(p_payload->>'class_id', '')::UUID, NULLIF(p_payload->>'section_id', '')::UUID,
                COALESCE(NULLIF(p_payload->>'instructor_id', '')::UUID, p_actor_id),
                COALESCE(NULLIF(TRIM(p_payload->>'course_code'), ''), 'LMS-' || UPPER(LEFT(gen_random_uuid()::TEXT, 6))),
                COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), 'Untitled Course'),
                p_payload->>'short_description',
                COALESCE(p_payload->>'description', ''),
                NULLIF(TRIM(p_payload->>'thumbnail_url'), ''),
                NULLIF(TRIM(p_payload->>'banner_url'), ''),
                COALESCE(NULLIF(TRIM(p_payload->>'academic_session'), ''), '2026-27'),
                NULLIF(TRIM(p_payload->>'department_code'), ''),
                COALESCE(NULLIF(LOWER(p_payload->>'learning_mode'), ''), 'general'),
                COALESCE(NULLIF(UPPER(p_payload->>'category_code'), ''), 'SCIENCE'),
                COALESCE(NULLIF(LOWER(p_payload->>'difficulty_level'), ''), 'basic'),
                COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), 'EN'),
                COALESCE(NULLIF(UPPER(p_payload->>'visibility'), ''), 'PUBLIC'),
                COALESCE(NULLIF(LOWER(p_payload->>'publication_status'), ''), 'draft'),
                COALESCE((p_payload->>'is_featured')::BOOLEAN, FALSE),
                COALESCE((p_payload->>'estimated_duration_minutes')::INT, 60),
                COALESCE((p_payload->>'xp_reward')::INT, 250),
                COALESCE(p_payload->'learning_objectives', '[]'::jsonb),
                COALESCE(p_payload->'prerequisites', '[]'::jsonb),
                COALESCE(p_payload->'completion_criteria', '{"min_completion_pct":100,"require_quizzes":true}'::jsonb),
                COALESCE(v_tags, '{}'::text[]),
                COALESCE(v_cls_ids, '{}'::uuid[]),
                COALESCE(v_sec_ids, '{}'::uuid[]),
                COALESCE(v_inst_ids, '{}'::uuid[]),
                COALESCE((p_payload->>'allow_discussions')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'allow_qa')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'allow_bookmarks')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'allow_notes')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'allow_downloads')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'enable_certificates')::BOOLEAN, FALSE),
                COALESCE((p_payload->>'enable_feedback')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'enable_ratings')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'enable_announcements')::BOOLEAN, TRUE),
                NULLIF(p_payload->>'enrollment_start_date', '')::TIMESTAMPTZ,
                NULLIF(p_payload->>'enrollment_end_date', '')::TIMESTAMPTZ,
                'active', p_actor_id
            )
            RETURNING id INTO v_course_id;

            PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'create', 'lms_course', p_payload->>'title', 'Created new LMS course');
        ELSE
            UPDATE public.courses
            SET title = COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), title),
                course_code = COALESCE(NULLIF(TRIM(p_payload->>'course_code'), ''), course_code),
                short_description = CASE WHEN p_payload ? 'short_description' THEN p_payload->>'short_description' ELSE short_description END,
                description = COALESCE(p_payload->>'description', description),
                thumbnail_url = CASE WHEN p_payload ? 'thumbnail_url' THEN NULLIF(TRIM(p_payload->>'thumbnail_url'), '') ELSE thumbnail_url END,
                banner_url = CASE WHEN p_payload ? 'banner_url' THEN NULLIF(TRIM(p_payload->>'banner_url'), '') ELSE banner_url END,
                subject_id = COALESCE(v_sub_id, subject_id),
                academic_subject_id = CASE WHEN v_sub_id IS NOT NULL THEN COALESCE(v_acad_sub_id, academic_subject_id) ELSE academic_subject_id END,
                class_id = CASE WHEN p_payload ? 'class_id' THEN NULLIF(p_payload->>'class_id', '')::UUID ELSE class_id END,
                section_id = CASE WHEN p_payload ? 'section_id' THEN NULLIF(p_payload->>'section_id', '')::UUID ELSE section_id END,
                teacher_id = COALESCE(NULLIF(p_payload->>'instructor_id', '')::UUID, teacher_id),
                academic_session = COALESCE(NULLIF(TRIM(p_payload->>'academic_session'), ''), academic_session),
                department_code = CASE WHEN p_payload ? 'department_code' THEN NULLIF(TRIM(p_payload->>'department_code'), '') ELSE department_code END,
                learning_mode = COALESCE(NULLIF(LOWER(p_payload->>'learning_mode'), ''), learning_mode),
                category_code = COALESCE(NULLIF(UPPER(p_payload->>'category_code'), ''), category_code),
                difficulty_level = COALESCE(NULLIF(LOWER(p_payload->>'difficulty_level'), ''), difficulty_level),
                language_code = COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), language_code),
                visibility = COALESCE(NULLIF(UPPER(p_payload->>'visibility'), ''), visibility),
                publication_status = COALESCE(NULLIF(LOWER(p_payload->>'publication_status'), ''), publication_status),
                is_featured = COALESCE((p_payload->>'is_featured')::BOOLEAN, is_featured),
                estimated_duration_minutes = COALESCE((p_payload->>'estimated_duration_minutes')::INT, estimated_duration_minutes),
                xp_reward = COALESCE((p_payload->>'xp_reward')::INT, xp_reward),
                learning_objectives = COALESCE(p_payload->'learning_objectives', learning_objectives),
                prerequisites = COALESCE(p_payload->'prerequisites', prerequisites),
                completion_criteria = COALESCE(p_payload->'completion_criteria', completion_criteria),
                tags = COALESCE(v_tags, tags),
                applicable_class_ids = COALESCE(v_cls_ids, applicable_class_ids),
                applicable_section_ids = COALESCE(v_sec_ids, applicable_section_ids),
                extra_instructor_ids = COALESCE(v_inst_ids, extra_instructor_ids),
                allow_discussions = COALESCE((p_payload->>'allow_discussions')::BOOLEAN, allow_discussions),
                allow_qa = COALESCE((p_payload->>'allow_qa')::BOOLEAN, allow_qa),
                allow_bookmarks = COALESCE((p_payload->>'allow_bookmarks')::BOOLEAN, allow_bookmarks),
                allow_notes = COALESCE((p_payload->>'allow_notes')::BOOLEAN, allow_notes),
                allow_downloads = COALESCE((p_payload->>'allow_downloads')::BOOLEAN, allow_downloads),
                enable_certificates = COALESCE((p_payload->>'enable_certificates')::BOOLEAN, enable_certificates),
                enable_feedback = COALESCE((p_payload->>'enable_feedback')::BOOLEAN, enable_feedback),
                enable_ratings = COALESCE((p_payload->>'enable_ratings')::BOOLEAN, enable_ratings),
                enable_announcements = COALESCE((p_payload->>'enable_announcements')::BOOLEAN, enable_announcements),
                current_version_number = COALESCE(current_version_number, 1) + CASE WHEN COALESCE((p_payload->>'save_version')::BOOLEAN, FALSE) THEN 1 ELSE 0 END,
                updated_by = p_actor_id,
                updated_at = NOW()
            WHERE id = v_course_id AND school_id = p_school_id AND deleted_at IS NULL;
            IF NOT FOUND THEN RAISE EXCEPTION 'NOT_FOUND: Course not found'; END IF;

            PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'update', 'lms_course', COALESCE(p_payload->>'title', v_course_id::TEXT), 'Updated course details & settings');
        END IF;

        IF COALESCE((p_payload->>'save_version')::BOOLEAN, FALSE) THEN
            v_snap := public.fn_lms_studio_course_workspace(p_school_id, p_actor_id, p_actor_role, v_course_id);
            SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_next_ver FROM public.lms_course_versions WHERE course_id = v_course_id;
            INSERT INTO public.lms_course_versions (school_id, course_id, version_number, publication_status, snapshot_json, change_summary, created_by)
            VALUES (p_school_id, v_course_id, v_next_ver, COALESCE(p_payload->>'publication_status', 'draft'), v_snap, COALESCE(p_payload->>'change_summary', 'Saved Studio snapshot v' || v_next_ver), p_actor_id);
        END IF;

        RETURN jsonb_build_object('success', TRUE, 'course_id', v_course_id);

    ELSIF v_act = 'duplicate_course' THEN
        SELECT * INTO v_src FROM public.courses WHERE id = v_course_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_src.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Source course not found'; END IF;

        v_new_cid := gen_random_uuid();
        INSERT INTO public.courses (
            id, school_id, subject_id, academic_subject_id, class_id, section_id, teacher_id,
            course_code, title, short_description, description, thumbnail_url, banner_url,
            academic_session, department_code, learning_mode, category_code, difficulty_level,
            language_code, visibility, publication_status, is_featured, estimated_duration_minutes,
            xp_reward, learning_objectives, prerequisites, completion_criteria, tags,
            allow_discussions, allow_qa, allow_bookmarks, allow_notes, allow_downloads,
            status, created_by
        )
        VALUES (
            v_new_cid, p_school_id, v_src.subject_id, v_src.academic_subject_id, v_src.class_id, v_src.section_id, p_actor_id,
            COALESCE(v_src.course_code, 'LMS') || '-COPY-' || UPPER(LEFT(v_new_cid::TEXT, 4)),
            v_src.title || ' (Copy)',
            v_src.short_description, v_src.description, v_src.thumbnail_url, v_src.banner_url,
            v_src.academic_session, v_src.department_code, v_src.learning_mode, v_src.category_code, v_src.difficulty_level,
            v_src.language_code, v_src.visibility, 'draft', FALSE, v_src.estimated_duration_minutes,
            v_src.xp_reward, v_src.learning_objectives, v_src.prerequisites, v_src.completion_criteria, v_src.tags,
            v_src.allow_discussions, v_src.allow_qa, v_src.allow_bookmarks, v_src.allow_notes, v_src.allow_downloads,
            'active', p_actor_id
        );

        FOR v_old_ch IN SELECT * FROM public.course_chapters WHERE course_id = v_course_id AND deleted_at IS NULL ORDER BY chapter_order LOOP
            v_new_chid := gen_random_uuid();
            INSERT INTO public.course_chapters (id, school_id, course_id, title, module_code, description, chapter_order, xp_reward, estimated_duration_minutes, is_published, learning_objectives, created_by)
            VALUES (v_new_chid, p_school_id, v_new_cid, v_old_ch.title, v_old_ch.module_code, v_old_ch.description, v_old_ch.chapter_order, v_old_ch.xp_reward, v_old_ch.estimated_duration_minutes, v_old_ch.is_published, v_old_ch.learning_objectives, p_actor_id);

            FOR v_old_top IN SELECT * FROM public.course_topics WHERE chapter_id = v_old_ch.id AND deleted_at IS NULL ORDER BY topic_order LOOP
                INSERT INTO public.course_topics (
                    school_id, course_id, chapter_id, title, topic_order, summary, lesson_type,
                    content, media_url, media_duration_seconds, thumbnail_url, captions_url,
                    diagram_url, diagram_caption, exam_id, xp_reward, completion_criteria,
                    slides_json, images_json, interactive_config, learning_outcomes, key_takeaways,
                    video_settings, pdf_settings, quiz_settings, is_published, created_by
                )
                VALUES (
                    p_school_id, v_new_cid, v_new_chid, v_old_top.title, v_old_top.topic_order, v_old_top.summary, v_old_top.lesson_type,
                    v_old_top.content, v_old_top.media_url, v_old_top.media_duration_seconds, v_old_top.thumbnail_url, v_old_top.captions_url,
                    v_old_top.diagram_url, v_old_top.diagram_caption, v_old_top.exam_id, v_old_top.xp_reward, v_old_top.completion_criteria,
                    v_old_top.slides_json, v_old_top.images_json, v_old_top.interactive_config, v_old_top.learning_outcomes, v_old_top.key_takeaways,
                    v_old_top.video_settings, v_old_top.pdf_settings, v_old_top.quiz_settings, v_old_top.is_published, p_actor_id
                );
            END LOOP;
        END LOOP;

        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'duplicate', 'lms_course', v_src.title, 'Duplicated course including modules and lessons');
        RETURN jsonb_build_object('success', TRUE, 'course_id', v_new_cid);

    ELSIF v_act = 'submit_review' THEN
        SELECT COUNT(*)::INT INTO v_mod_cnt FROM public.course_chapters WHERE course_id = v_course_id AND deleted_at IS NULL;
        SELECT COUNT(*)::INT INTO v_les_cnt FROM public.course_topics WHERE course_id = v_course_id AND deleted_at IS NULL;
        IF v_mod_cnt = 0 OR v_les_cnt = 0 THEN
            RAISE EXCEPTION 'INVALID_INPUT: Add at least 1 module and 1 lesson before submitting for review';
        END IF;
        UPDATE public.courses SET publication_status = 'pending_approval', approval_notes = p_payload->>'notes', updated_by = p_actor_id, updated_at = NOW()
        WHERE id = v_course_id AND school_id = p_school_id AND deleted_at IS NULL;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'submit_review', 'lms_course', v_course_id::TEXT, 'Submitted course for approval review');
        RETURN jsonb_build_object('success', TRUE, 'publication_status', 'pending_approval');

    ELSIF v_act IN ('approve_course', 'publish_course', 'schedule_publish', 'request_changes', 'reject_course', 'unpublish_course', 'archive_course', 'restore_course') THEN
        IF v_act IN ('approve_course', 'reject_course', 'request_changes') AND NOT v_is_reviewer THEN
            RAISE EXCEPTION 'ACCESS_DENIED: Reviewer or Administrator role required for approval action';
        END IF;

        SELECT * INTO v_src FROM public.courses WHERE id = v_course_id AND school_id = p_school_id AND deleted_at IS NULL;
        IF v_src.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Course not found'; END IF;

        IF v_act IN ('publish_course', 'schedule_publish') THEN
            SELECT COUNT(*)::INT INTO v_mod_cnt FROM public.course_chapters WHERE course_id = v_course_id AND deleted_at IS NULL;
            SELECT COUNT(*)::INT INTO v_les_cnt FROM public.course_topics WHERE course_id = v_course_id AND deleted_at IS NULL;
            IF LENGTH(TRIM(COALESCE(v_src.title, ''))) < 3 OR v_mod_cnt = 0 OR v_les_cnt = 0 THEN
                RAISE EXCEPTION 'INVALID_INPUT: Publication checklist incomplete (requires title, module & at least 1 lesson)';
            END IF;
            -- Save version snapshot automatically on publish
            v_snap := public.fn_lms_studio_course_workspace(p_school_id, p_actor_id, p_actor_role, v_course_id);
            SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_next_ver FROM public.lms_course_versions WHERE course_id = v_course_id;
            INSERT INTO public.lms_course_versions (school_id, course_id, version_number, publication_status, snapshot_json, change_summary, created_by, published_at)
            VALUES (p_school_id, v_course_id, v_next_ver, CASE WHEN v_act = 'schedule_publish' THEN 'scheduled' ELSE 'published' END, v_snap, COALESCE(p_payload->>'notes', 'Published course version ' || v_next_ver), p_actor_id, NOW());
        END IF;

        UPDATE public.courses
        SET publication_status = CASE v_act
                WHEN 'approve_course' THEN 'approved'
                WHEN 'publish_course' THEN 'published'
                WHEN 'schedule_publish' THEN 'scheduled'
                WHEN 'request_changes' THEN 'changes_requested'
                WHEN 'reject_course' THEN 'draft'
                WHEN 'unpublish_course' THEN 'unpublished'
                WHEN 'archive_course' THEN 'archived'
                WHEN 'restore_course' THEN 'draft'
            END,
            approved_by = CASE WHEN v_act IN ('approve_course', 'publish_course') THEN p_actor_id ELSE approved_by END,
            approved_at = CASE WHEN v_act IN ('approve_course', 'publish_course') THEN NOW() ELSE approved_at END,
            published_at = CASE WHEN v_act = 'publish_course' THEN NOW() ELSE published_at END,
            published_version_number = CASE WHEN v_act = 'publish_course' THEN v_next_ver ELSE published_version_number END,
            current_version_number = CASE WHEN v_act IN ('publish_course', 'schedule_publish') THEN v_next_ver ELSE current_version_number END,
            scheduled_publish_at = CASE WHEN v_act = 'schedule_publish' THEN NULLIF(p_payload->>'scheduled_at', '')::TIMESTAMPTZ ELSE scheduled_publish_at END,
            approval_notes = COALESCE(NULLIF(p_payload->>'notes', ''), approval_notes),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_course_id AND school_id = p_school_id AND deleted_at IS NULL;

        IF v_act = 'publish_course' THEN
            SELECT COALESCE(jsonb_agg(DISTINCT sca.student_id), '[]'::jsonb) INTO v_notify_students
            FROM public.student_class_assignments sca
            WHERE sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
              AND (v_src.class_id IS NULL OR sca.class_id = v_src.class_id);
        END IF;

        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, v_act, 'lms_course', COALESCE(v_src.title, v_course_id::TEXT), COALESCE(p_payload->>'notes', 'Workflow status transitioned: ' || v_act));
        RETURN jsonb_build_object('success', TRUE, 'action', v_act, 'notify_student_ids', v_notify_students);

    ELSIF v_act = 'bulk_action' THEN
        FOR v_cid_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'course_ids', '[]'::jsonb)) LOOP
            UPDATE public.courses
            SET publication_status = CASE LOWER(COALESCE(p_payload->>'bulk_op', 'archive'))
                    WHEN 'publish' THEN 'published'
                    WHEN 'unpublish' THEN 'unpublished'
                    WHEN 'archive' THEN 'archived'
                    WHEN 'restore' THEN 'draft'
                    ELSE publication_status
                END,
                visibility = COALESCE(NULLIF(UPPER(p_payload->>'visibility'), ''), visibility),
                teacher_id = COALESCE(NULLIF(p_payload->>'instructor_id', '')::UUID, teacher_id),
                updated_by = p_actor_id,
                updated_at = NOW()
            WHERE id = v_cid_text::UUID AND school_id = p_school_id AND deleted_at IS NULL;
        END LOOP;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'bulk_' || COALESCE(p_payload->>'bulk_op', 'update'), 'lms_course', 'Bulk Selection', 'Executed bulk action on selected courses');
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'restore_version' THEN
        SELECT * INTO v_ver FROM public.lms_course_versions WHERE id = v_ver_id AND school_id = p_school_id LIMIT 1;
        IF v_ver.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Version not found'; END IF;
        UPDATE public.courses
        SET title = COALESCE(v_ver.snapshot_json->'course'->>'title', title),
            description = COALESCE(v_ver.snapshot_json->'course'->>'description', description),
            learning_objectives = COALESCE(v_ver.snapshot_json->'course'->'learning_objectives', learning_objectives),
            xp_reward = COALESCE((v_ver.snapshot_json->'course'->>'xp_reward')::INT, xp_reward),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_ver.course_id AND school_id = p_school_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'restore_version', 'lms_course', v_ver.course_id::TEXT, 'Restored version #' || v_ver.version_number);
        RETURN jsonb_build_object('success', TRUE, 'restored_version', v_ver.version_number);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported lifecycle action %', v_act;
END;
$$;


-- 7. Curriculum Builder & Rich 7-Type Lesson Operations (Atomic & Progress-Safe)
CREATE OR REPLACE FUNCTION public.fn_lms_studio_curriculum_ops(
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
    v_act TEXT := LOWER(COALESCE(p_action, 'save_lesson_full'));
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_chapter_id UUID := NULLIF(p_payload->>'chapter_id', '')::UUID;
    v_topic_id UUID := NULLIF(p_payload->>'topic_id', '')::UUID;
    v_id UUID;
    v_order INT := 1;
    v_elem TEXT;
    v_i INT := 1;
    v_src RECORD;
    v_src_ch RECORD;
    v_src_top RECORD;
    v_new_chid UUID;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act IN ('create_chapter', 'update_chapter') THEN
        IF v_chapter_id IS NULL THEN
            SELECT COALESCE(MAX(chapter_order), 0) + 1 INTO v_order FROM public.course_chapters WHERE course_id = v_course_id AND deleted_at IS NULL;
            INSERT INTO public.course_chapters (
                school_id, course_id, title, module_code, description, chapter_order,
                estimated_duration_minutes, xp_reward, is_published, is_locked,
                is_prerequisite, unlock_after_chapter_id, visibility, learning_objectives, status, created_by
            )
            VALUES (
                p_school_id, v_course_id,
                TRIM(p_payload->>'title'),
                COALESCE(NULLIF(TRIM(p_payload->>'module_code'), ''), 'MOD-' || v_order),
                COALESCE(p_payload->>'description', ''),
                COALESCE((p_payload->>'chapter_order')::INT, v_order),
                COALESCE((p_payload->>'estimated_duration_minutes')::INT, 30),
                COALESCE((p_payload->>'xp_reward')::INT, 100),
                COALESCE((p_payload->>'is_published')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'is_locked')::BOOLEAN, FALSE),
                COALESCE((p_payload->>'is_prerequisite')::BOOLEAN, FALSE),
                NULLIF(p_payload->>'unlock_after_chapter_id', '')::UUID,
                COALESCE(NULLIF(UPPER(p_payload->>'visibility'), ''), 'VISIBLE'),
                COALESCE(p_payload->'learning_objectives', '[]'::jsonb),
                COALESCE(NULLIF(LOWER(p_payload->>'status'), ''), 'active'),
                p_actor_id
            )
            RETURNING id INTO v_id;
            PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'create_module', 'lms_module', p_payload->>'title', 'Added course module');
            RETURN jsonb_build_object('success', TRUE, 'chapter_id', v_id);
        ELSE
            UPDATE public.course_chapters
            SET title = COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), title),
                module_code = COALESCE(NULLIF(TRIM(p_payload->>'module_code'), ''), module_code),
                description = COALESCE(p_payload->>'description', description),
                chapter_order = COALESCE((p_payload->>'chapter_order')::INT, chapter_order),
                estimated_duration_minutes = COALESCE((p_payload->>'estimated_duration_minutes')::INT, estimated_duration_minutes),
                xp_reward = COALESCE((p_payload->>'xp_reward')::INT, xp_reward),
                is_published = COALESCE((p_payload->>'is_published')::BOOLEAN, is_published),
                is_locked = COALESCE((p_payload->>'is_locked')::BOOLEAN, is_locked),
                is_prerequisite = COALESCE((p_payload->>'is_prerequisite')::BOOLEAN, is_prerequisite),
                unlock_after_chapter_id = CASE WHEN p_payload ? 'unlock_after_chapter_id' THEN NULLIF(p_payload->>'unlock_after_chapter_id', '')::UUID ELSE unlock_after_chapter_id END,
                visibility = COALESCE(NULLIF(UPPER(p_payload->>'visibility'), ''), visibility),
                learning_objectives = COALESCE(p_payload->'learning_objectives', learning_objectives),
                status = COALESCE(NULLIF(LOWER(p_payload->>'status'), ''), status),
                updated_by = p_actor_id,
                updated_at = NOW()
            WHERE id = v_chapter_id AND school_id = p_school_id AND deleted_at IS NULL;
            PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'update_module', 'lms_module', p_payload->>'title', 'Updated course module');
            RETURN jsonb_build_object('success', TRUE, 'chapter_id', v_chapter_id);
        END IF;

    ELSIF v_act = 'delete_chapter' THEN
        UPDATE public.course_topics SET deleted_at = NOW(), updated_by = p_actor_id WHERE chapter_id = v_chapter_id AND school_id = p_school_id;
        UPDATE public.course_chapters SET deleted_at = NOW(), updated_by = p_actor_id WHERE id = v_chapter_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'duplicate_chapter' THEN
        SELECT * INTO v_src_ch FROM public.course_chapters WHERE id = v_chapter_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_src_ch.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Module not found'; END IF;
        SELECT COALESCE(MAX(chapter_order), 0) + 1 INTO v_order FROM public.course_chapters WHERE course_id = v_src_ch.course_id AND deleted_at IS NULL;
        v_new_chid := gen_random_uuid();
        INSERT INTO public.course_chapters (id, school_id, course_id, title, module_code, description, chapter_order, xp_reward, estimated_duration_minutes, is_published, learning_objectives, created_by)
        VALUES (v_new_chid, p_school_id, v_src_ch.course_id, v_src_ch.title || ' (Copy)', COALESCE(v_src_ch.module_code, 'MOD') || '-C', v_src_ch.description, v_order, v_src_ch.xp_reward, v_src_ch.estimated_duration_minutes, v_src_ch.is_published, v_src_ch.learning_objectives, p_actor_id);

        FOR v_src_top IN SELECT * FROM public.course_topics WHERE chapter_id = v_chapter_id AND deleted_at IS NULL ORDER BY topic_order LOOP
            INSERT INTO public.course_topics (school_id, course_id, chapter_id, title, topic_order, summary, lesson_type, content, media_url, media_duration_seconds, thumbnail_url, exam_id, xp_reward, completion_criteria, slides_json, interactive_config, is_published, created_by)
            VALUES (p_school_id, v_src_ch.course_id, v_new_chid, v_src_top.title, v_src_top.topic_order, v_src_top.summary, v_src_top.lesson_type, v_src_top.content, v_src_top.media_url, v_src_top.media_duration_seconds, v_src_top.thumbnail_url, v_src_top.exam_id, v_src_top.xp_reward, v_src_top.completion_criteria, v_src_top.slides_json, v_src_top.interactive_config, v_src_top.is_published, p_actor_id);
        END LOOP;
        RETURN jsonb_build_object('success', TRUE, 'chapter_id', v_new_chid);

    ELSIF v_act = 'reorder_chapters' THEN
        FOR v_elem IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'chapter_ids', '[]'::jsonb)) LOOP
            UPDATE public.course_chapters SET chapter_order = v_i, updated_at = NOW() WHERE id = v_elem::UUID AND school_id = p_school_id;
            v_i := v_i + 1;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'save_lesson_full' THEN
        IF v_course_id IS NULL AND v_chapter_id IS NOT NULL THEN
            SELECT course_id INTO v_course_id FROM public.course_chapters WHERE id = v_chapter_id LIMIT 1;
        END IF;

        IF v_topic_id IS NULL THEN
            SELECT COALESCE(MAX(topic_order), 0) + 1 INTO v_order FROM public.course_topics WHERE chapter_id = v_chapter_id AND deleted_at IS NULL;
            INSERT INTO public.course_topics (
                school_id, course_id, chapter_id, title, lesson_code, topic_order, summary, lesson_type,
                content, rich_content_json, media_url, media_duration_seconds, thumbnail_url, captions_url,
                diagram_url, diagram_caption, exam_id, homework_id, xp_reward, difficulty_level, language_code,
                completion_criteria, video_settings, pdf_settings, quiz_settings,
                slides_json, images_json, interactive_config, learning_outcomes, key_takeaways,
                allow_comments, allow_notes, allow_bookmarks, allow_downloads, is_free_preview,
                award_xp, track_completion, is_active, is_published, unlock_after_topic_id, document_id, created_by
            )
            VALUES (
                p_school_id, v_course_id, v_chapter_id,
                TRIM(p_payload->>'title'),
                COALESCE(NULLIF(TRIM(p_payload->>'lesson_code'), ''), 'LES-' || v_order),
                COALESCE((p_payload->>'topic_order')::INT, v_order),
                COALESCE(p_payload->>'summary', ''),
                COALESCE(NULLIF(LOWER(p_payload->>'lesson_type'), ''), 'text'),
                COALESCE(p_payload->>'content', ''),
                COALESCE(p_payload->'rich_content_json', '{}'::jsonb),
                NULLIF(TRIM(p_payload->>'media_url'), ''),
                GREATEST(60, COALESCE((p_payload->>'media_duration_seconds')::INT, COALESCE((p_payload->>'duration_minutes')::INT, 10) * 60)),
                NULLIF(TRIM(p_payload->>'thumbnail_url'), ''),
                NULLIF(TRIM(p_payload->>'captions_url'), ''),
                NULLIF(TRIM(p_payload->>'diagram_url'), ''),
                NULLIF(TRIM(p_payload->>'diagram_caption'), ''),
                NULLIF(p_payload->>'exam_id', '')::UUID,
                NULLIF(p_payload->>'homework_id', '')::UUID,
                COALESCE((p_payload->>'xp_reward')::INT, 50),
                COALESCE(NULLIF(LOWER(p_payload->>'difficulty_level'), ''), 'basic'),
                COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), 'EN'),
                COALESCE(p_payload->'completion_criteria', '{"min_watch_pct":90,"min_scroll_pct":90}'::jsonb),
                COALESCE(p_payload->'video_settings', '{}'::jsonb),
                COALESCE(p_payload->'pdf_settings', '{}'::jsonb),
                COALESCE(p_payload->'quiz_settings', '{}'::jsonb),
                COALESCE(p_payload->'slides_json', '[]'::jsonb),
                COALESCE(p_payload->'images_json', '[]'::jsonb),
                COALESCE(p_payload->'interactive_config', '{}'::jsonb),
                COALESCE(p_payload->'learning_outcomes', '[]'::jsonb),
                COALESCE(p_payload->'key_takeaways', '[]'::jsonb),
                COALESCE((p_payload->>'allow_comments')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'allow_notes')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'allow_bookmarks')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'allow_downloads')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'is_free_preview')::BOOLEAN, FALSE),
                COALESCE((p_payload->>'award_xp')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'track_completion')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'is_active')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'is_published')::BOOLEAN, TRUE),
                NULLIF(p_payload->>'unlock_after_topic_id', '')::UUID,
                NULLIF(p_payload->>'document_id', '')::UUID,
                p_actor_id
            )
            RETURNING id INTO v_id;
            PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'create_lesson', 'lms_lesson', p_payload->>'title', 'Created ' || COALESCE(p_payload->>'lesson_type', 'text') || ' lesson');
            RETURN jsonb_build_object('success', TRUE, 'topic_id', v_id);
        ELSE
            UPDATE public.course_topics
            SET chapter_id = COALESCE(v_chapter_id, chapter_id),
                title = COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), title),
                lesson_code = COALESCE(NULLIF(TRIM(p_payload->>'lesson_code'), ''), lesson_code),
                topic_order = COALESCE((p_payload->>'topic_order')::INT, topic_order),
                summary = COALESCE(p_payload->>'summary', summary),
                lesson_type = COALESCE(NULLIF(LOWER(p_payload->>'lesson_type'), ''), lesson_type),
                content = COALESCE(p_payload->>'content', content),
                rich_content_json = COALESCE(p_payload->'rich_content_json', rich_content_json),
                media_url = CASE WHEN p_payload ? 'media_url' THEN NULLIF(TRIM(p_payload->>'media_url'), '') ELSE media_url END,
                media_duration_seconds = COALESCE((p_payload->>'media_duration_seconds')::INT, CASE WHEN p_payload ? 'duration_minutes' THEN GREATEST(60, (p_payload->>'duration_minutes')::INT * 60) ELSE media_duration_seconds END),
                thumbnail_url = CASE WHEN p_payload ? 'thumbnail_url' THEN NULLIF(TRIM(p_payload->>'thumbnail_url'), '') ELSE thumbnail_url END,
                captions_url = CASE WHEN p_payload ? 'captions_url' THEN NULLIF(TRIM(p_payload->>'captions_url'), '') ELSE captions_url END,
                diagram_url = CASE WHEN p_payload ? 'diagram_url' THEN NULLIF(TRIM(p_payload->>'diagram_url'), '') ELSE diagram_url END,
                diagram_caption = CASE WHEN p_payload ? 'diagram_caption' THEN NULLIF(TRIM(p_payload->>'diagram_caption'), '') ELSE diagram_caption END,
                exam_id = CASE WHEN p_payload ? 'exam_id' THEN NULLIF(p_payload->>'exam_id', '')::UUID ELSE exam_id END,
                xp_reward = COALESCE((p_payload->>'xp_reward')::INT, xp_reward),
                difficulty_level = COALESCE(NULLIF(LOWER(p_payload->>'difficulty_level'), ''), difficulty_level),
                language_code = COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), language_code),
                completion_criteria = COALESCE(p_payload->'completion_criteria', completion_criteria),
                video_settings = COALESCE(p_payload->'video_settings', video_settings),
                pdf_settings = COALESCE(p_payload->'pdf_settings', pdf_settings),
                quiz_settings = COALESCE(p_payload->'quiz_settings', quiz_settings),
                slides_json = COALESCE(p_payload->'slides_json', slides_json),
                images_json = COALESCE(p_payload->'images_json', images_json),
                interactive_config = COALESCE(p_payload->'interactive_config', interactive_config),
                learning_outcomes = COALESCE(p_payload->'learning_outcomes', learning_outcomes),
                key_takeaways = COALESCE(p_payload->'key_takeaways', key_takeaways),
                allow_comments = COALESCE((p_payload->>'allow_comments')::BOOLEAN, allow_comments),
                allow_notes = COALESCE((p_payload->>'allow_notes')::BOOLEAN, allow_notes),
                allow_bookmarks = COALESCE((p_payload->>'allow_bookmarks')::BOOLEAN, allow_bookmarks),
                allow_downloads = COALESCE((p_payload->>'allow_downloads')::BOOLEAN, allow_downloads),
                is_free_preview = COALESCE((p_payload->>'is_free_preview')::BOOLEAN, is_free_preview),
                award_xp = COALESCE((p_payload->>'award_xp')::BOOLEAN, award_xp),
                track_completion = COALESCE((p_payload->>'track_completion')::BOOLEAN, track_completion),
                is_active = COALESCE((p_payload->>'is_active')::BOOLEAN, is_active),
                is_published = COALESCE((p_payload->>'is_published')::BOOLEAN, is_published),
                unlock_after_topic_id = CASE WHEN p_payload ? 'unlock_after_topic_id' THEN NULLIF(p_payload->>'unlock_after_topic_id', '')::UUID ELSE unlock_after_topic_id END,
                updated_by = p_actor_id,
                updated_at = NOW()
            WHERE id = v_topic_id AND school_id = p_school_id AND deleted_at IS NULL;
            IF NOT FOUND THEN RAISE EXCEPTION 'NOT_FOUND: Lesson not found'; END IF;
            PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'update_lesson', 'lms_lesson', COALESCE(p_payload->>'title', v_topic_id::TEXT), 'Updated lesson without resetting student progress');
            RETURN jsonb_build_object('success', TRUE, 'topic_id', v_topic_id);
        END IF;

    ELSIF v_act = 'duplicate_lesson' THEN
        SELECT * INTO v_src FROM public.course_topics WHERE id = v_topic_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_src.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Lesson not found'; END IF;
        SELECT COALESCE(MAX(topic_order), 0) + 1 INTO v_order FROM public.course_topics WHERE chapter_id = v_src.chapter_id AND deleted_at IS NULL;
        INSERT INTO public.course_topics (school_id, course_id, chapter_id, title, topic_order, summary, lesson_type, content, rich_content_json, media_url, media_duration_seconds, thumbnail_url, captions_url, exam_id, xp_reward, completion_criteria, slides_json, images_json, interactive_config, is_published, created_by)
        VALUES (p_school_id, v_src.course_id, v_src.chapter_id, v_src.title || ' (Copy)', v_order, v_src.summary, v_src.lesson_type, v_src.content, v_src.rich_content_json, v_src.media_url, v_src.media_duration_seconds, v_src.thumbnail_url, v_src.captions_url, v_src.exam_id, v_src.xp_reward, v_src.completion_criteria, v_src.slides_json, v_src.images_json, v_src.interactive_config, FALSE, p_actor_id)
        RETURNING id INTO v_id;
        RETURN jsonb_build_object('success', TRUE, 'topic_id', v_id);

    ELSIF v_act = 'move_lesson' THEN
        SELECT COALESCE(MAX(topic_order), 0) + 1 INTO v_order FROM public.course_topics WHERE chapter_id = v_chapter_id AND deleted_at IS NULL;
        UPDATE public.course_topics SET chapter_id = v_chapter_id, topic_order = COALESCE((p_payload->>'topic_order')::INT, v_order), updated_by = p_actor_id, updated_at = NOW()
        WHERE id = v_topic_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'import_existing_lessons' THEN
        SELECT course_id INTO v_course_id FROM public.course_chapters WHERE id = v_chapter_id LIMIT 1;
        SELECT COALESCE(MAX(topic_order), 0) INTO v_order FROM public.course_topics WHERE chapter_id = v_chapter_id AND deleted_at IS NULL;
        FOR v_elem IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'source_topic_ids', '[]'::jsonb)) LOOP
            SELECT * INTO v_src FROM public.course_topics WHERE id = v_elem::UUID AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
            IF v_src.id IS NOT NULL THEN
                v_order := v_order + 1;
                INSERT INTO public.course_topics (school_id, course_id, chapter_id, title, topic_order, summary, lesson_type, content, rich_content_json, media_url, media_duration_seconds, thumbnail_url, exam_id, xp_reward, completion_criteria, slides_json, interactive_config, is_published, created_by)
                VALUES (p_school_id, v_course_id, v_chapter_id, v_src.title, v_order, v_src.summary, v_src.lesson_type, v_src.content, v_src.rich_content_json, v_src.media_url, v_src.media_duration_seconds, v_src.thumbnail_url, v_src.exam_id, v_src.xp_reward, v_src.completion_criteria, v_src.slides_json, v_src.interactive_config, TRUE, p_actor_id);
            END IF;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'import_curriculum' THEN
        FOR v_src_ch IN SELECT * FROM public.course_chapters WHERE course_id = NULLIF(p_payload->>'source_course_id', '')::UUID AND school_id = p_school_id AND deleted_at IS NULL ORDER BY chapter_order LOOP
            SELECT COALESCE(MAX(chapter_order), 0) + 1 INTO v_order FROM public.course_chapters WHERE course_id = v_course_id AND deleted_at IS NULL;
            v_new_chid := gen_random_uuid();
            INSERT INTO public.course_chapters (id, school_id, course_id, title, description, chapter_order, xp_reward, is_published, created_by)
            VALUES (v_new_chid, p_school_id, v_course_id, v_src_ch.title, v_src_ch.description, v_order, v_src_ch.xp_reward, TRUE, p_actor_id);
            FOR v_src_top IN SELECT * FROM public.course_topics WHERE chapter_id = v_src_ch.id AND deleted_at IS NULL ORDER BY topic_order LOOP
                INSERT INTO public.course_topics (school_id, course_id, chapter_id, title, topic_order, summary, lesson_type, content, media_url, media_duration_seconds, thumbnail_url, exam_id, xp_reward, completion_criteria, slides_json, interactive_config, is_published, created_by)
                VALUES (p_school_id, v_course_id, v_new_chid, v_src_top.title, v_src_top.topic_order, v_src_top.summary, v_src_top.lesson_type, v_src_top.content, v_src_top.media_url, v_src_top.media_duration_seconds, v_src_top.thumbnail_url, v_src_top.exam_id, v_src_top.xp_reward, v_src_top.completion_criteria, v_src_top.slides_json, v_src_top.interactive_config, TRUE, p_actor_id);
            END LOOP;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported curriculum op %', v_act;
END;
$$;


-- 8. Cross-Course Content Library & Reusable Resources Management
CREATE OR REPLACE FUNCTION public.fn_lms_studio_content_library(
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
    v_act TEXT := LOWER(COALESCE(p_action, 'list_lessons'));
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_type TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'lesson_type', p_payload->>'resource_type', ''))), '');
    v_res_id UUID := NULLIF(p_payload->>'resource_id', '')::UUID;
    v_items JSONB := '[]'::jsonb;
    v_id UUID;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'list_lessons' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', ct.id,
            'course_id', c.id,
            'course_title', c.title,
            'chapter_id', ch.id,
            'chapter_title', ch.title,
            'title', ct.title,
            'lesson_type', LOWER(COALESCE(ct.lesson_type, 'text')),
            'duration_minutes', GREATEST(1, COALESCE(ct.media_duration_seconds, 600) / 60),
            'xp_reward', COALESCE(ct.xp_reward, 50),
            'is_published', COALESCE(ct.is_published, TRUE),
            'completed_students', (SELECT COUNT(*)::INT FROM public.student_topic_progress stp WHERE stp.topic_id = ct.id AND stp.completed = TRUE),
            'updated_at', COALESCE(ct.updated_at, ct.created_at)
        ) ORDER BY COALESCE(ct.updated_at, ct.created_at) DESC), '[]'::jsonb)
        INTO v_items
        FROM public.course_topics ct
        JOIN public.course_chapters ch ON ch.id = ct.chapter_id
        JOIN public.courses c ON c.id = ch.course_id
        WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ch.deleted_at IS NULL AND ct.deleted_at IS NULL
          AND (v_course_id IS NULL OR c.id = v_course_id)
          AND (v_type IS NULL OR LOWER(ct.lesson_type) = v_type)
          AND (v_search IS NULL OR LOWER(ct.title || ' ' || c.title || ' ' || ch.title) LIKE '%' || v_search || '%')
        LIMIT 100;
        RETURN jsonb_build_object('lessons', v_items);

    ELSIF v_act = 'list_resources' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', r.id,
            'course_id', r.course_id,
            'course_title', c.title,
            'topic_id', r.topic_id,
            'title', r.title,
            'description', COALESCE(r.description, ''),
            'resource_type', UPPER(r.resource_type),
            'file_url', COALESCE(r.file_url, r.external_url, ''),
            'file_name', COALESCE(r.file_name, ''),
            'file_size_bytes', COALESCE(r.file_size_bytes, 0),
            'is_downloadable', r.is_downloadable,
            'is_published', r.is_published,
            'updated_at', COALESCE(r.updated_at, r.created_at)
        ) ORDER BY COALESCE(r.updated_at, r.created_at) DESC), '[]'::jsonb)
        INTO v_items
        FROM public.lms_course_resources r
        JOIN public.courses c ON c.id = r.course_id
        WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND c.deleted_at IS NULL
          AND (v_course_id IS NULL OR r.course_id = v_course_id)
          AND (v_type IS NULL OR LOWER(r.resource_type) = v_type)
          AND (v_search IS NULL OR LOWER(r.title || ' ' || c.title || ' ' || COALESCE(r.file_name, '')) LIKE '%' || v_search || '%');
        RETURN jsonb_build_object('resources', v_items);

    ELSIF v_act = 'update_resource' THEN
        UPDATE public.lms_course_resources
        SET title = COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), title),
            description = COALESCE(p_payload->>'description', description),
            resource_type = COALESCE(NULLIF(LOWER(p_payload->>'resource_type'), ''), resource_type),
            file_url = COALESCE(NULLIF(TRIM(p_payload->>'file_url'), ''), file_url),
            file_name = COALESCE(NULLIF(TRIM(p_payload->>'file_name'), ''), file_name),
            file_size_bytes = COALESCE((p_payload->>'file_size_bytes')::BIGINT, file_size_bytes),
            is_downloadable = COALESCE((p_payload->>'is_downloadable')::BOOLEAN, is_downloadable),
            is_published = COALESCE((p_payload->>'is_published')::BOOLEAN, is_published),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_res_id AND school_id = p_school_id AND deleted_at IS NULL;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'link_resource_to_course' THEN
        INSERT INTO public.lms_course_resources (school_id, course_id, chapter_id, topic_id, title, description, resource_type, file_url, external_url, file_name, file_size_bytes, is_downloadable, created_by)
        SELECT school_id, v_course_id, NULLIF(p_payload->>'chapter_id', '')::UUID, NULLIF(p_payload->>'topic_id', '')::UUID,
               title, description, resource_type, file_url, external_url, file_name, file_size_bytes, is_downloadable, p_actor_id
        FROM public.lms_course_resources WHERE id = v_res_id AND school_id = p_school_id
        RETURNING id INTO v_id;
        RETURN jsonb_build_object('success', TRUE, 'resource_id', v_id);

    ELSIF v_act = 'delete_resource' THEN
        UPDATE public.lms_course_resources SET deleted_at = NOW(), updated_by = p_actor_id WHERE id = v_res_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported content library op %', v_act;
END;
$$;


-- 9. Enrolments Management (Individual, Class/Section Bulk, Suspend/Reinstate/Remove preserving Progress)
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
    v_class_id UUID := NULLIF(p_payload->>'class_id', '')::UUID;
    v_section_id UUID := NULLIF(p_payload->>'section_id', '')::UUID;
    v_student_id UUID := NULLIF(p_payload->>'student_id', '')::UUID;
    v_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_items JSONB := '[]'::jsonb;
    v_added INT := 0;
    v_sid_text TEXT;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'list' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', en.id,
            'course_id', c.id,
            'course_title', c.title,
            'student_id', pr.id,
            'student_name', COALESCE(pr.full_name, 'Student'),
            'admission_number', COALESCE(pr.admission_number, ''),
            'class_name', COALESCE(ac.name, pr.class, ''),
            'section_name', COALESCE(sec.name, ''),
            'enrollment_source', en.enrollment_source,
            'status', en.status,
            'completion_pct', ROUND(COALESCE(en.completion_pct, 0)),
            'enrolled_at', en.enrolled_at,
            'last_accessed_at', en.last_accessed_at
        ) ORDER BY en.last_accessed_at DESC NULLS LAST), '[]'::jsonb)
        INTO v_items
        FROM public.lms_course_enrollments en
        JOIN public.courses c ON c.id = en.course_id
        JOIN public.profiles pr ON pr.id = en.student_id
        LEFT JOIN public.student_class_assignments sca ON sca.student_id = pr.id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
        WHERE en.school_id = p_school_id AND en.deleted_at IS NULL AND c.deleted_at IS NULL
          AND (v_course_id IS NULL OR en.course_id = v_course_id)
          AND (v_class_id IS NULL OR sca.class_id = v_class_id)
          AND (v_section_id IS NULL OR sca.section_id = v_section_id)
          AND (v_status IS NULL OR LOWER(en.status) = v_status)
          AND (v_search IS NULL OR LOWER(pr.full_name || ' ' || COALESCE(pr.admission_number, '') || ' ' || c.title) LIKE '%' || v_search || '%')
        LIMIT 200;

        RETURN jsonb_build_object('enrolments', v_items);

    ELSIF v_act = 'enroll_class_section' THEN
        WITH ins AS (
            INSERT INTO public.lms_course_enrollments (school_id, course_id, student_id, enrollment_source, status, created_by)
            SELECT p_school_id, v_course_id, sca.student_id, 'class_auto', 'active', p_actor_id
            FROM public.student_class_assignments sca
            WHERE sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
              AND (v_class_id IS NULL OR sca.class_id = v_class_id)
              AND (v_section_id IS NULL OR sca.section_id = v_section_id)
            ON CONFLICT (course_id, student_id) DO UPDATE SET status = 'active', deleted_at = NULL
            RETURNING id
        )
        SELECT COUNT(*)::INT INTO v_added FROM ins;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'bulk_enrol', 'lms_enrolment', v_course_id::TEXT, 'Enrolled ' || v_added || ' students by class/section');
        RETURN jsonb_build_object('success', TRUE, 'enrolled_count', v_added);

    ELSIF v_act = 'enroll_students' THEN
        IF v_student_id IS NOT NULL THEN
            INSERT INTO public.lms_course_enrollments (school_id, course_id, student_id, enrollment_source, status, created_by)
            VALUES (p_school_id, v_course_id, v_student_id, 'admin', 'active', p_actor_id)
            ON CONFLICT (course_id, student_id) DO UPDATE SET status = 'active', deleted_at = NULL;
            v_added := 1;
        ELSE
            FOR v_sid_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'student_ids', '[]'::jsonb)) LOOP
                INSERT INTO public.lms_course_enrollments (school_id, course_id, student_id, enrollment_source, status, created_by)
                VALUES (p_school_id, v_course_id, v_sid_text::UUID, 'admin', 'active', p_actor_id)
                ON CONFLICT (course_id, student_id) DO UPDATE SET status = 'active', deleted_at = NULL;
                v_added := v_added + 1;
            END LOOP;
        END IF;
        RETURN jsonb_build_object('success', TRUE, 'enrolled_count', v_added);

    ELSIF v_act = 'update_status' THEN
        UPDATE public.lms_course_enrollments
        SET status = COALESCE(v_status, 'active'), updated_by = p_actor_id, updated_at = NOW()
        WHERE id = NULLIF(p_payload->>'enrolment_id', '')::UUID AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'remove_enrolment' THEN
        -- Soft remove while keeping student_topic_progress untouched
        UPDATE public.lms_course_enrollments
        SET deleted_at = NOW(), status = 'dropped', updated_by = p_actor_id
        WHERE id = NULLIF(p_payload->>'enrolment_id', '')::UUID AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'list_students' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', pr.id,
            'full_name', pr.full_name,
            'admission_number', COALESCE(pr.admission_number, ''),
            'class_id', sca.class_id,
            'class_name', COALESCE(ac.name, pr.class, ''),
            'section_id', sca.section_id,
            'section_name', COALESCE(sec.name, '')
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
        LIMIT 120;
        RETURN jsonb_build_object('students', v_items);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported enrolment action %', v_act;
END;
$$;


-- 10. Question Bank & Paper Builder Bridge for LMS Quiz Lessons (Reuses existing QB & Exams!)
CREATE OR REPLACE FUNCTION public.fn_lms_studio_quiz_qb_bridge(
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
    v_act TEXT := LOWER(COALESCE(p_action, 'list_qb'));
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_difficulty TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'difficulty', ''))), '');
    v_qtype TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'question_type', ''))), '');
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_topic_id UUID := NULLIF(p_payload->>'topic_id', '')::UUID;
    v_exam_id UUID := NULLIF(p_payload->>'exam_id', '')::UUID;
    v_items JSONB := '[]'::jsonb;
    v_qb RECORD;
    v_idx INT := 1;
    v_tot_marks INT := 0;
    v_q_id_text TEXT;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'list_qb' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', qb.id,
            'question_text', qb.question_text,
            'question_type', qb.question_type,
            'options', COALESCE(qb.options, '[]'::jsonb),
            'correct_answer', qb.correct_answer,
            'difficulty', COALESCE(qb.difficulty, 'Medium'),
            'marks', COALESCE(qb.marks, 1),
            'chapter', COALESCE(qb.chapter, ''),
            'topic', COALESCE(qb.topic, ''),
            'explanation', COALESCE(qb.explanation, ''),
            'subject_id', qb.subject_id,
            'subject_name', COALESCE(sub.name, asub.name, 'General'),
            'status', COALESCE(qb.status, 'Approved')
        ) ORDER BY qb.created_at DESC), '[]'::jsonb)
        INTO v_items
        FROM public.question_bank qb
        LEFT JOIN public.subjects sub ON sub.id = qb.subject_id
        LEFT JOIN public.academic_subjects asub ON asub.id = qb.subject_id
        WHERE qb.school_id = p_school_id AND qb.deleted_at IS NULL
          AND (v_subject_id IS NULL OR qb.subject_id = v_subject_id)
          AND (v_difficulty IS NULL OR LOWER(COALESCE(qb.difficulty, '')) = v_difficulty)
          AND (v_qtype IS NULL OR LOWER(COALESCE(qb.question_type, '')) = v_qtype)
          AND (v_search IS NULL OR LOWER(qb.question_text || ' ' || COALESCE(qb.chapter, '') || ' ' || COALESCE(qb.topic, '')) LIKE '%' || v_search || '%')
        LIMIT 80;
        RETURN jsonb_build_object('questions', v_items);

    ELSIF v_act = 'list_exams' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', e.id,
            'title', e.title,
            'exam_type', COALESCE(e.exam_type, 'quiz'),
            'paper_type', COALESCE(e.paper_type, 'Quiz'),
            'paper_status', COALESCE(e.paper_status, 'Draft'),
            'duration_minutes', COALESCE(e.duration_minutes, 30),
            'total_marks', COALESCE(e.total_marks, 100),
            'passing_marks', COALESCE(e.passing_marks, 40),
            'question_count', (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.exam_id = e.id),
            'xp_reward', COALESCE(e.xp_reward, 150),
            'subject_name', COALESCE(sub.name, e.subject_name, 'General'),
            'created_at', e.created_at
        ) ORDER BY e.created_at DESC), '[]'::jsonb)
        INTO v_items
        FROM public.exams e
        LEFT JOIN public.subjects sub ON sub.id = e.subject_id
        WHERE e.school_id = p_school_id
          AND (v_search IS NULL OR LOWER(e.title) LIKE '%' || v_search || '%')
        LIMIT 80;
        RETURN jsonb_build_object('exams', v_items);

    ELSIF v_act = 'create_quiz_from_qb' THEN
        IF v_subject_id IS NULL AND v_course_id IS NOT NULL THEN
            SELECT subject_id INTO v_subject_id FROM public.courses WHERE id = v_course_id LIMIT 1;
        END IF;

        v_exam_id := gen_random_uuid();
        INSERT INTO public.exams (
            id, school_id, subject_id, teacher_id, title, description,
            duration_minutes, total_marks, passing_marks, status, exam_type, exam_category,
            paper_type, paper_status, instructions, negative_marking, shuffle_questions, shuffle_options,
            auto_submit_on_timer, is_published, xp_reward, review_policy, created_by
        )
        VALUES (
            v_exam_id, p_school_id, v_subject_id, p_actor_id,
            COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), 'LMS Practice Quiz'),
            COALESCE(p_payload->>'description', 'Built from ERP Question Bank for LMS Course'),
            COALESCE((p_payload->>'duration_minutes')::INT, 15),
            100,
            COALESCE((p_payload->>'passing_marks')::INT, 40),
            'ongoing', 'quiz', 'lms_course_quiz',
            'Practice Quiz', 'Published',
            COALESCE(p_payload->>'instructions', 'Select the best answer for each question.'),
            FALSE,
            COALESCE((p_payload->>'shuffle_questions')::BOOLEAN, FALSE),
            COALESCE((p_payload->>'shuffle_options')::BOOLEAN, FALSE),
            TRUE, TRUE,
            COALESCE((p_payload->>'xp_reward')::INT, 100),
            'immediate', p_actor_id
        );

        FOR v_q_id_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'question_bank_ids', '[]'::jsonb)) LOOP
            SELECT * INTO v_qb FROM public.question_bank WHERE id = v_q_id_text::UUID AND school_id = p_school_id LIMIT 1;
            IF v_qb.id IS NOT NULL THEN
                INSERT INTO public.exam_questions (
                    school_id, exam_id, question_bank_id, question_text, question_type,
                    options, correct_answer, marks, negative_marks, order_number,
                    difficulty, chapter, topic, explanation, created_by
                )
                VALUES (
                    p_school_id, v_exam_id, v_qb.id, v_qb.question_text, COALESCE(v_qb.question_type, 'mcq'),
                    COALESCE(v_qb.options, '[]'::jsonb), v_qb.correct_answer,
                    COALESCE(v_qb.marks, 1), COALESCE(v_qb.negative_marks, 0), v_idx,
                    COALESCE(v_qb.difficulty, 'Medium'), v_qb.chapter, v_qb.topic, v_qb.explanation, p_actor_id
                );
                UPDATE public.question_bank SET usage_count = COALESCE(usage_count, 0) + 1 WHERE id = v_qb.id;
                v_tot_marks := v_tot_marks + COALESCE(v_qb.marks, 1);
                v_idx := v_idx + 1;
            END IF;
        END LOOP;

        IF v_tot_marks > 0 THEN
            UPDATE public.exams SET total_marks = v_tot_marks, total_questions_count = v_idx - 1 WHERE id = v_exam_id;
        END IF;

        IF v_topic_id IS NOT NULL THEN
            UPDATE public.course_topics
            SET exam_id = v_exam_id, lesson_type = 'quiz', quiz_settings = COALESCE(p_payload->'quiz_settings', quiz_settings), updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_topic_id AND school_id = p_school_id;
        END IF;

        RETURN jsonb_build_object('success', TRUE, 'exam_id', v_exam_id, 'question_count', v_idx - 1, 'total_marks', v_tot_marks);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported quiz bridge op %', v_act;
END;
$$;


-- 11. Real LMS Studio Analytics, Quiz Performance & Student Engagement
CREATE OR REPLACE FUNCTION public.fn_lms_studio_analytics(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_filters JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) NOT IN ('student', 'parent', 'candidate', 'guest', 'applicant');
    v_course_id UUID := NULLIF(p_filters->>'course_id', '')::UUID;
    v_class_id UUID := NULLIF(p_filters->>'class_id', '')::UUID;
    v_course_stats JSONB := '[]'::jsonb;
    v_lesson_stats JSONB := '[]'::jsonb;
    v_student_stats JSONB := '[]'::jsonb;
    v_quiz_stats JSONB := '[]'::jsonb;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'course_id', c.id,
        'title', c.title,
        'subject_name', COALESCE(asub.name, sub.name, 'General'),
        'enrolled_count', (SELECT COUNT(*)::INT FROM public.lms_course_enrollments en WHERE en.course_id = c.id AND en.deleted_at IS NULL),
        'completed_count', (SELECT COUNT(*)::INT FROM public.lms_course_enrollments en WHERE en.course_id = c.id AND en.deleted_at IS NULL AND en.completion_pct >= 100),
        'avg_progress_pct', COALESCE((SELECT ROUND(AVG(en.completion_pct))::INT FROM public.lms_course_enrollments en WHERE en.course_id = c.id AND en.deleted_at IS NULL), 0),
        'avg_time_minutes', COALESCE((SELECT ROUND(AVG(stp.time_spent_seconds) / 60.0)::INT FROM public.student_topic_progress stp WHERE stp.course_id = c.id), 0),
        'lesson_count', (SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL)
    ) ORDER BY c.created_at DESC), '[]'::jsonb)
    INTO v_course_stats
    FROM public.courses c
    LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
    LEFT JOIN public.subjects sub ON sub.id = c.subject_id
    WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
      AND (v_course_id IS NULL OR c.id = v_course_id)
      AND (v_class_id IS NULL OR c.class_id = v_class_id);

    SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb)
    INTO v_lesson_stats
    FROM (
        SELECT jsonb_build_object(
            'topic_id', ct.id,
            'title', ct.title,
            'course_title', c.title,
            'lesson_type', ct.lesson_type,
            'views_count', (SELECT COUNT(*)::INT FROM public.student_topic_progress stp WHERE stp.topic_id = ct.id),
            'completions_count', (SELECT COUNT(*)::INT FROM public.student_topic_progress stp WHERE stp.topic_id = ct.id AND stp.completed = TRUE),
            'avg_time_minutes', COALESCE((SELECT ROUND(AVG(stp.time_spent_seconds) / 60.0, 1) FROM public.student_topic_progress stp WHERE stp.topic_id = ct.id), 0)
        ) AS row_obj
        FROM public.course_topics ct
        JOIN public.courses c ON c.id = ct.course_id
        WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ct.deleted_at IS NULL
          AND (v_course_id IS NULL OR c.id = v_course_id)
        ORDER BY (SELECT COUNT(*) FROM public.student_topic_progress stp WHERE stp.topic_id = ct.id AND stp.completed = TRUE) DESC
        LIMIT 30
    ) q_les;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'student_id', pr.id,
        'student_name', pr.full_name,
        'course_title', c.title,
        'progress_pct', ROUND(COALESCE(en.completion_pct, 0)),
        'completed_lessons', (SELECT COUNT(*)::INT FROM public.student_topic_progress stp WHERE stp.course_id = c.id AND stp.student_id = pr.id AND stp.completed = TRUE),
        'time_spent_minutes', COALESCE((SELECT ROUND(SUM(stp.time_spent_seconds) / 60.0)::INT FROM public.student_topic_progress stp WHERE stp.course_id = c.id AND stp.student_id = pr.id), 0),
        'xp_earned', COALESCE((SELECT SUM(stp.xp_amount_awarded)::INT FROM public.student_topic_progress stp WHERE stp.course_id = c.id AND stp.student_id = pr.id), 0),
        'last_accessed_at', en.last_accessed_at
    ) ORDER BY en.last_accessed_at DESC NULLS LAST), '[]'::jsonb)
    INTO v_student_stats
    FROM public.lms_course_enrollments en
    JOIN public.profiles pr ON pr.id = en.student_id
    JOIN public.courses c ON c.id = en.course_id
    WHERE en.school_id = p_school_id AND en.deleted_at IS NULL
      AND (v_course_id IS NULL OR en.course_id = v_course_id)
    LIMIT 50;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'exam_id', e.id,
        'quiz_title', e.title,
        'course_title', COALESCE(c.title, '-'),
        'lesson_title', COALESCE(ct.title, e.title),
        'attempts_count', (SELECT COUNT(*)::INT FROM public.exam_submissions es WHERE es.exam_id = e.id),
        'avg_score', COALESCE((SELECT ROUND(AVG(es.score), 1) FROM public.exam_submissions es WHERE es.exam_id = e.id), 0),
        'pass_rate_pct', COALESCE((SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE es.is_pass = TRUE) / NULLIF(COUNT(*), 0))::INT FROM public.exam_submissions es WHERE es.exam_id = e.id), 0),
        'total_marks', e.total_marks
    ) ORDER BY e.created_at DESC), '[]'::jsonb)
    INTO v_quiz_stats
    FROM public.course_topics ct
    JOIN public.courses c ON c.id = ct.course_id
    JOIN public.exams e ON e.id = ct.exam_id
    WHERE c.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL;

    RETURN jsonb_build_object(
        'course_analytics', v_course_stats,
        'lesson_engagement', v_lesson_stats,
        'student_analytics', v_student_stats,
        'quiz_performance', v_quiz_stats
    );
END;
$$;


-- 12. Studio Discussions, Q&A Inbox, Content Issues & Moderation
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
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_only_unresolved BOOLEAN := COALESCE((p_payload->>'unresolved_only')::BOOLEAN, FALSE);
    v_did UUID := NULLIF(p_payload->>'discussion_id', '')::UUID;
    v_posts JSONB := '[]'::jsonb;
    v_issues JSONB := '[]'::jsonb;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'list' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', d.id,
            'course_id', c.id,
            'course_title', c.title,
            'topic_id', d.topic_id,
            'topic_title', COALESCE(ct.title, ''),
            'author_name', COALESCE(ap.full_name, 'Student'),
            'author_role', COALESCE(ap.role, 'student'),
            'post_kind', d.post_kind,
            'title', COALESCE(d.title, ''),
            'body', d.body,
            'is_pinned', d.is_pinned,
            'is_answered', d.is_answered,
            'is_hidden', d.is_hidden,
            'is_reported', d.is_reported,
            'replies_count', (SELECT COUNT(*)::INT FROM public.lms_discussions r WHERE r.parent_id = d.id AND r.deleted_at IS NULL),
            'created_at', d.created_at
        ) ORDER BY d.is_answered ASC, d.is_pinned DESC, d.created_at DESC), '[]'::jsonb)
        INTO v_posts
        FROM public.lms_discussions d
        JOIN public.courses c ON c.id = d.course_id
        LEFT JOIN public.course_topics ct ON ct.id = d.topic_id
        LEFT JOIN public.profiles ap ON ap.id = d.author_id
        WHERE d.school_id = p_school_id AND d.parent_id IS NULL AND d.deleted_at IS NULL
          AND (v_course_id IS NULL OR d.course_id = v_course_id)
          AND (NOT v_only_unresolved OR (d.post_kind = 'qa' AND d.is_answered = FALSE))
          AND (v_search IS NULL OR LOWER(COALESCE(d.title, '') || ' ' || d.body || ' ' || c.title) LIKE '%' || v_search || '%')
        LIMIT 80;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', ir.id,
            'course_title', COALESCE(c.title, '-'),
            'topic_title', COALESCE(ct.title, '-'),
            'reporter_name', COALESCE(rp.full_name, 'Student'),
            'issue_type', ir.issue_type,
            'description', ir.description,
            'status', ir.status,
            'created_at', ir.created_at
        ) ORDER BY ir.created_at DESC), '[]'::jsonb)
        INTO v_issues
        FROM public.lms_content_issue_reports ir
        LEFT JOIN public.courses c ON c.id = ir.course_id
        LEFT JOIN public.course_topics ct ON ct.id = ir.topic_id
        LEFT JOIN public.profiles rp ON rp.id = ir.reporter_id
        WHERE ir.school_id = p_school_id;

        RETURN jsonb_build_object('posts', v_posts, 'issue_reports', v_issues);

    ELSIF v_act = 'resolve_issue' THEN
        UPDATE public.lms_content_issue_reports
        SET status = COALESCE(NULLIF(LOWER(p_payload->>'status'), ''), 'resolved'), resolved_by = p_actor_id, resolved_at = NOW(), updated_at = NOW()
        WHERE id = NULLIF(p_payload->>'issue_id', '')::UUID AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'moderate' THEN
        UPDATE public.lms_discussions
        SET is_pinned = CASE WHEN p_payload->>'mod_op' = 'pin' THEN NOT is_pinned ELSE is_pinned END,
            is_hidden = CASE WHEN p_payload->>'mod_op' = 'hide' THEN NOT is_hidden ELSE is_hidden END,
            is_answered = CASE WHEN p_payload->>'mod_op' = 'resolve' THEN TRUE WHEN p_payload->>'mod_op' = 'reopen' THEN FALSE ELSE is_answered END,
            updated_at = NOW()
        WHERE id = v_did AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported discussions op %', v_act;
END;
$$;


-- 13. Studio XP Rules, Achievements, Institution Settings & Enterprise Audit Logs
CREATE OR REPLACE FUNCTION public.fn_lms_studio_xp_and_settings_ops(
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
    v_act TEXT := LOWER(COALESCE(p_action, 'get_all'));
    v_rules JSONB := '[]'::jsonb;
    v_achievements JSONB := '[]'::jsonb;
    v_ledger JSONB := '[]'::jsonb;
    v_settings JSONB := '{}'::jsonb;
    v_audits JSONB := '[]'::jsonb;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'get_all' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', xr.id, 'rule_code', xr.rule_code, 'activity_name', xr.activity_name,
            'description', xr.description, 'xp_amount', xr.xp_amount,
            'is_active', xr.is_active, 'sort_order', xr.sort_order
        ) ORDER BY xr.sort_order, xr.rule_code), '[]'::jsonb)
        INTO v_rules FROM public.xp_rules xr
        WHERE xr.school_id = p_school_id AND xr.rule_code LIKE 'LMS_%';

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', a.id, 'name', a.name, 'description', a.description,
            'xp_reward', a.xp_reward, 'criteria', a.criteria, 'rarity', a.rarity,
            'rule_type', a.rule_type, 'is_active', a.is_active
        ) ORDER BY a.created_at DESC), '[]'::jsonb)
        INTO v_achievements FROM public.achievements a
        WHERE a.school_id = p_school_id;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', xt.id, 'student_name', COALESCE(pr.full_name, 'Student'),
            'amount', xt.amount, 'source_type', xt.source_type,
            'description', xt.description, 'created_at', xt.created_at
        ) ORDER BY xt.created_at DESC), '[]'::jsonb)
        INTO v_ledger
        FROM public.xp_transactions xt
        LEFT JOIN public.profiles pr ON pr.id = xt.student_id
        WHERE xt.school_id = p_school_id AND LOWER(COALESCE(xt.source_type, '')) LIKE 'lms%'
        LIMIT 30;

        SELECT to_jsonb(s) INTO v_settings FROM public.lms_studio_settings s WHERE s.school_id = p_school_id;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', al.id, 'event_id', al.event_id, 'action', al.action,
            'target_type', al.target_type, 'target_name', al.target_name,
            'details', al.details, 'actor_name', al.actor_name,
            'actor_role', al.actor_role, 'occurred_at', al.occurred_at
        ) ORDER BY al.occurred_at DESC), '[]'::jsonb)
        INTO v_audits
        FROM public.enterprise_audit_logs al
        WHERE al.school_id = p_school_id AND al.event_category = 'LMS_STUDIO'
        LIMIT 60;

        RETURN jsonb_build_object(
            'xp_rules', v_rules,
            'achievements', v_achievements,
            'xp_ledger', v_ledger,
            'settings', COALESCE(v_settings, '{}'::jsonb),
            'audit_logs', v_audits
        );

    ELSIF v_act = 'update_xp_rule' THEN
        UPDATE public.xp_rules
        SET xp_amount = COALESCE((p_payload->>'xp_amount')::INT, xp_amount),
            activity_name = COALESCE(NULLIF(TRIM(p_payload->>'activity_name'), ''), activity_name),
            is_active = COALESCE((p_payload->>'is_active')::BOOLEAN, is_active),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = NULLIF(p_payload->>'rule_id', '')::UUID AND school_id = p_school_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'update_xp_rule', 'xp_rule', COALESCE(p_payload->>'activity_name', 'LMS XP Rule'), 'Updated XP reward configuration');
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'create_achievement' THEN
        INSERT INTO public.achievements (school_id, name, description, icon, badge_color, xp_reward, criteria, rarity, category_code, recipient_type, rule_type, is_automatic, is_active, is_featured)
        VALUES (
            p_school_id, TRIM(p_payload->>'name'), COALESCE(p_payload->>'description', 'LMS Badge'),
            'emoji_events', '{"bg":"#DBEAFE","fg":"#2563EB"}'::jsonb,
            COALESCE((p_payload->>'xp_reward')::INT, 150),
            COALESCE(p_payload->>'criteria', 'Complete milestone'),
            COALESCE(NULLIF(LOWER(p_payload->>'rarity'), ''), 'rare'),
            'ACADEMIC', 'STUDENT', 'lms_lessons_completed', TRUE, TRUE, TRUE
        );
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'save_settings' THEN
        INSERT INTO public.lms_studio_settings (
            school_id, general_settings, course_settings, lesson_settings, resource_settings,
            assignment_settings, quiz_settings, xp_settings, notification_settings, access_settings, updated_by
        )
        VALUES (
            p_school_id,
            COALESCE(p_payload->'general_settings', '{}'::jsonb),
            COALESCE(p_payload->'course_settings', '{}'::jsonb),
            COALESCE(p_payload->'lesson_settings', '{}'::jsonb),
            COALESCE(p_payload->'resource_settings', '{}'::jsonb),
            COALESCE(p_payload->'assignment_settings', '{}'::jsonb),
            COALESCE(p_payload->'quiz_settings', '{}'::jsonb),
            COALESCE(p_payload->'xp_settings', '{}'::jsonb),
            COALESCE(p_payload->'notification_settings', '{}'::jsonb),
            COALESCE(p_payload->'access_settings', '{}'::jsonb),
            p_actor_id
        )
        ON CONFLICT (school_id) DO UPDATE SET
            general_settings = COALESCE(p_payload->'general_settings', lms_studio_settings.general_settings),
            course_settings = COALESCE(p_payload->'course_settings', lms_studio_settings.course_settings),
            lesson_settings = COALESCE(p_payload->'lesson_settings', lms_studio_settings.lesson_settings),
            resource_settings = COALESCE(p_payload->'resource_settings', lms_studio_settings.resource_settings),
            assignment_settings = COALESCE(p_payload->'assignment_settings', lms_studio_settings.assignment_settings),
            quiz_settings = COALESCE(p_payload->'quiz_settings', lms_studio_settings.quiz_settings),
            xp_settings = COALESCE(p_payload->'xp_settings', lms_studio_settings.xp_settings),
            notification_settings = COALESCE(p_payload->'notification_settings', lms_studio_settings.notification_settings),
            access_settings = COALESCE(p_payload->'access_settings', lms_studio_settings.access_settings),
            updated_by = p_actor_id,
            updated_at = NOW();

        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'update_settings', 'lms_settings', 'LMS Studio Settings', 'Updated institution LMS Studio configuration');
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported XP/settings op %', v_act;
END;
$$;


-- 14. Extend Teacher Assignments Ops with Full Edit & Duplicate CRUD
CREATE OR REPLACE FUNCTION public.fn_lms_teacher_assignments_ops(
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
    v_id UUID;
    v_assignment_id UUID := NULLIF(p_payload->>'assignment_id', '')::UUID;
    v_class_id UUID := NULLIF(p_payload->>'class_id', '')::UUID;
    v_section_id UUID := NULLIF(p_payload->>'section_id', '')::UUID;
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_topic_id UUID := NULLIF(p_payload->>'topic_id', '')::UUID;
    v_recipients JSONB := '[]'::jsonb;
    v_rows JSONB := '[]'::jsonb;
    v_students JSONB := '[]'::jsonb;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Only teachers or admins can manage teacher LMS assignments';
    END IF;

    IF v_act = 'create' THEN
        INSERT INTO public.lms_teacher_assignments (
            school_id, academic_session, class_id, section_id, course_id, topic_id,
            teacher_id, title, instructions, priority, requirement_type,
            due_date, xp_reward, publication_status, created_by
        )
        VALUES (
            p_school_id,
            COALESCE(NULLIF(p_payload->>'academic_session', ''), '2026-27'),
            v_class_id, v_section_id, v_course_id, v_topic_id,
            p_actor_id, TRIM(p_payload->>'title'), COALESCE(p_payload->>'instructions', ''),
            COALESCE(NULLIF(UPPER(p_payload->>'priority'), ''), 'NORMAL'),
            COALESCE(NULLIF(LOWER(p_payload->>'requirement_type'), ''), 'mandatory'),
            NULLIF(p_payload->>'due_date', '')::TIMESTAMPTZ,
            COALESCE((p_payload->>'xp_reward')::INT, 60),
            COALESCE(NULLIF(LOWER(p_payload->>'publication_status'), ''), 'published'),
            p_actor_id
        )
        RETURNING id INTO v_id;

        SELECT COALESCE(jsonb_agg(DISTINCT sca.student_id), '[]'::jsonb) INTO v_recipients
        FROM public.student_class_assignments sca
        WHERE sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
          AND (v_class_id IS NULL OR sca.class_id = v_class_id)
          AND (v_section_id IS NULL OR sca.section_id = v_section_id);

        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'create_assignment', 'lms_assignment', p_payload->>'title', 'Created LMS assignment');
        RETURN jsonb_build_object('success', TRUE, 'assignment_id', v_id, 'notify_student_ids', v_recipients);

    ELSIF v_act = 'update' THEN
        UPDATE public.lms_teacher_assignments
        SET title = COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), title),
            instructions = COALESCE(p_payload->>'instructions', instructions),
            class_id = CASE WHEN p_payload ? 'class_id' THEN v_class_id ELSE class_id END,
            section_id = CASE WHEN p_payload ? 'section_id' THEN v_section_id ELSE section_id END,
            course_id = CASE WHEN p_payload ? 'course_id' THEN v_course_id ELSE course_id END,
            topic_id = CASE WHEN p_payload ? 'topic_id' THEN v_topic_id ELSE topic_id END,
            priority = COALESCE(NULLIF(UPPER(p_payload->>'priority'), ''), priority),
            requirement_type = COALESCE(NULLIF(LOWER(p_payload->>'requirement_type'), ''), requirement_type),
            due_date = CASE WHEN p_payload ? 'due_date' THEN NULLIF(p_payload->>'due_date', '')::TIMESTAMPTZ ELSE due_date END,
            xp_reward = COALESCE((p_payload->>'xp_reward')::INT, xp_reward),
            publication_status = COALESCE(NULLIF(LOWER(p_payload->>'publication_status'), ''), publication_status),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_assignment_id AND school_id = p_school_id AND deleted_at IS NULL;
        RETURN jsonb_build_object('success', TRUE, 'assignment_id', v_assignment_id);

    ELSIF v_act = 'duplicate' THEN
        INSERT INTO public.lms_teacher_assignments (
            school_id, academic_session, class_id, section_id, course_id, topic_id,
            teacher_id, title, instructions, priority, requirement_type,
            due_date, xp_reward, publication_status, created_by
        )
        SELECT school_id, academic_session, class_id, section_id, course_id, topic_id,
               p_actor_id, title || ' (Copy)', instructions, priority, requirement_type,
               due_date, xp_reward, 'draft', p_actor_id
        FROM public.lms_teacher_assignments WHERE id = v_assignment_id AND school_id = p_school_id
        RETURNING id INTO v_id;
        RETURN jsonb_build_object('success', TRUE, 'assignment_id', v_id);

    ELSIF v_act = 'delete' THEN
        UPDATE public.lms_teacher_assignments SET deleted_at = NOW(), updated_by = p_actor_id
        WHERE id = v_assignment_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'progress' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'student_id', p.id,
            'student_name', p.full_name,
            'roll_number', sca.roll_number,
            'completion_pct', CASE
                WHEN ta.topic_id IS NOT NULL THEN CASE WHEN COALESCE(stp.completed, FALSE) THEN 100 ELSE ROUND(COALESCE(stp.progress_pct, 0)) END
                ELSE ROUND(COALESCE(en.completion_pct, 0))
            END,
            'status', CASE
                WHEN (ta.topic_id IS NOT NULL AND COALESCE(stp.completed, FALSE)) OR COALESCE(en.completion_pct, 0) >= 100 THEN 'completed'
                WHEN ta.due_date IS NOT NULL AND ta.due_date < NOW() THEN 'overdue'
                WHEN COALESCE(en.completion_pct, 0) > 0 OR COALESCE(stp.progress_pct, 0) > 0 THEN 'in_progress'
                ELSE 'not_started'
            END,
            'last_accessed_at', COALESCE(stp.last_accessed_at, en.last_accessed_at)
        ) ORDER BY p.full_name), '[]'::jsonb)
        INTO v_students
        FROM public.lms_teacher_assignments ta
        JOIN public.student_class_assignments sca ON sca.school_id = ta.school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
             AND (ta.class_id IS NULL OR sca.class_id = ta.class_id)
             AND (ta.section_id IS NULL OR sca.section_id = ta.section_id)
        JOIN public.profiles p ON p.id = sca.student_id
        LEFT JOIN public.lms_course_enrollments en ON en.course_id = ta.course_id AND en.student_id = p.id
        LEFT JOIN public.student_topic_progress stp ON stp.topic_id = ta.topic_id AND stp.student_id = p.id
        WHERE ta.id = v_assignment_id AND ta.school_id = p_school_id;
        RETURN jsonb_build_object('students', v_students);

    ELSE
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', ta.id,
            'title', ta.title,
            'instructions', ta.instructions,
            'course_id', ta.course_id,
            'course_title', c.title,
            'topic_id', ta.topic_id,
            'class_id', ta.class_id,
            'class_name', ac.name,
            'section_id', ta.section_id,
            'section_name', sec.name,
            'priority', ta.priority,
            'requirement_type', ta.requirement_type,
            'due_date', ta.due_date,
            'xp_reward', ta.xp_reward,
            'publication_status', ta.publication_status,
            'total_assigned', (
                SELECT COUNT(DISTINCT sca.student_id)::INT FROM public.student_class_assignments sca
                WHERE sca.school_id = ta.school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
                  AND (ta.class_id IS NULL OR sca.class_id = ta.class_id)
                  AND (ta.section_id IS NULL OR sca.section_id = ta.section_id)
            ),
            'completed_count', (
                SELECT COUNT(DISTINCT sca.student_id)::INT FROM public.student_class_assignments sca
                LEFT JOIN public.lms_course_enrollments en ON en.course_id = ta.course_id AND en.student_id = sca.student_id
                LEFT JOIN public.student_topic_progress stp ON stp.topic_id = ta.topic_id AND stp.student_id = sca.student_id
                WHERE sca.school_id = ta.school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
                  AND (ta.class_id IS NULL OR sca.class_id = ta.class_id)
                  AND (ta.section_id IS NULL OR sca.section_id = ta.section_id)
                  AND ((ta.topic_id IS NOT NULL AND COALESCE(stp.completed, FALSE)) OR COALESCE(en.completion_pct, 0) >= 100)
            )
        ) ORDER BY ta.created_at DESC), '[]'::jsonb)
        INTO v_rows
        FROM public.lms_teacher_assignments ta
        LEFT JOIN public.courses c ON c.id = ta.course_id
        LEFT JOIN public.academic_classes ac ON ac.id = ta.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = ta.section_id
        WHERE ta.school_id = p_school_id AND ta.deleted_at IS NULL;

        RETURN jsonb_build_object('assignments', v_rows);
    END IF;
END;
$$;


-- 15. Quiz Bundle with Lock Status & Post-Submission Answer Key / Explanations
CREATE OR REPLACE FUNCTION public.fn_lms_get_topic_quiz_bundle(
    p_school_id UUID,
    p_course_id UUID,
    p_topic_id UUID,
    p_user_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_exam_id UUID;
    v_exam RECORD;
    v_questions JSONB := '[]'::jsonb;
    v_submission RECORD;
    v_is_locked BOOLEAN := FALSE;
BEGIN
    SELECT ct.exam_id INTO v_exam_id
    FROM public.course_topics ct
    JOIN public.course_chapters ch ON ch.id = ct.chapter_id
    WHERE ct.id = p_topic_id AND ch.course_id = p_course_id AND ct.deleted_at IS NULL
    LIMIT 1;

    IF v_exam_id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: No quiz exam attached to this lesson';
    END IF;

    SELECT * INTO v_exam FROM public.exams WHERE id = v_exam_id AND school_id = p_school_id LIMIT 1;
    IF v_exam.id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Linked exam not found';
    END IF;

    SELECT * INTO v_submission
    FROM public.exam_submissions
    WHERE exam_id = v_exam_id AND student_id = p_user_id
    ORDER BY submitted_at DESC NULLS LAST
    LIMIT 1;

    v_is_locked := (v_submission.id IS NOT NULL);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', eq.id,
        'question_text', eq.question_text,
        'question_type', eq.question_type,
        'options', eq.options,
        'marks', COALESCE(eq.marks, 1),
        'negative_marks', COALESCE(eq.negative_marks, 0),
        'difficulty', COALESCE(eq.difficulty, 'Medium'),
        'topic', eq.topic,
        'image_url', COALESCE(eq.image_url, eq.snapshot_data->>'image_url'),
        'order_number', eq.order_number,
        'correct_answer', CASE WHEN v_is_locked THEN COALESCE(NULLIF(TRIM(eq.correct_answer), ''), NULLIF(TRIM(eq.model_answer), ''), '') ELSE NULL END,
        'model_answer', CASE WHEN v_is_locked THEN COALESCE(eq.model_answer, eq.correct_answer) ELSE NULL END,
        'explanation', CASE WHEN v_is_locked THEN COALESCE(eq.explanation, '') ELSE NULL END
    ) ORDER BY eq.order_number ASC, eq.created_at ASC), '[]'::jsonb)
    INTO v_questions
    FROM public.exam_questions eq
    WHERE eq.exam_id = v_exam_id;

    RETURN jsonb_build_object(
        'exam', jsonb_build_object(
            'id', v_exam.id,
            'title', v_exam.title,
            'description', COALESCE(v_exam.description, ''),
            'duration_minutes', COALESCE(v_exam.duration_minutes, 15),
            'total_marks', COALESCE(v_exam.total_marks, 100),
            'passing_marks', COALESCE(v_exam.passing_marks, 40),
            'instructions', COALESCE(v_exam.instructions, ''),
            'xp_reward', COALESCE(NULLIF(v_exam.xp_reward, 0), 150)
        ),
        'is_locked', v_is_locked,
        'questions', v_questions,
        'latest_submission', CASE WHEN v_is_locked THEN jsonb_build_object(
            'id', v_submission.id,
            'status', v_submission.status,
            'score', v_submission.score,
            'is_pass', COALESCE(v_submission.is_pass, FALSE),
            'submitted_at', v_submission.submitted_at,
            'answers', COALESCE(v_submission.answers, '{}'::jsonb),
            'evaluation_details', COALESCE(v_submission.evaluation_details, '{}'::jsonb)
        ) ELSE NULL END
    );
END;
$$;
