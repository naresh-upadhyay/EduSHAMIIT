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
import logging
import os
import re
import uuid
from typing import Any, Dict, List, Optional, Set, Union

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, Response, UploadFile, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse, RedirectResponse
from pydantic import BaseModel, Field

from app.middleware.auth import get_current_user, require_institute_id, require_module_rbac
from app.services.subscription_service import consume_storage_quota, ensure_quota_available
from app.services.badge_rules import evaluate_and_update_student_badges
from app.services.bulk_spreadsheet import build_csv_bytes, build_xlsx_bytes, parse_tabular_bytes
from app.services.exam_monitoring_ws import authenticate_ws_jwt
from app.services.exam_review_service import evaluate_question_response
from app.services.lms_media_service import (
    generate_lms_audio_wav,
    generate_lms_image_png,
    generate_lms_pdf_bytes,
)
from app.services.xp_engine import award_xp_event, exec_sql

logger = logging.getLogger("edushamiit.lms")
router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("lms.screen.home.view", "lms.screen.home.read", "lms.screen.course_detail.view", "lms.screen.studio.view", "academic_teacher_portal.screen.lms.view", "academic_student_portal.screen.lms.view", "academic_student_portal.screen.courses.view"),
        create_keys=("lms.screen.home.create", "lms.screen.studio.create", "lms.screen.course_detail.create", "academic_teacher_portal.screen.lms.create"),
        update_keys=("lms.screen.home.update", "lms.screen.studio.update", "lms.screen.course_detail.update", "academic_teacher_portal.screen.lms.update"),
        delete_keys=("lms.screen.home.delete", "lms.screen.studio.delete", "lms.screen.course_detail.delete", "academic_teacher_portal.screen.lms.delete"),
        public_path_prefixes=("/api/lms/assets/", "/api/v1/lms/assets/"),
        block_non_staff_writes=True,
        student_allowed_post_suffixes=("/progress", "/quiz/submit", "/bookmarks/toggle", "/notes", "/discussions", "/react", "/rating"),
    ))])
_LMS_TEACHING_ROLES: Set[str] = {
    "super_admin",
    "admin",
    "principal",
    "vice_principal",
    "academic_coordinator",
    "coordinator",
    "reviewer",
    "hod",
    "teacher",
    "instructor",
    "faculty",
}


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
    try:
        cid = str(uuid.UUID(str(course_id).strip()))
    except Exception:
        await websocket.close(code=4404, reason="Invalid course ID")
        return

    user = authenticate_ws_jwt(websocket)
    if not user:
        await websocket.close(code=4401, reason="Unauthorized")
        return

    token_institute = str(user.get("institute_id") or "").strip()
    req_institute = str(websocket.query_params.get("institute_id") or token_institute).strip()
    user_role = str(user.get("role") or "student").lower()
    if not req_institute or (
        token_institute
        and req_institute != token_institute
        and user_role not in ("super_admin", "superadmin", "platform_admin")
    ):
        await websocket.close(code=4403, reason="Forbidden institute context")
        return
    institute_id = req_institute

    try:
        rows = await exec_sql(
            "SELECT public.fn_lms_can_student_access_course(%s::uuid, %s::uuid, %s::uuid, %s) AS ok;",
            (institute_id, cid, str(user["id"]), str(user.get("role") or "student")),
        )
        allowed = bool(rows and rows[0].get("ok"))
    except Exception as exc:
        logger.warning("LMS WS access check failed: %s", exc)
        allowed = False

    if not allowed:
        await websocket.close(code=4403, reason="Forbidden")
        return

    room_id = f"{institute_id}:{cid}"
    await lms_realtime_hub.connect(room_id, websocket)
    try:
        while True:
            msg = await websocket.receive_text()
            if msg == "ping":
                await websocket.send_text("pong")
    except WebSocketDisconnect:
        lms_realtime_hub.disconnect(room_id, websocket)
    except Exception:
        lms_realtime_hub.disconnect(room_id, websocket)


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
    role = str(user.get("role") or "student").strip().lower()
    return role in _LMS_TEACHING_ROLES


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
    institute_id: str,
    user_id: Union[str, List[str], Set[str]],
    title: str,
    message: str,
    ref_id: Optional[str] = None,
    ref_type: str = "lms",
    actor_id: Optional[str] = None,
) -> None:
    """Deliver notification(s) to one or more users cleanly via DB stored procedure."""
    if isinstance(user_id, (list, tuple, set)):
        raw_ids = [str(x).strip() for x in user_id if x]
    else:
        raw_ids = [str(user_id).strip()] if user_id else []

    valid_ids: List[str] = []
    for cand in raw_ids:
        try:
            valid_ids.append(str(uuid.UUID(cand)))
        except Exception:
            continue
    if not valid_ids:
        return

    ref_uuid: Optional[str] = None
    if ref_id:
        try:
            ref_uuid = str(uuid.UUID(str(ref_id).strip()))
        except Exception:
            ref_uuid = None

    try:
        from app.services.notification_hub import emit_batch_notifications
        await emit_batch_notifications(
            user_ids=valid_ids,
            title=title,
            message=message,
            notif_type=ref_type or "lms",
            category="LMS",
            priority="normal",
            institute_id=institute_id,
            reference_id=ref_uuid,
            reference_type=ref_type or "lms",
            action_url=f"/admin/lms?course_id={ref_uuid}" if ref_uuid and "course" in (ref_type or "") else "/admin/lms",
            portal_scope="all",
            actor_id=actor_id,
        )
    except Exception as exc:
        logger.warning("LMS notification delivery skipped (%s): %s", ref_type, exc)


# ---------------------------------------------------------------------------
# 1. Context, Dynamic Filters & Discovery (General, Subject, Class-Section)
# ---------------------------------------------------------------------------
@router.get("/context")
async def get_lms_context(
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_get_student_context(%s::uuid, %s::uuid, %s) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student")),
    )
    return {"success": True, "data": data}


@router.get("/filters")
async def get_lms_filters(
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_get_filter_options(%s::uuid) AS res;",
        (institute_id,),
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
    institute_id: str = Depends(require_institute_id),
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
            institute_id,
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
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_get_course_detail(%s::uuid, %s::uuid, %s::uuid, %s) AS res;",
        (institute_id, cid, str(user["id"]), str(user.get("role") or "student")),
    )
    return {"success": True, "data": data}


@router.get("/courses/{course_id}/lessons/{topic_id}")
async def get_lms_lesson_detail(
    course_id: str,
    topic_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(course_id, "Course")
    tid = _require_uuid(topic_id, "Lesson")
    data = await _call_proc(
        "SELECT public.fn_lms_get_lesson_detail(%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s) AS res;",
        (institute_id, cid, tid, str(user["id"]), str(user.get("role") or "student")),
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
    institute_id: str = Depends(require_institute_id),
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
            institute_id,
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
                institute_id=institute_id,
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
        except Exception as exc:
            logger.warning("LMS lesson XP award failed (topic=%s, user=%s): %s", tid, uid, exc)

    if res.get("completed"):
        try:
            await exec_sql(
                "SELECT public.fn_evaluate_and_update_student_badges(%s::uuid, %s::uuid);",
                (institute_id, uid),
            )
        except Exception as exc:
            logger.warning("LMS badge evaluation failed (user=%s): %s", uid, exc)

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
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(course_id, "Course")
    tid = _require_uuid(topic_id, "Lesson")
    data = await _call_proc(
        "SELECT public.fn_lms_get_topic_quiz_bundle(%s::uuid, %s::uuid, %s::uuid, %s::uuid) AS res;",
        (institute_id, cid, tid, str(user["id"])),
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


def _parse_match_pairs(val: Any) -> Dict[str, str]:
    if isinstance(val, dict):
        return {str(k).strip().lower(): str(v).strip().lower() for k, v in val.items() if str(k).strip()}
    if isinstance(val, str):
        s = val.strip()
        if s.startswith("{"):
            try:
                parsed = json.loads(s)
                if isinstance(parsed, dict):
                    return {str(k).strip().lower(): str(v).strip().lower() for k, v in parsed.items() if str(k).strip()}
            except Exception:
                pass
        out: Dict[str, str] = {}
        for part in re.split(r"[;\n]+", s):
            if "=" in part:
                k, v = part.split("=", 1)
                if k.strip():
                    out[k.strip().lower()] = v.strip().lower()
        return out
    return {}


def _evaluate_lms_quiz_question(
    q: Dict[str, Any],
    ans: Any,
    negative_marking_enabled: bool = False,
) -> Dict[str, Any]:
    """Evaluate MCQ/TF/Numerical/Fill-blank/Multi-select/Match & Subjective responses for LMS quizzes."""
    q_type = str(q.get("question_type") or "mcq").lower().strip()
    max_marks = float(q.get("marks") or 1.0)
    neg_marks = max(0.0, float(q.get("negative_marks") or 0.0)) if negative_marking_enabled else 0.0

    if q_type in ("match_following", "matching", "match_the_following"):
        u_map = _parse_match_pairs(ans)
        c_map = _parse_match_pairs(q.get("correct_answer") or q.get("model_answer"))
        if not c_map and isinstance(q.get("options"), list):
            c_map = {
                str(o.get("left") or "").strip().lower(): str(o.get("right") or "").strip().lower()
                for o in q["options"]
                if isinstance(o, dict) and str(o.get("left") or "").strip()
            }
        if not u_map:
            return {"status": "skipped", "marks_obtained": 0.0, "is_correct": False}
        if c_map:
            matched = sum(1 for k, v in c_map.items() if u_map.get(k, "") == v)
            total_p = len(c_map)
            if matched == total_p:
                return {"status": "correct", "marks_obtained": round(max_marks, 2), "is_correct": True}
            if matched > 0:
                return {"status": "partial", "marks_obtained": round(max_marks * (matched / total_p), 2), "is_correct": False}
            return {"status": "incorrect", "marks_obtained": round(-neg_marks, 2) if neg_marks > 0 else 0.0, "is_correct": False}

    ev = evaluate_question_response(q, ans)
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
                if len(t) >= 2 and t not in _STOPWORDS
            ]
            ans_tokens = set(re.findall(r"[a-z0-9]+", ans_str.lower()))
            if ans_str.lower() == canonical_correct.lower() or (
                canonical_correct.lower() in ans_str.lower() and len(canonical_correct) >= 3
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
                ok = canonical_correct.lower() in ans_str.lower()
                ev = {
                    **ev,
                    "status": "correct" if ok else "incorrect",
                    "marks_obtained": round(max_marks, 2) if ok else 0.0,
                    "is_correct": ok,
                }
        else:
            ev = {
                **ev,
                "status": "pending_review",
                "marks_obtained": 0.0,
                "is_correct": False,
                "pending_manual_review": True,
            }

    if neg_marks > 0 and str(ev.get("status") or "").lower() == "incorrect":
        ev = {**ev, "marks_obtained": round(-neg_marks, 2)}
    return ev


@router.post("/courses/{course_id}/lessons/{topic_id}/quiz/submit")
async def submit_lms_topic_quiz(
    course_id: str,
    topic_id: str,
    payload: LmsQuizSubmitRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(course_id, "Course")
    tid = _require_uuid(topic_id, "Lesson")
    uid = str(user["id"])

    # Atomic advisory-locked grading payload retrieval (enforces course/lesson lock, visibility & max_attempts)
    grading = await _call_proc(
        "SELECT public.fn_lms_get_quiz_grading_payload(%s::uuid, %s::uuid, %s::uuid, %s::uuid) AS res;",
        (institute_id, cid, tid, uid),
    )

    exam_info = grading.get("exam") or {}
    exam_id = str(exam_info.get("id") or "")
    if not exam_id:
        raise HTTPException(status_code=404, detail="Quiz exam not linked")

    q_rows = grading.get("questions") or []
    neg_enabled = bool(exam_info.get("negative_marking"))
    show_answers = bool(exam_info.get("show_correct_answers", True))
    show_expl = bool(exam_info.get("show_explanations", True))
    attempts_before = int(exam_info.get("attempts_used") or 0)
    max_attempts = max(1, int(exam_info.get("max_attempts") or 1))
    attempts_used = attempts_before + 1
    is_locked = _is_staff(user) is False and (attempts_used >= max_attempts or max_attempts == 1)
    can_retry = _is_staff(user) or (not is_locked and attempts_used < max_attempts)

    obtained = 0.0
    total_marks = 0.0
    correct_cnt = 0
    incorrect_cnt = 0
    unanswered_cnt = 0
    pending_review_cnt = 0
    per_question: List[Dict[str, Any]] = []

    for q in q_rows:
        qid = str(q["id"])
        ans = payload.answers.get(qid)
        ev = _evaluate_lms_quiz_question(q, ans, negative_marking_enabled=neg_enabled)
        pts = float(ev.get("marks_obtained") if ev.get("marks_obtained") is not None else ev.get("marks_awarded") or 0.0)
        st = str(ev.get("status") or "skipped")
        max_q_marks = float(q.get("marks") or 1)
        total_marks += max_q_marks
        obtained += pts
        if st == "correct":
            correct_cnt += 1
        elif st in ("unanswered", "skipped"):
            unanswered_cnt += 1
        elif st == "pending_review":
            pending_review_cnt += 1
        else:
            incorrect_cnt += 1
        canonical_correct = str(q.get("correct_answer") or q.get("model_answer") or "").strip()
        q_entry: Dict[str, Any] = {
            "question_id": qid,
            "question_text": q.get("question_text"),
            "question_type": q.get("question_type"),
            "student_answer": ans,
            "status": st,
            "marks_awarded": round(pts, 2),
            "max_marks": max_q_marks,
            "negative_marks": float(q.get("negative_marks") or 0) if neg_enabled else 0.0,
            "pending_manual_review": bool(ev.get("pending_manual_review")),
        }
        if show_answers or _is_staff(user):
            q_entry["correct_answer"] = canonical_correct
            q_entry["model_answer"] = q.get("model_answer") or canonical_correct
        if show_expl or _is_staff(user):
            q_entry["explanation"] = q.get("explanation") or ""
        per_question.append(q_entry)

    pct = round((max(0.0, obtained) * 100.0 / total_marks), 2) if total_marks > 0 else 0.0
    passing_marks = float(exam_info.get("passing_marks") or 0)
    passed = obtained >= passing_marks

    topic_info = grading.get("topic") or {}
    max_quiz_xp = int(exam_info.get("xp_reward") or topic_info.get("xp_reward") or 150)
    prop_xp = int(round(max_quiz_xp * (max(0.0, obtained) / total_marks))) if (total_marks > 0 and topic_info.get("award_xp", True)) else 0
    prop_xp = max(0, min(max_quiz_xp, prop_xp))

    eval_details = {
        "time_taken_seconds": max(0, payload.time_taken_seconds),
        "correct_count": correct_cnt,
        "incorrect_count": incorrect_cnt,
        "unanswered_count": unanswered_cnt,
        "pending_manual_review_count": pending_review_cnt,
        "negative_marking": neg_enabled,
        "total_marks": round(total_marks, 2),
        "percentage": pct,
        "xp_earned": prop_xp,
        "max_xp": max_quiz_xp,
        "attempt_number": attempts_used,
        "max_attempts": max_attempts,
        "is_locked": is_locked,
        "per_question": per_question,
    }

    sub_res = await _call_proc(
        "SELECT public.fn_lms_record_quiz_submission(%s::uuid, %s::uuid, %s::uuid, %s::jsonb, %s, %s, %s::jsonb) AS res;",
        (
            institute_id,
            exam_id,
            uid,
            json.dumps(payload.answers),
            round(obtained, 2),
            passed,
            json.dumps(eval_details),
        ),
    )
    sub_id = str(sub_res) if isinstance(sub_res, str) else str(uuid.uuid4())

    # Only mark quiz lesson complete when the student actually PASSES!
    prog_res = await _call_proc(
        "SELECT public.fn_lms_save_lesson_progress(%s::uuid, %s::uuid, %s::uuid, %s::uuid, 0, 0, 0, %s, %s, %s) AS res;",
        (institute_id, uid, cid, tid, 100 if passed else 50, min(300, max(0, payload.time_taken_seconds)), passed),
    )

    xp_awards = []
    if prop_xp > 0:
        try:
            xp_awards.append(
                await award_xp_event(
                    institute_id=institute_id,
                    recipient_id=uid,
                    rule_code="LMS_QUIZ_PASS",
                    amount=prop_xp,
                    source_type="lms_quiz",
                    source_id=tid,
                    idempotency_key=f"lms:quiz_score:{uid}:{tid}",
                    description=f"Quiz Score XP ({correct_cnt}/{len(q_rows)} correct): {exam_info.get('title', '')}",
                )
            )
        except Exception as exc:
            logger.warning("LMS quiz XP award failed (topic=%s, user=%s): %s", tid, uid, exc)

    for req in prog_res.get("award_requests") or []:
        rule = str(req.get("rule_code") or "")
        if rule in ("LMS_COURSE_COMPLETE", "LMS_CHAPTER_COMPLETE"):
            try:
                xp_awards.append(
                    await award_xp_event(
                        institute_id=institute_id,
                        recipient_id=uid,
                        rule_code=rule,
                        amount=int(req.get("amount") or 100),
                        source_type=req.get("source_type", "lms_course"),
                        source_id=str(req.get("source_id") or cid),
                        idempotency_key=req.get("idempotency_key"),
                        description=req.get("description") or f"Completed: {exam_info.get('title', '')}",
                    )
                )
            except Exception as exc:
                logger.warning("LMS course bonus XP failed (%s): %s", rule, exc)

    try:
        await _push_notification(
            institute_id,
            [uid],
            f"Quiz {'Passed' if passed else 'Submitted'}: {exam_info.get('title') or 'LMS Quiz'}",
            f"Score: {round(obtained, 2)}/{round(total_marks, 2)} ({pct}%){f' • +{prop_xp} XP' if prop_xp > 0 else ''}",
            ref_id=cid,
            ref_type="lms_course",
            actor_id=uid,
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
            "is_locked": is_locked,
            "can_retry": can_retry,
            "attempts_used": attempts_used,
            "max_attempts": max_attempts,
            "xp_earned": prop_xp,
            "max_xp": max_quiz_xp,
            "correct_count": correct_cnt,
            "incorrect_count": incorrect_cnt,
            "unanswered_count": unanswered_cnt,
            "pending_manual_review_count": pending_review_cnt,
            "show_correct_answers": show_answers,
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
    institute_id: str = Depends(require_institute_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_toggle_bookmark(%s::uuid, %s::uuid, %s, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), payload.item_type, payload.item_id, payload.title, json.dumps(payload.metadata)),
    )
    return {"success": True, "data": data}


@router.get("/notes")
async def list_lms_notes(
    course_id: Optional[str] = Query(None),
    topic_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    data = await _call_proc(
        """
        SELECT public.fn_lms_notes_crud(
            %s::uuid, %s::uuid, 'list', NULL, %s::uuid, %s::uuid,
            NULL, NULL, NULL, NULL, '#FEF08A', NULL, FALSE, %s
        ) AS res;
        """,
        (institute_id, str(user["id"]), _uuid_or_none(course_id, "Course"), _uuid_or_none(topic_id, "Lesson"), search),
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
    institute_id: str = Depends(require_institute_id),
):
    data = await _call_proc(
        """
        SELECT public.fn_lms_notes_crud(
            %s::uuid, %s::uuid, 'create', NULL, %s::uuid, %s::uuid,
            %s, %s, %s, %s, %s, %s, %s, NULL
        ) AS res;
        """,
        (
            institute_id,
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
    institute_id: str = Depends(require_institute_id),
):
    nid = _require_uuid(note_id, "Note")
    data = await _call_proc(
        """
        SELECT public.fn_lms_notes_crud(
            %s::uuid, %s::uuid, 'update', %s::uuid, NULL, NULL,
            %s, %s, NULL, NULL, %s, NULL, %s, NULL
        ) AS res;
        """,
        (institute_id, str(user["id"]), nid, payload.title, payload.note_text, payload.highlight_color, payload.is_pinned),
    )
    return {"success": True, "data": data}


@router.delete("/notes/{note_id}")
async def delete_lms_note(
    note_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    nid = _require_uuid(note_id, "Note")
    data = await _call_proc(
        "SELECT public.fn_lms_notes_crud(%s::uuid, %s::uuid, 'delete', %s::uuid) AS res;",
        (institute_id, str(user["id"]), nid),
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
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        """
        SELECT public.fn_lms_discussions_crud(
            %s::uuid, %s::uuid, %s, 'list', %s::uuid, NULL, NULL, NULL,
            %s, NULL, NULL, NULL, NULL, NULL, %s, %s, %s
        ) AS res;
        """,
        (institute_id, str(user["id"]), str(user.get("role") or "student"), cid, post_kind, search, page, page_size),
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
    institute_id: str = Depends(require_institute_id),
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
            institute_id,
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
            institute_id,
            str(teacher_id),
            "New Student Q&A Question",
            f"A student posted a question: {(payload.title or payload.body)[:80]}",
            cid,
            "lms_qa",
        )
    await lms_realtime_hub.broadcast(
        f"{institute_id}:{cid}",
        {"type": "discussion_created", "course_id": cid, "post_kind": payload.post_kind},
    )
    return {"success": True, "data": data}


class DiscussionUpdateRequest(BaseModel):
    title: Optional[str] = None
    body: str


@router.put("/discussions/{discussion_id}")
async def update_lms_discussion(
    discussion_id: str,
    payload: DiscussionUpdateRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    did = _require_uuid(discussion_id, "Post")
    data = await _call_proc(
        """
        SELECT public.fn_lms_discussions_crud(
            %s::uuid, %s::uuid, %s, 'update', %s::uuid, NULL, %s::uuid, NULL,
            'discussion', %s, %s
        ) AS res;
        """,
        (institute_id, str(user["id"]), str(user.get("role") or "student"), did, did, payload.title, payload.body),
    )
    return {"success": True, "data": data}


@router.delete("/discussions/{discussion_id}")
async def delete_lms_discussion(
    discussion_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    did = _require_uuid(discussion_id, "Post")
    data = await _call_proc(
        "SELECT public.fn_lms_discussions_crud(%s::uuid, %s::uuid, %s, 'delete', %s::uuid, NULL, %s::uuid) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), did, did),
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
    institute_id: str = Depends(require_institute_id),
):
    did = _require_uuid(discussion_id, "Post")
    data = await _call_proc(
        """
        SELECT public.fn_lms_discussions_crud(
            %s::uuid, %s::uuid, %s, 'react', %s::uuid, NULL, %s::uuid, NULL,
            'discussion', NULL, NULL, NULL, %s, %s
        ) AS res;
        """,
        (institute_id, str(user["id"]), str(user.get("role") or "student"), did, did, payload.reaction_type, payload.reason),
    )
    return {"success": True, "data": data}


class DiscussionModerateRequest(BaseModel):
    action: str = "pin"


@router.post("/discussions/{discussion_id}/moderate")
async def moderate_lms_discussion(
    discussion_id: str,
    payload: DiscussionModerateRequest,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    did = _require_uuid(discussion_id, "Post")
    data = await _call_proc(
        """
        SELECT public.fn_lms_discussions_crud(
            %s::uuid, %s::uuid, %s, 'moderate', %s::uuid, NULL, %s::uuid, NULL,
            'discussion', NULL, NULL, NULL, %s
        ) AS res;
        """,
        (institute_id, str(user["id"]), str(user.get("role") or "student"), did, did, payload.action),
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
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_rate_course(%s::uuid, %s::uuid, %s::uuid, %s, %s) AS res;",
        (institute_id, str(user["id"]), cid, payload.rating, payload.review),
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
    institute_id: str = Depends(require_institute_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_report_issue(%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s) AS res;",
        (
            institute_id,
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
    institute_id: str = Depends(require_institute_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_upsert_daily_goal(%s::uuid, %s::uuid, %s) AS res;",
        (institute_id, str(user["id"]), payload.daily_goal_target),
    )
    return {"success": True, "data": data}


@router.post("/manage/courses/{course_id}/lessons/{topic_id}/quiz")
async def attach_lms_lesson_quiz(
    course_id: str,
    topic_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(course_id, "Course")
    tid = _require_uuid(topic_id, "Lesson")
    data = await _call_proc(
        "SELECT public.fn_lms_attach_quiz_to_lesson(%s::uuid, %s::uuid, %s, %s::uuid, %s::uuid, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), cid, tid, json.dumps(payload)),
    )
    return {"success": True, "data": data}


# ---------------------------------------------------------------------------
# 5. Teacher / Admin LMS Authoring Studio & Assignments
# ---------------------------------------------------------------------------
@router.get("/manage/courses")
async def list_managed_courses(
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'list_teacher_courses', '{}'::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student")),
    )
    return {"success": True, "data": data}


@router.post("/manage/courses")
async def create_managed_course(
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'create_course', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps(payload)),
    )
    return {"success": True, "data": data}


@router.put("/manage/courses/{course_id}")
async def update_managed_course(
    course_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(course_id, "Course")
    body = {**payload, "course_id": cid}
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'update_course', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps(body)),
    )
    return {"success": True, "data": data}


@router.delete("/manage/courses/{course_id}")
async def delete_managed_course(
    course_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'delete_course', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({"course_id": cid})),
    )
    return {"success": True, "data": data}


@router.post("/manage/courses/{course_id}/chapters")
async def create_managed_chapter(
    course_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'create_chapter', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({**payload, "course_id": cid})),
    )
    return {"success": True, "data": data}


@router.post("/manage/courses/{course_id}/lessons")
async def create_managed_lesson(
    course_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'create_lesson', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({**payload, "course_id": cid})),
    )
    return {"success": True, "data": data}


@router.put("/manage/lessons/{topic_id}")
async def update_managed_lesson(
    topic_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    tid = _require_uuid(topic_id, "Lesson")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'update_lesson', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({**payload, "topic_id": tid})),
    )
    return {"success": True, "data": data}


@router.delete("/manage/lessons/{topic_id}")
async def delete_managed_lesson(
    topic_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    tid = _require_uuid(topic_id, "Lesson")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'delete_lesson', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({"topic_id": tid})),
    )
    return {"success": True, "data": data}


@router.post("/manage/lessons/reorder")
async def reorder_managed_lessons(
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'reorder_lessons', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps(payload)),
    )
    return {"success": True, "data": data}


@router.post("/manage/courses/{course_id}/resources")
async def add_managed_resource(
    course_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_manage_course(%s::uuid, %s::uuid, %s, 'add_resource', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({**payload, "course_id": cid})),
    )
    return {"success": True, "data": data}


@router.get("/manage/assignments")
async def list_lms_teacher_assignments(
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_assignments_ops(%s::uuid, %s::uuid, %s, 'list', '{}'::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student")),
    )
    return {"success": True, "data": data}


@router.post("/manage/assignments")
async def create_lms_teacher_assignment(
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_assignments_ops(%s::uuid, %s::uuid, %s, 'create', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps(payload)),
    )
    title = str(payload.get("title") or "New Learning Assignment")
    recips = [str(sid) for sid in (data.get("notify_student_ids") or []) if sid]
    if recips:
        await _push_notification(
            institute_id,
            recips,
            "New Teacher Learning Assignment",
            f"{title} has been assigned to your class.",
            data.get("assignment_id"),
            "lms_assignment",
            actor_id=str(user["id"]),
        )
    return {"success": True, "data": data}


@router.delete("/manage/assignments/{assignment_id}")
async def delete_lms_teacher_assignment(
    assignment_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    aid = _require_uuid(assignment_id, "Assignment")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_assignments_ops(%s::uuid, %s::uuid, %s, 'delete', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({"assignment_id": aid})),
    )
    return {"success": True, "data": data}


@router.put("/manage/assignments/{assignment_id}")
async def update_lms_teacher_assignment(
    assignment_id: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    aid = _require_uuid(assignment_id, "Assignment")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_assignments_ops(%s::uuid, %s::uuid, %s, 'update', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({**payload, "assignment_id": aid})),
    )
    return {"success": True, "data": data}


@router.post("/manage/assignments/{assignment_id}/duplicate")
async def duplicate_lms_teacher_assignment(
    assignment_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    aid = _require_uuid(assignment_id, "Assignment")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_assignments_ops(%s::uuid, %s::uuid, %s, 'duplicate', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({"assignment_id": aid})),
    )
    return {"success": True, "data": data}


@router.get("/manage/assignments/{assignment_id}/progress")
async def get_lms_assignment_progress(
    assignment_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    aid = _require_uuid(assignment_id, "Assignment")
    data = await _call_proc(
        "SELECT public.fn_lms_teacher_assignments_ops(%s::uuid, %s::uuid, %s, 'progress', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({"assignment_id": aid})),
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
def _require_staff(user: Dict[str, Any], *required_perms: str) -> None:
    if not _is_staff(user):
        raise HTTPException(status_code=403, detail="LMS Studio requires teacher, coordinator, reviewer or administrator privileges")
    from app.services.rbac_service import has_permission
    if user.get("is_system_root") or user.get("is_platform_owner"):
        return
    perms = required_perms or (
        "lms.screen.studio.view",
        "lms.screen.main.view",
        "lms.access",
        "academic_teacher_portal.screen.lms.view",
    )
    if user.get("permissions") is not None and not has_permission(user, *perms):
        raise HTTPException(status_code=403, detail=f"Access denied. Missing LMS permission: {', '.join(perms)}")


@router.get("/studio/dashboard")
async def get_lms_studio_dashboard(
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_dashboard(%s::uuid, %s::uuid, %s) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher")),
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
    institute_id: str = Depends(require_institute_id),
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
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(params)),
    )
    return {"success": True, "data": data}


@router.get("/studio/courses/{course_id}/workspace")
async def get_lms_studio_course_workspace(
    course_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    cid = _require_uuid(course_id, "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_studio_course_workspace(%s::uuid, %s::uuid, %s, %s::uuid) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), cid),
    )
    return {"success": True, "data": data}


@router.post("/studio/courses/save")
async def save_lms_studio_course_full(
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    if payload.get("course_id"):
        _require_uuid(str(payload["course_id"]), "Course")
    data = await _call_proc(
        "SELECT public.fn_lms_studio_course_lifecycle(%s::uuid, %s::uuid, %s, 'save_course_full', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(payload)),
    )
    return {"success": True, "data": data}


@router.post("/studio/courses/{course_id}/lifecycle/{action}")
async def run_lms_studio_course_lifecycle(
    course_id: str,
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    cid = _require_uuid(course_id, "Course")
    body = {**(payload or {}), "course_id": cid}
    data = await _call_proc(
        "SELECT public.fn_lms_studio_course_lifecycle(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(body)),
    )
    if action == "publish_course":
        recips = [str(sid) for sid in (data.get("notify_student_ids") or []) if sid]
        if recips:
            await _push_notification(
                institute_id,
                recips,
                "New LMS Course Published",
                "A new course has been published for your class in LMS.",
                cid,
                "lms_course",
                actor_id=str(user["id"]),
            )
    return {"success": True, "data": data}


@router.post("/studio/courses/bulk-action")
async def bulk_lms_studio_courses(
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_course_lifecycle(%s::uuid, %s::uuid, %s, 'bulk_action', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(payload)),
    )
    return {"success": True, "data": data}


@router.post("/studio/curriculum/{action}")
async def run_lms_studio_curriculum_op(
    action: str,
    payload: Dict[str, Any],
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_curriculum_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload)),
    )
    return {"success": True, "data": data}


@router.post("/studio/content-library/{action}")
async def run_lms_studio_content_library(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_content_library(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.post("/studio/enrolments/import")
async def import_lms_enrolments_spreadsheet(
    course_id: str = Form(...),
    file: UploadFile = File(...),
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    cid = _require_uuid(course_id, "Course")
    raw_bytes = await file.read()
    _, rows = parse_tabular_bytes(raw_bytes, file.filename or "enrolments.csv")
    if not rows:
        raise HTTPException(status_code=400, detail="Uploaded spreadsheet contains no rows.")

    emails: List[str] = []
    adms: List[str] = []
    # Also fetch institute student directory & existing course enrolments via SP for exact row-by-row diagnostics
    stu_data = await _call_proc(
        "SELECT public.fn_lms_studio_enrolments_ops(%s::uuid, %s::uuid, %s, 'list_students', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps({"limit": 10000})),
    )
    existing_data = await _call_proc(
        "SELECT public.fn_lms_export_records(%s::uuid, %s::uuid, %s, 'enrolments', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps({"course_id": cid})),
    )
    stu_rows = stu_data.get("students") or []
    by_adm = {str(r.get("admission_number") or "").strip().lower(): str(r["id"]) for r in stu_rows if r.get("admission_number")}
    by_name = {str(r.get("full_name") or "").strip().lower(): str(r["id"]) for r in stu_rows if r.get("full_name")}
    already = {
        k
        for r in (existing_data.get("rows") or [])
        for k in (str(r.get("admission_number") or "").strip().lower(), str(r.get("email") or "").strip().lower())
        if k
    }

    matched_ids: List[str] = []
    duplicate_rows: List[Dict[str, Any]] = []
    failed_rows: List[Dict[str, Any]] = []
    seen_in_file: Set[str] = set()

    for idx, r in enumerate(rows, start=2):
        adm = str(r.get("admission_number") or r.get("admission no") or r.get("adm_no") or "").strip().lower()
        email = str(r.get("email") or "").strip().lower()
        name = str(r.get("student_name") or r.get("full_name") or r.get("name") or "").strip().lower()
        if email:
            emails.append(email)
        if adm:
            adms.append(adm)
        sid = by_adm.get(adm) or by_name.get(name)
        if not sid and not email:
            failed_rows.append({"row": idx, "identifier": adm or name or "(blank)", "reason": "Student not found in institute"})
            continue
        if (adm and adm in already) or (email and email in already) or (sid and sid in seen_in_file):
            duplicate_rows.append({"row": idx, "student_id": sid, "identifier": adm or email or name, "reason": "Already enrolled"})
            continue
        if sid:
            seen_in_file.add(sid)
            matched_ids.append(sid)

    enrolled_count = 0
    if emails or adms:
        sp_match = await _call_proc(
            "SELECT public.fn_lms_match_bulk_enrolments(%s::uuid, %s::uuid, %s, %s::uuid, %s::text[], %s::text[]) AS res;",
            (institute_id, str(user["id"]), str(user.get("role") or "teacher"), cid, emails, adms),
        )
        enrolled_count += int(sp_match.get("enrolled_count") or 0)
    if matched_ids:
        res = await _call_proc(
            "SELECT public.fn_lms_studio_enrolments_ops(%s::uuid, %s::uuid, %s, 'enroll_students', %s::jsonb) AS res;",
            (
                institute_id,
                str(user["id"]),
                str(user.get("role") or "teacher"),
                json.dumps({"course_id": cid, "student_ids": matched_ids, "enrollment_source": "bulk_import", "enrollment_type": "bulk_import"}),
            ),
        )
        enrolled_count = max(enrolled_count, int(res.get("enrolled_count") or len(matched_ids)))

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
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_export_records(%s::uuid, %s::uuid, %s, 'enrolments', %s::jsonb) AS res;",
        (
            institute_id,
            str(user["id"]),
            str(user.get("role") or "teacher"),
            json.dumps({"course_id": _uuid_or_none(course_id, "Course"), "status": status}),
        ),
    )
    items = data.get("rows") or []
    if status:
        st_l = status.strip().lower()
        items = [it for it in items if str(it.get("status") or "").lower() == st_l]
    headers = ["Student Name", "Admission No", "Email", "Course", "Class", "Section", "Source", "Progress %", "Status", "Enrolled On"]
    rows = [
        [
            it.get("student_name", ""), it.get("admission_number", ""), it.get("email", ""),
            it.get("course_title", ""), it.get("class_name", ""), it.get("section_name", ""),
            it.get("enrollment_source", ""), it.get("completion_pct", 0), it.get("status", ""),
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
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_enrolments_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.post("/studio/quiz-bridge/{action}")
async def run_lms_studio_quiz_qb_bridge(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_quiz_qb_bridge(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.get("/studio/analytics")
async def get_lms_studio_analytics(
    course_id: Optional[str] = Query(None),
    class_id: Optional[str] = Query(None),
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    filters = {
        "course_id": _uuid_or_none(course_id, "Course"),
        "class_id": _uuid_or_none(class_id, "Class"),
    }
    data = await _call_proc(
        "SELECT public.fn_lms_studio_analytics(%s::uuid, %s::uuid, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(filters)),
    )
    return {"success": True, "data": data}


@router.post("/studio/discussions/{action}")
async def run_lms_studio_discussions(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_discussions_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.post("/studio/xp-settings/{action}")
async def run_lms_studio_xp_and_settings(
    action: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_xp_and_settings_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.get("/media/{doc_id}")
async def stream_lms_uploaded_media(
    doc_id: str,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    """Stream LMS-uploaded image/media asset from Document Vault with tenant & enrollment authorization."""
    did = _require_uuid(doc_id, "Media")
    doc = await _call_proc(
        "SELECT public.fn_lms_get_media_doc(%s::uuid, %s::uuid, %s, %s::uuid) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), did),
    )
    mime = str(doc.get("mime_type") or "application/octet-stream")
    fname = os.path.basename(str(doc.get("file_name") or "file"))
    sec_headers: Dict[str, str] = {
        "X-Content-Type-Options": "nosniff",
        "Content-Security-Policy": "sandbox",
        "Cache-Control": "private, max-age=300",
    }
    if any(k in mime.lower() for k in ("svg", "html", "xml", "javascript")):
        sec_headers["Content-Disposition"] = f'attachment; filename="{fname}"'

    storage_path = str(doc.get("storage_path") or "").strip()
    if storage_path:
        base_dir = os.path.abspath(os.path.join(os.getcwd(), "assets", "documents"))
        local_path = os.path.abspath(os.path.join(os.getcwd(), storage_path))
        if local_path.startswith(base_dir) and os.path.exists(local_path):
            return FileResponse(local_path, media_type=mime, headers=sec_headers)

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
    institute_id: str = Depends(require_institute_id),
):
    body = dict(payload or {})
    if action.lower() not in ("list", "detail", "submit_assignment"):
        _require_staff(user)

    data = await _call_proc(
        "SELECT public.fn_lms_work_assignments_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(body)),
    )

    if action.lower() == "evaluate_submission" and body.get("student_id"):
        xp_amt = int(data.get("xp_reward") or 0)
        wid = str(body.get("work_item_id") or body.get("assignment_id") or "")
        sid = str(body.get("student_id"))
        if xp_amt > 0 and wid:
            try:
                await award_xp_event(
                    institute_id=institute_id,
                    recipient_id=sid,
                    rule_code="LMS_ASSIGNMENT_COMPLETE",
                    amount=xp_amt,
                    source_type="lms_assignment",
                    source_id=wid,
                    idempotency_key=f"lms:work_asgn:{sid}:{wid}",
                    description=f"Assignment Evaluated: +{xp_amt} XP",
                )
            except Exception as exc:
                logger.warning("LMS assignment XP award failed: %s", exc)
        await _push_notification(
            institute_id,
            [sid],
            "Assignment Evaluated",
            f"Your assignment submission was evaluated ({body.get('marks_obtained', '')} marks).",
            ref_id=wid or None,
            ref_type="lms_assignment",
            actor_id=str(user["id"]),
        )
    elif action.lower() == "save" and body.get("notify_students") and str(body.get("publication_status", "published")).lower() == "published":
        wid = str(data.get("work_item_id") or data.get("assignment_id") or "")
        if body.get("target_student_ids"):
            await _push_notification(
                institute_id,
                [str(s) for s in body["target_student_ids"]],
                f"New Assignment: {body.get('title', 'LMS Assignment')}",
                "A new learning assignment has been assigned to you.",
                ref_id=wid or None,
                ref_type="lms_assignment",
                actor_id=str(user["id"]),
            )
        elif wid:
            detail_res = await _call_proc(
                "SELECT public.fn_lms_work_assignments_ops(%s::uuid, %s::uuid, %s, 'detail', %s::jsonb) AS res;",
                (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps({"work_item_id": wid})),
            )
            roster_ids = [str(r["student_id"]) for r in (detail_res.get("submissions") or []) if r.get("student_id")]
            await _push_notification(
                institute_id,
                roster_ids,
                f"New Assignment: {body.get('title', 'LMS Assignment')}",
                "A new learning assignment has been published for your class.",
                ref_id=wid or None,
                ref_type="lms_assignment",
                actor_id=str(user["id"]),
            )

    return {"success": True, "data": data}


@router.post("/studio/reports/{report_kind}")
async def get_lms_enterprise_report(
    report_kind: str,
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_reports_overview(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), report_kind, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.post("/studio/reports/{report_kind}/export")
async def export_lms_enterprise_report(
    report_kind: str,
    format: str = Query("csv"),
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    rows: List[Dict[str, Any]] = []
    page_num = 1
    while page_num <= 50:
        req_body = {**(payload or {}), "page": page_num, "page_size": 100}
        data = await _call_proc(
            "SELECT public.fn_lms_reports_overview(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
            (institute_id, str(user["id"]), str(user.get("role") or "teacher"), report_kind, json.dumps(req_body)),
        )
        batch = data.get("rows") or data.get("modules") or []
        rows.extend(batch)
        total_pages = int(data.get("total_pages") or 1)
        if page_num >= total_pages or len(batch) < 100:
            break
        page_num += 1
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
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    sid = _require_uuid(student_id, "Student")
    body = payload or {}
    await _push_notification(
        institute_id,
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
    institute_id: str = Depends(require_institute_id),
):
    if action.lower() not in ("my_certificates",):
        _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_certificates_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    if action.lower() == "issue" and (payload or {}).get("student_id"):
        await _push_notification(
            institute_id,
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
    institute_id: str = Depends(require_institute_id),
):
    cid = _require_uuid(cert_id, "Certificate")
    cert = await _call_proc(
        "SELECT public.fn_lms_get_certificate_pdf_data(%s::uuid, %s::uuid, %s, %s::uuid) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), cid),
    )
    if str(cert.get("status")) == "revoked":
        raise HTTPException(status_code=400, detail="This certificate has been revoked and cannot be issued.")

    await _call_proc(
        "SELECT public.fn_lms_certificates_ops(%s::uuid, %s::uuid, %s, 'increment_download', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "student"), json.dumps({"certificate_id": cid})),
    )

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
    cv.drawCentredString(w / 2, h - 85, str(cert.get("institute_name") or "EduSHAMIIT Institute ERP").upper())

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

_BLOCKED_UPLOAD_EXTS = {
    "exe", "bat", "cmd", "sh", "ps1", "msi", "vbs", "dll", "scr", "com", "pif",
    "html", "htm", "svg", "svgz", "js", "mjs", "xml", "xhtml", "swf", "jsp", "asp", "aspx", "php", "cgi", "pl",
}


def _infer_lms_resource_type(ext: str, mime: str) -> str:
    e = ext.lower()
    m = (mime or "").lower()
    if e in ("mp4", "webm", "mov", "mkv", "avi", "m4v") or m.startswith("video/"):
        return "video"
    if e in ("mp3", "wav", "m4a", "ogg", "aac", "flac") or m.startswith("audio/"):
        return "audio"
    if e in ("png", "jpg", "jpeg", "gif", "webp") or (m.startswith("image/") and "svg" not in m):
        return "image"
    if e in ("ppt", "pptx", "odp", "key"):
        return "presentation"
    if e in ("zip", "h5p", "scorm"):
        return "scorm_xapi" if "scorm" in e else "interactive"
    if e == "json":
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
    institute_id: str = Depends(require_institute_id),
):
    """Validates, streams chunks to disk, SHA-256 deduplicates, stores in Document Vault & Content Library."""
    _require_staff(user)
    import hashlib
    import mimetypes

    orig_name = os.path.basename(file.filename or "resource.bin")
    ext = orig_name.rsplit(".", 1)[-1].lower() if "." in orig_name else "bin"
    if ext in _BLOCKED_UPLOAD_EXTS:
        raise HTTPException(status_code=400, detail=f"File extension '.{ext}' is blocked by security policy.")

    doc_id = str(uuid.uuid4())
    storage_dir = os.path.join("assets", "documents", institute_id)
    os.makedirs(storage_dir, exist_ok=True)
    storage_path = os.path.join(storage_dir, f"{doc_id}.{ext}")

    hasher = hashlib.sha256()
    total_size = 0
    max_bytes = 524288000  # 500 MB
    try:
        with open(storage_path, "wb") as fh:
            while True:
                chunk = await file.read(1024 * 1024)
                if not chunk:
                    break
                total_size += len(chunk)
                if total_size > max_bytes:
                    fh.close()
                    if os.path.exists(storage_path):
                        os.remove(storage_path)
                    raise HTTPException(status_code=413, detail="Uploaded file exceeds 500 MB institutional limit.")
                hasher.update(chunk)
                fh.write(chunk)
    except HTTPException:
        raise
    except Exception as exc:
        if os.path.exists(storage_path):
            os.remove(storage_path)
        raise HTTPException(status_code=500, detail=f"Failed to stream upload: {exc}")

    if total_size == 0:
        if os.path.exists(storage_path):
            os.remove(storage_path)
        raise HTTPException(status_code=400, detail="Uploaded file cannot be empty.")

    try:
        await ensure_quota_available(institute_id, "limit.max_storage_mb", total_size / (1024.0 * 1024.0))
    except HTTPException:
        if os.path.exists(storage_path):
            os.remove(storage_path)
        raise

    checksum = hasher.hexdigest()
    mime = file.content_type or mimetypes.guess_type(orig_name)[0] or "application/octet-stream"
    inferred_type = (resource_type or "").strip().lower() or _infer_lms_resource_type(ext, mime)
    file_url = f"/api/lms/media/{doc_id}"
    resolved_title = (title or "").strip() or orig_name

    try:
        await _call_proc(
            "SELECT public.fn_lms_register_media_doc(%s::uuid, %s::uuid, %s, %s::jsonb) AS res;",
            (
                institute_id,
                str(user["id"]),
                str(user.get("role") or "teacher"),
                json.dumps({
                    "document_id": doc_id,
                    "title": resolved_title,
                    "description": description or "",
                    "file_name": orig_name,
                    "resource_type": inferred_type,
                    "mime_type": mime,
                    "file_size_bytes": total_size,
                    "file_url": file_url,
                    "storage_path": storage_path,
                    "visibility": visibility or "shared",
                    "entity_type": "lms_resource",
                    "register_library": False,
                }),
            ),
        )
    except Exception as exc:
        logger.warning("LMS Document Vault registration fallback: %s", exc)
        doc_id = None
        file_url = f"/assets/documents/{institute_id}/{os.path.basename(storage_path)}"

    tags_list = [t.strip() for t in (tags or "").split(",") if t.strip()]
    if replace_resource_id:
        rid = _require_uuid(replace_resource_id, "Resource")
        res = await _call_proc(
            "SELECT public.fn_lms_content_library_ops(%s::uuid, %s::uuid, %s, 'replace_file', %s::jsonb) AS res;",
            (
                institute_id, str(user["id"]), str(user.get("role") or "teacher"),
                json.dumps({
                    "resource_id": rid,
                    "document_id": doc_id,
                    "file_url": file_url,
                    "file_name": orig_name,
                    "file_size_bytes": total_size,
                    "checksum_sha256": checksum,
                    "notes": notes or "Replaced file",
                }),
            ),
        )
        await consume_storage_quota(institute_id, total_size / (1024.0 * 1024.0))
        return {"success": True, "data": {**res, "document_id": doc_id, "file_url": file_url, "file_name": orig_name}}

    res = await _call_proc(
        "SELECT public.fn_lms_content_library_ops(%s::uuid, %s::uuid, %s, 'create_resource', %s::jsonb) AS res;",
        (
            institute_id, str(user["id"]), str(user.get("role") or "teacher"),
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
                "file_size_bytes": total_size,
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
    await consume_storage_quota(institute_id, total_size / (1024.0 * 1024.0))
    return {"success": True, "data": {**res, "document_id": doc_id, "file_url": file_url, "file_name": orig_name}}


@router.post("/studio/content-library-v2/export")
async def export_lms_content_library_metadata(
    format: str = Query("csv"),
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    items: List[Dict[str, Any]] = []
    page_num = 1
    while page_num <= 50:
        body = {**(payload or {}), "page": page_num, "page_size": 100}
        data = await _call_proc(
            "SELECT public.fn_lms_content_library_ops(%s::uuid, %s::uuid, %s, 'overview', %s::jsonb) AS res;",
            (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(body)),
        )
        batch = data.get("items") or []
        items.extend(batch)
        total = int(data.get("total") or len(items))
        if len(items) >= total or len(batch) < 100:
            break
        page_num += 1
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
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_content_library_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.post("/studio/content-health/export")
async def export_lms_content_health_report(
    format: str = Query("csv"),
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_content_health_engine(%s::uuid, %s::uuid, %s, 'scan_and_overview', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(payload or {})),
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
        from xml.sax.saxutils import escape as xml_escape
        from reportlab.lib import colors as rl_colors
        from reportlab.lib.pagesizes import A4
        from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
        from reportlab.platypus import Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle

        buf = io.BytesIO()
        doc = SimpleDocTemplate(buf, pagesize=A4, leftMargin=32, rightMargin=32, topMargin=36, bottomMargin=36)
        styles = getSampleStyleSheet()
        body_style = ParagraphStyle("HealthBody", parent=styles["Normal"], fontSize=8.5, leading=11)
        head_style = ParagraphStyle("HealthHead", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=8.5, leading=11)
        kpis = data.get("kpis") or {}
        story = [
            Paragraph("EduSHAMIIT LMS Content Health & Quality Report", styles["Heading1"]),
            Paragraph(
                f"Health Score: {kpis.get('health_score', 100)}% &nbsp;|&nbsp; Critical: {kpis.get('critical_issues', 0)} &nbsp;|&nbsp; Warnings: {kpis.get('warnings', 0)} &nbsp;|&nbsp; Resolved: {kpis.get('resolved_issues', 0)}",
                styles["Normal"],
            ),
            Spacer(1, 14),
        ]
        table_data = [[
            Paragraph("Severity", head_style),
            Paragraph("Issue & Action", head_style),
            Paragraph("Entity / Course", head_style),
            Paragraph("Status", head_style),
        ]]
        for it in issues:
            sev = xml_escape(str(it.get("severity") or "").upper())
            ttl = xml_escape(str(it.get("issue_title") or ""))
            act = xml_escape(str(it.get("recommended_action") or ""))
            ent = xml_escape(str(it.get("entity_title") or ""))
            crs = xml_escape(str(it.get("course_title") or "-"))
            st_lbl = xml_escape(str(it.get("status") or "open").replace("_", " ").upper())
            table_data.append([
                Paragraph(sev, body_style),
                Paragraph(f"<b>{ttl}</b><br/>{act}", body_style),
                Paragraph(f"{ent}<br/><font color='#64748B'>{crs}</font>", body_style),
                Paragraph(st_lbl, body_style),
            ])
        if len(table_data) == 1:
            table_data.append([Paragraph("-", body_style), Paragraph("No health issues detected.", body_style), Paragraph("-", body_style), Paragraph("OK", body_style)])
        tbl = Table(table_data, colWidths=[64, 220, 175, 68], repeatRows=1)
        tbl.setStyle(TableStyle([
            ("BACKGROUND", (0, 0), (-1, 0), rl_colors.HexColor("#EFF6FF")),
            ("GRID", (0, 0), (-1, -1), 0.4, rl_colors.HexColor("#CBD5E1")),
            ("VALIGN", (0, 0), (-1, -1), "TOP"),
            ("TOPPADDING", (0, 0), (-1, -1), 5),
            ("BOTTOMPADDING", (0, 0), (-1, -1), 5),
        ]))
        story.append(tbl)
        doc.build(story)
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
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_content_health_engine(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.post("/studio/question-bank/import")
async def import_lms_question_bank(
    action: str = Form("commit"),
    course_id: Optional[str] = Form(None),
    subject_id: Optional[str] = Form(None),
    file: UploadFile = File(...),
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    """Parses CSV/XLSX Question Bank file, previews or commits validated questions via SP batch import."""
    _require_staff(user)
    raw_bytes = await file.read()
    _, rows = parse_tabular_bytes(raw_bytes, file.filename or "questions.csv")
    if not rows:
        raise HTTPException(status_code=400, detail="Uploaded question file contains no rows.")

    cid = _uuid_or_none(course_id, "Course")
    sid = _uuid_or_none(subject_id, "Subject")

    existing_data = await _call_proc(
        "SELECT public.fn_lms_export_records(%s::uuid, %s::uuid, %s, 'question_bank', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps({})),
    )
    existing_set = {
        str(r.get("question_text") or "").strip().lower()
        for r in (existing_data.get("rows") or [])
        if str(r.get("question_text") or "").strip()
    }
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

    batch_res = await _call_proc(
        "SELECT public.fn_lms_import_qb_batch(%s::uuid, %s::uuid, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps({"questions": valid_rows})),
    )

    return {
        "success": True,
        "data": {
            "total_rows": len(rows),
            "imported_count": int(batch_res.get("inserted_count") or 0),
            "duplicate_count": len(duplicate_rows),
            "failed_count": len(failed_rows) + int(batch_res.get("skipped_count") or 0),
            "failed_rows": (failed_rows + (batch_res.get("errors") or []))[:50],
            "duplicate_rows": duplicate_rows[:50],
        },
    }


@router.post("/studio/question-bank/export")
async def export_lms_question_bank(
    format: str = Query("csv"),
    include_answers: bool = Query(False),
    payload: Optional[Dict[str, Any]] = None,
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    items: List[Dict[str, Any]] = []
    page_num = 1
    while page_num <= 50:
        body = {**(payload or {}), "page": page_num, "page_size": 100}
        data = await _call_proc(
            "SELECT public.fn_lms_studio_qb_ops(%s::uuid, %s::uuid, %s, 'overview', %s::jsonb) AS res;",
            (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps(body)),
        )
        batch = data.get("items") or []
        items.extend(batch)
        total = int(data.get("total") or len(items))
        if len(items) >= total or len(batch) < 100:
            break
        page_num += 1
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
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    data = await _call_proc(
        "SELECT public.fn_lms_studio_qb_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(payload or {})),
    )
    return {"success": True, "data": data}


@router.get("/studio/paper-builder/{exam_id}/pdf")
async def download_lms_paper_pdf(
    exam_id: str,
    copy_type: str = Query("student"),
    user: Dict[str, Any] = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    """Generates printable Student Question Paper PDF or Teacher Answer Key PDF."""
    _require_staff(user)
    eid = _require_uuid(exam_id, "Assessment")
    detail = await _call_proc(
        "SELECT public.fn_lms_studio_paper_builder_ops(%s::uuid, %s::uuid, %s, 'get_detail', %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps({"exam_id": eid})),
    )
    exam = detail.get("exam") or {}
    sections = detail.get("sections") or []
    questions = detail.get("questions") or []
    is_answer_key = copy_type.lower() == "answer_key"

    from xml.sax.saxutils import escape as xml_escape
    from reportlab.lib.pagesizes import A4
    from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
    from reportlab.platypus import Paragraph, SimpleDocTemplate, Spacer

    buf = io.BytesIO()
    doc = SimpleDocTemplate(buf, pagesize=A4, leftMargin=36, rightMargin=36, topMargin=38, bottomMargin=38)
    styles = getSampleStyleSheet()
    title_style = ParagraphStyle("PaperTitle", parent=styles["Heading1"], alignment=1)
    sub_style = ParagraphStyle("PaperSub", parent=styles["Normal"], alignment=1, fontSize=10)
    sec_style = ParagraphStyle("PaperSec", parent=styles["Heading2"], fontSize=12, spaceBefore=10, spaceAfter=4)
    q_style = ParagraphStyle("PaperQ", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=10, leading=13, spaceBefore=6)
    opt_style = ParagraphStyle("PaperOpt", parent=styles["Normal"], fontSize=9.5, leading=12.5, leftIndent=18)
    ans_style = ParagraphStyle("PaperAns", parent=styles["Normal"], fontName="Helvetica-Oblique", fontSize=9.5, leading=12.5, leftIndent=18, textColor="#1E40AF")

    mode_lbl = "TEACHER ANSWER KEY & MARKING SCHEME" if is_answer_key else "STUDENT QUESTION PAPER"
    story = [
        Paragraph(xml_escape(str(exam.get("title") or "Question Paper")), title_style),
        Paragraph(
            f"{mode_lbl} &nbsp;|&nbsp; Duration: {exam.get('duration_minutes', 60)} mins &nbsp;|&nbsp; Max Marks: {exam.get('total_marks', 100)}",
            sub_style,
        ),
        Spacer(1, 14),
    ]
    sec_map = {str(s.get("id")): s for s in sections}
    printed_secs: Set[str] = set()

    for idx, q in enumerate(questions, start=1):
        sid = str(q.get("section_id") or "")
        if sid and sid not in printed_secs and sid in sec_map:
            printed_secs.add(sid)
            story.append(Paragraph(
                f"{xml_escape(str(sec_map[sid].get('name', 'Section')))} ({sec_map[sid].get('max_marks', '')} marks)",
                sec_style,
            ))

        story.append(Paragraph(
            f"Q{idx}. ({q.get('marks', 1)} marks) {xml_escape(str(q.get('question_text') or ''))}",
            q_style,
        ))
        opts = q.get("options") or []
        if isinstance(opts, list) and opts:
            for oi, opt in enumerate(opts):
                story.append(Paragraph(f"{chr(65 + oi)}) {xml_escape(str(opt))}", opt_style))
        if is_answer_key:
            ans_txt = xml_escape(str(q.get("correct_answer") or q.get("model_answer") or "-"))
            expl_txt = xml_escape(str(q.get("explanation") or ""))
            story.append(Paragraph(
                f"Answer: {ans_txt}" + (f" &nbsp;|&nbsp; {expl_txt}" if expl_txt else ""),
                ans_style,
            ))
        story.append(Spacer(1, 4))

    doc.build(story)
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
    institute_id: str = Depends(require_institute_id),
):
    _require_staff(user)
    body = payload or {}
    data = await _call_proc(
        "SELECT public.fn_lms_studio_paper_builder_ops(%s::uuid, %s::uuid, %s, %s, %s::jsonb) AS res;",
        (institute_id, str(user["id"]), str(user.get("role") or "teacher"), action, json.dumps(body)),
    )
    is_publish_ev = action.lower() in ("publish", "schedule") or (
        action.lower() == "save_full_assessment" and str(body.get("publish_mode") or "").lower() in ("publish", "schedule")
    )
    eid = data.get("exam_id") or body.get("exam_id")
    if is_publish_ev and eid:
        try:
            detail_res = await _call_proc(
                "SELECT public.fn_lms_studio_paper_builder_ops(%s::uuid, %s::uuid, %s, 'get_detail', %s::jsonb) AS res;",
                (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps({"exam_id": str(eid)})),
            )
            course_id = (detail_res.get("exam") or {}).get("course_id") or body.get("course_id")
            enr_res = await _call_proc(
                "SELECT public.fn_lms_export_records(%s::uuid, %s::uuid, %s, 'enrolments', %s::jsonb) AS res;",
                (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps({"course_id": course_id} if course_id else {})),
            )
            # fn_lms_export_records returns student metadata; fetch enrolled student_ids via studio_enrolments_ops
            enr_page = await _call_proc(
                "SELECT public.fn_lms_studio_enrolments_ops(%s::uuid, %s::uuid, %s, 'list', %s::jsonb) AS res;",
                (institute_id, str(user["id"]), str(user.get("role") or "teacher"), json.dumps({"course_id": course_id, "page": 1, "page_size": 100})),
            )
            sids = [str(r["student_id"]) for r in (enr_page.get("enrolments") or []) if r.get("student_id")]
            title = str(body.get("title") or (detail_res.get("exam") or {}).get("title") or "New LMS Quiz / Paper Published")
            if sids:
                await _push_notification(
                    institute_id,
                    sids,
                    "New Assessment Available",
                    f"{title} is now open for attempt.",
                    ref_id=str(eid),
                    ref_type="lms_assessment",
                    actor_id=str(user["id"]),
                )
        except Exception as exc:
            logger.warning("LMS assessment publish notification skipped: %s", exc)
    return {"success": True, "data": data}
