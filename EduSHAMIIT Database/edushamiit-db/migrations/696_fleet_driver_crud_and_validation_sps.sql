-- Migration 696: Fix sync_profile_to_driver() schema drift, scope driver_code uniqueness per school,
-- and add stored procedures for validated multi-tenant Driver CRUD.

-- 1. Scope driver_code & license_no uniqueness per school_id
ALTER TABLE public.drivers DROP CONSTRAINT IF EXISTS drivers_driver_code_key;

CREATE UNIQUE INDEX IF NOT EXISTS uq_drivers_school_driver_code
    ON public.drivers (school_id, UPPER(driver_code))
    WHERE school_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_drivers_school_license_no
    ON public.drivers (school_id, UPPER(license_no))
    WHERE school_id IS NOT NULL;

-- 2. Fix sync_profile_to_driver() trigger function to stop referencing removed columns
--    (name, email, phone, photo_url, date_of_birth, blood_group, address live on public.profiles)
CREATE OR REPLACE FUNCTION public.sync_profile_to_driver()
RETURNS trigger
LANGUAGE plpgsql
AS $function$
DECLARE
    v_driver_code text;
    v_temp_license text;
BEGIN
    IF (TG_OP = 'INSERT') THEN
        IF LOWER(COALESCE(NEW.role, '')) IN ('driver', 'bus_driver') AND NEW.school_id IS NOT NULL THEN
            v_driver_code := UPPER(COALESCE(
                NULLIF(TRIM(NEW.user_id), ''),
                'DRV-' || UPPER(SUBSTRING(REPLACE(NEW.id::text, '-', ''), 1, 6))
            ));

            IF EXISTS (
                SELECT 1 FROM public.drivers d
                WHERE d.school_id = NEW.school_id
                  AND UPPER(d.driver_code) = v_driver_code
                  AND d.profile_id IS DISTINCT FROM NEW.id
            ) THEN
                v_driver_code := LEFT(v_driver_code, 17) || '-' || UPPER(SUBSTRING(REPLACE(NEW.id::text, '-', ''), 1, 6));
            END IF;

            v_temp_license := 'DL-' || UPPER(SUBSTRING(REPLACE(NEW.id::text, '-', ''), 1, 10));

            INSERT INTO public.drivers (
                id,
                school_id,
                driver_code,
                license_no,
                license_type,
                status,
                joined_date,
                profile_id,
                created_by,
                updated_by
            ) VALUES (
                gen_random_uuid(),
                NEW.school_id,
                v_driver_code,
                v_temp_license,
                'LMV',
                CASE WHEN NEW.status = 'Inactive' THEN 'Inactive' ELSE 'Active' END,
                COALESCE(NEW.created_at::date, CURRENT_DATE),
                NEW.id,
                NEW.created_by,
                NEW.updated_by
            )
            ON CONFLICT (profile_id) DO UPDATE SET
                school_id = COALESCE(EXCLUDED.school_id, public.drivers.school_id),
                status = CASE
                    WHEN EXCLUDED.status = 'Inactive' THEN 'Inactive'
                    ELSE public.drivers.status
                END,
                updated_at = NOW();
        END IF;
        RETURN NEW;

    ELSIF (TG_OP = 'UPDATE') THEN
        IF LOWER(COALESCE(OLD.role, '')) IN ('driver', 'bus_driver')
           AND LOWER(COALESCE(NEW.role, '')) NOT IN ('driver', 'bus_driver') THEN
            DELETE FROM public.drivers WHERE profile_id = OLD.id;
        ELSIF LOWER(COALESCE(NEW.role, '')) IN ('driver', 'bus_driver') AND NEW.school_id IS NOT NULL THEN
            v_driver_code := UPPER(COALESCE(
                NULLIF(TRIM(NEW.user_id), ''),
                'DRV-' || UPPER(SUBSTRING(REPLACE(NEW.id::text, '-', ''), 1, 6))
            ));

            IF EXISTS (
                SELECT 1 FROM public.drivers d
                WHERE d.school_id = NEW.school_id
                  AND UPPER(d.driver_code) = v_driver_code
                  AND d.profile_id IS DISTINCT FROM NEW.id
            ) THEN
                v_driver_code := LEFT(v_driver_code, 17) || '-' || UPPER(SUBSTRING(REPLACE(NEW.id::text, '-', ''), 1, 6));
            END IF;

            IF EXISTS (SELECT 1 FROM public.drivers WHERE profile_id = NEW.id) THEN
                UPDATE public.drivers
                SET
                    school_id = COALESCE(NEW.school_id, school_id),
                    status = CASE WHEN NEW.status = 'Inactive' THEN 'Inactive' ELSE status END,
                    updated_by = COALESCE(NEW.updated_by, updated_by),
                    updated_at = NOW()
                WHERE profile_id = NEW.id;
            ELSE
                v_temp_license := 'DL-' || UPPER(SUBSTRING(REPLACE(NEW.id::text, '-', ''), 1, 10));
                INSERT INTO public.drivers (
                    id,
                    school_id,
                    driver_code,
                    license_no,
                    license_type,
                    status,
                    joined_date,
                    profile_id,
                    created_by,
                    updated_by
                ) VALUES (
                    gen_random_uuid(),
                    NEW.school_id,
                    v_driver_code,
                    v_temp_license,
                    'LMV',
                    CASE WHEN NEW.status = 'Inactive' THEN 'Inactive' ELSE 'Active' END,
                    COALESCE(NEW.created_at::date, CURRENT_DATE),
                    NEW.id,
                    NEW.created_by,
                    NEW.updated_by
                )
                ON CONFLICT (profile_id) DO NOTHING;
            END IF;
        END IF;
        RETURN NEW;

    ELSIF (TG_OP = 'DELETE') THEN
        DELETE FROM public.drivers WHERE profile_id = OLD.id;
        RETURN OLD;
    END IF;

    RETURN NULL;
END;
$function$;

-- 3. Internal helper to parse optional YYYY-MM-DD dates with clean validation errors
CREATE OR REPLACE FUNCTION public._fn_transport_parse_date(p_val text, p_label text)
RETURNS date
LANGUAGE plpgsql
IMMUTABLE
AS $function$
DECLARE
    v_clean text := NULLIF(TRIM(COALESCE(p_val, '')), '');
BEGIN
    IF v_clean IS NULL THEN
        RETURN NULL;
    END IF;
    IF v_clean !~ '^\d{4}-\d{2}-\d{2}$' THEN
        RAISE EXCEPTION '% must be in YYYY-MM-DD format', p_label USING ERRCODE = '22023';
    END IF;
    BEGIN
        RETURN v_clean::date;
    EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION '% is not a valid calendar date', p_label USING ERRCODE = '22023';
    END;
END;
$function$;

-- 4. Create Driver Stored Procedure (with full input & multi-tenant validation)
CREATE OR REPLACE FUNCTION public.fn_transport_create_driver(
    p_school_id uuid,
    p_user_id uuid,
    p_payload jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_driver_code text;
    v_name text;
    v_phone text;
    v_email text;
    v_photo_url text;
    v_license_no text;
    v_license_type text;
    v_issuing_authority text;
    v_exp_raw text;
    v_experience_years integer := 0;
    v_status text;
    v_blood_group text;
    v_aadhar_no text;
    v_address text;
    v_dob date;
    v_joined_date date;
    v_lic_issue date;
    v_lic_expiry date;
    v_assigned_veh_id uuid;
    v_profile_id uuid;
    v_prof_user_id text;
    v_driver_id uuid;
    v_result jsonb;
    v_existing_prof record;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;

    -- Required & validated text fields
    v_driver_code := UPPER(NULLIF(TRIM(COALESCE(p_payload->>'driver_code', '')), ''));
    IF v_driver_code IS NULL THEN
        v_driver_code := 'DRV-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::text, '-', ''), 1, 6));
    END IF;
    IF v_driver_code !~ '^[A-Z0-9][A-Z0-9_-]{2,23}$' THEN
        RAISE EXCEPTION 'Driver code must be 3-24 characters (letters, numbers, hyphens, or underscores)' USING ERRCODE = '22023';
    END IF;

    v_name := NULLIF(REGEXP_REPLACE(TRIM(COALESCE(p_payload->>'name', '')), '\s+', ' ', 'g'), '');
    IF v_name IS NULL OR LENGTH(v_name) < 2 OR LENGTH(v_name) > 80 OR v_name !~ '^[A-Za-z][A-Za-z\s.''-]{1,79}$' THEN
        RAISE EXCEPTION 'Full Name must be 2-80 characters containing only letters, spaces, dots, apostrophes, or hyphens' USING ERRCODE = '22023';
    END IF;

    v_phone := NULLIF(REGEXP_REPLACE(TRIM(COALESCE(p_payload->>'phone', '')), '[\s\-()]', '', 'g'), '');
    IF v_phone IS NULL OR v_phone !~ '^\+?[0-9]{10,15}$' OR v_phone ~ '^(\+?\d)\1+$' THEN
        RAISE EXCEPTION 'Phone number must be a valid 10 to 15 digit phone number' USING ERRCODE = '22023';
    END IF;

    v_email := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'email', ''))), '');
    IF v_email IS NOT NULL AND v_email !~ '^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$' THEN
        RAISE EXCEPTION 'Invalid email address format' USING ERRCODE = '22023';
    END IF;

    v_license_no := UPPER(NULLIF(REGEXP_REPLACE(TRIM(COALESCE(p_payload->>'license_no', '')), '\s+', ' ', 'g'), ''));
    IF v_license_no IS NULL
       OR LENGTH(v_license_no) < 6
       OR LENGTH(v_license_no) > 25
       OR v_license_no !~ '^[A-Z0-9][A-Z0-9\s\-]{4,24}$'
       OR v_license_no !~ '[A-Z]'
       OR v_license_no !~ '[0-9]' THEN
        RAISE EXCEPTION 'License number must be 6-25 alphanumeric characters containing both letters and digits (e.g. UP16-20200012345)' USING ERRCODE = '22023';
    END IF;

    v_license_type := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'license_type', '')), ''), 'LMV');
    IF v_license_type NOT IN ('LMV', 'HMV', 'HPMV', 'HTV', 'MCWG', 'Transport') THEN
        RAISE EXCEPTION 'Invalid license type "%"', v_license_type USING ERRCODE = '22023';
    END IF;

    v_status := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'status', '')), ''), 'Active');
    IF v_status NOT IN ('Active', 'On Duty', 'On Leave', 'Inactive') THEN
        RAISE EXCEPTION 'Invalid driver status "%"', v_status USING ERRCODE = '22023';
    END IF;

    v_exp_raw := NULLIF(TRIM(COALESCE(p_payload->>'experience_years', '')), '');
    IF v_exp_raw IS NOT NULL THEN
        IF v_exp_raw !~ '^[0-9]{1,2}$' THEN
            RAISE EXCEPTION 'Experience years must be a whole number between 0 and 60' USING ERRCODE = '22023';
        END IF;
        v_experience_years := v_exp_raw::integer;
        IF v_experience_years < 0 OR v_experience_years > 60 THEN
            RAISE EXCEPTION 'Experience years must be between 0 and 60' USING ERRCODE = '22023';
        END IF;
    END IF;

    v_blood_group := NULLIF(UPPER(TRIM(COALESCE(p_payload->>'blood_group', ''))), '');
    IF v_blood_group IS NOT NULL AND v_blood_group NOT IN ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-') THEN
        RAISE EXCEPTION 'Invalid blood group "%". Allowed: A+, A-, B+, B-, AB+, AB-, O+, O-', v_blood_group USING ERRCODE = '22023';
    END IF;

    v_aadhar_no := NULLIF(REGEXP_REPLACE(TRIM(COALESCE(p_payload->>'aadhar_no', '')), '[\s\-]', '', 'g'), '');
    IF v_aadhar_no IS NOT NULL THEN
        IF v_aadhar_no !~ '^[0-9]{12}$' OR v_aadhar_no ~ '^(\d)\1{11}$' THEN
            RAISE EXCEPTION 'Aadhar Card Number must be a valid 12-digit number' USING ERRCODE = '22023';
        END IF;
    END IF;

    v_issuing_authority := NULLIF(TRIM(COALESCE(p_payload->>'issuing_authority', '')), '');
    IF v_issuing_authority IS NOT NULL AND LENGTH(v_issuing_authority) > 80 THEN
        RAISE EXCEPTION 'Issuing authority must not exceed 80 characters' USING ERRCODE = '22023';
    END IF;

    v_address := NULLIF(TRIM(COALESCE(p_payload->>'address', '')), '');
    IF v_address IS NOT NULL AND LENGTH(v_address) > 300 THEN
        RAISE EXCEPTION 'Address must not exceed 300 characters' USING ERRCODE = '22023';
    END IF;

    v_photo_url := NULLIF(TRIM(COALESCE(p_payload->>'photo_url', '')), '');

    -- Dates & temporal consistency checks
    v_dob := public._fn_transport_parse_date(p_payload->>'date_of_birth', 'Date of birth');
    IF v_dob IS NOT NULL THEN
        IF v_dob > CURRENT_DATE - INTERVAL '18 years' THEN
            RAISE EXCEPTION 'Driver must be at least 18 years old' USING ERRCODE = '22023';
        END IF;
        IF v_dob < CURRENT_DATE - INTERVAL '85 years' THEN
            RAISE EXCEPTION 'Date of birth cannot be more than 85 years ago' USING ERRCODE = '22023';
        END IF;
    END IF;

    v_lic_issue := public._fn_transport_parse_date(p_payload->>'license_issue_date', 'License issue date');
    IF v_lic_issue IS NOT NULL AND v_lic_issue > (CURRENT_DATE + INTERVAL '1 day')::date THEN
        RAISE EXCEPTION 'License issue date cannot be in the future' USING ERRCODE = '22023';
    END IF;

    v_lic_expiry := public._fn_transport_parse_date(p_payload->>'license_expiry_date', 'License expiry date');
    IF v_lic_issue IS NOT NULL AND v_lic_expiry IS NOT NULL AND v_lic_expiry <= v_lic_issue THEN
        RAISE EXCEPTION 'License expiry date must be after license issue date' USING ERRCODE = '22023';
    END IF;

    v_joined_date := public._fn_transport_parse_date(p_payload->>'joined_date', 'Joined date');
    IF v_joined_date IS NOT NULL AND v_dob IS NOT NULL AND v_joined_date < (v_dob + INTERVAL '18 years')::date THEN
        RAISE EXCEPTION 'Joined date cannot be earlier than the driver turning 18' USING ERRCODE = '22023';
    END IF;

    -- Optional vehicle assignment (strictly scoped to institute)
    IF NULLIF(TRIM(COALESCE(p_payload->>'assigned_vehicle_id', '')), '') IS NOT NULL THEN
        BEGIN
            v_assigned_veh_id := (TRIM(p_payload->>'assigned_vehicle_id'))::uuid;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Invalid assigned vehicle identifier' USING ERRCODE = '22023';
        END;
        IF NOT EXISTS (
            SELECT 1 FROM public.vehicles v
            WHERE v.id = v_assigned_veh_id AND v.school_id = p_school_id
        ) THEN
            RAISE EXCEPTION 'Selected vehicle does not belong to this institute' USING ERRCODE = '22023';
        END IF;
    END IF;

    -- Duplicate checks within this institute
    IF EXISTS (
        SELECT 1 FROM public.drivers d
        WHERE d.school_id = p_school_id AND UPPER(d.driver_code) = v_driver_code
    ) THEN
        RAISE EXCEPTION 'Driver code "%" already exists in this institute', v_driver_code USING ERRCODE = '23505';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.drivers d
        WHERE d.school_id = p_school_id AND UPPER(d.license_no) = v_license_no
    ) THEN
        RAISE EXCEPTION 'License number "%" is already registered to another driver in this institute', v_license_no USING ERRCODE = '23505';
    END IF;

    IF v_aadhar_no IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.drivers d
        WHERE d.school_id = p_school_id AND d.aadhar_no = v_aadhar_no
    ) THEN
        RAISE EXCEPTION 'Aadhar number is already registered to another driver in this institute' USING ERRCODE = '23505';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.drivers d
        JOIN public.profiles p ON p.id = d.profile_id
        WHERE d.school_id = p_school_id AND p.phone = v_phone
    ) THEN
        RAISE EXCEPTION 'Phone number "%" is already assigned to another driver in this institute', v_phone USING ERRCODE = '23505';
    END IF;

    -- Optional pre-existing profile link
    IF NULLIF(TRIM(COALESCE(p_payload->>'profile_id', '')), '') IS NOT NULL THEN
        BEGIN
            v_profile_id := (TRIM(p_payload->>'profile_id'))::uuid;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Invalid profile identifier' USING ERRCODE = '22023';
        END;
        SELECT p.id, p.school_id INTO v_existing_prof
        FROM public.profiles p
        WHERE p.id = v_profile_id;
        IF v_existing_prof.id IS NULL THEN
            RAISE EXCEPTION 'Linked profile not found' USING ERRCODE = '22023';
        END IF;
        IF v_existing_prof.school_id IS DISTINCT FROM p_school_id THEN
            RAISE EXCEPTION 'Linked profile belongs to a different institute' USING ERRCODE = '22023';
        END IF;
        IF EXISTS (SELECT 1 FROM public.drivers d WHERE d.profile_id = v_profile_id) THEN
            RAISE EXCEPTION 'This user profile is already registered as a driver' USING ERRCODE = '23505';
        END IF;
    ELSIF v_email IS NOT NULL THEN
        SELECT p.id, p.school_id, p.role INTO v_existing_prof
        FROM public.profiles p
        WHERE LOWER(TRIM(p.email)) = v_email
        LIMIT 1;

        IF v_existing_prof.id IS NOT NULL THEN
            IF v_existing_prof.school_id IS DISTINCT FROM p_school_id THEN
                RAISE EXCEPTION 'Email address "%" is already registered in another institute', v_email USING ERRCODE = '23505';
            END IF;
            IF EXISTS (SELECT 1 FROM public.drivers d WHERE d.profile_id = v_existing_prof.id) THEN
                RAISE EXCEPTION 'A driver with email "%" already exists in this institute', v_email USING ERRCODE = '23505';
            END IF;
            IF LOWER(COALESCE(v_existing_prof.role, '')) NOT IN ('driver', 'bus_driver') THEN
                RAISE EXCEPTION 'Email address "%" is already in use by another user account', v_email USING ERRCODE = '23505';
            END IF;
            v_profile_id := v_existing_prof.id;
        END IF;
    END IF;

    -- Create or update profile row cleanly
    IF v_profile_id IS NULL THEN
        v_profile_id := gen_random_uuid();
        v_prof_user_id := v_driver_code;
        IF EXISTS (SELECT 1 FROM public.profiles WHERE user_id = v_prof_user_id) THEN
            v_prof_user_id := v_driver_code || '-' || UPPER(SUBSTRING(REPLACE(v_profile_id::text, '-', ''), 1, 6));
        END IF;

        INSERT INTO public.profiles (
            id, school_id, user_id, full_name, email, phone, role,
            avatar_url, date_of_birth, blood_group, address, status,
            created_by, updated_by
        ) VALUES (
            v_profile_id,
            p_school_id,
            v_prof_user_id,
            v_name,
            v_email,
            v_phone,
            'driver',
            v_photo_url,
            v_dob,
            v_blood_group,
            v_address,
            CASE WHEN v_status = 'Inactive' THEN 'Inactive' ELSE 'Active' END,
            p_user_id,
            p_user_id
        );
    ELSE
        UPDATE public.profiles
        SET
            full_name = v_name,
            email = COALESCE(v_email, email),
            phone = v_phone,
            avatar_url = COALESCE(v_photo_url, avatar_url),
            date_of_birth = COALESCE(v_dob, date_of_birth),
            blood_group = COALESCE(v_blood_group, blood_group),
            address = COALESCE(v_address, address),
            status = CASE WHEN v_status = 'Inactive' THEN 'Inactive' ELSE 'Active' END,
            updated_by = COALESCE(p_user_id, updated_by),
            updated_at = NOW()
        WHERE id = v_profile_id;
    END IF;

    -- Upsert driver record (handles row automatically created by trg_sync_profile_to_driver)
    INSERT INTO public.drivers (
        id, school_id, driver_code, license_no, license_type,
        license_issue_date, license_expiry_date, issuing_authority,
        experience_years, status, assigned_vehicle_id, aadhar_no,
        joined_date, profile_id, created_by, updated_by
    ) VALUES (
        gen_random_uuid(), p_school_id, v_driver_code, v_license_no, v_license_type,
        v_lic_issue, v_lic_expiry, v_issuing_authority,
        v_experience_years, v_status, v_assigned_veh_id, v_aadhar_no,
        v_joined_date, v_profile_id, p_user_id, p_user_id
    )
    ON CONFLICT (profile_id) DO UPDATE SET
        school_id = EXCLUDED.school_id,
        driver_code = EXCLUDED.driver_code,
        license_no = EXCLUDED.license_no,
        license_type = EXCLUDED.license_type,
        license_issue_date = EXCLUDED.license_issue_date,
        license_expiry_date = EXCLUDED.license_expiry_date,
        issuing_authority = EXCLUDED.issuing_authority,
        experience_years = EXCLUDED.experience_years,
        status = EXCLUDED.status,
        assigned_vehicle_id = EXCLUDED.assigned_vehicle_id,
        aadhar_no = EXCLUDED.aadhar_no,
        joined_date = EXCLUDED.joined_date,
        updated_by = EXCLUDED.updated_by,
        updated_at = NOW()
    RETURNING id INTO v_driver_id;

    -- Sync vehicle assignment (one driver per vehicle)
    IF v_assigned_veh_id IS NOT NULL THEN
        UPDATE public.drivers
        SET assigned_vehicle_id = NULL, updated_at = NOW()
        WHERE school_id = p_school_id
          AND assigned_vehicle_id = v_assigned_veh_id
          AND id <> v_driver_id;

        UPDATE public.vehicles
        SET
            driver_id = v_driver_id,
            driver_name = v_name,
            driver_phone = v_phone,
            driver_license_no = v_license_no,
            updated_by = COALESCE(p_user_id, updated_by),
            updated_at = NOW()
        WHERE id = v_assigned_veh_id AND school_id = p_school_id;
    END IF;

    SELECT
        to_jsonb(d.*) || jsonb_build_object(
            'name', p.full_name,
            'full_name', p.full_name,
            'phone', p.phone,
            'email', p.email,
            'photo_url', p.avatar_url,
            'date_of_birth', p.date_of_birth,
            'blood_group', p.blood_group,
            'address', p.address
        )
    INTO v_result
    FROM public.drivers d
    JOIN public.profiles p ON p.id = d.profile_id
    WHERE d.id = v_driver_id;

    RETURN v_result;
END;
$function$;

-- 5. Update Driver Stored Procedure
CREATE OR REPLACE FUNCTION public.fn_transport_update_driver(
    p_school_id uuid,
    p_driver_id uuid,
    p_user_id uuid,
    p_payload jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_curr_driver record;
    v_curr_prof record;
    v_driver_code text;
    v_name text;
    v_phone text;
    v_email text;
    v_photo_url text;
    v_license_no text;
    v_license_type text;
    v_issuing_authority text;
    v_exp_raw text;
    v_experience_years integer;
    v_status text;
    v_blood_group text;
    v_aadhar_no text;
    v_address text;
    v_dob date;
    v_joined_date date;
    v_lic_issue date;
    v_lic_expiry date;
    v_assigned_veh_id uuid;
    v_old_veh_id uuid;
    v_email_owner uuid;
    v_result jsonb;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_curr_driver
    FROM public.drivers
    WHERE id = p_driver_id AND school_id = p_school_id;

    IF v_curr_driver.id IS NULL THEN
        RAISE EXCEPTION 'Driver not found' USING ERRCODE = 'P0002';
    END IF;

    v_old_veh_id := v_curr_driver.assigned_vehicle_id;

    SELECT * INTO v_curr_prof
    FROM public.profiles
    WHERE id = v_curr_driver.profile_id;

    v_driver_code := UPPER(COALESCE(
        NULLIF(TRIM(CASE WHEN p_payload ? 'driver_code' THEN p_payload->>'driver_code' ELSE v_curr_driver.driver_code END), ''),
        v_curr_driver.driver_code
    ));
    IF v_driver_code !~ '^[A-Z0-9][A-Z0-9_-]{2,23}$' THEN
        RAISE EXCEPTION 'Driver code must be 3-24 characters (letters, numbers, hyphens, or underscores)' USING ERRCODE = '22023';
    END IF;

    v_name := NULLIF(REGEXP_REPLACE(TRIM(COALESCE(
        CASE WHEN p_payload ? 'name' THEN p_payload->>'name' ELSE v_curr_prof.full_name END, ''
    )), '\s+', ' ', 'g'), '');
    IF v_name IS NULL OR LENGTH(v_name) < 2 OR LENGTH(v_name) > 80 OR v_name !~ '^[A-Za-z][A-Za-z\s.''-]{1,79}$' THEN
        RAISE EXCEPTION 'Full Name must be 2-80 characters containing only letters, spaces, dots, apostrophes, or hyphens' USING ERRCODE = '22023';
    END IF;

    v_phone := NULLIF(REGEXP_REPLACE(TRIM(COALESCE(
        CASE WHEN p_payload ? 'phone' THEN p_payload->>'phone' ELSE v_curr_prof.phone END, ''
    )), '[\s\-()]', '', 'g'), '');
    IF v_phone IS NULL OR v_phone !~ '^\+?[0-9]{10,15}$' OR v_phone ~ '^(\+?\d)\1+$' THEN
        RAISE EXCEPTION 'Phone number must be a valid 10 to 15 digit phone number' USING ERRCODE = '22023';
    END IF;

    IF p_payload ? 'email' THEN
        v_email := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'email', ''))), '');
    ELSE
        v_email := v_curr_prof.email;
    END IF;
    IF v_email IS NOT NULL AND v_email !~ '^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$' THEN
        RAISE EXCEPTION 'Invalid email address format' USING ERRCODE = '22023';
    END IF;

    IF v_email IS NOT NULL THEN
        SELECT p.id INTO v_email_owner
        FROM public.profiles p
        WHERE LOWER(TRIM(p.email)) = v_email AND p.id IS DISTINCT FROM v_curr_driver.profile_id
        LIMIT 1;
        IF v_email_owner IS NOT NULL THEN
            RAISE EXCEPTION 'Email address "%" is already used by another user', v_email USING ERRCODE = '23505';
        END IF;
    END IF;

    v_license_no := UPPER(NULLIF(REGEXP_REPLACE(TRIM(COALESCE(
        CASE WHEN p_payload ? 'license_no' THEN p_payload->>'license_no' ELSE v_curr_driver.license_no END, ''
    )), '\s+', ' ', 'g'), ''));
    IF v_license_no IS NULL
       OR LENGTH(v_license_no) < 6
       OR LENGTH(v_license_no) > 25
       OR v_license_no !~ '^[A-Z0-9][A-Z0-9\s\-]{4,24}$'
       OR v_license_no !~ '[A-Z]'
       OR v_license_no !~ '[0-9]' THEN
        RAISE EXCEPTION 'License number must be 6-25 alphanumeric characters containing both letters and digits' USING ERRCODE = '22023';
    END IF;

    v_license_type := COALESCE(NULLIF(TRIM(COALESCE(
        CASE WHEN p_payload ? 'license_type' THEN p_payload->>'license_type' ELSE v_curr_driver.license_type END, ''
    )), ''), 'LMV');
    IF v_license_type NOT IN ('LMV', 'HMV', 'HPMV', 'HTV', 'MCWG', 'Transport') THEN
        RAISE EXCEPTION 'Invalid license type "%"', v_license_type USING ERRCODE = '22023';
    END IF;

    v_status := COALESCE(NULLIF(TRIM(COALESCE(
        CASE WHEN p_payload ? 'status' THEN p_payload->>'status' ELSE v_curr_driver.status END, ''
    )), ''), 'Active');
    IF v_status NOT IN ('Active', 'On Duty', 'On Leave', 'Inactive') THEN
        RAISE EXCEPTION 'Invalid driver status "%"', v_status USING ERRCODE = '22023';
    END IF;

    IF p_payload ? 'experience_years' THEN
        v_exp_raw := NULLIF(TRIM(COALESCE(p_payload->>'experience_years', '')), '');
        IF v_exp_raw IS NULL THEN
            v_experience_years := 0;
        ELSIF v_exp_raw !~ '^[0-9]{1,2}$' OR v_exp_raw::integer > 60 THEN
            RAISE EXCEPTION 'Experience years must be between 0 and 60' USING ERRCODE = '22023';
        ELSE
            v_experience_years := v_exp_raw::integer;
        END IF;
    ELSE
        v_experience_years := COALESCE(v_curr_driver.experience_years, 0);
    END IF;

    IF p_payload ? 'blood_group' THEN
        v_blood_group := NULLIF(UPPER(TRIM(COALESCE(p_payload->>'blood_group', ''))), '');
    ELSE
        v_blood_group := v_curr_prof.blood_group;
    END IF;
    IF v_blood_group IS NOT NULL AND v_blood_group NOT IN ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-') THEN
        RAISE EXCEPTION 'Invalid blood group "%"', v_blood_group USING ERRCODE = '22023';
    END IF;

    IF p_payload ? 'aadhar_no' THEN
        v_aadhar_no := NULLIF(REGEXP_REPLACE(TRIM(COALESCE(p_payload->>'aadhar_no', '')), '[\s\-]', '', 'g'), '');
    ELSE
        v_aadhar_no := v_curr_driver.aadhar_no;
    END IF;
    IF v_aadhar_no IS NOT NULL AND (v_aadhar_no !~ '^[0-9]{12}$' OR v_aadhar_no ~ '^(\d)\1{11}$') THEN
        RAISE EXCEPTION 'Aadhar Card Number must be a valid 12-digit number' USING ERRCODE = '22023';
    END IF;

    IF p_payload ? 'issuing_authority' THEN
        v_issuing_authority := NULLIF(TRIM(COALESCE(p_payload->>'issuing_authority', '')), '');
    ELSE
        v_issuing_authority := v_curr_driver.issuing_authority;
    END IF;
    IF v_issuing_authority IS NOT NULL AND LENGTH(v_issuing_authority) > 80 THEN
        RAISE EXCEPTION 'Issuing authority must not exceed 80 characters' USING ERRCODE = '22023';
    END IF;

    IF p_payload ? 'address' THEN
        v_address := NULLIF(TRIM(COALESCE(p_payload->>'address', '')), '');
    ELSE
        v_address := v_curr_prof.address;
    END IF;
    IF v_address IS NOT NULL AND LENGTH(v_address) > 300 THEN
        RAISE EXCEPTION 'Address must not exceed 300 characters' USING ERRCODE = '22023';
    END IF;

    IF p_payload ? 'photo_url' THEN
        v_photo_url := NULLIF(TRIM(COALESCE(p_payload->>'photo_url', '')), '');
    ELSE
        v_photo_url := v_curr_prof.avatar_url;
    END IF;

    v_dob := CASE WHEN p_payload ? 'date_of_birth' THEN public._fn_transport_parse_date(p_payload->>'date_of_birth', 'Date of birth') ELSE v_curr_prof.date_of_birth END;
    IF v_dob IS NOT NULL THEN
        IF v_dob > CURRENT_DATE - INTERVAL '18 years' THEN
            RAISE EXCEPTION 'Driver must be at least 18 years old' USING ERRCODE = '22023';
        END IF;
        IF v_dob < CURRENT_DATE - INTERVAL '85 years' THEN
            RAISE EXCEPTION 'Date of birth cannot be more than 85 years ago' USING ERRCODE = '22023';
        END IF;
    END IF;

    v_lic_issue := CASE WHEN p_payload ? 'license_issue_date' THEN public._fn_transport_parse_date(p_payload->>'license_issue_date', 'License issue date') ELSE v_curr_driver.license_issue_date END;
    IF v_lic_issue IS NOT NULL AND v_lic_issue > (CURRENT_DATE + INTERVAL '1 day')::date THEN
        RAISE EXCEPTION 'License issue date cannot be in the future' USING ERRCODE = '22023';
    END IF;

    v_lic_expiry := CASE WHEN p_payload ? 'license_expiry_date' THEN public._fn_transport_parse_date(p_payload->>'license_expiry_date', 'License expiry date') ELSE v_curr_driver.license_expiry_date END;
    IF v_lic_issue IS NOT NULL AND v_lic_expiry IS NOT NULL AND v_lic_expiry <= v_lic_issue THEN
        RAISE EXCEPTION 'License expiry date must be after license issue date' USING ERRCODE = '22023';
    END IF;

    v_joined_date := CASE WHEN p_payload ? 'joined_date' THEN public._fn_transport_parse_date(p_payload->>'joined_date', 'Joined date') ELSE v_curr_driver.joined_date END;
    IF v_joined_date IS NOT NULL AND v_dob IS NOT NULL AND v_joined_date < (v_dob + INTERVAL '18 years')::date THEN
        RAISE EXCEPTION 'Joined date cannot be earlier than the driver turning 18' USING ERRCODE = '22023';
    END IF;

    IF p_payload ? 'assigned_vehicle_id' THEN
        IF NULLIF(TRIM(COALESCE(p_payload->>'assigned_vehicle_id', '')), '') IS NOT NULL THEN
            BEGIN
                v_assigned_veh_id := (TRIM(p_payload->>'assigned_vehicle_id'))::uuid;
            EXCEPTION WHEN OTHERS THEN
                RAISE EXCEPTION 'Invalid assigned vehicle identifier' USING ERRCODE = '22023';
            END;
            IF NOT EXISTS (
                SELECT 1 FROM public.vehicles v
                WHERE v.id = v_assigned_veh_id AND v.school_id = p_school_id
            ) THEN
                RAISE EXCEPTION 'Selected vehicle does not belong to this institute' USING ERRCODE = '22023';
            END IF;
        ELSE
            v_assigned_veh_id := NULL;
        END IF;
    ELSE
        v_assigned_veh_id := v_curr_driver.assigned_vehicle_id;
    END IF;

    -- Duplicate checks excluding current driver
    IF EXISTS (
        SELECT 1 FROM public.drivers d
        WHERE d.school_id = p_school_id AND UPPER(d.driver_code) = v_driver_code AND d.id <> p_driver_id
    ) THEN
        RAISE EXCEPTION 'Driver code "%" already exists in this institute', v_driver_code USING ERRCODE = '23505';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.drivers d
        WHERE d.school_id = p_school_id AND UPPER(d.license_no) = v_license_no AND d.id <> p_driver_id
    ) THEN
        RAISE EXCEPTION 'License number "%" is already registered to another driver in this institute', v_license_no USING ERRCODE = '23505';
    END IF;

    IF v_aadhar_no IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.drivers d
        WHERE d.school_id = p_school_id AND d.aadhar_no = v_aadhar_no AND d.id <> p_driver_id
    ) THEN
        RAISE EXCEPTION 'Aadhar number is already registered to another driver in this institute' USING ERRCODE = '23505';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.drivers d
        JOIN public.profiles p ON p.id = d.profile_id
        WHERE d.school_id = p_school_id AND p.phone = v_phone AND d.id <> p_driver_id
    ) THEN
        RAISE EXCEPTION 'Phone number "%" is already assigned to another driver in this institute', v_phone USING ERRCODE = '23505';
    END IF;

    IF v_curr_driver.profile_id IS NOT NULL THEN
        UPDATE public.profiles
        SET
            full_name = v_name,
            email = v_email,
            phone = v_phone,
            avatar_url = v_photo_url,
            date_of_birth = v_dob,
            blood_group = v_blood_group,
            address = v_address,
            status = CASE WHEN v_status = 'Inactive' THEN 'Inactive' ELSE 'Active' END,
            updated_by = COALESCE(p_user_id, updated_by),
            updated_at = NOW()
        WHERE id = v_curr_driver.profile_id;
    END IF;

    UPDATE public.drivers
    SET
        driver_code = v_driver_code,
        license_no = v_license_no,
        license_type = v_license_type,
        license_issue_date = v_lic_issue,
        license_expiry_date = v_lic_expiry,
        issuing_authority = v_issuing_authority,
        experience_years = v_experience_years,
        status = v_status,
        assigned_vehicle_id = v_assigned_veh_id,
        aadhar_no = v_aadhar_no,
        joined_date = v_joined_date,
        updated_by = COALESCE(p_user_id, updated_by),
        updated_at = NOW()
    WHERE id = p_driver_id AND school_id = p_school_id;

    -- Clear old vehicle link if unassigned or reassigned
    IF v_old_veh_id IS NOT NULL AND v_old_veh_id IS DISTINCT FROM v_assigned_veh_id THEN
        UPDATE public.vehicles
        SET
            driver_id = NULL,
            driver_name = NULL,
            driver_phone = NULL,
            driver_license_no = NULL,
            updated_by = COALESCE(p_user_id, updated_by),
            updated_at = NOW()
        WHERE id = v_old_veh_id AND school_id = p_school_id AND driver_id = p_driver_id;
    END IF;

    IF v_assigned_veh_id IS NOT NULL THEN
        UPDATE public.drivers
        SET assigned_vehicle_id = NULL, updated_at = NOW()
        WHERE school_id = p_school_id
          AND assigned_vehicle_id = v_assigned_veh_id
          AND id <> p_driver_id;

        UPDATE public.vehicles
        SET
            driver_id = p_driver_id,
            driver_name = v_name,
            driver_phone = v_phone,
            driver_license_no = v_license_no,
            updated_by = COALESCE(p_user_id, updated_by),
            updated_at = NOW()
        WHERE id = v_assigned_veh_id AND school_id = p_school_id;
    END IF;

    SELECT
        to_jsonb(d.*) || jsonb_build_object(
            'name', p.full_name,
            'full_name', p.full_name,
            'phone', p.phone,
            'email', p.email,
            'photo_url', p.avatar_url,
            'date_of_birth', p.date_of_birth,
            'blood_group', p.blood_group,
            'address', p.address
        )
    INTO v_result
    FROM public.drivers d
    LEFT JOIN public.profiles p ON p.id = d.profile_id
    WHERE d.id = p_driver_id;

    RETURN v_result;
END;
$function$;

-- 6. Delete Driver Stored Procedure
CREATE OR REPLACE FUNCTION public.fn_transport_delete_driver(
    p_school_id uuid,
    p_driver_id uuid,
    p_user_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_profile_id uuid;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;

    SELECT d.profile_id INTO v_profile_id
    FROM public.drivers d
    WHERE d.id = p_driver_id AND d.school_id = p_school_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Driver not found' USING ERRCODE = 'P0002';
    END IF;

    UPDATE public.transport_routes
    SET driver_id = NULL, updated_by = COALESCE(p_user_id, updated_by), updated_at = NOW()
    WHERE school_id = p_school_id AND driver_id = p_driver_id;

    UPDATE public.vehicles
    SET driver_id = NULL,
        driver_name = NULL,
        driver_phone = NULL,
        driver_license_no = NULL,
        updated_by = COALESCE(p_user_id, updated_by),
        updated_at = NOW()
    WHERE school_id = p_school_id AND driver_id = p_driver_id;

    DELETE FROM public.drivers
    WHERE id = p_driver_id AND school_id = p_school_id;

    IF v_profile_id IS NOT NULL THEN
        UPDATE public.profiles
        SET status = 'Inactive', updated_by = COALESCE(p_user_id, updated_by), updated_at = NOW()
        WHERE id = v_profile_id AND school_id = p_school_id;
    END IF;

    RETURN jsonb_build_object('deleted', true, 'driver_id', p_driver_id);
END;
$function$;
