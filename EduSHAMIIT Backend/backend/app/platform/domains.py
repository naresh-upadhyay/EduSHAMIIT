"""
Platform Console Multi-Tenant Custom Domains Router (`/api/platform/domains/*`)
===============================================================================
Single centralized control plane to bind, configure, verify DNS/HTTPS, and remove
custom domains across all schools with dynamically detected hosting DNS values.
"""

from __future__ import annotations

from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel

from app.core.platform_security import (
    record_platform_audit,
    require_platform_permission,
)
from app.services.db_pool import call_sp, exec_sql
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


class ProvisionSslRequest(BaseModel):
    force: bool = False
    email: Optional[str] = None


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

    try:
        probe = await verify_domain_dns_and_tls(domain_row, hosting_info, auto_ssl=True)
        domain_row.update(probe)
    except Exception:
        pass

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


@router.post("/{domain_id}/provision-ssl")
async def provision_school_domain_ssl(
    domain_id: str,
    request: Request,
    body: Optional[ProvisionSslRequest] = None,
    actor: dict = Depends(require_platform_permission("platform.domains.manage")),
):
    """Verify DNS and automatically issue/apply a Let's Encrypt SSL certificate for a school domain."""
    existing = await call_sp("fn_platform_domains_list", "NULL, NULL, NULL", ())
    match = next((d for d in (existing or {}).get("domains", []) if str(d.get("id")) == domain_id), None)
    if not match:
        raise HTTPException(status_code=404, detail="Custom domain not found")

    if not match.get("enforce_https", True):
        await exec_sql(
            "UPDATE public.school_domains SET enforce_https = TRUE, updated_at = NOW() WHERE id = %s::UUID;",
            (domain_id,),
            fetch=False,
        )
        match = {**match, "enforce_https": True}

    invalidate_domain_cache()
    await sync_nginx_portal_map()
    hosting_info = get_dynamic_hosting_info(request)
    probe = await verify_domain_dns_and_tls(
        match,
        hosting_info,
        auto_ssl=True,
        force_ssl=bool(body and body.force),
        acme_email=(body.email if body else None),
    )
    updated = {**match, **probe}
    await record_platform_audit(
        actor,
        "SCHOOL_DOMAIN_SSL_PROVISIONED",
        "school_domains",
        domain_id,
        target_school_id=str(match.get("school_id") or "") or None,
        request=request,
        metadata={"domain": match.get("domain"), "tls_status": probe.get("tls_status"), "dns_status": probe.get("dns_status")},
    )
    return {
        "success": True,
        "data": _enrich_domain_item(updated, hosting_info),
        "hosting_info": hosting_info,
    }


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
    probe = await verify_domain_dns_and_tls(match, hosting_info, auto_ssl=True)
    await sync_nginx_portal_map()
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


class DomainBulkActionRequest(BaseModel):
    domain_ids: List[str]
    action: str  # verify | apply_ssl | enable_https | disable_https | delete


@router.post("/bulk-action")
async def bulk_action_domains(
    body: DomainBulkActionRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.domains.manage")),
):
    if not body.domain_ids:
        raise HTTPException(status_code=400, detail="Select at least one domain")
    act = (body.action or "").strip().lower()
    if act not in ("verify", "apply_ssl", "enable_https", "disable_https", "delete"):
        raise HTTPException(status_code=400, detail="Unsupported bulk domain action")

    hosting_info = get_dynamic_hosting_info(request)
    await sync_nginx_portal_map()
    all_doms = ((await call_sp("fn_platform_domains_list", "NULL, NULL, NULL", ())) or {}).get("domains", [])
    by_id = {str(d.get("id")): d for d in all_doms}
    results = []
    for did in body.domain_ids:
        if act in ("verify", "apply_ssl") and did in by_id:
            target = dict(by_id[did])
            if act == "apply_ssl" and not target.get("enforce_https", True):
                await exec_sql(
                    "UPDATE public.school_domains SET enforce_https = TRUE, updated_at = NOW() WHERE id = %s::UUID;",
                    (did,),
                    fetch=False,
                )
                target["enforce_https"] = True
            probe = await verify_domain_dns_and_tls(target, hosting_info, auto_ssl=True)
            results.append({"domain_id": did, "success": True, "dns_status": probe.get("dns_status"), "tls_status": probe.get("tls_status")})
        elif act in ("enable_https", "disable_https"):
            val = act == "enable_https"
            await exec_sql(
                "UPDATE public.school_domains SET enforce_https = %s, updated_at = NOW() WHERE id = %s::UUID;",
                (val, did),
                fetch=False,
            )
            results.append({"domain_id": did, "success": True, "enforce_https": val})
        elif act == "delete":
            res = await call_sp("fn_platform_domain_delete", "%s::UUID, %s::UUID", (did, actor["id"])) or {}
            results.append({"domain_id": did, "success": bool(res.get("success"))})

    invalidate_domain_cache()
    await sync_nginx_portal_map()
    await record_platform_audit(
        actor,
        f"SCHOOL_DOMAIN_BULK_{act.upper()}",
        "school_domains",
        None,
        request=request,
        metadata={"domain_ids": body.domain_ids, "count": len(results)},
    )
    return {"success": True, "data": {"results": results, "processed": len(results)}}
