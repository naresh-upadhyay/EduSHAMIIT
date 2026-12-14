-- ============================================================================
-- Migration 014: Federated Partner Tenants & Owner Scoping Tables
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.federated_partners (
    id UUID PRIMARY KEY,
    company_name TEXT,
    partner_code TEXT,
    status TEXT DEFAULT 'active',
    primary_domain TEXT,
    owner_email TEXT,
    owner_name TEXT,
    branding JSONB NOT NULL DEFAULT '{}'::jsonb,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.federated_partner_users (
    platform_user_id UUID PRIMARY KEY REFERENCES public.platform_users(id) ON DELETE CASCADE,
    partner_id UUID NOT NULL,
    email TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_federated_partner_users_partner
    ON public.federated_partner_users(partner_id);

CREATE INDEX IF NOT EXISTS idx_federated_partner_users_email
    ON public.federated_partner_users(LOWER(email));
