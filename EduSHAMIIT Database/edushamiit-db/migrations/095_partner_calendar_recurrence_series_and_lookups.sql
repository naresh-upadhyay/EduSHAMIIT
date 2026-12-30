-- Migration 095: Partner Calendar Full Recurrence Engine, Series Scoped CRUD,
-- Revisions History, Conflict Detection, and Partner-Centric Lookup Seeds.

-- 1. Schema extensions for recurrence exclusions, revisions, and expanded partner event types
ALTER TABLE public.platform_calendar_events
    ADD COLUMN IF NOT EXISTS recurrence_exdates JSONB NOT NULL DEFAULT '[]'::jsonb;

ALTER TABLE public.platform_calendar_events
    DROP CONSTRAINT IF EXISTS platform_calendar_events_event_type_check;

ALTER TABLE public.platform_calendar_events
    ADD CONSTRAINT platform_calendar_events_event_type_check
    CHECK (LOWER(event_type) = ANY (ARRAY[
        'operations', 'maintenance', 'onboarding', 'compliance', 'release',
        'meeting', 'task', 'event', 'training', 'reminder', 'personal',
        'holiday', 'academic', 'custom', 'review', 'billing', 'support',
        'demo', 'incident', 'partner_sync', 'audit', 'executive_review'
    ]::text[]));

CREATE TABLE IF NOT EXISTS public.platform_calendar_revisions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    schedule_id UUID NOT NULL REFERENCES public.platform_calendar_events(id) ON DELETE CASCADE,
    partner_id UUID REFERENCES public.federated_partners(id) ON DELETE CASCADE,
    version INT NOT NULL DEFAULT 1,
    action TEXT NOT NULL,
    changed_by UUID,
    changed_by_name TEXT,
    summary TEXT,
    old_data JSONB,
    new_data JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_platform_cal_revisions_sched
    ON public.platform_calendar_revisions(schedule_id, version DESC);


-- 2. Seed Partner-Centric Lookup Keys & Values (zero school/academic clutter)
DO $$
DECLARE
    v_key_id UUID;
    v_code TEXT;
    v_rec RECORD;
BEGIN
    -- Upsert lookup keys for CALENDAR_EVENT_TYPE, CALENDAR_CATEGORY, SCHEDULE_TYPE, CALENDAR_TYPE
    FOR v_rec IN
        SELECT * FROM (VALUES
            ('CALENDAR_EVENT_TYPE', 'Partner Schedule Type', 'Schedule and event types for Partner Portal operations, onboarding, billing & reviews'),
            ('CALENDAR_CATEGORY', 'Partner Schedule Category', 'Partner-centric calendar categories for schedule creation & filtering'),
            ('SCHEDULE_TYPE', 'Partner Schedule Type', 'Schedule classification for Partner Portal calendars'),
            ('CALENDAR_TYPE', 'Partner Calendar Container Type', 'Container categories for Partner custom calendars')
        ) AS t(key_code, key_name, description)
    LOOP
        SELECT id INTO v_key_id
        FROM public.platform_lookup_keys
        WHERE partner_id IS NULL AND UPPER(key_code) = v_rec.key_code
        LIMIT 1;

        IF v_key_id IS NULL THEN
            INSERT INTO public.platform_lookup_keys (key_code, key_name, description, is_system, status, key_type, icon)
            VALUES (v_rec.key_code, v_rec.key_name, v_rec.description, TRUE, 'ACTIVE', 'SYSTEM', 'calendar_month')
            RETURNING id INTO v_key_id;
        ELSE
            UPDATE public.platform_lookup_keys
            SET key_name = v_rec.key_name,
                description = v_rec.description,
                status = 'ACTIVE',
                deleted_at = NULL,
                updated_at = NOW()
            WHERE id = v_key_id;
        END IF;

        IF v_rec.key_code IN ('CALENDAR_EVENT_TYPE', 'CALENDAR_CATEGORY', 'SCHEDULE_TYPE') THEN
            -- Remove school-only global rows if any existed
            DELETE FROM public.platform_lookup_values
            WHERE lookup_key_id = v_key_id
              AND partner_id IS NULL
              AND LOWER(value_code) IN ('academic', 'examination', 'class', 'sports', 'trip', 'leave');

            INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, description, sort_order, status, metadata)
            VALUES
                (v_key_id, 'meeting', 'Partner Meeting', 'Partner syncs, leadership meetings & client calls', 1, 'ACTIVE', '{"color":"#8B5CF6"}'::jsonb),
                (v_key_id, 'onboarding', 'Institute Onboarding', 'New school/college onboarding kickoff & domain setup', 2, 'ACTIVE', '{"color":"#10B981"}'::jsonb),
                (v_key_id, 'operations', 'Partner Operations', 'Day-to-day partner operations & coordination', 3, 'ACTIVE', '{"color":"#0D9488"}'::jsonb),
                (v_key_id, 'review', 'Partner Business Review', 'Quarterly business review (QBR), KPI & renewal check-in', 4, 'ACTIVE', '{"color":"#6366F1"}'::jsonb),
                (v_key_id, 'billing', 'Billing & Renewal', 'Subscription renewals, invoice settlement & plan upgrades', 5, 'ACTIVE', '{"color":"#F59E0B"}'::jsonb),
                (v_key_id, 'support', 'SLA & Support Escalation', 'Priority institute support escalation & SLA review', 6, 'ACTIVE', '{"color":"#EF4444"}'::jsonb),
                (v_key_id, 'demo', 'Product Demo / Sales', 'Prospect walkthroughs, trials & partner sales demos', 7, 'ACTIVE', '{"color":"#3B82F6"}'::jsonb),
                (v_key_id, 'training', 'Enablement & Training', 'Admin training, staff enablement & product workshops', 8, 'ACTIVE', '{"color":"#0EA5E9"}'::jsonb),
                (v_key_id, 'compliance', 'DPDP & Compliance Audit', 'Security review, DPDP compliance & SLA audits', 9, 'ACTIVE', '{"color":"#EC4899"}'::jsonb),
                (v_key_id, 'release', 'Platform Release', 'Feature rollout, release window & deployment milestone', 10, 'ACTIVE', '{"color":"#14B8A6"}'::jsonb),
                (v_key_id, 'maintenance', 'Maintenance Window', 'Scheduled infrastructure & domain maintenance window', 11, 'ACTIVE', '{"color":"#F97316"}'::jsonb),
                (v_key_id, 'task', 'Action Task', 'Operational deliverable, follow-up & team task', 12, 'ACTIVE', '{"color":"#22C55E"}'::jsonb),
                (v_key_id, 'event', 'Partner Event', 'Partner townhall, webinar, or launch event', 13, 'ACTIVE', '{"color":"#EF4444"}'::jsonb),
                (v_key_id, 'reminder', 'Follow-up Reminder', 'Time-sensitive reminder & contract milestone alert', 14, 'ACTIVE', '{"color":"#3B82F6"}'::jsonb),
                (v_key_id, 'holiday', 'Company Holiday', 'Public or organization-wide holiday', 15, 'ACTIVE', '{"color":"#F43F5E"}'::jsonb),
                (v_key_id, 'personal', 'Personal', 'Personal focus block or time off', 16, 'ACTIVE', '{"color":"#A855F7"}'::jsonb)
            ON CONFLICT (lookup_key_id, value_code) DO UPDATE SET
                value_name = EXCLUDED.value_name,
                description = EXCLUDED.description,
                sort_order = EXCLUDED.sort_order,
                status = 'ACTIVE',
                metadata = EXCLUDED.metadata,
                deleted_at = NULL,
                updated_at = NOW();

        ELSIF v_rec.key_code = 'CALENDAR_TYPE' THEN
            DELETE FROM public.platform_lookup_values
            WHERE lookup_key_id = v_key_id
              AND partner_id IS NULL
              AND LOWER(value_code) IN ('academic', 'transport');

            INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, description, sort_order, status, metadata)
            VALUES
                (v_key_id, 'operations', 'Partner Operations', 'Core partner delivery & account management schedules', 1, 'ACTIVE', '{}'::jsonb),
                (v_key_id, 'onboarding', 'Onboarding & Renewals', 'Tenant activations, migrations & renewal timelines', 2, 'ACTIVE', '{}'::jsonb),
                (v_key_id, 'finance', 'Billing & Revenue', 'Invoices, settlements, payouts & plan reviews', 3, 'ACTIVE', '{}'::jsonb),
                (v_key_id, 'compliance', 'Compliance & Audits', 'Security reviews, DPDP & SLA governance', 4, 'ACTIVE', '{}'::jsonb),
                (v_key_id, 'department', 'Department Calendar', 'Shared functional team & leadership schedules', 5, 'ACTIVE', '{}'::jsonb),
                (v_key_id, 'hr', 'HR & Workforce', 'Hiring, onboarding & partner staff milestones', 6, 'ACTIVE', '{}'::jsonb),
                (v_key_id, 'custom', 'Custom Calendar', 'Project-specific or custom partner workspace calendar', 7, 'ACTIVE', '{}'::jsonb)
            ON CONFLICT (lookup_key_id, value_code) DO UPDATE SET
                value_name = EXCLUDED.value_name,
                description = EXCLUDED.description,
                sort_order = EXCLUDED.sort_order,
                status = 'ACTIVE',
                deleted_at = NULL,
                updated_at = NOW();
        END IF;
    END LOOP;
END $$;


-- 3. Upgrade fn_platform_compat_cal_list_schedules:
--    Include recurring masters starting <= p_end even if base start_at < p_start,
--    and expose recurrence_exdates + clean human-readable schedule_type labels.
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
        'schedule_type', COALESCE(
            NULLIF(TRIM(e.metadata->>'schedule_type_label'), ''),
            INITCAP(REPLACE(COALESCE(NULLIF(TRIM(e.event_type), ''), 'operations'), '_', ' '))
        ),
        'event_type', LOWER(COALESCE(NULLIF(TRIM(e.event_type), ''), 'operations')),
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
        'recurrence_exdates', COALESCE(e.recurrence_exdates, '[]'::jsonb),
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
      AND (
          (COALESCE(e.is_recurring, FALSE) = TRUE AND e.recurring_parent_id IS NULL AND (p_end IS NULL OR e.start_at <= p_end))
          OR (
              (p_start IS NULL OR e.end_at >= p_start)
              AND (p_end IS NULL OR e.start_at <= p_end)
          )
      )
      AND (p_calendar_ids IS NULL OR COALESCE(e.calendar_id, v_default_cal) = ANY(p_calendar_ids))
      AND (NULLIF(TRIM(p_search), '') IS NULL OR e.title ILIKE '%' || p_search || '%' OR COALESCE(e.description,'') ILIKE '%' || p_search || '%');

    RETURN v_items;
END;
$$;


-- 4. Upgrade fn_compat_get_schedule_details: supports optional occurrence instance override lookup
DROP FUNCTION IF EXISTS public.fn_compat_get_schedule_details(UUID, UUID, BOOLEAN, UUID);
DROP FUNCTION IF EXISTS public.fn_compat_get_schedule_details(UUID, UUID, BOOLEAN, UUID, DATE);

CREATE OR REPLACE FUNCTION public.fn_compat_get_schedule_details(
    p_schedule_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE,
    p_user_id UUID DEFAULT NULL,
    p_instance_date DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_target_id UUID := p_schedule_id;
    v_ov_id UUID;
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

    IF p_instance_date IS NOT NULL THEN
        SELECT id INTO v_ov_id
        FROM public.platform_calendar_events
        WHERE recurring_parent_id = p_schedule_id
          AND original_instance_date = p_instance_date
          AND deleted_at IS NULL
          AND (p_is_root = TRUE OR partner_id = p_partner_id)
        LIMIT 1;
        IF v_ov_id IS NOT NULL THEN
            v_target_id := v_ov_id;
        END IF;
    END IF;

    v_all := public.fn_platform_compat_cal_list_schedules(NULL, NULL, NULL, NULL, p_partner_id, p_is_root);
    SELECT elem INTO v_match
    FROM jsonb_array_elements(COALESCE(v_all, '[]'::jsonb)) elem
    WHERE elem->>'id' = v_target_id::text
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
    WHERE c.schedule_id = v_target_id;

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
    WHERE r.schedule_id = v_target_id;

    v_participants := public.fn_platform_compat_cal_get_participants_json(v_target_id);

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


-- 5. Helper to normalize partner schedule type code cleanly
CREATE OR REPLACE FUNCTION public.fn_norm_platform_schedule_type(p_raw TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE LOWER(REGEXP_REPLACE(TRIM(COALESCE(p_raw, '')), '\s+', ' ', 'g'))
        WHEN 'meeting' THEN 'meeting'
        WHEN 'partner meeting' THEN 'meeting'
        WHEN 'executive meeting' THEN 'meeting'
        WHEN 'live_meeting' THEN 'meeting'
        WHEN 'live_class' THEN 'meeting'
        WHEN 'class' THEN 'meeting'
        WHEN 'onboarding' THEN 'onboarding'
        WHEN 'institute onboarding' THEN 'onboarding'
        WHEN 'partner & tenant onboarding' THEN 'onboarding'
        WHEN 'operations' THEN 'operations'
        WHEN 'partner operations' THEN 'operations'
        WHEN 'platform operations' THEN 'operations'
        WHEN 'review' THEN 'review'
        WHEN 'partner review' THEN 'review'
        WHEN 'partner business review' THEN 'review'
        WHEN 'business / partner review' THEN 'review'
        WHEN 'executive review' THEN 'review'
        WHEN 'executive_review' THEN 'review'
        WHEN 'billing' THEN 'billing'
        WHEN 'billing & renewal' THEN 'billing'
        WHEN 'revenue & billing review' THEN 'billing'
        WHEN 'support' THEN 'support'
        WHEN 'sla & support escalation' THEN 'support'
        WHEN 'incident' THEN 'incident'
        WHEN 'incident & sla review' THEN 'incident'
        WHEN 'demo' THEN 'demo'
        WHEN 'product demo / sales' THEN 'demo'
        WHEN 'training' THEN 'training'
        WHEN 'enablement & training' THEN 'training'
        WHEN 'internal training' THEN 'training'
        WHEN 'compliance' THEN 'compliance'
        WHEN 'dpdp & compliance audit' THEN 'compliance'
        WHEN 'security & dpdp audit' THEN 'compliance'
        WHEN 'release' THEN 'release'
        WHEN 'platform release' THEN 'release'
        WHEN 'cloud release / rollout' THEN 'release'
        WHEN 'maintenance' THEN 'maintenance'
        WHEN 'maintenance window' THEN 'maintenance'
        WHEN 'infra maintenance window' THEN 'maintenance'
        WHEN 'partner_sync' THEN 'partner_sync'
        WHEN 'partner alignment' THEN 'partner_sync'
        WHEN 'task' THEN 'task'
        WHEN 'action task' THEN 'task'
        WHEN 'engineering / ops task' THEN 'task'
        WHEN 'event' THEN 'event'
        WHEN 'partner event' THEN 'event'
        WHEN 'townhall & company event' THEN 'event'
        WHEN 'reminder' THEN 'reminder'
        WHEN 'follow-up reminder' THEN 'reminder'
        WHEN 'personal' THEN 'personal'
        WHEN 'holiday' THEN 'holiday'
        WHEN 'company holiday' THEN 'holiday'
        WHEN 'academic' THEN 'academic'
        WHEN 'custom' THEN 'custom'
        WHEN '' THEN 'operations'
        ELSE 'operations'
    END;
$$;


-- 6. Upgrade fn_platform_compat_cal_upsert_schedule with full recurrence scope support,
--    top-level + nested recurrence parsing, conflict detection, and revision tracking.
DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_upsert_schedule(UUID, JSONB, UUID, UUID, BOOLEAN);
DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_upsert_schedule(UUID, JSONB, UUID, UUID, BOOLEAN, TEXT, DATE);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_upsert_schedule(
    p_schedule_id UUID DEFAULT NULL,
    p_payload JSONB DEFAULT '{}'::jsonb,
    p_user_id UUID DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE,
    p_recurrence_scope TEXT DEFAULT 'entire_series',
    p_target_instance_date DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_id UUID := p_schedule_id;
    v_existing public.platform_calendar_events%ROWTYPE;
    v_scope TEXT := LOWER(COALESCE(NULLIF(TRIM(p_recurrence_scope), ''), NULLIF(TRIM(p_payload->>'recurrence_scope'), ''), 'entire_series'));
    v_target_date DATE := COALESCE(p_target_instance_date, NULLIF(LEFT(COALESCE(p_payload->>'target_instance_date', ''), 10), '')::DATE);

    v_def_cal UUID;
    v_tz TEXT := COALESCE(NULLIF(TRIM(p_payload->>'timezone'), ''), 'Asia/Kolkata');
    v_raw_type TEXT := TRIM(COALESCE(p_payload->>'schedule_type', ''));
    v_raw_status TEXT := LOWER(TRIM(COALESCE(p_payload->>'status', '')));
    v_type TEXT;
    v_status TEXT;
    v_start TIMESTAMPTZ;
    v_end TIMESTAMPTZ;
    v_cal_id UUID := public.fn_safe_uuid(p_payload->>'calendar_id');
    v_org_id UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
    v_org_name TEXT;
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
    v_has_rec_payload BOOLEAN := FALSE;
    v_is_rec BOOLEAN := NULL;
    v_rec_freq TEXT;
    v_resources JSONB;
    v_reminders JSONB;
    v_cancel_reason TEXT := NULLIF(TRIM(COALESCE(p_payload->>'cancellation_reason', '')), '');
    v_meta JSONB;

    v_p JSONB;
    v_uid UUID;
    v_raw_uid TEXT;
    v_role_str TEXT;
    v_pr_role TEXT;
    v_pr_perm TEXT;
    v_ru RECORD;
    v_saved JSONB;
    v_old_rsvps JSONB := '{}'::jsonb;
    v_next_ver INT := 1;
    v_ov_id UUID;
    v_master_local_date DATE;
    v_split_end_str TEXT;
    v_updated_rec JSONB;
    v_conflicts JSONB := '[]'::jsonb;
    v_force_override BOOLEAN := COALESCE((p_payload->>'force_override')::BOOLEAN, (p_payload->>'ignore_conflicts')::BOOLEAN, FALSE);
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
    END IF;

    IF v_org_id IS NOT NULL THEN
        SELECT full_name INTO v_org_name FROM public.platform_users WHERE id = v_org_id LIMIT 1;
    END IF;

    IF COALESCE(p_is_root, FALSE) THEN
        SELECT id INTO v_def_cal FROM public.platform_calendars WHERE is_default = TRUE AND deleted_at IS NULL AND partner_id IS NULL LIMIT 1;
    ELSE
        SELECT id INTO v_def_cal FROM public.platform_calendars WHERE is_default = TRUE AND deleted_at IS NULL AND partner_id = p_partner_id LIMIT 1;
        IF v_def_cal IS NULL THEN
            INSERT INTO public.platform_calendars (name, description, color, type, is_system, is_default, owner_id, visibility, partner_id)
            VALUES ('Partner Operations Calendar', 'Default operations calendar for partner schedules & milestones', '#10B981', 'operations', TRUE, TRUE, v_org_id, 'shared', p_partner_id)
            RETURNING id INTO v_def_cal;
        END IF;
    END IF;

    IF v_cal_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.platform_calendars WHERE id = v_cal_id AND deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id)
    ) THEN
        v_cal_id := v_def_cal;
    END IF;

    v_type := public.fn_norm_platform_schedule_type(v_raw_type);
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

    -- Parse recurrence from either nested object or top-level frequency/interval/days_of_week/end_* keys
    IF (p_payload ? 'recurrence') OR (p_payload ? 'frequency') OR (p_payload ? 'is_recurring') THEN
        v_has_rec_payload := TRUE;
        IF jsonb_typeof(p_payload->'recurrence') = 'object' THEN
            v_rec_obj := p_payload->'recurrence';
        ELSIF NULLIF(TRIM(COALESCE(p_payload->>'frequency', '')), '') IS NOT NULL THEN
            v_rec_obj := jsonb_strip_nulls(jsonb_build_object(
                'frequency', LOWER(TRIM(p_payload->>'frequency')),
                'interval', COALESCE((p_payload->>'interval')::INT, 1),
                'days_of_week', COALESCE(p_payload->'days_of_week', '[]'::jsonb),
                'day_of_month', NULLIF(p_payload->>'day_of_month', '')::INT,
                'end_type', COALESCE(NULLIF(TRIM(p_payload->>'end_type'), ''), 'never'),
                'end_count', NULLIF(p_payload->>'end_count', '')::INT,
                'end_date', NULLIF(TRIM(COALESCE(p_payload->>'end_date', '')), '')
            ));
        ELSE
            v_rec_obj := NULL;
        END IF;

        v_rec_freq := LOWER(TRIM(COALESCE(v_rec_obj->>'frequency', p_payload->>'frequency', 'none')));
        IF v_rec_freq IN ('', 'none', 'null') OR COALESCE((p_payload->>'is_recurring')::BOOLEAN, TRUE) = FALSE THEN
            v_rec_obj := NULL;
            v_is_rec := FALSE;
        ELSE
            v_is_rec := TRUE;
        END IF;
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

    -- Optional resource conflict detection (unless force_override / ignore_conflicts is TRUE)
    IF NOT v_force_override AND v_resources IS NOT NULL AND jsonb_array_length(v_resources) > 0
       AND v_start IS NOT NULL AND v_end IS NOT NULL THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'type', 'resource',
            'entity_id', e.id::text,
            'title', e.title,
            'start_time', e.start_at,
            'end_time', e.end_at,
            'reason', 'Selected resource is already booked for "' || e.title || '"'
        )), '[]'::jsonb)
        INTO v_conflicts
        FROM public.platform_calendar_events e
        WHERE e.deleted_at IS NULL
          AND e.status <> 'cancelled'
          AND (v_id IS NULL OR e.id <> v_id)
          AND (p_is_root = TRUE OR e.partner_id = p_partner_id)
          AND e.start_at < v_end
          AND e.end_at > v_start
          AND EXISTS (
              SELECT 1 FROM jsonb_array_elements(COALESCE(e.resources, '[]'::jsonb)) er
              JOIN jsonb_array_elements(v_resources) nr
                ON COALESCE(er->>'resource_id', er->>'id') = COALESCE(nr->>'resource_id', nr->>'id')
          );
        IF jsonb_array_length(v_conflicts) > 0 THEN
            RETURN jsonb_build_object(
                'success', FALSE,
                'code', 'SCHEDULE_CONFLICT',
                'message', 'Resource booking conflict detected with an existing schedule',
                'conflicts', v_conflicts
            );
        END IF;
    END IF;

    -- Build metadata preserving schedule_type_label when provided
    v_meta := COALESCE(p_payload->'metadata', '{}'::jsonb);
    IF v_raw_type <> '' THEN
        v_meta := v_meta || jsonb_build_object('schedule_type_label', v_raw_type);
    END IF;

    -- Handle existing schedule updates with Google-Calendar recurrence scopes
    IF v_id IS NOT NULL THEN
        SELECT * INTO v_existing
        FROM public.platform_calendar_events
        WHERE id = v_id AND deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id)
        LIMIT 1;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Schedule not found');
        END IF;

        IF (COALESCE(v_existing.is_recurring, FALSE) = TRUE OR v_existing.recurring_parent_id IS NOT NULL)
           AND v_target_date IS NOT NULL AND v_scope IN ('this_event', 'following_events') THEN
            v_master_local_date := (v_existing.start_at AT TIME ZONE COALESCE(NULLIF(TRIM(v_existing.timezone), ''), 'Asia/Kolkata'))::DATE;

            IF v_scope = 'this_event' THEN
                -- Upsert single-instance override row
                SELECT id INTO v_ov_id
                FROM public.platform_calendar_events
                WHERE recurring_parent_id = COALESCE(v_existing.recurring_parent_id, v_existing.id)
                  AND original_instance_date = v_target_date
                  AND deleted_at IS NULL
                LIMIT 1;

                IF v_ov_id IS NULL THEN
                    v_ov_id := gen_random_uuid();
                    INSERT INTO public.platform_calendar_events (
                        id, calendar_id, title, description, event_type, category, priority, visibility, status,
                        start_at, end_at, all_day, timezone, location, location_address, building, room,
                        meeting_url, meeting_provider, color_hex, organizer_id, partner_id,
                        audience_type, target_roles, target_classes, target_class_sections, target_user_ids,
                        resources, reminders, recurrence, is_recurring,
                        recurring_parent_id, original_instance_date, recurrence_exception_type,
                        cancellation_reason, cancelled_at, cancelled_by, metadata
                    ) VALUES (
                        v_ov_id,
                        COALESCE(v_cal_id, v_existing.calendar_id),
                        COALESCE(NULLIF(TRIM(p_payload->>'title'),''), v_existing.title),
                        CASE WHEN p_payload ? 'description' THEN p_payload->>'description' ELSE v_existing.description END,
                        CASE WHEN v_raw_type <> '' THEN v_type ELSE v_existing.event_type END,
                        COALESCE(NULLIF(TRIM(p_payload->>'category'),''), v_existing.category),
                        COALESCE(NULLIF(TRIM(p_payload->>'priority'),''), v_existing.priority),
                        COALESCE(v_vis, v_existing.visibility),
                        CASE WHEN v_raw_status <> '' THEN v_status ELSE v_existing.status END,
                        COALESCE(v_start, v_existing.start_at + ((v_target_date - v_master_local_date) * INTERVAL '1 day')),
                        COALESCE(v_end, v_existing.end_at + ((v_target_date - v_master_local_date) * INTERVAL '1 day')),
                        COALESCE((p_payload->>'is_all_day')::BOOLEAN, v_existing.all_day),
                        COALESCE(NULLIF(TRIM(p_payload->>'timezone'), ''), v_existing.timezone),
                        CASE WHEN p_payload ? 'location_name' THEN p_payload->>'location_name' ELSE v_existing.location END,
                        CASE WHEN p_payload ? 'location_address' THEN p_payload->>'location_address' ELSE v_existing.location_address END,
                        CASE WHEN p_payload ? 'building' THEN p_payload->>'building' ELSE v_existing.building END,
                        CASE WHEN p_payload ? 'room' THEN p_payload->>'room' ELSE v_existing.room END,
                        CASE WHEN p_payload ? 'virtual_meeting_url' THEN NULLIF(TRIM(COALESCE(p_payload->>'virtual_meeting_url','')), '') ELSE v_existing.meeting_url END,
                        COALESCE(v_provider, v_existing.meeting_provider),
                        COALESCE(NULLIF(TRIM(p_payload->>'color'),''), v_existing.color_hex),
                        COALESCE(v_existing.organizer_id, v_org_id),
                        v_existing.partner_id,
                        CASE WHEN v_has_audience THEN v_aud_type ELSE v_existing.audience_type END,
                        CASE WHEN v_has_audience THEN v_target_roles ELSE v_existing.target_roles END,
                        CASE WHEN v_has_audience THEN v_target_classes ELSE v_existing.target_classes END,
                        CASE WHEN v_has_audience THEN v_target_class_sections ELSE v_existing.target_class_sections END,
                        CASE WHEN v_has_audience THEN v_target_users ELSE v_existing.target_user_ids END,
                        COALESCE(v_resources, v_existing.resources),
                        COALESCE(v_reminders, v_existing.reminders),
                        NULL, FALSE,
                        COALESCE(v_existing.recurring_parent_id, v_existing.id),
                        v_target_date, 'override',
                        v_cancel_reason,
                        CASE WHEN v_status = 'cancelled' THEN NOW() ELSE NULL END,
                        CASE WHEN v_status = 'cancelled' THEN v_org_id ELSE NULL END,
                        COALESCE(v_existing.metadata, '{}'::jsonb) || v_meta
                    );
                    IF NOT v_has_audience THEN
                        INSERT INTO public.platform_calendar_participants (
                            id, schedule_id, user_id, target_role, participant_type, participation_role, permission, rsvp_status, full_name, email, role_display
                        )
                        SELECT gen_random_uuid(), v_ov_id, user_id, target_role, participant_type, participation_role, permission, 'pending', full_name, email, role_display
                        FROM public.platform_calendar_participants
                        WHERE schedule_id = v_existing.id;
                    END IF;
                ELSE
                    UPDATE public.platform_calendar_events SET
                        title = COALESCE(NULLIF(TRIM(p_payload->>'title'),''), title),
                        description = CASE WHEN p_payload ? 'description' THEN p_payload->>'description' ELSE description END,
                        event_type = CASE WHEN v_raw_type <> '' THEN v_type ELSE event_type END,
                        category = COALESCE(NULLIF(TRIM(p_payload->>'category'),''), category),
                        priority = COALESCE(NULLIF(TRIM(p_payload->>'priority'),''), priority),
                        status = CASE WHEN v_raw_status <> '' THEN v_status ELSE status END,
                        start_at = COALESCE(v_start, start_at),
                        end_at = COALESCE(v_end, end_at),
                        all_day = COALESCE((p_payload->>'is_all_day')::BOOLEAN, all_day),
                        location = CASE WHEN p_payload ? 'location_name' THEN p_payload->>'location_name' ELSE location END,
                        meeting_url = CASE WHEN p_payload ? 'virtual_meeting_url' THEN NULLIF(TRIM(COALESCE(p_payload->>'virtual_meeting_url','')), '') ELSE meeting_url END,
                        color_hex = COALESCE(NULLIF(TRIM(p_payload->>'color'),''), color_hex),
                        resources = COALESCE(v_resources, resources),
                        reminders = COALESCE(v_reminders, reminders),
                        metadata = COALESCE(metadata, '{}'::jsonb) || v_meta,
                        updated_at = NOW()
                    WHERE id = v_ov_id;
                END IF;
                v_id := v_ov_id;
                -- Ensure v_id is the target for participant sync & detail return
                SELECT * INTO v_existing FROM public.platform_calendar_events WHERE id = v_id;

            ELSIF v_scope = 'following_events' AND v_target_date > v_master_local_date THEN
                -- Truncate old master series to end the day before v_target_date
                v_split_end_str := TO_CHAR(v_target_date - 1, 'YYYY-MM-DD');
                v_updated_rec := COALESCE(v_existing.recurrence, '{}'::jsonb) || jsonb_build_object('end_type', 'until_date', 'end_date', v_split_end_str);
                UPDATE public.platform_calendar_events
                SET recurrence = v_updated_rec, updated_at = NOW()
                WHERE id = v_existing.id;

                UPDATE public.platform_calendar_events
                SET deleted_at = NOW(), updated_at = NOW()
                WHERE recurring_parent_id = v_existing.id AND original_instance_date >= v_target_date AND deleted_at IS NULL;

                -- Insert new series starting from v_target_date
                v_id := gen_random_uuid();
                v_start := COALESCE(v_start, v_existing.start_at + ((v_target_date - v_master_local_date) * INTERVAL '1 day'));
                v_end := COALESCE(v_end, v_existing.end_at + ((v_target_date - v_master_local_date) * INTERVAL '1 day'));
                INSERT INTO public.platform_calendar_events (
                    id, calendar_id, title, description, event_type, category, priority, visibility, status,
                    start_at, end_at, all_day, timezone, location, location_address, building, room,
                    meeting_url, meeting_provider, color_hex, organizer_id, partner_id,
                    audience_type, target_roles, target_classes, target_class_sections, target_user_ids,
                    resources, reminders, recurrence, is_recurring,
                    cancellation_reason, cancelled_at, cancelled_by, metadata
                ) VALUES (
                    v_id,
                    COALESCE(v_cal_id, v_existing.calendar_id),
                    COALESCE(NULLIF(TRIM(p_payload->>'title'),''), v_existing.title),
                    CASE WHEN p_payload ? 'description' THEN p_payload->>'description' ELSE v_existing.description END,
                    CASE WHEN v_raw_type <> '' THEN v_type ELSE v_existing.event_type END,
                    COALESCE(NULLIF(TRIM(p_payload->>'category'),''), v_existing.category),
                    COALESCE(NULLIF(TRIM(p_payload->>'priority'),''), v_existing.priority),
                    COALESCE(v_vis, v_existing.visibility),
                    CASE WHEN v_raw_status <> '' THEN v_status ELSE v_existing.status END,
                    v_start, v_end,
                    COALESCE((p_payload->>'is_all_day')::BOOLEAN, v_existing.all_day),
                    COALESCE(NULLIF(TRIM(p_payload->>'timezone'), ''), v_existing.timezone),
                    CASE WHEN p_payload ? 'location_name' THEN p_payload->>'location_name' ELSE v_existing.location END,
                    CASE WHEN p_payload ? 'location_address' THEN p_payload->>'location_address' ELSE v_existing.location_address END,
                    CASE WHEN p_payload ? 'building' THEN p_payload->>'building' ELSE v_existing.building END,
                    CASE WHEN p_payload ? 'room' THEN p_payload->>'room' ELSE v_existing.room END,
                    CASE WHEN p_payload ? 'virtual_meeting_url' THEN NULLIF(TRIM(COALESCE(p_payload->>'virtual_meeting_url','')), '') ELSE v_existing.meeting_url END,
                    COALESCE(v_provider, v_existing.meeting_provider),
                    COALESCE(NULLIF(TRIM(p_payload->>'color'),''), v_existing.color_hex),
                    COALESCE(v_existing.organizer_id, v_org_id),
                    v_existing.partner_id,
                    CASE WHEN v_has_audience THEN v_aud_type ELSE v_existing.audience_type END,
                    CASE WHEN v_has_audience THEN v_target_roles ELSE v_existing.target_roles END,
                    CASE WHEN v_has_audience THEN v_target_classes ELSE v_existing.target_classes END,
                    CASE WHEN v_has_audience THEN v_target_class_sections ELSE v_existing.target_class_sections END,
                    CASE WHEN v_has_audience THEN v_target_users ELSE v_existing.target_user_ids END,
                    COALESCE(v_resources, v_existing.resources),
                    COALESCE(v_reminders, v_existing.reminders),
                    CASE WHEN v_has_rec_payload THEN v_rec_obj ELSE v_existing.recurrence END,
                    CASE WHEN v_has_rec_payload THEN COALESCE(v_is_rec, FALSE) ELSE v_existing.is_recurring END,
                    v_cancel_reason, NULL, NULL,
                    COALESCE(v_existing.metadata, '{}'::jsonb) || v_meta
                );
                IF NOT v_has_audience THEN
                    INSERT INTO public.platform_calendar_participants (
                        id, schedule_id, user_id, target_role, participant_type, participation_role, permission, rsvp_status, full_name, email, role_display
                    )
                    SELECT gen_random_uuid(), v_id, user_id, target_role, participant_type, participation_role, permission, 'pending', full_name, email, role_display
                    FROM public.platform_calendar_participants
                    WHERE schedule_id = v_existing.id;
                END IF;
            ELSE
                -- entire_series update on master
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
                    recurrence = CASE WHEN v_has_rec_payload THEN v_rec_obj ELSE recurrence END,
                    is_recurring = CASE WHEN v_has_rec_payload THEN COALESCE(v_is_rec, FALSE) ELSE is_recurring END,
                    cancellation_reason = COALESCE(v_cancel_reason, cancellation_reason),
                    cancelled_at = CASE WHEN v_status = 'cancelled' THEN COALESCE(cancelled_at, NOW()) WHEN v_raw_status <> '' THEN NULL ELSE cancelled_at END,
                    cancelled_by = CASE WHEN v_status = 'cancelled' THEN COALESCE(cancelled_by, v_org_id) WHEN v_raw_status <> '' THEN NULL ELSE cancelled_by END,
                    metadata = COALESCE(metadata, '{}'::jsonb) || v_meta,
                    updated_at = NOW()
                WHERE id = v_id;
            END IF;
        ELSE
            -- Normal update (non-recurring or explicit entire_series without split)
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
                recurrence = CASE WHEN v_has_rec_payload THEN v_rec_obj ELSE recurrence END,
                is_recurring = CASE WHEN v_has_rec_payload THEN COALESCE(v_is_rec, FALSE) ELSE is_recurring END,
                cancellation_reason = COALESCE(v_cancel_reason, cancellation_reason),
                cancelled_at = CASE WHEN v_status = 'cancelled' THEN COALESCE(cancelled_at, NOW()) WHEN v_raw_status <> '' THEN NULL ELSE cancelled_at END,
                cancelled_by = CASE WHEN v_status = 'cancelled' THEN COALESCE(cancelled_by, v_org_id) WHEN v_raw_status <> '' THEN NULL ELSE cancelled_by END,
                metadata = COALESCE(metadata, '{}'::jsonb) || v_meta,
                updated_at = NOW()
            WHERE id = v_id;
        END IF;
    ELSE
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
            COALESCE(NULLIF(TRIM(p_payload->>'title'),''), 'Partner Schedule'),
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
            v_meta
        );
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

    SELECT COALESCE(MAX(version), 0) + 1 INTO v_next_ver
    FROM public.platform_calendar_revisions WHERE schedule_id = v_id;

    INSERT INTO public.platform_calendar_revisions (
        schedule_id, partner_id, version, action, changed_by, changed_by_name, summary, new_data
    ) VALUES (
        v_id, p_partner_id, v_next_ver,
        CASE WHEN p_schedule_id IS NULL THEN 'create' ELSE 'update (' || v_scope || ')' END,
        v_org_id, COALESCE(v_org_name, 'Partner User'),
        COALESCE(v_saved->>'title', 'Schedule') || ' saved',
        v_saved
    );

    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'data', COALESCE(v_saved, jsonb_build_object('id', v_id)));
END;
$$;


-- 7. Scoped delete SP for Partner recurring series (this_event / following_events / entire_series)
CREATE OR REPLACE FUNCTION public.fn_compat_delete_schedule_scoped(
    p_schedule_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE,
    p_scope TEXT DEFAULT 'entire_series',
    p_target_date DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_ev public.platform_calendar_events%ROWTYPE;
    v_scope TEXT := LOWER(COALESCE(NULLIF(TRIM(p_scope), ''), 'entire_series'));
    v_master_id UUID;
    v_master_local_date DATE;
    v_exdates JSONB;
    v_target_str TEXT;
    v_split_end TEXT;
BEGIN
    SELECT * INTO v_ev
    FROM public.platform_calendar_events
    WHERE id = p_schedule_id
      AND deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Schedule not found');
    END IF;

    v_master_id := COALESCE(v_ev.recurring_parent_id, v_ev.id);

    IF v_scope = 'this_event' AND p_target_date IS NOT NULL THEN
        IF v_ev.recurring_parent_id IS NOT NULL THEN
            UPDATE public.platform_calendar_events SET deleted_at = NOW(), updated_at = NOW() WHERE id = v_ev.id;
        END IF;
        SELECT COALESCE(recurrence_exdates, '[]'::jsonb) INTO v_exdates
        FROM public.platform_calendar_events WHERE id = v_master_id;
        v_target_str := TO_CHAR(p_target_date, 'YYYY-MM-DD');
        IF NOT (v_exdates @> to_jsonb(v_target_str)) THEN
            UPDATE public.platform_calendar_events
            SET recurrence_exdates = COALESCE(recurrence_exdates, '[]'::jsonb) || to_jsonb(v_target_str),
                updated_at = NOW()
            WHERE id = v_master_id;
        END IF;
        UPDATE public.platform_calendar_events
        SET deleted_at = NOW(), updated_at = NOW()
        WHERE recurring_parent_id = v_master_id AND original_instance_date = p_target_date AND deleted_at IS NULL;
        RETURN jsonb_build_object('success', TRUE, 'scope', 'this_event', 'message', 'Occurrence removed from recurring series.');
    ELSIF v_scope = 'following_events' AND p_target_date IS NOT NULL THEN
        SELECT (start_at AT TIME ZONE COALESCE(NULLIF(TRIM(timezone), ''), 'Asia/Kolkata'))::DATE
        INTO v_master_local_date
        FROM public.platform_calendar_events WHERE id = v_master_id;
        IF p_target_date > v_master_local_date THEN
            v_split_end := TO_CHAR(p_target_date - 1, 'YYYY-MM-DD');
            UPDATE public.platform_calendar_events
            SET recurrence = COALESCE(recurrence, '{}'::jsonb) || jsonb_build_object('end_type', 'until_date', 'end_date', v_split_end),
                updated_at = NOW()
            WHERE id = v_master_id;
            UPDATE public.platform_calendar_events
            SET deleted_at = NOW(), updated_at = NOW()
            WHERE recurring_parent_id = v_master_id AND original_instance_date >= p_target_date AND deleted_at IS NULL;
            RETURN jsonb_build_object('success', TRUE, 'scope', 'following_events', 'message', 'Following occurrences removed.');
        END IF;
    END IF;

    UPDATE public.platform_calendar_events
    SET deleted_at = NOW(), updated_at = NOW()
    WHERE (id = v_master_id OR recurring_parent_id = v_master_id)
      AND (p_is_root = TRUE OR partner_id = p_partner_id);

    RETURN jsonb_build_object('success', TRUE, 'scope', 'entire_series', 'message', 'Schedule deleted successfully.');
END;
$$;


-- 8. Scoped cancel SP for Partner recurring series
DROP FUNCTION IF EXISTS public.fn_compat_cancel_schedule(UUID, UUID, UUID, BOOLEAN, TEXT);
DROP FUNCTION IF EXISTS public.fn_compat_cancel_schedule(UUID, UUID, UUID, BOOLEAN, TEXT, TEXT, DATE);

CREATE OR REPLACE FUNCTION public.fn_compat_cancel_schedule(
    p_schedule_id UUID,
    p_user_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE,
    p_reason TEXT DEFAULT NULL,
    p_scope TEXT DEFAULT 'entire_series',
    p_target_date DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
    v_ev public.platform_calendar_events%ROWTYPE;
    v_scope TEXT := LOWER(COALESCE(NULLIF(TRIM(p_scope), ''), 'entire_series'));
    v_reason TEXT := COALESCE(NULLIF(TRIM(p_reason), ''), 'Cancelled');
    v_master_id UUID;
    v_ov_id UUID;
    v_master_local_date DATE;
    v_split_end TEXT;
BEGIN
    SELECT * INTO v_ev
    FROM public.platform_calendar_events
    WHERE id = p_schedule_id AND deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Schedule not found');
    END IF;

    v_master_id := COALESCE(v_ev.recurring_parent_id, v_ev.id);

    IF v_scope = 'this_event' AND COALESCE(v_ev.is_recurring, FALSE) = TRUE AND p_target_date IS NOT NULL THEN
        v_master_local_date := (v_ev.start_at AT TIME ZONE COALESCE(NULLIF(TRIM(v_ev.timezone), ''), 'Asia/Kolkata'))::DATE;
        SELECT id INTO v_ov_id
        FROM public.platform_calendar_events
        WHERE recurring_parent_id = v_master_id AND original_instance_date = p_target_date AND deleted_at IS NULL
        LIMIT 1;
        IF v_ov_id IS NULL THEN
            v_ov_id := gen_random_uuid();
            INSERT INTO public.platform_calendar_events (
                id, calendar_id, title, description, event_type, category, priority, visibility, status,
                start_at, end_at, all_day, timezone, location, location_address, building, room,
                meeting_url, meeting_provider, color_hex, organizer_id, partner_id,
                audience_type, target_roles, target_classes, target_class_sections, target_user_ids,
                resources, reminders, recurrence, is_recurring,
                recurring_parent_id, original_instance_date, recurrence_exception_type,
                cancellation_reason, cancelled_at, cancelled_by, metadata
            ) VALUES (
                v_ov_id, v_ev.calendar_id, v_ev.title, v_ev.description, v_ev.event_type, v_ev.category, v_ev.priority, v_ev.visibility, 'cancelled',
                v_ev.start_at + ((p_target_date - v_master_local_date) * INTERVAL '1 day'),
                v_ev.end_at + ((p_target_date - v_master_local_date) * INTERVAL '1 day'),
                v_ev.all_day, v_ev.timezone, v_ev.location, v_ev.location_address, v_ev.building, v_ev.room,
                v_ev.meeting_url, v_ev.meeting_provider, v_ev.color_hex, v_ev.organizer_id, v_ev.partner_id,
                v_ev.audience_type, v_ev.target_roles, v_ev.target_classes, v_ev.target_class_sections, v_ev.target_user_ids,
                v_ev.resources, v_ev.reminders, NULL, FALSE,
                v_master_id, p_target_date, 'override',
                v_reason, NOW(), v_uid, v_ev.metadata
            );
        ELSE
            UPDATE public.platform_calendar_events
            SET status = 'cancelled', cancellation_reason = v_reason, cancelled_at = NOW(), cancelled_by = v_uid, updated_at = NOW()
            WHERE id = v_ov_id;
        END IF;
        RETURN jsonb_build_object('success', TRUE, 'data', jsonb_build_object('id', v_ov_id::text, 'status', 'cancelled', 'cancellation_reason', v_reason));
    ELSIF v_scope = 'following_events' AND p_target_date IS NOT NULL THEN
        SELECT (start_at AT TIME ZONE COALESCE(NULLIF(TRIM(timezone), ''), 'Asia/Kolkata'))::DATE
        INTO v_master_local_date
        FROM public.platform_calendar_events WHERE id = v_master_id;
        IF p_target_date > v_master_local_date THEN
            v_split_end := TO_CHAR(p_target_date - 1, 'YYYY-MM-DD');
            UPDATE public.platform_calendar_events
            SET recurrence = COALESCE(recurrence, '{}'::jsonb) || jsonb_build_object('end_type', 'until_date', 'end_date', v_split_end),
                updated_at = NOW()
            WHERE id = v_master_id;
            UPDATE public.platform_calendar_events
            SET status = 'cancelled', cancellation_reason = v_reason, cancelled_at = NOW(), cancelled_by = v_uid, updated_at = NOW()
            WHERE recurring_parent_id = v_master_id AND original_instance_date >= p_target_date AND deleted_at IS NULL;
            RETURN jsonb_build_object('success', TRUE, 'data', jsonb_build_object('id', v_master_id::text, 'status', 'cancelled'));
        END IF;
    END IF;

    UPDATE public.platform_calendar_events
    SET status = 'cancelled',
        cancellation_reason = v_reason,
        cancelled_at = NOW(),
        cancelled_by = v_uid,
        updated_at = NOW()
    WHERE (id = v_master_id OR recurring_parent_id = v_master_id)
      AND deleted_at IS NULL
      AND (p_is_root = TRUE OR partner_id = p_partner_id);

    RETURN jsonb_build_object('success', TRUE, 'data', jsonb_build_object('id', v_master_id::text, 'status', 'cancelled', 'cancellation_reason', v_reason));
END;
$$;


-- 9. Partner schedule revision history & availability SPs
CREATE OR REPLACE FUNCTION public.fn_compat_get_schedule_history(
    p_schedule_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id::text,
        'schedule_id', r.schedule_id::text,
        'version', r.version,
        'action', r.action,
        'changed_by', r.changed_by::text,
        'full_name', COALESCE(r.changed_by_name, pu.full_name, 'Partner User'),
        'email', pu.email,
        'summary', r.summary,
        'created_at', r.created_at
    ) ORDER BY r.version DESC), '[]'::jsonb)
    FROM public.platform_calendar_revisions r
    JOIN public.platform_calendar_events e ON e.id = r.schedule_id
    LEFT JOIN public.platform_users pu ON pu.id = r.changed_by
    WHERE r.schedule_id = p_schedule_id
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND e.partner_id = p_partner_id));
$$;
