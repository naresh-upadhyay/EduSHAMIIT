-- Migration 694: Fix fn_hostel_admit_student ON CONFLICT constraint mismatch & harden tenant/bed validation
-- Root cause: INSERT INTO public.hostel_allocations used
--   ON CONFLICT (school_id, student_id, academic_year) WHERE deleted_at IS NULL
-- while unique index uq_hostel_active_student_allocation has predicate
--   WHERE deleted_at IS NULL AND allocation_status IN ('RESERVED','CONFIRMED','CHECKED_IN','TEMPORARILY_RELOCATED').

CREATE OR REPLACE FUNCTION public.fn_hostel_admit_student(p_school_id uuid, p_user_id uuid, p_data jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_student_id UUID;
    v_academic_year VARCHAR(50);
    v_hostel_id UUID;
    v_room_id UUID;
    v_bed_id UUID;
    v_admission_date DATE;
    v_boarding_type VARCHAR(50);
    v_hostel_type VARCHAR(50);
    v_fee_plan VARCHAR(100);
    v_monthly_fee NUMERIC(10,2);
    v_deposit_amount NUMERIC(10,2);
    v_fee_status VARCHAR(30);
    v_initial_payment_amount NUMERIC(10,2);
    v_special_notes TEXT;
    v_emergency_contact VARCHAR(100);
    v_student_school UUID;
    v_existing_adm RECORD;
    v_existing_alloc RECORD;
    v_room RECORD;
    v_bed RECORD;
    v_adm_id UUID;
    v_alloc_id UUID;
    v_adm_status VARCHAR(30) := 'ACTIVE';
BEGIN
    v_student_id := NULLIF(TRIM(COALESCE(p_data->>'student_id', '')), '')::UUID;
    v_academic_year := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'academic_year', '')), ''), '2026-27');
    v_hostel_id := NULLIF(TRIM(COALESCE(p_data->>'hostel_id', '')), '')::UUID;
    v_room_id := NULLIF(TRIM(COALESCE(p_data->>'room_id', '')), '')::UUID;
    v_bed_id := NULLIF(TRIM(COALESCE(p_data->>'bed_id', '')), '')::UUID;
    v_admission_date := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'admission_date', '')), '')::DATE, CURRENT_DATE);
    v_boarding_type := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'boarding_type', '')), ''), 'REGULAR');
    v_hostel_type := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'hostel_type', '')), ''), 'Standard');
    v_fee_plan := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'fee_plan', '')), ''), 'Monthly');
    v_monthly_fee := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'monthly_fee', '')), '')::NUMERIC, 6000.00);
    v_deposit_amount := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'deposit_amount', '')), '')::NUMERIC, 10000.00);
    v_fee_status := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'fee_status', '')), ''), 'PAID');
    v_initial_payment_amount := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'initial_payment_amount', '')), '')::NUMERIC, 0.00);
    v_special_notes := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'special_notes', '')), ''), NULLIF(TRIM(COALESCE(p_data->>'remarks', '')), ''));
    v_emergency_contact := NULLIF(TRIM(COALESCE(p_data->>'emergency_contact', '')), '');

    IF v_student_id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'message', 'Student ID is required');
    END IF;

    -- Verify strict institute isolation on student profile
    SELECT school_id INTO v_student_school
    FROM public.profiles
    WHERE id = v_student_id
    LIMIT 1;

    IF v_student_school IS NULL OR v_student_school <> p_school_id THEN
        RETURN jsonb_build_object('success', false, 'message', 'Student not found in your institution');
    END IF;

    -- Validate room & bed upfront before mutating admissions
    IF v_room_id IS NOT NULL THEN
        SELECT id, building_id, floor_id, school_id
        INTO v_room
        FROM public.hostel_rooms
        WHERE id = v_room_id AND school_id = p_school_id AND deleted_at IS NULL
        LIMIT 1;

        IF v_room.id IS NULL THEN
            RETURN jsonb_build_object('success', false, 'message', 'Selected room does not belong to your institution');
        END IF;

        IF v_hostel_id IS NULL THEN
            v_hostel_id := v_room.building_id;
        END IF;

        IF v_bed_id IS NULL THEN
            SELECT id INTO v_bed_id
            FROM public.hostel_beds
            WHERE room_id = v_room_id
              AND school_id = p_school_id
              AND status = 'AVAILABLE'
              AND deleted_at IS NULL
            ORDER BY bed_code ASC
            LIMIT 1;
        ELSE
            SELECT id, status INTO v_bed
            FROM public.hostel_beds
            WHERE id = v_bed_id AND room_id = v_room_id AND school_id = p_school_id AND deleted_at IS NULL
            LIMIT 1;

            IF v_bed.id IS NULL THEN
                RETURN jsonb_build_object('success', false, 'message', 'Selected bed not found in selected room');
            END IF;

            IF EXISTS (
                SELECT 1
                FROM public.hostel_allocations
                WHERE bed_id = v_bed_id
                  AND deleted_at IS NULL
                  AND student_id <> v_student_id
                  AND allocation_status IN ('RESERVED', 'CONFIRMED', 'CHECKED_IN', 'TEMPORARILY_RELOCATED')
            ) THEN
                RETURN jsonb_build_object('success', false, 'message', 'Selected bed is already occupied by another student');
            END IF;
        END IF;
    END IF;

    -- Upsert active admission record scoped strictly by p_school_id + academic_year
    SELECT * INTO v_existing_adm
    FROM public.hostel_admissions
    WHERE school_id = p_school_id
      AND student_id = v_student_id
      AND academic_year = v_academic_year
      AND deleted_at IS NULL
      AND admission_status IN ('ACTIVE', 'AWAITING_ALLOCATION', 'ON_LEAVE')
    ORDER BY created_at DESC
    LIMIT 1;

    IF v_existing_adm.id IS NOT NULL THEN
        UPDATE public.hostel_admissions
        SET hostel_id = COALESCE(v_hostel_id, hostel_id),
            fee_plan = v_fee_plan,
            monthly_fee = v_monthly_fee,
            deposit_amount = v_deposit_amount,
            fee_status = v_fee_status,
            initial_payment_amount = v_initial_payment_amount,
            admission_status = v_adm_status,
            special_notes = v_special_notes,
            emergency_contact_override = v_emergency_contact,
            updated_by = p_user_id,
            updated_at = NOW()
        WHERE id = v_existing_adm.id
        RETURNING id INTO v_adm_id;
    ELSE
        INSERT INTO public.hostel_admissions (
            school_id, student_id, academic_year, hostel_id, admission_reference,
            admission_date, admission_status, boarding_type, hostel_type,
            fee_plan, monthly_fee, deposit_amount, fee_status, initial_payment_amount,
            special_notes, emergency_contact_override, created_by, updated_by
        ) VALUES (
            p_school_id, v_student_id, v_academic_year, v_hostel_id,
            'ADM-' || TO_CHAR(v_admission_date, 'YYMM') || '-' || UPPER(SUBSTRING(v_student_id::TEXT, 1, 6)),
            v_admission_date, v_adm_status, v_boarding_type, v_hostel_type,
            v_fee_plan, v_monthly_fee, v_deposit_amount, v_fee_status, v_initial_payment_amount,
            v_special_notes, v_emergency_contact, p_user_id, p_user_id
        ) RETURNING id INTO v_adm_id;
    END IF;

    -- Allocate room/bed if resolved
    IF v_room_id IS NOT NULL AND v_bed_id IS NOT NULL THEN
        SELECT * INTO v_existing_alloc
        FROM public.hostel_allocations
        WHERE school_id = p_school_id
          AND student_id = v_student_id
          AND academic_year = v_academic_year
          AND deleted_at IS NULL
          AND allocation_status IN ('RESERVED', 'CONFIRMED', 'CHECKED_IN', 'TEMPORARILY_RELOCATED')
        ORDER BY created_at DESC
        LIMIT 1;

        IF v_existing_alloc.id IS NOT NULL THEN
            -- Release previous bed if student is moving to a different bed
            IF v_existing_alloc.bed_id IS NOT NULL AND v_existing_alloc.bed_id <> v_bed_id THEN
                UPDATE public.hostel_beds
                SET status = 'AVAILABLE', updated_at = NOW()
                WHERE id = v_existing_alloc.bed_id AND deleted_at IS NULL;
            END IF;

            UPDATE public.hostel_allocations
            SET admission_id = v_adm_id,
                building_id = COALESCE(v_hostel_id, v_room.building_id),
                floor_id = v_room.floor_id,
                room_id = v_room_id,
                bed_id = v_bed_id,
                allocation_status = 'CHECKED_IN',
                monthly_fee = v_monthly_fee,
                deposit_amount = v_deposit_amount,
                fee_status = v_fee_status,
                initial_payment_amount = v_initial_payment_amount,
                updated_by = p_user_id,
                updated_at = NOW()
            WHERE id = v_existing_alloc.id
            RETURNING id INTO v_alloc_id;

            IF v_existing_alloc.room_id IS NOT NULL AND v_existing_alloc.room_id <> v_room_id THEN
                PERFORM public.fn_hostel_recalculate_room_occupancy(v_existing_alloc.room_id);
            END IF;
        ELSE
            INSERT INTO public.hostel_allocations (
                school_id, admission_id, student_id, academic_year,
                building_id, floor_id, room_id, bed_id,
                allocation_status, check_in_date, monthly_fee, deposit_amount, fee_status,
                initial_payment_amount, allocation_reason, created_by, updated_by
            ) VALUES (
                p_school_id, v_adm_id, v_student_id, v_academic_year,
                COALESCE(v_hostel_id, v_room.building_id),
                v_room.floor_id,
                v_room_id, v_bed_id,
                'CHECKED_IN', NOW(), v_monthly_fee, v_deposit_amount, v_fee_status,
                v_initial_payment_amount, 'New Admission Allocation', p_user_id, p_user_id
            )
            ON CONFLICT (school_id, student_id, academic_year)
            WHERE deleted_at IS NULL AND (allocation_status::text = ANY (ARRAY['RESERVED'::character varying, 'CONFIRMED'::character varying, 'CHECKED_IN'::character varying, 'TEMPORARILY_RELOCATED'::character varying]::text[]))
            DO UPDATE SET
                building_id = EXCLUDED.building_id,
                floor_id = EXCLUDED.floor_id,
                room_id = EXCLUDED.room_id,
                bed_id = EXCLUDED.bed_id,
                admission_id = EXCLUDED.admission_id,
                allocation_status = 'CHECKED_IN',
                monthly_fee = EXCLUDED.monthly_fee,
                deposit_amount = EXCLUDED.deposit_amount,
                fee_status = EXCLUDED.fee_status,
                initial_payment_amount = EXCLUDED.initial_payment_amount,
                updated_by = EXCLUDED.updated_by,
                updated_at = NOW()
            RETURNING id INTO v_alloc_id;
        END IF;

        UPDATE public.hostel_beds SET status = 'OCCUPIED', updated_at = NOW() WHERE id = v_bed_id;
        PERFORM public.fn_hostel_recalculate_room_occupancy(v_room_id);
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'message', 'Hostel student admitted successfully',
        'admission_id', v_adm_id,
        'allocation_id', v_alloc_id
    );
END;
$function$;
