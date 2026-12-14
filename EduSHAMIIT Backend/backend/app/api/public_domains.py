"""
Public Domain Context & Caddy On-Demand TLS Verification Endpoints
==================================================================
- GET /api/public/tenant-by-host : Returns branding/context when a request arrives
  from a registered institute custom domain (used prior to login to brand the portal
  and enforce institute-only login scope).
- GET /api/public/tls-check : Internal/edge ask endpoint for Caddy `on_demand_tls`
  to permit TLS certificate issuance ONLY for active registered institute domains and
  configured platform hosts.
"""

from __future__ import annotations

import asyncio
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Header, HTTPException, Query, Request
from fastapi.responses import PlainTextResponse

from app.services.domain_service import (
    extract_request_hostname,
    invalidate_domain_cache,
    is_local_or_ip_host,
    is_reserved_platform_host,
    normalize_hostname,
    provision_ssl_via_edge_agent_sync,
    resolve_tenant_by_host,
    set_partner_manifest_cache,
    sync_nginx_portal_map,
)

router = APIRouter(prefix="/public", tags=["Public Tenant Domains"])


@router.get("/tenant-by-host")
async def get_tenant_by_host(
    request: Request,
    host: Optional[str] = Query(None, description="Optional explicit hostname override when calling cross-origin"),
):
    resolved_host, source = extract_request_hostname(request, explicit_host=host)
    if not resolved_host or is_local_or_ip_host(resolved_host):
        return {
            "success": True,
            "data": {
                "is_tenant_domain": False,
                "is_platform_host": True,
                "host": resolved_host,
                "source": source,
            },
        }

    tenant = await resolve_tenant_by_host(resolved_host)
    is_partner_entry = bool(
        tenant and (tenant.get("is_partner_domain") or tenant.get("portal_type") in ("partner", "partners_console"))
    )
    if not tenant or (not is_partner_entry and is_reserved_platform_host(resolved_host)):
        return {
            "success": True,
            "data": {
                "is_tenant_domain": False,
                "is_platform_host": True,
                "host": resolved_host,
                "source": source,
            },
        }

    ptype = tenant.get("portal_type") or "admin"
    is_partner = bool(tenant.get("is_partner_domain") or ptype in ("partner", "partners_console"))
    return {
        "success": True,
        "data": {
            "is_tenant_domain": True,
            "is_partner_domain": is_partner,
            "is_platform_host": False,
            "host": tenant.get("domain") or resolved_host,
            "source": source,
            "domain_id": tenant.get("domain_id"),
            "portal_type": "partner" if is_partner else ptype,
            "enforce_https": bool(tenant.get("enforce_https", True)),
            "is_active": bool(tenant.get("is_active", True)),
            "dns_status": tenant.get("dns_status") or "pending",
            "tls_status": tenant.get("tls_status") or "pending",
            "partner_id": tenant.get("partner_id"),
            "partner_code": tenant.get("partner_code"),
            "company_name": tenant.get("company_name"),
            "max_institutes_quota": tenant.get("max_institutes_quota"),
            "institute_id": tenant.get("institute_id") or tenant.get("partner_id"),
            "institute_name": tenant.get("institute_name") or tenant.get("company_name"),
            "institute_code": tenant.get("institute_code") or tenant.get("partner_code"),
            "logo_url": tenant.get("logo_url"),
            "address": tenant.get("address"),
            "phone": tenant.get("phone"),
            "institute_email": tenant.get("institute_email"),
            "subscription_status": tenant.get("subscription_status"),
            "branding": tenant.get("branding") or {},
            "system_config": tenant.get("system_config"),
        },
    }


@router.post("/sync-partner-domains")
async def sync_federated_partner_domains(
    payload: Dict[str, Any],
    x_master_sync_secret: Optional[str] = Header(None),
):
    """Receives live Partner Custom Domain updates from shamiit.com & updates Nginx portal_map.conf."""
    import hmac
    import os
    expected = (os.environ.get("MASTER_SYNC_SECRET") or "").strip()
    if not expected or not hmac.compare_digest((x_master_sync_secret or "").strip(), expected):
        raise HTTPException(status_code=403, detail="Invalid or unconfigured sync secret")
    domains = payload.get("domains") or []
    if isinstance(domains, list):
        set_partner_manifest_cache(domains)
    invalidate_domain_cache()
    synced = await sync_nginx_portal_map()
    return {"success": True, "synced_count": len(domains), "nginx_synced": synced}


@router.post("/provision-domain-ssl")
async def provision_federated_domain_ssl(
    payload: Dict[str, Any],
    x_master_sync_secret: Optional[str] = Header(None),
):
    """Receives an authenticated SSL issuance request from shamiit.com and invokes the Edge Host SSL Agent."""
    import hmac
    import os
    expected = (os.environ.get("MASTER_SYNC_SECRET") or "").strip()
    if not expected or not hmac.compare_digest((x_master_sync_secret or "").strip(), expected):
        raise HTTPException(status_code=403, detail="Invalid or unconfigured sync secret")

    dom = normalize_hostname(payload.get("domain"))
    if not dom or is_local_or_ip_host(dom) or is_reserved_platform_host(dom):
        raise HTTPException(status_code=400, detail="Invalid or reserved domain hostname")

    invalidate_domain_cache()
    await sync_nginx_portal_map()
    result = await asyncio.to_thread(
        provision_ssl_via_edge_agent_sync,
        dom,
        payload.get("email"),
        bool(payload.get("force", False)),
    )
    return result


@router.get("/tls-check", response_class=PlainTextResponse)
async def caddy_tls_ask(domain: str = Query(...)):
    """
    Caddy `on_demand_tls` validation endpoint.
    Returns 200 OK if `domain` is an authorized EduSHAMIIT platform host or active institute domain,
    preventing unauthorized wildcard ACME rate-limit abuse.
    """
    clean = normalize_hostname(domain)
    if not clean or is_local_or_ip_host(clean):
        raise HTTPException(status_code=403, detail="TLS disallowed for local/IP host")

    tenant = await resolve_tenant_by_host(clean)
    if tenant and tenant.get("is_active", True) and tenant.get("enforce_https", True):
        return PlainTextResponse("OK", status_code=200)

    # Allow explicit configured platform/API hosts (but not arbitrary unregistered subdomains)
    if clean in ("edu.shamiit.com", "academic.shamiit.com", "eduapi.shamiit.com"):
        return PlainTextResponse("OK", status_code=200)

    raise HTTPException(status_code=403, detail="Unregistered TLS domain")
