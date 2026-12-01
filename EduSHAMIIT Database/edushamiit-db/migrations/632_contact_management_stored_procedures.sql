-- Migration 632: Enterprise Contact Management Stored Procedures & Functions
-- EduSHAMIIT — Shami Innovation and Technologies LLP

BEGIN;

-- =========================================================================
-- 1. Helper: Add Working/Calendar Minutes for Accurate SLA Deadlines
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_contact_add_business_minutes(
    p_start TIMESTAMPTZ,
    p_minutes INTEGER,
    p_working_hours_only BOOLEAN DEFAULT TRUE,
    p_working_days JSONB DEFAULT '[1,2,3,4,5,6]'::jsonb,
    p_work_start TIME DEFAULT '09:00:00'::time,
    p_work_end TIME DEFAULT '18:00:00'::time,
    p_timezone TEXT DEFAULT 'Asia/Kolkata',
    p_holidays JSONB DEFAULT '[]'::jsonb
)
RETURNS TIMESTAMPTZ
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_remaining INTEGER := GREATEST(COALESCE(p_minutes, 60), 1);
    v_tz TEXT := COALESCE(NULLIF(p_timezone, ''), 'Asia/Kolkata');
    v_local_ts TIMESTAMP;
    v_cur_date DATE;
    v_cur_time TIME;
    v_iso_dow INTEGER;
    v_is_holiday BOOLEAN;
    v_step_end TIME := COALESCE(p_work_end, '18:00:00'::time);
    v_step_start TIME := COALESCE(p_work_start, '09:00:00'::time);
    v_avail_mins INTEGER;
    v_guard INTEGER := 0;
BEGIN
    IF NOT COALESCE(p_working_hours_only, TRUE) OR v_step_end <= v_step_start THEN
        RETURN COALESCE(p_start, NOW()) + make_interval(mins => v_remaining);
    END IF;

    v_local_ts := COALESCE(p_start, NOW()) AT TIME ZONE v_tz;

    WHILE v_remaining > 0 AND v_guard < 365 LOOP
        v_guard := v_guard + 1;
        v_cur_date := v_local_ts::date;
        v_cur_time := v_local_ts::time;
        v_iso_dow := EXTRACT(ISODOW FROM v_cur_date)::INTEGER;

        SELECT EXISTS (
            SELECT 1 FROM jsonb_array_elements_text(COALESCE(p_holidays, '[]'::jsonb)) h
            WHERE h = to_char(v_cur_date, 'YYYY-MM-DD')
        ) INTO v_is_holiday;

        IF NOT v_is_holiday AND (
            COALESCE(p_working_days, '[1,2,3,4,5,6]'::jsonb) @> to_jsonb(v_iso_dow)
        ) THEN
            IF v_cur_time < v_step_start THEN
                v_cur_time := v_step_start;
                v_local_ts := v_cur_date::timestamp + v_cur_time;
            END IF;

            IF v_cur_time < v_step_end THEN
                v_avail_mins := FLOOR(EXTRACT(EPOCH FROM (v_step_end - v_cur_time)) / 60.0)::INTEGER;
                IF v_avail_mins >= v_remaining THEN
                    v_local_ts := v_local_ts + make_interval(mins => v_remaining);
                    v_remaining := 0;
                    EXIT;
                ELSE
                    v_remaining := v_remaining - GREATEST(v_avail_mins, 0);
                END IF;
            END IF;
        END IF;

        v_local_ts := (v_cur_date + 1)::timestamp + v_step_start;
    END LOOP;

    RETURN v_local_ts AT TIME ZONE v_tz;
EXCEPTION WHEN OTHERS THEN
    RETURN COALESCE(p_start, NOW()) + make_interval(mins => GREATEST(COALESCE(p_minutes, 60), 1));
END;
$$;

-- =========================================================================
-- 2. Helper: Generate Configurable Contact Reference Number
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_contact_generate_reference(p_school_id UUID DEFAULT NULL)
RETURNS TEXT
LANGUAGE plpgsql
AS $$
DECLARE
    v_prefix TEXT := 'CT';
    v_seq BIGINT;
BEGIN
    IF p_school_id IS NOT NULL THEN
        SELECT COALESCE(NULLIF(TRIM(published_config->>'reference_prefix'), ''), 'CT')
        INTO v_prefix
        FROM public.contact_page_configs
        WHERE school_id = p_school_id
        LIMIT 1;
    END IF;
    v_prefix := COALESCE(NULLIF(upper(regexp_replace(v_prefix, '[^A-Za-z0-9]', '', 'g')), ''), 'CT');
    v_seq := nextval('public.seq_contact_query_ref');
    RETURN v_prefix || '-' || to_char(NOW(), 'YYYY') || '-' || lpad(v_seq::TEXT, 6, '0');
END;
$$;

-- =========================================================================
-- 3. Public Metadata & Published Contact Configuration
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_contact_get_public_metadata(p_school_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_school_id UUID := p_school_id;
    v_school RECORD;
    v_cfg JSONB := '{}'::jsonb;
    v_categories JSONB := '[]'::jsonb;
    v_dial_codes JSONB := '[]'::jsonb;
    v_channels JSONB := '[]'::jsonb;
    v_departments JSONB := '[]'::jsonb;
    v_campuses JSONB := '[]'::jsonb;
    v_dept_mappings JSONB := '[]'::jsonb;
BEGIN
    IF v_school_id IS NULL THEN
        SELECT id INTO v_school_id FROM public.schools ORDER BY created_at ASC LIMIT 1;
    END IF;

    SELECT id, name, address, phone, owner_email, logo_url
    INTO v_school
    FROM public.schools
    WHERE id = v_school_id
    LIMIT 1;

    SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
    INTO v_cfg
    FROM public.contact_page_configs
    WHERE school_id = v_school_id
    LIMIT 1;

    SELECT COALESCE((public.fn_get_lookup_by_code(v_school_id, 'CONTACT_ENQUIRY_CATEGORY', FALSE)->'values'), '[]'::jsonb)
    INTO v_categories;

    SELECT COALESCE((public.fn_get_lookup_by_code(v_school_id, 'COUNTRY_DIAL_CODE', FALSE)->'values'), '[]'::jsonb)
    INTO v_dial_codes;

    SELECT COALESCE((public.fn_get_lookup_by_code(v_school_id, 'CONTACT_SOURCE_CHANNEL', FALSE)->'values'), '[]'::jsonb)
    INTO v_channels;

    SELECT COALESCE((public.fn_get_standard_departments(v_school_id)->'data'), '[]'::jsonb)
    INTO v_departments;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', c.id,
            'name', c.name,
            'code', c.code,
            'address', c.address,
            'city', c.city,
            'state', c.state,
            'country', c.country,
            'postal_code', c.postal_code,
            'status', c.status,
            'metadata', c.metadata
        ) ORDER BY c.created_at ASC
    ), '[]'::jsonb)
    INTO v_campuses
    FROM public.campuses c
    WHERE c.school_id = v_school_id
      AND c.deleted_at IS NULL
      AND UPPER(c.status) = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'category_code', dm.category_code,
            'department_code', dm.department_code,
            'subject_label', dm.subject_label,
            'description', dm.description,
            'team_name', dm.team_name,
            'default_priority', dm.default_priority
        ) ORDER BY dm.sort_order ASC, dm.created_at ASC
    ), '[]'::jsonb)
    INTO v_dept_mappings
    FROM public.contact_department_mappings dm
    WHERE dm.school_id = v_school_id AND dm.is_active = TRUE;

    RETURN jsonb_build_object(
        'success', TRUE,
        'school_id', v_school_id,
        'institution', jsonb_build_object(
            'id', v_school.id,
            'name', COALESCE(v_school.name, 'School ERP'),
            'email', COALESCE(v_cfg->>'contact_email', v_school.owner_email),
            'phone', COALESCE(v_cfg->>'contact_phone', v_school.phone),
            'address', COALESCE(v_cfg->>'contact_address', v_school.address),
            'logo_url', v_school.logo_url
        ),
        'config', COALESCE(v_cfg, '{}'::jsonb),
        'categories', v_categories,
        'dial_codes', v_dial_codes,
        'channels', v_channels,
        'departments', v_departments,
        'department_mappings', v_dept_mappings,
        'campuses', v_campuses
    );
END;
$$;

-- =========================================================================
-- 4. Public Enquiry Submission (Duplicate Guard + Automation + Routing + SLA)
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_contact_submit_enquiry(p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_school_id UUID := NULLIF(p_payload->>'school_id', '')::UUID;
    v_campus_id UUID := NULLIF(p_payload->>'campus_id', '')::UUID;
    v_full_name TEXT := TRIM(COALESCE(p_payload->>'full_name', ''));
    v_email TEXT := LOWER(TRIM(COALESCE(p_payload->>'email', '')));
    v_country_code TEXT := COALESCE(NULLIF(TRIM(p_payload->>'country_code'), ''), '+91');
    v_mobile_number TEXT := NULLIF(TRIM(COALESCE(p_payload->>'mobile_number', '')), '');
    v_category_code TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'category_code'), ''), 'GENERAL'));
    v_department_code TEXT := NULLIF(UPPER(TRIM(COALESCE(p_payload->>'department_code', ''))), '');
    v_subject TEXT := TRIM(COALESCE(p_payload->>'subject', ''));
    v_message TEXT := TRIM(COALESCE(p_payload->>'message', ''));
    v_form_type TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'form_type'), ''), v_category_code));
    v_source_channel TEXT := COALESCE(NULLIF(TRIM(p_payload->>'source_channel'), ''), 'Public Contact Form');
    v_language_code TEXT := COALESCE(NULLIF(TRIM(p_payload->>'language_code'), ''), 'en');
    v_visitor_ip TEXT := NULLIF(TRIM(COALESCE(p_payload->>'visitor_ip', '')), '');
    v_user_agent TEXT := NULLIF(TRIM(COALESCE(p_payload->>'user_agent', '')), '');
    v_consent BOOLEAN := COALESCE((p_payload->>'consent_accepted')::BOOLEAN, TRUE);
    v_cfg JSONB := '{}'::jsonb;
    v_dup_window INTEGER := 5;
    v_existing_dup RECORD;
    v_status TEXT := 'New';
    v_priority TEXT := 'Medium';
    v_assigned_to UUID := NULL;
    v_assigned_team TEXT := NULL;
    v_mapping RECORD;
    v_rule RECORD;
    v_sla RECORD;
    v_now TIMESTAMPTZ := NOW();
    v_first_due TIMESTAMPTZ;
    v_res_due TIMESTAMPTZ;
    v_ref TEXT;
    v_query_id UUID;
    v_msg_id UUID;
    v_cat_label TEXT;
BEGIN
    IF v_school_id IS NULL THEN
        SELECT id INTO v_school_id FROM public.schools ORDER BY created_at ASC LIMIT 1;
    END IF;

    IF v_full_name = '' OR v_email = '' OR v_subject = '' OR v_message = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Full name, email, subject, and message are required.');
    END IF;

    SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
    INTO v_cfg
    FROM public.contact_page_configs
    WHERE school_id = v_school_id
    LIMIT 1;

    v_dup_window := GREATEST(COALESCE((v_cfg->>'duplicate_window_minutes')::INTEGER, 5), 1);
    v_status := COALESCE(NULLIF(v_cfg->>'default_status', ''), 'New');
    v_priority := COALESCE(NULLIF(v_cfg->>'default_priority', ''), 'Medium');

    -- Duplicate protection: check same email + subject/message within window
    IF NOT COALESCE((p_payload->>'allow_duplicate')::BOOLEAN, FALSE) THEN
        SELECT id, reference_number, status, created_at
        INTO v_existing_dup
        FROM public.contact_queries
        WHERE school_id = v_school_id
          AND LOWER(email) = v_email
          AND created_at >= (v_now - make_interval(mins => v_dup_window))
          AND (
              LOWER(TRIM(subject)) = LOWER(v_subject)
              OR LOWER(TRIM(message)) = LOWER(v_message)
          )
        ORDER BY created_at DESC
        LIMIT 1;

        IF v_existing_dup.id IS NOT NULL THEN
            RETURN jsonb_build_object(
                'success', FALSE,
                'is_duplicate', TRUE,
                'existing_reference', v_existing_dup.reference_number,
                'existing_id', v_existing_dup.id,
                'error', 'A matching enquiry (' || v_existing_dup.reference_number || ') was already submitted recently.'
            );
        END IF;
    END IF;

    -- Resolve category -> department mapping defaults
    SELECT *
    INTO v_mapping
    FROM public.contact_department_mappings
    WHERE school_id = v_school_id
      AND is_active = TRUE
      AND category_code = v_category_code
    ORDER BY sort_order ASC
    LIMIT 1;

    IF v_mapping.id IS NOT NULL THEN
        v_department_code := COALESCE(v_department_code, v_mapping.department_code);
        v_priority := COALESCE(NULLIF(p_payload->>'priority', ''), v_mapping.default_priority, v_priority);
        v_assigned_team := COALESCE(v_mapping.team_name, v_assigned_team);

        IF v_mapping.auto_assign_mode = 'DEPARTMENT_HEAD' OR v_mapping.auto_assign_mode = 'SPECIFIC_STAFF' THEN
            v_assigned_to := v_mapping.head_profile_id;
        ELSIF v_mapping.auto_assign_mode = 'LEAST_LOADED' THEN
            SELECT p.id INTO v_assigned_to
            FROM public.profiles p
            LEFT JOIN (
                SELECT assigned_to, COUNT(*) AS open_cnt
                FROM public.contact_queries
                WHERE school_id = v_school_id AND status NOT IN ('Resolved', 'Closed', 'Spam')
                GROUP BY assigned_to
            ) q ON q.assigned_to = p.id
            WHERE p.school_id = v_school_id
              AND LOWER(p.role) IN ('admin', 'super_admin', 'staff', 'director', 'principal')
              AND COALESCE(p.status, 'Active') IN ('Active', 'ACTIVE', 'active')
            ORDER BY COALESCE(q.open_cnt, 0) ASC, p.created_at ASC
            LIMIT 1;
        END IF;
    END IF;

    v_department_code := COALESCE(v_department_code, 'GENERAL');

    -- Apply active automation rules in execution order
    FOR v_rule IN
        SELECT *
        FROM public.contact_automation_rules
        WHERE school_id = v_school_id
          AND trigger_event = 'ON_ENQUIRY_SUBMITTED'
          AND is_active = TRUE
        ORDER BY execution_order ASC, created_at ASC
    LOOP
        IF (v_rule.condition_json->>'category_code' IS NULL OR UPPER(v_rule.condition_json->>'category_code') = v_category_code)
           AND (v_rule.condition_json->>'department_code' IS NULL OR UPPER(v_rule.condition_json->>'department_code') = v_department_code)
           AND (v_rule.condition_json->>'keyword' IS NULL OR (v_subject || ' ' || v_message) ILIKE ('%' || (v_rule.condition_json->>'keyword') || '%'))
        THEN
            IF NULLIF(v_rule.action_json->>'set_priority', '') IS NOT NULL AND NULLIF(p_payload->>'priority', '') IS NULL THEN
                v_priority := v_rule.action_json->>'set_priority';
            END IF;
            IF NULLIF(v_rule.action_json->>'set_team', '') IS NOT NULL THEN
                v_assigned_team := v_rule.action_json->>'set_team';
            END IF;
            IF NULLIF(v_rule.action_json->>'set_department_code', '') IS NOT NULL THEN
                v_department_code := UPPER(v_rule.action_json->>'set_department_code');
            END IF;
            IF NULLIF(v_rule.action_json->>'assign_to', '') IS NOT NULL THEN
                v_assigned_to := (v_rule.action_json->>'assign_to')::UUID;
            END IF;
        END IF;
    END LOOP;

    IF v_assigned_to IS NOT NULL AND v_status IN ('New', 'Pending') THEN
        v_status := 'Assigned';
    END IF;

    -- Resolve matching SLA policy (most specific match wins)
    SELECT *
    INTO v_sla
    FROM public.contact_sla_policies
    WHERE school_id = v_school_id
      AND is_active = TRUE
      AND (campus_id IS NULL OR campus_id = v_campus_id)
      AND (category_code IS NULL OR UPPER(category_code) = v_category_code)
      AND (department_code IS NULL OR UPPER(department_code) = v_department_code)
      AND (priority IS NULL OR LOWER(priority) = LOWER(v_priority))
    ORDER BY
        (CASE WHEN campus_id IS NOT NULL THEN 1 ELSE 0 END) DESC,
        (CASE WHEN category_code IS NOT NULL THEN 1 ELSE 0 END) DESC,
        (CASE WHEN department_code IS NOT NULL THEN 1 ELSE 0 END) DESC,
        (CASE WHEN priority IS NOT NULL THEN 1 ELSE 0 END) DESC,
        is_default DESC,
        created_at DESC
    LIMIT 1;

    IF v_sla.id IS NOT NULL THEN
        v_first_due := public.fn_contact_add_business_minutes(
            v_now, v_sla.first_response_minutes, v_sla.working_hours_only,
            v_sla.working_days, v_sla.work_start_time, v_sla.work_end_time, v_sla.timezone, v_sla.holidays
        );
        v_res_due := public.fn_contact_add_business_minutes(
            v_now, v_sla.resolution_minutes, v_sla.working_hours_only,
            v_sla.working_days, v_sla.work_start_time, v_sla.work_end_time, v_sla.timezone, v_sla.holidays
        );
    ELSE
        v_first_due := v_now + INTERVAL '24 hours';
        v_res_due := v_now + INTERVAL '48 hours';
    END IF;

    v_ref := public.fn_contact_generate_reference(v_school_id);

    INSERT INTO public.contact_queries (
        school_id, campus_id, reference_number, full_name, email, country_code, mobile_number,
        category_code, department_code, form_type, subject, message, status, priority, source_channel,
        assigned_to, assigned_team, assigned_at, first_response_due_at, resolution_due_at,
        sla_status, visitor_ip, user_agent, language_code, consent_accepted, last_activity_at, metadata
    ) VALUES (
        v_school_id, v_campus_id, v_ref, v_full_name, v_email, v_country_code, v_mobile_number,
        v_category_code, v_department_code, v_form_type, v_subject, v_message, v_status, v_priority, v_source_channel,
        v_assigned_to, v_assigned_team, CASE WHEN v_assigned_to IS NOT NULL THEN v_now ELSE NULL END,
        v_first_due, v_res_due, 'On Track', v_visitor_ip, v_user_agent, v_language_code, v_consent,
        v_now, COALESCE(p_payload->'metadata', '{}'::jsonb)
    )
    RETURNING id INTO v_query_id;

    INSERT INTO public.contact_enquiry_messages (
        query_id, school_id, entry_type, is_internal, sender_type, sender_name, sender_email,
        subject, body_text, delivery_status, created_at
    ) VALUES (
        v_query_id, v_school_id, 'VISITOR_SUBMISSION', FALSE, 'VISITOR', v_full_name, v_email,
        v_subject, v_message, 'RECEIVED', v_now
    )
    RETURNING id INTO v_msg_id;

    IF v_assigned_to IS NOT NULL OR v_assigned_team IS NOT NULL THEN
        INSERT INTO public.contact_assignment_history (
            query_id, school_id, new_assigned_to, new_team, new_department, reason
        ) VALUES (
            v_query_id, v_school_id, v_assigned_to, v_assigned_team, v_department_code, 'Automatic intake routing'
        );
    END IF;

    SELECT value_name INTO v_cat_label
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = v_school_id AND lk.key_code = 'CONTACT_ENQUIRY_CATEGORY' AND UPPER(lv.value_code) = v_category_code
    LIMIT 1;

    RETURN jsonb_build_object(
        'success', TRUE,
        'query_id', v_query_id,
        'message_id', v_msg_id,
        'school_id', v_school_id,
        'reference_number', v_ref,
        'status', v_status,
        'priority', v_priority,
        'category_code', v_category_code,
        'category_label', COALESCE(v_cat_label, v_category_code),
        'department_code', v_department_code,
        'assigned_to', v_assigned_to,
        'assigned_team', v_assigned_team,
        'first_response_due_at', v_first_due,
        'resolution_due_at', v_res_due,
        'auto_ack_enabled', COALESCE((v_cfg->>'auto_ack_enabled')::BOOLEAN, TRUE),
        'auto_ack_template_code', COALESCE(NULLIF(v_cfg->>'auto_ack_template_code', ''), 'CONTACT_AUTO_ACK'),
        'support_email', v_cfg->>'contact_email',
        'support_phone', v_cfg->>'contact_phone',
        'support_hours', v_cfg->>'support_hours',
        'created_at', v_now
    );
END;
$$;

-- =========================================================================
-- 5. Public Safe Enquiry Tracking (NO internal notes / staff emails / IP)
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_contact_public_track_enquiry(
    p_reference_number TEXT,
    p_contact_identifier TEXT,
    p_include_timeline BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_ref TEXT := UPPER(TRIM(COALESCE(p_reference_number, '')));
    v_ident TEXT := LOWER(TRIM(COALESCE(p_contact_identifier, '')));
    v_digits TEXT := regexp_replace(COALESCE(p_contact_identifier, ''), '[^0-9]', '', 'g');
    v_q RECORD;
    v_campus_name TEXT;
    v_cat_label TEXT;
    v_dept_label TEXT;
    v_timeline JSONB := '[]'::jsonb;
BEGIN
    IF v_ref = '' OR v_ident = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Reference number and registered email or mobile number are required.');
    END IF;

    SELECT cq.*
    INTO v_q
    FROM public.contact_queries cq
    WHERE UPPER(cq.reference_number) = v_ref
      AND (
          LOWER(TRIM(cq.email)) = v_ident
          OR (v_digits <> '' AND regexp_replace(COALESCE(cq.country_code, '') || COALESCE(cq.mobile_number, ''), '[^0-9]', '', 'g') LIKE ('%' || RIGHT(v_digits, 10)))
      )
    LIMIT 1;

    IF v_q.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'No enquiry found matching that Reference Number and contact details.');
    END IF;

    SELECT name INTO v_campus_name FROM public.campuses WHERE id = v_q.campus_id LIMIT 1;

    SELECT lv.value_name INTO v_cat_label
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = v_q.school_id AND lk.key_code = 'CONTACT_ENQUIRY_CATEGORY' AND UPPER(lv.value_code) = UPPER(COALESCE(v_q.category_code, ''))
    LIMIT 1;

    SELECT lv.value_name INTO v_dept_label
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = v_q.school_id AND lk.key_code = 'DEPARTMENT' AND UPPER(lv.value_code) = UPPER(COALESCE(v_q.department_code, ''))
    LIMIT 1;

    IF COALESCE(p_include_timeline, FALSE) THEN
        SELECT COALESCE(jsonb_agg(
            jsonb_build_object(
                'id', m.id,
                'entry_type', m.entry_type,
                'sender_type', m.sender_type,
                'sender_label', CASE WHEN m.sender_type = 'VISITOR' THEN m.sender_name ELSE 'Support Desk' END,
                'subject', m.subject,
                'body_text', m.body_text,
                'body_html', m.body_html,
                'attachments', (
                    SELECT COALESCE(jsonb_agg(
                        jsonb_build_object('id', a.id, 'filename', a.original_filename, 'mime_type', a.mime_type, 'file_size', a.file_size)
                    ), '[]'::jsonb)
                    FROM public.contact_enquiry_attachments a
                    WHERE a.message_id = m.id AND a.is_public = TRUE
                ),
                'created_at', m.created_at
            ) ORDER BY m.created_at ASC
        ), '[]'::jsonb)
        INTO v_timeline
        FROM public.contact_enquiry_messages m
        WHERE m.query_id = v_q.id
          AND m.is_internal = FALSE
          AND m.is_draft = FALSE
          AND m.entry_type IN ('VISITOR_SUBMISSION', 'AUTO_ACK', 'REPLY');
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'enquiry', jsonb_build_object(
            'id', v_q.id,
            'school_id', v_q.school_id,
            'reference_number', v_q.reference_number,
            'full_name', v_q.full_name,
            'email', v_q.email,
            'subject', v_q.subject,
            'status', v_q.status,
            'category_code', v_q.category_code,
            'category_label', COALESCE(v_cat_label, v_q.category_code),
            'department_label', COALESCE(v_dept_label, v_q.department_code),
            'campus_name', v_campus_name,
            'sla_status', v_q.sla_status,
            'first_response_due_at', v_q.first_response_due_at,
            'resolution_due_at', v_q.resolution_due_at,
            'resolved_at', v_q.resolved_at,
            'created_at', v_q.created_at,
            'last_activity_at', v_q.last_activity_at
        ),
        'timeline', v_timeline
    );
END;
$$;

-- =========================================================================
-- 6. Admin Inbox KPIs + Filtered / Sorted / Paginated Listing
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_contact_admin_get_inbox(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_filters JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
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
            CASE WHEN v_sort_by = 'full_name' AND v_sort_order = 'asc' THEN full_name END ASC NULLS LAST,
            CASE WHEN v_sort_by = 'full_name' AND v_sort_order = 'desc' THEN full_name END DESC NULLS LAST,
            CASE WHEN v_sort_by = 'subject' AND v_sort_order = 'asc' THEN subject END ASC NULLS LAST,
            CASE WHEN v_sort_by = 'subject' AND v_sort_order = 'desc' THEN subject END DESC NULLS LAST,
            CASE WHEN v_sort_by = 'priority' AND v_sort_order = 'asc' THEN (CASE priority WHEN 'Urgent' THEN 4 WHEN 'High' THEN 3 WHEN 'Medium' THEN 2 ELSE 1 END) END ASC NULLS LAST,
            CASE WHEN v_sort_by = 'priority' AND v_sort_order = 'desc' THEN (CASE priority WHEN 'Urgent' THEN 4 WHEN 'High' THEN 3 WHEN 'Medium' THEN 2 ELSE 1 END) END DESC NULLS LAST,
            CASE WHEN v_sort_by = 'status' AND v_sort_order = 'asc' THEN status END ASC NULLS LAST,
            CASE WHEN v_sort_by = 'status' AND v_sort_order = 'desc' THEN status END DESC NULLS LAST,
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
$$;

-- =========================================================================
-- 7. Admin Enquiry Full Detail + Timeline + Attachments + History
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_contact_admin_get_detail(
    p_query_id UUID,
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_q RECORD;
    v_assignee_name TEXT;
    v_campus_name TEXT;
    v_cat_label TEXT;
    v_dept_label TEXT;
    v_timeline JSONB := '[]'::jsonb;
    v_attachments JSONB := '[]'::jsonb;
    v_history JSONB := '[]'::jsonb;
    v_computed_sla TEXT;
BEGIN
    SELECT * INTO v_q
    FROM public.contact_queries
    WHERE id = p_query_id
      AND (p_school_id IS NULL OR school_id = p_school_id)
    LIMIT 1;

    IF v_q.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Contact enquiry not found');
    END IF;

    SELECT full_name INTO v_assignee_name FROM public.profiles WHERE id = v_q.assigned_to LIMIT 1;
    SELECT name INTO v_campus_name FROM public.campuses WHERE id = v_q.campus_id LIMIT 1;

    SELECT lv.value_name INTO v_cat_label
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = v_q.school_id AND lk.key_code = 'CONTACT_ENQUIRY_CATEGORY' AND UPPER(lv.value_code) = UPPER(COALESCE(v_q.category_code, ''))
    LIMIT 1;

    SELECT lv.value_name INTO v_dept_label
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
    WHERE lk.school_id = v_q.school_id AND lk.key_code = 'DEPARTMENT' AND UPPER(lv.value_code) = UPPER(COALESCE(v_q.department_code, ''))
    LIMIT 1;

    v_computed_sla := CASE
        WHEN v_q.status IN ('Resolved', 'Closed') THEN 'Met'
        WHEN v_q.resolution_due_at IS NOT NULL AND v_q.resolution_due_at < NOW() THEN 'Overdue'
        WHEN v_q.resolution_due_at IS NOT NULL AND v_q.resolution_due_at <= (NOW() + INTERVAL '4 hours') THEN 'Due Soon'
        ELSE COALESCE(v_q.sla_status, 'On Track')
    END;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', m.id,
            'entry_type', m.entry_type,
            'is_internal', m.is_internal,
            'is_draft', m.is_draft,
            'sender_type', m.sender_type,
            'sender_profile_id', m.sender_profile_id,
            'sender_name', m.sender_name,
            'sender_email', m.sender_email,
            'recipient_email', m.recipient_email,
            'subject', m.subject,
            'body_html', m.body_html,
            'body_text', m.body_text,
            'attachments', m.attachments,
            'scheduled_at', m.scheduled_at,
            'mq_message_id', m.mq_message_id,
            'delivery_status', m.delivery_status,
            'created_at', m.created_at
        ) ORDER BY m.created_at ASC
    ), '[]'::jsonb)
    INTO v_timeline
    FROM public.contact_enquiry_messages m
    WHERE m.query_id = v_q.id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', a.id,
            'message_id', a.message_id,
            'original_filename', a.original_filename,
            'mime_type', a.mime_type,
            'file_size', a.file_size,
            'is_public', a.is_public,
            'created_at', a.created_at
        ) ORDER BY a.created_at ASC
    ), '[]'::jsonb)
    INTO v_attachments
    FROM public.contact_enquiry_attachments a
    WHERE a.query_id = v_q.id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', h.id,
            'previous_assigned_to', h.previous_assigned_to,
            'previous_assigned_name', pp.full_name,
            'new_assigned_to', h.new_assigned_to,
            'new_assigned_name', np.full_name,
            'previous_team', h.previous_team,
            'new_team', h.new_team,
            'assigned_by_name', ab.full_name,
            'reason', h.reason,
            'created_at', h.created_at
        ) ORDER BY h.created_at DESC
    ), '[]'::jsonb)
    INTO v_history
    FROM public.contact_assignment_history h
    LEFT JOIN public.profiles pp ON pp.id = h.previous_assigned_to
    LEFT JOIN public.profiles np ON np.id = h.new_assigned_to
    LEFT JOIN public.profiles ab ON ab.id = h.assigned_by
    WHERE h.query_id = v_q.id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'enquiry', jsonb_build_object(
            'id', v_q.id,
            'school_id', v_q.school_id,
            'campus_id', v_q.campus_id,
            'campus_name', v_campus_name,
            'reference_number', v_q.reference_number,
            'full_name', v_q.full_name,
            'email', v_q.email,
            'country_code', v_q.country_code,
            'mobile_number', v_q.mobile_number,
            'category_code', v_q.category_code,
            'category_label', COALESCE(v_cat_label, v_q.category_code),
            'department_code', v_q.department_code,
            'department_label', COALESCE(v_dept_label, v_q.department_code),
            'subject', v_q.subject,
            'message', v_q.message,
            'status', v_q.status,
            'priority', v_q.priority,
            'source_channel', v_q.source_channel,
            'response', v_q.response,
            'assigned_to', v_q.assigned_to,
            'assignee_name', v_assignee_name,
            'assigned_team', v_q.assigned_team,
            'assigned_at', v_q.assigned_at,
            'sla_status', v_computed_sla,
            'first_response_due_at', v_q.first_response_due_at,
            'resolution_due_at', v_q.resolution_due_at,
            'first_responded_at', v_q.first_responded_at,
            'resolved_at', v_q.resolved_at,
            'closed_at', v_q.closed_at,
            'is_spam', v_q.is_spam,
            'is_archived', v_q.is_archived,
            'internal_notes_summary', v_q.internal_notes_summary,
            'draft_reply', v_q.draft_reply,
            'reopened_count', v_q.reopened_count,
            'language_code', v_q.language_code,
            'last_activity_at', v_q.last_activity_at,
            'created_at', v_q.created_at,
            'updated_at', v_q.updated_at
        ),
        'timeline', v_timeline,
        'attachments', v_attachments,
        'assignment_history', v_history
    );
END;
$$;

-- =========================================================================
-- 8. Admin Assign Enquiry (Staff / Team / Department)
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_contact_admin_assign_enquiry(
    p_query_id UUID,
    p_school_id UUID,
    p_assigned_to UUID,
    p_assigned_team TEXT,
    p_department_code TEXT,
    p_actor_id UUID,
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_q RECORD;
    v_new_status TEXT;
    v_assignee_name TEXT := NULL;
    v_actor_name TEXT := NULL;
    v_now TIMESTAMPTZ := NOW();
BEGIN
    SELECT * INTO v_q FROM public.contact_queries
    WHERE id = p_query_id AND (p_school_id IS NULL OR school_id = p_school_id)
    LIMIT 1;

    IF v_q.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Enquiry not found');
    END IF;

    SELECT full_name INTO v_assignee_name FROM public.profiles WHERE id = p_assigned_to LIMIT 1;
    SELECT full_name INTO v_actor_name FROM public.profiles WHERE id = p_actor_id LIMIT 1;

    v_new_status := v_q.status;
    IF p_assigned_to IS NOT NULL AND v_q.status IN ('New', 'Pending') THEN
        v_new_status := 'Assigned';
    END IF;

    UPDATE public.contact_queries
    SET
        assigned_to = p_assigned_to,
        assigned_team = COALESCE(NULLIF(TRIM(p_assigned_team), ''), assigned_team),
        department_code = COALESCE(NULLIF(UPPER(TRIM(p_department_code)), ''), department_code),
        assigned_by = p_actor_id,
        assigned_at = v_now,
        status = v_new_status,
        last_activity_at = v_now,
        updated_by = p_actor_id,
        updated_at = v_now
    WHERE id = v_q.id;

    INSERT INTO public.contact_assignment_history (
        query_id, school_id, previous_assigned_to, new_assigned_to,
        previous_team, new_team, previous_department, new_department, assigned_by, reason
    ) VALUES (
        v_q.id, v_q.school_id, v_q.assigned_to, p_assigned_to,
        v_q.assigned_team, COALESCE(NULLIF(TRIM(p_assigned_team), ''), v_q.assigned_team),
        v_q.department_code, COALESCE(NULLIF(UPPER(TRIM(p_department_code)), ''), v_q.department_code),
        p_actor_id, p_reason
    );

    INSERT INTO public.contact_enquiry_messages (
        query_id, school_id, entry_type, is_internal, sender_type, sender_profile_id,
        sender_name, subject, body_text, delivery_status, created_by
    ) VALUES (
        v_q.id, v_q.school_id, 'SYSTEM_EVENT', TRUE, 'SYSTEM', p_actor_id,
        COALESCE(v_actor_name, 'System'),
        'Enquiry Assigned',
        'Assigned to ' || COALESCE(v_assignee_name, NULLIF(TRIM(p_assigned_team), ''), 'Unassigned') ||
        CASE WHEN NULLIF(TRIM(COALESCE(p_reason, '')), '') IS NOT NULL THEN ' (' || TRIM(p_reason) || ')' ELSE '' END,
        'LOGGED',
        p_actor_id
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'query_id', v_q.id,
        'assigned_to', p_assigned_to,
        'assignee_name', v_assignee_name,
        'assigned_team', COALESCE(NULLIF(TRIM(p_assigned_team), ''), v_q.assigned_team),
        'status', v_new_status
    );
END;
$$;

-- =========================================================================
-- 9. Admin Reply / Forward / Draft / Scheduled Reply / Internal Note
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_contact_admin_add_message_or_note(
    p_query_id UUID,
    p_school_id UUID,
    p_actor_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_q RECORD;
    v_entry_type TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'entry_type'), ''), 'REPLY'));
    v_is_internal BOOLEAN := COALESCE((p_payload->>'is_internal')::BOOLEAN, v_entry_type = 'INTERNAL_NOTE');
    v_is_draft BOOLEAN := COALESCE((p_payload->>'is_draft')::BOOLEAN, v_entry_type = 'DRAFT');
    v_body_html TEXT := NULLIF(p_payload->>'body_html', '');
    v_body_text TEXT := TRIM(COALESCE(p_payload->>'body_text', ''));
    v_subject TEXT := COALESCE(NULLIF(TRIM(p_payload->>'subject'), ''), '');
    v_recipient_email TEXT := NULLIF(TRIM(p_payload->>'recipient_email'), '');
    v_target_status TEXT := NULLIF(TRIM(COALESCE(p_payload->>'target_status', '')), '');
    v_scheduled_at TIMESTAMPTZ := NULLIF(p_payload->>'scheduled_at', '')::TIMESTAMPTZ;
    v_template_id UUID := NULLIF(p_payload->>'template_id', '')::UUID;
    v_mq_message_id UUID := NULLIF(p_payload->>'mq_message_id', '')::UUID;
    v_attachments JSONB := COALESCE(p_payload->'attachments', '[]'::jsonb);
    v_actor RECORD;
    v_now TIMESTAMPTZ := NOW();
    v_msg_id UUID;
    v_new_status TEXT;
BEGIN
    SELECT * INTO v_q FROM public.contact_queries
    WHERE id = p_query_id AND (p_school_id IS NULL OR school_id = p_school_id)
    LIMIT 1;

    IF v_q.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Enquiry not found');
    END IF;

    SELECT id, full_name, email INTO v_actor FROM public.profiles WHERE id = p_actor_id LIMIT 1;

    IF v_subject = '' THEN
        v_subject := 'Re: [' || COALESCE(v_q.reference_number, 'ENQ') || '] ' || v_q.subject;
    END IF;

    IF v_is_draft THEN
        UPDATE public.contact_queries
        SET draft_reply = COALESCE(v_body_html, v_body_text), updated_by = p_actor_id, updated_at = v_now
        WHERE id = v_q.id;

        DELETE FROM public.contact_enquiry_messages WHERE query_id = v_q.id AND is_draft = TRUE;
    END IF;

    INSERT INTO public.contact_enquiry_messages (
        query_id, school_id, entry_type, is_internal, is_draft, sender_type,
        sender_profile_id, sender_name, sender_email, recipient_email,
        subject, body_html, body_text, attachments, template_id, scheduled_at,
        mq_message_id, delivery_status, created_by
    ) VALUES (
        v_q.id, v_q.school_id, v_entry_type, v_is_internal, v_is_draft, 'STAFF',
        p_actor_id, COALESCE(v_actor.full_name, 'Support Staff'), v_actor.email,
        COALESCE(v_recipient_email, CASE WHEN NOT v_is_internal THEN v_q.email ELSE NULL END),
        v_subject, v_body_html, v_body_text, v_attachments, v_template_id, v_scheduled_at,
        v_mq_message_id,
        CASE WHEN v_is_draft THEN 'DRAFT' WHEN v_entry_type = 'SCHEDULED_REPLY' THEN 'SCHEDULED' WHEN v_is_internal THEN 'INTERNAL' ELSE 'QUEUED' END,
        p_actor_id
    )
    RETURNING id INTO v_msg_id;

    v_new_status := v_q.status;

    IF v_is_internal AND NOT v_is_draft THEN
        UPDATE public.contact_queries
        SET
            internal_notes_summary = v_body_text,
            last_activity_at = v_now,
            updated_by = p_actor_id,
            updated_at = v_now
        WHERE id = v_q.id;
    ELSIF NOT v_is_draft THEN
        IF v_target_status IS NOT NULL THEN
            v_new_status := v_target_status;
        ELSIF v_q.status IN ('New', 'Pending', 'Assigned') THEN
            v_new_status := 'In Progress';
        END IF;

        UPDATE public.contact_queries
        SET
            status = v_new_status,
            response = CASE WHEN v_entry_type IN ('REPLY', 'FORWARD') THEN v_body_text ELSE response END,
            draft_reply = CASE WHEN v_entry_type = 'REPLY' THEN NULL ELSE draft_reply END,
            first_responded_at = CASE WHEN v_q.first_responded_at IS NULL AND v_entry_type IN ('REPLY', 'FORWARD') THEN v_now ELSE v_q.first_responded_at END,
            resolved_at = CASE WHEN v_new_status = 'Resolved' THEN COALESCE(resolved_at, v_now) ELSE resolved_at END,
            closed_at = CASE WHEN v_new_status = 'Closed' THEN COALESCE(closed_at, v_now) ELSE closed_at END,
            sla_status = CASE WHEN v_new_status IN ('Resolved', 'Closed') THEN 'Met' ELSE sla_status END,
            last_activity_at = v_now,
            updated_by = p_actor_id,
            updated_at = v_now
        WHERE id = v_q.id;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'message_id', v_msg_id,
        'query_id', v_q.id,
        'status', v_new_status,
        'is_internal', v_is_internal,
        'is_draft', v_is_draft
    );
END;
$$;

-- =========================================================================
-- 10. Admin Bulk Operations
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_contact_admin_bulk_action(
    p_school_id UUID,
    p_actor_id UUID,
    p_query_ids UUID[],
    p_action TEXT,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_action TEXT := UPPER(TRIM(COALESCE(p_action, '')));
    v_count INTEGER := 0;
    v_now TIMESTAMPTZ := NOW();
    v_val TEXT;
    v_uid UUID;
BEGIN
    IF p_query_ids IS NULL OR array_length(p_query_ids, 1) IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'No enquiries selected');
    END IF;

    IF v_action = 'SET_STATUS' THEN
        v_val := COALESCE(NULLIF(TRIM(p_payload->>'status'), ''), 'In Progress');
        UPDATE public.contact_queries
        SET
            status = v_val,
            is_spam = (LOWER(v_val) = 'spam'),
            resolved_at = CASE WHEN v_val = 'Resolved' THEN COALESCE(resolved_at, v_now) ELSE resolved_at END,
            closed_at = CASE WHEN v_val = 'Closed' THEN COALESCE(closed_at, v_now) ELSE closed_at END,
            sla_status = CASE WHEN v_val IN ('Resolved', 'Closed') THEN 'Met' ELSE sla_status END,
            last_activity_at = v_now,
            updated_by = p_actor_id,
            updated_at = v_now
        WHERE id = ANY(p_query_ids) AND (p_school_id IS NULL OR school_id = p_school_id);
        GET DIAGNOSTICS v_count = ROW_COUNT;

    ELSIF v_action = 'ASSIGN' THEN
        v_uid := NULLIF(p_payload->>'assigned_to', '')::UUID;
        v_val := NULLIF(TRIM(COALESCE(p_payload->>'assigned_team', '')), '');
        UPDATE public.contact_queries
        SET
            assigned_to = v_uid,
            assigned_team = COALESCE(v_val, assigned_team),
            assigned_by = p_actor_id,
            assigned_at = v_now,
            status = CASE WHEN v_uid IS NOT NULL AND status IN ('New', 'Pending') THEN 'Assigned' ELSE status END,
            last_activity_at = v_now,
            updated_by = p_actor_id,
            updated_at = v_now
        WHERE id = ANY(p_query_ids) AND (p_school_id IS NULL OR school_id = p_school_id);
        GET DIAGNOSTICS v_count = ROW_COUNT;

    ELSIF v_action = 'SET_PRIORITY' THEN
        v_val := COALESCE(NULLIF(TRIM(p_payload->>'priority'), ''), 'Medium');
        UPDATE public.contact_queries
        SET priority = v_val, last_activity_at = v_now, updated_by = p_actor_id, updated_at = v_now
        WHERE id = ANY(p_query_ids) AND (p_school_id IS NULL OR school_id = p_school_id);
        GET DIAGNOSTICS v_count = ROW_COUNT;

    ELSIF v_action = 'MARK_SPAM' THEN
        UPDATE public.contact_queries
        SET status = 'Spam', is_spam = TRUE, last_activity_at = v_now, updated_by = p_actor_id, updated_at = v_now
        WHERE id = ANY(p_query_ids) AND (p_school_id IS NULL OR school_id = p_school_id);
        GET DIAGNOSTICS v_count = ROW_COUNT;

    ELSIF v_action = 'ARCHIVE' THEN
        UPDATE public.contact_queries
        SET is_archived = TRUE, last_activity_at = v_now, updated_by = p_actor_id, updated_at = v_now
        WHERE id = ANY(p_query_ids) AND (p_school_id IS NULL OR school_id = p_school_id);
        GET DIAGNOSTICS v_count = ROW_COUNT;
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'error', 'Unsupported bulk action: ' || v_action);
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'updated_count', v_count, 'action', v_action);
END;
$$;

-- =========================================================================
-- 11. Periodic SLA Status Evaluator (Due Soon Reminders & Overdue Escalations)
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_contact_evaluate_sla_statuses(p_school_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_now TIMESTAMPTZ := NOW();
    v_reminders JSONB := '[]'::jsonb;
    v_escalations JSONB := '[]'::jsonb;
    v_updated INTEGER := 0;
BEGIN
    UPDATE public.contact_queries
    SET sla_status = CASE
        WHEN status IN ('Resolved', 'Closed') THEN 'Met'
        WHEN resolution_due_at IS NOT NULL AND resolution_due_at < v_now THEN 'Overdue'
        WHEN resolution_due_at IS NOT NULL AND resolution_due_at <= (v_now + INTERVAL '2 hours') THEN 'Due Soon'
        ELSE 'On Track'
    END
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND is_spam = FALSE
      AND is_archived = FALSE
      AND sla_status IS DISTINCT FROM (
          CASE
              WHEN status IN ('Resolved', 'Closed') THEN 'Met'
              WHEN resolution_due_at IS NOT NULL AND resolution_due_at < v_now THEN 'Overdue'
              WHEN resolution_due_at IS NOT NULL AND resolution_due_at <= (v_now + INTERVAL '2 hours') THEN 'Due Soon'
              ELSE 'On Track'
          END
      );
    GET DIAGNOSTICS v_updated = ROW_COUNT;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', cq.id,
            'school_id', cq.school_id,
            'reference_number', cq.reference_number,
            'subject', cq.subject,
            'assigned_to', cq.assigned_to,
            'resolution_due_at', cq.resolution_due_at
        )
    ), '[]'::jsonb)
    INTO v_reminders
    FROM public.contact_queries cq
    WHERE (p_school_id IS NULL OR cq.school_id = p_school_id)
      AND cq.status NOT IN ('Resolved', 'Closed', 'Spam')
      AND cq.is_spam = FALSE
      AND cq.sla_reminder_sent_at IS NULL
      AND cq.resolution_due_at IS NOT NULL
      AND cq.resolution_due_at <= (v_now + INTERVAL '2 hours')
      AND cq.resolution_due_at > v_now;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', cq.id,
            'school_id', cq.school_id,
            'reference_number', cq.reference_number,
            'subject', cq.subject,
            'assigned_to', cq.assigned_to,
            'resolution_due_at', cq.resolution_due_at
        )
    ), '[]'::jsonb)
    INTO v_escalations
    FROM public.contact_queries cq
    WHERE (p_school_id IS NULL OR cq.school_id = p_school_id)
      AND cq.status NOT IN ('Resolved', 'Closed', 'Spam')
      AND cq.is_spam = FALSE
      AND cq.sla_escalated_at IS NULL
      AND cq.resolution_due_at IS NOT NULL
      AND cq.resolution_due_at < v_now;

    RETURN jsonb_build_object(
        'success', TRUE,
        'updated_rows', v_updated,
        'reminders', v_reminders,
        'escalations', v_escalations
    );
END;
$$;

-- =========================================================================
-- 12. Admin Reports & SLA Analytics Aggregation
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_contact_admin_get_reports(
    p_school_id UUID,
    p_date_from TIMESTAMPTZ DEFAULT NULL,
    p_date_to TIMESTAMPTZ DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_summary JSONB;
    v_by_category JSONB := '[]'::jsonb;
    v_by_department JSONB := '[]'::jsonb;
    v_by_campus JSONB := '[]'::jsonb;
    v_by_channel JSONB := '[]'::jsonb;
    v_by_staff JSONB := '[]'::jsonb;
    v_daily_trend JSONB := '[]'::jsonb;
BEGIN
    SELECT jsonb_build_object(
        'total_enquiries', COUNT(*),
        'resolved_count', COUNT(*) FILTER (WHERE status IN ('Resolved', 'Closed')),
        'open_count', COUNT(*) FILTER (WHERE status NOT IN ('Resolved', 'Closed', 'Spam') AND NOT is_spam),
        'overdue_count', COUNT(*) FILTER (WHERE status NOT IN ('Resolved', 'Closed', 'Spam') AND resolution_due_at < NOW()),
        'spam_count', COUNT(*) FILTER (WHERE is_spam OR status = 'Spam'),
        'reopened_total', COALESCE(SUM(reopened_count), 0),
        'avg_first_response_minutes', ROUND(COALESCE(AVG(EXTRACT(EPOCH FROM (first_responded_at - created_at)) / 60.0) FILTER (WHERE first_responded_at IS NOT NULL), 0)::NUMERIC, 1),
        'avg_resolution_minutes', ROUND(COALESCE(AVG(EXTRACT(EPOCH FROM (resolved_at - created_at)) / 60.0) FILTER (WHERE resolved_at IS NOT NULL), 0)::NUMERIC, 1),
        'sla_compliance_pct', CASE
            WHEN COUNT(*) FILTER (WHERE resolved_at IS NOT NULL) = 0 THEN 100.0
            ELSE ROUND(
                (100.0 * COUNT(*) FILTER (WHERE resolved_at IS NOT NULL AND (resolution_due_at IS NULL OR resolved_at <= resolution_due_at))
                 / COUNT(*) FILTER (WHERE resolved_at IS NOT NULL))::NUMERIC, 1
            )
        END
    )
    INTO v_summary
    FROM public.contact_queries
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND (p_date_from IS NULL OR created_at >= p_date_from)
      AND (p_date_to IS NULL OR created_at <= p_date_to);

    SELECT COALESCE(jsonb_agg(jsonb_build_object('category_code', k, 'count', c) ORDER BY c DESC), '[]'::jsonb)
    INTO v_by_category
    FROM (
        SELECT COALESCE(category_code, 'GENERAL') AS k, COUNT(*) AS c
        FROM public.contact_queries
        WHERE (p_school_id IS NULL OR school_id = p_school_id)
          AND (p_date_from IS NULL OR created_at >= p_date_from)
          AND (p_date_to IS NULL OR created_at <= p_date_to)
        GROUP BY 1
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('department_code', k, 'count', c) ORDER BY c DESC), '[]'::jsonb)
    INTO v_by_department
    FROM (
        SELECT COALESCE(department_code, 'GENERAL') AS k, COUNT(*) AS c
        FROM public.contact_queries
        WHERE (p_school_id IS NULL OR school_id = p_school_id)
          AND (p_date_from IS NULL OR created_at >= p_date_from)
          AND (p_date_to IS NULL OR created_at <= p_date_to)
        GROUP BY 1
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('campus_name', k, 'count', c) ORDER BY c DESC), '[]'::jsonb)
    INTO v_by_campus
    FROM (
        SELECT COALESCE(c.name, 'All / Main') AS k, COUNT(*) AS cnt
        FROM public.contact_queries cq
        LEFT JOIN public.campuses c ON c.id = cq.campus_id
        WHERE (p_school_id IS NULL OR cq.school_id = p_school_id)
          AND (p_date_from IS NULL OR cq.created_at >= p_date_from)
          AND (p_date_to IS NULL OR cq.created_at <= p_date_to)
        GROUP BY 1
    ) t(k, c);

    SELECT COALESCE(jsonb_agg(jsonb_build_object('channel', k, 'count', c) ORDER BY c DESC), '[]'::jsonb)
    INTO v_by_channel
    FROM (
        SELECT COALESCE(source_channel, 'Public Contact Form') AS k, COUNT(*) AS c
        FROM public.contact_queries
        WHERE (p_school_id IS NULL OR school_id = p_school_id)
          AND (p_date_from IS NULL OR created_at >= p_date_from)
          AND (p_date_to IS NULL OR created_at <= p_date_to)
        GROUP BY 1
    ) t;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'staff_name', staff_name,
            'assigned_count', assigned_cnt,
            'resolved_count', resolved_cnt,
            'avg_response_minutes', avg_resp_min
        ) ORDER BY assigned_cnt DESC
    ), '[]'::jsonb)
    INTO v_by_staff
    FROM (
        SELECT
            COALESCE(p.full_name, NULLIF(cq.assigned_team, ''), 'Unassigned') AS staff_name,
            COUNT(*) AS assigned_cnt,
            COUNT(*) FILTER (WHERE cq.status IN ('Resolved', 'Closed')) AS resolved_cnt,
            ROUND(COALESCE(AVG(EXTRACT(EPOCH FROM (cq.first_responded_at - cq.created_at)) / 60.0) FILTER (WHERE cq.first_responded_at IS NOT NULL), 0)::NUMERIC, 1) AS avg_resp_min
        FROM public.contact_queries cq
        LEFT JOIN public.profiles p ON p.id = cq.assigned_to
        WHERE (p_school_id IS NULL OR cq.school_id = p_school_id)
          AND (p_date_from IS NULL OR cq.created_at >= p_date_from)
          AND (p_date_to IS NULL OR cq.created_at <= p_date_to)
        GROUP BY 1
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('day', d, 'count', c, 'resolved', r) ORDER BY d ASC), '[]'::jsonb)
    INTO v_daily_trend
    FROM (
        SELECT
            to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS d,
            COUNT(*) AS c,
            COUNT(*) FILTER (WHERE status IN ('Resolved', 'Closed')) AS r
        FROM public.contact_queries
        WHERE (p_school_id IS NULL OR school_id = p_school_id)
          AND created_at >= COALESCE(p_date_from, NOW() - INTERVAL '30 days')
          AND (p_date_to IS NULL OR created_at <= p_date_to)
        GROUP BY 1
    ) t;

    RETURN jsonb_build_object(
        'success', TRUE,
        'summary', v_summary,
        'by_category', v_by_category,
        'by_department', v_by_department,
        'by_campus', v_by_campus,
        'by_channel', v_by_channel,
        'by_staff', v_by_staff,
        'daily_trend', v_daily_trend
    );
END;
$$;

COMMIT;
