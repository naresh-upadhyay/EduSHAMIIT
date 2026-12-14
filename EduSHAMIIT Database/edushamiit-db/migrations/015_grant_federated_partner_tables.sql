-- ============================================================================
-- Migration 015: Ensure postgres & service_role privileges on federated partner tables
-- ============================================================================
GRANT ALL PRIVILEGES ON TABLE public.federated_partners TO postgres, service_role;
GRANT ALL PRIVILEGES ON TABLE public.federated_partner_users TO postgres, service_role;
GRANT SELECT ON TABLE public.federated_partners TO anon, authenticated;
GRANT SELECT ON TABLE public.federated_partner_users TO authenticated;
