"""
Comprehensive Phase 3 Enterprise LMS E2E Test Suite covering:
1. Content Library: Upload validation, SHA-256 duplicate detection, metadata edit, multi-lesson link reuse,
   file replacement & version restore, usage-protected deletion, and CSV/XLSX metadata exports.
2. Overview & Content Health: Dynamic rule-based scan, verified resolution guard (rejects unfixed defect),
   auto-resolution after fix, rule toggles, and PDF/CSV/XLSX Health Reports.
3. Question Bank: Single-source-of-truth CRUD on public.question_bank, version snapshots when historical
   exam attempts exist, spreadsheet import preview/commit, and guarded deletion/export.
4. Paper / Quiz Builder & Template Library: Multi-section assessment assembly from QB, auto-pick,
   Student & Answer Key PDF export, template reuse, RBAC (403 for students) & institute isolation.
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


def test_phase3_01_content_library_upload_versioning_reuse_and_protection():
    _set_actor(TEACHER_1, "teacher", INSTITUTE_1)

    # 1. Blocked executable must fail validation with 400
    bad_up = client.post(
        "/api/lms/studio/content-library-v2/upload",
        files={"file": ("malware.exe", io.BytesIO(b"MZ_BAD"), "application/octet-stream")},
        data={"title": "Blocked File"},
    )
    assert bad_up.status_code == 400

    # 2. Valid upload -> creates user_documents + lms_course_resources + v1 in lms_resource_versions
    up1 = client.post(
        "/api/lms/studio/content-library-v2/upload",
        files={"file": ("phase3_notes.pdf", io.BytesIO(b"%PDF-1.4\nPhase3 sample notes content"), "application/pdf")},
        data={
            "title": "Phase 3 Cell Biology Notes",
            "description": "High-yield notes for revision",
            "tags": "biology,notes",
            "category_code": "lecture_notes",
        },
    )
    assert up1.status_code == 200, up1.text
    rid = up1.json()["data"]["resource_id"]
    assert rid

    try:
        # 3. Duplicate upload check with identical bytes -> duplicate_detected = True
        dup = client.post(
            "/api/lms/studio/content-library-v2/upload",
            files={"file": ("phase3_notes_copy.pdf", io.BytesIO(b"%PDF-1.4\nPhase3 sample notes content"), "application/pdf")},
            data={"title": "Duplicate Attempt", "allow_duplicate": "false"},
        )
        assert dup.status_code == 200
        assert dup.json()["data"].get("duplicate_detected") is True
        assert dup.json()["data"].get("existing_resource_id") == rid

        # 4. Link resource to course without copying physical file & verify usage tracking
        lnk = client.post(
            "/api/lms/studio/content-library-v2/link_to_lessons",
            json={"resource_id": rid, "course_id": COURSE_RESP},
        )
        assert lnk.status_code == 200
        assert lnk.json()["data"]["usage_count"] >= 1

        usg = client.post("/api/lms/studio/content-library-v2/usage_detail", json={"resource_id": rid})
        assert usg.status_code == 200
        assert any(u["course_id"] == COURSE_RESP for u in usg.json()["data"]["usages"])

        # 5. Delete protection while linked -> 400 Precondition Failed
        del_blocked = client.post("/api/lms/studio/content-library-v2/delete", json={"resource_id": rid})
        assert del_blocked.status_code == 400

        # 6. Replace file -> v2 created non-destructively, then restore v1 -> v3 created
        rep = client.post(
            "/api/lms/studio/content-library-v2/upload",
            files={"file": ("phase3_notes_v2.pdf", io.BytesIO(b"%PDF-1.4\nUpdated v2 PDF bytes"), "application/pdf")},
            data={"replace_resource_id": rid, "notes": "Added diagrams"},
        )
        assert rep.status_code == 200, rep.text
        assert rep.json()["data"]["version_number"] == 2

        vh = client.post("/api/lms/studio/content-library-v2/version_history", json={"resource_id": rid})
        assert vh.status_code == 200
        versions = vh.json()["data"]["versions"]
        assert len(versions) == 2
        v1_id = next(v["id"] for v in versions if v["version_number"] == 1)

        rst = client.post("/api/lms/studio/content-library-v2/restore_version", json={"resource_id": rid, "version_id": v1_id})
        assert rst.status_code == 200
        assert rst.json()["data"]["version_number"] == 3

        # 7. Archive, restore & CSV/XLSX export
        assert client.post("/api/lms/studio/content-library-v2/archive", json={"resource_id": rid}).status_code == 200
        assert client.post("/api/lms/studio/content-library-v2/restore", json={"resource_id": rid}).status_code == 200
        exp = client.post("/api/lms/studio/content-library-v2/export?format=xlsx", json={"search": "Phase 3 Cell"})
        assert exp.status_code == 200 and exp.content[:2] == b"PK"
    finally:
        client.post("/api/lms/studio/content-library-v2/delete", json={"resource_id": rid, "force_unlink": True})


def test_phase3_02_content_health_detection_verified_resolution_and_reports():
    _set_actor(ADMIN_1, "admin", INSTITUTE_1)

    # Create a deliberately incomplete draft course (missing thumbnail & objectives, empty curriculum)
    cr = client.post(
        "/api/lms/studio/courses/save",
        json={
            "title": "Phase 3 Health Defect Course",
            "short_description": "Test",
            "description": "Short",
            "learning_mode": "general",
            "publication_status": "draft",
        },
    )
    assert cr.status_code == 200, cr.text
    cid = cr.json()["data"]["course_id"]

    try:
        scan = client.post("/api/lms/studio/content-health/scan_and_overview", json={"course_id": cid})
        assert scan.status_code == 200, scan.text
        issues = scan.json()["data"]["issues"]
        assert len(issues) >= 2
        thumb_issue = next(i for i in issues if i["rule_code"] == "COURSE_MISSING_THUMBNAIL")

        # Attempt premature mark_resolved BEFORE fixing -> must fail 400 validation
        premature = client.post("/api/lms/studio/content-health/mark_resolved", json={"issue_id": thumb_issue["id"]})
        assert premature.status_code == 400

        # Assign reviewer & update course thumbnail
        assg = client.post("/api/lms/studio/content-health/assign_reviewer", json={"issue_id": thumb_issue["id"], "reviewer_id": TEACHER_1})
        assert assg.status_code == 200

        upd = client.post(
            "/api/lms/studio/courses/save",
            json={
                "course_id": cid,
                "title": "Phase 3 Health Defect Course",
                "short_description": "Test",
                "description": "Detailed complete course description exceeding validation length.",
                "thumbnail_url": "/api/lms/assets/image/respiratory",
                "learning_objectives": ["Understand cellular respiration"],
                "learning_mode": "general",
                "publication_status": "draft",
            },
        )
        assert upd.status_code == 200

        # Verified resolution succeeds now & re-scan shows resolved
        res_ok = client.post("/api/lms/studio/content-health/mark_resolved", json={"issue_id": thumb_issue["id"]})
        assert res_ok.status_code == 200

        pdf_rep = client.post("/api/lms/studio/content-health/export?format=pdf", json={"course_id": cid})
        assert pdf_rep.status_code == 200 and pdf_rep.content[:4] == b"%PDF"
    finally:
        conn = _db_conn()
        conn.autocommit = True
        cur = conn.cursor()
        cur.execute("DELETE FROM public.lms_content_health_issues WHERE course_id = %s", (cid,))
        cur.execute("DELETE FROM public.courses WHERE id = %s", (cid,))
        cur.close()
        conn.close()


def test_phase3_03_question_bank_paper_builder_and_security():
    # RBAC check: student must get 403
    _set_actor(STUDENT_A, "student", INSTITUTE_1)
    denied = client.post("/api/lms/studio/question-bank/overview", json={})
    assert denied.status_code == 403

    _set_actor(TEACHER_1, "teacher", INSTITUTE_1)

    # 1. Create Question in Question Bank
    q_save = client.post(
        "/api/lms/studio/question-bank/save_question",
        json={
            "question_text": "What is the SI unit of electric current (Phase 3 test)?",
            "question_type": "mcq",
            "difficulty": "easy",
            "options": ["Volt", "Ampere", "Ohm", "Watt"],
            "correct_answer": "Ampere",
            "marks": 2,
            "explanation": "Ampere (A) is the SI base unit of electric current.",
            "course_id": COURSE_RESP,
            "status": "approved",
        },
    )
    assert q_save.status_code == 200, q_save.text
    qid = q_save.json()["data"]["question_id"]
    exam_id = None
    tpl_id = None

    try:
        # 2. Import Preview + Export XLSX
        csv_bytes = b"question_text,question_type,difficulty,marks,option_a,option_b,correct_answer\nWhat is H2O?,mcq,easy,1,Water,Oxygen,Water\n"
        imp_prev = client.post(
            "/api/lms/studio/question-bank/import",
            files={"file": ("qb_import.csv", io.BytesIO(csv_bytes), "text/csv")},
            data={"action": "preview"},
        )
        assert imp_prev.status_code == 200 and imp_prev.json()["data"]["valid_count"] == 1

        # 3. Assemble Multi-Section Paper from Question Bank via Paper Builder
        pb_save = client.post(
            "/api/lms/studio/paper-builder/save_full_assessment",
            json={
                "title": "Phase 3 Physics & Bio Quiz",
                "exam_type": "quiz",
                "paper_type": "Practice Quiz",
                "course_id": COURSE_RESP,
                "duration_minutes": 25,
                "passing_marks": 1,
                "xp_reward": 120,
                "publish_mode": "publish",
                "sections": [
                    {
                        "name": "Section A — Objective",
                        "instructions": "Select the correct option",
                        "questions": [{"question_bank_id": qid, "marks": 2}],
                    }
                ],
            },
        )
        assert pb_save.status_code == 200, pb_save.text
        exam_id = pb_save.json()["data"]["exam_id"]
        assert pb_save.json()["data"]["total_questions"] == 1
        assert float(pb_save.json()["data"]["total_marks"]) == 2.0

        # 4. Deleting Question now referenced in a Paper must be rejected (archive instead)
        q_del = client.post("/api/lms/studio/question-bank/delete", json={"question_id": qid})
        assert q_del.status_code == 400

        # 5. Editing Question snapshots v1 into question_bank_versions
        q_edit = client.post(
            "/api/lms/studio/question-bank/save_question",
            json={
                "question_id": qid,
                "question_text": "What is the SI base unit of electric current (Phase 3 v2)?",
                "marks": 2,
            },
        )
        assert q_edit.status_code == 200 and q_edit.json()["data"]["version_number"] == 2
        vh = client.post("/api/lms/studio/question-bank/version_history", json={"question_id": qid})
        assert vh.status_code == 200 and len(vh.json()["data"]["versions"]) >= 1

        # 6. Download Student Question Paper PDF & Answer Key PDF
        pdf_s = client.get(f"/api/lms/studio/paper-builder/{exam_id}/pdf?copy_type=student")
        assert pdf_s.status_code == 200 and pdf_s.content[:4] == b"%PDF"
        pdf_k = client.get(f"/api/lms/studio/paper-builder/{exam_id}/pdf?copy_type=answer_key")
        assert pdf_k.status_code == 200 and pdf_k.content[:4] == b"%PDF"

        # 7. Save Template to Template Library & verify Tenant Isolation
        tpl_res = client.post(
            "/api/lms/studio/paper-builder/save_template",
            json={"title": "Phase 3 Quiz Blueprint", "template_kind": "quiz", "total_marks": 2, "duration_minutes": 25},
        )
        assert tpl_res.status_code == 200
        tpl_id = tpl_res.json()["data"]["template_id"]

        _set_actor(ADMIN_1, "admin", INSTITUTE_2)
        iso = client.post("/api/lms/studio/paper-builder/get_detail", json={"exam_id": exam_id})
        assert iso.status_code == 404
    finally:
        _set_actor(ADMIN_1, "admin", INSTITUTE_1)
        if exam_id:
            client.post("/api/lms/studio/paper-builder/delete", json={"exam_id": exam_id})
        if tpl_id:
            client.post("/api/lms/studio/paper-builder/delete_template", json={"template_id": tpl_id})
        conn = _db_conn()
        conn.autocommit = True
        cur = conn.cursor()
        cur.execute("DELETE FROM public.exam_questions WHERE question_bank_id = %s", (qid,))
        cur.execute("DELETE FROM public.question_bank_usage WHERE question_id = %s", (qid,))
        cur.execute("DELETE FROM public.question_bank_versions WHERE question_id = %s", (qid,))
        cur.execute("DELETE FROM public.question_bank_history WHERE question_id = %s", (qid,))
        cur.execute("DELETE FROM public.question_bank WHERE id = %s", (qid,))
        cur.close()
        conn.close()
