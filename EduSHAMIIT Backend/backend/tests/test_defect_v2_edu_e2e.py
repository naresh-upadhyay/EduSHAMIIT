"""End-to-End Regression Suite for Defect Version 2 Fixes on EduSHAMIIT (Defects 3, 4, 5, 6, 7, 9)."""

from __future__ import annotations

import os
import secrets
import sys
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

import httpx
from fastapi.testclient import TestClient
from jose import jwt

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

os.environ.setdefault("TESTING", "1")

from app.config import settings  # noqa: E402
from app.main import app  # noqa: E402
from app.services.db_pool import exec_one_sync, exec_sql_sync  # noqa: E402


def _mint_jwt(user_id: str, email: str) -> str:
    now = datetime.now(timezone.utc)
    secret = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
    return jwt.encode(
        {
            "sub": user_id,
            "email": email,
            "role": "authenticated",
            "aud": "authenticated",
            "iat": int(now.timestamp()),
            "exp": int((now + timedelta(hours=1)).timestamp()),
        },
        secret,
        algorithm="HS256",
    )


def _create_partner_admin_fixture(partner_id: str, role_id: str, suffix: str) -> tuple[str, dict[str, str]]:
    user_id = str(uuid.uuid4())
    email = f"abp_admin_{suffix}@example.com"
    exec_sql_sync(
        """
        INSERT INTO auth.users (id, email, aud, role, created_at, updated_at)
        VALUES (%s::uuid, %s, 'authenticated', 'authenticated', NOW(), NOW())
        ON CONFLICT (id) DO NOTHING;
        INSERT INTO public.platform_users (id, email, full_name, status, is_platform_owner, all_institutes_scope, partner_id)
        VALUES (%s::uuid, %s, %s, 'active', FALSE, FALSE, %s::uuid);
        INSERT INTO public.platform_user_roles (platform_user_id, role_id, is_active)
        VALUES (%s::uuid, %s::uuid, TRUE);
        """,
        (user_id, email, user_id, email, f"Partner Admin {suffix}", partner_id, user_id, role_id),
        fetch=False,
    )
    tok = _mint_jwt(user_id, email)
    return user_id, {"Authorization": f"Bearer {tok}"}


def test_defect3_partner_scoped_per_user_day_plans_server_and_ai_crud():
    suffix = secrets.token_hex(4).lower()
    p_a = str(uuid.uuid4())
    p_b = str(uuid.uuid4())
    role_id = str(uuid.uuid4())
    u_a = None
    u_b = None
    created_plan_ids: list[str] = []

    try:
        exec_sql_sync(
            """
            INSERT INTO public.platform_roles (id, code, name, display_name, description, is_system_role, is_active, role_type)
            VALUES (%s::uuid, %s, %s, %s, 'Temp ABP test role', FALSE, TRUE, 'partner');
            INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect)
            SELECT %s::uuid, id, permission_key, 'allow'
            FROM public.platform_permissions
            WHERE permission_key IN (
              'platform.subscriptions.view',
              'platform.subscriptions.manage',
              'platform.subscriptions.screen.main.view',
              'platform.subscriptions.screen.main.create',
              'platform.subscriptions.screen.main.update',
              'platform.subscriptions.screen.main.delete'
            )
            ON CONFLICT DO NOTHING;
            """,
            (role_id, f"TEMP_ABP_{suffix.upper()}", f"Temp ABP {suffix}", f"Temp ABP {suffix}", role_id),
            fetch=False,
        )
        u_a, hdrs_a = _create_partner_admin_fixture(p_a, role_id, f"a_{suffix}")
        u_b, hdrs_b = _create_partner_admin_fixture(p_b, role_id, f"b_{suffix}")

        with TestClient(app) as client:
            # 1. Partner A creates a plan with per-user/day, max_users, Bare Metal server & AI token quota (no max_students/monthly required)
            code_a = f"abp_bm_{suffix}"
            c_res = client.post(
                "/api/platform/subscriptions/plans",
                headers=hdrs_a,
                json={
                    "name": f"Bare Metal Campus {suffix}",
                    "code": code_a,
                    "plan_type": "erp",
                    "description": "High-performance isolated campus tier",
                    "currency": "INR",
                    "price_per_user_per_day": 3.5,
                    "max_users": 1200,
                    "server_type": "bare_metal",
                    "server_size_gb": 500,
                    "server_spec": "16 vCPU / 64 GB RAM NVMe",
                    "ai_enabled": True,
                    "ai_token_limit": 2500000,
                    "trial_days": 14,
                    "grace_period_days": 7,
                    "features": ["core_erp", "ai_assistant"],
                },
            )
            assert c_res.status_code == 200, c_res.text
            c_data = c_res.json()["data"]
            plan_a = c_data.get("plan") or c_data
            plan_a_id = str(c_data.get("plan_id") or plan_a["id"])
            created_plan_ids.append(plan_a_id)
            assert float(plan_a["price_per_user_per_day"]) == 3.5
            assert int(plan_a["max_users"]) == 1200
            assert plan_a["server_type"] == "bare_metal"
            assert int(plan_a["server_size_gb"]) == 500
            assert plan_a["ai_enabled"] is True
            assert int(plan_a["ai_token_limit"]) == 2500000
            assert str(plan_a.get("partner_id")) == p_a

            # 2. Partner A sees own plan; Partner B is strictly isolated
            list_a = client.get("/api/platform/subscriptions", headers=hdrs_a)
            assert list_a.status_code == 200, list_a.text
            plans_a = list_a.json()["data"]["plans"]
            assert any(str(p["id"]) == plan_a_id for p in plans_a)

            list_b = client.get("/api/platform/subscriptions", headers=hdrs_b)
            assert list_b.status_code == 200, list_b.text
            plans_b = list_b.json()["data"]["plans"]
            assert not any(str(p["id"]) == plan_a_id for p in plans_b), "Partner B leaked Partner A plan!"

            # Partner B cannot modify/clone/delete Partner A's plan
            assert client.patch(f"/api/platform/subscriptions/plans/{plan_a_id}/status", headers=hdrs_b, json={"is_active": False}).status_code in (403, 404)
            assert client.post(f"/api/platform/subscriptions/plans/{plan_a_id}/clone", headers=hdrs_b, json={}).status_code in (403, 404)
            assert client.delete(f"/api/platform/subscriptions/plans/{plan_a_id}", headers=hdrs_b).status_code in (403, 404)

            # Partner A can clone, toggle, update to Professional Server, and delete cloned plan
            cl = client.post(f"/api/platform/subscriptions/plans/{plan_a_id}/clone", headers=hdrs_a, json={})
            assert cl.status_code == 200, cl.text
            cl_data = cl.json()["data"]
            cl_plan = cl_data.get("plan") or cl_data
            clone_id = str(cl_data.get("plan_id") or cl_plan["id"])
            created_plan_ids.append(clone_id)

            tg = client.patch(f"/api/platform/subscriptions/plans/{clone_id}/status", headers=hdrs_a, json={"is_active": False})
            assert tg.status_code == 200, tg.text

            up = client.post(
                "/api/platform/subscriptions/plans",
                headers=hdrs_a,
                json={
                    "plan_id": clone_id,
                    "name": f"Pro Server Campus {suffix}",
                    "code": cl_plan.get("code") or f"clone_{suffix}",
                    "price_per_user_per_day": 1.8,
                    "max_users": 600,
                    "server_type": "professional",
                    "server_size_gb": 120,
                    "ai_enabled": False,
                    "ai_token_limit": 0,
                },
            )
            assert up.status_code == 200, up.text
            up_plan = up.json()["data"].get("plan") or up.json()["data"]
            assert up_plan["server_type"] == "professional"
            assert int(up_plan["server_size_gb"]) == 120

            dl = client.delete(f"/api/platform/subscriptions/plans/{clone_id}", headers=hdrs_a)
            assert dl.status_code == 200, dl.text
            created_plan_ids.remove(clone_id)
    finally:
        for pid in created_plan_ids:
            exec_sql_sync("DELETE FROM public.subscription_plan_features WHERE plan_id = %s::uuid;", (pid,), fetch=False)
            exec_sql_sync("DELETE FROM public.subscription_plans WHERE id = %s::uuid;", (pid,), fetch=False)
        for uid in (u_a, u_b):
            if uid:
                exec_sql_sync("DELETE FROM public.platform_user_roles WHERE platform_user_id = %s::uuid;", (uid,), fetch=False)
                exec_sql_sync("DELETE FROM public.platform_users WHERE id = %s::uuid;", (uid,), fetch=False)
                exec_sql_sync("DELETE FROM auth.users WHERE id = %s::uuid;", (uid,), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_role_permissions WHERE role_id = %s::uuid;", (role_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_roles WHERE id = %s::uuid;", (role_id,), fetch=False)


def test_defect4_5_6_partner_contact_and_live_chat_no_500():
    suffix = secrets.token_hex(4).lower()
    partner_id = str(uuid.uuid4())
    visitor_email = f"abp_vis_{suffix}@example.com"
    conv_id = None
    enq_ref = None

    try:
        with TestClient(app) as client:
            # Defect 4: Contact form enquiry submission for partner portal (institute_id=None, partner_id set)
            c_res = client.post(
                "/api/contact/public/submit",
                json={
                    "partner_id": partner_id,
                    "full_name": f"Prospect {suffix}",
                    "email": visitor_email,
                    "mobile_number": "+919876543210",
                    "category_code": "GENERAL",
                    "subject": "Partner Inquiry Test",
                    "message": "Interested in deploying ERP for 300 users.",
                },
            )
            assert c_res.status_code == 200, c_res.text
            enq_ref = (c_res.json().get("data") or c_res.json()).get("reference_number")
            assert enq_ref, c_res.text

            # Defect 5: Start live chat conversation for partner portal & send message (no v_sch crash)
            st = client.post(
                "/api/live-chat/public/conversations",
                json={
                    "partner_id": partner_id,
                    "full_name": f"Chat Visitor {suffix}",
                    "email": visitor_email,
                    "source_page": "/help-center",
                },
            )
            assert st.status_code == 200, st.text
            conv_id = st.json()["conversation"]["id"]
            sess_tok = st.json().get("session_token") or st.json()["conversation"].get("session_token")

            msg_res = client.post(
                f"/api/live-chat/public/conversations/{conv_id}/messages",
                json={
                    "session_token": sess_tok,
                    "message_text": "Hello, what plans do you offer for schools?",
                },
            )
            assert msg_res.status_code == 200, msg_res.text
            assert msg_res.json().get("success") is True

            # Defect 6: Request Real Agent handover on partner portal (no v_sch / null institute crash)
            ho_res = client.post(
                f"/api/live-chat/public/conversations/{conv_id}/handover",
                json={
                    "session_token": sess_tok,
                    "full_name": f"Chat Visitor {suffix}",
                    "email": visitor_email,
                },
            )
            assert ho_res.status_code == 200, ho_res.text
            assert ho_res.json().get("success") is True
    finally:
        if conv_id:
            exec_sql_sync("DELETE FROM public.live_chat_messages WHERE conversation_id = %s::uuid;", (conv_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.live_chat_assignment_history WHERE conversation_id = %s::uuid;", (conv_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.live_chat_conversations WHERE id = %s::uuid;", (conv_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.live_chat_visitors WHERE partner_id = %s::uuid;", (partner_id,), fetch=False)
        if enq_ref:
            exec_sql_sync("DELETE FROM public.contact_queries WHERE reference_number = %s;", (enq_ref,), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_notifications WHERE partner_id = %s::uuid;", (partner_id,), fetch=False)


def test_defect7_public_modules_returns_all_db_modules():
    with TestClient(app) as client:
        res = client.get("/api/public/modules")
        assert res.status_code == 200, res.text
        body = res.json()
        assert body.get("success") is True
        data = body.get("data") or {}
        db_mods = data.get("db_modules") or []
        assert len(db_mods) >= 20, f"Expected all ~51 modules in data.db_modules, got {len(db_mods)}"


def test_defect9_public_institute_self_onboard_and_trial_and_paid(monkeypatch):
    suffix = secrets.token_hex(4).lower()
    partner_id = str(uuid.uuid4())
    admin_email_paid = f"onb_paid_{suffix}@example.com"
    admin_email_trial = f"onb_trial_{suffix}@example.com"
    plan_code = f"pub_pro_{suffix}"
    plan_id = None
    created_inst_ids: list[str] = []
    created_user_ids: list[str] = []

    class _FakeResp:
        def __init__(self, uid: str, email: str):
            self.status_code = 200
            self.text = "{}"
            self._uid = uid
            self._email = email

        def json(self):
            return {"id": self._uid, "user": {"id": self._uid, "email": self._email}}

    _real_async_client = httpx.AsyncClient

    class _FakeHttpxClient:
        def __init__(self, *a, **kw):
            self._inner = _real_async_client(*a, **kw)
            self.is_closed = False

        async def __aenter__(self):
            await self._inner.__aenter__()
            return self

        async def __aexit__(self, *a):
            self.is_closed = True
            return await self._inner.__aexit__(*a)

        async def post(self, url, **kwargs):
            if "/auth/v1/admin/users" in str(url):
                uid = str(uuid.uuid4())
                created_user_ids.append(uid)
                payload = kwargs.get("json") or {}
                return _FakeResp(uid, payload.get("email", ""))
            return await self._inner.post(url, **kwargs)

        async def get(self, url, **kwargs):
            return await self._inner.get(url, **kwargs)

        async def delete(self, url, **kwargs):
            if "/auth/v1/admin/users" in str(url):
                return _FakeResp("", "")
            return await self._inner.delete(url, **kwargs)

    monkeypatch.setattr("httpx.AsyncClient", _FakeHttpxClient)

    import hashlib
    import hmac
    import json as _json
    import re
    captured_otps: dict[str, str] = {}

    class _FakeEmailSvc:
        def send_email(self, to_email: str, subject: str, html_content: str, **_kw):
            m = re.search(r"OTP[^0-9]*(\d{6})\b", html_content)
            if m:
                captured_otps[to_email.lower()] = m.group(1)
            return True

    monkeypatch.setattr("app.services.email_service.get_email_service", lambda: _FakeEmailSvc())
    monkeypatch.setenv("RAZORPAY_WEBHOOK_SECRET", f"whsec_edu_{suffix}")

    def _verify_email(client: TestClient, target_email: str) -> str:
        s_res = client.post(
            "/api/public/institutes/send-otp",
            json={"email": target_email, "partner_id": partner_id},
        )
        assert s_res.status_code == 200, s_res.text
        otp = captured_otps[target_email.lower()]
        v_res = client.post(
            "/api/public/institutes/verify-otp",
            json={"email": target_email, "otp_code": otp, "partner_id": partner_id},
        )
        assert v_res.status_code == 200, v_res.text
        return v_res.json()["data"]["otp_verification_token"]

    try:
        # Seed a partner-scoped public plan
        res_p = exec_one_sync(
            """
            INSERT INTO public.subscription_plans (
                partner_id, name, code, plan_type, description, currency,
                price_per_user_per_day, price_per_month, price_per_year,
                max_users, max_students, max_teachers, max_storage_mb,
                server_type, server_size_gb, server_spec, ai_enabled, ai_token_limit,
                trial_days, grace_period_days, is_active
            ) VALUES (
                %s::uuid, %s, %s, 'erp', 'Public Onboarding Tier', 'INR',
                2.0, 0, 146000,
                250, 250, 25, 102400,
                'professional', 100, 'Pro Cluster', TRUE, 1000000,
                14, 7, TRUE
            ) RETURNING id::text AS id;
            """,
            (partner_id, f"Public Pro {suffix}", plan_code),
        )
        plan_id = res_p["id"]

        with TestClient(app) as client:
            # 1. Public plans endpoint returns partner-scoped plan with new fields
            pl = client.get(f"/api/public/plans?partner_id={partner_id}")
            assert pl.status_code == 200, pl.text
            plans = pl.json()["data"]["plans"]
            assert any(p["code"] == plan_code and float(p["price_per_user_per_day"]) == 2.0 for p in plans), plans

            # 2. Check availability endpoint
            av = client.get(
                f"/api/public/institutes/check-availability?name=Apex+Public+{suffix}&admin_email={admin_email_paid}&subdomain=apex-{suffix}.edushamiit.in"
            )
            assert av.status_code == 200, av.text
            assert av.json()["data"]["email_available"] is True
            assert av.json()["data"]["name_available"] is True

            # 2b. Gap 1: Unverified /api/public/institutes/onboard MUST fail closed (403)
            unverified = client.post(
                "/api/public/institutes/onboard",
                json={
                    "partner_id": partner_id,
                    "full_name": "Unverified Admin",
                    "email": admin_email_paid,
                    "password": "StrongPassword@123",
                    "institute_name": f"Apex Public Academy {suffix}",
                    "institute_address": "Sector 18 Noida",
                    "institute_phone": "+919811223300",
                    "plan_code": plan_code,
                    "max_users": 200,
                    "billing_cycle": "yearly",
                },
            )
            assert unverified.status_code == 403, unverified.text

            # 2c. Validate coupon EDU10
            cp = client.post(
                "/api/public/coupons/validate",
                json={"coupon_code": "EDU10", "plan_code": plan_code, "subtotal": 146000, "partner_id": partner_id},
            )
            assert cp.status_code == 200 and cp.json()["data"]["valid"] is True, cp.text
            assert float(cp.json()["data"]["discount_applied"]) > 0

            # 3. Verify Email OTP & submit Public Paid Onboarding -> must start as pending_activation with GST & coupon
            tok_paid = _verify_email(client, admin_email_paid)
            onb = client.post(
                "/api/public/institutes/onboard",
                json={
                    "partner_id": partner_id,
                    "full_name": f"Principal Paid {suffix}",
                    "email": admin_email_paid,
                    "otp_verification_token": tok_paid,
                    "password": "StrongPassword@123",
                    "phone": "+919811223344",
                    "institute_name": f"Apex Public Academy {suffix}",
                    "institute_address": "Sector 18 Noida",
                    "institute_phone": "+919811223300",
                    "board": "CBSE",
                    "institute_type": "School",
                    "custom_domain": f"apex-{suffix}.edushamiit.in",
                    "plan_code": plan_code,
                    "max_users": 200,
                    "billing_cycle": "yearly",
                    "coupon_code": "EDU10",
                    "payment_method": "razorpay",
                },
            )
            assert onb.status_code == 200, onb.text
            odata = onb.json()["data"]
            inst_id = odata["institute_id"]
            created_inst_ids.append(inst_id)
            assert odata["status"] == "pending_activation", odata
            assert odata["payment_required"] is True, odata
            assert float(odata["discount_amount"]) > 0, odata
            assert float(odata["tax_amount"]) > 0, odata
            assert odata.get("invoice_id"), odata

            # Verify signed Razorpay webhook activates pending_activation -> active idempotently
            wh_body = _json.dumps({
                "event_id": f"evt_edu_{suffix}",
                "event": "payment.captured",
                "payload": {
                    "payment": {
                        "entity": {
                            "id": f"pay_rzp_{suffix}",
                            "order_id": f"ord_rzp_{suffix}",
                            "amount": int(round(float(odata["total_amount"]) * 100)),
                            "notes": {"institute_id": inst_id, "invoice_id": odata["invoice_id"]},
                        }
                    }
                },
            }).encode()
            wh_sig = hmac.new(f"whsec_edu_{suffix}".encode(), wh_body, hashlib.sha256).hexdigest()
            wh_res = client.post(
                "/api/platform/billing/webhooks/razorpay",
                content=wh_body,
                headers={"X-Razorpay-Signature": wh_sig, "Content-Type": "application/json"},
            )
            assert wh_res.status_code == 200, wh_res.text
            sub_after = exec_one_sync(
                "SELECT status FROM public.institute_subscriptions WHERE institute_id = %s::uuid;",
                (inst_id,),
            )
            assert sub_after and sub_after["status"] == "active", sub_after

            # Duplicate admin email MUST fail closed (409)
            dup = client.post(
                "/api/public/institutes/onboard",
                json={
                    "partner_id": partner_id,
                    "full_name": "Dup",
                    "email": admin_email_paid,
                    "otp_verification_token": tok_paid,
                    "password": "StrongPassword@123",
                    "institute_name": f"Another Academy {suffix}",
                    "institute_address": "Delhi",
                    "institute_phone": "+919811223399",
                    "plan_code": plan_code,
                    "max_users": 100,
                    "billing_cycle": "trial",
                },
            )
            assert dup.status_code == 409, dup.text

            # 4. Complete Trial Onboarding with verified OTP -> active trial immediately
            tok_trial = _verify_email(client, admin_email_trial)
            tr = client.post(
                "/api/public/institutes/onboard",
                json={
                    "partner_id": partner_id,
                    "full_name": f"Principal Trial {suffix}",
                    "email": admin_email_trial,
                    "otp_verification_token": tok_trial,
                    "password": "StrongPassword@123",
                    "phone": "+919811223355",
                    "institute_name": f"Trial Academy {suffix}",
                    "institute_address": "Pune",
                    "institute_phone": "+919811223366",
                    "board": "ICSE",
                    "plan_code": plan_code,
                    "max_users": 100,
                    "billing_cycle": "trial",
                    "payment_method": "trial",
                },
            )
            assert tr.status_code == 200, tr.text
            assert tr.json()["data"]["status"] == "trial"
            created_inst_ids.append(tr.json()["data"]["institute_id"])
    finally:
        for iid in created_inst_ids:
            exec_sql_sync(
                """
                SET LOCAL session_replication_role = replica;
                DELETE FROM public.subscription_coupon_redemptions WHERE institute_id = %s::uuid;
                DELETE FROM public.payments WHERE institute_id = %s::uuid;
                DELETE FROM public.agreement_acceptances WHERE institute_id = %s::uuid;
                DELETE FROM public.events WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_admin_invitations WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_domains WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_storage_usage WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_feature_overrides WHERE institute_id = %s::uuid;
                DELETE FROM public.subscription_events WHERE institute_id = %s::uuid;
                DELETE FROM public.subscription_payments WHERE institute_id = %s::uuid;
                DELETE FROM public.subscription_invoices WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_subscriptions WHERE institute_id = %s::uuid;
                DELETE FROM public.audit_logs WHERE institute_id = %s::uuid;
                DELETE FROM public.lookup_values WHERE institute_id = %s::uuid;
                DELETE FROM public.lookup_keys WHERE institute_id = %s::uuid;
                DELETE FROM public.profiles WHERE institute_id = %s::uuid;
                DELETE FROM public.institutes WHERE id = %s::uuid;
                SET LOCAL session_replication_role = DEFAULT;
                """,
                tuple([iid] * 17),
                fetch=False,
            )
        for uid in created_user_ids:
            exec_sql_sync("DELETE FROM public.profiles WHERE id = %s::uuid;", (uid,), fetch=False)
        for em in (admin_email_paid, admin_email_trial):
            exec_sql_sync("DELETE FROM public.public_onboarding_otp_challenges WHERE LOWER(email) = LOWER(%s);", (em,), fetch=False)
        if plan_id:
            exec_sql_sync("DELETE FROM public.subscription_plans WHERE id = %s::uuid;", (plan_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_notifications WHERE partner_id = %s::uuid;", (partner_id,), fetch=False)


def test_critic_gaps_ai_storage_quotas_partner_cap_metering_livechat_alerts():
    suffix = secrets.token_hex(4).lower()
    partner_id = str(uuid.uuid4())
    role_id = str(uuid.uuid4())
    user_id = None
    inst1_id = None
    conv_id = None
    rule_id = None
    alert_id = None

    try:
        # 1. Gap 3: Sync partner with max_institutes_quota=1 via fn_sync_partner_tenant_state
        sync_res = exec_one_sync(
            "SELECT public.fn_sync_partner_tenant_state(%s::jsonb) AS res;",
            (_json_dumps_str := __import__("json").dumps({
                "partner_id": partner_id,
                "company_name": f"Quota Partner {suffix}",
                "partner_code": f"QP_{suffix.upper()}",
                "status": "active",
                "owner_email": f"qp_{suffix}@example.com",
                "max_institutes_quota": 1,
                "max_students_quota": 2000,
                "plan_code": "edushamiit_starter",
            }),),
        )["res"]
        assert sync_res["success"] is True and int(sync_res["max_institutes_quota"]) == 1

        # Create partner admin role & user + institute #1
        exec_sql_sync(
            """
            INSERT INTO public.platform_roles (id, code, name, display_name, description, is_system_role, is_active, role_type)
            VALUES (%s::uuid, %s, %s, %s, 'Quota critic test', FALSE, TRUE, 'partner');
            INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect)
            SELECT %s::uuid, id, permission_key, 'allow'
            FROM public.platform_permissions
            WHERE permission_key IN (
                'platform.subscriptions.read','platform.subscriptions.view','platform.subscriptions.manage',
                'platform.institutes.create','platform.institutes.view'
            )
            ON CONFLICT DO NOTHING;
            """,
            (role_id, f"TEMP_CRT_{suffix.upper()}", f"Temp CRT {suffix}", f"Temp CRT {suffix}", role_id),
            fetch=False,
        )
        user_id, hdrs = _create_partner_admin_fixture(partner_id, role_id, f"crt_{suffix}")

        reg1 = exec_one_sync(
            """
            SELECT public.fn_platform_register_institute_and_invite(
                %s, %s, 'Addr', '+919999999999', %s, 'CBSE', 'Owner 1', %s, '+919999999999',
                'premium', 'trial', NULL, '{}'::jsonb, '{}'::jsonb, '[]'::jsonb,
                'tok1', %s::uuid, %s::uuid, FALSE
            ) AS res;
            """,
            (
                f"Quota Inst 1 {suffix}",
                f"QI1_{suffix.upper()}",
                f"qi1_{suffix}@example.com",
                f"qi1_{suffix}@example.com",
                user_id,
                partner_id,
            ),
        )["res"]
        assert reg1["success"] is True, reg1
        inst1_id = reg1["institute_id"]

        # Attempt institute #2 -> MUST block because max_institutes_quota=1
        reg2 = exec_one_sync(
            """
            SELECT public.fn_platform_register_institute_and_invite(
                %s, %s, 'Addr', '+919999999999', %s, 'CBSE', 'Owner 2', %s, '+919999999999',
                'premium', 'trial', NULL, '{}'::jsonb, '{}'::jsonb, '[]'::jsonb,
                'tok2', %s::uuid, %s::uuid, FALSE
            ) AS res;
            """,
            (
                f"Quota Inst 2 {suffix}",
                f"QI2_{suffix.upper()}",
                f"qi2_{suffix}@example.com",
                f"qi2_{suffix}@example.com",
                user_id,
                partner_id,
            ),
        )["res"]
        assert reg2["success"] is False and reg2["status_code"] == 403, reg2

        # 2. Gap 2: Verify Storage & AI Token Quota runtime checks block over-quota usage
        import asyncio
        from fastapi import HTTPException
        from app.services.subscription_service import ensure_ai_quota_available, ensure_quota_available

        exec_sql_sync(
            "UPDATE public.institute_storage_usage SET file_storage_mb = 512000 WHERE institute_id = %s::uuid;",
            (inst1_id,),
            fetch=False,
        )
        blocked_storage = False
        try:
            asyncio.run(ensure_quota_available(inst1_id, "limit.max_storage_mb", 5.0))
        except HTTPException as exc:
            blocked_storage = exc.status_code == 403
        assert blocked_storage, "Over-limit storage upload MUST raise HTTP 403"

        exec_sql_sync(
            """
            INSERT INTO public.profiles (id, institute_id, user_id, full_name, email, role, status)
            VALUES (%s::uuid, %s::uuid, %s, 'Test User', %s, 'admin', 'Active')
            ON CONFLICT (id) DO NOTHING;
            INSERT INTO public.ai_usage_logs (
                id, institute_id, user_id, session_id, provider, model, prompt_tokens, completion_tokens, total_tokens, status
            ) VALUES (
                gen_random_uuid(), %s::uuid, %s::uuid, gen_random_uuid(), 'google', 'gemini-2.5-flash', 999900, 200, 1000100, 'success'
            );
            """,
            (user_id, inst1_id, f"U-{suffix}", f"ai_u_{suffix}@example.com", inst1_id, user_id),
            fetch=False,
        )
        blocked_ai = False
        try:
            asyncio.run(ensure_ai_quota_available(inst1_id, estimated_tokens=500))
        except HTTPException as exc:
            blocked_ai = exc.status_code == 403
        assert blocked_ai, "Over-limit AI token usage MUST raise HTTP 403"

        # 3. Gap 7: Daily metering & expired-trial -> grace_period transition
        exec_sql_sync(
            "UPDATE public.institute_subscriptions SET status = 'trial', trial_ends_at = NOW() - INTERVAL '1 hour' WHERE institute_id = %s::uuid;",
            (inst1_id,),
            fetch=False,
        )
        meter_res = exec_one_sync("SELECT public.fn_platform_run_subscription_metering_and_dunning() AS res;")["res"]
        assert meter_res["success"] is True and int(meter_res["moved_to_grace"]) >= 1, meter_res

        # 4. Gap 8: Partner-level Live Chat automation rule matches visitor message on partner portal (institute_id=NULL)
        saved_rule = exec_one_sync(
            """
            SELECT public.fn_lc_admin_save_automation_rule(
                NULL, %s::uuid, %s::jsonb, %s::uuid
            ) AS res;
            """,
            (
                user_id,
                __import__("json").dumps({
                    "rule_name": f"Partner Discount Bot {suffix}",
                    "trigger_event": "ON_VISITOR_MESSAGE",
                    "condition_json": {"keywords": [f"coupon_{suffix}"]},
                    "action_json": {"quick_action_label": "Apply Promo", "quick_action_route": "/get-started"},
                    "execution_order": 5,
                    "is_active": True,
                }),
                partner_id,
            ),
        )["res"]
        rule_id = saved_rule["id"]

        with TestClient(app) as client:
            # Coupons CRUD API test
            c_get = client.get("/api/platform/subscriptions/coupons", headers=hdrs)
            assert c_get.status_code == 200, c_get.text

            # Live Chat visitor message matching partner automation rule
            st = client.post(
                "/api/live-chat/public/conversations",
                json={"partner_id": partner_id, "full_name": "Vis", "email": f"lc_{suffix}@example.com", "source_page": "/"},
            )
            assert st.status_code == 200, st.text
            conv_id = st.json()["conversation"]["id"]
            tok = st.json().get("session_token") or st.json()["conversation"]["session_token"]
            m_res = client.post(
                f"/api/live-chat/public/conversations/{conv_id}/messages",
                json={"session_token": tok, "message_text": f"Can I use coupon_{suffix}?"},
            )
            assert m_res.status_code == 200, m_res.text
            logs = exec_sql_sync(
                "SELECT id::text FROM public.live_chat_automation_logs WHERE conversation_id = %s::uuid;",
                (conv_id,),
            )
            assert len(logs) >= 1, "Partner live chat automation rule MUST fire and log execution"
    finally:
        if conv_id:
            exec_sql_sync("DELETE FROM public.live_chat_automation_logs WHERE conversation_id = %s::uuid;", (conv_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.live_chat_messages WHERE conversation_id = %s::uuid;", (conv_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.live_chat_assignment_history WHERE conversation_id = %s::uuid;", (conv_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.live_chat_conversations WHERE id = %s::uuid;", (conv_id,), fetch=False)
        if rule_id:
            exec_sql_sync("DELETE FROM public.live_chat_automation_rules WHERE id = %s::uuid;", (rule_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.live_chat_visitors WHERE partner_id = %s::uuid;", (partner_id,), fetch=False)
        if inst1_id:
            exec_sql_sync(
                """
                SET LOCAL session_replication_role = replica;
                DELETE FROM public.subscription_daily_metering WHERE institute_id = %s::uuid;
                DELETE FROM public.notifications WHERE institute_id = %s::uuid;
                DELETE FROM public.ai_usage_logs WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_mail_subscriptions WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_admin_invitations WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_domains WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_storage_usage WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_feature_overrides WHERE institute_id = %s::uuid;
                DELETE FROM public.subscription_events WHERE institute_id = %s::uuid;
                DELETE FROM public.subscription_invoices WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_subscriptions WHERE institute_id = %s::uuid;
                DELETE FROM public.institutes WHERE id = %s::uuid;
                SET LOCAL session_replication_role = DEFAULT;
                """,
                tuple([inst1_id] * 12),
                fetch=False,
            )
        if user_id:
            exec_sql_sync("DELETE FROM public.platform_user_roles WHERE platform_user_id = %s::uuid;", (user_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.platform_users WHERE id = %s::uuid;", (user_id,), fetch=False)
            exec_sql_sync("DELETE FROM auth.users WHERE id = %s::uuid;", (user_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_role_permissions WHERE role_id = %s::uuid;", (role_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_roles WHERE id = %s::uuid;", (role_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.federated_partners WHERE id = %s::uuid;", (partner_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_notifications WHERE partner_id = %s::uuid;", (partner_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.notifications WHERE partner_id = %s::uuid;", (partner_id,), fetch=False)
