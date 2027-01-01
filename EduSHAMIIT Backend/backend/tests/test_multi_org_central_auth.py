"""Regression tests for multi-tenant, multi-org, and centralized Master authentication."""

import asyncio
from fastapi.testclient import TestClient

from app.main import app


def test_platform_security_accepts_master_partner_and_master_scopes(monkeypatch):
    from app.core import platform_security as ps
    from app.services import master_hub_client as mhc

    partner_id = "11111111-1111-1111-1111-111111111111"
    local_uid = "22222222-2222-2222-2222-222222222222"

    def fake_decode(token: str):
        assert token == "central-partner-rs256"
        return {
            "sub": "99999999-9999-9999-9999-999999999999",
            "iss": "https://shamiit.com/api/identity",
            "email": "king@vinayak.com",
            "full_name": "Mr. King ji",
            "portal_scope": "partner",
            "org_id": partner_id,
            "org_type": "PARTNER",
            "is_company_owner": False,
            "exp": 9999999999,
        }

    async def fake_exec_one(sql, params=()):
        s = " ".join(sql.split())
        if "FROM public.platform_users" in s:
            return {
                "id": local_uid,
                "email": "king@vinayak.com",
                "full_name": "Mr. King ji",
                "partner_id": partner_id,
                "is_platform_owner": False,
                "all_institutes_scope": False,
                "status": "active",
            }
        return None

    async def fake_exec_sql(sql, params=(), fetch=True):
        s = " ".join(sql.split())
        if "FROM public.platform_users" in s:
            return [{"id": local_uid}]
        if "FROM public.federated_partner_users" in s:
            return [{"partner_id": partner_id}]
        if "FROM public.platform_roles" in s:
            return [{"code": "PARTNER_OWNER"}]
        return []

    async def fake_call_sp(fn_name, arg_fmt="", params=()):
        if fn_name == "fn_platform_verify_session_active":
            return {"valid": False}
        if fn_name == "fn_platform_resolve_identity":
            return {
                "is_platform_user": True,
                "is_platform_owner": True,
                "is_root_platform_owner": False,
                "partner_id": partner_id,
                "full_name": "Mr. King ji",
                "status": "active",
                "permissions": ["platform.dashboard.view"],
                "denied_permissions": [],
            }
        return {}

    monkeypatch.setattr(mhc, "decode_master_or_local_jwt", fake_decode)
    monkeypatch.setattr("app.services.db_pool.exec_one", fake_exec_one)
    monkeypatch.setattr("app.services.db_pool.exec_sql", fake_exec_sql)
    monkeypatch.setattr(ps, "call_sp", fake_call_sp)
    monkeypatch.setattr("app.services.db_pool.call_sp", fake_call_sp)

    async def _run():
        class _State:
            pass

        class _Req:
            headers = {"Authorization": "Bearer central-partner-rs256"}
            query_params = {}
            state = _State()

        user = await ps.get_platform_user(_Req())
        assert user["id"] == local_uid
        assert user["partner_id"] == partner_id
        assert partner_id in user["allowed_partner_ids"]
        assert user["is_platform_owner"] is True
        assert user["is_root_platform_owner"] is False

    asyncio.run(_run())


def test_find_best_profile_by_email_multi_org():
    from app.api import auth as api_auth

    inst_a = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    inst_b = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"

    class FakeResult:
        def __init__(self, data):
            self.data = data

    class FakeQuery:
        def __init__(self, rows):
            self._rows = rows

        def select(self, *_a):
            return self

        def ilike(self, *_a):
            return self

        def limit(self, *_a):
            return self

        async def aexecute(self):
            return FakeResult(self._rows)

    class FakeSB:
        def __init__(self, rows):
            self._rows = rows

        def table(self, name):
            assert name == "profiles"
            return FakeQuery(self._rows)

    sb = FakeSB([
        {"id": "p-a", "email": "multi@edu.com", "institute_id": inst_a, "status": "Active", "role": "admin"},
        {"id": "p-b", "email": "multi@edu.com", "institute_id": inst_b, "status": "Active", "role": "principal"},
    ])

    async def _run():
        b = await api_auth._find_best_profile_by_email(sb, "multi@edu.com", target_institute_id=inst_b)
        assert b and b["id"] == "p-b"
        none_match = await api_auth._find_best_profile_by_email(
            sb,
            "multi@edu.com",
            target_institute_id="cccccccc-cccc-cccc-cccc-cccccccccccc",
        )
        assert none_match is None
        fallback = await api_auth._find_best_profile_by_email(sb, "multi@edu.com")
        assert fallback and fallback["id"] == "p-a"

    asyncio.run(_run())


def test_platform_auth_refresh_and_organizations_routes(monkeypatch):
    from app.platform import auth as plat_auth
    from app.core import platform_security as ps

    fake_user = {
        "id": "22222222-2222-2222-2222-222222222222",
        "email": "king@vinayak.com",
        "full_name": "Mr. King ji",
        "roles": ["PARTNER_OWNER"],
        "is_platform_owner": True,
        "is_root_platform_owner": False,
        "partner_id": "11111111-1111-1111-1111-111111111111",
        "allowed_partner_ids": [
            "11111111-1111-1111-1111-111111111111",
            "33333333-3333-3333-3333-333333333333",
        ],
        "session_id": "44444444-4444-4444-4444-444444444444",
    }

    async def fake_exec_sql(sql, params=(), fetch=True):
        s = " ".join(sql.split())
        if "FROM public.federated_partners" in s:
            return [
                {
                    "org_id": "11111111-1111-1111-1111-111111111111",
                    "org_name": "Vinayak Enterprises",
                    "org_code": "VINAYAK",
                    "org_domain": "vinayak-enterprises.shamiit.com",
                    "org_logo_url": None,
                    "org_status": "active",
                },
                {
                    "org_id": "33333333-3333-3333-3333-333333333333",
                    "org_name": "Sunrise Partners",
                    "org_code": "SUNRISE",
                    "org_domain": "sunrise.shamiit.com",
                    "org_logo_url": None,
                    "org_status": "active",
                },
            ]
        return []

    async def fake_call_sp(fn_name, arg_fmt="", params=()):
        return {"success": True}

    async def fake_get_plat_user(_req):
        return fake_user

    monkeypatch.setattr("app.services.db_pool.exec_sql", fake_exec_sql)
    monkeypatch.setattr(plat_auth, "call_sp", fake_call_sp)
    monkeypatch.setattr(plat_auth, "get_platform_user", fake_get_plat_user)
    app.dependency_overrides[ps.get_platform_user] = lambda: fake_user

    try:
        client = TestClient(app)
        r_orgs = client.get("/api/platform/auth/organizations")
        assert r_orgs.status_code == 200
        body = r_orgs.json()
        assert body["success"] is True
        assert len(body["data"]) == 2

        r_ref = client.post(
            "/api/platform/auth/refresh",
            headers={"Authorization": "Bearer existing-platform-jwt"},
            json={},
        )
        assert r_ref.status_code == 200
        ref_body = r_ref.json()
        assert ref_body["success"] is True
        assert ref_body["data"]["token"]
        assert ref_body["data"]["user"]["partner_id"] == "11111111-1111-1111-1111-111111111111"
    finally:
        app.dependency_overrides.clear()
