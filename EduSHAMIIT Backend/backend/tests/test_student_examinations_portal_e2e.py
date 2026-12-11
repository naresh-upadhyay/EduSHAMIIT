"""
Comprehensive End-to-End Test Suite for Student Examinations Portal:
  1. Student Exam Portal Scoping (/api/student/exams, /api/exams, /api/exams/dashboard/overview)
     - Class / Section / Targeted-Student / Non-Draft eligibility checks
  2. Complete Student Exam Flow
     - Pre-start -> Take-Info (no answer-key leakage) -> Session Start -> Save Answer -> Submit
  3. Result & Review Gating
     - Masked scores & 403 on /result while ongoing and unpublished
     - Unlocked Result & Post-Exam Review (/result & /review) once published/completed
  4. Strict Role Security Guards (403 for Student on Live Monitoring, Paper Builder,
     Question Bank, CRUD, Marks Entry, Result Publish, Analytics, Question Paper PDF)
  5. Cleanup of all synthetic test records
"""
import asyncio
import json
import os
import sys
import time
import urllib.error
import urllib.request
from datetime import date, datetime, timedelta, timezone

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
    url = f"{BASE_URL}{path}"
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Authorization": f"Bearer {token}", "X-Institute-Id": INSTITUTE_ID}
    if body is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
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


async def _cleanup_exams(exam_ids: list):
    for eid in exam_ids:
        if not eid:
            continue
        for sql in [
            "DELETE FROM public.exam_activity_logs WHERE institute_id = %s::uuid AND title LIKE 'E2E %%'",
            "DELETE FROM public.exam_marks_entries WHERE exam_id = %s::uuid",
            "DELETE FROM public.exam_submissions WHERE exam_id = %s::uuid",
            "DELETE FROM public.exam_sessions WHERE exam_id = %s::uuid",
            "DELETE FROM public.exam_questions WHERE exam_id = %s::uuid",
            "DELETE FROM public.exam_monitoring_sessions WHERE exam_id = %s::uuid",
            "DELETE FROM public.exams WHERE id = %s::uuid",
        ]:
            param = INSTITUTE_ID if "institute_id" in sql else eid
            await exec_sql(sql, (param,), fetch=False)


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
            (INSTITUTE_ID, "naresh@demo.institute.com"),
        )
    )[0]

    admin_token = _make_token(admin_row)
    student_token = _make_token(student_row)
    today_iso = date.today().isoformat()
    created_exam_ids = []

    try:
        # ------------------------------------------------------------------
        # 1. Baseline Student Portal Reads (/api/student/exams, /api/exams, /overview)
        # ------------------------------------------------------------------
        st, d_student = _http("GET", "/api/student/exams", student_token)
        assert st == 200, f"GET /api/student/exams failed: {st} {d_student}"
        assert d_student.get("success") is True
        assert "data" in d_student and "kpis" in d_student["data"]

        st, d_exams = _http("GET", "/api/exams?status_tab=all&page_size=50", student_token)
        assert st == 200, f"GET /api/exams failed: {st} {d_exams}"
        exams_payload = d_exams.get("data", {})
        assert exams_payload.get("is_student_view") is True, f"Unexpected payload: {d_exams}"
        assert "tab_counts" in exams_payload and "exams" in exams_payload

        st, d_ov = _http("GET", "/api/exams/dashboard/overview", student_token)
        assert st == 200, f"GET /api/exams/dashboard/overview failed: {st} {d_ov}"
        assert d_ov["data"].get("is_student_view") is True

        # Ensure baseline list never contains Draft exams
        for ex in exams_payload["exams"]:
            assert str(ex.get("status", "")).lower() != "draft", f"Draft leaked to student: {ex}"

        # ------------------------------------------------------------------
        # 2. Create Controlled Test Exams for Visibility & Flow Checks
        # ------------------------------------------------------------------
        async def create_exam(payload: dict) -> str:
            code, res = _http("POST", "/api/exams/create", admin_token, payload)
            assert code == 200 and res.get("data", {}).get("id"), f"Create failed: {code} {res}"
            eid = str(res["data"]["id"])
            created_exam_ids.append(eid)
            return eid

        # A. Draft exam (same class -> must remain hidden)
        draft_id = await create_exam({
            "title": "E2E Hidden Draft Exam",
            "exam_type": "Unit Test",
            "subject": "Mathematics",
            "target_classes": ["Class 10"],
            "exam_date": today_iso,
            "duration_minutes": 45,
            "total_marks": 20,
            "passing_marks": 8,
            "status": "draft",
        })

        # B. Other class exam (Class 5 -> must remain hidden from Class 10 student)
        other_class_id = await create_exam({
            "title": "E2E Class 5 Only Exam",
            "exam_type": "Unit Test",
            "subject": "Science",
            "target_classes": ["Class 5"],
            "exam_date": today_iso,
            "duration_minutes": 45,
            "total_marks": 20,
            "passing_marks": 8,
            "status": "scheduled",
        })

        # C. Section mismatch exam (Class 10 Section Z)
        sec_mismatch_id = await create_exam({
            "title": "E2E Class 10 Section Z Exam",
            "exam_type": "Unit Test",
            "subject": "Mathematics",
            "target_classes": ["Class 10"],
            "applicable_sections": ["Z"],
            "exam_date": today_iso,
            "duration_minutes": 45,
            "total_marks": 20,
            "passing_marks": 8,
            "status": "scheduled",
        })

        # D. Targeted other-user exam
        targeted_other_id = await create_exam({
            "title": "E2E Other Student Only",
            "exam_type": "Quiz",
            "subject": "Mathematics",
            "scope": "Targeted Users",
            "target_classes": [],
            "target_students": ["00000000-0000-0000-0000-000000000099"],
            "exam_date": today_iso,
            "duration_minutes": 30,
            "total_marks": 20,
            "passing_marks": 8,
            "status": "scheduled",
        })

        # E. Live eligible exam for Naresh Upadhyay (Class 10, Ongoing window, Unpublished)
        now_utc = datetime.now(timezone.utc)
        live_exam_id = await create_exam({
            "title": "E2E Live Physics Exam",
            "exam_type": "Unit Test",
            "subject": "Mathematics",
            "target_classes": ["Class 10"],
            "exam_date": today_iso,
            "start_time": (now_utc - timedelta(minutes=5)).isoformat(),
            "end_time": (now_utc + timedelta(minutes=55)).isoformat(),
            "duration_minutes": 60,
            "total_marks": 20,
            "passing_marks": 8,
            "status": "scheduled",
            "counts_toward_result": True,
        })
        # Set live_exam to ongoing so student can immediately take it
        code, res = _http(
            "PUT",
            f"/api/exams/{live_exam_id}",
            admin_token,
            {
                "status": "ongoing",
                "end_time": (now_utc + timedelta(minutes=55)).isoformat(),
            },
        )
        assert code == 200, f"Set ongoing failed: {code} {res}"

        # Add 2 MCQ questions (10 marks each) as Admin
        q1_code, q1_res = _http("POST", f"/api/exams/{live_exam_id}/questions", admin_token, {
            "question_text": "What is 2 + 2?",
            "question_type": "mcq",
            "options": ["4", "3", "5", "6"],
            "correct_answer": "4",
            "marks": 10,
            "order_number": 1,
        })
        assert q1_code == 200, f"Q1 create failed: {q1_code} {q1_res}"
        q1_id = str(q1_res["data"]["id"])

        q2_code, q2_res = _http("POST", f"/api/exams/{live_exam_id}/questions", admin_token, {
            "question_text": "What is 5 x 3?",
            "question_type": "mcq",
            "options": ["10", "15", "20", "25"],
            "correct_answer": "15",
            "marks": 10,
            "order_number": 2,
        })
        assert q2_code == 200, f"Q2 create failed: {q2_code} {q2_res}"
        q2_id = str(q2_res["data"]["id"])

        # Verify visibility in /api/student/exams & /api/exams
        st, list_res = _http("GET", "/api/student/exams?search=E2E", student_token)
        assert st == 200
        returned_ids = {str(x["id"]) for x in list_res["data"]["exams"]}
        assert live_exam_id in returned_ids, "Eligible live exam missing from student portal!"
        for forbidden_id in (draft_id, other_class_id, sec_mismatch_id, targeted_other_id):
            assert forbidden_id not in returned_ids, f"Ineligible exam {forbidden_id} leaked into student portal!"
            c_pre, _ = _http("GET", f"/api/exams/{forbidden_id}/prestart", student_token)
            c_take, _ = _http("GET", f"/api/exams/{forbidden_id}/take-info", student_token)
            c_start, _ = _http("POST", f"/api/exams/{forbidden_id}/session/start", student_token, {})
            assert c_pre == 403 and c_take == 403 and c_start == 403, (
                f"Expected 403 for ineligible exam {forbidden_id}, got {(c_pre, c_take, c_start)}"
            )

        live_row = [x for x in list_res["data"]["exams"] if str(x["id"]) == live_exam_id][0]
        assert live_row["can_take_exam"] is True
        assert live_row["can_view_result"] is False
        assert live_row["can_review"] is False

        # ------------------------------------------------------------------
        # 3. Take Exam Flow + Masked Results Before Publish / Completion
        # ------------------------------------------------------------------
        st, pre = _http("GET", f"/api/exams/{live_exam_id}/prestart", student_token)
        assert st == 200, f"Prestart failed: {st} {pre}"

        st, take_info = _http("GET", f"/api/exams/{live_exam_id}/take-info", student_token)
        assert st == 200, f"Take-info failed: {st} {take_info}"
        qs = take_info.get("questions") or take_info.get("data", {}).get("questions") or []
        assert len(qs) == 2, f"Expected 2 questions in take-info, got {len(qs)}"
        for q in qs:
            assert not q.get("correct_answer"), f"Answer key leaked in take-info: {q}"

        st, start_res = _http("POST", f"/api/exams/{live_exam_id}/session/start", student_token, {})
        assert st == 200 and start_res.get("success") is True, f"Session start failed: {st} {start_res}"

        st, save_res = _http(
            "POST",
            f"/api/exams/{live_exam_id}/session/save-answer",
            student_token,
            {"question_id": q1_id, "answer": "4"},
        )
        assert st == 200, f"Save answer failed: {st} {save_res}"

        st, sub_res = _http(
            "POST",
            f"/api/exams/{live_exam_id}/session/submit",
            student_token,
            {"answers": {q1_id: "4", q2_id: "15"}, "is_auto_submit": False},
        )
        assert st == 200 and sub_res.get("success") is True, f"Submit failed: {st} {sub_res}"
        # Score & pass status MUST be masked while exam is ongoing and result is unpublished
        assert sub_res.get("score") is None, f"Score leaked before exam over / publish: {sub_res}"
        assert sub_res.get("is_pass") is None, f"Pass flag leaked before exam over / publish: {sub_res}"
        assert not (sub_res.get("review_access") or {}).get("can_view_answers"), f"Review should stay locked while ongoing: {sub_res}"

        # Re-check portal row -> Submitted & Awaiting Result
        st, after_sub = _http("GET", "/api/student/exams?search=E2E%20Live%20Physics", student_token)
        assert st == 200
        sub_row = after_sub["data"]["exams"][0]
        assert sub_row["status"] == "Submitted", f"Expected Submitted, got {sub_row['status']}"
        assert sub_row["can_take_exam"] is False
        assert sub_row["can_view_result"] is False
        assert sub_row["can_review"] is False
        assert sub_row["obtained_score"] is None
        assert sub_row["percentage"] is None
        assert sub_row["is_pass"] is None

        # Result endpoint must block with 403 while unpublished/ongoing
        st, blocked_res = _http("GET", f"/api/student/exams/{live_exam_id}/result", student_token)
        assert st == 403, f"Expected 403 on result before publish/end, got {st}: {blocked_res}"

        # ------------------------------------------------------------------
        # 4. Publish Result -> Unlocks Result & Post-Exam Review
        # ------------------------------------------------------------------
        st, pub_res = _http("POST", f"/api/exams/{live_exam_id}/results/publish", admin_token)
        assert st == 200 and pub_res.get("success") is True, f"Publish failed: {st} {pub_res}"

        st, after_pub = _http("GET", "/api/student/exams?search=E2E%20Live%20Physics", student_token)
        assert st == 200
        pub_row = after_pub["data"]["exams"][0]
        assert pub_row["status"] == "Result Published", f"Expected Result Published, got {pub_row['status']}"
        assert pub_row["can_take_exam"] is False
        assert pub_row["can_view_result"] is True
        assert pub_row["can_review"] is True
        assert float(pub_row["obtained_score"]) == 20.0, f"Unexpected obtained_score: {pub_row['obtained_score']}"
        assert float(pub_row["percentage"]) == 100.0
        assert pub_row["is_pass"] is True

        st, unlocked_res = _http("GET", f"/api/student/exams/{live_exam_id}/result", student_token)
        assert st == 200 and unlocked_res.get("success") is True, f"Unlocked result failed: {st} {unlocked_res}"
        assert float(unlocked_res["data"]["score_obtained"]) == 20.0
        assert unlocked_res["data"]["is_pass"] is True

        st, rev_res = _http("GET", f"/api/exams/{live_exam_id}/review", student_token)
        assert st == 200 and rev_res.get("success") is True, f"Post-exam review failed: {st} {rev_res}"

        # ------------------------------------------------------------------
        # 5. Security Guards: Student Forbidden on All Staff/Monitoring Endpoints
        # ------------------------------------------------------------------
        forbidden_calls = [
            ("POST", "/api/exams/create", {"title": "Hack"}),
            ("PUT", f"/api/exams/{live_exam_id}", {"title": "Hack"}),
            ("DELETE", f"/api/exams/{live_exam_id}", None),
            ("POST", "/api/exams/bulk/status", {"exam_ids": [live_exam_id], "status": "completed"}),
            ("POST", "/api/exams/bulk/publish", {"exam_ids": [live_exam_id]}),
            ("GET", f"/api/exams/{live_exam_id}/questions", None),
            ("POST", f"/api/exams/{live_exam_id}/questions", {"question_text": "Hack"}),
            ("GET", f"/api/exams/{live_exam_id}/sections", None),
            ("GET", f"/api/exams/{live_exam_id}/preview", None),
            ("GET", "/api/exams/question-bank", None),
            ("GET", "/api/question-bank", None),
            ("GET", f"/api/exams/{live_exam_id}/monitoring/overview", None),
            ("GET", f"/api/exams/{live_exam_id}/monitoring/candidates", None),
            ("POST", f"/api/exams/{live_exam_id}/monitoring/actions", {"action": "force_submit"}),
            ("POST", f"/api/exams/{live_exam_id}/monitoring/controls", {"control": "pause_all"}),
            ("GET", f"/api/exams/{live_exam_id}/monitoring/incidents", None),
            ("POST", f"/api/exams/{live_exam_id}/monitoring/announcements", {"message": "Hack"}),
            ("GET", f"/api/exams/{live_exam_id}/monitoring/audit-logs", None),
            ("GET", f"/api/exams/{live_exam_id}/monitoring/report", None),
            ("POST", f"/api/exams/{live_exam_id}/results/publish", None),
            ("GET", f"/api/exams/{live_exam_id}/results", None),
            ("GET", f"/api/exams/{live_exam_id}/marks", None),
            ("GET", f"/api/exams/{live_exam_id}/analytics", None),
            ("GET", f"/api/exams/{live_exam_id}/pdf", None),
        ]
        for method, path, body in forbidden_calls:
            code, err = _http(method, path, student_token, body)
            assert code == 403, f"SECURITY BREACH: Student got {code} on {method} {path}: {err}"

        print("ALL STUDENT EXAMINATIONS PORTAL E2E TESTS PASSED SUCCESSFULLY!")
    finally:
        await _cleanup_exams(created_exam_ids)


if __name__ == "__main__":
    asyncio.run(run_tests())
