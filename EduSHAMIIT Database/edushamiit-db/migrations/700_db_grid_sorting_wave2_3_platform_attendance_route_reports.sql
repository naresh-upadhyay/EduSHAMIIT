-- ============================================================================
-- Migration 700: Wave 1 Leftover (Route Reports) + Wave 2 (Platform, Vault)
--                + Wave 3 (Attendance) Server-Side DB Grid Sorting
-- Adds whitelisted p_sort_by / p_sort_dir parameters with typed ORDER BY
-- expressions and drops old un-sorted overloads to avoid duplicate functions.
-- ============================================================================

-- 1. Transport Route Reports (p_sort_by / p_sort_dir)
DROP FUNCTION IF EXISTS public.fn_transport_get_route_reports(uuid, date, date, uuid, uuid, uuid, text);

CREATE OR REPLACE FUNCTION public.fn_transport_get_route_reports(
    p_school_id uuid,
    p_start_date date DEFAULT NULL::date,
    p_end_date date DEFAULT NULL::date,
    p_route_id uuid DEFAULT NULL::uuid,
    p_vehicle_id uuid DEFAULT NULL::uuid,
    p_driver_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'route_code'::text,
    p_sort_dir text DEFAULT 'ASC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_start date := COALESCE(p_start_date, CURRENT_DATE - 30);
    v_end date := COALESCE(p_end_date, CURRENT_DATE);
    v_stat text := NULLIF(LOWER(TRIM(COALESCE(p_status, ''))), '');
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'route_code');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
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
        COALESCE((
            SELECT jsonb_agg(
                to_jsonb(ra.*)
                ORDER BY
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'route_code' THEN LOWER(COALESCE(ra.route_code, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'route_code' THEN LOWER(COALESCE(ra.route_code, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'route_name' THEN LOWER(COALESCE(ra.route_name, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'route_name' THEN LOWER(COALESCE(ra.route_name, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'bus_number' THEN LOWER(COALESCE(ra.bus_number, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'bus_number' THEN LOWER(COALESCE(ra.bus_number, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(ra.driver_name, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(ra.driver_name, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'total_trips' THEN ra.total_trips END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'total_trips' THEN ra.total_trips END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'completed_trips' THEN ra.completed_trips END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'completed_trips' THEN ra.completed_trips END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'cancelled_trips' THEN ra.cancelled_trips END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'cancelled_trips' THEN ra.cancelled_trips END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'on_time_pct' THEN ra.on_time_pct END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'on_time_pct' THEN ra.on_time_pct END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'avg_delay' THEN ra.avg_delay END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'avg_delay' THEN ra.avg_delay END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb IN ('total_distance', 'distance_covered_km') THEN ra.total_distance END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb IN ('total_distance', 'distance_covered_km') THEN ra.total_distance END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb IN ('students_transported', 'students_count') THEN ra.students_transported END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb IN ('students_transported', 'students_count') THEN ra.students_transported END DESC NULLS LAST,
                    ra.route_code ASC
            ) FROM route_agg ra
        ), '[]'::jsonb),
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
$function$;

-- 2. Platform & Vault Functions
DROP FUNCTION IF EXISTS public.fn_platform_modules_schools_list(uuid);
CREATE OR REPLACE FUNCTION public.fn_platform_modules_schools_list(
    p_actor_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'name'::text,
    p_sort_dir text DEFAULT 'ASC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_all_schools BOOLEAN := TRUE;
    v_items JSONB := '[]'::jsonb;
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'name');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(all_schools_scope, TRUE) INTO v_all_schools
        FROM public.platform_users WHERE id = p_actor_id LIMIT 1;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', s.id,
        'name', s.name,
        'school_code', s.school_code,
        'owner_email', s.owner_email,
        'subscription_status', COALESCE(ss.status, s.subscription_status, 'active'),
        'subscription_tier', COALESCE(ss.plan_code, s.subscription_tier, 'premium'),
        'module_toggles', COALESCE(s.module_toggles, '{}'::jsonb)
    ) ORDER BY
        CASE WHEN v_sd = 'ASC' AND v_sb = 'name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'school_code' THEN LOWER(COALESCE(s.school_code, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'school_code' THEN LOWER(COALESCE(s.school_code, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'owner_email' THEN LOWER(COALESCE(s.owner_email, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'owner_email' THEN LOWER(COALESCE(s.owner_email, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'subscription_status' THEN LOWER(COALESCE(ss.status, s.subscription_status, 'active')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'subscription_status' THEN LOWER(COALESCE(ss.status, s.subscription_status, 'active')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'subscription_tier' THEN LOWER(COALESCE(ss.plan_code, s.subscription_tier, 'premium')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'subscription_tier' THEN LOWER(COALESCE(ss.plan_code, s.subscription_tier, 'premium')) END DESC NULLS LAST,
        s.name ASC
    ), '[]'::jsonb)
    INTO v_items
    FROM public.schools s
    LEFT JOIN public.school_subscriptions ss ON ss.school_id = s.id
    WHERE s.deleted_at IS NULL
      AND (
          v_all_schools = TRUE
          OR p_actor_id IS NULL
          OR EXISTS (
              SELECT 1 FROM public.platform_user_school_scopes uss
              WHERE uss.platform_user_id = p_actor_id AND uss.school_id = s.id
          )
      );

    RETURN v_items;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_modules_catalog_list();
CREATE OR REPLACE FUNCTION public.fn_platform_modules_catalog_list(
    p_sort_by text DEFAULT 'name'::text,
    p_sort_dir text DEFAULT 'ASC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'name');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_res JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(m) ORDER BY
        CASE WHEN v_sd = 'ASC' AND v_sb = 'name' THEN LOWER(COALESCE(m.name, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'name' THEN LOWER(COALESCE(m.name, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'category' THEN LOWER(COALESCE(m.category, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'category' THEN LOWER(COALESCE(m.category, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'type' THEN LOWER(COALESCE(m.type, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'type' THEN LOWER(COALESCE(m.type, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'version' THEN LOWER(COALESCE(m.version, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'version' THEN LOWER(COALESCE(m.version, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'is_enabled' THEN (CASE WHEN m.is_enabled THEN 1 ELSE 0 END) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'is_enabled' THEN (CASE WHEN m.is_enabled THEN 1 ELSE 0 END) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN m.created_at END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN m.created_at END DESC NULLS LAST,
        m.name ASC
    ), '[]'::jsonb)
    INTO v_res
    FROM public.modules m;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_module_requests_list();
CREATE OR REPLACE FUNCTION public.fn_platform_module_requests_list(
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id,
        'module_id', r.module_id,
        'school_id', r.school_id,
        'requested_by_name', r.requested_by_name,
        'requested_by_email', r.requested_by_email,
        'reason', r.reason,
        'additional_notes', r.additional_notes,
        'required_for', r.required_for,
        'expected_users', r.expected_users,
        'priority', r.priority,
        'status', r.status,
        'created_at', r.created_at,
        'updated_at', r.updated_at,
        'modules', to_jsonb(m.*),
        'schools', jsonb_build_object('id', s.id, 'name', s.name, 'school_code', s.school_code)
    ) ORDER BY
        CASE WHEN v_sd = 'ASC' AND v_sb = 'module_name' THEN LOWER(COALESCE(m.name, r.module_id, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'module_name' THEN LOWER(COALESCE(m.name, r.module_id, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'school_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'school_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'requested_by_name' THEN LOWER(COALESCE(r.requested_by_name, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'requested_by_name' THEN LOWER(COALESCE(r.requested_by_name, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'priority' THEN LOWER(COALESCE(r.priority, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'priority' THEN LOWER(COALESCE(r.priority, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(r.status, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(r.status, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN r.created_at END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN r.created_at END DESC NULLS LAST,
        r.created_at DESC
    ), '[]'::jsonb)
    INTO v_res
    FROM public.module_requests r
    LEFT JOIN public.modules m ON m.id = r.module_id
    LEFT JOIN public.schools s ON s.id = r.school_id;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_get_api_gateway_overview(text, text, text, integer, integer);
CREATE OR REPLACE FUNCTION public.fn_platform_get_api_gateway_overview(
    p_search text DEFAULT NULL::text,
    p_category text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 15,
    p_sort_by text DEFAULT 'requests'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'requests');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_total INT := 0;
    v_items JSONB;
    v_daily JSONB;
    v_cat_summary JSONB;
    v_total_req BIGINT := 0;
    v_success_req BIGINT := 0;
    v_rate_hits BIGINT := 0;
    v_avg_ms NUMERIC := 0;
BEGIN
    SELECT
        COALESCE(SUM(total_requests), 0),
        COALESCE(SUM(success_requests), 0),
        COALESCE(SUM(rate_limit_hits), 0),
        CASE WHEN COALESCE(SUM(total_requests), 0) > 0 THEN ROUND((SUM(avg_response_time * total_requests) / SUM(total_requests))::numeric, 1) ELSE 142.0 END
    INTO v_total_req, v_success_req, v_rate_hits, v_avg_ms
    FROM public.api_path_stats;

    SELECT COUNT(*) INTO v_total
    FROM public.api_gateway_configs c
    WHERE (p_search IS NULL OR c.api_name ILIKE '%' || p_search || '%' OR c.path_prefix ILIKE '%' || p_search || '%')
      AND (p_category IS NULL OR LOWER(p_category) = 'all' OR LOWER(c.category) = LOWER(p_category))
      AND (p_status IS NULL OR LOWER(p_status) = 'all' OR (LOWER(p_status) = 'active' AND c.is_active) OR (LOWER(p_status) = 'disabled' AND NOT c.is_active));

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT
            c.path_prefix,
            c.api_name,
            c.category,
            c.version,
            c.is_active,
            COALESCE(ps.total_requests, 0) AS requests,
            CASE WHEN COALESCE(ps.total_requests, 0) > 0 THEN ROUND((ps.success_requests::numeric / ps.total_requests::numeric) * 100, 2) ELSE 100.0 END AS success_rate,
            ROUND(COALESCE(ps.avg_response_time, 0)::numeric, 1) AS avg_response_ms,
            COALESCE(ps.rate_limit_hits, 0) AS rate_limit_hits,
            c.updated_at
        FROM public.api_gateway_configs c
        LEFT JOIN LATERAL (
            SELECT COALESCE(SUM(p.total_requests), 0) AS total_requests,
                   COALESCE(SUM(p.success_requests), 0) AS success_requests,
                   COALESCE(AVG(p.avg_response_time), 0) AS avg_response_time,
                   COALESCE(SUM(p.rate_limit_hits), 0) AS rate_limit_hits
            FROM public.api_path_stats p
            WHERE p.path LIKE c.path_prefix || '%'
        ) ps ON TRUE
        WHERE (p_search IS NULL OR c.api_name ILIKE '%' || p_search || '%' OR c.path_prefix ILIKE '%' || p_search || '%')
          AND (p_category IS NULL OR LOWER(p_category) = 'all' OR LOWER(c.category) = LOWER(p_category))
          AND (p_status IS NULL OR LOWER(p_status) = 'all' OR (LOWER(p_status) = 'active' AND c.is_active) OR (LOWER(p_status) = 'disabled' AND NOT c.is_active))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'api_name' THEN LOWER(COALESCE(c.api_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'api_name' THEN LOWER(COALESCE(c.api_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'path_prefix' THEN LOWER(COALESCE(c.path_prefix, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'path_prefix' THEN LOWER(COALESCE(c.path_prefix, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'category' THEN LOWER(COALESCE(c.category, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'category' THEN LOWER(COALESCE(c.category, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'is_active' THEN (CASE WHEN c.is_active THEN 1 ELSE 0 END) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'is_active' THEN (CASE WHEN c.is_active THEN 1 ELSE 0 END) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'requests' THEN COALESCE(ps.total_requests, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'requests' THEN COALESCE(ps.total_requests, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'success_rate' THEN CASE WHEN COALESCE(ps.total_requests, 0) > 0 THEN ROUND((ps.success_requests::numeric / ps.total_requests::numeric) * 100, 2) ELSE 100.0 END END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'success_rate' THEN CASE WHEN COALESCE(ps.total_requests, 0) > 0 THEN ROUND((ps.success_requests::numeric / ps.total_requests::numeric) * 100, 2) ELSE 100.0 END END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'avg_response_ms' THEN ROUND(COALESCE(ps.avg_response_time, 0)::numeric, 1) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'avg_response_ms' THEN ROUND(COALESCE(ps.avg_response_time, 0)::numeric, 1) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'rate_limit_hits' THEN COALESCE(ps.rate_limit_hits, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'rate_limit_hits' THEN COALESCE(ps.rate_limit_hits, 0) END DESC NULLS LAST,
            COALESCE(ps.total_requests, 0) DESC, c.api_name ASC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'date', d::date,
        'label', to_char(d, 'Mon DD'),
        'requests', COALESCE(ds.total_requests, 0),
        'successful', COALESCE(ds.success_requests, 0),
        'failed', COALESCE(ds.failed_requests, 0)
    ) ORDER BY d), '[]'::jsonb)
    INTO v_daily
    FROM generate_series(NOW()::date - INTERVAL '6 days', NOW()::date, INTERVAL '1 day') AS d
    LEFT JOIN public.api_daily_stats ds ON ds.log_date = d::date;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'category', cat.category,
        'count', cat.cnt,
        'requests', cat.reqs
    ) ORDER BY cat.reqs DESC), '[]'::jsonb)
    INTO v_cat_summary
    FROM (
        SELECT c.category,
               COUNT(*) AS cnt,
               COALESCE(SUM(ps.total_requests), 0) AS reqs
        FROM public.api_gateway_configs c
        LEFT JOIN LATERAL (
            SELECT COALESCE(SUM(p.total_requests), 0) AS total_requests
            FROM public.api_path_stats p
            WHERE p.path LIKE c.path_prefix || '%'
        ) ps ON TRUE
        GROUP BY c.category
    ) cat;

    RETURN jsonb_build_object(
        'metrics', jsonb_build_object(
            'total_apis', (SELECT COUNT(*) FROM public.api_gateway_configs),
            'total_requests', v_total_req,
            'success_rate', CASE WHEN v_total_req > 0 THEN ROUND((v_success_req::numeric / v_total_req::numeric) * 100, 2) ELSE 99.6 END,
            'avg_response_ms', v_avg_ms,
            'rate_limit_hits', v_rate_hits
        ),
        'items', v_items,
        'total', v_total,
        'page', p_page,
        'page_size', p_page_size,
        'daily_traffic', v_daily,
        'category_breakdown', v_cat_summary
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_announcements(text, text, text, text, integer, integer);
CREATE OR REPLACE FUNCTION public.fn_platform_list_announcements(
    p_search text DEFAULT NULL::text,
    p_category text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 20,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_total INT := 0;
    v_items JSONB;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_announcements a
    WHERE (p_search IS NULL OR a.title ILIKE '%' || p_search || '%' OR a.body ILIKE '%' || p_search || '%')
      AND (p_category IS NULL OR LOWER(p_category) = 'all' OR LOWER(a.category) = LOWER(p_category))
      AND (p_priority IS NULL OR LOWER(p_priority) = 'all' OR LOWER(a.priority) = LOWER(p_priority))
      AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(a.status) = LOWER(p_status));

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT a.*, pu.full_name AS author_name
        FROM public.platform_announcements a
        LEFT JOIN public.platform_users pu ON pu.id = a.created_by
        WHERE (p_search IS NULL OR a.title ILIKE '%' || p_search || '%' OR a.body ILIKE '%' || p_search || '%')
          AND (p_category IS NULL OR LOWER(p_category) = 'all' OR LOWER(a.category) = LOWER(p_category))
          AND (p_priority IS NULL OR LOWER(p_priority) = 'all' OR LOWER(a.priority) = LOWER(p_priority))
          AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(a.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'title' THEN LOWER(COALESCE(a.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'title' THEN LOWER(COALESCE(a.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'category' THEN LOWER(COALESCE(a.category, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'category' THEN LOWER(COALESCE(a.category, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'priority' THEN LOWER(COALESCE(a.priority, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'priority' THEN LOWER(COALESCE(a.priority, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(a.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(a.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'target_scope' THEN LOWER(COALESCE(a.target_scope, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'target_scope' THEN LOWER(COALESCE(a.target_scope, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN a.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN a.created_at END DESC NULLS LAST,
            a.created_at DESC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_audit_logs(text, uuid, text, text, text, uuid, timestamp with time zone, timestamp with time zone, integer, integer);
CREATE OR REPLACE FUNCTION public.fn_platform_list_audit_logs(
    p_search text DEFAULT NULL::text,
    p_school_id uuid DEFAULT NULL::uuid,
    p_actor_type text DEFAULT NULL::text,
    p_action text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_support_session_id uuid DEFAULT NULL::uuid,
    p_start_date timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_end_date timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 25,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 25), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 25), 1), 200);
    v_total BIGINT := 0;
    v_items JSONB := '[]'::jsonb;
BEGIN
    WITH filtered AS (
        SELECT l.*, s.name AS target_school_name, s.school_code AS target_school_code
        FROM public.platform_audit_logs l
        LEFT JOIN public.schools s ON s.id = l.target_school_id
        WHERE (p_school_id IS NULL OR l.target_school_id = p_school_id)
          AND (NULLIF(TRIM(p_actor_type), '') IS NULL OR LOWER(p_actor_type) = 'all' OR LOWER(l.actor_type) = LOWER(p_actor_type))
          AND (NULLIF(TRIM(p_action), '') IS NULL OR LOWER(p_action) = 'all' OR l.action ILIKE '%' || TRIM(p_action) || '%')
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(l.status) = LOWER(p_status))
          AND (p_support_session_id IS NULL OR l.support_session_id = p_support_session_id)
          AND (p_start_date IS NULL OR l.created_at >= p_start_date)
          AND (p_end_date IS NULL OR l.created_at <= p_end_date)
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR COALESCE(l.actor_email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(l.actor_name, '') ILIKE '%' || TRIM(p_search) || '%'
              OR l.action ILIKE '%' || TRIM(p_search) || '%'
              OR l.resource ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(l.reason, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(l.correlation_id, '') ILIKE '%' || TRIM(p_search) || '%'
          )
    )
    SELECT
        (SELECT COUNT(*) FROM filtered),
        COALESCE((
            SELECT jsonb_agg(row_to_json(t))
            FROM (
                SELECT * FROM filtered
                ORDER BY
                    CASE WHEN v_sd = 'ASC' AND v_sb IN ('actor_email', 'actor') THEN LOWER(COALESCE(actor_email, actor_type, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb IN ('actor_email', 'actor') THEN LOWER(COALESCE(actor_email, actor_type, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'action' THEN LOWER(COALESCE(action, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'action' THEN LOWER(COALESCE(action, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'resource' THEN LOWER(COALESCE(resource, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'resource' THEN LOWER(COALESCE(resource, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb IN ('target_school_name', 'school') THEN LOWER(COALESCE(target_school_name, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb IN ('target_school_name', 'school') THEN LOWER(COALESCE(target_school_name, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN created_at END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN created_at END DESC NULLS LAST,
                    created_at DESC
                LIMIT v_limit OFFSET v_offset
            ) t
        ), '[]'::jsonb)
    INTO v_total, v_items;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', GREATEST(COALESCE(p_page, 1), 1), 'page_size', v_limit);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_billing(uuid, text);
CREATE OR REPLACE FUNCTION public.fn_platform_list_billing(
    p_school_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_inv_sort_by text DEFAULT 'created_at'::text,
    p_inv_sort_dir text DEFAULT 'DESC'::text,
    p_pay_sort_by text DEFAULT 'created_at'::text,
    p_pay_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_isb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_inv_sort_by, ''))), ''), 'created_at');
    v_isd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_inv_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_psb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_pay_sort_by, ''))), ''), 'created_at');
    v_psd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_pay_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    RETURN jsonb_build_object(
        'kpis', jsonb_build_object(
            'collected_inr', COALESCE((SELECT SUM(total_amount) FROM public.subscription_invoices WHERE LOWER(status) = 'paid' AND (p_school_id IS NULL OR school_id = p_school_id)), 0),
            'outstanding_inr', COALESCE((SELECT SUM(total_amount) FROM public.subscription_invoices WHERE LOWER(status) IN ('issued', 'overdue') AND (p_school_id IS NULL OR school_id = p_school_id)), 0),
            'overdue_inr', COALESCE((SELECT SUM(total_amount) FROM public.subscription_invoices WHERE LOWER(status) = 'overdue' AND (p_school_id IS NULL OR school_id = p_school_id)), 0),
            'paid_count', (SELECT COUNT(*) FROM public.subscription_invoices WHERE LOWER(status) = 'paid' AND (p_school_id IS NULL OR school_id = p_school_id)),
            'issued_count', (SELECT COUNT(*) FROM public.subscription_invoices WHERE LOWER(status) = 'issued' AND (p_school_id IS NULL OR school_id = p_school_id)),
            'overdue_count', (SELECT COUNT(*) FROM public.subscription_invoices WHERE LOWER(status) = 'overdue' AND (p_school_id IS NULL OR school_id = p_school_id)),
            'failed_payments_count', (SELECT COUNT(*) FROM public.subscription_payments WHERE LOWER(status) = 'failed' AND (p_school_id IS NULL OR school_id = p_school_id))
        ),
        'invoices', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', si.id,
                'invoice_number', si.invoice_number,
                'school_id', si.school_id,
                'school_name', s.name,
                'school_code', s.school_code,
                'plan_name', sp.name,
                'billing_cycle', si.billing_cycle,
                'subtotal', si.subtotal,
                'tax_amount', si.tax_amount,
                'discount_amount', si.discount_amount,
                'total_amount', si.total_amount,
                'currency', si.currency,
                'status', si.status,
                'due_date', si.due_date,
                'paid_at', si.paid_at,
                'notes', si.notes,
                'created_at', si.created_at
            ) ORDER BY
                CASE WHEN v_isd = 'ASC' AND v_isb = 'invoice_number' THEN LOWER(COALESCE(si.invoice_number, '')) END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'invoice_number' THEN LOWER(COALESCE(si.invoice_number, '')) END DESC NULLS LAST,
                CASE WHEN v_isd = 'ASC' AND v_isb = 'school_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'school_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
                CASE WHEN v_isd = 'ASC' AND v_isb = 'billing_cycle' THEN LOWER(COALESCE(si.billing_cycle, '')) END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'billing_cycle' THEN LOWER(COALESCE(si.billing_cycle, '')) END DESC NULLS LAST,
                CASE WHEN v_isd = 'ASC' AND v_isb = 'status' THEN LOWER(COALESCE(si.status, '')) END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'status' THEN LOWER(COALESCE(si.status, '')) END DESC NULLS LAST,
                CASE WHEN v_isd = 'ASC' AND v_isb = 'total_amount' THEN COALESCE(si.total_amount, 0) END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'total_amount' THEN COALESCE(si.total_amount, 0) END DESC NULLS LAST,
                CASE WHEN v_isd = 'ASC' AND v_isb = 'due_date' THEN si.due_date END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'due_date' THEN si.due_date END DESC NULLS LAST,
                CASE WHEN v_isd = 'ASC' AND v_isb = 'created_at' THEN si.created_at END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'created_at' THEN si.created_at END DESC NULLS LAST,
                si.created_at DESC
            )
            FROM public.subscription_invoices si
            JOIN public.schools s ON s.id = si.school_id
            LEFT JOIN public.subscription_plans sp ON sp.id = si.plan_id
            WHERE (p_school_id IS NULL OR si.school_id = p_school_id)
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(si.status) = LOWER(p_status))
        ), '[]'::jsonb),
        'payments', COALESCE((
            SELECT jsonb_agg(item)
            FROM (
                SELECT jsonb_build_object(
                    'id', spay.id,
                    'invoice_id', spay.invoice_id,
                    'school_id', spay.school_id,
                    'school_name', s.name,
                    'gateway', spay.gateway,
                    'gateway_order_id', spay.gateway_order_id,
                    'gateway_payment_id', spay.gateway_payment_id,
                    'idempotency_key', spay.idempotency_key,
                    'amount', spay.amount,
                    'currency', spay.currency,
                    'status', spay.status,
                    'webhook_verified', spay.webhook_verified,
                    'failure_reason', spay.failure_reason,
                    'created_at', spay.created_at
                ) AS item
                FROM public.subscription_payments spay
                JOIN public.schools s ON s.id = spay.school_id
                WHERE (p_school_id IS NULL OR spay.school_id = p_school_id)
                ORDER BY
                    CASE WHEN v_psd = 'ASC' AND v_psb = 'school_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
                    CASE WHEN v_psd = 'DESC' AND v_psb = 'school_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
                    CASE WHEN v_psd = 'ASC' AND v_psb = 'gateway' THEN LOWER(COALESCE(spay.gateway, '')) END ASC NULLS LAST,
                    CASE WHEN v_psd = 'DESC' AND v_psb = 'gateway' THEN LOWER(COALESCE(spay.gateway, '')) END DESC NULLS LAST,
                    CASE WHEN v_psd = 'ASC' AND v_psb = 'status' THEN LOWER(COALESCE(spay.status, '')) END ASC NULLS LAST,
                    CASE WHEN v_psd = 'DESC' AND v_psb = 'status' THEN LOWER(COALESCE(spay.status, '')) END DESC NULLS LAST,
                    CASE WHEN v_psd = 'ASC' AND v_psb = 'amount' THEN COALESCE(spay.amount, 0) END ASC NULLS LAST,
                    CASE WHEN v_psd = 'DESC' AND v_psb = 'amount' THEN COALESCE(spay.amount, 0) END DESC NULLS LAST,
                    CASE WHEN v_psd = 'ASC' AND v_psb = 'created_at' THEN spay.created_at END ASC NULLS LAST,
                    CASE WHEN v_psd = 'DESC' AND v_psb = 'created_at' THEN spay.created_at END DESC NULLS LAST,
                    spay.created_at DESC
                LIMIT 100
            ) sub
        ), '[]'::jsonb)
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_calendar_events(timestamp with time zone, timestamp with time zone, text, text);
CREATE OR REPLACE FUNCTION public.fn_platform_list_calendar_events(
    p_start_at timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_end_at timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_event_type text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'start_at'::text,
    p_sort_dir text DEFAULT 'ASC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'start_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', e.id,
            'title', e.title,
            'description', e.description,
            'event_type', e.event_type,
            'status', e.status,
            'start_at', e.start_at,
            'end_at', e.end_at,
            'all_day', e.all_day,
            'target_school_id', e.target_school_id,
            'school_name', sc.name,
            'location', e.location,
            'meeting_url', e.meeting_url,
            'color_hex', e.color_hex,
            'organizer_name', pu.full_name,
            'created_at', e.created_at
        ) ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'title' THEN LOWER(COALESCE(e.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'title' THEN LOWER(COALESCE(e.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'event_type' THEN LOWER(COALESCE(e.event_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'event_type' THEN LOWER(COALESCE(e.event_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(e.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(e.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'school_name' THEN LOWER(COALESCE(sc.name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'school_name' THEN LOWER(COALESCE(sc.name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'start_at' THEN e.start_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'start_at' THEN e.start_at END DESC NULLS LAST,
            e.start_at ASC
        )
        FROM public.platform_calendar_events e
        LEFT JOIN public.schools sc ON sc.id = e.target_school_id
        LEFT JOIN public.platform_users pu ON pu.id = e.organizer_id
        WHERE (p_start_at IS NULL OR e.end_at >= p_start_at)
          AND (p_end_at IS NULL OR e.start_at <= p_end_at)
          AND (p_event_type IS NULL OR LOWER(p_event_type) = 'all' OR LOWER(e.event_type) = LOWER(p_event_type))
          AND (p_search IS NULL OR e.title ILIKE '%' || p_search || '%' OR COALESCE(e.description, '') ILIKE '%' || p_search || '%')
    ), '[]'::jsonb);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_roles();
CREATE OR REPLACE FUNCTION public.fn_platform_list_roles(
    p_sort_by text DEFAULT 'hierarchy_level'::text,
    p_sort_dir text DEFAULT 'ASC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'hierarchy_level');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    RETURN jsonb_build_object(
        'roles', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', r.id,
                'code', r.code,
                'name', r.name,
                'display_name', r.display_name,
                'description', r.description,
                'hierarchy_level', r.hierarchy_level,
                'is_system_owner', r.is_system_owner,
                'is_system_role', r.is_system_role,
                'is_active', r.is_active,
                'users_count', (SELECT COUNT(*) FROM public.platform_user_roles pur WHERE pur.role_id = r.id AND pur.is_active = TRUE),
                'permissions_count', (SELECT COUNT(*) FROM public.platform_role_permissions rp WHERE rp.role_id = r.id AND rp.effect = 'allow'),
                'allowed_keys', COALESCE((SELECT jsonb_agg(rp.permission_key) FROM public.platform_role_permissions rp WHERE rp.role_id = r.id AND rp.effect = 'allow'), '[]'::jsonb)
            ) ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'code' THEN LOWER(COALESCE(r.code, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'code' THEN LOWER(COALESCE(r.code, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('display_name', 'name') THEN LOWER(COALESCE(r.display_name, r.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('display_name', 'name') THEN LOWER(COALESCE(r.display_name, r.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'hierarchy_level' THEN COALESCE(r.hierarchy_level, 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'hierarchy_level' THEN COALESCE(r.hierarchy_level, 0) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'is_active' THEN (CASE WHEN r.is_active THEN 1 ELSE 0 END) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'is_active' THEN (CASE WHEN r.is_active THEN 1 ELSE 0 END) END DESC NULLS LAST,
                r.hierarchy_level ASC, r.code ASC
            )
            FROM public.platform_roles r
        ), '[]'::jsonb),
        'catalog', COALESCE((
            SELECT jsonb_agg(row_to_json(p) ORDER BY p.display_order, p.permission_key)
            FROM public.platform_permissions p
        ), '[]'::jsonb)
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_school_users(uuid, text, text, text, integer, integer);
CREATE OR REPLACE FUNCTION public.fn_platform_list_school_users(
    p_school_id uuid DEFAULT NULL::uuid,
    p_search text DEFAULT NULL::text,
    p_role text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 25,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 25), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 25), 1), 200);
    v_total BIGINT := 0;
    v_items JSONB := '[]'::jsonb;
BEGIN
    WITH filtered AS (
        SELECT
            p.id,
            p.user_id,
            p.full_name,
            p.email,
            p.phone,
            p.role,
            p.class,
            p.department,
            p.designation,
            COALESCE(p.status, 'Active') AS status,
            p.school_id,
            s.name AS school_name,
            s.school_code,
            p.last_login,
            p.created_at
        FROM public.profiles p
        JOIN public.schools s ON s.id = p.school_id AND s.deleted_at IS NULL
        WHERE NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)
          AND LOWER(COALESCE(p.role, '')) NOT IN ('super_admin', 'superadmin', 'platform_owner')
          AND (p_school_id IS NULL OR p.school_id = p_school_id)
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR p.full_name ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(p.email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(p.user_id, '') ILIKE '%' || TRIM(p_search) || '%'
          )
          AND (NULLIF(TRIM(p_role), '') IS NULL OR LOWER(p_role) = 'all' OR LOWER(p.role) = LOWER(p_role))
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(COALESCE(p.status, 'Active')) = LOWER(p_status))
    )
    SELECT
        (SELECT COUNT(*) FROM filtered),
        COALESCE((
            SELECT jsonb_agg(row_to_json(t))
            FROM (
                SELECT * FROM filtered
                ORDER BY
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'full_name' THEN LOWER(COALESCE(full_name, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'full_name' THEN LOWER(COALESCE(full_name, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'email' THEN LOWER(COALESCE(email, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'email' THEN LOWER(COALESCE(email, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'role' THEN LOWER(COALESCE(role, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'role' THEN LOWER(COALESCE(role, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'school_name' THEN LOWER(COALESCE(school_name, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'school_name' THEN LOWER(COALESCE(school_name, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'last_login' THEN last_login END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'last_login' THEN last_login END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN created_at END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN created_at END DESC NULLS LAST,
                    created_at DESC
                LIMIT v_limit OFFSET v_offset
            ) t
        ), '[]'::jsonb)
    INTO v_total, v_items;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', GREATEST(COALESCE(p_page, 1), 1), 'page_size', v_limit);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_subscriptions(text, text, text);
CREATE OR REPLACE FUNCTION public.fn_platform_list_subscriptions(
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_plan_code text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'current_period_end'::text,
    p_sort_dir text DEFAULT 'ASC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'current_period_end');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_mrr NUMERIC := 0;
    v_active_cnt INT := 0;
    v_trial_cnt INT := 0;
    v_grace_cnt INT := 0;
    v_expiring_7d INT := 0;
    v_total_subs INT := 0;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE LOWER(ss.status) = 'active'),
        COUNT(*) FILTER (WHERE LOWER(ss.status) = 'trial'),
        COUNT(*) FILTER (WHERE LOWER(ss.status) = 'grace_period'),
        COUNT(*) FILTER (WHERE LOWER(ss.status) = 'trial' AND ss.trial_ends_at IS NOT NULL AND ss.trial_ends_at <= NOW() + INTERVAL '7 days'),
        COALESCE(ROUND(SUM(
            CASE
                WHEN LOWER(ss.status) = 'active' AND LOWER(ss.billing_cycle) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_year, 0) / 12.0
                WHEN LOWER(ss.status) = 'active' AND LOWER(ss.billing_cycle) = 'monthly' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_month, 0)
                ELSE 0
            END
        ), 2), 0)
    INTO v_total_subs, v_active_cnt, v_trial_cnt, v_grace_cnt, v_expiring_7d, v_mrr
    FROM public.school_subscriptions ss
    JOIN public.schools s ON s.id = ss.school_id AND s.deleted_at IS NULL
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id;

    RETURN jsonb_build_object(
        'kpis', jsonb_build_object(
            'mrr_inr', v_mrr,
            'arr_inr', ROUND(v_mrr * 12, 2),
            'total_subscriptions', v_total_subs,
            'active_count', v_active_cnt,
            'trial_count', v_trial_cnt,
            'grace_period_count', v_grace_cnt,
            'trials_expiring_7d', v_expiring_7d,
            'active_plans_count', (SELECT COUNT(*) FROM public.subscription_plans WHERE is_active = TRUE)
        ),
        'subscriptions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', ss.id,
                'school_id', s.id,
                'school_name', s.name,
                'school_code', s.school_code,
                'owner_email', s.owner_email,
                'plan_id', ss.plan_id,
                'plan_code', ss.plan_code,
                'plan_name', COALESCE(sp.name, INITCAP(ss.plan_code)),
                'billing_cycle', ss.billing_cycle,
                'status', ss.status,
                'unit_price', ss.unit_price,
                'currency', ss.currency,
                'trial_ends_at', ss.trial_ends_at,
                'current_period_start', ss.current_period_start,
                'current_period_end', ss.current_period_end,
                'grace_period_days', ss.grace_period_days,
                'grace_period_ends_at', ss.grace_period_ends_at,
                'auto_renew', ss.auto_renew,
                'max_students', COALESCE(sp.max_students, s.max_students, 500),
                'max_teachers', COALESCE(sp.max_teachers, 50),
                'students_count', (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = s.id AND LOWER(p.role) = 'student' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)),
                'open_invoices_count', (SELECT COUNT(*) FROM public.subscription_invoices si WHERE si.school_id = s.id AND LOWER(si.status) IN ('issued', 'overdue')),
                'updated_at', ss.updated_at
            ) ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'school_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'school_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('plan_name', 'plan_code') THEN LOWER(COALESCE(sp.name, ss.plan_code, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('plan_name', 'plan_code') THEN LOWER(COALESCE(sp.name, ss.plan_code, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'billing_cycle' THEN LOWER(COALESCE(ss.billing_cycle, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'billing_cycle' THEN LOWER(COALESCE(ss.billing_cycle, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(ss.status, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(ss.status, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'unit_price' THEN COALESCE(ss.unit_price, 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'unit_price' THEN COALESCE(ss.unit_price, 0) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'current_period_end' THEN ss.current_period_end END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'current_period_end' THEN ss.current_period_end END DESC NULLS LAST,
                ss.current_period_end ASC NULLS LAST
            )
            FROM public.school_subscriptions ss
            JOIN public.schools s ON s.id = ss.school_id AND s.deleted_at IS NULL
            LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
            WHERE (NULLIF(TRIM(p_search), '') IS NULL OR s.name ILIKE '%' || TRIM(p_search) || '%' OR COALESCE(s.school_code, '') ILIKE '%' || TRIM(p_search) || '%')
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(ss.status) = LOWER(p_status))
              AND (NULLIF(TRIM(p_plan_code), '') IS NULL OR LOWER(p_plan_code) = 'all' OR LOWER(ss.plan_code) = LOWER(p_plan_code))
        ), '[]'::jsonb),
        'plans', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', sp.id,
                'name', sp.name,
                'code', sp.code,
                'plan_type', sp.plan_type,
                'description', sp.description,
                'price_per_month', sp.price_per_month,
                'price_per_year', sp.price_per_year,
                'discount_percent', sp.discount_percent,
                'offer_text', sp.offer_text,
                'trial_days', sp.trial_days,
                'grace_period_days', sp.grace_period_days,
                'max_students', sp.max_students,
                'max_teachers', sp.max_teachers,
                'max_users', sp.max_users,
                'max_storage_mb', sp.max_storage_mb,
                'is_active', sp.is_active,
                'features', sp.features,
                'schools_count', (SELECT COUNT(*) FROM public.school_subscriptions ss JOIN public.schools s ON s.id = ss.school_id AND s.deleted_at IS NULL WHERE ss.plan_id = sp.id),
                'plan_features', COALESCE((
                    SELECT jsonb_agg(jsonb_build_object(
                        'feature_key', sf.feature_key,
                        'feature_name', sf.feature_name,
                        'category', sf.category,
                        'value_type', sf.value_type,
                        'is_enabled', COALESCE(spf.is_enabled, FALSE),
                        'limit_value', spf.limit_value
                    ) ORDER BY sf.display_order)
                    FROM public.subscription_features sf
                    LEFT JOIN public.subscription_plan_features spf ON spf.plan_id = sp.id AND spf.feature_key = sf.feature_key
                ), '[]'::jsonb)
            ) ORDER BY sp.sort_order, sp.price_per_month)
            FROM public.subscription_plans sp
        ), '[]'::jsonb),
        'features_catalog', COALESCE((
            SELECT jsonb_agg(row_to_json(sf) ORDER BY sf.display_order)
            FROM public.subscription_features sf
        ), '[]'::jsonb)
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_support_sessions(uuid, text, uuid);
CREATE OR REPLACE FUNCTION public.fn_platform_list_support_sessions(
    p_school_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    UPDATE public.support_sessions
    SET status = 'expired', ended_at = expires_at, updated_at = NOW()
    WHERE status = 'active' AND expires_at IS NOT NULL AND expires_at <= NOW();

    RETURN jsonb_build_object(
        'sessions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', ss.id,
                'session_code', ss.session_code,
                'school_id', ss.school_id,
                'school_name', s.name,
                'school_code', s.school_code,
                'platform_user_id', ss.platform_user_id,
                'actor_name', pu.full_name,
                'actor_email', pu.email,
                'reason', ss.reason,
                'status', ss.status,
                'requires_approval', ss.requires_approval,
                'duration_minutes', ss.duration_minutes,
                'started_at', ss.started_at,
                'expires_at', ss.expires_at,
                'ended_at', ss.ended_at,
                'created_at', ss.created_at,
                'permissions', COALESCE((
                    SELECT jsonb_agg(ssp.permission_key)
                    FROM public.support_session_permissions ssp
                    WHERE ssp.session_id = ss.id AND ssp.granted = TRUE
                ), '[]'::jsonb),
                'events_count', (SELECT COUNT(*) FROM public.support_session_events se WHERE se.session_id = ss.id)
            ) ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'session_code' THEN LOWER(COALESCE(ss.session_code, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'session_code' THEN LOWER(COALESCE(ss.session_code, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'school_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'school_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'actor_name' THEN LOWER(COALESCE(pu.full_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'actor_name' THEN LOWER(COALESCE(pu.full_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(ss.status, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(ss.status, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'duration_minutes' THEN COALESCE(ss.duration_minutes, 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'duration_minutes' THEN COALESCE(ss.duration_minutes, 0) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN ss.created_at END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN ss.created_at END DESC NULLS LAST,
                ss.created_at DESC
            )
            FROM public.support_sessions ss
            JOIN public.schools s ON s.id = ss.school_id
            JOIN public.platform_users pu ON pu.id = ss.platform_user_id
            WHERE (p_school_id IS NULL OR ss.school_id = p_school_id)
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(ss.status) = LOWER(p_status))
              AND (p_actor_id IS NULL OR ss.platform_user_id = p_actor_id)
        ), '[]'::jsonb),
        'permission_definitions', COALESCE((
            SELECT jsonb_agg(row_to_json(d) ORDER BY d.display_order)
            FROM public.support_permission_definitions d
        ), '[]'::jsonb)
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_users(text, text, text);
CREATE OR REPLACE FUNCTION public.fn_platform_list_users(
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_role_code text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', pu.id,
        'email', pu.email,
        'full_name', pu.full_name,
        'phone', pu.phone,
        'department', pu.department,
        'designation', pu.designation,
        'status', pu.status,
        'is_platform_owner', pu.is_platform_owner,
        'mfa_enabled', pu.mfa_enabled,
        'mfa_enforced', pu.mfa_enforced,
        'all_schools_scope', pu.all_schools_scope,
        'last_login_at', pu.last_login_at,
        'last_login_ip', pu.last_login_ip,
        'created_at', pu.created_at,
        'roles', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('id', r.id, 'code', r.code, 'display_name', r.display_name, 'is_system_owner', r.is_system_owner))
            FROM public.platform_user_roles pur
            JOIN public.platform_roles r ON r.id = pur.role_id
            WHERE pur.platform_user_id = pu.id AND pur.is_active = TRUE
        ), '[]'::jsonb),
        'scoped_schools', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'school_code', s.school_code))
            FROM public.platform_user_school_scopes uss
            JOIN public.schools s ON s.id = uss.school_id
            WHERE uss.platform_user_id = pu.id
        ), '[]'::jsonb),
        'active_sessions_count', (
            SELECT COUNT(*) FROM public.platform_admin_sessions pas
            WHERE pas.platform_user_id = pu.id AND pas.is_active = TRUE AND pas.expires_at > NOW()
        )
    ) ORDER BY
        CASE WHEN v_sd = 'ASC' AND v_sb = 'full_name' THEN LOWER(COALESCE(pu.full_name, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'full_name' THEN LOWER(COALESCE(pu.full_name, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'email' THEN LOWER(COALESCE(pu.email, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'email' THEN LOWER(COALESCE(pu.email, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'department' THEN LOWER(COALESCE(pu.department, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'department' THEN LOWER(COALESCE(pu.department, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(pu.status, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(pu.status, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'last_login_at' THEN pu.last_login_at END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'last_login_at' THEN pu.last_login_at END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN pu.created_at END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN pu.created_at END DESC NULLS LAST,
        pu.is_platform_owner DESC, pu.created_at DESC
    ), '[]'::jsonb)
    INTO v_res
    FROM public.platform_users pu
    WHERE pu.deleted_at IS NULL
      AND (
          NULLIF(TRIM(p_search), '') IS NULL
          OR pu.full_name ILIKE '%' || TRIM(p_search) || '%'
          OR pu.email ILIKE '%' || TRIM(p_search) || '%'
      )
      AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(pu.status) = LOWER(p_status))
      AND (
          NULLIF(TRIM(p_role_code), '') IS NULL
          OR LOWER(p_role_code) = 'all'
          OR EXISTS (
              SELECT 1 FROM public.platform_user_roles pur
              JOIN public.platform_roles r ON r.id = pur.role_id
              WHERE pur.platform_user_id = pu.id AND pur.is_active = TRUE AND UPPER(r.code) = UPPER(p_role_code)
          )
      );
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_vault_secrets(text, text, text, text, integer, integer);
CREATE OR REPLACE FUNCTION public.fn_platform_list_vault_secrets(
    p_search text DEFAULT NULL::text,
    p_secret_type text DEFAULT NULL::text,
    p_environment text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 20,
    p_sort_by text DEFAULT 'updated_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'updated_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_total INT := 0;
    v_items JSONB;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_vault_secrets v
    WHERE (p_search IS NULL OR v.secret_name ILIKE '%' || p_search || '%' OR v.secret_path ILIKE '%' || p_search || '%' OR v.description ILIKE '%' || p_search || '%')
      AND (p_secret_type IS NULL OR LOWER(p_secret_type) = 'all' OR LOWER(v.secret_type) = LOWER(p_secret_type))
      AND (p_environment IS NULL OR LOWER(p_environment) = 'all' OR LOWER(v.environment) = LOWER(p_environment))
      AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(v.status) = LOWER(p_status));

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT v.id, v.secret_name, v.secret_path, v.secret_type, v.environment, v.status,
               v.description, v.masked_preview, v.version, v.rotated_at, v.expires_at,
               v.created_at, v.updated_at, pu.full_name AS updated_by_name
        FROM public.platform_vault_secrets v
        LEFT JOIN public.platform_users pu ON pu.id = COALESCE(v.updated_by, v.created_by)
        WHERE (p_search IS NULL OR v.secret_name ILIKE '%' || p_search || '%' OR v.secret_path ILIKE '%' || p_search || '%' OR v.description ILIKE '%' || p_search || '%')
          AND (p_secret_type IS NULL OR LOWER(p_secret_type) = 'all' OR LOWER(v.secret_type) = LOWER(p_secret_type))
          AND (p_environment IS NULL OR LOWER(p_environment) = 'all' OR LOWER(v.environment) = LOWER(p_environment))
          AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(v.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'secret_name' THEN LOWER(COALESCE(v.secret_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'secret_name' THEN LOWER(COALESCE(v.secret_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'secret_type' THEN LOWER(COALESCE(v.secret_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'secret_type' THEN LOWER(COALESCE(v.secret_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'environment' THEN LOWER(COALESCE(v.environment, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'environment' THEN LOWER(COALESCE(v.environment, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(v.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(v.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'version' THEN COALESCE(v.version, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'version' THEN COALESCE(v.version, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'updated_at' THEN v.updated_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'updated_at' THEN v.updated_at END DESC NULLS LAST,
            v.updated_at DESC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_work_items(text, text, text, text, uuid, integer, integer);
CREATE OR REPLACE FUNCTION public.fn_platform_list_work_items(
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_item_type text DEFAULT NULL::text,
    p_assignee_id uuid DEFAULT NULL::uuid,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 25,
    p_sort_by text DEFAULT 'updated_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'updated_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_total INT := 0;
    v_items JSONB;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_work_items w
    WHERE (p_search IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
      AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
      AND (p_priority IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
      AND (p_item_type IS NULL OR LOWER(p_item_type) = 'all' OR LOWER(w.item_type) = LOWER(p_item_type))
      AND (p_assignee_id IS NULL OR w.assignee_id = p_assignee_id);

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT w.id, w.item_code, w.title, w.description, w.item_type, w.status, w.priority,
               w.assignee_id, ua.full_name AS assignee_name, ua.email AS assignee_email,
               w.reporter_id, ur.full_name AS reporter_name,
               w.target_school_id, sc.name AS school_name,
               w.due_date, w.story_points, w.tags, w.created_at, w.updated_at,
               (SELECT COUNT(*) FROM public.platform_work_comments c WHERE c.work_item_id = w.id) AS comments_count
        FROM public.platform_work_items w
        LEFT JOIN public.platform_users ua ON ua.id = w.assignee_id
        LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
        LEFT JOIN public.schools sc ON sc.id = w.target_school_id
        WHERE (p_search IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
          AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
          AND (p_priority IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
          AND (p_item_type IS NULL OR LOWER(p_item_type) = 'all' OR LOWER(w.item_type) = LOWER(p_item_type))
          AND (p_assignee_id IS NULL OR w.assignee_id = p_assignee_id)
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'item_code' THEN LOWER(COALESCE(w.item_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'item_code' THEN LOWER(COALESCE(w.item_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'title' THEN LOWER(COALESCE(w.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'title' THEN LOWER(COALESCE(w.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'item_type' THEN LOWER(COALESCE(w.item_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'item_type' THEN LOWER(COALESCE(w.item_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'priority' THEN LOWER(COALESCE(w.priority, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'priority' THEN LOWER(COALESCE(w.priority, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(w.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(w.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'assignee_name' THEN LOWER(COALESCE(ua.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'assignee_name' THEN LOWER(COALESCE(ua.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'due_date' THEN w.due_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'due_date' THEN w.due_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'updated_at' THEN w.updated_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'updated_at' THEN w.updated_at END DESC NULLS LAST,
            w.updated_at DESC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_tickets_dashboard(uuid, text, text, text, text, integer, integer);
CREATE OR REPLACE FUNCTION public.fn_platform_tickets_dashboard(
    p_school_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_category text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 10), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 10), 1), 200);
    v_stats JSONB;
    v_total BIGINT := 0;
    v_tickets JSONB := '[]'::jsonb;
BEGIN
    SELECT jsonb_build_object(
        'total', jsonb_build_object('value', COUNT(*), 'trend', '0%', 'is_up', TRUE),
        'open', jsonb_build_object('value', COUNT(*) FILTER (WHERE status = 'Open'), 'trend', '0%', 'is_up', TRUE),
        'in_progress', jsonb_build_object('value', COUNT(*) FILTER (WHERE status = 'In Progress'), 'trend', '0%', 'is_up', TRUE),
        'pending', jsonb_build_object('value', COUNT(*) FILTER (WHERE status = 'Pending User'), 'trend', '0%', 'is_up', TRUE),
        'resolved', jsonb_build_object('value', COUNT(*) FILTER (WHERE status = 'Resolved'), 'trend', '0%', 'is_up', TRUE),
        'closed', jsonb_build_object('value', COUNT(*) FILTER (WHERE status = 'Closed'), 'trend', '0%', 'is_up', TRUE)
    )
    INTO v_stats
    FROM public.it_support_tickets t
    WHERE (p_school_id IS NULL OR t.school_id = p_school_id);

    WITH filtered AS (
        SELECT
            t.id,
            t.ticket_code,
            t.school_id,
            t.subject,
            t.description,
            t.category,
            t.priority,
            t.status,
            t.requested_by_id,
            t.assigned_to_id,
            t.escalation_level,
            t.escalated_to_platform_user_id,
            t.sla_due_at,
            t.resolution_summary,
            t.created_at,
            t.updated_at,
            s.name AS school_name,
            COALESCE(req_p.full_name, req_pu.full_name, 'Support User') AS requested_by_name,
            COALESCE(req_p.email, req_pu.email) AS requested_by_email,
            COALESCE(req_p.role, CASE WHEN req_pu.id IS NOT NULL THEN 'platform_user' END) AS requested_by_role,
            req_p.avatar_url AS requested_by_avatar,
            COALESCE(asg_p.full_name, asg_pu.full_name) AS assigned_to_name,
            COALESCE(asg_p.email, asg_pu.email) AS assigned_to_email,
            COALESCE(asg_p.role, CASE WHEN asg_pu.id IS NOT NULL THEN 'platform_user' END) AS assigned_to_role,
            asg_p.avatar_url AS assigned_to_avatar,
            esc.full_name AS escalated_to_name,
            (SELECT COUNT(*) FROM public.platform_ticket_internal_notes n WHERE n.ticket_id = t.id) AS internal_notes_count
        FROM public.it_support_tickets t
        LEFT JOIN public.schools s ON s.id = t.school_id
        LEFT JOIN public.profiles req_p ON req_p.id = t.requested_by_id
        LEFT JOIN public.platform_users req_pu ON req_pu.id = t.requested_by_id
        LEFT JOIN public.profiles asg_p ON asg_p.id = t.assigned_to_id
        LEFT JOIN public.platform_users asg_pu ON asg_pu.id = t.assigned_to_id
        LEFT JOIN public.platform_users esc ON esc.id = t.escalated_to_platform_user_id
        WHERE (p_school_id IS NULL OR t.school_id = p_school_id)
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) IN ('all', 'all status') OR LOWER(t.status) = LOWER(p_status))
          AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) IN ('all', 'all priorities') OR LOWER(t.priority) = LOWER(p_priority))
          AND (NULLIF(TRIM(p_category), '') IS NULL OR LOWER(p_category) IN ('all', 'all categories') OR LOWER(t.category) = LOWER(p_category))
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR t.subject ILIKE '%' || TRIM(p_search) || '%'
              OR t.ticket_code ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(t.description, '') ILIKE '%' || TRIM(p_search) || '%'
              OR t.category ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.name, '') ILIKE '%' || TRIM(p_search) || '%'
          )
    ),
    paged AS (
        SELECT * FROM filtered
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'ticket_code' THEN LOWER(COALESCE(ticket_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'ticket_code' THEN LOWER(COALESCE(ticket_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'subject' THEN LOWER(COALESCE(subject, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'subject' THEN LOWER(COALESCE(subject, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'category' THEN LOWER(COALESCE(category, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'category' THEN LOWER(COALESCE(category, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'priority' THEN LOWER(COALESCE(priority, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'priority' THEN LOWER(COALESCE(priority, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'school_name' THEN LOWER(COALESCE(school_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'school_name' THEN LOWER(COALESCE(school_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'requested_by_name' THEN LOWER(COALESCE(requested_by_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'requested_by_name' THEN LOWER(COALESCE(requested_by_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'assigned_to_name' THEN LOWER(COALESCE(assigned_to_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'assigned_to_name' THEN LOWER(COALESCE(assigned_to_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'updated_at' THEN updated_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'updated_at' THEN updated_at END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN created_at END DESC NULLS LAST,
            created_at DESC
        LIMIT v_limit OFFSET v_offset
    )
    SELECT
        (SELECT COUNT(*) FROM filtered),
        COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', f.id,
                'ticket_code', f.ticket_code,
                'school_id', f.school_id,
                'school_name', f.school_name,
                'school', CASE WHEN f.school_id IS NOT NULL THEN jsonb_build_object('name', f.school_name) ELSE NULL END,
                'subject', f.subject,
                'description', f.description,
                'category', f.category,
                'priority', f.priority,
                'status', f.status,
                'requested_by_id', f.requested_by_id,
                'requested_by_name', f.requested_by_name,
                'requested_by_email', f.requested_by_email,
                'requested_by', jsonb_build_object(
                    'full_name', f.requested_by_name,
                    'email', f.requested_by_email,
                    'role', f.requested_by_role,
                    'avatar_url', f.requested_by_avatar
                ),
                'assigned_to_id', f.assigned_to_id,
                'assigned_to_name', f.assigned_to_name,
                'assigned_to', CASE WHEN f.assigned_to_id IS NOT NULL THEN jsonb_build_object(
                    'full_name', f.assigned_to_name,
                    'email', f.assigned_to_email,
                    'role', f.assigned_to_role,
                    'avatar_url', f.assigned_to_avatar
                ) ELSE NULL END,
                'escalation_level', f.escalation_level,
                'escalated_to_name', f.escalated_to_name,
                'sla_due_at', f.sla_due_at,
                'resolution_summary', f.resolution_summary,
                'internal_notes_count', f.internal_notes_count,
                'created_at', f.created_at,
                'updated_at', f.updated_at
            ))
            FROM paged f
        ), '[]'::jsonb)
    INTO v_total, v_tickets;

    RETURN jsonb_build_object(
        'tickets', v_tickets,
        'total_records', v_total,
        'stats', v_stats
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.get_vault_secrets(uuid);
CREATE OR REPLACE FUNCTION public.get_vault_secrets(
    p_user_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'name'::text,
    p_sort_dir text DEFAULT 'ASC'::text
)
RETURNS TABLE(id uuid, name text, description text, created_at timestamp with time zone, updated_at timestamp with time zone, path text, secret_type text, next_rotation timestamp with time zone, status text, created_by text, modified_by text, version integer, scope text, user_id uuid, secret_key_name text)
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'name');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    RETURN QUERY
    SELECT
        s.id,
        s.name,
        s.description,
        s.created_at,
        s.updated_at,
        COALESCE(m.path, 'secret/data/' || LOWER(s.name)),
        COALESCE(m.secret_type, 'API Key'),
        m.next_rotation,
        COALESCE(m.status, 'Active'),
        COALESCE(m.created_by, 'Super Admin'),
        COALESCE(m.modified_by, 'System'),
        COALESCE(m.version, 1),
        COALESCE(m.scope, 'global'),
        m.user_id,
        COALESCE(m.secret_key_name, s.name)
    FROM vault.secrets s
    LEFT JOIN public.vault_secret_metadata m ON s.id = m.secret_id
    WHERE (
        p_user_id IS NULL
        OR m.scope = 'global'
        OR m.user_id = p_user_id
    )
    ORDER BY
        CASE WHEN v_sd = 'ASC' AND v_sb = 'name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'secret_type' THEN LOWER(COALESCE(m.secret_type, 'API Key')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'secret_type' THEN LOWER(COALESCE(m.secret_type, 'API Key')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(m.status, 'Active')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(m.status, 'Active')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'scope' THEN LOWER(COALESCE(m.scope, 'global')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'scope' THEN LOWER(COALESCE(m.scope, 'global')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'version' THEN COALESCE(m.version, 1) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'version' THEN COALESCE(m.version, 1) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'updated_at' THEN s.updated_at END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'updated_at' THEN s.updated_at END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN s.created_at END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN s.created_at END DESC NULLS LAST,
        s.name ASC;
END;
$function$;

-- 3. Attendance Functions
DROP FUNCTION IF EXISTS public.fn_get_attendance_correction_requests(uuid, text, uuid, text, integer, integer);
CREATE OR REPLACE FUNCTION public.fn_get_attendance_correction_requests(
    p_school_id uuid,
    p_status text DEFAULT 'ALL'::text,
    p_class_id uuid DEFAULT NULL::uuid,
    p_search text DEFAULT ''::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 20,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_status TEXT;
    v_search TEXT;
    v_page INT;
    v_size INT;
    v_offset INT;
    v_summary JSONB;
    v_items JSONB := '[]'::JSONB;
    v_total INT := 0;
BEGIN
    v_status := UPPER(TRIM(COALESCE(NULLIF(p_status, ''), 'ALL')));
    v_search := LOWER(TRIM(COALESCE(p_search, '')));
    v_page := GREATEST(COALESCE(p_page, 1), 1);
    v_size := GREATEST(LEAST(COALESCE(p_page_size, 20), 100), 5);
    v_offset := (v_page - 1) * v_size;

    SELECT jsonb_build_object(
        'total', COUNT(*)::INT,
        'pending', COUNT(*) FILTER (WHERE UPPER(status) = 'PENDING')::INT,
        'approved', COUNT(*) FILTER (WHERE UPPER(status) = 'APPROVED')::INT,
        'rejected', COUNT(*) FILTER (WHERE UPPER(status) = 'REJECTED')::INT
    )
    INTO v_summary
    FROM public.attendance_correction_requests
    WHERE school_id = p_school_id;

    WITH filtered AS (
        SELECT
            cr.*,
            COALESCE(NULLIF(TRIM(p.full_name), ''), p.email, 'Student') AS student_name,
            p.email AS student_email,
            p.avatar_url AS student_avatar,
            COALESCE(ac.name, p.class, 'Class') AS class_name,
            COALESCE(asec.name, '') AS section_name,
            COALESCE(sca.roll_number::TEXT, p.roll_number::TEXT, '') AS roll_number,
            COALESCE(rev.full_name, '') AS reviewed_by_name
        FROM public.attendance_correction_requests cr
        JOIN public.profiles p ON p.id = cr.student_id
        LEFT JOIN public.student_class_assignments sca
            ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = COALESCE(cr.class_id, sca.class_id)
        LEFT JOIN public.academic_sections asec ON asec.id = COALESCE(cr.section_id, sca.section_id)
        LEFT JOIN public.profiles rev ON rev.id = cr.reviewed_by
        WHERE cr.school_id = p_school_id
          AND (v_status = 'ALL' OR UPPER(cr.status) = v_status)
          AND (p_class_id IS NULL OR COALESCE(cr.class_id, sca.class_id) = p_class_id)
          AND (
              v_search = ''
              OR LOWER(COALESCE(p.full_name, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(cr.request_code, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(cr.reason, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(cr.subject_name, '')) LIKE '%' || v_search || '%'
          )
    ),
    counted AS (
        SELECT COUNT(*)::INT AS cnt FROM filtered
    ),
    paged AS (
        SELECT f.* FROM filtered f
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'request_code' THEN LOWER(COALESCE(f.request_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'request_code' THEN LOWER(COALESCE(f.request_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'student_name' THEN LOWER(COALESCE(f.student_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'student_name' THEN LOWER(COALESCE(f.student_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'class_name' THEN LOWER(COALESCE(f.class_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'class_name' THEN LOWER(COALESCE(f.class_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(f.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(f.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'attendance_date' THEN f.attendance_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'attendance_date' THEN f.attendance_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN f.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN f.created_at END DESC NULLS LAST,
            CASE WHEN UPPER(f.status) = 'PENDING' THEN 0 ELSE 1 END ASC, f.created_at DESC
        LIMIT v_size OFFSET v_offset
    )
    SELECT
        COALESCE((SELECT cnt FROM counted), 0),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'id', r.id,
                    'request_code', r.request_code,
                    'student_id', r.student_id,
                    'student_name', r.student_name,
                    'student_email', r.student_email,
                    'student_avatar', r.student_avatar,
                    'class_id', r.class_id,
                    'class_name', r.class_name,
                    'section_name', r.section_name,
                    'roll_number', r.roll_number,
                    'attendance_date', TO_CHAR(r.attendance_date, 'YYYY-MM-DD'),
                    'formatted_date', TO_CHAR(r.attendance_date, 'DD Mon YYYY'),
                    'scope', r.scope,
                    'period_number', r.period_number,
                    'subject_id', r.subject_id,
                    'subject_name', COALESCE(r.subject_name, 'Full Day'),
                    'current_status', r.current_status,
                    'requested_status', r.requested_status,
                    'reason', r.reason,
                    'status', r.status,
                    'admin_remarks', COALESCE(r.admin_remarks, ''),
                    'reviewed_by_name', r.reviewed_by_name,
                    'reviewed_at', r.reviewed_at,
                    'created_at', r.created_at
                )
            ),
            '[]'::JSONB
        )
    INTO v_total, v_items
    FROM paged r;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'summary', COALESCE(v_summary, jsonb_build_object('total', 0, 'pending', 0, 'approved', 0, 'rejected', 0)),
            'requests', v_items,
            'total_count', v_total,
            'page', v_page,
            'page_size', v_size,
            'total_pages', CASE WHEN v_total > 0 THEN CEIL(v_total::NUMERIC / v_size)::INT ELSE 1 END
        )
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_get_daily_attendance_roster(uuid, date, uuid, uuid, character varying, integer, uuid, text, character varying, integer, integer, uuid);
CREATE OR REPLACE FUNCTION public.fn_get_daily_attendance_roster(
    p_school_id uuid,
    p_date date,
    p_class_id uuid,
    p_section_id uuid DEFAULT NULL::uuid,
    p_mode character varying DEFAULT 'ALL_DAY'::character varying,
    p_period_number integer DEFAULT NULL::integer,
    p_subject_id uuid DEFAULT NULL::uuid,
    p_search text DEFAULT ''::text,
    p_status_filter character varying DEFAULT 'ALL'::character varying,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_teacher_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'roll_number'::text,
    p_sort_dir text DEFAULT 'ASC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'roll_number');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_total_count INT := 0;
    v_offset INT;
    v_students JSONB;
    v_is_locked_all_day BOOLEAN := FALSE;
    v_locked_at TIMESTAMPTZ := NULL;
    v_locked_by_name TEXT := NULL;
    v_mode_norm VARCHAR := UPPER(COALESCE(p_mode, 'ALL_DAY'));
    v_schedules_json JSONB;
BEGIN
    v_offset := (p_page - 1) * p_page_size;

    SELECT COALESCE(public.fn_get_class_academic_periods_for_date(p_school_id, p_date, p_class_id, p_section_id)->'data'->'schedules', '[]'::JSONB)
    INTO v_schedules_json;

    SELECT
        COALESCE(BOOL_OR(a.is_locked), FALSE),
        MAX(a.locked_at),
        (
            SELECT p_sub.full_name
            FROM public.attendance_daily_records a2
            JOIN public.profiles p_sub ON p_sub.id = a2.locked_by
            WHERE a2.school_id = p_school_id
              AND a2.attendance_date = p_date
              AND a2.class_id = p_class_id
              AND (p_section_id IS NULL OR a2.section_id = p_section_id)
              AND a2.is_locked = TRUE
            LIMIT 1
        )
    INTO v_is_locked_all_day, v_locked_at, v_locked_by_name
    FROM public.attendance_daily_records a
    WHERE a.school_id = p_school_id
      AND a.attendance_date = p_date
      AND a.class_id = p_class_id
      AND (p_section_id IS NULL OR a.section_id = p_section_id);

    WITH eligible_students AS (
        SELECT DISTINCT ON (sca.student_id)
            sca.student_id,
            sca.roll_number,
            sca.class_id,
            sca.section_id,
            p.full_name,
            p.admission_number,
            p.email
        FROM public.student_class_assignments sca
        JOIN public.profiles p ON p.id = sca.student_id AND (p.status IS NULL OR p.status != 'Deleted')
        WHERE sca.school_id = p_school_id
          AND sca.status = 'ACTIVE'
          AND sca.class_id = p_class_id
          AND (p_section_id IS NULL OR sca.section_id = p_section_id)
          AND (
              p_teacher_id IS NULL
              OR EXISTS (
                  SELECT 1 FROM public.class_teacher_assignments cta
                  WHERE cta.teacher_id = p_teacher_id
                    AND cta.class_id = sca.class_id
                    AND (cta.section_id = sca.section_id OR cta.section_id IS NULL)
              )
          )
          AND (
              p_search = ''
              OR p.full_name ILIKE '%' || p_search || '%'
              OR p.email ILIKE '%' || p_search || '%'
              OR sca.roll_number ILIKE '%' || p_search || '%'
              OR p.admission_number ILIKE '%' || p_search || '%'
          )
    ),
    filtered_roster AS (
        SELECT es.student_id
        FROM eligible_students es
        LEFT JOIN public.attendance_daily_records adr ON adr.school_id = p_school_id
             AND adr.student_id = es.student_id
             AND adr.attendance_date = p_date
        LEFT JOIN LATERAL (
            SELECT * FROM public.attendance_period_records
            WHERE school_id = p_school_id
              AND student_id = es.student_id
              AND attendance_date = p_date
              AND (p_period_number IS NULL OR period_number = p_period_number)
              AND (p_subject_id IS NULL OR subject_id = p_subject_id)
            ORDER BY updated_at DESC
            LIMIT 1
        ) apr ON v_mode_norm != 'ALL_DAY'
        WHERE (
            p_status_filter = 'ALL'
            OR (v_mode_norm = 'ALL_DAY' AND UPPER(COALESCE(adr.status, 'NOT_MARKED')) = UPPER(p_status_filter))
            OR (v_mode_norm != 'ALL_DAY' AND UPPER(COALESCE(apr.status, CASE WHEN adr.is_locked = TRUE THEN adr.status ELSE 'NOT_MARKED' END)) = UPPER(p_status_filter))
        )
    )
    SELECT COUNT(*) INTO v_total_count FROM filtered_roster;

    WITH eligible_students AS (
        SELECT DISTINCT ON (sca.student_id)
            sca.student_id,
            sca.roll_number,
            p.admission_number,
            sca.class_id,
            sca.section_id,
            p.full_name,
            p.avatar_url,
            p.email
        FROM public.student_class_assignments sca
        JOIN public.profiles p ON p.id = sca.student_id AND (p.status IS NULL OR p.status != 'Deleted')
        WHERE sca.school_id = p_school_id
          AND sca.status = 'ACTIVE'
          AND sca.class_id = p_class_id
          AND (p_section_id IS NULL OR sca.section_id = p_section_id)
          AND (
              p_teacher_id IS NULL
              OR EXISTS (
                  SELECT 1 FROM public.class_teacher_assignments cta
                  WHERE cta.teacher_id = p_teacher_id
                    AND cta.class_id = sca.class_id
                    AND (cta.section_id = sca.section_id OR cta.section_id IS NULL)
              )
          )
          AND (
              p_search = ''
              OR p.full_name ILIKE '%' || p_search || '%'
              OR p.email ILIKE '%' || p_search || '%'
              OR sca.roll_number ILIKE '%' || p_search || '%'
              OR p.admission_number ILIKE '%' || p_search || '%'
          )
        ORDER BY sca.student_id, sca.assigned_at DESC NULLS LAST
    ),
    paginated_base AS (
        SELECT
            es.student_id,
            es.roll_number,
            es.admission_number,
            es.full_name,
            es.avatar_url,
            es.class_id,
            COALESCE(c.name, '') AS class_name,
            es.section_id,
            COALESCE(s.name, '') AS section_name,
            adr.id AS daily_record_id,
            adr.status AS daily_status,
            adr.remarks AS daily_remarks,
            COALESCE(adr.is_locked, FALSE) AS daily_is_locked,
            COALESCE(adr.is_all_day, FALSE) AS daily_is_all_day,
            COALESCE(adr.is_overridden, FALSE) AS daily_is_overridden,
            adr.override_reason AS daily_override_reason,
            adr.updated_at AS daily_updated_at,
            (SELECT prof.full_name FROM public.profiles prof WHERE prof.id = adr.updated_by) AS daily_updated_by_name,
            EXISTS (
                SELECT 1 FROM public.leave_applications la
                WHERE la.applicant_id = es.student_id
                  AND la.status = 'approved'
                  AND p_date BETWEEN la.start_date AND la.end_date
            ) AS has_approved_leave,
            (
                SELECT la.reason FROM public.leave_applications la
                WHERE la.applicant_id = es.student_id
                  AND la.status = 'approved'
                  AND p_date BETWEEN la.start_date AND la.end_date
                ORDER BY la.created_at DESC
                LIMIT 1
            ) AS leave_reason
        FROM eligible_students es
        LEFT JOIN public.academic_classes c ON c.id = es.class_id
        LEFT JOIN public.academic_sections s ON s.id = es.section_id
        LEFT JOIN public.attendance_daily_records adr ON adr.school_id = p_school_id
             AND adr.student_id = es.student_id
             AND adr.attendance_date = p_date
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'full_name' THEN LOWER(COALESCE(es.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'full_name' THEN LOWER(COALESCE(es.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'admission_number' THEN LOWER(COALESCE(es.admission_number, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'admission_number' THEN LOWER(COALESCE(es.admission_number, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(adr.status, 'NOT_MARKED')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(adr.status, 'NOT_MARKED')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'section_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'section_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'last_updated_at' THEN adr.updated_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'last_updated_at' THEN adr.updated_at END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'roll_number' THEN (CASE WHEN es.roll_number ~ '^[0-9]+$' THEN es.roll_number::INT ELSE 999999 END) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'roll_number' THEN (CASE WHEN es.roll_number ~ '^[0-9]+$' THEN es.roll_number::INT ELSE 999999 END) END DESC NULLS LAST,
            CASE WHEN es.roll_number ~ '^[0-9]+$' THEN es.roll_number::INT ELSE 9999 END ASC,
            es.full_name ASC
        LIMIT p_page_size
        OFFSET v_offset
    ),
    student_periods_computed AS (
        SELECT
            pb.*,
            (
                SELECT COALESCE(
                    jsonb_agg(
                        jsonb_build_object(
                            'period_number', COALESCE((s_elem->>'section_period_number')::INT, (s_elem->>'period_number')::INT),
                            'period_label', COALESCE(s_elem->>'section_period_label', s_elem->>'period_label', 'P' || (s_elem->>'period_number')),
                            'subject_id', s_elem->>'subject_id',
                            'subject_name', s_elem->>'subject_name',
                            'subject_code', s_elem->>'subject_code',
                            'subject_color', s_elem->>'subject_color',
                            'schedule_id', s_elem->>'schedule_id',
                            'section_id', s_elem->>'section_id',
                            'section_name', s_elem->>'section_name',
                            'time_range', s_elem->>'time_range',
                            'teacher_name', s_elem->>'teacher_name',
                            'teacher_avatar', s_elem->>'teacher_avatar',
                            'status', CASE
                                WHEN apr.id IS NOT NULL THEN UPPER(apr.status)
                                WHEN pb.daily_is_overridden = TRUE AND pb.daily_status IS NOT NULL THEN UPPER(pb.daily_status)
                                WHEN pb.has_approved_leave = TRUE THEN 'ON_LEAVE'
                                WHEN pb.daily_is_locked = TRUE AND pb.daily_is_all_day = TRUE THEN UPPER(pb.daily_status)
                                ELSE 'NOT_MARKED'
                            END,
                            'remarks', CASE
                                WHEN apr.id IS NOT NULL THEN COALESCE(apr.remarks, '')
                                WHEN pb.daily_is_overridden = TRUE THEN COALESCE(pb.daily_remarks, '')
                                WHEN pb.has_approved_leave = TRUE THEN COALESCE(pb.leave_reason, 'Approved Leave')
                                WHEN pb.daily_is_locked = TRUE AND pb.daily_is_all_day = TRUE THEN COALESCE(pb.daily_remarks, '')
                                ELSE ''
                            END,
                            'is_locked', (COALESCE(apr.is_locked, FALSE) OR (apr.id IS NULL AND pb.daily_is_locked AND pb.daily_is_all_day) OR pb.has_approved_leave),
                            'locked_by_all_day', (COALESCE(apr.locked_by_all_day, FALSE) OR (apr.id IS NULL AND (pb.daily_is_locked AND pb.daily_is_all_day) OR pb.has_approved_leave)),
                            'is_overridden', (COALESCE(apr.is_overridden, FALSE) OR pb.daily_is_overridden),
                            'override_reason', COALESCE(apr.override_reason, pb.daily_override_reason),
                            'last_updated_at', COALESCE(apr.updated_at, pb.daily_updated_at),
                            'updated_by_name', COALESCE(
                                (SELECT prof.full_name FROM public.profiles prof WHERE prof.id = apr.updated_by),
                                pb.daily_updated_by_name
                            )
                        ) ORDER BY COALESCE((s_elem->>'section_period_number')::INT, (s_elem->>'period_number')::INT) ASC
                    ),
                    '[]'::JSONB
                )
                FROM jsonb_array_elements(v_schedules_json) s_elem
                LEFT JOIN LATERAL (
                    SELECT * FROM public.attendance_period_records a
                    WHERE a.school_id = p_school_id
                      AND a.student_id = pb.student_id
                      AND a.attendance_date = p_date
                      AND (
                          (s_elem->>'schedule_id' IS NOT NULL AND a.schedule_id = (s_elem->>'schedule_id')::UUID)
                          OR (s_elem->>'subject_id' IS NOT NULL AND a.subject_id = (s_elem->>'subject_id')::UUID)
                          OR a.period_number = COALESCE((s_elem->>'section_period_number')::INT, (s_elem->>'period_number')::INT)
                      )
                    ORDER BY a.updated_at DESC
                    LIMIT 1
                ) apr ON TRUE
                WHERE (
                    s_elem->>'section_id' IS NULL
                    OR pb.section_id IS NULL
                    OR (s_elem->>'section_id')::UUID = pb.section_id
                )
            ) AS periods_list
        FROM paginated_base pb
    ),
    student_enriched AS (
        SELECT
            sp.*,
            (SELECT COUNT(*) FROM jsonb_array_elements(sp.periods_list)) AS total_periods,
            (SELECT COUNT(*) FROM jsonb_array_elements(sp.periods_list) p WHERE p->>'status' NOT IN ('NOT_MARKED', 'RESET', '')) AS marked_periods,
            (SELECT COUNT(*) FROM jsonb_array_elements(sp.periods_list) p WHERE p->>'status' = 'PRESENT') AS present_count,
            (SELECT COUNT(*) FROM jsonb_array_elements(sp.periods_list) p WHERE p->>'status' = 'ABSENT') AS absent_count,
            (SELECT COUNT(*) FROM jsonb_array_elements(sp.periods_list) p WHERE p->>'status' = 'LATE') AS late_count,
            (SELECT COUNT(*) FROM jsonb_array_elements(sp.periods_list) p WHERE p->>'status' = 'ON_LEAVE') AS on_leave_count,
            (SELECT COUNT(*) FROM jsonb_array_elements(sp.periods_list) p WHERE p->>'status' = 'HALF_DAY') AS half_day_count
        FROM student_periods_computed sp
    ),
    final_roster AS (
        SELECT
            se.student_id,
            se.roll_number,
            se.admission_number,
            se.full_name,
            se.avatar_url,
            se.class_id,
            se.class_name,
            se.section_id,
            se.section_name,
            se.daily_record_id AS attendance_record_id,
            CASE
                WHEN se.daily_is_overridden = TRUE AND se.daily_status IS NOT NULL THEN se.daily_status
                WHEN se.has_approved_leave = TRUE AND se.marked_periods = 0 THEN 'ON_LEAVE'
                WHEN se.total_periods > 0 AND se.marked_periods > 0 THEN
                    public.fn_calculate_composite_attendance_status(
                        se.total_periods, se.present_count, se.absent_count, se.late_count, se.on_leave_count, se.half_day_count, se.marked_periods
                    )
                WHEN se.daily_is_locked = TRUE AND se.daily_status IS NOT NULL THEN se.daily_status
                WHEN se.has_approved_leave = TRUE THEN 'ON_LEAVE'
                ELSE COALESCE(se.daily_status, 'NOT_MARKED')
            END AS status,
            CASE
                WHEN se.daily_remarks IS NOT NULL AND se.daily_remarks != '' THEN se.daily_remarks
                WHEN se.has_approved_leave = TRUE THEN COALESCE(se.leave_reason, 'Approved Leave')
                ELSE ''
            END AS remarks,
            (se.daily_is_locked OR se.has_approved_leave) AS is_locked,
            (se.daily_is_locked OR se.has_approved_leave) AS locked_by_all_day,
            se.daily_is_overridden AS is_overridden,
            se.daily_override_reason AS override_reason,
            se.has_approved_leave,
            se.leave_reason,
            se.daily_updated_at AS last_updated_at,
            se.daily_updated_by_name AS updated_by_name,
            se.periods_list AS periods,
            jsonb_build_object(
                'total_periods', se.total_periods,
                'marked_periods', se.marked_periods,
                'not_marked_count', (se.total_periods - se.marked_periods),
                'present_count', se.present_count,
                'absent_count', se.absent_count,
                'late_count', se.late_count,
                'on_leave_count', se.on_leave_count,
                'half_day_count', se.half_day_count
            ) AS periods_summary
        FROM student_enriched se
    )
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', student_id,
                'student_id', student_id,
                'roll_number', roll_number,
                'admission_number', admission_number,
                'full_name', full_name,
                'avatar_url', avatar_url,
                'class_id', class_id,
                'class_name', class_name,
                'section_id', section_id,
                'section_name', section_name,
                'attendance_record_id', attendance_record_id,
                'status', status,
                'remarks', remarks,
                'is_locked', is_locked,
                'locked_by_all_day', locked_by_all_day,
                'is_overridden', is_overridden,
                'override_reason', override_reason,
                'has_approved_leave', has_approved_leave,
                'leave_reason', leave_reason,
                'last_updated_at', last_updated_at,
                'updated_by_name', updated_by_name,
                'periods', periods,
                'periods_summary', periods_summary
            ) ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'full_name' THEN LOWER(COALESCE(full_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'full_name' THEN LOWER(COALESCE(full_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'admission_number' THEN LOWER(COALESCE(admission_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'admission_number' THEN LOWER(COALESCE(admission_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(status, 'NOT_MARKED')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(status, 'NOT_MARKED')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'section_name' THEN LOWER(COALESCE(section_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'section_name' THEN LOWER(COALESCE(section_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'last_updated_at' THEN last_updated_at END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'last_updated_at' THEN last_updated_at END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'roll_number' THEN (CASE WHEN roll_number ~ '^[0-9]+$' THEN roll_number::INT ELSE 999999 END) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'roll_number' THEN (CASE WHEN roll_number ~ '^[0-9]+$' THEN roll_number::INT ELSE 999999 END) END DESC NULLS LAST,
                CASE WHEN roll_number ~ '^[0-9]+$' THEN roll_number::INT ELSE 9999 END ASC,
                full_name ASC
        ),
        '[]'::JSONB
    ) INTO v_students
    FROM final_roster;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'students', v_students,
            'total_count', v_total_count,
            'page', p_page,
            'page_size', p_page_size,
            'total_pages', CEIL(v_total_count::NUMERIC / GREATEST(p_page_size, 1)),
            'is_locked_all_day', v_is_locked_all_day,
            'locked_at', v_locked_at,
            'locked_by_name', v_locked_by_name,
            'schedules', v_schedules_json
        )
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_get_leave_dashboard_and_requests(uuid, uuid, character varying, character varying, character varying, character varying, character varying, date, date, integer, integer, uuid, character varying);
CREATE OR REPLACE FUNCTION public.fn_get_leave_dashboard_and_requests(
    p_school_id uuid,
    p_user_id uuid,
    p_user_type character varying DEFAULT 'ALL'::character varying,
    p_department character varying DEFAULT 'ALL'::character varying,
    p_status character varying DEFAULT 'ALL'::character varying,
    p_leave_type character varying DEFAULT 'ALL'::character varying,
    p_search character varying DEFAULT ''::character varying,
    p_from_date date DEFAULT NULL::date,
    p_to_date date DEFAULT NULL::date,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_manager_id uuid DEFAULT NULL::uuid,
    p_academic_year character varying DEFAULT NULL::character varying,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_user_role VARCHAR;
    v_kpi JSONB;
    v_requests JSONB;
    v_balance_summary JSONB;
    v_upcoming JSONB;
    v_total_requests INT := 0;
    v_offset INT;
    v_search_pattern TEXT;
    v_acad_year VARCHAR;
BEGIN
    IF p_academic_year IS NOT NULL AND UPPER(TRIM(p_academic_year)) <> 'ALL' AND TRIM(p_academic_year) <> '' THEN
        v_acad_year := public.fn_normalize_academic_year(p_academic_year);
    ELSE
        v_acad_year := public.fn_resolve_academic_year(CURRENT_DATE, p_school_id);
    END IF;

    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'data', jsonb_build_object(
                'academic_year', v_acad_year,
                'kpi', '{}'::jsonb, 'balance_summary', '[]'::jsonb, 'requests', '[]'::jsonb, 'upcoming_leaves', '[]'::jsonb,
                'page', GREATEST(p_page, 1), 'page_size', GREATEST(p_page_size, 1), 'total_count', 0, 'total_pages', 1,
                'pagination', jsonb_build_object('page', GREATEST(p_page, 1), 'page_size', GREATEST(p_page_size, 1), 'total_count', 0, 'total_pages', 1)
            )
        );
    END IF;

    v_offset := GREATEST(0, (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1));
    v_search_pattern := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';
    SELECT LOWER(COALESCE(role, 'staff')) INTO v_user_role FROM public.profiles WHERE id = p_user_id LIMIT 1;

    SELECT jsonb_build_object(
        'total_requests', COUNT(*),
        'approved_leaves', COUNT(*) FILTER (WHERE LOWER(la.status) = 'approved'),
        'pending_requests', COUNT(*) FILTER (WHERE LOWER(la.status) = 'pending'),
        'rejected_leaves', COUNT(*) FILTER (WHERE LOWER(la.status) = 'rejected'),
        'cancelled_leaves', COUNT(*) FILTER (WHERE LOWER(la.status) = 'cancelled'),
        'approved_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(la.status) = 'approved')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'pending_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(la.status) = 'pending')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'rejected_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(la.status) = 'rejected')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'cancelled_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(la.status) = 'cancelled')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1)
    )
    INTO v_kpi
    FROM public.leave_applications la
    JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
    WHERE la.school_id = p_school_id
      AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
      AND (p_user_type = 'ALL' OR UPPER(COALESCE(la.applicant_role, p.role)) = UPPER(p_user_type))
      AND (p_department = 'ALL' OR UPPER(COALESCE(p.department, 'General')) = UPPER(p_department))
      AND (p_manager_id IS NULL OR p.manager_id = p_manager_id OR la.applicant_id = p_manager_id);

    SELECT COALESCE(jsonb_agg(b), '[]'::jsonb)
    INTO v_balance_summary
    FROM (
        SELECT DISTINCT ON (LOWER(lt.code))
            lt.id AS leave_type_id, lt.name AS leave_type_name, lt.code AS leave_type_code,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex, lt.applicable_roles, v_acad_year AS academic_year,
            COALESCE(lb.allocated_days, lt.annual_entitlement, 12.0) AS allocated_days,
            COALESCE((SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0)) FROM public.leave_applications la WHERE la.school_id = p_school_id AND la.applicant_id = p_user_id AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name)) AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year AND LOWER(la.status) = 'approved'), lb.used_days, 0.0) AS used_days,
            COALESCE((SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0)) FROM public.leave_applications la WHERE la.school_id = p_school_id AND la.applicant_id = p_user_id AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name)) AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year AND LOWER(la.status) = 'pending'), lb.pending_days, 0.0) AS pending_days,
            GREATEST(0.0, (COALESCE(lb.allocated_days, lt.annual_entitlement, 12.0) + COALESCE(lb.carried_forward_days, 0.0)) - COALESCE((SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0)) FROM public.leave_applications la WHERE la.school_id = p_school_id AND la.applicant_id = p_user_id AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name)) AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year AND LOWER(la.status) = 'approved'), lb.used_days, 0.0) - COALESCE((SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0)) FROM public.leave_applications la WHERE la.school_id = p_school_id AND la.applicant_id = p_user_id AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name)) AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year AND LOWER(la.status) = 'pending'), lb.pending_days, 0.0)) AS available_days
        FROM public.leave_types lt
        LEFT JOIN public.leave_balances lb ON lb.leave_type_id = lt.id AND lb.user_id = p_user_id AND lb.school_id = p_school_id AND public.fn_normalize_academic_year(lb.academic_year) = v_acad_year
        WHERE lt.is_active = TRUE AND (lt.school_id = p_school_id OR lt.school_id IS NULL)
          AND (lt.applicable_roles IS NULL OR array_length(lt.applicable_roles, 1) IS NULL OR array_length(lt.applicable_roles, 1) = 0 OR 'all' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r)) OR v_user_role = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r)) OR (v_user_role IN ('super_admin', 'admin', 'director', 'principal', 'hr') AND 'staff' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r))))
        ORDER BY LOWER(lt.code), (lt.school_id = p_school_id) DESC, lt.name ASC
    ) b;

    WITH filtered AS (
        SELECT
            la.id, la.request_code, la.applicant_id, p.full_name AS applicant_name, p.avatar_url,
            COALESCE(p.employee_id, SUBSTRING(p.id::TEXT FROM 1 FOR 8)) AS employee_id,
            COALESCE(p.department, 'General') AS department,
            COALESCE(la.applicant_role, p.role) AS applicant_role, COALESCE(la.applicant_role, p.role) AS role,
            la.leave_type_id, COALESCE(lt.name, la.leave_type) AS leave_type,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex, COALESCE(lt.color_hex, '#4F46E5') AS leave_type_color,
            la.start_date, la.end_date,
            COALESCE(la.billable_days, la.duration_days, 1.0) AS billable_days,
            COALESCE(la.billable_days, la.duration_days, 1.0) AS days_count,
            la.duration_days, la.half_day_type, la.reason, la.status, la.attachment_url, la.contact_number,
            la.created_at, la.applied_at, la.approved_at, la.remarks, ap.full_name AS approved_by_name
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type)) AND (lt2.school_id = p_school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id = p_school_id) DESC LIMIT 1
        ) lt ON TRUE
        LEFT JOIN public.profiles ap ON ap.id = la.approved_by
        WHERE la.school_id = p_school_id
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
          AND (p_user_type = 'ALL' OR UPPER(COALESCE(la.applicant_role, p.role)) = UPPER(p_user_type))
          AND (p_department = 'ALL' OR UPPER(COALESCE(p.department, 'General')) = UPPER(p_department))
          AND (p_status = 'ALL' OR LOWER(la.status) = LOWER(p_status))
          AND (p_leave_type = 'ALL' OR UPPER(la.leave_type) = UPPER(p_leave_type) OR (la.leave_type_id IS NOT NULL AND la.leave_type_id::TEXT = p_leave_type))
          AND (p_from_date IS NULL OR la.start_date >= p_from_date)
          AND (p_to_date IS NULL OR la.end_date <= p_to_date)
          AND (p_manager_id IS NULL OR p.manager_id = p_manager_id OR la.applicant_id = p_manager_id)
          AND (p_search IS NULL OR TRIM(p_search) = '' OR LOWER(COALESCE(la.request_code, '')) LIKE v_search_pattern OR LOWER(COALESCE(p.full_name, '')) LIKE v_search_pattern OR LOWER(COALESCE(p.employee_id, '')) LIKE v_search_pattern OR LOWER(COALESCE(la.leave_type, '')) LIKE v_search_pattern OR LOWER(COALESCE(la.reason, '')) LIKE v_search_pattern)
    ),
    paged AS (
        SELECT * FROM filtered
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'request_code' THEN LOWER(COALESCE(request_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'request_code' THEN LOWER(COALESCE(request_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'applicant_name' THEN LOWER(COALESCE(applicant_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'applicant_name' THEN LOWER(COALESCE(applicant_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'department' THEN LOWER(COALESCE(department, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'department' THEN LOWER(COALESCE(department, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'leave_type' THEN LOWER(COALESCE(leave_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'leave_type' THEN LOWER(COALESCE(leave_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('days_count', 'billable_days') THEN COALESCE(days_count, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('days_count', 'billable_days') THEN COALESCE(days_count, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'start_date' THEN start_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'start_date' THEN start_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN created_at END DESC NULLS LAST,
            created_at DESC
        LIMIT GREATEST(p_page_size, 1) OFFSET v_offset
    )
    SELECT
        (SELECT COUNT(*)::INT FROM filtered),
        COALESCE((SELECT jsonb_agg(row_to_json(pg)) FROM paged pg), '[]'::jsonb)
    INTO v_total_requests, v_requests;

    SELECT COALESCE(jsonb_agg(u), '[]'::jsonb)
    INTO v_upcoming
    FROM (
        SELECT
            la.id, la.applicant_id, p.full_name AS employee_name, p.full_name AS applicant_name, p.avatar_url,
            COALESCE(p.employee_id, SUBSTRING(p.id::TEXT FROM 1 FOR 8)) AS employee_id, COALESCE(p.department, 'General') AS department,
            COALESCE(lt.name, la.leave_type) AS leave_type, COALESCE(lt.color_hex, '#4F46E5') AS color_hex,
            la.start_date, la.end_date,
            CASE
                WHEN la.start_date = la.end_date THEN TO_CHAR(la.start_date, 'DD Mon')
                WHEN TO_CHAR(la.start_date, 'Mon') = TO_CHAR(la.end_date, 'Mon') THEN TO_CHAR(la.start_date, 'DD') || ' - ' || TO_CHAR(la.end_date, 'DD Mon')
                ELSE TO_CHAR(la.start_date, 'DD Mon') || ' - ' || TO_CHAR(la.end_date, 'DD Mon')
            END AS date_range_formatted,
            COALESCE(la.billable_days, la.duration_days, 1.0) AS billable_days, la.status
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type)) AND (lt2.school_id = p_school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id = p_school_id) DESC LIMIT 1
        ) lt ON TRUE
        WHERE la.school_id = p_school_id AND LOWER(la.status) = 'approved' AND la.start_date >= CURRENT_DATE AND la.start_date <= (CURRENT_DATE + INTERVAL '30 days')
          AND (p_manager_id IS NULL OR p.manager_id = p_manager_id OR la.applicant_id = p_manager_id)
        ORDER BY la.start_date ASC
        LIMIT 10
    ) u;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'academic_year', v_acad_year,
            'kpi', COALESCE(v_kpi, '{}'::jsonb),
            'balance_summary', COALESCE(v_balance_summary, '[]'::jsonb),
            'requests', COALESCE(v_requests, '[]'::jsonb),
            'upcoming_leaves', COALESCE(v_upcoming, '[]'::jsonb),
            'page', GREATEST(p_page, 1),
            'page_size', GREATEST(p_page_size, 1),
            'total_count', v_total_requests,
            'total_pages', GREATEST(1, CEIL(GREATEST(v_total_requests, 1)::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC)),
            'pagination', jsonb_build_object('page', GREATEST(p_page, 1), 'page_size', GREATEST(p_page_size, 1), 'total_count', v_total_requests, 'total_pages', GREATEST(1, CEIL(GREATEST(v_total_requests, 1)::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC)))
        )
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_get_student_leave_dashboard(uuid, character varying, character varying, character varying, character varying, character varying, date, date, integer, integer, character varying);
CREATE OR REPLACE FUNCTION public.fn_get_student_leave_dashboard(
    p_school_id uuid,
    p_class_filter character varying DEFAULT 'ALL'::character varying,
    p_section_filter character varying DEFAULT 'ALL'::character varying,
    p_status character varying DEFAULT 'ALL'::character varying,
    p_leave_type character varying DEFAULT 'ALL'::character varying,
    p_search character varying DEFAULT ''::character varying,
    p_from_date date DEFAULT NULL::date,
    p_to_date date DEFAULT NULL::date,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_academic_year character varying DEFAULT NULL::character varying,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_acad_year VARCHAR;
    v_offset INT;
    v_search_pattern TEXT;
    v_kpi JSONB;
    v_requests JSONB;
    v_class_breakdown JSONB;
    v_upcoming JSONB;
    v_available_classes JSONB;
    v_available_sections JSONB;
    v_total_requests INT := 0;
BEGIN
    IF p_academic_year IS NOT NULL AND UPPER(TRIM(p_academic_year)) <> 'ALL' AND TRIM(p_academic_year) <> '' THEN
        v_acad_year := public.fn_normalize_academic_year(p_academic_year);
    ELSE
        v_acad_year := NULL;
    END IF;

    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'data', jsonb_build_object(
                'academic_year', public.fn_resolve_academic_year(CURRENT_DATE, NULL),
                'kpi', '{}'::jsonb, 'requests', '[]'::jsonb, 'class_breakdown', '[]'::jsonb, 'upcoming_leaves', '[]'::jsonb,
                'available_classes', '[]'::jsonb, 'available_sections', '[]'::jsonb,
                'page', 1, 'page_size', GREATEST(p_page_size, 1), 'total_count', 0, 'total_pages', 1
            )
        );
    END IF;

    v_offset := GREATEST(0, (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1));
    v_search_pattern := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';

    WITH student_apps AS (
        SELECT
            la.id, la.applicant_id, la.status, la.start_date, la.end_date,
            COALESCE(ac.id::TEXT, '') AS class_id_str,
            COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS resolved_class_name,
            COALESCE(asec.id::TEXT, '') AS section_id_str,
            COALESCE(asec.name, '—') AS resolved_section_name
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT sca.class_id, sca.section_id, sca.roll_number FROM public.student_class_assignments sca
            WHERE sca.student_id = p.id AND sca.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca.status, 'active')) = 'active') DESC, sca.assigned_at DESC NULLS LAST LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id AND asec.school_id = p_school_id
        WHERE la.school_id = p_school_id AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student'
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
    ),
    scoped_apps AS (
        SELECT * FROM student_apps sa
        WHERE (UPPER(COALESCE(p_class_filter, 'ALL')) = 'ALL' OR sa.class_id_str = p_class_filter OR LOWER(sa.resolved_class_name) = LOWER(p_class_filter))
          AND (UPPER(COALESCE(p_section_filter, 'ALL')) = 'ALL' OR sa.section_id_str = p_section_filter OR LOWER(sa.resolved_section_name) = LOWER(p_section_filter))
    )
    SELECT jsonb_build_object(
        'total_requests', COUNT(*),
        'approved_leaves', COUNT(*) FILTER (WHERE LOWER(status) = 'approved'),
        'pending_requests', COUNT(*) FILTER (WHERE LOWER(status) = 'pending'),
        'rejected_leaves', COUNT(*) FILTER (WHERE LOWER(status) = 'rejected'),
        'cancelled_leaves', COUNT(*) FILTER (WHERE LOWER(status) = 'cancelled'),
        'on_leave_today', COUNT(DISTINCT applicant_id) FILTER (WHERE LOWER(status) = 'approved' AND CURRENT_DATE BETWEEN start_date AND end_date),
        'approved_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(status) = 'approved')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'pending_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(status) = 'pending')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'rejected_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(status) = 'rejected')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'cancelled_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(status) = 'cancelled')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1)
    )
    INTO v_kpi
    FROM scoped_apps;

    WITH class_stats AS (
        SELECT
            COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
            COUNT(*)::INT AS total_requests,
            COUNT(*) FILTER (WHERE LOWER(la.status) = 'pending')::INT AS pending_count,
            COUNT(*) FILTER (WHERE LOWER(la.status) = 'approved')::INT AS approved_count
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT sca.class_id FROM public.student_class_assignments sca WHERE sca.student_id = p.id AND sca.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca.status, 'active')) = 'active') DESC, sca.assigned_at DESC NULLS LAST LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        WHERE la.school_id = p_school_id AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student'
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
        GROUP BY COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned')
        ORDER BY COUNT(*) DESC, class_name ASC LIMIT 8
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(cs)), '[]'::jsonb) INTO v_class_breakdown FROM class_stats cs;

    WITH filtered_apps AS (
        SELECT
            la.id,
            COALESCE(NULLIF(la.request_code, ''), 'LV-' || UPPER(SUBSTRING(la.id::TEXT FROM 1 FOR 6))) AS request_code,
            la.applicant_id, p.full_name AS student_name, p.full_name AS applicant_name, p.avatar_url,
            COALESCE(NULLIF(TRIM(sca.roll_number), ''), p.roll_number::TEXT, '') AS roll_number,
            COALESCE(p.admission_number, '') AS admission_number,
            COALESCE(ac.id::TEXT, '') AS class_id, COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
            COALESCE(asec.id::TEXT, '') AS section_id, COALESCE(asec.name, '—') AS section_name,
            COALESCE(NULLIF(TRIM(la.contact_number), ''), NULLIF(TRIM(p.guardian_phone), ''), NULLIF(TRIM(p.father_phone), ''), NULLIF(TRIM(p.mother_phone), ''), p.phone, '') AS guardian_phone,
            p.email AS student_email, 'student'::TEXT AS applicant_role, la.leave_type_id,
            COALESCE(lt.name, la.leave_type) AS leave_type,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex, COALESCE(lt.color_hex, '#4F46E5') AS leave_type_color,
            la.start_date, la.end_date,
            COALESCE(la.billable_days, la.duration_days::NUMERIC(5, 1), CASE WHEN la.half_day_type IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5 ELSE GREATEST(1, (la.end_date - la.start_date + 1))::NUMERIC(5, 1) END) AS billable_days,
            COALESCE(la.billable_days, la.duration_days::NUMERIC(5, 1), CASE WHEN la.half_day_type IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5 ELSE GREATEST(1, (la.end_date - la.start_date + 1))::NUMERIC(5, 1) END) AS days_count,
            GREATEST(1, (la.end_date - la.start_date + 1))::INT AS total_calendar_days,
            COALESCE(la.holidays_count, 0) AS holidays_count, COALESCE(la.overlap_days_count, 0) AS overlap_days_count,
            COALESCE(la.half_day_type, 'FULL_DAY') AS half_day_type, la.reason,
            LOWER(COALESCE(la.status, 'pending')) AS status, la.attachment_url, la.contact_number, la.remarks, la.rejection_reason,
            COALESCE(ap.full_name, rev.full_name) AS approved_by_name, COALESCE(la.applied_at, la.created_at) AS applied_at,
            la.created_at, la.approved_at
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT sca2.class_id, sca2.section_id, sca2.roll_number FROM public.student_class_assignments sca2
            WHERE sca2.student_id = p.id AND sca2.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id AND asec.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type)) AND (lt2.school_id = p_school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id = p_school_id) DESC LIMIT 1
        ) lt ON TRUE
        LEFT JOIN public.profiles ap ON ap.id = la.approved_by
        LEFT JOIN public.profiles rev ON rev.id = la.reviewed_by
        WHERE la.school_id = p_school_id AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student'
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
          AND (UPPER(COALESCE(p_class_filter, 'ALL')) = 'ALL' OR COALESCE(ac.id::TEXT, '') = p_class_filter OR LOWER(COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned')) = LOWER(p_class_filter))
          AND (UPPER(COALESCE(p_section_filter, 'ALL')) = 'ALL' OR COALESCE(asec.id::TEXT, '') = p_section_filter OR LOWER(COALESCE(asec.name, '—')) = LOWER(p_section_filter))
          AND (UPPER(COALESCE(p_status, 'ALL')) = 'ALL' OR LOWER(la.status) = LOWER(p_status))
          AND (UPPER(COALESCE(p_leave_type, 'ALL')) = 'ALL' OR UPPER(COALESCE(lt.name, la.leave_type)) = UPPER(p_leave_type) OR UPPER(la.leave_type) = UPPER(p_leave_type) OR (la.leave_type_id IS NOT NULL AND la.leave_type_id::TEXT = p_leave_type))
          AND (p_from_date IS NULL OR la.end_date >= p_from_date)
          AND (p_to_date IS NULL OR la.start_date <= p_to_date)
          AND (p_search IS NULL OR TRIM(p_search) = '' OR LOWER(COALESCE(la.request_code, '')) LIKE v_search_pattern OR LOWER(COALESCE(p.full_name, '')) LIKE v_search_pattern OR LOWER(COALESCE(p.admission_number, '')) LIKE v_search_pattern OR LOWER(COALESCE(sca.roll_number, p.roll_number::TEXT, '')) LIKE v_search_pattern OR LOWER(COALESCE(ac.name, p.class, '')) LIKE v_search_pattern OR LOWER(COALESCE(la.leave_type, '')) LIKE v_search_pattern OR LOWER(COALESCE(la.reason, '')) LIKE v_search_pattern)
    ),
    paged_apps AS (
        SELECT * FROM filtered_apps
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'request_code' THEN LOWER(COALESCE(request_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'request_code' THEN LOWER(COALESCE(request_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('student_name', 'applicant_name') THEN LOWER(COALESCE(student_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('student_name', 'applicant_name') THEN LOWER(COALESCE(student_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'class_name' THEN LOWER(COALESCE(class_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'class_name' THEN LOWER(COALESCE(class_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'leave_type' THEN LOWER(COALESCE(leave_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'leave_type' THEN LOWER(COALESCE(leave_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('days_count', 'billable_days') THEN COALESCE(days_count, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('days_count', 'billable_days') THEN COALESCE(days_count, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'start_date' THEN start_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'start_date' THEN start_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN created_at END DESC NULLS LAST,
            CASE WHEN LOWER(status) = 'pending' THEN 0 ELSE 1 END ASC, created_at DESC
        LIMIT GREATEST(p_page_size, 1) OFFSET v_offset
    )
    SELECT
        (SELECT COUNT(*)::INT FROM filtered_apps),
        COALESCE((SELECT jsonb_agg(to_jsonb(pa)) FROM paged_apps pa), '[]'::jsonb)
    INTO v_total_requests, v_requests;

    SELECT COALESCE(jsonb_agg(u), '[]'::jsonb)
    INTO v_upcoming
    FROM (
        SELECT la.id, la.applicant_id, p.full_name AS student_name, p.full_name AS applicant_name, p.avatar_url,
               COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name, COALESCE(asec.name, '—') AS section_name,
               COALESCE(lt.name, la.leave_type) AS leave_type, COALESCE(lt.color_hex, '#4F46E5') AS color_hex,
               la.start_date, la.end_date, (CURRENT_DATE BETWEEN la.start_date AND la.end_date) AS is_on_leave_today,
               CASE WHEN la.start_date = la.end_date THEN TO_CHAR(la.start_date, 'DD Mon') WHEN TO_CHAR(la.start_date, 'Mon') = TO_CHAR(la.end_date, 'Mon') THEN TO_CHAR(la.start_date, 'DD') || ' - ' || TO_CHAR(la.end_date, 'DD Mon') ELSE TO_CHAR(la.start_date, 'DD Mon') || ' - ' || TO_CHAR(la.end_date, 'DD Mon') END AS date_range_formatted,
               COALESCE(la.billable_days, la.duration_days::NUMERIC(5,1), 1.0) AS billable_days, la.status
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (SELECT sca2.class_id, sca2.section_id FROM public.student_class_assignments sca2 WHERE sca2.student_id = p.id AND sca2.school_id = p_school_id ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST LIMIT 1) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id AND asec.school_id = p_school_id
        LEFT JOIN LATERAL (SELECT lt2.name, lt2.color_hex FROM public.leave_types lt2 WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type)) AND (lt2.school_id = p_school_id OR lt2.school_id IS NULL) ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id = p_school_id) DESC LIMIT 1) lt ON TRUE
        WHERE la.school_id = p_school_id AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student' AND LOWER(la.status) = 'approved'
          AND la.end_date >= CURRENT_DATE AND la.start_date <= (CURRENT_DATE + INTERVAL '30 days')
        ORDER BY (CURRENT_DATE BETWEEN la.start_date AND la.end_date) DESC, la.start_date ASC LIMIT 10
    ) u;

    SELECT COALESCE(jsonb_agg(to_jsonb(c) ORDER BY c.display_order ASC, c.name ASC), '[]'::jsonb) INTO v_available_classes
    FROM (SELECT ac.id::TEXT AS id, ac.name, COALESCE(ac.display_order, 999) AS display_order FROM public.academic_classes ac WHERE ac.school_id = p_school_id AND ac.deleted_at IS NULL AND UPPER(COALESCE(ac.status, 'ACTIVE')) = 'ACTIVE') c;

    SELECT COALESCE(jsonb_agg(to_jsonb(s) ORDER BY s.display_order ASC, s.name ASC), '[]'::jsonb) INTO v_available_sections
    FROM (SELECT asec.id::TEXT AS id, asec.name, asec.class_id::TEXT AS class_id, COALESCE(asec.display_order, 999) AS display_order FROM public.academic_sections asec WHERE asec.school_id = p_school_id AND asec.deleted_at IS NULL AND UPPER(COALESCE(asec.status, 'ACTIVE')) = 'ACTIVE') s;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'academic_year', COALESCE(v_acad_year, public.fn_resolve_academic_year(CURRENT_DATE, p_school_id)),
            'kpi', COALESCE(v_kpi, '{}'::jsonb), 'requests', COALESCE(v_requests, '[]'::jsonb),
            'class_breakdown', COALESCE(v_class_breakdown, '[]'::jsonb), 'upcoming_leaves', COALESCE(v_upcoming, '[]'::jsonb),
            'available_classes', COALESCE(v_available_classes, '[]'::jsonb), 'available_sections', COALESCE(v_available_sections, '[]'::jsonb),
            'page', GREATEST(p_page, 1), 'page_size', GREATEST(p_page_size, 1), 'total_count', v_total_requests,
            'total_pages', GREATEST(1, CEIL(GREATEST(v_total_requests, 1)::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC))
        )
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_get_leave_requests(uuid, text, text, uuid);
CREATE OR REPLACE FUNCTION public.fn_get_leave_requests(
    p_school_id uuid,
    p_status text DEFAULT 'ALL'::text,
    p_role text DEFAULT 'ALL'::text,
    p_manager_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_rows JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(q)), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT la.id, la.request_code, la.applicant_id, p.full_name AS applicant_name, p.avatar_url,
               la.applicant_role, la.leave_type, la.start_date, la.end_date, la.reason, la.status,
               la.remarks, la.created_at, ap.full_name AS approved_by_name,
               COALESCE(la.billable_days, CASE WHEN la.half_day_type IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5 ELSE (la.end_date - la.start_date + 1)::NUMERIC(5, 1) END) AS days_count,
               (la.end_date - la.start_date + 1)::INT AS total_calendar_days,
               COALESCE(la.holidays_count, 0) AS holidays_count,
               COALESCE(la.overlap_days_count, 0) AS overlap_days_count
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN public.profiles ap ON ap.id = la.approved_by
        WHERE la.school_id = p_school_id
          AND (LOWER(COALESCE(p_status, 'all')) = 'all' OR LOWER(la.status) = LOWER(p_status))
          AND (LOWER(COALESCE(p_role, 'all')) = 'all' OR LOWER(COALESCE(la.applicant_role, p.role)) = LOWER(p_role))
          AND (p_manager_id IS NULL OR p.manager_id = p_manager_id)
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'request_code' THEN LOWER(COALESCE(la.request_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'request_code' THEN LOWER(COALESCE(la.request_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'applicant_name' THEN LOWER(COALESCE(p.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'applicant_name' THEN LOWER(COALESCE(p.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'leave_type' THEN LOWER(COALESCE(la.leave_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'leave_type' THEN LOWER(COALESCE(la.leave_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(la.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(la.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'start_date' THEN la.start_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'start_date' THEN la.start_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN la.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN la.created_at END DESC NULLS LAST,
            la.created_at DESC
    ) q;
    RETURN v_rows;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_get_permission_requests(uuid, text, date, text);
CREATE OR REPLACE FUNCTION public.fn_get_permission_requests(
    p_school_id uuid,
    p_status text DEFAULT 'ALL'::text,
    p_date date DEFAULT NULL::date,
    p_search text DEFAULT ''::text,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_rows JSONB := '[]'::jsonb;
    v_pat TEXT := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(q)), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT pr.id, pr.request_code, pr.applicant_id, p.full_name AS applicant_name, p.avatar_url,
               COALESCE(p.employee_id, 'EMP-' || SUBSTRING(p.id::TEXT FROM 1 FOR 4)) AS employee_code,
               COALESCE(p.department, 'General') AS department, pr.applicant_role,
               pr.permission_type, pr.permission_date, pr.start_time, pr.end_time, pr.duration_hours,
               pr.reason, pr.status, pr.rejection_reason, pr.remarks, pr.created_at,
               ap.full_name AS approved_by_name
        FROM public.permission_requests pr
        JOIN public.profiles p ON p.id = pr.applicant_id AND p.school_id = p_school_id
        LEFT JOIN public.profiles ap ON ap.id = pr.approved_by
        WHERE pr.school_id = p_school_id
          AND (UPPER(COALESCE(p_status, 'ALL')) = 'ALL' OR UPPER(pr.status) = UPPER(p_status))
          AND (p_date IS NULL OR pr.permission_date = p_date)
          AND (COALESCE(TRIM(p_search), '') = '' OR LOWER(COALESCE(p.full_name, '')) LIKE v_pat OR LOWER(COALESCE(pr.request_code, '')) LIKE v_pat OR LOWER(COALESCE(pr.reason, '')) LIKE v_pat)
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'request_code' THEN LOWER(COALESCE(pr.request_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'request_code' THEN LOWER(COALESCE(pr.request_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'applicant_name' THEN LOWER(COALESCE(p.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'applicant_name' THEN LOWER(COALESCE(p.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'permission_type' THEN LOWER(COALESCE(pr.permission_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'permission_type' THEN LOWER(COALESCE(pr.permission_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(pr.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(pr.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'duration_hours' THEN COALESCE(pr.duration_hours, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'duration_hours' THEN COALESCE(pr.duration_hours, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'permission_date' THEN pr.permission_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'permission_date' THEN pr.permission_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN pr.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN pr.created_at END DESC NULLS LAST,
            pr.created_at DESC
    ) q;
    RETURN v_rows;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_get_student_leave_balances(uuid, character varying, character varying, character varying, character varying, integer, integer);
CREATE OR REPLACE FUNCTION public.fn_get_student_leave_balances(
    p_school_id uuid,
    p_academic_year character varying DEFAULT '2026-2027'::character varying,
    p_class_filter character varying DEFAULT 'ALL'::character varying,
    p_section_filter character varying DEFAULT 'ALL'::character varying,
    p_search character varying DEFAULT ''::character varying,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_sort_by text DEFAULT 'class_name'::text,
    p_sort_dir text DEFAULT 'ASC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'class_name');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_acad_year VARCHAR;
    v_offset INT;
    v_search_pattern TEXT;
    v_total_students INT := 0;
    v_students JSONB := '[]'::jsonb;
BEGIN
    v_acad_year := COALESCE(public.fn_normalize_academic_year(p_academic_year), public.fn_resolve_academic_year(CURRENT_DATE, p_school_id));
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'data', jsonb_build_object('academic_year', v_acad_year, 'students', '[]'::jsonb, 'page', 1, 'page_size', GREATEST(p_page_size, 1), 'total_count', 0, 'total_pages', 1)
        );
    END IF;

    v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1);
    v_search_pattern := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';

    WITH matching_students AS (
        SELECT
            p.id, p.full_name, p.avatar_url,
            COALESCE(NULLIF(TRIM(sca.roll_number), ''), p.roll_number::TEXT, 'STU') AS roll_number,
            COALESCE(p.admission_number, '') AS admission_number,
            COALESCE(ac.id::TEXT, '') AS class_id,
            COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
            COALESCE(asec.id::TEXT, '') AS section_id,
            COALESCE(asec.name, '—') AS section_name
        FROM public.profiles p
        LEFT JOIN LATERAL (
            SELECT sca2.class_id, sca2.section_id, sca2.roll_number FROM public.student_class_assignments sca2
            WHERE sca2.student_id = p.id AND sca2.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id AND asec.school_id = p_school_id
        WHERE p.school_id = p_school_id AND LOWER(COALESCE(p.role, '')) = 'student' AND LOWER(COALESCE(p.status, 'active')) = 'active'
          AND (UPPER(COALESCE(p_class_filter, 'ALL')) = 'ALL' OR COALESCE(ac.id::TEXT, '') = p_class_filter OR LOWER(COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned')) = LOWER(p_class_filter))
          AND (UPPER(COALESCE(p_section_filter, 'ALL')) = 'ALL' OR COALESCE(asec.id::TEXT, '') = p_section_filter OR LOWER(COALESCE(asec.name, '—')) = LOWER(p_section_filter))
          AND (p_search IS NULL OR TRIM(p_search) = '' OR LOWER(COALESCE(p.full_name, '')) LIKE v_search_pattern OR LOWER(COALESCE(p.email, '')) LIKE v_search_pattern OR LOWER(COALESCE(p.admission_number, '')) LIKE v_search_pattern OR LOWER(COALESCE(sca.roll_number, p.roll_number::TEXT, '')) LIKE v_search_pattern OR LOWER(COALESCE(ac.name, p.class, '')) LIKE v_search_pattern)
    ),
    paged_students AS (
        SELECT * FROM matching_students
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'full_name' THEN LOWER(COALESCE(full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'full_name' THEN LOWER(COALESCE(full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'roll_number' THEN LOWER(COALESCE(roll_number, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'roll_number' THEN LOWER(COALESCE(roll_number, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'class_name' THEN LOWER(COALESCE(class_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'class_name' THEN LOWER(COALESCE(class_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'section_name' THEN LOWER(COALESCE(section_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'section_name' THEN LOWER(COALESCE(section_name, '')) END DESC NULLS LAST,
            class_name ASC, full_name ASC, id ASC
        LIMIT GREATEST(p_page_size, 1) OFFSET v_offset
    ),
    student_leave_types AS (
        SELECT DISTINCT ON (LOWER(lt.code)) lt.id, lt.name, lt.code, lt.color_hex, lt.annual_entitlement
        FROM public.leave_types lt
        WHERE (lt.school_id = p_school_id OR lt.school_id IS NULL) AND lt.is_active = TRUE
          AND (lt.applicable_roles IS NULL OR array_length(lt.applicable_roles, 1) IS NULL OR array_length(lt.applicable_roles, 1) = 0 OR 'all' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r)) OR 'student' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r)))
        ORDER BY LOWER(lt.code) ASC, (CASE WHEN lt.school_id = p_school_id THEN 0 ELSE 1 END) ASC
    ),
    computed_balances AS (
        SELECT
            ps.id AS user_id, ps.full_name, ps.avatar_url, ps.roll_number, ps.admission_number,
            ps.class_id, ps.class_name, ps.section_id, ps.section_name,
            COALESCE(
                jsonb_agg(
                    jsonb_build_object(
                        'id', COALESCE(lb.id, gen_random_uuid()), 'leave_type_id', slt.id,
                        'leave_type_name', slt.name, 'leave_type_code', slt.code,
                        'color_hex', COALESCE(slt.color_hex, '#4F46E5'),
                        'allocated_days', COALESCE(lb.allocated_days, slt.annual_entitlement),
                        'used_days', COALESCE(app_agg.used_days, lb.used_days, 0.0),
                        'pending_days', COALESCE(app_agg.pending_days, lb.pending_days, 0.0),
                        'carried_forward_days', COALESCE(lb.carried_forward_days, 0.0),
                        'available_days', GREATEST(0.0, COALESCE(lb.allocated_days, slt.annual_entitlement) + COALESCE(lb.carried_forward_days, 0.0) - COALESCE(app_agg.used_days, lb.used_days, 0.0) - COALESCE(app_agg.pending_days, lb.pending_days, 0.0))
                    ) ORDER BY slt.name ASC, slt.id ASC
                ) FILTER (WHERE slt.id IS NOT NULL),
                '[]'::jsonb
            ) AS balances,
            COALESCE(SUM(COALESCE(lb.allocated_days, slt.annual_entitlement) + COALESCE(lb.carried_forward_days, 0.0)), 0.0) AS total_allocated,
            COALESCE(SUM(COALESCE(app_agg.used_days, lb.used_days, 0.0)), 0.0) AS total_used,
            COALESCE(SUM(COALESCE(app_agg.pending_days, lb.pending_days, 0.0)), 0.0) AS total_pending,
            COALESCE(SUM(GREATEST(0.0, COALESCE(lb.allocated_days, slt.annual_entitlement) + COALESCE(lb.carried_forward_days, 0.0) - COALESCE(app_agg.used_days, lb.used_days, 0.0) - COALESCE(app_agg.pending_days, lb.pending_days, 0.0))), 0.0) AS total_available
        FROM paged_students ps
        LEFT JOIN student_leave_types slt ON TRUE
        LEFT JOIN public.leave_balances lb ON lb.leave_type_id = slt.id AND lb.user_id = ps.id AND lb.school_id = p_school_id AND public.fn_normalize_academic_year(lb.academic_year) = v_acad_year
        LEFT JOIN LATERAL (
            SELECT COALESCE(SUM(COALESCE(la.billable_days, la.duration_days::NUMERIC(5,1), 1.0)) FILTER (WHERE LOWER(la.status) = 'approved'), 0.0) AS used_days,
                   COALESCE(SUM(COALESCE(la.billable_days, la.duration_days::NUMERIC(5,1), 1.0)) FILTER (WHERE LOWER(la.status) = 'pending'), 0.0) AS pending_days
            FROM public.leave_applications la
            WHERE la.school_id = p_school_id AND la.applicant_id = ps.id
              AND (la.leave_type_id = slt.id OR UPPER(la.leave_type) = UPPER(slt.name))
              AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
        ) app_agg ON TRUE
        GROUP BY ps.id, ps.full_name, ps.avatar_url, ps.roll_number, ps.admission_number, ps.class_id, ps.class_name, ps.section_id, ps.section_name
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'full_name' THEN LOWER(COALESCE(ps.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'full_name' THEN LOWER(COALESCE(ps.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'roll_number' THEN LOWER(COALESCE(ps.roll_number, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'roll_number' THEN LOWER(COALESCE(ps.roll_number, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'class_name' THEN LOWER(COALESCE(ps.class_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'class_name' THEN LOWER(COALESCE(ps.class_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'section_name' THEN LOWER(COALESCE(ps.section_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'section_name' THEN LOWER(COALESCE(ps.section_name, '')) END DESC NULLS LAST,
            ps.class_name ASC, ps.full_name ASC, ps.id ASC
    )
    SELECT (SELECT COUNT(*)::INT FROM matching_students), COALESCE((SELECT jsonb_agg(to_jsonb(cb)) FROM computed_balances cb), '[]'::jsonb)
    INTO v_total_students, v_students;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object('academic_year', v_acad_year, 'students', v_students, 'page', GREATEST(p_page, 1), 'page_size', GREATEST(p_page_size, 1), 'total_count', v_total_students, 'total_pages', GREATEST(1, CEIL(GREATEST(v_total_students, 1)::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC)))
    );
END;
$function$;
