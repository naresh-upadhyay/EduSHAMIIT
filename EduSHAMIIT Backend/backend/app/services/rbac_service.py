"""
Dynamic RBAC Service
====================
Provides fast Redis + in-process generation-cached resolution of effective
role/user permissions (Modules -> Screens -> Tabs -> Features -> CRUD + Scopes),
backing PostgreSQL stored procedures `fn_rbac_*`.
"""

import json
import logging
import time
from typing import Any, Dict, Iterable, List, Optional, Tuple

from app.cache.redis_client import get_redis
from app.services.db_pool import call_sp

logger = logging.getLogger(__name__)

# Fast local 5s L1 cache keyed by (gen, institute_id, user_id, role_name)
_L1_CACHE: Dict[Tuple[int, str, str, str], Tuple[float, Dict[str, Any]]] = {}
_L1_TTL_SEC = 5.0
_L2_TTL_SEC = 180
_GEN_KEY = "rbac:gen"
_LOCAL_GEN = 1

# Legacy permission aliases -> canonical catalog keys so existing checks transition seamlessly
LEGACY_PERMISSION_ALIASES: Dict[str, List[str]] = {
    # Attendance
    "attendance.view": ["attendance.screen.main.view", "attendance.screen.main.read"],
    "attendance.take": ["attendance.feature.mark_attendance", "attendance.screen.main.create"],
    "attendance.edit": ["attendance.screen.main.update"],
    "attendance.override_locked": ["attendance.feature.override_locked"],
    "attendance.staff": ["attendance.screen.main.tab.staff.view"],
    "attendance.leave.view": ["attendance.screen.main.tab.leaves.view"],
    "attendance.leave.approve": ["attendance.feature.approve_leave"],
    "attendance.settings": ["attendance.screen.main.tab.settings.view"],
    "attendance.settings.edit": ["attendance.feature.edit_settings"],
    "attendance.bulk": ["attendance.screen.main.tab.bulk.view", "attendance.feature.bulk_import"],
    "attendance.export": ["attendance.feature.export"],
    "attendance.report": ["attendance.screen.main.tab.insights.view"],
    "attendance.insights": ["attendance.screen.main.tab.insights.view"],
    "attendance.audit": ["audit_logs.screen.main.view"],
    # Live Chat
    "live_chat.view": ["live_chat.screen.main.view", "live_chat.screen.main.read"],
    "live_chat.reply": ["live_chat.feature.reply"],
    "live_chat.handover_ai": ["live_chat.feature.ai_handover"],
    "live_chat.assign": ["live_chat.feature.assign_agent"],
    "live_chat.block_visitor": ["live_chat.feature.block_visitor"],
    "live_chat.manage_agents": ["live_chat.screen.main.tab.agents_teams.view", "live_chat.feature.manage_agents_teams"],
    "live_chat.manage_settings": ["live_chat.screen.main.tab.settings.view", "live_chat.screen.main.tab.auto_assignment.view"],
    "live_chat.manage_kb": ["live_chat.screen.main.tab.knowledge_base.view", "live_chat.screen.main.tab.canned_responses.view", "live_chat.feature.manage_kb_canned"],
    "live_chat.manage_widget": ["live_chat.screen.main.tab.widget_setup.view"],
    "live_chat.manage_ai": ["live_chat.screen.main.tab.ai_assistant.view", "live_chat.screen.main.tab.automation.view"],
    "live_chat.view_reports": ["live_chat.screen.main.tab.reports.view"],
    "live_chat.view_audit": ["live_chat.screen.main.tab.audit_log.view"],
    "live_chat.export": ["live_chat.feature.export"],
    # Contact Queries
    "contact_queries.view": ["contact_management.screen.main.view", "contact_management.screen.main.read"],
    "contact_queries.view_all": ["contact_management.screen.main.tab.inbox.view"],
    "contact_queries.manage_status": ["contact_management.screen.main.update"],
    "contact_queries.assign": ["contact_management.feature.assign"],
    "contact_queries.reply": ["contact_management.feature.reply"],
    "contact_queries.internal_notes": ["contact_management.feature.internal_notes"],
    "contact_queries.bulk_actions": ["contact_management.feature.bulk_actions"],
    "contact_queries.manage_config": ["contact_management.screen.main.tab.settings.view", "contact_management.screen.main.tab.channels.view"],
    "contact_queries.manage_templates": ["contact_management.screen.main.tab.auto_replies.view"],
    "contact_queries.manage_sla": ["contact_management.feature.manage_sla"],
    "contact_queries.view_reports": ["contact_management.screen.main.tab.reports.view"],
    "contact_queries.view_audit": ["contact_management.screen.main.tab.audit_log.view"],
    "contact_queries.export": ["contact_management.feature.export"],
    # Message Queue
    "message_queue.view": ["notices.screen.main.tab.message_queue.view"],
    "message_queue.create": ["notices.screen.main.create"],
    "message_queue.edit": ["notices.screen.main.update"],
    "message_queue.send": ["notices.feature.send_mq"],
    "message_queue.schedule": ["notices.feature.send_mq"],
    "message_queue.cancel": ["notices.feature.send_mq"],
    "message_queue.retry": ["notices.feature.send_mq"],
    "message_queue.manage_config": ["notices.feature.manage_mq_config"],
    "message_queue.manage_rate_limits": ["notices.feature.manage_mq_config"],
    "message_queue.manage_schedules": ["notices.feature.send_mq"],
    "message_queue.view_reports": ["notices.screen.main.tab.message_queue.view"],
    "message_queue.export": ["notices.screen.main.tab.message_queue.view"],
    # Leaderboard & XP
    "xp.view": ["leaderboard_xp.screen.main.view", "leaderboard_xp.screen.main.read"],
    "xp.award": ["leaderboard_xp.feature.award_xp"],
    "xp.reverse": ["leaderboard_xp.feature.reverse_xp"],
    "xp.approve": ["leaderboard_xp.feature.approve_rewards"],
    "xp.settings.manage": ["leaderboard_xp.feature.manage_rules", "leaderboard_xp.screen.main.tab.settings.view"],
    "xp.competitions.manage": ["leaderboard_xp.screen.main.tab.competitions.view", "leaderboard_xp.screen.main.update"],
    "xp.goals.manage": ["leaderboard_xp.screen.main.tab.goals.view", "leaderboard_xp.screen.main.update"],
    "xp.achievements.manage": ["leaderboard_xp.screen.main.tab.achievements.view", "leaderboard_xp.screen.main.update"],
    "xp.rewards.manage": ["leaderboard_xp.screen.main.tab.rewards.view", "leaderboard_xp.feature.approve_rewards"],
    "xp.rewards.redeem": ["leaderboard_xp.screen.main.tab.rewards.view"],
    "xp.analytics.export": ["leaderboard_xp.feature.export"],
    # Approvals
    "approvals.view": ["approvals.screen.main.view", "approvals.screen.main.read"],
    "approvals.decide": ["approvals.feature.decide", "approvals.screen.main.update"],
    # Website CMS
    "website_cms.view": ["website_cms.screen.main.view", "website_cms.screen.main.read"],
    "website_cms.create": ["website_cms.screen.main.create"],
    "website_cms.edit": ["website_cms.screen.main.update"],
    "website_cms.delete": ["website_cms.screen.main.delete"],
}


async def _get_generation() -> int:
    try:
        rc = get_redis()
        if rc:
            val = await rc.get(_GEN_KEY)
            if val is not None:
                return int(val)
            await rc.set(_GEN_KEY, str(_LOCAL_GEN), nx=True)
    except Exception:
        pass
    return _LOCAL_GEN


async def invalidate_rbac_cache() -> None:
    """O(1) cross-worker invalidation on role publish/update/user-override."""
    global _LOCAL_GEN
    _LOCAL_GEN += 1
    _L1_CACHE.clear()
    try:
        rc = get_redis()
        if rc:
            await rc.set(_GEN_KEY, "1", nx=True)
            new_gen = await rc.incr(_GEN_KEY)
            _LOCAL_GEN = max(_LOCAL_GEN, int(new_gen))
    except Exception:
        pass


async def get_effective_permissions(
    user_id: Optional[str],
    institute_id: Optional[str] = None,
    role_name: Optional[str] = None,
    role_id: Optional[str] = None,
) -> Dict[str, Any]:
    """Resolve effective permissions + scopes for a user via Redis L2 + Postgres SP."""
    gen = await _get_generation()
    l1_key = (gen, str(institute_id or ""), str(user_id or ""), str(role_name or ""))
    now = time.time()
    hit = _L1_CACHE.get(l1_key)
    if hit and (now - hit[0] < _L1_TTL_SEC):
        return hit[1]

    redis_key = f"rbac:eff:{gen}:{institute_id or 'global'}:{user_id or 'anon'}:{role_name or 'none'}"
    try:
        rc = get_redis()
        if rc:
            raw = await rc.get(redis_key)
            if raw:
                parsed = json.loads(raw)
                _L1_CACHE[l1_key] = (now, parsed)
                return parsed
    except Exception:
        pass

    try:
        eff = await call_sp(
            "fn_rbac_get_effective_permissions",
            "%s::UUID, %s::UUID, %s, %s::UUID, %s::BOOLEAN",
            (user_id, institute_id, role_name, role_id, False),
        )
        if isinstance(eff, dict):
            _L1_CACHE[l1_key] = (now, eff)
            if len(_L1_CACHE) > 2000:
                _L1_CACHE.clear()
            try:
                rc = get_redis()
                if rc:
                    await rc.setex(redis_key, _L2_TTL_SEC, json.dumps(eff, default=str))
            except Exception:
                pass
            return eff
    except Exception as e:
        logger.warning(f"[RBAC] fn_rbac_get_effective_permissions fallback: {e}")

    # Graceful safe fallback if migrations 641-643 not yet applied
    is_root = (role_name or "").lower() in ("super_admin", "superadmin")
    return {
        "role_id": role_id,
        "role_name": role_name or "unknown",
        "is_system_root": is_root,
        "portal_access": ["ADMIN", "ACADEMIC", "DRIVER"] if is_root else ["ADMIN"],
        "default_scope": "ALL_INSTITUTES" if is_root else "INSTITUTE",
        "perm_version": 1,
        "allowed_keys": ["*"] if is_root else [],
        "denied_keys": [],
        "scopes_by_key": {},
        "screens": [],
        "tabs": [],
        "features": [],
        "routes": [],
        "crud": {},
    }


def _match_single_key(key: str, allowed: set, denied: set) -> bool:
    if key in denied:
        return False
    if key in allowed or "*" in allowed:
        return True
    for alias in LEGACY_PERMISSION_ALIASES.get(key, ()):
        if alias in denied:
            return False
        if alias in allowed:
            return True
    return False


def has_permission(
    user: Optional[Dict[str, Any]],
    *permission_keys: str,
    require_all: bool = False,
) -> bool:
    """Evaluate dynamic permissions against loaded user context."""
    if not isinstance(user, dict) or not permission_keys:
        return False
    if user.get("is_system_root") is True:
        return True
    allowed = set(user.get("permissions") or [])
    if "*" in allowed:
        return True
    denied = set(user.get("denied_permissions") or [])

    if require_all:
        return all(_match_single_key(k, allowed, denied) for k in permission_keys)
    return any(_match_single_key(k, allowed, denied) for k in permission_keys)


def get_scope(user: Optional[Dict[str, Any]], permission_key: str, fallback: str = "INSTITUTE") -> str:
    if not isinstance(user, dict):
        return fallback
    if user.get("is_system_root") is True:
        return "ALL_INSTITUTES"
    scopes = user.get("scopes") or {}
    if permission_key in scopes:
        return str(scopes[permission_key])
    for alias in LEGACY_PERMISSION_ALIASES.get(permission_key, ()):
        if alias in scopes:
            return str(scopes[alias])
    return str(user.get("default_scope") or fallback)
