-- ============================================================================
-- MIGRATION 596: Fix Space Availability & Booking Timeline Query Syntax
-- Resolves "invalid UNION/INTERSECT/EXCEPT ORDER BY clause" syntax error
-- by encapsulating UNION ALL in a CTE before applying custom sorting.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_space_booking_get_availability_timeline(
    p_school_id UUID DEFAULT NULL,
    p_start_date DATE DEFAULT CURRENT_DATE,
    p_end_date DATE DEFAULT CURRENT_DATE,
    p_building_id UUID DEFAULT NULL,
    p_room_type VARCHAR DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_start_date DATE := COALESCE(p_start_date, CURRENT_DATE);
    v_end_date DATE := COALESCE(p_end_date, v_start_date);
    v_result JSONB;
BEGIN
    WITH raw_spaces AS (
        -- Standard Classrooms and Rooms
        SELECT
            r.id AS room_id,
            r.name AS room_name,
            r.room_number,
            r.room_code,
            r.room_type,
            r.max_capacity,
            b.id AS building_id,
            b.name AS building_name,
            b.code AS building_code,
            f.id AS floor_id,
            f.name AS floor_name,
            'room'::TEXT AS space_domain,
            COALESCE(
                jsonb_agg(
                    jsonb_build_object(
                        'id', sb.id,
                        'booking_ref', sb.booking_ref,
                        'title', sb.title,
                        'purpose', sb.purpose,
                        'start_time', TO_CHAR(sb.start_time, 'HH12:MI AM'),
                        'end_time', TO_CHAR(sb.end_time, 'HH12:MI AM'),
                        'start_datetime', sb.start_datetime,
                        'end_datetime', sb.end_datetime,
                        'booking_date', TO_CHAR(sb.booking_date, 'YYYY-MM-DD'),
                        'duration_minutes', sb.duration_minutes,
                        'organizer_name', sb.organizer_name,
                        'organizer_role', sb.organizer_role,
                        'status', sb.status,
                        'is_approved', sb.is_approved
                    ) ORDER BY sb.start_datetime ASC
                ) FILTER (WHERE sb.id IS NOT NULL),
                '[]'::JSONB
            ) AS bookings
        FROM public.rooms r
        JOIN public.buildings b ON r.building_id = b.id
        LEFT JOIN public.building_floors f ON r.floor_id = f.id
        LEFT JOIN public.space_bookings sb
            ON (sb.room_id = r.id OR sb.facility_id = r.id)
            AND sb.booking_date >= v_start_date
            AND sb.booking_date <= v_end_date
            AND sb.deleted_at IS NULL
            AND sb.is_approved = TRUE
            AND sb.status IN ('Approved', 'Confirmed', 'Checked In', 'In Use')
        WHERE (r.school_id = p_school_id OR p_school_id IS NULL)
          AND r.deleted_at IS NULL
          AND r.is_bookable = TRUE
          AND (p_building_id IS NULL OR r.building_id = p_building_id)
          AND (p_room_type IS NULL OR p_room_type = 'All' OR r.room_type ILIKE p_room_type)
        GROUP BY r.id, r.name, r.room_number, r.room_code, r.room_type, r.max_capacity,
                 b.id, b.name, b.code, f.id, f.name

        UNION ALL

        -- Campus Facilities & Grounds (Gym, Auditorium, Swimming Pool, Labs, etc.)
        SELECT
            cf.id AS room_id,
            cf.name AS room_name,
            cf.code AS room_number,
            cf.code AS room_code,
            COALESCE(cf.category, 'Campus Facility') AS room_type,
            COALESCE(cf.capacity, 100) AS max_capacity,
            COALESCE(b.id, '00000000-0000-0000-0000-000000000000'::UUID) AS building_id,
            COALESCE(b.name, 'Campus Facilities & Grounds') AS building_name,
            COALESCE(b.code, 'FAC') AS building_code,
            cf.floor_id AS floor_id,
            COALESCE(f.name, 'Ground Level') AS floor_name,
            'facility'::TEXT AS space_domain,
            COALESCE(
                jsonb_agg(
                    jsonb_build_object(
                        'id', sb.id,
                        'booking_ref', sb.booking_ref,
                        'title', sb.title,
                        'purpose', sb.purpose,
                        'start_time', TO_CHAR(sb.start_time, 'HH12:MI AM'),
                        'end_time', TO_CHAR(sb.end_time, 'HH12:MI AM'),
                        'start_datetime', sb.start_datetime,
                        'end_datetime', sb.end_datetime,
                        'booking_date', TO_CHAR(sb.booking_date, 'YYYY-MM-DD'),
                        'duration_minutes', sb.duration_minutes,
                        'organizer_name', sb.organizer_name,
                        'organizer_role', sb.organizer_role,
                        'status', sb.status,
                        'is_approved', sb.is_approved
                    ) ORDER BY sb.start_datetime ASC
                ) FILTER (WHERE sb.id IS NOT NULL),
                '[]'::JSONB
            ) AS bookings
        FROM public.campus_facilities cf
        LEFT JOIN public.buildings b ON cf.building_id = b.id
        LEFT JOIN public.building_floors f ON cf.floor_id = f.id
        LEFT JOIN public.space_bookings sb
            ON (sb.facility_id = cf.id OR sb.room_id = cf.id)
            AND sb.booking_date >= v_start_date
            AND sb.booking_date <= v_end_date
            AND sb.deleted_at IS NULL
            AND sb.is_approved = TRUE
            AND sb.status IN ('Approved', 'Confirmed', 'Checked In', 'In Use')
        WHERE (cf.school_id = p_school_id OR p_school_id IS NULL)
          AND cf.deleted_at IS NULL
          AND (p_building_id IS NULL OR cf.building_id = p_building_id)
          AND (p_room_type IS NULL OR p_room_type = 'All' OR cf.category ILIKE p_room_type)
        GROUP BY cf.id, cf.name, cf.code, cf.category, cf.capacity,
                 b.id, b.name, b.code, f.id, f.name
    ),
    sorted_spaces AS (
        SELECT * FROM raw_spaces
        ORDER BY
            CASE
                WHEN room_name ILIKE '%Grade 4%' OR room_number = '201' THEN 0
                WHEN room_name ILIKE '%Classroom%' THEN 1
                WHEN room_name ILIKE '%Lab%' THEN 2
                ELSE 3
            END ASC,
            max_capacity DESC
    )
    SELECT jsonb_agg(
        jsonb_build_object(
            'room_id', rd.room_id,
            'room_name', rd.room_name,
            'room_number', rd.room_number,
            'room_code', rd.room_code,
            'room_type', rd.room_type,
            'capacity', rd.max_capacity,
            'building_id', rd.building_id,
            'building_name', rd.building_name,
            'building_code', rd.building_code,
            'floor_id', rd.floor_id,
            'floor_name', rd.floor_name,
            'space_domain', rd.space_domain,
            'bookings', rd.bookings
        )
    ) INTO v_result
    FROM sorted_spaces rd;

    RETURN COALESCE(v_result, '[]'::JSONB);
END;
$$;
