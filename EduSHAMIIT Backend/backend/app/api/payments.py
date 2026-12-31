"""Payments API - Full UPI/Bank payment lifecycle with all realistic fields."""
import uuid
import hmac
import hashlib
import json
import os
from datetime import datetime, timedelta, timezone
from typing import Optional, List
from pydantic import BaseModel
from fastapi import APIRouter, Depends, HTTPException, Request
from app.middleware.auth import get_current_user, require_institute_id, require_module_rbac
from app.services.db_pool import call_sp
from app.services.supabase_client import get_supabase
from app.services.upi_service import generate_upi_link
from app.models import PaymentRequest, PaymentVerifyRequest, PaymentResponse
from app.config import settings

class DirectPaymentRequest(BaseModel):
    fee_id: str
    amount: float
    payment_method: str  # 'upi', 'card', 'netbanking'
    upi_id: Optional[str] = None
    card_number: Optional[str] = None
    card_expiry: Optional[str] = None
    card_cvv: Optional[str] = None
    bank_name: Optional[str] = None
    gateway_payment_id: Optional[str] = None
    gateway_order_id: Optional[str] = None
    gateway_signature: Optional[str] = None
    description: Optional[str] = "EduSHAMIIT Fee Payment"


class BulkPaymentRequest(BaseModel):
    fee_ids: List[str]
    amount: float
    payment_method: str  # 'upi', 'card', 'netbanking'
    upi_id: Optional[str] = None
    card_number: Optional[str] = None
    card_expiry: Optional[str] = None
    card_cvv: Optional[str] = None
    bank_name: Optional[str] = None
    gateway_payment_id: Optional[str] = None
    gateway_order_id: Optional[str] = None
    gateway_signature: Optional[str] = None
    description: Optional[str] = "EduSHAMIIT Bulk Fee Payment"


router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("fee_management.screen.student_fees.view", "fee_management.screen.finance_suite.view", "academic_student_portal.screen.fees.view"),
        create_keys=("fee_management.screen.student_fees.create", "fee_management.screen.finance_suite.create", "academic_student_portal.screen.fees.view"),
        update_keys=("fee_management.screen.student_fees.update", "fee_management.screen.finance_suite.update"),
        delete_keys=("fee_management.screen.student_fees.delete", "fee_management.screen.finance_suite.delete"),
        public_path_suffixes=("/webhook",),
    ))])
MERCHANT_ID    = os.getenv("UPI_MERCHANT_ID",    "eduSHAMIIT@ybl")
MERCHANT_NAME  = os.getenv("UPI_MERCHANT_NAME",  "EduSHAMIIT")
WEBHOOK_SECRET = os.getenv("WEBHOOK_SECRET", "")
DEFAULT_CURRENCY = "INR"
UPI_LINK_TTL_MINS = 30   # UPI links expire in 30 minutes
_FINANCE_STAFF_ROLES = {"super_admin", "admin", "director", "accountant", "finance_manager"}


def generate_transaction_id() -> str:
    """Unique transaction ID: EDU-YYYYMMDDHHMMSS-<8hex>"""
    ts     = datetime.utcnow().strftime("%Y%m%d%H%M%S")
    unique = uuid.uuid4().hex[:8].upper()
    return f"EDU-{ts}-{unique}"


def _verify_webhook_sig(body: str, sig: str) -> bool:
    if not sig or not WEBHOOK_SECRET:
        return False
    expected = hmac.new(WEBHOOK_SECRET.encode(), body.encode(), hashlib.sha256).hexdigest()
    return hmac.compare_digest(sig.strip().lower(), expected.lower())


def _has_verified_gateway_proof(
    gateway_payment_id: Optional[str],
    gateway_order_id: Optional[str],
    gateway_signature: Optional[str],
) -> bool:
    """Verify HMAC-SHA256 gateway order/payment signature using RAZORPAY_SECRET."""
    secret = (settings.RAZORPAY_SECRET or "").strip()
    if not secret or secret == "razorpay_placeholder_secret":
        return False
    if not (gateway_payment_id and gateway_order_id and gateway_signature):
        return False
    msg = f"{gateway_order_id}|{gateway_payment_id}".encode()
    expected = hmac.new(secret.encode(), msg, hashlib.sha256).hexdigest()
    return hmac.compare_digest(gateway_signature.strip().lower(), expected.lower())


# ─── GET /api/payments/history ────────────────────────────────
@router.get("/history", response_model=PaymentResponse)
async def payment_history(
    status: str = None,
    limit:  int = 20,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id)
):
    """Return all payments for the logged-in student."""
    sb = get_supabase()
    q = (sb.table("payments")
           .select("*, fees(fee_type, amount, due_date, description)")
           .eq("institute_id", institute_id)
           .eq("student_id", user["id"])
           .order("created_at", ascending=False)
           .limit(limit))
    if status:
        q = q.eq("status", status)
    result = await q.aexecute()
    return PaymentResponse(
        success=True, institute_id=institute_id,
        data={"payments": result.data or [], "total": len(result.data or [])}
    )


# ─── POST /api/payments/create-upi-link ──────────────────────
@router.post("/create-upi-link", response_model=PaymentResponse)
async def create_upi_link(
    request: PaymentRequest,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id)
):
    """Create a UPI payment link for a fee and persist the transaction record."""
    sb = get_supabase()

    # Fetch & validate the fee
    fee = await (sb.table("fees")
                   .select("*")
                   .eq("id", request.fee_id)
                   .eq("institute_id", institute_id)
                   .maybe_single()
                   .aexecute())
    if not fee.data:
        raise HTTPException(status_code=404, detail="Fee record not found")

    fd = fee.data
    already_paid = float(fd.get("amount_paid") or 0)
    discount     = float(fd.get("discount")    or 0)
    late_fine    = float(fd.get("late_fine")   or 0)
    net_amount   = float(fd["amount"]) + late_fine - discount
    remaining    = max(net_amount - already_paid, 0)

    if remaining <= 0:
        raise HTTPException(status_code=400, detail="This fee is already fully paid")

    amount = min(float(request.amount), remaining)
    if amount <= 0:
        raise HTTPException(status_code=400, detail="Invalid payment amount")

    tx      = generate_transaction_id()
    expires = (datetime.now(timezone.utc) + timedelta(minutes=UPI_LINK_TTL_MINS)).isoformat()
    desc    = request.description or f"{fd.get('fee_type','Fee')} - {fd.get('fee_period','')}"

    # Generate UPI deep link / QR
    upi_link = generate_upi_link(
        merchant_id=MERCHANT_ID, merchant_name=MERCHANT_NAME,
        amount=amount, transaction_id=tx, description=desc
    )

    # Persist full payment record
    payment_row = {
        "institute_id":       institute_id,
        "student_id":      user["id"],
        "fee_id":          request.fee_id,
        "amount":          amount,
        "currency":        DEFAULT_CURRENCY,
        "status":          "pending",
        "payment_method":  "upi",
        "payment_gateway": "upi",
        "transaction_id":  tx,
        "description":     desc,
        "remarks":         f"UPI link generated for {fd.get('fee_type','Fee')}",
        "initiated_by":    user["id"],
        "expires_at":      expires,
        "refund_amount":   0,
        "refund_status":   "none",
        "created_at":      datetime.now(timezone.utc).isoformat(),
    }
    pi = await sb.table("payments").insert(payment_row).aexecute()
    if not pi.data:
        raise HTTPException(status_code=500, detail="Failed to create payment record")

    return PaymentResponse(
        success=True, institute_id=institute_id,
        data={
            "payment_id":      pi.data[0]["id"],
            "transaction_id":  tx,
            "amount":          amount,
            "currency":        DEFAULT_CURRENCY,
            "upi_link":        upi_link,
            "upi_id":          MERCHANT_ID,
            "fee_type":        fd.get("fee_type", "Fee Payment"),
            "fee_period":      fd.get("fee_period"),
            "due_date":        str(fd.get("due_date", "")),
            "remaining_after": remaining - amount,
            "late_fine":       late_fine,
            "discount":        discount,
            "expires_at":      expires,
            "status":          "pending",
            "description":     desc,
        }
    )


# ─── POST /api/payments/verify ────────────────────────────────
@router.post("/verify", response_model=PaymentResponse)
async def verify_payment(
    request: PaymentVerifyRequest,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id)
):
    """Manually verify / update a payment status (e.g. after user confirms UPI)."""
    sb = get_supabase()

    p = await (sb.table("payments")
                 .select("*")
                 .eq("id", request.payment_id)
                 .eq("institute_id", institute_id)
                 .eq("student_id", user["id"])
                 .maybe_single()
                 .aexecute())
    if not p.data:
        raise HTTPException(status_code=404, detail="Payment record not found")

    pd = p.data
    if pd["status"] == "success":
        return PaymentResponse(
            success=True, institute_id=institute_id,
            data={
                "payment_id": pd["id"], "transaction_id": pd["transaction_id"],
                "status": "success", "message": "Payment already verified",
                "verified_at": pd.get("verified_at"),
            }
        )

    if request.status == "success" and (user.get("role") or "").lower() not in _FINANCE_STAFF_ROLES:
        raise HTTPException(
            status_code=403,
            detail="Only finance staff or verified gateway webhooks can mark payments as successful."
        )

    now = datetime.now(timezone.utc).isoformat()
    update_data = {
        "status":              request.status,
        "upi_transaction_id":  request.upi_transaction_id,
        "updated_at":          now,
    }
    if request.status == "success":
        update_data["paid_at"]     = now
        update_data["verified_at"] = now
    elif request.status == "failed":
        update_data["failure_reason"] = getattr(request, "failure_reason", "User reported failure")

    await sb.table("payments").update(update_data).eq("id", request.payment_id).eq("institute_id", institute_id).aexecute()

    # Sync fee status if payment succeeded
    if request.status == "success":
        fee = await (sb.table("fees")
                       .select("*")
                       .eq("id", pd["fee_id"])
                       .eq("institute_id", institute_id)
                       .maybe_single()
                       .aexecute())
        if fee.data:
            fd        = fee.data
            new_paid  = float(fd.get("amount_paid") or 0) + float(pd["amount"])
            net_due   = float(fd["amount"]) + float(fd.get("late_fine") or 0) - float(fd.get("discount") or 0)
            new_status = "paid" if new_paid >= net_due else "partial"
            await sb.table("fees").update({
                "amount_paid": new_paid,
                "status":      new_status,
                "paid_at":     now if new_status == "paid" else None,
                "updated_at":  now,
            }).eq("id", pd["fee_id"]).eq("institute_id", institute_id).aexecute()

    return PaymentResponse(
        success=True, institute_id=institute_id,
        data={
            "payment_id":          pd["id"],
            "transaction_id":      pd["transaction_id"],
            "upi_transaction_id":  request.upi_transaction_id,
            "amount":              pd["amount"],
            "currency":            pd.get("currency", DEFAULT_CURRENCY),
            "status":              request.status,
            "verified_at":         now if request.status == "success" else None,
            "description":         pd.get("description"),
        }
    )


# ─── POST /api/payments/refund ────────────────────────────────
@router.post("/refund", response_model=PaymentResponse)
async def initiate_refund(
    payment_id: str,
    refund_amount: float = None,
    reason: str = None,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id)
):
    """Initiate a partial or full refund for a successful payment."""
    if (user.get("role") or "").lower() not in _FINANCE_STAFF_ROLES:
        raise HTTPException(status_code=403, detail="Only finance administrators can issue payment refunds")
    sb = get_supabase()

    p = await (sb.table("payments")
                 .select("*")
                 .eq("id", payment_id)
                 .eq("institute_id", institute_id)
                 .maybe_single()
                 .aexecute())
    if not p.data:
        raise HTTPException(status_code=404, detail="Payment not found")

    pd = p.data
    if pd["status"] != "success":
        raise HTTPException(status_code=400, detail="Only successful payments can be refunded")

    amount      = float(pd["amount"])
    req_refund  = float(refund_amount) if refund_amount else amount
    already_ref = float(pd.get("refund_amount") or 0)
    max_refund  = amount - already_ref

    if req_refund <= 0 or req_refund > max_refund:
        raise HTTPException(status_code=400, detail=f"Refund amount must be between 0.01 and {max_refund}")

    new_ref_total  = already_ref + req_refund
    refund_status  = "full" if new_ref_total >= amount else "partial"
    new_pay_status = "refunded" if refund_status == "full" else "success"
    now            = datetime.now(timezone.utc).isoformat()

    await sb.table("payments").update({
        "refund_amount":  new_ref_total,
        "refund_status":  refund_status,
        "refund_at":      now,
        "status":         new_pay_status,
        "remarks":        reason or "Refund initiated",
        "updated_at":     now,
    }).eq("id", payment_id).eq("institute_id", institute_id).aexecute()

    # Adjust fee status back on full OR partial refund
    if pd.get("fee_id"):
        fee = await sb.table("fees").select("*").eq("id", pd["fee_id"]).eq("institute_id", institute_id).maybe_single().aexecute()
        if fee.data:
            fd          = fee.data
            new_paid    = max(float(fd.get("amount_paid") or 0) - req_refund, 0)
            fee_status  = "paid" if new_paid >= float(fd["amount"]) else ("partial" if new_paid > 0 else "pending")
            await sb.table("fees").update({
                "amount_paid": new_paid,
                "status":      fee_status,
                "updated_at":  now,
            }).eq("id", pd["fee_id"]).eq("institute_id", institute_id).aexecute()

    try:
        from app.services.notification_hub import emit_notification
        payer_uid = pd.get("user_id") or pd.get("student_id")
        if payer_uid:
            await emit_notification(
                title=f"Payment Refund Processed ({refund_status.title()})",
                message=f"Refund of INR {req_refund:,.2f} has been processed ({reason or 'Refund initiated'}).",
                notif_type="fee_refund",
                category="Finance",
                priority="normal",
                institute_id=institute_id,
                user_id=str(payer_uid),
                reference_id=str(payment_id),
                reference_type="payment_refund",
                action_url="/admin/fees?tab=refunds",
                actor_id=user.get("id"),
                actor_name=user.get("full_name"),
            )
    except Exception:
        pass

    return PaymentResponse(
        success=True, institute_id=institute_id,
        data={
            "payment_id":    payment_id,
            "refund_amount": req_refund,
            "refund_status": refund_status,
            "refund_at":     now,
            "new_status":    new_pay_status,
        }
    )


# ─── POST /api/payments/webhook ──────────────────────────────
@router.post("/webhook")
async def payment_webhook(request: Request):
    """
    Bank/gateway webhook handler.
    Accepts: { transaction_id, status, upi_transaction_id, bank_ref_no,
               gateway_ref_id, gateway_response, amount, currency }
    """
    try:
        body_raw = await request.body()
        if not body_raw:
            raise HTTPException(status_code=400, detail="Empty webhook payload")
        try:
            body = json.loads(body_raw.decode("utf-8"))
        except Exception:
            raise HTTPException(status_code=400, detail="Invalid JSON webhook payload")
        if not isinstance(body, dict):
            raise HTTPException(status_code=422, detail="Webhook payload must be a JSON object")

        # Always require valid HMAC-SHA256 webhook signature
        sig = request.headers.get("X-Webhook-Signature", "")
        if not sig or not _verify_webhook_sig(body_raw.decode(), sig):
            raise HTTPException(status_code=401, detail="Missing or invalid webhook signature")

        tx   = body.get("transaction_id") or body.get("tr") or body.get("orderId")
        utx  = body.get("upi_transaction_id") or body.get("txnId") or body.get("upiTxnId")
        brf  = body.get("bank_ref_no") or body.get("refNo") or body.get("bankReference") or body.get("utr")
        gref = body.get("gateway_ref_id") or body.get("razorpay_payment_id") or body.get("paymentId")
        raw_status = body.get("status", "").lower()

        if not tx:
            raise HTTPException(status_code=400, detail="Missing transaction_id")

        STATUS_MAP = {
            "success": "success", "completed": "success", "captured": "success",
            "failure": "failed", "failed": "failed", "declined": "failed",
            "processing": "processing", "pending": "pending",
            "refunded": "refunded", "cancelled": "cancelled",
        }
        st = STATUS_MAP.get(raw_status, "pending")

        sb = get_supabase()
        p  = await (sb.table("payments")
                      .select("*")
                      .eq("transaction_id", tx)
                      .maybe_single()
                      .aexecute())
        if not p.data:
            return {"status": "received", "message": "Transaction not found", "transaction_id": tx}

        xd  = p.data
        now = datetime.now(timezone.utc).isoformat()

        payload_amount = body.get("amount")
        payload_currency = body.get("currency")
        if payload_amount is not None:
            try:
                if abs(float(payload_amount) - float(xd.get("amount") or 0)) > 0.01:
                    raise HTTPException(status_code=400, detail="Webhook amount mismatch")
            except (TypeError, ValueError):
                raise HTTPException(status_code=400, detail="Invalid webhook amount")
        if payload_currency and str(payload_currency).upper() != str(xd.get("currency") or DEFAULT_CURRENCY).upper():
            raise HTTPException(status_code=400, detail="Webhook currency mismatch")

        if xd["status"] == "success" and st == "success":
            return {"status": "received", "message": "Already processed", "transaction_id": tx}

        # Update payment and fee ledger status atomically via RPC stored procedure
        await sb.rpc("rpc_process_payment_webhook", {
            "p_payment_id": xd["id"],
            "p_transaction_id": tx,
            "p_status": st
        }).aexecute()


        return {
            "status":          "received",
            "transaction_id":  tx,
            "payment_status":  st,
            "upi_txn_id":      utx,
            "bank_ref_no":     brf,
            "processed_at":    now,
        }
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Webhook processing failed: {e}")


@router.post("/pay-direct", response_model=PaymentResponse)
async def pay_direct(
    request: DirectPaymentRequest,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id)
):
    """Process a direct student fee payment (UPI, Card, Net Banking) via stored procedure synced with Admin Fees."""
    tx = generate_transaction_id()
    method = request.payment_method.lower().strip()
    failure_reason = None

    if method == "card":
        if not (request.gateway_payment_id and request.gateway_order_id and request.gateway_signature):
            raise HTTPException(
                status_code=400,
                detail="Direct card PAN/CVV submission is disabled for PCI-DSS compliance. Complete checkout via gateway token/order signature.",
            )
        method_label = "Card"
    elif method == "upi":
        if not request.upi_id or "@" not in request.upi_id:
            failure_reason = "Invalid UPI ID Format"
        method_label = "UPI"
    elif method == "netbanking":
        if not request.bank_name:
            failure_reason = "Bank Name Required"
        method_label = "Direct Bank Transfer (NEFT/RTGS)"
    else:
        raise HTTPException(status_code=400, detail="Unsupported payment method")

    if failure_reason:
        return PaymentResponse(
            success=False,
            institute_id=institute_id,
            data={
                "payment_id": str(uuid.uuid4()),
                "transaction_id": tx,
                "amount": float(request.amount),
                "currency": DEFAULT_CURRENCY,
                "status": "failed",
                "failure_reason": failure_reason,
                "payment_method": request.payment_method,
            },
        )

    if float(request.amount or 0) <= 0:
        raise HTTPException(status_code=400, detail="Payment amount must be greater than zero")

    user_role = (user.get("role") or "").lower()
    is_gateway_verified = (
        user_role in _FINANCE_STAFF_ROLES
        or _has_verified_gateway_proof(
            request.gateway_payment_id,
            request.gateway_order_id,
            request.gateway_signature,
        )
    )
    submit_for_verification = not is_gateway_verified

    res = await call_sp(
        "fn_student_self_pay_fees",
        "%s::UUID, %s::UUID, %s::UUID[], %s::NUMERIC, %s, %s, %s, %s::BOOLEAN",
        (
            institute_id,
            user["id"],
            [request.fee_id] if request.fee_id else None,
            float(request.amount),
            method_label,
            tx,
            request.description or f"Direct payment via {method_label}",
            submit_for_verification,
        ),
    )
    if not res or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("message", "Payment processing failed"))

    receipts = res.get("receipts") or []
    first_rec = receipts[0] if receipts else {}
    return PaymentResponse(
        success=True,
        institute_id=institute_id,
        data={
            "payment_id": first_rec.get("id") or str(uuid.uuid4()),
            "receipt_number": res.get("receipt_number"),
            "transaction_id": res.get("transaction_reference") or tx,
            "amount": float(res.get("total_paid") or request.amount),
            "currency": DEFAULT_CURRENCY,
            "status": "pending_verification" if submit_for_verification else "success",
            "failure_reason": None,
            "fee_type": first_rec.get("invoice_title") or "Fee Payment",
            "fee_period": first_rec.get("invoice_number"),
            "due_date": "",
            "payment_method": request.payment_method,
            "receipts": receipts,
        },
    )


@router.post("/pay-bulk", response_model=PaymentResponse)
async def pay_bulk(
    request: BulkPaymentRequest,
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id)
):
    """Process a bulk payment across multiple student fee invoices via stored procedure synced with Admin Fees."""
    if not request.fee_ids:
        raise HTTPException(status_code=400, detail="No fee IDs provided")

    tx = generate_transaction_id()
    method = request.payment_method.lower().strip()
    failure_reason = None

    if method == "card":
        if not (request.gateway_payment_id and request.gateway_order_id and request.gateway_signature):
            raise HTTPException(
                status_code=400,
                detail="Direct card PAN/CVV submission is disabled for PCI-DSS compliance. Complete checkout via gateway token/order signature.",
            )
        method_label = "Card"
    elif method == "upi":
        if not request.upi_id or "@" not in request.upi_id:
            failure_reason = "Invalid UPI ID Format"
        method_label = "UPI"
    elif method == "netbanking":
        if not request.bank_name:
            failure_reason = "Bank Name Required"
        method_label = "Direct Bank Transfer (NEFT/RTGS)"
    else:
        raise HTTPException(status_code=400, detail="Unsupported payment method")

    if failure_reason:
        return PaymentResponse(
            success=False,
            institute_id=institute_id,
            data={
                "payment_id": str(uuid.uuid4()),
                "transaction_id": tx,
                "amount": float(request.amount),
                "currency": DEFAULT_CURRENCY,
                "status": "failed",
                "failure_reason": failure_reason,
                "payment_method": request.payment_method,
            },
        )

    if float(request.amount or 0) <= 0:
        raise HTTPException(status_code=400, detail="Bulk payment amount must be greater than zero")

    user_role = (user.get("role") or "").lower()
    is_gateway_verified = (
        user_role in _FINANCE_STAFF_ROLES
        or _has_verified_gateway_proof(
            request.gateway_payment_id,
            request.gateway_order_id,
            request.gateway_signature,
        )
    )
    submit_for_verification = not is_gateway_verified

    res = await call_sp(
        "fn_student_self_pay_fees",
        "%s::UUID, %s::UUID, %s::UUID[], %s::NUMERIC, %s, %s, %s, %s::BOOLEAN",
        (
            institute_id,
            user["id"],
            request.fee_ids,
            float(request.amount),
            method_label,
            tx,
            request.description or f"Bulk payment via {method_label}",
            submit_for_verification,
        ),
    )
    if not res or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("message", "Bulk payment processing failed"))

    receipts = res.get("receipts") or []
    first_rec = receipts[0] if receipts else {}
    return PaymentResponse(
        success=True,
        institute_id=institute_id,
        data={
            "payment_id": first_rec.get("id") or str(uuid.uuid4()),
            "receipt_number": res.get("receipt_number"),
            "transaction_id": res.get("transaction_reference") or tx,
            "amount": float(res.get("total_paid") or request.amount),
            "currency": DEFAULT_CURRENCY,
            "status": "pending_verification" if submit_for_verification else "success",
            "failure_reason": None,
            "fee_type": "Outstanding Fees",
            "fee_period": f"{len(receipts)} Invoices Settled",
            "due_date": "",
            "payment_method": request.payment_method,
            "receipts": receipts,
        },
    )

