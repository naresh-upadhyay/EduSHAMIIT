"""
Partner Multi-Tenant Isolation & Scoped Compliance E2E Test Suite
=================================================================
Verifies strict partner-level data isolation across every platform endpoint:
  - Subscriptions & Plans (KPIs, list, per-plan institutes_count)
  - Billing, Invoices & Payments
  - System Alerts / Notifications (compat + /platform/notifications)
  - Announcements & Stats
  - Legal & DPDP Compliance (global legal catalog readable, tenant records isolated,
    global mutations forbidden for non-root partners)
  - Audit Logs & Filter Dropdowns
  - Support Sessions & IT Support Tickets

All ephemeral test records are created and then DELETED via API endpoints in
try/finally teardown blocks so zero dummy records remain after the run.
"""

from __future__ import annotations

import uuid
from datetime import datetime, timedelta, timezone

from fastapi.testclient import TestClient

from app.core.platform_security import _is_valid_uuid
from app.main import app
from app.platform.auth import _mint_platform_jwt
from app.services.db_pool import call_sp, exec_sql_sync


def _seed_partner_owner(label: str):
    tag = uuid.uuid4().hex[:8]
    partner_id = str(uuid.uuid4())
    user_id = str(uuid.uuid4())
    email = f"iso_{label}_{tag}@test.local"
    jti = str(uuid.uuid4())

    exec_sql_sync(
        """
        INSERT INTO public.federated_partners (id, partner_code, company_name, owner_email, status)
        VALUES (%s::uuid, %s, %s, %s, 'Active');
        """,
        (partner_id, f"ISO-{label.upper()}-{tag[:4]}", f"Iso Partner {label} {tag}", email),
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
        (user_id, email, f"Iso Owner {label}", partner_id),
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
        "email": email,
        "hdr": {"Authorization": f"Bearer {token}"},
    }


def _cleanup_institute_tree(inst_id: str):
    if not inst_id:
        return
    for sql in (
        "DELETE FROM public.subscription_payments WHERE institute_id = %s::uuid;",
        "DELETE FROM public.subscription_invoices WHERE institute_id = %s::uuid;",
        "DELETE FROM public.subscription_events WHERE institute_id = %s::uuid;",
        "DELETE FROM public.institute_feature_overrides WHERE institute_id = %s::uuid;",
        "DELETE FROM public.institute_subscriptions WHERE institute_id = %s::uuid;",
        "DELETE FROM public.institute_admin_invitations WHERE institute_id = %s::uuid;",
        "DELETE FROM public.institute_storage_usage WHERE institute_id = %s::uuid;",
        "DELETE FROM public.institute_domains WHERE institute_id = %s::uuid;",
        "DELETE FROM public.it_support_tickets WHERE institute_id = %s::uuid;",
        "DELETE FROM public.audit_logs WHERE institute_id = %s::uuid;",
        "DELETE FROM public.platform_user_institute_scopes WHERE institute_id = %s::uuid;",
        "DELETE FROM public.profiles WHERE institute_id = %s::uuid;",
        "DELETE FROM public.institutes WHERE id = %s::uuid;",
    ):
        try:
            exec_sql_sync(sql, (inst_id,), fetch=False)
        except Exception:
            pass


def _cleanup_partner_fixture(p: dict):
    inst_rows = exec_sql_sync("SELECT id::text FROM public.institutes WHERE partner_id = %s::uuid;", (p["partner_id"],)) or []
    for ir in inst_rows:
        _cleanup_institute_tree(ir["id"])
    for tbl, col, val in (
        ("platform_admin_sessions", "platform_user_id", p["user_id"]),
        ("platform_user_roles", "platform_user_id", p["user_id"]),
        ("platform_user_institute_scopes", "platform_user_id", p["user_id"]),
        ("federated_partner_users", "platform_user_id", p["user_id"]),
        ("platform_calendar_events", "partner_id", p["partner_id"]),
        ("platform_calendars", "partner_id", p["partner_id"]),
        ("platform_work_items", "partner_id", p["partner_id"]),
        ("platform_work_sprints", "partner_id", p["partner_id"]),
        ("platform_work_boards", "partner_id", p["partner_id"]),
        ("platform_work_teams", "partner_id", p["partner_id"]),
        ("platform_system_alerts", "partner_id", p["partner_id"]),
        ("platform_notifications", "partner_id", p["partner_id"]),
        ("platform_announcements", "partner_id", p["partner_id"]),
        ("federated_partner_users", "partner_id", p["partner_id"]),
    ):
        try:
            exec_sql_sync(f"DELETE FROM public.{tbl} WHERE {col} = %s::uuid;", (val,), fetch=False)
        except Exception:
            pass
    exec_sql_sync("DELETE FROM public.platform_users WHERE id = %s::uuid;", (p["user_id"],), fetch=False)
    exec_sql_sync("DELETE FROM auth.identities WHERE user_id = %s::uuid;", (p["user_id"],), fetch=False)
    exec_sql_sync("DELETE FROM auth.users WHERE id = %s::uuid;", (p["user_id"],), fetch=False)
    exec_sql_sync("DELETE FROM public.federated_partners WHERE id = %s::uuid;", (p["partner_id"],), fetch=False)


def test_partner_isolation_and_scoped_compliance_end_to_end():
    client = TestClient(app)
    pa = _seed_partner_owner("a")
    pb = _seed_partner_owner("b")
    tag = uuid.uuid4().hex[:6].upper()

    inst_a_id = None
    inv_a_id = None
    alert_a_id = None
    notif_a_id = None
    ann_a_id = None
    dsar_a_id = None
    ticket_a_id = None
    work_a_id = None
    sprint_a_id = None
    team_a_id = None
    cal_a_id = None
    sched_a_id = None
    vault_a_id = None
    gateway_prefix_a = f"/api/partner-a-{tag.lower()}"
    backup_a_id = None
    delreq_a_id = None
    lookup_key_a_id = None
    legacy_audit_id = None

    try:
        # 1. Partner A registers Institute A
        reg = client.post(
            "/api/platform/institutes/register",
            headers=pa["hdr"],
            json={
                "name": f"Iso Academy A {tag}",
                "institute_code": f"ISOA{tag}",
                "institute_email": f"isoa.{tag.lower()}@example.edu.in",
                "board": "CBSE",
                "admin_name": "Principal Iso A",
                "admin_email": f"pri.isoa.{tag.lower()}@example.edu.in",
                "plan_code": "basic",
                "billing_cycle": "trial",
                "custom_domain": f"isoa-{tag.lower()}.edushamiit.in",
            },
        )
        assert reg.status_code == 200, reg.text
        inst_a_id = reg.json()["data"]["institute_id"]

        # 2. Partner A creates Invoice A, Alert A, Notification A, Announcement A, DSAR A, Ticket A
        inv_res = client.post(
            "/api/platform/billing/invoices",
            headers=pa["hdr"],
            json={"institute_id": inst_a_id, "billing_cycle": "monthly", "subtotal": 5000, "tax_amount": 900},
        )
        assert inv_res.status_code == 200, inv_res.text
        inv_a_id = inv_res.json()["data"]["invoice_id"]

        al_res = client.post(
            "/api/platform/compat/admin-system-alerts",
            headers=pa["hdr"],
            json={"title": f"Partner A Private Alert {tag}", "message": "Only for A", "category": "System", "priority": "info"},
        )
        assert al_res.status_code == 200, al_res.text
        alert_a_id = al_res.json()["id"]

        nt_res = client.post(
            "/api/platform/notifications",
            headers=pa["hdr"],
            json={
                "title": f"Partner A Notice {tag}",
                "message": "Only Partner A should see this",
                "category": "announcement",
                "severity": "info",
                "target_scope": "selected_institutes",
                "target_institute_ids": [inst_a_id],
                "channels": ["in_app"],
            },
        )
        assert nt_res.status_code == 200, nt_res.text
        notif_a_id = nt_res.json()["data"]["notification_id"]

        an_res = client.post(
            "/api/platform/compat/admin-announcements",
            headers=pa["hdr"],
            json={"title": f"Partner A Broadcast {tag}", "description": "Scoped announcement", "priority": "normal", "status": "published"},
        )
        assert an_res.status_code == 200, an_res.text
        ann_a_id = an_res.json()["data"]["id"]

        ds_res = client.post(
            "/api/platform/compliance/dpdp-requests",
            headers=pa["hdr"],
            json={
                "institute_id": inst_a_id,
                "subject_email": f"parent.{tag.lower()}@example.edu.in",
                "subject_type": "parent_guardian",
                "request_type": "access",
                "status": "submitted",
                "description": "Scoped DSAR",
            },
        )
        assert ds_res.status_code == 200, ds_res.text
        dsar_a_id = ds_res.json()["data"]["id"]

        tk_res = client.post(
            "/api/platform/tickets",
            headers=pa["hdr"],
            json={"institute_id": inst_a_id, "subject": f"Iso Ticket A {tag}", "description": "Partner A ticket", "category": "System", "priority": "Medium"},
        )
        assert tk_res.status_code == 200, tk_res.text
        ticket_a_id = tk_res.json()["data"]["id"]

        # 3. Verify Partner B sees ZERO of Partner A's tenant records!
        sub_b = client.get("/api/platform/subscriptions", headers=pb["hdr"])
        assert sub_b.status_code == 200, sub_b.text
        sub_b_data = sub_b.json()["data"]
        assert all(s["institute_id"] != inst_a_id for s in sub_b_data["subscriptions"])
        assert len(sub_b_data["plans"]) >= 1  # Default global plans catalog remains visible

        bill_b = client.get("/api/platform/billing", headers=pb["hdr"])
        assert bill_b.status_code == 200, bill_b.text
        assert all(i["id"] != inv_a_id for i in bill_b.json()["data"]["invoices"])

        al_b = client.get("/api/platform/compat/admin-system-alerts", headers=pb["hdr"])
        assert al_b.status_code == 200, al_b.text
        assert al_b.json()["data"]["total"] == 0
        assert al_b.json()["data"]["alerts"] == []

        nt_b = client.get("/api/platform/notifications", headers=pb["hdr"])
        assert nt_b.status_code == 200, nt_b.text
        assert nt_b.json()["data"]["notifications"] == []

        an_b = client.get("/api/platform/compat/admin-announcements", headers=pb["hdr"])
        assert an_b.status_code == 200, an_b.text
        assert all(a["id"] != ann_a_id for a in an_b.json()["data"]["announcements"])

        au_b = client.get("/api/platform/compat/admin-audit-logs/institutions", headers=pb["hdr"])
        assert au_b.status_code == 200, au_b.text
        assert all(x["id"] != inst_a_id for x in au_b.json()["data"])

        tk_b = client.get("/api/platform/tickets", headers=pb["hdr"])
        assert tk_b.status_code == 200, tk_b.text
        assert all(t["id"] != ticket_a_id for t in tk_b.json()["data"]["tickets"])

        # 4. Legal & Compliance: Partner B gets 200 OK with global catalog visible, ZERO Partner A data!
        comp_b = client.get("/api/platform/compliance", headers=pb["hdr"])
        assert comp_b.status_code == 200, comp_b.text
        cd = comp_b.json()["data"]
        assert len(cd["agreements"]) >= 1
        assert len(cd["subprocessors"]) >= 1
        assert len(cd["ropa_records"]) >= 1
        assert all(r["id"] != dsar_a_id for r in cd["data_access_requests"])
        assert all(m["institute_id"] != inst_a_id for m in cd["institute_compliance_matrix"])

        # 5. Partner B gets 403/404 trying to access/mutate/delete Partner A's resources or global catalog
        assert client.get(f"/api/platform/institutes/{inst_a_id}", headers=pb["hdr"]).status_code == 403
        assert client.get(f"/api/platform/tickets/{ticket_a_id}", headers=pb["hdr"]).status_code == 403
        assert client.delete(f"/api/platform/tickets/{ticket_a_id}", headers=pb["hdr"]).status_code == 403
        assert client.delete(f"/api/platform/billing/invoices/{inv_a_id}", headers=pb["hdr"]).status_code == 403
        assert client.delete(f"/api/platform/compliance/dpdp-requests/{dsar_a_id}", headers=pb["hdr"]).status_code == 403
        assert client.delete(f"/api/platform/compat/admin-system-alerts/{alert_a_id}", headers=pb["hdr"]).status_code == 404
        assert client.delete(f"/api/platform/notifications/{notif_a_id}", headers=pb["hdr"]).status_code == 404
        assert client.delete(f"/api/platform/compat/admin-announcements/{ann_a_id}", headers=pb["hdr"]).status_code == 404
        assert client.post(
            "/api/platform/compliance/agreements",
            headers=pb["hdr"],
            json={"code": f"HACK-{tag}", "agreement_type": "dpa", "title": "Unauthorized"},
        ).status_code == 403

        # 6. Partner A DOES see its own data cleanly
        sub_a = client.get("/api/platform/subscriptions", headers=pa["hdr"]).json()["data"]
        assert any(s["institute_id"] == inst_a_id for s in sub_a["subscriptions"])
        assert client.get("/api/platform/compat/admin-system-alerts", headers=pa["hdr"]).json()["data"]["total"] == 1
        assert len(client.get("/api/platform/notifications", headers=pa["hdr"]).json()["data"]["notifications"]) == 1
        comp_a = client.get("/api/platform/compliance", headers=pa["hdr"]).json()["data"]
        assert any(r["id"] == dsar_a_id for r in comp_a["data_access_requests"])

        # 7. Partner /auth/me never grants is_root_platform_owner, but grants tenant-scoped operational permissions
        me_a = client.get("/api/platform/auth/me", headers=pa["hdr"])
        assert me_a.status_code == 200, me_a.text
        me_a_data = me_a.json()["data"]
        assert me_a_data["is_root_platform_owner"] is False
        assert me_a_data["partner_id"] == pa["partner_id"]
        pa_perms = set(me_a_data.get("permissions") or [])
        for required_perm in (
            "platform.vault.read",
            "platform.vault.manage",
            "platform.security.read",
            "platform.configuration.read",
            "platform.configuration.manage",
            "platform.data.read",
            "platform.data.manage",
        ):
            assert required_perm in pa_perms, f"Missing partner permission {required_perm}"
        # Host-level Docker container control stays Root-only
        assert client.get("/api/platform/infra/containers/edushamiit-api/logs", headers=pa["hdr"]).status_code == 403
        assert client.post("/api/platform/infra/containers/edushamiit-api/restart", headers=pa["hdr"]).status_code == 403

        # 8. Audit Log isolation: pre-existing NULL-partner (or other-partner) rows sharing actor_id MUST NOT leak to Partner A or B
        import os as _os
        from urllib.parse import urlparse as _up, urlunparse as _uu
        import psycopg2 as _pg

        def _admin_exec(sql_text: str, params=()):
            dsn = _os.environ.get("DATABASE_URL") or _os.environ.get("SUPABASE_DB_URL") or ""
            p = _up(dsn)
            admin_dsn = _uu((p.scheme, f"supabase_admin:{p.password or ''}@{p.hostname}:{p.port or 5432}", p.path, "", "", ""))
            with _pg.connect(admin_dsn) as conn:
                conn.autocommit = True
                with conn.cursor() as cur:
                    cur.execute(sql_text, params)
                    return cur.fetchall() if cur.description else []

        legacy_rows = _admin_exec(
            """
            ALTER TABLE public.platform_audit_logs DISABLE TRIGGER trg_stamp_audit_partner_id;
            INSERT INTO public.platform_audit_logs (
                actor_id, actor_type, actor_email, actor_name, action, resource, status, partner_id
            )
            VALUES (%s::uuid, 'platform_user', 'priya.legacy@example.com', 'Priya Owner', 'PLATFORM_LOGIN_SUCCESS', 'platform_auth', 'success', NULL)
            RETURNING id::text AS id;
            """,
            (pa["user_id"],),
        )
        _admin_exec("ALTER TABLE public.platform_audit_logs ENABLE TRIGGER trg_stamp_audit_partner_id;")
        legacy_audit_id = legacy_rows[0][0] if legacy_rows else None

        audit_pa_compat = client.get("/api/platform/compat/admin-audit-logs", headers=pa["hdr"])
        assert audit_pa_compat.status_code == 200, audit_pa_compat.text
        assert all(l.get("user_name") != "Priya Owner" and l.get("id") != legacy_audit_id for l in audit_pa_compat.json()["data"]["logs"])

        audit_pb_compat = client.get("/api/platform/compat/admin-audit-logs", headers=pb["hdr"])
        assert audit_pb_compat.status_code == 200, audit_pb_compat.text
        assert all(l.get("user_id") != pa["user_id"] and l.get("id") != legacy_audit_id for l in audit_pb_compat.json()["data"]["logs"])

        audit_pb_users = client.get("/api/platform/compat/admin-audit-logs/users", headers=pb["hdr"])
        assert audit_pb_users.status_code == 200, audit_pb_users.text
        assert all(u["id"] != pa["user_id"] and u["id"] != "00000000-0000-0000-0000-000000000001" for u in audit_pb_users.json()["data"])

        # 9. Role Users & Messaging/Ticket Assignee Isolation
        owner_role = exec_sql_sync("SELECT id::text AS id FROM public.platform_roles WHERE code = 'PLATFORM_OWNER' LIMIT 1;")
        if owner_role:
            role_users_b = client.get(f"/api/platform/compat/admin-institutes/roles/{owner_role[0]['id']}/users", headers=pb["hdr"])
            assert role_users_b.status_code == 200, role_users_b.text
            assert all(u["id"] != pa["user_id"] and u["id"] != "00000000-0000-0000-0000-000000000001" for u in role_users_b.json()["data"])

        msg_search_b = client.get("/api/platform/compat/users/search", headers=pb["hdr"])
        assert msg_search_b.status_code == 200, msg_search_b.text
        assert all(u["id"] != pa["user_id"] and u["id"] != "00000000-0000-0000-0000-000000000001" for u in msg_search_b.json()["data"])
        assert client.get(f"/api/platform/compat/messages/contact-details/{pa['user_id']}", headers=pb["hdr"]).status_code in (403, 404)

        tk_assignees_b = client.get("/api/platform/tickets/assignees", headers=pb["hdr"])
        assert tk_assignees_b.status_code == 200, tk_assignees_b.text
        assert all(u["id"] != pa["user_id"] and u["id"] != "00000000-0000-0000-0000-000000000001" for u in tk_assignees_b.json()["data"])

        # 10. Work Management (v1-work & /work) strict tenant isolation
        sp_res = client.post("/api/platform/compat/v1-work/sprints", headers=pa["hdr"], json={"name": f"Iso Sprint {tag}", "status": "ACTIVE"})
        assert sp_res.status_code == 200, sp_res.text
        sprint_a_id = sp_res.json().get("id")

        tm_res = client.post("/api/platform/compat/v1-work/teams", headers=pa["hdr"], json={"name": f"Iso Team {tag}"})
        assert tm_res.status_code == 200, tm_res.text
        team_a_id = tm_res.json().get("id")

        wk_res = client.post("/api/platform/compat/v1-work/items", headers=pa["hdr"], json={"title": f"Partner A Secret Task {tag}", "work_type": "TASK", "priority": "HIGH", "sprint_id": sprint_a_id})
        assert wk_res.status_code == 200, wk_res.text
        work_a_id = wk_res.json().get("id")

        wk_b = client.get("/api/platform/compat/v1-work/items", headers=pb["hdr"])
        assert wk_b.status_code == 200, wk_b.text
        assert all(it["id"] != work_a_id for it in wk_b.json()["items"])
        assert all(sp["id"] != sprint_a_id for sp in client.get("/api/platform/compat/v1-work/sprints", headers=pb["hdr"]).json()["sprints"])
        assert all(tm["id"] != team_a_id for tm in client.get("/api/platform/compat/v1-work/teams", headers=pb["hdr"]).json()["teams"])
        assert client.delete(f"/api/platform/compat/v1-work/items/{work_a_id}", headers=pb["hdr"]).status_code == 404

        # 11. Operations Calendar & Schedules strict tenant isolation
        cal_res = client.post("/api/platform/compat/calendars", headers=pa["hdr"], json={"name": f"Partner A Cal {tag}", "color": "#10B981"})
        assert cal_res.status_code == 200, cal_res.text
        cal_a_id = cal_res.json().get("id")

        sc_res = client.post("/api/platform/compat/schedules", headers=pa["hdr"], json={"calendar_id": cal_a_id, "title": f"Partner A Secret Sync {tag}", "schedule_type": "meeting"})
        assert sc_res.status_code == 200, sc_res.text
        sched_a_id = sc_res.json().get("id")

        cals_b = client.get("/api/platform/compat/calendars", headers=pb["hdr"])
        assert cals_b.status_code == 200, cals_b.text
        assert all(c["id"] != cal_a_id for c in cals_b.json()["data"])
        scheds_b = client.get("/api/platform/compat/schedules", headers=pb["hdr"])
        assert scheds_b.status_code == 200, scheds_b.text
        assert all(s["id"] != sched_a_id for s in scheds_b.json()["data"])
        assert client.delete(f"/api/platform/compat/schedules/{sched_a_id}", headers=pb["hdr"]).status_code == 404
        assert client.delete(f"/api/platform/compat/calendars/{cal_a_id}", headers=pb["hdr"]).status_code == 404

        # 12. Encrypted Vault Secrets: partner access, isolation & zero leak to Root os.environ
        v_res = client.post(
            "/api/platform/vault/secrets",
            headers=pa["hdr"],
            json={
                "secret_name": f"PARTNER_A_SECRET_{tag}",
                "secret_value": f"super-secret-val-{tag}",
                "secret_path": "partner/prod",
                "secret_type": "api_key",
                "environment": "production",
                "description": "Isolated partner vault test",
            },
        )
        assert v_res.status_code == 200, v_res.text
        vault_a_id = v_res.json()["data"]["id"]

        v_list_a = client.get("/api/platform/compat/admin-vault/secrets", headers=pa["hdr"])
        assert v_list_a.status_code == 200, v_list_a.text
        assert any(s["id"] == vault_a_id for s in v_list_a.json()["data"])
        assert client.get(f"/api/platform/vault/secrets/{vault_a_id}/reveal", headers=pa["hdr"]).json()["data"]["value"] == f"super-secret-val-{tag}"

        v_list_b = client.get("/api/platform/vault/secrets", headers=pb["hdr"])
        assert v_list_b.status_code == 200, v_list_b.text
        assert all(s["id"] != vault_a_id for s in v_list_b.json()["data"]["items"])
        assert client.get(f"/api/platform/vault/secrets/{vault_a_id}/reveal", headers=pb["hdr"]).status_code == 404
        assert client.delete(f"/api/platform/compat/admin-vault/secrets/{vault_a_id}", headers=pb["hdr"]).status_code == 404

        from app.services.supabase_client import load_active_vault_secrets_sync
        root_env_secrets = load_active_vault_secrets_sync()
        assert f"PARTNER_A_SECRET_{tag}" not in root_env_secrets

        # 13. Infra Monitor & DDoS Read-Only Posture Isolation
        inf_a = client.get("/api/platform/compat/admin-institutes/infra/stats?refresh=true", headers=pa["hdr"])
        assert inf_a.status_code == 200, inf_a.text
        inf_a_data = inf_a.json()["data"]
        assert any(i.get("id") == inst_a_id for i in inf_a_data["institutions"])
        assert inf_a_data.get("active_queries") == []
        assert all(c.get("project") == "edushamiit" for c in inf_a_data.get("containers", []))

        inf_b = client.get("/api/platform/infra?refresh=true", headers=pb["hdr"])
        assert inf_b.status_code == 200, inf_b.text
        assert all(i.get("id") != inst_a_id for i in inf_b.json()["data"]["institutions"])

        ddos_a = client.get("/api/platform/security/ddos-status", headers=pa["hdr"])
        assert ddos_a.status_code == 200, ddos_a.text
        assert client.post("/api/platform/security/ddos-ban", headers=pa["hdr"], json={"ip": "203.0.113.10"}).status_code == 403

        term_ok = client.post("/api/platform/infra/terminal/run", headers=pa["hdr"], json={"command": "health"})
        assert term_ok.status_code == 200 and "Cluster Health Snapshot" in term_ok.json()["output"]
        term_blk = client.post("/api/platform/compat/admin-institutes/infra/terminal/run", headers=pa["hdr"], json={"command": "docker ps"})
        assert term_blk.status_code == 200 and "Root Platform Owner access" in term_blk.json()["output"]

        # 14. API Gateway Config & Partner Request Log Telemetry Capture
        gw_cfg = client.post(
            "/api/platform/api-gateway/configs",
            headers=pa["hdr"],
            json={"path_prefix": gateway_prefix_a, "api_name": f"Partner A API {tag}", "category": "Tenant", "version": "v1.0", "is_active": True},
        )
        assert gw_cfg.status_code == 200, gw_cfg.text

        import os as _os_gw, asyncio as _aio
        from app.main import log_api_request_to_db
        prev_testing = _os_gw.environ.get("TESTING")
        _os_gw.environ["TESTING"] = "0"
        try:
            _aio.get_event_loop().run_until_complete(
                log_api_request_to_db(
                    path=f"{gateway_prefix_a}/ping",
                    method="GET",
                    status_code=200,
                    response_time_ms=14.5,
                    ip_address="127.0.0.1",
                    user_id=pa["user_id"],
                    partner_id=pa["partner_id"],
                    institute_id=inst_a_id,
                    request_host=f"isoa-{tag.lower()}.edushamiit.in",
                )
            )
        finally:
            if prev_testing is not None:
                _os_gw.environ["TESTING"] = prev_testing

        gw_a = client.get(f"/api/platform/api-gateway?search={gateway_prefix_a}", headers=pa["hdr"])
        assert gw_a.status_code == 200, gw_a.text
        gw_a_item = next((x for x in gw_a.json()["data"]["items"] if x.get("path_prefix") == gateway_prefix_a), None)
        assert gw_a_item is not None and int(gw_a_item.get("requests") or 0) >= 1
        assert int((gw_a.json()["data"].get("metrics") or {}).get("total_requests") or 0) >= 1

        gw_b = client.get("/api/platform/compat/admin-institutes/gateway/stats", headers=pb["hdr"])
        assert gw_b.status_code == 200, gw_b.text
        assert all(x.get("path_prefix") != gateway_prefix_a for x in gw_b.json()["data"]["registered_apis"])

        # 15. Global Configuration Scoped per Partner
        cfg_a = client.get("/api/platform/config", headers=pa["hdr"])
        assert cfg_a.status_code == 200, cfg_a.text
        upd_brand = client.put(
            "/api/platform/config/branding",
            headers=pa["hdr"],
            json={"value_json": {"platform_name": f"Partner A Cloud {tag}", "support_email": "pa@example.edu.in"}, "change_note": "Partner branding"},
        )
        assert upd_brand.status_code == 200, upd_brand.text
        cfg_b = client.get("/api/platform/config", headers=pb["hdr"])
        assert cfg_b.status_code == 200, cfg_b.text
        b_brand = next(s for s in cfg_b.json()["data"]["settings"] if s["setting_key"] == "branding")
        assert f"Partner A Cloud {tag}" not in str(b_brand.get("value_json"))
        assert client.post("/api/platform/config/branding/test-connection", headers=pa["hdr"]).status_code == 200

        # 16. Institute Configuration Update & Cross-Tenant Block
        ic_a = client.put(
            f"/api/platform/institutes/{inst_a_id}/configuration",
            headers=pa["hdr"],
            json={
                "system_name": f"Iso Academy Custom {tag}",
                "timezone": "Asia/Kolkata",
                "date_format": "DD/MM/YYYY",
                "auto_logout_minutes": 45,
                "enable_two_factor": True,
                "send_renewal_reminders": True,
            },
        )
        assert ic_a.status_code == 200, ic_a.text
        assert client.put(
            f"/api/platform/institutes/{inst_a_id}/configuration",
            headers=pb["hdr"],
            json={"system_name": "Hijack"},
        ).status_code == 403

        sc_a = client.get(f"/api/platform/compat/admin-system-config?institute_id={inst_a_id}", headers=pa["hdr"])
        assert sc_a.status_code == 200, sc_a.text
        assert sc_a.json()["data"]["system_name"] == f"Iso Academy Custom {tag}"
        assert client.get(f"/api/platform/compat/admin-system-config?institute_id={inst_a_id}", headers=pb["hdr"]).status_code == 403

        # 17. Data & Backups Isolation
        bk_res = client.post(
            "/api/platform/data-storage/backups",
            headers=pa["hdr"],
            json={"scope": "single_institute", "institute_id": inst_a_id, "backup_type": "manual", "retention_days": 30, "notes": f"Backup {tag}"},
        )
        assert bk_res.status_code == 200, bk_res.text
        backup_a_id = bk_res.json()["data"]["backup_id"]
        assert client.post(f"/api/platform/data-storage/backups/{backup_a_id}/verify", headers=pa["hdr"]).status_code == 200
        assert client.post(f"/api/platform/data-storage/backups/{backup_a_id}/drill", headers=pa["hdr"]).status_code == 200
        assert client.post(f"/api/platform/data-storage/backups/{backup_a_id}/verify", headers=pb["hdr"]).status_code == 404

        dr_res = client.post(
            "/api/platform/data-storage/deletion-requests",
            headers=pa["hdr"],
            json={
                "institute_id": inst_a_id,
                "target_scope": "user",
                "target_email": "del@example.edu.in",
                "requester_name": "Iso Compliance Officer",
                "requester_email": pa["email"],
                "reason": "DPDP test",
            },
        )
        assert dr_res.status_code == 200, dr_res.text
        delreq_a_id = dr_res.json()["data"]["id"]
        assert client.post(f"/api/platform/data-storage/deletion-requests/{delreq_a_id}/process", headers=pb["hdr"], json={"action": "reject"}).status_code == 404
        assert client.get("/api/platform/data-storage", headers=pa["hdr"]).status_code == 200
        assert client.post("/api/platform/data-storage/integrity-scan", headers=pa["hdr"]).status_code == 200

        # 18. Lookup Management Strict Tenant Isolation
        lk_res = client.post(
            "/api/platform/compat/lookups",
            headers=pa["hdr"],
            json={"key_name": f"Partner A Dept {tag}", "key_code": f"PA_DEPT_{tag}", "description": "Dept enum"},
        )
        assert lk_res.status_code == 200, lk_res.text
        lookup_key_a_id = lk_res.json()["id"]
        lk_b = client.get("/api/platform/compat/lookups", headers=pb["hdr"])
        assert lk_b.status_code == 200, lk_b.text
        assert all(k["id"] != lookup_key_a_id for k in lk_b.json()["data"])
        assert client.get(f"/api/platform/compat/lookups/{lookup_key_a_id}", headers=pb["hdr"]).status_code == 404
    finally:
        # Clean up ALL created entities strictly through API DELETE endpoints first!
        if lookup_key_a_id:
            client.delete(f"/api/platform/compat/lookups/{lookup_key_a_id}", headers=pa["hdr"])
        if backup_a_id:
            client.delete(f"/api/platform/data-storage/backups/{backup_a_id}", headers=pa["hdr"])
        if vault_a_id:
            client.delete(f"/api/platform/vault/secrets/{vault_a_id}", headers=pa["hdr"])
        client.delete(f"/api/platform/compat/admin-institutes/gateway/configs{gateway_prefix_a}", headers=pa["hdr"])
        if sched_a_id:
            client.delete(f"/api/platform/compat/schedules/{sched_a_id}", headers=pa["hdr"])
        if cal_a_id:
            client.delete(f"/api/platform/compat/calendars/{cal_a_id}", headers=pa["hdr"])
        if work_a_id:
            client.delete(f"/api/platform/compat/v1-work/items/{work_a_id}", headers=pa["hdr"])
        if team_a_id:
            client.delete(f"/api/platform/compat/v1-work/teams/{team_a_id}", headers=pa["hdr"])
        if sprint_a_id:
            client.delete(f"/api/platform/compat/v1-work/sprints/{sprint_a_id}", headers=pa["hdr"])
        if ticket_a_id:
            client.delete(f"/api/platform/tickets/{ticket_a_id}", headers=pa["hdr"])
        if dsar_a_id:
            client.delete(f"/api/platform/compliance/dpdp-requests/{dsar_a_id}", headers=pa["hdr"])
        if ann_a_id:
            client.delete(f"/api/platform/compat/admin-announcements/{ann_a_id}", headers=pa["hdr"])
        if notif_a_id:
            client.delete(f"/api/platform/notifications/{notif_a_id}", headers=pa["hdr"])
        if alert_a_id:
            client.delete(f"/api/platform/compat/admin-system-alerts/{alert_a_id}", headers=pa["hdr"])
        if inv_a_id:
            client.delete(f"/api/platform/billing/invoices/{inv_a_id}", headers=pa["hdr"])
        if inst_a_id:
            client.delete(f"/api/platform/institutes/{inst_a_id}", headers=pa["hdr"])
            _cleanup_institute_tree(inst_a_id)
        # Clean up auto-seeded default boards/calendars/audit logs tied to ephemeral partners as superuser AFTER all API deletes
        import os as _os
        from urllib.parse import urlparse as _up, urlunparse as _uu
        import psycopg2 as _pg
        try:
            dsn = _os.environ.get("DATABASE_URL") or _os.environ.get("SUPABASE_DB_URL") or ""
            p_url = _up(dsn)
            admin_dsn = _uu((p_url.scheme, f"supabase_admin:{p_url.password or ''}@{p_url.hostname}:{p_url.port or 5432}", p_url.path, "", "", ""))
            with _pg.connect(admin_dsn) as conn:
                conn.autocommit = True
                with conn.cursor() as cur:
                    if legacy_audit_id:
                        cur.execute("ALTER TABLE public.platform_audit_logs DISABLE TRIGGER trg_immutable_platform_audit_logs;")
                        cur.execute("DELETE FROM public.platform_audit_logs WHERE id = %s::uuid;", (legacy_audit_id,))
                        cur.execute("ALTER TABLE public.platform_audit_logs ENABLE TRIGGER trg_immutable_platform_audit_logs;")
                    for p_fix in (pa, pb):
                        cur.execute("DELETE FROM public.api_request_logs WHERE partner_id = %s::uuid OR path LIKE %s;", (p_fix["partner_id"], f"{gateway_prefix_a}%"))
                        cur.execute("DELETE FROM public.api_gateway_configs WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.platform_vault_secrets WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.platform_setting_versions WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.platform_settings WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.data_deletion_requests WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.backup_records WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.platform_backup_policies WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.platform_lookup_keys WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.platform_calendar_events WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.platform_calendars WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.platform_work_items WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.platform_work_sprints WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.platform_work_boards WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("DELETE FROM public.platform_work_teams WHERE partner_id = %s::uuid;", (p_fix["partner_id"],))
                        cur.execute("ALTER TABLE public.platform_audit_logs DISABLE TRIGGER trg_immutable_platform_audit_logs;")
                        cur.execute(
                            "DELETE FROM public.platform_audit_logs WHERE partner_id = %s::uuid OR actor_id = %s::uuid;",
                            (p_fix["partner_id"], p_fix["user_id"]),
                        )
                        cur.execute("ALTER TABLE public.platform_audit_logs ENABLE TRIGGER trg_immutable_platform_audit_logs;")
        except Exception:
            pass
        _cleanup_partner_fixture(pa)
        _cleanup_partner_fixture(pb)
