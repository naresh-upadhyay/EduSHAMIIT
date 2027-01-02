"""
Calendar Schedule Email Notification Dispatcher
=============================================
Asynchronously resolves all assigned recipients (specific individuals,
role groups, class/sections, or all-institution users) and dispatches
branded invitation / update emails using Vault-configured SMTP via EmailService.
Never blocks schedule creation latency and gracefully skips if SMTP is not set.
"""

from __future__ import annotations

import asyncio
import html
import logging
import os
import re
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Set
from zoneinfo import ZoneInfo

logger = logging.getLogger(__name__)

_EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")


def _safe_uuid(val: Any) -> Optional[str]:
    if not val:
        return None
    s = str(val).strip()
    if s.lower() in ("", "all", "null", "none", "undefined"):
        return None
    try:
        return str(uuid.UUID(s))
    except Exception:
        return None


def _fmt_dt(val: Any, tz_name: str = "Asia/Kolkata") -> str:
    if not val:
        return "TBD"
    try:
        s = str(val).strip()
        if s.endswith("Z"):
            s = s[:-1] + "+00:00"
        dt = datetime.fromisoformat(s)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        try:
            tz = ZoneInfo(tz_name or "Asia/Kolkata")
        except Exception:
            tz = ZoneInfo("Asia/Kolkata")
        return dt.astimezone(tz).strftime("%d %b %Y, %I:%M %p %Z")
    except Exception:
        return str(val)


async def resolve_schedule_recipient_emails(
    schedule_data: Dict[str, Any],
    payload: Optional[Dict[str, Any]] = None,
    *,
    institute_id: Optional[str] = None,
    partner_id: Optional[str] = None,
    actor_email: Optional[str] = None,
) -> List[Dict[str, str]]:
    """Collect unique `{email, name}` recipients from individuals, roles, classes & sections."""
    from app.services.db_pool import exec_sql

    payload = payload or {}
    merged = {**schedule_data}
    participants = (
        payload.get("participants")
        or merged.get("participants")
        or []
    )
    if not isinstance(participants, list):
        participants = []

    emails_map: Dict[str, str] = {}

    def _add(email_raw: Any, name_raw: Any = None) -> None:
        if not email_raw:
            return
        em = str(email_raw).strip().lower()
        if not _EMAIL_RE.match(em):
            return
        if em not in emails_map:
            emails_map[em] = str(name_raw or "").strip() or em.split("@")[0]

    user_ids: Set[str] = set()
    roles: Set[str] = set()
    class_names: Set[str] = set()
    section_ids: Set[str] = set()
    include_all_staff = False

    raw_uids = list(payload.get("target_user_ids") or merged.get("target_user_ids") or [])
    for u in raw_uids:
        su = _safe_uuid(u)
        if su:
            user_ids.add(su)

    for p in participants:
        if not isinstance(p, dict):
            continue
        _add(p.get("email"), p.get("full_name") or p.get("name"))
        su = _safe_uuid(p.get("user_id") or p.get("id"))
        if su:
            user_ids.add(su)
        tr = str(p.get("target_role") or "").strip().lower()
        if tr:
            if tr in ("all", "all_users", "everyone"):
                include_all_staff = True
            else:
                roles.add(tr)
        tc = str(p.get("target_class") or "").strip()
        if tc:
            class_names.add(tc)
        sid = _safe_uuid(p.get("section_id"))
        if sid:
            section_ids.add(sid)

    for tr in (payload.get("target_roles") or merged.get("target_roles") or []):
        s = str(tr or "").strip().lower()
        if s in ("all", "all_users", "everyone"):
            include_all_staff = True
        elif s:
            roles.add(s)

    for tc in (payload.get("target_classes") or merged.get("target_classes") or []):
        s = str(tc or "").strip()
        if s:
            class_names.add(s)

    for cs in (payload.get("target_class_sections") or merged.get("target_class_sections") or []):
        if isinstance(cs, dict):
            sid = _safe_uuid(cs.get("section_id"))
            if sid:
                section_ids.add(sid)
            cn = str(cs.get("class_name") or "").strip()
            if cn:
                class_names.add(cn)

    aud_type = str(payload.get("audience_type") or merged.get("audience_type") or "").strip().lower()
    if aud_type in ("all", "all_users", "all_institution", "institute_wide"):
        include_all_staff = True

    inst_uuid = _safe_uuid(institute_id or merged.get("institute_id"))
    part_uuid = _safe_uuid(partner_id or merged.get("partner_id"))

    if user_ids:
        uid_list = list(user_ids)
        try:
            rows = await exec_sql(
                """
                SELECT DISTINCT LOWER(TRIM(email)) AS email, COALESCE(NULLIF(TRIM(full_name), ''), email) AS full_name
                FROM (
                    SELECT email, full_name FROM public.platform_users WHERE id = ANY(%s::uuid[]) AND deleted_at IS NULL AND email IS NOT NULL
                    UNION ALL
                    SELECT email, full_name FROM public.profiles WHERE id = ANY(%s::uuid[]) AND email IS NOT NULL
                    UNION ALL
                    SELECT email, full_name FROM public.central_identities WHERE id = ANY(%s::uuid[]) AND email IS NOT NULL
                ) u
                WHERE TRIM(email) <> ''
                """,
                (uid_list, uid_list, uid_list),
            ) or []
            for r in rows:
                _add(r.get("email"), r.get("full_name"))
        except Exception as exc:
            logger.debug("[CalEmail] user_ids lookup note: %s", exc)

    if roles or include_all_staff:
        role_list = list(roles)
        if inst_uuid:
            try:
                rows = await exec_sql(
                    """
                    SELECT DISTINCT LOWER(TRIM(email)) AS email, COALESCE(NULLIF(TRIM(full_name), ''), email) AS full_name
                    FROM public.profiles
                    WHERE institute_id = %s::uuid
                      AND LOWER(COALESCE(status, 'active')) = 'active'
                      AND email IS NOT NULL AND TRIM(email) <> ''
                      AND (%s OR LOWER(TRIM(COALESCE(role, ''))) = ANY(%s::text[]))
                    LIMIT 250
                    """,
                    (inst_uuid, include_all_staff, role_list),
                ) or []
                for r in rows:
                    _add(r.get("email"), r.get("full_name"))
            except Exception as exc:
                logger.debug("[CalEmail] profiles role lookup note: %s", exc)

        try:
            rows = await exec_sql(
                """
                SELECT DISTINCT LOWER(TRIM(pu.email)) AS email, COALESCE(NULLIF(TRIM(pu.full_name), ''), pu.email) AS full_name
                FROM public.platform_users pu
                LEFT JOIN public.platform_roles pr ON pr.id = pu.role_id
                WHERE pu.deleted_at IS NULL
                  AND COALESCE(pu.status, 'active') = 'active'
                  AND pu.email IS NOT NULL AND TRIM(pu.email) <> ''
                  AND (%s::uuid IS NULL OR pu.partner_id = %s::uuid)
                  AND (
                      %s
                      OR LOWER(TRIM(COALESCE(pr.code, pr.name, ''))) = ANY(%s::text[])
                      OR LOWER(TRIM(COALESCE(pu.designation, ''))) = ANY(%s::text[])
                  )
                LIMIT 250
                """,
                (part_uuid, part_uuid, include_all_staff, role_list, role_list),
            ) or []
            for r in rows:
                _add(r.get("email"), r.get("full_name"))
        except Exception as exc:
            logger.debug("[CalEmail] platform_users role lookup note: %s", exc)

    if inst_uuid and (class_names or section_ids):
        try:
            rows = await exec_sql(
                """
                SELECT DISTINCT LOWER(TRIM(email)) AS email, COALESCE(NULLIF(TRIM(full_name), ''), email) AS full_name
                FROM public.profiles
                WHERE institute_id = %s::uuid
                  AND LOWER(COALESCE(status, 'active')) = 'active'
                  AND email IS NOT NULL AND TRIM(email) <> ''
                  AND (
                      section_id = ANY(%s::uuid[])
                      OR "class" = ANY(%s::text[])
                  )
                LIMIT 250
                """,
                (inst_uuid, list(section_ids) if section_ids else [], list(class_names) if class_names else []),
            ) or []
            for r in rows:
                _add(r.get("email"), r.get("full_name"))
        except Exception:
            pass

    return [{"email": em, "name": nm} for em, nm in emails_map.items()]


def _build_schedule_email_html(
    schedule_data: Dict[str, Any],
    recipient_name: str,
    *,
    is_update: bool,
    portal_url: Optional[str] = None,
) -> str:
    title = html.escape(str(schedule_data.get("title") or "Scheduled Event"))
    category = html.escape(str(schedule_data.get("category") or schedule_data.get("schedule_type") or "Schedule"))
    tz_name = str(schedule_data.get("timezone") or "Asia/Kolkata")
    start_fmt = html.escape(_fmt_dt(schedule_data.get("start_time"), tz_name))
    end_fmt = html.escape(_fmt_dt(schedule_data.get("end_time"), tz_name))
    location = html.escape(str(schedule_data.get("location") or ""))
    meeting_url = str(schedule_data.get("meeting_url") or schedule_data.get("virtual_meeting_url") or "").strip()
    organizer = html.escape(str(schedule_data.get("organizer_name") or "EduSHAMIIT Calendar"))
    desc = html.escape(str(schedule_data.get("description") or "").strip())
    action_label = "Schedule Updated" if is_update else "New Calendar Invitation"
    greeting = html.escape(recipient_name or "Member")
    cta_url = html.escape(portal_url or "/admin/calendar")

    loc_row = f"<p style='margin:6px 0;color:#334155;'><strong>Location:</strong> {location}</p>" if location else ""
    meet_row = (
        f"<p style='margin:6px 0;color:#334155;'><strong>Meeting Link:</strong> "
        f"<a href='{html.escape(meeting_url)}' style='color:#0f766e;'>{html.escape(meeting_url)}</a></p>"
        if meeting_url
        else ""
    )
    desc_block = (
        f"<div style='margin-top:14px;padding:12px 14px;background:#f8fafc;border-left:3px solid #0f766e;"
        f"border-radius:6px;color:#334155;font-size:13px;line-height:1.5;'>{desc}</div>"
        if desc
        else ""
    )

    return f"""
    <div style="font-family:Arial,Helvetica,sans-serif;max-width:600px;margin:0 auto;border:1px solid #e2e8f0;border-radius:12px;overflow:hidden;background:#ffffff;">
      <div style="background:linear-gradient(135deg,#0f766e,#10b981);padding:20px 24px;color:#ffffff;">
        <div style="font-size:11px;font-weight:700;letter-spacing:0.8px;text-transform:uppercase;opacity:0.88;">{action_label} • {category}</div>
        <h2 style="margin:6px 0 0;font-size:20px;line-height:1.3;">{title}</h2>
      </div>
      <div style="padding:22px 24px;">
        <p style="margin:0 0 14px;color:#0f172a;font-size:14px;">Hi <strong>{greeting}</strong>,</p>
        <p style="margin:0 0 16px;color:#475569;font-size:13.5px;">
          {"A schedule you are assigned to has been updated." if is_update else "You have been assigned/invited to the following schedule."}
        </p>
        <div style="padding:14px 16px;background:#f8fafc;border:1px solid #e2e8f0;border-radius:10px;font-size:13.5px;">
          <p style="margin:4px 0;color:#334155;"><strong>Starts:</strong> {start_fmt}</p>
          <p style="margin:4px 0;color:#334155;"><strong>Ends:</strong> {end_fmt}</p>
          <p style="margin:4px 0;color:#334155;"><strong>Organizer:</strong> {organizer}</p>
          {loc_row}
          {meet_row}
        </div>
        {desc_block}
        <div style="margin-top:20px;">
          <a href="{cta_url}" style="display:inline-block;padding:10px 18px;background:#0f766e;color:#ffffff;text-decoration:none;border-radius:8px;font-weight:700;font-size:13px;">
            View in Calendar
          </a>
        </div>
      </div>
    </div>
    """


async def dispatch_schedule_invitation_emails(
    schedule_data: Dict[str, Any],
    payload: Optional[Dict[str, Any]] = None,
    *,
    institute_id: Optional[str] = None,
    partner_id: Optional[str] = None,
    actor_email: Optional[str] = None,
    is_update: bool = False,
    portal_url: Optional[str] = None,
) -> Dict[str, Any]:
    """Resolve schedule assignees and dispatch invitation/update emails in background."""
    try:
        if not isinstance(schedule_data, dict) or not schedule_data:
            return {"sent": 0, "failed": 0, "recipients": 0}
        recipients = await resolve_schedule_recipient_emails(
            schedule_data,
            payload,
            institute_id=institute_id,
            partner_id=partner_id,
            actor_email=actor_email,
        )
        if not recipients:
            return {"sent": 0, "failed": 0, "recipients": 0}

        if os.getenv("TESTING") == "1":
            logger.info("[CalEmail TESTING] Would dispatch %s schedule email(s) to %s", len(recipients), [r["email"] for r in recipients])
            return {"sent": len(recipients), "failed": 0, "recipients": len(recipients), "emails": [r["email"] for r in recipients]}

        from app.services.email_service import email_service

        title = str(schedule_data.get("title") or "Scheduled Event")
        subject = f"{'Updated Schedule' if is_update else 'Calendar Invitation'}: {title}"
        sent = 0
        failed = 0
        for rec in recipients:
            html_body = _build_schedule_email_html(
                schedule_data,
                rec["name"],
                is_update=is_update,
                portal_url=portal_url,
            )
            try:
                ok = await asyncio.to_thread(
                    email_service.send_email,
                    rec["email"],
                    subject,
                    html_body,
                )
                if ok:
                    sent += 1
                else:
                    failed += 1
            except Exception as send_err:
                logger.warning("[CalEmail] Failed sending to %s: %s", rec["email"], send_err)
                failed += 1
        logger.info("[CalEmail] Dispatched schedule %s emails: sent=%s failed=%s total=%s", schedule_data.get("id"), sent, failed, len(recipients))
        return {"sent": sent, "failed": failed, "recipients": len(recipients)}
    except Exception as exc:
        logger.warning("[CalEmail] Dispatch warning: %s", exc)
        return {"sent": 0, "failed": 0, "recipients": 0, "error": str(exc)}
