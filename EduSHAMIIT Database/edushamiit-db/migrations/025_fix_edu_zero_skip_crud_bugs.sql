-- ============================================================================
-- Migration 025: Campus Storage Bucket & Compliance True-Upsert SP Fixes
-- ============================================================================
SET search_path TO public, auth, extensions, storage;

-- 1. Ensure campus-attachments bucket exists alongside documents/avatars
DO $$
BEGIN
    IF to_regclass('storage.buckets') IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='storage' AND table_name='buckets' AND column_name='public') THEN
            INSERT INTO storage.buckets (id, name, public)
            VALUES ('campus-attachments', 'campus-attachments', TRUE)
            ON CONFLICT (id) DO NOTHING;
        ELSE
            INSERT INTO storage.buckets (id, name)
            VALUES ('campus-attachments', 'campus-attachments')
            ON CONFLICT (id) DO NOTHING;
        END IF;
    END IF;
END $$;

-- 2. True-upsert behavior for Compliance / DPDP SPs when an explicit UUID is passed
CREATE OR REPLACE FUNCTION public.fn_platform_upsert_agreement(
    p_agreement_id uuid, p_code text, p_agreement_type text, p_title text,
    p_summary text, p_is_mandatory boolean, p_status text, p_actor_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := COALESCE(p_agreement_id, gen_random_uuid());
BEGIN
    IF p_agreement_id IS NOT NULL THEN
        UPDATE public.institute_agreements
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            summary = COALESCE(p_summary, summary),
            agreement_type = COALESCE(NULLIF(TRIM(p_agreement_type), ''), agreement_type),
            is_mandatory = COALESCE(p_is_mandatory, is_mandatory),
            status = COALESCE(NULLIF(TRIM(p_status), ''), status),
            updated_at = NOW()
        WHERE id = p_agreement_id;
    END IF;

    IF p_agreement_id IS NULL OR NOT FOUND THEN
        INSERT INTO public.institute_agreements (id, code, agreement_type, title, summary, is_mandatory, status, created_by)
        VALUES (
            v_id,
            COALESCE(NULLIF(UPPER(TRIM(p_code)), ''), 'AGR-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', '') FROM 1 FOR 6))),
            COALESCE(NULLIF(TRIM(p_agreement_type), ''), 'msa_saas'),
            COALESCE(NULLIF(TRIM(p_title), ''), 'Platform Agreement'),
            p_summary,
            COALESCE(p_is_mandatory, TRUE),
            COALESCE(NULLIF(TRIM(p_status), ''), 'active'),
            p_actor_id
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_breach_incident(
    p_incident_id uuid, p_title text, p_severity text, p_status text,
    p_affected_institute_ids uuid[], p_affected_records_estimate integer,
    p_includes_children_data boolean, p_summary text, p_containment_actions text,
    p_dpdp_board_notified boolean, p_principals_notified boolean, p_actor_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := COALESCE(p_incident_id, gen_random_uuid());
    v_code TEXT := 'INC-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', '') FROM 1 FOR 6));
BEGIN
    IF p_incident_id IS NOT NULL THEN
        UPDATE public.data_breach_incidents
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            severity = COALESCE(p_severity, severity),
            status = COALESCE(p_status, status),
            affected_institute_ids = COALESCE(p_affected_institute_ids, affected_institute_ids),
            affected_records_estimate = COALESCE(p_affected_records_estimate, affected_records_estimate),
            includes_children_data = COALESCE(p_includes_children_data, includes_children_data),
            summary = COALESCE(p_summary, summary),
            containment_actions = COALESCE(p_containment_actions, containment_actions),
            dpdp_board_notified_at = CASE WHEN p_dpdp_board_notified THEN COALESCE(dpdp_board_notified_at, NOW()) ELSE dpdp_board_notified_at END,
            principals_notified_at = CASE WHEN p_principals_notified THEN COALESCE(principals_notified_at, NOW()) ELSE principals_notified_at END,
            resolved_at = CASE WHEN LOWER(COALESCE(p_status, '')) IN ('resolved', 'closed') THEN COALESCE(resolved_at, NOW()) ELSE resolved_at END,
            updated_at = NOW()
        WHERE id = p_incident_id;
    END IF;

    IF p_incident_id IS NULL OR NOT FOUND THEN
        INSERT INTO public.data_breach_incidents (
            id, incident_code, title, severity, status, affected_institute_ids, affected_records_estimate,
            includes_children_data, summary, containment_actions, reported_by
        )
        VALUES (
            v_id, v_code, COALESCE(NULLIF(TRIM(p_title), ''), 'Compliance Incident'),
            COALESCE(p_severity, 'medium'), COALESCE(p_status, 'investigating'),
            COALESCE(p_affected_institute_ids, ARRAY[]::uuid[]), COALESCE(p_affected_records_estimate, 0),
            COALESCE(p_includes_children_data, FALSE), p_summary, p_containment_actions, p_actor_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_dpdp_request(
    p_request_id uuid, p_institute_id uuid, p_subject_email text, p_subject_type text,
    p_request_type text, p_status text, p_description text, p_guardian_verification_status text,
    p_resolution_notes text, p_actor_id uuid, p_verified_by_method text DEFAULT NULL::text
) RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := COALESCE(p_request_id, gen_random_uuid());
    v_code TEXT := 'DPDP-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', '') FROM 1 FOR 6));
BEGIN
    IF p_request_id IS NOT NULL THEN
        UPDATE public.data_access_requests
        SET institute_id = COALESCE(p_institute_id, institute_id),
            subject_email = COALESCE(NULLIF(LOWER(TRIM(p_subject_email)), ''), subject_email),
            subject_type = COALESCE(NULLIF(TRIM(p_subject_type), ''), subject_type),
            request_type = COALESCE(NULLIF(TRIM(p_request_type), ''), request_type),
            status = COALESCE(NULLIF(TRIM(p_status), ''), status),
            description = COALESCE(NULLIF(TRIM(p_description), ''), description),
            guardian_verification_status = COALESCE(NULLIF(TRIM(p_guardian_verification_status), ''), guardian_verification_status),
            verified_by_method = COALESCE(NULLIF(TRIM(COALESCE(p_verified_by_method, '')), ''), verified_by_method),
            resolution_notes = COALESCE(p_resolution_notes, resolution_notes),
            handled_by = COALESCE(p_actor_id, handled_by),
            assigned_to = COALESCE(p_actor_id, assigned_to),
            completed_at = CASE WHEN LOWER(COALESCE(p_status, '')) = 'completed' THEN COALESCE(completed_at, NOW()) ELSE completed_at END,
            updated_at = NOW()
        WHERE id = p_request_id;
    END IF;

    IF p_request_id IS NULL OR NOT FOUND THEN
        INSERT INTO public.data_access_requests (
            id, request_code, institute_id, subject_email, subject_type, request_type, status,
            description, guardian_verification_status, verified_by_method, resolution_notes, handled_by, assigned_to
        )
        VALUES (
            v_id,
            v_code,
            p_institute_id,
            LOWER(TRIM(p_subject_email)),
            COALESCE(NULLIF(TRIM(p_subject_type), ''), 'parent_guardian'),
            COALESCE(NULLIF(TRIM(p_request_type), ''), 'access'),
            COALESCE(NULLIF(TRIM(p_status), ''), 'submitted'),
            p_description,
            COALESCE(NULLIF(TRIM(p_guardian_verification_status), ''), CASE WHEN p_subject_type = 'student' THEN 'pending' ELSE 'not_required' END),
            NULLIF(TRIM(COALESCE(p_verified_by_method, '')), ''),
            p_resolution_notes,
            p_actor_id,
            p_actor_id
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_retention_policy(
    p_policy_id uuid, p_policy_code text, p_data_category text, p_retention_days integer,
    p_post_expiry_action text, p_legal_basis text, p_applies_to_minors boolean,
    p_is_active boolean, p_actor_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := COALESCE(p_policy_id, gen_random_uuid());
BEGIN
    IF p_policy_id IS NOT NULL THEN
        UPDATE public.data_retention_policies
        SET data_category = COALESCE(NULLIF(TRIM(p_data_category), ''), data_category),
            retention_days = COALESCE(p_retention_days, retention_days),
            post_expiry_action = COALESCE(p_post_expiry_action, post_expiry_action),
            legal_basis = COALESCE(p_legal_basis, legal_basis),
            applies_to_minors = COALESCE(p_applies_to_minors, applies_to_minors),
            is_active = COALESCE(p_is_active, is_active),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = p_policy_id;
    END IF;

    IF p_policy_id IS NULL OR NOT FOUND THEN
        INSERT INTO public.data_retention_policies (
            id, policy_code, data_category, retention_days, post_expiry_action, legal_basis, applies_to_minors, is_active, updated_by
        )
        VALUES (
            v_id,
            COALESCE(NULLIF(UPPER(TRIM(p_policy_code)), ''), 'RET-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', '') FROM 1 FOR 6))),
            COALESCE(NULLIF(TRIM(p_data_category), ''), 'General'),
            GREATEST(COALESCE(p_retention_days, 365), 1),
            COALESCE(p_post_expiry_action, 'anonymize'),
            p_legal_basis,
            COALESCE(p_applies_to_minors, FALSE),
            COALESCE(p_is_active, TRUE),
            p_actor_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_ropa(
    p_ropa_id uuid, p_activity_code text, p_activity_name text, p_platform_role text,
    p_purpose_of_processing text, p_lawful_basis text, p_data_subjects text,
    p_personal_data_categories text, p_processes_children_data boolean,
    p_parental_consent_required boolean, p_retention_period text, p_security_controls text,
    p_cross_border_transfer text, p_status text, p_actor_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := COALESCE(p_ropa_id, gen_random_uuid());
BEGIN
    IF p_ropa_id IS NOT NULL THEN
        UPDATE public.platform_compliance_ropa
        SET activity_name = COALESCE(NULLIF(TRIM(p_activity_name), ''), activity_name),
            platform_role = COALESCE(NULLIF(TRIM(p_platform_role), ''), platform_role),
            purpose_of_processing = COALESCE(NULLIF(TRIM(p_purpose_of_processing), ''), purpose_of_processing),
            lawful_basis = COALESCE(NULLIF(TRIM(p_lawful_basis), ''), lawful_basis),
            data_subjects = COALESCE(NULLIF(TRIM(p_data_subjects), ''), data_subjects),
            personal_data_categories = COALESCE(NULLIF(TRIM(p_personal_data_categories), ''), personal_data_categories),
            processes_children_data = COALESCE(p_processes_children_data, processes_children_data),
            parental_consent_required = COALESCE(p_parental_consent_required, parental_consent_required),
            retention_period = COALESCE(NULLIF(TRIM(p_retention_period), ''), retention_period),
            security_controls = COALESCE(NULLIF(TRIM(p_security_controls), ''), security_controls),
            cross_border_transfer = COALESCE(NULLIF(TRIM(p_cross_border_transfer), ''), cross_border_transfer),
            status = COALESCE(NULLIF(TRIM(p_status), ''), status),
            last_reviewed_at = NOW(),
            updated_at = NOW()
        WHERE id = p_ropa_id;
    END IF;

    IF p_ropa_id IS NULL OR NOT FOUND THEN
        INSERT INTO public.platform_compliance_ropa (
            id, activity_code, activity_name, platform_role, purpose_of_processing, lawful_basis,
            data_subjects, personal_data_categories, processes_children_data, parental_consent_required,
            retention_period, security_controls, cross_border_transfer, status, created_by
        )
        VALUES (
            v_id,
            COALESCE(NULLIF(UPPER(TRIM(p_activity_code)), ''), 'ROPA-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', '') FROM 1 FOR 5))),
            COALESCE(NULLIF(TRIM(p_activity_name), ''), 'Processing Activity'),
            COALESCE(NULLIF(TRIM(p_platform_role), ''), 'data_processor'),
            COALESCE(NULLIF(TRIM(p_purpose_of_processing), ''), 'Service Delivery'),
            COALESCE(NULLIF(TRIM(p_lawful_basis), ''), 'Contract & Explicit Consent (DPDP Sec. 4 & 6)'),
            COALESCE(NULLIF(TRIM(p_data_subjects), ''), 'Users & Contacts'),
            COALESCE(NULLIF(TRIM(p_personal_data_categories), ''), 'Identity & Contact'),
            COALESCE(p_processes_children_data, FALSE),
            COALESCE(p_parental_consent_required, FALSE),
            COALESCE(NULLIF(TRIM(p_retention_period), ''), 'As per Retention Schedule'),
            COALESCE(NULLIF(TRIM(p_security_controls), ''), 'AES-256, TLS 1.3, Tenant RLS'),
            COALESCE(NULLIF(TRIM(p_cross_border_transfer), ''), 'None (India Region)'),
            COALESCE(NULLIF(TRIM(p_status), ''), 'active'),
            p_actor_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_subprocessor(
    p_subprocessor_id uuid, p_vendor_name text, p_service_purpose text, p_data_categories text,
    p_data_region text, p_transfer_mechanism text, p_certifications text, p_risk_level text,
    p_status text, p_notice_period_days integer, p_contact_email text, p_actor_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := COALESCE(p_subprocessor_id, gen_random_uuid());
BEGIN
    IF p_subprocessor_id IS NOT NULL THEN
        UPDATE public.platform_compliance_subprocessors
        SET vendor_name = COALESCE(NULLIF(TRIM(p_vendor_name), ''), vendor_name),
            service_purpose = COALESCE(NULLIF(TRIM(p_service_purpose), ''), service_purpose),
            data_categories = COALESCE(NULLIF(TRIM(p_data_categories), ''), data_categories),
            data_region = COALESCE(NULLIF(TRIM(p_data_region), ''), data_region),
            transfer_mechanism = COALESCE(NULLIF(TRIM(p_transfer_mechanism), ''), transfer_mechanism),
            certifications = COALESCE(NULLIF(TRIM(p_certifications), ''), certifications),
            risk_level = COALESCE(NULLIF(TRIM(p_risk_level), ''), risk_level),
            status = COALESCE(NULLIF(TRIM(p_status), ''), status),
            notice_period_days = COALESCE(p_notice_period_days, notice_period_days),
            contact_email = COALESCE(p_contact_email, contact_email),
            is_active = COALESCE(NULLIF(TRIM(p_status), ''), status) <> 'deprecated',
            updated_at = NOW()
        WHERE id = p_subprocessor_id;
    END IF;

    IF p_subprocessor_id IS NULL OR NOT FOUND THEN
        INSERT INTO public.platform_compliance_subprocessors (
            id, vendor_name, service_purpose, data_categories, data_region, transfer_mechanism,
            certifications, risk_level, status, notice_period_days, dpa_signed_at, contact_email, created_by
        )
        VALUES (
            v_id, TRIM(p_vendor_name), TRIM(p_service_purpose),
            COALESCE(NULLIF(TRIM(p_data_categories), ''), 'Tenant Metadata'),
            COALESCE(NULLIF(TRIM(p_data_region), ''), 'Mumbai, India (ap-south-1)'),
            COALESCE(NULLIF(TRIM(p_transfer_mechanism), ''), 'India Data Residency'),
            COALESCE(NULLIF(TRIM(p_certifications), ''), 'ISO 27001, SOC 2 Type II'),
            COALESCE(NULLIF(TRIM(p_risk_level), ''), 'low'),
            COALESCE(NULLIF(TRIM(p_status), ''), 'active'),
            GREATEST(COALESCE(p_notice_period_days, 30), 1),
            NOW(),
            p_contact_email,
            p_actor_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;
