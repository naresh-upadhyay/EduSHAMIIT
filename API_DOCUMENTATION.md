# Platform Owner Administration API Documentation

All Platform Owner Administration endpoints are mounted under both `/api/platform` and `/api/v1/platform` in `EduSHAMIIT Backend/backend/app/main.py` via `app/platform/router.py` (178 OpenAPI entries across dual mounts). All database reads and writes execute PostgreSQL `fn_platform_*` stored procedures.

## 1. Authentication & Onboarding (`app/platform/auth.py`)

| Method & Path | Permission | Description |
| --- | --- | --- |
| `POST /api/platform/auth/login` | Public (Platform accounts only) | Authenticates credentials via Supabase Auth, verifies active `platform_users` status (`fn_platform_resolve_identity`), checks inline `totp_code` or returns short-lived `mfa_token` (`mfa_required: true`), registers `platform_admin_sessions` (`fn_platform_register_login_session`), and audits login outcome. |
| `POST /api/platform/auth/verify-mfa` | MFA pending JWT | Verifies 6-digit RFC 6238 TOTP code against `mfa_secret_enc` and issues full `platform` domain JWT + active session. |
| `GET /api/platform/auth/me` | Authenticated Platform User | Returns current `fn_platform_resolve_identity` payload. |
| `POST /api/platform/auth/logout` | Authenticated Platform User | Revokes current `platform_admin_sessions` row via `fn_platform_revoke_session` and writes `PLATFORM_LOGOUT` audit event. |
| `GET /api/platform/auth/invitation/{token}` | Public (token-gated) | Validates hashed `institute_admin_invitations` token without exposing other tenants. |
| `POST /api/platform/auth/accept-invitation` | Public (token-gated) | Creates/activates the invited Institute Admin in Supabase Auth & `profiles` via `fn_platform_accept_institute_invitation`. |

## 2. Database-Driven Lookups (`app/platform/lookups.py`)

- `GET /api/platform/lookups` — Calls `fn_platform_get_lookups(NULL, include_inactive)` (16 seeded keys such as `INSTITUTE_STATUS`, `SUBSCRIPTION_STATUS`, `BILLING_CYCLE`, `AGREEMENT_TYPE`, `TICKET_STATUS`, etc.).
- `GET /api/platform/lookups/{key_code}` — Fetches values for a single lookup key.
- `POST /api/platform/lookups/keys` (`platform.configuration.manage`) — Upserts lookup keys via `fn_platform_upsert_lookup_key`.
- `POST /api/platform/lookups/{key_code}/values` (`platform.configuration.manage`) — Upserts lookup options via `fn_platform_upsert_lookup_value`.
- `DELETE /api/platform/lookups/values/{value_id}` (`platform.configuration.manage`) — Deletes a lookup value via `fn_platform_delete_lookup_value`.

## 3. Dashboard, Analytics & Institute Lifecycle (`dashboard.py`, `institutes.py`)

- `GET /api/platform/dashboard` (`platform.dashboard.read`) — Executive KPIs, revenue, trends, system health (`fn_platform_get_dashboard_summary`).
- `GET /api/platform/analytics` & `GET /api/platform/analytics/export` (`platform.analytics.read`) — Revenue & tenant usage analytics CSV (`fn_platform_get_analytics`).
- `GET /api/platform/institutes` & `/institutes/export` (`platform.institutes.read`) — Paginated directory & CSV export scoped by actor's `platform_user_institute_scopes`.
- `POST /api/platform/institutes/register` (`platform.institutes.create`) — Registers institute + trial/paid subscription + hashed admin activation invitation (`fn_platform_register_institute_and_invite`).
- `GET /api/platform/institutes/{id}`, `PUT /institutes/{id}/profile`, `POST /institutes/{id}/status`, `POST /institutes/bulk-status`, `GET /api/platform/institute-users` — Full tenant lifecycle and status transitions (`activate`, `suspend`, `reactivate`).

## 4. Platform Users & RBAC (`users_roles.py`)

- `GET /api/platform/users`, `POST /api/platform/users`, `PUT /api/platform/users/{id}` (`platform.users.read` / `.manage`) — CRUD for internal platform staff with institute scope restrictions.
- `GET /api/platform/roles`, `POST /api/platform/roles`, `PUT /api/platform/roles/{id}`, `PUT /api/platform/roles/{id}/matrix`, `GET /api/platform/roles/history` (`platform.roles.read` / `.manage`) — Dynamic platform role CRUD, matrix editing (`fn_platform_save_role_matrix`), and change audit trail.

## 5. Support Sessions (`support_sessions.py`)

- `GET /api/platform/support-sessions`, `POST /api/platform/support-sessions`, `GET /api/platform/support-sessions/{id}`
- `POST /api/platform/support-sessions/{id}/decide` (`platform.support.approve`) — Approve or reject sensitive/pending sessions.
- `POST /api/platform/support-sessions/{id}/end` (`platform.support.create`)
- `POST /api/platform/support-sessions/{id}/revoke` (`platform.support.approve`)
- `GET /api/platform/support-sessions/{id}/validate` (`platform.support.read`)

## 6. Subscriptions, Billing & Webhooks (`subscriptions.py`)

- `GET /api/platform/subscriptions`, `POST /api/platform/subscriptions/plans`
- `POST /api/platform/subscriptions/{institute_id}/transition`, `POST /api/platform/subscriptions/{institute_id}/feature-override`, `GET /api/platform/subscriptions/{institute_id}/entitlement`
- `GET /api/platform/billing`, `POST /api/platform/billing/invoices`, `POST /api/platform/billing/payments/manual`
- `POST /api/platform/billing/webhooks/razorpay` — Verifies `X-Razorpay-Signature` (HMAC-SHA256) and records payments idempotently via `fn_platform_record_payment_idempotent`.

## 7. Operations, Governance & Security (`operations.py`)

- **Global Configuration**: `GET /api/platform/config`, `PUT /api/platform/config/{setting_key}`, `POST /api/platform/config/{setting_key}/rollback/{version}` (masked secrets + immutable version history).
- **Immutable Audit Logs**: `GET /api/platform/audit-logs`, `GET /api/platform/audit-logs/export`.
- **Data, Storage & Backups**: `GET /api/platform/data-storage`, `POST /api/platform/data-storage/backups`, `POST /api/platform/data-storage/deletion-requests`, `POST /api/platform/data-storage/deletion-requests/{id}/process`.
- **Tickets**: `GET /api/platform/tickets`, `GET/PUT /api/platform/tickets/{id}`, `POST /api/platform/tickets/{id}/notes`, `POST /api/platform/tickets/{id}/reply`.
- **Legal & DPDP Compliance**: `GET /api/platform/compliance`, `POST /compliance/agreements`, `POST /compliance/agreements/{id}/versions`, `POST /compliance/agreements/accept`, `POST /compliance/dpdp-requests`, `POST /compliance/breach-incidents`, `POST /compliance/retention-policies`.
- **Notifications**: `GET /api/platform/notifications`, `POST /api/platform/notifications`.
- **Security Center & Profile**: `PUT /api/platform/profile` (profile & Light/Green theme preferences), `GET /api/platform/security`, `POST /api/platform/security/sessions/{id}/revoke`, `POST /api/platform/security/mfa/setup|verify|disable`.

## 8. Infrastructure, API Gateway & Platform Workspace (`infra_apis.py`, `workspace.py`)

- **Infra Monitor (`infra_apis.py`)**: `GET /api/platform/infra`, `POST /api/platform/infra/alerts/{id}/ack`.
- **API Gateway (`infra_apis.py`)**: `GET /api/platform/api-gateway`, `POST /api/platform/api-gateway/configs`.
- **Work Management (`workspace.py`)**: `GET/POST /api/platform/work`, `PUT/DELETE /api/platform/work/{id}`.
- **Encrypted Vault Secrets (`workspace.py`)**: `GET/POST /api/platform/vault/secrets`, `PUT /api/platform/vault/secrets/{id}`, `GET /api/platform/vault/secrets/{id}/reveal`, `DELETE /api/platform/vault/secrets/{id}`.
- **Operations Calendar (`workspace.py`)**: `GET/POST /api/platform/calendar`, `PUT/DELETE /api/platform/calendar/{id}`.
- **Announcements (`workspace.py`)**: `GET/POST /api/platform/announcements`, `PUT/DELETE /api/platform/announcements/{id}`.
- **Team Direct Messaging (`workspace.py`)**: `GET/POST /api/platform/messages/threads`, `GET /api/platform/messages/threads/{id}`, `POST /api/platform/messages/threads/{id}/send`.
- **Platform AI Intelligence Chat (`workspace.py`)**: `GET /api/platform/ai-chat/conversations`, `GET/DELETE /api/platform/ai-chat/conversations/{id}`, `POST /api/platform/ai-chat/send`.

## 9. Exact ERP UI Parity Compatibility Layer (`compat.py` — `/api/platform/compat/*`)

Protected strictly by `get_platform_user` / `require_platform_permission` and backed exclusively by PostgreSQL `fn_platform_compat_*` stored procedures so reused 1:1 Flutter ERP screens operate identically on isolated `platform_*` tables:

- **Institutes, Roles, Infra & API Gateway**: `/api/platform/compat/admin-institutes/*` (directory, plans, roles/hierarchy/modules/users/audit-logs/pdf, infra stats/nodes/topology/alerts, gateway stats/traffic/APIs).
- **Users, Audit Logs & System Alerts**: `/api/platform/compat/auth/users*`, `/auth/register`, `/auth/bulk-update`, `/auth/bulk-delete`, `/admin-audit-logs*`, `/admin-system-alerts*`.
- **Profile, Appearance, Security & Documents**: `/api/platform/compat/admin-institutes/my-profile`, `/my-profile/theme`, `/my-profile/notifications`, `/my-profile/password`, `/my-profile/2fa/*`, `/my-profile/sessions/*`, `/documents`.
- **Vault & Announcements**: `/api/platform/compat/admin-vault/secrets*`, `/api/platform/compat/admin-announcements*`.
- **Lookups & Work Management**: `/api/platform/compat/lookups*`, `/api/platform/compat/v1-lookups*`, `/api/platform/compat/v1-work/*` (boards, teams, sprints, items, comments, checklists, overview).
- **Calendar, Messaging & AI Chat**: `/api/platform/compat/calendars*`, `/api/platform/compat/schedules*` (Asia/Kolkata IST normalization via `public.parse_tz_timestamp`), `/api/platform/compat/calendar/*`, `/api/platform/compat/messages*`, `/api/platform/compat/users/search`, `/api/platform/compat/groups*`, `/api/platform/compat/chat/*` (real LLM SSE streaming via `get_candidate_chain()` on `POST /chat/message`, `/chat/sessions`, `/chat/history/{id}`, `/chat/suggestions`).
