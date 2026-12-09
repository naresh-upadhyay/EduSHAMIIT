-- ============================================================================
-- Migration 702: DB Grid Sorting Fixes — All Columns, Dates, Exams, Overloads
-- ============================================================================
-- Fixes reported & audited issues across the system:
-- 1. Transport & Fleet SPs: updated_at / last_updated / uploaded_on / created_at
--    sorting + missing vehicle, status, cert, location, issuing_authority,
--    speed, current_location, recorded_at, weighted overall_rating.
-- 2. Exams SPs: fn_exams_list_admin_paged for Admin/Teacher Exam Management
--    DB sorting (including real time & natural class order) + student portal
--    time/class/updated_at + monitoring updated_at.
-- 3. Platform & Support SPs: vault secret_path / path / next_rotation,
--    ticket_number / last_updated, schools updated_at, contact inbox
--    department / assigned_to / sla / channel / updated_at.
-- 4. Hostel Reports SP: p_sort_by / p_sort_order DB sorting across all 5 report types.
-- 5. Academic SPs: drop stale duplicate overloads and add updated_at & missing cols.
-- 6. Users SP & Salary/Sprint stale overload cleanup.
-- ============================================================================

-- 0. DROP STALE DUPLICATE OVERLOADS SAFELY
DROP FUNCTION IF EXISTS public.fn_get_academic_classes(uuid, text, character varying, character varying, integer, integer, character varying, character varying);
DROP FUNCTION IF EXISTS public.fn_get_academic_classes(uuid, text, character varying, character varying, integer, integer, character varying, character varying, uuid);
DROP FUNCTION IF EXISTS public.fn_get_academic_classes(uuid, character varying, character varying, character varying, integer, integer, character varying, character varying, uuid);

DROP FUNCTION IF EXISTS public.fn_get_academic_rooms(uuid, character varying, character varying, character varying, character varying, character varying, integer, integer, character varying, character varying);

DROP FUNCTION IF EXISTS public.fn_get_academic_sections(uuid, text, uuid, character varying, character varying, integer, integer, character varying, character varying);
DROP FUNCTION IF EXISTS public.fn_get_academic_sections(uuid, text, uuid, character varying, character varying, integer, integer, character varying, character varying, uuid);
DROP FUNCTION IF EXISTS public.fn_get_academic_sections(uuid, uuid, text, character varying, character varying, integer, integer, character varying, character varying, uuid);
DROP FUNCTION IF EXISTS public.fn_get_academic_sections(uuid, text, uuid, character varying, character varying, integer, integer, character varying, character varying, character varying, character varying);

DROP FUNCTION IF EXISTS public.fn_get_academic_subjects(uuid, text, character varying, character varying, integer, integer, character varying, character varying);
DROP FUNCTION IF EXISTS public.fn_get_academic_subjects(uuid, text, character varying, character varying, integer, integer, character varying, character varying, uuid);
DROP FUNCTION IF EXISTS public.fn_get_academic_subjects(uuid, text, character varying, character varying, uuid, integer, integer, character varying, character varying, uuid);

DROP FUNCTION IF EXISTS public.fn_staff_salary_structures_catalog(uuid, integer, integer, text, text, text, text);
DROP FUNCTION IF EXISTS public.sp_get_sprint_capacity_dashboard(uuid, uuid, character varying, character varying, character varying, character varying, character varying, integer, integer);
DROP FUNCTION IF EXISTS public.rpc_get_exam_monitoring_candidates(uuid, uuid, uuid, text, text, text, integer, integer);
DROP FUNCTION IF EXISTS public.fn_hostel_get_reports_data(uuid, text, text, date, date);

-- ============================================================================
-- 1. TRANSPORT: VEHICLES (adds updated_at, last_updated, recorded_at, created_at,
--    speed_kmh/speed, current_location/location)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_transport_list_vehicles(
    p_school_id uuid,
    p_live_status text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'bus_number',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_rows jsonb;
    v_search text := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_ls text := NULLIF(LOWER(TRIM(COALESCE(p_live_status, ''))), '');
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'bus_number');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required';
    END IF;

    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT
            to_jsonb(v.*)
            || jsonb_build_object(
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number),
                'vehicle_no', COALESCE(NULLIF(v.vehicle_no, ''), v.registration_no, v.bus_number),
                'category_id', COALESCE(v.category_id, vc.id),
                'category_name', COALESCE(vc.name, NULLIF(TRIM(COALESCE(v.vehicle_type, '')), '')),
                'category_code', vc.category_code,
                'vehicle_type', NULLIF(COALESCE(NULLIF(TRIM(COALESCE(v.vehicle_type, '')), ''), vc.name, ''), ''),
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
                        jsonb_build_object('vehicle_id', v.id, 'latitude', v.current_lat, 'longitude', v.current_lng, 'speed', COALESCE(v.speed, 0), 'heading', COALESCE(v.heading, 0), 'recorded_at', COALESCE(v.last_ping_at, v.updated_at))
                    ELSE NULL END
                ),
                'latest_location', COALESCE(
                    loc.loc_json,
                    CASE WHEN v.current_lat IS NOT NULL AND v.current_lng IS NOT NULL THEN
                        jsonb_build_object('vehicle_id', v.id, 'latitude', v.current_lat, 'longitude', v.current_lng, 'speed', COALESCE(v.speed, 0), 'heading', COALESCE(v.heading, 0), 'recorded_at', COALESCE(v.last_ping_at, v.updated_at))
                    ELSE NULL END
                )
            ) AS item
        FROM public.vehicles v
        LEFT JOIN public.vehicle_categories vc
            ON vc.school_id = v.school_id
            AND (vc.id = v.category_id OR (v.category_id IS NULL AND LOWER(TRIM(vc.name)) = LOWER(TRIM(COALESCE(v.vehicle_type, '')))))
        LEFT JOIN LATERAL (
            SELECT tr1.* FROM public.transport_routes tr1
            WHERE tr1.school_id = v.school_id AND tr1.vehicle_id = v.id
            ORDER BY tr1.updated_at DESC NULLS LAST LIMIT 1
        ) tr ON TRUE
        LEFT JOIN public.drivers drv
            ON drv.school_id = v.school_id
            AND (drv.id = COALESCE(v.driver_id, tr.driver_id) OR (v.driver_id IS NULL AND tr.driver_id IS NULL AND drv.assigned_vehicle_id = v.id))
        LEFT JOIN public.profiles p ON p.id = drv.profile_id
        LEFT JOIN LATERAL (
            SELECT to_jsonb(l.*) AS loc_json FROM public.vehicle_location_logs l
            WHERE l.vehicle_id = v.id AND l.school_id = v.school_id
            ORDER BY l.recorded_at DESC LIMIT 1
        ) loc ON TRUE
        WHERE v.school_id = p_school_id
          AND (v_ls IS NULL OR LOWER(COALESCE(v.live_status, 'offline')) = v_ls)
          AND (
              v_search IS NULL
              OR LOWER(COALESCE(v.bus_number, '') || ' ' || COALESCE(v.registration_no, '') || ' ' || COALESCE(v.vehicle_no, '') || ' ' || COALESCE(p.full_name, v.driver_name, '') || ' ' || COALESCE(tr.route_name, '')) LIKE '%' || v_search || '%'
          )
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'bus_number' THEN LOWER(COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'bus_number' THEN LOWER(COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'registration_no' THEN LOWER(COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'registration_no' THEN LOWER(COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('vehicle_type', 'category_name') THEN LOWER(COALESCE(vc.name, v.vehicle_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('vehicle_type', 'category_name') THEN LOWER(COALESCE(vc.name, v.vehicle_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'fuel_type' THEN LOWER(COALESCE(NULLIF(v.fuel_type, ''), vc.fuel_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'fuel_type' THEN LOWER(COALESCE(NULLIF(v.fuel_type, ''), vc.fuel_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(NULLIF(v.driver_name, ''), p.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(NULLIF(v.driver_name, ''), p.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'route_name' THEN LOWER(COALESCE(tr.route_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'route_name' THEN LOWER(COALESCE(tr.route_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'live_status' THEN LOWER(COALESCE(v.live_status, 'offline')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'live_status' THEN LOWER(COALESCE(v.live_status, 'offline')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(v.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(v.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('total_capacity', 'seating_capacity', 'capacity') THEN COALESCE(v.total_capacity, v.seating_capacity, vc.capacity, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('total_capacity', 'seating_capacity', 'capacity') THEN COALESCE(v.total_capacity, v.seating_capacity, vc.capacity, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'odometer_km' THEN COALESCE(v.odometer_km, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'odometer_km' THEN COALESCE(v.odometer_km, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('speed', 'speed_kmh') THEN COALESCE((loc.loc_json->>'speed')::double precision, v.speed, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('speed', 'speed_kmh') THEN COALESCE((loc.loc_json->>'speed')::double precision, v.speed, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('current_location', 'location') THEN
                CASE WHEN COALESCE((loc.loc_json->>'latitude')::double precision, v.current_lat) IS NOT NULL
                     THEN ROUND(COALESCE((loc.loc_json->>'latitude')::double precision, v.current_lat)::numeric, 3)::text || ', ' || ROUND(COALESCE((loc.loc_json->>'longitude')::double precision, v.current_lng)::numeric, 3)::text
                     ELSE 'Depot' END
            END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('current_location', 'location') THEN
                CASE WHEN COALESCE((loc.loc_json->>'latitude')::double precision, v.current_lat) IS NOT NULL
                     THEN ROUND(COALESCE((loc.loc_json->>'latitude')::double precision, v.current_lat)::numeric, 3)::text || ', ' || ROUND(COALESCE((loc.loc_json->>'longitude')::double precision, v.current_lng)::numeric, 3)::text
                     ELSE 'Depot' END
            END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(v.updated_at, v.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(v.updated_at, v.created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('recorded_at', 'last_ping_at') THEN COALESCE((loc.loc_json->>'recorded_at')::timestamptz, v.last_ping_at, v.updated_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('recorded_at', 'last_ping_at') THEN COALESCE((loc.loc_json->>'recorded_at')::timestamptz, v.last_ping_at, v.updated_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN v.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN v.created_at END DESC NULLS LAST,
            COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, '') ASC
    ) sub;

    RETURN v_rows;
END;
$function$;

-- ============================================================================
-- 2. TRANSPORT: VEHICLE DOCUMENTS (adds uploaded_on, uploaded_at, created_at,
--    updated_at, document_name, and sorts status by computed_status)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_transport_list_documents(
    p_school_id uuid,
    p_vehicle_id uuid DEFAULT NULL::uuid,
    p_document_type text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'expiry_date',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'expiry_date');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(d.*) || jsonb_build_object(
                'bus_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'vehicles', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'computed_status', CASE
                    WHEN d.expiry_date IS NOT NULL AND d.expiry_date < CURRENT_DATE THEN 'Expired'
                    WHEN d.expiry_date IS NOT NULL AND d.expiry_date <= CURRENT_DATE + 30 THEN 'Expiring Soon'
                    ELSE COALESCE(NULLIF(d.status, ''), 'Valid')
                END
            ) AS item
        FROM public.vehicle_documents d
        LEFT JOIN public.vehicles v ON v.id = d.vehicle_id
        WHERE d.school_id = p_school_id
          AND (p_vehicle_id IS NULL OR d.vehicle_id = p_vehicle_id)
          AND (p_document_type IS NULL OR d.document_type = p_document_type)
          AND (p_status IS NULL OR LOWER(d.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('vehicle_no', 'bus_number') THEN LOWER(COALESCE(v.registration_no, v.bus_number, v.vehicle_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('vehicle_no', 'bus_number') THEN LOWER(COALESCE(v.registration_no, v.bus_number, v.vehicle_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'document_type' THEN LOWER(COALESCE(d.document_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'document_type' THEN LOWER(COALESCE(d.document_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('document_number', 'document_no', 'document_name') THEN LOWER(COALESCE(NULLIF(d.document_name, ''), d.document_no, d.document_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('document_number', 'document_no', 'document_name') THEN LOWER(COALESCE(NULLIF(d.document_name, ''), d.document_no, d.document_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('status', 'computed_status') THEN LOWER(CASE
                WHEN d.expiry_date IS NOT NULL AND d.expiry_date < CURRENT_DATE THEN 'Expired'
                WHEN d.expiry_date IS NOT NULL AND d.expiry_date <= CURRENT_DATE + 30 THEN 'Expiring Soon'
                ELSE COALESCE(NULLIF(d.status, ''), 'Valid')
            END) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('status', 'computed_status') THEN LOWER(CASE
                WHEN d.expiry_date IS NOT NULL AND d.expiry_date < CURRENT_DATE THEN 'Expired'
                WHEN d.expiry_date IS NOT NULL AND d.expiry_date <= CURRENT_DATE + 30 THEN 'Expiring Soon'
                ELSE COALESCE(NULLIF(d.status, ''), 'Valid')
            END) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('issue_date', 'issued_date') THEN d.issued_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('issue_date', 'issued_date') THEN d.issued_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'expiry_date' THEN d.expiry_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'expiry_date' THEN d.expiry_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('uploaded_on', 'uploaded_at', 'created_at') THEN COALESCE(d.uploaded_on, d.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('uploaded_on', 'uploaded_at', 'created_at') THEN COALESCE(d.uploaded_on, d.created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(d.updated_at, d.uploaded_on, d.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(d.updated_at, d.uploaded_on, d.created_at) END DESC NULLS LAST,
            d.expiry_date ASC NULLS LAST, d.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

-- ============================================================================
-- 3. TRANSPORT: DRIVER PERFORMANCE (fixes overall_rating weighted score,
--    adds vehicle_no/vehicle/bus_number, status tier, updated_at, created_at)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_transport_list_driver_performance(
    p_school_id uuid,
    p_driver_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'updated_at',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'updated_at');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(dp.*) || jsonb_build_object(
                'vehicle_id', COALESCE(dp.vehicle_id, d.assigned_vehicle_id),
                'vehicles', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object(
                    'id', v.id,
                    'vehicle_no', COALESCE(NULLIF(v.vehicle_no, ''), v.registration_no, v.bus_number),
                    'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number),
                    'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.registration_no, v.vehicle_no)
                ) ELSE NULL END,
                'drivers', CASE WHEN d.id IS NOT NULL THEN jsonb_build_object(
                    'id', d.id,
                    'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                    'driver_code', d.driver_code,
                    'photo_url', p.avatar_url,
                    'phone', p.phone,
                    'status', d.status,
                    'assigned_vehicle_id', d.assigned_vehicle_id,
                    'transport_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object('id', v.id, 'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no), 'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)) ELSE NULL END,
                    'bus_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object('id', v.id, 'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no), 'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)) ELSE NULL END
                ) ELSE NULL END,
                'transport_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object('id', v.id, 'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no), 'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)) ELSE NULL END,
                'bus_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object('id', v.id, 'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no), 'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)) ELSE NULL END
            ) AS item
        FROM public.driver_performance dp
        LEFT JOIN public.drivers d ON d.id = dp.driver_id
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        LEFT JOIN public.vehicles v ON v.id = COALESCE(dp.vehicle_id, d.assigned_vehicle_id)
        WHERE dp.school_id = p_school_id
          AND (p_driver_id IS NULL OR dp.driver_id = p_driver_id)
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('vehicle', 'vehicle_no', 'bus_number', 'assigned_vehicle') THEN LOWER(COALESCE(v.vehicle_no, v.registration_no, v.bus_number, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('vehicle', 'vehicle_no', 'bus_number', 'assigned_vehicle') THEN LOWER(COALESCE(v.vehicle_no, v.registration_no, v.bus_number, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'attendance_score' THEN COALESCE(dp.attendance_score, 5.0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'attendance_score' THEN COALESCE(dp.attendance_score, 5.0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'safety_score' THEN COALESCE(dp.safety_score, 5.0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'safety_score' THEN COALESCE(dp.safety_score, 5.0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'route_adherence_score' THEN COALESCE(dp.route_adherence_score, 5.0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'route_adherence_score' THEN COALESCE(dp.route_adherence_score, 5.0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'vehicle_care_score' THEN COALESCE(dp.vehicle_care_score, 5.0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'vehicle_care_score' THEN COALESCE(dp.vehicle_care_score, 5.0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'feedback_score' THEN COALESCE(dp.feedback_score, 5.0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'feedback_score' THEN COALESCE(dp.feedback_score, 5.0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('overall_score', 'overall_rating', 'score') THEN (
                COALESCE(dp.attendance_score, 5.0) * 0.20
                + COALESCE(dp.safety_score, 5.0) * 0.30
                + COALESCE(dp.route_adherence_score, 5.0) * 0.20
                + COALESCE(dp.vehicle_care_score, 5.0) * 0.15
                + COALESCE(dp.feedback_score, 5.0) * 0.15
            ) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('overall_score', 'overall_rating', 'score') THEN (
                COALESCE(dp.attendance_score, 5.0) * 0.20
                + COALESCE(dp.safety_score, 5.0) * 0.30
                + COALESCE(dp.route_adherence_score, 5.0) * 0.20
                + COALESCE(dp.vehicle_care_score, 5.0) * 0.15
                + COALESCE(dp.feedback_score, 5.0) * 0.15
            ) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN
                CASE
                    WHEN (COALESCE(dp.attendance_score, 5.0) * 0.20 + COALESCE(dp.safety_score, 5.0) * 0.30 + COALESCE(dp.route_adherence_score, 5.0) * 0.20 + COALESCE(dp.vehicle_care_score, 5.0) * 0.15 + COALESCE(dp.feedback_score, 5.0) * 0.15) >= 4.5 THEN 'excellent'
                    WHEN (COALESCE(dp.attendance_score, 5.0) * 0.20 + COALESCE(dp.safety_score, 5.0) * 0.30 + COALESCE(dp.route_adherence_score, 5.0) * 0.20 + COALESCE(dp.vehicle_care_score, 5.0) * 0.15 + COALESCE(dp.feedback_score, 5.0) * 0.15) >= 3.5 THEN 'good'
                    WHEN (COALESCE(dp.attendance_score, 5.0) * 0.20 + COALESCE(dp.safety_score, 5.0) * 0.30 + COALESCE(dp.route_adherence_score, 5.0) * 0.20 + COALESCE(dp.vehicle_care_score, 5.0) * 0.15 + COALESCE(dp.feedback_score, 5.0) * 0.15) >= 2.5 THEN 'average'
                    ELSE 'poor'
                END
            END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN
                CASE
                    WHEN (COALESCE(dp.attendance_score, 5.0) * 0.20 + COALESCE(dp.safety_score, 5.0) * 0.30 + COALESCE(dp.route_adherence_score, 5.0) * 0.20 + COALESCE(dp.vehicle_care_score, 5.0) * 0.15 + COALESCE(dp.feedback_score, 5.0) * 0.15) >= 4.5 THEN 'excellent'
                    WHEN (COALESCE(dp.attendance_score, 5.0) * 0.20 + COALESCE(dp.safety_score, 5.0) * 0.30 + COALESCE(dp.route_adherence_score, 5.0) * 0.20 + COALESCE(dp.vehicle_care_score, 5.0) * 0.15 + COALESCE(dp.feedback_score, 5.0) * 0.15) >= 3.5 THEN 'good'
                    WHEN (COALESCE(dp.attendance_score, 5.0) * 0.20 + COALESCE(dp.safety_score, 5.0) * 0.30 + COALESCE(dp.route_adherence_score, 5.0) * 0.20 + COALESCE(dp.vehicle_care_score, 5.0) * 0.15 + COALESCE(dp.feedback_score, 5.0) * 0.15) >= 2.5 THEN 'average'
                    ELSE 'poor'
                END
            END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'trips_completed' THEN COALESCE(dp.trips_completed, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'trips_completed' THEN COALESCE(dp.trips_completed, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(dp.updated_at, dp.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(dp.updated_at, dp.created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN dp.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN dp.created_at END DESC NULLS LAST,
            dp.updated_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

-- ============================================================================
-- 4. TRANSPORT: DRIVERS, DRIVER DOCS, TRAINING, VIOLATIONS, CATEGORIES, ETC.
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_transport_list_drivers(
    p_school_id uuid,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'name',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'name');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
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
            ) AS item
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
          AND (p_status IS NULL OR LOWER(d.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('name', 'full_name') THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('name', 'full_name') THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_code' THEN LOWER(COALESCE(d.driver_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_code' THEN LOWER(COALESCE(d.driver_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'phone' THEN LOWER(COALESCE(p.phone, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'phone' THEN LOWER(COALESCE(p.phone, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'license_no' THEN LOWER(COALESCE(d.license_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'license_no' THEN LOWER(COALESCE(d.license_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'license_type' THEN LOWER(COALESCE(d.license_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'license_type' THEN LOWER(COALESCE(d.license_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(d.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(d.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('assigned_vehicle', 'bus_number') THEN LOWER(COALESCE(v.bus_number, v.registration_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('assigned_vehicle', 'bus_number') THEN LOWER(COALESCE(v.bus_number, v.registration_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'experience_years' THEN COALESCE(d.experience_years, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'experience_years' THEN COALESCE(d.experience_years, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'license_expiry_date' THEN d.license_expiry_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'license_expiry_date' THEN d.license_expiry_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'joined_date' THEN d.joined_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'joined_date' THEN d.joined_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(d.updated_at, d.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(d.updated_at, d.created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN d.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN d.created_at END DESC NULLS LAST,
            COALESCE(p.full_name, d.driver_code) ASC
    ) sub;
    RETURN v_res;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_driver_documents(
    p_school_id uuid,
    p_driver_id uuid DEFAULT NULL::uuid,
    p_document_type text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'expiry_date',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'expiry_date');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(dd.*) || jsonb_build_object(
                'drivers', jsonb_build_object(
                    'id', d.id,
                    'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                    'driver_code', d.driver_code,
                    'photo_url', p.avatar_url,
                    'phone', p.phone,
                    'status', d.status
                )
            ) AS item
        FROM public.driver_documents dd
        LEFT JOIN public.drivers d ON d.id = dd.driver_id
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        WHERE dd.school_id = p_school_id
          AND (p_driver_id IS NULL OR dd.driver_id = p_driver_id)
          AND (p_document_type IS NULL OR dd.document_type = p_document_type)
          AND (p_status IS NULL OR LOWER(dd.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'document_type' THEN LOWER(COALESCE(dd.document_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'document_type' THEN LOWER(COALESCE(dd.document_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('document_number', 'document_no') THEN LOWER(COALESCE(dd.document_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('document_number', 'document_no') THEN LOWER(COALESCE(dd.document_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'issuing_authority' THEN LOWER(COALESCE(dd.issuing_authority, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'issuing_authority' THEN LOWER(COALESCE(dd.issuing_authority, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(dd.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(dd.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('issue_date', 'issued_date') THEN dd.issued_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('issue_date', 'issued_date') THEN dd.issued_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'expiry_date' THEN dd.expiry_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'expiry_date' THEN dd.expiry_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('uploaded_on', 'created_at') THEN dd.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('uploaded_on', 'created_at') THEN dd.created_at END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(dd.updated_at, dd.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(dd.updated_at, dd.created_at) END DESC NULLS LAST,
            dd.expiry_date ASC NULLS LAST, dd.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_driver_training(
    p_school_id uuid,
    p_driver_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'start_date',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'start_date');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(dt.*) || jsonb_build_object(
                'drivers', CASE WHEN d.id IS NOT NULL THEN jsonb_build_object(
                    'id', d.id,
                    'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                    'driver_code', d.driver_code,
                    'photo_url', p.avatar_url,
                    'phone', p.phone,
                    'status', d.status
                ) ELSE NULL END
            ) AS item
        FROM public.driver_training dt
        LEFT JOIN public.drivers d ON d.id = dt.driver_id
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        WHERE dt.school_id = p_school_id
          AND (p_driver_id IS NULL OR dt.driver_id = p_driver_id)
          AND (p_status IS NULL OR LOWER(dt.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('training_program', 'training_title') THEN LOWER(COALESCE(dt.training_program, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('training_program', 'training_title') THEN LOWER(COALESCE(dt.training_program, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'training_type' THEN LOWER(COALESCE(dt.training_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'training_type' THEN LOWER(COALESCE(dt.training_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'provider' THEN LOWER(COALESCE(dt.provider, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'provider' THEN LOWER(COALESCE(dt.provider, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(dt.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(dt.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('certificate_url', 'certificate', 'cert') THEN (CASE WHEN NULLIF(TRIM(COALESCE(dt.certificate_url, '')), '') IS NOT NULL THEN 1 ELSE 0 END) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('certificate_url', 'certificate', 'cert') THEN (CASE WHEN NULLIF(TRIM(COALESCE(dt.certificate_url, '')), '') IS NOT NULL THEN 1 ELSE 0 END) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'start_date' THEN dt.start_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'start_date' THEN dt.start_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'end_date' THEN dt.end_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'end_date' THEN dt.end_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('next_due_date', 'due_date') THEN dt.next_due_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('next_due_date', 'due_date') THEN dt.next_due_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(dt.updated_at, dt.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(dt.updated_at, dt.created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN dt.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN dt.created_at END DESC NULLS LAST,
            dt.start_date DESC NULLS LAST, dt.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_driver_violations(
    p_school_id uuid,
    p_driver_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_severity text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'date_time',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'date_time');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(dv.*) || jsonb_build_object(
                'vehicle_id', COALESCE(dv.vehicle_id, d.assigned_vehicle_id),
                'vehicles', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object(
                    'id', v.id,
                    'vehicle_no', COALESCE(NULLIF(v.vehicle_no, ''), v.registration_no, v.bus_number),
                    'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number),
                    'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.registration_no, v.vehicle_no)
                ) ELSE NULL END,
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
            ) AS item
        FROM public.driver_violations dv
        LEFT JOIN public.drivers d ON d.id = dv.driver_id
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        LEFT JOIN public.vehicles v ON v.id = COALESCE(dv.vehicle_id, d.assigned_vehicle_id)
        LEFT JOIN public.transport_routes r ON r.id = dv.route_id
        WHERE dv.school_id = p_school_id
          AND (p_driver_id IS NULL OR dv.driver_id = p_driver_id)
          AND (p_status IS NULL OR LOWER(dv.status) = LOWER(p_status))
          AND (p_severity IS NULL OR LOWER(dv.severity) = LOWER(p_severity))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'violation_type' THEN LOWER(COALESCE(dv.violation_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'violation_type' THEN LOWER(COALESCE(dv.violation_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'location' THEN LOWER(COALESCE(dv.location, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'location' THEN LOWER(COALESCE(dv.location, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('vehicle', 'vehicle_no', 'bus_number') THEN LOWER(COALESCE(v.registration_no, v.bus_number, v.vehicle_no, r.route_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('vehicle', 'vehicle_no', 'bus_number') THEN LOWER(COALESCE(v.registration_no, v.bus_number, v.vehicle_no, r.route_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'severity' THEN LOWER(COALESCE(dv.severity, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'severity' THEN LOWER(COALESCE(dv.severity, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(dv.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(dv.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'fine_amount' THEN COALESCE(dv.fine_amount, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'fine_amount' THEN COALESCE(dv.fine_amount, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('date_time', 'incident_date') THEN dv.date_time END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('date_time', 'incident_date') THEN dv.date_time END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(dv.updated_at, dv.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(dv.updated_at, dv.created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN dv.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN dv.created_at END DESC NULLS LAST,
            dv.date_time DESC NULLS LAST, dv.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_categories(
    p_school_id uuid,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'name',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'name');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(vc.*) || jsonb_build_object(
                'total_vehicles', cnt_tbl.cnt,
                'vehicle_count', cnt_tbl.cnt
            ) AS item
        FROM public.vehicle_categories vc
        CROSS JOIN LATERAL (
            SELECT COUNT(*)::int AS cnt
            FROM public.vehicles v
            WHERE v.school_id = p_school_id
              AND (
                  v.category_id = vc.id
                  OR (
                      v.category_id IS NULL
                      AND (
                          LOWER(TRIM(COALESCE(v.vehicle_type, ''))) = LOWER(TRIM(vc.name))
                          OR (
                              NULLIF(TRIM(COALESCE(vc.category_code, '')), '') IS NOT NULL
                              AND LOWER(TRIM(COALESCE(v.vehicle_type, ''))) = LOWER(TRIM(vc.category_code))
                          )
                      )
                  )
              )
        ) cnt_tbl
        WHERE vc.school_id = p_school_id
          AND (p_status IS NULL OR LOWER(vc.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'name' THEN LOWER(COALESCE(vc.name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'name' THEN LOWER(COALESCE(vc.name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'category_code' THEN LOWER(COALESCE(vc.category_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'category_code' THEN LOWER(COALESCE(vc.category_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('description', 'vehicle_type') THEN LOWER(COALESCE(vc.description, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('description', 'vehicle_type') THEN LOWER(COALESCE(vc.description, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'fuel_type' THEN LOWER(COALESCE(vc.fuel_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'fuel_type' THEN LOWER(COALESCE(vc.fuel_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'transmission' THEN LOWER(COALESCE(vc.transmission, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'transmission' THEN LOWER(COALESCE(vc.transmission, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'luggage_capacity' THEN LOWER(COALESCE(vc.luggage_capacity, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'luggage_capacity' THEN LOWER(COALESCE(vc.luggage_capacity, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(vc.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(vc.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('capacity', 'seating_capacity') THEN COALESCE(vc.capacity, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('capacity', 'seating_capacity') THEN COALESCE(vc.capacity, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('total_vehicles', 'vehicle_count') THEN cnt_tbl.cnt END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('total_vehicles', 'vehicle_count') THEN cnt_tbl.cnt END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(vc.updated_at, vc.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(vc.updated_at, vc.created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN vc.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN vc.created_at END DESC NULLS LAST,
            vc.name ASC
    ) sub;
    RETURN v_res;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_routes(
    p_school_id uuid,
    p_status text DEFAULT NULL::text,
    p_area text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'route_code',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_res jsonb;
    v_s text := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_area text := NULLIF(LOWER(TRIM(COALESCE(p_area, ''))), '');
    v_stat text := NULLIF(LOWER(TRIM(COALESCE(p_status, ''))), '');
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'route_code');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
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
                'stops_count', sc.cnt,
                'students_assigned_count', stc.cnt,
                'type', COALESCE(r.route_type, 'Pickup & Drop')
            ) AS item
        FROM public.transport_routes r
        LEFT JOIN public.drivers d ON d.id = r.driver_id
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        LEFT JOIN public.vehicles v ON v.id = COALESCE(r.vehicle_id, d.assigned_vehicle_id) AND v.school_id = p_school_id
        CROSS JOIN LATERAL (
            SELECT COUNT(*)::int AS cnt FROM public.transport_route_stops s
            WHERE s.route_id = r.id AND COALESCE(s.status, 'Active') != 'Deleted'
        ) sc
        CROSS JOIN LATERAL (
            SELECT COUNT(*)::int AS cnt FROM public.student_transport st
            WHERE st.transport_route_id = r.id OR st.route_id = r.id
        ) stc
        WHERE r.school_id = p_school_id
          AND (v_stat IS NULL OR v_stat = 'all' OR LOWER(r.status) = v_stat)
          AND (v_area IS NULL OR v_area = 'all' OR LOWER(COALESCE(r.area_zone, '')) LIKE '%' || v_area || '%')
          AND (
              v_s IS NULL
              OR LOWER(COALESCE(r.route_code, '') || ' ' || COALESCE(r.route_name, '') || ' ' || COALESCE(r.area_zone, '') || ' ' || COALESCE(v.bus_number, v.registration_no, '') || ' ' || COALESCE(p.full_name, v.driver_name, '')) LIKE '%' || v_s || '%'
          )
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'route_code' THEN LOWER(COALESCE(r.route_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'route_code' THEN LOWER(COALESCE(r.route_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'route_name' THEN LOWER(COALESCE(r.route_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'route_name' THEN LOWER(COALESCE(r.route_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'area_zone' THEN LOWER(COALESCE(r.area_zone, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'area_zone' THEN LOWER(COALESCE(r.area_zone, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('route_type', 'type') THEN LOWER(COALESCE(r.route_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('route_type', 'type') THEN LOWER(COALESCE(r.route_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'bus_number' THEN LOWER(COALESCE(v.bus_number, v.registration_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'bus_number' THEN LOWER(COALESCE(v.bus_number, v.registration_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, v.driver_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, v.driver_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(r.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(r.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'distance_km' THEN COALESCE(r.distance_km, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'distance_km' THEN COALESCE(r.distance_km, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'stops_count' THEN sc.cnt END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'stops_count' THEN sc.cnt END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('students_assigned_count', 'students_count') THEN stc.cnt END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('students_assigned_count', 'students_count') THEN stc.cnt END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(r.updated_at, r.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(r.updated_at, r.created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN r.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN r.created_at END DESC NULLS LAST,
            COALESCE(r.route_code, r.route_name, '') ASC
    ) sub;

    RETURN v_res;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_stops(
    p_school_id uuid DEFAULT NULL::uuid,
    p_route_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_stop_type text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_include_deleted boolean DEFAULT false,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 20,
    p_sort_by text DEFAULT 'stop_order',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_school_id UUID := COALESCE(p_school_id, public.fn_transport_default_school_id());
    v_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_page_size INT := LEAST(500, GREATEST(1, COALESCE(p_page_size, 20)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_total INT := 0;
    v_stops JSONB := '[]'::jsonb;
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'stop_order');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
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
        SELECT * FROM enriched e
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
        SELECT * FROM enriched e
        WHERE v_search IS NULL
           OR LOWER(COALESCE(e.computed_stop_code, '')) LIKE '%' || v_search || '%'
           OR LOWER(COALESCE(e.stop_name, '')) LIKE '%' || v_search || '%'
           OR LOWER(COALESCE(e.route_name, '')) LIKE '%' || v_search || '%'
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'stop_code' THEN LOWER(COALESCE(e.computed_stop_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'stop_code' THEN LOWER(COALESCE(e.computed_stop_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'stop_name' THEN LOWER(COALESCE(e.stop_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'stop_name' THEN LOWER(COALESCE(e.stop_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'route_name' THEN LOWER(COALESCE(e.route_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'route_name' THEN LOWER(COALESCE(e.route_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'stop_type' THEN LOWER(COALESCE(e.stop_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'stop_type' THEN LOWER(COALESCE(e.stop_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(e.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(e.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'estimated_arrival' THEN e.estimated_arrival END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'estimated_arrival' THEN e.estimated_arrival END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'stop_order' THEN COALESCE(e.stop_order, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'stop_order' THEN COALESCE(e.stop_order, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'travel_time_mins' THEN COALESCE(e.travel_time_mins, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'travel_time_mins' THEN COALESCE(e.travel_time_mins, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'distance_from_prev_km' THEN COALESCE(e.distance_from_prev_km, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'distance_from_prev_km' THEN COALESCE(e.distance_from_prev_km, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(e.updated_at, e.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(e.updated_at, e.created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN e.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN e.created_at END DESC NULLS LAST,
            e.stop_order ASC, e.created_at ASC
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
$function$;

-- ============================================================================
-- 5. EXAMS: ADMIN/TEACHER PAGED + DB-SORTED SP + STUDENT PORTAL + MONITORING
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_exams_list_admin_paged(
    p_school_id uuid,
    p_teacher_id uuid DEFAULT NULL::uuid,
    p_status_tab text DEFAULT 'all',
    p_type text DEFAULT NULL::text,
    p_class_name text DEFAULT NULL::text,
    p_start_date date DEFAULT NULL::date,
    p_end_date date DEFAULT NULL::date,
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'date',
    p_sort_order text DEFAULT 'desc',
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := LOWER(COALESCE(NULLIF(TRIM(COALESCE(p_sort_by, '')), ''), 'date'));
    v_sd text := CASE WHEN LOWER(COALESCE(p_sort_order, 'asc')) = 'desc' THEN 'DESC' ELSE 'ASC' END;
    v_tab text := LOWER(COALESCE(NULLIF(TRIM(p_status_tab), ''), 'all'));
    v_type text := NULLIF(TRIM(COALESCE(p_type, '')), '');
    v_class text := NULLIF(TRIM(COALESCE(p_class_name, '')), '');
    v_status text := NULLIF(TRIM(COALESCE(p_status, '')), '');
    v_search text := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_page int := GREATEST(COALESCE(p_page, 1), 1);
    v_size int := COALESCE(p_page_size, 10);
    v_offset int := GREATEST(v_page - 1, 0) * GREATEST(v_size, 1);
    v_total_count int := 0;
    v_total_pages int := 1;
    v_tab_counts jsonb;
    v_kpis jsonb;
    v_rows jsonb := '[]'::jsonb;
BEGIN
    WITH base AS (
        SELECT
            e.*,
            COALESCE(NULLIF(e.subject_name, ''), NULLIF(s.name, ''), 'General') AS resolved_subject,
            CASE
                WHEN jsonb_typeof(e.target_classes) = 'array' AND jsonb_array_length(e.target_classes) > 0
                THEN COALESCE((SELECT string_agg(val, ', ') FROM jsonb_array_elements_text(e.target_classes) val), 'All Classes')
                WHEN NULLIF(TRIM(COALESCE(e.target_classes::text, '')), '') IS NOT NULL AND e.target_classes::text NOT IN ('[]', 'null', '""')
                THEN TRIM(BOTH '"' FROM e.target_classes::text)
                ELSE COALESCE(NULLIF(s.class, ''), 'All Classes')
            END AS resolved_class,
            CASE
                WHEN COALESCE(NULLIF(e.status, ''), 'draft') = 'scheduled' OR COALESCE(NULLIF(e.schedule_status, ''), '') = 'scheduled' THEN 'Scheduled'
                WHEN COALESCE(NULLIF(e.status, ''), 'draft') IN ('ongoing', 'in_progress') OR COALESCE(NULLIF(e.schedule_status, ''), '') IN ('ongoing', 'in_progress') THEN 'Ongoing'
                WHEN COALESCE(NULLIF(e.status, ''), 'draft') IN ('completed', 'published') OR COALESCE(NULLIF(e.schedule_status, ''), '') IN ('completed', 'published') THEN 'Completed'
                ELSE INITCAP(COALESCE(NULLIF(e.status, ''), 'draft'))
            END AS status_display,
            CASE
                WHEN LOWER(COALESCE(NULLIF(e.exam_category, ''), NULLIF(e.paper_type, ''), NULLIF(e.exam_type, ''), 'Unit Test')) = 'offline' THEN 'Unit Test'
                WHEN LOWER(COALESCE(NULLIF(e.exam_category, ''), NULLIF(e.paper_type, ''), NULLIF(e.exam_type, ''), 'Unit Test')) IN ('online', 'final exam') THEN 'Term Exam'
                WHEN LOWER(COALESCE(NULLIF(e.exam_category, ''), NULLIF(e.paper_type, ''), NULLIF(e.exam_type, ''), 'Unit Test')) = 'practical exam' THEN 'Practical'
                ELSE COALESCE(NULLIF(e.exam_category, ''), NULLIF(e.paper_type, ''), NULLIF(e.exam_type, ''), 'Unit Test')
            END AS resolved_type,
            (SELECT COUNT(*)::int FROM public.exam_questions eq WHERE eq.exam_id = e.id) AS question_count
        FROM public.exams e
        LEFT JOIN public.subjects s ON s.id = e.subject_id
        WHERE e.school_id = p_school_id
          AND (p_teacher_id IS NULL OR e.teacher_id = p_teacher_id)
    ),
    tab_kpis AS (
        SELECT
            COUNT(*)::int AS all_cnt,
            COUNT(*) FILTER (WHERE status_display = 'Scheduled')::int AS up_cnt,
            COUNT(*) FILTER (WHERE status_display = 'Ongoing')::int AS on_cnt,
            COUNT(*) FILTER (WHERE status_display = 'Completed')::int AS comp_cnt,
            COALESCE(SUM(COALESCE(total_students_appeared, 0)), 0)::int AS total_appeared,
            COALESCE(ROUND(AVG(COALESCE(average_score, 0.0))::numeric, 1), 0.0) AS avg_score,
            COALESCE(ROUND(AVG(COALESCE(pass_percentage, 0.0))::numeric, 1), 0.0) AS avg_pass
        FROM base
    ),
    filtered AS (
        SELECT * FROM base b
        WHERE (
            v_tab IN ('all', '')
            OR (v_tab IN ('upcoming', 'scheduled') AND b.status_display = 'Scheduled')
            OR (v_tab IN ('ongoing', 'in_progress') AND b.status_display = 'Ongoing')
            OR (v_tab IN ('completed', 'published') AND b.status_display = 'Completed')
        )
        AND (v_class IS NULL OR LOWER(v_class) IN ('all', 'all classes') OR LOWER(b.resolved_class) LIKE '%' || LOWER(v_class) || '%')
        AND (
            v_type IS NULL
            OR LOWER(v_type) IN ('all', 'all types')
            OR LOWER(b.resolved_type) LIKE '%' || LOWER(v_type) || '%'
            OR (LOWER(v_type) LIKE 'practical%' AND LOWER(b.resolved_type) = 'practical')
        )
        AND (
            v_status IS NULL
            OR LOWER(v_status) IN ('all', 'all status')
            OR LOWER(b.status_display) LIKE '%' || LOWER(v_status) || '%'
            OR LOWER(COALESCE(b.status, '')) LIKE '%' || LOWER(v_status) || '%'
        )
        AND (p_start_date IS NULL OR COALESCE(b.exam_date, b.start_time::date) >= p_start_date)
        AND (p_end_date IS NULL OR COALESCE(b.exam_date, b.start_time::date) <= p_end_date)
        AND (
            v_search IS NULL
            OR LOWER(COALESCE(b.title, '')) LIKE '%' || v_search || '%'
            OR LOWER(COALESCE(b.resolved_class, '')) LIKE '%' || v_search || '%'
            OR LOWER(COALESCE(b.resolved_subject, '')) LIKE '%' || v_search || '%'
            OR LOWER(COALESCE(b.exam_code, '')) LIKE '%' || v_search || '%'
        )
    ),
    counted AS (SELECT COUNT(*)::int AS cnt FROM filtered),
    ordered AS (
        SELECT *, ROW_NUMBER() OVER () AS rn
        FROM (
            SELECT * FROM filtered
            ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('title', 'exam_name', 'name') THEN LOWER(COALESCE(title, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('title', 'exam_name', 'name') THEN LOWER(COALESCE(title, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('class', 'class_name') THEN
                    LPAD(COALESCE(NULLIF(regexp_replace(resolved_class, '[^0-9]', '', 'g'), ''), '9999'), 6, '0') || ' ' || LOWER(resolved_class)
                END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('class', 'class_name') THEN
                    LPAD(COALESCE(NULLIF(regexp_replace(resolved_class, '[^0-9]', '', 'g'), ''), '9999'), 6, '0') || ' ' || LOWER(resolved_class)
                END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('subject', 'subject_name') THEN LOWER(resolved_subject) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('subject', 'subject_name') THEN LOWER(resolved_subject) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('type', 'exam_type', 'exam_category') THEN LOWER(resolved_type) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('type', 'exam_type', 'exam_category') THEN LOWER(resolved_type) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('date', 'exam_date') THEN COALESCE(exam_date, start_time::date) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('date', 'exam_date') THEN COALESCE(exam_date, start_time::date) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('time', 'start_time') THEN (start_time AT TIME ZONE 'UTC')::time END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('time', 'start_time') THEN (start_time AT TIME ZONE 'UTC')::time END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(status_display) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(status_display) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(updated_at, created_at) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(updated_at, created_at) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN created_at END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN created_at END DESC NULLS LAST,
                CASE WHEN status_display = 'Scheduled' THEN 0 WHEN status_display = 'Ongoing' THEN 1 ELSE 2 END ASC,
                COALESCE(exam_date, start_time::date) DESC NULLS LAST,
                created_at DESC
            LIMIT CASE WHEN v_size > 0 THEN v_size ELSE NULL END
            OFFSET CASE WHEN v_size > 0 THEN v_offset ELSE 0 END
        ) s
    )
    SELECT
        c.cnt,
        CASE WHEN v_size > 0 THEN GREATEST(1, CEIL(c.cnt::numeric / v_size)::int) ELSE 1 END,
        jsonb_build_object('all', tk.all_cnt, 'upcoming', tk.up_cnt, 'ongoing', tk.on_cnt, 'completed', tk.comp_cnt),
        jsonb_build_object(
            'total_exams', tk.all_cnt,
            'total_exams_change', '+0%',
            'total_students_appeared', tk.total_appeared,
            'total_students_appeared_change', '+0%',
            'average_score', tk.avg_score,
            'average_score_change', '+0%',
            'pass_percentage', tk.avg_pass,
            'pass_percentage_change', '+0%'
        ),
        COALESCE((SELECT jsonb_agg(to_jsonb(o.*) - 'rn' ORDER BY o.rn ASC) FROM ordered o), '[]'::jsonb)
    INTO v_total_count, v_total_pages, v_tab_counts, v_kpis, v_rows
    FROM counted c CROSS JOIN tab_kpis tk;

    RETURN jsonb_build_object(
        'exams', v_rows,
        'total_count', v_total_count,
        'page', v_page,
        'page_size', v_size,
        'total_pages', v_total_pages,
        'tab_counts', v_tab_counts,
        'kpis', v_kpis
    );
END;
$function$;

-- Update fn_get_student_exams_portal ORDER BY dynamically via block replacement
DO $block$
DECLARE
    v_def text;
BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'fn_get_student_exams_portal'
    LIMIT 1;
    IF v_def IS NOT NULL AND position('p_sort_by' in v_def) > 0 AND position('updated_at' in v_def) = 0 THEN
        v_def := replace(
            v_def,
            'CASE WHEN LOWER(COALESCE(p_sort_by, ''date'')) = ''date'' AND LOWER(COALESCE(p_sort_order, ''desc'')) <> ''asc'' THEN COALESCE(exam_date, start_time::DATE) END DESC NULLS LAST,',
            'CASE WHEN LOWER(COALESCE(p_sort_by, ''date'')) = ''date'' AND LOWER(COALESCE(p_sort_order, ''desc'')) <> ''asc'' THEN COALESCE(exam_date, start_time::DATE) END DESC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, ''date'')) = ''time'' AND LOWER(COALESCE(p_sort_order, ''desc'')) = ''asc'' THEN (start_time AT TIME ZONE ''UTC'')::TIME END ASC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, ''date'')) = ''time'' AND LOWER(COALESCE(p_sort_order, ''desc'')) <> ''asc'' THEN (start_time AT TIME ZONE ''UTC'')::TIME END DESC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, ''date'')) = ''class'' AND LOWER(COALESCE(p_sort_order, ''desc'')) = ''asc'' THEN LOWER(COALESCE(target_classes::TEXT, '''')) END ASC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, ''date'')) = ''class'' AND LOWER(COALESCE(p_sort_order, ''desc'')) <> ''asc'' THEN LOWER(COALESCE(target_classes::TEXT, '''')) END DESC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, ''date'')) IN (''updated_at'', ''last_updated'') AND LOWER(COALESCE(p_sort_order, ''desc'')) = ''asc'' THEN COALESCE(updated_at, created_at) END ASC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, ''date'')) IN (''updated_at'', ''last_updated'') AND LOWER(COALESCE(p_sort_order, ''desc'')) <> ''asc'' THEN COALESCE(updated_at, created_at) END DESC NULLS LAST,'
        );
        EXECUTE v_def;
    ELSIF v_def IS NOT NULL AND position('AT TIME ZONE ''Asia/Kolkata''' in v_def) > 0 THEN
        v_def := replace(v_def, '(start_time AT TIME ZONE ''Asia/Kolkata'')::TIME', '(start_time AT TIME ZONE ''UTC'')::TIME');
        EXECUTE v_def;
    END IF;
END $block$;

-- Update rpc_get_exam_monitoring_candidates to accept updated_at / last_updated alias
DO $block$
DECLARE
    v_def text;
BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'rpc_get_exam_monitoring_candidates'
    LIMIT 1;
    IF v_def IS NOT NULL AND position('''activity''' in v_def) > 0 THEN
        v_def := replace(v_def, 'LOWER(p_sort_by) = ''activity''', 'LOWER(p_sort_by) IN (''activity'', ''updated_at'', ''last_updated'')');
        v_def := replace(v_def, 'NOT IN (''name'', ''violations'', ''roll'', ''status'', ''activity'')', 'NOT IN (''name'', ''violations'', ''roll'', ''status'', ''activity'', ''updated_at'', ''last_updated'')');
        EXECUTE v_def;
    END IF;
END $block$;

-- ============================================================================
-- 6. VAULT SECRETS & PLATFORM TICKETS & CONTACT INBOX
-- ============================================================================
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
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('secret_name', 'name') THEN LOWER(COALESCE(v.secret_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('secret_name', 'name') THEN LOWER(COALESCE(v.secret_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('secret_path', 'path') THEN LOWER(COALESCE(v.secret_path, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('secret_path', 'path') THEN LOWER(COALESCE(v.secret_path, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'secret_type' THEN LOWER(COALESCE(v.secret_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'secret_type' THEN LOWER(COALESCE(v.secret_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'environment' THEN LOWER(COALESCE(v.environment, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'environment' THEN LOWER(COALESCE(v.environment, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(v.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(v.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'version' THEN COALESCE(v.version, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'version' THEN COALESCE(v.version, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN v.updated_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN v.updated_at END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN v.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN v.created_at END DESC NULLS LAST,
            v.updated_at DESC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$function$;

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
        CASE WHEN v_sd = 'ASC' AND v_sb IN ('path', 'secret_path') THEN LOWER(COALESCE(m.path, 'secret/data/' || LOWER(s.name), '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb IN ('path', 'secret_path') THEN LOWER(COALESCE(m.path, 'secret/data/' || LOWER(s.name), '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'secret_type' THEN LOWER(COALESCE(m.secret_type, 'API Key')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'secret_type' THEN LOWER(COALESCE(m.secret_type, 'API Key')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(m.status, 'Active')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(m.status, 'Active')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'scope' THEN LOWER(COALESCE(m.scope, 'global')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'scope' THEN LOWER(COALESCE(m.scope, 'global')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'version' THEN COALESCE(m.version, 1) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'version' THEN COALESCE(m.version, 1) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'next_rotation' THEN m.next_rotation END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'next_rotation' THEN m.next_rotation END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(s.updated_at, s.created_at) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(s.updated_at, s.created_at) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN s.created_at END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN s.created_at END DESC NULLS LAST,
        s.name ASC;
END;
$function$;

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
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('ticket_code', 'ticket_number') THEN LOWER(COALESCE(ticket_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('ticket_code', 'ticket_number') THEN LOWER(COALESCE(ticket_code, '')) END DESC NULLS LAST,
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
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('requested_by_name', 'requested_by') THEN LOWER(COALESCE(requested_by_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('requested_by_name', 'requested_by') THEN LOWER(COALESCE(requested_by_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('assigned_to_name', 'assigned_to') THEN LOWER(COALESCE(assigned_to_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('assigned_to_name', 'assigned_to') THEN LOWER(COALESCE(assigned_to_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(updated_at, created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(updated_at, created_at) END DESC NULLS LAST,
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

CREATE OR REPLACE FUNCTION public.fn_contact_admin_get_inbox(
    p_school_id uuid,
    p_actor_id uuid,
    p_actor_role text,
    p_filters jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_role TEXT := LOWER(COALESCE(p_actor_role, ''));
    v_view_all BOOLEAN := v_role IN ('super_admin', 'admin', 'director', 'principal');
    v_tab TEXT := UPPER(COALESCE(NULLIF(p_filters->>'tab', ''), 'ALL'));
    v_status TEXT := NULLIF(TRIM(COALESCE(p_filters->>'status', '')), '');
    v_priority TEXT := NULLIF(TRIM(COALESCE(p_filters->>'priority', '')), '');
    v_category TEXT := NULLIF(UPPER(TRIM(COALESCE(p_filters->>'category_code', ''))), '');
    v_dept TEXT := NULLIF(UPPER(TRIM(COALESCE(p_filters->>'department_code', ''))), '');
    v_campus_id UUID := NULLIF(p_filters->>'campus_id', '')::UUID;
    v_channel TEXT := NULLIF(TRIM(COALESCE(p_filters->>'source_channel', '')), '');
    v_sla_status TEXT := NULLIF(TRIM(COALESCE(p_filters->>'sla_status', '')), '');
    v_assigned_to TEXT := NULLIF(TRIM(COALESCE(p_filters->>'assigned_to', '')), '');
    v_search TEXT := NULLIF(TRIM(COALESCE(p_filters->>'search', '')), '');
    v_date_from TIMESTAMPTZ := NULLIF(p_filters->>'date_from', '')::TIMESTAMPTZ;
    v_date_to TIMESTAMPTZ := NULLIF(p_filters->>'date_to', '')::TIMESTAMPTZ;
    v_include_archived BOOLEAN := COALESCE((p_filters->>'include_archived')::BOOLEAN, FALSE);
    v_sort_by TEXT := LOWER(COALESCE(NULLIF(p_filters->>'sort_by', ''), 'created_at'));
    v_sort_order TEXT := LOWER(COALESCE(NULLIF(p_filters->>'sort_order', ''), 'desc'));
    v_page INTEGER := GREATEST(COALESCE((p_filters->>'page')::INTEGER, 1), 1);
    v_page_size INTEGER := LEAST(GREATEST(COALESCE((p_filters->>'page_size')::INTEGER, 10), 1), 100);
    v_offset INTEGER := (v_page - 1) * v_page_size;
    v_kpis JSONB;
    v_rows JSONB := '[]'::jsonb;
    v_total BIGINT := 0;
BEGIN
    SELECT jsonb_build_object(
        'total', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam),
        'new_count', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam AND cq.status IN ('New', 'Pending')),
        'assigned_to_me', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam AND cq.assigned_to = p_actor_id),
        'in_progress', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam AND cq.status IN ('Assigned', 'In Progress', 'Reopened')),
        'waiting_for_response', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam AND cq.status = 'Waiting for Response'),
        'resolved', COUNT(*) FILTER (WHERE NOT cq.is_archived AND cq.status IN ('Resolved', 'Closed')),
        'spam', COUNT(*) FILTER (WHERE cq.is_spam OR cq.status = 'Spam'),
        'unassigned', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam AND cq.assigned_to IS NULL AND cq.status NOT IN ('Resolved', 'Closed')),
        'overdue', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam AND cq.status NOT IN ('Resolved', 'Closed') AND cq.resolution_due_at < NOW())
    )
    INTO v_kpis
    FROM public.contact_queries cq
    WHERE (p_school_id IS NULL OR cq.school_id = p_school_id)
      AND (v_view_all OR cq.assigned_to = p_actor_id);

    WITH filtered AS (
        SELECT
            cq.*,
            COALESCE(ap.full_name, NULLIF(cq.assigned_team, '')) AS assignee_display,
            ap.avatar_url AS assignee_avatar,
            c.name AS campus_name,
            COALESCE(cat_lv.value_name, cq.category_code) AS category_label,
            COALESCE(dept_lv.value_name, cq.department_code) AS department_label,
            (SELECT COUNT(*) FROM public.contact_enquiry_attachments a WHERE a.query_id = cq.id) AS attachment_count,
            CASE
                WHEN cq.status IN ('Resolved', 'Closed') THEN 'Met'
                WHEN cq.resolution_due_at IS NOT NULL AND cq.resolution_due_at < NOW() THEN 'Overdue'
                WHEN cq.resolution_due_at IS NOT NULL AND cq.resolution_due_at <= (NOW() + INTERVAL '4 hours') THEN 'Due Soon'
                ELSE COALESCE(cq.sla_status, 'On Track')
            END AS computed_sla_status
        FROM public.contact_queries cq
        LEFT JOIN public.profiles ap ON ap.id = cq.assigned_to
        LEFT JOIN public.campuses c ON c.id = cq.campus_id
        LEFT JOIN public.lookup_keys cat_lk ON cat_lk.school_id = cq.school_id AND cat_lk.key_code = 'CONTACT_ENQUIRY_CATEGORY' AND cat_lk.deleted_at IS NULL
        LEFT JOIN public.lookup_values cat_lv ON cat_lv.lookup_key_id = cat_lk.id AND UPPER(cat_lv.value_code) = UPPER(COALESCE(cq.category_code, '')) AND cat_lv.deleted_at IS NULL
        LEFT JOIN public.lookup_keys dept_lk ON dept_lk.school_id = cq.school_id AND dept_lk.key_code = 'DEPARTMENT' AND dept_lk.deleted_at IS NULL
        LEFT JOIN public.lookup_values dept_lv ON dept_lv.lookup_key_id = dept_lk.id AND UPPER(dept_lv.value_code) = UPPER(COALESCE(cq.department_code, '')) AND dept_lv.deleted_at IS NULL
        WHERE (p_school_id IS NULL OR cq.school_id = p_school_id)
          AND (v_view_all OR cq.assigned_to = p_actor_id)
          AND (v_include_archived OR cq.is_archived = FALSE)
          AND (
              v_tab = 'ALL' AND NOT cq.is_spam AND cq.status <> 'Spam'
              OR v_tab = 'NEW' AND NOT cq.is_spam AND cq.status IN ('New', 'Pending')
              OR v_tab = 'ASSIGNED_TO_ME' AND NOT cq.is_spam AND cq.assigned_to = p_actor_id
              OR v_tab = 'IN_PROGRESS' AND NOT cq.is_spam AND cq.status IN ('Assigned', 'In Progress', 'Reopened')
              OR v_tab = 'WAITING' AND NOT cq.is_spam AND cq.status = 'Waiting for Response'
              OR v_tab = 'RESOLVED' AND cq.status IN ('Resolved', 'Closed')
              OR v_tab = 'SPAM' AND (cq.is_spam OR cq.status = 'Spam')
              OR v_tab = 'OVERDUE' AND NOT cq.is_spam AND cq.status NOT IN ('Resolved', 'Closed') AND cq.resolution_due_at < NOW()
              OR v_tab = 'UNASSIGNED' AND NOT cq.is_spam AND cq.assigned_to IS NULL AND cq.status NOT IN ('Resolved', 'Closed')
          )
          AND (v_status IS NULL OR LOWER(cq.status) = LOWER(v_status))
          AND (v_priority IS NULL OR LOWER(cq.priority) = LOWER(v_priority))
          AND (v_category IS NULL OR UPPER(COALESCE(cq.category_code, '')) = v_category)
          AND (v_dept IS NULL OR UPPER(COALESCE(cq.department_code, '')) = v_dept)
          AND (v_campus_id IS NULL OR cq.campus_id = v_campus_id)
          AND (v_channel IS NULL OR LOWER(COALESCE(cq.source_channel, '')) = LOWER(v_channel))
          AND (v_assigned_to IS NULL OR (
                (v_assigned_to = 'UNASSIGNED' AND cq.assigned_to IS NULL)
                OR (v_assigned_to = 'ME' AND cq.assigned_to = p_actor_id)
                OR (cq.assigned_to::TEXT = v_assigned_to)
          ))
          AND (v_date_from IS NULL OR cq.created_at >= v_date_from)
          AND (v_date_to IS NULL OR cq.created_at <= v_date_to)
          AND (v_search IS NULL OR (
                cq.full_name ILIKE ('%' || v_search || '%')
                OR cq.email ILIKE ('%' || v_search || '%')
                OR COALESCE(cq.mobile_number, '') ILIKE ('%' || v_search || '%')
                OR COALESCE(cq.reference_number, '') ILIKE ('%' || v_search || '%')
                OR cq.subject ILIKE ('%' || v_search || '%')
                OR cq.message ILIKE ('%' || v_search || '%')
          ))
    ),
    sla_filtered AS (
        SELECT * FROM filtered
        WHERE (v_sla_status IS NULL OR LOWER(computed_sla_status) = LOWER(v_sla_status))
    ),
    numbered AS (
        SELECT *, COUNT(*) OVER() AS total_cnt
        FROM sla_filtered
        ORDER BY
            CASE WHEN v_sort_by = 'full_name' AND v_sort_order = 'asc' THEN LOWER(COALESCE(full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by = 'full_name' AND v_sort_order = 'desc' THEN LOWER(COALESCE(full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by = 'subject' AND v_sort_order = 'asc' THEN LOWER(COALESCE(subject, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by = 'subject' AND v_sort_order = 'desc' THEN LOWER(COALESCE(subject, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by IN ('department', 'department_code', 'department_label') AND v_sort_order = 'asc' THEN LOWER(COALESCE(department_label, department_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by IN ('department', 'department_code', 'department_label') AND v_sort_order = 'desc' THEN LOWER(COALESCE(department_label, department_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by IN ('assigned_to', 'assignee', 'assignee_display') AND v_sort_order = 'asc' THEN LOWER(COALESCE(assignee_display, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by IN ('assigned_to', 'assignee', 'assignee_display') AND v_sort_order = 'desc' THEN LOWER(COALESCE(assignee_display, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by = 'priority' AND v_sort_order = 'asc' THEN (CASE priority WHEN 'Urgent' THEN 4 WHEN 'High' THEN 3 WHEN 'Medium' THEN 2 ELSE 1 END) END ASC NULLS LAST,
            CASE WHEN v_sort_by = 'priority' AND v_sort_order = 'desc' THEN (CASE priority WHEN 'Urgent' THEN 4 WHEN 'High' THEN 3 WHEN 'Medium' THEN 2 ELSE 1 END) END DESC NULLS LAST,
            CASE WHEN v_sort_by = 'status' AND v_sort_order = 'asc' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by = 'status' AND v_sort_order = 'desc' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by IN ('sla', 'sla_status') AND v_sort_order = 'asc' THEN LOWER(COALESCE(computed_sla_status, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by IN ('sla', 'sla_status') AND v_sort_order = 'desc' THEN LOWER(COALESCE(computed_sla_status, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by IN ('channel', 'source_channel') AND v_sort_order = 'asc' THEN LOWER(COALESCE(source_channel, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by IN ('channel', 'source_channel') AND v_sort_order = 'desc' THEN LOWER(COALESCE(source_channel, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by IN ('updated_at', 'last_updated') AND v_sort_order = 'asc' THEN COALESCE(updated_at, created_at) END ASC NULLS LAST,
            CASE WHEN v_sort_by IN ('updated_at', 'last_updated') AND v_sort_order = 'desc' THEN COALESCE(updated_at, created_at) END DESC NULLS LAST,
            CASE WHEN v_sort_by = 'created_at' AND v_sort_order = 'asc' THEN created_at END ASC,
            created_at DESC
        LIMIT v_page_size OFFSET v_offset
    )
    SELECT
        COALESCE(MAX(total_cnt), 0),
        COALESCE(jsonb_agg(
            jsonb_build_object(
                'id', n.id,
                'school_id', n.school_id,
                'campus_id', n.campus_id,
                'campus_name', n.campus_name,
                'reference_number', n.reference_number,
                'full_name', n.full_name,
                'email', n.email,
                'country_code', n.country_code,
                'mobile_number', n.mobile_number,
                'category_code', n.category_code,
                'category_label', n.category_label,
                'department_code', n.department_code,
                'department_label', n.department_label,
                'subject', n.subject,
                'message', n.message,
                'status', n.status,
                'priority', n.priority,
                'source_channel', n.source_channel,
                'assigned_to', n.assigned_to,
                'assigned_team', n.assigned_team,
                'assignee_display', n.assignee_display,
                'sla_status', n.computed_sla_status,
                'first_response_due_at', n.first_response_due_at,
                'resolution_due_at', n.resolution_due_at,
                'first_responded_at', n.first_responded_at,
                'resolved_at', n.resolved_at,
                'is_spam', n.is_spam,
                'is_archived', n.is_archived,
                'attachment_count', n.attachment_count,
                'internal_notes_summary', n.internal_notes_summary,
                'last_activity_at', n.last_activity_at,
                'created_at', n.created_at,
                'updated_at', n.updated_at
            )
        ), '[]'::jsonb)
    INTO v_total, v_rows
    FROM numbered n;

    RETURN jsonb_build_object(
        'success', TRUE,
        'kpis', v_kpis,
        'data', v_rows,
        'total', v_total,
        'page', v_page,
        'page_size', v_page_size
    );
END;
$function$;

-- ============================================================================
-- 7. HOSTEL REPORTS: ADD DB-SIDE SORTING ACROSS ALL 5 REPORT TYPES
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_hostel_get_reports_data(
    p_school_id uuid,
    p_report_type text,
    p_academic_year text DEFAULT '2024 - 2025'::text,
    p_start_date date DEFAULT NULL::date,
    p_end_date date DEFAULT NULL::date,
    p_sort_by text DEFAULT NULL::text,
    p_sort_order text DEFAULT 'ASC'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_result JSONB := '[]'::JSONB;
    v_sb TEXT := NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), '');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_order, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    IF p_report_type = 'occupancy' THEN
        SELECT COALESCE(jsonb_agg(row_data), '[]'::JSONB) INTO v_result
        FROM (
            SELECT
                b.name AS building_name,
                f.floor_name AS floor_name,
                r.room_number,
                r.room_type,
                r.target_capacity AS capacity,
                COALESCE(r.current_occupancy, 0) AS occupied_beds,
                GREATEST(r.target_capacity - COALESCE(r.current_occupancy, 0), 0) AS vacant_beds,
                r.operational_status AS room_status,
                r.monthly_fee,
                r.gender_restriction
            FROM public.hostel_rooms r
            JOIN public.hostel_buildings b ON b.id = r.building_id
            JOIN public.hostel_floors f ON f.id = r.floor_id
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
            ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'building_name' THEN LOWER(COALESCE(b.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'building_name' THEN LOWER(COALESCE(b.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'floor_name' THEN LOWER(COALESCE(f.floor_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'floor_name' THEN LOWER(COALESCE(f.floor_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'room_number' THEN LOWER(COALESCE(r.room_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'room_number' THEN LOWER(COALESCE(r.room_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'room_type' THEN LOWER(COALESCE(r.room_type, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'room_type' THEN LOWER(COALESCE(r.room_type, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'capacity' THEN COALESCE(r.target_capacity, 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'capacity' THEN COALESCE(r.target_capacity, 0) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'occupied_beds' THEN COALESCE(r.current_occupancy, 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'occupied_beds' THEN COALESCE(r.current_occupancy, 0) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'vacant_beds' THEN GREATEST(r.target_capacity - COALESCE(r.current_occupancy, 0), 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'vacant_beds' THEN GREATEST(r.target_capacity - COALESCE(r.current_occupancy, 0), 0) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('room_status', 'status') THEN LOWER(COALESCE(r.operational_status, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('room_status', 'status') THEN LOWER(COALESCE(r.operational_status, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'monthly_fee' THEN COALESCE(r.monthly_fee, 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'monthly_fee' THEN COALESCE(r.monthly_fee, 0) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'gender_restriction' THEN LOWER(COALESCE(r.gender_restriction, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'gender_restriction' THEN LOWER(COALESCE(r.gender_restriction, '')) END DESC NULLS LAST,
                b.name, f.floor_number, r.room_number
        ) row_data;

    ELSIF p_report_type = 'residents' THEN
        SELECT COALESCE(jsonb_agg(row_data), '[]'::JSONB) INTO v_result
        FROM (
            SELECT
                p.admission_number AS roll_no,
                COALESCE(p.full_name, 'Student') AS student_name,
                p.gender,
                COALESCE(p.class, 'N/A') AS class_name,
                b.name AS building_name,
                r.room_number,
                bd.bed_code AS bed_label,
                ha.check_in_date::DATE::TEXT AS admission_date,
                ha.monthly_fee,
                ha.fee_status,
                ha.allocation_status AS resident_status,
                p.father_name,
                p.mother_name,
                p.phone AS student_phone,
                COALESCE(p.emergency_contact_phone, p.father_phone) AS guardian_phone
            FROM public.hostel_allocations ha
            JOIN public.profiles p ON p.id = ha.student_id
            LEFT JOIN public.hostel_rooms r ON r.id = ha.room_id
            LEFT JOIN public.hostel_buildings b ON b.id = ha.building_id
            LEFT JOIN public.hostel_beds bd ON bd.id = ha.bed_id
            WHERE ha.school_id = p_school_id
              AND ha.allocation_status IN ('CHECKED_IN', 'CONFIRMED', 'RESERVED')
              AND ha.deleted_at IS NULL
            ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'roll_no' THEN LOWER(COALESCE(p.admission_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'roll_no' THEN LOWER(COALESCE(p.admission_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'student_name' THEN LOWER(COALESCE(p.full_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'student_name' THEN LOWER(COALESCE(p.full_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'class_name' THEN LOWER(COALESCE(p.class, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'class_name' THEN LOWER(COALESCE(p.class, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'building_name' THEN LOWER(COALESCE(b.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'building_name' THEN LOWER(COALESCE(b.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'room_number' THEN LOWER(COALESCE(r.room_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'room_number' THEN LOWER(COALESCE(r.room_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'bed_label' THEN LOWER(COALESCE(bd.bed_code, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'bed_label' THEN LOWER(COALESCE(bd.bed_code, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'admission_date' THEN ha.check_in_date END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'admission_date' THEN ha.check_in_date END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'fee_status' THEN LOWER(COALESCE(ha.fee_status, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'fee_status' THEN LOWER(COALESCE(ha.fee_status, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('resident_status', 'status') THEN LOWER(COALESCE(ha.allocation_status, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('resident_status', 'status') THEN LOWER(COALESCE(ha.allocation_status, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'guardian_phone' THEN LOWER(COALESCE(p.emergency_contact_phone, p.father_phone, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'guardian_phone' THEN LOWER(COALESCE(p.emergency_contact_phone, p.father_phone, '')) END DESC NULLS LAST,
                b.name, r.room_number, p.full_name
        ) row_data;

    ELSIF p_report_type = 'fee_defaulters' THEN
        SELECT COALESCE(jsonb_agg(row_data), '[]'::JSONB) INTO v_result
        FROM (
            SELECT
                p.admission_number AS roll_no,
                COALESCE(p.full_name, 'Student') AS student_name,
                b.name AS building_name,
                r.room_number,
                inv.invoice_number,
                inv.academic_year,
                inv.net_amount AS billed_amount,
                inv.paid_amount,
                inv.balance_amount AS pending_due,
                inv.due_date::TEXT AS due_date,
                inv.status AS payment_status,
                GREATEST(CURRENT_DATE - inv.due_date, 0) AS overdue_days
            FROM public.hostel_invoices inv
            JOIN public.profiles p ON p.id = inv.student_id
            LEFT JOIN public.hostel_allocations ha ON ha.student_id = inv.student_id
                AND ha.allocation_status IN ('CHECKED_IN', 'CONFIRMED')
                AND ha.deleted_at IS NULL
            LEFT JOIN public.hostel_rooms r ON r.id = ha.room_id
            LEFT JOIN public.hostel_buildings b ON b.id = ha.building_id
            WHERE inv.school_id = p_school_id
              AND inv.balance_amount > 0
              AND (p_academic_year IS NULL OR inv.academic_year = p_academic_year)
            ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'roll_no' THEN LOWER(COALESCE(p.admission_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'roll_no' THEN LOWER(COALESCE(p.admission_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'student_name' THEN LOWER(COALESCE(p.full_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'student_name' THEN LOWER(COALESCE(p.full_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'building_name' THEN LOWER(COALESCE(b.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'building_name' THEN LOWER(COALESCE(b.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'room_number' THEN LOWER(COALESCE(r.room_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'room_number' THEN LOWER(COALESCE(r.room_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'invoice_number' THEN LOWER(COALESCE(inv.invoice_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'invoice_number' THEN LOWER(COALESCE(inv.invoice_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'billed_amount' THEN COALESCE(inv.net_amount, 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'billed_amount' THEN COALESCE(inv.net_amount, 0) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'paid_amount' THEN COALESCE(inv.paid_amount, 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'paid_amount' THEN COALESCE(inv.paid_amount, 0) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'pending_due' THEN COALESCE(inv.balance_amount, 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'pending_due' THEN COALESCE(inv.balance_amount, 0) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'due_date' THEN inv.due_date END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'due_date' THEN inv.due_date END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('payment_status', 'status') THEN LOWER(COALESCE(inv.status, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('payment_status', 'status') THEN LOWER(COALESCE(inv.status, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'overdue_days' THEN GREATEST(CURRENT_DATE - inv.due_date, 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'overdue_days' THEN GREATEST(CURRENT_DATE - inv.due_date, 0) END DESC NULLS LAST,
                overdue_days DESC, pending_due DESC
        ) row_data;

    ELSIF p_report_type = 'movement' THEN
        SELECT COALESCE(jsonb_agg(row_data), '[]'::JSONB) INTO v_result
        FROM (
            SELECT
                p.admission_number AS roll_no,
                COALESCE(p.full_name, 'Student') AS student_name,
                lr.building_name,
                lr.room_number,
                lr.request_type,
                lr.request_subtype,
                lr.reason AS purpose,
                lr.destination,
                lr.start_at::TEXT AS departure_date,
                lr.expected_return_at::TEXT AS expected_return,
                lr.actual_return_at::TEXT AS actual_return,
                lr.request_number AS gate_pass_code,
                lr.status,
                lr.guardian_confirmed
            FROM public.hostel_leave_outing_requests lr
            JOIN public.profiles p ON p.id = lr.student_id
            WHERE lr.school_id = p_school_id AND lr.deleted_at IS NULL
              AND (p_start_date IS NULL OR lr.start_at::DATE >= p_start_date)
              AND (p_end_date IS NULL OR lr.start_at::DATE <= p_end_date)
            ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('gate_pass_code', 'request_number') THEN LOWER(COALESCE(lr.request_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('gate_pass_code', 'request_number') THEN LOWER(COALESCE(lr.request_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'roll_no' THEN LOWER(COALESCE(p.admission_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'roll_no' THEN LOWER(COALESCE(p.admission_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'student_name' THEN LOWER(COALESCE(p.full_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'student_name' THEN LOWER(COALESCE(p.full_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'building_name' THEN LOWER(COALESCE(lr.building_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'building_name' THEN LOWER(COALESCE(lr.building_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'room_number' THEN LOWER(COALESCE(lr.room_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'room_number' THEN LOWER(COALESCE(lr.room_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('request_type', 'request_subtype') THEN LOWER(COALESCE(lr.request_type, lr.request_subtype, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('request_type', 'request_subtype') THEN LOWER(COALESCE(lr.request_type, lr.request_subtype, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'purpose' THEN LOWER(COALESCE(lr.reason, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'purpose' THEN LOWER(COALESCE(lr.reason, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'destination' THEN LOWER(COALESCE(lr.destination, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'destination' THEN LOWER(COALESCE(lr.destination, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'departure_date' THEN lr.start_at END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'departure_date' THEN lr.start_at END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'expected_return' THEN lr.expected_return_at END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'expected_return' THEN lr.expected_return_at END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(lr.status, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(lr.status, '')) END DESC NULLS LAST,
                lr.start_at DESC, lr.created_at DESC
        ) row_data;

    ELSIF p_report_type = 'complaints' THEN
        SELECT COALESCE(jsonb_agg(row_data), '[]'::JSONB) INTO v_result
        FROM (
            SELECT
                c.complaint_number AS ticket_number,
                c.title,
                c.category,
                c.priority,
                c.status,
                c.room_number,
                c.building_name,
                COALESCE(p.full_name, 'Resident') AS student_name,
                c.primary_assignee_name AS assigned_staff,
                c.created_at::TEXT AS lodged_date,
                c.resolved_at::TEXT AS resolved_date,
                c.resolution_summary
            FROM public.hostel_complaints c
            LEFT JOIN public.profiles p ON p.id = c.reported_by_user_id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (p_start_date IS NULL OR c.created_at::DATE >= p_start_date)
              AND (p_end_date IS NULL OR c.created_at::DATE <= p_end_date)
            ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('ticket_number', 'complaint_number') THEN LOWER(COALESCE(c.complaint_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('ticket_number', 'complaint_number') THEN LOWER(COALESCE(c.complaint_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'title' THEN LOWER(COALESCE(c.title, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'title' THEN LOWER(COALESCE(c.title, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'category' THEN LOWER(COALESCE(c.category, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'category' THEN LOWER(COALESCE(c.category, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'priority' THEN LOWER(COALESCE(c.priority, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'priority' THEN LOWER(COALESCE(c.priority, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(c.status, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(c.status, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'building_name' THEN LOWER(COALESCE(c.building_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'building_name' THEN LOWER(COALESCE(c.building_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'room_number' THEN LOWER(COALESCE(c.room_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'room_number' THEN LOWER(COALESCE(c.room_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'student_name' THEN LOWER(COALESCE(p.full_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'student_name' THEN LOWER(COALESCE(p.full_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'assigned_staff' THEN LOWER(COALESCE(c.primary_assignee_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'assigned_staff' THEN LOWER(COALESCE(c.primary_assignee_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('lodged_date', 'created_at') THEN c.created_at END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('lodged_date', 'created_at') THEN c.created_at END DESC NULLS LAST,
                c.created_at DESC
        ) row_data;

    ELSE
        v_result := '[]'::JSONB;
    END IF;

    RETURN jsonb_build_object(
        'report_type', p_report_type,
        'record_count', jsonb_array_length(v_result),
        'records', v_result
    );
END;
$function$;

-- ============================================================================
-- 8. ACADEMIC CLASSES/SECTIONS/SUBJECTS/ROOMS + USERS + SCHOOLS UPDATED_AT PATCHES
-- ============================================================================
DO $block$
DECLARE
    v_def text;
BEGIN
    -- fn_get_academic_subjects: add updated_at / last_updated + classes_count + assigned_sections_count + teachers_count
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'fn_get_academic_subjects' LIMIT 1;
    IF v_def IS NOT NULL AND position('updated_at' in substring(v_def from position('ORDER BY' in v_def))) = 0 THEN
        v_def := replace(
            v_def,
            'CASE WHEN p_sort_by = ''created_at'' AND UPPER(p_sort_order) = ''DESC'' THEN s.created_at END DESC,',
            'CASE WHEN p_sort_by = ''created_at'' AND UPPER(p_sort_order) = ''DESC'' THEN s.created_at END DESC,
            CASE WHEN LOWER(p_sort_by) IN (''updated_at'', ''last_updated'') AND UPPER(p_sort_order) = ''ASC'' THEN COALESCE(s.updated_at, s.created_at) END ASC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) IN (''updated_at'', ''last_updated'') AND UPPER(p_sort_order) = ''DESC'' THEN COALESCE(s.updated_at, s.created_at) END DESC NULLS LAST,'
        );
        EXECUTE v_def;
    END IF;

    -- fn_get_academic_sections: add teacher_name, room_number, created_at, updated_at
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'fn_get_academic_sections' LIMIT 1;
    IF v_def IS NOT NULL AND position('room_number' in substring(v_def from position('ORDER BY' in v_def))) = 0 THEN
        v_def := replace(
            v_def,
            'CASE WHEN p_sort_by = ''status'' AND UPPER(p_sort_order) = ''DESC'' THEN LOWER(COALESCE(s.status, '''')) END DESC,',
            'CASE WHEN p_sort_by = ''status'' AND UPPER(p_sort_order) = ''DESC'' THEN LOWER(COALESCE(s.status, '''')) END DESC,
            CASE WHEN LOWER(p_sort_by) IN (''room'', ''room_number'', ''room_name'') AND UPPER(p_sort_order) = ''ASC'' THEN LOWER(COALESCE(r.name, s.room_number, '''')) END ASC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) IN (''room'', ''room_number'', ''room_name'') AND UPPER(p_sort_order) = ''DESC'' THEN LOWER(COALESCE(r.name, s.room_number, '''')) END DESC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) IN (''updated_at'', ''last_updated'') AND UPPER(p_sort_order) = ''ASC'' THEN COALESCE(s.updated_at, s.created_at) END ASC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) IN (''updated_at'', ''last_updated'') AND UPPER(p_sort_order) = ''DESC'' THEN COALESCE(s.updated_at, s.created_at) END DESC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) = ''created_at'' AND UPPER(p_sort_order) = ''ASC'' THEN s.created_at END ASC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) = ''created_at'' AND UPPER(p_sort_order) = ''DESC'' THEN s.created_at END DESC NULLS LAST,'
        );
        EXECUTE v_def;
    END IF;

    -- fn_get_academic_classes: add stage, status, updated_at, created_at
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'fn_get_academic_classes' LIMIT 1;
    IF v_def IS NOT NULL AND position('updated_at' in substring(v_def from position('ORDER BY' in v_def))) = 0 THEN
        v_def := replace(
            v_def,
            'CASE WHEN p_sort_by = ''code'' AND UPPER(p_sort_order) = ''DESC'' THEN c.code END DESC,',
            'CASE WHEN p_sort_by = ''code'' AND UPPER(p_sort_order) = ''DESC'' THEN c.code END DESC,
            CASE WHEN LOWER(p_sort_by) = ''stage'' AND UPPER(p_sort_order) = ''ASC'' THEN LOWER(COALESCE(c.stage, '''')) END ASC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) = ''stage'' AND UPPER(p_sort_order) = ''DESC'' THEN LOWER(COALESCE(c.stage, '''')) END DESC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) = ''status'' AND UPPER(p_sort_order) = ''ASC'' THEN LOWER(COALESCE(c.status, '''')) END ASC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) = ''status'' AND UPPER(p_sort_order) = ''DESC'' THEN LOWER(COALESCE(c.status, '''')) END DESC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) IN (''updated_at'', ''last_updated'') AND UPPER(p_sort_order) = ''ASC'' THEN COALESCE(c.updated_at, c.created_at) END ASC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) IN (''updated_at'', ''last_updated'') AND UPPER(p_sort_order) = ''DESC'' THEN COALESCE(c.updated_at, c.created_at) END DESC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) = ''created_at'' AND UPPER(p_sort_order) = ''ASC'' THEN c.created_at END ASC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) = ''created_at'' AND UPPER(p_sort_order) = ''DESC'' THEN c.created_at END DESC NULLS LAST,'
        );
        EXECUTE v_def;
    END IF;

    -- fn_get_academic_rooms: add floor, updated_at, created_at
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'fn_get_academic_rooms' LIMIT 1;
    IF v_def IS NOT NULL AND position('updated_at' in substring(v_def from position('ORDER BY' in v_def))) = 0 THEN
        v_def := replace(
            v_def,
            'CASE WHEN p_sort_by = ''capacity'' AND UPPER(p_sort_order) = ''DESC'' THEN r.capacity END DESC,',
            'CASE WHEN p_sort_by = ''capacity'' AND UPPER(p_sort_order) = ''DESC'' THEN r.capacity END DESC,
            CASE WHEN LOWER(p_sort_by) = ''floor'' AND UPPER(p_sort_order) = ''ASC'' THEN LOWER(COALESCE(r.floor, '''')) END ASC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) = ''floor'' AND UPPER(p_sort_order) = ''DESC'' THEN LOWER(COALESCE(r.floor, '''')) END DESC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) IN (''updated_at'', ''last_updated'') AND UPPER(p_sort_order) = ''ASC'' THEN COALESCE(r.updated_at, r.created_at) END ASC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) IN (''updated_at'', ''last_updated'') AND UPPER(p_sort_order) = ''DESC'' THEN COALESCE(r.updated_at, r.created_at) END DESC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) = ''created_at'' AND UPPER(p_sort_order) = ''ASC'' THEN r.created_at END ASC NULLS LAST,
            CASE WHEN LOWER(p_sort_by) = ''created_at'' AND UPPER(p_sort_order) = ''DESC'' THEN r.created_at END DESC NULLS LAST,'
        );
        EXECUTE v_def;
    END IF;

    -- fn_perf_get_users_list: add updated_at / last_updated alias
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'fn_perf_get_users_list' LIMIT 1;
    IF v_def IS NOT NULL AND position('''updated_at''' in v_def) = 0 THEN
        v_def := replace(
            v_def,
            'CASE WHEN v_sd = ''DESC'' AND v_sb = ''created_at'' THEN p.created_at END DESC NULLS LAST,',
            'CASE WHEN v_sd = ''DESC'' AND v_sb = ''created_at'' THEN p.created_at END DESC NULLS LAST,
            CASE WHEN v_sd = ''ASC'' AND v_sb IN (''updated_at'', ''last_updated'') THEN COALESCE(p.updated_at, p.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = ''DESC'' AND v_sb IN (''updated_at'', ''last_updated'') THEN COALESCE(p.updated_at, p.created_at) END DESC NULLS LAST,'
        );
        EXECUTE v_def;
    END IF;

    -- fn_transport_list_maintenance / fuel_logs / insurance_fitness / gps_devices / alerts / trips: ensure updated_at / last_updated
    FOR v_def IN
        SELECT pg_get_functiondef(p.oid)
        FROM pg_proc p
        WHERE p.pronamespace = 'public'::regnamespace
          AND p.proname IN (
              'fn_transport_list_maintenance',
              'fn_transport_list_fuel_logs',
              'fn_transport_list_gps_devices',
              'fn_transport_list_alerts',
              'fn_transport_list_trips'
          )
    LOOP
        IF position('''updated_at''' in v_def) = 0 THEN
            IF position('m.service_date DESC NULLS LAST, m.created_at DESC' in v_def) > 0 THEN
                v_def := replace(v_def, 'm.service_date DESC NULLS LAST, m.created_at DESC',
                    'CASE WHEN v_sd = ''ASC'' AND v_sb IN (''updated_at'', ''last_updated'') THEN COALESCE(m.updated_at, m.created_at) END ASC NULLS LAST, CASE WHEN v_sd = ''DESC'' AND v_sb IN (''updated_at'', ''last_updated'') THEN COALESCE(m.updated_at, m.created_at) END DESC NULLS LAST, CASE WHEN v_sd = ''ASC'' AND v_sb = ''created_at'' THEN m.created_at END ASC NULLS LAST, CASE WHEN v_sd = ''DESC'' AND v_sb = ''created_at'' THEN m.created_at END DESC NULLS LAST, m.service_date DESC NULLS LAST, m.created_at DESC');
                EXECUTE v_def;
            ELSIF position('f.filled_at DESC NULLS LAST, f.created_at DESC' in v_def) > 0 THEN
                v_def := replace(v_def, 'f.filled_at DESC NULLS LAST, f.created_at DESC',
                    'CASE WHEN v_sd = ''ASC'' AND v_sb IN (''updated_at'', ''last_updated'') THEN COALESCE(f.updated_at, f.created_at) END ASC NULLS LAST, CASE WHEN v_sd = ''DESC'' AND v_sb IN (''updated_at'', ''last_updated'') THEN COALESCE(f.updated_at, f.created_at) END DESC NULLS LAST, CASE WHEN v_sd = ''ASC'' AND v_sb = ''created_at'' THEN f.created_at END ASC NULLS LAST, CASE WHEN v_sd = ''DESC'' AND v_sb = ''created_at'' THEN f.created_at END DESC NULLS LAST, f.filled_at DESC NULLS LAST, f.created_at DESC');
                EXECUTE v_def;
            ELSIF position('g.created_at DESC' in v_def) > 0 THEN
                v_def := replace(v_def, 'THEN g.created_at END DESC NULLS LAST,',
                    'THEN g.created_at END DESC NULLS LAST,
            CASE WHEN v_sd = ''ASC'' AND v_sb IN (''updated_at'', ''last_updated'') THEN COALESCE(g.updated_at, g.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = ''DESC'' AND v_sb IN (''updated_at'', ''last_updated'') THEN COALESCE(g.updated_at, g.created_at) END DESC NULLS LAST,');
                EXECUTE v_def;
            ELSIF position('a.created_at DESC' in v_def) > 0 THEN
                v_def := replace(v_def, 'THEN a.created_at END DESC NULLS LAST,',
                    'THEN a.created_at END DESC NULLS LAST,
            CASE WHEN v_sd = ''ASC'' AND v_sb IN (''updated_at'', ''last_updated'') THEN COALESCE(a.updated_at, a.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = ''DESC'' AND v_sb IN (''updated_at'', ''last_updated'') THEN COALESCE(a.updated_at, a.created_at) END DESC NULLS LAST,');
                EXECUTE v_def;
            ELSIF position('t.created_at DESC' in v_def) > 0 THEN
                v_def := replace(v_def, 'THEN t.created_at END DESC NULLS LAST,',
                    'THEN t.created_at END DESC NULLS LAST,
            CASE WHEN v_sd = ''ASC'' AND v_sb IN (''updated_at'', ''last_updated'') THEN COALESCE(t.updated_at, t.created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = ''DESC'' AND v_sb IN (''updated_at'', ''last_updated'') THEN COALESCE(t.updated_at, t.created_at) END DESC NULLS LAST,');
                EXECUTE v_def;
            END IF;
        END IF;
    END LOOP;
END $block$;
