-- Migration 053: Final Batch N+1 Elimination Stored Procedures (EduSHAMIIT Backend)
-- Covers: hostel bulk generate rooms+beds (N*capacity -> 1), work team add members batch,
--         and salary bulk notification queue.

CREATE OR REPLACE FUNCTION public.fn_hostel_bulk_generate_rooms(
    p_institute_id UUID,
    p_user_id UUID,
    p_building_id UUID,
    p_floor_id UUID,
    p_prefix TEXT,
    p_start_number INT,
    p_num_rooms INT,
    p_room_type TEXT,
    p_is_residential BOOLEAN,
    p_capacity INT,
    p_room_size_sqm NUMERIC,
    p_monthly_fee NUMERIC,
    p_auto_create_beds BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_i INT;
    v_num TEXT;
    v_res JSONB;
    v_room_id UUID;
    v_created INT := 0;
BEGIN
    FOR v_i IN 0 .. GREATEST(COALESCE(p_num_rooms, 1) - 1, 0) LOOP
        v_num := COALESCE(p_prefix, 'A-') || (COALESCE(p_start_number, 1) + v_i)::text;
        v_res := public.fn_hostel_create_or_update_room(
            p_institute_id,
            p_user_id,
            jsonb_build_object(
                'building_id', p_building_id,
                'floor_id', p_floor_id,
                'room_number', v_num,
                'room_code', 'RM-' || v_num,
                'room_type', p_room_type,
                'is_residential', COALESCE(p_is_residential, TRUE),
                'capacity', COALESCE(p_capacity, 1),
                'room_size_sqm', p_room_size_sqm,
                'monthly_fee', p_monthly_fee,
                'operational_status', 'AVAILABLE'
            )
        );
        IF COALESCE((v_res->>'success')::boolean, FALSE) THEN
            v_created := v_created + 1;
            v_room_id := NULLIF(v_res->'data'->>'id', '')::uuid;
            IF v_room_id IS NOT NULL AND COALESCE(p_auto_create_beds, FALSE)
               AND COALESCE(p_is_residential, FALSE) AND COALESCE(p_capacity, 0) > 0 THEN
                INSERT INTO public.hostel_beds (
                    institute_id, building_id, floor_id, room_id, bed_code, bed_type,
                    condition, status, monthly_fee, created_by, updated_by
                )
                SELECT
                    p_institute_id, p_building_id, p_floor_id, v_room_id,
                    'Bed ' || g::text, 'Single', 'GOOD', 'AVAILABLE', p_monthly_fee,
                    p_user_id, p_user_id
                FROM generate_series(1, p_capacity) AS g
                ON CONFLICT DO NOTHING;
            END IF;
        END IF;
    END LOOP;

    RETURN jsonb_build_object('count', v_created);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_work_team_add_members_batch(
    p_team_id UUID,
    p_user_ids UUID[],
    p_role TEXT DEFAULT NULL,
    p_capacity_hours NUMERIC DEFAULT 40.0,
    p_daily_hours NUMERIC DEFAULT 8.0,
    p_is_lead BOOLEAN DEFAULT FALSE,
    p_actor_name TEXT DEFAULT 'Administrator'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_team_sid UUID;
    v_names JSONB := '[]'::jsonb;
    v_count INT := 0;
    v_desc TEXT;
BEGIN
    SELECT institute_id INTO v_team_sid FROM public.work_teams WHERE id = p_team_id LIMIT 1;
    IF v_team_sid IS NULL THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    WITH src AS (
        SELECT DISTINCT ON (u.uid)
            u.uid,
            COALESCE(NULLIF(p_role, ''), NULLIF(p.designation, ''), NULLIF(p.role, ''), 'Member') AS member_role,
            COALESCE(NULLIF(p.full_name, ''), 'Member') AS uname
        FROM unnest(COALESCE(p_user_ids, ARRAY[]::UUID[])) AS u(uid)
        LEFT JOIN public.profiles p ON p.id = u.uid
    ), upserted AS (
        INSERT INTO public.work_team_members (
            institute_id, team_id, user_id, role, capacity_hours, daily_hours, is_lead
        )
        SELECT v_team_sid, p_team_id, s.uid, s.member_role,
               COALESCE(p_capacity_hours, 40.0), COALESCE(p_daily_hours, 8.0), COALESCE(p_is_lead, FALSE)
        FROM src s
        ON CONFLICT (team_id, user_id) DO UPDATE SET
            role = COALESCE(EXCLUDED.role, work_team_members.role),
            capacity_hours = COALESCE(EXCLUDED.capacity_hours, work_team_members.capacity_hours),
            daily_hours = COALESCE(EXCLUDED.daily_hours, work_team_members.daily_hours),
            is_lead = COALESCE(EXCLUDED.is_lead, work_team_members.is_lead),
            updated_at = NOW()
        RETURNING user_id
    )
    SELECT COALESCE(jsonb_agg(s.uname), '[]'::jsonb), COUNT(*)::int
    INTO v_names, v_count
    FROM src s JOIN upserted u ON u.user_id = s.uid;

    SELECT 'Added ' || v_count || ' member(s): ' ||
           COALESCE(string_agg(val, ', '), '') ||
           CASE WHEN v_count > 3 THEN '...' ELSE '' END
    INTO v_desc
    FROM (SELECT val FROM jsonb_array_elements_text(v_names) AS val LIMIT 3) t;

    INSERT INTO public.work_team_activities (institute_id, team_id, activity_type, description, actor_name)
    VALUES (v_team_sid, p_team_id, 'MEMBER_ADDED', v_desc, COALESCE(NULLIF(p_actor_name, ''), 'Administrator'));

    RETURN jsonb_build_object(
        'found', TRUE,
        'added_count', v_count,
        'members', v_names
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_salary_bulk_queue_notifications(
    p_institute_id UUID,
    p_actor_id UUID,
    p_staff_ids UUID[],
    p_month_str TEXT,
    p_channels TEXT[],
    p_custom_message TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_sid UUID;
    v_res JSONB;
    v_queued INT := 0;
BEGIN
    FOREACH v_sid IN ARRAY COALESCE(p_staff_ids, ARRAY[]::UUID[]) LOOP
        BEGIN
            v_res := public.fn_mq_enqueue_salary_notification(
                p_institute_id, p_actor_id, NULL, v_sid, p_month_str, p_channels, p_custom_message, NULL, NULL
            );
            v_queued := v_queued + COALESCE((v_res->>'queued_count')::int, 0);
        EXCEPTION WHEN OTHERS THEN NULL;
        END;
    END LOOP;
    RETURN jsonb_build_object('queued_total', v_queued);
END;
$$;
