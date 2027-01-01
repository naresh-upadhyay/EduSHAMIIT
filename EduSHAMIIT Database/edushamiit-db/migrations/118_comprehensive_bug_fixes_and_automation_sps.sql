-- ============================================================================
-- Migration 118: Comprehensive Bug Fixes & Live Chat Automation Engine SPs
-- Mirrors cross-app fixes for EduSHAMIIT Admin, Partners, and Backend:
--   1. HR Recruitment & Schedules Platform-User FK compatibility
--   2. Live Chat Staff & Agents deduplication (app_roles 1-to-N join fix)
--   3. Live Chat Availability context & Visitor OTP verification SPs
--   4. Live Chat & AI Automation Engine stats, logs & recommended rules SPs
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. HR Recruitment & Scheduling Platform-User FK Compatibility
-- ----------------------------------------------------------------------------
ALTER TABLE IF EXISTS public.recruitment_interviews DROP CONSTRAINT IF EXISTS recruitment_interviews_created_by_fkey;
ALTER TABLE IF EXISTS public.recruitment_interview_panel DROP CONSTRAINT IF EXISTS recruitment_interview_panel_interviewer_id_fkey;
ALTER TABLE IF EXISTS public.recruitment_stage_history DROP CONSTRAINT IF EXISTS recruitment_stage_history_changed_by_fkey;
ALTER TABLE IF EXISTS public.recruitment_activity_logs DROP CONSTRAINT IF EXISTS recruitment_activity_logs_performed_by_fkey;
ALTER TABLE IF EXISTS public.notifications DROP CONSTRAINT IF EXISTS notifications_user_id_fkey;
ALTER TABLE IF EXISTS public.schedules DROP CONSTRAINT IF EXISTS schedules_created_by_fkey;
ALTER TABLE IF EXISTS public.schedules DROP CONSTRAINT IF EXISTS schedules_organizer_id_fkey;
ALTER TABLE IF EXISTS public.schedule_participants DROP CONSTRAINT IF EXISTS schedule_participants_user_id_fkey;
ALTER TABLE IF EXISTS public.live_chat_automation_rules DROP CONSTRAINT IF EXISTS live_chat_automation_rules_created_by_fkey;
ALTER TABLE IF EXISTS public.live_chat_automation_rules DROP CONSTRAINT IF EXISTS live_chat_automation_rules_updated_by_fkey;

CREATE OR REPLACE FUNCTION public.fn_hr_get_interviewers(
    p_institute_id UUID,
    p_query TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE
AS $$
DECLARE
    v_term TEXT := NULLIF(TRIM(COALESCE(p_query, '')), '');
    v_dept TEXT := NULLIF(TRIM(COALESCE(p_department, '')), '');
    v_rows JSONB := '[]'::jsonb;
BEGIN
    WITH combined AS (
        SELECT p.id, p.full_name, p.email, p.role, p.department, p.designation, p.avatar_url
        FROM public.profiles p
        WHERE p.institute_id = p_institute_id
          AND LOWER(COALESCE(p.role, '')) NOT IN ('student', 'parent', 'student_parent')
          AND LOWER(COALESCE(p.status, 'active')) = 'active'
        UNION ALL
        SELECT pu.id, pu.full_name, pu.email,
               CASE WHEN pu.is_platform_owner THEN 'platform_owner' ELSE 'platform_admin' END AS role,
               pu.department, pu.designation, pu.avatar_url
        FROM public.platform_users pu
        WHERE pu.deleted_at IS NULL
          AND LOWER(COALESCE(pu.status, 'active')) = 'active'
          AND EXISTS (SELECT 1 FROM public.institutes i WHERE i.id = p_institute_id AND i.partner_id = pu.partner_id)
          AND NOT EXISTS (
              SELECT 1 FROM public.profiles p2
              WHERE p2.institute_id = p_institute_id
                AND (p2.id = pu.id OR LOWER(COALESCE(p2.email, '')) = LOWER(COALESCE(pu.email, '')))
          )
    ),
    dedup AS (
        SELECT DISTINCT ON (COALESCE(NULLIF(LOWER(TRIM(email)), ''), id::text))
            id, full_name, email, role, department, designation, avatar_url
        FROM combined
        ORDER BY COALESCE(NULLIF(LOWER(TRIM(email)), ''), id::text), id ASC
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', d.id,
            'full_name', d.full_name,
            'email', d.email,
            'role', d.role,
            'department', d.department,
            'designation', d.designation,
            'avatar_url', d.avatar_url
        ) ORDER BY d.full_name ASC
    ), '[]'::jsonb)
    INTO v_rows
    FROM dedup d
    WHERE (v_term IS NULL OR (
        COALESCE(d.full_name, '') ILIKE '%' || v_term || '%'
        OR COALESCE(d.email, '') ILIKE '%' || v_term || '%'
        OR COALESCE(d.department, '') ILIKE '%' || v_term || '%'
        OR COALESCE(d.designation, '') ILIKE '%' || v_term || '%'
        OR COALESCE(d.role, '') ILIKE '%' || v_term || '%'
    ))
      AND (v_dept IS NULL OR LOWER(v_dept) = 'all' OR d.department = v_dept);

    RETURN v_rows;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_hr_get_interviewers(UUID, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_hr_get_interviewers(UUID, TEXT, TEXT) TO postgres, service_role;


-- ----------------------------------------------------------------------------
-- 2. Live Chat Agents, Staff, Teams & Lookups Deduplication
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_agents_and_teams(
    p_institute_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_agents JSONB := '[]'::jsonb;
    v_staff JSONB := '[]'::jsonb;
    v_teams JSONB := '[]'::jsonb;
    v_roles JSONB := '[]'::jsonb;
    v_depts JSONB := '[]'::jsonb;
    v_avail JSONB := '[]'::jsonb;
BEGIN
    WITH dedup_profiles AS (
        SELECT DISTINCT ON (ap.profile_id)
            ap.*
        FROM public.live_chat_agent_profiles ap
        WHERE (p_institute_id IS NULL OR COALESCE(ap.institute_id, p_institute_id) = p_institute_id)
        ORDER BY ap.profile_id, ap.is_enabled DESC, ap.updated_at DESC
    ),
    dedup_users AS (
        SELECT DISTINCT ON (COALESCE(NULLIF(LOWER(TRIM(p.email)), ''), p.id::text))
            p.id, p.full_name, p.email, p.role, p.institute_id
        FROM public.profiles p
        WHERE (p_institute_id IS NULL OR p.institute_id = p_institute_id)
          AND LOWER(COALESCE(p.role, '')) NOT IN ('student', 'parent', 'student_parent')
          AND LOWER(COALESCE(p.status, 'active')) = 'active'
        ORDER BY COALESCE(NULLIF(LOWER(TRIM(p.email)), ''), p.id::text), p.id ASC
    )
    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_agents
    FROM (
        SELECT jsonb_build_object(
            'profile_id', u.id,
            'full_name', u.full_name,
            'email', u.email,
            'role', u.role,
            'role_label', COALESCE(NULLIF(TRIM(ar.display_name), ''), INITCAP(REPLACE(COALESCE(u.role, 'staff'), '_', ' '))),
            'availability', COALESCE(ap.availability, 'Offline'),
            'is_enabled', COALESCE(ap.is_enabled, FALSE),
            'max_concurrent_chats', COALESCE(ap.max_concurrent_chats, 5),
            'departments', COALESCE(ap.departments, '["GENERAL"]'::jsonb),
            'active_chats', COUNT(c.id) FILTER (WHERE c.status NOT IN ('Resolved', 'Closed')),
            'resolved_chats', COUNT(c.id) FILTER (WHERE c.status IN ('Resolved', 'Closed')),
            'avg_response_seconds', ROUND(COALESCE(AVG(EXTRACT(EPOCH FROM (c.first_response_at - c.created_at))) FILTER (WHERE c.first_response_at IS NOT NULL), 0)::NUMERIC, 1),
            'avg_rating', ROUND(COALESCE(AVG(c.csat_rating) FILTER (WHERE c.csat_rating IS NOT NULL), 0)::NUMERIC, 2)
        ) AS row_obj
        FROM dedup_profiles ap
        JOIN dedup_users u ON u.id = ap.profile_id
        LEFT JOIN LATERAL (
            SELECT ar2.display_name
            FROM public.app_roles ar2
            WHERE LOWER(ar2.name) = LOWER(u.role) OR UPPER(ar2.code) = UPPER(u.role)
            ORDER BY (ar2.institute_id = u.institute_id) DESC NULLS LAST,
                     (NULLIF(TRIM(ar2.display_name), '') IS NOT NULL) DESC
            LIMIT 1
        ) ar ON TRUE
        LEFT JOIN public.live_chat_conversations c
          ON c.assigned_agent_id = u.id
         AND (p_institute_id IS NULL OR c.institute_id = p_institute_id)
        GROUP BY u.id, u.full_name, u.email, u.role, ar.display_name, ap.availability, ap.is_enabled, ap.max_concurrent_chats, ap.departments
        ORDER BY ap.is_enabled DESC, u.full_name ASC
    ) sub;

    WITH dedup_staff AS (
        SELECT DISTINCT ON (COALESCE(NULLIF(LOWER(TRIM(p.email)), ''), p.id::text))
            p.id, p.full_name, p.email, p.role, p.institute_id
        FROM public.profiles p
        WHERE (p_institute_id IS NULL OR p.institute_id = p_institute_id)
          AND LOWER(COALESCE(p.role, '')) NOT IN ('student', 'parent', 'student_parent')
          AND LOWER(COALESCE(p.status, 'active')) = 'active'
        ORDER BY COALESCE(NULLIF(LOWER(TRIM(p.email)), ''), p.id::text), p.id ASC
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'profile_id', s.id,
            'full_name', s.full_name,
            'email', s.email,
            'role', s.role,
            'role_label', COALESCE(NULLIF(TRIM(ar.display_name), ''), INITCAP(REPLACE(COALESCE(s.role, 'staff'), '_', ' '))),
            'is_assigned', (ap.profile_id IS NOT NULL),
            'is_enabled', COALESCE(ap.is_enabled, FALSE),
            'availability', COALESCE(ap.availability, 'Offline'),
            'max_concurrent_chats', COALESCE(ap.max_concurrent_chats, 5),
            'departments', COALESCE(ap.departments, '["GENERAL"]'::jsonb)
        ) ORDER BY (ap.profile_id IS NOT NULL) DESC, s.full_name ASC
    ), '[]'::jsonb)
    INTO v_staff
    FROM dedup_staff s
    LEFT JOIN LATERAL (
        SELECT ar2.display_name
        FROM public.app_roles ar2
        WHERE LOWER(ar2.name) = LOWER(s.role) OR UPPER(ar2.code) = UPPER(s.role)
        ORDER BY (ar2.institute_id = s.institute_id) DESC NULLS LAST,
                 (NULLIF(TRIM(ar2.display_name), '') IS NOT NULL) DESC
        LIMIT 1
    ) ar ON TRUE
    LEFT JOIN LATERAL (
        SELECT ap2.profile_id, ap2.is_enabled, ap2.availability, ap2.max_concurrent_chats, ap2.departments
        FROM public.live_chat_agent_profiles ap2
        WHERE ap2.profile_id = s.id
          AND (p_institute_id IS NULL OR COALESCE(ap2.institute_id, p_institute_id) = p_institute_id)
        ORDER BY ap2.is_enabled DESC, ap2.updated_at DESC
        LIMIT 1
    ) ap ON TRUE;

    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_teams
    FROM (
        SELECT to_jsonb(t) || jsonb_build_object(
            'members', COALESCE(
                (
                    SELECT jsonb_agg(
                        jsonb_build_object(
                            'profile_id', mbr.id,
                            'full_name', mbr.full_name,
                            'role', mbr.role,
                            'role_label', COALESCE(NULLIF(TRIM(ar.display_name), ''), INITCAP(REPLACE(COALESCE(mbr.role, 'staff'), '_', ' '))),
                            'availability', COALESCE(ap.availability, 'Offline'),
                            'is_enabled', COALESCE(ap.is_enabled, FALSE)
                        ) ORDER BY mbr.full_name ASC
                    )
                    FROM (
                        SELECT DISTINCT ON (p.id)
                            p.id, p.full_name, p.role, p.institute_id
                        FROM public.live_chat_team_members tm
                        JOIN public.profiles p ON p.id = tm.profile_id
                        WHERE tm.team_id = t.id
                    ) mbr
                    LEFT JOIN LATERAL (
                        SELECT ar2.display_name
                        FROM public.app_roles ar2
                        WHERE LOWER(ar2.name) = LOWER(mbr.role) OR UPPER(ar2.code) = UPPER(mbr.role)
                        ORDER BY (ar2.institute_id = mbr.institute_id) DESC NULLS LAST,
                                 (NULLIF(TRIM(ar2.display_name), '') IS NOT NULL) DESC
                        LIMIT 1
                    ) ar ON TRUE
                    LEFT JOIN public.live_chat_agent_profiles ap ON ap.profile_id = mbr.id
                ),
                '[]'::jsonb
            )
        ) AS row_obj
        FROM public.live_chat_teams t
        WHERE (p_institute_id IS NULL OR t.institute_id = p_institute_id)
        ORDER BY t.created_at ASC
    ) sub;

    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_roles
    FROM (
        SELECT DISTINCT ON (UPPER(code))
            jsonb_build_object(
                'code', code,
                'name', name,
                'label', COALESCE(NULLIF(TRIM(display_name), ''), INITCAP(REPLACE(name, '_', ' ')))
            ) AS row_obj
        FROM public.app_roles
        WHERE LOWER(COALESCE(status, 'active')) = 'active'
          AND LOWER(name) NOT IN ('student', 'parent')
        ORDER BY UPPER(code), (NULLIF(TRIM(display_name), '') IS NOT NULL) DESC
    ) sub;

    v_depts := COALESCE(public.fn_get_standard_departments(p_institute_id)->'data', '[]'::jsonb);
    v_avail := COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'CHAT_AGENT_AVAILABILITY', FALSE)->'values', '[]'::jsonb);

    RETURN jsonb_build_object(
        'success', TRUE,
        'agents', v_agents,
        'institute_staff', v_staff,
        'teams', v_teams,
        'roles', v_roles,
        'departments', v_depts,
        'availabilities', v_avail
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_lookups(
    p_institute_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_statuses JSONB;
    v_avail JSONB;
    v_strategies JSONB;
    v_kb_types JSONB;
    v_priorities JSONB;
    v_categories JSONB;
    v_languages JSONB;
    v_depts JSONB;
    v_roles JSONB := '[]'::jsonb;
    v_models JSONB := '[]'::jsonb;
    v_staff JSONB := '[]'::jsonb;
    v_lang_vals JSONB := '[]'::jsonb;
BEGIN
    v_statuses := COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'CHAT_CONVERSATION_STATUS', FALSE)->'values', '[]'::jsonb);
    v_avail := COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'CHAT_AGENT_AVAILABILITY', FALSE)->'values', '[]'::jsonb);
    v_strategies := COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'CHAT_ASSIGN_STRATEGY', FALSE)->'values', '[]'::jsonb);
    v_kb_types := COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'KB_CONTENT_TYPE', FALSE)->'values', '[]'::jsonb);
    v_priorities := COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'CONTACT_PRIORITY', FALSE)->'values', '[]'::jsonb);
    v_categories := COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'CONTACT_ENQUIRY_CATEGORY', FALSE)->'values', '[]'::jsonb);
    v_languages := COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'CONTACT_LANGUAGE', FALSE)->'values', '[]'::jsonb);
    v_depts := COALESCE(public.fn_get_standard_departments(p_institute_id)->'data', '[]'::jsonb);

    v_lang_vals := v_languages;
    IF jsonb_array_length(v_lang_vals) = 0 THEN
        v_lang_vals := '[
            {"code": "English", "label": "English"},
            {"code": "Hindi", "label": "Hindi"},
            {"code": "Spanish", "label": "Spanish"},
            {"code": "French", "label": "French"}
        ]'::jsonb;
    END IF;

    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_roles
    FROM (
        SELECT DISTINCT ON (UPPER(code))
            jsonb_build_object(
                'code', code,
                'name', name,
                'label', COALESCE(NULLIF(TRIM(display_name), ''), INITCAP(REPLACE(name, '_', ' ')))
            ) AS row_obj
        FROM public.app_roles
        WHERE LOWER(COALESCE(status, 'active')) = 'active'
          AND LOWER(name) NOT IN ('student', 'parent')
        ORDER BY UPPER(code), (NULLIF(TRIM(display_name), '') IS NOT NULL) DESC
    ) sub;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', id,
            'provider_name', provider_name,
            'model_name', model_name,
            'display_name', display_name,
            'is_default', is_default
        ) ORDER BY is_default DESC, display_name ASC
    ), '[]'::jsonb)
    INTO v_models
    FROM public.ai_provider_configs
    WHERE is_enabled = TRUE;

    WITH dedup_staff AS (
        SELECT DISTINCT ON (COALESCE(NULLIF(LOWER(TRIM(p.email)), ''), p.id::text))
            p.id, p.full_name, p.email, p.role, p.institute_id
        FROM public.profiles p
        WHERE (p_institute_id IS NULL OR p.institute_id = p_institute_id)
          AND LOWER(COALESCE(p.role, '')) NOT IN ('student', 'parent', 'student_parent')
          AND LOWER(COALESCE(p.status, 'active')) = 'active'
        ORDER BY COALESCE(NULLIF(LOWER(TRIM(p.email)), ''), p.id::text), p.id ASC
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', s.id,
            'full_name', s.full_name,
            'email', s.email,
            'role', s.role,
            'role_label', COALESCE(NULLIF(TRIM(ar.display_name), ''), INITCAP(REPLACE(COALESCE(s.role, 'staff'), '_', ' ')))
        ) ORDER BY s.full_name ASC
    ), '[]'::jsonb)
    INTO v_staff
    FROM dedup_staff s
    LEFT JOIN LATERAL (
        SELECT ar2.display_name
        FROM public.app_roles ar2
        WHERE LOWER(ar2.name) = LOWER(s.role) OR UPPER(ar2.code) = UPPER(s.role)
        ORDER BY (ar2.institute_id = s.institute_id) DESC NULLS LAST,
                 (NULLIF(TRIM(ar2.display_name), '') IS NOT NULL) DESC
        LIMIT 1
    ) ar ON TRUE;

    RETURN jsonb_build_object(
        'success', TRUE,
        'statuses', v_statuses,
        'availabilities', v_avail,
        'strategies', v_strategies,
        'kb_types', v_kb_types,
        'priorities', v_priorities,
        'categories', v_categories,
        'departments', v_depts,
        'roles', v_roles,
        'languages', v_lang_vals,
        'kb_statuses', '[
            {"code": "PUBLISHED", "label": "Published"},
            {"code": "DRAFT", "label": "Draft"}
        ]'::jsonb,
        'identity_collection_modes', '[
            {"code": "BEFORE_HANDOVER", "label": "Collect Identity Before Handover"},
            {"code": "BEFORE_CHAT", "label": "Collect Identity Before Chat"},
            {"code": "OPTIONAL", "label": "Optional Identity"}
        ]'::jsonb,
        'ai_models', v_models,
        'staff', v_staff
    );
END;
$$;


-- ----------------------------------------------------------------------------
-- 3. Live Chat Visitor OTP Verification + Automation Engine SPs
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.live_chat_visitor_otps (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID,
    conversation_id UUID REFERENCES public.live_chat_conversations(id) ON DELETE CASCADE,
    target_value TEXT NOT NULL,
    channel TEXT NOT NULL DEFAULT 'email',
    otp_hash TEXT NOT NULL,
    attempts INTEGER NOT NULL DEFAULT 0,
    expires_at TIMESTAMPTZ NOT NULL DEFAULT (NOW() + INTERVAL '10 minutes'),
    verified_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_lc_visitor_otps_lookup
    ON public.live_chat_visitor_otps (LOWER(target_value), channel, created_at DESC);

ALTER TABLE public.live_chat_visitor_otps ENABLE ROW LEVEL SECURITY;
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies WHERE tablename = 'live_chat_visitor_otps' AND policyname = 'sr_full_live_chat_visitor_otps'
    ) THEN
        CREATE POLICY sr_full_live_chat_visitor_otps ON public.live_chat_visitor_otps TO service_role USING (true) WITH CHECK (true);
    END IF;
END $$;

CREATE OR REPLACE FUNCTION public.fn_lc_visitor_create_otp(
    p_institute_id UUID,
    p_conversation_id UUID,
    p_channel TEXT,
    p_target_value TEXT,
    p_otp_hash TEXT,
    p_ttl_seconds INTEGER DEFAULT 600
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_norm_target TEXT := LOWER(TRIM(COALESCE(p_target_value, '')));
    v_channel TEXT := LOWER(TRIM(COALESCE(p_channel, 'email')));
    v_recent_count INT := 0;
    v_row public.live_chat_visitor_otps%ROWTYPE;
BEGIN
    IF v_norm_target = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Target email or phone is required');
    END IF;

    SELECT COUNT(*) INTO v_recent_count
    FROM public.live_chat_visitor_otps
    WHERE LOWER(target_value) = v_norm_target
      AND channel = v_channel
      AND created_at > (NOW() - INTERVAL '45 seconds');

    IF v_recent_count > 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 429, 'error', 'Please wait 45 seconds before requesting another OTP.');
    END IF;

    INSERT INTO public.live_chat_visitor_otps (
        institute_id, conversation_id, target_value, channel, otp_hash, expires_at
    ) VALUES (
        p_institute_id, p_conversation_id, v_norm_target, v_channel, p_otp_hash, NOW() + make_interval(secs => GREATEST(120, COALESCE(p_ttl_seconds, 600)))
    )
    RETURNING * INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'id', v_row.id::text, 'expires_at', v_row.expires_at);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_visitor_verify_otp(
    p_channel TEXT,
    p_target_value TEXT,
    p_otp_hash TEXT,
    p_conversation_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_norm_target TEXT := LOWER(TRIM(COALESCE(p_target_value, '')));
    v_channel TEXT := LOWER(TRIM(COALESCE(p_channel, 'email')));
    v_row public.live_chat_visitor_otps%ROWTYPE;
BEGIN
    SELECT * INTO v_row
    FROM public.live_chat_visitor_otps
    WHERE LOWER(target_value) = v_norm_target
      AND channel = v_channel
      AND (p_conversation_id IS NULL OR conversation_id IS NULL OR conversation_id = p_conversation_id)
      AND verified_at IS NULL
      AND expires_at > NOW()
    ORDER BY created_at DESC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'OTP expired or not found. Request a new code.');
    END IF;

    IF v_row.attempts >= 5 THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 429, 'error', 'Too many failed OTP attempts. Request a new verification code.');
    END IF;

    IF v_row.otp_hash <> p_otp_hash THEN
        UPDATE public.live_chat_visitor_otps SET attempts = attempts + 1 WHERE id = v_row.id;
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Invalid verification OTP code.');
    END IF;

    UPDATE public.live_chat_visitor_otps SET verified_at = NOW() WHERE id = v_row.id;
    RETURN jsonb_build_object('success', TRUE, 'verified', TRUE, 'channel', v_channel, 'target_value', v_norm_target);
END;
$$;

REVOKE ALL ON FUNCTION public.fn_lc_visitor_create_otp(UUID, UUID, TEXT, TEXT, TEXT, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_lc_visitor_create_otp(UUID, UUID, TEXT, TEXT, TEXT, INTEGER) TO postgres, service_role;
REVOKE ALL ON FUNCTION public.fn_lc_visitor_verify_otp(TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_lc_visitor_verify_otp(TEXT, TEXT, TEXT, UUID) TO postgres, service_role;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_list_automation_rules(
    p_institute_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE sql STABLE
AS $$
    SELECT COALESCE(
        jsonb_agg(
            to_jsonb(r) || jsonb_build_object(
                'execution_count', COALESCE((
                    SELECT COUNT(*) FROM public.live_chat_automation_logs l WHERE l.rule_id = r.id
                ), 0),
                'last_triggered_at', (
                    SELECT MAX(l.created_at) FROM public.live_chat_automation_logs l WHERE l.rule_id = r.id
                )
            )
            ORDER BY r.execution_order ASC, r.created_at DESC
        ),
        '[]'::jsonb
    )
    FROM public.live_chat_automation_rules r
    WHERE (p_institute_id IS NULL OR r.institute_id = p_institute_id);
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_list_automation_logs(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_limit integer DEFAULT 50
)
RETURNS jsonb
LANGUAGE sql STABLE
AS $$
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', l.id::text,
                'rule_id', l.rule_id::text,
                'rule_name', COALESCE(r.rule_name, 'Automation Rule'),
                'trigger_event', COALESCE(l.trigger_event, r.trigger_event, 'ON_VISITOR_MESSAGE'),
                'conversation_id', l.conversation_id::text,
                'reference_number', c.reference_number,
                'execution_key', l.execution_key,
                'action_result', l.action_result,
                'executed_at', l.created_at
            )
            ORDER BY l.created_at DESC
        ),
        '[]'::jsonb
    )
    FROM (
        SELECT l2.*
        FROM public.live_chat_automation_logs l2
        WHERE (p_institute_id IS NULL OR l2.institute_id = p_institute_id)
        ORDER BY l2.created_at DESC
        LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 50), 200))
    ) l
    LEFT JOIN public.live_chat_automation_rules r ON r.id = l.rule_id
    LEFT JOIN public.live_chat_conversations c ON c.id = l.conversation_id;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_seed_recommended_automation_rules(
    p_institute_id uuid,
    p_actor_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_eff_inst UUID := COALESCE(p_institute_id, (SELECT id FROM public.institutes ORDER BY created_at ASC LIMIT 1));
    v_inserted INT := 0;
BEGIN
    IF v_eff_inst IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'inserted', 0, 'error', 'No institute context');
    END IF;

    INSERT INTO public.live_chat_automation_rules (
        institute_id, rule_name, description, trigger_event, condition_json, action_json, execution_order, is_active, created_by, updated_by
    )
    SELECT v_eff_inst, seed.rule_name, seed.description, seed.trigger_event, seed.condition_json, seed.action_json, seed.execution_order, TRUE, p_actor_id, p_actor_id
    FROM (
        VALUES
        (
            'Admissions & Fee Enquiry Fast-Track',
            'Surfaces Admissions Portal action card and high priority routing for fee structure or admission questions.',
            'ON_VISITOR_MESSAGE',
            '{"keywords":["admission","fees","fee structure","apply","enroll","scholarship"]}'::jsonb,
            '{"tag":"ADMISSIONS_LEAD","priority":"High","quick_action_label":"Admissions Portal","quick_action_route":"/admissions","ring_advisors":true}'::jsonb,
            10
        ),
        (
            'Instant Live Advisor Handover',
            'Automatically alerts available online staff and surfaces live agent request when visitor asks for human help.',
            'ON_VISITOR_MESSAGE',
            '{"keywords":["live agent","human","real person","talk to agent","callback","call me","speak to"]}'::jsonb,
            '{"tag":"HANDOVER_REQUESTED","priority":"Urgent","trigger_handover":true,"ring_advisors":true,"quick_action_label":"Talk to Live Agent","quick_action_route":"__handover__"}'::jsonb,
            5
        ),
        (
            'Campus Visit & Consultation Reminder',
            'Offers one-click contact/demo booking when visitors ask to visit or schedule a tour.',
            'ON_VISITOR_MESSAGE',
            '{"keywords":["visit","demo","schedule","meeting","tour"]}'::jsonb,
            '{"tag":"CAMPUS_VISIT","priority":"Medium","quick_action_label":"Book a Meeting","quick_action_route":"/contact"}'::jsonb,
            25
        )
    ) AS seed(rule_name, description, trigger_event, condition_json, action_json, execution_order)
    WHERE NOT EXISTS (
        SELECT 1 FROM public.live_chat_automation_rules ex
        WHERE ex.institute_id = v_eff_inst
          AND LOWER(ex.rule_name) = LOWER(seed.rule_name)
    );

    GET DIAGNOSTICS v_inserted = ROW_COUNT;

    RETURN jsonb_build_object(
        'success', TRUE,
        'inserted', v_inserted,
        'data', public.fn_lc_admin_list_automation_rules(v_eff_inst)
    );
END;
$$;

REVOKE ALL ON FUNCTION public.fn_lc_admin_list_automation_logs(UUID, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_lc_admin_list_automation_logs(UUID, INTEGER) TO postgres, service_role;
REVOKE ALL ON FUNCTION public.fn_lc_seed_recommended_automation_rules(UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_lc_seed_recommended_automation_rules(UUID, UUID) TO postgres, service_role;

COMMIT;
