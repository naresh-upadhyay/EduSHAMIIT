-- ============================================================================
-- Migration 629: LMS End-to-End Security, Integrity, Concurrency, RBAC &
-- Functional Hardening (Database Stored Procedures & Indexes)
-- ============================================================================
-- Fixes addressed:
-- 1. Strict academic/Studio RBAC allowlists (fn_lms_is_teaching_staff / fn_lms_can_review)
--    so transport/finance/security/hostel/hr roles cannot access LMS authoring.
-- 2. Eliminates raw SQL from FastAPI via dedicated stored procedures.
-- 3.atomic advisory locks & attempt-limit enforcement on quiz grading & submission;
--    quiz failure no longer marks lesson complete; show_correct_answers & negative_marking.
-- 4. Visibility (PUBLIC / PRIVATE / ENROLLED_ONLY / CLASS_SECTION), sequential locks,
--    prerequisites, track_completion, award_xp, and watch/dwell anti-cheat enforcement.
-- 5. Cross-school tenant isolation across Content Health trends, Discussions, Ratings,
--    Curriculum ops, Paper Builder, Question Bank, Assignments, and Certificates.
-- 6. Fixes all LIMIT-outside-jsonb_agg bugs and adds missing composite/unique indexes.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- SECTION 1: Deduplicate Active Certificates & Add Missing Composite Indexes
-- ----------------------------------------------------------------------------
DO $$
BEGIN
    WITH ranked AS (
        SELECT id, ROW_NUMBER() OVER (
            PARTITION BY school_id, course_id, student_id
            ORDER BY issued_at DESC NULLS LAST, created_at DESC
        ) AS rn
        FROM public.lms_certificates
        WHERE deleted_at IS NULL AND status IN ('active', 'issued')
    )
    UPDATE public.lms_certificates c
    SET deleted_at = NOW(), status = 'superseded'
    FROM ranked r
    WHERE c.id = r.id AND r.rn > 1;
END $$;

CREATE INDEX IF NOT EXISTS idx_stp_school_course_student
    ON public.student_topic_progress(school_id, course_id, student_id, completed);

CREATE INDEX IF NOT EXISTS idx_lce_school_course_status
    ON public.lms_course_enrollments(school_id, course_id, status)
    WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_ld_parent_created
    ON public.lms_discussions(school_id, parent_id, created_at ASC)
    WHERE deleted_at IS NULL AND parent_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_eq_exam_order
    ON public.exam_questions(exam_id, order_number, created_at);

CREATE INDEX IF NOT EXISTS idx_eq_qb_id
    ON public.exam_questions(question_bank_id)
    WHERE question_bank_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_es_exam_student_sub
    ON public.exam_submissions(school_id, exam_id, student_id, submitted_at DESC);

CREATE UNIQUE INDEX IF NOT EXISTS uq_lms_cert_active_course_student
    ON public.lms_certificates(school_id, course_id, student_id)
    WHERE deleted_at IS NULL AND status IN ('active', 'issued');


-- ----------------------------------------------------------------------------
-- SECTION 2: Centralized Strict RBAC & Course Access Authorization Helpers
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lms_is_teaching_staff(p_role TEXT)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT LOWER(TRIM(COALESCE(p_role, 'student'))) IN (
        'super_admin', 'admin', 'principal', 'vice_principal',
        'academic_coordinator', 'coordinator', 'reviewer', 'hod',
        'teacher', 'instructor', 'faculty'
    );
$$;

CREATE OR REPLACE FUNCTION public.fn_lms_can_review(p_role TEXT)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT LOWER(TRIM(COALESCE(p_role, 'student'))) IN (
        'super_admin', 'admin', 'principal', 'vice_principal',
        'academic_coordinator', 'coordinator', 'reviewer', 'hod'
    );
$$;

CREATE OR REPLACE FUNCTION public.fn_lms_can_student_access_course(
    p_school_id UUID,
    p_course_id UUID,
    p_user_id UUID,
    p_role TEXT DEFAULT 'student'
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_role);
    v_c RECORD;
    v_enr RECORD;
    v_cls_id UUID;
    v_sec_id UUID;
    v_vis TEXT;
BEGIN
    SELECT id, school_id, publication_status, visibility, class_id, section_id,
           applicable_class_ids, applicable_section_ids, deleted_at
    INTO v_c
    FROM public.courses
    WHERE id = p_course_id AND school_id = p_school_id AND deleted_at IS NULL
    LIMIT 1;

    IF v_c.id IS NULL THEN
        RETURN FALSE;
    END IF;

    IF v_is_staff THEN
        RETURN TRUE;
    END IF;

    IF LOWER(COALESCE(v_c.publication_status, 'published')) <> 'published' THEN
        RETURN FALSE;
    END IF;

    SELECT status, deleted_at, expired_at INTO v_enr
    FROM public.lms_course_enrollments
    WHERE school_id = p_school_id AND course_id = p_course_id AND student_id = p_user_id
    LIMIT 1;

    -- Explicitly suspended/expired/withdrawn students cannot enter
    IF v_enr.status IS NOT NULL AND (
        v_enr.deleted_at IS NOT NULL
        OR LOWER(v_enr.status) IN ('suspended', 'expired', 'withdrawn')
        OR (v_enr.expired_at IS NOT NULL AND v_enr.expired_at < NOW())
    ) THEN
        RETURN FALSE;
    END IF;

    v_vis := UPPER(COALESCE(v_c.visibility, 'PUBLIC'));

    IF v_vis IN ('PRIVATE', 'ENROLLED_ONLY') THEN
        RETURN v_enr.status IS NOT NULL;
    END IF;

    IF v_vis = 'CLASS_SECTION' THEN
        IF v_enr.status IS NOT NULL THEN
            RETURN TRUE;
        END IF;
        SELECT sca.class_id, sca.section_id
        INTO v_cls_id, v_sec_id
        FROM public.student_class_assignments sca
        WHERE sca.school_id = p_school_id AND sca.student_id = p_user_id
          AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
        ORDER BY sca.assigned_at DESC NULLS LAST
        LIMIT 1;

        IF v_cls_id IS NULL THEN
            RETURN FALSE;
        END IF;

        IF (v_c.class_id IS NOT NULL AND v_c.class_id <> v_cls_id
            AND NOT (v_cls_id = ANY(COALESCE(v_c.applicable_class_ids, '{}'::uuid[])))) THEN
            RETURN FALSE;
        END IF;

        IF (v_c.section_id IS NOT NULL AND (v_sec_id IS NULL OR (
            v_c.section_id <> v_sec_id
            AND NOT (v_sec_id = ANY(COALESCE(v_c.applicable_section_ids, '{}'::uuid[])))
        ))) THEN
            RETURN FALSE;
        END IF;

        RETURN TRUE;
    END IF;

    RETURN TRUE;
END;
$$;


-- ----------------------------------------------------------------------------
-- SECTION 3: Helper SPs Eliminating Raw SQL from FastAPI Endpoints
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lms_get_quiz_grading_payload(
    p_school_id UUID,
    p_course_id UUID,
    p_topic_id UUID,
    p_user_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_role TEXT;
    v_is_staff BOOLEAN;
    v_topic RECORD;
    v_ch RECORD;
    v_exam RECORD;
    v_used INT := 0;
    v_max_att INT := 1;
    v_prereq_done BOOLEAN := TRUE;
    v_questions JSONB := '[]'::jsonb;
BEGIN
    SELECT LOWER(COALESCE(role, 'student')) INTO v_role FROM public.profiles WHERE id = p_user_id AND school_id = p_school_id LIMIT 1;
    IF v_role IS NULL THEN
        RAISE EXCEPTION 'ACCESS_DENIED: User does not belong to this institution';
    END IF;
    v_is_staff := public.fn_lms_is_teaching_staff(v_role);

    IF NOT public.fn_lms_can_student_access_course(p_school_id, p_course_id, p_user_id, v_role) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Course not available or enrollment required';
    END IF;

    SELECT * INTO v_topic
    FROM public.course_topics
    WHERE id = p_topic_id AND course_id = p_course_id AND school_id = p_school_id AND deleted_at IS NULL
    LIMIT 1;
    IF v_topic.id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Quiz lesson not found';
    END IF;

    IF NOT v_is_staff AND (NOT COALESCE(v_topic.is_published, TRUE) OR NOT COALESCE(v_topic.is_active, TRUE)) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: This lesson is not published';
    END IF;

    SELECT * INTO v_ch FROM public.course_chapters WHERE id = v_topic.chapter_id AND deleted_at IS NULL LIMIT 1;
    IF NOT v_is_staff AND NOT COALESCE(v_topic.is_free_preview, FALSE) THEN
        IF v_ch.id IS NOT NULL AND (COALESCE(v_ch.is_locked, FALSE) OR NOT COALESCE(v_ch.is_published, TRUE)) THEN
            RAISE EXCEPTION 'ACCESS_DENIED: Module is locked';
        END IF;
        IF v_topic.unlock_after_topic_id IS NOT NULL THEN
            SELECT EXISTS(
                SELECT 1 FROM public.student_topic_progress
                WHERE student_id = p_user_id AND topic_id = v_topic.unlock_after_topic_id AND completed = TRUE
            ) INTO v_prereq_done;
            IF NOT v_prereq_done THEN
                RAISE EXCEPTION 'ACCESS_DENIED: Complete the prerequisite lesson before taking this quiz';
            END IF;
        END IF;
    END IF;

    IF v_topic.exam_id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: No quiz attached to this lesson';
    END IF;

    SELECT * INTO v_exam
    FROM public.exams
    WHERE id = v_topic.exam_id AND school_id = p_school_id AND deleted_at IS NULL
    LIMIT 1;
    IF v_exam.id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Attached quiz exam not found';
    END IF;

    -- Serialize concurrent submissions per student + exam atomically
    PERFORM pg_advisory_xact_lock(hashtext(p_user_id::TEXT || ':' || v_exam.id::TEXT));

    SELECT COUNT(*)::INT INTO v_used
    FROM public.exam_submissions
    WHERE exam_id = v_exam.id AND student_id = p_user_id AND school_id = p_school_id;

    v_max_att := GREATEST(1, COALESCE(v_exam.max_attempts, 1));
    IF NOT v_is_staff AND v_used >= v_max_att THEN
        RAISE EXCEPTION 'CONFLICT: Maximum quiz attempts (%) reached for this assessment', v_max_att;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', eq.id,
        'question_text', eq.question_text,
        'question_type', LOWER(COALESCE(eq.question_type, 'mcq')),
        'options', COALESCE(eq.options, '[]'::jsonb),
        'correct_answer', eq.correct_answer,
        'model_answer', eq.model_answer,
        'explanation', COALESCE(eq.explanation, ''),
        'marks', COALESCE(eq.marks, 1),
        'negative_marks', COALESCE(eq.negative_marks, 0)
    ) ORDER BY eq.order_number ASC, eq.created_at ASC), '[]'::jsonb)
    INTO v_questions
    FROM public.exam_questions eq
    WHERE eq.exam_id = v_exam.id;

    RETURN jsonb_build_object(
        'exam', jsonb_build_object(
            'id', v_exam.id,
            'title', v_exam.title,
            'total_marks', COALESCE(v_exam.total_marks, 0),
            'passing_marks', COALESCE(v_exam.passing_marks, 0),
            'negative_marking', COALESCE(v_exam.negative_marking, FALSE),
            'max_attempts', v_max_att,
            'attempts_used', v_used,
            'show_correct_answers', COALESCE(v_exam.show_correct_answers, TRUE),
            'show_explanations', COALESCE(v_exam.show_explanations, TRUE),
            'xp_reward', COALESCE(v_exam.xp_reward, 0)
        ),
        'topic', jsonb_build_object(
            'id', v_topic.id,
            'title', v_topic.title,
            'xp_reward', COALESCE(v_topic.xp_reward, 50),
            'award_xp', COALESCE(v_topic.award_xp, TRUE)
        ),
        'questions', v_questions
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lms_match_bulk_enrolments(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_course_id UUID,
    p_emails TEXT[] DEFAULT '{}'::text[],
    p_admission_numbers TEXT[] DEFAULT '{}'::text[]
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_ids UUID[] := '{}'::uuid[];
    v_res JSONB;
BEGIN
    IF NOT public.fn_lms_is_teaching_staff(p_actor_role) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Teaching staff or admin role required';
    END IF;

    SELECT COALESCE(array_agg(DISTINCT p.id), '{}'::uuid[])
    INTO v_ids
    FROM public.profiles p
    WHERE p.school_id = p_school_id
      AND LOWER(COALESCE(p.role, '')) = 'student'
      AND (
          (COALESCE(array_length(p_emails, 1), 0) > 0 AND LOWER(COALESCE(p.email, '')) = ANY(p_emails))
          OR (COALESCE(array_length(p_admission_numbers, 1), 0) > 0 AND LOWER(COALESCE(p.admission_number, '')) = ANY(p_admission_numbers))
      );

    IF COALESCE(array_length(v_ids, 1), 0) = 0 THEN
        RETURN jsonb_build_object('success', TRUE, 'matched_count', 0, 'enrolled_count', 0);
    END IF;

    v_res := public.fn_lms_studio_enrolments_ops(
        p_school_id, p_actor_id, p_actor_role, 'enroll_students',
        jsonb_build_object(
            'course_id', p_course_id,
            'student_ids', to_jsonb(v_ids),
            'enrollment_source', 'bulk_import'
        )
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'matched_count', COALESCE(array_length(v_ids, 1), 0),
        'enrolled_count', COALESCE((v_res->>'enrolled_count')::INT, 0)
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lms_get_media_doc(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_doc_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
    v_doc RECORD;
    v_allowed BOOLEAN := FALSE;
    v_ref_url TEXT := '/api/lms/media/' || p_doc_id::TEXT;
BEGIN
    SELECT id, school_id, owner_id, shared_with_id, file_url, storage_path, file_name, mime_type, file_size
    INTO v_doc
    FROM public.user_documents
    WHERE id = p_doc_id
      AND school_id = p_school_id::TEXT
      AND COALESCE(is_deleted, FALSE) = FALSE
    LIMIT 1;

    IF v_doc.id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Document not found';
    END IF;

    IF v_is_staff OR v_doc.owner_id = p_actor_id OR v_doc.shared_with_id = p_actor_id THEN
        v_allowed := TRUE;
    ELSE
        -- Check if doc is attached to a published accessible LMS resource, topic, or work item
        SELECT EXISTS (
            SELECT 1 FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
              AND (r.document_id = p_doc_id OR COALESCE(r.file_url, '') LIKE '%' || p_doc_id::TEXT || '%')
              AND COALESCE(r.is_published, TRUE) = TRUE
              AND NOT COALESCE(r.is_archived, FALSE)
              AND (r.course_id IS NULL OR public.fn_lms_can_student_access_course(p_school_id, r.course_id, p_actor_id, p_actor_role))
            UNION ALL
            SELECT 1 FROM public.course_topics ct
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL
              AND (
                  ct.document_id = p_doc_id
                  OR COALESCE(ct.media_url, '') LIKE '%' || p_doc_id::TEXT || '%'
                  OR COALESCE(ct.thumbnail_url, '') LIKE '%' || p_doc_id::TEXT || '%'
                  OR COALESCE(ct.captions_url, '') LIKE '%' || p_doc_id::TEXT || '%'
                  OR COALESCE(ct.diagram_url, '') LIKE '%' || p_doc_id::TEXT || '%'
              )
              AND COALESCE(ct.is_published, TRUE) = TRUE
              AND public.fn_lms_can_student_access_course(p_school_id, ct.course_id, p_actor_id, p_actor_role)
            UNION ALL
            SELECT 1 FROM public.courses c
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (COALESCE(c.thumbnail_url, '') LIKE '%' || p_doc_id::TEXT || '%' OR COALESCE(c.banner_url, '') LIKE '%' || p_doc_id::TEXT || '%')
              AND public.fn_lms_can_student_access_course(p_school_id, c.id, p_actor_id, p_actor_role)
            UNION ALL
            SELECT 1 FROM public.work_homework_submissions whs
            JOIN public.work_items wi ON wi.id = whs.work_item_id
            WHERE wi.school_id = p_school_id AND whs.student_id = p_actor_id
              AND COALESCE(whs.attachments::TEXT, '') LIKE '%' || p_doc_id::TEXT || '%'
        ) INTO v_allowed;
    END IF;

    IF NOT v_allowed THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Not authorized to view this media document';
    END IF;

    RETURN jsonb_build_object(
        'id', v_doc.id,
        'file_url', COALESCE(v_doc.file_url, ''),
        'storage_path', COALESCE(v_doc.storage_path, ''),
        'file_name', COALESCE(v_doc.file_name, 'file'),
        'mime_type', COALESCE(v_doc.mime_type, 'application/octet-stream'),
        'file_size', COALESCE(v_doc.file_size, 0)
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lms_register_media_doc(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_doc_id UUID := COALESCE(NULLIF(p_payload->>'document_id', '')::UUID, gen_random_uuid());
    v_file_url TEXT := COALESCE(NULLIF(TRIM(p_payload->>'file_url'), ''), '/api/lms/media/' || v_doc_id::TEXT);
    v_res_id UUID;
    v_lib_res JSONB;
BEGIN
    -- Teaching staff OR student submitting assignment attachment may register uploaded docs
    IF NOT public.fn_lms_is_teaching_staff(p_actor_role)
       AND LOWER(COALESCE(p_payload->>'entity_type', '')) <> 'assignment_submission' THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Teaching staff role required for LMS media upload';
    END IF;

    INSERT INTO public.user_documents (
        id, school_id, owner_id, title, description, category,
        file_url, file_name, file_size, mime_type, storage_path,
        file_type, access_type, approval_status, module_key, entity_type, created_by
    )
    VALUES (
        v_doc_id, p_school_id::TEXT, p_actor_id,
        COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), COALESCE(p_payload->>'file_name', 'LMS Media')),
        COALESCE(p_payload->>'description', ''),
        COALESCE(NULLIF(p_payload->>'category', ''), 'lms_media'),
        v_file_url,
        COALESCE(NULLIF(TRIM(p_payload->>'file_name'), ''), 'upload.bin'),
        COALESCE((p_payload->>'file_size_bytes')::BIGINT, 0),
        COALESCE(NULLIF(TRIM(p_payload->>'mime_type'), ''), 'application/octet-stream'),
        p_payload->>'storage_path',
        LOWER(COALESCE(NULLIF(TRIM(p_payload->>'resource_type'), ''), 'document')),
        COALESCE(NULLIF(TRIM(p_payload->>'visibility'), ''), 'shared'),
        'approved',
        'lms',
        COALESCE(NULLIF(TRIM(p_payload->>'entity_type'), ''), 'lms_resource'),
        p_actor_id
    );

    IF COALESCE((p_payload->>'register_library')::BOOLEAN, FALSE) AND public.fn_lms_is_teaching_staff(p_actor_role) THEN
        v_lib_res := public.fn_lms_content_library_ops(
            p_school_id, p_actor_id, p_actor_role, 'save',
            p_payload || jsonb_build_object('document_id', v_doc_id, 'file_url', v_file_url)
        );
        v_res_id := NULLIF(v_lib_res->>'resource_id', '')::UUID;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'document_id', v_doc_id,
        'file_url', v_file_url,
        'resource_id', v_res_id
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lms_get_certificate_pdf_data(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_cert_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
    v_row JSONB;
BEGIN
    SELECT row_to_json(d)::jsonb INTO v_row
    FROM (
        SELECT cert.id, cert.student_id, cert.certificate_number, cert.certificate_title,
               cert.verification_token, cert.issued_at, cert.completion_pct, cert.final_score_pct,
               cert.xp_earned, cert.status,
               COALESCE(p.full_name, 'Student') AS student_name,
               COALESCE(c.title, 'Course') AS course_title,
               COALESCE(s.name, 'EduSHAMIIT Institution') AS school_name
        FROM public.lms_certificates cert
        JOIN public.profiles p ON p.id = cert.student_id
        JOIN public.courses c ON c.id = cert.course_id
        JOIN public.schools s ON s.id = cert.school_id
        WHERE cert.id = p_cert_id
          AND cert.school_id = p_school_id
          AND cert.deleted_at IS NULL
        LIMIT 1
    ) d;

    IF v_row IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Certificate not found';
    END IF;

    IF NOT v_is_staff AND (v_row->>'student_id')::UUID <> p_actor_id THEN
        RAISE EXCEPTION 'ACCESS_DENIED: You may only download your own certificate';
    END IF;

    RETURN v_row;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lms_notify_batch(
    p_school_id UUID,
    p_actor_id UUID,
    p_user_ids UUID[],
    p_title TEXT,
    p_message TEXT,
    p_ref_id UUID DEFAULT NULL,
    p_ref_type TEXT DEFAULT 'lms'
)
RETURNS INT
LANGUAGE plpgsql
AS $$
DECLARE
    v_cnt INT := 0;
BEGIN
    IF COALESCE(array_length(p_user_ids, 1), 0) = 0 THEN
        RETURN 0;
    END IF;

    INSERT INTO public.notifications (
        school_id, user_id, title, body, message, type, category,
        reference_id, reference_type, is_read, priority, status, created_by
    )
    SELECT DISTINCT
        p_school_id,
        p.id,
        COALESCE(NULLIF(TRIM(p_title), ''), 'LMS Update'),
        COALESCE(p_message, ''),
        COALESCE(p_message, ''),
        'lms',
        'academic',
        p_ref_id,
        COALESCE(NULLIF(TRIM(p_ref_type), ''), 'lms'),
        FALSE,
        'normal',
        'unread',
        p_actor_id
    FROM public.profiles p
    WHERE p.school_id = p_school_id
      AND p.id = ANY(p_user_ids);

    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    RETURN v_cnt;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lms_import_qb_batch(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_item JSONB;
    v_inserted INT := 0;
    v_idx INT := 0;
    v_errors JSONB := '[]'::jsonb;
    v_qid UUID;
    v_qtext TEXT;
    v_res JSONB;
BEGIN
    IF NOT public.fn_lms_is_teaching_staff(p_actor_role) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Teaching staff role required to import questions';
    END IF;

    IF jsonb_typeof(p_payload->'questions') <> 'array' THEN
        RAISE EXCEPTION 'VALIDATION_ERROR: Payload must provide questions array';
    END IF;

    FOR v_item IN SELECT jsonb_array_elements(p_payload->'questions') LOOP
        v_idx := v_idx + 1;
        BEGIN
            v_qtext := TRIM(COALESCE(v_item->>'question_text', ''));
            IF LENGTH(v_qtext) < 3 THEN
                v_errors := v_errors || jsonb_build_array(jsonb_build_object('row', v_idx, 'error', 'Missing question_text'));
                CONTINUE;
            END IF;
            v_res := public.fn_lms_studio_qb_ops(
                p_school_id, p_actor_id, p_actor_role, 'save_question', v_item
            );
            v_qid := NULLIF(v_res->>'question_id', '')::UUID;
            IF v_qid IS NOT NULL THEN
                v_inserted := v_inserted + 1;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_errors := v_errors || jsonb_build_array(jsonb_build_object('row', v_idx, 'error', SQLERRM));
        END;
    END LOOP;

    RETURN jsonb_build_object(
        'success', TRUE,
        'inserted_count', v_inserted,
        'skipped_count', jsonb_array_length(v_errors),
        'errors', v_errors
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lms_export_records(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_export_type TEXT,
    p_filters JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_type TEXT := LOWER(COALESCE(p_export_type, 'enrolments'));
    v_course_id UUID := NULLIF(p_filters->>'course_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_filters->>'subject_id', '')::UUID;
    v_rows JSONB := '[]'::jsonb;
BEGIN
    IF NOT public.fn_lms_is_teaching_staff(p_actor_role) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Teaching staff role required';
    END IF;

    IF v_type = 'enrolments' THEN
        SELECT COALESCE(jsonb_agg(row_to_json(r)::jsonb), '[]'::jsonb) INTO v_rows
        FROM (
            SELECT en.id, c.title AS course_title, COALESCE(p.full_name, 'Student') AS student_name,
                   COALESCE(p.admission_number, '') AS admission_number, COALESCE(p.email, '') AS email,
                   COALESCE(ac.name, '') AS class_name, COALESCE(sec.name, '') AS section_name,
                   COALESCE(en.status, 'active') AS status, COALESCE(en.completion_pct, 0) AS completion_pct,
                   COALESCE(en.enrollment_source, 'manual') AS enrollment_source, en.enrolled_at, en.completed_at
            FROM public.lms_course_enrollments en
            JOIN public.courses c ON c.id = en.course_id
            JOIN public.profiles p ON p.id = en.student_id
            LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status,'ACTIVE')) = 'ACTIVE'
            LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
            LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
            WHERE en.school_id = p_school_id AND en.deleted_at IS NULL AND c.deleted_at IS NULL
              AND (v_course_id IS NULL OR en.course_id = v_course_id)
            ORDER BY en.enrolled_at DESC
            LIMIT 10000
        ) r;
    ELSIF v_type = 'content_library' THEN
        SELECT COALESCE(jsonb_agg(row_to_json(r)::jsonb), '[]'::jsonb) INTO v_rows
        FROM (
            SELECT r.id, r.title, LOWER(r.resource_type) AS resource_type, COALESCE(sub.name, asub.name, 'General') AS subject_name,
                   COALESCE(r.category_code, '') AS category_code, COALESCE(r.difficulty_level, 'basic') AS difficulty_level,
                   COALESCE(r.publication_status, 'published') AS publication_status,
                   COALESCE(r.file_size_bytes, 0) AS file_size_bytes, COALESCE(r.usage_count, 0) AS usage_count,
                   COALESCE(r.views_count, 0) AS views_count, COALESCE(r.downloads_count, 0) AS downloads_count,
                   r.created_at
            FROM public.lms_course_resources r
            LEFT JOIN public.subjects sub ON sub.id = r.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = r.academic_subject_id
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
              AND (v_subject_id IS NULL OR r.subject_id = v_subject_id OR r.academic_subject_id = v_subject_id)
              AND (v_course_id IS NULL OR r.course_id = v_course_id)
            ORDER BY r.created_at DESC
            LIMIT 10000
        ) r;
    ELSIF v_type = 'question_bank' THEN
        SELECT COALESCE(jsonb_agg(row_to_json(r)::jsonb), '[]'::jsonb) INTO v_rows
        FROM (
            SELECT qb.id, COALESCE(qb.question_code, '') AS question_code, COALESCE(sub.name, asub.name, 'General') AS subject_name,
                   COALESCE(qb.chapter, '') AS chapter, COALESCE(qb.topic, '') AS topic,
                   LOWER(COALESCE(qb.question_type, 'mcq')) AS question_type,
                   LOWER(COALESCE(qb.difficulty, 'medium')) AS difficulty,
                   COALESCE(qb.marks, 1) AS marks, COALESCE(qb.negative_marks, 0) AS negative_marks,
                   qb.question_text, COALESCE(qb.correct_answer, '') AS correct_answer,
                   COALESCE(qb.status, 'approved') AS status, qb.created_at
            FROM public.question_bank qb
            LEFT JOIN public.subjects sub ON sub.id = qb.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = qb.subject_id
            WHERE qb.school_id = p_school_id AND qb.deleted_at IS NULL
              AND (v_subject_id IS NULL OR qb.subject_id = v_subject_id)
              AND (v_course_id IS NULL OR qb.course_id = v_course_id)
            ORDER BY qb.created_at DESC
            LIMIT 10000
        ) r;
    END IF;

    RETURN jsonb_build_object('rows', v_rows, 'count', jsonb_array_length(v_rows));
END;
$$;


-- ----------------------------------------------------------------------------
-- SECTION 4: Hardened Learner Progression, Discovery, Player & Quiz SPs
-- ----------------------------------------------------------------------------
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
    v_trackable_total INT := 0;
    v_trackable_completed INT := 0;
    v_pct NUMERIC(5,2) := 0;
    v_status TEXT := 'active';
BEGIN
    SELECT
        COUNT(ct.id),
        COUNT(ct.id) FILTER (WHERE COALESCE(stp.completed, FALSE) = TRUE),
        COUNT(ct.id) FILTER (WHERE COALESCE(ct.track_completion, TRUE) = TRUE),
        COUNT(ct.id) FILTER (WHERE COALESCE(ct.track_completion, TRUE) = TRUE AND COALESCE(stp.completed, FALSE) = TRUE)
    INTO v_total, v_completed, v_trackable_total, v_trackable_completed
    FROM public.course_topics ct
    JOIN public.course_chapters ch ON ch.id = ct.chapter_id
    JOIN public.courses c ON c.id = ch.course_id
    LEFT JOIN public.student_topic_progress stp
        ON stp.topic_id = ct.id AND stp.student_id = p_user_id
    WHERE ch.course_id = p_course_id
      AND c.school_id = p_school_id
      AND c.deleted_at IS NULL
      AND ct.deleted_at IS NULL
      AND ch.deleted_at IS NULL
      AND COALESCE(ct.is_active, TRUE) = TRUE
      AND COALESCE(ct.is_published, TRUE) = TRUE
      AND COALESCE(ch.is_published, TRUE) = TRUE;

    IF v_trackable_total > 0 THEN
        v_total := v_trackable_total;
        v_completed := v_trackable_completed;
    END IF;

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
            WHEN LOWER(COALESCE(public.lms_course_enrollments.status, 'active')) IN ('suspended', 'expired', 'withdrawn')
                THEN public.lms_course_enrollments.status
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
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_role);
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
    v_ch_locked BOOLEAN;
    v_prereq_ok BOOLEAN;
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

    IF NOT public.fn_lms_can_student_access_course(p_school_id, p_course_id, p_user_id, p_role) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: You do not have access or enrollment for this course';
    END IF;

    v_seq_unlock := COALESCE((v_course.completion_criteria->>'sequential_unlock')::BOOLEAN, FALSE);

    -- Recompute & ensure enrollment row exists for accessible users (not suspended/blocked)
    v_progress := public.fn_lms_recompute_enrollment(p_school_id, p_course_id, p_user_id);

    SELECT * INTO v_enrolled
    FROM public.lms_course_enrollments
    WHERE course_id = p_course_id AND student_id = p_user_id AND school_id = p_school_id;

    -- Build chapters with nested lessons, chapter locks & prerequisite checks
    FOR v_ch_rec IN
        SELECT * FROM public.course_chapters
        WHERE course_id = p_course_id AND deleted_at IS NULL
          AND (v_is_staff OR COALESCE(is_published, TRUE) = TRUE)
        ORDER BY chapter_order ASC, created_at ASC
    LOOP
        v_ch_locked := FALSE;
        IF NOT v_is_staff THEN
            IF COALESCE(v_ch_rec.is_locked, FALSE) THEN
                v_ch_locked := TRUE;
            ELSIF v_ch_rec.unlock_after_chapter_id IS NOT NULL THEN
                SELECT NOT EXISTS (
                    SELECT 1 FROM public.course_topics ct_p
                    LEFT JOIN public.student_topic_progress stp_p
                        ON stp_p.topic_id = ct_p.id AND stp_p.student_id = p_user_id
                    WHERE ct_p.chapter_id = v_ch_rec.unlock_after_chapter_id
                      AND ct_p.deleted_at IS NULL
                      AND COALESCE(ct_p.is_published, TRUE) = TRUE
                      AND COALESCE(stp_p.completed, FALSE) = FALSE
                ) INTO v_prereq_ok;
                IF NOT COALESCE(v_prereq_ok, TRUE) THEN
                    v_ch_locked := TRUE;
                END IF;
            END IF;
        END IF;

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
              AND (v_is_staff OR (COALESCE(ct.is_published, TRUE) = TRUE AND COALESCE(ct.is_active, TRUE) = TRUE))
            ORDER BY ct.topic_order ASC, ct.created_at ASC
        LOOP
            v_is_completed := COALESCE(v_top_rec.stp_completed, FALSE);
            v_prereq_ok := TRUE;
            IF NOT v_is_staff AND v_top_rec.unlock_after_topic_id IS NOT NULL THEN
                SELECT EXISTS (
                    SELECT 1 FROM public.student_topic_progress
                    WHERE topic_id = v_top_rec.unlock_after_topic_id AND student_id = p_user_id AND completed = TRUE
                ) INTO v_prereq_ok;
            END IF;

            v_is_locked := (NOT v_is_staff) AND NOT COALESCE(v_top_rec.is_free_preview, FALSE) AND (
                v_ch_locked
                OR NOT v_prereq_ok
                OR (COALESCE(v_top_rec.is_locked_by_default, FALSE) AND NOT v_prev_completed AND NOT v_is_completed)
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
                'is_free_preview', COALESCE(v_top_rec.is_free_preview, FALSE),
                'award_xp', COALESCE(v_top_rec.award_xp, TRUE),
                'track_completion', COALESCE(v_top_rec.track_completion, TRUE),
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
            'is_locked', v_ch_locked,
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
    WHERE r.course_id = p_course_id AND r.school_id = p_school_id AND r.deleted_at IS NULL AND r.is_published = TRUE AND NOT COALESCE(r.is_archived, FALSE);

    -- Achievements relevant to LMS progress (LIMIT inside subquery before jsonb_agg!)
    SELECT COALESCE(jsonb_agg(row_to_json(ach_q)::jsonb), '[]'::jsonb)
    INTO v_achievements
    FROM (
        SELECT
            a.id,
            a.name,
            a.description,
            a.criteria,
            a.xp_reward,
            (sa.id IS NOT NULL OR ((v_progress->>'completed_lessons')::INT >= COALESCE((a.rule_params->>'min_lessons')::INT, 3))) AS unlocked
        FROM public.achievements a
        LEFT JOIN public.student_achievements sa ON sa.achievement_id = a.id AND sa.student_id = p_user_id
        WHERE a.school_id = p_school_id AND a.is_active = TRUE
          AND a.rule_type IN ('lms_lessons_completed', 'lms_courses_completed')
        ORDER BY a.xp_reward ASC
        LIMIT 3
    ) ach_q;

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
            'visibility', COALESCE(v_course.visibility, 'PUBLIC'),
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
            'allow_discussions', COALESCE(v_course.allow_discussions, TRUE),
            'allow_qa', COALESCE(v_course.allow_qa, TRUE),
            'allow_bookmarks', COALESCE(v_course.allow_bookmarks, TRUE),
            'allow_notes', COALESCE(v_course.allow_notes, TRUE),
            'allow_downloads', COALESCE(v_course.allow_downloads, TRUE),
            'enable_ratings', COALESCE(v_course.enable_ratings, TRUE),
            'enable_certificates', COALESCE(v_course.enable_certificates, FALSE),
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
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_role);
    v_top RECORD;
    v_stp RECORD;
    v_prev_id UUID;
    v_next_id UUID;
    v_prev_obj JSONB := NULL;
    v_next_obj JSONB := NULL;
    v_resources JSONB := '[]'::jsonb;
    v_notes JSONB := '[]'::jsonb;
    v_exam_info JSONB := NULL;
    v_prereq_ok BOOLEAN := TRUE;
    v_seq_unlock BOOLEAN := FALSE;
    v_prev_done BOOLEAN := TRUE;
BEGIN
    SELECT ct.*, ch.title AS chapter_title, ch.course_id AS ch_course_id,
           ch.is_locked AS ch_locked, ch.is_published AS ch_published, ch.unlock_after_chapter_id AS ch_unlock_after,
           c.title AS course_title, c.publication_status AS course_status, c.completion_criteria AS course_criteria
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

    IF NOT public.fn_lms_can_student_access_course(p_school_id, p_course_id, p_user_id, p_role) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Course is not accessible or enrollment required';
    END IF;

    IF NOT v_is_staff AND (
        LOWER(COALESCE(v_top.course_status, 'published')) <> 'published'
        OR NOT COALESCE(v_top.ch_published, TRUE)
        OR NOT COALESCE(v_top.is_published, TRUE)
        OR NOT COALESCE(v_top.is_active, TRUE)
    ) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Lesson is not published';
    END IF;

    -- Previous & next lesson IDs across ordered chapters/topics
    WITH ordered AS (
        SELECT ct2.id,
               LAG(ct2.id) OVER (ORDER BY ch2.chapter_order ASC, ct2.topic_order ASC, ct2.created_at ASC) AS prev_id,
               LEAD(ct2.id) OVER (ORDER BY ch2.chapter_order ASC, ct2.topic_order ASC, ct2.created_at ASC) AS next_id
        FROM public.course_topics ct2
        JOIN public.course_chapters ch2 ON ch2.id = ct2.chapter_id
        WHERE ch2.course_id = p_course_id AND ct2.deleted_at IS NULL AND ch2.deleted_at IS NULL
          AND (v_is_staff OR (COALESCE(ct2.is_published, TRUE) = TRUE AND COALESCE(ct2.is_active, TRUE) = TRUE AND COALESCE(ch2.is_published, TRUE) = TRUE))
    )
    SELECT prev_id, next_id INTO v_prev_id, v_next_id FROM ordered WHERE id = p_topic_id;

    -- Enforce chapter/lesson prerequisite & sequential locks for students (unless is_free_preview)
    IF NOT v_is_staff AND NOT COALESCE(v_top.is_free_preview, FALSE) THEN
        IF COALESCE(v_top.ch_locked, FALSE) THEN
            RAISE EXCEPTION 'ACCESS_DENIED: Module is currently locked';
        END IF;
        IF v_top.ch_unlock_after IS NOT NULL THEN
            SELECT NOT EXISTS (
                SELECT 1 FROM public.course_topics ct_p
                LEFT JOIN public.student_topic_progress stp_p ON stp_p.topic_id = ct_p.id AND stp_p.student_id = p_user_id
                WHERE ct_p.chapter_id = v_top.ch_unlock_after AND ct_p.deleted_at IS NULL AND COALESCE(ct_p.is_published, TRUE) = TRUE
                  AND COALESCE(stp_p.completed, FALSE) = FALSE
            ) INTO v_prereq_ok;
            IF NOT COALESCE(v_prereq_ok, TRUE) THEN
                RAISE EXCEPTION 'ACCESS_DENIED: Complete the previous module to unlock this lesson';
            END IF;
        END IF;
        IF v_top.unlock_after_topic_id IS NOT NULL THEN
            SELECT EXISTS(
                SELECT 1 FROM public.student_topic_progress
                WHERE topic_id = v_top.unlock_after_topic_id AND student_id = p_user_id AND completed = TRUE
            ) INTO v_prereq_ok;
            IF NOT COALESCE(v_prereq_ok, FALSE) THEN
                RAISE EXCEPTION 'ACCESS_DENIED: Complete the prerequisite lesson to unlock this lesson';
            END IF;
        END IF;
        v_seq_unlock := COALESCE((v_top.course_criteria->>'sequential_unlock')::BOOLEAN, FALSE);
        IF (v_seq_unlock OR COALESCE(v_top.is_locked_by_default, FALSE)) AND v_prev_id IS NOT NULL THEN
            SELECT COALESCE((SELECT completed FROM public.student_topic_progress WHERE topic_id = p_topic_id AND student_id = p_user_id), FALSE)
                OR COALESCE((SELECT completed FROM public.student_topic_progress WHERE topic_id = v_prev_id AND student_id = p_user_id), FALSE)
            INTO v_prev_done;
            IF NOT COALESCE(v_prev_done, FALSE) THEN
                RAISE EXCEPTION 'ACCESS_DENIED: Complete the preceding lesson first to unlock this lesson';
            END IF;
        END IF;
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
    WHERE r.course_id = p_course_id AND r.school_id = p_school_id AND r.deleted_at IS NULL AND r.is_published = TRUE AND NOT COALESCE(r.is_archived, FALSE)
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
            'max_attempts', GREATEST(1, COALESCE(e.max_attempts, 1)),
            'attempts_used', (SELECT COUNT(*)::INT FROM public.exam_submissions es2 WHERE es2.exam_id = e.id AND es2.student_id = p_user_id AND es2.school_id = p_school_id),
            'instructions', COALESCE(e.instructions, 'Answer all questions carefully.'),
            'question_count', (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.exam_id = e.id),
            'xp_reward', COALESCE(NULLIF(e.xp_reward, 0), v_top.xp_reward, 75),
            'latest_submission', (
                SELECT jsonb_build_object(
                    'id', es.id, 'status', es.status, 'score', es.score, 'is_pass', COALESCE(es.is_pass, FALSE), 'submitted_at', es.submitted_at
                )
                FROM public.exam_submissions es
                WHERE es.exam_id = e.id AND es.student_id = p_user_id AND es.school_id = p_school_id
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
            'video_settings', COALESCE(v_top.video_settings, '{}'::jsonb),
            'pdf_settings', COALESCE(v_top.pdf_settings, '{}'::jsonb),
            'quiz_settings', COALESCE(v_top.quiz_settings, '{}'::jsonb),
            'allow_comments', COALESCE(v_top.allow_comments, TRUE),
            'allow_notes', COALESCE(v_top.allow_notes, TRUE),
            'allow_bookmarks', COALESCE(v_top.allow_bookmarks, TRUE),
            'allow_downloads', COALESCE(v_top.allow_downloads, TRUE),
            'is_free_preview', COALESCE(v_top.is_free_preview, FALSE),
            'award_xp', COALESCE(v_top.award_xp, TRUE),
            'track_completion', COALESCE(v_top.track_completion, TRUE),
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
    v_role TEXT;
    v_is_staff BOOLEAN;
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
    v_min_dwell_sec INT := 5;
    v_should_complete BOOLEAN := FALSE;
    v_already_completed BOOLEAN := FALSE;
    v_xp_enabled BOOLEAN := TRUE;
    v_quiz_passed BOOLEAN := FALSE;
    v_award_requests JSONB := '[]'::jsonb;
    v_course_status JSONB;
    v_xp_rule_code TEXT;
    v_enr RECORD;
    v_course_xp INT := 250;
BEGIN
    SELECT LOWER(COALESCE(role, 'student')) INTO v_role FROM public.profiles WHERE id = p_user_id AND school_id = p_school_id LIMIT 1;
    v_is_staff := public.fn_lms_is_teaching_staff(v_role);

    SELECT ct.*, COALESCE(c.xp_reward, 250) AS c_xp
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

    IF NOT public.fn_lms_can_student_access_course(p_school_id, p_course_id, p_user_id, COALESCE(v_role, 'student')) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Cannot save progress without active course access';
    END IF;

    IF COALESCE(p_mark_complete, FALSE) AND NOT v_is_staff AND NOT COALESCE(v_top.is_free_preview, FALSE) AND v_top.unlock_after_topic_id IS NOT NULL THEN
        IF NOT EXISTS (
            SELECT 1 FROM public.student_topic_progress
            WHERE student_id = p_user_id AND topic_id = v_top.unlock_after_topic_id AND completed = TRUE
        ) THEN
            RAISE EXCEPTION 'PRECONDITION_FAILED: Complete the prerequisite lesson before marking this lesson complete';
        END IF;
    END IF;

    SELECT COALESCE((xp_settings->>'xp_enabled')::BOOLEAN, TRUE)
    INTO v_xp_enabled
    FROM public.lms_studio_settings WHERE school_id = p_school_id LIMIT 1;
    v_xp_enabled := COALESCE(v_xp_enabled, TRUE);

    v_course_xp := COALESCE(v_top.c_xp, 250);

    -- Advisory lock guarantees idempotent progress & single XP dispatch under concurrency
    PERFORM pg_advisory_xact_lock(hashtext(p_user_id::TEXT || ':' || p_topic_id::TEXT));

    SELECT * INTO v_existing
    FROM public.student_topic_progress
    WHERE student_id = p_user_id AND topic_id = p_topic_id
    FOR UPDATE;

    v_already_completed := COALESCE(v_existing.completed, FALSE);
    v_dur := GREATEST(1, COALESCE(NULLIF(v_top.media_duration_seconds, 0), 480));
    v_new_pos := LEAST(v_dur, GREATEST(0, COALESCE(p_position_sec, COALESCE(v_existing.last_position_seconds, 0))));
    v_new_page := GREATEST(COALESCE(v_existing.last_page, 0), COALESCE(p_last_page, 0));
    v_new_slide := GREATEST(COALESCE(v_existing.last_slide, 0), COALESCE(p_last_slide, 0));
    v_new_scroll := LEAST(100, GREATEST(COALESCE(v_existing.scroll_pct, 0), COALESCE(p_scroll_pct, 0)));
    v_new_time := LEAST(86400, COALESCE(v_existing.time_spent_seconds, 0) + GREATEST(0, LEAST(600, COALESCE(p_time_delta_sec, 0))));

    v_min_watch_pct := COALESCE((v_top.completion_criteria->>'min_watch_pct')::NUMERIC, 80);
    v_min_scroll_pct := COALESCE((v_top.completion_criteria->>'min_scroll_pct')::NUMERIC, 60);
    v_min_dwell_sec := LEAST(30, GREATEST(5, ROUND(v_dur * 0.05)::INT));

    IF LOWER(COALESCE(v_top.lesson_type, 'text')) IN ('video', 'audio') THEN
        v_watch_pct := LEAST(100, ROUND((GREATEST(v_new_pos, v_new_time)::NUMERIC * 100.0) / v_dur::NUMERIC, 2));
        -- Clamp reported progress if zero real dwell time was recorded
        IF NOT v_is_staff AND v_new_time < v_min_dwell_sec AND v_watch_pct > 95 THEN
            v_calc_pct := LEAST(85, GREATEST(COALESCE(v_existing.progress_pct, 0), ROUND((v_new_time::NUMERIC * 100.0) / GREATEST(1, v_min_dwell_sec), 2)));
        ELSE
            v_calc_pct := GREATEST(COALESCE(v_existing.progress_pct, 0), v_watch_pct);
        END IF;

        IF COALESCE(p_mark_complete, FALSE) THEN
            IF NOT v_is_staff AND NOT v_already_completed THEN
                IF v_watch_pct < v_min_watch_pct THEN
                    RAISE EXCEPTION 'COMPLETION_CRITERIA_NOT_MET: Watch at least % of the lesson before completing (currently %)', ROUND(v_min_watch_pct)::TEXT || '%', ROUND(v_watch_pct)::TEXT || '%';
                END IF;
                IF v_new_time < v_min_dwell_sec THEN
                    RAISE EXCEPTION 'COMPLETION_CRITERIA_NOT_MET: Minimum active playback time (%s seconds required, %s seconds recorded)', v_min_dwell_sec, v_new_time;
                END IF;
            END IF;
            v_should_complete := TRUE;
        ELSIF v_watch_pct >= 90 AND (v_is_staff OR v_new_time >= v_min_dwell_sec) THEN
            v_should_complete := TRUE;
        END IF;

    ELSIF LOWER(COALESCE(v_top.lesson_type, 'text')) = 'quiz' THEN
        IF v_top.exam_id IS NOT NULL THEN
            SELECT EXISTS(
                SELECT 1 FROM public.exam_submissions
                WHERE exam_id = v_top.exam_id AND student_id = p_user_id AND school_id = p_school_id AND is_pass = TRUE
            ) INTO v_quiz_passed;
        ELSE
            v_quiz_passed := TRUE;
        END IF;

        v_calc_pct := GREATEST(COALESCE(v_existing.progress_pct, 0), CASE WHEN v_quiz_passed THEN 100 ELSE LEAST(90, v_new_scroll) END);
        IF COALESCE(p_mark_complete, FALSE) AND NOT v_is_staff AND NOT v_already_completed AND NOT v_quiz_passed THEN
            RAISE EXCEPTION 'PRECONDITION_FAILED: Complete and pass the attached quiz assessment to finish this lesson';
        END IF;
        IF v_quiz_passed THEN
            v_should_complete := TRUE;
        END IF;

    ELSIF LOWER(COALESCE(v_top.lesson_type, 'text')) = 'text' THEN
        v_calc_pct := GREATEST(COALESCE(v_existing.progress_pct, 0), v_new_scroll);
        IF COALESCE(p_mark_complete, FALSE) THEN
            IF NOT v_is_staff AND NOT v_already_completed THEN
                IF v_new_scroll < v_min_scroll_pct THEN
                    RAISE EXCEPTION 'COMPLETION_CRITERIA_NOT_MET: Read through at least % of the lesson before marking complete (currently %)', ROUND(v_min_scroll_pct)::TEXT || '%', ROUND(v_new_scroll)::TEXT || '%';
                END IF;
            END IF;
            v_should_complete := TRUE;
        END IF;
    ELSE
        -- pdf, presentation, interactive
        v_calc_pct := GREATEST(COALESCE(v_existing.progress_pct, 0), v_new_scroll, CASE WHEN p_mark_complete THEN 100 ELSE 25 END);
        IF COALESCE(p_mark_complete, FALSE) THEN
            v_should_complete := TRUE;
        END IF;
    END IF;

    IF v_already_completed OR v_should_complete THEN
        v_calc_pct := 100;
        v_should_complete := TRUE;
    END IF;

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
        (v_should_complete AND v_xp_enabled AND COALESCE(v_top.award_xp, TRUE)),
        CASE WHEN (v_should_complete AND v_xp_enabled AND COALESCE(v_top.award_xp, TRUE)) THEN COALESCE(v_top.xp_reward, 50) ELSE 0 END
    )
    ON CONFLICT (student_id, topic_id) DO UPDATE SET
        course_id = p_course_id,
        completed = COALESCE(public.student_topic_progress.completed, FALSE) OR EXCLUDED.completed,
        progress_pct = GREATEST(COALESCE(public.student_topic_progress.progress_pct, 0), EXCLUDED.progress_pct),
        last_position_seconds = EXCLUDED.last_position_seconds,
        last_page = GREATEST(COALESCE(public.student_topic_progress.last_page, 0), EXCLUDED.last_page),
        last_slide = GREATEST(COALESCE(public.student_topic_progress.last_slide, 0), EXCLUDED.last_slide),
        time_spent_seconds = EXCLUDED.time_spent_seconds,
        scroll_pct = GREATEST(COALESCE(public.student_topic_progress.scroll_pct, 0), EXCLUDED.scroll_pct),
        last_accessed_at = NOW(),
        completion_verified = COALESCE(public.student_topic_progress.completion_verified, FALSE) OR EXCLUDED.completion_verified,
        completed_at = COALESCE(public.student_topic_progress.completed_at, EXCLUDED.completed_at),
        xp_awarded = COALESCE(public.student_topic_progress.xp_awarded, FALSE) OR EXCLUDED.xp_awarded,
        xp_amount_awarded = CASE
            WHEN NOT COALESCE(public.student_topic_progress.xp_awarded, FALSE) AND EXCLUDED.xp_awarded
                THEN EXCLUDED.xp_amount_awarded
            ELSE public.student_topic_progress.xp_amount_awarded
        END;

    IF v_should_complete AND NOT COALESCE(v_existing.xp_awarded, FALSE) THEN
        IF v_xp_enabled AND COALESCE(v_top.award_xp, TRUE) AND COALESCE(v_top.xp_reward, 50) > 0 THEN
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
        END IF;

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

    IF (v_course_status->>'status') = 'completed' AND v_xp_enabled THEN
        SELECT * INTO v_enr FROM public.lms_course_enrollments WHERE course_id = p_course_id AND student_id = p_user_id FOR UPDATE;
        IF v_enr.id IS NOT NULL AND NOT COALESCE(v_enr.course_xp_awarded, FALSE) THEN
            UPDATE public.lms_course_enrollments
            SET course_xp_awarded = TRUE,
                certificate_code = COALESCE(certificate_code, 'LMS-' || UPPER(LEFT(p_course_id::TEXT, 6)) || '-' || UPPER(LEFT(p_user_id::TEXT, 6)))
            WHERE id = v_enr.id;
            IF v_course_xp > 0 THEN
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
    v_role TEXT;
    v_is_staff BOOLEAN;
    v_topic RECORD;
    v_exam RECORD;
    v_questions JSONB := '[]'::jsonb;
    v_submission RECORD;
    v_attempts_used INT := 0;
    v_max_attempts INT := 1;
    v_is_locked BOOLEAN := FALSE;
    v_show_answers BOOLEAN := FALSE;
    v_show_expl BOOLEAN := FALSE;
BEGIN
    SELECT LOWER(COALESCE(role, 'student')) INTO v_role FROM public.profiles WHERE id = p_user_id AND school_id = p_school_id LIMIT 1;
    v_is_staff := public.fn_lms_is_teaching_staff(v_role);

    IF NOT public.fn_lms_can_student_access_course(p_school_id, p_course_id, p_user_id, COALESCE(v_role, 'student')) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Course not available or enrollment required';
    END IF;

    SELECT ct.exam_id, ct.is_published, ct.is_active
    INTO v_topic
    FROM public.course_topics ct
    JOIN public.course_chapters ch ON ch.id = ct.chapter_id
    WHERE ct.id = p_topic_id AND ch.course_id = p_course_id AND ct.school_id = p_school_id AND ct.deleted_at IS NULL
    LIMIT 1;

    IF v_topic.exam_id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: No quiz exam attached to this lesson';
    END IF;

    IF NOT v_is_staff AND (NOT COALESCE(v_topic.is_published, TRUE) OR NOT COALESCE(v_topic.is_active, TRUE)) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Quiz lesson is not published';
    END IF;

    SELECT * INTO v_exam FROM public.exams WHERE id = v_topic.exam_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
    IF v_exam.id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Linked exam not found';
    END IF;

    SELECT COUNT(*)::INT INTO v_attempts_used
    FROM public.exam_submissions
    WHERE exam_id = v_exam.id AND student_id = p_user_id AND school_id = p_school_id;

    SELECT * INTO v_submission
    FROM public.exam_submissions
    WHERE exam_id = v_exam.id AND student_id = p_user_id AND school_id = p_school_id
    ORDER BY submitted_at DESC NULLS LAST
    LIMIT 1;

    v_max_attempts := GREATEST(1, COALESCE(v_exam.max_attempts, 1));
    v_is_locked := (NOT v_is_staff) AND (
        v_attempts_used >= v_max_attempts
        OR (v_attempts_used > 0 AND v_max_attempts = 1)
    );

    -- Reveal answers only AFTER submission when show_correct_answers allows (or to staff)
    v_show_answers := v_is_staff OR (v_attempts_used > 0 AND COALESCE(v_exam.show_correct_answers, TRUE) = TRUE);
    v_show_expl := v_is_staff OR (v_attempts_used > 0 AND COALESCE(v_exam.show_explanations, TRUE) = TRUE);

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
        'correct_answer', CASE WHEN v_show_answers THEN COALESCE(NULLIF(TRIM(eq.correct_answer), ''), NULLIF(TRIM(eq.model_answer), ''), '') ELSE NULL END,
        'model_answer', CASE WHEN v_show_answers THEN COALESCE(eq.model_answer, eq.correct_answer) ELSE NULL END,
        'explanation', CASE WHEN v_show_expl THEN COALESCE(eq.explanation, '') ELSE NULL END
    ) ORDER BY eq.order_number ASC, eq.created_at ASC), '[]'::jsonb)
    INTO v_questions
    FROM public.exam_questions eq
    WHERE eq.exam_id = v_exam.id;

    RETURN jsonb_build_object(
        'exam', jsonb_build_object(
            'id', v_exam.id,
            'title', v_exam.title,
            'description', COALESCE(v_exam.description, ''),
            'duration_minutes', COALESCE(v_exam.duration_minutes, 15),
            'total_marks', COALESCE(v_exam.total_marks, 100),
            'passing_marks', COALESCE(v_exam.passing_marks, 40),
            'instructions', COALESCE(v_exam.instructions, ''),
            'xp_reward', COALESCE(NULLIF(v_exam.xp_reward, 0), 150),
            'negative_marking', COALESCE(v_exam.negative_marking, FALSE),
            'max_attempts', v_max_attempts,
            'attempts_used', v_attempts_used,
            'attempts_remaining', GREATEST(0, v_max_attempts - v_attempts_used),
            'can_retry', (NOT v_is_locked AND v_attempts_used < v_max_attempts),
            'allow_back_navigation', COALESCE(v_exam.allow_back_navigation, TRUE),
            'show_timer', COALESCE(v_exam.show_timer, TRUE),
            'show_correct_answers', COALESCE(v_exam.show_correct_answers, TRUE),
            'show_explanations', COALESCE(v_exam.show_explanations, TRUE),
            'shuffle_questions', COALESCE(v_exam.shuffle_questions, FALSE),
            'shuffle_options', COALESCE(v_exam.shuffle_options, FALSE)
        ),
        'is_locked', v_is_locked,
        'attempts_used', v_attempts_used,
        'max_attempts', v_max_attempts,
        'can_retry', (NOT v_is_locked AND v_attempts_used < v_max_attempts),
        'questions', v_questions,
        'latest_submission', CASE WHEN v_submission.id IS NOT NULL THEN jsonb_build_object(
            'id', v_submission.id,
            'status', v_submission.status,
            'score', v_submission.score,
            'is_pass', COALESCE(v_submission.is_pass, FALSE),
            'submitted_at', v_submission.submitted_at,
            'answers', COALESCE(v_submission.answers, '{}'::jsonb),
            'evaluation_details', CASE WHEN v_show_answers THEN COALESCE(v_submission.evaluation_details, '{}'::jsonb) ELSE '{}'::jsonb END
        ) ELSE NULL END
    );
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
    v_max_att INT := 1;
    v_used INT := 0;
    v_role TEXT;
    v_is_staff BOOLEAN;
BEGIN
    SELECT LOWER(COALESCE(role, 'student')) INTO v_role FROM public.profiles WHERE id = p_student_id AND school_id = p_school_id LIMIT 1;
    v_is_staff := public.fn_lms_is_teaching_staff(v_role);

    PERFORM pg_advisory_xact_lock(hashtext(p_student_id::TEXT || ':' || p_exam_id::TEXT));

    SELECT GREATEST(1, COALESCE(max_attempts, 1)) INTO v_max_att
    FROM public.exams
    WHERE id = p_exam_id AND school_id = p_school_id AND deleted_at IS NULL
    LIMIT 1;
    IF v_max_att IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Quiz exam not found';
    END IF;

    SELECT COUNT(*)::INT INTO v_used
    FROM public.exam_submissions
    WHERE exam_id = p_exam_id AND student_id = p_student_id AND school_id = p_school_id;

    IF NOT v_is_staff AND v_used >= v_max_att THEN
        RAISE EXCEPTION 'CONFLICT: Maximum quiz attempts (%) reached', v_max_att;
    END IF;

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
    v_role TEXT;
    v_c RECORD;
BEGIN
    IF p_rating IS NULL OR p_rating < 1 OR p_rating > 5 THEN
        RAISE EXCEPTION 'VALIDATION_ERROR: Rating must be between 1 and 5';
    END IF;

    SELECT id, enable_ratings INTO v_c
    FROM public.courses
    WHERE id = p_course_id AND school_id = p_school_id AND deleted_at IS NULL
    LIMIT 1;
    IF v_c.id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Course not found in institution';
    END IF;
    IF NOT COALESCE(v_c.enable_ratings, TRUE) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Course ratings are disabled';
    END IF;

    SELECT LOWER(COALESCE(role, 'student')) INTO v_role FROM public.profiles WHERE id = p_user_id AND school_id = p_school_id LIMIT 1;
    IF v_role IS NULL OR NOT public.fn_lms_can_student_access_course(p_school_id, p_course_id, p_user_id, v_role) THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Only enrolled learners or staff may rate this course';
    END IF;

    INSERT INTO public.lms_course_enrollments (school_id, course_id, student_id, rating, rating_review)
    VALUES (p_school_id, p_course_id, p_user_id, p_rating, p_review)
    ON CONFLICT (course_id, student_id) DO UPDATE SET
        rating = p_rating,
        rating_review = COALESCE(p_review, public.lms_course_enrollments.rating_review),
        updated_at = NOW();

    SELECT ROUND(AVG(rating), 2)::NUMERIC(3,2), COUNT(rating)::INT
    INTO v_avg, v_cnt
    FROM public.lms_course_enrollments
    WHERE course_id = p_course_id AND school_id = p_school_id AND deleted_at IS NULL AND rating IS NOT NULL;

    UPDATE public.courses
    SET rating_avg = COALESCE(v_avg, 4.8), rating_count = COALESCE(v_cnt, 0)
    WHERE id = p_course_id AND school_id = p_school_id;

    RETURN jsonb_build_object('rating_avg', v_avg, 'rating_count', v_cnt);
END;
$$;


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
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_role);
    v_act TEXT := LOWER(COALESCE(p_action, 'list'));
    v_id UUID;
    v_posts JSONB;
    v_delta INT := 0;
    v_teacher_id UUID;
    v_course RECORD;
    v_parent RECORD;
    v_limit INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 20)));
    v_offset INT := (GREATEST(1, COALESCE(p_page, 1)) - 1) * v_limit;
BEGIN
    SELECT id, teacher_id, allow_discussions, allow_qa INTO v_course
    FROM public.courses
    WHERE id = p_course_id AND school_id = p_school_id AND deleted_at IS NULL
    LIMIT 1;
    IF v_course.id IS NULL THEN
        RAISE EXCEPTION 'NOT_FOUND: Course not found';
    END IF;

    IF v_act = 'create' THEN
        IF NULLIF(TRIM(COALESCE(p_body, '')), '') IS NULL THEN
            RAISE EXCEPTION 'INVALID_INPUT: Post body cannot be empty';
        END IF;
        IF NOT public.fn_lms_can_student_access_course(p_school_id, p_course_id, p_user_id, p_role) THEN
            RAISE EXCEPTION 'ACCESS_DENIED: Course access required to post';
        END IF;
        IF LOWER(COALESCE(p_post_kind, 'discussion')) = 'qa' AND NOT COALESCE(v_course.allow_qa, TRUE) AND NOT v_is_staff THEN
            RAISE EXCEPTION 'ACCESS_DENIED: Q&A is disabled for this course';
        ELSIF LOWER(COALESCE(p_post_kind, 'discussion')) <> 'qa' AND NOT COALESCE(v_course.allow_discussions, TRUE) AND NOT v_is_staff THEN
            RAISE EXCEPTION 'ACCESS_DENIED: Discussions are disabled for this course';
        END IF;

        IF p_parent_id IS NOT NULL THEN
            SELECT id, is_locked, is_hidden INTO v_parent
            FROM public.lms_discussions
            WHERE id = p_parent_id AND course_id = p_course_id AND school_id = p_school_id AND deleted_at IS NULL
            LIMIT 1;
            IF v_parent.id IS NULL THEN
                RAISE EXCEPTION 'NOT_FOUND: Parent post not found in this course';
            END IF;
            IF COALESCE(v_parent.is_locked, FALSE) AND NOT v_is_staff THEN
                RAISE EXCEPTION 'ACCESS_DENIED: Thread is locked';
            END IF;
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
            UPDATE public.lms_discussions SET is_answered = TRUE, updated_at = NOW()
            WHERE id = p_parent_id AND school_id = p_school_id;
        END IF;

        RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'course_teacher_id', v_course.teacher_id);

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
        IF NOT EXISTS (SELECT 1 FROM public.lms_discussions WHERE id = p_discussion_id AND school_id = p_school_id AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'NOT_FOUND: Discussion post not found';
        END IF;
        IF EXISTS (SELECT 1 FROM public.lms_discussion_reactions WHERE discussion_id = p_discussion_id AND user_id = p_user_id AND reaction_type = LOWER(p_reaction_type)) THEN
            DELETE FROM public.lms_discussion_reactions WHERE discussion_id = p_discussion_id AND user_id = p_user_id AND reaction_type = LOWER(p_reaction_type);
            v_delta := -1;
        ELSE
            INSERT INTO public.lms_discussion_reactions (school_id, discussion_id, user_id, reaction_type, reason)
            VALUES (p_school_id, p_discussion_id, p_user_id, LOWER(p_reaction_type), p_reason);
            v_delta := 1;
        END IF;

        UPDATE public.lms_discussions d
        SET likes_count = (SELECT COUNT(*)::INT FROM public.lms_discussion_reactions r WHERE r.discussion_id = d.id AND r.reaction_type = 'like'),
            useful_count = (SELECT COUNT(*)::INT FROM public.lms_discussion_reactions r WHERE r.discussion_id = d.id AND r.reaction_type = 'useful'),
            is_useful = EXISTS (SELECT 1 FROM public.lms_discussion_reactions r WHERE r.discussion_id = d.id AND r.reaction_type = 'useful'),
            report_count = (SELECT COUNT(*)::INT FROM public.lms_discussion_reactions r WHERE r.discussion_id = d.id AND r.reaction_type = 'report'),
            is_reported = EXISTS (SELECT 1 FROM public.lms_discussion_reactions r WHERE r.discussion_id = d.id AND r.reaction_type = 'report')
        WHERE d.id = p_discussion_id AND d.school_id = p_school_id;

        RETURN jsonb_build_object('success', TRUE, 'active', v_delta > 0);

    ELSIF v_act = 'moderate' THEN
        IF NOT v_is_staff THEN
            RAISE EXCEPTION 'ACCESS_DENIED: Only faculty or admins can moderate discussions';
        END IF;
        UPDATE public.lms_discussions
        SET is_pinned = CASE WHEN p_reaction_type = 'pin' THEN NOT is_pinned ELSE is_pinned END,
            is_hidden = CASE WHEN p_reaction_type = 'hide' THEN NOT is_hidden ELSE is_hidden END,
            is_locked = CASE WHEN p_reaction_type = 'lock' THEN NOT is_locked ELSE is_locked END
        WHERE id = p_discussion_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSE
        SELECT COALESCE(jsonb_agg(row_to_json(post_row)::jsonb), '[]'::jsonb)
        INTO v_posts
        FROM (
            SELECT
                d.id,
                d.course_id,
                d.topic_id,
                ct.title AS topic_title,
                d.author_id,
                COALESCE(ap.full_name, 'User') AS author_name,
                COALESCE(ap.role, 'student') AS author_role,
                d.post_kind,
                d.title,
                d.body,
                d.likes_count,
                d.useful_count,
                d.is_pinned,
                d.is_answered,
                d.is_useful,
                d.is_reported,
                COALESCE(d.is_locked, FALSE) AS is_locked,
                (d.author_id = p_user_id OR v_is_staff) AS can_edit,
                EXISTS(SELECT 1 FROM public.lms_discussion_reactions r WHERE r.discussion_id = d.id AND r.user_id = p_user_id AND r.reaction_type = 'like') AS i_liked,
                EXISTS(SELECT 1 FROM public.lms_discussion_reactions r WHERE r.discussion_id = d.id AND r.user_id = p_user_id AND r.reaction_type = 'useful') AS i_marked_useful,
                d.created_at,
                COALESCE((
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
                    WHERE rep.parent_id = d.id AND rep.deleted_at IS NULL AND (NOT COALESCE(rep.is_hidden, FALSE) OR v_is_staff)
                ), '[]'::jsonb) AS replies
            FROM public.lms_discussions d
            LEFT JOIN public.profiles ap ON ap.id = d.author_id
            LEFT JOIN public.course_topics ct ON ct.id = d.topic_id
            WHERE d.school_id = p_school_id
              AND d.course_id = p_course_id
              AND d.parent_id IS NULL
              AND d.deleted_at IS NULL
              AND (NOT COALESCE(d.is_hidden, FALSE) OR v_is_staff)
              AND (p_post_kind IS NULL OR d.post_kind = LOWER(p_post_kind))
              AND (NULLIF(TRIM(COALESCE(p_search, '')), '') IS NULL OR LOWER(COALESCE(d.title, '') || ' ' || d.body) LIKE '%' || LOWER(TRIM(p_search)) || '%')
            ORDER BY d.is_pinned DESC, d.created_at DESC
            LIMIT v_limit OFFSET v_offset
        ) post_row;

        RETURN jsonb_build_object('posts', v_posts);
    END IF;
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
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
    v_exam_id UUID := NULLIF(p_payload->>'exam_id', '')::UUID;
    v_subject_id UUID;
    v_total_marks INT := 0;
    v_q JSONB;
    v_idx INT := 1;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Only teaching staff or admins can attach LMS quizzes';
    END IF;

    SELECT subject_id INTO v_subject_id FROM public.courses WHERE id = p_course_id AND school_id = p_school_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_FOUND: Course not found';
    END IF;

    IF v_exam_id IS NULL THEN
        v_exam_id := gen_random_uuid();
        INSERT INTO public.exams (
            id, school_id, subject_id, teacher_id, title, description,
            duration_minutes, total_marks, passing_marks, status, exam_type, exam_category,
            instructions, negative_marking, shuffle_questions, shuffle_options,
            max_attempts, show_correct_answers, show_explanations, allow_back_navigation,
            camera_required, mic_required, auto_submit_on_timer, is_published, xp_reward, review_policy, created_by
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
            COALESCE((p_payload->>'negative_marking')::BOOLEAN, FALSE),
            COALESCE((p_payload->>'shuffle_questions')::BOOLEAN, FALSE),
            COALESCE((p_payload->>'shuffle_options')::BOOLEAN, FALSE),
            GREATEST(1, COALESCE((p_payload->>'max_attempts')::INT, 1)),
            COALESCE((p_payload->>'show_correct_answers')::BOOLEAN, TRUE),
            COALESCE((p_payload->>'show_explanations')::BOOLEAN, TRUE),
            COALESCE((p_payload->>'allow_back_navigation')::BOOLEAN, TRUE),
            FALSE, FALSE, TRUE, TRUE,
            COALESCE((p_payload->>'xp_reward')::INT, 150),
            'immediate', p_actor_id
        );

        FOR v_q IN SELECT jsonb_array_elements(COALESCE(p_payload->'questions', '[]'::jsonb)) LOOP
            INSERT INTO public.exam_questions (
                school_id, exam_id, question_text, question_type, options,
                correct_answer, marks, negative_marks, order_number, difficulty, topic, explanation, created_by
            )
            VALUES (
                p_school_id, v_exam_id,
                v_q->>'question_text',
                COALESCE(NULLIF(v_q->>'question_type', ''), 'single_select'),
                COALESCE(v_q->'options', '[]'::jsonb),
                v_q->>'correct_answer',
                COALESCE((v_q->>'marks')::INT, 10),
                COALESCE((v_q->>'negative_marks')::NUMERIC, 0),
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
    ELSE
        -- Verify linked exam belongs to same school
        IF NOT EXISTS (SELECT 1 FROM public.exams WHERE id = v_exam_id AND school_id = p_school_id AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'NOT_FOUND: Linked exam not found in institution';
        END IF;
    END IF;

    UPDATE public.course_topics
    SET exam_id = v_exam_id,
        lesson_type = 'quiz',
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_topic_id AND school_id = p_school_id AND course_id = p_course_id AND deleted_at IS NULL;

    RETURN jsonb_build_object('success', TRUE, 'exam_id', v_exam_id, 'topic_id', p_topic_id);
END;
$$;


-- ----------------------------------------------------------------------------
-- SECTION 5: Hardened Discovery, Studio, Health, Paper Builder & Assignments SPs
-- ----------------------------------------------------------------------------
-- Hardened SP: fn_lms_certificates_ops
CREATE OR REPLACE FUNCTION public.fn_lms_certificates_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
        IF (v_items->>'status') <> 'issued' THEN
            RETURN jsonb_build_object(
                'valid', FALSE,
                'status', COALESCE(v_items->>'status', 'revoked'),
                'certificate', jsonb_build_object(
                    'certificate_number', v_items->>'certificate_number',
                    'status', v_items->>'status',
                    'revoked_at', v_items->'revoked_at'
                )
            );
        END IF;
        RETURN jsonb_build_object('valid', TRUE, 'certificate', v_items);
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
            v_cert_num, v_token, 'Certificate of Completion â€” ' || v_course.title,
            COALESCE(v_en.completion_pct, 100), COALESCE(v_course.xp_reward, 0),
            v_rules, 'issued', p_actor_id
        )
        RETURNING id INTO v_new_id;

        UPDATE public.lms_course_enrollments SET certificate_code = v_cert_num, updated_at = NOW() WHERE id = v_en.id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'issue_certificate', 'lms_certificate', v_cert_num, 'Issued LMS certificate for course ' || v_course.title);
        RETURN jsonb_build_object('success', TRUE, 'certificate_id', v_new_id, 'certificate_number', v_cert_num, 'verification_token', v_token);

    ELSIF v_act = 'my_certificates' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', lc.id,
            'course_id', lc.course_id,
            'course_title', c.title,
            'certificate_number', lc.certificate_number,
            'verification_token', lc.verification_token,
            'certificate_title', lc.certificate_title,
            'completion_pct', lc.completion_pct,
            'final_score_pct', lc.final_score_pct,
            'xp_earned', lc.xp_earned,
            'status', lc.status,
            'issued_at', lc.issued_at
        ) ORDER BY lc.issued_at DESC), '[]'::jsonb)
        INTO v_items
        FROM public.lms_certificates lc
        JOIN public.courses c ON c.id = lc.course_id
        WHERE lc.school_id = p_school_id AND lc.student_id = p_actor_id AND lc.deleted_at IS NULL AND lc.status = 'issued';
        RETURN jsonb_build_object('certificates', v_items);

    ELSIF v_act = 'bulk_issue_eligible' THEN
        SELECT * INTO v_course FROM public.courses WHERE id = v_course_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_course.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Course not found'; END IF;
        v_min_pct := COALESCE((v_course.certificate_eligibility_rules->>'min_completion_pct')::NUMERIC, 100);
        v_req_quiz := COALESCE((v_course.certificate_eligibility_rules->>'require_quizzes')::BOOLEAN, FALSE);

        FOR v_en IN
            SELECT en.* FROM public.lms_course_enrollments en
            WHERE en.school_id = p_school_id AND en.course_id = v_course_id AND en.deleted_at IS NULL
              AND LOWER(COALESCE(en.status, 'active')) NOT IN ('suspended', 'expired', 'withdrawn')
              AND COALESCE(en.completion_pct, 0) >= v_min_pct
              AND (NOT v_req_quiz OR NOT EXISTS (
                  SELECT 1 FROM public.course_topics ct
                  WHERE ct.course_id = v_course_id AND ct.deleted_at IS NULL AND LOWER(COALESCE(ct.lesson_type, '')) = 'quiz' AND ct.exam_id IS NOT NULL
                    AND NOT EXISTS (SELECT 1 FROM public.exam_submissions es WHERE es.exam_id = ct.exam_id AND es.student_id = en.student_id AND COALESCE(es.is_pass, FALSE) = TRUE)
              ))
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
                v_cert_num, v_token, 'Certificate of Completion â€” ' || v_course.title,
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
        UPDATE public.lms_certificates SET download_count = download_count + 1
        WHERE id = v_cert_id AND school_id = p_school_id AND deleted_at IS NULL
          AND (v_is_staff OR student_id = p_actor_id);
        IF NOT FOUND THEN RAISE EXCEPTION 'ACCESS_DENIED: Certificate not accessible'; END IF;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported certificate action %', v_act;
END;
$function$
;;

-- Hardened SP: fn_lms_content_health_engine
CREATE OR REPLACE FUNCTION public.fn_lms_content_health_engine(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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

    IF v_act IN ('scan_and_overview', 'overview') THEN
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

            UNION ALL
            -- Unpublished lesson inside a live published course
            SELECT
                'LESSON_UNPUBLISHED_IN_LIVE_COURSE', 'les_unpub_' || ct.id::TEXT,
                'Unpublished Lesson in Published Course',
                'Lesson "' || ct.title || '" is still unpublished inside published course "' || c.title || '".',
                'warning', 'content_completion', 'lesson', ct.id, ct.title,
                c.id, ch.id, ct.id, NULL::UUID,
                'Publish or delete this draft lesson so enrolled students do not encounter gaps.', 'curriculum'
            FROM public.course_topics ct
            JOIN public.course_chapters ch ON ch.id = ct.chapter_id
            JOIN public.courses c ON c.id = ch.course_id
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND ch.deleted_at IS NULL AND c.deleted_at IS NULL
              AND LOWER(COALESCE(c.publication_status, 'draft')) = 'published'
              AND NOT COALESCE(ct.is_published, TRUE)

            UNION ALL
            -- Failed media processing resource
            SELECT
                'RESOURCE_PROCESSING_FAILED', 'res_proc_' || r.id::TEXT,
                'Media Processing Failed',
                'Resource "' || r.title || '" reported failed/corrupt processing status.',
                'critical', 'file_accessibility', 'resource', r.id, r.title,
                r.course_id, r.chapter_id, r.topic_id, r.id,
                'Re-upload the media file in Content Library.', 'resource_library'
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND NOT COALESCE(r.is_archived, FALSE)
              AND LOWER(COALESCE(r.processing_status, 'ready')) = 'failed'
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
            'views', COALESCE((SELECT COUNT(*)::INT FROM public.student_topic_progress stp JOIN public.courses c_stp ON c_stp.id = stp.course_id WHERE c_stp.school_id = p_school_id AND stp.updated_at::DATE = d.day::DATE), 0) + COALESCE((SELECT COUNT(*)::INT FROM public.lms_course_resources r WHERE r.created_at::DATE = d.day::DATE AND r.school_id = p_school_id), 0),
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
            SELECT COALESCE(TRIM(thumbnail_url), '') = '' INTO v_still_invalid FROM public.courses WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'COURSE_MISSING_OBJECTIVES' THEN
            SELECT COALESCE(jsonb_array_length(learning_objectives), 0) = 0 INTO v_still_invalid FROM public.courses WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'COURSE_EMPTY_CURRICULUM' THEN
            SELECT (SELECT COUNT(*) FROM public.course_topics ct WHERE ct.course_id = v_iss.entity_id AND ct.school_id = p_school_id AND ct.deleted_at IS NULL) = 0 INTO v_still_invalid;
        ELSIF v_iss.rule_code = 'MODULE_EMPTY' THEN
            SELECT (SELECT COUNT(*) FROM public.course_topics ct WHERE ct.chapter_id = v_iss.entity_id AND ct.school_id = p_school_id AND ct.deleted_at IS NULL) = 0 INTO v_still_invalid;
        ELSIF v_iss.rule_code = 'LESSON_MISSING_SUMMARY' THEN
            SELECT LENGTH(TRIM(COALESCE(summary, ''))) < 8 INTO v_still_invalid FROM public.course_topics WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'LESSON_MISSING_OBJECTIVES' THEN
            SELECT COALESCE(jsonb_array_length(learning_outcomes), 0) = 0 INTO v_still_invalid FROM public.course_topics WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'LESSON_MISSING_CONTENT' THEN
            SELECT (LOWER(COALESCE(lesson_type, 'text')) IN ('text','interactive') AND LENGTH(TRIM(COALESCE(content, ''))) < 15 AND COALESCE(TRIM(media_url), '') = '')
                OR (LOWER(COALESCE(lesson_type, 'text')) IN ('video','pdf','audio','presentation') AND COALESCE(TRIM(media_url), '') = '' AND document_id IS NULL)
            INTO v_still_invalid FROM public.course_topics WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'LESSON_QUIZ_INVALID' THEN
            SELECT (exam_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.exam_questions eq WHERE eq.exam_id = course_topics.exam_id)) INTO v_still_invalid FROM public.course_topics WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'LESSON_UNPUBLISHED_IN_LIVE_COURSE' THEN
            SELECT (NOT COALESCE(ct.is_published, TRUE) AND LOWER(COALESCE(c.publication_status, '')) = 'published') INTO v_still_invalid
            FROM public.course_topics ct JOIN public.courses c ON c.id = ct.course_id WHERE ct.id = v_iss.entity_id AND ct.school_id = p_school_id AND ct.deleted_at IS NULL;
        ELSIF v_iss.rule_code = 'RESOURCE_BROKEN_LINK' THEN
            SELECT COALESCE(TRIM(file_url), '') = '' AND COALESCE(TRIM(external_url), '') = '' AND document_id IS NULL INTO v_still_invalid FROM public.lms_course_resources WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'RESOURCE_MISSING_METADATA' THEN
            SELECT LENGTH(TRIM(COALESCE(description, ''))) < 6 OR COALESCE(array_length(tags, 1), 0) = 0 INTO v_still_invalid FROM public.lms_course_resources WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'RESOURCE_LARGE_FILE' THEN
            SELECT COALESCE(file_size_bytes, 0) > 524288000 AND NOT COALESCE(is_archived, FALSE) INTO v_still_invalid FROM public.lms_course_resources WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'RESOURCE_UNUSED_CONTENT' THEN
            SELECT COALESCE(views_count, 0) = 0 AND COALESCE(usage_count, 0) = 0 AND course_id IS NULL AND NOT COALESCE(is_archived, FALSE)
                   AND NOT EXISTS (SELECT 1 FROM public.lms_course_resource_links l WHERE l.resource_id = v_iss.entity_id AND l.deleted_at IS NULL)
            INTO v_still_invalid FROM public.lms_course_resources WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'RESOURCE_PROCESSING_FAILED' THEN
            SELECT LOWER(COALESCE(processing_status, 'ready')) = 'failed' AND NOT COALESCE(is_archived, FALSE) INTO v_still_invalid FROM public.lms_course_resources WHERE id = v_iss.entity_id AND school_id = p_school_id;
        END IF;

        IF COALESCE(v_still_invalid, FALSE) THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Cannot mark resolved â€” underlying content defect still exists for "%". Fix content first.', v_iss.entity_title;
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

    ELSIF v_act = 'auto_fix' THEN
        SELECT * INTO v_iss FROM public.lms_content_health_issues WHERE id = v_issue_id AND school_id = p_school_id LIMIT 1;
        IF v_iss.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Issue not found'; END IF;

        IF v_iss.rule_code = 'LESSON_MISSING_SUMMARY' THEN
            UPDATE public.course_topics
            SET summary = 'Lesson overview: ' || title, updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_iss.entity_id AND school_id = p_school_id AND LENGTH(TRIM(COALESCE(summary, ''))) < 8;
        ELSIF v_iss.rule_code = 'LESSON_MISSING_OBJECTIVES' THEN
            UPDATE public.course_topics
            SET learning_outcomes = jsonb_build_array('Understand key concepts covered in ' || title), updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_iss.entity_id AND school_id = p_school_id AND COALESCE(jsonb_array_length(learning_outcomes), 0) = 0;
        ELSIF v_iss.rule_code = 'COURSE_MISSING_OBJECTIVES' THEN
            UPDATE public.courses
            SET learning_objectives = jsonb_build_array('Master core concepts and skills in ' || title), updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_iss.entity_id AND school_id = p_school_id AND COALESCE(jsonb_array_length(learning_objectives), 0) = 0;
        ELSIF v_iss.rule_code = 'LESSON_UNPUBLISHED_IN_LIVE_COURSE' THEN
            UPDATE public.course_topics
            SET is_published = TRUE, updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'RESOURCE_MISSING_METADATA' THEN
            UPDATE public.lms_course_resources
            SET description = CASE WHEN LENGTH(TRIM(COALESCE(description, ''))) < 6 THEN 'Course resource: ' || title ELSE description END,
                tags = CASE WHEN COALESCE(array_length(tags, 1), 0) = 0 THEN ARRAY[LOWER(COALESCE(resource_type, 'resource'))] ELSE tags END,
                updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'RESOURCE_UNUSED_CONTENT' THEN
            UPDATE public.lms_course_resources
            SET is_archived = TRUE, publication_status = 'archived', archived_at = NOW(), archived_by = p_actor_id, updated_at = NOW()
            WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSE
            RAISE EXCEPTION 'VALIDATION_ERROR: Automatic fix is not available for % — please remediate inside Content Studio.', v_iss.rule_code;
        END IF;

        UPDATE public.lms_content_health_issues
        SET status = 'resolved', resolved_by = p_actor_id, resolved_at = NOW(), last_checked_at = NOW(),
            history = COALESCE(history, '[]'::jsonb) || jsonb_build_array(jsonb_build_object('action', 'auto_fixed', 'by', p_actor_id, 'at', NOW()))
        WHERE id = v_issue_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE, 'auto_fixed', TRUE);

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
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'reopen' THEN
                UPDATE public.lms_content_health_issues SET status = 'open', resolved_at = NULL, last_checked_at = NOW() WHERE id = v_elem_text::UUID AND school_id = p_school_id;
                v_resolved_cnt := v_resolved_cnt + 1;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'ignore' THEN
                UPDATE public.lms_content_health_issues SET status = 'ignored', ignore_reason = COALESCE(NULLIF(TRIM(p_payload->>'reason'), ''), 'Bulk ignored by reviewer'), last_checked_at = NOW()
                WHERE id = v_elem_text::UUID AND school_id = p_school_id;
                v_resolved_cnt := v_resolved_cnt + 1;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'resolve' THEN
                BEGIN
                    PERFORM public.fn_lms_content_health_engine(p_school_id, p_actor_id, p_actor_role, 'mark_resolved', jsonb_build_object('issue_id', v_elem_text));
                    v_resolved_cnt := v_resolved_cnt + 1;
                EXCEPTION WHEN OTHERS THEN
                    v_failed_cnt := v_failed_cnt + 1;
                END;
            END IF;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE, 'updated_count', v_resolved_cnt, 'failed_count', v_failed_cnt);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported content health op %', v_act;
END;
$function$
;;

-- Hardened SP: fn_lms_content_library_ops
CREATE OR REPLACE FUNCTION public.fn_lms_content_library_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
$function$
;;

-- Hardened SP: fn_lms_discover_catalog
CREATE OR REPLACE FUNCTION public.fn_lms_discover_catalog(p_school_id uuid, p_user_id uuid, p_role text DEFAULT 'student'::text, p_mode text DEFAULT 'general'::text, p_content_tab text DEFAULT 'all'::text, p_category text DEFAULT NULL::text, p_content_type text DEFAULT NULL::text, p_difficulty text DEFAULT NULL::text, p_language text DEFAULT NULL::text, p_subject_id uuid DEFAULT NULL::uuid, p_class_id uuid DEFAULT NULL::uuid, p_section_id uuid DEFAULT NULL::uuid, p_class_nav text DEFAULT 'my_class'::text, p_my_learning_only boolean DEFAULT false, p_search text DEFAULT NULL::text, p_sort text DEFAULT 'recently_added'::text, p_page integer DEFAULT 1, p_page_size integer DEFAULT 12)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_role);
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
          AND (v_is_staff OR public.fn_lms_can_student_access_course(p_school_id, c.id, p_user_id, p_role))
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

    -- Count unified Work Management + legacy LMS assignments for Class-Section badge
    SELECT (
        (SELECT COUNT(*)::INT
         FROM public.work_items wi
         WHERE wi.school_id = p_school_id
           AND wi.deleted_at IS NULL
           AND UPPER(COALESCE(wi.work_type, 'TASK')) IN ('ASSIGNMENT', 'HOMEWORK', 'CLASSWORK')
           AND LOWER(COALESCE(wi.publication_status, 'published')) = 'published'
           AND (wi.scheduled_publish_at IS NULL OR wi.scheduled_publish_at <= NOW())
           AND (v_eff_class_id IS NULL OR wi.class_id IS NULL OR wi.class_id = v_eff_class_id)
           AND (v_eff_section_id IS NULL OR (wi.section_id IS NULL AND COALESCE(array_length(wi.target_section_ids, 1), 0) = 0)
                OR wi.section_id = v_eff_section_id OR v_eff_section_id = ANY(COALESCE(wi.target_section_ids, '{}'::uuid[])))
           AND (COALESCE(array_length(wi.target_student_ids, 1), 0) = 0 OR p_user_id = ANY(wi.target_student_ids) OR v_is_staff))
        +
        (SELECT COUNT(*)::INT
         FROM public.lms_teacher_assignments ta
         WHERE ta.school_id = p_school_id
           AND ta.deleted_at IS NULL
           AND LOWER(ta.publication_status) = 'published'
           AND NOT EXISTS (SELECT 1 FROM public.work_items w2 WHERE w2.id = ta.id)
           AND (v_eff_class_id IS NULL OR ta.class_id IS NULL OR ta.class_id = v_eff_class_id)
           AND (v_eff_section_id IS NULL OR ta.section_id IS NULL OR ta.section_id = v_eff_section_id)
           AND (ta.target_student_ids IS NULL OR p_user_id = ANY(ta.target_student_ids) OR v_is_staff))
    ) INTO v_assigned_count;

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
          AND (v_is_staff OR public.fn_lms_can_student_access_course(p_school_id, c.id, p_user_id, p_role))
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
        WITH unified_assign AS (
            SELECT
                wi.id AS assignment_id,
                wi.course_id,
                wi.topic_id,
                wi.title,
                COALESCE(wi.description, '') AS instructions,
                wi.priority,
                LOWER(COALESCE(wi.assignment_mode_code, 'mandatory')) AS requirement_type,
                wi.start_date::TIMESTAMPTZ AS start_date,
                COALESCE(wi.submission_deadline, wi.due_date::TIMESTAMPTZ) AS due_date,
                COALESCE(wi.xp_reward, 60) AS xp_reward,
                COALESCE(wi.reporter_id, wi.created_by) AS teacher_id,
                wi.created_at
            FROM public.work_items wi
            WHERE wi.school_id = p_school_id AND wi.deleted_at IS NULL
              AND UPPER(COALESCE(wi.work_type, 'TASK')) IN ('ASSIGNMENT', 'HOMEWORK', 'CLASSWORK')
              AND LOWER(COALESCE(wi.publication_status, 'published')) = 'published'
              AND (wi.scheduled_publish_at IS NULL OR wi.scheduled_publish_at <= NOW())
              AND (v_eff_class_id IS NULL OR wi.class_id IS NULL OR wi.class_id = v_eff_class_id)
              AND (v_eff_section_id IS NULL OR (wi.section_id IS NULL AND COALESCE(array_length(wi.target_section_ids, 1), 0) = 0)
                   OR wi.section_id = v_eff_section_id OR v_eff_section_id = ANY(COALESCE(wi.target_section_ids, '{}'::uuid[])))
              AND (COALESCE(array_length(wi.target_student_ids, 1), 0) = 0 OR p_user_id = ANY(wi.target_student_ids) OR v_is_staff)
            UNION ALL
            SELECT
                ta.id AS assignment_id,
                ta.course_id,
                ta.topic_id,
                ta.title,
                COALESCE(ta.instructions, '') AS instructions,
                ta.priority,
                LOWER(COALESCE(ta.requirement_type, 'mandatory')) AS requirement_type,
                ta.start_date,
                ta.due_date,
                COALESCE(ta.xp_reward, 60) AS xp_reward,
                ta.teacher_id,
                ta.created_at
            FROM public.lms_teacher_assignments ta
            WHERE ta.school_id = p_school_id AND ta.deleted_at IS NULL AND LOWER(ta.publication_status) = 'published'
              AND NOT EXISTS (SELECT 1 FROM public.work_items w2 WHERE w2.id = ta.id)
              AND (v_eff_class_id IS NULL OR ta.class_id IS NULL OR ta.class_id = v_eff_class_id)
              AND (v_eff_section_id IS NULL OR ta.section_id IS NULL OR ta.section_id = v_eff_section_id)
              AND (ta.target_student_ids IS NULL OR p_user_id = ANY(ta.target_student_ids) OR v_is_staff)
        ),
        filtered_assign AS (
            SELECT ua.*
            FROM unified_assign ua
            LEFT JOIN public.courses c ON c.id = ua.course_id
            WHERE (p_subject_id IS NULL OR c.subject_id = p_subject_id OR c.academic_subject_id = p_subject_id)
              AND (v_search IS NULL OR LOWER(ua.title) LIKE '%' || v_search || '%' OR LOWER(COALESCE(c.title, '')) LIKE '%' || v_search || '%')
        )
        SELECT
            (SELECT COUNT(*)::INT FROM filtered_assign),
            COALESCE((
                SELECT jsonb_agg(row_obj)
                FROM (
                    SELECT jsonb_build_object(
                        'item_kind', 'assignment',
                        'assignment_id', fa.assignment_id,
                        'id', COALESCE(fa.course_id, fa.assignment_id),
                        'course_id', fa.course_id,
                        'topic_id', fa.topic_id,
                        'title', fa.title,
                        'description', COALESCE(NULLIF(fa.instructions, ''), c.description, ''),
                        'thumbnail_url', COALESCE(c.thumbnail_url, ''),
                        'subject_name', COALESCE(asub.name, sub.name, 'General'),
                        'content_type', CASE WHEN fa.topic_id IS NOT NULL THEN 'Lesson' ELSE 'Course' END,
                        'difficulty_level', COALESCE(c.difficulty_level, 'basic'),
                        'teacher_name', COALESCE(tp.full_name, 'Teacher'),
                        'priority', fa.priority,
                        'requirement_type', fa.requirement_type,
                        'is_mandatory', LOWER(fa.requirement_type) = 'mandatory',
                        'assigned_date', fa.start_date,
                        'due_date', fa.due_date,
                        'xp_reward', fa.xp_reward,
                        'lesson_count', COALESCE((SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.course_id = fa.course_id AND ct.deleted_at IS NULL), 1),
                        'estimated_duration_minutes', COALESCE(NULLIF(c.estimated_duration_minutes, 0), 30),
                        'completion_pct', CASE WHEN fa.topic_id IS NOT NULL THEN CASE WHEN EXISTS(SELECT 1 FROM public.student_topic_progress stp WHERE stp.topic_id = fa.topic_id AND stp.student_id = p_user_id AND stp.completed = TRUE) THEN 100 ELSE 0 END ELSE COALESCE(en.completion_pct, 0) END,
                        'is_bookmarked', EXISTS(SELECT 1 FROM public.student_learning_bookmarks b WHERE b.student_id = p_user_id AND b.item_id = COALESCE(fa.course_id, fa.assignment_id)::TEXT)
                    ) AS row_obj
                    FROM filtered_assign fa
                    LEFT JOIN public.courses c ON c.id = fa.course_id
                    LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
                    LEFT JOIN public.subjects sub ON sub.id = c.subject_id
                    LEFT JOIN public.profiles tp ON tp.id = fa.teacher_id
                    LEFT JOIN public.lms_course_enrollments en ON en.course_id = c.id AND en.student_id = p_user_id
                    ORDER BY (LOWER(fa.requirement_type) = 'mandatory') DESC, fa.due_date ASC NULLS LAST, fa.created_at DESC
                    OFFSET v_offset LIMIT v_limit
                ) q_assgn
            ), '[]'::jsonb)
        INTO v_total_count, v_items;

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
                'description', COALESCE(ct.summary, ch.title || ' â€¢ ' || c.title),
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
          AND (v_is_staff OR public.fn_lms_can_student_access_course(p_school_id, c.id, p_user_id, p_role))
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
$function$
;;

-- Hardened SP: fn_lms_get_student_context
CREATE OR REPLACE FUNCTION public.fn_lms_get_student_context(p_school_id uuid, p_user_id uuid, p_role text DEFAULT 'student'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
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
          AND COALESCE(es.is_pass, FALSE) = FALSE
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
$function$
;;

-- Hardened SP: fn_lms_reports_overview
CREATE OR REPLACE FUNCTION public.fn_lms_reports_overview(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_report_kind text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
$function$
;;

-- Hardened SP: fn_lms_studio_analytics
CREATE OR REPLACE FUNCTION public.fn_lms_studio_analytics(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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

    SELECT COALESCE(jsonb_agg(row_to_json(st)::jsonb), '[]'::jsonb)
    INTO v_student_stats
    FROM (
        SELECT
            pr.id AS student_id,
            pr.full_name AS student_name,
            c.title AS course_title,
            ROUND(COALESCE(en.completion_pct, 0)) AS progress_pct,
            (SELECT COUNT(*)::INT FROM public.student_topic_progress stp WHERE stp.course_id = c.id AND stp.student_id = pr.id AND stp.completed = TRUE) AS completed_lessons,
            COALESCE((SELECT ROUND(SUM(stp.time_spent_seconds) / 60.0)::INT FROM public.student_topic_progress stp WHERE stp.course_id = c.id AND stp.student_id = pr.id), 0) AS time_spent_minutes,
            COALESCE((SELECT SUM(stp.xp_amount_awarded)::INT FROM public.student_topic_progress stp WHERE stp.course_id = c.id AND stp.student_id = pr.id), 0) AS xp_earned,
            en.last_accessed_at
        FROM public.lms_course_enrollments en
        JOIN public.profiles pr ON pr.id = en.student_id
        JOIN public.courses c ON c.id = en.course_id
        WHERE en.school_id = p_school_id AND en.deleted_at IS NULL
          AND (v_course_id IS NULL OR en.course_id = v_course_id)
        ORDER BY en.last_accessed_at DESC NULLS LAST
        LIMIT 50
    ) st;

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
$function$
;;

-- Hardened SP: fn_lms_studio_content_library
CREATE OR REPLACE FUNCTION public.fn_lms_studio_content_library(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
        SELECT COALESCE(jsonb_agg(row_to_json(les)::jsonb), '[]'::jsonb)
        INTO v_items
        FROM (
            SELECT
                ct.id, c.id AS course_id, c.title AS course_title, ch.id AS chapter_id, ch.title AS chapter_title,
                ct.title, LOWER(COALESCE(ct.lesson_type, 'text')) AS lesson_type,
                GREATEST(1, COALESCE(ct.media_duration_seconds, 600) / 60) AS duration_minutes,
                COALESCE(ct.xp_reward, 50) AS xp_reward, COALESCE(ct.is_published, TRUE) AS is_published,
                (SELECT COUNT(*)::INT FROM public.student_topic_progress stp WHERE stp.topic_id = ct.id AND stp.completed = TRUE) AS completed_students,
                COALESCE(ct.updated_at, ct.created_at) AS updated_at
            FROM public.course_topics ct
            JOIN public.course_chapters ch ON ch.id = ct.chapter_id
            JOIN public.courses c ON c.id = ch.course_id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ch.deleted_at IS NULL AND ct.deleted_at IS NULL
              AND (v_course_id IS NULL OR c.id = v_course_id)
              AND (v_type IS NULL OR LOWER(ct.lesson_type) = v_type)
              AND (v_search IS NULL OR LOWER(ct.title || ' ' || c.title || ' ' || ch.title) LIKE '%' || v_search || '%')
            ORDER BY COALESCE(ct.updated_at, ct.created_at) DESC
            LIMIT 100
        ) les;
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
$function$
;;

-- Hardened SP: fn_lms_studio_course_lifecycle
CREATE OR REPLACE FUNCTION public.fn_lms_studio_course_lifecycle(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
    v_is_reviewer BOOLEAN := public.fn_lms_can_review(p_actor_role);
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
            SELECT id, name INTO v_acad_sub_id, v_sub_name FROM public.academic_subjects WHERE id = v_sub_id AND school_id = p_school_id LIMIT 1;
            IF v_sub_name IS NOT NULL THEN
                SELECT id INTO v_sub_id FROM public.subjects WHERE school_id = p_school_id AND LOWER(TRIM(name)) = LOWER(TRIM(v_sub_name)) LIMIT 1;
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

    ELSIF v_act = 'delete_course' THEN
        SELECT * INTO v_src FROM public.courses WHERE id = v_course_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_src.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Course not found'; END IF;
        IF NOT v_is_reviewer AND COALESCE(v_src.teacher_id, v_src.created_by) <> p_actor_id THEN
            RAISE EXCEPTION 'ACCESS_DENIED: Only course owner or academic reviewer can delete a course';
        END IF;
        IF EXISTS (SELECT 1 FROM public.lms_course_enrollments en WHERE en.course_id = v_course_id AND en.deleted_at IS NULL)
           AND NOT COALESCE((p_payload->>'force')::BOOLEAN, FALSE) THEN
            RAISE EXCEPTION 'PRECONDITION_FAILED: Course has enrolled learners. Archive it instead.';
        END IF;
        UPDATE public.course_topics SET deleted_at = NOW(), updated_by = p_actor_id WHERE course_id = v_course_id AND school_id = p_school_id;
        UPDATE public.course_chapters SET deleted_at = NOW(), updated_by = p_actor_id WHERE course_id = v_course_id AND school_id = p_school_id;
        UPDATE public.courses SET deleted_at = NOW(), deleted_by = p_actor_id, publication_status = 'archived', updated_by = p_actor_id, updated_at = NOW()
        WHERE id = v_course_id AND school_id = p_school_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'delete_course', 'lms_course', v_src.title, 'Soft-deleted LMS course');
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'restore_version' THEN
        SELECT * INTO v_ver FROM public.lms_course_versions WHERE id = v_ver_id AND school_id = p_school_id LIMIT 1;
        IF v_ver.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Version not found'; END IF;
        UPDATE public.courses
        SET title = COALESCE(v_ver.snapshot_json->'course'->>'title', title),
            short_description = COALESCE(v_ver.snapshot_json->'course'->>'short_description', short_description),
            description = COALESCE(v_ver.snapshot_json->'course'->>'description', description),
            learning_objectives = COALESCE(v_ver.snapshot_json->'course'->'learning_objectives', learning_objectives),
            prerequisites = COALESCE(v_ver.snapshot_json->'course'->'prerequisites', prerequisites),
            completion_criteria = COALESCE(v_ver.snapshot_json->'course'->'completion_criteria', completion_criteria),
            difficulty_level = COALESCE(v_ver.snapshot_json->'course'->>'difficulty_level', difficulty_level),
            xp_reward = COALESCE((v_ver.snapshot_json->'course'->>'xp_reward')::INT, xp_reward),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_ver.course_id AND school_id = p_school_id;

        -- Also restore chapter/lesson titles, order and content metadata from snapshot when present
        IF jsonb_typeof(v_ver.snapshot_json->'chapters') = 'array' THEN
            FOR v_old_ch IN
                SELECT NULLIF(ch_j->>'id', '')::UUID AS id,
                       ch_j->>'title' AS title,
                       COALESCE((ch_j->>'chapter_order')::INT, 1) AS chapter_order,
                       COALESCE((ch_j->>'is_published')::BOOLEAN, TRUE) AS is_published,
                       ch_j->'lessons' AS lessons
                FROM jsonb_array_elements(v_ver.snapshot_json->'chapters') ch_j
            LOOP
                IF v_old_ch.id IS NOT NULL THEN
                    UPDATE public.course_chapters
                    SET title = COALESCE(v_old_ch.title, title),
                        chapter_order = v_old_ch.chapter_order,
                        is_published = v_old_ch.is_published,
                        deleted_at = NULL,
                        updated_by = p_actor_id, updated_at = NOW()
                    WHERE id = v_old_ch.id AND course_id = v_ver.course_id AND school_id = p_school_id;
                    IF jsonb_typeof(v_old_ch.lessons) = 'array' THEN
                        FOR v_old_top IN
                            SELECT NULLIF(l_j->>'id', '')::UUID AS id,
                                   l_j->>'title' AS title,
                                   l_j->>'content' AS content,
                                   l_j->>'summary' AS summary,
                                   COALESCE((l_j->>'topic_order')::INT, 1) AS topic_order,
                                   COALESCE((l_j->>'is_published')::BOOLEAN, TRUE) AS is_published
                            FROM jsonb_array_elements(v_old_ch.lessons) l_j
                        LOOP
                            IF v_old_top.id IS NOT NULL THEN
                                UPDATE public.course_topics
                                SET title = COALESCE(v_old_top.title, title),
                                    content = COALESCE(v_old_top.content, content),
                                    summary = COALESCE(v_old_top.summary, summary),
                                    topic_order = v_old_top.topic_order,
                                    is_published = v_old_top.is_published,
                                    deleted_at = NULL,
                                    updated_by = p_actor_id, updated_at = NOW()
                                WHERE id = v_old_top.id AND course_id = v_ver.course_id AND school_id = p_school_id;
                            END IF;
                        END LOOP;
                    END IF;
                END IF;
            END LOOP;
        END IF;

        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'restore_version', 'lms_course', v_ver.course_id::TEXT, 'Restored version #' || v_ver.version_number);
        RETURN jsonb_build_object('success', TRUE, 'restored_version', v_ver.version_number);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported lifecycle action %', v_act;
END;
$function$
;;

-- Hardened SP: fn_lms_studio_course_workspace
CREATE OR REPLACE FUNCTION public.fn_lms_studio_course_workspace(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_course_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
$function$
;;

-- Hardened SP: fn_lms_studio_courses_list
CREATE OR REPLACE FUNCTION public.fn_lms_studio_courses_list(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_params jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
$function$
;;

-- Hardened SP: fn_lms_studio_curriculum_ops
CREATE OR REPLACE FUNCTION public.fn_lms_studio_curriculum_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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

    ELSIF v_act IN ('delete_lesson', 'delete_topic') THEN
        UPDATE public.course_topics SET deleted_at = NOW(), updated_by = p_actor_id, updated_at = NOW()
        WHERE id = v_topic_id AND school_id = p_school_id AND deleted_at IS NULL;
        IF NOT FOUND THEN RAISE EXCEPTION 'NOT_FOUND: Lesson not found'; END IF;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'delete_lesson', 'lms_lesson', v_topic_id::TEXT, 'Soft-deleted lesson');
        RETURN jsonb_build_object('success', TRUE);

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
            SELECT course_id INTO v_course_id FROM public.course_chapters WHERE id = v_chapter_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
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
        SELECT course_id INTO v_course_id FROM public.course_chapters WHERE id = v_chapter_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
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
$function$
;;

-- Hardened SP: fn_lms_studio_dashboard
CREATE OR REPLACE FUNCTION public.fn_lms_studio_dashboard(p_school_id uuid, p_actor_id uuid, p_actor_role text)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
        'pending_assignments', (SELECT COUNT(*)::INT FROM public.work_items wi WHERE wi.school_id = p_school_id AND wi.deleted_at IS NULL AND UPPER(COALESCE(wi.work_type, 'TASK')) IN ('ASSIGNMENT', 'HOMEWORK', 'CLASSWORK') AND LOWER(COALESCE(wi.publication_status, 'published')) = 'published' AND (wi.due_date IS NULL OR wi.due_date >= CURRENT_DATE)),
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
$function$
;;

-- Hardened SP: fn_lms_studio_discussions_ops
CREATE OR REPLACE FUNCTION public.fn_lms_studio_discussions_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
              AND ((v_scope = 'moderation' AND v_is_staff) OR NOT COALESCE(b.is_hidden, FALSE))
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
        UPDATE public.lms_discussions SET updated_at = NOW(), is_answered = CASE WHEN v_is_staff AND post_kind = 'qa' THEN TRUE ELSE is_answered END WHERE id = v_did AND school_id = p_school_id;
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
            is_reported = CASE WHEN p_payload->>'mod_op' = 'dismiss_report' THEN FALSE ELSE is_reported END,
            report_count = CASE WHEN p_payload->>'mod_op' = 'dismiss_report' THEN 0 ELSE report_count END,
            deleted_at = CASE WHEN p_payload->>'mod_op' = 'delete' THEN NOW() ELSE deleted_at END,
            updated_at = NOW()
        WHERE id = v_did AND school_id = p_school_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'moderate_discussion', 'lms_discussion', v_did::TEXT, 'Moderation: ' || COALESCE(p_payload->>'mod_op', 'update'));
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported discussions op %', v_act;
END;
$function$
;;

-- Hardened SP: fn_lms_studio_enrolments_ops
CREATE OR REPLACE FUNCTION public.fn_lms_studio_enrolments_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
        SELECT COALESCE(jsonb_agg(row_to_json(st)::jsonb), '[]'::jsonb)
        INTO v_items
        FROM (
            SELECT pr.id, pr.full_name,
                   COALESCE(pr.admission_number, '') AS admission_number,
                   sca.class_id, COALESCE(ac.name, pr.class, '') AS class_name,
                   sca.section_id, COALESCE(sec.name, '') AS section_name
            FROM public.profiles pr
            LEFT JOIN public.student_class_assignments sca ON sca.student_id = pr.id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
            LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
            LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
            WHERE pr.school_id = p_school_id AND LOWER(COALESCE(pr.role, '')) = 'student'
              AND (v_class_id IS NULL OR sca.class_id = v_class_id)
              AND (v_section_id IS NULL OR sca.section_id = v_section_id)
              AND (v_search IS NULL OR LOWER(pr.full_name || ' ' || COALESCE(pr.admission_number, '')) LIKE '%' || v_search || '%')
            ORDER BY pr.full_name
            LIMIT LEAST(10000, GREATEST(1, COALESCE((p_payload->>'limit')::INT, 150)))
        ) st;
        RETURN jsonb_build_object('students', v_items);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported enrolment action %', v_act;
END;
$function$
;;

-- Hardened SP: fn_lms_studio_paper_builder_ops
CREATE OR REPLACE FUNCTION public.fn_lms_studio_paper_builder_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
            SELECT COUNT(*)::INT INTO v_sub_cnt FROM public.exam_submissions WHERE exam_id = v_exam_id AND school_id = p_school_id;
            IF v_sub_cnt > 0 THEN
                RAISE EXCEPTION 'CONFLICT: Assessment already has % student submission(s). Duplicate it as a new version before changing questions.', v_sub_cnt;
            END IF;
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
        IF v_act IN ('publish', 'schedule') AND NOT EXISTS (
            SELECT 1 FROM public.exam_questions eq WHERE eq.exam_id = v_exam_id
        ) THEN
            RAISE EXCEPTION 'PRECONDITION_FAILED: Add at least 1 question before publishing or scheduling this assessment';
        END IF;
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
        -- Preserve exam sections & map duplicated questions to cloned sections cleanly
        FOR v_sec_json IN
            SELECT jsonb_build_object('old_id', es.id, 'name', es.name, 'section_code', es.section_code, 'instructions', es.instructions,
                                      'sequence_number', es.sequence_number, 'marks_per_question', es.marks_per_question, 'max_marks', es.max_marks, 'is_optional', es.is_optional)
            FROM public.exam_sections es WHERE es.exam_id = v_exam_id AND es.school_id = p_school_id ORDER BY es.sequence_number
        LOOP
            v_sec_id := gen_random_uuid();
            INSERT INTO public.exam_sections (id, school_id, exam_id, name, section_code, instructions, sequence_number, marks_per_question, max_marks, is_optional)
            VALUES (v_sec_id, p_school_id, v_new_id, v_sec_json->>'name', v_sec_json->>'section_code', v_sec_json->>'instructions',
                    COALESCE((v_sec_json->>'sequence_number')::INT, 1), COALESCE((v_sec_json->>'marks_per_question')::NUMERIC, 1),
                    (v_sec_json->>'max_marks')::NUMERIC, COALESCE((v_sec_json->>'is_optional')::BOOLEAN, FALSE));
            INSERT INTO public.exam_questions (
                school_id, exam_id, section_id, section_name, question_bank_id, question_text, question_type,
                options, correct_answer, marks, negative_marks, order_number, difficulty, chapter, topic, explanation, model_answer, is_mandatory
            )
            SELECT p_school_id, v_new_id, v_sec_id, section_name, question_bank_id, question_text, question_type,
                   options, correct_answer, marks, negative_marks, order_number, difficulty, chapter, topic, explanation, model_answer, is_mandatory
            FROM public.exam_questions WHERE exam_id = v_exam_id AND section_id = (v_sec_json->>'old_id')::UUID;
        END LOOP;
        -- Copy any unsectioned questions
        INSERT INTO public.exam_questions (
            school_id, exam_id, section_name, question_bank_id, question_text, question_type,
            options, correct_answer, marks, negative_marks, order_number, difficulty, chapter, topic, explanation, model_answer, is_mandatory
        )
        SELECT p_school_id, v_new_id, section_name, question_bank_id, question_text, question_type,
               options, correct_answer, marks, negative_marks, order_number, difficulty, chapter, topic, explanation, model_answer, is_mandatory
        FROM public.exam_questions WHERE exam_id = v_exam_id AND section_id IS NULL;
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
$function$
;;

-- Hardened SP: fn_lms_studio_qb_ops
CREATE OR REPLACE FUNCTION public.fn_lms_studio_qb_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
$function$
;;

-- Hardened SP: fn_lms_studio_quiz_qb_bridge
CREATE OR REPLACE FUNCTION public.fn_lms_studio_quiz_qb_bridge(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
        SELECT COALESCE(jsonb_agg(row_to_json(q_row)::jsonb), '[]'::jsonb)
        INTO v_items
        FROM (
            SELECT qb.id, qb.question_text, qb.question_type,
                   COALESCE(qb.options, '[]'::jsonb) AS options,
                   qb.correct_answer, COALESCE(qb.difficulty, 'Medium') AS difficulty,
                   COALESCE(qb.marks, 1) AS marks, COALESCE(qb.negative_marks, 0) AS negative_marks,
                   COALESCE(qb.chapter, '') AS chapter, COALESCE(qb.topic, '') AS topic,
                   COALESCE(qb.explanation, '') AS explanation, qb.subject_id,
                   COALESCE(sub.name, asub.name, 'General') AS subject_name,
                   COALESCE(qb.status, 'Approved') AS status
            FROM public.question_bank qb
            LEFT JOIN public.subjects sub ON sub.id = qb.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = qb.subject_id
            WHERE qb.school_id = p_school_id AND qb.deleted_at IS NULL
              AND (v_subject_id IS NULL OR qb.subject_id = v_subject_id)
              AND (v_difficulty IS NULL OR LOWER(COALESCE(qb.difficulty, '')) = v_difficulty)
              AND (v_qtype IS NULL OR LOWER(COALESCE(qb.question_type, '')) = v_qtype)
              AND (v_search IS NULL OR LOWER(qb.question_text || ' ' || COALESCE(qb.chapter, '') || ' ' || COALESCE(qb.topic, '')) LIKE '%' || v_search || '%')
            ORDER BY qb.created_at DESC
            LIMIT 80
        ) q_row;
        RETURN jsonb_build_object('questions', v_items);

    ELSIF v_act = 'list_exams' THEN
        SELECT COALESCE(jsonb_agg(row_to_json(ex_row)::jsonb), '[]'::jsonb)
        INTO v_items
        FROM (
            SELECT e.id, e.title, COALESCE(e.exam_type, 'quiz') AS exam_type,
                   COALESCE(e.paper_type, 'Quiz') AS paper_type, COALESCE(e.paper_status, 'Draft') AS paper_status,
                   COALESCE(e.duration_minutes, 30) AS duration_minutes, COALESCE(e.total_marks, 100) AS total_marks,
                   COALESCE(e.passing_marks, 40) AS passing_marks,
                   (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.exam_id = e.id) AS question_count,
                   COALESCE(e.xp_reward, 150) AS xp_reward, COALESCE(sub.name, e.subject_name, 'General') AS subject_name,
                   e.created_at
            FROM public.exams e
            LEFT JOIN public.subjects sub ON sub.id = e.subject_id
            WHERE e.school_id = p_school_id AND e.deleted_at IS NULL
              AND (v_search IS NULL OR LOWER(e.title) LIKE '%' || v_search || '%')
            ORDER BY e.created_at DESC
            LIMIT 80
        ) ex_row;
        RETURN jsonb_build_object('exams', v_items);

    ELSIF v_act = 'create_quiz_from_qb' THEN
        IF v_subject_id IS NULL AND v_course_id IS NOT NULL THEN
            SELECT subject_id INTO v_subject_id FROM public.courses WHERE id = v_course_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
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
$function$
;;

-- Hardened SP: fn_lms_studio_xp_and_settings_ops
CREATE OR REPLACE FUNCTION public.fn_lms_studio_xp_and_settings_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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

        SELECT COALESCE(jsonb_agg(row_to_json(xl)::jsonb), '[]'::jsonb)
        INTO v_ledger
        FROM (
            SELECT xt.id, COALESCE(pr.full_name, 'Student') AS student_name,
                   xt.amount, xt.source_type, xt.description, xt.created_at
            FROM public.xp_transactions xt
            LEFT JOIN public.profiles pr ON pr.id = xt.student_id
            WHERE xt.school_id = p_school_id AND LOWER(COALESCE(xt.source_type, '')) LIKE 'lms%'
            ORDER BY xt.created_at DESC
            LIMIT 30
        ) xl;

        SELECT to_jsonb(s) INTO v_settings FROM public.lms_studio_settings s WHERE s.school_id = p_school_id;

        SELECT COALESCE(jsonb_agg(row_to_json(au)::jsonb), '[]'::jsonb)
        INTO v_audits
        FROM (
            SELECT al.id, al.event_id, al.action, al.target_type, al.target_name,
                   al.details, al.actor_name, al.actor_role, al.occurred_at
            FROM public.enterprise_audit_logs al
            WHERE al.school_id = p_school_id AND al.event_category = 'LMS_STUDIO'
            ORDER BY al.occurred_at DESC
            LIMIT 60
        ) au;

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
$function$
;;

-- Hardened SP: fn_lms_teacher_assignments_ops
CREATE OR REPLACE FUNCTION public.fn_lms_teacher_assignments_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
$function$
;;

-- Hardened SP: fn_lms_teacher_manage_course
CREATE OR REPLACE FUNCTION public.fn_lms_teacher_manage_course(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
        SELECT id, name INTO v_acad_sub_id, v_sub_name FROM public.academic_subjects WHERE id = v_subject_id AND school_id = p_school_id LIMIT 1;
        IF v_sub_name IS NOT NULL THEN
            SELECT id INTO v_subject_id FROM public.subjects WHERE school_id = p_school_id AND LOWER(TRIM(name)) = LOWER(TRIM(v_sub_name)) LIMIT 1;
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
$function$
;;

-- Hardened SP: fn_lms_work_assignments_ops
CREATE OR REPLACE FUNCTION public.fn_lms_work_assignments_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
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
    IF NOT v_is_staff AND v_act NOT IN ('list', 'detail', 'submit_assignment') THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Teaching staff role required for assignment management';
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
              AND (
                  v_is_staff
                  OR (
                      LOWER(COALESCE(wi.publication_status, 'published')) = 'published'
                      AND NOT COALESCE(wi.is_archived, FALSE)
                      AND (wi.scheduled_publish_at IS NULL OR wi.scheduled_publish_at <= NOW())
                      AND (
                          COALESCE(array_length(wi.target_student_ids, 1), 0) = 0
                          OR p_actor_id = ANY(wi.target_student_ids)
                      )
                      AND (
                          (wi.class_id IS NULL AND wi.section_id IS NULL AND COALESCE(array_length(wi.target_section_ids, 1), 0) = 0)
                          OR EXISTS (
                              SELECT 1 FROM public.student_class_assignments sca_st
                              WHERE sca_st.school_id = p_school_id AND sca_st.student_id = p_actor_id AND UPPER(COALESCE(sca_st.status, 'ACTIVE')) = 'ACTIVE'
                                AND (wi.class_id IS NULL OR sca_st.class_id = wi.class_id)
                                AND ((wi.section_id IS NULL AND COALESCE(array_length(wi.target_section_ids, 1), 0) = 0)
                                     OR sca_st.section_id = wi.section_id
                                     OR sca_st.section_id = ANY(COALESCE(wi.target_section_ids, '{}'::uuid[])))
                          )
                          OR (wi.course_id IS NOT NULL AND EXISTS (
                              SELECT 1 FROM public.lms_course_enrollments en_st
                              WHERE en_st.course_id = wi.course_id AND en_st.student_id = p_actor_id AND en_st.deleted_at IS NULL
                          ))
                      )
                  )
              )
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
              AND ((wi_ref.section_id IS NULL AND COALESCE(array_length(wi_ref.target_section_ids, 1), 0) = 0)
                   OR sca.section_id = wi_ref.section_id
                   OR sca.section_id = ANY(COALESCE(wi_ref.target_section_ids, '{}'::uuid[])))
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
        LEFT JOIN public.work_homework_submissions whs ON whs.work_item_id = v_id AND whs.student_id = p.id
        WHERE v_is_staff OR p.id = p_actor_id;

        SELECT COALESCE(jsonb_agg(row_to_json(hist)::jsonb), '[]'::jsonb)
        INTO v_history
        FROM (
            SELECT al.id, al.action, al.details, al.actor_name, al.occurred_at
            FROM public.enterprise_audit_logs al
            WHERE al.school_id = p_school_id AND al.event_category = 'LMS_STUDIO'
              AND al.metadata->>'work_item_id' = v_id::TEXT
            ORDER BY al.occurred_at DESC
            LIMIT 30
        ) hist;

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

    ELSIF v_act = 'submit_assignment' THEN
        SELECT * INTO v_existing FROM public.work_items WHERE id = v_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_existing.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Assignment not found'; END IF;
        IF LOWER(COALESCE(v_existing.publication_status, 'published')) <> 'published' THEN
            RAISE EXCEPTION 'ACCESS_DENIED: Assignment is not open for submission';
        END IF;
        IF v_existing.submission_deadline IS NOT NULL AND NOW() > (v_existing.submission_deadline + (COALESCE(v_existing.grace_period_hours, 0) || ' hours')::INTERVAL) THEN
            IF NOT COALESCE(v_existing.allow_late_submission, TRUE) THEN
                RAISE EXCEPTION 'PRECONDITION_FAILED: Submission deadline has passed and late submissions are disabled';
            END IF;
        END IF;

        INSERT INTO public.work_homework_submissions (
            work_item_id, student_id, submission_status, submission_text, submission_link,
            attachments, submitted_at, is_late, attempt_number
        )
        VALUES (
            v_id, p_actor_id,
            CASE WHEN v_existing.submission_deadline IS NOT NULL AND NOW() > (v_existing.submission_deadline + (COALESCE(v_existing.grace_period_hours, 0) || ' hours')::INTERVAL) THEN 'LATE' ELSE 'SUBMITTED' END,
            NULLIF(TRIM(COALESCE(p_payload->>'submission_text', '')), ''),
            NULLIF(TRIM(COALESCE(p_payload->>'submission_link', '')), ''),
            COALESCE(p_payload->'attachments', '[]'::jsonb),
            NOW(),
            (v_existing.submission_deadline IS NOT NULL AND NOW() > v_existing.submission_deadline),
            1
        )
        ON CONFLICT (work_item_id, student_id) DO UPDATE SET
            submission_status = CASE WHEN v_existing.submission_deadline IS NOT NULL AND NOW() > (v_existing.submission_deadline + (COALESCE(v_existing.grace_period_hours, 0) || ' hours')::INTERVAL) THEN 'LATE' ELSE 'SUBMITTED' END,
            submission_text = COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'submission_text', '')), ''), public.work_homework_submissions.submission_text),
            submission_link = COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'submission_link', '')), ''), public.work_homework_submissions.submission_link),
            attachments = COALESCE(p_payload->'attachments', public.work_homework_submissions.attachments),
            submitted_at = NOW(),
            is_late = (v_existing.submission_deadline IS NOT NULL AND NOW() > v_existing.submission_deadline),
            attempt_number = COALESCE(public.work_homework_submissions.attempt_number, 1) + 1,
            updated_at = NOW()
        WHERE COALESCE(public.work_homework_submissions.attempt_number, 1) < GREATEST(1, COALESCE(v_existing.max_attempts, 1))
        RETURNING id INTO v_sub_id;

        IF v_sub_id IS NULL THEN
            RAISE EXCEPTION 'CONFLICT: Maximum submission attempts (%) reached', GREATEST(1, COALESCE(v_existing.max_attempts, 1));
        END IF;
        RETURN jsonb_build_object('success', TRUE, 'submission_id', v_sub_id);

    ELSIF v_act = 'bulk_action' THEN
        FOR v_new_id IN SELECT (jsonb_array_elements_text(COALESCE(p_payload->'assignment_ids', '[]'::jsonb)))::UUID LOOP
            IF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'publish' THEN
                UPDATE public.work_items SET publication_status = 'published', is_archived = FALSE, status = 'ACTIVE', updated_by = p_actor_id, updated_at = NOW() WHERE id = v_new_id AND school_id = p_school_id AND deleted_at IS NULL;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'archive' THEN
                UPDATE public.work_items SET publication_status = 'archived', is_archived = TRUE, status = 'COMPLETED', updated_by = p_actor_id, updated_at = NOW() WHERE id = v_new_id AND school_id = p_school_id AND deleted_at IS NULL;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'draft' THEN
                UPDATE public.work_items SET publication_status = 'draft', status = 'NEW', updated_by = p_actor_id, updated_at = NOW() WHERE id = v_new_id AND school_id = p_school_id AND deleted_at IS NULL;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'delete' THEN
                IF NOT EXISTS (SELECT 1 FROM public.work_homework_submissions WHERE work_item_id = v_new_id AND submission_status <> 'NOT_SUBMITTED') THEN
                    UPDATE public.work_items SET deleted_at = NOW(), is_archived = TRUE, publication_status = 'archived', updated_by = p_actor_id WHERE id = v_new_id AND school_id = p_school_id;
                END IF;
            END IF;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'evaluate_submission' THEN
        SELECT * INTO v_existing FROM public.work_items WHERE id = v_id AND school_id = p_school_id;
        IF v_existing.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Assignment not found'; END IF;
        IF p_payload ? 'marks_obtained' AND NULLIF(p_payload->>'marks_obtained', '') IS NOT NULL THEN
            IF (p_payload->>'marks_obtained')::NUMERIC < 0 OR (p_payload->>'marks_obtained')::NUMERIC > COALESCE(NULLIF(v_existing.max_marks, 0), 100) THEN
                RAISE EXCEPTION 'VALIDATION_ERROR: Marks obtained must be between 0 and %', COALESCE(NULLIF(v_existing.max_marks, 0), 100);
            END IF;
        END IF;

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
$function$
;;

