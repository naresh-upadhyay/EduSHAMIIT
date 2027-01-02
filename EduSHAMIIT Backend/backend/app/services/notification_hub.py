"""
Unified Notification Hub Service for EduSHAMIIT Backend API.
Provides centralized, tenant-isolated, deduplicated in-app notification emission
and deep-link resolution across Work, Calendar, Messages, Approvals, Fees,
Transport, Exams, Notices, Hostel, Library, Support, and Partner Operations.
"""
from __future__ import annotations

import asyncio
import json
import logging
import os
import select
import threading
import uuid
from collections import deque
from datetime import datetime, timezone
from typing import Any, Dict, Iterable, List, Optional

from app.services.db_pool import exec_sql

logger = logging.getLogger(__name__)
_RECENT_PUB_IDS: deque = deque(maxlen=512)
_PG_NOTIFY_STARTED = False


async def _mark_notif_published(nid: str) -> bool:
    """Return True if this notification ID has NOT been broadcast yet (single-flight Redis + local dedupe)."""
    if not nid:
        return True
    if nid in _RECENT_PUB_IDS:
        return False
    _RECENT_PUB_IDS.append(nid)
    try:
        from app.cache.redis_client import get_redis
        rc = get_redis()
        if rc is not None:
            ok = await rc.set(f"rt:notif_pub:{nid}", "1", ex=120, nx=True)
            return bool(ok)
    except Exception:
        pass
    return True


async def _dispatch_notification_push(payload: Dict[str, Any]) -> None:
    nid = str(payload.get("id") or "").strip()
    ev_name = str(payload.get("_event") or "notification.created").strip()
    dedupe_key = f"{ev_name}:{nid}" if nid else ""
    if dedupe_key and not await _mark_notif_published(dedupe_key):
        return
    try:
        from app.services.realtime_bus import publish_user_event, publish_org_event
        inst_id = _safe_uuid(payload.get("institute_id"))
        if ev_name == "message.created":
            sender_id = _safe_uuid(payload.get("sender_id"))
            receiver_id = _safe_uuid(payload.get("receiver_id"))
            group_id = _safe_uuid(payload.get("group_id"))
            targets = [u for u in (sender_id, receiver_id) if u]
            if group_id and inst_id:
                await publish_org_event(inst_id, "message.created", payload)
            elif targets:
                await publish_user_event(targets, "message.created", payload)
            return

        uid = _safe_uuid(payload.get("user_id"))
        portal_scope = str(payload.get("portal_scope") or "all").strip().lower()
        if uid:
            await publish_user_event([uid], "notification.created", payload)
        elif portal_scope == "platform":
            await publish_org_event(None, "notification.created", payload)
        elif inst_id:
            await publish_org_event(inst_id, "notification.created", payload)
    except Exception:
        pass


def start_notification_pg_notify_listener() -> None:
    """Zero-poll PostgreSQL LISTEN notification_created bridge pushing newly inserted rows to RealtimeBus."""
    global _PG_NOTIFY_STARTED
    if _PG_NOTIFY_STARTED or os.environ.get("TESTING") == "1":
        return
    try:
        loop = asyncio.get_running_loop()
    except RuntimeError:
        return
    _PG_NOTIFY_STARTED = True

    def _run_listener() -> None:
        import time as _t
        import psycopg2
        from app.services.db_pool import get_direct_dsn
        while True:
            conn = None
            try:
                conn = psycopg2.connect(get_direct_dsn(), connect_timeout=5)
                conn.set_isolation_level(psycopg2.extensions.ISOLATION_LEVEL_AUTOCOMMIT)
                with conn.cursor() as cur:
                    cur.execute("LISTEN notification_created;")
                while True:
                    if select.select([conn], [], [], 30.0) == ([], [], []):
                        continue
                    conn.poll()
                    while conn.notifies:
                        note = conn.notifies.pop(0)
                        try:
                            data = json.loads(note.payload or "{}")
                        except Exception:
                            continue
                        if isinstance(data, dict) and data.get("id"):
                            data.setdefault("severity", data.get("priority") or "normal")
                            try:
                                asyncio.run_coroutine_threadsafe(_dispatch_notification_push(data), loop)
                            except Exception:
                                pass
            except Exception as exc:
                logger.debug("[NotificationHub] pg_notify listener reconnecting: %s", exc)
                _t.sleep(3.0)
            finally:
                if conn is not None:
                    try:
                        conn.close()
                    except Exception:
                        pass

    t = threading.Thread(target=_run_listener, name="pg-notify-notifications", daemon=True)
    t.start()


def _safe_uuid(val: Any) -> Optional[str]:
    if not val:
        return None
    s = str(val).strip()
    if not s or s.lower() in ("none", "null", "undefined"):
        return None
    try:
        return str(uuid.UUID(s))
    except Exception:
        return None


def resolve_action_url(
    reference_type: Optional[str] = None,
    reference_id: Optional[str] = None,
    notif_type: Optional[str] = None,
    category: Optional[str] = None,
    portal_scope: str = "all",
    metadata: Optional[Dict[str, Any]] = None,
) -> str:
    meta = metadata or {}
    explicit = str(meta.get("action_url") or "").strip()
    if explicit:
        return explicit

    ref_type = (reference_type or "").strip().lower()
    ntype = (notif_type or "").strip().lower()
    cat = (category or "").strip().lower()
    scope = (portal_scope or "all").strip().lower()
    ref = _safe_uuid(reference_id) or str(meta.get("entity_id") or "").strip() or None
    tab = str(meta.get("tab") or "").strip() or None

    if scope == "platform":
        if ref_type in ("platform_work_item", "platform_work_comment", "work_item") or ntype in ("work_assigned", "work_updated", "work_comment", "work_approval"):
            return f"/platform/work/board?item_id={ref}" if ref else "/platform/work/board"
        if ref_type in ("platform_calendar_event", "platform_calendar_rsvp", "schedule", "calendar_event") or ntype in ("calendar_schedule", "calendar_invite", "calendar_rsvp"):
            return f"/platform/calendar?event_id={ref}" if ref else "/platform/calendar"
        if ref_type in ("platform_message_thread", "platform_message", "message") or ntype in ("platform_message", "message", "direct_message"):
            return f"/platform/messages?chat_id={ref}" if ref else "/platform/messages"
        if ref_type in ("it_support_ticket", "ticket", "support_ticket") or ntype in ("ticket", "support_ticket"):
            return f"/platform/tickets?ticket_id={ref}" if ref else "/platform/tickets"
        if ref_type in ("support_session", "support_access_approval"):
            return f"/platform/support-sessions/{ref}" if ref else "/platform/support-sessions"
        if ref_type in ("institute", "partner"):
            return f"/platform/institutes/{ref}" if ref else "/platform/institutes"
        if ref_type in ("platform_announcement", "announcement") or cat == "announcement":
            return f"/platform/announcements?notice_id={ref}" if ref else "/platform/announcements"
        if ref_type in ("leave_application", "leave") or ntype in ("leave_request", "leave_decision"):
            return f"/admin/attendance?tab=2&leave_id={ref}" if ref else "/admin/attendance?tab=2"
        return "/platform/notifications"

    if scope in ("student", "parent"):
        if ref_type in ("transport", "route", "trip", "stop", "vehicle_live_alert") or cat in ("transport", "trip_updates", "delays", "route_changes", "emergency") or ntype in ("transport", "trip_updates", "bus_stoppage"):
            return f"/student/transport?trip_id={ref}" if ref else "/student/transport"
        if ref_type in ("student_fee_invoice", "payment_intent", "fee") or cat in ("payments", "fee") or ntype in ("fee_pending", "fee_overdue", "payment_received"):
            return f"/student/fees?invoice_id={ref}" if ref else "/student/fees"
        if ref_type in ("group_message", "direct_message", "message") or ntype in ("message", "direct_message", "group_message"):
            return f"/student/messaging?chat_id={ref}" if ref else "/student/messaging"
        if ref_type in ("work_item", "homework", "assignment") or ntype in ("work_assigned", "homework"):
            return f"/student/work?item_id={ref}" if ref else "/student/work"
        if ref_type in ("exam", "exam_result") or ntype in ("exam", "exam_result", "result_published"):
            return f"/student/exams/result/{ref}" if ref else "/student/results"
        if ref_type in ("leave_application", "hostel_leave_outing_request") or ntype in ("leave_decision", "hostel_outing"):
            return f"/student/leave-application?id={ref}" if ref else "/student/leave-application"
        if ref_type in ("notice", "announcement") or cat in ("announcement", "notice"):
            return f"/student/notices?notice_id={ref}" if ref else "/student/notices"
        if ref_type in ("schedule", "calendar_event") or ntype in ("calendar_schedule", "calendar_invite"):
            return f"/student/calendar?event_id={ref}" if ref else "/student/calendar"
        return "/student/alerts-notifications"

    if ref_type in ("group_message", "direct_message", "message") or ntype in ("message", "direct_message", "group_message"):
        return f"/admin/messaging?chat_id={ref}" if ref else "/admin/messaging"
    if ref_type in ("live_chat", "live_chat_conversation") or ntype == "live_chat":
        return f"/admin/live-chat?conv_id={ref}" if ref else "/admin/live-chat"
    if ref_type in ("work_item", "work_item_comment", "work_approval", "homework") or ntype in ("work_assigned", "work_updated", "work_comment", "work_approval", "homework"):
        return f"/admin/work?item_id={ref}" if ref else "/admin/work"
    if ref_type in ("schedule", "calendar_event", "schedule_participant") or ntype in ("calendar_schedule", "calendar_invite", "calendar_rsvp"):
        return f"/admin/calendar?event_id={ref}" if ref else "/admin/calendar"
    if ref_type in ("leave_application", "leave") or ntype in ("leave_request", "leave_decision"):
        return f"/admin/attendance?tab=2&leave_id={ref}" if ref else "/admin/attendance?tab=2"
    if ref_type in ("document_approval", "user_document"):
        return f"/admin/documents?doc_id={ref}" if ref else "/admin/documents"
    if ref_type in ("hr_document", "hr_policy", "hr_acknowledgement") or cat == "hr":
        return f"/admin/hr/policies?policy_id={ref}" if ref else "/admin/hr/policies"
    if ref_type in ("recruitment", "candidate", "interview", "onboarding"):
        return f"/admin/hr/recruitment?id={ref}" if ref else "/admin/hr/recruitment"
    if ref_type in ("space_booking", "booking"):
        return f"/admin/space-booking?booking_id={ref}" if ref else "/admin/space-booking"
    if ref_type in ("maintenance_request",):
        return f"/admin/maintenance?request_id={ref}" if ref else "/admin/maintenance"
    if ref_type in ("hostel_leave_outing_request", "hostel_complaint", "hostel_refund"):
        return f"/admin/hostel?tab={tab}" if tab else "/admin/hostel"
    if ref_type in ("library_request", "book_loan"):
        return "/admin/library"
    if ref_type in ("transport", "route", "trip", "vehicle_live_alert") or cat in ("transport", "trip_updates", "delays", "route_changes"):
        return f"/admin/vehicle-dashboard?trip_id={ref}" if ref else "/admin/vehicle-dashboard"
    if ref_type in ("notice", "announcement") or cat in ("announcement", "notice") or ntype in ("announcement", "notice", "notice_approval"):
        return f"/admin/notices?notice_id={ref}" if ref else "/admin/notices"
    if ref_type in ("student_fee_invoice", "payment_intent", "fee", "voucher", "budget") or cat in ("payments", "finance") or ntype in ("fee_pending", "fee_overdue", "payment_received", "payment_verification", "voucher_approval"):
        q = []
        if tab:
            q.append(f"tab={tab}")
        if ref:
            q.append(f"id={ref}")
        return f"/admin/payments{'?' + '&'.join(q) if q else ''}"
    if ref_type in ("exam", "exam_result"):
        return f"/admin/results-assessment?examId={ref}" if ref else "/admin/results-assessment"
    if ref_type in ("it_support_ticket", "ticket") or ntype in ("ticket", "support_ticket"):
        return f"/admin/tickets?ticket_id={ref}" if ref else "/admin/tickets"
    if ref_type in ("contact_query", "website_enquiry") or ntype in ("contact_query", "inquiry"):
        return f"/admin/parent-requests?query_id={ref}" if ref else "/admin/parent-requests"
    return "/admin/alerts-notifications"


async def emit_notification(
    *,
    title: str,
    message: str,
    notif_type: str = "general",
    category: str = "General",
    priority: str = "normal",
    institute_id: Optional[str] = None,
    user_id: Optional[str] = None,
    reference_id: Optional[str] = None,
    reference_type: Optional[str] = None,
    action_url: Optional[str] = None,
    portal_scope: str = "all",
    actor_id: Optional[str] = None,
    actor_name: Optional[str] = None,
    partner_id: Optional[str] = None,
    metadata: Optional[Dict[str, Any]] = None,
    dedupe_key: Optional[str] = None,
) -> Optional[str]:
    if not (title or "").strip():
        return None
    resolved_url = (action_url or "").strip() or resolve_action_url(
        reference_type=reference_type,
        reference_id=reference_id,
        notif_type=notif_type,
        category=category,
        portal_scope=portal_scope,
        metadata=metadata,
    )
    try:
        rows = await exec_sql(
            """
            SELECT notification_id, was_created
            FROM public.fn_emit_notification_tracked(
                %s::UUID, %s::UUID, %s, %s, %s, %s, %s,
                %s::UUID, %s, %s, %s, %s::UUID, %s, %s::UUID, %s::JSONB, %s
            );
            """,
            (
                _safe_uuid(institute_id),
                _safe_uuid(user_id),
                title.strip(),
                (message or title).strip(),
                notif_type or "general",
                category or "General",
                (priority or "normal").lower(),
                _safe_uuid(reference_id),
                reference_type,
                resolved_url,
                portal_scope or "all",
                _safe_uuid(actor_id),
                actor_name,
                _safe_uuid(partner_id),
                json.dumps(metadata or {}),
                dedupe_key,
            ),
        )
        if rows and rows[0].get("notification_id"):
            nid = str(rows[0]["notification_id"])
            was_created = bool(rows[0].get("was_created", True))
            if was_created:
                prio_clean = (priority or "normal").lower()
                msg_clean = (message or title).strip()
                evt_payload = {
                    "id": nid,
                    "institute_id": _safe_uuid(institute_id),
                    "user_id": _safe_uuid(user_id),
                    "title": title.strip(),
                    "body": msg_clean,
                    "message": msg_clean,
                    "notif_type": notif_type or "general",
                    "category": category or "General",
                    "priority": prio_clean,
                    "severity": prio_clean,
                    "reference_id": _safe_uuid(reference_id),
                    "reference_type": reference_type,
                    "action_url": resolved_url,
                    "portal_scope": portal_scope or "all",
                    "is_read": False,
                    "status": "Unread",
                    "created_at": datetime.now(timezone.utc).isoformat(),
                    "metadata": metadata or {},
                }
                await _dispatch_notification_push(evt_payload)
            return nid
    except Exception as exc:
        logger.warning("[NotificationHub] emit_notification failed (%s): %s", notif_type, exc)
    return None


async def emit_role_notifications(
    *,
    institute_id: Optional[str],
    roles: Iterable[str] = (),
    permission_keys: Iterable[str] = (),
    title: str,
    message: str,
    notif_type: str = "general",
    category: str = "System",
    priority: str = "normal",
    reference_id: Optional[str] = None,
    reference_type: Optional[str] = None,
    action_url: Optional[str] = None,
    portal_scope: str = "admin",
    exclude_user_id: Optional[str] = None,
    metadata: Optional[Dict[str, Any]] = None,
    partner_id: Optional[str] = None,
) -> int:
    if not (title or "").strip():
        return 0
    resolved_url = (action_url or "").strip() or resolve_action_url(
        reference_type=reference_type,
        reference_id=reference_id,
        notif_type=notif_type,
        category=category,
        portal_scope=portal_scope,
        metadata=metadata,
    )
    try:
        rows = await exec_sql(
            """
            SELECT public.fn_emit_role_notifications(
                %s::UUID, %s::TEXT[], %s::TEXT[], %s, %s, %s, %s, %s,
                %s::UUID, %s, %s, %s, %s::UUID, %s::JSONB, %s::UUID
            ) AS cnt;
            """,
            (
                _safe_uuid(institute_id),
                [str(r) for r in roles if r],
                [str(p) for p in permission_keys if p],
                title.strip(),
                (message or title).strip(),
                notif_type or "general",
                category or "System",
                (priority or "normal").lower(),
                _safe_uuid(reference_id),
                reference_type,
                resolved_url,
                portal_scope or "admin",
                _safe_uuid(exclude_user_id),
                json.dumps(metadata or {}),
                _safe_uuid(partner_id),
            ),
        )
        cnt = int(rows[0]["cnt"]) if rows and rows[0].get("cnt") is not None else 0
        if cnt > 0:
            try:
                from app.services.realtime_bus import publish_org_event
                await publish_org_event(
                    _safe_uuid(institute_id) if portal_scope != "platform" else None,
                    "notification.created",
                    {"title": title.strip(), "notif_type": notif_type, "action_url": resolved_url, "portal_scope": portal_scope},
                )
            except Exception:
                pass
        return cnt
    except Exception as exc:
        logger.warning("[NotificationHub] emit_role_notifications failed (%s): %s", notif_type, exc)
        return 0


async def emit_batch_notifications(
    *,
    user_ids: Iterable[str],
    title: str,
    message: str,
    notif_type: str = "general",
    category: str = "General",
    priority: str = "normal",
    institute_id: Optional[str] = None,
    reference_id: Optional[str] = None,
    reference_type: Optional[str] = None,
    action_url: Optional[str] = None,
    portal_scope: str = "all",
    actor_id: Optional[str] = None,
    actor_name: Optional[str] = None,
    partner_id: Optional[str] = None,
    metadata: Optional[Dict[str, Any]] = None,
    exclude_user_id: Optional[str] = None,
) -> int:
    seen = set()
    ex = _safe_uuid(exclude_user_id)
    sent = 0
    for raw_uid in user_ids:
        uid = _safe_uuid(raw_uid)
        if not uid or uid == ex or uid in seen:
            continue
        seen.add(uid)
        nid = await emit_notification(
            title=title,
            message=message,
            notif_type=notif_type,
            category=category,
            priority=priority,
            institute_id=institute_id,
            user_id=uid,
            reference_id=reference_id,
            reference_type=reference_type,
            action_url=action_url,
            portal_scope=portal_scope,
            actor_id=actor_id,
            actor_name=actor_name,
            partner_id=partner_id,
            metadata=metadata,
        )
        if nid:
            sent += 1
    return sent


async def mark_notification_read_for_user(
    notification_id: str,
    user_id: str,
    is_read: bool = True,
    status: Optional[str] = None,
) -> bool:
    nid = _safe_uuid(notification_id)
    uid = _safe_uuid(user_id)
    if not nid or not uid:
        return False
    try:
        rows = await exec_sql(
            "SELECT public.fn_mark_notification_read_for_user(%s::UUID, %s::UUID, %s::BOOLEAN, %s) AS ok;",
            (nid, uid, bool(is_read), status),
        )
        ok = bool(rows and rows[0].get("ok"))
        if ok:
            try:
                from app.services.realtime_bus import publish_user_event
                await publish_user_event([uid], "notification.updated", {"id": nid, "is_read": bool(is_read)})
            except Exception:
                pass
        return ok
    except Exception as exc:
        logger.warning("[NotificationHub] mark_read failed: %s", exc)
        return False
