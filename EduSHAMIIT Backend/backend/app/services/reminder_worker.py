"""
Proactive Deduplicated Notification Reminder Scheduler (EduSHAMIIT Backend)
==========================================================================
Periodically checks for upcoming/overdue actionable items across institutes
and partner tenants, emitting idempotent deep-linked notifications via
`notification_hub` using `dedupe_key`.

Covers:
1. Upcoming institute calendar schedules (starting within next 35 minutes)
2. Upcoming platform calendar events (starting within next 35 minutes)
3. Overdue work items (`work_items`)
4. Overdue platform work items (`platform_work_items`)
5. Overdue student fee invoices (`student_fee_invoices`)
6. Overdue library book loans (`library_borrows`)
7. Overdue partner/institute subscription invoices (`subscription_invoices`)
8. HR policies nearing acknowledgement deadline (`hr_policy_acknowledgements`)
"""
from __future__ import annotations

import asyncio
import logging
from datetime import datetime, timezone
from typing import Dict

from app.services.db_pool import exec_sql
from app.services.notification_hub import emit_notification

logger = logging.getLogger(__name__)


async def _collect_upcoming_schedules() -> int:
    count = 0
    try:
        events = await exec_sql(
            """
            SELECT s.id::TEXT AS id,
                   s.institute_id::TEXT AS institute_id,
                   s.title,
                   s.start_time,
                   s.organizer_id::TEXT AS organizer_id,
                   s.created_by::TEXT AS created_by,
                   COALESCE(
                       ARRAY(
                           SELECT sp.user_id::TEXT
                           FROM public.schedule_participants sp
                           WHERE sp.schedule_id = s.id
                             AND sp.user_id IS NOT NULL
                             AND COALESCE(LOWER(sp.rsvp_status), '') <> 'declined'
                       ),
                       ARRAY[]::TEXT[]
                   ) AS participant_ids
            FROM public.schedules s
            WHERE s.deleted_at IS NULL
              AND COALESCE(LOWER(s.status), '') NOT IN ('cancelled', 'completed', 'done')
              AND s.start_time >= NOW()
              AND s.start_time <= NOW() + make_interval(
                  mins => LEAST(GREATEST(COALESCE(s.reminder_minutes, (s.metadata->>'reminder_minutes')::int, 30), 5), 1440)
              )
            LIMIT 100;
            """
        ) or []
        for ev in events:
            sid = ev.get("id")
            title = (ev.get("title") or "Upcoming Schedule").strip()
            start_dt = ev.get("start_time")
            start_tag = start_dt.strftime("%Y%m%d%H%M") if hasattr(start_dt, "strftime") else str(start_dt)[:16]
            start_label = start_dt.strftime("%H:%M UTC") if hasattr(start_dt, "strftime") else "soon"
            recipients = set(ev.get("participant_ids") or [])
            if ev.get("organizer_id"):
                recipients.add(str(ev["organizer_id"]))
            elif ev.get("created_by"):
                recipients.add(str(ev["created_by"]))
            for uid in recipients:
                if not uid:
                    continue
                nid = await emit_notification(
                    title=f"Starting Soon: {title}",
                    message=f"Your scheduled event '{title}' starts around {start_label}.",
                    notif_type="calendar_schedule",
                    category="Calendar",
                    priority="high",
                    institute_id=ev.get("institute_id"),
                    user_id=uid,
                    reference_id=sid,
                    reference_type="schedule",
                    action_url=f"/admin/calendar?event_id={sid}",
                    portal_scope="admin",
                    dedupe_key=f"rem:sched:{sid}:{uid}:{start_tag}",
                )
                if nid:
                    count += 1
    except Exception as exc:
        logger.debug("[ReminderWorker] schedules sweep skipped: %s", exc)
    return count


async def _collect_upcoming_platform_events() -> int:
    count = 0
    try:
        events = await exec_sql(
            """
            SELECT e.id::TEXT AS id,
                   e.target_institute_id::TEXT AS institute_id,
                   e.title,
                   e.start_at,
                   e.organizer_id::TEXT AS organizer_id,
                   COALESCE(
                       ARRAY(
                           SELECT r.user_id::TEXT
                           FROM public.platform_calendar_rsvps r
                           WHERE r.schedule_id = e.id
                             AND r.user_id IS NOT NULL
                             AND COALESCE(LOWER(r.status), '') <> 'declined'
                       ),
                       ARRAY[]::TEXT[]
                   ) AS participant_ids
            FROM public.platform_calendar_events e
            WHERE e.deleted_at IS NULL
              AND COALESCE(LOWER(e.status), '') NOT IN ('cancelled', 'completed', 'done')
              AND e.start_at >= NOW()
              AND e.start_at <= NOW() + make_interval(
                  mins => LEAST(GREATEST(COALESCE(e.reminder_minutes, 30), 5), 1440)
              )
            LIMIT 100;
            """
        ) or []
        for ev in events:
            eid = ev.get("id")
            title = (ev.get("title") or "Platform Event").strip()
            start_dt = ev.get("start_at")
            start_tag = start_dt.strftime("%Y%m%d%H%M") if hasattr(start_dt, "strftime") else str(start_dt)[:16]
            start_label = start_dt.strftime("%H:%M UTC") if hasattr(start_dt, "strftime") else "soon"
            recipients = set(ev.get("participant_ids") or [])
            if ev.get("organizer_id"):
                recipients.add(str(ev["organizer_id"]))
            for uid in recipients:
                if not uid:
                    continue
                nid = await emit_notification(
                    title=f"Upcoming Platform Event: {title}",
                    message=f"'{title}' begins at {start_label}.",
                    notif_type="calendar_schedule",
                    category="Calendar",
                    priority="high",
                    institute_id=ev.get("institute_id"),
                    user_id=uid,
                    reference_id=eid,
                    reference_type="platform_calendar_event",
                    action_url=f"/platform/calendar?event_id={eid}",
                    portal_scope="platform",
                    dedupe_key=f"rem:pcal:{eid}:{uid}:{start_tag}",
                )
                if nid:
                    count += 1
    except Exception as exc:
        logger.debug("[ReminderWorker] platform calendar sweep skipped: %s", exc)
    return count


async def _collect_overdue_work_items(today_tag: str) -> int:
    count = 0
    try:
        items = await exec_sql(
            """
            SELECT w.id::TEXT AS id,
                   w.institute_id::TEXT AS institute_id,
                   w.title,
                   w.item_number,
                   w.due_date::TEXT AS due_date,
                   ARRAY(
                       SELECT wa.user_id::TEXT
                       FROM public.work_item_assignees wa
                       WHERE wa.work_item_id = w.id
                         AND wa.user_id IS NOT NULL
                   ) AS assignees
            FROM public.work_items w
            WHERE w.deleted_at IS NULL
              AND COALESCE(w.is_archived, FALSE) = FALSE
              AND w.due_date IS NOT NULL
              AND w.due_date < CURRENT_DATE
              AND LOWER(COALESCE(w.status, '')) NOT IN ('done', 'completed', 'closed', 'cancelled', 'resolved', 'archived')
            LIMIT 100;
            """
        ) or []
        for item in items:
            wid = item.get("id")
            code = item.get("item_number") or "Work Item"
            title = (item.get("title") or code).strip()
            due = item.get("due_date") or ""
            for uid in set(item.get("assignees") or []):
                if not uid:
                    continue
                nid = await emit_notification(
                    title=f"Overdue Work: {title}",
                    message=f"{code} passed its due date ({due}) and is still open.",
                    notif_type="work_updated",
                    category="Work",
                    priority="high",
                    institute_id=item.get("institute_id"),
                    user_id=uid,
                    reference_id=wid,
                    reference_type="work_item",
                    action_url=f"/admin/work?item_id={wid}",
                    portal_scope="admin",
                    dedupe_key=f"rem:work:{wid}:{uid}:{today_tag}",
                )
                if nid:
                    count += 1
    except Exception as exc:
        logger.debug("[ReminderWorker] work_items sweep skipped: %s", exc)
    return count


async def _collect_overdue_platform_work(today_tag: str) -> int:
    count = 0
    try:
        items = await exec_sql(
            """
            SELECT p.id::TEXT AS id,
                   p.target_institute_id::TEXT AS institute_id,
                   p.partner_id::TEXT AS partner_id,
                   p.title,
                   p.item_code,
                   p.due_date::DATE::TEXT AS due_date,
                   p.assignee_id::TEXT AS assignee_id,
                   COALESCE(p.assignee_ids::TEXT[], ARRAY[]::TEXT[]) AS assignee_ids
            FROM public.platform_work_items p
            WHERE p.deleted_at IS NULL
              AND p.due_date IS NOT NULL
              AND p.due_date::DATE < CURRENT_DATE
              AND LOWER(COALESCE(p.status, '')) NOT IN ('done', 'completed', 'closed', 'cancelled', 'resolved', 'archived')
            LIMIT 100;
            """
        ) or []
        for item in items:
            wid = item.get("id")
            code = item.get("item_code") or "Task"
            title = (item.get("title") or code).strip()
            due = item.get("due_date") or ""
            recipients = set(item.get("assignee_ids") or [])
            if item.get("assignee_id"):
                recipients.add(str(item["assignee_id"]))
            for uid in recipients:
                if not uid:
                    continue
                nid = await emit_notification(
                    title=f"Overdue Platform Task: {title}",
                    message=f"{code} passed its due date ({due}) and requires attention.",
                    notif_type="work_updated",
                    category="Work",
                    priority="high",
                    institute_id=item.get("institute_id"),
                    partner_id=item.get("partner_id"),
                    user_id=uid,
                    reference_id=wid,
                    reference_type="platform_work_item",
                    action_url=f"/platform/work/board?item_id={wid}",
                    portal_scope="platform",
                    dedupe_key=f"rem:pwork:{wid}:{uid}:{today_tag}",
                )
                if nid:
                    count += 1
    except Exception as exc:
        logger.debug("[ReminderWorker] platform_work_items sweep skipped: %s", exc)
    return count


async def _collect_overdue_student_fees(today_tag: str) -> int:
    count = 0
    try:
        rows = await exec_sql(
            """
            SELECT id::TEXT AS id,
                   institute_id::TEXT AS institute_id,
                   student_id::TEXT AS student_id,
                   invoice_number,
                   title,
                   balance_amount,
                   due_date::DATE::TEXT AS due_date
            FROM public.student_fee_invoices
            WHERE due_date IS NOT NULL
              AND due_date < CURRENT_DATE
              AND COALESCE(balance_amount, 0) > 0
              AND LOWER(COALESCE(status, '')) NOT IN ('paid', 'cancelled', 'void', 'refunded')
              AND student_id IS NOT NULL
            LIMIT 120;
            """
        ) or []
        for inv in rows:
            inv_id = inv.get("id")
            stu_id = inv.get("student_id")
            inv_no = inv.get("invoice_number") or "Fee Invoice"
            bal = inv.get("balance_amount") or 0
            nid = await emit_notification(
                title=f"Overdue Fee Reminder: {inv.get('title') or inv_no}",
                message=f"Invoice {inv_no} (Balance: {bal}) was due on {inv.get('due_date')}. Please pay promptly.",
                notif_type="fee_overdue",
                category="Payments",
                priority="high",
                institute_id=inv.get("institute_id"),
                user_id=stu_id,
                reference_id=inv_id,
                reference_type="student_fee_invoice",
                action_url=f"/student/fees?invoice_id={inv_id}",
                portal_scope="student",
                dedupe_key=f"rem:stufee:{inv_id}:{stu_id}:{today_tag}",
            )
            if nid:
                count += 1
    except Exception as exc:
        logger.debug("[ReminderWorker] student_fee_invoices sweep skipped: %s", exc)
    return count


async def _collect_overdue_library_loans(today_tag: str) -> int:
    count = 0
    try:
        rows = await exec_sql(
            """
            SELECT lb.id::TEXT AS id,
                   lb.institute_id::TEXT AS institute_id,
                   COALESCE(lb.student_id, lm.profile_id)::TEXT AS user_id,
                   COALESCE(b.title, 'Library Book') AS book_title,
                   lb.due_date::DATE::TEXT AS due_date
            FROM public.library_borrows lb
            LEFT JOIN public.library_members lm ON lm.id = lb.member_id
            LEFT JOIN public.library_books b ON b.id = lb.book_id
            WHERE lb.due_date IS NOT NULL
              AND lb.due_date::DATE < CURRENT_DATE
              AND LOWER(COALESCE(lb.status, '')) IN ('issued', 'overdue', 'active', 'borrowed')
              AND COALESCE(lb.student_id, lm.profile_id) IS NOT NULL
            LIMIT 120;
            """
        ) or []
        for loan in rows:
            lid = loan.get("id")
            uid = loan.get("user_id")
            title = loan.get("book_title") or "Library Book"
            due = loan.get("due_date") or ""
            nid = await emit_notification(
                title=f"Overdue Book Return: {title}",
                message=f"'{title}' was due on {due}. Please return or request renewal to avoid late fines.",
                notif_type="library_overdue",
                category="Library",
                priority="high",
                institute_id=loan.get("institute_id"),
                user_id=uid,
                reference_id=lid,
                reference_type="book_loan",
                action_url="/student/library",
                portal_scope="student",
                dedupe_key=f"rem:lib:{lid}:{uid}:{today_tag}",
            )
            if nid:
                count += 1
    except Exception as exc:
        logger.debug("[ReminderWorker] library_borrows sweep skipped: %s", exc)
    return count


async def _collect_overdue_subscription_invoices(today_tag: str) -> int:
    count = 0
    try:
        invoices = await exec_sql(
            """
            SELECT inv.id::TEXT AS id,
                   inv.institute_id::TEXT AS institute_id,
                   inv.invoice_number,
                   inv.total_amount,
                   COALESCE(inv.currency, 'INR') AS currency,
                   inv.due_date::DATE::TEXT AS due_date,
                   inst.partner_id::TEXT AS partner_id
            FROM public.subscription_invoices inv
            LEFT JOIN public.institutes inst ON inst.id = inv.institute_id
            WHERE inv.due_date IS NOT NULL
              AND inv.due_date < NOW()
              AND LOWER(COALESCE(inv.status, '')) IN ('issued', 'pending', 'overdue', 'unpaid')
            LIMIT 80;
            """
        ) or []
        for inv in invoices:
            inv_id = inv.get("id")
            inst_id = inv.get("institute_id")
            inv_no = inv.get("invoice_number") or "Invoice"
            amt = inv.get("total_amount") or 0
            cur = inv.get("currency") or "INR"
            admins = await exec_sql(
                """
                SELECT id::TEXT AS id FROM public.profiles
                WHERE institute_id = %s::UUID
                  AND LOWER(COALESCE(role, '')) IN ('super_admin', 'admin', 'institute_admin', 'director', 'owner', 'accountant')
                LIMIT 10;
                """,
                (inst_id,),
            ) if inst_id else []
            for adm in (admins or []):
                uid = adm.get("id")
                if not uid:
                    continue
                nid = await emit_notification(
                    title=f"Subscription Invoice Overdue: {inv_no}",
                    message=f"Invoice {inv_no} ({cur} {amt}) was due on {inv.get('due_date')}. Please settle payment.",
                    notif_type="fee_overdue",
                    category="Billing",
                    priority="high",
                    institute_id=inst_id,
                    partner_id=inv.get("partner_id"),
                    user_id=uid,
                    reference_id=inv_id,
                    reference_type="subscription_invoice",
                    action_url=f"/platform/billing?invoice_id={inv_id}",
                    portal_scope="platform",
                    dedupe_key=f"rem:subinv:{inv_id}:{uid}:{today_tag}",
                )
                if nid:
                    count += 1
    except Exception as exc:
        logger.debug("[ReminderWorker] subscription_invoices sweep skipped: %s", exc)
    return count


async def _collect_hr_policy_deadlines(today_tag: str) -> int:
    count = 0
    try:
        rows = await exec_sql(
            """
            SELECT a.id::TEXT AS ack_id,
                   a.institute_id::TEXT AS institute_id,
                   a.policy_id::TEXT AS policy_id,
                   a.user_id::TEXT AS user_id,
                   a.deadline::TEXT AS deadline,
                   p.title AS policy_title
            FROM public.hr_policy_acknowledgements a
            JOIN public.hr_policies p ON p.id = a.policy_id
            WHERE COALESCE(p.is_deleted, FALSE) = FALSE
              AND LOWER(COALESCE(p.status, '')) = 'published'
              AND LOWER(COALESCE(a.status, 'pending')) = 'pending'
              AND a.user_id IS NOT NULL
              AND a.deadline IS NOT NULL
              AND a.deadline BETWEEN CURRENT_DATE AND (CURRENT_DATE + 1)
            LIMIT 120;
            """
        ) or []
        for row in rows:
            pid = row.get("policy_id")
            uid = row.get("user_id")
            title = (row.get("policy_title") or "HR Policy").strip()
            deadline = row.get("deadline") or ""
            nid = await emit_notification(
                title=f"Policy Acknowledgement Due: {title}",
                message=f"Please review and acknowledge '{title}' before {deadline}.",
                notif_type="hr_acknowledgement",
                category="hr",
                priority="high",
                institute_id=row.get("institute_id"),
                user_id=uid,
                reference_id=pid,
                reference_type="hr_policy",
                action_url=f"/admin/hr/policies?policy_id={pid}",
                portal_scope="admin",
                dedupe_key=f"rem:hrack:{pid}:{uid}:{today_tag}",
            )
            if nid:
                count += 1
    except Exception as exc:
        logger.debug("[ReminderWorker] hr_policy_acknowledgements sweep skipped: %s", exc)
    return count


async def run_reminder_cycle_once() -> Dict[str, int]:
    """Run one deduplicated pass across all reminder sources and return emitted counts."""
    today_tag = datetime.now(timezone.utc).strftime("%Y%m%d")
    results: Dict[str, int] = {
        "calendar": await _collect_upcoming_schedules(),
        "platform_calendar": await _collect_upcoming_platform_events(),
        "work_overdue": await _collect_overdue_work_items(today_tag),
        "platform_work_overdue": await _collect_overdue_platform_work(today_tag),
        "student_fees_overdue": await _collect_overdue_student_fees(today_tag),
        "library_overdue": await _collect_overdue_library_loans(today_tag),
        "subscription_invoices": await _collect_overdue_subscription_invoices(today_tag),
        "hr_policies": await _collect_hr_policy_deadlines(today_tag),
    }
    total = sum(results.values())
    if total > 0:
        logger.info("[ReminderWorker] Dispatched %s proactive reminders: %s", total, results)
    return results


async def start_reminder_worker(interval_seconds: int = 120) -> None:
    from app.services.db_pool import try_acquire_worker_leader
    if not try_acquire_worker_leader("edushamiit_reminder_worker"):
        return

    async def _loop() -> None:
        await asyncio.sleep(45)
        while True:
            try:
                await run_reminder_cycle_once()
            except Exception as exc:
                logger.warning("[ReminderWorker] Tick failed: %s", exc)
            await asyncio.sleep(max(30, int(interval_seconds or 120)))

    asyncio.create_task(_loop())
