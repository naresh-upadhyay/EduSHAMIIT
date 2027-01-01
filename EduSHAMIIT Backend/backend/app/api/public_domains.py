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

    if owner_password and len(owner_password) < 8:
        raise HTTPException(status_code=400, detail="owner_password must be at least 8 characters")

    sync_sp_payload = {
        "partner_id": partner_id,
        "company_name": company_name,
        "partner_code": partner_code,
        "deleted": is_deleted,
        "status": status_val,
        "custom_domain": custom_dom,
        "owner_email": new_email,
        "owner_name": owner_name,
        "owner_phone": owner_phone,
        "support_email": support_email,
        "support_phone": support_phone,
        "address": address,
        "city": city,
        "state": state,
        "country": country,
        "pincode": pincode,
        "branding": raw_branding,
        "max_institutes_quota": payload.get("max_institutes_quota"),
        "max_students_quota": payload.get("max_students_quota"),
        "plan_code": payload.get("plan_code"),
    }
    sync_state = await call_sp("fn_sync_partner_tenant_state", "%s::JSONB", (json.dumps(sync_sp_payload, default=str),))
    if not isinstance(sync_state, dict) or not sync_state.get("success"):
        raise HTTPException(status_code=400, detail=(sync_state or {}).get("error", "Partner state sync failed"))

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

    if is_deleted:
        return {
            "success": True,
            "partner_id": partner_id,
            "deleted": True,
            "status": "archived",
            "nginx_synced": nginx_synced,
        }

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


async def _resolve_partner_id_from_request(request: Request, partner_id: Optional[str] = None, host: Optional[str] = None) -> Optional[str]:
    if partner_id and str(partner_id).strip() not in ("", "null", "all", "All Institutions"):
        return str(partner_id).strip()
    try:
        req_host, _ = extract_request_hostname(request, explicit_host=host)
        if req_host and not is_local_or_ip_host(req_host) and not is_reserved_platform_host(req_host):
            tenant = await resolve_tenant_by_host(req_host)
            if isinstance(tenant, dict) and tenant.get("partner_id"):
                return str(tenant["partner_id"])
    except Exception:
        pass
    return None


@router.get("/plans")
async def list_public_onboarding_plans(
    request: Request,
    partner_id: Optional[str] = Query(None),
    host: Optional[str] = Query(None),
):
    eff_pid = await _resolve_partner_id_from_request(request, partner_id=partner_id, host=host)
    plans = await call_sp("fn_public_list_onboarding_plans", "%s::UUID", (eff_pid,))
    return {"success": True, "data": {"plans": plans if isinstance(plans, list) else [], "partner_id": eff_pid}}


@router.get("/institutes/check-availability")
async def public_check_institute_availability(
    request: Request,
    name: Optional[str] = Query(None),
    admin_email: Optional[str] = Query(None),
    subdomain: Optional[str] = Query(None),
    partner_id: Optional[str] = Query(None),
    host: Optional[str] = Query(None),
):
    eff_pid = await _resolve_partner_id_from_request(request, partner_id=partner_id, host=host)
    data = await call_sp(
        "fn_public_institute_check_onboarding_availability",
        "%s, %s, %s, %s::UUID",
        (name, admin_email, subdomain, eff_pid),
    ) or {"success": True, "name_available": True, "email_available": True, "domain_available": True}
    return {"success": True, "data": data}


def _hash_public_onboarding_otp(email: str, otp: str) -> str:
    import hashlib
    from app.config import settings
    salt = settings.JWT_SECRET or "edushamiit_onb_otp"
    raw = f"pub_onb:{salt}:{email.strip().lower()}:{otp.strip()}".encode("utf-8")
    return hashlib.sha256(raw).hexdigest()


@router.post("/institutes/send-otp")
async def public_send_onboarding_otp(payload: Dict[str, Any], request: Request):
    from app.api.contact import _check_rate_limit
    from app.services.email_service import get_email_service
    ip = request.client.host if request.client else "unknown"
    await _check_rate_limit(f"pub_onb_otp:{ip}", limit=8, window_seconds=300)

    email = str(payload.get("email") or "").strip().lower()
    if not email or "@" not in email or "." not in email:
        raise HTTPException(status_code=400, detail="Valid administrator email is required")
    eff_pid = await _resolve_partner_id_from_request(request, partner_id=payload.get("partner_id"), host=payload.get("host"))

    otp_code = f"{secrets.randbelow(900000) + 100000}"
    otp_hash = _hash_public_onboarding_otp(email, otp_code)
    res = await call_sp(
        "fn_public_onboarding_otp_send",
        "%s, %s::UUID, %s, %s::INT",
        (email, eff_pid, otp_hash, 10),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error", "OTP dispatch blocked"))

    email_sent = False
    try:
        svc = get_email_service()
        email_sent = bool(await asyncio.to_thread(
            svc.send_email,
            to_email=email,
            subject="Your EduSHAMIIT Onboarding Verification OTP",
            html_content=(
                f"<p>Use verification OTP <strong>{otp_code}</strong> to verify your administrator email for institute onboarding.</p>"
                "<p>This code expires in 10 minutes.</p>"
            ),
        ))
    except Exception:
        email_sent = False
    return {
        "success": True,
        "message": "Verification OTP sent to your email.",
        "data": {"challenge_id": res.get("challenge_id"), "email": email, "email_sent": email_sent},
    }


@router.post("/institutes/verify-otp")
async def public_verify_onboarding_otp(payload: Dict[str, Any], request: Request):
    email = str(payload.get("email") or "").strip().lower()
    otp_code = str(payload.get("otp_code") or payload.get("otp") or "").strip()
    if not email or not otp_code:
        raise HTTPException(status_code=400, detail="Email and 6-digit OTP code are required")
    eff_pid = await _resolve_partner_id_from_request(request, partner_id=payload.get("partner_id"), host=payload.get("host"))
    otp_hash = _hash_public_onboarding_otp(email, otp_code)
    ver_tok = secrets.token_urlsafe(24)
    res = await call_sp(
        "fn_public_onboarding_otp_verify",
        "%s, %s, %s::UUID, %s",
        (email, otp_hash, eff_pid, ver_tok),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error", "Invalid OTP code"))
    return {"success": True, "data": res}


@router.post("/coupons/validate")
async def public_validate_onboarding_coupon(payload: Dict[str, Any], request: Request):
    code = str(payload.get("coupon_code") or payload.get("code") or "").strip().upper()
    plan_code = str(payload.get("plan_code") or "").strip()
    email = str(payload.get("email") or "").strip().lower() or None
    subtotal = float(payload.get("subtotal") or 0)
    eff_pid = await _resolve_partner_id_from_request(request, partner_id=payload.get("partner_id"), host=payload.get("host"))
    res = await call_sp(
        "fn_public_validate_coupon",
        "%s, %s, %s::NUMERIC, %s::UUID, %s",
        (code, plan_code or None, subtotal, eff_pid, email),
    )
    if not isinstance(res, dict) or not res.get("valid"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Invalid coupon code"))
    return {"success": True, "data": res}


@router.post("/institutes/onboard")
async def public_self_onboard_institute(
    payload: Dict[str, Any],
    request: Request,
):
    """Public partner-branded / direct institute self-onboarding powered by PostgreSQL SPs."""
    from app.api.contact import _check_rate_limit
    from app.services.db_pool import exec_sql
    from app.services.supabase_client import get_supabase
    from app.services.email_service import get_email_service

    ip = request.client.host if request.client else "unknown"
    await _check_rate_limit(f"pub_onb:{ip}", limit=12, window_seconds=300)

    admin_email = str(payload.get("email") or payload.get("admin_email") or "").strip().lower()
    password = str(payload.get("password") or "")
    inst_name = str(payload.get("institute_name") or payload.get("name") or "").strip()
    full_name = str(payload.get("full_name") or payload.get("admin_name") or "Institute Admin").strip()
    phone = str(payload.get("phone") or payload.get("institute_phone") or "").strip()
    custom_dom = normalize_hostname(payload.get("custom_domain") or payload.get("subdomain"))
    otp_token = str(payload.get("otp_verification_token") or payload.get("email_verification_token") or "").strip()

    if not inst_name or len(inst_name) < 2:
        raise HTTPException(status_code=400, detail="Valid institute name is required")
    if not admin_email or "@" not in admin_email or "." not in admin_email:
        raise HTTPException(status_code=400, detail="Valid administrator email is required")
    if len(password) < 8:
        raise HTTPException(status_code=400, detail="Password must be at least 8 characters long")

    eff_pid = await _resolve_partner_id_from_request(
        request,
        partner_id=payload.get("partner_id"),
        host=payload.get("host"),
    )

    avail = await call_sp(
        "fn_public_institute_check_onboarding_availability",
        "%s, %s, %s, %s::UUID",
        (inst_name, admin_email, custom_dom or None, eff_pid),
    ) or {}
    if avail.get("name_available") is False:
        raise HTTPException(status_code=409, detail="An institute with this name already exists")
    if avail.get("email_available") is False:
        raise HTTPException(status_code=409, detail="An account with this administrator email is already registered")
    if custom_dom and avail.get("domain_available") is False:
        raise HTTPException(status_code=409, detail=f"Domain '{custom_dom}' is already assigned to another active portal")

    otp_check = await call_sp("fn_public_onboarding_consume_token", "%s, %s", (admin_email, otp_token))
    if not isinstance(otp_check, dict) or not otp_check.get("success"):
        raise HTTPException(
            status_code=int((otp_check or {}).get("status_code") or 403),
            detail=(otp_check or {}).get("error", "Email OTP verification is required before registering an institute"),
        )

    sb = get_supabase()
    created_auth_uid: Optional[str] = None
    try:
        auth_resp = await sb.auth().admin_create_user({
            "email": admin_email,
            "password": password,
            "email_confirm": True,
            "user_metadata": {"role": "admin", "full_name": full_name, "email_verified": True},
            "app_metadata": {"role": "admin"},
        })
        created_auth_uid = str(auth_resp.user.id)
    except Exception as auth_err:
        msg = str(auth_err)
        if "already" in msg.lower() or "exists" in msg.lower() or "registered" in msg.lower():
            raise HTTPException(status_code=409, detail="Email is already registered in authentication system")
        raise HTTPException(status_code=400, detail=f"Account creation failed: {msg}")

    sp_payload = {
        **payload,
        "admin_user_id": created_auth_uid,
        "partner_id": eff_pid,
        "institute_name": inst_name,
        "full_name": full_name,
        "email": admin_email,
        "phone": phone,
        "custom_domain": custom_dom or avail.get("suggested_domain") or "",
    }

    res = await call_sp("fn_public_institute_self_onboard", "%s::JSONB", (json.dumps(sp_payload, default=str),))
    if not isinstance(res, dict) or not res.get("success"):
        try:
            await sb.auth().admin_delete_user(created_auth_uid)
        except Exception:
            pass
        raise HTTPException(
            status_code=int((res or {}).get("status_code") or 400),
            detail=(res or {}).get("error", "Institute onboarding failed"),
        )

    inst_id = str(res["institute_id"])
    portal_dom = str(res.get("custom_domain") or "")
    portal_url = f"https://{portal_dom}/login" if portal_dom else "https://edu.shamiit.com/login"

    # Best-effort welcome email, partner bell notification & Edge sync (never blocks success)
    email_sent = False
    try:
        email_svc = get_email_service()
        status_note = (
            "Your 14-day free trial is active!"
            if not res.get("payment_required")
            else "Complete your checkout payment to activate your annual license."
        )
        email_sent = bool(await asyncio.to_thread(
            email_svc.send_email,
            to_email=admin_email,
            subject=f"Welcome to EduSHAMIIT — {inst_name} ({res.get('status', 'pending_activation').upper()})",
            html_content=(
                f"<p>Hello {full_name},</p>"
                f"<p>Your institution <strong>{inst_name}</strong> ({res.get('institute_code')}) has been provisioned. {status_note}</p>"
                f"<p><strong>Portal URL:</strong> <a href='{portal_url}'>{portal_url}</a></p>"
                f"<p><strong>Plan:</strong> {res.get('plan_code')} • <strong>Server:</strong> {res.get('server_type')} ({res.get('server_size_gb')} GB)</p>"
                f"<p><strong>Max Users:</strong> {res.get('max_users')} • <strong>AI Tokens:</strong> {res.get('ai_token_limit')}</p>"
            ),
        ))
    except Exception:
        email_sent = False

    if eff_pid:
        try:
            partner_admins = await exec_sql(
                """
                SELECT DISTINCT pu.id::text AS id
                FROM public.platform_users pu
                LEFT JOIN public.federated_partner_users fpu ON fpu.platform_user_id = pu.id
                WHERE (pu.partner_id = %s::uuid OR fpu.partner_id = %s::uuid)
                  AND pu.deleted_at IS NULL
                LIMIT 5;
                """,
                (eff_pid, eff_pid),
            )
            for pa_row in partner_admins or []:
                await exec_sql(
                    """
                    INSERT INTO public.notifications (
                        partner_id, institute_id, user_id, title, body, message, type, category,
                        reference_id, reference_type, action_url, portal_scope, priority, status
                    )
                    VALUES (%s::UUID, %s::UUID, %s::UUID, %s, %s, %s, 'institute_onboarded', 'PARTNERS', %s::UUID, 'institute', %s, 'partner', 'high', 'New');
                    """,
                    (
                        eff_pid, inst_id, pa_row["id"],
                        f"New Institute Onboarded: {inst_name}",
                        f"{inst_name} ({res.get('institute_code')}) self-registered under {res.get('plan_code')}.",
                        f"{inst_name} self-registered under {res.get('plan_code')}.",
                        inst_id, f"/platform/institutes/{inst_id}",
                    ),
                    fetch=False,
                )
        except Exception:
            pass

    try:
        invalidate_domain_cache()
        await sync_nginx_portal_map()
    except Exception:
        pass

    return {
        "success": True,
        "message": (
            "Institute registered cleanly. Complete payment to activate!"
            if res.get("payment_required")
            else "Institute registered and trial activated!"
        ),
        "data": {
            **res,
            "portal_login_url": portal_url,
            "email_sent": email_sent,
        },
    }


@router.post("/institutes/razorpay/create-order")
async def public_create_onboarding_razorpay_order(payload: Dict[str, Any]):
    import hashlib
    from app.platform.subscriptions import _resolve_razorpay_credentials
    from app.services.db_pool import exec_sql

    inst_id = str(payload.get("institute_id") or "").strip()
    inv_id = str(payload.get("invoice_id") or "").strip()
    if not inst_id or not inv_id:
        raise HTTPException(status_code=400, detail="institute_id and invoice_id are required")

    rows = await exec_sql(
        """
        SELECT si.id::text, si.institute_id::text, si.total_amount, si.currency, si.status,
               i.name AS institute_name, i.owner_email
        FROM public.subscription_invoices si
        JOIN public.institutes i ON i.id = si.institute_id
        WHERE si.id = %s::UUID AND si.institute_id = %s::UUID
        LIMIT 1;
        """,
        (inv_id, inst_id),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Onboarding invoice not found")
    inv = rows[0]
    if str(inv.get("status") or "").lower() == "paid":
        raise HTTPException(status_code=400, detail="Invoice is already paid")

    creds = _resolve_razorpay_credentials()
    if not creds.get("key_id") or not creds.get("key_secret"):
        raise HTTPException(status_code=400, detail="Razorpay API credentials are not configured in Platform Vault.")

    amount_inr = float(inv.get("total_amount") or 0)
    if amount_inr <= 0:
        raise HTTPException(status_code=400, detail="Valid positive amount is required")

    import razorpay
    client = razorpay.Client(auth=(creds["key_id"], creds["key_secret"]))
    receipt = f"onb_{secrets.token_hex(6)}"
    try:
        rzp_order = await asyncio.to_thread(
            client.order.create,
            {
                "amount": max(100, int(round(amount_inr * 100))),
                "currency": str(inv.get("currency") or "INR").upper(),
                "receipt": receipt,
                "notes": {"institute_id": inst_id, "invoice_id": inv_id, "source": "public_onboarding"},
            },
        )
    except Exception as exc:
        raise HTTPException(status_code=502, detail=f"Razorpay gateway error: {exc}")

    return {
        "success": True,
        "data": {
            "order_id": rzp_order.get("id"),
            "key_id": creds["key_id"],
            "amount": amount_inr,
            "amount_paise": rzp_order.get("amount"),
            "currency": rzp_order.get("currency") or "INR",
            "invoice_id": inv_id,
            "institute_id": inst_id,
            "prefill": {"name": inv.get("institute_name") or "Institute Admin", "email": inv.get("owner_email") or ""},
        },
    }


@router.post("/institutes/razorpay/verify-payment")
async def public_verify_onboarding_razorpay_payment(payload: Dict[str, Any]):
    import hashlib
    from app.platform.subscriptions import _resolve_razorpay_credentials
    from app.services.db_pool import exec_sql

    inst_id = str(payload.get("institute_id") or "").strip()
    inv_id = str(payload.get("invoice_id") or "").strip()
    order_id = str(payload.get("razorpay_order_id") or "").strip()
    payment_id = str(payload.get("razorpay_payment_id") or "").strip()
    signature = str(payload.get("razorpay_signature") or "").strip()
    if not all([inst_id, inv_id, order_id, payment_id, signature]):
        raise HTTPException(status_code=400, detail="Missing Razorpay verification fields")

    creds = _resolve_razorpay_credentials()
    if not creds.get("key_secret"):
        raise HTTPException(status_code=400, detail="Razorpay secret is not configured in Platform Vault.")

    expected_sig = hmac.new(
        creds["key_secret"].encode("utf-8"),
        f"{order_id}|{payment_id}".encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()
    if not hmac.compare_digest(expected_sig, signature):
        raise HTTPException(status_code=400, detail="Invalid Razorpay payment signature")

    inv_rows = await exec_sql(
        "SELECT total_amount FROM public.subscription_invoices WHERE id = %s::UUID AND institute_id = %s::UUID LIMIT 1;",
        (inv_id, inst_id),
    )
    if not inv_rows:
        raise HTTPException(status_code=404, detail="Onboarding invoice not found")
    amount_inr = float(inv_rows[0].get("total_amount") or 0)

    res = await call_sp(
        "fn_platform_record_payment_idempotent",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::NUMERIC, %s, %s::BOOLEAN, %s, %s::JSONB, %s::UUID",
        (
            inst_id,
            inv_id,
            "razorpay",
            order_id,
            payment_id,
            f"pub_razorpay:{payment_id}",
            amount_inr,
            "captured",
            True,
            None,
            json.dumps({"order_id": order_id, "payment_id": payment_id, "public_onboarding": True}),
            None,
        ),
    )
    return {"success": True, "data": {**(res or {}), "status": "active", "institute_id": inst_id}}
