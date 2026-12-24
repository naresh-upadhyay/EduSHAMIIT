"""Regression tests for EduSHAMIIT unified 2FA db_pool helpers and central shamiit.com login delegation."""

from __future__ import annotations

import asyncio
from types import SimpleNamespace

from fastapi.testclient import TestClient


def test_db_pool_exports_exec_one_and_mfa_sync_imports():
    from app.services import db_pool, mfa_sync_service

    assert callable(db_pool.exec_one)
    assert callable(db_pool.exec_one_sync)
    assert callable(mfa_sync_service.resolve_effective_mfa_state)
    assert callable(mfa_sync_service.verify_effective_mfa_code)
    assert callable(mfa_sync_service.sync_mfa_across_tables)
    assert callable(mfa_sync_service.verify_google_oauth_token)


def test_platform_google_oauth_missing_token_returns_400_not_500(monkeypatch):
    from app.main import app
    from app.services import domain_service

    monkeypatch.setattr(domain_service, "assert_domain_tenant_match", lambda *a, **kw: None)
    client = TestClient(app, raise_server_exceptions=False)
    resp = client.post("/api/platform/auth/oauth/google/exchange", json={})
    assert resp.status_code == 400


def test_platform_login_delegates_to_central_shamiit_mfa_and_success(monkeypatch):
    from app.platform import auth as p_auth
    from app.services import db_pool, domain_service, master_hub_client

    monkeypatch.setattr(domain_service, "assert_domain_tenant_match", lambda *a, **kw: None)
    monkeypatch.setattr(domain_service, "extract_request_hostname", lambda *a, **kw: ("partner.example.org", "host"))

    async def fake_proxy_mfa(path, payload):
        assert path == "/login"
        assert payload["host"] == "partner.example.org"
        return {
            "status_code": 200,
            "body": {
                "success": True,
                "mfa_required": True,
                "mfa_token": "central-mfa-tok",
            },
        }

    monkeypatch.setattr(master_hub_client, "proxy_central_identity_post", fake_proxy_mfa)
    fake_req = SimpleNamespace(headers={}, client=SimpleNamespace(host="127.0.0.1"))
    res = asyncio.run(
        p_auth.platform_login(
            p_auth.PlatformLoginRequest(email="owner@example.org", password="secret"),
            fake_req,
        )
    )
    assert res["mfa_required"] is True
    assert res["mfa_token"] == "central-mfa-tok"
    assert res["auth_provider"] == "central_shamiit"

    async def fake_proxy_ok(path, payload):
        return {
            "status_code": 200,
            "body": {"success": True, "data": {"access_token": "central-rs256-tok"}},
        }

    async def fake_exec_one(sql, params=()):
        return {"id": "00000000-0000-0000-0000-000000000099"}

    async def fake_call_sp(fn, casts="", params=()):
        if fn == "fn_platform_resolve_identity":
            return {"id": params[0], "is_platform_user": True, "status": "active", "roles": []}
        return {}

    async def fake_enforce(*a, **kw):
        return None

    async def fake_finalize(**kw):
        return {"success": True, "mfa_required": False, "data": {"token": "local-jwt"}}

    monkeypatch.setattr(master_hub_client, "proxy_central_identity_post", fake_proxy_ok)
    monkeypatch.setattr(db_pool, "exec_one", fake_exec_one)
    monkeypatch.setattr(p_auth, "call_sp", fake_call_sp)
    monkeypatch.setattr(p_auth, "_enforce_partner_domain_user", fake_enforce)
    monkeypatch.setattr(p_auth, "_finalize_platform_login_session", fake_finalize)

    res_ok = asyncio.run(
        p_auth.platform_login(
            p_auth.PlatformLoginRequest(email="owner@example.org", password="secret"),
            fake_req,
        )
    )
    assert res_ok["success"] is True
    assert res_ok["auth_provider"] == "central_shamiit"
    assert res_ok["data"]["central_token"] == "central-rs256-tok"
