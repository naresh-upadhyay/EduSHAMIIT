"""
Comprehensive Enterprise LMS End-to-End & Edge-Case Test Suite.
Tests PostgreSQL stored procedures, FastAPI routes, RBAC, multi-tenant &
cross-class isolation, anti-cheating completion guards, XP idempotency,
exam quiz integration, notes privacy, Q&A notifications, teacher studio,
and local media asset generators.
"""

from __future__ import annotations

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
STUDENT_A = "10000000-0000-0000-0000-000000000001"  # Enrolled in Class 9 - 9-D
STUDENT_B = "10000000-0000-0000-0000-000000000002"
TEACHER_1 = "20000000-0000-0000-0000-000000000001"
COURSE_RESP = "c0000002-0000-0000-0000-000000000002"
TOPIC_VIDEO = "f1000001-0000-0000-0000-000000000003"
TOPIC_TEXT = "f1000001-0000-0000-0000-000000000002"
TOPIC_QUIZ = "f1000001-0000-0000-0000-000000000006"

_ACTOR: dict = {"id": STUDENT_A, "role": "student", "institute_id": INSTITUTE_1}


def _set_actor(uid: str, role: str, institute_id: str = INSTITUTE_1):
    _ACTOR.clear()
    _ACTOR.update({"id": uid, "role": role, "institute_id": institute_id, "effective_institute_id": institute_id})


def _override_user():
    return dict(_ACTOR)


@pytest.fixture(autouse=True)
def _bind_auth_override():
    app.dependency_overrides[get_current_user] = _override_user
    yield


client = TestClient(app)


def _db_conn():
    return psycopg2.connect(os.environ.get("DATABASE_URL", "postgresql://postgres:eduSHAMIIT2026_pg@127.0.0.1:54322/postgres"))


def test_lms_01_context_filters_and_discovery_modes():
    _set_actor(STUDENT_A, "student")
    ctx_r = client.get("/api/lms/context")
    assert ctx_r.status_code == 200, ctx_r.text
    ctx = ctx_r.json()["data"]
    assert "xp" in ctx and "learning_progress" in ctx
    assert ctx["class_name"] == "Class 9"

    flt_r = client.get("/api/lms/filters")
    assert flt_r.status_code == 200
    flt = flt_r.json()["data"]
    assert len(flt["categories"]) >= 5
    assert [l["code"] for l in flt["levels"]] == ["basic", "medium", "hard", "advance"]
    assert len(flt["subjects"]) >= 5

    # General discovery
    gen_r = client.get("/api/lms/discover?mode=general&sort=highest_xp")
    assert gen_r.status_code == 200
    gen = gen_r.json()["data"]
    assert gen["total_count"] >= 9
    assert len(gen["featured_courses"]) >= 1

    # Subject discovery with difficulty filter
    sci_sub = next((s for s in flt["subjects"] if s["name"] == "Science"), None)
    assert sci_sub is not None
    sub_r = client.get(f"/api/lms/discover?mode=subject&subject_id={sci_sub['id']}&difficulty=basic")
    assert sub_r.status_code == 200
    assert sub_r.json()["data"]["subject_banner"]["name"] == "Science"
    assert any(c["title"] == "Human Respiratory System" for c in sub_r.json()["data"]["items"])

    # Content sub-tabs (Lessons, Practice, Materials) must retain non-zero tab_counts across switches
    for tab, expected_key in [("lessons", "lessons"), ("practice", "practice"), ("learning_materials", "learning_materials")]:
        tab_r = client.get(f"/api/lms/discover?mode=general&content_tab={tab}")
        assert tab_r.status_code == 200, tab_r.text
        tab_data = tab_r.json()["data"]
        tc = tab_data["tab_counts"]
        assert tc["all"] >= 1, f"{tab} returned zero 'all' count: {tc}"
        assert tc["lessons"] >= 1, f"{tab} returned zero 'lessons' count: {tc}"
        assert tc["practice"] >= 1, f"{tab} returned zero 'practice' count: {tc}"
        assert tc["learning_materials"] >= 1, f"{tab} returned zero 'learning_materials' count: {tc}"
        assert len(tab_data["items"]) >= 1, f"{tab} expected items for {expected_key}"

    # Daily goal update must persist exact selected target (not auto-cycle)
    dg_r = client.post("/api/lms/preferences/daily-goal", json={"daily_goal_target": 4})
    assert dg_r.status_code == 200, dg_r.text
    ctx_after = client.get("/api/lms/context").json()["data"]
    assert ctx_after["learning_progress"]["daily_goal_target"] == 4
    client.post("/api/lms/preferences/daily-goal", json={"daily_goal_target": 1})


def test_lms_02_security_cross_class_and_cross_institute_isolation():
    _set_actor(STUDENT_A, "student", INSTITUTE_1)
    # Query another class (Class 8) while enrolled in Class 9 -> must reject 403
    conn = _db_conn()
    cur = conn.cursor()
    cur.execute("SELECT id FROM public.academic_classes WHERE institute_id=%s AND name='Class 8' LIMIT 1", (INSTITUTE_1,))
    cls8_id = str(cur.fetchone()[0])
    cur.close()
    conn.close()

    r_forbidden = client.get(f"/api/lms/discover?mode=class_section&class_id={cls8_id}")
    assert r_forbidden.status_code == 403, r_forbidden.text

    # Own class works cleanly
    r_own = client.get("/api/lms/discover?mode=class_section")
    assert r_own.status_code == 200
    assert r_own.json()["data"]["class_banner"]["class_name"] == "Class 9"

    # Cross-institute isolation on course detail
    _set_actor(STUDENT_A, "student", INSTITUTE_2)
    r_cross_institute = client.get(f"/api/lms/courses/{COURSE_RESP}")
    assert r_cross_institute.status_code == 404


def test_lms_03_anti_cheat_progress_resume_and_idempotent_xp():
    _set_actor(STUDENT_A, "student", INSTITUTE_1)

    # Clean up Student A's progress on TOPIC_VIDEO & TOPIC_TEXT before asserting fresh XP award
    conn = _db_conn()
    conn.autocommit = True
    cur = conn.cursor()
    cur.execute("DELETE FROM public.student_topic_progress WHERE student_id=%s AND topic_id IN (%s, %s)", (STUDENT_A, TOPIC_VIDEO, TOPIC_TEXT))
    cur.execute("DELETE FROM public.xp_transactions WHERE student_id=%s AND idempotency_key LIKE %s", (STUDENT_A, f"lms:lesson:{STUDENT_A}:%"))
    cur.close()
    conn.close()

    # 1. Anti-cheat: cannot complete video with only 2s watched
    bad_video = client.post(
        f"/api/lms/courses/{COURSE_RESP}/lessons/{TOPIC_VIDEO}/progress",
        json={"position_sec": 2, "time_delta_sec": 2, "mark_complete": True},
    )
    assert bad_video.status_code == 400, bad_video.text

    # 2. Save resume position and verify persistence across reload
    resume_r = client.post(
        f"/api/lms/courses/{COURSE_RESP}/lessons/{TOPIC_VIDEO}/progress",
        json={"position_sec": 266, "time_delta_sec": 30, "mark_complete": False},
    )
    assert resume_r.status_code == 200
    lesson_reload = client.get(f"/api/lms/courses/{COURSE_RESP}/lessons/{TOPIC_VIDEO}").json()["data"]
    assert lesson_reload["progress"]["last_position_seconds"] == 266
    # Verify sequential Next Lesson relative to TOPIC_VIDEO (3 -> 4, NOT 1!)
    assert lesson_reload["previous_lesson"] is not None
    assert lesson_reload["previous_lesson"]["id"] == TOPIC_TEXT
    assert lesson_reload["next_lesson"] is not None
    assert lesson_reload["next_lesson"]["id"] == "f1000001-0000-0000-0000-000000000004"

    # 3. Valid completion + Idempotent duplicate request check
    ok_r1 = client.post(
        f"/api/lms/courses/{COURSE_RESP}/lessons/{TOPIC_VIDEO}/progress",
        json={"position_sec": 780, "time_delta_sec": 60, "mark_complete": True},
    )
    assert ok_r1.status_code == 200, ok_r1.text
    assert ok_r1.json()["data"]["completed"] is True

    # Repeat 2 more times -> XP transaction row MUST still count 1
    client.post(
        f"/api/lms/courses/{COURSE_RESP}/lessons/{TOPIC_VIDEO}/progress",
        json={"position_sec": 800, "time_delta_sec": 10, "mark_complete": True},
    )
    client.post(
        f"/api/lms/courses/{COURSE_RESP}/lessons/{TOPIC_VIDEO}/progress",
        json={"position_sec": 840, "time_delta_sec": 10, "mark_complete": True},
    )

    conn = _db_conn()
    cur = conn.cursor()
    cur.execute(
        "SELECT COUNT(*) FROM public.xp_transactions WHERE student_id=%s AND idempotency_key=%s",
        (STUDENT_A, f"lms:lesson:{STUDENT_A}:{TOPIC_VIDEO}"),
    )
    assert cur.fetchone()[0] == 1
    cur.close()
    conn.close()


def test_lms_04_embedded_quiz_grading_and_notes_privacy():
    _set_actor(STUDENT_A, "student", INSTITUTE_1)

    q_pre = client.get(f"/api/lms/courses/{COURSE_RESP}/lessons/{TOPIC_QUIZ}/quiz")
    assert q_pre.status_code == 200
    pre_exam_id = q_pre.json()["data"]["exam"]["id"]

    # Ensure deterministic pre-state for Student A before submitting
    conn = _db_conn()
    conn.autocommit = True
    cur = conn.cursor()
    cur.execute("DELETE FROM public.exam_submissions WHERE exam_id=%s AND student_id=%s", (pre_exam_id, STUDENT_A))
    cur.execute("DELETE FROM public.xp_transactions WHERE idempotency_key=%s", (f"lms:quiz_score:{STUDENT_A}:{TOPIC_QUIZ}",))
    cur.close()
    conn.close()

    q_res = client.get(f"/api/lms/courses/{COURSE_RESP}/lessons/{TOPIC_QUIZ}/quiz")
    assert q_res.status_code == 200
    qs = q_res.json()["data"]["questions"]
    assert len(qs) >= 5

    # Submit correct answers fetched for Q1 ("Alveoli")
    answers = {str(qs[0]["id"]): "Alveoli", str(qs[2]["id"]): "Trachea", str(qs[4]["id"]): "True"}
    sub_r = client.post(
        f"/api/lms/courses/{COURSE_RESP}/lessons/{TOPIC_QUIZ}/quiz/submit",
        json={"answers": answers, "time_taken_seconds": 95},
    )
    assert sub_r.status_code == 200, sub_r.text
    sub_data = sub_r.json()["data"]
    assert sub_data["correct_count"] == 3
    assert sub_data["score"] == 30.0
    assert sub_data["passed"] is True
    assert sub_data["is_locked"] is True

    # Subsequent submit must return 409 Conflict (Locked)
    assert (
        client.post(
            f"/api/lms/courses/{COURSE_RESP}/lessons/{TOPIC_QUIZ}/quiz/submit",
            json={"answers": answers, "time_taken_seconds": 5},
        ).status_code
        == 409
    )

    # Cleanup test submission so seeded state stays fresh
    conn2 = _db_conn()
    conn2.autocommit = True
    cur2 = conn2.cursor()
    cur2.execute("DELETE FROM public.exam_submissions WHERE exam_id=%s AND student_id=%s", (pre_exam_id, STUDENT_A))
    cur2.execute("DELETE FROM public.xp_transactions WHERE idempotency_key=%s", (f"lms:quiz_score:{STUDENT_A}:{TOPIC_QUIZ}",))
    cur2.close()
    conn2.close()

    # Notes ownership & privacy check
    note_r = client.post(
        "/api/lms/notes",
        json={"course_id": COURSE_RESP, "topic_id": TOPIC_TEXT, "title": "Private Study Note", "note_text": "Alveoli have thin walls"},
    )
    assert note_r.status_code == 200
    note_id = note_r.json()["data"]["id"]

    # Student B must NOT see, edit, or delete Student A's private note
    _set_actor(STUDENT_B, "student", INSTITUTE_1)
    assert client.put(f"/api/lms/notes/{note_id}", json={"note_text": "Hacked"}).status_code == 404
    assert client.delete(f"/api/lms/notes/{note_id}").status_code == 404

    _set_actor(STUDENT_A, "student", INSTITUTE_1)
    assert client.delete(f"/api/lms/notes/{note_id}").status_code == 200


def test_lms_05_teacher_authoring_unpublished_guard_and_assignment_e2e():
    _set_actor(TEACHER_1, "teacher", INSTITUTE_1)

    # 1. Create Draft course -> Student must get 403
    cr = client.post(
        "/api/lms/manage/courses",
        json={
            "title": "E2E Automated Physics Course",
            "description": "Created by pytest E2E suite",
            "difficulty_level": "medium",
            "publication_status": "draft",
            "xp_reward": 300,
        },
    )
    assert cr.status_code == 200, cr.text
    new_cid = cr.json()["data"]["course_id"]

    _set_actor(STUDENT_A, "student", INSTITUTE_1)
    assert client.get(f"/api/lms/courses/{new_cid}").status_code == 403

    # 2. Teacher adds Chapter + Lesson + Publishes + Assigns to Class 9 -> Student now sees & reads it
    _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
    ch = client.post(f"/api/lms/manage/courses/{new_cid}/chapters", json={"title": "Module 1"})
    assert ch.status_code == 200
    ch_id = ch.json()["data"]["chapter_id"]

    les = client.post(
        f"/api/lms/manage/courses/{new_cid}/lessons",
        json={"chapter_id": ch_id, "title": "Lesson 1: Thermodynamics", "lesson_type": "text", "content": "Heat flows hot to cold.", "xp_reward": 80},
    )
    assert les.status_code == 200
    assert client.put(f"/api/lms/manage/courses/{new_cid}", json={"publication_status": "published"}).status_code == 200

    conn = _db_conn()
    cur = conn.cursor()
    cur.execute("SELECT id FROM public.academic_classes WHERE institute_id=%s AND name='Class 9' LIMIT 1", (INSTITUTE_1,))
    cls9_id = str(cur.fetchone()[0])
    cur.close()
    conn.close()

    assn = client.post(
        "/api/lms/manage/assignments",
        json={"title": "E2E Thermo Practice", "course_id": new_cid, "class_id": cls9_id, "requirement_type": "mandatory", "priority": "HIGH"},
    )
    assert assn.status_code == 200, assn.text
    assn_id = assn.json()["data"]["assignment_id"]
    assert STUDENT_A in assn.json()["data"]["notify_student_ids"]

    prog_r = client.get(f"/api/lms/manage/assignments/{assn_id}/progress")
    assert prog_r.status_code == 200
    assert any(s["student_id"] == STUDENT_A for s in prog_r.json()["data"]["students"])

    # Student can now open published course
    _set_actor(STUDENT_A, "student", INSTITUTE_1)
    assert client.get(f"/api/lms/courses/{new_cid}").status_code == 200

    # Cleanup teacher test records
    _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
    assert client.delete(f"/api/lms/manage/assignments/{assn_id}").status_code == 200
    assert client.delete(f"/api/lms/manage/courses/{new_cid}").status_code == 200


def test_lms_06_media_asset_generators_work_locally():
    img_r = client.get("/api/lms/assets/image/lungs_respiratory.png")
    assert img_r.status_code == 200
    assert img_r.content.startswith(b"\x89PNG")

    pdf_r = client.get("/api/lms/assets/pdf/respiratory-notes.pdf")
    assert pdf_r.status_code == 200
    assert pdf_r.content.startswith(b"%PDF")

    aud_r = client.get("/api/lms/assets/audio/transport-of-gases.wav")
    assert aud_r.status_code == 200
    assert aud_r.content.startswith(b"RIFF")
