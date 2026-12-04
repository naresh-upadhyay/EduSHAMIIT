-- ============================================================================
-- Migration 657: Move Transport WebSocket Auth & Notification Fanout to SPs
-- Date: 2026-12-03
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_authorize_transport_ws(
    p_route_id UUID,
    p_school_id UUID,
    p_user_id UUID,
    p_role TEXT
) RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_role TEXT := LOWER(COALESCE(p_role, ''));
    v_route_exists BOOLEAN := FALSE;
    v_auth JSONB;
    v_ward_ids UUID[];
    v_has_assignment BOOLEAN := FALSE;
BEGIN
    SELECT EXISTS (
        SELECT 1
        FROM public.transport_routes
        WHERE id = p_route_id
          AND school_id = p_school_id
    ) INTO v_route_exists;

    IF NOT v_route_exists THEN
        RETURN FALSE;
    END IF;

    IF v_role IN ('admin', 'super_admin', 'driver', 'transport_manager') THEN
        RETURN TRUE;
    END IF;

    IF v_role IN ('student', 'parent') THEN
        v_auth := public.fn_resolve_authorized_students(p_school_id, p_user_id, NULL);
        IF NOT COALESCE((v_auth->>'success')::BOOLEAN, FALSE) THEN
            RETURN FALSE;
        END IF;

        SELECT COALESCE(array_agg((elem->>'id')::UUID), ARRAY[]::UUID[])
        INTO v_ward_ids
        FROM jsonb_array_elements(COALESCE(v_auth->'wards', '[]'::JSONB)) elem
        WHERE NULLIF(elem->>'id', '') IS NOT NULL;

        IF array_length(v_ward_ids, 1) IS NULL THEN
            RETURN FALSE;
        END IF;

        SELECT EXISTS (
            SELECT 1
            FROM public.student_transport st
            WHERE st.school_id = p_school_id
              AND st.student_id = ANY(v_ward_ids)
              AND (st.transport_route_id = p_route_id OR st.route_id = p_route_id)
              AND COALESCE(st.status, 'active') = 'active'
        ) INTO v_has_assignment;

        RETURN v_has_assignment;
    END IF;

    RETURN FALSE;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_fanout_transport_route_notifications(
    p_school_id UUID,
    p_route_id UUID,
    p_title TEXT,
    p_body TEXT,
    p_category TEXT DEFAULT 'trip_updates',
    p_severity TEXT DEFAULT 'normal',
    p_reference_id UUID DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL,
    p_target_student_ids UUID[] DEFAULT NULL
) RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_cat TEXT := LOWER(COALESCE(NULLIF(p_category, ''), 'trip_updates'));
    v_is_critical BOOLEAN := (LOWER(COALESCE(p_severity, 'normal')) = 'critical' OR v_cat = 'emergency');
    v_ref_id UUID := COALESCE(p_reference_id, p_route_id);
    v_priority TEXT := CASE WHEN v_is_critical THEN 'high' ELSE 'normal' END;
    v_inserted INT := 0;
BEGIN
    IF p_school_id IS NULL OR p_route_id IS NULL OR NULLIF(TRIM(COALESCE(p_title, '')), '') IS NULL THEN
        RETURN 0;
    END IF;

    WITH target_students AS (
        SELECT st.student_id
        FROM public.student_transport st
        WHERE st.school_id = p_school_id
          AND (st.transport_route_id = p_route_id OR st.route_id = p_route_id)
          AND COALESCE(st.status, 'active') = 'active'
          AND (p_target_student_ids IS NULL OR st.student_id = ANY(p_target_student_ids))
    ),
    recipients AS (
        SELECT student_id AS user_id FROM target_students
        UNION
        SELECT p.id AS user_id
        FROM public.profiles p
        JOIN target_students ts ON ts.student_id = p.ward_student_id
        WHERE p.school_id = p_school_id
    ),
    allowed_recipients AS (
        SELECT r.user_id
        FROM recipients r
        LEFT JOIN public.student_transport_alert_preferences pref
            ON pref.school_id = p_school_id
           AND pref.user_id = r.user_id
        WHERE v_is_critical
           OR pref.id IS NULL
           OR (
               NOT COALESCE(pref.mute_non_critical, FALSE)
               AND (
                   (v_cat = 'trip_updates' AND COALESCE(pref.trip_updates, TRUE))
                   OR (v_cat = 'delays' AND COALESCE(pref.delays, TRUE))
                   OR (v_cat = 'route_changes' AND COALESCE(pref.route_changes, TRUE))
                   OR (v_cat NOT IN ('trip_updates', 'delays', 'route_changes'))
               )
           )
    )
    INSERT INTO public.notifications (
        school_id,
        user_id,
        title,
        body,
        message,
        type,
        category,
        reference_id,
        reference_type,
        priority,
        is_read,
        created_by,
        updated_by
    )
    SELECT
        p_school_id,
        ar.user_id,
        p_title,
        COALESCE(NULLIF(p_body, ''), p_title),
        COALESCE(NULLIF(p_body, ''), p_title),
        'transport',
        v_cat,
        v_ref_id,
        'transport_trip',
        v_priority,
        FALSE,
        p_actor_id,
        p_actor_id
    FROM allowed_recipients ar;

    GET DIAGNOSTICS v_inserted = ROW_COUNT;
    RETURN v_inserted;
END;
$$;
