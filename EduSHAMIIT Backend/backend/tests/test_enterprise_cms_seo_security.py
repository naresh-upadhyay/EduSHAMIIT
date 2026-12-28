"""
Enterprise Security, Granular RBAC, Custom Form Validation, Private Docs & SEO/SSR Tests
"""

from __future__ import annotations

import asyncio
import json
import uuid
from unittest.mock import AsyncMock

import pytest
from fastapi import HTTPException
from starlette.requests import Request

from app.api import institute_admissions_public as adm_pub
from app.api import institute_public_website as pub_web
from app.api import institute_website_cms as web_cms
from app.middleware import ddos_shield
from app.services import seo_ssr_service


def _dummy_request(path: str = "/", host: str = "school.example.edu", proto: str = "https") -> Request:
    scope = {
        "type": "http",
        "method": "GET",
        "path": path,
        "scheme": proto,
        "headers": [
            (b"host", host.encode()),
            (b"x-forwarded-host", host.encode()),
            (b"x-forwarded-proto", proto.encode()),
        ],
        "client": ("127.0.0.1", 12345),
        "query_string": b"",
    }
    return Request(scope)


def test_new_enterprise_seo_media_and_settings_routes_registered():
    from app.main import app

    paths = {r.path for r in app.routes}
    expected = [
        "/api/v1/public/robots.txt",
        "/api/v1/public/sitemap.xml",
        "/api/v1/public/rss.xml",
        "/api/v1/public/indexnow-key.txt",
        "/api/v1/public/indexnow-key/{key_candidate}.txt",
        "/api/v1/public/seo-render",
        "/api/v1/public/admission-applications/{app_number}/documents/{doc_id}/download",
        "/api/v1/admin/website/media/{asset_id}/replace",
        "/api/v1/admin/website/seo/indexnow/ping",
        "/api/v1/admin/website/settings/permissions",
        "/api/v1/admin/website/settings/integrations/test",
        "/api/v1/admin/website/settings/cache/clear",
        "/api/v1/admin/website/settings/webhooks/test",
        "/api/v1/admin/website/admissions/{app_id}/documents/{doc_id}/download",
    ]
    for route in expected:
        assert route in paths, f"Missing route: {route}"


def test_ddos_shield_protects_forms_newsletter_and_admission_tracking():
    for path in (
        "/api/v1/public/forms/admission-enquiry/submit",
        "/api/v1/public/newsletter/subscribe",
        "/api/v1/public/application-tracking",
        "/api/v1/public/admission-applications/start",
    ):
        assert any(path.startswith(p) for p in ddos_shield._FORM_PREFIXES), f"Unprotected form/tracking path: {path}"


def test_granular_cms_permission_enforced(monkeypatch):
    async def run():
        monkeypatch.setattr(web_cms, "call_sp", AsyncMock(return_value=False))
        with pytest.raises(HTTPException) as exc:
            await web_cms._require_cms_permission(
                {"id": str(uuid.uuid4()), "role": "editor"},
                str(uuid.uuid4()),
                "can_publish_pages",
            )
        assert exc.value.status_code == 403

        monkeypatch.setattr(web_cms, "call_sp", AsyncMock(return_value=True))
        role = await web_cms._require_cms_permission(
            {"id": str(uuid.uuid4()), "role": "approver"},
            str(uuid.uuid4()),
            "can_publish_pages",
        )
        assert role == "approver"

    asyncio.run(run())


def test_seo_ssr_render_emits_schema_og_canonical_and_respects_noindex(monkeypatch):
    inst_id = "11111111-1111-1111-1111-111111111111"

    indexable_payload = {
        "found": True,
        "institute": {
            "id": inst_id,
            "name": "Sunrise International Academy",
            "tagline": "Excellence in Education",
            "logo_url": "/api/v1/public/media-asset/logo.png",
            "address": "Knowledge Park, India",
            "phone": "+91-9999999999",
            "email": "info@sunrise.edu",
            "social_links": [{"url": "https://linkedin.com/school/sunrise"}],
        },
        "page": {
            "title": "Admissions Open 2026-27",
            "subtitle": "Join Sunrise International Academy",
            "slug": "admissions",
            "is_homepage": False,
            "seo_title": "Admissions Open 2026-27 | Sunrise International Academy",
            "seo_description": "Apply online for Nursery to Class XII admissions.",
            "seo_keywords": "admissions, school, icse",
            "indexing_enabled": True,
            "robots_directive": "index, follow",
            "json_ld": {"@type": "WebPage", "specialty": "K-12 Admissions"},
        },
        "sections": [{"section_type": "hero", "title": "Begin Your Journey", "subtitle": "Transparent admissions", "config": {}}],
        "nav_links": [{"label": "Home", "url_path": "/"}, {"label": "Admissions", "url_path": "/admissions"}],
        "recent_news": [{"title": "Board Results Announced", "slug": "board-results", "summary": "100% pass rate"}],
        "programmes": [{"title": "Senior Secondary", "level": "XI-XII", "description": "STEM & Commerce"}],
        "faqs": [],
        "integrations": {
            "ga4_enabled": True,
            "ga4_measurement_id": "G-TEST123456",
            "google_site_verification": "gsc-verify-token",
            "bing_site_verification": "bing-verify-token",
            "indexnow_key": "0123456789abcdef0123456789abcdef",
        },
    }

    async def run():
        monkeypatch.setattr(seo_ssr_service, "get_redis", lambda: None)
        monkeypatch.setattr(seo_ssr_service, "call_sp", AsyncMock(return_value=indexable_payload))
        req = _dummy_request("/admissions", host="sunrise.edu", proto="https")
        resp = await seo_ssr_service.render_bot_seo_html(inst_id, "/admissions", req, resolved_host="sunrise.edu")
        html_text = resp.body.decode("utf-8")
        assert resp.status_code == 200
        assert resp.headers.get("x-robots-tag") == "index, follow"
        assert "<title>Admissions Open 2026-27 | Sunrise International Academy</title>" in html_text
        assert 'rel="canonical" href="https://sunrise.edu/admissions"' in html_text
        assert 'name="google-site-verification" content="gsc-verify-token"' in html_text
        assert 'name="msvalidate.01" content="bing-verify-token"' in html_text
        assert '"@type": "EducationalOrganization"' in html_text
        assert "https://www.googletagmanager.com/gtag/js?id=G-TEST123456" in html_text

        # Now flip indexing_enabled = False and confirm bot gets noindex
        noindex_payload = json.loads(json.dumps(indexable_payload))
        noindex_payload["page"]["indexing_enabled"] = False
        monkeypatch.setattr(seo_ssr_service, "call_sp", AsyncMock(return_value=noindex_payload))
        resp2 = await seo_ssr_service.render_bot_seo_html(inst_id, "/admissions", req, resolved_host="sunrise.edu")
        assert resp2.headers.get("x-robots-tag") == "noindex, nofollow"
        assert 'meta name="robots" content="noindex, nofollow"' in resp2.body.decode("utf-8")

    asyncio.run(run())


def test_media_mime_verification_supports_video_and_office_docs():
    assert web_cms._detect_cms_media_mime("mp4", b"\x00\x00\x00\x18ftypmp42\x00\x00") == "video/mp4"
    assert web_cms._detect_cms_media_mime("webm", b"\x1a\x45\xdf\xa3\x9f\x42") == "video/webm"
    assert web_cms._detect_cms_media_mime("webp", b"RIFF\x12\x34\x00\x00WEBPVP8 ") == "image/webp"
    assert web_cms._detect_cms_media_mime("csv", b"name,grade\nAarav,X\n") == "text/csv"
    assert web_cms._detect_cms_media_mime("mp4", b"<html>not a video</html>") is None
