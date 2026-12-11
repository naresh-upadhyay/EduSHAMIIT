# Security Test Report — Multi-Tenant SaaS Platform & Platform Owner Admin

**Execution Scope**: Executed directly against live FastAPI (`TestClient(app)` inside `edushamiit-api`), PostgreSQL 15 (`supabase-db`), Redis (`edushamiit-redis`), and GoTrue (`supabase-auth`).

## 1. Security Vulnerabilities Discovered & Remediated During Testing

1. **JWT Claim Missing `institute_id` Header-Spoof Bypass (`app/middleware/auth.py`)**:
   - *Discovery*: Standard Supabase GoTrue JWTs omit `institute_id` in top-level JWT claims. `_apply_institute_header_to_user` allowed a fallback (`home_institute or header_institute`) when `home_institute` was `None`, allowing `GET /api/admin/system-config?institute_id=<institute_b>` with spoofed `X-Institute-ID` to return HTTP `200`. Also `get_current_user_optional` omitted `profiles` lookup, bypassing `enforce_modules_middleware` feature checks.
   - *Fix*: Added shared `_enrich_user_profile_context` resolving `(institute_id, role, status)` from `public.profiles` for both `_hydrate_user_rbac` and `get_current_user_optional`, and hardened `_apply_institute_header_to_user` to raise HTTP `403` if `not can_switch_tenant and (not home_institute or header_institute != home_institute)`. Re-verified -> returns HTTP `403`.
2. **Suspended Institute Bypass on `/api/auth/users` & `/api/auth/register` (`app/main.py` & `app/api/auth.py`)**:
   - *Discovery*: `enforce_modules_middleware` exempted the entire `/api/auth` prefix, and `/api/auth/register` caught `HTTPException(403)` in `except Exception` converting it to `400`.
   - *Fix*: Narrowed `enforce_modules_middleware` exemptions strictly to unauthenticated auth routes (`/api/auth/login`, `/logout`, `/refresh`, `/forgot-password`, `/reset-password`, `/send-otp`, `/verify-otp`), and added `except HTTPException: raise` in `register`. Re-verified -> suspended institute `/api/auth/users` and over-quota `/api/auth/register` return HTTP `403`.
3. **`platform_audit_logs` FK Cascade Conflict (`670_fix_platform_audit_logs_fk.sql`)**:
   - *Discovery*: `ON DELETE SET NULL` on `target_institute_id` triggered an `UPDATE` blocked by `trg_immutable_platform_audit_logs` whenever deleting an institute.
   - *Fix*: Dropped `platform_audit_logs_target_institute_id_fkey` so historical institute UUIDs remain preserved in append-only logs cleanly.
4. **Pre-Update Setting Version Missing Snapshot (`672_fix_setting_baseline_version_snapshot.sql`)**:
   - *Discovery*: Rolling back to `v1` of seeded `platform_settings` failed with `404` before `v1` had a `platform_setting_versions` row.
   - *Fix*: Backfilled baseline snapshots and updated `fn_platform_save_setting` to always snapshot `v_row.version` prior to increment.

## 2. Verified Security Test Results (`test_saas_platform_comprehensive.py`)

- **Authentication Security (5/5 PASS)**:
  - `test_disabled_platform_user_rejected`: **PASS** (`401`/`403`)
  - `test_mfa_login_enforced_and_totp_verified`: **PASS** (real GoTrue password sign-in -> `mfa_required` -> bad TOTP `401` -> valid TOTP `200`)
  - `test_revoked_platform_session_rejected`: **PASS** (session active `200` -> revoked -> immediately `401`)
  - `test_institute_user_rejected_from_platform_login`: **PASS** (`403`)
  - `test_tampered_and_alg_none_jwt_rejected`: **PASS** (both rejected with `401`)
- **Authorization & RBAC Separation (5/5 PASS)**:
  - `test_auditor_read_only_and_cannot_mutate`: **PASS**
  - `test_billing_manager_cannot_manage_platform_users_or_support`: **PASS**
  - `test_institute_admin_blocked_from_all_platform_endpoints`: **PASS**
  - `test_institute_admin_cannot_assign_platform_role_via_register`: **PASS** (`403`)
  - `test_institute_user_directory_excludes_platform_owners`: **PASS** (`shamiitltd@gmail.com` & `super_admin` absent)
- **3-Institute Multi-Tenant Isolation (5/5 PASS)**:
  - `test_cross_institute_header_spoofing_blocked_on_erp_routes`: **PASS** (`403`)
  - `test_institute_a_audit_logs_and_export_never_leak_institute_b`: **PASS** (`403` cross-institute param + own logs exclude Institute B)
  - `test_institute_a_cannot_access_institute_b_ticket_or_attachments`: **PASS** (`403` get/put/delete/attachments + filtered list)
  - `test_scoped_platform_support_staff_cannot_access_unassigned_institute_b`: **PASS** (`200` on assigned Institute A, `403` on unassigned Institute B)
  - `test_transaction_scoped_tenant_context_isolation`: **PASS** (`SET LOCAL` Institute A -> Institute B -> unassigned returns `None`)
- **Support Sessions, Webhooks, DB Integrity & OWASP (6/6 PASS)**:
  - Sensitive support approval (`pending_approval` -> blocked self-approve `403` -> owner approve -> Institute A ERP `200` + Institute B `403` + `support_session_events` recorded -> immediate `revoke` -> `403`).
  - Razorpay HMAC invalid signature (`401`), valid capture (`duplicate=False`), replay (`duplicate=True`).
  - Immutable `platform_audit_logs` (`UPDATE`/`DELETE` blocked by trigger) & RLS enabled on all 6 tested control-plane tables.
  - SQLi-like strings on UUID & search params handled safely (`400` invalid UUID, parameterized safe `200` search).
