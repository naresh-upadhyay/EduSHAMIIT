-- Migration 051: Wave 11 Stored Procedures & N+1 Elimination (EduSHAMIIT Backend)
-- 1. Atomic recruitment hire candidate SP (removes raw psycopg2.connect + fixes FOR UPDATE race + 16 queries -> 1)
-- 2. Student transport route bundle SP (12 sequential Supabase REST calls -> 1 atomic DB round-trip)

CREATE OR REPLACE FUNCTION public.fn_recruitment_hire_candidate(
    p_institute_id UUID,
    p_candidate_id UUID,
    p_application_id UUID,
    p_actor_id UUID,
    p_employee_id TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_designation TEXT DEFAULT NULL,
    p_joining_date DATE DEFAULT NULL,
    p_override_vacancy_limit BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_cand RECORD;
    v_app RECORD;
    v_job RECORD;
    v_emp_id TEXT;
    v_seq INT;
    v_new_filled INT;
    v_new_status TEXT;
    v_dept TEXT;
    v_desig TEXT;
    v_desig_l TEXT;
    v_dept_l TEXT;
    v_role TEXT;
    v_profile_id UUID;
    v_joining DATE;
    v_onb_seq INT;
    v_onb_code TEXT;
    v_tmpl_name TEXT;
    v_onb_id UUID;
    v_tmpl RECORD;
BEGIN
    SELECT * INTO v_cand
    FROM public.recruitment_candidates
    WHERE id = p_candidate_id AND institute_id = p_institute_id AND is_deleted = FALSE
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('error', TRUE, 'status_code', 404, 'detail', 'Candidate not found.');
    END IF;

    SELECT * INTO v_app
    FROM public.recruitment_applications
    WHERE id = p_application_id AND candidate_id = p_candidate_id
      AND institute_id = p_institute_id AND is_deleted = FALSE
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('error', TRUE, 'status_code', 404, 'detail', 'Application not found for candidate.');
    END IF;

    IF v_app.current_stage = 'Rejected' THEN
        RETURN jsonb_build_object('error', TRUE, 'status_code', 400, 'detail', 'Cannot hire a rejected candidate.');
    END IF;
    IF v_app.current_stage = 'Hired' THEN
        RETURN jsonb_build_object('error', TRUE, 'status_code', 400, 'detail', 'Candidate is already hired.');
    END IF;

    SELECT * INTO v_job
    FROM public.recruitment_jobs
    WHERE id = v_app.job_id AND institute_id = p_institute_id AND is_deleted = FALSE
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('error', TRUE, 'status_code', 404, 'detail', 'Associated job opening not found.');
    END IF;

    IF v_job.filled_vacancies >= v_job.vacancies AND NOT COALESCE(p_override_vacancy_limit, FALSE) THEN
        RETURN jsonb_build_object(
            'error', TRUE, 'status_code', 400,
            'detail', 'Cannot hire: Job ''' || v_job.job_title || ''' has no remaining vacancies (' ||
                      v_job.filled_vacancies || '/' || v_job.vacancies || ' filled). Provide override authorization to proceed.'
        );
    END IF;

    v_emp_id := NULLIF(BTRIM(COALESCE(p_employee_id, '')), '');
    IF v_emp_id IS NULL THEN
        SELECT COUNT(*)::int + 1 INTO v_seq FROM public.profiles WHERE institute_id = p_institute_id;
        v_emp_id := 'EMP' || LPAD(v_seq::text, 4, '0');
    END IF;

    UPDATE public.recruitment_applications
    SET current_stage = 'Hired', stage_status = 'Completed', hired_date = NOW(), updated_at = NOW()
    WHERE id = p_application_id;

    v_new_filled := v_job.filled_vacancies + 1;
    v_new_status := CASE WHEN v_new_filled >= v_job.vacancies THEN 'Filled' ELSE v_job.publishing_status END;
    UPDATE public.recruitment_jobs
    SET filled_vacancies = v_new_filled, publishing_status = v_new_status, updated_at = NOW()
    WHERE id = v_app.job_id;

    v_dept := COALESCE(NULLIF(p_department, ''), v_job.department);
    v_desig := COALESCE(NULLIF(p_designation, ''), v_job.designation, v_job.job_title);
    v_desig_l := LOWER(COALESCE(v_desig, ''));
    v_dept_l := LOWER(COALESCE(v_dept, ''));

    v_role := CASE
        WHEN v_desig_l LIKE '%director%' THEN 'director'
        WHEN v_desig_l LIKE '%principal%' OR v_desig_l LIKE '%headmaster%' THEN 'principal'
        WHEN v_desig_l LIKE '%administrator%' OR v_desig_l LIKE '%institute admin%' OR v_desig_l LIKE '%super admin%' THEN 'admin'
        WHEN v_dept_l IN ('teaching', 'academics', 'faculty')
             OR v_desig_l ~ '(teacher|lecturer|instructor|faculty|professor)' THEN 'teacher'
        WHEN v_desig_l LIKE '%driver%' THEN 'driver'
        WHEN v_dept_l LIKE '%transport%' OR v_desig_l LIKE '%transport%' THEN 'transport'
        WHEN v_dept_l LIKE '%finance%' OR v_dept_l LIKE '%account%' OR v_desig_l LIKE '%cashier%' THEN 'finance'
        WHEN v_dept_l LIKE '%library%' OR v_desig_l LIKE '%librar%' THEN 'library'
        WHEN v_dept_l LIKE '%security%' OR v_desig_l LIKE '%guard%' THEN 'security'
        WHEN v_dept_l LIKE '%sports%' OR v_desig_l LIKE '%coach%' OR v_desig_l LIKE '%physical education%' THEN 'sports'
        WHEN v_dept_l LIKE '%hr%' OR v_dept_l LIKE '%human resources%' THEN 'hr'
        WHEN v_dept_l LIKE '%hostel%' OR v_desig_l LIKE '%warden%' THEN 'hostel'
        ELSE 'support'
    END;

    SELECT id INTO v_profile_id
    FROM public.profiles
    WHERE institute_id = p_institute_id AND email = v_cand.email
    LIMIT 1;

    IF v_profile_id IS NOT NULL THEN
        UPDATE public.profiles
        SET employee_id = v_emp_id, department = v_dept, designation = v_desig, updated_at = NOW()
        WHERE id = v_profile_id;
    ELSE
        INSERT INTO public.profiles (
            institute_id, user_id, full_name, email, phone, role,
            employee_id, department, designation, qualification, experience_years
        ) VALUES (
            p_institute_id, gen_random_uuid(), v_cand.full_name, v_cand.email, v_cand.phone,
            v_role, v_emp_id, v_dept, v_desig, v_cand.qualification, COALESCE(v_cand.experience_years, 0)::int
        )
        RETURNING id INTO v_profile_id;
    END IF;

    v_joining := COALESCE(p_joining_date, CURRENT_DATE + 14);
    SELECT COUNT(*)::int + 1 INTO v_onb_seq FROM public.employee_onboarding WHERE institute_id = p_institute_id;
    v_onb_code := 'EMP' || (1300 + v_onb_seq)::text;

    v_tmpl_name := CASE
        WHEN v_dept IN ('Teaching', 'Academics') THEN 'Teaching Staff Onboarding'
        WHEN v_dept IN ('Administration', 'Admin') THEN 'Administrative Staff Onboarding'
        WHEN v_dept LIKE '%Technical%' OR v_dept LIKE '%IT%' THEN 'IT & Technical Staff Onboarding'
        WHEN v_dept LIKE '%Transport%' THEN 'Transport & Support Staff Onboarding'
        ELSE 'General Staff'
    END;

    INSERT INTO public.employee_onboarding (
        institute_id, candidate_id, employee_profile_id, onboarding_code,
        department, designation, employment_type, stage, status,
        joining_date, expected_joining_date, joining_status, template_name
    ) VALUES (
        p_institute_id, p_candidate_id, v_profile_id, v_onb_code,
        v_dept, v_desig, COALESCE(v_job.employment_type, 'Full-time'),
        'Offer Accepted', 'Pending', v_joining, v_joining, 'Expected', v_tmpl_name
    )
    RETURNING id INTO v_onb_id;

    SELECT default_documents, default_tasks INTO v_tmpl
    FROM public.onboarding_templates
    WHERE institute_id = p_institute_id AND name = v_tmpl_name
    LIMIT 1;

    IF FOUND THEN
        IF jsonb_typeof(v_tmpl.default_documents) = 'array' AND jsonb_array_length(v_tmpl.default_documents) > 0 THEN
            INSERT INTO public.onboarding_documents (
                institute_id, onboarding_id, document_name, required_for, is_mandatory, status
            )
            SELECT
                p_institute_id, v_onb_id,
                COALESCE(NULLIF(d->>'name', ''), NULLIF(d->>'document_name', ''), 'Required Document'),
                COALESCE(NULLIF(d->>'required_for', ''), 'All Employees'),
                COALESCE((d->>'is_mandatory')::boolean, TRUE),
                'Pending'
            FROM jsonb_array_elements(v_tmpl.default_documents) AS d;
        END IF;

        IF jsonb_typeof(v_tmpl.default_tasks) = 'array' AND jsonb_array_length(v_tmpl.default_tasks) > 0 THEN
            INSERT INTO public.onboarding_tasks (
                institute_id, onboarding_id, title, category, assigned_team,
                due_date, priority, is_mandatory, status
            )
            SELECT
                p_institute_id, v_onb_id,
                COALESCE(NULLIF(t->>'title', ''), 'Task'),
                COALESCE(NULLIF(t->>'category', ''), 'General'),
                COALESCE(NULLIF(t->>'assigned_team', ''), 'HR'),
                v_joining + COALESCE(NULLIF(t->>'due_day_offset', '')::int, 3),
                COALESCE(NULLIF(t->>'priority', ''), 'Medium'),
                COALESCE((t->>'is_mandatory')::boolean, TRUE),
                'Pending'
            FROM jsonb_array_elements(v_tmpl.default_tasks) AS t;
        END IF;
    END IF;

    INSERT INTO public.recruitment_stage_history (
        institute_id, application_id, candidate_id, from_stage, to_stage, changed_by, notes
    ) VALUES (
        p_institute_id, p_application_id, p_candidate_id, v_app.current_stage, 'Hired',
        p_actor_id, 'Candidate hired successfully'
    );

    RETURN jsonb_build_object(
        'ok', TRUE,
        'profile_id', v_profile_id::text,
        'onboarding_id', v_onb_id::text,
        'employee_id', v_emp_id,
        'cand', to_jsonb(v_cand),
        'job', to_jsonb(v_job),
        'job_id', v_app.job_id::text
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_student_get_transport_bundle(
    p_institute_id UUID,
    p_student_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_transport JSONB;
    v_route_id UUID;
    v_stop_id UUID;
    v_route JSONB := NULL;
    v_resolved_route_id UUID;
    v_driver JSONB := NULL;
    v_vehicle JSONB := NULL;
    v_stops JSONB := '[]'::jsonb;
    v_active_trip JSONB := NULL;
    v_completed_stop_ids JSONB := '[]'::jsonb;
    v_student_log_status TEXT := NULL;
    v_alerts JSONB := '[]'::jsonb;
    v_assigned_stop JSONB := NULL;
    v_driver_id UUID;
    v_vehicle_id UUID;
    v_trip_id UUID;
BEGIN
    SELECT to_jsonb(st) INTO v_transport
    FROM public.student_transport st
    WHERE st.institute_id = p_institute_id AND st.student_id = p_student_id
    LIMIT 1;

    IF v_transport IS NULL THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    v_route_id := COALESCE(NULLIF(v_transport->>'transport_route_id', '')::uuid, NULLIF(v_transport->>'route_id', '')::uuid);
    v_stop_id := COALESCE(NULLIF(v_transport->>'transport_stop_id', '')::uuid, NULLIF(v_transport->>'stop_id', '')::uuid);

    IF v_route_id IS NOT NULL THEN
        SELECT to_jsonb(r) INTO v_route
        FROM public.transport_routes r
        WHERE r.institute_id = p_institute_id AND r.id = v_route_id
        LIMIT 1;
        IF v_route IS NULL THEN
            SELECT to_jsonb(r) INTO v_route
            FROM public.transport_routes r
            WHERE r.institute_id = p_institute_id AND r.vehicle_id = v_route_id
            LIMIT 1;
        END IF;
    END IF;

    v_resolved_route_id := COALESCE(NULLIF(v_route->>'id', '')::uuid, v_route_id);
    v_driver_id := NULLIF(v_route->>'driver_id', '')::uuid;
    v_vehicle_id := NULLIF(v_route->>'vehicle_id', '')::uuid;

    IF v_driver_id IS NOT NULL THEN
        SELECT jsonb_build_object(
            'id', d.id, 'driver_code', d.driver_code, 'license_no', d.license_no,
            'status', d.status, 'profile_id', d.profile_id,
            'name', COALESCE(dp.full_name, d.driver_code, ''),
            'phone', COALESCE(dp.phone, '')
        ) INTO v_driver
        FROM public.drivers d
        LEFT JOIN public.profiles dp ON dp.id = d.profile_id
        WHERE d.id = v_driver_id
        LIMIT 1;
    END IF;

    IF v_vehicle_id IS NOT NULL THEN
        SELECT jsonb_build_object(
            'id', v.id, 'vehicle_no', v.vehicle_no, 'registration_no', v.registration_no,
            'bus_number', v.bus_number, 'live_status', v.live_status,
            'current_lat', v.current_lat, 'current_lng', v.current_lng,
            'speed', v.speed, 'heading', v.heading,
            'last_ping_at', v.last_ping_at, 'delay_minutes', v.delay_minutes
        ) INTO v_vehicle
        FROM public.vehicles v
        WHERE v.institute_id = p_institute_id AND v.id = v_vehicle_id
        LIMIT 1;
    END IF;

    IF v_resolved_route_id IS NOT NULL THEN
        SELECT COALESCE(jsonb_agg(to_jsonb(s) ORDER BY s.stop_order ASC), '[]'::jsonb)
        INTO v_stops
        FROM public.transport_route_stops s
        WHERE s.institute_id = p_institute_id AND s.route_id = v_resolved_route_id;

        BEGIN
            SELECT to_jsonb(t) INTO v_active_trip
            FROM public.vehicle_trips t
            WHERE t.institute_id = p_institute_id AND t.route_id = v_resolved_route_id AND t.status = 'in_progress'
            ORDER BY t.created_at DESC
            LIMIT 1;

            IF v_active_trip IS NULL THEN
                SELECT to_jsonb(t) INTO v_active_trip
                FROM public.vehicle_trips t
                WHERE t.institute_id = p_institute_id AND t.route_id = v_resolved_route_id
                ORDER BY t.created_at DESC
                LIMIT 1;
            END IF;

            v_trip_id := NULLIF(v_active_trip->>'id', '')::uuid;
            IF v_trip_id IS NOT NULL THEN
                SELECT COALESCE(jsonb_agg(DISTINCT l.stop_id::text), '[]'::jsonb)
                INTO v_completed_stop_ids
                FROM public.trip_stop_logs l
                WHERE l.trip_id = v_trip_id
                  AND l.stop_id IS NOT NULL
                  AND l.status IN ('arrived', 'departed', 'completed');

                SELECT sl.status INTO v_student_log_status
                FROM public.student_trip_logs sl
                WHERE sl.trip_id = v_trip_id AND sl.student_id = p_student_id
                LIMIT 1;
            END IF;
        EXCEPTION WHEN OTHERS THEN NULL;
        END;

        BEGIN
            SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_alerts
            FROM (
                SELECT to_jsonb(a) AS x
                FROM public.vehicle_live_alerts a
                WHERE a.institute_id = p_institute_id AND a.route_id = v_resolved_route_id
                ORDER BY a.created_at DESC
                LIMIT 5
            ) t;
        EXCEPTION WHEN OTHERS THEN
            v_alerts := '[]'::jsonb;
        END;
    END IF;

    IF v_stop_id IS NOT NULL THEN
        SELECT to_jsonb(s) INTO v_assigned_stop
        FROM public.transport_route_stops s
        WHERE s.institute_id = p_institute_id AND s.id = v_stop_id
        LIMIT 1;
    END IF;

    RETURN jsonb_build_object(
        'found', TRUE,
        'transport', v_transport,
        'route_id', v_route_id,
        'stop_id', v_stop_id,
        'route', v_route,
        'resolved_route_id', v_resolved_route_id,
        'driver', v_driver,
        'vehicle', v_vehicle,
        'stops', v_stops,
        'active_trip', v_active_trip,
        'completed_stop_ids', v_completed_stop_ids,
        'student_log_status', v_student_log_status,
        'alerts', v_alerts,
        'assigned_stop_row', v_assigned_stop
    );
END;
$$;
