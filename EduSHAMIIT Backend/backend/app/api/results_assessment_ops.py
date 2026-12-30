"""
Results & Assessment Operations API Router — Analytics, Moderation, Publication,
Revaluation & Appeal, Remedial & Improvement, All 12 Settings Sub-tabs, Audit, File Uploads, and Student/Parent Portals.
All DB logic strictly executes via PostgreSQL Stored Procedures (Migrations 605-608).
"""
from __future__ import annotations

import json
import logging
import uuid
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, File, HTTPException, Query, UploadFile
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field

from app.api.results_assessment import _handle_pg_error, _require_perm, _resolve_institute
from app.middleware.auth import get_current_user, require_institute_id, require_module_rbac
from app.services.minio_client import minio_client
from app.services.results_assessment_service import generate_excel_workbook, ra_proc

logger = logging.getLogger(__name__)
router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("results_assessment.screen.main.view", "results_assessment.screen.main.read", "academic_teacher_portal.screen.results_assessment.view", "academic_student_portal.screen.results.view"),
        create_keys=("results_assessment.screen.main.create", "academic_teacher_portal.screen.results_assessment.create"),
        update_keys=("results_assessment.screen.main.update", "academic_teacher_portal.screen.results_assessment.update"),
        delete_keys=("results_assessment.screen.main.delete", "academic_teacher_portal.screen.results_assessment.delete"),
        block_non_staff_writes=True,
        student_allowed_post_suffixes=("/revaluation",),
    ))])
class ModerationActionPayload(BaseModel):
    assessment_ids: List[str]
    action: str = Field(..., pattern="^(SUBMIT|REVIEW|APPROVE|RETURN|REJECT|FINALIZE|REOPEN)$")
    remarks: str = ""


class PublishResultsPayload(BaseModel):
    title: Optional[str] = None
    academic_year: str = "2026-27"
    term_code: str = "TERM_1"
    assessment_type_code: str = "TERM_EXAM"
    class_name: Optional[str] = None
    publish_scope: str = "ALL"
    visibility_config: Dict[str, Any] = Field(default_factory=lambda: {"students": True, "parents": True, "teachers": True})
    publish_items_config: Dict[str, Any] = Field(default_factory=lambda: {"marks": True, "grades": True, "rank": True, "remarks": True, "lock_marks": True})
    notification_config: Dict[str, Any] = Field(default_factory=lambda: {"notify_students": True, "notify_parents": True, "custom_message": ""})
    is_scheduled: bool = False
    scheduled_at: Optional[str] = None
    idempotency_key: Optional[str] = None


class RevaluationSubmitPayload(BaseModel):
    student_id: str
    result_id: Optional[str] = None
    academic_year: str = "2026-27"
    term_code: str = "TERM_1"
    class_name: str = "Class 10"
    section_name: str = "A"
    subject_name: str
    exam_label: Optional[str] = None
    request_type: str = "REVALUATION"
    original_marks: float = 0.0
    max_marks: float = 100.0
    reason: str = Field(..., min_length=3, max_length=1000)
    supporting_doc_url: Optional[str] = None
    waive_fee: bool = False
    assigned_reviewer_id: Optional[str] = None


class RevaluationReviewPayload(BaseModel):
    action: str = Field(..., pattern="^(ASSIGN_REVIEWER|APPROVE|UPDATE_MARKS|REJECT|RETURN|REOPEN)$")
    revised_marks: Optional[float] = None
    reviewer_remarks: str = ""
    assigned_reviewer_id: Optional[str] = None


# ============================================================================
# TAB 3: ANALYSIS & INSIGHTS
# ============================================================================
@router.get("/analytics/insights")
async def get_ra_analytics_insights(
    institution_id: Optional[str] = Query(None),
    academic_year: str = Query("2026-27"),
    term_code: Optional[str] = Query(None),
    class_name: Optional[str] = Query(None),
    section_name: Optional[str] = Query(None),
    subject_name: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "results", "view")
    data = await ra_proc(
        "fn_ra_get_analytics_insights",
        ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT"],
        (eff_institute, academic_year, term_code, class_name, section_name, subject_name),
    )
    return {"success": True, "data": data or {}}


# ============================================================================
# TAB 5: MODERATION & APPROVAL
# ============================================================================
@router.get("/moderation/queue")
async def get_moderation_queue(
    institution_id: Optional[str] = Query(None),
    academic_year: Optional[str] = Query(None),
    term_code: Optional[str] = Query(None),
    class_name: Optional[str] = Query(None),
    section_name: Optional[str] = Query(None),
    subject_name: Optional[str] = Query(None),
    status_filter: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    sort_by: str = Query("updated_at"),
    sort_order: str = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "moderation", "view")
    data = await ra_proc(
        "fn_ra_list_moderation_queue",
        [
            "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT",
            "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT",
            "%s::INTEGER", "%s::INTEGER",
        ],
        (
            eff_institute, academic_year, term_code, class_name, section_name,
            subject_name, status_filter, search, sort_by, sort_order,
            page, page_size,
        ),
    )
    return {"success": True, "data": data or {}}


@router.post("/moderation/action")
async def execute_moderation_action(
    payload: ModerationActionPayload,
    institution_id: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    perm_action = "approve" if payload.action in ("APPROVE", "FINALIZE") else "edit"
    await _require_perm(user, eff_institute, "moderation", perm_action)
    try:
        res = await ra_proc(
            "fn_ra_moderation_action",
            ["%s::UUID", "%s::JSONB", "%s::TEXT", "%s::TEXT", "%s::UUID", "%s::TEXT"],
            (eff_institute, json.dumps(payload.assessment_ids), payload.action, payload.remarks, user.get("id"), user.get("role") or ""),
        )
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


# ============================================================================
# TAB 6: PUBLISH RESULTS
# ============================================================================
@router.get("/publications/validate")
async def validate_publication_readiness(
    institution_id: Optional[str] = Query(None),
    academic_year: str = Query("2026-27"),
    term_code: str = Query("TERM_1"),
    class_name: Optional[str] = Query(None),
    section_name: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "results", "view")
    data = await ra_proc(
        "fn_ra_validate_publication",
        ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT"],
        (eff_institute, academic_year, term_code, class_name, section_name),
    )
    return {"success": True, "data": data or {}}


@router.post("/publications/publish")
async def publish_results_batch(
    payload: PublishResultsPayload,
    institution_id: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "results", "publish")
    try:
        res = await ra_proc(
            "fn_ra_publish_results",
            ["%s::UUID", "%s::JSONB", "%s::UUID"],
            (eff_institute, json.dumps(payload.model_dump()), user.get("id")),
        )
        # Generate immutable document snapshots for newly published results using Assignment Engine
        if res and not res.get("scheduled") and not res.get("idempotent_replay"):
            from app.services.xp_engine import exec_sql
            cls_clause = "AND LOWER(class_name) = LOWER(%s)" if payload.class_name and payload.class_name not in ("All Classes", "ALL") else ""
            q_params = [eff_institute, payload.academic_year]
            if cls_clause:
                q_params.append(payload.class_name)
            pub_rows = await exec_sql(
                f"SELECT id::TEXT AS id, student_id::TEXT AS student_id FROM public.ra_student_results WHERE institute_id = %s::UUID AND academic_year = %s AND is_published = TRUE {cls_clause} LIMIT 250",
                tuple(q_params),
            )
            for pr in pub_rows:
                try:
                    await ra_proc(
                        "fn_ra_studio_record_generated_document",
                        ["%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::INTEGER", "%s::TEXT", "%s::TEXT", "%s::UUID"],
                        (eff_institute, pr["id"], None, None, None, 45, "GENERATED", "", user.get("id")),
                    )
                except Exception as doc_exc:
                    logger.warning("Snapshot record warning for %s: %s", pr["id"], doc_exc)
                if pr.get("student_id"):
                    try:
                        from app.services.notification_hub import emit_notification
                        await emit_notification(
                            title=f"Exam Results Published ({payload.academic_year})",
                            message=f"{payload.title or 'Assessment results'} are now available to view.",
                            notif_type="result_published",
                            category="Results",
                            priority="high",
                            institute_id=eff_institute,
                            user_id=str(pr["student_id"]),
                            reference_id=str(pr["id"]),
                            reference_type="exam_result",
                            action_url="/student/results",
                            portal_scope="student",
                            actor_id=str(user.get("id") or "") or None,
                            dedupe_key=f"respub:{pr['id']}:{pr['student_id']}",
                        )
                    except Exception:
                        pass
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.get("/publications/batches")
async def list_publication_batches(
    institution_id: Optional[str] = Query(None),
    academic_year: Optional[str] = Query(None),
    sort_by: str = Query("created_at"),
    sort_order: str = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "results", "view")
    data = await ra_proc(
        "fn_ra_list_publication_batches",
        ["%s::UUID", "%s::TEXT", "%s::INTEGER", "%s::INTEGER", "%s::TEXT", "%s::TEXT"],
        (eff_institute, academic_year, page, page_size, sort_by, sort_order),
    )
    return {"success": True, "data": data or {}}


@router.post("/publications/batches/{batch_id}/{action}")
async def manage_publication_batch(
    batch_id: str,
    action: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "publish")
    try:
        res = await ra_proc(
            "fn_ra_manage_publication_batch",
            ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::UUID"],
            (institute_id, batch_id, action, user.get("id")),
        )
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


# ============================================================================
# TAB 7: REVALUATION & APPEAL
# ============================================================================
@router.get("/revaluation")
async def list_revaluation_requests(
    institution_id: Optional[str] = Query(None),
    academic_year: Optional[str] = Query(None),
    term_code: Optional[str] = Query(None),
    class_name: Optional[str] = Query(None),
    section_name: Optional[str] = Query(None),
    subject_name: Optional[str] = Query(None),
    request_type: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    sort_by: str = Query("submitted_at"),
    sort_order: str = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "revaluation", "view")
    data = await ra_proc(
        "fn_ra_list_revaluation_requests",
        [
            "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT",
            "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT",
            "%s::TEXT", "%s::INTEGER", "%s::INTEGER",
        ],
        (
            eff_institute, academic_year, term_code, class_name, section_name,
            subject_name, request_type, status, search, sort_by,
            sort_order, page, page_size,
        ),
    )
    return {"success": True, "data": data or {}}


@router.post("/revaluation")
async def submit_revaluation_request(
    payload: RevaluationSubmitPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "revaluation", "create")
    role = (user.get("role") or "").strip().lower()
    if role == "student" and payload.student_id != user.get("id"):
        raise HTTPException(status_code=403, detail="Students can only submit revaluation requests for themselves.")
    try:
        res = await ra_proc(
            "fn_ra_submit_revaluation",
            ["%s::UUID", "%s::JSONB", "%s::UUID"],
            (institute_id, json.dumps(payload.model_dump()), user.get("id")),
        )
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.post("/revaluation/{request_id}/action")
async def review_revaluation_request(
    request_id: str,
    payload: RevaluationReviewPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "revaluation", "approve" if payload.action in ("APPROVE", "UPDATE_MARKS") else "edit")
    try:
        res = await ra_proc(
            "fn_ra_review_revaluation",
            ["%s::UUID", "%s::UUID", "%s::JSONB", "%s::UUID"],
            (institute_id, request_id, json.dumps(payload.model_dump()), user.get("id")),
        )
        try:
            from app.services.xp_engine import exec_sql
            from app.services.notification_hub import emit_notification
            rrows = await exec_sql(
                "SELECT student_id::TEXT AS student_id FROM public.ra_revaluation_requests WHERE id = %s::UUID LIMIT 1;",
                (request_id,),
            ) or []
            if rrows and rrows[0].get("student_id"):
                await emit_notification(
                    title=f"Revaluation Request {payload.action.replace('_', ' ').title()}",
                    message=payload.remarks or f"Your exam revaluation request was processed ({payload.action}).",
                    notif_type="exam_result",
                    category="Results",
                    priority="high",
                    institute_id=institute_id,
                    user_id=str(rrows[0]["student_id"]),
                    reference_id=request_id,
                    reference_type="exam_result",
                    action_url="/student/results",
                    portal_scope="student",
                    actor_id=str(user.get("id") or "") or None,
                )
        except Exception:
            pass
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.post("/revaluation/bulk-action")
async def bulk_review_revaluation_requests(
    payload: Dict[str, Any],
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    action = (payload.get("action") or "").upper()
    await _require_perm(user, institute_id, "revaluation", "approve" if action in ("APPROVE", "UPDATE_MARKS") else "edit")
    try:
        res = await ra_proc(
            "fn_ra_bulk_revaluation_action",
            ["%s::UUID", "%s::UUID[]", "%s::TEXT", "%s::TEXT", "%s::UUID"],
            (institute_id, payload.get("request_ids") or [], action, payload.get("remarks") or "Bulk update", user.get("id")),
        )
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


# ============================================================================
# REMEDIAL & IMPROVEMENT
# ============================================================================
@router.get("/remedial")
async def list_remedial_data(
    institution_id: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "remedial", "view")
    data = await ra_proc("fn_ra_list_remedial_data", ["%s::UUID"], (eff_institute,))
    return {"success": True, "data": data or {}}


@router.post("/remedial/programs")
async def upsert_remedial_program(
    payload: Dict[str, Any],
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "remedial", "create")
    res = await ra_proc("fn_ra_upsert_remedial_program", ["%s::UUID", "%s::JSONB", "%s::UUID"], (institute_id, json.dumps(payload), user.get("id")))
    return {"success": True, "data": res}


@router.delete("/remedial/programs/{program_id}")
async def delete_remedial_program(
    program_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "remedial", "delete")
    res = await ra_proc("fn_ra_delete_remedial_program", ["%s::UUID", "%s::UUID"], (institute_id, program_id))
    return {"success": True, "data": res}


@router.post("/remedial/assignments")
async def upsert_remedial_assignment(
    payload: Dict[str, Any],
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "remedial", "edit")
    res = await ra_proc("fn_ra_upsert_remedial_assignment", ["%s::UUID", "%s::JSONB", "%s::UUID"], (institute_id, json.dumps(payload), user.get("id")))
    return {"success": True, "data": res}


@router.post("/remedial/identify-at-risk")
async def auto_identify_at_risk_students(
    threshold: float = Query(40.0),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "remedial", "create")
    res = await ra_proc("fn_ra_auto_identify_at_risk", ["%s::UUID", "%s::NUMERIC", "%s::UUID"], (institute_id, threshold, user.get("id")))
    return {"success": True, "data": res}


# ============================================================================
# TAB 8: SETTINGS (ALL 12 SUB-TABS)
# ============================================================================
@router.put("/settings/{section}")
async def save_module_settings_section(
    section: str,
    payload: Dict[str, Any],
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "approve")
    res = await ra_proc("fn_ra_save_module_settings", ["%s::UUID", "%s::TEXT", "%s::JSONB", "%s::UUID"], (institute_id, section, json.dumps(payload), user.get("id")))
    return {"success": True, "data": res}


@router.post("/settings/assessment-types")
async def upsert_assessment_type(
    payload: Dict[str, Any],
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "evaluation", "edit")
    try:
        res = await ra_proc("fn_ra_upsert_assessment_type", ["%s::UUID", "%s::JSONB", "%s::UUID"], (institute_id, json.dumps(payload), user.get("id")))
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.delete("/settings/assessment-types/{type_id}")
async def delete_assessment_type(
    type_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "evaluation", "delete")
    res = await ra_proc("fn_ra_delete_assessment_type", ["%s::UUID", "%s::UUID"], (institute_id, type_id))
    return {"success": True, "data": res}


@router.get("/settings/weightage-rules")
async def list_weightage_rules(
    academic_year: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "view")
    res = await ra_proc("fn_ra_list_weightage_rules", ["%s::UUID", "%s::TEXT"], (institute_id, academic_year))
    return {"success": True, "data": res}


@router.post("/settings/weightage-rules")
async def upsert_weightage_rule(
    payload: Dict[str, Any],
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "edit")
    res = await ra_proc("fn_ra_upsert_weightage_rule", ["%s::UUID", "%s::JSONB", "%s::UUID"], (institute_id, json.dumps(payload), user.get("id")))
    return {"success": True, "data": res}


@router.delete("/settings/weightage-rules/{rule_id}")
async def delete_weightage_rule(
    rule_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "delete")
    res = await ra_proc("fn_ra_delete_weightage_rule", ["%s::UUID", "%s::UUID"], (institute_id, rule_id))
    return {"success": True, "data": res}


@router.get("/settings/grading-schemes")
async def list_grading_schemes(
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "view")
    res = await ra_proc("fn_ra_list_grading_schemes", ["%s::UUID"], (institute_id,))
    return {"success": True, "data": res}


@router.post("/settings/grading-schemes")
async def upsert_grading_scheme(
    payload: Dict[str, Any],
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "edit")
    try:
        res = await ra_proc("fn_ra_upsert_grading_scheme", ["%s::UUID", "%s::JSONB", "%s::UUID"], (institute_id, json.dumps(payload), user.get("id")))
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.delete("/settings/grading-schemes/{scheme_id}")
async def delete_grading_scheme(
    scheme_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "delete")
    res = await ra_proc("fn_ra_delete_grading_scheme", ["%s::UUID", "%s::UUID"], (institute_id, scheme_id))
    return {"success": True, "data": res}


@router.get("/settings/report-templates")
async def list_report_templates(
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "view")
    res = await ra_proc("fn_ra_list_report_templates", ["%s::UUID"], (institute_id,))
    return {"success": True, "data": res}


@router.post("/settings/report-templates")
async def upsert_report_template(
    payload: Dict[str, Any],
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "edit")
    res = await ra_proc("fn_ra_upsert_report_template", ["%s::UUID", "%s::JSONB", "%s::UUID"], (institute_id, json.dumps(payload), user.get("id")))
    return {"success": True, "data": res}


@router.delete("/settings/report-templates/{template_id}")
async def delete_report_template(
    template_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "delete")
    res = await ra_proc("fn_ra_delete_report_template", ["%s::UUID", "%s::UUID"], (institute_id, template_id))
    return {"success": True, "data": res}


@router.get("/settings/notification-rules")
async def list_notification_rules(
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "view")
    res = await ra_proc("fn_ra_list_notification_rules", ["%s::UUID"], (institute_id,))
    return {"success": True, "data": res}


@router.post("/settings/notification-rules")
async def upsert_notification_rule(
    payload: Dict[str, Any],
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "edit")
    try:
        res = await ra_proc("fn_ra_upsert_notification_rule", ["%s::UUID", "%s::JSONB", "%s::UUID"], (institute_id, json.dumps(payload), user.get("id")))
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.delete("/settings/notification-rules/{rule_id}")
async def delete_notification_rule(
    rule_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "delete")
    res = await ra_proc("fn_ra_delete_notification_rule", ["%s::UUID", "%s::UUID"], (institute_id, rule_id))
    return {"success": True, "data": res}


@router.get("/settings/role-scopes")
async def list_role_scopes(
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "view")
    res = await ra_proc("fn_ra_list_role_scopes", ["%s::UUID"], (institute_id,))
    return {"success": True, "data": res}


@router.post("/settings/role-scopes")
async def upsert_role_scope(
    payload: Dict[str, Any],
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "approve")
    res = await ra_proc("fn_ra_upsert_role_scope", ["%s::UUID", "%s::JSONB", "%s::UUID"], (institute_id, json.dumps(payload), user.get("id")))
    return {"success": True, "data": res}


@router.get("/settings/audit-logs")
async def list_ra_audit_logs(
    search: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    sort_by: str = Query("occurred_at"),
    sort_order: str = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(25, ge=1, le=100),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "view")
    res = await ra_proc("fn_ra_list_audit_logs", ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INTEGER", "%s::INTEGER", "%s::TEXT", "%s::TEXT"], (institute_id, search, category, status, page, page_size, sort_by, sort_order))
    return {"success": True, "data": res}


@router.get("/settings/audit-logs/export")
async def export_ra_audit_logs(
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "export")
    data = await ra_proc("fn_ra_list_audit_logs", ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INTEGER", "%s::INTEGER"], (institute_id, None, None, None, 1, 100))
    headers = ["Event ID", "Timestamp", "Actor", "Role", "Category", "Action", "Target", "Details", "Result"]
    rows = [
        [r.get("event_id"), r.get("occurred_at"), r.get("actor_name"), r.get("actor_role"), r.get("event_category"), r.get("action"), r.get("target_name"), r.get("details"), r.get("result")]
        for r in (data.get("items") or [])
    ]
    xlsx_bytes = generate_excel_workbook("Audit Logs", headers, rows)
    return StreamingResponse(
        iter([xlsx_bytes]),
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": 'attachment; filename="results_assessment_audit.xlsx"'},
    )


# ============================================================================
# DOCUMENT / EVIDENCE UPLOAD (REUSES EXISTING STORAGE / SUPABASE BUCKET)
# ============================================================================
@router.post("/files/upload")
async def upload_ra_document(
    file: UploadFile = File(...),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    import os
    import httpx
    raw = await file.read()
    ext = (file.filename or "doc.pdf").split(".")[-1]
    obj_name = f"results_assessment/{institute_id}/{uuid.uuid4()}.{ext}"
    bucket = minio_client.bucket_name
    public_base = os.environ.get("SUPABASE_PUBLIC_URL", os.environ.get("SUPABASE_URL", "http://localhost:8000")).rstrip("/")
    uploaded_url = None
    if minio_client.s3:
        try:
            minio_client.s3.put_object(
                Bucket=bucket,
                Key=obj_name,
                Body=raw,
                ContentType=file.content_type or "application/octet-stream",
            )
            uploaded_url = f"{public_base}/storage/v1/object/public/{bucket}/{obj_name}"
        except Exception as exc:
            logger.warning("S3 upload fallback trigger: %s", exc)
    if not uploaded_url:
        supabase_url = os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/")
        service_key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", os.environ.get("SERVICE_ROLE_KEY", ""))
        async with httpx.AsyncClient(timeout=10.0) as client:
            resp = await client.post(
                f"{supabase_url}/storage/v1/object/{bucket}/{obj_name}",
                headers={"Authorization": f"Bearer {service_key}", "apikey": service_key, "Content-Type": file.content_type or "application/octet-stream"},
                content=raw,
            )
            if resp.status_code not in (200, 201):
                raise HTTPException(status_code=500, detail=f"Storage upload failed: {resp.text}")
        uploaded_url = f"{public_base}/storage/v1/object/public/{bucket}/{obj_name}"
    return {"success": True, "data": {"url": uploaded_url, "filename": file.filename}}


# ============================================================================
# STUDENT & PARENT PORTAL (STRICT PUBLISHED-ONLY & WARD VERIFICATION)
# ============================================================================
@router.get("/portal/overview")
async def get_student_or_parent_portal(
    student_id: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    try:
        res = await ra_proc(
            "fn_ra_portal_student_overview",
            ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::UUID"],
            (institute_id, user.get("id"), user.get("role") or "student", student_id),
        )
        return {"success": True, "data": res or {}}
    except Exception as exc:
        _handle_pg_error(exc)
