-- Migration 045: Wave 5 Stored Procedures & N+1 Batching (EduSHAMIIT Backend)
-- 1. Recruitment bulk action (3N loop -> 1 atomic DB round-trip)
-- 2. Payment Bridge batch dedup lookup (N SELECTs + device lookup -> 1 DB round-trip)
-- 3. Hostel complaints bulk action (4N loop -> 1 atomic DB round-trip)

CREATE OR REPLACE FUNCTION public.fn_recruitment_bulk_action(
    p_institute_id UUID,
    p_actor_id UUID,
    p_candidate_ids UUID[],
    p_action TEXT,
    p_target_stage TEXT DEFAULT NULL,
    p_rejection_reason TEXT DEFAULT NULL,
    p_recruiter_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_cid UUID;
    v_app RECORD;
    v_stage TEXT;
    v_reason TEXT;
    v_notifs JSONB := '[]'::jsonb;
    v_updated INT := 0;
BEGIN
    IF p_action = 'move_stage' THEN
        v_stage := CASE WHEN TRIM(COALESCE(p_target_stage, '')) IN ('Selected Candidates', 'Selected')
                        THEN 'Selected'
                        ELSE TRIM(COALESCE(p_target_stage, '')) END;
        FOREACH v_cid IN ARRAY p_candidate_ids LOOP
            SELECT a.id, a.job_id, a.current_stage, a.application_reference,
                   c.full_name, c.email AS candidate_email, j.job_title, s.name AS institute_name
            INTO v_app
            FROM public.recruitment_applications a
            JOIN public.recruitment_candidates c ON a.candidate_id = c.id
            JOIN public.recruitment_jobs j ON a.job_id = j.id
            LEFT JOIN public.institutes s ON a.institute_id = s.id
            WHERE a.candidate_id = v_cid AND a.institute_id = p_institute_id AND a.is_deleted = FALSE
            ORDER BY a.created_at DESC LIMIT 1;

            UPDATE public.recruitment_applications
            SET current_stage = v_stage, stage_status = 'New', updated_at = NOW()
            WHERE candidate_id = v_cid AND institute_id = p_institute_id;

            IF FOUND THEN
                v_updated := v_updated + 1;
            END IF;

            IF v_app.id IS NOT NULL THEN
                INSERT INTO public.recruitment_stage_history (
                    institute_id, application_id, candidate_id, from_stage, to_stage, changed_by, notes
                ) VALUES (
                    p_institute_id, v_app.id, v_cid, v_app.current_stage, v_stage, p_actor_id, 'Bulk moved via Stage Workspace'
                );
                v_notifs := v_notifs || jsonb_build_array(jsonb_build_object(
                    'candidate_id', v_cid::text,
                    'job_id', v_app.job_id::text,
                    'candidate_email', v_app.candidate_email,
                    'full_name', v_app.full_name,
                    'job_title', v_app.job_title,
                    'institute_name', COALESCE(v_app.institute_name, 'EduSHAMIIT'),
                    'from_stage', v_app.current_stage,
                    'to_stage', v_stage,
                    'application_reference', v_app.application_reference
                ));
            END IF;
        END LOOP;
    ELSIF p_action = 'reject' THEN
        v_reason := COALESCE(NULLIF(p_rejection_reason, ''), 'Not selected during evaluation');
        FOREACH v_cid IN ARRAY p_candidate_ids LOOP
            SELECT a.id, a.job_id, a.current_stage, a.application_reference,
                   c.full_name, c.email AS candidate_email, j.job_title, s.name AS institute_name
            INTO v_app
            FROM public.recruitment_applications a
            JOIN public.recruitment_candidates c ON a.candidate_id = c.id
            JOIN public.recruitment_jobs j ON a.job_id = j.id
            LEFT JOIN public.institutes s ON a.institute_id = s.id
            WHERE a.candidate_id = v_cid AND a.institute_id = p_institute_id AND a.is_deleted = FALSE
            ORDER BY a.created_at DESC LIMIT 1;

            UPDATE public.recruitment_applications
            SET current_stage = 'Rejected', rejection_reason = v_reason, updated_at = NOW()
            WHERE candidate_id = v_cid AND institute_id = p_institute_id;

            IF FOUND THEN
                v_updated := v_updated + 1;
            END IF;

            IF v_app.id IS NOT NULL THEN
                v_notifs := v_notifs || jsonb_build_array(jsonb_build_object(
                    'candidate_id', v_cid::text,
                    'job_id', v_app.job_id::text,
                    'candidate_email', v_app.candidate_email,
                    'full_name', v_app.full_name,
                    'job_title', v_app.job_title,
                    'institute_name', COALESCE(v_app.institute_name, 'EduSHAMIIT'),
                    'from_stage', v_app.current_stage,
                    'to_stage', 'Rejected',
                    'application_reference', v_app.application_reference
                ));
            END IF;
        END LOOP;
    ELSIF p_action = 'assign_recruiter' THEN
        UPDATE public.recruitment_candidates
        SET recruiter_id = p_recruiter_id, updated_at = NOW()
        WHERE id = ANY(p_candidate_ids) AND institute_id = p_institute_id;
        GET DIAGNOSTICS v_updated = ROW_COUNT;
    ELSE
        RAISE EXCEPTION 'INVALID_BULK_ACTION:%', p_action;
    END IF;

    RETURN jsonb_build_object('updated', v_updated, 'notifications', v_notifs);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_payment_bridge_ingest_batch_lookup(
    p_device_id TEXT,
    p_event_uuids TEXT[]
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_device_pk TEXT;
    v_existing JSONB := '{}'::jsonb;
BEGIN
    SELECT id::text INTO v_device_pk
    FROM public.payment_bridge_devices
    WHERE device_id = p_device_id
    LIMIT 1;

    IF p_event_uuids IS NOT NULL AND array_length(p_event_uuids, 1) IS NOT NULL THEN
        SELECT COALESCE(jsonb_object_agg(
            e.event_uuid::text,
            jsonb_build_object('id', e.id::text, 'candidate_match_status', e.candidate_match_status)
        ), '{}'::jsonb)
        INTO v_existing
        FROM public.payment_notification_events e
        WHERE e.event_uuid::text = ANY(p_event_uuids);
    END IF;

    RETURN jsonb_build_object('device_pk', v_device_pk, 'existing', v_existing);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_hostel_bulk_action_complaints(
    p_institute_id UUID,
    p_actor_id UUID,
    p_complaint_ids UUID[],
    p_action TEXT,
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_assigned_user_id UUID DEFAULT NULL,
    p_assigned_user_name TEXT DEFAULT NULL,
    p_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_cid UUID;
    v_res JSONB;
    v_results JSONB := '[]'::jsonb;
    v_new_status TEXT;
BEGIN
    FOREACH v_cid IN ARRAY p_complaint_ids LOOP
        IF p_action = 'ASSIGN' THEN
            IF p_assigned_user_id IS NULL THEN
                CONTINUE;
            END IF;
            v_res := public.fn_hostel_complaints_assign(
                p_institute_id, p_actor_id, v_cid,
                jsonb_build_object('assigned_user_id', p_assigned_user_id::text, 'assigned_user_name', p_assigned_user_name, 'notes', p_notes)
            );
            v_results := v_results || jsonb_build_array(COALESCE(v_res, '{}'::jsonb));
        ELSIF p_action = 'CHANGE_PRIORITY' THEN
            IF p_priority IS NULL OR p_priority = '' THEN
                CONTINUE;
            END IF;
            UPDATE public.hostel_complaints
            SET priority = UPPER(p_priority), updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_cid AND institute_id = p_institute_id;
            v_results := v_results || jsonb_build_array(jsonb_build_object('id', v_cid::text, 'priority', UPPER(p_priority)));
        ELSIF p_action IN ('UPDATE_STATUS', 'MARK_ACTIVE') THEN
            v_new_status := COALESCE(NULLIF(p_status, ''), CASE WHEN p_action = 'MARK_ACTIVE' THEN 'ACTIVE' ELSE 'IN_PROGRESS' END);
            v_res := public.fn_hostel_complaints_update_status(
                p_institute_id, p_actor_id, v_cid,
                jsonb_build_object('status', v_new_status, 'reason', p_notes)
            );
            v_results := v_results || jsonb_build_array(COALESCE(v_res, '{}'::jsonb));
        ELSIF p_action = 'ESCALATE' THEN
            UPDATE public.hostel_complaints
            SET escalation_level = escalation_level + 1, escalated_at = NOW(), updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_cid AND institute_id = p_institute_id;
            v_results := v_results || jsonb_build_array(jsonb_build_object('id', v_cid::text, 'escalated', TRUE));
        END IF;
    END LOOP;
    RETURN jsonb_build_object('results', v_results, 'processed', jsonb_array_length(v_results));
END;
$$;
