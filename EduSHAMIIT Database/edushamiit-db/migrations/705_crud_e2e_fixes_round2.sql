-- 705_crud_e2e_fixes_round2.sql
-- Resolves remaining SP ambiguity, column typos, missing inventory delete SP, and FK guards.

-- 1. Drop stale 15-arg overload of fn_library_list_transactions (superseded by 17-arg version with DEFAULT NULL)
DROP FUNCTION IF EXISTS public.fn_library_list_transactions(
    uuid, text, text, text, text, text, date, date, integer, integer, text, text, text, text, text
);

-- 2. Drop stale 9-arg and 17-arg overloads of fn_save_student_fee_structure (superseded by 20-arg version with defaults)
DROP FUNCTION IF EXISTS public.fn_save_student_fee_structure(
    uuid, uuid, text, text, text, text, numeric, text, boolean
);
DROP FUNCTION IF EXISTS public.fn_save_student_fee_structure(
    uuid, uuid, text, text, text, text, numeric, text, boolean, text, text, integer, integer, numeric, text, boolean, text
);

-- 3. Fix fn_hostel_get_overview_analytics: public.profiles has full_name (not first_name/last_name)
DO $$
DECLARE
    v_def TEXT;
BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'fn_hostel_get_overview_analytics'
    LIMIT 1;
    IF v_def IS NOT NULL AND position('p.first_name' IN v_def) > 0 THEN
        v_def := replace(v_def, 'COALESCE(p.first_name || '' '' || COALESCE(p.last_name, ''''), ''Resident'')', 'COALESCE(NULLIF(TRIM(p.full_name), ''''), ''Resident'')');
        EXECUTE v_def;
    END IF;
END $$;

-- 4. Fix fn_platform_upsert_calendar_event so organizer_id safely checks platform_users
CREATE OR REPLACE FUNCTION public.fn_platform_upsert_calendar_event(
    p_event_id uuid DEFAULT NULL::uuid,
    p_title text DEFAULT NULL::text,
    p_description text DEFAULT NULL::text,
    p_event_type text DEFAULT 'operations'::text,
    p_status text DEFAULT 'scheduled'::text,
    p_start_at timestamp with time zone DEFAULT now(),
    p_end_at timestamp with time zone DEFAULT (now() + '01:00:00'::interval),
    p_all_day boolean DEFAULT false,
    p_target_school_id uuid DEFAULT NULL::uuid,
    p_location text DEFAULT NULL::text,
    p_meeting_url text DEFAULT NULL::text,
    p_color_hex text DEFAULT '#10B981'::text,
    p_actor_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_id UUID := COALESCE(p_event_id, gen_random_uuid());
    v_safe_actor UUID := NULL;
BEGIN
    IF p_actor_id IS NOT NULL THEN
        SELECT id INTO v_safe_actor FROM public.platform_users WHERE id = p_actor_id LIMIT 1;
    END IF;

    IF p_event_id IS NOT NULL THEN
        UPDATE public.platform_calendar_events
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            description = COALESCE(p_description, description),
            event_type = COALESCE(p_event_type, event_type),
            status = COALESCE(p_status, status),
            start_at = COALESCE(p_start_at, start_at),
            end_at = COALESCE(p_end_at, end_at),
            all_day = COALESCE(p_all_day, all_day),
            target_school_id = COALESCE(p_target_school_id, target_school_id),
            location = COALESCE(p_location, location),
            meeting_url = COALESCE(p_meeting_url, meeting_url),
            color_hex = COALESCE(NULLIF(TRIM(p_color_hex), ''), color_hex),
            updated_at = NOW()
        WHERE id = p_event_id;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Event not found');
        END IF;
    ELSE
        IF NULLIF(TRIM(p_title), '') IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Event title is required');
        END IF;
        INSERT INTO public.platform_calendar_events (
            id, title, description, event_type, status, start_at, end_at,
            all_day, target_school_id, location, meeting_url, color_hex, organizer_id
        )
        VALUES (
            v_id, TRIM(p_title), p_description, COALESCE(p_event_type, 'operations'),
            COALESCE(p_status, 'scheduled'), COALESCE(p_start_at, NOW()),
            COALESCE(p_end_at, NOW() + INTERVAL '1 hour'), COALESCE(p_all_day, FALSE),
            p_target_school_id, p_location, p_meeting_url, COALESCE(p_color_hex, '#10B981'), v_safe_actor
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

-- 5. Create missing public.fn_inventory_delete_item(uuid, uuid, uuid)
CREATE OR REPLACE FUNCTION public.fn_inventory_delete_item(
    p_school_id uuid,
    p_item_id uuid,
    p_user_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_item RECORD;
BEGIN
    UPDATE public.inventory_items
    SET is_active = FALSE,
        status = 'INACTIVE',
        updated_at = NOW()
    WHERE id = p_item_id AND school_id = p_school_id
    RETURNING id, item_name INTO v_item;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Inventory item not found');
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'id', v_item.id,
        'item_name', v_item.item_name,
        'message', 'Inventory item deactivated successfully'
    );
END;
$function$;
