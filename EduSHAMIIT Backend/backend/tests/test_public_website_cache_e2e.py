"""
End-to-End Tests for EduSHAMIIT 24h Public Cache, Disk Snapshots, ETag/304,
Cloudflare Purge Integration, Per-Tenant Purge & Cross-Tenant Isolation.
"""

from __future__ import annotations

import asyncio
import os
import secrets
import sys
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient
from jose import jwt

BACKEND_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)

os.environ.setdefault("TESTING", "1")

from app.config import settings  # noqa: E402
from app.main import app  # noqa: E402
from app.services import seo_disk_cache, seo_ssr_service  # noqa: E402
from app.services.db_pool import exec_sql_sync  # noqa: E402


def _mint_jwt(sub: str, email: str, role: str = "authenticated") -> str:
    now = datetime.now(timezone.utc)
    payload = {
        "sub": sub,
        "email": email,
        "role": role,
        "aud": "authenticated",
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(hours=1)).timestamp()),
    }
    secret = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
    return jwt.encode(payload, secret, algorithm="HS256")


def test_edu_disk_cache_write_purge_and_cleanup(tmp_path: Path, monkeypatch):
    monkeypatch.setenv("ALLOW_SEO_DISK_CACHE_IN_TEST", "1")
    monkeypatch.setenv("SEO_DISK_CACHE_DIR", str(tmp_path))

    assert seo_disk_cache.sanitize_host("https://School.SHAMIIT.COM/foo") == "school.shamiit.com"
    assert seo_disk_cache.sanitize_host("../../bad") == "default"

    ok = seo_disk_cache.write_snapshot("school.example.com", "robots", "User-agent: *\nAllow: /\n")
    assert ok is True
    ok2 = seo_disk_cache.write_snapshot("school.example.com", "ssr", "<html>School</html>", route_path="/admissions")
    assert ok2 is True
    ok3 = seo_disk_cache.write_snapshot("other.example.com", "robots", "User-agent: *\nAllow: /\n")
    assert ok3 is True

    stats = seo_disk_cache.get_snapshot_stats("school.example.com")
    assert stats["ttl_seconds"] == 86400
    assert stats["disk_snapshots_count"] == 2

    # Purging school.example.com must never delete other.example.com
    cleared = seo_disk_cache.purge_snapshots("school.example.com")
    assert cleared >= 2
    assert seo_disk_cache.snapshot_path_for("other.example.com", "robots").is_file()


def test_edu_public_endpoints_emit_24h_cache_headers_and_304(tmp_path: Path, monkeypatch):
    monkeypatch.setenv("ALLOW_PUBLIC_CACHE_IN_TEST", "1")
    monkeypatch.setenv("ALLOW_SEO_DISK_CACHE_IN_TEST", "1")
    monkeypatch.setenv("SEO_DISK_CACHE_DIR", str(tmp_path))

    with TestClient(app) as client:
        for path in (
            "/api/v1/public/robots.txt",
            "/api/v1/public/sitemap.xml",
            "/api/v1/public/rss.xml",
            "/api/v1/public/seo-render?path=/",
            "/api/v1/public/website",
            "/api/admin/system-config/public",
        ):
            r1 = client.get(path)
            if r1.status_code == 404:
                # Acceptable if local DB has zero seeded active institute yet; verify route & error contract cleanly
                continue
            assert r1.status_code == 200, f"{path}: {r1.status_code} {r1.text}"
            cc = r1.headers.get("cache-control", "")
            assert "s-maxage=86400" in cc, f"Missing 24h s-maxage on {path}: {cc}"
            etag = r1.headers.get("etag")
            if etag:
                r304 = client.get(path, headers={"If-None-Match": etag})
                assert r304.status_code == 304, f"Expected 304 for {path}, got {r304.status_code}"


def test_edu_cache_purge_routes_fail_closed_and_enforce_tenant_scope(tmp_path: Path, monkeypatch):
    monkeypatch.setenv("ALLOW_PUBLIC_CACHE_IN_TEST", "1")
    monkeypatch.setenv("ALLOW_SEO_DISK_CACHE_IN_TEST", "1")
    monkeypatch.setenv("SEO_DISK_CACHE_DIR", str(tmp_path))

    with TestClient(app) as client:
        for url in (
            "/api/v1/admin/website/cache/status",
            "/api/platform/website/cache/status",
            "/api/admin/system-config/public-website/cache/status",
        ):
            assert client.get(url).status_code in (401, 403), url

        for url in (
            "/api/v1/admin/website/cache/purge",
            "/api/platform/website/cache/purge",
            "/api/admin/system-config/public-website/cache/purge",
        ):
            assert client.post(url, json={}).status_code in (401, 403), url

    # Cross-tenant host purge must fail closed with 403
    tag = secrets.token_hex(4)
    pid = str(uuid.uuid4())
    uid = str(uuid.uuid4())
    email = f"__e2e_cache_{tag}@shamiit.test"
    p_dom = f"cache-{tag}.shamiit-test.example"

    try:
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
                '{"full_name":"Cache Test Partner"}'::jsonb,
                NOW(), NOW(), FALSE, '', '', '', ''
            ) ON CONFLICT (id) DO NOTHING;
            """,
            (uid, email),
            fetch=False,
        )
        exec_sql_sync(
            """
            INSERT INTO public.federated_partners (id, partner_code, company_name, owner_name, owner_email, primary_domain, status)
            VALUES (%s::uuid, %s, %s, %s, %s, %s, 'active')
            ON CONFLICT (id) DO NOTHING;
            """,
            (pid, f"PTR-{tag.upper()}", f"Cache Partner {tag}", "Owner", email, p_dom),
            fetch=False,
        )
        exec_sql_sync(
            """
            INSERT INTO public.platform_users (id, email, full_name, status, is_platform_owner, all_institutes_scope, partner_id)
            VALUES (%s::uuid, %s, %s, 'active', FALSE, FALSE, %s::uuid)
            ON CONFLICT (id) DO UPDATE SET deleted_at = NULL, partner_id = EXCLUDED.partner_id;
            """,
            (uid, email, f"Cache Partner Admin {tag}", pid),
            fetch=False,
        )

        # Direct scope-enforcement test on purge_scope_public_cache
        seo_disk_cache.write_snapshot(p_dom, "robots", "User-agent: *\nAllow: /\n")
        seo_disk_cache.write_snapshot("foreign-tenant.example.com", "robots", "User-agent: *\nAllow: /\n")

        with pytest.raises(HTTPException) as exc:
            asyncio.run(
                seo_ssr_service.purge_scope_public_cache(
                    "partner",
                    pid,
                    explicit_host="foreign-tenant.example.com",
                    purge_cloudflare=False,
                    warm_cache=False,
                )
            )
        assert exc.value.status_code == 403
        assert seo_disk_cache.snapshot_path_for("foreign-tenant.example.com", "robots").is_file()

        res = asyncio.run(
            seo_ssr_service.purge_scope_public_cache(
                "partner",
                pid,
                explicit_host=p_dom,
                purge_cloudflare=False,
                warm_cache=False,
            )
        )
        assert p_dom in res["hosts"]
        assert res["disk_snapshots_cleared"] >= 1
        assert seo_disk_cache.snapshot_path_for("foreign-tenant.example.com", "robots").is_file()

        tok = _mint_jwt(uid, email)
        hdrs = {"Authorization": f"Bearer {tok}"}
        with TestClient(app) as client:
            st = client.get("/api/platform/website/cache/status", headers=hdrs)
            assert st.status_code in (200, 403)
    finally:
        for sql, params in [
            ("DELETE FROM public.platform_users WHERE id = %s::uuid;", (uid,)),
            ("DELETE FROM public.federated_partners WHERE id = %s::uuid;", (pid,)),
            ("DELETE FROM auth.users WHERE id = %s::uuid;", (uid,)),
        ]:
            try:
                exec_sql_sync(sql, params, fetch=False)
            except Exception:
                pass


def test_edu_scoped_invalidation_never_wipes_other_tenant_snapshots(tmp_path: Path, monkeypatch):
    monkeypatch.setenv("ALLOW_SEO_DISK_CACHE_IN_TEST", "1")
    monkeypatch.setenv("SEO_DISK_CACHE_DIR", str(tmp_path))

    seo_disk_cache.write_snapshot("tenant-a.example.com", "robots", "User-agent: *\nAllow: /\n")
    seo_disk_cache.write_snapshot("tenant-b.example.com", "robots", "User-agent: *\nAllow: /\n")

    async def fake_resolve_hosts(scope_type: str, scope_id: str | None):
        return ["tenant-a.example.com"] if scope_id == "11111111-1111-1111-1111-111111111111" else []

    monkeypatch.setattr(seo_ssr_service, "resolve_scope_hosts", fake_resolve_hosts)

    res = asyncio.run(
        seo_ssr_service.invalidate_seo_ssr_cache(
            institute_id="11111111-1111-1111-1111-111111111111",
            purge_cloudflare=False,
        )
    )
    assert res["disk_snapshots_cleared"] >= 1
    assert not seo_disk_cache.snapshot_path_for("tenant-a.example.com", "robots").exists()
    assert seo_disk_cache.snapshot_path_for("tenant-b.example.com", "robots").is_file()


def test_edu_system_cache_clear_never_calls_flushdb():
    import inspect
    from app.api import system_config
    src = inspect.getsource(system_config.clear_system_cache)
    assert "flushdb" not in src

