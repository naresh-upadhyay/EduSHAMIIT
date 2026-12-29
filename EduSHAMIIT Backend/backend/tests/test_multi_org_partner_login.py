"""
Regression tests for multi-org centralized partner authentication & isolation:
  1. sync_federated_partner_tenant accepts global root owners & multi-org partner users
     without HTTP 409 and preserves existing root/primary flags.
  2. fn_platform_resolve_identity keeps global root owner HQ scope even when linked
     in federated_partner_users.
  3. /api/platform/auth/login, /verify-mfa, /verify-login-otp, and /oauth/google/exchange
     auto-provision verified Master Central Identity users across all authorized partner
     domains while enforcing strict per-domain tenant isolation (403 on unauthorized orgs).
"""
from __future__ import annotations

import asyncio
import uuid
from unittest.mock import AsyncMock, patch

from fastapi.testclient import TestClient

from app.main import app
from app.services.db_pool import call_sp, exec_one, exec_sql
from app.services.master_hub_client import master_sync_secret
from app.services.supabase_client import get_supabase


def _run(coro):
    return asyncio.run(coro)


async def _cleanup_synthetic(partner_ids: list[str], emails: list[str], user_ids: list[str]):
    sb = get_supabase()
    for pid in partner_ids:
        await exec_sql(
            "DELETE FROM public.federated_partner_users WHERE partner_id = %s::uuid;",
            (pid,),
            fetch=False,
        )
        await exec_sql(
            "DELETE FROM public.federated_partners WHERE id = %s::uuid;",
            (pid,),
            fetch=False,
        )
    for email in emails:
        clean = email.strip().lower()
        rows = await exec_sql(
            "SELECT id::text FROM public.platform_users WHERE LOWER(email) = %s;",
            (clean,),
        )
        for r in rows or []:
            uid = str(r["id"])
            if uid != "00000000-0000-0000-0000-000000000001" and uid not in user_ids:
                user_ids.append(uid)
    for uid in user_ids:
        if uid == "00000000-0000-0000-0000-000000000001":
            continue
        await exec_sql(
            "DELETE FROM public.platform_admin_sessions WHERE platform_user_id = %s::uuid;",
            (uid,),
            fetch=False,
        )
        await exec_sql(
            "DELETE FROM public.platform_user_roles WHERE platform_user_id = %s::uuid;",
            (uid,),
            fetch=False,
        )
        await exec_sql(
            "DELETE FROM public.federated_partner_users WHERE platform_user_id = %s::uuid;",
            (uid,),
            fetch=False,
        )
        await exec_sql(
            "DELETE FROM public.platform_users WHERE id = %s::uuid;",
            (uid,),
            fetch=False,
        )
        try:
            await sb.auth().admin_delete_user(uid)
        except Exception:
            pass


def test_sync_partner_tenant_allows_root_owner_and_multi_org_user():
    tag = uuid.uuid4().hex[:8]
    partner_a = str(uuid.uuid4())
    partner_b = str(uuid.uuid4())
    multi_email = f"multiorg_{tag}@test.local"
    root_email = "shamiitltd@gmail.com"
    secret = master_sync_secret()
    assert secret, "MASTER_SYNC_SECRET / JWT_SECRET must be configured in container"

    client = TestClient(app)
    created_uids: list[str] = []
    try:
        # 1. Sync brand-new partner owner to Partner A
        r_a = client.post(
            "/api/public/sync-partner-tenant",
            headers={"X-Master-Sync-Secret": secret},
            json={
                "partner_id": partner_a,
                "company_name": f"MultiOrg A {tag}",
                "partner_code": f"MOA-{tag.upper()}",
                "status": "active",
                "custom_domain": f"moa-{tag}.test.local",
                "owner_email": multi_email,
                "owner_name": "Multi Org Owner",
            },
        )
        assert r_a.status_code == 200, r_a.text
        uid = r_a.json()["owner_user_id"]
        created_uids.append(uid)

        # 2. Sync the SAME partner owner to Partner B -> must NOT return 409!
        r_b = client.post(
            "/api/public/sync-partner-tenant",
            headers={"X-Master-Sync-Secret": secret},
            json={
                "partner_id": partner_b,
                "company_name": f"MultiOrg B {tag}",
                "partner_code": f"MOB-{tag.upper()}",
                "status": "active",
                "custom_domain": f"mob-{tag}.test.local",
                "owner_email": multi_email,
                "owner_name": "Multi Org Owner",
            },
        )
        assert r_b.status_code == 200, r_b.text
        assert r_b.json()["owner_user_id"] == uid
        assert r_b.json()["credentials_action"] == "linked_multi_org_owner"

        async def _verify_multi():
            fpu = await exec_sql(
                "SELECT partner_id::text FROM public.federated_partner_users WHERE platform_user_id = %s::uuid;",
                (uid,),
            )
            pids = {r["partner_id"] for r in fpu}
            assert {partner_a, partner_b}.issubset(pids), f"Expected both partners, got {pids}"
            pu = await exec_one(
                "SELECT partner_id::text, is_platform_owner, status FROM public.platform_users WHERE id = %s::uuid;",
                (uid,),
            )
            assert pu["partner_id"] == partner_a
            assert pu["status"] == "active"

        _run(_verify_multi())

        # 3. Sync global root platform owner into Partner B -> must NOT return 409 or downgrade root flags!
        r_root = client.post(
            "/api/public/sync-partner-tenant",
            headers={"X-Master-Sync-Secret": secret},
            json={
                "partner_id": partner_b,
                "company_name": f"MultiOrg B {tag}",
                "partner_code": f"MOB-{tag.upper()}",
                "status": "active",
                "custom_domain": f"mob-{tag}.test.local",
                "owner_email": root_email,
                "owner_name": "Root Owner",
            },
        )
        assert r_root.status_code == 200, r_root.text
        assert r_root.json()["credentials_action"] == "linked_root_owner"

        async def _verify_root():
            pu = await exec_one(
                "SELECT id::text, partner_id::text, is_platform_owner, all_institutes_scope, status FROM public.platform_users WHERE LOWER(email) = %s;",
                (root_email,),
            )
            assert pu["is_platform_owner"] is True
            assert pu["all_institutes_scope"] is True
            assert pu["partner_id"] is None
            assert pu["status"] == "active"
            ident = await call_sp("fn_platform_resolve_identity", "%s::UUID", (pu["id"],))
            assert ident["is_root_platform_owner"] is True
            assert ident["partner_id"] is None

        _run(_verify_root())
    finally:
        _run(_cleanup_synthetic([partner_a, partner_b], [multi_email], created_uids))


def test_central_login_auto_provisions_multi_org_and_enforces_domain_isolation():
    tag = uuid.uuid4().hex[:8]
    partner_a = str(uuid.uuid4())
    partner_b = str(uuid.uuid4())
    partner_c = str(uuid.uuid4())
    dom_a = f"ca-{tag}.test.local"
    dom_b = f"cb-{tag}.test.local"
    dom_c = f"cc-{tag}.test.local"
    email = f"central_mo_{tag}@test.local"
    client = TestClient(app)

    fake_central_ok = {
        "status_code": 200,
        "body": {
            "success": True,
            "data": {
                "access_token": "fake-central-jwt",
                "user": {
                    "email": email,
                    "full_name": "Central Multi Org",
                    "is_company_owner": False,
                    "is_platform_owner": False,
                    "org_type": "PARTNER",
                },
                "organization": {
                    "id": partner_b,
                    "org_id": partner_b,
                    "name": f"Central B {tag}",
                    "code": f"CB-{tag.upper()}",
                    "org_type": "PARTNER",
                    "primary_domain": dom_b,
                    "status": "active",
                },
                "memberships": [
                    {
                        "org_id": partner_a,
                        "org_name": f"Central A {tag}",
                        "org_code": f"CA-{tag.upper()}",
                        "org_type": "PARTNER",
                        "org_domain": dom_a,
                        "org_status": "active",
                        "role_code": "platform_owner",
                    },
                    {
                        "org_id": partner_b,
                        "org_name": f"Central B {tag}",
                        "org_code": f"CB-{tag.upper()}",
                        "org_type": "PARTNER",
                        "org_domain": dom_b,
                        "org_status": "active",
                        "role_code": "platform_owner",
                    },
                ],
            },
        },
    }

    def _fake_tenant_sync(host: str):
        mapping = {
            dom_a: {"is_partner_domain": True, "portal_type": "partner", "partner_id": partner_a, "institute_id": partner_a, "is_active": True, "subscription_status": "active", "matched": True},
            dom_b: {"is_partner_domain": True, "portal_type": "partner", "partner_id": partner_b, "institute_id": partner_b, "is_active": True, "subscription_status": "active", "matched": True},
            dom_c: {"is_partner_domain": True, "portal_type": "partner", "partner_id": partner_c, "institute_id": partner_c, "is_active": True, "subscription_status": "active", "matched": True},
        }
        return mapping.get((host or "").strip().lower())

    async def _fake_tenant_async(host: str):
        return _fake_tenant_sync(host)

    try:
        # Pre-register Partner C (unassigned to this user)
        _run(
            exec_sql(
                """
                INSERT INTO public.federated_partners (id, company_name, partner_code, status, primary_domain)
                VALUES (%s::uuid, %s, %s, 'active', %s);
                """,
                (partner_c, f"Central C {tag}", f"CC-{tag.upper()}", dom_c),
                fetch=False,
            )
        )

        # 1. Login on Partner B -> auto-provisions & returns scoped session
        with patch(
            "app.services.domain_service.resolve_tenant_by_host_sync",
            side_effect=_fake_tenant_sync,
        ), patch(
            "app.services.domain_service.resolve_tenant_by_host",
            side_effect=_fake_tenant_async,
        ):
            with patch("app.services.master_hub_client.proxy_central_identity_post", new=AsyncMock(return_value=fake_central_ok)):
                resp = client.post(
                    "/api/platform/auth/login",
                    headers={"X-Forwarded-Host": dom_b},
                    json={"email": email, "password": "ValidPassword123!"},
                )
            assert resp.status_code == 200, resp.text
            body = resp.json()
            assert body["auth_provider"] == "central_shamiit"
            token = body["data"]["token"]
            user = body["data"]["user"]
            assert user["partner_id"] == partner_b
            assert user["is_root_platform_owner"] is False
            assert user["all_institutes_scope"] is False

            # 2. Using Partner B token on Partner B host -> 200 OK
            me_b = client.get(
                "/api/platform/auth/me",
                headers={"Authorization": f"Bearer {token}", "X-Forwarded-Host": dom_b},
            )
            assert me_b.status_code == 200, me_b.text
            assert me_b.json()["data"]["partner_id"] == partner_b

            # 3. Using Partner B token on Partner A host (also a member!) -> 200 OK scoped to Partner A
            me_a = client.get(
                "/api/platform/auth/me",
                headers={"Authorization": f"Bearer {token}", "X-Forwarded-Host": dom_a},
            )
            assert me_a.status_code == 200, me_a.text
            assert me_a.json()["data"]["partner_id"] == partner_a

            # 4. Using token on Partner C host (NOT a member!) -> 403 Forbidden
            me_c = client.get(
                "/api/platform/auth/me",
                headers={"Authorization": f"Bearer {token}", "X-Forwarded-Host": dom_c},
            )
            assert me_c.status_code == 403, me_c.text

            # 5. Master returning 403 must never fall back to GoTrue 401
            fake_403 = {
                "status_code": 403,
                "body": {"detail": f"Access denied: Your account does not belong to Central C {tag} ({dom_c})."},
            }
            with patch("app.services.master_hub_client.proxy_central_identity_post", new=AsyncMock(return_value=fake_403)):
                r403 = client.post(
                    "/api/platform/auth/login",
                    headers={"X-Forwarded-Host": dom_c},
                    json={"email": email, "password": "ValidPassword123!"},
                )
            assert r403.status_code == 403, r403.text
    finally:
        _run(_cleanup_synthetic([partner_a, partner_b, partner_c], [email], []))


def test_central_mfa_otp_and_google_oauth_auto_provision():
    tag = uuid.uuid4().hex[:8]
    partner_b = str(uuid.uuid4())
    dom_b = f"mfa-{tag}.test.local"
    email = f"mfa_mo_{tag}@test.local"
    client = TestClient(app)

    central_payload = {
        "user": {"email": email, "full_name": "MFA Multi Org", "org_type": "PARTNER"},
        "organization": {
            "id": partner_b,
            "org_id": partner_b,
            "name": f"MFA Partner {tag}",
            "code": f"MP-{tag.upper()}",
            "org_type": "PARTNER",
            "primary_domain": dom_b,
            "status": "active",
        },
        "memberships": [
            {
                "org_id": partner_b,
                "org_name": f"MFA Partner {tag}",
                "org_code": f"MP-{tag.upper()}",
                "org_type": "PARTNER",
                "org_domain": dom_b,
                "org_status": "active",
                "role_code": "platform_owner",
            }
        ],
    }

    def _fake_tenant_sync(host: str):
        if (host or "").strip().lower() == dom_b:
            return {"is_partner_domain": True, "portal_type": "partner", "partner_id": partner_b, "institute_id": partner_b, "is_active": True, "subscription_status": "active", "matched": True}
        return None

    async def _fake_tenant_async(host: str):
        return _fake_tenant_sync(host)

    try:
        with patch(
            "app.services.domain_service.resolve_tenant_by_host_sync",
            side_effect=_fake_tenant_sync,
        ), patch(
            "app.services.domain_service.resolve_tenant_by_host",
            side_effect=_fake_tenant_async,
        ):
            # 1. /verify-mfa auto-provisions & scopes to Partner B
            with patch(
                "app.services.master_hub_client.proxy_central_identity_post",
                new=AsyncMock(return_value={"status_code": 200, "body": {"success": True, "data": central_payload}}),
            ):
                r_mfa = client.post(
                    "/api/platform/auth/verify-mfa",
                    headers={"X-Forwarded-Host": dom_b},
                    json={"mfa_token": "central-mfa-tok", "totp_code": "123456"},
                )
            assert r_mfa.status_code == 200, r_mfa.text
            assert r_mfa.json()["data"]["user"]["partner_id"] == partner_b
            assert r_mfa.json()["data"]["user"]["is_root_platform_owner"] is False

            # 2. /verify-login-otp passes through mfa_required cleanly
            with patch(
                "app.services.master_hub_client.proxy_central_identity_post",
                new=AsyncMock(
                    return_value={
                        "status_code": 200,
                        "body": {"success": True, "mfa_required": True, "mfa_token": "otp-mfa-tok", "data": {"email": email, "mfa_required": True, "mfa_token": "otp-mfa-tok"}},
                    }
                ),
            ):
                r_otp_mfa = client.post(
                    "/api/platform/auth/verify-login-otp",
                    headers={"X-Forwarded-Host": dom_b},
                    json={"identifier": email, "otp": "654321"},
                )
            assert r_otp_mfa.status_code == 200, r_otp_mfa.text
            assert r_otp_mfa.json()["mfa_required"] is True
            assert r_otp_mfa.json()["mfa_token"] == "otp-mfa-tok"

            # 3. /verify-login-otp succeeds with central 200 OK
            with patch(
                "app.services.master_hub_client.proxy_central_identity_post",
                new=AsyncMock(return_value={"status_code": 200, "body": {"success": True, "data": central_payload}}),
            ):
                r_otp = client.post(
                    "/api/platform/auth/verify-login-otp",
                    headers={"X-Forwarded-Host": dom_b},
                    json={"identifier": email, "otp": "654321"},
                )
            assert r_otp.status_code == 200, r_otp.text
            assert r_otp.json()["data"]["user"]["partner_id"] == partner_b

            # 4. /oauth/google/exchange denies unauthorized custom-domain Google user with 403
            with patch(
                "app.services.mfa_sync_service.verify_google_oauth_token",
                new=AsyncMock(return_value={"email": f"intruder_{tag}@test.local", "full_name": "Intruder"}),
            ), patch(
                "app.services.master_hub_client.proxy_central_identity_post",
                new=AsyncMock(
                    return_value={
                        "status_code": 200,
                        "body": {
                            "success": True,
                            "data": {
                                "is_custom_domain": True,
                                "is_unregistered_domain": False,
                                "memberships": [],
                            },
                        },
                    }
                ),
            ):
                r_deny = client.post(
                    "/api/platform/auth/oauth/google/exchange",
                    headers={"X-Forwarded-Host": dom_b},
                    json={"oauth_ticket": "tok"},
                )
            assert r_deny.status_code == 403, r_deny.text

            # 5. /oauth/google/exchange succeeds for authorized multi-org Google user
            with patch(
                "app.services.mfa_sync_service.verify_google_oauth_token",
                new=AsyncMock(return_value={"email": email, "full_name": "MFA Multi Org"}),
            ), patch(
                "app.services.master_hub_client.proxy_central_identity_post",
                new=AsyncMock(
                    return_value={
                        "status_code": 200,
                        "body": {
                            "success": True,
                            "data": {
                                "is_custom_domain": True,
                                "is_unregistered_domain": False,
                                "domain_organization": central_payload["organization"],
                                "primary_organization": central_payload["organization"],
                                "memberships": central_payload["memberships"],
                            },
                        },
                    }
                ),
            ):
                r_google = client.post(
                    "/api/platform/auth/oauth/google/exchange",
                    headers={"X-Forwarded-Host": dom_b},
                    json={"oauth_ticket": "tok"},
                )
            assert r_google.status_code == 200, r_google.text
            assert r_google.json()["data"]["user"]["partner_id"] == partner_b
    finally:
        _run(_cleanup_synthetic([partner_b], [email], []))
