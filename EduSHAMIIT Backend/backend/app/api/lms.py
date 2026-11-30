"""
Enterprise Learning Management System (LMS) FastAPI Router.
Delegates all database persistence, filtering, progress computation,
anti-cheating validation, discussions/Q&A, authoring & teacher assignments
to PostgreSQL stored procedures (`public.fn_lms_*` in Migration 623)
and integrates natively with EduSHAMIIT XP, Examination, Lookup & Notification engines.
"""

from __future__ import annotations

import io
import json
import os
import re
import uuid
from typing import Any, Dict, List, Optional, Set

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, Response, UploadFile, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse, RedirectResponse
from pydantic import BaseModel, Field

from app.middleware.auth import get_current_user, require_school_id
from app.services.badge_rules import evaluate_and_update_student_badges
from app.services.bulk_spreadsheet import build_csv_bytes, build_xlsx_bytes, parse_tabular_bytes
from app.services.exam_review_service import evaluate_question_response
from app.services.lms_media_service import (
    generate_lms_audio_wav,
    generate_lms_image_png,
    generate_lms_pdf_bytes,
)
from app.services.xp_engine import award_xp_event, exec_sql

router = APIRouter()


# ---------------------------------------------------------------------------
# Real-time WebSocket Hub for Course Discussions, Q&A, Progress & Assignments
# ---------------------------------------------------------------------------
class _LmsRealtimeHub:
    def __init__(self) -> None:
        self._rooms: Dict[str, Set[WebSocket]] = {}

    async def connect(self, room_id: str, ws: WebSocket) -> None:
        await ws.accept()
        self._rooms.setdefault(room_id, set()).add(ws)

    def disconnect(self, room_id: str, ws: WebSocket) -> None:
        if room_id in self._rooms:
            self._rooms[room_id].discard(ws)

    async def broadcast(self, room_id: str, event: Dict[str, Any]) -> None:
        sockets = list(self._rooms.get(room_id, set()))
        for ws in sockets:
            try:
                await ws.send_json(event)
            except Exception:
                self.disconnect(room_id, ws)


lms_realtime_hub = _LmsRealtimeHub()


async def handle_lms_ws(websocket: WebSocket, course_id: str) -> None:
    await lms_realtime_hub.connect(course_id, websocket)
    try:
        while True:
            msg = await websocket.receive_text()
            if msg == "ping":
                await websocket.send_text("pong")
    except WebSocketDisconnect:
        lms_realtime_hub.disconnect(course_id, websocket)
    except Exception:
        lms_realtime_hub.disconnect(course_id, websocket)


# ---------------------------------------------------------------------------
# Helpers: Strict UUID Validation & Domain Exception Mapping
# ---------------------------------------------------------------------------
def _uuid_or_none(val: Optional[str], field: str = "ID") -> Optional[str]:
    if val is None or str(val).strip() == "":
        return None
    try:
        return str(uuid.UUID(str(val).strip()))
    except Exception:
        raise HTTPException(status_code=404, detail=f"{field} not found")


def _require_uuid(val: str, field: str = "ID") -> str:
    parsed = _uuid_or_none(val, field)
    if not parsed:
        raise HTTPException(status_code=404, detail=f"{field} not found")
    return parsed


def _is_staff(user: Dict[str, Any]) -> bool:
    role = str(user.get("role") or "student").lower()
    return role not in ("student", "parent", "candidate", "guest", "applicant")


async def _call_proc(sql: str, params: tuple = ()) -> Any:
    try:
        rows = await exec_sql(sql, params)
        if not rows:
            return {}
        return rows[0].get("res")
    except Exception as exc:
        msg = str(exc)
        if "ACCESS_DENIED:" in msg:
            raise HTTPException(status_code=403, detail=msg.split("ACCESS_DENIED:", 1)[1].strip().splitlines()[0])
        if "NOT_FOUND:" in msg:
            raise HTTPException(status_code=404, detail=msg.split("NOT_FOUND:", 1)[1].strip().splitlines()[0])
        if "CONFLICT:" in msg:
            raise HTTPException(status_code=409, detail=msg.split("CONFLICT:", 1)[1].strip().splitlines()[0])
        for prefix in (
            "COMPLETION_CRITERIA_NOT_MET:",
            "ELIGIBILITY_FAILED:",
            "VALIDATION_ERROR:",
            "PRECONDITION_FAILED:",
            "INVALID_INPUT:",
            "INVALID_ACTION:",
            "INVALID_REPORT_KIND:",
        ):
            if prefix in msg:
                raise HTTPException(status_code=400, detail=msg.split(prefix, 1)[1].strip().splitlines()[0])
        raise HTTPException(status_code=500, detail=f"LMS service error: {msg}")


async def _push_notification(
    school_id: str,
    user_id: str,
    title: str,
    message: str,
    ref_id: Optional[str] = None,
    ref_type: str = "lms",
) -> None:
    try:
        await exec_sql(
            "SELECT public.fn_lms_notify_user(%s::uuid, %s::uuid, %s, %s, %s::uuid, %s);",
            (school_id, user_id, title, message, ref_id, ref_type),
            fetch=False,
        )
    except Exception:
        try:
            await exec_sql(
                """
                INSERT INTO public.notifications (id, school_id, user_id, title, body, message, type, category, reference_id, reference_type, is_read, priority)
                VALUES (%s::uuid, %s::uuid, %s::uuid, %s, %s, %s, 'info', 'LMS', %s::uuid, %s, FALSE, 'normal');
                """,
                (str(uuid.uuid4()), school_id, user_id, title, message, message, ref_id, ref_type),
                fetch=False,
            )
        except Exception:
            pass


# ---------------------------------------------------------------------------
# 1. Context, Dynamic Filters & Discovery (General, Subject, Class-Section)
# ---------------------------------------------------------------------------
@router.get("/context")
async def get_lms_context(
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_get_student_context(%s::uuid, %s::uuid, %s) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student")),
    )
    return {"success": True, "data": data}


@router.get("/filters")
async def get_lms_filters(
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_get_filter_options(%s::uuid) AS res;",
        (school_id,),
    )
    return {"success": True, "data": data}


@router.get("/discover")
async def discover_lms_catalog(
    mode: str = Query("general"),
    content_tab: str = Query("all"),
    category: Optional[str] = Query(None),
    content_type: Optional[str] = Query(None),
    difficulty: Optional[str] = Query(None),
    language: Optional[str] = Query(None),
    subject_id: Optional[str] = Query(None),
    class_id: Optional[str] = Query(None),
    section_id: Optional[str] = Query(None),
    class_nav: str = Query("my_class"),
    my_learning_only: bool = Query(False),
    search: Optional[str] = Query(None),
    sort: str = Query("recently_added"),
    page: int = Query(1, ge=1),
    page_size: int = Query(12, ge=1, le=100),
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    sub_uuid = _uuid_or_none(subject_id, "Subject")
    cls_uuid = _uuid_or_none(class_id, "Class")
    sec_uuid = _uuid_or_none(section_id, "Section")
    data = await _call_proc(
        """
        SELECT public.fn_lms_discover_catalog(
            %s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s, %s,
            %s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s
        ) AS res;
        """,
        (
            school_id,
            str(user["id"]),
            str(user.get("role") or "student"),
            mode,
            content_tab,
            category,
            content_type,
            difficulty,
            language,
            sub_uuid,
            cls_uuid,
            sec_uuid,
            class_nav,
            my_learning_only,
            search,
            sort,
            page,
            page_size,
        ),
    )
    return {"success": True, "data": data}


# ---------------------------------------------------------------------------
# 2. Course Detail, Lesson Player & Server-Verified Progress + XP
# ---------------------------------------------------------------------------
@router.get("/courses/{course_id}")
async def get_lms_course_detail(
    course_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_get_course_detail(%s::uuid, %s::uuid, %s::uuid, %s) AS res;",
        (school_id, cid, str(user["id"]), str(user.get("role") or "student")),
    )
    return {"success": True, "data": data}


@router.get("/courses/{course_id}/lessons/{topic_id}")
async def get_lms_lesson_detail(
    course_id: str,
    topic_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    tid = _require_uuid(topic_id, "Lesson")
    data = await _call_proc(
        "SELECT public.fn_lms_get_lesson_detail(%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s) AS res;",
        (school_id, cid, tid, str(user["id"]), str(user.get("role") or "student")),
    )
    return {"success": True, "data": data}


class LessonProgressRequest(BaseModel):
    position_sec: int = 0
    last_page: int = 0
    last_slide: int = 0
    scroll_pct: float = 0.0
    time_delta_sec: int = 0
    mark_complete: bool = False


@router.post("/courses/{course_id}/lessons/{topic_id}/progress")
async def save_lms_lesson_progress(
    course_id: str,
    topic_id: str,
    payload: LessonProgressRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    tid = _require_uuid(topic_id, "Lesson")
    uid = str(user["id"])

    res = await _call_proc(
        """
        SELECT public.fn_lms_save_lesson_progress(
            %s::uuid, %s::uuid, %s::uuid, %s::uuid,
            %s, %s, %s, %s, %s, %s
        ) AS res;
        """,
        (
            school_id,
            uid,
            cid,
            tid,
            max(0, payload.position_sec),
            max(0, payload.last_page),
            max(0, payload.last_slide),
            min(100.0, max(0.0, payload.scroll_pct)),
            min(300, max(0, payload.time_delta_sec)),
            payload.mark_complete,
        ),
    )

    xp_awards: List[Dict[str, Any]] = []
    for req in res.get("award_requests") or []:
        try:
            award_res = await award_xp_event(
                school_id=school_id,
                recipient_id=uid,
                rule_code=req.get("rule_code", "LMS_TEXT_COMPLETE"),
                amount=int(req.get("amount") or 50),
                source_type=req.get("source_type", "lms_lesson"),
                source_id=str(req.get("source_id") or tid),
                idempotency_key=req.get("idempotency_key"),
                description=req.get("description") or "LMS Learning Reward",
                recipient_type="STUDENT" if not _is_staff(user) else "TEACHER",
                awarded_by=uid,
            )
            xp_awards.append(award_res or {})
        except Exception:
            pass

    if res.get("completed"):
        try:
            await evaluate_and_update_student_badges(school_id, uid)
        except Exception:
            pass
        await lms_realtime_hub.broadcast(
            cid,
            {
                "type": "progress_updated",
                "course_id": cid,
                "topic_id": tid,
                "user_id": uid,
                "course_progress": res.get("course_progress"),
                "xp_awarded": len(xp_awards) > 0,
            },
        )

    res["xp_awards"] = xp_awards
    return {"success": True, "data": res}


# ---------------------------------------------------------------------------
# 3. Embedded Course Quiz Integration (Reuses Examinations Engine)
# ---------------------------------------------------------------------------
@router.get("/courses/{course_id}/lessons/{topic_id}/quiz")
async def get_lms_topic_quiz(
    course_id: str,
    topic_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    tid = _require_uuid(topic_id, "Lesson")
    data = await _call_proc(
        "SELECT public.fn_lms_get_topic_quiz_bundle(%s::uuid, %s::uuid, %s::uuid, %s::uuid) AS res;",
        (school_id, cid, tid, str(user["id"])),
    )
    return {"success": True, "data": data}


class LmsQuizSubmitRequest(BaseModel):
    answers: Dict[str, Any] = Field(default_factory=dict)
    time_taken_seconds: int = 0


_STOPWORDS = {
    "the", "a", "an", "is", "are", "was", "were", "be", "been", "being",
    "of", "in", "to", "for", "with", "on", "at", "by", "as", "from",
    "that", "this", "these", "those", "and", "or", "it", "its", "into",
}


def _evaluate_lms_quiz_question(q: Dict[str, Any], ans: Any) -> Dict[str, Any]:
    """Evaluate MCQ/TF/Numerical/Fill-blank/Multi-select & Subjective responses for LMS quizzes."""
    ev = evaluate_question_response(q, ans)
    q_type = str(q.get("question_type") or "mcq").lower().strip()
    max_marks = float(q.get("marks") or 1.0)
    ans_str = str(ans).strip() if ans is not None else ""
    canonical_correct = str(q.get("correct_answer") or q.get("model_answer") or "").strip()

    if (
        q_type in ("subjective", "short_answer", "short", "long_answer", "long", "essay", "descriptive")
        and ev.get("status") == "pending_evaluation"
        and ans_str
    ):
        if canonical_correct:
            ref_tokens = [
                t for t in re.findall(r"[a-z0-9]+", canonical_correct.lower())
                if len(t) > 2 and t not in _STOPWORDS
            ]
            ans_tokens = set(re.findall(r"[a-z0-9]+", ans_str.lower()))
            if ans_str.lower() == canonical_correct.lower() or (
                canonical_correct.lower() in ans_str.lower() and len(canonical_correct) >= 4
            ):
                ev = {**ev, "status": "correct", "marks_obtained": round(max_marks, 2), "is_correct": True}
            elif ref_tokens:
                matched = sum(1 for t in set(ref_tokens) if t in ans_tokens)
                ratio = matched / max(1, len(set(ref_tokens)))
                if ratio >= 0.55:
                    ev = {**ev, "status": "correct", "marks_obtained": round(max_marks, 2), "is_correct": True}
                elif ratio >= 0.2:
                    ev = {
                        **ev,
                        "status": "partial",
                        "marks_obtained": round(max_marks * max(0.3, min(0.85, ratio)), 2),
                        "is_correct": False,
                    }
                else:
                    ev = {**ev, "status": "incorrect", "marks_obtained": 0.0, "is_correct": False}
            else:
                # Very short keyword answer without longer words
                ok = canonical_correct.lower() in ans_str.lower()
                ev = {
                    **ev,
                    "status": "correct" if ok else "incorrect",
                    "marks_obtained": round(max_marks, 2) if ok else 0.0,
                    "is_correct": ok,
                }
        elif len(ans_str) >= 15:
            ev = {
                **ev,
                "status": "partial",
                "marks_obtained": round(max_marks * 0.5, 2),
                "is_correct": False,
            }
        else:
            ev = {**ev, "status": "incorrect", "marks_obtained": 0.0, "is_correct": False}
    return ev


@router.post("/courses/{course_id}/lessons/{topic_id}/quiz/submit")
async def submit_lms_topic_quiz(
    course_id: str,
    topic_id: str,
    payload: LmsQuizSubmitRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    tid = _require_uuid(topic_id, "Lesson")
    uid = str(user["id"])

    bundle = await _call_proc(
        "SELECT public.fn_lms_get_topic_quiz_bundle(%s::uuid, %s::uuid, %s::uuid, %s::uuid) AS res;",
        (school_id, cid, tid, uid),
    )
    if bundle.get("is_locked") or bundle.get("latest_submission"):
        raise HTTPException(
            status_code=409,
            detail="Quiz has already been submitted and locked. Review your answers and explanations below.",
        )

    exam_info = bundle.get("exam") or {}
    exam_id = str(exam_info.get("id") or "")
    if not exam_id:
        raise HTTPException(status_code=404, detail="Quiz exam not linked")

    # Fetch authoritative answer key via DB (same evaluation engine used by exams & post-exam review)
    q_rows = await exec_sql(
        """
        SELECT id, question_text, question_type, options, correct_answer, model_answer, marks, negative_marks, explanation
        FROM public.exam_questions WHERE exam_id = %s::uuid ORDER BY order_number ASC;
        """,
        (exam_id,),
    )

    obtained = 0.0
    total_marks = 0.0
    correct_cnt = 0
    incorrect_cnt = 0
    unanswered_cnt = 0
    per_question: List[Dict[str, Any]] = []

    for q in q_rows:
        qid = str(q["id"])
        ans = payload.answers.get(qid)
        ev = _evaluate_lms_quiz_question(q, ans)
        pts = float(ev.get("marks_obtained") if ev.get("marks_obtained") is not None else ev.get("marks_awarded") or 0.0)
        st = str(ev.get("status") or "skipped")
        max_q_marks = float(q.get("marks") or 1)
        total_marks += max_q_marks
        obtained += pts
        if st == "correct":
            correct_cnt += 1
        elif st in ("unanswered", "skipped"):
            unanswered_cnt += 1
        else:
            incorrect_cnt += 1
        canonical_correct = str(q.get("correct_answer") or q.get("model_answer") or "").strip()
        per_question.append({
            "question_id": qid,
            "question_text": q.get("question_text"),
            "question_type": q.get("question_type"),
            "student_answer": ans,
            "status": st,
            "marks_awarded": round(pts, 2),
            "max_marks": max_q_marks,
            "correct_answer": canonical_correct,
            "model_answer": q.get("model_answer") or canonical_correct,
            "explanation": q.get("explanation") or "",
        })

    pct = round((obtained * 100.0 / total_marks), 2) if total_marks > 0 else 0.0
    passing_marks = float(exam_info.get("passing_marks") or 0)
    passed = obtained >= passing_marks

    max_quiz_xp = int(exam_info.get("xp_reward") or 150)
    prop_xp = int(round(max_quiz_xp * (max(0.0, obtained) / total_marks))) if total_marks > 0 else 0
    prop_xp = max(0, min(max_quiz_xp, prop_xp))

    eval_details = {
        "time_taken_seconds": max(0, payload.time_taken_seconds),
        "correct_count": correct_cnt,
        "incorrect_count": incorrect_cnt,
        "unanswered_count": unanswered_cnt,
        "total_marks": round(total_marks, 2),
        "percentage": pct,
        "xp_earned": prop_xp,
        "max_xp": max_quiz_xp,
        "is_locked": True,
        "per_question": per_question,
    }

    sub_rows = await exec_sql(
        "SELECT public.fn_lms_record_quiz_submission(%s::uuid, %s::uuid, %s::uuid, %s::jsonb, %s, %s, %s::jsonb) AS id;",
        (
            school_id,
            exam_id,
            uid,
            json.dumps(payload.answers),
            round(obtained, 2),
            passed,
            json.dumps(eval_details),
        ),
    )
    sub_id = str(sub_rows[0]["id"]) if sub_rows else str(uuid.uuid4())

    # Mark LMS topic complete cleanly through server proc & award proportional XP idempotently
    prog_res = await _call_proc(
        "SELECT public.fn_lms_save_lesson_progress(%s::uuid, %s::uuid, %s::uuid, %s::uuid, 0, 0, 0, 100, %s, TRUE) AS res;",
        (school_id, uid, cid, tid, min(300, max(0, payload.time_taken_seconds))),
    )

    xp_awards = []
    if prop_xp > 0:
        try:
            xp_awards.append(
                await award_xp_event(
                    school_id=school_id,
                    recipient_id=uid,
                    rule_code="LMS_QUIZ_PASS",
                    amount=prop_xp,
                    source_type="lms_quiz",
                    source_id=tid,
                    idempotency_key=f"lms:quiz_score:{uid}:{tid}",
                    description=f"Quiz Score XP ({correct_cnt}/{len(q_rows)} correct): {exam_info.get('title', '')}",
                )
            )
        except Exception:
            pass

    for req in prog_res.get("award_requests") or []:
        rule = str(req.get("rule_code") or "")
        # Only forward non-lesson-quiz rewards (e.g. LMS_COURSE_COMPLETE) so quiz XP uses exact proportional score
        if rule in ("LMS_COURSE_COMPLETE", "LMS_CHAPTER_COMPLETE"):
            try:
                xp_awards.append(
                    await award_xp_event(
                        school_id=school_id,
                        recipient_id=uid,
                        rule_code=rule,
                        amount=int(req.get("amount") or 100),
                        source_type=req.get("source_type", "lms_course"),
                        source_id=str(req.get("source_id") or cid),
                        idempotency_key=req.get("idempotency_key"),
                        description=req.get("description") or f"Completed: {exam_info.get('title', '')}",
                    )
                )
            except Exception:
                pass

    return {
        "success": True,
        "data": {
            "submission_id": sub_id,
            "exam_id": exam_id,
            "score": round(obtained, 2),
            "total_marks": round(total_marks, 2),
            "percentage": pct,
            "passed": passed,
            "is_locked": True,
            "xp_earned": prop_xp,
            "max_xp": max_quiz_xp,
            "correct_count": correct_cnt,
            "incorrect_count": incorrect_cnt,
            "unanswered_count": unanswered_cnt,
            "per_question": per_question,
            "course_progress": prog_res.get("course_progress"),
            "xp_awards": xp_awards,
        },
    }


# ---------------------------------------------------------------------------
# 4. Bookmarks, Notes, Discussions, Q&A, Ratings & Issue Reports
# ---------------------------------------------------------------------------
class BookmarkToggleRequest(BaseModel):
    item_type: str = "lms_course"
    item_id: str
    title: Optional[str] = None
    metadata: Dict[str, Any] = Field(default_factory=dict)


@router.post("/bookmarks/toggle")
async def toggle_lms_bookmark(
    payload: BookmarkToggleRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_toggle_bookmark(%s::uuid, %s::uuid, %s, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), payload.item_type, payload.item_id, payload.title, json.dumps(payload.metadata)),
    )
    return {"success": True, "data": data}


@router.get("/notes")
async def list_lms_notes(
    course_id: Optional[str] = Query(None),
    topic_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    data = await _call_proc(
        """
        SELECT public.fn_lms_notes_crud(
            %s::uuid, %s::uuid, 'list', NULL, %s::uuid, %s::uuid,
            NULL, NULL, NULL, NULL, '#FEF08A', NULL, FALSE, %s
        ) AS res;
        """,
        (school_id, str(user["id"]), _uuid_or_none(course_id, "Course"), _uuid_or_none(topic_id, "Lesson"), search),
    )
    return {"success": True, "data": data}


class NoteCreateRequest(BaseModel):
    course_id: Optional[str] = None
    topic_id: Optional[str] = None
    title: Optional[str] = None
    note_text: Optional[str] = None
    section_anchor: Optional[str] = None
    highlight_text: Optional[str] = None
    highlight_color: str = "#FEF08A"
    video_timestamp_sec: Optional[int] = None
    is_pinned: bool = False


@router.post("/notes")
async def create_lms_note(
    payload: NoteCreateRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    data = await _call_proc(
        """
        SELECT public.fn_lms_notes_crud(
            %s::uuid, %s::uuid, 'create', NULL, %s::uuid, %s::uuid,
            %s, %s, %s, %s, %s, %s, %s, NULL
        ) AS res;
        """,
        (
            school_id,
            str(user["id"]),
            _uuid_or_none(payload.course_id, "Course"),
            _uuid_or_none(payload.topic_id, "Lesson"),
            payload.title,
            payload.note_text,
            payload.section_anchor,
            payload.highlight_text,
            payload.highlight_color,
            payload.video_timestamp_sec,
            payload.is_pinned,
        ),
    )
    return {"success": True, "data": data}


class NoteUpdateRequest(BaseModel):
    title: Optional[str] = None
    note_text: Optional[str] = None
    highlight_color: Optional[str] = None
    is_pinned: Optional[bool] = None


@router.put("/notes/{note_id}")
async def update_lms_note(
    note_id: str,
    payload: NoteUpdateRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    nid = _require_uuid(note_id, "Note")
    data = await _call_proc(
        """
        SELECT public.fn_lms_notes_crud(
            %s::uuid, %s::uuid, 'update', %s::uuid, NULL, NULL,
            %s, %s, NULL, NULL, %s, NULL, %s, NULL
        ) AS res;
        """,
        (school_id, str(user["id"]), nid, payload.title, payload.note_text, payload.highlight_color, payload.is_pinned),
    )
    return {"success": True, "data": data}


@router.delete("/notes/{note_id}")
async def delete_lms_note(
    note_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    nid = _require_uuid(note_id, "Note")
    data = await _call_proc(
        "SELECT public.fn_lms_notes_crud(%s::uuid, %s::uuid, 'delete', %s::uuid) AS res;",
        (school_id, str(user["id"]), nid),
    )
    return {"success": True, "data": data}


@router.get("/courses/{course_id}/discussions")
async def list_lms_discussions(
    course_id: str,
    post_kind: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=50),
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        """
        SELECT public.fn_lms_discussions_crud(
            %s::uuid, %s::uuid, %s, 'list', %s::uuid, NULL, NULL, NULL,
            %s, NULL, NULL, NULL, NULL, NULL, %s, %s, %s
        ) AS res;
        """,
        (school_id, str(user["id"]), str(user.get("role") or "student"), cid, post_kind, search, page, page_size),
    )
    return {"success": True, "data": data}


class DiscussionCreateRequest(BaseModel):
    topic_id: Optional[str] = None
    parent_id: Optional[str] = None
    post_kind: str = "discussion"
    title: Optional[str] = None
    body: str
    lesson_timestamp_sec: Optional[int] = None


@router.post("/courses/{course_id}/discussions")
async def create_lms_discussion(
    course_id: str,
    payload: DiscussionCreateRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    uid = str(user["id"])
    data = await _call_proc(
        """
        SELECT public.fn_lms_discussions_crud(
            %s::uuid, %s::uuid, %s, 'create', %s::uuid, %s::uuid, NULL, %s::uuid,
            %s, %s, %s, %s
        ) AS res;
        """,
        (
            school_id,
            uid,
            str(user.get("role") or "student"),
            cid,
            _uuid_or_none(payload.topic_id, "Lesson"),
            _uuid_or_none(payload.parent_id, "Parent"),
            payload.post_kind,
            payload.title,
            payload.body,
            payload.lesson_timestamp_sec,
        ),
    )
    teacher_id = data.get("course_teacher_id")
    if teacher_id and str(teacher_id) != uid and payload.post_kind == "qa":
        await _push_notification(
            school_id,
            str(teacher_id),
            "New Student Q&A Question",
            f"A student posted a question: {(payload.title or payload.body)[:80]}",
            cid,
            "lms_qa",
        )
    await lms_realtime_hub.broadcast(cid, {"type": "discussion_created", "course_id": cid, "post_kind": payload.post_kind})
    return {"success": True, "data": data}


class DiscussionUpdateRequest(BaseModel):
    title: Optional[str] = None
    body: str


@router.put("/discussions/{discussion_id}")
async def update_lms_discussion(
    discussion_id: str,
    payload: DiscussionUpdateRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    did = _require_uuid(discussion_id, "Post")
    data = await _call_proc(
        """
        SELECT public.fn_lms_discussions_crud(
            %s::uuid, %s::uuid, %s, 'update', %s::uuid, NULL, %s::uuid, NULL,
            'discussion', %s, %s
        ) AS res;
        """,
        (school_id, str(user["id"]), str(user.get("role") or "student"), did, did, payload.title, payload.body),
    )
    return {"success": True, "data": data}


@router.delete("/discussions/{discussion_id}")
async def delete_lms_discussion(
    discussion_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    did = _require_uuid(discussion_id, "Post")
    data = await _call_proc(
        "SELECT public.fn_lms_discussions_crud(%s::uuid, %s::uuid, %s, 'delete', %s::uuid, NULL, %s::uuid) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), did, did),
    )
    return {"success": True, "data": data}


class DiscussionReactionRequest(BaseModel):
    reaction_type: str = "like"
    reason: Optional[str] = None


@router.post("/discussions/{discussion_id}/react")
async def react_lms_discussion(
    discussion_id: str,
    payload: DiscussionReactionRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    did = _require_uuid(discussion_id, "Post")
    data = await _call_proc(
        """
        SELECT public.fn_lms_discussions_crud(
            %s::uuid, %s::uuid, %s, 'react', %s::uuid, NULL, %s::uuid, NULL,
            'discussion', NULL, NULL, NULL, %s, %s
        ) AS res;
        """,
        (school_id, str(user["id"]), str(user.get("role") or "student"), did, did, payload.reaction_type, payload.reason),
    )
    return {"success": True, "data": data}


class DiscussionModerateRequest(BaseModel):
    action: str = "pin"


@router.post("/discussions/{discussion_id}/moderate")
async def moderate_lms_discussion(
    discussion_id: str,
    payload: DiscussionModerateRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    did = _require_uuid(discussion_id, "Post")
    data = await _call_proc(
        """
        SELECT public.fn_lms_discussions_crud(
            %s::uuid, %s::uuid, %s, 'moderate', %s::uuid, NULL, %s::uuid, NULL,
            'discussion', NULL, NULL, NULL, %s
        ) AS res;
        """,
        (school_id, str(user["id"]), str(user.get("role") or "student"), did, did, payload.action),
    )
    return {"success": True, "data": data}


class CourseRateRequest(BaseModel):
    rating: float = Field(..., ge=1.0, le=5.0)
    review: Optional[str] = None


@router.post("/courses/{course_id}/rating")
async def rate_lms_course(
    course_id: str,
    payload: CourseRateRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_rate_course(%s::uuid, %s::uuid, %s::uuid, %s, %s) AS res;",
        (school_id, str(user["id"]), cid, payload.rating, payload.review),
    )
    return {"success": True, "data": data}


class ReportIssueRequest(BaseModel):
    course_id: Optional[str] = None
    topic_id: Optional[str] = None
    issue_type: str = "content_error"
    description: str


@router.post("/report-issue")
async def report_lms_issue(
    payload: ReportIssueRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_report_issue(%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s) AS res;",
        (
            school_id,
            str(user["id"]),
            _uuid_or_none(payload.course_id, "Course"),
            _uuid_or_none(payload.topic_id, "Lesson"),
            payload.issue_type,
            payload.description,
        ),
    )
    return {"success": True, "data": data}


class DailyGoalRequest(BaseModel):
    daily_goal_target: int = Field(..., ge=1, le=20)


@router.post("/preferences/daily-goal")
async def update_lms_daily_goal(
    payload: DailyGoalRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_upsert_daily_goal(%s::uuid, %s::uuid, %s) AS res;",
        (school_id, str(user["id"]), payload.daily_goal_target),
    )
    return {"success": True, "data": data}


@router.post("/manage/courses/{course_id}/lessons/{topic_id}/quiz")
async def attach_lms_lesson_quiz(
    course_id: str,
    topic_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    tid = _require_uuid(topic_id, "Lesson")
    data = await _call_proc(
        "SELECT public.fn_lms_attach_quiz_to_lesson(%s::uuid, %s::uuid, %s, %s::uuid, %s::uuid, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), cid, tid, json.dumps(payload)),
    )
    return {"success": True, "data": data}


# ---------------------------------------------------------------------------
# 5. Teacher / Admin LMS Authoring Studio & Assignments
# ---------------------------------------------------------------------------
@router.get("/manage/courses")
async def list_managed_courses(
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'list_teacher_courses', '{}'::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student")),
    )
    return {"success": True, "data": data}


@router.post("/manage/courses")
async def create_managed_course(
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'create_course', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps(payload)),
    )
    return {"success": True, "data": data}


@router.put("/manage/courses/{course_id}")
async def update_managed_course(
    course_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    body = {**payload, "course_id": cid}
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'update_course', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps(body)),
    )
    return {"success": True, "data": data}


@router.delete("/manage/courses/{course_id}")
async def delete_managed_course(
    course_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'delete_course', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({"course_id": cid})),
    )
    return {"success": True, "data": data}


@router.post("/manage/courses/{course_id}/chapters")
async def create_managed_chapter(
    course_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'create_chapter', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({**payload, "course_id": cid})),
    )
    return {"success": True, "data": data}


@router.post("/manage/courses/{course_id}/lessons")
async def create_managed_lesson(
    course_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'create_lesson', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({**payload, "course_id": cid})),
    )
    return {"success": True, "data": data}


@router.put("/manage/lessons/{topic_id}")
async def update_managed_lesson(
    topic_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    tid = _require_uuid(topic_id, "Lesson")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'update_lesson', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({**payload, "topic_id": tid})),
    )
    return {"success": True, "data": data}


@router.delete("/manage/lessons/{topic_id}")
async def delete_managed_lesson(
    topic_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    tid = _require_uuid(topic_id, "Lesson")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'delete_lesson', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({"topic_id": tid})),
    )
    return {"success": True, "data": data}


@router.post("/manage/lessons/reorder")
async def reorder_managed_lessons(
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'reorder_lessons', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps(payload)),
    )
    return {"success": True, "data": data}


@router.post("/manage/courses/{course_id}/resources")
async def add_managed_resource(
    course_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'add_resource', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({**payload, "course_id": cid})),
    )
    return {"success": True, "data": data}


@router.get("/manage/assignments")
async def list_lms_teacher_assignments(
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_assignments_ops(%s::uuid, %s::uuid, %s, 'list', '{}'::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student")),
    )
    return {"success": True, "data": data}


@router.post("/manage/assignments")
async def create_lms_teacher_assignment(
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_assignments_ops(%s::uuid, %s::uuid, %s, 'create', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps(payload)),
    )
    title = str(payload.get("title") or "New Learning Assignment")
    for sid in data.get("notify_student_ids") or []:
        await _push_notification(
            school_id,
            str(sid),
            "New Teacher Learning Assignment",
            f"{title} has been assigned to your class.",
            data.get("assignment_id"),
            "lms_assignment",
        )
    return {"success": True, "data": data}


@router.delete("/manage/assignments/{assignment_id}")
async def delete_lms_teacher_assignment(
    assignment_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    aid = _require_uuid(assignment_id, "Assignment")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_assignments_ops(%s::uuid, %s::uuid, %s, 'delete', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({"assignment_id": aid})),
    )
    return {"success": True, "data": data}


@router.put("/manage/assignments/{assignment_id}")
async def update_lms_teacher_assignment(
    assignment_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    aid = _require_uuid(assignment_id, "Assignment")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_assignments_ops(%s::uuid, %s::uuid, %s, 'update', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({**payload, "assignment_id": aid})),
    )
    return {"success": True, "data": data}


@router.post("/manage/assignments/{assignment_id}/duplicate")
async def duplicate_lms_teacher_assignment(
    assignment_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    aid = _require_uuid(assignment_id, "Assignment")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_assignments_ops(%s::uuid, %s::uuid, %s, 'duplicate', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({"assignment_id": aid})),
    )
    return {"success": True, "data": data}


@router.get("/manage/assignments/{assignment_id}/progress")
async def get_lms_assignment_progress(
    assignment_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    aid = _require_uuid(assignment_id, "Assignment")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_assignments_ops(%s::uuid, %s::uuid, %s, 'progress', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({"assignment_id": aid})),
    )
    return {"success": True, "data": data}


# ---------------------------------------------------------------------------
# 6. Built-in Local High-DPI LMS Asset Endpoints (Images, PDFs, Audio)
# ---------------------------------------------------------------------------
@router.get("/assets/image/{slug}")
async def serve_lms_image(slug: str):
    png = generate_lms_image_png(slug)
    return Response(content=png, media_type="image/png", headers={"Cache-Control": "public, max-age=86400"})


@router.get("/assets/pdf/{slug}")
async def serve_lms_pdf(slug: str, download: int = Query(0)):
    pdf_bytes = generate_lms_pdf_bytes(slug)
    disp = f'attachment; filename="{slug}"' if download else f'inline; filename="{slug}"'
    return Response(
        content=pdf_bytes,
        media_type="application/pdf",
        headers={"Content-Disposition": disp, "Cache-Control": "public, max-age=3600"},
    )


@router.get("/assets/audio/{slug}")
async def serve_lms_audio(slug: str):
    wav = generate_lms_audio_wav(slug)
    return Response(
        content=wav,
        media_type="audio/wav",
        headers={"Accept-Ranges": "bytes", "Cache-Control": "public, max-age=86400"},
    )


# ---------------------------------------------------------------------------
# 7. Enterprise LMS Studio Platform Endpoints (Overview, Authoring, QB/Paper
#    Builder Bridge, Content Library, Enrolments, Publishing, Analytics,
#    Discussions Moderation, XP/Achievements & Studio Settings)
# ---------------------------------------------------------------------------
def _require_staff(user: Dict[str, Any]) -> None:
    if not _is_staff(user):
        raise HTTPException(status_code=403, detail="LMS Studio requires teacher, coordinator, reviewer or administrator privileges")


@router.get("/studio/dashboard")
async def get_lms_studio_dashboard(
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_dashboard(%s::uuid, %s::uuid, %s) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher")),
    )
    return {"success": True, "data": data}


@router.get("/studio/courses")
async def list_lms_studio_courses(
    scope: str = Query("all"),
    search: Optional[str] = Query(None),
    academic_session: Optional[str] = Query(None),
    class_id: Optional[str] = Query(None),
    section_id: Optional[str] = Query(None),
    subject_id: Optional[str] = Query(None),
    category_code: Optional[str] = Query(None),
    difficulty_level: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    instructor_id: Optional[str] = Query(None),
    sort: str = Query("recently_added"),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    params = {
        "scope": scope,
        "search": search,
        "academic_session": academic_session,
        "class_id": _uuid_or_none(class_id, "Class"),
        "section_id": _uuid_or_none(section_id, "Section"),
        "subject_id": _uuid_or_none(subject_id, "Subject"),
        "category_code": category_code,
        "difficulty_level": difficulty_level,
        "status": status,
        "instructor_id": _uuid_or_none(instructor_id, "Instructor"),
        "sort": sort,
        "page": page,
        "page_size": page_size,
    }
    data = await _call_proc(
        "SELECT public.fn_lms_studio_courses_list(%s::uuid, %s::uuid, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(params)),
    )
    return {"success": True, "data": data}


@router.get("/studio/courses/{course_id}/workspace")
async def get_lms_studio_course_workspace(
    course_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_studio_course_workspace(%s::uuid, %s::uuid, %s, %s::uuid) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), cid),
    )
    return {"success": True, "data": data}


@router.post("/studio/courses/save")
async def save_lms_studio_course_full(
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    if payload.get("course_id"):
        _require_uuid(str(payload["course_id"]), "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_studio_course_lifecycle(%s::uuid, %s::uuid, %s, 'save_course_full', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(payload)),
    )
    return {"success": True, "data": data}


@router.post("/studio/courses/{course_id}/lifecycle/{action}")
async def run_lms_studio_course_lifecycle(
    course_id: str,
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    cid = _require_uuid(course_id, "Course")
    body = {**(payload or {}), "course_id": cid}
    data = await _call_proc(
        "SELECT public.fn_lms_studio_course_lifecycle(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(body)),
    )
    if action == "publish_course":
        for sid in data.get("notify_student_ids") or []:
            await _push_notification(
                school_id,
                str(sid),
                "New LMS Course Published",
                "A new course has been published for your class in LMS.",
                cid,
                "lms_course",
            )
    return {"success": True, "data": data}


@router.post("/studio/courses/bulk-action")
async def bulk_lms_studio_courses(
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_course_lifecycle(%s::uuid, %s::uuid, %s, 'bulk_action', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(payload)),
    )
    return {"success": True, "data": data}


@router.post("/studio/curriculum/{action}")
async def run_lms_studio_curriculum_op(
    action: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_curriculum_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload)),
    )
    return {"success": True, "data": data}


@router.post("/studio/content-library/{action}")
async def run_lms_studio_content_library(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_content_library(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.post("/studio/enrolments/import")
async def import_lms_enrolments_spreadsheet(
    course_id: str = Form(...),
    file: UploadFile = File(...),
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    cid = _require_uuid(course_id, "Course")
    raw_bytes = await file.read()
    _, rows = parse_tabular_bytes(raw_bytes, file.filename or "enrolments.csv")
    if not rows:
        raise HTTPException(status_code=400, detail="Uploaded spreadsheet contains no rows.")

    stu_rows = await exec_sql(
        """
        SELECT pr.id::TEXT AS id, LOWER(TRIM(COALESCE(pr.admission_number, ''))) AS adm, LOWER(TRIM(COALESCE(pr.email, ''))) AS email, LOWER(TRIM(pr.full_name)) AS name
        FROM public.profiles pr
        WHERE pr.school_id = %s::uuid AND LOWER(COALESCE(pr.role, '')) = 'student';
        """,
        (school_id,),
    )
    by_adm = {r["adm"]: r["id"] for r in stu_rows if r["adm"]}
    by_email = {r["email"]: r["id"] for r in stu_rows if r["email"]}
    by_name = {r["name"]: r["id"] for r in stu_rows if r["name"]}

    existing_rows = await exec_sql(
        "SELECT student_id::TEXT AS sid FROM public.lms_course_enrollments WHERE course_id = %s::uuid AND school_id = %s::uuid AND deleted_at IS NULL;",
        (cid, school_id),
    )
    already = {r["sid"] for r in existing_rows}

    matched_ids: List[str] = []
    duplicate_rows: List[Dict[str, Any]] = []
    failed_rows: List[Dict[str, Any]] = []
    seen_in_file: Set[str] = set()

    for idx, r in enumerate(rows, start=2):
        adm = str(r.get("admission_number") or r.get("admission no") or r.get("adm_no") or "").strip().lower()
        email = str(r.get("email") or "").strip().lower()
        name = str(r.get("student_name") or r.get("full_name") or r.get("name") or "").strip().lower()
        sid = by_adm.get(adm) or by_email.get(email) or by_name.get(name)
        if not sid:
            failed_rows.append({"row": idx, "identifier": adm or email or name or "(blank)", "reason": "Student not found in school"})
            continue
        if sid in already or sid in seen_in_file:
            duplicate_rows.append({"row": idx, "student_id": sid, "identifier": adm or email or name, "reason": "Already enrolled"})
            continue
        seen_in_file.add(sid)
        matched_ids.append(sid)

    enrolled_count = 0
    if matched_ids:
        res = await _call_proc(
            "SELECT public.fn_lms_studio_enrolments_ops(%s::uuid, %s::uuid, %s, 'enroll_students', %s::jsonb) AS res;",
            (
                school_id,
                str(user["id"]),
                str(user.get("role") or "teacher"),
                json.dumps({"course_id": cid, "student_ids": matched_ids, "enrollment_source": "bulk_import", "enrollment_type": "bulk_import"}),
            ),
        )
        enrolled_count = int(res.get("enrolled_count") or len(matched_ids))

    return {
        "success": True,
        "data": {
            "total_rows": len(rows),
            "enrolled_count": enrolled_count,
            "duplicate_count": len(duplicate_rows),
            "failed_count": len(failed_rows),
            "failed_rows": failed_rows[:100],
            "duplicate_rows": duplicate_rows[:100],
        },
    }


@router.get("/studio/enrolments/export")
async def export_lms_enrolments(
    format: str = Query("csv"),
    course_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_enrolments_ops(%s::uuid, %s::uuid, %s, 'list', %s::jsonb) AS res;",
        (
            school_id,
            str(user["id"]),
            str(user.get("role") or "teacher"),
            json.dumps({"course_id": _uuid_or_none(course_id, "Course"), "status": status, "page": 1, "page_size": 100}),
        ),
    )
    items = data.get("enrolments") or []
    headers = ["Student Name", "Admission No", "Course", "Subject", "Class", "Section", "Enrolment Type", "Progress %", "Status", "Enrolled On"]
    rows = [
        [
            it.get("student_name", ""), it.get("admission_number", ""), it.get("course_title", ""),
            it.get("subject_name", ""), it.get("class_name", ""), it.get("section_name", ""),
            it.get("enrollment_type", ""), it.get("completion_pct", 0), it.get("status", ""),
            str(it.get("enrolled_at", ""))[:19],
        ]
        for it in items
    ]
    if format.lower() == "xlsx":
        xlsx_bytes = build_xlsx_bytes([{"name": "Enrolments", "headers": headers, "rows": rows}])
        return Response(
            content=xlsx_bytes,
            media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            headers={"Content-Disposition": 'attachment; filename="lms_enrolments.xlsx"'},
        )
    csv_bytes = build_csv_bytes(headers, rows)
    return Response(
        content=csv_bytes,
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": 'attachment; filename="lms_enrolments.csv"'},
    )


@router.post("/studio/enrolments/{action}")
async def run_lms_studio_enrolments(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_enrolments_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.post("/studio/quiz-bridge/{action}")
async def run_lms_studio_quiz_qb_bridge(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_quiz_qb_bridge(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.get("/studio/analytics")
async def get_lms_studio_analytics(
    course_id: Optional[str] = Query(None),
    class_id: Optional[str] = Query(None),
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    filters = {
        "course_id": _uuid_or_none(course_id, "Course"),
        "class_id": _uuid_or_none(class_id, "Class"),
    }
    data = await _call_proc(
        "SELECT public.fn_lms_studio_analytics(%s::uuid, %s::uuid, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(filters)),
    )
    return {"success": True, "data": data}


@router.post("/studio/discussions/{action}")
async def run_lms_studio_discussions(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_discussions_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.post("/studio/xp-settings/{action}")
async def run_lms_studio_xp_and_settings(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_xp_and_settings_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.get("/media/{doc_id}")
async def stream_lms_uploaded_media(doc_id: str):
    """Stream LMS-uploaded image/media asset from Document Vault for inline <img> / player rendering."""
    did = _require_uuid(doc_id, "Media")
    rows = await exec_sql(
        "SELECT id, title, file_name, mime_type, storage_path, file_url, category FROM public.user_documents WHERE id = %s::uuid LIMIT 1;",
        (did,),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Media document not found")
    doc = rows[0]
    mime = str(doc.get("mime_type") or "application/octet-stream")
    cat = str(doc.get("category") or "").lower()
    if not (mime.startswith("image/") or mime.startswith("video/") or mime.startswith("audio/") or "lms" in cat):
        raise HTTPException(status_code=403, detail="Unauthorized media scope")

    storage_path = doc.get("storage_path")
    if storage_path:
        local_path = os.path.join(os.getcwd(), storage_path)
        if os.path.exists(local_path):
            return FileResponse(local_path, media_type=mime)

    file_url = str(doc.get("file_url") or "")
    if file_url.startswith("http"):
        return RedirectResponse(url=file_url)
    raise HTTPException(status_code=404, detail="Media file not found on storage")


# ---------------------------------------------------------------------------
# 6. Unified Work Management + LMS Assignments, Enrolments Import/Export,
#    7 Independent Reports Engine, Certificates & Student Reminders
# ---------------------------------------------------------------------------
@router.post("/studio/work-assignments/{action}")
async def run_lms_work_assignments_op(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    body = dict(payload or {})
    if action.lower() not in ("list", "detail"):
        _require_staff(user)

    data = await _call_proc(
        "SELECT public.fn_lms_work_assignments_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(body)),
    )

    if action.lower() == "evaluate_submission" and body.get("student_id"):
        xp_amt = int(data.get("xp_reward") or 0)
        wid = str(body.get("work_item_id") or body.get("assignment_id") or "")
        sid = str(body.get("student_id"))
        if xp_amt > 0 and wid:
            try:
                await award_xp_event(
                    school_id=school_id,
                    recipient_id=sid,
                    rule_code="LMS_ASSIGNMENT_COMPLETE",
                    amount=xp_amt,
                    source_type="lms_assignment",
                    source_id=wid,
                    idempotency_key=f"lms:work_asgn:{sid}:{wid}",
                    description=f"Assignment Evaluated: +{xp_amt} XP",
                )
            except Exception:
                pass
        await _push_notification(
            school_id,
            [sid],
            "Assignment Evaluated",
            f"Your assignment submission was evaluated ({body.get('marks_obtained', '')} marks).",
            ref_id=wid or None,
            ref_type="lms_assignment",
        )
    elif action.lower() == "save" and body.get("notify_students") and str(body.get("publication_status", "published")).lower() == "published":
        wid = str(data.get("work_item_id") or data.get("assignment_id") or "")
        # Notify targeted students
        cid = body.get("class_id")
        sec_id = body.get("section_id")
        if body.get("target_student_ids"):
            await _push_notification(
                school_id,
                [str(s) for s in body["target_student_ids"]],
                f"New Assignment: {body.get('title', 'LMS Assignment')}",
                "A new learning assignment has been assigned to you.",
                ref_id=wid or None,
                ref_type="lms_assignment",
            )
        elif cid:
            stu_rows = await exec_sql(
                """
                SELECT DISTINCT student_id::TEXT AS sid FROM public.student_class_assignments
                WHERE school_id = %s::uuid AND class_id = %s::uuid
                  AND (%s::uuid IS NULL OR section_id = %s::uuid)
                  AND UPPER(COALESCE(status, 'ACTIVE')) = 'ACTIVE'
                LIMIT 200;
                """,
                (school_id, cid, sec_id, sec_id),
            )
            await _push_notification(
                school_id,
                [r["sid"] for r in stu_rows],
                f"New Assignment: {body.get('title', 'LMS Assignment')}",
                "A new learning assignment has been published for your class.",
                ref_id=wid or None,
                ref_type="lms_assignment",
            )

    return {"success": True, "data": data}


@router.post("/studio/reports/{report_kind}")
async def get_lms_enterprise_report(
    report_kind: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_reports_overview(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), report_kind, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.post("/studio/reports/{report_kind}/export")
async def export_lms_enterprise_report(
    report_kind: str,
    format: str = Query("csv"),
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    req_body = dict(payload or {})
    req_body["page"] = 1
    req_body["page_size"] = 100
    data = await _call_proc(
        "SELECT public.fn_lms_reports_overview(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), report_kind, json.dumps(req_body)),
    )
    rows = data.get("rows") or data.get("modules") or []
    if not rows:
        headers = ["Report", "Message"]
        table_rows = [[report_kind, "No records matched the selected filters"]]
    else:
        keys = [k for k in rows[0].keys() if not isinstance(rows[0][k], (dict, list))][:12]
        headers = [k.replace("_", " ").title() for k in keys]
        table_rows = [[r.get(k, "") for k in keys] for r in rows]

    safe_name = re.sub(r"[^a-zA-Z0-9_-]", "_", report_kind)
    if format.lower() == "xlsx":
        xlsx_bytes = build_xlsx_bytes([{"name": report_kind[:28], "headers": headers, "rows": table_rows}])
        return Response(
            content=xlsx_bytes,
            media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            headers={"Content-Disposition": f'attachment; filename="lms_{safe_name}.xlsx"'},
        )
    csv_bytes = build_csv_bytes(headers, table_rows)
    return Response(
        content=csv_bytes,
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="lms_{safe_name}.csv"'},
    )


@router.post("/studio/students/{student_id}/remind")
async def send_lms_learner_reminder(
    student_id: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    sid = _require_uuid(student_id, "Student")
    body = payload or {}
    await _push_notification(
        school_id,
        [sid],
        str(body.get("title") or "Learning Progress Reminder"),
        str(body.get("message") or "Your teacher encourages you to continue your enrolled LMS course and pending lessons."),
        ref_id=body.get("course_id"),
        ref_type="lms_reminder",
    )
    return {"success": True, "message": "Reminder notification delivered"}


@router.post("/studio/certificates/{action}")
async def run_lms_certificates_op(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    if action.lower() not in ("my_certificates",):
        _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_certificates_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    if action.lower() == "issue" and (payload or {}).get("student_id"):
        await _push_notification(
            school_id,
            [str(payload["student_id"])],
            "Course Certificate Issued!",
            f"Congratulations! Your certificate #{data.get('certificate_number', '')} has been issued.",
            ref_id=str(data.get("certificate_id") or ""),
            ref_type="lms_certificate",
        )
    return {"success": True, "data": data}


@router.get("/certificates/verify/{code}")
async def verify_lms_certificate_public(code: str):
    """Public verification endpoint exposing only intended non-sensitive certificate validation fields."""
    res = await exec_sql(
        "SELECT public.fn_lms_certificates_ops('00000000-0000-0000-0000-000000000000'::uuid, '00000000-0000-0000-0000-000000000000'::uuid, 'admin', 'verify', %s::jsonb) AS res;",
        (json.dumps({"code": code}),),
    )
    data = res[0]["res"] if res else {"valid": False}
    return {"success": True, "data": data}


@router.get("/certificates/{cert_id}/pdf")
async def download_lms_certificate_pdf(
    cert_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    cid = _require_uuid(cert_id, "Certificate")
    rows = await exec_sql(
        """
        SELECT lc.*, pr.full_name AS student_name, COALESCE(pr.admission_number, '') AS admission_number,
               c.title AS course_title, sch.name AS school_name
        FROM public.lms_certificates lc
        JOIN public.profiles pr ON pr.id = lc.student_id
        JOIN public.courses c ON c.id = lc.course_id
        JOIN public.schools sch ON sch.id = lc.school_id
        WHERE lc.id = %s::uuid AND lc.school_id = %s::uuid AND lc.deleted_at IS NULL
        LIMIT 1;
        """,
        (cid, school_id),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Certificate not found")
    cert = rows[0]
    if str(cert.get("status")) == "revoked":
        raise HTTPException(status_code=400, detail="This certificate has been revoked and cannot be issued.")

    await exec_sql("UPDATE public.lms_certificates SET download_count = download_count + 1 WHERE id = %s::uuid;", (cid,), fetch=False)

    from reportlab.lib import colors as rl_colors
    from reportlab.lib.pagesizes import landscape, A4
    from reportlab.pdfgen import canvas as rl_canvas

    buf = io.BytesIO()
    w, h = landscape(A4)
    cv = rl_canvas.Canvas(buf, pagesize=landscape(A4))
    cv.setTitle(cert.get("certificate_title") or "Course Completion Certificate")

    # Border & Premium Header Band
    cv.setFillColor(rl_colors.HexColor("#F8FAFC"))
    cv.rect(0, 0, w, h, fill=1, stroke=0)
    cv.setStrokeColor(rl_colors.HexColor("#1D4ED8"))
    cv.setLineWidth(6)
    cv.rect(24, 24, w - 48, h - 48, fill=0, stroke=1)
    cv.setStrokeColor(rl_colors.HexColor("#F59E0B"))
    cv.setLineWidth(1.5)
    cv.rect(34, 34, w - 68, h - 68, fill=0, stroke=1)

    cv.setFillColor(rl_colors.HexColor("#1E3A8A"))
    cv.setFont("Helvetica-Bold", 15)
    cv.drawCentredString(w / 2, h - 85, str(cert.get("school_name") or "EduSHAMIIT School ERP").upper())

    cv.setFillColor(rl_colors.HexColor("#0F172A"))
    cv.setFont("Helvetica-Bold", 32)
    cv.drawCentredString(w / 2, h - 140, "CERTIFICATE OF COMPLETION")

    cv.setFillColor(rl_colors.HexColor("#475569"))
    cv.setFont("Helvetica", 14)
    cv.drawCentredString(w / 2, h - 190, "This certifies that")

    cv.setFillColor(rl_colors.HexColor("#1D4ED8"))
    cv.setFont("Helvetica-Bold", 28)
    cv.drawCentredString(w / 2, h - 235, str(cert.get("student_name") or "Learner"))

    cv.setFillColor(rl_colors.HexColor("#475569"))
    cv.setFont("Helvetica", 14)
    cv.drawCentredString(w / 2, h - 280, "has successfully completed all requirements for the course")

    cv.setFillColor(rl_colors.HexColor("#0F172A"))
    cv.setFont("Helvetica-Bold", 21)
    cv.drawCentredString(w / 2, h - 320, str(cert.get("course_title") or "Course"))

    cv.setFillColor(rl_colors.HexColor("#334155"))
    cv.setFont("Helvetica", 11.5)
    cv.drawCentredString(
        w / 2,
        h - 365,
        f"Completion: {cert.get('completion_pct', 100)}%   |   XP Earned: +{cert.get('xp_earned', 0)} XP   |   Certificate No: {cert.get('certificate_number')}",
    )

    cv.setFont("Helvetica", 10)
    cv.drawString(64, 75, f"Issued On: {str(cert.get('issued_at'))[:10]}")
    cv.drawRightString(w - 64, 75, f"Verification Token: {cert.get('verification_token')}")
    cv.save()
    buf.seek(0)
    return Response(
        content=buf.getvalue(),
        media_type="application/pdf",
        headers={"Content-Disposition": f'attachment; filename="{cert.get("certificate_number", "certificate")}.pdf"'},
    )


# ---------------------------------------------------------------------------
# 8. Phase 3: Enterprise Content Library, Content Health Engine,
#    Question Bank & Paper/Quiz Builder Endpoints
# ---------------------------------------------------------------------------

_BLOCKED_UPLOAD_EXTS = {"exe", "bat", "cmd", "sh", "ps1", "msi", "vbs", "dll", "scr", "com", "pif"}


def _infer_lms_resource_type(ext: str, mime: str) -> str:
    e = ext.lower()
    m = (mime or "").lower()
    if e in ("mp4", "webm", "mov", "mkv", "avi", "m4v") or m.startswith("video/"):
        return "video"
    if e in ("mp3", "wav", "m4a", "ogg", "aac", "flac") or m.startswith("audio/"):
        return "audio"
    if e in ("png", "jpg", "jpeg", "gif", "webp", "svg") or m.startswith("image/"):
        return "image"
    if e in ("ppt", "pptx", "odp", "key"):
        return "presentation"
    if e in ("zip", "h5p", "scorm"):
        return "scorm_xapi" if "scorm" in e else "interactive"
    if e in ("html", "htm", "json"):
        return "interactive"
    return "document"


@router.post("/studio/content-library-v2/upload")
async def upload_lms_content_library_file(
    file: UploadFile = File(...),
    title: Optional[str] = Form(None),
    description: Optional[str] = Form(""),
    resource_type: Optional[str] = Form(None),
    category_code: Optional[str] = Form(None),
    academic_session: Optional[str] = Form("2026-27"),
    subject_id: Optional[str] = Form(None),
    course_id: Optional[str] = Form(None),
    chapter_id: Optional[str] = Form(None),
    topic_id: Optional[str] = Form(None),
    tags: Optional[str] = Form(""),
    visibility: Optional[str] = Form("shared"),
    difficulty_level: Optional[str] = Form("basic"),
    language_code: Optional[str] = Form("EN"),
    copyright_attribution: Optional[str] = Form(""),
    allow_duplicate: bool = Form(False),
    replace_resource_id: Optional[str] = Form(None),
    notes: Optional[str] = Form(""),
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    """Validates, SHA-256 deduplicates, stores in Document Vault, and registers or versions an LMS Content Library asset."""
    _require_staff(user)
    import hashlib
    import mimetypes

    raw_bytes = await file.read()
    if not raw_bytes:
        raise HTTPException(status_code=400, detail="Uploaded file cannot be empty.")
    if len(raw_bytes) > 524288000:
        raise HTTPException(status_code=413, detail="Uploaded file exceeds 500 MB institutional limit.")

    orig_name = os.path.basename(file.filename or "resource.bin")
    ext = orig_name.rsplit(".", 1)[-1].lower() if "." in orig_name else "bin"
    if ext in _BLOCKED_UPLOAD_EXTS:
        raise HTTPException(status_code=400, detail=f"File extension '.{ext}' is blocked by security policy.")

    checksum = hashlib.sha256(raw_bytes).hexdigest()
    mime = file.content_type or mimetypes.guess_type(orig_name)[0] or "application/octet-stream"
    inferred_type = (resource_type or "").strip().lower() or _infer_lms_resource_type(ext, mime)

    # Save physical file into existing Document Vault directory + user_documents table
    doc_id = str(uuid.uuid4())
    storage_dir = os.path.join("assets", "documents", school_id)
    os.makedirs(storage_dir, exist_ok=True)
    storage_path = os.path.join(storage_dir, f"{doc_id}.{ext}")
    with open(storage_path, "wb") as fh:
        fh.write(raw_bytes)

    file_url = f"/api/lms/media/{doc_id}"
    resolved_title = (title or "").strip() or orig_name

    try:
        await exec_sql(
            """
            INSERT INTO public.user_documents (
                id, school_id, owner_id, created_by, title, description, file_name,
                file_type, mime_type, file_size, file_url, storage_path,
                category, access_type, version_number, module_key, entity_type
            )
            VALUES (
                %s::uuid, %s, %s::uuid, %s::uuid, %s, %s, %s,
                %s, %s, %s, %s, %s,
                'academic', %s, 1, 'lms', 'lms_resource'
            )
            ON CONFLICT DO NOTHING;
            """,
            (
                doc_id, school_id, str(user["id"]), str(user["id"]), resolved_title, description or "",
                orig_name, inferred_type, mime, len(raw_bytes), file_url, storage_path,
                visibility or "shared",
            ),
            fetch=False,
        )
    except Exception:
        # Cleanly degrade without broken FK if document vault insert is unavailable
        doc_id = None
        file_url = f"/assets/documents/{school_id}/{os.path.basename(storage_path)}"

    tags_list = [t.strip() for t in (tags or "").split(",") if t.strip()]
    if replace_resource_id:
        rid = _require_uuid(replace_resource_id, "Resource")
        res = await _call_proc(
            "SELECT public.fn_lms_content_library_ops(%s::uuid, %s::uuid, %s, 'replace_file', %s::jsonb) AS res;",
            (
                school_id, str(user["id"]), str(user.get("role") or "teacher"),
                json.dumps({
                    "resource_id": rid,
                    "document_id": doc_id,
                    "file_url": file_url,
                    "file_name": orig_name,
                    "file_size_bytes": len(raw_bytes),
                    "checksum_sha256": checksum,
                    "notes": notes or "Replaced file",
                }),
            ),
        )
        return {"success": True, "data": {**res, "document_id": doc_id, "file_url": file_url, "file_name": orig_name}}

    res = await _call_proc(
        "SELECT public.fn_lms_content_library_ops(%s::uuid, %s::uuid, %s, 'create_resource', %s::jsonb) AS res;",
        (
            school_id, str(user["id"]), str(user.get("role") or "teacher"),
            json.dumps({
                "title": resolved_title,
                "description": description or "",
                "resource_type": inferred_type,
                "category_code": category_code,
                "academic_session": academic_session or "2026-27",
                "subject_id": _uuid_or_none(subject_id, "Subject"),
                "course_id": _uuid_or_none(course_id, "Course"),
                "chapter_id": _uuid_or_none(chapter_id, "Module"),
                "topic_id": _uuid_or_none(topic_id, "Lesson"),
                "document_id": doc_id,
                "file_url": file_url,
                "file_name": orig_name,
                "file_size_bytes": len(raw_bytes),
                "mime_type": mime,
                "checksum_sha256": checksum,
                "tags": tags_list,
                "visibility": visibility or "shared",
                "difficulty_level": difficulty_level or "basic",
                "language_code": language_code or "EN",
                "copyright_attribution": copyright_attribution or "",
                "allow_duplicate": allow_duplicate,
            }),
        ),
    )
    return {"success": True, "data": {**res, "document_id": doc_id, "file_url": file_url, "file_name": orig_name}}


@router.post("/studio/content-library-v2/export")
async def export_lms_content_library_metadata(
    format: str = Query("csv"),
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    body = {**(payload or {}), "page": 1, "page_size": 100}
    data = await _call_proc(
        "SELECT public.fn_lms_content_library_ops(%s::uuid, %s::uuid, %s, 'overview', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(body)),
    )
    items = data.get("items") or []
    headers = ["Title", "Type", "Category", "Subject", "File Name", "Size Bytes", "Usage Count", "Status", "Review Status", "Uploaded By", "Created On"]
    rows = [
        [
            it.get("title", ""), it.get("resource_type", ""), it.get("category_code", ""),
            it.get("subject_name", ""), it.get("file_name", ""), it.get("file_size_bytes", 0),
            it.get("usage_count", 0), it.get("publication_status", ""), it.get("review_status", ""),
            it.get("uploader_name", ""), str(it.get("created_at", ""))[:19],
        ]
        for it in items
    ]
    if format.lower() == "xlsx":
        return Response(
            content=build_xlsx_bytes([{"name": "Content Library", "headers": headers, "rows": rows}]),
            media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            headers={"Content-Disposition": 'attachment; filename="lms_content_library.xlsx"'},
        )
    return Response(
        content=build_csv_bytes(headers, rows),
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": 'attachment; filename="lms_content_library.csv"'},
    )


@router.post("/studio/content-library-v2/{action}")
async def run_lms_content_library_v2(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_content_library_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.post("/studio/content-health/export")
async def export_lms_content_health_report(
    format: str = Query("csv"),
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_content_health_engine(%s::uuid, %s::uuid, %s, 'scan_and_overview', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(payload or {})),
    )
    issues = data.get("issues") or []
    headers = ["Severity", "Issue Title", "Entity Type", "Entity", "Course", "Module", "Status", "Assignee", "Recommended Action"]
    rows = [
        [
            it.get("severity", ""), it.get("issue_title", ""), it.get("entity_type", ""),
            it.get("entity_title", ""), it.get("course_title", ""), it.get("chapter_title", ""),
            it.get("status", ""), it.get("assignee_name", ""), it.get("recommended_action", ""),
        ]
        for it in issues
    ]
    if format.lower() == "xlsx":
        return Response(
            content=build_xlsx_bytes([{"name": "Content Health Issues", "headers": headers, "rows": rows}]),
            media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            headers={"Content-Disposition": 'attachment; filename="lms_content_health_report.xlsx"'},
        )
    if format.lower() == "pdf":
        from reportlab.lib.pagesizes import A4
        from reportlab.pdfgen import canvas as rl_canvas
        buf = io.BytesIO()
        w, h = A4
        cv = rl_canvas.Canvas(buf, pagesize=A4)
        cv.setFont("Helvetica-Bold", 16)
        cv.drawString(40, h - 50, "EduSHAMIIT LMS Content Health & Quality Report")
        kpis = data.get("kpis") or {}
        cv.setFont("Helvetica", 11)
        cv.drawString(
            40, h - 74,
            f"Health Score: {kpis.get('health_score', 100)}%   |   Critical: {kpis.get('critical_issues', 0)}   |   Warnings: {kpis.get('warnings', 0)}   |   Resolved: {kpis.get('resolved_issues', 0)}",
        )
        y = h - 110
        cv.setFont("Helvetica-Bold", 10)
        cv.drawString(40, y, "Detected Issues:")
        y -= 18
        cv.setFont("Helvetica", 9)
        for it in issues[:32]:
            if y < 60:
                cv.showPage()
                y = h - 50
            line = f"[{str(it.get('severity', '')).upper()}] {it.get('issue_title', '')} — {it.get('entity_title', '')} ({it.get('course_title', '-')})"
            cv.drawString(44, y, line[:98])
            y -= 14
        cv.save()
        buf.seek(0)
        return Response(
            content=buf.getvalue(),
            media_type="application/pdf",
            headers={"Content-Disposition": 'attachment; filename="lms_content_health_report.pdf"'},
        )
    return Response(
        content=build_csv_bytes(headers, rows),
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": 'attachment; filename="lms_content_health_report.csv"'},
    )


@router.post("/studio/content-health/{action}")
async def run_lms_content_health(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_content_health_engine(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.post("/studio/question-bank/import")
async def import_lms_question_bank(
    action: str = Form("commit"),
    course_id: Optional[str] = Form(None),
    subject_id: Optional[str] = Form(None),
    file: UploadFile = File(...),
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    """Parses CSV/XLSX Question Bank file, previews or commits validated questions with duplicate detection."""
    _require_staff(user)
    raw_bytes = await file.read()
    _, rows = parse_tabular_bytes(raw_bytes, file.filename or "questions.csv")
    if not rows:
        raise HTTPException(status_code=400, detail="Uploaded question file contains no rows.")

    cid = _uuid_or_none(course_id, "Course")
    sid = _uuid_or_none(subject_id, "Subject")

    existing_rows = await exec_sql(
        "SELECT LOWER(TRIM(question_text)) AS qt FROM public.question_bank WHERE school_id = %s::uuid AND deleted_at IS NULL;",
        (school_id,),
    )
    existing_set = {r["qt"] for r in existing_rows if r.get("qt")}
    seen_in_file: Set[str] = set()

    preview_rows: List[Dict[str, Any]] = []
    valid_rows: List[Dict[str, Any]] = []
    duplicate_rows: List[Dict[str, Any]] = []
    failed_rows: List[Dict[str, Any]] = []

    for idx, r in enumerate(rows, start=2):
        qtext = str(r.get("question_text") or r.get("question") or r.get("prompt") or "").strip()
        if len(qtext) < 3:
            failed_rows.append({"row": idx, "reason": "Missing question_text"})
            continue
        qnorm = qtext.lower()
        if qnorm in existing_set or qnorm in seen_in_file:
            duplicate_rows.append({"row": idx, "question_text": qtext[:80], "reason": "Duplicate question"})
            continue
        seen_in_file.add(qnorm)

        qtype = str(r.get("question_type") or r.get("type") or "mcq").strip().lower()
        diff = str(r.get("difficulty") or "medium").strip().lower()
        marks_raw = str(r.get("marks") or "1").strip()
        try:
            marks = max(1, int(float(marks_raw)))
        except Exception:
            marks = 1

        opts = [
            str(r.get(k) or "").strip()
            for k in ("option_a", "option_b", "option_c", "option_d", "a", "b", "c", "d")
            if str(r.get(k) or "").strip()
        ]
        correct = str(r.get("correct_answer") or r.get("answer") or (opts[0] if opts else "")).strip()
        item_payload = {
            "question_text": qtext,
            "question_type": qtype,
            "difficulty": diff,
            "marks": marks,
            "options": opts,
            "correct_answer": correct,
            "chapter": str(r.get("chapter") or r.get("module") or "").strip(),
            "topic": str(r.get("topic") or "").strip(),
            "explanation": str(r.get("explanation") or "").strip(),
            "course_id": cid,
            "subject_id": sid,
            "status": str(r.get("status") or "approved").strip().lower(),
        }
        valid_rows.append(item_payload)
        preview_rows.append({"row": idx, **item_payload})

    if action.lower() == "preview":
        return {
            "success": True,
            "data": {
                "total_rows": len(rows),
                "valid_count": len(valid_rows),
                "duplicate_count": len(duplicate_rows),
                "failed_count": len(failed_rows),
                "preview": preview_rows[:25],
                "duplicates": duplicate_rows[:25],
                "failed": failed_rows[:25],
            },
        }

    imported = 0
    for item in valid_rows:
        await _call_proc(
            "SELECT public.fn_lms_studio_qb_ops(%s::uuid, %s::uuid, %s, 'save_question', %s::jsonb) AS res;",
            (school_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(item)),
        )
        imported += 1

    return {
        "success": True,
        "data": {
            "total_rows": len(rows),
            "imported_count": imported,
            "duplicate_count": len(duplicate_rows),
            "failed_count": len(failed_rows),
            "failed_rows": failed_rows[:50],
            "duplicate_rows": duplicate_rows[:50],
        },
    }


@router.post("/studio/question-bank/export")
async def export_lms_question_bank(
    format: str = Query("csv"),
    include_answers: bool = Query(False),
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    body = {**(payload or {}), "page": 1, "page_size": 100}
    data = await _call_proc(
        "SELECT public.fn_lms_studio_qb_ops(%s::uuid, %s::uuid, %s, 'overview', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(body)),
    )
    items = data.get("items") or []
    headers = ["Code", "Question", "Type", "Difficulty", "Subject", "Course", "Module", "Marks", "Status", "Usage"]
    if include_answers:
        headers.extend(["Correct Answer", "Explanation"])
    rows = []
    for it in items:
        row = [
            it.get("question_code", ""), it.get("question_text", ""), it.get("question_type", ""),
            it.get("difficulty", ""), it.get("subject_name", ""), it.get("course_title", ""),
            it.get("module_title", ""), it.get("marks", 1), it.get("status", ""), it.get("usage_count", 0),
        ]
        if include_answers:
            row.extend([it.get("correct_answer", ""), it.get("explanation", "")])
        rows.append(row)

    if format.lower() == "xlsx":
        return Response(
            content=build_xlsx_bytes([{"name": "Question Bank", "headers": headers, "rows": rows}]),
            media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            headers={"Content-Disposition": 'attachment; filename="lms_question_bank.xlsx"'},
        )
    return Response(
        content=build_csv_bytes(headers, rows),
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": 'attachment; filename="lms_question_bank.csv"'},
    )


@router.post("/studio/question-bank/{action}")
async def run_lms_studio_qb(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_qb_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.get("/studio/paper-builder/{exam_id}/pdf")
async def download_lms_paper_pdf(
    exam_id: str,
    copy_type: str = Query("student"),
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    """Generates printable Student Question Paper PDF or Teacher Answer Key PDF."""
    _require_staff(user)
    eid = _require_uuid(exam_id, "Assessment")
    detail = await _call_proc(
        "SELECT public.fn_lms_studio_paper_builder_ops(%s::uuid, %s::uuid, %s, 'get_detail', %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps({"exam_id": eid})),
    )
    exam = detail.get("exam") or {}
    sections = detail.get("sections") or []
    questions = detail.get("questions") or []
    is_answer_key = copy_type.lower() == "answer_key"

    from reportlab.lib.pagesizes import A4
    from reportlab.pdfgen import canvas as rl_canvas

    buf = io.BytesIO()
    w, h = A4
    cv = rl_canvas.Canvas(buf, pagesize=A4)
    cv.setFont("Helvetica-Bold", 16)
    cv.drawCentredString(w / 2, h - 46, str(exam.get("title") or "Question Paper"))
    cv.setFont("Helvetica", 10.5)
    mode_lbl = "TEACHER ANSWER KEY & MARKING SCHEME" if is_answer_key else "STUDENT QUESTION PAPER"
    cv.drawCentredString(
        w / 2, h - 66,
        f"{mode_lbl}   |   Duration: {exam.get('duration_minutes', 60)} mins   |   Max Marks: {exam.get('total_marks', 100)}",
    )
    y = h - 98
    sec_map = {str(s.get("id")): s for s in sections}
    printed_secs: Set[str] = set()

    for idx, q in enumerate(questions, start=1):
        sid = str(q.get("section_id") or "")
        if sid and sid not in printed_secs and sid in sec_map:
            printed_secs.add(sid)
            if y < 90:
                cv.showPage()
                y = h - 50
            cv.setFont("Helvetica-Bold", 11.5)
            cv.drawString(42, y, f"{sec_map[sid].get('name', 'Section')} ({sec_map[sid].get('max_marks', '')} marks)")
            y -= 18

        if y < 85:
            cv.showPage()
            y = h - 50
        cv.setFont("Helvetica-Bold", 10)
        cv.drawString(44, y, f"Q{idx}. ({q.get('marks', 1)} marks) {str(q.get('question_text') or '')[:92]}")
        y -= 14
        opts = q.get("options") or []
        if isinstance(opts, list) and opts:
            cv.setFont("Helvetica", 9.5)
            for oi, opt in enumerate(opts[:6]):
                cv.drawString(60, y, f"{chr(65 + oi)}) {str(opt)[:84]}")
                y -= 13
        if is_answer_key:
            cv.setFont("Helvetica-Oblique", 9.5)
            cv.drawString(60, y, f"Answer: {q.get('correct_answer') or '-'}  |  {str(q.get('explanation') or '')[:70]}")
            y -= 15
        y -= 6

    cv.save()
    buf.seek(0)
    fname = f"paper_{eid[:8]}_{'answer_key' if is_answer_key else 'student'}.pdf"
    return Response(
        content=buf.getvalue(),
        media_type="application/pdf",
        headers={"Content-Disposition": f'attachment; filename="{fname}"'},
    )


@router.post("/studio/paper-builder/{action}")
async def run_lms_studio_paper_builder(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    school_id: str = Depends(require_school_id),
):
    _require_staff(user)
    body = payload or {}
    data = await _call_proc(
        "SELECT public.fn_lms_studio_paper_builder_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (school_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(body)),
    )
    # Push notification when assessment is published/scheduled to enrolled or targeted students
    is_publish_ev = action.lower() in ("publish", "schedule") or (
        action.lower() == "save_full_assessment" and str(body.get("publish_mode") or "").lower() in ("publish", "schedule")
    )
    eid = data.get("exam_id") or body.get("exam_id")
    if is_publish_ev and eid:
        try:
            enr_rows = await exec_sql(
                """
                SELECT DISTINCT en.student_id::TEXT AS sid
                FROM public.lms_course_enrollments en
                JOIN public.exams e ON e.id = %s::uuid
                WHERE en.school_id = %s::uuid AND en.deleted_at IS NULL
                  AND (e.course_id IS NULL OR en.course_id = e.course_id)
                LIMIT 200;
                """,
                (str(eid), school_id),
            )
            title = str(body.get("title") or "New LMS Quiz / Paper Published")
            for row in enr_rows:
                await _push_notification(
                    school_id,
                    str(row["sid"]),
                    "New Assessment Available",
                    f"{title} is now open for attempt.",
                    ref_id=str(eid),
                    ref_type="lms_assessment",
                )
        except Exception:
            pass
    return {"success": True, "data": data}
