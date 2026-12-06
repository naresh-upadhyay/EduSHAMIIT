# Multi-Tenant Isolation Model

## 1. Tenant Identity & Resolution

Every School ERP tenant is keyed by `schools.id` (UUID). FastAPI resolves the caller's authoritative school binding inside `app/middleware/auth.py`:

1. **Profile Backfill on JWT Decode (`_enrich_user_profile_context`)**: Standard Supabase GoTrue JWTs carry `sub` (user UUID) and `role: "authenticated"` without an embedded `school_id` claim. Both `_hydrate_user_rbac` and `get_current_user_optional` query `public.profiles` for `(school_id, role, status)` so downstream middleware and routes always see the caller's true home tenant and cannot fall back to unverified request headers.
2. **Strict Header Guard (`_apply_school_header_to_user`)**: If a caller supplies `X-School-Id` / `X-School-ID`:
   - Invalid UUIDs are rejected with HTTP `400`.
   - Non-cross-tenant users are rejected with HTTP `403` whenever `home_school` is missing OR `header_school != home_school`.
   - Only verified cross-tenant roots (`is_system_root` or `platform.feature.switch_institution`) or an explicitly validated `X-Support-Session-Id` matching the session's single `school_id` may set a different `effective_school_id`.

## 2. Backend Endpoint & Middleware Hardening

- **System Configuration (`app/api/system_config.py`)**: School callers cannot query global configs or pass another school's `school_id` query parameter (HTTP `403`).
- **IT Support Tickets (`app/api/tickets.py`)**: Added `_assert_ticket_tenant_access` to `get_ticket`, `create_ticket`, `update_ticket`, `delete_ticket`, `list_ticket_messages`, `post_ticket_message`, `list_ticket_attachments`, and `upload_ticket_attachment`.
- **Audit Logs & Exports (`app/api/audit_logs.py`)**: Explicit cross-school `school_id` query parameters return HTTP `403` on both JSON listings and CSV exports; default queries are constrained to `caller_school`.
- **Subscription & Suspension Enforcement (`app/main.py` & `app/services/subscription_service.py`)**: `enforce_modules_middleware` applies across `/api/*` (exempting only unauthenticated public routes such as `/api/auth/login`, `/health`, and platform routes handled under `/api/platform`). Suspended/expired/cancelled schools and disabled subscription features are blocked at middleware level with HTTP `403`.

## 3. PostgreSQL RLS & Connection-Pool Safety

- **Transaction-Scoped Tenant Context (`fn_set_tenant_context` & `call_sp_tx` / `call_sp_tx_sync`)**: Uses PostgreSQL `SET LOCAL app.current_school_id` and `SET LOCAL app.current_actor_id` inside explicit transaction blocks (`BEGIN ... COMMIT`), preventing tenant state leakage across pooled connections in `ThreadedConnectionPool` (verified by sequential School A -> School B -> unassigned transaction assertions in `TestMultiTenantIsolation.test_transaction_scoped_tenant_context_isolation`).
- **Row-Level Security (`663_rls_hardening_and_tenant_context_helpers.sql`)**: Enables RLS across all new SaaS control-plane tables with `service_role` access policies and tightens tenant-scoped policies on SaaS configuration and support tables.
- **Database Integrity SP (`fn_validate_tenant_integrity()`)**: Inspects UUID `school_id` referential integrity across tenant tables.

## 4. Verified 3-School Isolation Scenarios

Tested with live School Alpha, School Beta, and School Gamma tenants in `test_saas_platform_comprehensive.py`:
- School Alpha Admin cannot view, update, delete, or read attachments of School Beta tickets (`403`).
- Spoofing `X-School-ID: <school_b>` or `?school_id=<school_b>` against `/api/admin/system-config` or `/api/admin/audit-logs` / CSV exports fails with `403`.
- Platform staff scoped to School Alpha (`platform_user_school_scopes`) receive `200` on School Alpha details and `403` on School Beta details.
