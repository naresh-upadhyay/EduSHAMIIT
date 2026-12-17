-- ============================================================================
-- Migration 027: Full Platform Compat Parity (Calendar Delete/Update/RSVP/Comments,
-- Users Manager Linkage, Work Management Retrospectives/Capacity/Teams/Links)
-- ============================================================================
SET search_path TO public, auth, extensions;

-- 1. Calendar comments & RSVPs for platform_calendar_events
CREATE TABLE IF NOT EXISTS public.platform_calendar_event_comments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    schedule_id UUID NOT NULL REFERENCES public.platform_calendar_events(id) ON DELETE CASCADE,
    user_id UUID,
    user_name TEXT DEFAULT 'Platform User',
    comment_text TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_plat_cal_ev_comments_sched ON public.platform_calendar_event_comments(schedule_id, created_at);

CREATE TABLE IF NOT EXISTS public.platform_calendar_rsvps (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    schedule_id UUID NOT NULL REFERENCES public.platform_calendar_events(id) ON DELETE CASCADE,
    user_id UUID NOT NULL,
    user_name TEXT DEFAULT 'Platform User',
    status TEXT NOT NULL DEFAULT 'pending',
    decline_reason TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (schedule_id, user_id)
);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_update_calendar(
    p_calendar_id UUID,
    p_payload JSONB,
    p_user_id UUID
) RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row RECORD;
BEGIN
    UPDATE public.platform_calendars
    SET name = COALESCE(NULLIF(TRIM(p_payload->>'name'), ''), name),
        description = COALESCE(p_payload->>'description', description),
        color = COALESCE(NULLIF(TRIM(p_payload->>'color'), ''), color),
        type = COALESCE(NULLIF(TRIM(p_payload->>'type'), ''), type),
        visibility = COALESCE(NULLIF(TRIM(p_payload->>'visibility'), ''), visibility),
        is_archived = COALESCE((p_payload->>'is_archived')::BOOLEAN, is_archived)
    WHERE id = p_calendar_id AND deleted_at IS NULL
    RETURNING * INTO v_row;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'CALENDAR_NOT_FOUND', 'error', 'Calendar not found');
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'id', v_row.id,
            'name', v_row.name,
            'description', v_row.description,
            'color', v_row.color,
            'type', v_row.type,
            'visibility', v_row.visibility,
            'is_archived', v_row.is_archived,
            'is_system', v_row.is_system,
            'is_default', v_row.is_default
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_delete_calendar(
    p_calendar_id UUID,
    p_user_id UUID DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_cal RECORD;
    v_deleted_events INT := 0;
BEGIN
    SELECT id, name, is_system, is_default
    INTO v_cal
    FROM public.platform_calendars
    WHERE id = p_calendar_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'CALENDAR_NOT_FOUND', 'error', 'Calendar not found');
    END IF;

    IF COALESCE(v_cal.is_system, FALSE) OR COALESCE(v_cal.is_default, FALSE) THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'System or default calendars cannot be deleted.');
    END IF;

    IF to_regclass('public.live_classes') IS NOT NULL THEN
        DELETE FROM public.live_classes
        WHERE schedule_id IN (
            SELECT id FROM public.platform_calendar_events
            WHERE calendar_id = p_calendar_id AND deleted_at IS NULL
        )
        AND COALESCE(is_live, FALSE) = FALSE;
    END IF;

    WITH del_ev AS (
        UPDATE public.platform_calendar_events
        SET deleted_at = NOW(), updated_at = NOW()
        WHERE calendar_id = p_calendar_id AND deleted_at IS NULL
        RETURNING 1
    )
    SELECT COUNT(*)::INT INTO v_deleted_events FROM del_ev;

    UPDATE public.platform_calendars
    SET deleted_at = NOW()
    WHERE id = p_calendar_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'id', p_calendar_id,
        'name', v_cal.name,
        'deleted_events', v_deleted_events,
        'message', 'Calendar deleted successfully.'
    );
END;
$$;

-- 2. Manager linkage table (avoids altering supabase_admin-owned platform_users)
CREATE TABLE IF NOT EXISTS public.platform_user_managers (
    user_id UUID PRIMARY KEY,
    manager_id UUID NOT NULL,
    updated_by UUID,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 3. Platform Work Management full parity tables
CREATE TABLE IF NOT EXISTS public.platform_work_item_links (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_item_id UUID NOT NULL REFERENCES public.platform_work_items(id) ON DELETE CASCADE,
    target_item_id UUID NOT NULL REFERENCES public.platform_work_items(id) ON DELETE CASCADE,
    link_type TEXT NOT NULL DEFAULT 'relates_to',
    notes TEXT,
    created_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (source_item_id, target_item_id, link_type)
);

CREATE TABLE IF NOT EXISTS public.platform_work_attachments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    work_item_id UUID NOT NULL REFERENCES public.platform_work_items(id) ON DELETE CASCADE,
    file_name TEXT NOT NULL,
    file_url TEXT NOT NULL,
    file_size BIGINT DEFAULT 0,
    mime_type TEXT DEFAULT 'application/octet-stream',
    uploaded_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_work_team_members (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    team_id UUID NOT NULL REFERENCES public.platform_work_teams(id) ON DELETE CASCADE,
    user_id UUID NOT NULL,
    role TEXT DEFAULT 'member',
    capacity_hours_per_day NUMERIC DEFAULT 8,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (team_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.platform_work_sprint_members (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sprint_id UUID NOT NULL REFERENCES public.platform_work_sprints(id) ON DELETE CASCADE,
    user_id UUID NOT NULL,
    role TEXT DEFAULT 'contributor',
    capacity_hours NUMERIC DEFAULT 40,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (sprint_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.platform_work_sprint_blockers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sprint_id UUID NOT NULL REFERENCES public.platform_work_sprints(id) ON DELETE CASCADE,
    work_item_id UUID,
    title TEXT NOT NULL,
    description TEXT,
    severity TEXT DEFAULT 'medium',
    status TEXT DEFAULT 'open',
    owner_id UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_work_sprint_availability (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sprint_id UUID NOT NULL REFERENCES public.platform_work_sprints(id) ON DELETE CASCADE,
    user_id UUID,
    date DATE,
    available_hours NUMERIC DEFAULT 8,
    reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_work_sprint_retrospectives (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sprint_id UUID NOT NULL UNIQUE REFERENCES public.platform_work_sprints(id) ON DELETE CASCADE,
    status TEXT NOT NULL DEFAULT 'draft',
    template TEXT DEFAULT 'mad_sad_glad',
    notes TEXT,
    started_at TIMESTAMPTZ,
    closed_at TIMESTAMPTZ,
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_work_retro_entries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sprint_id UUID NOT NULL REFERENCES public.platform_work_sprints(id) ON DELETE CASCADE,
    category TEXT NOT NULL DEFAULT 'went_well',
    content TEXT NOT NULL,
    votes INT NOT NULL DEFAULT 0,
    voter_ids UUID[] DEFAULT '{}'::UUID[],
    author_id UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_work_retro_comments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    entry_id UUID NOT NULL REFERENCES public.platform_work_retro_entries(id) ON DELETE CASCADE,
    author_id UUID,
    content TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_work_retro_action_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sprint_id UUID NOT NULL REFERENCES public.platform_work_sprints(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    description TEXT,
    status TEXT NOT NULL DEFAULT 'open',
    owner_id UUID,
    linked_work_item_id UUID,
    due_date DATE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_work_retro_feedback (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sprint_id UUID NOT NULL REFERENCES public.platform_work_sprints(id) ON DELETE CASCADE,
    rating INT DEFAULT 5,
    comment TEXT,
    author_id UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
