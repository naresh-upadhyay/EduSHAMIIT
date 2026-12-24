"""Comprehensive live E2E & edge-case tests for IT Support Tickets (EduSHAMIIT Platform + Admin API).

Cleans up all synthetic tickets via API DELETE so DB stays clean.
"""

from __future__ import annotations

import uuid
from datetime import datetime

import httpx
import psycopg2
try:
    import pytest
except ImportError:
    pytest = None

from app.config import settings

BASE_URL = "http://127.0.0.1:8082/api"


def _db_conn():
    return psycopg2.connect(
        host="supabase-db",
        port=5432,
        dbname="postgres",
        user="postgres",
        password=settings.POSTGRES_PASSWORD if hasattr(settings, "POSTGRES_PASSWORD") else "postgres",
    )


def test_edushamiit_support_tickets_platform_and_edge_cases():
    """Run full ticket CRUD, SLA, validation, and bulk-action checks via FastAPI TestClient."""
    from fastapi.testclient import TestClient
    from app.main import app
    from app.services.db_pool import exec_one_sync, exec_sql_sync

    client = TestClient(app)

    # Locate an active root platform owner to issue a scoped JWT using app's token helper
    owner = exec_one_sync(
        "SELECT id::text, email, full_name FROM public.platform_users WHERE is_platform_owner = TRUE AND status = 'active' LIMIT 1;"
    )
    if not owner:
        if pytest is not None:
            pytest.skip("No active root platform owner found in DB")
        return

    inst = exec_one_sync("SELECT id::text, name FROM public.institutes LIMIT 1;")
    inst_id = inst["id"] if inst else None

    from app.platform.auth import _mint_platform_jwt

    created_sessions: list[str] = []

    def _issue_session(uid: str, email: str, is_owner: bool, partner_id: str | None = None) -> dict[str, str]:
        jti = str(uuid.uuid4())
        exec_sql_sync(
            """
            INSERT INTO public.platform_admin_sessions (platform_user_id, token_jti, mfa_verified, expires_at)
            VALUES (%s::uuid, %s, TRUE, NOW() + INTERVAL '1 hour');
            """,
            (uid, jti),
            fetch=False,
        )
        created_sessions.append(jti)
        roles = [{"is_system_owner": is_owner}] if is_owner else []
        tok, _ = _mint_platform_jwt(user_id=uid, email=email, jti=jti, roles=roles, partner_id=partner_id)
        return {"Authorization": f"Bearer {tok}"}

    headers = _issue_session(owner["id"], owner["email"], True)
    created_ids: list[str] = []

    try:
        # 1. Validation edge cases
        assert client.post("/api/platform/tickets", headers=headers, json={"subject": "   ", "category": "System", "priority": "High"}).status_code == 400
        assert client.post("/api/platform/tickets", headers=headers, json={"subject": "Bad Pri", "category": "System", "priority": "Extreme"}).status_code == 400
        assert client.post("/api/platform/tickets", headers=headers, json={"subject": "Bad Cat", "category": "NoSuchCategory", "priority": "Low"}).status_code == 400
        assert client.get("/api/platform/tickets/bad-uuid", headers=headers).status_code == 400
        assert client.get(f"/api/platform/tickets/{uuid.uuid4()}", headers=headers).status_code == 404
        assert client.put("/api/platform/tickets/bad-uuid", headers=headers, json={"status": "Open"}).status_code == 400
        assert client.delete("/api/platform/tickets/bad-uuid", headers=headers).status_code == 400

        # 2. Create across SaaS + institute categories & all priorities
        specs = [
            ("E2E Edu Onboarding", "Partner Onboarding", "Critical", 4),
            ("E2E Edu Domain SSL", "Custom Domain & SSL", "High", 8),
            ("E2E Edu Login Help", "Login / Access", "Medium", 24),
            ("E2E Edu System Info", "System", "Low", 72),
        ]
        for subject, cat, pri, exp_hrs in specs:
            resp = client.post(
                "/api/platform/tickets",
                headers=headers,
                json={
                    "subject": subject,
                    "description": f"Details for {subject}",
                    "category": cat,
                    "priority": pri,
                    "institute_id": inst_id,
                    "requested_by_id": owner["id"],
                },
            )
            assert resp.status_code == 200, f"{subject}: {resp.text}"
            t = resp.json()["data"]
            created_ids.append(t["id"])
            assert t["ticket_code"].startswith("TKT-")
            c_at = datetime.fromisoformat(t["created_at"].replace("Z", "+00:00"))
            s_at = datetime.fromisoformat(t["sla_due_at"].replace("Z", "+00:00"))
            assert abs(((s_at - c_at).total_seconds() / 3600.0) - exp_hrs) < 0.25

        t1, t2, t3, t4 = created_ids

        # 3. Dashboard stats & search/filter/sort
        dash = client.get("/api/platform/tickets?page=1&page_size=20&sort_by=sla_due_at&sort_dir=ASC", headers=headers)
        assert dash.status_code == 200, dash.text
        stats = dash.json()["data"]["stats"]
        for k in ("total", "open", "in_progress", "pending", "escalated", "resolved", "closed"):
            assert k in stats
        assert stats["total"]["value"] >= 4

        # 4. Resolve sets resolved_at; Reopen clears it
        r_res = client.put(f"/api/platform/tickets/{t1}", headers=headers, json={"status": "Resolved", "resolution_summary": "Fixed SSL"})
        assert r_res.status_code == 200, r_res.text
        assert r_res.json()["data"]["resolved_at"] is not None

        r_reopen = client.put(f"/api/platform/tickets/{t1}", headers=headers, json={"status": "In Progress"})
        assert r_reopen.status_code == 200, r_reopen.text
        assert r_reopen.json()["data"]["resolved_at"] is None

        # 5. Priority update recalculates SLA
        r_pri = client.put(f"/api/platform/tickets/{t4}", headers=headers, json={"priority": "Critical"})
        assert r_pri.status_code == 200, r_pri.text
        d4 = r_pri.json()["data"]
        c_at = datetime.fromisoformat(d4["created_at"].replace("Z", "+00:00"))
        s_at = datetime.fromisoformat(d4["sla_due_at"].replace("Z", "+00:00"))
        assert abs(((s_at - c_at).total_seconds() / 3600.0) - 4.0) < 0.25

        # 6. Messages & notes
        assert client.post(f"/api/platform/tickets/{t2}/messages", headers=headers, json={"message": "   "}).status_code == 400
        assert client.post(f"/api/platform/tickets/{t2}/messages", headers=headers, json={"message": "Investigating", "message_type": "conversation"}).status_code == 200
        assert client.post(f"/api/platform/tickets/{t2}/messages", headers=headers, json={"message": "Internal check", "message_type": "note"}).status_code == 200
        assert client.post(f"/api/platform/tickets/{t2}/reply", headers=headers, json={"message": "  "}).status_code == 400
        assert client.post(f"/api/platform/tickets/{t2}/notes", headers=headers, json={"note": "  "}).status_code == 400

        row2 = next(t for t in client.get("/api/platform/tickets?search=E2E%20Edu%20Domain%20SSL", headers=headers).json()["data"]["tickets"] if t["id"] == t2)
        assert row2["messages_count"] >= 2
        assert row2["notes_count"] >= 1
        assert row2["first_response_at"] is not None

        # 7. Tenant isolation: a non-owner partner without ownership of inst_id cannot read/update/delete
        other_partner = exec_one_sync(
            "SELECT id::text FROM public.federated_partners WHERE id <> COALESCE((SELECT partner_id FROM public.institutes WHERE id = %s::uuid), '00000000-0000-0000-0000-000000000000'::uuid) LIMIT 1;",
            (inst_id,),
        ) if inst_id else None
        if other_partner:
            p_user = exec_one_sync(
                "SELECT id::text, email FROM public.platform_users WHERE partner_id = %s::uuid AND status = 'active' LIMIT 1;",
                (other_partner["id"],),
            )
            if p_user:
                p_headers = _issue_session(p_user["id"], p_user["email"], False, partner_id=other_partner["id"])
                assert client.get(f"/api/platform/tickets/{t1}", headers=p_headers).status_code == 403
                assert client.put(f"/api/platform/tickets/{t1}", headers=p_headers, json={"status": "Closed"}).status_code == 403
                assert client.delete(f"/api/platform/tickets/{t1}", headers=p_headers).status_code == 403

        # 8. Bulk actions & edge cases
        assert client.post("/api/platform/tickets/bulk-action", headers=headers, json={"ticket_ids": [], "action": "status"}).status_code == 400
        assert client.post("/api/platform/tickets/bulk-action", headers=headers, json={"ticket_ids": [t3], "action": "invalid"}).status_code == 400
        assert client.post("/api/platform/tickets/bulk-action", headers=headers, json={"ticket_ids": [t3], "action": "status", "status": "Invalid"}).status_code == 400
        assert client.post("/api/platform/tickets/bulk-action", headers=headers, json={"ticket_ids": ["bad-id"], "action": "delete"}).status_code == 400
        assert client.post("/api/platform/tickets/bulk-action", headers=headers, json={"ticket_ids": [t3, t4], "action": "status", "status": "Escalated"}).status_code == 200

        # 9. Delete cleanup via API
        assert client.delete(f"/api/platform/tickets/{t1}", headers=headers).status_code == 200
        created_ids.remove(t1)
        assert client.delete(f"/api/platform/tickets/{t1}", headers=headers).status_code == 404
        assert client.post("/api/platform/tickets/bulk-action", headers=headers, json={"ticket_ids": list(created_ids), "action": "delete"}).status_code == 200
        created_ids.clear()

        cnt = exec_one_sync("SELECT COUNT(*)::int AS cnt FROM public.it_support_tickets WHERE subject LIKE %s;", ("E2E Edu %",))
        assert cnt["cnt"] == 0
    finally:
        for tid in created_ids:
            client.delete(f"/api/platform/tickets/{tid}", headers=headers)
        for jti in created_sessions:
            exec_sql_sync("DELETE FROM public.platform_admin_sessions WHERE token_jti = %s;", (jti,), fetch=False)
