-- ============================================================================
-- Migration 013: Strict RLS, Vault Caller Guards & Function/Anon Lockdown
-- ============================================================================
-- Fixes critical database security exposures identified in audit:
--   1. Revoke all direct public schema access from `anon` and revoke EXECUTE
--      on all `public` functions from `PUBLIC, anon, authenticated` (only
--      re-granting the two RLS helper functions to `authenticated`).
--   2. Harden SECURITY DEFINER Vault functions so direct callers outside
--      `postgres` / `service_role` / `supabase_admin` fail immediately.
--   3. Replace broken `"Tenant Isolation Policy"` (`institute_id IS NULL OR ...`)
--      and permissive `FOR ALL` `institute_isolation_*` policies with strict
--      tenant-scoped `FOR SELECT TO authenticated` policies.
--   4. Fix `auth_read_institute_agreements`, `students_insert_notice_registrations`,
--      `update_own_library_borrow`, `update_own_salary_advances`, and Storage
--      public bucket policies.
--   5. Enable RLS on `public.schema_migrations`.
-- ============================================================================
SET statement_timeout = 0;
SET check_function_bodies = false;
SET search_path TO public, auth, vault, storage, extensions, pg_catalog;

BEGIN;

-- 1. Enable RLS on schema_migrations
DO $$
BEGIN
    IF to_regclass('public.schema_migrations') IS NOT NULL THEN
        ALTER TABLE public.schema_migrations ENABLE ROW LEVEL SECURITY;
        DROP POLICY IF EXISTS sr_only_schema_migrations ON public.schema_migrations;
        CREATE POLICY sr_only_schema_migrations ON public.schema_migrations
            FOR ALL TO service_role USING (true) WITH CHECK (true);
    END IF;
END $$;

-- 2. Harden Vault SECURITY DEFINER functions with explicit caller role check
CREATE OR REPLACE FUNCTION public.get_all_decrypted_secrets()
RETURNS TABLE(secret_id uuid, name text, secret_key_name text, decrypted_value text, scope text, user_id uuid)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
BEGIN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT
        ds.id AS secret_id,
        ds.name,
        COALESCE(m.secret_key_name, ds.name) AS secret_key_name,
        ds.decrypted_secret AS decrypted_value,
        COALESCE(m.scope, 'global') AS scope,
        m.user_id
    FROM vault.decrypted_secrets ds
    LEFT JOIN public.vault_secret_metadata m ON ds.id = m.secret_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_vault_secret_value(secret_id uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    val text;
BEGIN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;

    SELECT decrypted_secret INTO val FROM vault.decrypted_secrets WHERE id = secret_id;
    RETURN val;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_vault_secret_version_value(version_id uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    val text;
BEGIN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;

    SELECT secret_value INTO val FROM public.vault_secret_versions WHERE id = version_id;
    RETURN val;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_smart_secret_value(p_secret_name text, p_user_id uuid DEFAULT NULL::uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    sec_val text;
BEGIN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;

    IF p_user_id IS NOT NULL THEN
        SELECT ds.decrypted_secret INTO sec_val
        FROM vault.decrypted_secrets ds
        JOIN public.vault_secret_metadata m ON ds.id = m.secret_id
        WHERE m.user_id = p_user_id
          AND m.scope = 'individual'
          AND (m.secret_key_name = p_secret_name OR ds.name = p_secret_name)
          AND m.status = 'Active'
        LIMIT 1;
        IF sec_val IS NOT NULL AND sec_val <> '' THEN
            RETURN sec_val;
        END IF;
    END IF;

    SELECT ds.decrypted_secret INTO sec_val
    FROM vault.decrypted_secrets ds
    JOIN public.vault_secret_metadata m ON ds.id = m.secret_id
    WHERE m.scope = 'global'
      AND (m.secret_key_name = p_secret_name OR ds.name = p_secret_name)
      AND m.status = 'Active'
    LIMIT 1;

    IF sec_val IS NULL THEN
        SELECT decrypted_secret INTO sec_val FROM vault.decrypted_secrets WHERE name = p_secret_name LIMIT 1;
    END IF;
    RETURN sec_val;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_vault_secret(secret_name text, secret_value text, secret_desc text DEFAULT NULL::text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    new_id uuid;
BEGIN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;
    new_id := vault.create_secret(secret_value, secret_name, secret_desc);
    RETURN new_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_vault_secret_v2(
    p_secret_name text, p_secret_value text, p_secret_desc text, p_secret_path text, p_secret_type text,
    p_next_rotation timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_created_by text DEFAULT 'Super Admin'::text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    new_id uuid;
BEGIN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;
    new_id := vault.create_secret(p_secret_value, p_secret_name, p_secret_desc);
    INSERT INTO public.vault_secret_metadata (
        secret_id, path, secret_type, next_rotation, status, created_by, modified_by, version
    ) VALUES (
        new_id, p_secret_path, p_secret_type, p_next_rotation, 'Active', p_created_by, p_created_by, 1
    );
    INSERT INTO public.vault_secret_versions (secret_id, version, secret_value, created_by)
    VALUES (new_id, 1, p_secret_value, p_created_by);
    RETURN new_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_vault_secret_v2(
    p_secret_name text, p_secret_value text, p_secret_desc text, p_secret_path text, p_secret_type text,
    p_next_rotation timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_created_by text DEFAULT 'Super Admin'::text,
    p_scope text DEFAULT 'global'::text,
    p_user_id uuid DEFAULT NULL::uuid
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    new_id uuid;
    internal_name text;
BEGIN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;
    IF p_scope = 'individual' AND p_user_id IS NOT NULL THEN
        internal_name := 'USER_' || REPLACE(p_user_id::text, '-', '') || '_' || p_secret_name;
    ELSE
        internal_name := p_secret_name;
    END IF;
    DELETE FROM vault.secrets WHERE name = internal_name;
    new_id := vault.create_secret(p_secret_value, internal_name, p_secret_desc);
    INSERT INTO public.vault_secret_metadata (
        secret_id, path, secret_type, next_rotation, status, created_by, modified_by, version, scope, user_id, secret_key_name
    ) VALUES (
        new_id, p_secret_path, p_secret_type, p_next_rotation, 'Active', p_created_by, p_created_by, 1,
        COALESCE(p_scope, 'global'), p_user_id, p_secret_name
    );
    INSERT INTO public.vault_secret_versions (secret_id, version, secret_value, created_by)
    VALUES (new_id, 1, p_secret_value, p_created_by);
    RETURN new_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_vault_secret(
    secret_id uuid, secret_value text DEFAULT NULL::text, secret_name text DEFAULT NULL::text, secret_desc text DEFAULT NULL::text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
BEGIN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;
    PERFORM vault.update_secret(secret_id, secret_value, secret_name, secret_desc);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_vault_secret_v2(
    p_secret_id uuid, p_secret_value text DEFAULT NULL::text, p_secret_name text DEFAULT NULL::text,
    p_secret_desc text DEFAULT NULL::text, p_secret_path text DEFAULT NULL::text,
    p_secret_type text DEFAULT NULL::text, p_secret_next_rotation timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_secret_status text DEFAULT NULL::text, p_modified_by text DEFAULT 'System'::text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    curr_version int;
BEGIN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;
    PERFORM vault.update_secret(p_secret_id, p_secret_value, p_secret_name, p_secret_desc);
    SELECT version INTO curr_version FROM public.vault_secret_metadata WHERE secret_id = p_secret_id;
    IF curr_version IS NULL THEN
        curr_version := 1;
    END IF;
    IF p_secret_value IS NOT NULL AND p_secret_value <> '' THEN
        curr_version := curr_version + 1;
        INSERT INTO public.vault_secret_versions (secret_id, version, secret_value, created_by)
        VALUES (p_secret_id, curr_version, p_secret_value, p_modified_by);
    END IF;
    INSERT INTO public.vault_secret_metadata (
        secret_id, path, secret_type, next_rotation, status, created_by, modified_by, version
    ) VALUES (
        p_secret_id, COALESCE(p_secret_path, 'secret/data'), COALESCE(p_secret_type, 'API Key'),
        p_secret_next_rotation, COALESCE(p_secret_status, 'Active'), p_modified_by, p_modified_by, curr_version
    )
    ON CONFLICT (secret_id) DO UPDATE SET
        path = COALESCE(p_secret_path, public.vault_secret_metadata.path),
        secret_type = COALESCE(p_secret_type, public.vault_secret_metadata.secret_type),
        next_rotation = COALESCE(p_secret_next_rotation, public.vault_secret_metadata.next_rotation),
        status = COALESCE(p_secret_status, public.vault_secret_metadata.status),
        modified_by = p_modified_by,
        version = curr_version;
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_vault_secret(secret_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
BEGIN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;
    DELETE FROM vault.secrets WHERE id = secret_id;
END;
$$;

-- 3. Tighten broken permissive RLS policies
DO $$
DECLARE
    tbl TEXT;
    tenant_tables TEXT[] := ARRAY[
        'achievements', 'ai_chat_history', 'blocked_users', 'courses', 'documents',
        'events', 'exams', 'group_members', 'homework', 'library_books',
        'live_class_attendance', 'live_class_chats', 'live_class_likes',
        'live_class_participants', 'live_class_ratings', 'live_class_recordings',
        'live_classes', 'notices', 'salary_advances', 'student_transport',
        'study_materials', 'subjects', 'timetable'
    ];
    ro_iso_map TEXT[][] := ARRAY[
        ARRAY['institute_isolation_ai_chat', 'ai_chat_history'],
        ARRAY['institute_isolation_attendance', 'attendance'],
        ARRAY['institute_isolation_candidate_reentry_requests', 'candidate_reentry_requests'],
        ARRAY['institute_isolation_candidate_time_adjustments', 'candidate_time_adjustments'],
        ARRAY['institute_isolation_exam_announcement_recipients', 'exam_announcement_recipients'],
        ARRAY['institute_isolation_exam_announcements', 'exam_announcements'],
        ARRAY['institute_isolation_exam_incidents', 'exam_incidents'],
        ARRAY['institute_isolation_exam_monitoring_sessions', 'exam_monitoring_sessions'],
        ARRAY['institute_isolation_fees', 'fees'],
        ARRAY['institute_isolation_homework', 'homework'],
        ARRAY['institute_isolation_invigilator_actions', 'invigilator_actions'],
        ARRAY['institute_isolation_library_requests', 'library_requests'],
        ARRAY['institute_isolation_messages', 'messages'],
        ARRAY['institute_isolation_notifications', 'notifications'],
        ARRAY['institute_isolation_profiles', 'profiles'],
        ARRAY['institute_isolation_results', 'results']
    ];
    pair_idx INT;
BEGIN
    FOREACH tbl IN ARRAY tenant_tables LOOP
        IF EXISTS (
            SELECT 1 FROM information_schema.columns
            WHERE table_schema = 'public' AND table_name = tbl AND column_name = 'institute_id'
        ) THEN
            EXECUTE format('DROP POLICY IF EXISTS "Tenant Isolation Policy" ON public.%I;', tbl);
            EXECUTE format(
                'CREATE POLICY "Tenant Isolation Policy" ON public.%I FOR SELECT TO authenticated USING (institute_id IS NOT NULL AND institute_id = public.get_user_institute_id(auth.uid()));',
                tbl
            );
        END IF;
    END LOOP;

    IF to_regclass('public.institute_payment_configs') IS NOT NULL THEN
        DROP POLICY IF EXISTS "Tenant Isolation Policy" ON public.institute_payment_configs;
        CREATE POLICY "Tenant Isolation Policy" ON public.institute_payment_configs
            FOR SELECT TO authenticated
            USING (
                institute_id IS NOT NULL
                AND institute_id = public.get_user_institute_id(auth.uid())
                AND EXISTS (
                    SELECT 1 FROM public.profiles p
                    WHERE p.id = auth.uid()
                      AND lower(COALESCE(p.role, '')) IN ('admin', 'principal', 'director', 'finance', 'super_admin')
                )
            );
    END IF;

    FOR pair_idx IN 1..array_length(ro_iso_map, 1) LOOP
        tbl := ro_iso_map[pair_idx][2];
        IF EXISTS (
            SELECT 1 FROM information_schema.columns
            WHERE table_schema = 'public' AND table_name = tbl AND column_name = 'institute_id'
        ) THEN
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', ro_iso_map[pair_idx][1], tbl);
            EXECUTE format(
                'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (institute_id IS NOT NULL AND institute_id = public.get_user_institute_id(auth.uid()));',
                ro_iso_map[pair_idx][1], tbl
            );
        END IF;
    END LOOP;

    IF to_regclass('public.xp_transactions') IS NOT NULL THEN
        DROP POLICY IF EXISTS institute_isolation_xp_transactions ON public.xp_transactions;
        CREATE POLICY institute_isolation_xp_transactions ON public.xp_transactions
            FOR SELECT TO authenticated
            USING (institute_id IS NOT NULL AND institute_id = public.get_user_institute_id(auth.uid()));
    END IF;

    IF to_regclass('public.institute_agreements') IS NOT NULL THEN
        DROP POLICY IF EXISTS auth_read_institute_agreements ON public.institute_agreements;
        CREATE POLICY auth_read_institute_agreements ON public.institute_agreements
            FOR SELECT TO authenticated
            USING (status = 'active'::text);
    END IF;

    IF to_regclass('public.notice_registrations') IS NOT NULL THEN
        DROP POLICY IF EXISTS students_insert_notice_registrations ON public.notice_registrations;
        CREATE POLICY students_insert_notice_registrations ON public.notice_registrations
            FOR INSERT TO authenticated
            WITH CHECK (auth.uid() = student_id);
    END IF;

    IF to_regclass('public.library_borrows') IS NOT NULL THEN
        DROP POLICY IF EXISTS update_own_library_borrow ON public.library_borrows;
        CREATE POLICY update_own_library_borrow ON public.library_borrows
            FOR UPDATE TO authenticated
            USING (auth.uid() = student_id AND LOWER(COALESCE(status, 'requested')) IN ('requested', 'pending'))
            WITH CHECK (auth.uid() = student_id AND LOWER(COALESCE(status, 'requested')) IN ('requested', 'cancelled'));
    END IF;

    IF to_regclass('public.salary_advances') IS NOT NULL THEN
        DROP POLICY IF EXISTS update_own_salary_advances ON public.salary_advances;
        CREATE POLICY update_own_salary_advances ON public.salary_advances
            FOR UPDATE TO authenticated
            USING (auth.uid() = teacher_id AND LOWER(COALESCE(status, 'pending')) = 'pending')
            WITH CHECK (auth.uid() = teacher_id AND LOWER(COALESCE(status, 'pending')) IN ('pending', 'cancelled'));
    END IF;

    IF to_regclass('storage.objects') IS NOT NULL THEN
        DROP POLICY IF EXISTS "Public Access for AI Chat Attachments" ON storage.objects;
        CREATE POLICY "Authenticated Access for AI Chat Attachments" ON storage.objects
            FOR SELECT TO authenticated USING ((bucket_id = 'ai-chat-attachments'::text));

        DROP POLICY IF EXISTS "Public Read Access to recordings" ON storage.objects;
        CREATE POLICY "Authenticated Read Access to recordings" ON storage.objects
            FOR SELECT TO authenticated USING ((bucket_id = 'live-class-recordings'::text));
    END IF;
END $$;

-- 4. Revoke unsafe anon & public function execution across schema public
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon;
REVOKE INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public FROM authenticated;

-- Allow only explicitly safe authenticated user actions
DO $$
BEGIN
    IF to_regclass('public.leave_applications') IS NOT NULL THEN
        GRANT INSERT ON public.leave_applications TO authenticated;
    END IF;
    IF to_regclass('public.library_requests') IS NOT NULL THEN
        GRANT INSERT ON public.library_requests TO authenticated;
    END IF;
    IF to_regclass('public.library_borrows') IS NOT NULL THEN
        GRANT INSERT, UPDATE ON public.library_borrows TO authenticated;
    END IF;
    IF to_regclass('public.messages') IS NOT NULL THEN
        GRANT INSERT ON public.messages TO authenticated;
    END IF;
    IF to_regclass('public.homework_submissions') IS NOT NULL THEN
        GRANT INSERT ON public.homework_submissions TO authenticated;
    END IF;
    IF to_regclass('public.profiles') IS NOT NULL THEN
        GRANT UPDATE (full_name, phone, avatar_url, bio, preferred_theme, updated_at) ON public.profiles TO authenticated;
    END IF;
    IF to_regclass('public.user_settings') IS NOT NULL THEN
        GRANT INSERT, UPDATE ON public.user_settings TO authenticated;
    END IF;
END $$;

DO $$
DECLARE
    fn RECORD;
BEGIN
    FOR fn IN
        SELECT p.oid::regprocedure AS sig
        FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.prokind = 'f'
    LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated;', fn.sig);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO postgres, service_role, supabase_admin;', fn.sig);
    END LOOP;

    -- Re-grant only RLS tenant helper functions to `authenticated`
    IF to_regprocedure('public.get_user_institute_id()') IS NOT NULL THEN
        GRANT EXECUTE ON FUNCTION public.get_user_institute_id() TO authenticated;
    END IF;
    IF to_regprocedure('public.get_user_institute_id(uuid)') IS NOT NULL THEN
        GRANT EXECUTE ON FUNCTION public.get_user_institute_id(uuid) TO authenticated;
    END IF;
    IF to_regprocedure('public.fn_current_institute_id()') IS NOT NULL THEN
        GRANT EXECUTE ON FUNCTION public.fn_current_institute_id() TO authenticated;
    END IF;
END $$;

COMMIT;
