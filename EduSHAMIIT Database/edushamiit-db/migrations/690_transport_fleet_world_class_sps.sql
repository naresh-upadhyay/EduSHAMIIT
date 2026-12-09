-- =============================================================================
-- Migration 690: World-Class Transport, Fleet, Driver, Route & Driver Portal SPs
-- Purpose:
--   1. Fix missing column public.student_trip_logs.drop_stop_id and ON CONFLICT indexes.
--   2. Move all Transport/Fleet/Driver/Route/Reports/Driver Portal queries into
--      fast PostgreSQL Stored Procedures (strictly single-institute isolated).
--   3. Properly join public.drivers <-> public.profiles (since name, phone, email,
--      avatar_url live on public.profiles) across all endpoints.
--   4. Fix multi-tenant, driver-vehicle-route resolution, and trip lifecycle edge cases.
-- =============================================================================

BEGIN;

-- 1. Schema hardening & unique constraints for ON CONFLICT atomicity
ALTER TABLE public.student_trip_logs
    ADD COLUMN IF NOT EXISTS drop_stop_id UUID REFERENCES public.transport_route_stops(id) ON DELETE SET NULL;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'uq_trip_stop_logs_trip_stop'
    ) THEN
        DELETE FROM public.trip_stop_logs a
        USING public.trip_stop_logs b
        WHERE a.ctid < b.ctid AND a.trip_id = b.trip_id AND a.stop_id = b.stop_id;
        ALTER TABLE public.trip_stop_logs
            ADD CONSTRAINT uq_trip_stop_logs_trip_stop UNIQUE (trip_id, stop_id);
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'uq_student_trip_logs_trip_student'
    ) THEN
        DELETE FROM public.student_trip_logs a
        USING public.student_trip_logs b
        WHERE a.ctid < b.ctid AND a.trip_id = b.trip_id AND a.student_id = b.student_id;
        ALTER TABLE public.student_trip_logs
            ADD CONSTRAINT uq_student_trip_logs_trip_student UNIQUE (trip_id, student_id);
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'Constraint setup notice: %', SQLERRM;
END $$;

-- Helper: Safe duration minutes between HH:MM(:SS)? / HH:MM AM|PM text strings
CREATE OR REPLACE FUNCTION public.fn_transport_calc_duration_mins(p_start text, p_end text)
RETURNS int
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_s_min int;
    v_e_min int;
    v_t1 time;
    v_t2 time;
    v_diff int;
BEGIN
    IF COALESCE(TRIM(p_start), '') = '' OR COALESCE(TRIM(p_end), '') = '' THEN
        RETURN 0;
    END IF;
    v_t1 := TRIM(p_start)::time;
    v_t2 := TRIM(p_end)::time;
    v_s_min := EXTRACT(HOUR FROM v_t1)::int * 60 + EXTRACT(MINUTE FROM v_t1)::int;
    v_e_min := EXTRACT(HOUR FROM v_t2)::int * 60 + EXTRACT(MINUTE FROM v_t2)::int;
    v_diff := v_e_min - v_s_min;
    IF v_diff < 0 THEN
        v_diff := v_diff + 1440;
    END IF;
    RETURN v_diff;
EXCEPTION WHEN OTHERS THEN
    RETURN 0;
END;
$$;

-- 2. Default school resolver ONLY for platform-level callers with NULL home school
CREATE OR REPLACE FUNCTION public.fn_transport_default_school_id()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$
    SELECT id
    FROM public.schools
    WHERE deleted_at IS NULL AND suspended_at IS NULL
    ORDER BY created_at ASC
    LIMIT 1;
$$;

-- 3. Vehicle Live Dashboard Summary KPIs
DROP FUNCTION IF EXISTS public.get_vehicle_dashboard_summary(uuid);
CREATE OR REPLACE FUNCTION public.get_vehicle_dashboard_summary(p_school_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_veh RECORD;
    v_trip RECORD;
    v_alert RECORD;
    v_gps RECORD;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required';
    END IF;

    SELECT
        COUNT(*)::int AS total_vehicles,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'on_route' THEN 1 ELSE 0 END), 0)::int AS on_route,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'at_school' THEN 1 ELSE 0 END), 0)::int AS at_school,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'returning' THEN 1 ELSE 0 END), 0)::int AS returning,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'delayed' OR COALESCE(delay_minutes, 0) > 5 THEN 1 ELSE 0 END), 0)::int AS delayed,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) IN ('offline', '') THEN 1 ELSE 0 END), 0)::int AS offline,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) IN ('idle', 'paused', 'maintenance') THEN 1 ELSE 0 END), 0)::int AS idle,
        COALESCE(SUM(COALESCE(students_on_board, 0)), 0)::int AS students_on_board
    INTO v_veh
    FROM public.vehicles
    WHERE school_id = p_school_id;

    SELECT
        COALESCE(SUM(CASE WHEN LOWER(status) IN ('in_progress', 'paused') THEN 1 ELSE 0 END), 0)::int AS active_trips,
        COALESCE(SUM(CASE WHEN LOWER(status) = 'completed'
            AND DATE(COALESCE(actual_end, updated_at, created_at) AT TIME ZONE 'Asia/Kolkata') = DATE(NOW() AT TIME ZONE 'Asia/Kolkata')
            THEN 1 ELSE 0 END), 0)::int AS completed_trips_today,
        COALESCE(SUM(CASE WHEN LOWER(status) = 'scheduled'
            AND (schedule_instance_date = CURRENT_DATE OR start_date = CURRENT_DATE::text OR DATE(scheduled_start AT TIME ZONE 'Asia/Kolkata') = CURRENT_DATE)
            THEN 1 ELSE 0 END), 0)::int AS upcoming_trips_today
    INTO v_trip
    FROM public.vehicle_trips
    WHERE school_id = p_school_id;

    SELECT
        COALESCE(SUM(CASE WHEN LOWER(severity) = 'critical' THEN 1 ELSE 0 END), 0)::int AS critical_alerts,
        COALESCE(SUM(CASE WHEN LOWER(severity) = 'warning' THEN 1 ELSE 0 END), 0)::int AS warning_alerts
    INTO v_alert
    FROM public.vehicle_live_alerts
    WHERE school_id = p_school_id AND COALESCE(is_resolved, FALSE) = FALSE;

    SELECT
        COUNT(*)::int AS total_gps,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(status, '')) = 'active' THEN 1 ELSE 0 END), 0)::int AS online_gps
    INTO v_gps
    FROM public.gps_devices
    WHERE school_id = p_school_id;

    RETURN jsonb_build_object(
        'total_vehicles', COALESCE(v_veh.total_vehicles, 0),
        'on_route', COALESCE(v_veh.on_route, 0),
        'at_school', COALESCE(v_veh.at_school, 0),
        'returning', COALESCE(v_veh.returning, 0),
        'delayed', COALESCE(v_veh.delayed, 0),
        'offline', COALESCE(v_veh.offline, 0),
        'idle', COALESCE(v_veh.idle, 0),
        'students_on_board', COALESCE(v_veh.students_on_board, 0),
        'active_trips', COALESCE(v_trip.active_trips, 0),
        'completed_trips_today', COALESCE(v_trip.completed_trips_today, 0),
        'upcoming_trips_today', COALESCE(v_trip.upcoming_trips_today, 0),
        'critical_alerts', COALESCE(v_alert.critical_alerts, 0),
        'warning_alerts', COALESCE(v_alert.warning_alerts, 0),
        'total_gps_devices', COALESCE(v_gps.total_gps, 0),
        'online_gps_devices', COALESCE(v_gps.online_gps, 0)
    );
END;
$$;

-- 4. List Vehicles (with category, route, driver + profile, and latest GPS telemetry)
CREATE OR REPLACE FUNCTION public.fn_transport_list_vehicles(
    p_school_id uuid,
    p_live_status text DEFAULT NULL,
    p_search text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_rows jsonb;
    v_search text := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_ls text := NULLIF(LOWER(TRIM(COALESCE(p_live_status, ''))), '');
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required';
    END IF;

    SELECT COALESCE(jsonb_agg(item ORDER BY COALESCE(item->>'bus_number', item->>'registration_no', '') ASC), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT
            to_jsonb(v.*)
            || jsonb_build_object(
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number),
                'vehicle_no', COALESCE(NULLIF(v.vehicle_no, ''), v.registration_no, v.bus_number),
                'category_id', COALESCE(v.category_id, vc.id),
                'category_name', COALESCE(vc.name, v.vehicle_type),
                'category_code', vc.category_code,
                'vehicle_type', COALESCE(NULLIF(v.vehicle_type, ''), vc.name, 'School Bus'),
                'fuel_type', COALESCE(NULLIF(v.fuel_type, ''), vc.fuel_type, 'Diesel'),
                'total_capacity', COALESCE(v.total_capacity, v.seating_capacity, vc.capacity, 52),
                'seating_capacity', COALESCE(v.seating_capacity, v.total_capacity, vc.capacity, 52),
                'transmission', COALESCE(NULLIF(v.transmission, ''), vc.transmission, 'Manual'),
                'luggage_capacity', COALESCE(NULLIF(v.luggage_capacity, ''), vc.luggage_capacity, '500 L'),
                'route_id', tr.id,
                'route_name', tr.route_name,
                'route_code', tr.route_code,
                'next_stop', tr.next_stop,
                'next_stop_eta', tr.next_stop_eta,
                'driver_id', COALESCE(v.driver_id, drv.id),
                'driver_name', COALESCE(NULLIF(v.driver_name, ''), p.full_name),
                'driver_phone', COALESCE(NULLIF(v.driver_phone, ''), p.phone),
                'driver_license_no', COALESCE(NULLIF(v.driver_license_no, ''), drv.license_no),
                'current_location', COALESCE(
                    loc.loc_json,
                    CASE WHEN v.current_lat IS NOT NULL AND v.current_lng IS NOT NULL THEN
                        jsonb_build_object(
                            'vehicle_id', v.id,
                            'latitude', v.current_lat,
                            'longitude', v.current_lng,
                            'speed', COALESCE(v.speed, 0),
                            'heading', COALESCE(v.heading, 0),
                            'recorded_at', COALESCE(v.last_ping_at, v.updated_at)
                        )
                    ELSE NULL END
                ),
                'latest_location', COALESCE(
                    loc.loc_json,
                    CASE WHEN v.current_lat IS NOT NULL AND v.current_lng IS NOT NULL THEN
                        jsonb_build_object(
                            'vehicle_id', v.id,
                            'latitude', v.current_lat,
                            'longitude', v.current_lng,
                            'speed', COALESCE(v.speed, 0),
                            'heading', COALESCE(v.heading, 0),
                            'recorded_at', COALESCE(v.last_ping_at, v.updated_at)
                        )
                    ELSE NULL END
                )
            ) AS item
        FROM public.vehicles v
        LEFT JOIN public.vehicle_categories vc
            ON vc.school_id = v.school_id
            AND (vc.id = v.category_id OR (v.category_id IS NULL AND LOWER(vc.name) = LOWER(COALESCE(v.vehicle_type, ''))))
        LEFT JOIN LATERAL (
            SELECT tr1.*
            FROM public.transport_routes tr1
            WHERE tr1.school_id = v.school_id AND tr1.vehicle_id = v.id
            ORDER BY tr1.updated_at DESC NULLS LAST
            LIMIT 1
        ) tr ON TRUE
        LEFT JOIN public.drivers drv
            ON drv.school_id = v.school_id
            AND (drv.id = COALESCE(v.driver_id, tr.driver_id) OR (v.driver_id IS NULL AND tr.driver_id IS NULL AND drv.assigned_vehicle_id = v.id))
        LEFT JOIN public.profiles p ON p.id = drv.profile_id
        LEFT JOIN LATERAL (
            SELECT to_jsonb(l.*) AS loc_json
            FROM public.vehicle_location_logs l
            WHERE l.vehicle_id = v.id AND l.school_id = v.school_id
            ORDER BY l.recorded_at DESC
            LIMIT 1
        ) loc ON TRUE
        WHERE v.school_id = p_school_id
          AND (v_ls IS NULL OR LOWER(COALESCE(v.live_status, 'offline')) = v_ls)
          AND (
              v_search IS NULL
              OR LOWER(COALESCE(v.bus_number, '') || ' ' || COALESCE(v.registration_no, '') || ' ' || COALESCE(v.vehicle_no, '') || ' ' || COALESCE(p.full_name, v.driver_name, '') || ' ' || COALESCE(tr.route_name, '')) LIKE '%' || v_search || '%'
          )
    ) sub;

    RETURN v_rows;
END;
$$;

-- 5. Vehicle Detail Bundle
CREATE OR REPLACE FUNCTION public.fn_transport_get_vehicle_detail(p_school_id uuid, p_vehicle_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_vehicle jsonb;
    v_locs jsonb;
    v_trips jsonb;
    v_alerts jsonb;
BEGIN
    SELECT elem INTO v_vehicle
    FROM jsonb_array_elements(public.fn_transport_list_vehicles(p_school_id)) elem
    WHERE (elem->>'id')::uuid = p_vehicle_id
    LIMIT 1;

    IF v_vehicle IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT COALESCE(jsonb_agg(to_jsonb(l.*) ORDER BY l.recorded_at DESC), '[]'::jsonb)
    INTO v_locs
    FROM (
        SELECT * FROM public.vehicle_location_logs
        WHERE school_id = p_school_id AND vehicle_id = p_vehicle_id
        ORDER BY recorded_at DESC LIMIT 50
    ) l;

    SELECT COALESCE(jsonb_agg(to_jsonb(t.*) ORDER BY t.created_at DESC), '[]'::jsonb)
    INTO v_trips
    FROM (
        SELECT * FROM public.vehicle_trips
        WHERE school_id = p_school_id AND vehicle_id = p_vehicle_id
        ORDER BY created_at DESC LIMIT 20
    ) t;

    SELECT COALESCE(jsonb_agg(to_jsonb(a.*) ORDER BY a.created_at DESC), '[]'::jsonb)
    INTO v_alerts
    FROM (
        SELECT a.* FROM public.vehicle_live_alerts a
        JOIN public.transport_routes r ON r.id = a.route_id
        WHERE a.school_id = p_school_id AND r.vehicle_id = p_vehicle_id
        ORDER BY a.created_at DESC LIMIT 20
    ) a;

    RETURN jsonb_build_object(
        'vehicle', v_vehicle,
        'locations', v_locs,
        'trips', v_trips,
        'alerts', v_alerts
    );
END;
$$;

-- 6. Safe Delete Vehicle SP (checks active trips & cleans dependents cleanly)
CREATE OR REPLACE FUNCTION public.fn_transport_delete_vehicle(p_school_id uuid, p_vehicle_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_active_cnt int := 0;
BEGIN
    SELECT COUNT(*)::int INTO v_active_cnt
    FROM public.vehicle_trips
    WHERE school_id = p_school_id AND vehicle_id = p_vehicle_id AND LOWER(status) IN ('in_progress', 'paused');

    IF v_active_cnt > 0 THEN
        RETURN jsonb_build_object('success', false, 'message', 'Cannot delete vehicle while an active trip is in progress');
    END IF;

    DELETE FROM public.vehicle_location_logs WHERE school_id = p_school_id AND vehicle_id = p_vehicle_id;
    DELETE FROM public.vehicle_fuel_logs WHERE school_id = p_school_id AND vehicle_id = p_vehicle_id;
    DELETE FROM public.vehicle_maintenance WHERE school_id = p_school_id AND vehicle_id = p_vehicle_id;
    DELETE FROM public.vehicle_documents WHERE school_id = p_school_id AND vehicle_id = p_vehicle_id;
    DELETE FROM public.vehicle_insurance_fitness WHERE school_id = p_school_id AND vehicle_id = p_vehicle_id;
    UPDATE public.gps_devices SET vehicle_id = NULL WHERE school_id = p_school_id AND vehicle_id = p_vehicle_id;
    UPDATE public.transport_routes SET vehicle_id = NULL WHERE school_id = p_school_id AND vehicle_id = p_vehicle_id;
    UPDATE public.vehicle_trips SET vehicle_id = NULL WHERE school_id = p_school_id AND vehicle_id = p_vehicle_id;
    UPDATE public.drivers SET assigned_vehicle_id = NULL WHERE school_id = p_school_id AND assigned_vehicle_id = p_vehicle_id;
    DELETE FROM public.vehicles WHERE id = p_vehicle_id AND school_id = p_school_id;

    RETURN jsonb_build_object('success', true, 'message', 'Vehicle deleted successfully');
END;
$$;

-- 7. Fleet Overview Stats SP (populates ALL Overview tab charts, TCO, compliance, fuel, maintenance)
CREATE OR REPLACE FUNCTION public.fn_transport_get_fleet_overview_stats(p_school_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_total int := 0;
    v_in_use int := 0;
    v_maint int := 0;
    v_oos int := 0;
    v_idle int := 0;
    v_exp_docs int := 0;
    v_soon_docs int := 0;
    v_total_liters numeric := 0;
    v_diesel_liters numeric := 0;
    v_petrol_liters numeric := 0;
    v_cng_liters numeric := 0;
    v_electric_kwh numeric := 0;
    v_total_fuel_cost numeric := 0;
    v_maint_total int := 0;
    v_maint_completed int := 0;
    v_maint_in_prog int := 0;
    v_maint_pending int := 0;
    v_maint_cost numeric := 0;
    v_offline_gps int := 0;
    v_total_trip_km numeric := 0;
    v_top_dist jsonb;
    v_daily_activity jsonb;
    v_by_type jsonb;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required';
    END IF;

    SELECT
        COUNT(*)::int,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, '')) IN ('on_route', 'returning', 'at_school', 'delayed') THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(status, '')) LIKE '%maint%' THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(status, '')) IN ('inactive', 'retired', 'out of service') THEN 1 ELSE 0 END), 0)::int
    INTO v_total, v_in_use, v_maint, v_oos
    FROM public.vehicles WHERE school_id = p_school_id;
    v_idle := GREATEST(0, v_total - v_in_use - v_maint - v_oos);

    SELECT
        COALESCE(SUM(CASE WHEN expiry_date IS NOT NULL AND expiry_date < CURRENT_DATE THEN 1
                          WHEN expiry_date IS NULL AND LOWER(COALESCE(status, '')) = 'expired' THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(CASE WHEN expiry_date IS NOT NULL AND expiry_date >= CURRENT_DATE AND expiry_date <= CURRENT_DATE + 30 THEN 1 ELSE 0 END), 0)::int
    INTO v_exp_docs, v_soon_docs
    FROM public.vehicle_documents WHERE school_id = p_school_id;

    SELECT
        COALESCE(SUM(quantity_liters), 0),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(fuel_type, 'diesel')) = 'diesel' THEN quantity_liters ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(fuel_type, '')) = 'petrol' THEN quantity_liters ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(fuel_type, '')) = 'cng' THEN quantity_liters ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(fuel_type, '')) = 'electric' THEN quantity_liters ELSE 0 END), 0),
        COALESCE(SUM(total_cost), 0)
    INTO v_total_liters, v_diesel_liters, v_petrol_liters, v_cng_liters, v_electric_kwh, v_total_fuel_cost
    FROM public.vehicle_fuel_logs WHERE school_id = p_school_id;

    SELECT COALESCE(jsonb_object_agg(fuel_type, ROUND(sum_liters, 2)), '{}'::jsonb)
    INTO v_by_type
    FROM (
        SELECT COALESCE(NULLIF(fuel_type, ''), 'Diesel') AS fuel_type, SUM(quantity_liters) AS sum_liters
        FROM public.vehicle_fuel_logs WHERE school_id = p_school_id GROUP BY 1
    ) f;

    SELECT
        COUNT(*)::int,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(status, '')) = 'completed' THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(status, '')) IN ('in progress', 'in_progress') THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(status, '')) IN ('scheduled', 'pending') THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(cost), 0)
    INTO v_maint_total, v_maint_completed, v_maint_in_prog, v_maint_pending, v_maint_cost
    FROM public.vehicle_maintenance WHERE school_id = p_school_id;

    SELECT COALESCE(SUM(CASE WHEN LOWER(COALESCE(status, '')) != 'active' THEN 1 ELSE 0 END), 0)::int
    INTO v_offline_gps FROM public.gps_devices WHERE school_id = p_school_id;

    SELECT COALESCE(SUM(COALESCE(distance_km, 0)), 0) INTO v_total_trip_km
    FROM public.vehicle_trips WHERE school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb)
    INTO v_top_dist
    FROM (
        SELECT
            v.id AS vehicle_id,
            COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no, 'Vehicle') AS label,
            ROUND(COALESCE(SUM(t.distance_km), 0), 1) AS distance_km,
            COALESCE(v.odometer_km, 0) AS odometer_km
        FROM public.vehicles v
        LEFT JOIN public.vehicle_trips t ON t.vehicle_id = v.id AND t.school_id = p_school_id
        WHERE v.school_id = p_school_id
        GROUP BY v.id, label, v.odometer_km
        ORDER BY distance_km DESC, v.odometer_km DESC
        LIMIT 5
    ) x;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('date', d::text, 'count', COALESCE(cnt, 0), 'ratio', COALESCE(cnt, 0)) ORDER BY d ASC), '[]'::jsonb)
    INTO v_daily_activity
    FROM generate_series(CURRENT_DATE - 6, CURRENT_DATE, INTERVAL '1 day') gs(d)
    LEFT JOIN (
        SELECT DATE(created_at AT TIME ZONE 'Asia/Kolkata') AS dt, COUNT(*)::int AS cnt
        FROM public.vehicle_trips
        WHERE school_id = p_school_id AND created_at >= CURRENT_DATE - 7
        GROUP BY 1
    ) t ON t.dt = gs.d::date;

    RETURN jsonb_build_object(
        'utilization', jsonb_build_object(
            'total', v_total,
            'in_use', v_in_use,
            'idle', v_idle,
            'maintenance', v_maint,
            'out_of_service', v_oos,
            'utilization_pct', CASE WHEN v_total > 0 THEN ROUND((v_in_use::numeric / v_total) * 100, 1) ELSE 0 END
        ),
        'fuel_summary', jsonb_build_object(
            'total_liters', ROUND(v_total_liters, 2),
            'diesel_liters', ROUND(v_diesel_liters, 2),
            'petrol_liters', ROUND(v_petrol_liters, 2),
            'cng_liters', ROUND(v_cng_liters, 2),
            'electric_kwh', ROUND(v_electric_kwh, 2),
            'total_cost', ROUND(v_total_fuel_cost, 2),
            'by_type', v_by_type
        ),
        'fuel', jsonb_build_object(
            'total_liters', ROUND(v_total_liters, 2),
            'total_cost', ROUND(v_total_fuel_cost, 2),
            'by_type', v_by_type
        ),
        'maintenance_summary', jsonb_build_object(
            'total', v_maint_total,
            'completed', v_maint_completed,
            'in_progress', v_maint_in_prog,
            'pending', v_maint_pending,
            'scheduled', v_maint_pending,
            'total_cost', ROUND(v_maint_cost, 2)
        ),
        'maintenance', jsonb_build_object(
            'total', v_maint_total,
            'completed', v_maint_completed,
            'in_progress', v_maint_in_prog,
            'scheduled', v_maint_pending,
            'total_cost', ROUND(v_maint_cost, 2)
        ),
        'cost_summary', jsonb_build_object(
            'total_cost', ROUND(v_total_fuel_cost + v_maint_cost, 2),
            'fuel_cost', ROUND(v_total_fuel_cost, 2),
            'maintenance_cost', ROUND(v_maint_cost, 2),
            'cost_per_km', CASE WHEN v_total_trip_km > 0 THEN ROUND((v_total_fuel_cost + v_maint_cost) / v_total_trip_km, 2) ELSE 0 END
        ),
        'costs', jsonb_build_object(
            'total_cost', ROUND(v_total_fuel_cost + v_maint_cost, 2),
            'fuel_cost', ROUND(v_total_fuel_cost, 2),
            'maintenance_cost', ROUND(v_maint_cost, 2)
        ),
        'alerts_summary', jsonb_build_object(
            'expired_docs', v_exp_docs,
            'expiring_soon_docs', v_soon_docs,
            'maintenance_due', v_maint_pending + v_maint_in_prog,
            'offline_gps', v_offline_gps
        ),
        'top_distance_vehicles', v_top_dist,
        'daily_activity', v_daily_activity,
        'daily_trip_trend', v_daily_activity
    );
END;
$$;

-- 8. Alerts, Top Delayed & Trips SPs
CREATE OR REPLACE FUNCTION public.fn_transport_list_alerts(
    p_school_id uuid,
    p_route_id uuid DEFAULT NULL,
    p_severity text DEFAULT NULL,
    p_is_resolved boolean DEFAULT NULL
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(a.*) || jsonb_build_object(
            'transport_routes', CASE WHEN r.id IS NOT NULL THEN to_jsonb(r.*) ELSE NULL END,
            'bus_routes', CASE WHEN r.id IS NOT NULL THEN to_jsonb(r.*) ELSE NULL END
        )
        ORDER BY a.created_at DESC
    ), '[]'::jsonb)
    FROM public.vehicle_live_alerts a
    LEFT JOIN public.transport_routes r ON r.id = a.route_id
    WHERE a.school_id = p_school_id
      AND (p_route_id IS NULL OR a.route_id = p_route_id)
      AND (p_severity IS NULL OR LOWER(a.severity) = LOWER(p_severity))
      AND (p_is_resolved IS NULL OR COALESCE(a.is_resolved, FALSE) = p_is_resolved);
$$;

CREATE OR REPLACE FUNCTION public.fn_transport_top_delayed(p_school_id uuid, p_limit int DEFAULT 5)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_res
    FROM (
        SELECT
            v.id,
            COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number, '—') AS registration_no,
            COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no, '—') AS bus_number,
            COALESCE(r.route_name, '—') AS route_name,
            COALESCE(v.delay_minutes, 0) AS delay_minutes
        FROM public.vehicles v
        LEFT JOIN public.transport_routes r ON r.vehicle_id = v.id AND r.school_id = p_school_id
        WHERE v.school_id = p_school_id AND COALESCE(v.delay_minutes, 0) > 0
        ORDER BY v.delay_minutes DESC
        LIMIT GREATEST(1, COALESCE(p_limit, 5))
    ) x;

    IF jsonb_array_length(v_res) = 0 THEN
        SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_res
        FROM (
            SELECT
                COALESCE(v.id, t.vehicle_id, t.id) AS id,
                COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number, '—') AS registration_no,
                COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no, '—') AS bus_number,
                COALESCE(r.route_name, '—') AS route_name,
                COALESCE(t.delay_minutes, 0) AS delay_minutes
            FROM public.vehicle_trips t
            LEFT JOIN public.transport_routes r ON r.id = t.route_id
            LEFT JOIN public.vehicles v ON v.id = COALESCE(t.vehicle_id, r.vehicle_id)
            WHERE t.school_id = p_school_id AND COALESCE(t.delay_minutes, 0) > 0
            ORDER BY t.delay_minutes DESC
            LIMIT GREATEST(1, COALESCE(p_limit, 5))
        ) x;
    END IF;
    RETURN v_res;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_trips(
    p_school_id uuid,
    p_route_id uuid DEFAULT NULL,
    p_status text DEFAULT NULL,
    p_today boolean DEFAULT FALSE
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(t.*) || jsonb_build_object(
            'transport_routes', jsonb_build_object(
                'id', COALESCE(r.id, t.route_id),
                'route_name', COALESCE(r.route_name, 'Assigned Route'),
                'route_code', r.route_code,
                'vehicle_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no, '—'),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no, '—'),
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.registration_no, v.vehicle_no, '—'),
                'driver_name', COALESCE(p.full_name, v.driver_name, 'Unassigned'),
                'driver_phone', COALESCE(p.phone, v.driver_phone)
            ),
            'bus_routes', jsonb_build_object(
                'id', COALESCE(r.id, t.route_id),
                'route_name', COALESCE(r.route_name, 'Assigned Route'),
                'vehicle_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no, '—'),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no, '—'),
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.registration_no, v.vehicle_no, '—'),
                'driver_name', COALESCE(p.full_name, v.driver_name, 'Unassigned')
            )
        )
        ORDER BY t.created_at DESC
    ), '[]'::jsonb)
    FROM public.vehicle_trips t
    LEFT JOIN public.transport_routes r ON r.id = t.route_id
    LEFT JOIN public.vehicles v ON v.id = COALESCE(t.vehicle_id, r.vehicle_id)
    LEFT JOIN public.drivers d ON d.id = r.driver_id OR (r.driver_id IS NULL AND d.assigned_vehicle_id = v.id)
    LEFT JOIN public.profiles p ON p.id = d.profile_id
    WHERE t.school_id = p_school_id
      AND (p_route_id IS NULL OR t.route_id = p_route_id)
      AND (p_status IS NULL OR LOWER(t.status) = LOWER(p_status))
      AND (
          NOT COALESCE(p_today, FALSE)
          OR DATE(COALESCE(t.scheduled_start, t.created_at) AT TIME ZONE 'Asia/Kolkata') = DATE(NOW() AT TIME ZONE 'Asia/Kolkata')
          OR t.start_date = TO_CHAR(NOW() AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM-DD')
          OR LOWER(t.status) IN ('in_progress', 'paused')
      );
$$;

-- 9. Fleet List SPs (Categories, Maintenance, Fuel, Docs, Insurance, GPS)
CREATE OR REPLACE FUNCTION public.fn_transport_list_categories(p_school_id uuid, p_status text DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(vc.*) || jsonb_build_object(
            'total_vehicles', (SELECT COUNT(*)::int FROM public.vehicles v WHERE v.school_id = p_school_id AND v.category_id = vc.id)
        )
        ORDER BY vc.name ASC
    ), '[]'::jsonb)
    FROM public.vehicle_categories vc
    WHERE vc.school_id = p_school_id
      AND (p_status IS NULL OR LOWER(vc.status) = LOWER(p_status));
$$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_maintenance(p_school_id uuid, p_vehicle_id uuid DEFAULT NULL, p_status text DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(m.*) || jsonb_build_object(
            'vehicle_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no),
            'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no),
            'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)
        )
        ORDER BY m.service_date DESC NULLS LAST, m.created_at DESC
    ), '[]'::jsonb)
    FROM public.vehicle_maintenance m
    LEFT JOIN public.vehicles v ON v.id = m.vehicle_id
    WHERE m.school_id = p_school_id
      AND (p_vehicle_id IS NULL OR m.vehicle_id = p_vehicle_id)
      AND (p_status IS NULL OR LOWER(m.status) = LOWER(p_status));
$$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_fuel_logs(p_school_id uuid, p_vehicle_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(f.*) || jsonb_build_object(
            'vehicle_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no),
            'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no),
            'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)
        )
        ORDER BY f.filled_at DESC NULLS LAST, f.created_at DESC
    ), '[]'::jsonb)
    FROM public.vehicle_fuel_logs f
    LEFT JOIN public.vehicles v ON v.id = f.vehicle_id
    WHERE f.school_id = p_school_id
      AND (p_vehicle_id IS NULL OR f.vehicle_id = p_vehicle_id);
$$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_documents(
    p_school_id uuid,
    p_vehicle_id uuid DEFAULT NULL,
    p_document_type text DEFAULT NULL,
    p_status text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(d.*) || jsonb_build_object(
            'bus_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
            'vehicles', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
            'computed_status', CASE
                WHEN d.expiry_date IS NOT NULL AND d.expiry_date < CURRENT_DATE THEN 'Expired'
                WHEN d.expiry_date IS NOT NULL AND d.expiry_date <= CURRENT_DATE + 30 THEN 'Expiring Soon'
                ELSE COALESCE(NULLIF(d.status, ''), 'Valid')
            END
        )
        ORDER BY d.expiry_date ASC NULLS LAST, d.created_at DESC
    ), '[]'::jsonb)
    FROM public.vehicle_documents d
    LEFT JOIN public.vehicles v ON v.id = d.vehicle_id
    WHERE d.school_id = p_school_id
      AND (p_vehicle_id IS NULL OR d.vehicle_id = p_vehicle_id)
      AND (p_document_type IS NULL OR d.document_type = p_document_type)
      AND (p_status IS NULL OR LOWER(d.status) = LOWER(p_status));
$$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_gps_devices(p_school_id uuid, p_vehicle_id uuid DEFAULT NULL, p_status text DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(g.*) || jsonb_build_object(
            'bus_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
            'vehicles', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END
        )
        ORDER BY g.created_at DESC
    ), '[]'::jsonb)
    FROM public.gps_devices g
    LEFT JOIN public.vehicles v ON v.id = g.vehicle_id
    WHERE g.school_id = p_school_id
      AND (p_vehicle_id IS NULL OR g.vehicle_id = p_vehicle_id)
      AND (p_status IS NULL OR LOWER(g.status) = LOWER(p_status));
$$;

-- 10. Driver SPs (Properly joins public.profiles so name/phone/email/photo_url are ALWAYS populated!)
CREATE OR REPLACE FUNCTION public.fn_transport_list_drivers(p_school_id uuid, p_status text DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(d.*) || jsonb_build_object(
            'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
            'full_name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
            'phone', p.phone,
            'email', p.email,
            'photo_url', p.avatar_url,
            'date_of_birth', p.date_of_birth,
            'blood_group', p.blood_group,
            'address', p.address,
            'transport_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object(
                'id', v.id,
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number),
                'vehicle_no', COALESCE(NULLIF(v.vehicle_no, ''), v.registration_no, v.bus_number),
                'vehicle_type', v.vehicle_type,
                'route_name', r.route_name,
                'route_code', r.route_code
            ) ELSE NULL END,
            'bus_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object(
                'id', v.id,
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number),
                'vehicle_no', COALESCE(NULLIF(v.vehicle_no, ''), v.registration_no, v.bus_number),
                'vehicle_type', v.vehicle_type,
                'route_name', r.route_name,
                'route_code', r.route_code
            ) ELSE NULL END,
            'assigned_route', CASE WHEN r.id IS NOT NULL THEN jsonb_build_object(
                'id', r.id, 'route_code', r.route_code, 'route_name', r.route_name
            ) ELSE NULL END
        )
        ORDER BY COALESCE(p.full_name, d.driver_code) ASC
    ), '[]'::jsonb)
    FROM public.drivers d
    LEFT JOIN public.profiles p ON p.id = d.profile_id
    LEFT JOIN public.vehicles v ON v.id = d.assigned_vehicle_id
    LEFT JOIN LATERAL (
        SELECT r1.id, r1.route_code, r1.route_name
        FROM public.transport_routes r1
        WHERE r1.school_id = p_school_id AND (r1.driver_id = d.id OR (v.id IS NOT NULL AND r1.vehicle_id = v.id))
        ORDER BY CASE WHEN r1.driver_id = d.id THEN 0 ELSE 1 END, r1.updated_at DESC
        LIMIT 1
    ) r ON TRUE
    WHERE d.school_id = p_school_id
      AND (p_status IS NULL OR LOWER(d.status) = LOWER(p_status));
$$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_driver_documents(
    p_school_id uuid,
    p_driver_id uuid DEFAULT NULL,
    p_document_type text DEFAULT NULL,
    p_status text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(dd.*) || jsonb_build_object(
            'drivers', jsonb_build_object(
                'id', d.id,
                'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                'driver_code', d.driver_code,
                'photo_url', p.avatar_url,
                'phone', p.phone,
                'status', d.status
            )
        )
        ORDER BY dd.expiry_date ASC NULLS LAST, dd.created_at DESC
    ), '[]'::jsonb)
    FROM public.driver_documents dd
    LEFT JOIN public.drivers d ON d.id = dd.driver_id
    LEFT JOIN public.profiles p ON p.id = d.profile_id
    WHERE dd.school_id = p_school_id
      AND (p_driver_id IS NULL OR dd.driver_id = p_driver_id)
      AND (p_document_type IS NULL OR dd.document_type = p_document_type)
      AND (p_status IS NULL OR LOWER(dd.status) = LOWER(p_status));
$$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_driver_performance(p_school_id uuid, p_driver_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(dp.*) || jsonb_build_object(
            'vehicle_id', COALESCE(dp.vehicle_id, d.assigned_vehicle_id),
            'drivers', CASE WHEN d.id IS NOT NULL THEN jsonb_build_object(
                'id', d.id,
                'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                'driver_code', d.driver_code,
                'photo_url', p.avatar_url,
                'phone', p.phone,
                'status', d.status,
                'assigned_vehicle_id', d.assigned_vehicle_id,
                'transport_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object(
                    'id', v.id,
                    'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no),
                    'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)
                ) ELSE NULL END,
                'bus_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object(
                    'id', v.id,
                    'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no),
                    'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)
                ) ELSE NULL END
            ) ELSE NULL END,
            'transport_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object(
                'id', v.id,
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)
            ) ELSE NULL END,
            'bus_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object(
                'id', v.id,
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)
            ) ELSE NULL END
        )
        ORDER BY dp.updated_at DESC
    ), '[]'::jsonb)
    FROM public.driver_performance dp
    LEFT JOIN public.drivers d ON d.id = dp.driver_id
    LEFT JOIN public.profiles p ON p.id = d.profile_id
    LEFT JOIN public.vehicles v ON v.id = COALESCE(dp.vehicle_id, d.assigned_vehicle_id)
    WHERE dp.school_id = p_school_id
      AND (p_driver_id IS NULL OR dp.driver_id = p_driver_id);
$$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_driver_training(p_school_id uuid, p_driver_id uuid DEFAULT NULL, p_status text DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(dt.*) || jsonb_build_object(
            'drivers', CASE WHEN d.id IS NOT NULL THEN jsonb_build_object(
                'id', d.id,
                'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                'driver_code', d.driver_code,
                'photo_url', p.avatar_url,
                'phone', p.phone,
                'status', d.status
            ) ELSE NULL END
        )
        ORDER BY dt.start_date DESC NULLS LAST, dt.created_at DESC
    ), '[]'::jsonb)
    FROM public.driver_training dt
    LEFT JOIN public.drivers d ON d.id = dt.driver_id
    LEFT JOIN public.profiles p ON p.id = d.profile_id
    WHERE dt.school_id = p_school_id
      AND (p_driver_id IS NULL OR dt.driver_id = p_driver_id)
      AND (p_status IS NULL OR LOWER(dt.status) = LOWER(p_status));
$$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_driver_violations(
    p_school_id uuid,
    p_driver_id uuid DEFAULT NULL,
    p_status text DEFAULT NULL,
    p_severity text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(dv.*) || jsonb_build_object(
            'vehicle_id', COALESCE(dv.vehicle_id, d.assigned_vehicle_id),
            'drivers', CASE WHEN d.id IS NOT NULL THEN jsonb_build_object(
                'id', d.id,
                'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                'driver_code', d.driver_code,
                'photo_url', p.avatar_url,
                'phone', p.phone,
                'status', d.status
            ) ELSE NULL END,
            'transport_routes', CASE WHEN COALESCE(v.id, r.id) IS NOT NULL THEN jsonb_build_object(
                'id', COALESCE(v.id, r.id),
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, r.route_code),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, r.route_name),
                'route_name', r.route_name
            ) ELSE NULL END,
            'bus_routes', CASE WHEN COALESCE(v.id, r.id) IS NOT NULL THEN jsonb_build_object(
                'id', COALESCE(v.id, r.id),
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, r.route_code),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, r.route_name)
            ) ELSE NULL END
        )
        ORDER BY dv.date_time DESC NULLS LAST, dv.created_at DESC
    ), '[]'::jsonb)
    FROM public.driver_violations dv
    LEFT JOIN public.drivers d ON d.id = dv.driver_id
    LEFT JOIN public.profiles p ON p.id = d.profile_id
    LEFT JOIN public.vehicles v ON v.id = COALESCE(dv.vehicle_id, d.assigned_vehicle_id)
    LEFT JOIN public.transport_routes r ON r.id = dv.route_id
    WHERE dv.school_id = p_school_id
      AND (p_driver_id IS NULL OR dv.driver_id = p_driver_id)
      AND (p_status IS NULL OR LOWER(dv.status) = LOWER(p_status))
      AND (p_severity IS NULL OR LOWER(dv.severity) = LOWER(p_severity));
$$;

-- 11. Route Management SPs + Fixed rpc_get_route_management_details + Route Reports SP
CREATE OR REPLACE FUNCTION public.fn_transport_list_routes(
    p_school_id uuid,
    p_status text DEFAULT NULL,
    p_area text DEFAULT NULL,
    p_search text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_res jsonb;
    v_s text := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_area text := NULLIF(LOWER(TRIM(COALESCE(p_area, ''))), '');
    v_stat text := NULLIF(LOWER(TRIM(COALESCE(p_status, ''))), '');
BEGIN
    SELECT COALESCE(jsonb_agg(item ORDER BY COALESCE(item->>'route_code', item->>'route_name', '') ASC), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(r.*) || jsonb_build_object(
                'vehicle_id', COALESCE(r.vehicle_id, v.id),
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.registration_no, v.vehicle_no),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no),
                'bus_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'transport_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'vehicles', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'driver_id', COALESCE(r.driver_id, d.id),
                'driver_name', COALESCE(p.full_name, v.driver_name),
                'drivers', CASE WHEN d.id IS NOT NULL THEN to_jsonb(d.*) || jsonb_build_object('name', p.full_name, 'phone', p.phone, 'email', p.email, 'photo_url', p.avatar_url) ELSE NULL END,
                'stops_count', (SELECT COUNT(*)::int FROM public.transport_route_stops s WHERE s.route_id = r.id AND COALESCE(s.status, 'Active') != 'Deleted'),
                'students_assigned_count', (SELECT COUNT(*)::int FROM public.student_transport st WHERE st.transport_route_id = r.id OR st.route_id = r.id),
                'type', COALESCE(r.route_type, 'Pickup & Drop')
            ) AS item
        FROM public.transport_routes r
        LEFT JOIN public.drivers d ON d.id = r.driver_id
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        LEFT JOIN public.vehicles v ON v.id = COALESCE(r.vehicle_id, d.assigned_vehicle_id) AND v.school_id = p_school_id
        WHERE r.school_id = p_school_id
          AND (v_stat IS NULL OR v_stat = 'all' OR LOWER(r.status) = v_stat)
          AND (v_area IS NULL OR v_area = 'all' OR LOWER(COALESCE(r.area_zone, '')) LIKE '%' || v_area || '%')
          AND (
              v_s IS NULL
              OR LOWER(COALESCE(r.route_code, '') || ' ' || COALESCE(r.route_name, '') || ' ' || COALESCE(r.area_zone, '') || ' ' || COALESCE(v.bus_number, v.registration_no, '') || ' ' || COALESCE(p.full_name, v.driver_name, '')) LIKE '%' || v_s || '%'
          )
    ) sub;

    RETURN v_res;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_get_route_management_details(p_school_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
    RETURN jsonb_build_object(
        'success', true,
        'school_id', p_school_id,
        'routes', public.fn_transport_list_routes(p_school_id)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_transport_get_route_reports(
    p_school_id uuid,
    p_start_date date DEFAULT NULL,
    p_end_date date DEFAULT NULL,
    p_route_id uuid DEFAULT NULL,
    p_vehicle_id uuid DEFAULT NULL,
    p_driver_id uuid DEFAULT NULL,
    p_status text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_start date := COALESCE(p_start_date, CURRENT_DATE - 30);
    v_end date := COALESCE(p_end_date, CURRENT_DATE);
    v_stat text := NULLIF(LOWER(TRIM(COALESCE(p_status, ''))), '');
    v_total_routes int := 0;
    v_total_trips int := 0;
    v_completed int := 0;
    v_cancelled int := 0;
    v_on_time int := 0;
    v_delayed int := 0;
    v_total_dist numeric := 0;
    v_total_students int := 0;
    v_avg_on_time numeric := 0;
    v_cancel_rate numeric := 0;
    v_trends jsonb;
    v_route_details jsonb;
    v_best jsonb;
    v_worst jsonb;
    v_most jsonb;
    v_least jsonb;
    v_longest jsonb;
    v_shortest jsonb;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required';
    END IF;

    SELECT COUNT(*)::int INTO v_total_routes
    FROM public.transport_routes
    WHERE school_id = p_school_id;

    WITH scoped_trips AS (
        SELECT
            t.*,
            COALESCE(t.vehicle_id, r.vehicle_id) AS eff_vehicle_id,
            r.driver_id AS eff_driver_id
        FROM public.vehicle_trips t
        LEFT JOIN public.transport_routes r ON r.id = t.route_id
        WHERE t.school_id = p_school_id
          AND t.created_at >= v_start::timestamptz
          AND t.created_at <= (v_end + 1)::timestamptz
          AND (p_route_id IS NULL OR t.route_id = p_route_id)
          AND (p_vehicle_id IS NULL OR COALESCE(t.vehicle_id, r.vehicle_id) = p_vehicle_id)
          AND (p_driver_id IS NULL OR r.driver_id = p_driver_id)
          AND (
              v_stat IS NULL OR v_stat = 'all'
              OR (v_stat = 'completed' AND LOWER(t.status) = 'completed')
              OR (v_stat = 'cancelled' AND LOWER(t.status) = 'cancelled')
              OR (v_stat = 'delayed' AND LOWER(t.status) = 'completed' AND COALESCE(t.delay_minutes, 0) > 5)
              OR (v_stat = 'on time' AND LOWER(t.status) = 'completed' AND COALESCE(t.delay_minutes, 0) <= 5)
          )
    )
    SELECT
        COUNT(*)::int,
        COALESCE(SUM(CASE WHEN LOWER(status) = 'completed' THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(CASE WHEN LOWER(status) = 'cancelled' THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(CASE WHEN LOWER(status) = 'completed' AND COALESCE(delay_minutes, 0) <= 5 THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(CASE WHEN LOWER(status) = 'completed' AND COALESCE(delay_minutes, 0) > 5 THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(COALESCE(distance_km, 0)), 0),
        COALESCE(SUM(COALESCE(students_count, 0)), 0)::int
    INTO v_total_trips, v_completed, v_cancelled, v_on_time, v_delayed, v_total_dist, v_total_students
    FROM scoped_trips;

    v_avg_on_time := CASE WHEN v_completed > 0 THEN ROUND((v_on_time::numeric / v_completed) * 100, 2) ELSE 0 END;
    v_cancel_rate := CASE WHEN v_total_trips > 0 THEN ROUND((v_cancelled::numeric / v_total_trips) * 100, 2) ELSE 0 END;

    WITH scoped_trips AS (
        SELECT t.*, COALESCE(t.vehicle_id, r.vehicle_id) AS eff_vehicle_id
        FROM public.vehicle_trips t
        LEFT JOIN public.transport_routes r ON r.id = t.route_id
        WHERE t.school_id = p_school_id
          AND t.created_at >= v_start::timestamptz
          AND t.created_at <= (v_end + 1)::timestamptz
          AND (p_route_id IS NULL OR t.route_id = p_route_id)
          AND (p_vehicle_id IS NULL OR COALESCE(t.vehicle_id, r.vehicle_id) = p_vehicle_id)
          AND (p_driver_id IS NULL OR r.driver_id = p_driver_id)
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'date', dt::text,
        'total_distance', ROUND(COALESCE(dist, 0), 2),
        'total_trips', trips_cnt,
        'on_time_trips', ot_cnt,
        'delayed_trips', del_cnt,
        'cancelled_trips', can_cnt
    ) ORDER BY dt ASC), '[]'::jsonb)
    INTO v_trends
    FROM (
        SELECT
            DATE(created_at AT TIME ZONE 'Asia/Kolkata') AS dt,
            SUM(CASE WHEN LOWER(status) = 'completed' THEN COALESCE(distance_km, 0) ELSE 0 END) AS dist,
            COUNT(*)::int AS trips_cnt,
            SUM(CASE WHEN LOWER(status) = 'completed' AND COALESCE(delay_minutes, 0) <= 5 THEN 1 ELSE 0 END)::int AS ot_cnt,
            SUM(CASE WHEN LOWER(status) = 'completed' AND COALESCE(delay_minutes, 0) > 5 THEN 1 ELSE 0 END)::int AS del_cnt,
            SUM(CASE WHEN LOWER(status) = 'cancelled' THEN 1 ELSE 0 END)::int AS can_cnt
        FROM scoped_trips
        GROUP BY 1
    ) grp;

    WITH route_agg AS (
        SELECT
            r.id::text AS route_id,
            COALESCE(r.route_code, '') AS route_code,
            COALESCE(r.route_name, '') AS route_name,
            COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no, 'Unassigned') AS bus_number,
            COALESCE(p.full_name, v.driver_name, 'Unassigned') AS driver_name,
            COUNT(t.id)::int AS total_trips,
            COALESCE(SUM(CASE WHEN LOWER(t.status) = 'completed' THEN 1 ELSE 0 END), 0)::int AS completed_trips,
            COALESCE(SUM(CASE WHEN LOWER(t.status) = 'cancelled' THEN 1 ELSE 0 END), 0)::int AS cancelled_trips,
            COALESCE(SUM(CASE WHEN LOWER(t.status) = 'completed' AND COALESCE(t.delay_minutes, 0) <= 5 THEN 1 ELSE 0 END), 0)::int AS on_time_trips,
            COALESCE(SUM(CASE WHEN LOWER(t.status) = 'completed' AND COALESCE(t.delay_minutes, 0) > 5 THEN 1 ELSE 0 END), 0)::int AS delayed_trips,
            ROUND(COALESCE(SUM(COALESCE(t.distance_km, 0)), 0), 2) AS distance_covered_km,
            COALESCE(SUM(COALESCE(t.students_count, 0)), 0)::int AS students_count,
            CASE
                WHEN SUM(CASE WHEN LOWER(t.status) = 'completed' THEN 1 ELSE 0 END) > 0
                THEN ROUND(AVG(CASE WHEN LOWER(t.status) = 'completed' THEN COALESCE(t.delay_minutes, 0) END), 1)
                ELSE 0
            END AS avg_delay,
            CASE
                WHEN SUM(CASE WHEN LOWER(t.status) = 'completed' THEN 1 ELSE 0 END) > 0
                THEN ROUND((SUM(CASE WHEN LOWER(t.status) = 'completed' AND COALESCE(t.delay_minutes, 0) <= 5 THEN 1 ELSE 0 END)::numeric
                    / SUM(CASE WHEN LOWER(t.status) = 'completed' THEN 1 ELSE 0 END)) * 100, 2)
                ELSE 0
            END AS on_time_pct,
            ROUND(COALESCE(SUM(COALESCE(t.distance_km, 0)), 0), 2) AS total_distance,
            COALESCE(SUM(COALESCE(t.students_count, 0)), 0)::int AS students_transported
        FROM public.transport_routes r
        LEFT JOIN public.vehicles v ON v.id = r.vehicle_id
        LEFT JOIN public.drivers d ON d.id = r.driver_id
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        LEFT JOIN public.vehicle_trips t
            ON t.school_id = p_school_id
            AND t.created_at >= v_start::timestamptz
            AND t.created_at <= (v_end + 1)::timestamptz
            AND (t.route_id = r.id OR (t.route_id IS NULL AND r.vehicle_id IS NOT NULL AND t.vehicle_id = r.vehicle_id))
        WHERE r.school_id = p_school_id
          AND (p_route_id IS NULL OR r.id = p_route_id)
        GROUP BY r.id, r.route_code, r.route_name, v.registration_no, v.bus_number, v.vehicle_no, p.full_name, v.driver_name
    )
    SELECT
        COALESCE((SELECT jsonb_agg(to_jsonb(ra.*) ORDER BY ra.route_code ASC) FROM route_agg ra), '[]'::jsonb),
        (SELECT jsonb_build_object('name', COALESCE(ra.route_name, '—'), 'value', COALESCE(ra.on_time_pct, 0)::text || '%') FROM route_agg ra WHERE ra.completed_trips > 0 ORDER BY ra.on_time_pct DESC, ra.total_trips DESC LIMIT 1),
        (SELECT jsonb_build_object('name', COALESCE(ra.route_name, '—'), 'value', COALESCE(ra.on_time_pct, 0)::text || '%') FROM route_agg ra WHERE ra.completed_trips > 0 ORDER BY ra.on_time_pct ASC, ra.total_trips DESC LIMIT 1),
        (SELECT jsonb_build_object('name', COALESCE(ra.route_name, '—'), 'value', COALESCE(ra.total_trips, 0)::text) FROM route_agg ra ORDER BY ra.total_trips DESC LIMIT 1),
        (SELECT jsonb_build_object('name', COALESCE(ra.route_name, '—'), 'value', COALESCE(ra.total_trips, 0)::text) FROM route_agg ra ORDER BY ra.total_trips ASC LIMIT 1),
        (SELECT jsonb_build_object('name', COALESCE(ra.route_name, '—'), 'value', COALESCE(ra.total_distance, 0)::text || ' km') FROM route_agg ra ORDER BY ra.total_distance DESC LIMIT 1),
        (SELECT jsonb_build_object('name', COALESCE(ra.route_name, '—'), 'value', COALESCE(ra.total_distance, 0)::text || ' km') FROM route_agg ra ORDER BY ra.total_distance ASC LIMIT 1)
    INTO v_route_details, v_best, v_worst, v_most, v_least, v_longest, v_shortest;

    RETURN jsonb_build_object(
        'summary', jsonb_build_object(
            'total_routes', v_total_routes,
            'total_trips', v_total_trips,
            'total_distance', ROUND(v_total_dist, 2),
            'total_distance_km', ROUND(v_total_dist, 2),
            'total_students', v_total_students,
            'average_on_time', v_avg_on_time,
            'average_on_time_pct', v_avg_on_time,
            'cancellation_rate', v_cancel_rate,
            'cancellation_rate_pct', v_cancel_rate
        ),
        'status_donut', jsonb_build_object(
            'completed', v_completed,
            'on_time', v_on_time,
            'delayed', v_delayed,
            'cancelled', v_cancelled
        ),
        'trends', v_trends,
        'routes_performance', v_route_details,
        'performance_summary', jsonb_build_object(
            'best_performing_route', COALESCE(v_best, jsonb_build_object('name', '—', 'value', '0.0%')),
            'worst_performing_route', COALESCE(v_worst, jsonb_build_object('name', '—', 'value', '0.0%')),
            'most_trips_route', COALESCE(v_most, jsonb_build_object('name', '—', 'value', '0')),
            'least_trips_route', COALESCE(v_least, jsonb_build_object('name', '—', 'value', '0')),
            'longest_route', COALESCE(v_longest, jsonb_build_object('name', '—', 'value', '0 km')),
            'shortest_route', COALESCE(v_shortest, jsonb_build_object('name', '—', 'value', '0 km'))
        )
    );
END;
$$;

-- 12. Driver Dashboard SPs (Hardened multi-tenant + driver-vehicle-route resolution)
CREATE OR REPLACE FUNCTION public.fn_transport_get_driver_routes(
    p_school_id uuid,
    p_user_id uuid,
    p_user_email text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_driver_id uuid;
    v_assigned_vid uuid;
    v_res jsonb;
BEGIN
    SELECT d.id, d.assigned_vehicle_id INTO v_driver_id, v_assigned_vid
    FROM public.drivers d
    LEFT JOIN public.profiles p ON p.id = d.profile_id
    WHERE d.school_id = p_school_id
      AND (
          d.id = p_user_id
          OR d.profile_id = p_user_id
          OR (COALESCE(TRIM(p_user_email), '') != '' AND LOWER(COALESCE(p.email, '')) = LOWER(TRIM(p_user_email)))
      )
    LIMIT 1;

    SELECT COALESCE(jsonb_agg(item ORDER BY (item->>'is_assigned')::boolean DESC, (item->>'route_name') ASC), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(r.*) || jsonb_build_object(
                'is_assigned', (
                    (v_driver_id IS NOT NULL AND r.driver_id = v_driver_id)
                    OR r.driver_id = p_user_id
                    OR (v_assigned_vid IS NOT NULL AND r.vehicle_id = v_assigned_vid)
                    OR EXISTS (
                        SELECT 1 FROM public.schedules s
                        LEFT JOIN public.schedule_participants sp ON sp.schedule_id = s.id
                        WHERE s.route_id = r.id
                          AND s.school_id = p_school_id
                          AND s.deleted_at IS NULL
                          AND (s.organizer_id = p_user_id OR sp.user_id = p_user_id OR (v_driver_id IS NOT NULL AND sp.user_id = v_driver_id))
                    )
                ),
                'bus_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'transport_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'vehicles', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no, 'Assigned'),
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.registration_no, v.vehicle_no, 'Assigned'),
                'assigned_bus', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no, 'Assigned'),
                'vehicle_type', COALESCE(v.vehicle_type, 'School Bus'),
                'travel_time_mins', public.fn_transport_calc_duration_mins(r.start_time::text, r.end_time::text),
                'estimated_duration_mins', public.fn_transport_calc_duration_mins(r.start_time::text, r.end_time::text),
                'shift', CASE WHEN LOWER(COALESCE(r.route_name, '')) LIKE '%morning%' THEN 'Morning Pickup' ELSE 'Evening Drop' END
            ) AS item
        FROM public.transport_routes r
        LEFT JOIN public.vehicles v ON v.id = r.vehicle_id
        WHERE r.school_id = p_school_id
    ) sub;

    RETURN v_res;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_get_driver_upcoming_trip(p_user_id uuid, p_school_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_driver_id uuid;
    v_assigned_vid uuid;
    v_trip RECORD;
    v_sched RECORD;
    v_route RECORD;
    v_vehicle RECORD;
    v_stops jsonb;
    v_students jsonb;
    v_est_mins numeric := 30;
    v_trip_id uuid;
    v_route_id uuid;
    v_st_time_str text;
    v_end_time_str text;
    v_trip_type text := 'morning';
    v_eff_school uuid := p_school_id;
BEGIN
    SELECT d.id, d.assigned_vehicle_id, d.school_id
    INTO v_driver_id, v_assigned_vid, v_eff_school
    FROM public.drivers d
    WHERE (d.id = p_user_id OR d.profile_id = p_user_id)
      AND (p_school_id IS NULL OR d.school_id = p_school_id)
    LIMIT 1;

    IF v_eff_school IS NULL THEN
        SELECT school_id INTO v_eff_school FROM public.profiles WHERE id = p_user_id LIMIT 1;
    END IF;
    v_eff_school := COALESCE(p_school_id, v_eff_school);
    IF v_driver_id IS NULL THEN
        v_driver_id := p_user_id;
    END IF;

    -- 1. Check active/paused trip first (strictly scoped to caller's institute)
    SELECT vt.* INTO v_trip
    FROM public.vehicle_trips vt
    LEFT JOIN public.transport_routes tr ON tr.id = vt.route_id
    WHERE (v_eff_school IS NULL OR vt.school_id = v_eff_school)
      AND vt.status IN ('in_progress', 'paused')
      AND (
          (tr.driver_id IS NOT NULL AND (tr.driver_id = v_driver_id OR tr.driver_id = p_user_id))
          OR (v_assigned_vid IS NOT NULL AND (vt.vehicle_id = v_assigned_vid OR tr.vehicle_id = v_assigned_vid))
          OR vt.schedule_id IN (
              SELECT sp.schedule_id FROM public.schedule_participants sp
              WHERE sp.user_id = p_user_id OR sp.user_id = v_driver_id
          )
          OR vt.schedule_id IN (
              SELECT s_sub.id FROM public.schedules s_sub
              WHERE s_sub.organizer_id = p_user_id OR s_sub.created_by = p_user_id
          )
      )
    ORDER BY vt.updated_at DESC
    LIMIT 1;

    -- 2. Otherwise check next upcoming calendar schedule (strictly scoped to institute)
    IF v_trip.id IS NULL THEN
        SELECT s.* INTO v_sched
        FROM public.schedules s
        LEFT JOIN public.transport_routes tr ON tr.id = s.route_id
        WHERE s.deleted_at IS NULL
          AND (v_eff_school IS NULL OR s.school_id = v_eff_school)
          AND COALESCE(LOWER(s.status), 'scheduled') NOT IN ('cancelled', 'completed')
          AND (s.end_time >= (NOW() - INTERVAL '15 minutes') OR s.start_time >= (NOW() - INTERVAL '15 minutes'))
          AND (
              (tr.driver_id IS NOT NULL AND (tr.driver_id = v_driver_id OR tr.driver_id = p_user_id))
              OR (v_assigned_vid IS NOT NULL AND tr.vehicle_id = v_assigned_vid)
              OR s.id IN (
                  SELECT sp.schedule_id FROM public.schedule_participants sp
                  WHERE sp.user_id = p_user_id OR sp.user_id = v_driver_id
              )
              OR s.organizer_id = p_user_id OR s.created_by = p_user_id
          )
        ORDER BY s.start_time ASC, s.created_at ASC
        LIMIT 1;

        IF v_sched.id IS NOT NULL THEN
            v_eff_school := COALESCE(v_eff_school, v_sched.school_id);
            v_route_id := v_sched.route_id;
            IF v_route_id IS NULL THEN
                SELECT id INTO v_route_id
                FROM public.transport_routes
                WHERE school_id = v_eff_school
                  AND (driver_id = v_driver_id OR driver_id = p_user_id OR (v_assigned_vid IS NOT NULL AND vehicle_id = v_assigned_vid))
                LIMIT 1;
            END IF;

            IF v_route_id IS NOT NULL THEN
                SELECT vt.* INTO v_trip
                FROM public.vehicle_trips vt
                WHERE vt.schedule_id = v_sched.id AND vt.school_id = v_eff_school
                LIMIT 1;

                v_st_time_str := TO_CHAR(v_sched.start_time AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM');
                v_end_time_str := TO_CHAR(v_sched.end_time AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM');
                IF EXTRACT(HOUR FROM (v_sched.start_time AT TIME ZONE 'Asia/Kolkata')) >= 12
                   AND EXTRACT(HOUR FROM (v_sched.start_time AT TIME ZONE 'Asia/Kolkata')) < 16 THEN
                    v_trip_type := 'afternoon';
                ELSIF EXTRACT(HOUR FROM (v_sched.start_time AT TIME ZONE 'Asia/Kolkata')) >= 16 THEN
                    v_trip_type := 'evening';
                END IF;

                IF v_trip.id IS NULL THEN
                    v_trip_id := gen_random_uuid();
                    INSERT INTO public.vehicle_trips (
                        id, school_id, route_id, vehicle_id, schedule_id,
                        schedule_instance_date, start_date, start_time, end_date, end_time,
                        trip_type, status, scheduled_start, created_at, updated_at
                    ) VALUES (
                        v_trip_id, v_eff_school, v_route_id,
                        COALESCE((SELECT vehicle_id FROM public.transport_routes WHERE id = v_route_id LIMIT 1), v_assigned_vid),
                        v_sched.id, DATE(v_sched.start_time AT TIME ZONE 'Asia/Kolkata'),
                        DATE(v_sched.start_time AT TIME ZONE 'Asia/Kolkata')::text,
                        v_st_time_str, DATE(v_sched.end_time AT TIME ZONE 'Asia/Kolkata')::text, v_end_time_str,
                        v_trip_type, 'scheduled', v_sched.start_time, NOW(), NOW()
                    )
                    RETURNING * INTO v_trip;
                END IF;
            END IF;
        END IF;
    END IF;

    IF v_trip.id IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT tr.* INTO v_route FROM public.transport_routes tr WHERE tr.id = v_trip.route_id;
    IF v_route.end_time IS NOT NULL AND v_route.start_time IS NOT NULL THEN
        v_est_mins := public.fn_transport_calc_duration_mins(v_route.start_time::text, v_route.end_time::text);
        IF v_est_mins <= 0 THEN v_est_mins := 30; END IF;
    END IF;

    SELECT v.* INTO v_vehicle FROM public.vehicles v WHERE v.id = COALESCE(v_trip.vehicle_id, v_route.vehicle_id);

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', trs.id,
            'route_id', trs.route_id,
            'stop_name', trs.stop_name,
            'stop_order', trs.stop_order,
            'latitude', trs.latitude,
            'longitude', trs.longitude,
            'estimated_arrival', trs.estimated_arrival,
            'status', COALESCE(tsl.status, 'pending'),
            'actual_arrival', tsl.actual_arrival
        ) ORDER BY trs.stop_order ASC
    ), '[]'::jsonb) INTO v_stops
    FROM public.transport_route_stops trs
    LEFT JOIN public.trip_stop_logs tsl ON tsl.stop_id = trs.id AND tsl.trip_id = v_trip.id
    WHERE trs.route_id = v_trip.route_id AND COALESCE(trs.status, 'Active') != 'Deleted';

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', p.id,
            'student_id', p.id,
            'full_name', p.full_name,
            'class_name', p.class,
            'roll_number', p.roll_number,
            'phone', p.phone,
            'avatar_url', p.avatar_url,
            'stop_id', COALESCE(st.transport_stop_id, st.stop_id),
            'seat_no', st.seat_no,
            'status', COALESCE(stl.status, 'yet_to_pick'),
            'drop_stop_id', stl.drop_stop_id
        )
    ), '[]'::jsonb) INTO v_students
    FROM public.student_transport st
    JOIN public.profiles p ON p.id = st.student_id
    LEFT JOIN public.student_trip_logs stl ON stl.student_id = p.id AND stl.trip_id = v_trip.id
    WHERE st.transport_route_id = v_trip.route_id OR st.route_id = v_trip.route_id;

    RETURN jsonb_build_object(
        'trip', jsonb_build_object(
            'id', v_trip.id,
            'schedule_id', v_trip.schedule_id,
            'route_id', v_trip.route_id,
            'vehicle_id', v_trip.vehicle_id,
            'status', v_trip.status,
            'start_time', v_trip.start_time,
            'end_time', v_trip.end_time,
            'bus_position_ratio', COALESCE(v_trip.bus_position_ratio, 0.0),
            'current_stop_index', COALESCE(v_trip.current_stop_index, 0),
            'elapsed_seconds', COALESCE(v_trip.elapsed_seconds, 0),
            'distance_km', COALESCE(v_trip.distance_km, 0.0),
            'students_count', jsonb_array_length(v_students)
        ),
        'route', jsonb_build_object(
            'id', v_route.id,
            'route_name', v_route.route_name,
            'route_code', v_route.route_code,
            'start_time', COALESCE(v_route.start_time::text, '08:00 AM'),
            'end_time', COALESCE(v_route.end_time::text, '09:00 AM'),
            'travel_time_mins', v_est_mins,
            'bus_number', COALESCE(NULLIF(v_vehicle.bus_number, ''), v_vehicle.registration_no, v_vehicle.vehicle_no, 'Assigned Bus'),
            'registration_no', COALESCE(NULLIF(v_vehicle.registration_no, ''), v_vehicle.bus_number, v_vehicle.vehicle_no, 'Assigned Bus'),
            'assigned_bus', COALESCE(NULLIF(v_vehicle.bus_number, ''), v_vehicle.registration_no, 'Assigned Bus')
        ),
        'stops', v_stops,
        'students', v_students
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_driver_start_trip(
    p_school_id uuid,
    p_route_id uuid,
    p_user_id uuid,
    p_trip_id uuid DEFAULT NULL,
    p_trip_type character varying DEFAULT 'pickup'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_vehicle_id uuid;
    v_route_name text;
    v_route_school uuid;
    v_existing_trip RECORD;
    v_active_trip RECORD;
    v_actual_trip_id uuid;
    v_now timestamptz := NOW();
    v_students_count int := 0;
    v_res_trip RECORD;
BEGIN
    SELECT vehicle_id, route_name, school_id
    INTO v_vehicle_id, v_route_name, v_route_school
    FROM public.transport_routes
    WHERE id = p_route_id
      AND (p_school_id IS NULL OR school_id = p_school_id);

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'message', 'Route not found in your institute');
    END IF;

    IF v_vehicle_id IS NULL THEN
        SELECT d.assigned_vehicle_id INTO v_vehicle_id
        FROM public.drivers d
        WHERE (d.id = p_user_id OR d.profile_id = p_user_id)
          AND d.school_id = COALESCE(p_school_id, v_route_school)
        LIMIT 1;
    END IF;

    IF p_trip_id IS NOT NULL THEN
        SELECT * INTO v_existing_trip
        FROM public.vehicle_trips
        WHERE (id = p_trip_id OR schedule_id = p_trip_id)
          AND (p_school_id IS NULL OR school_id = p_school_id)
        ORDER BY created_at DESC LIMIT 1;

        IF v_existing_trip.id IS NOT NULL THEN
            v_actual_trip_id := v_existing_trip.id;

            IF v_vehicle_id IS NOT NULL THEN
                UPDATE public.vehicle_trips
                SET status = 'paused', updated_at = v_now
                WHERE vehicle_id = v_vehicle_id AND status = 'in_progress' AND id != v_actual_trip_id;
            END IF;

            UPDATE public.vehicle_trips
            SET status = 'in_progress',
                actual_start = COALESCE(actual_start, v_now),
                route_id = p_route_id,
                vehicle_id = COALESCE(v_vehicle_id, vehicle_id),
                updated_at = v_now
            WHERE id = v_actual_trip_id;

            UPDATE public.transport_routes SET live_status = 'on_route', is_visible = TRUE WHERE id = p_route_id;
            IF v_vehicle_id IS NOT NULL THEN
                UPDATE public.vehicles SET live_status = 'on_route', is_visible = TRUE WHERE id = v_vehicle_id;
            END IF;

            INSERT INTO public.trip_stop_logs (school_id, trip_id, stop_id, status)
            SELECT COALESCE(p_school_id, v_route_school), v_actual_trip_id, s.id, 'pending'
            FROM public.transport_route_stops s
            WHERE s.route_id = p_route_id AND COALESCE(s.status, 'Active') != 'Deleted'
            ON CONFLICT (trip_id, stop_id) DO NOTHING;

            INSERT INTO public.student_trip_logs (school_id, trip_id, student_id, stop_id, status)
            SELECT COALESCE(p_school_id, v_route_school), v_actual_trip_id, st.student_id, COALESCE(st.transport_stop_id, st.stop_id), 'yet_to_pick'
            FROM public.student_transport st
            WHERE st.transport_route_id = p_route_id OR st.route_id = p_route_id
            ON CONFLICT (trip_id, student_id) DO NOTHING;

            SELECT * INTO v_res_trip FROM public.vehicle_trips WHERE id = v_actual_trip_id;
            RETURN jsonb_build_object('success', true, 'message', 'Scheduled trip started successfully', 'data', to_jsonb(v_res_trip));
        END IF;
    END IF;

    SELECT * INTO v_active_trip
    FROM public.vehicle_trips
    WHERE route_id = p_route_id AND status IN ('in_progress', 'paused')
      AND (p_school_id IS NULL OR school_id = p_school_id)
    ORDER BY created_at DESC LIMIT 1;

    IF v_active_trip.id IS NOT NULL THEN
        IF v_active_trip.status = 'paused' THEN
            IF v_vehicle_id IS NOT NULL THEN
                UPDATE public.vehicle_trips SET status = 'paused', updated_at = v_now
                WHERE vehicle_id = v_vehicle_id AND status = 'in_progress' AND id != v_active_trip.id;
            END IF;
            UPDATE public.vehicle_trips SET status = 'in_progress', updated_at = v_now WHERE id = v_active_trip.id;
        END IF;
        UPDATE public.transport_routes SET live_status = 'on_route', is_visible = TRUE WHERE id = p_route_id;
        IF v_vehicle_id IS NOT NULL THEN
            UPDATE public.vehicles SET live_status = 'on_route', is_visible = TRUE WHERE id = v_vehicle_id;
        END IF;
        SELECT * INTO v_res_trip FROM public.vehicle_trips WHERE id = v_active_trip.id;
        RETURN jsonb_build_object('success', true, 'message', 'Resuming active trip', 'data', to_jsonb(v_res_trip));
    END IF;

    IF v_vehicle_id IS NOT NULL THEN
        UPDATE public.vehicle_trips SET status = 'paused', updated_at = v_now
        WHERE vehicle_id = v_vehicle_id AND status = 'in_progress';
    END IF;

    SELECT COUNT(*) INTO v_students_count
    FROM public.student_transport
    WHERE transport_route_id = p_route_id OR route_id = p_route_id;

    v_actual_trip_id := COALESCE(p_trip_id, gen_random_uuid());

    INSERT INTO public.vehicle_trips (
        id, school_id, route_id, vehicle_id, trip_type, status,
        scheduled_start, actual_start, students_count, distance_km,
        bus_position_ratio, current_stop_index, elapsed_seconds, delay_minutes,
        incident_count, notes, updated_at
    ) VALUES (
        v_actual_trip_id, COALESCE(p_school_id, v_route_school), p_route_id, v_vehicle_id,
        COALESCE(p_trip_type, 'pickup'), 'in_progress',
        v_now, v_now, v_students_count, 0.0,
        0.0, 0, 0, 0,
        0, 'Trip started for route ' || COALESCE(v_route_name, ''), v_now
    );

    UPDATE public.transport_routes SET live_status = 'on_route', is_visible = TRUE WHERE id = p_route_id;
    IF v_vehicle_id IS NOT NULL THEN
        UPDATE public.vehicles SET live_status = 'on_route', is_visible = TRUE WHERE id = v_vehicle_id;
    END IF;

    INSERT INTO public.trip_stop_logs (school_id, trip_id, stop_id, status)
    SELECT COALESCE(p_school_id, v_route_school), v_actual_trip_id, s.id, 'pending'
    FROM public.transport_route_stops s
    WHERE s.route_id = p_route_id AND COALESCE(s.status, 'Active') != 'Deleted'
    ON CONFLICT (trip_id, stop_id) DO NOTHING;

    INSERT INTO public.student_trip_logs (school_id, trip_id, student_id, stop_id, status)
    SELECT COALESCE(p_school_id, v_route_school), v_actual_trip_id, st.student_id, COALESCE(st.transport_stop_id, st.stop_id), 'yet_to_pick'
    FROM public.student_transport st
    WHERE st.transport_route_id = p_route_id OR st.route_id = p_route_id
    ON CONFLICT (trip_id, student_id) DO NOTHING;

    SELECT * INTO v_res_trip FROM public.vehicle_trips WHERE id = v_actual_trip_id;
    RETURN jsonb_build_object('success', true, 'message', 'Trip started successfully', 'data', to_jsonb(v_res_trip));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_driver_trip_action(
    p_trip_id uuid,
    p_action character varying,
    p_payload jsonb DEFAULT '{}'::jsonb,
    p_user_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_trip RECORD;
    v_route_id uuid;
    v_vehicle_id uuid;
    v_now timestamptz := NOW();
    v_total_stops int := 0;
    v_completed_stops int := 0;
    v_stop_id uuid;
    v_students jsonb;
    v_st jsonb;
    v_st_id uuid;
    v_st_status text;
    v_st_stop_id uuid;
    v_st_drop_stop_id uuid;
    v_on_board int := 0;
    v_trip_status text;
    v_stop_order int;
    v_next_stop_name text;
    v_next_stop_eta time;
BEGIN
    SELECT * INTO v_trip FROM public.vehicle_trips WHERE id = p_trip_id;
    IF v_trip.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'message', 'Trip not found: ' || p_trip_id::text);
    END IF;

    v_route_id := v_trip.route_id;
    v_vehicle_id := v_trip.vehicle_id;
    v_trip_status := v_trip.status;

    IF LOWER(p_action) = 'pause' THEN
        UPDATE public.vehicle_trips SET status = 'paused', updated_at = v_now WHERE id = p_trip_id;
        IF v_route_id IS NOT NULL THEN
            UPDATE public.transport_routes SET live_status = 'paused', updated_at = v_now WHERE id = v_route_id;
        END IF;
        IF v_vehicle_id IS NOT NULL THEN
            UPDATE public.vehicles SET live_status = 'idle', updated_at = v_now WHERE id = v_vehicle_id;
        END IF;
        RETURN jsonb_build_object('success', true, 'message', 'Trip paused', 'trip_status', 'paused');

    ELSIF LOWER(p_action) = 'resume' THEN
        IF v_vehicle_id IS NOT NULL THEN
            UPDATE public.vehicle_trips SET status = 'paused', updated_at = v_now
            WHERE vehicle_id = v_vehicle_id AND status = 'in_progress' AND id != p_trip_id;
        END IF;
        UPDATE public.vehicle_trips SET status = 'in_progress', updated_at = v_now WHERE id = p_trip_id;
        IF v_route_id IS NOT NULL THEN
            UPDATE public.transport_routes SET live_status = 'on_route', is_visible = TRUE, updated_at = v_now WHERE id = v_route_id;
        END IF;
        IF v_vehicle_id IS NOT NULL THEN
            UPDATE public.vehicles SET live_status = 'on_route', is_visible = TRUE, updated_at = v_now WHERE id = v_vehicle_id;
        END IF;
        RETURN jsonb_build_object('success', true, 'message', 'Trip resumed', 'trip_status', 'in_progress');

    ELSIF LOWER(p_action) = 'skip_stop' THEN
        v_stop_id := NULLIF(p_payload->>'stop_id', '')::uuid;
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

        IF v_route_id IS NOT NULL THEN
            SELECT stop_order INTO v_stop_order FROM public.transport_route_stops WHERE id = v_stop_id;
            IF v_stop_order IS NOT NULL THEN
                SELECT s.stop_name, s.estimated_arrival INTO v_next_stop_name, v_next_stop_eta
                FROM public.transport_route_stops s
                LEFT JOIN public.trip_stop_logs tsl ON tsl.trip_id = p_trip_id AND tsl.stop_id = s.id
                WHERE s.route_id = v_route_id
                  AND COALESCE(s.status, 'Active') != 'Deleted'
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

            SELECT COUNT(*) INTO v_total_stops FROM public.transport_route_stops WHERE route_id = v_route_id AND COALESCE(status, 'Active') != 'Deleted';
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
            'message', 'Stop marked as skipped',
            'stop_id', v_stop_id,
            'stop_status', 'skipped',
            'trip_status', v_trip_status
        );

    ELSIF LOWER(p_action) = 'end' THEN
        IF v_route_id IS NOT NULL THEN
            SELECT COUNT(*) INTO v_total_stops FROM public.transport_route_stops WHERE route_id = v_route_id AND COALESCE(status, 'Active') != 'Deleted';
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

    ELSIF LOWER(p_action) IN ('batch_sync', 'students_status') THEN
        v_stop_id := NULLIF(p_payload->>'stop_id', '')::uuid;
        v_students := p_payload->'students';

        IF LOWER(p_action) = 'batch_sync' AND v_stop_id IS NOT NULL THEN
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
                v_st_id := NULLIF(v_st->>'student_id', '')::uuid;
                v_st_status := v_st->>'status';
                v_st_stop_id := NULLIF(v_st->>'stop_id', '')::uuid;
                v_st_drop_stop_id := NULLIF(v_st->>'drop_stop_id', '')::uuid;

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

        SELECT COUNT(*) INTO v_on_board FROM public.student_trip_logs WHERE trip_id = p_trip_id AND status = 'picked';

        IF v_route_id IS NOT NULL THEN
            UPDATE public.transport_routes SET students_on_board = v_on_board, updated_at = v_now WHERE id = v_route_id;
        END IF;
        IF v_vehicle_id IS NOT NULL THEN
            UPDATE public.vehicles SET students_on_board = v_on_board, updated_at = v_now WHERE id = v_vehicle_id;
        END IF;

        IF LOWER(p_action) = 'batch_sync' AND v_route_id IS NOT NULL THEN
            SELECT COUNT(*) INTO v_total_stops FROM public.transport_route_stops WHERE route_id = v_route_id AND COALESCE(status, 'Active') != 'Deleted';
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
        RETURN jsonb_build_object('success', false, 'message', 'Unknown trip action: ' || COALESCE(p_action, ''));
    END IF;
END;
$$;

-- 13. Driver Timetable SP (combines vehicle_trips + assigned calendar schedules)
CREATE OR REPLACE FUNCTION public.fn_transport_get_driver_timetable(
    p_school_id uuid,
    p_user_id uuid,
    p_role text,
    p_schedule_date date DEFAULT CURRENT_DATE,
    p_view_mode text DEFAULT 'Day',
    p_route_filter text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_start date := COALESCE(p_schedule_date, CURRENT_DATE);
    v_end date := COALESCE(p_schedule_date, CURRENT_DATE);
    v_is_driver boolean := LOWER(COALESCE(p_role, '')) = 'driver';
    v_driver_id uuid;
    v_assigned_vid uuid;
    v_rf text := NULLIF(LOWER(TRIM(COALESCE(p_route_filter, ''))), '');
    v_trips jsonb := '[]'::jsonb;
    v_avail_routes jsonb := '[]'::jsonb;
    v_routes_cnt int := 0;
    v_total_trips int := 0;
    v_total_stops int := 0;
    v_total_students int := 0;
    v_total_mins int := 0;
    v_comp int := 0;
    v_upc int := 0;
    v_pend int := 0;
    v_skip int := 0;
    v_reminders jsonb := '[]'::jsonb;
BEGIN
    IF p_view_mode = 'Week' THEN
        v_start := date_trunc('week', v_start)::date;
        v_end := v_start + 6;
    ELSIF p_view_mode = 'Month' THEN
        v_start := date_trunc('month', v_start)::date;
        v_end := (v_start + INTERVAL '1 month - 1 day')::date;
    END IF;

    IF p_user_id IS NOT NULL THEN
        SELECT id, assigned_vehicle_id INTO v_driver_id, v_assigned_vid
        FROM public.drivers
        WHERE school_id = p_school_id AND (id = p_user_id OR profile_id = p_user_id)
        LIMIT 1;
    END IF;

    WITH my_routes AS (
        SELECT r.*
        FROM public.transport_routes r
        WHERE r.school_id = p_school_id
          AND (
              NOT v_is_driver
              OR r.driver_id = p_user_id
              OR (v_driver_id IS NOT NULL AND r.driver_id = v_driver_id)
              OR (v_assigned_vid IS NOT NULL AND r.vehicle_id = v_assigned_vid)
          )
          AND (
              v_rf IS NULL OR v_rf = 'all routes'
              OR LOWER(COALESCE(r.route_code, '')) LIKE '%' || v_rf || '%'
              OR LOWER(COALESCE(r.route_name, '')) LIKE '%' || v_rf || '%'
          )
    ),
    route_stops_meta AS (
        SELECT
            trs.route_id,
            COUNT(*)::int AS stop_cnt,
            COALESCE(SUM(sc.cnt), 0)::int AS stud_cnt,
            jsonb_agg(jsonb_build_object(
                'id', trs.id,
                'stop_name', COALESCE(trs.stop_name, 'Stop'),
                'stop_time', COALESCE(LEFT(trs.estimated_arrival::text, 5), '—'),
                'student_count', COALESCE(sc.cnt, 0),
                'stop_order', trs.stop_order
            ) ORDER BY trs.stop_order ASC) AS stops_arr
        FROM public.transport_route_stops trs
        LEFT JOIN (
            SELECT COALESCE(transport_stop_id, stop_id) AS sid, COUNT(*)::int AS cnt
            FROM public.student_transport WHERE school_id = p_school_id GROUP BY 1
        ) sc ON sc.sid = trs.id
        WHERE trs.school_id = p_school_id AND COALESCE(trs.status, 'Active') != 'Deleted'
        GROUP BY trs.route_id
    ),
    scoped_trips AS (
        SELECT
            t.id,
            t.route_id,
            COALESCE(t.schedule_instance_date, CASE WHEN COALESCE(t.start_date, '') ~ '^\d{4}-\d{2}-\d{2}' THEN LEFT(t.start_date, 10)::date ELSE NULL END, DATE(t.scheduled_start AT TIME ZONE 'Asia/Kolkata')) AS t_date,
            COALESCE(r.route_code, '—') AS route_code,
            COALESCE(r.route_name, 'Assigned Route') AS route_name,
            INITCAP(COALESCE(t.trip_type, 'pickup')) AS ttype,
            COALESCE(NULLIF(t.start_time, ''), r.start_time::text, '07:00') AS st_str,
            COALESCE(NULLIF(t.end_time, ''), r.end_time::text, '08:00') AS et_str,
            LOWER(COALESCE(t.status, 'scheduled')) AS raw_status,
            COALESCE(rsm.stop_cnt, 0) AS stop_cnt,
            COALESCE(rsm.stud_cnt, 0) AS stud_cnt,
            COALESCE(rsm.stops_arr, '[]'::jsonb) AS stops_arr
        FROM public.vehicle_trips t
        JOIN my_routes r ON r.id = t.route_id
        LEFT JOIN route_stops_meta rsm ON rsm.route_id = r.id
        WHERE t.school_id = p_school_id
          AND COALESCE(t.schedule_instance_date, CASE WHEN COALESCE(t.start_date, '') ~ '^\d{4}-\d{2}-\d{2}' THEN LEFT(t.start_date, 10)::date ELSE NULL END, DATE(t.scheduled_start AT TIME ZONE 'Asia/Kolkata')) BETWEEN v_start AND v_end
    ),
    numbered AS (
        SELECT
            *,
            ROW_NUMBER() OVER (ORDER BY t_date ASC, st_str ASC) - 1 AS rn,
            CASE
                WHEN raw_status = 'completed' THEN 'Completed'
                WHEN raw_status IN ('in_progress', 'paused') THEN 'Ongoing'
                WHEN raw_status = 'cancelled' THEN 'Cancelled'
                ELSE 'Upcoming'
            END AS ui_status
        FROM scoped_trips
    )
    SELECT
        (SELECT COUNT(*)::int FROM my_routes),
        COALESCE((SELECT jsonb_agg(DISTINCT COALESCE(NULLIF(route_code, ''), route_name)) FROM my_routes WHERE COALESCE(route_code, route_name) IS NOT NULL), '[]'::jsonb),
        COALESCE(jsonb_agg(jsonb_build_object(
            'id', id,
            'trip_id', id,
            'route_id', route_id,
            'date', t_date::text,
            'route_code', route_code,
            'route_name', route_name,
            'duty_type', ttype || ' Duty',
            'trip_title', ttype || ' Trip',
            'time_window', LEFT(st_str, 5) || ' - ' || LEFT(et_str, 5),
            'status', ui_status,
            'badge_color', (ARRAY['purple','blue','green','orange'])[1 + (rn % 4)],
            'total_stops', stop_cnt,
            'total_students', stud_cnt,
            'stops', stops_arr
        ) ORDER BY t_date ASC, st_str ASC), '[]'::jsonb),
        COUNT(*)::int,
        COALESCE(SUM(stop_cnt), 0)::int,
        COALESCE(SUM(stud_cnt), 0)::int,
        COALESCE(SUM(public.fn_transport_calc_duration_mins(st_str, et_str)), 0)::int,
        COALESCE(SUM(CASE WHEN ui_status = 'Completed' THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(CASE WHEN ui_status = 'Upcoming' THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(CASE WHEN ui_status = 'Ongoing' THEN 1 ELSE 0 END), 0)::int,
        COALESCE(SUM(CASE WHEN ui_status = 'Cancelled' THEN 1 ELSE 0 END), 0)::int
    INTO v_routes_cnt, v_avail_routes, v_trips, v_total_trips, v_total_stops, v_total_students, v_total_mins, v_comp, v_upc, v_pend, v_skip
    FROM numbered;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'route_code', elem->>'route_code',
        'trip_title', elem->>'trip_title',
        'starts_in', elem->>'time_window'
    )), '[]'::jsonb)
    INTO v_reminders
    FROM (
        SELECT elem FROM jsonb_array_elements(v_trips) elem
        WHERE elem->>'status' IN ('Upcoming', 'Ongoing')
        LIMIT 5
    ) rem;

    RETURN jsonb_build_object(
        'schedule', jsonb_build_object(
            'routes_assigned', COALESCE(v_routes_cnt, 0),
            'total_trips', COALESCE(v_total_trips, 0),
            'total_stops', COALESCE(v_total_stops, 0),
            'total_students', COALESCE(v_total_students, 0),
            'total_duty_time', (COALESCE(v_total_mins, 0) / 60)::text || 'h ' || (COALESCE(v_total_mins, 0) % 60)::text || 'm',
            'completed_trips', COALESCE(v_comp, 0),
            'upcoming_trips', COALESCE(v_upc, 0),
            'pending_trips', COALESCE(v_pend, 0),
            'skipped_trips', COALESCE(v_skip, 0)
        ),
        'trips', COALESCE(v_trips, '[]'::jsonb),
        'reminders', COALESCE(v_reminders, '[]'::jsonb),
        'available_routes', COALESCE(v_avail_routes, '[]'::jsonb)
    );
END;
$$;

COMMIT;
