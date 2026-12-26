"""
E2E Verification: Partner & Institute Dynamic Public Website CMS
================================================================
Tests DB SSOT (`public.public_website_configs` + `fn_get_public_website_config` / `fn_upsert_public_website_config`),
API endpoints (`/api/platform/website/*`, `/api/public/website-config`, `/api/admin/system-config/public`),
and strict cross-partner / non-owned institute tenant isolation (403).
All ephemeral records are cleaned up in `finally` blocks so zero test data persists.
"""
from __future__ import annotations

import uuid
from datetime import datetime, timedelta, timezone

from fastapi.testclient import TestClient

from app.main import app
from app.platform.auth import _mint_platform_jwt
from app.services.db_pool import exec_sql_sync


def _seed_partner(label: str, domain: str):
    tag = uuid.uuid4().hex[:8]
    partner_id = str(uuid.uuid4())
    user_id = str(uuid.uuid4())
    email = f"webcms_{label}_{tag}@test.local"
    jti = str(uuid.uuid4())

    exec_sql_sync(
        """
        INSERT INTO public.federated_partners (id, partner_code, company_name, owner_email, primary_domain, status)
        VALUES (%s::uuid, %s, %s, %s, %s, 'Active');
        """,
        (partner_id, f"WEB-{label.upper()}-{tag[:4]}", f"Partner {label} {tag}", email, domain),
        fetch=False,
    )
    exec_sql_sync(
        """
        INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
        VALUES (%s::uuid, '00000000-0000-0000-0000-000000000000'::uuid, 'authenticated', 'authenticated', %s, '', NOW(), NOW(), NOW())
        ON CONFLICT (id) DO NOTHING;
        """,
        (user_id, email),
        fetch=False,
    )
    exec_sql_sync(
        """
        INSERT INTO public.platform_users (id, email, full_name, status, is_platform_owner, all_institutes_scope, partner_id)
        VALUES (%s::uuid, %s, %s, 'active', TRUE, FALSE, %s::uuid);
        """,
        (user_id, email, f"Owner {label}", partner_id),
        fetch=False,
    )
    exec_sql_sync(
        """
        INSERT INTO public.federated_partner_users (platform_user_id, partner_id, email, updated_at)
        VALUES (%s::uuid, %s::uuid, %s, NOW());
        """,
        (user_id, partner_id, email),
        fetch=False,
    )
    role_rows = exec_sql_sync("SELECT id::text FROM public.platform_roles WHERE code = 'PLATFORM_OWNER' LIMIT 1;")
    if role_rows:
        exec_sql_sync(
            "INSERT INTO public.platform_user_roles (platform_user_id, role_id, is_active) VALUES (%s::uuid, %s::uuid, TRUE) ON CONFLICT DO NOTHING;",
            (user_id, role_rows[0]["id"]),
            fetch=False,
        )
    exp = datetime.now(timezone.utc) + timedelta(hours=1)
    exec_sql_sync(
        """
        INSERT INTO public.platform_admin_sessions (platform_user_id, token_jti, ip_address, device_name, browser_name, expires_at)
        VALUES (%s::uuid, %s, '127.0.0.1', 'Pytest', 'TestClient', %s);
        """,
        (user_id, jti, exp),
        fetch=False,
    )
    token, _ = _mint_platform_jwt(
        user_id, email, jti, [{"is_system_owner": True}], mfa_pending=False, partner_id=partner_id
    )
    return {
        "partner_id": partner_id,
        "user_id": user_id,
        "domain": domain,
        "hdr": {"Authorization": f"Bearer {token}"},
    }


def _cleanup_partner(p: dict):
    pid = p["partner_id"]
    uid = p["user_id"]
    exec_sql_sync("DELETE FROM public.public_website_configs WHERE scope_type = 'partner' AND scope_id = %s::uuid;", (pid,), fetch=False)
    exec_sql_sync("DELETE FROM public.platform_admin_sessions WHERE platform_user_id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.platform_user_roles WHERE platform_user_id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.federated_partner_users WHERE platform_user_id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.platform_users WHERE id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM auth.users WHERE id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.federated_partners WHERE id = %s::uuid;", (pid,), fetch=False)


def test_partner_public_website_cms_and_isolation_e2e():
    tag = uuid.uuid4().hex[:8]
    dom_a = f"alpha-{tag}.test.local"
    dom_b = f"beta-{tag}.test.local"
    pa = _seed_partner("alpha", dom_a)
    pb = _seed_partner("beta", dom_b)
    inst_id = str(uuid.uuid4())
    inst_dom = f"campus-{tag}.test.local"

    try:
        exec_sql_sync(
            """
            INSERT INTO public.institutes (id, name, institute_code, partner_id, custom_domain, subscription_status)
            VALUES (%s::uuid, %s, %s, %s::uuid, %s, 'active');
            """,
            (inst_id, f"Campus Alpha {tag}", f"CAMP-{tag[:5]}", pa["partner_id"], inst_dom),
            fetch=False,
        )
        exec_sql_sync(
            """
            INSERT INTO public.institute_domains (institute_id, domain, portal_type, is_primary, is_active, dns_status)
            VALUES (%s::uuid, %s, 'admin', TRUE, TRUE, 'verified');
            """,
            (inst_id, inst_dom),
            fetch=False,
        )

        with TestClient(app) as client:
            # 1. Global public config available unauthenticated
            g_resp = client.get("/api/public/website-config")
            assert g_resp.status_code == 200
            g_data = g_resp.json()["data"]
            assert g_data["scope_type"] == "global"
            assert isinstance(g_data.get("hero_config"), dict)

            # 2. Partner A fetches initial partner config (inherits global + partner identity)
            r_get = client.get("/api/platform/website/config", headers=pa["hdr"])
            assert r_get.status_code == 200
            assert r_get.json()["data"]["scope_type"] == "partner"
            assert r_get.json()["data"]["scope_id"] == pa["partner_id"]

            # 3. Partner A customizes website content dynamically
            payload = {
                "brand_name": f"Alpha Academy Network {tag}",
                "brand_tagline": "Excellence Across Every Campus",
                "primary_color": "#059669",
                "secondary_color": "#0D9488",
                "section_visibility": {"trusted": False, "careers_nav": True},
                "hero_config": {
                    "badge": "Partner Showcase",
                    "headline_line1": "Empower Every",
                    "headline_highlight": f"Alpha School {tag}",
                    "subtitle": "Custom DB hero subtitle",
                },
                "faq_config": {
                    "title": "Alpha Questions",
                    "items": [
                        {"category": "Getting Started", "question": "How fast is Alpha setup?", "answer": "Under 24 hours."}
                    ],
                },
                "privacy_config": {
                    "title": "Alpha Privacy Charter",
                    "intro": "Custom privacy charter for $name.",
                    "sections": [{"title": "Data Protection", "content": "Strict isolation."}],
                },
                "footer_config": {
                    "description": "Custom footer description for Alpha.",
                    "copyright": "© 2026 Alpha Academy",
                },
                "login_config": {
                    "login_title": f"Alpha Custom Login {tag}",
                    "login_subtitle": "Unified Gateway",
                    "login_desc": "Sign in to manage Alpha campuses.",
                },
            }
            r_put = client.put("/api/platform/website/config", json=payload, headers=pa["hdr"])
            assert r_put.status_code == 200, r_put.text
            saved = r_put.json()["data"]
            assert saved["has_custom_override"] is True
            assert saved["brand_name"] == f"Alpha Academy Network {tag}"
            assert saved["primary_color"] == "#059669"
            assert saved["section_visibility"]["trusted"] is False
            assert saved["hero_config"]["headline_highlight"] == f"Alpha School {tag}"

            # 4. Unauthenticated public endpoint resolves customized partner config via host & partner_id
            pub_by_host = client.get(f"/api/public/website-config?host={dom_a}")
            assert pub_by_host.status_code == 200
            assert pub_by_host.json()["data"]["brand_name"] == f"Alpha Academy Network {tag}"
            assert pub_by_host.json()["data"]["faq_config"]["items"][0]["question"] == "How fast is Alpha setup?"

            pub_sys = client.get(f"/api/admin/system-config/public?partner_id={pa['partner_id']}")
            assert pub_sys.status_code == 200
            assert pub_sys.json()["data"]["public_website"]["brand_name"] == f"Alpha Academy Network {tag}"

            compat_pub = client.get(f"/api/platform/compat/admin-system-config/public?partner_id={pa['partner_id']}")
            assert compat_pub.status_code == 200
            assert compat_pub.json()["data"]["public_website"]["footer_config"]["copyright"] == "© 2026 Alpha Academy"

            # 5. Partner A can customize owned Institute X
            r_inst_put = client.put(
                f"/api/platform/website/config?scope_type=institute&scope_id={inst_id}",
                json={"brand_name": f"Campus X Brand {tag}", "primary_color": "#0284C7"},
                headers=pa["hdr"],
            )
            assert r_inst_put.status_code == 200, r_inst_put.text
            assert r_inst_put.json()["data"]["brand_name"] == f"Campus X Brand {tag}"

            # Host resolution for Campus X serves Campus X's institute website
            pub_inst = client.get(f"/api/public/website-config?host={inst_dom}")
            assert pub_inst.status_code == 200
            assert pub_inst.json()["data"]["brand_name"] == f"Campus X Brand {tag}"

            # 6. Strict Tenant Isolation: Partner B CANNOT read/modify Global, Partner A, or Institute X
            assert client.get("/api/platform/website/config?scope_type=global", headers=pb["hdr"]).status_code == 403
            assert client.put(
                f"/api/platform/website/config?scope_type=partner&scope_id={pa['partner_id']}",
                json={"brand_name": "Hijacked"},
                headers=pb["hdr"],
            ).status_code == 403
            assert client.put(
                f"/api/platform/website/config?scope_type=institute&scope_id={inst_id}",
                json={"brand_name": "Hijacked Inst"},
                headers=pb["hdr"],
            ).status_code == 403
            assert client.post(
                f"/api/platform/website/reset?scope_type=institute&scope_id={inst_id}",
                headers=pb["hdr"],
            ).status_code == 403

            # 7. Partner A resets Partner website back to inherited defaults
            r_reset = client.post("/api/platform/website/reset", headers=pa["hdr"])
            assert r_reset.status_code == 200
            assert r_reset.json()["data"]["has_custom_override"] is False
    finally:
        exec_sql_sync("DELETE FROM public.public_website_configs WHERE scope_type = 'institute' AND scope_id = %s::uuid;", (inst_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.institute_domains WHERE institute_id = %s::uuid;", (inst_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.institutes WHERE id = %s::uuid;", (inst_id,), fetch=False)
        _cleanup_partner(pa)
        _cleanup_partner(pb)
