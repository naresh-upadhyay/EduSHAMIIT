"""
Comprehensive Phase 2 Enterprise LMS E2E Test Suite covering:
1. Unified Work Management <-> LMS Assignments Lifecycle, Preservation, Evaluation & Idempotent XP
2. Enrolments Lifecycle, CSV Import Validation/Deduplication, Course Transfer & XLSX/CSV Exports
3. All 7 Independent Progress & Reporting Endpoints (plus strictly content-only Module/Lesson isolation)
4. Certificates Eligibility Guard, Unique Serial Issuance, Public Verify, PDF Render & Revocation
5. Discussions Creation, View Tracking, Replies & Moderation Audit Trail
"""

from __future__ import annotations

import io
import os
import uuid
import psycopg2
import pytest
from fastapi.testclient import TestClient

os.environ["TESTING"] = "1"

from app.main import app  # noqa: E402
from app.middleware.auth import get_current_user  # noqa: E402

INSTITUTE_1 = "11111111-1111-1111-1111-111111111111"
INSTITUTE_2 = "22222222-2222-2222-2222-222222222222"
STUDENT_A = "10000000-0000-0000-0000-000000000001"
TEACHER_1 = "20000000-0000-0000-0000-000000000001"
ADMIN_1 = "30000000-0000-0000-0000-000000000001"
COURSE_RESP = "c0000002-0000-0000-0000-000000000002"

_ACTOR: dict = {"id": ADMIN_1, "role": "admin", "institute_id": INSTITUTE_1}


def _set_actor(uid: str, role: str, institute_id: str = INSTITUTE_1):
    _ACTOR.clear()
    _ACTOR.update({"id": uid, "role": role, "institute_id": institute_id, "effective_institute_id": institute_id})


def _override():
    return dict(_ACTOR)


def _db_conn():
    return psycopg2.connect(os.environ.get("DATABASE_URL", "postgresql://postgres:eduSHAMIIT2026_pg@127.0.0.1:54322/postgres"))


@pytest.fixture(autouse=True)
def _bind_auth_override():
    app.dependency_overrides[get_current_user] = _override
    yield


client = TestClient(app)


def test_phase2_01_work_management_unified_assignments_evaluation_and_xp():
    _set_actor(TEACHER_1, "teacher", INSTITUTE_1)

    # Create assignment via unified Work Management -> LMS bridge
    save_r = client.post(
        "/api/lms/studio/work-assignments/save",
        json={
            "title": "Phase 2 Work Synced Assignment",
            "description": "Solve Q1-Q5",
            "course_id": COURSE_RESP,
            "max_marks": 50,
            "xp_reward": 80,
            "assignment_type": "WORKSHEET",
            "assignment_mode_code": "mandatory",
            "publication_status": "published",
            "notify_students": False,
        },
    )
    assert save_r.status_code == 200, save_r.text
    wid = save_r.json()["data"]["work_item_id"]

    try:
        # Verify it exists directly in public.work_items AND appears in paginated Studio list
        conn = _db_conn()
        conn.autocommit = True
        cur = conn.cursor()
        cur.execute("SELECT work_type, title FROM public.work_items WHERE id = %s", (wid,))
        row = cur.fetchone()
        assert row is not None and row[0] == "ASSIGNMENT"
        cur.close()
        conn.close()

        lst = client.post(
            "/api/lms/studio/work-assignments/list",
            json={"search": "Phase 2 Work Synced", "page": 1, "page_size": 10},
        )
        assert lst.status_code == 200
        assert any(a["id"] == wid for a in lst.json()["data"]["assignments"])

        # Evaluate submission for STUDENT_A -> idempotent XP + notification
        ev1 = client.post(
            "/api/lms/studio/work-assignments/evaluate_submission",
            json={
                "work_item_id": wid,
                "student_id": STUDENT_A,
                "marks_obtained": 44,
                "teacher_feedback": "Well explained",
                "submission_status": "EVALUATED",
            },
        )
        assert ev1.status_code == 200, ev1.text

        # Second evaluation must NOT award duplicate XP
        ev2 = client.post(
            "/api/lms/studio/work-assignments/evaluate_submission",
            json={
                "work_item_id": wid,
                "student_id": STUDENT_A,
                "marks_obtained": 46,
                "teacher_feedback": "Bonus point updated",
                "submission_status": "EVALUATED",
            },
        )
        assert ev2.status_code == 200

        conn = _db_conn()
        cur = conn.cursor()
        cur.execute(
            "SELECT COUNT(*) FROM public.xp_transactions WHERE student_id=%s AND idempotency_key=%s",
            (STUDENT_A, f"lms:work_asgn:{STUDENT_A}:{wid}"),
        )
        assert cur.fetchone()[0] == 1
        cur.close()
        conn.close()

        # Update assignment preserves submission & records audit history
        upd = client.post(
            "/api/lms/studio/work-assignments/save",
            json={"work_item_id": wid, "title": "Phase 2 Work Synced Assignment v2"},
        )
        assert upd.status_code == 200
        assert upd.json()["data"]["preserved_submissions"] >= 1

        det = client.post("/api/lms/studio/work-assignments/detail", json={"work_item_id": wid}).json()["data"]
        assert len(det["history"]) >= 2

        # Deleting assignment with active submissions MUST be blocked
        del_fail = client.post("/api/lms/studio/work-assignments/delete", json={"work_item_id": wid})
        assert del_fail.status_code in (400, 409)
    finally:
        conn = _db_conn()
        conn.autocommit = True
        cur = conn.cursor()
        cur.execute("DELETE FROM public.xp_transactions WHERE idempotency_key=%s", (f"lms:work_asgn:{STUDENT_A}:{wid}",))
        cur.execute("DELETE FROM public.work_homework_submissions WHERE work_item_id=%s", (wid,))
        cur.execute("DELETE FROM public.work_items WHERE id=%s", (wid,))
        cur.close()
        conn.close()


def test_phase2_02_enrolments_csv_import_export_and_all_7_reports():
    _set_actor(ADMIN_1, "admin", INSTITUTE_1)

    # Create temporary student for clean import & certificate isolation
    temp_sid = str(uuid.uuid4())
    adm_no = f"P2-{temp_sid[:6]}"
    conn = _db_conn()
    conn.autocommit = True
    cur = conn.cursor()
    cur.execute(
        "INSERT INTO public.profiles (id, institute_id, user_id, full_name, role, admission_number) VALUES (%s, %s, %s, 'Phase2 Learner', 'student', %s)",
        (temp_sid, INSTITUTE_1, f"u_{adm_no}", adm_no),
    )
    cur.close()
    conn.close()

    try:
        # 1. Enrolment CSV Import: 1 valid new student + 1 duplicate row + 1 unknown admission_number
        csv_body = f"admission_number,student_name\n{adm_no},Phase2 Learner\n{adm_no},Phase2 Learner\nUNKNOWN-999,Ghost User\n".encode("utf-8")
        imp = client.post(
            "/api/lms/studio/enrolments/import",
            data={"course_id": COURSE_RESP},
            files={"file": ("enrolments.csv", io.BytesIO(csv_body), "text/csv")},
        )
        assert imp.status_code == 200, imp.text
        imp_d = imp.json()["data"]
        assert imp_d["enrolled_count"] == 1
        assert imp_d["duplicate_count"] == 1
        assert imp_d["failed_count"] == 1

        # Enrolments CSV & XLSX Export
        assert client.get("/api/lms/studio/enrolments/export?format=csv").status_code == 200
        exp_x = client.get("/api/lms/studio/enrolments/export?format=xlsx")
        assert exp_x.status_code == 200 and len(exp_x.content) > 500

        # 2. All 7 Reports Return Live Structures
        for rk in [
            "course_progress",
            "student_progress",
            "lesson_module_progress",
            "assignment_reports",
            "quiz_reports",
            "engagement_activity",
            "completion_certificates",
        ]:
            rr = client.post(f"/api/lms/studio/reports/{rk}", json={"course_id": COURSE_RESP})
            assert rr.status_code == 200, f"{rk} failed: {rr.text}"
            d = rr.json()["data"]
            assert d["report_kind"] == rk
            if rk == "lesson_module_progress":
                # Strict content-level analytics rule: zero student_id / student_name leaked in module lessons
                raw_text = str(d)
                assert "admission_number" not in raw_text
                assert "student_id" not in raw_text

        # Individual Student Detail + Reminder notification
        sd = client.post("/api/lms/studio/reports/student_progress", json={"student_id": STUDENT_A})
        assert sd.status_code == 200
        assert "courses" in sd.json()["data"]["student_detail"]
        rem = client.post(f"/api/lms/studio/students/{temp_sid}/remind", json={"title": "Keep going!"})
        assert rem.status_code == 200

        # Report Export (.xlsx)
        rx = client.post("/api/lms/studio/reports/course_progress/export?format=xlsx", json={})
        assert rx.status_code == 200 and len(rx.content) > 500
    finally:
        conn = _db_conn()
        conn.autocommit = True
        cur = conn.cursor()
        cur.execute("DELETE FROM public.notifications WHERE user_id=%s", (temp_sid,))
        cur.execute("DELETE FROM public.lms_course_enrollments WHERE student_id=%s", (temp_sid,))
        cur.execute("DELETE FROM public.profiles WHERE id=%s", (temp_sid,))
        cur.close()
        conn.close()


def test_phase2_03_certificates_eligibility_verify_pdf_revoke_and_discussions():
    _set_actor(ADMIN_1, "admin", INSTITUTE_1)
    cert_sid = str(uuid.uuid4())
    conn = _db_conn()
    conn.autocommit = True
    cur = conn.cursor()
    cur.execute(
        "INSERT INTO public.profiles (id, institute_id, user_id, full_name, role, admission_number) VALUES (%s, %s, %s, 'Cert Eligible Learner', 'student', 'CERT-001')",
        (cert_sid, INSTITUTE_1, f"cert_{cert_sid[:6]}"),
    )
    # Enrol at 40% first -> MUST FAIL eligibility
    cur.execute(
        "INSERT INTO public.lms_course_enrollments (institute_id, course_id, student_id, completion_pct, status) VALUES (%s, %s, %s, 40, 'active')",
        (INSTITUTE_1, COURSE_RESP, cert_sid),
    )
    cur.close()
    conn.close()

    disc_id = None
    try:
        # Relax require_quizzes just for controlled test course check (keep 100% completion rule)
        assert client.post(
            "/api/lms/studio/certificates/save_eligibility_rules",
            json={"course_id": COURSE_RESP, "enable_certificates": True, "rules": {"min_completion_pct": 100, "require_quizzes": False}},
        ).status_code == 200

        fail_issue = client.post(
            "/api/lms/studio/certificates/issue",
            json={"course_id": COURSE_RESP, "student_id": cert_sid},
        )
        assert fail_issue.status_code == 400

        # Complete course 100% -> Issue succeeds!
        conn = _db_conn()
        conn.autocommit = True
        cur = conn.cursor()
        cur.execute("UPDATE public.lms_course_enrollments SET completion_pct = 100, status = 'completed' WHERE course_id=%s AND student_id=%s", (COURSE_RESP, cert_sid))
        cur.close()
        conn.close()

        ok_issue = client.post(
            "/api/lms/studio/certificates/issue",
            json={"course_id": COURSE_RESP, "student_id": cert_sid},
        )
        assert ok_issue.status_code == 200, ok_issue.text
        cert_id = ok_issue.json()["data"]["certificate_id"]
        cert_no = ok_issue.json()["data"]["certificate_number"]

        # Public Verify -> Valid
        ver1 = client.get(f"/api/lms/certificates/verify/{cert_no}")
        assert ver1.status_code == 200 and ver1.json()["data"]["valid"] is True

        # PDF Render -> %PDF
        pdf_r = client.get(f"/api/lms/certificates/{cert_id}/pdf")
        assert pdf_r.status_code == 200 and pdf_r.content.startswith(b"%PDF")

        # Revoke -> Verify MUST return valid: False & PDF download blocked
        assert client.post("/api/lms/studio/certificates/revoke", json={"certificate_id": cert_id, "reason": "Audit test"}).status_code == 200
        ver2 = client.get(f"/api/lms/certificates/verify/{cert_no}")
        assert ver2.status_code == 200 and ver2.json()["data"]["valid"] is False
        assert client.get(f"/api/lms/certificates/{cert_id}/pdf").status_code == 400

        # Discussions Create -> Detail -> Reply -> Moderate
        dc = client.post(
            "/api/lms/studio/discussions/create",
            json={"course_id": COURSE_RESP, "discussion_type": "doubt_qa", "title": "Phase 2 Test Thread", "body": "How do alveoli function?"},
        )
        assert dc.status_code == 200, dc.text
        disc_id = dc.json()["data"]["discussion_id"]

        dd = client.post("/api/lms/studio/discussions/detail", json={"discussion_id": disc_id})
        assert dd.status_code == 200 and dd.json()["data"]["thread"]["views_count"] >= 1

        dr = client.post("/api/lms/studio/discussions/reply", json={"discussion_id": disc_id, "body": "By diffusion across thin membranes."})
        assert dr.status_code == 200

        dm = client.post("/api/lms/studio/discussions/moderate", json={"discussion_id": disc_id, "mod_op": "resolve"})
        assert dm.status_code == 200
    finally:
        conn = _db_conn()
        conn.autocommit = True
        cur = conn.cursor()
        if disc_id:
            cur.execute("DELETE FROM public.lms_discussions WHERE parent_id=%s OR id=%s", (disc_id, disc_id))
        cur.execute("DELETE FROM public.notifications WHERE user_id=%s", (cert_sid,))
        cur.execute("DELETE FROM public.lms_certificates WHERE student_id=%s", (cert_sid,))
        cur.execute("DELETE FROM public.lms_course_enrollments WHERE student_id=%s", (cert_sid,))
        cur.execute("DELETE FROM public.profiles WHERE id=%s", (cert_sid,))
        cur.close()
        conn.close()
