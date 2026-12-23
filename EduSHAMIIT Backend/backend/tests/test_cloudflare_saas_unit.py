"""Unit tests for Cloudflare for SaaS (Custom Hostnames) integration."""

from __future__ import annotations

from app.services import cloudflare_saas_service as cf


def test_cf_saas_skips_when_unconfigured(monkeypatch):
    monkeypatch.setenv("ALLOW_CF_SAAS_IN_TEST", "1")
    monkeypatch.setattr(cf, "_read_secret", lambda name, default="": default)
    res = cf.ensure_custom_hostname_sync("client.example.org")
    assert res["configured"] is False
    assert res["skipped"] is True
    assert res["reason"] == "missing_vault_credentials"


def test_cf_saas_creates_idempotent_and_deletes(monkeypatch):
    monkeypatch.setenv("ALLOW_CF_SAAS_IN_TEST", "1")
    vals = {
        "CLOUDFLARE_ZONE_ID": "zone-abc",
        "CLOUDFLARE_SAAS_API_TOKEN": "tok-secret",
    }
    monkeypatch.setattr(cf, "_read_secret", lambda name, default="": vals.get(name, default))

    calls = []

    class FakeResp:
        def __init__(self, status_code, payload):
            self.status_code = status_code
            self._payload = payload

        def json(self):
            return self._payload

    class FakeClient:
        def __init__(self, *args, **kwargs):
            pass

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def get(self, url, params=None, headers=None):
            calls.append(("GET", url, params))
            if params and params.get("hostname") == "existing.example.org":
                return FakeResp(
                    200,
                    {
                        "result": [
                            {
                                "id": "ch-existing",
                                "hostname": "existing.example.org",
                                "status": "active",
                                "ssl": {"status": "active"},
                            }
                        ]
                    },
                )
            return FakeResp(200, {"result": []})

        def post(self, url, json=None, headers=None):
            calls.append(("POST", url, json))
            return FakeResp(
                200,
                {
                    "result": {
                        "id": "ch-new",
                        "hostname": json["hostname"],
                        "status": "pending",
                        "ssl": {"status": "pending_validation"},
                    }
                },
            )

        def delete(self, url, headers=None):
            calls.append(("DELETE", url, None))
            return FakeResp(200, {"success": True})

    monkeypatch.setattr(cf.httpx, "Client", FakeClient)

    created = cf.ensure_custom_hostname_sync("https://client.example.org/")
    assert created["success"] is True
    assert created["action"] == "created"
    assert created["hostname_id"] == "ch-new"
    assert any(c[0] == "POST" and c[2]["hostname"] == "client.example.org" for c in calls)

    calls.clear()
    existing = cf.ensure_custom_hostname_sync("existing.example.org")
    assert existing["success"] is True
    assert existing["action"] == "existing"
    assert existing["active"] is True
    assert not any(c[0] == "POST" for c in calls)

    calls.clear()
    deleted = cf.delete_custom_hostname_sync("existing.example.org")
    assert deleted["success"] is True
    assert deleted["action"] == "deleted"
    assert any(c[0] == "DELETE" and c[1].endswith("/ch-existing") for c in calls)
