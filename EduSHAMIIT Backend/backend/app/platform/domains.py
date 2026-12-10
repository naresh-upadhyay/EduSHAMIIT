"""
Platform Console Multi-Tenant Custom Domains Router (`/api/platform/domains/*`)
===============================================================================
Single centralized control plane to bind, configure, verify DNS/HTTPS, and remove
custom domains across all schools with dynamically detected hosting DNS values.
"""

from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel

from app.core.platform_security import (
    record_platform_audit,
    require_platform_permission,
)
from app.services.db_pool import call_sp
from app.services.domain_service import (
    build_dns_instructions,
    get_dynamic_hosting_info,
    invalidate_domain_cache,
    is_reserved_platform_host,
    normalize_hostname,
    sync_nginx_portal_map,
    verify_domain_dns_and_tls,
)

router = APIRouter(prefix="/domains", tags=["Platform Custom Domains"])


class DomainUpsertRequest(BaseModel):
    school_id: str
    domain: str
    portal_type: str = "admin"
    is_primary: bool = True
    enforce_https: bool = True
    is_active: bool = True


class DomainUpdateRequest(BaseModel):
    domain: Optional[str] = None
    portal_type: Optional[str] = None
    is_primary: Optional[bool] = None
    enforce_https: Optional[bool] = None
    is_active: Optional[bool] = None


def _enrich_domain_item(item: dict, hosting_info: dict) -> dict:
    dns_info = build_dns_instructions(
        item.get("domain") or "",
        hosting_info,
        item.get("verification_token") or "",
    )
    return {**item, "dns_instructions": dns_info}


@router.get("/hosting-info")
async def get_hosting_info(
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.domains.read")),
):
    """Return dynamically detected host domain, public server IPv4, and CNAME target."""
    return {"success": True, "data": get_dynamic_hosting_info(request)}


@router.get("")
async def list_all_domains(
    request: Request,
    school_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.domains.read")),
):
    """List custom domains across all schools along with dynamic DNS instructions."""
    hosting_info = get_dynamic_hosting_info(request)
    res = await call_sp(
        "fn_platform_domains_list",
        "%s::UUID, %s, %s",
        (school_id or None, search or None, status or None),
    )
    data = res or {"domains": [], "schools": [], "stats": {}}
    domains = [_enrich_domain_item(d, hosting_info) for d in (data.get("domains") or [])]
    return {
        "success": True,
        "data": {
            "hosting_info": hosting_info,
            "stats": data.get("stats") or {},
            "schools": data.get("schools") or [],
            "domains": domains,
        },
    }


@router.post("")
async def bind_school_domain(
    body: DomainUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.domains.manage")),
):
    """Bind or update a custom domain for a school and immediately return live DNS instructions."""
    clean_dom = normalize_hostname(body.domain)
    if is_reserved_platform_host(clean_dom):
        raise HTTPException(
            status_code=400,
            detail=f"Host '{clean_dom or body.domain}' is reserved for the platform gateway and cannot be bound to a single institute.",
        )

    res = await call_sp(
        "fn_platform_domain_upsert",
        "%s::UUID, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::BOOLEAN, %s::UUID, NULL",
        (
            body.school_id,
            clean_dom,
            body.portal_type,
            body.is_primary,
            body.enforce_https,
            body.is_active,
            actor["id"],
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(
            status_code=int((res or {}).get("status_code") or 400),
            detail=(res or {}).get("error", "Failed to save custom domain"),
        )

    invalidate_domain_cache()
    await sync_nginx_portal_map()
    hosting_info = get_dynamic_hosting_info(request)
    domain_row = dict(res.get("data") or {})

    # Immediately probe DNS/TLS non-blockingly so already-configured DNS goes green right away
    try:
        probe = await verify_domain_dns_and_tls(domain_row, hosting_info)
        domain_row.update(probe)
    except Exception:
        pass

    await record_platform_audit(
        actor,
        "SCHOOL_DOMAIN_BOUND",
        "school_domains",
        str(domain_row.get("id") or ""),
        target_school_id=body.school_id,
        request=request,
        metadata={"domain": clean_dom, "portal_type": body.portal_type},
    )
    return {
        "success": True,
        "data": _enrich_domain_item(domain_row, hosting_info),
        "hosting_info": hosting_info,
    }


@router.put("/{domain_id}")
async def update_school_domain(
    domain_id: str,
    body: DomainUpdateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.domains.manage")),
):
    existing = await call_sp("fn_platform_domains_list", "NULL, NULL, NULL", ())
    match = next((d for d in (existing or {}).get("domains", []) if str(d.get("id")) == domain_id), None)
    if not match:
        raise HTTPException(status_code=404, detail="Custom domain not found")

    target_domain = normalize_hostname(body.domain) if body.domain else match["domain"]
    if is_reserved_platform_host(target_domain):
        raise HTTPException(status_code=400, detail=f"Host '{target_domain}' is reserved.")

    res = await call_sp(
        "fn_platform_domain_upsert",
        "%s::UUID, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::BOOLEAN, %s::UUID, %s::UUID",
        (
            match["school_id"],
            target_domain,
            body.portal_type or match.get("portal_type") or "admin",
            body.is_primary if body.is_primary is not None else bool(match.get("is_primary", True)),
            body.enforce_https if body.enforce_https is not None else bool(match.get("enforce_https", True)),
            body.is_active if body.is_active is not None else bool(match.get("is_active", True)),
            actor["id"],
            domain_id,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(
            status_code=int((res or {}).get("status_code") or 400),
            detail=(res or {}).get("error", "Failed to update custom domain"),
        )

    invalidate_domain_cache()
    await sync_nginx_portal_map()
    hosting_info = get_dynamic_hosting_info(request)
    domain_row = dict(res.get("data") or {})

    await record_platform_audit(
        actor,
        "SCHOOL_DOMAIN_UPDATED",
        "school_domains",
        domain_id,
        target_school_id=str(match["school_id"]),
        request=request,
        metadata={"domain": target_domain},
    )
    return {"success": True, "data": _enrich_domain_item(domain_row, hosting_info)}


@router.post("/{domain_id}/verify")
async def verify_school_domain(
    domain_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.domains.read")),
):
    """Run live DNS A/CNAME/TXT check and TLS handshake verification for a domain."""
    existing = await call_sp("fn_platform_domains_list", "NULL, NULL, NULL", ())
    match = next((d for d in (existing or {}).get("domains", []) if str(d.get("id")) == domain_id), None)
    if not match:
        raise HTTPException(status_code=404, detail="Custom domain not found")

    hosting_info = get_dynamic_hosting_info(request)
    probe = await verify_domain_dns_and_tls(match, hosting_info)
    updated = {**match, **probe}
    return {
        "success": True,
        "data": _enrich_domain_item(updated, hosting_info),
        "hosting_info": hosting_info,
    }


@router.delete("/{domain_id}")
async def remove_school_domain(
    domain_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.domains.manage")),
):
    res = await call_sp(
        "fn_platform_domain_delete",
        "%s::UUID, %s::UUID",
        (domain_id, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Custom domain not found"))

    invalidate_domain_cache()
    await sync_nginx_portal_map()
    await record_platform_audit(
        actor,
        "SCHOOL_DOMAIN_DELETED",
        "school_domains",
        domain_id,
        target_school_id=str(res.get("school_id") or "") or None,
        request=request,
        metadata={"domain": res.get("domain")},
    )
    return {"success": True, "data": res}
