"""
Reports & Templates Studio API Router (Results & Assessment -> Settings -> Reports & Templates).
Covers all 11 studio tabs: Template Library, WYSIWYG Builder, Theme Studio, Layout & Components,
Data Binding & Conditions, Template Assignment, Version History & Diff, Approval & Publishing,
Print & PDF Engine (Single + Background Bulk Queue), Template Analytics, and Global Settings.
"""
from __future__ import annotations

import asyncio
import json
import logging
import time
import uuid
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, BackgroundTasks, Body, Depends, HTTPException, Query
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field

from app.api.results_assessment import _handle_pg_error, _require_perm, _resolve_institute
from app.middleware.auth import get_current_user, require_institute_id, require_module_rbac
from app.services.results_assessment_service import ra_proc
from app.services.template_renderer_service import (
    DATA_BINDING_CATALOG,
    build_synthetic_preview_detail,
    build_zip_bundle,
    evaluate_conditions,
    render_document_schema_to_pdf,
    resolve_binding_value,
    run_ai_template_assistant,
    validate_template_schema,
)
from app.services.xp_engine import exec_sql

logger = logging.getLogger(__name__)
router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("results_assessment.screen.main.view", "results_assessment.screen.main.read", "academic_teacher_portal.screen.results_assessment.view", "dashboard.screen.main.view"),
        create_keys=("results_assessment.screen.main.create", "academic_teacher_portal.screen.results_assessment.create"),
        update_keys=("results_assessment.screen.main.update", "academic_teacher_portal.screen.results_assessment.update"),
        delete_keys=("results_assessment.screen.main.delete", "academic_teacher_portal.screen.results_assessment.delete"),
        block_non_staff_writes=True,
    ))])
class DuplicateTemplatePayload(BaseModel):
    new_name: Optional[str] = None
    copy_theme: bool = True
    copy_bindings: bool = True
    copy_rules: bool = True


class ApprovalActionPayload(BaseModel):
    action: str = Field(..., pattern="^(SUBMIT|START_REVIEW|REQUEST_CHANGES|APPROVE|REJECT|PUBLISH|UNPUBLISH|ARCHIVE|RESTORE|COMMENT)$")
    comments: str = ""


class ApplyThemePayload(BaseModel):
    template_ids: List[str]
    scope: str = "GLOBAL"


class BulkGeneratePayload(BaseModel):
    template_id: Optional[str] = None
    academic_year: str = "2026-27"
    class_name: Optional[str] = None
    section_name: Optional[str] = None
    exam_id: Optional[str] = None
    student_ids: Optional[List[str]] = None
    job_scope: str = "CLASS"


class AiAssistPayload(BaseModel):
    prompt: str = ""
    action: str = "generate_from_prompt"
    current_schema: Optional[Dict[str, Any]] = None


# ============================================================================
# 1. STUDIO LOOKUPS (REUSES public.lookup_values & MASTER TABLES)
# ============================================================================
@router.get("/lookups")
async def get_studio_lookups(
    institution_id: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "templates", "view")

    doc_cats = await exec_sql(
        """
        SELECT lv.value_code AS code, lv.value_name AS label, COALESCE(lv.description, 'Academic Documents') AS category
        FROM public.lookup_values lv
        JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
        WHERE lk.institute_id = %s::UUID AND lk.key_code = 'RA_DOCUMENT_CATEGORY'
          AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        ORDER BY lv.sort_order, lv.value_name
        """,
        (eff_institute,),
    )
    paper_sizes = await exec_sql(
        """
        SELECT lv.value_code AS code, lv.value_name AS label, COALESCE(lv.description, '') AS dimensions
        FROM public.lookup_values lv
        JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
        WHERE lk.institute_id = %s::UUID AND lk.key_code = 'RA_PAPER_SIZE'
          AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        ORDER BY lv.sort_order
        """,
        (eff_institute,),
    )
    workflow_statuses = await exec_sql(
        """
        SELECT lv.value_code AS code, lv.value_name AS label, COALESCE(lv.description, '') AS description
        FROM public.lookup_values lv
        JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
        WHERE lk.institute_id = %s::UUID AND lk.key_code = 'RA_TEMPLATE_WORKFLOW_STATUS'
          AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
        ORDER BY lv.sort_order
        """,
        (eff_institute,),
    )
    dept_res = await exec_sql("SELECT public.fn_get_standard_departments(%s::UUID) AS res", (eff_institute,))
    departments = []
    if dept_res and isinstance(dept_res[0].get("res"), dict):
        departments = dept_res[0]["res"].get("departments") or []

    exams = await exec_sql(
        """
        SELECT id::TEXT AS code, title AS label,
               COALESCE(target_classes ->> 0, 'All Classes') AS class_name,
               COALESCE(exam_category, exam_type, 'TERM_EXAM') AS exam_type
        FROM public.exams WHERE institute_id = %s::UUID ORDER BY created_at DESC LIMIT 80
        """,
        (eff_institute,),
    )
    return {
        "success": True,
        "data": {
            "document_categories": doc_cats,
            "paper_sizes": paper_sizes,
            "workflow_statuses": workflow_statuses,
            "departments": departments,
            "exams": exams,
            "data_binding_catalog": DATA_BINDING_CATALOG,
        },
    }


# ============================================================================
# 2. TEMPLATE LIBRARY & BUILDER PERSISTENCE (WITH OPTIMISTIC CONCURRENCY)
# ============================================================================
@router.get("/templates")
async def studio_list_templates(
    institution_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    tier: Optional[str] = Query(None),
    favorites_only: bool = Query(False),
    include_archived: bool = Query(False),
    sort_by: str = Query("updated_at"),
    sort_order: str = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(12, ge=1, le=100),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    await _require_perm(user, eff_institute, "templates", "view")
    res = await ra_proc(
        "fn_ra_studio_list_templates",
        ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::BOOLEAN", "%s::BOOLEAN", "%s::TEXT", "%s::TEXT", "%s::INTEGER", "%s::INTEGER"],
        (eff_institute, search, category, status, tier, favorites_only, include_archived, sort_by, sort_order, page, page_size),
    )
    return {"success": True, "data": res}


@router.get("/templates/{template_id}")
async def studio_get_template(
    template_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "view")
    try:
        res = await ra_proc("fn_ra_studio_get_template", ["%s::UUID", "%s::UUID"], (institute_id, template_id))
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.post("/templates")
async def studio_save_template(
    payload: Dict[str, Any],
    institution_id: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    eff_institute = _resolve_institute(user, institute_id, institution_id)
    action = "edit" if payload.get("id") else "create"
    await _require_perm(user, eff_institute, "templates", action)
    try:
        res = await ra_proc(
            "fn_ra_studio_save_template",
            ["%s::UUID", "%s::JSONB", "%s::UUID"],
            (eff_institute, json.dumps(payload), user.get("id")),
        )
        return {"success": True, "data": res}
    except Exception as exc:
        msg = str(exc)
        if "CONFLICT_LOCK_VERSION" in msg:
            raise HTTPException(status_code=409, detail=msg)
        _handle_pg_error(exc)


@router.post("/templates/{template_id}/duplicate")
async def studio_duplicate_template(
    template_id: str,
    payload: DuplicateTemplatePayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "create")
    try:
        res = await ra_proc(
            "fn_ra_studio_duplicate_template",
            ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::BOOLEAN", "%s::BOOLEAN", "%s::BOOLEAN", "%s::UUID"],
            (institute_id, template_id, payload.new_name, payload.copy_theme, payload.copy_bindings, payload.copy_rules, user.get("id")),
        )
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.post("/templates/{template_id}/favorite")
async def studio_toggle_favorite(
    template_id: str,
    is_favorite: bool = Body(..., embed=True),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "view")
    await exec_sql(
        "UPDATE public.ra_report_templates SET is_favorite = %s, updated_at = now() WHERE id = %s::UUID AND institute_id = %s::UUID",
        (is_favorite, template_id, institute_id),
        fetch=False,
    )
    return {"success": True, "data": {"id": template_id, "is_favorite": is_favorite}}


@router.post("/templates/{template_id}/archive")
async def studio_archive_template(
    template_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "edit")
    try:
        res = await ra_proc("fn_ra_studio_archive_or_delete_template", ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::UUID"], (institute_id, template_id, "ARCHIVE", user.get("id")))
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.post("/templates/{template_id}/restore")
async def studio_restore_template(
    template_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "edit")
    try:
        res = await ra_proc("fn_ra_studio_archive_or_delete_template", ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::UUID"], (institute_id, template_id, "RESTORE", user.get("id")))
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.delete("/templates/{template_id}")
async def studio_delete_template(
    template_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "delete")
    try:
        res = await ra_proc("fn_ra_studio_archive_or_delete_template", ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::UUID"], (institute_id, template_id, "DELETE", user.get("id")))
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.get("/templates/{template_id}/export")
async def studio_export_template(
    template_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    """Export sanitized, portable template package (strictly zero student/confidential records)."""
    await _require_perm(user, institute_id, "templates", "export")
    detail = await ra_proc("fn_ra_studio_get_template", ["%s::UUID", "%s::UUID"], (institute_id, template_id))
    tpl = detail.get("template") or {}
    pkg = {
        "package_format": "edushamiit-template-v1",
        "exported_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "template": {
            "template_name": tpl.get("template_name"),
            "report_type": tpl.get("report_type"),
            "document_category": tpl.get("document_category"),
            "format": tpl.get("format"),
            "layout": tpl.get("layout"),
            "paper_size": tpl.get("paper_size"),
            "page_width_mm": tpl.get("page_width_mm"),
            "page_height_mm": tpl.get("page_height_mm"),
            "header_style": tpl.get("header_style"),
            "footer_style": tpl.get("footer_style"),
            "recommended_for": tpl.get("recommended_for"),
            "institution_tier": tpl.get("institution_tier"),
            "description": tpl.get("description"),
            "branding_config": tpl.get("branding_config"),
            "content_options": tpl.get("content_options"),
            "rules_config": tpl.get("rules_config"),
            "document_schema": tpl.get("document_schema"),
            "version_no": tpl.get("version_no"),
        },
        "theme": detail.get("theme") or {},
    }
    return {"success": True, "data": pkg}


@router.post("/templates/import")
async def studio_import_template(
    payload: Dict[str, Any],
    commit: bool = Query(True),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    """Validate and optionally commit an exported EduSHAMIIT template package."""
    await _require_perm(user, institute_id, "templates", "create")
    if payload.get("package_format") != "edushamiit-template-v1" or not isinstance(payload.get("template"), dict):
        raise HTTPException(status_code=400, detail="Unsupported or unsafe template package format. Expected 'edushamiit-template-v1'.")

    tpl = dict(payload["template"])
    schema = tpl.get("document_schema")
    if not isinstance(schema, dict) or not isinstance(schema.get("pages"), list):
        raise HTTPException(status_code=400, detail="Invalid template package: missing document_schema.pages array.")

    report = validate_template_schema(tpl)
    if not commit:
        return {"success": True, "data": {"preview": True, "template": tpl, "validation": report}}

    tpl.pop("id", None)
    tpl["template_name"] = f"{tpl.get('template_name', 'Imported Template')} (Imported)"
    tpl["status"] = "Draft"
    tpl["approval_status"] = "DRAFT"
    tpl["is_default"] = False
    tpl["change_summary"] = "Imported via EduSHAMIIT Template Package"
    saved = await ra_proc("fn_ra_studio_save_template", ["%s::UUID", "%s::JSONB", "%s::UUID"], (institute_id, json.dumps(tpl), user.get("id")))
    return {"success": True, "data": {"template": saved, "validation": report}}


# ============================================================================
# 3. VALIDATION PREFLIGHT, APPROVAL WORKFLOW & VERSION HISTORY DIFF
# ============================================================================
@router.post("/templates/{template_id}/validate")
async def studio_validate_template(
    template_id: str,
    draft_payload: Optional[Dict[str, Any]] = Body(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "view")
    if draft_payload and isinstance(draft_payload.get("document_schema"), dict):
        tpl = draft_payload
    else:
        detail = await ra_proc("fn_ra_studio_get_template", ["%s::UUID", "%s::UUID"], (institute_id, template_id))
        tpl = detail.get("template") or {}
    report = validate_template_schema(tpl)
    return {"success": True, "data": report}


@router.post("/templates/{template_id}/approval")
async def studio_approval_action(
    template_id: str,
    payload: ApprovalActionPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    perm_action = "publish" if payload.action in ("PUBLISH", "UNPUBLISH") else ("approve" if payload.action in ("APPROVE", "REJECT", "REQUEST_CHANGES") else "edit")
    await _require_perm(user, institute_id, "templates", perm_action)

    detail = await ra_proc("fn_ra_studio_get_template", ["%s::UUID", "%s::UUID"], (institute_id, template_id))
    tpl = detail.get("template") or {}
    report = validate_template_schema(tpl)
    if payload.action == "PUBLISH" and not report.get("passed"):
        raise HTTPException(status_code=400, detail=f"Cannot publish template: preflight failed ({report.get('errors')})")

    try:
        res = await ra_proc(
            "fn_ra_studio_approval_action",
            ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::JSONB", "%s::UUID", "%s::TEXT"],
            (institute_id, template_id, payload.action, payload.comments, json.dumps(report), user.get("id"), user.get("role") or "admin"),
        )
        return {"success": True, "data": {"template": res, "validation": report}}
    except Exception as exc:
        _handle_pg_error(exc)


@router.get("/templates/{template_id}/versions/compare")
async def studio_compare_versions(
    template_id: str,
    v1: int = Query(..., ge=1),
    v2: int = Query(..., ge=1),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "view")
    rows = await exec_sql(
        """
        SELECT version_no, version_label, snapshot_json, change_summary, created_at
        FROM public.ra_report_template_versions
        WHERE institute_id = %s::UUID AND template_id = %s::UUID AND version_no IN (%s, %s)
        """,
        (institute_id, template_id, v1, v2),
    )
    by_ver = {int(r["version_no"]): r for r in rows}
    if v1 not in by_ver or v2 not in by_ver:
        raise HTTPException(status_code=404, detail="Requested versions not found.")

    s1 = by_ver[v1]["snapshot_json"] or {}
    s2 = by_ver[v2]["snapshot_json"] or {}

    def _comp_map(snap: Dict[str, Any]) -> Dict[str, Dict[str, Any]]:
        out: Dict[str, Dict[str, Any]] = {}
        pages = ((snap.get("document_schema") or {}).get("pages") or [])
        for p in pages:
            for c in (p.get("components") or []):
                out[str(c.get("id"))] = c
        return out

    m1, m2 = _comp_map(s1), _comp_map(s2)
    added = [m2[k].get("title") or k for k in m2 if k not in m1]
    removed = [m1[k].get("title") or k for k in m1 if k not in m2]
    style_changed, binding_changed, cond_changed = [], [], []
    for k in m1:
        if k in m2:
            if m1[k].get("style") != m2[k].get("style"):
                style_changed.append(m2[k].get("title") or k)
            if m1[k].get("data_binding") != m2[k].get("data_binding"):
                binding_changed.append(m2[k].get("title") or k)
            if m1[k].get("conditions") != m2[k].get("conditions"):
                cond_changed.append(m2[k].get("title") or k)

    page_settings_changed = (
        s1.get("paper_size") != s2.get("paper_size")
        or s1.get("layout") != s2.get("layout")
        or ((s1.get("document_schema") or {}).get("margins") != (s2.get("document_schema") or {}).get("margins"))
    )

    return {
        "success": True,
        "data": {
            "v1": v1,
            "v2": v2,
            "added_components": added,
            "removed_components": removed,
            "style_modified": style_changed,
            "binding_modified": binding_changed,
            "conditions_modified": cond_changed,
            "page_settings_changed": page_settings_changed,
            "theme_changed": s1.get("branding_config") != s2.get("branding_config"),
        },
    }


@router.post("/templates/{template_id}/versions/{version_no}/restore")
async def studio_restore_version(
    template_id: str,
    version_no: int,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "edit")
    try:
        res = await ra_proc("fn_ra_studio_restore_version", ["%s::UUID", "%s::UUID", "%s::INTEGER", "%s::UUID"], (institute_id, template_id, version_no, user.get("id")))
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


# ============================================================================
# 4. THEME STUDIO & REUSABLE BLOCKS
# ============================================================================
@router.get("/themes")
async def studio_list_themes(institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "view")
    res = await ra_proc("fn_ra_studio_list_themes", ["%s::UUID"], (institute_id,))
    return {"success": True, "data": res}


@router.post("/themes")
async def studio_upsert_theme(payload: Dict[str, Any], institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "edit")
    res = await ra_proc("fn_ra_studio_upsert_theme", ["%s::UUID", "%s::JSONB", "%s::UUID"], (institute_id, json.dumps(payload), user.get("id")))
    return {"success": True, "data": res}


@router.delete("/themes/{theme_id}")
async def studio_delete_theme(theme_id: str, institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "delete")
    try:
        res = await ra_proc("fn_ra_studio_delete_theme", ["%s::UUID", "%s::UUID"], (institute_id, theme_id))
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.post("/themes/{theme_id}/apply")
async def studio_apply_theme(theme_id: str, payload: ApplyThemePayload, institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "edit")
    try:
        res = await ra_proc(
            "fn_ra_studio_apply_theme",
            ["%s::UUID", "%s::UUID", "%s::UUID[]", "%s::TEXT", "%s::UUID"],
            (institute_id, theme_id, payload.template_ids, payload.scope, user.get("id")),
        )
        return {"success": True, "data": res}
    except Exception as exc:
        _handle_pg_error(exc)


@router.get("/blocks")
async def studio_list_blocks(institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "view")
    res = await ra_proc("fn_ra_studio_list_blocks", ["%s::UUID"], (institute_id,))
    return {"success": True, "data": res}


@router.post("/blocks")
async def studio_upsert_block(payload: Dict[str, Any], institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "edit")
    res = await ra_proc("fn_ra_studio_upsert_block", ["%s::UUID", "%s::JSONB", "%s::UUID"], (institute_id, json.dumps(payload), user.get("id")))
    return {"success": True, "data": res}


@router.delete("/blocks/{block_id}")
async def studio_delete_block(block_id: str, institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "delete")
    await exec_sql("DELETE FROM public.ra_template_reusable_blocks WHERE id = %s::UUID AND institute_id = %s::UUID AND is_system = FALSE", (block_id, institute_id), fetch=False)
    return {"success": True, "data": {"deleted": True, "id": block_id}}


# ============================================================================
# 5. DATA BINDING, CONDITIONS & LIVE PREVIEW
# ============================================================================
@router.get("/data-binding/catalog")
async def studio_binding_catalog(institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "view")
    return {"success": True, "data": {"fields": DATA_BINDING_CATALOG}}


@router.post("/data-binding/preview")
async def studio_preview_data_bindings(
    payload: Dict[str, Any] = Body(default={}),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    """Resolve sample values for all catalog fields or a specific component binding/condition."""
    await _require_perm(user, institute_id, "templates", "view")
    result_id = payload.get("result_id")
    if result_id:
        # Permission check before hydrating real student data in preview
        await _require_perm(user, institute_id, "results", "view")
        detail = await ra_proc("fn_ra_get_result_detail", ["%s::UUID", "%s::UUID"], (institute_id, result_id))
    else:
        sch_rows = await exec_sql("SELECT id, name, address, phone, board, logo_url FROM public.institutes WHERE id = %s::UUID LIMIT 1", (institute_id,))
        detail = build_synthetic_preview_detail(sch_rows[0] if sch_rows else None)

    resolved = {f["field"]: resolve_binding_value({"field": f["field"]}, detail) for f in DATA_BINDING_CATALOG}
    cond_result = None
    if isinstance(payload.get("conditions"), dict):
        vis, expl = evaluate_conditions(payload["conditions"], detail)
        cond_result = {"visible": vis, "explanation": expl}

    return {"success": True, "data": {"resolved_fields": resolved, "detail": detail, "condition_result": cond_result}}


@router.post("/render-preview.pdf")
async def studio_render_preview_pdf(
    payload: Dict[str, Any] = Body(...),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    """Compile the current unsaved or saved template document_schema into a live PDF preview."""
    await _require_perm(user, institute_id, "templates", "view")
    result_id = payload.get("result_id")
    if result_id:
        await _require_perm(user, institute_id, "results", "view")
        detail = await ra_proc("fn_ra_get_result_detail", ["%s::UUID", "%s::UUID"], (institute_id, result_id))
    else:
        sch_rows = await exec_sql("SELECT id, name, address, phone, board, logo_url FROM public.institutes WHERE id = %s::UUID LIMIT 1", (institute_id,))
        detail = build_synthetic_preview_detail(sch_rows[0] if sch_rows else None)

    tpl = payload.get("template") if isinstance(payload.get("template"), dict) else payload
    pdf_bytes = render_document_schema_to_pdf(tpl, detail)
    return StreamingResponse(
        iter([pdf_bytes]),
        media_type="application/pdf",
        headers={"Content-Disposition": 'inline; filename="template_preview.pdf"'},
    )


# ============================================================================
# 6. TEMPLATE ASSIGNMENT ENGINE
# ============================================================================
@router.get("/assignments")
async def studio_list_assignments(
    template_id: Optional[str] = Query(None),
    academic_year: Optional[str] = Query(None),
    sort_by: str = Query("priority_score"),
    sort_order: str = Query("desc"),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "view")
    res = await ra_proc("fn_ra_studio_list_assignments", ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT"], (institute_id, template_id, academic_year, sort_by, sort_order))
    return {"success": True, "data": res}


@router.post("/assignments/preview-conflicts")
async def studio_preview_conflicts(payload: Dict[str, Any], institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "view")
    res = await ra_proc("fn_ra_studio_preview_assignment_conflicts", ["%s::UUID", "%s::JSONB"], (institute_id, json.dumps(payload)))
    return {"success": True, "data": res}


@router.post("/assignments")
async def studio_upsert_assignment(payload: Dict[str, Any], institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "edit")
    res = await ra_proc("fn_ra_studio_upsert_assignment", ["%s::UUID", "%s::JSONB", "%s::UUID"], (institute_id, json.dumps(payload), user.get("id")))
    return {"success": True, "data": res}


@router.delete("/assignments/{assignment_id}")
async def studio_delete_assignment(assignment_id: str, institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "delete")
    await exec_sql("UPDATE public.ra_template_assignments SET is_active = FALSE, updated_at = now() WHERE id = %s::UUID AND institute_id = %s::UUID", (assignment_id, institute_id), fetch=False)
    return {"success": True, "data": {"unassigned": True, "id": assignment_id}}


# ============================================================================
# 7. AI TEMPLATE ASSISTANT
# ============================================================================
@router.post("/ai-assist")
async def studio_ai_assist(
    payload: AiAssistPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "edit")
    out = await run_ai_template_assistant(payload.prompt, payload.action, payload.current_schema, {"institute_id": institute_id})
    return {"success": True, "data": out}


# ============================================================================
# 8. BULK DOCUMENT GENERATION QUEUE & IMMUTABLE GENERATED DOCUMENTS
# ============================================================================
async def _execute_bulk_generation_job(job_id: str, institute_id: str, template_id: Optional[str], actor_id: Optional[str]):
    """Background worker generating immutable document snapshots & tracking progress."""
    try:
        await exec_sql(
            "UPDATE public.ra_document_jobs SET status = 'PROCESSING', started_at = now() WHERE id = %s::UUID",
            (job_id,),
            fetch=False,
        )
        items = await exec_sql(
            "SELECT id, result_id, student_id FROM public.ra_document_job_items WHERE job_id = %s::UUID AND status <> 'SUCCESS'",
            (job_id,),
        )
        completed = 0
        failed = 0
        tpl_override = None
        if template_id:
            t_det = await ra_proc("fn_ra_studio_get_template", ["%s::UUID", "%s::UUID"], (institute_id, template_id))
            tpl_override = t_det.get("template")

        for it in items:
            # Check cancellation mid-run
            j_chk = await exec_sql("SELECT status FROM public.ra_document_jobs WHERE id = %s::UUID", (job_id,))
            if j_chk and j_chk[0].get("status") == "CANCELLED":
                return

            t0 = time.monotonic()
            try:
                detail = await ra_proc("fn_ra_get_result_detail", ["%s::UUID", "%s::UUID"], (institute_id, it["result_id"]))
                tpl_to_use = tpl_override or detail.get("active_template") or {}
                pdf_bytes = render_document_schema_to_pdf(tpl_to_use, detail)
                ms = max(1, int((time.monotonic() - t0) * 1000))
                if not pdf_bytes.startswith(b"%PDF"):
                    raise ValueError("Invalid PDF output generated")

                doc_rec = await ra_proc(
                    "fn_ra_studio_record_generated_document",
                    ["%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::INTEGER", "%s::TEXT", "%s::TEXT", "%s::UUID"],
                    (institute_id, it["result_id"], tpl_to_use.get("id"), None, None, ms, "GENERATED", "", actor_id),
                )
                await exec_sql(
                    "UPDATE public.ra_document_job_items SET status = 'SUCCESS', document_id = %s::UUID, duration_ms = %s, attempt_count = attempt_count + 1, error_message = '', updated_at = now() WHERE id = %s::UUID",
                    (doc_rec.get("id"), ms, it["id"]),
                    fetch=False,
                )
                completed += 1
            except Exception as exc:
                ms = max(1, int((time.monotonic() - t0) * 1000))
                await exec_sql(
                    "UPDATE public.ra_document_job_items SET status = 'FAILED', error_message = %s, duration_ms = %s, attempt_count = attempt_count + 1, updated_at = now() WHERE id = %s::UUID",
                    (str(exc)[:400], ms, it["id"]),
                    fetch=False,
                )
                failed += 1

        final_status = "COMPLETED" if failed == 0 else ("PARTIAL_FAILED" if completed > 0 else "FAILED")
        await exec_sql(
            """
            UPDATE public.ra_document_jobs
            SET status = %s,
                completed_items = (SELECT COUNT(*) FROM public.ra_document_job_items WHERE job_id = %s::UUID AND status = 'SUCCESS'),
                failed_items = (SELECT COUNT(*) FROM public.ra_document_job_items WHERE job_id = %s::UUID AND status = 'FAILED'),
                completed_at = now()
            WHERE id = %s::UUID
            """,
            (final_status, job_id, job_id, job_id),
            fetch=False,
        )
    except Exception as exc:
        logger.error("Bulk document job %s failed: %s", job_id, exc)
        await exec_sql("UPDATE public.ra_document_jobs SET status = 'FAILED', completed_at = now() WHERE id = %s::UUID", (job_id,), fetch=False)


@router.post("/documents/bulk-generate")
async def studio_bulk_generate(
    payload: BulkGeneratePayload,
    background_tasks: BackgroundTasks,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "results", "export")
    clauses = ["r.institute_id = %s::UUID", "r.academic_year = %s"]
    params: List[Any] = [institute_id, payload.academic_year]
    if payload.class_name and payload.class_name not in ("All Classes", "ALL"):
        clauses.append("LOWER(r.class_name) = LOWER(%s)")
        params.append(payload.class_name)
    if payload.section_name and payload.section_name not in ("All", "ALL"):
        clauses.append("(LOWER(r.section_name) = LOWER(%s) OR LOWER(r.section_name) LIKE '%%' || LOWER(%s))")
        params.extend([payload.section_name, payload.section_name])
    if payload.student_ids:
        clauses.append("r.student_id = ANY(%s::UUID[])")
        params.append(payload.student_ids)

    targets = await exec_sql(f"SELECT r.id AS result_id, r.student_id FROM public.ra_student_results r WHERE {' AND '.join(clauses)}", tuple(params))
    if not targets:
        raise HTTPException(status_code=400, detail="No calculated student results found for the selected scope. Calculate results first.")

    job_rows = await exec_sql(
        """
        INSERT INTO public.ra_document_jobs (institute_id, template_id, academic_year, class_name, section_name, exam_id, job_scope, total_items, created_by)
        VALUES (%s::UUID, %s::UUID, %s, %s, %s, %s::UUID, %s, %s, %s::UUID)
        RETURNING id::TEXT AS id
        """,
        (institute_id, payload.template_id, payload.academic_year, payload.class_name, payload.section_name, payload.exam_id, payload.job_scope, len(targets), user.get("id")),
    )
    job_id = job_rows[0]["id"]
    for t in targets:
        await exec_sql(
            "INSERT INTO public.ra_document_job_items (job_id, institute_id, result_id, student_id) VALUES (%s::UUID, %s::UUID, %s::UUID, %s::UUID)",
            (job_id, institute_id, t["result_id"], t["student_id"]),
            fetch=False,
        )

    background_tasks.add_task(_execute_bulk_generation_job, job_id, institute_id, payload.template_id, user.get("id"))
    return {"success": True, "data": {"job_id": job_id, "total_items": len(targets), "status": "QUEUED"}}


@router.get("/documents/jobs")
async def studio_list_jobs(institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "view")
    jobs = await exec_sql(
        """
        SELECT j.*, COALESCE(t.template_name, 'Assigned / Default Template') AS template_name
        FROM public.ra_document_jobs j
        LEFT JOIN public.ra_report_templates t ON t.id = j.template_id
        WHERE j.institute_id = %s::UUID
        ORDER BY j.created_at DESC LIMIT 25
        """,
        (institute_id,),
    )
    return {"success": True, "data": {"items": jobs}}


@router.post("/documents/jobs/{job_id}/retry")
async def studio_retry_job(job_id: str, background_tasks: BackgroundTasks, institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "results", "export")
    j_rows = await exec_sql("SELECT id, template_id FROM public.ra_document_jobs WHERE id = %s::UUID AND institute_id = %s::UUID", (job_id, institute_id))
    if not j_rows:
        raise HTTPException(status_code=404, detail="Job not found.")
    await exec_sql("UPDATE public.ra_document_job_items SET status = 'PENDING', error_message = '' WHERE job_id = %s::UUID AND status = 'FAILED'", (job_id,), fetch=False)
    background_tasks.add_task(_execute_bulk_generation_job, job_id, institute_id, str(j_rows[0]["template_id"]) if j_rows[0].get("template_id") else None, user.get("id"))
    return {"success": True, "data": {"job_id": job_id, "requeued": True}}


@router.post("/documents/jobs/{job_id}/cancel")
async def studio_cancel_job(job_id: str, institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "results", "export")
    await exec_sql("UPDATE public.ra_document_jobs SET status = 'CANCELLED', completed_at = now() WHERE id = %s::UUID AND institute_id = %s::UUID AND status IN ('QUEUED','PROCESSING')", (job_id, institute_id), fetch=False)
    return {"success": True, "data": {"job_id": job_id, "cancelled": True}}


@router.get("/documents/jobs/{job_id}/download-zip")
async def studio_download_job_zip(job_id: str, institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "results", "export")
    docs = await exec_sql(
        """
        SELECT gd.document_number, p.full_name AS student_name, gd.rendered_snapshot
        FROM public.ra_document_job_items ji
        JOIN public.ra_generated_documents gd ON gd.id = ji.document_id
        JOIN public.profiles p ON p.id = ji.student_id
        WHERE ji.job_id = %s::UUID AND ji.institute_id = %s::UUID AND ji.status = 'SUCCESS'
        """,
        (job_id, institute_id),
    )
    if not docs:
        raise HTTPException(status_code=400, detail="No completed documents available in this batch.")
    files = []
    for d in docs:
        snap = d.get("rendered_snapshot") or {}
        tpl = snap.get("template") or {}
        det = snap.get("detail") or {}
        pdf_bytes = render_document_schema_to_pdf(tpl, det)
        safe_name = f"{d.get('document_number')}_{str(d.get('student_name') or 'student').replace(' ', '_')}.pdf"
        files.append((safe_name, pdf_bytes))
    zbytes = build_zip_bundle(files)
    return StreamingResponse(
        iter([zbytes]),
        media_type="application/zip",
        headers={"Content-Disposition": f'attachment; filename="report_cards_{job_id[:8]}.zip"'},
    )


@router.get("/documents/{doc_id}/pdf")
async def studio_download_immutable_document(doc_id: str, institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    """Download immutable generated document enforcing strict Student / Parent ownership & RBAC."""
    rows = await exec_sql("SELECT * FROM public.ra_generated_documents WHERE id = %s::UUID AND institute_id = %s::UUID", (doc_id, institute_id))
    if not rows:
        raise HTTPException(status_code=404, detail="Generated document not found.")
    doc = rows[0]
    role = str(user.get("role") or "").lower()
    uid = str(user.get("id") or "")
    if role == "student" and str(doc["student_id"]) != uid:
        raise HTTPException(status_code=403, detail="Unauthorized: You may only access your own report cards.")
    if role == "parent":
        ward_rows = await exec_sql("SELECT 1 FROM public.profiles WHERE id = %s::UUID AND ward_student_id = %s::UUID", (uid, doc["student_id"]))
        if not ward_rows:
            raise HTTPException(status_code=403, detail="Unauthorized: Document does not belong to your linked ward.")
    elif role not in ("student", "parent"):
        await _require_perm(user, institute_id, "results", "view")

    snap = doc.get("rendered_snapshot") or {}
    pdf_bytes = render_document_schema_to_pdf(snap.get("template") or {}, snap.get("detail") or {})
    return StreamingResponse(
        iter([pdf_bytes]),
        media_type="application/pdf",
        headers={"Content-Disposition": f'attachment; filename="{doc.get("document_number", "document")}.pdf"'},
    )


# ============================================================================
# 9. TEMPLATE ANALYTICS & GLOBAL STUDIO SETTINGS
# ============================================================================
@router.get("/analytics")
async def studio_analytics(
    academic_year: str = Query("2026-27"),
    date_from: Optional[str] = Query(None),
    date_to: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "view")
    res = await ra_proc(
        "fn_ra_studio_get_analytics",
        ["%s::UUID", "%s::TEXT", "%s::DATE", "%s::DATE"],
        (institute_id, academic_year, date_from, date_to),
    )
    return {"success": True, "data": res}


@router.get("/settings")
async def studio_get_settings(academic_year: str = Query("2026-27"), institute_id: str = Depends(require_institute_id), user: dict = Depends(get_current_user)):
    await _require_perm(user, institute_id, "templates", "view")
    rows = await exec_sql(
        "SELECT template_settings, print_pdf_settings FROM public.ra_module_settings WHERE institute_id = %s::UUID ORDER BY (academic_year = %s) DESC, updated_at DESC LIMIT 1",
        (institute_id, academic_year),
    )
    return {
        "success": True,
        "data": rows[0] if rows else {"template_settings": {}, "print_pdf_settings": {}},
    }


@router.put("/settings")
async def studio_save_settings(
    payload: Dict[str, Any],
    academic_year: str = Query("2026-27"),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_perm(user, institute_id, "templates", "edit")
    t_set = payload.get("template_settings")
    p_set = payload.get("print_pdf_settings")
    await exec_sql(
        """
        INSERT INTO public.ra_module_settings (institute_id, academic_year, template_settings, print_pdf_settings, updated_by)
        VALUES (%s::UUID, %s, COALESCE(%s::JSONB, '{}'::jsonb), COALESCE(%s::JSONB, '{}'::jsonb), %s::UUID)
        ON CONFLICT (institute_id, academic_year) DO UPDATE
        SET template_settings = COALESCE(%s::JSONB, ra_module_settings.template_settings),
            print_pdf_settings = COALESCE(%s::JSONB, ra_module_settings.print_pdf_settings),
            updated_by = %s::UUID,
            updated_at = now()
        """,
        (
            institute_id, academic_year,
            json.dumps(t_set) if t_set is not None else None,
            json.dumps(p_set) if p_set is not None else None,
            user.get("id"),
            json.dumps(t_set) if t_set is not None else None,
            json.dumps(p_set) if p_set is not None else None,
            user.get("id"),
        ),
        fetch=False,
    )
    return {"success": True, "data": {"saved": True}}
