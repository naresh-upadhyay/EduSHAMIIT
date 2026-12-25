"""
Contact Management SLA Reminder & Escalation Background Worker
==============================================================
Periodically calls fn_contact_evaluate_sla_statuses() in PostgreSQL to update
sla_status ('On Track', 'Due Soon', 'Overdue', 'Met') and dispatch approaching-breach
reminders and overdue escalation notifications without blocking request threads.
"""

import asyncio
import logging

from app.services.db_pool import call_sp_tx_sync

logger = logging.getLogger(__name__)


def _evaluate_sla_sync() -> dict:
    try:
        res = call_sp_tx_sync("fn_contact_sla_process_batch")
        return dict(res) if isinstance(res, dict) else {}
    except Exception as e:
        logger.warning("[Contact SLA Worker] Evaluation failed: %s", e)
        return {"success": False, "error": str(e)}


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
