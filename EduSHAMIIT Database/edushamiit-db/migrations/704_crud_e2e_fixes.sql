-- 704_crud_e2e_fixes.sql
-- Fixes DB function overloads, missing column/table guards, trigger security/permissions, and FK safety uncovered by E2E CRUD testing.

-- 1. Drop stale 2-arg overload of fn_get_academic_stats so the 3-arg version (with p_teacher_id DEFAULT NULL) is unambiguous
DROP FUNCTION IF EXISTS public.fn_get_academic_stats(uuid, character varying);

-- 2. Fix fn_archive_academic_room to guard optional room_allocations table
CREATE OR REPLACE FUNCTION public.fn_archive_academic_room(
    p_school_id uuid,
    p_user_id uuid,
    p_room_id uuid,
    p_force boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_room RECORD;
    v_sections_count INT := 0;
    v_allocations_count INT := 0;
BEGIN
    SELECT * INTO v_room
    FROM public.academic_rooms
    WHERE id = p_room_id AND school_id = p_school_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Room not found', 'code', 404);
    END IF;

    SELECT COUNT(*) INTO v_sections_count
    FROM public.academic_sections
    WHERE room_id = p_room_id AND deleted_at IS NULL;

    IF to_regclass('public.room_allocations') IS NOT NULL THEN
        EXECUTE 'SELECT COUNT(*) FROM public.room_allocations WHERE room_id = $1 AND status = ''ACTIVE'''
        INTO v_allocations_count
        USING p_room_id;
    END IF;

    IF (v_sections_count > 0 OR v_allocations_count > 0) AND NOT p_force THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'Cannot archive room. It is currently assigned as default room to ' || v_sections_count || ' section(s) and has ' || v_allocations_count || ' active schedule allocation(s).',
            'code', 400,
            'impact', jsonb_build_object(
                'sections_count', v_sections_count,
                'allocations_count', v_allocations_count
            )
        );
    END IF;

    IF p_force THEN
        UPDATE public.academic_sections
        SET room_id = NULL, updated_at = NOW()
        WHERE room_id = p_room_id;

        IF to_regclass('public.room_allocations') IS NOT NULL THEN
            EXECUTE 'UPDATE public.room_allocations SET status = ''CANCELLED'', updated_at = NOW() WHERE room_id = $1'
            USING p_room_id;
        END IF;
    END IF;

    UPDATE public.academic_rooms SET
        status = 'INACTIVE',
        deleted_at = NOW(),
        deleted_by = p_user_id
    WHERE id = p_room_id;

    PERFORM public.fn_record_class_audit(
        p_school_id, p_user_id, 'ROOM_ARCHIVED', 'ARCHIVE', 'Room ' || v_room.name, 'academic_rooms', p_room_id,
        jsonb_build_object('force', p_force, 'unassigned_sections', v_sections_count)
    );

    RETURN jsonb_build_object('success', TRUE, 'message', 'Room archived successfully');
END;
$function$;

-- 3. Fix fn_hostel_get_overview_analytics: hostel_invoices stores net_amount (not total_amount)
DO $$
DECLARE
    v_def TEXT;
BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'fn_hostel_get_overview_analytics'
    LIMIT 1;
    IF v_def IS NOT NULL AND position('SUM(total_amount)' IN v_def) > 0 THEN
        v_def := replace(v_def, 'SUM(total_amount)', 'SUM(net_amount)');
        EXECUTE v_def;
    END IF;
END $$;

-- 4. Fix fn_platform_upsert_work_item so reporter_id / assignee_id safely check platform_users
CREATE OR REPLACE FUNCTION public.fn_platform_upsert_work_item(
    p_item_id uuid DEFAULT NULL::uuid,
    p_title text DEFAULT NULL::text,
    p_description text DEFAULT NULL::text,
    p_item_type text DEFAULT 'task'::text,
    p_status text DEFAULT 'todo'::text,
    p_priority text DEFAULT 'medium'::text,
    p_assignee_id uuid DEFAULT NULL::uuid,
    p_target_school_id uuid DEFAULT NULL::uuid,
    p_due_date timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_story_points integer DEFAULT 2,
    p_actor_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_id UUID := COALESCE(p_item_id, gen_random_uuid());
    v_code TEXT;
    v_safe_assignee UUID := NULL;
    v_safe_reporter UUID := NULL;
BEGIN
    IF p_assignee_id IS NOT NULL THEN
        SELECT id INTO v_safe_assignee FROM public.platform_users WHERE id = p_assignee_id LIMIT 1;
    END IF;
    IF p_actor_id IS NOT NULL THEN
        SELECT id INTO v_safe_reporter FROM public.platform_users WHERE id = p_actor_id LIMIT 1;
    END IF;

    IF p_item_id IS NOT NULL THEN
        UPDATE public.platform_work_items
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            description = COALESCE(p_description, description),
            item_type = COALESCE(NULLIF(TRIM(p_item_type), ''), item_type),
            status = COALESCE(NULLIF(TRIM(p_status), ''), status),
            priority = COALESCE(NULLIF(TRIM(p_priority), ''), priority),
            assignee_id = COALESCE(v_safe_assignee, assignee_id),
            target_school_id = COALESCE(p_target_school_id, target_school_id),
            due_date = COALESCE(p_due_date, due_date),
            story_points = COALESCE(p_story_points, story_points),
            updated_at = NOW()
        WHERE id = p_item_id;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found');
        END IF;
    ELSE
        IF NULLIF(TRIM(p_title), '') IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Title is required');
        END IF;
        v_code := 'OPS-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', ''), 1, 6));
        INSERT INTO public.platform_work_items (
            id, item_code, title, description, item_type, status, priority,
            assignee_id, reporter_id, target_school_id, due_date, story_points
        )
        VALUES (
            v_id, v_code, TRIM(p_title), p_description,
            COALESCE(p_item_type, 'task'), COALESCE(p_status, 'todo'), COALESCE(p_priority, 'medium'),
            v_safe_assignee, v_safe_reporter, p_target_school_id, p_due_date, COALESCE(p_story_points, 2)
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

-- 5. Make fn_trg_exams_sync_ra and fn_ra_sync_single_exam SECURITY DEFINER & grant privileges on ra_assessments
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'fn_trg_exams_sync_ra') THEN
        ALTER FUNCTION public.fn_trg_exams_sync_ra() SECURITY DEFINER;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'fn_ra_sync_single_exam') THEN
        ALTER FUNCTION public.fn_ra_sync_single_exam(uuid) SECURITY DEFINER;
    END IF;
END $$;

GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.ra_assessments TO anon, authenticated, service_role;
