_SUPABASE_SESSION_DISABLED_UNTIL = 0.0
from fastapi import HTTPException, Depends, Request
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from jose import jwt, JWTError
import os
from app.config import settings
import time
from typing import Optional, Dict, Any, Callable
from functools import wraps

security = HTTPBearer()

import contextvars

from app.middleware.jwt_cache import get_cached_payload, set_cached_payload

# ContextVar for current user context (thread/async-safe context for tools)
_current_user_context = contextvars.ContextVar("current_user_context", default={})
_request_host_context = contextvars.ContextVar("request_host_context", default="")


def set_current_user_context(user: dict):
    """Set the current user context for tool access."""
    _current_user_context.set(user)


def get_current_user_id() -> str:
    """Get the current user ID from context (used by AI tools)."""
    return _current_user_context.get().get("id", "")


def set_request_host(host: str):
    """Set the current request host context."""
    return _request_host_context.set(host)


def get_request_host() -> str:
    """Get the current request host from context."""
    return _request_host_context.get()


def reset_request_host(token):
    """Reset the request host context using token."""
    _request_host_context.reset(token)


def get_public_supabase_url(supabase_url: str) -> str:
    """Dynamically resolve the public Supabase storage base URL or rewrite a full URL."""
    if not supabase_url:
        return supabase_url
        
    # 1. Try request host context (live browser request host)
    host = get_request_host()
    if not host:
        # Try ENVIRONMENT PUBLIC_URL
        import os
        host = os.environ.get("PUBLIC_URL")
        
    if host:
        host = host.rstrip("/")
        # If it's a complete URL, replace the base domain part
        for prefix in ["http://kong:8000", "http://supabase-kong:8000", "http://127.0.0.1:8000", "http://localhost:8000"]:
            if supabase_url.startswith(prefix):
                return supabase_url.replace(prefix, host)
        # If it's just the base URL prefix itself being resolved
        if supabase_url in ["http://kong:8000", "http://supabase-kong:8000", "http://127.0.0.1:8000", "http://localhost:8000"]:
            return host
            
        return supabase_url

    # 3. Local dev fallback substitutions (if host is not resolved at all)
    url = supabase_url.rstrip("/")
    for prefix in ["http://kong:8000", "http://supabase-kong:8000"]:
        if url.startswith(prefix):
            return url.replace(prefix, "http://127.0.0.1:8000")
    if url in ["http://kong:8000", "http://supabase-kong:8000"]:
        return "http://127.0.0.1:8000"
    return url


import uuid as _uuid


def _is_valid_uuid(val: Optional[str]) -> bool:
    if not val:
        return False
    try:
        _uuid.UUID(str(val).strip())
        return True
    except Exception:
        return False


def is_cross_institution_caller(user: Any) -> bool:
    """
    Only pure platform-level callers with no home_school_id (and not inside a scoped support session)
    are allowed to operate across institutions in /api/* routes.
    Any School ERP user bound to a home school (even role='super_admin') is strictly locked to their school.
    """
    if not isinstance(user, dict):
        return False
    if user.get("support_session_id"):
        return False
    home_school = user.get("home_school_id") or user.get("school_id")
    if home_school is not None and str(home_school).strip() != "":
        return False
    from app.services.rbac_service import has_permission

    return bool(user.get("is_system_root")) or has_permission(user, "platform.feature.switch_institution")


def _apply_school_header_to_user(request: Request, user: dict) -> dict:
    """Attach home/selected/effective school_id onto user dict while blocking cross-tenant IDOR."""
    home_school = user.get("school_id")
    user["home_school_id"] = home_school
    header_school = (request.headers.get("x-school-id") or request.headers.get("X-School-Id") or "").strip()
    can_switch_tenant = is_cross_institution_caller(user)
    if header_school:
        if not _is_valid_uuid(header_school):
            raise HTTPException(status_code=400, detail="Invalid X-School-Id header format")
        if can_switch_tenant:
            user["selected_school_id"] = header_school
            user["effective_school_id"] = header_school
        elif not home_school or header_school.lower() != str(home_school).lower():
            raise HTTPException(
                status_code=403,
                detail="Access denied: You cannot tag or access another institute's data",
            )
        else:
            user["effective_school_id"] = str(home_school)
    else:
        user["effective_school_id"] = str(home_school) if home_school else None
    return user


def resolve_school_id(
    current_user: Any,
    explicit_school_id: Optional[str] = None,
    fallback_default: Optional[str] = None,
) -> str:
    """
    Resolve the effective institute UUID for the logged-in user.
    - All institute-bound users (including institute super_admin) are strictly locked to their own logged-in institute.
    - Only platform-level callers with no home school may target an explicit school_id.
    """
    if not isinstance(current_user, dict):
        if fallback_default:
            return fallback_default
        raise HTTPException(status_code=403, detail="Institute context required")

    can_switch_tenant = is_cross_institution_caller(current_user)
    home_school = current_user.get("home_school_id") or current_user.get("school_id")
    effective_school = current_user.get("effective_school_id") or current_user.get("selected_school_id") or home_school

    if explicit_school_id is not None and str(explicit_school_id).strip() != "":
        exp = str(explicit_school_id).strip()
        if not _is_valid_uuid(exp):
            raise HTTPException(status_code=400, detail="Invalid school_id UUID format")
        if not can_switch_tenant:
            bound_school = effective_school if current_user.get("support_session_id") else home_school
            if not bound_school:
                raise HTTPException(status_code=403, detail="No institute associated with your account")
            if exp.lower() != str(bound_school).lower():
                raise HTTPException(
                    status_code=403,
                    detail="Access denied: All uploaded/managed data must belong to your own institute",
                )
        return exp

    if not can_switch_tenant:
        if not effective_school:
            raise HTTPException(status_code=403, detail="No institute associated with your account")
        return str(effective_school)

    if effective_school:
        return str(effective_school)
    if fallback_default:
        return fallback_default
    raise HTTPException(status_code=400, detail="Institute (school_id) is required")


async def _enrich_user_profile_context(user: dict, *, raise_on_inactive: bool = True) -> dict:
    """Backfill home school_id & ERP role from public.profiles when JWT claims omit them."""
    if not user or not user.get("id"):
        return user
    if not user.get("school_id") or str(user.get("role") or "").lower() in ("", "authenticated"):
        try:
            from app.services.db_pool import exec_sql

            prof_rows = await exec_sql(
                "SELECT school_id::text AS school_id, role, status FROM public.profiles WHERE id = %s::UUID LIMIT 1",
                (user.get("id"),),
            )
            if prof_rows:
                pr = prof_rows[0]
                if not user.get("school_id") and pr.get("school_id"):
                    user["school_id"] = pr["school_id"]
                if pr.get("role") and str(user.get("role") or "").lower() in ("", "authenticated"):
                    user["role"] = pr["role"]
                if raise_on_inactive and str(pr.get("status") or "Active").lower() != "active":
                    raise HTTPException(status_code=403, detail="User account is inactive or locked")
        except HTTPException:
            raise
        except Exception:
            pass
    return user


async def _hydrate_user_rbac(user: dict, request: Request) -> dict:
    """Load effective permissions & scopes from RBAC service and apply tenant + support-session rules."""
    from app.services.rbac_service import get_effective_permissions
    from app.services.db_pool import call_sp

    support_session_id = (request.headers.get("x-support-session-id") or request.headers.get("X-Support-Session-Id") or "").strip() or None
    header_school = (request.headers.get("x-school-id") or request.headers.get("X-School-Id") or "").strip() or None

    # Controlled Support Session Enforcement (zero credential sharing, permission-scoped, audited)
    if support_session_id:
        if not _is_valid_uuid(support_session_id):
            raise HTTPException(status_code=400, detail="Invalid X-Support-Session-Id header format")
        sess = await call_sp(
            "fn_platform_validate_support_session",
            "%s::UUID, %s::UUID",
            (support_session_id, user.get("id")),
        )
        if not isinstance(sess, dict) or not sess.get("valid"):
            raise HTTPException(
                status_code=403,
                detail=(sess or {}).get("error", "Support session is invalid, expired, or revoked"),
            )
        target_school = str(sess["school_id"])
        if header_school and header_school.lower() != target_school.lower():
            raise HTTPException(
                status_code=403,
                detail="Access denied: X-School-Id does not match the active support session school",
            )
        user["home_school_id"] = user.get("school_id")
        user["selected_school_id"] = target_school
        user["effective_school_id"] = target_school
        user["support_session_id"] = target_school and str(sess["session_id"])
        user["support_actor_id"] = user.get("id")
        user["support_permissions"] = sess.get("support_permissions") or []
        user["is_system_root"] = False  # Strictly scope to session permissions inside School ERP
        user["portal_access"] = ["ADMIN"]
        user["default_scope"] = "INSTITUTE"
        user["perm_version"] = 1
        user["permissions"] = list(sess.get("mapped_school_keys") or [])
        user["denied_permissions"] = []
        user["scopes"] = {}
        try:
            await call_sp(
                "fn_platform_log_support_event",
                "%s::UUID, %s::UUID, %s::UUID, %s, %s, %s, %s, %s, %s::INT, %s, %s::JSONB",
                (
                    str(sess["session_id"]),
                    user.get("id"),
                    target_school,
                    request.method,
                    request.url.path,
                    f"SUPPORT_{request.method}",
                    request.url.path,
                    None,
                    200,
                    request.headers.get("X-Correlation-Id"),
                    "{}",
                ),
            )
        except Exception:
            pass
        return user

    await _enrich_user_profile_context(user, raise_on_inactive=True)

    try:
        from app.services.domain_service import assert_domain_tenant_match
        assert_domain_tenant_match(request, user.get("school_id"))
    except HTTPException:
        raise
    except Exception:
        pass

    eff = await get_effective_permissions(
        user_id=user.get("id"),
        school_id=user.get("school_id"),
        role_name=user.get("role"),
    )
    user["role_id"] = eff.get("role_id")
    user["is_system_root"] = bool(eff.get("is_system_root", False))
    user["portal_access"] = eff.get("portal_access", ["ADMIN"])
    user["default_scope"] = eff.get("default_scope", "INSTITUTE")
    user["perm_version"] = eff.get("perm_version", 1)
    user["permissions"] = eff.get("allowed_keys") or []
    user["denied_permissions"] = eff.get("denied_keys") or []
    user["scopes"] = eff.get("scopes_by_key") or {}
    user = _apply_school_header_to_user(request, user)
    # If platform admin switched X-School-Id, re-evaluate school module toggles for that school
    if header_school and user.get("effective_school_id") and str(user.get("effective_school_id")) != str(user.get("home_school_id") or ""):
        eff_switched = await get_effective_permissions(
            user_id=user.get("id"),
            school_id=user.get("effective_school_id"),
            role_name=user.get("role"),
            role_id=user.get("role_id"),
        )
        user["permissions"] = eff_switched.get("allowed_keys") or user["permissions"]
        user["denied_permissions"] = eff_switched.get("denied_keys") or user["denied_permissions"]
        user["scopes"] = eff_switched.get("scopes_by_key") or user["scopes"]
    return user


async def get_current_user(request: Request) -> dict:
    """Extract user context from JWT token with Redis caching and dynamic RBAC permissions."""
    cached_req_user = getattr(request.state, "_hydrated_auth_user", None)
    if cached_req_user is not None:
        return cached_req_user

    token = None
    auth_header = request.headers.get("Authorization")
    if auth_header and auth_header.startswith("Bearer "):
        token = auth_header.split(" ")[1]
    
    if not token:
        token = request.query_params.get("token")
        
    if not token:
        raise HTTPException(status_code=401, detail="Not authenticated")

    # 1. Try Redis cache first
    cached = await get_cached_payload(token)
    if cached:
        user = {
            "id": cached.get("sub"),
            "school_id": cached.get("school_id"),
            "role": cached.get("role"),
            "class": cached.get("class"),
            "email": cached.get("email"),
            "full_name": cached.get("full_name") or cached.get("name") or cached.get("user_metadata", {}).get("full_name") if isinstance(cached.get("user_metadata"), dict) else (cached.get("full_name") or cached.get("name")),
        }
        user = await _hydrate_user_rbac(user, request)
        request.state._hydrated_auth_user = user
        set_current_user_context(user)
        return user

    # 2. Cache miss — decode JWT
    try:
        jwt_secret = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
        payload = jwt.decode(
            token,
            jwt_secret,
            algorithms=["HS256"],
            options={"verify_aud": False}
        )

        user = {
            "id": payload.get("sub"),
            "school_id": payload.get("school_id"),
            "role": payload.get("role"),
            "class": payload.get("class"),
            "email": payload.get("email"),
            "full_name": payload.get("full_name") or payload.get("name") or (payload.get("user_metadata", {}).get("full_name") if isinstance(payload.get("user_metadata"), dict) else None),
        }

        if not user["id"]:
            raise HTTPException(status_code=401, detail="Invalid token: missing user ID")

        # 3. Cache the decoded payload for next time
        exp = payload.get("exp", 0)
        if exp:
            await set_cached_payload(token, payload, exp)

        user = await _hydrate_user_rbac(user, request)
        request.state._hydrated_auth_user = user

        # Set context for tools
        set_current_user_context(user)

        return user

    except HTTPException:
        raise
    except JWTError as e:
        raise HTTPException(status_code=401, detail=f"Invalid token: {str(e)}")
    except Exception as e:
        raise HTTPException(status_code=401, detail=f"Authentication failed: {str(e)}")


async def require_school_id(request: Request, user: dict = Depends(get_current_user)) -> str:
    """Dependency to extract and validate school_id from headers or JWT."""
    header_school = (request.headers.get("x-school-id") or request.headers.get("X-School-Id") or "").strip() or None
    return resolve_school_id(user, explicit_school_id=header_school)


async def get_current_user_optional(request: Request) -> Optional[dict]:
    """Extract user from JWT token, returns None if not authenticated. Uses Redis cache."""
    token = None
    auth_header = request.headers.get("Authorization")
    if auth_header and auth_header.startswith("Bearer "):
        token = auth_header.split(" ")[1]
    
    if not token:
        token = request.query_params.get("token")
        
    if not token:
        return None

    # 1. Try Redis cache first
    cached = await get_cached_payload(token)
    if cached:
        return await _enrich_user_profile_context(
            {
                "id": cached.get("sub"),
                "school_id": cached.get("school_id"),
                "role": cached.get("role"),
                "class": cached.get("class"),
                "email": cached.get("email"),
            },
            raise_on_inactive=True,
        )
    # 2. Cache miss — decode JWT
    try:
        jwt_secret = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
        payload = jwt.decode(
            token,
            jwt_secret,
            algorithms=["HS256"],
            options={"verify_aud": False}
        )
        # Cache this payload
        exp = payload.get("exp", 0)
        if exp:
            await set_cached_payload(token, payload, exp)
        return await _enrich_user_profile_context(
            {
                "id": payload.get("sub"),
                "school_id": payload.get("school_id"),
                "role": payload.get("role"),
                "class": payload.get("class"),
                "email": payload.get("email"),
            },
            raise_on_inactive=True,
        )
    except JWTError:
        return None


def require_permission(*permission_keys: str, require_all: bool = False):
    """Dynamic RBAC dependency checking catalog permissions (supports allow, deny, hierarchy & overrides)."""
    async def perm_checker(user: dict = Depends(get_current_user)) -> dict:
        from app.services.rbac_service import has_permission

        if has_permission(user, *permission_keys, require_all=require_all):
            return user
        raise HTTPException(
            status_code=403,
            detail=f"Access denied. Missing required permission: {', '.join(permission_keys)}",
        )
    return perm_checker


def require_role(required_role: str):
    """Dependency factory to require a specific role for endpoint access."""
    async def role_checker(user: dict = Depends(get_current_user)) -> dict:
        user_role = user.get("role")
        if user_role != required_role:
            raise HTTPException(
                status_code=403,
                detail=f"Access denied. This endpoint requires {required_role} role."
            )
        return user
    return role_checker


def require_any_role(*allowed_roles: str):
    """Dependency factory to allow access if user has ANY of the listed roles.

    Example:
        require_any_role('admin', 'student_admin')  — admin OR student_admin can access.
    """
    async def role_checker(user: dict = Depends(get_current_user)) -> dict:
        user_role = user.get("role")
        if user_role not in allowed_roles:
            raise HTTPException(
                status_code=403,
                detail=(
                    f"Access denied. Required one of: {', '.join(allowed_roles)}. "
                    f"Your role: {user_role}"
                ),
            )
        return user
    return role_checker
# Pre-configured role checkers backed dynamically by RBAC permissions + root
require_teacher = require_permission("academic_teacher_portal.screen.dashboard.view", "classes.screen.main.view")
require_student = require_permission("academic_student_portal.screen.dashboard.view")
require_admin = require_permission(
    "dashboard.screen.main.view",
    "users.screen.main.view",
    "roles_permissions.screen.main.view",
    "schools_tenants.screen.main.view",
)

# Bulk upload/import permission driven dynamically by RBAC catalog
require_bulk_admin = require_permission("users.feature.bulk_import", "students_directory.screen.main.create")

# Admin sub-scopes driven dynamically by RBAC permissions
require_student_admin = require_permission(
    "users.screen.main.view",
    "admissions.screen.main.view",
    "classes.screen.main.view",
    "attendance.screen.main.view",
    "fee_management.screen.student_fees.view",
)
require_teacher_admin = require_permission(
    "staff_payroll.screen.staff_registry.view",
    "users.screen.main.view",
    "hr_suite.screen.overview.view",
    "classes.screen.main.view",
)

# Exam system access driven dynamically by RBAC permissions across portals
require_exam_access = require_permission(
    "exam_system.screen.list.view",
    "exam_system.screen.question_bank.view",
    "exam_system.screen.take.view",
    "academic_teacher_portal.screen.exams.view",
    "academic_student_portal.screen.exams.view",
)
