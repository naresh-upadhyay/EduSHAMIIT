-- Migration 046: Wave 6 Stored Procedures & N+1 Elimination (EduSHAMIIT Backend)
-- 1. SMS Gateway batch event ingest (up to 7N DB calls -> 1 atomic DB round-trip)
-- 2. Work Management bulk assignee setter (N*M nested loop -> 1 set-based statement)
-- 3. Hostel students & staff bulk action SPs (4N loops -> 1 atomic DB round-trip)

CREATE OR REPLACE FUNCTION public.fn_sms_gateway_ingest_events_batch(
    p_institute_id UUID,
    p_device_id TEXT,
    p_events JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_ev JSONB;
    v_etype TEXT;
    v_msg_uuid TEXT;
    v_sim_slot INT;
    v_sub_id INT;
    v_carrier TEXT;
    v_parts JSONB;
    v_reason TEXT;
    v_retry INT;
    v_title TEXT;
    v_desc TEXT;
    v_ev_uuid TEXT;
    v_ev_ts TEXT;
    v_mq_res JSONB;
    v_processed INT := 0;
    v_mq_broadcasts JSONB := '[]'::jsonb;
BEGIN
    FOR v_ev IN SELECT * FROM jsonb_array_elements(COALESCE(p_events, '[]'::jsonb)) LOOP
        v_processed := v_processed + 1;
        v_etype := UPPER(COALESCE(v_ev->>'event_type', ''));
        v_msg_uuid := NULLIF(v_ev->>'message_uuid', '');
        v_sim_slot := NULLIF(v_ev->>'sim_slot', '')::INT;
        v_sub_id := NULLIF(v_ev->>'subscription_id', '')::INT;
        v_carrier := v_ev->>'carrier_name';
        v_parts := CASE WHEN jsonb_typeof(v_ev->'part_statuses') = 'null' OR v_ev->'part_statuses' IS NULL
                        THEN NULL ELSE v_ev->'part_statuses' END;
        v_reason := COALESCE(NULLIF(v_ev->>'failure_reason', ''), v_ev->>'description');
        v_retry := NULLIF(v_ev->>'retry_count', '')::INT;
        v_title := LEFT(COALESCE(NULLIF(v_ev->>'title', ''), v_etype || ' (' || COALESCE(v_msg_uuid, p_device_id) || ')'), 200);
        v_desc := COALESCE(NULLIF(v_ev->>'description', ''), v_ev->>'failure_reason');
        v_ev_uuid := LEFT(NULLIF(v_ev->>'event_uuid', ''), 100);
        v_ev_ts := NULLIF(v_ev->>'event_timestamp', '');

        IF v_msg_uuid IS NOT NULL THEN
            IF v_etype = 'SMS_SUBMITTED' THEN
                UPDATE public.sms_gateway_messages
                SET status = CASE WHEN status IN ('SENT', 'DELIVERED') THEN status ELSE 'SENDING' END,
                    submitted_at = COALESCE(submitted_at, NOW()),
                    sending_sim_slot = COALESCE(v_sim_slot, sending_sim_slot),
                    sending_subscription_id = COALESCE(v_sub_id, sending_subscription_id),
                    carrier_name = COALESCE(v_carrier, carrier_name),
                    part_statuses = COALESCE(v_parts, part_statuses),
                    updated_at = NOW()
                WHERE message_uuid = v_msg_uuid;
            ELSIF v_etype = 'SMS_SENT' THEN
                UPDATE public.sms_gateway_messages
                SET status = CASE WHEN status = 'DELIVERED' THEN 'DELIVERED' ELSE 'SENT' END,
                    submitted_at = COALESCE(submitted_at, NOW()),
                    sending_sim_slot = COALESCE(v_sim_slot, sending_sim_slot),
                    sending_subscription_id = COALESCE(v_sub_id, sending_subscription_id),
                    carrier_name = COALESCE(v_carrier, carrier_name),
                    part_statuses = COALESCE(v_parts, part_statuses),
                    updated_at = NOW()
                WHERE message_uuid = v_msg_uuid;
                IF v_sub_id IS NOT NULL THEN
                    UPDATE public.sms_gateway_sims
                    SET sent_count = sent_count + 1
                    WHERE device_id = p_device_id AND subscription_id = v_sub_id;
                END IF;
            ELSIF v_etype = 'SMS_DELIVERED' THEN
                UPDATE public.sms_gateway_messages
                SET status = 'DELIVERED',
                    delivered_at = NOW(),
                    part_statuses = COALESCE(v_parts, part_statuses),
                    updated_at = NOW()
                WHERE message_uuid = v_msg_uuid;
            ELSIF v_etype = 'SMS_FAILED' THEN
                UPDATE public.sms_gateway_messages
                SET status = 'FAILED',
                    failure_reason = COALESCE(v_reason, failure_reason),
                    retry_count = COALESCE(v_retry, retry_count + 1),
                    part_statuses = COALESCE(v_parts, part_statuses),
                    updated_at = NOW()
                WHERE message_uuid = v_msg_uuid;
                IF v_sub_id IS NOT NULL THEN
                    UPDATE public.sms_gateway_sims
                    SET failed_count = failed_count + 1
                    WHERE device_id = p_device_id AND subscription_id = v_sub_id;
                END IF;
            END IF;
        END IF;

        BEGIN
            INSERT INTO public.sms_gateway_events (
                institute_id, event_uuid, event_type, title, description,
                device_id, message_uuid, sim_slot, subscription_id, event_timestamp
            ) VALUES (
                p_institute_id, COALESCE(v_ev_uuid, gen_random_uuid()::text), v_etype, v_title, v_desc,
                p_device_id, v_msg_uuid, v_sim_slot, v_sub_id, COALESCE(v_ev_ts::timestamptz, NOW())
            )
            ON CONFLICT DO NOTHING;
        EXCEPTION WHEN OTHERS THEN
            NULL;
        END;

        IF v_msg_uuid IS NOT NULL AND v_etype IN ('SMS_SUBMITTED', 'SMS_SENT', 'SMS_DELIVERED', 'SMS_FAILED') THEN
            BEGIN
                SELECT public.fn_mq_sync_sms_gateway_event(
                    v_msg_uuid, v_etype, p_device_id, v_sim_slot, v_sub_id, v_carrier, v_reason,
                    jsonb_build_object('part_statuses', COALESCE(v_parts, '[]'::jsonb), 'event_timestamp', v_ev_ts)
                ) INTO v_mq_res;
                IF jsonb_typeof(v_mq_res) = 'object' AND COALESCE((v_mq_res->>'matched')::boolean, FALSE) THEN
                    v_mq_broadcasts := v_mq_broadcasts || jsonb_build_array(jsonb_build_object(
                        'institute_id', COALESCE(v_mq_res->>'institute_id', p_institute_id::text),
                        'queue_id', v_mq_res->>'queue_id',
                        'queue_code', v_mq_res->>'queue_code',
                        'status', v_mq_res->>'status',
                        'gateway_event', v_etype
                    ));
                END IF;
            EXCEPTION WHEN OTHERS THEN
                NULL;
            END;
        END IF;
    END LOOP;

    RETURN jsonb_build_object('processed', v_processed, 'mq_broadcasts', v_mq_broadcasts);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_work_bulk_set_assignees(
    p_item_ids UUID[],
    p_assignee_ids UUID[],
    p_mode TEXT DEFAULT 'replace'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_item_ids IS NULL OR array_length(p_item_ids, 1) IS NULL THEN
        RETURN jsonb_build_object('updated', 0);
    END IF;

    IF p_mode = 'clear' THEN
        DELETE FROM public.work_item_assignees WHERE work_item_id = ANY(p_item_ids);
    ELSIF p_mode = 'add' THEN
        IF p_assignee_ids IS NOT NULL AND array_length(p_assignee_ids, 1) IS NOT NULL THEN
            INSERT INTO public.work_item_assignees (work_item_id, user_id, role_type)
            SELECT wi, uid, 'PRIMARY'
            FROM unnest(p_item_ids) AS wi
            CROSS JOIN unnest(p_assignee_ids) AS uid
            ON CONFLICT (work_item_id, user_id, role_type) DO NOTHING;
        END IF;
    ELSE
        DELETE FROM public.work_item_assignees WHERE work_item_id = ANY(p_item_ids);
        IF p_assignee_ids IS NOT NULL AND array_length(p_assignee_ids, 1) IS NOT NULL THEN
            INSERT INTO public.work_item_assignees (work_item_id, user_id, role_type)
            SELECT wi, uid, 'PRIMARY'
            FROM unnest(p_item_ids) AS wi
            CROSS JOIN unnest(p_assignee_ids) AS uid
            ON CONFLICT (work_item_id, user_id, role_type) DO NOTHING;
        END IF;
    END IF;

    UPDATE public.work_items SET updated_at = NOW() WHERE id = ANY(p_item_ids);
    RETURN jsonb_build_object('updated', COALESCE(array_length(p_item_ids, 1), 0));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_hostel_bulk_action_students(
    p_institute_id UUID,
    p_user_id UUID,
    p_admission_ids UUID[],
    p_action TEXT,
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_adm_id UUID;
    v_res JSONB;
    v_processed INT := 0;
    v_skipped INT := 0;
    v_errors JSONB := '[]'::jsonb;
BEGIN
    FOREACH v_adm_id IN ARRAY p_admission_ids LOOP
        BEGIN
            IF p_action = 'RELEASE_BED' THEN
                v_res := COALESCE(public.fn_hostel_release_bed(
                    p_institute_id, p_user_id,
                    jsonb_build_object('admission_id', v_adm_id::text, 'reason', COALESCE(p_reason, 'Bulk bed release'))
                ), '{}'::jsonb);
                IF COALESCE((v_res->>'success')::boolean, FALSE) THEN
                    v_processed := v_processed + 1;
                ELSE
                    v_skipped := v_skipped + 1;
                    v_errors := v_errors || jsonb_build_array(COALESCE(v_res->>'message', 'Skipped ' || v_adm_id::text));
                END IF;
            ELSIF p_action = 'CHECKOUT' THEN
                v_res := COALESCE(public.fn_hostel_checkout_student(
                    p_institute_id, p_user_id,
                    jsonb_build_object('admission_id', v_adm_id::text, 'reason', COALESCE(p_reason, 'Bulk checkout'))
                ), '{}'::jsonb);
                IF COALESCE((v_res->>'success')::boolean, FALSE) THEN
                    v_processed := v_processed + 1;
                ELSE
                    v_skipped := v_skipped + 1;
                    v_errors := v_errors || jsonb_build_array(COALESCE(v_res->>'message', 'Skipped ' || v_adm_id::text));
                END IF;
            ELSIF p_action = 'MARK_ON_LEAVE' THEN
                UPDATE public.hostel_admissions
                SET admission_status = 'ON_LEAVE', updated_at = NOW()
                WHERE id = v_adm_id AND institute_id = p_institute_id AND deleted_at IS NULL AND admission_status = 'ACTIVE';
                IF FOUND THEN v_processed := v_processed + 1; ELSE v_skipped := v_skipped + 1; END IF;
            ELSIF p_action = 'MARK_ACTIVE' THEN
                UPDATE public.hostel_admissions
                SET admission_status = 'ACTIVE', updated_at = NOW()
                WHERE id = v_adm_id AND institute_id = p_institute_id AND deleted_at IS NULL AND admission_status IN ('ON_LEAVE', 'AWAITING_ALLOCATION');
                IF FOUND THEN v_processed := v_processed + 1; ELSE v_skipped := v_skipped + 1; END IF;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_skipped := v_skipped + 1;
            v_errors := v_errors || jsonb_build_array(SQLERRM);
        END;
    END LOOP;
    RETURN jsonb_build_object('processed', v_processed, 'skipped', v_skipped, 'errors', v_errors);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_hostel_bulk_action_staff(
    p_institute_id UUID,
    p_user_id UUID,
    p_assignment_ids UUID[],
    p_action TEXT,
    p_new_hostel_id UUID DEFAULT NULL,
    p_new_area_text TEXT DEFAULT NULL,
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_aid UUID;
    v_res JSONB;
    v_success INT := 0;
    v_errors JSONB := '[]'::jsonb;
BEGIN
    FOREACH v_aid IN ARRAY p_assignment_ids LOOP
        BEGIN
            IF p_action = 'MARK_ACTIVE' THEN
                v_res := COALESCE(public.fn_hostel_update_staff_assignment(
                    p_institute_id, p_user_id,
                    jsonb_build_object('assignment_id', v_aid::text, 'assignment_status', 'ACTIVE', 'duty_status', 'ON_DUTY')
                ), '{}'::jsonb);
                IF COALESCE((v_res->>'success')::boolean, FALSE) THEN v_success := v_success + 1; END IF;
            ELSIF p_action = 'MARK_ON_LEAVE' THEN
                v_res := COALESCE(public.fn_hostel_update_staff_assignment(
                    p_institute_id, p_user_id,
                    jsonb_build_object('assignment_id', v_aid::text, 'assignment_status', 'ON_LEAVE', 'duty_status', 'ON_LEAVE')
                ), '{}'::jsonb);
                IF COALESCE((v_res->>'success')::boolean, FALSE) THEN v_success := v_success + 1; END IF;
            ELSIF p_action = 'TRANSFER' THEN
                v_res := COALESCE(public.fn_hostel_transfer_staff(
                    p_institute_id, p_user_id,
                    jsonb_build_object('assignment_id', v_aid::text, 'new_hostel_id', p_new_hostel_id::text, 'new_area_text', COALESCE(p_new_area_text, 'Overall'), 'reason', COALESCE(p_reason, 'Bulk Transfer'))
                ), '{}'::jsonb);
                IF COALESCE((v_res->>'success')::boolean, FALSE) THEN v_success := v_success + 1; END IF;
            ELSIF p_action = 'END' THEN
                v_res := COALESCE(public.fn_hostel_end_staff_assignment(
                    p_institute_id, p_user_id,
                    jsonb_build_object('assignment_id', v_aid::text, 'reason', COALESCE(p_reason, 'Bulk End Assignment'))
                ), '{}'::jsonb);
                IF COALESCE((v_res->>'success')::boolean, FALSE) THEN v_success := v_success + 1; END IF;
            ELSE
                v_errors := v_errors || jsonb_build_array('Unknown action: ' || p_action);
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_errors := v_errors || jsonb_build_array('Assignment ' || v_aid::text || ': ' || SQLERRM);
        END;
    END LOOP;
    RETURN jsonb_build_object('processed_count', v_success, 'errors', v_errors);
END;
$$;
