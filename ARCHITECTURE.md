# Architecture: Multi-Tenant SaaS Platform & Platform Owner Administration

## 1. High-Level Control Plane vs. Tenant Data Plane

EduSHAMIIT separates SaaS control-plane administration from per-institute ERP operations while preserving a single Supabase Authentication identity store (no duplicate password system):

```text
SHARED AUTHENTICATION (Supabase GoTrue auth.users / HS256 JWT)
       │
       ▼
IDENTITY RESOLVER
  ├── Platform Domain (`fn_platform_resolve_identity` -> `platform_users`, `platform_roles`)
  │     └── FastAPI Dependency: `get_platform_user`, `require_platform_permission`
  │           └── API Namespace: `/api/platform/*` & `/api/v1/platform/*`
  │                 └── Flutter Console: `edu_shamiit_admin` (`/platform/*` under `PlatformShellScreen`)
  │
  └── Institute Tenant Domain (`_hydrate_user_rbac` -> `profiles`, `fn_rbac_get_effective_permissions`)
        └── FastAPI Dependency: `get_current_user`, `require_permission`, `resolve_institute_id`
              ├── Optional Controlled Support Context (`X-Support-Session-Id` -> `fn_platform_validate_support_session`)
              └── Institute ERP APIs (`/api/auth/*`, `/api/admin/*`, `/api/v1/*`, etc.)
                    └── Flutter Institute ERP UI (`edu_shamiit_admin` + student/teacher/parent apps)
```

## 2. Core Components Implemented

- **PostgreSQL Control Plane (`EduSHAMIIT Database/edushamiit-db/migrations/658`..`677`)**:
  - Dedicated tables for Platform Identity (`platform_users`, `platform_roles`, `platform_permissions`, `platform_user_roles`, `platform_user_institute_scopes`, `platform_admin_sessions`, `platform_login_history`, `platform_role_change_history`), Operations & Team Workspace (`platform_audit_logs`, `platform_settings`, `platform_setting_versions`, `platform_notifications`, `platform_system_alerts`, `platform_notification_templates`, `platform_notification_deliveries`, `platform_system_health`, `platform_ticket_internal_notes`, `platform_user_documents`, `platform_work_boards`, `platform_work_teams`, `platform_work_team_members`, `platform_work_sprints`, `platform_work_items`, `platform_work_checklists`, `platform_work_comments`, `platform_vault_secrets`, `platform_vault_versions`, `platform_calendars`, `platform_calendar_events`, `platform_calendar_comments`, `platform_announcements`, `platform_message_threads`, `platform_message_participants`, `platform_messages`, `platform_ai_conversations`, `platform_ai_messages`), Support Sessions (`support_sessions`, `support_session_permissions`, `support_access_approvals`, `support_session_events`, `support_permission_definitions`), Subscriptions & Billing (`institute_admin_invitations`, `subscription_features`, `subscription_plan_features`, `institute_subscriptions`, `institute_feature_overrides`, `subscription_invoices`, `subscription_payments`, `subscription_events`), Compliance & Backups (`institute_agreements`, `agreement_versions`, `agreement_acceptances`, `data_access_requests`, `data_deletion_requests`, `data_retention_policies`, `data_breach_incidents`, `institute_storage_usage`, `backup_records`, `institute_usage_metrics`), and Platform Lookups (`platform_lookup_keys`, `platform_lookup_values`).
  - Database-encapsulated business logic via `fn_platform_*` and `fn_platform_compat_*` PL/pgSQL stored procedures invoked through `call_sp` / `call_sp_tx` in `app/services/db_pool.py`.

- **FastAPI Backend (`EduSHAMIIT Backend/backend/app/`)**:
  - Security & Identity Dependencies: `app/core/platform_security.py`, `app/middleware/auth.py`
  - Subscription Enforcement Service & Middleware: `app/services/subscription_service.py`, `enforce_modules_middleware` in `app/main.py`
  - Modular Platform Routers (`app/platform/`): `auth.py`, `lookups.py`, `dashboard.py`, `institutes.py`, `users_roles.py`, `support_sessions.py`, `subscriptions.py`, `operations.py`, `infra_apis.py`, `workspace.py`, and `compat.py` (`/api/platform/compat/*` ERP UI parity bridge), aggregated in `app/platform/router.py`.

- **Flutter Frontend (`edu_shamiit_core` & `edu_shamiit_admin`)**:
  - Shared `edu_shamiit_core`: `ApiService` (`ApiService.isPlatformMode`, `ApiService.platformUser`, `ApiService.rewriteEndpoint(endpoint)` isolating shared/moved ERP API prefixes to `/platform/compat/*` with `platform_auth_token`, recursive `_deepNormalizeJson` for Flutter Web `LinkedMap` safety, and no `X-Institute-Id`), `AiChatProvider` (platform SSE & session routing), `SupportSessionNotifier` / `supportSessionProvider`, persistent `SupportSessionBanner`, and `UserAppearanceNotifier` (defaulting `Light` theme + Emerald Green `#10B981`).
  - `edu_shamiit_admin`: Isolated `PlatformAuthNotifier` (`platformAuthProvider`), `PlatformLookupsNotifier`, `PlatformShellScreen` `ShellRoute` (`/platform/*` mounting exact 1:1 shared/moved ERP UIs — `AdminInstitutesScreen`, `AdminUsersScreen`, `AdminRolesScreen` (`/platform/roles` & `/platform/roles/matrix`), `AuditLogScreen`, `AlertsNotificationsScreen`, `AdminInfraMonitorScreen`, `ApisScreen`, `LookupManagementScreen`, `WorkManagementScreen`, `VaultSecretsScreen`, `UniversalCalendarScreen`, `AnnouncementsScreen`, `MessagingScreen`, `AiChatScreen`, and `MyProfileScreen` — while excluding `Institute Users Overview` and academic homework/assignment/class-section/student options), `/activate-institute-admin` invite activation flow, and complete removal of `Platform Owner` / SaaS Infrastructure / Institutes Directory / API Gateway navigation items and direct route access from Institute Admin sidebar & router.

## 3. Navigation & Auth Boundary Rules

1. **No Manual Platform Passwords**: Platform login authenticates against shared Supabase Auth (`auth.users`) and validates membership and active status inside `platform_users` via `fn_platform_resolve_identity`.
2. **Institute Users Denied from Platform Portal**: Institute accounts without an active `platform_users` record receive HTTP `403` from `/api/platform/auth/login` and all `/api/platform/*` routes.
3. **Separate Navigation Shells**: Authenticated platform sessions route within `/platform/*` (`PlatformShellScreen`). Entering an Institute ERP tenant context requires starting an explicit, audited support session (`support_sessions`) rather than password sharing or hidden privilege inheritance.
