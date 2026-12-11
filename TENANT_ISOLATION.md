# Multi-Tenant Isolation Model

## 1. Tenant Identity & Resolution

Every Institute ERP tenant is keyed by `institutes.id` (UUID). FastAPI resolves the caller's authoritative institute binding inside `app/middleware/auth.py`:

1. **Profile Backfill on JWT Decode (`_enrich_user_profile_context`)**: Standard Supabase GoTrue JWTs carry `sub` (user UUID) and `role: "authenticated"` without an embedded `institute_id` claim. Both `_hydrate_user_rbac` and `get_current_user_optional` query `public.profiles` for `(institute_id, role, status)` so downstream middleware and routes always see the caller's true home tenant and cannot fall back to unverified request headers.
2. **Strict Header Guard (`_apply_institute_header_to_user`)**: If a caller supplies `X-Institute-Id` / `X-Institute-ID`:
   - Invalid UUIDs are rejected with HTTP `400`.
   - Non-cross-tenant users are rejected with HTTP `403` whenever `home_institute` is missing OR `header_institute != home_institute`.
   - Only verified cross-tenant roots (`is_system_root` or `platform.feature.switch_institution`) or an explicitly validated `X-Support-Session-Id` matching the session's single `institute_id` may set a different `effective_institute_id`.

## 2. Backend Endpoint & Middleware Hardening

- **System Configuration (`app/api/system_config.py`)**: Institute callers cannot query global configs or pass another institute's `institute_id` query parameter (HTTP `403`).
- **IT Support Tickets (`app/api/tickets.py`)**: Added `_assert_ticket_tenant_access` to `get_ticket`, `create_ticket`, `update_ticket`, `delete_ticket`, `list_ticket_messages`, `post_ticket_message`, `list_ticket_attachments`, and `upload_ticket_attachment`.
- **Audit Logs & Exports (`app/api/audit_logs.py`)**: Explicit cross-institute `institute_id` query parameters return HTTP `403` on both JSON listings and CSV exports; default queries are constrained to `caller_institute`.
- **Subscription & Suspension Enforcement (`app/main.py` & `app/services/subscription_service.py`)**: `enforce_modules_middleware` applies across `/api/*` (exempting only unauthenticated public routes such as `/api/auth/login`, `/health`, and platform routes handled under `/api/platform`). Suspended/expired/cancelled institutes and disabled subscription features are blocked at middleware level with HTTP `403`.

## 3. PostgreSQL RLS & Connection-Pool Safety

- **Transaction-Scoped Tenant Context (`fn_set_tenant_context` & `call_sp_tx` / `call_sp_tx_sync`)**: Uses PostgreSQL `SET LOCAL app.current_institute_id` and `SET LOCAL app.current_actor_id` inside explicit transaction blocks (`BEGIN ... COMMIT`), preventing tenant state leakage across pooled connections in `ThreadedConnectionPool` (verified by sequential Institute A -> Institute B -> unassigned transaction assertions in `TestMultiTenantIsolation.test_transaction_scoped_tenant_context_isolation`).
- **Row-Level Security (`663_rls_hardening_and_tenant_context_helpers.sql`)**: Enables RLS across all new SaaS control-plane tables with `service_role` access policies and tightens tenant-scoped policies on SaaS configuration and support tables.
- **Database Integrity SP (`fn_validate_tenant_integrity()`)**: Inspects UUID `institute_id` referential integrity across tenant tables.

## 4. Verified 3-Institute Isolation Scenarios

Tested with live Institute Alpha, Institute Beta, and Institute Gamma tenants in `test_saas_platform_comprehensive.py`:
- Institute Alpha Admin cannot view, update, delete, or read attachments of Institute Beta tickets (`403`).
- Spoofing `X-Institute-ID: <institute_b>` or `?institute_id=<institute_b>` against `/api/admin/system-config` or `/api/admin/audit-logs` / CSV exports fails with `403`.
- Platform staff scoped to Institute Alpha (`platform_user_institute_scopes`) receive `200` on Institute Alpha details and `403` on Institute Beta details.
