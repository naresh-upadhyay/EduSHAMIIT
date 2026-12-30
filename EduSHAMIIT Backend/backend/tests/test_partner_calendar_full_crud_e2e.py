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

    def test_partner_calendar_recurrence_lookups_conflicts_export_history(self):
        test_partner_calendar_recurrence_lookups_conflicts_export_history()


def test_partner_calendar_recurrence_lookups_conflicts_export_history():
    async def _load():
        pusers = await exec_sql(
            """
            SELECT pu.id, pu.email, pu.full_name, COALESCE(pu.partner_id, fpu.partner_id) AS pid
            FROM public.platform_users pu
            LEFT JOIN public.federated_partner_users fpu ON fpu.platform_user_id = pu.id
            WHERE pu.deleted_at IS NULL AND lower(pu.status)='active'
              AND COALESCE(pu.partner_id, fpu.partner_id) IS NOT NULL
            LIMIT 1;
            """
        )
        res_rows = await exec_sql(
            "SELECT id::text FROM public.calendar_resources WHERE is_active = TRUE LIMIT 1;"
        )
        return pusers, res_rows

    pusers, res_rows = asyncio.run(_load())
    assert pusers, "Active partner user required"
    u1 = pusers[0]
    p1_id = str(u1["pid"])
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

    app.dependency_overrides[get_platform_user] = lambda: actor_p1
    client = TestClient(app)

    created_sched_ids = []
    created_cal_id = None
    created_res_id = None
    try:
        # 1. Verify Partner-centric Schedule & Calendar Lookups (zero school terms!)
        for path in (
            "/api/platform/compat/lookups/code/CALENDAR_CATEGORY",
            "/api/platform/compat/lookups/code/CALENDAR_EVENT_TYPE",
            "/api/platform/compat/calendar/categories",
        ):
            r = client.get(path)
            assert r.status_code == 200 and r.json().get("success"), f"Lookup failed: {path}"
            items = r.json().get("data") or r.json().get("values") or []
            assert len(items) >= 8, f"Expected >= 8 Partner lookup items at {path}, got {len(items)}"
            labels_lower = [str(x.get("value_name") or x.get("label") or x.get("name") or "").lower() for x in items]
            codes_lower = [str(x.get("value_code") or x.get("code") or "").lower() for x in items]
            for forbidden in ("examination", "trip (transport)", "sports"):
                assert forbidden not in labels_lower, f"School lookup leaked into Partner {path}: {forbidden}"
            for forbidden_code in ("examination", "class", "sports", "trip"):
                assert forbidden_code not in codes_lower, f"School code leaked into Partner {path}: {forbidden_code}"
            assert any("partner" in l or "onboarding" in l or "operations" in l for l in labels_lower)

        cal_types_r = client.get("/api/platform/compat/lookups/code/CALENDAR_TYPE")
        assert cal_types_r.status_code == 200 and cal_types_r.json().get("success")
        cal_codes = [str(x.get("value_code") or x.get("code") or "").lower() for x in (cal_types_r.json().get("values") or [])]
        assert "operations" in cal_codes and "onboarding" in cal_codes
        assert "academic" not in cal_codes and "transport" not in cal_codes

        # Create isolated test calendar
        c_cr = client.post(
            "/api/platform/compat/calendars",
            json={"name": "__e2e_rec_partner_cal__", "color": "#0D9488", "type": "operations"},
        )
        assert c_cr.status_code == 200 and c_cr.json().get("success")
        created_cal_id = c_cr.json()["id"]

        # Create resource for conflict test if none active
        if res_rows:
            res_id = str(res_rows[0]["id"])
        else:
            rr = client.post(
                "/api/platform/compat/calendar/resources",
                json={"name": "__e2e_board_room__", "type": "meeting_room", "capacity": 12},
            )
            assert rr.status_code == 200 and rr.json().get("success")
            res_id = rr.json()["data"]["id"]
            created_res_id = res_id

        # 2. Create a schedule and EDIT it to Daily / interval 1 / after 3 occurrences (exact UI screenshot scenario)
        base_start = "2027-02-01T10:00:00+05:30"
        base_end = "2027-02-01T11:00:00+05:30"
        cr1 = client.post(
            "/api/platform/compat/schedules",
            json={
                "calendar_id": created_cal_id,
                "title": "__e2e_daily_after_3__",
                "schedule_type": "Partner Meeting",
                "start_time": base_start,
                "end_time": base_end,
                "timezone": "Asia/Kolkata",
                "resources": [{"resource_id": res_id}],
                "is_recurring": False,
            },
        )
        assert cr1.status_code == 200 and cr1.json().get("success")
        s1 = str(cr1.json()["id"])
        created_sched_ids.append(s1)

        # Edit to daily after 3 occurrences
        upd_rec = client.patch(
            f"/api/platform/compat/schedules/{s1}?recurrence_scope=entire_series",
            json={
                "calendar_id": created_cal_id,
                "title": "__e2e_daily_after_3__",
                "schedule_type": "Partner Onboarding",
                "start_time": base_start,
                "end_time": base_end,
                "timezone": "Asia/Kolkata",
                "is_recurring": True,
                "recurrence": {
                    "frequency": "daily",
                    "interval": 1,
                    "end_type": "after_count",
                    "end_count": 3,
                },
            },
        )
        assert upd_rec.status_code == 200 and upd_rec.json().get("success")

        lst = client.get(
            "/api/platform/compat/schedules",
            params={
                "calendar_id": created_cal_id,
                "start_date": "2027-01-31T00:00:00Z",
                "end_date": "2027-02-10T23:59:59Z",
            },
        )
        assert lst.status_code == 200 and lst.json().get("success")
        occ_items = [x for x in (lst.json().get("data") or []) if "__e2e_daily_after_3__" in str(x.get("title") or "")]
        assert len(occ_items) == 3, f"Expected 3 daily occurrences, got {len(occ_items)}: {occ_items}"
        assert occ_items[0]["id"] == s1
        assert occ_items[1]["id"] == f"{s1}_inst_2027-02-02"
        assert occ_items[2]["id"] == f"{s1}_inst_2027-02-03"

        # 3. Detail/RSVP/Comment on virtual occurrence `_inst_2027-02-02`
        v_id = f"{s1}_inst_2027-02-02"
        det_v = client.get(f"/api/platform/compat/schedules/{v_id}")
        assert det_v.status_code == 200 and det_v.json()["data"]["original_instance_date"] == "2027-02-02"
        assert client.post(f"/api/platform/compat/schedules/{v_id}/rsvp", json={"status": "tentative"}).status_code == 200
        assert client.post(f"/api/platform/compat/schedules/{v_id}/comments", json={"comment_text": "Virtual check"}).status_code == 200

        # 4. Scoped edit: `this_event` on day 2 creates override without changing day 3
        ov_upd = client.patch(
            f"/api/platform/compat/schedules/{v_id}?recurrence_scope=this_event&target_instance_date=2027-02-02",
            json={
                "calendar_id": created_cal_id,
                "title": "__e2e_daily_after_3_OV2__",
                "schedule_type": "Partner Meeting",
                "start_time": "2027-02-02T12:00:00+05:30",
                "end_time": "2027-02-02T13:00:00+05:30",
                "timezone": "Asia/Kolkata",
            },
        )
        assert ov_upd.status_code == 200 and ov_upd.json().get("success")
        if ov_upd.json().get("id") and str(ov_upd.json()["id"]) != s1:
            created_sched_ids.append(str(ov_upd.json()["id"]))

        lst2 = client.get(
            "/api/platform/compat/schedules",
            params={
                "calendar_id": created_cal_id,
                "start_date": "2027-01-31T00:00:00Z",
                "end_date": "2027-02-10T23:59:59Z",
            },
        ).json()["data"]
        titles2 = sorted([str(x.get("title")) for x in lst2])
        assert titles2 == sorted(["__e2e_daily_after_3__", "__e2e_daily_after_3__", "__e2e_daily_after_3_OV2__"]), titles2

        # 5. Scoped delete `this_event` on day 3 removes only day 3 (exdate)
        del_3 = client.delete(
            f"/api/platform/compat/schedules/{s1}_inst_2027-02-03?recurrence_scope=this_event&target_instance_date=2027-02-03"
        )
        assert del_3.status_code == 200 and del_3.json().get("success")
        lst3 = client.get(
            "/api/platform/compat/schedules",
            params={
                "calendar_id": created_cal_id,
                "start_date": "2027-01-31T00:00:00Z",
                "end_date": "2027-02-10T23:59:59Z",
            },
        ).json()["data"]
        assert len(lst3) == 2

        # 6. Weekly multi-day (`MO, WE`) + `until_date`
        cr_wk = client.post(
            "/api/platform/compat/schedules",
            json={
                "calendar_id": created_cal_id,
                "title": "__e2e_weekly_mw__",
                "schedule_type": "SLA & Support Escalation",
                "start_time": "2027-03-01T09:00:00+05:30",
                "end_time": "2027-03-01T10:00:00+05:30",
                "timezone": "Asia/Kolkata",
                "is_recurring": True,
                "recurrence": {
                    "frequency": "weekly",
                    "interval": 1,
                    "days_of_week": ["MO", "WE"],
                    "end_type": "until_date",
                    "end_date": "2027-03-10",
                },
            },
        )
        assert cr_wk.status_code == 200 and cr_wk.json().get("success")
        s_wk = str(cr_wk.json()["id"])
        created_sched_ids.append(s_wk)
        lst_wk = client.get(
            "/api/platform/compat/schedules",
            params={
                "calendar_id": created_cal_id,
                "start_date": "2027-03-01T00:00:00Z",
                "end_date": "2027-03-15T23:59:59Z",
            },
        ).json()["data"]
        wk_dates = [x["original_instance_date"] for x in lst_wk if x.get("title") == "__e2e_weekly_mw__"]
        assert wk_dates == ["2027-03-01", "2027-03-03", "2027-03-08", "2027-03-10"], wk_dates

        # 7. Conflict detection + force_override + availability
        conf_res = client.post(
            "/api/platform/compat/schedules",
            json={
                "calendar_id": created_cal_id,
                "title": "__e2e_conflict_check__",
                "schedule_type": "Partner Meeting",
                "start_time": "2027-02-01T10:15:00+05:30",
                "end_time": "2027-02-01T10:45:00+05:30",
                "timezone": "Asia/Kolkata",
                "resources": [{"resource_id": res_id}],
            },
        )
        assert conf_res.status_code == 200
        assert conf_res.json().get("code") == "SCHEDULE_CONFLICT", conf_res.json()

        conf_ok = client.post(
            "/api/platform/compat/schedules",
            json={
                "calendar_id": created_cal_id,
                "title": "__e2e_conflict_forced__",
                "schedule_type": "Partner Meeting",
                "start_time": "2027-02-01T10:15:00+05:30",
                "end_time": "2027-02-01T10:45:00+05:30",
                "timezone": "Asia/Kolkata",
                "resources": [{"resource_id": res_id}],
                "force_override": True,
            },
        )
        assert conf_ok.status_code == 200 and conf_ok.json().get("success")
        created_sched_ids.append(str(conf_ok.json()["id"]))

        avail = client.get(
            "/api/platform/compat/calendar/availability",
            params={"target_date": "2027-02-01", "resource_ids": res_id},
        )
        assert avail.status_code == 200 and len(avail.json().get("busy_slots") or []) >= 1

        # 8. History & Exports (.ics + .csv)
        hist = client.get(f"/api/platform/compat/schedules/{s1}/history")
        assert hist.status_code == 200 and len(hist.json().get("data") or []) >= 2

        ics_r = client.get(
            "/api/platform/compat/calendar/export",
            params={"format": "ics", "calendar_id": created_cal_id},
        )
        assert ics_r.status_code == 200 and "BEGIN:VCALENDAR" in ics_r.text and "RRULE:FREQ=DAILY" in ics_r.text

        csv_r = client.get(
            "/api/platform/compat/calendar/export",
            params={"format": "csv", "calendar_id": created_cal_id},
        )
        assert csv_r.status_code == 200 and "__e2e_weekly_mw__" in csv_r.text
    finally:
        for sid in reversed(created_sched_ids):
            client.delete(f"/api/platform/compat/schedules/{sid}?recurrence_scope=entire_series")
        if created_cal_id:
            client.delete(f"/api/platform/compat/calendars/{created_cal_id}")

        async def _clean():
            for sid in created_sched_ids:
                await exec_sql(
                    "DELETE FROM public.platform_calendar_events WHERE id = %s::uuid OR recurring_parent_id = %s::uuid;",
                    (sid, sid),
                    fetch=False,
                )
            if created_cal_id:
                await exec_sql("DELETE FROM public.platform_calendars WHERE id = %s::uuid;", (created_cal_id,), fetch=False)
            if created_res_id:
                await exec_sql("DELETE FROM public.calendar_resources WHERE id = %s::uuid;", (created_res_id,), fetch=False)

        asyncio.run(_clean())
        app.dependency_overrides.clear()


if __name__ == "__main__":
    unittest.main()
