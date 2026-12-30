"""
Comprehensive E2E Verification for EduSHAMIIT Bug Fixes:
  1. Institute Registration Pending-Activation Lifecycle + Clickable Domain Invite URL
  2. Partner/Corporate Space Booking Lookups (CORPORATE_BOOKING_PURPOSE & CORPORATE_ORGANIZER_ROLE)
  3. My Profile Empty Default Demographics (zero auto-populated 01/01/1990 / Prefer not to say / O+ / Indian / General)
  4. LiveKit / Live Classes WebSocket + Heartbeat Session-Ended Propagation + DB Cleanup
"""

from __future__ import annotations

import os
import secrets
import sys
import unittest
import uuid
from datetime import datetime, timedelta, timezone

BACKEND_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)

os.environ.setdefault("TESTING", "1")

from fastapi.testclient import TestClient
from jose import jwt

from app.config import settings
from app.main import app
from app.services.db_pool import exec_one_sync, exec_sql_sync


def _mint_jwt(sub: str, email: str, role: str = "authenticated", extra: dict | None = None) -> str:
    now = datetime.now(timezone.utc)
    payload = {
        "sub": sub,
        "email": email,
        "role": role,
        "aud": "authenticated",
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(hours=1)).timestamp()),
        **(extra or {}),
    }
    secret = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
    return jwt.encode(payload, secret, algorithm="HS256")


class TestEduBugFixesComprehensiveE2E(unittest.TestCase):
    def setUp(self) -> None:
        self.tag = secrets.token_hex(4)
        self.partner_id = str(uuid.uuid4())
        self.platform_uid = str(uuid.uuid4())
        self.platform_email = f"__e2e_partner_{self.tag}@shamiit.test"
        self.partner_domain = f"partner-{self.tag}.shamiit-test.example"
        self.created_institute_ids: list[str] = []
        self.created_auth_uids: list[str] = []
        self.created_session_ids: list[str] = []

        # Create ephemeral auth.users + partner + platform_user with institute registration permissions
        exec_sql_sync(
            """
            INSERT INTO auth.users (
                id, instance_id, aud, role, email, encrypted_password,
                email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                created_at, updated_at, is_sso_user, confirmation_token, email_change,
                email_change_token_new, recovery_token
            )
            VALUES (
                %s::uuid, '00000000-0000-0000-0000-000000000000',
                'authenticated', 'authenticated', %s, crypt('Pass#1234', gen_salt('bf')),
                NOW(), '{"provider":"email","providers":["email"]}'::jsonb,
                '{"full_name":"E2E Partner Admin"}'::jsonb,
                NOW(), NOW(), FALSE, '', '', '', ''
            ) ON CONFLICT (id) DO NOTHING;
            """,
            (self.platform_uid, self.platform_email),
            fetch=False,
        )
        exec_sql_sync(
            """
            INSERT INTO public.federated_partners (id, partner_code, company_name, owner_name, owner_email, primary_domain, status)
            VALUES (%s::uuid, %s, %s, %s, %s, %s, 'active')
            ON CONFLICT (id) DO NOTHING;
            """,
            (self.partner_id, f"PTR-{self.tag.upper()}", f"E2E Partner {self.tag}", "E2E Owner", self.platform_email, self.partner_domain),
            fetch=False,
        )
        exec_sql_sync(
            """
            INSERT INTO public.platform_users (id, email, full_name, status, is_platform_owner, all_institutes_scope, partner_id)
            VALUES (%s::uuid, %s, %s, 'active', TRUE, TRUE, %s::uuid)
            ON CONFLICT (id) DO UPDATE SET deleted_at = NULL, partner_id = EXCLUDED.partner_id;
            """,
            (self.platform_uid, self.platform_email, f"E2E Partner Admin {self.tag}", self.partner_id),
            fetch=False,
        )
        self.platform_token = _mint_jwt(self.platform_uid, self.platform_email)
        self.platform_hdrs = {
            "Authorization": f"Bearer {self.platform_token}",
            "Host": self.partner_domain,
        }

    def tearDown(self) -> None:
        for sid in self.created_session_ids:
            try:
                exec_sql_sync("DELETE FROM public.live_classes WHERE id = %s::uuid;", (sid,), fetch=False)
            except Exception:
                pass
        for iid in self.created_institute_ids:
            try:
                exec_sql_sync("DELETE FROM public.institute_admin_invitations WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.institute_domains WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.subscription_events WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.institute_subscriptions WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.profiles WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.institutes WHERE id = %s::uuid;", (iid,), fetch=False)
            except Exception:
                pass
        for uid in self.created_auth_uids:
            try:
                exec_sql_sync("DELETE FROM auth.users WHERE id = %s::uuid;", (uid,), fetch=False)
            except Exception:
                pass
        try:
            exec_sql_sync("DELETE FROM public.platform_users WHERE id = %s::uuid;", (self.platform_uid,), fetch=False)
            exec_sql_sync("DELETE FROM public.federated_partners WHERE id = %s::uuid;", (self.partner_id,), fetch=False)
            exec_sql_sync("DELETE FROM auth.users WHERE id = %s::uuid;", (self.platform_uid,), fetch=False)
        except Exception:
            pass

    def test_01_institute_pending_activation_and_clickable_domain_invite_link(self) -> None:
        sent_emails: list[dict] = []

        class _FakeEmailSvc:
            def send_email(self, *, to_email: str, subject: str, html_content: str, **kwargs):
                sent_emails.append({"to": to_email, "subject": subject, "html": html_content})
                return True

        inst_domain = f"achievers-{self.tag}.shamiit-test.example"
        admin_email = f"__e2e_inst_admin_{self.tag}@example.com"
        inst_name = f"E2E Achievers Public School {self.tag}"

        import app.platform.institutes as inst_mod
        orig_get_email = inst_mod.get_email_service
        inst_mod.get_email_service = lambda: _FakeEmailSvc()
        try:
            with TestClient(app) as client:
                reg = client.post(
                    "/api/platform/institutes/register",
                    headers=self.platform_hdrs,
                    json={
                        "name": inst_name,
                        "institute_code": f"ACH-{self.tag.upper()}",
                        "address": "Noida",
                        "phone": "+919800001122",
                        "institute_email": admin_email,
                        "board": "CBSE",
                        "admin_name": "Admin E2E",
                        "admin_email": admin_email,
                        "admin_phone": "+919800001122",
                        "plan_code": "premium",
                        "billing_cycle": "yearly",
                        "custom_domain": inst_domain,
                    },
                )
                self.assertEqual(reg.status_code, 200, reg.text)
                body = reg.json()["data"]
                iid = body["institute_id"]
                self.created_institute_ids.append(iid)
                raw_token = body["activation_token"]

                # 1. Must start as pending_activation (NOT active) with activated_at NULL
                self.assertEqual(body["status"], "pending_activation")
                expected_url = f"https://{inst_domain}/activate-institute-admin?token={raw_token}"
                self.assertEqual(body["activation_url"], expected_url)
                self.assertTrue(len(sent_emails) >= 1)
                self.assertIn(expected_url, sent_emails[-1]["html"])

                inst_row = exec_one_sync(
                    "SELECT subscription_status, activated_at FROM public.institutes WHERE id = %s::uuid;",
                    (iid,),
                )
                self.assertIsNotNone(inst_row)
                self.assertEqual(inst_row["subscription_status"], "pending_activation")
                self.assertIsNone(inst_row["activated_at"])

                # Directory list SP must report pending_activation before token use
                listed = exec_one_sync(
                    "SELECT public.fn_platform_list_institutes(%s, NULL, NULL, NULL, NULL, NULL, 'created_at', 'desc', 1, 20, %s::uuid, %s::uuid) AS res;",
                    (inst_name, self.platform_uid, self.partner_id),
                )
                items = ((listed or {}).get("res") or {}).get("items") or []
                self.assertEqual(len(items), 1)
                self.assertEqual(items[0]["status"], "pending_activation")

                # 2. Simulate admin accepting activation invitation -> status becomes active & activated_at is set
                import hashlib
                tok_hash = hashlib.sha256(raw_token.encode()).hexdigest()
                auth_uid = str(uuid.uuid4())
                self.created_auth_uids.append(auth_uid)
                exec_sql_sync(
                    """
                    INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, is_sso_user, confirmation_token, email_change, email_change_token_new, recovery_token)
                    VALUES (%s::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', %s, crypt('Pass#1234', gen_salt('bf')), NOW(), NOW(), NOW(), FALSE, '', '', '', '');
                    """,
                    (auth_uid, admin_email),
                    fetch=False,
                )
                acc = exec_one_sync(
                    "SELECT public.fn_platform_accept_institute_invitation(%s, %s::uuid, %s, %s) AS res;",
                    (tok_hash, auth_uid, "Activated Admin", "+919800001122"),
                )
                acc_res = (acc or {}).get("res") or {}
                self.assertTrue(acc_res.get("success"), acc_res)
                self.assertEqual(acc_res.get("status"), "active")

                inst_after = exec_one_sync(
                    "SELECT subscription_status, activated_at FROM public.institutes WHERE id = %s::uuid;",
                    (iid,),
                )
                self.assertEqual(inst_after["subscription_status"], "active")
                self.assertIsNotNone(inst_after["activated_at"])
        finally:
            inst_mod.get_email_service = orig_get_email

    def test_02_corporate_booking_lookups_and_empty_profile_defaults(self) -> None:
        # 1. Profile compatibility SP returns blank strings (never 01/01/1990 / Prefer not to say / O+ / Indian / General)
        prof_res = exec_one_sync(
            "SELECT public.fn_platform_compat_my_profile(%s::uuid) AS res;",
            (self.platform_uid,),
        )
        p = ((prof_res or {}).get("res") or {}).get("profile") or {}
        self.assertEqual(p.get("date_of_birth"), "")
        self.assertEqual(p.get("gender"), "")
        self.assertEqual(p.get("blood_group"), "")
        self.assertEqual(p.get("nationality"), "")
        self.assertEqual(p.get("category"), "")

        # 2. Corporate lookup resolution for Partner Portal (/platform/compat/lookups/code/...)
        with TestClient(app) as client:
            r1 = client.get("/api/platform/compat/lookups/code/CORPORATE_BOOKING_PURPOSE", headers=self.platform_hdrs)
            self.assertEqual(r1.status_code, 200, r1.text)
            vals1 = [v["label"] for v in (r1.json().get("values") or [])]
            self.assertIn("Conference", vals1)
            self.assertIn("Client Meeting", vals1)
            self.assertNotIn("Class / Lecture Instruction", vals1)

            r2 = client.get("/api/platform/compat/lookups/code/CORPORATE_ORGANIZER_ROLE", headers=self.platform_hdrs)
            self.assertEqual(r2.status_code, 200, r2.text)
            vals2 = [v["label"] for v in (r2.json().get("values") or [])]
            self.assertIn("Department Head", vals2)

    def test_03_live_class_heartbeat_and_ws_end_for_all(self) -> None:
        sid = str(uuid.uuid4())
        self.created_session_ids.append(sid)
        # Create an active ephemeral institute for foreign key safety
        inst_id = str(uuid.uuid4())
        self.created_institute_ids.append(inst_id)
        exec_sql_sync(
            "INSERT INTO public.institutes (id, name, institute_code, owner_email, subscription_status) VALUES (%s::uuid, %s, %s, %s, 'active');",
            (inst_id, f"E2E Live Inst {self.tag}", f"LIV-{self.tag.upper()}", f"live_{self.tag}@example.com"),
            fetch=False,
        )
        exec_sql_sync(
            "INSERT INTO public.profiles (id, institute_id, user_id, full_name, role, email, status) VALUES (%s::uuid, %s::uuid, %s, %s, 'admin', %s, 'Active');",
            (self.platform_uid, inst_id, f"E2E-{self.tag.upper()}", f"E2E Live Host {self.tag}", self.platform_email),
            fetch=False,
        )
        exec_sql_sync(
            """
            INSERT INTO public.live_classes (id, institute_id, teacher_id, title, scheduled_at, status, is_live, room_code, created_by)
            VALUES (%s::uuid, %s::uuid, %s::uuid, %s, NOW(), 'live', TRUE, %s, %s::uuid);
            """,
            (sid, inst_id, self.platform_uid, f"E2E Live {self.tag}", f"edu-{self.tag}-test", self.platform_uid),
            fetch=False,
        )

        hdrs = {
            "Authorization": f"Bearer {self.platform_token}",
            "X-Institute-Id": inst_id,
        }
        with TestClient(app) as client:
            with client.websocket_connect(f"/api/live-classes/{sid}/ws") as ws:
                hb1 = client.post(f"/api/live-classes/{sid}/heartbeat", headers=hdrs, json={})
                self.assertEqual(hb1.status_code, 200, hb1.text)
                self.assertFalse(hb1.json().get("session_ended"))

                end_resp = client.post(f"/api/live-classes/{sid}/end", headers=hdrs, json={})
                self.assertEqual(end_resp.status_code, 200, end_resp.text)
                self.assertTrue(end_resp.json().get("ended"))

                msg = ws.receive_json()
                self.assertEqual(msg.get("type"), "session_ended")
                self.assertEqual(msg.get("session_id"), sid)

            hb2 = client.post(f"/api/live-classes/{sid}/heartbeat", headers=hdrs, json={})
            self.assertEqual(hb2.status_code, 200, hb2.text)
            self.assertTrue(hb2.json().get("session_ended"))
