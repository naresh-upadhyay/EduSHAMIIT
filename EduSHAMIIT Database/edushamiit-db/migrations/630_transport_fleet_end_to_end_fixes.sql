-- Migration 630: End-to-End Transport & Fleet Management Schema, Telemetry & RPC Fixes

-- 1. Ensure vehicles table has complete telemetry, assignment & spec columns
ALTER TABLE public.vehicles
    ADD COLUMN IF NOT EXISTS live_status TEXT DEFAULT 'offline',
    ADD COLUMN IF NOT EXISTS students_on_board INT DEFAULT 0,
    ADD COLUMN IF NOT EXISTS delay_minutes INT DEFAULT 0,
    ADD COLUMN IF NOT EXISTS current_lat DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS current_lng DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS speed DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS heading DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS last_ping_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS vehicle_type TEXT,
    ADD COLUMN IF NOT EXISTS total_capacity INT,
    ADD COLUMN IF NOT EXISTS driver_id UUID REFERENCES public.drivers(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS driver_name TEXT,
    ADD COLUMN IF NOT EXISTS driver_phone TEXT,
    ADD COLUMN IF NOT EXISTS driver_license_no TEXT,
    ADD COLUMN IF NOT EXISTS model TEXT,
    ADD COLUMN IF NOT EXISTS year_of_mfg INT,
    ADD COLUMN IF NOT EXISTS color TEXT,
    ADD COLUMN IF NOT EXISTS puc_no TEXT,
    ADD COLUMN IF NOT EXISTS permit_no TEXT,
    ADD COLUMN IF NOT EXISTS transmission TEXT DEFAULT 'Manual',
    ADD COLUMN IF NOT EXISTS luggage_capacity TEXT DEFAULT '500 L',
    ADD COLUMN IF NOT EXISTS odometer_km INT DEFAULT 0,
    ADD COLUMN IF NOT EXISTS notes TEXT,
    ADD COLUMN IF NOT EXISTS registration_no TEXT,
    ADD COLUMN IF NOT EXISTS bus_number TEXT,
    ADD COLUMN IF NOT EXISTS is_visible BOOLEAN DEFAULT TRUE;

DO $$
DECLARE
    v_has_seating BOOLEAN;
    v_has_make BOOLEAN;
    v_has_year BOOLEAN;
    v_has_veh_no BOOLEAN;
BEGIN
    SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='vehicles' AND column_name='seating_capacity') INTO v_has_seating;
    SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='vehicles' AND column_name='make_model') INTO v_has_make;
    SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='vehicles' AND column_name='year') INTO v_has_year;
    SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='vehicles' AND column_name='vehicle_no') INTO v_has_veh_no;

    UPDATE public.vehicles
    SET total_capacity = COALESCE(total_capacity, 52)
    WHERE total_capacity IS NULL;

    IF v_has_seating THEN
        EXECUTE 'UPDATE public.vehicles SET total_capacity = COALESCE(seating_capacity, 52) WHERE seating_capacity IS NOT NULL AND (total_capacity IS NULL OR total_capacity = 52)';
    END IF;
    IF v_has_make THEN
        EXECUTE 'UPDATE public.vehicles SET model = COALESCE(model, make_model) WHERE model IS NULL';
    END IF;
    IF v_has_year THEN
        EXECUTE 'UPDATE public.vehicles SET year_of_mfg = COALESCE(year_of_mfg, year) WHERE year_of_mfg IS NULL';
    END IF;
    IF v_has_veh_no THEN
        EXECUTE 'UPDATE public.vehicles SET registration_no = COALESCE(registration_no, vehicle_no), bus_number = COALESCE(bus_number, vehicle_no) WHERE registration_no IS NULL OR bus_number IS NULL';
    END IF;
END $$;

-- 2. Ensure transport_routes has directionality, live tracking & attendant metadata
ALTER TABLE public.transport_routes
    ADD COLUMN IF NOT EXISTS live_status TEXT DEFAULT 'offline',
    ADD COLUMN IF NOT EXISTS is_visible BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS route_type TEXT DEFAULT 'Pickup & Drop',
    ADD COLUMN IF NOT EXISTS next_stop TEXT,
    ADD COLUMN IF NOT EXISTS next_stop_eta TEXT,
    ADD COLUMN IF NOT EXISTS delay_minutes INT DEFAULT 0,
    ADD COLUMN IF NOT EXISTS students_on_board INT DEFAULT 0,
    ADD COLUMN IF NOT EXISTS latitude DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS longitude DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS assistant_name TEXT,
    ADD COLUMN IF NOT EXISTS assistant_phone TEXT;

-- 3. Ensure driver_performance has optional vehicle_id column
ALTER TABLE public.driver_performance
    ADD COLUMN IF NOT EXISTS vehicle_id UUID REFERENCES public.vehicles(id) ON DELETE SET NULL;

-- 4. Dedicated GPS breadcrumb log table (replaces storing telemetry rows in vehicle_trips)
CREATE TABLE IF NOT EXISTS public.vehicle_location_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    vehicle_id UUID REFERENCES public.vehicles(id) ON DELETE CASCADE,
    route_id UUID REFERENCES public.transport_routes(id) ON DELETE SET NULL,
    trip_id UUID REFERENCES public.vehicle_trips(id) ON DELETE CASCADE,
    latitude DOUBLE PRECISION NOT NULL,
    longitude DOUBLE PRECISION NOT NULL,
    speed DOUBLE PRECISION,
    heading DOUBLE PRECISION,
    accuracy_m DOUBLE PRECISION,
    eta_minutes INT,
    engine_on BOOLEAN DEFAULT TRUE,
    odometer_km DOUBLE PRECISION,
    altitude_m DOUBLE PRECISION,
    signal_strength TEXT DEFAULT 'good',
    recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_veh_loc_logs_vehicle_time
    ON public.vehicle_location_logs (vehicle_id, recorded_at DESC);
CREATE INDEX IF NOT EXISTS idx_veh_loc_logs_trip_time
    ON public.vehicle_location_logs (trip_id, recorded_at DESC);
CREATE INDEX IF NOT EXISTS idx_veh_loc_logs_school
    ON public.vehicle_location_logs (school_id, recorded_at DESC);

-- 5. Dedicated Fuel Logs table (so Fleet Overview & Fuel Management use real DB records)
CREATE TABLE IF NOT EXISTS public.vehicle_fuel_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    vehicle_id UUID NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
    fuel_type TEXT NOT NULL DEFAULT 'Diesel',
    quantity_liters NUMERIC(10, 2) NOT NULL DEFAULT 0,
    total_cost NUMERIC(12, 2) NOT NULL DEFAULT 0,
    odometer_km INT DEFAULT 0,
    filled_at DATE NOT NULL DEFAULT CURRENT_DATE,
    station_name TEXT,
    receipt_no TEXT,
    notes TEXT,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_veh_fuel_logs_school_date
    ON public.vehicle_fuel_logs (school_id, filled_at DESC);

-- 6. Fix get_vehicle_dashboard_summary to compute real live_status & today trips instead of treating status='active' as 'on_route'
DROP FUNCTION IF EXISTS public.get_vehicle_dashboard_summary(uuid);
CREATE OR REPLACE FUNCTION public.get_vehicle_dashboard_summary(p_school_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
AS $function$
DECLARE
    v_total_vehicles INT := 0;
    v_on_route INT := 0;
    v_at_school INT := 0;
    v_returning INT := 0;
    v_delayed INT := 0;
    v_offline INT := 0;
    v_idle INT := 0;
    v_students_on_board INT := 0;
    v_active_trips INT := 0;
    v_completed_trips INT := 0;
    v_critical_alerts INT := 0;
    v_warning_alerts INT := 0;
BEGIN
    SELECT
        COUNT(*),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'on_route' THEN 1 ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'at_school' THEN 1 ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'returning' THEN 1 ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'delayed' OR COALESCE(delay_minutes, 0) > 5 THEN 1 ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) IN ('offline', '') THEN 1 ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) IN ('idle', 'paused', 'maintenance') THEN 1 ELSE 0 END), 0),
        COALESCE(SUM(COALESCE(students_on_board, 0)), 0)
    INTO v_total_vehicles, v_on_route, v_at_school, v_returning, v_delayed, v_offline, v_idle, v_students_on_board
    FROM public.vehicles
    WHERE (p_school_id IS NULL OR school_id = p_school_id);

    SELECT
        COALESCE(SUM(CASE WHEN LOWER(status) IN ('in_progress', 'paused') THEN 1 ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN LOWER(status) = 'completed'
            AND (DATE(COALESCE(actual_end, updated_at, created_at) AT TIME ZONE 'Asia/Kolkata') = DATE(NOW() AT TIME ZONE 'Asia/Kolkata'))
            THEN 1 ELSE 0 END), 0)
    INTO v_active_trips, v_completed_trips
    FROM public.vehicle_trips
    WHERE (p_school_id IS NULL OR school_id = p_school_id);

    SELECT
        COALESCE(SUM(CASE WHEN LOWER(severity) = 'critical' THEN 1 ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN LOWER(severity) = 'warning' THEN 1 ELSE 0 END), 0)
    INTO v_critical_alerts, v_warning_alerts
    FROM public.vehicle_live_alerts
    WHERE (is_resolved = FALSE OR is_resolved IS NULL)
      AND (p_school_id IS NULL OR school_id = p_school_id);

    RETURN jsonb_build_object(
        'total_vehicles', v_total_vehicles,
        'on_route', v_on_route,
        'at_school', v_at_school,
        'returning', v_returning,
        'delayed', v_delayed,
        'offline', v_offline,
        'idle', v_idle,
        'students_on_board', v_students_on_board,
        'active_trips', v_active_trips,
        'completed_trips_today', v_completed_trips,
        'critical_alerts', v_critical_alerts,
        'warning_alerts', v_warning_alerts
    );
END;
$function$;

-- 7. Fix fn_driver_trip_action: preserve pickup stop_id on drop, store drop_stop_id, reset vehicle visibility on completion, and return trip_status
DROP FUNCTION IF EXISTS public.fn_driver_trip_action(uuid, varchar, jsonb, uuid);
CREATE OR REPLACE FUNCTION public.fn_driver_trip_action(
    p_trip_id UUID,
    p_action VARCHAR,
    p_payload JSONB DEFAULT '{}'::jsonb,
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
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

    ELSIF lower(p_action) = 'end' THEN
        IF v_route_id IS NOT NULL THEN
            SELECT COUNT(*) INTO v_total_stops FROM public.transport_route_stops WHERE route_id = v_route_id AND (status IS NULL OR status != 'Deleted');
            IF v_total_stops > 0 THEN
                SELECT COUNT(*) INTO v_completed_stops FROM public.trip_stop_logs WHERE trip_id = p_trip_id AND status = 'completed';
                IF v_completed_stops < v_total_stops THEN
                    RETURN jsonb_build_object('success', false, 'message', 'Cannot end trip: Only ' || v_completed_stops || ' of ' || v_total_stops || ' stops are completed.');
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
                SELECT COUNT(*) INTO v_completed_stops FROM public.trip_stop_logs WHERE trip_id = p_trip_id AND status = 'completed';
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
$$;
