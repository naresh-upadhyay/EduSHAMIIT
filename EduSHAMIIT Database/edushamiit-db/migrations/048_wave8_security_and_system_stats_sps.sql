-- Migration 048: Wave 8 Stored Procedures (EduSHAMIIT Backend)
-- Eliminates remaining hot/leaking raw psycopg2.connect() calls in auth, system_config, and audit logging.

CREATE OR REPLACE FUNCTION public.fn_system_config_get_security_settings(
    p_institute_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_settings JSONB;
BEGIN
    IF p_institute_id IS NOT NULL THEN
        SELECT security_settings INTO v_settings
        FROM public.system_configurations
        WHERE institute_id = p_institute_id
        LIMIT 1;
        IF v_settings IS NOT NULL THEN
            RETURN v_settings;
        END IF;
    END IF;

    SELECT security_settings INTO v_settings
    FROM public.system_configurations
    WHERE institute_id IS NULL
    LIMIT 1;

    RETURN v_settings;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_system_config_get_db_stats(
    p_institute_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_bytes BIGINT := 0;
    v_sessions INT := 0;
BEGIN
    SELECT pg_database_size(current_database()) INTO v_bytes;

    IF p_institute_id IS NOT NULL THEN
        SELECT COUNT(*)::int INTO v_sessions
        FROM public.user_active_sessions uas
        JOIN public.profiles p ON p.id = uas.user_id
        WHERE p.institute_id = p_institute_id AND uas.expires_at > NOW();
    ELSE
        SELECT COUNT(*)::int INTO v_sessions FROM auth.sessions;
    END IF;

    RETURN jsonb_build_object(
        'db_size_gb', ROUND((COALESCE(v_bytes, 0)::numeric / (1024 * 1024 * 1024)), 4)::float,
        'active_sessions', COALESCE(v_sessions, 0)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_system_config_write_audit(
    p_institute_id UUID,
    p_user_id UUID,
    p_user_email TEXT,
    p_event_type TEXT,
    p_resource_id TEXT,
    p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO public.audit_logs (
        institute_id, user_id, user_email, event_type, module, action,
        resource, resource_type, status, changes
    ) VALUES (
        p_institute_id, p_user_id, p_user_email, p_event_type, 'SYSTEM_CONFIG', p_event_type,
        p_resource_id, 'system_configuration', 'Success', COALESCE(p_metadata, '{}'::jsonb)
    );
END;
$$;
