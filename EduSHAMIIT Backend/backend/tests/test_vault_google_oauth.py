"""Unit & integration tests for Vault-backed Google OAuth 2.0 flow in EduSHAMIIT."""

import sys
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from fastapi.testclient import TestClient

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from app.main import app  # noqa: E402
from app.services import domain_service, mfa_sync_service, supabase_client  # noqa: E402


def test_normalize_vault_secret_map_google_aliases():
    resolved = supabase_client._normalize_vault_secret_map([
        ("2026-12-24T00:00:00Z", "GOOGLE_CLIENT_ID", "12345.apps.googleusercontent.com"),
        ("2026-12-24T00:00:00Z", "GOOGLE_CLIENT_SECRET", "GOCSPX-test-secret"),
        ("2026-12-24T00:00:00Z", "GOOGLE_OAUTH_REDIRECT_URI", "https://eduapi.shamiit.com/api/auth/oauth/google/callback"),
    ])
    assert resolved["GOOGLE_CLIENT_ID"] == "12345.apps.googleusercontent.com"
    assert resolved["GOTRUE_EXTERNAL_GOOGLE_CLIENT_ID"] == "12345.apps.googleusercontent.com"
    assert resolved["GOOGLE_CLIENT_SECRET"] == "GOCSPX-test-secret"
    assert resolved["GOTRUE_EXTERNAL_GOOGLE_CLIENT_SECRET"] == "GOCSPX-test-secret"
    assert resolved["GOOGLE_OAUTH_CLIENT_SECRET"] == "GOCSPX-test-secret"
    assert resolved["GOOGLE_OAUTH_REDIRECT_URI"] == "https://eduapi.shamiit.com/api/auth/oauth/google/callback"


def test_vault_oauth_providers_start_callback_and_open_redirect_guard(monkeypatch):
    monkeypatch.setattr(
        supabase_client,
        "load_active_vault_secrets_sync",
        lambda: {
            "GOOGLE_CLIENT_ID": "edu-cid.apps.googleusercontent.com",
            "GOOGLE_CLIENT_SECRET": "GOCSPX-edu-secret",
        },
    )

    def fake_partner_hosts():
        return ["mohan.offcampuscareer.com"]

    async def fake_resolve_tenant(host):
        if host == "school.offcampuscareer.com":
            return {
                "matched": True,
                "is_tenant_domain": True,
                "is_active": True,
                "institute_id": "inst-123",
                "status": "active",
                "host": host,
            }
        return None

    monkeypatch.setattr(domain_service, "get_partner_portal_hosts", fake_partner_hosts)
    monkeypatch.setattr(domain_service, "resolve_tenant_by_host", fake_resolve_tenant)

    with TestClient(app) as client:
        # 1. Both tenant & platform provider endpoints report vault_oauth2 without leaking secret
        for ep in ("/api/auth/oauth/providers", "/api/platform/auth/oauth/providers"):
            r = client.get(ep)
            assert r.status_code == 200
            g = r.json()["data"]["google"]
            assert g["enabled"] is True
            assert g["mode"] == "vault_oauth2"
            assert g["client_id"] == "edu-cid.apps.googleusercontent.com"
            assert "client_secret" not in g
            assert g["authorize_url"] == "/api/auth/oauth/google/start"

        # 2. /start rejects open-redirect target and falls back safely to request origin
        start = client.get(
            "/api/auth/oauth/google/start?redirect_to=https://evil.example/steal&app=partners",
            headers={"X-Forwarded-Proto": "https", "Host": "mohan.offcampuscareer.com"},
            follow_redirects=False,
        )
        assert start.status_code == 302
        loc = urlparse(start.headers["location"])
        assert loc.netloc == "accounts.google.com"
        qs = parse_qs(loc.query)
        assert qs["client_id"] == ["edu-cid.apps.googleusercontent.com"]
        assert qs["redirect_uri"] == [
            "https://mohan.offcampuscareer.com/api/auth/oauth/google/callback"
        ]
        state_token = qs["state"][0]
        state_payload = mfa_sync_service.verify_google_oauth_state(state_token)
        assert state_payload["redirect_to"] == "https://mohan.offcampuscareer.com/login"
        assert state_payload["app_code"] == "partners"

        # 3. Registered active partner & institute custom domains are allowed in redirect_to
        for allowed_origin in (
            "https://mohan.offcampuscareer.com/login",
            "https://school.offcampuscareer.com/login",
        ):
            r_ok = client.get(
                f"/api/auth/oauth/google/start?redirect_to={allowed_origin}",
                headers={"X-Forwarded-Proto": "https", "Host": "eduapi.shamiit.com"},
                follow_redirects=False,
            )
            assert r_ok.status_code == 302
            ok_state = parse_qs(urlparse(r_ok.headers["location"]).query)["state"][0]
            assert (
                mfa_sync_service.verify_google_oauth_state(ok_state)["redirect_to"]
                == allowed_origin
            )

        # 4. /callback exchanges auth code via mocked Google endpoint & mints fragment ticket
        async def fake_exchange(**kwargs):
            assert kwargs["code"] == "fake-edu-code"
            assert kwargs["client_id"] == "edu-cid.apps.googleusercontent.com"
            assert kwargs["client_secret"] == "GOCSPX-edu-secret"
            return {
                "email": "partner@offcampuscareer.com",
                "full_name": "Partner Admin",
                "google_sub": "sub-edu-123",
                "avatar_url": None,
                "provider": "google",
            }

        monkeypatch.setattr(mfa_sync_service, "exchange_google_auth_code", fake_exchange)
        cb = client.get(
            f"/api/auth/oauth/google/callback?code=fake-edu-code&state={state_token}",
            headers={"X-Forwarded-Proto": "https", "Host": "mohan.offcampuscareer.com"},
            follow_redirects=False,
        )
        assert cb.status_code == 302
        cb_loc = urlparse(cb.headers["location"])
        assert cb_loc.scheme == "https"
        assert cb_loc.netloc == "mohan.offcampuscareer.com"
        assert cb_loc.path == "/login"
        frag = parse_qs(cb_loc.fragment)
        ticket = frag["oauth_ticket"][0]
        assert frag["provider"] == ["google"]

        # 5. Ticket verifies cleanly server-side
        verified = mfa_sync_service.verify_google_oauth_ticket(ticket)
        assert verified["email"] == "partner@offcampuscareer.com"

        # 6. Tampered tickets fail closed (401) on both Admin/Tenant and Partner exchange routes
        for exchange_ep in (
            "/api/auth/oauth/google/exchange",
            "/api/platform/auth/oauth/google/exchange",
        ):
            bad = client.post(
                exchange_ep,
                json={"oauth_ticket": ticket + "tampered"},
            )
            assert bad.status_code == 401

        # 7. Native deep links for Partners & Admin receive query-param ticket
        for native_uri in (
            "shamiit-partners://oauth-callback",
            "shamiit-admin://oauth-callback",
            "edushamiit://oauth-callback",
        ):
            ns = client.get(
                f"/api/auth/oauth/google/start?redirect_to={native_uri}",
                headers={"X-Forwarded-Proto": "https", "Host": "eduapi.shamiit.com"},
                follow_redirects=False,
            )
            assert ns.status_code == 302
            n_state = parse_qs(urlparse(ns.headers["location"]).query)["state"][0]
            assert (
                mfa_sync_service.verify_google_oauth_state(n_state)["redirect_to"]
                == native_uri
            )
            ncb = client.get(
                f"/api/auth/oauth/google/callback?code=fake-edu-code&state={n_state}",
                headers={"X-Forwarded-Proto": "https", "Host": "eduapi.shamiit.com"},
                follow_redirects=False,
            )
            assert ncb.status_code == 302
            assert ncb.headers["location"].startswith(f"{native_uri}?oauth_ticket=")
            assert "&provider=google" in ncb.headers["location"]

        # 8. Unregistered schemes rejected safely
        for bad_scheme in ("evilapp://steal", "javascript:alert(1)"):
            bs = client.get(
                f"/api/auth/oauth/google/start?redirect_to={bad_scheme}",
                headers={"X-Forwarded-Proto": "https", "Host": "eduapi.shamiit.com"},
                follow_redirects=False,
            )
            if bs.status_code == 403:
                continue
            assert bs.status_code == 302
            b_state = parse_qs(urlparse(bs.headers["location"]).query)["state"][0]
            assert (
                mfa_sync_service.verify_google_oauth_state(b_state)["redirect_to"]
                == "https://eduapi.shamiit.com/login"
            )


def test_centralized_shamiit_com_oauth_delegation_and_cross_server_ticket(monkeypatch):
    from app.services import master_hub_client

    async def fake_master_providers(force=False):
        return {
            "central_auth_base_url": "https://shamiit.com",
            "google": {
                "enabled": True,
                "mode": "vault_oauth2",
                "client_id": "central-cid.apps.googleusercontent.com",
                "authorize_url": "/api/auth/oauth/google/start",
                "central_auth_base_url": "https://shamiit.com",
                "start_url": "https://shamiit.com/api/auth/oauth/google/start",
            },
        }

    async def fake_verify_master_ticket(oauth_ticket, code_verifier=None):
        if oauth_ticket == "shamiit-central-signed-ticket":
            return {
                "email": "admin@dynamic-school.edu.in",
                "full_name": "Dynamic Admin",
                "google_sub": "g-sub-central",
                "provider": "google",
            }
        from fastapi import HTTPException
        raise HTTPException(status_code=401, detail="Invalid or expired Google sign-in ticket.")

    monkeypatch.setattr(master_hub_client, "fetch_master_oauth_providers", fake_master_providers)
    monkeypatch.setattr(master_hub_client, "verify_master_google_oauth_ticket", fake_verify_master_ticket)
    monkeypatch.setattr(
        supabase_client,
        "load_active_vault_secrets_sync",
        lambda: {},
    )

    with TestClient(app) as client:
        for ep in ("/api/auth/oauth/providers", "/api/platform/auth/oauth/providers"):
            resp = client.get(ep, headers={"X-Forwarded-Proto": "https", "Host": "partner1.offcampuscareer.com"})
            assert resp.status_code == 200
            g = resp.json()["data"]["google"]
            assert g["enabled"] is True
            assert g["mode"] == "central_shamiit"
            assert g["start_url"] == "https://shamiit.com/api/auth/oauth/google/start"
            assert g["central_auth_base_url"] == "https://shamiit.com"

        start = client.get(
            "/api/auth/oauth/google/start?redirect_to=https://eduapi.shamiit.com/login&app=admin",
            headers={"X-Forwarded-Proto": "https", "Host": "eduapi.shamiit.com"},
            follow_redirects=False,
        )
        assert start.status_code == 302
        loc = urlparse(start.headers["location"])
        assert f"{loc.scheme}://{loc.netloc}{loc.path}" == "https://shamiit.com/api/auth/oauth/google/start"
        qs = parse_qs(loc.query)
        assert qs["app"] == ["admin"]
        assert qs["redirect_to"] == ["https://eduapi.shamiit.com/login"]

        tbh = client.get("/api/public/tenant-by-host?host=localhost")
        assert tbh.status_code == 200
        assert "central_auth_base_url" in tbh.json()["data"]

    import asyncio
    verified = asyncio.run(
        mfa_sync_service.verify_google_oauth_token(oauth_ticket="shamiit-central-signed-ticket")
    )
    assert verified["email"] == "admin@dynamic-school.edu.in"
    assert verified["provider"] == "google"

