import asyncio
from datetime import datetime, timedelta, timezone
import unittest

from fastapi.testclient import TestClient

from app.core.platform_security import get_platform_user
from app.main import app
from app.services.db_pool import exec_sql


def test_partner_compat_calendar_full_crud_isolation_rsvp_persistence():
    async def _load():
        partners = await exec_sql("SELECT id FROM public.federated_partners WHERE deleted_at IS NULL LIMIT 2;")
        pusers = await exec_sql(
            """
            SELECT pu.id, pu.email, pu.full_name, COALESCE(pu.partner_id, fpu.partner_id) AS pid
            FROM public.platform_users pu
            LEFT JOIN public.federated_partner_users fpu ON fpu.platform_user_id = pu.id
            WHERE pu.deleted_at IS NULL AND lower(pu.status)='active'
              AND COALESCE(pu.partner_id, fpu.partner_id) IS NOT NULL
            LIMIT 2;
            """
        )
        return partners, pusers

    partners, pusers = asyncio.run(_load())
    assert pusers, "Active partner user required"
    u1 = pusers[0]
    p1_id = str(u1["pid"])
    other_ps = [str(p["id"]) for p in partners if str(p["id"]) != p1_id]
    p2_id = other_ps[0] if other_ps else p1_id

    actor_p1 = {
        "id": str(u1["id"]),
        "email": u1["email"],
        "full_name": u1["full_name"] or "Partner Admin",
        "partner_id": p1_id,
        "is_platform_user": True,
        "is_platform_owner": False,
        "is_system_root": False,
        "all_institutes_scope": False,
        "permissions": ["*"],
        "roles": [{"name": "platform_super_admin"}],
    }
    actor_p2 = {
        "id": str(u1["id"]),
        "email": "p2-iso@test.local",
        "full_name": "Other Partner",
        "partner_id": p2_id,
        "is_platform_user": True,
        "is_platform_owner": False,
        "is_system_root": False,
        "all_institutes_scope": False,
        "permissions": ["*"],
        "roles": [{"name": "platform_super_admin"}],
    }

    app.dependency_overrides[get_platform_user] = lambda: actor_p1
    client = TestClient(app)

    cal_id = None
    sched_id = None
    dup_id = None
    try:
        ar = client.get("/api/platform/compat/calendar/assignable-roles")
        assert ar.status_code == 200 and ar.json()["success"] and ar.json()["data"]

        c_cr = client.post(
            "/api/platform/compat/calendars",
            json={"name": "__e2e_partner_cal__", "color": "#10B981", "type": "custom"},
        )
        assert c_cr.status_code == 200 and c_cr.json().get("success")
        cal_id = c_cr.json()["id"]

        now = datetime.now(timezone.utc) + timedelta(hours=2)
        s_cr = client.post(
            "/api/platform/compat/schedules",
            json={
                "calendar_id": cal_id,
                "title": "__e2e_partner_sched__",
                "description": "Partner calendar regression",
                "schedule_type": "Meeting",
                "category": "Meetings",
                "color": "#4F46E5",
                "priority": "high",
                "start_time": now.isoformat(),
                "end_time": (now + timedelta(hours=1)).isoformat(),
                "building": "Partner HQ",
                "room": "Board 2",
                "target_roles": ["platform_super_admin"],
                "target_user_ids": [actor_p1["id"]],
                "participants": [
                    {
                        "user_id": actor_p1["id"],
                        "participant_type": "individual",
                        "participation_role": "optional",
                        "permission": "can_edit",
                    }
                ],
                "reminders": [{"minutes_before": 10, "channel": "push"}],
            },
        )
        assert s_cr.status_code == 200 and s_cr.json().get("success")
        sched_id = str(s_cr.json()["id"])

        rsvp = client.post(f"/api/platform/compat/schedules/{sched_id}/rsvp", json={"status": "accepted"})
        assert rsvp.status_code == 200 and rsvp.json()["success"]

        d1 = client.get(f"/api/platform/compat/schedules/{sched_id}").json()["data"]
        assert d1["my_rsvp_status"] == "accepted"
        assert "platform_super_admin" in (d1.get("target_roles") or [])
        assert any(
            p.get("user_id") == actor_p1["id"]
            and p.get("rsvp_status") == "accepted"
            and p.get("participation_role") == "optional"
            and p.get("permission") == "can_edit"
            for p in (d1.get("participants") or [])
        )

        sm = client.get("/api/platform/compat/calendar/summary").json()["data"]
        assert any(x["id"] == sched_id for x in (sm.get("assigned_to_me") or []))

        if p2_id != p1_id:
            app.dependency_overrides[get_platform_user] = lambda: actor_p2
            assert client.get(f"/api/platform/compat/schedules/{sched_id}").status_code == 404
            app.dependency_overrides[get_platform_user] = lambda: actor_p1

        dup = client.post(f"/api/platform/compat/schedules/{sched_id}/duplicate")
        assert dup.status_code == 200 and dup.json()["success"]
        dup_id = str(dup.json()["id"])

        can = client.post(
            f"/api/platform/compat/schedules/{sched_id}/cancel",
            json={"cancellation_reason": "Partner QA cancel"},
        )
        assert can.status_code == 200 and can.json()["success"]
        d_can = client.get(f"/api/platform/compat/schedules/{sched_id}").json()["data"]
        assert d_can["status"] == "cancelled" and d_can["cancellation_reason"] == "Partner QA cancel"

        rst = client.post(f"/api/platform/compat/schedules/{sched_id}/restore")
        assert rst.status_code == 200 and rst.json()["success"]
    finally:
        app.dependency_overrides[get_platform_user] = lambda: actor_p1
        if dup_id:
            client.delete(f"/api/platform/compat/schedules/{dup_id}")
        if sched_id:
            client.delete(f"/api/platform/compat/schedules/{sched_id}")
        if cal_id:
            client.delete(f"/api/platform/compat/calendars/{cal_id}")

        async def _clean():
            for sid in (x for x in (sched_id, dup_id) if x):
                await exec_sql("DELETE FROM public.platform_calendar_events WHERE id = %s::uuid;", (sid,), fetch=False)
            if cal_id:
                await exec_sql("DELETE FROM public.platform_calendars WHERE id = %s::uuid;", (cal_id,), fetch=False)

        asyncio.run(_clean())
        app.dependency_overrides.clear()


class PartnerCalendarE2ETest(unittest.TestCase):
    def test_partner_calendar_crud(self):
        test_partner_compat_calendar_full_crud_isolation_rsvp_persistence()


if __name__ == "__main__":
    unittest.main()
