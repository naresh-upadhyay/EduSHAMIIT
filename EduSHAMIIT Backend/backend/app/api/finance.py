"""
Institutional Financial Suite API
Unified executive P&L, cashflow analytics, academic year comparisons,
cross-module general ledger, receivables aging, payroll & vendor breakdowns,
manual income/expense vouchers, and department budget allocations.
All DB operations delegate to multi-tenant PostgreSQL stored procedures.
"""
from fastapi import APIRouter, Depends, HTTPException, Query, Request
from fastapi.responses import StreamingResponse
from typing import Optional, Any
from datetime import date
import csv
import io
import json
import logging
import uuid

from app.middleware.auth import require_permission, resolve_institute_id
from app.services.db_pool import call_sp

logger = logging.getLogger(__name__)
router = APIRouter()

require_finance_access = require_permission(
    "fee_management.screen.student_fees.view",
    "staff_payroll.screen.staff_registry.view",
    "finance.screen.main.view",
)
require_finance_manage = require_permission(
    "fee_management.screen.student_fees.manage",
    "staff_payroll.screen.staff_registry.manage",
    "finance.screen.main.manage",
)


def _safe_uuid(val: Any) -> Optional[str]:
    if not val:
        return None
    s_val = str(val).strip()
    if not s_val or s_val.lower() in ("none", "null", "undefined"):
        return None
    try:
        return str(uuid.UUID(s_val))
    except Exception:
        return None


def _parse_optional_date(val: Optional[str], field_name: str) -> Optional[date]:
    if not val or not str(val).strip():
        return None
    try:
        return date.fromisoformat(str(val).strip())
    except ValueError:
        raise HTTPException(status_code=400, detail=f"{field_name} must be in YYYY-MM-DD format")


def _raise_sp_http_error(exc: Exception, fallback_msg: str = "Invalid financial operation"):
    pgcode = getattr(exc, "pgcode", None)
    diag = getattr(exc, "diag", None)
    primary_msg = getattr(diag, "message_primary", None) if diag else None
    msg = (primary_msg or str(exc).splitlines()[0] or fallback_msg).strip()
    if msg.startswith("ERROR:"):
        msg = msg[len("ERROR:"):].strip()
    if pgcode == "P0002" or "not found" in msg.lower():
        raise HTTPException(status_code=404, detail=msg)
    if pgcode in ("22023", "23505", "22P02", "23503", "23514", "P0001") or primary_msg:
        raise HTTPException(status_code=400, detail=msg)
    logger.exception(f"Unexpected finance SP error: {exc}")
    raise HTTPException(status_code=500, detail="Unexpected internal financial suite error")


@router.get("/overview")
async def get_executive_overview(
    institute_id: Optional[str] = Query(None),
    academic_year: str = Query("All"),
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    user=Depends(require_finance_access),
):
    target_institute = resolve_institute_id(user, explicit_institute_id=institute_id)
    dt_from = _parse_optional_date(from_date, "from_date")
    dt_to = _parse_optional_date(to_date, "to_date")
    if dt_from and dt_to and dt_from > dt_to:
        raise HTTPException(status_code=400, detail="from_date cannot be after to_date")
    try:
        data = await call_sp(
            "fn_finance_get_executive_overview",
            "%s::UUID, %s::TEXT, %s::DATE, %s::DATE",
            (target_institute, academic_year or "All", dt_from, dt_to),
        )
        return {"success": True, "data": data or {}}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_sp_http_error(exc, "Failed to load financial executive overview")


@router.get("/ledger")
async def list_unified_ledger(
    institute_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    entry_type: str = Query("All"),
    source_module: str = Query("All"),
    status: str = Query("All"),
    academic_year: str = Query("All"),
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    limit: int = Query(50, ge=1, le=500),
    offset: int = Query(0, ge=0),
    sort_by: str = Query("txn_date"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    user=Depends(require_finance_access),
):
    target_institute = resolve_institute_id(user, explicit_institute_id=institute_id)
    dt_from = _parse_optional_date(from_date, "from_date")
    dt_to = _parse_optional_date(to_date, "to_date")
    eff_sort_dir = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    try:
        data = await call_sp(
            "fn_finance_list_unified_ledger",
            "%s::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT, %s::DATE, %s::DATE, %s::INT, %s::INT, %s::TEXT, %s::TEXT",
            (
                target_institute,
                search,
                entry_type or "All",
                source_module or "All",
                status or "All",
                academic_year or "All",
                dt_from,
                dt_to,
                limit,
                offset,
                sort_by or "txn_date",
                eff_sort_dir,
            ),
        )
        return {"success": True, "data": data or {}}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_sp_http_error(exc, "Failed to load general ledger")


@router.get("/ledger/export")
async def export_unified_ledger_csv(
    institute_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    entry_type: str = Query("All"),
    source_module: str = Query("All"),
    status: str = Query("All"),
    academic_year: str = Query("All"),
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    sort_by: str = Query("txn_date"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    user=Depends(require_finance_access),
):
    target_institute = resolve_institute_id(user, explicit_institute_id=institute_id)
    dt_from = _parse_optional_date(from_date, "from_date")
    dt_to = _parse_optional_date(to_date, "to_date")
    eff_sort_dir = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    try:
        data = await call_sp(
            "fn_finance_list_unified_ledger",
            "%s::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT, %s::DATE, %s::DATE, %s::INT, %s::INT, %s::TEXT, %s::TEXT",
            (
                target_institute,
                search,
                entry_type or "All",
                source_module or "All",
                status or "All",
                academic_year or "All",
                dt_from,
                dt_to,
                500,
                0,
                sort_by or "txn_date",
                eff_sort_dir,
            ),
        ) or {}
        rows = data.get("rows") or []
        buf = io.StringIO()
        writer = csv.writer(buf)
        writer.writerow([
            "Ref No", "Date", "Direction", "Source Module", "Category",
            "Party / Vendor", "Description", "Amount (INR)", "Payment Method", "Status"
        ])
        for r in rows:
            writer.writerow([
                r.get("ref_no", ""),
                r.get("txn_date", ""),
                r.get("direction", ""),
                r.get("source_module", ""),
                r.get("category", ""),
                r.get("party_name", ""),
                r.get("description", ""),
                r.get("amount", 0),
                r.get("payment_method", ""),
                r.get("status", ""),
            ])
        buf.seek(0)
        return StreamingResponse(
            iter([buf.getvalue()]),
            media_type="text/csv",
            headers={"Content-Disposition": 'attachment; filename="financial_general_ledger.csv"'},
        )
    except HTTPException:
        raise
    except Exception as exc:
        _raise_sp_http_error(exc, "Failed to export general ledger")


@router.get("/pnl/export")
async def export_pnl_csv(
    institute_id: Optional[str] = Query(None),
    academic_year: str = Query("All"),
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    user=Depends(require_finance_access),
):
    target_institute = resolve_institute_id(user, explicit_institute_id=institute_id)
    dt_from = _parse_optional_date(from_date, "from_date")
    dt_to = _parse_optional_date(to_date, "to_date")
    try:
        data = await call_sp(
            "fn_finance_get_executive_overview",
            "%s::UUID, %s::TEXT, %s::DATE, %s::DATE",
            (target_institute, academic_year or "All", dt_from, dt_to),
        ) or {}
        pnl = data.get("pnl_statement") or []
        kpis = data.get("kpis") or {}
        total_rev = float(kpis.get("total_revenue") or 0)
        buf = io.StringIO()
        writer = csv.writer(buf)
        writer.writerow(["Section", "Line Item", "Amount (INR)", "% of Revenue", "Academic Year"])
        for row in pnl:
            amt = float(row.get("amount") or 0)
            pct = round((amt / total_rev) * 100.0, 2) if total_rev > 0 else 0.0
            writer.writerow([
                row.get("section", ""),
                row.get("line_item", ""),
                amt,
                f"{pct}%",
                academic_year or "All",
            ])
        buf.seek(0)
        return StreamingResponse(
            iter([buf.getvalue()]),
            media_type="text/csv",
            headers={"Content-Disposition": f'attachment; filename="pnl_statement_{academic_year}.csv"'},
        )
    except HTTPException:
        raise
    except Exception as exc:
        _raise_sp_http_error(exc, "Failed to export P&L statement")


@router.get("/breakdown")
async def get_module_breakdown(
    institute_id: Optional[str] = Query(None),
    academic_year: str = Query("All"),
    dues_sort_by: str = Query("balance"),
    dues_sort_dir: str = Query("DESC"),
    vouchers_sort_by: str = Query("entry_date"),
    vouchers_sort_dir: str = Query("DESC"),
    payables_sort_by: str = Query("amount"),
    payables_sort_dir: str = Query("DESC"),
    user=Depends(require_finance_access),
):
    target_institute = resolve_institute_id(user, explicit_institute_id=institute_id)
    try:
        data = await call_sp(
            "fn_finance_get_module_breakdown",
            "%s::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT",
            (
                target_institute,
                academic_year or "All",
                dues_sort_by or "balance",
                "ASC" if (dues_sort_dir or "DESC").upper() == "ASC" else "DESC",
                vouchers_sort_by or "entry_date",
                "ASC" if (vouchers_sort_dir or "DESC").upper() == "ASC" else "DESC",
                payables_sort_by or "amount",
                "ASC" if (payables_sort_dir or "DESC").upper() == "ASC" else "DESC",
            ),
        )
        return {"success": True, "data": data or {}}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_sp_http_error(exc, "Failed to load module financial breakdown")


@router.post("/vouchers")
async def create_or_update_voucher(payload: dict, user=Depends(require_finance_manage)):
    target_institute = resolve_institute_id(user, explicit_institute_id=payload.get("institute_id"))
    actor_id = _safe_uuid(user.get("id") if isinstance(user, dict) else getattr(user, "id", None))
    try:
        row = await call_sp(
            "fn_finance_upsert_manual_entry",
            "%s::UUID, %s::UUID, %s::JSONB",
            (target_institute, actor_id, json.dumps(payload)),
        )
        return {"success": True, "data": row}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_sp_http_error(exc, "Failed to save financial voucher")


@router.put("/vouchers/{voucher_id}")
async def update_voucher(voucher_id: str, payload: dict, user=Depends(require_finance_manage)):
    target_institute = resolve_institute_id(user, explicit_institute_id=payload.get("institute_id"))
    v_uuid = _safe_uuid(voucher_id)
    if not v_uuid:
        raise HTTPException(status_code=400, detail="Invalid voucher ID")
    actor_id = _safe_uuid(user.get("id") if isinstance(user, dict) else getattr(user, "id", None))
    body = {**payload, "id": v_uuid}
    try:
        row = await call_sp(
            "fn_finance_upsert_manual_entry",
            "%s::UUID, %s::UUID, %s::JSONB",
            (target_institute, actor_id, json.dumps(body)),
        )
        return {"success": True, "data": row}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_sp_http_error(exc, "Failed to update financial voucher")


@router.post("/vouchers/{voucher_id}/decide")
async def decide_voucher(voucher_id: str, payload: dict, request: Request, user=Depends(require_finance_manage)):
    header_inst = (
        request.headers.get("x-institute-id")
        or request.headers.get("X-Institute-Id")
        or request.headers.get("x-org-id")
        or request.headers.get("X-Org-ID")
        or ""
    ).strip() or None
    target_institute = resolve_institute_id(user, explicit_institute_id=payload.get("institute_id") or header_inst)
    v_uuid = _safe_uuid(voucher_id)
    if not v_uuid:
        raise HTTPException(status_code=400, detail="Invalid voucher ID")
    actor_id = _safe_uuid(user.get("id") if isinstance(user, dict) else getattr(user, "id", None))
    decision = str(payload.get("decision") or payload.get("action") or payload.get("status") or "").strip().lower()
    reason = str(payload.get("reason") or payload.get("rejection_reason") or payload.get("remarks") or payload.get("comments") or "").strip() or None
    try:
        allow_self = bool(user.get("is_system_root") or user.get("is_platform_owner") or str(user.get("role") or "").lower() in ("owner", "super_admin"))
        res = await call_sp(
            "fn_finance_decide_voucher",
            "%s::UUID, %s::UUID, %s, %s::UUID, %s, %s::BOOLEAN",
            (target_institute, v_uuid, decision, actor_id, reason, allow_self),
        )
        if not isinstance(res, dict) or not res.get("success", True):
            raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error") or "Failed to process voucher decision")
        return {"success": True, "data": res.get("data") or res}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_sp_http_error(exc, "Failed to process voucher decision")


@router.delete("/vouchers/{voucher_id}")
async def delete_voucher(voucher_id: str, user=Depends(require_finance_manage)):
    target_institute = resolve_institute_id(user)
    v_uuid = _safe_uuid(voucher_id)
    if not v_uuid:
        raise HTTPException(status_code=400, detail="Invalid voucher ID")
    try:
        res = await call_sp(
            "fn_finance_delete_manual_entry",
            "%s::UUID, %s::UUID",
            (target_institute, v_uuid),
        )
        return {"success": True, "data": res}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_sp_http_error(exc, "Failed to delete financial voucher")


@router.post("/budgets")
async def upsert_budget(payload: dict, user=Depends(require_finance_manage)):
    target_institute = resolve_institute_id(user, explicit_institute_id=payload.get("institute_id"))
    actor_id = _safe_uuid(user.get("id") if isinstance(user, dict) else getattr(user, "id", None))
    try:
        row = await call_sp(
            "fn_finance_upsert_budget",
            "%s::UUID, %s::UUID, %s::JSONB",
            (target_institute, actor_id, json.dumps(payload)),
        )
        return {"success": True, "data": row}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_sp_http_error(exc, "Failed to save budget allocation")


@router.put("/budgets/{budget_id}")
async def update_budget(budget_id: str, payload: dict, user=Depends(require_finance_manage)):
    target_institute = resolve_institute_id(user, explicit_institute_id=payload.get("institute_id"))
    b_uuid = _safe_uuid(budget_id)
    if not b_uuid:
        raise HTTPException(status_code=400, detail="Invalid budget ID")
    actor_id = _safe_uuid(user.get("id") if isinstance(user, dict) else getattr(user, "id", None))
    body = {**payload, "id": b_uuid}
    try:
        row = await call_sp(
            "fn_finance_upsert_budget",
            "%s::UUID, %s::UUID, %s::JSONB",
            (target_institute, actor_id, json.dumps(body)),
        )
        return {"success": True, "data": row}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_sp_http_error(exc, "Failed to update budget allocation")


@router.delete("/budgets/{budget_id}")
async def delete_budget(budget_id: str, user=Depends(require_finance_access)):
    target_institute = resolve_institute_id(user)
    b_uuid = _safe_uuid(budget_id)
    if not b_uuid:
        raise HTTPException(status_code=400, detail="Invalid budget ID")
    try:
        res = await call_sp(
            "fn_finance_delete_budget",
            "%s::UUID, %s::UUID",
            (target_institute, b_uuid),
        )
        return {"success": True, "data": res}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_sp_http_error(exc, "Failed to delete budget allocation")
