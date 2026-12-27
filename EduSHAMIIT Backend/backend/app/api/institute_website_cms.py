"""
Institute Admin Website CMS & Admissions Management API
=======================================================
100% PostgreSQL Stored-Procedure / Function driven (zero direct SQL queries).
Authenticated, strictly tenant-isolated endpoints for managing the complete
institute public website, visual page builder, navigation, media library
(with usage guard & consent records), content items, academics, facilities,
campus life, galleries, forms, redirects, SEO, analytics, and admission review.
"""

from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, Optional

import httpx
from fastapi import APIRouter, Depends, File, HTTPException, Query, UploadFile

from app.api.contact import _detect_verified_mime, _sanitize_html
from app.api.institute_public_website import ALLOWED_CONTENT_TYPES, _safe_uuid
from app.config import settings
from app.middleware.auth import get_current_user, get_public_supabase_url, require_institute_id
from app.services.db_pool import call_sp
from app.services.domain_service import invalidate_domain_cache

router = APIRouter(prefix="/admin/website", tags=["Institute Website CMS Admin"])

CMS_ADMIN_ROLES = {"admin", "super_admin", "director", "principal", "student_admin", "platform_admin", "platform_owner"}


def _require_cms_role(user: dict) -> None:
    if user.get("is_system_root") or user.get("is_platform_owner"):
        return
    role = str(user.get("role") or "").strip().lower()
    if role not in CMS_ADMIN_ROLES:
        raise HTTPException(status_code=403, detail="Insufficient privileges for Website CMS")


def _raise_on_sp_error(res: Any, default_msg: str = "Operation failed") -> Dict[str, Any]:
    if not isinstance(res, dict) or not res.get("success", True):
        code = int((res or {}).get("status_code") or 400)
        raise HTTPException(status_code=code, detail=(res or {}).get("error") or default_msg)
    return res


@router.get("/dashboard")
async def get_cms_dashboard(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp("fn_cms_get_dashboard", "%s::UUID", (institute_id,))
    return {"success": True, "data": data or {}}


# -----------------------------------------------------------------------------
# Theme & Branding
# -----------------------------------------------------------------------------
@router.get("/theme")
async def get_cms_theme(
    campus_id: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    row = await call_sp("fn_cms_get_theme", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(campus_id)))
    return {"success": True, "data": row or {}}


@router.put("/theme")
async def save_cms_theme(
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    row = await call_sp(
        "fn_cms_upsert_theme",
        "%s::UUID, %s::JSONB, %s::UUID",
        (institute_id, json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    invalidate_domain_cache()
    return {"success": True, "data": row}


# -----------------------------------------------------------------------------
# Navigation Builder
# -----------------------------------------------------------------------------
@router.get("/navigation")
async def list_cms_navigation(
    menu_key: str = Query("header"),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    items = await call_sp("fn_cms_list_navigation", "%s::UUID, %s", (institute_id, menu_key))
    return {"success": True, "data": items or []}


@router.post("/navigation")
async def upsert_cms_navigation_item(
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    res = await call_sp("fn_cms_upsert_navigation", "%s::UUID, %s::JSONB", (institute_id, json.dumps(payload)))
    _raise_on_sp_error(res, "Could not save navigation item")
    return {"success": True, "data": res.get("data")}


@router.delete("/navigation/{item_id}")
async def delete_cms_navigation_item(
    item_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    await call_sp("fn_cms_delete_navigation", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(item_id)))
    return {"success": True}


# -----------------------------------------------------------------------------
# Pages, Section Builder, Versioning & Approval Workflow
# -----------------------------------------------------------------------------
@router.get("/section-templates")
async def list_section_templates(user: dict = Depends(get_current_user)):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_section_templates")
    return {"success": True, "data": rows or []}


@router.get("/pages")
async def list_cms_pages(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_pages", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/pages")
async def create_cms_page(
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    res = await call_sp(
        "fn_cms_create_page",
        "%s::UUID, %s::JSONB, %s::UUID",
        (institute_id, json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not create page")
    return {"success": True, "data": res.get("data")}


@router.get("/pages/{page_id}")
async def get_cms_page_detail(
    page_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp("fn_cms_get_page_detail", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(page_id)))
    if not data:
        raise HTTPException(status_code=404, detail="Page not found")
    return {"success": True, "data": data}


@router.put("/pages/{page_id}")
async def update_cms_page(
    page_id: str,
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    res = await call_sp(
        "fn_cms_update_page",
        "%s::UUID, %s::UUID, %s::JSONB, %s::UUID",
        (institute_id, _safe_uuid(page_id), json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Page not found")
    return {"success": True, "data": res.get("data")}


@router.put("/pages/{page_id}/workflow")
async def transition_page_workflow(
    page_id: str,
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    res = await call_sp(
        "fn_cms_transition_page_workflow",
        "%s::UUID, %s::UUID, %s, %s::UUID",
        (institute_id, _safe_uuid(page_id), str(payload.get("workflow_status") or ""), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Workflow transition failed")
    invalidate_domain_cache()
    return {"success": True, "data": res.get("data")}


@router.post("/pages/{page_id}/sections")
async def upsert_page_section(
    page_id: str,
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    sec_type = str(payload.get("section_type") or "rich_text").strip()[:60]
    clean_payload = dict(payload)
    cfg = clean_payload.get("config") or {}
    if sec_type == "custom_html_sandbox" and isinstance(cfg, dict) and isinstance(cfg.get("html"), str):
        clean_payload["config"] = {**cfg, "html": _sanitize_html(cfg["html"])}

    res = await call_sp(
        "fn_cms_upsert_page_section",
        "%s::UUID, %s::UUID, %s::JSONB",
        (institute_id, _safe_uuid(page_id), json.dumps(clean_payload)),
    )
    _raise_on_sp_error(res, "Could not save section")
    return {"success": True, "data": res.get("data")}


@router.delete("/pages/{page_id}/sections/{section_id}")
async def delete_page_section(
    page_id: str,
    section_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    await call_sp(
        "fn_cms_delete_page_section",
        "%s::UUID, %s::UUID, %s::UUID",
        (institute_id, _safe_uuid(page_id), _safe_uuid(section_id)),
    )
    return {"success": True}


@router.get("/pages/{page_id}/versions")
async def list_page_versions(
    page_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_page_versions", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(page_id)))
    return {"success": True, "data": rows or []}


@router.post("/pages/{page_id}/rollback/{version_id}")
async def rollback_page_version(
    page_id: str,
    version_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    res = await call_sp(
        "fn_cms_rollback_page_version",
        "%s::UUID, %s::UUID, %s::UUID",
        (institute_id, _safe_uuid(page_id), _safe_uuid(version_id)),
    )
    _raise_on_sp_error(res, "Version not found")
    return res


# -----------------------------------------------------------------------------
# Generic Content Items CRUD
# -----------------------------------------------------------------------------
@router.get("/content/{content_type}")
async def list_cms_content(
    content_type: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    ct = content_type.strip().lower()
    if ct not in ALLOWED_CONTENT_TYPES:
        raise HTTPException(status_code=400, detail="Unsupported content type")
    rows = await call_sp("fn_cms_list_content", "%s::UUID, %s", (institute_id, ct))
    return {"success": True, "data": rows or []}


@router.post("/content/{content_type}")
async def upsert_cms_content(
    content_type: str,
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    ct = content_type.strip().lower()
    if ct not in ALLOWED_CONTENT_TYPES:
        raise HTTPException(status_code=400, detail="Unsupported content type")
    res = await call_sp(
        "fn_cms_upsert_content",
        "%s::UUID, %s, %s::JSONB, %s::UUID",
        (institute_id, ct, json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not save content item")
    return {"success": True, "data": res.get("data")}


@router.delete("/content/{content_type}/{item_id}")
async def delete_cms_content(
    content_type: str,
    item_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    await call_sp(
        "fn_cms_delete_content",
        "%s::UUID, %s, %s::UUID",
        (institute_id, content_type.strip().lower(), _safe_uuid(item_id)),
    )
    return {"success": True}


# -----------------------------------------------------------------------------
# Media Library
# -----------------------------------------------------------------------------
@router.get("/media")
async def list_media_assets(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_media", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/media/upload")
async def upload_media_asset(
    file: UploadFile = File(...),
    alt_text: Optional[str] = Query(None),
    caption: Optional[str] = Query(None),
    consent_verified: bool = Query(False),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await file.read()
    if not data:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(data) > 10 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="File exceeds 10 MB limit")
    fname = file.filename or "asset.bin"
    ext = fname.rsplit(".", 1)[-1].lower() if "." in fname else ""
    mime = _detect_verified_mime(ext, data)
    if mime not in ("application/pdf", "image/jpeg", "image/png", "image/webp"):
        raise HTTPException(status_code=400, detail="Unsupported file format")

    ts = int(datetime.now(timezone.utc).timestamp())
    storage_path = f"website_media/{institute_id}/{ts}_{uuid.uuid4().hex[:8]}.{ext}"
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    async with httpx.AsyncClient(timeout=20.0) as client:
        up = await client.post(
            f"{supabase_url}/storage/v1/object/avatars/{storage_path}",
            headers={
                "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
                "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
                "Content-Type": mime,
                "x-upsert": "true",
            },
            content=data,
        )
        if up.status_code not in (200, 201):
            raise HTTPException(status_code=500, detail="Storage upload failed")

    pub_url = f"{get_public_supabase_url(supabase_url)}/storage/v1/object/public/avatars/{storage_path}"
    row = await call_sp(
        "fn_cms_record_media_asset",
        "%s::UUID, %s::JSONB, %s::UUID",
        (
            institute_id,
            json.dumps({
                "file_name": fname[:180],
                "storage_path": storage_path,
                "public_url": pub_url,
                "mime_type": mime,
                "file_size_bytes": len(data),
                "alt_text": alt_text,
                "caption": caption,
                "consent_verified": consent_verified,
            }),
            _safe_uuid(user.get("id")),
        ),
    )
    return {"success": True, "data": row}


@router.delete("/media/{asset_id}")
async def delete_media_asset(
    asset_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    res = await call_sp("fn_cms_delete_media_asset", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(asset_id)))
    _raise_on_sp_error(res, "Could not delete media asset")
    return {"success": True}


# -----------------------------------------------------------------------------
# Facilities & Campus Life CRUD
# -----------------------------------------------------------------------------
@router.get("/facilities")
async def list_cms_facilities(user: dict = Depends(get_current_user), institute_id: str = Depends(require_institute_id)):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_facilities", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/facilities")
async def upsert_cms_facility(payload: Dict[str, Any], user: dict = Depends(get_current_user), institute_id: str = Depends(require_institute_id)):
    _require_cms_role(user)
    res = await call_sp("fn_cms_upsert_facility", "%s::UUID, %s::JSONB", (institute_id, json.dumps(payload)))
    _raise_on_sp_error(res, "Could not save facility")
    return {"success": True, "data": res.get("data")}


@router.get("/campus-life")
async def list_cms_campus_life(user: dict = Depends(get_current_user), institute_id: str = Depends(require_institute_id)):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_campus_life", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/campus-life")
async def upsert_cms_campus_life(payload: Dict[str, Any], user: dict = Depends(get_current_user), institute_id: str = Depends(require_institute_id)):
    _require_cms_role(user)
    res = await call_sp("fn_cms_upsert_campus_life", "%s::UUID, %s::JSONB", (institute_id, json.dumps(payload)))
    _raise_on_sp_error(res, "Could not save campus life item")
    return {"success": True, "data": res.get("data")}


# -----------------------------------------------------------------------------
# Admissions Admin Console
# -----------------------------------------------------------------------------
@router.get("/admissions")
async def list_admin_admissions(
    status: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_admissions", "%s::UUID, %s", (institute_id, status))
    return {"success": True, "data": rows or []}


@router.get("/admissions/{app_id}")
async def get_admin_admission_detail(
    app_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp("fn_cms_get_admission_detail", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(app_id)))
    if not data:
        raise HTTPException(status_code=404, detail="Application not found")
    return {"success": True, "data": data}


@router.post("/admissions/{app_id}/interaction")
async def schedule_admission_interaction(
    app_id: str,
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    res = await call_sp(
        "fn_cms_schedule_admission_interaction",
        "%s::UUID, %s::UUID, %s::JSONB, %s::UUID",
        (institute_id, _safe_uuid(app_id), json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not schedule interaction")
    return {"success": True, "data": res.get("data")}


@router.post("/admissions/{app_id}/offer")
async def issue_admission_offer(
    app_id: str,
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    res = await call_sp(
        "fn_cms_issue_admission_offer",
        "%s::UUID, %s::UUID, %s::JSONB, %s::UUID",
        (institute_id, _safe_uuid(app_id), json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not issue offer")
    return {"success": True, "data": res.get("data")}


@router.post("/admissions/{app_id}/enroll")
async def enroll_admission_applicant(
    app_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    aid = _safe_uuid(app_id)
    detail = await call_sp("fn_cms_get_admission_detail", "%s::UUID, %s::UUID", (institute_id, aid))
    if not detail:
        raise HTTPException(status_code=404, detail="Application not found")
    res = await call_sp("fn_admission_enroll_applicant", "%s::UUID, %s::UUID", (aid, _safe_uuid(user.get("id"))))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error") or "Enrollment failed")
    return {"success": True, "data": res}


@router.get("/analytics")
async def get_cms_analytics(
    days: int = Query(30, ge=1, le=365),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp("fn_cms_get_analytics", "%s::UUID, %s::INTEGER", (institute_id, days))
    return {"success": True, "data": data or {"top_pages": [], "devices": [], "days": days}}
