"""
Platform Identity, RBAC, Support Session & Tenant Isolation Dependencies
========================================================================
Provides strict server-side authorization separation between:
  1. Platform Owner / Internal SaaS Staff (`get_platform_user`, `require_platform_permission`)
  2. Institute ERP Members (`get_current_institute`, `require_institute_membership`, `require_institute_permission`)
  3. Controlled Support Sessions (`get_authorized_support_session`, `get_validated_tenant_context`)

All database queries execute via PostgreSQL stored procedures (`call_sp` / `call_sp_tx`).
"""

from __future__ import annotations

import json
import logging
import uuid
from typing import Any, Callable, Dict, Iterable, List, Optional

from fastapi import Depends, HTTPException, Request
from jose import JWTError, jwt

from app.config import settings
from app.services.db_pool import call_sp, call_sp_tx

logger = logging.getLogger(__name__)


def _is_valid_uuid(val: Optional[str]) -> bool:
    if not val:
        return False
    try:
        uuid.UUID(str(val).strip())
        return True
    except Exception:
        return False


def _extract_bearer_token(request: Request) -> str:
    auth_header = request.headers.get("Authorization") or ""
    if auth_header.startswith("Bearer "):
        token = auth_header[7:].strip()
        if token:
            return token
    token_q = (request.query_params.get("token") or "").strip()
    if token_q:
        return token_q
    raise HTTPException(status_code=401, detail="Not authenticated")


def decode_jwt_payload(token: str) -> Dict[str, Any]:
    from app.services.master_hub_client import decode_master_or_local_jwt
    return decode_master_or_local_jwt(token)


async def get_platform_user(request: Request) -> Dict[str, Any]:
    """
    Resolve and verify an active Platform User from JWT + PostgreSQL identity store.
    Never trusts frontend-provided role names or permissions.
    """
    cached = getattr(request.state, "_platform_user", None)
    if cached is not None:
        return cached

    token = _extract_bearer_token(request)
    payload = decode_jwt_payload(token)
    user_id = str(payload["sub"])
    token_jti = payload.get("jti")
    email_claim = str(payload.get("email") or "").strip().lower()

    if not _is_valid_uuid(user_id):
        raise HTTPException(status_code=401, detail="Invalid user identifier")

    is_central_rs256 = bool(payload.get("identity_id") and payload.get("iss", "").endswith("/api/identity"))
    if is_central_rs256 and email_claim and (payload.get("is_platform_owner") or payload.get("is_partner_owner") or payload.get("portal_scope") == "platform"):
        from app.services.db_pool import exec_sql
        pu = await exec_sql(
            "SELECT id::text FROM public.platform_users WHERE LOWER(email) = LOWER(%s) AND deleted_at IS NULL AND LOWER(status) = 'active' LIMIT 1;",
            (email_claim,),
        )
        if pu:
            user_id = pu[0]["id"]
    else:
        # Verify active platform user & unrevoked local session in PostgreSQL
        sess_check = await call_sp(
            "fn_platform_verify_session_active",
            "%s::UUID, %s",
            (user_id, str(token_jti) if token_jti else None),
        )
        if not isinstance(sess_check, dict) or not sess_check.get("active"):
            reason = (sess_check or {}).get("reason", "Platform session is inactive or revoked")
            raise HTTPException(status_code=401, detail=reason)

    # If MFA is pending on this token, deny regular platform API calls
    if payload.get("mfa_pending") is True:
        raise HTTPException(status_code=403, detail="MFA verification required before accessing platform APIs")

    identity = await call_sp("fn_platform_resolve_identity", "%s::UUID", (user_id,))
    if not isinstance(identity, dict) or not identity.get("is_platform_user"):
        raise HTTPException(status_code=403, detail="Platform administration privileges required")

    if str(identity.get("status") or "").lower() != "active":
        raise HTTPException(status_code=403, detail="Platform user account is disabled or suspended")

    identity["token_jti"] = token_jti
    identity["correlation_id"] = request.headers.get("X-Correlation-Id") or str(uuid.uuid4())

    # Resolve strict partner tenant context (request Host > JWT claim > DB partner_id / federated_partner_users)
    from app.services.db_pool import exec_sql
    from app.services.domain_service import (
        extract_request_hostname,
        is_local_or_ip_host,
        is_reserved_platform_host,
        resolve_tenant_by_host,
    )

    jwt_partner_id = str(payload.get("partner_id") or "").strip() or None
    if jwt_partner_id and not _is_valid_uuid(jwt_partner_id):
        jwt_partner_id = None
    db_partner_id = str(identity.get("partner_id") or "").strip() or None
    if db_partner_id and not _is_valid_uuid(db_partner_id):
        db_partner_id = None

    resolved_partner_id = db_partner_id or jwt_partner_id
    req_host, _ = extract_request_hostname(request)
    tenant = None
    if req_host:
        try:
            tenant = await resolve_tenant_by_host(req_host)
        except Exception:
            tenant = None

    # Non-local, non-gateway host MUST map to an active registered Partner tenant
    if req_host and not is_local_or_ip_host(req_host) and not is_reserved_platform_host(req_host):
        if not tenant or not bool(tenant.get("is_active", True)):
            raise HTTPException(
                status_code=403,
                detail=f"Domain '{req_host}' is not linked to any active partner organization.",
            )
    elif req_host and not is_local_or_ip_host(req_host) and is_reserved_platform_host(req_host):
        is_owner = bool(identity.get("is_platform_owner")) or bool(identity.get("is_root_platform_owner"))
        all_scope = bool(identity.get("all_institutes_scope"))
        if (resolved_partner_id or not all_scope) and not is_owner:
            raise HTTPException(
                status_code=403,
                detail="Access denied: Partner accounts cannot access the SHAMIIT Company Portal.",
            )

    if tenant and (
        tenant.get("is_partner_domain")
        or str(tenant.get("portal_type") or "").lower() in ("partner", "partners_console")
    ):
        tenant_pid = str(tenant.get("partner_id") or tenant.get("institute_id") or "").strip()
        if tenant_pid and _is_valid_uuid(tenant_pid):
            mem_rows = await exec_sql(
                """
                SELECT 1 FROM public.federated_partner_users
                WHERE platform_user_id = %s::uuid AND partner_id = %s::uuid
                UNION ALL
                SELECT 1 FROM public.platform_users
                WHERE id = %s::uuid AND partner_id = %s::uuid
                LIMIT 1;
                """,
                (user_id, tenant_pid, user_id, tenant_pid),
            )
            if not mem_rows:
                raise HTTPException(
                    status_code=403,
                    detail=f"Access denied: Your account is not assigned to partner domain '{req_host}'.",
                )
            resolved_partner_id = tenant_pid

    if resolved_partner_id:
        fp_rows = await exec_sql(
            """
            SELECT deleted_at, LOWER(COALESCE(status, 'active')) AS status
            FROM public.federated_partners
            WHERE id = %s::uuid
            LIMIT 1;
            """,
            (resolved_partner_id,),
        )
        if fp_rows:
            fp_st = str(fp_rows[0].get("status") or "active").lower()
            if fp_rows[0].get("deleted_at") is not None or fp_st in ("archived", "terminated", "cancelled", "suspended"):
                raise HTTPException(
                    status_code=403,
                    detail=f"Partner organization is {fp_st if fp_st != 'active' else 'archived'}. Contact SHAMIIT Support.",
                )

    is_root = bool(
        identity.get("is_platform_owner")
        and not resolved_partner_id
        and not db_partner_id
    )
    identity["partner_id"] = resolved_partner_id
    identity["is_root_platform_owner"] = is_root
    if resolved_partner_id:
        identity["all_institutes_scope"] = False
        try:
            inst_rows = await exec_sql(
                "SELECT id::text AS id FROM public.institutes WHERE partner_id = %s::uuid AND deleted_at IS NULL;",
                (resolved_partner_id,),
            )
            identity["scoped_institute_ids"] = [str(r["id"]) for r in (inst_rows or []) if r.get("id")]
        except Exception:
            identity["scoped_institute_ids"] = []

    request.state._platform_user = identity
    return identity


def has_platform_permission(platform_user: Dict[str, Any], *keys: str) -> bool:
    if not isinstance(platform_user, dict):
        return False
    if platform_user.get("is_root_platform_owner") is True:
        return True
    perms = set(platform_user.get("permissions") or [])
    if platform_user.get("is_platform_owner") is True and platform_user.get("partner_id"):
        # Partner owners have full access within their own partner-scoped permissions,
        # NEVER global root infrastructure/vault/platform-wide config controls.
        return any(k in perms for k in keys) or not keys
    if platform_user.get("is_platform_owner") is True:
        return True
    return any(k in perms for k in keys)


def is_root_platform_owner(platform_user: Dict[str, Any]) -> bool:
    """Return True only for a global root platform owner (never a partner-scoped owner)."""
    return bool(
        isinstance(platform_user, dict)
        and platform_user.get("is_root_platform_owner") is True
        and not platform_user.get("partner_id")
    )


async def require_root_platform_owner(
    request: Request,
    platform_user: Dict[str, Any] = Depends(get_platform_user),
) -> Dict[str, Any]:
    """Restrict global control-plane operations (Vault, Docker, Infra, Global Config/Plans) to Root Platform Owner."""
    if not is_root_platform_owner(platform_user):
        await record_platform_audit(
            actor=platform_user,
            action="ROOT_PERMISSION_DENIED",
            resource="platform_root_api",
            resource_id=request.url.path,
            status="denied",
            request=request,
        )
        raise HTTPException(
            status_code=403,
            detail="Global platform root owner privileges required for this operation.",
        )
    return platform_user


def require_platform_permission(*keys: str) -> Callable:
    async def _checker(
        request: Request,
        platform_user: Dict[str, Any] = Depends(get_platform_user),
    ) -> Dict[str, Any]:
        if keys and not has_platform_permission(platform_user, *keys):
            await record_platform_audit(
                actor=platform_user,
                action="PERMISSION_DENIED",
                resource="platform_api",
                resource_id=request.url.path,
                status="denied",
                request=request,
                metadata={"required_permissions": list(keys)},
            )
            raise HTTPException(
                status_code=403,
                detail=f"Missing required platform permission: {', '.join(keys)}",
            )
        return platform_user

    return _checker


def enforce_platform_institute_scope(platform_user: Dict[str, Any], institute_id: str) -> None:
    """Ensure a scoped platform staff member can only access authorized institutes."""
    if not _is_valid_uuid(institute_id):
        raise HTTPException(status_code=400, detail="Invalid institute_id UUID")
    if platform_user.get("is_root_platform_owner") is True:
        return
    if platform_user.get("partner_id"):
        scoped = {str(s).lower() for s in (platform_user.get("scoped_institute_ids") or [])}
        if str(institute_id).lower() not in scoped:
            raise HTTPException(status_code=403, detail="Access denied: Institute belongs to another partner organization")
        return
    if platform_user.get("is_platform_owner") is True or platform_user.get("all_institutes_scope") is True:
        return
    scoped = {str(s).lower() for s in (platform_user.get("scoped_institute_ids") or [])}
    if str(institute_id).lower() not in scoped:
        raise HTTPException(status_code=403, detail="Access denied: Institute outside your assigned platform scope")


def actor_partner_scope(actor: Dict[str, Any]) -> tuple[Optional[str], bool]:
    """Return (partner_id, is_root_platform_owner) for strict tenant isolation."""
    pid = str(actor.get("partner_id") or "").strip() or None
    if pid and not _is_valid_uuid(pid):
        pid = None
    is_root = bool(actor.get("is_root_platform_owner") and not pid)
    return pid, is_root


async def enforce_partner_owns_institute(
    actor: Dict[str, Any],
    institute_id: str,
    *,
    include_archived: bool = False,
) -> None:
    """Verify the target institute belongs to the actor's partner organization (unless root platform owner)."""
    if not include_archived:
        enforce_platform_institute_scope(actor, institute_id)
    elif not _is_valid_uuid(institute_id):
        raise HTTPException(status_code=400, detail="Invalid institute_id UUID")
    pid, is_root = actor_partner_scope(actor)
    if is_root:
        return
    from app.services.db_pool import exec_sql
    where_deleted = "" if include_archived else "AND deleted_at IS NULL"
    rows = await exec_sql(
        f"SELECT partner_id::text AS partner_id FROM public.institutes WHERE id = %s::uuid {where_deleted} LIMIT 1;",
        (institute_id,),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Institute not found")
    inst_pid = str(rows[0].get("partner_id") or "").strip()
    if pid:
        if inst_pid.lower() != pid.lower():
            raise HTTPException(status_code=403, detail="Access denied: Institute belongs to another partner organization")
        return
    # Non-root global platform staff (partner_id IS NULL): must have explicit/all-institute scope
    enforce_platform_institute_scope(actor, institute_id)


async def enforce_partner_owns_platform_user(actor: Dict[str, Any], target_user_id: str) -> None:
    """Verify the target platform user belongs to the actor's partner organization (unless root platform owner)."""
    if not _is_valid_uuid(target_user_id):
        raise HTTPException(status_code=400, detail="Invalid user_id UUID")
    pid, is_root = actor_partner_scope(actor)
    if is_root:
        return
    if not pid:
        raise HTTPException(status_code=403, detail="Access denied: Partner organization context required")
    if str(target_user_id) == "00000000-0000-0000-0000-000000000001":
        raise HTTPException(status_code=403, detail="Access denied: Cannot access root system owner")
    from app.services.db_pool import exec_sql
    rows = await exec_sql(
        """
        SELECT 1 FROM public.platform_users pu
        WHERE pu.id = %s::uuid AND pu.deleted_at IS NULL
          AND (
              pu.partner_id = %s::uuid
              OR EXISTS (
                  SELECT 1 FROM public.federated_partner_users fpu
                  WHERE fpu.platform_user_id = pu.id AND fpu.partner_id = %s::uuid
              )
          )
        LIMIT 1;
        """,
        (target_user_id, pid, pid),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Platform user not found in your organization")


async def get_authorized_support_session(
    request: Request,
    platform_user: Dict[str, Any] = Depends(get_platform_user),
) -> Dict[str, Any]:
    """
    Validate an active, unrevoked, unexpired support session from `X-Support-Session-Id`.
    Never impersonates institute user credentials; maintains platform actor identity.
    """
    sess_id = (request.headers.get("X-Support-Session-Id") or request.headers.get("x-support-session-id") or "").strip()
    if not _is_valid_uuid(sess_id):
        raise HTTPException(status_code=400, detail="Valid X-Support-Session-Id header is required")

    res = await call_sp(
        "fn_platform_validate_support_session",
        "%s::UUID, %s::UUID",
        (sess_id, platform_user["id"]),
    )
    if not isinstance(res, dict) or not res.get("valid"):
        raise HTTPException(status_code=403, detail=(res or {}).get("error", "Invalid or expired support session"))
    return res


async def get_current_institute(request: Request) -> str:
    """Resolve current validated institute_id from authenticated user or active support session."""
    from app.middleware.auth import get_current_user, resolve_institute_id

    user = await get_current_user(request)
    header_institute = (request.headers.get("X-Institute-Id") or request.headers.get("x-institute-id") or "").strip() or None
    return resolve_institute_id(user, explicit_institute_id=header_institute)


async def require_institute_membership(
    request: Request,
    institute_id: Optional[str] = None,
) -> Dict[str, Any]:
    """Verify the caller belongs to the target institute (or holds an active support session for it)."""
    from app.middleware.auth import get_current_user

    user = await get_current_user(request)
    target = institute_id or (request.headers.get("X-Institute-Id") or "").strip() or user.get("effective_institute_id") or user.get("institute_id")
    if not _is_valid_uuid(target):
        raise HTTPException(status_code=403, detail="Valid institute membership is required")

    # If support session header is present, validate it strictly
    support_sess_id = (request.headers.get("X-Support-Session-Id") or "").strip()
    if support_sess_id:
        p_user = await get_platform_user(request)
        sess = await get_authorized_support_session(request, p_user)
        if str(sess["institute_id"]).lower() != str(target).lower():
            raise HTTPException(status_code=403, detail="Support session is not authorized for this institute")
        return {
            "actor_type": "support_session",
            "actor_id": p_user["id"],
            "institute_id": str(sess["institute_id"]),
            "support_session_id": str(sess["session_id"]),
            "support_permissions": sess.get("support_permissions") or [],
            "mapped_institute_keys": sess.get("mapped_institute_keys") or [],
            "user": user,
        }

    home_institute = str(user.get("home_institute_id") or user.get("institute_id") or "")
    if home_institute.lower() != str(target).lower():
        raise HTTPException(status_code=403, detail="Access denied: You are not a member of this institute")

    return {
        "actor_type": "institute_user",
        "actor_id": user.get("id"),
        "institute_id": home_institute,
        "support_session_id": None,
        "user": user,
    }


def require_institute_permission(*keys: str) -> Callable:
    from app.services.rbac_service import has_permission

    async def _checker(ctx: Dict[str, Any] = Depends(require_institute_membership)) -> Dict[str, Any]:
        if ctx["actor_type"] == "support_session":
            mapped = set(ctx.get("mapped_institute_keys") or [])
            sup_perms = set(ctx.get("support_permissions") or [])
            if keys and not any(k in mapped or k in sup_perms for k in keys):
                raise HTTPException(
                    status_code=403,
                    detail="Support session does not include permission for this operation",
                )
            return ctx

        user = ctx["user"]
        if keys and not has_permission(user, *keys):
            raise HTTPException(status_code=403, detail="Insufficient institute permissions")
        return ctx

    return _checker


async def get_validated_tenant_context(request: Request) -> Dict[str, Any]:
    """Canonical validated tenant context dependency for routes."""
    return await require_institute_membership(request)


async def record_platform_audit(
    actor: Optional[Dict[str, Any]],
    action: str,
    resource: str,
    resource_id: Optional[str] = None,
    target_institute_id: Optional[str] = None,
    target_user_id: Optional[str] = None,
    support_session_id: Optional[str] = None,
    reason: Optional[str] = None,
    status: str = "success",
    request: Optional[Request] = None,
    metadata: Optional[Dict[str, Any]] = None,
) -> None:
    try:
        actor_id = actor.get("id") if isinstance(actor, dict) else None
        actor_email = actor.get("email") if isinstance(actor, dict) else None
        actor_name = actor.get("full_name") if isinstance(actor, dict) else None
        actor_type = "platform_user" if actor else "system"
        corr_id = (
            actor.get("correlation_id")
            if isinstance(actor, dict) and actor.get("correlation_id")
            else (request.headers.get("X-Correlation-Id") if request else str(uuid.uuid4()))
        )
        ip = None
        ua = None
        if request:
            ip = request.headers.get("x-forwarded-for") or (request.client.host if request.client else None)
            if ip and "," in ip:
                ip = ip.split(",")[0].strip()
            ua = request.headers.get("user-agent")

        audit_pid = None
        if isinstance(actor, dict) and not actor.get("is_root_platform_owner"):
            cand_pid = actor.get("partner_id")
            if _is_valid_uuid(cand_pid):
                audit_pid = cand_pid

        await call_sp(
            "fn_platform_record_audit",
            "%s::UUID, %s, %s, %s, %s::UUID, %s::UUID, %s, %s, %s, %s::UUID, %s, %s, %s, %s, %s, %s::JSONB, %s::UUID",
            (
                actor_id if _is_valid_uuid(actor_id) else None,
                actor_type,
                actor_email,
                actor_name,
                target_institute_id if _is_valid_uuid(target_institute_id) else None,
                target_user_id if _is_valid_uuid(target_user_id) else None,
                action,
                resource,
                str(resource_id) if resource_id is not None else None,
                support_session_id if _is_valid_uuid(support_session_id) else None,
                reason,
                corr_id,
                ip,
                ua,
                status,
                json.dumps(metadata or {}, default=str),
                audit_pid,
            ),
        )
    except Exception as exc:
        logger.warning(f"[PlatformAudit] Failed to record audit event {action}: {exc}")
