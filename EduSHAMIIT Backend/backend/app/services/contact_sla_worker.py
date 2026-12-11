"""
Contact Management SLA Reminder & Escalation Background Worker
==============================================================
Periodically calls fn_contact_evaluate_sla_statuses() in PostgreSQL to update
sla_status ('On Track', 'Due Soon', 'Overdue', 'Met') and dispatch approaching-breach
reminders and overdue escalation notifications without blocking request threads.
"""

import asyncio
import json
import logging
from datetime import datetime, timezone

import psycopg2
from psycopg2.extras import RealDictCursor

from app.config import settings

logger = logging.getLogger(__name__)


def _evaluate_sla_sync() -> dict:
    conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=8)
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("SELECT public.fn_contact_evaluate_sla_statuses(NULL) AS res;")
            row = cur.fetchone()
            res = dict(row["res"]) if row and row.get("res") else {}

            reminders = res.get("reminders") or []
            escalations = res.get("escalations") or []

            for item in reminders:
                qid = item.get("id")
                institute_id = item.get("institute_id")
                ref = item.get("reference_number") or ""
                subj = item.get("subject") or ""
                assigned_to = item.get("assigned_to")
                target_user = assigned_to
                if not target_user and institute_id:
                    cur.execute(
                        "SELECT id FROM public.profiles WHERE institute_id = %s AND LOWER(role) IN ('super_admin','admin','director') ORDER BY created_at ASC LIMIT 1;",
                        (institute_id,),
                    )
                    adm = cur.fetchone()
                    target_user = adm["id"] if adm else None

                if institute_id:
                    cur.execute(
                        """
                        INSERT INTO public.notifications (institute_id, user_id, title, body, message, type, category, reference_id, reference_type, priority, status)
                        VALUES (%s, %s, %s, %s, %s, 'contact_sla_reminder', 'CONTACT_SLA', %s, 'contact_query', 'high', 'New');
                        """,
                        (
                            institute_id,
                            target_user,
                            f"SLA Due Soon: {ref}",
                            f"Contact enquiry '{subj}' ({ref}) is approaching its SLA resolution deadline.",
                            f"Contact enquiry '{subj}' ({ref}) is approaching its SLA resolution deadline.",
                            qid,
                        ),
                    )
                cur.execute(
                    "UPDATE public.contact_queries SET sla_reminder_sent_at = NOW() WHERE id = %s;",
                    (qid,),
                )

            for item in escalations:
                qid = item.get("id")
                institute_id = item.get("institute_id")
                ref = item.get("reference_number") or ""
                subj = item.get("subject") or ""
                target_user = None
                if institute_id:
                    cur.execute(
                        """
                        SELECT COALESCE(
                            (SELECT escalation_target_profile_id FROM public.contact_sla_policies WHERE institute_id = %s AND escalation_target_profile_id IS NOT NULL ORDER BY is_default DESC LIMIT 1),
                            (SELECT id FROM public.profiles WHERE institute_id = %s AND LOWER(role) IN ('super_admin','admin','director') ORDER BY created_at ASC LIMIT 1)
                        ) AS uid;
                        """,
                        (institute_id, institute_id),
                    )
                    esc = cur.fetchone()
                    target_user = esc["uid"] if esc else None

                    cur.execute(
                        """
                        INSERT INTO public.notifications (institute_id, user_id, title, body, message, type, category, reference_id, reference_type, priority, status)
                        VALUES (%s, %s, %s, %s, %s, 'contact_sla_overdue', 'CONTACT_SLA', %s, 'contact_query', 'urgent', 'New');
                        """,
                        (
                            institute_id,
                            target_user,
                            f"SLA Overdue Escalation: {ref}",
                            f"Contact enquiry '{subj}' ({ref}) has breached its resolution SLA deadline and has been escalated.",
                            f"Contact enquiry '{subj}' ({ref}) has breached its resolution SLA deadline and has been escalated.",
                            qid,
                        ),
                    )
                cur.execute(
                    """
                    UPDATE public.contact_queries SET sla_escalated_at = NOW() WHERE id = %s;
                    """,
                    (qid,),
                )
                cur.execute(
                    """
                    INSERT INTO public.contact_enquiry_messages (query_id, institute_id, entry_type, is_internal, sender_type, sender_name, subject, body_text, delivery_status)
                    VALUES (%s, %s, 'SYSTEM_EVENT', TRUE, 'SYSTEM', 'SLA Escalation Engine', 'SLA Breached & Escalated', %s, 'LOGGED');
                    """,
                    (qid, institute_id, f"Enquiry {ref} exceeded its SLA resolution deadline and triggered an escalation alert."),
                )

            conn.commit()
            return res
    except Exception as e:
        conn.rollback()
        logger.warning("[Contact SLA Worker] Evaluation failed: %s", e)
        return {"success": False, "error": str(e)}
    finally:
        conn.close()


async def evaluate_contact_sla_once() -> dict:
    return await asyncio.to_thread(_evaluate_sla_sync)


async def start_contact_sla_worker():
    async def _loop():
        await asyncio.sleep(25)
        while True:
            try:
                res = await evaluate_contact_sla_once()
                if res.get("reminders") or res.get("escalations"):
                    logger.info(
                        "[Contact SLA Worker] reminders=%s escalations=%s",
                        len(res.get("reminders") or []),
                        len(res.get("escalations") or []),
                    )
            except Exception as e:
                logger.warning("[Contact SLA Worker] Loop error: %s", e)
            await asyncio.sleep(60)

    asyncio.create_task(_loop())
