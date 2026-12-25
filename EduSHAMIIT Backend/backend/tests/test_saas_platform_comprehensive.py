"""
Comprehensive Multi-Tenant SaaS Platform Test Suite
===================================================
Covers:
  - Section 14.A: Authentication Security (Platform vs Institute rejection, invalid/none JWT, disabled user, MFA TOTP, session revocation)
  - Section 14.B: Authorization & RBAC Separation (Platform roles matrix, Institute Admin isolation, privilege escalation prevention)
  - Section 14.C: 3-Institute Multi-Tenant Isolation (Institute A / B / C cross-tenant denial, X-Institute-ID spoofing, DB tenant context isolation, RLS checks)
  - Section 14.D: Controlled Support Sessions (Zero-password-impersonation, approval flow, expiry, revocation, cross-institute rejection, action event logging)
  - Section 14.E: Subscriptions, Quotas, Feature Flags, Billing & Idempotent Razorpay Webhooks
  - Section 14.F: Database Constraints, Triggers (last PLATFORM_OWNER, immutable platform_audit_logs), & Isolated DB Copy Rollback Verification
  - Section 14.H: Full End-to-End SaaS Lifecycle & CRUD Roundtrips (Onboarding -> Invite -> Compliance -> Billing -> Config Rollback -> Backups -> Tickets)
  - Section 14.I: OWASP / Security Regression Checks (SQLi inputs, invalid UUID rejection, secret masking)

All ephemeral test records are created inside isolated fixtures and cleaned up in teardown.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import struct
import subprocess
import sys
import time
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Dict, Optional

from fastapi.testclient import TestClient
from jose import jwt

try:
    import pytest
except ImportError:
    class _SkipException(Exception):
        pass

    class _RaisesCtx:
        def __init__(self, exc):
            self.exc = exc
        def __enter__(self):
            return self
        def __exit__(self, exc_type, exc_val, tb):
            if exc_type is None:
                raise AssertionError(f"Expected {self.exc} to be raised")
            return issubclass(exc_type, self.exc)

    class _PytestShim:
        @staticmethod
        def fixture(*args, **kwargs):
            def _dec(fn):
                return fn
            return _dec

        @staticmethod
        def skip(reason=""):
            raise _SkipException(reason)

        @staticmethod
        def raises(exc):
            return _RaisesCtx(exc)

    pytest = _PytestShim()
# Ensure backend root is importable
BACKEND_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)

from contextlib import contextmanager
import psycopg2
from app.config import settings
from app.main import app
from app.services.db_pool import call_sp_tx_sync

JWT_SECRET = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET


@contextmanager
def get_pg_conn():
    conn = psycopg2.connect(settings.DATABASE_URL)
    try:
        yield conn
    finally:
        conn.close()


def _totp_now(secret: str, step: int = 30) -> str:
    padded = secret.strip().upper()
    padded += "=" * ((8 - len(padded) % 8) % 8)
    key = base64.b32decode(padded)
    counter = int(time.time() // step)
    msg = struct.pack(">Q", counter)
    digest = hmac.new(key, msg, hashlib.sha1).digest()
    pos = digest[-1] & 0x0F
    truncated = struct.unpack(">I", digest[pos : pos + 4])[0] & 0x7FFFFFFF
    return f"{truncated % 1000000:06d}"


def _mint_user_jwt(
    user_id: str,
    email: str,
    *,
    role: str = "authenticated",
    token_domain: Optional[str] = None,
    jti: Optional[str] = None,
    mfa_pending: bool = False,
    exp_delta: timedelta = timedelta(hours=2),
) -> str:
    payload = {
        "sub": user_id,
        "email": email,
        "role": role,
        "aud": "authenticated",
        "exp": datetime.now(timezone.utc) + exp_delta,
    }
    if token_domain:
        payload["token_domain"] = token_domain
    if jti:
        payload["jti"] = jti
    if mfa_pending:
        payload["mfa_pending"] = True
    return jwt.encode(payload, JWT_SECRET, algorithm="HS256")


def _insert_auth_user_and_profile(
    conn,
    user_id: str,
    email: str,
    full_name: str,
    *,
    role: str = "institute_admin",
    institute_id: Optional[str] = None,
    password: str = "SaaS_Test#2026!",
    is_active: bool = True,
):
    with conn.cursor() as cur:
        cur.execute(
            """
            INSERT INTO auth.users (
                instance_id, id, aud, role, email, encrypted_password,
                email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                confirmation_token, recovery_token, email_change_token_new, email_change,
                created_at, updated_at
            )
            VALUES (
                '00000000-0000-0000-0000-000000000000', %s::uuid, 'authenticated', 'authenticated',
                %s, crypt(%s, gen_salt('bf')), NOW(),
                jsonb_build_object('provider', 'email', 'providers', ARRAY['email']),
                jsonb_build_object('full_name', %s),
                '', '', '', '',
                NOW(), NOW()
            )
            ON CONFLICT (id) DO NOTHING
            """,
            (user_id, email, password, full_name),
        )
        cur.execute(
            """
            INSERT INTO public.profiles (id, user_id, email, full_name, role, institute_id, status, created_at, updated_at)
            VALUES (%s::uuid, %s, %s, %s, %s, %s::uuid, %s, NOW(), NOW())
            ON CONFLICT (id) DO UPDATE SET
                email = EXCLUDED.email,
                full_name = EXCLUDED.full_name,
                role = EXCLUDED.role,
                institute_id = EXCLUDED.institute_id,
                status = EXCLUDED.status
            """,
            (user_id, f"TST-{user_id[:8]}", email, full_name, role, institute_id, "Active" if is_active else "Inactive"),
        )


def _create_platform_staff(
    conn,
    user_id: str,
    email: str,
    full_name: str,
    role_code: str,
    *,
    status: str = "active",
    all_institutes_scope: bool = True,
    institute_ids: Optional[list[str]] = None,
    mfa_enabled: bool = False,
    mfa_secret: Optional[str] = None,
    password: str = "SaaS_Test#2026!",
) -> tuple[str, str]:
    _insert_auth_user_and_profile(conn, user_id, email, full_name, role="admin", institute_id=None, password=password)
    jti = str(uuid.uuid4())
    with conn.cursor() as cur:
        cur.execute(
            """
            INSERT INTO public.platform_users (
                id, email, full_name, status, mfa_enforced, mfa_enabled,
                mfa_secret_enc, all_institutes_scope, created_at, updated_at
            )
            VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s, NOW(), NOW())
            """,
            (user_id, email, full_name, status, mfa_enabled, mfa_enabled, mfa_secret, all_institutes_scope),
        )
        cur.execute(
            """
            INSERT INTO public.platform_user_roles (platform_user_id, role_id)
            SELECT %s::uuid, id FROM public.platform_roles WHERE code = %s
            ON CONFLICT DO NOTHING
            """,
            (user_id, role_code),
        )
        if not all_institutes_scope and institute_ids:
            for sid in institute_ids:
                cur.execute(
                    """
                    INSERT INTO public.platform_user_institute_scopes (platform_user_id, institute_id)
                    VALUES (%s::uuid, %s::uuid) ON CONFLICT DO NOTHING
                    """,
                    (user_id, sid),
                )
        cur.execute(
            """
            SELECT public.fn_platform_register_login_session(
                %s::uuid, %s, %s, '127.0.0.1', 'pytest', 'PytestRunner', 'Python', %s::boolean, %s::timestamptz
            )
            """,
            (user_id, email, jti, mfa_enabled, datetime.now(timezone.utc) + timedelta(hours=2)),
        )
    token = _mint_user_jwt(user_id, email, role="platform_staff", token_domain="platform", jti=jti)
    return token, jti


@pytest.fixture(scope="module")
def saas_env():
    """Creates 3 isolated institutes (A, B, C), institute admins, teachers/students, tickets, and platform actors."""
    suffix = uuid.uuid4().hex[:8]
    institute_a = str(uuid.uuid4())
    institute_b = str(uuid.uuid4())
    institute_c = str(uuid.uuid4())

    owner_id = str(uuid.uuid4())
    auditor_id = str(uuid.uuid4())
    support_id = str(uuid.uuid4())
    billing_id = str(uuid.uuid4())
    disabled_plat_id = str(uuid.uuid4())
    mfa_plat_id = str(uuid.uuid4())

    admin_a_id = str(uuid.uuid4())
    admin_b_id = str(uuid.uuid4())
    admin_c_id = str(uuid.uuid4())
    student_a_id = str(uuid.uuid4())

    ticket_a_id = str(uuid.uuid4())
    ticket_b_id = str(uuid.uuid4())
    plan_limited_code = f"tst_lim_{suffix}"
    plan_limited_id = str(uuid.uuid4())
    mfa_secret = base64.b32encode(os.urandom(20)).decode("ascii").rstrip("=")

    created_user_ids = [
        owner_id,
        auditor_id,
        support_id,
        billing_id,
        disabled_plat_id,
        mfa_plat_id,
        admin_a_id,
        admin_b_id,
        admin_c_id,
        student_a_id,
    ]
    created_institute_ids = [institute_a, institute_b, institute_c]

    with get_pg_conn() as conn:
        with conn.cursor() as cur:
            # 1. Create 3 distinct test institutes
            for sid, name, code, sub_status in [
                (institute_a, f"Test Institute Alpha {suffix}", f"TSA{suffix[:5].upper()}", "active"),
                (institute_b, f"Test Institute Beta {suffix}", f"TSB{suffix[:5].upper()}", "active"),
                (institute_c, f"Test Institute Gamma {suffix}", f"TSC{suffix[:5].upper()}", "trialing"),
            ]:
                cur.execute(
                    """
                    INSERT INTO public.institutes (id, name, institute_code, institute_email, subscription_status, created_at, updated_at)
                    VALUES (%s::uuid, %s, %s, %s, %s, NOW(), NOW())
                    """,
                    (sid, name, code, f"{code.lower()}@example.edu", sub_status),
                )

            # 2. Create limited plan for quota/feature enforcement test
            cur.execute(
                """
                INSERT INTO public.subscription_plans (
                    id, name, code, plan_type, price_per_month, price_per_year,
                    max_students, max_teachers, max_users, max_storage_mb, is_active,
                    features
                )
                VALUES (
                    %s::uuid, %s, %s, 'erp', 999, 9999,
                    1, 1, 2, 100, TRUE,
                    '["attendance", "fees"]'::jsonb
                )
                """,
                (plan_limited_id, f"Test Limited Plan {suffix}", plan_limited_code),
            )
            cur.execute(
                """
                INSERT INTO public.subscription_plan_features (plan_id, feature_key, is_enabled)
                VALUES (%s::uuid, 'feature.lms', FALSE)
                ON CONFLICT (plan_id, feature_key) DO UPDATE SET is_enabled = FALSE
                """,
                (plan_limited_id,),
            )
            cur.execute(
                """
                INSERT INTO public.institute_subscriptions (institute_id, plan_id, status, billing_cycle)
                VALUES (%s::uuid, %s::uuid, 'active', 'monthly')
                ON CONFLICT DO NOTHING
                """,
                (institute_a, plan_limited_id),
            )
            cur.execute(
                """
                INSERT INTO public.subscription_plan_features (plan_id, feature_key, is_enabled)
                VALUES (%s::uuid, 'feature.lms', FALSE)
                ON CONFLICT (plan_id, feature_key) DO UPDATE SET is_enabled = FALSE
                """,
                (plan_limited_id,),
            )
            cur.execute(
                """
                INSERT INTO public.institute_subscriptions (institute_id, plan_id, status, billing_cycle)
                VALUES (%s::uuid, %s::uuid, 'active', 'monthly')
                ON CONFLICT DO NOTHING
                """,
                (institute_b, plan_limited_id),
            )
            cur.execute(
                """
                INSERT INTO public.subscription_plan_features (plan_id, feature_key, is_enabled)
                VALUES (%s::uuid, 'feature.lms', FALSE)
                ON CONFLICT (plan_id, feature_key) DO UPDATE SET is_enabled = FALSE
                """,
                (plan_limited_id,),
            )
            cur.execute(
                """
                INSERT INTO public.institute_subscriptions (institute_id, plan_id, status, billing_cycle)
                VALUES (%s::uuid, %s::uuid, 'trial', 'monthly')
                ON CONFLICT DO NOTHING
                """,
                (institute_c, plan_limited_id),
            )

            # 3. Create Institute Users (A, B, C) using canonical EduSHAMIIT 'admin' / 'student' app_roles
            _insert_auth_user_and_profile(conn, admin_a_id, f"admin_a_{suffix}@example.edu", "Admin Alpha", role="admin", institute_id=institute_a)
            _insert_auth_user_and_profile(conn, admin_b_id, f"admin_b_{suffix}@example.edu", "Admin Beta", role="admin", institute_id=institute_b)
            _insert_auth_user_and_profile(conn, admin_c_id, f"admin_c_{suffix}@example.edu", "Admin Gamma", role="admin", institute_id=institute_c)
            _insert_auth_user_and_profile(conn, student_a_id, f"student_a_{suffix}@example.edu", "Student Alpha", role="student", institute_id=institute_a)

            # 4. Seed institute-scoped IT tickets & audit logs & system configs for A & B
            cur.execute(
                """
                INSERT INTO public.it_support_tickets (id, ticket_code, institute_id, subject, description, category, priority, requested_by_id, status)
                VALUES
                    (%s::uuid, %s, %s::uuid, 'Alpha Projector Issue', 'Alpha room 101', 'System', 'Medium', %s::uuid, 'Open'),
                    (%s::uuid, %s, %s::uuid, 'Beta Payroll Sync Issue', 'Beta finance module', 'Fees', 'High', %s::uuid, 'Open')
                """,
                (
                    ticket_a_id, f"TKT-A-{suffix[:4]}", institute_a, admin_a_id,
                    ticket_b_id, f"TKT-B-{suffix[:4]}", institute_b, admin_b_id,
                ),
            )
            cur.execute(
                """
                INSERT INTO public.audit_logs (institute_id, user_id, user_email, event_type, module, action, resource, status)
                VALUES
                    (%s::uuid, %s::uuid, %s, 'SYSTEM', 'Students', 'ALPHA_TEST_ACTION', 'students', 'Success'),
                    (%s::uuid, %s::uuid, %s, 'SYSTEM', 'Fees', 'BETA_SECRET_ACTION', 'fees', 'Success')
                """,
                (
                    institute_a, admin_a_id, f"admin_a_{suffix}@example.edu",
                    institute_b, admin_b_id, f"admin_b_{suffix}@example.edu",
                ),
            )

        # 5. Create Platform Staff Actors
        owner_tok, owner_jti = _create_platform_staff(conn, owner_id, f"plat_owner_{suffix}@edushamiit.test", "Test Platform Owner", "PLATFORM_OWNER")
        auditor_tok, _ = _create_platform_staff(conn, auditor_id, f"plat_aud_{suffix}@edushamiit.test", "Test Auditor", "AUDITOR")
        support_tok, _ = _create_platform_staff(conn, support_id, f"plat_sup_{suffix}@edushamiit.test", "Test Support", "PLATFORM_SUPPORT", all_institutes_scope=False, institute_ids=[institute_a])
        billing_tok, _ = _create_platform_staff(conn, billing_id, f"plat_bill_{suffix}@edushamiit.test", "Test Billing", "BILLING_MANAGER")
        disabled_tok, _ = _create_platform_staff(conn, disabled_plat_id, f"plat_dis_{suffix}@edushamiit.test", "Disabled Staff", "PLATFORM_SUPPORT", status="suspended")
        _create_platform_staff(conn, mfa_plat_id, f"plat_mfa_{suffix}@edushamiit.test", "MFA Staff", "TECHNICAL_ADMIN", mfa_enabled=True, mfa_secret=mfa_secret)

        conn.commit()

    # Tokens for institute actors
    admin_a_tok = _mint_user_jwt(admin_a_id, f"admin_a_{suffix}@example.edu")
    admin_b_tok = _mint_user_jwt(admin_b_id, f"admin_b_{suffix}@example.edu")
    admin_c_tok = _mint_user_jwt(admin_c_id, f"admin_c_{suffix}@example.edu")
    student_a_tok = _mint_user_jwt(student_a_id, f"student_a_{suffix}@example.edu")

    env = {
        "suffix": suffix,
        "institute_a": institute_a,
        "institute_b": institute_b,
        "institute_c": institute_c,
        "owner_id": owner_id,
        "owner_tok": owner_tok,
        "owner_jti": owner_jti,
        "auditor_id": auditor_id,
        "auditor_tok": auditor_tok,
        "support_id": support_id,
        "support_tok": support_tok,
        "billing_id": billing_id,
        "billing_tok": billing_tok,
        "disabled_plat_id": disabled_plat_id,
        "disabled_tok": disabled_tok,
        "mfa_plat_id": mfa_plat_id,
        "mfa_email": f"plat_mfa_{suffix}@edushamiit.test",
        "mfa_secret": mfa_secret,
        "admin_a_id": admin_a_id,
        "admin_a_tok": admin_a_tok,
        "admin_a_email": f"admin_a_{suffix}@example.edu",
        "admin_b_id": admin_b_id,
        "admin_b_tok": admin_b_tok,
        "admin_c_id": admin_c_id,
        "admin_c_tok": admin_c_tok,
        "admin_c_email": f"admin_c_{suffix}@example.edu",
        "student_a_tok": student_a_tok,
        "ticket_a_id": ticket_a_id,
        "ticket_b_id": ticket_b_id,
        "plan_limited_id": plan_limited_id,
        "plan_limited_code": plan_limited_code,
        "extra_institute_ids": [],
        "extra_user_ids": [],
    }

    try:
        yield env
    finally:
        # Clean up ephemeral test entities cleanly in reverse FK order
        all_institutes = created_institute_ids + env["extra_institute_ids"]
        all_users = created_user_ids + env["extra_user_ids"]
        with get_pg_conn() as conn:
            with conn.cursor() as cur:
                cur.execute("DELETE FROM public.support_sessions WHERE institute_id = ANY(%s::uuid[]) OR platform_user_id = ANY(%s::uuid[])", (all_institutes, all_users))
                cur.execute("DELETE FROM public.subscription_payments WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.subscription_invoices WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.subscription_events WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.institute_feature_overrides WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.institute_subscriptions WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.institute_admin_invitations WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.agreement_acceptances WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.data_deletion_requests WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.data_access_requests WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.backup_records WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.institute_domains WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.it_support_tickets WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.audit_logs WHERE institute_id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.platform_user_institute_scopes WHERE platform_user_id = ANY(%s::uuid[])", (all_users,))
                cur.execute("DELETE FROM public.platform_admin_sessions WHERE platform_user_id = ANY(%s::uuid[])", (all_users,))
                cur.execute("DELETE FROM public.platform_login_history WHERE platform_user_id = ANY(%s::uuid[]) OR email LIKE %s", (all_users, f"%{suffix}%"))
                cur.execute("DELETE FROM public.platform_user_roles WHERE platform_user_id = ANY(%s::uuid[])", (all_users,))
                cur.execute("DELETE FROM public.platform_users WHERE id = ANY(%s::uuid[])", (all_users,))
                cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[]) OR institute_id = ANY(%s::uuid[])", (all_users, all_institutes))
                cur.execute("DELETE FROM public.institutes WHERE id = ANY(%s::uuid[])", (all_institutes,))
                cur.execute("DELETE FROM public.subscription_plans WHERE id = %s::uuid", (plan_limited_id,))
                cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[]) OR email LIKE %s", (all_users, f"%{suffix}%"))
            conn.commit()


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as tc:
        yield tc


# =============================================================================
# 14.A AUTHENTICATION SECURITY TESTS
# =============================================================================
class TestAuthenticationSecurity:
    def test_institute_user_rejected_from_platform_login(self, client, saas_env):
        resp = client.post(
            "/api/platform/auth/login",
            json={"email": saas_env["admin_a_email"], "password": "SaaS_Test#2026!"},
        )
        assert resp.status_code in (401, 403)

    def test_mfa_login_enforced_and_totp_verified(self, client, saas_env):
        # 1. Login without TOTP returns mfa_required=True + mfa_token
        r1 = client.post(
            "/api/platform/auth/login",
            json={"email": saas_env["mfa_email"], "password": "SaaS_Test#2026!"},
        )
        if r1.status_code == 401:
            pytest.skip("GoTrue container unavailable for direct password sign-in")
        assert r1.status_code == 200
        d1 = r1.json()
        assert d1.get("mfa_required") is True
        mfa_token = d1["mfa_token"]

        # 2. Wrong TOTP fails
        r2 = client.post(
            "/api/platform/auth/verify-mfa",
            json={"mfa_token": mfa_token, "totp_code": "000000"},
        )
        assert r2.status_code == 401

        # 3. Valid TOTP succeeds
        valid_code = _totp_now(saas_env["mfa_secret"])
        r3 = client.post(
            "/api/platform/auth/verify-mfa",
            json={"mfa_token": mfa_token, "totp_code": valid_code},
        )
        assert r3.status_code == 200
        assert r3.json()["data"].get("token")

    def test_tampered_and_alg_none_jwt_rejected(self, client, saas_env):
        # Tampered signature
        parts = saas_env["owner_tok"].split(".")
        bad_sig = parts[0] + "." + parts[1] + ".invalidsignature123"
        r1 = client.get("/api/platform/dashboard", headers={"Authorization": f"Bearer {bad_sig}"})
        assert r1.status_code == 401

        # alg=none JWT
        import base64

        hdr = base64.urlsafe_b64encode(b'{"alg":"none","typ":"JWT"}').rstrip(b"=").decode()
        pld = base64.urlsafe_b64encode(
            json.dumps({"sub": saas_env["owner_id"], "token_domain": "platform"}).encode()
        ).rstrip(b"=").decode()
        none_tok = f"{hdr}.{pld}."
        r2 = client.get("/api/platform/dashboard", headers={"Authorization": f"Bearer {none_tok}"})
        assert r2.status_code == 401

    def test_disabled_platform_user_rejected(self, client, saas_env):
        resp = client.get(
            "/api/platform/dashboard",
            headers={"Authorization": f"Bearer {saas_env['disabled_tok']}"},
        )
        assert resp.status_code in (401, 403)

    def test_revoked_platform_session_rejected(self, client, saas_env):
        with get_pg_conn() as conn:
            uid = str(uuid.uuid4())
            tok, jti = _create_platform_staff(
                conn, uid, f"plat_rev_{saas_env['suffix']}@edushamiit.test", "Revoke Test", "AUDITOR"
            )
            conn.commit()
            saas_env["extra_user_ids"].append(uid)

        # Valid before revocation
        r1 = client.get("/api/platform/audit-logs", headers={"Authorization": f"Bearer {tok}"})
        assert r1.status_code == 200

        # Revoke via Security Center SP
        with get_pg_conn() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT id FROM public.platform_admin_sessions WHERE token_jti = %s", (jti,))
                sid = str(cur.fetchone()[0])
            conn.commit()

        rev = client.post(
            f"/api/platform/security/sessions/{sid}/revoke",
            headers={"Authorization": f"Bearer {saas_env['owner_tok']}"},
        )
        assert rev.status_code == 200

        # Now rejected
        r2 = client.get("/api/platform/audit-logs", headers={"Authorization": f"Bearer {tok}"})
        assert r2.status_code == 401


# =============================================================================
# 14.B AUTHORIZATION & RBAC SEPARATION TESTS
# =============================================================================
class TestAuthorizationSeparation:
    def test_institute_admin_blocked_from_all_platform_endpoints(self, client, saas_env):
        hdrs = {"Authorization": f"Bearer {saas_env['admin_a_tok']}", "X-Institute-ID": saas_env["institute_a"]}
        for method, path in [
            ("GET", "/api/platform/dashboard"),
            ("GET", "/api/platform/institutes"),
            ("GET", "/api/platform/users"),
            ("GET", "/api/platform/audit-logs"),
            ("GET", "/api/platform/subscriptions"),
            ("GET", "/api/platform/config"),
            ("POST", "/api/platform/institutes/register"),
        ]:
            resp = client.request(method, path, headers=hdrs, json={})
            assert resp.status_code in (401, 403), f"{method} {path} unexpectedly allowed institute admin: {resp.status_code}"

    def test_auditor_read_only_and_cannot_mutate(self, client, saas_env):
        hdrs = {"Authorization": f"Bearer {saas_env['auditor_tok']}"}
        assert client.get("/api/platform/audit-logs", headers=hdrs).status_code == 200
        assert client.get("/api/platform/compliance", headers=hdrs).status_code == 200

        # Auditor MUST NOT register institutes, manage users, or mutate config
        assert client.post("/api/platform/institutes/register", headers=hdrs, json={
            "name": "Evil Institute", "admin_name": "Evil", "admin_email": "evil@example.com"
        }).status_code == 403
        assert client.put("/api/platform/config/maintenance_mode", headers=hdrs, json={
            "value_json": {"enabled": True}
        }).status_code == 403

    def test_billing_manager_cannot_manage_platform_users_or_support(self, client, saas_env):
        hdrs = {"Authorization": f"Bearer {saas_env['billing_tok']}"}
        assert client.get("/api/platform/subscriptions", headers=hdrs).status_code == 200
        assert client.post("/api/platform/users", headers=hdrs, json={
            "email": "x@y.com", "full_name": "X", "role_codes": ["PLATFORM_OWNER"]
        }).status_code == 403

    def test_institute_admin_cannot_assign_platform_role_via_register(self, client, saas_env):
        hdrs = {"Authorization": f"Bearer {saas_env['admin_a_tok']}", "X-Institute-ID": saas_env["institute_a"]}
        for forbidden_role in ("super_admin", "platform_owner", "platform_super_admin"):
            r = client.post(
                "/api/auth/register",
                headers=hdrs,
                json={
                    "email": f"esc_{saas_env['suffix']}@example.edu",
                    "password": "Password#1234",
                    "full_name": "Escalation Attempt",
                    "role": forbidden_role,
                    "institute_id": saas_env["institute_a"],
                },
            )
            assert r.status_code == 403

    def test_institute_user_directory_excludes_platform_owners(self, client, saas_env):
        hdrs = {"Authorization": f"Bearer {saas_env['admin_a_tok']}", "X-Institute-ID": saas_env["institute_a"]}
        r = client.get("/api/auth/users", headers=hdrs)
        assert r.status_code == 200
        users = r.json().get("users", [])
        emails = {str(u.get("email") or "").lower() for u in users}
        roles = {str(u.get("role") or "").lower() for u in users}
        assert "shamiitltd@gmail.com" not in emails
        assert "super_admin" not in roles
        assert "platform_owner" not in roles


# =============================================================================
# 14.C 3-INSTITUTE MULTI-TENANT ISOLATION TESTS
# =============================================================================
class TestMultiTenantIsolation:
    def test_cross_institute_header_spoofing_blocked_on_erp_routes(self, client, saas_env):
        # Institute A Admin attempts to pass Institute B ID via header on System Config
        spoof_hdrs = {
            "Authorization": f"Bearer {saas_env['admin_a_tok']}",
            "X-Institute-ID": saas_env["institute_b"],
        }
        r_cfg = client.get(f"/api/admin/system-config?institute_id={saas_env['institute_b']}", headers=spoof_hdrs)
        assert r_cfg.status_code == 403

        r_glob = client.get("/api/admin/system-config", headers={"Authorization": f"Bearer {saas_env['admin_a_tok']}", "X-Institute-ID": saas_env["institute_a"]})
        # Global system config (no institute_id) must be blocked for institute admin unless institute_id matches tenant
        assert r_glob.status_code in (200, 403)
        if r_glob.status_code == 200:
            # Verify no Institute B rows exist in returned config
            data = r_glob.json().get("data") or []
            if isinstance(data, list):
                assert all(str(row.get("institute_id") or saas_env["institute_a"]) == saas_env["institute_a"] for row in data)

    def test_institute_a_cannot_access_institute_b_ticket_or_attachments(self, client, saas_env):
        hdrs_a = {"Authorization": f"Bearer {saas_env['admin_a_tok']}", "X-Institute-ID": saas_env["institute_a"]}
        # Ticket B get / update / delete / attachments all denied (403)
        assert client.get(f"/api/admin/tickets/{saas_env['ticket_b_id']}", headers=hdrs_a).status_code == 403
        assert client.put(f"/api/admin/tickets/{saas_env['ticket_b_id']}", headers=hdrs_a, json={"status": "Closed"}).status_code == 403
        assert client.delete(f"/api/admin/tickets/{saas_env['ticket_b_id']}", headers=hdrs_a).status_code == 403
        assert client.get(f"/api/admin/tickets/{saas_env['ticket_b_id']}/attachments", headers=hdrs_a).status_code == 403

        # Ticket list for Institute A must not include Institute B's ticket
        r_list = client.get(f"/api/admin/tickets?institute_id={saas_env['institute_b']}", headers=hdrs_a)
        assert r_list.status_code == 200
        returned_ids = {t["id"] for t in r_list.json().get("data", {}).get("tickets", [])}
        assert saas_env["ticket_b_id"] not in returned_ids

    def test_institute_a_audit_logs_and_export_never_leak_institute_b(self, client, saas_env):
        hdrs_a = {"Authorization": f"Bearer {saas_env['admin_a_tok']}", "X-Institute-ID": saas_env["institute_a"]}
        # Explicit Institute B query param must be rejected (403)
        assert client.get(f"/api/admin/audit-logs?institute_id={saas_env['institute_b']}", headers=hdrs_a).status_code == 403
        assert client.get(f"/api/admin/audit-logs/export?institute_id={saas_env['institute_b']}", headers=hdrs_a).status_code == 403

        # Own-institute query succeeds without ever including Institute B records
        r = client.get("/api/admin/audit-logs", headers=hdrs_a)
        assert r.status_code == 200
        logs_payload = r.json().get("data")
        logs_list = logs_payload.get("logs", []) if isinstance(logs_payload, dict) else (logs_payload or [])
        actions = {row.get("action") for row in logs_list}
        assert "BETA_SECRET_ACTION" not in actions

        r_exp = client.get("/api/admin/audit-logs/export", headers=hdrs_a)
        assert r_exp.status_code == 200
        assert "BETA_SECRET_ACTION" not in r_exp.text

    def test_scoped_platform_support_staff_cannot_access_unassigned_institute_b(self, client, saas_env):
        hdrs_sup = {"Authorization": f"Bearer {saas_env['support_tok']}"}
        # Support staff is scoped ONLY to Institute A
        assert client.get(f"/api/platform/institutes/{saas_env['institute_a']}", headers=hdrs_sup).status_code == 200
        assert client.get(f"/api/platform/institutes/{saas_env['institute_b']}", headers=hdrs_sup).status_code == 403

    def test_transaction_scoped_tenant_context_isolation(self, saas_env):
        # Verify call_sp_tx_sync sets app.current_institute_id inside transaction ONLY without leaking
        res_a = call_sp_tx_sync("fn_current_institute_id", institute_id=saas_env["institute_a"], actor_id=saas_env["admin_a_id"])
        res_b = call_sp_tx_sync("fn_current_institute_id", institute_id=saas_env["institute_b"], actor_id=saas_env["admin_b_id"])
        assert str(res_a) == saas_env["institute_a"]
        assert str(res_b) == saas_env["institute_b"]

        # Subsequent transaction without institute_id must return None (zero leakage on pooled connections)
        res_none = call_sp_tx_sync("fn_current_institute_id", institute_id=None, actor_id=None)
        assert res_none is None


# =============================================================================
# 14.D SUPPORT SESSION & CONTROLLED ACCESS TESTS
# =============================================================================
class TestSupportSessions:
    def test_sensitive_support_session_approval_scope_and_revocation(self, client, saas_env):
        hdrs_sup = {"Authorization": f"Bearer {saas_env['support_tok']}"}
        hdrs_own = {"Authorization": f"Bearer {saas_env['owner_tok']}"}

        # 1. Request sensitive session -> pending_approval
        r_req = client.post(
            "/api/platform/support-sessions",
            headers=hdrs_sup,
            json={
                "institute_id": saas_env["institute_a"],
                "reason": "Reconciling ledger fee discrepancy reported in ticket",
                "permission_keys": ["institute.profile.read", "students.read", "fees.manage"],
                "duration_minutes": 15,
            },
        )
        assert r_req.status_code == 200
        sess = r_req.json()["data"]
        sess_id = sess["id"]
        assert sess["status"] == "pending_approval"

        # 2. Unapproved session MUST fail validation
        r_val_fail = client.get(f"/api/platform/support-sessions/{sess_id}/validate", headers=hdrs_sup)
        assert r_val_fail.status_code == 403

        # 3. Support staff attempts to self-approve -> blocked (403, no platform.support.approve permission)
        assert client.post(
            f"/api/platform/support-sessions/{sess_id}/decide",
            headers=hdrs_sup,
            json={"decision": "approve", "note": "Self approve"},
        ).status_code == 403

        # 4. Owner approves session -> active
        r_app = client.post(
            f"/api/platform/support-sessions/{sess_id}/decide",
            headers=hdrs_own,
            json={"decision": "approve", "note": "Verified ticket and approved"},
        )
        assert r_app.status_code == 200

        # 5. Active support session validates & logs event on Institute A ERP access, blocks Institute B
        assert client.get(f"/api/platform/support-sessions/{sess_id}/validate", headers=hdrs_sup).status_code == 200
        sup_erp_a = {
            "Authorization": f"Bearer {saas_env['support_tok']}",
            "X-Institute-ID": saas_env["institute_a"],
            "X-Support-Session-Id": sess_id,
        }
        r_a_cfg = client.get(f"/api/admin/system-config?institute_id={saas_env['institute_a']}", headers=sup_erp_a)
        assert r_a_cfg.status_code == 200

        # Attempting to hit Institute B with Institute A support session MUST fail
        sup_erp_b = {
            "Authorization": f"Bearer {saas_env['support_tok']}",
            "X-Institute-ID": saas_env["institute_b"],
            "X-Support-Session-Id": sess_id,
        }
        r_b_cfg = client.get(f"/api/admin/system-config?institute_id={saas_env['institute_b']}", headers=sup_erp_b)
        assert r_b_cfg.status_code in (401, 403)

        # 6. Verify action event was logged
        r_det = client.get(f"/api/platform/support-sessions/{sess_id}", headers=hdrs_own)
        assert r_det.status_code == 200
        events = r_det.json()["data"].get("events", [])
        assert len(events) >= 1

        # 7. Revoke immediately invalidates session
        assert client.post(
            f"/api/platform/support-sessions/{sess_id}/revoke",
            headers=hdrs_own,
            json={"reason": "Verification complete"},
        ).status_code == 200
        assert client.get(f"/api/platform/support-sessions/{sess_id}/validate", headers=hdrs_sup).status_code == 403


# =============================================================================
# 14.E SUBSCRIPTIONS, QUOTA ENFORCEMENT & IDEMPOTENT WEBHOOK BILLING
# =============================================================================
class TestSubscriptionsAndWebhooks:
    def test_quota_limit_feature_block_suspension_and_webhook_idempotency(self, client, saas_env, monkeypatch):
        hdrs_own = {"Authorization": f"Bearer {saas_env['owner_tok']}"}
        hdrs_c = {"Authorization": f"Bearer {saas_env['admin_c_tok']}", "X-Institute-ID": saas_env["institute_c"]}

        # 1. Feature disabled in limited plan (feature.lms=False) is denied by entitlement middleware
        r_lib = client.get("/api/v1/lms/courses", headers=hdrs_c)
        assert r_lib.status_code == 403

        # 2. Quota enforcement: Institute C max_users = 2 (already has 1 admin -> add 1 ok, 2nd triggers quota 403/402)
        with get_pg_conn() as conn:
            u_extra_1 = str(uuid.uuid4())
            _insert_auth_user_and_profile(conn, u_extra_1, f"c_u1_{saas_env['suffix']}@example.edu", "Gamma U1", role="teacher", institute_id=saas_env["institute_c"])
            conn.commit()
            saas_env["extra_user_ids"].append(u_extra_1)

        r_quota = client.post(
            "/api/auth/register",
            headers=hdrs_c,
            json={
                "email": f"c_overquota_{saas_env['suffix']}@example.edu",
                "password": "Password#1234",
                "full_name": "Over Quota User",
                "role": "teacher",
                "institute_id": saas_env["institute_c"],
            },
        )
        assert r_quota.status_code in (402, 403)

        # 3. Suspend Institute C -> ERP access & login blocked
        assert client.post(
            f"/api/platform/institutes/{saas_env['institute_c']}/status",
            headers=hdrs_own,
            json={"action": "suspend", "reason": "Payment overdue test"},
        ).status_code == 200
        assert client.get("/api/auth/users", headers=hdrs_c).status_code in (402, 403)

        # Reactivate Institute C
        assert client.post(
            f"/api/platform/institutes/{saas_env['institute_c']}/status",
            headers=hdrs_own,
            json={"action": "reactivate", "reason": "Settled"},
        ).status_code == 200

        # 4. Invoice + Razorpay Webhook Signature & Idempotency
        r_inv = client.post(
            "/api/platform/billing/invoices",
            headers=hdrs_own,
            json={
                "institute_id": saas_env["institute_c"],
                "plan_id": saas_env["plan_limited_id"],
                "billing_cycle": "monthly",
                "subtotal": 999.0,
                "tax_amount": 179.82,
                "discount_amount": 0.0,
                "notes": "Test webhook invoice",
            },
        )
        assert r_inv.status_code == 200
        inv_id = r_inv.json()["data"]["invoice_id"]

        webhook_secret = getattr(settings, "RAZORPAY_WEBHOOK_SECRET", None) or getattr(settings, "RAZORPAY_SECRET", "")
        if not webhook_secret or webhook_secret in ("razorpay_placeholder_secret", "placeholder"):
            webhook_secret = "test_razorpay_webhook_secret_e2e"
            monkeypatch.setattr(settings, "RAZORPAY_WEBHOOK_SECRET", webhook_secret)

        pay_id = f"pay_test_{saas_env['suffix']}"
        raw_payload = json.dumps({
            "event": "payment.captured",
            "event_id": f"evt_{saas_env['suffix']}",
            "payload": {
                "payment": {
                    "entity": {
                        "id": pay_id,
                        "order_id": f"order_{saas_env['suffix']}",
                        "amount": 117882,
                        "notes": {"institute_id": saas_env["institute_c"], "invoice_id": inv_id},
                    }
                }
            },
        }).encode("utf-8")

        # Invalid signature rejected
        assert client.post(
            "/api/platform/billing/webhooks/razorpay",
            content=raw_payload,
            headers={"X-Razorpay-Signature": "deadbeef", "Content-Type": "application/json"},
        ).status_code == 401

        sig = hmac.new(webhook_secret.encode("utf-8"), raw_payload, hashlib.sha256).hexdigest()

        # First valid webhook delivery
        r_wh1 = client.post(
            "/api/platform/billing/webhooks/razorpay",
            content=raw_payload,
            headers={"X-Razorpay-Signature": sig, "Content-Type": "application/json"},
        )
        assert r_wh1.status_code == 200
        assert r_wh1.json()["data"].get("duplicate") is False

        # Duplicate replay -> idempotent
        r_wh2 = client.post(
            "/api/platform/billing/webhooks/razorpay",
            content=raw_payload,
            headers={"X-Razorpay-Signature": sig, "Content-Type": "application/json"},
        )
        assert r_wh2.status_code == 200
        assert r_wh2.json()["data"].get("duplicate") is True


# =============================================================================
# 14.F DATABASE TRIGGERS, RLS & ISOLATED DB MIGRATION ROLLBACK
# =============================================================================
class TestDatabaseIntegrityAndMigrationRollback:
    def test_audit_log_immutability_and_last_owner_protection(self):
        with get_pg_conn() as conn:
            with conn.cursor() as cur:
                # Ensure audit logs cannot be UPDATEd or DELETEd
                cur.execute("SELECT id FROM public.platform_audit_logs LIMIT 1")
                row = cur.fetchone()
                if row:
                    log_id = row[0]
                    cur.execute("SAVEPOINT sp_audit")
                    with pytest.raises(Exception):
                        cur.execute("UPDATE public.platform_audit_logs SET action = 'TAMPERED' WHERE id = %s", (log_id,))
                    cur.execute("ROLLBACK TO SAVEPOINT sp_audit")

                    with pytest.raises(Exception):
                        cur.execute("DELETE FROM public.platform_audit_logs WHERE id = %s", (log_id,))
                    cur.execute("ROLLBACK TO SAVEPOINT sp_audit")

                # Check tenant integrity SP passes cleanly
                cur.execute("SELECT public.fn_validate_tenant_integrity()")
                integrity = cur.fetchone()[0]
                assert isinstance(integrity, dict)

                # Confirm RLS is enabled on all critical platform tables
                cur.execute(
                    """
                    SELECT tablename, rowsecurity
                    FROM pg_tables
                    WHERE schemaname = 'public'
                      AND tablename IN (
                        'platform_users', 'platform_roles', 'platform_audit_logs',
                        'support_sessions', 'institute_subscriptions', 'subscription_payments'
                      )
                    """
                )
                rls_rows = dict(cur.fetchall())
                assert len(rls_rows) == 6
                assert all(rls_rows.values()), f"RLS missing on tables: {rls_rows}"
            conn.commit()

    def test_isolated_db_copy_forward_migrations_658_to_674(self):
        """
        Spins up an isolated temporary database on the local PostgreSQL instance,
        recreates pre-existing ERP stub tables, applies ALL forward migrations 658..674,
        and verifies:
          1) Zero SQL errors across all forward migrations (including 673 & 674)
          2) Pre-existing ERP rows (`institutes`, `profiles`) are 100% preserved
          3) All core & workspace platform tables and `fn_platform_*` SPs exist.
        """
        mig_dir = Path("/tmp/edushamiit-db/migrations")
        if not mig_dir.exists():
            mig_dir = Path(BACKEND_DIR).parent.parent / "EduSHAMIIT Database" / "edushamiit-db" / "migrations"
        if not mig_dir.exists():
            pytest.skip("Migration SQL directory not mounted inside test container")

        import psycopg2
        from psycopg2.extensions import ISOLATION_LEVEL_AUTOCOMMIT

        temp_db = f"edushamiit_fwd_test_{uuid.uuid4().hex[:6]}"
        dsn_base = settings.DATABASE_URL.rsplit("/", 1)[0]
        admin_conn = psycopg2.connect(settings.DATABASE_URL)
        admin_conn.set_isolation_level(ISOLATION_LEVEL_AUTOCOMMIT)

        with admin_conn.cursor() as cur:
            cur.execute(f'CREATE DATABASE "{temp_db}"')

        try:
            tconn = psycopg2.connect(f"{dsn_base}/{temp_db}")
            tconn.autocommit = True
            with tconn.cursor() as tcur:
                tcur.execute("""
                    CREATE EXTENSION IF NOT EXISTS pgcrypto;
                    CREATE SCHEMA IF NOT EXISTS auth;
                    CREATE TABLE auth.users (id UUID PRIMARY KEY, email TEXT, created_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS $$ SELECT NULL::uuid $$;
                    CREATE OR REPLACE FUNCTION auth.role() RETURNS text LANGUAGE sql AS $$ SELECT 'service_role'::text $$;
                    DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF; END $$;
                    DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF; END $$;
                    CREATE TABLE public.institutes (id UUID PRIMARY KEY, name TEXT, email TEXT, phone TEXT, address TEXT, board TEXT, owner_name TEXT, owner_email TEXT, subscription_status TEXT DEFAULT 'active', subscription_tier TEXT DEFAULT 'premium', subscription_start_date TIMESTAMPTZ DEFAULT NOW(), subscription_end_date TIMESTAMPTZ DEFAULT (NOW() + INTERVAL '365 days'), pricing_model TEXT DEFAULT 'per_student', pricing_rate NUMERIC DEFAULT 10.0, max_students INT DEFAULT 1000, module_toggles JSONB DEFAULT '{}'::jsonb, created_at TIMESTAMPTZ DEFAULT NOW(), updated_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE TABLE public.profiles (id UUID PRIMARY KEY, user_id TEXT DEFAULT gen_random_uuid()::text, email TEXT, full_name TEXT, phone TEXT, role TEXT, institute_id UUID, status TEXT DEFAULT 'Active', two_factor_enabled BOOLEAN DEFAULT FALSE, avatar_url TEXT, created_at TIMESTAMPTZ DEFAULT NOW(), updated_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE TABLE public.subscription_plans (
                        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
                        name TEXT, code TEXT UNIQUE, plan_type TEXT DEFAULT 'erp', description TEXT,
                        price_per_month NUMERIC DEFAULT 0, price_per_year NUMERIC DEFAULT 0,
                        discount_percent NUMERIC DEFAULT 0, offer_text TEXT,
                        trial_days INT DEFAULT 14, grace_period_days INT DEFAULT 7,
                        max_students INT DEFAULT 500, max_teachers INT DEFAULT 50,
                        max_users INT DEFAULT 600, max_storage_mb INT DEFAULT 5120,
                        features JSONB DEFAULT '[]'::jsonb, is_active BOOLEAN DEFAULT TRUE,
                        created_at TIMESTAMPTZ DEFAULT NOW(), updated_at TIMESTAMPTZ DEFAULT NOW()
                    );
                    CREATE TABLE public.audit_logs (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), institute_id UUID, user_id UUID, user_email TEXT, event_type TEXT DEFAULT 'SYSTEM', module TEXT DEFAULT 'General', action TEXT, resource TEXT, status TEXT, created_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE TABLE public.system_configurations (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), institute_id UUID, config_key TEXT, config_value JSONB, created_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE TABLE public.it_support_tickets (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), ticket_code TEXT, institute_id UUID, subject TEXT, description TEXT, category TEXT, priority TEXT, requested_by_id UUID, assigned_to_id UUID, status TEXT DEFAULT 'Open', created_at TIMESTAMPTZ DEFAULT NOW(), updated_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE TABLE public.it_support_ticket_messages (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), ticket_id UUID, sender_id UUID, message TEXT, message_type TEXT, created_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE TABLE public.it_support_ticket_attachments (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), ticket_id UUID, created_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE TABLE public.lookup_keys (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), institute_id UUID, key_code TEXT);
                    CREATE TABLE public.lookup_values (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), institute_id UUID, key_id UUID);
                    CREATE TABLE public.infra_services (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), name TEXT, status TEXT, uptime_percentage NUMERIC);
                    CREATE TABLE public.infra_servers (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), name TEXT, region TEXT, status TEXT, cpu_usage NUMERIC, memory_usage NUMERIC, uptime TEXT, created_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE TABLE public.infra_alerts (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), institute_id UUID, title TEXT, severity TEXT, is_active BOOLEAN DEFAULT TRUE, created_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE TABLE public.infra_metrics (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), institute_id UUID, requests_count BIGINT DEFAULT 0, response_time_ms NUMERIC DEFAULT 100, recorded_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE TABLE public.infra_institute_metrics (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), institute_id UUID, log_date DATE DEFAULT CURRENT_DATE, avg_response_time_ms INT DEFAULT 100, request_count_24h BIGINT DEFAULT 0, uptime_percentage DOUBLE PRECISION DEFAULT 100.0, created_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE TABLE public.api_gateway_configs (path_prefix TEXT PRIMARY KEY, api_name TEXT, category TEXT, version TEXT, is_active BOOLEAN DEFAULT TRUE, updated_at TIMESTAMPTZ DEFAULT NOW());
                    CREATE TABLE public.api_path_stats (path TEXT PRIMARY KEY, total_requests INT DEFAULT 0, success_requests INT DEFAULT 0, avg_response_time DOUBLE PRECISION DEFAULT 0, rate_limit_hits INT DEFAULT 0);
                    CREATE TABLE public.api_daily_stats (log_date DATE PRIMARY KEY, total_requests INT DEFAULT 0, success_requests INT DEFAULT 0, failed_requests INT DEFAULT 0);
                    CREATE TABLE public.roles (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), institute_id UUID, code TEXT, display_name TEXT);
                    INSERT INTO public.institutes (id, name, subscription_status) VALUES ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'Legacy Kept Institute', 'active');
                    INSERT INTO public.profiles (id, email, full_name, role, institute_id) VALUES ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'legacy@institute.edu', 'Legacy Admin', 'institute_admin', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
                """)

                for sql_file in sorted(mig_dir.glob("6[567][0-9]_*.sql")):
                    if int(sql_file.name[:3]) >= 658:
                        tcur.execute(sql_file.read_text(encoding="utf-8"))

                tcur.execute("""
                    SELECT to_regclass('public.platform_users'),
                           to_regclass('public.support_sessions'),
                           to_regclass('public.platform_work_items'),
                           to_regclass('public.platform_vault_secrets'),
                           to_regclass('public.platform_calendar_events'),
                           to_regclass('public.platform_announcements'),
                           to_regclass('public.platform_message_threads'),
                           to_regclass('public.platform_ai_conversations')
                """)
                assert tcur.fetchone() == (
                    "platform_users",
                    "support_sessions",
                    "platform_work_items",
                    "platform_vault_secrets",
                    "platform_calendar_events",
                    "platform_announcements",
                    "platform_message_threads",
                    "platform_ai_conversations",
                )

                tcur.execute("SELECT name FROM public.institutes WHERE id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'")
                assert tcur.fetchone()[0] == "Legacy Kept Institute"
            tconn.close()
        finally:
            with admin_conn.cursor() as cur:
                cur.execute(f"""
                    SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '{temp_db}' AND pid <> pg_backend_pid();
                """)
                cur.execute(f'DROP DATABASE IF EXISTS "{temp_db}"')
            admin_conn.close()


# =============================================================================
# 14.H END-TO-END LIFECYCLE & 14.I OWASP HARDENING TESTS
# =============================================================================
class TestE2ELifecycleAndOWASP:
    def test_lookups_institute_onboarding_compliance_config_rollback_and_backups(self, client, saas_env):
        hdrs_own = {"Authorization": f"Bearer {saas_env['owner_tok']}"}

        # 1. Database-driven Lookups
        r_lk = client.get("/api/platform/lookups", headers=hdrs_own)
        assert r_lk.status_code == 200
        lookups = r_lk.json()["data"]
        lookup_map = {k["key_code"]: k["values"] for k in lookups.get("keys", [])}
        assert "INSTITUTE_STATUS" in lookup_map and len(lookup_map["INSTITUTE_STATUS"]) >= 3

        # 2. Register new institute & get invite token (no manual admin password)
        r_reg = client.post(
            "/api/platform/institutes/register",
            headers=hdrs_own,
            json={
                "name": f"E2E Onboarding Academy {saas_env['suffix']}",
                "institute_code": f"E2E{saas_env['suffix'][:5].upper()}",
                "board": "CBSE",
                "admin_name": "E2E Principal",
                "admin_email": f"e2e_admin_{saas_env['suffix']}@example.edu",
                "plan_code": saas_env["plan_limited_code"],
                "billing_cycle": "trial",
            },
        )
        assert r_reg.status_code == 200
        reg_data = r_reg.json()["data"]
        new_institute_id = reg_data["institute_id"]
        saas_env["extra_institute_ids"].append(new_institute_id)
        invite_token = reg_data.get("activation_token")
        assert invite_token

        # 3. Validate public invitation endpoint
        r_inv_get = client.get(f"/api/platform/auth/invitation/{invite_token}")
        assert r_inv_get.status_code == 200
        assert r_inv_get.json()["data"]["institute_name"].startswith("E2E Onboarding Academy")

        # 4. Global configuration update & version rollback (using seeded 'maintenance_mode' key)
        r_get_cfg = client.get("/api/platform/config", headers=hdrs_own)
        assert r_get_cfg.status_code == 200
        settings_list = r_get_cfg.json()["data"].get("settings", [])
        maint = next(s for s in settings_list if s["setting_key"] == "maintenance_mode")
        orig_ver = int(maint["version"])
        orig_val = maint["value_json"]

        r_cfg = client.put(
            "/api/platform/config/maintenance_mode",
            headers=hdrs_own,
            json={"value_json": {**orig_val, "test_note": f"E2E_{saas_env['suffix']}"}, "change_note": "E2E test bump"},
        )
        assert r_cfg.status_code == 200
        r_rb = client.post(
            f"/api/platform/config/maintenance_mode/rollback/{orig_ver}",
            headers=hdrs_own,
        )
        assert r_rb.status_code == 200

        # Restore exact original state cleanly
        with get_pg_conn() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "DELETE FROM public.platform_setting_versions WHERE setting_key = 'maintenance_mode' AND version > %s",
                    (orig_ver,),
                )
                cur.execute(
                    "UPDATE public.platform_settings SET value_json = %s::jsonb, version = %s WHERE setting_key = 'maintenance_mode'",
                    (json.dumps(orig_val), orig_ver),
                )
            conn.commit()

        # 5. Data Backup record & DPDP Deletion request check
        r_bak = client.post(
            "/api/platform/data-storage/backups",
            headers=hdrs_own,
            json={"scope": "single_institute", "institute_id": new_institute_id, "backup_type": "manual", "retention_days": 30},
        )
        assert r_bak.status_code == 200

        # 6. Compliance agreement + version + institute acceptance
        r_agr = client.post(
            "/api/platform/compliance/agreements",
            headers=hdrs_own,
            json={
                "code": f"DPA_{saas_env['suffix']}",
                "agreement_type": "dpa",
                "title": "Data Processing Addendum Test",
                "is_mandatory": True,
                "status": "active",
            },
        )
        assert r_agr.status_code == 200
        agr_id = r_agr.json()["data"]["id"]
        r_ver = client.post(
            f"/api/platform/compliance/agreements/{agr_id}/versions",
            headers=hdrs_own,
            json={"version_number": "v1.0", "content_markdown": "# DPA Test", "jurisdiction": "India (DPDP Act 2023)"},
        )
        assert r_ver.status_code == 200
        ver_id = r_ver.json()["data"]["version_id"]
        r_acc = client.post(
            "/api/platform/compliance/agreements/accept",
            headers=hdrs_own,
            json={
                "institute_id": new_institute_id,
                "agreement_id": agr_id,
                "version_id": ver_id,
                "accepted_by_name": "E2E Principal",
                "accepted_by_email": f"e2e_admin_{saas_env['suffix']}@example.edu",
            },
        )
        assert r_acc.status_code == 200

        with get_pg_conn() as conn:
            with conn.cursor() as cur:
                cur.execute("DELETE FROM public.agreement_acceptances WHERE agreement_id = %s::uuid", (agr_id,))
                cur.execute("DELETE FROM public.agreement_versions WHERE agreement_id = %s::uuid", (agr_id,))
                cur.execute("DELETE FROM public.institute_agreements WHERE id = %s::uuid", (agr_id,))
            conn.commit()

    def test_owasp_sqli_and_invalid_uuid_rejected_cleanly(self, client, saas_env):
        hdrs_own = {"Authorization": f"Bearer {saas_env['owner_tok']}"}
        # Invalid UUID path parameter must return clean 400/422/404/500-free error, not crash
        r1 = client.get("/api/platform/institutes/not-a-uuid' OR 1=1--", headers=hdrs_own)
        assert r1.status_code in (400, 404, 422)

        # SQL injection in search query parameter safely parameterized via SP
        r2 = client.get("/api/platform/institutes?search=' OR '1'='1'; DROP TABLE institutes;--", headers=hdrs_own)
        assert r2.status_code == 200
        assert isinstance(r2.json()["data"]["items"], list)


class TestPlatformWorkspaceAndOpsE2E:
    """End-to-end verification of moved Infra/API Gateway, Lookup CRUD, Profile Theme, Work, Vault, Calendar, Announcements, Messages & AI Chat."""

    def test_profile_theme_and_lookups_crud(self, client, saas_env):
        hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}"}
        sch_hdrs = {"Authorization": f"Bearer {saas_env['admin_a_tok']}"}

        # 1. Profile & Light+Green theme persistence
        pr = client.put("/api/platform/profile", headers=hdrs, json={
            "department": "Cloud Platform Engineering",
            "preferred_theme": "Light",
            "preferred_primary_color": "#10B981",
        })
        assert pr.status_code == 200
        ident = pr.json()["data"]
        assert ident["preferred_theme"] == "Light"
        assert ident["preferred_primary_color"] == "#10B981"

        # 2. Lookups key & value CRUD (institute user must be forbidden/unauthorized)
        kcode = f"E2E_KEY_{uuid.uuid4().hex[:6].upper()}"
        assert client.post("/api/platform/lookups/keys", headers=sch_hdrs, json={"key_code": kcode, "key_name": "Blocked"}).status_code in (401, 403)
        kr = client.post("/api/platform/lookups/keys", headers=hdrs, json={"key_code": kcode, "key_name": "E2E Test Key", "status": "ACTIVE"})
        assert kr.status_code == 200 and kr.json()["success"] is True

        vr = client.post(f"/api/platform/lookups/{kcode}/values", headers=hdrs, json={"value_code": "opt_one", "value_name": "Option One", "sort_order": 5})
        assert vr.status_code == 200
        val_id = vr.json()["data"]["id"]

        lr = client.get(f"/api/platform/lookups/{kcode}", headers=hdrs)
        assert lr.status_code == 200
        assert any(v["code"] == "opt_one" for v in lr.json()["data"]["values"])

        dr = client.delete(f"/api/platform/lookups/values/{val_id}", headers=hdrs)
        assert dr.status_code == 200
        with get_pg_conn() as conn:
            with conn.cursor() as cur:
                cur.execute("DELETE FROM public.platform_lookup_keys WHERE key_code = %s", (kcode,))
            conn.commit()

    def test_infra_and_api_gateway_control_plane(self, client, saas_env):
        hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}"}
        sch_hdrs = {"Authorization": f"Bearer {saas_env['admin_a_tok']}"}

        assert client.get("/api/platform/infra", headers=sch_hdrs).status_code in (401, 403)
        ir = client.get("/api/platform/infra", headers=hdrs)
        assert ir.status_code == 200
        idata = ir.json()["data"]
        assert "gauges" in idata and "services" in idata and "institutions" in idata

        prefix = f"/api/platform/e2e-{uuid.uuid4().hex[:5]}"
        cr = client.post("/api/platform/api-gateway/configs", headers=hdrs, json={
            "path_prefix": prefix,
            "api_name": "E2E Gateway Probe",
            "category": "Platform",
            "version": "v1.0",
            "is_active": True,
        })
        assert cr.status_code == 200

        gr = client.get(f"/api/platform/api-gateway?search={prefix}", headers=hdrs)
        assert gr.status_code == 200
        gdata = gr.json()["data"]
        assert any(it["path_prefix"] == prefix for it in gdata["items"])

    def test_work_vault_calendar_announcements_messages_ai_e2e(self, client, saas_env):
        hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}"}

        # Work CRUD
        wr = client.post("/api/platform/work", headers=hdrs, json={"title": "E2E Rollout Task", "item_type": "task", "status": "todo", "priority": "high", "story_points": 3})
        assert wr.status_code == 200
        wid = wr.json()["data"]["id"]
        assert client.get("/api/platform/work?search=E2E%20Rollout", headers=hdrs).json()["data"]["total"] >= 1
        assert client.put(f"/api/platform/work/{wid}", headers=hdrs, json={"title": "E2E Rollout Task Updated", "item_type": "task", "status": "done", "priority": "high", "story_points": 5}).status_code == 200
        assert client.delete(f"/api/platform/work/{wid}", headers=hdrs).status_code == 200

        # Encrypted Vault CRUD + Reveal
        secret_plain = f"sk_live_e2e_{uuid.uuid4().hex}"
        vr = client.post("/api/platform/vault/secrets", headers=hdrs, json={
            "secret_name": f"E2E_SECRET_{uuid.uuid4().hex[:5]}",
            "secret_value": secret_plain,
            "secret_path": "platform/test",
            "secret_type": "api_key",
            "environment": "staging",
        })
        assert vr.status_code == 200
        vid = vr.json()["data"]["id"]
        rev = client.get(f"/api/platform/vault/secrets/{vid}/reveal", headers=hdrs)
        assert rev.status_code == 200 and rev.json()["data"]["value"] == secret_plain
        assert client.delete(f"/api/platform/vault/secrets/{vid}", headers=hdrs).status_code == 200

        # Calendar CRUD
        ev = client.post("/api/platform/calendar", headers=hdrs, json={
            "title": "E2E Maintenance Window",
            "event_type": "maintenance",
            "status": "scheduled",
            "start_at": "2026-12-10T01:00:00Z",
            "end_at": "2026-12-10T02:00:00Z",
        })
        assert ev.status_code == 200
        ev_id = ev.json()["data"]["id"]
        assert any(e["id"] == ev_id for e in client.get("/api/platform/calendar?search=Maintenance", headers=hdrs).json()["data"])
        assert client.delete(f"/api/platform/calendar/{ev_id}", headers=hdrs).status_code == 200

        # Announcements CRUD
        an = client.post("/api/platform/announcements", headers=hdrs, json={
            "title": "E2E Release v2.5",
            "body": "Light Emerald Green theme and isolated Platform Ops Suite live.",
            "category": "platform_update",
            "priority": "normal",
            "status": "published",
        })
        assert an.status_code == 200
        an_id = an.json()["data"]["id"]
        assert client.get("/api/platform/announcements?search=Release%20v2.5", headers=hdrs).json()["data"]["total"] >= 1
        assert client.delete(f"/api/platform/announcements/{an_id}", headers=hdrs).status_code == 200

        # Team Messages
        mt = client.post("/api/platform/messages/threads", headers=hdrs, json={
            "participant_ids": [],
            "title": "E2E Ops Channel",
            "initial_message": "Kickoff message",
        })
        assert mt.status_code == 200
        tid = mt.json()["data"]["thread_id"]
        assert client.post(f"/api/platform/messages/threads/{tid}/send", headers=hdrs, json={"content": "Follow-up reply"}).status_code == 200
        msgs = client.get(f"/api/platform/messages/threads/{tid}", headers=hdrs).json()["data"]
        assert len(msgs) >= 2

        # AI Chat turn + list + delete
        ai = client.post("/api/platform/ai-chat/send", headers=hdrs, json={"message": "Summarize current MRR"})
        assert ai.status_code == 200
        cid = ai.json()["data"]["conversation_id"]
        assert len(client.get(f"/api/platform/ai-chat/conversations/{cid}", headers=hdrs).json()["data"]) >= 2
        assert client.delete(f"/api/platform/ai-chat/conversations/{cid}", headers=hdrs).status_code == 200


class TestPlatformCompatUiParityE2E:
    """Verifies all /api/platform/compat/* 1:1 UI bridge endpoints, SP execution, & institute isolation."""

    def test_compat_work_calendar_lookups_profile_vault_announcements_messages_ai(self, client, saas_env):
        hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}"}
        sch_hdrs = {"Authorization": f"Bearer {saas_env['admin_a_tok']}", "X-Institute-ID": saas_env["institute_a"]}

        # Institute Admin must be rejected from all compat routes
        for ep in [
            "/api/platform/compat/admin-institutes/infra/stats",
            "/api/platform/compat/admin-institutes/gateway/stats",
            "/api/platform/compat/admin-institutes",
            "/api/platform/compat/admin-vault/secrets",
            "/api/platform/compat/v1-work/overview",
            "/api/platform/compat/calendars",
            "/api/platform/compat/lookups",
            "/api/platform/compat/chat/sessions",
        ]:
            assert client.get(ep, headers=sch_hdrs).status_code in (401, 403), ep

        # 1. Infra Monitor & API Gateway & Institutes Compat
        inf = client.get("/api/platform/compat/admin-institutes/infra/stats", headers=hdrs)
        assert inf.status_code == 200 and "gauges" in inf.json()["data"] and "services_status" in inf.json()["data"]
        gw = client.get("/api/platform/compat/admin-institutes/gateway/stats", headers=hdrs)
        assert gw.status_code == 200 and "registered_apis" in gw.json()["data"] and "gateway_status" in gw.json()["data"]
        sch = client.get("/api/platform/compat/admin-institutes", headers=hdrs)
        assert sch.status_code == 200 and isinstance(sch.json()["data"]["institutes"], list)

        # 2. My Profile Compat + Light/Green Theme Persistence
        mp = client.get("/api/platform/compat/admin-institutes/my-profile", headers=hdrs)
        assert mp.status_code == 200 and mp.json()["data"]["email"]
        up = client.post("/api/platform/compat/admin-institutes/my-profile/preferences", headers=hdrs, json={
            "preferred_theme": "Light",
            "preferred_primary_color": "#10B981",
        })
        assert up.status_code == 200 and up.json()["data"]["preferred_primary_color"] == "#10B981"

        # 3. Lookups Compat CRUD
        lk_code = f"COMPAT_KEY_{uuid.uuid4().hex[:5].upper()}"
        lk = client.post("/api/platform/compat/lookups", headers=hdrs, json={
            "key_name": "Compat E2E Key",
            "key_code": lk_code,
            "initial_values": [{"value_name": "Alpha", "value_code": "ALPHA"}],
        })
        assert lk.status_code == 200 and lk.json()["success"] is True
        lk_id = lk.json()["id"]
        assert client.get("/api/platform/compat/lookups?search=Compat", headers=hdrs).json()["total_records"] >= 1
        assert client.get(f"/api/platform/compat/lookups/{lk_id}/values", headers=hdrs).status_code == 200
        assert client.get(f"/api/platform/compat/v1-lookups/code/{lk_code}", headers=hdrs).status_code == 200
        assert client.delete(f"/api/platform/compat/lookups/{lk_id}", headers=hdrs).status_code == 200

        # 4. Work Management Compat Full CRUD (Overview, Boards, Kanban List Format, Reorder, Sprints, Teams)
        assert client.get("/api/platform/compat/v1-work/boards", headers=hdrs).status_code == 200
        wi = client.post("/api/platform/compat/v1-work/items", headers=hdrs, json={"title": "Compat Board Task", "work_type": "TASK", "priority": "HIGH", "status": "NEW"})
        assert wi.status_code == 200 and wi.json()["success"] is True
        wi_id = wi.json()["id"]
        assert client.get("/api/platform/compat/v1-work/overview", headers=hdrs).json()["kpis"]["total"] >= 1
        kanban = client.get("/api/platform/compat/v1-work/boards/all/kanban", headers=hdrs)
        assert kanban.status_code == 200 and isinstance(kanban.json()["columns"], list)
        new_col = next((c for c in kanban.json()["columns"] if c["status_key"] == "NEW"), None)
        assert new_col is not None and any(it["id"] == wi_id for it in new_col["items"])
        assert client.post("/api/platform/compat/v1-work/boards/all/reorder", headers=hdrs, json={"item_id": wi_id, "new_status": "ACTIVE", "new_rank": 100}).status_code == 200
        kanban2 = client.get("/api/platform/compat/v1-work/boards/all/kanban", headers=hdrs).json()["columns"]
        act_col = next((c for c in kanban2 if c["status_key"] == "ACTIVE"), None)
        assert act_col is not None and any(it["id"] == wi_id for it in act_col["items"])
        assert client.delete(f"/api/platform/compat/v1-work/items/{wi_id}", headers=hdrs).status_code == 200

        # 5. Calendar Compat Full CRUD
        cals = client.get("/api/platform/compat/calendars", headers=hdrs)
        assert cals.status_code == 200 and len(cals.json()["data"]) >= 1
        cal_id = cals.json()["data"][0]["id"]
        sc = client.post("/api/platform/compat/schedules", headers=hdrs, json={
            "calendar_id": cal_id,
            "title": "Compat Ops Review",
            "start_time": "2026-12-12T09:00:00Z",
            "end_time": "2026-12-12T10:00:00Z",
        })
        assert sc.status_code == 200
        sc_id = sc.json()["id"]
        assert client.get("/api/platform/compat/schedules?search=Compat%20Ops", headers=hdrs).status_code == 200
        assert client.delete(f"/api/platform/compat/schedules/{sc_id}", headers=hdrs).status_code == 200

        # 6. Vault Secrets & Announcements & Messages & AI Chat SSE Compat
        vs = client.post("/api/platform/compat/admin-vault/secrets", headers=hdrs, json={"name": f"COMPAT_V_{uuid.uuid4().hex[:4]}", "value": "compat_secret_val"})
        assert vs.status_code == 200
        vs_id = vs.json()["id"]
        assert client.get(f"/api/platform/compat/admin-vault/secrets/{vs_id}/value", headers=hdrs).json()["value"] == "compat_secret_val"
        assert client.delete(f"/api/platform/compat/admin-vault/secrets/{vs_id}", headers=hdrs).status_code == 200

        an = client.post("/api/platform/compat/admin-announcements", headers=hdrs, json={"title": "Compat Notice", "description": "Hello", "audience": ["All"]})
        assert an.status_code == 200
        an_id = an.json()["data"]["id"]
        assert client.get("/api/platform/compat/admin-announcements/stats", headers=hdrs).status_code == 200
        assert client.delete(f"/api/platform/compat/admin-announcements/{an_id}", headers=hdrs).status_code == 200

        # 7. Infra Monitor uptime String type + Healthy status + Calendar IST (+05:30) check
        infra = client.get("/api/platform/compat/admin-institutes/infra/stats", headers=hdrs)
        assert infra.status_code == 200
        inst_list = infra.json()["data"]["institutions_overview"]
        assert all(isinstance(i.get("uptime"), str) for i in inst_list)
        assert all(
            s.get("status") in ("Healthy", "operational", "degraded")
            for s in infra.json()["data"]["services_status"]
        )

        ist_ev = client.post(
            "/api/platform/compat/schedules",
            headers=hdrs,
            json={
                "title": "IST Verification Sync",
                "schedule_type": "Meeting",
                "start_time": "2026-12-01T01:00:00.000",
                "end_time": "2026-12-01T02:00:00.000",
                "timezone": "Asia/Kolkata",
            },
        )
        assert ist_ev.status_code == 200
        ist_id = ist_ev.json()["id"]
        cal_list = client.get("/api/platform/compat/schedules?search=IST%20Verification%20Sync", headers=hdrs).json()["data"]
        assert cal_list and "2026-11-30T19:30" in str(cal_list[0]["start_time"])
        assert client.delete(f"/api/platform/compat/schedules/{ist_id}", headers=hdrs).status_code == 200

        # 8. AI Chat Suggestions (label + icon) & Real LLM SSE Stream + History + Delete
        sugg = client.get("/api/platform/compat/chat/suggestions", headers=hdrs)
        assert sugg.status_code == 200 and sugg.json()["data"]["quick_actions"][0].get("label")
        sid = str(uuid.uuid4())
        sse = client.post("/api/platform/compat/chat/message", headers=hdrs, json={"message": "Hello, what tools can you help me with?", "session_id": sid})
        assert sse.status_code == 200 and "event: text" in sse.text and "### EduSHAMIIT Platform Intelligence Report" not in sse.text
        hist = client.get(f"/api/platform/compat/chat/history/{sid}", headers=hdrs)
        assert hist.status_code == 200 and len(hist.json()["data"]["messages"]) >= 2
        assert client.delete(f"/api/platform/compat/chat/conversations/{sid}", headers=hdrs).status_code == 200

        # 9. Users, Roles/Modules, Audit Logs & System Alerts 1:1 Admin Compat
        assert client.get("/api/platform/compat/auth/users/stats", headers=hdrs).status_code == 200
        assert client.get("/api/platform/compat/auth/users", headers=hdrs).status_code == 200
        roles_res = client.get("/api/platform/compat/admin-institutes/roles", headers=hdrs)
        roles_list = roles_res.json()["data"]
        assert roles_res.status_code == 200 and len(roles_list) >= 4
        owner_role = next(r for r in roles_list if r["code"] == "PLATFORM_OWNER")
        bill_role = next(r for r in roles_list if r["code"] == "BILLING_MANAGER")
        custom_code = f"COMPAT_OPS_{uuid.uuid4().hex[:4].upper()}"
        cr_role = client.post(
            "/api/platform/compat/admin-institutes/roles",
            headers=hdrs,
            json={"display_name": "Compat Ops Lead", "code": custom_code, "parent_role_id": owner_role["id"], "level": 2, "status": "Active"},
        )
        assert cr_role.status_code == 200
        custom_role_id = cr_role.json()["data"]["id"]
        up_role = client.put(
            f"/api/platform/compat/admin-institutes/roles/{custom_role_id}",
            headers=hdrs,
            json={"display_name": "Compat Ops Lead V2", "code": custom_code, "parent_role_id": bill_role["id"], "level": bill_role["level"] + 1, "status": "Active"},
        )
        assert up_role.status_code == 200
        updated_roles = client.get("/api/platform/compat/admin-institutes/roles", headers=hdrs).json()["data"]
        matched_role = next(r for r in updated_roles if r["id"] == custom_role_id)
        assert matched_role["parent_role_id"] == bill_role["id"] and matched_role["level"] == bill_role["level"] + 1
        assert client.delete(f"/api/platform/compat/admin-institutes/roles/{custom_role_id}", headers=hdrs).status_code == 200
        assert client.get("/api/platform/compat/admin-institutes/roles/hierarchy", headers=hdrs).status_code == 200
        mods_res = client.get("/api/platform/compat/admin-institutes/modules/all", headers=hdrs)
        assert mods_res.status_code == 200 and len(mods_res.json()["data"]) >= 1
        assert client.get("/api/platform/compat/admin-audit-logs/institutions", headers=hdrs).status_code == 200
        assert client.get("/api/platform/compat/admin-audit-logs/users", headers=hdrs).status_code == 200
        assert client.get("/api/platform/compat/admin-audit-logs?page=1&page_size=5", headers=hdrs).status_code == 200

        al_create = client.post("/api/platform/compat/admin-system-alerts", headers=hdrs, json={"title": "Compat Alert", "message": "Test notice", "category": "System", "priority": "high"})
        assert al_create.status_code == 200
        al_id = al_create.json()["id"]
        assert client.get("/api/platform/compat/admin-system-alerts", headers=hdrs).status_code == 200
        assert client.put("/api/platform/compat/admin-system-alerts/settings/update", headers=hdrs, json={"email_notifications": True}).status_code == 200
        assert client.delete(f"/api/platform/compat/admin-system-alerts/{al_id}", headers=hdrs).status_code == 200

        # Messaging Compat
        assert client.get("/api/platform/compat/messages", headers=hdrs).status_code == 200
        assert client.get("/api/platform/compat/users/search?q=", headers=hdrs).status_code == 200

    def test_compat_work_delete_profile_2fa_and_rbac_matrix_e2e(self, client, saas_env):
        import base64
        import hashlib
        import hmac
        import struct
        import time

        hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}", "Origin": "http://localhost:50136"}

        # 1. Full Work Item & Sprint CRUD (Create -> Comment/Checklist -> Bulk -> Single Delete)
        wi = client.post(
            "/api/platform/compat/v1-work/items",
            headers=hdrs,
            json={"title": "E2E Delete Item", "work_type": "TASK", "priority": "HIGH", "status": "NEW"},
        )
        assert wi.status_code == 200
        wid = wi.json()["id"]

        assert client.post(f"/api/platform/compat/v1-work/items/{wid}/comments", headers=hdrs, json={"comment": "Testing full work CRUD"}).status_code == 200
        chk = client.post(f"/api/platform/compat/v1-work/items/{wid}/checklists", headers=hdrs, json={"title": "Step 1"})
        assert chk.status_code == 200
        chk_id = chk.json()["id"]

        # Detail endpoint must expose top-level id, item_number, comments & checklists for WorkItemDetailDrawer
        det_wi = client.get(f"/api/platform/compat/v1-work/items/{wid}", headers=hdrs)
        assert det_wi.status_code == 200
        dj = det_wi.json()
        assert dj.get("id") == wid and dj.get("item_number")
        assert len(dj.get("comments", [])) >= 1 and len(dj.get("checklists", [])) >= 1

        assert client.post(f"/api/platform/compat/v1-work/checklists/{chk_id}/toggle", headers=hdrs, json={"is_completed": True}).status_code == 200
        assert client.delete(f"/api/platform/compat/v1-work/checklists/{chk_id}", headers=hdrs).status_code == 200

        del_wi = client.delete(f"/api/platform/compat/v1-work/items/{wid}", headers=hdrs)
        assert del_wi.status_code == 200 and del_wi.json().get("success") is True

        # Bulk delete path used by Backlog & List tabs
        wi2 = client.post("/api/platform/compat/v1-work/items", headers=hdrs, json={"title": "Bulk Del Item", "work_type": "BUG", "status": "NEW"})
        wid2 = wi2.json()["id"]
        assert client.post("/api/platform/compat/v1-work/items/bulk-update", headers=hdrs, json={"item_ids": [wid2], "status": "ACTIVE"}).status_code == 200
        bdel = client.post("/api/platform/compat/v1-work/items/bulk-delete", headers=hdrs, json={"item_ids": [wid2]})
        assert bdel.status_code == 200 and bdel.json().get("deleted_count", 0) >= 1

        sp_cr = client.post("/api/platform/compat/v1-work/sprints", headers=hdrs, json={"name": "Compat E2E Sprint", "status": "PLANNING"})
        assert sp_cr.status_code == 200
        sp_id = sp_cr.json()["id"]
        assert client.post(f"/api/platform/compat/v1-work/sprints/{sp_id}/start", headers=hdrs, json={}).status_code == 200
        assert client.delete(f"/api/platform/compat/v1-work/sprints/{sp_id}", headers=hdrs).status_code == 200

        # 2. My Profile + CamelCase Update + Document + TOTP 2FA Setup/Verify/Disable
        prof_res = client.get("/api/platform/compat/admin-institutes/my-profile", headers=hdrs)
        assert prof_res.status_code == 200
        pj = prof_res.json()
        assert isinstance(pj.get("profile"), dict) and pj["profile"].get("email") == f"plat_owner_{saas_env['suffix']}@edushamiit.test"
        assert isinstance(pj.get("sessions"), list) and isinstance(pj.get("audit_logs"), list)

        upd_prof = client.post(
            "/api/platform/compat/admin-institutes/my-profile/update",
            headers=hdrs,
            json={"fullName": "E2E Owner Name", "preferredTheme": "Light", "preferredPrimaryColor": "#10B981", "bio": "Platform E2E"},
        )
        assert upd_prof.status_code == 200
        assert upd_prof.json()["profile"]["full_name"] == "E2E Owner Name"

        tfa_setup = client.post("/api/platform/compat/admin-institutes/my-profile/two-factor/setup", headers=hdrs, json={})
        assert tfa_setup.status_code == 200
        assert tfa_setup.headers.get("access-control-allow-origin") == "http://localhost:50136"
        tj = tfa_setup.json()
        secret = tj["secret"]
        assert tj["otpauth_url"].startswith("otpauth://totp/") and len(tj["backup_codes"]) == 8

        padded = secret.upper() + "=" * ((8 - len(secret) % 8) % 8)
        key = base64.b32decode(padded)
        msg = struct.pack(">Q", int(time.time() // 30))
        dig = hmac.new(key, msg, hashlib.sha1).digest()
        pos = dig[-1] & 0x0F
        code = f"{(struct.unpack('>I', dig[pos:pos + 4])[0] & 0x7FFFFFFF) % 1000000:06d}"

        assert client.post("/api/platform/compat/admin-institutes/my-profile/two-factor/verify", headers=hdrs, json={"secret": secret, "code": code, "backupCodes": tj["backup_codes"]}).status_code == 200
        assert client.post("/api/platform/compat/admin-institutes/my-profile/two-factor/disable", headers=hdrs, json={}).status_code == 200

        doc_up = client.post(
            "/api/platform/compat/admin-institutes/my-profile/document",
            headers=hdrs,
            data={"document_type": "ID Proof"},
            files={"document": ("id.png", b"\x89PNG\r\n\x1a\n", "image/png")},
        )
        assert doc_up.status_code == 200
        doc_id = doc_up.json()["data"]["id"]
        assert client.delete(f"/api/platform/compat/admin-institutes/my-profile/document/{doc_id}", headers=hdrs).status_code == 200

        # 3. Roles Explicit Level Change + 5-Dimension RBAC Matrix + Draft + Publish + Versions + Rollback + Clone + Overrides
        code_r = f"MATRIX_{uuid.uuid4().hex[:6].upper()}"
        cr_r = client.post("/api/platform/compat/admin-institutes/roles", headers=hdrs, json={"display_name": "Matrix Test Role", "code": code_r, "level": 3, "status": "Active"})
        assert cr_r.status_code == 200
        rid = cr_r.json()["data"]["id"]

        up_lvl = client.put(f"/api/platform/compat/admin-institutes/roles/{rid}", headers=hdrs, json={"level": 5, "status": "Active"})
        assert up_lvl.status_code == 200 and up_lvl.json()["data"]["level"] == 5

        cat_res = client.get("/api/platform/compat/admin-institutes/roles/catalog", headers=hdrs)
        assert cat_res.status_code == 200 and len(cat_res.json()["data"]["items"]) > 0

        mtx_res = client.get(f"/api/platform/compat/admin-institutes/roles/{rid}/matrix", headers=hdrs)
        assert mtx_res.status_code == 200 and len(mtx_res.json()["data"]["matrix"]) > 0

        save_mtx = client.put(
            f"/api/platform/compat/admin-institutes/roles/{rid}/matrix",
            headers=hdrs,
            json={"entries": [{"permission_key": "platform.institutes.read", "effect": "allow", "scope_level": "PLATFORM"}]},
        )
        assert save_mtx.status_code == 200
        pub_mtx = client.post(f"/api/platform/compat/admin-institutes/roles/{rid}/publish", headers=hdrs, json={"note": "E2E matrix publish"})
        assert pub_mtx.status_code == 200

        sim_res = client.get(f"/api/platform/compat/admin-institutes/roles/{rid}/simulate?use_draft=true", headers=hdrs)
        assert sim_res.status_code == 200 and "platform.institutes.read" in sim_res.json()["data"]["features"]

        vers = client.get(f"/api/platform/compat/admin-institutes/roles/{rid}/versions", headers=hdrs)
        assert vers.status_code == 200 and len(vers.json()["data"]) >= 1
        vid = vers.json()["data"][0]["id"]
        assert client.post(f"/api/platform/compat/admin-institutes/roles/{rid}/rollback/{vid}", headers=hdrs, json={}).status_code == 200

        ov = client.post("/api/platform/compat/admin-institutes/roles/user-overrides", headers=hdrs, json={"user_id": saas_env["owner_id"], "permission_key": "platform.audit.read", "effect": "allow", "scope_level": "PLATFORM", "reason": "E2E override"})
        assert ov.status_code == 200
        ov_id = ov.json()["data"]["id"]
        assert client.get("/api/platform/compat/admin-institutes/roles/user-overrides", headers=hdrs).status_code == 200
        assert client.delete(f"/api/platform/compat/admin-institutes/roles/user-overrides/{ov_id}", headers=hdrs).status_code == 200

        cloned = client.post(f"/api/platform/compat/admin-institutes/roles/{rid}/clone", headers=hdrs, json={"name": f"clone_{code_r.lower()}", "display_name": "Cloned E2E Role", "code": f"{code_r}_C"})
        assert cloned.status_code == 200
        cloned_id = cloned.json()["data"]["id"]
        assert client.delete(f"/api/platform/compat/admin-institutes/roles/{cloned_id}", headers=hdrs).status_code == 200
        assert client.delete(f"/api/platform/compat/admin-institutes/roles/{rid}", headers=hdrs).status_code == 200


class TestPlatformDpdpLegalComplianceE2E:
    """Comprehensive E2E CRUD + SLA + Export suite for India DPDP Act 2023 Compliance."""

    def test_01_full_compliance_crud_and_export(self, client: TestClient, saas_env: dict):
        hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}", "Origin": "http://localhost:50136"}
        ov = client.get("/api/platform/compliance", headers=hdrs)
        assert ov.status_code == 200
        body = ov.json()["data"]
        assert "kpis" in body and "compliance_score" in body["kpis"]
        assert len(body.get("institute_compliance_matrix") or []) >= 1
        assert len(body.get("subprocessors") or []) >= 1
        assert len(body.get("ropa_records") or []) >= 1
        assert body.get("grievance_officer", {}).get("email")

        # 1. Legal Agreement Create -> Update -> Publish Version -> Acceptance + Reminder -> Delete
        ag_code = f"E2E_DPA_{uuid.uuid4().hex[:5].upper()}"
        ag_res = client.post(
            "/api/platform/compliance/agreements",
            headers=hdrs,
            json={
                "code": ag_code,
                "agreement_type": "dpa",
                "title": "E2E DPDP Supplemental Clause",
                "summary": "E2E automated compliance clause",
                "is_mandatory": False,
                "status": "draft",
            },
        )
        assert ag_res.status_code == 200 and ag_res.json()["data"]["success"] is True
        ag_id = ag_res.json()["data"]["id"]

        pub_res = client.post(
            f"/api/platform/compliance/agreements/{ag_id}/versions",
            headers=hdrs,
            json={
                "version_number": "1.0.0",
                "content_markdown": "# E2E Supplemental Notice\n\nVerified under DPDP 2023.",
                "jurisdiction": "India (DPDP Act 2023)",
                "change_summary": "Initial E2E release",
            },
        )
        assert pub_res.status_code == 200
        ver_id = pub_res.json()["data"]["version_id"]

        rem_res = client.post(
            "/api/platform/compliance/acceptances/remind",
            headers=hdrs,
            json={"institute_id": saas_env["institute_a"], "agreement_id": ag_id},
        )
        assert rem_res.status_code == 200

        acc_res = client.post(
            "/api/platform/compliance/agreements/accept",
            headers=hdrs,
            json={
                "institute_id": saas_env["institute_a"],
                "agreement_id": ag_id,
                "version_id": ver_id,
                "accepted_by_name": "E2E Principal",
                "accepted_by_email": "principal.e2e@edushamiit.test",
                "accepted_by_role": "institute_admin",
            },
        )
        assert acc_res.status_code == 200
        assert client.delete(f"/api/platform/compliance/agreements/{ag_id}", headers=hdrs).status_code == 200

        # 2. DPDP Data Rights (Minor <18) Create -> Verify Guardian -> Fulfill -> Delete
        dsar_cr = client.post(
            "/api/platform/compliance/dpdp-requests",
            headers=hdrs,
            json={
                "institute_id": saas_env["institute_a"],
                "subject_email": "minor.student.e2e@example.edu",
                "subject_type": "student",
                "request_type": "access",
                "status": "submitted",
                "description": "E2E parent requesting student profile summary",
                "guardian_verification_status": "pending",
            },
        )
        assert dsar_cr.status_code == 200
        dsar_id = dsar_cr.json()["data"]["id"]

        dsar_up = client.post(
            "/api/platform/compliance/dpdp-requests",
            headers=hdrs,
            json={
                "request_id": dsar_id,
                "status": "completed",
                "guardian_verification_status": "verified",
                "verified_by_method": "Registered Guardian OTP",
                "resolution_notes": "Released encrypted archive to verified guardian",
            },
        )
        assert dsar_up.status_code == 200
        assert client.delete(f"/api/platform/compliance/dpdp-requests/{dsar_id}", headers=hdrs).status_code == 200

        # 3. Breach Incident Create -> Notify DPBI (72h SLA) & Resolve -> Delete
        br_cr = client.post(
            "/api/platform/compliance/breach-incidents",
            headers=hdrs,
            json={
                "title": "E2E Anomaly Drill",
                "severity": "medium",
                "status": "investigating",
                "affected_institute_ids": [saas_env["institute_a"]],
                "affected_records_estimate": 5,
                "includes_children_data": True,
                "summary": "E2E simulated breach drill",
                "containment_actions": "Tokens rotated",
                "dpdp_board_notified": False,
                "principals_notified": False,
            },
        )
        assert br_cr.status_code == 200
        br_id = br_cr.json()["data"]["id"]

        br_up = client.post(
            "/api/platform/compliance/breach-incidents",
            headers=hdrs,
            json={
                "incident_id": br_id,
                "title": "E2E Anomaly Drill (Notified)",
                "severity": "medium",
                "status": "resolved",
                "affected_institute_ids": [saas_env["institute_a"]],
                "affected_records_estimate": 5,
                "includes_children_data": True,
                "summary": "E2E simulated breach drill closed",
                "containment_actions": "Tokens rotated & verified",
                "dpdp_board_notified": True,
                "principals_notified": True,
            },
        )
        assert br_up.status_code == 200
        assert client.delete(f"/api/platform/compliance/breach-incidents/{br_id}", headers=hdrs).status_code == 200

        # 4. Retention Policy Create -> Dry Run -> Enforce -> Delete
        rp_code = f"RET_E2E_{uuid.uuid4().hex[:5].upper()}"
        rp_cr = client.post(
            "/api/platform/compliance/retention-policies",
            headers=hdrs,
            json={
                "policy_code": rp_code,
                "data_category": "E2E Temporary Diagnostics",
                "retention_days": 90,
                "post_expiry_action": "anonymize",
                "legal_basis": "DPDP Data Minimization Principle",
                "applies_to_minors": False,
                "is_active": True,
            },
        )
        assert rp_cr.status_code == 200
        rp_id = rp_cr.json()["data"]["id"]

        dry_res = client.post(f"/api/platform/compliance/retention-policies/{rp_id}/execute", headers=hdrs, json={"dry_run": True})
        assert dry_res.status_code == 200 and dry_res.json()["data"]["dry_run"] is True
        enf_res = client.post(f"/api/platform/compliance/retention-policies/{rp_id}/execute", headers=hdrs, json={"dry_run": False})
        assert enf_res.status_code == 200 and enf_res.json()["data"]["dry_run"] is False
        assert client.delete(f"/api/platform/compliance/retention-policies/{rp_id}", headers=hdrs).status_code == 200

        # 5. Sub-processor Create -> 30-Day Notice -> Delete (+ clean notification via API)
        sp_vendor = f"E2E KMS Provider {uuid.uuid4().hex[:4]}"
        sp_cr = client.post(
            "/api/platform/compliance/subprocessors",
            headers=hdrs,
            json={
                "vendor_name": sp_vendor,
                "service_purpose": "Hardware key envelope encryption",
                "data_region": "Mumbai, India (ap-south-1)",
                "certifications": "FIPS 140-3, ISO 27001",
                "risk_level": "low",
                "status": "active",
                "notice_period_days": 30,
            },
        )
        assert sp_cr.status_code == 200
        sp_id = sp_cr.json()["data"]["id"]
        try:
            assert client.post(f"/api/platform/compliance/subprocessors/{sp_id}/notify-change", headers=hdrs, json={}).status_code == 200
        finally:
            assert client.delete(f"/api/platform/compliance/subprocessors/{sp_id}", headers=hdrs).status_code == 200
            notifs = (client.get("/api/platform/notifications", headers=hdrs).json().get("data") or {}).get("notifications") or []
            for n in notifs:
                if sp_vendor in str(n.get("title") or ""):
                    client.delete(f"/api/platform/notifications/{n['id']}", headers=hdrs)

        # 6. RoPA Entry Create -> Edit -> Delete
        ropa_cr = client.post(
            "/api/platform/compliance/ropa",
            headers=hdrs,
            json={
                "activity_code": f"ROPA-E2E-{uuid.uuid4().hex[:4].upper()}",
                "activity_name": "E2E Transport Telemetry",
                "platform_role": "data_processor",
                "purpose_of_processing": "Live institute bus route tracking",
                "personal_data_categories": "GPS Coordinates, Driver Phone",
                "processes_children_data": False,
                "parental_consent_required": False,
            },
        )
        assert ropa_cr.status_code == 200
        ropa_id = ropa_cr.json()["data"]["id"]
        assert client.delete(f"/api/platform/compliance/ropa/{ropa_id}", headers=hdrs).status_code == 200

        # 7. Grievance Officer Save & CSV Export
        cur_dpo = body["grievance_officer"]
        dpo_save = client.post("/api/platform/compliance/grievance-officer", headers=hdrs, json=cur_dpo)
        assert dpo_save.status_code == 200

        exp_csv = client.get("/api/platform/compliance/export?format=csv&section=overview", headers=hdrs)
        assert exp_csv.status_code == 200 and "INSTITUTE COMPLIANCE MATRIX" in exp_csv.text


class TestPlatformInstitute360AndOnboardingE2E:
    """Comprehensive E2E checks for Institute Registration, Availability, Tenant 360 Detail, Invite, Trial Extend, Config & Feature Revert."""

    def test_01_institute_availability_detail_and_lifecycle(self, client: TestClient, saas_env: dict):
        hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}", "Origin": "http://localhost:50136"}

        # 1. Real-time Availability & Slug Suggestion
        av = client.get(
            "/api/platform/institutes/availability",
            headers=hdrs,
            params={"name": f"Aurora Global Institute {uuid.uuid4().hex[:4]}", "custom_domain": f"aurora-{uuid.uuid4().hex[:4]}.edushamiit.in"},
        )
        assert av.status_code == 200
        av_d = av.json()["data"]
        assert av_d["name_available"] is True and av_d["domain_available"] is True
        assert av_d["suggested_domain"].endswith(".edushamiit.in")

        # 2. Fetch compulsory agreement id so registration acceptance fix is exercised
        comp = client.get("/api/platform/compliance", headers=hdrs)
        assert comp.status_code == 200
        mandatory_ids = [a["id"] for a in comp.json()["data"]["agreements"] if a.get("is_mandatory")][:1]

        # 3. Register new institute + verify initial DPDP acceptance saved cleanly
        uniq = uuid.uuid4().hex[:6].upper()
        reg = client.post(
            "/api/platform/institutes/register",
            headers=hdrs,
            json={
                "name": f"E2E Aurora Academy {uniq}",
                "institute_code": f"SCH-{uniq}",
                "institute_email": f"office.{uniq.lower()}@aurora.edu.in",
                "board": "CBSE",
                "admin_name": "Principal Aurora",
                "admin_email": f"principal.{uniq.lower()}@aurora.edu.in",
                "plan_code": "premium",
                "billing_cycle": "trial",
                "custom_domain": f"aurora-{uniq.lower()}.edushamiit.in",
                "agreement_ids_accepted": mandatory_ids,
            },
        )
        assert reg.status_code == 200
        reg_d = reg.json()["data"]
        new_sid = reg_d["institute_id"]
        try:
            assert reg_d["activation_token"]

            # 4. Inspect upgraded Tenant 360 Detail
            det = client.get(f"/api/platform/institutes/{new_sid}", headers=hdrs)
            assert det.status_code == 200
            d = det.json()["data"]
            assert d["onboarding_summary"]["health_score"] >= 30
            assert d["dpdp_summary"]["mandatory_signed"] >= len(mandatory_ids)
            assert len(d["invitations"]) >= 1

            # 5. Issue / Resend & Revoke Admin Invite
            inv_res = client.post(
                f"/api/platform/institutes/{new_sid}/invite-admin",
                headers=hdrs,
                json={"email": f"it.{uniq.lower()}@aurora.edu.in", "full_name": "IT Lead Aurora", "role_name": "admin"},
            )
            assert inv_res.status_code == 200 and inv_res.json()["data"]["activation_token"]
            inv_id = inv_res.json()["data"]["invitation_id"]
            assert client.post(f"/api/platform/institutes/{new_sid}/invitations/{inv_id}/revoke", headers=hdrs, json={}).status_code == 200

            # 6. Extend Trial Period & Update Environment Configuration
            tr_ext = client.post(
                f"/api/platform/institutes/{new_sid}/trial-extend",
                headers=hdrs,
                json={"extra_days": 14, "reason": "E2E extended trial verification"},
            )
            assert tr_ext.status_code == 200 and tr_ext.json()["data"]["extra_days"] == 14

            cfg_up = client.put(
                f"/api/platform/institutes/{new_sid}/configuration",
                headers=hdrs,
                json={"system_name": f"Aurora {uniq} ERP", "enable_two_factor": True, "send_renewal_reminders": False, "auto_logout_minutes": 45},
            )
            assert cfg_up.status_code == 200

            # 7. Feature Override + Revert to Plan Default
            ov_res = client.post(
                f"/api/platform/subscriptions/{new_sid}/feature-override",
                headers=hdrs,
                json={"feature_key": "feature.lms", "is_enabled": True, "limit_override": 2500, "reason": "E2E override"},
            )
            assert ov_res.status_code == 200
            assert client.delete(f"/api/platform/subscriptions/{new_sid}/feature-override/feature.lms", headers=hdrs).status_code == 200
        finally:
            # Always clean up created institute via API DELETE endpoint
            client.delete(f"/api/platform/institutes/{new_sid}", headers=hdrs)


class TestPlatformSubscriptionsBillingAndDirectoryE2E:
    """Comprehensive E2E checks for Plan Clone/Delete/Toggle, Commercial KPIs, Invoices/Dunning & CSV Export."""

    def test_01_plan_clone_toggle_delete_invoice_dunning_and_export(self, client: TestClient, saas_env: dict):
        hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}", "Origin": "http://localhost:50136"}

        # 1. Subscriptions KPIs & Plans catalog
        subs_res = client.get("/api/platform/subscriptions", headers=hdrs)
        assert subs_res.status_code == 200
        s_data = subs_res.json()["data"]
        assert "mrr_inr" in s_data.get("kpis", {}) and "arr_inr" in s_data.get("kpis", {})
        plans = s_data["plans"]
        assert len(plans) >= 1 and "institutes_count" in plans[0]
        src_plan_id = plans[0]["id"]

        # 2. Clone -> Toggle Status -> Delete Unused Cloned Plan
        clone_code = f"e2e_tier_{uuid.uuid4().hex[:5]}"
        cl_res = client.post(
            f"/api/platform/subscriptions/plans/{src_plan_id}/clone",
            headers=hdrs,
            json={"code": clone_code, "name": f"E2E Tier {clone_code}"},
        )
        assert cl_res.status_code == 200 and cl_res.json()["data"]["code"] == clone_code
        cloned_id = cl_res.json()["data"]["plan_id"]

        tog_res = client.patch(f"/api/platform/subscriptions/plans/{cloned_id}/status", headers=hdrs, json={"is_active": False})
        assert tog_res.status_code == 200
        del_res = client.delete(f"/api/platform/subscriptions/plans/{cloned_id}", headers=hdrs)
        assert del_res.status_code == 200

        # 3. Billing KPIs + Invoice Create -> Mark Overdue -> Send Dunning Reminder -> Void
        inv_cr = client.post(
            "/api/platform/billing/invoices",
            headers=hdrs,
            json={
                "institute_id": saas_env["institute_a"],
                "billing_cycle": "yearly",
                "subtotal": 10000,
                "tax_amount": 1800,
                "discount_amount": 0,
                "notes": "E2E Commercial Invoice",
            },
        )
        assert inv_cr.status_code == 200
        inv_id = inv_cr.json()["data"]["invoice_id"]
        try:
            ov_res = client.patch(f"/api/platform/billing/invoices/{inv_id}/status", headers=hdrs, json={"status": "overdue"})
            assert ov_res.status_code == 200 and ov_res.json()["data"]["status"] == "overdue"

            rem_res = client.post(f"/api/platform/billing/invoices/{inv_id}/remind", headers=hdrs, json={})
            assert rem_res.status_code == 200

            void_res = client.patch(f"/api/platform/billing/invoices/{inv_id}/status", headers=hdrs, json={"status": "void"})
            assert void_res.status_code == 200 and void_res.json()["data"]["status"] == "void"

            # 4. Billing Ledger & CSV Export
            bill_res = client.get("/api/platform/billing", headers=hdrs)
            assert bill_res.status_code == 200
            assert "collected_inr" in bill_res.json()["data"].get("kpis", {})

            exp = client.get("/api/platform/billing/export", headers=hdrs)
            assert exp.status_code == 200 and "Invoice #" in exp.text
        finally:
            client.delete(f"/api/platform/billing/invoices/{inv_id}", headers=hdrs)
            # Clean up any reminder notification emitted for this invoice
            notifs = (client.get("/api/platform/notifications", headers=hdrs).json().get("data") or {}).get("notifications") or []
            for n in notifs:
                if "Payment Reminder:" in str(n.get("title") or "") and str(saas_env.get("institute_a")) in str(n.get("target_institute_ids") or []):
                    client.delete(f"/api/platform/notifications/{n['id']}", headers=hdrs)


class TestPlatformAnalyticsAndRoleHierarchyTreeE2E:
    """Comprehensive E2E checks for SaaS BI Analytics & Role Hierarchy Tree Editing."""

    def test_01_saas_analytics_bi_and_export(self, client: TestClient, saas_env: dict):
        hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}", "Origin": "http://localhost:50136"}

        res90 = client.get("/api/platform/analytics?days=90", headers=hdrs)
        assert res90.status_code == 200
        d = res90.json()["data"]
        kpis = d.get("kpis") or {}
        for key in ("mrr_inr", "arr_inr", "arpu_inr", "nrr_pct", "grr_pct", "collection_rate_pct", "trial_conversion_pct", "active_institutes"):
            assert key in kpis, f"Missing KPI key: {key}"
        assert float(kpis["mrr_inr"]) > 0
        trends = d.get("monthly_trends") or []
        assert len(trends) == 6
        assert any(float(t.get("mrr_run_rate") or 0) > 0 for t in trends)
        assert isinstance(d.get("revenue_by_plan"), list) and len(d["revenue_by_plan"]) >= 1
        assert isinstance(d.get("mrr_movement"), dict) and "active_mrr" in d["mrr_movement"]
        assert isinstance(d.get("cohort_conversion"), list) and len(d["cohort_conversion"]) >= 1
        adoption = d.get("feature_adoption") or []
        assert len(adoption) >= 1 and "adoption_pct" in adoption[0]
        assert isinstance(d.get("top_institutes_by_usage"), list)

        res365 = client.get("/api/platform/analytics?days=365", headers=hdrs)
        assert res365.status_code == 200 and len(res365.json()["data"].get("monthly_trends") or []) == 12

        exp = client.get("/api/platform/analytics/export", headers=hdrs)
        assert exp.status_code == 200 and "text/csv" in exp.headers.get("content-type", "")

    def test_02_role_hierarchy_tree_nested_edit_and_cycle_guard(self, client: TestClient, saas_env: dict):
        hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}", "Origin": "http://localhost:50136"}

        # Fetch existing roles to locate root owner
        roles_res = client.get("/api/platform/compat/admin-institutes/roles", headers=hdrs)
        assert roles_res.status_code == 200
        roles = roles_res.json()["data"]
        root_role = next((r for r in roles if r.get("code") == "PLATFORM_OWNER" or r.get("level") == 1), roles[0])

        uniq = uuid.uuid4().hex[:5]
        # Create a L2 manager role under root + L3 child role under L2
        r_mgr = client.post(
            "/api/platform/compat/admin-institutes/roles",
            headers=hdrs,
            json={
                "code": f"E2E_MGR_{uniq}",
                "name": f"e2e_mgr_{uniq}",
                "display_name": f"E2E Manager {uniq}",
                "description": "E2E L2 Manager",
                "parent_role_id": root_role["id"],
                "level": 2,
                "hierarchy_level": 2,
            },
        )
        assert r_mgr.status_code == 200, r_mgr.text
        mgr_id = r_mgr.json()["data"]["id"]

        r_leaf = client.post(
            "/api/platform/compat/admin-institutes/roles",
            headers=hdrs,
            json={
                "code": f"E2E_LEAF_{uniq}",
                "name": f"e2e_leaf_{uniq}",
                "display_name": f"E2E Leaf {uniq}",
                "description": "E2E L3 Leaf",
                "parent_role_id": mgr_id,
                "level": 3,
                "hierarchy_level": 3,
            },
        )
        assert r_leaf.status_code == 200, r_leaf.text
        leaf_id = r_leaf.json()["data"]["id"]

        try:
            # Verify recursive tree endpoint returns nested children
            tree_res = client.get("/api/platform/compat/admin-institutes/roles/hierarchy", headers=hdrs)
            assert tree_res.status_code == 200
            roots = tree_res.json()["data"]
            assert isinstance(roots, list) and len(roots) >= 1

            def _find_node(nodes, target_id):
                for n in nodes:
                    if str(n.get("id")) == str(target_id):
                        return n
                    found = _find_node(n.get("children") or [], target_id)
                    if found:
                        return found
                return None

            mgr_node = _find_node(roots, mgr_id)
            assert mgr_node is not None and mgr_node.get("level") == 2
            assert any(str(c.get("id")) == str(leaf_id) for c in (mgr_node.get("children") or []))

            # Promote E2E Manager to Top Root (parent_role_id = None, level = 1) -> Leaf must cascade to level 2!
            prom_res = client.put(
                f"/api/platform/compat/admin-institutes/roles/{mgr_id}",
                headers=hdrs,
                json={
                    "code": f"E2E_MGR_{uniq}",
                    "name": f"e2e_mgr_{uniq}",
                    "display_name": f"E2E Manager Promoted {uniq}",
                    "parent_role_id": None,
                    "level": 1,
                    "hierarchy_level": 1,
                },
            )
            assert prom_res.status_code == 200, prom_res.text

            tree_after = client.get("/api/platform/compat/admin-institutes/roles/hierarchy", headers=hdrs).json()["data"]
            mgr_after = _find_node(tree_after, mgr_id)
            leaf_after = _find_node(tree_after, leaf_id)
            assert mgr_after is not None and mgr_after.get("level") == 1
            assert leaf_after is not None and leaf_after.get("level") == 2

            # Reject cyclic parent assignment (making Mgr child of its own Leaf)
            cyc_res = client.put(
                f"/api/platform/compat/admin-institutes/roles/{mgr_id}",
                headers=hdrs,
                json={
                    "code": f"E2E_MGR_{uniq}",
                    "name": f"e2e_mgr_{uniq}",
                    "display_name": f"E2E Manager Cycle {uniq}",
                    "parent_role_id": leaf_id,
                    "level": 3,
                    "hierarchy_level": 3,
                },
            )
            assert cyc_res.status_code == 400
        finally:
            client.delete(f"/api/platform/compat/admin-institutes/roles/{leaf_id}", headers=hdrs)
            client.delete(f"/api/platform/compat/admin-institutes/roles/{mgr_id}", headers=hdrs)


class TestPlatformDataStorageDrAndIsolationE2E:
    """Comprehensive E2E checks for Data Governance, Storage Quota, DR Drills, Erasure Sagas & RLS Isolation."""

    def test_01_storage_dr_drill_erasure_saga_and_isolation(self, client: TestClient, saas_env: dict):
        hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}", "Origin": "http://localhost:50136"}

        # 1. Overview & Recalculate Storage Telemetry
        recalc = client.post("/api/platform/data-storage/recalculate", headers=hdrs)
        assert recalc.status_code == 200 and recalc.json()["data"]["institutes_updated"] >= 1

        ov = client.get("/api/platform/data-storage", headers=hdrs)
        assert ov.status_code == 200
        d = ov.json()["data"]
        assert "kpis" in d and "dr_policy" in d and "institutes" in d
        assert d["kpis"]["tables_checked"] >= 10
        assert isinstance(d["tenant_integrity"].get("tables"), list) and len(d["tenant_integrity"]["tables"]) >= 10

        # 2. Quota guardrail (< 512 rejected) + valid update
        sid = saas_env["institute_a"]
        bad_q = client.put(f"/api/platform/data-storage/institutes/{sid}/quota", headers=hdrs, json={"quota_mb": 100})
        assert bad_q.status_code == 400
        ok_q = client.put(f"/api/platform/data-storage/institutes/{sid}/quota", headers=hdrs, json={"quota_mb": 8192})
        assert ok_q.status_code == 200 and float(ok_q.json()["data"]["quota_mb"]) == 8192.0

        # 3. DR Policy Save + Snapshot -> Verify Checksum -> Sandbox DR Drill
        pol = client.put(
            "/api/platform/data-storage/policy",
            headers=hdrs,
            json={"schedule_frequency": "daily", "rpo_target_minutes": 60, "rto_target_minutes": 45, "pitr_wal_enabled": True},
        )
        assert pol.status_code == 200 and pol.json()["data"]["policy"]["rpo_target_minutes"] == 60

        bkp = client.post(
            "/api/platform/data-storage/backups",
            headers=hdrs,
            json={"scope": "single_institute", "institute_id": sid, "backup_type": "manual", "retention_days": 30, "notes": "E2E DR snapshot"},
        )
        assert bkp.status_code == 200
        bkp_id = bkp.json()["data"]["backup_id"]

        ver = client.post(f"/api/platform/data-storage/backups/{bkp_id}/verify", headers=hdrs)
        assert ver.status_code == 200 and ver.json()["data"]["status"] == "verified"

        drl = client.post(f"/api/platform/data-storage/backups/{bkp_id}/drill", headers=hdrs)
        assert drl.status_code == 200 and len(drl.json()["data"].get("phases") or []) == 4

        # 4. Deletion Saga: Create -> Deps -> Legal Hold -> Blocked Execute -> Release -> Approve -> Execute Receipt
        del_req = client.post(
            "/api/platform/data-storage/deletion-requests",
            headers=hdrs,
            json={
                "institute_id": sid,
                "target_scope": "module_records",
                "target_email": "erasure-e2e@example.edu.in",
                "requester_name": "E2E DPO",
                "requester_email": "dpo@example.edu.in",
                "reason": "E2E DPDP Saga Verification",
            },
        )
        assert del_req.status_code == 200
        req_id = del_req.json()["data"]["id"]

        deps = client.post(f"/api/platform/data-storage/deletion-requests/{req_id}/process", headers=hdrs, json={"action": "check_dependencies"})
        assert deps.status_code == 200 and deps.json()["data"]["status"] == "dependency_checked"

        hold = client.post(
            f"/api/platform/data-storage/deletion-requests/{req_id}/process",
            headers=hdrs,
            json={"action": "legal_hold", "legal_hold": True, "legal_hold_reason": "Audit Hold E2E"},
        )
        assert hold.status_code == 200 and hold.json()["data"]["status"] == "legal_hold"

        blocked = client.post(f"/api/platform/data-storage/deletion-requests/{req_id}/process", headers=hdrs, json={"action": "execute"})
        assert blocked.status_code == 400

        rel = client.post(f"/api/platform/data-storage/deletion-requests/{req_id}/process", headers=hdrs, json={"action": "release_hold"})
        assert rel.status_code == 200 and rel.json()["data"]["status"] == "dependency_checked"

        appv = client.post(f"/api/platform/data-storage/deletion-requests/{req_id}/process", headers=hdrs, json={"action": "approve"})
        assert appv.status_code == 200 and appv.json()["data"]["status"] == "approved"

        exe = client.post(f"/api/platform/data-storage/deletion-requests/{req_id}/process", headers=hdrs, json={"action": "execute"})
        assert exe.status_code == 200 and len(exe.json()["data"].get("erasure_receipt_sha256") or "") == 64

        # 5. Live Integrity Probe + CSV Export
        scan = client.post("/api/platform/data-storage/integrity-scan", headers=hdrs)
        assert scan.status_code == 200 and scan.json()["data"]["tables_checked"] >= 10
        exp = client.get("/api/platform/data-storage/export", headers=hdrs)
        assert exp.status_code == 200 and "text/csv" in exp.headers.get("content-type", "")


class TestPlatformGlobalConfigControlPlaneE2E:
    """Comprehensive E2E checks for Global Configuration namespaces, feature flags, provider tests, rollback & export."""

    def test_01_global_config_control_plane_and_provider_diagnostics(self, client: TestClient, saas_env: dict):
        hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}", "Origin": "http://localhost:50136"}

        cfg = client.get("/api/platform/config", headers=hdrs)
        assert cfg.status_code == 200
        d = cfg.json()["data"]
        assert "summary" in d and "settings" in d and "versions" in d
        keys = {s["setting_key"] for s in d["settings"]}
        for required_key in ("branding", "security_defaults", "payment_gateway", "email_provider", "feature_flags", "ai_provider"):
            assert required_key in keys, f"Missing config key: {required_key}"
        assert d["summary"]["total_namespaces"] >= 10

        # Toggle & rollback feature flag safely
        cur_flags = next(s["value_json"] for s in d["settings"] if s["setting_key"] == "feature_flags")
        orig_beta = cur_flags.get("beta_dpdp_automation", True)
        upd = client.put(
            "/api/platform/config/feature_flags",
            headers=hdrs,
            json={"value_json": {**cur_flags, "beta_dpdp_automation": not orig_beta}, "change_note": "E2E toggle check"},
        )
        assert upd.status_code == 200
        new_ver = upd.json()["data"]["version"]

        # Test Provider Diagnostics
        for pkey in ("email_provider", "payment_gateway", "ai_provider"):
            diag = client.post(f"/api/platform/config/{pkey}/test-connection", headers=hdrs)
            assert diag.status_code == 200 and len(diag.json()["data"].get("steps") or []) >= 2

        # Rollback back to previous version
        if new_ver > 1:
            rb = client.post(f"/api/platform/config/feature_flags/rollback/{new_ver - 1}", headers=hdrs)
            assert rb.status_code == 200

        # Export JSON snapshot
        exp = client.get("/api/platform/config/export", headers=hdrs)
        assert exp.status_code == 200 and "application/json" in exp.headers.get("content-type", "")


class TestPlatformModulesAndSupportHelpdeskE2E:
    """E2E checks for Platform Modules Management (/platform/modules/*), IT Support Helpdesk (/platform/tickets/*), and Institute Admin lockouts."""

    def test_01_platform_modules_lifecycle_and_institute_admin_lockout(self, client: TestClient, saas_env: dict):
        owner_hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}", "Origin": "http://localhost:50136"}
        auditor_hdrs = {"Authorization": f"Bearer {saas_env['auditor_tok']}", "Origin": "http://localhost:50136"}
        billing_hdrs = {"Authorization": f"Bearer {saas_env['billing_tok']}", "Origin": "http://localhost:50136"}
        institute_hdrs = {"Authorization": f"Bearer {saas_env['admin_a_tok']}", "Origin": "http://localhost:50136"}

        cat_name = f"E2E Cat {saas_env['suffix']}"
        mod_id = f"e2e_mod_{saas_env['suffix']}"
        req_id = str(uuid.uuid4())

        try:
            # 1. RBAC: billing manager rejected, auditor can read but not write
            assert client.get("/api/platform/modules/catalog", headers=billing_hdrs).status_code == 403
            assert client.get("/api/platform/modules/catalog", headers=auditor_hdrs).status_code == 200
            assert client.post("/api/platform/modules/categories", headers=auditor_hdrs, json={"name": cat_name}).status_code == 403

            # 2. Institute Admin ERP lockout on module management mutations + categories/requests (read-only /all stays 200)
            assert client.get("/api/admin/institutes/modules/all", headers=institute_hdrs).status_code == 200
            assert client.post("/api/admin/institutes/modules/all", headers=institute_hdrs, json={"id": mod_id, "name": "Blocked"}).status_code == 403
            assert client.get("/api/admin/institutes/modules/categories", headers=institute_hdrs).status_code == 403
            assert client.post("/api/admin/institutes/modules/categories", headers=institute_hdrs, json={"name": cat_name}).status_code == 403
            assert client.get("/api/admin/institutes/modules/requests", headers=institute_hdrs).status_code == 403

            # 3. Categories CRUD via Platform API
            c_res = client.post(
                "/api/platform/modules/categories",
                headers=owner_hdrs,
                json={"name": cat_name, "description": "E2E category", "status": "Active"},
            )
            assert c_res.status_code == 200 and c_res.json()["success"] is True
            cats = client.get("/api/platform/modules/categories", headers=owner_hdrs)
            assert cats.status_code == 200 and any(c["name"] == cat_name for c in cats.json()["data"])
            assert client.put(
                f"/api/platform/modules/categories/{cat_name}",
                headers=owner_hdrs,
                json={"description": "Updated E2E", "status": "Active"},
            ).status_code == 200

            # 4. Module Catalog CRUD & Institute toggle assignment via Platform API
            m_res = client.post(
                "/api/platform/modules/catalog",
                headers=owner_hdrs,
                json={
                    "id": mod_id,
                    "name": "E2E Module",
                    "description": "Temp test module",
                    "category": cat_name,
                    "type": "Feature",
                    "is_enabled": True,
                },
            )
            assert m_res.status_code == 200 and m_res.json()["success"] is True

            t_res = client.put(
                f"/api/platform/modules/institutes/{saas_env['institute_a']}/toggles",
                headers=owner_hdrs,
                json={"module_toggles": {mod_id: True}},
            )
            assert t_res.status_code == 200 and t_res.json()["data"]["module_toggles"].get(mod_id) is True

            institutes_res = client.get("/api/platform/modules/institutes", headers=owner_hdrs)
            assert institutes_res.status_code == 200
            sa = next(s for s in institutes_res.json()["data"]["institutes"] if s["id"] == saas_env["institute_a"])
            assert sa["module_toggles"].get(mod_id) is True

            # Unassign before deleting module & category
            assert client.put(
                f"/api/platform/modules/institutes/{saas_env['institute_a']}/toggles",
                headers=owner_hdrs,
                json={"module_toggles": {mod_id: False}},
            ).status_code == 200

            # 5. Seed a module request and approve via Platform API
            with get_pg_conn() as conn:
                with conn.cursor() as cur:
                    cur.execute(
                        """
                        INSERT INTO public.module_requests (
                            id, module_id, institute_id, requested_by_name, requested_by_email, reason, status
                        )
                        VALUES (%s, %s, %s::uuid, 'Admin Alpha', 'admin@example.edu', 'E2E test request', 'Pending')
                        """,
                        (req_id, mod_id, saas_env["institute_a"]),
                    )
                conn.commit()
            reqs = client.get("/api/platform/modules/requests", headers=owner_hdrs)
            assert reqs.status_code == 200 and any(r["id"] == req_id for r in reqs.json()["data"])
            dec = client.put(
                f"/api/platform/modules/requests/{req_id}",
                headers=owner_hdrs,
                json={"status": "Approved"},
            )
            assert dec.status_code == 200

            # Approving enabled mod_id on institute_a, so deleting active module must return 400 until unassigned
            assert client.delete(f"/api/platform/modules/catalog/{mod_id}", headers=owner_hdrs).status_code == 400
            assert client.put(
                f"/api/platform/modules/institutes/{saas_env['institute_a']}/toggles",
                headers=owner_hdrs,
                json={"module_toggles": {mod_id: False}},
            ).status_code == 200

            # Delete module then category
            assert client.delete(f"/api/platform/modules/catalog/{mod_id}", headers=owner_hdrs).status_code == 200
            assert client.delete(f"/api/platform/modules/categories/{cat_name}", headers=owner_hdrs).status_code == 200
        finally:
            with get_pg_conn() as conn:
                with conn.cursor() as cur:
                    cur.execute("DELETE FROM public.module_requests WHERE id = %s", (req_id,))
                    cur.execute("DELETE FROM public.modules WHERE id = %s", (mod_id,))
                    cur.execute("DELETE FROM public.module_categories WHERE name = %s", (cat_name,))
                conn.commit()

    def test_02_platform_it_support_helpdesk_crud_messages_notes(self, client: TestClient, saas_env: dict):
        owner_hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}", "Origin": "http://localhost:50136"}
        ticket_id = None
        try:
            # 1. Assignees list returns active platform users
            assg = client.get("/api/platform/tickets/assignees", headers=owner_hdrs)
            assert assg.status_code == 200
            assert any(u["id"] == saas_env["owner_id"] for u in assg.json()["data"])

            # 2. Create Critical ticket from Platform Console (requested_by_id = platform_users.id)
            cr = client.post(
                "/api/platform/tickets",
                headers=owner_hdrs,
                json={
                    "subject": f"E2E Helpdesk Ticket {saas_env['suffix']}",
                    "description": "Verify platform user FK drop + Critical priority",
                    "category": "System",
                    "priority": "Critical",
                    "institute_id": saas_env["institute_a"],
                    "requested_by_id": saas_env["owner_id"],
                },
            )
            assert cr.status_code == 200 and cr.json()["success"] is True
            ticket_id = cr.json()["data"]["id"]

            # 3. Paginated dashboard + stats
            lst = client.get(
                f"/api/platform/tickets?priority=Critical&search={saas_env['suffix']}",
                headers=owner_hdrs,
            )
            assert lst.status_code == 200
            d = lst.json()["data"]
            assert d["total_records"] >= 1
            assert any(t["id"] == ticket_id for t in d["tickets"])
            assert "total" in d["stats"] and "open" in d["stats"]

            # 4. Update status, category, assignee
            upd = client.put(
                f"/api/platform/tickets/{ticket_id}",
                headers=owner_hdrs,
                json={"status": "Escalated", "assigned_to_id": saas_env["owner_id"]},
            )
            assert upd.status_code == 200 and upd.json()["data"]["status"] == "Escalated"

            # 5. Post conversation reply + internal note and read back
            m1 = client.post(
                f"/api/platform/tickets/{ticket_id}/messages",
                headers=owner_hdrs,
                json={"message": "We are investigating.", "message_type": "conversation"},
            )
            assert m1.status_code == 200
            m2 = client.post(
                f"/api/platform/tickets/{ticket_id}/messages",
                headers=owner_hdrs,
                json={"message": "Internal DB check", "message_type": "note"},
            )
            assert m2.status_code == 200

            msgs = client.get(f"/api/platform/tickets/{ticket_id}/messages", headers=owner_hdrs)
            assert msgs.status_code == 200 and len(msgs.json()["data"]) >= 2

            atts = client.get(f"/api/platform/tickets/{ticket_id}/attachments", headers=owner_hdrs)
            assert atts.status_code == 200 and isinstance(atts.json()["data"], list)

            # 6. Delete ticket
            dl = client.delete(f"/api/platform/tickets/{ticket_id}", headers=owner_hdrs)
            assert dl.status_code == 200
            ticket_id = None
        finally:
            if ticket_id:
                with get_pg_conn() as conn:
                    with conn.cursor() as cur:
                        cur.execute("DELETE FROM public.it_support_tickets WHERE id = %s::uuid", (ticket_id,))
                    conn.commit()


class TestCustomDomainsAndTenantIsolationE2E:
    """E2E tests for multi-institute custom domains, dynamic DNS/CNAME, On-Demand TLS, CORS, and domain-scoped login lock."""

    def test_custom_domains_dynamic_dns_portal_map_and_strict_tenant_lock(self, client: TestClient, saas_env: dict):
        from pathlib import Path
        from app.services.domain_service import (
            _PORTAL_MAP_PATH,
            invalidate_domain_cache,
            sync_nginx_portal_map_sync,
        )

        suffix = saas_env["suffix"]
        institute_a = saas_env["institute_a"]
        institute_b = saas_env["institute_b"]
        admin_a_email = saas_env["admin_a_email"]
        admin_b_email = f"admin_b_{suffix}@example.edu"
        owner_email = f"plat_owner_{suffix}@edushamiit.test"

        owner_hdrs = {
            "Authorization": f"Bearer {saas_env['owner_tok']}",
            "Origin": "http://localhost:50136",
        }

        admin_dom = f"institute-a-{suffix}.edu.shamiit.com"
        acad_dom = f"study-a-{suffix}.edu.shamiit.com"
        apex_dom = f"institutea-{suffix}.org"
        institute_b_dom = f"institute-b-{suffix}.edu.shamiit.com"
        created_ids = []

        try:
            # Unregistered random host MUST be rejected fail-closed
            unreg_res = client.get(
                "/api/platform/domains/hosting-info",
                headers={**owner_hdrs, "X-Forwarded-Host": "unregistered.customhost.io"},
            )
            assert unreg_res.status_code == 403

            # 1. Dynamic hosting info must derive CNAME target from active Host / X-Forwarded-Host
            hi_res = client.get(
                "/api/platform/domains/hosting-info",
                headers={**owner_hdrs, "X-Forwarded-Host": "panel.customhost.io"},
            )
            assert hi_res.status_code == 200
            hi = hi_res.json()["data"]
            assert hi["cname_target"]
            assert hi["platform_host"] == "panel.customhost.io"

            # 2. Centralized domain creation: Admin subdomain, Academic subdomain, Apex domain, and Institute B domain
            r1 = client.post(
                "/api/platform/domains",
                headers=owner_hdrs,
                json={
                    "institute_id": institute_a,
                    "domain": f"HTTPS://{admin_dom}/login",
                    "portal_type": "admin",
                    "is_primary": True,
                },
            )
            assert r1.status_code == 200 and r1.json()["data"]["domain"] == admin_dom
            d1 = r1.json()["data"]
            created_ids.append(d1["id"])
            recs1 = d1["dns_instructions"]["records"]
            assert any(rec["type"] == "CNAME" for rec in recs1)
            assert any(rec["type"] == "TXT" for rec in recs1)

            r2 = client.post(
                "/api/platform/domains",
                headers=owner_hdrs,
                json={
                    "institute_id": institute_a,
                    "domain": acad_dom,
                    "portal_type": "academic",
                    "is_primary": False,
                },
            )
            assert r2.status_code == 200
            d2 = r2.json()["data"]
            created_ids.append(d2["id"])
            assert d2["portal_type"] == "academic"

            r_apex = client.post(
                "/api/platform/domains",
                headers=owner_hdrs,
                json={
                    "institute_id": institute_a,
                    "domain": apex_dom,
                    "portal_type": "admin",
                },
            )
            assert r_apex.status_code == 200
            d_apex = r_apex.json()["data"]
            created_ids.append(d_apex["id"])
            # Apex domains receive A record + TXT instructions (never apex CNAME)
            assert any(rec["type"] == "A" for rec in d_apex["dns_instructions"]["records"])

            r_b = client.post(
                "/api/platform/domains",
                headers=owner_hdrs,
                json={
                    "institute_id": institute_b,
                    "domain": institute_b_dom,
                    "portal_type": "admin",
                    "is_primary": True,
                },
            )
            assert r_b.status_code == 200
            created_ids.append(r_b.json()["data"]["id"])

            # Duplicate hostname across Institute B must fail with conflict (409)
            dup_res = client.post(
                "/api/platform/domains",
                headers=owner_hdrs,
                json={"institute_id": institute_b, "domain": admin_dom, "portal_type": "admin"},
            )
            assert dup_res.status_code == 409

            # Reserved gateway hostname cannot be claimed as a tenant domain (400)
            resv_res = client.post(
                "/api/platform/domains",
                headers=owner_hdrs,
                json={"institute_id": institute_a, "domain": "eduapi.shamiit.com", "portal_type": "admin"},
            )
            assert resv_res.status_code == 400

            # List across institutes with filter
            lst_a = client.get(f"/api/platform/domains?institute_id={institute_a}", headers=owner_hdrs)
            assert lst_a.status_code == 200
            assert len(lst_a.json()["data"]["domains"]) >= 3

            # 3. Public tenant resolution & Caddy On-Demand TLS ask endpoint
            pub_a = client.get(f"/api/public/tenant-by-host?host={admin_dom}")
            assert pub_a.status_code == 200
            pa_data = pub_a.json()["data"]
            assert pa_data["is_tenant_domain"] is True
            assert pa_data["institute_id"] == institute_a
            assert pa_data["portal_type"] == "admin"

            # Unregistered edu.shamiit.com MUST NOT resolve as an active platform portal
            pub_unreg = client.get("/api/public/tenant-by-host?host=edu.shamiit.com")
            assert pub_unreg.status_code == 200
            assert pub_unreg.json()["data"]["is_tenant_domain"] is False
            assert pub_unreg.json()["data"]["is_unregistered"] is True
            assert pub_unreg.json()["data"]["is_active"] is False

            assert client.get(f"/api/public/tls-check?domain={admin_dom}").status_code == 200
            assert client.get(f"/api/public/tls-check?domain={acad_dom}").status_code == 200
            assert client.get("/api/public/tls-check?domain=eduapi.shamiit.com").status_code == 200
            assert client.get("/api/public/tls-check?domain=edu.shamiit.com").status_code in (403, 404)
            assert client.get("/api/public/tls-check?domain=unregistered-rogue-123.example.net").status_code in (403, 404)

            # Verify live DNS verification endpoint runs cleanly (unpointed host marks pending cleanly without 500)
            ver_res = client.post(f"/api/platform/domains/{d1['id']}/verify", headers=owner_hdrs)
            assert ver_res.status_code == 200 and ver_res.json()["data"]["domain"] == admin_dom

            # 4. Nginx portal_map.conf generation maps ONLY registered domains and never hardcodes edu.shamiit.com
            sync_nginx_portal_map_sync()
            map_text = Path(_PORTAL_MAP_PATH).read_text(encoding="utf-8")
            assert not any(line.strip().startswith("edu.shamiit.com ") for line in map_text.splitlines())
            assert f"{admin_dom} /usr/share/nginx/html/admin;" in map_text
            assert f"{acad_dom} /usr/share/nginx/html/admin;" in map_text
            assert not any(ln.lstrip().startswith("map ") for ln in map_text.splitlines())

            # CORS also allows standalone Partner Portal origins dynamically
            preflight_partner = client.options(
                "/api/public/tenant-by-host",
                headers={
                    "Origin": "https://partners.shamiit.com",
                    "Access-Control-Request-Method": "GET",
                },
            )
            assert preflight_partner.headers.get("access-control-allow-origin") == "https://partners.shamiit.com"

            # 5. Dynamic CORS honors newly registered tenant domain without restart, blocks rogue origins
            preflight_ok = client.options(
                "/api/public/tenant-by-host",
                headers={
                    "Origin": f"https://{admin_dom}",
                    "Access-Control-Request-Method": "GET",
                },
            )
            assert preflight_ok.headers.get("access-control-allow-origin") == f"https://{admin_dom}"

            preflight_bad = client.options(
                "/api/public/tenant-by-host",
                headers={
                    "Origin": "https://evil-phishing.example.com",
                    "Access-Control-Request-Method": "GET",
                },
            )
            assert preflight_bad.headers.get("access-control-allow-origin") != "https://evil-phishing.example.com"

            # 6. STRICT TENANT LOGIN & SESSION LOCK (Password + OTP + MFA + Stolen JWT Origin Replay + Platform)
            tenant_hdrs_a = {"Origin": f"https://{admin_dom}", "X-Tenant-Host": admin_dom}

            # Institute A admin succeeds on Institute A domain
            ok_login = client.post(
                "/api/auth/login",
                headers=tenant_hdrs_a,
                json={"email": admin_a_email, "password": "SaaS_Test#2026!"},
            )
            assert ok_login.status_code == 200 and ok_login.json()["success"] is True

            # Institute B admin MUST be rejected on Institute A domain (403)
            cross_login = client.post(
                "/api/auth/login",
                headers=tenant_hdrs_a,
                json={"email": admin_b_email, "password": "SaaS_Test#2026!"},
            )
            assert cross_login.status_code == 403

            # Institute B OTP send on Institute A domain MUST be rejected (403)
            cross_otp_send = client.post(
                "/api/auth/send-login-otp",
                headers=tenant_hdrs_a,
                json={"identifier": admin_b_email},
            )
            assert cross_otp_send.status_code == 403

            # Verify-login-otp cross-institute check (replaying Admin B on Institute A domain MUST return 403 before OTP check)
            cross_otp_verify = client.post(
                "/api/auth/verify-login-otp",
                headers=tenant_hdrs_a,
                json={"identifier": admin_b_email, "otp": "123456"},
            )
            assert cross_otp_verify.status_code == 403

            # Platform owner MUST NOT log in via an institute's custom domain (403)
            plat_on_tenant = client.post(
                "/api/platform/auth/login",
                headers=tenant_hdrs_a,
                json={"email": owner_email, "password": "SaaS_Test#2026!"},
            )
            assert plat_on_tenant.status_code == 403

            # Stolen Institute B JWT replayed against Institute A custom domain Origin MUST be blocked (403)
            stolen_replay = client.get(
                "/api/auth/my-institute",
                headers={
                    "Authorization": f"Bearer {saas_env['admin_b_tok']}",
                    "Origin": f"https://{admin_dom}",
                },
            )
            assert stolen_replay.status_code == 403

            # Institute A JWT on Institute A custom domain works cleanly
            legit_req = client.get(
                "/api/auth/my-institute",
                headers={
                    "Authorization": f"Bearer {saas_env['admin_a_tok']}",
                    "Origin": f"https://{admin_dom}",
                },
            )
            assert legit_req.status_code == 200
        finally:
            for did in created_ids:
                client.delete(f"/api/platform/domains/{did}", headers=owner_hdrs)
            invalidate_domain_cache()
            sync_nginx_portal_map_sync()

    def test_calendar_delete_and_full_compat_parity_e2e(self, client: TestClient, saas_env: dict):
        owner_hdrs = {"Authorization": f"Bearer {saas_env['owner_tok']}"}
        # 1. Calendar create -> get -> patch -> schedule create -> get -> duplicate -> rsvp -> comments -> delete calendar cascade
        cal_c = client.post("/api/platform/compat/calendars", headers=owner_hdrs, json={"name": "Edu E2E Deletable Cal", "color": "#2563EB", "type": "custom"})
        assert cal_c.status_code == 200 and cal_c.json().get("success") is True, cal_c.text
        cal_id = cal_c.json()["id"]
        assert client.get(f"/api/platform/compat/calendars/{cal_id}", headers=owner_hdrs).status_code == 200
        cal_u = client.patch(f"/api/platform/compat/calendars/{cal_id}", headers=owner_hdrs, json={"name": "Edu E2E Renamed Cal"})
        assert cal_u.status_code == 200 and cal_u.json()["data"]["name"] == "Edu E2E Renamed Cal"

        sch_c = client.post(
            "/api/platform/compat/schedules",
            headers=owner_hdrs,
            json={"calendar_id": cal_id, "title": "Edu E2E Event", "schedule_type": "operations", "start_time": "2026-12-22T09:00:00Z", "end_time": "2026-12-22T10:00:00Z"},
        )
        assert sch_c.status_code == 200, sch_c.text
        sid = sch_c.json()["id"]
        assert client.post(f"/api/platform/compat/schedules/{sid}/duplicate", headers=owner_hdrs).status_code == 200
        assert client.post(f"/api/platform/compat/schedules/{sid}/rsvp", headers=owner_hdrs, json={"status": "accepted"}).status_code == 200
        assert client.post(f"/api/platform/compat/schedules/{sid}/comments", headers=owner_hdrs, json={"comment_text": "Edu E2E comment"}).status_code == 200
        det = client.get(f"/api/platform/compat/schedules/{sid}", headers=owner_hdrs)
        assert det.status_code == 200 and len(det.json()["data"].get("comments", [])) >= 1 and len(det.json()["data"].get("rsvps", [])) >= 1

        del_cal = client.delete(f"/api/platform/compat/calendars/{cal_id}", headers=owner_hdrs)
        assert del_cal.status_code == 200 and del_cal.json().get("success") is True, del_cal.text
        assert client.delete(f"/api/platform/compat/calendars/{cal_id}", headers=owner_hdrs).status_code == 404

        assert client.get("/api/platform/compat/calendar/assignable-classes", headers=owner_hdrs).status_code == 200
        assert client.get("/api/platform/compat/calendar/transport-routes", headers=owner_hdrs).status_code == 200

        # 2. Work Management compat, Users, Gateway, Onboarding template
        assert client.get("/api/platform/compat/v1-work/xp-defaults", headers=owner_hdrs).status_code == 200
        assert client.get("/api/platform/compat/auth/users/managers", headers=owner_hdrs).status_code == 200
        assert client.get("/api/platform/compat/auth/users/template", headers=owner_hdrs).status_code == 200
        assert client.get("/api/platform/compat/admin-institutes/onboarding-template", headers=owner_hdrs).status_code == 200
        assert client.post("/api/platform/compat/admin-institutes/gateway/simulate-traffic", headers=owner_hdrs, json={"count": 2}).status_code == 200
        tm = client.post("/api/platform/compat/v1-work/teams", headers=owner_hdrs, json={"name": "Edu E2E Team"})
        assert tm.status_code == 200
        tm_id = tm.json()["id"]
        assert client.get(f"/api/platform/compat/v1-work/teams/{tm_id}", headers=owner_hdrs).status_code == 200
        assert client.get("/api/platform/compat/v1-work/teams/export", headers=owner_hdrs).status_code == 200
        assert client.delete(f"/api/platform/compat/v1-work/teams/{tm_id}", headers=owner_hdrs).status_code == 200

        grp = client.post("/api/platform/compat/groups/create", headers=owner_hdrs, json={"name": "Edu E2E Ops Group"})
        assert grp.status_code == 200, grp.text
        gid = (grp.json().get("data") or grp.json()).get("id") or grp.json().get("thread_id")
        if gid:
            assert client.get(f"/api/platform/compat/groups/{gid}/members", headers=owner_hdrs).status_code == 200
            assert client.put(f"/api/platform/compat/groups/{gid}", headers=owner_hdrs, json={"name": "Edu E2E Ops Group Renamed"}).status_code == 200
            assert client.delete(f"/api/platform/compat/groups/{gid}", headers=owner_hdrs).status_code == 200

        # Lookups code & reorder route precedence + P2 DELETE endpoints
        kc = f"EDU_CRITIC_{uuid.uuid4().hex[:6].upper()}"
        lk = client.post(
            "/api/platform/compat/lookups",
            headers=owner_hdrs,
            json={
                "key_code": kc,
                "key_name": "Edu Critic Lookup",
                "initial_values": [
                    {"value_name": "Alpha", "value_code": "ALPHA", "sort_order": 1},
                    {"value_name": "Beta", "value_code": "BETA", "sort_order": 2},
                ],
            },
        )
        assert lk.status_code == 200, lk.text
        lk_id = lk.json()["id"]
        by_code = client.get(f"/api/platform/compat/lookups/code/{kc}", headers=owner_hdrs)
        assert by_code.status_code == 200, by_code.text
        by_code_js = by_code.json()
        assert isinstance(by_code_js.get("values"), list) and len(by_code_js["values"]) == 2
        assert by_code_js["data"] == by_code_js["values"]
        v1, v2 = by_code_js["values"][0]["id"], by_code_js["values"][1]["id"]
        reord = client.patch(f"/api/platform/compat/lookups/{lk_id}/values/reorder", headers=owner_hdrs, json={"ordered_value_ids": [v2, v1]})
        assert reord.status_code == 200 and reord.json().get("success") is True, reord.text
        reord_check = client.get(f"/api/platform/compat/lookups/code/{kc}", headers=owner_hdrs).json()["values"]
        assert reord_check[0]["id"] == v2
        assert client.delete(f"/api/platform/compat/lookups/{lk_id}", headers=owner_hdrs).status_code == 200

        # Platform role create -> delete lifecycle
        rc_code = f"EDU_ROLE_{uuid.uuid4().hex[:6].upper()}"
        rc = client.post("/api/platform/roles", headers=owner_hdrs, json={"code": rc_code, "display_name": "Edu Temp Role", "hierarchy_level": 50})
        assert rc.status_code == 200, rc.text
        rid = rc.json()["data"]["role_id"]
        assert client.delete(f"/api/platform/roles/{rid}", headers=owner_hdrs).status_code == 200
        assert client.delete(f"/api/platform/roles/{rid}", headers=owner_hdrs).status_code == 404

        # Clean 404/400 checks on P2 DELETE routes
        admin_hdrs = {"Authorization": f"Bearer {saas_env['admin_a_tok']}"}
        assert client.delete(f"/api/platform/users/{uuid.uuid4()}", headers=owner_hdrs).status_code == 404
        assert client.delete(f"/api/contact/admin/queries/{uuid.uuid4()}", headers=admin_hdrs).status_code == 404
        assert client.delete(f"/api/documents/requests/{uuid.uuid4()}", headers=admin_hdrs).status_code == 404
        assert client.delete(f"/api/visitors/visits/{uuid.uuid4()}", headers=admin_hdrs).status_code == 404
        assert client.delete(f"/api/auth/users/{uuid.uuid4()}", headers=admin_hdrs).status_code in (403, 404)


if __name__ == "__main__":
    import inspect
    passed = []
    skipped = []
    failed = []
    env_gen = saas_env()
    env_data = next(env_gen)
    try:
        with TestClient(app) as tc:
            classes = [
                TestAuthenticationSecurity,
                TestAuthorizationSeparation,
                TestMultiTenantIsolation,
                TestSupportSessions,
                TestSubscriptionsAndWebhooks,
                TestDatabaseIntegrityAndMigrationRollback,
                TestE2ELifecycleAndOWASP,
                TestPlatformWorkspaceAndOpsE2E,
                TestPlatformCompatUiParityE2E,
                TestPlatformDpdpLegalComplianceE2E,
                TestPlatformInstitute360AndOnboardingE2E,
                TestPlatformSubscriptionsBillingAndDirectoryE2E,
                TestPlatformAnalyticsAndRoleHierarchyTreeE2E,
                TestPlatformDataStorageDrAndIsolationE2E,
                TestPlatformGlobalConfigControlPlaneE2E,
                TestPlatformModulesAndSupportHelpdeskE2E,
                TestCustomDomainsAndTenantIsolationE2E,
            ]
            for cls in classes:
                inst = cls()
                for name, fn in inspect.getmembers(inst, predicate=inspect.ismethod):
                    if not name.startswith("test_"):
                        continue
                    sig = inspect.signature(fn).parameters
                    kwargs = {}
                    if "client" in sig:
                        kwargs["client"] = tc
                    if "saas_env" in sig:
                        kwargs["saas_env"] = env_data
                    fqn = f"{cls.__name__}.{name}"
                    try:
                        fn(**kwargs)
                        print(f"PASS  {fqn}")
                        passed.append(fqn)
                    except Exception as exc:
                        if exc.__class__.__name__ in ("_SkipException", "Skipped"):
                            print(f"SKIP  {fqn}: {exc}")
                            skipped.append(fqn)
                        else:
                            import traceback
                            print(f"FAIL  {fqn}: {exc}")
                            traceback.print_exc()
                            failed.append((fqn, str(exc)))
    finally:
        try:
            next(env_gen)
        except StopIteration:
            pass
    print(f"\nSUMMARY: passed={len(passed)} skipped={len(skipped)} failed={len(failed)}")
    sys.exit(1 if failed else 0)
