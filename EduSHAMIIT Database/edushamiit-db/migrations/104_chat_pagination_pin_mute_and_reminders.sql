-- 104_chat_pagination_pin_mute_and_reminders.sql
-- Adds server-side conversation pin/mute arrays on profiles and per-event reminder_minutes on schedules.

BEGIN;

ALTER TABLE IF EXISTS public.schedules
    ADD COLUMN IF NOT EXISTS reminder_minutes INT;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM information_schema.tables
        WHERE table_schema = 'public' AND table_name = 'platform_calendar_events'
    ) THEN
        ALTER TABLE public.platform_calendar_events
            ADD COLUMN IF NOT EXISTS reminder_minutes INT;
    END IF;
END $$;

ALTER TABLE IF EXISTS public.profiles
    ADD COLUMN IF NOT EXISTS pinned_conversations TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
    ADD COLUMN IF NOT EXISTS muted_conversations TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[];

INSERT INTO public.schema_migrations (version)
VALUES ('104_chat_pagination_pin_mute_and_reminders.sql')
ON CONFLICT (version) DO NOTHING;

COMMIT;
