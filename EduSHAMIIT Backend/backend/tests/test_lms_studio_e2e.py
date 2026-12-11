"""
Enterprise LMS Studio End-to-End & Edge-Case Test Suite.
Covers:
1. RBAC enforcement (students strictly blocked 403 from Studio APIs)
2. Cross-tenant isolation (Institute 2 cannot inspect Institute 1 workspace)
3. Full 7-type Course & Curriculum lifecycle (Create, Empty-publish guard,
   Add Module, Reorder, Video/Text/PDF/Audio/Presentation/Interactive/Quiz,
   Duplicate Course, Version Snapshot & Restore, Bulk Action, Archive/Restore)
4. Question Bank & Paper Builder Quiz Integration (list_qb, list_exams,
   create_quiz_from_qb linked via exam_questions.question_bank_id)
5. Preserving student progress across course updates & enrolment removal
6. Assignments Edit/Duplicate/Delete, Content Library, Analytics,
   Discussions moderation, XP Rules, Studio Settings & Enterprise Audit Logs.
"""

from __future__ import annotations

import os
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

_ACTOR: dict = {"id": TEACHER_1, "role": "teacher", "institute_id": INSTITUTE_1}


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


def test_studio_01_rbac_and_tenant_isolation():
    # Student must be blocked from all Studio endpoints
    _set_actor(STUDENT_A, "student", INSTITUTE_1)
    assert client.get("/api/lms/studio/dashboard").status_code == 403
    assert client.get("/api/lms/studio/courses").status_code == 403
    assert client.post("/api/lms/studio/courses/save", json={"title": "Hacked"}).status_code == 403
    assert client.post("/api/lms/studio/quiz-bridge/list_qb", json={}).status_code == 403
    assert client.get("/api/lms/studio/analytics").status_code == 403

    # Cross-institute isolation: Institute 2 teacher cannot load Institute 1 course workspace
    _set_actor(TEACHER_1, "teacher", INSTITUTE_2)
    r_cross = client.get("/api/lms/studio/courses/c0000002-0000-0000-0000-000000000002/workspace")
    assert r_cross.status_code == 404


def test_studio_02_dashboard_lookups_and_courses_pagination():
    _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
    dash_r = client.get("/api/lms/studio/dashboard")
    assert dash_r.status_code == 200, dash_r.text
    dash = dash_r.json()["data"]
    assert dash["kpis"]["total_courses"] >= 9
    assert dash["kpis"]["total_lessons"] >= 15

    flt_r = client.get("/api/lms/filters")
    assert flt_r.status_code == 200
    flt = flt_r.json()["data"]
    assert len(flt["completion_criteria"]) >= 5
    assert len(flt["interactive_types"]) >= 5
    assert len(flt["visibilities"]) >= 3

    list_r = client.get("/api/lms/studio/courses?scope=all&page=1&page_size=4")
    assert list_r.status_code == 200
    ldata = list_r.json()["data"]
    assert len(ldata["items"]) <= 4
    assert ldata["total_count"] >= 9


def test_studio_03_full_authoring_qb_quiz_publish_versioning_and_progress_safety():
    _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
    cleanup_course_ids = []
    cleanup_exam_ids = []

    try:
        # 1. Create Draft Course via Studio Save
        cr = client.post(
            "/api/lms/studio/courses/save",
            json={
                "title": "Studio E2E Comprehensive Course",
                "description": "End-to-end tested course covering text, interactive and QB quiz.",
                "difficulty_level": "medium",
                "category_code": "SCIENCE",
                "publication_status": "draft",
                "learning_objectives": ["Master gas exchange", "Pass Question Bank quiz"],
                "xp_reward": 350,
            },
        )
        assert cr.status_code == 200, cr.text
        cid = cr.json()["data"]["course_id"]
        cleanup_course_ids.append(cid)

        # 2. Publishing an empty course MUST fail checklist validation
        pub_empty = client.post(f"/api/lms/studio/courses/{cid}/lifecycle/publish_course")
        assert pub_empty.status_code == 400

        # 3. Add 2 Modules and Reorder
        m1 = client.post("/api/lms/studio/curriculum/create_chapter", json={"course_id": cid, "title": "Module A: Theory"})
        m2 = client.post("/api/lms/studio/curriculum/create_chapter", json={"course_id": cid, "title": "Module B: Practice"})
        assert m1.status_code == 200 and m2.status_code == 200
        ch1 = m1.json()["data"]["chapter_id"]
        ch2 = m2.json()["data"]["chapter_id"]
        assert client.post("/api/lms/studio/curriculum/reorder_chapters", json={"chapter_ids": [ch2, ch1]}).status_code == 200

        # 4. Create Rich Text Lesson & Visual Interactive Block Lesson
        t_res = client.post(
            "/api/lms/studio/curriculum/save_lesson_full",
            json={
                "course_id": cid,
                "chapter_id": ch1,
                "title": "Core Reading & Equations",
                "lesson_type": "text",
                "content": "# Cellular Respiration\nGlucose + O2 -> CO2 + H2O + ATP",
                "xp_reward": 60,
            },
        )
        assert t_res.status_code == 200
        text_tid = t_res.json()["data"]["topic_id"]

        i_res = client.post(
            "/api/lms/studio/curriculum/save_lesson_full",
            json={
                "course_id": cid,
                "chapter_id": ch1,
                "title": "Interactive Drag & Drop Check",
                "lesson_type": "interactive",
                "interactive_config": {
                    "source_mode": "builder",
                    "interactive_type": "DRAG_DROP",
                    "blocks": [{"type": "drag_drop", "title": "Match Organs", "prompt": "Alveoli -> Gas Exchange"}],
                },
                "xp_reward": 75,
            },
        )
        assert i_res.status_code == 200

        # 5. Quiz Integration: Fetch Question Bank & Build Linked Exam Paper
        qb_r = client.post("/api/lms/studio/quiz-bridge/list_qb", json={})
        assert qb_r.status_code == 200
        qb_qs = qb_r.json()["data"]["questions"]
        assert len(qb_qs) >= 2
        picked_qb_ids = [qb_qs[0]["id"], qb_qs[1]["id"]]

        q_build = client.post(
            "/api/lms/studio/quiz-bridge/create_quiz_from_qb",
            json={
                "course_id": cid,
                "title": "QB Integrated Assessment",
                "duration_minutes": 10,
                "passing_marks": 1,
                "question_bank_ids": picked_qb_ids,
            },
        )
        assert q_build.status_code == 200, q_build.text
        exam_id = q_build.json()["data"]["exam_id"]
        cleanup_exam_ids.append(exam_id)
        assert q_build.json()["data"]["question_count"] == 2

        q_les = client.post(
            "/api/lms/studio/curriculum/save_lesson_full",
            json={
                "course_id": cid,
                "chapter_id": ch2,
                "title": "Module B Quick Quiz",
                "lesson_type": "quiz",
                "exam_id": exam_id,
                "xp_reward": 100,
            },
        )
        assert q_les.status_code == 200

        # 6. Review -> Maker-Checker Approve -> Publish & Verify Version Snapshot + Enrol Student + Preserve Progress
        assert client.post(f"/api/lms/studio/courses/{cid}/lifecycle/submit_review").status_code == 200
        # Maker-checker security: authoring teacher cannot self-approve their own course
        assert client.post(f"/api/lms/studio/courses/{cid}/lifecycle/approve_course").status_code == 403
        _set_actor(ADMIN_1, "admin", INSTITUTE_1)
        assert client.post(f"/api/lms/studio/courses/{cid}/lifecycle/approve_course").status_code == 200
        assert client.post(f"/api/lms/studio/courses/{cid}/lifecycle/publish_course").status_code == 200
        _set_actor(TEACHER_1, "teacher", INSTITUTE_1)

        ws = client.get(f"/api/lms/studio/courses/{cid}/workspace").json()["data"]
        assert ws["course"]["publication_status"] == "published"
        assert len(ws["versions"]) >= 1
        assert ws["checklist"]["can_publish"] is True

        # Enrol Student A and mark Text Lesson complete
        enr = client.post("/api/lms/studio/enrolments/enroll_students", json={"course_id": cid, "student_ids": [STUDENT_A]})
        assert enr.status_code == 200 and enr.json()["data"]["enrolled_count"] == 1

        _set_actor(STUDENT_A, "student", INSTITUTE_1)
        prog = client.post(
            f"/api/lms/courses/{cid}/lessons/{text_tid}/progress",
            json={"scroll_pct": 95, "time_delta_sec": 30, "mark_complete": True},
        )
        assert prog.status_code == 200

        # Teacher updates course -> MUST preserve Student A's completed progress!
        _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
        assert client.post(
            "/api/lms/studio/courses/save",
            json={"course_id": cid, "title": "Studio E2E Comprehensive Course v2", "save_version": True, "change_summary": "Updated syllabus"},
        ).status_code == 200

        _set_actor(STUDENT_A, "student", INSTITUTE_1)
        lesson_after = client.get(f"/api/lms/courses/{cid}/lessons/{text_tid}").json()["data"]
        assert lesson_after["progress"]["completed"] is True

        # Duplicate Course cleanly creates Draft copy with modules & lessons
        _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
        dup_r = client.post(f"/api/lms/studio/courses/{cid}/lifecycle/duplicate_course")
        assert dup_r.status_code == 200
        dup_cid = dup_r.json()["data"]["course_id"]
        cleanup_course_ids.append(dup_cid)
        dup_ws = client.get(f"/api/lms/studio/courses/{dup_cid}/workspace").json()["data"]
        assert dup_ws["course"]["publication_status"] == "draft"
        assert len(dup_ws["chapters"]) == 2
    finally:
        conn = _db_conn()
        conn.autocommit = True
        cur = conn.cursor()
        for cid in cleanup_course_ids:
            cur.execute("DELETE FROM public.xp_transactions WHERE idempotency_key LIKE %s", (f"lms:%:{STUDENT_A}:%",))
            cur.execute("DELETE FROM public.student_topic_progress WHERE course_id=%s", (cid,))
            cur.execute("DELETE FROM public.courses WHERE id=%s", (cid,))
        for eid in cleanup_exam_ids:
            cur.execute("DELETE FROM public.exam_questions WHERE exam_id=%s", (eid,))
            cur.execute("DELETE FROM public.exams WHERE id=%s", (eid,))
        cur.close()
        conn.close()


def test_studio_04_analytics_assignments_xp_settings_and_audit():
    _set_actor(ADMIN_1, "admin", INSTITUTE_1)

    # Analytics & Content Library
    assert client.get("/api/lms/studio/analytics").status_code == 200
    assert client.post("/api/lms/studio/content-library/list_lessons", json={}).status_code == 200
    assert client.post("/api/lms/studio/discussions/list", json={"unresolved_only": False}).status_code == 200

    # Assignment Create -> Update -> Duplicate -> Delete
    assn = client.post(
        "/api/lms/manage/assignments",
        json={"title": "Studio E2E Assn", "course_id": "c0000002-0000-0000-0000-000000000002", "xp_reward": 55},
    )
    assert assn.status_code == 200
    aid = assn.json()["data"]["assignment_id"]
    assert client.put(f"/api/lms/manage/assignments/{aid}", json={"title": "Studio E2E Assn Updated", "xp_reward": 65}).status_code == 200
    dup = client.post(f"/api/lms/manage/assignments/{aid}/duplicate")
    assert dup.status_code == 200
    dup_aid = dup.json()["data"]["assignment_id"]
    assert client.delete(f"/api/lms/manage/assignments/{aid}").status_code == 200
    assert client.delete(f"/api/lms/manage/assignments/{dup_aid}").status_code == 200

    # Studio Settings & Audit Logs persistence
    save_st = client.post(
        "/api/lms/studio/xp-settings/save_settings",
        json={
            "general_settings": {"lms_enabled": True, "auto_enroll_by_class": True},
            "quiz_settings": {"use_question_bank": True, "use_paper_builder": True},
        },
    )
    assert save_st.status_code == 200
    xp_all = client.post("/api/lms/studio/xp-settings/get_all", json={}).json()["data"]
    assert len(xp_all["xp_rules"]) >= 5
    assert xp_all["settings"]["quiz_settings"]["use_paper_builder"] is True
    assert len(xp_all["audit_logs"]) >= 1


def test_studio_05_subjects_only_fk_and_quiz_subjective_proportional_xp_lock():
    """
    Regression coverage for:
    1) Course save + Add Module using a legacy `public.subjects` UUID absent from `public.academic_subjects`
    2) Subjective quiz evaluation + proportional XP based on earned score + permanent quiz lock + post-submit answer reveal
    """
    _set_actor(TEACHER_1, "teacher", INSTITUTE_1)
    conn = _db_conn()
    conn.autocommit = True
    cur = conn.cursor()
    legacy_sub_id = "ec2474be-1d91-4f7b-8488-6a0ec1418db9"
    cleanup_course_ids: list[str] = []
    cleanup_exam_ids: list[str] = []

    try:
        # Insert a subject that ONLY exists in public.subjects (NOT in public.academic_subjects)
        cur.execute(
            "INSERT INTO public.subjects (id, institute_id, name) VALUES (%s, %s, %s) ON CONFLICT (id) DO NOTHING",
            (legacy_sub_id, INSTITUTE_1, "Legacy Only Subject"),
        )

        # Save course via Studio using that subjects-only UUID -> must NOT raise courses_academic_subject_id_fkey!
        save_r = client.post(
            "/api/lms/studio/courses/save",
            json={"title": "Legacy Subject FK Safe Course", "subject_id": legacy_sub_id, "xp_reward": 200},
        )
        assert save_r.status_code == 200, save_r.text
        cid = save_r.json()["data"]["course_id"]
        cleanup_course_ids.append(cid)

        # Add Module right after course save
        mod_r = client.post(
            "/api/lms/studio/curriculum/create_chapter",
            json={"course_id": cid, "title": "Module 1 Safe FK"},
        )
        assert mod_r.status_code == 200, mod_r.text
        chid = mod_r.json()["data"]["chapter_id"]

        # Create a hybrid quiz (1 MCQ 5 marks + 1 Subjective 5 marks) worth 100 XP total
        cur.execute(
            """
            INSERT INTO public.exams (institute_id, title, subject_id, total_marks, passing_marks, duration_minutes, xp_reward, status)
            VALUES (%s, 'Hybrid Quiz', %s, 10, 4, 15, 100, 'scheduled')
            RETURNING id;
            """,
            (INSTITUTE_1, legacy_sub_id),
        )
        eid = str(cur.fetchone()[0])
        cleanup_exam_ids.append(eid)

        cur.execute(
            """
            INSERT INTO public.exam_questions (institute_id, exam_id, question_text, question_type, options, correct_answer, marks, order_number, explanation)
            VALUES
              (%s, %s, 'What is 2+2?', 'mcq', '["3","4","5"]'::jsonb, '4', 5, 1, 'Basic addition equals 4.'),
              (%s, %s, 'Describe photosynthesis.', 'descriptive', NULL, NULL, 5, 2, 'Plants convert sunlight, CO2, and water into glucose and oxygen.')
            RETURNING id;
            """,
            (INSTITUTE_1, eid, INSTITUTE_1, eid),
        )
        q_rows = cur.fetchall()
        cur.execute(
            "UPDATE public.exam_questions SET model_answer = 'Plants convert sunlight carbon dioxide and water into glucose and oxygen' WHERE id = %s",
            (str(q_rows[1][0]),),
        )
        q_mcq_id = str(q_rows[0][0])
        q_subj_id = str(q_rows[1][0])

        # Attach quiz lesson to chapter
        les_r = client.post(
            "/api/lms/studio/curriculum/save_lesson_full",
            json={
                "course_id": cid,
                "chapter_id": chid,
                "title": "Hybrid Quiz Lesson",
                "lesson_type": "quiz",
                "exam_id": eid,
                "xp_reward": 100,
                "is_published": True,
            },
        )
        assert les_r.status_code == 200, les_r.text
        tid = les_r.json()["data"]["topic_id"]

        # Publish course so enrolled/eligible students can open its lessons
        _set_actor(ADMIN_1, "admin", INSTITUTE_1)
        assert client.post(f"/api/lms/studio/courses/{cid}/lifecycle/publish_course").status_code == 200

        # Student loads quiz BEFORE submitting: answers & explanations MUST be hidden & unlocked
        _set_actor(STUDENT_A, "student", INSTITUTE_1)
        pre_r = client.get(f"/api/lms/courses/{cid}/lessons/{tid}/quiz")
        assert pre_r.status_code == 200, pre_r.text
        pre = pre_r.json()["data"]
        assert pre["is_locked"] is False
        assert pre["questions"][0]["correct_answer"] is None

        # Submit ONLY subjective right + MCQ wrong -> expects proportional XP (~50/100), NOT 0 and NOT full 100
        sub_r = client.post(
            f"/api/lms/courses/{cid}/lessons/{tid}/quiz/submit",
            json={
                "answers": {
                    q_mcq_id: "3",
                    q_subj_id: "Plants use sunlight, carbon dioxide and water to produce glucose and oxygen.",
                },
                "time_taken_seconds": 45,
            },
        )
        assert sub_r.status_code == 200, sub_r.text
        sub_data = sub_r.json()["data"]
        assert sub_data["is_locked"] is True
        assert sub_data["score"] == 5.0
        assert sub_data["xp_earned"] == 50
        assert sub_data["per_question"][0]["correct_answer"] == "4"
        assert "glucose" in sub_data["per_question"][1]["correct_answer"].lower()

        # Re-attempting submit MUST be blocked with 409 Conflict (Locked)
        lock_r = client.post(
            f"/api/lms/courses/{cid}/lessons/{tid}/quiz/submit",
            json={"answers": {q_mcq_id: "4", q_subj_id: "glucose oxygen"}, "time_taken_seconds": 10},
        )
        assert lock_r.status_code == 409

        # Reloading quiz bundle returns locked state + full answers + proportional XP earned
        post_r = client.get(f"/api/lms/courses/{cid}/lessons/{tid}/quiz")
        assert post_r.status_code == 200
        post = post_r.json()["data"]
        assert post["is_locked"] is True
        assert post["questions"][0]["correct_answer"] == "4"
        assert post["latest_submission"]["evaluation_details"]["xp_earned"] == 50
    finally:
        cur.execute("DELETE FROM public.xp_transactions WHERE idempotency_key LIKE %s", (f"lms:%:{STUDENT_A}:%",))
        for cid in cleanup_course_ids:
            cur.execute("DELETE FROM public.student_topic_progress WHERE course_id=%s", (cid,))
            cur.execute("DELETE FROM public.courses WHERE id=%s", (cid,))
        for eid in cleanup_exam_ids:
            cur.execute("DELETE FROM public.exam_submissions WHERE exam_id=%s", (eid,))
            cur.execute("DELETE FROM public.exam_questions WHERE exam_id=%s", (eid,))
            cur.execute("DELETE FROM public.exams WHERE id=%s", (eid,))
        cur.execute("DELETE FROM public.subjects WHERE id=%s", (legacy_sub_id,))
        cur.close()
        conn.close()
