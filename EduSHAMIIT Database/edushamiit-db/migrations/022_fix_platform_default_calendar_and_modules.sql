-- 022_fix_platform_default_calendar_and_modules.sql
-- Ensure fn_platform_compat_cal_list_calendars provisions a default platform calendar
-- automatically on fresh databases when none exist yet.

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_list_calendars(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE v_items JSONB;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.platform_calendars WHERE deleted_at IS NULL) THEN
        INSERT INTO public.platform_calendars (
            name, description, color, type, is_system, is_default, owner_id, visibility
        )
        VALUES (
            'Platform Operations Calendar',
            'Default shared operations calendar for platform schedules & milestones',
            '#10B981',
            'organization',
            TRUE,
            TRUE,
            p_user_id,
            'public'
        );
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id,
        'institute_id', '',
        'name', c.name,
        'description', c.description,
        'color', c.color,
        'type', c.type,
        'is_system', c.is_system,
        'is_default', c.is_default,
        'is_archived', c.is_archived,
        'owner_id', COALESCE(c.owner_id, p_user_id),
        'visibility', c.visibility,
        'user_permission', 'manage_calendar',
        'event_count', (SELECT COUNT(*) FROM public.platform_calendar_events e WHERE e.calendar_id = c.id AND e.deleted_at IS NULL)
    ) ORDER BY c.is_default DESC, c.is_system DESC, c.name ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_calendars c
    WHERE c.deleted_at IS NULL;

    RETURN v_items;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.fn_platform_compat_cal_list_calendars(uuid) TO anon, authenticated, service_role;
