-- 019_multi_partner_owner_membership.sql
-- Support assigning the same owner email cleanly across multiple Partner organizations
-- while preserving strict per-partner custom-domain access isolation.

ALTER TABLE IF EXISTS public.federated_partner_users
    DROP CONSTRAINT IF EXISTS federated_partner_users_pkey;

ALTER TABLE IF EXISTS public.federated_partner_users
    ADD PRIMARY KEY (platform_user_id, partner_id);

DROP INDEX IF EXISTS public.uq_institutes_lower_name;
CREATE UNIQUE INDEX IF NOT EXISTS uq_institutes_lower_name
    ON public.institutes USING btree (LOWER(TRIM(BOTH FROM name)))
    WHERE (deleted_at IS NULL);

DROP INDEX IF EXISTS public.uq_profiles_lower_email;
CREATE UNIQUE INDEX IF NOT EXISTS uq_profiles_institute_lower_email
    ON public.profiles USING btree (institute_id, LOWER(TRIM(BOTH FROM email)));
