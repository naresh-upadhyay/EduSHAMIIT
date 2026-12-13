-- ============================================================================
-- Migration 011: OTP Challenges for Platform Owners & Platform Staff
-- Supports Password Reset OTP & Email OTP Login for public.platform_users
-- without requiring a row in public.profiles.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.platform_auth_otps (
    id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
    scope text NOT NULL CHECK (scope = ANY (ARRAY['master'::text, 'platform'::text])),
    purpose text NOT NULL CHECK (purpose = ANY (ARRAY['password_reset'::text, 'login'::text])),
    user_id uuid NOT NULL,
    email text NOT NULL,
    otp_code text NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL CHECK (status = ANY (ARRAY['pending'::text, 'verified'::text, 'used'::text])),
    expires_at timestamp with time zone NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_platform_auth_otps_lookup
    ON public.platform_auth_otps (scope, purpose, lower(email), status, created_at DESC);

ALTER TABLE public.platform_auth_otps ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename = 'platform_auth_otps'
          AND policyname = 'service_role_all_platform_auth_otps'
    ) THEN
        CREATE POLICY service_role_all_platform_auth_otps
            ON public.platform_auth_otps
            TO service_role
            USING (true)
            WITH CHECK (true);
    END IF;
END $$;

GRANT ALL ON TABLE public.platform_auth_otps TO postgres;
GRANT ALL ON TABLE public.platform_auth_otps TO service_role;
