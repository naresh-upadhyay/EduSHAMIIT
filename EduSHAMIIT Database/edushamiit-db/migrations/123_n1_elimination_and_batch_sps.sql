-- ============================================================================
-- Migration 122: Platform-Wide N+1 Elimination & Set-Based Batch Stored Procedures
-- EduSHAMIIT Platform & ERP
-- ============================================================================

BEGIN;

-- 1. Single-Trip Batch Lookup Resolver (Tenant / Institute Lookups)
CREATE OR REPLACE FUNCTION public.fn_lookups_batch(
    p_institute_id UUID,
    p_key_codes TEXT[],
    p_include_inactive BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_codes TEXT[];
    v_result JSONB := '{}'::jsonb;
    v_depts JSONB;
BEGIN
    SELECT ARRAY(
        SELECT DISTINCT UPPER(TRIM(c))
        FROM unnest(COALESCE(p_key_codes, ARRAY[]::text[])) AS c
        WHERE NULLIF(TRIM(c), '') IS NOT NULL
    ) INTO v_codes;

    IF v_codes IS NULL OR array_length(v_codes, 1) IS NULL THEN
        RETURN '{}'::jsonb;
    END IF;

    WITH requested AS (
        SELECT c AS key_code FROM unnest(v_codes) AS c
    ),
    matched_keys AS (
        SELECT DISTINCT ON (UPPER(k.key_code))
            UPPER(k.key_code) AS norm_code,
            k.id,
            k.key_code,
            k.key_name,
            k.status
        FROM public.lookup_keys k
        WHERE UPPER(k.key_code) = ANY(v_codes)
          AND (k.institute_id = p_institute_id OR k.institute_id IS NULL)
          AND k.deleted_at IS NULL
        ORDER BY UPPER(k.key_code), (k.institute_id = p_institute_id) DESC NULLS LAST, k.created_at ASC
    ),
    vals_by_key AS (
        SELECT
            mk.norm_code,
            COALESCE(jsonb_agg(
                jsonb_build_object(
                    'id', v.id,
                    'code', v.value_code,
                    'label', v.value_name,
                    'value_name', v.value_name,
                    'value_code', v.value_code,
                    'description', COALESCE(v.description, ''),
                    'status', COALESCE(v.status, 'ACTIVE'),
                    'sort_order', COALESCE(v.sort_order, 0)
                ) ORDER BY COALESCE(v.sort_order, 0) ASC, v.created_at ASC
            ) FILTER (WHERE v.id IS NOT NULL), '[]'::jsonb) AS vals
        FROM matched_keys mk
        LEFT JOIN LATERAL (
            SELECT DISTINCT ON (UPPER(TRIM(lv.value_name)))
                lv.id, lv.value_code, lv.value_name, lv.description, lv.status, lv.sort_order, lv.created_at
            FROM public.lookup_values lv
            WHERE lv.lookup_key_id = mk.id
              AND lv.deleted_at IS NULL
              AND (p_include_inactive OR UPPER(COALESCE(lv.status, 'ACTIVE')) = 'ACTIVE')
            ORDER BY UPPER(TRIM(lv.value_name)), COALESCE(lv.sort_order, 0) ASC, lv.created_at ASC
        ) v ON TRUE
        GROUP BY mk.norm_code
    )
    SELECT COALESCE(jsonb_object_agg(
        r.key_code,
        jsonb_build_object(
            'success', (mk.id IS NOT NULL),
            'key', COALESCE(mk.key_code, r.key_code),
            'key_name', COALESCE(mk.key_name, r.key_code),
            'status', COALESCE(mk.status, 'ACTIVE'),
            'values', COALESCE(vbk.vals, '[]'::jsonb)
        )
    ), '{}'::jsonb)
    INTO v_result
    FROM requested r
    LEFT JOIN matched_keys mk ON mk.norm_code = r.key_code
    LEFT JOIN vals_by_key vbk ON vbk.norm_code = r.key_code;

    IF 'DEPARTMENT' = ANY(v_codes) OR 'DEPARTMENTS' = ANY(v_codes) THEN
        BEGIN
            v_depts := public.fn_get_standard_departments(p_institute_id)->'data';
            IF jsonb_typeof(v_depts) = 'array' AND jsonb_array_length(v_depts) > 0 THEN
                WITH mapped_depts AS (
                    SELECT COALESCE(jsonb_agg(jsonb_build_object(
                        'id', COALESCE(d->>'id', ''),
                        'code', COALESCE(d->>'code', d->>'name', ''),
                        'label', COALESCE(d->>'name', ''),
                        'value_name', COALESCE(d->>'name', ''),
                        'value_code', COALESCE(d->>'code', d->>'name', ''),
                        'description', COALESCE(d->>'description', ''),
                        'status', COALESCE(d->>'status', 'ACTIVE'),
                        'sort_order', COALESCE((d->>'sort_order')::int, 0)
                    ) ORDER BY COALESCE((d->>'sort_order')::int, 0), COALESCE(d->>'name', '')), '[]'::jsonb) AS vals
                    FROM jsonb_array_elements(v_depts) AS d
                    WHERE NULLIF(TRIM(COALESCE(d->>'name', '')), '') IS NOT NULL
                      AND UPPER(COALESCE(d->>'status', 'ACTIVE')) = 'ACTIVE'
                )
                SELECT
                    v_result ||
                    CASE WHEN 'DEPARTMENT' = ANY(v_codes) AND jsonb_array_length(md.vals) > 0
                         THEN jsonb_build_object('DEPARTMENT', jsonb_build_object('success', TRUE, 'key', 'DEPARTMENT', 'key_name', 'Department', 'status', 'ACTIVE', 'values', md.vals))
                         ELSE '{}'::jsonb END ||
                    CASE WHEN 'DEPARTMENTS' = ANY(v_codes) AND jsonb_array_length(md.vals) > 0
                         THEN jsonb_build_object('DEPARTMENTS', jsonb_build_object('success', TRUE, 'key', 'DEPARTMENTS', 'key_name', 'Departments', 'status', 'ACTIVE', 'values', md.vals))
                         ELSE '{}'::jsonb END
                INTO v_result
                FROM mapped_depts md;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            NULL;
        END;
    END IF;

    RETURN COALESCE(v_result, '{}'::jsonb);
END;
$$;

-- 2. Single-Trip Batch Lookup Resolver (Partner-Scoped Platform Lookups)
CREATE OR REPLACE FUNCTION public.fn_platform_lookups_batch(
    p_key_codes TEXT[],
    p_include_inactive BOOLEAN DEFAULT FALSE,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_codes TEXT[];
    v_result JSONB := '{}'::jsonb;
BEGIN
    SELECT ARRAY(
        SELECT DISTINCT UPPER(TRIM(c))
        FROM unnest(COALESCE(p_key_codes, ARRAY[]::text[])) AS c
        WHERE NULLIF(TRIM(c), '') IS NOT NULL
    ) INTO v_codes;

    IF v_codes IS NULL OR array_length(v_codes, 1) IS NULL THEN
        RETURN '{}'::jsonb;
    END IF;

    WITH requested AS (
        SELECT c AS key_code FROM unnest(v_codes) AS c
    ),
    matched_keys AS (
        SELECT DISTINCT ON (UPPER(k.key_code))
            UPPER(k.key_code) AS norm_code, k.id, k.key_code, k.key_name, k.status
        FROM public.platform_lookup_keys k
        WHERE UPPER(k.key_code) = ANY(v_codes)
          AND k.deleted_at IS NULL
          AND (p_is_root = TRUE OR k.partner_id IS NULL OR k.partner_id = p_partner_id)
          AND (p_include_inactive OR UPPER(COALESCE(k.status, 'ACTIVE')) = 'ACTIVE')
        ORDER BY UPPER(k.key_code), (k.partner_id = p_partner_id) DESC NULLS LAST
    ),
    vals_by_key AS (
        SELECT
            mk.norm_code,
            COALESCE(jsonb_agg(jsonb_build_object(
                'id', v.id,
                'code', v.value_code,
                'label', v.value_name,
                'value_name', v.value_name,
                'value_code', v.value_code,
                'description', COALESCE(v.description, ''),
                'sort_order', COALESCE(v.sort_order, 0),
                'status', COALESCE(v.status, 'ACTIVE'),
                'metadata', COALESCE(v.metadata, '{}'::jsonb),
                'color', (v.metadata->>'color')
            ) ORDER BY COALESCE(v.sort_order, 0) ASC, v.value_name ASC), '[]'::jsonb) AS vals
        FROM matched_keys mk
        LEFT JOIN public.platform_lookup_values v
          ON v.lookup_key_id = mk.id
         AND v.deleted_at IS NULL
         AND (p_is_root = TRUE OR v.partner_id IS NULL OR v.partner_id = p_partner_id)
         AND (p_include_inactive OR UPPER(COALESCE(v.status, 'ACTIVE')) = 'ACTIVE')
        GROUP BY mk.norm_code
    )
    SELECT COALESCE(jsonb_object_agg(
        r.key_code,
        jsonb_build_object(
            'success', (mk.id IS NOT NULL),
            'key', COALESCE(mk.key_code, r.key_code),
            'key_name', COALESCE(mk.key_name, r.key_code),
            'status', COALESCE(mk.status, 'ACTIVE'),
            'values', COALESCE(vbk.vals, '[]'::jsonb)
        )
    ), '{}'::jsonb)
    INTO v_result
    FROM requested r
    LEFT JOIN matched_keys mk ON mk.norm_code = r.key_code
    LEFT JOIN vals_by_key vbk ON vbk.norm_code = r.key_code;

    RETURN COALESCE(v_result, '{}'::jsonb);
END;
$$;

-- 3. Batch Calendar Availability Check
CREATE OR REPLACE FUNCTION public.fn_calendar_availability_batch(
    p_institute_id TEXT,
    p_start_dt TIMESTAMPTZ,
    p_end_dt TIMESTAMPTZ,
    p_user_ids UUID[] DEFAULT ARRAY[]::UUID[],
    p_resource_ids UUID[] DEFAULT ARRAY[]::UUID[]
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    WITH user_busy AS (
        SELECT jsonb_build_object(
            'entity_type', 'user',
            'entity_id', sp.user_id::text,
            'entity_name', prof.full_name,
            'title', s.title,
            'start_time', s.start_time,
            'end_time', s.end_time,
            'status', 'Busy'
        ) AS slot
        FROM public.schedule_participants sp
        JOIN public.schedules s ON s.id = sp.schedule_id
        JOIN public.profiles prof ON prof.id = sp.user_id
        WHERE sp.user_id = ANY(COALESCE(p_user_ids, ARRAY[]::uuid[]))
          AND s.institute_id::text = p_institute_id
          AND s.deleted_at IS NULL
          AND s.status NOT IN ('cancelled', 'declined')
          AND s.start_time <= p_end_dt
          AND s.end_time >= p_start_dt
    ),
    res_busy AS (
        SELECT jsonb_build_object(
            'entity_type', 'resource',
            'entity_id', rb.resource_id::text,
            'entity_name', cr.name,
            'title', s.title,
            'start_time', s.start_time,
            'end_time', s.end_time,
            'status', 'Booked'
        ) AS slot
        FROM public.resource_bookings rb
        JOIN public.schedules s ON s.id = rb.schedule_id
        JOIN public.calendar_resources cr ON cr.id = rb.resource_id
        WHERE rb.resource_id = ANY(COALESCE(p_resource_ids, ARRAY[]::uuid[]))
          AND s.institute_id::text = p_institute_id
          AND s.deleted_at IS NULL
          AND s.status NOT IN ('cancelled', 'declined')
          AND s.start_time <= p_end_dt
          AND s.end_time >= p_start_dt
    )
    SELECT COALESCE(jsonb_agg(slot ORDER BY (slot->>'start_time')), '[]'::jsonb)
    FROM (
        SELECT slot FROM user_busy
        UNION ALL
        SELECT slot FROM res_busy
    ) combined;
$$;

-- 4. Set-Based Student Transport Schedule (Replaces 7*Days Loop with 1 Set-Based Query)
CREATE OR REPLACE FUNCTION public.fn_get_student_transport_schedule(
    p_institute_id UUID,
    p_student_id UUID,
    p_start_date DATE,
    p_end_date DATE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_assign RECORD;
    v_route_id UUID;
    v_pickup_stop_id UUID;
    v_drop_stop_id UUID;
    v_route RECORD;
    v_bus_label TEXT := 'Assigned Bus';
    v_driver_name TEXT := '';
    v_route_name TEXT := '';
    v_days JSONB := '[]'::JSONB;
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
    v_drop_time_calc TIME;
    v_offset_mins INT := 0;
    v_stop RECORD;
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
    WHERE institute_id = p_institute_id AND student_id = p_student_id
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
    IF v_route.vehicle_id IS NOT NULL THEN
        SELECT COALESCE(NULLIF(bus_number, ''), NULLIF(registration_no, ''), NULLIF(vehicle_no, ''), 'Assigned Bus')
        INTO v_bus_label
        FROM public.vehicles WHERE id = v_route.vehicle_id;
        v_bus_label := COALESCE(v_bus_label, 'Assigned Bus');
    END IF;

    IF v_route.driver_id IS NOT NULL THEN
        SELECT COALESCE(dp.full_name, d.driver_code, '')
        INTO v_driver_name
        FROM public.drivers d
        LEFT JOIN public.profiles dp ON dp.id = d.profile_id
        WHERE d.id = v_route.driver_id;
        v_driver_name := COALESCE(v_driver_name, '');
    END IF;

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

    v_morning_start := COALESCE(TO_CHAR(v_route.start_time, 'HH12:MI AM'), '06:30 AM');
    v_morning_end := COALESCE(TO_CHAR(v_route.end_time, 'HH12:MI AM'), '07:30 AM');
    v_afternoon_start := TO_CHAR(TIME '15:10:00', 'HH12:MI AM');
    v_afternoon_end := TO_CHAR((TIME '15:10:00' + (GREATEST(15, v_offset_mins) || ' minutes')::INTERVAL)::TIME, 'HH12:MI AM');

    WITH days_series AS (
        SELECT gs::DATE AS d
        FROM generate_series(p_start_date, p_end_date, '1 day'::INTERVAL) gs
    ),
    sched_window AS (
        SELECT
            LOWER(COALESCE(s.schedule_type, '')) AS stype,
            s.title,
            (s.start_time AT TIME ZONE COALESCE(NULLIF(s.timezone, ''), 'Asia/Kolkata'))::DATE AS s_d,
            (s.end_time AT TIME ZONE COALESCE(NULLIF(s.timezone, ''), 'Asia/Kolkata'))::DATE AS e_d
        FROM public.schedules s
        WHERE s.institute_id = p_institute_id
          AND s.deleted_at IS NULL
          AND LOWER(COALESCE(s.schedule_type, '')) IN ('holiday', 'special_working_day', 'transport_special', 'exam')
          AND s.start_time <= ((p_end_date + 1)::TIMESTAMP AT TIME ZONE 'UTC')
          AND s.end_time >= ((p_start_date - 1)::TIMESTAMP AT TIME ZONE 'UTC')
    ),
    trips_window AS (
        SELECT DISTINCT ON (COALESCE(vt.schedule_instance_date, vt.start_date::DATE, (COALESCE(vt.actual_start, vt.scheduled_start, vt.created_at) AT TIME ZONE 'Asia/Kolkata')::DATE))
            COALESCE(vt.schedule_instance_date, vt.start_date::DATE, (COALESCE(vt.actual_start, vt.scheduled_start, vt.created_at) AT TIME ZONE 'Asia/Kolkata')::DATE) AS t_d,
            vt.id, vt.status, vt.delay_minutes, vt.notes, vt.cancellation_reason
        FROM public.vehicle_trips vt
        WHERE vt.institute_id = p_institute_id
          AND vt.route_id = v_route_id
        ORDER BY 1, vt.updated_at DESC NULLS LAST, vt.created_at DESC
    ),
    leaves_window AS (
        SELECT l.id, l.start_date, l.end_date
        FROM public.leave_applications l
        WHERE l.institute_id = p_institute_id
          AND l.applicant_id = p_student_id
          AND l.status = 'approved'
          AND l.start_date <= p_end_date
          AND l.end_date >= p_start_date
    ),
    avail_window AS (
        SELECT service_date, status
        FROM public.student_transport_availability
        WHERE institute_id = p_institute_id
          AND student_id = p_student_id
          AND trip_type = 'pickup'
          AND service_date BETWEEN p_start_date AND p_end_date
    ),
    cr_window AS (
        SELECT effective_from, id
        FROM public.student_transport_change_requests
        WHERE institute_id = p_institute_id
          AND student_id = p_student_id
          AND status = 'approved'
          AND effective_from BETWEEN p_start_date AND p_end_date
    ),
    enriched AS (
        SELECT
            ds.d,
            hol.title AS hol_title,
            spec.title AS spec_title,
            ex.title AS exam_title,
            trp.id AS trip_id,
            trp.status AS trip_status,
            trp.delay_minutes AS trip_delay,
            trp.notes AS trip_notes,
            trp.cancellation_reason AS trip_cancel,
            lv.id AS leave_id,
            av.status AS avail_status,
            cr.id AS cr_id,
            CASE
                WHEN trp.id IS NOT NULL AND trp.status = 'cancelled' THEN 'cancelled_trip'
                WHEN hol.title IS NOT NULL THEN 'holiday'
                WHEN EXTRACT(DOW FROM ds.d) = 0 AND spec.title IS NULL AND trp.id IS NULL THEN 'weekly_off'
                WHEN lv.id IS NOT NULL THEN 'on_leave'
                WHEN trp.id IS NOT NULL AND (COALESCE(trp.delay_minutes, 0) > 5 OR COALESCE(trp.notes, '') ILIKE '%modified%') THEN 'modified_schedule'
                WHEN spec.title IS NOT NULL THEN 'special_working_day'
                WHEN ex.title IS NOT NULL THEN 'exam_day'
                ELSE 'operational'
            END AS day_status,
            CASE
                WHEN trp.id IS NOT NULL AND trp.status = 'cancelled' THEN 'Cancelled Trip'
                WHEN hol.title IS NOT NULL THEN COALESCE(hol.title, 'Holiday')
                WHEN EXTRACT(DOW FROM ds.d) = 0 AND spec.title IS NULL AND trp.id IS NULL THEN 'Sunday / Weekly Off'
                WHEN lv.id IS NOT NULL THEN 'Approved Leave'
                WHEN trp.id IS NOT NULL AND (COALESCE(trp.delay_minutes, 0) > 5 OR COALESCE(trp.notes, '') ILIKE '%modified%') THEN 'Modified Schedule'
                WHEN spec.title IS NOT NULL THEN COALESCE(spec.title, 'Special Working Day')
                WHEN ex.title IS NOT NULL THEN COALESCE(ex.title, 'Exam Day')
                ELSE 'Operational'
            END AS academic_label,
            NOT (
                (trp.id IS NOT NULL AND trp.status = 'cancelled')
                OR (hol.title IS NOT NULL)
                OR (EXTRACT(DOW FROM ds.d) = 0 AND spec.title IS NULL AND trp.id IS NULL)
            ) AS is_operational
        FROM days_series ds
        LEFT JOIN LATERAL (
            SELECT title FROM sched_window WHERE stype = 'holiday' AND s_d <= ds.d AND e_d >= ds.d LIMIT 1
        ) hol ON TRUE
        LEFT JOIN LATERAL (
            SELECT title FROM sched_window WHERE stype IN ('special_working_day', 'transport_special') AND s_d <= ds.d AND e_d >= ds.d LIMIT 1
        ) spec ON TRUE
        LEFT JOIN LATERAL (
            SELECT title FROM sched_window WHERE stype = 'exam' AND s_d <= ds.d AND e_d >= ds.d LIMIT 1
        ) ex ON TRUE
        LEFT JOIN trips_window trp ON trp.t_d = ds.d
        LEFT JOIN LATERAL (
            SELECT id FROM leaves_window WHERE start_date <= ds.d AND end_date >= ds.d LIMIT 1
        ) lv ON TRUE
        LEFT JOIN LATERAL (
            SELECT status FROM avail_window WHERE service_date = ds.d LIMIT 1
        ) av ON TRUE
        LEFT JOIN LATERAL (
            SELECT id FROM cr_window WHERE effective_from = ds.d LIMIT 1
        ) cr ON TRUE
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'date', e.d::TEXT,
        'day_name', TO_CHAR(e.d, 'Dy'),
        'day_status', e.day_status,
        'academic_label', e.academic_label,
        'is_operational', e.is_operational,
        'on_leave', (e.leave_id IS NOT NULL),
        'availability_status', COALESCE(e.avail_status, CASE WHEN e.leave_id IS NOT NULL THEN 'not_travelling' ELSE 'going' END),
        'holiday_title', e.hol_title,
        'cancellation_reason', e.trip_cancel,
        'effective_route_change', (e.cr_id IS NOT NULL),
        'bus_number', v_bus_label,
        'driver_name', v_driver_name,
        'route_name', v_route_name,
        'pickup_summary', CASE WHEN e.is_operational THEN jsonb_build_object(
            'enabled', COALESCE(v_assign.pickup_enabled, TRUE),
            'stop_name', v_my_pickup_name,
            'time', v_my_pickup_time,
            'direction', 'Home -> Institute',
            'start_time', v_morning_start,
            'end_time', v_morning_end,
            'stops', v_morning_stops
        ) ELSE NULL END,
        'drop_summary', CASE WHEN e.is_operational THEN jsonb_build_object(
            'enabled', COALESCE(v_assign.drop_enabled, TRUE),
            'stop_name', v_my_drop_name,
            'time', v_my_drop_time,
            'direction', 'Institute -> Home',
            'start_time', v_afternoon_start,
            'end_time', v_afternoon_end,
            'stops', v_afternoon_stops
        ) ELSE NULL END
    ) ORDER BY e.d), '[]'::jsonb)
    INTO v_days
    FROM enriched e;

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

-- 5. Single-Query Payment Bridge Matched Analytics Series
CREATE OR REPLACE FUNCTION public.fn_payment_bridge_matched_series(
    p_institute_id UUID,
    p_timeframe TEXT,
    p_now_ist TIMESTAMPTZ DEFAULT NOW()
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_tf TEXT := LOWER(COALESCE(p_timeframe, 'day'));
    v_today_ist DATE := (p_now_ist AT TIME ZONE 'Asia/Kolkata')::DATE;
    v_month_start DATE := date_trunc('month', (p_now_ist AT TIME ZONE 'Asia/Kolkata'))::DATE;
    v_year INT := EXTRACT(YEAR FROM (p_now_ist AT TIME ZONE 'Asia/Kolkata'))::INT;
    v_points JSONB := '[]'::jsonb;
BEGIN
    IF v_tf = 'week' THEN
        WITH buckets AS (
            SELECT
                gs::DATE AS d,
                to_char(gs, 'Dy (DD)') AS lbl
            FROM generate_series(v_today_ist - 6, v_today_ist, '1 day'::interval) gs
        ),
        tx_agg AS (
            SELECT
                (pt.received_at AT TIME ZONE 'Asia/Kolkata')::DATE AS d,
                COALESCE(SUM(pt.amount_paise), 0)::BIGINT AS total_paise,
                COUNT(*)::INT AS cnt
            FROM public.payment_transactions pt
            WHERE pt.institute_id = p_institute_id
              AND (pt.payment_status IN ('VERIFIED_SUCCESS', 'AWAITING_VERIFICATION') OR pt.student_id IS NOT NULL)
              AND pt.received_at >= ((v_today_ist - 6)::TIMESTAMP AT TIME ZONE 'Asia/Kolkata')
              AND pt.received_at < ((v_today_ist + 1)::TIMESTAMP AT TIME ZONE 'Asia/Kolkata')
            GROUP BY 1
        )
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'label', b.lbl,
            'amount', ROUND(COALESCE(t.total_paise, 0)::numeric / 100.0, 2),
            'count', COALESCE(t.cnt, 0)
        ) ORDER BY b.d), '[]'::jsonb)
        INTO v_points
        FROM buckets b
        LEFT JOIN tx_agg t ON t.d = b.d;
    ELSIF v_tf = 'month' THEN
        WITH next_m AS (SELECT (v_month_start + INTERVAL '1 month')::DATE AS nm),
        buckets AS (
            SELECT
                w,
                ((v_month_start + ((w - 1) * 7))::TIMESTAMP AT TIME ZONE 'Asia/Kolkata') AS b_start,
                (CASE WHEN w = 4 THEN (SELECT nm FROM next_m) ELSE (v_month_start + (w * 7)) END::TIMESTAMP AT TIME ZONE 'Asia/Kolkata') AS b_end
            FROM generate_series(1, 4) w
        ),
        bucket_agg AS (
            SELECT
                b.w,
                COALESCE(SUM(pt.amount_paise), 0)::BIGINT AS total_paise,
                COUNT(pt.id)::INT AS cnt
            FROM buckets b
            LEFT JOIN public.payment_transactions pt
              ON pt.institute_id = p_institute_id
             AND (pt.payment_status IN ('VERIFIED_SUCCESS', 'AWAITING_VERIFICATION') OR pt.student_id IS NOT NULL)
             AND pt.received_at >= b.b_start
             AND pt.received_at < b.b_end
            GROUP BY b.w
        )
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'label', 'Week ' || ba.w::text,
            'amount', ROUND(COALESCE(ba.total_paise, 0)::numeric / 100.0, 2),
            'count', COALESCE(ba.cnt, 0)
        ) ORDER BY ba.w), '[]'::jsonb)
        INTO v_points
        FROM bucket_agg ba;
    ELSE
        WITH buckets AS (
            SELECT
                m,
                to_char(make_date(v_year, m, 1), 'Mon') AS lbl
            FROM generate_series(1, 12) m
        ),
        tx_agg AS (
            SELECT
                EXTRACT(MONTH FROM (pt.received_at AT TIME ZONE 'Asia/Kolkata'))::INT AS m,
                COALESCE(SUM(pt.amount_paise), 0)::BIGINT AS total_paise,
                COUNT(*)::INT AS cnt
            FROM public.payment_transactions pt
            WHERE pt.institute_id = p_institute_id
              AND (pt.payment_status IN ('VERIFIED_SUCCESS', 'AWAITING_VERIFICATION') OR pt.student_id IS NOT NULL)
              AND pt.received_at >= (make_date(v_year, 1, 1)::TIMESTAMP AT TIME ZONE 'Asia/Kolkata')
              AND pt.received_at < (make_date(v_year + 1, 1, 1)::TIMESTAMP AT TIME ZONE 'Asia/Kolkata')
            GROUP BY 1
        )
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'label', b.lbl,
            'amount', ROUND(COALESCE(t.total_paise, 0)::numeric / 100.0, 2),
            'count', COALESCE(t.cnt, 0)
        ) ORDER BY b.m), '[]'::jsonb)
        INTO v_points
        FROM buckets b
        LEFT JOIN tx_agg t ON t.m = b.m;
    END IF;

    RETURN COALESCE(v_points, '[]'::jsonb);
END;
$$;

-- 6. Set-Based Batch HR Policy Acknowledgement Dispatch + Notifications
CREATE OR REPLACE FUNCTION public.fn_hr_dispatch_policy_acknowledgements(
    p_institute_id UUID,
    p_policy_id UUID,
    p_version_number TEXT,
    p_title TEXT,
    p_audience_type TEXT,
    p_audience_target TEXT,
    p_policy_department TEXT,
    p_deadline DATE DEFAULT NULL,
    p_is_mandatory BOOLEAN DEFAULT TRUE,
    p_actor_id UUID DEFAULT NULL
)
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_aud TEXT := COALESCE(p_audience_type, 'Entire Institute');
    v_tgt TEXT := COALESCE(p_audience_target, '');
    v_dept TEXT := COALESCE(p_policy_department, '');
    v_inserted INT := 0;
BEGIN
    WITH eligible_users AS (
        SELECT DISTINCT ON (p.id)
            p.id,
            COALESCE(NULLIF(TRIM(p.full_name), ''), p.email, 'Employee') AS full_name,
            COALESCE(p.email, '') AS email,
            COALESCE(p.role, 'Staff') AS role,
            COALESCE(p.department, 'General') AS department
        FROM public.profiles p
        WHERE p.institute_id = p_institute_id
          AND LOWER(COALESCE(p.role, '')) <> 'student'
          AND (
              (v_aud = 'Specific Roles' AND (
                  LOWER(COALESCE(p.role, '')) = LOWER(v_tgt)
                  OR (LOWER(v_tgt) LIKE '%teacher%' AND LOWER(COALESCE(p.role, '')) = 'teacher')
                  OR (LOWER(v_tgt) LIKE '%admin%' AND LOWER(COALESCE(p.role, '')) IN ('super_admin', 'admin', 'institution_admin', 'principal'))
                  OR (LOWER(v_tgt) LIKE '%staff%' AND LOWER(COALESCE(p.role, '')) IN ('staff', 'hr', 'accountant', 'librarian'))
              ))
              OR (v_aud = 'Department' AND (
                  COALESCE(p.department, '') ILIKE '%' || v_tgt || '%'
                  OR COALESCE(p.department, '') ILIKE '%' || v_dept || '%'
                  OR (v_tgt ILIKE '%admin%' AND LOWER(COALESCE(p.role, '')) IN ('super_admin', 'admin', 'institution_admin', 'principal'))
              ))
              OR (v_aud NOT IN ('Specific Roles', 'Department'))
          )
        ORDER BY p.id
        LIMIT 5000
    ),
    ins AS (
        INSERT INTO public.hr_policy_acknowledgements (
            institute_id, policy_id, version_number, user_id, user_name, user_email,
            user_role, department, assigned_at, deadline, status, is_mandatory
        )
        SELECT
            p_institute_id, p_policy_id, p_version_number, u.id, u.full_name, u.email,
            u.role, u.department, NOW(), p_deadline, 'PENDING', p_is_mandatory
        FROM eligible_users u
        ON CONFLICT (policy_id, version_number, user_id) DO NOTHING
        RETURNING user_id
    ),
    notifs AS (
        INSERT INTO public.notifications (
            id, institute_id, user_id, title, body, message, type,
            reference_id, reference_type, is_read, priority, created_by
        )
        SELECT
            gen_random_uuid(),
            p_institute_id,
            i.user_id,
            'Policy Acknowledgement Required: ' || COALESCE(p_title, 'Institutional Policy'),
            'Please review and acknowledge version ' || COALESCE(p_version_number, '1.0') || ' of ''' || COALESCE(p_title, 'Policy') || '''.',
            'Policy acknowledgement required',
            'HR_POLICY',
            p_policy_id,
            'hr_policy',
            FALSE,
            'normal',
            p_actor_id
        FROM ins i
    )
    SELECT COUNT(*)::INT INTO v_inserted FROM ins;

    RETURN COALESCE(v_inserted, 0);
END;
$$;

-- 7. Set-Based Bulk Training Certificates Issuer
CREATE OR REPLACE FUNCTION public.fn_hr_training_bulk_issue_certificates(
    p_program_id UUID,
    p_employee_ids UUID[],
    p_institute_id UUID,
    p_validity_months INT DEFAULT 12,
    p_user_id UUID DEFAULT NULL,
    p_user_name TEXT DEFAULT 'Admin'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_prog_title TEXT;
    v_expiry DATE := CURRENT_DATE + (GREATEST(COALESCE(p_validity_months, 12), 1) * 30);
    v_issued INT := 0;
    v_items JSONB := '[]'::jsonb;
BEGIN
    SELECT title INTO v_prog_title FROM public.hr_training_programs WHERE id = p_program_id;
    v_prog_title := COALESCE(v_prog_title, 'Training Program');

    WITH target_emps AS (
        SELECT DISTINCT e_id, COALESCE(p.full_name, 'Staff Member') AS emp_name
        FROM unnest(COALESCE(p_employee_ids, ARRAY[]::uuid[])) AS e_id
        LEFT JOIN public.profiles p ON p.id = e_id
    ),
    upserted AS (
        INSERT INTO public.hr_training_certificates (
            institute_id, program_id, employee_id, employee_name, program_title,
            certificate_number, issue_date, expiry_date, status, issued_by
        )
        SELECT
            p_institute_id,
            p_program_id,
            t.e_id,
            t.emp_name,
            v_prog_title,
            'CERT-TRN-' || UPPER(SUBSTRING(gen_random_uuid()::text, 1, 8)),
            CURRENT_DATE,
            v_expiry,
            'VALID',
            p_user_id
        FROM target_emps t
        ON CONFLICT (program_id, employee_id) DO UPDATE SET
            issue_date = CURRENT_DATE,
            expiry_date = EXCLUDED.expiry_date,
            status = 'VALID',
            issued_by = EXCLUDED.issued_by,
            updated_at = NOW()
        RETURNING id, employee_id, employee_name, certificate_number, issue_date, expiry_date, status
    ),
    upd_enroll AS (
        UPDATE public.hr_training_enrollments en
        SET certificate_status = 'ISSUED',
            certificate_id = u.id,
            status = 'COMPLETED',
            progress_percentage = 100.0,
            completed_at = NOW(),
            updated_at = NOW()
        FROM upserted u
        WHERE en.program_id = p_program_id
          AND en.employee_id = u.employee_id
          AND en.institute_id = p_institute_id
    ),
    act_log AS (
        INSERT INTO public.hr_training_activity (
            institute_id, entity_type, entity_id, action, summary,
            performed_by, performer_name, performer_role, created_at
        )
        SELECT
            p_institute_id,
            'certificate',
            u.id::text,
            'CERTIFICATE_ISSUED',
            'Issued Certificate ' || u.certificate_number || ' to ' || u.employee_name || ' for ' || v_prog_title,
            p_user_id,
            COALESCE(p_user_name, 'Admin'),
            'Admin',
            NOW()
        FROM upserted u
    )
    SELECT COUNT(*)::INT, COALESCE(jsonb_agg(row_to_json(u)), '[]'::jsonb)
    INTO v_issued, v_items
    FROM upserted u;

    RETURN jsonb_build_object(
        'success', TRUE,
        'issued_count', COALESCE(v_issued, 0),
        'data', v_items
    );
END;
$$;

-- 8. Set-Based Document Bulk Star/Unstar
CREATE OR REPLACE FUNCTION public.fn_bulk_star_documents(
    p_institute_id TEXT,
    p_user_id UUID,
    p_doc_ids UUID[],
    p_star BOOLEAN
)
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_cnt INT := 0;
BEGIN
    IF p_doc_ids IS NULL OR array_length(p_doc_ids, 1) IS NULL THEN
        RETURN 0;
    END IF;

    IF p_star THEN
        WITH ins AS (
            INSERT INTO public.document_favorites (institute_id, user_id, document_id)
            SELECT p_institute_id, p_user_id, d_id
            FROM unnest(p_doc_ids) AS d_id
            ON CONFLICT DO NOTHING
            RETURNING document_id
        ),
        upd AS (
            UPDATE public.user_documents d
            SET is_starred = TRUE, updated_at = NOW()
            WHERE d.institute_id = p_institute_id
              AND d.id = ANY(p_doc_ids)
              AND (d.owner_id = p_user_id OR d.created_by = p_user_id)
        )
        SELECT COUNT(*)::INT INTO v_cnt FROM ins;
    ELSE
        DELETE FROM public.document_favorites
        WHERE user_id = p_user_id AND document_id = ANY(p_doc_ids);
        UPDATE public.user_documents d
        SET is_starred = FALSE, updated_at = NOW()
        WHERE d.institute_id = p_institute_id
          AND d.id = ANY(p_doc_ids)
          AND (d.owner_id = p_user_id OR d.created_by = p_user_id);
        GET DIAGNOSTICS v_cnt = ROW_COUNT;
    END IF;

    RETURN v_cnt;
END;
$$;

-- 9. Single-Query Student Available Transport Routes with Aggregated Stops
CREATE OR REPLACE FUNCTION public.fn_student_transport_available_routes(
    p_institute_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'extensions', 'pg_catalog'
AS $$
    WITH stops_agg AS (
        SELECT
            s.route_id,
            COALESCE(jsonb_agg(jsonb_build_object(
                'id', s.id::text,
                'stop_name', s.stop_name,
                'stop_order', s.stop_order,
                'stop_type', COALESCE(s.stop_type, 'Pickup & Drop'),
                'scheduled_time', CASE WHEN s.estimated_arrival IS NOT NULL THEN to_char(s.estimated_arrival, 'HH12:MI AM') ELSE NULL END,
                'latitude', s.latitude,
                'longitude', s.longitude
            ) ORDER BY s.stop_order ASC), '[]'::jsonb) AS stops
        FROM public.transport_route_stops s
        WHERE (s.status IS NULL OR s.status != 'Deleted')
        GROUP BY s.route_id
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id::text,
        'route_code', r.route_code,
        'route_name', r.route_name,
        'route_type', COALESCE(r.route_type, 'Pickup & Drop'),
        'distance_km', COALESCE(r.distance_km, 0)::float8,
        'bus_number', COALESCE(NULLIF(v.bus_number, ''), NULLIF(v.registration_no, ''), v.vehicle_no, 'Unassigned'),
        'driver_name', COALESCE(dp.full_name, d.driver_code, v.driver_name, 'Unassigned'),
        'stops', COALESCE(sa.stops, '[]'::jsonb)
    ) ORDER BY r.route_name ASC), '[]'::jsonb)
    FROM public.transport_routes r
    LEFT JOIN public.vehicles v ON v.id = r.vehicle_id
    LEFT JOIN public.drivers d ON d.id = r.driver_id
    LEFT JOIN public.profiles dp ON dp.id = d.profile_id
    LEFT JOIN stops_agg sa ON sa.route_id = r.id
    WHERE r.institute_id = p_institute_id
      AND LOWER(COALESCE(r.status, 'active')) IN ('active', 'draft');
$$;

-- 10. SQL-Filtered & Paginated Transport Trips Resolver (No full-table Python filter)
CREATE OR REPLACE FUNCTION public.fn_transport_list_trips_filtered(
    p_institute_id UUID,
    p_route_id UUID DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_today BOOLEAN DEFAULT FALSE,
    p_trip_date DATE DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_dir TEXT DEFAULT 'DESC',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 100
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_all JSONB := public.fn_transport_list_trips(
        p_institute_id, p_route_id, p_status,
        (COALESCE(p_today, FALSE) AND p_trip_date IS NULL),
        p_sort_by, p_sort_dir
    );
    v_date_str TEXT := CASE WHEN p_trip_date IS NOT NULL THEN p_trip_date::TEXT ELSE NULL END;
    v_page INT := GREATEST(COALESCE(p_page, 1), 1);
    v_ps INT := LEAST(GREATEST(COALESCE(p_page_size, 100), 1), 500);
    v_off INT := (v_page - 1) * v_ps;
    v_items JSONB := '[]'::jsonb;
    v_total INT := 0;
BEGIN
    WITH filtered AS (
        SELECT elem, idx
        FROM jsonb_array_elements(COALESCE(v_all, '[]'::jsonb)) WITH ORDINALITY AS a(elem, idx)
        WHERE v_date_str IS NULL
           OR LEFT(COALESCE(elem->>'schedule_instance_date', ''), 10) = v_date_str
           OR LEFT(COALESCE(elem->>'start_date', ''), 10) = v_date_str
           OR LEFT(COALESCE(elem->>'scheduled_start', ''), 10) = v_date_str
           OR LEFT(COALESCE(elem->>'created_at', ''), 10) = v_date_str
    ),
    cnt AS (SELECT COUNT(*)::INT AS c FROM filtered),
    paged AS (
        SELECT elem FROM filtered ORDER BY idx ASC LIMIT v_ps OFFSET v_off
    )
    SELECT (SELECT c FROM cnt), COALESCE((SELECT jsonb_agg(elem) FROM paged), '[]'::jsonb)
    INTO v_total, v_items;

    RETURN jsonb_build_object(
        'items', v_items,
        'total', COALESCE(v_total, 0),
        'page', v_page,
        'page_size', v_ps
    );
END;
$$;

-- 11. Set-Based Bulk Institute Module Toggles Update
CREATE OR REPLACE FUNCTION public.fn_platform_bulk_update_institute_modules(
    p_updates JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_updated INT := 0;
    v_ids UUID[];
BEGIN
    WITH parsed AS (
        SELECT
            (elem->>'institute_id')::uuid AS inst_id,
            COALESCE(elem->'module_toggles', '{}'::jsonb) AS toggles
        FROM jsonb_array_elements(COALESCE(p_updates, '[]'::jsonb)) AS elem
        WHERE NULLIF(elem->>'institute_id', '') IS NOT NULL
    ),
    upd AS (
        UPDATE public.institutes i
        SET module_toggles = p.toggles,
            updated_at = NOW()
        FROM parsed p
        WHERE i.id = p.inst_id
          AND i.deleted_at IS NULL
        RETURNING i.id
    )
    SELECT COUNT(*)::INT, COALESCE(ARRAY_AGG(id), ARRAY[]::uuid[])
    INTO v_updated, v_ids
    FROM upd;

    RETURN jsonb_build_object(
        'success', TRUE,
        'updated_count', COALESCE(v_updated, 0),
        'institute_ids', v_ids
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_get_student_transport_routes_info(
    p_institute_id uuid,
    p_student_id uuid
) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
    AS $$
DECLARE
    v_overview JSONB;
    v_available_routes JSONB := '[]'::JSONB;
    v_change_requests JSONB := '[]'::JSONB;
BEGIN
    v_overview := public.fn_get_student_transport_overview(p_institute_id, p_student_id, NULL);
    v_available_routes := public.fn_student_transport_available_routes(p_institute_id);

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
    WHERE cr.institute_id = p_institute_id AND cr.student_id = p_student_id;

    RETURN jsonb_build_object(
        'success', true,
        'overview', v_overview,
        'available_routes', COALESCE(v_available_routes, '[]'::JSONB),
        'change_requests', COALESCE(v_change_requests, '[]'::JSONB)
    );
END;
$$;

GRANT EXECUTE ON FUNCTION public.fn_lookups_batch(UUID, TEXT[], BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_lookups_batch(TEXT[], BOOLEAN, UUID, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_calendar_availability_batch(TEXT, TIMESTAMPTZ, TIMESTAMPTZ, UUID[], UUID[]) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_get_student_transport_schedule(UUID, UUID, DATE, DATE) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_payment_bridge_matched_series(UUID, TEXT, TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_hr_dispatch_policy_acknowledgements(UUID, UUID, TEXT, TEXT, TEXT, TEXT, TEXT, DATE, BOOLEAN, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_hr_training_bulk_issue_certificates(UUID, UUID[], UUID, INT, UUID, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_bulk_star_documents(TEXT, UUID, UUID[], BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_student_transport_available_routes(UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_get_student_transport_routes_info(UUID, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_transport_list_trips_filtered(UUID, UUID, TEXT, BOOLEAN, DATE, TEXT, TEXT, INT, INT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_bulk_update_institute_modules(JSONB, UUID) TO service_role;

COMMIT;
