"""
Post-Exam Review, Analytics, Topic Mastery, Learning Resources, Study Plan,
Practice Quiz & Grounded AI Study Assistant API Router.
"""

from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.responses import StreamingResponse
from pydantic import BaseModel

from app.middleware.auth import get_current_user, require_exam_access, require_institute_id, require_module_rbac
from app.services.exam_review_service import (
    _normalize_option_list,
    _resolve_option_display,
    _safe_json,
    answer_study_assistant_message,
    build_exam_review_payload,
    evaluate_question_response,
    generate_review_pdf_bytes,
    get_or_generate_study_plan,
    query_topic_learning_resources,
)
from app.services.xp_engine import award_xp_event, exec_sql

router = APIRouter(
    dependencies=[
        Depends(
            require_module_rbac(
                read_keys=(
                    "exam_system.screen.review.view",
                    "exam_system.screen.list.view",
                    "academic_teacher_portal.screen.exams.view",
                    "academic_student_portal.screen.exams.view",
                ),
                create_keys=(
                    "exam_system.screen.review.view",
                    "exam_system.screen.evaluate.create",
                    "academic_teacher_portal.screen.exams.create",
                    "academic_student_portal.screen.exams.view",
                ),
                update_keys=(
                    "exam_system.screen.review.view",
                    "exam_system.screen.evaluate.update",
                    "academic_teacher_portal.screen.exams.update",
                    "academic_student_portal.screen.exams.view",
                ),
                delete_keys=(
                    "exam_system.screen.review.view",
                    "exam_system.screen.evaluate.delete",
                    "academic_teacher_portal.screen.exams.delete",
                    "academic_student_portal.screen.exams.view",
                ),
            )
        )
    ]
)


def _validate_uuid(val: str, label: str = "ID") -> str:
    try:
        return str(uuid.UUID(str(val)))
    except Exception:
        raise HTTPException(status_code=404, detail=f"{label} not found")


def _is_staff(user: Dict[str, Any]) -> bool:
    from app.services.rbac_service import has_permission
    return bool(user.get("is_system_root")) or has_permission(
        user,
        "exam_system.screen.evaluate.view",
        "exam_system.screen.review.view",
        "exam_system.screen.monitor.view",
        "academic_teacher_portal.feature.evaluate",
    )


async def _notify_user(institute_id: str, user_id: str, title: str, message: str, ref_id: Optional[str] = None, ref_type: str = "exam_review") -> None:
    try:
        await exec_sql(
            """
            INSERT INTO public.notifications (id, institute_id, user_id, title, body, message, type, category, reference_id, reference_type, is_read, priority)
            VALUES (%s::uuid, %s::uuid, %s::uuid, %s, %s, %s, 'info', 'Examinations', %s::uuid, %s, FALSE, 'normal');
            """,
            (str(uuid.uuid4()), institute_id, user_id, title, message, message, ref_id, ref_type),
            fetch=False,
        )
    except Exception:
        pass


# ============================================================================
# 1. FULL EXAM REVIEW & POLICY MANAGEMENT
# ============================================================================

@router.get("/{exam_id}/review")
async def get_exam_review(
    exam_id: str,
    student_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    exam_uuid = _validate_uuid(exam_id, "Examination")
    if student_id:
        student_id = _validate_uuid(student_id, "Student")
    try:
        payload = await build_exam_review_payload(
            exam_id=exam_uuid,
            institute_id=str(institute_id),
            actor_id=str(user["id"]),
            actor_role=str(user.get("role") or "student"),
            target_student_id=student_id,
        )
        return {"success": True, "data": payload}
    except PermissionError as pe:
        raise HTTPException(status_code=403, detail=str(pe))
    except ValueError as ve:
        raise HTTPException(status_code=404, detail=str(ve))
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to load exam review: {e}")


class ReviewPolicyUpdateRequest(BaseModel):
    review_policy: str
    review_visibility_config: Optional[Dict[str, Any]] = None
    publish_now: Optional[bool] = None
    unpublish: Optional[bool] = None
    review_expires_at: Optional[str] = None


@router.get("/{exam_id}/review/policy")
async def get_exam_review_policy(
    exam_id: str,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id),
):
    exam_uuid = _validate_uuid(exam_id, "Examination")
    rows = await exec_sql(
        """
        SELECT id, title, review_policy, review_published_at, review_expires_at, review_visibility_config, status, start_time, end_time
        FROM public.exams WHERE id = %s::uuid AND institute_id = %s::uuid LIMIT 1;
        """,
        (exam_uuid, str(institute_id)),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Examination not found")
    r = rows[0]
    return {
        "success": True,
        "data": {
            "exam_id": str(r["id"]),
            "title": r["title"],
            "review_policy": r.get("review_policy") or "after_window_closes",
            "review_published_at": r["review_published_at"].isoformat() if hasattr(r.get("review_published_at"), "isoformat") else r.get("review_published_at"),
            "review_expires_at": r["review_expires_at"].isoformat() if hasattr(r.get("review_expires_at"), "isoformat") else r.get("review_expires_at"),
            "review_visibility_config": _safe_json(r.get("review_visibility_config"), {}),
        },
    }


@router.put("/{exam_id}/review/policy")
async def update_exam_review_policy(
    exam_id: str,
    body: ReviewPolicyUpdateRequest,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id),
):
    exam_uuid = _validate_uuid(exam_id, "Examination")
    allowed_policies = ("immediate", "after_window_closes", "after_evaluation", "after_teacher_approval", "restricted")
    policy = body.review_policy.lower().strip()
    if policy not in allowed_policies:
        raise HTTPException(status_code=400, detail=f"Invalid review_policy. Allowed: {allowed_policies}")

    now_iso = datetime.now(timezone.utc).isoformat()
    pub_clause = ""
    params: List[Any] = [policy]
    if body.review_visibility_config is not None:
        pub_clause += ", review_visibility_config = %s::jsonb"
        params.append(json.dumps(body.review_visibility_config))
    if body.publish_now:
        pub_clause += ", review_published_at = %s::timestamptz"
        params.append(now_iso)
    elif body.unpublish:
        pub_clause += ", review_published_at = NULL"
    if body.review_expires_at is not None:
        pub_clause += ", review_expires_at = NULLIF(%s, '')::timestamptz"
        params.append(body.review_expires_at)

    params.extend([str(user["id"]), exam_uuid, str(institute_id)])
    rows = await exec_sql(
        f"""
        UPDATE public.exams
        SET review_policy = %s {pub_clause}, updated_by = %s::uuid, updated_at = now()
        WHERE id = %s::uuid AND institute_id = %s::uuid
        RETURNING id, title, review_policy, review_published_at, review_expires_at, review_visibility_config;
        """,
        tuple(params),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Examination not found")

    if body.publish_now:
        subs = await exec_sql(
            "SELECT DISTINCT student_id FROM public.exam_submissions WHERE exam_id = %s::uuid AND institute_id = %s::uuid;",
            (exam_uuid, str(institute_id)),
        )
        for s in subs:
            await _notify_user(
                str(institute_id),
                str(s["student_id"]),
                "Exam Review Published",
                f"Detailed answer review is now available for {rows[0]['title']}.",
                ref_id=exam_uuid,
            )

    r = rows[0]
    return {
        "success": True,
        "data": {
            "exam_id": str(r["id"]),
            "review_policy": r["review_policy"],
            "review_published_at": r["review_published_at"].isoformat() if hasattr(r.get("review_published_at"), "isoformat") else r.get("review_published_at"),
            "review_visibility_config": _safe_json(r.get("review_visibility_config"), {}),
        },
    }


# ============================================================================
# 2. LEARNING RESOURCES & PROGRESS TRACKING
# ============================================================================

@router.get("/{exam_id}/review/resources")
async def get_review_learning_resources(
    exam_id: str,
    topic_name: Optional[str] = Query(None),
    resource_type: Optional[str] = Query(None),
    difficulty: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    bookmarked_only: bool = Query(False),
    search: Optional[str] = Query(None),
    topic_accuracy_pct: Optional[float] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    exam_uuid = _validate_uuid(exam_id, "Examination")
    ex_rows = await exec_sql(
        """
        SELECT COALESCE(NULLIF(BTRIM(e.subject_name), ''), s.name, asub.name, 'General') AS subject_name
        FROM public.exams e
        LEFT JOIN public.subjects s ON s.id = e.subject_id
        LEFT JOIN public.academic_subjects asub ON asub.id = e.subject_id
        WHERE e.id = %s::uuid AND e.institute_id = %s::uuid LIMIT 1;
        """,
        (exam_uuid, str(institute_id)),
    )
    if not ex_rows:
        raise HTTPException(status_code=404, detail="Examination not found")
    subj = ex_rows[0]["subject_name"]

    res = await query_topic_learning_resources(
        institute_id=str(institute_id),
        student_id=str(user["id"]),
        subject_name=subj,
        topic_name=topic_name,
        resource_type=resource_type,
        difficulty=difficulty,
        status_filter=status,
        bookmarked_only=bookmarked_only,
        search=search,
        topic_accuracy_pct=topic_accuracy_pct,
    )
    return {"success": True, "data": res}


class ResourceProgressRequest(BaseModel):
    resource_source: str
    resource_id: str
    topic_name: Optional[str] = None
    subject_name: Optional[str] = None
    status: str = "in_progress"
    progress_pct: float = 0.0
    playback_position_sec: int = 0
    time_spent_sec: int = 0


@router.post("/review/resources/progress")
async def upsert_resource_progress(
    body: ResourceProgressRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    uid = str(user["id"])
    sid = str(institute_id)
    is_done = body.status == "completed" or body.progress_pct >= 100
    final_status = "completed" if is_done else body.status
    final_pct = 100.0 if is_done else min(100.0, max(0.0, body.progress_pct))

    rows = await exec_sql(
        """
        INSERT INTO public.student_resource_progress
            (id, institute_id, student_id, resource_source, resource_id, topic_name, subject_name,
             status, progress_pct, playback_position_sec, time_spent_sec, started_at, completed_at, created_by, updated_by)
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s, %s, %s, now(),
                CASE WHEN %s THEN now() ELSE NULL END, %s::uuid, %s::uuid)
        ON CONFLICT (institute_id, student_id, resource_source, resource_id) DO UPDATE
        SET status = EXCLUDED.status,
            progress_pct = GREATEST(public.student_resource_progress.progress_pct, EXCLUDED.progress_pct),
            playback_position_sec = EXCLUDED.playback_position_sec,
            time_spent_sec = public.student_resource_progress.time_spent_sec + GREATEST(0, EXCLUDED.time_spent_sec),
            completed_at = COALESCE(public.student_resource_progress.completed_at, EXCLUDED.completed_at),
            updated_by = EXCLUDED.updated_by,
            updated_at = now()
        RETURNING *;
        """,
        (
            str(uuid.uuid4()), sid, uid, body.resource_source, body.resource_id,
            body.topic_name, body.subject_name, final_status, final_pct,
            body.playback_position_sec, body.time_spent_sec, is_done, uid, uid,
        ),
    )

    # Sync LMS course_topic completion if source is course_topic
    if body.resource_source == "course_topic" and is_done:
        try:
            topic_uuid = str(uuid.UUID(body.resource_id))
            await exec_sql(
                """
                INSERT INTO public.student_topic_progress (id, institute_id, student_id, topic_id, completed, created_by, updated_by)
                VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, TRUE, %s::uuid, %s::uuid)
                ON CONFLICT DO NOTHING;
                """,
                (str(uuid.uuid4()), sid, uid, topic_uuid, uid, uid),
                fetch=False,
            )
        except Exception:
            pass

    return {"success": True, "data": rows[0] if rows else {}}


# ============================================================================
# 3. BOOKMARKS & PERSONAL REVISION NOTES (STUDENT-SCOPED)
# ============================================================================

class BookmarkToggleRequest(BaseModel):
    item_type: str  # 'question', 'topic', 'resource'
    item_id: str
    exam_id: Optional[str] = None
    title: Optional[str] = None
    metadata: Optional[Dict[str, Any]] = None


@router.get("/review/bookmarks")
async def list_student_bookmarks(
    item_type: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    rows = await exec_sql(
        """
        SELECT id, item_type, item_id, exam_id, title, metadata, created_at
        FROM public.student_learning_bookmarks
        WHERE institute_id = %s::uuid AND student_id = %s::uuid
          AND (%s IS NULL OR item_type = %s)
        ORDER BY created_at DESC;
        """,
        (str(institute_id), str(user["id"]), item_type, item_type),
    )
    return {"success": True, "data": rows}


@router.post("/review/bookmarks/toggle")
async def toggle_student_bookmark(
    body: BookmarkToggleRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    uid = str(user["id"])
    sid = str(institute_id)
    existing = await exec_sql(
        """
        SELECT id FROM public.student_learning_bookmarks
        WHERE institute_id = %s::uuid AND student_id = %s::uuid AND item_type = %s AND item_id = %s
        LIMIT 1;
        """,
        (sid, uid, body.item_type, body.item_id),
    )
    if existing:
        await exec_sql("DELETE FROM public.student_learning_bookmarks WHERE id = %s::uuid;", (str(existing[0]["id"]),), fetch=False)
        return {"success": True, "bookmarked": False}

    exam_uuid = _validate_uuid(body.exam_id, "Examination") if body.exam_id else None
    await exec_sql(
        """
        INSERT INTO public.student_learning_bookmarks (id, institute_id, student_id, item_type, item_id, exam_id, title, metadata, created_by, updated_by)
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s, %s, %s::uuid, %s, %s::jsonb, %s::uuid, %s::uuid);
        """,
        (str(uuid.uuid4()), sid, uid, body.item_type, body.item_id, exam_uuid, body.title, json.dumps(body.metadata or {}), uid, uid),
        fetch=False,
    )
    return {"success": True, "bookmarked": True}


class NoteCreateRequest(BaseModel):
    exam_id: Optional[str] = None
    question_id: Optional[str] = None
    topic_name: Optional[str] = None
    resource_id: Optional[str] = None
    title: Optional[str] = None
    note_text: str
    collection_name: str = "General Revision"


@router.get("/review/notes")
async def list_student_notes(
    exam_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    exam_uuid = _validate_uuid(exam_id, "Examination") if exam_id else None
    rows = await exec_sql(
        """
        SELECT id, exam_id, question_id, topic_name, resource_id, title, note_text, collection_name, created_at, updated_at
        FROM public.student_learning_notes
        WHERE institute_id = %s::uuid AND student_id = %s::uuid AND deleted_at IS NULL
          AND (%s IS NULL OR exam_id = %s::uuid)
          AND (%s IS NULL OR note_text ILIKE '%%' || %s || '%%' OR COALESCE(title,'') ILIKE '%%' || %s || '%%' OR COALESCE(topic_name,'') ILIKE '%%' || %s || '%%')
        ORDER BY updated_at DESC;
        """,
        (str(institute_id), str(user["id"]), exam_uuid, exam_uuid, search, search, search, search),
    )
    return {"success": True, "data": rows}


@router.post("/review/notes")
async def create_student_note(
    body: NoteCreateRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    if not body.note_text.strip():
        raise HTTPException(status_code=400, detail="Note text cannot be empty")
    uid = str(user["id"])
    sid = str(institute_id)
    exam_uuid = _validate_uuid(body.exam_id, "Examination") if body.exam_id else None
    q_uuid = _validate_uuid(body.question_id, "Question") if body.question_id else None
    rows = await exec_sql(
        """
        INSERT INTO public.student_learning_notes
            (id, institute_id, student_id, exam_id, question_id, topic_name, resource_id, title, note_text, collection_name, created_by, updated_by)
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s::uuid, %s::uuid)
        RETURNING *;
        """,
        (str(uuid.uuid4()), sid, uid, exam_uuid, q_uuid, body.topic_name, body.resource_id, body.title, body.note_text.strip(), body.collection_name, uid, uid),
    )
    return {"success": True, "data": rows[0]}


@router.put("/review/notes/{note_id}")
async def update_student_note(
    note_id: str,
    body: NoteCreateRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    nid = _validate_uuid(note_id, "Note")
    rows = await exec_sql(
        """
        UPDATE public.student_learning_notes
        SET title = COALESCE(%s, title), note_text = %s, collection_name = %s, updated_by = %s::uuid, updated_at = now()
        WHERE id = %s::uuid AND institute_id = %s::uuid AND student_id = %s::uuid AND deleted_at IS NULL
        RETURNING *;
        """,
        (body.title, body.note_text.strip(), body.collection_name, str(user["id"]), nid, str(institute_id), str(user["id"])),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Note not found")
    return {"success": True, "data": rows[0]}


@router.delete("/review/notes/{note_id}")
async def delete_student_note(
    note_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    nid = _validate_uuid(note_id, "Note")
    rows = await exec_sql(
        """
        UPDATE public.student_learning_notes
        SET deleted_at = now(), updated_by = %s::uuid
        WHERE id = %s::uuid AND institute_id = %s::uuid AND student_id = %s::uuid AND deleted_at IS NULL
        RETURNING id;
        """,
        (str(user["id"]), nid, str(institute_id), str(user["id"])),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Note not found")
    return {"success": True}


# ============================================================================
# 4. QUESTION ISSUE / COMPLAINT WORKFLOW
# ============================================================================

class QuestionIssueRequest(BaseModel):
    question_id: str
    issue_type: str = "incorrect_answer_key"
    description: str


@router.post("/{exam_id}/review/report-issue")
async def report_question_issue(
    exam_id: str,
    body: QuestionIssueRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    if not body.description.strip():
        raise HTTPException(status_code=400, detail="Please describe the issue")
    exam_uuid = _validate_uuid(exam_id, "Examination")
    q_uuid = _validate_uuid(body.question_id, "Question")
    uid = str(user["id"])
    sid = str(institute_id)

    q_rows = await exec_sql(
        "SELECT id, question_bank_id FROM public.exam_questions WHERE id = %s::uuid AND exam_id = %s::uuid LIMIT 1;",
        (q_uuid, exam_uuid),
    )
    if not q_rows:
        raise HTTPException(status_code=404, detail="Question not found in this examination")

    sub_rows = await exec_sql(
        "SELECT id FROM public.exam_submissions WHERE exam_id = %s::uuid AND student_id = %s::uuid LIMIT 1;",
        (exam_uuid, uid),
    )
    sub_id = str(sub_rows[0]["id"]) if sub_rows else None

    rows = await exec_sql(
        """
        INSERT INTO public.exam_question_issue_reports
            (id, institute_id, exam_id, submission_id, question_id, question_bank_id, student_id, issue_type, description, status, created_by, updated_by)
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s, 'open', %s::uuid, %s::uuid)
        RETURNING *;
        """,
        (
            str(uuid.uuid4()), sid, exam_uuid, sub_id, q_uuid,
            str(q_rows[0]["question_bank_id"]) if q_rows[0].get("question_bank_id") else None,
            uid, body.issue_type, body.description.strip(), uid, uid,
        ),
    )

    # Notify exam teacher if assigned
    ex_rows = await exec_sql("SELECT title, teacher_id FROM public.exams WHERE id = %s::uuid LIMIT 1;", (exam_uuid,))
    if ex_rows and ex_rows[0].get("teacher_id"):
        await _notify_user(
            sid,
            str(ex_rows[0]["teacher_id"]),
            "Question Issue Reported",
            f"A student reported a '{body.issue_type.replace('_', ' ')}' issue in {ex_rows[0]['title']}.",
            ref_id=exam_uuid,
            ref_type="question_issue",
        )

    return {"success": True, "data": rows[0]}


@router.get("/{exam_id}/review/issue-reports")
async def list_question_issue_reports(
    exam_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    exam_uuid = _validate_uuid(exam_id, "Examination")
    staff = _is_staff(user)
    rows = await exec_sql(
        """
        SELECT r.*, eq.order_number, eq.question_text,
               COALESCE(p.full_name, p.email, 'Student') AS student_name
        FROM public.exam_question_issue_reports r
        JOIN public.exam_questions eq ON eq.id = r.question_id
        LEFT JOIN public.profiles p ON p.id = r.student_id
        WHERE r.institute_id = %s::uuid AND r.exam_id = %s::uuid AND r.deleted_at IS NULL
          AND (%s = TRUE OR r.student_id = %s::uuid)
        ORDER BY r.created_at DESC;
        """,
        (str(institute_id), exam_uuid, staff, str(user["id"])),
    )
    return {"success": True, "data": rows}


class ResolveIssueRequest(BaseModel):
    status: str  # 'under_review', 'resolved', 'dismissed'
    resolution_notes: Optional[str] = None


@router.put("/review/issue-reports/{report_id}")
async def resolve_question_issue_report(
    report_id: str,
    body: ResolveIssueRequest,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id),
):
    rid = _validate_uuid(report_id, "Report")
    rows = await exec_sql(
        """
        UPDATE public.exam_question_issue_reports
        SET status = %s, resolution_notes = %s, resolved_by = %s::uuid,
            resolved_at = CASE WHEN %s IN ('resolved','dismissed') THEN now() ELSE resolved_at END,
            updated_by = %s::uuid, updated_at = now()
        WHERE id = %s::uuid AND institute_id = %s::uuid AND deleted_at IS NULL
        RETURNING *;
        """,
        (body.status, body.resolution_notes, str(user["id"]), body.status, str(user["id"]), rid, str(institute_id)),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Issue report not found")

    rep = rows[0]
    await _notify_user(
        str(institute_id),
        str(rep["student_id"]),
        "Question Complaint Updated",
        f"Your reported question issue was marked '{body.status.replace('_', ' ').title()}'. {body.resolution_notes or ''}".strip(),
        ref_id=str(rep["exam_id"]),
        ref_type="question_issue_resolved",
    )
    return {"success": True, "data": rep}


# ============================================================================
# 5. PERSONALIZED STUDY PLAN CRUD & GENERATION
# ============================================================================

@router.get("/{exam_id}/review/study-plan")
async def get_exam_study_plan(
    exam_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    exam_uuid = _validate_uuid(exam_id, "Examination")
    try:
        review = await build_exam_review_payload(exam_uuid, str(institute_id), str(user["id"]), str(user.get("role") or "student"))
    except PermissionError as pe:
        raise HTTPException(status_code=403, detail=str(pe))
    except ValueError as ve:
        raise HTTPException(status_code=404, detail=str(ve))
    plan = await get_or_generate_study_plan(
        institute_id=str(institute_id),
        student_id=review["student"]["id"],
        exam_id=exam_uuid,
        subject_name=review["exam"]["subject_name"],
        topics=review.get("topics") or [],
        force_regenerate=False,
    )
    return {"success": True, "data": plan}


@router.post("/{exam_id}/review/study-plan/generate")
async def regenerate_exam_study_plan(
    exam_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    exam_uuid = _validate_uuid(exam_id, "Examination")
    try:
        review = await build_exam_review_payload(exam_uuid, str(institute_id), str(user["id"]), str(user.get("role") or "student"))
    except PermissionError as pe:
        raise HTTPException(status_code=403, detail=str(pe))
    except ValueError as ve:
        raise HTTPException(status_code=404, detail=str(ve))
    plan = await get_or_generate_study_plan(
        institute_id=str(institute_id),
        student_id=review["student"]["id"],
        exam_id=exam_uuid,
        subject_name=review["exam"]["subject_name"],
        topics=review.get("topics") or [],
        force_regenerate=True,
    )
    return {"success": True, "data": plan}


class StudyPlanTaskCreateRequest(BaseModel):
    title: str
    resource_type: str = "notes"
    topic_name: Optional[str] = None
    estimated_minutes: int = 15
    priority: str = "medium"
    due_date: Optional[str] = None


@router.post("/{exam_id}/review/study-plan/tasks")
async def add_study_plan_task(
    exam_id: str,
    body: StudyPlanTaskCreateRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    if not body.title.strip():
        raise HTTPException(status_code=400, detail="Task title is required")
    exam_uuid = _validate_uuid(exam_id, "Examination")
    uid = str(user["id"])
    sid = str(institute_id)
    plan_rows = await exec_sql(
        "SELECT id FROM public.student_study_plans WHERE institute_id = %s::uuid AND student_id = %s::uuid AND exam_id = %s::uuid AND deleted_at IS NULL LIMIT 1;",
        (sid, uid, exam_uuid),
    )
    if not plan_rows:
        raise HTTPException(status_code=404, detail="Study plan not initialized yet")
    plan_id = str(plan_rows[0]["id"])
    max_ord = await exec_sql("SELECT COALESCE(MAX(sort_order), 0) AS m FROM public.student_study_plan_tasks WHERE plan_id = %s::uuid AND deleted_at IS NULL;", (plan_id,))
    next_ord = int((max_ord[0]["m"] if max_ord else 0) or 0) + 1
    rows = await exec_sql(
        """
        INSERT INTO public.student_study_plan_tasks
            (id, institute_id, plan_id, student_id, title, resource_type, topic_name, estimated_minutes, priority, sort_order, status, due_date, is_personal, created_by, updated_by)
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s, 'pending', NULLIF(%s, '')::date, TRUE, %s::uuid, %s::uuid)
        RETURNING *;
        """,
        (str(uuid.uuid4()), sid, plan_id, uid, body.title.strip(), body.resource_type, body.topic_name, body.estimated_minutes, body.priority, next_ord, body.due_date or "", uid, uid),
    )
    return {"success": True, "data": rows[0]}


class StudyPlanTaskUpdateRequest(BaseModel):
    title: Optional[str] = None
    status: Optional[str] = None
    estimated_minutes: Optional[int] = None
    priority: Optional[str] = None
    due_date: Optional[str] = None


@router.put("/review/study-plan/tasks/{task_id}")
async def update_study_plan_task(
    task_id: str,
    body: StudyPlanTaskUpdateRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    tid = _validate_uuid(task_id, "Task")
    uid = str(user["id"])
    rows = await exec_sql(
        """
        UPDATE public.student_study_plan_tasks
        SET title = COALESCE(%s, title),
            status = COALESCE(%s, status),
            estimated_minutes = COALESCE(%s, estimated_minutes),
            priority = COALESCE(%s, priority),
            due_date = CASE WHEN %s IS NULL THEN due_date WHEN %s = '' THEN NULL ELSE %s::date END,
            completed_at = CASE WHEN %s = 'completed' THEN now() WHEN %s IN ('pending','in_progress') THEN NULL ELSE completed_at END,
            updated_by = %s::uuid,
            updated_at = now()
        WHERE id = %s::uuid AND institute_id = %s::uuid AND student_id = %s::uuid AND deleted_at IS NULL
        RETURNING *;
        """,
        (
            body.title, body.status, body.estimated_minutes, body.priority,
            body.due_date, body.due_date, body.due_date,
            body.status, body.status, uid, tid, str(institute_id), uid,
        ),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Study plan task not found")
    return {"success": True, "data": rows[0]}


@router.delete("/review/study-plan/tasks/{task_id}")
async def delete_study_plan_task(
    task_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    tid = _validate_uuid(task_id, "Task")
    rows = await exec_sql(
        """
        UPDATE public.student_study_plan_tasks
        SET deleted_at = now(), updated_by = %s::uuid
        WHERE id = %s::uuid AND institute_id = %s::uuid AND student_id = %s::uuid AND deleted_at IS NULL
        RETURNING id;
        """,
        (str(user["id"]), tid, str(institute_id), str(user["id"])),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Task not found")
    return {"success": True}


class StudyPlanReorderRequest(BaseModel):
    ordered_task_ids: List[str]


@router.post("/{exam_id}/review/study-plan/reorder")
async def reorder_study_plan_tasks(
    exam_id: str,
    body: StudyPlanReorderRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    uid = str(user["id"])
    sid = str(institute_id)
    for idx, tid_raw in enumerate(body.ordered_task_ids, 1):
        tid = _validate_uuid(tid_raw, "Task")
        await exec_sql(
            "UPDATE public.student_study_plan_tasks SET sort_order = %s, updated_at = now() WHERE id = %s::uuid AND institute_id = %s::uuid AND student_id = %s::uuid;",
            (idx, tid, sid, uid),
            fetch=False,
        )
    return {"success": True}


# ============================================================================
# 6. TOPIC PRACTICE QUIZ ENGINE (POWERED BY EXISTING QUESTION_BANK)
# ============================================================================

class PracticeQuizStartRequest(BaseModel):
    topic_name: str
    question_count: int = 5
    difficulty: str = "mixed"  # 'mixed', 'easy', 'moderate', 'difficult'
    mode: str = "topic_practice"  # 'topic_practice', 'incorrect_only', 'unseen'


@router.post("/{exam_id}/review/practice/start")
async def start_topic_practice_quiz(
    exam_id: str,
    body: PracticeQuizStartRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    exam_uuid = _validate_uuid(exam_id, "Examination")
    uid = str(user["id"])
    sid = str(institute_id)
    limit_n = max(1, min(30, int(body.question_count or 5)))

    ex_rows = await exec_sql(
        """
        SELECT COALESCE(NULLIF(BTRIM(e.subject_name), ''), s.name, asub.name, 'General') AS subject_name
        FROM public.exams e
        LEFT JOIN public.subjects s ON s.id = e.subject_id
        LEFT JOIN public.academic_subjects asub ON asub.id = e.subject_id
        WHERE e.id = %s::uuid AND e.institute_id = %s::uuid LIMIT 1;
        """,
        (exam_uuid, sid),
    )
    if not ex_rows:
        raise HTTPException(status_code=404, detail="Examination not found")
    subj_name = ex_rows[0]["subject_name"]

    # Exclude questions from active/ongoing restricted exams in the same institute to prevent leakage!
    diff_filter = ""
    diff_val = body.difficulty.lower().strip()
    if diff_val in ("easy", "basic"):
        diff_filter = "AND LOWER(COALESCE(qb.difficulty, '')) IN ('easy','basic')"
    elif diff_val in ("moderate", "medium", "intermediate"):
        diff_filter = "AND LOWER(COALESCE(qb.difficulty, '')) IN ('medium','moderate','intermediate')"
    elif diff_val in ("difficult", "hard", "advanced"):
        diff_filter = "AND LOWER(COALESCE(qb.difficulty, '')) IN ('hard','difficult','advanced')"

    t_kw = body.topic_name.strip().lower()
    s_kw = subj_name.strip().lower()
    qb_rows = await exec_sql(
        f"""
        SELECT qb.*
        FROM public.question_bank qb
        LEFT JOIN public.subjects s ON s.id = qb.subject_id
        LEFT JOIN public.academic_subjects asub ON asub.id = qb.subject_id
        WHERE qb.institute_id = %s::uuid
          AND qb.deleted_at IS NULL
          AND COALESCE(qb.is_active, TRUE) = TRUE
          AND COALESCE(qb.status, 'approved') <> 'rejected'
          {diff_filter}
          AND (
              LOWER(COALESCE(qb.topic, '')) LIKE '%%' || %s || '%%'
              OR LOWER(COALESCE(qb.chapter, '')) LIKE '%%' || %s || '%%'
              OR LOWER(COALESCE(s.name, asub.name, '')) LIKE '%%' || %s || '%%'
          )
          AND qb.id NOT IN (
              SELECT eq.question_bank_id
              FROM public.exam_questions eq
              JOIN public.exams ex ON ex.id = eq.exam_id
              WHERE eq.question_bank_id IS NOT NULL
                AND ex.institute_id = %s::uuid
                AND ex.status IN ('scheduled', 'ongoing', 'in_progress')
                AND ex.id <> %s::uuid
          )
        ORDER BY RANDOM()
        LIMIT %s;
        """,
        (sid, t_kw, t_kw, s_kw, sid, exam_uuid, limit_n),
    )

    if not qb_rows:
        raise HTTPException(
            status_code=404,
            detail=f"No eligible practice questions available in Question Bank for '{body.topic_name}'.",
        )

    snapshot_qs = []
    q_ids = []
    for idx, q in enumerate(qb_rows, 1):
        qid = str(q["id"])
        q_ids.append(qid)
        snapshot_qs.append({
            "id": qid,
            "number": idx,
            "question_text": q.get("question_text") or "",
            "question_type": str(q.get("question_type") or "mcq").lower(),
            "options": _normalize_option_list(q.get("options")),
            "marks": int(q.get("marks") or 1),
            "difficulty": q.get("difficulty") or "Moderate",
            "topic": q.get("topic") or q.get("chapter") or body.topic_name,
            "correct_answer": q.get("correct_answer"),
            "explanation": q.get("explanation") or "",
        })

    # Strip answer key & explanation before returning active attempt to client
    client_qs = [
        {k: v for k, v in sq.items() if k not in ("correct_answer", "explanation")}
        for sq in snapshot_qs
    ]

    attempt_id = str(uuid.uuid4())
    await exec_sql(
        """
        INSERT INTO public.student_topic_practice_attempts
            (id, institute_id, student_id, source_exam_id, subject_name, topic_name, difficulty, mode,
             question_ids, questions_snapshot, max_marks, status, created_by, updated_by)
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, %s::jsonb, %s::jsonb, %s, 'in_progress', %s::uuid, %s::uuid);
        """,
        (
            attempt_id, sid, uid, exam_uuid, subj_name, body.topic_name, body.difficulty, body.mode,
            json.dumps(q_ids), json.dumps(snapshot_qs),
            sum(float(sq["marks"]) for sq in snapshot_qs), uid, uid,
        ),
        fetch=False,
    )

    return {
        "success": True,
        "data": {
            "attempt_id": attempt_id,
            "topic_name": body.topic_name,
            "subject_name": subj_name,
            "questions": client_qs,
        },
    }


class PracticeQuizSubmitRequest(BaseModel):
    answers: Dict[str, Any]


@router.post("/review/practice/{attempt_id}/submit")
async def submit_topic_practice_quiz(
    attempt_id: str,
    body: PracticeQuizSubmitRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    aid = _validate_uuid(attempt_id, "Practice Attempt")
    uid = str(user["id"])
    sid = str(institute_id)

    rows = await exec_sql(
        "SELECT * FROM public.student_topic_practice_attempts WHERE id = %s::uuid AND institute_id = %s::uuid AND student_id = %s::uuid LIMIT 1;",
        (aid, sid, uid),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Practice attempt not found")
    att = rows[0]
    snapshot_qs = _safe_json(att.get("questions_snapshot"), [])

    total_score = 0.0
    max_marks = 0.0
    correct = 0
    incorrect = 0
    unanswered = 0
    review_items = []

    for sq in snapshot_qs:
        qid = str(sq["id"])
        cand = body.answers.get(qid)
        ev = evaluate_question_response(sq, cand, negative_marking_enabled=False)
        max_marks += float(ev["max_marks"])
        if ev["marks_obtained"] is not None:
            total_score += float(ev["marks_obtained"])
        if ev["status"] == "correct":
            correct += 1
        elif ev["status"] == "incorrect":
            incorrect += 1
        else:
            unanswered += 1
        opts = _normalize_option_list(sq.get("options"))
        review_items.append({
            **sq,
            "status": ev["status"],
            "marks_obtained": ev["marks_obtained"],
            "student_answer": cand,
            "student_answer_display": _resolve_option_display(cand, opts),
            "correct_answer_display": _resolve_option_display(sq.get("correct_answer"), opts),
        })

    total_qs = len(snapshot_qs)
    acc_pct = round((correct / total_qs) * 100.0, 1) if total_qs > 0 else 0.0

    await exec_sql(
        """
        UPDATE public.student_topic_practice_attempts
        SET answers = %s::jsonb, evaluation_details = %s::jsonb,
            score = %s, max_marks = %s, correct_count = %s, incorrect_count = %s, unanswered_count = %s,
            accuracy_pct = %s, status = 'completed', completed_at = now(), updated_by = %s::uuid, updated_at = now()
        WHERE id = %s::uuid;
        """,
        (json.dumps(body.answers), json.dumps(review_items), total_score, max_marks, correct, incorrect, unanswered, acc_pct, uid, aid),
        fetch=False,
    )

    # Award genuine XP through existing xp_engine only upon quiz completion with >= 1 correct answer
    if correct > 0:
        try:
            await award_xp_event(
                institute_id=sid,
                user_id=uid,
                activity_code="TOPIC_PRACTICE_QUIZ",
                xp_delta=max(5, correct * 2),
                reference_id=aid,
                description=f"Completed topic practice in {att['topic_name']} ({acc_pct}%)",
            )
        except Exception:
            pass

    return {
        "success": True,
        "data": {
            "attempt_id": aid,
            "topic_name": att["topic_name"],
            "score": total_score,
            "max_marks": max_marks,
            "correct_count": correct,
            "incorrect_count": incorrect,
            "unanswered_count": unanswered,
            "accuracy_pct": acc_pct,
            "review_items": review_items,
        },
    }


# ============================================================================
# 7. AI STUDY ASSISTANT (EXAM & TOPIC SCOPED)
# ============================================================================

@router.get("/{exam_id}/review/ai/history")
async def get_study_assistant_history(
    exam_id: str,
    topic_name: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    exam_uuid = _validate_uuid(exam_id, "Examination")
    uid = str(user["id"])
    sid = str(institute_id)
    conv_rows = await exec_sql(
        """
        SELECT id FROM public.study_assistant_conversations
        WHERE institute_id = %s::uuid AND student_id = %s::uuid AND exam_id = %s::uuid AND deleted_at IS NULL
        ORDER BY updated_at DESC LIMIT 1;
        """,
        (sid, uid, exam_uuid),
    )
    if not conv_rows:
        return {"success": True, "data": {"conversation_id": None, "messages": []}}
    conv_id = str(conv_rows[0]["id"])
    msgs = await exec_sql(
        """
        SELECT id, role, content, topic_name, suggestions, feedback, created_at
        FROM public.study_assistant_messages
        WHERE conversation_id = %s::uuid AND student_id = %s::uuid
        ORDER BY created_at ASC;
        """,
        (conv_id, uid),
    )
    return {"success": True, "data": {"conversation_id": conv_id, "messages": msgs}}


class StudyAssistantChatRequest(BaseModel):
    message: str
    topic_name: Optional[str] = None


@router.post("/{exam_id}/review/ai/chat")
async def chat_with_study_assistant(
    exam_id: str,
    body: StudyAssistantChatRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    if not body.message.strip():
        raise HTTPException(status_code=400, detail="Message cannot be empty")
    exam_uuid = _validate_uuid(exam_id, "Examination")
    uid = str(user["id"])
    sid = str(institute_id)

    review_payload = await build_exam_review_payload(
        exam_id=exam_uuid,
        institute_id=sid,
        actor_id=uid,
        actor_role=str(user.get("role") or "student"),
    )

    conv_rows = await exec_sql(
        """
        SELECT id FROM public.study_assistant_conversations
        WHERE institute_id = %s::uuid AND student_id = %s::uuid AND exam_id = %s::uuid AND deleted_at IS NULL
        ORDER BY updated_at DESC LIMIT 1;
        """,
        (sid, uid, exam_uuid),
    )
    if conv_rows:
        conv_id = str(conv_rows[0]["id"])
    else:
        conv_id = str(uuid.uuid4())
        await exec_sql(
            """
            INSERT INTO public.study_assistant_conversations (id, institute_id, student_id, exam_id, topic_name, title, created_by, updated_by)
            VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s, %s::uuid, %s::uuid);
            """,
            (conv_id, sid, uid, exam_uuid, body.topic_name, f"Study Tutor — {review_payload['exam']['title']}", uid, uid),
            fetch=False,
        )

    user_msg_id = str(uuid.uuid4())
    await exec_sql(
        """
        INSERT INTO public.study_assistant_messages (id, institute_id, conversation_id, student_id, role, content, topic_name)
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, 'user', %s, %s);
        """,
        (user_msg_id, sid, conv_id, uid, body.message.strip(), body.topic_name),
        fetch=False,
    )

    ai_reply, suggestions = await answer_study_assistant_message(
        institute_id=sid,
        student_id=uid,
        exam_id=exam_uuid,
        topic_name=body.topic_name,
        user_message=body.message.strip(),
        review_payload=review_payload,
    )

    ai_msg_id = str(uuid.uuid4())
    rows = await exec_sql(
        """
        INSERT INTO public.study_assistant_messages (id, institute_id, conversation_id, student_id, role, content, topic_name, suggestions)
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, 'assistant', %s, %s, %s::jsonb)
        RETURNING *;
        """,
        (ai_msg_id, sid, conv_id, uid, ai_reply, body.topic_name, json.dumps(suggestions)),
    )
    return {"success": True, "data": {"conversation_id": conv_id, "message": rows[0]}}


@router.delete("/{exam_id}/review/ai/history")
async def clear_study_assistant_history(
    exam_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    exam_uuid = _validate_uuid(exam_id, "Examination")
    await exec_sql(
        """
        UPDATE public.study_assistant_conversations
        SET deleted_at = now(), updated_by = %s::uuid
        WHERE institute_id = %s::uuid AND student_id = %s::uuid AND exam_id = %s::uuid AND deleted_at IS NULL;
        """,
        (str(user["id"]), str(institute_id), str(user["id"]), exam_uuid),
        fetch=False,
    )
    return {"success": True}


class AIFeedbackRequest(BaseModel):
    feedback: str  # 'helpful' | 'not_helpful'


@router.post("/review/ai/messages/{msg_id}/feedback")
async def submit_study_ai_feedback(
    msg_id: str,
    body: AIFeedbackRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    mid = _validate_uuid(msg_id, "Message")
    await exec_sql(
        """
        UPDATE public.study_assistant_messages
        SET feedback = %s
        WHERE id = %s::uuid AND institute_id = %s::uuid AND student_id = %s::uuid;
        """,
        (body.feedback, mid, str(institute_id), str(user["id"])),
        fetch=False,
    )
    return {"success": True}


# ============================================================================
# 8. AUTHORIZED REVIEW PDF EXPORT
# ============================================================================

@router.get("/{exam_id}/review/pdf")
async def download_exam_review_pdf(
    exam_id: str,
    student_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    exam_uuid = _validate_uuid(exam_id, "Examination")
    if student_id:
        student_id = _validate_uuid(student_id, "Student")
    try:
        payload = await build_exam_review_payload(
            exam_id=exam_uuid,
            institute_id=str(institute_id),
            actor_id=str(user["id"]),
            actor_role=str(user.get("role") or "student"),
            target_student_id=student_id,
        )
    except PermissionError as pe:
        raise HTTPException(status_code=403, detail=str(pe))
    except ValueError as ve:
        raise HTTPException(status_code=404, detail=str(ve))

    if not payload["review_access"].get("allow_download", True) and not payload["review_access"].get("is_staff_view"):
        raise HTTPException(status_code=403, detail="PDF download is disabled for this examination's review policy.")

    pdf_bytes = generate_review_pdf_bytes(payload)
    safe_title = "".join(c if c.isalnum() or c in "-_" else "_" for c in payload["exam"]["title"])[:40]
    return StreamingResponse(
        iter([pdf_bytes]),
        media_type="application/pdf",
        headers={"Content-Disposition": f'attachment; filename="Exam_Review_{safe_title}.pdf"'},
    )
