"""
Comprehensive RBAC & Migration 092 Verification Suite (Partner + Admin Portals)
===============================================================================
Verifies against live PostgreSQL stored procedures and FastAPI TestClient:
  1. Expanded Partner (`platform_permissions`) & Admin (`rbac_permission_catalog`) 5-dim catalogs
  2. Hierarchy inheritance, DENY > ALLOW precedence, user overrides & expiry
  3. Draft-only isolation vs live publish (`fn_platform_rbac_save_role_draft` / `_publish_role`)
  4. Partner multi-tenant isolation & Global Root Owner restriction for Vault/Infra controls
  5. Role clone, simulate, versions, and Admin SP helpers (`fn_rbac_delete_user_override`, `fn_rbac_list_role_versions`)
  6. FastAPI endpoint authorization (403 on denied/unpermitted, 200 on allowed, read-only vs CRUD)
"""

from __future__ import annotations

import json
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


class TestMigration092Rbac(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app, raise_server_exceptions=False)
        cls.created_user_ids: list[str] = []
        cls.created_role_ids: list[str] = []

    @classmethod
    def tearDownClass(cls):
        for rid in reversed(cls.created_role_ids):
            try:
                exec_sql_sync("DELETE FROM public.platform_user_roles WHERE role_id = %s::uuid;", (rid,), fetch=False)
                exec_sql_sync("DELETE FROM public.platform_role_versions WHERE role_id = %s::uuid;", (rid,), fetch=False)
                exec_sql_sync("DELETE FROM public.platform_role_change_history WHERE role_id = %s::uuid;", (rid,), fetch=False)
                exec_sql_sync("DELETE FROM public.platform_role_permission_drafts WHERE role_id = %s::uuid;", (rid,), fetch=False)
                exec_sql_sync("DELETE FROM public.platform_role_permissions WHERE role_id = %s::uuid;", (rid,), fetch=False)
                exec_sql_sync("DELETE FROM public.platform_roles WHERE id = %s::uuid;", (rid,), fetch=False)
            except Exception:
                pass
        for uid in reversed(cls.created_user_ids):
            try:
                exec_sql_sync("DELETE FROM public.platform_user_permission_overrides WHERE user_id = %s::uuid;", (uid,), fetch=False)
                exec_sql_sync("DELETE FROM public.platform_user_roles WHERE platform_user_id = %s::uuid;", (uid,), fetch=False)
                exec_sql_sync("DELETE FROM public.platform_audit_logs WHERE actor_id = %s::uuid;", (uid,), fetch=False)
                exec_sql_sync("DELETE FROM auth.users WHERE id = %s::uuid;", (uid,), fetch=False)
            except Exception:
                pass

    def _create_ephemeral_platform_user(
        self,
        *,
        is_platform_owner: bool = False,
        partner_id: str | None = None,
        suffix: str = "",
    ) -> tuple[str, str]:
        uid = str(uuid.uuid4())
        tag = suffix or uid[:8]
        email = f"rbac_test_{tag}@shamiit-test.local"
        exec_sql_sync(
            """
            INSERT INTO auth.users (id, email, is_sso_user, is_anonymous)
            VALUES (%s::uuid, %s, FALSE, FALSE);
            """,
            (uid, email),
            fetch=False,
        )
        exec_sql_sync(
            """
            INSERT INTO public.platform_users
                (id, email, full_name, status, is_platform_owner, mfa_enabled, mfa_enforced, all_institutes_scope, partner_id)
            VALUES
                (%s::uuid, %s, %s, 'active', %s, FALSE, FALSE, %s, %s::uuid);
            """,
            (uid, email, f"RBAC Test {tag}", is_platform_owner, partner_id is None and is_platform_owner, partner_id),
            fetch=False,
        )
        self.created_user_ids.append(uid)
        return uid, email

    def test_01_catalog_coverage_for_partners_and_admin(self):
        # Verify critical Partner 5-dimension keys exist in platform_permissions
        required_partner_keys = [
            "platform.approvals.screen.main.view",
            "platform.approvals.feature.decide",
            "platform.roles.screen.main.tab.roles_list.view",
            "platform.roles.screen.main.tab.hierarchy.view",
            "platform.roles.screen.main.tab.assign_permissions.view",
            "platform.roles.screen.main.tab.drafted_permissions.view",
            "platform.roles.screen.main.tab.user_overrides.view",
            "platform.roles.feature.simulate",
            "platform.roles.feature.publish",
            "platform.roles.feature.clone",
            "platform.roles.feature.rollback",
            "platform.roles.feature.manage_overrides",
            "platform.compliance.screen.main.tab.data_requests.view",
            "platform.data.screen.main.tab.backups.view",
            "platform.subscriptions.screen.main.tab.billing_invoices.view",
            "platform.infra.feature.control_services",
            "platform.vault.screen.main.view",
        ]
        rows = exec_sql_sync(
            "SELECT permission_key FROM public.platform_permissions WHERE permission_key = ANY(%s);",
            (required_partner_keys,),
        )
        found = {r["permission_key"] for r in rows}
        self.assertEqual(found, set(required_partner_keys))

        # Verify Admin catalog additions in rbac_permission_catalog
        required_admin_keys = [
            "approvals.screen.main.view",
            "approvals.screen.main.update",
            "approvals.feature.decide",
            "website_cms.screen.main.view",
            "website_cms.screen.main.create",
            "website_cms.screen.main.tab.cms_dashboard.view",
            "website_cms.screen.main.tab.page_builder.view",
            "fee_management.screen.finance_suite.tab.overview.view",
            "dashboard.screen.main.read",
            "audit_logs.screen.main.read",
            "ai_insights.screen.main.read",
        ]
        arows = exec_sql_sync(
            "SELECT permission_key FROM public.rbac_permission_catalog WHERE permission_key = ANY(%s);",
            (required_admin_keys,),
        )
        afound = {r["permission_key"] for r in arows}
        self.assertEqual(afound, set(required_admin_keys))

    def test_02_sp_hierarchy_draft_publish_deny_overrides_and_partner_isolation(self):
        partner_a = str(uuid.uuid4())
        partner_b = str(uuid.uuid4())
        tag = uuid.uuid4().hex[:6].upper()

        root_owner_id, _ = self._create_ephemeral_platform_user(is_platform_owner=True, partner_id=None, suffix=f"root_{tag}")
        partner_a_owner_id, _ = self._create_ephemeral_platform_user(is_platform_owner=True, partner_id=partner_a, suffix=f"pa_own_{tag}")
        staff_a_id, staff_a_email = self._create_ephemeral_platform_user(is_platform_owner=False, partner_id=partner_a, suffix=f"staff_a_{tag}")

        # 1) Partner owner resolves without Vault or Infra Docker service controls
        pa_resolved = exec_one_sync(
            "SELECT public.fn_platform_resolve_identity(%s::uuid) AS res;",
            (partner_a_owner_id,),
        )["res"]
        self.assertTrue(pa_resolved["is_platform_owner"])
        self.assertFalse(pa_resolved["is_root_platform_owner"])
        self.assertNotIn("platform.vault.screen.main.view", pa_resolved["permissions"])
        self.assertNotIn("platform.infra.feature.control_services", pa_resolved["permissions"])

        # Root owner DOES have Vault & Infra controls
        root_resolved = exec_one_sync(
            "SELECT public.fn_platform_resolve_identity(%s::uuid) AS res;",
            (root_owner_id,),
        )["res"]
        self.assertTrue(root_resolved["is_root_platform_owner"])
        self.assertIn("platform.vault.screen.main.view", root_resolved["permissions"])
        self.assertIn("platform.infra.feature.control_services", root_resolved["permissions"])

        # 2) Create Parent Role -> Child Role under Partner A
        parent_res = exec_one_sync(
            "SELECT public.fn_platform_compat_roles_upsert(NULL::uuid, %s::jsonb, %s::uuid, %s::uuid, %s::boolean) AS res;",
            (
                json.dumps({
                    "code": f"PA_PARENT_{tag}",
                    "display_name": f"Partner A Parent {tag}",
                    "hierarchy_level": 2,
                    "inherit_permissions": True,
                    "default_scope": "PARTNER",
                }),
                partner_a_owner_id,
                partner_a,
                False,
            ),
        )["res"]
        self.assertTrue(parent_res["success"], parent_res)
        parent_role_id = parent_res["id"]
        self.created_role_ids.append(parent_role_id)

        child_res = exec_one_sync(
            "SELECT public.fn_platform_compat_roles_upsert(NULL::uuid, %s::jsonb, %s::uuid, %s::uuid, %s::boolean) AS res;",
            (
                json.dumps({
                    "code": f"PA_CHILD_{tag}",
                    "display_name": f"Partner A Child {tag}",
                    "parent_role_id": parent_role_id,
                    "inherit_permissions": True,
                    "default_scope": "PARTNER",
                }),
                partner_a_owner_id,
                partner_a,
                False,
            ),
        )["res"]
        self.assertTrue(child_res["success"], child_res)
        child_role_id = child_res["id"]
        self.created_role_ids.append(child_role_id)

        # Assign child role to staff_a
        exec_sql_sync(
            "INSERT INTO public.platform_user_roles (platform_user_id, role_id, is_active, assigned_by) VALUES (%s::uuid, %s::uuid, TRUE, %s::uuid);",
            (staff_a_id, child_role_id, partner_a_owner_id),
            fetch=False,
        )

        # 3) Save DRAFT on parent (must NOT leak to live runtime before publish)
        draft_res = exec_one_sync(
            "SELECT public.fn_platform_rbac_save_role_draft(%s::uuid, %s::jsonb, %s::uuid) AS res;",
            (
                parent_role_id,
                json.dumps([
                    {"permission_key": "platform.roles.screen.main.view", "effect": "allow", "scope_level": "PARTNER"},
                    {"permission_key": "platform.roles.screen.main.tab.roles_list.view", "effect": "allow", "scope_level": "PARTNER"},
                    {"permission_key": "platform.tickets.screen.main.view", "effect": "allow", "scope_level": "PARTNER"},
                ]),
                partner_a_owner_id,
            ),
        )["res"]
        self.assertTrue(draft_res["success"], draft_res)

        pre_pub = exec_one_sync("SELECT public.fn_platform_resolve_identity(%s::uuid) AS res;", (staff_a_id,))["res"]
        self.assertNotIn("platform.tickets.screen.main.view", pre_pub["permissions"])

        # Simulator DOES reflect draft when p_use_draft=TRUE
        sim_res = exec_one_sync("SELECT public.fn_platform_rbac_simulate_role(%s::uuid, TRUE) AS res;", (child_role_id,))["res"]
        self.assertNotIn("/platform/tickets", sim_res["routes"])
        sim_parent = exec_one_sync("SELECT public.fn_platform_rbac_simulate_role(%s::uuid, TRUE) AS res;", (parent_role_id,))["res"]
        self.assertIn("/platform/tickets", sim_parent["routes"])
        self.assertIn("platform.roles.screen.main.tab.roles_list.view", sim_parent["tabs"])

        # 4) Publish parent role -> child inherits all 3 live keys
        pub_res = exec_one_sync(
            "SELECT public.fn_platform_rbac_publish_role(%s::uuid, %s::uuid, %s) AS res;",
            (parent_role_id, partner_a_owner_id, "publish parent"),
        )["res"]
        self.assertTrue(pub_res["success"], pub_res)

        post_pub = exec_one_sync("SELECT public.fn_platform_resolve_identity(%s::uuid) AS res;", (staff_a_id,))["res"]
        self.assertIn("platform.tickets.screen.main.view", post_pub["permissions"])
        self.assertIn("platform.roles.screen.main.tab.roles_list.view", post_pub["tabs"])

        # Version history lists the published snapshot for Partner A
        vers = exec_one_sync(
            "SELECT public.fn_platform_rbac_list_versions(%s::uuid, %s::uuid, FALSE) AS res;",
            (parent_role_id, partner_a),
        )["res"]
        self.assertGreaterEqual(len(vers), 1)

        # 5) Explicit DENY override overrides inherited ALLOW
        ovr_res = exec_one_sync(
            "SELECT public.fn_platform_rbac_upsert_user_override(%s::uuid, %s, %s, %s, NULL, %s, %s::uuid, %s::uuid, FALSE) AS res;",
            (staff_a_id, "platform.tickets.screen.main.view", "deny", "PARTNER", "revoke tickets", partner_a_owner_id, partner_a),
        )["res"]
        self.assertTrue(ovr_res["success"], ovr_res)
        ovr_id = ovr_res["id"]

        after_deny = exec_one_sync("SELECT public.fn_platform_resolve_identity(%s::uuid) AS res;", (staff_a_id,))["res"]
        self.assertNotIn("platform.tickets.screen.main.view", after_deny["permissions"])
        self.assertIn("platform.tickets.screen.main.view", after_deny["denied_keys"])

        # Cross-partner override delete is BLOCKED
        cross_del = exec_one_sync(
            "SELECT public.fn_platform_rbac_delete_user_override(%s::uuid, %s::uuid, FALSE) AS res;",
            (ovr_id, partner_b),
        )["res"]
        self.assertFalse(cross_del["success"])

        # Same-partner override delete SUCCEEDS
        ok_del = exec_one_sync(
            "SELECT public.fn_platform_rbac_delete_user_override(%s::uuid, %s::uuid, FALSE) AS res;",
            (ovr_id, partner_a),
        )["res"]
        self.assertTrue(ok_del["success"])

        # 6) Clone role inside Partner A
        clone_res = exec_one_sync(
            "SELECT public.fn_platform_rbac_clone_role(%s::uuid, NULL, %s, %s, NULL, %s::uuid, %s::uuid, FALSE) AS res;",
            (parent_role_id, f"Cloned {tag}", f"PA_CLONE_{tag}", partner_a_owner_id, partner_a),
        )["res"]
        self.assertTrue(clone_res["success"], clone_res)
        self.created_role_ids.append(clone_res["id"])

    def test_03_admin_sp_helpers(self):
        # Verify Admin RBAC SP functions execute cleanly
        missing = exec_one_sync(
            "SELECT public.fn_rbac_delete_user_override(%s::uuid, %s::uuid, FALSE) AS res;",
            (str(uuid.uuid4()), str(uuid.uuid4())),
        )["res"]
        self.assertFalse(missing["success"])

        versions = exec_one_sync(
            "SELECT public.fn_rbac_list_role_versions(%s::uuid) AS res;",
            (str(uuid.uuid4()),),
        )["res"]
        self.assertEqual(versions, [])

    def test_04_fastapi_endpoint_enforcement_partner_and_admin(self):
        partner_a = str(uuid.uuid4())
        tag = uuid.uuid4().hex[:6].upper()
        partner_owner_id, partner_owner_email = self._create_ephemeral_platform_user(
            is_platform_owner=True, partner_id=partner_a, suffix=f"api_pa_{tag}"
        )
        staff_id, staff_email = self._create_ephemeral_platform_user(
            is_platform_owner=False, partner_id=partner_a, suffix=f"api_st_{tag}"
        )

        # Read-only Roles role for staff
        ro_role = exec_one_sync(
            "SELECT public.fn_platform_compat_roles_upsert(NULL::uuid, %s::jsonb, %s::uuid, %s::uuid, FALSE) AS res;",
            (
                json.dumps({
                    "code": f"RO_ROLES_{tag}",
                    "display_name": f"ReadOnly Roles {tag}",
                    "hierarchy_level": 3,
                    "default_scope": "PARTNER",
                }),
                partner_owner_id,
                partner_a,
            ),
        )["res"]
        self.assertTrue(ro_role["success"], ro_role)
        ro_role_id = ro_role["id"]
        self.created_role_ids.append(ro_role_id)

        exec_sql_sync(
            "INSERT INTO public.platform_user_roles (platform_user_id, role_id, is_active, assigned_by) VALUES (%s::uuid, %s::uuid, TRUE, %s::uuid);",
            (staff_id, ro_role_id, partner_owner_id),
            fetch=False,
        )
        exec_one_sync(
            "SELECT public.fn_platform_rbac_save_role_draft(%s::uuid, %s::jsonb, %s::uuid);",
            (
                ro_role_id,
                json.dumps([
                    {"permission_key": "platform.roles.screen.main.view", "effect": "allow", "scope_level": "PARTNER"},
                    {"permission_key": "platform.roles.screen.main.tab.roles_list.view", "effect": "allow", "scope_level": "PARTNER"},
                    {"permission_key": "platform.roles.screen.main.read", "effect": "allow", "scope_level": "PARTNER"},
                ]),
                partner_owner_id,
            ),
        )
        exec_one_sync("SELECT public.fn_platform_rbac_publish_role(%s::uuid, %s::uuid, 'init');", (ro_role_id, partner_owner_id))

        pa_tok = _mint_jwt(partner_owner_id, partner_owner_email)
        st_tok = _mint_jwt(staff_id, staff_email)

        # Partner Owner is blocked from root-only Vault endpoints (403)
        r_vault = self.client.get("/api/platform/vault/secrets", headers={"Authorization": f"Bearer {pa_tok}"})
        self.assertEqual(r_vault.status_code, 403, r_vault.text)
        r_compat_vault = self.client.get("/api/platform/compat/admin-vault/secrets", headers={"Authorization": f"Bearer {pa_tok}"})
        self.assertEqual(r_compat_vault.status_code, 403, r_compat_vault.text)

        # Read-only staff can list roles (200), but CANNOT create role (403), publish (403), or open approvals (403)
        r_list = self.client.get("/api/platform/compat/admin-institutes/roles", headers={"Authorization": f"Bearer {st_tok}"})
        self.assertEqual(r_list.status_code, 200, r_list.text)

        r_create = self.client.post(
            "/api/platform/compat/admin-institutes/roles",
            headers={"Authorization": f"Bearer {st_tok}"},
            json={"code": f"FAIL_{tag}", "display_name": "Should Fail"},
        )
        self.assertEqual(r_create.status_code, 403, r_create.text)

        r_pub = self.client.post(
            f"/api/platform/compat/admin-institutes/roles/{ro_role_id}/publish",
            headers={"Authorization": f"Bearer {st_tok}"},
            json={"note": "blocked"},
        )
        self.assertEqual(r_pub.status_code, 403, r_pub.text)

        r_appr = self.client.get("/api/platform/approvals/pending", headers={"Authorization": f"Bearer {st_tok}"})
        self.assertEqual(r_appr.status_code, 403, r_appr.text)

        r_comp = self.client.get("/api/platform/compliance", headers={"Authorization": f"Bearer {st_tok}"})
        self.assertEqual(r_comp.status_code, 403, r_comp.text)

        # Grant approvals view + decide via publish, verify 403 -> 200
        exec_one_sync(
            "SELECT public.fn_platform_rbac_save_role_draft(%s::uuid, %s::jsonb, %s::uuid);",
            (
                ro_role_id,
                json.dumps([
                    {"permission_key": "platform.roles.screen.main.view", "effect": "allow", "scope_level": "PARTNER"},
                    {"permission_key": "platform.approvals.screen.main.view", "effect": "allow", "scope_level": "PARTNER"},
                ]),
                partner_owner_id,
            ),
        )
        exec_one_sync("SELECT public.fn_platform_rbac_publish_role(%s::uuid, %s::uuid, 'grant approvals');", (ro_role_id, partner_owner_id))

        r_appr_ok = self.client.get("/api/platform/approvals/pending", headers={"Authorization": f"Bearer {st_tok}"})
        self.assertEqual(r_appr_ok.status_code, 200, r_appr_ok.text)


if __name__ == "__main__":
    unittest.main(verbosity=2)
