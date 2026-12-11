"""
End-to-End Verification Suite for Real Data-Driven Student Dashboard:
  1. Verifies GET /api/student/dashboard executes fn_get_student_real_dashboard without errors.
  2. Verifies quick_access contains ONLY live routes (no /student/settings, no /student/courses).
  3. Verifies zero-data baseline never falls back to fake 100% attendance or fake Rank #1 on a fresh student.
  4. Inserts real Attendance, Homework (graded + pending), XP transaction, Overdue Fee Invoice,
     Published Notice, and Timetable slot for student and confirms GET /api/student/dashboard
     computes exact real percentages, pending counters, notice items, fee summary, schedule,
     and dynamic actionable insights.
  5. Cleans up all synthetic records completely.
"""
import asyncio
import json
import os
import sys
import time
import urllib.error
import urllib.request
import uuid
from datetime import date, timedelta

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from jose import jwt
from app.services.db_pool import exec_sql

INSTITUTE_ID = "11111111-1111-1111-1111-111111111111"
BASE_URL = "http://127.0.0.1:8000"


def _make_token(row: dict) -> str:
    secret = os.environ.get("SUPABASE_JWT_SECRET") or os.environ.get("JWT_SECRET")
    assert secret, "Missing JWT secret"
    now = int(time.time())
    return jwt.encode(
        {
            "sub": str(row["id"]),
            "email": row["email"],
            "role": row["role"],
            "institute_id": str(row["institute_id"]),
            "full_name": row.get("full_name") or "",
            "aud": "authenticated",
            "iat": now,
            "exp": now + 3600,
        },
        secret,
        algorithm="HS256",
    )


def _http(method: str, path: str, token: str):
    req = urllib.request.Request(
        f"{BASE_URL}{path}",
        headers={"Authorization": f"Bearer {token}", "X-Institute-Id": INSTITUTE_ID},
        method=method,
    )
    try:
        with urllib.request.urlopen(req, timeout=25) as resp:
            raw = resp.read()
            return resp.status, json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        raw = e.read().decode(errors="replace")
        try:
            parsed = json.loads(raw)
        except Exception:
            parsed = {"detail": raw}
        return e.code, parsed


async def run_tests():
    student_row = (
        await exec_sql(
            "SELECT id, email, role, institute_id, full_name, class FROM profiles WHERE institute_id = %s AND email = %s LIMIT 1",
            (INSTITUTE_ID, "naresh@demo.institute.com"),
        )
    )[0]
    admin_row = (
        await exec_sql(
            "SELECT id, email, role, institute_id, full_name FROM profiles WHERE institute_id = %s AND role IN ('super_admin', 'admin') ORDER BY (role='super_admin') DESC LIMIT 1",
            (INSTITUTE_ID,),
        )
    )[0]

    # Create a completely clean scratch student profile to verify zero-data behavior (no fake 100% / Rank 1)
    clean_student_id = str(uuid.uuid4())
    await exec_sql(
        """
        INSERT INTO public.profiles (id, institute_id, user_id, email, full_name, role, class)
        VALUES (%s::uuid, %s::uuid, %s, %s, 'E2E Clean Student', 'student', 'Class 10')
        """,
        (clean_student_id, INSTITUTE_ID, clean_student_id, f"e2e_clean_{clean_student_id[:8]}@demo.institute.com"),
        fetch=False,
    )

    clean_row = {
        "id": clean_student_id,
        "email": f"e2e_clean_{clean_student_id[:8]}@demo.institute.com",
        "role": "student",
        "institute_id": INSTITUTE_ID,
        "full_name": "E2E Clean Student",
    }
    clean_token = _make_token(clean_row)
    main_token = _make_token(student_row)

    created_att_dates = []
    created_hw_ids = []
    created_xp_ids = []
    created_invoice_ids = []
    created_notice_ids = []
    created_tt_ids = []

    try:
        # 1. Verify Quick Access routes contain NO removed / 404 routes
        status, body = _http("GET", "/api/student/dashboard", main_token)
        assert status == 200 and body.get("success") is True, f"Dashboard call failed: {status} {body}"
        quick_access = body.get("data", {}).get("quick_access", [])
        routes = {q.get("route") for q in quick_access}
        assert "/student/settings" not in routes, f"/student/settings must be removed! Found routes: {routes}"
        assert "/student/courses" not in routes, f"/student/courses must be removed! Found routes: {routes}"
        assert "/student/lms" in routes and "/student/exams" in routes and "/student/results" in routes, (
            f"Expected core routes missing in quick_access: {routes}"
        )
        print("[PASS] 1. Quick Access routes verified clean (no /student/settings or /student/courses).")

        # 2. Verify Clean Student shows empty/None metrics instead of fake 100% / Rank 1st
        st_c, body_c = _http("GET", "/api/student/dashboard", clean_token)
        assert st_c == 200 and body_c.get("success") is True, f"Clean student call failed: {st_c} {body_c}"
        stats_c = body_c["data"]["stats"]
        assert stats_c["has_attendance"] is False and stats_c["attendance_pct"] is None, (
            f"Clean student must not fake 100% attendance: {stats_c}"
        )
        assert stats_c["has_results"] is False and stats_c["avg_score"] is None, (
            f"Clean student must not fake avg_score: {stats_c}"
        )
        assert stats_c["class_rank"] is None, f"Clean student must not fake rank 1st: {stats_c}"
        print("[PASS] 2. Clean student baseline returns None (no fake 100% or Rank 1st).")

        # 3. Seed real multi-module records on clean_student_id and verify exact dashboard updates
        today = date.today()
        d1 = (today - timedelta(days=2)).isoformat()
        d2 = (today - timedelta(days=1)).isoformat()
        created_att_dates.extend([d1, d2])

        await exec_sql(
            """
            INSERT INTO public.attendance_daily_records (institute_id, student_id, attendance_date, status, is_all_day, created_by, updated_by)
            VALUES
                (%s::uuid, %s::uuid, %s::date, 'PRESENT', TRUE, %s::uuid, %s::uuid),
                (%s::uuid, %s::uuid, %s::date, 'ABSENT', TRUE, %s::uuid, %s::uuid)
            ON CONFLICT (institute_id, student_id, attendance_date) DO UPDATE SET status = EXCLUDED.status
            """,
            (INSTITUTE_ID, clean_student_id, d1, str(admin_row["id"]), str(admin_row["id"]),
             INSTITUTE_ID, clean_student_id, d2, str(admin_row["id"]), str(admin_row["id"])),
            fetch=False,
        )

        # Homework: 1 graded (80%), 1 pending
        hw_g = str(uuid.uuid4())
        hw_p = str(uuid.uuid4())
        created_hw_ids.extend([hw_g, hw_p])
        await exec_sql(
            """
            INSERT INTO public.homework (id, institute_id, title, due_date, class, max_marks, status)
            VALUES
                (%s::uuid, %s::uuid, 'E2E Dash Graded HW', %s::date, 'Class 10', 50, 'active'),
                (%s::uuid, %s::uuid, 'E2E Dash Pending HW', %s::date, 'Class 10', 25, 'active')
            """,
            (hw_g, INSTITUTE_ID, today.isoformat(), hw_p, INSTITUTE_ID, (today + timedelta(days=1)).isoformat()),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.homework_submissions (id, institute_id, homework_id, student_id, status, marks, submitted_at, graded_at)
            VALUES (gen_random_uuid(), %s::uuid, %s::uuid, %s::uuid, 'graded', 40, NOW(), NOW())
            """,
            (INSTITUTE_ID, hw_g, clean_student_id),
            fetch=False,
        )

        # XP transaction
        xp_id = str(uuid.uuid4())
        created_xp_ids.append(xp_id)
        await exec_sql(
            """
            INSERT INTO public.xp_transactions (id, institute_id, student_id, amount, source_type, description)
            VALUES (%s::uuid, %s::uuid, %s::uuid, 175, 'E2E_TEST', 'Dashboard XP Check')
            """,
            (xp_id, INSTITUTE_ID, clean_student_id),
            fetch=False,
        )

        # Overdue fee invoice
        inv_id = str(uuid.uuid4())
        created_invoice_ids.append(inv_id)
        await exec_sql(
            """
            INSERT INTO public.student_fee_invoices (
                id, institute_id, student_id, invoice_number, title, due_date, total_billed, paid_amount, balance_amount, status
            ) VALUES (%s::uuid, %s::uuid, %s::uuid, %s, 'E2E Overdue Tuition', %s::date, 3500, 500, 3000, 'Overdue')
            """,
            (inv_id, INSTITUTE_ID, clean_student_id, f"E2E-{inv_id[:8]}", (today - timedelta(days=5)).isoformat()),
            fetch=False,
        )

        # Published Notice
        notice_id = str(uuid.uuid4())
        created_notice_ids.append(notice_id)
        await exec_sql(
            """
            INSERT INTO public.notices (id, institute_id, title, content, category, target_audience, is_urgent, status, published_at)
            VALUES (%s::uuid, %s::uuid, 'E2E Science Fair Notice', 'Report to Auditorium at 9 AM.', 'Academic', 'students', TRUE, 'published', NOW())
            """,
            (notice_id, INSTITUTE_ID),
            fetch=False,
        )

        # Timetable slot for today's weekday (Postgres DOW: 0=Sun..6=Sat)
        tt_id = str(uuid.uuid4())
        created_tt_ids.append(tt_id)
        pg_dow = int((await exec_sql("SELECT EXTRACT(DOW FROM CURRENT_DATE)::int AS d"))[0]["d"])
        await exec_sql(
            """
            INSERT INTO public.timetable (id, institute_id, class, day_of_week, start_time, end_time, room)
            VALUES (%s::uuid, %s::uuid, 'Class 10', %s, '09:00', '09:45', 'Room 204')
            """,
            (tt_id, INSTITUTE_ID, pg_dow),
            fetch=False,
        )

        st_live, body_live = _http("GET", "/api/student/dashboard", clean_token)
        assert st_live == 200 and body_live.get("success") is True, f"Live populated dashboard failed: {st_live} {body_live}"
        d_live = body_live["data"]
        stats_live = d_live["stats"]

        assert stats_live["has_attendance"] is True, f"Expected has_attendance=True: {stats_live}"
        assert float(stats_live["attendance_pct"]) == 50.0, f"Expected 50.0% (1 present / 2 total), got {stats_live}"
        assert stats_live["has_results"] is True and float(stats_live["avg_score"]) == 80.0, f"Expected 80.0% avg score: {stats_live}"
        assert int(stats_live["xp_points"]) >= 175, f"Expected >= 175 XP: {stats_live}"
        assert stats_live["class_rank"] is not None, f"Expected computed rank once XP > 0: {stats_live}"
        assert float(d_live["fee_summary"]["outstanding_amount"]) == 3000.0, f"Expected 3000 outstanding: {d_live['fee_summary']}"
        assert int(d_live["fee_summary"]["overdue_count"]) == 1, f"Expected 1 overdue invoice: {d_live['fee_summary']}"
        assert any(n["id"] == notice_id for n in d_live["recent_notices"]), f"Inserted notice missing: {d_live['recent_notices']}"
        assert any(h["id"] == hw_p for h in d_live["pending_homework"]), f"Pending homework missing: {d_live['pending_homework']}"
        assert not any(h["id"] == hw_g for h in d_live["pending_homework"]), "Graded homework must NOT appear in pending list!"
        assert any(s["id"] == tt_id for s in d_live["today_schedule"]), f"Today timetable slot missing: {d_live['today_schedule']}"

        insight_titles = " | ".join(i.get("title", "") for i in d_live["insights"])
        assert "Below 75%" in insight_titles and "Overdue Fee" in insight_titles, (
            f"Expected real computed warnings in insights, got: {d_live['insights']}"
        )
        print("[PASS] 3. Live populated data verified across Attendance, Results, XP, Rank, Fees, Notices, Timetable & Insights.")
        print("\nALL REAL STUDENT DASHBOARD E2E TESTS PASSED SUCCESSFULLY!")
    finally:
        for tid in created_tt_ids:
            await exec_sql("DELETE FROM public.timetable WHERE id = %s::uuid", (tid,), fetch=False)
        for nid in created_notice_ids:
            await exec_sql("DELETE FROM public.notices WHERE id = %s::uuid", (nid,), fetch=False)
        for iid in created_invoice_ids:
            await exec_sql("DELETE FROM public.student_fee_invoices WHERE id = %s::uuid", (iid,), fetch=False)
        for xid in created_xp_ids:
            await exec_sql("DELETE FROM public.xp_transactions WHERE id = %s::uuid", (xid,), fetch=False)
        for hid in created_hw_ids:
            await exec_sql("DELETE FROM public.homework_submissions WHERE homework_id = %s::uuid", (hid,), fetch=False)
            await exec_sql("DELETE FROM public.homework WHERE id = %s::uuid", (hid,), fetch=False)
        if created_att_dates:
            await exec_sql("DELETE FROM public.attendance_daily_records WHERE student_id = %s::uuid", (clean_student_id,), fetch=False)
        await exec_sql("DELETE FROM public.profiles WHERE id = %s::uuid", (clean_student_id,), fetch=False)


if __name__ == "__main__":
    asyncio.run(run_tests())
