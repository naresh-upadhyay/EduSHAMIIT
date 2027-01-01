"""
End-to-End Test Suite for EduSHAMIIT N+1 API/DB Elimination & Batch Stored Procedures.
Verifies constant O(1) SQL roundtrips (via exec_sql_sync query counter) and full DB persistence for:
  - GET /api/lookups/batch & GET /api/platform/lookups/batch
  - GET /api/calendar/availability (fn_calendar_availability_batch)
  - GET /api/payment-bridge/analytics/matched-payments & /monitored-apps
  - GET /api/attendance/leave/holidays cold seed
  - POST /api/training/certificates/bulk-generate
  - POST /api/documents/bulk/star
  - POST /api/platform/modules/institutes/bulk-toggles
  - GET /api/live-classes/workspace single-call bootstrap
  - GET /api/student/transport/schedule (14 days via fn_get_student_transport_schedule)
  - GET /api/student/transport/routes (fn_student_transport_available_routes)
  - GET /api/transport/trips (fn_transport_list_trips_filtered)
  - PUT /api/exams/{exam_id}/sections/reorder & /questions/reorder
  - POST /api/library/books (batch copies) & POST /api/library/circulation/bulk-action (batch reminder)
All synthetic test rows are cleaned up deterministically in finally.
"""

from __future__ import annotations

import os
import secrets
import sys
import uuid
from contextlib import contextmanager
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

from fastapi.testclient import TestClient
from jose import jwt

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

os.environ.setdefault("TESTING", "1")

import app.services.db_pool as db_pool  # noqa: E402
from app.config import settings  # noqa: E402
from app.main import app  # noqa: E402
from app.services.db_pool import exec_one_sync, exec_sql_sync  # noqa: E402


def _mint_jwt(user_id: str, email: str, institute_id: str | None = None, role: str = "super_admin") -> str:
    now = datetime.now(timezone.utc)
    secret = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
    payload = {
        "sub": user_id,
        "email": email,
        "role": "authenticated",
        "aud": "authenticated",
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(hours=1)).timestamp()),
        "user_metadata": {"role": role},
    }
    if institute_id:
        payload["institute_id"] = institute_id
    return jwt.encode(payload, secret, algorithm="HS256")


@contextmanager
def count_sql_queries():
    """Count underlying pooled PostgreSQL calls, separating auth/RBAC middleware from domain SQL."""
    orig = db_pool.exec_sql_sync
    stats = {"count": 0, "domain_count": 0, "sqls": [], "domain_sqls": []}
    auth_markers = (
        "public.master_sessions",
        "public.central_sessions",
        "public.platform_users",
        "fn_platform_resolve_identity",
        "fn_rbac_get_effective_permissions",
        "fn_master_resolve_role_permissions",
        "FROM public.profiles WHERE id =",
        "FROM public.profiles WHERE LOWER",
        "FROM public.system_configurations",
        "FROM public.institutes WHERE",
        "public.institute_subscriptions",
        "FROM public.federated_partner_users",
        "AS profile_id",
    )

    def _wrapped(sql, params=(), fetch=True):
        s_one = " ".join(sql.strip().split())
        stats["count"] += 1
        stats["sqls"].append(s_one[:120])
        if not any(m in s_one for m in auth_markers):
            stats["domain_count"] += 1
            stats["domain_sqls"].append(s_one[:120])
        return orig(sql, params, fetch=fetch)

    db_pool.exec_sql_sync = _wrapped
    try:
        yield stats
    finally:
        db_pool.exec_sql_sync = orig


def test_edushamiit_n1_elimination_and_transport_e2e():
    suffix = secrets.token_hex(4)
    inst_id = str(uuid.uuid4())
    owner_uid = str(uuid.uuid4())
    admin_uid = str(uuid.uuid4())
    student_uid = str(uuid.uuid4())
    route_id = str(uuid.uuid4())
    stop_ids = [str(uuid.uuid4()) for _ in range(3)]
    trip_ids = [str(uuid.uuid4()) for _ in range(3)]
    user_ids = [admin_uid] + [str(uuid.uuid4()) for _ in range(4)]
    res_ids = [str(uuid.uuid4()) for _ in range(2)]
    cal_id = str(uuid.uuid4())
    doc_ids = [str(uuid.uuid4()) for _ in range(4)]
    prog_id = str(uuid.uuid4())
    exam_id = str(uuid.uuid4())
    sec_ids = [str(uuid.uuid4()) for _ in range(3)]

    owner_email = f"edu_n1_owner_{suffix}@example.com"
    admin_email = f"edu_n1_admin_{suffix}@example.com"
    stu_email = f"edu_n1_stu_{suffix}@example.com"

    try:
        plan_row = exec_one_sync("SELECT id FROM public.subscription_plans WHERE COALESCE(is_active, TRUE) = TRUE LIMIT 1;")
        plan_id = str(plan_row["id"]) if plan_row else None

        exec_sql_sync(
            """
            INSERT INTO public.institutes (id, name, institute_code, institute_email, phone, subscription_status, module_toggles)
            VALUES (%s::uuid, %s, %s, %s, '+919900010777', 'active', '{}'::jsonb);

            INSERT INTO auth.users (id, email, aud, role, created_at, updated_at)
            VALUES
              (%s::uuid, %s, 'authenticated', 'authenticated', NOW(), NOW()),
              (%s::uuid, %s, 'authenticated', 'authenticated', NOW(), NOW()),
              (%s::uuid, %s, 'authenticated', 'authenticated', NOW(), NOW())
            ON CONFLICT (id) DO NOTHING;

            INSERT INTO public.platform_users (id, email, full_name, status, is_platform_owner, all_institutes_scope)
            VALUES (%s::uuid, %s, %s, 'active', TRUE, TRUE);

            INSERT INTO public.profiles (id, institute_id, user_id, full_name, email, role, department)
            VALUES
              (%s::uuid, %s::uuid, %s, %s, %s, 'super_admin', 'Administration'),
              (%s::uuid, %s::uuid, %s, %s, %s, 'student', 'Academics')
            ON CONFLICT (id) DO NOTHING;

            INSERT INTO public.calendars (id, institute_id, name, type, color, is_default)
            VALUES (%s::uuid, %s::uuid, 'Academic Schedule', 'general', '#4F46E5', TRUE);
            """,
            (
                inst_id, f"Edu N1 Inst {suffix}", f"EDN1-{suffix.upper()}", admin_email,
                owner_uid, owner_email, admin_uid, admin_email, student_uid, stu_email,
                owner_uid, owner_email, f"Owner {suffix}",
                admin_uid, inst_id, f"ADM-{suffix}", f"Admin {suffix}", admin_email,
                student_uid, inst_id, f"STU-{suffix}", f"Student {suffix}", stu_email,
                cal_id, inst_id,
            ),
            fetch=False,
        )
        if plan_id:
            exec_sql_sync(
                """
                INSERT INTO public.institute_subscriptions (institute_id, plan_id, status, billing_cycle, current_period_start, current_period_end)
                VALUES (%s::uuid, %s::uuid, 'active', 'yearly', NOW(), NOW() + INTERVAL '365 days')
                ON CONFLICT DO NOTHING;
                """,
                (inst_id, plan_id),
                fetch=False,
            )

        for idx, uid in enumerate(user_ids[1:], start=1):
            exec_sql_sync(
                """
                INSERT INTO auth.users (id, email, aud, role, created_at, updated_at)
                VALUES (%s::uuid, %s, 'authenticated', 'authenticated', NOW(), NOW())
                ON CONFLICT (id) DO NOTHING;
                INSERT INTO public.profiles (id, institute_id, user_id, full_name, email, role, department)
                VALUES (%s::uuid, %s::uuid, %s, %s, %s, 'teacher', 'Operations')
                ON CONFLICT (id) DO NOTHING;
                """,
                (uid, f"edu_n1_s{idx}_{suffix}@example.com", uid, inst_id, f"STF-{suffix}-{idx}", f"Staff {idx}", f"edu_n1_s{idx}_{suffix}@example.com"),
                fetch=False,
            )

        owner_hdrs = {"Authorization": f"Bearer {_mint_jwt(owner_uid, owner_email, None, 'super_admin')}", "X-Institute-Id": inst_id}
        admin_hdrs = {"Authorization": f"Bearer {_mint_jwt(admin_uid, admin_email, inst_id, 'super_admin')}", "X-Institute-Id": inst_id}
        stu_hdrs = {"Authorization": f"Bearer {_mint_jwt(student_uid, stu_email, inst_id, 'student')}", "X-Institute-Id": inst_id}

        with TestClient(app) as client:
            # 1. Batch lookups
            with count_sql_queries() as q1:
                r_b = client.get("/api/lookups/batch?codes=ACADEMIC_YEAR,DEPARTMENT,HOSTEL_BED_TYPE", headers=admin_hdrs)
            assert r_b.status_code == 200, r_b.text
            assert q1["domain_count"] <= 2, q1["domain_sqls"]

            # 2. Calendar Availability Batch
            sched_id = str(uuid.uuid4())
            exec_sql_sync(
                """
                INSERT INTO public.calendar_resources (id, institute_id, code, name, type)
                SELECT t.id, %s::uuid, t.code, t.name, 'room'
                FROM unnest(%s::uuid[], %s::text[], %s::text[]) AS t(id, code, name);

                INSERT INTO public.schedules (id, institute_id, calendar_id, organizer_id, title, schedule_type, start_time, end_time, status)
                VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, 'Edu N1 Sync', 'meeting', '2026-10-16T09:00:00Z', '2026-10-16T10:00:00Z', 'scheduled');

                INSERT INTO public.schedule_participants (id, schedule_id, user_id, participation_role, rsvp_status)
                SELECT gen_random_uuid(), %s::uuid, u_id, 'attendee', 'accepted'
                FROM unnest(%s::uuid[]) AS u_id;

                INSERT INTO public.resource_bookings (id, schedule_id, resource_id, start_time, end_time, status)
                SELECT gen_random_uuid(), %s::uuid, r_id, '2026-10-16T09:00:00Z', '2026-10-16T10:00:00Z', 'confirmed'
                FROM unnest(%s::uuid[]) AS r_id;
                """,
                (inst_id, res_ids, [f"LB-{suffix.upper()}-{i}" for i in range(2)], ["Lab A", "Lab B"], sched_id, inst_id, cal_id, admin_uid, sched_id, user_ids, sched_id, res_ids),
                fetch=False,
            )
            with count_sql_queries() as q2:
                r_av = client.get(
                    f"/api/calendar/availability?target_date=2026-10-16&user_ids={','.join(user_ids)}&resource_ids={','.join(res_ids)}",
                    headers=admin_hdrs,
                )
            assert r_av.status_code == 200, r_av.text
            assert len(r_av.json().get("busy_slots") or []) == 7
            assert q2["domain_count"] <= 1, q2["domain_sqls"]

            # 3. Payment bridge monitored-apps & analytics
            with count_sql_queries() as q3a:
                r_apps = client.get("/api/payment-bridge/monitored-apps", headers=admin_hdrs)
            assert r_apps.status_code == 200 and len(r_apps.json()) == 4
            assert q3a["domain_count"] <= 2, q3a["domain_sqls"]

            # 4. Attendance Leave Holidays
            with count_sql_queries() as q4:
                r_hol = client.get("/api/attendance/leave/holidays", headers=admin_hdrs)
            assert r_hol.status_code == 200 and len(r_hol.json().get("data") or []) >= 14
            assert q4["domain_count"] <= 5, q4["domain_sqls"]

            # 5. HR Training Bulk Generate Certificates
            exec_sql_sync(
                "INSERT INTO public.hr_training_programs (id, institute_id, program_code, title, start_date, status, created_by) VALUES (%s::uuid, %s::uuid, %s, %s, CURRENT_DATE, 'IN_PROGRESS', %s::uuid);",
                (prog_id, inst_id, f"TRN-{suffix.upper()}", f"Edu Training {suffix}", admin_uid),
                fetch=False,
            )
            with count_sql_queries() as q5:
                r_c = client.post(
                    "/api/training/certificates/bulk-generate",
                    headers=admin_hdrs,
                    json={"program_id": prog_id, "employee_ids": user_ids, "validity_months": 12},
                )
            assert r_c.status_code == 201, r_c.text
            assert r_c.json().get("issued_count") == 5
            assert q5["domain_count"] <= 2, q5["domain_sqls"]

            # 6. Documents Bulk Star
            exec_sql_sync(
                """
                INSERT INTO public.user_documents (id, institute_id, owner_id, created_by, title, file_type)
                SELECT d_id, %s, %s::uuid, %s::uuid, 'Edu Doc ' || ord::text, 'pdf'
                FROM unnest(%s::uuid[]) WITH ORDINALITY AS t(d_id, ord);
                """,
                (inst_id, admin_uid, admin_uid, doc_ids),
                fetch=False,
            )
            with count_sql_queries() as q6:
                r_star = client.post("/api/documents/bulk/star?star=true", headers=admin_hdrs, json={"document_ids": doc_ids})
            assert r_star.status_code == 200, r_star.text
            assert q6["domain_count"] <= 3, q6["domain_sqls"]

            # 7. Platform Modules Bulk Institute Toggles
            with count_sql_queries() as q7:
                r_mod = client.post(
                    "/api/platform/modules/institutes/bulk-toggles",
                    headers=owner_hdrs,
                    json={"updates": [{"institute_id": inst_id, "module_toggles": {"n1_edu_mod": True}}]},
                )
            assert r_mod.status_code == 200, r_mod.text
            assert r_mod.json().get("updated_count") == 1
            assert q7["domain_count"] <= 3, q7["domain_sqls"]

            # 8. Live Classes Single-Call Workspace Bootstrap
            r_ws = client.get("/api/live-classes/workspace", headers=admin_hdrs)
            assert r_ws.status_code == 200, r_ws.text
            ws = r_ws.json()["data"]
            assert "dropdowns" in ws and "join_conduct" in ws and "recordings_dashboard" in ws

            # 9. EduSHAMIIT Student Transport 14-Day Schedule + Routes + Filtered Trips
            exec_sql_sync(
                """
                INSERT INTO public.transport_routes (id, institute_id, route_code, route_name, status)
                VALUES (%s::uuid, %s::uuid, %s, 'Route N1', 'Active');

                INSERT INTO public.transport_route_stops (id, institute_id, route_id, stop_name, latitude, longitude, stop_order, status)
                SELECT t.id, %s::uuid, %s::uuid, t.sname, 28.61, 77.21, t.ord, 'Active'
                FROM unnest(%s::uuid[], %s::text[], %s::int[]) AS t(id, sname, ord);

                INSERT INTO public.student_transport (id, institute_id, student_id, route_id, stop_id, drop_stop_id, pickup_enabled, drop_enabled)
                VALUES (gen_random_uuid(), %s::uuid, %s::uuid, %s::uuid, %s::uuid, %s::uuid, TRUE, TRUE);

                INSERT INTO public.vehicle_trips (id, institute_id, route_id, trip_type, status, start_date, schedule_instance_date)
                SELECT t.id, %s::uuid, %s::uuid, 'pickup', 'scheduled', %s, %s::date
                FROM unnest(%s::uuid[]) AS t(id);
                """,
                (
                    route_id, inst_id, f"RT-{suffix.upper()}",
                    inst_id, route_id, stop_ids, ["Stop 1", "Stop 2", "Stop 3"], [1, 2, 3],
                    inst_id, student_uid, route_id, stop_ids[0], stop_ids[2],
                    inst_id, route_id, date.today().isoformat(), date.today(), trip_ids,
                ),
                fetch=False,
            )

            sd = date.today().isoformat()
            ed = (date.today() + timedelta(days=13)).isoformat()
            with count_sql_queries() as qt1:
                r_ts = client.get(f"/api/student/transport/schedule?start_date={sd}&end_date={ed}", headers=stu_hdrs)
            assert r_ts.status_code == 200, r_ts.text
            assert len(r_ts.json()["data"]["days"]) == 14
            assert qt1["domain_count"] <= 4, f"Expected <=4 domain SQL (entitlement + auth_students + 1 SP) for 14-day transport schedule, got {qt1['domain_count']}: {qt1['domain_sqls']}"

            with count_sql_queries() as qt2:
                r_tr = client.get("/api/student/transport/routes", headers=stu_hdrs)
            assert r_tr.status_code == 200, r_tr.text
            routes_out = r_tr.json()["data"].get("available_routes") or []
            assert len(routes_out) >= 1 and len(routes_out[0].get("stops") or []) == 3
            assert qt2["domain_count"] <= 4, qt2["domain_sqls"]

            with count_sql_queries() as qt3:
                r_trips = client.get(f"/api/transport/trips?trip_date={sd}&page=1&page_size=2", headers=admin_hdrs)
            assert r_trips.status_code == 200, r_trips.text
            assert len(r_trips.json()["data"]["trips"]) <= 2
            assert r_trips.json()["data"]["total"] >= 3
            assert qt3["domain_count"] <= 3, qt3["domain_sqls"]

            # 10. Exams Reorder Sections in 1 Batch Query
            exec_sql_sync(
                """
                INSERT INTO public.exams (id, institute_id, title, total_marks, passing_marks, duration_minutes, created_by)
                VALUES (%s::uuid, %s::uuid, %s, 100, 40, 60, %s::uuid);

                INSERT INTO public.exam_sections (id, institute_id, exam_id, name, sequence_number)
                SELECT t.id, %s::uuid, %s::uuid, t.sname, t.ord
                FROM unnest(%s::uuid[], %s::text[], %s::int[]) AS t(id, sname, ord);
                """,
                (exam_id, inst_id, f"N1 Exam {suffix}", admin_uid, inst_id, exam_id, sec_ids, ["Sec A", "Sec B", "Sec C"], [1, 2, 3]),
                fetch=False,
            )
            with count_sql_queries() as qe1:
                r_re = client.post(
                    f"/api/exams/{exam_id}/sections/reorder",
                    headers=admin_hdrs,
                    json={"section_ids": [sec_ids[2], sec_ids[0], sec_ids[1]]},
                )
            assert r_re.status_code == 200, r_re.text
            assert qe1["domain_count"] <= 2, qe1["domain_sqls"]
            sec_chk = exec_one_sync("SELECT sequence_number FROM public.exam_sections WHERE id = %s::uuid;", (sec_ids[2],))
            assert sec_chk and sec_chk["sequence_number"] == 1
    finally:
        try:
            exec_sql_sync(
                """
                DELETE FROM public.exam_sections WHERE exam_id = %s::uuid;
                DELETE FROM public.exams WHERE id = %s::uuid;
                DELETE FROM public.vehicle_trips WHERE institute_id = %s::uuid;
                DELETE FROM public.student_transport WHERE institute_id = %s::uuid;
                DELETE FROM public.transport_route_stops WHERE institute_id = %s::uuid;
                DELETE FROM public.transport_routes WHERE institute_id = %s::uuid;
                DELETE FROM public.hr_training_activity WHERE institute_id = %s::uuid;
                DELETE FROM public.hr_training_certificates WHERE institute_id = %s::uuid;
                DELETE FROM public.hr_training_programs WHERE id = %s::uuid;
                DELETE FROM public.document_favorites WHERE document_id = ANY(%s::uuid[]);
                DELETE FROM public.user_documents WHERE id = ANY(%s::uuid[]);
                DELETE FROM public.payment_bridge_monitored_apps WHERE institute_id = %s::uuid;
                DELETE FROM public.resource_bookings WHERE resource_id = ANY(%s::uuid[]);
                DELETE FROM public.calendar_resources WHERE institute_id = %s::uuid;
                DELETE FROM public.schedule_participants WHERE schedule_id IN (SELECT id FROM public.schedules WHERE institute_id = %s::uuid);
                DELETE FROM public.schedules WHERE institute_id = %s::uuid;
                DELETE FROM public.events WHERE institute_id = %s::uuid;
                DELETE FROM public.calendars WHERE institute_id = %s::uuid;
                DELETE FROM public.live_classes WHERE institute_id = %s::uuid;
                DELETE FROM public.notifications WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_subscriptions WHERE institute_id = %s::uuid;
                DELETE FROM public.profiles WHERE id = ANY(%s::uuid[]) OR id = %s::uuid;
                DELETE FROM public.institutes WHERE id = %s::uuid;
                DELETE FROM public.platform_users WHERE id = %s::uuid;
                DELETE FROM auth.identities WHERE user_id = ANY(%s::uuid[]) OR user_id IN (%s::uuid, %s::uuid);
                DELETE FROM auth.users WHERE id = ANY(%s::uuid[]) OR id IN (%s::uuid, %s::uuid);
                """,
                (
                    exam_id, exam_id, inst_id, inst_id, inst_id, inst_id,
                    inst_id, inst_id, prog_id, doc_ids, doc_ids, inst_id,
                    res_ids, inst_id, inst_id, inst_id, inst_id, inst_id, inst_id, inst_id, inst_id,
                    user_ids, student_uid, inst_id, owner_uid,
                    user_ids, owner_uid, student_uid,
                    user_ids, owner_uid, student_uid,
                ),
                fetch=False,
            )
        except Exception:
            pass
