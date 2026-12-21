"""
Internal Signed Webhook Receivers from SHAMIIT Master Hub
=========================================================
Receives HMAC-SHA256 signed events from `shamiit.com`:
  1. `POST /api/internal/payment-bridge/webhook` (PAYMENT_INTENT_SETTLED -> settles EduSHAMIIT invoice)
  2. `POST /api/internal/sms-gateway/delivery-event` (SMS_DELIVERY_EVENT -> updates Message Queue status)
  3. `POST /api/internal/identity/session-revoked` (IDENTITY_SESSION_REVOKED -> audit & invalidation)
"""
from __future__ import annotations

import json
import logging
from datetime import datetime, timezone
from typing import Any, Dict, Optional

from fastapi import APIRouter, Header, HTTPException, Request

from app.services.db_pool import exec_sql
from app.services.master_hub_client import verify_master_webhook_signature

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/internal", tags=["SHAMIIT Hub Webhooks"])


async def _parse_verified_webhook(
    request: Request,
    x_shamiit_signature: Optional[str],
) -> Dict[str, Any]:
    raw_body = await request.body()
    if not verify_master_webhook_signature(raw_body, x_shamiit_signature):
        raise HTTPException(status_code=401, detail="Invalid SHAMIIT hub webhook signature")
    try:
        return json.loads(raw_body.decode("utf-8"))
    except Exception:
        raise HTTPException(status_code=400, detail="Malformed webhook JSON payload")


@router.post("/payment-bridge/webhook")
async def receive_master_payment_webhook(
    request: Request,
    x_shamiit_signature: Optional[str] = Header(None, alias="X-Shamiit-Signature"),
):
    payload = await _parse_verified_webhook(request, x_shamiit_signature)
    event_type = str(payload.get("event_type") or "").upper()
    if event_type != "PAYMENT_INTENT_SETTLED":
        return {"success": True, "ignored": event_type}

    org_id = str(payload.get("org_id") or payload.get("institute_id") or "").strip()
    intent_id = str(payload.get("intent_id") or "").strip()
    intent_reference = str(payload.get("intent_reference") or "").strip()
    amount_paise = int(payload.get("amount_paise") or 0)
    utr = str(payload.get("transaction_reference") or intent_reference or "MASTER-BRIDGE").strip()
    receipt_num = str(payload.get("receipt_number") or "").strip() or None
    source_app = str(payload.get("source_app") or "SHAMIIT Payment Bridge").strip()

    # Locate matching intent idempotently in local EduSHAMIIT DB
    rows = await exec_sql(
        """
        SELECT id::text, institute_id::text, student_id::text, invoice_id::text,
               status, receipt_number, total_amount_paise
        FROM public.payment_intents
        WHERE id = NULLIF(%s, '')::uuid
           OR (%s <> '' AND intent_reference = %s)
        LIMIT 1;
        """,
        (intent_id if len(intent_id) >= 32 else "", intent_reference, intent_reference),
    )
    if not rows:
        return {"success": True, "matched": False, "reason": "Local intent not found"}

    local_intent = rows[0]
    local_inst_id = str(local_intent["institute_id"])
    if org_id and org_id.lower() != local_inst_id.lower():
        raise HTTPException(status_code=403, detail="Webhook org_id does not match local intent institute_id")
    eff_institute_id = local_inst_id
    local_intent_id = str(local_intent["id"])

    if str(local_intent.get("status") or "").upper() == "VERIFIED_SUCCESS":
        return {
            "success": True,
            "already_settled": True,
            "intent_id": local_intent_id,
            "receipt_number": local_intent.get("receipt_number"),
        }

    sp_rows = await exec_sql(
        """
        SELECT public.fn_settle_payment_intent_from_bridge(
            %s::UUID, %s::UUID, %s::BIGINT, %s, %s, %s, 'SHAMIIT Payment Bridge'
        ) AS result;
        """,
        (
            eff_institute_id,
            local_intent_id,
            amount_paise if amount_paise > 0 else int(local_intent.get("total_amount_paise") or 0),
            utr,
            receipt_num,
            source_app,
        ),
    )
    sp_res = (sp_rows[0].get("result") if sp_rows else None) or {}
    final_receipt = str(sp_res.get("receipt_number") or receipt_num or local_intent.get("receipt_number") or "")

    try:
        from app.api.payment_bridge import ws_manager
        await ws_manager.broadcast_to_institute(
            eff_institute_id,
            {
                "event": "PAYMENT_CONFIRMED",
                "intent_id": local_intent_id,
                "student_id": local_intent.get("student_id"),
                "amount": round((amount_paise or int(local_intent.get("total_amount_paise") or 0)) / 100.0, 2),
                "amount_paise": amount_paise or int(local_intent.get("total_amount_paise") or 0),
                "receipt_number": final_receipt,
                "utr": utr,
                "wallet_credited": float(sp_res.get("wallet_credited") or 0.0),
                "new_wallet_balance": float(sp_res.get("new_wallet_balance") or 0.0),
                "status": "VERIFIED_SUCCESS",
                "timestamp": datetime.now(timezone.utc).isoformat(),
            },
        )
    except Exception as exc:
        logger.debug(f"[HubWebhook] WS broadcast error: {exc}")

    return {"success": True, "settled": True, "intent_id": local_intent_id, "receipt_number": final_receipt}


@router.post("/sms-gateway/delivery-event")
async def receive_master_sms_delivery_webhook(
    request: Request,
    x_shamiit_signature: Optional[str] = Header(None, alias="X-Shamiit-Signature"),
):
    payload = await _parse_verified_webhook(request, x_shamiit_signature)
    msg_uuid = str(payload.get("message_uuid") or "").strip()
    external_queue_id = str(payload.get("external_queue_id") or "").strip()
    gateway_event = str(payload.get("gateway_event") or "SMS_SENT").upper()
    device_id = str(payload.get("device_id") or "MASTER-SMS-HUB")
    sim_slot = payload.get("sim_slot")
    sub_id = payload.get("subscription_id")
    carrier_name = payload.get("carrier_name")
    failure_reason = payload.get("failure_reason")
    institute_id = str(payload.get("org_id") or "")

    # Try matching by message_uuid first, then fallback via external_queue_id
    lookup_uuid = msg_uuid
    if external_queue_id:
        # Ensure local sms_gateway_messages stays synced if row exists or match directly on message_queue_items
        mq_res = {}
        try:
            sync_rows = await exec_sql(
                """
                SELECT public.fn_mq_sync_sms_gateway_event(
                    %s, %s, %s, %s::INT, %s::INT, %s, %s, %s::JSONB
                ) AS result;
                """,
                (
                    lookup_uuid,
                    gateway_event,
                    device_id,
                    sim_slot,
                    sub_id,
                    carrier_name,
                    failure_reason,
                    json.dumps({"external_queue_id": external_queue_id, "via": "shamiit_master_hub"}),
                ),
            )
            mq_res = (sync_rows[0].get("result") if sync_rows else None) or {}
        except Exception as exc:
            logger.debug(f"[HubWebhook] fn_mq_sync_sms_gateway_event err: {exc}")

        if not mq_res.get("matched"):
            status_map = {
                "SMS_SUBMITTED": "SUBMITTED_TO_PROVIDER",
                "SMS_SENT": "SENT",
                "SMS_DELIVERED": "DELIVERED",
                "SMS_FAILED": "FAILED",
            }
            target_st = status_map.get(gateway_event, "SENT")
            await exec_sql(
                """
                UPDATE public.message_queue_items
                SET status = %s,
                    provider_message_id = COALESCE(provider_message_id, NULLIF(%s, '')),
                    failure_message = COALESCE(%s, failure_message),
                    sent_at = CASE WHEN %s IN ('SENT', 'DELIVERED') THEN COALESCE(sent_at, NOW()) ELSE sent_at END,
                    delivered_at = CASE WHEN %s = 'DELIVERED' THEN COALESCE(delivered_at, NOW()) ELSE delivered_at END,
                    updated_at = NOW()
                WHERE id = NULLIF(%s, '')::uuid
                  AND (%s = '' OR institute_id = NULLIF(%s, '')::uuid)
                  AND deleted_at IS NULL;
                """,
                (target_st, msg_uuid, failure_reason, target_st, target_st, external_queue_id, institute_id or "", institute_id or ""),
                fetch=False,
            )

        try:
            from app.api.message_queue import mq_ws_manager
            if institute_id:
                await mq_ws_manager.broadcast(
                    institute_id,
                    {
                        "type": "QUEUE_STATUS_CHANGED",
                        "queue_id": external_queue_id,
                        "channel": "SMS",
                        "status": mq_res.get("status") or gateway_event.replace("SMS_", ""),
                        "gateway_event": gateway_event,
                    },
                )
        except Exception:
            pass

    return {"success": True, "synced": True, "gateway_event": gateway_event, "message_uuid": msg_uuid}


@router.post("/identity/session-revoked")
async def receive_master_session_revoked(
    request: Request,
    x_shamiit_signature: Optional[str] = Header(None, alias="X-Shamiit-Signature"),
):
    payload = await _parse_verified_webhook(request, x_shamiit_signature)
    email = str(payload.get("email") or "").strip().lower()
    if email:
        try:
            await exec_sql(
                """
                UPDATE public.platform_admin_sessions SET is_active = FALSE, revoked_at = NOW()
                WHERE LOWER(email) = LOWER(%s) AND is_active = TRUE;
                """,
                (email,),
                fetch=False,
            )
        except Exception:
            pass
    return {"success": True, "revoked_email": email}
