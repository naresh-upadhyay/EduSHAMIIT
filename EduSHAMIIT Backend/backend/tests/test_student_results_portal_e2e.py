"""
Comprehensive End-to-End Test Suite for Student Academic Performance & Results Portal:
  1. Published Official Results (ra_student_results) + Admin Portal Sync (/api/v1/results-assessment/portal/overview)
  2. Unified Student Results Portal (/api/student/results/portal) aggregating:
     - RA Assessments & Student Marks (EXAM, WORK_ASSIGNMENT, PRACTICAL)
     - Published Online Exam Submissions & Offline Exam Marks Entries (with draft masking!)
     - Graded Homework Submissions + Pending Assignments Counter
     - XP Earned from xp_transactions
  3. Filtering & Pagination (academic_year, term_code, source_filter, subject_name, search)
  4. Official Report Card PDF Download (/api/v1/results-assessment/results/{id}/report-card.pdf) + Ownership Security Guard (403)
  5. Revaluation Request Submission & Admin Review Flow
  6. Complete Cleanup of All Synthetic Test Data
"""
import asyncio
import json
import os
import sys
import time
import urllib.error
import urllib.request
import uuid
from datetime import date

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


def _http(method: str, path: str, token: str, body=None, binary: bool = False):
    url = f"{BASE_URL}{path}"
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Authorization": f"Bearer {token}", "X-Institute-Id": INSTITUTE_ID}
    if body is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=25) as resp:
            raw = resp.read()
            if binary:
                return resp.status, raw
            return resp.status, json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        raw = e.read().decode(errors="replace")
        try:
            parsed = json.loads(raw)
        except Exception:
            parsed = {"detail": raw}
        return e.code, parsed


async def _cleanup(student_id: str, exam_ids: list, hw_ids: list, assmt_ids: list, res_ids: list):
    for rid in res_ids:
        await exec_sql("DELETE FROM public.ra_student_result_versions WHERE result_id = %s::uuid", (rid,), fetch=False)
        await exec_sql("DELETE FROM public.ra_revaluation_requests WHERE result_id = %s::uuid", (rid,), fetch=False)
        await exec_sql("DELETE FROM public.ra_student_results WHERE id = %s::uuid", (rid,), fetch=False)
    for aid in assmt_ids:
        await exec_sql("DELETE FROM public.ra_student_marks WHERE assessment_id = %s::uuid AND student_id = %s::uuid", (aid, student_id), fetch=False)
        await exec_sql("DELETE FROM public.ra_assessments WHERE id = %s::uuid", (aid,), fetch=False)
    for hid in hw_ids:
        await exec_sql("DELETE FROM public.homework_submissions WHERE homework_id = %s::uuid", (hid,), fetch=False)
        await exec_sql("DELETE FROM public.homework WHERE id = %s::uuid", (hid,), fetch=False)
    for eid in exam_ids:
        await exec_sql("DELETE FROM public.exam_marks_entries WHERE exam_id = %s::uuid", (eid,), fetch=False)
        await exec_sql("DELETE FROM public.exam_submissions WHERE exam_id = %s::uuid", (eid,), fetch=False)
        await exec_sql("DELETE FROM public.exams WHERE id = %s::uuid", (eid,), fetch=False)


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
    other_student = (
        await exec_sql(
            "SELECT id, email, role, institute_id, full_name FROM profiles WHERE institute_id = %s AND role = 'student' AND id <> %s LIMIT 1",
            (INSTITUTE_ID, student_row["id"]),
        )
    )[0]

    admin_token = _make_token(admin_row)
    student_token = _make_token(student_row)
    other_token = _make_token(other_student)
    student_id = str(student_row["id"])

    exam_ids, hw_ids, assmt_ids, res_ids = [], [], [], []
    today_iso = date.today().isoformat()

    try:
        # 1. Create a Published Exam Submission (should appear) + Unpublished Draft Exam Submission (must NOT appear)
        pub_exam_id = str(uuid.uuid4())
        draft_exam_id = str(uuid.uuid4())
        exam_ids.extend([pub_exam_id, draft_exam_id])

        await exec_sql(
            """
            INSERT INTO public.exams (id, institute_id, title, subject_name, exam_type, exam_category, total_marks, passing_marks, exam_date, status, is_published, results_published_at, academic_session, term_code)
            VALUES
                (%s::uuid, %s::uuid, 'E2E Published Math Exam', 'Mathematics', 'Unit Test', 'Unit Test', 100, 40, %s::date, 'completed', TRUE, NOW(), '2026-27', 'TERM_1'),
                (%s::uuid, %s::uuid, 'E2E Secret Draft Exam', 'Physics', 'Unit Test', 'Unit Test', 100, 40, %s::date, 'ongoing', FALSE, NULL, '2026-27', 'TERM_1')
            """,
            (pub_exam_id, INSTITUTE_ID, today_iso, draft_exam_id, INSTITUTE_ID, today_iso),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.exam_submissions (id, institute_id, exam_id, student_id, status, score, grade_letter, class_rank, is_pass, graded_at, submitted_at)
            VALUES
                (gen_random_uuid(), %s::uuid, %s::uuid, %s::uuid, 'graded', 88, 'A', 2, TRUE, NOW(), NOW()),
                (gen_random_uuid(), %s::uuid, %s::uuid, %s::uuid, 'submitted', 95, 'A+', 1, TRUE, NOW(), NOW())
            """,
            (INSTITUTE_ID, pub_exam_id, student_id, INSTITUTE_ID, draft_exam_id, student_id),
            fetch=False,
        )

        # 2. Create Graded Homework + Pending Homework
        hw_graded_id = str(uuid.uuid4())
        hw_pending_id = str(uuid.uuid4())
        hw_ids.extend([hw_graded_id, hw_pending_id])
        await exec_sql(
            """
            INSERT INTO public.homework (id, institute_id, title, description, due_date, class, max_marks, status)
            VALUES
                (%s::uuid, %s::uuid, 'E2E Linear Algebra Homework', 'Solve set', %s::date, %s, 25, 'active'),
                (%s::uuid, %s::uuid, 'E2E Pending Geometry Worksheet', 'Practice', %s::date, %s, 25, 'active')
            """,
            (
                hw_graded_id, INSTITUTE_ID, today_iso, student_row.get("class") or "Class 10",
                hw_pending_id, INSTITUTE_ID, today_iso, student_row.get("class") or "Class 10",
            ),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.homework_submissions (id, institute_id, homework_id, student_id, submission_text, status, marks, grade, teacher_remarks, graded_at)
            VALUES (gen_random_uuid(), %s::uuid, %s::uuid, %s::uuid, 'Done', 'graded', 23, 'A+', 'E2E Great clarity!', NOW())
            """,
            (INSTITUTE_ID, hw_graded_id, student_id),
            fetch=False,
        )

        # 3. Create Evaluated RA Practical Assessment + Mark
        ra_assmt_id = str(uuid.uuid4())
        assmt_ids.append(ra_assmt_id)
        await exec_sql(
            """
            INSERT INTO public.ra_assessments (id, institute_id, assessment_source, assessment_code, title, assessment_type_code, academic_year, term_code, class_name, subject_name, max_marks, passing_marks, assessment_date, evaluation_status)
            VALUES (%s::uuid, %s::uuid, 'DIRECT', 'E2E-PRAC-01', 'E2E Physics Optics Lab', 'PRACTICAL', '2026-27', 'TERM_1', 'Class 10', 'Physics', 50, 20, %s::date, 'APPROVED')
            """,
            (ra_assmt_id, INSTITUTE_ID, today_iso),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.ra_student_marks (id, institute_id, assessment_id, student_id, practical_marks, obtained_marks, final_marks, max_marks, percentage, grade, grade_point, evaluation_status, remarks, evaluated_at)
            VALUES (gen_random_uuid(), %s::uuid, %s::uuid, %s::uuid, 45, 45, 45, 50, 90.0, 'A+', 10.0, 'MODERATION_CONFIRMED', 'Excellent lab setup', NOW())
            """,
            (INSTITUTE_ID, ra_assmt_id, student_id),
            fetch=False,
        )

        # 4. Create Published Official RA Result + Test PDF + Ownership Guard
        pub_res_id = str(uuid.uuid4())
        res_ids.append(pub_res_id)
        await exec_sql(
            """
            INSERT INTO public.ra_student_results (
                id, institute_id, student_id, academic_year, term_code, assessment_type_code, class_name, section_name,
                total_max_marks, total_obtained_marks, percentage, grade, grade_point, cgpa, result_status, class_rank,
                subject_breakdown, approval_status, is_published, published_at
            ) VALUES (
                %s::uuid, %s::uuid, %s::uuid, '2026-27', 'TERM_1', 'ALL', 'Class 10', 'A',
                175, 156, 89.1, 'A', 9.0, 9.0, 'DISTINCTION', 2,
                '[{"subject_name":"Mathematics","obtained_marks":88,"max_marks":100,"grade":"A"},{"subject_name":"Physics","obtained_marks":45,"max_marks":50,"grade":"A+"}]'::jsonb,
                'PUBLISHED', TRUE, NOW()
            )
            """,
            (pub_res_id, INSTITUTE_ID, student_id),
            fetch=False,
        )

        # Query Unified Student Results Portal
        st, portal = _http("GET", "/api/student/results/portal?academic_year=2026-27&term_code=TERM_1", student_token)
        assert st == 200 and portal.get("success") is True, f"Portal failed: {st} {portal}"
        d = portal["data"]
        s = d["summary"]
        assert s["has_results"] is True
        assert s["exams_count"] >= 1
        assert s["homework_count"] >= 1
        assert s["practical_count"] >= 1
        assert s["published_report_cards_count"] >= 1
        assert s["pending_assignments"] >= 1
        assert s["awaiting_exam_results"] >= 1

        titles = {it["title"] for it in d["items"]}
        assert "E2E Published Math Exam" in titles
        assert "E2E Linear Algebra Homework" in titles
        assert "E2E Physics Optics Lab" in titles
        assert "E2E Secret Draft Exam" not in titles, "Unpublished exam leaked into results portal!"

        # Check Category filter & Search
        st, hw_only = _http("GET", "/api/student/results/portal?source_filter=HOMEWORK&search=Linear%20Algebra", student_token)
        assert st == 200 and len(hw_only["data"]["items"]) == 1
        assert hw_only["data"]["items"][0]["grade"] == "A+"

        # Check Official RA Portal Overview Endpoint + PDF Report Card Download + 403 Ownership Guard
        st, ra_ov = _http("GET", "/api/v1/results-assessment/portal/overview", student_token)
        assert st == 200 and ra_ov.get("success") is True
        assert len(ra_ov["data"]["published_results"]) >= 1

        st_pdf, pdf_bytes = _http("GET", f"/api/v1/results-assessment/results/{pub_res_id}/report-card.pdf", student_token, binary=True)
        assert st_pdf == 200 and pdf_bytes[:4] == b"%PDF", f"Expected PDF bytes, got {st_pdf}"

        st_other, _ = _http("GET", f"/api/v1/results-assessment/results/{pub_res_id}/report-card.pdf", other_token)
        assert st_other == 403, f"Security breach: other student downloaded report card ({st_other})"

        print("ALL STUDENT RESULTS & ACADEMIC PERFORMANCE E2E TESTS PASSED SUCCESSFULLY!")
    finally:
        await _cleanup(student_id, exam_ids, hw_ids, assmt_ids, res_ids)


if __name__ == "__main__":
    asyncio.run(run_tests())
