-- ============================================================================
-- Migration 623: Enterprise LMS Stored Procedures & Functions (PL/pgSQL)
-- Every database read, filter, progress derivation, anti-cheating completion
-- validation, discussion/Q&A, notes/bookmarks, teacher authoring & assignment
-- operation lives here as PostgreSQL functions called from FastAPI.
-- ============================================================================

-- 1. Helper: Recompute course completion percentage from actual lesson progress
CREATE OR REPLACE FUNCTION public.fn_lms_recompute_enrollment(
    p_school_id UUID,
    p_course_id UUID,
    p_user_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_total INT := 0;
    v_completed INT := 0;
    v_pct NUMERIC(5,2) := 0;
    v_status TEXT := 'active';
BEGIN
    SELECT
        COUNT(ct.id),
        COUNT(ct.id) FILTER (WHERE COALESCE(stp.completed, FALSE) = TRUE)
    INTO v_total, v_completed
    FROM public.course_topics ct
    JOIN public.course_chapters ch ON ch.id = ct.chapter_id
    LEFT JOIN public.student_topic_progress stp
        ON stp.topic_id = ct.id AND stp.student_id = p_user_id
    WHERE ch.course_id = p_course_id
      AND ct.deleted_at IS NULL
      AND ch.deleted_at IS NULL
      AND COALESCE(ct.is_published, TRUE) = TRUE
      AND COALESCE(ch.is_published, TRUE) = TRUE;

    IF v_total > 0 THEN
        v_pct := ROUND((v_completed::NUMERIC * 100.0) / v_total::NUMERIC, 2);
    ELSE
        v_pct := 0;
    END IF;

    IF v_total > 0 AND v_completed >= v_total THEN
        v_status := 'completed';
    END IF;

    INSERT INTO public.lms_course_enrollments (
        school_id, course_id, student_id, completion_pct,
        status, completed_at, last_accessed_at
    )
    VALUES (
        p_school_id, p_course_id, p_user_id, v_pct,
        v_status,
        CASE WHEN v_status = 'completed' THEN NOW() ELSE NULL END,
        NOW()
    )
    ON CONFLICT (course_id, student_id) DO UPDATE SET
        completion_pct = EXCLUDED.completion_pct,
        status = CASE
            WHEN EXCLUDED.status = 'completed' THEN 'completed'
            WHEN public.lms_course_enrollments.status = 'completed' AND EXCLUDED.completion_pct < 100 THEN 'active'
            ELSE public.lms_course_enrollments.status
        END,
        completed_at = COALESCE(public.lms_course_enrollments.completed_at, EXCLUDED.completed_at),
        last_accessed_at = NOW();

    RETURN jsonb_build_object(
        'total_lessons', v_total,
        'completed_lessons', v_completed,
        'completion_pct', v_pct,
        'status', v_status
    );
END;
$$;


-- 2. Student / User LMS Header Context (Class, Section, XP, Level, Streak, Progress)
CREATE OR REPLACE FUNCTION public.fn_lms_get_student_context(
    p_school_id UUID,
    p_user_id UUID,
    p_role TEXT DEFAULT 'student'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_profile RECORD;
    v_sca RECORD;
    v_class_id UUID;
    v_class_name TEXT;
    v_section_id UUID;
    v_section_name TEXT;
    v_academic_session TEXT := '2026-27';
    v_wallet RECORD;
    v_cur_lvl RECORD;
    v_next_lvl RECORD;
    v_total_xp INT := 0;
    v_xp_week INT := 0;
    v_xp_today INT := 0;
    v_lessons_today INT := 0;
    v_daily_goal INT := 1;
    v_in_progress INT := 0;
    v_completed INT := 0;
    v_total_available INT := 0;
    v_overall_pct INT := 0;
    v_weak_topics JSONB := '[]'::jsonb;
BEGIN
    SELECT id, full_name, role, class, xp_points, learning_streak, best_streak, avatar_url
    INTO v_profile
    FROM public.profiles
    WHERE id = p_user_id
    LIMIT 1;

    -- Resolve authoritative class & section via student_class_assignments first
    SELECT sca.class_id, sca.section_id, ac.name AS cls_name, sec.name AS sec_name, ac.academic_year
    INTO v_sca
    FROM public.student_class_assignments sca
    JOIN public.academic_classes ac ON ac.id = sca.class_id
    LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
    WHERE sca.student_id = p_user_id
      AND sca.school_id = p_school_id
      AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
    ORDER BY sca.assigned_at DESC NULLS LAST
    LIMIT 1;

    IF v_sca.class_id IS NOT NULL THEN
        v_class_id := v_sca.class_id;
        v_class_name := v_sca.cls_name;
        v_section_id := v_sca.section_id;
        v_section_name := v_sca.sec_name;
        v_academic_session := COALESCE(v_sca.academic_year, '2026-27');
    ELSIF v_profile.class IS NOT NULL THEN
        SELECT id, name, academic_year INTO v_class_id, v_class_name, v_academic_session
        FROM public.academic_classes
        WHERE school_id = p_school_id
          AND (LOWER(name) = LOWER(TRIM(v_profile.class)) OR LOWER(code) = LOWER(TRIM(v_profile.class)))
          AND deleted_at IS NULL
        LIMIT 1;
        IF v_class_name IS NULL THEN
            v_class_name := v_profile.class;
        END IF;
    END IF;

    -- XP from recipient_xp_wallets / profiles
    SELECT available_xp, lifetime_xp, current_level_number, current_level_name
    INTO v_wallet
    FROM public.recipient_xp_wallets
    WHERE school_id = p_school_id AND recipient_id = p_user_id
    ORDER BY (recipient_type_code = CASE WHEN LOWER(COALESCE(p_role, 'student')) = 'teacher' THEN 'TEACHER' ELSE 'STUDENT' END) DESC
    LIMIT 1;

    v_total_xp := COALESCE(v_wallet.lifetime_xp, v_profile.xp_points, 0);

    SELECT level_number, level_name, min_xp, max_xp, badge_icon, badge_color
    INTO v_cur_lvl
    FROM public.xp_levels
    WHERE school_id = p_school_id
      AND is_active = TRUE
      AND min_xp <= v_total_xp
      AND (max_xp IS NULL OR max_xp >= v_total_xp)
    ORDER BY level_number DESC
    LIMIT 1;

    SELECT level_number, level_name, min_xp
    INTO v_next_lvl
    FROM public.xp_levels
    WHERE school_id = p_school_id
      AND is_active = TRUE
      AND min_xp > v_total_xp
    ORDER BY min_xp ASC
    LIMIT 1;

    SELECT
        COALESCE(SUM(amount) FILTER (WHERE created_at >= DATE_TRUNC('week', NOW())), 0)::INT,
        COALESCE(SUM(amount) FILTER (WHERE created_at >= DATE_TRUNC('day', NOW())), 0)::INT
    INTO v_xp_week, v_xp_today
    FROM public.xp_transactions
    WHERE school_id = p_school_id
      AND student_id = p_user_id
      AND approval_status = 'APPROVED'
      AND is_reversed = FALSE;

    SELECT COALESCE(daily_lesson_goal, 1) INTO v_daily_goal
    FROM public.lms_student_preferences
    WHERE school_id = p_school_id AND student_id = p_user_id;

    SELECT COUNT(*)::INT INTO v_lessons_today
    FROM public.student_topic_progress
    WHERE school_id = p_school_id
      AND student_id = p_user_id
      AND completed = TRUE
      AND COALESCE(completed_at, updated_at) >= DATE_TRUNC('day', NOW());

    SELECT
        COUNT(*) FILTER (WHERE e.completion_pct > 0 AND e.completion_pct < 100)::INT,
        COUNT(*) FILTER (WHERE e.completion_pct >= 100)::INT
    INTO v_in_progress, v_completed
    FROM public.lms_course_enrollments e
    JOIN public.courses c ON c.id = e.course_id
    WHERE e.school_id = p_school_id
      AND e.student_id = p_user_id
      AND c.deleted_at IS NULL
      AND LOWER(COALESCE(c.publication_status, 'published')) = 'published';

    SELECT COUNT(*)::INT INTO v_total_available
    FROM public.courses c
    WHERE c.school_id = p_school_id
      AND c.deleted_at IS NULL
      AND LOWER(COALESCE(c.publication_status, 'published')) = 'published';

    SELECT COALESCE(ROUND(AVG(e.completion_pct))::INT, 0)
    INTO v_overall_pct
    FROM public.lms_course_enrollments e
    WHERE e.school_id = p_school_id AND e.student_id = p_user_id;

    -- Weak topics from exam review / evaluations if available
    SELECT COALESCE(jsonb_agg(DISTINCT t_row.topic), '[]'::jsonb)
    INTO v_weak_topics
    FROM (
        SELECT NULLIF(TRIM(eq.topic), '') AS topic
        FROM public.exam_submissions es
        JOIN public.exam_questions eq ON eq.exam_id = es.exam_id
        WHERE es.school_id = p_school_id
          AND es.student_id = p_user_id
          AND NULLIF(TRIM(eq.topic), '') IS NOT NULL
        LIMIT 6
    ) t_row;

    RETURN jsonb_build_object(
        'user_id', p_user_id,
        'full_name', COALESCE(v_profile.full_name, 'Student'),
        'role', COALESCE(v_profile.role, p_role, 'student'),
        'avatar_url', v_profile.avatar_url,
        'class_id', v_class_id,
        'class_name', COALESCE(v_class_name, 'Grade VIII'),
        'section_id', v_section_id,
        'section_name', COALESCE(v_section_name, 'A'),
        'academic_session', v_academic_session,
        'xp', jsonb_build_object(
            'current_xp', v_total_xp,
            'available_xp', COALESCE(v_wallet.available_xp, v_total_xp),
            'level_number', COALESCE(v_cur_lvl.level_number, v_wallet.current_level_number, 1),
            'level_name', COALESCE(v_cur_lvl.level_name, v_wallet.current_level_name, 'Starter'),
            'level_min_xp', COALESCE(v_cur_lvl.min_xp, 0),
            'next_level_xp', COALESCE(v_next_lvl.min_xp, GREATEST(v_total_xp + 500, 1000)),
            'next_level_name', v_next_lvl.level_name,
            'xp_this_week', v_xp_week,
            'xp_today', v_xp_today,
            'learning_streak', COALESCE(v_profile.learning_streak, 0),
            'best_streak', COALESCE(v_profile.best_streak, 0)
        ),
        'learning_progress', jsonb_build_object(
            'overall_pct', v_overall_pct,
            'in_progress_count', v_in_progress,
            'completed_count', v_completed,
            'total_available', v_total_available,
            'daily_goal_target', COALESCE(v_daily_goal, 1),
            'daily_goal_done', v_lessons_today
        ),
        'weak_topics', v_weak_topics
    );
END;
$$;


-- 3. Dynamic Filter & Dropdown Options from Centralized Lookups & Masters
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
    v_subjects JSONB;
    v_classes JSONB;
    v_sections JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name, 'description', lv.description) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_categories
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_COURSE_CATEGORY' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name, 'description', lv.description) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_levels
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_LEARNING_LEVEL' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_lesson_types
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_LESSON_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_languages
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'QUESTION_LANGUAGE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_statuses
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_COURSE_STATUS' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_assign_types
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'LMS_ASSIGNMENT_TYPE' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_priorities
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = p_school_id AND lk.key_code = 'PRIORITY_LEVEL' AND UPPER(lv.status) = 'ACTIVE' AND lv.deleted_at IS NULL;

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
                    WHERE c.school_id = p_school_id
                      AND c.deleted_at IS NULL
                      AND LOWER(COALESCE(c.publication_status, 'published')) = 'published'
                      AND (c.subject_id = COALESCE(asub.id, s.id) OR c.academic_subject_id = COALESCE(asub.id, s.id))
                )
            ) AS s_row
        FROM public.subjects s
        FULL OUTER JOIN public.academic_subjects asub ON asub.id = s.id
        WHERE COALESCE(asub.school_id, s.school_id) = p_school_id
          AND (asub.deleted_at IS NULL)
        ORDER BY COALESCE(asub.name, s.name), (asub.id IS NOT NULL) DESC, (
            SELECT COUNT(*) FROM public.courses c
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (c.subject_id = COALESCE(asub.id, s.id) OR c.academic_subject_id = COALESCE(asub.id, s.id))
        ) DESC
    ) subq;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', ac.id, 'name', ac.name, 'code', ac.code, 'academic_year', ac.academic_year) ORDER BY ac.display_order, ac.name), '[]'::jsonb)
    INTO v_classes
    FROM public.academic_classes ac
    WHERE ac.school_id = p_school_id AND ac.deleted_at IS NULL AND UPPER(COALESCE(ac.status, 'ACTIVE')) = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', sec.id, 'class_id', sec.class_id, 'name', sec.name, 'code', sec.code) ORDER BY sec.display_order, sec.name), '[]'::jsonb)
    INTO v_sections
    FROM public.academic_sections sec
    WHERE sec.school_id = p_school_id AND sec.deleted_at IS NULL AND UPPER(COALESCE(sec.status, 'ACTIVE')) = 'ACTIVE';

    RETURN jsonb_build_object(
        'categories', v_categories,
        'levels', v_levels,
        'lesson_types', v_lesson_types,
        'languages', v_languages,
        'publication_statuses', v_statuses,
        'assignment_types', v_assign_types,
        'priorities', v_priorities,
        'subjects', v_subjects,
        'classes', v_classes,
        'sections', v_sections,
        'sort_options', jsonb_build_array(
            jsonb_build_object('code', 'recently_added', 'label', 'Recently Added'),
            jsonb_build_object('code', 'most_popular', 'label', 'Most Popular'),
            jsonb_build_object('code', 'highest_rated', 'label', 'Highest Rated'),
            jsonb_build_object('code', 'highest_xp', 'label', 'Highest XP'),
            jsonb_build_object('code', 'most_completed', 'label', 'Most Completed'),
            jsonb_build_object('code', 'recommended', 'label', 'Recommended')
        )
    );
END;
$$;


-- 4. Unified LMS Discovery Engine (General, Subject, Class-Section & Global Search)
CREATE OR REPLACE FUNCTION public.fn_lms_discover_catalog(
    p_school_id UUID,
    p_user_id UUID,
    p_role TEXT DEFAULT 'student',
    p_mode TEXT DEFAULT 'general',
    p_content_tab TEXT DEFAULT 'all',
    p_category TEXT DEFAULT NULL,
    p_content_type TEXT DEFAULT NULL,
    p_difficulty TEXT DEFAULT NULL,
    p_language TEXT DEFAULT NULL,
    p_subject_id UUID DEFAULT NULL,
    p_class_id UUID DEFAULT NULL,
    p_section_id UUID DEFAULT NULL,
    p_class_nav TEXT DEFAULT 'my_class',
    p_my_learning_only BOOLEAN DEFAULT FALSE,
    p_search TEXT DEFAULT NULL,
    p_sort TEXT DEFAULT 'recently_added',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 12
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_role, 'student')) NOT IN ('student', 'parent');
    v_enrolled_class_id UUID;
    v_enrolled_section_id UUID;
    v_eff_class_id UUID := p_class_id;
    v_eff_section_id UUID := p_section_id;
    v_class_name TEXT := '';
    v_section_name TEXT := '';
    v_academic_session TEXT := '2026-27';
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_mode TEXT := LOWER(COALESCE(p_mode, 'general'));
    v_tab TEXT := LOWER(COALESCE(p_content_tab, 'all'));
    v_class_nav TEXT := LOWER(COALESCE(p_class_nav, 'my_class'));
    v_sort TEXT := LOWER(COALESCE(p_sort, 'recently_added'));
    v_offset INT := GREATEST(0, (GREATEST(1, COALESCE(p_page, 1)) - 1) * GREATEST(1, COALESCE(p_page_size, 12)));
    v_limit INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 12)));
    v_featured JSONB := '[]'::jsonb;
    v_items JSONB := '[]'::jsonb;
    v_total_count INT := 0;
    v_counts JSONB := '{}'::jsonb;
    v_subject_list JSONB := '[]'::jsonb;
    v_subject_banner JSONB := NULL;
    v_recommended JSONB := '[]'::jsonb;
    v_assigned_count INT := 0;
BEGIN
    -- Resolve student enrolled class & section for authorization & defaults
    SELECT sca.class_id, sca.section_id
    INTO v_enrolled_class_id, v_enrolled_section_id
    FROM public.student_class_assignments sca
    WHERE sca.student_id = p_user_id
      AND sca.school_id = p_school_id
      AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
    ORDER BY sca.assigned_at DESC NULLS LAST
    LIMIT 1;

    -- Prevent students from querying another class/section when in class_section mode
    IF NOT v_is_staff AND v_mode = 'class_section' AND v_enrolled_class_id IS NOT NULL THEN
        IF p_class_id IS NOT NULL AND p_class_id <> v_enrolled_class_id THEN
            RAISE EXCEPTION 'ACCESS_DENIED: You cannot access another class learning space';
        END IF;
        IF p_section_id IS NOT NULL AND v_enrolled_section_id IS NOT NULL AND p_section_id <> v_enrolled_section_id THEN
            RAISE EXCEPTION 'ACCESS_DENIED: You cannot access another section learning space';
        END IF;
        v_eff_class_id := v_enrolled_class_id;
        v_eff_section_id := v_enrolled_section_id;
    ELSIF v_mode = 'class_section' AND v_eff_class_id IS NULL THEN
        v_eff_class_id := v_enrolled_class_id;
        v_eff_section_id := v_enrolled_section_id;
    END IF;

    IF v_eff_class_id IS NOT NULL THEN
        SELECT name, COALESCE(academic_year, '2026-27') INTO v_class_name, v_academic_session
        FROM public.academic_classes WHERE id = v_eff_class_id;
    END IF;
    IF v_eff_section_id IS NOT NULL THEN
        SELECT name INTO v_section_name FROM public.academic_sections WHERE id = v_eff_section_id;
    END IF;

    -- Featured courses banner (for General tab)
    SELECT COALESCE(jsonb_agg(fc), '[]'::jsonb)
    INTO v_featured
    FROM (
        SELECT jsonb_build_object(
            'id', c.id,
            'title', c.title,
            'description', COALESCE(c.description, ''),
            'thumbnail_url', COALESCE(c.thumbnail_url, ''),
            'subject_name', COALESCE(asub.name, sub.name, 'General'),
            'difficulty_level', COALESCE(c.difficulty_level, 'basic'),
            'xp_reward', COALESCE(c.xp_reward, 250),
            'estimated_duration_minutes', COALESCE(NULLIF(c.estimated_duration_minutes, 0), (SELECT COALESCE(SUM(ct.media_duration_seconds), 0)/60 FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL), 60),
            'lesson_count', (SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL),
            'completion_pct', COALESCE(en.completion_pct, 0)
        ) AS fc
        FROM public.courses c
        LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
        LEFT JOIN public.subjects sub ON sub.id = c.subject_id
        LEFT JOIN public.lms_course_enrollments en ON en.course_id = c.id AND en.student_id = p_user_id
        WHERE c.school_id = p_school_id
          AND c.deleted_at IS NULL
          AND LOWER(COALESCE(c.publication_status, 'published')) = 'published'
          AND COALESCE(c.is_featured, FALSE) = TRUE
        ORDER BY c.created_at DESC
        LIMIT 5
    ) feat;

    -- Subject list with real counts (for Subject panel & Class-Section subject pills)
    SELECT COALESCE(jsonb_agg(sr ORDER BY (sr->>'count')::INT DESC, sr->>'name'), '[]'::jsonb)
    INTO v_subject_list
    FROM (
        SELECT jsonb_build_object(
            'id', sub.id,
            'name', sub.name,
            'color', COALESCE(sub.color, '#4F46E5'),
            'icon', COALESCE(sub.icon, 'book'),
            'count', COUNT(DISTINCT c.id)::INT
        ) AS sr
        FROM public.subjects sub
        LEFT JOIN public.courses c ON c.school_id = p_school_id
            AND c.deleted_at IS NULL
            AND (v_is_staff OR LOWER(COALESCE(c.publication_status, 'published')) = 'published')
            AND (c.subject_id = sub.id OR c.academic_subject_id = sub.id)
            AND (v_mode <> 'class_section' OR v_eff_class_id IS NULL OR c.class_id IS NULL OR c.class_id = v_eff_class_id)
        WHERE sub.school_id = p_school_id
        GROUP BY sub.id, sub.name, sub.color, sub.icon
        HAVING COUNT(DISTINCT c.id) > 0
    ) s_q;

    -- Subject banner when subject selected
    IF p_subject_id IS NOT NULL THEN
        SELECT jsonb_build_object(
            'id', COALESCE(asub.id, sub.id),
            'name', COALESCE(asub.name, sub.name),
            'description', COALESCE(asub.description, 'Explore concepts, watch lessons, practice and master topics from basic to advance levels.'),
            'class_label', COALESCE(NULLIF(v_class_name, ''), 'All Grades'),
            'course_count', (SELECT COUNT(*)::INT FROM public.courses c WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND LOWER(COALESCE(c.publication_status, 'published')) = 'published' AND (c.subject_id = p_subject_id OR c.academic_subject_id = p_subject_id)),
            'material_count', (SELECT COUNT(*)::INT FROM public.lms_course_resources r JOIN public.courses c ON c.id = r.course_id WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND (c.subject_id = p_subject_id OR c.academic_subject_id = p_subject_id))
        ) INTO v_subject_banner
        FROM public.subjects sub
        FULL OUTER JOIN public.academic_subjects asub ON asub.id = sub.id
        WHERE sub.id = p_subject_id OR asub.id = p_subject_id
        LIMIT 1;
    END IF;

    -- Count assigned items for Class-Section badge
    SELECT COUNT(*)::INT INTO v_assigned_count
    FROM public.lms_teacher_assignments ta
    WHERE ta.school_id = p_school_id
      AND ta.deleted_at IS NULL
      AND LOWER(ta.publication_status) = 'published'
      AND (v_eff_class_id IS NULL OR ta.class_id IS NULL OR ta.class_id = v_eff_class_id)
      AND (v_eff_section_id IS NULL OR ta.section_id IS NULL OR ta.section_id = v_eff_section_id)
      AND (ta.target_student_ids IS NULL OR p_user_id = ANY(ta.target_student_ids) OR v_is_staff);

    -- Always compute accurate tab_counts upfront so clicking Lessons/Practice/Materials never zeroes counters
    WITH stats_courses AS (
        SELECT
            c.id,
            COALESCE(en.completion_pct, 0) AS student_pct,
            EXISTS(
                SELECT 1 FROM public.student_learning_bookmarks b
                WHERE b.student_id = p_user_id AND b.item_id = c.id::TEXT AND b.item_type = 'lms_course'
            ) AS is_bookmarked
        FROM public.courses c
        LEFT JOIN public.lms_course_enrollments en ON en.course_id = c.id AND en.student_id = p_user_id
        WHERE c.school_id = p_school_id
          AND c.deleted_at IS NULL
          AND (v_is_staff OR LOWER(COALESCE(c.publication_status, 'published')) = 'published')
          AND (p_category IS NULL OR p_category = '' OR LOWER(c.category_code) = LOWER(p_category))
          AND (p_difficulty IS NULL OR p_difficulty = '' OR LOWER(c.difficulty_level) = LOWER(p_difficulty))
          AND (p_language IS NULL OR p_language = '' OR LOWER(c.language_code) = LOWER(p_language))
          AND (p_subject_id IS NULL OR c.subject_id = p_subject_id OR c.academic_subject_id = p_subject_id)
          AND (v_mode <> 'class_section' OR v_eff_class_id IS NULL OR c.class_id IS NULL OR c.class_id = v_eff_class_id)
          AND (NOT COALESCE(p_my_learning_only, FALSE) OR en.id IS NOT NULL)
    )
    SELECT jsonb_build_object(
        'all', (SELECT COUNT(*)::INT FROM stats_courses),
        'courses', (SELECT COUNT(*)::INT FROM stats_courses),
        'in_progress', (SELECT COUNT(*)::INT FROM stats_courses WHERE student_pct > 0 AND student_pct < 100),
        'completed', (SELECT COUNT(*)::INT FROM stats_courses WHERE student_pct >= 100),
        'bookmarked', (SELECT COUNT(*)::INT FROM stats_courses WHERE is_bookmarked = TRUE),
        'lessons', (SELECT COUNT(*)::INT FROM public.course_topics ct JOIN stats_courses sc ON sc.id = ct.course_id WHERE ct.deleted_at IS NULL AND LOWER(ct.lesson_type) <> 'quiz'),
        'practice', (SELECT COUNT(*)::INT FROM public.course_topics ct JOIN stats_courses sc ON sc.id = ct.course_id WHERE ct.deleted_at IS NULL AND LOWER(ct.lesson_type) IN ('quiz', 'interactive', 'assignment')),
        'notes', (SELECT COUNT(*)::INT FROM public.lms_course_resources r JOIN stats_courses sc ON sc.id = r.course_id WHERE r.deleted_at IS NULL),
        'learning_materials', (SELECT COUNT(*)::INT FROM public.lms_course_resources r JOIN stats_courses sc ON sc.id = r.course_id WHERE r.deleted_at IS NULL)
    )
    INTO v_counts;

    -- Branch by class_section specialized views or standard course/lesson/material catalog
    IF v_mode = 'class_section' AND v_class_nav = 'assigned_by_teacher' THEN
        SELECT COUNT(*)::INT INTO v_total_count
        FROM public.lms_teacher_assignments ta
        LEFT JOIN public.courses c ON c.id = ta.course_id
        WHERE ta.school_id = p_school_id AND ta.deleted_at IS NULL AND LOWER(ta.publication_status) = 'published'
          AND (v_eff_class_id IS NULL OR ta.class_id IS NULL OR ta.class_id = v_eff_class_id)
          AND (v_eff_section_id IS NULL OR ta.section_id IS NULL OR ta.section_id = v_eff_section_id)
          AND (ta.target_student_ids IS NULL OR p_user_id = ANY(ta.target_student_ids) OR v_is_staff)
          AND (p_subject_id IS NULL OR c.subject_id = p_subject_id OR c.academic_subject_id = p_subject_id)
          AND (v_search IS NULL OR LOWER(ta.title) LIKE '%' || v_search || '%' OR LOWER(COALESCE(c.title, '')) LIKE '%' || v_search || '%');

        SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb) INTO v_items
        FROM (
            SELECT jsonb_build_object(
                'item_kind', 'assignment',
                'assignment_id', ta.id,
                'id', COALESCE(ta.course_id, ta.id),
                'course_id', ta.course_id,
                'topic_id', ta.topic_id,
                'title', ta.title,
                'description', COALESCE(ta.instructions, c.description, ''),
                'thumbnail_url', COALESCE(c.thumbnail_url, ''),
                'subject_name', COALESCE(asub.name, sub.name, 'General'),
                'content_type', CASE WHEN ta.topic_id IS NOT NULL THEN 'Lesson' ELSE 'Course' END,
                'difficulty_level', COALESCE(c.difficulty_level, 'basic'),
                'teacher_name', COALESCE(tp.full_name, 'Teacher'),
                'priority', ta.priority,
                'requirement_type', ta.requirement_type,
                'is_mandatory', LOWER(ta.requirement_type) = 'mandatory',
                'assigned_date', ta.start_date,
                'due_date', ta.due_date,
                'xp_reward', ta.xp_reward,
                'lesson_count', COALESCE((SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.course_id = ta.course_id AND ct.deleted_at IS NULL), 1),
                'estimated_duration_minutes', COALESCE(NULLIF(c.estimated_duration_minutes, 0), 30),
                'completion_pct', CASE WHEN ta.topic_id IS NOT NULL THEN CASE WHEN EXISTS(SELECT 1 FROM public.student_topic_progress stp WHERE stp.topic_id = ta.topic_id AND stp.student_id = p_user_id AND stp.completed = TRUE) THEN 100 ELSE 0 END ELSE COALESCE(en.completion_pct, 0) END,
                'is_bookmarked', EXISTS(SELECT 1 FROM public.student_learning_bookmarks b WHERE b.student_id = p_user_id AND b.item_id = COALESCE(ta.course_id, ta.id)::TEXT)
            ) AS row_obj
            FROM public.lms_teacher_assignments ta
            LEFT JOIN public.courses c ON c.id = ta.course_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.profiles tp ON tp.id = ta.teacher_id
            LEFT JOIN public.lms_course_enrollments en ON en.course_id = c.id AND en.student_id = p_user_id
            WHERE ta.school_id = p_school_id AND ta.deleted_at IS NULL AND LOWER(ta.publication_status) = 'published'
              AND (v_eff_class_id IS NULL OR ta.class_id IS NULL OR ta.class_id = v_eff_class_id)
              AND (v_eff_section_id IS NULL OR ta.section_id IS NULL OR ta.section_id = v_eff_section_id)
              AND (ta.target_student_ids IS NULL OR p_user_id = ANY(ta.target_student_ids) OR v_is_staff)
              AND (p_subject_id IS NULL OR c.subject_id = p_subject_id OR c.academic_subject_id = p_subject_id)
              AND (v_search IS NULL OR LOWER(ta.title) LIKE '%' || v_search || '%' OR LOWER(COALESCE(c.title, '')) LIKE '%' || v_search || '%')
            ORDER BY (LOWER(ta.requirement_type) = 'mandatory') DESC, ta.due_date ASC NULLS LAST, ta.created_at DESC
            OFFSET v_offset LIMIT v_limit
        ) q_assgn;

    ELSIF (v_mode = 'class_section' AND v_class_nav IN ('class_resources', 'study_material'))
       OR v_tab IN ('notes', 'learning_materials') THEN
        SELECT COUNT(*)::INT INTO v_total_count
        FROM public.lms_course_resources r
        JOIN public.courses c ON c.id = r.course_id
        WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND r.is_published = TRUE AND c.deleted_at IS NULL
          AND (p_subject_id IS NULL OR c.subject_id = p_subject_id OR c.academic_subject_id = p_subject_id)
          AND (v_mode <> 'class_section' OR v_eff_class_id IS NULL OR c.class_id IS NULL OR c.class_id = v_eff_class_id)
          AND (v_search IS NULL OR LOWER(r.title) LIKE '%' || v_search || '%' OR LOWER(COALESCE(r.description, '')) LIKE '%' || v_search || '%');

        SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb) INTO v_items
        FROM (
            SELECT jsonb_build_object(
                'item_kind', 'resource',
                'resource_id', r.id,
                'id', c.id,
                'course_id', c.id,
                'topic_id', r.topic_id,
                'title', r.title,
                'description', COALESCE(r.description, c.title),
                'thumbnail_url', COALESCE(c.thumbnail_url, ''),
                'subject_name', COALESCE(asub.name, sub.name, 'General'),
                'content_type', UPPER(r.resource_type),
                'difficulty_level', COALESCE(c.difficulty_level, 'basic'),
                'file_url', COALESCE(r.file_url, r.external_url),
                'file_name', r.file_name,
                'file_size_bytes', r.file_size_bytes,
                'is_downloadable', r.is_downloadable,
                'xp_reward', 25,
                'lesson_count', 1,
                'estimated_duration_minutes', 10,
                'completion_pct', 0,
                'is_bookmarked', EXISTS(SELECT 1 FROM public.student_learning_bookmarks b WHERE b.student_id = p_user_id AND b.item_id = r.id::TEXT)
            ) AS row_obj
            FROM public.lms_course_resources r
            JOIN public.courses c ON c.id = r.course_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND r.is_published = TRUE AND c.deleted_at IS NULL
              AND (p_subject_id IS NULL OR c.subject_id = p_subject_id OR c.academic_subject_id = p_subject_id)
              AND (v_mode <> 'class_section' OR v_eff_class_id IS NULL OR c.class_id IS NULL OR c.class_id = v_eff_class_id)
              AND (v_search IS NULL OR LOWER(r.title) LIKE '%' || v_search || '%' OR LOWER(COALESCE(r.description, '')) LIKE '%' || v_search || '%')
            ORDER BY r.sort_order ASC, r.created_at DESC
            OFFSET v_offset LIMIT v_limit
        ) q_res;

    ELSIF v_tab IN ('lessons', 'practice') OR (v_mode = 'class_section' AND v_class_nav = 'practice_revision') THEN
        SELECT COUNT(*)::INT INTO v_total_count
        FROM public.course_topics ct
        JOIN public.course_chapters ch ON ch.id = ct.chapter_id
        JOIN public.courses c ON c.id = ch.course_id
        WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ch.deleted_at IS NULL AND ct.deleted_at IS NULL
          AND (v_is_staff OR (LOWER(COALESCE(c.publication_status, 'published')) = 'published' AND ct.is_published = TRUE))
          AND (p_subject_id IS NULL OR c.subject_id = p_subject_id OR c.academic_subject_id = p_subject_id)
          AND (p_difficulty IS NULL OR p_difficulty = '' OR LOWER(c.difficulty_level) = LOWER(p_difficulty))
          AND (p_content_type IS NULL OR p_content_type = '' OR LOWER(ct.lesson_type) = LOWER(p_content_type))
          AND (v_mode <> 'class_section' OR v_eff_class_id IS NULL OR c.class_id IS NULL OR c.class_id = v_eff_class_id)
          AND (
              (v_tab = 'practice' OR v_class_nav = 'practice_revision') AND LOWER(ct.lesson_type) IN ('quiz', 'interactive', 'assignment')
              OR (v_tab = 'lessons' AND LOWER(ct.lesson_type) NOT IN ('quiz'))
          )
          AND (v_search IS NULL OR LOWER(ct.title) LIKE '%' || v_search || '%' OR LOWER(c.title) LIKE '%' || v_search || '%');

        SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb) INTO v_items
        FROM (
            SELECT jsonb_build_object(
                'item_kind', CASE WHEN LOWER(ct.lesson_type) = 'quiz' THEN 'practice' ELSE 'lesson' END,
                'id', c.id,
                'course_id', c.id,
                'topic_id', ct.id,
                'title', ct.title,
                'description', COALESCE(ct.summary, ch.title || ' • ' || c.title),
                'thumbnail_url', COALESCE(NULLIF(ct.thumbnail_url, ''), c.thumbnail_url, ''),
                'subject_name', COALESCE(asub.name, sub.name, 'General'),
                'content_type', INITCAP(ct.lesson_type),
                'lesson_type', LOWER(ct.lesson_type),
                'difficulty_level', COALESCE(c.difficulty_level, 'basic'),
                'xp_reward', COALESCE(ct.xp_reward, 50),
                'lesson_count', 1,
                'estimated_duration_minutes', GREATEST(1, COALESCE(ct.media_duration_seconds, 600) / 60),
                'completion_pct', CASE WHEN COALESCE(stp.completed, FALSE) THEN 100 ELSE ROUND(COALESCE(stp.progress_pct, 0)) END,
                'exam_id', ct.exam_id,
                'is_bookmarked', EXISTS(SELECT 1 FROM public.student_learning_bookmarks b WHERE b.student_id = p_user_id AND b.item_id = ct.id::TEXT)
            ) AS row_obj
            FROM public.course_topics ct
            JOIN public.course_chapters ch ON ch.id = ct.chapter_id
            JOIN public.courses c ON c.id = ch.course_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.student_topic_progress stp ON stp.topic_id = ct.id AND stp.student_id = p_user_id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ch.deleted_at IS NULL AND ct.deleted_at IS NULL
              AND (v_is_staff OR (LOWER(COALESCE(c.publication_status, 'published')) = 'published' AND ct.is_published = TRUE))
              AND (p_subject_id IS NULL OR c.subject_id = p_subject_id OR c.academic_subject_id = p_subject_id)
              AND (p_difficulty IS NULL OR p_difficulty = '' OR LOWER(c.difficulty_level) = LOWER(p_difficulty))
              AND (p_content_type IS NULL OR p_content_type = '' OR LOWER(ct.lesson_type) = LOWER(p_content_type))
              AND (v_mode <> 'class_section' OR v_eff_class_id IS NULL OR c.class_id IS NULL OR c.class_id = v_eff_class_id)
              AND (
                  (v_tab = 'practice' OR v_class_nav = 'practice_revision') AND LOWER(ct.lesson_type) IN ('quiz', 'interactive', 'assignment')
                  OR (v_tab = 'lessons' AND LOWER(ct.lesson_type) NOT IN ('quiz'))
              )
              AND (v_search IS NULL OR LOWER(ct.title) LIKE '%' || v_search || '%' OR LOWER(c.title) LIKE '%' || v_search || '%')
            ORDER BY c.created_at DESC, ch.chapter_order ASC, ct.topic_order ASC
            OFFSET v_offset LIMIT v_limit
        ) q_les;

    ELSE
        -- Standard Courses Catalog with full dynamic filtering, sorting, progress & bookmarks
        WITH filtered_courses AS (
            SELECT
                c.*,
                COALESCE(asub.name, sub.name, 'General') AS resolved_subject_name,
                COALESCE(tp.full_name, 'Faculty') AS teacher_name,
                COALESCE(en.completion_pct, 0) AS student_pct,
                EXISTS(SELECT 1 FROM public.student_learning_bookmarks b WHERE b.student_id = p_user_id AND b.item_id = c.id::TEXT AND b.item_type = 'lms_course') AS is_bookmarked,
                (SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL AND COALESCE(ct.is_published, TRUE) = TRUE) AS actual_lesson_count,
                GREATEST(15, COALESCE(NULLIF(c.estimated_duration_minutes, 0), (SELECT COALESCE(SUM(ct.media_duration_seconds), 0) / 60 FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL)))::INT AS calc_duration_min,
                EXISTS(SELECT 1 FROM public.lms_teacher_assignments ta WHERE ta.course_id = c.id AND ta.deleted_at IS NULL AND LOWER(ta.requirement_type) = 'mandatory' AND (v_eff_class_id IS NULL OR ta.class_id IS NULL OR ta.class_id = v_eff_class_id)) AS is_mandatory_assigned
            FROM public.courses c
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.profiles tp ON tp.id = c.teacher_id
            LEFT JOIN public.lms_course_enrollments en ON en.course_id = c.id AND en.student_id = p_user_id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (v_is_staff OR LOWER(COALESCE(c.publication_status, 'published')) = 'published')
              AND (p_category IS NULL OR p_category = '' OR LOWER(c.category_code) = LOWER(p_category))
              AND (p_difficulty IS NULL OR p_difficulty = '' OR LOWER(c.difficulty_level) = LOWER(p_difficulty))
              AND (p_language IS NULL OR p_language = '' OR LOWER(c.language_code) = LOWER(p_language))
              AND (p_subject_id IS NULL OR c.subject_id = p_subject_id OR c.academic_subject_id = p_subject_id)
              AND (p_content_type IS NULL OR p_content_type = '' OR EXISTS(SELECT 1 FROM public.course_topics ct2 WHERE ct2.course_id = c.id AND ct2.deleted_at IS NULL AND LOWER(ct2.lesson_type) = LOWER(p_content_type)))
              AND (v_mode <> 'class_section' OR v_eff_class_id IS NULL OR c.class_id IS NULL OR c.class_id = v_eff_class_id)
              AND (NOT COALESCE(p_my_learning_only, FALSE) OR en.id IS NOT NULL)
              AND (
                  v_search IS NULL OR LOWER(c.title) LIKE '%' || v_search || '%' OR LOWER(COALESCE(c.description, '')) LIKE '%' || v_search || '%' OR LOWER(COALESCE(asub.name, sub.name, '')) LIKE '%' || v_search || '%'
                  OR EXISTS(SELECT 1 FROM public.course_topics ct3 WHERE ct3.course_id = c.id AND ct3.deleted_at IS NULL AND LOWER(ct3.title) LIKE '%' || v_search || '%')
              )
              AND (
                  v_tab IN ('all', 'courses')
                  OR (v_tab = 'in_progress' AND COALESCE(en.completion_pct, 0) > 0 AND COALESCE(en.completion_pct, 0) < 100)
                  OR (v_tab = 'completed' AND COALESCE(en.completion_pct, 0) >= 100)
                  OR (v_tab = 'bookmarked' AND EXISTS(SELECT 1 FROM public.student_learning_bookmarks b WHERE b.student_id = p_user_id AND b.item_id = c.id::TEXT AND b.item_type = 'lms_course'))
              )
        )
        SELECT
            (SELECT COUNT(*)::INT FROM filtered_courses),
            COALESCE((SELECT jsonb_agg(row_obj) FROM (
                SELECT jsonb_build_object(
                    'item_kind', 'course',
                    'id', fc.id,
                    'course_id', fc.id,
                    'course_code', fc.course_code,
                    'title', fc.title,
                    'description', COALESCE(fc.description, ''),
                    'thumbnail_url', COALESCE(fc.thumbnail_url, ''),
                    'subject_id', COALESCE(fc.academic_subject_id, fc.subject_id),
                    'subject_name', fc.resolved_subject_name,
                    'category_code', COALESCE(fc.category_code, 'GENERAL'),
                    'difficulty_level', COALESCE(fc.difficulty_level, 'basic'),
                    'language_code', COALESCE(fc.language_code, 'EN'),
                    'publication_status', COALESCE(fc.publication_status, 'published'),
                    'content_type', 'Course',
                    'teacher_name', fc.teacher_name,
                    'lesson_count', fc.actual_lesson_count,
                    'estimated_duration_minutes', fc.calc_duration_min,
                    'xp_reward', COALESCE(fc.xp_reward, 250),
                    'rating_avg', COALESCE(fc.rating_avg, 4.8),
                    'rating_count', COALESCE(fc.rating_count, 0),
                    'completion_pct', ROUND(fc.student_pct),
                    'is_bookmarked', fc.is_bookmarked,
                    'is_mandatory', fc.is_mandatory_assigned,
                    'is_featured', COALESCE(fc.is_featured, FALSE),
                    'created_at', fc.created_at
                ) AS row_obj
                FROM filtered_courses fc
                ORDER BY
                    CASE WHEN v_sort = 'highest_xp' THEN COALESCE(fc.xp_reward, 0) ELSE 0 END DESC,
                    CASE WHEN v_sort = 'highest_rated' THEN COALESCE(fc.rating_avg, 0) ELSE 0 END DESC,
                    CASE WHEN v_sort = 'most_popular' THEN COALESCE(fc.enrollment_count, 0) ELSE 0 END DESC,
                    CASE WHEN v_sort = 'most_completed' THEN fc.student_pct ELSE 0 END DESC,
                    CASE WHEN v_sort = 'recommended' THEN (COALESCE(fc.is_featured, FALSE)::INT * 100 + COALESCE(fc.rating_avg, 0)) ELSE 0 END DESC,
                    fc.is_mandatory_assigned DESC,
                    fc.created_at DESC
                OFFSET v_offset LIMIT v_limit
            ) ord_q), '[]'::jsonb)
        INTO v_total_count, v_items;
    END IF;

    -- Recommended courses (respecting class authorization)
    SELECT COALESCE(jsonb_agg(rc), '[]'::jsonb) INTO v_recommended
    FROM (
        SELECT jsonb_build_object(
            'id', c.id,
            'title', c.title,
            'subject_name', COALESCE(asub.name, sub.name, 'General'),
            'difficulty_level', COALESCE(c.difficulty_level, 'basic'),
            'thumbnail_url', COALESCE(c.thumbnail_url, ''),
            'xp_reward', COALESCE(c.xp_reward, 250),
            'lesson_count', (SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL),
            'completion_pct', COALESCE(en.completion_pct, 0)
        ) AS rc
        FROM public.courses c
        LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
        LEFT JOIN public.subjects sub ON sub.id = c.subject_id
        LEFT JOIN public.lms_course_enrollments en ON en.course_id = c.id AND en.student_id = p_user_id
        WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
          AND LOWER(COALESCE(c.publication_status, 'published')) = 'published'
          AND (p_subject_id IS NULL OR c.subject_id = p_subject_id OR c.academic_subject_id = p_subject_id)
          AND (v_enrolled_class_id IS NULL OR c.class_id IS NULL OR c.class_id = v_enrolled_class_id OR v_is_staff)
          AND COALESCE(en.completion_pct, 0) < 100
        ORDER BY (COALESCE(en.completion_pct, 0) > 0) DESC, c.is_featured DESC, c.rating_avg DESC NULLS LAST
        LIMIT 4
    ) r_q;

    RETURN jsonb_build_object(
        'mode', v_mode,
        'content_tab', v_tab,
        'class_nav', v_class_nav,
        'featured_courses', v_featured,
        'subjects', v_subject_list,
        'subject_banner', v_subject_banner,
        'recommended_courses', v_recommended,
        'tab_counts', COALESCE(v_counts, '{}'::jsonb),
        'assigned_count', v_assigned_count,
        'class_banner', jsonb_build_object(
            'class_id', v_eff_class_id,
            'class_name', NULLIF(v_class_name, ''),
            'section_id', v_eff_section_id,
            'section_name', NULLIF(v_section_name, ''),
            'academic_session', v_academic_session
        ),
        'items', v_items,
        'total_count', v_total_count,
        'page', GREATEST(1, COALESCE(p_page, 1)),
        'page_size', v_limit,
        'has_more', (v_offset + v_limit) < v_total_count
    );
END;
$$;


-- 5. Course Detail Workspace (3-Panel Structure, Lock Rules, Achievements, Resources)
CREATE OR REPLACE FUNCTION public.fn_lms_get_course_detail(
    p_school_id UUID,
    p_course_id UUID,
    p_user_id UUID,
    p_role TEXT DEFAULT 'student'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_role, 'student')) NOT IN ('student', 'parent');
    v_course RECORD;
    v_seq_unlock BOOLEAN := FALSE;
    v_enrolled RECORD;
    v_progress JSONB;
    v_chapters JSONB := '[]'::jsonb;
    v_resources JSONB := '[]'::jsonb;
    v_achievements JSONB := '[]'::jsonb;
    v_earned_xp INT := 0;
    v_total_xp INT := 0;
    v_prev_completed BOOLEAN := TRUE;
    v_ch_rec RECORD;
    v_top_rec RECORD;
    v_lessons_arr JSONB;
    v_next_lesson JSONB := NULL;
    v_is_locked BOOLEAN;
    v_is_completed BOOLEAN;
BEGIN
    SELECT c.*,
           COALESCE(asub.name, sub.name, 'General') AS subject_name,
           COALESCE(ac.name, 'All Classes') AS class_name,
           COALESCE(tp.full_name, 'Faculty') AS teacher_name,
           tp.avatar_url AS teacher_avatar
    INTO v_course
    FROM public.courses c
    LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
    LEFT JOIN public.subjects sub ON sub.id = c.subject_id
    LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
    LEFT JOIN public.profiles tp ON tp.id = c.teacher_id
    WHERE c.id = p_course_id AND c.school_id = p_school_id AND c.deleted_at IS NULL
    LIMIT 1;

    IF v_course.id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Course not found';
    END IF;
    IF NOT v_is_staff AND LOWER(COALESCE(v_course.publication_status, 'published')) <> 'published' THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Course is not published yet';
    END IF;

    v_seq_unlock := COALESCE((v_course.completion_criteria->>'sequential_unlock')::BOOLEAN, FALSE);

    -- Recompute & ensure enrollment row exists for tracking
    v_progress := public.fn_lms_recompute_enrollment(p_school_id, p_course_id, p_user_id);

    SELECT * INTO v_enrolled
    FROM public.lms_course_enrollments
    WHERE course_id = p_course_id AND student_id = p_user_id;

    -- Build chapters with nested lessons & lock evaluation
    FOR v_ch_rec IN
        SELECT * FROM public.course_chapters
        WHERE course_id = p_course_id AND deleted_at IS NULL
          AND (v_is_staff OR COALESCE(is_published, TRUE) = TRUE)
        ORDER BY chapter_order ASC, created_at ASC
    LOOP
        v_lessons_arr := '[]'::jsonb;
        FOR v_top_rec IN
            SELECT ct.*,
                   COALESCE(stp.completed, FALSE) AS stp_completed,
                   COALESCE(stp.progress_pct, 0) AS stp_pct,
                   COALESCE(stp.last_position_seconds, 0) AS stp_pos,
                   COALESCE(stp.time_spent_seconds, 0) AS stp_time,
                   COALESCE(stp.xp_amount_awarded, 0) AS stp_xp_awarded
            FROM public.course_topics ct
            LEFT JOIN public.student_topic_progress stp ON stp.topic_id = ct.id AND stp.student_id = p_user_id
            WHERE ct.chapter_id = v_ch_rec.id AND ct.deleted_at IS NULL
              AND (v_is_staff OR COALESCE(ct.is_published, TRUE) = TRUE)
            ORDER BY ct.topic_order ASC, ct.created_at ASC
        LOOP
            v_is_completed := COALESCE(v_top_rec.stp_completed, FALSE);
            v_is_locked := (NOT v_is_staff) AND (
                COALESCE(v_top_rec.is_locked_by_default, FALSE) AND NOT v_prev_completed
                OR (v_seq_unlock AND NOT v_prev_completed AND NOT v_is_completed)
            );
            v_total_xp := v_total_xp + COALESCE(v_top_rec.xp_reward, 50);
            IF v_is_completed THEN
                v_earned_xp := v_earned_xp + COALESCE(NULLIF(v_top_rec.stp_xp_awarded, 0), v_top_rec.xp_reward, 50);
            ELSIF v_next_lesson IS NULL THEN
                v_next_lesson := jsonb_build_object(
                    'id', v_top_rec.id,
                    'title', v_top_rec.title,
                    'lesson_type', LOWER(COALESCE(v_top_rec.lesson_type, 'text')),
                    'duration_minutes', GREATEST(1, COALESCE(v_top_rec.media_duration_seconds, 600) / 60),
                    'thumbnail_url', COALESCE(NULLIF(v_top_rec.thumbnail_url, ''), v_course.thumbnail_url, ''),
                    'is_locked', v_is_locked
                );
            END IF;

            v_lessons_arr := v_lessons_arr || jsonb_build_object(
                'id', v_top_rec.id,
                'chapter_id', v_ch_rec.id,
                'chapter_title', v_ch_rec.title,
                'title', v_top_rec.title,
                'topic_order', v_top_rec.topic_order,
                'lesson_type', LOWER(COALESCE(v_top_rec.lesson_type, 'text')),
                'duration_seconds', COALESCE(v_top_rec.media_duration_seconds, 480),
                'duration_minutes', GREATEST(1, COALESCE(v_top_rec.media_duration_seconds, 480) / 60),
                'xp_reward', COALESCE(v_top_rec.xp_reward, 50),
                'completed', v_is_completed,
                'progress_pct', CASE WHEN v_is_completed THEN 100 ELSE ROUND(COALESCE(v_top_rec.stp_pct, 0)) END,
                'last_position_seconds', COALESCE(v_top_rec.stp_pos, 0),
                'time_spent_seconds', COALESCE(v_top_rec.stp_time, 0),
                'is_locked', v_is_locked,
                'is_mandatory', COALESCE(v_top_rec.is_mandatory, TRUE),
                'exam_id', v_top_rec.exam_id,
                'thumbnail_url', COALESCE(NULLIF(v_top_rec.thumbnail_url, ''), v_course.thumbnail_url, ''),
                'is_published', COALESCE(v_top_rec.is_published, TRUE)
            );
            v_prev_completed := v_is_completed;
        END LOOP;

        v_chapters := v_chapters || jsonb_build_object(
            'id', v_ch_rec.id,
            'title', v_ch_rec.title,
            'description', COALESCE(v_ch_rec.description, ''),
            'chapter_order', v_ch_rec.chapter_order,
            'xp_reward', COALESCE(v_ch_rec.xp_reward, 100),
            'is_published', COALESCE(v_ch_rec.is_published, TRUE),
            'lessons', v_lessons_arr
        );
    END LOOP;

    -- Resources for this course
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id,
        'topic_id', r.topic_id,
        'title', r.title,
        'description', COALESCE(r.description, ''),
        'resource_type', r.resource_type,
        'file_url', COALESCE(r.file_url, r.external_url),
        'file_name', r.file_name,
        'file_size_bytes', r.file_size_bytes,
        'is_downloadable', r.is_downloadable
    ) ORDER BY r.sort_order, r.created_at), '[]'::jsonb)
    INTO v_resources
    FROM public.lms_course_resources r
    WHERE r.course_id = p_course_id AND r.school_id = p_school_id AND r.deleted_at IS NULL AND r.is_published = TRUE;

    -- Achievements relevant to LMS progress
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', a.id,
        'name', a.name,
        'description', a.description,
        'criteria', a.criteria,
        'xp_reward', a.xp_reward,
        'unlocked', (sa.id IS NOT NULL OR ((v_progress->>'completed_lessons')::INT >= COALESCE((a.rule_params->>'min_lessons')::INT, 3)))
    )), '[]'::jsonb)
    INTO v_achievements
    FROM public.achievements a
    LEFT JOIN public.student_achievements sa ON sa.achievement_id = a.id AND sa.student_id = p_user_id
    WHERE a.school_id = p_school_id AND a.is_active = TRUE
      AND a.rule_type IN ('lms_lessons_completed', 'lms_courses_completed')
    LIMIT 3;

    RETURN jsonb_build_object(
        'course', jsonb_build_object(
            'id', v_course.id,
            'course_code', v_course.course_code,
            'title', v_course.title,
            'description', COALESCE(v_course.description, ''),
            'thumbnail_url', COALESCE(v_course.thumbnail_url, ''),
            'subject_id', COALESCE(v_course.academic_subject_id, v_course.subject_id),
            'subject_name', v_course.subject_name,
            'class_id', v_course.class_id,
            'class_name', v_course.class_name,
            'difficulty_level', COALESCE(v_course.difficulty_level, 'basic'),
            'category_code', COALESCE(v_course.category_code, 'GENERAL'),
            'language_code', COALESCE(v_course.language_code, 'EN'),
            'publication_status', COALESCE(v_course.publication_status, 'published'),
            'teacher_name', v_course.teacher_name,
            'teacher_avatar', v_course.teacher_avatar,
            'estimated_duration_minutes', GREATEST(15, COALESCE(NULLIF(v_course.estimated_duration_minutes, 0), 80)),
            'total_lessons', (v_progress->>'total_lessons')::INT,
            'completed_lessons', (v_progress->>'completed_lessons')::INT,
            'completion_pct', (v_progress->>'completion_pct')::NUMERIC,
            'xp_available', GREATEST(COALESCE(v_course.xp_reward, 250), v_total_xp),
            'xp_earned', v_earned_xp + CASE WHEN COALESCE(v_enrolled.course_xp_awarded, FALSE) THEN COALESCE(v_course.xp_reward, 250) ELSE 0 END,
            'rating_avg', COALESCE(v_course.rating_avg, 4.8),
            'rating_count', COALESCE(v_course.rating_count, 0),
            'my_rating', v_enrolled.rating,
            'learning_objectives', COALESCE(v_course.learning_objectives, '[]'::jsonb),
            'prerequisites', COALESCE(v_course.prerequisites, '[]'::jsonb),
            'completion_criteria', COALESCE(v_course.completion_criteria, '{}'::jsonb),
            'last_topic_id', v_enrolled.last_topic_id,
            'is_bookmarked', EXISTS(SELECT 1 FROM public.student_learning_bookmarks b WHERE b.student_id = p_user_id AND b.item_id = v_course.id::TEXT AND b.item_type = 'lms_course')
        ),
        'chapters', v_chapters,
        'resources', v_resources,
        'achievements', v_achievements,
        'next_lesson', v_next_lesson
    );
END;
$$;


-- 6. Lesson Detail Player Loader
CREATE OR REPLACE FUNCTION public.fn_lms_get_lesson_detail(
    p_school_id UUID,
    p_course_id UUID,
    p_topic_id UUID,
    p_user_id UUID,
    p_role TEXT DEFAULT 'student'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_role, 'student')) NOT IN ('student', 'parent');
    v_top RECORD;
    v_stp RECORD;
    v_prev_id UUID;
    v_next_id UUID;
    v_prev_obj JSONB := NULL;
    v_next_obj JSONB := NULL;
    v_resources JSONB := '[]'::jsonb;
    v_notes JSONB := '[]'::jsonb;
    v_exam_info JSONB := NULL;
BEGIN
    SELECT ct.*, ch.title AS chapter_title, ch.course_id AS ch_course_id, c.title AS course_title,
           c.publication_status AS course_status
    INTO v_top
    FROM public.course_topics ct
    JOIN public.course_chapters ch ON ch.id = ct.chapter_id
    JOIN public.courses c ON c.id = ch.course_id
    WHERE ct.id = p_topic_id AND ch.course_id = p_course_id AND c.school_id = p_school_id
      AND ct.deleted_at IS NULL AND ch.deleted_at IS NULL AND c.deleted_at IS NULL
    LIMIT 1;

    IF v_top.id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Lesson not found';
    END IF;
    IF NOT v_is_staff AND (LOWER(COALESCE(v_top.course_status, 'published')) <> 'published' OR NOT COALESCE(v_top.is_published, TRUE)) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Lesson is not published';
    END IF;

    -- Record last accessed lesson on enrollment
    INSERT INTO public.lms_course_enrollments (school_id, course_id, student_id, last_topic_id, last_accessed_at)
    VALUES (p_school_id, p_course_id, p_user_id, p_topic_id, NOW())
    ON CONFLICT (course_id, student_id) DO UPDATE SET
        last_topic_id = p_topic_id,
        last_accessed_at = NOW();

    SELECT * INTO v_stp
    FROM public.student_topic_progress
    WHERE topic_id = p_topic_id AND student_id = p_user_id;

    -- Previous & next lesson IDs across ordered chapters/topics
    WITH ordered AS (
        SELECT ct2.id,
               LAG(ct2.id) OVER (ORDER BY ch2.chapter_order ASC, ct2.topic_order ASC, ct2.created_at ASC) AS prev_id,
               LEAD(ct2.id) OVER (ORDER BY ch2.chapter_order ASC, ct2.topic_order ASC, ct2.created_at ASC) AS next_id
        FROM public.course_topics ct2
        JOIN public.course_chapters ch2 ON ch2.id = ct2.chapter_id
        WHERE ch2.course_id = p_course_id AND ct2.deleted_at IS NULL AND ch2.deleted_at IS NULL
          AND (v_is_staff OR COALESCE(ct2.is_published, TRUE) = TRUE)
    )
    SELECT prev_id, next_id INTO v_prev_id, v_next_id FROM ordered WHERE id = p_topic_id;

    IF v_prev_id IS NOT NULL THEN
        SELECT jsonb_build_object(
            'id', id, 'title', title,
            'lesson_type', LOWER(COALESCE(lesson_type, 'text')),
            'duration_minutes', GREATEST(1, COALESCE(media_duration_seconds, 600) / 60),
            'thumbnail_url', COALESCE(thumbnail_url, '')
        ) INTO v_prev_obj FROM public.course_topics WHERE id = v_prev_id;
    END IF;

    IF v_next_id IS NOT NULL THEN
        SELECT jsonb_build_object(
            'id', id, 'title', title,
            'lesson_type', LOWER(COALESCE(lesson_type, 'text')),
            'duration_minutes', GREATEST(1, COALESCE(media_duration_seconds, 600) / 60),
            'thumbnail_url', COALESCE(thumbnail_url, '')
        ) INTO v_next_obj FROM public.course_topics WHERE id = v_next_id;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id, 'title', r.title, 'description', COALESCE(r.description, ''),
        'resource_type', r.resource_type, 'file_url', COALESCE(r.file_url, r.external_url),
        'file_name', r.file_name, 'file_size_bytes', r.file_size_bytes, 'is_downloadable', r.is_downloadable
    ) ORDER BY r.sort_order), '[]'::jsonb)
    INTO v_resources
    FROM public.lms_course_resources r
    WHERE r.course_id = p_course_id AND r.school_id = p_school_id AND r.deleted_at IS NULL AND r.is_published = TRUE
      AND (r.topic_id IS NULL OR r.topic_id = p_topic_id);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', n.id, 'title', n.title, 'note_text', n.note_text, 'section_anchor', n.section_anchor,
        'highlight_text', n.highlight_text, 'highlight_color', n.highlight_color,
        'video_timestamp_sec', n.video_timestamp_sec, 'is_pinned', COALESCE(n.is_pinned, FALSE),
        'created_at', n.created_at
    ) ORDER BY COALESCE(n.is_pinned, FALSE) DESC, n.created_at DESC), '[]'::jsonb)
    INTO v_notes
    FROM public.student_learning_notes n
    WHERE n.school_id = p_school_id AND n.student_id = p_user_id AND n.deleted_at IS NULL
      AND (n.topic_id = p_topic_id OR n.course_id = p_course_id);

    IF v_top.exam_id IS NOT NULL THEN
        SELECT jsonb_build_object(
            'exam_id', e.id,
            'title', e.title,
            'duration_minutes', COALESCE(e.duration_minutes, 15),
            'total_marks', COALESCE(e.total_marks, 100),
            'passing_marks', COALESCE(e.passing_marks, 40),
            'instructions', COALESCE(e.instructions, 'Answer all questions carefully.'),
            'question_count', (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.exam_id = e.id),
            'xp_reward', COALESCE(NULLIF(e.xp_reward, 0), v_top.xp_reward, 75),
            'latest_submission', (
                SELECT jsonb_build_object(
                    'id', es.id, 'status', es.status, 'score', es.score, 'submitted_at', es.submitted_at
                )
                FROM public.exam_submissions es
                WHERE es.exam_id = e.id AND es.student_id = p_user_id
                ORDER BY es.submitted_at DESC NULLS LAST LIMIT 1
            )
        ) INTO v_exam_info
        FROM public.exams e WHERE e.id = v_top.exam_id;
    END IF;

    RETURN jsonb_build_object(
        'lesson', jsonb_build_object(
            'id', v_top.id,
            'course_id', p_course_id,
            'chapter_id', v_top.chapter_id,
            'chapter_title', v_top.chapter_title,
            'course_title', v_top.course_title,
            'title', v_top.title,
            'summary', COALESCE(v_top.summary, ''),
            'lesson_type', LOWER(COALESCE(v_top.lesson_type, 'text')),
            'content', COALESCE(v_top.content, ''),
            'rich_content_json', COALESCE(v_top.rich_content_json, '{}'::jsonb),
            'media_url', v_top.media_url,
            'media_duration_seconds', COALESCE(v_top.media_duration_seconds, 480),
            'thumbnail_url', v_top.thumbnail_url,
            'captions_url', v_top.captions_url,
            'captions_json', COALESCE(v_top.captions_json, '[]'::jsonb),
            'slides_json', COALESCE(v_top.slides_json, '[]'::jsonb),
            'images_json', COALESCE(v_top.images_json, '[]'::jsonb),
            'interactive_config', COALESCE(v_top.interactive_config, '{}'::jsonb),
            'diagram_url', v_top.diagram_url,
            'diagram_caption', v_top.diagram_caption,
            'learning_outcomes', COALESCE(v_top.learning_outcomes, '[]'::jsonb),
            'key_takeaways', COALESCE(v_top.key_takeaways, '[]'::jsonb),
            'completion_criteria', COALESCE(v_top.completion_criteria, '{}'::jsonb),
            'xp_reward', COALESCE(v_top.xp_reward, 50),
            'exam_id', v_top.exam_id,
            'homework_id', v_top.homework_id,
            'quiz_info', v_exam_info,
            'is_bookmarked', EXISTS(SELECT 1 FROM public.student_learning_bookmarks b WHERE b.student_id = p_user_id AND b.item_id = v_top.id::TEXT)
        ),
        'progress', jsonb_build_object(
            'completed', COALESCE(v_stp.completed, FALSE),
            'progress_pct', CASE WHEN COALESCE(v_stp.completed, FALSE) THEN 100 ELSE COALESCE(v_stp.progress_pct, 0) END,
            'last_position_seconds', COALESCE(v_stp.last_position_seconds, 0),
            'last_page', COALESCE(v_stp.last_page, 0),
            'last_slide', COALESCE(v_stp.last_slide, 0),
            'scroll_pct', COALESCE(v_stp.scroll_pct, 0),
            'time_spent_seconds', COALESCE(v_stp.time_spent_seconds, 0),
            'xp_awarded', COALESCE(v_stp.xp_awarded, FALSE)
        ),
        'previous_lesson_id', v_prev_id,
        'next_lesson_id', v_next_id,
        'previous_lesson', v_prev_obj,
        'next_lesson', v_next_obj,
        'resources', v_resources,
        'notes', v_notes
    );
END;
$$;


-- 7. Server-Authoritative Progress & Completion Verification + Idempotent XP Award Descriptor
CREATE OR REPLACE FUNCTION public.fn_lms_save_lesson_progress(
    p_school_id UUID,
    p_user_id UUID,
    p_course_id UUID,
    p_topic_id UUID,
    p_position_sec INT DEFAULT 0,
    p_last_page INT DEFAULT 0,
    p_last_slide INT DEFAULT 0,
    p_scroll_pct NUMERIC DEFAULT 0,
    p_time_delta_sec INT DEFAULT 0,
    p_mark_complete BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_top RECORD;
    v_existing RECORD;
    v_new_pos INT;
    v_new_page INT;
    v_new_slide INT;
    v_new_scroll NUMERIC(5,2);
    v_new_time INT;
    v_dur INT;
    v_watch_pct NUMERIC(5,2) := 0;
    v_calc_pct NUMERIC(5,2) := 0;
    v_min_watch_pct NUMERIC := 80;
    v_min_scroll_pct NUMERIC := 60;
    v_should_complete BOOLEAN := FALSE;
    v_already_completed BOOLEAN := FALSE;
    v_award_requests JSONB := '[]'::jsonb;
    v_course_status JSONB;
    v_xp_rule_code TEXT;
    v_enr RECORD;
    v_course_xp INT := 250;
BEGIN
    SELECT ct.*, COALESCE(c.xp_reward, 250) AS c_xp
    INTO v_top
    FROM public.course_topics ct
    JOIN public.course_chapters ch ON ch.id = ct.chapter_id
    JOIN public.courses c ON c.id = ch.course_id
    WHERE ct.id = p_topic_id AND ch.course_id = p_course_id AND c.school_id = p_school_id AND ct.deleted_at IS NULL
    LIMIT 1;

    IF v_top.id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Lesson not found';
    END IF;

    v_course_xp := COALESCE(v_top.c_xp, 250);

    -- Lock any existing progress row to guarantee atomic idempotent XP awarding
    SELECT * INTO v_existing
    FROM public.student_topic_progress
    WHERE student_id = p_user_id AND topic_id = p_topic_id
    FOR UPDATE;

    v_already_completed := COALESCE(v_existing.completed, FALSE);
    v_new_pos := GREATEST(0, COALESCE(p_position_sec, COALESCE(v_existing.last_position_seconds, 0)));
    v_new_page := GREATEST(COALESCE(v_existing.last_page, 0), COALESCE(p_last_page, 0));
    v_new_slide := GREATEST(COALESCE(v_existing.last_slide, 0), COALESCE(p_last_slide, 0));
    v_new_scroll := LEAST(100, GREATEST(COALESCE(v_existing.scroll_pct, 0), COALESCE(p_scroll_pct, 0)));
    v_new_time := LEAST(86400, COALESCE(v_existing.time_spent_seconds, 0) + GREATEST(0, LEAST(300, COALESCE(p_time_delta_sec, 0))));
    v_dur := GREATEST(1, COALESCE(NULLIF(v_top.media_duration_seconds, 0), 480));

    v_min_watch_pct := COALESCE((v_top.completion_criteria->>'min_watch_pct')::NUMERIC, 80);
    v_min_scroll_pct := COALESCE((v_top.completion_criteria->>'min_scroll_pct')::NUMERIC, 60);

    IF LOWER(COALESCE(v_top.lesson_type, 'text')) IN ('video', 'audio') THEN
        v_watch_pct := LEAST(100, ROUND((GREATEST(v_new_pos, v_new_time)::NUMERIC * 100.0) / v_dur::NUMERIC, 2));
        v_calc_pct := GREATEST(COALESCE(v_existing.progress_pct, 0), v_watch_pct);
        IF COALESCE(p_mark_complete, FALSE) THEN
            IF v_watch_pct < v_min_watch_pct AND NOT v_already_completed THEN
                RAISE EXCEPTION 'COMPLETION_CRITERIA_NOT_MET: Watch at least % of the lesson before completing (currently %)', ROUND(v_min_watch_pct)::TEXT || '%', ROUND(v_watch_pct)::TEXT || '%';
            END IF;
            v_should_complete := TRUE;
        ELSIF v_watch_pct >= 90 THEN
            v_should_complete := TRUE;
        END IF;
    ELSIF LOWER(COALESCE(v_top.lesson_type, 'text')) = 'text' THEN
        v_calc_pct := GREATEST(COALESCE(v_existing.progress_pct, 0), v_new_scroll);
        IF COALESCE(p_mark_complete, FALSE) THEN
            IF v_new_scroll < v_min_scroll_pct AND NOT v_already_completed THEN
                RAISE EXCEPTION 'COMPLETION_CRITERIA_NOT_MET: Read through at least % of the lesson before marking complete (currently %)', ROUND(v_min_scroll_pct)::TEXT || '%', ROUND(v_new_scroll)::TEXT || '%';
            END IF;
            v_should_complete := TRUE;
        END IF;
    ELSE
        v_calc_pct := GREATEST(COALESCE(v_existing.progress_pct, 0), v_new_scroll, CASE WHEN p_mark_complete THEN 100 ELSE 25 END);
        IF COALESCE(p_mark_complete, FALSE) THEN
            v_should_complete := TRUE;
        END IF;
    END IF;

    IF v_already_completed OR v_should_complete THEN
        v_calc_pct := 100;
        v_should_complete := TRUE;
    END IF;

    IF v_existing.id IS NULL THEN
        INSERT INTO public.student_topic_progress (
            school_id, course_id, student_id, topic_id, completed, progress_pct,
            last_position_seconds, last_page, last_slide, time_spent_seconds,
            scroll_pct, last_accessed_at, completion_verified, completed_at,
            xp_awarded, xp_amount_awarded
        )
        VALUES (
            p_school_id, p_course_id, p_user_id, p_topic_id, v_should_complete, v_calc_pct,
            v_new_pos, v_new_page, v_new_slide, v_new_time,
            v_new_scroll, NOW(), v_should_complete, CASE WHEN v_should_complete THEN NOW() ELSE NULL END,
            v_should_complete, CASE WHEN v_should_complete THEN COALESCE(v_top.xp_reward, 50) ELSE 0 END
        );
    ELSE
        UPDATE public.student_topic_progress
        SET course_id = p_course_id,
            completed = v_should_complete,
            progress_pct = v_calc_pct,
            last_position_seconds = v_new_pos,
            last_page = v_new_page,
            last_slide = v_new_slide,
            time_spent_seconds = v_new_time,
            scroll_pct = v_new_scroll,
            last_accessed_at = NOW(),
            completion_verified = COALESCE(completion_verified, FALSE) OR v_should_complete,
            completed_at = COALESCE(completed_at, CASE WHEN v_should_complete THEN NOW() ELSE NULL END),
            xp_awarded = COALESCE(xp_awarded, FALSE) OR v_should_complete,
            xp_amount_awarded = CASE WHEN NOT COALESCE(xp_awarded, FALSE) AND v_should_complete THEN COALESCE(v_top.xp_reward, 50) ELSE xp_amount_awarded END
        WHERE id = v_existing.id;
    END IF;

    IF v_should_complete AND NOT COALESCE(v_existing.xp_awarded, FALSE) THEN
        v_xp_rule_code := CASE
            WHEN LOWER(COALESCE(v_top.lesson_type, 'text')) IN ('video', 'audio') THEN 'LMS_LECTURE_COMPLETE'
            WHEN LOWER(COALESCE(v_top.lesson_type, 'text')) = 'quiz' THEN 'LMS_QUIZ_PASS'
            ELSE 'LMS_TEXT_COMPLETE'
        END;
        v_award_requests := v_award_requests || jsonb_build_object(
            'rule_code', v_xp_rule_code,
            'amount', COALESCE(v_top.xp_reward, 50),
            'source_type', 'lms_lesson',
            'source_id', p_topic_id,
            'idempotency_key', 'lms:lesson:' || p_user_id::TEXT || ':' || p_topic_id::TEXT,
            'description', 'Completed LMS lesson: ' || v_top.title
        );

        -- Update daily learning streak cleanly
        UPDATE public.profiles
        SET learning_streak = CASE
                WHEN last_login::DATE = CURRENT_DATE THEN GREATEST(1, COALESCE(learning_streak, 1))
                WHEN last_login::DATE = CURRENT_DATE - INTERVAL '1 day' THEN COALESCE(learning_streak, 0) + 1
                ELSE 1
            END,
            best_streak = GREATEST(COALESCE(best_streak, 0), CASE
                WHEN last_login::DATE = CURRENT_DATE THEN GREATEST(1, COALESCE(learning_streak, 1))
                WHEN last_login::DATE = CURRENT_DATE - INTERVAL '1 day' THEN COALESCE(learning_streak, 0) + 1
                ELSE 1
            END),
            last_login = NOW()
        WHERE id = p_user_id;
    END IF;

    v_course_status := public.fn_lms_recompute_enrollment(p_school_id, p_course_id, p_user_id);

    IF (v_course_status->>'status') = 'completed' THEN
        SELECT * INTO v_enr FROM public.lms_course_enrollments WHERE course_id = p_course_id AND student_id = p_user_id FOR UPDATE;
        IF v_enr.id IS NOT NULL AND NOT v_enr.course_xp_awarded THEN
            UPDATE public.lms_course_enrollments
            SET course_xp_awarded = TRUE,
                certificate_code = COALESCE(certificate_code, 'LMS-' || UPPER(LEFT(p_course_id::TEXT, 6)) || '-' || UPPER(LEFT(p_user_id::TEXT, 6)))
            WHERE id = v_enr.id;
            v_award_requests := v_award_requests || jsonb_build_object(
                'rule_code', 'LMS_COURSE_COMPLETE',
                'amount', v_course_xp,
                'source_type', 'lms_course',
                'source_id', p_course_id,
                'idempotency_key', 'lms:course:' || p_user_id::TEXT || ':' || p_course_id::TEXT,
                'description', 'Completed full LMS course'
            );
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'topic_id', p_topic_id,
        'completed', v_should_complete,
        'progress_pct', v_calc_pct,
        'last_position_seconds', v_new_pos,
        'scroll_pct', v_new_scroll,
        'time_spent_seconds', v_new_time,
        'course_progress', v_course_status,
        'award_requests', v_award_requests
    );
END;
$$;


-- 8. Bookmark Toggle (Reusing student_learning_bookmarks)
CREATE OR REPLACE FUNCTION public.fn_lms_toggle_bookmark(
    p_school_id UUID,
    p_user_id UUID,
    p_item_type TEXT,
    p_item_id TEXT,
    p_title TEXT DEFAULT NULL,
    p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_existing_id UUID;
    v_type TEXT := COALESCE(NULLIF(TRIM(p_item_type), ''), 'lms_course');
BEGIN
    SELECT id INTO v_existing_id
    FROM public.student_learning_bookmarks
    WHERE student_id = p_user_id AND item_id = p_item_id AND item_type = v_type
    LIMIT 1;

    IF v_existing_id IS NOT NULL THEN
        DELETE FROM public.student_learning_bookmarks WHERE id = v_existing_id;
        RETURN jsonb_build_object('bookmarked', FALSE, 'item_id', p_item_id);
    ELSE
        INSERT INTO public.student_learning_bookmarks (school_id, student_id, item_type, item_id, title, metadata)
        VALUES (p_school_id, p_user_id, v_type, p_item_id, p_title, COALESCE(p_metadata, '{}'::jsonb));
        RETURN jsonb_build_object('bookmarked', TRUE, 'item_id', p_item_id);
    END IF;
END;
$$;


-- 9. Student Notes & Highlights CRUD (Reusing student_learning_notes with ownership lock)
CREATE OR REPLACE FUNCTION public.fn_lms_notes_crud(
    p_school_id UUID,
    p_user_id UUID,
    p_action TEXT,
    p_note_id UUID DEFAULT NULL,
    p_course_id UUID DEFAULT NULL,
    p_topic_id UUID DEFAULT NULL,
    p_title TEXT DEFAULT NULL,
    p_note_text TEXT DEFAULT NULL,
    p_section_anchor TEXT DEFAULT NULL,
    p_highlight_text TEXT DEFAULT NULL,
    p_highlight_color TEXT DEFAULT '#FEF08A',
    p_video_timestamp_sec INT DEFAULT NULL,
    p_is_pinned BOOLEAN DEFAULT FALSE,
    p_search TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_act TEXT := LOWER(COALESCE(p_action, 'list'));
    v_id UUID;
    v_notes JSONB;
BEGIN
    IF v_act = 'create' THEN
        IF NULLIF(TRIM(COALESCE(p_note_text, '')), '') IS NULL AND NULLIF(TRIM(COALESCE(p_highlight_text, '')), '') IS NULL THEN
            RAISE EXCEPTION 'INVALID_INPUT: Note text cannot be empty';
        END IF;
        INSERT INTO public.student_learning_notes (
            school_id, student_id, course_id, topic_id, title, note_text,
            section_anchor, highlight_text, highlight_color, video_timestamp_sec, is_pinned
        )
        VALUES (
            p_school_id, p_user_id, p_course_id, p_topic_id,
            COALESCE(NULLIF(TRIM(p_title), ''), 'Lesson Note'),
            COALESCE(NULLIF(TRIM(p_note_text), ''), p_highlight_text),
            p_section_anchor, p_highlight_text, COALESCE(p_highlight_color, '#FEF08A'),
            p_video_timestamp_sec, COALESCE(p_is_pinned, FALSE)
        )
        RETURNING id INTO v_id;
        RETURN jsonb_build_object('success', TRUE, 'id', v_id);

    ELSIF v_act = 'update' THEN
        UPDATE public.student_learning_notes
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            note_text = COALESCE(NULLIF(TRIM(p_note_text), ''), note_text),
            is_pinned = COALESCE(p_is_pinned, is_pinned),
            highlight_color = COALESCE(p_highlight_color, highlight_color),
            updated_at = NOW()
        WHERE id = p_note_id AND student_id = p_user_id AND school_id = p_school_id AND deleted_at IS NULL
        RETURNING id INTO v_id;
        IF v_id IS NULL THEN
            RAISE EXCEPTION 'NOT_FOUND: Note not found or access denied';
        END IF;
        RETURN jsonb_build_object('success', TRUE, 'id', v_id);

    ELSIF v_act = 'delete' THEN
        UPDATE public.student_learning_notes
        SET deleted_at = NOW()
        WHERE id = p_note_id AND student_id = p_user_id AND school_id = p_school_id AND deleted_at IS NULL
        RETURNING id INTO v_id;
        IF v_id IS NULL THEN
            RAISE EXCEPTION 'NOT_FOUND: Note not found or access denied';
        END IF;
        RETURN jsonb_build_object('success', TRUE, 'id', v_id);

    ELSE
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', n.id,
            'course_id', n.course_id,
            'topic_id', n.topic_id,
            'topic_title', ct.title,
            'title', COALESCE(n.title, 'Note'),
            'note_text', n.note_text,
            'section_anchor', n.section_anchor,
            'highlight_text', n.highlight_text,
            'highlight_color', n.highlight_color,
            'video_timestamp_sec', n.video_timestamp_sec,
            'is_pinned', COALESCE(n.is_pinned, FALSE),
            'created_at', n.created_at,
            'updated_at', n.updated_at
        ) ORDER BY COALESCE(n.is_pinned, FALSE) DESC, n.created_at DESC), '[]'::jsonb)
        INTO v_notes
        FROM public.student_learning_notes n
        LEFT JOIN public.course_topics ct ON ct.id = n.topic_id
        WHERE n.school_id = p_school_id
          AND n.student_id = p_user_id
          AND n.deleted_at IS NULL
          AND (p_course_id IS NULL OR n.course_id = p_course_id)
          AND (p_topic_id IS NULL OR n.topic_id = p_topic_id)
          AND (
              NULLIF(TRIM(COALESCE(p_search, '')), '') IS NULL
              OR LOWER(COALESCE(n.title, '')) LIKE '%' || LOWER(TRIM(p_search)) || '%'
              OR LOWER(n.note_text) LIKE '%' || LOWER(TRIM(p_search)) || '%'
          );
        RETURN jsonb_build_object('notes', v_notes);
    END IF;
END;
$$;


-- 10. Discussions & Q&A CRUD + Moderation + Reactions
CREATE OR REPLACE FUNCTION public.fn_lms_discussions_crud(
    p_school_id UUID,
    p_user_id UUID,
    p_role TEXT,
    p_action TEXT,
    p_course_id UUID,
    p_topic_id UUID DEFAULT NULL,
    p_discussion_id UUID DEFAULT NULL,
    p_parent_id UUID DEFAULT NULL,
    p_post_kind TEXT DEFAULT 'discussion',
    p_title TEXT DEFAULT NULL,
    p_body TEXT DEFAULT NULL,
    p_lesson_timestamp_sec INT DEFAULT NULL,
    p_reaction_type TEXT DEFAULT NULL,
    p_reason TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_role, 'student')) NOT IN ('student', 'parent');
    v_act TEXT := LOWER(COALESCE(p_action, 'list'));
    v_id UUID;
    v_posts JSONB;
    v_delta INT := 0;
    v_teacher_id UUID;
BEGIN
    IF v_act = 'create' THEN
        IF NULLIF(TRIM(COALESCE(p_body, '')), '') IS NULL THEN
            RAISE EXCEPTION 'INVALID_INPUT: Post body cannot be empty';
        END IF;
        INSERT INTO public.lms_discussions (
            school_id, course_id, topic_id, parent_id, author_id,
            post_kind, title, body, lesson_timestamp_sec
        )
        VALUES (
            p_school_id, p_course_id, p_topic_id, p_parent_id, p_user_id,
            CASE WHEN LOWER(COALESCE(p_post_kind, 'discussion')) = 'qa' THEN 'qa' ELSE 'discussion' END,
            NULLIF(TRIM(p_title), ''), TRIM(p_body), p_lesson_timestamp_sec
        )
        RETURNING id INTO v_id;

        IF p_parent_id IS NOT NULL AND v_is_staff THEN
            UPDATE public.lms_discussions SET is_answered = TRUE, updated_at = NOW() WHERE id = p_parent_id;
        END IF;

        SELECT teacher_id INTO v_teacher_id FROM public.courses WHERE id = p_course_id;
        RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'course_teacher_id', v_teacher_id);

    ELSIF v_act = 'update' THEN
        UPDATE public.lms_discussions
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            body = COALESCE(NULLIF(TRIM(p_body), ''), body),
            updated_at = NOW()
        WHERE id = p_discussion_id AND school_id = p_school_id AND deleted_at IS NULL
          AND (author_id = p_user_id OR v_is_staff)
        RETURNING id INTO v_id;
        IF v_id IS NULL THEN
            RAISE EXCEPTION 'ACCESS_DENIED: Cannot edit this post';
        END IF;
        RETURN jsonb_build_object('success', TRUE, 'id', v_id);

    ELSIF v_act = 'delete' THEN
        UPDATE public.lms_discussions
        SET deleted_at = NOW()
        WHERE id = p_discussion_id AND school_id = p_school_id AND deleted_at IS NULL
          AND (author_id = p_user_id OR v_is_staff)
        RETURNING id INTO v_id;
        IF v_id IS NULL THEN
            RAISE EXCEPTION 'ACCESS_DENIED: Cannot delete this post';
        END IF;
        RETURN jsonb_build_object('success', TRUE, 'id', v_id);

    ELSIF v_act = 'react' THEN
        IF EXISTS (SELECT 1 FROM public.lms_discussion_reactions WHERE discussion_id = p_discussion_id AND user_id = p_user_id AND reaction_type = LOWER(p_reaction_type)) THEN
            DELETE FROM public.lms_discussion_reactions WHERE discussion_id = p_discussion_id AND user_id = p_user_id AND reaction_type = LOWER(p_reaction_type);
            v_delta := -1;
        ELSE
            INSERT INTO public.lms_discussion_reactions (school_id, discussion_id, user_id, reaction_type, reason)
            VALUES (p_school_id, p_discussion_id, p_user_id, LOWER(p_reaction_type), p_reason);
            v_delta := 1;
        END IF;

        UPDATE public.lms_discussions
        SET likes_count = CASE WHEN LOWER(p_reaction_type) = 'like' THEN GREATEST(0, likes_count + v_delta) ELSE likes_count END,
            useful_count = CASE WHEN LOWER(p_reaction_type) = 'useful' THEN GREATEST(0, useful_count + v_delta) ELSE useful_count END,
            is_useful = CASE WHEN LOWER(p_reaction_type) = 'useful' THEN (useful_count + v_delta) > 0 ELSE is_useful END,
            report_count = CASE WHEN LOWER(p_reaction_type) = 'report' THEN GREATEST(0, report_count + v_delta) ELSE report_count END,
            is_reported = CASE WHEN LOWER(p_reaction_type) = 'report' THEN (report_count + v_delta) > 0 ELSE is_reported END
        WHERE id = p_discussion_id AND school_id = p_school_id;

        RETURN jsonb_build_object('success', TRUE, 'active', v_delta > 0);

    ELSIF v_act = 'moderate' THEN
        IF NOT v_is_staff THEN
            RAISE EXCEPTION 'ACCESS_DENIED: Only faculty or admins can moderate discussions';
        END IF;
        UPDATE public.lms_discussions
        SET is_pinned = CASE WHEN p_reaction_type = 'pin' THEN NOT is_pinned ELSE is_pinned END,
            is_hidden = CASE WHEN p_reaction_type = 'hide' THEN NOT is_hidden ELSE is_hidden END
        WHERE id = p_discussion_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSE
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', d.id,
            'course_id', d.course_id,
            'topic_id', d.topic_id,
            'topic_title', ct.title,
            'author_id', d.author_id,
            'author_name', COALESCE(ap.full_name, 'User'),
            'author_role', COALESCE(ap.role, 'student'),
            'post_kind', d.post_kind,
            'title', d.title,
            'body', d.body,
            'likes_count', d.likes_count,
            'useful_count', d.useful_count,
            'is_pinned', d.is_pinned,
            'is_answered', d.is_answered,
            'is_useful', d.is_useful,
            'is_reported', d.is_reported,
            'can_edit', (d.author_id = p_user_id OR v_is_staff),
            'i_liked', EXISTS(SELECT 1 FROM public.lms_discussion_reactions r WHERE r.discussion_id = d.id AND r.user_id = p_user_id AND r.reaction_type = 'like'),
            'i_marked_useful', EXISTS(SELECT 1 FROM public.lms_discussion_reactions r WHERE r.discussion_id = d.id AND r.user_id = p_user_id AND r.reaction_type = 'useful'),
            'created_at', d.created_at,
            'replies', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', rep.id,
                    'author_id', rep.author_id,
                    'author_name', COALESCE(rp.full_name, 'User'),
                    'author_role', COALESCE(rp.role, 'student'),
                    'body', rep.body,
                    'likes_count', rep.likes_count,
                    'useful_count', rep.useful_count,
                    'can_edit', (rep.author_id = p_user_id OR v_is_staff),
                    'created_at', rep.created_at
                ) ORDER BY rep.created_at ASC)
                FROM public.lms_discussions rep
                LEFT JOIN public.profiles rp ON rp.id = rep.author_id
                WHERE rep.parent_id = d.id AND rep.deleted_at IS NULL AND (NOT rep.is_hidden OR v_is_staff)
            ), '[]'::jsonb)
        ) ORDER BY d.is_pinned DESC, d.created_at DESC), '[]'::jsonb)
        INTO v_posts
        FROM public.lms_discussions d
        LEFT JOIN public.profiles ap ON ap.id = d.author_id
        LEFT JOIN public.course_topics ct ON ct.id = d.topic_id
        WHERE d.school_id = p_school_id
          AND d.course_id = p_course_id
          AND d.parent_id IS NULL
          AND d.deleted_at IS NULL
          AND (NOT d.is_hidden OR v_is_staff)
          AND (p_post_kind IS NULL OR d.post_kind = LOWER(p_post_kind))
          AND (NULLIF(TRIM(COALESCE(p_search, '')), '') IS NULL OR LOWER(COALESCE(d.title, '') || ' ' || d.body) LIKE '%' || LOWER(TRIM(p_search)) || '%');

        RETURN jsonb_build_object('posts', v_posts);
    END IF;
END;
$$;


-- 11. Course Rating & Content Issue Reporting & Preferences
CREATE OR REPLACE FUNCTION public.fn_lms_rate_course(
    p_school_id UUID,
    p_user_id UUID,
    p_course_id UUID,
    p_rating NUMERIC,
    p_review TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_avg NUMERIC(3,2);
    v_cnt INT;
BEGIN
    INSERT INTO public.lms_course_enrollments (school_id, course_id, student_id, rating, rating_review)
    VALUES (p_school_id, p_course_id, p_user_id, p_rating, p_review)
    ON CONFLICT (course_id, student_id) DO UPDATE SET rating = p_rating, rating_review = COALESCE(p_review, lms_course_enrollments.rating_review);

    SELECT ROUND(AVG(rating), 2)::NUMERIC(3,2), COUNT(rating)::INT
    INTO v_avg, v_cnt
    FROM public.lms_course_enrollments
    WHERE course_id = p_course_id AND rating IS NOT NULL;

    UPDATE public.courses SET rating_avg = COALESCE(v_avg, 4.8), rating_count = COALESCE(v_cnt, 0) WHERE id = p_course_id;
    RETURN jsonb_build_object('rating_avg', v_avg, 'rating_count', v_cnt);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lms_report_issue(
    p_school_id UUID,
    p_user_id UUID,
    p_course_id UUID,
    p_topic_id UUID,
    p_issue_type TEXT,
    p_description TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID;
BEGIN
    INSERT INTO public.lms_content_issue_reports (school_id, course_id, topic_id, reporter_id, issue_type, description)
    VALUES (p_school_id, p_course_id, p_topic_id, p_user_id, COALESCE(NULLIF(TRIM(p_issue_type), ''), 'content_error'), TRIM(p_description))
    RETURNING id INTO v_id;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;


-- 12. Teacher / Admin Authoring Studio Stored Procedure (Courses, Chapters, Lessons, Resources, Publish)
CREATE OR REPLACE FUNCTION public.fn_lms_teacher_manage_course(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_action TEXT,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) NOT IN ('student', 'parent');
    v_act TEXT := LOWER(COALESCE(p_action, 'create_course'));
    v_id UUID;
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_class_id UUID := NULLIF(p_payload->>'class_id', '')::UUID;
    v_section_id UUID := NULLIF(p_payload->>'section_id', '')::UUID;
    v_chapter_id UUID := NULLIF(p_payload->>'chapter_id', '')::UUID;
    v_topic_id UUID := NULLIF(p_payload->>'topic_id', '')::UUID;
    v_order INT := 1;
    v_acad_sub_id UUID;
    v_sub_name TEXT;
    v_arr JSONB;
    v_i INT := 1;
    v_elem TEXT;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Only teachers or admins can author LMS content';
    END IF;

    -- Safely resolve both subjects and academic_subjects FKs without failing when only one exists
    v_acad_sub_id := NULL;
    IF v_subject_id IS NOT NULL THEN
        SELECT id, name INTO v_acad_sub_id, v_sub_name FROM public.academic_subjects WHERE id = v_subject_id LIMIT 1;
        IF v_sub_name IS NOT NULL THEN
            INSERT INTO public.subjects (id, school_id, name) VALUES (v_subject_id, p_school_id, v_sub_name) ON CONFLICT (id) DO NOTHING;
        ELSE
            SELECT name INTO v_sub_name FROM public.subjects WHERE id = v_subject_id LIMIT 1;
            IF v_sub_name IS NOT NULL THEN
                SELECT id INTO v_acad_sub_id
                FROM public.academic_subjects
                WHERE school_id = p_school_id AND LOWER(TRIM(name)) = LOWER(TRIM(v_sub_name))
                LIMIT 1;
            ELSE
                v_subject_id := NULL;
            END IF;
        END IF;
    END IF;

    IF v_act = 'create_course' THEN
        INSERT INTO public.courses (
            school_id, subject_id, academic_subject_id, class_id, section_id,
            teacher_id, course_code, title, description, thumbnail_url,
            learning_mode, category_code, difficulty_level, language_code,
            visibility, publication_status, is_featured, estimated_duration_minutes,
            xp_reward, learning_objectives, prerequisites, status, created_by
        )
        VALUES (
            p_school_id, v_subject_id, v_acad_sub_id, v_class_id, v_section_id,
            COALESCE(NULLIF(p_payload->>'teacher_id', '')::UUID, p_actor_id),
            COALESCE(NULLIF(TRIM(p_payload->>'course_code'), ''), 'LMS-' || UPPER(LEFT(gen_random_uuid()::TEXT, 6))),
            TRIM(p_payload->>'title'),
            COALESCE(p_payload->>'description', ''),
            NULLIF(TRIM(p_payload->>'thumbnail_url'), ''),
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
            'active', p_actor_id
        )
        RETURNING id INTO v_id;
        RETURN jsonb_build_object('success', TRUE, 'course_id', v_id);

    ELSIF v_act = 'update_course' THEN
        UPDATE public.courses
        SET title = COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), title),
            description = COALESCE(p_payload->>'description', description),
            thumbnail_url = COALESCE(p_payload->>'thumbnail_url', thumbnail_url),
            subject_id = COALESCE(v_subject_id, subject_id),
            academic_subject_id = CASE WHEN v_subject_id IS NOT NULL THEN COALESCE(v_acad_sub_id, academic_subject_id) ELSE academic_subject_id END,
            class_id = CASE WHEN p_payload ? 'class_id' THEN v_class_id ELSE class_id END,
            section_id = CASE WHEN p_payload ? 'section_id' THEN v_section_id ELSE section_id END,
            learning_mode = COALESCE(NULLIF(LOWER(p_payload->>'learning_mode'), ''), learning_mode),
            category_code = COALESCE(NULLIF(UPPER(p_payload->>'category_code'), ''), category_code),
            difficulty_level = COALESCE(NULLIF(LOWER(p_payload->>'difficulty_level'), ''), difficulty_level),
            language_code = COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), language_code),
            publication_status = COALESCE(NULLIF(LOWER(p_payload->>'publication_status'), ''), publication_status),
            is_featured = COALESCE((p_payload->>'is_featured')::BOOLEAN, is_featured),
            estimated_duration_minutes = COALESCE((p_payload->>'estimated_duration_minutes')::INT, estimated_duration_minutes),
            xp_reward = COALESCE((p_payload->>'xp_reward')::INT, xp_reward),
            learning_objectives = COALESCE(p_payload->'learning_objectives', learning_objectives),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_course_id AND school_id = p_school_id AND deleted_at IS NULL
        RETURNING id INTO v_id;
        IF v_id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Course not found'; END IF;
        RETURN jsonb_build_object('success', TRUE, 'course_id', v_id);

    ELSIF v_act = 'delete_course' THEN
        UPDATE public.courses SET deleted_at = NOW(), deleted_by = p_actor_id WHERE id = v_course_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE, 'course_id', v_course_id);

    ELSIF v_act = 'create_chapter' THEN
        SELECT COALESCE(MAX(chapter_order), 0) + 1 INTO v_order FROM public.course_chapters WHERE course_id = v_course_id AND deleted_at IS NULL;
        INSERT INTO public.course_chapters (school_id, course_id, title, description, chapter_order, xp_reward, created_by)
        VALUES (p_school_id, v_course_id, TRIM(p_payload->>'title'), COALESCE(p_payload->>'description', ''), COALESCE((p_payload->>'chapter_order')::INT, v_order), COALESCE((p_payload->>'xp_reward')::INT, 100), p_actor_id)
        RETURNING id INTO v_id;
        RETURN jsonb_build_object('success', TRUE, 'chapter_id', v_id);

    ELSIF v_act = 'create_lesson' THEN
        SELECT COALESCE(MAX(topic_order), 0) + 1 INTO v_order FROM public.course_topics WHERE chapter_id = v_chapter_id AND deleted_at IS NULL;
        INSERT INTO public.course_topics (
            school_id, course_id, chapter_id, title, topic_order, summary, lesson_type,
            content, media_url, media_duration_seconds, diagram_url, diagram_caption,
            exam_id, xp_reward, learning_outcomes, key_takeaways,
            slides_json, images_json, interactive_config, is_published, created_by
        )
        VALUES (
            p_school_id, v_course_id, v_chapter_id, TRIM(p_payload->>'title'),
            COALESCE((p_payload->>'topic_order')::INT, v_order),
            COALESCE(p_payload->>'summary', ''),
            COALESCE(NULLIF(LOWER(p_payload->>'lesson_type'), ''), 'text'),
            COALESCE(p_payload->>'content', ''),
            NULLIF(TRIM(p_payload->>'media_url'), ''),
            COALESCE((p_payload->>'media_duration_seconds')::INT, 480),
            NULLIF(TRIM(p_payload->>'diagram_url'), ''),
            NULLIF(TRIM(p_payload->>'diagram_caption'), ''),
            NULLIF(p_payload->>'exam_id', '')::UUID,
            COALESCE((p_payload->>'xp_reward')::INT, 50),
            COALESCE(p_payload->'learning_outcomes', '[]'::jsonb),
            COALESCE(p_payload->'key_takeaways', '[]'::jsonb),
            COALESCE(p_payload->'slides_json', '[]'::jsonb),
            COALESCE(p_payload->'images_json', '[]'::jsonb),
            COALESCE(p_payload->'interactive_config', '{}'::jsonb),
            COALESCE((p_payload->>'is_published')::BOOLEAN, TRUE),
            p_actor_id
        )
        RETURNING id INTO v_id;
        RETURN jsonb_build_object('success', TRUE, 'topic_id', v_id);

    ELSIF v_act = 'update_lesson' THEN
        UPDATE public.course_topics
        SET title = COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), title),
            summary = COALESCE(p_payload->>'summary', summary),
            lesson_type = COALESCE(NULLIF(LOWER(p_payload->>'lesson_type'), ''), lesson_type),
            content = COALESCE(p_payload->>'content', content),
            media_url = COALESCE(p_payload->>'media_url', media_url),
            media_duration_seconds = COALESCE((p_payload->>'media_duration_seconds')::INT, media_duration_seconds),
            exam_id = COALESCE(NULLIF(p_payload->>'exam_id', '')::UUID, exam_id),
            xp_reward = COALESCE((p_payload->>'xp_reward')::INT, xp_reward),
            learning_outcomes = COALESCE(p_payload->'learning_outcomes', learning_outcomes),
            key_takeaways = COALESCE(p_payload->'key_takeaways', key_takeaways),
            is_published = COALESCE((p_payload->>'is_published')::BOOLEAN, is_published),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_topic_id AND school_id = p_school_id AND deleted_at IS NULL
        RETURNING id INTO v_id;
        IF v_id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Lesson not found'; END IF;
        RETURN jsonb_build_object('success', TRUE, 'topic_id', v_id);

    ELSIF v_act = 'delete_lesson' THEN
        UPDATE public.course_topics SET deleted_at = NOW(), updated_by = p_actor_id WHERE id = v_topic_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE, 'topic_id', v_topic_id);

    ELSIF v_act = 'reorder_lessons' THEN
        v_arr := COALESCE(p_payload->'topic_ids', '[]'::jsonb);
        FOR v_elem IN SELECT jsonb_array_elements_text(v_arr) LOOP
            UPDATE public.course_topics SET topic_order = v_i, updated_at = NOW()
            WHERE id = v_elem::UUID AND school_id = p_school_id;
            v_i := v_i + 1;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'add_resource' THEN
        INSERT INTO public.lms_course_resources (
            school_id, course_id, chapter_id, topic_id, title, description,
            resource_type, file_url, external_url, file_name, file_size_bytes, is_downloadable, created_by
        )
        VALUES (
            p_school_id, v_course_id, v_chapter_id, v_topic_id,
            TRIM(p_payload->>'title'), COALESCE(p_payload->>'description', ''),
            COALESCE(NULLIF(LOWER(p_payload->>'resource_type'), ''), 'pdf'),
            NULLIF(TRIM(p_payload->>'file_url'), ''),
            NULLIF(TRIM(p_payload->>'external_url'), ''),
            NULLIF(TRIM(p_payload->>'file_name'), ''),
            COALESCE((p_payload->>'file_size_bytes')::BIGINT, 0),
            COALESCE((p_payload->>'is_downloadable')::BOOLEAN, TRUE),
            p_actor_id
        )
        RETURNING id INTO v_id;
        RETURN jsonb_build_object('success', TRUE, 'resource_id', v_id);

    ELSIF v_act = 'list_teacher_courses' THEN
        RETURN COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', c.id,
                'course_code', c.course_code,
                'title', c.title,
                'subject_id', COALESCE(c.academic_subject_id, c.subject_id),
                'subject_name', COALESCE(asub.name, sub.name, 'General'),
                'class_id', c.class_id,
                'class_name', ac.name,
                'difficulty_level', c.difficulty_level,
                'publication_status', c.publication_status,
                'lesson_count', (SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL),
                'enrolled_count', (SELECT COUNT(*)::INT FROM public.lms_course_enrollments en WHERE en.course_id = c.id),
                'avg_completion_pct', COALESCE((SELECT ROUND(AVG(en.completion_pct))::INT FROM public.lms_course_enrollments en WHERE en.course_id = c.id), 0),
                'xp_reward', c.xp_reward,
                'created_at', c.created_at
            ) ORDER BY c.created_at DESC)
            FROM public.courses c
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
        ), '[]'::jsonb);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported action %', v_act;
END;
$$;


-- 13. Teacher Assignments Creation, Listing, Progress Analytics & Notification Targets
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
    v_is_staff BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) NOT IN ('student', 'parent');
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

        -- Resolve students to notify via notification engine
        SELECT COALESCE(jsonb_agg(DISTINCT sca.student_id), '[]'::jsonb)
        INTO v_recipients
        FROM public.student_class_assignments sca
        WHERE sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
          AND (v_class_id IS NULL OR sca.class_id = v_class_id)
          AND (v_section_id IS NULL OR sca.section_id = v_section_id);

        RETURN jsonb_build_object('success', TRUE, 'assignment_id', v_id, 'notify_student_ids', v_recipients);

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


-- 14. Provision or Fetch Linked Exam Quiz for an LMS Quiz Lesson (Reuses exams + exam_questions)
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
        'order_number', eq.order_number
    ) ORDER BY eq.order_number ASC, eq.created_at ASC), '[]'::jsonb)
    INTO v_questions
    FROM public.exam_questions eq
    WHERE eq.exam_id = v_exam_id;

    SELECT * INTO v_submission
    FROM public.exam_submissions
    WHERE exam_id = v_exam_id AND student_id = p_user_id
    ORDER BY submitted_at DESC NULLS LAST
    LIMIT 1;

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
        'questions', v_questions,
        'latest_submission', CASE WHEN v_submission.id IS NOT NULL THEN jsonb_build_object(
            'id', v_submission.id, 'status', v_submission.status, 'score', v_submission.score, 'submitted_at', v_submission.submitted_at
        ) ELSE NULL END
    );
END;
$$;


-- 15. Daily Goal Upsert, User Notification Helper & Teacher Quiz Attachment Procs
CREATE OR REPLACE FUNCTION public.fn_lms_upsert_daily_goal(
    p_school_id UUID,
    p_user_id UUID,
    p_daily_goal INT DEFAULT 1
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_goal INT := GREATEST(1, LEAST(20, COALESCE(p_daily_goal, 1)));
BEGIN
    INSERT INTO public.lms_student_preferences (school_id, student_id, daily_lesson_goal)
    VALUES (p_school_id, p_user_id, v_goal)
    ON CONFLICT (school_id, student_id) DO UPDATE SET daily_lesson_goal = v_goal, updated_at = NOW();
    RETURN jsonb_build_object('daily_goal_target', v_goal);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lms_notify_user(
    p_school_id UUID,
    p_user_id UUID,
    p_title TEXT,
    p_message TEXT,
    p_ref_id UUID DEFAULT NULL,
    p_ref_type TEXT DEFAULT 'lms'
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO public.notifications (
        id, school_id, user_id, title, body, message, type, category,
        reference_id, reference_type, is_read, priority
    )
    VALUES (
        gen_random_uuid(), p_school_id, p_user_id, p_title, p_message, p_message,
        'info', 'LMS', p_ref_id, p_ref_type, FALSE, 'normal'
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lms_attach_quiz_to_lesson(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_course_id UUID,
    p_topic_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_staff BOOLEAN := LOWER(COALESCE(p_actor_role, 'student')) NOT IN ('student', 'parent');
    v_exam_id UUID := NULLIF(p_payload->>'exam_id', '')::UUID;
    v_subject_id UUID;
    v_total_marks INT := 0;
    v_q JSONB;
    v_idx INT := 1;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Only teachers or admins can attach LMS quizzes';
    END IF;

    SELECT subject_id INTO v_subject_id FROM public.courses WHERE id = p_course_id AND school_id = p_school_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_FOUND: Course not found';
    END IF;

    IF v_exam_id IS NULL THEN
        v_exam_id := gen_random_uuid();
        INSERT INTO public.exams (
            id, school_id, subject_id, teacher_id, title, description,
            duration_minutes, total_marks, passing_marks, status, exam_type, exam_category,
            instructions, negative_marking, shuffle_questions, camera_required, mic_required,
            auto_submit_on_timer, is_published, xp_reward, review_policy, created_by
        )
        VALUES (
            v_exam_id, p_school_id, v_subject_id, p_actor_id,
            COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), 'Course Lesson Quiz'),
            COALESCE(p_payload->>'description', 'LMS Course Quiz'),
            COALESCE((p_payload->>'duration_minutes')::INT, 15),
            COALESCE((p_payload->>'total_marks')::INT, 50),
            COALESCE((p_payload->>'passing_marks')::INT, 20),
            'ongoing', 'quiz', 'lms_course_quiz',
            COALESCE(p_payload->>'instructions', 'Select the best answer for each question.'),
            FALSE, FALSE, FALSE, FALSE, TRUE, TRUE,
            COALESCE((p_payload->>'xp_reward')::INT, 150),
            'immediate', p_actor_id
        );

        FOR v_q IN SELECT jsonb_array_elements(COALESCE(p_payload->'questions', '[]'::jsonb)) LOOP
            INSERT INTO public.exam_questions (
                school_id, exam_id, question_text, question_type, options,
                correct_answer, marks, order_number, difficulty, topic, explanation, created_by
            )
            VALUES (
                p_school_id, v_exam_id,
                v_q->>'question_text',
                COALESCE(NULLIF(v_q->>'question_type', ''), 'single_select'),
                COALESCE(v_q->'options', '[]'::jsonb),
                v_q->>'correct_answer',
                COALESCE((v_q->>'marks')::INT, 10),
                v_idx,
                COALESCE(NULLIF(v_q->>'difficulty', ''), 'Medium'),
                NULLIF(v_q->>'topic', ''),
                NULLIF(v_q->>'explanation', ''),
                p_actor_id
            );
            v_total_marks := v_total_marks + COALESCE((v_q->>'marks')::INT, 10);
            v_idx := v_idx + 1;
        END LOOP;

        IF v_total_marks > 0 THEN
            UPDATE public.exams SET total_marks = v_total_marks WHERE id = v_exam_id;
        END IF;
    END IF;

    UPDATE public.course_topics
    SET exam_id = v_exam_id,
        lesson_type = 'quiz',
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_topic_id AND school_id = p_school_id;

    RETURN jsonb_build_object('success', TRUE, 'exam_id', v_exam_id, 'topic_id', p_topic_id);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lms_record_quiz_submission(
    p_school_id UUID,
    p_exam_id UUID,
    p_student_id UUID,
    p_answers JSONB,
    p_score NUMERIC,
    p_is_pass BOOLEAN,
    p_evaluation_details JSONB
)
RETURNS UUID
LANGUAGE plpgsql
AS $$
DECLARE
    v_sub_id UUID := gen_random_uuid();
BEGIN
    INSERT INTO public.exam_submissions (
        id, school_id, exam_id, student_id, answers, status, score,
        is_pass, graded_at, submitted_at, submission_type, evaluation_details
    )
    VALUES (
        v_sub_id, p_school_id, p_exam_id, p_student_id, COALESCE(p_answers, '{}'::jsonb),
        'graded', COALESCE(p_score, 0), COALESCE(p_is_pass, FALSE), NOW(), NOW(),
        'manual', COALESCE(p_evaluation_details, '{}'::jsonb)
    );
    RETURN v_sub_id;
END;
$$;


