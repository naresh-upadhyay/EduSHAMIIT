-- ============================================================================
-- Migration 111: EduSHAMIIT Per-Portal Live Chat Knowledge Base, Partner Config
-- Isolation, Multi-Token Smart KB Search & Recommended Packs (Partner/Institute)
-- ============================================================================

-- 1. Extend knowledge_base for strict Partner vs Institute scoping
ALTER TABLE public.knowledge_base
    ADD COLUMN IF NOT EXISTS partner_id UUID REFERENCES public.federated_partners(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS portal_scope VARCHAR(32) NOT NULL DEFAULT 'institute',
    ADD COLUMN IF NOT EXISTS metadata JSONB NOT NULL DEFAULT '{}'::jsonb;

CREATE INDEX IF NOT EXISTS idx_kb_partner_scope_pub
    ON public.knowledge_base (partner_id, portal_scope, is_public, status, updated_at DESC);

CREATE INDEX IF NOT EXISTS idx_kb_institute_scope_pub
    ON public.knowledge_base (institute_id, portal_scope, is_public, status, updated_at DESC);

-- 2. Extend live_chat_configs so Partner Portals have their own isolated AI / Widget / Schedule config
ALTER TABLE public.live_chat_configs
    ADD COLUMN IF NOT EXISTS partner_id UUID REFERENCES public.federated_partners(id) ON DELETE CASCADE;

DO $$
BEGIN
    ALTER TABLE public.live_chat_configs ALTER COLUMN institute_id DROP NOT NULL;
EXCEPTION WHEN OTHERS THEN
    NULL;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS uidx_live_chat_configs_partner_only
    ON public.live_chat_configs (partner_id)
    WHERE partner_id IS NOT NULL AND institute_id IS NULL;

-- 3. Drop older 1/3-arg overloads cleanly so default-arg upgrades never become ambiguous
DROP FUNCTION IF EXISTS public.fn_lc_admin_list_knowledge_base(uuid);
DROP FUNCTION IF EXISTS public.fn_lc_admin_save_knowledge_article(uuid, uuid, jsonb);
DROP FUNCTION IF EXISTS public.fn_lc_admin_delete_knowledge_article(uuid);
DROP FUNCTION IF EXISTS public.fn_lc_public_search_knowledge(uuid, text, integer);
DROP FUNCTION IF EXISTS public.fn_lc_admin_get_config(uuid);
DROP FUNCTION IF EXISTS public.fn_lc_admin_save_config_draft(uuid, uuid, jsonb);
DROP FUNCTION IF EXISTS public.fn_lc_admin_publish_config(uuid, uuid, text);
DROP FUNCTION IF EXISTS public.fn_lc_admin_revert_config_draft(uuid, uuid);

-- 4. Smart multi-token public KB search strictly scoped to Institute OR Partner
CREATE OR REPLACE FUNCTION public.fn_lc_public_search_knowledge(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_query text DEFAULT ''::text,
    p_limit integer DEFAULT 5,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_portal_scope text DEFAULT NULL::text
) RETURNS jsonb
    LANGUAGE plpgsql STABLE
    AS $$
DECLARE
    v_q TEXT := TRIM(COALESCE(p_query, ''));
    v_or_txt TEXT;
    v_tsq_and TSQUERY;
    v_tsq_or TSQUERY;
    v_tokens TEXT[];
    v_results JSONB := '[]'::jsonb;
BEGIN
    IF v_q = '' THEN
        RETURN '[]'::jsonb;
    END IF;

    v_tsq_and := NULLIF(plainto_tsquery('english', v_q)::text, '')::tsquery;
    v_or_txt := NULLIF(replace(COALESCE(plainto_tsquery('english', v_q)::text, ''), ' & ', ' | '), '');
    v_tsq_or := CASE WHEN v_or_txt IS NOT NULL THEN v_or_txt::tsquery ELSE NULL END;

    SELECT ARRAY(
        SELECT DISTINCT tok
        FROM unnest(regexp_split_to_array(lower(regexp_replace(v_q, '[^a-zA-Z0-9]+', ' ', 'g')), '\s+')) AS tok
        WHERE length(tok) >= 3
        LIMIT 8
    ) INTO v_tokens;

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_results
    FROM (
        SELECT
            kb.id,
            kb.title,
            kb.subject,
            kb.category,
            kb.content_type,
            kb.source,
            kb.summary,
            kb.content,
            kb.tags,
            kb.metadata,
            ROUND(
                (
                    COALESCE(CASE WHEN v_tsq_and IS NOT NULL THEN
                        ts_rank(to_tsvector('english', COALESCE(kb.title, '') || ' ' || COALESCE(kb.subject, '') || ' ' || COALESCE(kb.summary, '') || ' ' || COALESCE(kb.content, '')), v_tsq_and) * 14.0
                    ELSE 0.0 END, 0.0)
                    + COALESCE(CASE WHEN v_tsq_or IS NOT NULL THEN
                        ts_rank(to_tsvector('english', COALESCE(kb.title, '') || ' ' || COALESCE(kb.subject, '') || ' ' || COALESCE(kb.summary, '') || ' ' || COALESCE(kb.content, '')), v_tsq_or) * 7.0
                    ELSE 0.0 END, 0.0)
                    + CASE WHEN COALESCE(kb.title, '') ILIKE ('%' || v_q || '%') THEN 8.0 ELSE 0.0 END
                    + CASE WHEN COALESCE(kb.summary, '') ILIKE ('%' || v_q || '%') THEN 4.0 ELSE 0.0 END
                    + CASE WHEN COALESCE(kb.content, '') ILIKE ('%' || v_q || '%') THEN 3.0 ELSE 0.0 END
                    + COALESCE((
                        SELECT SUM(CASE
                            WHEN COALESCE(kb.title, '') ILIKE ('%' || tk || '%') THEN 3.0
                            WHEN EXISTS (SELECT 1 FROM jsonb_array_elements_text(COALESCE(kb.tags, '[]'::jsonb)) tg WHERE lower(tg) = tk) THEN 2.5
                            WHEN COALESCE(kb.content, '') ILIKE ('%' || tk || '%') THEN 1.2
                            ELSE 0.0
                        END)
                        FROM unnest(COALESCE(v_tokens, ARRAY[]::TEXT[])) tk
                    ), 0.0)
                )::numeric,
                2
            ) AS score
        FROM public.knowledge_base kb
        WHERE kb.is_public = TRUE
          AND kb.status = 'PUBLISHED'
          AND (
              (p_institute_id IS NOT NULL AND kb.institute_id = p_institute_id AND kb.portal_scope = 'institute')
              OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND kb.partner_id = p_partner_id AND kb.portal_scope = 'partner')
              OR (p_institute_id IS NULL AND p_partner_id IS NULL AND COALESCE(NULLIF(LOWER(TRIM(p_portal_scope)), ''), 'partner') = kb.portal_scope AND kb.institute_id IS NULL AND kb.partner_id IS NULL)
          )
          AND (
              (v_tsq_or IS NOT NULL AND to_tsvector('english', COALESCE(kb.title, '') || ' ' || COALESCE(kb.subject, '') || ' ' || COALESCE(kb.summary, '') || ' ' || COALESCE(kb.content, '')) @@ v_tsq_or)
              OR COALESCE(kb.title, '') ILIKE ('%' || v_q || '%')
              OR COALESCE(kb.content, '') ILIKE ('%' || v_q || '%')
              OR EXISTS (
                  SELECT 1 FROM unnest(COALESCE(v_tokens, ARRAY[]::TEXT[])) tk
                  WHERE COALESCE(kb.title, '') ILIKE ('%' || tk || '%')
                     OR COALESCE(kb.summary, '') ILIKE ('%' || tk || '%')
                     OR COALESCE(kb.content, '') ILIKE ('%' || tk || '%')
              )
              OR EXISTS (
                  SELECT 1 FROM jsonb_array_elements_text(COALESCE(kb.tags, '[]'::jsonb)) tg
                  WHERE v_q ILIKE ('%' || tg || '%') OR tg ILIKE ('%' || v_q || '%')
              )
          )
        ORDER BY score DESC, kb.updated_at DESC
        LIMIT LEAST(GREATEST(COALESCE(p_limit, 5), 1), 10)
    ) t;

    RETURN v_results;
END;
$$;

-- 5. Strictly tenant-isolated admin list/save/delete SPs (Institute vs Partner vs Global Platform)
CREATE OR REPLACE FUNCTION public.fn_lc_admin_list_knowledge_base(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
    LANGUAGE plpgsql STABLE
    AS $$
DECLARE
    v_data JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', kb.id,
            'institute_id', kb.institute_id,
            'partner_id', kb.partner_id,
            'portal_scope', COALESCE(kb.portal_scope, 'institute'),
            'title', kb.title,
            'subject', kb.subject,
            'category', kb.category,
            'content_type', kb.content_type,
            'status', kb.status,
            'is_public', kb.is_public,
            'summary', kb.summary,
            'content', kb.content,
            'tags', kb.tags,
            'metadata', COALESCE(kb.metadata, '{}'::jsonb),
            'version', kb.version,
            'indexing_status', kb.indexing_status,
            'updated_at', kb.updated_at
        ) ORDER BY kb.updated_at DESC
    ), '[]'::jsonb)
    INTO v_data
    FROM public.knowledge_base kb
    WHERE (
        (p_institute_id IS NOT NULL AND kb.institute_id = p_institute_id)
        OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND kb.partner_id = p_partner_id AND kb.portal_scope = 'partner')
        OR (p_institute_id IS NULL AND p_partner_id IS NULL AND kb.institute_id IS NULL AND kb.partner_id IS NULL)
    );

    RETURN v_data;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_save_knowledge_article(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_payload jsonb DEFAULT '{}'::jsonb,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_portal_scope text DEFAULT NULL::text
) RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_kid UUID := NULLIF(TRIM(COALESCE(p_payload->>'id', '')), '')::UUID;
    v_title TEXT := TRIM(COALESCE(p_payload->>'title', ''));
    v_subject TEXT := NULLIF(TRIM(COALESCE(p_payload->>'subject', '')), '');
    v_category TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'category', '')), ''), 'General');
    v_ctype TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'content_type', '')), ''), 'FAQ');
    v_status TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'status', '')), ''), 'PUBLISHED');
    v_is_public BOOLEAN := COALESCE((p_payload->>'is_public')::BOOLEAN, TRUE);
    v_scope TEXT := COALESCE(
        NULLIF(TRIM(COALESCE(p_portal_scope, p_payload->>'portal_scope', '')), ''),
        CASE WHEN p_institute_id IS NOT NULL THEN 'institute' ELSE 'partner' END
    );
    v_summary TEXT := p_payload->>'summary';
    v_content TEXT := COALESCE(p_payload->>'content', '');
    v_tags JSONB := COALESCE(p_payload->'tags', '[]'::jsonb);
    v_meta JSONB := COALESCE(p_payload->'metadata', '{}'::jsonb);
    v_source TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'source', '')), ''), 'kb-' || SUBSTR(md5(random()::text || clock_timestamp()::text), 1, 8));
    v_row RECORD;
BEGIN
    IF v_kid IS NOT NULL THEN
        UPDATE public.knowledge_base
        SET title = v_title,
            subject = COALESCE(v_subject, v_title),
            category = v_category,
            content_type = v_ctype,
            status = v_status,
            is_public = v_is_public,
            portal_scope = v_scope,
            summary = v_summary,
            content = v_content,
            tags = v_tags,
            metadata = COALESCE(metadata, '{}'::jsonb) || v_meta,
            version = version + 1,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_kid
          AND (
              (p_institute_id IS NOT NULL AND institute_id = p_institute_id)
              OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND partner_id = p_partner_id)
              OR (p_institute_id IS NULL AND p_partner_id IS NULL)
          )
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.knowledge_base (
            institute_id, partner_id, portal_scope, title, subject, category, content_type, status,
            is_public, source, summary, content, tags, metadata, created_by, updated_by
        ) VALUES (
            p_institute_id, p_partner_id, v_scope, v_title, COALESCE(v_subject, v_title), v_category, v_ctype, v_status,
            v_is_public, v_source, v_summary, v_content, v_tags, v_meta, p_actor_id, p_actor_id
        )
        RETURNING * INTO v_row;
    END IF;

    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_delete_knowledge_article(
    p_kb_id uuid,
    p_institute_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid
) RETURNS void
    LANGUAGE plpgsql
    AS $$
BEGIN
    DELETE FROM public.knowledge_base
    WHERE id = p_kb_id
      AND (
          (p_institute_id IS NOT NULL AND institute_id = p_institute_id)
          OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND partner_id = p_partner_id)
          OR (p_institute_id IS NULL AND p_partner_id IS NULL)
      );
END;
$$;

-- 6. Partner-aware live_chat_configs SPs
CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_config(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
    LANGUAGE plpgsql STABLE
    AS $$
DECLARE
    v_row RECORD;
BEGIN
    SELECT * INTO v_row
    FROM public.live_chat_configs c
    WHERE (
        (p_institute_id IS NOT NULL AND c.institute_id = p_institute_id)
        OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND c.partner_id = p_partner_id AND c.institute_id IS NULL)
    )
    ORDER BY c.updated_at DESC
    LIMIT 1;

    RETURN jsonb_build_object(
        'success', TRUE,
        'draft_config', COALESCE(v_row.draft_config, '{}'::jsonb),
        'published_config', COALESCE(v_row.published_config, '{}'::jsonb),
        'prompt_history', COALESCE(v_row.prompt_history, '[]'::jsonb),
        'has_unpublished_changes', (COALESCE(v_row.draft_config, '{}'::jsonb) IS DISTINCT FROM COALESCE(v_row.published_config, '{}'::jsonb))
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_save_config_draft(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_draft_config jsonb DEFAULT '{}'::jsonb,
    p_partner_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_draft JSONB;
    v_pub JSONB;
BEGIN
    IF p_institute_id IS NOT NULL THEN
        INSERT INTO public.live_chat_configs (institute_id, partner_id, draft_config, updated_by)
        VALUES (p_institute_id, p_partner_id, p_draft_config, p_actor_id)
        ON CONFLICT (institute_id) DO UPDATE SET
            draft_config = EXCLUDED.draft_config,
            updated_by = EXCLUDED.updated_by,
            updated_at = NOW()
        RETURNING draft_config, published_config INTO v_draft, v_pub;
    ELSIF p_partner_id IS NOT NULL THEN
        INSERT INTO public.live_chat_configs (institute_id, partner_id, draft_config, updated_by)
        VALUES (NULL, p_partner_id, p_draft_config, p_actor_id)
        ON CONFLICT (partner_id) WHERE (partner_id IS NOT NULL AND institute_id IS NULL) DO UPDATE SET
            draft_config = EXCLUDED.draft_config,
            updated_by = EXCLUDED.updated_by,
            updated_at = NOW()
        RETURNING draft_config, published_config INTO v_draft, v_pub;
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'error', 'Tenant scope required');
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'draft_config', COALESCE(v_draft, '{}'::jsonb),
        'has_unpublished_changes', (COALESCE(v_draft, '{}'::jsonb) IS DISTINCT FROM COALESCE(v_pub, '{}'::jsonb))
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_publish_config(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_actor_name text DEFAULT 'Admin'::text,
    p_partner_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_pub JSONB := '{}'::jsonb;
BEGIN
    UPDATE public.live_chat_configs
    SET published_config = draft_config,
        prompt_history = COALESCE(prompt_history, '[]'::jsonb) || jsonb_build_array(
            jsonb_build_object(
                'published_at', NOW(),
                'published_by', COALESCE(NULLIF(TRIM(p_actor_name), ''), 'Admin'),
                'system_prompt', draft_config->'ai'->>'system_prompt'
            )
        ),
        published_at = NOW(),
        published_by = p_actor_id,
        updated_at = NOW()
    WHERE (
        (p_institute_id IS NOT NULL AND institute_id = p_institute_id)
        OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND partner_id = p_partner_id AND institute_id IS NULL)
    )
    RETURNING published_config INTO v_pub;

    RETURN jsonb_build_object(
        'success', TRUE,
        'published_config', COALESCE(v_pub, '{}'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_revert_config_draft(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_draft JSONB := '{}'::jsonb;
BEGIN
    UPDATE public.live_chat_configs
    SET draft_config = published_config,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE (
        (p_institute_id IS NOT NULL AND institute_id = p_institute_id)
        OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND partner_id = p_partner_id AND institute_id IS NULL)
    )
    RETURNING draft_config INTO v_draft;

    RETURN jsonb_build_object(
        'success', TRUE,
        'draft_config', COALESCE(v_draft, '{}'::jsonb)
    );
END;
$$;

-- 7. Dynamic On-Demand Recommended Knowledge Base Pack Seeder (Partner vs Institute)
CREATE OR REPLACE FUNCTION public.fn_lc_admin_seed_recommended_kb(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_portal_scope text DEFAULT NULL::text,
    p_actor_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_scope TEXT := COALESCE(
        NULLIF(LOWER(TRIM(COALESCE(p_portal_scope, ''))), ''),
        CASE WHEN p_institute_id IS NOT NULL THEN 'institute' ELSE 'partner' END
    );
    v_brand TEXT := 'our platform';
    v_added INT := 0;
    v_total INT := 0;
    rec RECORD;
    v_items JSONB;
BEGIN
    IF v_scope = 'partner' THEN
        IF p_partner_id IS NOT NULL THEN
            SELECT COALESCE(NULLIF(TRIM(company_name), ''), 'EduSHAMIIT Partner Network') INTO v_brand
            FROM public.federated_partners WHERE id = p_partner_id LIMIT 1;
        ELSE
            v_brand := 'EduSHAMIIT';
        END IF;

        v_items := jsonb_build_array(
            jsonb_build_object(
                'title', 'Complete Institute Automation & Mental Peace Overview',
                'category', 'Partner Automation',
                'content_type', 'AUTOMATION',
                'is_public', true,
                'summary', 'Eliminate administrative chaos, save money, and manage multi-campus operations effortlessly on ' || v_brand || '.',
                'tags', jsonb_build_array('automation', 'mental peace', 'cost savings', 'erp', 'multi-campus', 'efficiency'),
                'content', v_brand || ' automates your entire school, college, or coaching workflow end to end so management gets genuine mental peace while cutting manual staffing & software sprawl costs. Every campus runs from one unified portal with strict tenant isolation, custom domain branding, and real-time executive analytics.'
            ),
            jsonb_build_object(
                'title', 'Automated Student Fees, Payroll, Hostel, Library & Inventory Suite',
                'category', 'Operations & Finance',
                'content_type', 'PRODUCT_GUIDE',
                'is_public', true,
                'summary', 'Eliminate fee collection leakage, streamline staff salary disbursement, and track hostel, library & inventory live.',
                'tags', jsonb_build_array('fees', 'salary', 'payroll', 'inventory', 'hostel', 'library', 'finance'),
                'content', 'Never chase manual fee registers or spreadsheet payroll again. Automate fee invoicing, instant online/offline receipts, overdue reminders, transparent staff salary calculation, barcode library circulation, hostel room allocation, and stock/inventory tracking with zero reconciliation headaches.'
            ),
            jsonb_build_object(
                'title', 'Live Classes, Online Exams, LMS & Student Growth Engine',
                'category', 'Academic Excellence',
                'content_type', 'PRODUCT_GUIDE',
                'is_public', true,
                'summary', 'Integrated HD live classes, proctored online exams, interactive quizzes, and measurable student outcomes.',
                'tags', jsonb_build_array('live classes', 'exams', 'quizzes', 'lms', 'students', 'academic'),
                'content', v_brand || ' includes built-in WebRTC/LiveKit classrooms, structured LMS self-paced courses, question banks, live proctored online exams, auto-evaluated quizzes, and instant analytics so institutions elevate learning quality and track every student milestone continuously.'
            ),
            jsonb_build_object(
                'title', 'Staff Work Management & Performance Leaderboard System',
                'category', 'Workforce & Performance',
                'content_type', 'AUTOMATION',
                'is_public', true,
                'summary', 'Measure staff & student performance objectively through automated sprint boards, tasks, and XP leaderboards.',
                'tags', jsonb_build_array('staff work management', 'leaderboard', 'xp', 'performance', 'sprints', 'productivity'),
                'content', 'Keep every teacher, coordinator, and administrative staff member aligned with structured Kanban work boards, sprint accountability, and automated performance leaderboards. Leaders gain real-time visibility into completed tasks, response SLAs, and student engagement scores.'
            ),
            jsonb_build_object(
                'title', '24/7 AI Concierge & Live Advisor Escalation Schedule',
                'category', 'Support & Onboarding',
                'content_type', 'FAQ',
                'is_public', true,
                'summary', 'Instant AI onboarding guidance 24/7 plus real-time human advisor handoff during support working hours.',
                'tags', jsonb_build_array('live agent', 'support', 'demo', 'onboarding', 'working hours'),
                'content', 'Prospective institutions can ask questions anytime 24/7. Requesting a real human advisor during working hours rings our onboarding team in real time while AI keeps assisting until someone joins.'
            ),
            jsonb_build_object(
                'title', '[Internal SOP] New Institute Onboarding & Domain Checklist',
                'category', 'Internal Operations',
                'content_type', 'TROUBLESHOOTING',
                'is_public', false,
                'summary', 'Internal partner onboarding verification guide — strictly excluded from public chat.',
                'tags', jsonb_build_array('internal', 'sop', 'onboarding', 'domain'),
                'content', 'INTERNAL ONLY: Confirm subscription plan, DNS CNAME verification, default role seeding, and payment gateway keys in Vault before go-live.'
            )
        );
    ELSE
        IF p_institute_id IS NOT NULL THEN
            SELECT COALESCE(NULLIF(TRIM(name), ''), 'Our Institute') INTO v_brand
            FROM public.institutes WHERE id = p_institute_id LIMIT 1;
        ELSE
            v_brand := 'Our Institute';
        END IF;

        v_items := jsonb_build_array(
            jsonb_build_object(
                'title', 'Admissions Guide, Online Application & Required Documents',
                'category', 'Admissions',
                'content_type', 'ADMISSION',
                'is_public', true,
                'summary', 'How parents and students apply online, upload documents, track application status, and confirm admission at ' || v_brand || '.',
                'tags', jsonb_build_array('admissions', 'apply', 'documents', 'eligibility', 'enrollment', 'parents'),
                'content', 'At ' || v_brand || ', parents can complete the entire admission journey online via /admissions/apply — submit student & guardian details, upload birth certificate, previous marksheet & transfer certificate securely, track every milestone in real time, and confirm enrollment online once approved. Visit /admissions/fee-structure and /admissions/important-dates for published session details.'
            ),
            jsonb_build_object(
                'title', 'LMS Self-Improvement Portal, Live Exams & Interactive Quizzes',
                'category', 'Academics & LMS',
                'content_type', 'LMS',
                'is_public', true,
                'summary', 'Empowering students to practice daily, join live classes, take interactive quizzes, and improve continuously.',
                'tags', jsonb_build_array('lms', 'quizzes', 'live exams', 'self improvement', 'study material', 'classes'),
                'content', v_brand || ' provides every student access to a structured LMS library, recorded lectures, revision modules, live online classes, and timed interactive quizzes/exams so learners can test concepts immediately, review solutions, and strengthen weak areas at their own pace.'
            ),
            jsonb_build_object(
                'title', 'Performance Leaderboards & Holistic Student Achievement',
                'category', 'Student Growth',
                'content_type', 'FACILITIES',
                'is_public', true,
                'summary', 'Motivating students with XP leaderboards, healthy academic recognition, co-curricular clubs, and balanced growth.',
                'tags', jsonb_build_array('leaderboard', 'xp', 'achievements', 'co-curricular', 'sports', 'excellence'),
                'content', 'To build confidence and healthy momentum, ' || v_brand || ' features fair Performance Leaderboards alongside rich co-curricular activities, sports programmes, science/AI labs, and merit recognition so every student stays motivated academically and personally.'
            ),
            jsonb_build_object(
                'title', 'Real-Time Live Student Tracking & Parent Transparency Portal',
                'category', 'Parent Portal',
                'content_type', 'PARENT_PORTAL',
                'is_public', true,
                'summary', 'Live attendance alerts, academic progress tracking, circulars, fee receipts, and safe campus/transport visibility for parents.',
                'tags', jsonb_build_array('live tracking', 'student tracking', 'parents', 'attendance', 'transport', 'safety'),
                'content', 'Parents at ' || v_brand || ' stay connected in real time through the dedicated Parent & Student Portal — view live attendance updates, academic & quiz progress reports, official notices, fee invoices, and transport route/tracking updates with complete peace of mind.'
            ),
            jsonb_build_object(
                'title', 'Campus Facilities, Safety Policies & Holistic Learning Environment',
                'category', 'Campus & Facilities',
                'content_type', 'FACILITIES',
                'is_public', true,
                'summary', 'Smart classrooms, laboratories, library resources, medical care, and child-safety policies at ' || v_brand || '.',
                'tags', jsonb_build_array('facilities', 'library', 'labs', 'safety', 'campus', 'policies'),
                'content', 'Explore ' || v_brand || ' campus infrastructure on /facilities — smart interactive classrooms, modern computer & science laboratories, digital library access, dedicated medical/counseling support, and transparent child protection & anti-bullying policies (/about/policies).'
            ),
            jsonb_build_object(
                'title', '[Internal Staff SOP] Admissions Desk Follow-up & Document Verification',
                'category', 'Internal SOP',
                'content_type', 'TROUBLESHOOTING',
                'is_public', false,
                'summary', 'Internal counsellor SOP — strictly excluded from public visitor chat.',
                'tags', jsonb_build_array('internal', 'sop', 'admissions staff', 'private'),
                'content', 'INTERNAL ONLY: Verify transfer certificate serial numbers, check scholarship concession approvals, and schedule campus visits within 24 hours of enquiry assignment.'
            )
        );
    END IF;

    FOR rec IN SELECT * FROM jsonb_array_elements(v_items)
    LOOP
        IF NOT EXISTS (
            SELECT 1 FROM public.knowledge_base kb
            WHERE lower(TRIM(kb.title)) = lower(TRIM(rec.value->>'title'))
              AND (
                  (v_scope = 'institute' AND kb.institute_id = p_institute_id)
                  OR (v_scope = 'partner' AND (
                      (p_partner_id IS NOT NULL AND kb.partner_id = p_partner_id AND kb.portal_scope = 'partner')
                      OR (p_partner_id IS NULL AND kb.partner_id IS NULL AND kb.institute_id IS NULL AND kb.portal_scope = 'partner')
                  ))
              )
        ) THEN
            INSERT INTO public.knowledge_base (
                institute_id, partner_id, portal_scope, title, subject, category, content_type, status,
                is_public, source, summary, content, tags, metadata, created_by, updated_by
            ) VALUES (
                CASE WHEN v_scope = 'institute' THEN p_institute_id ELSE NULL END,
                CASE WHEN v_scope = 'partner' THEN p_partner_id ELSE NULL END,
                v_scope,
                rec.value->>'title',
                rec.value->>'title',
                rec.value->>'category',
                rec.value->>'content_type',
                'PUBLISHED',
                COALESCE((rec.value->>'is_public')::BOOLEAN, TRUE),
                'recommended-pack-' || v_scope,
                rec.value->>'summary',
                rec.value->>'content',
                COALESCE(rec.value->'tags', '[]'::jsonb),
                jsonb_build_object('pack', v_scope || '_recommended_v1'),
                p_actor_id,
                p_actor_id
            );
            v_added := v_added + 1;
        END IF;
    END LOOP;

    SELECT COUNT(*) INTO v_total
    FROM public.knowledge_base kb
    WHERE (
        (v_scope = 'institute' AND kb.institute_id = p_institute_id)
        OR (v_scope = 'partner' AND kb.partner_id IS NOT DISTINCT FROM p_partner_id AND kb.portal_scope = 'partner')
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'portal_scope', v_scope,
        'added_count', v_added,
        'total_count', v_total
    );
END;
$$;

-- 8. Seed global Partner pack + starter pack for existing active Partners & Institutes with zero KB rows
DO $$
DECLARE
    r RECORD;
BEGIN
    PERFORM public.fn_lc_admin_seed_recommended_kb(NULL, NULL, 'partner', NULL);

    FOR r IN SELECT id FROM public.federated_partners WHERE deleted_at IS NULL
    LOOP
        IF NOT EXISTS (SELECT 1 FROM public.knowledge_base kb WHERE kb.partner_id = r.id AND kb.portal_scope = 'partner') THEN
            PERFORM public.fn_lc_admin_seed_recommended_kb(NULL, r.id, 'partner', NULL);
        END IF;
    END LOOP;

    FOR r IN SELECT id FROM public.institutes WHERE deleted_at IS NULL
    LOOP
        IF NOT EXISTS (SELECT 1 FROM public.knowledge_base kb WHERE kb.institute_id = r.id) THEN
            PERFORM public.fn_lc_admin_seed_recommended_kb(r.id, NULL, 'institute', NULL);
        END IF;
    END LOOP;
END $$;
