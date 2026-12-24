-- 037_institute_full_status_transitions.sql
-- Purpose:
--   1. Allow 'inactive' inside institute_subscriptions_status_check alongside 'trial',
--      'active', 'grace_period', 'expired', 'suspended', 'cancelled', 'archived'.
--   2. Guarantee non-destructive fn_platform_delete_institute (sets subscription_status='archived',
--      preserves archived_status & archived_custom_domain, releases active custom domains cleanly)
--      and fn_platform_restore_institute.
--   3. Upgrade fn_platform_update_institute_status so Partner/Platform admins can change an
--      institute to ANY lifecycle status ('active', 'trial', 'grace_period', 'suspended',
--      'inactive', 'expired', 'archived'/'archive', 'restore') safely with domain sync.

BEGIN;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'institute_subscriptions_status_check') THEN
        ALTER TABLE public.institute_subscriptions DROP CONSTRAINT institute_subscriptions_status_check;
    END IF;
    ALTER TABLE public.institute_subscriptions
        ADD CONSTRAINT institute_subscriptions_status_check
        CHECK (status = ANY (ARRAY[
            'trial'::text,
            'active'::text,
            'grace_period'::text,
            'expired'::text,
            'suspended'::text,
            'inactive'::text,
            'cancelled'::text,
            'archived'::text
        ]));
END $$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_institute(
    p_institute_id UUID,
    p_actor_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_name TEXT;
    v_cur_status TEXT;
    v_prev_domain TEXT;
    v_domains TEXT[];
BEGIN
    SELECT
        s.name,
        NULLIF(LOWER(TRIM(COALESCE(s.subscription_status, ''))), ''),
        COALESCE(
            NULLIF(TRIM(s.custom_domain), ''),
            (SELECT d.domain FROM public.institute_domains d WHERE d.institute_id = p_institute_id ORDER BY d.is_primary DESC, d.created_at ASC LIMIT 1)
        )
    INTO v_name, v_cur_status, v_prev_domain
    FROM public.institutes s
    WHERE s.id = p_institute_id AND s.deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Institute not found or already archived');
    END IF;

    SELECT COALESCE(array_agg(DISTINCT dom), ARRAY[]::TEXT[]) INTO v_domains
    FROM (
        SELECT domain AS dom FROM public.institute_domains WHERE institute_id = p_institute_id
        UNION ALL
        SELECT custom_domain AS dom FROM public.institutes WHERE id = p_institute_id AND NULLIF(TRIM(custom_domain), '') IS NOT NULL
    ) q
    WHERE NULLIF(TRIM(dom), '') IS NOT NULL;

    DELETE FROM public.institute_domains
    WHERE institute_id = p_institute_id;

    IF to_regclass('public.institute_admin_invitations') IS NOT NULL THEN
        UPDATE public.institute_admin_invitations
        SET status = 'revoked'
        WHERE institute_id = p_institute_id AND status = 'pending';
    END IF;

    UPDATE public.institute_subscriptions
    SET status = 'archived', updated_at = NOW()
    WHERE institute_id = p_institute_id;

    DELETE FROM public.user_active_sessions
    WHERE user_id IN (
        SELECT p.id FROM public.profiles p
        WHERE p.institute_id = p_institute_id
          AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)
    );

    UPDATE public.profiles p
    SET status = 'Inactive', updated_at = NOW()
    WHERE p.institute_id = p_institute_id
      AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id);

    UPDATE public.institutes
    SET deleted_at = NOW(),
        deleted_by = p_actor_id,
        archived_status = COALESCE(NULLIF(v_cur_status, 'archived'), archived_status, 'active'),
        archived_custom_domain = COALESCE(v_prev_domain, archived_custom_domain),
        subscription_status = 'archived',
        custom_domain = NULL,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_institute_id;

    INSERT INTO public.subscription_events (institute_id, event_type, new_status, actor_id, reason)
    VALUES (p_institute_id, 'archived', 'archived', p_actor_id, 'Institute soft-deleted / archived');

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', p_institute_id,
        'name', v_name,
        'archived_domain', v_prev_domain,
        'released_domains', to_jsonb(v_domains)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_restore_institute(
    p_institute_id UUID,
    p_actor_id UUID DEFAULT NULL::UUID,
    p_partner_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_inst RECORD;
    v_restore_status TEXT;
    v_prev_domain TEXT;
    v_restored_domain TEXT := NULL;
    v_domain_conflict BOOLEAN := FALSE;
    v_domain_conflict_error TEXT := NULL;
    v_dom_check JSONB;
    v_upsert_res JSONB;
BEGIN
    SELECT * INTO v_inst FROM public.institutes WHERE id = p_institute_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Institute not found');
    END IF;

    IF p_partner_id IS NOT NULL AND v_inst.partner_id IS DISTINCT FROM p_partner_id THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Access denied: institute belongs to another partner');
    END IF;

    IF v_inst.deleted_at IS NULL AND LOWER(COALESCE(v_inst.subscription_status, '')) NOT IN ('archived', 'cancelled') THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'Institute is already active');
    END IF;

    v_restore_status := LOWER(COALESCE(NULLIF(v_inst.archived_status, ''), 'active'));
    IF v_restore_status NOT IN ('active', 'trial', 'grace_period', 'suspended', 'inactive') THEN
        v_restore_status := 'active';
    END IF;

    v_prev_domain := NULLIF(TRIM(COALESCE(NULLIF(v_inst.archived_custom_domain, ''), v_inst.custom_domain)), '');

    UPDATE public.institutes
    SET deleted_at = NULL,
        deleted_by = NULL,
        subscription_status = v_restore_status,
        custom_domain = NULL,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_institute_id;

    UPDATE public.institute_subscriptions
    SET status = CASE WHEN v_restore_status IN ('trial', 'grace_period', 'suspended', 'inactive') THEN v_restore_status ELSE 'active' END,
        updated_at = NOW()
    WHERE institute_id = p_institute_id;

    UPDATE public.profiles p
    SET status = 'Active', updated_at = NOW()
    WHERE p.institute_id = p_institute_id
      AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id);

    IF v_prev_domain IS NOT NULL THEN
        v_dom_check := public.fn_assert_edu_domain_available(v_prev_domain, p_institute_id);
        IF COALESCE((v_dom_check->>'available')::boolean, FALSE) IS TRUE THEN
            v_upsert_res := public.fn_platform_domain_upsert(
                p_institute_id,
                v_prev_domain,
                'admin',
                TRUE,
                TRUE,
                TRUE,
                p_actor_id,
                NULL
            );
            IF COALESCE((v_upsert_res->>'success')::boolean, FALSE) IS TRUE THEN
                v_restored_domain := v_dom_check->>'domain';
            ELSE
                v_domain_conflict := TRUE;
                v_domain_conflict_error := v_upsert_res->>'error';
            END IF;
        ELSE
            v_domain_conflict := TRUE;
            v_domain_conflict_error := v_dom_check->>'error';
        END IF;
    END IF;

    INSERT INTO public.subscription_events (institute_id, event_type, new_status, actor_id, reason)
    VALUES (
        p_institute_id,
        'restored',
        v_restore_status,
        p_actor_id,
        CASE
            WHEN v_domain_conflict THEN 'Restored from archive without previous domain (already reassigned elsewhere)'
            ELSE 'Restored from archive'
        END
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', p_institute_id,
        'name', v_inst.name,
        'status', v_restore_status,
        'restored_domain', v_restored_domain,
        'previous_domain', v_prev_domain,
        'domain_conflict_skipped', v_domain_conflict,
        'domain_conflict_reason', v_domain_conflict_error
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_update_institute_status(
    p_institute_id uuid,
    p_action text,
    p_reason text,
    p_actor_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_action TEXT := LOWER(TRIM(COALESCE(p_action, '')));
    v_reason TEXT := NULLIF(TRIM(COALESCE(p_reason, '')), '');
    v_prev_status TEXT;
    v_new_status TEXT;
    v_deleted_at TIMESTAMPTZ;
    v_sub_res JSONB;
BEGIN
    IF v_action IN ('archive', 'archived', 'terminate', 'soft_delete') THEN
        v_sub_res := public.fn_platform_delete_institute(p_institute_id, p_actor_id);
        IF COALESCE((v_sub_res->>'success')::boolean, FALSE) IS FALSE THEN
            RETURN v_sub_res;
        END IF;
        RETURN jsonb_build_object(
            'success', TRUE,
            'id', p_institute_id,
            'new_status', 'archived',
            'archived', TRUE,
            'archived_domain', v_sub_res->>'archived_domain',
            'released_domains', COALESCE(v_sub_res->'released_domains', '[]'::jsonb)
        );
    END IF;

    IF v_action = 'restore' THEN
        v_sub_res := public.fn_platform_restore_institute(p_institute_id, p_actor_id, NULL);
        IF COALESCE((v_sub_res->>'success')::boolean, FALSE) IS FALSE THEN
            RETURN v_sub_res;
        END IF;
        RETURN jsonb_build_object(
            'success', TRUE,
            'id', p_institute_id,
            'new_status', COALESCE(v_sub_res->>'status', 'active'),
            'restored_domain', v_sub_res->>'restored_domain',
            'domain_conflict_skipped', COALESCE((v_sub_res->>'domain_conflict_skipped')::boolean, FALSE)
        );
    END IF;

    SELECT COALESCE(subscription_status, 'active'), deleted_at
    INTO v_prev_status, v_deleted_at
    FROM public.institutes
    WHERE id = p_institute_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Institute not found');
    END IF;

    IF v_action IN ('activate', 'reactivate', 'active') THEN
        v_new_status := 'active';
    ELSIF v_action = 'trial' THEN
        v_new_status := 'trial';
    ELSIF v_action IN ('grace_period', 'grace') THEN
        v_new_status := 'grace_period';
    ELSIF v_action IN ('suspend', 'suspended') THEN
        IF v_reason IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Suspension reason is mandatory');
        END IF;
        v_new_status := 'suspended';
    ELSIF v_action IN ('inactive', 'deactivate') THEN
        v_new_status := 'inactive';
    ELSIF v_action = 'expired' THEN
        v_new_status := 'expired';
    ELSE
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'Invalid action/status. Allowed: active, trial, grace_period, suspended, inactive, expired, archived, restore.'
        );
    END IF;

    IF v_deleted_at IS NOT NULL OR LOWER(COALESCE(v_prev_status, '')) IN ('archived', 'cancelled') THEN
        v_sub_res := public.fn_platform_restore_institute(p_institute_id, p_actor_id, NULL);
        IF COALESCE((v_sub_res->>'success')::boolean, FALSE) IS FALSE THEN
            RETURN v_sub_res;
        END IF;
    END IF;

    IF v_new_status IN ('suspended', 'inactive', 'expired') THEN
        UPDATE public.institutes
        SET subscription_status = v_new_status,
            suspended_at = CASE WHEN v_new_status = 'suspended' THEN NOW() ELSE suspended_at END,
            suspended_reason = COALESCE(v_reason, CASE WHEN v_new_status = 'inactive' THEN 'Marked inactive by partner/platform admin' WHEN v_new_status = 'expired' THEN 'Subscription expired' ELSE suspended_reason END),
            suspended_by = CASE WHEN v_new_status = 'suspended' THEN p_actor_id ELSE suspended_by END,
            updated_at = NOW(),
            updated_by = p_actor_id
        WHERE id = p_institute_id;
    ELSE
        UPDATE public.institutes
        SET subscription_status = v_new_status,
            suspended_at = NULL,
            suspended_reason = NULL,
            suspended_by = NULL,
            activated_at = COALESCE(activated_at, NOW()),
            updated_at = NOW(),
            updated_by = p_actor_id
        WHERE id = p_institute_id;
    END IF;

    UPDATE public.institute_subscriptions
    SET status = v_new_status,
        updated_at = NOW(),
        updated_by = p_actor_id
    WHERE institute_id = p_institute_id;

    INSERT INTO public.subscription_events (institute_id, event_type, previous_status, new_status, actor_id, reason)
    VALUES (p_institute_id, v_new_status, v_prev_status, v_new_status, p_actor_id, COALESCE(v_reason, 'Status updated via partner control panel'));

    RETURN jsonb_build_object(
        'success', TRUE,
        'id', p_institute_id,
        'previous_status', v_prev_status,
        'new_status', v_new_status,
        'restored_domain', COALESCE(v_sub_res->>'restored_domain', NULL)
    );
END;
$$;

COMMIT;
