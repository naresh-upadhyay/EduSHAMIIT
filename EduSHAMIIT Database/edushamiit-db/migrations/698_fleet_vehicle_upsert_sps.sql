-- Migration 698: Fleet Vehicle Create & Update Stored Procedures
-- Fixes NameError/schema-drift on vehicle updates, restores bidirectional driver-profile sync,
-- preserves extended spec JSON in notes, and enforces strict multi-tenant & field validation.

CREATE OR REPLACE FUNCTION public.fn_transport_create_vehicle(
    p_school_id uuid,
    p_user_id uuid,
    p_payload jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_vehicle_id uuid := gen_random_uuid();
    v_reg_no text;
    v_bus_no text;
    v_vehicle_no text;
    v_cat_id uuid;
    v_cat_found_id uuid;
    v_cat_name text;
    v_cat_fuel text;
    v_cat_trans text;
    v_cat_luggage text;
    v_cat_cap integer;
    v_vtype_raw text;
    v_cap integer := 52;
    v_year integer;
    v_odo integer := 0;
    v_drv_input uuid;
    v_drv_found_id uuid;
    v_drv_lic text;
    v_drv_name text;
    v_drv_phone text;
    v_notes jsonb := '{}'::jsonb;
    v_extra_keys text[] := ARRAY[
        'fuel_tank_capacity', 'speed_governor', 'cctv_installed', 'panic_button',
        'first_aid_expiry', 'fire_extinguisher_expiry', 'last_serviced_date',
        'ownership_type', 'route_name'
    ];
    v_k text;
    v_row public.vehicles%ROWTYPE;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;

    v_reg_no := NULLIF(TRIM(COALESCE(p_payload->>'registration_no', '')), '');
    v_bus_no := NULLIF(TRIM(COALESCE(p_payload->>'bus_number', '')), '');
    v_vehicle_no := COALESCE(v_reg_no, v_bus_no, NULLIF(TRIM(COALESCE(p_payload->>'vehicle_no', '')), ''));

    IF v_vehicle_no IS NULL OR LENGTH(v_vehicle_no) < 2 THEN
        RAISE EXCEPTION 'Bus Number or Registration No. is required (min 2 chars)' USING ERRCODE = '22023';
    END IF;
    v_bus_no := COALESCE(v_bus_no, v_vehicle_no);
    v_reg_no := COALESCE(v_reg_no, v_vehicle_no);

    IF EXISTS (
        SELECT 1 FROM public.vehicles v
        WHERE v.school_id = p_school_id AND LOWER(TRIM(v.vehicle_no)) = LOWER(TRIM(v_vehicle_no))
    ) THEN
        RAISE EXCEPTION 'Vehicle "%" already exists in this institute', v_vehicle_no USING ERRCODE = '23505';
    END IF;

    -- Category lookup scoped to school_id
    IF NULLIF(TRIM(COALESCE(p_payload->>'category_id', '')), '') IS NOT NULL THEN
        BEGIN
            v_cat_id := (TRIM(p_payload->>'category_id'))::uuid;
        EXCEPTION WHEN OTHERS THEN
            v_cat_id := NULL;
        END;
    END IF;
    v_vtype_raw := NULLIF(TRIM(COALESCE(p_payload->>'vehicle_type', p_payload->>'category_name', '')), '');

    IF v_cat_id IS NOT NULL THEN
        SELECT vc.id, vc.name, vc.fuel_type, vc.transmission, vc.luggage_capacity, vc.capacity
        INTO v_cat_found_id, v_cat_name, v_cat_fuel, v_cat_trans, v_cat_luggage, v_cat_cap
        FROM public.vehicle_categories vc
        WHERE vc.school_id = p_school_id AND vc.id = v_cat_id
        LIMIT 1;
    END IF;
    IF v_cat_found_id IS NULL AND v_vtype_raw IS NOT NULL AND LOWER(v_vtype_raw) <> 'unassigned' THEN
        SELECT vc.id, vc.name, vc.fuel_type, vc.transmission, vc.luggage_capacity, vc.capacity
        INTO v_cat_found_id, v_cat_name, v_cat_fuel, v_cat_trans, v_cat_luggage, v_cat_cap
        FROM public.vehicle_categories vc
        WHERE vc.school_id = p_school_id
          AND (LOWER(TRIM(vc.name)) = LOWER(v_vtype_raw) OR LOWER(TRIM(COALESCE(vc.category_code, ''))) = LOWER(v_vtype_raw))
        LIMIT 1;
    END IF;

    IF NULLIF(TRIM(COALESCE(p_payload->>'total_capacity', p_payload->>'seating_capacity', '')), '') IS NOT NULL THEN
        BEGIN
            v_cap := (TRIM(COALESCE(p_payload->>'total_capacity', p_payload->>'seating_capacity')))::integer;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Seating capacity must be a whole number' USING ERRCODE = '22023';
        END;
        IF v_cap < 1 OR v_cap > 150 THEN
            RAISE EXCEPTION 'Seating capacity must be between 1 and 150' USING ERRCODE = '22023';
        END IF;
    ELSIF v_cat_found_id IS NOT NULL AND v_cat_cap IS NOT NULL THEN
        v_cap := v_cat_cap;
    END IF;

    IF NULLIF(TRIM(COALESCE(p_payload->>'year_of_mfg', p_payload->>'year', '')), '') IS NOT NULL THEN
        BEGIN
            v_year := (TRIM(COALESCE(p_payload->>'year_of_mfg', p_payload->>'year')))::integer;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Manufacturing year must be a valid 4-digit year' USING ERRCODE = '22023';
        END;
        IF v_year < 1980 OR v_year > (EXTRACT(YEAR FROM CURRENT_DATE)::int + 1) THEN
            RAISE EXCEPTION 'Manufacturing year must be between 1980 and %', (EXTRACT(YEAR FROM CURRENT_DATE)::int + 1) USING ERRCODE = '22023';
        END IF;
    END IF;

    IF NULLIF(TRIM(COALESCE(p_payload->>'odometer_km', '')), '') IS NOT NULL THEN
        BEGIN
            v_odo := (TRIM(p_payload->>'odometer_km'))::integer;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Odometer reading must be a whole number' USING ERRCODE = '22023';
        END;
        IF v_odo < 0 OR v_odo > 5000000 THEN
            RAISE EXCEPTION 'Odometer reading must be between 0 and 5,000,000 km' USING ERRCODE = '22023';
        END IF;
    END IF;

    IF NULLIF(TRIM(COALESCE(p_payload->>'driver_id', '')), '') IS NOT NULL
       AND LOWER(TRIM(p_payload->>'driver_id')) NOT IN ('none', 'null') THEN
        BEGIN
            v_drv_input := (TRIM(p_payload->>'driver_id'))::uuid;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Invalid driver identifier' USING ERRCODE = '22023';
        END;
        SELECT d.id, d.license_no, p.full_name, p.phone
        INTO v_drv_found_id, v_drv_lic, v_drv_name, v_drv_phone
        FROM public.drivers d
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        WHERE d.school_id = p_school_id
          AND (d.id = v_drv_input OR d.profile_id = v_drv_input)
        LIMIT 1;
        IF v_drv_found_id IS NULL THEN
            RAISE EXCEPTION 'Selected driver not found in this institute' USING ERRCODE = 'P0002';
        END IF;
    END IF;

    FOREACH v_k IN ARRAY v_extra_keys LOOP
        IF p_payload ? v_k AND p_payload->v_k IS NOT NULL THEN
            v_notes := v_notes || jsonb_build_object(v_k, p_payload->v_k);
        END IF;
    END LOOP;

    INSERT INTO public.vehicles (
        id, school_id, vehicle_no, bus_number, registration_no,
        category_id, vehicle_type, fuel_type, transmission, luggage_capacity,
        total_capacity, seating_capacity, status, live_status,
        chassis_no, engine_no, model, make_model, year, year_of_mfg,
        color, puc_no, permit_no, odometer_km,
        driver_id, driver_name, driver_phone, driver_license_no,
        notes, created_by, updated_by
    ) VALUES (
        v_vehicle_id,
        p_school_id,
        v_vehicle_no,
        v_bus_no,
        v_reg_no,
        v_cat_found_id,
        COALESCE(v_cat_name, NULLIF(v_vtype_raw, 'Unassigned')),
        COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'fuel_type', '')), ''), v_cat_fuel, 'Diesel'),
        COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'transmission', '')), ''), v_cat_trans, 'Manual'),
        COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'luggage_capacity', '')), ''), v_cat_luggage, '500 L'),
        v_cap,
        v_cap,
        COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'status', '')), ''), 'Active'),
        COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'live_status', '')), ''), 'offline'),
        NULLIF(TRIM(COALESCE(p_payload->>'chassis_no', '')), ''),
        NULLIF(TRIM(COALESCE(p_payload->>'engine_no', '')), ''),
        NULLIF(TRIM(COALESCE(p_payload->>'model', p_payload->>'make_model', '')), ''),
        NULLIF(TRIM(COALESCE(p_payload->>'make_model', p_payload->>'model', '')), ''),
        v_year,
        v_year,
        NULLIF(TRIM(COALESCE(p_payload->>'color', '')), ''),
        NULLIF(TRIM(COALESCE(p_payload->>'puc_no', '')), ''),
        NULLIF(TRIM(COALESCE(p_payload->>'permit_no', '')), ''),
        v_odo,
        v_drv_found_id,
        COALESCE(v_drv_name, NULLIF(TRIM(COALESCE(p_payload->>'driver_name', '')), '')),
        COALESCE(v_drv_phone, NULLIF(TRIM(COALESCE(p_payload->>'driver_phone', '')), '')),
        v_drv_lic,
        v_notes::text,
        p_user_id,
        p_user_id
    )
    RETURNING * INTO v_row;

    IF v_drv_found_id IS NOT NULL THEN
        UPDATE public.drivers
        SET assigned_vehicle_id = v_vehicle_id, updated_by = COALESCE(p_user_id, updated_by), updated_at = NOW()
        WHERE school_id = p_school_id AND id = v_drv_found_id;
    END IF;

    RETURN to_jsonb(v_row);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_transport_update_vehicle(
    p_school_id uuid,
    p_vehicle_id uuid,
    p_user_id uuid,
    p_payload jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_existing public.vehicles%ROWTYPE;
    v_reg_no text;
    v_bus_no text;
    v_vehicle_no text;
    v_cat_id uuid;
    v_cat_found_id uuid;
    v_cat_name text;
    v_cat_fuel text;
    v_cat_trans text;
    v_cat_luggage text;
    v_cat_cap integer;
    v_vtype_raw text;
    v_clear_cat boolean := false;
    v_cap integer;
    v_year integer;
    v_odo integer;
    v_drv_input uuid;
    v_drv_found_id uuid;
    v_drv_lic text;
    v_drv_name text;
    v_drv_phone text;
    v_driver_id uuid;
    v_driver_name text;
    v_driver_phone text;
    v_driver_lic text;
    v_notes jsonb := '{}'::jsonb;
    v_extra_keys text[] := ARRAY[
        'fuel_tank_capacity', 'speed_governor', 'cctv_installed', 'panic_button',
        'first_aid_expiry', 'fire_extinguisher_expiry', 'last_serviced_date',
        'ownership_type', 'route_name'
    ];
    v_k text;
    v_row public.vehicles%ROWTYPE;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_existing
    FROM public.vehicles
    WHERE id = p_vehicle_id AND school_id = p_school_id;

    IF v_existing.id IS NULL THEN
        RAISE EXCEPTION 'Vehicle not found' USING ERRCODE = 'P0002';
    END IF;

    IF v_existing.notes IS NOT NULL AND LEFT(TRIM(v_existing.notes), 1) = '{' THEN
        BEGIN
            v_notes := v_existing.notes::jsonb;
        EXCEPTION WHEN OTHERS THEN
            v_notes := '{}'::jsonb;
        END;
    END IF;

    v_reg_no := CASE WHEN p_payload ? 'registration_no'
        THEN NULLIF(TRIM(COALESCE(p_payload->>'registration_no', '')), '')
        ELSE v_existing.registration_no END;
    v_bus_no := CASE WHEN p_payload ? 'bus_number'
        THEN NULLIF(TRIM(COALESCE(p_payload->>'bus_number', '')), '')
        ELSE v_existing.bus_number END;
    v_vehicle_no := COALESCE(
        NULLIF(TRIM(COALESCE(p_payload->>'vehicle_no', '')), ''),
        v_reg_no,
        v_bus_no,
        v_existing.vehicle_no
    );

    IF v_vehicle_no IS NULL OR LENGTH(v_vehicle_no) < 2 THEN
        RAISE EXCEPTION 'Bus Number or Registration No. is required (min 2 chars)' USING ERRCODE = '22023';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.vehicles v
        WHERE v.school_id = p_school_id
          AND LOWER(TRIM(v.vehicle_no)) = LOWER(TRIM(v_vehicle_no))
          AND v.id <> p_vehicle_id
    ) THEN
        RAISE EXCEPTION 'Vehicle "%" already exists in this institute', v_vehicle_no USING ERRCODE = '23505';
    END IF;

    v_vtype_raw := NULLIF(TRIM(COALESCE(p_payload->>'vehicle_type', p_payload->>'category_name', '')), '');
    IF (p_payload ? 'category_id' AND p_payload->>'category_id' IS NULL)
       OR (p_payload ? 'vehicle_type' AND (p_payload->>'vehicle_type' IS NULL OR LOWER(COALESCE(v_vtype_raw, '')) = 'unassigned')) THEN
        v_clear_cat := true;
    END IF;

    IF NOT v_clear_cat THEN
        IF p_payload ? 'category_id' AND NULLIF(TRIM(COALESCE(p_payload->>'category_id', '')), '') IS NOT NULL THEN
            BEGIN
                v_cat_id := (TRIM(p_payload->>'category_id'))::uuid;
            EXCEPTION WHEN OTHERS THEN
                v_cat_id := NULL;
            END;
            IF v_cat_id IS NOT NULL THEN
                SELECT vc.id, vc.name, vc.fuel_type, vc.transmission, vc.luggage_capacity, vc.capacity
                INTO v_cat_found_id, v_cat_name, v_cat_fuel, v_cat_trans, v_cat_luggage, v_cat_cap
                FROM public.vehicle_categories vc
                WHERE vc.school_id = p_school_id AND vc.id = v_cat_id
                LIMIT 1;
            END IF;
        END IF;
        IF v_cat_found_id IS NULL AND v_vtype_raw IS NOT NULL THEN
            SELECT vc.id, vc.name, vc.fuel_type, vc.transmission, vc.luggage_capacity, vc.capacity
            INTO v_cat_found_id, v_cat_name, v_cat_fuel, v_cat_trans, v_cat_luggage, v_cat_cap
            FROM public.vehicle_categories vc
            WHERE vc.school_id = p_school_id
              AND (LOWER(TRIM(vc.name)) = LOWER(v_vtype_raw) OR LOWER(TRIM(COALESCE(vc.category_code, ''))) = LOWER(v_vtype_raw))
            LIMIT 1;
        END IF;
    END IF;

    IF p_payload ? 'total_capacity' OR p_payload ? 'seating_capacity' THEN
        IF NULLIF(TRIM(COALESCE(p_payload->>'total_capacity', p_payload->>'seating_capacity', '')), '') IS NOT NULL THEN
            BEGIN
                v_cap := (TRIM(COALESCE(p_payload->>'total_capacity', p_payload->>'seating_capacity')))::integer;
            EXCEPTION WHEN OTHERS THEN
                RAISE EXCEPTION 'Seating capacity must be a whole number' USING ERRCODE = '22023';
            END;
            IF v_cap < 1 OR v_cap > 150 THEN
                RAISE EXCEPTION 'Seating capacity must be between 1 and 150' USING ERRCODE = '22023';
            END IF;
        ELSE
            v_cap := COALESCE(v_cat_cap, v_existing.total_capacity, v_existing.seating_capacity, 52);
        END IF;
    ELSE
        v_cap := COALESCE(v_cat_cap, v_existing.total_capacity, v_existing.seating_capacity, 52);
    END IF;

    IF p_payload ? 'year_of_mfg' OR p_payload ? 'year' THEN
        IF NULLIF(TRIM(COALESCE(p_payload->>'year_of_mfg', p_payload->>'year', '')), '') IS NOT NULL THEN
            BEGIN
                v_year := (TRIM(COALESCE(p_payload->>'year_of_mfg', p_payload->>'year')))::integer;
            EXCEPTION WHEN OTHERS THEN
                RAISE EXCEPTION 'Manufacturing year must be a valid 4-digit year' USING ERRCODE = '22023';
            END;
            IF v_year < 1980 OR v_year > (EXTRACT(YEAR FROM CURRENT_DATE)::int + 1) THEN
                RAISE EXCEPTION 'Manufacturing year must be between 1980 and %', (EXTRACT(YEAR FROM CURRENT_DATE)::int + 1) USING ERRCODE = '22023';
            END IF;
        ELSE
            v_year := NULL;
        END IF;
    ELSE
        v_year := COALESCE(v_existing.year_of_mfg, v_existing.year);
    END IF;

    IF p_payload ? 'odometer_km' THEN
        IF NULLIF(TRIM(COALESCE(p_payload->>'odometer_km', '')), '') IS NOT NULL THEN
            BEGIN
                v_odo := (TRIM(p_payload->>'odometer_km'))::integer;
            EXCEPTION WHEN OTHERS THEN
                RAISE EXCEPTION 'Odometer reading must be a whole number' USING ERRCODE = '22023';
            END;
            IF v_odo < 0 OR v_odo > 5000000 THEN
                RAISE EXCEPTION 'Odometer reading must be between 0 and 5,000,000 km' USING ERRCODE = '22023';
            END IF;
        ELSE
            v_odo := 0;
        END IF;
    ELSE
        v_odo := COALESCE(v_existing.odometer_km, 0);
    END IF;

    v_driver_id := v_existing.driver_id;
    v_driver_name := v_existing.driver_name;
    v_driver_phone := v_existing.driver_phone;
    v_driver_lic := v_existing.driver_license_no;

    IF p_payload ? 'driver_id' THEN
        IF NULLIF(TRIM(COALESCE(p_payload->>'driver_id', '')), '') IS NULL
           OR LOWER(TRIM(p_payload->>'driver_id')) IN ('none', 'null') THEN
            v_driver_id := NULL;
            v_driver_name := NULL;
            v_driver_phone := NULL;
            v_driver_lic := NULL;
            UPDATE public.drivers
            SET assigned_vehicle_id = NULL, updated_by = COALESCE(p_user_id, updated_by), updated_at = NOW()
            WHERE school_id = p_school_id AND assigned_vehicle_id = p_vehicle_id;
        ELSE
            BEGIN
                v_drv_input := (TRIM(p_payload->>'driver_id'))::uuid;
            EXCEPTION WHEN OTHERS THEN
                RAISE EXCEPTION 'Invalid driver identifier' USING ERRCODE = '22023';
            END;
            SELECT d.id, d.license_no, p.full_name, p.phone
            INTO v_drv_found_id, v_drv_lic, v_drv_name, v_drv_phone
            FROM public.drivers d
            LEFT JOIN public.profiles p ON p.id = d.profile_id
            WHERE d.school_id = p_school_id
              AND (d.id = v_drv_input OR d.profile_id = v_drv_input)
            LIMIT 1;
            IF v_drv_found_id IS NULL THEN
                RAISE EXCEPTION 'Selected driver not found' USING ERRCODE = 'P0002';
            END IF;
            v_driver_id := v_drv_found_id;
            v_driver_name := COALESCE(v_drv_name, NULLIF(TRIM(COALESCE(p_payload->>'driver_name', '')), ''));
            v_driver_phone := COALESCE(v_drv_phone, NULLIF(TRIM(COALESCE(p_payload->>'driver_phone', '')), ''));
            v_driver_lic := v_drv_lic;

            UPDATE public.drivers
            SET assigned_vehicle_id = NULL, updated_by = COALESCE(p_user_id, updated_by), updated_at = NOW()
            WHERE school_id = p_school_id AND assigned_vehicle_id = p_vehicle_id AND id <> v_driver_id;

            UPDATE public.drivers
            SET assigned_vehicle_id = p_vehicle_id, updated_by = COALESCE(p_user_id, updated_by), updated_at = NOW()
            WHERE school_id = p_school_id AND id = v_driver_id;
        END IF;
    END IF;

    FOREACH v_k IN ARRAY v_extra_keys LOOP
        IF p_payload ? v_k THEN
            IF p_payload->v_k IS NULL OR TRIM(COALESCE(p_payload->>v_k, '')) = '' THEN
                v_notes := v_notes - v_k;
            ELSE
                v_notes := v_notes || jsonb_build_object(v_k, p_payload->v_k);
            END IF;
        END IF;
    END LOOP;

    UPDATE public.vehicles
    SET
        vehicle_no = v_vehicle_no,
        bus_number = COALESCE(v_bus_no, v_vehicle_no),
        registration_no = COALESCE(v_reg_no, v_vehicle_no),
        category_id = CASE
            WHEN v_clear_cat THEN NULL
            WHEN p_payload ? 'category_id' OR p_payload ? 'vehicle_type' THEN v_cat_found_id
            ELSE v_existing.category_id
        END,
        vehicle_type = CASE WHEN v_clear_cat THEN NULL ELSE COALESCE(v_cat_name, v_vtype_raw, v_existing.vehicle_type) END,
        fuel_type = COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'fuel_type', '')), ''), v_cat_fuel, v_existing.fuel_type, 'Diesel'),
        transmission = COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'transmission', '')), ''), v_cat_trans, v_existing.transmission, 'Manual'),
        luggage_capacity = CASE WHEN p_payload ? 'luggage_capacity' THEN NULLIF(TRIM(COALESCE(p_payload->>'luggage_capacity', '')), '') ELSE COALESCE(v_existing.luggage_capacity, v_cat_luggage) END,
        total_capacity = v_cap,
        seating_capacity = v_cap,
        status = COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'status', '')), ''), v_existing.status, 'Active'),
        live_status = COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'live_status', '')), ''), v_existing.live_status, 'offline'),
        chassis_no = CASE WHEN p_payload ? 'chassis_no' THEN NULLIF(TRIM(COALESCE(p_payload->>'chassis_no', '')), '') ELSE v_existing.chassis_no END,
        engine_no = CASE WHEN p_payload ? 'engine_no' THEN NULLIF(TRIM(COALESCE(p_payload->>'engine_no', '')), '') ELSE v_existing.engine_no END,
        model = CASE WHEN p_payload ? 'model' OR p_payload ? 'make_model' THEN NULLIF(TRIM(COALESCE(p_payload->>'model', p_payload->>'make_model', '')), '') ELSE v_existing.model END,
        make_model = CASE WHEN p_payload ? 'model' OR p_payload ? 'make_model' THEN NULLIF(TRIM(COALESCE(p_payload->>'make_model', p_payload->>'model', '')), '') ELSE v_existing.make_model END,
        year = v_year,
        year_of_mfg = v_year,
        color = CASE WHEN p_payload ? 'color' THEN NULLIF(TRIM(COALESCE(p_payload->>'color', '')), '') ELSE v_existing.color END,
        puc_no = CASE WHEN p_payload ? 'puc_no' THEN NULLIF(TRIM(COALESCE(p_payload->>'puc_no', '')), '') ELSE v_existing.puc_no END,
        permit_no = CASE WHEN p_payload ? 'permit_no' THEN NULLIF(TRIM(COALESCE(p_payload->>'permit_no', '')), '') ELSE v_existing.permit_no END,
        odometer_km = v_odo,
        driver_id = v_driver_id,
        driver_name = v_driver_name,
        driver_phone = v_driver_phone,
        driver_license_no = v_driver_lic,
        notes = v_notes::text,
        updated_by = COALESCE(p_user_id, v_existing.updated_by),
        updated_at = NOW()
    WHERE id = p_vehicle_id AND school_id = p_school_id
    RETURNING * INTO v_row;

    RETURN to_jsonb(v_row);
END;
$function$;
