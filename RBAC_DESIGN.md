# RBAC Architecture & Separation of Platform vs. Institute Domains

## 1. Two Strictly Separated Authorization Namespaces

EduSHAMIIT enforces strict isolation between internal SaaS staff authorization (**Platform RBAC**) and per-institute ERP authorization (**Institute RBAC**):

1. **Platform RBAC Domain (`platform_*`)** — stored in `platform_roles`, `platform_permissions`, `platform_role_permissions`, `platform_users`, `platform_user_roles`, `platform_user_institute_scopes`, resolved by `fn_platform_resolve_identity(user_id)`.
2. **Institute ERP RBAC Domain (`rbac_*`)** — stored in `app_roles`, `rbac_permissions`, `rbac_role_permissions`, `profiles`, resolved by `fn_rbac_get_effective_permissions(user_id, institute_id, role_name, ...)`.

A user authenticating for an Institute ERP route NEVER inherits `platform.*` permissions, and an institute registration request via `/api/auth/register` explicitly rejects `super_admin`, `superadmin`, or `platform_owner` with HTTP `403`. Furthermore, `GET /api/auth/users` filters out `super_admin` / `platform_owner` identities for institute-scoped callers so platform staff never appear in institute user directories.

## 2. Seeded Platform Roles & Privilege Levels

| Role Code | Display Name | Intended Responsibilities |
| --- | --- | --- |
| `PLATFORM_OWNER` | Platform Owner | Root SaaS owner (`is_system_owner = TRUE`); full permissions across all 33 platform permission keys. Protected by `trg_protect_last_platform_owner_*` against removing or deactivating the final owner. |
| `PLATFORM_SUPER_ADMIN` | Platform Super Admin | Operational platform governance across institutes, staff, subscriptions, and approvals without automatic bypass of explicit checks. |
| `TECHNICAL_ADMIN` | Technical Admin | Global configuration (`platform.configuration.*`), backups/data (`platform.data.*`), security center, and troubleshooting support sessions. |
| `BILLING_MANAGER` | Billing Manager | Subscription plans, institute lifecycle transitions, invoices, manual payment capture, and revenue/analytics (`platform.subscriptions.*`, `platform.billing.*`). Blocked (`403`) from platform user management. |
| `PLATFORM_SUPPORT` | Platform Support | Ticket triage, institute inspection within assigned `platform_user_institute_scopes` (if `all_institutes_scope = FALSE`), and creating/operating approved `support_sessions`. Cannot self-approve sensitive support sessions (`platform.support.approve` omitted -> HTTP `403`). |
| `AUDITOR` | Auditor | Strictly read-only inspection (`platform.audit.read`, `platform.compliance.read`, `platform.dashboard.read`, `platform.institutes.read`, etc.). All mutating POST/PUT/DELETE platform actions return HTTP `403`. |

## 3. Platform Permission Catalog (`platform_permissions`)

33 fine-grained permission keys exist under namespaces including:
- `platform.dashboard.read`
- `platform.institutes.read`, `platform.institutes.create`, `platform.institutes.update`, `platform.institutes.suspend`
- `platform.users.read`, `platform.users.manage`
- `platform.roles.read`, `platform.roles.manage`
- `platform.subscriptions.read`, `platform.subscriptions.manage`, `platform.billing.manage`
- `platform.analytics.read`
- `platform.audit.read`
- `platform.support.read`, `platform.support.create`, `platform.support.approve`
- `platform.tickets.read`, `platform.tickets.manage`
- `platform.configuration.read`, `platform.configuration.manage`
- `platform.data.read`, `platform.data.manage`
- `platform.compliance.read`, `platform.compliance.manage`
- `platform.notifications.read`, `platform.notifications.manage`
- `platform.security.read`, `platform.security.manage`

## 4. Backend Enforcement Primitives

- `get_platform_user` (`app/core/platform_security.py`): Decodes Bearer JWT, rejects `mfa_pending` tokens, validates active `platform_admin_sessions` session via `fn_platform_verify_session_active`, resolves identity via `fn_platform_resolve_identity`, and verifies active status.
- `require_platform_permission(*keys)` (`app/core/platform_security.py`): Dependency enforcing possession of at least one required platform permission (or `is_platform_owner`).
- `enforce_platform_institute_scope(actor, institute_id)` (`app/core/platform_security.py`): Enforces `platform_user_institute_scopes` restrictions when `actor["all_institutes_scope"]` is `FALSE`.
- Flutter Admin (`edu_shamiit_admin`): `PlatformShellScreen` dynamically hides sidebar items via `pAuth.hasPermission(it.permission!)`, and `app_router.dart` isolates `/platform/*` guards (`platformAuthProvider`) from Institute ERP guards (`authProvider` / `permissionProvider`).
