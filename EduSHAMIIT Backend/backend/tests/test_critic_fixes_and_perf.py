"""Regression & performance tests covering EduSHAMIIT Wave 1-4 fixes and optimizations."""

from __future__ import annotations

import inspect
import uuid

from fastapi.testclient import TestClient

from app.main import app
from app.platform import domains as domains_mod
from app.platform.auth import _mint_platform_jwt
from app.services.db_pool import exec_one_sync, exec_sql_sync


def test_domains_no_premature_cloudflare_delete():
    """bind/update/provision_ssl/bulk must never blindly delete active hostnames."""
    for fn_name in ("bind_institute_domain", "update_institute_domain", "provision_institute_domain_ssl"):
        src = inspect.getsource(getattr(domains_mod, fn_name))
        if fn_name == "update_institute_domain":
            assert 'if res.get("domain"):' not in src
        else:
            assert "delete_custom_hostname" not in src
    bulk_src = inspect.getsource(domains_mod.bulk_action_domains)
    assert bulk_src.count("delete_custom_hostname") == 1, "Only the act=='delete' branch may delete hostnames"


def test_maintenance_flags_uses_pooled_db_not_raw_psycopg2():
    """Ensure HTTP middleware uses pooled exec_sql instead of opening raw TCP connections."""
    import app.main as main_mod
    src = inspect.getsource(main_mod._fetch_maintenance_flags)
    assert "psycopg2.connect" not in src
    assert "exec_sql" in src


def test_migration_040_and_041_present_in_db():
    """Verify fn_platform_resolve_identity returns zoom/scrollbar fields and perf indexes exist."""
    owner = exec_one_sync(
        "SELECT id::text, email FROM public.platform_users WHERE is_platform_owner = TRUE AND status = 'active' LIMIT 1;"
    )
    if owner:
        ident = exec_one_sync("SELECT public.fn_platform_resolve_identity(%s::uuid) AS r;", (owner["id"],))["r"]
        assert "preferred_zoom_scale" in ident
        assert "preferred_hide_horizontal_scrollbar" in ident

    idx_rows = exec_sql_sync(
        """
        SELECT indexname FROM pg_indexes
        WHERE schemaname = 'public'
          AND indexname IN (
              'idx_it_tickets_status_priority_updated',
              'idx_it_tickets_institute_status_updated',
              'idx_it_tickets_active_sla_due',
              'idx_it_msg_ticket_type_created',
              'idx_institute_domains_active_lower'
          );
        """
    )
    found = {r["indexname"] for r in (idx_rows or [])}
    assert len(found) == 5, f"Expected all 5 perf indexes, found {found}"


def test_new_security_and_compat_routes_registered():
    """Verify read-all alerts and attachment delete endpoints are mounted and CORS allows explicit headers."""
    paths = {r.path for r in app.routes}
    assert "/api/platform/compat/admin-system-alerts/read-all" in paths
    assert "/api/platform/tickets/{ticket_id}/attachments/{attachment_id}" in paths
    assert "/api/admin/tickets/{ticket_id}/attachments/{attachment_id}" in paths

    import app.main as main_mod
    cors_src = inspect.getsource(main_mod.DynamicCustomDomainCorsMiddleware)
    assert 'or "*"' not in cors_src, "Credentialed CORS must not fall back to literal '*'"


def test_partner_cannot_read_raw_container_logs():
    """Non-root partner user must receive 403 when calling /api/admin/infra/containers/*/logs."""
    jti = str(uuid.uuid4())
    owner = exec_one_sync(
        "SELECT id::text, email FROM public.platform_users WHERE is_platform_owner = TRUE AND status = 'active' LIMIT 1;"
    )
    if not owner:
        return
    try:
        exec_sql_sync(
            "INSERT INTO public.platform_admin_sessions (platform_user_id, token_jti, mfa_verified, expires_at) VALUES (%s::uuid, %s, TRUE, NOW() + INTERVAL '1 hour');",
            (owner["id"], jti),
            fetch=False,
        )
        tok, _ = _mint_platform_jwt(
            user_id=owner["id"],
            email=owner["email"],
            jti=jti,
            roles=[{"is_system_owner": False}],
            partner_id=str(uuid.uuid4()),
        )
        client = TestClient(app)
        resp = client.get(
            "/api/admin/institutes/infra/containers/edushamiit-api/logs",
            headers={"Authorization": f"Bearer {tok}"},
        )
        assert resp.status_code in (401, 403), f"Expected 401/403, got {resp.status_code}: {resp.text}"
    finally:
        exec_sql_sync("DELETE FROM public.platform_admin_sessions WHERE token_jti = %s;", (jti,), fetch=False)
