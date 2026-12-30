-- =============================================================================
-- EduSHAMIIT Comprehensive Idempotent Synthetic Test / E2E / Scan Data Cleanup
-- =============================================================================
-- Safely removes synthetic test records created by automated endpoint sweeps,
-- E2E suites, security scanners, and QA scripts without touching:
--   - SHAMIIT-HQ ('00000000-0000-0000-0000-000000000001')
--   - Seeded default institute ('11111111-1111-1111-1111-111111111111')
--   - Real admin accounts ('owner@shamiit.com', 'ops@shamiit.com', 'shamiitltd@gmail.com')
--   - Genuine partner tenants or production records
-- =============================================================================

BEGIN;

-- 1. Repair seeded system/root accounts if mutated by automated scan fuzzers
UPDATE public.platform_users
SET
    full_name = CASE WHEN COALESCE(full_name, '') ~* '^(CRUD_|scan_)' OR COALESCE(full_name, '') = '' THEN 'Naresh Upadhyay' ELSE full_name END,
    updated_at = NOW()
WHERE id = '00000000-0000-0000-0000-000000000001'::uuid
  AND COALESCE(full_name, '') ~* '^(CRUD_|scan_)';

UPDATE public.platform_users
SET
    full_name = CASE WHEN COALESCE(full_name, '') ~* '^(CRUD_|scan_)' THEN 'Naresh Upadhyay' ELSE full_name END,
    updated_at = NOW()
WHERE LOWER(COALESCE(email, '')) = 'owner@shamiit.com'
  AND COALESCE(full_name, '') ~* '^(CRUD_|scan_)';

UPDATE public.profiles
SET
    full_name = CASE WHEN COALESCE(full_name, '') ~* '^(CRUD_|scan_)' THEN 'Naresh Upadhyay' ELSE full_name END,
    updated_at = NOW()
WHERE LOWER(COALESCE(email, '')) IN ('owner@shamiit.com', 'shamiitltd@gmail.com')
  AND COALESCE(full_name, '') ~* '^(CRUD_|scan_)';

-- 2. Snapshot synthetic test IDs into temp tables for FK-safe teardown
CREATE TEMP TABLE _tmp_edu_synth_institutes ON COMMIT DROP AS
SELECT id
FROM public.institutes
WHERE id NOT IN (
    '00000000-0000-0000-0000-000000000001'::uuid,
    '11111111-1111-1111-1111-111111111111'::uuid
)
  AND (
    COALESCE(name, '') ~* '^(Test Institute|Horizon Academy|scan_|Iso Partner|Iso Academy|E2E |CRUD |CRUD_|Archive Alpha|Reclaim |Self Recover|QA |Bulk Test|Deletable|Shared Partner|Flex P[0-9]|Zenith |Smoke |Compat)'
    OR COALESCE(institute_code, '') ~* '^(TSC|TSA|TSB|SCH-[0-9A-F]{6}|ISO|E2E|CRD|QA|RX|RY|OB|FP[1-4]|DEL-|BULK-|CRUD)'
    OR COALESCE(owner_email, '') ~* '(@example\.|@edushamiit\.test|@test\.local|@zenith-test\.|@partner-e2e\.|^scan_|^crud_|^e2e_|^updated-owner-|^pri\.iso)'
    OR COALESCE(custom_domain, '') ~* '(\.example\.org|\.example\.edu|\.edushamiit\.in|^crm[0-9]+-[0-9a-f]+\.shamiit\.com$|^edu-inst-[a-z]-)'
  );

CREATE TEMP TABLE _tmp_edu_synth_partners ON COMMIT DROP AS
SELECT id
FROM public.federated_partners
WHERE id <> '00000000-0000-0000-0000-000000000001'::uuid
  AND (
    COALESCE(company_name, '') ~* '^(Self Recover|QA |Reclaim |Flex P[0-9]|Archive Alpha|Iso Partner|Iso Academy|Horizon Academy|Test |E2E |CRUD|Bulk |Deletable|Shared |Zenith |Smoke )'
    OR COALESCE(partner_code, '') ~* '^(PRT-[0-9A-F]{4,6}|QA|RX|RY|OB|FP[1-4]|ISO-|DEL-|BULK-|CRUD)'
    OR COALESCE(owner_email, '') ~* '(@example\.|@edushamiit\.test|@test\.local|@zenith-test\.|@partner-e2e\.|^partner-qa-|^alpha-|^beta[0-9]*-|^gamma-|^rx-|^ry-|^other-|^alien-|^owner-|^shared-|^qa-|^iso_|^scan_|^crud_)'
    OR COALESCE(primary_domain, '') ~* '(\.example\.org|\.example\.edu|\.edushamiit\.in|^edu-partner-|^partners\.[0-9a-f]{4,}\.org$)'
  );

CREATE TEMP TABLE _tmp_edu_synth_platform_users ON COMMIT DROP AS
SELECT id
FROM public.platform_users
WHERE id <> '00000000-0000-0000-0000-000000000001'::uuid
  AND LOWER(COALESCE(email, '')) NOT IN ('owner@shamiit.com', 'ops@shamiit.com', 'shamiitltd@gmail.com')
  AND (
    partner_id IN (SELECT id FROM _tmp_edu_synth_partners)
    OR COALESCE(email, '') ~* '(@example\.|@edushamiit\.test|@test\.local|@zenith-test\.|@partner-e2e\.|^partner-qa-|^alpha-|^beta[0-9]*-|^gamma-|^rx-|^ry-|^other-|^alien-|^owner-|^shared-|^qa-|^plat_|^iso_|^scan_|^crud_)'
    OR COALESCE(full_name, '') ~* '^(CRUD_|scan_|QA |Alpha Owner|Beta Owner|Gamma Owner|Owner [XY]|Onboard Owner|Other Owner|Alien Owner|Test Platform|Test Auditor|Test Support|Test Billing|Disabled Staff|MFA Staff|Revoke Test|Iso Owner)'
  );

CREATE TEMP TABLE _tmp_edu_synth_profiles ON COMMIT DROP AS
SELECT id
FROM public.profiles
WHERE id <> '00000000-0000-0000-0000-000000000001'::uuid
  AND LOWER(COALESCE(email, '')) NOT IN ('owner@shamiit.com', 'ops@shamiit.com', 'shamiitltd@gmail.com')
  AND (
    institute_id IN (SELECT id FROM _tmp_edu_synth_institutes)
    OR COALESCE(email, '') ~* '(@example\.|@edushamiit\.test|@test\.local|@zenith-test\.|^crud_|^scan_|^admin_[abc]_|^student_[abc]_|^plat_|^updated-owner-|^c_u1_|^e2e_|^pri\.iso)'
    OR COALESCE(full_name, '') ~* '^(CRUD |CRUD_|scan_|Admin Alpha|Admin Beta|Admin Gamma|Student Alpha|Test Platform|Test Auditor|Test Support|Test Billing|Disabled Staff|MFA Staff|Revoke Test|Gamma U1)'
  );

CREATE TEMP TABLE _tmp_edu_synth_auth_users ON COMMIT DROP AS
SELECT id
FROM auth.users
WHERE id <> '00000000-0000-0000-0000-000000000001'::uuid
  AND LOWER(COALESCE(email, '')) NOT IN ('owner@shamiit.com', 'ops@shamiit.com', 'shamiitltd@gmail.com')
  AND (
    id IN (SELECT id FROM _tmp_edu_synth_platform_users)
    OR id IN (SELECT id FROM _tmp_edu_synth_profiles)
    OR COALESCE(email, '') ~* '(@example\.|@edushamiit\.test|@test\.local|@zenith-test\.|@partner-e2e\.|^partner-qa-|^crud_|^scan_|^plat_|^admin_[abc]_|^student_[abc]_|^alpha-|^beta[0-9]*-|^gamma-|^rx-|^ry-|^other-|^alien-|^owner-|^shared-|^qa-|^iso_|^e2e_|^pri\.iso)'
  );

-- 3. Remove synthetic satellite/test records (including stray domain/work-item fixtures)
DELETE FROM public.institute_domains
WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes)
   OR COALESCE(domain, '') ~* '(\.example\.org|\.example\.edu|\.edushamiit\.in|^crm[0-9]+-(test-)?[0-9a-f]+\.shamiit\.com$|^edu-inst-[a-z]-|^(scan|qa)-)';

DELETE FROM public.work_item_activity_logs
WHERE work_item_id IN (
    SELECT id FROM public.work_items
    WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes)
       OR COALESCE(title, '') ~* '^(E2E Rewrite Intercept|E2E |Sweep Task|CRUD_|scan_)'
);

DELETE FROM public.work_item_assignees
WHERE work_item_id IN (
    SELECT id FROM public.work_items
    WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes)
       OR COALESCE(title, '') ~* '^(E2E Rewrite Intercept|E2E |Sweep Task|CRUD_|scan_)'
)
   OR user_id IN (SELECT id FROM _tmp_edu_synth_profiles);

DELETE FROM public.work_items
WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes)
   OR COALESCE(title, '') ~* '^(E2E Rewrite Intercept|E2E |Sweep Task|CRUD_|scan_)';

DELETE FROM public.platform_work_items
WHERE target_institute_id IN (SELECT id FROM _tmp_edu_synth_institutes)
   OR COALESCE(title, '') ~* '^(E2E Rewrite Intercept|E2E |Sweep Task|CRUD_|scan_)';

DELETE FROM public.it_support_tickets
WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes)
   OR requested_by_id IN (SELECT id FROM _tmp_edu_synth_platform_users)
   OR escalated_to_platform_user_id IN (SELECT id FROM _tmp_edu_synth_platform_users)
   OR COALESCE(subject, '') ~* '^(Iso |E2E |CRUD_|scan_|Test )';

DELETE FROM public.platform_announcements
WHERE partner_id IN (SELECT id FROM _tmp_edu_synth_partners)
   OR created_by IN (SELECT id FROM _tmp_edu_synth_platform_users)
   OR COALESCE(title, '') ~* '^(Iso |E2E |CRUD_|scan_)';

DELETE FROM public.platform_notifications
WHERE partner_id IN (SELECT id FROM _tmp_edu_synth_partners)
   OR created_by IN (SELECT id FROM _tmp_edu_synth_platform_users)
   OR COALESCE(title, '') ~* '^(Iso |E2E |CRUD_|scan_)';

DELETE FROM public.platform_system_alerts
WHERE partner_id IN (SELECT id FROM _tmp_edu_synth_partners)
   OR created_by IN (SELECT id FROM _tmp_edu_synth_platform_users)
   OR COALESCE(title, '') ~* '^(Iso |E2E |CRUD_|scan_)';

DELETE FROM public.federated_partner_users
WHERE partner_id IN (SELECT id FROM _tmp_edu_synth_partners)
   OR platform_user_id IN (SELECT id FROM _tmp_edu_synth_platform_users);

DELETE FROM public.support_session_events
WHERE session_id IN (
    SELECT id FROM public.support_sessions
    WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes)
       OR platform_user_id IN (SELECT id FROM _tmp_edu_synth_platform_users)
);

DELETE FROM public.support_sessions
WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes)
   OR platform_user_id IN (SELECT id FROM _tmp_edu_synth_platform_users);

DELETE FROM public.platform_admin_sessions
WHERE platform_user_id IN (SELECT id FROM _tmp_edu_synth_platform_users)
   OR (COALESCE(device_name, '') = 'Pytest' AND COALESCE(browser_name, '') = 'TestClient');

DELETE FROM public.platform_login_history
WHERE platform_user_id IN (SELECT id FROM _tmp_edu_synth_platform_users)
   OR COALESCE(email, '') ~* '(@example\.|@edushamiit\.test|@test\.local|^partner-qa-|^qa-|^iso_|^scan_|^crud_)';

DELETE FROM public.platform_user_roles
WHERE platform_user_id IN (SELECT id FROM _tmp_edu_synth_platform_users);

DELETE FROM public.platform_user_institute_scopes
WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes)
   OR platform_user_id IN (SELECT id FROM _tmp_edu_synth_platform_users);

DELETE FROM public.audit_logs
WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes)
   OR user_id IN (SELECT id FROM _tmp_edu_synth_profiles)
   OR COALESCE(user_agent, '') = 'testclient'
   OR to_jsonb(audit_logs)::text ~* '(Test Institute|Horizon Academy|scan_|Iso Partner|Iso Academy|CRUD Sweep|Archive Alpha|Self Recover|QA |@example\.|@edushamiit\.test|@test\.local)';

DELETE FROM public.institute_admin_invitations
WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes);

DELETE FROM public.institute_subscriptions
WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes);

DELETE FROM public.institute_storage_usage
WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes);

DELETE FROM public.subscription_payments
WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes);

DELETE FROM public.subscription_invoices
WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes);

DELETE FROM public.subscription_events
WHERE institute_id IN (SELECT id FROM _tmp_edu_synth_institutes);

-- 4. Dynamic 2-pass FK cascade before deleting synthetic institutes, profiles, platform_users & partners
DO $$
DECLARE
    pass_num INT;
    rec RECORD;
BEGIN
    FOR pass_num IN 1..2 LOOP
        FOR rec IN
            SELECT
                c.conrelid::regclass AS child_tbl,
                a.attname AS col_name,
                c.confrelid::regclass AS parent_tbl
            FROM pg_constraint c
            JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY(c.conkey)
            WHERE c.contype = 'f'
              AND array_length(c.conkey, 1) = 1
              AND c.confrelid IN (
                  'public.institutes'::regclass,
                  'public.federated_partners'::regclass,
                  'public.platform_users'::regclass,
                  'public.profiles'::regclass
              )
              AND c.conrelid NOT IN (
                  'public.institutes'::regclass,
                  'public.federated_partners'::regclass,
                  'public.platform_users'::regclass,
                  'public.profiles'::regclass,
                  'public.platform_audit_logs'::regclass
              )
        LOOP
            BEGIN
                IF rec.parent_tbl = 'public.institutes'::regclass THEN
                    EXECUTE format('DELETE FROM %s WHERE %I IN (SELECT id FROM _tmp_edu_synth_institutes);', rec.child_tbl, rec.col_name);
                ELSIF rec.parent_tbl = 'public.federated_partners'::regclass THEN
                    EXECUTE format('DELETE FROM %s WHERE %I IN (SELECT id FROM _tmp_edu_synth_partners);', rec.child_tbl, rec.col_name);
                ELSIF rec.parent_tbl = 'public.platform_users'::regclass THEN
                    EXECUTE format('DELETE FROM %s WHERE %I IN (SELECT id FROM _tmp_edu_synth_platform_users);', rec.child_tbl, rec.col_name);
                ELSIF rec.parent_tbl = 'public.profiles'::regclass THEN
                    EXECUTE format('DELETE FROM %s WHERE %I IN (SELECT id FROM _tmp_edu_synth_profiles);', rec.child_tbl, rec.col_name);
                END IF;
            EXCEPTION
                WHEN foreign_key_violation THEN
                    -- Retry in pass 2 after sibling child tables clear
                    NULL;
            END;
        END LOOP;
    END LOOP;
END $$;

DELETE FROM public.profiles
WHERE id IN (SELECT id FROM _tmp_edu_synth_profiles);

DELETE FROM public.institutes
WHERE id IN (SELECT id FROM _tmp_edu_synth_institutes);

DELETE FROM public.platform_users
WHERE id IN (SELECT id FROM _tmp_edu_synth_platform_users);

DELETE FROM public.federated_partners
WHERE id IN (SELECT id FROM _tmp_edu_synth_partners);

DO $$
BEGIN
    IF to_regclass('auth.identities') IS NOT NULL THEN
        DELETE FROM auth.identities
        WHERE user_id IN (SELECT id FROM _tmp_edu_synth_auth_users);
    END IF;
END $$;

DELETE FROM auth.users
WHERE id IN (SELECT id FROM _tmp_edu_synth_auth_users);

COMMIT;
