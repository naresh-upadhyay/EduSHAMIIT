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


def _apply_school_header_to_user(request: Request, user: dict) -> dict:
    """Attach home/selected/effective school_id onto user dict while blocking cross-tenant IDOR."""
    home_school = user.get("school_id")
    user["home_school_id"] = home_school
    header_school = (request.headers.get("x-school-id") or request.headers.get("X-School-Id") or "").strip()
    if header_school:
        if not _is_valid_uuid(header_school):
            raise HTTPException(status_code=400, detail="Invalid X-School-Id header format")
        role_lower = str(user.get("role") or "").lower()
        if role_lower == "super_admin":
            user["selected_school_id"] = header_school
            user["effective_school_id"] = header_school
        elif home_school and header_school.lower() != str(home_school).lower():
            raise HTTPException(
                status_code=403,
                detail="Access denied: You cannot tag or access another institute's data",
            )
        else:
            user["effective_school_id"] = str(home_school or header_school)
    else:
        user["effective_school_id"] = str(home_school) if home_school else None
    return user


def resolve_school_id(
    current_user: Any,
    explicit_school_id: Optional[str] = None,
    fallback_default: Optional[str] = "11111111-1111-1111-1111-111111111111",
) -> str:
    """
    Resolve the effective institute UUID for the logged-in user.
    - Non-super_admin users are strictly locked to their own logged-in institute (403 on cross-institute override).
    - Super Admins default to their own logged-in institute (or X-School-Id / explicit_school_id when onboarding).
    """
    if not isinstance(current_user, dict):
        if fallback_default:
            return fallback_default
        raise HTTPException(status_code=403, detail="Institute context required")

    role_lower = str(current_user.get("role") or "").lower()
    home_school = current_user.get("home_school_id") or current_user.get("school_id")
    effective_school = current_user.get("effective_school_id") or current_user.get("selected_school_id") or home_school

    if explicit_school_id is not None and str(explicit_school_id).strip() != "":
        exp = str(explicit_school_id).strip()
        if not _is_valid_uuid(exp):
            raise HTTPException(status_code=400, detail="Invalid school_id UUID format")
        if role_lower != "super_admin":
            if not home_school:
                raise HTTPException(status_code=403, detail="No institute associated with your account")
            if exp.lower() != str(home_school).lower():
                raise HTTPException(
                    status_code=403,
                    detail="Access denied: All uploaded/managed data must belong to your own institute",
                )
        return exp

    if role_lower != "super_admin":
        if not effective_school:
            raise HTTPException(status_code=403, detail="No institute associated with your account")
        return str(effective_school)

    if effective_school:
        return str(effective_school)
    if fallback_default:
        return fallback_default
    raise HTTPException(status_code=400, detail="Institute (school_id) is required")


async def get_current_user(request: Request) -> dict:
    """Extract user context from JWT token with Redis caching."""
    global _SUPABASE_SESSION_DISABLED_UNTIL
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
        if user["id"] and time.time() >= _SUPABASE_SESSION_DISABLED_UNTIL:
            try:
                from app.services.supabase_client import get_supabase
                sb = get_supabase()
                active_check = await sb.table("user_active_sessions").select("id").eq("token", token).maybe_single().aexecute()
                if not active_check.data:
                    # Auto-heal active session entry for valid active JWT token
                    await sb.table("user_active_sessions").upsert({
                        "user_id": user["id"],
                        "token": token,
                        "created_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
                    }).aexecute()
            except Exception:
                _SUPABASE_SESSION_DISABLED_UNTIL = time.time() + 300.0
            user = _apply_school_header_to_user(request, user)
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

        if time.time() >= _SUPABASE_SESSION_DISABLED_UNTIL:
            try:
                from app.services.supabase_client import get_supabase
                sb = get_supabase()
                active_check = await sb.table("user_active_sessions").select("id").eq("token", token).maybe_single().aexecute()
                if not active_check.data:
                    # Auto-heal active session entry for valid active JWT token
                    await sb.table("user_active_sessions").upsert({
                        "user_id": user["id"],
                        "token": token,
                        "created_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
                    }).aexecute()
            except Exception:
                _SUPABASE_SESSION_DISABLED_UNTIL = time.time() + 300.0

        # 3. Cache the decoded payload for next time
        exp = payload.get("exp", 0)
        if exp:
            await set_cached_payload(token, payload, exp)

        user = _apply_school_header_to_user(request, user)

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
        return {
            "id": cached.get("sub"),
            "school_id": cached.get("school_id"),
            "role": cached.get("role"),
            "class": cached.get("class"),
            "email": cached.get("email"),
        }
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
        return {
            "id": payload.get("sub"),
            "school_id": payload.get("school_id"),
            "role": payload.get("role"),
            "class": payload.get("class"),
            "email": payload.get("email"),
        }
    except JWTError:
        return None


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
# Pre-configured role checkers for common roles
require_teacher = require_role("teacher")
require_student = require_role("student")
require_admin = require_any_role(
    "admin", "super_admin", "director", "principal", "finance", "hr", 
    "transport", "library", "security", "sports", "support", "driver", 
    "hostel", "exam_ctrl"
)

# Strict bulk upload/import permission: ONLY institute admin or super_admin
require_bulk_admin = require_any_role("admin", "super_admin")

# Admin sub-roles
# student_admin: manages student-side data; admin can also access everything.
require_student_admin = require_any_role(
    "admin", "student_admin", "super_admin", "director", "principal", "finance", 
    "hr", "transport", "library", "security", "sports", "support", "driver", 
    "hostel", "exam_ctrl"
)
# teacher_admin: manages teacher-side data; admin can also access everything.
require_teacher_admin = require_any_role(
    "admin", "teacher_admin", "super_admin", "director", "principal", "finance", 
    "hr", "transport", "library", "security", "sports", "support", "driver", 
    "hostel", "exam_ctrl"
)

# exam_access: teachers and administrators who manage examinations and question banks
require_exam_access = require_any_role(
    "teacher", "admin", "super_admin", "director", "principal", "finance", 
    "hr", "transport", "library", "security", "sports", "support", "driver", 
    "hostel", "exam_ctrl", "teacher_admin", "student_admin", "academic_admin"
)
