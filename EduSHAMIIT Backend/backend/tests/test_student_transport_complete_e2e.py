"""
Complete End-to-End Test Suite for Student Transport & Driver/Admin Two-Way Integration.
Runs against the live HTTP/WebSocket backend and PostgreSQL database, cleaning up
all synthetic test records in finally blocks.
"""
import asyncio
import json
import os
import sys
import uuid
from datetime import datetime, timedelta, timezone, date

import httpx
import websockets
from jose import jwt

backend_dir = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
for candidate in (backend_dir, os.getcwd(), "/app"):
    if os.path.isdir(os.path.join(candidate, "app")) and candidate not in sys.path:
        sys.path.insert(0, candidate)

from app.config import settings
from app.services.db_pool import exec_sql

API_BASE = os.environ.get("API_BASE_URL", "http://127.0.0.1:8000/api")
WS_BASE = os.environ.get("WS_BASE_URL", "ws://127.0.0.1:8000/api")

INSTITUTE_A = "11111111-1111-1111-1111-111111111111"
INSTITUTE_B = "22222222-2222-2222-2222-222222222222"

STUDENT_AARAV = "10000000-0000-0000-0000-000000000001"
STUDENT_ADITI_SHARMA = "9ec75501-9564-4508-8ab4-29609009415f"
PARENT_ANITA = "48ad0f68-aaf6-424b-a90a-fae7a87346f7"
DRIVER_DAVE_PROFILE = "77777777-7777-7777-7777-777777777777"
ADMIN_USER = "5198c4b0-f1cb-45db-9649-41688d0438ba"

ROUTE_001 = "2891551a-78a5-469d-be62-7bbe75ad6de7"
ROUTE_002 = "3bb79ba5-c556-4ba2-8882-c91c7dee884a"
STOP_3_SEC63 = "baa5dddc-2aee-4355-adce-aa1c9068ead2"
STOP_1_SEC62 = "92824b97-4232-4b38-b51a-b44d79b574d9"
STOP_2_FORTUNE = "1ea6e433-14b6-4f04-875a-eb43f1a51f01"
STOP_7_R1 = "5329a2f6-3c48-411c-a887-f667cbd69e3f"


def _make_token(user_id: str, role: str, institute_id: str = INSTITUTE_A, email: str = "") -> str:
    now = datetime.now(timezone.utc)
    payload = {
        "sub": user_id,
        "user_id": user_id,
        "role": role,
        "user_role": role,
        "institute_id": institute_id,
        "email": email or f"{role}@test.local",
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(hours=2)).timestamp()),
    }
    return jwt.encode(payload, settings.JWT_SECRET, algorithm="HS256")


def _headers(token: str, institute_id: str = INSTITUTE_A) -> dict:
    return {
        "Authorization": f"Bearer {token}",
        "X-Institute-Id": institute_id,
        "Content-Type": "application/json",
    }


async def run_all_tests():
    print("=" * 72)
    print("RUNNING COMPLETE STUDENT TRANSPORT & DRIVER INTEGRATION E2E SUITE")
    print("=" * 72)

    tok_student = _make_token(STUDENT_AARAV, "student", INSTITUTE_A, "aarav@shamiit.com")
    tok_parent = _make_token(PARENT_ANITA, "parent", INSTITUTE_A, "anita.sharma@email.com")
    tok_driver = _make_token(DRIVER_DAVE_PROFILE, "driver", INSTITUTE_A, "driver@edushamiit.com")
    tok_admin = _make_token(ADMIN_USER, "admin", INSTITUTE_A, "admin@shamiit.com")

    created_trip_id = None
    created_leave_id = None
    created_req_id = None

    # Save original student assignment for Aarav & vehicle coordinates
    orig_st = await exec_sql(
        "SELECT route_id, transport_route_id, stop_id, transport_stop_id, drop_stop_id FROM public.student_transport WHERE institute_id = %s::uuid AND student_id = %s::uuid;",
        (INSTITUTE_A, STUDENT_AARAV),
    )

    try:
        async with httpx.AsyncClient(timeout=20.0) as client:
            # 1. RBAC & Isolation Tests
            print("\n[1] Testing RBAC & cross-student / cross-institute isolation...")
            r_unauth = await client.get(f"{API_BASE}/student/transport/overview")
            assert r_unauth.status_code in (401, 403), f"Expected 401/403 unauth, got {r_unauth.status_code}"

            r_cross_stu = await client.get(
                f"{API_BASE}/student/transport/overview",
                params={"student_id": STUDENT_ADITI_SHARMA},
                headers=_headers(tok_student),
            )
            assert r_cross_stu.status_code == 403, f"Expected 403 cross-student, got {r_cross_stu.status_code}"

            r_cross_sch = await client.get(
                f"{API_BASE}/student/transport/overview",
                headers=_headers(tok_student, institute_id=INSTITUTE_B),
            )
            assert r_cross_sch.status_code == 403, f"Expected 403 cross-institute, got {r_cross_sch.status_code}"
            print("    PASS: Cross-student & cross-institute rejected with 403")

            # 2. Guardian / Parent Ward Resolution
            print("\n[2] Testing Guardian access to Ward transport overview...")
            r_wards = await client.get(f"{API_BASE}/student/transport/wards", headers=_headers(tok_parent))
            assert r_wards.status_code == 200, r_wards.text
            wards_data = r_wards.json()["data"]
            assert any(w["id"] == STUDENT_ADITI_SHARMA for w in wards_data["wards"]), wards_data

            r_parent_ov = await client.get(
                f"{API_BASE}/student/transport/overview",
                headers=_headers(tok_parent),
            )
            assert r_parent_ov.status_code == 200, r_parent_ov.text
            assert r_parent_ov.json()["data"]["assigned"] is True
            print("    PASS: Parent resolves ward Aditi Sharma & sees assigned route")

            # 3. Student Overview before trip start (not_started / offline honesty)
            print("\n[3] Testing Overview before active trip & GPS honesty...")
            r_ov0 = await client.get(f"{API_BASE}/student/transport/overview", headers=_headers(tok_student))
            assert r_ov0.status_code == 200, r_ov0.text
            d0 = r_ov0.json()["data"]
            assert d0["assigned"] is True
            assert d0["driver"]["name"] == "Dave Driver", f"Unexpected driver: {d0['driver']}"
            assert len(d0["stops"]) == 14, f"Expected 14 stops on RT-001, got {len(d0['stops'])}"
            assert d0["my_stop_card"]["pickup_stop_name"] == "Sector 63 Bus Stop"
            assert d0["gps"]["gps_status"] in ("trip_not_started", "trip_completed", "offline", "unavailable", "stale", "live")
            print(f"    PASS: Overview loaded (status={d0['calculated_status']['code']}, gps={d0['gps']['gps_status']})")

            # 4. WebSocket Auth Failure Tests
            print("\n[4] Testing WebSocket auth rejection...")
            ws_rejected = False
            try:
                async with websockets.connect(f"{WS_BASE}/ws/transport/{ROUTE_001}") as _:
                    pass
            except Exception:
                ws_rejected = True
            assert ws_rejected, "Unauthenticated WS connection should be rejected"
            print("    PASS: Unauthenticated WebSocket rejected")

            # 5. Live Trip Start + Real-time Bidirectional WebSocket + Location + Student Availability
            print("\n[5] Testing Driver Start Trip -> Live Bus GPS -> Student WS + Availability Pin -> Driver State...")
            r_start = await client.post(
                f"{API_BASE}/transport/driver/trips/start",
                headers=_headers(tok_driver),
                json={"route_id": ROUTE_001, "trip_type": "pickup"},
            )
            assert r_start.status_code == 200, r_start.text
            created_trip_id = r_start.json()["data"]["id"]

            async with websockets.connect(f"{WS_BASE}/ws/transport/{ROUTE_001}?token={tok_student}") as ws_student, \
                       websockets.connect(f"{WS_BASE}/ws/transport/{ROUTE_001}?token={tok_driver}") as ws_driver:
                # Drain initial connected frames
                c_stu = json.loads(await asyncio.wait_for(ws_student.recv(), timeout=5))
                c_drv = json.loads(await asyncio.wait_for(ws_driver.recv(), timeout=5))
                assert c_stu["type"] == "connected"
                assert c_drv["type"] == "connected"

                # Driver sends live GPS near Student's Stop 3 (28.6209, 77.36075)
                r_loc = await client.post(
                    f"{API_BASE}/transport/driver/trips/{created_trip_id}/location",
                    headers=_headers(tok_driver),
                    json={
                        "latitude": 28.62085,
                        "longitude": 77.36070,
                        "speed": 28.0,
                        "heading": 90.0,
                        "live_status": "on_route",
                    },
                )
                assert r_loc.status_code == 200, r_loc.text

                # Student WS must receive bus_location_updated
                ev_bus = None
                for _ in range(5):
                    msg = json.loads(await asyncio.wait_for(ws_student.recv(), timeout=5))
                    if msg.get("type") == "bus_location_updated":
                        ev_bus = msg
                        break
                assert ev_bus is not None, "Student did not receive bus_location_updated over WS"
                assert abs(float(ev_bus["data"]["latitude"]) - 28.62085) < 1e-4

                # Check Student Overview now shows LIVE GPS and approaching/arrived status
                r_ov_live = await client.get(f"{API_BASE}/student/transport/overview", headers=_headers(tok_student))
                assert r_ov_live.status_code == 200
                dl = r_ov_live.json()["data"]
                assert dl["gps"]["gps_status"] == "live", dl["gps"]
                assert dl["gps"]["is_stale"] is False
                assert dl["calculated_status"]["code"] in ("arrived_at_stop", "approaching_stop"), dl["calculated_status"]

                # Student sets availability to at_stop + shares GPS location
                r_avail = await client.post(
                    f"{API_BASE}/student/transport/availability",
                    headers=_headers(tok_student),
                    json={
                        "status": "at_stop",
                        "trip_type": "pickup",
                        "note": "Waiting near blue gate",
                        "share_location": True,
                        "latitude": 28.62091,
                        "longitude": 77.36076,
                        "accuracy_m": 8.5,
                    },
                )
                assert r_avail.status_code == 200, r_avail.text

                # Driver WS must receive student_availability_updated
                ev_avail = None
                for _ in range(5):
                    msg = json.loads(await asyncio.wait_for(ws_driver.recv(), timeout=5))
                    if msg.get("type") == "student_availability_updated":
                        ev_avail = msg
                        break
                assert ev_avail is not None, "Driver did not receive student_availability_updated over WS"
                assert ev_avail["data"]["student_id"] == STUDENT_AARAV

                # Driver GET trip state sees Aarav's pin + availability
                r_tstate = await client.get(
                    f"{API_BASE}/transport/driver/trips/{created_trip_id}/state",
                    headers=_headers(tok_driver),
                )
                assert r_tstate.status_code == 200, r_tstate.text
                tstudents = r_tstate.json()["data"]["students"]
                aarav_row = next(s for s in tstudents if s["id"] == STUDENT_AARAV)
                assert aarav_row["availability_status"] == "at_stop", aarav_row
                assert aarav_row["share_location"] is True
                assert abs(float(aarav_row["student_latitude"]) - 28.62091) < 1e-4
                print("    PASS: Bidirectional WS + live GPS + student live pin synced cleanly")

            # 6. Stale GPS Detection (>180s old ping while in_progress)
            print("\n[6] Testing Stale GPS explicit warning (>180s)...")
            await exec_sql(
                "UPDATE public.vehicles SET last_ping_at = NOW() - INTERVAL '10 minutes' WHERE id = (SELECT vehicle_id FROM public.transport_routes WHERE id = %s::uuid);",
                (ROUTE_001,),
                fetch=False,
            )
            r_ov_stale = await client.get(f"{API_BASE}/student/transport/overview", headers=_headers(tok_student))
            ds = r_ov_stale.json()["data"]
            assert ds["gps"]["gps_status"] == "stale", ds["gps"]
            assert ds["gps"]["is_stale"] is True
            assert ds["gps"]["warning_message"], "Expected stale GPS warning message"
            print(f"    PASS: Stale GPS flagged properly: {ds['gps']['warning_message']}")

            # 7. Approved Leave Integration & Driver Skip Stop + End Trip
            print("\n[7] Testing Approved Leave on Stop 7 -> Driver All-Absent Skip Stop & End Trip...")
            ist_today = (datetime.now(timezone.utc) + timedelta(hours=5, minutes=30)).date()
            stu_naresh = "073cf4b4-7678-4a9d-bca8-a186d4e3bf5e"  # Sole student at STOP_7_R1 on RT-001
            leave_rows = await exec_sql(
                """
                INSERT INTO public.leave_applications (institute_id, applicant_id, applicant_role, leave_type, start_date, end_date, reason, status, approved_at)
                VALUES (%s::uuid, %s::uuid, 'student', 'sick', %s::date, %s::date, 'E2E Fever Leave', 'approved', NOW())
                RETURNING id;
                """,
                (INSTITUTE_A, stu_naresh, ist_today, ist_today),
            )
            created_leave_id = str(leave_rows[0]["id"])

            r_tstate2 = await client.get(
                f"{API_BASE}/transport/driver/trips/{created_trip_id}/state",
                headers=_headers(tok_driver),
            )
            assert r_tstate2.status_code == 200
            tdata2 = r_tstate2.json()["data"]
            naresh_row = next(s for s in tdata2["students"] if s["id"] == stu_naresh)
            assert naresh_row["on_leave"] is True, naresh_row
            stop7_row = next(st for st in tdata2["stops"] if st["id"] == STOP_7_R1)
            assert stop7_row["all_students_absent"] is True, stop7_row

            # Driver skips Stop 7, completes remaining stops, and ends trip
            r_skip = await client.post(
                f"{API_BASE}/transport/driver/trips/{created_trip_id}/action",
                headers=_headers(tok_driver),
                json={"action": "skip_stop", "payload": {"stop_id": STOP_7_R1}},
            )
            assert r_skip.status_code == 200, r_skip.text
            assert r_skip.json()["stop_status"] == "skipped"

            for st in tdata2["stops"]:
                if st["id"] != STOP_7_R1:
                    r_cs = await client.post(
                        f"{API_BASE}/transport/driver/trips/{created_trip_id}/stops/{st['id']}/complete",
                        headers=_headers(tok_driver),
                    )
                    assert r_cs.status_code == 200, r_cs.text

            r_end = await client.post(
                f"{API_BASE}/transport/driver/trips/{created_trip_id}/action",
                headers=_headers(tok_driver),
                json={"action": "end", "payload": {}},
            )
            assert r_end.status_code == 200, r_end.text
            assert r_end.json()["trip_status"] == "completed"
            print("    PASS: Approved leave surfaced -> Skip Stop logged -> Trip ended cleanly")

            # 8. Calendar-Driven Schedule (Holidays in Asia/Kolkata, Sunday, Operational)
            print("\n[8] Testing Calendar-Driven Schedule...")
            r_sched = await client.get(
                f"{API_BASE}/student/transport/schedule",
                params={"start_date": "2026-01-01", "end_date": "2026-01-07"},
                headers=_headers(tok_student),
            )
            assert r_sched.status_code == 200, r_sched.text
            days = r_sched.json()["data"]["days"]
            assert len(days) == 7
            assert days[0]["day_status"] == "holiday", days[0]  # 2026-01-01 New Year holiday
            assert days[3]["day_status"] == "weekly_off", days[3]  # 2026-01-04 Sunday
            assert days[4]["day_status"] == "operational" and days[4]["pickup_summary"] is not None, days[4]
            print("    PASS: Calendar Schedule accurately distinguishes holiday, weekly_off & operational")

            # 9. Change Route Request Workflow (Submit -> No premature mutation -> Admin Approve -> Mutates -> Revert)
            print("\n[9] Testing Route Change Request Workflow...")
            r_routes = await client.get(f"{API_BASE}/student/transport/routes", headers=_headers(tok_student))
            assert r_routes.status_code == 200, r_routes.text
            assert len(r_routes.json()["data"]["available_routes"]) >= 2

            r_req = await client.post(
                f"{API_BASE}/student/transport/change-requests",
                headers=_headers(tok_student),
                json={
                    "requested_route_id": ROUTE_001,
                    "requested_stop_id": STOP_2_FORTUNE,
                    "effective_from": (ist_today + timedelta(days=2)).isoformat(),
                    "reason": "Closer bus stop after shifting apartment",
                    "notes": "E2E test request",
                },
            )
            assert r_req.status_code == 200, r_req.text
            created_req_id = r_req.json()["data"]["id"]

            # Verify assignment did NOT change on submission
            r_ov_pre = await client.get(f"{API_BASE}/student/transport/overview", headers=_headers(tok_student))
            assert r_ov_pre.json()["data"]["assignment"]["pickup_stop_id"] == STOP_3_SEC63

            # Admin lists and approves
            r_list_cr = await client.get(f"{API_BASE}/transport/change-requests", headers=_headers(tok_admin))
            assert r_list_cr.status_code == 200, r_list_cr.text
            assert any(c["id"] == created_req_id for c in r_list_cr.json()["data"])

            r_rev = await client.post(
                f"{API_BASE}/transport/change-requests/{created_req_id}/review",
                headers=_headers(tok_admin),
                json={"status": "approved", "remarks": "Approved by transport office"},
            )
            assert r_rev.status_code == 200, r_rev.text

            r_ov_post = await client.get(f"{API_BASE}/student/transport/overview", headers=_headers(tok_student))
            assert r_ov_post.json()["data"]["assignment"]["pickup_stop_id"] == STOP_2_FORTUNE
            print("    PASS: Route Change Request respects approval workflow end to end")

            # 10. Signed QR Bus Pass + Driver Verification
            print("\n[10] Testing Signed QR Bus Pass & Driver Verification...")
            r_pass = await client.get(f"{API_BASE}/student/transport/bus-pass", headers=_headers(tok_student))
            assert r_pass.status_code == 200, r_pass.text
            qr_token = r_pass.json()["data"]["qr_token"]

            r_ver_ok = await client.post(
                f"{API_BASE}/transport/bus-pass/verify",
                headers=_headers(tok_driver),
                json={"qr_token": qr_token, "route_id": ROUTE_001},
            )
            assert r_ver_ok.status_code == 200 and r_ver_ok.json()["valid"] is True and r_ver_ok.json()["route_matches"] is True

            r_ver_bad = await client.post(
                f"{API_BASE}/transport/bus-pass/verify",
                headers=_headers(tok_driver),
                json={"qr_token": qr_token + "tamper", "route_id": ROUTE_001},
            )
            assert r_ver_bad.status_code == 200 and r_ver_bad.json()["valid"] is False
            print("    PASS: Signed QR Bus Pass verified & tampered token rejected")

            # 11. Alerts & Alert Preferences (Emergency always enforced)
            print("\n[11] Testing Alerts Feed & Mandatory Emergency Alert Preference...")
            r_alerts = await client.get(f"{API_BASE}/student/transport/alerts", headers=_headers(tok_student))
            assert r_alerts.status_code == 200, r_alerts.text

            r_pref_upd = await client.put(
                f"{API_BASE}/student/transport/alert-preferences",
                headers=_headers(tok_student),
                json={"delays": False, "emergency_alerts": False, "arrival_reminder_minutes": 5},
            )
            assert r_pref_upd.status_code == 200, r_pref_upd.text
            pref_data = r_pref_upd.json()["data"]
            assert pref_data["delays"] is False
            assert pref_data["emergency_alerts"] is True, "Emergency alerts MUST remain locked ON"
            assert pref_data["arrival_reminder_minutes"] == 5

            r_read = await client.post(
                f"{API_BASE}/student/transport/alerts/read",
                headers=_headers(tok_student),
                json={},
            )
            assert r_read.status_code == 200
            print("    PASS: Alerts & mandatory emergency preferences verified")

        print("\n" + "=" * 72)
        print("ALL 11 COMPLETE TRANSPORT E2E SCENARIOS PASSED 100%!")
        print("=" * 72)
    finally:
        # Clean up synthetic test records cleanly
        if created_req_id:
            await exec_sql("DELETE FROM public.student_transport_change_requests WHERE id = %s::uuid;", (created_req_id,), fetch=False)
        if orig_st:
            row0 = orig_st[0]
            await exec_sql(
                """
                UPDATE public.student_transport
                SET route_id = %s, transport_route_id = %s, stop_id = %s, transport_stop_id = %s, drop_stop_id = %s
                WHERE institute_id = %s::uuid AND student_id = %s::uuid;
                """,
                (row0["route_id"], row0["transport_route_id"], row0["stop_id"], row0["transport_stop_id"], row0["drop_stop_id"], INSTITUTE_A, STUDENT_AARAV),
                fetch=False,
            )
        if created_leave_id:
            await exec_sql("DELETE FROM public.leave_applications WHERE id = %s::uuid;", (created_leave_id,), fetch=False)
        if created_trip_id:
            await exec_sql("DELETE FROM public.vehicle_location_logs WHERE trip_id = %s::uuid;", (created_trip_id,), fetch=False)
            await exec_sql("DELETE FROM public.trip_stop_logs WHERE trip_id = %s::uuid;", (created_trip_id,), fetch=False)
            await exec_sql("DELETE FROM public.student_trip_logs WHERE trip_id = %s::uuid;", (created_trip_id,), fetch=False)
            await exec_sql("DELETE FROM public.student_transport_availability WHERE trip_id = %s::uuid OR student_id = %s::uuid;", (created_trip_id, STUDENT_AARAV), fetch=False)
            await exec_sql("DELETE FROM public.vehicle_trips WHERE id = %s::uuid;", (created_trip_id,), fetch=False)
        await exec_sql(
            "DELETE FROM public.notifications WHERE institute_id = %s::uuid AND user_id IN (%s::uuid, %s::uuid) AND reference_type IN ('transport_trip', 'transport_change_request') AND created_at > NOW() - INTERVAL '10 minutes';",
            (INSTITUTE_A, STUDENT_AARAV, ADMIN_USER),
            fetch=False,
        )


if __name__ == "__main__":
    asyncio.run(run_all_tests())
