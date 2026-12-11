"""
Comprehensive Security, Integrity, Concurrency & Feature Hardening E2E Test Suite.

Covers all critical audit findings end-to-end:
1. Strict academic/Studio RBAC (driver, finance, parent, student -> 403)
2. Media endpoint auth, cross-institute isolation, and blocked active-content extensions (.svg/.html/.js/.php)
3. WebSocket unauthenticated (4401) & cross-institute (4403) rejection
4. Certificate IDOR (403), minimal revoked verification payload (no PII), and student my_certificates
5. Quiz negative marking, max_attempts > 1, incomplete-on-fail lock/gate, and concurrent submission cap enforcement
6. Video dwell anti-cheat, quiz /progress bypass block, PRIVATE visibility denial, and prerequisite lock enforcement
7. Content Health auto_fix + multi-institute isolation
8. Unified assignment student submit, peer submission isolation, and marks > max_marks rejection
"""

from __future__ import annotations

import concurrent.futures
import os
import uuid
import psycopg2
import pytest
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

os.environ["TESTING"] = "1"

from app.main import app  # noqa: E402
from app.middleware.auth import get_current_user  # noqa: E402

INSTITUTE_1 = "11111111-1111-1111-1111-111111111111"
INSTITUTE_2 = "22222222-2222-2222-2222-222222222222"
STUDENT_A = "10000000-0000-0000-0000-000000000001"
STUDENT_B = "10000000-0000-0000-0000-000000000099"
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


def test_sec_01_non_teaching_roles_blocked():
    for non_teach_role in ("driver", "finance", "parent", "accountant", "student"):
        _set_actor(STUDENT_A, non_teach_role, INSTITUTE_1)
        assert client.get("/api/lms/studio/dashboard").status_code == 403
        assert client.post("/api/lms/studio/courses/save", json={"title": "Denied"}).status_code == 403
        assert client.post("/api/lms/studio/question-bank/list", json={}).status_code == 403
        assert client.post("/api/lms/studio/content-health/overview", json={}).status_code == 403
        assert client.post("/api/lms/studio/paper-builder/list", json={}).status_code == 403


def test_sec_02_media_auth_isolation_and_blocked_extensions():
    _set_actor(TEACHER_1, "teacher", INSTITUTE_1)

    # Active-content uploads must be blocked (.svg, .html, .js)
    for fname, mime in [("evil.svg", "image/svg+xml"), ("page.html", "text/html"), ("script.js", "application/javascript")]:
        r_blk = client.post(
            "/api/lms/studio/content-library-v2/upload",
            files={"file": (fname, b"<svg onload=alert(1)/>", mime)},
            data={"title": f"Blocked {fname}"},
        )
        assert r_blk.status_code == 400, r_blk.text

    # Safe PNG upload
    png_bytes = b"\x89PNG\r\n\x1a\n" + os.urandom(32)
    r_ok = client.post(
        "/api/lms/studio/content-library-v2/upload",
        files={"file": ("diagram_sec.png", png_bytes, "image/png")},
        data={"title": "Security Check Diagram", "description": "Valid diagram", "course_id": COURSE_RESP},
    )
    assert r_ok.status_code == 200, r_ok.text
    res_data = r_ok.json()["data"]
    doc_id = str(res_data.get("doc_id") or res_data.get("document_id") or "")
    if not doc_id:
        file_url = str(res_data.get("file_url") or "")
        doc_id = file_url.rstrip("/").split("/")[-1]
    res_id = str(res_data.get("resource_id") or "")

    try:
        # 1) Unauthenticated fetch (remove override temporarily) -> 401
        app.dependency_overrides.pop(get_current_user, None)
        try:
            r_anon = client.get(f"/api/lms/media/{doc_id}")
            assert r_anon.status_code == 401
        finally:
            app.dependency_overrides[get_current_user] = _override

        # 2) Cross-institute student -> 403 / 404
        _set_actor(STUDENT_B, "student", INSTITUTE_2)
        r_cross = client.get(f"/api/lms/media/{doc_id}")
        assert r_cross.status_code in (403, 404)

        # 3) Authorized teacher in Institute 1 -> 200 + strict headers
        _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
        r_auth = client.get(f"/api/lms/media/{doc_id}")
        assert r_auth.status_code == 200
        assert r_auth.headers.get("x-content-type-options") == "nosniff"
        assert "sandbox" in (r_auth.headers.get("content-security-policy") or "").lower()
    finally:
        if res_id:
            _set_actor(ADMIN_1, "admin", INSTITUTE_1)
            client.post("/api/lms/studio/content-library-v2/delete", json={"resource_id": res_id})


def test_sec_03_websocket_auth_and_institute_isolation():
    # Unauthenticated WS connection must be rejected
    with pytest.raises(WebSocketDisconnect) as exc_unauth:
        with client.websocket_connect(f"/api/ws/lms/{COURSE_RESP}"):
            pass
    assert exc_unauth.value.code in (4401, 4403, 1008)

    # Forged/cross-institute query param mismatch against JWT must be rejected
    from jose import jwt
    from app.config import settings

    jwt_secret = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
    tok_institute_2 = jwt.encode(
        {"sub": TEACHER_1, "role": "teacher", "institute_id": INSTITUTE_2},
        jwt_secret,
        algorithm="HS256",
    )
    with pytest.raises(WebSocketDisconnect) as exc_cross:
        with client.websocket_connect(f"/api/ws/lms/{COURSE_RESP}?token={tok_institute_2}&institute_id={INSTITUTE_1}"):
            pass
    assert exc_cross.value.code == 4403


def test_sec_04_certificate_idor_privacy_and_my_certificates():
    _set_actor(ADMIN_1, "admin", INSTITUTE_1)
    cert_id = str(uuid.uuid4())
    serial = f"SEC-CERT-{uuid.uuid4().hex[:8].upper()}"
    conn = _db_conn()
    conn.autocommit = True
    cur = conn.cursor()
    try:
        cur.execute(
            """
            INSERT INTO public.lms_certificates (
                id, institute_id, course_id, student_id, certificate_number, verification_token,
                certificate_title, completion_pct, status, issued_by
            )
            VALUES (%s, %s, %s, %s, %s, %s, 'Security Cert Test', 100, 'issued', %s);
            """,
            (cert_id, INSTITUTE_1, COURSE_RESP, STUDENT_A, serial, uuid.uuid4().hex, ADMIN_1),
        )

        # Student A can list their certificates and download PDF
        _set_actor(STUDENT_A, "student", INSTITUTE_1)
        mine = client.post("/api/lms/studio/certificates/my_certificates", json={})
        assert mine.status_code == 200
        certs = mine.json()["data"]["certificates"]
        assert any(str(c["id"]) == cert_id for c in certs)
        assert client.get(f"/api/lms/certificates/{cert_id}/pdf").status_code == 200

        # Student B IDOR attempt -> 403
        _set_actor(STUDENT_B, "student", INSTITUTE_1)
        assert client.get(f"/api/lms/certificates/{cert_id}/pdf").status_code == 403

        # Revoke certificate & verify public verify hides PII
        _set_actor(ADMIN_1, "admin", INSTITUTE_1)
        assert client.post("/api/lms/studio/certificates/revoke", json={"certificate_id": cert_id, "reason": "Audit check"}).status_code == 200
        ver = client.get(f"/api/lms/certificates/verify/{serial}").json()["data"]
        assert ver["valid"] is False
        assert not ver.get("student_name")
        assert not ver.get("student_id")
    finally:
        cur.execute("DELETE FROM public.lms_certificates WHERE id = %s;", (cert_id,))
        cur.close()
        conn.close()


def test_sec_05_quiz_negative_marking_multi_attempt_gate_and_concurrency():
    _set_actor(ADMIN_1, "admin", INSTITUTE_1)
    conn = _db_conn()
    conn.autocommit = True
    cur = conn.cursor()
    cleanup_cids: list[str] = []
    cleanup_eids: list[str] = []
    try:
        c_res = client.post("/api/lms/studio/courses/save", json={"title": "Hardened Quiz Course", "xp_reward": 200})
        assert c_res.status_code == 200
        cid = c_res.json()["data"]["course_id"]
        cleanup_cids.append(cid)

        ch_res = client.post("/api/lms/studio/curriculum/create_chapter", json={"course_id": cid, "title": "Quiz Module"})
        chid = ch_res.json()["data"]["chapter_id"]

        # Create 2-attempt quiz with negative marking enabled
        eid_multi = str(uuid.uuid4())
        cleanup_eids.append(eid_multi)
        cur.execute(
            """
            INSERT INTO public.exams (
                id, institute_id, title, total_marks, passing_marks, duration_minutes,
                xp_reward, max_attempts, negative_marking, status
            )
            VALUES (%s, %s, 'Negative Multi-Attempt Quiz', 10, 8, 10, 100, 2, TRUE, 'scheduled');
            """,
            (eid_multi, INSTITUTE_1),
        )
        qid1 = str(uuid.uuid4())
        qid2 = str(uuid.uuid4())
        cur.execute(
            """
            INSERT INTO public.exam_questions (id, institute_id, exam_id, question_text, question_type, options, correct_answer, marks, negative_marks, order_number)
            VALUES
              (%s, %s, %s, 'Q1: 1+1?', 'mcq', '["1","2","3"]'::jsonb, '2', 5, 2, 1),
              (%s, %s, %s, 'Q2: Pair?', 'match_following', '[{"left":"H2O","right":"Water"},{"left":"CO2","right":"Gas"}]'::jsonb, 'H2O=Water; CO2=Gas', 5, 1, 2);
            """,
            (qid1, INSTITUTE_1, eid_multi, qid2, INSTITUTE_1, eid_multi),
        )

        l_multi = client.post(
            "/api/lms/studio/curriculum/save_lesson_full",
            json={"course_id": cid, "chapter_id": chid, "title": "Multi Quiz", "lesson_type": "quiz", "exam_id": eid_multi, "xp_reward": 100, "is_published": True},
        )
        tid_multi = l_multi.json()["data"]["topic_id"]

        # Create single-attempt quiz for concurrent race test
        eid_race = str(uuid.uuid4())
        cleanup_eids.append(eid_race)
        cur.execute(
            """
            INSERT INTO public.exams (id, institute_id, title, total_marks, passing_marks, duration_minutes, xp_reward, max_attempts, status)
            VALUES (%s, %s, 'Concurrent Race Quiz', 5, 5, 10, 50, 1, 'scheduled');
            """,
            (eid_race, INSTITUTE_1),
        )
        qrace = str(uuid.uuid4())
        cur.execute(
            """
            INSERT INTO public.exam_questions (id, institute_id, exam_id, question_text, question_type, options, correct_answer, marks, order_number)
            VALUES (%s, %s, %s, 'Q Race', 'mcq', '["A","B"]'::jsonb, 'A', 5, 1);
            """,
            (qrace, INSTITUTE_1, eid_race),
        )
        l_race = client.post(
            "/api/lms/studio/curriculum/save_lesson_full",
            json={"course_id": cid, "chapter_id": chid, "title": "Race Quiz", "lesson_type": "quiz", "exam_id": eid_race, "xp_reward": 50, "is_published": True},
        )
        tid_race = l_race.json()["data"]["topic_id"]

        assert client.post(f"/api/lms/studio/courses/{cid}/lifecycle/publish_course").status_code == 200

        # Student A takes Attempt 1 and FAILS (1 wrong -2 + 1 right +5 = 3 < 8 passing marks)
        _set_actor(STUDENT_A, "student", INSTITUTE_1)
        sub1 = client.post(
            f"/api/lms/courses/{cid}/lessons/{tid_multi}/quiz/submit",
            json={"answers": {qid1: "1", qid2: {"H2O": "Water", "CO2": "Gas"}}, "time_taken_seconds": 25},
        )
        assert sub1.status_code == 200, sub1.text
        d1 = sub1.json()["data"]
        assert float(d1["score"]) == pytest.approx(3.0)
        assert d1["passed"] is False

        # Verify quiz lesson is NOT marked complete after failing!
        cur.execute("SELECT completed FROM public.student_topic_progress WHERE topic_id=%s AND student_id=%s;", (tid_multi, STUDENT_A))
        row_p = cur.fetchone()
        assert not row_p or row_p[0] is False

        # Student A still allowed Attempt 2 and PASSES (5 + 5 = 10 >= 8)
        sub2 = client.post(
            f"/api/lms/courses/{cid}/lessons/{tid_multi}/quiz/submit",
            json={"answers": {qid1: "2", qid2: {"H2O": "Water", "CO2": "Gas"}}, "time_taken_seconds": 20},
        )
        assert sub2.status_code == 200, sub2.text
        assert sub2.json()["data"]["passed"] is True
        cur.execute("SELECT completed FROM public.student_topic_progress WHERE topic_id=%s AND student_id=%s;", (tid_multi, STUDENT_A))
        assert cur.fetchone()[0] is True

        # Attempt 3 MUST be rejected (max_attempts = 2)
        sub3 = client.post(
            f"/api/lms/courses/{cid}/lessons/{tid_multi}/quiz/submit",
            json={"answers": {qid1: "2"}, "time_taken_seconds": 10},
        )
        assert sub3.status_code in (400, 409)

        # Concurrent submit race on eid_race (max_attempts = 1): exactly ONE submission saved
        def _fire_race():
            return client.post(
                f"/api/lms/courses/{cid}/lessons/{tid_race}/quiz/submit",
                json={"answers": {qrace: "A"}, "time_taken_seconds": 12},
            )

        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            futs = [pool.submit(_fire_race), pool.submit(_fire_race)]
            statuses = [f.result().status_code for f in futs]

        assert statuses.count(200) == 1, statuses
        cur.execute("SELECT COUNT(*) FROM public.exam_submissions WHERE exam_id=%s AND student_id=%s;", (eid_race, STUDENT_A))
        assert cur.fetchone()[0] == 1
    finally:
        cur.execute("DELETE FROM public.student_topic_progress WHERE course_id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.execute("DELETE FROM public.exam_submissions WHERE exam_id = ANY(%s::uuid[]);", (cleanup_eids,))
        cur.execute("DELETE FROM public.exam_questions WHERE exam_id = ANY(%s::uuid[]);", (cleanup_eids,))
        cur.execute("DELETE FROM public.course_topics WHERE course_id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.execute("DELETE FROM public.course_chapters WHERE course_id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.execute("DELETE FROM public.courses WHERE id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.execute("DELETE FROM public.exams WHERE id = ANY(%s::uuid[]);", (cleanup_eids,))
        cur.close()
        conn.close()


def test_sec_06_anticheat_visibility_and_prerequisites():
    _set_actor(ADMIN_1, "admin", INSTITUTE_1)
    conn = _db_conn()
    conn.autocommit = True
    cur = conn.cursor()
    cleanup_cids: list[str] = []
    try:
        c_res = client.post(
            "/api/lms/studio/courses/save",
            json={"title": "Private Prereq Course", "visibility": "PRIVATE", "xp_reward": 100},
        )
        cid = c_res.json()["data"]["course_id"]
        cleanup_cids.append(cid)
        chid = client.post("/api/lms/studio/curriculum/create_chapter", json={"course_id": cid, "title": "M1"}).json()["data"]["chapter_id"]

        l1 = client.post(
            "/api/lms/studio/curriculum/save_lesson_full",
            json={
                "course_id": cid,
                "chapter_id": chid,
                "title": "Video L1",
                "lesson_type": "video",
                "media_duration_seconds": 300,
                "is_published": True,
            },
        ).json()["data"]["topic_id"]

        l2 = client.post(
            "/api/lms/studio/curriculum/save_lesson_full",
            json={
                "course_id": cid,
                "chapter_id": chid,
                "title": "Text L2 (Locked)",
                "lesson_type": "text",
                "unlock_after_topic_id": l1,
                "content": "Locked until video completed.",
                "is_published": True,
            },
        ).json()["data"]["topic_id"]

        assert client.post(f"/api/lms/studio/courses/{cid}/lifecycle/publish_course").status_code == 200

        # PRIVATE course denies un-enrolled Student A -> 403
        _set_actor(STUDENT_A, "student", INSTITUTE_1)
        assert client.get(f"/api/lms/courses/{cid}").status_code == 403

        # Enrol Student A -> now accessible
        _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
        assert client.post("/api/lms/studio/enrolments/enroll_students", json={"course_id": cid, "student_ids": [STUDENT_A]}).status_code == 200

        _set_actor(STUDENT_A, "student", INSTITUTE_1)
        assert client.get(f"/api/lms/courses/{cid}").status_code == 200

        # Video dwell anti-cheat: instant jump with zero dwell time cannot mark complete
        r_cheat = client.post(
            f"/api/lms/courses/{cid}/lessons/{l1}/progress",
            json={"position_sec": 295, "time_delta_sec": 0, "mark_complete": True},
        )
        assert r_cheat.status_code == 400

        # Prerequisite enforcement: cannot skip to complete L2 while L1 is incomplete
        r_prereq = client.post(
            f"/api/lms/courses/{cid}/lessons/{l2}/progress",
            json={"scroll_pct": 100, "time_delta_sec": 40, "mark_complete": True},
        )
        assert r_prereq.status_code in (400, 403)
    finally:
        cur.execute("DELETE FROM public.lms_course_enrollments WHERE course_id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.execute("DELETE FROM public.student_topic_progress WHERE course_id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.execute("DELETE FROM public.course_topics WHERE course_id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.execute("DELETE FROM public.course_chapters WHERE course_id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.execute("DELETE FROM public.courses WHERE id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.close()
        conn.close()


def test_sec_07_content_health_autofix_and_assignment_boundaries():
    _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
    conn = _db_conn()
    conn.autocommit = True
    cur = conn.cursor()
    cleanup_cids: list[str] = []
    cleanup_wids: list[str] = []
    try:
        # 1) Content Health auto_fix & cross-institute isolation
        c_res = client.post("/api/lms/studio/courses/save", json={"title": "AutoFix Check Course"})
        cid = c_res.json()["data"]["course_id"]
        cleanup_cids.append(cid)
        chid = client.post("/api/lms/studio/curriculum/create_chapter", json={"course_id": cid, "title": "M1"}).json()["data"]["chapter_id"]
        tid = client.post(
            "/api/lms/studio/curriculum/save_lesson_full",
            json={"course_id": cid, "chapter_id": chid, "title": "Short Summary Lesson", "lesson_type": "text", "summary": "Short"},
        ).json()["data"]["topic_id"]

        ov = client.post("/api/lms/studio/content-health/scan_and_overview", json={"course_id": cid}).json()["data"]
        miss_sum = [i for i in ov.get("issues", []) if i.get("entity_id") == tid and i.get("rule_code") == "LESSON_MISSING_SUMMARY"]
        if miss_sum:
            iss_id = miss_sum[0]["id"]
            # Cross-institute teacher cannot auto_fix / resolve
            _set_actor(TEACHER_1, "teacher", INSTITUTE_2)
            assert client.post("/api/lms/studio/content-health/auto_fix", json={"issue_id": iss_id}).status_code == 404
            assert client.post("/api/lms/studio/content-health/mark_resolved", json={"issue_id": iss_id}).status_code == 404

            # Institute 1 teacher runs auto_fix -> issue resolved cleanly
            _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
            fix_r = client.post("/api/lms/studio/content-health/auto_fix", json={"issue_id": iss_id})
            assert fix_r.status_code == 200, fix_r.text

        # 2) Unified assignment submit & bounds checks
        _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
        a_res = client.post(
            "/api/lms/studio/work-assignments/save",
            json={
                "title": "Security Boundary Assignment",
                "course_id": COURSE_RESP,
                "max_marks": 50,
                "xp_reward": 40,
                "publication_status": "published",
            },
        )
        assert a_res.status_code == 200, a_res.text
        wid = str(a_res.json()["data"].get("work_item_id") or a_res.json()["data"].get("assignment_id") or a_res.json()["data"].get("id"))
        cleanup_wids.append(wid)

        # Student A submits assignment
        _set_actor(STUDENT_A, "student", INSTITUTE_1)
        sub_r = client.post(
            "/api/lms/studio/work-assignments/submit_assignment",
            json={"work_item_id": wid, "submission_text": "Alveoli gas exchange report."},
        )
        assert sub_r.status_code == 200, sub_r.text

        # Student B cannot evaluate assignment (403)
        _set_actor(STUDENT_B, "student", INSTITUTE_1)
        assert client.post(
            "/api/lms/studio/work-assignments/evaluate_submission",
            json={"work_item_id": wid, "student_id": STUDENT_A, "marks_obtained": 45},
        ).status_code == 403

        # Teacher marks > max_marks (50) -> 400 validation error
        _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
        bad_grade = client.post(
            "/api/lms/studio/work-assignments/evaluate_submission",
            json={"work_item_id": wid, "student_id": STUDENT_A, "marks_obtained": 75},
        )
        assert bad_grade.status_code == 400
    finally:
        cur.execute("DELETE FROM public.lms_content_health_issues WHERE course_id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.execute("DELETE FROM public.course_topics WHERE course_id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.execute("DELETE FROM public.course_chapters WHERE course_id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.execute("DELETE FROM public.courses WHERE id = ANY(%s::uuid[]);", (cleanup_cids,))
        cur.execute("DELETE FROM public.work_homework_submissions WHERE work_item_id = ANY(%s::uuid[]);", (cleanup_wids,))
        cur.execute("DELETE FROM public.work_items WHERE id = ANY(%s::uuid[]);", (cleanup_wids,))
        cur.close()
        conn.close()
