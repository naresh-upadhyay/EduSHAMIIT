-- Migration 049: Wave 9 Stored Procedures & N+1 Elimination (EduSHAMIIT Backend)
-- 1. Exam review fetch bundle (10 sequential queries -> 1 atomic DB round-trip)
-- 2. Exam marks batch save + XP awards (3N REST/DB calls -> 1 atomic DB round-trip)
-- 3. Platform bulk domain HTTPS toggle (N UPDATEs -> 1 set-based statement, parity with Master)

CREATE OR REPLACE FUNCTION public.fn_exam_review_fetch_bundle(
    p_exam_id UUID,
    p_institute_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_target_student_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_exam JSONB;
    v_role_lower TEXT := LOWER(COALESCE(p_actor_role, 'student'));
    v_is_staff BOOLEAN;
    v_student_id UUID := p_actor_id;
    v_ward_id UUID;
    v_candidates JSONB := '[]'::jsonb;
    v_own_match BOOLEAN := FALSE;
    v_first_cand UUID;
    v_prof JSONB;
    v_mon JSONB := NULL;
    v_sub JSONB := NULL;
    v_sess JSONB := NULL;
    v_questions JSONB := '[]'::jsonb;
    v_bookmarks JSONB := '[]'::jsonb;
    v_notes JSONB := '[]'::jsonb;
BEGIN
    SELECT to_jsonb(e) || jsonb_build_object(
        'resolved_subject_name',
        COALESCE(NULLIF(BTRIM(e.subject_name), ''), s.name, asub.name, 'General')
    )
    INTO v_exam
    FROM public.exams e
    LEFT JOIN public.subjects s ON s.id = e.subject_id
    LEFT JOIN public.academic_subjects asub ON asub.id = e.subject_id
    WHERE e.id = p_exam_id AND e.institute_id = p_institute_id
    LIMIT 1;

    IF v_exam IS NULL THEN
        RETURN jsonb_build_object('error', 'not_found', 'message', 'Examination not found');
    END IF;

    v_is_staff := v_role_lower NOT IN ('student', 'parent', 'candidate', 'guest', 'applicant');

    IF v_role_lower = 'parent' THEN
        IF p_target_student_id IS NULL THEN
            SELECT ward_student_id INTO v_ward_id
            FROM public.profiles WHERE id = p_actor_id LIMIT 1;
            IF v_ward_id IS NULL THEN
                RETURN jsonb_build_object('error', 'permission', 'message', 'No linked ward student found for parent account');
            END IF;
            v_student_id := v_ward_id;
        ELSE
            IF NOT EXISTS (
                SELECT 1 FROM public.profiles
                WHERE id = p_actor_id AND ward_student_id = p_target_student_id
            ) THEN
                RETURN jsonb_build_object('error', 'permission', 'message', 'Parent is not authorized to view this student''s exam review');
            END IF;
            v_student_id := p_target_student_id;
        END IF;
    ELSIF v_is_staff AND p_target_student_id IS NOT NULL THEN
        v_student_id := p_target_student_id;
    ELSIF NOT v_is_staff AND p_target_student_id IS NOT NULL AND p_target_student_id <> p_actor_id THEN
        RETURN jsonb_build_object('error', 'permission', 'message', 'Students cannot access another student''s exam review');
    END IF;

    IF v_is_staff THEN
        SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_candidates
        FROM (
            SELECT jsonb_build_object(
                'student_id', sub.student_id,
                'status', sub.status,
                'score', sub.score,
                'submitted_at', sub.submitted_at,
                'full_name', COALESCE(p.full_name, p.email, 'Student'),
                'class_name', p.class,
                'roll_number', p.roll_number,
                'avatar_url', p.avatar_url
            ) AS x
            FROM public.exam_submissions sub
            LEFT JOIN public.profiles p ON p.id = sub.student_id
            WHERE sub.exam_id = p_exam_id AND sub.institute_id = p_institute_id
            ORDER BY sub.submitted_at DESC NULLS LAST, sub.created_at DESC
            LIMIT 100
        ) t;

        IF p_target_student_id IS NULL AND jsonb_array_length(v_candidates) > 0 THEN
            SELECT EXISTS (
                SELECT 1 FROM jsonb_array_elements(v_candidates) c
                WHERE (c->>'student_id') = p_actor_id::text
            ) INTO v_own_match;
            IF v_own_match THEN
                v_student_id := p_actor_id;
            ELSE
                SELECT NULLIF(v_candidates->0->>'student_id', '')::uuid INTO v_first_cand;
                IF v_first_cand IS NOT NULL THEN
                    v_student_id := v_first_cand;
                END IF;
            END IF;
        END IF;
    END IF;

    SELECT jsonb_build_object(
        'id', id,
        'full_name', full_name,
        'email', email,
        'class_name', class,
        'roll_number', roll_number,
        'avatar_url', avatar_url
    ) INTO v_prof
    FROM public.profiles
    WHERE id = v_student_id
    LIMIT 1;
    IF v_prof IS NULL THEN
        v_prof := jsonb_build_object('id', v_student_id::text, 'full_name', 'Student', 'class_name', '');
    END IF;

    BEGIN
        SELECT to_jsonb(m) INTO v_mon
        FROM public.exam_monitoring_sessions m
        WHERE m.exam_id = p_exam_id
        LIMIT 1;
    EXCEPTION WHEN OTHERS THEN
        v_mon := NULL;
    END;

    SELECT to_jsonb(sub) INTO v_sub
    FROM public.exam_submissions sub
    WHERE sub.exam_id = p_exam_id AND sub.student_id = v_student_id AND sub.institute_id = p_institute_id
    ORDER BY sub.submitted_at DESC NULLS LAST, sub.created_at DESC
    LIMIT 1;

    BEGIN
        SELECT to_jsonb(sess) INTO v_sess
        FROM public.exam_sessions sess
        WHERE sess.exam_id = p_exam_id AND sess.student_id = v_student_id AND sess.institute_id = p_institute_id
        ORDER BY sess.started_at DESC NULLS LAST, sess.created_at DESC
        LIMIT 1;
    EXCEPTION WHEN OTHERS THEN
        v_sess := NULL;
    END;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_questions
    FROM (
        SELECT to_jsonb(eq) || jsonb_build_object(
            'qb_topic', qb.topic,
            'qb_explanation', qb.explanation,
            'qb_model_answer', qb.model_answer,
            'qb_attachments', qb.attachments,
            'qb_tags', qb.tags
        ) AS x
        FROM public.exam_questions eq
        LEFT JOIN public.question_bank qb ON qb.id = eq.question_bank_id
        WHERE eq.exam_id = p_exam_id
        ORDER BY eq.order_number ASC, eq.created_at ASC
    ) t;

    BEGIN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', id, 'item_type', item_type, 'item_id', item_id, 'title', title
        )), '[]'::jsonb) INTO v_bookmarks
        FROM public.student_learning_bookmarks
        WHERE institute_id = p_institute_id AND student_id = v_student_id;
    EXCEPTION WHEN OTHERS THEN
        v_bookmarks := '[]'::jsonb;
    END;

    BEGIN
        SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_notes
        FROM (
            SELECT jsonb_build_object(
                'id', id,
                'question_id', question_id,
                'topic_name', topic_name,
                'resource_id', resource_id,
                'title', title,
                'note_text', note_text,
                'collection_name', collection_name,
                'updated_at', updated_at
            ) AS x
            FROM public.student_learning_notes
            WHERE institute_id = p_institute_id
              AND student_id = v_student_id
              AND exam_id = p_exam_id
              AND deleted_at IS NULL
            ORDER BY updated_at DESC
        ) t;
    EXCEPTION WHEN OTHERS THEN
        v_notes := '[]'::jsonb;
    END;

    RETURN jsonb_build_object(
        'ok', TRUE,
        'exam', v_exam,
        'student_id', v_student_id::text,
        'candidates_list', v_candidates,
        'student_profile', v_prof,
        'mon_session', v_mon,
        'submission', v_sub,
        'session', v_sess,
        'questions', v_questions,
        'bookmarks', v_bookmarks,
        'notes', v_notes
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_exam_save_marks_batch(
    p_institute_id UUID,
    p_exam_id UUID,
    p_subject_id UUID,
    p_entered_by UUID,
    p_entries JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_entered_by UUID := p_entered_by;
    v_ent JSONB;
    v_sid UUID;
    v_t NUMERIC;
    v_p NUMERIC;
    v_i NUMERIC;
    v_total NUMERIC;
    v_has_val BOOLEAN;
    v_max NUMERIC;
    v_pct NUMERIC;
    v_grade TEXT;
    v_existing_id UUID;
    v_saved INT := 0;
    v_xp_amt INT := 0;
    v_counts_result BOOLEAN := TRUE;
    v_ex_fy TEXT := '2026-27';
    v_ex_term TEXT := 'TERM_1';
    v_ex_title TEXT := 'Improvement Exam';
    v_src_type TEXT := 'EXAM';
    v_att TEXT;
BEGIN
    IF v_entered_by IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = v_entered_by) THEN
            v_entered_by := NULL;
        END IF;
    END IF;

    FOR v_ent IN SELECT * FROM jsonb_array_elements(COALESCE(p_entries, '[]'::jsonb)) LOOP
        v_sid := NULLIF(v_ent->>'student_id', '')::uuid;
        v_t := CASE WHEN jsonb_typeof(v_ent->'theory_marks') IN ('number', 'string') AND NULLIF(v_ent->>'theory_marks', '') IS NOT NULL
                    THEN (v_ent->>'theory_marks')::numeric ELSE NULL END;
        v_p := CASE WHEN jsonb_typeof(v_ent->'practical_marks') IN ('number', 'string') AND NULLIF(v_ent->>'practical_marks', '') IS NOT NULL
                    THEN (v_ent->>'practical_marks')::numeric ELSE NULL END;
        v_i := CASE WHEN jsonb_typeof(v_ent->'internal_marks') IN ('number', 'string') AND NULLIF(v_ent->>'internal_marks', '') IS NOT NULL
                    THEN (v_ent->>'internal_marks')::numeric ELSE NULL END;

        v_total := 0;
        v_has_val := FALSE;
        IF jsonb_typeof(v_ent->'marks_obtained') IN ('number', 'string')
           AND NULLIF(v_ent->>'marks_obtained', '') IS NOT NULL
           AND v_t IS NULL AND v_p IS NULL AND v_i IS NULL THEN
            v_t := (v_ent->>'marks_obtained')::numeric;
            v_total := v_t;
            v_has_val := TRUE;
        ELSE
            IF v_t IS NOT NULL THEN v_total := v_total + v_t; v_has_val := TRUE; END IF;
            IF v_p IS NOT NULL THEN v_total := v_total + v_p; v_has_val := TRUE; END IF;
            IF v_i IS NOT NULL THEN v_total := v_total + v_i; v_has_val := TRUE; END IF;
        END IF;

        v_max := COALESCE(NULLIF(v_ent->>'max_marks', '')::numeric, 100.0);
        IF v_has_val AND v_max > 0 THEN
            v_pct := ROUND((v_total / v_max) * 100.0, 2);
            v_grade := CASE
                WHEN v_pct >= 91 THEN 'A1'
                WHEN v_pct >= 81 THEN 'A2'
                WHEN v_pct >= 71 THEN 'B1'
                WHEN v_pct >= 61 THEN 'B2'
                WHEN v_pct >= 51 THEN 'C1'
                WHEN v_pct >= 41 THEN 'C2'
                WHEN v_pct >= 33 THEN 'D'
                ELSE 'E'
            END;
        ELSE
            v_pct := NULL;
            v_grade := NULL;
        END IF;

        SELECT id INTO v_existing_id
        FROM public.exam_marks_entries
        WHERE exam_id = p_exam_id AND student_id = v_sid
        LIMIT 1;

        IF v_existing_id IS NOT NULL THEN
            UPDATE public.exam_marks_entries
            SET institute_id = p_institute_id,
                student_name = COALESCE(NULLIF(v_ent->>'student_name', ''), 'Student'),
                roll_number = COALESCE(v_ent->>'roll_number', ''),
                class_name = COALESCE(NULLIF(v_ent->>'class_name', ''), 'Class 10'),
                section_name = COALESCE(NULLIF(v_ent->>'section_name', ''), 'A'),
                subject_id = p_subject_id,
                max_marks = v_max,
                theory_marks = v_t,
                practical_marks = v_p,
                internal_marks = v_i,
                total_marks_obtained = CASE WHEN v_has_val THEN v_total ELSE NULL END,
                percentage = v_pct,
                grade = v_grade,
                attendance_status = COALESCE(NULLIF(v_ent->>'attendance_status', ''), 'present'),
                approval_status = COALESCE(NULLIF(v_ent->>'approval_status', ''), 'draft'),
                entered_by = v_entered_by,
                updated_at = NOW()
            WHERE id = v_existing_id;
        ELSE
            INSERT INTO public.exam_marks_entries (
                institute_id, exam_id, student_id, student_name, roll_number,
                class_name, section_name, subject_id, max_marks,
                theory_marks, practical_marks, internal_marks,
                total_marks_obtained, percentage, grade,
                attendance_status, approval_status, entered_by
            ) VALUES (
                p_institute_id, p_exam_id, v_sid,
                COALESCE(NULLIF(v_ent->>'student_name', ''), 'Student'),
                COALESCE(v_ent->>'roll_number', ''),
                COALESCE(NULLIF(v_ent->>'class_name', ''), 'Class 10'),
                COALESCE(NULLIF(v_ent->>'section_name', ''), 'A'),
                p_subject_id, v_max, v_t, v_p, v_i,
                CASE WHEN v_has_val THEN v_total ELSE NULL END,
                v_pct, v_grade,
                COALESCE(NULLIF(v_ent->>'attendance_status', ''), 'present'),
                COALESCE(NULLIF(v_ent->>'approval_status', ''), 'draft'),
                v_entered_by
            );
        END IF;
        v_saved := v_saved + 1;
    END LOOP;

    -- Award XP if configured or improvement/XP-only exam
    BEGIN
        SELECT COALESCE(xp_reward, 0), COALESCE(counts_toward_result, TRUE),
               COALESCE(NULLIF(academic_session, ''), '2026-27'),
               COALESCE(NULLIF(term_code, ''), 'TERM_1'),
               COALESCE(NULLIF(title, ''), 'Improvement Exam')
        INTO v_xp_amt, v_counts_result, v_ex_fy, v_ex_term, v_ex_title
        FROM public.exams WHERE id = p_exam_id LIMIT 1;

        IF v_xp_amt <= 0 AND NOT v_counts_result THEN
            v_xp_amt := 50;
        END IF;

        IF v_xp_amt > 0 THEN
            v_src_type := CASE WHEN NOT v_counts_result THEN 'IMPROVEMENT_EXAM' ELSE 'EXAM' END;
            FOR v_ent IN SELECT * FROM jsonb_array_elements(COALESCE(p_entries, '[]'::jsonb)) LOOP
                v_sid := NULLIF(v_ent->>'student_id', '')::uuid;
                v_att := LOWER(COALESCE(NULLIF(v_ent->>'attendance_status', ''), 'present'));
                IF v_sid IS NOT NULL AND v_att = 'present' THEN
                    BEGIN
                        PERFORM public.fn_xp_award_event(
                            p_institute_id, v_sid, v_xp_amt, v_src_type, p_exam_id,
                            'Completed ' || v_ex_title, 'STU_EXAM_GRADED', 'EXAMS_TESTS',
                            v_entered_by, 'exam_marks:' || p_exam_id::text || ':' || v_sid::text,
                            FALSE, v_ex_fy, v_ex_term, NULL
                        );
                    EXCEPTION WHEN OTHERS THEN NULL;
                    END;
                END IF;
            END LOOP;
        END IF;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;

    RETURN jsonb_build_object('saved_count', v_saved);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_bulk_set_domains_https(
    p_domain_ids UUID[],
    p_enforce_https BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_updated INT := 0;
BEGIN
    IF p_domain_ids IS NULL OR array_length(p_domain_ids, 1) IS NULL THEN
        RETURN jsonb_build_object('updated', 0);
    END IF;
    UPDATE public.institute_domains
    SET enforce_https = p_enforce_https, updated_at = NOW()
    WHERE id = ANY(p_domain_ids);
    GET DIAGNOSTICS v_updated = ROW_COUNT;
    RETURN jsonb_build_object('updated', v_updated);
END;
$$;
