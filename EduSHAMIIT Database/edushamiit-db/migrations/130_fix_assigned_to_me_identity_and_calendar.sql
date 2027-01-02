-- ============================================================================
-- Migration 130: Multi-ID User Alias Resolution for "Assigned to Me" across
--   Calendar (Summary, Participants, Schedule List) and Work Management
--   (Partner Compat + Institute/Tenant Overview, Kanban, Paged List)
-- Safe, idempotent migration.
-- ============================================================================

DO $outer$
BEGIN
    CREATE OR REPLACE FUNCTION public.fn_resolve_work_user_aliases(p_user_id UUID)
    RETURNS UUID[]
    LANGUAGE plpgsql
    STABLE
    SECURITY DEFINER
    SET search_path TO 'public', 'auth', 'pg_catalog'
    AS $body$
    DECLARE
        v_ids UUID[] := ARRAY[]::UUID[];
        v_emails TEXT[] := ARRAY[]::TEXT[];
        v_resolved_plat UUID;
    BEGIN
        IF p_user_id IS NULL THEN
            RETURN v_ids;
        END IF;

        v_ids := ARRAY[p_user_id];
        v_resolved_plat := public.fn_resolve_platform_user_id(p_user_id);
        IF v_resolved_plat IS NOT NULL AND NOT (v_resolved_plat = ANY(v_ids)) THEN
            v_ids := array_append(v_ids, v_resolved_plat);
        END IF;

        SELECT COALESCE(array_agg(DISTINCT LOWER(TRIM(em))), ARRAY[]::TEXT[])
        INTO v_emails
        FROM (
            SELECT email AS em FROM public.platform_users WHERE id = ANY(v_ids) AND deleted_at IS NULL AND NULLIF(TRIM(email), '') IS NOT NULL
            UNION ALL
            SELECT email AS em FROM public.profiles WHERE (id = ANY(v_ids) OR public.fn_safe_uuid(user_id) = ANY(v_ids)) AND NULLIF(TRIM(email), '') IS NOT NULL
        ) e;

        SELECT COALESCE(array_agg(DISTINCT u), ARRAY[]::UUID[])
        INTO v_ids
        FROM (
            SELECT unnest(v_ids) AS u
            UNION ALL
            SELECT pu.id AS u
            FROM public.platform_users pu
            WHERE pu.deleted_at IS NULL
              AND (pu.id = ANY(v_ids) OR (array_length(v_emails, 1) > 0 AND LOWER(TRIM(pu.email)) = ANY(v_emails)))
            UNION ALL
            SELECT pr.id AS u
            FROM public.profiles pr
            WHERE pr.id = ANY(v_ids)
               OR public.fn_safe_uuid(pr.user_id) = ANY(v_ids)
               OR (array_length(v_emails, 1) > 0 AND LOWER(TRIM(pr.email)) = ANY(v_emails))
            UNION ALL
            SELECT public.fn_safe_uuid(pr.user_id) AS u
            FROM public.profiles pr
            WHERE public.fn_safe_uuid(pr.user_id) IS NOT NULL
              AND (pr.id = ANY(v_ids) OR public.fn_safe_uuid(pr.user_id) = ANY(v_ids) OR (array_length(v_emails, 1) > 0 AND LOWER(TRIM(pr.email)) = ANY(v_emails)))
        ) all_ids
        WHERE u IS NOT NULL;

        RETURN v_ids;
    END;
    $body$;

    CREATE OR REPLACE FUNCTION public.fn_resolve_platform_work_assignees_json(
        p_assignee_ids UUID[],
        p_assignee_id UUID DEFAULT NULL,
        p_partner_id UUID DEFAULT NULL,
        p_is_root BOOLEAN DEFAULT TRUE
    )
    RETURNS JSONB
    LANGUAGE plpgsql
    STABLE
    SECURITY DEFINER
    SET search_path TO 'public', 'pg_catalog'
    AS $body$
    DECLARE
        v_raw_ids UUID[] := COALESCE(p_assignee_ids, ARRAY[]::UUID[]);
        v_res JSONB := '[]'::jsonb;
    BEGIN
        IF p_assignee_id IS NOT NULL AND NOT (p_assignee_id = ANY(v_raw_ids)) THEN
            v_raw_ids := array_prepend(p_assignee_id, v_raw_ids);
        END IF;
        IF COALESCE(array_length(v_raw_ids, 1), 0) = 0 THEN
            RETURN '[]'::jsonb;
        END IF;

        WITH ordered_raw AS (
            SELECT aid, ord
            FROM unnest(v_raw_ids) WITH ORDINALITY AS t(aid, ord)
            WHERE aid IS NOT NULL
        ),
        resolved AS (
            SELECT DISTINCT ON (COALESCE(pu.id, pr.id, r.aid))
                r.ord,
                COALESCE(pu.id, pr.id, r.aid) AS primary_uid,
                pu.id AS platform_user_id,
                COALESCE(public.fn_safe_uuid(pr.user_id), pu.id) AS auth_user_id,
                COALESCE(NULLIF(TRIM(pu.full_name), ''), NULLIF(TRIM(pr.full_name), ''), 'Staff') AS full_name,
                COALESCE(pu.email, pr.email) AS email,
                COALESCE(pu.avatar_url, pr.avatar_url) AS avatar_url,
                COALESCE(pu.department, pr.department, 'Operations') AS department,
                COALESCE(NULLIF(TRIM(pu.designation), ''), NULLIF(TRIM(pr.role), ''), 'Staff') AS role
            FROM ordered_raw r
            LEFT JOIN public.platform_users pu
              ON pu.id = COALESCE(public.fn_resolve_platform_user_id(r.aid), r.aid)
             AND pu.deleted_at IS NULL
             AND (p_is_root = TRUE OR p_partner_id IS NULL OR pu.partner_id = p_partner_id)
            LEFT JOIN public.profiles pr
              ON pr.id = r.aid
              OR public.fn_safe_uuid(pr.user_id) = r.aid
              OR (pu.email IS NOT NULL AND LOWER(pr.email) = LOWER(pu.email))
            WHERE pu.id IS NOT NULL OR (p_is_root = TRUE AND pr.id IS NOT NULL)
            ORDER BY COALESCE(pu.id, pr.id, r.aid), r.ord ASC
        )
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'user_id', resolved.primary_uid,
            'id', resolved.primary_uid,
            'platform_user_id', resolved.platform_user_id,
            'auth_user_id', resolved.auth_user_id,
            'full_name', resolved.full_name,
            'email', resolved.email,
            'avatar_url', resolved.avatar_url,
            'department', resolved.department,
            'role', resolved.role
        ) ORDER BY resolved.ord ASC), '[]'::jsonb)
        INTO v_res
        FROM resolved;

        RETURN COALESCE(v_res, '[]'::jsonb);
    END;
    $body$;

    -- Calendar participants with alias-aware RSVP resolution
    CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_get_participants_json(p_schedule_id UUID)
    RETURNS JSONB
    LANGUAGE plpgsql
    STABLE
    SECURITY DEFINER
    SET search_path TO 'public', 'pg_catalog'
    AS $body$
    DECLARE
        v_parts JSONB := '[]'::jsonb;
    BEGIN
        WITH merged AS (
            SELECT DISTINCT ON (COALESCE(COALESCE(pu.id, p.user_id)::text, 'role:' || LOWER(COALESCE(p.target_role, '')) || ':' || p.id::text))
                p.id::text AS id,
                p.schedule_id::text AS schedule_id,
                COALESCE(pu.id, p.user_id)::text AS user_id,
                COALESCE(public.fn_safe_uuid(pr.user_id), pu.id, p.user_id)::text AS auth_user_id,
                p.target_role,
                p.target_class,
                p.target_section,
                p.class_id::text AS class_id,
                p.section_id::text AS section_id,
                p.target_subject_id::text AS target_subject_id,
                p.target_subject,
                p.participant_type,
                COALESCE(NULLIF(p.participation_role, ''), 'required') AS participation_role,
                COALESCE(NULLIF(p.permission, ''), 'can_view') AS permission,
                COALESCE(
                    NULLIF(LOWER(TRIM(r_direct.status)), ''),
                    NULLIF(LOWER(TRIM(p.rsvp_status)), ''),
                    'pending'
                ) AS rsvp_status,
                COALESCE(r_direct.decline_reason, p.decline_reason) AS decline_reason,
                COALESCE(r_direct.updated_at, p.rsvp_at) AS rsvp_at,
                COALESCE(
                    NULLIF(TRIM(pu.full_name), ''),
                    NULLIF(TRIM(pr.full_name), ''),
                    NULLIF(TRIM(p.full_name), ''),
                    NULLIF(TRIM(r_direct.user_name), ''),
                    CASE
                        WHEN p.target_role IS NOT NULL THEN 'All ' || INITCAP(REPLACE(p.target_role, '_', ' '))
                        ELSE 'Participant'
                    END
                ) AS full_name,
                COALESCE(pu.email, pr.email, p.email) AS email,
                COALESCE(pu.avatar_url, pr.avatar_url) AS avatar_url,
                COALESCE(
                    r_top.name,
                    p.target_role,
                    NULLIF(TRIM(p.role_display), ''),
                    CASE WHEN p.participant_type = 'role' THEN p.target_role ELSE 'staff' END
                ) AS role,
                p.created_at
            FROM public.platform_calendar_participants p
            LEFT JOIN public.platform_users pu
              ON pu.id = COALESCE(public.fn_resolve_platform_user_id(p.user_id), p.user_id)
             AND pu.deleted_at IS NULL
            LEFT JOIN public.profiles pr
              ON pr.id = p.user_id
              OR public.fn_safe_uuid(pr.user_id) = p.user_id
              OR (COALESCE(pu.email, p.email) IS NOT NULL AND LOWER(pr.email) = LOWER(COALESCE(pu.email, p.email)))
            LEFT JOIN LATERAL (
                SELECT pr2.name
                FROM public.platform_user_roles pur
                JOIN public.platform_roles pr2 ON pr2.id = pur.role_id
                WHERE pur.platform_user_id = pu.id AND pur.is_active = TRUE AND pr2.is_active = TRUE
                ORDER BY pr2.hierarchy_level ASC
                LIMIT 1
            ) r_top ON pu.id IS NOT NULL
            LEFT JOIN LATERAL (
                SELECT r.status, r.decline_reason, r.updated_at, r.user_name
                FROM public.platform_calendar_rsvps r
                WHERE r.schedule_id = p.schedule_id
                  AND p.user_id IS NOT NULL
                  AND r.user_id = ANY(public.fn_resolve_work_user_aliases(p.user_id))
                ORDER BY r.updated_at DESC NULLS LAST
                LIMIT 1
            ) r_direct ON TRUE
            WHERE p.schedule_id = p_schedule_id

            UNION ALL

            SELECT
                r.id::text AS id,
                r.schedule_id::text AS schedule_id,
                COALESCE(public.fn_resolve_platform_user_id(r.user_id), r.user_id)::text AS user_id,
                COALESCE(public.fn_safe_uuid(pr2.user_id), pu2.id, r.user_id)::text AS auth_user_id,
                NULL::text AS target_role, NULL::text AS target_class, NULL::text AS target_section,
                NULL::text AS class_id, NULL::text AS section_id, NULL::text AS target_subject_id, NULL::text AS target_subject,
                'individual'::text AS participant_type, 'required'::text AS participation_role, 'can_view'::text AS permission,
                COALESCE(NULLIF(LOWER(TRIM(r.status)), ''), 'pending') AS rsvp_status,
                r.decline_reason, r.updated_at AS rsvp_at,
                COALESCE(NULLIF(TRIM(pu2.full_name), ''), NULLIF(TRIM(pr2.full_name), ''), NULLIF(TRIM(r.user_name), ''), 'User') AS full_name,
                COALESCE(pu2.email, pr2.email) AS email,
                COALESCE(pu2.avatar_url, pr2.avatar_url) AS avatar_url,
                COALESCE(r_top2.name, 'staff') AS role,
                r.updated_at AS created_at
            FROM public.platform_calendar_rsvps r
            LEFT JOIN public.platform_users pu2 ON pu2.id = COALESCE(public.fn_resolve_platform_user_id(r.user_id), r.user_id) AND pu2.deleted_at IS NULL
            LEFT JOIN public.profiles pr2 ON pr2.id = r.user_id OR public.fn_safe_uuid(pr2.user_id) = r.user_id OR (pu2.email IS NOT NULL AND LOWER(pr2.email) = LOWER(pu2.email))
            LEFT JOIN LATERAL (
                SELECT pr_r.name
                FROM public.platform_user_roles pur
                JOIN public.platform_roles pr_r ON pr_r.id = pur.role_id
                WHERE pur.platform_user_id = pu2.id AND pur.is_active = TRUE AND pr_r.is_active = TRUE
                ORDER BY pr_r.hierarchy_level ASC LIMIT 1
            ) r_top2 ON pu2.id IS NOT NULL
            WHERE r.schedule_id = p_schedule_id
              AND NOT EXISTS (
                  SELECT 1 FROM public.platform_calendar_participants p2
                  WHERE p2.schedule_id = p_schedule_id
                    AND p2.user_id IS NOT NULL
                    AND r.user_id = ANY(public.fn_resolve_work_user_aliases(p2.user_id))
              )
        )
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', m.id, 'schedule_id', m.schedule_id, 'user_id', m.user_id, 'auth_user_id', m.auth_user_id,
            'target_role', m.target_role, 'target_class', m.target_class, 'target_section', m.target_section,
            'class_id', m.class_id, 'section_id', m.section_id, 'target_subject_id', m.target_subject_id, 'target_subject', m.target_subject,
            'participant_type', m.participant_type, 'participation_role', m.participation_role, 'permission', m.permission,
            'rsvp_status', m.rsvp_status, 'status', m.rsvp_status, 'decline_reason', m.decline_reason, 'rsvp_at', m.rsvp_at,
            'full_name', m.full_name, 'user_name', m.full_name, 'email', m.email, 'avatar_url', m.avatar_url, 'role', m.role
        ) ORDER BY CASE WHEN m.participant_type = 'role' THEN 0 ELSE 1 END, m.created_at ASC), '[]'::jsonb)
        INTO v_parts
        FROM merged m;

        RETURN COALESCE(v_parts, '[]'::jsonb);
    END;
    $body$;

    CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_list_schedules(
        p_start TIMESTAMPTZ DEFAULT NULL,
        p_end TIMESTAMPTZ DEFAULT NULL,
        p_calendar_ids UUID[] DEFAULT NULL,
        p_search TEXT DEFAULT NULL,
        p_partner_id UUID DEFAULT NULL,
        p_is_root BOOLEAN DEFAULT FALSE
    )
    RETURNS JSONB
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path TO 'public', 'pg_catalog'
    AS $body$
    DECLARE
        v_default_cal UUID;
        v_items JSONB;
    BEGIN
        SELECT id INTO v_default_cal
        FROM public.platform_calendars
        WHERE is_default = TRUE AND deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
        LIMIT 1;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', e.id,
            'institute_id', COALESCE(e.target_institute_id::text, e.partner_id::text, ''),
            'partner_id', e.partner_id::text,
            'calendar_id', COALESCE(e.calendar_id, v_default_cal),
            'title', e.title, 'description', e.description,
            'schedule_type', COALESCE(NULLIF(TRIM(e.metadata->>'schedule_type_label'), ''), INITCAP(REPLACE(COALESCE(NULLIF(TRIM(e.event_type), ''), 'operations'), '_', ' '))),
            'event_type', LOWER(COALESCE(NULLIF(TRIM(e.event_type), ''), 'operations')),
            'category', COALESCE(NULLIF(TRIM(e.category), ''), 'Operations'),
            'color', COALESCE(e.color_hex, '#10B981'), 'priority', COALESCE(e.priority, 'normal'), 'status', COALESCE(e.status, 'scheduled'),
            'start_time', e.start_at, 'end_time', e.end_at, 'start_time_utc', e.start_at, 'end_time_utc', e.end_at,
            'is_all_day', COALESCE(e.all_day, FALSE), 'timezone', COALESCE(NULLIF(TRIM(e.timezone), ''), 'Asia/Kolkata'),
            'location_name', COALESCE(e.location, 'Virtual / HQ'), 'location_address', e.location_address, 'building', e.building, 'room', e.room,
            'virtual_meeting_url', e.meeting_url,
            'virtual_meeting_provider', COALESCE(
                e.meeting_provider,
                CASE
                    WHEN COALESCE(e.meeting_url, '') ILIKE '%/meet/%' OR COALESCE(e.meeting_url, '') ILIKE '%edushamiit%' OR COALESCE(e.meeting_url, '') ILIKE '%shamiit.com/meet%' THEN 'edushamiit'
                    WHEN COALESCE(e.meeting_url, '') ILIKE '%meet.google.com%' THEN 'google_meet'
                    WHEN COALESCE(e.meeting_url, '') ILIKE '%zoom.us%' THEN 'zoom'
                    WHEN COALESCE(e.meeting_url, '') ILIKE '%teams.microsoft.com%' THEN 'teams'
                    WHEN COALESCE(e.meeting_url, '') <> '' THEN 'custom'
                    ELSE NULL
                END
            ),
            'organizer_id', e.organizer_id,
            'organizer_auth_user_id', COALESCE(public.fn_safe_uuid(pr.user_id), pu.id, e.organizer_id)::text,
            'organizer_email', COALESCE(pu.email, pr.email),
            'organizer_name', COALESCE(NULLIF(TRIM(pu.full_name), ''), NULLIF(TRIM(pr.full_name), ''), 'Partner Admin'),
            'created_by', e.organizer_id,
            'visibility', COALESCE(e.visibility, 'shared'), 'audience_type', COALESCE(e.audience_type, 'custom'),
            'target_roles', COALESCE(e.target_roles, '[]'::jsonb), 'target_classes', COALESCE(e.target_classes, '[]'::jsonb),
            'target_class_sections', COALESCE(e.target_class_sections, '[]'::jsonb), 'target_user_ids', COALESCE(e.target_user_ids, '[]'::jsonb),
            'resources', COALESCE(e.resources, '[]'::jsonb), 'reminders', COALESCE(e.reminders, '[]'::jsonb),
            'recurrence', e.recurrence, 'recurrence_exdates', COALESCE(e.recurrence_exdates, '[]'::jsonb),
            'is_recurring', COALESCE(e.is_recurring, FALSE), 'recurring_parent_id', e.recurring_parent_id,
            'original_instance_date', e.original_instance_date, 'recurrence_exception_type', COALESCE(e.recurrence_exception_type, 'none'),
            'cancellation_reason', e.cancellation_reason, 'cancelled_at', e.cancelled_at, 'metadata', COALESCE(e.metadata, '{}'::jsonb),
            'participants', public.fn_platform_compat_cal_get_participants_json(e.id),
            'rsvps', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', r.id::text, 'schedule_id', r.schedule_id::text, 'user_id', r.user_id::text,
                    'user_name', r.user_name, 'status', r.status, 'rsvp_status', r.status,
                    'decline_reason', r.decline_reason, 'updated_at', r.updated_at
                ) ORDER BY r.updated_at DESC)
                FROM public.platform_calendar_rsvps r WHERE r.schedule_id = e.id
            ), '[]'::jsonb)
        ) ORDER BY e.start_at ASC), '[]'::jsonb)
        INTO v_items
        FROM public.platform_calendar_events e
        LEFT JOIN public.platform_users pu ON pu.id = e.organizer_id AND pu.deleted_at IS NULL
        LEFT JOIN public.profiles pr ON pr.id = e.organizer_id
        WHERE e.deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND e.partner_id = p_partner_id))
          AND (
              (COALESCE(e.is_recurring, FALSE) = TRUE AND e.recurring_parent_id IS NULL AND (p_end IS NULL OR e.start_at <= p_end))
              OR ((p_start IS NULL OR e.end_at >= p_start) AND (p_end IS NULL OR e.start_at <= p_end))
          )
          AND (p_calendar_ids IS NULL OR COALESCE(e.calendar_id, v_default_cal) = ANY(p_calendar_ids))
          AND (NULLIF(TRIM(p_search), '') IS NULL OR e.title ILIKE '%' || p_search || '%' OR COALESCE(e.description,'') ILIKE '%' || p_search || '%');

        RETURN v_items;
    END;
    $body$;

    DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_summary(UUID, BOOLEAN, UUID);

    CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_summary(
        p_partner_id UUID DEFAULT NULL,
        p_is_root BOOLEAN DEFAULT FALSE,
        p_user_id UUID DEFAULT NULL
    )
    RETURNS JSONB
    LANGUAGE plpgsql
    STABLE
    SECURITY DEFINER
    SET search_path TO 'public', 'pg_catalog'
    AS $body$
    DECLARE
        v_tot INT := 0; v_today INT := 0; v_week INT := 0; v_up INT := 0;
        v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
        v_aliases UUID[] := public.fn_resolve_work_user_aliases(p_user_id);
        v_user_email TEXT;
        v_categories JSONB;
        v_assigned JSONB := '[]'::jsonb;
        v_pending JSONB := '[]'::jsonb;
        v_user_roles TEXT[] := ARRAY[]::TEXT[];
        v_monday TIMESTAMPTZ := date_trunc('week', NOW());
        v_sunday TIMESTAMPTZ := date_trunc('week', NOW()) + INTERVAL '6 days 23 hours 59 minutes 59 seconds';
    BEGIN
        IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
            RETURN jsonb_build_object(
                'today_count', 0, 'week_count', 0, 'categories', '{}'::jsonb,
                'assigned_to_me', '[]'::jsonb, 'pending_invitations', '[]'::jsonb,
                'timezone', 'Asia/Kolkata (IST)', 'total', 0, 'today', 0, 'upcoming', 0, 'conflicts', 0
            );
        END IF;

        IF v_uid IS NOT NULL THEN
            SELECT email INTO v_user_email FROM public.platform_users WHERE id = v_uid AND deleted_at IS NULL LIMIT 1;
            SELECT COALESCE(array_agg(DISTINCT LOWER(pr.name)), ARRAY[]::TEXT[])
            INTO v_user_roles
            FROM public.platform_user_roles pur
            JOIN public.platform_roles pr ON pr.id = pur.role_id
            WHERE pur.platform_user_id = v_uid AND pur.is_active = TRUE AND pr.is_active = TRUE;
        END IF;

        SELECT
            COUNT(*),
            COUNT(*) FILTER (WHERE DATE(start_at AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata')) = DATE(NOW() AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata')) AND status <> 'cancelled'),
            COUNT(*) FILTER (WHERE start_at >= v_monday AND start_at <= v_sunday AND status <> 'cancelled'),
            COUNT(*) FILTER (WHERE start_at > NOW() AND status <> 'cancelled')
        INTO v_tot, v_today, v_week, v_up
        FROM public.platform_calendar_events
        WHERE deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id);

        SELECT COALESCE(jsonb_object_agg(cat, cnt), '{}'::jsonb)
        INTO v_categories
        FROM (
            SELECT COALESCE(NULLIF(TRIM(category), ''), 'Operations') AS cat, COUNT(*) AS cnt
            FROM public.platform_calendar_events
            WHERE deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id) AND status <> 'cancelled'
            GROUP BY 1
        ) s;

        IF COALESCE(array_length(v_aliases, 1), 0) > 0 THEN
            SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
            INTO v_assigned
            FROM (
                SELECT jsonb_build_object(
                    'id', e.id::text, 'title', e.title, 'description', e.description,
                    'schedule_type', COALESCE(NULLIF(TRIM(e.metadata->>'schedule_type_label'), ''), INITCAP(REPLACE(COALESCE(e.event_type, 'Meeting'), '_', ' '))),
                    'category', COALESCE(e.category, 'Operations'), 'color', COALESCE(e.color_hex, '#10B981'),
                    'priority', COALESCE(e.priority, 'normal'), 'status', COALESCE(e.status, 'scheduled'),
                    'start_time', e.start_at, 'end_time', e.end_at, 'location_name', e.location, 'room', e.room,
                    'organizer_id', e.organizer_id::text,
                    'assigner_name', COALESCE(NULLIF(TRIM(org.full_name), ''), 'Organizer'),
                    'rsvp_status', COALESCE(rsvp_row.rsvp_status, 'pending'),
                    'target_user_ids', COALESCE(e.target_user_ids, '[]'::jsonb),
                    'participants', public.fn_platform_compat_cal_get_participants_json(e.id)
                ) AS item
                FROM public.platform_calendar_events e
                LEFT JOIN public.platform_users org ON org.id = e.organizer_id
                LEFT JOIN LATERAL (
                    SELECT COALESCE(NULLIF(LOWER(TRIM(r.status)), ''), NULLIF(LOWER(TRIM(p.rsvp_status)), ''), 'pending') AS rsvp_status
                    FROM (SELECT 1) _anchor
                    LEFT JOIN public.platform_calendar_participants p
                        ON p.schedule_id = e.id AND (p.user_id = ANY(v_aliases) OR (v_user_email IS NOT NULL AND LOWER(p.email) = LOWER(v_user_email)))
                    LEFT JOIN public.platform_calendar_rsvps r ON r.schedule_id = e.id AND r.user_id = ANY(v_aliases)
                    ORDER BY r.updated_at DESC NULLS LAST LIMIT 1
                ) rsvp_row ON TRUE
                WHERE e.deleted_at IS NULL
                  AND (p_is_root = TRUE OR e.partner_id = p_partner_id)
                  AND LOWER(COALESCE(e.status, 'scheduled')) <> 'cancelled'
                  AND (
                      e.end_at >= (date_trunc('day', NOW() AT TIME ZONE COALESCE(NULLIF(e.timezone, ''), 'Asia/Kolkata')) AT TIME ZONE COALESCE(NULLIF(e.timezone, ''), 'Asia/Kolkata'))
                      OR (e.end_at >= (NOW() - INTERVAL '30 days') AND COALESCE(rsvp_row.rsvp_status, 'pending') IN ('pending', 'awaiting', 'invited', 'tentative'))
                  )
                  AND (
                      e.visibility = 'institution_wide'
                      OR e.organizer_id = ANY(v_aliases)
                      OR EXISTS (
                          SELECT 1 FROM public.platform_calendar_participants p
                          WHERE p.schedule_id = e.id
                            AND (
                                p.user_id = ANY(v_aliases)
                                OR (v_user_email IS NOT NULL AND LOWER(p.email) = LOWER(v_user_email))
                                OR (p.user_id IS NULL AND p.target_role IS NOT NULL AND LOWER(p.target_role) = ANY(v_user_roles))
                            )
                      )
                      OR EXISTS (
                          SELECT 1 FROM jsonb_array_elements_text(COALESCE(e.target_user_ids, '[]'::jsonb)) t_uid
                          WHERE public.fn_safe_uuid(t_uid) = ANY(v_aliases)
                      )
                  )
                ORDER BY CASE WHEN e.end_at >= NOW() THEN 0 ELSE 1 END ASC, e.start_at ASC
                LIMIT 25
            ) sub;

            SELECT COALESCE(jsonb_agg(elem), '[]'::jsonb) INTO v_pending
            FROM jsonb_array_elements(v_assigned) elem
            WHERE COALESCE(elem->>'rsvp_status', 'pending') IN ('pending', 'awaiting', 'invited');
        END IF;

        RETURN jsonb_build_object(
            'today_count', v_today, 'week_count', v_week, 'categories', v_categories,
            'assigned_to_me', v_assigned, 'pending_invitations', v_pending,
            'timezone', 'Asia/Kolkata (IST)', 'total', v_tot, 'today', v_today, 'upcoming', v_up, 'conflicts', 0
        );
    END;
    $body$;

    -- Partner Platform Work SPs
    CREATE OR REPLACE FUNCTION public.fn_platform_build_work_children(
        p_parent_id UUID,
        p_board_id UUID DEFAULT NULL,
        p_partner_id UUID DEFAULT NULL,
        p_is_root BOOLEAN DEFAULT FALSE,
        p_depth INT DEFAULT 0,
        p_visited UUID[] DEFAULT '{}'::UUID[]
    )
    RETURNS JSONB
    LANGUAGE plpgsql
    STABLE
    AS $body$
    DECLARE
        v_children JSONB := '[]'::jsonb;
    BEGIN
        IF p_parent_id IS NULL OR p_depth >= 12 OR p_parent_id = ANY(p_visited) THEN
            RETURN '[]'::jsonb;
        END IF;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', c.id, 'item_number', c.item_code, 'item_code', c.item_code, 'title', c.title,
            'description', COALESCE(c.description, ''), 'work_type', UPPER(COALESCE(c.item_type, 'TASK')),
            'priority', UPPER(COALESCE(c.priority, 'MEDIUM')),
            'status', CASE UPPER(REPLACE(TRIM(COALESCE(c.status, 'TODO')), ' ', '_'))
                WHEN 'TODO' THEN 'NEW' WHEN 'BACKLOG' THEN 'NEW' WHEN 'OPEN' THEN 'NEW' WHEN 'PLANNED' THEN 'NEW'
                WHEN 'IN_PROGRESS' THEN 'ACTIVE' WHEN 'WORKING' THEN 'ACTIVE' WHEN 'DOING' THEN 'ACTIVE'
                WHEN 'IN_REVIEW' THEN 'RESOLVED' WHEN 'REVIEW' THEN 'RESOLVED'
                WHEN 'DONE' THEN 'COMPLETED' WHEN 'CLOSED' THEN 'COMPLETED' ELSE UPPER(COALESCE(c.status, 'NEW'))
            END,
            'category', COALESCE(c.category, 'Infrastructure'), 'progress_percentage', COALESCE(c.progress_percentage, 0),
            'rank', COALESCE(c.rank, 1000.0), 'estimated_hours', COALESCE(c.estimated_hours, 0),
            'remaining_hours', COALESCE(c.remaining_hours, 0), 'actual_hours', COALESCE(c.actual_hours, 0),
            'story_points', COALESCE(c.story_points, 2), 'board_id', c.board_id, 'sprint_id', c.sprint_id,
            'team_id', c.team_id, 'team_name', t.name, 'parent_id', c.parent_id, 'parent_code', pw.item_code, 'parent_title', pw.title,
            'reporter_id', c.reporter_id, 'start_date', c.start_date, 'due_date', c.due_date,
            'is_overdue', public.fn_is_work_item_overdue(c.due_date, c.status),
            'labels', COALESCE(to_jsonb(c.tags), '[]'::jsonb),
            'assignees', public.fn_resolve_platform_work_assignees_json(c.assignee_ids, c.assignee_id, p_partner_id, p_is_root),
            'children', public.fn_platform_build_work_children(c.id, p_board_id, p_partner_id, p_is_root, p_depth + 1, p_visited || p_parent_id)
        ) ORDER BY c.rank ASC, c.item_code ASC), '[]'::jsonb)
        INTO v_children
        FROM public.platform_work_items c
        LEFT JOIN public.platform_work_teams t ON t.id = c.team_id
        LEFT JOIN public.platform_work_items pw ON pw.id = c.parent_id AND pw.deleted_at IS NULL
        WHERE c.deleted_at IS NULL
          AND c.parent_id = p_parent_id
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND c.partner_id = p_partner_id))
          AND NOT (c.id = ANY(p_visited || p_parent_id))
          AND (p_board_id IS NULL OR c.board_id = p_board_id);

        RETURN v_children;
    END;
    $body$;

    CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_items(
        p_board_id uuid DEFAULT NULL::uuid,
        p_sprint_id uuid DEFAULT NULL::uuid,
        p_search text DEFAULT NULL::text,
        p_status text DEFAULT NULL::text,
        p_work_type text DEFAULT NULL::text,
        p_priority text DEFAULT NULL::text,
        p_limit integer DEFAULT 100,
        p_offset integer DEFAULT 0,
        p_partner_id uuid DEFAULT NULL::uuid,
        p_is_root boolean DEFAULT false
    )
    RETURNS jsonb
    LANGUAGE plpgsql
    AS $body$
    DECLARE
        v_items JSONB;
        v_total INT := 0; v_new INT := 0; v_act INT := 0; v_rev INT := 0; v_done INT := 0; v_ovd INT := 0;
    BEGIN
        SELECT
            COUNT(*),
            COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'BACKLOG', 'TODO', 'OPEN', 'PLANNED')),
            COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING', 'DOING')),
            COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('REVIEW', 'IN_REVIEW', 'RESOLVED', 'TESTING', 'QA', 'CODE_REVIEW')),
            COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('DONE', 'COMPLETED', 'CLOSED')),
            COUNT(*) FILTER (WHERE public.fn_is_work_item_overdue(w.due_date, w.status))
        INTO v_total, v_new, v_act, v_rev, v_done, v_ovd
        FROM public.platform_work_items w
        WHERE w.deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
          AND (NULLIF(TRIM(p_search), '') IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%' OR EXISTS (SELECT 1 FROM unnest(w.tags) tg WHERE tg ILIKE '%' || p_search || '%'))
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status)
               OR (UPPER(p_status) = 'NEW' AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'BACKLOG', 'TODO', 'OPEN', 'PLANNED'))
               OR (UPPER(p_status) IN ('ACTIVE', 'IN_PROGRESS') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING', 'DOING'))
               OR (UPPER(p_status) IN ('RESOLVED', 'IN_REVIEW', 'REVIEW') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('REVIEW', 'IN_REVIEW', 'RESOLVED', 'TESTING', 'QA', 'CODE_REVIEW'))
               OR (UPPER(p_status) IN ('COMPLETED', 'DONE', 'CLOSED') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('DONE', 'COMPLETED', 'CLOSED')))
          AND (NULLIF(TRIM(p_work_type), '') IS NULL OR LOWER(p_work_type) = 'all' OR LOWER(w.item_type) = LOWER(p_work_type))
          AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority));

        SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb)
        INTO v_items
        FROM (
            SELECT jsonb_build_object(
                'id', w.id, 'item_number', w.item_code, 'item_code', w.item_code, 'title', w.title,
                'description', COALESCE(w.description, ''), 'work_type', UPPER(COALESCE(w.item_type, 'TASK')),
                'priority', UPPER(COALESCE(w.priority, 'MEDIUM')),
                'status', CASE UPPER(REPLACE(TRIM(COALESCE(w.status, 'TODO')), ' ', '_'))
                    WHEN 'TODO' THEN 'NEW' WHEN 'BACKLOG' THEN 'NEW' WHEN 'OPEN' THEN 'NEW' WHEN 'PLANNED' THEN 'NEW'
                    WHEN 'IN_PROGRESS' THEN 'ACTIVE' WHEN 'WORKING' THEN 'ACTIVE' WHEN 'DOING' THEN 'ACTIVE'
                    WHEN 'IN_REVIEW' THEN 'RESOLVED' WHEN 'REVIEW' THEN 'RESOLVED'
                    WHEN 'DONE' THEN 'COMPLETED' WHEN 'CLOSED' THEN 'COMPLETED' ELSE UPPER(COALESCE(w.status, 'NEW'))
                END,
                'category', COALESCE(w.category, 'Infrastructure'), 'progress_percentage', COALESCE(w.progress_percentage, 0),
                'rank', COALESCE(w.rank, 1000.0), 'estimated_hours', COALESCE(w.estimated_hours, 0),
                'remaining_hours', COALESCE(w.remaining_hours, 0), 'actual_hours', COALESCE(w.actual_hours, 0),
                'story_points', COALESCE(w.story_points, 2), 'severity', COALESCE(w.severity, 'Medium'),
                'board_id', w.board_id, 'board_name', COALESCE(b.name, 'Partner Operations & Delivery'),
                'sprint_id', w.sprint_id, 'team_id', w.team_id, 'team_name', t.name,
                'parent_id', w.parent_id, 'parent_code', pw.item_code, 'parent_title', pw.title,
                'reporter_id', w.reporter_id, 'start_date', w.start_date, 'due_date', w.due_date,
                'is_overdue', public.fn_is_work_item_overdue(w.due_date, w.status),
                'reporter_name', COALESCE(ur.full_name, 'Platform Owner'),
                'assignees', public.fn_resolve_platform_work_assignees_json(w.assignee_ids, w.assignee_id, p_partner_id, p_is_root),
                'children', CASE
                    WHEN EXISTS (SELECT 1 FROM public.platform_work_items ch0 WHERE ch0.parent_id = w.id AND ch0.deleted_at IS NULL AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND ch0.partner_id = p_partner_id)))
                        THEN public.fn_platform_build_work_children(w.id, p_board_id, p_partner_id, p_is_root, 0, '{}'::UUID[])
                    ELSE '[]'::jsonb
                END,
                'comment_count', (SELECT COUNT(*) FROM public.platform_work_comments cm WHERE cm.work_item_id = w.id),
                'comments_count', (SELECT COUNT(*) FROM public.platform_work_comments cm WHERE cm.work_item_id = w.id),
                'checklist_total', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id),
                'checklist_completed', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id AND ch.is_completed),
                'labels', COALESCE(to_jsonb(w.tags), '[]'::jsonb), 'xp_reward', COALESCE(w.xp_reward, 0),
                'created_at', w.created_at, 'updated_at', w.updated_at
            ) AS row_obj
            FROM public.platform_work_items w
            LEFT JOIN public.platform_work_boards b ON b.id = w.board_id
            LEFT JOIN public.platform_work_teams t ON t.id = w.team_id
            LEFT JOIN public.platform_work_items pw ON pw.id = w.parent_id AND pw.deleted_at IS NULL
            LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
            WHERE w.deleted_at IS NULL
              AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
              AND (p_board_id IS NULL OR w.board_id = p_board_id)
              AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
              AND (NULLIF(TRIM(p_search), '') IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%' OR EXISTS (SELECT 1 FROM unnest(w.tags) tg WHERE tg ILIKE '%' || p_search || '%'))
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status)
                   OR (UPPER(p_status) = 'NEW' AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'BACKLOG', 'TODO', 'OPEN', 'PLANNED'))
                   OR (UPPER(p_status) IN ('ACTIVE', 'IN_PROGRESS') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING', 'DOING'))
                   OR (UPPER(p_status) IN ('RESOLVED', 'IN_REVIEW', 'REVIEW') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('REVIEW', 'IN_REVIEW', 'RESOLVED', 'TESTING', 'QA', 'CODE_REVIEW'))
                   OR (UPPER(p_status) IN ('COMPLETED', 'DONE', 'CLOSED') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('DONE', 'COMPLETED', 'CLOSED')))
              AND (NULLIF(TRIM(p_work_type), '') IS NULL OR LOWER(p_work_type) = 'all' OR LOWER(w.item_type) = LOWER(p_work_type))
              AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
            ORDER BY w.rank ASC, w.updated_at DESC
            LIMIT GREATEST(COALESCE(p_limit, 100), 1) OFFSET GREATEST(COALESCE(p_offset, 0), 0)
        ) sub;

        RETURN jsonb_build_object(
            'success', TRUE, 'items', v_items, 'total', v_total,
            'kpis', jsonb_build_object(
                'total', v_total, 'new', v_new, 'new_count', v_new, 'active', v_act, 'active_count', v_act,
                'resolved', v_rev, 'resolved_count', v_rev, 'completed', v_done, 'completed_count', v_done,
                'overdue', v_ovd, 'overdue_count', v_ovd, 'open', v_new + v_act + v_rev
            )
        );
    END;
    $body$;

    CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_overview(
        p_user_id uuid,
        p_board_id uuid DEFAULT NULL::uuid,
        p_sprint_id uuid DEFAULT NULL::uuid,
        p_partner_id uuid DEFAULT NULL::uuid,
        p_is_root boolean DEFAULT false
    )
    RETURNS jsonb
    LANGUAGE plpgsql
    AS $body$
    DECLARE
        v_aliases UUID[] := public.fn_resolve_work_user_aliases(p_user_id);
        v_tot INT := 0; v_new INT := 0; v_act INT := 0; v_rev INT := 0; v_done INT := 0; v_ovd INT := 0;
        v_mine INT := 0; v_created INT := 0; v_my_ovd INT := 0; v_my_week INT := 0;
        v_by_type JSONB; v_by_cat JSONB; v_recent JSONB;
    BEGIN
        SELECT
            COUNT(*),
            COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('NEW', 'BACKLOG', 'TODO', 'OPEN', 'PLANNED')),
            COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING', 'DOING')),
            COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('REVIEW', 'IN_REVIEW', 'RESOLVED', 'TESTING', 'QA', 'CODE_REVIEW')),
            COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('DONE', 'COMPLETED', 'CLOSED')),
            COUNT(*) FILTER (WHERE public.fn_is_work_item_overdue(due_date, status)),
            COUNT(*) FILTER (WHERE assignee_id = ANY(v_aliases) OR COALESCE(assignee_ids, ARRAY[]::UUID[]) && v_aliases),
            COUNT(*) FILTER (WHERE reporter_id = ANY(v_aliases)),
            COUNT(*) FILTER (WHERE (assignee_id = ANY(v_aliases) OR COALESCE(assignee_ids, ARRAY[]::UUID[]) && v_aliases OR reporter_id = ANY(v_aliases))
                               AND public.fn_is_work_item_overdue(due_date, status)),
            COUNT(*) FILTER (WHERE (assignee_id = ANY(v_aliases) OR COALESCE(assignee_ids, ARRAY[]::UUID[]) && v_aliases OR reporter_id = ANY(v_aliases))
                               AND public.fn_is_work_item_due_this_week(due_date, status))
        INTO v_tot, v_new, v_act, v_rev, v_done, v_ovd, v_mine, v_created, v_my_ovd, v_my_week
        FROM public.platform_work_items
        WHERE deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
          AND (p_board_id IS NULL OR board_id = p_board_id)
          AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id);

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'type', INITCAP(s.item_type), 'name', UPPER(s.item_type), 'count', s.cnt,
            'percentage', CASE WHEN v_tot > 0 THEN ROUND((s.cnt::numeric / v_tot::numeric) * 100) ELSE 0 END,
            'color', CASE LOWER(s.item_type) WHEN 'task' THEN '#3B82F6' WHEN 'story' THEN '#38BDF8' WHEN 'bug' THEN '#EF4444' WHEN 'epic' THEN '#8B5CF6' ELSE '#94A3B8' END
        ) ORDER BY s.cnt DESC), '[]'::jsonb)
        INTO v_by_type
        FROM (
            SELECT LOWER(COALESCE(NULLIF(TRIM(item_type), ''), 'task')) AS item_type, COUNT(*) AS cnt
            FROM public.platform_work_items
            WHERE deleted_at IS NULL AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id)) AND (p_board_id IS NULL OR board_id = p_board_id) AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id)
            GROUP BY LOWER(COALESCE(NULLIF(TRIM(item_type), ''), 'task'))
        ) s;

        SELECT COALESCE(jsonb_agg(jsonb_build_object('category', c.category_name, 'name', c.category_name, 'count', c.cnt) ORDER BY c.cnt DESC), '[]'::jsonb)
        INTO v_by_cat
        FROM (
            SELECT COALESCE(NULLIF(TRIM(category), ''), 'Infrastructure') AS category_name, COUNT(*) AS cnt
            FROM public.platform_work_items
            WHERE deleted_at IS NULL AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id)) AND (p_board_id IS NULL OR board_id = p_board_id) AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id)
            GROUP BY COALESCE(NULLIF(TRIM(category), ''), 'Infrastructure')
        ) c;

        SELECT COALESCE(jsonb_agg(act_obj), '[]'::jsonb)
        INTO v_recent
        FROM (
            SELECT jsonb_build_object(
                'actor_name', sub.actor_name, 'action', sub.action_text,
                'time_ago', CASE
                    WHEN EXTRACT(EPOCH FROM (NOW() - sub.ts)) < 60 THEN 'just now'
                    WHEN EXTRACT(EPOCH FROM (NOW() - sub.ts)) < 3600 THEN FLOOR(EXTRACT(EPOCH FROM (NOW() - sub.ts)) / 60)::INT || ' min ago'
                    WHEN EXTRACT(EPOCH FROM (NOW() - sub.ts)) < 86400 THEN FLOOR(EXTRACT(EPOCH FROM (NOW() - sub.ts)) / 3600)::INT || ' hr ago'
                    ELSE FLOOR(EXTRACT(EPOCH FROM (NOW() - sub.ts)) / 86400)::INT || 'd ago'
                END,
                'avatar', COALESCE(sub.avatar_url, ''), 'created_at', sub.ts
            ) AS act_obj
            FROM (
                SELECT COALESCE(pu.full_name, 'Platform Staff') AS actor_name, 'commented on ' || w.item_code || ': "' || LEFT(c.comment, 70) || '"' AS action_text,
                       c.created_at AS ts, COALESCE(pu.avatar_url, '') AS avatar_url
                FROM public.platform_work_comments c
                JOIN public.platform_work_items w ON w.id = c.work_item_id AND w.deleted_at IS NULL
                LEFT JOIN public.platform_users pu ON pu.id = c.author_id
                WHERE (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id)) AND (p_board_id IS NULL OR w.board_id = p_board_id) AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
                UNION ALL
                SELECT COALESCE(pu.full_name, 'System') AS actor_name,
                       CASE WHEN w.updated_at > w.created_at + INTERVAL '5 seconds' THEN 'updated ' || w.item_code || ' (' || UPPER(REPLACE(w.status, '_', ' ')) || ')' ELSE 'created ' || w.item_code || ' - ' || LEFT(w.title, 65) END AS action_text,
                       w.updated_at AS ts, COALESCE(pu.avatar_url, '') AS avatar_url
                FROM public.platform_work_items w
                LEFT JOIN public.platform_users pu ON pu.id = COALESCE(w.assignee_id, w.reporter_id)
                WHERE w.deleted_at IS NULL AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id)) AND (p_board_id IS NULL OR w.board_id = p_board_id) AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
            ) sub
            ORDER BY sub.ts DESC LIMIT 8
        ) ordered_acts;

        RETURN jsonb_build_object(
            'kpis', jsonb_build_object(
                'total', v_tot, 'new', v_new, 'new_count', v_new, 'active', v_act, 'active_count', v_act,
                'resolved', v_rev, 'resolved_count', v_rev, 'completed', v_done, 'completed_count', v_done,
                'overdue', v_ovd, 'overdue_count', v_ovd
            ),
            'overall_progress', jsonb_build_object('total', v_tot, 'completed', v_done, 'percentage', CASE WHEN v_tot > 0 THEN ROUND((v_done::numeric / v_tot::numeric) * 100) ELSE 0 END),
            'my_work_summary', jsonb_build_object('assigned_to_me', v_mine, 'created_by_me', v_created, 'overdue', v_my_ovd, 'due_this_week', v_my_week),
            'work_by_type', v_by_type, 'work_by_category', v_by_cat, 'recent_activity', v_recent
        );
    END;
    $body$;

    CREATE OR REPLACE FUNCTION public.sp_get_work_management_overview(
        p_institute_id uuid,
        p_board_id uuid DEFAULT NULL::uuid,
        p_sprint_id uuid DEFAULT NULL::uuid,
        p_user_id uuid DEFAULT NULL::uuid
    ) RETURNS jsonb
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
    AS $body$
    DECLARE
        v_is_restricted BOOLEAN := public.fn_is_work_restricted_user(p_institute_id, p_user_id);
        v_aliases UUID[] := public.fn_resolve_work_user_aliases(p_user_id);
        v_total INT := 0; v_new INT := 0; v_active INT := 0; v_resolved INT := 0; v_completed INT := 0; v_overdue INT := 0;
        v_assigned_to_me INT := 0; v_created_by_me INT := 0; v_my_overdue INT := 0; v_my_due_this_week INT := 0;
        v_by_type JSONB; v_by_category JSONB; v_recent_activity JSONB;
    BEGIN
        SELECT
            COUNT(*),
            COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('NEW', 'OPEN', 'PLANNED', 'NOT_STARTED', 'TODO', 'BACKLOG')),
            COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'DOING', 'WORKING')),
            COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('RESOLVED', 'REVIEW', 'IN_REVIEW', 'TESTING', 'QA', 'CODE_REVIEW')),
            COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('COMPLETED', 'DONE', 'CLOSED')),
            COUNT(*) FILTER (WHERE public.fn_is_work_item_overdue(due_date, status))
        INTO v_total, v_new, v_active, v_resolved, v_completed, v_overdue
        FROM public.work_items
        WHERE institute_id = p_institute_id AND is_archived = FALSE AND deleted_at IS NULL
          AND (v_is_restricted OR UPPER(COALESCE(work_type, 'TASK')) <> 'EPIC')
          AND (p_board_id IS NULL OR board_id = p_board_id) AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id)
          AND (NOT v_is_restricted OR id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc));

        IF COALESCE(array_length(v_aliases, 1), 0) > 0 THEN
            SELECT
                COUNT(DISTINCT w.id) FILTER (WHERE a.user_id IS NOT NULL),
                COUNT(DISTINCT w.id) FILTER (WHERE w.reporter_id = ANY(v_aliases) OR w.created_by = ANY(v_aliases)),
                COUNT(DISTINCT w.id) FILTER (WHERE (a.user_id IS NOT NULL OR w.reporter_id = ANY(v_aliases) OR w.created_by = ANY(v_aliases)) AND public.fn_is_work_item_overdue(w.due_date, w.status)),
                COUNT(DISTINCT w.id) FILTER (WHERE (a.user_id IS NOT NULL OR w.reporter_id = ANY(v_aliases) OR w.created_by = ANY(v_aliases)) AND public.fn_is_work_item_due_this_week(w.due_date, w.status))
            INTO v_assigned_to_me, v_created_by_me, v_my_overdue, v_my_due_this_week
            FROM public.work_items w
            LEFT JOIN public.work_item_assignees a ON a.work_item_id = w.id AND a.user_id = ANY(v_aliases)
            WHERE w.institute_id = p_institute_id AND w.is_archived = FALSE AND w.deleted_at IS NULL
              AND (v_is_restricted OR UPPER(COALESCE(w.work_type, 'TASK')) <> 'EPIC')
              AND (p_board_id IS NULL OR w.board_id = p_board_id) AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
              AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc));
        END IF;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'type', INITCAP(sub.wt), 'name', UPPER(sub.wt), 'count', sub.cnt,
            'percentage', CASE WHEN v_total > 0 THEN ROUND((sub.cnt::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END,
            'color', CASE UPPER(sub.wt) WHEN 'HOMEWORK' THEN '#10B981' WHEN 'ASSIGNMENT' THEN '#06B6D4' WHEN 'STORY' THEN '#8B5CF6' WHEN 'BUG' THEN '#EF4444' WHEN 'EPIC' THEN '#EC4899' WHEN 'TASK' THEN '#3B82F6' ELSE '#6B7280' END
        ) ORDER BY sub.cnt DESC), '[]'::jsonb)
        INTO v_by_type
        FROM (
            SELECT COALESCE(NULLIF(TRIM(w.work_type), ''), 'TASK') AS wt, COUNT(*) AS cnt
            FROM public.work_items w
            WHERE w.institute_id = p_institute_id AND w.is_archived = FALSE AND w.deleted_at IS NULL
              AND (p_board_id IS NULL OR w.board_id = p_board_id) AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
              AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))
            GROUP BY COALESCE(NULLIF(TRIM(w.work_type), ''), 'TASK')
        ) sub;

        SELECT COALESCE(jsonb_agg(jsonb_build_object('category', sub.cat, 'name', sub.cat, 'count', sub.cnt) ORDER BY sub.cnt DESC), '[]'::jsonb)
        INTO v_by_category
        FROM (
            SELECT COALESCE(NULLIF(TRIM(w.category), ''), 'General') AS cat, COUNT(*) AS cnt
            FROM public.work_items w
            WHERE w.institute_id = p_institute_id AND w.is_archived = FALSE AND w.deleted_at IS NULL
              AND (p_board_id IS NULL OR w.board_id = p_board_id) AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
              AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))
            GROUP BY COALESCE(NULLIF(TRIM(w.category), ''), 'General')
        ) sub;

        SELECT COALESCE(jsonb_agg(sub.act), '[]'::jsonb)
        INTO v_recent_activity
        FROM (
            SELECT jsonb_build_object(
                'actor_name', COALESCE(pr.full_name, 'System'),
                'action', COALESCE(l.message, COALESCE(l.action_type, 'updated') || ' on ' || COALESCE(w.item_number, 'item')),
                'time_ago', CASE
                    WHEN EXTRACT(EPOCH FROM (NOW() - l.created_at)) < 60 THEN 'just now'
                    WHEN EXTRACT(EPOCH FROM (NOW() - l.created_at)) < 3600 THEN FLOOR(EXTRACT(EPOCH FROM (NOW() - l.created_at)) / 60)::INT || ' min ago'
                    WHEN EXTRACT(EPOCH FROM (NOW() - l.created_at)) < 86400 THEN FLOOR(EXTRACT(EPOCH FROM (NOW() - l.created_at)) / 3600)::INT || ' hr ago'
                    ELSE FLOOR(EXTRACT(EPOCH FROM (NOW() - l.created_at)) / 86400)::INT || 'd ago'
                END,
                'avatar', COALESCE(pr.avatar_url, '')
            ) AS act
            FROM public.work_item_activity_logs l
            JOIN public.work_items w ON w.id = l.work_item_id AND w.deleted_at IS NULL
            LEFT JOIN public.profiles pr ON pr.id = l.actor_id
            WHERE w.institute_id = p_institute_id AND (p_board_id IS NULL OR w.board_id = p_board_id) AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
              AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))
            ORDER BY l.created_at DESC LIMIT 10
        ) sub;

        RETURN jsonb_build_object(
            'board_id', p_board_id,
            'kpis', jsonb_build_object(
                'total', v_total, 'new', v_new, 'new_count', v_new, 'active', v_active, 'active_count', v_active,
                'resolved', v_resolved, 'resolved_count', v_resolved, 'completed', v_completed, 'completed_count', v_completed,
                'overdue', v_overdue, 'overdue_count', v_overdue
            ),
            'my_work_summary', jsonb_build_object(
                'assigned_to_me', v_assigned_to_me, 'created_by_me', v_created_by_me,
                'overdue', v_my_overdue, 'due_this_week', v_my_due_this_week
            ),
            'overall_progress', jsonb_build_object(
                'total', v_total, 'completed', v_completed,
                'percentage', CASE WHEN v_total > 0 THEN ROUND((v_completed::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END,
                'new', jsonb_build_object('count', v_new, 'percentage', CASE WHEN v_total > 0 THEN ROUND((v_new::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END),
                'active', jsonb_build_object('count', v_active, 'percentage', CASE WHEN v_total > 0 THEN ROUND((v_active::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END),
                'resolved', jsonb_build_object('count', v_resolved, 'percentage', CASE WHEN v_total > 0 THEN ROUND((v_resolved::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END),
                'completed_breakdown', jsonb_build_object('count', v_completed, 'percentage', CASE WHEN v_total > 0 THEN ROUND((v_completed::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END)
            ),
            'work_by_type', v_by_type, 'work_by_category', v_by_category, 'recent_activity', v_recent_activity
        );
    END;
    $body$;

    GRANT EXECUTE ON FUNCTION public.fn_resolve_work_user_aliases(UUID) TO PUBLIC;
    GRANT EXECUTE ON FUNCTION public.fn_resolve_platform_work_assignees_json(UUID[], UUID, UUID, BOOLEAN) TO PUBLIC;
    GRANT EXECUTE ON FUNCTION public.fn_platform_compat_cal_get_participants_json(UUID) TO service_role;
    GRANT EXECUTE ON FUNCTION public.fn_platform_compat_cal_list_schedules(TIMESTAMPTZ, TIMESTAMPTZ, UUID[], TEXT, UUID, BOOLEAN) TO service_role;
    GRANT EXECUTE ON FUNCTION public.fn_platform_compat_cal_summary(UUID, BOOLEAN, UUID) TO service_role;
    GRANT EXECUTE ON FUNCTION public.fn_platform_build_work_children(UUID, UUID, UUID, BOOLEAN, INT, UUID[]) TO service_role;
    GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_items(UUID, UUID, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER, UUID, BOOLEAN) TO service_role;
    GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_overview(UUID, UUID, UUID, UUID, BOOLEAN) TO service_role;

    CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_backlog(
        p_board_id uuid DEFAULT NULL::uuid,
        p_epic_id uuid DEFAULT NULL::uuid,
        p_search text DEFAULT NULL::text,
        p_type text DEFAULT NULL::text,
        p_page integer DEFAULT 1,
        p_page_size integer DEFAULT 500,
        p_partner_id uuid DEFAULT NULL::uuid,
        p_is_root boolean DEFAULT false
    )
    RETURNS jsonb
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $body$
    DECLARE
        v_epics JSONB := '[]'::jsonb;
        v_stories JSONB := '[]'::jsonb;
        v_kpis JSONB;
        v_selected_epic JSONB := NULL;
        v_clean_type TEXT := UPPER(TRIM(COALESCE(p_type, '')));
        v_eff_type TEXT := CASE WHEN v_clean_type IN ('', 'ALL') THEN NULL ELSE LOWER(v_clean_type) END;
        v_epic_total INT := 0;
    BEGIN
        SELECT jsonb_build_object(
            'total_backlog', COUNT(*), 'total_items', COUNT(*),
            'epics', COUNT(*) FILTER (WHERE LOWER(item_type) = 'epic'),
            'total_epics', COUNT(*) FILTER (WHERE LOWER(item_type) = 'epic'),
            'stories', COUNT(*) FILTER (WHERE LOWER(item_type) = 'story'),
            'tasks', COUNT(*) FILTER (WHERE LOWER(item_type) = 'task'),
            'bugs', COUNT(*) FILTER (WHERE LOWER(item_type) = 'bug')
        ) INTO v_kpis
        FROM public.platform_work_items w
        WHERE w.deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
          AND (p_board_id IS NULL OR w.board_id = p_board_id);

        SELECT COALESCE(jsonb_agg(epic_obj ORDER BY epic_rank ASC, epic_code ASC), '[]'::jsonb)
        INTO v_epics
        FROM (
            SELECT e.rank AS epic_rank, e.item_code AS epic_code,
                jsonb_build_object(
                    'id', e.id, 'item_number', e.item_code, 'item_code', e.item_code, 'title', e.title,
                    'description', COALESCE(e.description, ''), 'category', COALESCE(e.category, 'Infrastructure'),
                    'priority', UPPER(COALESCE(e.priority, 'MEDIUM')),
                    'status', CASE UPPER(REPLACE(TRIM(COALESCE(e.status, 'TODO')), ' ', '_'))
                        WHEN 'TODO' THEN 'NEW' WHEN 'BACKLOG' THEN 'NEW' WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                        WHEN 'IN_REVIEW' THEN 'RESOLVED' WHEN 'REVIEW' THEN 'RESOLVED'
                        WHEN 'DONE' THEN 'COMPLETED' WHEN 'CLOSED' THEN 'COMPLETED' ELSE UPPER(COALESCE(e.status, 'NEW'))
                    END,
                    'rank', COALESCE(e.rank, 100.0), 'estimated_hours', COALESCE(e.estimated_hours, 0),
                    'story_points', COALESCE(e.story_points, 0), 'start_date', e.start_date, 'due_date', e.due_date, 'parent_id', e.parent_id,
                    'assignees', public.fn_resolve_platform_work_assignees_json(e.assignee_ids, e.assignee_id, p_partner_id, p_is_root),
                    'items_count', (
                        WITH RECURSIVE tree AS (
                            SELECT d.id, ARRAY[e.id, d.id] AS path, 1 AS depth FROM public.platform_work_items d
                            WHERE d.parent_id = e.id AND d.deleted_at IS NULL AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND d.partner_id = p_partner_id)) AND (p_board_id IS NULL OR d.board_id = p_board_id)
                            UNION ALL
                            SELECT c.id, t.path || c.id, t.depth + 1 FROM public.platform_work_items c JOIN tree t ON c.parent_id = t.id
                            WHERE c.deleted_at IS NULL AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND c.partner_id = p_partner_id)) AND t.depth < 12 AND NOT (c.id = ANY(t.path)) AND (p_board_id IS NULL OR c.board_id = p_board_id)
                        ) SELECT COUNT(DISTINCT id)::INT FROM tree
                    )
                ) AS epic_obj
            FROM public.platform_work_items e
            WHERE e.deleted_at IS NULL AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND e.partner_id = p_partner_id))
              AND LOWER(e.item_type) = 'epic' AND (p_board_id IS NULL OR e.board_id = p_board_id)
        ) sub;

        IF p_epic_id IS NOT NULL THEN
            SELECT elem INTO v_selected_epic FROM jsonb_array_elements(v_epics) elem WHERE elem->>'id' = p_epic_id::text LIMIT 1;
            v_epic_total := COALESCE((v_selected_epic->>'items_count')::INT, 0);
        END IF;

        SELECT COALESCE(jsonb_agg(item_obj), '[]'::jsonb)
        INTO v_stories
        FROM (
            SELECT jsonb_build_object(
                'id', w.id, 'item_number', w.item_code, 'item_code', w.item_code, 'title', w.title, 'description', COALESCE(w.description, ''),
                'work_type', UPPER(COALESCE(w.item_type, 'TASK')), 'priority', UPPER(COALESCE(w.priority, 'MEDIUM')),
                'status', CASE UPPER(REPLACE(TRIM(COALESCE(w.status, 'TODO')), ' ', '_'))
                    WHEN 'TODO' THEN 'NEW' WHEN 'BACKLOG' THEN 'NEW' WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                    WHEN 'IN_REVIEW' THEN 'RESOLVED' WHEN 'REVIEW' THEN 'RESOLVED'
                    WHEN 'DONE' THEN 'COMPLETED' WHEN 'CLOSED' THEN 'COMPLETED' ELSE UPPER(COALESCE(w.status, 'NEW'))
                END,
                'category', COALESCE(w.category, 'Infrastructure'), 'progress_percentage', COALESCE(w.progress_percentage, 0),
                'rank', COALESCE(w.rank, 1000.0), 'estimated_hours', COALESCE(w.estimated_hours, 0),
                'remaining_hours', COALESCE(w.remaining_hours, 0), 'actual_hours', COALESCE(w.actual_hours, 0), 'story_points', COALESCE(w.story_points, 2),
                'board_id', w.board_id, 'board_name', COALESCE(b.name, 'Partner Operations & Delivery'),
                'sprint_id', w.sprint_id, 'team_id', w.team_id, 'team_name', t.name,
                'parent_id', w.parent_id, 'parent_code', pw.item_code, 'parent_title', pw.title,
                'reporter_id', w.reporter_id, 'reporter_name', COALESCE(ur.full_name, 'Platform Owner'),
                'start_date', w.start_date, 'due_date', w.due_date, 'is_overdue', public.fn_is_work_item_overdue(w.due_date, w.status),
                'labels', COALESCE(to_jsonb(w.tags), '[]'::jsonb),
                'assignees', public.fn_resolve_platform_work_assignees_json(w.assignee_ids, w.assignee_id, p_partner_id, p_is_root),
                'children', public.fn_platform_build_work_children(w.id, p_board_id, p_partner_id, p_is_root, 0, '{}'::UUID[]),
                'created_at', w.created_at, 'updated_at', w.updated_at
            ) AS item_obj
            FROM public.platform_work_items w
            LEFT JOIN public.platform_work_boards b ON b.id = w.board_id
            LEFT JOIN public.platform_work_teams t ON t.id = w.team_id
            LEFT JOIN public.platform_work_items pw ON pw.id = w.parent_id AND pw.deleted_at IS NULL
            LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
            WHERE w.deleted_at IS NULL
              AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
              AND (p_board_id IS NULL OR w.board_id = p_board_id)
              AND ((p_epic_id IS NOT NULL AND w.parent_id = p_epic_id) OR (p_epic_id IS NULL AND LOWER(w.item_type) <> 'epic' AND (w.parent_id IS NULL OR pw.id IS NULL OR LOWER(pw.item_type) = 'epic')))
              AND (v_eff_type IS NULL OR LOWER(w.item_type) = v_eff_type OR EXISTS (
                  WITH RECURSIVE sub_t AS (
                      SELECT c2.id, c2.item_type, ARRAY[w.id, c2.id] AS path, 1 AS depth FROM public.platform_work_items c2 WHERE c2.parent_id = w.id AND c2.deleted_at IS NULL
                      UNION ALL
                      SELECT c3.id, c3.item_type, sub_t.path || c3.id, sub_t.depth + 1 FROM public.platform_work_items c3 JOIN sub_t ON c3.parent_id = sub_t.id
                      WHERE c3.deleted_at IS NULL AND sub_t.depth < 12 AND NOT (c3.id = ANY(sub_t.path))
                  ) SELECT 1 FROM sub_t WHERE LOWER(sub_t.item_type) = v_eff_type
              ))
              AND (NULLIF(TRIM(p_search), '') IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
            ORDER BY w.rank ASC, w.updated_at DESC
            LIMIT GREATEST(COALESCE(p_page_size, 500), 1)
            OFFSET (GREATEST(COALESCE(p_page, 1), 1) - 1) * GREATEST(COALESCE(p_page_size, 500), 1)
        ) sub;

        RETURN jsonb_build_object(
            'success', TRUE, 'kpis', v_kpis, 'epics', v_epics, 'selected_epic', v_selected_epic,
            'stories', v_stories, 'items', v_stories,
            'total_items', CASE WHEN p_epic_id IS NOT NULL THEN v_epic_total ELSE COALESCE((v_kpis->>'total_backlog')::INT, jsonb_array_length(v_stories)) END
        );
    END;
    $body$;

    CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_item_detail(p_item_id uuid)
    RETURNS jsonb
    LANGUAGE plpgsql
    AS $body$
    DECLARE
        v_item JSONB; v_comments JSONB; v_checklists JSONB; v_attachments JSONB;
        v_children JSONB := '[]'::jsonb; v_dependencies JSONB := '[]'::jsonb;
    BEGIN
        SELECT jsonb_build_object(
            'id', w.id, 'item_number', w.item_code, 'title', w.title, 'description', COALESCE(w.description, ''),
            'work_type', UPPER(COALESCE(w.item_type, 'TASK')), 'priority', UPPER(COALESCE(w.priority, 'MEDIUM')),
            'status', CASE UPPER(REPLACE(TRIM(COALESCE(w.status, 'TODO')), ' ', '_'))
                WHEN 'TODO' THEN 'NEW' WHEN 'BACKLOG' THEN 'NEW' WHEN 'OPEN' THEN 'NEW' WHEN 'PLANNED' THEN 'NEW'
                WHEN 'IN_PROGRESS' THEN 'ACTIVE' WHEN 'WORKING' THEN 'ACTIVE' WHEN 'DOING' THEN 'ACTIVE'
                WHEN 'IN_REVIEW' THEN 'RESOLVED' WHEN 'REVIEW' THEN 'RESOLVED'
                WHEN 'DONE' THEN 'COMPLETED' WHEN 'CLOSED' THEN 'COMPLETED' ELSE UPPER(COALESCE(w.status, 'NEW'))
            END,
            'category', COALESCE(NULLIF(TRIM(w.category), ''), 'General'),
            'progress_percentage', COALESCE(w.progress_percentage, 0), 'rank', COALESCE(w.rank, 1000.0),
            'estimated_hours', COALESCE(w.estimated_hours, 0), 'remaining_hours', COALESCE(w.remaining_hours, 0),
            'actual_hours', COALESCE(w.actual_hours, 0), 'story_points', COALESCE(w.story_points, 2), 'severity', COALESCE(w.severity, 'Medium'),
            'xp_reward', COALESCE(w.xp_reward, 0), 'xp_disbursed', COALESCE(w.xp_disbursed, FALSE),
            'xp_disbursed_at', w.xp_disbursed_at, 'xp_disbursed_total', COALESCE(w.xp_disbursed_total, 0),
            'xp_disbursed_per_member', COALESCE(w.xp_disbursed_per_member, 0), 'xp_disbursed_count', COALESCE(w.xp_disbursed_count, 0),
            'board_id', w.board_id, 'board_name', COALESCE(b.name, 'Institute Work Board'),
            'sprint_id', w.sprint_id, 'team_id', w.team_id, 'team_name', t.name,
            'parent_id', w.parent_id, 'parent_code', pw.item_code, 'parent_title', pw.title,
            'reporter_id', w.reporter_id, 'start_date', w.start_date, 'due_date', w.due_date,
            'is_overdue', public.fn_is_work_item_overdue(w.due_date, w.status),
            'reporter_name', COALESCE(ur.full_name, 'Platform Owner'),
            'assignees', public.fn_resolve_platform_work_assignees_json(w.assignee_ids, w.assignee_id, w.partner_id, TRUE),
            'comments_count', (SELECT COUNT(*) FROM public.platform_work_comments cm WHERE cm.work_item_id = w.id),
            'checklist_total', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id),
            'checklist_completed', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id AND ch.is_completed),
            'labels', COALESCE(to_jsonb(w.tags), '[]'::jsonb), 'created_at', w.created_at, 'updated_at', w.updated_at
        ) INTO v_item
        FROM public.platform_work_items w
        LEFT JOIN public.platform_work_boards b ON b.id = w.board_id
        LEFT JOIN public.platform_work_teams t ON t.id = w.team_id
        LEFT JOIN public.platform_work_items pw ON pw.id = w.parent_id AND pw.deleted_at IS NULL
        LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
        WHERE w.id = p_item_id AND w.deleted_at IS NULL LIMIT 1;

        IF v_item IS NULL THEN RETURN NULL; END IF;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', c.id, 'work_item_id', c.work_item_id, 'author_id', c.author_id,
            'comment_text', c.comment, 'content', c.comment, 'comment', c.comment, 'created_at', c.created_at,
            'author_name', COALESCE(NULLIF(TRIM(u.full_name), ''), NULLIF(TRIM(u.email), ''), 'Team Member'), 'author_avatar', u.avatar_url
        ) ORDER BY c.created_at ASC), '[]'::jsonb)
        INTO v_comments FROM public.platform_work_comments c LEFT JOIN public.platform_users u ON u.id = c.author_id WHERE c.work_item_id = p_item_id;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', ch.id, 'work_item_id', ch.work_item_id, 'title', ch.title, 'is_completed', ch.is_completed, 'sort_order', ch.sort_order, 'created_at', ch.created_at
        ) ORDER BY ch.sort_order ASC, ch.created_at ASC), '[]'::jsonb)
        INTO v_checklists FROM public.platform_work_checklists ch WHERE ch.work_item_id = p_item_id;

        v_attachments := COALESCE(public.fn_platform_compat_work_attachments_list(p_item_id), '[]'::jsonb);
        v_children := public.fn_platform_build_work_children(p_item_id, NULL, NULL, TRUE, 0, '{}'::UUID[]);

        IF to_regclass('public.platform_work_item_links') IS NOT NULL THEN
            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'id', lnk.id, 'linked_item_id', tw.id, 'item_number', tw.item_code, 'title', tw.title,
                'work_type', UPPER(COALESCE(tw.item_type, 'TASK')),
                'status', CASE UPPER(REPLACE(TRIM(COALESCE(tw.status, 'TODO')), ' ', '_'))
                    WHEN 'TODO' THEN 'NEW' WHEN 'BACKLOG' THEN 'NEW' WHEN 'OPEN' THEN 'NEW' WHEN 'PLANNED' THEN 'NEW'
                    WHEN 'IN_PROGRESS' THEN 'ACTIVE' WHEN 'WORKING' THEN 'ACTIVE' WHEN 'DOING' THEN 'ACTIVE'
                    WHEN 'IN_REVIEW' THEN 'RESOLVED' WHEN 'REVIEW' THEN 'RESOLVED'
                    WHEN 'DONE' THEN 'COMPLETED' WHEN 'CLOSED' THEN 'COMPLETED' ELSE UPPER(COALESCE(tw.status, 'NEW'))
                END,
                'dependency_type', UPPER(COALESCE(lnk.link_type, 'RELATED')), 'notes', lnk.notes
            ) ORDER BY lnk.created_at DESC), '[]'::jsonb)
            INTO v_dependencies FROM public.platform_work_item_links lnk
            JOIN public.platform_work_items tw ON tw.id = lnk.target_item_id AND tw.deleted_at IS NULL
            WHERE lnk.source_item_id = p_item_id
              AND UPPER(COALESCE(lnk.link_type, '')) NOT IN ('CHILD', 'SUBTASK', 'SUB_TASK', 'PARENT', 'CHILD_OF', 'PARENT_OF', 'CONTAINS', 'BELONGS_TO');
        END IF;

        RETURN v_item || jsonb_build_object('comments', v_comments, 'checklists', v_checklists, 'attachments', v_attachments, 'children', v_children, 'dependencies', v_dependencies);
    END;
    $body$;

    CREATE OR REPLACE FUNCTION public.sp_list_board_kanban(
        p_institute_id uuid,
        p_board_id character varying DEFAULT NULL::character varying,
        p_sprint_id character varying DEFAULT NULL::character varying,
        p_view character varying DEFAULT 'All'::character varying,
        p_group_by character varying DEFAULT 'Status'::character varying,
        p_search character varying DEFAULT NULL::character varying,
        p_user_id uuid DEFAULT NULL::uuid
    )
    RETURNS jsonb
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
    AS $body$
    DECLARE
        v_is_restricted BOOLEAN := public.fn_is_work_restricted_user(p_institute_id, p_user_id);
        v_aliases UUID[] := public.fn_resolve_work_user_aliases(p_user_id);
        v_board_id UUID := NULL; v_sprint_id UUID := NULL; v_is_backlog_only BOOLEAN := FALSE;
        v_columns JSONB; v_group VARCHAR := COALESCE(NULLIF(TRIM(p_group_by), ''), 'Status');
        v_clean_board VARCHAR := TRIM(COALESCE(p_board_id, ''));
        v_clean_view VARCHAR := LOWER(TRIM(COALESCE(p_view, 'All')));
    BEGIN
        IF v_clean_board != '' AND LOWER(v_clean_board) NOT IN ('all', 'none', '*', 'all boards') THEN
            BEGIN
                v_board_id := v_clean_board::UUID;
            EXCEPTION WHEN OTHERS THEN
                IF v_clean_board ILIKE '%Institute%' OR LOWER(v_clean_board) IN ('default', 'iwb') THEN
                    SELECT id INTO v_board_id FROM public.work_boards WHERE institute_id = p_institute_id AND (name ILIKE '%Institute%' OR code = 'IWB') LIMIT 1;
                ELSIF v_clean_board ILIKE '%Academic%' OR LOWER(v_clean_board) IN ('academic', 'acb') THEN
                    SELECT id INTO v_board_id FROM public.work_boards WHERE institute_id = p_institute_id AND (name ILIKE '%Academic%' OR code = 'ACB') LIMIT 1;
                ELSIF v_clean_board ILIKE '%IT%' OR v_clean_board ILIKE '%Infra%' OR LOWER(v_clean_board) IN ('itb', 'infra') THEN
                    SELECT id INTO v_board_id FROM public.work_boards WHERE institute_id = p_institute_id AND (name ILIKE '%IT%' OR code = 'ITB') LIMIT 1;
                ELSE
                    SELECT id INTO v_board_id FROM public.work_boards WHERE institute_id = p_institute_id AND name ILIKE '%' || v_clean_board || '%' LIMIT 1;
                END IF;
            END;
        END IF;

        IF p_sprint_id IS NOT NULL AND TRIM(p_sprint_id) != '' THEN
            IF p_sprint_id ILIKE '%Backlog%' THEN v_is_backlog_only := TRUE;
            ELSIF p_sprint_id ILIKE '%Current%' THEN
                SELECT id INTO v_sprint_id FROM public.work_sprints WHERE institute_id = p_institute_id AND UPPER(COALESCE(status, '')) = 'ACTIVE' ORDER BY start_date DESC NULLS LAST LIMIT 1;
            ELSIF LOWER(TRIM(p_sprint_id)) NOT IN ('all', 'all sprints', 'null') THEN
                BEGIN v_sprint_id := p_sprint_id::UUID; EXCEPTION WHEN OTHERS THEN v_sprint_id := NULL; END;
            END IF;
        END IF;

        WITH item_assignees AS (
            SELECT wia.work_item_id,
                jsonb_agg(jsonb_build_object(
                    'user_id', p.id, 'id', p.id,
                    'auth_user_id', COALESCE(NULLIF(TRIM(p.user_id), ''), pu.id::text),
                    'email', p.email, 'full_name', p.full_name, 'role', p.role, 'avatar_url', p.avatar_url, 'department', p.department
                ) ORDER BY wia.assigned_at ASC) AS assignees_list
            FROM public.work_item_assignees wia
            JOIN public.profiles p ON p.id = wia.user_id
            LEFT JOIN public.platform_users pu ON pu.deleted_at IS NULL AND p.email IS NOT NULL AND LOWER(pu.email) = LOWER(p.email)
            GROUP BY wia.work_item_id
        ),
        raw_items AS (
            SELECT w.id, w.item_number, w.title, w.description, w.work_type, w.priority, w.status, w.category,
                w.board_id, wb.name AS board_name, w.team_id, COALESCE(w.team_name, wt.name, 'Digital Campus Team') AS team_name,
                w.class_id, w.section_id, w.target_role, w.assignment_mode,
                COALESCE(w.progress_percentage, 0) AS progress_percentage, COALESCE(w.xp_reward, 0) AS xp_reward, COALESCE(w.xp_disbursed, FALSE) AS xp_disbursed,
                COALESCE(w.xp_disbursed_total, 0) AS xp_disbursed_total, COALESCE(w.xp_disbursed_per_member, 0) AS xp_disbursed_per_member, COALESCE(w.xp_disbursed_count, 0) AS xp_disbursed_count,
                COALESCE(w.rank, 1000.0) AS rank, to_char(w.due_date, 'Mon DD') AS due_date_str, to_char(w.completed_at, 'Mon DD') AS completed_date_str,
                to_char(w.start_date, 'YYYY-MM-DD') AS start_date, to_char(w.due_date, 'YYYY-MM-DD') AS due_date,
                public.fn_is_work_item_overdue(w.due_date, w.status) AS is_overdue,
                COALESCE(ia.assignees_list, '[]'::jsonb) AS assignees,
                (SELECT COUNT(*) FROM public.work_item_comments c WHERE c.work_item_id = w.id) AS comments_count,
                (SELECT COUNT(*) FROM public.work_item_attachments at WHERE at.work_item_id = w.id) AS attachments_count,
                (SELECT COUNT(*) FROM public.work_item_checklists cl WHERE cl.work_item_id = w.id) AS checklists_count,
                (SELECT COUNT(*) FROM public.work_item_checklists cl WHERE cl.work_item_id = w.id AND cl.is_completed = TRUE) AS checklists_completed_count
            FROM public.work_items w
            LEFT JOIN public.work_boards wb ON wb.id = w.board_id
            LEFT JOIN public.work_teams wt ON wt.id = w.team_id
            LEFT JOIN item_assignees ia ON ia.work_item_id = w.id
            WHERE w.institute_id = p_institute_id AND w.is_archived = FALSE AND w.deleted_at IS NULL
              AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))
              AND (v_board_id IS NULL OR w.board_id = v_board_id)
              AND ((v_is_backlog_only = TRUE AND w.sprint_id IS NULL) OR (v_is_backlog_only = FALSE AND (v_sprint_id IS NULL OR w.sprint_id = v_sprint_id)))
              AND (p_search IS NULL OR p_search = '' OR w.title ILIKE '%' || p_search || '%' OR w.item_number ILIKE '%' || p_search || '%' OR w.category ILIKE '%' || p_search || '%' OR w.description ILIKE '%' || p_search || '%')
              AND (
                p_view IS NULL OR v_clean_view IN ('all', 'all work items') OR
                (v_clean_view = 'task & story' AND UPPER(w.work_type) IN ('TASK', 'STORY', 'BUG', 'ISSUE')) OR
                ((v_clean_view LIKE '%bug%' OR v_clean_view LIKE '%issue%') AND UPPER(w.work_type) IN ('BUG', 'ISSUE')) OR
                (v_clean_view IN ('my tasks only', 'assigned to me') AND (
                    COALESCE(array_length(v_aliases, 1), 0) = 0
                    OR EXISTS (SELECT 1 FROM public.work_item_assignees wia WHERE wia.work_item_id = w.id AND wia.user_id = ANY(v_aliases))
                    OR EXISTS (SELECT 1 FROM public.work_items ch JOIN public.work_item_assignees wia2 ON wia2.work_item_id = ch.id WHERE ch.parent_id = w.id AND ch.deleted_at IS NULL AND wia2.user_id = ANY(v_aliases))
                ))
              )
            ORDER BY w.rank ASC, w.created_at DESC
        ),
        col_defs AS (
            SELECT status_key, display_name, color_hex, sort_order FROM (
                SELECT 'NEW' AS status_key, 'New' AS display_name, '#64748B' AS color_hex, 1 AS sort_order WHERE v_group NOT ILIKE '%Type%' AND v_group NOT ILIKE '%Priority%'
                UNION ALL SELECT 'ACTIVE', 'Active', '#3B82F6', 2 WHERE v_group NOT ILIKE '%Type%' AND v_group NOT ILIKE '%Priority%'
                UNION ALL SELECT 'RESOLVED', 'Resolved', '#10B981', 3 WHERE v_group NOT ILIKE '%Type%' AND v_group NOT ILIKE '%Priority%'
                UNION ALL SELECT 'COMPLETED', 'Completed', '#8B5CF6', 4 WHERE v_group NOT ILIKE '%Type%' AND v_group NOT ILIKE '%Priority%'
                UNION ALL SELECT 'STORY', 'Story', '#8B5CF6', 1 WHERE v_group ILIKE '%Type%'
                UNION ALL SELECT 'TASK', 'Task', '#3B82F6', 2 WHERE v_group ILIKE '%Type%'
                UNION ALL SELECT 'BUG', 'Bug', '#EF4444', 3 WHERE v_group ILIKE '%Type%'
                UNION ALL SELECT 'EPIC', 'Epic', '#EC4899', 4 WHERE v_group ILIKE '%Type%'
                UNION ALL SELECT 'HOMEWORK', 'Homework', '#10B981', 5 WHERE v_group ILIKE '%Type%' AND EXISTS (SELECT 1 FROM raw_items ri WHERE UPPER(ri.work_type) = 'HOMEWORK')
                UNION ALL SELECT 'ASSIGNMENT', 'Assignment', '#06B6D4', 6 WHERE v_group ILIKE '%Type%' AND EXISTS (SELECT 1 FROM raw_items ri WHERE UPPER(ri.work_type) = 'ASSIGNMENT')
                UNION ALL SELECT 'CRITICAL', 'Critical / Urgent', '#EF4444', 1 WHERE v_group ILIKE '%Priority%'
                UNION ALL SELECT 'HIGH', 'High', '#F59E0B', 2 WHERE v_group ILIKE '%Priority%'
                UNION ALL SELECT 'MEDIUM', 'Medium', '#3B82F6', 3 WHERE v_group ILIKE '%Priority%'
                UNION ALL SELECT 'LOW', 'Low', '#10B981', 4 WHERE v_group ILIKE '%Priority%'
            ) sub_cols
        ),
        columns_data AS (
            SELECT col.status_key, col.display_name, col.color_hex, col.sort_order,
                COALESCE(jsonb_agg(jsonb_build_object(
                    'id', i.id, 'item_number', i.item_number, 'title', i.title, 'description', i.description,
                    'work_type', i.work_type, 'priority', i.priority, 'status', i.status, 'category', i.category,
                    'board_id', i.board_id, 'board_name', i.board_name, 'team_id', i.team_id, 'team_name', i.team_name,
                    'class_id', i.class_id, 'section_id', i.section_id, 'target_role', i.target_role, 'assignment_mode', i.assignment_mode,
                    'progress_percentage', i.progress_percentage, 'xp_reward', i.xp_reward, 'xp_disbursed', i.xp_disbursed,
                    'xp_disbursed_total', i.xp_disbursed_total, 'xp_disbursed_per_member', i.xp_disbursed_per_member, 'xp_disbursed_count', i.xp_disbursed_count,
                    'rank', i.rank, 'due_date_str', i.due_date_str, 'completed_date_str', i.completed_date_str,
                    'start_date', i.start_date, 'due_date', i.due_date, 'is_overdue', i.is_overdue,
                    'assignees', i.assignees, 'comments_count', i.comments_count, 'attachments_count', i.attachments_count,
                    'checklists_count', i.checklists_count, 'checklists_completed_count', i.checklists_completed_count
                )) FILTER (WHERE i.id IS NOT NULL), '[]'::jsonb) AS items
            FROM col_defs col
            LEFT JOIN raw_items i ON (
                CASE
                    WHEN v_group ILIKE '%Type%' THEN
                        (col.status_key = 'STORY' AND UPPER(i.work_type) IN ('STORY', 'FEATURE')) OR
                        (col.status_key = 'TASK' AND UPPER(i.work_type) IN ('TASK', 'IMPROVEMENT', 'SUBTASK')) OR
                        (col.status_key = 'BUG' AND UPPER(i.work_type) IN ('BUG', 'ISSUE', 'INCIDENT')) OR
                        (col.status_key IN ('EPIC', 'HOMEWORK', 'ASSIGNMENT') AND UPPER(i.work_type) = col.status_key)
                    WHEN v_group ILIKE '%Priority%' THEN
                        (col.status_key = 'CRITICAL' AND UPPER(i.priority) IN ('CRITICAL', 'URGENT', 'P0')) OR
                        (col.status_key = 'HIGH' AND UPPER(i.priority) IN ('HIGH', 'P1')) OR
                        (col.status_key = 'MEDIUM' AND UPPER(COALESCE(NULLIF(TRIM(i.priority), ''), 'MEDIUM')) IN ('MEDIUM', 'NORMAL', 'P2')) OR
                        (col.status_key = 'LOW' AND UPPER(i.priority) IN ('LOW', 'P3'))
                    ELSE
                        (col.status_key = 'NEW' AND UPPER(REPLACE(TRIM(COALESCE(i.status, 'NEW')), ' ', '_')) IN ('NEW', 'BACKLOG', 'TODO', 'OPEN', 'PLANNED')) OR
                        (col.status_key = 'ACTIVE' AND UPPER(REPLACE(TRIM(COALESCE(i.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING', 'DOING')) OR
                        (col.status_key = 'RESOLVED' AND UPPER(REPLACE(TRIM(COALESCE(i.status, '')), ' ', '_')) IN ('RESOLVED', 'REVIEW', 'IN_REVIEW', 'TESTING', 'QA', 'CODE_REVIEW')) OR
                        (col.status_key = 'COMPLETED' AND UPPER(REPLACE(TRIM(COALESCE(i.status, '')), ' ', '_')) IN ('COMPLETED', 'DONE', 'CLOSED'))
                END
            )
            GROUP BY col.status_key, col.display_name, col.color_hex, col.sort_order ORDER BY col.sort_order ASC
        )
        SELECT jsonb_agg(jsonb_build_object('status_key', status_key, 'name', display_name, 'color', color_hex, 'count', jsonb_array_length(items), 'items', items))
        INTO v_columns FROM columns_data;

        RETURN jsonb_build_object('board_id', COALESCE(v_board_id::TEXT, 'default'), 'group_by', v_group, 'columns', COALESCE(v_columns, '[]'::jsonb));
    END;
    $body$;

    CREATE OR REPLACE FUNCTION public.sp_list_work_items_paged(
        p_institute_id uuid, p_board_id uuid DEFAULT NULL::uuid, p_sprint_id uuid DEFAULT NULL::uuid,
        p_type character varying DEFAULT 'All'::character varying, p_status character varying DEFAULT 'All'::character varying,
        p_assignee_id uuid DEFAULT NULL::uuid, p_priority character varying DEFAULT 'All'::character varying,
        p_search character varying DEFAULT NULL::character varying, p_sort_col character varying DEFAULT 'created_at'::character varying,
        p_sort_dir character varying DEFAULT 'DESC'::character varying, p_page integer DEFAULT 1, p_page_size integer DEFAULT 100,
        p_user_id uuid DEFAULT NULL::uuid
    )
    RETURNS jsonb
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
    AS $body$
    DECLARE
        v_total_count INT; v_kpis JSONB; v_items JSONB;
        v_offset INT := GREATEST(0, (COALESCE(p_page, 1) - 1) * COALESCE(p_page_size, 100));
        v_clean_type VARCHAR := NULLIF(TRIM(COALESCE(p_type, '')), '');
        v_clean_status VARCHAR := NULLIF(TRIM(COALESCE(p_status, '')), '');
        v_clean_priority VARCHAR := NULLIF(TRIM(COALESCE(p_priority, '')), '');
        v_clean_search VARCHAR := NULLIF(TRIM(COALESCE(p_search, '')), '');
        v_is_restricted BOOLEAN := public.fn_is_work_restricted_user(p_institute_id, p_user_id);
        v_assignee_aliases UUID[] := public.fn_resolve_work_user_aliases(p_assignee_id);
    BEGIN
        SELECT COUNT(*) INTO v_total_count
        FROM public.work_items w
        WHERE w.institute_id = p_institute_id AND w.is_archived = FALSE AND w.deleted_at IS NULL
          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))
          AND (p_board_id IS NULL OR w.board_id = p_board_id) AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
          AND (v_clean_type IS NULL OR LOWER(v_clean_type) = 'all' OR UPPER(w.work_type) = UPPER(v_clean_type))
          AND (
              v_clean_status IS NULL OR LOWER(v_clean_status) = 'all'
              OR (UPPER(v_clean_status) = 'NEW' AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'OPEN', 'PLANNED', 'NOT_STARTED', 'TODO', 'BACKLOG'))
              OR (UPPER(v_clean_status) IN ('ACTIVE', 'IN_PROGRESS') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'DOING', 'WORKING', 'CRITICAL'))
              OR (UPPER(v_clean_status) IN ('RESOLVED', 'IN_REVIEW', 'REVIEW') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('RESOLVED', 'REVIEW', 'IN_REVIEW', 'TESTING', 'QA', 'CODE_REVIEW'))
              OR (UPPER(v_clean_status) IN ('COMPLETED', 'DONE', 'CLOSED') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('COMPLETED', 'CLOSED', 'DONE'))
              OR UPPER(w.status) = UPPER(v_clean_status)
          )
          AND (v_clean_priority IS NULL OR LOWER(v_clean_priority) = 'all' OR UPPER(w.priority) = UPPER(v_clean_priority))
          AND (p_assignee_id IS NULL OR EXISTS (SELECT 1 FROM public.work_item_assignees a WHERE a.work_item_id = w.id AND a.user_id = ANY(v_assignee_aliases)))
          AND (v_clean_search IS NULL OR (w.title ILIKE '%' || v_clean_search || '%' OR w.item_number ILIKE '%' || v_clean_search || '%'));

        SELECT jsonb_build_object(
            'total', COUNT(*),
            'new_count', COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'OPEN', 'PLANNED', 'NOT_STARTED', 'TODO', 'BACKLOG')),
            'in_progress', COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'DOING', 'WORKING', 'CRITICAL', 'RESOLVED', 'REVIEW', 'IN_REVIEW', 'TESTING', 'QA', 'CODE_REVIEW')),
            'new', COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'OPEN', 'PLANNED', 'NOT_STARTED', 'TODO', 'BACKLOG')),
            'active', COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'DOING', 'WORKING')),
            'resolved', COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('RESOLVED', 'REVIEW', 'IN_REVIEW', 'TESTING', 'QA', 'CODE_REVIEW')),
            'completed', COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('COMPLETED', 'CLOSED', 'DONE')),
            'overdue', COUNT(*) FILTER (WHERE public.fn_is_work_item_overdue(w.due_date, w.status))
        ) INTO v_kpis
        FROM public.work_items w
        WHERE w.institute_id = p_institute_id AND w.is_archived = FALSE AND w.deleted_at IS NULL
          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))
          AND (p_board_id IS NULL OR w.board_id = p_board_id) AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id);

        SELECT COALESCE(jsonb_agg(sub.item_obj), '[]'::jsonb) INTO v_items
        FROM (
            SELECT (jsonb_build_object(
                'id', w.id, 'item_number', w.item_number, 'title', w.title, 'description', w.description,
                'work_type', w.work_type, 'priority', w.priority, 'status', w.status, 'category', w.category,
                'board_id', w.board_id, 'board_name', b.name, 'team_id', w.team_id, 'team_name', COALESCE(w.team_name, wt.name, 'Digital Campus Team'),
                'sprint_id', w.sprint_id, 'sprint_name', s.name, 'parent_id', w.parent_id, 'parent_number', p.item_number, 'parent_title', p.title, 'parent_type', p.work_type,
                'story_points', w.story_points, 'estimated_hours', w.estimated_hours, 'actual_hours', w.actual_hours,
                'remaining_hours', w.remaining_hours, 'progress_percentage', w.progress_percentage, 'start_date', w.start_date,
                'due_date', w.due_date, 'is_overdue', public.fn_is_work_item_overdue(w.due_date, w.status)
            ) || jsonb_build_object(
                'class_id', w.class_id, 'section_id', w.section_id, 'subject_id', w.subject_id,
                'subject_name', COALESCE(asub.name, sub2.name), 'max_marks', COALESCE(w.max_marks, 0),
                'academic_session', COALESCE(w.academic_session, '2026-27'), 'term_code', w.term_code,
                'counts_toward_result', COALESCE(w.counts_toward_result, TRUE),
                'xp_reward', COALESCE(w.xp_reward, 0), 'xp_disbursed', COALESCE(w.xp_disbursed, FALSE),
                'xp_disbursed_total', COALESCE(w.xp_disbursed_total, 0), 'xp_disbursed_per_member', COALESCE(w.xp_disbursed_per_member, 0),
                'xp_disbursed_count', COALESCE(w.xp_disbursed_count, 0),
                'assignment_mode', COALESCE(w.assignment_mode, 'INDIVIDUAL'), 'target_role', w.target_role,
                'created_at', w.created_at, 'updated_at', w.updated_at,
                'assignees', COALESCE((
                    SELECT jsonb_agg(jsonb_build_object(
                        'user_id', pr.id, 'id', pr.id,
                        'auth_user_id', COALESCE(NULLIF(TRIM(pr.user_id), ''), pu.id::text),
                        'email', pr.email,
                        'full_name', pr.full_name, 'role', pr.role, 'avatar_url', pr.avatar_url, 'department', pr.department,
                        'role_type', wia.role_type, 'class_name', cl.name, 'section_name', sec.name, 'roll_number', sca.roll_number
                    ))
                    FROM public.work_item_assignees wia
                    JOIN public.profiles pr ON pr.id = wia.user_id
                    LEFT JOIN public.platform_users pu ON pu.deleted_at IS NULL AND pr.email IS NOT NULL AND LOWER(pu.email) = LOWER(pr.email)
                    LEFT JOIN LATERAL (
                        SELECT sca_in.class_id, sca_in.section_id, sca_in.roll_number FROM public.student_class_assignments sca_in
                        WHERE sca_in.student_id = pr.id AND (sca_in.status = 'ACTIVE' OR sca_in.status IS NULL) ORDER BY sca_in.assigned_at DESC NULLS LAST LIMIT 1
                    ) sca ON TRUE
                    LEFT JOIN public.academic_classes cl ON cl.id = sca.class_id
                    LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
                    WHERE wia.work_item_id = w.id
                ), '[]'::jsonb),
                'comments_count', (SELECT COUNT(*) FROM public.work_item_comments c WHERE c.work_item_id = w.id)
            )) AS item_obj
            FROM public.work_items w
            LEFT JOIN public.work_boards b ON b.id = w.board_id LEFT JOIN public.work_teams wt ON wt.id = w.team_id
            LEFT JOIN public.work_sprints s ON s.id = w.sprint_id LEFT JOIN public.work_items p ON p.id = w.parent_id
            LEFT JOIN public.academic_subjects asub ON asub.id = w.subject_id LEFT JOIN public.subjects sub2 ON sub2.id = w.subject_id
            WHERE w.institute_id = p_institute_id AND w.is_archived = FALSE AND w.deleted_at IS NULL
              AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))
              AND (p_board_id IS NULL OR w.board_id = p_board_id) AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
              AND (v_clean_type IS NULL OR LOWER(v_clean_type) = 'all' OR UPPER(w.work_type) = UPPER(v_clean_type))
              AND (
                  v_clean_status IS NULL OR LOWER(v_clean_status) = 'all'
                  OR (UPPER(v_clean_status) = 'NEW' AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'OPEN', 'PLANNED', 'NOT_STARTED', 'TODO', 'BACKLOG'))
                  OR (UPPER(v_clean_status) IN ('ACTIVE', 'IN_PROGRESS') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'DOING', 'WORKING', 'CRITICAL'))
                  OR (UPPER(v_clean_status) IN ('RESOLVED', 'IN_REVIEW', 'REVIEW') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('RESOLVED', 'REVIEW', 'IN_REVIEW', 'TESTING', 'QA', 'CODE_REVIEW'))
                  OR (UPPER(v_clean_status) IN ('COMPLETED', 'DONE', 'CLOSED') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('COMPLETED', 'CLOSED', 'DONE'))
                  OR UPPER(w.status) = UPPER(v_clean_status)
              )
              AND (v_clean_priority IS NULL OR LOWER(v_clean_priority) = 'all' OR UPPER(w.priority) = UPPER(v_clean_priority))
              AND (p_assignee_id IS NULL OR EXISTS (SELECT 1 FROM public.work_item_assignees a WHERE a.work_item_id = w.id AND a.user_id = ANY(v_assignee_aliases)))
              AND (v_clean_search IS NULL OR (w.title ILIKE '%' || v_clean_search || '%' OR w.item_number ILIKE '%' || v_clean_search || '%'))
            ORDER BY
                CASE WHEN LOWER(p_sort_col) = 'title' AND UPPER(p_sort_dir) = 'ASC' THEN w.title END ASC,
                CASE WHEN LOWER(p_sort_col) = 'title' AND UPPER(p_sort_dir) != 'ASC' THEN w.title END DESC,
                CASE WHEN LOWER(p_sort_col) = 'item_number' AND UPPER(p_sort_dir) = 'ASC' THEN w.item_number END ASC,
                CASE WHEN LOWER(p_sort_col) = 'item_number' AND UPPER(p_sort_dir) != 'ASC' THEN w.item_number END DESC,
                CASE WHEN LOWER(p_sort_col) = 'priority' AND UPPER(p_sort_dir) = 'ASC' THEN w.priority END ASC,
                CASE WHEN LOWER(p_sort_col) = 'priority' AND UPPER(p_sort_dir) != 'ASC' THEN w.priority END DESC,
                CASE WHEN LOWER(p_sort_col) IN ('work_type', 'type') AND UPPER(p_sort_dir) = 'ASC' THEN LOWER(COALESCE(w.work_type, '')) END ASC,
                CASE WHEN LOWER(p_sort_col) IN ('work_type', 'type') AND UPPER(p_sort_dir) != 'ASC' THEN LOWER(COALESCE(w.work_type, '')) END DESC,
                CASE WHEN LOWER(p_sort_col) = 'due_date' AND UPPER(p_sort_dir) = 'ASC' THEN w.due_date END ASC NULLS LAST,
                CASE WHEN LOWER(p_sort_col) = 'due_date' AND UPPER(p_sort_dir) != 'ASC' THEN w.due_date END DESC NULLS LAST,
                CASE WHEN LOWER(p_sort_col) = 'progress' AND UPPER(p_sort_dir) = 'ASC' THEN COALESCE(w.progress_percentage, 0) END ASC,
                CASE WHEN LOWER(p_sort_col) = 'progress' AND UPPER(p_sort_dir) != 'ASC' THEN COALESCE(w.progress_percentage, 0) END DESC,
                CASE WHEN LOWER(p_sort_col) = 'status' AND UPPER(p_sort_dir) = 'ASC' THEN w.status END ASC,
                CASE WHEN LOWER(p_sort_col) = 'status' AND UPPER(p_sort_dir) != 'ASC' THEN w.status END DESC,
                CASE WHEN LOWER(p_sort_col) = 'created_at' AND UPPER(p_sort_dir) = 'ASC' THEN w.created_at END ASC,
                w.created_at DESC, w.id ASC
            LIMIT COALESCE(p_page_size, 100) OFFSET v_offset
        ) sub;

        RETURN jsonb_build_object('success', TRUE, 'total', COALESCE(v_total_count, 0), 'page', COALESCE(p_page, 1), 'page_size', COALESCE(p_page_size, 100), 'kpis', COALESCE(v_kpis, '{}'::jsonb), 'items', COALESCE(v_items, '[]'::jsonb));
    END;
    $body$;

    CREATE OR REPLACE FUNCTION public.fn_get_calendar_summary(p_institute_id uuid, p_user_id uuid)
    RETURNS jsonb
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
    AS $body$
    DECLARE
        v_today_count INT; v_week_count INT;
        v_monday TIMESTAMPTZ := date_trunc('week', NOW());
        v_sunday TIMESTAMPTZ := v_monday + INTERVAL '6 days 23 hours 59 minutes 59 seconds';
        v_categories JSONB; v_assigned_to_me JSONB; v_pending_invitations JSONB;
        v_aliases UUID[] := public.fn_resolve_work_user_aliases(p_user_id);
        v_user_role TEXT := ''; v_user_class TEXT := ''; v_user_email TEXT := ''; v_clean_user_class TEXT := '';
    BEGIN
        SELECT COALESCE(role, ''), COALESCE(class, ''), COALESCE(email, '')
        INTO v_user_role, v_user_class, v_user_email
        FROM public.profiles WHERE id = ANY(v_aliases) ORDER BY (id = p_user_id) DESC LIMIT 1;

        v_clean_user_class := replace(replace(replace(replace(lower(COALESCE(v_user_class, '')), 'class', ''), 'grade', ''), ' ', ''), '-', '');
        v_clean_user_class := replace(replace(v_clean_user_class, 'x', '10'), 'ix', '9');

        SELECT COUNT(DISTINCT s.id) INTO v_today_count
        FROM public.schedules s
        WHERE (s.institute_id = p_institute_id OR s.institute_id IS NULL) AND s.deleted_at IS NULL
          AND LOWER(COALESCE(s.status, 'scheduled')) NOT IN ('cancelled', 'declined')
          AND DATE(s.start_time AT TIME ZONE COALESCE(NULLIF(s.timezone, ''), 'Asia/Kolkata')) = DATE(NOW() AT TIME ZONE COALESCE(NULLIF(s.timezone, ''), 'Asia/Kolkata'))
          AND (
              s.visibility = 'institution_wide' OR s.created_by = ANY(v_aliases) OR s.organizer_id = ANY(v_aliases)
              OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(COALESCE(s.target_user_ids, '[]'::jsonb)) t_uid WHERE public.fn_safe_uuid(t_uid) = ANY(v_aliases))
              OR s.id IN (
                  SELECT sp.schedule_id FROM public.schedule_participants sp
                  WHERE sp.user_id = ANY(v_aliases)
                     OR (NULLIF(v_user_email, '') IS NOT NULL AND LOWER(COALESCE(sp.email, '')) = LOWER(v_user_email))
                     OR (sp.user_id IS NULL AND sp.target_role IS NOT NULL AND NULLIF(v_user_role, '') IS NOT NULL AND sp.target_role ILIKE '%' || v_user_role || '%')
                     OR (sp.user_id IS NULL AND sp.target_class IS NOT NULL AND v_user_class <> '' AND (
                         sp.target_class ILIKE v_user_class OR v_user_class ILIKE sp.target_class
                         OR replace(replace(replace(replace(lower(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', '') = replace(replace(replace(replace(lower(v_user_class), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                         OR replace(replace(replace(replace(replace(replace(lower(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', ''), 'x', '10'), 'ix', '9') = v_clean_user_class
                     ))
              )
          );

        SELECT COUNT(DISTINCT s.id) INTO v_week_count
        FROM public.schedules s
        WHERE (s.institute_id = p_institute_id OR s.institute_id IS NULL) AND s.deleted_at IS NULL
          AND LOWER(COALESCE(s.status, 'scheduled')) NOT IN ('cancelled', 'declined')
          AND s.start_time >= v_monday AND s.start_time <= v_sunday
          AND (
              s.visibility = 'institution_wide' OR s.created_by = ANY(v_aliases) OR s.organizer_id = ANY(v_aliases)
              OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(COALESCE(s.target_user_ids, '[]'::jsonb)) t_uid WHERE public.fn_safe_uuid(t_uid) = ANY(v_aliases))
              OR s.id IN (
                  SELECT sp.schedule_id FROM public.schedule_participants sp
                  WHERE sp.user_id = ANY(v_aliases)
                     OR (NULLIF(v_user_email, '') IS NOT NULL AND LOWER(COALESCE(sp.email, '')) = LOWER(v_user_email))
                     OR (sp.user_id IS NULL AND sp.target_role IS NOT NULL AND NULLIF(v_user_role, '') IS NOT NULL AND sp.target_role ILIKE '%' || v_user_role || '%')
                     OR (sp.user_id IS NULL AND sp.target_class IS NOT NULL AND v_user_class <> '' AND (
                         sp.target_class ILIKE v_user_class OR v_user_class ILIKE sp.target_class
                         OR replace(replace(replace(replace(lower(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', '') = replace(replace(replace(replace(lower(v_user_class), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                         OR replace(replace(replace(replace(replace(replace(lower(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', ''), 'x', '10'), 'ix', '9') = v_clean_user_class
                     ))
              )
          );

        SELECT jsonb_object_agg(COALESCE(category, 'General'), count_val) INTO v_categories
        FROM (
            SELECT s.category, COUNT(DISTINCT s.id) AS count_val FROM public.schedules s
            WHERE (s.institute_id = p_institute_id OR s.institute_id IS NULL) AND s.deleted_at IS NULL
              AND LOWER(COALESCE(s.status, 'scheduled')) NOT IN ('cancelled', 'declined')
              AND (
                  s.visibility = 'institution_wide' OR s.created_by = ANY(v_aliases) OR s.organizer_id = ANY(v_aliases)
                  OR s.id IN (
                      SELECT sp.schedule_id FROM public.schedule_participants sp
                      WHERE sp.user_id = ANY(v_aliases) OR (NULLIF(v_user_email, '') IS NOT NULL AND LOWER(COALESCE(sp.email, '')) = LOWER(v_user_email))
                         OR (sp.user_id IS NULL AND sp.target_role IS NOT NULL AND NULLIF(v_user_role, '') IS NOT NULL AND sp.target_role ILIKE '%' || v_user_role || '%')
                         OR (sp.user_id IS NULL AND sp.target_class IS NOT NULL AND v_user_class <> '' AND (
                             sp.target_class ILIKE v_user_class OR v_user_class ILIKE sp.target_class
                             OR replace(replace(replace(replace(lower(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', '') = replace(replace(replace(replace(lower(v_user_class), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                             OR replace(replace(replace(replace(replace(replace(lower(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', ''), 'x', '10'), 'ix', '9') = v_clean_user_class
                         ))
                  )
              )
            GROUP BY s.category
        ) sub;

        IF v_categories IS NULL THEN v_categories := '{"Meetings": 0, "Tasks": 0, "Events": 0, "Reminders": 0}'::jsonb; END IF;

        SELECT jsonb_agg(sub.item) INTO v_assigned_to_me
        FROM (
            SELECT DISTINCT ON (s.id) jsonb_build_object(
                'id', s.id, 'title', s.title, 'description', s.description, 'schedule_type', s.schedule_type,
                'category', s.category, 'color', s.color, 'priority', s.priority, 'status', s.status,
                'start_time', s.start_time, 'end_time', s.end_time, 'location_name', s.location_name, 'room', s.room,
                'organizer_id', s.organizer_id::text, 'assigner_name', COALESCE(p.full_name, 'Organizer'),
                'rsvp_status', COALESCE(sp_me.rsvp_status, 'pending')
            ) AS item
            FROM public.schedules s
            LEFT JOIN public.profiles p ON p.id = COALESCE(s.organizer_id, s.created_by)
            LEFT JOIN LATERAL (
                SELECT COALESCE(NULLIF(LOWER(TRIM(sp.rsvp_status)), ''), 'pending') AS rsvp_status
                FROM public.schedule_participants sp
                WHERE sp.schedule_id = s.id AND (sp.user_id = ANY(v_aliases) OR (NULLIF(v_user_email, '') IS NOT NULL AND LOWER(COALESCE(sp.email, '')) = LOWER(v_user_email)))
                LIMIT 1
            ) sp_me ON TRUE
            WHERE (s.institute_id = p_institute_id OR s.institute_id IS NULL) AND s.deleted_at IS NULL
              AND LOWER(COALESCE(s.status, 'scheduled')) NOT IN ('cancelled', 'declined')
              AND (
                  s.end_time >= (date_trunc('day', NOW() AT TIME ZONE COALESCE(NULLIF(s.timezone, ''), 'Asia/Kolkata')) AT TIME ZONE COALESCE(NULLIF(s.timezone, ''), 'Asia/Kolkata'))
                  OR (s.end_time >= (NOW() - INTERVAL '30 days') AND COALESCE(sp_me.rsvp_status, 'pending') IN ('pending', 'awaiting', 'invited', 'tentative'))
              )
              AND (
                  s.visibility = 'institution_wide' OR s.organizer_id = ANY(v_aliases) OR s.created_by = ANY(v_aliases)
                  OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(COALESCE(s.target_user_ids, '[]'::jsonb)) t_uid WHERE public.fn_safe_uuid(t_uid) = ANY(v_aliases))
                  OR EXISTS (
                      SELECT 1 FROM public.schedule_participants sp
                      WHERE sp.schedule_id = s.id
                        AND (
                            sp.user_id = ANY(v_aliases)
                            OR (NULLIF(v_user_email, '') IS NOT NULL AND LOWER(COALESCE(sp.email, '')) = LOWER(v_user_email))
                            OR (sp.user_id IS NULL AND sp.target_role IS NOT NULL AND NULLIF(v_user_role, '') IS NOT NULL AND sp.target_role ILIKE '%' || v_user_role || '%')
                            OR (sp.user_id IS NULL AND sp.target_class IS NOT NULL AND v_user_class <> '' AND (
                                sp.target_class ILIKE v_user_class OR v_user_class ILIKE sp.target_class
                                OR replace(replace(replace(replace(lower(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', '') = replace(replace(replace(replace(lower(v_user_class), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                                OR replace(replace(replace(replace(replace(replace(lower(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', ''), 'x', '10'), 'ix', '9') = v_clean_user_class
                            ))
                        )
                  )
              )
            ORDER BY s.id, CASE WHEN s.end_time >= NOW() THEN 0 ELSE 1 END ASC, s.start_time ASC
            LIMIT 25
        ) sub
        ORDER BY (sub.item->>'start_time')::timestamptz ASC;

        IF v_assigned_to_me IS NULL THEN v_assigned_to_me := '[]'::jsonb; END IF;
        SELECT jsonb_agg(elem) INTO v_pending_invitations FROM jsonb_array_elements(v_assigned_to_me) AS elem WHERE COALESCE(elem->>'rsvp_status', 'pending') IN ('pending', 'awaiting', 'invited');
        IF v_pending_invitations IS NULL THEN v_pending_invitations := '[]'::jsonb; END IF;

        RETURN jsonb_build_object(
            'today_count', v_today_count, 'week_count', v_week_count, 'categories', v_categories,
            'assigned_to_me', v_assigned_to_me, 'pending_invitations', v_pending_invitations, 'timezone', 'Asia/Kolkata (IST)'
        );
    END;
    $body$;

    GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_backlog(UUID, UUID, TEXT, TEXT, INTEGER, INTEGER, UUID, BOOLEAN) TO service_role;
    GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_item_detail(UUID) TO service_role;
    GRANT EXECUTE ON FUNCTION public.fn_get_calendar_summary(UUID, UUID) TO service_role;
END;
$outer$;

NOTIFY pgrst, 'reload schema';
