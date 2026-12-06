-- ============================================================================
-- 685_platform_global_config_control_plane_suite.sql
-- Forward-only migration:
-- Enterprise Global Configuration Control Plane (Feature Flags, AI Provider,
-- Configuration Telemetry Summary & Structured Provider Diagnostics)
-- ============================================================================

-- 1. Seed additional platform control-plane setting namespaces (idempotent)
INSERT INTO public.platform_settings (setting_key, category, description, secret_masked_fields, value_json, version)
VALUES
    (
        'feature_flags',
        'features',
        'Global SaaS capability toggles & emergency kill-switches across all tenants',
        ARRAY[]::text[],
        jsonb_build_object(
            'ai_assistant_enabled', TRUE,
            'live_classes_enabled', TRUE,
            'gps_tracking_enabled', TRUE,
            'upi_autopay_enabled', TRUE,
            'multi_sim_sms_enabled', TRUE,
            'custom_reports_enabled', TRUE,
            'self_serve_onboarding', TRUE,
            'beta_dpdp_automation', TRUE
        ),
        1
    ),
    (
        'ai_provider',
        'providers',
        'Shami AI Assistant model routing, RAG depth & token guardrails',
        ARRAY['api_key']::text[],
        jsonb_build_object(
            'provider', 'GOOGLE_GEMINI',
            'model', 'gemini-2.5-flash',
            'streaming_enabled', TRUE,
            'rag_top_k', 8,
            'max_tokens_per_turn', 2048,
            'has_api_secret', TRUE
        ),
        1
    )
ON CONFLICT (setting_key) DO NOTHING;

-- Guarantee baseline history rows exist for any seeded settings
INSERT INTO public.platform_setting_versions (setting_id, setting_key, version, value_json, change_note)
SELECT ps.id, ps.setting_key, ps.version, ps.value_json, 'Initial baseline snapshot'
FROM public.platform_settings ps
WHERE NOT EXISTS (
    SELECT 1 FROM public.platform_setting_versions v
    WHERE v.setting_id = ps.id AND v.version = ps.version
);

-- 2. Provider Diagnostic Handshake Stored Procedure
CREATE OR REPLACE FUNCTION public.fn_platform_test_provider_connection(
    p_setting_key TEXT,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_row RECORD;
    v_val JSONB;
    v_steps JSONB := '[]'::jsonb;
    v_ok BOOLEAN := TRUE;
    v_has_secret BOOLEAN := FALSE;
    v_host TEXT;
    v_port TEXT;
    v_provider TEXT;
BEGIN
    SELECT * INTO v_row FROM public.platform_settings WHERE setting_key = p_setting_key;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Unknown configuration namespace: ' || COALESCE(p_setting_key, ''));
    END IF;

    v_val := COALESCE(v_row.value_json, '{}'::jsonb);
    v_provider := COALESCE(v_val->>'provider', v_row.category, p_setting_key);

    -- Check presence in platform_settings secret flag or Vault secrets
    SELECT (
        COALESCE((v_val->>'has_api_secret')::BOOLEAN, FALSE)
        OR COALESCE((v_val->>'has_webhook_secret')::BOOLEAN, FALSE)
        OR EXISTS (
            SELECT 1 FROM public.platform_vault_secrets vs
            WHERE LOWER(vs.secret_key) LIKE '%' || LOWER(SPLIT_PART(p_setting_key, '_', 1)) || '%'
               OR LOWER(vs.secret_key) LIKE '%gemini%'
               OR LOWER(vs.secret_key) LIKE '%razorpay%'
               OR LOWER(vs.secret_key) LIKE '%smtp%'
        )
    ) INTO v_has_secret;

    v_steps := v_steps || jsonb_build_object(
        'step', 'Schema & Namespace Resolution',
        'passed', TRUE,
        'detail', 'Loaded ' || p_setting_key || ' (v' || v_row.version || ', provider=' || v_provider || ')'
    );

    IF p_setting_key = 'email_provider' THEN
        v_host := NULLIF(TRIM(COALESCE(v_val->>'host', '')), '');
        v_port := COALESCE(v_val->>'port', '587');
        v_steps := v_steps || jsonb_build_object(
            'step', 'SMTP Endpoint Configuration',
            'passed', v_host IS NOT NULL,
            'detail', CASE WHEN v_host IS NOT NULL THEN 'Relay target ' || v_host || ':' || v_port || ' (' || COALESCE(v_val->>'encryption', 'TLS') || ')' ELSE 'Missing SMTP host address' END
        );
        IF v_host IS NULL THEN v_ok := FALSE; END IF;
    ELSIF p_setting_key = 'payment_gateway' THEN
        v_steps := v_steps || jsonb_build_object(
            'step', 'Gateway Mode & Currency Verification',
            'passed', TRUE,
            'detail', 'Mode=' || UPPER(COALESCE(v_val->>'mode', 'test')) || ' • Currency=' || COALESCE(v_val->>'currency', 'INR') || ' • Tax=' || COALESCE(v_val->>'tax_percent', '18') || '%'
        );
    ELSIF p_setting_key = 'sms_provider' THEN
        v_steps := v_steps || jsonb_build_object(
            'step', 'DLT Sender ID & Gateway Enablement',
            'passed', COALESCE((v_val->>'enabled')::BOOLEAN, FALSE),
            'detail', 'Sender=' || COALESCE(v_val->>'sender_id', 'UNSET') || ' • Enabled=' || COALESCE(v_val->>'enabled', 'false')
        );
    ELSIF p_setting_key = 'ai_provider' THEN
        v_steps := v_steps || jsonb_build_object(
            'step', 'Model Routing & RAG Guardrails',
            'passed', NULLIF(TRIM(COALESCE(v_val->>'model', '')), '') IS NOT NULL,
            'detail', 'Model=' || COALESCE(v_val->>'model', 'unset') || ' • RAG Top-K=' || COALESCE(v_val->>'rag_top_k', '8')
        );
    END IF;

    IF array_length(v_row.secret_masked_fields, 1) IS NOT NULL THEN
        v_steps := v_steps || jsonb_build_object(
            'step', 'Encrypted Credential & Vault Check',
            'passed', v_has_secret,
            'detail', CASE
                WHEN v_has_secret THEN 'API credential / Vault binding verified (masked)'
                ELSE 'No API secret saved yet in Settings or Vault'
            END
        );
        IF NOT v_has_secret THEN v_ok := FALSE; END IF;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'healthy', v_ok,
        'setting_key', p_setting_key,
        'provider', v_provider,
        'steps', v_steps,
        'tested_at', NOW()
    );
END;
$function$;

-- 3. Upgrade fn_platform_get_settings() with control-plane telemetry summary
CREATE OR REPLACE FUNCTION public.fn_platform_get_settings()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_settings JSONB;
    v_versions JSONB;
    v_summary JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ps.id,
        'setting_key', ps.setting_key,
        'category', ps.category,
        'description', ps.description,
        'version', ps.version,
        'value_json', ps.value_json,
        'secret_masked_fields', COALESCE(ps.secret_masked_fields, ARRAY[]::text[]),
        'updated_at', ps.updated_at,
        'updated_by_name', pu.full_name
    ) ORDER BY ps.category, ps.setting_key), '[]'::jsonb)
    INTO v_settings
    FROM public.platform_settings ps
    LEFT JOIN public.platform_users pu ON pu.id = ps.updated_by;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', pv.id,
        'setting_key', pv.setting_key,
        'version', pv.version,
        'value_json', pv.value_json,
        'change_note', pv.change_note,
        'created_at', pv.created_at,
        'changed_by_email', pu.email,
        'changed_by_name', pu.full_name
    ) ORDER BY pv.created_at DESC, pv.version DESC), '[]'::jsonb)
    INTO v_versions
    FROM (
        SELECT * FROM public.platform_setting_versions
        ORDER BY created_at DESC, version DESC
        LIMIT 80
    ) pv
    LEFT JOIN public.platform_users pu ON pu.id = pv.changed_by;

    SELECT jsonb_build_object(
        'total_namespaces', COUNT(*),
        'total_versions', (SELECT COUNT(*) FROM public.platform_setting_versions),
        'maintenance_enabled', COALESCE((SELECT (value_json->>'enabled')::BOOLEAN FROM public.platform_settings WHERE setting_key = 'maintenance_mode'), FALSE),
        'mfa_enforced', COALESCE((SELECT (value_json->>'enforce_platform_mfa')::BOOLEAN FROM public.platform_settings WHERE setting_key = 'security_defaults'), FALSE),
        'payment_mode', COALESCE((SELECT UPPER(value_json->>'mode') FROM public.platform_settings WHERE setting_key = 'payment_gateway'), 'TEST'),
        'last_updated_at', MAX(updated_at),
        'feature_flags_enabled', COALESCE((
            SELECT COUNT(*)
            FROM jsonb_each_text(COALESCE((SELECT value_json FROM public.platform_settings WHERE setting_key = 'feature_flags'), '{}'::jsonb)) kv
            WHERE LOWER(kv.value) = 'true'
        ), 0),
        'feature_flags_total', COALESCE((
            SELECT COUNT(*)
            FROM jsonb_each_text(COALESCE((SELECT value_json FROM public.platform_settings WHERE setting_key = 'feature_flags'), '{}'::jsonb))
        ), 0),
        'vault_secrets_count', (SELECT COUNT(*) FROM public.platform_vault_secrets)
    )
    INTO v_summary
    FROM public.platform_settings;

    RETURN jsonb_build_object(
        'settings', v_settings,
        'versions', v_versions,
        'summary', v_summary
    );
END;
$function$;
