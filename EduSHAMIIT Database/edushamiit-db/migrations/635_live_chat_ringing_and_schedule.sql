-- ============================================================================
-- Migration 635: Live Chat Agent Ringing, 5-Min Timeout & Working Hours / Holidays
-- ============================================================================
BEGIN;

ALTER TABLE public.live_chat_conversations
    ADD COLUMN IF NOT EXISTS ring_status VARCHAR(30) NOT NULL DEFAULT 'NONE',
    ADD COLUMN IF NOT EXISTS ring_started_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS ring_expires_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS ring_target_agent_ids UUID[] NOT NULL DEFAULT ARRAY[]::UUID[];

CREATE INDEX IF NOT EXISTS idx_lc_conv_ring_active
    ON public.live_chat_conversations (school_id, ring_status, ring_expires_at)
    WHERE ring_status = 'RINGING';

-- Seed default timing/holiday schedule & 5-minute (300s) ring timeout in live_chat_configs
DO $$
DECLARE
    v_default_schedule JSONB := jsonb_build_object(
        'timezone', 'Asia/Kolkata',
        'working_days', jsonb_build_object(
            'mon', jsonb_build_object('enabled', TRUE, 'start', '09:00', 'end', '18:00'),
            'tue', jsonb_build_object('enabled', TRUE, 'start', '09:00', 'end', '18:00'),
            'wed', jsonb_build_object('enabled', TRUE, 'start', '09:00', 'end', '18:00'),
            'thu', jsonb_build_object('enabled', TRUE, 'start', '09:00', 'end', '18:00'),
            'fri', jsonb_build_object('enabled', TRUE, 'start', '09:00', 'end', '18:00'),
            'sat', jsonb_build_object('enabled', TRUE, 'start', '09:00', 'end', '15:00'),
            'sun', jsonb_build_object('enabled', FALSE, 'start', '09:00', 'end', '18:00')
        ),
        'holidays', '[]'::jsonb,
        'holiday_message', 'Today is a scheduled holiday for our support team. EduAI Assistant is here 24/7 to help you, or you may submit an enquiry!',
        'off_hours_message', 'Our live support agents are currently outside working hours. EduAI Assistant is available 24/7 to assist you right now!'
    );
BEGIN
    UPDATE public.live_chat_configs
    SET draft_config = jsonb_set(
            jsonb_set(
                jsonb_set(
                    draft_config,
                    '{operations,ring_timeout_seconds}',
                    COALESCE(draft_config->'operations'->'ring_timeout_seconds', '300'::jsonb),
                    TRUE
                ),
                '{operations,ring_all_selected_agents}',
                COALESCE(draft_config->'operations'->'ring_all_selected_agents', 'true'::jsonb),
                TRUE
            ),
            '{operations,schedule}',
            COALESCE(draft_config->'operations'->'schedule', v_default_schedule),
            TRUE
        ),
        published_config = jsonb_set(
            jsonb_set(
                jsonb_set(
                    published_config,
                    '{operations,ring_timeout_seconds}',
                    COALESCE(published_config->'operations'->'ring_timeout_seconds', '300'::jsonb),
                    TRUE
                ),
                '{operations,ring_all_selected_agents}',
                COALESCE(published_config->'operations'->'ring_all_selected_agents', 'true'::jsonb),
                TRUE
            ),
            '{operations,schedule}',
            COALESCE(published_config->'operations'->'schedule', v_default_schedule),
            TRUE
        ),
        updated_at = NOW();
END $$;

COMMIT;
