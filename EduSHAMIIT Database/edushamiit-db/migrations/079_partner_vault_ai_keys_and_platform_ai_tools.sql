-- Migration 079: Partner Vault AI Provider Credentials & Tenant-Isolated Permission-Gated AI Tool SPs
-- 100% Stored-Procedure driven; zero direct SQL required in FastAPI handlers or AI tools.

DO $$
DECLARE
    v_path_key_id UUID;
    v_tpl_key_id  UUID;
BEGIN
    -- 1. Ensure AI secret paths exist in VAULT_SECRET_PATH lookup
    SELECT id INTO v_path_key_id
    FROM public.platform_lookup_keys
    WHERE key_code = 'VAULT_SECRET_PATH'
    LIMIT 1;

    IF v_path_key_id IS NOT NULL THEN
        INSERT INTO public.platform_lookup_values
            (lookup_key_id, value_code, value_name, description, sort_order, status)
        VALUES
            (v_path_key_id, 'ai', 'ai', 'AI Providers Root Folder', 100, 'ACTIVE'),
            (v_path_key_id, 'ai/grok', 'ai/grok', 'xAI Grok API Credentials', 101, 'ACTIVE'),
            (v_path_key_id, 'ai/gemini', 'ai/gemini', 'Google Gemini API Credentials', 102, 'ACTIVE'),
            (v_path_key_id, 'ai/groq', 'ai/groq', 'Groq Cloud API Credentials', 103, 'ACTIVE'),
            (v_path_key_id, 'ai/openai', 'ai/openai', 'OpenAI API Credentials', 104, 'ACTIVE'),
            (v_path_key_id, 'ai/openrouter', 'ai/openrouter', 'OpenRouter API Credentials', 105, 'ACTIVE'),
            (v_path_key_id, 'ai/cloudflare', 'ai/cloudflare', 'Cloudflare Workers AI Credentials', 106, 'ACTIVE')
        ON CONFLICT (lookup_key_id, value_code) DO NOTHING;
    END IF;

    -- 2. Register AI_PROVIDER_TEMPLATE lookup key & canonical provider slots
    IF NOT EXISTS (
        SELECT 1 FROM public.platform_lookup_keys
        WHERE partner_id IS NULL AND UPPER(key_code) = 'AI_PROVIDER_TEMPLATE'
    ) THEN
        INSERT INTO public.platform_lookup_keys
            (key_code, key_name, description, is_system, status, partner_id)
        VALUES
            ('AI_PROVIDER_TEMPLATE', 'AI Provider Vault Templates', 'Canonical AI provider secret keys supported by Partners & Admin Vaults', TRUE, 'ACTIVE', NULL);
    END IF;

    SELECT id INTO v_tpl_key_id
    FROM public.platform_lookup_keys
    WHERE partner_id IS NULL AND UPPER(key_code) = 'AI_PROVIDER_TEMPLATE'
    LIMIT 1;

    IF v_tpl_key_id IS NOT NULL THEN
        INSERT INTO public.platform_lookup_values
            (lookup_key_id, value_code, value_name, description, sort_order, status)
        VALUES
            (v_tpl_key_id, 'XAI_API_KEY', 'Grok (xAI) API Key', 'xAI Grok API key (xai-...)', 1, 'ACTIVE'),
            (v_tpl_key_id, 'GEMINI_API_KEY', 'Google Gemini API Key', 'Google Gemini API key (AIza...)', 2, 'ACTIVE'),
            (v_tpl_key_id, 'GROQ_API_KEY', 'Groq Cloud API Key', 'Groq fast inference API key (gsk_...)', 3, 'ACTIVE'),
            (v_tpl_key_id, 'OPENAI_API_KEY', 'OpenAI API Key', 'OpenAI API key (sk-...)', 4, 'ACTIVE'),
            (v_tpl_key_id, 'OPENROUTER_API_KEY', 'OpenRouter API Key', 'OpenRouter multi-model key (sk-or-...)', 5, 'ACTIVE'),
            (v_tpl_key_id, 'CLOUDFLARE_API_KEY', 'Cloudflare Workers AI Token', 'Cloudflare Workers AI bearer token', 6, 'ACTIVE'),
            (v_tpl_key_id, 'CLOUDFLARE_ACCOUNT_ID', 'Cloudflare Account ID', 'Cloudflare Account identifier for Workers AI', 7, 'ACTIVE'),
            (v_tpl_key_id, 'AI_PROVIDER_PRIORITY', 'AI Provider Priority Order', 'Comma-separated failover order: grok,gemini,groq,openai,cloudflare,openrouter', 8, 'ACTIVE'),
            (v_tpl_key_id, 'GROK_MODEL', 'Grok Model Override', 'Default xAI model (e.g. grok-3-mini, grok-3)', 9, 'ACTIVE'),
            (v_tpl_key_id, 'GEMINI_MODEL', 'Gemini Model Override', 'Default Gemini model (e.g. gemini-2.5-flash)', 10, 'ACTIVE')
        ON CONFLICT (lookup_key_id, value_code) DO NOTHING;
    END IF;
END $$;


-- ============================================================================
-- 3. Tenant-Isolated Vault AI Provider Catalog (Masked Metadata Only)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_get_ai_provider_catalog(
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE,
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'vault', 'extensions', 'pg_catalog'
AS $fn$
DECLARE
    v_catalog JSONB := '[]'::jsonb;
    v_specs   JSONB := '[
        {"provider_key":"grok","label":"Grok (xAI)","secret_name":"XAI_API_KEY","alias_names":["GROK_API_KEY"],"secret_path":"ai/grok","secret_type":"api_key","placeholder":"xai-...","description":"xAI Grok API key for AI Assistant & Copilot"},
        {"provider_key":"gemini","label":"Google Gemini","secret_name":"GEMINI_API_KEY","alias_names":["GOOGLE_API_KEY"],"secret_path":"ai/gemini","secret_type":"api_key","placeholder":"AIza...","description":"Google Gemini API key for AI chat & multimodal tasks"},
        {"provider_key":"groq","label":"Groq Cloud","secret_name":"GROQ_API_KEY","alias_names":[],"secret_path":"ai/groq","secret_type":"api_key","placeholder":"gsk_...","description":"Groq ultra-fast LPU inference API key"},
        {"provider_key":"openai","label":"OpenAI","secret_name":"OPENAI_API_KEY","alias_names":[],"secret_path":"ai/openai","secret_type":"api_key","placeholder":"sk-...","description":"OpenAI GPT API key"},
        {"provider_key":"openrouter","label":"OpenRouter","secret_name":"OPENROUTER_API_KEY","alias_names":[],"secret_path":"ai/openrouter","secret_type":"api_key","placeholder":"sk-or-v1-...","description":"OpenRouter multi-model fallback gateway key"},
        {"provider_key":"cloudflare","label":"Cloudflare Workers AI","secret_name":"CLOUDFLARE_API_KEY","alias_names":[],"secret_path":"ai/cloudflare","secret_type":"api_key","placeholder":"cf_token...","description":"Cloudflare Workers AI API token"},
        {"provider_key":"cloudflare_account","label":"Cloudflare Account ID","secret_name":"CLOUDFLARE_ACCOUNT_ID","alias_names":[],"secret_path":"ai/cloudflare","secret_type":"other","placeholder":"32-char Account ID","description":"Cloudflare Account ID required for Workers AI"},
        {"provider_key":"priority","label":"AI Provider Priority","secret_name":"AI_PROVIDER_PRIORITY","alias_names":[],"secret_path":"ai","secret_type":"other","placeholder":"grok,gemini,groq,openai,openrouter","description":"Custom provider failover order (comma-separated)"},
        {"provider_key":"grok_model","label":"Grok Model Name","secret_name":"GROK_MODEL","alias_names":[],"secret_path":"ai/grok","secret_type":"other","placeholder":"grok-3-mini","description":"Optional xAI Grok model override"},
        {"provider_key":"gemini_model","label":"Gemini Model Name","secret_name":"GEMINI_MODEL","alias_names":[],"secret_path":"ai/gemini","secret_type":"other","placeholder":"gemini-2.5-flash","description":"Optional Google Gemini model override"}
    ]'::jsonb;
    v_item    JSONB;
    v_names   TEXT[];
    v_pvs     RECORD;
    v_vs      RECORD;
    v_conf    BOOLEAN;
    v_mask    TEXT;
    v_sid     TEXT;
    v_src     TEXT;
    v_stat    TEXT;
    v_upd     TIMESTAMPTZ;
    v_inh     BOOLEAN;
BEGIN
    FOR v_item IN SELECT value FROM jsonb_array_elements(v_specs)
    LOOP
        v_names := ARRAY[UPPER(v_item->>'secret_name')]
            || COALESCE(ARRAY(SELECT UPPER(x) FROM jsonb_array_elements_text(COALESCE(v_item->'alias_names', '[]'::jsonb)) AS x), ARRAY[]::TEXT[]);

        v_conf := FALSE;
        v_mask := NULL;
        v_sid  := NULL;
        v_src  := NULL;
        v_stat := 'not_configured';
        v_upd  := NULL;
        v_inh  := FALSE;

        -- Strictly tenant-scoped lookup on public.platform_vault_secrets
        SELECT pvs.id::text AS id,
               pvs.masked_preview,
               pvs.status,
               pvs.updated_at
        INTO v_pvs
        FROM public.platform_vault_secrets pvs
        WHERE UPPER(pvs.secret_name) = ANY(v_names)
          AND (
              (p_partner_id IS NOT NULL AND pvs.partner_id = p_partner_id)
              OR (p_is_root = TRUE AND p_partner_id IS NULL AND pvs.partner_id IS NULL)
          )
        ORDER BY CASE WHEN LOWER(pvs.status) = 'active' THEN 0 ELSE 1 END, pvs.updated_at DESC
        LIMIT 1;

        IF FOUND THEN
            v_conf := LOWER(COALESCE(v_pvs.status, 'active')) = 'active';
            v_mask := v_pvs.masked_preview;
            v_sid  := v_pvs.id;
            v_src  := 'platform_vault';
            v_stat := LOWER(COALESCE(v_pvs.status, 'active'));
            v_upd  := v_pvs.updated_at;
        END IF;

        -- Check Supabase Vault when root (or for global availability indicator without exposing root secret ID to partner)
        IF NOT v_conf AND to_regclass('vault.secrets') IS NOT NULL THEN
            SELECT s.id::text AS id,
                   COALESCE(m.status, 'Active') AS status,
                   COALESCE(m.updated_at, s.updated_at, s.created_at) AS updated_at
            INTO v_vs
            FROM vault.secrets s
            LEFT JOIN public.vault_secret_metadata m ON m.secret_id = s.id
            WHERE UPPER(COALESCE(m.secret_key_name, s.name)) = ANY(v_names)
              AND (COALESCE(m.scope, 'global') = 'global' OR (p_user_id IS NOT NULL AND m.user_id = p_user_id))
              AND LOWER(COALESCE(m.status, 'active')) IN ('active', 'expiring soon')
            ORDER BY CASE WHEN m.user_id = p_user_id THEN 0 ELSE 1 END,
                     COALESCE(m.updated_at, s.updated_at, s.created_at) DESC
            LIMIT 1;

            IF FOUND THEN
                IF p_is_root = TRUE AND p_partner_id IS NULL THEN
                    v_conf := TRUE;
                    v_mask := '•••••••• (Vault)';
                    v_sid  := v_vs.id;
                    v_src  := 'vault';
                    v_stat := LOWER(COALESCE(v_vs.status, 'active'));
                    v_upd  := v_vs.updated_at;
                ELSE
                    -- Partner knows platform fallback exists, but can save their own partner override
                    v_inh := TRUE;
                END IF;
            END IF;
        END IF;

        v_catalog := v_catalog || jsonb_build_object(
            'provider_key', v_item->>'provider_key',
            'label', v_item->>'label',
            'secret_name', v_item->>'secret_name',
            'secret_path', v_item->>'secret_path',
            'secret_type', v_item->>'secret_type',
            'placeholder', v_item->>'placeholder',
            'description', v_item->>'description',
            'configured', v_conf,
            'inherited_global', v_inh,
            'masked_preview', v_mask,
            'secret_id', v_sid,
            'source', v_src,
            'status', v_stat,
            'updated_at', v_upd
        );
    END LOOP;

    RETURN v_catalog;
END;
$fn$;


-- ============================================================================
-- 4. Server-Side Only Tenant-Isolated AI Keys Resolver (NEVER exposed to clients)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_resolve_ai_keys(
    p_enc_key TEXT DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE,
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'vault', 'extensions', 'pg_catalog'
AS $fn$
DECLARE
    v_res JSONB := '{}'::jsonb;
    v_rec RECORD;
    v_val TEXT;
    v_allowed TEXT[] := ARRAY[
        'XAI_API_KEY', 'GROK_API_KEY', 'GROK_MODEL',
        'GEMINI_API_KEY', 'GOOGLE_API_KEY', 'GEMINI_MODEL',
        'GROQ_API_KEY', 'GROQ_MODELS',
        'OPENAI_API_KEY',
        'OPENROUTER_API_KEY', 'OPENROUTER_FALLBACK_MODELS',
        'CLOUDFLARE_API_KEY', 'CLOUDFLARE_ACCOUNT_ID', 'CLOUDFLARE_MODEL',
        'AI_PROVIDER_PRIORITY'
    ];
BEGIN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: server-side AI secret access restricted' USING ERRCODE = '42501';
    END IF;

    -- Layer 1: Global baseline from vault.secrets (Admin/Root) so partners still work out of box if root enabled
    IF to_regprocedure('public.get_all_decrypted_secrets()') IS NOT NULL THEN
        FOR v_rec IN
            SELECT UPPER(COALESCE(secret_key_name, name)) AS sname,
                   decrypted_value,
                   COALESCE(scope, 'global') AS scope,
                   user_id
            FROM public.get_all_decrypted_secrets()
            WHERE UPPER(COALESCE(secret_key_name, name)) = ANY(v_allowed)
              AND (COALESCE(scope, 'global') = 'global' OR (p_user_id IS NOT NULL AND user_id = p_user_id))
            ORDER BY CASE WHEN user_id = p_user_id THEN 1 ELSE 0 END ASC
        LOOP
            IF v_rec.decrypted_value IS NOT NULL AND TRIM(v_rec.decrypted_value) <> '' THEN
                v_res := v_res || jsonb_build_object(v_rec.sname, TRIM(v_rec.decrypted_value));
            END IF;
        END LOOP;
    END IF;

    -- Layer 2: Global platform_vault_secrets (partner_id IS NULL)
    FOR v_rec IN
        SELECT UPPER(secret_name) AS sname, encrypted_value
        FROM public.platform_vault_secrets
        WHERE partner_id IS NULL
          AND LOWER(COALESCE(status, 'active')) = 'active'
          AND UPPER(secret_name) = ANY(v_allowed)
        ORDER BY updated_at ASC
    LOOP
        BEGIN
            v_val := pgp_sym_decrypt(v_rec.encrypted_value, COALESCE(NULLIF(p_enc_key, ''), 'edushamiit_platform_vault_key'));
        EXCEPTION WHEN OTHERS THEN
            BEGIN
                v_val := pgp_sym_decrypt(v_rec.encrypted_value, 'edushamiit_platform_vault_key');
            EXCEPTION WHEN OTHERS THEN
                v_val := NULL;
            END;
        END;
        IF v_val IS NOT NULL AND TRIM(v_val) <> '' THEN
            v_res := v_res || jsonb_build_object(v_rec.sname, TRIM(v_val));
        END IF;
    END LOOP;

    -- Layer 3 (Highest Precedence for Partners): Partner's own encrypted secrets (strict partner_id isolation)
    IF p_partner_id IS NOT NULL THEN
        FOR v_rec IN
            SELECT UPPER(secret_name) AS sname, encrypted_value
            FROM public.platform_vault_secrets
            WHERE partner_id = p_partner_id
              AND LOWER(COALESCE(status, 'active')) = 'active'
              AND UPPER(secret_name) = ANY(v_allowed)
            ORDER BY updated_at ASC
        LOOP
            BEGIN
                v_val := pgp_sym_decrypt(v_rec.encrypted_value, COALESCE(NULLIF(p_enc_key, ''), 'edushamiit_platform_vault_key'));
            EXCEPTION WHEN OTHERS THEN
                BEGIN
                    v_val := pgp_sym_decrypt(v_rec.encrypted_value, 'edushamiit_platform_vault_key');
                EXCEPTION WHEN OTHERS THEN
                    v_val := NULL;
                END;
            END;
            IF v_val IS NOT NULL AND TRIM(v_val) <> '' THEN
                v_res := v_res || jsonb_build_object(v_rec.sname, TRIM(v_val));
            END IF;
        END LOOP;
    END IF;

    -- Canonical alias normalization
    IF v_res ? 'GROK_API_KEY' AND NOT (v_res ? 'XAI_API_KEY') THEN
        v_res := v_res || jsonb_build_object('XAI_API_KEY', v_res->>'GROK_API_KEY');
    ELSIF v_res ? 'XAI_API_KEY' AND NOT (v_res ? 'GROK_API_KEY') THEN
        v_res := v_res || jsonb_build_object('GROK_API_KEY', v_res->>'XAI_API_KEY');
    END IF;
    IF v_res ? 'GOOGLE_API_KEY' AND NOT (v_res ? 'GEMINI_API_KEY') THEN
        v_res := v_res || jsonb_build_object('GEMINI_API_KEY', v_res->>'GOOGLE_API_KEY');
    END IF;

    RETURN v_res;
END;
$fn$;

REVOKE ALL ON FUNCTION public.fn_platform_resolve_ai_keys(TEXT, UUID, BOOLEAN, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_platform_resolve_ai_keys(TEXT, UUID, BOOLEAN, UUID) TO service_role, postgres;


-- ============================================================================
-- 5. Tenant-Isolated, Non-Destructive Read-Only AI Tool Stored Procedures
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_platform_dashboard_kpis(
    p_days INT DEFAULT 30,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $fn$
    SELECT public.fn_platform_get_dashboard_summary(
        GREATEST(1, LEAST(COALESCE(p_days, 30), 365)),
        NULL::timestamptz,
        NULL::timestamptz,
        'students',
        'DESC',
        p_partner_id,
        p_is_root
    );
$fn$;

CREATE OR REPLACE FUNCTION public.fn_ai_platform_search_institutes(
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_plan_code TEXT DEFAULT NULL,
    p_limit INT DEFAULT 15,
    p_actor_id UUID DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $fn$
    SELECT public.fn_platform_list_institutes(
        NULLIF(TRIM(p_search), ''),
        NULLIF(TRIM(p_status), ''),
        NULL,
        NULLIF(TRIM(p_plan_code), ''),
        NULL::timestamptz,
        NULL::timestamptz,
        'created_at',
        'DESC',
        1,
        GREATEST(1, LEAST(COALESCE(p_limit, 15), 50)),
        p_actor_id,
        CASE WHEN p_is_root = TRUE AND p_partner_id IS NULL THEN NULL ELSE p_partner_id END
    );
$fn$;

CREATE OR REPLACE FUNCTION public.fn_ai_platform_institute_detail(
    p_institute_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $fn$
DECLARE
    v_allowed BOOLEAN := FALSE;
BEGIN
    SELECT EXISTS(
        SELECT 1 FROM public.institutes i
        WHERE i.id = p_institute_id
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND i.partner_id = p_partner_id))
    ) INTO v_allowed;

    IF NOT v_allowed THEN
        RETURN jsonb_build_object('found', FALSE, 'error', 'Institute not found in your partner tenant scope');
    END IF;

    RETURN public.fn_platform_get_institute_detail(p_institute_id);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_ai_platform_list_tickets(
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_limit INT DEFAULT 15,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $fn$
    WITH scoped AS (
        SELECT
            t.id,
            t.ticket_code,
            t.institute_id,
            s.name AS institute_name,
            t.subject,
            t.category,
            t.priority,
            t.status,
            t.escalation_level,
            t.sla_due_at,
            t.created_at,
            t.updated_at
        FROM public.it_support_tickets t
        LEFT JOIN public.institutes s ON s.id = t.institute_id
        WHERE (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(t.status) = LOWER(TRIM(p_status)))
          AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(t.priority) = LOWER(TRIM(p_priority)))
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR t.subject ILIKE '%' || TRIM(p_search) || '%'
              OR t.ticket_code ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.name, '') ILIKE '%' || TRIM(p_search) || '%'
          )
        ORDER BY t.created_at DESC
    )
    SELECT jsonb_build_object(
        'total_matching', (SELECT COUNT(*)::int FROM scoped),
        'tickets', COALESCE(
            (SELECT jsonb_agg(to_jsonb(sub)) FROM (SELECT * FROM scoped LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 15), 50))) sub),
            '[]'::jsonb
        )
    );
$fn$;

CREATE OR REPLACE FUNCTION public.fn_ai_platform_vault_health(
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE,
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'vault', 'pg_catalog'
AS $fn$
DECLARE
    v_vault_total INT := 0;
    v_pvs_total   INT := 0;
BEGIN
    IF p_is_root = TRUE AND p_partner_id IS NULL AND to_regclass('vault.secrets') IS NOT NULL THEN
        SELECT COUNT(*)::int INTO v_vault_total FROM vault.secrets;
    END IF;
    SELECT COUNT(*)::int
    INTO v_pvs_total
    FROM public.platform_vault_secrets pvs
    WHERE (p_is_root = TRUE AND p_partner_id IS NULL)
       OR (p_partner_id IS NOT NULL AND pvs.partner_id = p_partner_id);

    RETURN jsonb_build_object(
        'vault_secrets_count', v_vault_total,
        'platform_vault_secrets_count', v_pvs_total,
        'ai_providers', public.fn_platform_get_ai_provider_catalog(p_partner_id, p_is_root, p_user_id)
    );
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_ai_platform_list_subscriptions(
    p_status TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $fn$
    SELECT public.fn_platform_list_subscriptions(
        NULLIF(TRIM(p_search), ''),
        NULLIF(TRIM(p_status), ''),
        NULL,
        'created_at',
        'DESC',
        p_partner_id,
        p_is_root
    );
$fn$;

CREATE OR REPLACE FUNCTION public.fn_ai_platform_list_support_sessions(
    p_status TEXT DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $fn$
    SELECT public.fn_platform_list_support_sessions(
        NULL::uuid,
        NULLIF(TRIM(p_status), ''),
        NULL::uuid,
        'created_at',
        'DESC',
        p_partner_id,
        p_is_root
    );
$fn$;

CREATE OR REPLACE FUNCTION public.fn_ai_platform_list_users_and_roles(
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $fn$
    SELECT jsonb_build_object(
        'users', COALESCE(
            (
                SELECT jsonb_agg(jsonb_build_object(
                    'id', u.id,
                    'full_name', u.full_name,
                    'email', u.email,
                    'department', u.department,
                    'designation', u.designation,
                    'status', u.status,
                    'is_platform_owner', u.is_platform_owner,
                    'mfa_enabled', u.mfa_enabled,
                    'last_login_at', u.last_login_at
                ) ORDER BY u.created_at DESC)
                FROM public.platform_users u
                WHERE u.deleted_at IS NULL
                  AND (
                      (p_is_root = TRUE AND p_partner_id IS NULL)
                      OR (p_partner_id IS NOT NULL AND u.partner_id = p_partner_id)
                  )
                  AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(u.status) = LOWER(TRIM(p_status)))
                  AND (
                      NULLIF(TRIM(p_search), '') IS NULL
                      OR u.full_name ILIKE '%' || TRIM(p_search) || '%'
                      OR u.email ILIKE '%' || TRIM(p_search) || '%'
                      OR COALESCE(u.department, '') ILIKE '%' || TRIM(p_search) || '%'
                  )
            ),
            '[]'::jsonb
        ),
        'roles', COALESCE(
            (
                SELECT jsonb_agg(jsonb_build_object(
                    'code', r.code,
                    'display_name', r.display_name,
                    'hierarchy_level', r.hierarchy_level,
                    'is_active', r.is_active
                ) ORDER BY r.hierarchy_level ASC)
                FROM public.platform_roles r
                WHERE (p_is_root = TRUE AND p_partner_id IS NULL)
                   OR r.partner_id IS NULL
                   OR (p_partner_id IS NOT NULL AND r.partner_id = p_partner_id)
            ),
            '[]'::jsonb
        )
    );
$fn$;

CREATE OR REPLACE FUNCTION public.fn_ai_platform_list_audit_logs(
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_limit INT DEFAULT 15,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $fn$
    SELECT public.fn_platform_list_audit_logs(
        NULLIF(TRIM(p_search), ''),
        NULL::uuid,
        NULL,
        NULL,
        NULLIF(TRIM(p_status), ''),
        NULL::uuid,
        NULL::timestamptz,
        NULL::timestamptz,
        1,
        GREATEST(1, LEAST(COALESCE(p_limit, 15), 50)),
        'created_at',
        'DESC',
        p_partner_id,
        p_is_root
    );
$fn$;

CREATE OR REPLACE FUNCTION public.fn_ai_platform_list_work_items(
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_limit INT DEFAULT 15,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $fn$
    SELECT public.fn_platform_list_work_items(
        NULLIF(TRIM(p_search), ''),
        NULLIF(TRIM(p_status), ''),
        NULLIF(TRIM(p_priority), ''),
        NULL,
        NULL::uuid,
        1,
        GREATEST(1, LEAST(COALESCE(p_limit, 15), 50)),
        'updated_at',
        'DESC',
        p_partner_id,
        p_is_root
    );
$fn$;
