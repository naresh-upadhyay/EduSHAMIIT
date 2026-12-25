"""
EduSHAMIIT Notification System, Triggers, Broadcast Receipts & Multi-Tenant Isolation E2E Suite
==============================================================================================
Verifies DB migration 055, action_url resolution across every module,
platform inbox endpoint with strict partner isolation, student notifications,
admin system-alerts (system + personal notifications), and broadcast read receipts.
"""
from __future__ import annotations

import uuid
from datetime import datetime, timedelta, timezone

from fastapi.testclient import TestClient

from app.main import app
from app.platform.auth import _mint_platform_jwt
from app.services.db_pool import exec_sql_sync


def _seed_partner(label: str) -> dict:
    tag = uuid.uuid4().hex[:8]
    partner_id = str(uuid.uuid4())
    user_id = str(uuid.uuid4())
    email = f"notif_partner_{label}_{tag}@test.local"
    exec_sql_sync(
        """
        INSERT INTO public.federated_partners (id, partner_code, company_name, owner_email, status)
        VALUES (%s::uuid, %s, %s, %s, 'Active');
        """,
        (partner_id, f"NTF-{label.upper()}-{tag[:4]}", f"Notif Partner {label} {tag}", email),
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
        (user_id, email, f"Partner {label}", partner_id),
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
    jti = str(uuid.uuid4())
    exp = datetime.now(timezone.utc) + timedelta(hours=1)
    exec_sql_sync(
        """
        INSERT INTO public.platform_admin_sessions (platform_user_id, token_jti, ip_address, device_name, browser_name, expires_at)
        VALUES (%s::uuid, %s, '127.0.0.1', 'Pytest', 'TestClient', %s);
        """,
        (user_id, jti, exp),
        fetch=False,
    )
    tok, _ = _mint_platform_jwt(
        user_id,
        email,
        jti,
        [{"is_system_owner": True}],
        mfa_pending=False,
        partner_id=partner_id,
    )
    return {
        "partner_id": partner_id,
        "user_id": user_id,
        "email": email,
        "headers": {"Authorization": f"Bearer {tok}"},
    }


def _cleanup_partner(p: dict) -> None:
    uid = p["user_id"]
    pid = p["partner_id"]
    exec_sql_sync("DELETE FROM public.notification_read_receipts WHERE user_id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.notifications WHERE user_id = %s::uuid OR partner_id = %s::uuid;", (uid, pid), fetch=False)
    exec_sql_sync("DELETE FROM public.platform_admin_sessions WHERE platform_user_id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.platform_user_roles WHERE platform_user_id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.federated_partner_users WHERE platform_user_id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.platform_users WHERE id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM auth.users WHERE id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.federated_partners WHERE id = %s::uuid;", (pid,), fetch=False)


def test_edushamiit_action_url_resolution_matrix():
    cases = [
        ("transport", "student", "/student/transport?trip_id=", "{}"),
        ("student_fee_invoice", "student", "/student/fees?invoice_id=", "{}"),
        ("exam_result", "student", "/student/exams/result/", "{}"),
        ("leave_application", "student", "/student/leave-application?id=", "{}"),
        ("work_item", "admin", "/admin/work?item_id=", "{}"),
        ("schedule", "admin", "/admin/calendar?event_id=", "{}"),
        ("document_approval", "admin", "/admin/documents?doc_id=", "{}"),
        ("space_booking", "admin", "/admin/space-booking?booking_id=", "{}"),
        ("hostel_leave_outing_request", "admin", "/admin/hostel?tab=outing", '{"tab": "outing"}'),
        ("hostel_leave_outing_request", "admin", "/admin/hostel", "{}"),
        ("platform_work_item", "platform", "/platform/work/board?item_id=", "{}"),
    ]
    for ref_type, scope, prefix, meta_json in cases:
        uid = str(uuid.uuid4())
        rows = exec_sql_sync(
            "SELECT public.fn_resolve_notification_action_url(%s, %s::UUID, %s, 'General', %s, %s::JSONB) AS url;",
            (ref_type, uid, ref_type, scope, meta_json),
        )
        assert rows and rows[0]["url"].startswith(prefix), (ref_type, scope, rows)


def test_partner_notification_inbox_isolation_and_read_receipts():
    pa = _seed_partner("alpha")
    pb = _seed_partner("beta")
    tag = uuid.uuid4().hex[:8]
    notif_ids = []
    try:
        # Emit private notification for Partner Alpha only
        na = exec_sql_sync(
            """
            SELECT public.fn_emit_notification(
                NULL, %s::uuid, %s, 'Alpha private msg', 'work_assigned', 'Work', 'high',
                %s::uuid, 'platform_work_item', NULL, 'platform',
                NULL, 'System', %s::uuid, '{}'::jsonb, NULL
            ) AS id;
            """,
            (pa["user_id"], f"Alpha Only Work {tag}", str(uuid.uuid4()), pa["partner_id"]),
        )
        na_id = str(na[0]["id"])
        notif_ids.append(na_id)

        # Emit broadcast scoped to Partner Beta only
        nb = exec_sql_sync(
            """
            SELECT public.fn_emit_notification(
                NULL, NULL, %s, 'Beta broadcast', 'announcement', 'Announcement', 'normal',
                NULL, 'platform_announcement', '/platform/announcements', 'platform',
                NULL, 'System', %s::uuid, '{}'::jsonb, NULL
            ) AS id;
            """,
            (f"Beta Broadcast {tag}", pb["partner_id"]),
        )
        nb_id = str(nb[0]["id"])
        notif_ids.append(nb_id)

        with TestClient(app) as client:
            ra = client.get("/api/platform/notifications/inbox", headers=pa["headers"])
            assert ra.status_code == 200, ra.text
            a_alerts = ra.json()["data"]["alerts"]
            a_titles = {x["title"] for x in a_alerts}
            assert f"Alpha Only Work {tag}" in a_titles
            assert f"Beta Broadcast {tag}" not in a_titles  # Strict partner isolation!

            alpha_item = [x for x in a_alerts if x["id"] == na_id][0]
            assert alpha_item["action_url"].startswith("/platform/work/board?item_id=")

            rb = client.get("/api/platform/notifications/inbox", headers=pb["headers"])
            assert rb.status_code == 200, rb.text
            b_alerts = rb.json()["data"]["alerts"]
            b_titles = {x["title"] for x in b_alerts}
            assert f"Beta Broadcast {tag}" in b_titles
            assert f"Alpha Only Work {tag}" not in b_titles  # Strict partner isolation!

            # Partner Beta marks broadcast read -> uses notification_read_receipts
            mk = client.put(
                f"/api/platform/notifications/inbox/{nb_id}",
                headers=pb["headers"],
                json={"is_read": True},
            )
            assert mk.status_code == 200, mk.text
            rb2 = client.get("/api/platform/notifications/inbox", headers=pb["headers"])
            b_item = [x for x in rb2.json()["data"]["alerts"] if x["id"] == nb_id][0]
            assert b_item["is_read"] is True
    finally:
        for nid in notif_ids:
            exec_sql_sync("DELETE FROM public.notification_read_receipts WHERE notification_id = %s::uuid;", (nid,), fetch=False)
            exec_sql_sync("DELETE FROM public.notifications WHERE id = %s::uuid;", (nid,), fetch=False)
        _cleanup_partner(pb)
        _cleanup_partner(pa)


def test_edushamiit_reminder_worker_dedupe_and_routes():
    import asyncio
    from app.services.notification_hub import resolve_action_url
    from app.services.reminder_worker import run_reminder_cycle_once

    assert resolve_action_url("book_loan", str(uuid.uuid4()), portal_scope="admin") == "/admin/library"
    assert resolve_action_url("student_fee_invoice", str(uuid.uuid4()), portal_scope="student").startswith("/student/fees?invoice_id=")

    p = _seed_partner("rem")
    tag = uuid.uuid4().hex[:8]
    work_id = None
    cal_id = None
    try:
        yesterday = datetime.now(timezone.utc) - timedelta(days=1)
        w_rows = exec_sql_sync(
            """
            INSERT INTO public.platform_work_items (item_code, title, description, status, priority, assignee_id, reporter_id, partner_id, due_date)
            VALUES (%s, %s, 'Edu overdue work reminder test', 'todo', 'high', %s::uuid, %s::uuid, %s::uuid, %s)
            RETURNING id::text;
            """,
            (f"ER-{tag[:5].upper()}", f"Edu Overdue {tag}", p["user_id"], p["user_id"], p["partner_id"], yesterday),
        )
        work_id = w_rows[0]["id"]

        soon_start = datetime.now(timezone.utc) + timedelta(minutes=20)
        c_rows = exec_sql_sync(
            """
            INSERT INTO public.platform_calendar_events (title, start_at, end_at, organizer_id)
            VALUES (%s, %s, %s, %s::uuid)
            RETURNING id::text;
            """,
            (f"Edu Soon Event {tag}", soon_start, soon_start + timedelta(minutes=30), p["user_id"]),
        )
        cal_id = c_rows[0]["id"]

        res1 = asyncio.run(run_reminder_cycle_once())
        assert res1["platform_work_overdue"] >= 1
        assert res1["platform_calendar"] >= 1

        w_notifs = exec_sql_sync(
            "SELECT action_url FROM public.notifications WHERE reference_id = %s::uuid AND user_id = %s::uuid AND dedupe_key LIKE 'rem:%%';",
            (work_id, p["user_id"]),
        )
        assert len(w_notifs) == 1
        assert w_notifs[0]["action_url"] == f"/platform/work/board?item_id={work_id}"

        c_notifs = exec_sql_sync(
            "SELECT action_url FROM public.notifications WHERE reference_id = %s::uuid AND user_id = %s::uuid AND dedupe_key LIKE 'rem:%%';",
            (cal_id, p["user_id"]),
        )
        assert len(c_notifs) == 1
        assert c_notifs[0]["action_url"] == f"/platform/calendar?event_id={cal_id}"

        # Second cycle must deduplicate via dedupe_key
        asyncio.run(run_reminder_cycle_once())
        assert len(exec_sql_sync("SELECT id FROM public.notifications WHERE reference_id = %s::uuid AND dedupe_key LIKE 'rem:%%';", (work_id,))) == 1
        assert len(exec_sql_sync("SELECT id FROM public.notifications WHERE reference_id = %s::uuid AND dedupe_key LIKE 'rem:%%';", (cal_id,))) == 1
    finally:
        if work_id:
            exec_sql_sync("DELETE FROM public.notifications WHERE reference_id = %s::uuid;", (work_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.platform_work_items WHERE id = %s::uuid;", (work_id,), fetch=False)
        if cal_id:
            exec_sql_sync("DELETE FROM public.notifications WHERE reference_id = %s::uuid;", (cal_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.platform_calendar_events WHERE id = %s::uuid;", (cal_id,), fetch=False)
        _cleanup_partner(p)


def test_action_url_column_sort_search_calendar_get_and_entity_sync_e2e():
    p = _seed_partner("slug")
    tag = uuid.uuid4().hex[:8]
    created_nid = None
    cal_id = None
    try:
        with TestClient(app) as client:
            cr = client.post(
                "/api/platform/notifications/inbox",
                headers=p["headers"],
                json={
                    "title": f"Edu Slug {tag}",
                    "description": "Verify action_url slug persistence",
                    "category": "Platform",
                    "priority": "high",
                    "status": "New",
                    "action_url": "/platform/work/board?filter=urgent",
                },
            )
            assert cr.status_code == 200, cr.text
            created_nid = str(cr.json()["data"]["id"])
            assert cr.json()["data"]["action_url"] == "/platform/work/board?filter=urgent"

            ls = client.get(
                "/api/platform/notifications/inbox",
                headers=p["headers"],
                params={"search": "filter=urgent", "sort_by": "action_url", "sort_dir": "asc"},
            )
            assert ls.status_code == 200, ls.text
            hits = [a for a in ls.json()["data"]["alerts"] if a["id"] == created_nid]
            assert hits and hits[0]["action_url"] == "/platform/work/board?filter=urgent"

            up = client.put(
                f"/api/platform/notifications/inbox/{created_nid}",
                headers=p["headers"],
                json={"title": f"Edu Slug {tag}", "action_url": "/platform/infra"},
            )
            assert up.status_code == 200, up.text
            assert up.json()["data"]["action_url"] == "/platform/infra"

            lv = exec_sql_sync(
                "SELECT public.fn_resolve_notification_action_url('leave_application', %s::uuid, 'leave_request', 'HR', 'admin', '{}'::jsonb) AS url;",
                (str(uuid.uuid4()),),
            )
            assert "/admin/attendance?tab=2&leave_id=" in lv[0]["url"]

            cal_res = client.post(
                "/api/platform/calendar",
                headers=p["headers"],
                json={
                    "title": f"Edu Sync Event {tag}",
                    "description": "Calendar deep link verification",
                    "event_type": "operations",
                    "status": "scheduled",
                    "start_at": (datetime.now(timezone.utc) + timedelta(hours=3)).isoformat(),
                    "end_at": (datetime.now(timezone.utc) + timedelta(hours=4)).isoformat(),
                    "all_day": False,
                },
            )
            assert cal_res.status_code == 200, cal_res.text
            cal_id = str(cal_res.json()["data"]["id"])

            g1 = client.get(f"/api/platform/calendar/{cal_id}", headers=p["headers"])
            assert g1.status_code == 200, g1.text
            assert g1.json()["data"]["id"] == cal_id

            g2 = client.get(f"/api/platform/compat/schedules/{cal_id}", headers=p["headers"])
            assert g2.status_code == 200, g2.text
            assert g2.json()["data"]["id"] == cal_id

            dl = client.delete(f"/api/platform/calendar/{cal_id}", headers=p["headers"])
            assert dl.status_code == 200, dl.text

            synced = exec_sql_sync(
                "SELECT status, is_read, metadata FROM public.notifications WHERE reference_id = %s::uuid AND reference_type = 'platform_calendar_event';",
                (cal_id,),
            )
            for row in synced:
                assert row["status"] == "Resolved"
                assert row["is_read"] is True
                assert row["metadata"].get("entity_deleted") is True
    finally:
        if created_nid:
            exec_sql_sync("DELETE FROM public.notification_read_receipts WHERE notification_id = %s::uuid;", (created_nid,), fetch=False)
            exec_sql_sync("DELETE FROM public.notifications WHERE id = %s::uuid;", (created_nid,), fetch=False)
        if cal_id:
            exec_sql_sync("DELETE FROM public.notifications WHERE reference_id = %s::uuid;", (cal_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.platform_calendar_events WHERE id = %s::uuid;", (cal_id,), fetch=False)
        _cleanup_partner(p)
