-- Migration 050: Wave 10 Stored Procedures & N+1 Elimination (EduSHAMIIT Backend)
-- 1. Background auto-submit expired exams (8 nested loop Supabase calls -> 1 atomic SP)
-- 2. Library members CSV import batch (5N sequential queries -> 1 atomic SP)
-- 3. Platform bulk data-storage action (N sequential SP/DELETE calls -> 1 atomic SP)

CREATE OR REPLACE FUNCTION public.fn_exam_auto_submit_expired()
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_now TIMESTAMPTZ := NOW();
    v_now_time TEXT := TO_CHAR(v_now AT TIME ZONE 'UTC', 'HH24:MI:SS');
    v_sess RECORD;
    v_has_subj BOOLEAN;
    v_sub_status TEXT;
    v_sub_id UUID;
    v_sub_curr_status TEXT;
    v_sub_answers JSONB;
    v_score NUMERIC;
    v_q RECORD;
    v_ans TEXT;
    v_logs JSONB;
    v_expired_count INT := 0;
    v_exam_end TIMESTAMPTZ;
    v_sess_end TIMESTAMPTZ;
    v_window_expired BOOLEAN;
    v_sess_expired BOOLEAN;
BEGIN
    FOR v_sess IN
        SELECT
            s.id AS session_id,
            s.exam_id,
            s.student_id,
            s.monitoring_status,
            s.is_paused,
            s.timer_pause_policy,
            s.started_at,
            COALESCE(s.extra_minutes, 0) AS s_extra,
            COALESCE(s.paused_total_seconds, 0) AS s_paused,
            s.proctor_logs,
            e.institute_id,
            e.start_time AS exam_start_time,
            COALESCE(e.duration_minutes, 90) AS duration_minutes,
            COALESCE(m.status, '') AS mon_status,
            COALESCE(m.extended_minutes, 0) AS exam_ext,
            COALESCE(m.paused_total_seconds, 0) AS exam_paused
        FROM public.exam_sessions s
        JOIN public.exams e ON e.id = s.exam_id AND e.status <> 'draft'
        LEFT JOIN public.exam_monitoring_sessions m ON m.exam_id = e.id
        WHERE s.status IN ('in_progress', 'active', 'paused')
          AND COALESCE(m.status, '') <> 'PAUSED'
          AND UPPER(COALESCE(s.monitoring_status, '')) NOT IN ('SUBMITTED', 'AUTO_SUBMITTED', 'TERMINATED')
          AND NOT (COALESCE(s.is_paused, FALSE) AND COALESCE(s.timer_pause_policy, 'freeze') = 'freeze')
    LOOP
        v_window_expired := FALSE;
        IF v_sess.exam_start_time IS NOT NULL THEN
            v_exam_end := v_sess.exam_start_time
                + make_interval(mins => (v_sess.duration_minutes + v_sess.exam_ext))
                + make_interval(secs => v_sess.exam_paused);
            v_window_expired := (v_now >= v_exam_end);
        END IF;

        IF v_sess.started_at IS NOT NULL THEN
            v_sess_end := v_sess.started_at
                + make_interval(mins => (v_sess.duration_minutes + GREATEST(v_sess.s_extra, v_sess.exam_ext)))
                + make_interval(secs => v_sess.s_paused);
            v_sess_expired := (v_now >= v_sess_end);
        ELSE
            v_sess_expired := v_window_expired;
        END IF;

        IF NOT v_sess_expired THEN
            CONTINUE;
        END IF;

        SELECT EXISTS (
            SELECT 1 FROM public.exam_questions
            WHERE exam_id = v_sess.exam_id
              AND LOWER(COALESCE(question_type, '')) IN ('subjective', 'long', 'short', 'essay', 'descriptive')
        ) INTO v_has_subj;

        v_sub_status := CASE WHEN v_has_subj THEN 'submitted' ELSE 'graded' END;

        SELECT id, status, COALESCE(answers, '{}'::jsonb)
        INTO v_sub_id, v_sub_curr_status, v_sub_answers
        FROM public.exam_submissions
        WHERE exam_id = v_sess.exam_id AND student_id = v_sess.student_id
        ORDER BY submitted_at DESC NULLS LAST, created_at DESC
        LIMIT 1;

        IF v_sub_id IS NOT NULL THEN
            IF v_sub_curr_status = 'active' THEN
                v_score := 0;
                IF NOT v_has_subj THEN
                    FOR v_q IN
                        SELECT id, question_type, correct_answer, COALESCE(marks, 0) AS marks
                        FROM public.exam_questions
                        WHERE exam_id = v_sess.exam_id
                          AND LOWER(COALESCE(question_type, '')) NOT IN ('subjective', 'long', 'short', 'essay', 'descriptive')
                          AND correct_answer IS NOT NULL
                    LOOP
                        v_ans := v_sub_answers->>v_q.id::text;
                        IF v_ans IS NOT NULL AND LOWER(BTRIM(v_ans)) = LOWER(BTRIM(v_q.correct_answer::text)) THEN
                            v_score := v_score + v_q.marks;
                        END IF;
                    END LOOP;
                END IF;

                UPDATE public.exam_submissions
                SET status = v_sub_status,
                    submission_type = 'auto_expired',
                    score = CASE WHEN v_has_subj THEN NULL ELSE v_score END,
                    submitted_at = v_now,
                    graded_at = CASE WHEN v_has_subj THEN NULL ELSE v_now END
                WHERE id = v_sub_id;
            END IF;
        ELSE
            INSERT INTO public.exam_submissions (
                exam_id, student_id, institute_id, answers, submission_type,
                score, status, submitted_at, graded_at
            ) VALUES (
                v_sess.exam_id, v_sess.student_id, v_sess.institute_id, '{}'::jsonb, 'auto_expired',
                CASE WHEN v_has_subj THEN NULL ELSE 0 END, v_sub_status, v_now,
                CASE WHEN v_has_subj THEN NULL ELSE v_now END
            );
        END IF;

        v_logs := CASE WHEN jsonb_typeof(v_sess.proctor_logs) = 'array' THEN v_sess.proctor_logs ELSE '[]'::jsonb END;
        v_logs := v_logs || jsonb_build_array(jsonb_build_object(
            'time', v_now_time,
            'event', 'Exam duration expired. Session auto-submitted by backend.',
            'severity', 'info'
        ));

        UPDATE public.exam_sessions
        SET status = 'completed',
            monitoring_status = 'AUTO_SUBMITTED',
            ended_at = v_now,
            is_online = FALSE,
            is_paused = FALSE,
            proctor_logs = v_logs
        WHERE id = v_sess.session_id;

        v_expired_count := v_expired_count + 1;
    END LOOP;

    RETURN jsonb_build_object('auto_submitted', v_expired_count);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_library_import_members_batch(
    p_institute_id UUID,
    p_user_id UUID,
    p_mode TEXT,
    p_records JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row JSONB;
    v_idx INT := 0;
    v_email TEXT;
    v_phone TEXT;
    v_adm TEXT;
    v_prof RECORD;
    v_existing RECORD;
    v_valid JSONB := '[]'::jsonb;
    v_dupes JSONB := '[]'::jsonb;
    v_invalid JSONB := '[]'::jsonb;
    v_mtype TEXT;
    v_limit INT;
    v_code TEXT;
    v_expiry DATE := make_date(EXTRACT(YEAR FROM CURRENT_DATE)::int + 1, 3, 31);
BEGIN
    FOR v_row IN SELECT * FROM jsonb_array_elements(COALESCE(p_records, '[]'::jsonb)) LOOP
        v_idx := v_idx + 1;
        v_email := NULLIF(BTRIM(COALESCE(v_row->>'email', v_row->>'Email', '')), '');
        v_phone := NULLIF(BTRIM(COALESCE(v_row->>'phone', v_row->>'Phone', '')), '');
        v_adm := NULLIF(BTRIM(COALESCE(v_row->>'admission_number', v_row->>'Admission Number', '')), '');

        v_prof := NULL;
        IF v_email IS NOT NULL THEN
            SELECT id, full_name, role INTO v_prof
            FROM public.profiles WHERE institute_id = p_institute_id AND email = v_email LIMIT 1;
        END IF;
        IF v_prof.id IS NULL AND v_phone IS NOT NULL THEN
            SELECT id, full_name, role INTO v_prof
            FROM public.profiles WHERE institute_id = p_institute_id AND phone = v_phone LIMIT 1;
        END IF;
        IF v_prof.id IS NULL AND v_adm IS NOT NULL THEN
            SELECT id, full_name, role INTO v_prof
            FROM public.profiles WHERE institute_id = p_institute_id AND admission_number = v_adm LIMIT 1;
        END IF;

        IF v_prof.id IS NULL THEN
            v_invalid := v_invalid || jsonb_build_array(jsonb_build_object(
                'row', v_idx,
                'reason', 'No existing profile matched this email/phone/admission number',
                'data', v_row
            ));
            CONTINUE;
        END IF;

        SELECT id, member_code INTO v_existing
        FROM public.library_members
        WHERE profile_id = v_prof.id AND institute_id = p_institute_id AND archived_at IS NULL
        LIMIT 1;

        IF v_existing.id IS NOT NULL THEN
            v_dupes := v_dupes || jsonb_build_array(jsonb_build_object(
                'row', v_idx,
                'name', v_prof.full_name,
                'member_code', v_existing.member_code,
                'reason', 'Already a member'
            ));
            CONTINUE;
        END IF;

        v_mtype := COALESCE(NULLIF(v_row->>'membership_type', ''), CASE WHEN v_prof.role = 'teacher' THEN 'Teacher' ELSE 'Student' END);
        BEGIN
            v_limit := COALESCE(NULLIF(v_row->>'borrowing_limit', '')::int, CASE WHEN v_prof.role = 'teacher' THEN 5 ELSE 3 END);
        EXCEPTION WHEN OTHERS THEN
            v_limit := CASE WHEN v_prof.role = 'teacher' THEN 5 ELSE 3 END;
        END;

        v_valid := v_valid || jsonb_build_array(jsonb_build_object(
            'row', v_idx,
            'profile_id', v_prof.id::text,
            'full_name', v_prof.full_name,
            'role', v_prof.role,
            'membership_type', v_mtype,
            'borrowing_limit', v_limit
        ));

        IF UPPER(COALESCE(p_mode, 'PREVIEW')) = 'IMPORT' THEN
            LOOP
                v_code := 'LIBM-' || UPPER(SUBSTRING(replace(gen_random_uuid()::text, '-', '') FROM 1 FOR 8));
                EXIT WHEN NOT EXISTS (
                    SELECT 1 FROM public.library_members
                    WHERE institute_id = p_institute_id AND member_code = v_code
                );
            END LOOP;

            INSERT INTO public.library_members (
                institute_id, profile_id, member_code, membership_type,
                membership_start_date, membership_expiry_date, borrowing_limit,
                status, created_by, updated_by
            ) VALUES (
                p_institute_id, v_prof.id, v_code, v_mtype,
                CURRENT_DATE, v_expiry, v_limit,
                'ACTIVE', p_user_id, p_user_id
            );
        END IF;
    END LOOP;

    RETURN jsonb_build_object(
        'summary', jsonb_build_object(
            'total_processed', v_idx,
            'valid_count', jsonb_array_length(v_valid),
            'duplicate_count', jsonb_array_length(v_dupes),
            'invalid_count', jsonb_array_length(v_invalid)
        ),
        'preview', COALESCE((
            SELECT jsonb_agg(elem) FROM (
                SELECT elem FROM jsonb_array_elements(v_valid) elem LIMIT 10
            ) p
        ), '[]'::jsonb),
        'duplicates', v_dupes,
        'invalid_rows', v_invalid
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_bulk_data_storage_action(
    p_action TEXT,
    p_ids UUID[],
    p_actor_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_act TEXT := LOWER(TRIM(COALESCE(p_action, '')));
    v_id UUID;
    v_res JSONB;
    v_results JSONB := '[]'::jsonb;
    v_hold BOOLEAN;
    v_proc_act TEXT;
BEGIN
    IF p_ids IS NULL OR array_length(p_ids, 1) IS NULL THEN
        RETURN jsonb_build_object('invalid_ids', TRUE, 'results', '[]'::jsonb, 'processed', 0);
    END IF;

    IF v_act = 'backup' THEN
        FOREACH v_id IN ARRAY p_ids LOOP
            v_res := COALESCE(public.fn_platform_create_backup(
                'single_institute', v_id, 'manual_bulk', 30, 'Bulk backup snapshot', p_actor_id, p_partner_id, p_is_root
            ), '{}'::jsonb);
            v_results := v_results || jsonb_build_array(jsonb_build_object('id', v_id::text) || v_res);
        END LOOP;
    ELSIF v_act = 'recalculate' THEN
        v_res := COALESCE(public.fn_platform_recalculate_storage(p_actor_id, p_partner_id, p_is_root), '{}'::jsonb);
        v_results := v_results || jsonb_build_array(v_res);
    ELSIF v_act IN ('verify', 'drill') THEN
        FOREACH v_id IN ARRAY p_ids LOOP
            v_res := COALESCE(public.fn_platform_verify_or_drill_backup(v_id, v_act, p_actor_id, p_partner_id, p_is_root), '{}'::jsonb);
            v_results := v_results || jsonb_build_array(jsonb_build_object('id', v_id::text) || v_res);
        END LOOP;
    ELSIF v_act = 'delete_backups' THEN
        IF p_is_root THEN
            DELETE FROM public.backup_records WHERE id = ANY(p_ids) AND partner_id IS NULL;
        ELSE
            DELETE FROM public.backup_records WHERE id = ANY(p_ids) AND partner_id = p_partner_id;
        END IF;
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', x::text, 'success', TRUE)), '[]'::jsonb)
        INTO v_results FROM unnest(p_ids) AS x;
    ELSIF v_act IN ('legal_hold', 'release_hold', 'reject', 'check_dependencies') THEN
        v_hold := (v_act = 'legal_hold');
        v_proc_act := CASE WHEN v_act IN ('legal_hold', 'release_hold') THEN 'toggle_hold' ELSE v_act END;
        FOREACH v_id IN ARRAY p_ids LOOP
            IF NOT p_is_root AND NOT EXISTS (
                SELECT 1 FROM public.data_deletion_requests
                WHERE id = v_id AND partner_id = p_partner_id
            ) THEN
                v_results := v_results || jsonb_build_array(jsonb_build_object('id', v_id::text, 'success', FALSE, 'error', 'Not found'));
                CONTINUE;
            END IF;
            v_res := COALESCE(public.fn_platform_process_deletion_request(
                v_id, v_proc_act, v_hold, 'Bulk ' || v_act, p_actor_id
            ), '{}'::jsonb);
            v_results := v_results || jsonb_build_array(jsonb_build_object('id', v_id::text) || v_res);
        END LOOP;
    ELSE
        RETURN jsonb_build_object('unsupported', TRUE, 'results', '[]'::jsonb, 'processed', 0);
    END IF;

    RETURN jsonb_build_object(
        'results', v_results,
        'processed', COALESCE(array_length(p_ids, 1), 0)
    );
END;
$$;
