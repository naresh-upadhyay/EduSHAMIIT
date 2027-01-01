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

import hashlib
import hmac
import io
import json
import smtplib
import socket
import uuid
import zipfile
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

import httpx
from fastapi import APIRouter, BackgroundTasks, Depends, File, HTTPException, Query, Request, UploadFile
from fastapi.responses import Response
from pydantic import BaseModel
from PIL import Image

from app.api.contact import _detect_verified_mime, _sanitize_html
from app.api.institute_public_website import ALLOWED_CONTENT_TYPES, _safe_uuid
from app.config import settings
from app.middleware.auth import get_current_user, get_public_supabase_url, require_institute_id, require_module_rbac
from app.services.db_pool import call_sp
from app.services.domain_service import invalidate_domain_cache
from app.services.seo_ssr_service import invalidate_seo_ssr_cache, ping_indexnow_for_institute

router = APIRouter(prefix="/admin/website", tags=["Institute Website CMS Admin"], dependencies=[Depends(require_module_rbac(
        read_keys=("website_cms.screen.main.view", "website_cms.screen.main.read"),
        create_keys=("website_cms.screen.main.create",),
        update_keys=("website_cms.screen.main.update",),
        delete_keys=("website_cms.screen.main.delete",),
        block_non_staff_writes=True,
    ))])
CMS_ADMIN_ROLES = {"admin", "institute_admin", "institution_admin", "school_admin", "academic_admin", "super_admin", "director", "principal", "student_admin", "owner", "platform_admin", "platform_owner", "approver", "editor", "content_manager", "admissions_officer"}


def _require_cms_role(user: dict) -> None:
    if user.get("is_system_root") or user.get("is_platform_owner"):
        return
    role = str(user.get("role") or "").strip().lower()
    if role not in CMS_ADMIN_ROLES:
        raise HTTPException(status_code=403, detail="Insufficient privileges for Website CMS")


async def _require_cms_permission(
    user: dict,
    institute_id: str,
    permission: str = "can_view_pages",
    request: Optional[Request] = None,
) -> str:
    """Enforce tenant-level granular CMS RBAC matrix & optional IP allowlist via PostgreSQL SP."""
    if user.get("is_system_root") or user.get("is_platform_owner"):
        return str(user.get("role") or "platform_owner").strip().lower()
    role = str(user.get("role") or "").strip().lower()
    if not role:
        raise HTTPException(status_code=403, detail="Insufficient privileges for Website CMS")

    allowed = await call_sp(
        "fn_cms_check_permission",
        "%s::UUID, %s, %s",
        (institute_id, role, permission),
    )
    if not allowed:
        raise HTTPException(status_code=403, detail=f"Role '{role}' lacks CMS permission '{permission}'")

    if request is not None:
        sec_cfg = await call_sp("fn_cms_get_integration_secrets", "%s::UUID", (institute_id,)) or {}
        sec = sec_cfg.get("security_settings") or {}
        if sec.get("restrict_by_ip"):
            allowed_ips = [str(ip).strip() for ip in (sec.get("allowed_ips") or []) if str(ip).strip()]
            client_ip = (request.client.host if request.client else "").strip()
            if allowed_ips and client_ip and client_ip not in allowed_ips and client_ip not in ("127.0.0.1", "::1"):
                raise HTTPException(status_code=403, detail="Access restricted by CMS IP allowlist policy")
    return role


def _detect_cms_media_mime(ext: str, content: bytes) -> Optional[str]:
    """Verify binary magic bytes across images, videos, PDFs & Office docs."""
    e = (ext or "").lower().lstrip(".")
    base = _detect_verified_mime(e, content)
    if base:
        return base
    if len(content) < 4:
        return None
    if e == "webp" and len(content) >= 12 and content[:4] == b"RIFF" and content[8:12] == b"WEBP":
        return "image/webp"
    if e == "gif" and (content.startswith(b"GIF87a") or content.startswith(b"GIF89a")):
        return "image/gif"
    if e in ("mp4", "m4v") and len(content) >= 12 and content[4:8] == b"ftyp":
        return "video/mp4"
    if e == "webm" and content.startswith(b"\x1a\x45\xdf\xa3"):
        return "video/webm"
    if e == "xlsx" and content.startswith(b"PK\x03\x04"):
        try:
            with zipfile.ZipFile(io.BytesIO(content)) as zf:
                if "[Content_Types].xml" in zf.namelist():
                    return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        except Exception:
            return None
    if e == "csv":
        try:
            content[:4096].decode("utf-8")
            return "text/csv"
        except Exception:
            return None
    if e == "txt":
        try:
            content[:4096].decode("utf-8")
            return "text/plain"
        except Exception:
            return None
    return None


def _media_group_for_mime(mime: str) -> str:
    if mime.startswith("image/"):
        return "image"
    if mime.startswith("video/"):
        return "video"
    return "document"


async def _upload_supabase_website_media(storage_path: str, mime: str, data: bytes) -> str:
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    async with httpx.AsyncClient(timeout=30.0) as client:
        up = await client.post(
            f"{supabase_url}/storage/v1/object/website-media/{storage_path}",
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
    return f"{get_public_supabase_url(supabase_url)}/storage/v1/object/public/website-media/{storage_path}"


async def _process_image_variants(institute_id: str, base_prefix: str, data: bytes) -> Dict[str, Any]:
    """Extract dimensions and upload WebP + resized thumbnail when file is an image."""
    meta: Dict[str, Any] = {}
    try:
        with Image.open(io.BytesIO(data)) as img:
            w, h = img.size
            meta["width_px"] = int(w)
            meta["height_px"] = int(h)
            meta["dimensions_label"] = f"{w}×{h}"

            rgb = img.convert("RGBA" if "A" in img.getbands() else "RGB")

            # Optimized WebP variant
            webp_buf = io.BytesIO()
            rgb.save(webp_buf, format="WEBP", quality=82, method=4)
            webp_bytes = webp_buf.getvalue()
            if webp_bytes:
                meta["webp_url"] = await _upload_supabase_website_media(
                    f"website_media/{institute_id}/{base_prefix}_opt.webp",
                    "image/webp",
                    webp_bytes,
                )

            # Thumbnail variant (max 480px width)
            thumb = rgb.copy()
            thumb.thumbnail((480, 480))
            th_buf = io.BytesIO()
            thumb.save(th_buf, format="WEBP", quality=75, method=4)
            th_bytes = th_buf.getvalue()
            if th_bytes:
                meta["thumbnail_url"] = await _upload_supabase_website_media(
                    f"website_media/{institute_id}/{base_prefix}_th.webp",
                    "image/webp",
                    th_bytes,
                )
    except Exception:
        pass
    return meta


async def _dispatch_cms_webhooks(institute_id: str, event_name: str, payload: Dict[str, Any]) -> None:
    """Fire non-blocking webhook notifications configured in CMS Settings."""
    try:
        sec = await call_sp("fn_cms_get_integration_secrets", "%s::UUID", (institute_id,)) or {}
        hooks = sec.get("webhooks_config") or []
        if not isinstance(hooks, list):
            return
        body = json.dumps({"event": event_name, "institute_id": institute_id, "timestamp": datetime.now(timezone.utc).isoformat(), "data": payload})
        async with httpx.AsyncClient(timeout=5.0) as client:
            for hk in hooks:
                if not isinstance(hk, dict) or not hk.get("enabled", True):
                    continue
                url = str(hk.get("url") or "").strip()
                if not url.startswith(("https://", "http://")):
                    continue
                sig_secret = str(hk.get("secret") or "").strip()
                hdrs = {"Content-Type": "application/json", "X-EduSHAMIIT-Event": event_name}
                if sig_secret:
                    hdrs["X-EduSHAMIIT-Signature"] = hmac.new(sig_secret.encode("utf-8"), body.encode("utf-8"), hashlib.sha256).hexdigest()
                try:
                    await client.post(url, content=body, headers=hdrs)
                except Exception:
                    pass
    except Exception:
        pass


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
    await call_sp("fn_public_ensure_seeded", "%s::UUID", (institute_id,))
    data = await call_sp("fn_cms_get_dashboard", "%s::UUID", (institute_id,))
    return {"success": True, "data": data or {}}


@router.get("/dashboard/full")
async def get_cms_dashboard_full(
    days: int = Query(30, ge=1, le=365),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    await call_sp("fn_public_ensure_seeded", "%s::UUID", (institute_id,))
    data = await call_sp("fn_cms_get_dashboard_full", "%s::UUID, %s::INTEGER", (institute_id, days))
    return {"success": True, "data": data or {}}


# -----------------------------------------------------------------------------
# Theme & Branding (Full + Versioning + Rollback)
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
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_settings", request)
    row = await call_sp(
        "fn_cms_save_theme_full",
        "%s::UUID, %s::JSONB, %s::UUID",
        (institute_id, json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True, "data": row}


@router.get("/theme/versions")
async def list_theme_versions(
    theme_id: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_theme_versions", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(theme_id)))
    return {"success": True, "data": rows or []}


@router.post("/theme/rollback/{version_id}")
async def rollback_theme_version(
    version_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_settings", request)
    res = await call_sp(
        "fn_cms_rollback_theme_version",
        "%s::UUID, %s::UUID, %s::UUID",
        (institute_id, _safe_uuid(version_id), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Theme version not found")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True, "data": res.get("data")}


# -----------------------------------------------------------------------------
# Navigation & Menus Builder
# -----------------------------------------------------------------------------
@router.get("/menus")
async def list_cms_menus(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_menus", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/menus")
async def upsert_cms_menu(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_edit_pages", request)
    res = await call_sp(
        "fn_cms_upsert_menu",
        "%s::UUID, %s::JSONB, %s::UUID",
        (institute_id, json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not save menu")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True, "data": res.get("data")}


@router.post("/menus/{menu_id}/duplicate")
async def duplicate_cms_menu(
    menu_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_edit_pages", request)
    res = await call_sp(
        "fn_cms_duplicate_menu",
        "%s::UUID, %s::UUID, %s::UUID",
        (institute_id, _safe_uuid(menu_id), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not duplicate menu")
    return {"success": True, "data": res.get("data")}


@router.delete("/menus/{menu_id}")
async def delete_cms_menu(
    menu_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_edit_pages", request)
    res = await call_sp("fn_cms_delete_menu", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(menu_id)))
    _raise_on_sp_error(res, "Could not delete menu")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True}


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
    invalidate_domain_cache()
    return {"success": True, "data": res.get("data")}


@router.put("/navigation/reorder")
async def reorder_cms_navigation(
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    items = payload.get("items") or []
    await call_sp(
        "fn_cms_reorder_navigation",
        "%s::UUID, %s::JSONB, %s::UUID",
        (institute_id, json.dumps(items), _safe_uuid(user.get("id"))),
    )
    invalidate_domain_cache()
    return {"success": True}


@router.get("/navigation/broken-links")
async def find_broken_nav_links(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_find_broken_nav_links", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.delete("/navigation/{item_id}")
async def delete_cms_navigation_item(
    item_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    await call_sp("fn_cms_delete_navigation", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(item_id)))
    invalidate_domain_cache()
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
    search: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    page_type: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    await call_sp("fn_public_ensure_seeded", "%s::UUID", (institute_id,))
    rows = await call_sp(
        "fn_cms_list_pages_filtered",
        "%s::UUID, %s, %s, %s, %s::UUID, %s",
        (institute_id, search, category, status, _safe_uuid(campus_id), page_type),
    )
    return {"success": True, "data": rows or []}


@router.post("/pages")
async def create_cms_page(
    payload: Dict[str, Any],
    request: Request,
    background_tasks: BackgroundTasks,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_create_pages", request)
    res = await call_sp(
        "fn_cms_create_page",
        "%s::UUID, %s::JSONB, %s::UUID",
        (institute_id, json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not create page")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    page_data = res.get("data") or {}
    if page_data.get("workflow_status") == "published":
        background_tasks.add_task(ping_indexnow_for_institute, institute_id, None, page_data.get("slug"))
    background_tasks.add_task(_dispatch_cms_webhooks, institute_id, "page.created", page_data)
    return {"success": True, "data": page_data}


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
    request: Request,
    background_tasks: BackgroundTasks,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_edit_pages", request)
    if str(payload.get("workflow_status") or "").lower() == "published":
        await _require_cms_permission(user, institute_id, "can_publish_pages", request)
    res = await call_sp(
        "fn_cms_save_page_full",
        "%s::UUID, %s::UUID, %s::JSONB, %s::UUID",
        (institute_id, _safe_uuid(page_id), json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Page not found")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    page_data = res.get("data") or {}
    if page_data.get("workflow_status") == "published":
        background_tasks.add_task(ping_indexnow_for_institute, institute_id, None, page_data.get("slug"))
    background_tasks.add_task(_dispatch_cms_webhooks, institute_id, "page.updated", page_data)
    return {"success": True, "data": page_data}


@router.post("/pages/{page_id}/duplicate")
async def duplicate_cms_page(
    page_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_create_pages", request)
    res = await call_sp(
        "fn_cms_duplicate_page",
        "%s::UUID, %s::UUID, %s::UUID",
        (institute_id, _safe_uuid(page_id), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not duplicate page")
    return {"success": True, "data": res.get("data")}


@router.post("/pages/{page_id}/lifecycle")
async def lifecycle_cms_page(
    page_id: str,
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_edit_pages", request)
    action = str(payload.get("action") or "archive").strip().lower()
    if action not in ("archive", "restore", "delete"):
        raise HTTPException(status_code=400, detail="Invalid lifecycle action")
    res = await call_sp(
        "fn_cms_archive_restore_delete_page",
        "%s::UUID, %s::UUID, %s, %s::UUID",
        (institute_id, _safe_uuid(page_id), action, _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Page lifecycle action failed")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True}


@router.put("/pages/{page_id}/sections/bulk")
async def bulk_save_page_sections(
    page_id: str,
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_edit_pages", request)
    raw_sections = payload.get("sections") or []
    sanitized = []
    for sec in raw_sections:
        if not isinstance(sec, dict):
            continue
        item = dict(sec)
        sec_type = str(item.get("section_type") or "rich_text").strip()[:60]
        cfg = item.get("config") or {}
        if sec_type == "custom_html_sandbox" and isinstance(cfg, dict) and isinstance(cfg.get("html"), str):
            item["config"] = {**cfg, "html": _sanitize_html(cfg["html"])}
        sanitized.append(item)

    res = await call_sp(
        "fn_cms_bulk_save_page_sections",
        "%s::UUID, %s::UUID, %s::JSONB, %s, %s::UUID",
        (institute_id, _safe_uuid(page_id), json.dumps(sanitized), payload.get("change_note"), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not save sections")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True, "data": res}


@router.put("/pages/{page_id}/workflow")
async def transition_page_workflow(
    page_id: str,
    payload: Dict[str, Any],
    request: Request,
    background_tasks: BackgroundTasks,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    target_status = str(payload.get("workflow_status") or "").strip().lower()
    perm = "can_publish_pages" if target_status == "published" else "can_edit_pages"
    role = await _require_cms_permission(user, institute_id, perm, request)
    res = await call_sp(
        "fn_cms_transition_page_workflow",
        "%s::UUID, %s::UUID, %s, %s::UUID, %s",
        (institute_id, _safe_uuid(page_id), target_status, _safe_uuid(user.get("id")), role),
    )
    _raise_on_sp_error(res, "Workflow transition failed")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    pdata = res.get("data") or {}
    if target_status == "published":
        background_tasks.add_task(ping_indexnow_for_institute, institute_id, None, pdata.get("slug"))
    background_tasks.add_task(_dispatch_cms_webhooks, institute_id, f"page.{target_status}", pdata)
    return {"success": True, "data": pdata}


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
# Content Management CRUD & Approval Workflows
# -----------------------------------------------------------------------------
@router.get("/content-stats")
async def get_cms_content_stats(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp("fn_cms_get_content_stats", "%s::UUID", (institute_id,))
    return {"success": True, "data": data or {}}


@router.get("/content/{content_type}")
async def list_cms_content(
    content_type: str,
    status: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    ct = content_type.strip().lower()
    if ct not in ALLOWED_CONTENT_TYPES:
        raise HTTPException(status_code=400, detail="Unsupported content type")
    rows = await call_sp(
        "fn_cms_list_content_filtered",
        "%s::UUID, %s, %s, %s, %s::UUID, %s",
        (institute_id, ct, status, category, _safe_uuid(campus_id), search),
    )
    return {"success": True, "data": rows or []}


@router.post("/content/{content_type}")
async def upsert_cms_content(
    content_type: str,
    payload: Dict[str, Any],
    request: Request,
    background_tasks: BackgroundTasks,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_create_content", request)
    ct = content_type.strip().lower()
    if ct not in ALLOWED_CONTENT_TYPES:
        raise HTTPException(status_code=400, detail="Unsupported content type")
    clean_payload = dict(payload)
    if isinstance(clean_payload.get("body_md"), str):
        clean_payload["body_md"] = _sanitize_html(clean_payload["body_md"])
    res = await call_sp(
        "fn_cms_upsert_content",
        "%s::UUID, %s, %s::JSONB, %s::UUID",
        (institute_id, ct, json.dumps(clean_payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not save content item")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    cdata = res.get("data") or {}
    if cdata.get("workflow_status") == "published" and ct == "news" and cdata.get("slug"):
        background_tasks.add_task(ping_indexnow_for_institute, institute_id, None, f"news-events/{cdata['slug']}")
    return {"success": True, "data": cdata}


@router.put("/content/{content_type}/{item_id}/workflow")
async def transition_cms_content_workflow(
    content_type: str,
    item_id: str,
    payload: Dict[str, Any],
    request: Request,
    background_tasks: BackgroundTasks,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    target_status = str(payload.get("workflow_status") or "draft").strip().lower()
    perm = "can_approve_content" if target_status in ("approved", "published") else "can_create_content"
    role = await _require_cms_permission(user, institute_id, perm, request)
    ct = content_type.strip().lower()
    if ct not in ALLOWED_CONTENT_TYPES:
        raise HTTPException(status_code=400, detail="Unsupported content type")
    res = await call_sp(
        "fn_cms_transition_content_workflow",
        "%s::UUID, %s, %s::UUID, %s, %s, %s::UUID, %s",
        (
            institute_id,
            ct,
            _safe_uuid(item_id),
            target_status,
            payload.get("reason"),
            _safe_uuid(user.get("id")),
            role,
        ),
    )
    _raise_on_sp_error(res, "Workflow transition failed")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    cdata = res.get("data") or {}
    if target_status == "published" and ct == "news" and cdata.get("slug"):
        background_tasks.add_task(ping_indexnow_for_institute, institute_id, None, f"news-events/{cdata['slug']}")
    return {"success": True, "data": cdata}


@router.delete("/content/{content_type}/{item_id}")
async def delete_cms_content(
    content_type: str,
    item_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_approve_content", request)
    await call_sp(
        "fn_cms_delete_content",
        "%s::UUID, %s, %s::UUID",
        (institute_id, content_type.strip().lower(), _safe_uuid(item_id)),
    )
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True}


# -----------------------------------------------------------------------------
# Programmes & Gallery Albums CRUD
# -----------------------------------------------------------------------------
@router.get("/programmes")
async def list_cms_programmes(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_programmes", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/programmes")
async def upsert_cms_programme(
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    res = await call_sp("fn_cms_upsert_programme", "%s::UUID, %s::JSONB", (institute_id, json.dumps(payload)))
    _raise_on_sp_error(res, "Could not save programme")
    invalidate_domain_cache()
    return {"success": True, "data": res.get("data")}


@router.get("/galleries")
async def list_cms_galleries(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_galleries", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/galleries")
async def upsert_cms_gallery(
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    res = await call_sp("fn_cms_upsert_gallery", "%s::UUID, %s::JSONB", (institute_id, json.dumps(payload)))
    _raise_on_sp_error(res, "Could not save gallery album")
    invalidate_domain_cache()
    return {"success": True, "data": res.get("data")}


# -----------------------------------------------------------------------------
# Media Library (Folders, Filtered List, Metadata Update, Safe Delete)
# -----------------------------------------------------------------------------
@router.get("/media/folders")
async def list_media_folders(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_media_folders", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/media/folders")
async def upsert_media_folder(
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    res = await call_sp("fn_cms_upsert_media_folder", "%s::UUID, %s::JSONB", (institute_id, json.dumps(payload)))
    _raise_on_sp_error(res, "Could not save folder")
    return {"success": True, "data": res.get("data")}


@router.delete("/media/folders/{folder_id}")
async def delete_media_folder(
    folder_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    res = await call_sp("fn_cms_delete_media_folder", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(folder_id)))
    _raise_on_sp_error(res, "Could not delete folder")
    return {"success": True}


@router.get("/media")
async def list_media_assets(
    media_group: Optional[str] = Query(None),
    folder_id: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp(
        "fn_cms_list_media_filtered",
        "%s::UUID, %s, %s::UUID, %s::UUID, %s",
        (institute_id, media_group, _safe_uuid(folder_id), _safe_uuid(campus_id), search),
    )
    if isinstance(data, dict):
        return {"success": True, "data": data.get("items") or [], "summary": data.get("summary") or {}}
    return {"success": True, "data": [], "summary": {}}


@router.post("/media/upload")
async def upload_media_asset(
    request: Request,
    file: UploadFile = File(...),
    alt_text: Optional[str] = Query(None),
    caption: Optional[str] = Query(None),
    folder_id: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    consent_verified: bool = Query(False),
    skip_if_duplicate: bool = Query(False),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_media", request)
    data = await file.read()
    if not data:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(data) > 50 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="File exceeds 50 MB limit")

    fname = file.filename or "asset.bin"
    ext = fname.rsplit(".", 1)[-1].lower() if "." in fname else ""
    mime = _detect_cms_media_mime(ext, data)
    if not mime:
        raise HTTPException(
            status_code=400,
            detail="Unsupported file format. Allowed: JPG, PNG, WEBP, GIF, MP4, WEBM, PDF, DOC, DOCX, XLSX, CSV, TXT.",
        )

    sha = hashlib.sha256(data).hexdigest()
    dup = await call_sp("fn_cms_find_media_by_hash", "%s::UUID, %s", (institute_id, sha))
    if skip_if_duplicate and isinstance(dup, dict) and dup.get("id"):
        return {"success": True, "duplicate": True, "data": dup}

    ts = int(datetime.now(timezone.utc).timestamp())
    prefix = f"{ts}_{uuid.uuid4().hex[:8]}"
    storage_path = f"website_media/{institute_id}/{prefix}.{ext}"
    pub_url = await _upload_supabase_website_media(storage_path, mime, data)

    img_meta: Dict[str, Any] = {}
    if mime.startswith("image/"):
        img_meta = await _process_image_variants(institute_id, prefix, data)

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
                "media_group": _media_group_for_mime(mime),
                "folder_id": _safe_uuid(folder_id),
                "campus_id": _safe_uuid(campus_id),
                "alt_text": alt_text,
                "caption": caption,
                "consent_verified": consent_verified,
                "sha256_hash": sha,
                **img_meta,
            }),
            _safe_uuid(user.get("id")),
        ),
    )
    return {
        "success": True,
        "duplicate_of": dup.get("file_name") if isinstance(dup, dict) and dup.get("id") else None,
        "data": row,
    }


@router.post("/media/{asset_id}/replace")
async def replace_media_asset_file(
    asset_id: str,
    request: Request,
    file: UploadFile = File(...),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_media", request)
    aid = _safe_uuid(asset_id)
    if not aid:
        raise HTTPException(status_code=400, detail="Invalid asset ID")
    data = await file.read()
    if not data:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(data) > 50 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="File exceeds 50 MB limit")

    fname = file.filename or "asset.bin"
    ext = fname.rsplit(".", 1)[-1].lower() if "." in fname else ""
    mime = _detect_cms_media_mime(ext, data)
    if not mime:
        raise HTTPException(status_code=400, detail="Unsupported file format")

    sha = hashlib.sha256(data).hexdigest()
    ts = int(datetime.now(timezone.utc).timestamp())
    prefix = f"{ts}_{uuid.uuid4().hex[:8]}"
    storage_path = f"website_media/{institute_id}/{prefix}.{ext}"
    pub_url = await _upload_supabase_website_media(storage_path, mime, data)
    img_meta = await _process_image_variants(institute_id, prefix, data) if mime.startswith("image/") else {}

    res = await call_sp(
        "fn_cms_replace_media_asset",
        "%s::UUID, %s::UUID, %s::JSONB, %s::UUID",
        (
            institute_id,
            aid,
            json.dumps({
                "file_name": fname[:180],
                "storage_path": storage_path,
                "public_url": pub_url,
                "mime_type": mime,
                "file_size_bytes": len(data),
                "sha256_hash": sha,
                **img_meta,
            }),
            _safe_uuid(user.get("id")),
        ),
    )
    _raise_on_sp_error(res, "Could not replace media asset")
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True, "data": res.get("data")}


@router.put("/media/{asset_id}")
async def update_media_asset(
    asset_id: str,
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_media", request)
    res = await call_sp(
        "fn_cms_update_media_asset",
        "%s::UUID, %s::UUID, %s::JSONB, %s::UUID",
        (institute_id, _safe_uuid(asset_id), json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not update media asset")
    return {"success": True, "data": res.get("data")}


@router.delete("/media/{asset_id}")
async def delete_media_asset(
    asset_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_media", request)
    res = await call_sp("fn_cms_delete_media_asset", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(asset_id)))
    _raise_on_sp_error(res, "Could not delete media asset")
    await invalidate_seo_ssr_cache(institute_id=institute_id)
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


@router.post("/admissions/{app_id}/decide")
async def decide_admission_application(
    app_id: str,
    payload: Dict[str, Any],
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    aid = _safe_uuid(app_id)
    action = str(payload.get("action") or payload.get("decision") or "").strip().lower()
    reason = str(payload.get("reason") or payload.get("notes") or payload.get("remarks") or "").strip()
    status_map = {
        "approve": "accepted",
        "accept": "accepted",
        "waitlist": "waitlisted",
        "reject": "rejected",
        "under_review": "under_review",
    }
    target = status_map.get(action)
    if not target:
        raise HTTPException(status_code=400, detail="Unsupported admission decision action")
    if target == "rejected" and not reason:
        raise HTTPException(status_code=400, detail="Rejection reason is mandatory")
    from app.services.db_pool import exec_sql
    rows = await exec_sql(
        """
        UPDATE public.admission_applications
        SET status = %s,
            review_notes = COALESCE(NULLIF(%s, ''), review_notes),
            last_reviewed_at = NOW(),
            updated_at = NOW()
        WHERE id = %s::UUID AND institute_id = %s::UUID
        RETURNING id::TEXT, application_number, status;
        """,
        (target, reason, aid, institute_id),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Admission application not found")
    return {"success": True, "data": rows[0]}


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


@router.get("/admissions/{app_id}/documents/{doc_id}/download")
async def download_admin_admission_document(
    app_id: str,
    doc_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_forms", request)
    detail = await call_sp("fn_cms_get_admission_detail", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(app_id)))
    if not detail:
        raise HTTPException(status_code=404, detail="Application not found")
    docs = detail.get("documents") or []
    match = next((d for d in docs if str(d.get("id")) == str(doc_id)), None)
    if not match or not match.get("storage_path"):
        raise HTTPException(status_code=404, detail="Document not found")
    storage_path = str(match["storage_path"]).lstrip("/")
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
    }
    async with httpx.AsyncClient(timeout=20.0) as client:
        dl = await client.get(f"{supabase_url}/storage/v1/object/admission-documents/{storage_path}", headers=headers)
        if dl.status_code != 200:
            dl = await client.get(f"{supabase_url}/storage/v1/object/avatars/{storage_path}", headers=headers)
        if dl.status_code != 200:
            raise HTTPException(status_code=404, detail="Stored file not found")
    fname = str(match.get("file_name") or "document").replace('"', "_")
    return Response(
        content=dl.content,
        media_type=str(match.get("mime_type") or "application/octet-stream"),
        headers={"Content-Disposition": f'inline; filename="{fname}"', "Cache-Control": "private, no-store"},
    )


@router.get("/analytics")
async def get_cms_analytics(
    days: int = Query(30, ge=1, le=365),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp("fn_cms_get_analytics", "%s::UUID, %s::INTEGER", (institute_id, days))
    return {"success": True, "data": data or {"top_pages": [], "devices": [], "days": days}}


# -----------------------------------------------------------------------------
# Forms Builder & Unified Enquiries Management
# -----------------------------------------------------------------------------
@router.get("/forms")
async def list_cms_forms(
    form_type: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_forms_full", "%s::UUID, %s, %s, %s", (institute_id, form_type, status, search))
    return {"success": True, "data": rows or []}


@router.get("/forms/{form_id}")
async def get_cms_form_detail(
    form_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp("fn_cms_get_form_detail", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(form_id)))
    if not data:
        raise HTTPException(status_code=404, detail="Form not found")
    return {"success": True, "data": data}


@router.post("/forms")
async def upsert_cms_form(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_forms", request)
    res = await call_sp(
        "fn_cms_upsert_form_full",
        "%s::UUID, %s::JSONB, %s::UUID",
        (institute_id, json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not save form")
    return {"success": True, "data": res.get("data")}


@router.delete("/forms/{form_id}")
async def delete_cms_form(
    form_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_forms", request)
    await call_sp("fn_cms_delete_form", "%s::UUID, %s::UUID, %s::UUID", (institute_id, _safe_uuid(form_id), _safe_uuid(user.get("id"))))
    return {"success": True}


@router.get("/enquiries")
async def list_cms_enquiries(
    status: Optional[str] = Query(None),
    form_type: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp(
        "fn_cms_list_enquiries_overview",
        "%s::UUID, %s, %s, %s::UUID, %s",
        (institute_id, status, form_type, _safe_uuid(campus_id), search),
    )
    return {"success": True, "data": data or {"stats": {}, "items": []}}


# -----------------------------------------------------------------------------
# SEO Audits, Redirects, Keywords & Rich Analytics
# -----------------------------------------------------------------------------
@router.get("/seo/overview")
async def get_cms_seo_overview(
    days: int = Query(30, ge=1, le=365),
    campus_id: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp(
        "fn_cms_get_seo_overview",
        "%s::UUID, %s::INTEGER, %s::UUID",
        (institute_id, days, _safe_uuid(campus_id)),
    )
    return {"success": True, "data": data or {}}


@router.post("/seo/audit")
async def run_cms_seo_audit(
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_seo", request)
    res = await call_sp("fn_cms_run_seo_audit", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(user.get("id"))))
    _raise_on_sp_error(res, "SEO audit failed")
    return {"success": True, "data": res.get("data")}


@router.post("/seo/auto-optimize")
async def auto_optimize_cms_seo(
    request: Request,
    background_tasks: BackgroundTasks,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_seo", request)
    res = await call_sp("fn_cms_auto_optimize_missing_seo", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(user.get("id"))))
    _raise_on_sp_error(res, "Auto-optimize SEO failed")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    background_tasks.add_task(ping_indexnow_for_institute, institute_id, None, None)
    return {"success": True, "data": res}


@router.post("/seo/indexnow/ping")
async def manual_indexnow_ping(
    request: Request,
    payload: Optional[Dict[str, Any]] = None,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_seo", request)
    slug = str((payload or {}).get("slug") or "").strip() or None
    report = await ping_indexnow_for_institute(institute_id, request=request, slug=slug)
    await call_sp(
        "fn_cms_write_audit_log",
        "%s::UUID, %s::UUID, %s, %s, %s, %s::JSONB",
        (institute_id, _safe_uuid(user.get("id")), "IndexNow Ping", slug or "All Published URLs", "seo_indexing", json.dumps(report)),
    )
    return {"success": True, "data": report}


@router.post("/seo/redirects")
async def upsert_cms_redirect(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_seo", request)
    res = await call_sp("fn_cms_upsert_redirect", "%s::UUID, %s::JSONB", (institute_id, json.dumps(payload)))
    _raise_on_sp_error(res, "Could not save redirect")
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True, "data": res.get("data")}


@router.delete("/seo/redirects/{redirect_id}")
async def delete_cms_redirect(
    redirect_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_seo", request)
    await call_sp("fn_cms_delete_redirect", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(redirect_id)))
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True}


@router.post("/seo/keywords")
async def upsert_cms_keyword(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_seo", request)
    res = await call_sp("fn_cms_upsert_keyword", "%s::UUID, %s::JSONB", (institute_id, json.dumps(payload)))
    _raise_on_sp_error(res, "Could not save keyword")
    return {"success": True, "data": res.get("data")}


@router.delete("/seo/keywords/{keyword_id}")
async def delete_cms_keyword(
    keyword_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    await call_sp("fn_cms_delete_keyword", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(keyword_id)))
    return {"success": True}


# -----------------------------------------------------------------------------
# Global CMS Settings, Permissions, Audit Logs & Config Versioning
# -----------------------------------------------------------------------------
def _mask_settings_secrets(settings_data: Dict[str, Any]) -> Dict[str, Any]:
    if not isinstance(settings_data, dict):
        return settings_data
    s = settings_data.get("settings")
    if isinstance(s, dict) and isinstance(s.get("integrations_config"), dict):
        ic = {}
        for k, v in s["integrations_config"].items():
            if isinstance(v, dict):
                entry = dict(v)
                for sec_key in ("api_secret", "secret_key", "smtp_password", "private_key"):
                    if entry.get(sec_key):
                        entry[sec_key] = "••••••••"
                ic[k] = entry
            else:
                ic[k] = v
        settings_data = {**settings_data, "settings": {**s, "integrations_config": ic}}
    return settings_data


@router.get("/settings")
async def get_cms_settings(
    campus_id: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp("fn_cms_get_settings", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(campus_id)))
    return {"success": True, "data": _mask_settings_secrets(data or {})}


@router.put("/settings")
async def save_cms_settings(
    payload: Dict[str, Any],
    request: Request = None,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_settings", request)
    clean_payload = dict(payload)
    if isinstance(clean_payload.get("custom_code_sandbox"), dict):
        ccs = dict(clean_payload["custom_code_sandbox"])
        if isinstance(ccs.get("head_meta"), str):
            ccs["head_meta"] = _sanitize_html(ccs["head_meta"])[:2000]
        if isinstance(ccs.get("footer_note"), str):
            ccs["footer_note"] = _sanitize_html(ccs["footer_note"])[:2000]
        clean_payload["custom_code_sandbox"] = ccs

    res = await call_sp(
        "fn_cms_save_settings",
        "%s::UUID, %s::JSONB, %s::UUID",
        (institute_id, json.dumps(clean_payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not save CMS settings")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True, "data": _mask_settings_secrets(res.get("data") or {})}


@router.get("/settings/permissions")
async def list_cms_role_permissions(
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_settings", request)
    rows = await call_sp("fn_cms_list_role_permissions", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/settings/permissions")
async def save_cms_role_permission(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_settings", request)
    res = await call_sp(
        "fn_cms_save_role_permission",
        "%s::UUID, %s::JSONB, %s::UUID",
        (institute_id, json.dumps(payload), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not update role permissions")
    return {"success": True, "data": res.get("data")}


@router.post("/settings/integrations/test")
async def test_cms_integration(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_settings", request)
    integ_key = str(payload.get("integration") or "").strip().lower()
    sec = await call_sp("fn_cms_get_integration_secrets", "%s::UUID", (institute_id,)) or {}
    ic = sec.get("integrations_config") or {}

    if integ_key == "ga4":
        mid = str((ic.get("ga4") or {}).get("measurement_id") or "").strip()
        valid = bool(mid.startswith("G-") and len(mid) >= 8)
        return {"success": valid, "message": f"GA4 Measurement ID '{mid}' format verified." if valid else "Invalid GA4 ID (expected G-XXXXXXXXXX)."}
    if integ_key == "recaptcha":
        rec = ic.get("recaptcha") or {}
        if not rec.get("site_key"):
            return {"success": False, "message": "reCAPTCHA Site Key is missing."}
        secret_k = str(rec.get("secret_key") or "").strip()
        if not secret_k:
            return {"success": True, "message": "reCAPTCHA Site Key is configured (add secret_key for server-side verification)."}
        return {"success": True, "message": "reCAPTCHA Site Key & Secret Key are configured."}
    if integ_key == "smtp":
        smtp_cfg = ic.get("smtp") or {}
        host = str(smtp_cfg.get("host") or "").strip()
        port = int(smtp_cfg.get("port") or 587)
        if not host:
            return {"success": False, "message": "SMTP host is not configured."}
        try:
            with socket.create_connection((host, port), timeout=5):
                return {"success": True, "message": f"SMTP TCP handshake succeeded to {host}:{port}."}
        except Exception as exc:
            return {"success": False, "message": f"Could not reach {host}:{port} ({type(exc).__name__})."}
    if integ_key == "indexnow":
        rep = await ping_indexnow_for_institute(institute_id, request=request)
        return {"success": True, "message": f"IndexNow check: {rep.get('status')}", "data": rep}
    if integ_key == "search_console":
        gsc = ic.get("search_console") or {}
        ok = bool(gsc.get("property_url") or gsc.get("verification_token"))
        return {"success": ok, "message": "Search Console property & verification meta ready for SSR injection." if ok else "Set Property URL or verification token."}
    raise HTTPException(status_code=400, detail="Unsupported integration test target")


@router.post("/settings/cache/clear")
async def clear_cms_runtime_cache(
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_settings", request)
    from app.services.seo_ssr_service import purge_scope_public_cache

    res = await purge_scope_public_cache(
        "institute",
        institute_id,
        purge_cloudflare=True,
        warm_cache=True,
        request=request,
    )
    await call_sp(
        "fn_cms_write_audit_log",
        "%s::UUID, %s::UUID, %s, %s, %s, %s::JSONB",
        (institute_id, _safe_uuid(user.get("id")), "Cleared Website Cache", "SSR & Domain Cache", "website_cms_settings", "{}"),
    )
    return {
        "success": True,
        "data": res,
        "message": (
            f"Tenant cache cleared ({res.get('disk_snapshots_cleared', 0)} snapshots, "
            f"{res.get('redis_keys_cleared', 0)} Redis keys) & re-warmed."
        ),
    }


@router.post("/settings/webhooks/test")
async def test_cms_webhook_delivery(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_settings", request)
    url = str(payload.get("url") or "").strip()
    if not url.startswith(("https://", "http://")):
        raise HTTPException(status_code=400, detail="Valid http/https webhook URL is required")
    body = json.dumps({"event": "cms.webhook.test", "institute_id": institute_id, "timestamp": datetime.now(timezone.utc).isoformat()})
    try:
        async with httpx.AsyncClient(timeout=6.0) as client:
            r = await client.post(url, content=body, headers={"Content-Type": "application/json", "X-EduSHAMIIT-Event": "cms.webhook.test"})
            return {"success": 200 <= r.status_code < 400, "status_code": r.status_code, "message": f"Webhook endpoint responded HTTP {r.status_code}"}
    except Exception as exc:
        return {"success": False, "message": f"Webhook delivery error: {type(exc).__name__}"}


@router.get("/audit-logs")
async def list_cms_audit_logs(
    search: Optional[str] = Query(None),
    limit: int = Query(50, ge=1, le=200),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_audit_logs", "%s::UUID, %s, %s::INTEGER", (institute_id, search, limit))
    return {"success": True, "data": rows or []}


@router.get("/config/versions")
async def list_cms_config_versions(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_config_versions", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/config/rollback/{version_id}")
async def rollback_cms_config_version(
    version_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_settings", request)
    res = await call_sp(
        "fn_cms_restore_config_version",
        "%s::UUID, %s::UUID, %s::UUID",
        (institute_id, _safe_uuid(version_id), _safe_uuid(user.get("id"))),
    )
    _raise_on_sp_error(res, "Could not restore configuration version")
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True, "data": _mask_settings_secrets(res.get("data") or {})}


# =============================================================================
# Website CMS -> News & Events (Announcements, Categories, Achievements,
# Levels, Gallery, Settings, Students Picker) & Birthday Moderation
# =============================================================================
@router.get("/announcements")
async def list_cms_announcements(
    category: Optional[str] = Query(None),
    academic_session: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp(
        "fn_cms_list_announcements",
        "%s::UUID, %s, %s, %s, %s, %s",
        (institute_id, category, academic_session, status, priority, search),
    )
    return {"success": True, "data": rows or []}


@router.get("/announcements/{item_id}")
async def get_cms_announcement_detail(
    item_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp(
        "fn_cms_get_announcement_detail",
        "%s::UUID, %s::UUID",
        (institute_id, _safe_uuid(item_id)),
    ) or {}
    if not data.get("found"):
        raise HTTPException(status_code=404, detail="Announcement not found")
    return {"success": True, "data": data}


@router.post("/announcements")
async def upsert_cms_announcement_full(
    payload: Dict[str, Any],
    request: Request,
    background_tasks: BackgroundTasks,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    wf = str(payload.get("workflow_status") or "draft").strip().lower()
    perm = "can_approve_content" if wf in ("approved", "published") else "can_create_content"
    await _require_cms_permission(user, institute_id, perm, request)

    clean = dict(payload)
    if isinstance(clean.get("body_md"), str):
        clean["body_md"] = _sanitize_html(clean["body_md"])
    if isinstance(clean.get("instructions_html"), str):
        clean["instructions_html"] = _sanitize_html(clean["instructions_html"])

    data = await call_sp(
        "fn_cms_upsert_announcement_full",
        "%s::UUID, %s::UUID, %s::JSONB",
        (institute_id, _safe_uuid(user.get("id")), json.dumps(clean)),
    )
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    item = (data or {}).get("item") or {}
    if item.get("workflow_status") == "published" and item.get("slug"):
        background_tasks.add_task(ping_indexnow_for_institute, institute_id, None, f"news-events/announcements/{item['slug']}")
    return {"success": True, "data": data}


@router.post("/announcements/{item_id}/duplicate")
async def duplicate_cms_announcement(
    item_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_create_content", request)
    data = await call_sp(
        "fn_cms_duplicate_announcement",
        "%s::UUID, %s::UUID, %s::UUID",
        (institute_id, _safe_uuid(item_id), _safe_uuid(user.get("id"))),
    ) or {}
    if not data.get("found"):
        raise HTTPException(status_code=404, detail="Announcement not found")
    return {"success": True, "data": data}


@router.delete("/announcements/{item_id}")
async def delete_cms_announcement(
    item_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_approve_content", request)
    await call_sp(
        "fn_cms_delete_content",
        "%s::UUID, %s, %s::UUID",
        (institute_id, "announcement", _safe_uuid(item_id)),
    )
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True}


@router.get("/announcement-categories")
async def list_cms_announcement_categories(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_announcement_categories", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/announcement-categories")
async def upsert_cms_announcement_category(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_create_content", request)
    row = await call_sp(
        "fn_cms_upsert_announcement_category",
        "%s::UUID, %s::JSONB",
        (institute_id, json.dumps(payload)),
    )
    invalidate_domain_cache()
    return {"success": True, "data": row or {}}


@router.delete("/announcement-categories/{cat_id}")
async def delete_cms_announcement_category(
    cat_id: str,
    request: Request,
    reassign_to: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_approve_content", request)
    res = await call_sp(
        "fn_cms_delete_announcement_category",
        "%s::UUID, %s::UUID, %s",
        (institute_id, _safe_uuid(cat_id), reassign_to),
    ) or {}
    if not res.get("deleted"):
        raise HTTPException(status_code=409 if res.get("in_use") else 404, detail=res.get("error") or "Unable to delete category")
    invalidate_domain_cache()
    return {"success": True, "data": res}


@router.get("/achievements")
async def list_cms_achievements(
    category: Optional[str] = Query(None),
    level: Optional[str] = Query(None),
    academic_session: Optional[str] = Query(None),
    class_grade: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp(
        "fn_cms_list_achievements",
        "%s::UUID, %s, %s, %s, %s, %s, %s",
        (institute_id, category, level, academic_session, class_grade, status, search),
    )
    return {"success": True, "data": rows or []}


@router.get("/achievements/{item_id}")
async def get_cms_achievement_detail(
    item_id: str,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp(
        "fn_cms_get_achievement_detail",
        "%s::UUID, %s::UUID",
        (institute_id, _safe_uuid(item_id)),
    ) or {}
    if not data.get("found"):
        raise HTTPException(status_code=404, detail="Achievement not found")
    return {"success": True, "data": data}


@router.post("/achievements")
async def upsert_cms_achievement_full(
    payload: Dict[str, Any],
    request: Request,
    background_tasks: BackgroundTasks,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    wf = str(payload.get("workflow_status") or "draft").strip().lower()
    perm = "can_approve_content" if wf in ("approved", "published") else "can_create_content"
    await _require_cms_permission(user, institute_id, perm, request)

    clean = dict(payload)
    if isinstance(clean.get("body_md"), str):
        clean["body_md"] = _sanitize_html(clean["body_md"])
    if isinstance(clean.get("principal_message"), str):
        clean["principal_message"] = _sanitize_html(clean["principal_message"])

    data = await call_sp(
        "fn_cms_upsert_achievement_full",
        "%s::UUID, %s::UUID, %s::JSONB",
        (institute_id, _safe_uuid(user.get("id")), json.dumps(clean)),
    )
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    item = (data or {}).get("item") or {}
    if item.get("workflow_status") == "published" and item.get("slug"):
        background_tasks.add_task(ping_indexnow_for_institute, institute_id, None, f"news-events/achievements/{item['slug']}")
    return {"success": True, "data": data}


@router.post("/achievements/{item_id}/duplicate")
async def duplicate_cms_achievement(
    item_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_create_content", request)
    data = await call_sp(
        "fn_cms_duplicate_achievement",
        "%s::UUID, %s::UUID, %s::UUID",
        (institute_id, _safe_uuid(item_id), _safe_uuid(user.get("id"))),
    ) or {}
    if not data.get("found"):
        raise HTTPException(status_code=404, detail="Achievement not found")
    return {"success": True, "data": data}


@router.delete("/achievements/{item_id}")
async def delete_cms_achievement(
    item_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_approve_content", request)
    await call_sp(
        "fn_cms_delete_content",
        "%s::UUID, %s, %s::UUID",
        (institute_id, "achievement", _safe_uuid(item_id)),
    )
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True}


@router.get("/achievement-categories")
async def list_cms_achievement_categories(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_achievement_categories", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/achievement-categories")
async def upsert_cms_achievement_category(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_create_content", request)
    row = await call_sp(
        "fn_cms_upsert_achievement_category",
        "%s::UUID, %s::JSONB",
        (institute_id, json.dumps(payload)),
    )
    invalidate_domain_cache()
    return {"success": True, "data": row or {}}


@router.delete("/achievement-categories/{cat_id}")
async def delete_cms_achievement_category(
    cat_id: str,
    request: Request,
    reassign_to: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_approve_content", request)
    res = await call_sp(
        "fn_cms_delete_achievement_category",
        "%s::UUID, %s::UUID, %s",
        (institute_id, _safe_uuid(cat_id), reassign_to),
    ) or {}
    if not res.get("deleted"):
        raise HTTPException(status_code=409 if res.get("in_use") else 404, detail=res.get("error") or "Unable to delete category")
    invalidate_domain_cache()
    return {"success": True, "data": res}


@router.get("/achievement-levels")
async def list_cms_achievement_levels(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp("fn_cms_list_achievement_levels", "%s::UUID", (institute_id,))
    return {"success": True, "data": rows or []}


@router.post("/achievement-levels")
async def upsert_cms_achievement_level(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_create_content", request)
    row = await call_sp(
        "fn_cms_upsert_achievement_level",
        "%s::UUID, %s::JSONB",
        (institute_id, json.dumps(payload)),
    )
    invalidate_domain_cache()
    return {"success": True, "data": row or {}}


@router.delete("/achievement-levels/{level_id}")
async def delete_cms_achievement_level(
    level_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_approve_content", request)
    res = await call_sp("fn_cms_delete_achievement_level", "%s::UUID, %s::UUID", (institute_id, _safe_uuid(level_id)))
    invalidate_domain_cache()
    return {"success": True, "data": res or {}}


@router.get("/achievement-gallery")
async def list_cms_achievement_gallery(
    achievement_id: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    academic_session: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp(
        "fn_cms_list_achievement_gallery",
        "%s::UUID, %s::UUID, %s, %s",
        (institute_id, _safe_uuid(achievement_id), category, academic_session),
    )
    return {"success": True, "data": rows or []}


@router.post("/achievement-gallery")
async def upsert_cms_achievement_gallery_item(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_create_content", request)
    row = await call_sp(
        "fn_cms_upsert_achievement_gallery_item",
        "%s::UUID, %s::JSONB",
        (institute_id, json.dumps(payload)),
    )
    invalidate_domain_cache()
    return {"success": True, "data": row or {}}


@router.delete("/achievement-gallery/{media_id}")
async def delete_cms_achievement_gallery_item(
    media_id: str,
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_approve_content", request)
    res = await call_sp(
        "fn_cms_delete_achievement_gallery_item",
        "%s::UUID, %s::UUID",
        (institute_id, _safe_uuid(media_id)),
    )
    invalidate_domain_cache()
    return {"success": True, "data": res or {}}


@router.get("/students/search")
async def search_cms_students(
    search: Optional[str] = Query(None),
    class_name: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    rows = await call_sp(
        "fn_cms_search_students",
        "%s::UUID, %s, %s",
        (institute_id, search, class_name),
    )
    return {"success": True, "data": rows or []}


@router.get("/news-events/settings")
async def get_cms_news_events_settings(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp("fn_cms_get_news_events_settings", "%s::UUID", (institute_id,))
    return {"success": True, "data": data or {}}


@router.put("/news-events/settings")
async def save_cms_news_events_settings(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_settings", request)
    data = await call_sp(
        "fn_cms_save_news_events_settings",
        "%s::UUID, %s::UUID, %s::JSONB",
        (institute_id, _safe_uuid(user.get("id")), json.dumps(payload)),
    )
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(institute_id=institute_id)
    return {"success": True, "data": data or {}}


@router.get("/birthdays/manage")
async def get_cms_birthdays_manage(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    data = await call_sp(
        "fn_cms_manage_birthday_items",
        "%s::UUID, %s, %s::JSONB",
        (institute_id, "list", "{}"),
    )
    return {"success": True, "data": data or {}}


@router.post("/birthdays/manage")
async def action_cms_birthdays_manage(
    payload: Dict[str, Any],
    request: Request,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_create_content", request)
    action = str(payload.get("action") or "list").strip()
    data = await call_sp(
        "fn_cms_manage_birthday_items",
        "%s::UUID, %s, %s::JSONB",
        (institute_id, action, json.dumps(payload)),
    )
    invalidate_domain_cache()
    return {"success": True, "data": data or {}}


class WebsiteCachePurgeIn(BaseModel):
    host: Optional[str] = None
    purge_cloudflare: bool = True
    warm_cache: bool = True


@router.get("/cache/status")
async def get_cms_public_cache_status(
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    _require_cms_role(user)
    from app.services.seo_ssr_service import resolve_scope_hosts
    from app.services.seo_disk_cache import get_snapshot_stats
    from app.services.cloudflare_saas_service import get_cloudflare_saas_config

    hosts = await resolve_scope_hosts("institute", institute_id)
    per_host = [get_snapshot_stats(h) for h in hosts] if hosts else []
    total_files = sum(s.get("disk_snapshots_count", 0) for s in per_host)
    total_bytes = sum(s.get("disk_bytes", 0) for s in per_host)
    cf_cfg = get_cloudflare_saas_config()
    return {
        "success": True,
        "data": {
            "ttl_seconds": 86400,
            "hosts": hosts,
            "disk_snapshots_count": total_files,
            "disk_bytes": total_bytes,
            "last_purged_at": per_host[0].get("last_purged_at") if per_host else None,
            "last_warmed_at": per_host[0].get("last_warmed_at") if per_host else None,
            "cloudflare_configured": bool(cf_cfg.get("token") and cf_cfg.get("zone_id")),
        },
    }


@router.post("/cache/purge")
async def purge_cms_public_cache(
    request: Request,
    payload: Optional[WebsiteCachePurgeIn] = None,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    await _require_cms_permission(user, institute_id, "can_manage_settings", request)
    body = payload or WebsiteCachePurgeIn()
    from app.services.seo_ssr_service import purge_scope_public_cache

    result = await purge_scope_public_cache(
        "institute",
        institute_id,
        explicit_host=body.host,
        purge_cloudflare=body.purge_cloudflare,
        warm_cache=body.warm_cache,
        request=request,
    )
    return {"success": True, "data": result}
