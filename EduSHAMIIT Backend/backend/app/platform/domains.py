"""
Platform Console Multi-Tenant Custom Domains Router (`/api/platform/domains/*`)
===============================================================================
Single centralized control plane to bind, configure, verify DNS/HTTPS, and remove
custom domains across all institutes with dynamically detected hosting DNS values.
"""

from __future__ import annotations

from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel

from app.core.platform_security import (
    actor_partner_scope,
    enforce_partner_owns_institute,
    enforce_platform_institute_scope,
    record_platform_audit,
    require_platform_permission,
)
from app.services.cloudflare_saas_service import (
    delete_custom_hostname,
    ensure_custom_hostname,
)
from app.services.db_pool import call_sp, exec_sql
from app.services.domain_service import (
    build_dns_instructions,
    fetch_partner_domains_manifest_sync,
    get_dynamic_hosting_info,
    invalidate_domain_cache,
    is_local_or_ip_host,
    is_reserved_platform_host,
    normalize_hostname,
    sync_nginx_portal_map,
    verify_domain_dns_and_tls,
)

router = APIRouter(prefix="/domains", tags=["Platform Custom Domains"])


def validate_institute_custom_domain(raw_domain: Optional[str]) -> str:
    """Normalize and validate that a domain is assignable to an institute (not reserved or active on a Partner Portal)."""
    clean_dom = normalize_hostname(raw_domain)
    if not clean_dom:
        return ""
    if is_local_or_ip_host(clean_dom) or is_reserved_platform_host(clean_dom):
        raise HTTPException(
            status_code=400,
            detail=f"Host '{clean_dom}' is reserved for the platform gateway and cannot be bound to a single institute.",
        )
    partner_domains = {
        normalize_hostname(item.get("domain"))
        for item in fetch_partner_domains_manifest_sync(force=True)
        if item.get("domain")
        and bool(item.get("is_active", True))
        and str(item.get("status") or "active").strip().lower()
        not in ("terminated", "cancelled", "archived", "suspended")
    }
    if clean_dom in partner_domains:
        raise HTTPException(
            status_code=409,
            detail=f"Domain '{clean_dom}' is already active as a Partner Portal. Choose a distinct domain for this institute.",
        )
    return clean_dom


async def validate_institute_custom_domain_strict(
    raw_domain: Optional[str],
    exclude_org_id: Optional[str] = None,
) -> str:
    """
    Strictly enforce 1:1 domain exclusivity across BOTH EduSHAMIIT Institutes AND Master Control Plane Partners/Orgs.
    Allows binding ONLY if unclaimed or previously held only by a deleted/archived entity.
    """
    clean_dom = validate_institute_custom_domain(raw_domain)
    if not clean_dom:
        return ""

    local_chk = await call_sp(
        "fn_assert_edu_domain_available",
        "%s, %s::UUID",
        (clean_dom, exclude_org_id or None),
    ) or {"available": True}
    if not local_chk.get("available", True):
        raise HTTPException(
            status_code=409,
            detail=local_chk.get("error") or f"Domain '{clean_dom}' is already assigned to another organization.",
        )

    import os as _os
    if _os.environ.get("TESTING") != "1":
        from app.services.master_hub_client import master_hub_base_url, master_sync_secret
        import httpx as _httpx

        base = master_hub_base_url()
        secret = master_sync_secret()
        if base and secret:
            params = {"domain": clean_dom}
            if exclude_org_id:
                params["exclude_org_id"] = str(exclude_org_id)
            try:
                async with _httpx.AsyncClient(timeout=2.5) as client:
                    r = await client.get(
                        f"{base}/api/internal/identity/domain-check",
                        params=params,
                        headers={"X-Master-Sync-Secret": secret},
                    )
                if r.status_code == 200:
                    payload = r.json()
                    if payload.get("available") is False:
                        raise HTTPException(
                            status_code=409,
                            detail=payload.get("error")
                            or f"Domain '{clean_dom}' is already assigned to another organization on SHAMIIT Cloud.",
                        )
            except HTTPException:
                raise
            except Exception:
                pass
    return clean_dom


class DomainUpsertRequest(BaseModel):
    institute_id: str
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
    institute_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.domains.read")),
):
    """List custom domains across all institutes along with dynamic DNS instructions."""
    hosting_info = get_dynamic_hosting_info(request)
    pid, is_root = actor_partner_scope(actor)
    if institute_id:
        await enforce_partner_owns_institute(actor, institute_id)
    res = await call_sp(
        "fn_platform_domains_list",
        "%s::UUID, %s, %s, %s::UUID, %s::BOOLEAN",
        (institute_id or None, search or None, status or None, pid, is_root),
    )
    data = res or {"domains": [], "institutes": [], "stats": {}}
    domains = [_enrich_domain_item(d, hosting_info) for d in (data.get("domains") or [])]
    return {
        "success": True,
        "data": {
            "hosting_info": hosting_info,
            "stats": data.get("stats") or {},
            "institutes": data.get("institutes") or [],
            "domains": domains,
        },
    }


@router.post("")
async def bind_institute_domain(
    body: DomainUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.domains.manage")),
):
    """Bind or update a custom domain for an institute and immediately return live DNS instructions."""
    await enforce_partner_owns_institute(actor, body.institute_id)
    clean_dom = await validate_institute_custom_domain_strict(body.domain, exclude_org_id=body.institute_id)
    if not clean_dom:
        raise HTTPException(status_code=400, detail="Enter a valid domain hostname.")

    res = await call_sp(
        "fn_platform_domain_upsert",
        "%s::UUID, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::BOOLEAN, %s::UUID, NULL",
        (
            body.institute_id,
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
    try:
        from app.services.seo_ssr_service import invalidate_seo_ssr_cache
        await invalidate_seo_ssr_cache(host_prefix=clean_dom, purge_cloudflare=True)
    except Exception:
        pass
    hosting_info = get_dynamic_hosting_info(request)
    domain_row = dict(res.get("data") or {})

    cf_saas_info: dict = {}
    try:
        cf_saas_info = await ensure_custom_hostname(clean_dom)
    except Exception:
        pass

    # Immediately probe DNS/TLS and auto-issue SSL so already-configured DNS goes live right away
    try:
        probe = await verify_domain_dns_and_tls(
            domain_row,
            hosting_info,
            auto_ssl=bool(domain_row.get("enforce_https", True)),
        )
        domain_row.update(probe)
    except Exception:
        pass
    if cf_saas_info.get("configured"):
        domain_row["cloudflare_saas"] = cf_saas_info

    await record_platform_audit(
        actor,
        "INSTITUTE_DOMAIN_BOUND",
        "institute_domains",
        str(domain_row.get("id") or ""),
        target_institute_id=body.institute_id,
        request=request,
        metadata={"domain": clean_dom, "portal_type": body.portal_type},
    )
    try:
        from app.services.master_hub_client import schedule_master_sync
        schedule_master_sync(
            domains=[{
                "org_id": str(body.institute_id),
                "domain": clean_dom,
                "portal_type": body.portal_type or "admin",
                "app_code": "edushamiit_partners" if body.portal_type == "partners" else "edushamiit_admin",
                "is_primary": bool(domain_row.get("is_primary", True)),
                "is_active": bool(domain_row.get("is_active", True)),
                "enforce_https": bool(domain_row.get("enforce_https", True)),
                "dns_status": str(domain_row.get("dns_status") or "pending"),
                "tls_status": str(domain_row.get("tls_status") or "pending"),
            }]
        )
    except Exception:
        pass
    return {
        "success": True,
        "data": _enrich_domain_item(domain_row, hosting_info),
        "hosting_info": hosting_info,
    }


@router.put("/{domain_id}")
async def update_institute_domain(
    domain_id: str,
    body: DomainUpdateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.domains.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    existing = await call_sp("fn_platform_domains_list", "NULL, NULL, NULL, %s::UUID, %s::BOOLEAN", (pid, is_root))
    match = next((d for d in (existing or {}).get("domains", []) if str(d.get("id")) == domain_id), None)
    if not match:
        raise HTTPException(status_code=404, detail="Custom domain not found")

    await enforce_partner_owns_institute(actor, str(match["institute_id"]))
    old_domain = normalize_hostname(match.get("domain"))
    target_domain = (
        await validate_institute_custom_domain_strict(body.domain, exclude_org_id=str(match["institute_id"]))
        if body.domain
        else old_domain
    )
    if not target_domain:
        raise HTTPException(status_code=400, detail="Enter a valid domain hostname.")

    res = await call_sp(
        "fn_platform_domain_upsert",
        "%s::UUID, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::BOOLEAN, %s::UUID, %s::UUID",
        (
            match["institute_id"],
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
    try:
        from app.services.seo_ssr_service import invalidate_seo_ssr_cache
        if old_domain and old_domain != target_domain:
            await invalidate_seo_ssr_cache(host_prefix=old_domain, purge_cloudflare=True)
        await invalidate_seo_ssr_cache(host_prefix=target_domain, purge_cloudflare=True)
    except Exception:
        pass
    hosting_info = get_dynamic_hosting_info(request)
    domain_row = dict(res.get("data") or {})

    cf_saas_info: dict = {}
    try:
        if old_domain and target_domain and old_domain != target_domain:
            await delete_custom_hostname(old_domain)
        cf_saas_info = await ensure_custom_hostname(target_domain)
    except Exception:
        pass

    try:
        probe = await verify_domain_dns_and_tls(
            domain_row,
            hosting_info,
            auto_ssl=bool(domain_row.get("enforce_https", True)),
        )
        domain_row.update(probe)
    except Exception:
        pass
    if cf_saas_info.get("configured"):
        domain_row["cloudflare_saas"] = cf_saas_info

    await record_platform_audit(
        actor,
        "INSTITUTE_DOMAIN_UPDATED",
        "institute_domains",
        domain_id,
        target_institute_id=str(match["institute_id"]),
        request=request,
        metadata={"domain": target_domain},
    )
    try:
        from app.services.master_hub_client import schedule_master_sync
        schedule_master_sync(
            domains=[{
                "org_id": str(match["institute_id"]),
                "domain": target_domain,
                "portal_type": str(domain_row.get("portal_type") or "admin"),
                "app_code": "edushamiit_partners" if domain_row.get("portal_type") == "partners" else "edushamiit_admin",
                "is_primary": bool(domain_row.get("is_primary", True)),
                "is_active": bool(domain_row.get("is_active", True)),
                "enforce_https": bool(domain_row.get("enforce_https", True)),
                "dns_status": str(domain_row.get("dns_status") or "pending"),
                "tls_status": str(domain_row.get("tls_status") or "pending"),
            }]
        )
    except Exception:
        pass
    return {"success": True, "data": _enrich_domain_item(domain_row, hosting_info)}


@router.post("/{domain_id}/provision-ssl")
async def provision_institute_domain_ssl(
    domain_id: str,
    request: Request,
    body: Optional[ProvisionSslRequest] = None,
    actor: dict = Depends(require_platform_permission("platform.domains.manage")),
):
    """Verify DNS and automatically issue/apply a Let's Encrypt SSL certificate for an institute domain."""
    pid, is_root = actor_partner_scope(actor)
    existing = await call_sp("fn_platform_domains_list", "NULL, NULL, NULL, %s::UUID, %s::BOOLEAN", (pid, is_root))
    match = next((d for d in (existing or {}).get("domains", []) if str(d.get("id")) == domain_id), None)
    if not match:
        raise HTTPException(status_code=404, detail="Custom domain not found")
    await enforce_partner_owns_institute(actor, str(match["institute_id"]))

    if not match.get("enforce_https", True):
        await exec_sql(
            "UPDATE public.institute_domains SET enforce_https = TRUE, updated_at = NOW() WHERE id = %s::UUID;",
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
        "INSTITUTE_DOMAIN_SSL_PROVISIONED",
        "institute_domains",
        domain_id,
        target_institute_id=str(match.get("institute_id") or "") or None,
        request=request,
        metadata={"domain": match.get("domain"), "tls_status": probe.get("tls_status"), "dns_status": probe.get("dns_status")},
    )
    return {
        "success": True,
        "data": _enrich_domain_item(updated, hosting_info),
        "hosting_info": hosting_info,
    }


@router.post("/{domain_id}/verify")
async def verify_institute_domain(
    domain_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.domains.read")),
):
    """Run live DNS A/CNAME/TXT check and TLS handshake verification for a domain."""
    pid, is_root = actor_partner_scope(actor)
    existing = await call_sp("fn_platform_domains_list", "NULL, NULL, NULL, %s::UUID, %s::BOOLEAN", (pid, is_root))
    match = next((d for d in (existing or {}).get("domains", []) if str(d.get("id")) == domain_id), None)
    if not match:
        raise HTTPException(status_code=404, detail="Custom domain not found")
    await enforce_partner_owns_institute(actor, str(match["institute_id"]))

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
async def remove_institute_domain(
    domain_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.domains.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    existing = await call_sp("fn_platform_domains_list", "NULL, NULL, NULL, %s::UUID, %s::BOOLEAN", (pid, is_root))
    match = next((d for d in (existing or {}).get("domains", []) if str(d.get("id")) == domain_id), None)
    if not match:
        raise HTTPException(status_code=404, detail="Custom domain not found")
    await enforce_partner_owns_institute(actor, str(match["institute_id"]))
    res = await call_sp(
        "fn_platform_domain_delete",
        "%s::UUID, %s::UUID",
        (domain_id, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Custom domain not found"))

    invalidate_domain_cache()
    await sync_nginx_portal_map()
    if res.get("domain"):
        try:
            from app.services.seo_ssr_service import invalidate_seo_ssr_cache
            await invalidate_seo_ssr_cache(host_prefix=str(res["domain"]), purge_cloudflare=True)
        except Exception:
            pass
        try:
            await delete_custom_hostname(str(res["domain"]))
        except Exception:
            pass
    await record_platform_audit(
        actor,
        "INSTITUTE_DOMAIN_DELETED",
        "institute_domains",
        domain_id,
        target_institute_id=str(res.get("institute_id") or "") or None,
        request=request,
        metadata={"domain": res.get("domain")},
    )
    try:
        from app.services.master_hub_client import schedule_master_sync
        if res.get("domain"):
            schedule_master_sync(deleted_domains=[str(res["domain"])])
    except Exception:
        pass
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
    pid, is_root = actor_partner_scope(actor)
    all_doms = ((await call_sp("fn_platform_domains_list", "NULL, NULL, NULL, %s::UUID, %s::BOOLEAN", (pid, is_root))) or {}).get("domains", [])
    by_id = {str(d.get("id")): d for d in all_doms}
    results = []
    if act in ("enable_https", "disable_https"):
        val = act == "enable_https"
        owned_ids = []
        for did in body.domain_ids:
            if did not in by_id:
                results.append({"domain_id": did, "success": False, "error": "Domain not found in your organization"})
                continue
            await enforce_partner_owns_institute(actor, str(by_id[did]["institute_id"]))
            owned_ids.append(did)
            results.append({"domain_id": did, "success": True, "enforce_https": val})
        if owned_ids:
            await call_sp("fn_platform_bulk_set_domains_https", "%s::UUID[], %s::BOOLEAN", (owned_ids, val))
    else:
        for did in body.domain_ids:
            if did not in by_id:
                results.append({"domain_id": did, "success": False, "error": "Domain not found in your organization"})
                continue
            await enforce_partner_owns_institute(actor, str(by_id[did]["institute_id"]))
            if act in ("verify", "apply_ssl") and did in by_id:
                target = dict(by_id[did])
                if act == "apply_ssl" and not target.get("enforce_https", True):
                    await call_sp("fn_platform_bulk_set_domains_https", "%s::UUID[], %s::BOOLEAN", ([did], True))
                    target["enforce_https"] = True
                probe = await verify_domain_dns_and_tls(target, hosting_info, auto_ssl=True)
                results.append({"domain_id": did, "success": True, "dns_status": probe.get("dns_status"), "tls_status": probe.get("tls_status")})
            elif act == "delete":
                res = await call_sp("fn_platform_domain_delete", "%s::UUID, %s::UUID", (did, actor["id"])) or {}
                if res.get("success") and res.get("domain"):
                    try:
                        await delete_custom_hostname(str(res["domain"]))
                    except Exception:
                        pass
                results.append({"domain_id": did, "success": bool(res.get("success"))})

    invalidate_domain_cache()
    await sync_nginx_portal_map()
    await record_platform_audit(
        actor,
        f"INSTITUTE_DOMAIN_BULK_{act.upper()}",
        "institute_domains",
        None,
        request=request,
        metadata={"domain_ids": body.domain_ids, "count": len(results)},
    )
    return {"success": True, "data": {"results": results, "processed": len(results)}}
