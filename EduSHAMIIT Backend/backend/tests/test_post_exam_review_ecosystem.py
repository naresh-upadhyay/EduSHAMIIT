"""
Comprehensive Automated Tests for Post-Exam Review, Security Visibility Policies,
Question Types, Analytics, Learning Resources, Study Plan, Practice Quiz,
Notes, Bookmarks, Question Issue Reports, AI Study Assistant & PDF Export.
"""

import json
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.middleware.auth import get_current_user, require_institute_id
from app.services.exam_review_service import evaluate_question_response, resolve_review_access
from app.services.xp_engine import exec_sql


# ============================================================================
# 1. UNIT TESTS: QUESTION EVALUATION ACROSS ALL QUESTION TYPES
# ============================================================================

def test_evaluate_all_question_types():
    mcq = {
        "question_type": "mcq",
        "marks": 2,
        "negative_marks": 0.5,
        "options": [{"label": "A", "text": "Alveoli"}, {"label": "B", "text": "Larynx"}],
        "correct_answer": "Alveoli",
    }
    assert evaluate_question_response(mcq, "A", True)["status"] == "correct"
    assert evaluate_question_response(mcq, "Alveoli", True)["marks_obtained"] == 2.0
    wrong = evaluate_question_response(mcq, "Larynx", True)
    assert wrong["status"] == "incorrect"
    assert wrong["marks_obtained"] == -0.5

    msq = {
        "question_type": "multi_select",
        "marks": 4,
        "options": ["2", "3", "4", "5"],
        "correct_answer": "A, B, D",
        "snapshot_data": {"partial_marking": True},
    }
    assert evaluate_question_response(msq, ["2", "3", "5"], False)["status"] == "correct"
    part = evaluate_question_response(msq, ["2", "3"], False)
    assert part["status"] == "partial"
    assert part["marks_obtained"] > 0

    num_q = {
        "question_type": "numerical",
        "marks": 3,
        "correct_answer": "9.81",
        "snapshot_data": {"tolerance": 0.05},
    }
    assert evaluate_question_response(num_q, "9.80", False)["status"] == "correct"
    assert evaluate_question_response(num_q, "10.5", False)["status"] == "incorrect"

    fill_q = {
        "question_type": "fill_blank",
        "marks": 1,
        "correct_answer": "carbon dioxide|CO2",
    }
    assert evaluate_question_response(fill_q, "CO2", False)["status"] == "correct"

    match_q = {
        "question_type": "matching",
        "marks": 4,
        "correct_answer": {"Heart": "Circulatory", "Lungs": "Respiratory"},
    }
    assert evaluate_question_response(match_q, {"Heart": "Circulatory", "Lungs": "Respiratory"}, False)["status"] == "correct"
    assert evaluate_question_response(match_q, {"Heart": "Circulatory", "Lungs": "Digestive"}, False)["status"] == "partial"

    order_q = {
        "question_type": "ordering",
        "marks": 2,
        "correct_answer": ["Trachea", "Bronchi", "Alveoli"],
    }
    assert evaluate_question_response(order_q, ["Trachea", "Bronchi", "Alveoli"], False)["status"] == "correct"
    assert evaluate_question_response(order_q, ["Bronchi", "Trachea", "Alveoli"], False)["status"] == "incorrect"

    subj_q = {"question_type": "subjective", "marks": 5, "correct_answer": "Model answer"}
    assert evaluate_question_response(subj_q, "Student essay response", False)["status"] == "pending_evaluation"
    assert evaluate_question_response(subj_q, None, False)["status"] == "skipped"


# ============================================================================
# 2. UNIT TESTS: ANTI-CHEATING WINDOW & VISIBILITY POLICY GATES
# ============================================================================

def test_review_visibility_prevents_cheating_while_window_open():
    now = datetime.now(timezone.utc)
    exam_open = {
        "review_policy": "after_window_closes",
        "status": "ongoing",
        "start_time": (now - timedelta(minutes=10)).isoformat(),
        "end_time": (now + timedelta(minutes=20)).isoformat(),
        "duration_minutes": 30,
    }
    sub = {"status": "graded", "score": 18}

    # Student MUST NOT see answer key while window is still open!
    acc_open = resolve_review_access(exam_open, sub, None, "student", now)
    assert acc_open["can_view_answers"] is False
    assert acc_open["show_correct_answer"] is False
    assert acc_open["show_explanation"] is False
    assert acc_open["availability_state"] == "locked_window"
    assert acc_open["seconds_until_unlock"] > 0

    # Once time window closes, student unlocks review automatically
    exam_closed = {
        **exam_open,
        "end_time": (now - timedelta(minutes=1)).isoformat(),
    }
    acc_closed = resolve_review_access(exam_closed, sub, None, "student", now)
    assert acc_closed["can_view_answers"] is True
    assert acc_closed["show_correct_answer"] is True
    assert acc_closed["show_explanation"] is True

    # Teacher / Admin can always preview & manage review
    acc_teacher = resolve_review_access(exam_open, sub, None, "teacher", now)
    assert acc_teacher["can_view_answers"] is True
    assert acc_teacher["is_staff_view"] is True

    # Restricted policy never leaks answers
    exam_restricted = {**exam_closed, "review_policy": "restricted"}
    acc_res = resolve_review_access(exam_restricted, sub, None, "student", now)
    assert acc_res["can_view_answers"] is False
    assert acc_res["show_correct_answer"] is False


# ============================================================================
# 3. END-TO-END API INTEGRATION TEST (LIVE DB, ISOLATED & CLEANED UP)
# ============================================================================

@pytest.mark.asyncio
async def test_post_exam_review_end_to_end_api():
    institutes = await exec_sql("SELECT id FROM public.institutes LIMIT 1;")
    if not institutes:
        pytest.skip("No institute seeded in database")
    institute_id = str(institutes[0]["id"])

    students = await exec_sql(
        "SELECT id, full_name FROM public.profiles WHERE institute_id = %s::uuid AND role = 'student' LIMIT 2;",
        (institute_id,),
    )
    teachers = await exec_sql(
        "SELECT id, full_name FROM public.profiles WHERE institute_id = %s::uuid AND role IN ('teacher','admin','super_admin') LIMIT 1;",
        (institute_id,),
    )
    if not students or not teachers:
        pytest.skip("Missing student/teacher profiles for integration test")

    student_id = str(students[0]["id"])
    other_student_id = str(students[1]["id"]) if len(students) > 1 else str(uuid.uuid4())
    teacher_id = str(teachers[0]["id"])

    exam_id = str(uuid.uuid4())
    q1_id = str(uuid.uuid4())
    q2_id = str(uuid.uuid4())
    qb_id = str(uuid.uuid4())
    sub_id = str(uuid.uuid4())
    sess_id = str(uuid.uuid4())
    mat_id = str(uuid.uuid4())

    now = datetime.now(timezone.utc)
    future_end = (now + timedelta(minutes=25)).isoformat()
    past_start = (now - timedelta(minutes=15)).isoformat()

    try:
        # Seed isolated exam (window STILL OPEN -> anti-cheating must lock answers!)
        await exec_sql(
            """
            INSERT INTO public.exams (id, institute_id, teacher_id, title, subject_name, duration_minutes, total_marks, passing_marks, start_time, end_time, status, review_policy)
            VALUES (%s::uuid, %s::uuid, %s::uuid, 'E2E Review Science Quiz', 'Science', 30, 10, 4, %s::timestamptz, %s::timestamptz, 'ongoing', 'after_window_closes');
            """,
            (exam_id, institute_id, teacher_id, past_start, future_end),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.question_bank (id, institute_id, created_by, class_name, topic, question_text, question_type, options, correct_answer, difficulty, marks, explanation, status)
            VALUES (%s::uuid, %s::uuid, %s::uuid, 'Class 8', 'Transport of Gases', 'How is oxygen primarily transported in blood?', 'mcq', %s::jsonb, 'Haemoglobin', 'Easy', 2, 'Oxygen binds reversibly with haemoglobin in RBCs.', 'approved');
            """,
            (qb_id, institute_id, teacher_id, json.dumps(["Plasma", "Haemoglobin", "Platelets", "Lymph"])),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.exam_questions (id, exam_id, institute_id, question_bank_id, question_text, question_type, options, correct_answer, marks, order_number, difficulty, topic, explanation)
            VALUES
                (%s::uuid, %s::uuid, %s::uuid, %s::uuid, 'Which part exchanges gases?', 'mcq', %s::jsonb, 'Alveoli', 5, 1, 'Easy', 'Gas Exchange', 'Alveoli are thin-walled sacs for gas exchange.'),
                (%s::uuid, %s::uuid, %s::uuid, %s::uuid, 'How is oxygen transported?', 'mcq', %s::jsonb, 'Haemoglobin', 5, 2, 'Moderate', 'Transport of Gases', 'Haemoglobin carries oxygen.');
            """,
            (
                q1_id, exam_id, institute_id, qb_id, json.dumps(["Trachea", "Alveoli", "Bronchi", "Larynx"]),
                q2_id, exam_id, institute_id, qb_id, json.dumps(["Plasma", "Haemoglobin", "Platelets", "Lymph"]),
            ),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.exam_sessions (id, exam_id, student_id, institute_id, started_at, ended_at, status, monitoring_status)
            VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s::timestamptz, %s::timestamptz, 'completed', 'SUBMITTED');
            """,
            (sess_id, exam_id, student_id, institute_id, past_start, now.isoformat()),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.exam_submissions (id, exam_id, student_id, institute_id, answers, question_timings, flagged_question_ids, score, status, is_pass, submission_type, submitted_at)
            VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s::jsonb, %s::jsonb, %s::jsonb, 5.0, 'graded', TRUE, 'manual', %s::timestamptz);
            """,
            (
                sub_id, exam_id, student_id, institute_id,
                json.dumps({q1_id: "Alveoli", q2_id: "Plasma"}),
                json.dumps({q1_id: 14, q2_id: 32}),
                json.dumps([q2_id]),
                now.isoformat(),
            ),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.study_materials (id, institute_id, teacher_id, title, description, material_type, target_class)
            VALUES (%s::uuid, %s::uuid, %s::uuid, 'Transport of Gases Key Notes', 'Concise notes for Science', 'Notes', 'Class 8');
            """,
            (mat_id, institute_id, teacher_id),
            fetch=False,
        )

        current_actor = {"id": student_id, "role": "student", "institute_id": institute_id, "full_name": "Test Student"}
        app.dependency_overrides[get_current_user] = lambda: current_actor
        app.dependency_overrides[require_institute_id] = lambda: institute_id

        client = TestClient(app)
        if True:
            # A. While window is open, answers MUST be withheld from student
            r_locked = client.get(f"/api/exams/{exam_id}/review")
            assert r_locked.status_code == 200
            d_locked = r_locked.json()["data"]
            assert d_locked["review_access"]["can_view_answers"] is False
            assert d_locked["questions"][0]["correct_answer"] is None
            assert d_locked["questions"][0]["explanation"] is None

            # B. IDOR check: student cannot query another student's review
            r_idor = client.get(f"/api/exams/{exam_id}/review?student_id={other_student_id}")
            assert r_idor.status_code == 403

            # C. Teacher updates review policy & publishes review
            current_actor.update({"id": teacher_id, "role": "teacher"})
            r_pol = client.put(
                f"/api/exams/{exam_id}/review/policy",
                json={"review_policy": "immediate", "publish_now": True},
            )
            assert r_pol.status_code == 200

            # D. Student now sees full review, correct answers, explanations, timing & topics
            current_actor.update({"id": student_id, "role": "student"})
            r_open = client.get(f"/api/exams/{exam_id}/review")
            assert r_open.status_code == 200
            d_open = r_open.json()["data"]
            assert d_open["review_access"]["can_view_answers"] is True
            assert d_open["summary"]["correct_count"] == 1
            assert d_open["summary"]["incorrect_count"] == 1
            assert d_open["summary"]["has_question_timings"] is True
            assert d_open["questions"][0]["correct_answer"] == "Alveoli"
            assert "Alveoli" in d_open["questions"][0]["explanation"]

            # E. Learning Resources + Progress
            r_res = client.get(f"/api/exams/{exam_id}/review/resources?topic_name=Transport+of+Gases")
            assert r_res.status_code == 200
            assert r_res.json()["data"]["total_count"] >= 1

            r_prog = client.post(
                "/api/exams/review/resources/progress",
                json={"resource_source": "study_material", "resource_id": mat_id, "status": "completed", "progress_pct": 100},
            )
            assert r_prog.status_code == 200

            # F. Bookmarks & Notes
            r_bm = client.post("/api/exams/review/bookmarks/toggle", json={"item_type": "question", "item_id": q2_id, "exam_id": exam_id})
            assert r_bm.status_code == 200 and r_bm.json()["bookmarked"] is True

            r_note = client.post("/api/exams/review/notes", json={"exam_id": exam_id, "question_id": q2_id, "note_text": "Remember Haemoglobin!"})
            assert r_note.status_code == 200
            note_id = r_note.json()["data"]["id"]
            assert client.delete(f"/api/exams/review/notes/{note_id}").status_code == 200

            # G. Report Question Issue + Teacher Resolution
            r_rep = client.post(
                f"/api/exams/{exam_id}/review/report-issue",
                json={"question_id": q2_id, "issue_type": "incorrect_explanation", "description": "Please add Bohr effect note."},
            )
            assert r_rep.status_code == 200
            rep_id = r_rep.json()["data"]["id"]

            current_actor.update({"id": teacher_id, "role": "teacher"})
            r_res_rep = client.put(
                f"/api/exams/review/issue-reports/{rep_id}",
                json={"status": "resolved", "resolution_notes": "Updated explanation."},
            )
            assert r_res_rep.status_code == 200

            # H. Personalized Study Plan + Practice Quiz + AI Study Assistant + PDF
            current_actor.update({"id": student_id, "role": "student"})
            r_plan = client.get(f"/api/exams/{exam_id}/review/study-plan")
            assert r_plan.status_code == 200
            r_task = client.post(
                f"/api/exams/{exam_id}/review/study-plan/tasks",
                json={"title": "Custom revision task", "topic_name": "Transport of Gases", "estimated_minutes": 10},
            )
            assert r_task.status_code == 200
            task_id = r_task.json()["data"]["id"]
            assert client.put(f"/api/exams/review/study-plan/tasks/{task_id}", json={"status": "completed"}).status_code == 200

            r_prac_start = client.post(
                f"/api/exams/{exam_id}/review/practice/start",
                json={"topic_name": "Transport of Gases", "question_count": 5},
            )
            assert r_prac_start.status_code == 200
            att_id = r_prac_start.json()["data"]["attempt_id"]
            r_prac_sub = client.post(
                f"/api/exams/review/practice/{att_id}/submit",
                json={"answers": {qb_id: "Haemoglobin"}},
            )
            assert r_prac_sub.status_code == 200
            assert r_prac_sub.json()["data"]["accuracy_pct"] == 100.0

            r_ai = client.post(
                f"/api/exams/{exam_id}/review/ai/chat",
                json={"message": "Explain my mistakes", "topic_name": "Transport of Gases"},
            )
            assert r_ai.status_code == 200
            assert len(r_ai.json()["data"]["message"]["content"]) > 10

            r_pdf = client.get(f"/api/exams/{exam_id}/review/pdf")
            assert r_pdf.status_code == 200
            assert r_pdf.content.startswith(b"%PDF-")

    finally:
        app.dependency_overrides.clear()
        await exec_sql("DELETE FROM public.study_assistant_conversations WHERE exam_id = %s::uuid;", (exam_id,), fetch=False)
        await exec_sql("DELETE FROM public.student_topic_practice_attempts WHERE source_exam_id = %s::uuid;", (exam_id,), fetch=False)
        await exec_sql("DELETE FROM public.student_study_plans WHERE exam_id = %s::uuid;", (exam_id,), fetch=False)
        await exec_sql("DELETE FROM public.student_learning_notes WHERE exam_id = %s::uuid;", (exam_id,), fetch=False)
        await exec_sql("DELETE FROM public.student_learning_bookmarks WHERE exam_id = %s::uuid;", (exam_id,), fetch=False)
        await exec_sql("DELETE FROM public.student_resource_progress WHERE resource_id = %s;", (mat_id,), fetch=False)
        await exec_sql("DELETE FROM public.exam_question_issue_reports WHERE exam_id = %s::uuid;", (exam_id,), fetch=False)
        await exec_sql("DELETE FROM public.study_materials WHERE id = %s::uuid;", (mat_id,), fetch=False)
        await exec_sql("DELETE FROM public.exam_submissions WHERE exam_id = %s::uuid;", (exam_id,), fetch=False)
        await exec_sql("DELETE FROM public.exam_sessions WHERE exam_id = %s::uuid;", (exam_id,), fetch=False)
        await exec_sql("DELETE FROM public.exam_questions WHERE exam_id = %s::uuid;", (exam_id,), fetch=False)
        await exec_sql("DELETE FROM public.question_bank WHERE id = %s::uuid;", (qb_id,), fetch=False)
        await exec_sql("DELETE FROM public.exams WHERE id = %s::uuid;", (exam_id,), fetch=False)
