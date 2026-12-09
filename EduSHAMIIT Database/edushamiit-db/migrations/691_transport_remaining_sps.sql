-- Migration 691: Remaining Transportation & Fleet Stored Procedures
-- Moves remaining read/write/driver-trip queries into PostgreSQL stored procedures.

BEGIN;

-- 1) Insurance & Fitness records list
CREATE OR REPLACE FUNCTION public.fn_transport_list_insurance_fitness(
    p_school_id UUID DEFAULT NULL,
    p_vehicle_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_school_id UUID := COALESCE(p_school_id, public.fn_transport_default_school_id());
    v_rows JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(
        to_jsonb(inf) || jsonb_build_object(
            'transport_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v) || jsonb_build_object(
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no),
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), NULLIF(v.registration_no, ''), v.vehicle_no)
            ) ELSE NULL END
        ) ORDER BY inf.insurance_expiry ASC NULLS LAST, inf.created_at DESC
    ), '[]'::jsonb)
    INTO v_rows
    FROM public.vehicle_insurance_fitness inf
    LEFT JOIN public.vehicles v ON v.id = inf.vehicle_id
    WHERE (v_school_id IS NULL OR inf.school_id = v_school_id)
      AND (p_vehicle_id IS NULL OR inf.vehicle_id = p_vehicle_id);

    RETURN v_rows;
END;
$$;

-- 2) Driver Performance Summary
CREATE OR REPLACE FUNCTION public.fn_transport_driver_performance_summary(
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_school_id UUID := COALESCE(p_school_id, public.fn_transport_default_school_id());
    v_total INT := 0;
    v_avg NUMERIC := 0.0;
    v_excellent INT := 0;
    v_good INT := 0;
    v_needs INT := 0;
    v_poor INT := 0;
BEGIN
    SELECT
        COUNT(*)::INT,
        COALESCE(ROUND(AVG(weighted_score)::numeric, 1), 0.0),
        COUNT(*) FILTER (WHERE weighted_score >= 4.5)::INT,
        COUNT(*) FILTER (WHERE weighted_score >= 3.5 AND weighted_score < 4.5)::INT,
        COUNT(*) FILTER (WHERE weighted_score >= 2.5 AND weighted_score < 3.5)::INT,
        COUNT(*) FILTER (WHERE weighted_score < 2.5)::INT
    INTO v_total, v_avg, v_excellent, v_good, v_needs, v_poor
    FROM (
        SELECT (
            COALESCE(dp.attendance_score, 0.0) * 0.20 +
            COALESCE(dp.safety_score, 0.0) * 0.30 +
            COALESCE(dp.route_adherence_score, 0.0) * 0.20 +
            COALESCE(dp.vehicle_care_score, 0.0) * 0.15 +
            COALESCE(dp.feedback_score, 0.0) * 0.15
        ) AS weighted_score
        FROM public.driver_performance dp
        WHERE (v_school_id IS NULL OR dp.school_id = v_school_id)
    ) sub;

    RETURN jsonb_build_object(
        'average_score', v_avg,
        'excellent_count', v_excellent,
        'good_count', v_good,
        'needs_improvement_count', v_needs,
        'poor_count', v_poor,
        'total_count', v_total
    );
END;
$$;

-- 3) Get single Route with Driver (via profiles), Vehicle & Stops
CREATE OR REPLACE FUNCTION public.fn_transport_get_route(
    p_school_id UUID DEFAULT NULL,
    p_route_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_school_id UUID := COALESCE(p_school_id, public.fn_transport_default_school_id());
    v_route JSONB;
    v_stops JSONB := '[]'::jsonb;
BEGIN
    SELECT to_jsonb(r) || jsonb_build_object(
        'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no),
        'bus_number', COALESCE(NULLIF(v.bus_number, ''), NULLIF(v.registration_no, ''), v.vehicle_no),
        'driver_name', COALESCE(NULLIF(p.full_name, ''), NULLIF(v.driver_name, ''), ''),
        'drivers', CASE WHEN d.id IS NOT NULL THEN to_jsonb(d) || jsonb_build_object(
            'name', COALESCE(p.full_name, ''),
            'full_name', COALESCE(p.full_name, ''),
            'phone', COALESCE(p.phone, ''),
            'email', COALESCE(p.email, '')
        ) ELSE NULL END,
        'vehicles', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v) || jsonb_build_object(
            'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no),
            'bus_number', COALESCE(NULLIF(v.bus_number, ''), NULLIF(v.registration_no, ''), v.vehicle_no)
        ) ELSE NULL END,
        'bus_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v) ELSE NULL END,
        'transport_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v) ELSE NULL END
    )
    INTO v_route
    FROM public.transport_routes r
    LEFT JOIN public.drivers d ON d.id = r.driver_id
    LEFT JOIN public.profiles p ON p.id = d.profile_id
    LEFT JOIN public.vehicles v ON v.id = r.vehicle_id
    WHERE r.id = p_route_id
      AND (v_school_id IS NULL OR r.school_id = v_school_id)
    LIMIT 1;

    IF v_route IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT COALESCE(jsonb_agg(to_jsonb(s) ORDER BY s.stop_order ASC), '[]'::jsonb)
    INTO v_stops
    FROM public.transport_route_stops s
    WHERE s.route_id = p_route_id
      AND COALESCE(s.status, 'Active') <> 'Deleted';

    RETURN jsonb_build_object(
        'route', v_route,
        'stops', v_stops
    );
END;
$$;

-- 4) List Stops with pagination, filtering & bus enrichment
CREATE OR REPLACE FUNCTION public.fn_transport_list_stops(
    p_school_id UUID DEFAULT NULL,
    p_route_id UUID DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_stop_type TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_include_deleted BOOLEAN DEFAULT FALSE,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_school_id UUID := COALESCE(p_school_id, public.fn_transport_default_school_id());
    v_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_page_size INT := LEAST(500, GREATEST(1, COALESCE(p_page_size, 20)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_total INT := 0;
    v_stops JSONB := '[]'::jsonb;
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
BEGIN
    WITH enriched AS (
        SELECT
            s.*,
            COALESCE(NULLIF(s.stop_code, ''), 'ST-' || LPAD(COALESCE(s.stop_order, ROW_NUMBER() OVER (ORDER BY s.stop_order ASC))::TEXT, 3, '0')) AS computed_stop_code,
            COALESCE(v.id, dv.id) AS resolved_vehicle_id,
            COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, NULLIF(dv.registration_no, ''), dv.vehicle_no) AS bus_label,
            r.route_name,
            to_jsonb(r) AS route_json
        FROM public.transport_route_stops s
        LEFT JOIN public.transport_routes r ON r.id = s.route_id
        LEFT JOIN public.vehicles v ON v.id = r.vehicle_id
        LEFT JOIN public.drivers d ON d.id = r.driver_id
        LEFT JOIN public.vehicles dv ON dv.id = d.assigned_vehicle_id
        WHERE (v_school_id IS NULL OR s.school_id = v_school_id)
          AND (p_route_id IS NULL OR s.route_id = p_route_id)
          AND (
              (NULLIF(p_status, '') IS NOT NULL AND p_status <> 'All' AND s.status = p_status)
              OR ((NULLIF(p_status, '') IS NULL OR p_status = 'All') AND (COALESCE(p_include_deleted, FALSE) OR COALESCE(s.status, 'Active') <> 'Deleted'))
          )
          AND (NULLIF(p_stop_type, '') IS NULL OR p_stop_type = 'All' OR s.stop_type = p_stop_type)
    ),
    filtered AS (
        SELECT *
        FROM enriched e
        WHERE v_search IS NULL
           OR LOWER(COALESCE(e.computed_stop_code, '')) LIKE '%' || v_search || '%'
           OR LOWER(COALESCE(e.stop_name, '')) LIKE '%' || v_search || '%'
           OR LOWER(COALESCE(e.route_name, '')) LIKE '%' || v_search || '%'
    )
    SELECT COUNT(*)::INT INTO v_total FROM filtered;

    WITH enriched AS (
        SELECT
            s.*,
            COALESCE(NULLIF(s.stop_code, ''), 'ST-' || LPAD(COALESCE(s.stop_order, ROW_NUMBER() OVER (ORDER BY s.stop_order ASC))::TEXT, 3, '0')) AS computed_stop_code,
            COALESCE(v.id, dv.id) AS resolved_vehicle_id,
            COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, NULLIF(dv.registration_no, ''), dv.vehicle_no) AS bus_label,
            r.route_name,
            to_jsonb(r) AS route_json
        FROM public.transport_route_stops s
        LEFT JOIN public.transport_routes r ON r.id = s.route_id
        LEFT JOIN public.vehicles v ON v.id = r.vehicle_id
        LEFT JOIN public.drivers d ON d.id = r.driver_id
        LEFT JOIN public.vehicles dv ON dv.id = d.assigned_vehicle_id
        WHERE (v_school_id IS NULL OR s.school_id = v_school_id)
          AND (p_route_id IS NULL OR s.route_id = p_route_id)
          AND (
              (NULLIF(p_status, '') IS NOT NULL AND p_status <> 'All' AND s.status = p_status)
              OR ((NULLIF(p_status, '') IS NULL OR p_status = 'All') AND (COALESCE(p_include_deleted, FALSE) OR COALESCE(s.status, 'Active') <> 'Deleted'))
          )
          AND (NULLIF(p_stop_type, '') IS NULL OR p_stop_type = 'All' OR s.stop_type = p_stop_type)
    ),
    filtered AS (
        SELECT *
        FROM enriched e
        WHERE v_search IS NULL
           OR LOWER(COALESCE(e.computed_stop_code, '')) LIKE '%' || v_search || '%'
           OR LOWER(COALESCE(e.stop_name, '')) LIKE '%' || v_search || '%'
           OR LOWER(COALESCE(e.route_name, '')) LIKE '%' || v_search || '%'
        ORDER BY e.stop_order ASC, e.created_at ASC
        LIMIT v_page_size OFFSET v_offset
    )
    SELECT COALESCE(jsonb_agg(
        (to_jsonb(f) - 'route_json' - 'computed_stop_code' - 'resolved_vehicle_id' - 'bus_label' - 'route_name') || jsonb_build_object(
            'stop_code', f.computed_stop_code,
            'assigned_bus', COALESCE(f.bus_label, 'Unassigned'),
            'transport_routes', CASE WHEN f.route_json IS NOT NULL THEN f.route_json || jsonb_build_object(
                'assigned_bus', COALESCE(f.bus_label, 'Unassigned'),
                'bus_number', COALESCE(f.bus_label, 'Unassigned'),
                'vehicle_id', f.resolved_vehicle_id
            ) ELSE NULL END
        )
    ), '[]'::jsonb)
    INTO v_stops
    FROM filtered f;

    RETURN jsonb_build_object(
        'stops', v_stops,
        'total', v_total,
        'page', v_page,
        'page_size', v_page_size,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_page_size)::INT)
    );
END;
$$;

-- 5) Driver Update Students Boarding/Drop Status (Atomic + Onboard Count Sync)
CREATE OR REPLACE FUNCTION public.fn_transport_update_students_status(
    p_school_id UUID,
    p_trip_id UUID,
    p_actor_id UUID DEFAULT NULL,
    p_students JSONB DEFAULT '[]'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_trip RECORD;
    v_item JSONB;
    v_student_id UUID;
    v_status TEXT;
    v_stop_id UUID;
    v_drop_stop_id UUID;
    v_default_pickup UUID;
    v_onboard INT := 0;
    v_notified UUID[] := ARRAY[]::UUID[];
BEGIN
    SELECT id, school_id, route_id, vehicle_id INTO v_trip
    FROM public.vehicle_trips
    WHERE id = p_trip_id
    LIMIT 1;

    IF v_trip.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Trip not found');
    END IF;

    FOR v_item IN SELECT * FROM jsonb_array_elements(COALESCE(p_students, '[]'::jsonb))
    LOOP
        BEGIN
            v_student_id := NULLIF(v_item->>'student_id', '')::UUID;
        EXCEPTION WHEN OTHERS THEN
            v_student_id := NULL;
        END;
        IF v_student_id IS NULL THEN
            CONTINUE;
        END IF;

        v_status := COALESCE(NULLIF(v_item->>'status', ''), 'yet_to_pick');
        BEGIN
            v_stop_id := NULLIF(v_item->>'stop_id', '')::UUID;
        EXCEPTION WHEN OTHERS THEN
            v_stop_id := NULL;
        END;
        BEGIN
            v_drop_stop_id := COALESCE(NULLIF(v_item->>'drop_stop_id', '')::UUID, v_stop_id);
        EXCEPTION WHEN OTHERS THEN
            v_drop_stop_id := v_stop_id;
        END;

        IF v_stop_id IS NULL THEN
            SELECT COALESCE(st.transport_stop_id, st.stop_id)
            INTO v_default_pickup
            FROM public.student_transport st
            WHERE st.student_id = v_student_id
            LIMIT 1;
            v_stop_id := v_default_pickup;
        END IF;

        IF v_status = 'dropped' THEN
            INSERT INTO public.student_trip_logs (
                school_id, trip_id, student_id, stop_id, drop_stop_id, status, updated_at, created_by, updated_by
            )
            VALUES (
                COALESCE(p_school_id, v_trip.school_id), p_trip_id, v_student_id, v_stop_id, v_drop_stop_id, 'dropped', now(), p_actor_id, p_actor_id
            )
            ON CONFLICT (trip_id, student_id) DO UPDATE SET
                status = 'dropped',
                drop_stop_id = COALESCE(EXCLUDED.drop_stop_id, student_trip_logs.drop_stop_id),
                updated_at = now(),
                updated_by = COALESCE(p_actor_id, student_trip_logs.updated_by);
            v_notified := array_append(v_notified, v_student_id);
        ELSE
            INSERT INTO public.student_trip_logs (
                school_id, trip_id, student_id, stop_id, drop_stop_id, status, updated_at, created_by, updated_by
            )
            VALUES (
                COALESCE(p_school_id, v_trip.school_id),
                p_trip_id,
                v_student_id,
                v_stop_id,
                CASE WHEN v_status IN ('picked', 'yet_to_pick', 'absent') THEN NULL ELSE v_drop_stop_id END,
                v_status,
                now(),
                p_actor_id,
                p_actor_id
            )
            ON CONFLICT (trip_id, student_id) DO UPDATE SET
                status = EXCLUDED.status,
                stop_id = COALESCE(EXCLUDED.stop_id, student_trip_logs.stop_id),
                drop_stop_id = CASE WHEN EXCLUDED.status IN ('picked', 'yet_to_pick', 'absent') THEN NULL ELSE student_trip_logs.drop_stop_id END,
                updated_at = now(),
                updated_by = COALESCE(p_actor_id, student_trip_logs.updated_by);
            IF v_status = 'picked' THEN
                v_notified := array_append(v_notified, v_student_id);
            END IF;
        END IF;
    END LOOP;

    SELECT COUNT(*)::INT INTO v_onboard
    FROM public.student_trip_logs
    WHERE trip_id = p_trip_id AND status = 'picked';

    IF v_trip.route_id IS NOT NULL THEN
        UPDATE public.transport_routes SET students_on_board = v_onboard, updated_at = now() WHERE id = v_trip.route_id;
    END IF;
    IF v_trip.vehicle_id IS NOT NULL THEN
        UPDATE public.vehicles SET students_on_board = v_onboard, updated_at = now() WHERE id = v_trip.vehicle_id;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'students_on_board', v_onboard,
        'notified_student_ids', to_jsonb(v_notified)
    );
END;
$$;

-- 6) Complete Stop & advance route next_stop
CREATE OR REPLACE FUNCTION public.fn_transport_complete_stop(
    p_school_id UUID,
    p_trip_id UUID,
    p_stop_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_trip RECORD;
    v_stop RECORD;
    v_next RECORD;
    v_now TIMESTAMPTZ := now();
BEGIN
    SELECT id, school_id, route_id INTO v_trip FROM public.vehicle_trips WHERE id = p_trip_id LIMIT 1;
    IF v_trip.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Trip not found');
    END IF;

    INSERT INTO public.trip_stop_logs (school_id, trip_id, stop_id, status, actual_arrival, updated_at, created_by, updated_by)
    VALUES (COALESCE(p_school_id, v_trip.school_id), p_trip_id, p_stop_id, 'completed', v_now, v_now, p_actor_id, p_actor_id)
    ON CONFLICT (trip_id, stop_id) DO UPDATE SET
        status = 'completed',
        actual_arrival = COALESCE(trip_stop_logs.actual_arrival, v_now),
        updated_at = v_now,
        updated_by = COALESCE(p_actor_id, trip_stop_logs.updated_by);

    SELECT route_id, stop_order, stop_name INTO v_stop
    FROM public.transport_route_stops WHERE id = p_stop_id LIMIT 1;

    IF v_stop.route_id IS NOT NULL THEN
        SELECT stop_name, estimated_arrival INTO v_next
        FROM public.transport_route_stops
        WHERE route_id = v_stop.route_id
          AND COALESCE(status, 'Active') <> 'Deleted'
          AND stop_order > COALESCE(v_stop.stop_order, 0)
        ORDER BY stop_order ASC
        LIMIT 1;

        IF v_next.stop_name IS NOT NULL THEN
            UPDATE public.transport_routes
            SET next_stop = v_next.stop_name,
                next_stop_eta = v_next.estimated_arrival,
                updated_at = v_now
            WHERE id = v_stop.route_id;
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'stop_name', v_stop.stop_name,
        'next_stop', v_next.stop_name,
        'actual_arrival', v_now
    );
END;
$$;

-- 7) Driver End Trip
CREATE OR REPLACE FUNCTION public.fn_transport_driver_end_trip(
    p_school_id UUID,
    p_trip_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_trip RECORD;
    v_now TIMESTAMPTZ := now();
BEGIN
    SELECT id, school_id, route_id, vehicle_id INTO v_trip
    FROM public.vehicle_trips WHERE id = p_trip_id LIMIT 1;

    IF v_trip.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Trip not found');
    END IF;

    UPDATE public.vehicle_trips
    SET status = 'completed',
        actual_end = v_now,
        updated_at = v_now,
        updated_by = COALESCE(p_actor_id, updated_by)
    WHERE id = p_trip_id;

    IF v_trip.route_id IS NOT NULL THEN
        UPDATE public.transport_routes
        SET live_status = 'offline',
            is_visible = FALSE,
            students_on_board = 0,
            updated_at = v_now
        WHERE id = v_trip.route_id;
    END IF;

    IF v_trip.vehicle_id IS NOT NULL THEN
        UPDATE public.vehicles
        SET live_status = 'offline',
            is_visible = FALSE,
            students_on_board = 0,
            updated_at = v_now
        WHERE id = v_trip.vehicle_id;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'trip_status', 'completed',
        'actual_end', v_now
    );
END;
$$;

-- 8) Update Trip Location (Atomic trip + telemetry log + route/vehicle live position)
DROP FUNCTION IF EXISTS public.fn_transport_update_trip_location(UUID, UUID, DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION, INT, INT, DOUBLE PRECISION);
CREATE OR REPLACE FUNCTION public.fn_transport_update_trip_location(
    p_school_id UUID,
    p_trip_id UUID,
    p_lat DOUBLE PRECISION,
    p_lng DOUBLE PRECISION,
    p_speed DOUBLE PRECISION DEFAULT 0.0,
    p_heading DOUBLE PRECISION DEFAULT 0.0,
    p_accuracy_m DOUBLE PRECISION DEFAULT NULL,
    p_live_status TEXT DEFAULT NULL,
    p_students_on_board INT DEFAULT NULL,
    p_bus_position_ratio DOUBLE PRECISION DEFAULT NULL,
    p_current_stop_index INT DEFAULT NULL,
    p_elapsed_seconds INT DEFAULT NULL,
    p_distance_km DOUBLE PRECISION DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_trip RECORD;
    v_vehicle_id UUID;
    v_route_id UUID;
    v_now TIMESTAMPTZ := now();
BEGIN
    SELECT id, school_id, route_id, vehicle_id, status INTO v_trip
    FROM public.vehicle_trips WHERE id = p_trip_id LIMIT 1;

    IF v_trip.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Trip not found');
    END IF;

    IF v_trip.status = 'paused' THEN
        RETURN jsonb_build_object('success', TRUE, 'skipped', TRUE, 'message', 'Location update skipped while trip is paused');
    END IF;

    v_route_id := v_trip.route_id;
    v_vehicle_id := v_trip.vehicle_id;
    IF v_vehicle_id IS NULL AND v_route_id IS NOT NULL THEN
        SELECT vehicle_id INTO v_vehicle_id FROM public.transport_routes WHERE id = v_route_id LIMIT 1;
    END IF;

    UPDATE public.vehicle_trips
    SET current_lat = p_lat,
        current_lng = p_lng,
        bus_position_ratio = COALESCE(p_bus_position_ratio, bus_position_ratio),
        current_stop_index = COALESCE(p_current_stop_index, current_stop_index),
        elapsed_seconds = COALESCE(p_elapsed_seconds, elapsed_seconds),
        distance_km = COALESCE(p_distance_km, distance_km),
        updated_at = v_now
    WHERE id = p_trip_id;

    IF v_vehicle_id IS NOT NULL THEN
        INSERT INTO public.vehicle_location_logs (
            school_id, vehicle_id, route_id, trip_id, latitude, longitude, speed, heading, accuracy_m, recorded_at, created_at
        ) VALUES (
            COALESCE(p_school_id, v_trip.school_id), v_vehicle_id, v_route_id, p_trip_id, p_lat, p_lng,
            COALESCE(p_speed, 0.0), COALESCE(p_heading, 0.0), p_accuracy_m, v_now, v_now
        );

        UPDATE public.vehicles
        SET current_lat = p_lat,
            current_lng = p_lng,
            speed = COALESCE(p_speed, 0.0),
            heading = COALESCE(p_heading, 0.0),
            last_ping_at = v_now,
            live_status = COALESCE(NULLIF(p_live_status, ''), CASE WHEN live_status IN ('offline', 'idle') OR live_status IS NULL THEN 'on_route' ELSE live_status END),
            students_on_board = COALESCE(p_students_on_board, students_on_board),
            is_visible = TRUE,
            updated_at = v_now
        WHERE id = v_vehicle_id;
    END IF;

    IF v_route_id IS NOT NULL THEN
        UPDATE public.transport_routes
        SET latitude = p_lat,
            longitude = p_lng,
            live_status = COALESCE(NULLIF(p_live_status, ''), CASE WHEN live_status IN ('offline', 'idle') OR live_status IS NULL THEN 'on_route' ELSE live_status END),
            students_on_board = COALESCE(p_students_on_board, students_on_board),
            is_visible = TRUE,
            updated_at = v_now
        WHERE id = v_route_id;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'skipped', FALSE,
        'trip_id', p_trip_id,
        'route_id', v_route_id,
        'vehicle_id', v_vehicle_id,
        'recorded_at', v_now
    );
END;
$$;

-- 9) Hydrate Trip State (Route + Driver Profile + Vehicle + Stops + Students Context)
CREATE OR REPLACE FUNCTION public.fn_transport_get_trip_state(
    p_school_id UUID DEFAULT NULL,
    p_trip_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_trip RECORD;
    v_route JSONB := '{}'::jsonb;
    v_stops JSONB := '[]'::jsonb;
    v_students JSONB := '[]'::jsonb;
    v_ctx JSONB := '{}'::jsonb;
    v_dur INT := 0;
BEGIN
    SELECT * INTO v_trip
    FROM public.vehicle_trips
    WHERE id = p_trip_id
      AND (p_school_id IS NULL OR school_id = p_school_id)
    LIMIT 1;

    IF v_trip.id IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT
        to_jsonb(r) || jsonb_build_object(
            'drivers', CASE WHEN d.id IS NOT NULL THEN to_jsonb(d) || jsonb_build_object(
                'name', COALESCE(p.full_name, ''),
                'full_name', COALESCE(p.full_name, ''),
                'phone', COALESCE(p.phone, ''),
                'email', COALESCE(p.email, '')
            ) ELSE NULL END,
            'vehicles', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v) || jsonb_build_object(
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no),
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), NULLIF(v.registration_no, ''), v.vehicle_no)
            ) ELSE NULL END,
            'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, 'Assigned Bus'),
            'bus_number', COALESCE(NULLIF(v.bus_number, ''), NULLIF(v.registration_no, ''), v.vehicle_no, 'Assigned Bus'),
            'assigned_bus', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, 'Assigned Bus'),
            'travel_time_mins', public.fn_transport_calc_duration_mins(r.start_time::TEXT, r.end_time::TEXT),
            'estimated_duration_mins', public.fn_transport_calc_duration_mins(r.start_time::TEXT, r.end_time::TEXT)
        )
    INTO v_route
    FROM public.transport_routes r
    LEFT JOIN public.drivers d ON d.id = r.driver_id
    LEFT JOIN public.profiles p ON p.id = d.profile_id
    LEFT JOIN public.vehicles v ON v.id = COALESCE(v_trip.vehicle_id, r.vehicle_id)
    WHERE r.id = v_trip.route_id
    LIMIT 1;

    v_route := COALESCE(v_route, '{}'::jsonb);

    BEGIN
        v_ctx := COALESCE(public.fn_get_driver_trip_students_context(v_trip.id, v_trip.route_id), '{}'::jsonb);
    EXCEPTION WHEN OTHERS THEN
        v_ctx := '{}'::jsonb;
    END;

    WITH ctx_stops AS (
        SELECT
            (elem->>'stop_id')::UUID AS stop_id,
            COALESCE((elem->>'total_students')::INT, 0) AS total_students,
            COALESCE((elem->>'absent_or_leave_count')::INT, 0) AS absent_or_leave_count,
            COALESCE((elem->>'all_students_absent')::BOOLEAN, FALSE) AS all_students_absent
        FROM jsonb_array_elements(COALESCE(v_ctx->'stops', '[]'::jsonb)) elem
        WHERE NULLIF(elem->>'stop_id', '') IS NOT NULL
    )
    SELECT COALESCE(jsonb_agg(
        to_jsonb(s) || jsonb_build_object(
            'status', COALESCE(tsl.status, 'pending'),
            'actual_arrival', tsl.actual_arrival,
            'total_students', COALESCE(cs.total_students, 0),
            'absent_or_leave_count', COALESCE(cs.absent_or_leave_count, 0),
            'all_students_absent', COALESCE(cs.all_students_absent, FALSE)
        ) ORDER BY s.stop_order ASC
    ), '[]'::jsonb)
    INTO v_stops
    FROM public.transport_route_stops s
    LEFT JOIN public.trip_stop_logs tsl ON tsl.trip_id = v_trip.id AND tsl.stop_id = s.id
    LEFT JOIN ctx_stops cs ON cs.stop_id = s.id
    WHERE s.route_id = v_trip.route_id
      AND COALESCE(s.status, 'Active') <> 'Deleted';

    WITH ctx_students AS (
        SELECT
            (elem->>'student_id')::UUID AS student_id,
            elem
        FROM jsonb_array_elements(COALESCE(v_ctx->'students', '[]'::jsonb)) elem
        WHERE NULLIF(elem->>'student_id', '') IS NOT NULL
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', sa.student_id,
            'full_name', COALESCE(p.full_name, 'Student'),
            'class_name', COALESCE(p.class, 'N/A'),
            'roll_number', COALESCE(p.roll_number::TEXT, ''),
            'phone', COALESCE(p.phone, ''),
            'avatar_url', p.avatar_url,
            'stop_id', COALESCE(sa.transport_stop_id, sa.stop_id),
            'seat_no', sa.seat_no,
            'status', CASE
                WHEN COALESCE(stl.status, 'yet_to_pick') = 'yet_to_pick'
                     AND (COALESCE((cs.elem->>'on_leave')::BOOLEAN, FALSE) OR COALESCE(cs.elem->>'availability_status', 'going') = 'not_travelling')
                THEN 'absent'
                ELSE COALESCE(stl.status, 'yet_to_pick')
            END,
            'drop_stop_id', stl.drop_stop_id,
            'on_leave', COALESCE((cs.elem->>'on_leave')::BOOLEAN, FALSE),
            'leave_type', cs.elem->>'leave_type',
            'leave_reason', cs.elem->>'leave_reason',
            'leave_start_date', cs.elem->>'leave_start_date',
            'leave_end_date', cs.elem->>'leave_end_date',
            'availability_status', COALESCE(cs.elem->>'availability_status', CASE WHEN COALESCE((cs.elem->>'on_leave')::BOOLEAN, FALSE) THEN 'not_travelling' ELSE 'going' END),
            'availability_note', COALESCE(cs.elem->>'availability_note', ''),
            'share_location', COALESCE((cs.elem->>'share_location')::BOOLEAN, FALSE),
            'student_latitude', cs.elem->'student_latitude',
            'student_longitude', cs.elem->'student_longitude',
            'location_updated_at', cs.elem->>'location_updated_at'
        )
    ), '[]'::jsonb)
    INTO v_students
    FROM public.student_transport sa
    LEFT JOIN public.profiles p ON p.id = sa.student_id
    LEFT JOIN public.student_trip_logs stl ON stl.trip_id = v_trip.id AND stl.student_id = sa.student_id
    LEFT JOIN ctx_students cs ON cs.student_id = sa.student_id
    WHERE sa.transport_route_id = v_trip.route_id OR sa.route_id = v_trip.route_id;

    RETURN jsonb_build_object(
        'trip', to_jsonb(v_trip) || jsonb_build_object(
            'registration_no', v_route->>'registration_no',
            'bus_number', v_route->>'bus_number'
        ),
        'status', COALESCE(v_trip.status, 'scheduled'),
        'trip_id', v_trip.id,
        'route', v_route,
        'stops', v_stops,
        'students', v_students
    );
END;
$$;

COMMIT;
