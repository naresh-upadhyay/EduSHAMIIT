"""
Partner & Platform Public Website CMS Endpoints
===============================================
Provides strictly tenant-isolated endpoints for customizing every section of the
public portal (Home, Hero, Trusted Logos, Stats, Modules, Benefits, Testimonials,
CTA Banner, FAQ, Help Center, User Guides, Privacy Policy, Terms & Conditions,
Contact Desk, Get Started, Careers, Footer, Login Screen Branding).

- Partners (`actor_partner_scope` -> `partner_id`): may view, edit, upload media,
  and reset their own `partner` website OR any `institute` they own.
- Global Root Platform Owners: may view, edit, upload media, and reset
  `global`, `partner`, or `institute` public websites.
"""

from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, Optional

import httpx
from fastapi import APIRouter, Depends, File, HTTPException, Query, Request, UploadFile
from pydantic import BaseModel

from app.config import settings
from app.core.platform_security import (
    actor_partner_scope,
    enforce_partner_owns_institute,
    record_platform_audit,
    require_platform_permission,
)
from app.middleware.auth import get_public_supabase_url
from app.services.db_pool import call_sp, exec_sql
from app.services.domain_service import invalidate_domain_cache
from app.services.seo_ssr_service import invalidate_seo_ssr_cache, purge_scope_public_cache, resolve_scope_hosts

router = APIRouter(prefix="/website", tags=["Platform Public Website CMS"])


def _safe_uuid_str(val: Optional[str]) -> Optional[str]:
    if not val:
        return None
    s = str(val).strip()
    if not s or s.lower() in ("none", "null", "undefined", "all", "all institutions"):
        return None
    try:
        return str(uuid.UUID(s))
    except Exception:
        return None


async def _resolve_allowed_scope(
    actor: Dict[str, Any],
    scope_type: Optional[str],
    scope_id: Optional[str],
) -> tuple[str, Optional[str]]:
    pid, is_root = actor_partner_scope(actor)
    norm_scope = (scope_type or "").strip().lower()
    clean_sid = _safe_uuid_str(scope_id)

    if scope_id and clean_sid is None and norm_scope in ("partner", "institute"):
        raise HTTPException(status_code=400, detail="Invalid scope_id UUID")

    if pid and not is_root:
        if not norm_scope or norm_scope == "partner":
            if clean_sid and clean_sid.lower() != pid.lower():
                raise HTTPException(
                    status_code=403,
                    detail="Access denied: You can only customize your own partner website.",
                )
            return "partner", pid
        if norm_scope == "institute":
            if not clean_sid:
                raise HTTPException(status_code=400, detail="scope_id is required for institute scope")
            await enforce_partner_owns_institute(actor, clean_sid)
            return "institute", clean_sid
        raise HTTPException(
            status_code=403,
            detail="Access denied: Partners cannot modify global or external portal websites.",
        )

    if not is_root:
        # Non-root platform staff without partner_id: allow institute only if scoped, reject global
        if norm_scope == "institute" and clean_sid:
            await enforce_partner_owns_institute(actor, clean_sid)
            return "institute", clean_sid
        raise HTTPException(status_code=403, detail="Platform configuration permission required")

    # Root Platform Owner
    if not norm_scope:
        norm_scope = "global"
    if norm_scope not in ("global", "partner", "institute"):
        raise HTTPException(status_code=400, detail="scope_type must be global, partner, or institute")
    if norm_scope == "global":
        return "global", None
    if not clean_sid:
        raise HTTPException(status_code=400, detail=f"scope_id is required for scope_type={norm_scope}")
    return norm_scope, clean_sid


@router.get("/config")
async def get_platform_public_website_config(
    scope_type: Optional[str] = Query(None),
    scope_id: Optional[str] = Query(None),
    actor: dict = Depends(
        require_platform_permission(
            "platform.website.screen.main.view",
            "platform.website.read",
            "platform.configuration.read",
        )
    ),
):
    eff_scope, eff_id = await _resolve_allowed_scope(actor, scope_type, scope_id)
    data = await call_sp("fn_get_public_website_config", "%s, %s::UUID", (eff_scope, eff_id))
    return {"success": True, "data": data or {}}


@router.put("/config")
async def save_platform_public_website_config(
    payload: Dict[str, Any],
    request: Request,
    scope_type: Optional[str] = Query(None),
    scope_id: Optional[str] = Query(None),
    actor: dict = Depends(
        require_platform_permission(
            "platform.website.screen.main.update",
            "platform.website.manage",
            "platform.configuration.manage",
        )
    ),
):
    req_scope = scope_type or payload.get("scope_type")
    req_sid = scope_id or payload.get("scope_id")
    eff_scope, eff_id = await _resolve_allowed_scope(actor, req_scope, req_sid)

    clean_payload = dict(payload or {})
    clean_payload.pop("scope_type", None)
    clean_payload.pop("scope_id", None)

    res = await call_sp(
        "fn_upsert_public_website_config",
        "%s, %s::UUID, %s::JSONB, %s::UUID",
        (eff_scope, eff_id, json.dumps(clean_payload), actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error") or "Failed to save website configuration")

    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(
        institute_id=eff_id if eff_scope == "institute" else None,
        purge_cloudflare=True,
    )
    await record_platform_audit(
        actor,
        "PUBLIC_WEBSITE_UPDATED",
        "public_website_configs",
        f"{eff_scope}:{eff_id or 'global'}",
        target_institute_id=eff_id if eff_scope == "institute" else None,
        request=request,
        metadata={"scope_type": eff_scope, "scope_id": eff_id},
    )
    return {"success": True, "data": res.get("data") or {}}


@router.post("/reset")
async def reset_platform_public_website_config(
    request: Request,
    scope_type: Optional[str] = Query(None),
    scope_id: Optional[str] = Query(None),
    actor: dict = Depends(
        require_platform_permission(
            "platform.website.screen.main.update",
            "platform.website.manage",
            "platform.configuration.manage",
        )
    ),
):
    eff_scope, eff_id = await _resolve_allowed_scope(actor, scope_type, scope_id)
    if eff_scope == "global":
        raise HTTPException(status_code=400, detail="Global default website config cannot be deleted; edit fields instead.")

    await exec_sql(
        "DELETE FROM public.public_website_configs WHERE scope_type = %s AND scope_id = %s::UUID;",
        (eff_scope, eff_id),
        fetch=False,
    )
    invalidate_domain_cache()
    await invalidate_seo_ssr_cache(
        institute_id=eff_id if eff_scope == "institute" else None,
        purge_cloudflare=True,
    )
    fresh = await call_sp("fn_get_public_website_config", "%s, %s::UUID", (eff_scope, eff_id))
    await record_platform_audit(
        actor,
        "PUBLIC_WEBSITE_RESET",
        "public_website_configs",
        f"{eff_scope}:{eff_id}",
        target_institute_id=eff_id if eff_scope == "institute" else None,
        request=request,
    )
    return {"success": True, "data": fresh or {}}


@router.post("/upload")
async def upload_platform_website_asset(
    file: UploadFile = File(...),
    asset_type: str = Query("logo"),
    scope_type: Optional[str] = Query(None),
    scope_id: Optional[str] = Query(None),
    actor: dict = Depends(
        require_platform_permission(
            "platform.website.screen.main.update",
            "platform.website.screen.main.create",
            "platform.website.manage",
            "platform.configuration.manage",
        )
    ),
):
    eff_scope, eff_id = await _resolve_allowed_scope(actor, scope_type, scope_id)
    fname = (file.filename or "asset.png").lower()
    content_type = (file.content_type or "application/octet-stream").lower()

    ext_map = {
        "image/jpeg": "jpg",
        "image/jpg": "jpg",
        "image/png": "png",
        "image/webp": "webp",
        "image/gif": "gif",
        "image/svg+xml": "svg",
    }
    if content_type not in ext_map:
        if fname.endswith(".png"):
            content_type = "image/png"
        elif fname.endswith(".webp"):
            content_type = "image/webp"
        elif fname.endswith(".svg"):
            content_type = "image/svg+xml"
        elif fname.endswith(".gif"):
            content_type = "image/gif"
        elif fname.endswith((".jpg", ".jpeg")):
            content_type = "image/jpeg"
        else:
            raise HTTPException(status_code=400, detail="Unsupported image format. Upload PNG, JPG, WEBP, GIF, or SVG.")

    file_bytes = await file.read()
    if not file_bytes:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(file_bytes) > 5 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="Image exceeds 5 MB limit")

    safe_kind = "".join(c for c in asset_type if c.isalnum() or c in ("_", "-"))[:32] or "asset"
    ext = ext_map[content_type]
    ts = int(datetime.now(timezone.utc).timestamp())
    scope_dir = f"{eff_scope}_{eff_id or 'global'}"
    storage_path = f"public_website/{scope_dir}/{safe_kind}_{ts}.{ext}"

    supabase_url = settings.SUPABASE_URL.rstrip("/")
    storage_url = f"{supabase_url}/storage/v1/object/avatars/{storage_path}"
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": content_type,
        "x-upsert": "true",
    }
    async with httpx.AsyncClient(timeout=20.0) as client:
        up = await client.post(storage_url, headers=headers, content=file_bytes)
        if up.status_code not in (200, 201):
            raise HTTPException(status_code=500, detail=f"Storage upload failed: {up.text}")

    public_url_base = get_public_supabase_url(supabase_url)
    public_url = f"{public_url_base}/storage/v1/object/public/avatars/{storage_path}?t={ts}"
    return {"success": True, "data": {"url": public_url}}


class PlatformWebsiteCachePurgeIn(BaseModel):
    host: Optional[str] = None
    purge_cloudflare: bool = True
    warm_cache: bool = True


@router.get("/cache/status")
async def get_platform_website_cache_status(
    scope_type: Optional[str] = Query(None),
    scope_id: Optional[str] = Query(None),
    actor: dict = Depends(
        require_platform_permission(
            "platform.website.screen.main.view",
            "platform.website.read",
            "platform.configuration.read",
        )
    ),
):
    eff_scope, eff_id = await _resolve_allowed_scope(actor, scope_type, scope_id)
    from app.services.seo_disk_cache import get_snapshot_stats
    from app.services.cloudflare_saas_service import get_cloudflare_saas_config

    hosts = await resolve_scope_hosts(eff_scope, eff_id)
    cf_cfg = get_cloudflare_saas_config()
    if eff_scope == "global":
        stats = get_snapshot_stats()
        stats["hosts"] = hosts or stats.get("cached_hosts", [])
    else:
        per_host = [get_snapshot_stats(h) for h in hosts] if hosts else []
        stats = {
            "ttl_seconds": 86400,
            "hosts": hosts,
            "disk_snapshots_count": sum(s.get("disk_snapshots_count", 0) for s in per_host),
            "disk_bytes": sum(s.get("disk_bytes", 0) for s in per_host),
            "last_purged_at": per_host[0].get("last_purged_at") if per_host else None,
            "last_warmed_at": per_host[0].get("last_warmed_at") if per_host else None,
        }
    stats["cloudflare_configured"] = bool(cf_cfg.get("token") and cf_cfg.get("zone_id"))
    return {"success": True, "data": stats}


@router.post("/cache/purge")
async def purge_platform_website_cache(
    request: Request,
    payload: Optional[PlatformWebsiteCachePurgeIn] = None,
    scope_type: Optional[str] = Query(None),
    scope_id: Optional[str] = Query(None),
    actor: dict = Depends(
        require_platform_permission(
            "platform.website.screen.main.update",
            "platform.website.manage",
            "platform.configuration.manage",
        )
    ),
):
    eff_scope, eff_id = await _resolve_allowed_scope(actor, scope_type, scope_id)
    body = payload or PlatformWebsiteCachePurgeIn()
    result = await purge_scope_public_cache(
        eff_scope,
        eff_id,
        explicit_host=body.host,
        purge_cloudflare=body.purge_cloudflare,
        warm_cache=body.warm_cache,
        request=request,
    )
    await record_platform_audit(
        actor,
        "PUBLIC_WEBSITE_CACHE_PURGED",
        "public_website_configs",
        f"{eff_scope}:{eff_id or 'global'}",
        target_institute_id=eff_id if eff_scope == "institute" else None,
        request=request,
        metadata={"scope_type": eff_scope, "scope_id": eff_id, "hosts": result.get("hosts", [])},
    )
    return {"success": True, "data": result}
