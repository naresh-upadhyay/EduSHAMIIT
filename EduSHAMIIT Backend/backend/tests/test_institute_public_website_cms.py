"""
Unit & security contract tests for Multi-Tenant Institute Public Website,
Advanced Website CMS, and 7-Step Online Admission Journey.
"""

from __future__ import annotations

import hashlib
import hmac
import json
import os
from unittest.mock import AsyncMock

import pytest
from fastapi import HTTPException
from starlette.requests import Request

from app.api import institute_admissions_public as adm_pub
from app.api import institute_public_website as web_pub
from app.api import institute_website_cms as web_cms


def _fake_request(host: str = "school-a.example.edu") -> Request:
    scope = {
        "type": "http",
        "method": "GET",
        "path": "/api/v1/public/website",
        "headers": [(b"host", host.encode("latin1"))],
        "client": ("203.0.113.10", 54321),
        "query_string": b"",
    }
    return Request(scope)


def test_public_html_sanitizer_strips_scripts_and_iframes():
    cfg = web_pub._sanitize_section_config(
        "custom_html_sandbox",
        {"html": '<p>Welcome</p><script>alert(1)</script><iframe src="https://evil.example"></iframe>'},
    )
    assert "script" not in cfg["html"].lower()
    assert "alert(1)" not in cfg["html"]
    assert "iframe" not in cfg["html"].lower()
    assert "Welcome" in cfg["html"]


def test_resolve_public_institute_blocks_partner_domain(monkeypatch):
    import asyncio

    async def fake_resolve(_host):
        return {
            "is_active": True,
            "is_partner_domain": True,
            "portal_type": "partner",
            "partner_id": "11111111-1111-1111-1111-111111111111",
        }

    monkeypatch.setattr(web_pub, "resolve_tenant_by_host", fake_resolve)
    monkeypatch.setattr(web_pub, "is_local_or_ip_host", lambda _h: False)

    with pytest.raises(HTTPException) as exc:
        asyncio.run(web_pub.resolve_public_institute(_fake_request("partner.example.com")))
    assert exc.value.status_code == 404


def test_resolve_public_institute_enforces_domain_isolation(monkeypatch):
    import asyncio

    async def fake_resolve(host):
        if host == "alpha.example.edu":
            return {"is_active": True, "institute_id": "aaaa0000-0000-0000-0000-000000000001", "domain": host}
        if host == "beta.example.edu":
            return {"is_active": True, "institute_id": "bbbb0000-0000-0000-0000-000000000002", "domain": host}
        return None

    monkeypatch.setattr(web_pub, "resolve_tenant_by_host", fake_resolve)
    monkeypatch.setattr(web_pub, "is_local_or_ip_host", lambda _h: False)

    ctx_a = asyncio.run(web_pub.resolve_public_institute(_fake_request("alpha.example.edu")))
    ctx_b = asyncio.run(web_pub.resolve_public_institute(_fake_request("beta.example.edu")))
    assert ctx_a["institute_id"] != ctx_b["institute_id"]

    with pytest.raises(HTTPException) as exc:
        asyncio.run(web_pub.resolve_public_institute(_fake_request("unknown.example.edu")))
    assert exc.value.status_code == 404


def test_admission_tracking_token_hashing_and_constant_time_check():
    tok = "secret-tracking-token-123"
    app_row = {"tracking_token_hash": adm_pub._hash_token(tok)}
    assert adm_pub._verify_app_token(app_row, tok) is True
    assert adm_pub._verify_app_token(app_row, "wrong-token") is False
    assert adm_pub._verify_app_token(app_row, None) is False


def test_admission_webhook_rejects_missing_or_invalid_signature(monkeypatch):
    import asyncio

    monkeypatch.setenv("ADMISSION_WEBHOOK_SECRET", "top-secret-webhook-key")
    payload = json.dumps({"gateway_order_id": "ORD-1", "status": "paid"}).encode("utf-8")

    async def receive():
        return {"type": "http.request", "body": payload, "more_body": False}

    scope = {
        "type": "http",
        "method": "POST",
        "path": "/api/v1/public/admission-payments/webhook",
        "headers": [(b"content-type", b"application/json")],
    }
    req = Request(scope, receive)
    with pytest.raises(HTTPException) as exc:
        asyncio.run(adm_pub.admission_payment_webhook(req, x_webhook_signature="deadbeef"))
    assert exc.value.status_code == 403


def test_admission_webhook_accepts_valid_hmac_idempotently(monkeypatch):
    import asyncio

    secret = "top-secret-webhook-key"
    monkeypatch.setenv("ADMISSION_WEBHOOK_SECRET", secret)
    body_bytes = json.dumps({
        "gateway_order_id": "ORD-ADM-ABC123",
        "gateway_payment_id": "PAY-999",
        "payment_method": "upi",
        "status": "captured",
    }).encode("utf-8")
    sig = hmac.new(secret.encode("utf-8"), body_bytes, hashlib.sha256).hexdigest()

    def _fake_sp(fn_name, _casts, _params):
        if fn_name == "fn_admission_lookup_payment_by_order":
            return {"id": "00000000-0000-0000-0000-000000000099", "institute_id": "inst-1"}
        return {"success": True, "idempotent": True, "status": "verified_paid", "receipt_number": "RCP-2026-0001"}

    monkeypatch.setattr(adm_pub, "call_sp", AsyncMock(side_effect=_fake_sp))

    async def receive():
        return {"type": "http.request", "body": body_bytes, "more_body": False}

    req = Request({"type": "http", "method": "POST", "path": "/webhook", "headers": []}, receive)
    res = asyncio.run(adm_pub.admission_payment_webhook(req, x_webhook_signature=sig))
    assert res["success"] is True
    assert res["data"]["status"] == "verified_paid"


def test_cms_rbac_denies_student_role():
    with pytest.raises(HTTPException) as exc:
        web_cms._require_cms_role({"role": "student"})
    assert exc.value.status_code == 403
    web_cms._require_cms_role({"role": "admin"})


def test_all_expected_routes_registered():
    from app.main import app

    paths = {r.path for r in app.routes}
    for expected in [
        "/api/v1/public/website",
        "/api/v1/public/navigation",
        "/api/v1/public/pages/{slug:path}",
        "/api/v1/public/media-asset/{filename}",
        "/api/v1/public/documents/{doc_name}",
        "/api/v1/public/academics",
        "/api/v1/public/admissions",
        "/api/v1/public/facilities",
        "/api/v1/public/campus-life",
        "/api/v1/public/galleries",
        "/api/v1/public/news",
        "/api/v1/public/events",
        "/api/v1/public/contact",
        "/api/v1/public/newsletter",
        "/api/v1/public/sitemap.xml",
        "/api/v1/public/robots.txt",
        "/api/v1/public/admission-applications",
        "/api/v1/public/application-tracking",
        "/api/v1/public/admission-payments/initiate",
        "/api/v1/public/admission-payments/webhook",
        "/api/v1/admin/website/dashboard",
        "/api/v1/admin/website/pages",
        "/api/v1/admin/website/theme",
        "/api/v1/admin/website/navigation",
        "/api/v1/admin/website/media",
        "/api/v1/admin/website/admissions",
        "/api/v1/admin/website/analytics",
    ]:
        assert expected in paths, f"Missing route: {expected}"


def test_public_website_routers_use_stored_procedures_only():
    import inspect

    for mod in (web_pub, adm_pub, web_cms):
        src = inspect.getsource(mod)
        assert "exec_sql" not in src, f"Direct exec_sql found in {mod.__name__}"
        assert "exec_one" not in src, f"Direct exec_one found in {mod.__name__}"
