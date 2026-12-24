"""
Partner & Platform Global Command Search Endpoint (`/api/platform/global-search`)
=================================================================================
Powers the top-header global search & command palette via PostgreSQL stored
function `fn_platform_global_search`, strictly isolated by caller partner_id,
institute scopes, and RBAC permissions.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends, Query

from app.core.platform_security import get_platform_user, has_platform_permission
from app.services.db_pool import call_sp

router = APIRouter(tags=["Platform Global Search"])


@router.get("/global-search")
async def platform_global_search(
    q: str = Query("", max_length=120),
    limit: int = Query(5, ge=1, le=12),
    actor: dict = Depends(get_platform_user),
):
    query_text = (q or "").strip()
    if len(query_text) < 2:
        return {"success": True, "data": {"query": query_text, "items": [], "total": 0}}

    partner_id = actor.get("partner_id")
    is_root = bool(actor.get("is_root_platform_owner")) or (
        bool(actor.get("is_platform_owner")) and not partner_id
    )
    all_scope = is_root or (bool(actor.get("all_institutes_scope")) and not partner_id)
    scoped_ids = list(actor.get("scoped_institute_ids") or [])
    res = await call_sp(
        "fn_platform_global_search",
        "%s, %s::INT, %s::UUID[], %s::BOOLEAN, %s::UUID",
        (query_text, limit, scoped_ids or None, all_scope, str(partner_id) if partner_id else None),
    )
    raw_items = (res or {}).get("items") if isinstance(res, dict) else []
    if not isinstance(raw_items, list):
        raw_items = []

    visible = []
    for it in raw_items:
        if not isinstance(it, dict):
            continue
        perm = it.get("permission")
        if perm and not has_platform_permission(actor, str(perm)):
            continue
        visible.append(it)

    return {
        "success": True,
        "data": {
            "query": query_text,
            "items": visible,
            "total": len(visible),
        },
    }
