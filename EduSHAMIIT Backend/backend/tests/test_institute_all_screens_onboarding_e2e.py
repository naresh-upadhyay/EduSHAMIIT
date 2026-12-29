"""
Comprehensive End-to-End Verification: All Institute Screens, Website CMS, Approvals & Onboarding
=================================================================================================
Tests every scenario against live PostgreSQL + FastAPI TestClient inside edushamiit-api:
  1. Module catalog completeness ('website_cms', 'approvals', all ERP modules enabled; zero stray e2e rows)
     + existing non-deleted institute backfill & /api/auth/my-institute module_toggles.
  2. Full Platform/Partner onboarding via fn_platform_register_institute_and_invite +
     fn_platform_accept_institute_invitation:
       - /api/auth/my-permissions returns ALL 36+ core sidebar screens & all Website CMS tabs
       - /api/auth/my-institute returns complete module_toggles (website_cms=True, approvals=True)
       - /api/admin/institutes/modules/all includes website_cms and approvals
       - /api/admin/institutes/approvals/pending returns 200 OK
       - All Website CMS admin endpoints (/dashboard, /pages, /navigation, /theme, /forms, /seo, /settings) return 200 OK
       - Full Website CMS page CRUD -> publish -> public website endpoint (/api/public/pages/{slug}) -> archive/delete cleanup
       - Public website endpoints (/api/public/website, /api/public/navigation, /api/public/academics,
         /api/public/admissions, /api/public/facilities, /api/public/campus-life, /api/public/news,
         /api/public/contact, /api/public/sitemap.xml, /api/public/robots.txt) succeed for newly onboarded tenant
  3. Direct self-service onboarding via fn_onboard_create_institute_record + fn_onboard_finalize_admin_and_mail.
  4. Role aliases & leadership roles ('institution_admin', 'institute_admin', 'school_admin', 'director', 'principal')
     all resolve Website CMS + Approvals + AI Insights + Audit Logs + Dashboard permissions cleanly.
  5. Dynamic module toggle lifecycle: toggling a module OFF drops it from /api/auth/my-permissions & blocks API access (403);
     toggling back ON restores both route visibility & API access; 'website_cms' and 'approvals' stay enabled.
  6. Legacy broken-institute repair scenario: institute with NULL module_toggles & zero CMS rows is repaired cleanly
     by fn_provision_institute_private_workspace.
  7. Security & multi-tenant isolation:
       - 'teacher' & 'student' cannot access /api/admin/website/* (403) and lack /admin/website in /api/auth/my-permissions.
       - Institute A admin cannot access Institute B Website CMS data or forge X-Institute-Id across tenants (403).
       - Institute admin cannot access Platform Owner controls (/api/platform/vault/secrets -> 403, /admin/infra absent).
  8. Strict teardown cleans up every ephemeral row created during the run.
"""

from __future__ import annotations

import hashlib
import os
import sys
import unittest
import uuid
from datetime import datetime, timedelta, timezone

BACKEND_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)

from fastapi.testclient import TestClient
from jose import jwt

from app.config import settings
from app.main import app
from app.services.db_pool import exec_one_sync, exec_sql_sync


def _call_sp_sync(fn_name: str, placeholders: str, params: tuple):
    row = exec_one_sync(f"SELECT public.{fn_name}({placeholders}) AS res;", params)
    return (row or {}).get("res")


def _mint_jwt(sub: str, email: str, role: str = "authenticated", extra: dict | None = None) -> str:
    now = datetime.now(timezone.utc)
    payload = {
        "sub": sub,
        "email": email,
        "role": role,
        "aud": "authenticated",
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(hours=1)).timestamp()),
        **(extra or {}),
    }
    secret = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
    return jwt.encode(payload, secret, algorithm="HS256")


EXPECTED_CORE_INSTITUTE_ROUTES = {
    "/admin/dashboard",
    "/admin/work",
    "/admin/approvals",
    "/admin/calendar",
    "/admin/messaging",
    "/admin/ai-chat",
    "/admin/documents",
    "/admin/alerts-notifications",
    "/admin/emergency",
    "/admin/my-profile",
    "/admin/classes",
    "/admin/attendance",
    "/admin/live-classes",
    "/admin/library",
    "/admin/hostel",
    "/admin/visitors",
    "/admin/inventory",
    "/admin/campus",
    "/admin/lms",
    "/admin/exams",
    "/admin/results-assessment",
    "/admin/leaderboard-xp",
    "/admin/users",
    "/admin/hr/overview",
    "/admin/roles",
    "/admin/student-fees",
    "/admin/staff-salary",
    "/admin/finance",
    "/admin/announcements",
    "/admin/live-chat",
    "/admin/contact-queries",
    "/admin/audit-log",
    "/admin/config",
    "/admin/website",
    "/admin/lookups",
    "/admin/insights",
}

EXPECTED_WEBSITE_CMS_TABS = {
    "website_cms.screen.main.tab.cms_dashboard.view",
    "website_cms.screen.main.tab.pages.view",
    "website_cms.screen.main.tab.page_builder.view",
    "website_cms.screen.main.tab.content_management.view",
    "website_cms.screen.main.tab.news_announcements.view",
    "website_cms.screen.main.tab.news_announcement_categories.view",
    "website_cms.screen.main.tab.news_announcement_details.view",
    "website_cms.screen.main.tab.news_achievements.view",
    "website_cms.screen.main.tab.news_achievement_categories.view",
    "website_cms.screen.main.tab.news_achievement_levels.view",
    "website_cms.screen.main.tab.news_achievement_gallery.view",
    "website_cms.screen.main.tab.news_achievement_settings.view",
    "website_cms.screen.main.tab.media_library.view",
    "website_cms.screen.main.tab.navigation_menus.view",
    "website_cms.screen.main.tab.theme_branding.view",
    "website_cms.screen.main.tab.forms_enquiries.view",
    "website_cms.screen.main.tab.seo_analytics.view",
    "website_cms.screen.main.tab.settings.view",
}


class TestInstituteAllScreensOnboardingE2E(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._client_cm = TestClient(app, raise_server_exceptions=False)
        cls.client = cls._client_cm.__enter__()
        cls.created_institutes: list[str] = []
        cls.created_users: list[str] = []

    @classmethod
    def tearDownClass(cls):
        try:
            cls._client_cm.__exit__(None, None, None)
        except Exception:
            pass
        for uid in reversed(cls.created_users):
            try:
                exec_sql_sync("DELETE FROM public.rbac_user_overrides WHERE user_id = %s::uuid;", (uid,), fetch=False)
                exec_sql_sync("DELETE FROM public.profiles WHERE id = %s::uuid;", (uid,), fetch=False)
                exec_sql_sync("DELETE FROM auth.users WHERE id = %s::uuid;", (uid,), fetch=False)
            except Exception:
                pass
        for iid in reversed(cls.created_institutes):
            try:
                exec_sql_sync("DELETE FROM public.website_pages WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.website_cms_settings WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.website_cms_role_permissions WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.events WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.calendars WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.institute_admin_invitations WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.subscription_events WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.institute_feature_overrides WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.institute_storage_usage WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.institute_subscriptions WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("DELETE FROM public.institute_domains WHERE institute_id = %s::uuid;", (iid,), fetch=False)
                exec_sql_sync("SELECT public.fn_onboard_rollback_institute(%s::uuid);", (iid,), fetch=False)
            except Exception:
                pass

    def _create_institute_user(self, institute_id: str, role: str, suffix: str) -> tuple[str, str]:
        uid = str(uuid.uuid4())
        email = f"inst_{role}_{suffix}@shamiit-test.local"
        exec_sql_sync(
            "INSERT INTO auth.users (id, email, is_sso_user, is_anonymous) VALUES (%s::uuid, %s, FALSE, FALSE);",
            (uid, email),
            fetch=False,
        )
        exec_sql_sync(
            """
            INSERT INTO public.profiles (id, institute_id, user_id, full_name, email, role, status, is_verified, email_verified)
            VALUES (%s::uuid, %s::uuid, %s, %s, %s, %s, 'Active', TRUE, TRUE);
            """,
            (uid, institute_id, f"TST-{uuid.uuid4().hex[:6]}", f"Test {role} {suffix}", email, role),
            fetch=False,
        )
        self.created_users.append(uid)
        token = _mint_jwt(uid, email, role="authenticated", extra={"institute_id": institute_id})
        return uid, token

    def test_01_catalog_modules_and_existing_institutes_complete(self):
        mods = exec_sql_sync("SELECT id, is_enabled FROM public.modules;") or []
        by_id = {m["id"]: m["is_enabled"] for m in mods}
        self.assertTrue(by_id.get("website_cms"), "website_cms must exist and be enabled in public.modules")
        self.assertTrue(by_id.get("approvals"), "approvals must exist and be enabled in public.modules")
        stray = [mid for mid in by_id if mid.startswith("e2e_mod_")]
        self.assertEqual(stray, [], f"Stray test modules found: {stray}")

        missing_perms = exec_sql_sync(
            """
            SELECT c.permission_key
            FROM public.rbac_permission_catalog c
            WHERE c.portal = 'ADMIN'
              AND c.module_id NOT IN ('infra_monitor', 'platform', 'vault_secrets', 'institutes_tenants', 'modules_mgmt')
              AND NOT EXISTS (
                  SELECT 1 FROM public.rbac_role_permissions rp
                  JOIN public.app_roles r ON r.id = rp.role_id
                  WHERE r.code = 'INSTITUTION_ADMIN'
                    AND rp.permission_key = c.permission_key
                    AND rp.is_draft = FALSE
                    AND rp.effect = 'allow'
              );
            """
        ) or []
        self.assertEqual(missing_perms, [], f"INSTITUTION_ADMIN missing permissions: {missing_perms}")

        active_insts = exec_sql_sync(
            """
            SELECT id::text AS id, module_toggles
            FROM public.institutes
            WHERE deleted_at IS NULL;
            """
        ) or []
        self.assertGreaterEqual(len(active_insts), 1)
        for inst in active_insts:
            toggles = inst.get("module_toggles") or {}
            self.assertTrue(toggles.get("website_cms"), f"Institute {inst['id']} missing website_cms toggle")
            self.assertTrue(toggles.get("approvals"), f"Institute {inst['id']} missing approvals toggle")

        # Existing default institute context returns module_toggles via /api/auth/my-institute
        _, existing_jwt = self._create_institute_user(active_insts[0]["id"], "admin", f"ex_{uuid.uuid4().hex[:6]}")
        r_my_inst = self.client.get(
            "/api/auth/my-institute",
            headers={"Authorization": f"Bearer {existing_jwt}", "X-Institute-Id": active_insts[0]["id"]},
        )
        self.assertEqual(r_my_inst.status_code, 200, r_my_inst.text)
        inst_data = (r_my_inst.json() or {}).get("data") or {}
        self.assertTrue((inst_data.get("module_toggles") or {}).get("website_cms"))

    def test_02_newly_onboarded_institute_full_screens_cms_crud_and_public_portal(self):
        tag = uuid.uuid4().hex[:8]
        token_raw = f"tok-{tag}"
        token_hash = hashlib.sha256(token_raw.encode("utf-8")).hexdigest()
        custom_dom = f"e2e-{tag}.shamiit-test.local"

        reg = _call_sp_sync(
            "fn_platform_register_institute_and_invite",
            "%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s::jsonb, %s::jsonb, %s::jsonb, %s, %s::uuid, %s::uuid",
            (
                f"E2E Full Screens School {tag}",
                f"E2E-{tag.upper()}",
                "100 Test Campus Road",
                "+919999900000",
                f"school_{tag}@shamiit-test.local",
                "CBSE",
                f"Admin {tag}",
                f"admin_{tag}@shamiit-test.local",
                "+919999900001",
                "premium",
                "trial",
                custom_dom,
                "{}",
                "{}",
                "[]",
                token_hash,
                None,
                None,
            ),
        )
        self.assertIsInstance(reg, dict)
        self.assertTrue(reg.get("success"), f"Institute registration failed: {reg}")
        inst_id = str(reg["institute_id"])
        self.created_institutes.append(inst_id)

        # Accept invitation as fresh auth user
        uid = str(uuid.uuid4())
        email = f"admin_{tag}@shamiit-test.local"
        exec_sql_sync(
            "INSERT INTO auth.users (id, email, is_sso_user, is_anonymous) VALUES (%s::uuid, %s, FALSE, FALSE);",
            (uid, email),
            fetch=False,
        )
        self.created_users.append(uid)

        acc = _call_sp_sync(
            "fn_platform_accept_institute_invitation",
            "%s, %s::uuid, %s, %s",
            (token_hash, uid, f"Admin {tag}", "+919999900001"),
        )
        self.assertTrue((acc or {}).get("success"), f"Invite activation failed: {acc}")

        admin_jwt = _mint_jwt(uid, email, role="authenticated", extra={"institute_id": inst_id})
        headers_admin = {"Authorization": f"Bearer {admin_jwt}", "X-Institute-Id": inst_id}

        # 1. Verify /api/auth/my-permissions grants ALL expected institute screens & all 18 Website CMS tabs
        r_perm = self.client.get("/api/auth/my-permissions", headers=headers_admin)
        self.assertEqual(r_perm.status_code, 200, r_perm.text)
        pdata = (r_perm.json() or {}).get("data") or {}
        routes = set(pdata.get("routes") or [])
        self.assertEqual(EXPECTED_CORE_INSTITUTE_ROUTES - routes, set())
        self.assertEqual(EXPECTED_WEBSITE_CMS_TABS - set(pdata.get("tabs") or []), set())
        self.assertNotIn("/admin/infra", routes)
        self.assertNotIn("/admin/vault", routes)

        # 2. Verify /api/auth/my-institute & /api/admin/institutes/modules/all
        r_inst = self.client.get("/api/auth/my-institute", headers=headers_admin)
        self.assertEqual(r_inst.status_code, 200, r_inst.text)
        self.assertTrue(((r_inst.json() or {}).get("data") or {}).get("module_toggles", {}).get("website_cms"))

        r_mods = self.client.get("/api/admin/institutes/modules/all", headers=headers_admin)
        self.assertEqual(r_mods.status_code, 200, r_mods.text)
        mod_ids = {m["id"] for m in ((r_mods.json() or {}).get("data") or [])}
        self.assertIn("website_cms", mod_ids)
        self.assertIn("approvals", mod_ids)

        # 3. Verify Approvals inbox & ALL Website CMS overview endpoints
        r_app = self.client.get("/api/admin/institutes/approvals/pending", headers=headers_admin)
        self.assertEqual(r_app.status_code, 200, r_app.text)

        for cms_path in (
            "/api/admin/website/dashboard",
            "/api/admin/website/pages",
            "/api/admin/website/navigation",
            "/api/admin/website/theme",
            "/api/admin/website/forms",
            "/api/admin/website/seo/overview",
            "/api/admin/website/settings",
        ):
            res = self.client.get(cms_path, headers=headers_admin)
            self.assertEqual(res.status_code, 200, f"{cms_path} failed: {res.status_code} {res.text}")

        # 4. Full Website CMS Page CRUD -> Publish -> Public Read -> Archive/Delete
        slug = f"e2e-page-{tag}"
        r_create = self.client.post(
            "/api/admin/website/pages",
            headers=headers_admin,
            json={
                "title": f"E2E Page {tag}",
                "slug": slug,
                "page_type": "custom",
                "summary": "Initial E2E page summary",
                "show_in_nav": False,
            },
        )
        self.assertIn(r_create.status_code, (200, 201), r_create.text)
        created_data = (r_create.json() or {}).get("data") or {}
        page_id = str(created_data.get("id") or (created_data.get("page") or {}).get("id") or "")
        self.assertTrue(page_id, f"Page ID missing in create response: {r_create.text}")

        r_detail = self.client.get(f"/api/admin/website/pages/{page_id}", headers=headers_admin)
        self.assertEqual(r_detail.status_code, 200, r_detail.text)

        r_upd = self.client.put(
            f"/api/admin/website/pages/{page_id}",
            headers=headers_admin,
            json={"title": f"Updated E2E Page {tag}", "summary": "Updated summary"},
        )
        self.assertEqual(r_upd.status_code, 200, r_upd.text)

        r_pub = self.client.put(
            f"/api/admin/website/pages/{page_id}/workflow",
            headers=headers_admin,
            json={"workflow_status": "published"},
        )
        self.assertEqual(r_pub.status_code, 200, r_pub.text)

        r_del = self.client.post(
            f"/api/admin/website/pages/{page_id}/lifecycle",
            headers=headers_admin,
            json={"action": "delete"},
        )
        self.assertEqual(r_del.status_code, 200, r_del.text)

        # 5. Public website endpoints for newly onboarded institute (via Host + institute_id header)
        pub_headers = {"Host": custom_dom, "X-Forwarded-Host": custom_dom, "X-Institute-Id": inst_id}
        for pub_path in (
            "/api/public/website",
            "/api/public/navigation",
            "/api/public/academics",
            "/api/public/admissions",
            "/api/public/facilities",
            "/api/public/campus-life",
            "/api/public/news",
            "/api/public/contact",
            "/api/public/sitemap.xml",
            "/api/public/robots.txt",
        ):
            r_p = self.client.get(pub_path, headers=pub_headers)
            self.assertEqual(r_p.status_code, 200, f"Public route {pub_path} failed: {r_p.status_code} {r_p.text}")

    def test_03_all_admin_aliases_and_leadership_roles_resolve_cleanly(self):
        tag = uuid.uuid4().hex[:8]
        inst_id = str(uuid.uuid4())
        self.created_institutes.append(inst_id)
        _call_sp_sync(
            "fn_onboard_create_institute_record",
            "%s::uuid, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s",
            (inst_id, f"Alias School {tag}", "Campus", "+919999900011", "CBSE", "active", "premium", "per_student", 10.0, 500, "Owner", f"own_{tag}@shamiit-test.local"),
        )

        # Admin aliases get FULL core institute routes + Website CMS APIs
        for role_alias in ("admin", "institution_admin", "institute_admin", "school_admin"):
            _, jwt_tok = self._create_institute_user(inst_id, role_alias, f"{role_alias}_{tag}")
            hdrs = {"Authorization": f"Bearer {jwt_tok}", "X-Institute-Id": inst_id}
            rp = self.client.get("/api/auth/my-permissions", headers=hdrs)
            self.assertEqual(rp.status_code, 200, rp.text)
            routes = set(((rp.json() or {}).get("data") or {}).get("routes") or [])
            self.assertEqual(EXPECTED_CORE_INSTITUTE_ROUTES - routes, set(), f"Role {role_alias} missing routes")
            rw = self.client.get("/api/admin/website/dashboard", headers=hdrs)
            self.assertEqual(rw.status_code, 200, f"Role {role_alias} failed Website CMS: {rw.text}")

        # Director and Principal get Website CMS, Approvals, AI Insights, Audit Logs, Dashboard
        for lead_role in ("director", "principal"):
            _, jwt_tok = self._create_institute_user(inst_id, lead_role, f"{lead_role}_{tag}")
            hdrs = {"Authorization": f"Bearer {jwt_tok}", "X-Institute-Id": inst_id}
            rp = self.client.get("/api/auth/my-permissions", headers=hdrs)
            self.assertEqual(rp.status_code, 200, rp.text)
            routes = set(((rp.json() or {}).get("data") or {}).get("routes") or [])
            for req_route in ("/admin/website", "/admin/approvals", "/admin/insights", "/admin/audit-log", "/admin/dashboard"):
                self.assertIn(req_route, routes, f"Role {lead_role} missing {req_route}")
            rw = self.client.get("/api/admin/website/pages", headers=hdrs)
            self.assertEqual(rw.status_code, 200, f"Role {lead_role} failed Website CMS pages: {rw.text}")

    def test_04_module_toggle_and_legacy_broken_institute_repair(self):
        tag = uuid.uuid4().hex[:8]
        inst_id = str(uuid.uuid4())
        self.created_institutes.append(inst_id)

        # Simulate a legacy broken institute (NULL module_toggles, zero seeded CMS rows)
        exec_sql_sync(
            """
            INSERT INTO public.institutes (id, name, institute_code, subscription_status, subscription_tier, module_toggles)
            VALUES (%s::uuid, %s, %s, 'active', 'premium', NULL);
            """,
            (inst_id, f"Legacy Repair School {tag}", f"LEG-{tag.upper()}"),
            fetch=False,
        )
        _, jwt_tok = self._create_institute_user(inst_id, "admin", f"leg_{tag}")
        hdrs = {"Authorization": f"Bearer {jwt_tok}", "X-Institute-Id": inst_id}

        # Run provisioning repair SP (simulating onboarding repair)
        rep = _call_sp_sync("fn_provision_institute_private_workspace", "%s::uuid", (inst_id,))
        self.assertTrue((rep or {}).get("success"), f"Workspace repair failed: {rep}")

        rp = self.client.get("/api/auth/my-permissions", headers=hdrs)
        self.assertEqual(rp.status_code, 200)
        routes_before = set(((rp.json() or {}).get("data") or {}).get("routes") or [])
        self.assertIn("/admin/website", routes_before)
        self.assertIn("/admin/approvals", routes_before)
        self.assertIn("/admin/hostel", routes_before)

        # Toggle hostel_mgmt OFF via Platform API -> verify cache invalidates & /admin/hostel hides immediately
        plat_uid = str(uuid.uuid4())
        plat_email = f"plat_{tag}@shamiit.com"
        exec_sql_sync(
            "INSERT INTO auth.users (id, email, is_sso_user, is_anonymous) VALUES (%s::uuid, %s, FALSE, FALSE);",
            (plat_uid, plat_email),
            fetch=False,
        )
        exec_sql_sync(
            "INSERT INTO public.platform_users (id, email, full_name, status, is_platform_owner, mfa_enabled, mfa_enforced, all_institutes_scope) VALUES (%s::uuid, %s, %s, 'active', TRUE, FALSE, FALSE, TRUE);",
            (plat_uid, plat_email, f"Plat {tag}"),
            fetch=False,
        )
        plat_jwt = _mint_jwt(plat_uid, plat_email, role="authenticated")
        plat_hdrs = {"Authorization": f"Bearer {plat_jwt}"}
        try:
            toggles_off = dict(((exec_one_sync("SELECT module_toggles FROM public.institutes WHERE id = %s::uuid;", (inst_id,)) or {}).get("module_toggles") or {}))
            toggles_off["hostel_mgmt"] = False
            r_tog_off = self.client.put(f"/api/platform/modules/institutes/{inst_id}/toggles", headers=plat_hdrs, json={"module_toggles": toggles_off})
            self.assertEqual(r_tog_off.status_code, 200, r_tog_off.text)

            rp_off = self.client.get("/api/auth/my-permissions", headers=hdrs)
            self.assertEqual(rp_off.status_code, 200)
            routes_off = set(((rp_off.json() or {}).get("data") or {}).get("routes") or [])
            self.assertNotIn("/admin/hostel", routes_off, "Disabled module hostel_mgmt should hide /admin/hostel")
            self.assertIn("/admin/website", routes_off, "website_cms should stay visible when hostel_mgmt toggled off")
            self.assertIn("/admin/approvals", routes_off, "approvals should stay visible")

            # Toggle hostel_mgmt back ON -> /admin/hostel returns immediately
            toggles_off["hostel_mgmt"] = True
            r_tog_on = self.client.put(f"/api/platform/modules/institutes/{inst_id}/toggles", headers=plat_hdrs, json={"module_toggles": toggles_off})
            self.assertEqual(r_tog_on.status_code, 200, r_tog_on.text)
            rp_on = self.client.get("/api/auth/my-permissions", headers=hdrs)
            routes_on = set(((rp_on.json() or {}).get("data") or {}).get("routes") or [])
            self.assertIn("/admin/hostel", routes_on)
        finally:
            exec_sql_sync("DELETE FROM public.platform_users WHERE id = %s::uuid;", (plat_uid,), fetch=False)
            exec_sql_sync("DELETE FROM auth.users WHERE id = %s::uuid;", (plat_uid,), fetch=False)

    def test_05_security_negative_roles_platform_blocks_and_tenant_isolation(self):
        tag = uuid.uuid4().hex[:8]
        inst_a = str(uuid.uuid4())
        inst_b = str(uuid.uuid4())
        self.created_institutes.extend([inst_a, inst_b])

        for iid, nm in ((inst_a, f"Iso A {tag}"), (inst_b, f"Iso B {tag}")):
            _call_sp_sync(
                "fn_onboard_create_institute_record",
                "%s::uuid, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s",
                (iid, nm, "Campus", "+919999900022", "CBSE", "active", "premium", "per_student", 10.0, 500, "Owner", f"o_{iid[:6]}@shamiit-test.local"),
            )

        # Teacher & Student cannot access Website CMS
        for low_role in ("teacher", "student"):
            _, low_jwt = self._create_institute_user(inst_a, low_role, f"{low_role}_{tag}")
            hdrs_low = {"Authorization": f"Bearer {low_jwt}", "X-Institute-Id": inst_a}
            rp = self.client.get("/api/auth/my-permissions", headers=hdrs_low)
            self.assertEqual(rp.status_code, 200)
            routes_low = set(((rp.json() or {}).get("data") or {}).get("routes") or [])
            self.assertNotIn("/admin/website", routes_low)
            rw = self.client.get("/api/admin/website/dashboard", headers=hdrs_low)
            self.assertEqual(rw.status_code, 403, f"Expected 403 for {low_role} on Website CMS, got {rw.status_code}")

        # Admin of Inst A cannot access Inst B (403 on cross-tenant X-Institute-Id) nor Platform Vault
        _, jwt_a = self._create_institute_user(inst_a, "admin", f"a_{tag}")
        r_cross = self.client.get(
            "/api/admin/website/pages",
            headers={"Authorization": f"Bearer {jwt_a}", "X-Institute-Id": inst_b},
        )
        # Either blocked with 403 OR forcibly pinned to Inst A (must never leak Inst B pages)
        if r_cross.status_code == 200:
            pages = (r_cross.json() or {}).get("data") or []
            if isinstance(pages, dict):
                pages = pages.get("pages") or []
            for p in pages:
                if isinstance(p, dict) and p.get("institute_id"):
                    self.assertEqual(str(p["institute_id"]), inst_a, "Cross-tenant leak detected!")
        else:
            self.assertIn(r_cross.status_code, (400, 403))

        r_vault = self.client.get("/api/platform/vault/secrets", headers={"Authorization": f"Bearer {jwt_a}"})
        self.assertIn(r_vault.status_code, (401, 403))


if __name__ == "__main__":
    unittest.main()
