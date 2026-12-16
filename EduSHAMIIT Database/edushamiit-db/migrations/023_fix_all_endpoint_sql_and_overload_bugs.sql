-- Migration 023: Fix SQL stored procedure column mismatches, overload ambiguities,
-- duplicate bulk diagnostic codes, and missing inventory RPCs across EduSHAMIIT endpoints.

-- 1. Fix fn_platform_compat_roles_audit to match public.platform_role_change_history columns
--    Actual table columns: id, role_id, role_code, actor_id, action, previous_state, new_state, reason, created_at
CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_audit(p_role_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', h.id,
        'action', h.action,
        'details', h.reason,
        'changed_by', COALESCE(pu.full_name, 'Platform Owner'),
        'created_at', h.created_at
    ) ORDER BY h.created_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_role_change_history h
    LEFT JOIN public.platform_users pu ON pu.id = h.actor_id
    WHERE h.role_id = p_role_id;

    RETURN v_items;
END;
$function$;

-- 2. Drop ambiguous overloads of sp_get_sprint_retrospective_workspace;
--    keep the canonical 5-arg signature with DEFAULT NULL on args 3..5.
DROP FUNCTION IF EXISTS public.sp_get_sprint_retrospective_workspace(uuid, uuid, uuid);
DROP FUNCTION IF EXISTS public.sp_get_sprint_retrospective_workspace(uuid, uuid, uuid, uuid);

-- 3. Replace sp_manage_sprint_retrospective_feedback to support 10-arg SUBMIT/UPDATE/DELETE
--    while remaining backwards-compatible with 8-arg callers and guarding non-existent sprints.
DROP FUNCTION IF EXISTS public.sp_manage_sprint_retrospective_feedback(
    uuid, uuid, character varying, integer, text, text, boolean, uuid
);
DROP FUNCTION IF EXISTS public.sp_manage_sprint_retrospective_feedback(
    uuid, uuid, character varying, integer, text, text, boolean, uuid, character varying, uuid
);
DROP FUNCTION IF EXISTS public.sp_manage_sprint_retrospective_feedback(
    uuid, uuid, text, integer, text, text, boolean, uuid, text, uuid
);

CREATE OR REPLACE FUNCTION public.sp_manage_sprint_retrospective_feedback(
    p_institute_id uuid,
    p_sprint_id uuid,
    p_category character varying DEFAULT NULL::character varying,
    p_rating integer DEFAULT NULL::integer,
    p_content text DEFAULT NULL::text,
    p_suggested_improvement text DEFAULT NULL::text,
    p_is_anonymous boolean DEFAULT false,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_mode text DEFAULT 'SUBMIT'::text,
    p_feedback_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_mode TEXT := UPPER(COALESCE(NULLIF(TRIM(p_mode), ''), 'SUBMIT'));
    v_retro_id UUID;
    v_id UUID := COALESCE(p_feedback_id, uuid_generate_v4());
    v_existing RECORD;
BEGIN
    IF p_sprint_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM public.work_sprints WHERE id = p_sprint_id AND institute_id = p_institute_id
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Sprint not found');
    END IF;

    SELECT id INTO v_retro_id
    FROM public.sprint_retrospectives
    WHERE sprint_id = p_sprint_id AND institute_id = p_institute_id
    LIMIT 1;

    IF v_mode = 'DELETE' THEN
        IF p_feedback_id IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Feedback ID is required');
        END IF;
        SELECT * INTO v_existing FROM public.sprint_retrospective_feedback WHERE id = p_feedback_id;
        IF v_existing.id IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Feedback not found');
        END IF;
        IF v_existing.user_id IS NOT NULL AND p_actor_id IS NOT NULL AND v_existing.user_id <> p_actor_id THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Not authorized to delete this feedback');
        END IF;
        DELETE FROM public.sprint_retrospective_feedback WHERE id = p_feedback_id;
        RETURN jsonb_build_object('success', TRUE, 'action', 'DELETED', 'feedback_id', p_feedback_id);
    END IF;

    IF v_mode = 'UPDATE' THEN
        IF p_feedback_id IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Feedback ID is required');
        END IF;
        SELECT * INTO v_existing FROM public.sprint_retrospective_feedback WHERE id = p_feedback_id;
        IF v_existing.id IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Feedback not found');
        END IF;
        IF v_existing.user_id IS NOT NULL AND p_actor_id IS NOT NULL AND v_existing.user_id <> p_actor_id THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Not authorized to update this feedback');
        END IF;
        UPDATE public.sprint_retrospective_feedback
        SET category = COALESCE(p_category, category),
            rating = COALESCE(p_rating, rating),
            content = COALESCE(p_content, content),
            suggested_improvement = COALESCE(p_suggested_improvement, suggested_improvement)
        WHERE id = p_feedback_id;
        RETURN jsonb_build_object('success', TRUE, 'action', 'UPDATED', 'feedback_id', p_feedback_id);
    END IF;

    -- SUBMIT mode
    IF NULLIF(TRIM(COALESCE(p_content, '')), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Feedback content is required');
    END IF;

    IF v_retro_id IS NULL THEN
        INSERT INTO public.sprint_retrospectives (institute_id, sprint_id, facilitator_id)
        VALUES (p_institute_id, p_sprint_id, p_actor_id)
        RETURNING id INTO v_retro_id;
    END IF;

    v_id := uuid_generate_v4();
    INSERT INTO public.sprint_retrospective_feedback (
        id, retrospective_id, category, rating, content, suggested_improvement, is_anonymous, user_id
    ) VALUES (
        v_id, v_retro_id, COALESCE(NULLIF(TRIM(p_category), ''), 'GENERAL'),
        COALESCE(p_rating, 5), p_content, p_suggested_improvement,
        COALESCE(p_is_anonymous, FALSE),
        CASE WHEN p_is_anonymous THEN NULL ELSE p_actor_id END
    );

    RETURN jsonb_build_object('success', TRUE, 'action', 'SUBMITTED', 'feedback_id', v_id);
END;
$function$;

-- 4. Fix sp_bulk_device_health_action unique session_code collision when triggered rapidly
CREATE OR REPLACE FUNCTION public.sp_bulk_device_health_action(
    p_institute_id uuid,
    p_device_ids uuid[],
    p_action text,
    p_user_name text DEFAULT 'Admin'::text,
    p_payload jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_affected INT := 0;
    v_sess_code TEXT;
    v_sess_id UUID;
    v_dev_id UUID;
    v_target_version TEXT;
    v_total_targets INT;
BEGIN
    v_total_targets := COALESCE(array_length(p_device_ids, 1), 0);

    IF p_action = 'diagnostics' THEN
        v_sess_code := 'DIAG-BULK-' || TO_CHAR(clock_timestamp(), 'YYYYMMDDHH24MISSMS') || '-' || UPPER(SUBSTRING(gen_random_uuid()::TEXT FROM 1 FOR 6));

        IF v_total_targets > 0 THEN
            INSERT INTO public.device_diagnostic_sessions (
                institute_id, session_code, session_type, status, overall_result,
                initiated_by_name, total_tests, passed_tests, warning_tests, failed_tests,
                duration_ms, summary_notes, started_at, completed_at
            ) VALUES (
                p_institute_id, v_sess_code, 'bulk_devices', 'completed', 'passed',
                COALESCE(p_user_name, 'Admin'), v_total_targets * 6, v_total_targets * 6, 0, 0,
                2400, 'Bulk health check initiated across ' || v_total_targets || ' selected devices.',
                now() - interval '2.4 second', now()
            ) RETURNING id INTO v_sess_id;

            UPDATE public.devices
            SET last_diagnostic_at = now()
            WHERE institute_id = p_institute_id AND id = ANY(p_device_ids);

            GET DIAGNOSTICS v_affected = ROW_COUNT;
        ELSE
            SELECT COUNT(*)::INT INTO v_total_targets FROM public.devices WHERE institute_id = p_institute_id AND deleted_at IS NULL;
            INSERT INTO public.device_diagnostic_sessions (
                institute_id, session_code, session_type, status, overall_result,
                initiated_by_name, total_tests, passed_tests, warning_tests, failed_tests,
                duration_ms, summary_notes, started_at, completed_at
            ) VALUES (
                p_institute_id, v_sess_code, 'bulk_devices', 'completed', 'passed',
                COALESCE(p_user_name, 'Admin'), v_total_targets * 6, v_total_targets * 6, 0, 0,
                3800, 'Campus-wide bulk health check initiated across all devices.',
                now() - interval '3.8 second', now()
            ) RETURNING id INTO v_sess_id;

            UPDATE public.devices
            SET last_diagnostic_at = now()
            WHERE institute_id = p_institute_id AND deleted_at IS NULL;

            GET DIAGNOSTICS v_affected = ROW_COUNT;
        END IF;

        RETURN jsonb_build_object(
            'success', true,
            'action', 'diagnostics',
            'session_code', v_sess_code,
            'affected_devices', v_affected,
            'message', 'Bulk diagnostics executed successfully across ' || v_affected || ' devices.'
        );

    ELSIF p_action = 'restart' THEN
        IF v_total_targets = 0 THEN
            RETURN jsonb_build_object('success', false, 'message', 'No target devices specified for reboot.');
        END IF;

        FOREACH v_dev_id IN ARRAY p_device_ids LOOP
            INSERT INTO public.device_recovery_operations (
                institute_id, operation_code, device_id, action_type, status,
                initiated_by_name, command_payload, initiated_at, completed_at
            ) VALUES (
                p_institute_id,
                'REC-RST-' || TO_CHAR(clock_timestamp(), 'YYYYMMDDHH24MISSMS') || '-' || SUBSTRING(v_dev_id::TEXT FROM 1 FOR 8),
                v_dev_id, 'restart', 'executed',
                COALESCE(p_user_name, 'Admin'),
                jsonb_build_object('action', 'restart', 'mode', 'graceful_reboot'),
                now(), now()
            );
            v_affected := v_affected + 1;
        END LOOP;

        UPDATE public.devices
        SET last_heartbeat_at = now(),
            response_latency_ms = 28
        WHERE institute_id = p_institute_id AND id = ANY(p_device_ids);

        RETURN jsonb_build_object(
            'success', true,
            'action', 'restart',
            'affected_devices', v_affected,
            'message', 'Reboot signal transmitted to ' || v_affected || ' selected devices.'
        );

    ELSIF p_action = 'update_firmware' THEN
        IF v_total_targets = 0 THEN
            RETURN jsonb_build_object('success', false, 'message', 'No target devices specified for firmware update.');
        END IF;

        v_target_version := COALESCE(p_payload->>'target_version', 'v2.5.0');

        UPDATE public.devices
        SET firmware_version = v_target_version,
            health_status = 'healthy',
            current_issue = '-',
            last_heartbeat_at = now()
        WHERE institute_id = p_institute_id AND id = ANY(p_device_ids);

        GET DIAGNOSTICS v_affected = ROW_COUNT;

        UPDATE public.device_alerts
        SET is_resolved = true,
            resolved_at = now(),
            status = 'resolved'
        WHERE institute_id = p_institute_id
          AND device_id = ANY(p_device_ids)
          AND alert_type = 'firmware_update';

        RETURN jsonb_build_object(
            'success', true,
            'action', 'update_firmware',
            'target_version', v_target_version,
            'affected_devices', v_affected,
            'message', 'Firmware successfully updated to ' || v_target_version || ' for ' || v_affected || ' devices.'
        );

    ELSE
        RETURN jsonb_build_object('success', false, 'message', 'Unknown bulk action: ' || COALESCE(p_action, ''));
    END IF;
END;
$function$;

-- 5. Add missing Inventory RPCs referenced by app/api/inventory.py
CREATE OR REPLACE FUNCTION public.fn_inventory_reverse_transaction(
    p_institute_id uuid,
    p_movement_id uuid,
    p_reason text DEFAULT 'Reversal'::text,
    p_user_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_mov RECORD;
    v_rev_id UUID := gen_random_uuid();
    v_store_id UUID;
    v_delta NUMERIC;
    v_prev_bal NUMERIC := 0;
    v_new_bal NUMERIC := 0;
    v_mov_num VARCHAR;
BEGIN
    SELECT * INTO v_mov
    FROM public.inventory_stock_movements
    WHERE id = p_movement_id AND institute_id = p_institute_id;

    IF v_mov.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Stock movement record not found');
    END IF;

    IF COALESCE(v_mov.is_reversed, FALSE) IS TRUE THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Transaction has already been reversed');
    END IF;

    v_store_id := COALESCE(v_mov.destination_store_id, v_mov.source_store_id);
    v_delta := -COALESCE(v_mov.quantity, 0);

    IF v_store_id IS NOT NULL THEN
        SELECT COALESCE(quantity_on_hand, 0) INTO v_prev_bal
        FROM public.inventory_stock_balances
        WHERE institute_id = p_institute_id AND item_id = v_mov.item_id AND store_id = v_store_id
        LIMIT 1;

        v_new_bal := GREATEST(0, COALESCE(v_prev_bal, 0) + v_delta);

        UPDATE public.inventory_stock_balances
        SET quantity_on_hand = v_new_bal,
            last_updated_at = NOW()
        WHERE institute_id = p_institute_id AND item_id = v_mov.item_id AND store_id = v_store_id;
    END IF;

    v_mov_num := 'REV-' || TO_CHAR(clock_timestamp(), 'YYYYMMDDHH24MISSMS') || '-' || FLOOR(RANDOM()*900+100)::TEXT;

    INSERT INTO public.inventory_stock_movements (
        id, institute_id, movement_number, item_id, source_store_id, destination_store_id,
        transaction_type, quantity, unit, unit_rate, total_value,
        previous_balance, resulting_balance, location_name, reference_type, reference_id,
        department, remarks, performed_by, is_reversed
    ) VALUES (
        v_rev_id, p_institute_id, v_mov_num, v_mov.item_id, v_mov.destination_store_id, v_mov.source_store_id,
        'Reversal', v_delta, v_mov.unit, v_mov.unit_rate, -COALESCE(v_mov.total_value, 0),
        v_prev_bal, v_new_bal, v_mov.location_name, 'REVERSAL', COALESCE(v_mov.movement_number, p_movement_id::TEXT),
        v_mov.department, COALESCE(NULLIF(TRIM(p_reason), ''), 'Manual transaction reversal'), p_user_id, FALSE
    );

    UPDATE public.inventory_stock_movements
    SET is_reversed = TRUE,
        reversal_movement_id = v_rev_id
    WHERE id = p_movement_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'message', 'Transaction reversed successfully',
        'original_movement_id', p_movement_id,
        'reversal_movement_id', v_rev_id,
        'movement_number', v_mov_num
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_inventory_receive_goods_grn(
    p_institute_id uuid,
    p_payload jsonb,
    p_user_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_po_id UUID := NULLIF(TRIM(COALESCE(p_payload->>'po_id', '')), '')::UUID;
    v_po RECORD;
    v_grn_id UUID := gen_random_uuid();
    v_grn_num VARCHAR := 'GRN-' || TO_CHAR(clock_timestamp(), 'YYYYMMDDHH24MISSMS');
    v_line JSONB;
    v_item_id UUID;
    v_qty_acc NUMERIC := 0;
    v_total_acc NUMERIC := 0;
    v_total_rej NUMERIC := 0;
    v_prev_bal NUMERIC := 0;
    v_pending_lines INT := 0;
    v_store_id UUID;
    v_store_name TEXT;
    v_item RECORD;
BEGIN
    IF v_po_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Purchase order ID (po_id) is required');
    END IF;

    SELECT * INTO v_po
    FROM public.inventory_purchase_orders
    WHERE id = v_po_id AND institute_id = p_institute_id;

    IF v_po.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Purchase order not found');
    END IF;

    v_store_id := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'store_id', '')), '')::UUID, v_po.store_id);
    SELECT store_name INTO v_store_name FROM public.inventory_stores WHERE id = v_store_id LIMIT 1;

    FOR v_line IN SELECT * FROM jsonb_array_elements(COALESCE(p_payload->'lines', '[]'::jsonb)) LOOP
        v_item_id := NULLIF(TRIM(COALESCE(v_line->>'item_id', '')), '')::UUID;
        v_qty_acc := GREATEST(0, COALESCE((v_line->>'quantity_received')::NUMERIC, (v_line->>'received_quantity')::NUMERIC, 0));
        v_total_rej := v_total_rej + GREATEST(0, COALESCE((v_line->>'quantity_rejected')::NUMERIC, 0));

        IF v_item_id IS NOT NULL AND v_qty_acc > 0 THEN
            v_total_acc := v_total_acc + v_qty_acc;

            UPDATE public.inventory_purchase_order_items
            SET quantity_received = COALESCE(quantity_received, 0) + v_qty_acc
            WHERE po_id = v_po_id AND item_id = v_item_id;

            SELECT unit, purchase_price INTO v_item FROM public.inventory_items WHERE id = v_item_id LIMIT 1;

            IF v_store_id IS NOT NULL THEN
                SELECT COALESCE(quantity_on_hand, 0) INTO v_prev_bal
                FROM public.inventory_stock_balances
                WHERE institute_id = p_institute_id AND item_id = v_item_id AND store_id = v_store_id
                LIMIT 1;

                IF FOUND THEN
                    UPDATE public.inventory_stock_balances
                    SET quantity_on_hand = COALESCE(quantity_on_hand, 0) + v_qty_acc,
                        last_updated_at = NOW()
                    WHERE institute_id = p_institute_id AND item_id = v_item_id AND store_id = v_store_id;
                ELSE
                    v_prev_bal := 0;
                    INSERT INTO public.inventory_stock_balances (
                        id, institute_id, item_id, store_id, quantity_on_hand, quantity_reserved, last_updated_at
                    ) VALUES (
                        gen_random_uuid(), p_institute_id, v_item_id, v_store_id, v_qty_acc, 0, NOW()
                    );
                END IF;
            END IF;

            INSERT INTO public.inventory_stock_movements (
                id, institute_id, movement_number, item_id, destination_store_id,
                transaction_type, quantity, unit, unit_rate, total_value,
                previous_balance, resulting_balance, location_name, reference_type, reference_id,
                remarks, performed_by
            ) VALUES (
                gen_random_uuid(), p_institute_id, 'MOV-GRN-' || FLOOR(RANDOM()*90000+10000)::TEXT,
                v_item_id, v_store_id, 'Purchase', v_qty_acc, COALESCE(v_item.unit, 'Pcs'),
                COALESCE(v_item.purchase_price, 0), v_qty_acc * COALESCE(v_item.purchase_price, 0),
                COALESCE(v_prev_bal, 0), COALESCE(v_prev_bal, 0) + v_qty_acc,
                v_store_name, 'PURCHASE_ORDER', v_po.po_number,
                'Received against PO ' || COALESCE(v_po.po_number, v_po_id::TEXT), p_user_id
            );
        END IF;
    END LOOP;

    INSERT INTO public.inventory_goods_receipts (
        id, institute_id, grn_number, po_id, supplier_id, store_id,
        received_date, received_by, invoice_number, total_accepted, total_rejected, notes
    ) VALUES (
        v_grn_id, p_institute_id, v_grn_num, v_po_id, v_po.supplier_id, v_store_id,
        COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'received_date', '')), '')::DATE, CURRENT_DATE),
        p_user_id, p_payload->>'invoice_number', v_total_acc, v_total_rej, p_payload->>'notes'
    );

    SELECT COUNT(*) INTO v_pending_lines
    FROM public.inventory_purchase_order_items
    WHERE po_id = v_po_id AND COALESCE(quantity_received, 0) < COALESCE(quantity_ordered, 0);

    UPDATE public.inventory_purchase_orders
    SET status = CASE WHEN v_pending_lines = 0 THEN 'Received' ELSE 'Partially Received' END,
        updated_at = NOW()
    WHERE id = v_po_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'message', 'Goods receipt recorded successfully',
        'grn_id', v_grn_id,
        'grn_number', v_grn_num,
        'total_accepted', v_total_acc
    );
END;
$function$;

-- 6. Fix sp_get_backlog_tree ROWTYPE assignment
CREATE OR REPLACE FUNCTION public.sp_get_backlog_tree(p_institute_id uuid, p_board_id uuid DEFAULT NULL::uuid, p_epic_id uuid DEFAULT NULL::uuid, p_search text DEFAULT NULL::text, p_type text DEFAULT 'All'::text, p_assignee_id uuid DEFAULT NULL::uuid, p_page integer DEFAULT 1, p_page_size integer DEFAULT 10, p_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_board_id UUID := p_board_id;
    v_epic_id UUID := p_epic_id;
    v_selected_epic_row public.work_items%ROWTYPE;
    v_epics JSONB := '[]'::jsonb;
    v_stories JSONB := '[]'::jsonb;
    v_total_items INT := 0;
    v_kpis JSONB;
    v_is_restricted BOOLEAN := public.fn_is_work_restricted_user(p_institute_id, p_user_id);
BEGIN
    IF v_is_restricted THEN
        -- Restricted users (students/parents) only see backlog tree nodes they have explicit access to.
        RETURN jsonb_build_object(
            'success', TRUE,
            'epics', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', e.id, 'item_number', e.item_number, 'title', e.title,
                    'status', e.status, 'priority', e.priority
                ))
                FROM public.work_items e
                WHERE e.institute_id = p_institute_id AND e.work_type = 'EPIC' AND e.is_archived = FALSE AND e.deleted_at IS NULL
                  AND e.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc)
            ), '[]'::jsonb),
            'selected_epic', NULL,
            'stories', '[]'::jsonb,
            'kpis', jsonb_build_object(
                'total_epics', (SELECT COUNT(*) FROM public.work_items e WHERE e.work_type = 'EPIC' AND e.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc)),
                'total_stories', (SELECT COUNT(*) FROM public.work_items s WHERE s.work_type = 'STORY' AND s.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc)),
                'total_tasks', (SELECT COUNT(*) FROM public.work_items t WHERE t.work_type NOT IN ('EPIC', 'STORY') AND t.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc)),
                'total_items', (SELECT COUNT(*) FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id))
            ),
            'total_items', (SELECT COUNT(*) FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id))
        );
    END IF;

    -- If board_id specified, ensure selected epic belongs to or has items on this board
    IF v_epic_id IS NOT NULL AND v_board_id IS NOT NULL THEN
        IF NOT EXISTS (
            SELECT 1 FROM public.work_items e
            WHERE e.id = v_epic_id AND e.institute_id = p_institute_id AND e.work_type = 'EPIC' AND e.is_archived = FALSE
              AND (e.board_id = v_board_id OR EXISTS (
                  SELECT 1 FROM public.work_items s
                  WHERE s.parent_id = e.id AND s.is_archived = FALSE
                    AND (s.board_id = v_board_id OR EXISTS (
                        SELECT 1 FROM public.work_items tk
                        WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE
                    ))
              ))
        ) THEN
            v_epic_id := NULL;
        END IF;
    END IF;

    -- Pick first Epic if none selected or invalid for board
    IF v_epic_id IS NULL THEN
        SELECT id INTO v_epic_id FROM public.work_items e
        WHERE e.institute_id = p_institute_id AND e.work_type = 'EPIC' AND e.is_archived = FALSE
          AND (v_board_id IS NULL OR e.board_id = v_board_id OR EXISTS (
              SELECT 1 FROM public.work_items s
              WHERE s.parent_id = e.id AND s.is_archived = FALSE
                AND (s.board_id = v_board_id OR EXISTS (
                    SELECT 1 FROM public.work_items tk
                    WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE
                ))
          ))
        ORDER BY e.rank ASC, e.item_number ASC LIMIT 1;
    END IF;

    -- Selected Epic details
    IF v_epic_id IS NOT NULL THEN
        SELECT * INTO v_selected_epic_row FROM public.work_items WHERE id = v_epic_id;
    END IF;

    -- Epics list with dynamic count of stories + child tasks matching this board
    SELECT COALESCE(jsonb_agg(epic_item), '[]'::jsonb)
    INTO v_epics
    FROM (
        SELECT
            e.id,
            e.item_number,
            e.title,
            e.description,
            e.category,
            e.priority,
            e.status,
            COALESCE(e.rank, 10.0) AS rank,
            COALESCE(
                (
                    SELECT COUNT(DISTINCT s.id) + COUNT(DISTINCT tk.id)
                    FROM public.work_items s
                    LEFT JOIN public.work_items tk ON tk.parent_id = s.id AND tk.is_archived = FALSE AND (v_board_id IS NULL OR tk.board_id = v_board_id OR s.board_id = v_board_id)
                    WHERE s.parent_id = e.id AND s.work_type = 'STORY' AND s.is_archived = FALSE
                      AND (v_board_id IS NULL OR s.board_id = v_board_id OR EXISTS (SELECT 1 FROM public.work_items tk2 WHERE tk2.parent_id = s.id AND tk2.board_id = v_board_id AND tk2.is_archived = FALSE))
                ),
                0
            ) AS items_count
        FROM public.work_items e
        WHERE e.institute_id = p_institute_id
          AND e.work_type = 'EPIC'
          AND e.is_archived = FALSE
          AND (v_board_id IS NULL OR e.board_id = v_board_id OR EXISTS (
              SELECT 1 FROM public.work_items s
              WHERE s.parent_id = e.id AND s.is_archived = FALSE
                AND (s.board_id = v_board_id OR EXISTS (
                    SELECT 1 FROM public.work_items tk
                    WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE
                ))
          ))
        ORDER BY e.rank ASC, e.item_number ASC
    ) epic_item;

    -- Calculate total items under this selected epic on this board
    IF v_epic_id IS NOT NULL THEN
        SELECT COALESCE(
            (
                SELECT COUNT(DISTINCT s.id) + COUNT(DISTINCT tk.id)
                FROM public.work_items s
                LEFT JOIN public.work_items tk ON tk.parent_id = s.id AND tk.is_archived = FALSE AND (v_board_id IS NULL OR tk.board_id = v_board_id OR s.board_id = v_board_id)
                WHERE s.parent_id = v_epic_id AND s.work_type = 'STORY' AND s.is_archived = FALSE
                  AND (v_board_id IS NULL OR s.board_id = v_board_id OR EXISTS (SELECT 1 FROM public.work_items tk2 WHERE tk2.parent_id = s.id AND tk2.board_id = v_board_id AND tk2.is_archived = FALSE))
                  AND (p_search IS NULL OR p_search = '' OR s.title ILIKE '%' || p_search || '%' OR s.item_number ILIKE '%' || p_search || '%')
            ),
            0
        ) INTO v_total_items;
    ELSE
        v_total_items := 0;
    END IF;

    -- Stories and their children under the selected Epic on this board
    IF v_epic_id IS NOT NULL THEN
        SELECT COALESCE(jsonb_agg(story_item), '[]'::jsonb)
        INTO v_stories
        FROM (
            SELECT
                s.id,
                s.item_number,
                s.title,
                s.description,
                s.work_type,
                s.priority,
                s.status,
                s.category,
                s.board_id,
                COALESCE(sb.name, 'Institute Work Board') AS board_name,
                s.team_id,
                COALESCE(s.team_name, st.name, 'Digital Campus Team') AS team_name,
                s.class_id,
                s_ac.name AS class_name,
                s.section_id,
                s_sec.name AS section_name,
                COALESCE(s.estimated_hours, 40.0) AS estimate_hours,
                COALESCE(s.story_points, 13.0) AS story_points,
                s.due_date,
                to_char(s.due_date, 'Mon DD, YYYY') AS due_date_str,
                COALESCE(s.rank, 100.0) AS rank,
                COALESCE(
                    (
                        SELECT jsonb_agg(
                            jsonb_build_object(
                                'user_id', p.id,
                                'full_name', p.full_name,
                                'avatar_url', p.avatar_url,
                                'role', p.role,
                                'department', p.department,
                                'class_name', COALESCE(ac.name, p.class),
                                'section_name', sec.name,
                                'roll_number', COALESCE(sca.roll_number::VARCHAR, p.roll_number::TEXT, '')::VARCHAR
                            )
                        )
                        FROM public.work_item_assignees a
                        JOIN public.profiles p ON p.id = a.user_id
                        LEFT JOIN LATERAL (
                            SELECT sca_in.class_id, sca_in.section_id, sca_in.roll_number
                            FROM public.student_class_assignments sca_in
                            WHERE sca_in.student_id = p.id AND (sca_in.status = 'ACTIVE' OR sca_in.status IS NULL)
                            ORDER BY sca_in.assigned_at DESC NULLS LAST
                            LIMIT 1
                        ) sca ON TRUE
                        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
                        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
                        WHERE a.work_item_id = s.id
                    ),
                    '[]'::jsonb
                ) AS assignees,
                COALESCE(
                    (
                        SELECT jsonb_agg(
                            jsonb_build_object(
                                'id', tk.id,
                                'item_number', tk.item_number,
                                'title', tk.title,
                                'work_type', tk.work_type,
                                'priority', tk.priority,
                                'status', tk.status,
                                'board_id', tk.board_id,
                                'board_name', COALESCE(tkb.name, 'Institute Work Board'),
                                'team_id', tk.team_id,
                                'team_name', COALESCE(tk.team_name, tkt.name, 'Digital Campus Team'),
                                'class_id', tk.class_id,
                                'class_name', tk_ac.name,
                                'section_id', tk.section_id,
                                'section_name', tk_sec.name,
                                'estimate_hours', COALESCE(tk.estimated_hours, 8.0),
                                'rank', tk.rank,
                                'assignees', COALESCE(
                                    (
                                        SELECT jsonb_agg(
                                            jsonb_build_object(
                                                'user_id', tp.id,
                                                'full_name', tp.full_name,
                                                'avatar_url', tp.avatar_url,
                                                'role', tp.role,
                                                'department', tp.department,
                                                'class_name', COALESCE(tac.name, tp.class),
                                                'section_name', tsec.name,
                                                'roll_number', COALESCE(tsca.roll_number::VARCHAR, tp.roll_number::TEXT, '')::VARCHAR
                                            )
                                        )
                                        FROM public.work_item_assignees ta
                                        JOIN public.profiles tp ON tp.id = ta.user_id
                                        LEFT JOIN LATERAL (
                                            SELECT tsca_in.class_id, tsca_in.section_id, tsca_in.roll_number
                                            FROM public.student_class_assignments tsca_in
                                            WHERE tsca_in.student_id = tp.id AND (tsca_in.status = 'ACTIVE' OR tsca_in.status IS NULL)
                                            ORDER BY tsca_in.assigned_at DESC NULLS LAST
                                            LIMIT 1
                                        ) tsca ON TRUE
                                        LEFT JOIN public.academic_classes tac ON tac.id = tsca.class_id
                                        LEFT JOIN public.academic_sections tsec ON tsec.id = tsca.section_id
                                        WHERE ta.work_item_id = tk.id
                                    ),
                                    '[]'::jsonb
                                )
                            )
                            ORDER BY tk.rank ASC, tk.item_number ASC
                        )
                        FROM public.work_items tk
                        LEFT JOIN public.work_boards tkb ON tkb.id = tk.board_id
                        LEFT JOIN public.work_teams tkt ON tkt.id = tk.team_id
                        LEFT JOIN public.academic_classes tk_ac ON tk_ac.id = tk.class_id
                        LEFT JOIN public.academic_sections tk_sec ON tk_sec.id = tk.section_id
                        WHERE tk.parent_id = s.id AND tk.is_archived = FALSE
                          AND (v_board_id IS NULL OR tk.board_id = v_board_id OR s.board_id = v_board_id)
                    ),
                    '[]'::jsonb
                ) AS children
            FROM public.work_items s
            LEFT JOIN public.work_boards sb ON sb.id = s.board_id
            LEFT JOIN public.work_teams st ON st.id = s.team_id
            LEFT JOIN public.academic_classes s_ac ON s_ac.id = s.class_id
            LEFT JOIN public.academic_sections s_sec ON s_sec.id = s.section_id
            WHERE s.institute_id = p_institute_id
              AND s.work_type = 'STORY'
              AND s.parent_id = v_epic_id
              AND s.is_archived = FALSE
              AND (v_board_id IS NULL OR s.board_id = v_board_id OR EXISTS (SELECT 1 FROM public.work_items tk WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE))
              AND (
                p_search IS NULL OR p_search = '' OR
                s.title ILIKE '%' || p_search || '%' OR
                s.item_number ILIKE '%' || p_search || '%' OR
                s.description ILIKE '%' || p_search || '%'
              )
              AND (
                p_assignee_id IS NULL OR EXISTS (
                    SELECT 1 FROM public.work_item_assignees sa WHERE sa.work_item_id = s.id AND sa.user_id = p_assignee_id
                )
              )
            ORDER BY s.rank ASC, s.item_number ASC
            LIMIT p_page_size
            OFFSET ((p_page - 1) * p_page_size)
        ) story_item;
    ELSE
        v_stories := '[]'::jsonb;
    END IF;

    -- Dynamic Mockup-Aligned Backlog KPIs from live DB
    SELECT jsonb_build_object(
        'total_backlog', (
            SELECT COUNT(*) FROM public.work_items
            WHERE institute_id = p_institute_id AND is_archived = FALSE
              AND (v_board_id IS NULL OR board_id = v_board_id)
        ),
        'epics', (
            SELECT COUNT(*) FROM public.work_items e
            WHERE e.institute_id = p_institute_id AND e.work_type = 'EPIC' AND e.is_archived = FALSE
              AND (v_board_id IS NULL OR e.board_id = v_board_id OR EXISTS (
                  SELECT 1 FROM public.work_items s
                  WHERE s.parent_id = e.id AND s.is_archived = FALSE
                    AND (s.board_id = v_board_id OR EXISTS (
                        SELECT 1 FROM public.work_items tk
                        WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE
                    ))
              ))
        ),
        'stories', (
            SELECT COUNT(*) FROM public.work_items
            WHERE institute_id = p_institute_id AND work_type = 'STORY' AND is_archived = FALSE
              AND (v_board_id IS NULL OR board_id = v_board_id)
        ),
        'tasks', (
            SELECT COUNT(*) FROM public.work_items
            WHERE institute_id = p_institute_id AND work_type = 'TASK' AND is_archived = FALSE
              AND (v_board_id IS NULL OR board_id = v_board_id)
        ),
        'bugs', (
            SELECT COUNT(*) FROM public.work_items
            WHERE institute_id = p_institute_id AND work_type = 'BUG' AND is_archived = FALSE
              AND (v_board_id IS NULL OR board_id = v_board_id)
        ),
        'issues', (
            SELECT COUNT(*) FROM public.work_items
            WHERE institute_id = p_institute_id AND work_type = 'ISSUE' AND is_archived = FALSE
              AND (v_board_id IS NULL OR board_id = v_board_id)
        )
    ) INTO v_kpis;

    RETURN jsonb_build_object(
        'kpis', v_kpis,
        'epics', v_epics,
        'selected_epic', CASE WHEN v_selected_epic_row.id IS NOT NULL THEN
            jsonb_build_object(
                'id', v_selected_epic_row.id,
                'item_number', v_selected_epic_row.item_number,
                'title', v_selected_epic_row.title,
                'description', v_selected_epic_row.description,
                'category', v_selected_epic_row.category,
                'priority', v_selected_epic_row.priority,
                'status', v_selected_epic_row.status,
                'total_items', v_total_items
            )
        ELSE NULL END,
        'stories', v_stories,
        'page', p_page,
        'page_size', p_page_size
    );
END;
$function$;
