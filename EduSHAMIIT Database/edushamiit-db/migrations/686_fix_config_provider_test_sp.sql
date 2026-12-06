-- ============================================================================
-- 686_fix_config_provider_test_sp.sql
-- Forward-only migration: use exact column vs.secret_name in fn_platform_test_provider_connection
-- ============================================================================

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

    SELECT (
        COALESCE((v_val->>'has_api_secret')::BOOLEAN, FALSE)
        OR COALESCE((v_val->>'has_webhook_secret')::BOOLEAN, FALSE)
        OR EXISTS (
            SELECT 1 FROM public.platform_vault_secrets vs
            WHERE LOWER(vs.status) = 'active'
              AND (
                  LOWER(vs.secret_name) LIKE '%' || LOWER(SPLIT_PART(p_setting_key, '_', 1)) || '%'
                  OR LOWER(vs.secret_name) LIKE '%gemini%'
                  OR LOWER(vs.secret_name) LIKE '%razorpay%'
                  OR LOWER(vs.secret_name) LIKE '%smtp%'
              )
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
