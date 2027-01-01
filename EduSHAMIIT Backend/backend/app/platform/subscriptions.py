"""
Platform Subscription Plans, Entitlements, Invoices & Verified Webhook Billing
==============================================================================
"""

from __future__ import annotations

import asyncio
import csv
import hashlib
import hmac
import io
import json
import os
import secrets
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request
from fastapi.responses import StreamingResponse
from pydantic import BaseModel

from app.config import settings
from app.core.platform_security import (
    actor_partner_scope,
    enforce_partner_owns_institute,
    enforce_platform_institute_scope,
    record_platform_audit,
    require_platform_permission,
    require_root_platform_owner,
)
from app.services.db_pool import call_sp, exec_sql

router = APIRouter(tags=["Platform Subscriptions & Billing"])


class PlanUpsertRequest(BaseModel):
    plan_id: Optional[str] = None
    name: str
    code: str
    plan_type: str = "erp"
    description: Optional[str] = None
    billing_model: str = "per_user_per_day"
    price_per_user_per_day: float = 2.0
    currency: str = "INR"
    price_per_month: float = 0.0
    price_per_year: float = 0.0
    discount_percent: float = 0.0
    offer_text: Optional[str] = None
    trial_days: int = 14
    grace_period_days: int = 7
    max_students: Optional[int] = None
    max_teachers: Optional[int] = None
    max_users: int = 500
    server_type: str = "professional"
    server_size_gb: int = 50
    server_spec: Optional[str] = None
    max_storage_mb: Optional[int] = None
    ai_enabled: bool = True
    ai_token_limit: int = 1000000
    discount_expires_at: Optional[str] = None
    expires_at: Optional[str] = None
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
    billing_cycle: str = "yearly"
    subtotal: float
    tax_amount: float = 0.0
    discount_amount: float = 0.0
    notes: Optional[str] = None


class CouponUpsertRequest(BaseModel):
    id: Optional[str] = None
    code: str
    title: str
    description: Optional[str] = None
    discount_type: str = "percentage"
    discount_value: float
    max_discount_inr: Optional[float] = None
    min_order_amount_inr: float = 0.0
    applicable_plan_codes: List[str] = []
    max_redemptions: Optional[int] = None
    per_applicant_limit: int = 1
    valid_until: Optional[str] = None
    is_active: bool = True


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


class RazorpayOrderCreateRequest(BaseModel):
    institute_id: Optional[str] = None
    invoice_id: Optional[str] = None
    plan_code: Optional[str] = None
    billing_cycle: str = "yearly"
    amount: Optional[float] = None
    currency: str = "INR"


class RazorpayVerifyPaymentRequest(BaseModel):
    institute_id: str
    invoice_id: Optional[str] = None
    razorpay_order_id: str
    razorpay_payment_id: str
    razorpay_signature: str
    plan_code: Optional[str] = None
    billing_cycle: str = "yearly"
    amount: Optional[float] = None


def _resolve_razorpay_credentials() -> Dict[str, str]:
    try:
        from app.services.supabase_client import load_active_vault_secrets_sync, apply_vault_secrets_to_env
        vmap = load_active_vault_secrets_sync()
        if vmap:
            apply_vault_secrets_to_env(vmap)
    except Exception:
        pass
    key_id = (os.environ.get("RAZORPAY_KEY_ID") or getattr(settings, "RAZORPAY_KEY_ID", "") or "").strip()
    key_secret = (os.environ.get("RAZORPAY_SECRET") or os.environ.get("RAZORPAY_KEY_SECRET") or getattr(settings, "RAZORPAY_SECRET", "") or "").strip()
    webhook_secret = (os.environ.get("RAZORPAY_WEBHOOK_SECRET") or getattr(settings, "RAZORPAY_WEBHOOK_SECRET", "") or key_secret).strip()
    return {"key_id": key_id, "key_secret": key_secret, "webhook_secret": webhook_secret}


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
    actor: dict = Depends(require_platform_permission("platform.subscriptions.read")),
):
    pid, is_root = actor_partner_scope(actor)
    sd = "DESC" if (sort_dir or sort_order or "ASC").upper() == "DESC" else "ASC"
    data = await call_sp(
        "fn_platform_list_subscriptions",
        "%s, %s, %s, %s, %s, %s::UUID, %s::BOOLEAN",
        (search, status, plan_code, sort_by or "current_period_end", sd, pid, is_root),
    )
    return {"success": True, "data": data or {"subscriptions": [], "plans": [], "features_catalog": []}}


@router.post("/subscriptions/plans")
async def create_or_update_plan(
    body: PlanUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage", "platform.subscriptions.update", "platform.subscriptions.create")),
):
    pid, is_root = actor_partner_scope(actor)
    payload_dict = body.model_dump()
    if payload_dict.get("server_size_gb") is None and payload_dict.get("max_storage_mb"):
        payload_dict["server_size_gb"] = max(10, int(round(float(payload_dict["max_storage_gb"]) / 1024.0)))
    res = await call_sp(
        "fn_platform_upsert_plan_scoped",
        "%s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN",
        (json.dumps(payload_dict), actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(
            status_code=int((res or {}).get("status_code") or 400),
            detail=(res or {}).get("error", "Failed to save subscription plan"),
        )

    await record_platform_audit(actor, "SUBSCRIPTION_PLAN_SAVED", "subscription_plans", str(res.get("plan_id")), request=request)
    return {"success": True, "data": res}


@router.post("/subscriptions/plans/{plan_id}/clone")
async def clone_subscription_plan(
    plan_id: str,
    body: PlanCloneRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage", "platform.subscriptions.create", "platform.subscriptions.update")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_clone_plan_scoped",
        "%s::UUID, %s, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (plan_id, body.name, body.code, actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error", "Failed to clone plan"))
    await record_platform_audit(actor, "SUBSCRIPTION_PLAN_CLONED", "subscription_plans", str(res.get("plan_id")), request=request)
    return {"success": True, "data": res}


@router.patch("/subscriptions/plans/{plan_id}/status")
async def toggle_subscription_plan_status(
    plan_id: str,
    body: PlanStatusToggleRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage", "platform.subscriptions.update")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_toggle_plan_scoped", "%s::UUID, %s::BOOLEAN, %s::UUID, %s::BOOLEAN", (plan_id, body.is_active, pid, is_root))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 404), detail=(res or {}).get("error", "Plan not found"))
    await record_platform_audit(actor, "SUBSCRIPTION_PLAN_STATUS_UPDATED", "subscription_plans", plan_id, request=request, metadata={"is_active": body.is_active})
    return {"success": True, "data": res}


@router.delete("/subscriptions/plans/{plan_id}")
async def delete_subscription_plan(
    plan_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage", "platform.subscriptions.delete", "platform.subscriptions.update")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_delete_plan_scoped", "%s::UUID, %s::UUID, %s::BOOLEAN", (plan_id, pid, is_root))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error", "Cannot delete plan"))
    await record_platform_audit(actor, "SUBSCRIPTION_PLAN_DELETED", "subscription_plans", plan_id, request=request)
    return {"success": True, "data": res}


@router.get("/subscriptions/coupons")
async def list_subscription_coupons(
    actor: dict = Depends(require_platform_permission("platform.subscriptions.read")),
):
    pid, is_root = actor_partner_scope(actor)
    rows = await call_sp("fn_platform_list_coupons", "%s::UUID, %s::BOOLEAN", (pid, is_root))
    return {"success": True, "data": rows if isinstance(rows, list) else []}


@router.post("/subscriptions/coupons")
async def upsert_subscription_coupon(
    body: CouponUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage", "platform.subscriptions.update", "platform.subscriptions.create")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_upsert_coupon",
        "%s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN",
        (json.dumps(body.model_dump()), actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error", "Failed to save coupon"))
    await record_platform_audit(actor, "SUBSCRIPTION_COUPON_SAVED", "subscription_coupons", str(res.get("coupon_id")), request=request)
    return {"success": True, "data": res}


@router.delete("/subscriptions/coupons/{coupon_id}")
async def delete_subscription_coupon(
    coupon_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage", "platform.subscriptions.delete")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_delete_coupon", "%s::UUID, %s::UUID, %s::BOOLEAN", (coupon_id, pid, is_root))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error", "Failed to delete coupon"))
    await record_platform_audit(actor, "SUBSCRIPTION_COUPON_DELETED", "subscription_coupons", coupon_id, request=request)
    return {"success": True, "data": res}


@router.post("/subscriptions/metering-dunning/run")
async def run_subscription_metering_and_dunning(
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp("fn_platform_run_subscription_metering_and_dunning", "", ())
    await record_platform_audit(actor, "SUBSCRIPTION_METERING_DUNNING_RUN", "subscription_daily_metering", None, request=request, metadata=res or {})
    return {"success": True, "data": res or {}}


@router.post("/subscriptions/plans/bulk-action")
async def bulk_action_plans(
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage", "platform.subscriptions.update")),
):
    pid, is_root = actor_partner_scope(actor)
    plan_ids = [str(p) for p in (payload.get("plan_ids") or []) if p]
    action = str(payload.get("action") or "").strip().lower()
    if not plan_ids or action not in ("activate", "deactivate", "delete"):
        raise HTTPException(status_code=400, detail="plan_ids and valid action required")
    results = []
    for pl_id in plan_ids:
        if action in ("activate", "deactivate"):
            res = await call_sp("fn_platform_toggle_plan_scoped", "%s::UUID, %s::BOOLEAN, %s::UUID, %s::BOOLEAN", (pl_id, action == "activate", pid, is_root)) or {}
        else:
            res = await call_sp("fn_platform_delete_plan_scoped", "%s::UUID, %s::UUID, %s::BOOLEAN", (pl_id, pid, is_root)) or {}
        results.append({"plan_id": pl_id, **res})
    await record_platform_audit(actor, f"PLANS_BULK_{action.upper()}", "subscription_plans", None, request=request, metadata={"plan_ids": plan_ids})
    return {"success": True, "data": {"results": results}}


@router.post("/subscriptions/bulk-action")
async def bulk_action_subscriptions(
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage")),
):
    institute_ids = [str(s) for s in (payload.get("institute_ids") or []) if s]
    action = str(payload.get("action") or "").strip().lower()
    reason = str(payload.get("reason") or f"Bulk subscription {action}")
    if not institute_ids or action not in ("activate", "suspend", "extend_trial"):
        raise HTTPException(status_code=400, detail="institute_ids and valid action required")
    results = []
    for sid in institute_ids:
        await enforce_partner_owns_institute(actor, sid)
        if action == "extend_trial":
            res = await call_sp("fn_platform_extend_institute_trial", "%s::UUID, %s::INT, %s, %s::UUID", (sid, 14, reason, actor["id"])) or {}
        else:
            res = await call_sp("fn_platform_change_institute_subscription", "%s::UUID, %s, %s, %s, %s, %s::UUID", (sid, action, None, None, reason, actor["id"])) or {}
        results.append({"institute_id": sid, **res})
    await record_platform_audit(actor, f"SUBSCRIPTIONS_BULK_{action.upper()}", "institute_subscriptions", None, reason=reason, request=request, metadata={"institute_ids": institute_ids})
    return {"success": True, "data": {"results": results}}


@router.post("/subscriptions/{institute_id}/transition")
async def transition_institute_subscription(
    institute_id: str,
    body: SubscriptionTransitionRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage")),
):
    await enforce_partner_owns_institute(actor, institute_id)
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
    await enforce_partner_owns_institute(actor, institute_id)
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
    await enforce_partner_owns_institute(actor, institute_id)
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
    await enforce_partner_owns_institute(actor, institute_id)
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
        await enforce_partner_owns_institute(actor, institute_id)
    pid, is_root = actor_partner_scope(actor)
    isd = "ASC" if (inv_sort_dir or "DESC").upper() == "ASC" else "DESC"
    psd = "ASC" if (pay_sort_dir or "DESC").upper() == "ASC" else "DESC"
    data = await call_sp(
        "fn_platform_list_billing",
        "%s::UUID, %s, %s, %s, %s, %s, %s::UUID, %s::BOOLEAN",
        (institute_id, status, inv_sort_by or "created_at", isd, pay_sort_by or "created_at", psd, pid, is_root),
    )
    return {"success": True, "data": data or {"invoices": [], "payments": []}}


@router.post("/billing/invoices")
async def create_subscription_invoice(
    body: InvoiceCreateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.billing.manage")),
):
    await enforce_partner_owns_institute(actor, body.institute_id)
    res = await call_sp(
        "fn_platform_create_invoice",
        "%s::UUID, %s::UUID, %s, %s::NUMERIC, %s::NUMERIC, %s::NUMERIC, %s, %s::UUID",
        (body.institute_id, body.plan_id, body.billing_cycle, body.subtotal, body.tax_amount, body.discount_amount, body.notes, actor["id"]),
    )
    inv_id = str((res or {}).get("invoice_id") or "")
    if inv_id:
        try:
            from app.services.notification_hub import emit_role_notifications
            await emit_role_notifications(
                institute_id=body.institute_id,
                roles=("super_admin", "admin", "institute_admin", "director", "owner", "accountant"),
                title="New Subscription Invoice Issued",
                message=f"A new {body.billing_cycle} subscription invoice has been generated.",
                notif_type="fee_pending",
                category="Billing",
                priority="normal",
                reference_id=inv_id,
                reference_type="subscription_invoice",
                action_url=f"/platform/billing?invoice_id={inv_id}",
                portal_scope="platform",
                exclude_user_id=str(actor["id"]),
            )
        except Exception:
            pass
    await record_platform_audit(
        actor,
        "SUBSCRIPTION_INVOICE_CREATED",
        "subscription_invoices",
        inv_id,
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
    inv_row = await exec_sql(
        "SELECT institute_id::text FROM public.subscription_invoices WHERE id = %s::UUID LIMIT 1;",
        (invoice_id,),
    )
    if not inv_row:
        raise HTTPException(status_code=404, detail="Invoice not found")
    await enforce_partner_owns_institute(actor, inv_row[0]["institute_id"])
    res = await call_sp("fn_platform_update_invoice_status", "%s::UUID, %s, %s", (invoice_id, body.status, body.notes))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to update invoice"))
    try:
        from app.services.notification_hub import emit_role_notifications
        await emit_role_notifications(
            institute_id=str(inv_row[0]["institute_id"]),
            roles=("super_admin", "admin", "institute_admin", "director", "owner", "accountant"),
            title=f"Subscription Invoice Status: {body.status}",
            message=body.notes or f"Subscription invoice status updated to {body.status}.",
            notif_type="payment_received" if str(body.status).lower() == "paid" else "fee_pending",
            category="Billing",
            priority="normal",
            reference_id=invoice_id,
            reference_type="subscription_invoice",
            action_url=f"/platform/billing?invoice_id={invoice_id}",
            portal_scope="platform",
            exclude_user_id=str(actor["id"]),
        )
    except Exception:
        pass
    await record_platform_audit(actor, "INVOICE_STATUS_UPDATED", "subscription_invoices", invoice_id, request=request, metadata={"status": body.status})
    return {"success": True, "data": res}


@router.post("/billing/invoices/{invoice_id}/remind")
async def send_invoice_dunning_reminder(
    invoice_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.billing.manage")),
):
    inv_row = await exec_sql(
        "SELECT institute_id::text FROM public.subscription_invoices WHERE id = %s::UUID LIMIT 1;",
        (invoice_id,),
    )
    if not inv_row:
        raise HTTPException(status_code=404, detail="Invoice not found")
    await enforce_partner_owns_institute(actor, inv_row[0]["institute_id"])
    res = await call_sp("fn_platform_send_invoice_dunning_reminder", "%s::UUID, %s::UUID", (invoice_id, actor["id"]))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Invoice not found"))
    try:
        from app.services.notification_hub import emit_role_notifications
        await emit_role_notifications(
            institute_id=str(inv_row[0]["institute_id"]),
            roles=("super_admin", "admin", "institute_admin", "director", "owner", "accountant"),
            title="Subscription Payment Reminder",
            message="Payment reminder issued for overdue subscription invoice.",
            notif_type="fee_overdue",
            category="Billing",
            priority="high",
            reference_id=invoice_id,
            reference_type="subscription_invoice",
            action_url=f"/platform/billing?invoice_id={invoice_id}",
            portal_scope="platform",
            exclude_user_id=str(actor["id"]),
        )
    except Exception:
        pass
    await record_platform_audit(actor, "INVOICE_DUNNING_REMINDER_SENT", "subscription_invoices", invoice_id, request=request)
    return {"success": True, "data": res}


@router.delete("/billing/invoices/{invoice_id}")
async def delete_void_invoice(
    invoice_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.billing.manage")),
):
    inv_row = await exec_sql(
        "SELECT institute_id::text FROM public.subscription_invoices WHERE id = %s::UUID LIMIT 1;",
        (invoice_id,),
    )
    if not inv_row:
        raise HTTPException(status_code=404, detail="Invoice not found")
    await enforce_partner_owns_institute(actor, inv_row[0]["institute_id"])
    await exec_sql("DELETE FROM public.subscription_invoices WHERE id = %s::UUID;", (invoice_id,), fetch=False)
    await record_platform_audit(actor, "INVOICE_DELETED", "subscription_invoices", invoice_id, request=request)
    return {"success": True}


@router.post("/billing/invoices/bulk-action")
async def bulk_action_invoices(
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.billing.manage")),
):
    invoice_ids = [str(i) for i in (payload.get("invoice_ids") or []) if i]
    action = str(payload.get("action") or "").strip().lower()
    if not invoice_ids or action not in ("mark_paid", "void", "remind", "delete"):
        raise HTTPException(status_code=400, detail="invoice_ids and valid action required")
    pid, is_root = actor_partner_scope(actor)
    try:
        bulk_res = await call_sp(
            "fn_platform_bulk_action_invoices",
            "%s::UUID[], %s, %s::UUID, %s::UUID, %s::BOOLEAN",
            (invoice_ids, action, actor["id"], pid, is_root),
        ) or {"results": []}
    except Exception as e:
        if "FORBIDDEN:" in str(e):
            raise HTTPException(status_code=403, detail="Access denied: invoice belongs to another partner organization")
        raise
    results = bulk_res.get("results") or []
    await record_platform_audit(actor, f"INVOICES_BULK_{action.upper()}", "subscription_invoices", None, request=request, metadata={"invoice_ids": invoice_ids})
    return {"success": True, "data": {"results": results}}


@router.get("/billing/export")
async def export_billing_csv(
    request: Request,
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.subscriptions.read")),
):
    if institute_id:
        await enforce_partner_owns_institute(actor, institute_id)
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp(
        "fn_platform_list_billing",
        "%s::UUID, %s, %s, %s, %s, %s, %s::UUID, %s::BOOLEAN",
        (institute_id, None, "created_at", "DESC", "created_at", "DESC", pid, is_root),
    ) or {}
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
    await enforce_partner_owns_institute(actor, body.institute_id)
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


@router.get("/billing/gateway-config")
async def get_billing_gateway_config(
    _: dict = Depends(require_platform_permission("platform.subscriptions.read")),
):
    creds = _resolve_razorpay_credentials()
    kid = creds["key_id"]
    configured = bool(kid and creds["key_secret"])
    mode = "test" if kid.startswith("rzp_test_") else ("live" if kid.startswith("rzp_live_") else ("configured" if configured else "unconfigured"))
    return {
        "success": True,
        "data": {
            "razorpay_configured": configured,
            "key_id": kid if configured else "",
            "mode": mode,
            "currency": "INR",
        },
    }


@router.post("/billing/razorpay/create-order")
async def create_razorpay_subscription_order(
    body: RazorpayOrderCreateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.billing.manage")),
):
    creds = _resolve_razorpay_credentials()
    if not creds["key_id"] or not creds["key_secret"]:
        raise HTTPException(
            status_code=400,
            detail="Razorpay API credentials (RAZORPAY_KEY_ID / RAZORPAY_SECRET) are not configured in Platform Vault.",
        )

    eff_inst = (body.institute_id or "").strip() or None
    if eff_inst:
        await enforce_partner_owns_institute(actor, eff_inst)

    inv_id = (body.invoice_id or "").strip() or None
    amount_inr = float(body.amount or 0)

    if inv_id:
        inv_rows = await exec_sql(
            "SELECT id::text, institute_id::text, total_amount, currency, billing_cycle, status FROM public.subscription_invoices WHERE id = %s::UUID LIMIT 1;",
            (inv_id,),
        )
        if not inv_rows:
            raise HTTPException(status_code=404, detail="Invoice not found")
        inv = inv_rows[0]
        await enforce_partner_owns_institute(actor, inv["institute_id"])
        if str(inv.get("status") or "").lower() == "paid":
            raise HTTPException(status_code=400, detail="Invoice is already paid")
        eff_inst = eff_inst or inv["institute_id"]
        if amount_inr <= 0:
            amount_inr = float(inv.get("total_amount") or 0)

    if amount_inr <= 0 and body.plan_code:
        plan_rows = await exec_sql(
            """
            SELECT COALESCE(price_per_month, 0) AS monthly_fee,
                   CASE
                       WHEN COALESCE(price_per_year, 0) > 0 THEN price_per_year
                       ELSE ROUND(COALESCE(price_per_user_per_day, 2.0) * GREATEST(COALESCE(max_users, 500), 1) * 365.0 * (1.0 - COALESCE(discount_percent, 0) / 100.0), 2)
                   END AS annual_fee
            FROM public.subscription_plans
            WHERE LOWER(code) = LOWER(%s)
            LIMIT 1;
            """,
            (body.plan_code.strip(),),
        )
        if plan_rows:
            cyc = (body.billing_cycle or "yearly").strip().lower()
            amount_inr = float(plan_rows[0]["annual_fee"] if cyc in ("yearly", "annual") else plan_rows[0]["monthly_fee"])

    if amount_inr <= 0:
        raise HTTPException(status_code=400, detail="Valid positive payable amount is required")

    amount_paise = max(100, int(round(amount_inr * 100)))
    receipt = f"shm_{secrets.token_hex(6)}"
    notes = {
        "institute_id": eff_inst or "",
        "invoice_id": inv_id or "",
        "plan_code": body.plan_code or "",
        "billing_cycle": body.billing_cycle or "monthly",
        "actor_id": str(actor["id"]),
    }

    import razorpay
    client = razorpay.Client(auth=(creds["key_id"], creds["key_secret"]))
    try:
        rzp_order = await asyncio.to_thread(
            client.order.create,
            {
                "amount": amount_paise,
                "currency": (body.currency or "INR").upper(),
                "receipt": receipt,
                "notes": notes,
            },
        )
    except Exception as e:
        raise HTTPException(status_code=502, detail=f"Razorpay gateway error: {str(e)}")

    await record_platform_audit(
        actor,
        "RAZORPAY_ORDER_CREATED",
        "subscription_payments",
        str(rzp_order.get("id") or receipt),
        target_institute_id=eff_inst,
        request=request,
        metadata={"amount_inr": amount_inr, "invoice_id": inv_id, "plan_code": body.plan_code},
    )
    return {
        "success": True,
        "data": {
            "order_id": rzp_order.get("id"),
            "key_id": creds["key_id"],
            "amount": amount_inr,
            "amount_paise": amount_paise,
            "currency": rzp_order.get("currency") or "INR",
            "receipt": receipt,
            "invoice_id": inv_id,
            "institute_id": eff_inst,
            "prefill": {
                "name": actor.get("full_name") or "Partner Admin",
                "email": actor.get("email") or "support@shamiit.com",
            },
        },
    }


@router.post("/billing/razorpay/verify-payment")
async def verify_razorpay_subscription_payment(
    body: RazorpayVerifyPaymentRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.billing.manage")),
):
    await enforce_partner_owns_institute(actor, body.institute_id)
    creds = _resolve_razorpay_credentials()
    if not creds["key_secret"]:
        raise HTTPException(status_code=400, detail="Razorpay API secret is not configured in Platform Vault.")

    expected_sig = hmac.new(
        creds["key_secret"].encode("utf-8"),
        f"{body.razorpay_order_id.strip()}|{body.razorpay_payment_id.strip()}".encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()
    if not hmac.compare_digest(expected_sig, body.razorpay_signature.strip()):
        await record_platform_audit(actor, "RAZORPAY_SIGNATURE_INVALID", "subscription_payments", body.razorpay_payment_id, target_institute_id=body.institute_id, status="denied", request=request)
        raise HTTPException(status_code=400, detail="Invalid Razorpay payment signature")

    # Fetch authoritative captured payment amount from Razorpay rather than trusting client body.amount
    amount_inr = 0.0
    if creds.get("key_id") and creds.get("key_secret"):
        try:
            import razorpay as _rzp
            _rzp_cli = _rzp.Client(auth=(creds["key_id"], creds["key_secret"]))
            _rzp_pay = await asyncio.to_thread(_rzp_cli.payment.fetch, body.razorpay_payment_id.strip())
            if str(_rzp_pay.get("order_id") or "") != body.razorpay_order_id.strip():
                raise HTTPException(status_code=400, detail="Razorpay payment does not match order_id")
            if str(_rzp_pay.get("status") or "").lower() != "captured":
                raise HTTPException(status_code=400, detail=f"Razorpay payment not captured (status={_rzp_pay.get('status')})")
            amount_inr = float(_rzp_pay.get("amount") or 0) / 100.0
        except HTTPException:
            raise
        except Exception as rzp_exc:
            raise HTTPException(status_code=502, detail=f"Failed to verify payment with Razorpay: {rzp_exc}")
    if amount_inr <= 0 and body.invoice_id:
        inv_rows = await exec_sql(
            "SELECT total_amount, institute_id::text FROM public.subscription_invoices WHERE id = %s::UUID LIMIT 1;",
            (body.invoice_id,),
        )
        if inv_rows:
            await enforce_partner_owns_institute(actor, inv_rows[0]["institute_id"])
            amount_inr = float(inv_rows[0].get("total_amount") or 0)
    if amount_inr <= 0:
        raise HTTPException(status_code=400, detail="Could not determine authoritative payment amount")

    idem_key = f"razorpay_checkout:{body.razorpay_payment_id.strip()}"
    res = await call_sp(
        "fn_platform_record_payment_idempotent",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::NUMERIC, %s, %s::BOOLEAN, %s, %s::JSONB, %s::UUID",
        (
            body.institute_id,
            body.invoice_id,
            "razorpay",
            body.razorpay_order_id.strip(),
            body.razorpay_payment_id.strip(),
            idem_key,
            amount_inr,
            "captured",
            True,
            None,
            json.dumps({
                "verified_checkout": True,
                "order_id": body.razorpay_order_id.strip(),
                "payment_id": body.razorpay_payment_id.strip(),
                "plan_code": body.plan_code,
                "billing_cycle": body.billing_cycle,
            }),
            actor["id"],
        ),
    )
    await record_platform_audit(
        actor,
        "RAZORPAY_PAYMENT_VERIFIED",
        "subscription_payments",
        body.razorpay_payment_id.strip(),
        target_institute_id=body.institute_id,
        request=request,
        metadata={"order_id": body.razorpay_order_id.strip(), "invoice_id": body.invoice_id, "amount_inr": amount_inr},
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
    creds = _resolve_razorpay_credentials()
    webhook_secret = creds["webhook_secret"]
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
