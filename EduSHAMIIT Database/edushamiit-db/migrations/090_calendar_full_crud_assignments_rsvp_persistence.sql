-- Migration 090: Partner Platform Calendar Full CRUD, Participant Assignments, RSVP & Assigned-to-Me Persistence
-- Strictly scoped to Partner/Platform compat tables & functions (platform_calendar_events, platform_calendar_participants,
-- fn_platform_compat_cal_*, fn_compat_*). Leaves Admin ERP schedules / SPs completely untouched.

-- 1. Relax & extend platform_calendar_events schema
ALTER TABLE public.platform_calendar_events
    DROP CONSTRAINT IF EXISTS platform_calendar_events_event_type_check;

ALTER TABLE public.platform_calendar_events
    ADD CONSTRAINT platform_calendar_events_event_type_check
    CHECK (
        LOWER(event_type) = ANY (ARRAY[
            'operations', 'maintenance', 'onboarding', 'compliance', 'release',
            'meeting', 'task', 'event', 'training', 'reminder', 'personal',
            'holiday', 'academic', 'custom'
        ])
    );

ALTER TABLE public.platform_calendar_events
    ADD COLUMN IF NOT EXISTS building TEXT,
    ADD COLUMN IF NOT EXISTS room TEXT,
    ADD COLUMN IF NOT EXISTS location_address TEXT,
    ADD COLUMN IF NOT EXISTS timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
    ADD COLUMN IF NOT EXISTS audience_type TEXT NOT NULL DEFAULT 'custom',
    ADD COLUMN IF NOT EXISTS target_roles JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS target_classes JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS target_class_sections JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS target_user_ids JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS resources JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS reminders JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS recurrence JSONB,
    ADD COLUMN IF NOT EXISTS is_recurring BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS recurring_parent_id UUID REFERENCES public.platform_calendar_events(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS original_instance_date DATE,
    ADD COLUMN IF NOT EXISTS recurrence_exception_type TEXT NOT NULL DEFAULT 'none',
    ADD COLUMN IF NOT EXISTS cancellation_reason TEXT,
    ADD COLUMN IF NOT EXISTS cancelled_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS cancelled_by UUID,
    ADD COLUMN IF NOT EXISTS metadata JSONB NOT NULL DEFAULT '{}'::jsonb;

-- 2. Create platform_calendar_participants table
CREATE TABLE IF NOT EXISTS public.platform_calendar_participants (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    schedule_id UUID NOT NULL REFERENCES public.platform_calendar_events(id) ON DELETE CASCADE,
    user_id UUID,
    target_role TEXT,
    target_class TEXT,
    target_section TEXT,
    class_id UUID,
    section_id UUID,
    target_subject_id UUID,
    target_subject TEXT,
    participant_type TEXT NOT NULL DEFAULT 'individual',
    participation_role TEXT NOT NULL DEFAULT 'required',
    permission TEXT NOT NULL DEFAULT 'can_view',
    rsvp_status TEXT NOT NULL DEFAULT 'pending',
    decline_reason TEXT,
    rsvp_at TIMESTAMPTZ,
    full_name TEXT,
    email TEXT,
    role_display TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_pcp_schedule_id ON public.platform_calendar_participants(schedule_id);
CREATE INDEX IF NOT EXISTS idx_pcp_user_id ON public.platform_calendar_participants(user_id) WHERE user_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_pcp_sched_user ON public.platform_calendar_participants(schedule_id, user_id) WHERE user_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_pcp_sched_role ON public.platform_calendar_participants(schedule_id, LOWER(target_role)) WHERE user_id IS NULL AND target_role IS NOT NULL;

ALTER TABLE public.platform_calendar_participants ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS sr_only_platform_calendar_participants ON public.platform_calendar_participants;
CREATE POLICY sr_only_platform_calendar_participants
    ON public.platform_calendar_participants
    FOR ALL
    TO service_role
    USING (TRUE)
    WITH CHECK (TRUE);

-- Backfill existing RSVPs into platform_calendar_participants
INSERT INTO public.platform_calendar_participants (
    id, schedule_id, user_id, participant_type, participation_role, permission,
    rsvp_status, decline_reason, rsvp_at, full_name, email, created_at, updated_at
)
SELECT
    gen_random_uuid(),
    r.schedule_id,
    COALESCE(public.fn_resolve_platform_user_id(r.user_id), r.user_id),
    'individual',
    'required',
    'can_view',
    COALESCE(NULLIF(LOWER(TRIM(r.status)), ''), 'pending'),
    r.decline_reason,
    r.updated_at,
    COALESCE(NULLIF(TRIM(pu.full_name), ''), NULLIF(TRIM(r.user_name), ''), 'User'),
    pu.email,
    COALESCE(r.updated_at, NOW()),
    COALESCE(r.updated_at, NOW())
FROM public.platform_calendar_rsvps r
JOIN public.platform_calendar_events e ON e.id = r.schedule_id AND e.deleted_at IS NULL
LEFT JOIN public.platform_users pu ON pu.id = COALESCE(public.fn_resolve_platform_user_id(r.user_id), r.user_id)
ON CONFLICT DO NOTHING;

-- 3. Helper: Build unified participants JSONB array
CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_get_participants_json(p_schedule_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_parts JSONB := '[]'::jsonb;
BEGIN
    WITH merged AS (
        SELECT DISTINCT ON (COALESCE(p.user_id::text, 'role:' || LOWER(COALESCE(p.target_role, '')) || ':' || p.id::text))
            p.id::text AS id,
            p.schedule_id::text AS schedule_id,
            p.user_id::text AS user_id,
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
                NULLIF(TRIM(p.full_name), ''),
                NULLIF(TRIM(r_direct.user_name), ''),
                CASE
                    WHEN p.target_role IS NOT NULL THEN 'All ' || INITCAP(REPLACE(p.target_role, '_', ' '))
                    ELSE 'Participant'
                END
            ) AS full_name,
            COALESCE(pu.email, p.email) AS email,
            pu.avatar_url,
            COALESCE(
                r_top.name,
                p.target_role,
                NULLIF(TRIM(p.role_display), ''),
                CASE WHEN p.participant_type = 'role' THEN p.target_role ELSE 'staff' END
            ) AS role,
            p.created_at
        FROM public.platform_calendar_participants p
        LEFT JOIN public.platform_users pu ON pu.id = p.user_id AND pu.deleted_at IS NULL
        LEFT JOIN LATERAL (
            SELECT pr.name
            FROM public.platform_user_roles pur
            JOIN public.platform_roles pr ON pr.id = pur.role_id
            WHERE pur.platform_user_id = pu.id AND pur.is_active = TRUE AND pr.is_active = TRUE
            ORDER BY pr.hierarchy_level ASC
            LIMIT 1
        ) r_top ON pu.id IS NOT NULL
        LEFT JOIN public.platform_calendar_rsvps r_direct
            ON r_direct.schedule_id = p.schedule_id
           AND p.user_id IS NOT NULL
           AND r_direct.user_id = p.user_id
        WHERE p.schedule_id = p_schedule_id

        UNION ALL

        SELECT
            r.id::text AS id,
            r.schedule_id::text AS schedule_id,
            COALESCE(public.fn_resolve_platform_user_id(r.user_id), r.user_id)::text AS user_id,
            NULL::text AS target_role,
            NULL::text AS target_class,
            NULL::text AS target_section,
            NULL::text AS class_id,
            NULL::text AS section_id,
            NULL::text AS target_subject_id,
            NULL::text AS target_subject,
            'individual'::text AS participant_type,
            'required'::text AS participation_role,
            'can_view'::text AS permission,
            COALESCE(NULLIF(LOWER(TRIM(r.status)), ''), 'pending') AS rsvp_status,
            r.decline_reason,
            r.updated_at AS rsvp_at,
            COALESCE(NULLIF(TRIM(pu2.full_name), ''), NULLIF(TRIM(r.user_name), ''), 'User') AS full_name,
            pu2.email,
            pu2.avatar_url,
            COALESCE(r_top2.name, 'staff') AS role,
            r.updated_at AS created_at
        FROM public.platform_calendar_rsvps r
        LEFT JOIN public.platform_users pu2 ON pu2.id = COALESCE(public.fn_resolve_platform_user_id(r.user_id), r.user_id) AND pu2.deleted_at IS NULL
        LEFT JOIN LATERAL (
            SELECT pr.name
            FROM public.platform_user_roles pur
            JOIN public.platform_roles pr ON pr.id = pur.role_id
            WHERE pur.platform_user_id = pu2.id AND pur.is_active = TRUE AND pr.is_active = TRUE
            ORDER BY pr.hierarchy_level ASC
            LIMIT 1
        ) r_top2 ON pu2.id IS NOT NULL
        WHERE r.schedule_id = p_schedule_id
          AND NOT EXISTS (
              SELECT 1 FROM public.platform_calendar_participants p2
              WHERE p2.schedule_id = p_schedule_id
                AND p2.user_id = COALESCE(public.fn_resolve_platform_user_id(r.user_id), r.user_id)
          )
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', m.id,
        'schedule_id', m.schedule_id,
        'user_id', m.user_id,
        'target_role', m.target_role,
        'target_class', m.target_class,
        'target_section', m.target_section,
        'class_id', m.class_id,
        'section_id', m.section_id,
        'target_subject_id', m.target_subject_id,
        'target_subject', m.target_subject,
        'participant_type', m.participant_type,
        'participation_role', m.participation_role,
        'permission', m.permission,
        'rsvp_status', m.rsvp_status,
        'status', m.rsvp_status,
        'decline_reason', m.decline_reason,
        'rsvp_at', m.rsvp_at,
        'full_name', m.full_name,
        'user_name', m.full_name,
        'email', m.email,
        'avatar_url', m.avatar_url,
        'role', m.role
    ) ORDER BY CASE WHEN m.participant_type = 'role' THEN 0 ELSE 1 END, m.created_at ASC), '[]'::jsonb)
    INTO v_parts
    FROM merged m;

    RETURN COALESCE(v_parts, '[]'::jsonb);
END;
$$;

-- 4. Upgrade fn_platform_compat_cal_list_schedules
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
AS $$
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
        'title', e.title,
        'description', e.description,
        'schedule_type', INITCAP(COALESCE(NULLIF(TRIM(e.event_type), ''), 'event')),
        'category', COALESCE(NULLIF(TRIM(e.category), ''), 'Operations'),
        'color', COALESCE(e.color_hex, '#10B981'),
        'priority', COALESCE(e.priority, 'normal'),
        'status', COALESCE(e.status, 'scheduled'),
        'start_time', e.start_at,
        'end_time', e.end_at,
        'start_time_utc', e.start_at,
        'end_time_utc', e.end_at,
        'is_all_day', COALESCE(e.all_day, FALSE),
        'timezone', COALESCE(NULLIF(TRIM(e.timezone), ''), 'Asia/Kolkata'),
        'location_name', COALESCE(e.location, 'Virtual / HQ'),
        'location_address', e.location_address,
        'building', e.building,
        'room', e.room,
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
        'organizer_name', COALESCE(NULLIF(TRIM(pu.full_name), ''), 'Partner Admin'),
        'created_by', e.organizer_id,
        'visibility', COALESCE(e.visibility, 'shared'),
        'audience_type', COALESCE(e.audience_type, 'custom'),
        'target_roles', COALESCE(e.target_roles, '[]'::jsonb),
        'target_classes', COALESCE(e.target_classes, '[]'::jsonb),
        'target_class_sections', COALESCE(e.target_class_sections, '[]'::jsonb),
        'target_user_ids', COALESCE(e.target_user_ids, '[]'::jsonb),
        'resources', COALESCE(e.resources, '[]'::jsonb),
        'reminders', COALESCE(e.reminders, '[]'::jsonb),
        'recurrence', e.recurrence,
        'is_recurring', COALESCE(e.is_recurring, FALSE),
        'recurring_parent_id', e.recurring_parent_id,
        'original_instance_date', e.original_instance_date,
        'recurrence_exception_type', COALESCE(e.recurrence_exception_type, 'none'),
        'cancellation_reason', e.cancellation_reason,
        'cancelled_at', e.cancelled_at,
        'metadata', COALESCE(e.metadata, '{}'::jsonb),
        'participants', public.fn_platform_compat_cal_get_participants_json(e.id),
        'rsvps', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', r.id::text,
                'schedule_id', r.schedule_id::text,
                'user_id', r.user_id::text,
                'user_name', r.user_name,
                'status', r.status,
                'rsvp_status', r.status,
                'decline_reason', r.decline_reason,
                'updated_at', r.updated_at
            ) ORDER BY r.updated_at DESC)
            FROM public.platform_calendar_rsvps r
            WHERE r.schedule_id = e.id
        ), '[]'::jsonb)
    ) ORDER BY e.start_at ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_calendar_events e
    LEFT JOIN public.platform_users pu ON pu.id = e.organizer_id
    WHERE e.deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND e.partner_id = p_partner_id))
      AND (p_start IS NULL OR e.end_at >= p_start)
      AND (p_end IS NULL OR e.start_at <= p_end)
      AND (p_calendar_ids IS NULL OR COALESCE(e.calendar_id, v_default_cal) = ANY(p_calendar_ids))
      AND (NULLIF(TRIM(p_search), '') IS NULL OR e.title ILIKE '%' || p_search || '%' OR COALESCE(e.description,'') ILIKE '%' || p_search || '%');

    RETURN v_items;
END;
$$;

-- 5. Partner Schedule Details SP
DROP FUNCTION IF EXISTS public.fn_compat_get_schedule_details(UUID, UUID, BOOLEAN, UUID);

CREATE OR REPLACE FUNCTION public.fn_compat_get_schedule_details(
    p_schedule_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE,
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_all JSONB;
    v_match JSONB;
    v_comments JSONB := '[]'::jsonb;
    v_rsvps JSONB := '[]'::jsonb;
    v_participants JSONB := '[]'::jsonb;
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
    v_my_rsvp TEXT;
BEGIN
    IF p_schedule_id IS NULL THEN
        RETURN NULL;
    END IF;
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN NULL;
    END IF;

    v_all := public.fn_platform_compat_cal_list_schedules(NULL, NULL, NULL, NULL, p_partner_id, p_is_root);
    SELECT elem INTO v_match
    FROM jsonb_array_elements(COALESCE(v_all, '[]'::jsonb)) elem
    WHERE elem->>'id' = p_schedule_id::text
    LIMIT 1;

    IF v_match IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id::text,
        'schedule_id', c.schedule_id::text,
        'user_id', c.user_id::text,
        'user_name', c.user_name,
        'comment_text', c.comment_text,
        'created_at', c.created_at
    ) ORDER BY c.created_at ASC), '[]'::jsonb)
    INTO v_comments
    FROM public.platform_calendar_event_comments c
    WHERE c.schedule_id = p_schedule_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id::text,
        'schedule_id', r.schedule_id::text,
        'user_id', r.user_id::text,
        'user_name', r.user_name,
        'status', r.status,
        'rsvp_status', r.status,
        'decline_reason', r.decline_reason,
        'updated_at', r.updated_at
    ) ORDER BY r.updated_at DESC), '[]'::jsonb)
    INTO v_rsvps
    FROM public.platform_calendar_rsvps r
    WHERE r.schedule_id = p_schedule_id;

    v_participants := public.fn_platform_compat_cal_get_participants_json(p_schedule_id);

    IF v_uid IS NOT NULL OR p_user_id IS NOT NULL THEN
        SELECT COALESCE(elem->>'rsvp_status', elem->>'status')
        INTO v_my_rsvp
        FROM jsonb_array_elements(COALESCE(v_participants, '[]'::jsonb)) elem
        WHERE (v_uid IS NOT NULL AND elem->>'user_id' = v_uid::text)
           OR (p_user_id IS NOT NULL AND elem->>'user_id' = p_user_id::text)
        LIMIT 1;
    END IF;

    RETURN v_match || jsonb_build_object(
        'comments', v_comments,
        'rsvps', v_rsvps,
        'participants', v_participants,
        'my_rsvp_status', v_my_rsvp
    );
END;
$$;

-- 6. Upgrade fn_platform_compat_cal_upsert_schedule with full persistence (partner-scoped)
CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_upsert_schedule(
    p_schedule_id UUID DEFAULT NULL,
    p_payload JSONB DEFAULT '{}'::jsonb,
    p_user_id UUID DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_id UUID := p_schedule_id;
    v_def_cal UUID;
    v_tz TEXT := COALESCE(NULLIF(TRIM(p_payload->>'timezone'), ''), 'Asia/Kolkata');
    v_raw_type TEXT := LOWER(TRIM(COALESCE(p_payload->>'schedule_type', '')));
    v_raw_status TEXT := LOWER(TRIM(COALESCE(p_payload->>'status', '')));
    v_type TEXT;
    v_status TEXT;
    v_start TIMESTAMPTZ;
    v_end TIMESTAMPTZ;
    v_cal_id UUID := public.fn_safe_uuid(p_payload->>'calendar_id');
    v_org_id UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
    v_provider TEXT := NULLIF(TRIM(COALESCE(p_payload->>'virtual_meeting_provider', '')), '');
    v_vis TEXT := NULLIF(TRIM(COALESCE(p_payload->>'visibility', '')), '');

    v_has_audience BOOLEAN := FALSE;
    v_target_roles JSONB := '[]'::jsonb;
    v_target_classes JSONB := '[]'::jsonb;
    v_target_class_sections JSONB := '[]'::jsonb;
    v_target_users JSONB := '[]'::jsonb;
    v_aud_type TEXT := 'custom';
    v_role_meta JSONB := '{}'::jsonb;
    v_perm_meta JSONB := '{}'::jsonb;

    v_rec_obj JSONB;
    v_is_rec BOOLEAN := NULL;
    v_resources JSONB;
    v_reminders JSONB;
    v_cancel_reason TEXT := NULLIF(TRIM(COALESCE(p_payload->>'cancellation_reason', '')), '');

    v_p JSONB;
    v_uid UUID;
    v_raw_uid TEXT;
    v_role_str TEXT;
    v_pr_role TEXT;
    v_pr_perm TEXT;
    v_ru RECORD;
    v_saved JSONB;
    v_old_rsvps JSONB := '{}'::jsonb;
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
    END IF;

    IF COALESCE(p_is_root, FALSE) THEN
        SELECT id INTO v_def_cal FROM public.platform_calendars WHERE is_default = TRUE AND deleted_at IS NULL AND partner_id IS NULL LIMIT 1;
    ELSE
        SELECT id INTO v_def_cal FROM public.platform_calendars WHERE is_default = TRUE AND deleted_at IS NULL AND partner_id = p_partner_id LIMIT 1;
        IF v_def_cal IS NULL THEN
            INSERT INTO public.platform_calendars (name, description, color, type, is_system, is_default, owner_id, visibility, partner_id)
            VALUES ('Partner Operations Calendar', 'Default operations calendar for partner schedules & milestones', '#10B981', 'organization', TRUE, TRUE, v_org_id, 'shared', p_partner_id)
            RETURNING id INTO v_def_cal;
        END IF;
    END IF;

    IF v_cal_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.platform_calendars WHERE id = v_cal_id AND deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id)
    ) THEN
        v_cal_id := v_def_cal;
    END IF;

    v_type := CASE v_raw_type
        WHEN 'meeting' THEN 'meeting'
        WHEN 'live_meeting' THEN 'meeting'
        WHEN 'live_class' THEN 'meeting'
        WHEN 'class' THEN 'meeting'
        WHEN 'task' THEN 'task'
        WHEN 'event' THEN 'event'
        WHEN 'training' THEN 'training'
        WHEN 'reminder' THEN 'reminder'
        WHEN 'personal' THEN 'personal'
        WHEN 'holiday' THEN 'holiday'
        WHEN 'academic' THEN 'academic'
        WHEN 'maintenance' THEN 'maintenance'
        WHEN 'onboarding' THEN 'onboarding'
        WHEN 'compliance' THEN 'compliance'
        WHEN 'release' THEN 'release'
        WHEN 'custom' THEN 'custom'
        WHEN '' THEN 'operations'
        ELSE 'operations'
    END;

    v_status := CASE v_raw_status
        WHEN 'in_progress' THEN 'in_progress'
        WHEN 'active' THEN 'in_progress'
        WHEN 'completed' THEN 'completed'
        WHEN 'done' THEN 'completed'
        WHEN 'cancelled' THEN 'cancelled'
        ELSE 'scheduled'
    END;

    IF NULLIF(TRIM(p_payload->>'start_time'), '') IS NOT NULL THEN
        v_start := public.parse_tz_timestamp(p_payload->>'start_time', v_tz);
    END IF;
    IF NULLIF(TRIM(p_payload->>'end_time'), '') IS NOT NULL THEN
        v_end := public.parse_tz_timestamp(p_payload->>'end_time', v_tz);
    END IF;

    IF jsonb_typeof(p_payload->'recurrence') = 'object' THEN
        v_rec_obj := p_payload->'recurrence';
        v_is_rec := LOWER(COALESCE(v_rec_obj->>'frequency', 'none')) <> 'none';
    ELSIF p_payload ? 'is_recurring' THEN
        v_is_rec := COALESCE((p_payload->>'is_recurring')::BOOLEAN, FALSE);
    END IF;

    IF jsonb_typeof(p_payload->'resources') = 'array' THEN
        v_resources := p_payload->'resources';
    END IF;
    IF jsonb_typeof(p_payload->'reminders') = 'array' THEN
        v_reminders := p_payload->'reminders';
    END IF;

    v_has_audience := (p_payload ? 'participants')
                   OR (p_payload ? 'target_user_ids')
                   OR (p_payload ? 'target_roles')
                   OR (p_payload ? 'target_classes')
                   OR (p_payload ? 'target_class_sections');

    IF v_has_audience THEN
        IF jsonb_typeof(p_payload->'target_roles') = 'array' THEN
            SELECT COALESCE(jsonb_agg(DISTINCT LOWER(TRIM(val))), '[]'::jsonb)
            INTO v_target_roles
            FROM jsonb_array_elements_text(p_payload->'target_roles') val
            WHERE NULLIF(TRIM(val), '') IS NOT NULL;
        END IF;
        IF jsonb_typeof(p_payload->'target_classes') = 'array' THEN
            v_target_classes := p_payload->'target_classes';
        END IF;
        IF jsonb_typeof(p_payload->'target_class_sections') = 'array' THEN
            v_target_class_sections := p_payload->'target_class_sections';
        END IF;
        IF jsonb_typeof(p_payload->'target_user_ids') = 'array' THEN
            SELECT COALESCE(jsonb_agg(DISTINCT TRIM(val)), '[]'::jsonb)
            INTO v_target_users
            FROM jsonb_array_elements_text(p_payload->'target_user_ids') val
            WHERE NULLIF(TRIM(val), '') IS NOT NULL;
        END IF;

        IF jsonb_typeof(p_payload->'participants') = 'array' THEN
            FOR v_p IN SELECT * FROM jsonb_array_elements(p_payload->'participants') LOOP
                v_raw_uid := NULLIF(TRIM(COALESCE(v_p->>'user_id', '')), '');
                v_role_str := LOWER(TRIM(COALESCE(v_p->>'target_role', '')));
                v_pr_role := LOWER(TRIM(COALESCE(v_p->>'participation_role', 'required')));
                v_pr_perm := LOWER(TRIM(COALESCE(v_p->>'permission', 'can_view')));

                IF v_raw_uid IS NOT NULL THEN
                    IF NOT (v_target_users @> to_jsonb(v_raw_uid)) THEN
                        v_target_users := v_target_users || to_jsonb(v_raw_uid);
                    END IF;
                    v_role_meta := v_role_meta || jsonb_build_object(v_raw_uid, v_pr_role);
                    v_perm_meta := v_perm_meta || jsonb_build_object(v_raw_uid, v_pr_perm);
                ELSIF v_role_str <> '' THEN
                    IF NOT (v_target_roles @> to_jsonb(v_role_str)) THEN
                        v_target_roles := v_target_roles || to_jsonb(v_role_str);
                    END IF;
                END IF;
            END LOOP;
        ELSIF jsonb_typeof(p_payload->'participants') = 'object' THEN
            IF jsonb_typeof(p_payload->'participants'->'user_ids') = 'array' THEN
                SELECT COALESCE(jsonb_agg(DISTINCT TRIM(val)), '[]'::jsonb)
                INTO v_target_users
                FROM jsonb_array_elements_text(p_payload->'participants'->'user_ids') val
                WHERE NULLIF(TRIM(val), '') IS NOT NULL;
            END IF;
            IF jsonb_typeof(p_payload->'participants'->'roles') = 'array' THEN
                SELECT COALESCE(jsonb_agg(DISTINCT LOWER(TRIM(val))), '[]'::jsonb)
                INTO v_target_roles
                FROM jsonb_array_elements_text(p_payload->'participants'->'roles') val
                WHERE NULLIF(TRIM(val), '') IS NOT NULL;
            END IF;
            v_role_meta := COALESCE(p_payload->'participants'->'user_roles', '{}'::jsonb);
            v_perm_meta := COALESCE(p_payload->'participants'->'user_permissions', '{}'::jsonb);
        END IF;

        IF v_vis = 'institution_wide' THEN
            v_aud_type := 'all';
        ELSIF jsonb_array_length(v_target_roles) > 0 THEN
            v_aud_type := 'role';
        ELSIF jsonb_array_length(v_target_class_sections) > 0 OR jsonb_array_length(v_target_classes) > 0 THEN
            v_aud_type := 'class_section';
        ELSE
            v_aud_type := 'custom';
        END IF;
    END IF;

    IF v_id IS NULL THEN
        v_id := gen_random_uuid();
        v_start := COALESCE(v_start, NOW());
        v_end := COALESCE(v_end, v_start + INTERVAL '1 hour');
        INSERT INTO public.platform_calendar_events (
            id, calendar_id, title, description, event_type, category, priority, visibility, status,
            start_at, end_at, all_day, timezone, location, location_address, building, room,
            meeting_url, meeting_provider, color_hex, organizer_id, partner_id,
            audience_type, target_roles, target_classes, target_class_sections, target_user_ids,
            resources, reminders, recurrence, is_recurring,
            cancellation_reason, cancelled_at, cancelled_by, metadata
        ) VALUES (
            v_id,
            COALESCE(v_cal_id, v_def_cal),
            COALESCE(NULLIF(TRIM(p_payload->>'title'),''), 'Platform Schedule'),
            p_payload->>'description',
            v_type,
            COALESCE(NULLIF(TRIM(p_payload->>'category'),''), 'Operations'),
            COALESCE(NULLIF(TRIM(p_payload->>'priority'),''), 'normal'),
            COALESCE(v_vis, 'shared'),
            v_status,
            v_start,
            v_end,
            COALESCE((p_payload->>'is_all_day')::BOOLEAN, FALSE),
            v_tz,
            p_payload->>'location_name',
            p_payload->>'location_address',
            p_payload->>'building',
            p_payload->>'room',
            NULLIF(TRIM(COALESCE(p_payload->>'virtual_meeting_url','')), ''),
            COALESCE(v_provider, CASE WHEN COALESCE(p_payload->>'virtual_meeting_url','') ILIKE '%/meet/%' THEN 'edushamiit' ELSE NULL END),
            COALESCE(NULLIF(TRIM(p_payload->>'color'),''), '#10B981'),
            v_org_id,
            p_partner_id,
            v_aud_type,
            v_target_roles,
            v_target_classes,
            v_target_class_sections,
            v_target_users,
            COALESCE(v_resources, '[]'::jsonb),
            COALESCE(v_reminders, '[]'::jsonb),
            v_rec_obj,
            COALESCE(v_is_rec, FALSE),
            v_cancel_reason,
            CASE WHEN v_status = 'cancelled' THEN NOW() ELSE NULL END,
            CASE WHEN v_status = 'cancelled' THEN v_org_id ELSE NULL END,
            COALESCE(p_payload->'metadata', '{}'::jsonb)
        );
    ELSE
        UPDATE public.platform_calendar_events SET
            calendar_id = COALESCE(v_cal_id, calendar_id),
            title = COALESCE(NULLIF(TRIM(p_payload->>'title'),''), title),
            description = CASE WHEN p_payload ? 'description' THEN p_payload->>'description' ELSE description END,
            event_type = CASE WHEN v_raw_type <> '' THEN v_type ELSE event_type END,
            category = COALESCE(NULLIF(TRIM(p_payload->>'category'),''), category),
            priority = COALESCE(NULLIF(TRIM(p_payload->>'priority'),''), priority),
            visibility = COALESCE(v_vis, visibility),
            status = CASE WHEN v_raw_status <> '' THEN v_status ELSE status END,
            start_at = COALESCE(v_start, start_at),
            end_at = COALESCE(v_end, end_at),
            all_day = COALESCE((p_payload->>'is_all_day')::BOOLEAN, all_day),
            timezone = COALESCE(NULLIF(TRIM(p_payload->>'timezone'), ''), timezone),
            location = CASE WHEN p_payload ? 'location_name' THEN p_payload->>'location_name' ELSE location END,
            location_address = CASE WHEN p_payload ? 'location_address' THEN p_payload->>'location_address' ELSE location_address END,
            building = CASE WHEN p_payload ? 'building' THEN p_payload->>'building' ELSE building END,
            room = CASE WHEN p_payload ? 'room' THEN p_payload->>'room' ELSE room END,
            meeting_url = CASE
                WHEN p_payload ? 'virtual_meeting_url' THEN NULLIF(TRIM(COALESCE(p_payload->>'virtual_meeting_url','')), '')
                ELSE meeting_url
            END,
            meeting_provider = COALESCE(v_provider, meeting_provider),
            color_hex = COALESCE(NULLIF(TRIM(p_payload->>'color'),''), color_hex),
            organizer_id = COALESCE(organizer_id, v_org_id),
            audience_type = CASE WHEN v_has_audience OR v_vis = 'institution_wide' THEN v_aud_type ELSE audience_type END,
            target_roles = CASE WHEN v_has_audience THEN v_target_roles ELSE target_roles END,
            target_classes = CASE WHEN v_has_audience THEN v_target_classes ELSE target_classes END,
            target_class_sections = CASE WHEN v_has_audience THEN v_target_class_sections ELSE target_class_sections END,
            target_user_ids = CASE WHEN v_has_audience THEN v_target_users ELSE target_user_ids END,
            resources = COALESCE(v_resources, resources),
            reminders = COALESCE(v_reminders, reminders),
            recurrence = CASE WHEN p_payload ? 'recurrence' THEN v_rec_obj ELSE recurrence END,
            is_recurring = COALESCE(v_is_rec, is_recurring),
            cancellation_reason = COALESCE(v_cancel_reason, cancellation_reason),
            cancelled_at = CASE WHEN v_status = 'cancelled' THEN COALESCE(cancelled_at, NOW()) WHEN v_raw_status <> '' THEN NULL ELSE cancelled_at END,
            cancelled_by = CASE WHEN v_status = 'cancelled' THEN COALESCE(cancelled_by, v_org_id) WHEN v_raw_status <> '' THEN NULL ELSE cancelled_by END,
            metadata = CASE WHEN jsonb_typeof(p_payload->'metadata') = 'object' THEN p_payload->'metadata' ELSE metadata END,
            updated_at = NOW()
        WHERE id = v_id
          AND deleted_at IS NULL
          AND (p_is_root = TRUE OR partner_id = p_partner_id);

        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Schedule not found');
        END IF;
    END IF;

    -- Sync platform_calendar_participants while preserving existing RSVPs
    IF v_has_audience THEN
        SELECT COALESCE(jsonb_object_agg(user_id::text, jsonb_build_object(
            'rsvp_status', rsvp_status,
            'decline_reason', decline_reason,
            'rsvp_at', rsvp_at
        )), '{}'::jsonb)
        INTO v_old_rsvps
        FROM public.platform_calendar_participants
        WHERE schedule_id = v_id AND user_id IS NOT NULL;

        DELETE FROM public.platform_calendar_participants WHERE schedule_id = v_id;

        -- 1) Explicit individual users (only allow users within same partner scope or root)
        FOR v_raw_uid IN SELECT jsonb_array_elements_text(v_target_users) LOOP
            v_uid := COALESCE(public.fn_resolve_platform_user_id(public.fn_safe_uuid(v_raw_uid)), public.fn_safe_uuid(v_raw_uid));
            IF v_uid IS NOT NULL THEN
                v_pr_role := COALESCE(NULLIF(TRIM(v_role_meta->>v_raw_uid), ''), 'required');
                v_pr_perm := COALESCE(NULLIF(TRIM(v_perm_meta->>v_raw_uid), ''), 'can_view');
                INSERT INTO public.platform_calendar_participants (
                    id, schedule_id, user_id, participant_type, participation_role, permission,
                    rsvp_status, decline_reason, rsvp_at, full_name, email
                )
                SELECT
                    gen_random_uuid(),
                    v_id,
                    v_uid,
                    'individual',
                    v_pr_role,
                    v_pr_perm,
                    COALESCE((v_old_rsvps->v_uid::text)->>'rsvp_status', r_ex.status, 'pending'),
                    COALESCE((v_old_rsvps->v_uid::text)->>'decline_reason', r_ex.decline_reason),
                    COALESCE(((v_old_rsvps->v_uid::text)->>'rsvp_at')::timestamptz, r_ex.updated_at),
                    pu.full_name,
                    pu.email
                FROM public.platform_users pu
                LEFT JOIN public.platform_calendar_rsvps r_ex ON r_ex.schedule_id = v_id AND r_ex.user_id = pu.id
                WHERE pu.id = v_uid
                  AND pu.deleted_at IS NULL
                  AND (
                      p_is_root = TRUE
                      OR pu.partner_id = p_partner_id
                      OR EXISTS (
                          SELECT 1 FROM public.federated_partner_users fpu
                          WHERE fpu.platform_user_id = pu.id AND fpu.partner_id = p_partner_id
                      )
                  )
                ON CONFLICT (schedule_id, user_id) WHERE user_id IS NOT NULL DO UPDATE SET
                    participation_role = EXCLUDED.participation_role,
                    permission = EXCLUDED.permission,
                    updated_at = NOW();
            END IF;
        END LOOP;

        -- 2) Role broadcasts (group marker + expanded active partner users holding that role)
        FOR v_role_str IN SELECT jsonb_array_elements_text(v_target_roles) LOOP
            IF NULLIF(TRIM(v_role_str), '') IS NOT NULL THEN
                INSERT INTO public.platform_calendar_participants (
                    id, schedule_id, user_id, target_role, participant_type, participation_role, permission, full_name, role_display
                ) VALUES (
                    gen_random_uuid(), v_id, NULL, LOWER(TRIM(v_role_str)), 'role', 'required', 'can_view',
                    'All ' || INITCAP(REPLACE(v_role_str, '_', ' ')), LOWER(TRIM(v_role_str))
                )
                ON CONFLICT (schedule_id, LOWER(target_role)) WHERE user_id IS NULL AND target_role IS NOT NULL DO NOTHING;

                FOR v_ru IN
                    SELECT DISTINCT pu.id AS uid, pu.full_name, pu.email
                    FROM public.platform_user_roles pur
                    JOIN public.platform_roles pr ON pr.id = pur.role_id
                    JOIN public.platform_users pu ON pu.id = pur.platform_user_id AND pu.deleted_at IS NULL
                    WHERE pur.is_active = TRUE
                      AND pr.is_active = TRUE
                      AND LOWER(pu.status) = 'active'
                      AND (LOWER(pr.name) = LOWER(TRIM(v_role_str)) OR LOWER(pr.code) = LOWER(TRIM(v_role_str)))
                      AND (
                          p_is_root = TRUE
                          OR pu.partner_id = p_partner_id
                          OR EXISTS (
                              SELECT 1 FROM public.federated_partner_users fpu
                              WHERE fpu.platform_user_id = pu.id AND fpu.partner_id = p_partner_id
                          )
                      )
                LOOP
                    INSERT INTO public.platform_calendar_participants (
                        id, schedule_id, user_id, target_role, participant_type, participation_role, permission,
                        rsvp_status, decline_reason, rsvp_at, full_name, email
                    ) VALUES (
                        gen_random_uuid(),
                        v_id,
                        v_ru.uid,
                        LOWER(TRIM(v_role_str)),
                        'role_member',
                        'required',
                        'can_view',
                        COALESCE((v_old_rsvps->v_ru.uid::text)->>'rsvp_status', 'pending'),
                        (v_old_rsvps->v_ru.uid::text)->>'decline_reason',
                        ((v_old_rsvps->v_ru.uid::text)->>'rsvp_at')::timestamptz,
                        v_ru.full_name,
                        v_ru.email
                    )
                    ON CONFLICT (schedule_id, user_id) WHERE user_id IS NOT NULL DO NOTHING;
                END LOOP;
            END IF;
        END LOOP;
    END IF;

    v_saved := public.fn_compat_get_schedule_details(v_id, p_partner_id, p_is_root, v_org_id);
    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'data', COALESCE(v_saved, jsonb_build_object('id', v_id)));
END;
$$;

-- 7. Partner RSVP SP
CREATE OR REPLACE FUNCTION public.fn_compat_rsvp_schedule(
    p_schedule_id UUID,
    p_user_id UUID,
    p_user_name TEXT,
    p_status TEXT,
    p_decline_reason TEXT,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
    v_status TEXT := LOWER(TRIM(COALESCE(NULLIF(p_status, ''), 'accepted')));
    v_name TEXT;
    v_email TEXT;
    v_row JSONB;
BEGIN
    IF p_schedule_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Schedule ID required');
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM public.platform_calendar_events
        WHERE id = p_schedule_id AND deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Schedule not found');
    END IF;

    IF v_status NOT IN ('pending', 'accepted', 'declined', 'tentative') THEN
        v_status := 'accepted';
    END IF;

    SELECT NULLIF(TRIM(full_name), ''), email
    INTO v_name, v_email
    FROM public.platform_users
    WHERE id = v_uid
    LIMIT 1;
    v_name := COALESCE(v_name, NULLIF(TRIM(p_user_name), ''), 'Partner User');

    INSERT INTO public.platform_calendar_rsvps (schedule_id, user_id, user_name, status, decline_reason, updated_at)
    VALUES (p_schedule_id, v_uid, v_name, v_status, p_decline_reason, NOW())
    ON CONFLICT (schedule_id, user_id) DO UPDATE SET
        status = EXCLUDED.status,
        decline_reason = EXCLUDED.decline_reason,
        user_name = EXCLUDED.user_name,
        updated_at = NOW()
    RETURNING jsonb_build_object(
        'id', id::text,
        'schedule_id', schedule_id::text,
        'user_id', user_id::text,
        'user_name', user_name,
        'status', status,
        'rsvp_status', status,
        'decline_reason', decline_reason,
        'updated_at', updated_at
    ) INTO v_row;

    INSERT INTO public.platform_calendar_participants (
        id, schedule_id, user_id, participant_type, participation_role, permission,
        rsvp_status, decline_reason, rsvp_at, full_name, email, updated_at
    ) VALUES (
        gen_random_uuid(), p_schedule_id, v_uid, 'individual', 'required', 'can_view',
        v_status, p_decline_reason, NOW(), v_name, v_email, NOW()
    )
    ON CONFLICT (schedule_id, user_id) WHERE user_id IS NOT NULL DO UPDATE SET
        rsvp_status = EXCLUDED.rsvp_status,
        decline_reason = EXCLUDED.decline_reason,
        rsvp_at = NOW(),
        full_name = COALESCE(NULLIF(TRIM(platform_calendar_participants.full_name), ''), EXCLUDED.full_name),
        email = COALESCE(platform_calendar_participants.email, EXCLUDED.email),
        updated_at = NOW();

    RETURN jsonb_build_object('success', TRUE, 'data', v_row);
END;
$$;

-- 8. Partner Cancel, Restore & Duplicate SPs
CREATE OR REPLACE FUNCTION public.fn_compat_cancel_schedule(
    p_schedule_id UUID,
    p_user_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE,
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
BEGIN
    UPDATE public.platform_calendar_events
    SET status = 'cancelled',
        cancellation_reason = COALESCE(NULLIF(TRIM(p_reason), ''), cancellation_reason, 'Cancelled'),
        cancelled_at = NOW(),
        cancelled_by = v_uid,
        updated_at = NOW()
    WHERE id = p_schedule_id
      AND deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id));

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Schedule not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', p_schedule_id, 'status', 'cancelled');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_compat_restore_schedule(
    p_schedule_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_row JSONB;
BEGIN
    UPDATE public.platform_calendar_events
    SET deleted_at = NULL,
        status = 'scheduled',
        cancellation_reason = NULL,
        cancelled_at = NULL,
        cancelled_by = NULL,
        updated_at = NOW()
    WHERE id = p_schedule_id
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
    RETURNING jsonb_build_object('id', id::text, 'status', status) INTO v_row;

    IF v_row IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Schedule not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'data', v_row, 'message', 'Schedule restored successfully.');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_compat_duplicate_schedule(
    p_schedule_id UUID,
    p_user_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_src RECORD;
    v_parts JSONB;
    v_payload JSONB;
BEGIN
    SELECT * INTO v_src
    FROM public.platform_calendar_events
    WHERE id = p_schedule_id
      AND deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Schedule not found');
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'user_id', p.user_id,
        'target_role', p.target_role,
        'participation_role', p.participation_role,
        'permission', p.permission
    )), '[]'::jsonb)
    INTO v_parts
    FROM public.platform_calendar_participants p
    WHERE p.schedule_id = p_schedule_id
      AND p.participant_type IN ('individual', 'role');

    v_payload := jsonb_build_object(
        'calendar_id', v_src.calendar_id,
        'title', COALESCE(v_src.title, 'Schedule') || ' (Copy)',
        'description', COALESCE(v_src.description, ''),
        'schedule_type', COALESCE(v_src.event_type, 'operations'),
        'category', COALESCE(v_src.category, 'Operations'),
        'color', COALESCE(v_src.color_hex, '#10B981'),
        'priority', COALESCE(v_src.priority, 'normal'),
        'status', 'scheduled',
        'visibility', COALESCE(v_src.visibility, 'shared'),
        'start_time', (v_src.start_at + INTERVAL '1 day'),
        'end_time', (v_src.end_at + INTERVAL '1 day'),
        'is_all_day', COALESCE(v_src.all_day, FALSE),
        'timezone', COALESCE(v_src.timezone, 'Asia/Kolkata'),
        'location_name', v_src.location,
        'location_address', v_src.location_address,
        'building', v_src.building,
        'room', v_src.room,
        'virtual_meeting_url', v_src.meeting_url,
        'virtual_meeting_provider', v_src.meeting_provider,
        'target_roles', COALESCE(v_src.target_roles, '[]'::jsonb),
        'target_user_ids', COALESCE(v_src.target_user_ids, '[]'::jsonb),
        'resources', COALESCE(v_src.resources, '[]'::jsonb),
        'reminders', COALESCE(v_src.reminders, '[]'::jsonb),
        'recurrence', v_src.recurrence,
        'participants', v_parts
    );

    RETURN public.fn_platform_compat_cal_upsert_schedule(NULL, v_payload, p_user_id, p_partner_id, p_is_root);
END;
$$;

-- 9. Upgrade fn_platform_compat_cal_summary to return full Assigned to Me & summary metrics
DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_summary(UUID, BOOLEAN);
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
AS $$
DECLARE
    v_tot INT := 0;
    v_today INT := 0;
    v_week INT := 0;
    v_up INT := 0;
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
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
            'timezone', 'Asia/Kolkata (IST)',
            'total', 0, 'today', 0, 'upcoming', 0, 'conflicts', 0
        );
    END IF;

    IF v_uid IS NOT NULL THEN
        SELECT COALESCE(array_agg(DISTINCT LOWER(pr.name)), ARRAY[]::TEXT[])
        INTO v_user_roles
        FROM public.platform_user_roles pur
        JOIN public.platform_roles pr ON pr.id = pur.role_id
        WHERE pur.platform_user_id = v_uid AND pur.is_active = TRUE AND pr.is_active = TRUE;
    END IF;

    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE DATE(start_at AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata')) = CURRENT_DATE AND status <> 'cancelled'),
        COUNT(*) FILTER (WHERE start_at >= v_monday AND start_at <= v_sunday AND status <> 'cancelled'),
        COUNT(*) FILTER (WHERE start_at > NOW() AND status <> 'cancelled')
    INTO v_tot, v_today, v_week, v_up
    FROM public.platform_calendar_events
    WHERE deleted_at IS NULL
      AND (p_is_root = TRUE OR partner_id = p_partner_id);

    SELECT COALESCE(jsonb_object_agg(cat, cnt), '{}'::jsonb)
    INTO v_categories
    FROM (
        SELECT COALESCE(NULLIF(TRIM(category), ''), 'Operations') AS cat, COUNT(*) AS cnt
        FROM public.platform_calendar_events
        WHERE deleted_at IS NULL
          AND (p_is_root = TRUE OR partner_id = p_partner_id)
          AND status <> 'cancelled'
        GROUP BY 1
    ) s;

    IF v_uid IS NOT NULL OR p_user_id IS NOT NULL THEN
        SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
        INTO v_assigned
        FROM (
            SELECT jsonb_build_object(
                'id', e.id::text,
                'title', e.title,
                'description', e.description,
                'schedule_type', INITCAP(COALESCE(e.event_type, 'Meeting')),
                'category', COALESCE(e.category, 'Operations'),
                'color', COALESCE(e.color_hex, '#10B981'),
                'priority', COALESCE(e.priority, 'normal'),
                'status', COALESCE(e.status, 'scheduled'),
                'start_time', e.start_at,
                'end_time', e.end_at,
                'location_name', e.location,
                'room', e.room,
                'assigner_name', COALESCE(NULLIF(TRIM(org.full_name), ''), 'Organizer'),
                'rsvp_status', COALESCE(rsvp_row.rsvp_status, 'pending')
            ) AS item
            FROM public.platform_calendar_events e
            LEFT JOIN public.platform_users org ON org.id = e.organizer_id
            LEFT JOIN LATERAL (
                SELECT COALESCE(
                    NULLIF(LOWER(TRIM(r.status)), ''),
                    NULLIF(LOWER(TRIM(p.rsvp_status)), ''),
                    'pending'
                ) AS rsvp_status
                FROM (SELECT 1) _anchor
                LEFT JOIN public.platform_calendar_participants p
                    ON p.schedule_id = e.id AND p.user_id = v_uid
                LEFT JOIN public.platform_calendar_rsvps r
                    ON r.schedule_id = e.id AND (r.user_id = v_uid OR (p_user_id IS NOT NULL AND r.user_id = p_user_id))
                LIMIT 1
            ) rsvp_row ON TRUE
            WHERE e.deleted_at IS NULL
              AND (p_is_root = TRUE OR e.partner_id = p_partner_id)
              AND e.status <> 'cancelled'
              AND e.end_at >= (NOW() - INTERVAL '1 hour')
              AND (
                  e.visibility = 'institution_wide'
                  OR EXISTS (
                      SELECT 1 FROM public.platform_calendar_participants p
                      WHERE p.schedule_id = e.id
                        AND (
                            (v_uid IS NOT NULL AND p.user_id = v_uid)
                            OR (p_user_id IS NOT NULL AND p.user_id = p_user_id)
                            OR (p.user_id IS NULL AND p.target_role IS NOT NULL AND LOWER(p.target_role) = ANY(v_user_roles))
                        )
                  )
                  OR (v_uid IS NOT NULL AND e.target_user_ids @> to_jsonb(v_uid::text))
                  OR (p_user_id IS NOT NULL AND e.target_user_ids @> to_jsonb(p_user_id::text))
              )
            ORDER BY e.start_at ASC
            LIMIT 15
        ) sub;

        SELECT COALESCE(jsonb_agg(elem), '[]'::jsonb)
        INTO v_pending
        FROM jsonb_array_elements(v_assigned) elem
        WHERE elem->>'rsvp_status' = 'pending';
    END IF;

    RETURN jsonb_build_object(
        'today_count', v_today,
        'week_count', v_week,
        'categories', v_categories,
        'assigned_to_me', v_assigned,
        'pending_invitations', v_pending,
        'timezone', 'Asia/Kolkata (IST)',
        'total', v_tot,
        'today', v_today,
        'upcoming', v_up,
        'conflicts', 0
    );
END;
$$;

-- 10. Partner-scoped Assignable Roles & Calendar Resources SPs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_assignable_roles(
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id::text,
        'code', r.code,
        'name', r.name,
        'display_name', CASE
            WHEN COALESCE(NULLIF(TRIM(r.display_name), ''), '') <> ''
                 AND r.display_name !~* '^(scan_|crud_)'
            THEN r.display_name
            ELSE INITCAP(REPLACE(r.name, '_', ' '))
        END
    ) ORDER BY r.hierarchy_level ASC, r.name ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_roles r
    WHERE r.is_active = TRUE
      AND r.name !~* '^z_p[0-9]'
      AND (
          (p_is_root = TRUE AND r.partner_id IS NULL)
          OR (p_partner_id IS NOT NULL AND (r.partner_id = p_partner_id OR r.partner_id IS NULL))
      );

    RETURN COALESCE(v_items, '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_resources(
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', cr.id::text,
        'institute_id', cr.institute_id::text,
        'name', cr.name,
        'code', cr.code,
        'type', cr.type,
        'resource_type', cr.type,
        'capacity', cr.capacity,
        'building', cr.building,
        'room_number', cr.room_number,
        'is_active', cr.is_active
    ) ORDER BY cr.name ASC), '[]'::jsonb)
    INTO v_items
    FROM public.calendar_resources cr
    JOIN public.institutes i ON i.id = cr.institute_id
    WHERE COALESCE(cr.is_active, TRUE) = TRUE
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND i.partner_id = p_partner_id));

    RETURN COALESCE(v_items, '[]'::jsonb);
END;
$$;
