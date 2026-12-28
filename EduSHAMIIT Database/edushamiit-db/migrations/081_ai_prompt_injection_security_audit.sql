-- Migration 081: AI Prompt Injection & Tool Calling Security Telemetry Table + Stored Procedure
-- Supports Admin, Teacher, Student, Parent, and Public Support Assistant security auditing.

CREATE TABLE IF NOT EXISTS public.ai_security_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NULL,
    user_id UUID NULL,
    portal_scope TEXT NOT NULL DEFAULT 'admin',
    event_type TEXT NOT NULL,
    severity TEXT NOT NULL DEFAULT 'medium' CHECK (severity IN ('low', 'medium', 'high', 'critical')),
    tool_name TEXT NULL,
    blocked BOOLEAN NOT NULL DEFAULT TRUE,
    reason TEXT NOT NULL,
    payload_excerpt TEXT NULL,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ai_security_events_inst_created
    ON public.ai_security_events (institute_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_ai_security_events_type_sev
    ON public.ai_security_events (event_type, severity, created_at DESC);

ALTER TABLE public.ai_security_events ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'ai_security_events' AND policyname = 'sr_all_ai_security_events'
    ) THEN
        CREATE POLICY sr_all_ai_security_events
            ON public.ai_security_events
            FOR ALL TO service_role
            USING (TRUE) WITH CHECK (TRUE);
    END IF;
END $$;

CREATE OR REPLACE FUNCTION public.fn_ai_log_security_event(
    p_institute_id UUID DEFAULT NULL,
    p_user_id UUID DEFAULT NULL,
    p_portal_scope TEXT DEFAULT 'admin',
    p_event_type TEXT DEFAULT 'prompt_injection_blocked',
    p_severity TEXT DEFAULT 'high',
    p_tool_name TEXT DEFAULT NULL,
    p_blocked BOOLEAN DEFAULT TRUE,
    p_reason TEXT DEFAULT '',
    p_payload_excerpt TEXT DEFAULT NULL,
    p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
DECLARE
    v_id UUID;
    v_sev TEXT := CASE WHEN LOWER(COALESCE(p_severity, '')) IN ('low', 'medium', 'high', 'critical') THEN LOWER(p_severity) ELSE 'medium' END;
BEGIN
    INSERT INTO public.ai_security_events (
        institute_id, user_id, portal_scope, event_type, severity,
        tool_name, blocked, reason, payload_excerpt, metadata
    ) VALUES (
        p_institute_id,
        p_user_id,
        COALESCE(NULLIF(BTRIM(p_portal_scope), ''), 'admin'),
        COALESCE(NULLIF(BTRIM(p_event_type), ''), 'prompt_injection_blocked'),
        v_sev,
        NULLIF(BTRIM(COALESCE(p_tool_name, '')), ''),
        COALESCE(p_blocked, TRUE),
        LEFT(COALESCE(p_reason, 'Security policy triggered'), 500),
        LEFT(COALESCE(p_payload_excerpt, ''), 400),
        COALESCE(p_metadata, '{}'::jsonb)
    )
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('logged', TRUE, 'id', v_id::text);
END;
$fn$;
