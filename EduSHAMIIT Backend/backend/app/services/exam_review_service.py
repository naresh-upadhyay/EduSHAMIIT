"""
Post-Exam Review, Security Visibility, Analytics, Topic Mastery,
Recommendation Engine, Study Plan & Grounded AI Tutor Service for EduSHAMIIT.

Reuses existing EduSHAMIIT tables:
- exams, exam_sections, exam_questions, exam_submissions, exam_sessions
- question_bank, exam_grading_schemes, exam_grading_details
- study_materials, library_books, library_digital_files, courses, course_chapters, course_topics
- lookup_keys, lookup_values, notifications, profiles, institutes
"""

from __future__ import annotations

import io
import json
import math
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple
from dateutil.parser import parse as parse_dt

from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.platypus import Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle

from app.services.xp_engine import exec_sql, award_xp_event


# ============================================================================
# HELPERS & NORMALIZATION
# ============================================================================

def _parse_utc(val: Any) -> Optional[datetime]:
    if val is None:
        return None
    if isinstance(val, datetime):
        return val if val.tzinfo else val.replace(tzinfo=timezone.utc)
    try:
        dt = parse_dt(str(val))
        return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
    except Exception:
        return None


def _safe_json(val: Any, default: Any) -> Any:
    if val is None:
        return default
    if isinstance(val, (dict, list)):
        return val
    if isinstance(val, str):
        try:
            return json.loads(val)
        except Exception:
            return default
    return default


def _normalize_option_list(raw_options: Any) -> List[Dict[str, str]]:
    opts = _safe_json(raw_options, [])
    if not isinstance(opts, list):
        return []
    out: List[Dict[str, str]] = []
    for idx, item in enumerate(opts):
        letter = chr(65 + idx) if idx < 26 else str(idx + 1)
        if isinstance(item, dict):
            lbl = str(item.get("label") or item.get("key") or letter).strip()
            txt = str(item.get("text") or item.get("value") or item.get("label") or "").strip()
            val = str(item.get("value") or txt or lbl).strip()
            out.append({"label": lbl, "text": txt, "value": val})
        else:
            s = str(item).strip()
            out.append({"label": letter, "text": s, "value": s})
    return out


def _resolve_option_display(val: Any, options: List[Dict[str, str]]) -> str:
    if val is None:
        return ""
    s = str(val).strip()
    if not s:
        return ""
    for opt in options:
        if s.lower() in (opt["label"].lower(), opt["value"].lower(), opt["text"].lower()):
            return opt["text"] or opt["value"] or opt["label"]
    if len(s) == 1 and "A" <= s.upper() <= "Z":
        idx = ord(s.upper()) - ord("A")
        if 0 <= idx < len(options):
            return options[idx]["text"] or options[idx]["value"]
    return s


def _normalize_multi_tokens(val: Any, options: List[Dict[str, str]]) -> List[str]:
    if val is None:
        return []
    if isinstance(val, list):
        raw_items = [str(x).strip() for x in val if str(x).strip()]
    else:
        s = str(val).strip()
        if not s:
            return []
        if s.startswith("["):
            parsed = _safe_json(s, None)
            if isinstance(parsed, list):
                raw_items = [str(x).strip() for x in parsed if str(x).strip()]
            else:
                raw_items = [x.strip() for x in s.split(",") if x.strip()]
        else:
            raw_items = [x.strip() for x in s.split(",") if x.strip()]

    resolved: List[str] = []
    for item in raw_items:
        disp = _resolve_option_display(item, options)
        resolved.append(disp.lower())
    return resolved


# ============================================================================
# AUTHORITATIVE QUESTION EVALUATION ACROSS ALL QUESTION TYPES
# ============================================================================

def evaluate_question_response(
    question: Dict[str, Any],
    candidate_ans: Any,
    negative_marking_enabled: bool = False,
    existing_eval: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    """
    Evaluates a single question response consistently with EduSHAMIIT grading rules.
    Supports: mcq/single_select, multi_select, true_false, fill_blank, numerical,
    matching, ordering, coding, short_answer, long_answer, subjective, diagram.
    Preserves manual evaluation overrides, grace/bonus/cancelled questions if present.
    """
    q_type = str(question.get("question_type") or "mcq").lower().strip()
    max_marks = float(question.get("marks") or 1.0)
    neg_marks = float(question.get("negative_marks") or 0.0) if negative_marking_enabled else 0.0
    snap = _safe_json(question.get("snapshot_data"), {})
    if not isinstance(snap, dict):
        snap = {}
    options = _normalize_option_list(question.get("options"))
    correct_ans = question.get("correct_answer")

    # Respect invalidated/cancelled or bonus questions
    if snap.get("is_cancelled") is True or snap.get("status") == "cancelled":
        bonus = max_marks if snap.get("grant_bonus_marks") else 0.0
        return {
            "status": "cancelled",
            "marks_obtained": bonus,
            "max_marks": max_marks,
            "negative_marks_applied": 0.0,
            "is_correct": None,
            "is_attempted": candidate_ans is not None and str(candidate_ans).strip() != "",
            "evaluation_status": "cancelled",
            "teacher_feedback": snap.get("cancellation_reason") or "Question cancelled by examination board.",
        }

    # Respect manual/moderated evaluation details if already evaluated
    if existing_eval and isinstance(existing_eval, dict) and existing_eval.get("manually_evaluated"):
        awarded = float(existing_eval.get("awarded_marks") or 0.0)
        st = existing_eval.get("status") or (
            "correct" if awarded >= max_marks else ("partial" if awarded > 0 else "incorrect")
        )
        return {
            "status": st,
            "marks_obtained": round(awarded, 2),
            "max_marks": max_marks,
            "negative_marks_applied": float(existing_eval.get("negative_marks_applied") or 0.0),
            "is_correct": st == "correct",
            "is_attempted": True,
            "evaluation_status": "evaluated",
            "teacher_feedback": existing_eval.get("teacher_feedback") or existing_eval.get("remarks"),
            "marks_breakdown": existing_eval.get("marks_breakdown"),
            "teacher_annotations": existing_eval.get("teacher_annotations"),
        }

    is_empty = (
        candidate_ans is None
        or (isinstance(candidate_ans, str) and candidate_ans.strip() == "")
        or (isinstance(candidate_ans, (list, dict)) and len(candidate_ans) == 0)
    )
    if is_empty:
        return {
            "status": "skipped",
            "marks_obtained": 0.0,
            "max_marks": max_marks,
            "negative_marks_applied": 0.0,
            "is_correct": False,
            "is_attempted": False,
            "evaluation_status": "evaluated",
            "teacher_feedback": None,
        }

    # Subjective / Short / Long / Essay / Diagram / Coding with manual grading
    if q_type in ("subjective", "short_answer", "short", "long_answer", "long", "essay", "descriptive", "diagram", "image_based"):
        if isinstance(candidate_ans, dict) and (
            "awarded_marks" in candidate_ans or "marks_obtained" in candidate_ans
        ):
            awarded = float(candidate_ans.get("awarded_marks") or candidate_ans.get("marks_obtained") or 0.0)
            st = "correct" if awarded >= max_marks else ("partial" if awarded > 0 else "incorrect")
            return {
                "status": st,
                "marks_obtained": round(awarded, 2),
                "max_marks": max_marks,
                "negative_marks_applied": 0.0,
                "is_correct": st == "correct",
                "is_attempted": True,
                "evaluation_status": "evaluated",
                "teacher_feedback": candidate_ans.get("feedback") or candidate_ans.get("remarks"),
                "marks_breakdown": candidate_ans.get("breakdown"),
                "teacher_annotations": candidate_ans.get("annotations"),
            }
        return {
            "status": "pending_evaluation",
            "marks_obtained": None,
            "max_marks": max_marks,
            "negative_marks_applied": 0.0,
            "is_correct": None,
            "is_attempted": True,
            "evaluation_status": "pending_evaluation",
            "teacher_feedback": None,
        }

    if q_type in ("coding", "programming"):
        if isinstance(candidate_ans, dict) and "passed_cases" in candidate_ans and "total_cases" in candidate_ans:
            total_cases = max(1, int(candidate_ans.get("total_cases") or 1))
            passed_cases = int(candidate_ans.get("passed_cases") or 0)
            awarded = round(max_marks * (passed_cases / total_cases), 2)
            st = "correct" if passed_cases == total_cases else ("partial" if passed_cases > 0 else "incorrect")
            return {
                "status": st,
                "marks_obtained": awarded,
                "max_marks": max_marks,
                "negative_marks_applied": 0.0,
                "is_correct": st == "correct",
                "is_attempted": True,
                "evaluation_status": "evaluated",
                "teacher_feedback": candidate_ans.get("feedback"),
            }
        return {
            "status": "pending_evaluation",
            "marks_obtained": None,
            "max_marks": max_marks,
            "negative_marks_applied": 0.0,
            "is_correct": None,
            "is_attempted": True,
            "evaluation_status": "pending_evaluation",
            "teacher_feedback": None,
        }

    # Single-choice & True/False
    if q_type in ("mcq", "single_select", "true_false", "boolean"):
        u_disp = _resolve_option_display(candidate_ans, options).strip().lower()
        c_disp = _resolve_option_display(correct_ans, options).strip().lower()
        u_raw = str(candidate_ans).strip().lower()
        c_raw = str(correct_ans or "").strip().lower()
        is_correct = bool(c_raw) and (u_disp == c_disp or u_raw == c_raw)
        if is_correct:
            return {
                "status": "correct",
                "marks_obtained": round(max_marks, 2),
                "max_marks": max_marks,
                "negative_marks_applied": 0.0,
                "is_correct": True,
                "is_attempted": True,
                "evaluation_status": "evaluated",
            }
        return {
            "status": "incorrect",
            "marks_obtained": round(-neg_marks, 2) if neg_marks > 0 else 0.0,
            "max_marks": max_marks,
            "negative_marks_applied": round(neg_marks, 2),
            "is_correct": False,
            "is_attempted": True,
            "evaluation_status": "evaluated",
        }

    # Multi-select (supports partial marking if configured in snapshot_data.partial_marking)
    if q_type in ("multi_select", "multiple_choice"):
        u_set = set(_normalize_multi_tokens(candidate_ans, options))
        c_set = set(_normalize_multi_tokens(correct_ans, options))
        if not c_set:
            return {
                "status": "pending_evaluation",
                "marks_obtained": None,
                "max_marks": max_marks,
                "negative_marks_applied": 0.0,
                "is_correct": None,
                "is_attempted": True,
                "evaluation_status": "pending_evaluation",
            }
        if u_set == c_set:
            return {
                "status": "correct",
                "marks_obtained": round(max_marks, 2),
                "max_marks": max_marks,
                "negative_marks_applied": 0.0,
                "is_correct": True,
                "is_attempted": True,
                "evaluation_status": "evaluated",
            }
        allow_partial = bool(snap.get("partial_marking", True))
        wrong_selected = u_set - c_set
        right_selected = u_set & c_set
        if allow_partial and not wrong_selected and len(right_selected) > 0:
            awarded = round(max_marks * (len(right_selected) / len(c_set)), 2)
            return {
                "status": "partial",
                "marks_obtained": awarded,
                "max_marks": max_marks,
                "negative_marks_applied": 0.0,
                "is_correct": False,
                "is_attempted": True,
                "evaluation_status": "evaluated",
            }
        return {
            "status": "incorrect",
            "marks_obtained": round(-neg_marks, 2) if neg_marks > 0 else 0.0,
            "max_marks": max_marks,
            "negative_marks_applied": round(neg_marks, 2),
            "is_correct": False,
            "is_attempted": True,
            "evaluation_status": "evaluated",
        }

    # Numerical (with tolerance support)
    if q_type == "numerical":
        tol = float(snap.get("tolerance") or 1e-3)
        try:
            u_num = float(str(candidate_ans).strip())
            c_num = float(str(correct_ans).strip())
            is_correct = abs(u_num - c_num) <= tol
        except Exception:
            is_correct = str(candidate_ans).strip().lower() == str(correct_ans or "").strip().lower()
        return {
            "status": "correct" if is_correct else "incorrect",
            "marks_obtained": round(max_marks, 2) if is_correct else (round(-neg_marks, 2) if neg_marks > 0 else 0.0),
            "max_marks": max_marks,
            "negative_marks_applied": 0.0 if is_correct else round(neg_marks, 2),
            "is_correct": is_correct,
            "is_attempted": True,
            "evaluation_status": "evaluated",
        }

    # Fill in the blanks (supports accepted alternatives)
    if q_type in ("fill_blank", "fill_in_the_blanks"):
        accepted = []
        if isinstance(snap.get("accepted_answers"), list):
            accepted.extend(str(a).strip().lower() for a in snap["accepted_answers"] if str(a).strip())
        if correct_ans is not None:
            for part in str(correct_ans).split("|"):
                if part.strip():
                    accepted.append(part.strip().lower())
        u_clean = str(candidate_ans).strip().lower()
        is_correct = u_clean in accepted
        return {
            "status": "correct" if is_correct else "incorrect",
            "marks_obtained": round(max_marks, 2) if is_correct else (round(-neg_marks, 2) if neg_marks > 0 else 0.0),
            "max_marks": max_marks,
            "negative_marks_applied": 0.0 if is_correct else round(neg_marks, 2),
            "is_correct": is_correct,
            "is_attempted": True,
            "evaluation_status": "evaluated",
        }

    # Matching & Ordering
    if q_type in ("matching", "match_the_following"):
        u_map = _safe_json(candidate_ans, candidate_ans)
        c_map = _safe_json(correct_ans, correct_ans)
        if isinstance(u_map, dict) and isinstance(c_map, dict) and c_map:
            total_pairs = len(c_map)
            matched = sum(1 for k, v in c_map.items() if str(u_map.get(k, "")).strip().lower() == str(v).strip().lower())
            if matched == total_pairs:
                st, awarded = "correct", max_marks
            elif matched > 0 and snap.get("partial_marking", True):
                st, awarded = "partial", round(max_marks * (matched / total_pairs), 2)
            else:
                st, awarded = "incorrect", round(-neg_marks, 2) if neg_marks > 0 else 0.0
            return {
                "status": st,
                "marks_obtained": awarded,
                "max_marks": max_marks,
                "negative_marks_applied": round(neg_marks, 2) if st == "incorrect" else 0.0,
                "is_correct": st == "correct",
                "is_attempted": True,
                "evaluation_status": "evaluated",
            }

    if q_type in ("ordering", "sequence"):
        u_seq = _safe_json(candidate_ans, candidate_ans)
        c_seq = _safe_json(correct_ans, correct_ans)
        if isinstance(u_seq, list) and isinstance(c_seq, list) and c_seq:
            u_norm = [str(x).strip().lower() for x in u_seq]
            c_norm = [str(x).strip().lower() for x in c_seq]
            is_correct = u_norm == c_norm
            return {
                "status": "correct" if is_correct else "incorrect",
                "marks_obtained": round(max_marks, 2) if is_correct else (round(-neg_marks, 2) if neg_marks > 0 else 0.0),
                "max_marks": max_marks,
                "negative_marks_applied": 0.0 if is_correct else round(neg_marks, 2),
                "is_correct": is_correct,
                "is_attempted": True,
                "evaluation_status": "evaluated",
            }

    # Default fallback comparison
    is_correct = str(candidate_ans).strip().lower() == str(correct_ans or "").strip().lower()
    return {
        "status": "correct" if is_correct else "incorrect",
        "marks_obtained": round(max_marks, 2) if is_correct else (round(-neg_marks, 2) if neg_marks > 0 else 0.0),
        "max_marks": max_marks,
        "negative_marks_applied": 0.0 if is_correct else round(neg_marks, 2),
        "is_correct": is_correct,
        "is_attempted": True,
        "evaluation_status": "evaluated",
    }


# ============================================================================
# REVIEW VISIBILITY & WINDOW-CLOSE SECURITY POLICY
# ============================================================================

def compute_exam_window_end(exam: Dict[str, Any], mon_session: Optional[Dict[str, Any]] = None) -> Optional[datetime]:
    """
    Computes the authoritative UTC timestamp when the entire exam window closes
    so students cannot see answers while classmates are still taking the exam.
    """
    end_dt = _parse_utc(exam.get("end_time"))
    start_dt = _parse_utc(exam.get("start_time"))
    duration_mins = int(exam.get("duration_minutes") or 90)
    ext_mins = int((mon_session or {}).get("extended_minutes") or 0)
    paused_sec = int((mon_session or {}).get("paused_total_seconds") or 0)

    if end_dt is not None:
        from datetime import timedelta
        return end_dt + timedelta(minutes=ext_mins, seconds=paused_sec)

    if start_dt is not None:
        from datetime import timedelta
        return start_dt + timedelta(minutes=duration_mins + ext_mins, seconds=paused_sec)

    exam_date = exam.get("exam_date")
    if exam_date:
        dt = _parse_utc(f"{str(exam_date)[:10]}T23:59:59Z")
        return dt
    return None


def resolve_review_access(
    exam: Dict[str, Any],
    submission: Optional[Dict[str, Any]],
    mon_session: Optional[Dict[str, Any]],
    user_role: str,
    now_utc: Optional[datetime] = None,
) -> Dict[str, Any]:
    """
    Server-enforced review visibility & anti-cheating gate.
    """
    now = now_utc or datetime.now(timezone.utc)
    role_lower = str(user_role or "student").lower()
    is_staff = role_lower not in ("student", "parent", "candidate", "guest", "applicant")

    policy = str(exam.get("review_policy") or "after_window_closes").lower().strip()
    vis_cfg = _safe_json(exam.get("review_visibility_config"), {})
    if not isinstance(vis_cfg, dict):
        vis_cfg = {}

    def _cfg(key: str, default: bool = True) -> bool:
        val = vis_cfg.get(key)
        return default if val is None else bool(val)

    window_end = compute_exam_window_end(exam, mon_session)
    exam_status = str(exam.get("status") or "").lower().strip()
    sub_status = str((submission or {}).get("status") or "").lower().strip()
    review_published_at = _parse_utc(exam.get("review_published_at"))
    results_published_at = _parse_utc(exam.get("results_published_at"))
    review_expires_at = _parse_utc(exam.get("review_expires_at"))

    is_submitted = sub_status in ("submitted", "graded", "evaluated", "auto_submitted")
    is_evaluated = sub_status in ("graded", "evaluated")
    window_closed = True
    seconds_until_unlock = 0
    if window_end is not None and now < window_end:
        window_closed = False
        seconds_until_unlock = max(0, int((window_end - now).total_seconds()))

    # If exam is explicitly marked completed or published or review published by staff, window is closed
    if exam_status in ("completed", "published") or review_published_at is not None:
        window_closed = True
        seconds_until_unlock = 0

    availability_state = "available"
    lock_reason: Optional[str] = None
    can_view_answers = True

    if is_staff:
        availability_state = "available"
        can_view_answers = True
    else:
        if review_expires_at is not None and now > review_expires_at:
            availability_state = "expired"
            can_view_answers = False
            lock_reason = "The review access window for this examination has expired."
        elif not is_submitted and not window_closed:
            availability_state = "not_attempted"
            can_view_answers = False
            lock_reason = "Examination is still active. Answers cannot be viewed until you complete the exam and the time window closes."
        elif policy == "restricted":
            availability_state = "restricted"
            can_view_answers = False
            lock_reason = "Detailed answer keys and explanations are restricted by your institution for this examination."
        elif policy == "after_window_closes":
            if not window_closed:
                availability_state = "locked_window"
                can_view_answers = False
                lock_reason = (
                    "Answer review is locked until the examination time window closes for all students "
                    "to protect academic integrity."
                )
        elif policy == "after_evaluation":
            if not is_evaluated:
                availability_state = "pending_evaluation"
                can_view_answers = False
                lock_reason = "Your examination is awaiting evaluation. Detailed review will unlock once grading is completed."
        elif policy == "after_teacher_approval":
            if review_published_at is None and results_published_at is None and not exam.get("is_published"):
                availability_state = "pending_approval"
                can_view_answers = False
                lock_reason = "Review will become available once released by your teacher or examination controller."
        elif policy == "immediate":
            if not is_submitted:
                availability_state = "not_attempted"
                can_view_answers = False
                lock_reason = "Complete your examination attempt to unlock the review."

    return {
        "policy": policy,
        "availability_state": availability_state,
        "lock_reason": lock_reason,
        "is_staff_view": is_staff,
        "window_closed": window_closed,
        "window_end": window_end.isoformat() if window_end else None,
        "seconds_until_unlock": seconds_until_unlock,
        "review_published_at": review_published_at.isoformat() if review_published_at else None,
        "can_view_answers": can_view_answers,
        "show_student_answer": True if is_staff else _cfg("show_student_answer", True),
        "show_correct_answer": True if is_staff else (can_view_answers and _cfg("show_correct_answer", True)),
        "show_explanation": True if is_staff else (can_view_answers and _cfg("show_explanation", True)),
        "show_marks_awarded": True if is_staff else _cfg("show_marks_awarded", True),
        "show_negative_marks": True if is_staff else _cfg("show_negative_marks", True),
        "show_teacher_remarks": True if is_staff else _cfg("show_teacher_remarks", True),
        "show_question_performance": True if is_staff else _cfg("show_question_performance", True),
        "show_topic_performance": True if is_staff else _cfg("show_topic_performance", True),
        "show_answer_key": True if is_staff else (can_view_answers and _cfg("show_answer_key", True)),
        "allow_download": True if is_staff else _cfg("allow_download", True),
        "allow_print": True if is_staff else _cfg("allow_print", True),
    }


# ============================================================================
# LOOKUPS & GRADING THRESHOLDS
# ============================================================================

async def get_review_lookups(institute_id: str) -> Dict[str, List[Dict[str, Any]]]:
    codes = [
        "REVIEW_POLICY",
        "QUESTION_ISSUE_TYPE",
        "LEARNING_RESOURCE_TYPE",
        "STUDY_PLAN_STATUS",
        "DIFFICULTY_LEVEL",
        "QUESTION_DIFFICULTY",
        "QUESTION_TYPE",
    ]
    rows = await exec_sql(
        """
        SELECT lk.key_code, lv.value_code, lv.value_name, lv.description, lv.sort_order
        FROM public.lookup_keys lk
        JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id
        WHERE lk.institute_id = %s::uuid
          AND lk.key_code = ANY(%s)
          AND lk.deleted_at IS NULL
          AND lv.deleted_at IS NULL
          AND COALESCE(lv.status, 'ACTIVE') = 'ACTIVE'
        ORDER BY lk.key_code, lv.sort_order ASC, lv.value_name ASC;
        """,
        (institute_id, codes),
    )
    grouped: Dict[str, List[Dict[str, Any]]] = {c: [] for c in codes}
    for r in rows:
        kc = str(r["key_code"])
        grouped.setdefault(kc, []).append({
            "code": r["value_code"],
            "name": r["value_name"],
            "description": r.get("description") or "",
        })
    return grouped


async def _get_performance_level(institute_id: str, exam: Dict[str, Any], accuracy_pct: float) -> Tuple[str, str]:
    """
    Resolves performance level using institutional exam_grading_schemes / exam_grading_details
    when available, falling back to standard tier labels.
    """
    scheme_id = exam.get("grading_scheme_id")
    if scheme_id:
        rows = await exec_sql(
            """
            SELECT grade_label, min_percentage, max_percentage, description
            FROM public.exam_grading_details
            WHERE scheme_id = %s::uuid
            ORDER BY min_percentage DESC;
            """,
            (str(scheme_id),),
        )
        for r in rows:
            min_p = float(r.get("min_percentage") or 0)
            max_p = float(r.get("max_percentage") or 100)
            if min_p <= accuracy_pct <= max_p:
                lbl = str(r.get("grade_label") or "")
                desc = str(r.get("description") or "")
                if accuracy_pct >= 80:
                    return (desc or f"Excellent ({lbl})"), "excellent"
                if accuracy_pct >= 70:
                    return (desc or f"Good ({lbl})"), "good"
                if accuracy_pct >= 60:
                    return (desc or f"Average ({lbl})"), "average"
                if accuracy_pct >= 50:
                    return (desc or f"Needs Improvement ({lbl})"), "needs_improvement"
                return (desc or f"High Priority ({lbl})"), "high_priority"

    if accuracy_pct >= 80:
        return "Excellent", "excellent"
    if accuracy_pct >= 70:
        return "Good", "good"
    if accuracy_pct >= 60:
        return "Average", "average"
    if accuracy_pct >= 50:
        return "Needs Improvement", "needs_improvement"
    return "High Priority", "high_priority"


# ============================================================================
# FULL POST-EXAM REVIEW PAYLOAD BUILDER
# ============================================================================

async def build_exam_review_payload(
    exam_id: str,
    institute_id: str,
    actor_id: str,
    actor_role: str,
    target_student_id: Optional[str] = None,
) -> Dict[str, Any]:
    exam_rows = await exec_sql(
        """
        SELECT e.*,
               COALESCE(NULLIF(BTRIM(e.subject_name), ''), s.name, asub.name, 'General') AS resolved_subject_name
        FROM public.exams e
        LEFT JOIN public.subjects s ON s.id = e.subject_id
        LEFT JOIN public.academic_subjects asub ON asub.id = e.subject_id
        WHERE e.id = %s::uuid AND e.institute_id = %s::uuid
        LIMIT 1;
        """,
        (exam_id, institute_id),
    )
    if not exam_rows:
        raise ValueError("Examination not found")
    exam = exam_rows[0]

    role_lower = str(actor_role or "student").lower()
    is_staff = role_lower not in ("student", "parent", "candidate", "guest", "applicant")

    # Resolve target student securely
    student_id = actor_id
    if role_lower == "parent":
        if not target_student_id:
            ward_rows = await exec_sql(
                "SELECT ward_student_id FROM public.profiles WHERE id = %s::uuid LIMIT 1;",
                (actor_id,),
            )
            if ward_rows and ward_rows[0].get("ward_student_id"):
                student_id = str(ward_rows[0]["ward_student_id"])
            else:
                raise PermissionError("No linked ward student found for parent account")
        else:
            ward_chk = await exec_sql(
                "SELECT 1 FROM public.profiles WHERE id = %s::uuid AND ward_student_id = %s::uuid LIMIT 1;",
                (actor_id, target_student_id),
            )
            if not ward_chk:
                raise PermissionError("Parent is not authorized to view this student's exam review")
            student_id = target_student_id
    elif is_staff and target_student_id:
        student_id = target_student_id
    elif not is_staff and target_student_id and target_student_id != actor_id:
        raise PermissionError("Students cannot access another student's exam review")

    # For staff opening Review without explicit student_id, pick own submission if exists else latest submitted candidate
    candidates_list: List[Dict[str, Any]] = []
    if is_staff:
        candidates_list = await exec_sql(
            """
            SELECT sub.student_id, sub.status, sub.score, sub.submitted_at,
                   COALESCE(p.full_name, p.email, 'Student') AS full_name,
                   p.class AS class_name, p.roll_number, p.avatar_url
            FROM public.exam_submissions sub
            LEFT JOIN public.profiles p ON p.id = sub.student_id
            WHERE sub.exam_id = %s::uuid AND sub.institute_id = %s::uuid
            ORDER BY sub.submitted_at DESC NULLS LAST, sub.created_at DESC
            LIMIT 100;
            """,
            (exam_id, institute_id),
        )
        if not target_student_id:
            own_sub = next((c for c in candidates_list if str(c["student_id"]) == str(actor_id)), None)
            if own_sub:
                student_id = str(own_sub["student_id"])
            elif candidates_list:
                student_id = str(candidates_list[0]["student_id"])

    # Fetch student profile & institute info
    prof_rows = await exec_sql(
        "SELECT id, full_name, email, class AS class_name, roll_number, avatar_url FROM public.profiles WHERE id = %s::uuid LIMIT 1;",
        (student_id,),
    )
    student_profile = prof_rows[0] if prof_rows else {"id": student_id, "full_name": "Student", "class_name": ""}

    # Monitoring session
    mon_rows = await exec_sql(
        "SELECT * FROM public.exam_monitoring_sessions WHERE exam_id = %s::uuid LIMIT 1;",
        (exam_id,),
    )
    mon_session = mon_rows[0] if mon_rows else None

    # Submission & session
    sub_rows = await exec_sql(
        """
        SELECT * FROM public.exam_submissions
        WHERE exam_id = %s::uuid AND student_id = %s::uuid AND institute_id = %s::uuid
        ORDER BY submitted_at DESC NULLS LAST, created_at DESC LIMIT 1;
        """,
        (exam_id, student_id, institute_id),
    )
    submission = sub_rows[0] if sub_rows else None

    sess_rows = await exec_sql(
        """
        SELECT * FROM public.exam_sessions
        WHERE exam_id = %s::uuid AND student_id = %s::uuid AND institute_id = %s::uuid
        ORDER BY started_at DESC NULLS LAST, created_at DESC LIMIT 1;
        """,
        (exam_id, student_id, institute_id),
    )
    session = sess_rows[0] if sess_rows else None

    # Resolve review security policy
    review_access = resolve_review_access(exam, submission, mon_session, actor_role)
    can_view_answers = review_access["can_view_answers"]

    # Fetch questions joined with question_bank metadata
    q_rows = await exec_sql(
        """
        SELECT eq.*,
               qb.topic AS qb_topic,
               qb.explanation AS qb_explanation,
               qb.model_answer AS qb_model_answer,
               qb.attachments AS qb_attachments,
               qb.tags AS qb_tags
        FROM public.exam_questions eq
        LEFT JOIN public.question_bank qb ON qb.id = eq.question_bank_id
        WHERE eq.exam_id = %s::uuid
        ORDER BY eq.order_number ASC, eq.created_at ASC;
        """,
        (exam_id,),
    )

    # Fetch student bookmarks & personal notes for this exam
    bookmarks_rows = await exec_sql(
        """
        SELECT id, item_type, item_id, title
        FROM public.student_learning_bookmarks
        WHERE institute_id = %s::uuid AND student_id = %s::uuid;
        """,
        (institute_id, student_id),
    )
    bookmark_map = {f"{b['item_type']}:{b['item_id']}": str(b["id"]) for b in bookmarks_rows}

    notes_rows = await exec_sql(
        """
        SELECT id, question_id, topic_name, resource_id, title, note_text, collection_name, updated_at
        FROM public.student_learning_notes
        WHERE institute_id = %s::uuid AND student_id = %s::uuid AND exam_id = %s::uuid AND deleted_at IS NULL
        ORDER BY updated_at DESC;
        """,
        (institute_id, student_id, exam_id),
    )
    notes_by_q: Dict[str, List[Dict[str, Any]]] = {}
    for n in notes_rows:
        qid = str(n.get("question_id") or "")
        if qid:
            notes_by_q.setdefault(qid, []).append({
                "id": str(n["id"]),
                "title": n.get("title") or "",
                "note_text": n["note_text"],
                "collection_name": n.get("collection_name") or "General Revision",
                "updated_at": n["updated_at"].isoformat() if hasattr(n["updated_at"], "isoformat") else str(n["updated_at"]),
            })

    # Answers, timings, flagged IDs, evaluation_details
    answers_map = _safe_json((submission or {}).get("answers"), {})
    if not isinstance(answers_map, dict):
        answers_map = {}
    timings_map = _safe_json((submission or {}).get("question_timings"), {})
    if not isinstance(timings_map, dict):
        timings_map = {}
    flagged_list = _safe_json((submission or {}).get("flagged_question_ids"), [])
    flagged_set = {str(x) for x in flagged_list} if isinstance(flagged_list, list) else set()
    eval_details_map = _safe_json((submission or {}).get("evaluation_details"), {})
    if not isinstance(eval_details_map, dict):
        eval_details_map = {}

    negative_marking = bool(exam.get("negative_marking"))
    subject_name = str(exam.get("resolved_subject_name") or exam.get("subject_name") or "General")

    reviewed_questions: List[Dict[str, Any]] = []
    correct_count = 0
    incorrect_count = 0
    unanswered_count = 0
    partial_count = 0
    pending_count = 0
    flagged_count = 0
    computed_total_score = 0.0
    computed_max_marks = 0.0
    total_negative_applied = 0.0

    # Aggregations
    option_choice_counts: Dict[str, int] = {}
    difficulty_stats: Dict[str, Dict[str, Any]] = {}
    topic_stats_map: Dict[str, Dict[str, Any]] = {}

    timed_questions: List[Tuple[int, str, float, str]] = []  # (q_num, q_id, sec, status)
    time_on_correct = 0.0
    time_on_incorrect = 0.0

    for idx, q in enumerate(q_rows):
        q_id = str(q["id"])
        q_num = int(q.get("order_number") or (idx + 1))
        q_type = str(q.get("question_type") or "mcq").lower().strip()
        options = _normalize_option_list(q.get("options"))
        snap = _safe_json(q.get("snapshot_data"), {})
        if not isinstance(snap, dict):
            snap = {}

        topic_name = str(
            q.get("topic")
            or q.get("qb_topic")
            or q.get("chapter")
            or q.get("section_name")
            or subject_name
            or "General"
        ).strip()
        diff_raw = str(q.get("difficulty") or "Moderate").strip().title()
        if diff_raw in ("Medium", "Normal"):
            diff_label = "Moderate"
        elif diff_raw in ("Hard", "Difficult"):
            diff_label = "Difficult"
        elif diff_raw == "Easy":
            diff_label = "Easy"
        else:
            diff_label = diff_raw or "Moderate"

        cand_ans = answers_map.get(q_id)
        existing_q_eval = eval_details_map.get(q_id) if isinstance(eval_details_map.get(q_id), dict) else None
        ev = evaluate_question_response(q, cand_ans, negative_marking, existing_q_eval)

        q_status = ev["status"]
        q_max = float(ev["max_marks"])
        q_awarded = ev["marks_obtained"]
        computed_max_marks += q_max
        if q_awarded is not None:
            computed_total_score += float(q_awarded)
        total_negative_applied += float(ev.get("negative_marks_applied") or 0.0)

        if q_status == "correct":
            correct_count += 1
        elif q_status == "incorrect":
            incorrect_count += 1
        elif q_status == "partial":
            partial_count += 1
        elif q_status == "pending_evaluation":
            pending_count += 1
        else:
            unanswered_count += 1

        is_flagged = q_id in flagged_set
        if is_flagged:
            flagged_count += 1

        # Authentic timing if recorded
        q_time_sec: Optional[float] = None
        if q_id in timings_map and timings_map[q_id] is not None:
            try:
                t_val = float(timings_map[q_id])
                if t_val >= 0:
                    q_time_sec = t_val
                    timed_questions.append((q_num, q_id, t_val, q_status))
                    if q_status == "correct":
                        time_on_correct += t_val
                    elif q_status == "incorrect":
                        time_on_incorrect += t_val
            except Exception:
                pass

        # Track MCQ option selection frequency
        if q_type in ("mcq", "single_select") and cand_ans is not None and str(cand_ans).strip():
            chosen_lbl = None
            for opt in options:
                if str(cand_ans).strip().lower() in (opt["label"].lower(), opt["value"].lower(), opt["text"].lower()):
                    chosen_lbl = opt["label"]
                    break
            if chosen_lbl:
                option_choice_counts[chosen_lbl] = option_choice_counts.get(chosen_lbl, 0) + 1

        # Difficulty stats
        d_bucket = difficulty_stats.setdefault(diff_label, {
            "difficulty": diff_label, "total": 0, "correct": 0, "incorrect": 0, "skipped": 0, "partial": 0,
        })
        d_bucket["total"] += 1
        if q_status == "correct":
            d_bucket["correct"] += 1
        elif q_status == "incorrect":
            d_bucket["incorrect"] += 1
        elif q_status == "partial":
            d_bucket["partial"] += 1
        elif q_status == "skipped":
            d_bucket["skipped"] += 1

        # Topic stats
        t_bucket = topic_stats_map.setdefault(topic_name, {
            "topic_name": topic_name,
            "subject_name": subject_name,
            "total": 0,
            "correct": 0,
            "incorrect": 0,
            "skipped": 0,
            "partial": 0,
            "pending": 0,
            "marks_obtained": 0.0,
            "max_marks": 0.0,
            "question_ids": [],
            "incorrect_question_ids": [],
            "difficulty_breakdown": {},
        })
        t_bucket["total"] += 1
        t_bucket["max_marks"] += q_max
        if q_awarded is not None:
            t_bucket["marks_obtained"] += float(q_awarded)
        t_bucket["question_ids"].append(q_id)
        t_bucket["difficulty_breakdown"][diff_label] = t_bucket["difficulty_breakdown"].get(diff_label, 0) + 1
        if q_status == "correct":
            t_bucket["correct"] += 1
        elif q_status == "incorrect":
            t_bucket["incorrect"] += 1
            t_bucket["incorrect_question_ids"].append(q_id)
        elif q_status == "partial":
            t_bucket["partial"] += 1
        elif q_status == "pending_evaluation":
            t_bucket["pending"] += 1
        else:
            t_bucket["skipped"] += 1

        # Build sanitized question item respecting review_access!
        student_answer_display = (
            _resolve_option_display(cand_ans, options)
            if q_type in ("mcq", "single_select", "true_false", "boolean")
            else cand_ans
        )

        q_item: Dict[str, Any] = {
            "id": q_id,
            "question_bank_id": str(q["question_bank_id"]) if q.get("question_bank_id") else None,
            "number": q_num,
            "section_id": str(q["section_id"]) if q.get("section_id") else None,
            "section_name": q.get("section_name") or "General",
            "question_type": q_type,
            "question_text": q.get("question_text") or "",
            "options": options,
            "topic": topic_name,
            "subject": subject_name,
            "chapter": q.get("chapter") or "",
            "difficulty": diff_label,
            "max_marks": q_max,
            "marks_obtained": q_awarded if review_access["show_marks_awarded"] else None,
            "negative_marks": float(q.get("negative_marks") or 0.0) if review_access["show_negative_marks"] else None,
            "negative_marks_applied": ev.get("negative_marks_applied") if review_access["show_negative_marks"] else None,
            "status": q_status if review_access["show_question_performance"] else ("answered" if ev["is_attempted"] else "skipped"),
            "evaluation_status": ev.get("evaluation_status"),
            "is_flagged": is_flagged,
            "time_spent_sec": q_time_sec,
            "student_answer": cand_ans if review_access["show_student_answer"] else None,
            "student_answer_display": student_answer_display if review_access["show_student_answer"] else None,
            "teacher_feedback": ev.get("teacher_feedback") if review_access["show_teacher_remarks"] else None,
            "marks_breakdown": ev.get("marks_breakdown") if review_access["show_marks_awarded"] else None,
            "image_url": q.get("image_url") or snap.get("image_url") or snap.get("diagram_url"),
            "attachments": _safe_json(q.get("qb_attachments"), []),
            "tolerance": snap.get("tolerance"),
            "unit": snap.get("unit"),
            "is_bookmarked": f"question:{q_id}" in bookmark_map,
            "notes": notes_by_q.get(q_id, []),
        }

        # STRICT SECURITY: Only attach answer key & explanations when backend policy allows!
        if review_access["show_correct_answer"] and review_access["show_answer_key"]:
            c_raw = q.get("correct_answer")
            q_item["correct_answer"] = c_raw
            q_item["correct_answer_display"] = (
                _resolve_option_display(c_raw, options)
                if q_type in ("mcq", "single_select", "true_false", "boolean")
                else c_raw
            )
            q_item["accepted_answers"] = snap.get("accepted_answers")
        else:
            q_item["correct_answer"] = None
            q_item["correct_answer_display"] = None

        if review_access["show_explanation"]:
            q_item["explanation"] = q.get("explanation") or q.get("qb_explanation") or ""
            q_item["model_answer"] = q.get("model_answer") or q.get("qb_model_answer") or ""
            q_item["formula"] = q.get("formula") or snap.get("formula") or ""
            q_item["important_concept"] = q.get("important_concept") or snap.get("important_concept") or ""
            q_item["common_mistake"] = q.get("common_mistake") or snap.get("common_mistake") or ""
            q_item["step_by_step_solution"] = _safe_json(q.get("step_by_step_solution"), snap.get("step_by_step_solution") or [])
        else:
            q_item["explanation"] = None
            q_item["model_answer"] = None
            q_item["formula"] = None
            q_item["important_concept"] = None
            q_item["common_mistake"] = None
            q_item["step_by_step_solution"] = []

        reviewed_questions.append(q_item)

    # Authoritative official score from submission when available
    total_marks = float(exam.get("total_marks") or computed_max_marks or 100.0)
    official_score = (
        float(submission["score"])
        if (submission and submission.get("score") is not None)
        else (round(max(0.0, computed_total_score), 2) if pending_count == 0 else None)
    )
    passing_marks = float(exam.get("passing_marks") or (total_marks * 0.33))
    marks_pct = round((official_score / total_marks) * 100.0, 2) if (official_score is not None and total_marks > 0) else None
    is_pass = submission.get("is_pass") if (submission and submission.get("is_pass") is not None) else (
        (official_score >= passing_marks) if official_score is not None else None
    )

    total_q = len(reviewed_questions)
    attempted_q = total_q - unanswered_count
    attempt_accuracy_pct = round(((correct_count + (0.5 * partial_count)) / attempted_q) * 100.0, 2) if attempted_q > 0 else None
    completion_rate_pct = round((attempted_q / total_q) * 100.0, 2) if total_q > 0 else None

    # Session total time taken
    time_taken_sec: Optional[int] = None
    if session and session.get("started_at") and (session.get("ended_at") or (submission or {}).get("submitted_at")):
        s_dt = _parse_utc(session.get("started_at"))
        e_dt = _parse_utc(session.get("ended_at") or (submission or {}).get("submitted_at"))
        if s_dt and e_dt and e_dt >= s_dt:
            paused_sec = int(session.get("paused_total_seconds") or 0)
            time_taken_sec = max(0, int((e_dt - s_dt).total_seconds()) - paused_sec)
    elif timed_questions:
        time_taken_sec = int(sum(t[2] for t in timed_questions))

    def _fmt_duration(sec: Optional[int]) -> str:
        if sec is None:
            return "N/A"
        m, s = divmod(sec, 60)
        h, m = divmod(m, 60)
        if h > 0:
            return f"{h}h {m:02d}m {s:02d}s"
        return f"{m:02d}:{s:02d}"

    avg_time_sec = round(sum(t[2] for t in timed_questions) / len(timed_questions), 1) if timed_questions else None
    fastest_q = min(timed_questions, key=lambda x: x[2]) if timed_questions else None
    slowest_q = max(timed_questions, key=lambda x: x[2]) if timed_questions else None

    # Submission type label
    raw_sub_type = str((submission or {}).get("submission_type") or "").lower()
    mon_status = str((session or {}).get("monitoring_status") or "").upper()
    if raw_sub_type == "auto_expired" or mon_status == "AUTO_SUBMITTED":
        sub_type_label = "Time Expired (Auto Submission)"
    elif raw_sub_type == "force_submitted":
        sub_type_label = "Force Submitted by Invigilator"
    elif submission:
        sub_type_label = "Manual Submission"
    else:
        sub_type_label = "Not Attempted"

    # Grade letter
    grade_letter = (submission or {}).get("grade_letter")
    if not grade_letter and marks_pct is not None:
        grade_letter = (
            "A+" if marks_pct >= 90 else ("A" if marks_pct >= 80 else ("B+" if marks_pct >= 70 else (
                "B" if marks_pct >= 60 else ("C" if marks_pct >= 50 else ("D" if marks_pct >= 33 else "F"))
            )))
        )

    # Historical comparison across previous exams by this student in the same institute
    hist_rows = await exec_sql(
        """
        SELECT e.id AS exam_id, e.title, e.exam_date, e.total_marks,
               sub.score, sub.submitted_at,
               COALESCE(NULLIF(BTRIM(e.subject_name), ''), 'General') AS subject_name
        FROM public.exam_submissions sub
        JOIN public.exams e ON e.id = sub.exam_id
        WHERE sub.institute_id = %s::uuid
          AND sub.student_id = %s::uuid
          AND sub.score IS NOT NULL
          AND sub.status IN ('submitted', 'graded', 'evaluated', 'auto_submitted')
        ORDER BY COALESCE(sub.submitted_at, e.created_at) ASC
        LIMIT 12;
        """,
        (institute_id, student_id),
    )
    performance_trend: List[Dict[str, Any]] = []
    for hr in hist_rows:
        tm = float(hr.get("total_marks") or 100.0)
        sc = float(hr.get("score") or 0.0)
        p = round((sc / tm) * 100.0, 1) if tm > 0 else 0.0
        performance_trend.append({
            "exam_id": str(hr["exam_id"]),
            "title": hr["title"],
            "subject_name": hr["subject_name"],
            "score": sc,
            "total_marks": tm,
            "percentage": p,
            "is_current": str(hr["exam_id"]) == str(exam_id),
        })

    # Topic history & practice attempts
    practice_hist_rows = await exec_sql(
        """
        SELECT topic_name, COUNT(*) AS attempts_count,
               MAX(accuracy_pct) AS best_accuracy,
               AVG(accuracy_pct) AS avg_accuracy,
               SUM(COALESCE(correct_count, 0) + COALESCE(incorrect_count, 0)) AS practiced_questions
        FROM public.student_topic_practice_attempts
        WHERE institute_id = %s::uuid AND student_id = %s::uuid AND status = 'completed'
        GROUP BY topic_name;
        """,
        (institute_id, student_id),
    )
    practice_map = {str(r["topic_name"]): r for r in practice_hist_rows}

    # Build enriched topics list
    topics_list: List[Dict[str, Any]] = []
    for t_name, tb in topic_stats_map.items():
        t_total = tb["total"]
        t_acc = round(((tb["correct"] + 0.5 * tb["partial"]) / t_total) * 100.0, 1) if t_total > 0 else 0.0
        perf_label, perf_tier = await _get_performance_level(institute_id, exam, t_acc)
        p_info = practice_map.get(t_name)
        topics_list.append({
            "topic_name": t_name,
            "subject_name": tb["subject_name"],
            "total_questions": t_total,
            "correct": tb["correct"],
            "incorrect": tb["incorrect"],
            "unanswered": tb["skipped"],
            "partial": tb["partial"],
            "pending": tb["pending"],
            "marks_obtained": round(tb["marks_obtained"], 2),
            "max_marks": round(tb["max_marks"], 2),
            "accuracy_pct": t_acc,
            "performance_level": perf_label,
            "performance_tier": perf_tier,
            "question_ids": tb["question_ids"],
            "incorrect_question_ids": tb["incorrect_question_ids"],
            "difficulty_breakdown": tb["difficulty_breakdown"],
            "is_bookmarked": f"topic:{t_name}" in bookmark_map,
            "practice_attempts_count": int(p_info["attempts_count"]) if p_info else 0,
            "practice_avg_accuracy_pct": round(float(p_info["avg_accuracy"] or 0), 1) if p_info else None,
            "practiced_questions": int(p_info["practiced_questions"] or 0) if p_info else 0,
        })
    topics_list.sort(key=lambda x: x["accuracy_pct"])

    # Difficulty analysis list
    difficulty_list: List[Dict[str, Any]] = []
    for d_name in ("Easy", "Moderate", "Difficult"):
        if d_name in difficulty_stats:
            db = difficulty_stats[d_name]
            d_acc = round((db["correct"] / db["total"]) * 100.0, 1) if db["total"] > 0 else 0.0
            difficulty_list.append({**db, "accuracy_pct": d_acc})
    for d_name, db in difficulty_stats.items():
        if d_name not in ("Easy", "Moderate", "Difficult"):
            d_acc = round((db["correct"] / db["total"]) * 100.0, 1) if db["total"] > 0 else 0.0
            difficulty_list.append({**db, "accuracy_pct": d_acc})

    # Personalized Strengths & Areas for Improvement
    strengths: List[str] = []
    improvements: List[str] = []
    for t in reversed(topics_list):
        if t["accuracy_pct"] >= 75 and len(strengths) < 3:
            strengths.append(f"Strong grasp of {t['topic_name']} ({t['accuracy_pct']}% accuracy, {t['correct']}/{t['total_questions']} correct).")
    for t in topics_list:
        if t["accuracy_pct"] < 70 and len(improvements) < 3:
            improvements.append(f"Revise {t['topic_name']} ({t['incorrect']} incorrect, {t['unanswered']} skipped — {t['accuracy_pct']}% accuracy).")
    for d in difficulty_list:
        if d["difficulty"] == "Difficult" and d["accuracy_pct"] < 50 and d["total"] > 0:
            improvements.append(f"Practice advanced/difficult questions ({d['accuracy_pct']}% accuracy on {d['total']} difficult questions).")
    if not strengths and correct_count > 0:
        strengths.append(f"Answered {correct_count} out of {total_q} questions accurately.")
    if not improvements and incorrect_count > 0:
        improvements.append(f"Review the {incorrect_count} incorrect question(s) to close remaining conceptual gaps.")

    weak_topics = [t for t in topics_list if t["accuracy_pct"] < 70]
    next_steps = [
        {
            "id": "review_incorrect",
            "title": "Review Incorrect Questions",
            "subtitle": f"{incorrect_count} Question(s)",
            "target_tab": 0,
            "filter": "incorrect",
        },
        {
            "id": "revise_topics",
            "title": "Revise Weak Topics",
            "subtitle": f"{len(weak_topics)} Topic(s)",
            "target_tab": 2,
            "topic_name": weak_topics[0]["topic_name"] if weak_topics else (topics_list[0]["topic_name"] if topics_list else None),
        },
        {
            "id": "practice_similar",
            "title": "Practice Topic Questions",
            "subtitle": "Targeted Quiz",
            "target_tab": 3,
            "action": "open_practice",
            "topic_name": weak_topics[0]["topic_name"] if weak_topics else (topics_list[0]["topic_name"] if topics_list else None),
        },
        {
            "id": "study_resources",
            "title": "Explore Learning Resources",
            "subtitle": f"{len(topics_list)} Topic(s)",
            "target_tab": 3,
            "topic_name": weak_topics[0]["topic_name"] if weak_topics else (topics_list[0]["topic_name"] if topics_list else None),
        },
    ]

    # Lookups
    lookups = await get_review_lookups(institute_id)

    # Evaluation status label
    if pending_count > 0:
        eval_label = "Evaluation Pending"
    elif submission and submission.get("status") in ("graded", "evaluated"):
        eval_label = "Auto Evaluated" if raw_sub_type != "manual_graded" else "Teacher Evaluated"
    elif submission:
        eval_label = "Submitted"
    else:
        eval_label = "Not Attempted"

    target_classes = _safe_json(exam.get("target_classes"), [])
    class_display = ", ".join(str(c) for c in target_classes) if isinstance(target_classes, list) and target_classes else (student_profile.get("class_name") or "General")

    return {
        "exam": {
            "id": str(exam["id"]),
            "title": exam.get("title") or "Examination",
            "exam_code": exam.get("exam_code") or "",
            "subject_name": subject_name,
            "class_display": class_display,
            "exam_date": str(exam.get("exam_date") or "")[:10],
            "duration_minutes": int(exam.get("duration_minutes") or 0),
            "total_marks": total_marks,
            "passing_marks": passing_marks,
            "exam_mode": exam.get("exam_mode") or exam.get("exam_type") or "Online",
            "exam_category": exam.get("exam_category") or "Assessment",
            "status": exam.get("status") or "scheduled",
            "negative_marking": negative_marking,
        },
        "student": {
            "id": str(student_profile["id"]),
            "full_name": student_profile.get("full_name") or "Student",
            "class_name": student_profile.get("class_name") or "",
            "roll_number": student_profile.get("roll_number"),
            "avatar_url": student_profile.get("avatar_url"),
        },
        "completion_header": {
            "is_completed": submission is not None,
            "title": "Examination Completed!" if submission else "Examination Review",
            "subtitle": "Your attempt has been submitted successfully." if submission else "Review status for this examination.",
            "submission_type": sub_type_label,
            "submitted_at": submission["submitted_at"].isoformat() if (submission and submission.get("submitted_at") and hasattr(submission["submitted_at"], "isoformat")) else (submission or {}).get("submitted_at"),
            "evaluation_status": eval_label,
            "review_availability": review_access["availability_state"],
        },
        "review_access": review_access,
        "summary": {
            "total_questions": total_q,
            "correct_count": correct_count,
            "incorrect_count": incorrect_count,
            "unanswered_count": unanswered_count,
            "partial_count": partial_count,
            "pending_count": pending_count,
            "flagged_count": flagged_count,
            "attempted_count": attempted_q,
            "total_marks": total_marks,
            "marks_obtained": official_score,
            "percentage": marks_pct,
            "attempt_accuracy_pct": attempt_accuracy_pct,
            "completion_rate_pct": completion_rate_pct,
            "negative_marks_deducted": round(total_negative_applied, 2),
            "result_status": "Pending Evaluation" if pending_count > 0 or is_pass is None else ("Pass" if is_pass else "Needs Review"),
            "is_pass": is_pass,
            "grade_letter": grade_letter,
            "time_taken_seconds": time_taken_sec,
            "time_taken_display": _fmt_duration(time_taken_sec),
            "has_question_timings": len(timed_questions) > 0,
            "avg_time_per_question_sec": avg_time_sec,
            "fastest_answer": {"question_number": fastest_q[0], "seconds": round(fastest_q[2], 1)} if fastest_q else None,
            "slowest_answer": {"question_number": slowest_q[0], "seconds": round(slowest_q[2], 1)} if slowest_q else None,
            "time_on_correct_sec": round(time_on_correct, 1) if timed_questions else None,
            "time_on_incorrect_sec": round(time_on_incorrect, 1) if timed_questions else None,
        },
        "questions": reviewed_questions,
        "analytics": {
            "option_choice_counts": option_choice_counts,
            "difficulty_analysis": difficulty_list,
            "performance_trend": performance_trend,
            "strengths": strengths,
            "areas_for_improvement": improvements,
            "next_steps": next_steps,
        },
        "topics": topics_list if review_access["show_topic_performance"] else [],
        "lookups": lookups,
        "candidates": [
            {
                "student_id": str(c["student_id"]),
                "full_name": c["full_name"],
                "class_name": c.get("class_name") or "",
                "roll_number": c.get("roll_number"),
                "score": float(c["score"]) if c.get("score") is not None else None,
                "status": c.get("status") or "",
            }
            for c in candidates_list
        ] if is_staff else [],
    }


# ============================================================================
# LEARNING RESOURCES INTEGRATION & RECOMMENDATION ENGINE
# ============================================================================

async def query_topic_learning_resources(
    institute_id: str,
    student_id: str,
    subject_name: str,
    topic_name: Optional[str] = None,
    resource_type: Optional[str] = None,
    difficulty: Optional[str] = None,
    status_filter: Optional[str] = None,
    bookmarked_only: bool = False,
    search: Optional[str] = None,
    topic_accuracy_pct: Optional[float] = None,
) -> Dict[str, Any]:
    """
    Queries EduSHAMIIT's existing study_materials, library_books/library_digital_files,
    courses/course_topics, and question_bank to build authentic, zero-mock topic recommendations.
    """
    resources: List[Dict[str, Any]] = []

    # Load progress & bookmarks for student
    prog_rows = await exec_sql(
        """
        SELECT resource_source, resource_id, status, progress_pct, playback_position_sec, time_spent_sec, completed_at
        FROM public.student_resource_progress
        WHERE institute_id = %s::uuid AND student_id = %s::uuid;
        """,
        (institute_id, student_id),
    )
    prog_map = {f"{p['resource_source']}:{p['resource_id']}": p for p in prog_rows}

    bm_rows = await exec_sql(
        """
        SELECT item_id FROM public.student_learning_bookmarks
        WHERE institute_id = %s::uuid AND student_id = %s::uuid AND item_type = 'resource';
        """,
        (institute_id, student_id),
    )
    bookmarked_ids = {str(b["item_id"]) for b in bm_rows}

    topic_kw = (topic_name or "").strip().lower()
    subj_kw = (subject_name or "").strip().lower()

    def _map_material_type(raw: str) -> str:
        r = (raw or "").lower()
        if "video" in r:
            return "video"
        if "quiz" in r or "test" in r:
            return "quiz"
        if "worksheet" in r or "assignment" in r:
            return "worksheet"
        if "sim" in r or "interactive" in r or "3d" in r:
            return "simulation"
        if "slide" in r or "ppt" in r or "presentation" in r:
            return "presentation"
        if "audio" in r:
            return "audio"
        return "notes"

    # 1. Existing study_materials
    sm_rows = await exec_sql(
        """
        SELECT sm.*, COALESCE(s.name, asub.name, '') AS subj_name, COALESCE(p.full_name, 'Faculty') AS creator_name
        FROM public.study_materials sm
        LEFT JOIN public.subjects s ON s.id = sm.subject_id
        LEFT JOIN public.academic_subjects asub ON asub.id = sm.subject_id
        LEFT JOIN public.profiles p ON p.id = sm.teacher_id
        WHERE sm.institute_id = %s::uuid
        ORDER BY sm.created_at DESC
        LIMIT 80;
        """,
        (institute_id,),
    )
    for sm in sm_rows:
        r_id = str(sm["id"])
        r_type = _map_material_type(str(sm.get("material_type") or "notes"))
        title = str(sm.get("title") or "Study Material")
        desc = str(sm.get("description") or "")
        s_name = str(sm.get("subj_name") or subject_name or "General")
        attachments = _safe_json(sm.get("attachment_urls"), [])
        first_url = attachments[0] if isinstance(attachments, list) and attachments else None
        if isinstance(first_url, dict):
            first_url = first_url.get("url") or first_url.get("file_url")

        haystack = f"{title} {desc} {s_name}".lower()
        relevance = 1
        if subj_kw and subj_kw in haystack:
            relevance += 3
        if topic_kw and topic_kw in haystack:
            relevance += 5
        if subj_kw and subj_kw != "general" and topic_kw and (subj_kw not in haystack and topic_kw not in haystack):
            # Keep institute materials only if partially relevant or topic filter is empty
            if topic_kw not in haystack and subj_kw not in haystack:
                continue

        prog = prog_map.get(f"study_material:{r_id}")
        bm_key = f"study_material:{r_id}"
        resources.append({
            "id": r_id,
            "source": "study_material",
            "title": title,
            "description": desc,
            "resource_type": r_type,
            "subject_name": s_name,
            "topic_name": topic_name or s_name,
            "difficulty": "Intermediate",
            "duration_label": "10 min",
            "url": first_url,
            "creator_name": sm.get("creator_name") or "Faculty",
            "status": (prog or {}).get("status") or "not_started",
            "progress_pct": float((prog or {}).get("progress_pct") or 0),
            "playback_position_sec": int((prog or {}).get("playback_position_sec") or 0),
            "is_bookmarked": bm_key in bookmarked_ids or r_id in bookmarked_ids,
            "relevance_score": relevance,
            "recommendation_reason": (
                f"Matches {topic_name}" if topic_kw and topic_kw in haystack
                else f"Recommended {s_name} study resource"
            ),
            "created_at": sm["created_at"].isoformat() if hasattr(sm.get("created_at"), "isoformat") else None,
        })

    # 2. Existing library_books (digital books / videos / e-books)
    lb_rows = await exec_sql(
        """
        SELECT lb.id, lb.title, lb.subtitle, lb.description, lb.author, lb.subject, lb.difficulty_level,
               lb.digital_url, lb.preview_url, lb.cover_url, lb.rating, lb.view_count, lb.language_name, lb.created_at,
               ldf.file_type, ldf.stream_url, ldf.duration_seconds, ldf.file_size_bytes
        FROM public.library_books lb
        LEFT JOIN LATERAL (
            SELECT file_type, stream_url, duration_seconds, file_size_bytes
            FROM public.library_digital_files
            WHERE book_id = lb.id
            ORDER BY is_primary DESC, sort_order ASC LIMIT 1
        ) ldf ON TRUE
        WHERE lb.institute_id = %s::uuid
          AND lb.archived_at IS NULL
          AND COALESCE(lb.is_digital, FALSE) = TRUE
        ORDER BY lb.created_at DESC
        LIMIT 80;
        """,
        (institute_id,),
    )
    for lb in lb_rows:
        r_id = str(lb["id"])
        title = str(lb.get("title") or "Digital Resource")
        desc = str(lb.get("description") or lb.get("subtitle") or "")
        s_name = str(lb.get("subject") or subject_name or "General")
        f_type = str(lb.get("file_type") or "").lower()
        r_type = "video" if "video" in f_type or "mp4" in f_type else ("audio" if "audio" in f_type else "ebook")
        haystack = f"{title} {desc} {s_name}".lower()
        if subj_kw and subj_kw != "general" and subj_kw not in haystack and (not topic_kw or topic_kw not in haystack):
            continue
        relevance = 2 + (5 if topic_kw and topic_kw in haystack else 0) + (3 if subj_kw and subj_kw in haystack else 0)
        prog = prog_map.get(f"library_book:{r_id}")
        bm_key = f"library_book:{r_id}"
        dur_sec = int(lb.get("duration_seconds") or 0)
        dur_lbl = f"{max(1, dur_sec // 60)} min" if dur_sec > 0 else "Self-paced"
        size_bytes = int(lb.get("file_size_bytes") or 0)
        size_lbl = f"{round(size_bytes / (1024 * 1024), 1)} MB" if size_bytes > 0 else None
        resources.append({
            "id": r_id,
            "source": "library_book",
            "title": title,
            "description": desc,
            "resource_type": r_type,
            "subject_name": s_name,
            "topic_name": topic_name or s_name,
            "difficulty": str(lb.get("difficulty_level") or "Intermediate").title(),
            "duration_label": dur_lbl,
            "file_size_label": size_lbl,
            "language": lb.get("language_name"),
            "thumbnail_url": lb.get("cover_url"),
            "url": lb.get("stream_url") or lb.get("digital_url") or lb.get("preview_url"),
            "creator_name": lb.get("author") or "Library",
            "rating": float(lb["rating"]) if lb.get("rating") is not None and float(lb["rating"]) > 0 else None,
            "view_count": int(lb["view_count"]) if lb.get("view_count") is not None and int(lb["view_count"]) > 0 else None,
            "status": (prog or {}).get("status") or "not_started",
            "progress_pct": float((prog or {}).get("progress_pct") or 0),
            "playback_position_sec": int((prog or {}).get("playback_position_sec") or 0),
            "is_bookmarked": bm_key in bookmarked_ids or r_id in bookmarked_ids,
            "relevance_score": relevance,
            "recommendation_reason": (
                f"Recommended for {topic_name}" if topic_kw and topic_kw in haystack
                else f"Library digital resource for {s_name}"
            ),
            "created_at": lb["created_at"].isoformat() if hasattr(lb.get("created_at"), "isoformat") else None,
        })

    # 3. Existing LMS Course Chapters & Topics
    ct_rows = await exec_sql(
        """
        SELECT ct.id, ct.title, ct.content, ct.created_at,
               cc.title AS chapter_title, c.title AS course_title,
               COALESCE(s.name, asub.name, '') AS subj_name,
               COALESCE(stp.completed, FALSE) AS lms_completed
        FROM public.course_topics ct
        JOIN public.course_chapters cc ON cc.id = ct.chapter_id
        JOIN public.courses c ON c.id = cc.course_id
        LEFT JOIN public.subjects s ON s.id = c.subject_id
        LEFT JOIN public.academic_subjects asub ON asub.id = c.subject_id
        LEFT JOIN public.student_topic_progress stp ON stp.topic_id = ct.id AND stp.student_id = %s::uuid
        WHERE ct.institute_id = %s::uuid
        ORDER BY ct.topic_order ASC
        LIMIT 80;
        """,
        (student_id, institute_id),
    )
    for ct in ct_rows:
        r_id = str(ct["id"])
        title = str(ct.get("title") or "Lesson")
        desc = str(ct.get("content") or f"Lesson from {ct.get('course_title')} • {ct.get('chapter_title')}")
        s_name = str(ct.get("subj_name") or subject_name or "General")
        haystack = f"{title} {ct.get('chapter_title') or ''} {ct.get('course_title') or ''} {s_name}".lower()
        if subj_kw and subj_kw != "general" and subj_kw not in haystack and (not topic_kw or topic_kw not in haystack):
            continue
        relevance = 2 + (5 if topic_kw and topic_kw in haystack else 0) + (3 if subj_kw and subj_kw in haystack else 0)
        prog = prog_map.get(f"course_topic:{r_id}")
        bm_key = f"course_topic:{r_id}"
        status_val = "completed" if ct.get("lms_completed") else ((prog or {}).get("status") or "not_started")
        resources.append({
            "id": r_id,
            "source": "course_topic",
            "title": title,
            "description": desc[:260],
            "full_content": ct.get("content") or "",
            "resource_type": "notes",
            "subject_name": s_name,
            "topic_name": topic_name or ct.get("chapter_title") or s_name,
            "difficulty": "Basic",
            "duration_label": "8 min read",
            "creator_name": ct.get("course_title") or "LMS Course",
            "status": status_val,
            "progress_pct": 100.0 if status_val == "completed" else float((prog or {}).get("progress_pct") or 0),
            "playback_position_sec": 0,
            "is_bookmarked": bm_key in bookmarked_ids or r_id in bookmarked_ids,
            "relevance_score": relevance,
            "recommendation_reason": f"Course lesson covering {ct.get('chapter_title') or s_name}",
            "created_at": ct["created_at"].isoformat() if hasattr(ct.get("created_at"), "isoformat") else None,
        })

    # 4. Question Bank Topic Practice Quiz entry (authentic count from question_bank!)
    qb_rows = await exec_sql(
        """
        SELECT COUNT(*)::INT AS q_count
        FROM public.question_bank qb
        LEFT JOIN public.subjects s ON s.id = qb.subject_id
        LEFT JOIN public.academic_subjects asub ON asub.id = qb.subject_id
        WHERE qb.institute_id = %s::uuid
          AND qb.deleted_at IS NULL
          AND COALESCE(qb.is_active, TRUE) = TRUE
          AND COALESCE(qb.status, 'approved') <> 'rejected'
          AND (
              %s = ''
              OR LOWER(COALESCE(qb.topic, '')) LIKE '%%' || %s || '%%'
              OR LOWER(COALESCE(qb.chapter, '')) LIKE '%%' || %s || '%%'
              OR LOWER(COALESCE(s.name, asub.name, '')) LIKE '%%' || %s || '%%'
          );
        """,
        (institute_id, topic_kw or subj_kw, topic_kw or subj_kw, topic_kw or subj_kw, subj_kw),
    )
    qb_count = int(qb_rows[0]["q_count"]) if qb_rows else 0
    if qb_count > 0:
        quiz_id = f"quiz:{topic_name or subject_name}"
        prog = prog_map.get(f"practice_quiz:{quiz_id}")
        bm_key = f"practice_quiz:{quiz_id}"
        resources.append({
            "id": quiz_id,
            "source": "practice_quiz",
            "title": f"{topic_name or subject_name} — Practice Quiz",
            "description": f"Practice from {qb_count} curated question bank item(s) to strengthen accuracy and speed.",
            "resource_type": "quiz",
            "subject_name": subject_name,
            "topic_name": topic_name or subject_name,
            "difficulty": "Intermediate",
            "duration_label": f"{min(20, qb_count)} Questions",
            "question_count": qb_count,
            "creator_name": "EduSHAMIIT Question Bank",
            "status": (prog or {}).get("status") or "not_started",
            "progress_pct": float((prog or {}).get("progress_pct") or 0),
            "playback_position_sec": 0,
            "is_bookmarked": bm_key in bookmarked_ids or quiz_id in bookmarked_ids,
            "relevance_score": 10 if (topic_accuracy_pct is not None and topic_accuracy_pct < 75) else 7,
            "recommendation_reason": (
                f"Targeted practice for {topic_name} ({topic_accuracy_pct}% accuracy)"
                if topic_accuracy_pct is not None else f"{qb_count} practice questions available"
            ),
        })

    # Apply filters
    filtered = resources
    if resource_type and resource_type.lower() not in ("all", "recommended", ""):
        rt = resource_type.lower().strip()
        if rt == "bookmarked":
            filtered = [r for r in filtered if r.get("is_bookmarked")]
        else:
            filtered = [r for r in filtered if str(r.get("resource_type") or "").lower() == rt]

    if difficulty and difficulty.lower() not in ("all", ""):
        df = difficulty.lower().strip()
        filtered = [r for r in filtered if str(r.get("difficulty") or "").lower() == df]

    if status_filter and status_filter.lower() not in ("all", ""):
        sf = status_filter.lower().strip()
        if sf == "bookmarked":
            filtered = [r for r in filtered if r.get("is_bookmarked")]
        else:
            filtered = [r for r in filtered if str(r.get("status") or "").lower() == sf]

    if bookmarked_only:
        filtered = [r for r in filtered if r.get("is_bookmarked")]

    if search and search.strip():
        sq = search.strip().lower()
        filtered = [
            r for r in filtered
            if sq in str(r.get("title") or "").lower()
            or sq in str(r.get("description") or "").lower()
            or sq in str(r.get("topic_name") or "").lower()
        ]

    # Sort: incomplete & high relevance first
    filtered.sort(
        key=lambda r: (
            1 if r.get("status") == "completed" else 0,
            -int(r.get("relevance_score") or 0),
            str(r.get("title") or ""),
        )
    )

    type_counts: Dict[str, int] = {}
    for r in resources:
        rt = str(r.get("resource_type") or "notes")
        type_counts[rt] = type_counts.get(rt, 0) + 1

    return {
        "total_count": len(filtered),
        "all_count": len(resources),
        "type_counts": type_counts,
        "resources": filtered,
        "practice_question_count": qb_count,
    }


# ============================================================================
# PERSONALIZED STUDY PLAN GENERATOR & CRUD
# ============================================================================

async def get_or_generate_study_plan(
    institute_id: str,
    student_id: str,
    exam_id: str,
    subject_name: str,
    topics: List[Dict[str, Any]],
    force_regenerate: bool = False,
) -> Dict[str, Any]:
    plan_rows = await exec_sql(
        """
        SELECT * FROM public.student_study_plans
        WHERE institute_id = %s::uuid AND student_id = %s::uuid AND exam_id = %s::uuid AND deleted_at IS NULL
        LIMIT 1;
        """,
        (institute_id, student_id, exam_id),
    )

    if plan_rows and not force_regenerate:
        plan = plan_rows[0]
        tasks = await exec_sql(
            """
            SELECT * FROM public.student_study_plan_tasks
            WHERE plan_id = %s::uuid AND deleted_at IS NULL
            ORDER BY sort_order ASC, created_at ASC;
            """,
            (str(plan["id"]),),
        )
        return _format_study_plan(plan, tasks)

    if plan_rows:
        plan_id = str(plan_rows[0]["id"])
        # Keep personal tasks, replace auto-generated ones
        await exec_sql(
            """
            UPDATE public.student_study_plan_tasks
            SET deleted_at = now()
            WHERE plan_id = %s::uuid AND is_personal = FALSE AND deleted_at IS NULL;
            """,
            (plan_id,),
            fetch=False,
        )
        plan = plan_rows[0]
    else:
        plan_id = str(uuid.uuid4())
        inserted = await exec_sql(
            """
            INSERT INTO public.student_study_plans (id, institute_id, student_id, exam_id, subject_name, title, created_by, updated_by)
            VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s, %s::uuid, %s::uuid)
            RETURNING *;
            """,
            (plan_id, institute_id, student_id, exam_id, subject_name, f"Study Plan — {subject_name}", student_id, student_id),
        )
        plan = inserted[0]

    # Build real tasks from weak topics & available resources
    sorted_topics = sorted(topics, key=lambda t: t.get("accuracy_pct", 0))
    focus_topics = [t for t in sorted_topics if t.get("accuracy_pct", 100) < 80] or sorted_topics[:2]

    generated_tasks: List[Dict[str, Any]] = []
    sort_idx = 1
    for t in focus_topics[:3]:
        t_name = t["topic_name"]
        res_data = await query_topic_learning_resources(
            institute_id=institute_id,
            student_id=student_id,
            subject_name=subject_name,
            topic_name=t_name,
            topic_accuracy_pct=t.get("accuracy_pct"),
        )
        matched = res_data["resources"]
        # Pick up to 1 video, 1 notes, 1 quiz per weak topic
        for desired_type, prefix, est_mins in (
            ("video", "Watch", 12),
            ("notes", "Read", 10),
            ("quiz", "Practice", 10),
            ("worksheet", "Solve", 15),
        ):
            cand = next((r for r in matched if r.get("resource_type") == desired_type), None)
            if cand:
                generated_tasks.append({
                    "title": f"{prefix}: {cand['title']}",
                    "resource_type": desired_type,
                    "resource_source": cand.get("source"),
                    "resource_id": cand.get("id"),
                    "topic_name": t_name,
                    "estimated_minutes": est_mins,
                    "priority": "high" if t.get("accuracy_pct", 100) < 60 else "medium",
                    "sort_order": sort_idx,
                })
                sort_idx += 1
        if t.get("incorrect", 0) > 0:
            generated_tasks.append({
                "title": f"Revise {t['incorrect']} missed question(s) in {t_name}",
                "resource_type": "revision",
                "resource_source": "exam_review",
                "resource_id": exam_id,
                "topic_name": t_name,
                "estimated_minutes": max(5, t["incorrect"] * 3),
                "priority": "high",
                "sort_order": sort_idx,
            })
            sort_idx += 1

    for gt in generated_tasks[:8]:
        await exec_sql(
            """
            INSERT INTO public.student_study_plan_tasks
                (id, institute_id, plan_id, student_id, title, resource_type, resource_source,
                 resource_id, topic_name, estimated_minutes, priority, sort_order, status, is_personal, created_by, updated_by)
            VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, %s, %s, %s, %s, %s, %s, %s, 'pending', FALSE, %s::uuid, %s::uuid);
            """,
            (
                str(uuid.uuid4()), institute_id, plan_id, student_id,
                gt["title"], gt["resource_type"], gt["resource_source"],
                gt["resource_id"], gt["topic_name"], gt["estimated_minutes"],
                gt["priority"], gt["sort_order"], student_id, student_id,
            ),
            fetch=False,
        )

    tasks = await exec_sql(
        """
        SELECT * FROM public.student_study_plan_tasks
        WHERE plan_id = %s::uuid AND deleted_at IS NULL
        ORDER BY sort_order ASC, created_at ASC;
        """,
        (plan_id,),
    )
    return _format_study_plan(plan, tasks)


def _format_study_plan(plan: Dict[str, Any], tasks: List[Dict[str, Any]]) -> Dict[str, Any]:
    total = len(tasks)
    completed = sum(1 for t in tasks if t.get("status") == "completed")
    remaining_mins = sum(int(t.get("estimated_minutes") or 0) for t in tasks if t.get("status") != "completed")
    pct = round((completed / total) * 100.0, 1) if total > 0 else 0.0
    return {
        "id": str(plan["id"]),
        "title": plan.get("title") or "Personalized Study Plan",
        "subject_name": plan.get("subject_name") or "",
        "target_date": str(plan["target_date"])[:10] if plan.get("target_date") else None,
        "total_activities": total,
        "completed_activities": completed,
        "remaining_activities": total - completed,
        "estimated_minutes_remaining": remaining_mins,
        "completion_pct": pct,
        "tasks": [
            {
                "id": str(t["id"]),
                "title": t["title"],
                "resource_type": t["resource_type"],
                "resource_source": t.get("resource_source"),
                "resource_id": t.get("resource_id"),
                "topic_name": t.get("topic_name"),
                "estimated_minutes": int(t.get("estimated_minutes") or 10),
                "priority": t.get("priority") or "medium",
                "sort_order": int(t.get("sort_order") or 1),
                "status": t.get("status") or "pending",
                "due_date": str(t["due_date"])[:10] if t.get("due_date") else None,
                "is_personal": bool(t.get("is_personal")),
                "completed_at": t["completed_at"].isoformat() if hasattr(t.get("completed_at"), "isoformat") else None,
            }
            for t in tasks
        ],
    }


# ============================================================================
# GROUNDED AI STUDY ASSISTANT (STRICTLY RESPECTS VISIBILITY POLICY)
# ============================================================================

async def answer_study_assistant_message(
    institute_id: str,
    student_id: str,
    exam_id: str,
    topic_name: Optional[str],
    user_message: str,
    review_payload: Dict[str, Any],
) -> Tuple[str, List[str]]:
    """
    Generates a grounded, security-aware tutoring response.
    NEVER reveals locked correct_answer or hidden explanations!
    Uses existing multi-provider LLM router when configured, with deterministic grounded fallback.
    """
    access = review_payload["review_access"]
    can_view = bool(access.get("can_view_answers"))
    exam_title = review_payload["exam"]["title"]
    subject_name = review_payload["exam"]["subject_name"]
    topics = review_payload.get("topics") or []
    active_topic = topic_name or (topics[0]["topic_name"] if topics else subject_name)
    topic_obj = next((t for t in topics if t["topic_name"] == active_topic), None)

    questions = review_payload.get("questions") or []
    topic_qs = [q for q in questions if q.get("topic") == active_topic] or questions
    incorrect_qs = [q for q in topic_qs if q.get("status") in ("incorrect", "partial")]

    # Build sanitized context summary (only authorized fields)
    context_lines = [
        f"Examination: {exam_title} ({subject_name})",
        f"Focus Topic: {active_topic}",
    ]
    if topic_obj:
        context_lines.append(
            f"Student Topic Accuracy: {topic_obj['accuracy_pct']}% ({topic_obj['correct']}/{topic_obj['total_questions']} correct, {topic_obj['incorrect']} incorrect)"
        )
    if incorrect_qs:
        context_lines.append("Authorized Missed Questions Summary:")
        for q in incorrect_qs[:5]:
            line = f"- Q{q['number']}: {q['question_text'][:180]} | Student Answer: {q.get('student_answer_display') or 'Not attempted'}"
            if can_view and q.get("correct_answer_display"):
                line += f" | Correct Answer: {q['correct_answer_display']}"
            if can_view and q.get("explanation"):
                line += f" | Explanation: {str(q['explanation'])[:220]}"
            context_lines.append(line)
    elif not can_view:
        context_lines.append("Note: Official answer key & explanations are currently restricted/locked by institution policy. Do NOT guess or disclose answer keys.")

    prompt_text = (
        "You are EduSHAMIIT's AI Study Assistant helping a student learn after an examination.\n"
        "Strict rules:\n"
        "1. Be encouraging, structured, and concise with clear bullet points.\n"
        "2. NEVER invent official grades, marks, or reveal restricted answer keys if they are not in the context below.\n"
        "3. Focus on helping the student understand concepts and how to avoid mistakes.\n\n"
        f"AUTHORIZED CONTEXT:\n{chr(10).join(context_lines)}\n\n"
        f"STUDENT QUESTION: {user_message}"
    )

    # Attempt configured LLM via existing app.agents.router
    ai_reply: Optional[str] = None
    try:
        from app.agents.router import get_llm
        llm = get_llm(user_id=student_id)
        if llm is not None:
            resp = await llm.ainvoke(prompt_text)
            content = getattr(resp, "content", None) or str(resp)
            if content and content.strip():
                ai_reply = content.strip()
    except Exception:
        ai_reply = None

    # Deterministic grounded tutor fallback when no LLM provider key is active
    if not ai_reply:
        msg_l = user_message.lower()
        parts: List[str] = []
        if "mistake" in msg_l or "wrong" in msg_l or "incorrect" in msg_l:
            if not can_view:
                parts.append(
                    f"Detailed answer keys for **{exam_title}** are currently locked until the review policy permits viewing. "
                    f"However, you had **{len(incorrect_qs)}** missed question(s) in **{active_topic}**."
                )
            elif incorrect_qs:
                parts.append(f"Here is a breakdown of your mistakes in **{active_topic}**:")
                for q in incorrect_qs[:4]:
                    exp = q.get("explanation") or q.get("important_concept") or "Review the core concept behind this question."
                    parts.append(
                        f"- **Q{q['number']}**: Your answer was *{q.get('student_answer_display') or 'Skipped'}*. "
                        f"Correct answer: **{q.get('correct_answer_display') or 'N/A'}**.\n  *Why:* {exp}"
                    )
            else:
                parts.append(f"Great job! You have no incorrect answers recorded in **{active_topic}**.")
        elif "plan" in msg_l or "revise" in msg_l:
            acc_str = f"{topic_obj['accuracy_pct']}%" if topic_obj else "your current score"
            parts.append(f"**Recommended Revision Plan for {active_topic}** (Current accuracy: {acc_str}):")
            parts.append("1. **Concept Refresh (10 min):** Review the core definitions and formulas in your topic study notes.")
            parts.append("2. **Error Audit (10 min):** Re-read the explanation for each missed question and note the common trap.")
            parts.append("3. **Active Recall (10 min):** Launch a 5–10 question Topic Practice Quiz to verify mastery.")
        elif "flashcard" in msg_l or "point" in msg_l or "summar" in msg_l:
            parts.append(f"**Key Revision Points for {active_topic} ({subject_name}):**")
            concepts = [q.get("important_concept") or q.get("explanation") or q.get("question_text") for q in topic_qs[:4]]
            for i, c in enumerate(concepts, 1):
                if c:
                    parts.append(f"{i}. {str(c)[:180]}")
        else:
            parts.append(f"Let's strengthen **{active_topic}** in **{subject_name}**:")
            if topic_obj:
                parts.append(
                    f"- Your performance here is **{topic_obj['accuracy_pct']}%** "
                    f"({topic_obj['correct']} correct out of {topic_obj['total_questions']})."
                )
            if can_view and incorrect_qs:
                q0 = incorrect_qs[0]
                parts.append(f"- Start by revisiting **Q{q0['number']}**: {q0.get('explanation') or q0.get('question_text')[:160]}")
            parts.append("- Use the **Practice Quiz** button in Learning Resources to test yourself on similar questions.")
        ai_reply = "\n\n".join(parts)

    suggestions = [
        f"Explain my mistakes in {active_topic}",
        f"Give me important points for {active_topic}",
        "Suggest a study plan",
        "Create flashcards for revision",
    ]
    return ai_reply, suggestions


# ============================================================================
# AUTHORIZED PDF REPORT GENERATOR (REPORTLAB)
# ============================================================================

def generate_review_pdf_bytes(review_payload: Dict[str, Any]) -> bytes:
    """
    Generates a clean ReportLab PDF of the Post-Exam Review,
    strictly respecting review_access visibility flags (never leaking locked keys).
    """
    buf = io.BytesIO()
    doc = SimpleDocTemplate(buf, pagesize=A4, leftMargin=16 * mm, rightMargin=16 * mm, topMargin=14 * mm, bottomMargin=14 * mm)
    styles = getSampleStyleSheet()
    title_style = ParagraphStyle("RevTitle", parent=styles["Heading1"], fontSize=16, textColor=colors.HexColor("#0F172A"), spaceAfter=4)
    sub_style = ParagraphStyle("RevSub", parent=styles["Normal"], fontSize=9.5, textColor=colors.HexColor("#475569"), spaceAfter=10)
    sec_style = ParagraphStyle("RevSec", parent=styles["Heading2"], fontSize=12, textColor=colors.HexColor("#1E3A8A"), spaceBefore=10, spaceAfter=6)
    body_style = ParagraphStyle("RevBody", parent=styles["Normal"], fontSize=9, leading=13, textColor=colors.HexColor("#1E293B"))

    exam = review_payload["exam"]
    student = review_payload["student"]
    summary = review_payload["summary"]
    access = review_payload["review_access"]
    topics = review_payload.get("topics") or []
    questions = review_payload.get("questions") or []

    story: List[Any] = [
        Paragraph(f"EduSHAMIIT — Post-Exam Review Report", title_style),
        Paragraph(
            f"<b>{exam['title']}</b> &nbsp;|&nbsp; Subject: {exam['subject_name']} &nbsp;|&nbsp; "
            f"Student: {student['full_name']} ({student.get('class_name') or 'N/A'}) &nbsp;|&nbsp; "
            f"Generated: {datetime.now(timezone.utc).strftime('%d %b %Y %H:%M UTC')}",
            sub_style,
        ),
    ]

    score_str = f"{summary['marks_obtained']} / {summary['total_marks']}" if summary["marks_obtained"] is not None else "Pending"
    pct_str = f"{summary['percentage']}%" if summary["percentage"] is not None else "N/A"
    kpi_table = Table(
        [
            ["Score", "Percentage", "Correct", "Incorrect", "Skipped", "Result"],
            [
                score_str,
                pct_str,
                str(summary["correct_count"]),
                str(summary["incorrect_count"]),
                str(summary["unanswered_count"]),
                str(summary["result_status"]),
            ],
        ],
        colWidths=[28 * mm] * 6,
    )
    kpi_table.setStyle(TableStyle([
        ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#EFF6FF")),
        ("TEXTCOLOR", (0, 0), (-1, 0), colors.HexColor("#1D4ED8")),
        ("FONTNAME", (0, 0), (-1, 0), "Helvetica-Bold"),
        ("FONTSIZE", (0, 0), (-1, -1), 9),
        ("ALIGN", (0, 0), (-1, -1), "CENTER"),
        ("BOX", (0, 0), (-1, -1), 0.6, colors.HexColor("#CBD5E1")),
        ("INNERGRID", (0, 0), (-1, -1), 0.4, colors.HexColor("#E2E8F0")),
        ("TOPPADDING", (0, 0), (-1, -1), 6),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 6),
    ]))
    story.extend([kpi_table, Spacer(1, 8)])

    if topics:
        story.append(Paragraph("Topic-Wise Performance", sec_style))
        t_rows = [["Topic", "Qs", "Correct", "Incorrect", "Accuracy", "Level"]]
        for t in topics:
            t_rows.append([
                str(t["topic_name"])[:40],
                str(t["total_questions"]),
                str(t["correct"]),
                str(t["incorrect"]),
                f"{t['accuracy_pct']}%",
                str(t["performance_level"]),
            ])
        t_tbl = Table(t_rows, colWidths=[62 * mm, 16 * mm, 20 * mm, 20 * mm, 24 * mm, 34 * mm])
        t_tbl.setStyle(TableStyle([
            ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#F1F5F9")),
            ("FONTNAME", (0, 0), (-1, 0), "Helvetica-Bold"),
            ("FONTSIZE", (0, 0), (-1, -1), 8.5),
            ("BOX", (0, 0), (-1, -1), 0.5, colors.HexColor("#CBD5E1")),
            ("INNERGRID", (0, 0), (-1, -1), 0.3, colors.HexColor("#E2E8F0")),
            ("TOPPADDING", (0, 0), (-1, -1), 4),
            ("BOTTOMPADDING", (0, 0), (-1, -1), 4),
        ]))
        story.extend([t_tbl, Spacer(1, 8)])

    story.append(Paragraph("Question Review", sec_style))
    if not access.get("can_view_answers"):
        story.append(Paragraph(access.get("lock_reason") or "Answer keys are restricted by institution policy.", body_style))
    else:
        for q in questions:
            q_hdr = f"<b>Q{q['number']}.</b> {q['question_text']} <i>({q['status'].upper()}, {q.get('marks_obtained')}/{q['max_marks']} marks)</i>"
            story.append(Paragraph(q_hdr, body_style))
            if access.get("show_student_answer"):
                story.append(Paragraph(f"Your Answer: {q.get('student_answer_display') or 'Not Attempted'}", body_style))
            if access.get("show_correct_answer") and q.get("correct_answer_display") is not None:
                story.append(Paragraph(f"Correct Answer: <b>{q.get('correct_answer_display')}</b>", body_style))
            if access.get("show_explanation") and q.get("explanation"):
                story.append(Paragraph(f"Explanation: {q['explanation']}", body_style))
            story.append(Spacer(1, 5))

    doc.build(story)
    return buf.getvalue()
