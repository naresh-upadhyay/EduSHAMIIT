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
import hmac
import json
import os
import secrets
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
    if not tenant:
        is_plat = is_reserved_platform_host(resolved_host)
        return {
            "success": True,
            "data": {
                "is_tenant_domain": False,
                "is_partner_domain": False,
                "is_platform_host": is_plat,
                "is_active": is_plat,
                "is_unregistered": not is_plat,
                "host": resolved_host,
                "source": source,
            },
        }
    if not is_partner_entry and is_reserved_platform_host(resolved_host):
        return {
            "success": True,
            "data": {
                "is_tenant_domain": False,
                "is_partner_domain": False,
                "is_platform_host": True,
                "is_active": True,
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


@router.post("/sync-partner-tenant")
async def sync_federated_partner_tenant(
    payload: Dict[str, Any],
    x_master_sync_secret: Optional[str] = Header(None),
):
    """
    Receives Partner Tenant, Custom Domain, and Owner Email / Credentials updates from SHAMIIT Master
    so custom Partner domains go live immediately and Partner Owner login accounts stay synchronized.
    """
    expected = (os.environ.get("MASTER_SYNC_SECRET") or "").strip()
    if not expected or not hmac.compare_digest((x_master_sync_secret or "").strip(), expected):
        raise HTTPException(status_code=403, detail="Invalid or unconfigured sync secret")

    from app.services.db_pool import exec_sql
    from app.services.supabase_client import get_supabase

    partner_id = str(payload.get("partner_id") or "").strip()
    if not partner_id:
        raise HTTPException(status_code=400, detail="partner_id is required")

    company_name = str(payload.get("company_name") or "Partner Portal").strip()
    partner_code = str(payload.get("partner_code") or "").strip()
    status_val = str(payload.get("status") or "active").strip().lower()
    custom_dom = normalize_hostname(payload.get("custom_domain"))
    owner_name = str(payload.get("owner_name") or company_name or "Partner Owner").strip()
    new_email = str(payload.get("owner_email") or "").strip().lower()
    old_email = str(payload.get("old_owner_email") or "").strip().lower()
    owner_password = str(payload.get("owner_password") or "").strip()
    branding_json = json.dumps(payload.get("branding") or {}, default=str)

    if owner_password and len(owner_password) < 8:
        raise HTTPException(status_code=400, detail="owner_password must be at least 8 characters")

    # Tables & indexes are managed by migrations 014 & 015; ensure existence only if needed on standalone dev DBs
    try:
        tbl_check = await exec_sql("SELECT to_regclass('public.federated_partners') AS fp, to_regclass('public.federated_partner_users') AS fpu;")
        if not tbl_check or not tbl_check[0].get("fp") or not tbl_check[0].get("fpu"):
            await exec_sql(
                """
                CREATE TABLE IF NOT EXISTS public.federated_partners (
                    id UUID PRIMARY KEY,
                    company_name TEXT,
                    partner_code TEXT,
                    status TEXT DEFAULT 'active',
                    primary_domain TEXT,
                    owner_email TEXT,
                    owner_name TEXT,
                    branding JSONB NOT NULL DEFAULT '{}'::jsonb,
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                );
                CREATE TABLE IF NOT EXISTS public.federated_partner_users (
                    platform_user_id UUID PRIMARY KEY REFERENCES public.platform_users(id) ON DELETE CASCADE,
                    partner_id UUID NOT NULL,
                    email TEXT,
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                );
                CREATE INDEX IF NOT EXISTS idx_federated_partner_users_partner ON public.federated_partner_users(partner_id);
                """,
                (),
                fetch=False,
            )
    except Exception:
        pass

    await exec_sql(
        """
        INSERT INTO public.federated_partners
            (id, company_name, partner_code, status, primary_domain, owner_email, owner_name, branding, updated_at)
        VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s::jsonb, NOW())
        ON CONFLICT (id) DO UPDATE SET
            company_name = COALESCE(NULLIF(EXCLUDED.company_name, ''), public.federated_partners.company_name),
            partner_code = COALESCE(NULLIF(EXCLUDED.partner_code, ''), public.federated_partners.partner_code),
            status = COALESCE(NULLIF(EXCLUDED.status, ''), public.federated_partners.status),
            primary_domain = COALESCE(NULLIF(EXCLUDED.primary_domain, ''), public.federated_partners.primary_domain),
            owner_email = COALESCE(NULLIF(EXCLUDED.owner_email, ''), public.federated_partners.owner_email),
            owner_name = COALESCE(NULLIF(EXCLUDED.owner_name, ''), public.federated_partners.owner_name),
            branding = COALESCE(EXCLUDED.branding, public.federated_partners.branding),
            updated_at = NOW();
        """,
        (partner_id, company_name, partner_code, status_val, custom_dom or None, new_email or None, owner_name, branding_json),
        fetch=False,
    )

    domains_payload = payload.get("domains")
    if isinstance(domains_payload, list):
        set_partner_manifest_cache(domains_payload)
    invalidate_domain_cache()
    nginx_synced = await sync_nginx_portal_map()

    credentials_action = "none"
    synced_user_id: Optional[str] = None
    ROOT_SYS_ADMIN_ID = "00000000-0000-0000-0000-000000000001"
    sb = get_supabase()

    if new_email and "@" in new_email:
        pu_rows = await exec_sql(
            """
            SELECT pu.id::text AS id, pu.email, fpu.partner_id::text AS partner_id
            FROM public.platform_users pu
            LEFT JOIN public.federated_partner_users fpu ON fpu.platform_user_id = pu.id
            WHERE pu.id <> %s::uuid AND pu.deleted_at IS NULL
              AND (fpu.partner_id = %s::uuid OR (%s <> '' AND LOWER(pu.email) = LOWER(%s)) OR LOWER(pu.email) = LOWER(%s))
            ORDER BY (fpu.partner_id = %s::uuid) DESC, (LOWER(pu.email) = LOWER(%s)) DESC, pu.created_at ASC
            LIMIT 1;
            """,
            (ROOT_SYS_ADMIN_ID, partner_id, old_email, old_email, new_email, partner_id, old_email),
        )
        pu = pu_rows[0] if pu_rows else None

        role_rows = await exec_sql(
            "SELECT id::text AS id FROM public.platform_roles WHERE code IN ('PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN') AND is_active = TRUE ORDER BY hierarchy_level ASC LIMIT 1;"
        )
        owner_role_id = role_rows[0]["id"] if role_rows else None

        if pu:
            synced_user_id = str(pu["id"])
            old_pu_email = str(pu["email"] or "").strip().lower()
            target_email = new_email
            update_attrs: Dict[str, Any] = {
                "email": target_email,
                "email_confirm": True,
                "user_metadata": {"full_name": owner_name, "partner_id": partner_id, "email_verified": True},
            }
            if owner_password:
                update_attrs["password"] = owner_password
            try:
                await sb.auth().admin_update_user(synced_user_id, update_attrs)
            except Exception:
                # If new_email conflicts with another auth user, keep old_pu_email and still update password/metadata
                target_email = old_pu_email
                fallback_attrs = {k: v for k, v in update_attrs.items() if k != "email"}
                if fallback_attrs:
                    await sb.auth().admin_update_user(synced_user_id, fallback_attrs)

            if owner_password:
                credentials_action = "email_and_password_updated" if target_email != old_pu_email else "password_updated"
            elif target_email != old_pu_email:
                credentials_action = "email_updated"
            else:
                credentials_action = "profile_synced"

            await exec_sql(
                """
                UPDATE public.platform_users
                SET email = %s,
                    full_name = COALESCE(NULLIF(%s, ''), full_name),
                    status = CASE WHEN %s IN ('suspended', 'terminated') THEN 'suspended' ELSE 'active' END,
                    mfa_enforced = FALSE,
                    updated_at = NOW()
                WHERE id = %s::uuid;
                """,
                (target_email, owner_name, status_val, synced_user_id),
                fetch=False,
            )
            await exec_sql(
                """
                INSERT INTO public.federated_partner_users (platform_user_id, partner_id, email, updated_at)
                VALUES (%s::uuid, %s::uuid, %s, NOW())
                ON CONFLICT (platform_user_id) DO UPDATE SET
                    partner_id = EXCLUDED.partner_id,
                    email = EXCLUDED.email,
                    updated_at = NOW();
                """,
                (synced_user_id, partner_id, target_email),
                fetch=False,
            )
        else:
            existing_au_rows = await exec_sql(
                "SELECT id::text AS id FROM auth.users WHERE LOWER(email) = LOWER(%s) AND id <> %s::uuid AND deleted_at IS NULL LIMIT 1;",
                (new_email, ROOT_SYS_ADMIN_ID),
            )
            if existing_au_rows:
                synced_user_id = str(existing_au_rows[0]["id"])
                update_attrs = {
                    "email_confirm": True,
                    "user_metadata": {"full_name": owner_name, "partner_id": partner_id, "email_verified": True},
                }
                if owner_password:
                    update_attrs["password"] = owner_password
                await sb.auth().admin_update_user(synced_user_id, update_attrs)
                credentials_action = "linked_existing_auth"
            else:
                pw_to_use = owner_password or (secrets.token_urlsafe(12) + "A1#")
                auth_resp = await sb.auth().admin_create_user(
                    {
                        "email": new_email,
                        "password": pw_to_use,
                        "user_metadata": {"full_name": owner_name, "partner_id": partner_id, "email_verified": True},
                    }
                )
                synced_user_id = str(auth_resp.user.id)
                credentials_action = "created_with_password" if owner_password else "created_with_otp_ready"

            await exec_sql(
                """
                INSERT INTO public.platform_users (
                    id, email, full_name, department, designation, status,
                    is_platform_owner, all_institutes_scope, mfa_enabled, mfa_enforced
                ) VALUES (
                    %s::uuid, %s, %s, 'Partner Operations', 'Partner Owner',
                    CASE WHEN %s IN ('suspended', 'terminated') THEN 'suspended' ELSE 'active' END,
                    FALSE, TRUE, FALSE, FALSE
                )
                ON CONFLICT (id) DO UPDATE SET
                    email = EXCLUDED.email,
                    full_name = EXCLUDED.full_name,
                    status = EXCLUDED.status,
                    mfa_enforced = FALSE,
                    updated_at = NOW();
                """,
                (synced_user_id, new_email, owner_name, status_val),
                fetch=False,
            )
            await exec_sql(
                """
                INSERT INTO public.federated_partner_users (platform_user_id, partner_id, email, updated_at)
                VALUES (%s::uuid, %s::uuid, %s, NOW())
                ON CONFLICT (platform_user_id) DO UPDATE SET
                    partner_id = EXCLUDED.partner_id,
                    email = EXCLUDED.email,
                    updated_at = NOW();
                """,
                (synced_user_id, partner_id, new_email),
                fetch=False,
            )

        if synced_user_id and owner_role_id:
            await exec_sql(
                """
                INSERT INTO public.platform_user_roles (platform_user_id, role_id, is_active)
                VALUES (%s::uuid, %s::uuid, TRUE)
                ON CONFLICT (platform_user_id, role_id) DO UPDATE SET is_active = TRUE;
                """,
                (synced_user_id, owner_role_id),
                fetch=False,
            )

    return {
        "success": True,
        "partner_id": partner_id,
        "custom_domain": custom_dom or None,
        "nginx_synced": nginx_synced,
        "credentials_action": credentials_action,
        "owner_user_id": synced_user_id,
        "owner_email": new_email or None,
    }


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
