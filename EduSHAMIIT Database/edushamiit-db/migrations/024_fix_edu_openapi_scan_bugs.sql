-- ============================================================================
-- Migration 024: Fix EduSHAMIIT OpenAPI & DELETE scan bugs
--   1. Fix public.fn_hostel_transfer_student (remove non-existent ha.room_id)
--   2. Add missing inventory stock ledger functions:
--      fn_inventory_receive_stock, fn_inventory_issue_stock,
--      fn_inventory_adjust_stock, fn_inventory_transfer_stock
--   3. Drop legacy 12-arg sp_manage_member_capacity overload
--   4. Ensure postgres & service_role privileges on all public objects
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_hostel_transfer_student(
    p_institute_id uuid,
    p_user_id uuid,
    p_data jsonb
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_admission_id UUID := NULL;
    v_allocation_id UUID := NULL;
    v_new_room_id UUID := NULL;
    v_new_bed_id UUID := NULL;
    v_target_bed_num TEXT := NULL;
    v_reason TEXT;
    v_alloc RECORD;
    v_new_room RECORD;
    v_new_bed RECORD;
    v_old_room_id UUID := NULL;
    v_old_bed_id UUID := NULL;
    v_audit_user_id UUID := NULL;
    v_target_cap INT;
    v_existing_beds_count INT;
BEGIN
    IF p_user_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id) THEN
        v_audit_user_id := p_user_id;
    END IF;

    IF (p_data->>'admission_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        v_admission_id := (p_data->>'admission_id')::UUID;
    END IF;
    IF (p_data->>'allocation_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        v_allocation_id := (p_data->>'allocation_id')::UUID;
    END IF;

    IF (p_data->>'new_room_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        v_new_room_id := (p_data->>'new_room_id')::UUID;
    ELSIF (p_data->>'target_room_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        v_new_room_id := (p_data->>'target_room_id')::UUID;
    END IF;

    IF (p_data->>'new_bed_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        v_new_bed_id := (p_data->>'new_bed_id')::UUID;
    ELSIF (p_data->>'target_bed_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        v_new_bed_id := (p_data->>'target_bed_id')::UUID;
    END IF;

    v_target_bed_num := NULLIF(TRIM(COALESCE(p_data->>'target_bed_number', p_data->>'bed_number', '')), '');
    v_reason := COALESCE(NULLIF(TRIM(p_data->>'reason'), ''), 'Student room transfer');

    IF v_new_room_id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'message', 'Target room ID is required for transfer');
    END IF;

    IF v_allocation_id IS NOT NULL THEN
        SELECT id, admission_id, student_id, academic_year, building_id, deposit_amount, fee_status, room_id, bed_id, monthly_fee
        INTO v_alloc
        FROM public.hostel_allocations
        WHERE id = v_allocation_id AND institute_id = p_institute_id AND deleted_at IS NULL;
    ELSIF v_admission_id IS NOT NULL THEN
        SELECT id, admission_id, student_id, academic_year, building_id, deposit_amount, fee_status, room_id, bed_id, monthly_fee
        INTO v_alloc
        FROM public.hostel_allocations
        WHERE admission_id = v_admission_id AND institute_id = p_institute_id
          AND allocation_status IN ('CHECKED_IN', 'RESERVED', 'CONFIRMED', 'TEMPORARILY_RELOCATED')
          AND deleted_at IS NULL
        ORDER BY created_at DESC LIMIT 1;
    END IF;

    IF v_alloc IS NULL THEN
        IF v_admission_id IS NOT NULL THEN
            SELECT hal.id AS id,
                   ha.id AS admission_id,
                   ha.student_id,
                   ha.academic_year,
                   COALESCE(hal.building_id, ha.hostel_id) AS building_id,
                   COALESCE(ha.deposit_amount, 0.00) AS deposit_amount,
                   COALESCE(ha.fee_status, 'PAID') AS fee_status,
                   hal.room_id AS room_id,
                   hal.bed_id AS bed_id,
                   COALESCE(hr.monthly_fee, ha.monthly_fee, 6000.0) AS monthly_fee
            INTO v_alloc
            FROM public.hostel_admissions ha
            LEFT JOIN public.hostel_allocations hal
                ON hal.admission_id = ha.id
               AND hal.institute_id = p_institute_id
               AND hal.deleted_at IS NULL
               AND hal.allocation_status IN ('CHECKED_IN', 'RESERVED', 'CONFIRMED', 'TEMPORARILY_RELOCATED')
            LEFT JOIN public.hostel_rooms hr ON hr.id = hal.room_id
            WHERE ha.id = v_admission_id AND ha.institute_id = p_institute_id AND ha.deleted_at IS NULL
            ORDER BY hal.created_at DESC NULLS LAST
            LIMIT 1;
        END IF;

        IF v_alloc IS NULL THEN
            RETURN jsonb_build_object('success', false, 'message', 'Active room allocation record not found for transfer');
        END IF;
    END IF;

    v_old_room_id := v_alloc.room_id;
    v_old_bed_id := v_alloc.bed_id;

    IF v_old_room_id = v_new_room_id AND v_new_bed_id IS NOT NULL AND v_old_bed_id = v_new_bed_id THEN
        RETURN jsonb_build_object('success', false, 'message', 'Student is already assigned to this room and bed');
    END IF;

    SELECT * INTO v_new_room FROM public.hostel_rooms
    WHERE id = v_new_room_id AND institute_id = p_institute_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'message', 'Target room not found');
    END IF;

    IF NOT v_new_room.is_residential THEN
        RETURN jsonb_build_object('success', false, 'message', 'Cannot transfer to non-residential room');
    END IF;

    IF v_new_bed_id IS NOT NULL THEN
        SELECT * INTO v_new_bed FROM public.hostel_beds
        WHERE id = v_new_bed_id AND room_id = v_new_room_id AND deleted_at IS NULL;
        IF FOUND THEN
            IF v_new_bed.status = 'OCCUPIED' THEN
                RETURN jsonb_build_object('success', false, 'message', 'Selected bed is already occupied. Please choose a vacant bed.');
            END IF;
        ELSE
            v_new_bed_id := NULL;
        END IF;
    END IF;

    IF v_new_bed_id IS NULL AND v_target_bed_num IS NOT NULL THEN
        SELECT * INTO v_new_bed FROM public.hostel_beds
        WHERE room_id = v_new_room_id
          AND (bed_code = v_target_bed_num OR bed_code = 'Bed ' || v_target_bed_num OR bed_code ILIKE '%' || v_target_bed_num || '%')
          AND status = 'AVAILABLE' AND deleted_at IS NULL
        ORDER BY bed_code ASC LIMIT 1;
        IF FOUND THEN
            v_new_bed_id := v_new_bed.id;
        END IF;
    END IF;

    IF v_new_bed_id IS NULL THEN
        SELECT * INTO v_new_bed FROM public.hostel_beds
        WHERE room_id = v_new_room_id AND status = 'AVAILABLE' AND deleted_at IS NULL
        ORDER BY bed_code ASC LIMIT 1;
        IF FOUND THEN
            v_new_bed_id := v_new_bed.id;
        END IF;
    END IF;

    IF v_new_bed_id IS NULL THEN
        v_target_cap := COALESCE(v_new_room.capacity, 1);
        SELECT COUNT(*) INTO v_existing_beds_count FROM public.hostel_beds WHERE room_id = v_new_room_id AND deleted_at IS NULL;
        IF v_existing_beds_count < v_target_cap OR COALESCE(v_new_room.available_beds, 0) > 0 THEN
            INSERT INTO public.hostel_beds (
                institute_id, building_id, floor_id, room_id, bed_code, bed_type,
                condition, status, monthly_fee, created_by, updated_by
            ) VALUES (
                p_institute_id, v_new_room.building_id, v_new_room.floor_id, v_new_room_id,
                COALESCE(v_target_bed_num, 'Bed ' || (v_existing_beds_count + 1)),
                'Single', 'GOOD', 'AVAILABLE', COALESCE(v_new_room.monthly_fee, 6000.0),
                v_audit_user_id, v_audit_user_id
            ) RETURNING id, bed_code INTO v_new_bed_id, v_target_bed_num;
            SELECT * INTO v_new_bed FROM public.hostel_beds WHERE id = v_new_bed_id;
        ELSE
            RETURN jsonb_build_object('success', false, 'message', 'Target room has no vacant beds available');
        END IF;
    END IF;

    IF v_alloc.id IS NOT NULL THEN
        UPDATE public.hostel_allocations
        SET allocation_status = 'CHECKED_OUT', actual_check_out_date = NOW(), updated_by = v_audit_user_id, updated_at = NOW()
        WHERE id = v_alloc.id;
    END IF;

    IF v_old_bed_id IS NOT NULL THEN
        UPDATE public.hostel_beds
        SET status = 'AVAILABLE', updated_by = v_audit_user_id, updated_at = NOW()
        WHERE id = v_old_bed_id;
    END IF;

    INSERT INTO public.hostel_allocations (
        institute_id, admission_id, student_id, academic_year, building_id, floor_id,
        room_id, bed_id, allocation_status, check_in_date, monthly_fee, deposit_amount,
        fee_status, allocation_reason, created_by, updated_by
    ) VALUES (
        p_institute_id, v_alloc.admission_id, v_alloc.student_id, v_alloc.academic_year,
        v_new_room.building_id, v_new_room.floor_id, v_new_room_id, v_new_bed_id,
        'CHECKED_IN', NOW(), v_new_room.monthly_fee, COALESCE(v_alloc.deposit_amount, 0.00),
        COALESCE(v_alloc.fee_status, 'PAID'), v_reason, v_audit_user_id, v_audit_user_id
    );

    IF v_new_bed_id IS NOT NULL THEN
        UPDATE public.hostel_beds
        SET status = 'OCCUPIED', updated_by = v_audit_user_id, updated_at = NOW()
        WHERE id = v_new_bed_id;
    END IF;

    UPDATE public.hostel_admissions
    SET hostel_id = v_new_room.building_id, updated_by = v_audit_user_id, updated_at = NOW()
    WHERE id = v_alloc.admission_id;

    INSERT INTO public.hostel_student_activities (
        institute_id, student_id, admission_id, activity_type, title, description,
        badge_color, performed_by, performed_by_name
    ) VALUES (
        p_institute_id, v_alloc.student_id, v_alloc.admission_id, 'ROOM_TRANSFER',
        'Room transferred',
        'Transferred to Room ' || v_new_room.room_number || ', Bed ' || COALESCE(v_new_bed.bed_code, v_target_bed_num, '1') || ' · ' || v_reason,
        'blue', v_audit_user_id, 'Hostel Administrator'
    );

    IF v_old_room_id IS NOT NULL THEN
        PERFORM public.fn_hostel_recalculate_room(v_old_room_id);
    END IF;
    PERFORM public.fn_hostel_recalculate_room(v_new_room_id);

    RETURN jsonb_build_object(
        'success', true,
        'message', 'Room transfer completed successfully',
        'new_room_number', v_new_room.room_number,
        'new_bed_code', COALESCE(v_new_bed.bed_code, v_target_bed_num, '1')
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_inventory_receive_stock(
    p_institute_id uuid,
    p_payload jsonb,
    p_user_id uuid DEFAULT NULL::uuid
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_item_id UUID;
    v_store_id UUID;
    v_qty NUMERIC(12,2);
    v_rate NUMERIC(12,2);
    v_prev NUMERIC(12,2) := 0;
    v_new NUMERIC(12,2);
    v_unit TEXT;
    v_store_name TEXT;
    v_mov_num TEXT;
    v_actor UUID := NULL;
BEGIN
    IF NOT ((p_payload->>'item_id') ~* '^[0-9a-f-]{36}$' AND (p_payload->>'store_id') ~* '^[0-9a-f-]{36}$') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Valid item_id and store_id UUIDs are required');
    END IF;
    v_item_id := (p_payload->>'item_id')::UUID;
    v_store_id := (p_payload->>'store_id')::UUID;
    v_qty := COALESCE((p_payload->>'quantity')::NUMERIC, 0);
    IF v_qty <= 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Quantity must be greater than zero');
    END IF;
    v_rate := COALESCE((p_payload->>'unit_rate')::NUMERIC, (p_payload->>'unit_cost')::NUMERIC, 0);

    SELECT unit INTO v_unit FROM public.inventory_items WHERE id = v_item_id AND institute_id = p_institute_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Inventory item not found');
    END IF;
    SELECT store_name INTO v_store_name FROM public.inventory_stores WHERE id = v_store_id AND institute_id = p_institute_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Inventory store not found');
    END IF;
    IF p_user_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id) THEN
        v_actor := p_user_id;
    END IF;

    SELECT COALESCE(quantity_on_hand, 0) INTO v_prev
    FROM public.inventory_stock_balances
    WHERE institute_id = p_institute_id AND item_id = v_item_id AND store_id = v_store_id;

    v_new := COALESCE(v_prev, 0) + v_qty;

    INSERT INTO public.inventory_stock_balances (institute_id, item_id, store_id, quantity_on_hand, last_updated_at)
    VALUES (p_institute_id, v_item_id, v_store_id, v_new, NOW())
    ON CONFLICT (institute_id, item_id, store_id)
    DO UPDATE SET quantity_on_hand = public.inventory_stock_balances.quantity_on_hand + EXCLUDED.quantity_on_hand, last_updated_at = NOW()
    RETURNING quantity_on_hand INTO v_new;

    v_mov_num := 'RCV-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 10));
    INSERT INTO public.inventory_stock_movements (
        institute_id, movement_number, item_id, destination_store_id, transaction_type,
        quantity, unit, unit_rate, total_value, previous_balance, resulting_balance,
        location_name, reference_type, reference_id, remarks, performed_by
    ) VALUES (
        p_institute_id, v_mov_num, v_item_id, v_store_id, 'RECEIVE',
        v_qty, COALESCE(v_unit, 'Pcs'), v_rate, v_qty * v_rate, COALESCE(v_prev, 0), v_new,
        v_store_name, 'DIRECT_RECEIPT', p_payload->>'reference_number',
        COALESCE(p_payload->>'remarks', p_payload->>'notes', 'Stock received'), v_actor
    );

    RETURN jsonb_build_object('success', TRUE, 'movement_number', v_mov_num, 'previous_balance', COALESCE(v_prev, 0), 'new_balance', v_new);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_inventory_issue_stock(
    p_institute_id uuid,
    p_payload jsonb,
    p_user_id uuid DEFAULT NULL::uuid
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_item_id UUID;
    v_store_id UUID;
    v_qty NUMERIC(12,2);
    v_prev NUMERIC(12,2) := 0;
    v_new NUMERIC(12,2);
    v_unit TEXT;
    v_rate NUMERIC(12,2) := 0;
    v_store_name TEXT;
    v_mov_num TEXT;
    v_actor UUID := NULL;
BEGIN
    IF NOT ((p_payload->>'item_id') ~* '^[0-9a-f-]{36}$' AND (p_payload->>'store_id') ~* '^[0-9a-f-]{36}$') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Valid item_id and store_id UUIDs are required');
    END IF;
    v_item_id := (p_payload->>'item_id')::UUID;
    v_store_id := (p_payload->>'store_id')::UUID;
    v_qty := COALESCE((p_payload->>'quantity')::NUMERIC, 0);
    IF v_qty <= 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Issue quantity must be greater than zero');
    END IF;

    SELECT unit, COALESCE(purchase_price, 0) INTO v_unit, v_rate
    FROM public.inventory_items WHERE id = v_item_id AND institute_id = p_institute_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Inventory item not found');
    END IF;
    SELECT store_name INTO v_store_name FROM public.inventory_stores WHERE id = v_store_id AND institute_id = p_institute_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Inventory store not found');
    END IF;
    IF p_user_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id) THEN
        v_actor := p_user_id;
    END IF;

    SELECT COALESCE(quantity_on_hand, 0) INTO v_prev
    FROM public.inventory_stock_balances
    WHERE institute_id = p_institute_id AND item_id = v_item_id AND store_id = v_store_id
    FOR UPDATE;

    IF COALESCE(v_prev, 0) < v_qty THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Insufficient stock on hand to issue');
    END IF;

    v_new := v_prev - v_qty;
    UPDATE public.inventory_stock_balances
    SET quantity_on_hand = v_new, last_updated_at = NOW()
    WHERE institute_id = p_institute_id AND item_id = v_item_id AND store_id = v_store_id;

    v_mov_num := 'ISS-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 10));
    INSERT INTO public.inventory_stock_movements (
        institute_id, movement_number, item_id, source_store_id, transaction_type,
        quantity, unit, unit_rate, total_value, previous_balance, resulting_balance,
        location_name, department, reference_type, remarks, performed_by
    ) VALUES (
        p_institute_id, v_mov_num, v_item_id, v_store_id, 'ISSUE',
        v_qty, COALESCE(v_unit, 'Pcs'), v_rate, v_qty * v_rate, v_prev, v_new,
        v_store_name, p_payload->>'department', 'ISSUE_OUT',
        COALESCE(p_payload->>'remarks', p_payload->>'notes', 'Stock issued'), v_actor
    );

    RETURN jsonb_build_object('success', TRUE, 'movement_number', v_mov_num, 'previous_balance', v_prev, 'new_balance', v_new);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_inventory_adjust_stock(
    p_institute_id uuid,
    p_payload jsonb,
    p_user_id uuid DEFAULT NULL::uuid
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_item_id UUID;
    v_store_id UUID;
    v_qty NUMERIC(12,2);
    v_prev NUMERIC(12,2) := 0;
    v_new NUMERIC(12,2);
    v_unit TEXT;
    v_rate NUMERIC(12,2) := 0;
    v_store_name TEXT;
    v_mov_num TEXT;
    v_actor UUID := NULL;
BEGIN
    IF NOT ((p_payload->>'item_id') ~* '^[0-9a-f-]{36}$' AND (p_payload->>'store_id') ~* '^[0-9a-f-]{36}$') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Valid item_id and store_id UUIDs are required');
    END IF;
    v_item_id := (p_payload->>'item_id')::UUID;
    v_store_id := (p_payload->>'store_id')::UUID;
    v_qty := COALESCE((p_payload->>'quantity')::NUMERIC, 0);

    SELECT unit, COALESCE(purchase_price, 0) INTO v_unit, v_rate
    FROM public.inventory_items WHERE id = v_item_id AND institute_id = p_institute_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Inventory item not found');
    END IF;
    SELECT store_name INTO v_store_name FROM public.inventory_stores WHERE id = v_store_id AND institute_id = p_institute_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Inventory store not found');
    END IF;
    IF p_user_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id) THEN
        v_actor := p_user_id;
    END IF;

    SELECT COALESCE(quantity_on_hand, 0) INTO v_prev
    FROM public.inventory_stock_balances
    WHERE institute_id = p_institute_id AND item_id = v_item_id AND store_id = v_store_id;

    v_new := GREATEST(0, COALESCE(v_prev, 0) + v_qty);
    INSERT INTO public.inventory_stock_balances (institute_id, item_id, store_id, quantity_on_hand, last_updated_at)
    VALUES (p_institute_id, v_item_id, v_store_id, v_new, NOW())
    ON CONFLICT (institute_id, item_id, store_id)
    DO UPDATE SET quantity_on_hand = v_new, last_updated_at = NOW();

    v_mov_num := 'ADJ-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 10));
    INSERT INTO public.inventory_stock_movements (
        institute_id, movement_number, item_id, destination_store_id, transaction_type,
        quantity, unit, unit_rate, total_value, previous_balance, resulting_balance,
        location_name, reference_type, remarks, performed_by
    ) VALUES (
        p_institute_id, v_mov_num, v_item_id, v_store_id, 'ADJUSTMENT',
        ABS(v_qty), COALESCE(v_unit, 'Pcs'), v_rate, ABS(v_qty) * v_rate, COALESCE(v_prev, 0), v_new,
        v_store_name, 'AUDIT_ADJUSTMENT',
        COALESCE(p_payload->>'remarks', p_payload->>'notes', p_payload->>'reason', 'Stock adjustment'), v_actor
    );

    RETURN jsonb_build_object('success', TRUE, 'movement_number', v_mov_num, 'previous_balance', COALESCE(v_prev, 0), 'new_balance', v_new);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_inventory_transfer_stock(
    p_institute_id uuid,
    p_payload jsonb,
    p_user_id uuid DEFAULT NULL::uuid
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_item_id UUID;
    v_src_id UUID;
    v_dst_id UUID;
    v_qty NUMERIC(12,2);
    v_src_prev NUMERIC(12,2) := 0;
    v_src_new NUMERIC(12,2);
    v_dst_prev NUMERIC(12,2) := 0;
    v_dst_new NUMERIC(12,2);
    v_unit TEXT;
    v_rate NUMERIC(12,2) := 0;
    v_dst_name TEXT;
    v_mov_num TEXT;
    v_actor UUID := NULL;
BEGIN
    IF NOT ((p_payload->>'item_id') ~* '^[0-9a-f-]{36}$'
        AND (p_payload->>'source_store_id') ~* '^[0-9a-f-]{36}$'
        AND (p_payload->>'destination_store_id') ~* '^[0-9a-f-]{36}$') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Valid item_id, source_store_id, and destination_store_id UUIDs are required');
    END IF;
    v_item_id := (p_payload->>'item_id')::UUID;
    v_src_id := (p_payload->>'source_store_id')::UUID;
    v_dst_id := (p_payload->>'destination_store_id')::UUID;
    IF v_src_id = v_dst_id THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Source and destination stores must differ');
    END IF;
    v_qty := COALESCE((p_payload->>'quantity')::NUMERIC, 0);
    IF v_qty <= 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Transfer quantity must be greater than zero');
    END IF;

    SELECT unit, COALESCE(purchase_price, 0) INTO v_unit, v_rate
    FROM public.inventory_items WHERE id = v_item_id AND institute_id = p_institute_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Inventory item not found');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.inventory_stores WHERE id = v_src_id AND institute_id = p_institute_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Source store not found');
    END IF;
    SELECT store_name INTO v_dst_name FROM public.inventory_stores WHERE id = v_dst_id AND institute_id = p_institute_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Destination store not found');
    END IF;
    IF p_user_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id) THEN
        v_actor := p_user_id;
    END IF;

    SELECT COALESCE(quantity_on_hand, 0) INTO v_src_prev
    FROM public.inventory_stock_balances
    WHERE institute_id = p_institute_id AND item_id = v_item_id AND store_id = v_src_id
    FOR UPDATE;
    IF COALESCE(v_src_prev, 0) < v_qty THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Insufficient source store balance for transfer');
    END IF;

    v_src_new := v_src_prev - v_qty;
    UPDATE public.inventory_stock_balances
    SET quantity_on_hand = v_src_new, last_updated_at = NOW()
    WHERE institute_id = p_institute_id AND item_id = v_item_id AND store_id = v_src_id;

    SELECT COALESCE(quantity_on_hand, 0) INTO v_dst_prev
    FROM public.inventory_stock_balances
    WHERE institute_id = p_institute_id AND item_id = v_item_id AND store_id = v_dst_id;
    v_dst_new := COALESCE(v_dst_prev, 0) + v_qty;

    INSERT INTO public.inventory_stock_balances (institute_id, item_id, store_id, quantity_on_hand, last_updated_at)
    VALUES (p_institute_id, v_item_id, v_dst_id, v_dst_new, NOW())
    ON CONFLICT (institute_id, item_id, store_id)
    DO UPDATE SET quantity_on_hand = public.inventory_stock_balances.quantity_on_hand + EXCLUDED.quantity_on_hand, last_updated_at = NOW();

    v_mov_num := 'TRF-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 10));
    INSERT INTO public.inventory_stock_movements (
        institute_id, movement_number, item_id, source_store_id, destination_store_id, transaction_type,
        quantity, unit, unit_rate, total_value, previous_balance, resulting_balance,
        location_name, reference_type, remarks, performed_by
    ) VALUES (
        p_institute_id, v_mov_num, v_item_id, v_src_id, v_dst_id, 'TRANSFER',
        v_qty, COALESCE(v_unit, 'Pcs'), v_rate, v_qty * v_rate, v_src_prev, v_src_new,
        v_dst_name, 'STORE_TRANSFER',
        COALESCE(p_payload->>'remarks', p_payload->>'notes', 'Inter-store transfer'), v_actor
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'movement_number', v_mov_num,
        'source_balance', v_src_new,
        'destination_balance', v_dst_new
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.sp_manage_member_capacity(
    uuid, uuid, uuid, character varying, character varying,
    numeric, numeric, integer, numeric, text, text, character varying
);

CREATE OR REPLACE FUNCTION public.sp_auto_close_stale_live_classes(p_institute_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_closed_count INT := 0;
    v_closed_ids JSONB := '[]'::JSONB;
    r RECORD;
    v_att_res JSONB;
BEGIN
    FOR r IN (
        SELECT id, institute_id, title, duration_minutes, scheduled_at, updated_at
        FROM public.live_classes
        WHERE (is_live = TRUE OR status = 'live')
          AND (p_institute_id IS NULL OR institute_id = p_institute_id)
          AND (
              -- Case 1: Inactive session beyond duration + 30m grace period
              (scheduled_at IS NOT NULL AND scheduled_at + ((COALESCE(duration_minutes, 45) + 30) || ' minutes')::INTERVAL < NOW())
              OR
              -- Case 2: Session with no activity/heartbeat in over 30 minutes
              (updated_at < NOW() - INTERVAL '30 minutes')
          )
    ) LOOP
        -- 1. Close all hanging connection segments
        UPDATE public.live_class_connection_segments
        SET left_at = NOW(),
            duration_seconds = GREATEST(0, EXTRACT(EPOCH FROM (NOW() - joined_at))::INT)
        WHERE session_id = r.id AND left_at IS NULL;

        -- 2. Conclude the live class
        UPDATE public.live_classes
        SET is_live = FALSE,
            status = 'recorded',
            actual_end_at = NOW(),
            recording_status = 'COMPLETED',
            updated_at = NOW()
        WHERE id = r.id;

        -- 3. Automatically aggregate and post institutional attendance
        BEGIN
            v_att_res := public.sp_auto_calculate_live_class_attendance(r.id, r.institute_id);
        EXCEPTION WHEN OTHERS THEN
            v_att_res := jsonb_build_object('error', SQLERRM);
        END;

        -- 4. Record audit event only if live_class_events exists
        IF to_regclass('public.live_class_events') IS NOT NULL THEN
            INSERT INTO public.live_class_events (
                id, live_class_id, event_type, payload, created_at
            ) VALUES (
                gen_random_uuid(), r.id, 'watchdog_auto_closed',
                jsonb_build_object(
                    'reason', 'Timeout watchdog auto-closure',
                    'title', r.title,
                    'attendance_result', v_att_res,
                    'timestamp', NOW()
                ),
                NOW()
            );
        END IF;

        v_closed_count := v_closed_count + 1;
        v_closed_ids := v_closed_ids || jsonb_build_object('session_id', r.id, 'title', r.title);
    END LOOP;

    RETURN jsonb_build_object(
        'success', true,
        'closed_count', v_closed_count,
        'closed_sessions', v_closed_ids
    );
END;
$function$;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'postgres') THEN
        BEGIN
            EXECUTE 'GRANT EXECUTE ON FUNCTION public.fn_hostel_transfer_student(uuid, uuid, jsonb) TO postgres';
            EXECUTE 'GRANT EXECUTE ON FUNCTION public.fn_inventory_receive_stock(uuid, jsonb, uuid) TO postgres';
            EXECUTE 'GRANT EXECUTE ON FUNCTION public.fn_inventory_issue_stock(uuid, jsonb, uuid) TO postgres';
            EXECUTE 'GRANT EXECUTE ON FUNCTION public.fn_inventory_adjust_stock(uuid, jsonb, uuid) TO postgres';
            EXECUTE 'GRANT EXECUTE ON FUNCTION public.fn_inventory_transfer_stock(uuid, jsonb, uuid) TO postgres';
            EXECUTE 'GRANT EXECUTE ON FUNCTION public.sp_auto_close_stale_live_classes(uuid) TO postgres';
        EXCEPTION WHEN insufficient_privilege THEN NULL;
        END;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
        BEGIN
            EXECUTE 'GRANT EXECUTE ON FUNCTION public.fn_hostel_transfer_student(uuid, uuid, jsonb) TO service_role';
            EXECUTE 'GRANT EXECUTE ON FUNCTION public.fn_inventory_receive_stock(uuid, jsonb, uuid) TO service_role';
            EXECUTE 'GRANT EXECUTE ON FUNCTION public.fn_inventory_issue_stock(uuid, jsonb, uuid) TO service_role';
            EXECUTE 'GRANT EXECUTE ON FUNCTION public.fn_inventory_adjust_stock(uuid, jsonb, uuid) TO service_role';
            EXECUTE 'GRANT EXECUTE ON FUNCTION public.fn_inventory_transfer_stock(uuid, jsonb, uuid) TO service_role';
            EXECUTE 'GRANT EXECUTE ON FUNCTION public.sp_auto_close_stale_live_classes(uuid) TO service_role';
        EXCEPTION WHEN insufficient_privilege THEN NULL;
        END;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'supabase_admin')
       AND pg_has_role(current_user, 'supabase_admin', 'MEMBER') THEN
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'postgres') THEN
            EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON TABLES TO postgres';
            EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON SEQUENCES TO postgres';
            EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO postgres';
        END IF;
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
            EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON TABLES TO service_role';
            EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON SEQUENCES TO service_role';
            EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO service_role';
        END IF;
    END IF;
END $$;
