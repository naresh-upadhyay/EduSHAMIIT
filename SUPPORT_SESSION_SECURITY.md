# Controlled Support Session Security Model

## 1. Zero Password Impersonation Principle

Platform staff never hold institute user passwords, never mint static institute admin accounts for themselves inside tenant directories, and cannot inspect or modify institute ERP data by silently switching `X-Institute-Id`. All cross-tenant support access uses **time-bound, permission-scoped, approval-gated support sessions**.

## 2. Support Session Lifecycle & State Machine

Managed via `support_sessions`, `support_session_permissions`, `support_access_approvals`, `support_session_events`, and `support_permission_definitions` (Migration `660` & `665`):

1. **Request (`POST /api/platform/support-sessions`)**:
   - Actor selects target `institute_id`, mandatory `reason` (minimum 10 characters), `duration_minutes` (bounded 5–240), optional linked ticket, and specific `permission_keys` from `support_permission_definitions`.
   - Non-sensitive requests (e.g., `institute.profile.read`, `students.read`, `attendance.read`, `fees.read`, `reports.read`, `configuration.read`) start `active` with computed `expires_at` (unless policy/request specifies otherwise).
   - Sensitive permission requests (`fees.manage`, `bulk.export`, `records.delete`) automatically start in `pending_approval` and create a pending `support_access_approvals` record.
2. **Independent Approval (`POST /api/platform/support-sessions/{id}/decide`)**:
   - Requires `platform.support.approve` permission. Actors lacking approval rights (verified in `TestSupportSessions` via support agent self-approval attempt) receive HTTP `403`.
3. **Runtime Middleware Validation (`app/middleware/auth.py`)**:
   - Requests carrying `X-Support-Session-Id` run `fn_platform_validate_support_session(session_id, user_id)`.
   - Validates actor ownership, active `platform_users` status, `status = 'active'`, and `expires_at > NOW()` (automatically marking overdue sessions as `expired`).
   - Enforces single-tenant lock: rejects mismatched `X-Institute-Id` headers with HTTP `403`.
   - Sets `user["is_system_root"] = False` and replaces permissions strictly with `mapped_institute_keys` derived from `support_permission_definitions`.
   - Logs every HTTP request executed under the support context into `support_session_events` via `fn_platform_log_support_event`.
4. **Immediate Termination (`end` / `revoke`)**:
   - Clicking **End Support Session** in the persistent `SupportSessionBanner` (or revoking from `/platform/support-sessions`) updates `support_sessions.status` to `ended`/`revoked` and invalidates the `X-Support-Session-Id` header immediately on subsequent requests.

## 3. Visible UI Disclosure

While a support session is active (`supportSessionProvider`), `edu_shamiit_admin` renders the non-dismissible high-visibility warning banner (`SupportSessionBanner`) at the top of `DashboardScreen` (desktop and mobile) showing target institute, session code, actor identity, reason, start/expiry time, live countdown timer, granted scopes, and one-click **End Support Session** button. Platform-only navigation routes remain hidden during support sessions.
