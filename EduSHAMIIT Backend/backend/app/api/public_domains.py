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

from app.services.db_pool import call_sp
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
    from app.services.master_hub_client import public_central_auth_base_url
    central_auth_base = public_central_auth_base_url(request)
    resolved_host, source = extract_request_hostname(request, explicit_host=host)
    if not resolved_host or is_local_or_ip_host(resolved_host):
        return {
            "success": True,
            "data": {
                "is_tenant_domain": False,
                "is_platform_host": True,
                "host": resolved_host,
                "source": source,
                "central_auth_base_url": central_auth_base,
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
                "central_auth_base_url": central_auth_base,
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
                "central_auth_base_url": central_auth_base,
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
            "central_auth_base_url": central_auth_base,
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
            "city": tenant.get("city"),
            "state": tenant.get("state"),
            "country": tenant.get("country"),
            "pincode": tenant.get("pincode"),
            "phone": tenant.get("phone"),
            "institute_email": tenant.get("institute_email"),
            "subscription_status": tenant.get("subscription_status"),
            "branding": tenant.get("branding") or {},
            "system_config": tenant.get("system_config"),
        },
    }


@router.get("/modules")
async def get_public_modules_catalog(
    request: Request,
    institute_id: Optional[str] = Query(None),
    partner_id: Optional[str] = Query(None),
    host: Optional[str] = Query(None),
):
    """
    Returns dynamic DB-backed platform modules catalog + tenant-personalized branding
    and CMS `modules_config` overrides for the public View All Modules showcase (`/modules`).
    """
    from app.services.domain_service import (
        extract_request_hostname,
        is_local_or_ip_host,
        is_reserved_platform_host,
        resolve_tenant_by_host,
    )

    eff_scope = "global"
    eff_id: Optional[str] = None
    if partner_id and partner_id not in ("All Institutions", "all", "null"):
        eff_scope, eff_id = "partner", partner_id
    elif institute_id and institute_id not in ("All Institutions", "all", "null"):
        eff_scope, eff_id = "institute", institute_id
    else:
        try:
            req_host, _ = extract_request_hostname(request, explicit_host=host)
            if req_host and not is_local_or_ip_host(req_host) and not is_reserved_platform_host(req_host):
                tenant = await resolve_tenant_by_host(req_host)
                if tenant:
                    is_p = bool(tenant.get("is_partner_domain") or tenant.get("portal_type") in ("partner", "partners_console"))
                    if is_p and tenant.get("partner_id"):
                        eff_scope, eff_id = "partner", str(tenant["partner_id"])
                    elif tenant.get("institute_id"):
                        eff_scope, eff_id = "institute", str(tenant["institute_id"])
        except Exception:
            pass

    data = await call_sp("fn_public_get_modules_catalog", "%s, %s::UUID", (eff_scope, eff_id)) or {}
    return {"success": True, "data": data}


@router.get("/website-config")
async def get_public_website_config_by_host(
    request: Request,
    institute_id: Optional[str] = Query(None),
    partner_id: Optional[str] = Query(None),
    host: Optional[str] = Query(None),
):
    from app.api.system_config import get_public_system_config
    res = await get_public_system_config(
        request=request,
        institute_id=institute_id,
        partner_id=partner_id,
        host=host,
    )
    sys_data = (res or {}).get("data") or {}
    pub_web = sys_data.get("public_website") if isinstance(sys_data, dict) else None
    return {"success": True, "data": pub_web if isinstance(pub_web, dict) and pub_web else sys_data}


@router.get("/check-domain-in-use")
async def check_domain_in_use_internal(
    domain: str = Query(...),
    exclude_org_id: Optional[str] = Query(None),
    x_master_sync_secret: Optional[str] = Header(None),
):
    """
    Internal cross-stack endpoint queried by SHAMIIT Master Control Plane to verify whether a
    custom domain is already assigned to any non-deleted EduSHAMIIT institute or partner.
    """
    expected = (os.environ.get("MASTER_SYNC_SECRET") or "").strip()
    if expected and not hmac.compare_digest((x_master_sync_secret or "").strip(), expected):
        raise HTTPException(status_code=403, detail="Invalid or unconfigured sync secret")

    from app.services.db_pool import call_sp
    res = await call_sp(
        "fn_assert_edu_domain_available",
        "%s, %s::UUID",
        (domain, exclude_org_id or None),
    ) or {"available": True}
    is_avail = bool(res.get("available", True))
    return {
        "success": True,
        "in_use": not is_avail,
        "available": is_avail,
        "owner_id": res.get("conflict_id"),
        "owner_name": res.get("conflict_name"),
        "owner_kind": res.get("conflict_kind"),
        "error": res.get("error"),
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
    try:
        from app.services.seo_ssr_service import invalidate_seo_ssr_cache
        for d in (domains if isinstance(domains, list) else []):
            if isinstance(d, dict) and d.get("domain"):
                await invalidate_seo_ssr_cache(host_prefix=str(d["domain"]), purge_cloudflare=False)
    except Exception:
        pass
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
    is_deleted = bool(payload.get("deleted", False))
    status_val = str(payload.get("status") or ("archived" if is_deleted else "active")).strip().lower()
    if status_val in ("archived", "terminated"):
        is_deleted = True
    custom_dom = "" if is_deleted else normalize_hostname(payload.get("custom_domain"))
    owner_name = str(payload.get("owner_name") or company_name or "Partner Owner").strip()
    new_email = str(payload.get("owner_email") or "").strip().lower()
    old_email = str(payload.get("old_owner_email") or "").strip().lower()
    owner_password = str(payload.get("owner_password") or "").strip()
    raw_branding = dict(payload.get("branding") or {}) if isinstance(payload.get("branding"), dict) else {}
    owner_phone = str(payload.get("owner_phone") or raw_branding.get("owner_phone") or "").strip()
    support_email = str(payload.get("contact_email") or raw_branding.get("contact_email") or new_email or "").strip().lower()
    support_phone = str(payload.get("contact_phone") or owner_phone or raw_branding.get("contact_phone") or "").strip()
    address = str(payload.get("address") or raw_branding.get("address") or "").strip()
    city = str(payload.get("city") or raw_branding.get("city") or "").strip()
    state = str(payload.get("state") or raw_branding.get("state") or "").strip()
    country = str(payload.get("country") or raw_branding.get("country") or "India").strip()
    pincode = str(payload.get("pincode") or raw_branding.get("pincode") or "").strip()
    for bk, bv in (
        ("contact_email", support_email),
        ("contact_phone", support_phone),
        ("address", address),
        ("city", city),
        ("state", state),
        ("country", country),
        ("pincode", pincode),
    ):
        if bv and not raw_branding.get(bk):
            raw_branding[bk] = bv
    branding_json = json.dumps(raw_branding, default=str)

    if owner_password and len(owner_password) < 8:
        raise HTTPException(status_code=400, detail="owner_password must be at least 8 characters")

    # Tables & indexes are managed by migrations 014, 015 & 035; ensure safe columns if standalone dev DB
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
                    archived_primary_domain TEXT,
                    owner_email TEXT,
                    owner_name TEXT,
                    branding JSONB NOT NULL DEFAULT '{}'::jsonb,
                    deleted_at TIMESTAMPTZ,
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                );
                CREATE TABLE IF NOT EXISTS public.federated_partner_users (
                    platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
                    partner_id UUID NOT NULL,
                    email TEXT,
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
                    PRIMARY KEY (platform_user_id, partner_id)
                );
                CREATE INDEX IF NOT EXISTS idx_federated_partner_users_partner ON public.federated_partner_users(partner_id);
                """,
                (),
                fetch=False,
            )
    except Exception:
        pass

    if is_deleted:
        await exec_sql(
            """
            INSERT INTO public.federated_partners
                (id, company_name, partner_code, status, primary_domain, owner_email, owner_name, owner_phone, support_email, support_phone, address, city, state, country, pincode, branding, deleted_at, updated_at)
            VALUES (%s::uuid, %s, %s, 'archived', NULL, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s::jsonb, NOW(), NOW())
            ON CONFLICT (id) DO UPDATE SET
                status = 'archived',
                archived_primary_domain = COALESCE(NULLIF(TRIM(public.federated_partners.primary_domain), ''), public.federated_partners.archived_primary_domain),
                primary_domain = NULL,
                deleted_at = COALESCE(public.federated_partners.deleted_at, NOW()),
                updated_at = NOW();
            UPDATE public.platform_users
            SET status = 'suspended', updated_at = NOW()
            WHERE partner_id = %s::uuid AND COALESCE(is_platform_owner, FALSE) = FALSE;
            """,
            (
                partner_id, company_name, partner_code,
                new_email or None, owner_name, owner_phone or None,
                support_email or None, support_phone or None,
                address or None, city or None, state or None, country or 'India', pincode or None,
                branding_json, partner_id,
            ),
            fetch=False,
        )
        domains_payload = payload.get("domains")
        if isinstance(domains_payload, list):
            set_partner_manifest_cache(domains_payload)
        invalidate_domain_cache()
        nginx_synced = await sync_nginx_portal_map()
        return {
            "success": True,
            "partner_id": partner_id,
            "deleted": True,
            "status": "archived",
            "nginx_synced": nginx_synced,
        }

    # Reclaim this primary_domain from any stale OTHER partner row so domains stay strictly 1:1
    if custom_dom:
        await exec_sql(
            """
            UPDATE public.federated_partners
            SET primary_domain = NULL, updated_at = NOW()
            WHERE id <> %s::uuid
              AND LOWER(TRIM(COALESCE(primary_domain, ''))) = LOWER(%s);
            """,
            (partner_id, custom_dom),
            fetch=False,
        )

    await exec_sql(
        """
        INSERT INTO public.federated_partners
            (id, company_name, partner_code, status, primary_domain, archived_primary_domain, owner_email, owner_name, owner_phone, support_email, support_phone, address, city, state, country, pincode, branding, deleted_at, updated_at)
        VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s::jsonb, NULL, NOW())
        ON CONFLICT (id) DO UPDATE SET
            company_name = COALESCE(NULLIF(EXCLUDED.company_name, ''), public.federated_partners.company_name),
            partner_code = COALESCE(NULLIF(EXCLUDED.partner_code, ''), public.federated_partners.partner_code),
            status = COALESCE(NULLIF(EXCLUDED.status, ''), public.federated_partners.status),
            primary_domain = CASE WHEN %s = '' THEN NULL ELSE %s END,
            archived_primary_domain = COALESCE(NULLIF(%s, ''), public.federated_partners.archived_primary_domain),
            owner_email = COALESCE(NULLIF(EXCLUDED.owner_email, ''), public.federated_partners.owner_email),
            owner_name = COALESCE(NULLIF(EXCLUDED.owner_name, ''), public.federated_partners.owner_name),
            owner_phone = COALESCE(NULLIF(EXCLUDED.owner_phone, ''), public.federated_partners.owner_phone),
            support_email = COALESCE(NULLIF(EXCLUDED.support_email, ''), public.federated_partners.support_email),
            support_phone = COALESCE(NULLIF(EXCLUDED.support_phone, ''), public.federated_partners.support_phone),
            address = COALESCE(NULLIF(EXCLUDED.address, ''), public.federated_partners.address),
            city = COALESCE(NULLIF(EXCLUDED.city, ''), public.federated_partners.city),
            state = COALESCE(NULLIF(EXCLUDED.state, ''), public.federated_partners.state),
            country = COALESCE(NULLIF(EXCLUDED.country, ''), public.federated_partners.country),
            pincode = COALESCE(NULLIF(EXCLUDED.pincode, ''), public.federated_partners.pincode),
            branding = COALESCE(public.federated_partners.branding, '{}'::jsonb) || COALESCE(EXCLUDED.branding, '{}'::jsonb),
            deleted_at = NULL,
            updated_at = NOW();
        UPDATE public.platform_users pu
        SET status = CASE
                WHEN %s IN ('suspended', 'terminated', 'archived')
                 AND NOT EXISTS (
                     SELECT 1
                     FROM public.federated_partner_users fpu
                     JOIN public.federated_partners fp ON fp.id = fpu.partner_id
                     WHERE fpu.platform_user_id = pu.id
                       AND fpu.partner_id <> %s::uuid
                       AND fp.deleted_at IS NULL
                       AND LOWER(COALESCE(fp.status, 'active')) NOT IN ('suspended', 'terminated', 'archived')
                 )
                THEN 'suspended'
                WHEN %s NOT IN ('suspended', 'terminated', 'archived')
                THEN 'active'
                ELSE pu.status
            END,
            updated_at = NOW()
        WHERE pu.partner_id = %s::uuid AND COALESCE(pu.is_platform_owner, FALSE) = FALSE;
        """,
        (
            partner_id,
            company_name,
            partner_code,
            status_val,
            custom_dom or None,
            custom_dom or None,
            new_email or None,
            owner_name,
            owner_phone or None,
            support_email or None,
            support_phone or None,
            address or None,
            city or None,
            state or None,
            country or 'India',
            pincode or None,
            branding_json,
            custom_dom or "",
            custom_dom or None,
            custom_dom or "",
            status_val,
            partner_id,
            status_val,
            partner_id,
        ),
        fetch=False,
    )

    try:
        await call_sp(
            "fn_seed_partner_public_website_defaults",
            "%s::UUID, %s::JSONB",
            (
                partner_id,
                json.dumps(
                    {
                        "company_name": company_name,
                        "owner_email": new_email,
                        "contact_email": support_email,
                        "owner_phone": owner_phone,
                        "contact_phone": support_phone,
                        "address": address,
                        "city": city,
                        "state": state,
                        "country": country,
                        "pincode": pincode,
                        "branding": raw_branding,
                    },
                    default=str,
                ),
            ),
        )
    except Exception:
        pass

    domains_payload = payload.get("domains")
    if isinstance(domains_payload, list):
        set_partner_manifest_cache(domains_payload)
    invalidate_domain_cache()
    nginx_synced = await sync_nginx_portal_map()
    try:
        from app.services.seo_ssr_service import invalidate_seo_ssr_cache
        if isinstance(domains_payload, list):
            for d in domains_payload:
                if isinstance(d, dict) and d.get("domain"):
                    await invalidate_seo_ssr_cache(host_prefix=str(d["domain"]), purge_cloudflare=False)
    except Exception:
        pass

    credentials_action = "none"
    synced_user_id: Optional[str] = None
    ROOT_SYS_ADMIN_ID = "00000000-0000-0000-0000-000000000001"
    sb = get_supabase()

    if new_email and "@" in new_email:
        role_rows = await exec_sql(
            "SELECT id::text AS id FROM public.platform_roles WHERE code IN ('PARTNER_OWNER', 'PLATFORM_SUPER_ADMIN') AND is_active = TRUE ORDER BY CASE WHEN code = 'PARTNER_OWNER' THEN 0 ELSE 1 END LIMIT 1;"
        )
        owner_role_id = role_rows[0]["id"] if role_rows else None

        # 1. Check if new_email already belongs to an existing platform_user or auth.users account.
        #    Centralized identities (including global root owners and multi-org partner users)
        #    may legitimately own/belong to multiple partner organizations. Per-domain isolation
        #    is enforced at session/request time via host -> partner_id + federated_partner_users.
        existing_pu_rows = await exec_sql(
            """
            SELECT pu.id::text AS id, pu.email, pu.partner_id::text AS partner_id,
                   pu.is_platform_owner, pu.all_institutes_scope, pu.mfa_enforced
            FROM public.platform_users pu
            WHERE pu.deleted_at IS NULL AND LOWER(pu.email) = LOWER(%s)
            ORDER BY COALESCE(pu.is_platform_owner, FALSE) DESC, pu.created_at ASC
            LIMIT 1;
            """,
            (new_email,),
        )
        epu = existing_pu_rows[0] if existing_pu_rows else {}
        is_existing_root = bool(epu.get("is_platform_owner") and not epu.get("partner_id"))
        is_multi_org_existing = bool(
            epu.get("partner_id") and str(epu["partner_id"]) != str(partner_id)
        )
        existing_au_rows = await exec_sql(
            "SELECT id::text AS id FROM auth.users WHERE LOWER(email) = LOWER(%s) AND deleted_at IS NULL LIMIT 1;",
            (new_email,),
        )

        target_existing_uid = (
            str(existing_pu_rows[0]["id"])
            if existing_pu_rows
            else (str(existing_au_rows[0]["id"]) if existing_au_rows else "")
        )

        if target_existing_uid:
            synced_user_id = target_existing_uid
            # Never overwrite GoTrue metadata or password of a global root owner or
            # an existing multi-org user from another partner's sync webhook.
            if not is_existing_root and not is_multi_org_existing:
                update_attrs: Dict[str, Any] = {
                    "email": new_email,
                    "email_confirm": True,
                    "user_metadata": {"full_name": owner_name, "partner_id": partner_id, "email_verified": True},
                }
                if owner_password:
                    update_attrs["password"] = owner_password
                try:
                    await sb.auth().admin_update_user(synced_user_id, update_attrs)
                except Exception:
                    fallback_attrs = {k: v for k, v in update_attrs.items() if k != "email"}
                    if fallback_attrs:
                        try:
                            await sb.auth().admin_update_user(synced_user_id, fallback_attrs)
                        except Exception:
                            pass
                credentials_action = "linked_and_password_updated" if owner_password else "linked_existing_owner"
            else:
                credentials_action = "linked_root_owner" if is_existing_root else "linked_multi_org_owner"

            await exec_sql(
                """
                INSERT INTO public.platform_users (
                    id, email, full_name, department, designation, status,
                    is_platform_owner, all_institutes_scope, partner_id, mfa_enabled, mfa_enforced
                ) VALUES (
                    %s::uuid, %s, %s, 'Partner Operations', 'Partner Owner',
                    CASE WHEN %s IN ('suspended', 'terminated', 'archived') THEN 'suspended' ELSE 'active' END,
                    FALSE, FALSE, %s::uuid, FALSE, FALSE
                )
                ON CONFLICT (id) DO UPDATE SET
                    email = EXCLUDED.email,
                    full_name = COALESCE(NULLIF(public.platform_users.full_name, ''), NULLIF(EXCLUDED.full_name, '')),
                    status = CASE
                        WHEN COALESCE(public.platform_users.is_platform_owner, FALSE) = TRUE THEN public.platform_users.status
                        WHEN EXCLUDED.status = 'active' THEN 'active'
                        WHEN EXISTS (
                            SELECT 1
                            FROM public.federated_partner_users fpu
                            JOIN public.federated_partners fp ON fp.id = fpu.partner_id
                            WHERE fpu.platform_user_id = public.platform_users.id
                              AND fpu.partner_id <> %s::uuid
                              AND fp.deleted_at IS NULL
                              AND LOWER(COALESCE(fp.status, 'active')) NOT IN ('suspended', 'terminated', 'archived')
                        ) THEN 'active'
                        ELSE EXCLUDED.status
                    END,
                    partner_id = CASE
                        WHEN COALESCE(public.platform_users.is_platform_owner, FALSE) = TRUE AND public.platform_users.partner_id IS NULL THEN NULL
                        ELSE COALESCE(public.platform_users.partner_id, EXCLUDED.partner_id)
                    END,
                    is_platform_owner = COALESCE(public.platform_users.is_platform_owner, FALSE),
                    all_institutes_scope = COALESCE(public.platform_users.all_institutes_scope, FALSE),
                    mfa_enforced = COALESCE(public.platform_users.mfa_enforced, FALSE),
                    updated_at = NOW();
                """,
                (synced_user_id, new_email, owner_name, status_val, partner_id, partner_id),
                fetch=False,
            )
            if old_email and old_email != new_email:
                await exec_sql(
                    """
                    DELETE FROM public.federated_partner_users
                    WHERE partner_id = %s::uuid AND platform_user_id <> %s::uuid AND LOWER(email) = LOWER(%s);
                    UPDATE public.platform_users pu
                    SET status = 'suspended', updated_at = NOW()
                    WHERE pu.id <> %s::uuid
                      AND COALESCE(pu.is_platform_owner, FALSE) = FALSE
                      AND LOWER(pu.email) = LOWER(%s)
                      AND LOWER(COALESCE(pu.department, '')) = 'partner operations'
                      AND NOT EXISTS (SELECT 1 FROM public.federated_partner_users fpu WHERE fpu.platform_user_id = pu.id);
                    """,
                    (partner_id, synced_user_id, old_email, ROOT_SYS_ADMIN_ID, old_email),
                    fetch=False,
                )
            await exec_sql(
                """
                INSERT INTO public.federated_partner_users (platform_user_id, partner_id, email, updated_at)
                VALUES (%s::uuid, %s::uuid, %s, NOW())
                ON CONFLICT (platform_user_id, partner_id) DO UPDATE SET
                    email = EXCLUDED.email,
                    updated_at = NOW();
                """,
                (synced_user_id, partner_id, new_email),
                fetch=False,
            )
        else:
            # 2. new_email does not exist yet: check if THIS partner has an unshared owner user we can rename cleanly
            sole_pu_rows = await exec_sql(
                """
                SELECT pu.id::text AS id, pu.email
                FROM public.platform_users pu
                JOIN public.federated_partner_users fpu ON fpu.platform_user_id = pu.id
                WHERE fpu.partner_id = %s::uuid
                  AND pu.id <> %s::uuid
                  AND pu.deleted_at IS NULL
                  AND (SELECT COUNT(*) FROM public.federated_partner_users f2 WHERE f2.platform_user_id = pu.id) = 1
                ORDER BY (%s <> '' AND LOWER(pu.email) = LOWER(%s)) DESC, pu.created_at ASC
                LIMIT 1;
                """,
                (partner_id, ROOT_SYS_ADMIN_ID, old_email, old_email),
            )
            # Never rename an existing user's UUID/account to a different email (preserves per-identity audit trail).
            # If the old owner email is being replaced, disable the old partner-exclusive login and provision a fresh identity.
            if old_email and old_email.lower() != new_email.lower() and sole_pu_rows:
                stale_id = sole_pu_rows[0]["id"]
                if str(sole_pu_rows[0].get("email") or "").strip().lower() == old_email.lower():
                    await exec_sql(
                        """
                        UPDATE public.platform_users
                        SET status = 'disabled', updated_at = NOW()
                        WHERE id = %s::uuid AND partner_id = %s::uuid;
                        DELETE FROM public.federated_partner_users
                        WHERE platform_user_id = %s::uuid AND partner_id = %s::uuid;
                        """,
                        (stale_id, partner_id, stale_id, partner_id),
                        fetch=False,
                    )
            sole_pu = None

            if sole_pu:
                synced_user_id = str(sole_pu["id"])
                old_pu_email = str(sole_pu["email"] or "").strip().lower()
                target_email = new_email
                update_attrs = {
                    "email": target_email,
                    "email_confirm": True,
                    "user_metadata": {"full_name": owner_name, "partner_id": partner_id, "email_verified": True},
                }
                if owner_password:
                    update_attrs["password"] = owner_password
                try:
                    await sb.auth().admin_update_user(synced_user_id, update_attrs)
                except Exception:
                    target_email = old_pu_email
                    fallback_attrs = {k: v for k, v in update_attrs.items() if k != "email"}
                    if fallback_attrs:
                        await sb.auth().admin_update_user(synced_user_id, fallback_attrs)

                credentials_action = (
                    ("email_and_password_updated" if target_email != old_pu_email else "password_updated")
                    if owner_password
                    else ("email_updated" if target_email != old_pu_email else "profile_synced")
                )
                await exec_sql(
                    """
                    UPDATE public.platform_users
                    SET email = %s,
                        full_name = COALESCE(NULLIF(%s, ''), full_name),
                        status = CASE WHEN %s IN ('suspended', 'terminated') THEN 'suspended' ELSE 'active' END,
                        partner_id = %s::uuid,
                        all_institutes_scope = FALSE,
                        mfa_enforced = FALSE,
                        updated_at = NOW()
                    WHERE id = %s::uuid;
                    """,
                    (target_email, owner_name, status_val, partner_id, synced_user_id),
                    fetch=False,
                )
                await exec_sql(
                    """
                    INSERT INTO public.federated_partner_users (platform_user_id, partner_id, email, updated_at)
                    VALUES (%s::uuid, %s::uuid, %s, NOW())
                    ON CONFLICT (platform_user_id, partner_id) DO UPDATE SET
                        email = EXCLUDED.email,
                        updated_at = NOW();
                    """,
                    (synced_user_id, partner_id, target_email),
                    fetch=False,
                )
            else:
                # 3. Create brand new GoTrue & platform user cleanly for new_email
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
                        is_platform_owner, all_institutes_scope, partner_id, mfa_enabled, mfa_enforced
                    ) VALUES (
                        %s::uuid, %s, %s, 'Partner Operations', 'Partner Owner',
                        CASE WHEN %s IN ('suspended', 'terminated') THEN 'suspended' ELSE 'active' END,
                        FALSE, FALSE, %s::uuid, FALSE, FALSE
                    )
                    ON CONFLICT (id) DO UPDATE SET
                        email = EXCLUDED.email,
                        full_name = EXCLUDED.full_name,
                        status = EXCLUDED.status,
                        partner_id = EXCLUDED.partner_id,
                        all_institutes_scope = FALSE,
                        mfa_enforced = FALSE,
                        updated_at = NOW();
                    """,
                    (synced_user_id, new_email, owner_name, status_val, partner_id),
                    fetch=False,
                )
                if old_email and old_email != new_email:
                    await exec_sql(
                        """
                        DELETE FROM public.federated_partner_users
                        WHERE partner_id = %s::uuid AND LOWER(email) = LOWER(%s);
                        UPDATE public.platform_users pu
                        SET status = 'suspended', updated_at = NOW()
                        WHERE pu.id <> %s::uuid
                          AND COALESCE(pu.is_platform_owner, FALSE) = FALSE
                          AND LOWER(pu.email) = LOWER(%s)
                          AND LOWER(COALESCE(pu.department, '')) = 'partner operations'
                          AND NOT EXISTS (SELECT 1 FROM public.federated_partner_users fpu WHERE fpu.platform_user_id = pu.id);
                        """,
                        (partner_id, old_email, ROOT_SYS_ADMIN_ID, old_email),
                        fetch=False,
                    )
                await exec_sql(
                    """
                    INSERT INTO public.federated_partner_users (platform_user_id, partner_id, email, updated_at)
                    VALUES (%s::uuid, %s::uuid, %s, NOW())
                    ON CONFLICT (platform_user_id, partner_id) DO UPDATE SET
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

    private_workspace = None
    try:
        private_workspace = await call_sp(
            "fn_provision_partner_private_workspace",
            "%s::UUID",
            (partner_id,),
        )
    except Exception:
        private_workspace = None

    return {
        "success": True,
        "partner_id": partner_id,
        "custom_domain": custom_dom or None,
        "nginx_synced": nginx_synced,
        "credentials_action": credentials_action,
        "owner_user_id": synced_user_id,
        "owner_email": new_email or None,
        "private_workspace": private_workspace,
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

    # Allow explicit gateway API host only (any portal domain like edu.shamiit.com MUST match an active tenant above)
    if clean == "eduapi.shamiit.com":
        return PlainTextResponse("OK", status_code=200)

    raise HTTPException(status_code=403, detail="Unregistered TLS domain")


@router.get("/lookups/{key_code}")
async def get_public_lookup_options(key_code: str):
    """Read-only lookup values for public onboarding, contact, careers & help dropdowns."""
    allowed = {
        "COMPANY_INQUIRY_TYPE",
        "PARTNER_REGION",
        "PARTNER_TIER_MODEL",
        "INSTITUTE_BOARD",
        "INSTITUTE_TYPE",
        "BILLING_CYCLE",
        "ENQUIRY_PROJECT_TYPE",
        "ENQUIRY_TIMELINE",
        "ENQUIRY_BUDGET_RANGE",
        "BOOKING_PURPOSE_PUBLIC",
        "CHECKOUT_REGION",
        "CHECKOUT_PAYMENT_MODE",
        "BANK_NAME",
        "GENDER",
        "FAQ_CATEGORY",
        "SUPPORTED_LANGUAGE",
        "SMS_PRIORITY",
        "SMS_DIRECTION",
        "LOGICAL_OPERATOR",
        "PARSER_MATCH_FIELD",
        "PARSER_MATCH_OPERATOR",
    }
    clean_key = (key_code or "").strip().upper()
    if clean_key not in allowed:
        raise HTTPException(status_code=403, detail="Lookup key not public")
    data = await call_sp("fn_platform_get_lookups", "%s, %s::BOOLEAN, %s, %s", (clean_key, False, "sort_order", "ASC"))
    return {"success": True, "data": data or {"key_code": clean_key, "values": []}}
