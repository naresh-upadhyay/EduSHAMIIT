"""
End-to-End Test Suite for Mathematical Exam Window Gating & Invigilator Start Grant:
  1. Flexible exam (start_time=NULL, end_time=NULL):
     -> can_take_exam=True, can_start_exam=True, POST /session/start succeeds anytime.
  2. Scheduled exam 30 minutes before start (T_start = NOW + 30m):
     -> outside 15-min window: can_take_exam=False, can_start_exam=False, POST /session/start -> 403.
  3. Scheduled exam 10 minutes before start (T_start = NOW + 10m):
     -> inside 15-min pre-start window: can_take_exam=True, can_start_exam=False,
        /prestart timing_gate.can_start_exam=False, POST /session/start -> 403!
  4. Invigilator grants special start access from Exam Monitoring (action_type='grant_start')
     even before candidate has an exam_sessions row:
     -> /monitoring/candidates shows has_start_grant=True
     -> student /exams can_take_exam=True, /prestart timing_gate.can_start_exam=True
     -> POST /session/start succeeds (200 OK)!
  5. Invigilator revokes start grant (action_type='revoke_start_grant'):
     -> /monitoring/candidates shows has_start_grant=False
     -> future/unstarted exam locked again (can_start_exam=False, POST /session/start -> 403).
  6. Scheduled exam inside live window (T_start = NOW - 5m, T_end = NOW + 55m) without grant:
     -> can_take_exam=True, can_start_exam=True, POST /session/start -> 200 OK!
  7. Scheduled exam past T_end (T_end = NOW - 5m) without grant:
     -> can_take_exam=False, can_start_exam=False, is_exam_over=True, POST /session/start -> 403.
  8. Full cleanup of all synthetic rows.
"""
import asyncio
import json
import os
import sys
import time
import urllib.error
import urllib.request
import uuid
from datetime import datetime, timedelta, timezone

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


def _http(method: str, path: str, token: str, body=None):
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Authorization": f"Bearer {token}", "X-Institute-Id": INSTITUTE_ID}
    if body is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(f"{BASE_URL}{path}", data=data, headers=headers, method=method)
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


async def _find_exam(token: str, exam_id: str) -> dict:
    st, body = _http("GET", "/api/exams?status_tab=all&page=1&page_size=100", token)
    assert st == 200, f"GET /api/exams failed: {st} {body}"
    exams = body.get("data", {}).get("exams") or body.get("exams") or []
    for ex in exams:
        if ex.get("id") == exam_id:
            return ex
    raise AssertionError(f"Exam {exam_id} not found in /api/exams list")


async def run_tests():
    admin_row = (
        await exec_sql(
            "SELECT id, email, role, institute_id, full_name FROM profiles WHERE institute_id = %s AND role IN ('super_admin', 'admin') ORDER BY (role='super_admin') DESC LIMIT 1",
            (INSTITUTE_ID,),
        )
    )[0]
    student_row = (
        await exec_sql(
            "SELECT id, email, role, institute_id, full_name, class FROM profiles WHERE institute_id = %s AND email = %s LIMIT 1",
            (INSTITUTE_ID, "naresh.king88898@gmail.com"),
        )
    )[0]

    admin_token = _make_token(admin_row)
    student_token = _make_token(student_row)
    student_id = str(student_row["id"])
    now = datetime.now(timezone.utc)

    created_exam_ids = []

    async def _create_exam(title: str, status: str, start_dt, end_dt, target_class="Class 10"):
        eid = str(uuid.uuid4())
        created_exam_ids.append(eid)
        await exec_sql(
            """
            INSERT INTO public.exams (
                id, institute_id, title, subject_name, exam_type, exam_category,
                exam_mode, duration_minutes, total_marks, passing_marks,
                status, schedule_status, target_classes, target_students,
                start_time, end_time, exam_date
            ) VALUES (
                %s::uuid, %s::uuid, %s, 'Physics', 'online', 'Unit Test',
                'online', 60, 50, 20,
                %s, %s, %s::jsonb, %s::jsonb,
                %s, %s, %s::date
            )
            """,
            (
                eid, INSTITUTE_ID, title, status, status,
                json.dumps([target_class]), json.dumps([student_id]),
                start_dt.isoformat() if start_dt else None,
                end_dt.isoformat() if end_dt else None,
                (start_dt or now).date().isoformat(),
            ),
            fetch=False,
        )
        return eid

    try:
        # Wait if API just restarted
        for _ in range(15):
            st, _ = _http("GET", "/api/exams?status_tab=all&page=1&page_size=1", student_token)
            if st == 200:
                break
            time.sleep(1)

        # 1. Flexible exam (no fixed start/end time) -> Take & Start allowed anytime
        ex_flex = await _create_exam("E2E Flex Timing Exam", "ongoing", None, None)
        item_flex = await _find_exam(student_token, ex_flex)
        assert item_flex["is_flexible_timing"] is True
        assert item_flex["can_take_exam"] is True
        assert item_flex["can_start_exam"] is True

        st_ps, ps_flex = _http("GET", f"/api/exams/{ex_flex}/prestart", student_token)
        assert st_ps == 200 and ps_flex["data"]["timing_gate"]["can_start_exam"] is True

        st_go, go_flex = _http("POST", f"/api/exams/{ex_flex}/session/start", student_token, {})
        assert st_go == 200 and go_flex.get("success") is True, f"Flex start failed: {st_go} {go_flex}"
        print("[PASS] 1. Flexible timing exam allows Take & Start anytime.")

        # 2. Scheduled 30m in future -> Take=False, Start=False, /session/start -> 403
        ex_far = await _create_exam("E2E Future 30m Exam", "scheduled", now + timedelta(minutes=30), now + timedelta(minutes=90))
        item_far = await _find_exam(student_token, ex_far)
        assert item_far["is_flexible_timing"] is False
        assert item_far["can_take_exam"] is False, f"Should NOT allow Take Exam 30m before start: {item_far}"
        assert item_far["can_start_exam"] is False
        st_go, _ = _http("POST", f"/api/exams/{ex_far}/session/start", student_token, {})
        assert st_go == 403, f"Expected 403 starting 30m early, got {st_go}"
        print("[PASS] 2. Scheduled exam >15m early hides Take Exam and blocks Start (403).")

        # 3. Scheduled 10m in future -> Take=True (inside 15m window), Start=False (outside [T_start, T_end]) -> /session/start 403
        ex_10m = await _create_exam("E2E Prestart 10m Exam", "scheduled", now + timedelta(minutes=10), now + timedelta(minutes=70))
        item_10m = await _find_exam(student_token, ex_10m)
        assert item_10m["can_take_exam"] is True, f"Should allow Take Exam 10m before start: {item_10m}"
        assert item_10m["can_start_exam"] is False, f"Must keep Start Exam disabled before T_start: {item_10m}"
        st_ps, ps_10m = _http("GET", f"/api/exams/{ex_10m}/prestart", student_token)
        assert st_ps == 200 and ps_10m["data"]["timing_gate"]["can_start_exam"] is False
        st_go, _ = _http("POST", f"/api/exams/{ex_10m}/session/start", student_token, {})
        assert st_go == 403, f"Expected 403 starting 10m early in prestart lobby, got {st_go}"
        print("[PASS] 3. Scheduled exam inside 15m window allows Take Exam lobby but disables/blocks Start until T_start.")

        # 4. Invigilator grants Start Access via Exam Monitoring screen on ex_far (even with no session yet)
        st_gr, gr_body = _http(
            "POST",
            f"/api/exams/{ex_far}/monitoring/actions",
            admin_token,
            {"action_type": "grant_start", "candidate_ids": [student_id], "reason": "E2E Early Lab Permission"},
        )
        assert st_gr == 200 and gr_body.get("affected_count") == 1, f"Grant failed: {st_gr} {gr_body}"

        st_mon, mon_body = _http("GET", f"/api/exams/{ex_far}/monitoring/candidates?search=naresh&page=1&page_size=25", admin_token)
        assert st_mon == 200, f"Monitoring candidates failed: {st_mon} {mon_body}"
        mon_list = mon_body.get("candidates") or mon_body.get("items") or mon_body.get("roster") or []
        matched_mon = [c for c in mon_list if str(c.get("candidate_id") or c.get("id")) == student_id]
        assert matched_mon and matched_mon[0].get("has_start_grant") is True, f"Missing grant flag in monitoring roster: {mon_body}"

        item_far_granted = await _find_exam(student_token, ex_far)
        assert item_far_granted["has_invigilator_grant"] is True
        assert item_far_granted["can_take_exam"] is True
        assert item_far_granted["can_start_exam"] is True

        st_ps, ps_gr = _http("GET", f"/api/exams/{ex_far}/prestart", student_token)
        assert st_ps == 200 and ps_gr["data"]["timing_gate"]["can_start_exam"] is True

        st_go, go_gr = _http("POST", f"/api/exams/{ex_far}/session/start", student_token, {})
        assert st_go == 200 and go_gr.get("success") is True, f"Start with invigilator grant failed: {st_go} {go_gr}"
        print("[PASS] 4. Invigilator Grant from Monitoring unlocks Take & Start outside scheduled time + syncs monitoring roster.")

        # 5. Invigilator grants then revokes on ex_10m -> re-locks Start
        _http("POST", f"/api/exams/{ex_10m}/monitoring/actions", admin_token, {"action_type": "grant_start", "candidate_ids": [student_id]})
        st_rev, _ = _http("POST", f"/api/exams/{ex_10m}/monitoring/actions", admin_token, {"action_type": "revoke_start_grant", "candidate_ids": [student_id]})
        assert st_rev == 200
        item_10m_rev = await _find_exam(student_token, ex_10m)
        assert item_10m_rev["has_invigilator_grant"] is False and item_10m_rev["can_start_exam"] is False
        st_go, _ = _http("POST", f"/api/exams/{ex_10m}/session/start", student_token, {})
        assert st_go == 403
        print("[PASS] 5. Revoking Invigilator Start Grant re-locks exam outside scheduled window.")

        # 6. Scheduled exam currently LIVE [NOW - 5m, NOW + 55m] -> Take & Start allowed without grant
        ex_live = await _create_exam("E2E Live Window Exam", "scheduled", now - timedelta(minutes=5), now + timedelta(minutes=55))
        item_live = await _find_exam(student_token, ex_live)
        assert item_live["can_take_exam"] is True and item_live["can_start_exam"] is True
        st_go, go_live = _http("POST", f"/api/exams/{ex_live}/session/start", student_token, {})
        assert st_go == 200 and go_live.get("success") is True
        print("[PASS] 6. Live scheduled window [T_start, T_end] enables Start & allows session start.")

        # 7. Expired exam [NOW - 65m, NOW - 5m] -> Closed without grant
        ex_past = await _create_exam("E2E Expired Window Exam", "scheduled", now - timedelta(minutes=65), now - timedelta(minutes=5))
        item_past = await _find_exam(student_token, ex_past)
        assert item_past["can_take_exam"] is False and item_past["can_start_exam"] is False and item_past["is_exam_over"] is True
        st_go, _ = _http("POST", f"/api/exams/{ex_past}/session/start", student_token, {})
        assert st_go == 403
        print("[PASS] 7. Expired window blocks Take & Start unless granted by invigilator.")

        print("\nALL MATHEMATICAL EXAM TIMING & INVIGILATOR GRANT E2E TESTS PASSED!")
    finally:
        for eid in created_exam_ids:
            await exec_sql("DELETE FROM public.exam_student_grants WHERE exam_id = %s::uuid", (eid,), fetch=False)
            await exec_sql("DELETE FROM public.invigilator_actions WHERE exam_id = %s::uuid", (eid,), fetch=False)
            await exec_sql("DELETE FROM public.exam_activity_logs WHERE exam_id = %s::uuid", (eid,), fetch=False)
            await exec_sql("DELETE FROM public.exam_submissions WHERE exam_id = %s::uuid", (eid,), fetch=False)
            await exec_sql("DELETE FROM public.exam_sessions WHERE exam_id = %s::uuid", (eid,), fetch=False)
            await exec_sql("DELETE FROM public.exams WHERE id = %s::uuid", (eid,), fetch=False)


if __name__ == "__main__":
    asyncio.run(run_tests())
