"""
Platform Infrastructure Monitor & API Gateway Control Plane Endpoints
===================================================================
All database reads/writes execute PostgreSQL `fn_platform_*` stored procedures.
"""

from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel

from app.core.platform_security import (
    actor_partner_scope,
    record_platform_audit,
    require_platform_permission,
    require_root_platform_owner,
)
from app.platform.infra_telemetry import (
    build_infra_payload,
    control_docker_container,
    fetch_docker_container_logs,
    run_safe_infra_diagnostic,
)
from app.services.db_pool import call_sp

router = APIRouter(tags=["Platform Infra & API Gateway"])


class ApiConfigUpsertRequest(BaseModel):
    path_prefix: str
    api_name: str
    category: str = "Platform"
    version: str = "v1.0"
    is_active: bool = True


@router.get("/infra")
async def get_platform_infra_overview(
    search: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    region: Optional[str] = Query(None),
    stack: Optional[str] = Query(None),
    refresh: bool = Query(False),
    c_sort_by: Optional[str] = Query(None),
    c_sort_dir: str = Query("ASC"),
    ep_sort_by: Optional[str] = Query(None),
    ep_sort_dir: str = Query("DESC"),
    inst_sort_by: Optional[str] = Query(None),
    inst_sort_dir: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.security.read")),
):
    pid, is_root = actor_partner_scope(actor)
    return await build_infra_payload(
        search=search,
        status=status,
        region=region,
        stack=stack,
        force_refresh=refresh,
        c_sort_by=c_sort_by,
        c_sort_dir=c_sort_dir,
        ep_sort_by=ep_sort_by,
        ep_sort_dir=ep_sort_dir,
        inst_sort_by=inst_sort_by,
        inst_sort_dir=inst_sort_dir,
        partner_id=pid,
        is_root=is_root,
    )


@router.get("/infra/containers/{container_name}/logs")
async def get_platform_container_logs(
    container_name: str,
    tail: int = Query(120, ge=10, le=500),
    _: dict = Depends(require_root_platform_owner),
):
    res = await fetch_docker_container_logs(container_name, tail=tail)
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Container logs unavailable")
    return {"success": True, "data": res}


@router.post("/infra/containers/{container_name}/{action}")
async def control_platform_container(
    container_name: str,
    action: str,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await control_docker_container(container_name, action)
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Container control failed")
    await record_platform_audit(actor, f"INFRA_CONTAINER_{action.upper()}", "docker_containers", container_name, request=request)
    return {"success": True, "data": res, "message": res.get("message")}


@router.post("/infra/terminal/run")
async def run_platform_infra_terminal(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.security.read")),
):
    pid, is_root = actor_partner_scope(actor)
    cmd = str(payload.get("command") or "").strip()
    server_name = payload.get("server_name")
    res = await run_safe_infra_diagnostic(cmd, server_name=server_name, is_root=is_root, partner_id=pid)
    await record_platform_audit(actor, "INFRA_DIAGNOSTIC_RUN", "platform_infra", cmd or "unknown", request=request)
    out = res.get("output", "")
    return {"success": True, "output": out, "data": {"output": out}}


@router.post("/infra/alerts/{alert_id}/ack")
async def acknowledge_platform_infra_alert(
    alert_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.security.read")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_acknowledge_infra_alert", "%s::UUID, %s::UUID, %s::BOOLEAN", (alert_id, pid, is_root))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Alert not found"))
    await record_platform_audit(actor, "INFRA_ALERT_ACKNOWLEDGED", "infra_alerts", alert_id, request=request)
    return {"success": True, "data": res}


@router.get("/api-gateway")
async def get_platform_api_gateway_overview(
    request: Request,
    search: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(15, ge=1, le=200),
    sort_by: str = Query("requests"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    pid, is_root = actor_partner_scope(actor)
    sd = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    # Ensure newly added /api/platform prefixes are also cataloged dynamically
    discovered = set()
    for route in request.app.routes:
        path = getattr(route, "path", None)
        if path and path.startswith("/api/"):
            parts = path.split("/")
            prefix = "/".join(parts[:4]) if len(parts) >= 4 and parts[2] in ("admin", "platform", "v1") else "/".join(parts[:3])
            discovered.add(prefix)

    # First read current overview scoped to root or partner
    data = await call_sp(
        "fn_platform_get_api_gateway_overview",
        "%s, %s, %s, %s::INT, %s::INT, %s, %s, %s::UUID, %s::BOOLEAN",
        (search, category, status, page, page_size, sort_by or "requests", sd, pid, is_root),
    ) or {}
    if is_root:
        existing = {str(it.get("path_prefix") or "") for it in (data.get("items") or [])}
        missing = [p for p in sorted(discovered) if p and p.startswith("/api/platform") and p not in existing]
        if missing and page == 1 and not search and not category:
            for pref in missing[:20]:
                label = pref.replace("/api/platform/", "Platform: ").replace("/api/platform", "Platform Core").replace("-", " ").title()
                await call_sp(
                    "fn_platform_upsert_api_config",
                    "%s, %s, %s, %s, %s::BOOLEAN, %s::UUID, %s::BOOLEAN",
                    (pref, label, "Platform", "v1.0", True, None, True),
                )
            data = await call_sp(
                "fn_platform_get_api_gateway_overview",
                "%s, %s, %s, %s::INT, %s::INT, %s, %s, %s::UUID, %s::BOOLEAN",
                (search, category, status, page, page_size, sort_by or "requests", sd, pid, is_root),
            ) or {}

    return {"success": True, "data": data}


@router.post("/api-gateway/configs")
async def upsert_platform_api_config(
    body: ApiConfigUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_upsert_api_config",
        "%s, %s, %s, %s, %s::BOOLEAN, %s::UUID, %s::BOOLEAN",
        (body.path_prefix, body.api_name, body.category, body.version, body.is_active, pid, is_root),
    )
    await record_platform_audit(actor, "API_GATEWAY_UPSERTED", "api_gateway_configs", body.path_prefix, request=request)
    return {"success": True, "data": res}
