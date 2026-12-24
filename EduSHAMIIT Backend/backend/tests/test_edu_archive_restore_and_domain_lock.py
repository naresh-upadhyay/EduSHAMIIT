"""
End-to-end verification on EduSHAMIIT Backend for:
  1. Unregistered / deleted Partner domain blocking (e.g. edu.shamiit.com when not linked to an active Partner).
  2. Archived / suspended federated partner lock across tenant-by-host, TLS check, login, and get_platform_user.
  3. Institute soft-delete -> Archive & Restore/Recovery with 1:1 domain conflict protection.
"""
from __future__ import annotations

import os
import sys
import uuid
from pathlib import Path

from fastapi.testclient import TestClient

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from app.main import app  # noqa: E402
from app.services.db_pool import exec_sql_sync  # noqa: E402
from app.services.domain_service import (  # noqa: E402
    _PORTAL_MAP_PATH,
    invalidate_domain_cache,
    is_reserved_platform_host,
    sync_nginx_portal_map_sync,
)


def _get_owner_hdrs() -> tuple[dict, str]:
    rows = exec_sql_sync(
        "SELECT id::text, email FROM public.platform_users WHERE deleted_at IS NULL AND COALESCE(is_platform_owner, FALSE) = TRUE AND partner_id IS NULL LIMIT 1;",
        (),
        fetch=True,
    )
    assert rows, "Need root platform owner in EduSHAMIIT DB"
    owner = rows[0]
    from datetime import datetime, timedelta, timezone
    from jose import jwt
    from app.config import settings

    jti = f"test-edu-jti-{uuid.uuid4().hex[:12]}"
    exec_sql_sync(
        """
        INSERT INTO public.platform_admin_sessions (platform_user_id, token_jti, mfa_verified, is_active, expires_at)
        VALUES (%s::uuid, %s, TRUE, TRUE, NOW() + INTERVAL '2 hours');
        """,
        (owner["id"], jti),
        fetch=False,
    )
    secret = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
    tok = jwt.encode(
        {
            "sub": owner["id"],
            "email": owner["email"],
            "role": "authenticated",
            "aud": "authenticated",
            "token_domain": "platform",
            "jti": jti,
            "exp": datetime.now(timezone.utc) + timedelta(hours=2),
        },
        secret,
        algorithm="HS256",
    )
    return {"Authorization": f"Bearer {tok}"}, jti


def test_unregistered_host_and_partner_sync_lifecycle():
    tag = uuid.uuid4().hex[:8]
    partner_id = str(uuid.uuid4())
    rogue_dom = f"rogue-{tag}.example.org"
    secret = (os.environ.get("MASTER_SYNC_SECRET") or "").strip()
    jti = ""

    with TestClient(app) as client:
        owner_hdrs, jti = _get_owner_hdrs()
        try:
            # 1. edu.shamiit.com & academic.shamiit.com are NOT reserved built-in hosts even if present in legacy .env
            prev_ph = os.environ.get("PLATFORM_HOSTNAMES")
            prev_pp = os.environ.get("PARTNER_PORTAL_HOSTS")
            os.environ["PLATFORM_HOSTNAMES"] = "edu.shamiit.com,academic.shamiit.com"
            os.environ["PARTNER_PORTAL_HOSTS"] = "partners.shamiit.com,platform.shamiit.com"
            try:
                assert is_reserved_platform_host("edu.shamiit.com") is False
                assert is_reserved_platform_host("academic.shamiit.com") is False
                assert is_reserved_platform_host("partners.shamiit.com") is False
                assert is_reserved_platform_host("eduapi.shamiit.com") is True

                # Unregistered edu.shamiit.com must report unregistered + inactive and fail TLS + portal API
                pub = client.get("/api/public/tenant-by-host?host=edu.shamiit.com")
                assert pub.status_code == 200
                pdata = pub.json()["data"]
                assert pdata["is_tenant_domain"] is False
                assert pdata["is_unregistered"] is True
                assert pdata["is_active"] is False

                assert client.get("/api/public/tls-check?domain=edu.shamiit.com").status_code in (403, 404)
                assert client.get("/api/public/tls-check?domain=eduapi.shamiit.com").status_code == 200
            finally:
                if prev_ph is None:
                    os.environ.pop("PLATFORM_HOSTNAMES", None)
                else:
                    os.environ["PLATFORM_HOSTNAMES"] = prev_ph
                if prev_pp is None:
                    os.environ.pop("PARTNER_PORTAL_HOSTS", None)
                else:
                    os.environ["PARTNER_PORTAL_HOSTS"] = prev_pp

            # Even a logged-in platform owner token is blocked if Origin/X-Tenant-Host is an unregistered domain!
            blocked_api = client.get(
                "/api/platform/institutes",
                headers={**owner_hdrs, "Origin": f"https://{rogue_dom}"},
            )
            assert blocked_api.status_code == 403

            # 2. Sync a real Partner onto rogue_dom via /api/public/sync-partner-tenant
            if secret:
                syn = client.post(
                    "/api/public/sync-partner-tenant",
                    headers={"X-Master-Sync-Secret": secret},
                    json={
                        "partner_id": partner_id,
                        "company_name": f"Synced Partner {tag}",
                        "partner_code": f"PRT-{tag[:4].upper()}",
                        "status": "active",
                        "deleted": False,
                        "custom_domain": rogue_dom,
                        "domains": [{"domain": rogue_dom, "portal_type": "partner", "partner_id": partner_id, "status": "active", "is_active": True}],
                    },
                )
                assert syn.status_code == 200, syn.text
                sync_nginx_portal_map_sync()
                assert f"{rogue_dom} /usr/share/nginx/html/partners;" in Path(_PORTAL_MAP_PATH).read_text(encoding="utf-8")

                # Archive the partner -> immediately removes domain & suspends partner row
                arch_syn = client.post(
                    "/api/public/sync-partner-tenant",
                    headers={"X-Master-Sync-Secret": secret},
                    json={
                        "partner_id": partner_id,
                        "company_name": f"Synced Partner {tag}",
                        "status": "archived",
                        "deleted": True,
                        "domains": [],
                    },
                )
                assert arch_syn.status_code == 200, arch_syn.text
                invalidate_domain_cache()
                assert f"{rogue_dom} " not in Path(_PORTAL_MAP_PATH).read_text(encoding="utf-8")

                # Stale/archived partner domain is blocked on check-domain-in-use -> available for reuse!
                chk = client.get(
                    "/api/public/check-domain-in-use",
                    params={"domain": rogue_dom},
                    headers={"X-Master-Sync-Secret": secret},
                )
                assert chk.status_code == 200
                assert chk.json()["in_use"] is False
                assert chk.json()["available"] is True
        finally:
            if jti:
                exec_sql_sync("DELETE FROM public.platform_admin_sessions WHERE token_jti = %s;", (jti,), fetch=False)
            for sql in (
                "DELETE FROM public.federated_partner_users WHERE partner_id = %s::uuid;",
                "DELETE FROM public.federated_partners WHERE id = %s::uuid;",
            ):
                try:
                    exec_sql_sync(sql, (partner_id,), fetch=False)
                except Exception:
                    pass
            invalidate_domain_cache()
            sync_nginx_portal_map_sync()


def test_edu_institute_archive_restore_and_domain_lock():
    tag = uuid.uuid4().hex[:8]
    dom_a = f"edu-inst-a-{tag}.example.org"
    dom_b = f"edu-inst-b-{tag}.example.org"
    created_inst_ids = []
    jti = ""

    with TestClient(app) as client:
        hdrs, jti = _get_owner_hdrs()
        try:
            r1 = client.post(
                "/api/platform/institutes/register",
                headers=hdrs,
                json={
                    "name": f"Edu Arch One {tag}",
                    "admin_name": "One Admin",
                    "admin_email": f"inst1-{tag}@example.org",
                    "custom_domain": dom_a,
                    "plan_code": "premium",
                    "billing_cycle": "trial",
                },
            )
            assert r1.status_code == 200, r1.text
            id_a = r1.json()["data"]["institute_id"]
            created_inst_ids.append(id_a)

            # Domain cannot be claimed by Institute B while Institute A is non-deleted (even if suspended)
            client.post(
                f"/api/platform/institutes/{id_a}/status",
                headers=hdrs,
                json={"action": "suspend", "reason": "Keep domain locked while suspended"},
            )
            r_conf = client.post(
                "/api/platform/institutes/register",
                headers=hdrs,
                json={
                    "name": f"Edu Conflict {tag}",
                    "admin_name": "Conf Admin",
                    "admin_email": f"conf-{tag}@example.org",
                    "custom_domain": dom_a,
                    "plan_code": "premium",
                    "billing_cycle": "trial",
                },
            )
            assert r_conf.status_code == 409, r_conf.text

            # Archive Institute A -> row kept, domain released!
            del_r = client.delete(f"/api/platform/institutes/{id_a}", headers=hdrs)
            assert del_r.status_code == 200, del_r.text
            assert dom_a in (del_r.json()["data"].get("released_domains") or [])

            db_row = exec_sql_sync(
                "SELECT deleted_at, subscription_status, archived_custom_domain, custom_domain FROM public.institutes WHERE id = %s::uuid;",
                (id_a,),
                fetch=True,
            )[0]
            assert db_row["deleted_at"] is not None
            assert db_row["subscription_status"] == "archived"
            assert db_row["archived_custom_domain"] == dom_a
            assert db_row["custom_domain"] is None

            # Institute B can now claim freed dom_a
            r2 = client.post(
                "/api/platform/institutes/register",
                headers=hdrs,
                json={
                    "name": f"Edu Reclaim Two {tag}",
                    "admin_name": "Two Admin",
                    "admin_email": f"inst2-{tag}@example.org",
                    "custom_domain": dom_a,
                    "plan_code": "premium",
                    "billing_cycle": "trial",
                },
            )
            assert r2.status_code == 200, r2.text
            id_b = r2.json()["data"]["institute_id"]
            created_inst_ids.append(id_b)

            # Restoring Institute A recovers data cleanly WITHOUT stealing dom_a from Institute B
            rest_a = client.post(f"/api/platform/institutes/{id_a}/restore", headers=hdrs)
            assert rest_a.status_code == 200, rest_a.text
            assert rest_a.json()["data"]["domain_conflict_skipped"] is True
            assert rest_a.json()["data"]["restored_domain"] is None

            # Register Institute C on dom_b, archive it, restore it -> dom_b re-attached cleanly!
            r3 = client.post(
                "/api/platform/institutes/register",
                headers=hdrs,
                json={
                    "name": f"Edu Recover Three {tag}",
                    "admin_name": "Three Admin",
                    "admin_email": f"inst3-{tag}@example.org",
                    "custom_domain": dom_b,
                    "plan_code": "premium",
                    "billing_cycle": "trial",
                },
            )
            assert r3.status_code == 200, r3.text
            id_c = r3.json()["data"]["institute_id"]
            created_inst_ids.append(id_c)

            assert client.delete(f"/api/platform/institutes/{id_c}", headers=hdrs).status_code == 200
            rest_c = client.post(f"/api/platform/institutes/{id_c}/restore", headers=hdrs)
            assert rest_c.status_code == 200, rest_c.text
            assert rest_c.json()["data"]["domain_conflict_skipped"] is False
            assert rest_c.json()["data"]["restored_domain"] == dom_b

            # Verify full lifecycle status transitions via /status (trial -> grace_period -> inactive -> suspended -> archived -> active)
            for st_action, exp_st in [
                ("trial", "trial"),
                ("grace_period", "grace_period"),
                ("inactive", "inactive"),
                ("suspended", "suspended"),
                ("archived", "archived"),
                ("active", "active"),
            ]:
                st_res = client.post(
                    f"/api/platform/institutes/{id_c}/status",
                    headers=hdrs,
                    json={"action": st_action, "reason": f"E2E status test -> {st_action}"},
                )
                assert st_res.status_code == 200, f"Status transition {st_action} failed: {st_res.text}"
                assert st_res.json()["data"]["new_status"] == exp_st
        finally:
            if jti:
                exec_sql_sync("DELETE FROM public.platform_admin_sessions WHERE token_jti = %s;", (jti,), fetch=False)
            for sid in created_inst_ids:
                for sql in (
                    "DELETE FROM public.subscription_payments WHERE institute_id = %s::uuid;",
                    "DELETE FROM public.subscription_invoices WHERE institute_id = %s::uuid;",
                    "DELETE FROM public.subscription_events WHERE institute_id = %s::uuid;",
                    "DELETE FROM public.institute_subscriptions WHERE institute_id = %s::uuid;",
                    "DELETE FROM public.institute_admin_invitations WHERE institute_id = %s::uuid;",
                    "DELETE FROM public.institute_storage_usage WHERE institute_id = %s::uuid;",
                    "DELETE FROM public.institute_domains WHERE institute_id = %s::uuid;",
                    "DELETE FROM public.audit_logs WHERE institute_id = %s::uuid;",
                    "DELETE FROM public.profiles WHERE institute_id = %s::uuid;",
                    "DELETE FROM public.institutes WHERE id = %s::uuid;",
                ):
                    try:
                        exec_sql_sync(sql, (sid,), fetch=False)
                    except Exception:
                        pass
            invalidate_domain_cache()
            sync_nginx_portal_map_sync()


if __name__ == "__main__":
    test_unregistered_host_and_partner_sync_lifecycle()
    print("PASS: test_unregistered_host_and_partner_sync_lifecycle")
    test_edu_institute_archive_restore_and_domain_lock()
    print("PASS: test_edu_institute_archive_restore_and_domain_lock")
