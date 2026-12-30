"""
Results & Assessment Core API Router — Filters, Evaluation, Marks, Gradebook, Results & PDF/Excel Exports.
All database operations execute strictly via PostgreSQL Stored Procedures (Migrations 605-608).
"""
from __future__ import annotations

import json
import logging
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, File, HTTPException, Query, UploadFile
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field

from app.middleware.auth import get_current_user, require_institute_id, is_cross_institution_caller, require_module_rbac
from app.services.results_assessment_service import (
    check_ra_permission,
    generate_excel_workbook,
    generate_report_card_pdf,
    parse_marks_import_file,
    ra_proc,
)

logger = logging.getLogger(__name__)
router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("results_assessment.screen.main.view", "results_assessment.screen.main.read", "academic_teacher_portal.screen.results_assessment.view", "academic_teacher_portal.screen.gradebook.view", "academic_student_portal.screen.results.view"),
        create_keys=("results_assessment.screen.main.create", "academic_teacher_portal.screen.results_assessment.create", "academic_teacher_portal.screen.gradebook.create"),
        update_keys=("results_assessment.screen.main.update", "academic_teacher_portal.screen.results_assessment.update", "academic_teacher_portal.screen.gradebook.update"),
        delete_keys=("results_assessment.screen.main.delete", "academic_teacher_portal.screen.results_assessment.delete", "academic_teacher_portal.screen.gradebook.delete"),
        block_non_staff_writes=True,
    ))])
def _resolve_institute(user: dict, header_institute_id: str, requested_institute_id: Optional[str]) -> str:
    is_cross = is_cross_institution_caller(user)
    if requested_institute_id and requested_institute_id.lower() not in ("all", "all institutions", ""):
        if is_cross or requested_institute_id == header_institute_id:
            return requested_institute_id
        raise HTTPException(status_code=403, detail="Cross-institution access denied.")
    return header_institute_id


async def _require_perm(user: dict, institute_id: str, module: str, action: str):
    from app.services.rbac_service import has_permission

    if user.get("is_system_root") or has_permission(
        user,
        f"results_assessment.screen.main.{action}",
        f"results_assessment.feature.{module}",
        f"results_assessment.feature.{action}",
        "results_assessment.screen.main.view" if action == "view" else "",
    ):
        return
    if not await check_ra_permission(institute_id, user.get("role") or "", module, action):
        raise HTTPException(
            status_code=403,
            detail=f"Permission denied: missing '{module}.{action}' for role '{user.get('role')}'.",
        )


def _handle_pg_error(exc: Exception):
    msg = str(exc).split("\n")[0].strip()
    if "Maker-checker" in msg or "Unauthorized" in msg:
        raise HTTPException(status_code=403, detail=msg)
    raise HTTPException(status_code=400, detail=msg)


class AssessmentPayload(BaseModel):
    id: Optional[str] = None
    assessment_source: str = "DIRECT"
    assessment_code: Optional[str] = ""
    title: str = Field(..., min_length=2, max_length=255)
    assessment_type_code: str = "TERM_EXAM"
    academic_year: str = "2026-27"
    term_code: str = "ALL"
    class_name: str = "Class 10"
    section_name: str = "All"
    subject_name: str = "General"
    max_marks: float = Field(100.0, gt=0)
    passing_marks: float = Field(40.0, ge=0)
    weightage_pct: float = Field(20.0, ge=0, le=100)
    assessment_date: Optional[str] = None
    evaluation_deadline: Optional[str] = None
    instructions: Optional[str] = ""
    evaluation_method: str = "NUMERICAL"
    assigned_evaluator_id: Optional[str] = None
    assigned_evaluator_name: Optional[str] = None
    evaluation_status: Optional[str] = None
    is_locked: Optional[bool] = None


class EvaluatorAssignPayload(BaseModel):
    evaluator_id: str
    deadline: Optional[str] = None
    notes: Optional[str] = ""


class MarkEntryRow(BaseModel):
    student_id: str
    attendance_status: str = "PRESENT"
    obtained_marks: Optional[float] = None
    grace_marks: float = 0.0
    remarks: Optional[str] = ""
    evidence_url: Optional[str] = None
    evaluation_status: Optional[str] = None


class SaveMarksPayload(BaseModel):
    entries: List[MarkEntryRow]
    submit_mode: bool = False
    change_source: str = "EVALUATION"
    reason: str = "Marks updated"


class RecalculateResultsPayload(BaseModel):
    academic_year: str = "2026-27"
    term_code: str = "ALL"
    class_name: Optional[str] = None
    section_name: Optional[str] = None
    create_revision: bool = False
    revision_reason: str = "Result calculation triggered"
    included_assessment_ids: Optional[List[str]] = None
    result_config: Optional[Dict[str, Any]] = None


@router.get("/filters/options")
async def get_ra_filter_options(
    institution_id: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "results", "view")
    # Ensure institution assessments stay synced with Exams & Work Assignments
    await ra_proc("fn_ra_bootstrap_institute", ["%s::UUID"], (eff_institute,))
    data = await ra_proc(
        "fn_ra_get_filter_options",
        ["%s::UUID", "%s::TEXT", "%s::UUID"],
        (eff_institute, user.get("role") or "", user.get("id")),
    )
    return {"success": True, "data": data or {}}


# ============================================================================
# TAB 1: EVALUATION & ASSESSMENTS
# ============================================================================
@router.get("/assessments")
async def list_ra_assessments(
    institution_id: Optional[str] = Query(None),
    academic_year: Optional[str] = Query(None),
    term_code: Optional[str] = Query(None),
    assessment_source: Optional[str] = Query("ALL"),
    assessment_type_code: Optional[str] = Query(None),
    class_name: Optional[str] = Query(None),
    section_name: Optional[str] = Query(None),
    subject_name: Optional[str] = Query(None),
    evaluation_status: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    exam_id: Optional[str] = Query(None),
    sort_by: str = Query("assessment_date"),
    sort_order: str = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "evaluation", "view")
    data = await ra_proc(
        "fn_ra_list_assessments",
        [
            "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT",
            "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT",
            "%s::TEXT", "%s::TEXT", "%s::INTEGER", "%s::INTEGER", "%s::UUID", "%s::TEXT", "%s::UUID",
        ],
        (
            eff_institute, academic_year, term_code, assessment_source, assessment_type_code,
            class_name, section_name, subject_name, evaluation_status, search,
            sort_by, sort_order, page, page_size, user.get("id"), user.get("role") or "", exam_id,
        ),
    )
    return {"success": True, "data": data or {}}


@router.post("/assessments")
async def upsert_ra_assessment(
    payload: AssessmentPayload,
    institution_id: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "evaluation", "edit" if payload.id else "create")
    try:
        res = await ra_proc(
            "fn_ra_upsert_assessment",
            ["%s::UUID", "%s::JSONB", "%s::UUID"],
            (eff_institute, json.dumps(payload.model_dump()), user.get("id")),
        )
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.delete("/assessments/{assessment_id}")
async def delete_ra_assessment(
    assessment_id: str,
    archive_only: bool = Query(True),
    institution_id: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "evaluation", "delete")
    try:
        res = await ra_proc(
            "fn_ra_delete_assessment",
            ["%s::UUID", "%s::UUID", "%s::UUID", "%s::BOOLEAN"],
            (eff_institute, assessment_id, user.get("id"), archive_only),
        )
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.post("/assessments/{assessment_id}/duplicate")
async def duplicate_ra_assessment(
    assessment_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "evaluation", "create")
    try:
        res = await ra_proc(
            "fn_ra_duplicate_assessment",
            ["%s::UUID", "%s::UUID", "%s::UUID"],
            (institute_id, assessment_id, user.get("id")),
        )
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.post("/assessments/{assessment_id}/assign-evaluator")
async def assign_ra_evaluator(
    assessment_id: str,
    payload: EvaluatorAssignPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "evaluation", "edit")
    try:
        res = await ra_proc(
            "fn_ra_assign_evaluator",
            ["%s::UUID", "%s::UUID", "%s::UUID", "%s::TIMESTAMPTZ", "%s::TEXT", "%s::UUID"],
            (institute_id, assessment_id, payload.evaluator_id, payload.deadline, payload.notes or "", user.get("id")),
        )
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.post("/assessments/sync-erp")
async def sync_exams_and_work_assignments(
    institution_id: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "evaluation", "view")
    res = await ra_proc("fn_ra_bootstrap_institute", ["%s::UUID"], (eff_institute,))
    return {"success": True, "data": res}


# ============================================================================
# STUDENT MARKS & BULK IMPORT / EXPORT
# ============================================================================
@router.get("/marks/{assessment_id}")
async def list_assessment_student_marks(
    assessment_id: str,
    search: Optional[str] = Query(None),
    status_filter: Optional[str] = Query(None),
    sort_by: str = Query("roll_number"),
    sort_order: str = Query("asc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "evaluation", "view")
    try:
        data = await ra_proc(
            "fn_ra_list_student_marks",
            ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INTEGER", "%s::INTEGER"],
            (institute_id, assessment_id, search, status_filter, sort_by, sort_order, page, page_size),
        )
        return {"success": True, "data": data}
    except Exception as exc:
        _handle_pg_error(exc)


@router.put("/marks/{assessment_id}")
async def save_assessment_student_marks(
    assessment_id: str,
    payload: SaveMarksPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "evaluation", "edit")
    try:
        res = await ra_proc(
            "fn_ra_save_student_marks",
            ["%s::UUID", "%s::UUID", "%s::JSONB", "%s::BOOLEAN", "%s::TEXT", "%s::TEXT", "%s::UUID"],
            (
                institute_id,
                assessment_id,
                json.dumps([e.model_dump() for e in payload.entries]),
                payload.submit_mode,
                payload.change_source,
                payload.reason,
                user.get("id"),
            ),
        )
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.post("/marks/{assessment_id}/import")
async def import_assessment_marks(
    assessment_id: str,
    file: UploadFile = File(...),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "evaluation", "edit")
    roster = await ra_proc(
        "fn_ra_list_student_marks",
        ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INTEGER", "%s::INTEGER"],
        (institute_id, assessment_id, None, None, "roll_number", "asc", 1, 100),
    )
    ass = roster.get("assessment") or {}
    max_marks = float(ass.get("max_marks") or 100.0)
    roster_map: Dict[str, str] = {}
    for item in roster.get("items") or []:
        sid = str(item.get("student_id") or "")
        adm = str(item.get("admission_number") or "").strip().lower()
        roll = str(item.get("roll_number") or "").strip().lower()
        if adm:
            roster_map[adm] = sid
        if roll:
            roster_map[f"roll:{roll}"] = sid

    raw = await file.read()
    valid, errors = parse_marks_import_file(file.filename or "marks.csv", raw, roster_map, max_marks)
    saved_res = {"saved_count": 0}
    if valid:
        saved_res = await ra_proc(
            "fn_ra_save_student_marks",
            ["%s::UUID", "%s::UUID", "%s::JSONB", "%s::BOOLEAN", "%s::TEXT", "%s::TEXT", "%s::UUID"],
            (institute_id, assessment_id, json.dumps(valid), False, "BULK_IMPORT", f"Bulk import from {file.filename}", user.get("id")),
        )
    return {
        "success": True,
        "data": {
            "imported_count": saved_res.get("saved_count", 0),
            "error_count": len(errors),
            "errors": errors,
        },
    }


@router.get("/marks/{assessment_id}/export")
async def export_assessment_marks_xlsx(
    assessment_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "evaluation", "export")
    roster = await ra_proc(
        "fn_ra_list_student_marks",
        ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INTEGER", "%s::INTEGER"],
        (institute_id, assessment_id, None, None, "roll_number", "asc", 1, 100),
    )
    headers = ["Admission No", "Student Name", "Roll No", "Attendance Status", "Obtained Marks", "Grace Marks", "Final Marks", "Max Marks", "Percentage", "Grade", "Remarks"]
    rows = [
        [
            r.get("admission_number"),
            r.get("student_name"),
            r.get("roll_number"),
            r.get("attendance_status"),
            r.get("obtained_marks"),
            r.get("grace_marks"),
            r.get("final_marks"),
            r.get("max_marks"),
            r.get("percentage"),
            r.get("grade"),
            r.get("remarks"),
        ]
        for r in (roster.get("items") or [])
    ]
    xlsx_bytes = generate_excel_workbook("Marks Sheet", headers, rows)
    return StreamingResponse(
        iter([xlsx_bytes]),
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": f'attachment; filename="marks_{assessment_id[:8]}.xlsx"'},
    )


# ============================================================================
# TAB 4: GRADEBOOK & TAB 2: RESULTS & REPORTS
# ============================================================================
@router.get("/gradebook")
async def get_gradebook_grid(
    institution_id: Optional[str] = Query(None),
    academic_year: str = Query("2026-27"),
    term_code: str = Query("ALL"),
    class_name: Optional[str] = Query("Class 10"),
    section_name: Optional[str] = Query("All"),
    subject_name: Optional[str] = Query(None),
    assessment_type_code: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    sort_by: str = Query("roll_number"),
    sort_order: str = Query("asc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "evaluation", "view")
    data = await ra_proc(
        "fn_ra_get_gradebook_grid",
        ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INTEGER", "%s::INTEGER", "%s::TEXT", "%s::TEXT"],
        (eff_institute, academic_year, term_code, class_name, section_name, subject_name, assessment_type_code, search, page, page_size, sort_by, sort_order),
    )
    return {"success": True, "data": data}


@router.get("/results")
async def list_student_results(
    institution_id: Optional[str] = Query(None),
    academic_year: str = Query("2026-27"),
    term_code: Optional[str] = Query("ALL"),
    class_name: Optional[str] = Query(None),
    section_name: Optional[str] = Query(None),
    subject_name: Optional[str] = Query(None),
    result_status: Optional[str] = Query(None),
    publication_filter: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    exam_id: Optional[str] = Query(None),
    sort_by: str = Query("percentage"),
    sort_order: str = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "results", "view")
    data = await ra_proc(
        "fn_ra_list_results",
        ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INTEGER", "%s::INTEGER", "%s::UUID"],
        (eff_institute, academic_year, term_code, class_name, section_name, subject_name, result_status, publication_filter, search, sort_by, sort_order, page, page_size, exam_id),
    )
    return {"success": True, "data": data}


@router.get("/results/eligible-assessments")
async def list_eligible_assessments_for_results(
    institution_id: Optional[str] = Query(None),
    academic_year: str = Query("2026-27"),
    term_code: Optional[str] = Query("ALL"),
    class_name: Optional[str] = Query(None),
    section_name: Optional[str] = Query(None),
    date_from: Optional[str] = Query(None),
    date_to: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "results", "view")
    data = await ra_proc(
        "fn_ra_list_eligible_assessments_for_results",
        ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::DATE", "%s::DATE"],
        (eff_institute, academic_year, term_code, class_name, section_name, date_from or None, date_to or None),
    )
    return {"success": True, "data": data}


@router.post("/results/calculate")
async def calculate_student_results(
    payload: RecalculateResultsPayload,
    institution_id: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "results", "create")
    res = await ra_proc(
        "fn_ra_recalculate_results",
        ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::BOOLEAN", "%s::TEXT", "%s::UUID", "%s::UUID[]", "%s::JSONB"],
        (
            eff_institute,
            payload.academic_year,
            payload.term_code,
            payload.class_name,
            payload.section_name,
            payload.create_revision,
            payload.revision_reason,
            user.get("id"),
            payload.included_assessment_ids if payload.included_assessment_ids is not None else None,
            json.dumps(payload.result_config or {}),
        ),
    )
    return {"success": True, "data": res}


@router.get("/results/{result_id}")
async def get_student_result_detail(
    result_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "view")
    try:
        data = await ra_proc("fn_ra_get_result_detail", ["%s::UUID", "%s::UUID"], (institute_id, result_id))
        return {"success": True, "data": data}
    except Exception as exc:
        _handle_pg_error(exc)


@router.get("/results/{result_id}/report-card.pdf")
async def download_report_card_pdf(
    result_id: str,
    template_id: Optional[str] = Query(None),
    use_schema: bool = Query(False),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    """Download student report card PDF; enforces student/parent ownership and historical snapshot immutability."""
    role = str(user.get("role") or "").lower()
    if role in ("student", "parent"):
        # Verify student owns result or parent is linked to student
        await _require_perm(user, institute_id, "results", "view")
    else:
        await _require_perm(user, institute_id, "results", "view")
    try:
        detail = await ra_proc("fn_ra_get_result_detail", ["%s::UUID", "%s::UUID"], (institute_id, result_id))
        res_obj = detail.get("result") or {}
        if role == "student" and str(res_obj.get("student_id")) != str(user.get("id")):
            raise HTTPException(status_code=403, detail="Unauthorized: You may only download your own report card.")
        if role == "parent":
            from app.services.xp_engine import exec_sql
            ward_chk = await exec_sql(
                "SELECT 1 FROM public.profiles WHERE id = %s::UUID AND ward_student_id = %s::UUID",
                (user.get("id"), res_obj.get("student_id")),
            )
            if not ward_chk:
                raise HTTPException(status_code=403, detail="Unauthorized: Student is not linked to this parent account.")

        tpl_override = None
        if template_id:
            tpls = await ra_proc("fn_ra_list_report_templates", ["%s::UUID"], (institute_id,))
            tpl_override = next((t for t in (tpls.get("items") or []) if str(t.get("id")) == str(template_id)), None)
        elif isinstance(detail.get("immutable_document"), dict) and detail["immutable_document"].get("rendered_snapshot"):
            snap = detail["immutable_document"]["rendered_snapshot"]
            tpl_override = snap.get("template")
            if isinstance(snap.get("detail"), dict) and snap["detail"].get("result"):
                detail = snap["detail"]

        eff_tpl = tpl_override or detail.get("active_template") or {}
        schema = eff_tpl.get("document_schema") if isinstance(eff_tpl.get("document_schema"), dict) else {}
        if (use_schema or (isinstance(eff_tpl.get("custom_settings"), dict) and eff_tpl["custom_settings"].get("studio_designed"))) and schema.get("pages"):
            from app.services.template_renderer_service import render_document_schema_to_pdf
            pdf_bytes = render_document_schema_to_pdf(eff_tpl, detail)
        else:
            pdf_bytes = generate_report_card_pdf(detail, template_override=tpl_override)
        return StreamingResponse(
            iter([pdf_bytes]),
            media_type="application/pdf",
            headers={"Content-Disposition": f'attachment; filename="report_card_{result_id[:8]}.pdf"'},
        )
    except Exception as exc:
        _handle_pg_error(exc)


@router.get("/results-export/xlsx")
async def export_results_xlsx(
    academic_year: str = Query("2026-27"),
    term_code: str = Query("ALL"),
    class_name: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "export")
    data = await ra_proc(
        "fn_ra_list_results",
        ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INTEGER", "%s::INTEGER"],
        (institute_id, academic_year, term_code, class_name, None, None, None, None, None, "percentage", "desc", 1, 100),
    )
    headers = ["Admission No", "Student Name", "Class", "Section", "Total Marks", "Obtained Marks", "Percentage", "Grade", "CGPA", "Result Status", "Rank", "Published"]
    rows = [
        [
            r.get("admission_number"),
            r.get("student_name"),
            r.get("class_name"),
            r.get("section_name"),
            r.get("total_max_marks"),
            r.get("total_obtained_marks"),
            r.get("percentage"),
            r.get("grade"),
            r.get("cgpa"),
            r.get("result_status"),
            r.get("class_rank"),
            "Published" if r.get("is_published") else "Pending",
        ]
        for r in (data.get("items") or [])
    ]
    xlsx_bytes = generate_excel_workbook("Exam Results", headers, rows)
    return StreamingResponse(
        iter([xlsx_bytes]),
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": f'attachment; filename="results_{academic_year}_{term_code}.xlsx"'},
    )
