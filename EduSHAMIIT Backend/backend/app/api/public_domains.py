"""
Public Domain Context & Caddy On-Demand TLS Verification Endpoints
==================================================================
- GET /api/public/tenant-by-host : Returns branding/context when a request arrives
  from a registered institute custom domain (used prior to login to brand the portal
  and enforce school-only login scope).
- GET /api/public/tls-check : Internal/edge ask endpoint for Caddy `on_demand_tls`
  to permit TLS certificate issuance ONLY for active registered school domains and
  configured platform hosts.
"""

from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, HTTPException, Query, Request
from fastapi.responses import PlainTextResponse

from app.services.domain_service import (
    extract_request_hostname,
    is_local_or_ip_host,
    is_reserved_platform_host,
    normalize_hostname,
    resolve_tenant_by_host,
)

router = APIRouter(prefix="/public", tags=["Public Tenant Domains"])


@router.get("/tenant-by-host")
async def get_tenant_by_host(
    request: Request,
    host: Optional[str] = Query(None, description="Optional explicit hostname override when calling cross-origin"),
):
    resolved_host, source = extract_request_hostname(request, explicit_host=host)
    if not resolved_host or is_local_or_ip_host(resolved_host) or is_reserved_platform_host(resolved_host):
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
    if not tenant:
        return {
            "success": True,
            "data": {
                "is_tenant_domain": False,
                "is_platform_host": True,
                "host": resolved_host,
                "source": source,
            },
        }

    return {
        "success": True,
        "data": {
            "is_tenant_domain": True,
            "is_platform_host": False,
            "host": tenant.get("domain") or resolved_host,
            "source": source,
            "domain_id": tenant.get("domain_id"),
            "portal_type": tenant.get("portal_type") or "admin",
            "enforce_https": bool(tenant.get("enforce_https", True)),
            "is_active": bool(tenant.get("is_active", True)),
            "dns_status": tenant.get("dns_status") or "pending",
            "tls_status": tenant.get("tls_status") or "pending",
            "school_id": tenant.get("school_id"),
            "school_name": tenant.get("school_name"),
            "school_code": tenant.get("school_code"),
            "logo_url": tenant.get("logo_url"),
            "address": tenant.get("address"),
            "phone": tenant.get("phone"),
            "school_email": tenant.get("school_email"),
            "subscription_status": tenant.get("subscription_status"),
            "branding": tenant.get("branding") or {},
            "system_config": tenant.get("system_config"),
        },
    }


@router.get("/tls-check", response_class=PlainTextResponse)
async def caddy_tls_ask(domain: str = Query(...)):
    """
    Caddy `on_demand_tls` validation endpoint.
    Returns 200 OK if `domain` is an authorized EduSHAMIIT platform host or active school domain,
    preventing unauthorized wildcard ACME rate-limit abuse.
    """
    clean = normalize_hostname(domain)
    if not clean or is_local_or_ip_host(clean):
        raise HTTPException(status_code=403, detail="TLS disallowed for local/IP host")

    # Always allow configured platform/API hosts & shamiit platform subdomains
    if is_reserved_platform_host(clean) or clean in ("edu.shamiit.com", "academic.shamiit.com", "eduapi.shamiit.com"):
        return PlainTextResponse("OK", status_code=200)

    tenant = await resolve_tenant_by_host(clean)
    if tenant and tenant.get("is_active", True) and tenant.get("enforce_https", True):
        return PlainTextResponse("OK", status_code=200)

    raise HTTPException(status_code=403, detail="Unregistered TLS domain")
