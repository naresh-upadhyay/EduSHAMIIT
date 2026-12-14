"""
Platform Subscription Plans, Entitlements, Invoices & Verified Webhook Billing
==============================================================================
"""

from __future__ import annotations

import csv
import hashlib
import hmac
import io
import json
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request
from fastapi.responses import StreamingResponse
from pydantic import BaseModel

from app.config import settings
from app.core.platform_security import (
    enforce_platform_institute_scope,
    record_platform_audit,
    require_platform_permission,
)
from app.services.db_pool import call_sp

router = APIRouter(tags=["Platform Subscriptions & Billing"])


class PlanUpsertRequest(BaseModel):
    plan_id: Optional[str] = None
    name: str
    code: str
    plan_type: str = "erp"
    description: Optional[str] = None
    price_per_month: float = 0.0
    price_per_year: float = 0.0
    discount_percent: float = 0.0
    offer_text: Optional[str] = None
    trial_days: int = 14
    grace_period_days: int = 7
    max_students: int = 500
    max_teachers: int = 50
    max_users: int = 600
    max_storage_mb: int = 5120
    is_active: bool = True
    features: List[str] = []
    plan_features: Optional[List[Dict[str, Any]]] = None


class SubscriptionTransitionRequest(BaseModel):
    action: str  # activate | renew | upgrade | downgrade | grace_period | cancel | expire
    plan_code: Optional[str] = None
    billing_cycle: Optional[str] = None
    reason: Optional[str] = None


class FeatureOverrideRequest(BaseModel):
    feature_key: str
    is_enabled: Optional[bool] = None
    limit_override: Optional[int] = None
    reason: Optional[str] = None
    expires_at: Optional[str] = None


class InvoiceCreateRequest(BaseModel):
    institute_id: str
    plan_id: Optional[str] = None
    billing_cycle: str = "monthly"
    subtotal: float
    tax_amount: float = 0.0
    discount_amount: float = 0.0
    notes: Optional[str] = None


class ManualPaymentRequest(BaseModel):
    institute_id: str
    invoice_id: Optional[str] = None
    gateway: str = "bank_transfer"
    reference_id: str
    amount: float
    status: str = "captured"
    failure_reason: Optional[str] = None


class PlanCloneRequest(BaseModel):
    code: Optional[str] = None
    name: Optional[str] = None


class PlanStatusToggleRequest(BaseModel):
    is_active: bool


class InvoiceStatusUpdateRequest(BaseModel):
    status: str
    notes: Optional[str] = None


@router.get("/subscriptions")
async def list_subscriptions_and_plans(
    search: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    plan_code: Optional[str] = Query(None),
    sort_by: str = Query("current_period_end"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("ASC"),
    _: dict = Depends(require_platform_permission("platform.subscriptions.read")),
):
    sd = "DESC" if (sort_dir or sort_order or "ASC").upper() == "DESC" else "ASC"
    data = await call_sp("fn_platform_list_subscriptions", "%s, %s, %s, %s, %s", (search, status, plan_code, sort_by or "current_period_end", sd))
    return {"success": True, "data": data or {"subscriptions": [], "plans": [], "features_catalog": []}}


@router.post("/subscriptions/plans")
async def create_or_update_plan(
    body: PlanUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage")),
):
    res = await call_sp(
        "fn_platform_upsert_plan",
        "%s::UUID, %s, %s, %s, %s, %s::NUMERIC, %s::NUMERIC, %s::NUMERIC, %s, %s::INT, %s::INT, %s::INT, %s::INT, %s::INT, %s::INT, %s::BOOLEAN, %s::JSONB, %s::JSONB, %s::UUID",
        (
            body.plan_id,
            body.name,
            body.code,
            body.plan_type,
            body.description,
            body.price_per_month,
            body.price_per_year,
            body.discount_percent,
            body.offer_text,
            body.trial_days,
            body.grace_period_days,
            body.max_students,
            body.max_teachers,
            body.max_users,
            body.max_storage_mb,
            body.is_active,
            json.dumps(body.features or []),
            json.dumps(body.plan_features or []),
            actor["id"],
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to save subscription plan"))

    await record_platform_audit(actor, "SUBSCRIPTION_PLAN_SAVED", "subscription_plans", str(res.get("plan_id")), request=request)
    return {"success": True, "data": res}


@router.post("/subscriptions/plans/{plan_id}/clone")
async def clone_subscription_plan(
    plan_id: str,
    body: PlanCloneRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage")),
):
    res = await call_sp(
        "fn_platform_clone_plan",
        "%s::UUID, %s, %s, %s::UUID",
        (plan_id, body.code, body.name, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to clone plan"))
    await record_platform_audit(actor, "SUBSCRIPTION_PLAN_CLONED", "subscription_plans", str(res.get("plan_id")), request=request)
    return {"success": True, "data": res}


@router.patch("/subscriptions/plans/{plan_id}/status")
async def toggle_subscription_plan_status(
    plan_id: str,
    body: PlanStatusToggleRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage")),
):
    res = await call_sp("fn_platform_toggle_plan_status", "%s::UUID, %s::BOOLEAN", (plan_id, body.is_active))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Plan not found"))
    await record_platform_audit(actor, "SUBSCRIPTION_PLAN_STATUS_UPDATED", "subscription_plans", plan_id, request=request, metadata={"is_active": body.is_active})
    return {"success": True, "data": res}


@router.delete("/subscriptions/plans/{plan_id}")
async def delete_subscription_plan(
    plan_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage")),
):
    res = await call_sp("fn_platform_delete_plan", "%s::UUID", (plan_id,))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Cannot delete plan"))
    await record_platform_audit(actor, "SUBSCRIPTION_PLAN_DELETED", "subscription_plans", plan_id, request=request)
    return {"success": True, "data": res}


@router.post("/subscriptions/{institute_id}/transition")
async def transition_institute_subscription(
    institute_id: str,
    body: SubscriptionTransitionRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage")),
):
    enforce_platform_institute_scope(actor, institute_id)
    res = await call_sp(
        "fn_platform_change_institute_subscription",
        "%s::UUID, %s, %s, %s, %s, %s::UUID",
        (institute_id, body.action, body.plan_code, body.billing_cycle, body.reason, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Subscription transition failed"))

    await record_platform_audit(
        actor,
        f"SUBSCRIPTION_{body.action.upper()}",
        "institute_subscriptions",
        institute_id,
        target_institute_id=institute_id,
        reason=body.reason,
        request=request,
        metadata=res,
    )
    return {"success": True, "data": res}


@router.post("/subscriptions/{institute_id}/feature-override")
async def upsert_institute_feature_override(
    institute_id: str,
    body: FeatureOverrideRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage")),
):
    enforce_platform_institute_scope(actor, institute_id)
    res = await call_sp(
        "fn_platform_upsert_feature_override",
        "%s::UUID, %s, %s::BOOLEAN, %s::INT, %s, %s::TIMESTAMPTZ, %s::UUID",
        (institute_id, body.feature_key, body.is_enabled, body.limit_override, body.reason, body.expires_at, actor["id"]),
    )
    await record_platform_audit(
        actor,
        "FEATURE_OVERRIDE_SAVED",
        "institute_feature_overrides",
        body.feature_key,
        target_institute_id=institute_id,
        reason=body.reason,
        request=request,
    )
    return {"success": True, "data": res}


@router.delete("/subscriptions/{institute_id}/feature-override/{feature_key}")
async def revert_institute_feature_override(
    institute_id: str,
    feature_key: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage")),
):
    enforce_platform_institute_scope(actor, institute_id)
    res = await call_sp("fn_platform_revert_feature_override", "%s::UUID, %s", (institute_id, feature_key))
    await record_platform_audit(
        actor,
        "FEATURE_OVERRIDE_REVERTED",
        "institute_feature_overrides",
        feature_key,
        target_institute_id=institute_id,
        request=request,
    )
    return {"success": True, "data": res}


@router.get("/subscriptions/{institute_id}/entitlement")
async def get_institute_entitlement_view(
    institute_id: str,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.read")),
):
    enforce_platform_institute_scope(actor, institute_id)
    data = await call_sp("fn_platform_check_institute_entitlement", "%s::UUID, %s", (institute_id, None))
    return {"success": True, "data": data or {}}


@router.get("/billing")
async def list_billing_invoices_and_payments(
    institute_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    inv_sort_by: str = Query("created_at"),
    inv_sort_dir: str = Query("DESC"),
    pay_sort_by: str = Query("created_at"),
    pay_sort_dir: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.subscriptions.read")),
):
    if institute_id:
        enforce_platform_institute_scope(actor, institute_id)
    isd = "ASC" if (inv_sort_dir or "DESC").upper() == "ASC" else "DESC"
    psd = "ASC" if (pay_sort_dir or "DESC").upper() == "ASC" else "DESC"
    data = await call_sp("fn_platform_list_billing", "%s::UUID, %s, %s, %s, %s, %s", (institute_id, status, inv_sort_by or "created_at", isd, pay_sort_by or "created_at", psd))
    return {"success": True, "data": data or {"invoices": [], "payments": []}}


@router.post("/billing/invoices")
async def create_subscription_invoice(
    body: InvoiceCreateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.billing.manage")),
):
    enforce_platform_institute_scope(actor, body.institute_id)
    res = await call_sp(
        "fn_platform_create_invoice",
        "%s::UUID, %s::UUID, %s, %s::NUMERIC, %s::NUMERIC, %s::NUMERIC, %s, %s::UUID",
        (body.institute_id, body.plan_id, body.billing_cycle, body.subtotal, body.tax_amount, body.discount_amount, body.notes, actor["id"]),
    )
    await record_platform_audit(
        actor,
        "SUBSCRIPTION_INVOICE_CREATED",
        "subscription_invoices",
        str((res or {}).get("invoice_id")),
        target_institute_id=body.institute_id,
        request=request,
    )
    return {"success": True, "data": res}


@router.patch("/billing/invoices/{invoice_id}/status")
async def update_invoice_status(
    invoice_id: str,
    body: InvoiceStatusUpdateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.billing.manage")),
):
    res = await call_sp("fn_platform_update_invoice_status", "%s::UUID, %s, %s", (invoice_id, body.status, body.notes))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to update invoice"))
    await record_platform_audit(actor, "INVOICE_STATUS_UPDATED", "subscription_invoices", invoice_id, request=request, metadata={"status": body.status})
    return {"success": True, "data": res}


@router.post("/billing/invoices/{invoice_id}/remind")
async def send_invoice_dunning_reminder(
    invoice_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.billing.manage")),
):
    res = await call_sp("fn_platform_send_invoice_dunning_reminder", "%s::UUID, %s::UUID", (invoice_id, actor["id"]))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Invoice not found"))
    await record_platform_audit(actor, "INVOICE_DUNNING_REMINDER_SENT", "subscription_invoices", invoice_id, request=request)
    return {"success": True, "data": res}


@router.get("/billing/export")
async def export_billing_csv(
    request: Request,
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.subscriptions.read")),
):
    if institute_id:
        enforce_platform_institute_scope(actor, institute_id)
    data = await call_sp("fn_platform_list_billing", "%s::UUID, %s", (institute_id, None)) or {}
    await record_platform_audit(actor, "BILLING_EXPORT_CSV", "subscription_invoices", institute_id, request=request)
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["Invoice #", "Institute", "Cycle", "Subtotal INR", "Tax INR", "Discount INR", "Total INR", "Status", "Due Date", "Paid At"])
    for inv in data.get("invoices") or []:
        w.writerow([
            inv.get("invoice_number"), inv.get("institute_name"), inv.get("billing_cycle"),
            inv.get("subtotal"), inv.get("tax_amount"), inv.get("discount_amount"),
            inv.get("total_amount"), inv.get("status"), inv.get("due_date"), inv.get("paid_at") or "",
        ])
    buf.seek(0)
    return StreamingResponse(
        iter([buf.getvalue()]),
        media_type="text/csv",
        headers={"Content-Disposition": "attachment; filename=edushamiit_billing_ledger.csv"},
    )


@router.post("/billing/payments/manual")
async def record_manual_subscription_payment(
    body: ManualPaymentRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.billing.manage")),
):
    enforce_platform_institute_scope(actor, body.institute_id)
    idem_key = f"manual:{body.gateway}:{body.reference_id.strip()}"
    res = await call_sp(
        "fn_platform_record_payment_idempotent",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::NUMERIC, %s, %s::BOOLEAN, %s, %s::JSONB, %s::UUID",
        (
            body.institute_id,
            body.invoice_id,
            body.gateway,
            body.reference_id,
            body.reference_id,
            idem_key,
            body.amount,
            body.status,
            body.status.lower() == "captured",
            body.failure_reason,
            json.dumps({"recorded_manually": True}),
            actor["id"],
        ),
    )
    await record_platform_audit(
        actor,
        "SUBSCRIPTION_PAYMENT_RECORDED",
        "subscription_payments",
        str((res or {}).get("payment_id")),
        target_institute_id=body.institute_id,
        request=request,
        metadata={"duplicate": bool((res or {}).get("duplicate")), "status": body.status},
    )
    return {"success": True, "data": res}


@router.post("/billing/webhooks/razorpay")
async def razorpay_subscription_webhook(
    request: Request,
    x_razorpay_signature: Optional[str] = Header(None),
):
    """
    Verified, idempotent payment gateway webhook.
    Rejects missing/invalid signatures and deduplicates retries via idempotency_key.
    """
    raw_body = await request.body()
    webhook_secret = (getattr(settings, "RAZORPAY_WEBHOOK_SECRET", None) or getattr(settings, "RAZORPAY_SECRET", "") or "").strip()
    if not webhook_secret or webhook_secret in ("razorpay_placeholder_secret", "placeholder"):
        raise HTTPException(status_code=503, detail="Payment webhook secret is not configured")
    if not x_razorpay_signature:
        raise HTTPException(status_code=401, detail="Missing webhook signature header")

    expected = hmac.new(webhook_secret.encode("utf-8"), raw_body, hashlib.sha256).hexdigest()
    if not hmac.compare_digest(expected, x_razorpay_signature.strip()):
        await record_platform_audit(None, "PAYMENT_WEBHOOK_INVALID_SIGNATURE", "subscription_payments", None, status="denied", request=request)
        raise HTTPException(status_code=401, detail="Invalid webhook signature")

    try:
        payload = json.loads(raw_body.decode("utf-8"))
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid JSON webhook payload")

    event_name = str(payload.get("event") or "")
    pay_entity = (((payload.get("payload") or {}).get("payment") or {}).get("entity") or {})
    notes = pay_entity.get("notes") or {}
    institute_id = notes.get("institute_id")
    invoice_id = notes.get("invoice_id")
    payment_id = pay_entity.get("id") or str(payload.get("event_id") or "")
    order_id = pay_entity.get("order_id")
    amount = float(pay_entity.get("amount") or 0) / 100.0
    if not institute_id or not payment_id:
        raise HTTPException(status_code=400, detail="Webhook missing institute_id note or payment id")

    status = "captured" if event_name in ("payment.captured", "invoice.paid") else ("failed" if "failed" in event_name else "pending")
    idem_key = f"razorpay:{event_name}:{payment_id}"
    res = await call_sp(
        "fn_platform_record_payment_idempotent",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::NUMERIC, %s, %s::BOOLEAN, %s, %s::JSONB, %s::UUID",
        (
            institute_id,
            invoice_id,
            "razorpay",
            order_id,
            payment_id,
            idem_key,
            amount,
            status,
            True,
            pay_entity.get("error_description"),
            json.dumps(payload),
            None,
        ),
    )
    await record_platform_audit(
        None,
        "PAYMENT_WEBHOOK_PROCESSED",
        "subscription_payments",
        payment_id,
        target_institute_id=institute_id,
        request=request,
        metadata={"event": event_name, "duplicate": bool((res or {}).get("duplicate"))},
    )
    return {"success": True, "data": res}
