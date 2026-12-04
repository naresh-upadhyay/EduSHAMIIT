-- ============================================================================
-- Migration 656: Complete Student Transport, Live Availability & Driver Sync
-- Date: 2026-12-03
-- ============================================================================

-- 1. Extend student_transport without duplicating existing route/stop tables
ALTER TABLE public.student_transport
    ADD COLUMN IF NOT EXISTS drop_stop_id UUID REFERENCES public.transport_route_stops(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS effective_from DATE,
    ADD COLUMN IF NOT EXISTS effective_to DATE,
    ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'active',
    ADD COLUMN IF NOT EXISTS pickup_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS drop_enabled BOOLEAN NOT NULL DEFAULT TRUE;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'student_transport_status_check'
          AND conrelid = 'public.student_transport'::regclass
    ) THEN
        ALTER TABLE public.student_transport
            ADD CONSTRAINT student_transport_status_check
            CHECK (status IN ('active', 'inactive', 'suspended'));
    END IF;
END $$;

-- Link RT-001 (Route 101 Morning with seeded students) to existing driver Dave Driver if currently unassigned
UPDATE public.transport_routes
SET driver_id = '06e15801-cf30-4c4e-a86f-1e7f0a26cb22',
    updated_at = NOW()
WHERE id = '2891551a-78a5-469d-be62-7bbe75ad6de7'
  AND driver_id IS NULL
  AND EXISTS (SELECT 1 FROM public.drivers WHERE id = '06e15801-cf30-4c4e-a86f-1e7f0a26cb22');

-- Ensure Anita Sharma's ward Aditi Sharma has an active student_transport record on RT-001 (if not already assigned)
INSERT INTO public.student_transport (
    school_id, student_id, route_id, transport_route_id, stop_id, transport_stop_id, seat_no, status
)
SELECT
    '11111111-1111-1111-1111-111111111111',
    '9ec75501-9564-4508-8ab4-29609009415f',
    '2891551a-78a5-469d-be62-7bbe75ad6de7',
    '2891551a-78a5-469d-be62-7bbe75ad6de7',
    '903647d7-c894-4f01-9444-593462b1dfb2',
    '903647d7-c894-4f01-9444-593462b1dfb2',
    '14',
    'active'
WHERE EXISTS (SELECT 1 FROM public.profiles WHERE id = '9ec75501-9564-4508-8ab4-29609009415f')
  AND EXISTS (SELECT 1 FROM public.transport_routes WHERE id = '2891551a-78a5-469d-be62-7bbe75ad6de7')
  AND EXISTS (SELECT 1 FROM public.transport_route_stops WHERE id = '903647d7-c894-4f01-9444-593462b1dfb2')
ON CONFLICT (school_id, student_id) DO NOTHING;

-- 2. Student Transport Change Requests (Approval workflow; never auto-mutates route on submit)
CREATE TABLE IF NOT EXISTS public.student_transport_change_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    requested_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    current_route_id UUID REFERENCES public.transport_routes(id) ON DELETE SET NULL,
    current_stop_id UUID REFERENCES public.transport_route_stops(id) ON DELETE SET NULL,
    requested_route_id UUID NOT NULL REFERENCES public.transport_routes(id) ON DELETE CASCADE,
    requested_stop_id UUID NOT NULL REFERENCES public.transport_route_stops(id) ON DELETE CASCADE,
    requested_drop_stop_id UUID REFERENCES public.transport_route_stops(id) ON DELETE SET NULL,
    effective_from DATE NOT NULL,
    reason TEXT NOT NULL,
    notes TEXT,
    status TEXT NOT NULL DEFAULT 'submitted' CHECK (status IN ('submitted', 'under_review', 'approved', 'rejected', 'completed', 'cancelled')),
    reviewed_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    reviewed_at TIMESTAMPTZ,
    review_remarks TEXT,
    created_by UUID,
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_st_change_req_school_student
    ON public.student_transport_change_requests(school_id, student_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_st_change_req_status
    ON public.student_transport_change_requests(school_id, status, created_at DESC);

DROP TRIGGER IF EXISTS trg_st_change_req_updated_at ON public.student_transport_change_requests;
CREATE TRIGGER trg_st_change_req_updated_at
    BEFORE UPDATE ON public.student_transport_change_requests
    FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

-- 3. Student / Parent Transport Alert Preferences (Emergency safety notifications always enforced)
CREATE TABLE IF NOT EXISTS public.student_transport_alert_preferences (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    trip_updates BOOLEAN NOT NULL DEFAULT TRUE,
    delays BOOLEAN NOT NULL DEFAULT TRUE,
    route_changes BOOLEAN NOT NULL DEFAULT TRUE,
    arrival_reminder_minutes INT NOT NULL DEFAULT 10 CHECK (arrival_reminder_minutes BETWEEN 1 AND 60),
    emergency_alerts BOOLEAN NOT NULL DEFAULT TRUE,
    mute_non_critical BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (school_id, user_id)
);

DROP TRIGGER IF EXISTS trg_st_alert_prefs_updated_at ON public.student_transport_alert_preferences;
CREATE TRIGGER trg_st_alert_prefs_updated_at
    BEFORE UPDATE ON public.student_transport_alert_preferences
    FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

-- 4. Student Daily Availability & Optional Live Location Sharing (Visible to route Driver)
CREATE TABLE IF NOT EXISTS public.student_transport_availability (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    route_id UUID REFERENCES public.transport_routes(id) ON DELETE SET NULL,
    stop_id UUID REFERENCES public.transport_route_stops(id) ON DELETE SET NULL,
    trip_id UUID REFERENCES public.vehicle_trips(id) ON DELETE SET NULL,
    service_date DATE NOT NULL DEFAULT (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE,
    trip_type TEXT NOT NULL DEFAULT 'pickup' CHECK (trip_type IN ('pickup', 'drop')),
    status TEXT NOT NULL DEFAULT 'going' CHECK (status IN ('going', 'at_stop', 'not_travelling')),
    note TEXT,
    share_location BOOLEAN NOT NULL DEFAULT FALSE,
    latitude NUMERIC(10, 8),
    longitude NUMERIC(11, 8),
    accuracy_m NUMERIC(8, 2),
    location_updated_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (school_id, student_id, service_date, trip_type)
);

CREATE INDEX IF NOT EXISTS idx_st_avail_route_date
    ON public.student_transport_availability(school_id, route_id, service_date);

DROP TRIGGER IF EXISTS trg_st_avail_updated_at ON public.student_transport_availability;
CREATE TRIGGER trg_st_avail_updated_at
    BEFORE UPDATE ON public.student_transport_availability
    FOR EACH ROW EXECUTE FUNCTION public.auto_set_updated_at();

-- 5. Seed Lookup Keys & Values idempotently for all existing schools
DO $$
DECLARE
    v_school RECORD;
    v_key_id UUID;
BEGIN
    FOR v_school IN SELECT id FROM public.schools LOOP
        -- Key 1: transport_change_request_status
        SELECT id INTO v_key_id FROM public.lookup_keys
        WHERE school_id = v_school.id AND key_code = 'transport_change_request_status' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, status)
            VALUES (v_school.id, 'Transport Change Request Status', 'transport_change_request_status', 'Workflow statuses for student route/stop change requests', 'SYSTEM', 'active')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
        VALUES
            (v_key_id, v_school.id, 'Submitted', 'submitted', 'active', 1),
            (v_key_id, v_school.id, 'Under Review', 'under_review', 'active', 2),
            (v_key_id, v_school.id, 'Approved', 'approved', 'active', 3),
            (v_key_id, v_school.id, 'Rejected', 'rejected', 'active', 4),
            (v_key_id, v_school.id, 'Completed', 'completed', 'active', 5)
        ON CONFLICT DO NOTHING;

        -- Key 2: transport_alert_category
        v_key_id := NULL;
        SELECT id INTO v_key_id FROM public.lookup_keys
        WHERE school_id = v_school.id AND key_code = 'transport_alert_category' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, status)
            VALUES (v_school.id, 'Transport Alert Category', 'transport_alert_category', 'Student/Parent transport alert classification', 'SYSTEM', 'active')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
        VALUES
            (v_key_id, v_school.id, 'Trip Updates', 'trip_updates', 'active', 1),
            (v_key_id, v_school.id, 'Delays', 'delays', 'active', 2),
            (v_key_id, v_school.id, 'Route Changes', 'route_changes', 'active', 3),
            (v_key_id, v_school.id, 'Emergency', 'emergency', 'active', 4),
            (v_key_id, v_school.id, 'Other', 'other', 'active', 5)
        ON CONFLICT DO NOTHING;

        -- Key 3: student_availability_status
        v_key_id := NULL;
        SELECT id INTO v_key_id FROM public.lookup_keys
        WHERE school_id = v_school.id AND key_code = 'student_availability_status' AND deleted_at IS NULL LIMIT 1;
        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, status)
            VALUES (v_school.id, 'Student Availability Status', 'student_availability_status', 'Daily bus boarding availability status', 'SYSTEM', 'active')
            RETURNING id INTO v_key_id;
        END IF;
        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
        VALUES
            (v_key_id, v_school.id, 'Going', 'going', 'active', 1),
            (v_key_id, v_school.id, 'At Stop', 'at_stop', 'active', 2),
            (v_key_id, v_school.id, 'Not Travelling', 'not_travelling', 'active', 3)
        ON CONFLICT DO NOTHING;
    END LOOP;
END $$;

-- 6. Helper: Haversine distance (km)
CREATE OR REPLACE FUNCTION public.fn_haversine_km(
    p_lat1 NUMERIC, p_lng1 NUMERIC,
    p_lat2 NUMERIC, p_lng2 NUMERIC
) RETURNS NUMERIC
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_r NUMERIC := 6371.0;
    v_dlat DOUBLE PRECISION;
    v_dlng DOUBLE PRECISION;
    v_a DOUBLE PRECISION;
BEGIN
    IF p_lat1 IS NULL OR p_lng1 IS NULL OR p_lat2 IS NULL OR p_lng2 IS NULL THEN
        RETURN NULL;
    END IF;
    v_dlat := RADIANS((p_lat2 - p_lat1)::DOUBLE PRECISION);
    v_dlng := RADIANS((p_lng2 - p_lng1)::DOUBLE PRECISION);
    v_a := POWER(SIN(v_dlat / 2.0), 2)
        + COS(RADIANS(p_lat1::DOUBLE PRECISION))
        * COS(RADIANS(p_lat2::DOUBLE PRECISION))
        * POWER(SIN(v_dlng / 2.0), 2);
    RETURN ROUND((v_r * 2.0 * ATAN2(SQRT(v_a), SQRT(GREATEST(0.0, 1.0 - v_a))))::NUMERIC, 2);
END;
$$;

-- 7. SP: Resolve authorized students for requester (Student self / Parent ward / Admin override)
CREATE OR REPLACE FUNCTION public.fn_resolve_authorized_students(
    p_school_id UUID,
    p_requester_id UUID,
    p_requested_student_id UUID DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_req RECORD;
    v_role TEXT;
    v_wards JSONB := '[]'::JSONB;
    v_target_id UUID;
    v_allowed BOOLEAN := FALSE;
BEGIN
    SELECT id, full_name, role, school_id, ward_student_id, class, roll_number, avatar_url
    INTO v_req
    FROM public.profiles
    WHERE id = p_requester_id;

    IF v_req.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Requester profile not found');
    END IF;

    v_role := LOWER(COALESCE(v_req.role, ''));
    IF v_req.school_id IS NOT NULL AND v_req.school_id != p_school_id AND v_role != 'super_admin' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Cross-school access denied');
    END IF;

    IF v_role = 'student' THEN
        v_target_id := COALESCE(p_requested_student_id, v_req.id);
        IF v_target_id != v_req.id THEN
            RETURN jsonb_build_object('success', false, 'error', 'Students can only access their own transport');
        END IF;
        v_wards := jsonb_build_array(jsonb_build_object(
            'id', v_req.id,
            'full_name', v_req.full_name,
            'class_name', COALESCE(v_req.class, ''),
            'roll_number', COALESCE(v_req.roll_number::TEXT, ''),
            'avatar_url', v_req.avatar_url
        ));
        v_allowed := TRUE;
    ELSIF v_role = 'parent' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', w.id,
            'full_name', w.full_name,
            'class_name', COALESCE(w.class, ''),
            'roll_number', COALESCE(w.roll_number::TEXT, ''),
            'avatar_url', w.avatar_url
        )), '[]'::JSONB)
        INTO v_wards
        FROM public.profiles w
        WHERE w.school_id = p_school_id
          AND w.id = v_req.ward_student_id;

        IF jsonb_array_length(v_wards) = 0 THEN
            RETURN jsonb_build_object('success', false, 'error', 'No ward student linked to parent account');
        END IF;

        v_target_id := COALESCE(p_requested_student_id, (v_wards->0->>'id')::UUID);
        SELECT EXISTS (
            SELECT 1 FROM jsonb_array_elements(v_wards) elem
            WHERE (elem->>'id')::UUID = v_target_id
        ) INTO v_allowed;
        IF NOT v_allowed THEN
            RETURN jsonb_build_object('success', false, 'error', 'Guardian access denied for requested student');
        END IF;
    ELSIF v_role IN ('admin', 'super_admin') THEN
        v_target_id := p_requested_student_id;
        IF v_target_id IS NOT NULL THEN
            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'id', s.id,
                'full_name', s.full_name,
                'class_name', COALESCE(s.class, ''),
                'roll_number', COALESCE(s.roll_number::TEXT, ''),
                'avatar_url', s.avatar_url
            )), '[]'::JSONB)
            INTO v_wards
            FROM public.profiles s
            WHERE s.id = v_target_id AND s.school_id = p_school_id;
            v_allowed := (jsonb_array_length(v_wards) > 0);
        END IF;
        IF NOT v_allowed THEN
            RETURN jsonb_build_object('success', false, 'error', 'Target student not found in school');
        END IF;
    ELSE
        RETURN jsonb_build_object('success', false, 'error', 'Role not authorized for student transport');
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'requester_role', v_role,
        'student_id', v_target_id,
        'wards', v_wards
    );
END;
$$;

-- 8. SP: Student Live Tracking & Transport Overview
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
    v_route public.transport_routes%ROWTYPE;
    v_vehicle public.vehicles%ROWTYPE;
    v_has_vehicle BOOLEAN := FALSE;
    v_driver public.drivers%ROWTYPE;
    v_has_driver BOOLEAN := FALSE;
    v_trip public.vehicle_trips%ROWTYPE;
    v_has_trip BOOLEAN := FALSE;
    v_direction TEXT := 'pickup';
    v_lat NUMERIC;
    v_lng NUMERIC;
    v_speed NUMERIC;
    v_heading NUMERIC;
    v_last_ping TIMESTAMPTZ;
    v_age_sec INT;
    v_gps_status TEXT := 'unavailable';
    v_is_stale BOOLEAN := TRUE;
    v_gps_warning TEXT;
    v_stu_log_status TEXT := 'yet_to_pick';
    v_avail public.student_transport_availability%ROWTYPE;
    v_leave public.leave_applications%ROWTYPE;
    v_on_leave BOOLEAN := FALSE;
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
BEGIN
    SELECT id, full_name, class, roll_number, phone, avatar_url
    INTO v_student
    FROM public.profiles
    WHERE id = p_student_id AND school_id = p_school_id;

    IF v_student.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Student not found');
    END IF;

    SELECT * INTO v_assign
    FROM public.student_transport
    WHERE school_id = p_school_id AND student_id = p_student_id
    LIMIT 1;

    IF v_assign.id IS NULL THEN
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

    SELECT * INTO v_route
    FROM public.transport_routes
    WHERE id = v_route_id AND school_id = p_school_id;

    IF v_route.id IS NULL THEN
        SELECT * INTO v_route
        FROM public.transport_routes
        WHERE vehicle_id = v_route_id AND school_id = p_school_id
        LIMIT 1;
        IF v_route.id IS NOT NULL THEN
            v_route_id := v_route.id;
        END IF;
    END IF;

    IF v_route.vehicle_id IS NOT NULL THEN
        SELECT * INTO v_vehicle FROM public.vehicles WHERE id = v_route.vehicle_id;
        v_has_vehicle := (v_vehicle.id IS NOT NULL);
    END IF;

    IF v_route.driver_id IS NOT NULL THEN
        SELECT * INTO v_driver FROM public.drivers WHERE id = v_route.driver_id;
        v_has_driver := (v_driver.id IS NOT NULL);
    END IF;

    SELECT * INTO v_trip
    FROM public.vehicle_trips
    WHERE school_id = p_school_id
      AND route_id = v_route_id
      AND status IN ('in_progress', 'paused')
    ORDER BY actual_start DESC NULLS LAST, updated_at DESC
    LIMIT 1;

    IF v_trip.id IS NULL THEN
        SELECT * INTO v_trip
        FROM public.vehicle_trips
        WHERE school_id = p_school_id
          AND route_id = v_route_id
          AND COALESCE(schedule_instance_date, start_date::DATE, (COALESCE(actual_start, scheduled_start, created_at) AT TIME ZONE 'Asia/Kolkata')::DATE) = v_today
        ORDER BY updated_at DESC NULLS LAST, created_at DESC
        LIMIT 1;
    END IF;

    IF v_trip.id IS NULL THEN
        SELECT * INTO v_trip
        FROM public.vehicle_trips
        WHERE school_id = p_school_id AND route_id = v_route_id
        ORDER BY updated_at DESC NULLS LAST, created_at DESC
        LIMIT 1;
    END IF;
    v_has_trip := (v_trip.id IS NOT NULL);

    v_direction := LOWER(COALESCE(
        NULLIF(p_trip_type, ''),
        CASE WHEN v_has_trip THEN NULLIF(v_trip.trip_type, '') ELSE NULL END,
        CASE WHEN LOWER(COALESCE(v_route.route_type, '')) LIKE '%drop%' AND LOWER(COALESCE(v_route.route_type, '')) NOT LIKE '%pickup%' THEN 'drop' ELSE 'pickup' END
    ));
    IF v_direction NOT IN ('pickup', 'drop') THEN
        v_direction := 'pickup';
    END IF;

    -- Real GPS resolution (NEVER simulate coordinates)
    v_lat := COALESCE(
        CASE WHEN v_has_vehicle THEN v_vehicle.current_lat ELSE NULL END,
        CASE WHEN v_has_trip THEN v_trip.current_lat ELSE NULL END,
        v_route.latitude
    );
    v_lng := COALESCE(
        CASE WHEN v_has_vehicle THEN v_vehicle.current_lng ELSE NULL END,
        CASE WHEN v_has_trip THEN v_trip.current_lng ELSE NULL END,
        v_route.longitude
    );
    v_speed := COALESCE(CASE WHEN v_has_vehicle THEN v_vehicle.speed ELSE NULL END, 0);
    v_heading := COALESCE(CASE WHEN v_has_vehicle THEN v_vehicle.heading ELSE NULL END, 0);
    v_last_ping := COALESCE(
        CASE WHEN v_has_vehicle THEN v_vehicle.last_ping_at ELSE NULL END,
        CASE WHEN v_has_trip THEN v_trip.updated_at ELSE NULL END,
        v_route.updated_at
    );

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
        ELSIF v_trip.status = 'completed' THEN
            v_gps_status := 'trip_completed';
            v_is_stale := TRUE;
            v_gps_warning := 'Trip has ended. Showing last recorded position.';
        ELSIF v_trip.status = 'cancelled' THEN
            v_gps_status := 'trip_cancelled';
            v_is_stale := TRUE;
            v_gps_warning := 'Trip was cancelled.';
        ELSIF v_trip.status IN ('in_progress', 'paused') THEN
            IF v_age_sec IS NULL OR v_age_sec > 180 THEN
                v_gps_status := 'stale';
                v_is_stale := TRUE;
                v_gps_warning := 'GPS update delayed (' || COALESCE((v_age_sec / 60)::TEXT || ' min ago', 'old ping') || '). Showing last known location.';
            ELSE
                v_gps_status := CASE WHEN v_trip.status = 'paused' THEN 'paused' ELSE 'live' END;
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
        WHERE trip_id = v_trip.id AND student_id = p_student_id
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
    v_on_leave := (v_leave.id IS NOT NULL);

    -- Availability check today (Asia/Kolkata)
    SELECT * INTO v_avail
    FROM public.student_transport_availability
    WHERE school_id = p_school_id
      AND student_id = p_student_id
      AND service_date = v_today
      AND trip_type = v_direction
    LIMIT 1;

    -- Duration & speed estimation
    IF v_route.start_time IS NOT NULL AND v_route.end_time IS NOT NULL THEN
        v_dur_mins := GREATEST(0, (EXTRACT(EPOCH FROM (v_route.end_time - v_route.start_time)) / 60)::INT);
    END IF;
    v_avg_speed := GREATEST(12.0, COALESCE(NULLIF(v_speed, 0), NULLIF(v_route.avg_speed_kmh, 0), 25.0));

    -- Build ordered stops (reversed order for return/drop direction)
    FOR v_stop_rec IN
        SELECT
            s.*,
            tsl.status AS log_status,
            tsl.actual_arrival
        FROM public.transport_route_stops s
        LEFT JOIN public.trip_stop_logs tsl
            ON v_has_trip AND tsl.trip_id = v_trip.id AND tsl.stop_id = s.id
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

    -- Dynamic calculated status (strictly derived from real state)
    IF v_on_leave THEN
        v_calc_code := 'on_leave';
        v_calc_label := 'You are on approved leave today';
        v_calc_sub := 'Driver has been notified automatically to skip pickup.';
        v_calc_tone := 'info';
    ELSIF NOT v_has_trip THEN
        v_calc_code := 'trip_not_started';
        v_calc_label := 'Trip has not started yet';
        v_calc_sub := 'Scheduled start ' || COALESCE(TO_CHAR(v_route.start_time, 'HH12:MI AM'), 'today');
        v_calc_tone := 'neutral';
    ELSIF v_trip.status = 'completed' THEN
        v_calc_code := 'trip_completed';
        v_calc_label := CASE WHEN v_direction = 'pickup' THEN 'Bus has reached School' ELSE 'Trip completed' END;
        v_calc_sub := 'Completed at ' || COALESCE(TO_CHAR(v_trip.actual_end AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM'), 'recently');
        v_calc_tone := 'success';
    ELSIF v_trip.status = 'cancelled' THEN
        v_calc_code := 'trip_cancelled';
        v_calc_label := 'Trip Cancelled';
        v_calc_sub := COALESCE(v_trip.cancellation_reason, 'Contact Transport Office for details.');
        v_calc_tone := 'danger';
    ELSIF v_trip.status = 'paused' THEN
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
    ELSIF v_stu_log_status = 'absent' OR v_avail.status = 'not_travelling' THEN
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
    ELSIF COALESCE(
        CASE WHEN v_has_trip THEN v_trip.delay_minutes ELSE NULL END,
        CASE WHEN v_has_vehicle THEN v_vehicle.delay_minutes ELSE NULL END,
        v_route.delay_minutes,
        0
    ) > 5 THEN
        v_calc_code := 'delayed';
        v_calc_label := 'Bus delayed by ~' || COALESCE(
            CASE WHEN v_has_trip THEN v_trip.delay_minutes ELSE NULL END,
            CASE WHEN v_has_vehicle THEN v_vehicle.delay_minutes ELSE NULL END,
            v_route.delay_minutes
        ) || ' min';
        v_calc_sub := 'Next stop: ' || COALESCE(v_next_stop_name, v_route.next_stop, 'On route');
        v_calc_tone := 'warning';
    ELSIF v_direction = 'drop' THEN
        v_calc_code := 'return_trip_started';
        v_calc_label := 'Return trip started — on the way to your stop';
        v_calc_sub := COALESCE('Next: ' || v_next_stop_name, 'On route');
        v_calc_tone := 'live';
    ELSE
        v_calc_code := 'on_way_to_school';
        v_calc_label := 'Bus is on the way to School';
        v_calc_sub := COALESCE('Next stop: ' || v_next_stop_name, 'Active route');
        v_calc_tone := 'live';
    END IF;

    -- Today's Trip Status Timeline (4 stages)
    IF v_direction = 'pickup' THEN
        v_timeline := jsonb_build_array(
            jsonb_build_object(
                'key', 'departed',
                'label', 'Departed',
                'time', COALESCE(CASE WHEN v_has_trip THEN TO_CHAR(v_trip.actual_start AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') ELSE NULL END, TO_CHAR(v_route.start_time, 'HH12:MI AM'), '--'),
                'completed', (v_has_trip AND v_trip.status IN ('in_progress', 'paused', 'completed')),
                'active', (v_has_trip AND v_trip.status IN ('in_progress', 'paused') AND v_completed_count = 0)
            ),
            jsonb_build_object(
                'key', 'on_route',
                'label', 'On Route',
                'time', CASE WHEN v_has_trip AND v_trip.status IN ('in_progress', 'paused') AND v_last_ping IS NOT NULL THEN TO_CHAR(v_last_ping AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') ELSE COALESCE(v_next_stop_name, '--') END,
                'completed', (v_completed_count > 0 OR v_my_stop_completed OR v_stu_log_status = 'picked' OR (v_has_trip AND v_trip.status = 'completed')),
                'active', (v_has_trip AND v_trip.status IN ('in_progress', 'paused') AND NOT v_my_stop_completed)
            ),
            jsonb_build_object(
                'key', 'my_stop',
                'label', 'My Stop',
                'time', CASE WHEN v_my_pickup_time IS NOT NULL THEN '~ ' || TO_CHAR(v_my_pickup_time, 'HH12:MI AM') ELSE '--' END,
                'completed', (v_my_stop_completed OR v_stu_log_status IN ('picked', 'dropped') OR (v_has_trip AND v_trip.status = 'completed')),
                'active', (v_calc_code IN ('approaching_stop', 'arrived_at_stop'))
            ),
            jsonb_build_object(
                'key', 'school',
                'label', 'School',
                'time', COALESCE(TO_CHAR(v_school_stop_eta, 'HH12:MI AM'), TO_CHAR(v_route.end_time, 'HH12:MI AM'), '--'),
                'completed', ((v_has_trip AND v_trip.status = 'completed') OR v_school_completed),
                'active', (v_stu_log_status = 'picked' AND v_has_trip AND v_trip.status = 'in_progress')
            )
        );
    ELSE
        v_timeline := jsonb_build_array(
            jsonb_build_object(
                'key', 'departed_school',
                'label', 'School',
                'time', COALESCE(CASE WHEN v_has_trip THEN TO_CHAR(v_trip.actual_start AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') ELSE NULL END, TO_CHAR(v_route.start_time, 'HH12:MI AM'), '--'),
                'completed', (v_has_trip AND v_trip.status IN ('in_progress', 'paused', 'completed')),
                'active', (v_has_trip AND v_trip.status IN ('in_progress', 'paused') AND v_completed_count = 0)
            ),
            jsonb_build_object(
                'key', 'returning',
                'label', 'Returning',
                'time', COALESCE(v_next_stop_name, '--'),
                'completed', (v_completed_count > 0 OR v_my_stop_completed OR (v_has_trip AND v_trip.status = 'completed')),
                'active', (v_has_trip AND v_trip.status IN ('in_progress', 'paused') AND NOT v_my_stop_completed)
            ),
            jsonb_build_object(
                'key', 'my_drop_stop',
                'label', 'My Stop',
                'time', CASE WHEN v_my_drop_time IS NOT NULL THEN '~ ' || TO_CHAR(v_my_drop_time, 'HH12:MI AM') ELSE '--' END,
                'completed', (v_my_stop_completed OR v_stu_log_status = 'dropped' OR (v_has_trip AND v_trip.status = 'completed')),
                'active', (v_calc_code = 'approaching_drop_stop')
            ),
            jsonb_build_object(
                'key', 'completed',
                'label', 'Dropped',
                'time', COALESCE(CASE WHEN v_has_trip THEN TO_CHAR(v_trip.actual_end AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') ELSE NULL END, TO_CHAR(v_route.end_time, 'HH12:MI AM'), '--'),
                'completed', ((v_has_trip AND v_trip.status = 'completed') OR v_stu_log_status = 'dropped'),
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

    -- Emergency / transport office contacts (supports school-specific + global null rows)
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
            'id', v_route.id,
            'route_code', COALESCE(v_route.route_code, ''),
            'route_name', COALESCE(v_route.route_name, ''),
            'route_type', COALESCE(v_route.route_type, 'Pickup & Drop'),
            'distance_km', COALESCE(v_route.distance_km, 0),
            'estimated_duration_mins', v_dur_mins,
            'start_time', TO_CHAR(v_route.start_time, 'HH12:MI AM'),
            'end_time', TO_CHAR(v_route.end_time, 'HH12:MI AM'),
            'live_status', COALESCE(CASE WHEN v_has_vehicle THEN v_vehicle.live_status ELSE NULL END, v_route.live_status, 'offline'),
            'next_stop', COALESCE(v_next_stop_name, v_route.next_stop, ''),
            'next_stop_eta', COALESCE(v_route.next_stop_eta, ''),
            'delay_minutes', COALESCE(
                CASE WHEN v_has_trip THEN v_trip.delay_minutes ELSE NULL END,
                CASE WHEN v_has_vehicle THEN v_vehicle.delay_minutes ELSE NULL END,
                v_route.delay_minutes,
                0
            ),
            'assistant_name', COALESCE(v_route.assistant_name, ''),
            'assistant_phone', COALESCE(v_route.assistant_phone, ''),
            'total_stops', v_total_stops,
            'completed_stops', v_completed_count
        ),
        'vehicle', CASE WHEN NOT v_has_vehicle THEN NULL ELSE jsonb_build_object(
            'id', v_vehicle.id,
            'bus_number', COALESCE(NULLIF(v_vehicle.bus_number, ''), NULLIF(v_vehicle.registration_no, ''), v_vehicle.vehicle_no, 'School Bus'),
            'registration_no', COALESCE(v_vehicle.registration_no, v_vehicle.vehicle_no, ''),
            'vehicle_type', COALESCE(v_vehicle.vehicle_type, 'Bus'),
            'make_model', COALESCE(v_vehicle.make_model, v_vehicle.model, ''),
            'seating_capacity', COALESCE(v_vehicle.seating_capacity, v_vehicle.total_capacity, 40),
            'live_status', COALESCE(v_vehicle.live_status, 'offline'),
            'speed', COALESCE(v_vehicle.speed, 0),
            'heading', COALESCE(v_vehicle.heading, 0)
        ) END,
        'driver', CASE WHEN NOT v_has_driver THEN NULL ELSE jsonb_build_object(
            'id', v_driver.id,
            'name', COALESCE(v_driver.name, ''),
            'phone', COALESCE(v_driver.phone, ''),
            'license_no', COALESCE(v_driver.license_no, ''),
            'photo_url', v_driver.photo_url,
            'status', COALESCE(v_driver.status, 'active'),
            'can_contact', (COALESCE(TRIM(v_driver.phone), '') != '')
        ) END,
        'active_trip', CASE WHEN NOT v_has_trip THEN NULL ELSE jsonb_build_object(
            'id', v_trip.id,
            'status', v_trip.status,
            'trip_type', COALESCE(v_trip.trip_type, v_direction),
            'scheduled_start', v_trip.scheduled_start,
            'actual_start', v_trip.actual_start,
            'actual_end', v_trip.actual_end,
            'delay_minutes', COALESCE(v_trip.delay_minutes, 0),
            'bus_position_ratio', COALESCE(v_trip.bus_position_ratio, 0),
            'current_stop_index', COALESCE(v_trip.current_stop_index, 0),
            'elapsed_seconds', COALESCE(v_trip.elapsed_seconds, 0)
        ) END,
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
            'next_stop_name', COALESCE(v_next_stop_name, v_route.next_stop, ''),
            'next_stop_eta_minutes', v_next_stop_eta_min,
            'distance_to_my_stop_km', v_dist_my_stop_km,
            'distance_to_school_km', v_dist_school_km,
            'school_eta_clock', COALESCE(TO_CHAR(v_school_stop_eta, 'HH12:MI AM'), TO_CHAR(v_route.end_time, 'HH12:MI AM'), ''),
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
        'on_leave_today', v_on_leave,
        'leave_details', CASE WHEN v_on_leave THEN jsonb_build_object(
            'id', v_leave.id,
            'leave_type', v_leave.leave_type,
            'start_date', v_leave.start_date,
            'end_date', v_leave.end_date,
            'reason', COALESCE(v_leave.reason, '')
        ) ELSE NULL END,
        'availability', CASE WHEN v_avail.id IS NOT NULL THEN jsonb_build_object(
            'status', v_avail.status,
            'note', COALESCE(v_avail.note, ''),
            'share_location', v_avail.share_location,
            'latitude', v_avail.latitude,
            'longitude', v_avail.longitude,
            'location_updated_at', v_avail.location_updated_at
        ) ELSE jsonb_build_object(
            'status', CASE WHEN v_on_leave THEN 'not_travelling' ELSE 'going' END,
            'note', '',
            'share_location', FALSE
        ) END,
        'stops', v_stops,
        'recent_updates', v_recent_updates,
        'emergency_contacts', v_contacts
    );
END;
$$;

-- 9. SP: Student Routes Tab & Change Request History
CREATE OR REPLACE FUNCTION public.fn_get_student_transport_routes_info(
    p_school_id UUID,
    p_student_id UUID
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_overview JSONB;
    v_available_routes JSONB := '[]'::JSONB;
    v_change_requests JSONB := '[]'::JSONB;
BEGIN
    v_overview := public.fn_get_student_transport_overview(p_school_id, p_student_id, NULL);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id,
        'route_code', r.route_code,
        'route_name', r.route_name,
        'route_type', COALESCE(r.route_type, 'Pickup & Drop'),
        'distance_km', COALESCE(r.distance_km, 0),
        'bus_number', COALESCE(NULLIF(v.bus_number, ''), NULLIF(v.registration_no, ''), v.vehicle_no, 'Unassigned'),
        'driver_name', COALESCE(d.name, 'Unassigned'),
        'stops', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', s.id,
                'stop_name', s.stop_name,
                'stop_order', s.stop_order,
                'stop_type', COALESCE(s.stop_type, 'Pickup & Drop'),
                'scheduled_time', CASE WHEN s.estimated_arrival IS NOT NULL THEN TO_CHAR(s.estimated_arrival, 'HH12:MI AM') ELSE NULL END,
                'latitude', s.latitude,
                'longitude', s.longitude
            ) ORDER BY s.stop_order ASC)
            FROM public.transport_route_stops s
            WHERE s.route_id = r.id AND (s.status IS NULL OR s.status != 'Deleted')
        ), '[]'::JSONB)
    ) ORDER BY r.route_name ASC), '[]'::JSONB)
    INTO v_available_routes
    FROM public.transport_routes r
    LEFT JOIN public.vehicles v ON v.id = r.vehicle_id
    LEFT JOIN public.drivers d ON d.id = r.driver_id
    WHERE r.school_id = p_school_id
      AND LOWER(COALESCE(r.status, 'active')) IN ('active', 'draft');

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', cr.id,
        'status', cr.status,
        'effective_from', cr.effective_from,
        'reason', cr.reason,
        'notes', COALESCE(cr.notes, ''),
        'review_remarks', COALESCE(cr.review_remarks, ''),
        'reviewed_at', cr.reviewed_at,
        'created_at', cr.created_at,
        'current_route_name', COALESCE(curr_r.route_name, ''),
        'current_stop_name', COALESCE(curr_s.stop_name, ''),
        'requested_route_id', cr.requested_route_id,
        'requested_route_name', COALESCE(req_r.route_name, ''),
        'requested_stop_id', cr.requested_stop_id,
        'requested_stop_name', COALESCE(req_s.stop_name, ''),
        'requested_drop_stop_id', cr.requested_drop_stop_id
    ) ORDER BY cr.created_at DESC), '[]'::JSONB)
    INTO v_change_requests
    FROM public.student_transport_change_requests cr
    LEFT JOIN public.transport_routes curr_r ON curr_r.id = cr.current_route_id
    LEFT JOIN public.transport_route_stops curr_s ON curr_s.id = cr.current_stop_id
    LEFT JOIN public.transport_routes req_r ON req_r.id = cr.requested_route_id
    LEFT JOIN public.transport_route_stops req_s ON req_s.id = cr.requested_stop_id
    WHERE cr.school_id = p_school_id AND cr.student_id = p_student_id;

    RETURN jsonb_build_object(
        'success', true,
        'overview', v_overview,
        'available_routes', v_available_routes,
        'change_requests', v_change_requests
    );
END;
$$;

-- 10. SP: Submit Change Route Request (Approval workflow)
CREATE OR REPLACE FUNCTION public.fn_submit_transport_change_request(
    p_school_id UUID,
    p_student_id UUID,
    p_requested_by UUID,
    p_requested_route_id UUID,
    p_requested_stop_id UUID,
    p_effective_from DATE,
    p_reason TEXT,
    p_notes TEXT DEFAULT NULL,
    p_requested_drop_stop_id UUID DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_curr RECORD;
    v_req_id UUID;
    v_route_name TEXT;
    v_stop_name TEXT;
    v_student_name TEXT;
    v_admin_rec RECORD;
BEGIN
    SELECT route_name INTO v_route_name
    FROM public.transport_routes
    WHERE id = p_requested_route_id AND school_id = p_school_id;
    IF v_route_name IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Requested route does not exist in school');
    END IF;

    SELECT stop_name INTO v_stop_name
    FROM public.transport_route_stops
    WHERE id = p_requested_stop_id AND route_id = p_requested_route_id AND (status IS NULL OR status != 'Deleted');
    IF v_stop_name IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Requested stop does not belong to selected route');
    END IF;

    SELECT COALESCE(transport_route_id, route_id) AS route_id, COALESCE(transport_stop_id, stop_id) AS stop_id
    INTO v_curr
    FROM public.student_transport
    WHERE school_id = p_school_id AND student_id = p_student_id
    LIMIT 1;

    SELECT full_name INTO v_student_name FROM public.profiles WHERE id = p_student_id;

    INSERT INTO public.student_transport_change_requests (
        school_id, student_id, requested_by,
        current_route_id, current_stop_id,
        requested_route_id, requested_stop_id, requested_drop_stop_id,
        effective_from, reason, notes, status, created_by, updated_by
    ) VALUES (
        p_school_id, p_student_id, p_requested_by,
        v_curr.route_id, v_curr.stop_id,
        p_requested_route_id, p_requested_stop_id, COALESCE(p_requested_drop_stop_id, p_requested_stop_id),
        p_effective_from, p_reason, p_notes, 'submitted', p_requested_by, p_requested_by
    )
    RETURNING id INTO v_req_id;

    -- Notify school admins
    FOR v_admin_rec IN
        SELECT id FROM public.profiles
        WHERE school_id = p_school_id AND LOWER(COALESCE(role, '')) IN ('admin', 'transport_manager')
        LIMIT 10
    LOOP
        INSERT INTO public.notifications (
            school_id, user_id, title, body, message, type, category,
            reference_id, reference_type, priority, is_read, created_by, updated_by
        ) VALUES (
            p_school_id, v_admin_rec.id,
            'Route Change Request Submitted',
            COALESCE(v_student_name, 'Student') || ' requested change to ' || v_route_name || ' (' || v_stop_name || ') from ' || p_effective_from::TEXT,
            COALESCE(v_student_name, 'Student') || ' requested change to ' || v_route_name || ' (' || v_stop_name || ')',
            'transport', 'route_changes', v_req_id, 'transport_change_request', 'normal', FALSE, p_requested_by, p_requested_by
        );
    END LOOP;

    RETURN jsonb_build_object(
        'success', true,
        'message', 'Route change request submitted for transport office review',
        'data', jsonb_build_object(
            'id', v_req_id,
            'status', 'submitted',
            'requested_route_name', v_route_name,
            'requested_stop_name', v_stop_name,
            'effective_from', p_effective_from
        )
    );
END;
$$;

-- 11. SP: List & Review Change Route Requests (Admin Fleet Management)
CREATE OR REPLACE FUNCTION public.fn_list_transport_change_requests(
    p_school_id UUID,
    p_status TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_items JSONB := '[]'::JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', cr.id,
        'student_id', cr.student_id,
        'student_name', COALESCE(stu.full_name, 'Student'),
        'class_name', COALESCE(stu.class, ''),
        'roll_number', COALESCE(stu.roll_number::TEXT, ''),
        'current_route_id', cr.current_route_id,
        'current_route_name', COALESCE(curr_r.route_name, 'Unassigned'),
        'current_stop_name', COALESCE(curr_s.stop_name, 'Unassigned'),
        'requested_route_id', cr.requested_route_id,
        'requested_route_name', COALESCE(req_r.route_name, ''),
        'requested_stop_id', cr.requested_stop_id,
        'requested_stop_name', COALESCE(req_s.stop_name, ''),
        'requested_drop_stop_id', cr.requested_drop_stop_id,
        'effective_from', cr.effective_from,
        'reason', cr.reason,
        'notes', COALESCE(cr.notes, ''),
        'status', cr.status,
        'reviewed_by_name', COALESCE(rev.full_name, ''),
        'reviewed_at', cr.reviewed_at,
        'review_remarks', COALESCE(cr.review_remarks, ''),
        'created_at', cr.created_at
    ) ORDER BY cr.created_at DESC), '[]'::JSONB)
    INTO v_items
    FROM public.student_transport_change_requests cr
    LEFT JOIN public.profiles stu ON stu.id = cr.student_id
    LEFT JOIN public.profiles rev ON rev.id = cr.reviewed_by
    LEFT JOIN public.transport_routes curr_r ON curr_r.id = cr.current_route_id
    LEFT JOIN public.transport_route_stops curr_s ON curr_s.id = cr.current_stop_id
    LEFT JOIN public.transport_routes req_r ON req_r.id = cr.requested_route_id
    LEFT JOIN public.transport_route_stops req_s ON req_s.id = cr.requested_stop_id
    WHERE cr.school_id = p_school_id
      AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(cr.status) = LOWER(p_status));

    RETURN jsonb_build_object('success', true, 'data', v_items);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_review_transport_change_request(
    p_school_id UUID,
    p_request_id UUID,
    p_reviewer_id UUID,
    p_status TEXT,
    p_remarks TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_req RECORD;
    v_norm_status TEXT := LOWER(TRIM(p_status));
    v_route_name TEXT;
    v_stop_name TEXT;
    v_parent_rec RECORD;
BEGIN
    IF v_norm_status NOT IN ('under_review', 'approved', 'rejected', 'completed', 'cancelled') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid review status: ' || p_status);
    END IF;

    SELECT * INTO v_req
    FROM public.student_transport_change_requests
    WHERE id = p_request_id AND school_id = p_school_id;

    IF v_req.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Change request not found');
    END IF;

    UPDATE public.student_transport_change_requests
    SET status = v_norm_status,
        reviewed_by = p_reviewer_id,
        reviewed_at = NOW(),
        review_remarks = COALESCE(p_remarks, review_remarks),
        updated_by = p_reviewer_id
    WHERE id = p_request_id;

    SELECT route_name INTO v_route_name FROM public.transport_routes WHERE id = v_req.requested_route_id;
    SELECT stop_name INTO v_stop_name FROM public.transport_route_stops WHERE id = v_req.requested_stop_id;

    -- Apply assignment change ONLY upon admin approval (or completion)
    IF v_norm_status = 'approved' THEN
        INSERT INTO public.student_transport (
            school_id, student_id, route_id, transport_route_id, stop_id, transport_stop_id,
            drop_stop_id, effective_from, status, created_by, updated_by
        ) VALUES (
            p_school_id, v_req.student_id, v_req.requested_route_id, v_req.requested_route_id,
            v_req.requested_stop_id, v_req.requested_stop_id,
            COALESCE(v_req.requested_drop_stop_id, v_req.requested_stop_id),
            v_req.effective_from, 'active', p_reviewer_id, p_reviewer_id
        )
        ON CONFLICT (school_id, student_id) DO UPDATE
        SET route_id = EXCLUDED.route_id,
            transport_route_id = EXCLUDED.transport_route_id,
            stop_id = EXCLUDED.stop_id,
            transport_stop_id = EXCLUDED.transport_stop_id,
            drop_stop_id = COALESCE(EXCLUDED.drop_stop_id, student_transport.drop_stop_id),
            effective_from = EXCLUDED.effective_from,
            status = 'active',
            updated_by = p_reviewer_id,
            updated_at = NOW();
    END IF;

    -- Notify student + linked guardians
    INSERT INTO public.notifications (
        school_id, user_id, title, body, message, type, category,
        reference_id, reference_type, priority, is_read, created_by, updated_by
    ) VALUES (
        p_school_id, v_req.student_id,
        'Route Change Request ' || INITCAP(REPLACE(v_norm_status, '_', ' ')),
        'Your request for ' || COALESCE(v_route_name, 'new route') || ' (' || COALESCE(v_stop_name, 'stop') || ') was marked ' || v_norm_status || COALESCE('. ' || NULLIF(p_remarks, ''), ''),
        'Route change request ' || v_norm_status,
        'transport', 'route_changes', p_request_id, 'transport_change_request', 'high', FALSE, p_reviewer_id, p_reviewer_id
    );

    FOR v_parent_rec IN
        SELECT id FROM public.profiles WHERE school_id = p_school_id AND ward_student_id = v_req.student_id
    LOOP
        INSERT INTO public.notifications (
            school_id, user_id, title, body, message, type, category,
            reference_id, reference_type, priority, is_read, created_by, updated_by
        ) VALUES (
            p_school_id, v_parent_rec.id,
            'Ward Route Change Request ' || INITCAP(REPLACE(v_norm_status, '_', ' ')),
            'Transport change request for ' || COALESCE(v_route_name, 'new route') || ' is ' || v_norm_status,
            'Ward route change request ' || v_norm_status,
            'transport', 'route_changes', p_request_id, 'transport_change_request', 'high', FALSE, p_reviewer_id, p_reviewer_id
        );
    END LOOP;

    RETURN jsonb_build_object(
        'success', true,
        'message', 'Route change request updated to ' || v_norm_status,
        'status', v_norm_status,
        'route_id', v_req.requested_route_id,
        'student_id', v_req.student_id
    );
END;
$$;

-- 12. SP: Calendar-Driven Student Transport Schedule (Never hardcoded)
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
    v_route public.transport_routes%ROWTYPE;
    v_vehicle public.vehicles%ROWTYPE;
    v_has_vehicle BOOLEAN := FALSE;
    v_driver public.drivers%ROWTYPE;
    v_has_driver BOOLEAN := FALSE;
    v_student RECORD;
    v_d DATE;
    v_days JSONB := '[]'::JSONB;
    v_holiday RECORD;
    v_special RECORD;
    v_exam RECORD;
    v_trip public.vehicle_trips%ROWTYPE;
    v_leave public.leave_applications%ROWTYPE;
    v_avail public.student_transport_availability%ROWTYPE;
    v_change_req public.student_transport_change_requests%ROWTYPE;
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

    SELECT id, full_name, class INTO v_student
    FROM public.profiles WHERE id = p_student_id AND school_id = p_school_id;

    SELECT * INTO v_assign
    FROM public.student_transport
    WHERE school_id = p_school_id AND student_id = p_student_id
    LIMIT 1;

    IF v_assign.id IS NULL THEN
        RETURN jsonb_build_object('success', true, 'assigned', false, 'days', '[]'::JSONB);
    END IF;

    v_route_id := COALESCE(v_assign.transport_route_id, v_assign.route_id);
    v_pickup_stop_id := COALESCE(v_assign.transport_stop_id, v_assign.stop_id);
    v_drop_stop_id := COALESCE(v_assign.drop_stop_id, v_pickup_stop_id);

    SELECT * INTO v_route FROM public.transport_routes WHERE id = v_route_id;
    IF v_route.vehicle_id IS NOT NULL THEN
        SELECT * INTO v_vehicle FROM public.vehicles WHERE id = v_route.vehicle_id;
        v_has_vehicle := (v_vehicle.id IS NOT NULL);
    END IF;
    IF v_route.driver_id IS NOT NULL THEN
        SELECT * INTO v_driver FROM public.drivers WHERE id = v_route.driver_id;
        v_has_driver := (v_driver.id IS NOT NULL);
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

    -- Reverse stops for afternoon return leg anchored at ~15:10 or route.end_time + 7h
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

    v_morning_start := COALESCE(TO_CHAR(v_route.start_time, 'HH12:MI AM'), '06:30 AM');
    v_morning_end := COALESCE(TO_CHAR(v_route.end_time, 'HH12:MI AM'), '07:30 AM');
    v_afternoon_start := TO_CHAR(TIME '15:10:00', 'HH12:MI AM');
    v_afternoon_end := TO_CHAR((TIME '15:10:00' + (GREATEST(15, v_offset_mins) || ' minutes')::INTERVAL)::TIME, 'HH12:MI AM');

    -- Evaluate each calendar day using Asia/Kolkata timezone
    FOR v_d IN SELECT gs::DATE FROM generate_series(p_start_date, p_end_date, '1 day'::INTERVAL) gs LOOP
        v_holiday := NULL;
        v_special := NULL;
        v_exam := NULL;
        v_trip := NULL;
        v_leave := NULL;
        v_avail := NULL;
        v_change_req := NULL;

        SELECT id, title, description INTO v_holiday
        FROM public.schedules
        WHERE school_id = p_school_id
          AND deleted_at IS NULL
          AND LOWER(COALESCE(schedule_type, '')) = 'holiday'
          AND (start_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))::DATE <= v_d
          AND (end_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))::DATE >= v_d
        LIMIT 1;

        SELECT id, title, schedule_type INTO v_special
        FROM public.schedules
        WHERE school_id = p_school_id
          AND deleted_at IS NULL
          AND LOWER(COALESCE(schedule_type, '')) IN ('special_working_day', 'transport_special')
          AND (start_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))::DATE <= v_d
          AND (end_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))::DATE >= v_d
        LIMIT 1;

        SELECT id, title INTO v_exam
        FROM public.schedules
        WHERE school_id = p_school_id
          AND deleted_at IS NULL
          AND LOWER(COALESCE(schedule_type, '')) = 'exam'
          AND (start_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))::DATE <= v_d
          AND (end_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))::DATE >= v_d
        LIMIT 1;

        SELECT * INTO v_trip
        FROM public.vehicle_trips
        WHERE school_id = p_school_id
          AND route_id = v_route_id
          AND COALESCE(schedule_instance_date, start_date::DATE, (COALESCE(actual_start, scheduled_start, created_at) AT TIME ZONE 'Asia/Kolkata')::DATE) = v_d
        ORDER BY updated_at DESC NULLS LAST, created_at DESC
        LIMIT 1;

        SELECT * INTO v_leave
        FROM public.leave_applications
        WHERE school_id = p_school_id
          AND applicant_id = p_student_id
          AND status = 'approved'
          AND start_date <= v_d AND end_date >= v_d
        LIMIT 1;

        SELECT * INTO v_avail
        FROM public.student_transport_availability
        WHERE school_id = p_school_id
          AND student_id = p_student_id
          AND service_date = v_d
          AND trip_type = 'pickup'
        LIMIT 1;

        SELECT * INTO v_change_req
        FROM public.student_transport_change_requests
        WHERE school_id = p_school_id
          AND student_id = p_student_id
          AND status = 'approved'
          AND effective_from = v_d
        LIMIT 1;

        IF v_trip.id IS NOT NULL AND v_trip.status = 'cancelled' THEN
            v_day_status := 'cancelled_trip';
            v_academic_label := 'Cancelled Trip';
            v_is_operational := FALSE;
        ELSIF v_holiday.id IS NOT NULL THEN
            v_day_status := 'holiday';
            v_academic_label := COALESCE(v_holiday.title, 'Holiday');
            v_is_operational := FALSE;
        ELSIF EXTRACT(DOW FROM v_d) = 0 AND v_special.id IS NULL AND v_trip.id IS NULL THEN
            v_day_status := 'weekly_off';
            v_academic_label := 'Sunday / Weekly Off';
            v_is_operational := FALSE;
        ELSIF v_leave.id IS NOT NULL THEN
            v_day_status := 'on_leave';
            v_academic_label := 'Approved Leave';
            v_is_operational := TRUE;
        ELSIF v_trip.id IS NOT NULL AND (COALESCE(v_trip.delay_minutes, 0) > 5 OR COALESCE(v_trip.notes, '') ILIKE '%modified%') THEN
            v_day_status := 'modified_schedule';
            v_academic_label := 'Modified Schedule';
            v_is_operational := TRUE;
        ELSIF v_special.id IS NOT NULL THEN
            v_day_status := 'special_working_day';
            v_academic_label := COALESCE(v_special.title, 'Special Working Day');
            v_is_operational := TRUE;
        ELSIF v_exam.id IS NOT NULL THEN
            v_day_status := 'exam_day';
            v_academic_label := COALESCE(v_exam.title, 'Exam Day');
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
            'on_leave', (v_leave.id IS NOT NULL),
            'availability_status', COALESCE(v_avail.status, CASE WHEN v_leave.id IS NOT NULL THEN 'not_travelling' ELSE 'going' END),
            'holiday_title', CASE WHEN v_holiday.id IS NOT NULL THEN v_holiday.title ELSE NULL END,
            'cancellation_reason', CASE WHEN v_trip.id IS NOT NULL THEN v_trip.cancellation_reason ELSE NULL END,
            'effective_route_change', (v_change_req.id IS NOT NULL),
            'bus_number', COALESCE(
                CASE WHEN v_has_vehicle THEN NULLIF(v_vehicle.bus_number, '') ELSE NULL END,
                CASE WHEN v_has_vehicle THEN NULLIF(v_vehicle.registration_no, '') ELSE NULL END,
                CASE WHEN v_has_vehicle THEN v_vehicle.vehicle_no ELSE NULL END,
                'Assigned Bus'
            ),
            'driver_name', CASE WHEN v_has_driver THEN COALESCE(v_driver.name, '') ELSE '' END,
            'route_name', COALESCE(v_route.route_name, ''),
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
        'route_name', COALESCE(v_route.route_name, ''),
        'notice', v_notice,
        'days', v_days
    );
END;
$$;

-- 13. SP: My Bus & Digital Pass Data
CREATE OR REPLACE FUNCTION public.fn_get_student_my_bus_and_pass(
    p_school_id UUID,
    p_student_id UUID
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_overview JSONB;
    v_assign public.student_transport%ROWTYPE;
    v_vehicle public.vehicles%ROWTYPE;
    v_has_vehicle BOOLEAN := FALSE;
    v_driver public.drivers%ROWTYPE;
    v_has_driver BOOLEAN := FALSE;
    v_route public.transport_routes%ROWTYPE;
    v_school public.schools%ROWTYPE;
BEGIN
    v_overview := public.fn_get_student_transport_overview(p_school_id, p_student_id, NULL);
    IF NOT COALESCE((v_overview->>'assigned')::BOOLEAN, FALSE) THEN
        RETURN v_overview;
    END IF;

    SELECT * INTO v_school FROM public.schools WHERE id = p_school_id;
    SELECT * INTO v_assign FROM public.student_transport WHERE school_id = p_school_id AND student_id = p_student_id LIMIT 1;
    SELECT * INTO v_route FROM public.transport_routes WHERE id = COALESCE(v_assign.transport_route_id, v_assign.route_id);
    IF v_route.vehicle_id IS NOT NULL THEN
        SELECT * INTO v_vehicle FROM public.vehicles WHERE id = v_route.vehicle_id;
        v_has_vehicle := (v_vehicle.id IS NOT NULL);
    END IF;
    IF v_route.driver_id IS NOT NULL THEN
        SELECT * INTO v_driver FROM public.drivers WHERE id = v_route.driver_id;
        v_has_driver := (v_driver.id IS NOT NULL);
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'assigned', true,
        'school_name', COALESCE(v_school.name, 'EduSHAMIIT'),
        'overview', v_overview,
        'vehicle_details', CASE WHEN NOT v_has_vehicle THEN NULL ELSE jsonb_build_object(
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
        ) END,
        'driver_details', CASE WHEN NOT v_has_driver THEN NULL ELSE jsonb_build_object(
            'id', v_driver.id,
            'name', COALESCE(v_driver.name, ''),
            'phone', COALESCE(v_driver.phone, ''),
            'license_no', COALESCE(v_driver.license_no, ''),
            'experience_years', COALESCE(v_driver.experience_years, 0),
            'photo_url', v_driver.photo_url,
            'status', COALESCE(v_driver.status, 'active')
        ) END,
        'attendant_details', jsonb_build_object(
            'name', COALESCE(v_route.assistant_name, ''),
            'phone', COALESCE(v_route.assistant_phone, ''),
            'assigned', (COALESCE(TRIM(v_route.assistant_name), '') != '')
        )
    );
END;
$$;

-- 14. SP: Set Student Daily Availability & Optional Live Pin (Synced to Driver Trip)
CREATE OR REPLACE FUNCTION public.fn_set_student_trip_availability(
    p_school_id UUID,
    p_student_id UUID,
    p_status TEXT,
    p_trip_type TEXT DEFAULT 'pickup',
    p_service_date DATE DEFAULT NULL,
    p_note TEXT DEFAULT NULL,
    p_share_location BOOLEAN DEFAULT FALSE,
    p_latitude NUMERIC DEFAULT NULL,
    p_longitude NUMERIC DEFAULT NULL,
    p_accuracy_m NUMERIC DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_today DATE := COALESCE(p_service_date, (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE);
    v_type TEXT := LOWER(COALESCE(NULLIF(p_trip_type, ''), 'pickup'));
    v_status TEXT := LOWER(TRIM(p_status));
    v_assign RECORD;
    v_route_id UUID;
    v_stop_id UUID;
    v_active_trip RECORD;
    v_student_name TEXT;
    v_row public.student_transport_availability%ROWTYPE;
BEGIN
    IF v_status NOT IN ('going', 'at_stop', 'not_travelling') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid availability status: ' || p_status);
    END IF;
    IF v_type NOT IN ('pickup', 'drop') THEN
        v_type := 'pickup';
    END IF;

    SELECT * INTO v_assign
    FROM public.student_transport
    WHERE school_id = p_school_id AND student_id = p_student_id
    LIMIT 1;
    IF v_assign.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'No bus route assigned to student');
    END IF;

    v_route_id := COALESCE(v_assign.transport_route_id, v_assign.route_id);
    v_stop_id := CASE
        WHEN v_type = 'drop' THEN COALESCE(v_assign.drop_stop_id, v_assign.transport_stop_id, v_assign.stop_id)
        ELSE COALESCE(v_assign.transport_stop_id, v_assign.stop_id)
    END;

    SELECT * INTO v_active_trip
    FROM public.vehicle_trips
    WHERE school_id = p_school_id AND route_id = v_route_id AND status IN ('in_progress', 'paused')
    ORDER BY actual_start DESC NULLS LAST
    LIMIT 1;

    INSERT INTO public.student_transport_availability (
        school_id, student_id, route_id, stop_id, trip_id,
        service_date, trip_type, status, note,
        share_location, latitude, longitude, accuracy_m, location_updated_at
    ) VALUES (
        p_school_id, p_student_id, v_route_id, v_stop_id, v_active_trip.id,
        v_today, v_type, v_status, p_note,
        COALESCE(p_share_location, FALSE),
        CASE WHEN COALESCE(p_share_location, FALSE) THEN p_latitude ELSE NULL END,
        CASE WHEN COALESCE(p_share_location, FALSE) THEN p_longitude ELSE NULL END,
        CASE WHEN COALESCE(p_share_location, FALSE) THEN p_accuracy_m ELSE NULL END,
        CASE WHEN COALESCE(p_share_location, FALSE) AND p_latitude IS NOT NULL THEN NOW() ELSE NULL END
    )
    ON CONFLICT (school_id, student_id, service_date, trip_type) DO UPDATE
    SET route_id = EXCLUDED.route_id,
        stop_id = EXCLUDED.stop_id,
        trip_id = COALESCE(EXCLUDED.trip_id, student_transport_availability.trip_id),
        status = EXCLUDED.status,
        note = EXCLUDED.note,
        share_location = EXCLUDED.share_location,
        latitude = CASE WHEN EXCLUDED.share_location THEN EXCLUDED.latitude ELSE NULL END,
        longitude = CASE WHEN EXCLUDED.share_location THEN EXCLUDED.longitude ELSE NULL END,
        accuracy_m = CASE WHEN EXCLUDED.share_location THEN EXCLUDED.accuracy_m ELSE NULL END,
        location_updated_at = CASE WHEN EXCLUDED.share_location AND EXCLUDED.latitude IS NOT NULL THEN NOW() ELSE NULL END,
        updated_at = NOW()
    RETURNING * INTO v_row;

    -- Sync active today's student_trip_logs immediately so driver sees status
    IF v_active_trip.id IS NOT NULL AND v_today = (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE THEN
        IF v_status = 'not_travelling' THEN
            INSERT INTO public.student_trip_logs (school_id, trip_id, student_id, stop_id, status, updated_at)
            VALUES (p_school_id, v_active_trip.id, p_student_id, v_stop_id, 'absent', NOW())
            ON CONFLICT (trip_id, student_id) DO UPDATE
            SET status = CASE WHEN student_trip_logs.status IN ('picked', 'dropped') THEN student_trip_logs.status ELSE 'absent' END,
                updated_at = NOW();
        ELSE
            UPDATE public.student_trip_logs
            SET status = 'yet_to_pick', updated_at = NOW()
            WHERE trip_id = v_active_trip.id AND student_id = p_student_id AND status = 'absent';
        END IF;
    END IF;

    SELECT full_name INTO v_student_name FROM public.profiles WHERE id = p_student_id;

    RETURN jsonb_build_object(
        'success', true,
        'route_id', v_route_id,
        'trip_id', v_active_trip.id,
        'student_name', COALESCE(v_student_name, 'Student'),
        'data', to_jsonb(v_row)
    );
END;
$$;

-- 15. SP: Transport Alerts Feed & Preferences
CREATE OR REPLACE FUNCTION public.fn_get_student_transport_alerts(
    p_school_id UUID,
    p_student_id UUID,
    p_user_id UUID,
    p_category TEXT DEFAULT 'all',
    p_limit INT DEFAULT 50
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_route_id UUID;
    v_cat TEXT := LOWER(COALESCE(NULLIF(p_category, ''), 'all'));
    v_items JSONB := '[]'::JSONB;
    v_unread INT := 0;
BEGIN
    SELECT COALESCE(transport_route_id, route_id) INTO v_route_id
    FROM public.student_transport
    WHERE school_id = p_school_id AND student_id = p_student_id
    LIMIT 1;

    WITH combined AS (
        SELECT
            n.id::TEXT AS id,
            n.id AS notif_uuid,
            'notification'::TEXT AS source,
            COALESCE(n.title, 'Transport Update') AS title,
            COALESCE(NULLIF(n.body, ''), NULLIF(n.message, ''), '') AS message,
            CASE
                WHEN LOWER(COALESCE(n.category, n.reference_type, '')) IN ('delays', 'bus_delay') THEN 'delays'
                WHEN LOWER(COALESCE(n.category, n.reference_type, '')) IN ('route_changes', 'transport_change_request', 'route_deviation') THEN 'route_changes'
                WHEN LOWER(COALESCE(n.category, n.type, '')) IN ('emergency') THEN 'emergency'
                WHEN LOWER(COALESCE(n.category, n.reference_type, '')) IN ('trip_updates', 'transport_trip') THEN 'trip_updates'
                ELSE 'other'
            END AS category,
            COALESCE(n.priority, 'normal') AS severity,
            COALESCE(n.is_read, FALSE) AS is_read,
            CASE
                WHEN LOWER(COALESCE(n.category, '')) = 'route_changes' OR n.reference_type = 'transport_change_request' THEN 'routes'
                WHEN LOWER(COALESCE(n.category, '')) = 'delays' THEN 'live_tracking'
                ELSE 'live_tracking'
            END AS deep_link_tab,
            n.created_at
        FROM public.notifications n
        WHERE n.school_id = p_school_id
          AND n.user_id = p_user_id
          AND (
              LOWER(COALESCE(n.type, '')) = 'transport'
              OR LOWER(COALESCE(n.reference_type, '')) LIKE 'transport%'
              OR LOWER(COALESCE(n.reference_type, '')) IN ('route_deviation', 'bus_delay', 'vehicle_live_alert')
              OR LOWER(COALESCE(n.category, '')) IN ('trip_updates', 'delays', 'route_changes', 'emergency')
          )

        UNION ALL

        SELECT
            'vla_' || a.id::TEXT AS id,
            NULL::UUID AS notif_uuid,
            'vehicle_live_alert'::TEXT AS source,
            COALESCE(a.title, 'Bus Alert') AS title,
            COALESCE(a.message, '') AS message,
            CASE
                WHEN LOWER(COALESCE(a.alert_type, '')) LIKE '%delay%' THEN 'delays'
                WHEN LOWER(COALESCE(a.alert_type, '')) LIKE '%deviation%' OR LOWER(COALESCE(a.alert_type, '')) LIKE '%route%' THEN 'route_changes'
                WHEN LOWER(COALESCE(a.alert_type, '')) LIKE '%emergency%' OR LOWER(COALESCE(a.severity, '')) = 'critical' THEN 'emergency'
                WHEN LOWER(COALESCE(a.alert_type, '')) LIKE '%trip%' OR LOWER(COALESCE(a.alert_type, '')) LIKE '%stop%' THEN 'trip_updates'
                ELSE 'other'
            END AS category,
            COALESCE(a.severity, 'info') AS severity,
            COALESCE(a.is_resolved, FALSE) AS is_read,
            CASE
                WHEN LOWER(COALESCE(a.alert_type, '')) LIKE '%deviation%' THEN 'routes'
                ELSE 'live_tracking'
            END AS deep_link_tab,
            a.created_at
        FROM public.vehicle_live_alerts a
        WHERE a.school_id = p_school_id
          AND (a.route_id = v_route_id OR (v_route_id IS NOT NULL AND a.route_id IS NULL))
    ),
    filtered AS (
        SELECT * FROM combined
        WHERE v_cat = 'all' OR category = v_cat OR (v_cat = 'trip_updates' AND category IN ('trip_updates', 'emergency'))
        ORDER BY created_at DESC
        LIMIT GREATEST(1, LEAST(p_limit, 100))
    )
    SELECT
        COALESCE(jsonb_agg(jsonb_build_object(
            'id', f.id,
            'source', f.source,
            'title', f.title,
            'message', f.message,
            'category', f.category,
            'severity', f.severity,
            'is_read', f.is_read,
            'deep_link_tab', f.deep_link_tab,
            'created_at', f.created_at
        ) ORDER BY f.created_at DESC), '[]'::JSONB)
    INTO v_items
    FROM filtered f;

    SELECT COUNT(*) INTO v_unread
    FROM public.notifications n
    WHERE n.school_id = p_school_id
      AND n.user_id = p_user_id
      AND COALESCE(n.is_read, FALSE) = FALSE
      AND (
          LOWER(COALESCE(n.type, '')) = 'transport'
          OR LOWER(COALESCE(n.reference_type, '')) LIKE 'transport%'
          OR LOWER(COALESCE(n.category, '')) IN ('trip_updates', 'delays', 'route_changes', 'emergency')
      );

    RETURN jsonb_build_object(
        'success', true,
        'unread_count', v_unread,
        'items', v_items
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_mark_transport_alerts_read(
    p_school_id UUID,
    p_user_id UUID,
    p_alert_ids UUID[] DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_updated INT := 0;
BEGIN
    IF p_alert_ids IS NOT NULL AND array_length(p_alert_ids, 1) > 0 THEN
        UPDATE public.notifications
        SET is_read = TRUE, updated_at = NOW(), updated_by = p_user_id
        WHERE school_id = p_school_id AND user_id = p_user_id AND id = ANY(p_alert_ids);
    ELSE
        UPDATE public.notifications
        SET is_read = TRUE, updated_at = NOW(), updated_by = p_user_id
        WHERE school_id = p_school_id AND user_id = p_user_id
          AND COALESCE(is_read, FALSE) = FALSE
          AND (
              LOWER(COALESCE(type, '')) = 'transport'
              OR LOWER(COALESCE(reference_type, '')) LIKE 'transport%'
              OR LOWER(COALESCE(category, '')) IN ('trip_updates', 'delays', 'route_changes', 'emergency')
          );
    END IF;
    GET DIAGNOSTICS v_updated = ROW_COUNT;
    RETURN jsonb_build_object('success', true, 'updated_count', v_updated);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_get_or_update_transport_alert_prefs(
    p_school_id UUID,
    p_user_id UUID,
    p_update JSONB DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_pref public.student_transport_alert_preferences%ROWTYPE;
BEGIN
    INSERT INTO public.student_transport_alert_preferences (school_id, user_id)
    VALUES (p_school_id, p_user_id)
    ON CONFLICT (school_id, user_id) DO NOTHING;

    IF p_update IS NOT NULL THEN
        UPDATE public.student_transport_alert_preferences
        SET trip_updates = COALESCE((p_update->>'trip_updates')::BOOLEAN, trip_updates),
            delays = COALESCE((p_update->>'delays')::BOOLEAN, delays),
            route_changes = COALESCE((p_update->>'route_changes')::BOOLEAN, route_changes),
            arrival_reminder_minutes = GREATEST(1, LEAST(60, COALESCE((p_update->>'arrival_reminder_minutes')::INT, arrival_reminder_minutes))),
            mute_non_critical = COALESCE((p_update->>'mute_non_critical')::BOOLEAN, mute_non_critical),
            emergency_alerts = TRUE,
            updated_at = NOW()
        WHERE school_id = p_school_id AND user_id = p_user_id;
    END IF;

    SELECT * INTO v_pref
    FROM public.student_transport_alert_preferences
    WHERE school_id = p_school_id AND user_id = p_user_id;

    RETURN jsonb_build_object('success', true, 'data', to_jsonb(v_pref));
END;
$$;

-- 16. Update fn_driver_trip_action: add skip_stop action and count skipped stops as resolved
CREATE OR REPLACE FUNCTION public.fn_driver_trip_action(
    p_trip_id UUID,
    p_action CHARACTER VARYING,
    p_payload JSONB DEFAULT '{}'::JSONB,
    p_user_id UUID DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_trip RECORD;
    v_route_id UUID;
    v_vehicle_id UUID;
    v_now TIMESTAMPTZ := NOW();
    v_total_stops INT;
    v_completed_stops INT;
    v_stop_id UUID;
    v_students JSONB;
    v_st JSONB;
    v_st_id UUID;
    v_st_status TEXT;
    v_st_stop_id UUID;
    v_st_drop_stop_id UUID;
    v_on_board INT := 0;
    v_trip_status TEXT;
    v_stop_order INT;
    v_next_stop_name TEXT;
    v_next_stop_eta TIME;
BEGIN
    SELECT * INTO v_trip FROM public.vehicle_trips WHERE id = p_trip_id;
    IF v_trip.id IS NULL THEN
        RAISE EXCEPTION 'Trip not found: %', p_trip_id;
    END IF;

    v_route_id := v_trip.route_id;
    v_vehicle_id := v_trip.vehicle_id;
    v_trip_status := v_trip.status;

    IF lower(p_action) = 'pause' THEN
        UPDATE public.vehicle_trips SET status = 'paused', updated_at = v_now WHERE id = p_trip_id;
        IF v_route_id IS NOT NULL THEN
            UPDATE public.transport_routes SET live_status = 'paused', updated_at = v_now WHERE id = v_route_id;
        END IF;
        IF v_vehicle_id IS NOT NULL THEN
            UPDATE public.vehicles SET live_status = 'idle', updated_at = v_now WHERE id = v_vehicle_id;
        END IF;
        RETURN jsonb_build_object('success', true, 'message', 'Trip paused', 'trip_status', 'paused');

    ELSIF lower(p_action) = 'resume' THEN
        IF v_vehicle_id IS NOT NULL THEN
            UPDATE public.vehicle_trips SET status = 'paused', updated_at = v_now WHERE vehicle_id = v_vehicle_id AND status = 'in_progress' AND id != p_trip_id;
        END IF;
        UPDATE public.vehicle_trips SET status = 'in_progress', updated_at = v_now WHERE id = p_trip_id;
        IF v_route_id IS NOT NULL THEN
            UPDATE public.transport_routes SET live_status = 'on_route', is_visible = TRUE, updated_at = v_now WHERE id = v_route_id;
        END IF;
        IF v_vehicle_id IS NOT NULL THEN
            UPDATE public.vehicles SET live_status = 'on_route', is_visible = TRUE, updated_at = v_now WHERE id = v_vehicle_id;
        END IF;
        RETURN jsonb_build_object('success', true, 'message', 'Trip resumed', 'trip_status', 'in_progress');

    ELSIF lower(p_action) = 'skip_stop' THEN
        v_stop_id := NULLIF(p_payload->>'stop_id', '')::UUID;
        IF v_stop_id IS NULL THEN
            RETURN jsonb_build_object('success', false, 'message', 'stop_id is required for skip_stop');
        END IF;

        INSERT INTO public.trip_stop_logs (school_id, trip_id, stop_id, status, actual_arrival, created_by, updated_by, updated_at)
        VALUES (v_trip.school_id, p_trip_id, v_stop_id, 'skipped', v_now, p_user_id, p_user_id, v_now)
        ON CONFLICT (trip_id, stop_id) DO UPDATE
        SET status = 'skipped',
            actual_arrival = COALESCE(trip_stop_logs.actual_arrival, v_now),
            updated_by = COALESCE(p_user_id, trip_stop_logs.updated_by),
            updated_at = v_now;

        -- Advance next_stop on transport_routes
        IF v_route_id IS NOT NULL THEN
            SELECT stop_order INTO v_stop_order FROM public.transport_route_stops WHERE id = v_stop_id;
            IF v_stop_order IS NOT NULL THEN
                SELECT s.stop_name, s.estimated_arrival
                INTO v_next_stop_name, v_next_stop_eta
                FROM public.transport_route_stops s
                LEFT JOIN public.trip_stop_logs tsl ON tsl.trip_id = p_trip_id AND tsl.stop_id = s.id
                WHERE s.route_id = v_route_id
                  AND (s.status IS NULL OR s.status != 'Deleted')
                  AND s.stop_order > v_stop_order
                  AND COALESCE(tsl.status, 'pending') = 'pending'
                ORDER BY s.stop_order ASC
                LIMIT 1;
                IF v_next_stop_name IS NOT NULL THEN
                    UPDATE public.transport_routes
                    SET next_stop = v_next_stop_name,
                        next_stop_eta = COALESCE(TO_CHAR(v_next_stop_eta, 'HH24:MI'), next_stop_eta),
                        updated_at = v_now
                    WHERE id = v_route_id;
                END IF;
            END IF;
        END IF;

        RETURN jsonb_build_object(
            'success', true,
            'message', 'Stop marked as skipped',
            'stop_id', v_stop_id,
            'stop_status', 'skipped'
        );

    ELSIF lower(p_action) = 'end' THEN
        IF v_route_id IS NOT NULL THEN
            SELECT COUNT(*) INTO v_total_stops FROM public.transport_route_stops WHERE route_id = v_route_id AND (status IS NULL OR status != 'Deleted');
            IF v_total_stops > 0 THEN
                SELECT COUNT(*) INTO v_completed_stops FROM public.trip_stop_logs WHERE trip_id = p_trip_id AND status IN ('completed', 'skipped');
                IF v_completed_stops < v_total_stops THEN
                    RETURN jsonb_build_object('success', false, 'message', 'Cannot end trip: Only ' || v_completed_stops || ' of ' || v_total_stops || ' stops are completed or skipped.');
                END IF;
            END IF;
        END IF;

        UPDATE public.vehicle_trips SET status = 'completed', actual_end = v_now, updated_at = v_now WHERE id = p_trip_id;
        IF v_route_id IS NOT NULL THEN
            UPDATE public.transport_routes SET live_status = 'offline', is_visible = FALSE, students_on_board = 0, updated_at = v_now WHERE id = v_route_id;
        END IF;
        IF v_vehicle_id IS NOT NULL THEN
            UPDATE public.vehicles SET live_status = 'offline', is_visible = FALSE, students_on_board = 0, updated_at = v_now WHERE id = v_vehicle_id;
        END IF;
        RETURN jsonb_build_object('success', true, 'message', 'Trip completed successfully', 'trip_status', 'completed');

    ELSIF lower(p_action) IN ('batch_sync', 'students_status') THEN
        v_stop_id := NULLIF(p_payload->>'stop_id', '')::UUID;
        v_students := p_payload->'students';

        IF lower(p_action) = 'batch_sync' AND v_stop_id IS NOT NULL THEN
            INSERT INTO public.trip_stop_logs (school_id, trip_id, stop_id, status, actual_arrival, updated_at)
            VALUES (v_trip.school_id, p_trip_id, v_stop_id, 'completed', v_now, v_now)
            ON CONFLICT (trip_id, stop_id) DO UPDATE
            SET status = 'completed',
                actual_arrival = COALESCE(trip_stop_logs.actual_arrival, v_now),
                updated_at = v_now;
        END IF;

        IF v_students IS NOT NULL AND jsonb_array_length(v_students) > 0 THEN
            FOR v_st IN SELECT * FROM jsonb_array_elements(v_students)
            LOOP
                v_st_id := NULLIF(v_st->>'student_id', '')::UUID;
                v_st_status := v_st->>'status';
                v_st_stop_id := NULLIF(v_st->>'stop_id', '')::UUID;
                v_st_drop_stop_id := NULLIF(v_st->>'drop_stop_id', '')::UUID;

                IF v_st_id IS NOT NULL AND v_st_status IS NOT NULL THEN
                    IF v_st_status = 'dropped' THEN
                        INSERT INTO public.student_trip_logs (school_id, trip_id, student_id, stop_id, drop_stop_id, status, updated_at)
                        VALUES (v_trip.school_id, p_trip_id, v_st_id, v_st_stop_id, COALESCE(v_st_drop_stop_id, v_stop_id), 'dropped', v_now)
                        ON CONFLICT (trip_id, student_id) DO UPDATE
                        SET status = 'dropped',
                            drop_stop_id = COALESCE(EXCLUDED.drop_stop_id, student_trip_logs.drop_stop_id),
                            updated_at = v_now;
                    ELSIF v_st_status = 'picked' THEN
                        INSERT INTO public.student_trip_logs (school_id, trip_id, student_id, stop_id, drop_stop_id, status, updated_at)
                        VALUES (v_trip.school_id, p_trip_id, v_st_id, COALESCE(v_st_stop_id, v_stop_id), NULL, 'picked', v_now)
                        ON CONFLICT (trip_id, student_id) DO UPDATE
                        SET status = 'picked',
                            stop_id = COALESCE(EXCLUDED.stop_id, student_trip_logs.stop_id),
                            drop_stop_id = NULL,
                            updated_at = v_now;
                    ELSE
                        INSERT INTO public.student_trip_logs (school_id, trip_id, student_id, stop_id, status, updated_at)
                        VALUES (v_trip.school_id, p_trip_id, v_st_id, COALESCE(v_st_stop_id, v_stop_id), v_st_status, v_now)
                        ON CONFLICT (trip_id, student_id) DO UPDATE
                        SET status = EXCLUDED.status,
                            updated_at = v_now;
                    END IF;
                END IF;
            END LOOP;
        END IF;

        SELECT COUNT(*) INTO v_on_board
        FROM public.student_trip_logs
        WHERE trip_id = p_trip_id AND status = 'picked';

        IF v_route_id IS NOT NULL THEN
            UPDATE public.transport_routes SET students_on_board = v_on_board, updated_at = v_now WHERE id = v_route_id;
        END IF;
        IF v_vehicle_id IS NOT NULL THEN
            UPDATE public.vehicles SET students_on_board = v_on_board, updated_at = v_now WHERE id = v_vehicle_id;
        END IF;

        IF lower(p_action) = 'batch_sync' AND v_route_id IS NOT NULL THEN
            SELECT COUNT(*) INTO v_total_stops FROM public.transport_route_stops WHERE route_id = v_route_id AND (status IS NULL OR status != 'Deleted');
            IF v_total_stops > 0 THEN
                SELECT COUNT(*) INTO v_completed_stops FROM public.trip_stop_logs WHERE trip_id = p_trip_id AND status IN ('completed', 'skipped');
                IF v_completed_stops >= v_total_stops THEN
                    v_trip_status := 'completed';
                    UPDATE public.vehicle_trips SET status = 'completed', actual_end = COALESCE(actual_end, v_now), updated_at = v_now WHERE id = p_trip_id;
                    UPDATE public.transport_routes SET live_status = 'offline', is_visible = FALSE, students_on_board = 0, updated_at = v_now WHERE id = v_route_id;
                    IF v_vehicle_id IS NOT NULL THEN
                        UPDATE public.vehicles SET live_status = 'offline', is_visible = FALSE, students_on_board = 0, updated_at = v_now WHERE id = v_vehicle_id;
                    END IF;
                END IF;
            END IF;
        END IF;

        RETURN jsonb_build_object(
            'success', true,
            'message', 'Batch sync completed successfully',
            'trip_status', v_trip_status,
            'students_on_board', v_on_board
        );
    ELSE
        RETURN jsonb_build_object('success', false, 'message', 'Unknown trip action: ' || p_action);
    END IF;
END;
$function$;

-- 17. SP: Driver Trip Students Context (Approved Leaves + Live Availability & Pins + Stop Skip Indicators)
CREATE OR REPLACE FUNCTION public.fn_get_driver_trip_students_context(
    p_trip_id UUID DEFAULT NULL,
    p_route_id UUID DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_today DATE := (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE;
    v_route_id UUID := p_route_id;
    v_school_id UUID;
    v_trip_type TEXT := 'pickup';
    v_students JSONB := '[]'::JSONB;
    v_stops JSONB := '[]'::JSONB;
BEGIN
    IF p_trip_id IS NOT NULL THEN
        SELECT route_id, school_id, COALESCE(NULLIF(trip_type, ''), 'pickup')
        INTO v_route_id, v_school_id, v_trip_type
        FROM public.vehicle_trips
        WHERE id = p_trip_id;
    END IF;

    IF v_route_id IS NULL THEN
        RETURN jsonb_build_object('success', true, 'students', '[]'::JSONB, 'stops', '[]'::JSONB);
    END IF;

    IF v_school_id IS NULL THEN
        SELECT school_id INTO v_school_id FROM public.transport_routes WHERE id = v_route_id;
    END IF;

    IF LOWER(v_trip_type) NOT IN ('pickup', 'drop') THEN
        v_trip_type := 'pickup';
    END IF;

    WITH student_ctx AS (
        SELECT
            st.student_id,
            COALESCE(st.transport_stop_id, st.stop_id) AS stop_id,
            (la.id IS NOT NULL) AS on_leave,
            la.leave_type,
            la.reason AS leave_reason,
            la.start_date AS leave_start_date,
            la.end_date AS leave_end_date,
            COALESCE(av.status, CASE WHEN la.id IS NOT NULL THEN 'not_travelling' ELSE 'going' END) AS availability_status,
            COALESCE(av.note, '') AS availability_note,
            COALESCE(av.share_location, FALSE) AS share_location,
            av.latitude AS student_latitude,
            av.longitude AS student_longitude,
            av.location_updated_at
        FROM public.student_transport st
        LEFT JOIN LATERAL (
            SELECT id, leave_type, reason, start_date, end_date
            FROM public.leave_applications l
            WHERE l.applicant_id = st.student_id
              AND l.school_id = v_school_id
              AND l.status = 'approved'
              AND l.start_date <= v_today
              AND l.end_date >= v_today
            ORDER BY l.approved_at DESC NULLS LAST, l.created_at DESC
            LIMIT 1
        ) la ON TRUE
        LEFT JOIN public.student_transport_availability av
            ON av.student_id = st.student_id
           AND av.school_id = v_school_id
           AND av.service_date = v_today
           AND av.trip_type = LOWER(v_trip_type)
        WHERE (st.transport_route_id = v_route_id OR st.route_id = v_route_id)
          AND COALESCE(st.status, 'active') = 'active'
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'student_id', sc.student_id,
        'stop_id', sc.stop_id,
        'on_leave', sc.on_leave,
        'leave_type', sc.leave_type,
        'leave_reason', sc.leave_reason,
        'leave_start_date', sc.leave_start_date,
        'leave_end_date', sc.leave_end_date,
        'availability_status', sc.availability_status,
        'availability_note', sc.availability_note,
        'share_location', sc.share_location,
        'student_latitude', sc.student_latitude,
        'student_longitude', sc.student_longitude,
        'location_updated_at', sc.location_updated_at
    )), '[]'::JSONB)
    INTO v_students
    FROM student_ctx sc;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'stop_id', s.id,
        'total_students', COALESCE(cnt.total_students, 0),
        'absent_or_leave_count', COALESCE(cnt.absent_count, 0),
        'all_students_absent', (COALESCE(cnt.total_students, 0) > 0 AND COALESCE(cnt.absent_count, 0) = COALESCE(cnt.total_students, 0))
    )), '[]'::JSONB)
    INTO v_stops
    FROM public.transport_route_stops s
    LEFT JOIN LATERAL (
        SELECT
            COUNT(*)::INT AS total_students,
            COUNT(*) FILTER (
                WHERE (elem->>'on_leave')::BOOLEAN = TRUE
                   OR (elem->>'availability_status') = 'not_travelling'
            )::INT AS absent_count
        FROM jsonb_array_elements(v_students) elem
        WHERE (elem->>'stop_id')::UUID = s.id
    ) cnt ON TRUE
    WHERE s.route_id = v_route_id AND (s.status IS NULL OR s.status != 'Deleted');

    RETURN jsonb_build_object(
        'success', true,
        'route_id', v_route_id,
        'service_date', v_today,
        'students', v_students,
        'stops', v_stops
    );
END;
$$;
