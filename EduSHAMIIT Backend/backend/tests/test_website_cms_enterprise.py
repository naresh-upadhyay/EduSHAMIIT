"""
Enterprise Website CMS Backend Contract, Security & Tenant Isolation Tests
"""

from __future__ import annotations

import asyncio
from unittest.mock import AsyncMock

import pytest
from fastapi import HTTPException

from app.api import institute_website_cms as web_cms


def test_enterprise_cms_routes_registered():
    from app.main import app

    paths = {r.path for r in app.routes}
    expected_routes = [
        "/api/v1/admin/website/dashboard/full",
        "/api/v1/admin/website/theme/versions",
        "/api/v1/admin/website/theme/rollback/{version_id}",
        "/api/v1/admin/website/menus",
        "/api/v1/admin/website/menus/{menu_id}/duplicate",
        "/api/v1/admin/website/navigation/reorder",
        "/api/v1/admin/website/navigation/broken-links",
        "/api/v1/admin/website/pages/{page_id}/duplicate",
        "/api/v1/admin/website/pages/{page_id}/lifecycle",
        "/api/v1/admin/website/pages/{page_id}/sections/bulk",
        "/api/v1/admin/website/content-stats",
        "/api/v1/admin/website/content/{content_type}/{item_id}/workflow",
        "/api/v1/admin/website/programmes",
        "/api/v1/admin/website/galleries",
        "/api/v1/admin/website/media/folders",
        "/api/v1/admin/website/forms",
        "/api/v1/admin/website/forms/{form_id}",
        "/api/v1/admin/website/enquiries",
        "/api/v1/admin/website/seo/overview",
        "/api/v1/admin/website/seo/audit",
        "/api/v1/admin/website/seo/auto-optimize",
        "/api/v1/admin/website/seo/redirects",
        "/api/v1/admin/website/seo/keywords",
        "/api/v1/admin/website/settings",
        "/api/v1/admin/website/settings/permissions",
        "/api/v1/admin/website/audit-logs",
        "/api/v1/admin/website/config/versions",
        "/api/v1/admin/website/config/rollback/{version_id}",
        "/api/v1/public/forms/{slug}",
        "/api/v1/public/forms/{slug}/submit",
    ]
    for route in expected_routes:
        assert route in paths, f"Missing route: {route}"


def test_mask_settings_secrets_redacts_sensitive_credentials():
    raw = {
        "settings": {
            "general_settings": {"website_title": "Test School"},
            "integrations_config": {
                "smtp": {"host": "smtp.example.com", "smtp_password": "super-secret-password"},
                "recaptcha": {"site_key": "pub-123", "secret_key": "priv-999"},
                "payment": {"api_secret": "sec-abc", "private_key": "pem-xyz"},
            },
        }
    }
    masked = web_cms._mask_settings_secrets(raw)
    ic = masked["settings"]["integrations_config"]
    assert ic["smtp"]["host"] == "smtp.example.com"
    assert ic["smtp"]["smtp_password"] == "••••••••"
    assert ic["recaptcha"]["site_key"] == "pub-123"
    assert ic["recaptcha"]["secret_key"] == "••••••••"
    assert ic["payment"]["api_secret"] == "••••••••"
    assert ic["payment"]["private_key"] == "••••••••"


def test_cms_rbac_blocks_non_admin_and_allows_authorized_roles():
    for forbidden in ("student", "parent", "driver", "guest"):
        with pytest.raises(HTTPException) as exc:
            web_cms._require_cms_role({"role": forbidden})
        assert exc.value.status_code == 403

    for allowed in ("admin", "super_admin", "director", "principal", "platform_admin"):
        web_cms._require_cms_role({"role": allowed})


def test_save_cms_settings_scopes_by_authenticated_institute_id(monkeypatch):
    captured = {}

    async def fake_sp(fn_name, _casts, params):
        captured["fn_name"] = fn_name
        captured["params"] = params
        return {"success": True, "id": "cfg-1"}

    monkeypatch.setattr(web_cms, "call_sp", AsyncMock(side_effect=fake_sp))
    monkeypatch.setattr(web_cms, "invalidate_domain_cache", lambda: None)

    tenant_id = "11111111-1111-1111-1111-111111111111"
    spoofed_payload = {
        "institute_id": "99999999-9999-9999-9999-999999999999",
        "general_settings": {"website_title": "Verified Institute"},
        "custom_code": "<script>alert(1)</script><p>Safe</p>",
    }
    res = asyncio.run(
        web_cms.save_cms_settings(
            payload=spoofed_payload,
            user={"id": "00000000-0000-0000-0000-000000000001", "role": "admin"},
            institute_id=tenant_id,
        )
    )
    assert res["success"] is True
    assert captured["fn_name"] == "fn_cms_save_settings"
    assert captured["params"][0] == tenant_id


def test_raise_on_sp_error_preserves_http_status_codes():
    with pytest.raises(HTTPException) as exc:
        web_cms._raise_on_sp_error({"success": False, "status_code": 409, "error": "Asset is referenced in 2 sections"})
    assert exc.value.status_code == 409
    assert "Asset is referenced" in exc.value.detail
