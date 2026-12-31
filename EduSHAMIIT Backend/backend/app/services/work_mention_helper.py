"""
Work Item Comment @Mention Notification & Email Helper
====================================================
Parses explicit `mentioned_user_ids` and `@Full Name` / `@email` mentions in
work item comments, emits in-app notifications via `notification_hub`, and
dispatches email alerts via `EmailService`.
"""

from __future__ import annotations

import asyncio
import html
import logging
import re
from typing import Any, Dict, Iterable, List, Optional

from app.services.db_pool import exec_sql
from app.services.email_service import EmailService
from app.services.notification_hub import emit_notification

logger = logging.getLogger(__name__)


def _send_email_safe(to_email: str, subject: str, html_body: str) -> None:
    try:
        EmailService().send_email(
            to_email=to_email,
            subject=subject,
            html_content=html_body,
        )
    except Exception as exc:
        logger.warning("[WorkMention] Failed to send mention email to %s: %s", to_email, exc)


def match_mentioned_users(
    comment_text: str,
    candidate_users: List[Dict[str, Any]],
    explicit_user_ids: Optional[Iterable[str]] = None,
    actor_id: Optional[str] = None,
) -> List[Dict[str, Any]]:
    """Resolve mentioned user records from explicit IDs and `@name` / `@email` tokens."""
    if not candidate_users:
        return []

    matched: Dict[str, Dict[str, Any]] = {}
    explicit_set = {str(u).strip().lower() for u in (explicit_user_ids or []) if str(u).strip()}
    text_lower = (comment_text or "").lower()
    actor_str = str(actor_id or "").strip().lower()

    sorted_candidates = sorted(
        candidate_users,
        key=lambda u: len(str(u.get("full_name") or "").strip()),
        reverse=True,
    )

    for u in sorted_candidates:
        uid = str(u.get("id") or "").strip()
        if not uid:
            continue
        uid_lower = uid.lower()
        if uid_lower == actor_str:
            continue

        full_name = str(u.get("full_name") or "").strip()
        email = str(u.get("email") or "").strip()
        matched_here = uid_lower in explicit_set

        if not matched_here and full_name:
            needle = f"@{full_name.lower()}"
            idx = text_lower.find(needle)
            while idx != -1:
                end_idx = idx + len(needle)
                if end_idx >= len(text_lower) or not (text_lower[end_idx].isalnum() or text_lower[end_idx] == "_"):
                    matched_here = True
                    break
                idx = text_lower.find(needle, idx + 1)

        if not matched_here and email:
            local_part = email.split("@", 1)[0].strip().lower()
            if f"@{email.lower()}" in text_lower or (local_part and re.search(rf"@{re.escape(local_part)}(?!\w)", text_lower)):
                matched_here = True

        if matched_here and uid not in matched:
            matched[uid] = u

    return list(matched.values())


async def notify_comment_mentions(
    *,
    item_id: str,
    comment_text: str,
    actor: Optional[Dict[str, Any]],
    mentioned_user_ids: Optional[Iterable[str]] = None,
    is_platform_work: bool = False,
    institute_id: Optional[str] = None,
    partner_id: Optional[str] = None,
    is_root: bool = True,
) -> List[Dict[str, Any]]:
    """Notify mentioned users in-app and via email. Never raises on notification/email failure."""
    clean_body = (comment_text or "").strip()
    if not clean_body or ("@" not in clean_body and not mentioned_user_ids):
        return []

    actor_id = str((actor or {}).get("id") or "").strip() or None
    actor_name = str((actor or {}).get("full_name") or (actor or {}).get("name") or (actor or {}).get("email") or "A teammate").strip()

    try:
        if is_platform_work:
            item_rows = await exec_sql(
                "SELECT item_code AS item_number, title FROM public.platform_work_items WHERE id = %s::UUID LIMIT 1;",
                (item_id,),
            ) or []
            candidate_rows = await exec_sql(
                """
                SELECT id::TEXT AS id, COALESCE(full_name, email, 'User') AS full_name, email
                FROM public.platform_users
                WHERE deleted_at IS NULL
                  AND COALESCE(LOWER(status), 'active') = 'active'
                  AND (%s::BOOLEAN OR partner_id = %s::UUID);
                """,
                (bool(is_root), partner_id),
            ) or []
            action_url = f"/platform/work/board?item_id={item_id}"
            portal_scope = "platform"
        else:
            item_rows = await exec_sql(
                "SELECT item_number, title FROM public.work_items WHERE id = %s::UUID LIMIT 1;",
                (item_id,),
            ) or []
            candidate_rows = await exec_sql(
                """
                SELECT id::TEXT AS id, COALESCE(full_name, email, 'User') AS full_name, email
                FROM public.profiles
                WHERE (%s::UUID IS NULL OR institute_id = %s::UUID)
                  AND UPPER(COALESCE(status, 'ACTIVE')) NOT IN ('DELETED', 'INACTIVE', 'ARCHIVED');
                """,
                (institute_id, institute_id),
            ) or []
            action_url = f"/admin/work-management/board?item_id={item_id}"
            portal_scope = "all"
    except Exception as exc:
        logger.warning("[WorkMention] Failed querying candidates for item %s: %s", item_id, exc)
        return []

    item_num = str(item_rows[0].get("item_number") or "") if item_rows else ""
    item_title = str(item_rows[0].get("title") or "Work Item") if item_rows else "Work Item"
    item_label = f"{item_num}: {item_title}".strip(": ")

    targets = match_mentioned_users(
        clean_body,
        candidate_rows,
        explicit_user_ids=mentioned_user_ids,
        actor_id=actor_id,
    )
    if not targets:
        return []

    preview = clean_body if len(clean_body) <= 180 else clean_body[:177] + "..."
    title = f"{actor_name} mentioned you in {item_num or 'Work Item'}"
    message = f'"{preview}" on {item_label}'

    for user_row in targets:
        target_id = str(user_row.get("id") or "")
        target_email = str(user_row.get("email") or "").strip()
        target_name = str(user_row.get("full_name") or "User").strip()

        try:
            await emit_notification(
                institute_id=None if is_platform_work else institute_id,
                user_id=target_id,
                title=title,
                message=message,
                notif_type="mention",
                category="Work Management",
                priority="normal",
                reference_id=item_id,
                reference_type="work_item",
                action_url=action_url,
                portal_scope=portal_scope,
                actor_id=actor_id,
                actor_name=actor_name,
                partner_id=partner_id,
                metadata={
                    "item_id": item_id,
                    "item_number": item_num,
                    "mentioned_by": actor_name,
                },
            )
        except Exception as exc:
            logger.warning("[WorkMention] In-app notify error for %s: %s", target_id, exc)

        if target_email and "@" in target_email:
            safe_actor = html.escape(actor_name)
            safe_target = html.escape(target_name)
            safe_item = html.escape(item_label)
            safe_comment = html.escape(clean_body).replace("\n", "<br/>")
            subject = f"[EduSHAMIIT] {actor_name} mentioned you on {item_num or item_title}"
            html_body = (
                f"<p>Hi {safe_target},</p>"
                f"<p><strong>{safe_actor}</strong> mentioned you in a comment on <strong>{safe_item}</strong>:</p>"
                f"<blockquote style='border-left:3px solid #2563EB;padding-left:12px;color:#334155;'>{safe_comment}</blockquote>"
                f"<p>Open EduSHAMIIT Work Management to view and reply.</p>"
            )
            try:
                asyncio.create_task(asyncio.to_thread(_send_email_safe, target_email, subject, html_body))
            except RuntimeError:
                _send_email_safe(target_email, subject, html_body)

    return [{"id": str(t["id"]), "full_name": t.get("full_name"), "email": t.get("email")} for t in targets]
