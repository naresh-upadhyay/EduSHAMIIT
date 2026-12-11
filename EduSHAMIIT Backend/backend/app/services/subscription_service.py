"""
Backend Subscription Feature & Quota Entitlement Service
======================================================
Enforces subscription status (trial, active, grace_period, expired, suspended),
feature entitlements, and student/teacher/user/storage quotas at the backend API layer.
"""

from __future__ import annotations

from typing import Any, Callable, Dict, Optional

from fastapi import Depends, HTTPException

from app.core.platform_security import get_current_institute
from app.services.db_pool import call_sp


async def get_institute_entitlement(institute_id: str, feature_key: Optional[str] = None) -> Dict[str, Any]:
    res = await call_sp(
        "fn_platform_check_institute_entitlement",
        "%s::UUID, %s",
        (institute_id, feature_key),
    )
    if not isinstance(res, dict):
        return {"allowed": False, "status": "unknown", "features": {}, "usage": {}}
    return res


async def ensure_institute_subscription_active(institute_id: str) -> Dict[str, Any]:
    ent = await get_institute_entitlement(institute_id)
    if not ent.get("allowed", False):
        st = ent.get("status", "suspended")
        raise HTTPException(
            status_code=403,
            detail=f"Institute subscription is {st}. Please renew or contact Platform Support.",
        )
    return ent


async def ensure_feature_enabled(institute_id: str, feature_key: str) -> Dict[str, Any]:
    ent = await get_institute_entitlement(institute_id, feature_key)
    if not ent.get("allowed", False):
        raise HTTPException(
            status_code=403,
            detail=f"Institute subscription is {ent.get('status', 'inactive')}. Access blocked.",
        )
    feat = (ent.get("features") or {}).get(feature_key) or ent.get("requested_feature")
    if isinstance(feat, dict) and feat.get("enabled") is False:
        raise HTTPException(
            status_code=403,
            detail=f"Feature '{feature_key}' is not included in your current subscription plan.",
        )
    return ent


async def ensure_quota_available(institute_id: str, quota_key: str, increment: int = 1) -> None:
    ent = await get_institute_entitlement(institute_id, quota_key)
    if not ent.get("allowed", False):
        raise HTTPException(status_code=403, detail=f"Institute subscription is {ent.get('status', 'inactive')}")
    feat = (ent.get("features") or {}).get(quota_key)
    if not isinstance(feat, dict):
        return
    limit_val = feat.get("limit")
    if limit_val is None:
        return
    usage = ent.get("usage") or {}
    current_map = {
        "limit.max_students": int(usage.get("students") or 0),
        "limit.max_teachers": int(usage.get("teachers") or 0),
        "limit.max_users": int(usage.get("users") or 0),
        "limit.max_storage_mb": float(usage.get("storage_mb") or 0),
    }
    current = current_map.get(quota_key, 0)
    if current + increment > float(limit_val):
        raise HTTPException(
            status_code=403,
            detail=f"Plan quota exceeded for {quota_key}: current {current}, limit {limit_val}. Upgrade subscription to add more.",
        )


def require_subscription_feature(feature_key: str) -> Callable:
    async def _dep(institute_id: str = Depends(get_current_institute)) -> str:
        await ensure_feature_enabled(institute_id, feature_key)
        return institute_id

    return _dep
