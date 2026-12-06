-- ============================================================================
-- Migration 678: Fix Student Transport Unassigned RECORD Dereferences & Calendar Columns
-- Date: 2026-12-05
-- Fixes:
--   1. Live DB missing columns on public.schedules / public.schedule_participants
--      (recurring_parent_id, audience_type, target_roles, target_classes, etc.)
--      causing fn_create_schedule / POST /api/schedules 500 UndefinedColumn errors.
--   2. PL/pgSQL "record v_vehicle/v_trip/v_driver/v_avail is not assigned yet"
--      in fn_get_student_transport_overview, fn_get_student_transport_schedule,
--      and fn_get_student_my_bus_and_pass when optional relations are NULL.
-- ============================================================================

-- 1. Idempotently ensure all expected schedule & participant columns exist
ALTER TABLE public.schedules
    ADD COLUMN IF NOT EXISTS recurring_parent_id UUID REFERENCES public.schedules(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS original_instance_date DATE,
    ADD COLUMN IF NOT EXISTS recurrence_exception_type VARCHAR(30) DEFAULT 'none',
    ADD COLUMN IF NOT EXISTS audience_type TEXT DEFAULT 'individual',
    ADD COLUMN IF NOT EXISTS target_roles JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS target_classes JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS target_class_sections JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS target_user_ids JSONB DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS route_id UUID;

ALTER TABLE public.schedule_participants
    ADD COLUMN IF NOT EXISTS class_id UUID,
    ADD COLUMN IF NOT EXISTS section_id UUID,
    ADD COLUMN IF NOT EXISTS target_subject_id UUID,
    ADD COLUMN IF NOT EXISTS target_subject TEXT;

CREATE INDEX IF NOT EXISTS idx_schedules_recurring_parent
    ON public.schedules(recurring_parent_id)
    WHERE recurring_parent_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_sched_part_class_sec_subj
    ON public.schedule_participants (class_id, section_id, target_subject_id);

-- 2. Rewrite fn_get_student_transport_overview with safe scalar extraction (never reads unassigned RECORD fields)
CREATE OR REPLACE FUNCTION public.fn_get_student_transport_overview(
    p_school_id UUID,
    p_student_id UUID,
    p_trip_type TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_today DATE := (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE;
    v_student RECORD;
    v_assign RECORD;
    v_route_id UUID;
    v_pickup_stop_id UUID;
    v_drop_stop_id UUID;
    v_route RECORD;
    v_has_route BOOLEAN := FALSE;

    -- Extracted route scalars
    v_route_code TEXT := '';
    v_route_name TEXT := '';
    v_route_type TEXT := 'Pickup & Drop';
    v_route_distance NUMERIC := 0;
    v_route_start TIME;
    v_route_end TIME;
    v_route_live_status TEXT := 'offline';
    v_route_next_stop TEXT := '';
    v_route_next_stop_eta TEXT := '';
    v_route_delay INT := 0;
    v_route_assistant_name TEXT := '';
    v_route_assistant_phone TEXT := '';
    v_route_lat NUMERIC;
    v_route_lng NUMERIC;
    v_route_updated TIMESTAMPTZ;
    v_route_avg_speed NUMERIC := 25.0;
    v_route_vehicle_id UUID;
    v_route_driver_id UUID;

    -- Extracted vehicle scalars & JSON
    v_vehicle RECORD;
    v_has_vehicle BOOLEAN := FALSE;
    v_veh_lat NUMERIC;
    v_veh_lng NUMERIC;
    v_veh_speed NUMERIC := 0;
    v_veh_heading NUMERIC := 0;
    v_veh_last_ping TIMESTAMPTZ;
    v_veh_delay INT;
    v_veh_live_status TEXT;
    v_vehicle_json JSONB := NULL;

    -- Extracted driver scalars & JSON
    v_driver RECORD;
    v_has_driver BOOLEAN := FALSE;
    v_driver_json JSONB := NULL;

    -- Extracted trip scalars & JSON
    v_trip RECORD;
    v_has_trip BOOLEAN := FALSE;
    v_trip_id UUID;
    v_trip_status TEXT;
    v_trip_type TEXT;
    v_trip_lat NUMERIC;
    v_trip_lng NUMERIC;
    v_trip_updated TIMESTAMPTZ;
    v_trip_actual_start TIMESTAMPTZ;
    v_trip_actual_end TIMESTAMPTZ;
    v_trip_cancel_reason TEXT;
    v_trip_delay INT;
    v_trip_json JSONB := NULL;

    -- Extracted availability & leave scalars
    v_avail RECORD;
    v_has_avail BOOLEAN := FALSE;
    v_avail_status TEXT;
    v_avail_json JSONB;

    v_leave RECORD;
    v_has_leave BOOLEAN := FALSE;
    v_leave_json JSONB := NULL;

    v_direction TEXT := 'pickup';
    v_lat NUMERIC;
    v_lng NUMERIC;
    v_speed NUMERIC := 0;
    v_heading NUMERIC := 0;
    v_last_ping TIMESTAMPTZ;
    v_age_sec INT;
    v_gps_status TEXT := 'unavailable';
    v_is_stale BOOLEAN := TRUE;
    v_gps_warning TEXT;
    v_stu_log_status TEXT := 'yet_to_pick';
    v_stops JSONB := '[]'::JSONB;
    v_stop_rec RECORD;
    v_completed_count INT := 0;
    v_total_stops INT := 0;

    v_has_pickup BOOLEAN := FALSE;
    v_my_pickup_name TEXT := 'Assigned Stop';
    v_my_pickup_time TIME;
    v_my_pickup_landmark TEXT := '';
    v_my_pickup_lat NUMERIC;
    v_my_pickup_lng NUMERIC;

    v_has_drop BOOLEAN := FALSE;
    v_my_drop_name TEXT := 'Assigned Stop';
    v_my_drop_time TIME;

    v_has_school_stop BOOLEAN := FALSE;
    v_school_stop_eta TIME;
    v_school_stop_lat NUMERIC;
    v_school_stop_lng NUMERIC;
    v_school_completed BOOLEAN := FALSE;

    v_has_next_stop BOOLEAN := FALSE;
    v_next_stop_name TEXT;

    v_dist_my_stop_km NUMERIC;
    v_dist_school_km NUMERIC;
    v_eta_my_stop_min INT;
    v_eta_school_min INT;
    v_next_stop_eta_min INT;
    v_calc_code TEXT := 'trip_not_started';
    v_calc_label TEXT := 'Trip not started yet';
    v_calc_sub TEXT := 'Waiting for driver to start the trip';
    v_calc_tone TEXT := 'neutral';
    v_timeline JSONB := '[]'::JSONB;
    v_recent_updates JSONB := '[]'::JSONB;
    v_contacts JSONB := '[]'::JSONB;
    v_dur_mins INT := 0;
    v_avg_speed NUMERIC := 25.0;
    v_my_stop_completed BOOLEAN := FALSE;
    v_my_stop_idx INT := 0;
    v_idx INT := 0;
    v_stop_dist NUMERIC;
    v_stop_eta INT;
    v_effective_delay INT := 0;
BEGIN
    SELECT id, full_name, class, roll_number, phone, avatar_url
    INTO v_student
    FROM public.profiles
    WHERE id = p_student_id AND school_id = p_school_id;

    IF NOT FOUND OR v_student.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Student not found');
    END IF;

    SELECT * INTO v_assign
    FROM public.student_transport
    WHERE school_id = p_school_id AND student_id = p_student_id
    LIMIT 1;

    IF NOT FOUND OR v_assign.id IS NULL THEN
        RETURN jsonb_build_object(
            'success', true,
            'assigned', false,
            'student', jsonb_build_object(
                'id', v_student.id,
                'full_name', v_student.full_name,
                'class_name', COALESCE(v_student.class, ''),
                'roll_number', COALESCE(v_student.roll_number::TEXT, ''),
                'avatar_url', v_student.avatar_url
            ),
            'message', 'No school bus route assigned yet. Contact Transport Office or submit a route request.'
        );
    END IF;

    v_route_id := COALESCE(v_assign.transport_route_id, v_assign.route_id);
    v_pickup_stop_id := COALESCE(v_assign.transport_stop_id, v_assign.stop_id);
    v_drop_stop_id := COALESCE(v_assign.drop_stop_id, v_pickup_stop_id);

    IF v_route_id IS NOT NULL THEN
        SELECT * INTO v_route
        FROM public.transport_routes
        WHERE id = v_route_id AND school_id = p_school_id;
        v_has_route := FOUND AND (v_route.id IS NOT NULL);

        IF NOT v_has_route THEN
            SELECT * INTO v_route
            FROM public.transport_routes
            WHERE vehicle_id = v_route_id AND school_id = p_school_id
            LIMIT 1;
            v_has_route := FOUND AND (v_route.id IS NOT NULL);
            IF v_has_route THEN
                v_route_id := v_route.id;
            END IF;
        END IF;
    END IF;

    IF NOT v_has_route THEN
        RETURN jsonb_build_object(
            'success', true,
            'assigned', false,
            'student', jsonb_build_object(
                'id', v_student.id,
                'full_name', v_student.full_name,
                'class_name', COALESCE(v_student.class, ''),
                'roll_number', COALESCE(v_student.roll_number::TEXT, ''),
                'avatar_url', v_student.avatar_url
            ),
            'message', 'Assigned bus route is no longer active. Contact Transport Office or submit a route request.'
        );
    END IF;

    v_route_code := COALESCE(v_route.route_code, '');
    v_route_name := COALESCE(v_route.route_name, '');
    v_route_type := COALESCE(v_route.route_type, 'Pickup & Drop');
    v_route_distance := COALESCE(v_route.distance_km, 0);
    v_route_start := v_route.start_time;
    v_route_end := v_route.end_time;
    v_route_live_status := COALESCE(v_route.live_status, 'offline');
    v_route_next_stop := COALESCE(v_route.next_stop, '');
    v_route_next_stop_eta := COALESCE(v_route.next_stop_eta, '');
    v_route_delay := COALESCE(v_route.delay_minutes, 0);
    v_route_assistant_name := COALESCE(v_route.assistant_name, '');
    v_route_assistant_phone := COALESCE(v_route.assistant_phone, '');
    v_route_lat := v_route.latitude;
    v_route_lng := v_route.longitude;
    v_route_updated := v_route.updated_at;
    v_route_avg_speed := COALESCE(NULLIF(v_route.avg_speed_kmh, 0), 25.0);
    v_route_vehicle_id := v_route.vehicle_id;
    v_route_driver_id := v_route.driver_id;

    IF v_route_vehicle_id IS NOT NULL THEN
        SELECT * INTO v_vehicle FROM public.vehicles WHERE id = v_route_vehicle_id;
        v_has_vehicle := FOUND AND (v_vehicle.id IS NOT NULL);
        IF v_has_vehicle THEN
            v_veh_lat := v_vehicle.current_lat;
            v_veh_lng := v_vehicle.current_lng;
            v_veh_speed := COALESCE(v_vehicle.speed, 0);
            v_veh_heading := COALESCE(v_vehicle.heading, 0);
            v_veh_last_ping := v_vehicle.last_ping_at;
            v_veh_delay := v_vehicle.delay_minutes;
            v_veh_live_status := v_vehicle.live_status;
            v_vehicle_json := jsonb_build_object(
                'id', v_vehicle.id,
                'bus_number', COALESCE(NULLIF(v_vehicle.bus_number, ''), NULLIF(v_vehicle.registration_no, ''), v_vehicle.vehicle_no, 'School Bus'),
                'registration_no', COALESCE(v_vehicle.registration_no, v_vehicle.vehicle_no, ''),
                'vehicle_type', COALESCE(v_vehicle.vehicle_type, 'Bus'),
                'make_model', COALESCE(v_vehicle.make_model, v_vehicle.model, ''),
                'seating_capacity', COALESCE(v_vehicle.seating_capacity, v_vehicle.total_capacity, 40),
                'live_status', COALESCE(v_vehicle.live_status, 'offline'),
                'speed', COALESCE(v_vehicle.speed, 0),
                'heading', COALESCE(v_vehicle.heading, 0)
            );
        END IF;
    END IF;

    IF v_route_driver_id IS NOT NULL THEN
        SELECT * INTO v_driver FROM public.drivers WHERE id = v_route_driver_id;
        v_has_driver := FOUND AND (v_driver.id IS NOT NULL);
        IF v_has_driver THEN
            v_driver_json := jsonb_build_object(
                'id', v_driver.id,
                'name', COALESCE(v_driver.name, ''),
                'phone', COALESCE(v_driver.phone, ''),
                'license_no', COALESCE(v_driver.license_no, ''),
                'photo_url', v_driver.photo_url,
                'status', COALESCE(v_driver.status, 'active'),
                'can_contact', (COALESCE(TRIM(v_driver.phone), '') != '')
            );
        END IF;
    END IF;

    SELECT * INTO v_trip
    FROM public.vehicle_trips
    WHERE school_id = p_school_id
      AND route_id = v_route_id
      AND status IN ('in_progress', 'paused')
    ORDER BY actual_start DESC NULLS LAST, updated_at DESC
    LIMIT 1;
    v_has_trip := FOUND AND (v_trip.id IS NOT NULL);

    IF NOT v_has_trip THEN
        SELECT * INTO v_trip
        FROM public.vehicle_trips
        WHERE school_id = p_school_id
          AND route_id = v_route_id
          AND COALESCE(schedule_instance_date, start_date::DATE, (COALESCE(actual_start, scheduled_start, created_at) AT TIME ZONE 'Asia/Kolkata')::DATE) = v_today
        ORDER BY updated_at DESC NULLS LAST, created_at DESC
        LIMIT 1;
        v_has_trip := FOUND AND (v_trip.id IS NOT NULL);
    END IF;

    IF NOT v_has_trip THEN
        SELECT * INTO v_trip
        FROM public.vehicle_trips
        WHERE school_id = p_school_id AND route_id = v_route_id
        ORDER BY updated_at DESC NULLS LAST, created_at DESC
        LIMIT 1;
        v_has_trip := FOUND AND (v_trip.id IS NOT NULL);
    END IF;

    IF v_has_trip THEN
        v_trip_id := v_trip.id;
        v_trip_status := v_trip.status;
        v_trip_type := v_trip.trip_type;
        v_trip_lat := v_trip.current_lat;
        v_trip_lng := v_trip.current_lng;
        v_trip_updated := v_trip.updated_at;
        v_trip_actual_start := v_trip.actual_start;
        v_trip_actual_end := v_trip.actual_end;
        v_trip_cancel_reason := v_trip.cancellation_reason;
        v_trip_delay := v_trip.delay_minutes;
    END IF;

    v_direction := LOWER(COALESCE(
        NULLIF(p_trip_type, ''),
        NULLIF(v_trip_type, ''),
        CASE WHEN LOWER(v_route_type) LIKE '%drop%' AND LOWER(v_route_type) NOT LIKE '%pickup%' THEN 'drop' ELSE 'pickup' END
    ));
    IF v_direction NOT IN ('pickup', 'drop') THEN
        v_direction := 'pickup';
    END IF;

    IF v_has_trip THEN
        v_trip_json := jsonb_build_object(
            'id', v_trip_id,
            'status', v_trip_status,
            'trip_type', COALESCE(v_trip_type, v_direction),
            'scheduled_start', v_trip.scheduled_start,
            'actual_start', v_trip_actual_start,
            'actual_end', v_trip_actual_end,
            'delay_minutes', COALESCE(v_trip_delay, 0),
            'bus_position_ratio', COALESCE(v_trip.bus_position_ratio, 0),
            'current_stop_index', COALESCE(v_trip.current_stop_index, 0),
            'elapsed_seconds', COALESCE(v_trip.elapsed_seconds, 0)
        );
    END IF;

    -- Real GPS resolution using scalars (NEVER touches unassigned RECORD fields)
    v_lat := COALESCE(v_veh_lat, v_trip_lat, v_route_lat);
    v_lng := COALESCE(v_veh_lng, v_trip_lng, v_route_lng);
    v_speed := COALESCE(v_veh_speed, 0);
    v_heading := COALESCE(v_veh_heading, 0);
    v_last_ping := COALESCE(v_veh_last_ping, v_trip_updated, v_route_updated);

    IF v_lat IS NULL OR v_lng IS NULL THEN
        v_gps_status := 'unavailable';
        v_is_stale := TRUE;
        v_gps_warning := 'Live GPS signal is unavailable for this bus.';
    ELSE
        IF v_last_ping IS NOT NULL THEN
            v_age_sec := GREATEST(0, EXTRACT(EPOCH FROM (NOW() - v_last_ping))::INT);
        ELSE
            v_age_sec := NULL;
        END IF;

        IF NOT v_has_trip THEN
            v_gps_status := 'trip_not_started';
            v_is_stale := TRUE;
            v_gps_warning := 'Trip has not started yet. Showing last recorded bus position.';
        ELSIF v_trip_status = 'completed' THEN
            v_gps_status := 'trip_completed';
            v_is_stale := TRUE;
            v_gps_warning := 'Trip has ended. Showing last recorded position.';
        ELSIF v_trip_status = 'cancelled' THEN
            v_gps_status := 'trip_cancelled';
            v_is_stale := TRUE;
            v_gps_warning := 'Trip was cancelled.';
        ELSIF v_trip_status IN ('in_progress', 'paused') THEN
            IF v_age_sec IS NULL OR v_age_sec > 180 THEN
                v_gps_status := 'stale';
                v_is_stale := TRUE;
                v_gps_warning := 'GPS update delayed (' || COALESCE((v_age_sec / 60)::TEXT || ' min ago', 'old ping') || '). Showing last known location.';
            ELSE
                v_gps_status := CASE WHEN v_trip_status = 'paused' THEN 'paused' ELSE 'live' END;
                v_is_stale := FALSE;
                v_gps_warning := NULL;
            END IF;
        ELSE
            v_gps_status := 'offline';
            v_is_stale := TRUE;
            v_gps_warning := 'Driver is offline. Showing last recorded position.';
        END IF;
    END IF;

    -- Student log on current trip
    IF v_has_trip THEN
        SELECT COALESCE(status, 'yet_to_pick') INTO v_stu_log_status
        FROM public.student_trip_logs
        WHERE trip_id = v_trip_id AND student_id = p_student_id
        LIMIT 1;
        v_stu_log_status := COALESCE(v_stu_log_status, 'yet_to_pick');
    END IF;

    -- Leave check today (Asia/Kolkata)
    SELECT * INTO v_leave
    FROM public.leave_applications
    WHERE school_id = p_school_id
      AND applicant_id = p_student_id
      AND status = 'approved'
      AND start_date <= v_today
      AND end_date >= v_today
    ORDER BY approved_at DESC NULLS LAST, created_at DESC
    LIMIT 1;
    v_has_leave := FOUND AND (v_leave.id IS NOT NULL);

    IF v_has_leave THEN
        v_leave_json := jsonb_build_object(
            'id', v_leave.id,
            'leave_type', v_leave.leave_type,
            'start_date', v_leave.start_date,
            'end_date', v_leave.end_date,
            'reason', COALESCE(v_leave.reason, '')
        );
    END IF;

    -- Availability check today (Asia/Kolkata)
    SELECT * INTO v_avail
    FROM public.student_transport_availability
    WHERE school_id = p_school_id
      AND student_id = p_student_id
      AND service_date = v_today
      AND trip_type = v_direction
    LIMIT 1;
    v_has_avail := FOUND AND (v_avail.id IS NOT NULL);

    IF v_has_avail THEN
        v_avail_status := v_avail.status;
        v_avail_json := jsonb_build_object(
            'status', v_avail.status,
            'note', COALESCE(v_avail.note, ''),
            'share_location', v_avail.share_location,
            'latitude', v_avail.latitude,
            'longitude', v_avail.longitude,
            'location_updated_at', v_avail.location_updated_at
        );
    ELSE
        v_avail_status := CASE WHEN v_has_leave THEN 'not_travelling' ELSE 'going' END;
        v_avail_json := jsonb_build_object(
            'status', v_avail_status,
            'note', '',
            'share_location', FALSE
        );
    END IF;

    -- Duration & speed estimation
    IF v_route_start IS NOT NULL AND v_route_end IS NOT NULL THEN
        v_dur_mins := GREATEST(0, (EXTRACT(EPOCH FROM (v_route_end - v_route_start)) / 60)::INT);
    END IF;
    v_avg_speed := GREATEST(12.0, COALESCE(NULLIF(v_speed, 0), v_route_avg_speed, 25.0));

    -- Build ordered stops (reversed order for return/drop direction)
    FOR v_stop_rec IN
        SELECT
            s.*,
            tsl.status AS log_status,
            tsl.actual_arrival
        FROM public.transport_route_stops s
        LEFT JOIN public.trip_stop_logs tsl
            ON v_has_trip AND tsl.trip_id = v_trip_id AND tsl.stop_id = s.id
        WHERE s.route_id = v_route_id
          AND (s.status IS NULL OR s.status != 'Deleted')
        ORDER BY CASE WHEN v_direction = 'drop' THEN -s.stop_order ELSE s.stop_order END ASC
    LOOP
        v_idx := v_idx + 1;
        v_total_stops := v_total_stops + 1;
        IF COALESCE(v_stop_rec.log_status, 'pending') IN ('completed', 'skipped') THEN
            v_completed_count := v_completed_count + 1;
        END IF;

        v_stop_dist := CASE
            WHEN v_lat IS NOT NULL AND v_lng IS NOT NULL AND v_stop_rec.latitude IS NOT NULL AND v_stop_rec.longitude IS NOT NULL
                THEN public.fn_haversine_km(v_lat, v_lng, v_stop_rec.latitude, v_stop_rec.longitude)
            ELSE NULL
        END;
        v_stop_eta := CASE
            WHEN v_stop_dist IS NOT NULL THEN GREATEST(1, CEIL((v_stop_dist / v_avg_speed) * 60.0)::INT)
            ELSE NULL
        END;

        IF v_stop_rec.id = v_pickup_stop_id THEN
            v_has_pickup := TRUE;
            v_my_pickup_name := v_stop_rec.stop_name;
            v_my_pickup_time := v_stop_rec.estimated_arrival;
            v_my_pickup_landmark := COALESCE(v_stop_rec.landmark, '');
            v_my_pickup_lat := v_stop_rec.latitude;
            v_my_pickup_lng := v_stop_rec.longitude;
            IF v_direction = 'pickup' THEN
                v_my_stop_idx := v_idx;
                v_dist_my_stop_km := v_stop_dist;
                v_eta_my_stop_min := v_stop_eta;
                v_my_stop_completed := (COALESCE(v_stop_rec.log_status, 'pending') IN ('completed', 'skipped'));
            END IF;
        END IF;

        IF v_stop_rec.id = v_drop_stop_id THEN
            v_has_drop := TRUE;
            v_my_drop_name := v_stop_rec.stop_name;
            v_my_drop_time := v_stop_rec.estimated_arrival;
            IF v_direction = 'drop' THEN
                v_my_stop_idx := v_idx;
                v_dist_my_stop_km := v_stop_dist;
                v_eta_my_stop_min := v_stop_eta;
                v_my_stop_completed := (COALESCE(v_stop_rec.log_status, 'pending') IN ('completed', 'skipped'));
            END IF;
        END IF;

        v_has_school_stop := TRUE;
        v_school_stop_eta := v_stop_rec.estimated_arrival;
        v_school_stop_lat := v_stop_rec.latitude;
        v_school_stop_lng := v_stop_rec.longitude;
        v_school_completed := (COALESCE(v_stop_rec.log_status, 'pending') = 'completed');

        IF NOT v_has_next_stop AND COALESCE(v_stop_rec.log_status, 'pending') = 'pending' THEN
            v_has_next_stop := TRUE;
            v_next_stop_name := v_stop_rec.stop_name;
            v_next_stop_eta_min := v_stop_eta;
        END IF;

        v_stops := v_stops || jsonb_build_object(
            'id', v_stop_rec.id,
            'stop_name', v_stop_rec.stop_name,
            'stop_code', v_stop_rec.stop_code,
            'stop_order', v_stop_rec.stop_order,
            'sequence', v_idx,
            'stop_type', COALESCE(v_stop_rec.stop_type, 'Pickup & Drop'),
            'landmark', COALESCE(v_stop_rec.landmark, ''),
            'scheduled_time', CASE WHEN v_stop_rec.estimated_arrival IS NOT NULL THEN TO_CHAR(v_stop_rec.estimated_arrival, 'HH12:MI AM') ELSE NULL END,
            'scheduled_time_raw', v_stop_rec.estimated_arrival::TEXT,
            'actual_arrival', v_stop_rec.actual_arrival,
            'status', COALESCE(v_stop_rec.log_status, 'pending'),
            'is_completed', (COALESCE(v_stop_rec.log_status, 'pending') IN ('completed', 'skipped')),
            'is_skipped', (COALESCE(v_stop_rec.log_status, 'pending') = 'skipped'),
            'is_my_stop', (v_stop_rec.id = CASE WHEN v_direction = 'drop' THEN v_drop_stop_id ELSE v_pickup_stop_id END),
            'is_my_pickup_stop', (v_stop_rec.id = v_pickup_stop_id),
            'is_my_drop_stop', (v_stop_rec.id = v_drop_stop_id),
            'latitude', v_stop_rec.latitude,
            'longitude', v_stop_rec.longitude,
            'distance_km', v_stop_dist,
            'eta_minutes', v_stop_eta
        );
    END LOOP;

    IF v_has_school_stop AND v_lat IS NOT NULL AND v_lng IS NOT NULL AND v_school_stop_lat IS NOT NULL AND v_school_stop_lng IS NOT NULL THEN
        v_dist_school_km := public.fn_haversine_km(v_lat, v_lng, v_school_stop_lat, v_school_stop_lng);
        v_eta_school_min := GREATEST(1, CEIL((v_dist_school_km / v_avg_speed) * 60.0)::INT);
    END IF;

    v_effective_delay := COALESCE(v_trip_delay, v_veh_delay, v_route_delay, 0);

    -- Dynamic calculated status (strictly derived from real scalar state)
    IF v_has_leave THEN
        v_calc_code := 'on_leave';
        v_calc_label := 'You are on approved leave today';
        v_calc_sub := 'Driver has been notified automatically to skip pickup.';
        v_calc_tone := 'info';
    ELSIF NOT v_has_trip THEN
        v_calc_code := 'trip_not_started';
        v_calc_label := 'Trip has not started yet';
        v_calc_sub := 'Scheduled start ' || COALESCE(TO_CHAR(v_route_start, 'HH12:MI AM'), 'today');
        v_calc_tone := 'neutral';
    ELSIF v_trip_status = 'completed' THEN
        v_calc_code := 'trip_completed';
        v_calc_label := CASE WHEN v_direction = 'pickup' THEN 'Bus has reached School' ELSE 'Trip completed' END;
        v_calc_sub := 'Completed at ' || COALESCE(TO_CHAR(v_trip_actual_end AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM'), 'recently');
        v_calc_tone := 'success';
    ELSIF v_trip_status = 'cancelled' THEN
        v_calc_code := 'trip_cancelled';
        v_calc_label := 'Trip Cancelled';
        v_calc_sub := COALESCE(v_trip_cancel_reason, 'Contact Transport Office for details.');
        v_calc_tone := 'danger';
    ELSIF v_trip_status = 'paused' THEN
        v_calc_code := 'trip_paused';
        v_calc_label := 'Bus temporarily halted / paused';
        v_calc_sub := 'Waiting for trip to resume.';
        v_calc_tone := 'warning';
    ELSIF v_stu_log_status = 'picked' THEN
        v_calc_code := 'student_picked_up';
        v_calc_label := 'Student picked up — on the way to School';
        v_calc_sub := CASE WHEN v_eta_school_min IS NOT NULL THEN 'Estimated arrival at School in ~' || v_eta_school_min || ' min' ELSE 'Boarded safely' END;
        v_calc_tone := 'success';
    ELSIF v_stu_log_status = 'dropped' THEN
        v_calc_code := 'student_dropped';
        v_calc_label := 'Dropped at stop';
        v_calc_sub := 'Student drop confirmed by driver';
        v_calc_tone := 'success';
    ELSIF v_stu_log_status = 'absent' OR v_avail_status = 'not_travelling' THEN
        v_calc_code := 'not_travelling';
        v_calc_label := 'Marked Not Travelling Today';
        v_calc_sub := 'Driver sees you as absent / not travelling.';
        v_calc_tone := 'warning';
    ELSIF v_dist_my_stop_km IS NOT NULL AND v_dist_my_stop_km <= 0.12 AND NOT v_my_stop_completed THEN
        v_calc_code := 'arrived_at_stop';
        v_calc_label := 'Bus has arrived at your stop';
        v_calc_sub := CASE WHEN v_direction = 'drop' THEN v_my_drop_name ELSE v_my_pickup_name END;
        v_calc_tone := 'success';
    ELSIF v_dist_my_stop_km IS NOT NULL AND v_dist_my_stop_km <= 0.60 AND NOT v_my_stop_completed THEN
        v_calc_code := CASE WHEN v_direction = 'drop' THEN 'approaching_drop_stop' ELSE 'approaching_stop' END;
        v_calc_label := CASE WHEN v_direction = 'drop' THEN 'Bus is approaching your drop stop' ELSE 'Bus is approaching your stop' END;
        v_calc_sub := COALESCE(v_eta_my_stop_min::TEXT || ' min away (' || v_dist_my_stop_km::TEXT || ' km)', 'Nearby');
        v_calc_tone := 'live';
    ELSIF v_effective_delay > 5 THEN
        v_calc_code := 'delayed';
        v_calc_label := 'Bus delayed by ~' || v_effective_delay || ' min';
        v_calc_sub := 'Next stop: ' || COALESCE(NULLIF(v_next_stop_name, ''), NULLIF(v_route_next_stop, ''), 'On route');
        v_calc_tone := 'warning';
    ELSIF v_direction = 'drop' THEN
        v_calc_code := 'return_trip_started';
        v_calc_label := 'Return trip started — on the way to your stop';
        v_calc_sub := COALESCE('Next: ' || NULLIF(v_next_stop_name, ''), 'On route');
        v_calc_tone := 'live';
    ELSE
        v_calc_code := 'on_way_to_school';
        v_calc_label := 'Bus is on the way to School';
        v_calc_sub := COALESCE('Next stop: ' || NULLIF(v_next_stop_name, ''), 'Active route');
        v_calc_tone := 'live';
    END IF;

    -- Today's Trip Status Timeline (4 stages)
    IF v_direction = 'pickup' THEN
        v_timeline := jsonb_build_array(
            jsonb_build_object(
                'key', 'departed',
                'label', 'Departed',
                'time', COALESCE(CASE WHEN v_has_trip AND v_trip_actual_start IS NOT NULL THEN TO_CHAR(v_trip_actual_start AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') ELSE NULL END, TO_CHAR(v_route_start, 'HH12:MI AM'), '--'),
                'completed', (v_has_trip AND v_trip_status IN ('in_progress', 'paused', 'completed')),
                'active', (v_has_trip AND v_trip_status IN ('in_progress', 'paused') AND v_completed_count = 0)
            ),
            jsonb_build_object(
                'key', 'on_route',
                'label', 'On Route',
                'time', CASE WHEN v_has_trip AND v_trip_status IN ('in_progress', 'paused') AND v_last_ping IS NOT NULL THEN TO_CHAR(v_last_ping AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') ELSE COALESCE(NULLIF(v_next_stop_name, ''), '--') END,
                'completed', (v_completed_count > 0 OR v_my_stop_completed OR v_stu_log_status = 'picked' OR (v_has_trip AND v_trip_status = 'completed')),
                'active', (v_has_trip AND v_trip_status IN ('in_progress', 'paused') AND NOT v_my_stop_completed)
            ),
            jsonb_build_object(
                'key', 'my_stop',
                'label', 'My Stop',
                'time', CASE WHEN v_my_pickup_time IS NOT NULL THEN '~ ' || TO_CHAR(v_my_pickup_time, 'HH12:MI AM') ELSE '--' END,
                'completed', (v_my_stop_completed OR v_stu_log_status IN ('picked', 'dropped') OR (v_has_trip AND v_trip_status = 'completed')),
                'active', (v_calc_code IN ('approaching_stop', 'arrived_at_stop'))
            ),
            jsonb_build_object(
                'key', 'school',
                'label', 'School',
                'time', COALESCE(TO_CHAR(v_school_stop_eta, 'HH12:MI AM'), TO_CHAR(v_route_end, 'HH12:MI AM'), '--'),
                'completed', ((v_has_trip AND v_trip_status = 'completed') OR v_school_completed),
                'active', (v_stu_log_status = 'picked' AND v_has_trip AND v_trip_status = 'in_progress')
            )
        );
    ELSE
        v_timeline := jsonb_build_array(
            jsonb_build_object(
                'key', 'departed_school',
                'label', 'School',
                'time', COALESCE(CASE WHEN v_has_trip AND v_trip_actual_start IS NOT NULL THEN TO_CHAR(v_trip_actual_start AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') ELSE NULL END, TO_CHAR(v_route_start, 'HH12:MI AM'), '--'),
                'completed', (v_has_trip AND v_trip_status IN ('in_progress', 'paused', 'completed')),
                'active', (v_has_trip AND v_trip_status IN ('in_progress', 'paused') AND v_completed_count = 0)
            ),
            jsonb_build_object(
                'key', 'returning',
                'label', 'Returning',
                'time', COALESCE(NULLIF(v_next_stop_name, ''), '--'),
                'completed', (v_completed_count > 0 OR v_my_stop_completed OR (v_has_trip AND v_trip_status = 'completed')),
                'active', (v_has_trip AND v_trip_status IN ('in_progress', 'paused') AND NOT v_my_stop_completed)
            ),
            jsonb_build_object(
                'key', 'my_drop_stop',
                'label', 'My Stop',
                'time', CASE WHEN v_my_drop_time IS NOT NULL THEN '~ ' || TO_CHAR(v_my_drop_time, 'HH12:MI AM') ELSE '--' END,
                'completed', (v_my_stop_completed OR v_stu_log_status = 'dropped' OR (v_has_trip AND v_trip_status = 'completed')),
                'active', (v_calc_code = 'approaching_drop_stop')
            ),
            jsonb_build_object(
                'key', 'completed',
                'label', 'Dropped',
                'time', COALESCE(CASE WHEN v_has_trip AND v_trip_actual_end IS NOT NULL THEN TO_CHAR(v_trip_actual_end AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') ELSE NULL END, TO_CHAR(v_route_end, 'HH12:MI AM'), '--'),
                'completed', ((v_has_trip AND v_trip_status = 'completed') OR v_stu_log_status = 'dropped'),
                'active', FALSE
            )
        );
    END IF;

    -- Recent alerts for route
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', a.id,
        'title', a.title,
        'message', COALESCE(a.message, ''),
        'severity', COALESCE(a.severity, 'info'),
        'alert_type', COALESCE(a.alert_type, 'general'),
        'created_at', a.created_at
    )), '[]'::JSONB)
    INTO v_recent_updates
    FROM (
        SELECT id, title, message, severity, alert_type, created_at
        FROM public.vehicle_live_alerts
        WHERE school_id = p_school_id AND (route_id = v_route_id OR route_id IS NULL)
        ORDER BY created_at DESC
        LIMIT 5
    ) a;

    -- Emergency / transport office contacts
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id,
        'title', c.title,
        'role_name', c.role_name,
        'phone_number', c.phone_number,
        'is_primary', c.is_primary,
        'icon_type', c.icon_type
    )), '[]'::JSONB)
    INTO v_contacts
    FROM (
        SELECT id, title, role_name, phone_number, is_primary, icon_type
        FROM public.emergency_contacts
        WHERE school_id = p_school_id OR school_id IS NULL
        ORDER BY is_primary DESC, created_at ASC
    ) c;

    RETURN jsonb_build_object(
        'success', true,
        'assigned', true,
        'student', jsonb_build_object(
            'id', v_student.id,
            'full_name', v_student.full_name,
            'class_name', COALESCE(v_student.class, ''),
            'roll_number', COALESCE(v_student.roll_number::TEXT, ''),
            'avatar_url', v_student.avatar_url
        ),
        'assignment', jsonb_build_object(
            'route_id', v_route_id,
            'pickup_stop_id', v_pickup_stop_id,
            'drop_stop_id', v_drop_stop_id,
            'seat_no', v_assign.seat_no,
            'status', COALESCE(v_assign.status, 'active'),
            'pickup_enabled', COALESCE(v_assign.pickup_enabled, TRUE),
            'drop_enabled', COALESCE(v_assign.drop_enabled, TRUE)
        ),
        'route', jsonb_build_object(
            'id', v_route_id,
            'route_code', v_route_code,
            'route_name', v_route_name,
            'route_type', v_route_type,
            'distance_km', v_route_distance,
            'estimated_duration_mins', v_dur_mins,
            'start_time', TO_CHAR(v_route_start, 'HH12:MI AM'),
            'end_time', TO_CHAR(v_route_end, 'HH12:MI AM'),
            'live_status', COALESCE(v_veh_live_status, v_route_live_status, 'offline'),
            'next_stop', COALESCE(NULLIF(v_next_stop_name, ''), v_route_next_stop, ''),
            'next_stop_eta', v_route_next_stop_eta,
            'delay_minutes', v_effective_delay,
            'assistant_name', v_route_assistant_name,
            'assistant_phone', v_route_assistant_phone,
            'total_stops', v_total_stops,
            'completed_stops', v_completed_count
        ),
        'vehicle', v_vehicle_json,
        'driver', v_driver_json,
        'active_trip', v_trip_json,
        'trip_direction', v_direction,
        'gps', jsonb_build_object(
            'latitude', v_lat,
            'longitude', v_lng,
            'speed', v_speed,
            'heading', v_heading,
            'last_updated', v_last_ping,
            'age_seconds', v_age_sec,
            'is_stale', v_is_stale,
            'gps_status', v_gps_status,
            'warning_message', v_gps_warning
        ),
        'calculated_status', jsonb_build_object(
            'code', v_calc_code,
            'label', v_calc_label,
            'sublabel', v_calc_sub,
            'tone', v_calc_tone
        ),
        'eta', jsonb_build_object(
            'eta_my_stop_minutes', v_eta_my_stop_min,
            'eta_school_minutes', v_eta_school_min,
            'next_stop_name', COALESCE(NULLIF(v_next_stop_name, ''), v_route_next_stop, ''),
            'next_stop_eta_minutes', v_next_stop_eta_min,
            'distance_to_my_stop_km', v_dist_my_stop_km,
            'distance_to_school_km', v_dist_school_km,
            'school_eta_clock', COALESCE(TO_CHAR(v_school_stop_eta, 'HH12:MI AM'), TO_CHAR(v_route_end, 'HH12:MI AM'), ''),
            'last_updated', v_last_ping
        ),
        'timeline', v_timeline,
        'my_stop_card', jsonb_build_object(
            'pickup_stop_id', v_pickup_stop_id,
            'pickup_stop_name', v_my_pickup_name,
            'pickup_time', COALESCE(TO_CHAR(v_my_pickup_time, 'HH12:MI AM'), '--'),
            'drop_stop_id', v_drop_stop_id,
            'drop_stop_name', COALESCE(v_my_drop_name, v_my_pickup_name, 'Assigned Stop'),
            'drop_time', COALESCE(TO_CHAR(v_my_drop_time, 'HH12:MI AM'), '--'),
            'landmark', v_my_pickup_landmark,
            'latitude', v_my_pickup_lat,
            'longitude', v_my_pickup_lng
        ),
        'student_trip_status', v_stu_log_status,
        'on_leave_today', v_has_leave,
        'leave_details', v_leave_json,
        'availability', v_avail_json,
        'stops', v_stops,
        'recent_updates', v_recent_updates,
        'emergency_contacts', v_contacts
    );
END;
$$;

-- 3. Rewrite fn_get_student_transport_schedule safely without reading unassigned records
CREATE OR REPLACE FUNCTION public.fn_get_student_transport_schedule(
    p_school_id UUID,
    p_student_id UUID,
    p_start_date DATE,
    p_end_date DATE
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_assign RECORD;
    v_route_id UUID;
    v_pickup_stop_id UUID;
    v_drop_stop_id UUID;
    v_route RECORD;
    v_vehicle RECORD;
    v_driver RECORD;
    v_bus_label TEXT := 'Assigned Bus';
    v_driver_name TEXT := '';
    v_route_name TEXT := '';
    v_route_start TIME;
    v_route_end TIME;
    v_route_vehicle_id UUID;
    v_route_driver_id UUID;

    v_d DATE;
    v_days JSONB := '[]'::JSONB;

    v_hol_id UUID;
    v_hol_title TEXT;
    v_spec_id UUID;
    v_spec_title TEXT;
    v_exam_id UUID;
    v_exam_title TEXT;
    v_trip_id UUID;
    v_trip_status TEXT;
    v_trip_delay INT;
    v_trip_notes TEXT;
    v_trip_cancel TEXT;
    v_leave_id UUID;
    v_avail_status TEXT;
    v_cr_id UUID;

    v_day_status TEXT;
    v_academic_label TEXT;
    v_is_operational BOOLEAN;
    v_morning_stops JSONB := '[]'::JSONB;
    v_afternoon_stops JSONB := '[]'::JSONB;
    v_my_pickup_time TEXT := '--';
    v_my_pickup_name TEXT := 'Assigned Stop';
    v_my_drop_time TEXT := '--';
    v_my_drop_name TEXT := 'Assigned Stop';
    v_morning_start TEXT;
    v_morning_end TEXT;
    v_afternoon_start TEXT;
    v_afternoon_end TEXT;
    v_stop RECORD;
    v_drop_time_calc TIME;
    v_offset_mins INT := 0;
    v_notice TEXT := 'Schedule reflects official Transport Routes, Academic Calendar holidays, approved leaves, and active trips.';
BEGIN
    IF p_end_date < p_start_date THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid date range');
    END IF;
    IF (p_end_date - p_start_date) > 366 THEN
        p_end_date := p_start_date + 366;
    END IF;

    SELECT * INTO v_assign
    FROM public.student_transport
    WHERE school_id = p_school_id AND student_id = p_student_id
    LIMIT 1;

    IF NOT FOUND OR v_assign.id IS NULL THEN
        RETURN jsonb_build_object('success', true, 'assigned', false, 'days', '[]'::JSONB);
    END IF;

    v_route_id := COALESCE(v_assign.transport_route_id, v_assign.route_id);
    v_pickup_stop_id := COALESCE(v_assign.transport_stop_id, v_assign.stop_id);
    v_drop_stop_id := COALESCE(v_assign.drop_stop_id, v_pickup_stop_id);

    SELECT * INTO v_route FROM public.transport_routes WHERE id = v_route_id;
    IF NOT FOUND OR v_route.id IS NULL THEN
        RETURN jsonb_build_object('success', true, 'assigned', false, 'days', '[]'::JSONB);
    END IF;

    v_route_name := COALESCE(v_route.route_name, '');
    v_route_start := v_route.start_time;
    v_route_end := v_route.end_time;
    v_route_vehicle_id := v_route.vehicle_id;
    v_route_driver_id := v_route.driver_id;

    IF v_route_vehicle_id IS NOT NULL THEN
        SELECT * INTO v_vehicle FROM public.vehicles WHERE id = v_route_vehicle_id;
        IF FOUND AND v_vehicle.id IS NOT NULL THEN
            v_bus_label := COALESCE(NULLIF(v_vehicle.bus_number, ''), NULLIF(v_vehicle.registration_no, ''), NULLIF(v_vehicle.vehicle_no, ''), 'Assigned Bus');
        END IF;
    END IF;

    IF v_route_driver_id IS NOT NULL THEN
        SELECT * INTO v_driver FROM public.drivers WHERE id = v_route_driver_id;
        IF FOUND AND v_driver.id IS NOT NULL THEN
            v_driver_name := COALESCE(v_driver.name, '');
        END IF;
    END IF;

    -- Build reusable pickup stop list and derived afternoon drop stop list
    FOR v_stop IN
        SELECT * FROM public.transport_route_stops
        WHERE route_id = v_route_id AND (status IS NULL OR status != 'Deleted')
        ORDER BY stop_order ASC
    LOOP
        v_morning_stops := v_morning_stops || jsonb_build_object(
            'stop_id', v_stop.id,
            'stop_name', v_stop.stop_name,
            'time', COALESCE(TO_CHAR(v_stop.estimated_arrival, 'HH12:MI AM'), '--'),
            'is_my_stop', (v_stop.id = v_pickup_stop_id),
            'stop_order', v_stop.stop_order
        );
        IF v_stop.id = v_pickup_stop_id THEN
            v_my_pickup_name := v_stop.stop_name;
            v_my_pickup_time := COALESCE(TO_CHAR(v_stop.estimated_arrival, 'HH12:MI AM'), '--');
        END IF;
    END LOOP;

    v_offset_mins := 0;
    FOR v_stop IN
        SELECT * FROM public.transport_route_stops
        WHERE route_id = v_route_id AND (status IS NULL OR status != 'Deleted')
        ORDER BY stop_order DESC
    LOOP
        v_drop_time_calc := (TIME '15:10:00' + (v_offset_mins || ' minutes')::INTERVAL)::TIME;
        v_afternoon_stops := v_afternoon_stops || jsonb_build_object(
            'stop_id', v_stop.id,
            'stop_name', v_stop.stop_name,
            'time', TO_CHAR(v_drop_time_calc, 'HH12:MI AM'),
            'is_my_stop', (v_stop.id = v_drop_stop_id),
            'stop_order', v_stop.stop_order
        );
        IF v_stop.id = v_drop_stop_id THEN
            v_my_drop_name := v_stop.stop_name;
            v_my_drop_time := TO_CHAR(v_drop_time_calc, 'HH12:MI AM');
        END IF;
        v_offset_mins := v_offset_mins + GREATEST(3, COALESCE(NULLIF(v_stop.travel_time_mins, 0), 4));
    END LOOP;

    v_morning_start := COALESCE(TO_CHAR(v_route_start, 'HH12:MI AM'), '06:30 AM');
    v_morning_end := COALESCE(TO_CHAR(v_route_end, 'HH12:MI AM'), '07:30 AM');
    v_afternoon_start := TO_CHAR(TIME '15:10:00', 'HH12:MI AM');
    v_afternoon_end := TO_CHAR((TIME '15:10:00' + (GREATEST(15, v_offset_mins) || ' minutes')::INTERVAL)::TIME, 'HH12:MI AM');

    FOR v_d IN SELECT gs::DATE FROM generate_series(p_start_date, p_end_date, '1 day'::INTERVAL) gs LOOP
        v_hol_id := NULL; v_hol_title := NULL;
        v_spec_id := NULL; v_spec_title := NULL;
        v_exam_id := NULL; v_exam_title := NULL;
        v_trip_id := NULL; v_trip_status := NULL; v_trip_delay := NULL; v_trip_notes := NULL; v_trip_cancel := NULL;
        v_leave_id := NULL; v_avail_status := NULL; v_cr_id := NULL;

        SELECT id, title INTO v_hol_id, v_hol_title
        FROM public.schedules
        WHERE school_id = p_school_id
          AND deleted_at IS NULL
          AND LOWER(COALESCE(schedule_type, '')) = 'holiday'
          AND (start_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))::DATE <= v_d
          AND (end_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))::DATE >= v_d
        LIMIT 1;

        SELECT id, title INTO v_spec_id, v_spec_title
        FROM public.schedules
        WHERE school_id = p_school_id
          AND deleted_at IS NULL
          AND LOWER(COALESCE(schedule_type, '')) IN ('special_working_day', 'transport_special')
          AND (start_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))::DATE <= v_d
          AND (end_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))::DATE >= v_d
        LIMIT 1;

        SELECT id, title INTO v_exam_id, v_exam_title
        FROM public.schedules
        WHERE school_id = p_school_id
          AND deleted_at IS NULL
          AND LOWER(COALESCE(schedule_type, '')) = 'exam'
          AND (start_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))::DATE <= v_d
          AND (end_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))::DATE >= v_d
        LIMIT 1;

        SELECT id, status, delay_minutes, notes, cancellation_reason
        INTO v_trip_id, v_trip_status, v_trip_delay, v_trip_notes, v_trip_cancel
        FROM public.vehicle_trips
        WHERE school_id = p_school_id
          AND route_id = v_route_id
          AND COALESCE(schedule_instance_date, start_date::DATE, (COALESCE(actual_start, scheduled_start, created_at) AT TIME ZONE 'Asia/Kolkata')::DATE) = v_d
        ORDER BY updated_at DESC NULLS LAST, created_at DESC
        LIMIT 1;

        SELECT id INTO v_leave_id
        FROM public.leave_applications
        WHERE school_id = p_school_id
          AND applicant_id = p_student_id
          AND status = 'approved'
          AND start_date <= v_d AND end_date >= v_d
        LIMIT 1;

        SELECT status INTO v_avail_status
        FROM public.student_transport_availability
        WHERE school_id = p_school_id
          AND student_id = p_student_id
          AND service_date = v_d
          AND trip_type = 'pickup'
        LIMIT 1;

        SELECT id INTO v_cr_id
        FROM public.student_transport_change_requests
        WHERE school_id = p_school_id
          AND student_id = p_student_id
          AND status = 'approved'
          AND effective_from = v_d
        LIMIT 1;

        IF v_trip_id IS NOT NULL AND v_trip_status = 'cancelled' THEN
            v_day_status := 'cancelled_trip';
            v_academic_label := 'Cancelled Trip';
            v_is_operational := FALSE;
        ELSIF v_hol_id IS NOT NULL THEN
            v_day_status := 'holiday';
            v_academic_label := COALESCE(v_hol_title, 'Holiday');
            v_is_operational := FALSE;
        ELSIF EXTRACT(DOW FROM v_d) = 0 AND v_spec_id IS NULL AND v_trip_id IS NULL THEN
            v_day_status := 'weekly_off';
            v_academic_label := 'Sunday / Weekly Off';
            v_is_operational := FALSE;
        ELSIF v_leave_id IS NOT NULL THEN
            v_day_status := 'on_leave';
            v_academic_label := 'Approved Leave';
            v_is_operational := TRUE;
        ELSIF v_trip_id IS NOT NULL AND (COALESCE(v_trip_delay, 0) > 5 OR COALESCE(v_trip_notes, '') ILIKE '%modified%') THEN
            v_day_status := 'modified_schedule';
            v_academic_label := 'Modified Schedule';
            v_is_operational := TRUE;
        ELSIF v_spec_id IS NOT NULL THEN
            v_day_status := 'special_working_day';
            v_academic_label := COALESCE(v_spec_title, 'Special Working Day');
            v_is_operational := TRUE;
        ELSIF v_exam_id IS NOT NULL THEN
            v_day_status := 'exam_day';
            v_academic_label := COALESCE(v_exam_title, 'Exam Day');
            v_is_operational := TRUE;
        ELSE
            v_day_status := 'operational';
            v_academic_label := 'Operational';
            v_is_operational := TRUE;
        END IF;

        v_days := v_days || jsonb_build_object(
            'date', v_d::TEXT,
            'day_name', TO_CHAR(v_d, 'Dy'),
            'day_status', v_day_status,
            'academic_label', v_academic_label,
            'is_operational', v_is_operational,
            'on_leave', (v_leave_id IS NOT NULL),
            'availability_status', COALESCE(v_avail_status, CASE WHEN v_leave_id IS NOT NULL THEN 'not_travelling' ELSE 'going' END),
            'holiday_title', v_hol_title,
            'cancellation_reason', v_trip_cancel,
            'effective_route_change', (v_cr_id IS NOT NULL),
            'bus_number', v_bus_label,
            'driver_name', v_driver_name,
            'route_name', v_route_name,
            'pickup_summary', CASE WHEN v_is_operational THEN jsonb_build_object(
                'enabled', COALESCE(v_assign.pickup_enabled, TRUE),
                'stop_name', v_my_pickup_name,
                'time', v_my_pickup_time,
                'direction', 'Home -> School',
                'start_time', v_morning_start,
                'end_time', v_morning_end,
                'stops', v_morning_stops
            ) ELSE NULL END,
            'drop_summary', CASE WHEN v_is_operational THEN jsonb_build_object(
                'enabled', COALESCE(v_assign.drop_enabled, TRUE),
                'stop_name', v_my_drop_name,
                'time', v_my_drop_time,
                'direction', 'School -> Home',
                'start_time', v_afternoon_start,
                'end_time', v_afternoon_end,
                'stops', v_afternoon_stops
            ) ELSE NULL END
        );
    END LOOP;

    RETURN jsonb_build_object(
        'success', true,
        'assigned', true,
        'route_id', v_route_id,
        'route_name', v_route_name,
        'notice', v_notice,
        'days', v_days
    );
END;
$$;

-- 4. Rewrite fn_get_student_my_bus_and_pass safely without reading unassigned records
CREATE OR REPLACE FUNCTION public.fn_get_student_my_bus_and_pass(
    p_school_id UUID,
    p_student_id UUID
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_overview JSONB;
    v_assign RECORD;
    v_route RECORD;
    v_vehicle RECORD;
    v_driver RECORD;
    v_school_name TEXT := 'EduSHAMIIT';
    v_vehicle_json JSONB := NULL;
    v_driver_json JSONB := NULL;
    v_attendant_name TEXT := '';
    v_attendant_phone TEXT := '';
BEGIN
    v_overview := public.fn_get_student_transport_overview(p_school_id, p_student_id, NULL);
    IF NOT COALESCE((v_overview->>'assigned')::BOOLEAN, FALSE) THEN
        RETURN v_overview;
    END IF;

    SELECT COALESCE(name, 'EduSHAMIIT') INTO v_school_name FROM public.schools WHERE id = p_school_id;
    SELECT * INTO v_assign FROM public.student_transport WHERE school_id = p_school_id AND student_id = p_student_id LIMIT 1;
    SELECT * INTO v_route FROM public.transport_routes WHERE id = COALESCE(v_assign.transport_route_id, v_assign.route_id);

    IF FOUND AND v_route.id IS NOT NULL THEN
        v_attendant_name := COALESCE(v_route.assistant_name, '');
        v_attendant_phone := COALESCE(v_route.assistant_phone, '');

        IF v_route.vehicle_id IS NOT NULL THEN
            SELECT * INTO v_vehicle FROM public.vehicles WHERE id = v_route.vehicle_id;
            IF FOUND AND v_vehicle.id IS NOT NULL THEN
                v_vehicle_json := jsonb_build_object(
                    'id', v_vehicle.id,
                    'bus_number', COALESCE(NULLIF(v_vehicle.bus_number, ''), NULLIF(v_vehicle.registration_no, ''), v_vehicle.vehicle_no, 'Bus'),
                    'registration_no', COALESCE(v_vehicle.registration_no, v_vehicle.vehicle_no, ''),
                    'make_model', COALESCE(v_vehicle.make_model, v_vehicle.model, ''),
                    'vehicle_type', COALESCE(v_vehicle.vehicle_type, 'School Bus'),
                    'seating_capacity', COALESCE(v_vehicle.seating_capacity, v_vehicle.total_capacity, 40),
                    'fuel_type', COALESCE(v_vehicle.fuel_type, 'Diesel'),
                    'color', COALESCE(v_vehicle.color, 'Yellow'),
                    'permit_no', COALESCE(v_vehicle.permit_no, ''),
                    'puc_no', COALESCE(v_vehicle.puc_no, '')
                );
            END IF;
        END IF;

        IF v_route.driver_id IS NOT NULL THEN
            SELECT * INTO v_driver FROM public.drivers WHERE id = v_route.driver_id;
            IF FOUND AND v_driver.id IS NOT NULL THEN
                v_driver_json := jsonb_build_object(
                    'id', v_driver.id,
                    'name', COALESCE(v_driver.name, ''),
                    'phone', COALESCE(v_driver.phone, ''),
                    'license_no', COALESCE(v_driver.license_no, ''),
                    'experience_years', COALESCE(v_driver.experience_years, 0),
                    'photo_url', v_driver.photo_url,
                    'status', COALESCE(v_driver.status, 'active')
                );
            END IF;
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'assigned', true,
        'school_name', v_school_name,
        'overview', v_overview,
        'vehicle_details', v_vehicle_json,
        'driver_details', v_driver_json,
        'attendant_details', jsonb_build_object(
            'name', v_attendant_name,
            'phone', v_attendant_phone,
            'assigned', (TRIM(v_attendant_name) != '')
        )
    );
END;
$$;
