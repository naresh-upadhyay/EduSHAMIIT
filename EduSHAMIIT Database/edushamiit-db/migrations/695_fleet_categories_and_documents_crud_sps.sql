-- Migration 695: Fleet Vehicle Categories (strict 0-vehicle deletion & no fake category fallback)
-- and Vehicle Documents full CRUD stored procedures.

CREATE OR REPLACE FUNCTION public.fn_transport_list_vehicles(
    p_school_id uuid,
    p_live_status text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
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
            AND (vc.id = v.category_id OR (v.category_id IS NULL AND LOWER(TRIM(vc.name)) = LOWER(TRIM(COALESCE(v.vehicle_type, '')))))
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
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_list_categories(
    p_school_id uuid,
    p_status text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
    SELECT COALESCE(jsonb_agg(
        to_jsonb(vc.*) || jsonb_build_object(
            'total_vehicles', (
                SELECT COUNT(*)::int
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
            ),
            'vehicle_count', (
                SELECT COUNT(*)::int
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
            )
        )
        ORDER BY vc.name ASC
    ), '[]'::jsonb)
    FROM public.vehicle_categories vc
    WHERE vc.school_id = p_school_id
      AND (p_status IS NULL OR LOWER(vc.status) = LOWER(p_status));
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_create_category(
    p_school_id uuid,
    p_actor text,
    p_data jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_name text := NULLIF(TRIM(COALESCE(p_data->>'name', '')), '');
    v_code text := NULLIF(TRIM(COALESCE(p_data->>'category_code', '')), '');
    v_row public.vehicle_categories%ROWTYPE;
BEGIN
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'message', 'school_id is required');
    END IF;
    IF v_name IS NULL THEN
        RETURN jsonb_build_object('success', false, 'message', 'Category name is required');
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.vehicle_categories
        WHERE school_id = p_school_id
          AND (LOWER(TRIM(name)) = LOWER(v_name)
               OR (v_code IS NOT NULL AND LOWER(TRIM(COALESCE(category_code, ''))) = LOWER(v_code)))
    ) THEN
        RETURN jsonb_build_object('success', false, 'message', 'A category with this name or code already exists in your institute');
    END IF;

    INSERT INTO public.vehicle_categories (
        id, school_id, name, description, capacity, fuel_type,
        category_code, transmission, luggage_capacity, status,
        created_by, updated_by
    ) VALUES (
        gen_random_uuid(),
        p_school_id,
        v_name,
        NULLIF(TRIM(COALESCE(p_data->>'description', '')), ''),
        GREATEST(1, COALESCE(NULLIF(TRIM(COALESCE(p_data->>'capacity', '')), '')::int, 52)),
        COALESCE(NULLIF(TRIM(COALESCE(p_data->>'fuel_type', '')), ''), 'Diesel'),
        v_code,
        COALESCE(NULLIF(TRIM(COALESCE(p_data->>'transmission', '')), ''), 'Manual'),
        COALESCE(NULLIF(TRIM(COALESCE(p_data->>'luggage_capacity', '')), ''), '500 L'),
        COALESCE(NULLIF(TRIM(COALESCE(p_data->>'status', '')), ''), 'Active'),
        COALESCE(NULLIF(p_actor, ''), 'Transport Manager'),
        COALESCE(NULLIF(p_actor, ''), 'Transport Manager')
    )
    RETURNING * INTO v_row;

    RETURN jsonb_build_object('success', true, 'data', to_jsonb(v_row) || jsonb_build_object('total_vehicles', 0, 'vehicle_count', 0));
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_update_category(
    p_school_id uuid,
    p_actor text,
    p_cat_id uuid,
    p_data jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_old public.vehicle_categories%ROWTYPE;
    v_row public.vehicle_categories%ROWTYPE;
BEGIN
    SELECT * INTO v_old
    FROM public.vehicle_categories
    WHERE id = p_cat_id AND school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'http_status', 404, 'message', 'Vehicle category not found');
    END IF;

    UPDATE public.vehicle_categories
    SET name = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'name', '')), ''), name),
        description = CASE WHEN p_data ? 'description' THEN NULLIF(TRIM(COALESCE(p_data->>'description', '')), '') ELSE description END,
        capacity = CASE WHEN NULLIF(TRIM(COALESCE(p_data->>'capacity', '')), '') IS NOT NULL THEN GREATEST(1, (p_data->>'capacity')::int) ELSE capacity END,
        fuel_type = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'fuel_type', '')), ''), fuel_type),
        category_code = CASE WHEN p_data ? 'category_code' THEN NULLIF(TRIM(COALESCE(p_data->>'category_code', '')), '') ELSE category_code END,
        transmission = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'transmission', '')), ''), transmission),
        luggage_capacity = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'luggage_capacity', '')), ''), luggage_capacity),
        status = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'status', '')), ''), status),
        updated_by = COALESCE(NULLIF(p_actor, ''), updated_by),
        updated_at = NOW()
    WHERE id = p_cat_id AND school_id = p_school_id
    RETURNING * INTO v_row;

    -- Keep linked vehicle display names synced cleanly when category is renamed
    IF v_row.name IS DISTINCT FROM v_old.name THEN
        UPDATE public.vehicles
        SET vehicle_type = v_row.name, updated_at = NOW()
        WHERE school_id = p_school_id AND category_id = p_cat_id;
    END IF;

    RETURN jsonb_build_object('success', true, 'message', 'Category updated', 'data', to_jsonb(v_row));
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_delete_category(
    p_school_id uuid,
    p_cat_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_cat public.vehicle_categories%ROWTYPE;
    v_assigned_count integer := 0;
BEGIN
    SELECT * INTO v_cat
    FROM public.vehicle_categories
    WHERE id = p_cat_id AND school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'http_status', 404, 'message', 'Vehicle category not found');
    END IF;

    SELECT COUNT(*)::int INTO v_assigned_count
    FROM public.vehicles v
    WHERE v.school_id = p_school_id
      AND (
          v.category_id = p_cat_id
          OR (
              v.category_id IS NULL
              AND (
                  LOWER(TRIM(COALESCE(v.vehicle_type, ''))) = LOWER(TRIM(v_cat.name))
                  OR (
                      NULLIF(TRIM(COALESCE(v_cat.category_code, '')), '') IS NOT NULL
                      AND LOWER(TRIM(COALESCE(v.vehicle_type, ''))) = LOWER(TRIM(v_cat.category_code))
                  )
              )
          )
      );

    IF v_assigned_count > 0 THEN
        RETURN jsonb_build_object(
            'success', false,
            'http_status', 400,
            'vehicle_count', v_assigned_count,
            'message', format('Cannot delete category "%s": %s vehicle(s) are assigned to it. Only categories with 0 vehicles can be deleted.', v_cat.name, v_assigned_count)
        );
    END IF;

    DELETE FROM public.vehicle_categories
    WHERE id = p_cat_id AND school_id = p_school_id;

    RETURN jsonb_build_object('success', true, 'message', 'Category deleted');
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_create_document(
    p_school_id uuid,
    p_user_id uuid,
    p_actor text,
    p_data jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_vehicle_id uuid := NULLIF(TRIM(COALESCE(p_data->>'vehicle_id', '')), '')::uuid;
    v_doc_type text := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'document_type', '')), ''), 'Registration');
    v_doc_no text := NULLIF(TRIM(COALESCE(p_data->>'document_no', '')), '');
    v_issued date := NULLIF(TRIM(COALESCE(p_data->>'issued_date', '')), '')::date;
    v_expiry date := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'expiry_date', '')), '')::date, (CURRENT_DATE + INTERVAL '365 days')::date);
    v_status text := COALESCE(NULLIF(TRIM(COALESCE(p_data->>'status', '')), ''), 'Valid');
    v_doc_id uuid;
    v_res jsonb;
BEGIN
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'http_status', 400, 'message', 'school_id is required');
    END IF;

    IF v_vehicle_id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'http_status', 400, 'message', 'Vehicle is required');
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.vehicles WHERE id = v_vehicle_id AND school_id = p_school_id) THEN
        RETURN jsonb_build_object('success', false, 'http_status', 404, 'message', 'Selected vehicle does not belong to your institute');
    END IF;

    IF v_doc_no IS NULL THEN
        RETURN jsonb_build_object('success', false, 'http_status', 400, 'message', 'Document number is required');
    END IF;

    INSERT INTO public.vehicle_documents (
        id, school_id, vehicle_id, document_type, document_name, document_no,
        issued_date, expiry_date, status, document_url, remarks, policy_no,
        provider, uploaded_by, uploaded_on, created_by, updated_by
    ) VALUES (
        gen_random_uuid(),
        p_school_id,
        v_vehicle_id,
        v_doc_type,
        COALESCE(NULLIF(TRIM(COALESCE(p_data->>'document_name', '')), ''), v_doc_type || ' Document'),
        v_doc_no,
        v_issued,
        v_expiry,
        v_status,
        NULLIF(TRIM(COALESCE(p_data->>'document_url', '')), ''),
        NULLIF(TRIM(COALESCE(p_data->>'remarks', '')), ''),
        NULLIF(TRIM(COALESCE(p_data->>'policy_no', '')), ''),
        NULLIF(TRIM(COALESCE(p_data->>'provider', '')), ''),
        COALESCE(NULLIF(TRIM(COALESCE(p_actor, '')), ''), 'Transport Manager'),
        NOW(),
        p_user_id,
        p_user_id
    )
    RETURNING id INTO v_doc_id;

    SELECT to_jsonb(d.*) || jsonb_build_object(
        'bus_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
        'vehicles', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END
    ) INTO v_res
    FROM public.vehicle_documents d
    LEFT JOIN public.vehicles v ON v.id = d.vehicle_id
    WHERE d.id = v_doc_id;

    RETURN jsonb_build_object('success', true, 'data', v_res, 'message', 'Document created');
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_update_document(
    p_school_id uuid,
    p_user_id uuid,
    p_doc_id uuid,
    p_data jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_vehicle_id uuid := NULLIF(TRIM(COALESCE(p_data->>'vehicle_id', '')), '')::uuid;
    v_existing public.vehicle_documents%ROWTYPE;
    v_res jsonb;
BEGIN
    SELECT * INTO v_existing
    FROM public.vehicle_documents
    WHERE id = p_doc_id AND school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'http_status', 404, 'message', 'Document not found');
    END IF;

    IF v_vehicle_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.vehicles WHERE id = v_vehicle_id AND school_id = p_school_id
    ) THEN
        RETURN jsonb_build_object('success', false, 'http_status', 404, 'message', 'Selected vehicle does not belong to your institute');
    END IF;

    UPDATE public.vehicle_documents
    SET vehicle_id = COALESCE(v_vehicle_id, vehicle_id),
        document_type = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'document_type', '')), ''), document_type),
        document_name = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'document_name', '')), ''), document_name),
        document_no = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'document_no', '')), ''), document_no),
        issued_date = CASE WHEN p_data ? 'issued_date' THEN NULLIF(TRIM(COALESCE(p_data->>'issued_date', '')), '')::date ELSE issued_date END,
        expiry_date = CASE WHEN NULLIF(TRIM(COALESCE(p_data->>'expiry_date', '')), '') IS NOT NULL THEN (p_data->>'expiry_date')::date ELSE expiry_date END,
        status = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'status', '')), ''), status),
        document_url = CASE WHEN p_data ? 'document_url' THEN COALESCE(NULLIF(TRIM(COALESCE(p_data->>'document_url', '')), ''), document_url) ELSE document_url END,
        remarks = CASE WHEN p_data ? 'remarks' THEN NULLIF(TRIM(COALESCE(p_data->>'remarks', '')), '') ELSE remarks END,
        policy_no = CASE WHEN p_data ? 'policy_no' THEN NULLIF(TRIM(COALESCE(p_data->>'policy_no', '')), '') ELSE policy_no END,
        provider = CASE WHEN p_data ? 'provider' THEN NULLIF(TRIM(COALESCE(p_data->>'provider', '')), '') ELSE provider END,
        updated_by = p_user_id,
        updated_at = NOW()
    WHERE id = p_doc_id AND school_id = p_school_id;

    SELECT to_jsonb(d.*) || jsonb_build_object(
        'bus_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
        'vehicles', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END
    ) INTO v_res
    FROM public.vehicle_documents d
    LEFT JOIN public.vehicles v ON v.id = d.vehicle_id
    WHERE d.id = p_doc_id;

    RETURN jsonb_build_object('success', true, 'data', v_res, 'message', 'Document updated');
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_delete_document(
    p_school_id uuid,
    p_doc_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_deleted uuid;
BEGIN
    DELETE FROM public.vehicle_documents
    WHERE id = p_doc_id AND school_id = p_school_id
    RETURNING id INTO v_deleted;

    IF v_deleted IS NULL THEN
        RETURN jsonb_build_object('success', false, 'http_status', 404, 'message', 'Document not found');
    END IF;

    RETURN jsonb_build_object('success', true, 'message', 'Document deleted', 'id', v_deleted);
END;
$function$;
