"""
Platform Owner Workspace Endpoints
==================================
Dedicated SP-driven endpoints for Platform Profile & Appearance Preferences,
Work Management, Encrypted Vault Secrets, Calendar, Announcements,
Direct Messaging, and Platform AI Assistant.
"""

from __future__ import annotations

import json
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel

from app.config import settings
from app.core.platform_security import (
    actor_partner_scope,
    get_platform_user,
    record_platform_audit,
    require_platform_permission,
    require_root_platform_owner,
)
from app.services.db_pool import call_sp

router = APIRouter(tags=["Platform Workspace"])


def _vault_enc_key() -> str:
    return (settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET or "edushamiit_platform_vault_key")[:64]


def _normalize_vault_type(raw: Optional[str]) -> str:
    val = str(raw or "api_key").strip().lower()
    type_map = {
        "api key": "api_key",
        "api_key": "api_key",
        "database": "database",
        "db_credential": "database",
        "connection string": "database",
        "webhook": "webhook",
        "webhook_secret": "webhook",
        "url": "webhook",
        "oauth": "oauth",
        "oauth_token": "oauth",
        "token": "oauth",
        "smtp": "smtp",
        "smtp_password": "smtp",
        "email": "smtp",
        "encryption": "encryption",
        "private key": "encryption",
        "key / secret": "encryption",
        "password": "encryption",
        "certificate": "certificate",
        "config": "other",
        "json": "other",
        "username / pass": "other",
        "other": "other",
    }
    norm = type_map.get(val, val.replace(" ", "_"))
    return norm if norm in {"api_key", "database", "webhook", "oauth", "smtp", "encryption", "certificate", "other"} else "other"


def _normalize_vault_env(raw: Optional[str]) -> str:
    val = str(raw or "production").strip().lower()
    return val if val in {"production", "staging", "development", "sandbox"} else "production"


# ---- Schemas ----
class PlatformProfileUpdateRequest(BaseModel):
    full_name: Optional[str] = None
    phone: Optional[str] = None
    department: Optional[str] = None
    designation: Optional[str] = None
    bio: Optional[str] = None
    timezone: Optional[str] = None
    language: Optional[str] = None
    preferred_theme: Optional[str] = None
    preferred_primary_color: Optional[str] = None
    preferred_zoom_scale: Optional[float] = None
    preferred_hide_horizontal_scrollbar: Optional[bool] = None


class WorkItemUpsertRequest(BaseModel):
    item_id: Optional[str] = None
    title: str
    description: Optional[str] = None
    item_type: str = "task"
    status: str = "todo"
    priority: str = "medium"
    assignee_id: Optional[str] = None
    target_institute_id: Optional[str] = None
    due_date: Optional[str] = None
    story_points: int = 2


class VaultSecretUpsertRequest(BaseModel):
    secret_name: str
    secret_value: Optional[str] = None
    secret_path: str = "platform/prod"
    secret_type: str = "api_key"
    environment: str = "production"
    description: Optional[str] = None


class CalendarEventUpsertRequest(BaseModel):
    title: str
    description: Optional[str] = None
    event_type: str = "operations"
    status: str = "scheduled"
    start_at: str
    end_at: str
    all_day: bool = False
    target_institute_id: Optional[str] = None
    location: Optional[str] = None
    meeting_url: Optional[str] = None
    color_hex: str = "#10B981"


class AnnouncementUpsertRequest(BaseModel):
    title: str
    body: str
    category: str = "platform_update"
    priority: str = "normal"
    status: str = "published"
    target_scope: str = "all_institutes"
    target_institute_ids: List[str] = []
    scheduled_at: Optional[str] = None
    expires_at: Optional[str] = None


class MessageThreadCreateRequest(BaseModel):
    participant_ids: List[str]
    title: Optional[str] = None
    initial_message: Optional[str] = None


class MessageSendRequest(BaseModel):
    content: str


class AiChatSendRequest(BaseModel):
    conversation_id: Optional[str] = None
    message: str
    title: Optional[str] = None


# ============================================================================
# PROFILE & APPEARANCE PREFERENCES
# ============================================================================
@router.put("/profile")
async def update_my_platform_profile(
    body: PlatformProfileUpdateRequest,
    request: Request,
    actor: dict = Depends(get_platform_user),
):
    zoom_val = None
    if body.preferred_zoom_scale is not None:
        try:
            zoom_val = round(min(1.50, max(0.50, float(body.preferred_zoom_scale))), 2)
        except (TypeError, ValueError):
            raise HTTPException(status_code=400, detail="Invalid preferred_zoom_scale")
    res = await call_sp(
        "fn_platform_update_profile",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s::NUMERIC, %s::BOOLEAN",
        (
            actor["id"],
            body.full_name,
            body.phone,
            body.department,
            body.designation,
            body.bio,
            body.timezone,
            body.language,
            body.preferred_theme,
            body.preferred_primary_color,
            zoom_val,
            body.preferred_hide_horizontal_scrollbar,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Profile update failed"))
    await record_platform_audit(actor, "PLATFORM_PROFILE_UPDATED", "platform_users", actor["id"], request=request)
    return {"success": True, "data": res.get("identity")}


# ============================================================================
# WORK MANAGEMENT
# ============================================================================
@router.get("/work")
async def list_platform_work(
    search: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    item_type: Optional[str] = Query(None),
    assignee_id: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(25, ge=1, le=200),
    sort_by: str = Query("updated_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read", "platform.work.read")),
):
    pid, is_root = actor_partner_scope(actor)
    sd = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    data = await call_sp(
        "fn_platform_list_work_items",
        "%s, %s, %s, %s, %s::UUID, %s::INT, %s::INT, %s, %s, %s::UUID, %s::BOOLEAN",
        (search, status, priority, item_type, assignee_id, page, page_size, sort_by or "updated_at", sd, pid, is_root),
    )
    return {"success": True, "data": data or {"items": [], "total": 0, "page": page, "page_size": page_size}}


@router.post("/work")
async def create_platform_work_item(
    body: WorkItemUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_upsert_work_item",
        "%s::UUID, %s, %s, %s, %s, %s, %s::UUID, %s::UUID, %s::TIMESTAMPTZ, %s::INT, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            body.item_id,
            body.title,
            body.description,
            body.item_type,
            body.status,
            body.priority,
            body.assignee_id,
            body.target_institute_id,
            body.due_date,
            body.story_points,
            actor["id"],
            pid,
            is_root,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to save work item"))
    await record_platform_audit(actor, "WORK_ITEM_CREATED", "platform_work_items", str(res.get("id")), request=request)
    return {"success": True, "data": res}


@router.put("/work/{item_id}")
async def update_platform_work_item(
    item_id: str,
    body: WorkItemUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.work.screen.main.update", "platform.work.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_upsert_work_item",
        "%s::UUID, %s, %s, %s, %s, %s, %s::UUID, %s::UUID, %s::TIMESTAMPTZ, %s::INT, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            item_id,
            body.title,
            body.description,
            body.item_type,
            body.status,
            body.priority,
            body.assignee_id,
            body.target_institute_id,
            body.due_date,
            body.story_points,
            actor["id"],
            pid,
            is_root,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to update work item"))
    await record_platform_audit(actor, "WORK_ITEM_UPDATED", "platform_work_items", item_id, request=request)
    return {"success": True, "data": res}


@router.delete("/work/{item_id}")
async def delete_platform_work_item(
    item_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete", "platform.work.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_delete_work_item", "%s::UUID, %s::UUID, %s::BOOLEAN", (item_id, pid, is_root))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Work item not found"))
    await record_platform_audit(actor, "WORK_ITEM_DELETED", "platform_work_items", item_id, request=request)
    return {"success": True, "data": res}


# ============================================================================
# ENCRYPTED VAULT SECRETS
# ============================================================================
@router.get("/vault/ai-providers")
async def get_platform_vault_ai_providers(
    actor: dict = Depends(require_platform_permission("platform.vault.read")),
):
    """Return masked status of tenant-scoped AI provider credentials (Grok, Gemini, Groq, OpenAI, OpenRouter, Cloudflare)."""
    pid, is_root = actor_partner_scope(actor)
    items = await call_sp(
        "fn_platform_get_ai_provider_catalog",
        "%s::UUID, %s::BOOLEAN, %s::UUID",
        (pid, is_root, actor["id"]),
    )
    return {"success": True, "data": items if isinstance(items, list) else []}


@router.get("/vault/secrets")
async def list_platform_vault_secrets(
    search: Optional[str] = Query(None),
    secret_type: Optional[str] = Query(None),
    environment: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=200),
    sort_by: str = Query("updated_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.vault.read")),
):
    pid, is_root = actor_partner_scope(actor)
    sd = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    data = await call_sp(
        "fn_platform_list_vault_secrets",
        "%s, %s, %s, %s, %s::INT, %s::INT, %s, %s, %s::UUID, %s::BOOLEAN",
        (search, secret_type, environment, status, page, page_size, sort_by or "updated_at", sd, pid, is_root),
    )
    return {"success": True, "data": data or {"items": [], "total": 0, "page": page, "page_size": page_size}}


@router.post("/vault/secrets")
async def create_platform_vault_secret(
    body: VaultSecretUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.vault.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_upsert_vault_secret",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            None,
            body.secret_name,
            body.secret_value,
            body.secret_path,
            _normalize_vault_type(body.secret_type),
            _normalize_vault_env(body.environment),
            body.description,
            _vault_enc_key(),
            actor["id"],
            pid,
            is_root,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to store vault secret"))
    await record_platform_audit(actor, "VAULT_SECRET_CREATED", "platform_vault_secrets", str(res.get("id")), request=request)
    from app.services.supabase_client import invalidate_vault_secret_cache, sync_vault_secrets_to_environ
    invalidate_vault_secret_cache()
    if is_root:
        await sync_vault_secrets_to_environ()
    return {"success": True, "data": res}


@router.put("/vault/secrets/{secret_id}")
async def rotate_platform_vault_secret(
    secret_id: str,
    body: VaultSecretUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.vault.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_upsert_vault_secret",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            secret_id,
            body.secret_name,
            body.secret_value,
            body.secret_path,
            _normalize_vault_type(body.secret_type),
            _normalize_vault_env(body.environment),
            body.description,
            _vault_enc_key(),
            actor["id"],
            pid,
            is_root,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to rotate secret"))
    await record_platform_audit(actor, "VAULT_SECRET_UPDATED", "platform_vault_secrets", secret_id, request=request)
    from app.services.supabase_client import invalidate_vault_secret_cache, sync_vault_secrets_to_environ
    invalidate_vault_secret_cache()
    if is_root:
        await sync_vault_secrets_to_environ()
    return {"success": True, "data": res}


@router.get("/vault/secrets/{secret_id}/reveal")
async def reveal_platform_vault_secret(
    secret_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.vault.read")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_reveal_vault_secret",
        "%s::UUID, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (secret_id, _vault_enc_key(), actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Secret not found"))
    await record_platform_audit(actor, "VAULT_SECRET_REVEALED", "platform_vault_secrets", secret_id, request=request)
    return {"success": True, "data": res}


@router.delete("/vault/secrets/{secret_id}")
async def delete_platform_vault_secret(
    secret_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.vault.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_delete_vault_secret", "%s::UUID, %s::UUID, %s::BOOLEAN", (secret_id, pid, is_root))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Secret not found"))
    await record_platform_audit(actor, "VAULT_SECRET_DELETED", "platform_vault_secrets", secret_id, request=request)
    from app.services.supabase_client import invalidate_vault_secret_cache, sync_vault_secrets_to_environ
    invalidate_vault_secret_cache()
    if is_root:
        await sync_vault_secrets_to_environ()
    return {"success": True, "data": res}


# ============================================================================
# PLATFORM CALENDAR
# ============================================================================
@router.get("/calendar")
async def list_platform_calendar_events(
    start_at: Optional[str] = Query(None),
    end_at: Optional[str] = Query(None),
    event_type: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    sort_by: str = Query("start_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("ASC"),
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read", "platform.calendar.read")),
):
    pid, is_root = actor_partner_scope(actor)
    sd = "DESC" if (sort_dir or sort_order or "ASC").upper() == "DESC" else "ASC"
    items = await call_sp(
        "fn_platform_list_calendar_events",
        "%s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s, %s, %s, %s, %s::UUID, %s::BOOLEAN",
        (start_at, end_at, event_type, search, sort_by or "start_at", sd, pid, is_root),
    )
    return {"success": True, "data": items if isinstance(items, list) else []}


@router.post("/calendar")
async def create_platform_calendar_event(
    body: CalendarEventUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.create", "platform.calendar.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_upsert_calendar_event",
        "%s::UUID, %s, %s, %s, %s, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s::BOOLEAN, %s::UUID, %s, %s, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            None,
            body.title,
            body.description,
            body.event_type,
            body.status,
            body.start_at,
            body.end_at,
            body.all_day,
            body.target_institute_id,
            body.location,
            body.meeting_url,
            body.color_hex,
            actor["id"],
            pid,
            is_root,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to save event"))
    await record_platform_audit(actor, "CALENDAR_EVENT_CREATED", "platform_calendar_events", str(res.get("id")), request=request)
    return {"success": True, "data": res}


@router.get("/calendar/{event_id}")
async def get_platform_calendar_event(
    event_id: str,
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read", "platform.calendar.read")),
):
    from app.platform.compat import compat_cal_get_schedule
    return await compat_cal_get_schedule(event_id, actor=actor)


@router.put("/calendar/{event_id}")
async def update_platform_calendar_event(
    event_id: str,
    body: CalendarEventUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.update", "platform.calendar.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_upsert_calendar_event",
        "%s::UUID, %s, %s, %s, %s, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s::BOOLEAN, %s::UUID, %s, %s, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            event_id,
            body.title,
            body.description,
            body.event_type,
            body.status,
            body.start_at,
            body.end_at,
            body.all_day,
            body.target_institute_id,
            body.location,
            body.meeting_url,
            body.color_hex,
            actor["id"],
            pid,
            is_root,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to update event"))
    await record_platform_audit(actor, "CALENDAR_EVENT_UPDATED", "platform_calendar_events", event_id, request=request)
    return {"success": True, "data": res}


@router.delete("/calendar/{event_id}")
async def delete_platform_calendar_event(
    event_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.delete", "platform.calendar.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_delete_calendar_event", "%s::UUID, %s::UUID, %s::BOOLEAN", (event_id, pid, is_root))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Event not found"))
    await record_platform_audit(actor, "CALENDAR_EVENT_DELETED", "platform_calendar_events", event_id, request=request)
    return {"success": True, "data": res}


# ============================================================================
# PLATFORM ANNOUNCEMENTS
# ============================================================================
@router.get("/announcements")
async def list_platform_announcements(
    search: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=200),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.announcements.screen.main.view", "platform.announcements.screen.main.read", "platform.notifications.read")),
):
    pid, is_root = actor_partner_scope(actor)
    sd = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    data = await call_sp(
        "fn_platform_list_announcements",
        "%s, %s, %s, %s, %s::INT, %s::INT, %s, %s, %s::UUID, %s::BOOLEAN",
        (search, category, priority, status, page, page_size, sort_by or "created_at", sd, pid, is_root),
    )
    return {"success": True, "data": data or {"items": [], "total": 0, "page": page, "page_size": page_size}}


@router.post("/announcements")
async def create_platform_announcement(
    body: AnnouncementUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.announcements.screen.main.create", "platform.notifications.manage")),
):
    pid, _is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_upsert_announcement",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s::UUID[], %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s::UUID, %s::UUID",
        (
            None,
            body.title,
            body.body,
            body.category,
            body.priority,
            body.status,
            body.target_scope,
            body.target_institute_ids,
            body.scheduled_at,
            body.expires_at,
            actor["id"],
            pid,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to publish announcement"))
    await record_platform_audit(actor, "ANNOUNCEMENT_CREATED", "platform_announcements", str(res.get("id")), request=request)
    try:
        if str(body.status or "").lower() in ("published", "active", "live"):
            from app.services.notification_hub import emit_notification
            ann_id = str(res.get("id") or "") or None
            await emit_notification(
                title=f"Announcement: {body.title}",
                message=(body.body or body.title)[:280],
                notif_type="announcement",
                category="Announcement",
                priority=(body.priority or "normal").lower(),
                reference_id=ann_id,
                reference_type="platform_announcement",
                action_url="/platform/announcements",
                portal_scope="platform",
                actor_id=str(actor.get("id") or "") or None,
                actor_name=actor.get("full_name") or actor.get("email"),
                partner_id=str(pid) if pid else None,
                dedupe_key=f"plat_ann:{ann_id}" if ann_id else None,
            )
    except Exception:
        pass
    return {"success": True, "data": res}


@router.put("/announcements/{ann_id}")
async def update_platform_announcement(
    ann_id: str,
    body: AnnouncementUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.announcements.screen.main.update", "platform.notifications.manage")),
):
    pid, _is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_upsert_announcement",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s::UUID[], %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s::UUID, %s::UUID",
        (
            ann_id,
            body.title,
            body.body,
            body.category,
            body.priority,
            body.status,
            body.target_scope,
            body.target_institute_ids,
            body.scheduled_at,
            body.expires_at,
            actor["id"],
            pid,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to update announcement"))
    await record_platform_audit(actor, "ANNOUNCEMENT_UPDATED", "platform_announcements", ann_id, request=request)
    return {"success": True, "data": res}


@router.delete("/announcements/{ann_id}")
async def delete_platform_announcement(
    ann_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.announcements.screen.main.delete", "platform.notifications.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    if not is_root:
        from app.services.db_pool import exec_sql
        chk = await exec_sql("SELECT partner_id::text FROM public.platform_announcements WHERE id = %s::uuid LIMIT 1;", (ann_id,))
        if not chk or str(chk[0].get("partner_id") or "").lower() != str(pid or "").lower():
            raise HTTPException(status_code=404, detail="Announcement not found")
    res = await call_sp("fn_platform_delete_announcement", "%s::UUID", (ann_id,))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Announcement not found"))
    await record_platform_audit(actor, "ANNOUNCEMENT_DELETED", "platform_announcements", ann_id, request=request)
    return {"success": True, "data": res}


# ============================================================================
# PLATFORM DIRECT MESSAGING
# ============================================================================
@router.get("/messages/threads")
async def list_platform_message_threads(actor: dict = Depends(require_platform_permission("platform.messages.screen.main.view", "platform.messages.read"))):
    threads = await call_sp("fn_platform_list_message_threads", "%s::UUID", (actor["id"],))
    return {"success": True, "data": threads if isinstance(threads, list) else []}


@router.post("/messages/threads")
async def create_platform_message_thread(
    body: MessageThreadCreateRequest,
    actor: dict = Depends(require_platform_permission("platform.messages.screen.main.create", "platform.messages.read")),
):
    res = await call_sp(
        "fn_platform_create_message_thread",
        "%s::UUID, %s::UUID[], %s, %s",
        (actor["id"], body.participant_ids, body.title, body.initial_message),
    )
    return {"success": True, "data": res}


@router.get("/messages/threads/{thread_id}")
async def get_platform_thread_messages(thread_id: str, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.view", "platform.messages.read"))):
    res = await call_sp("fn_platform_get_thread_messages", "%s::UUID, %s::UUID", (thread_id, actor["id"]))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=403, detail=(res or {}).get("error", "Access denied"))
    return {"success": True, "data": res.get("messages") or []}


@router.post("/messages/threads/{thread_id}/send")
async def send_platform_thread_message(
    thread_id: str,
    body: MessageSendRequest,
    actor: dict = Depends(require_platform_permission("platform.messages.screen.main.create", "platform.messages.read")),
):
    if not body.content.strip():
        raise HTTPException(status_code=400, detail="Message content cannot be empty")
    res = await call_sp("fn_platform_send_message", "%s::UUID, %s::UUID, %s", (thread_id, actor["id"], body.content))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=403, detail=(res or {}).get("error", "Failed to send message"))
    return {"success": True, "data": res}


# ============================================================================
# PLATFORM AI INTELLIGENCE CHAT
# ============================================================================
@router.get("/ai-chat/conversations")
async def list_platform_ai_conversations(actor: dict = Depends(require_platform_permission("platform.ai.screen.main.view", "platform.ai.screen.main.read", "platform.ai.use"))):
    items = await call_sp("fn_platform_list_ai_conversations", "%s::UUID", (actor["id"],))
    return {"success": True, "data": items if isinstance(items, list) else []}


@router.get("/ai-chat/conversations/{conversation_id}")
async def get_platform_ai_messages(conversation_id: str, actor: dict = Depends(require_platform_permission("platform.ai.screen.main.view", "platform.ai.screen.main.read", "platform.ai.use"))):
    res = await call_sp("fn_platform_get_ai_messages", "%s::UUID, %s::UUID", (conversation_id, actor["id"]))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Conversation not found"))
    return {"success": True, "data": res.get("messages") or []}


@router.delete("/ai-chat/conversations/{conversation_id}")
async def delete_platform_ai_conversation(conversation_id: str, actor: dict = Depends(require_platform_permission("platform.ai.screen.main.delete", "platform.ai.use"))):
    res = await call_sp("fn_platform_delete_ai_conversation", "%s::UUID, %s::UUID", (conversation_id, actor["id"]))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Conversation not found"))
    return {"success": True, "data": res}


@router.post("/ai-chat/send")
async def send_platform_ai_message(body: AiChatSendRequest, actor: dict = Depends(require_platform_permission("platform.ai.screen.main.create", "platform.ai.use"))):
    prompt = body.message.strip()
    if not prompt:
        raise HTTPException(status_code=400, detail="Message cannot be empty")

    from app.services.platform_ai_tools import (
        actor_has_any_permission,
        run_platform_ai_chat,
    )

    pid, is_root = actor_partner_scope(actor)
    history: List[Dict[str, str]] = []
    if body.conversation_id:
        prev = await call_sp("fn_platform_get_ai_messages", "%s::UUID, %s::UUID", (body.conversation_id, actor["id"]))
        if isinstance(prev, dict) and prev.get("success"):
            for m in (prev.get("messages") or [])[-12:]:
                history.append({"role": str(m.get("role") or "user"), "content": str(m.get("content") or "")})

    ai_result = await run_platform_ai_chat(actor=actor, prompt=prompt, history=history)
    reply_text = ai_result.get("reply") or "Unable to generate a response."

    kpis: Dict[str, Any] = ai_result.get("telemetry") or {}
    if not kpis and actor_has_any_permission(actor, ("platform.dashboard.read", "platform.analytics.read")):
        summary = await call_sp(
            "fn_platform_get_dashboard_summary",
            "%s::INT, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s, %s, %s::UUID, %s::BOOLEAN",
            (30, None, None, "students", "DESC", pid, is_root),
        ) or {}
        kpis = summary.get("kpis") or {}

    saved = await call_sp(
        "fn_platform_save_ai_turn",
        "%s::UUID, %s::UUID, %s, %s, %s, %s::JSONB",
        (
            body.conversation_id,
            actor["id"],
            body.title,
            prompt,
            reply_text,
            json.dumps({
                "kpis": kpis,
                "provider": ai_result.get("provider"),
                "model": ai_result.get("model"),
                "tools_used": ai_result.get("tools_used") or [],
            }),
        ),
    )
    if not isinstance(saved, dict) or not saved.get("success"):
        raise HTTPException(status_code=400, detail=(saved or {}).get("error", "Failed to save conversation"))

    return {
        "success": True,
        "data": {
            "conversation_id": saved.get("conversation_id"),
            "reply": reply_text,
            "provider": ai_result.get("provider"),
            "model": ai_result.get("model"),
            "tools_used": ai_result.get("tools_used") or [],
            "granted_tools": ai_result.get("granted_tools") or [],
            "telemetry": kpis,
        },
    }
