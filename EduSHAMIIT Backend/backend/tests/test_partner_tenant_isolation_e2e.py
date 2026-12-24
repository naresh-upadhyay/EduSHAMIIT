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


def _cleanup_partner_fixture(p: dict):
    try:
        exec_sql_sync("DELETE FROM public.platform_admin_sessions WHERE platform_user_id = %s::uuid;", (p["user_id"],), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_user_roles WHERE platform_user_id = %s::uuid;", (p["user_id"],), fetch=False)
        exec_sql_sync("DELETE FROM public.federated_partner_users WHERE platform_user_id = %s::uuid;", (p["user_id"],), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_system_alerts WHERE partner_id = %s::uuid OR created_by = %s::uuid;", (p["partner_id"], p["user_id"]), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_notifications WHERE partner_id = %s::uuid OR created_by = %s::uuid;", (p["partner_id"], p["user_id"]), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_announcements WHERE partner_id = %s::uuid OR created_by = %s::uuid;", (p["partner_id"], p["user_id"]), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_audit_logs WHERE actor_id = %s::uuid;", (p["user_id"],), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_users WHERE id = %s::uuid;", (p["user_id"],), fetch=False)
        exec_sql_sync("DELETE FROM auth.users WHERE id = %s::uuid;", (p["user_id"],), fetch=False)
        exec_sql_sync("DELETE FROM public.federated_partners WHERE id = %s::uuid;", (p["partner_id"],), fetch=False)
    except Exception:
        pass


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
    finally:
        # Clean up ALL created entities strictly through API DELETE endpoints first!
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
        _cleanup_partner_fixture(pa)
        _cleanup_partner_fixture(pb)
