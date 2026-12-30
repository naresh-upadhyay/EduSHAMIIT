"""
Unified Stored-Procedure-Backed Bulk Upload / Download / Template & Institute
Onboarding APIs for EduSHAMIIT ERP.

Modules Covered:
  1. Student Fees (Fee Structures & Student Invoices)
  2. Staff Salary (Salary Structures & Monthly Payouts)
  3. Library (Books Catalogue with Physical Copies & Library Members)
  4. Attendance (Student & Staff)
  5. Inventory (Items & Stores)
  6. Campus Management (Buildings, Floors, Rooms, Facilities)
  7. Academics (Classes, Sections, Subjects)
  8. Transport & Fleet (Vehicles, Bus Routes, Route Stops)
  9. Hostel Management (Hostel Buildings & Hostel Rooms/Beds)
 10. One-Stop Institute Onboarding Suite (Create Institute + Primary Admin + 17-Sheet Master Workbook)

Security Guarantees:
  - Strict RBAC: ONLY `admin` or `super_admin` (`require_bulk_admin`) may perform bulk uploads/imports or download bulk templates.
  - Zero Direct SQL: All database reads and writes delegate cleanly to PostgreSQL stored functions (Migration 616 & SSOT SPs).
  - Automatic Institute Tagging: All uploaded rows automatically tag to the logged-in user's `institute_id` via `resolve_institute_id`.
"""
import asyncio
import json
import logging
import re
import uuid
from datetime import date, datetime
from typing import Any, Dict, List, Optional

import psycopg2
import psycopg2.extras
from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, UploadFile
from fastapi.responses import StreamingResponse
from pydantic import BaseModel

from app.config import settings
from app.middleware.auth import require_any_role, require_bulk_admin, resolve_institute_id, require_module_rbac
from app.services.bulk_spreadsheet import (
    build_csv_bytes,
    build_xlsx_bytes,
    get_field,
    parse_multi_sheet_xlsx,
    parse_tabular_bytes,
    safe_bool,
    safe_date_str,
    safe_float,
    safe_int,
)
from app.services.supabase_client import get_supabase

logger = logging.getLogger(__name__)

fees_bulk_router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("fee_management.screen.student_fees.view",), create_keys=("fee_management.screen.student_fees.create", "fee_management.feature.bulk_ops"), update_keys=("fee_management.screen.student_fees.update",), block_non_staff_writes=True,
    ))])
salary_bulk_router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("staff_payroll.screen.staff_salary.view",), create_keys=("staff_payroll.screen.staff_salary.create", "staff_payroll.feature.bulk_ops"), update_keys=("staff_payroll.screen.staff_salary.update",), block_non_staff_writes=True,
    ))])
library_bulk_router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("library_catalog.screen.main.view",), create_keys=("library_catalog.screen.main.create", "library_catalog.feature.bulk_ops"), update_keys=("library_catalog.screen.main.update",), block_non_staff_writes=True,
    ))])
attendance_bulk_router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("attendance.screen.main.view",), create_keys=("attendance.screen.main.create", "attendance.feature.bulk_import"), update_keys=("attendance.screen.main.update",), block_non_staff_writes=True,
    ))])
inventory_bulk_router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("inventory.screen.main.view",), create_keys=("inventory.screen.main.create", "inventory.feature.bulk_ops"), update_keys=("inventory.screen.main.update",), block_non_staff_writes=True,
    ))])
campus_bulk_router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("campus.screen.main.view",), create_keys=("campus.screen.main.create", "campus.feature.bulk_ops"), update_keys=("campus.screen.main.update",), block_non_staff_writes=True,
    ))])
academics_bulk_router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("classes.screen.main.view",), create_keys=("classes.screen.main.create",), update_keys=("classes.screen.main.update",), block_non_staff_writes=True,
    ))])
transport_bulk_router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("bus_tracking.screen.vehicles.view",), create_keys=("bus_tracking.screen.vehicles.create", "bus_tracking.feature.bulk_ops"), update_keys=("bus_tracking.screen.vehicles.update",), block_non_staff_writes=True,
    ))])
hostel_bulk_router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("hostel_mgmt.screen.main.view",), create_keys=("hostel_mgmt.screen.main.create",), update_keys=("hostel_mgmt.screen.main.update",), block_non_staff_writes=True,
    ))])
onboarding_suite_router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("users.screen.main.view", "institutes_tenants.screen.main.view"), create_keys=("users.feature.bulk_import", "users.screen.main.create"), update_keys=("users.screen.main.update",), block_non_staff_writes=True,
    ))])
async def exec_proc(sql: str, params: tuple = ()):
    """Execute stored procedure asynchronously using the shared db_pool."""
    from app.services.db_pool import exec_one as _pooled_exec_one
    row = await _pooled_exec_one(sql, params)
    if not row:
        return None
    return next(iter(row.values()))


async def _get_institute_info(institute_id: str) -> Dict[str, Any]:
    ctx = await exec_proc("SELECT public.fn_bulk_get_institute_context(%s::UUID) AS result;", (institute_id,)) or {}
    if not ctx.get("exists") or not ctx.get("data"):
        raise HTTPException(status_code=400, detail="Target institute/institute does not exist.")
    info = dict(ctx["data"])
    info["id"] = str(info["id"])
    if ctx.get("suspended"):
        raise HTTPException(
            status_code=400,
            detail=f"Institute '{info.get('name')}' is suspended. Cannot upload records.",
        )
    return info


class BulkJsonRowsRequest(BaseModel):
    entity: str = "default"
    mode: str = "COMMIT"
    institute_id: Optional[str] = None
    rows: List[Dict[str, Any]]


def _stream_file(content: bytes, filename: str, fmt: str) -> StreamingResponse:
    media = (
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        if fmt.lower() == "xlsx"
        else "text/csv; charset=utf-8"
    )
    return StreamingResponse(
        iter([content]),
        media_type=media,
        headers={"Content-Disposition": f"attachment; filename={filename}"},
    )


def _bulk_response(
    *,
    mode: str,
    entity: str,
    institute_id: str,
    institute_name: str,
    total_rows: int,
    valid_rows: List[Dict[str, Any]],
    imported: int,
    errors: List[Dict[str, Any]],
    extra: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    is_preview = str(mode or "COMMIT").upper() == "PREVIEW"
    count_val = len(valid_rows) if is_preview else imported
    payload: Dict[str, Any] = {
        "success": True,
        "mode": "PREVIEW" if is_preview else "COMMIT",
        "entity": entity,
        "institute_id": institute_id,
        "institute_name": institute_name,
        "imported": count_val,
        "imported_count": count_val,
        "failed": len(errors),
        "failed_count": len(errors),
        "summary": {
            "total_rows": total_rows,
            "valid_count": len(valid_rows),
            "imported_count": 0 if is_preview else imported,
            "failed_count": len(errors),
        },
        "preview": valid_rows[:100],
        "errors": errors,
    }
    if extra:
        payload.update(extra)
    return payload


def _parse_int_field(raw: Dict[str, Any], keys: tuple, label: str, default: Optional[int], errors_out: List[str]) -> Optional[int]:
    raw_val = get_field(raw, *keys)
    if raw_val == "":
        return default
    parsed = safe_int(raw_val)
    if parsed is None:
        errors_out.append(f"{label} '{raw_val}' must be a valid integer")
    return parsed


def _parse_float_field(raw: Dict[str, Any], keys: tuple, label: str, default: Optional[float], errors_out: List[str]) -> Optional[float]:
    raw_val = get_field(raw, *keys)
    if raw_val == "":
        return default
    parsed = safe_float(raw_val)
    if parsed is None:
        errors_out.append(f"{label} '{raw_val}' must be a valid number")
    return parsed


# ============================================================================
# 1. STUDENT FEES — TEMPLATE, EXPORT, BULK UPLOAD
# ============================================================================

FEE_STRUCTURE_HEADERS = [
    "Fee Name", "Fee Type", "Class Grade", "Section Name", "Frequency Type",
    "Billing Cycle", "Amount", "Due Day", "Grace Period Days", "Late Fine Amount",
    "Late Fine Type", "Academic Year", "Mandatory", "Refundable", "Description",
]

FEE_INVOICE_HEADERS = [
    "Student Email", "Admission Number", "Roll Number", "Title", "Fee Type",
    "Fee Plan", "Academic Year", "Amount", "Due Date", "Notes",
]


@fees_bulk_router.get("/student-fees/template")
async def download_student_fees_template(
    entity: str = Query("structures", pattern="^(structures|invoices)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    user: dict = Depends(require_bulk_admin),
):
    if entity == "invoices":
        headers = FEE_INVOICE_HEADERS
        rows = [
            ["aarav@shamiit.com", "", "", "Term 1 Tuition Fee", "Tuition", "Quarterly", "2026-27", 12500, "2026-07-10", "Q1 tuition installment"],
            ["", "ADM-2026-101", "", "Annual Lab & Library Fee", "Lab", "Annual", "2026-27", 3500, "2026-08-15", "Science lab charges"],
        ]
        fname, sheet = f"student_fee_invoices_template.{format}", "Fee_Invoices_Template"
    else:
        headers = FEE_STRUCTURE_HEADERS
        rows = [
            ["Tuition Fee - Class 10", "Tuition", "10", "All Sections", "Monthly", "Monthly", 4500, 10, 5, 100, "FLAT", "2026-27", "true", "false", "Standard monthly tuition"],
            ["Admission & Registration", "Admission", "All Classes", "All Sections", "One-Time", "One-Time", 15000, 15, 0, 0, "FLAT", "2026-27", "true", "false", "One-time admission charge"],
            ["Computer Lab Fee", "Lab", "10", "A", "Quarterly", "Quarterly", 2000, 10, 5, 50, "FLAT", "2026-27", "true", "false", "Quarterly IT lab access"],
        ]
        fname, sheet = f"student_fee_structures_template.{format}", "Fee_Structures_Template"

    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


@fees_bulk_router.get("/student-fees/export")
async def export_student_fees_full(
    entity: str = Query("roster", pattern="^(roster|structures|invoices)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    academic_year: str = Query("2026-27"),
    user: dict = Depends(require_bulk_admin),
):
    institute_id = resolve_institute_id(user)
    db_rows = await exec_proc(
        "SELECT public.fn_bulk_export_student_fees(%s::UUID, %s, %s) AS result;",
        (institute_id, entity, academic_year),
    ) or []

    if entity == "structures":
        headers = FEE_STRUCTURE_HEADERS
        rows = [[
            r.get("fee_name", ""), r.get("fee_type", ""), r.get("class_grade", "All Classes"),
            r.get("section_name", "All Sections"), r.get("frequency_type", "Monthly"),
            r.get("billing_cycle", "Monthly"), float(r.get("amount") or 0),
            r.get("due_day_of_cycle") or 10, r.get("grace_period_days") or 5,
            float(r.get("late_fine_amount") or 0), r.get("late_fine_type", "FLAT"),
            r.get("academic_year", academic_year), r.get("is_mandatory", True),
            r.get("is_refundable", False), r.get("description") or "",
        ] for r in db_rows]
        fname, sheet = f"student_fee_structures_export.{format}", "Fee_Structures"
    elif entity == "invoices":
        headers = ["Invoice #", "Student Name", "Email", "Class", "Title", "Fee Type", "Fee Plan", "Academic Year", "Total Billed", "Paid", "Balance", "Due Date", "Status"]
        rows = [[
            r.get("invoice_number", ""), r.get("full_name", ""), r.get("email", ""), r.get("class", ""),
            r.get("title", ""), r.get("fee_type", ""), r.get("fee_plan", ""), r.get("academic_year", ""),
            float(r.get("total_billed") or 0), float(r.get("paid_amount") or 0),
            float(r.get("balance_amount") or 0), str(r.get("due_date") or ""), r.get("status", ""),
        ] for r in db_rows]
        fname, sheet = f"student_fee_invoices_export.{format}", "Fee_Invoices"
    else:
        headers = ["Student Name", "Email", "Roll Number", "Class", "Fee Plan", "Total Billed (INR)", "Paid Amount (INR)", "Balance (INR)", "Status"]
        rows = [[
            r.get("full_name", ""), r.get("email", ""), r.get("roll_number", ""),
            r.get("class_name", ""), r.get("fee_plan", "Monthly"),
            float(r.get("total_billed") or 0), float(r.get("paid_amount") or 0),
            float(r.get("balance_amount") or 0), r.get("status", "Pending"),
        ] for r in db_rows]
        fname, sheet = f"student_fees_roster.{format}", "Student_Fees_Roster"

    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


async def _process_student_fees_bulk(
    rows: List[Dict[str, Any]], entity: str, mode: str, institute_id: str, user: dict
) -> Dict[str, Any]:
    institute_info = await _get_institute_info(institute_id)
    if not rows:
        raise HTTPException(status_code=400, detail="No rows provided for import.")

    is_preview = str(mode or "COMMIT").upper() == "PREVIEW"
    user_id = user.get("id")
    user_name = user.get("full_name") or user.get("email") or "Admin"
    valid_rows: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []

    if entity == "invoices":
        students_db = await exec_proc("SELECT public.fn_bulk_get_student_lookup(%s::UUID) AS result;", (institute_id,)) or []
        by_email = {str(s["email"]).strip().lower(): s for s in students_db if s.get("email")}
        by_adm = {str(s["admission_number"]).strip().lower(): s for s in students_db if s.get("admission_number")}
        by_roll = {str(s["roll_number"]).strip(): s for s in students_db if s.get("roll_number") is not None}

        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            s_email = get_field(raw, "student_email", "email").lower()
            s_adm = get_field(raw, "admission_number", "adm_no").lower()
            s_roll = get_field(raw, "roll_number", "roll_no")
            title = get_field(raw, "title", "invoice_title") or "Fee Invoice"
            fee_type = get_field(raw, "fee_type", "type") or "Tuition"
            fee_plan = get_field(raw, "fee_plan", "billing_cycle") or "Monthly"
            acad_year = get_field(raw, "academic_year") or "2026-27"
            due_date = safe_date_str(get_field(raw, "due_date"))
            notes = get_field(raw, "notes") or "Bulk imported invoice"

            row_errs: List[str] = []
            amount = _parse_float_field(raw, ("amount", "subtotal"), "Amount", None, row_errs)
            student = by_email.get(s_email) or by_adm.get(s_adm) or (by_roll.get(s_roll) if s_roll else None)
            if not student:
                row_errs.append("Student not found in your institute (match Student Email, Admission Number, or Roll Number)")
            if amount is None or amount <= 0:
                row_errs.append("Amount must be greater than 0")
            if get_field(raw, "due_date") and not due_date:
                row_errs.append("Invalid Due Date (use YYYY-MM-DD)")

            if row_errs:
                errors.append({"row": rnum, "identifier": s_email or s_adm or title or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue

            valid_rows.append({
                "row": rnum, "student_id": str(student["id"]), "student_name": student.get("full_name") or s_email,
                "title": title, "fee_type": fee_type, "fee_plan": fee_plan, "academic_year": acad_year,
                "amount": amount, "due_date": due_date, "notes": notes,
            })

        imported = 0
        if not is_preview:
            for item in valid_rows:
                try:
                    await exec_proc(
                        """
                        SELECT public.fn_create_student_fee_invoice(
                            %s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT,
                            %s::NUMERIC, %s::DATE, %s::TEXT, %s::TEXT, %s::UUID, %s::TEXT
                        ) AS result;
                        """,
                        (
                            institute_id, item["student_id"], item["fee_type"], item["fee_plan"],
                            item["academic_year"], item["amount"], item["due_date"],
                            item["title"], item["notes"], user_id, user_name,
                        ),
                    )
                    imported += 1
                except Exception as e:
                    errors.append({"row": item["row"], "identifier": item["student_name"], "error": str(e)})
    else:
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            fee_name = get_field(raw, "fee_name", "name")
            fee_type = get_field(raw, "fee_type", "type") or "Tuition"
            class_grade = get_field(raw, "class_grade", "class") or "All Classes"
            section_name = get_field(raw, "section_name", "section") or "All Sections"
            freq = get_field(raw, "frequency_type", "frequency") or "Monthly"
            cycle = get_field(raw, "billing_cycle", "cycle") or freq
            late_type = (get_field(raw, "late_fine_type") or "FLAT").upper()
            acad_year = get_field(raw, "academic_year") or "2026-27"
            mandatory = safe_bool(get_field(raw, "mandatory", "is_mandatory"), True)
            refundable = safe_bool(get_field(raw, "refundable", "is_refundable"), False)
            description = get_field(raw, "description") or ""

            row_errs = []
            amount = _parse_float_field(raw, ("amount",), "Amount", None, row_errs)
            due_day = _parse_int_field(raw, ("due_day", "due_day_of_cycle"), "Due Day", 10, row_errs)
            grace = _parse_int_field(raw, ("grace_period_days", "grace"), "Grace Period Days", 5, row_errs)
            late_fine = _parse_float_field(raw, ("late_fine_amount", "late_fine"), "Late Fine Amount", 0.0, row_errs)

            if not fee_name:
                row_errs.append("Fee Name is required")
            if amount is None or amount < 0:
                row_errs.append("Amount must be >= 0")
            if due_day is None or not (1 <= due_day <= 28):
                row_errs.append("Due Day must be between 1 and 28")
            if late_fine is None or late_fine < 0:
                row_errs.append("Late Fine Amount cannot be negative")
            if late_type not in ("FLAT", "PERCENT", "PERCENTAGE", "PER_DAY"):
                late_type = "FLAT"

            if row_errs:
                errors.append({"row": rnum, "identifier": fee_name or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue

            valid_rows.append({
                "row": rnum, "fee_name": fee_name, "fee_type": fee_type, "class_grade": class_grade,
                "section_name": section_name, "frequency_type": freq, "billing_cycle": cycle,
                "amount": amount, "due_day": due_day, "grace_period_days": max(0, grace or 0),
                "late_fine_amount": max(0.0, late_fine or 0.0), "late_fine_type": late_type,
                "academic_year": acad_year, "is_mandatory": mandatory, "is_refundable": refundable,
                "description": description,
            })

        imported = 0
        if not is_preview:
            for item in valid_rows:
                try:
                    await exec_proc(
                        """
                        SELECT public.fn_save_student_fee_structure(
                            %s::UUID, NULL::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT,
                            %s::NUMERIC, %s::TEXT, %s::BOOLEAN, %s::TEXT, %s::TEXT,
                            %s::INTEGER, %s::INTEGER, %s::NUMERIC, %s::TEXT, %s::BOOLEAN, %s::TEXT,
                            '2026-04-01'::DATE, '[]'::JSONB,
                            '{"d_1": true, "d_2": true, "d_5": true, "d_10": true, "d_due": true, "d_overdue": true}'::JSONB
                        ) AS result;
                        """,
                        (
                            institute_id, item["fee_name"], item["fee_type"], item["class_grade"],
                            item["billing_cycle"], item["amount"], item["description"], item["is_mandatory"],
                            item["section_name"], item["frequency_type"], item["due_day"],
                            item["grace_period_days"], item["late_fine_amount"], item["late_fine_type"],
                            item["is_refundable"], item["academic_year"],
                        ),
                    )
                    imported += 1
                except Exception as e:
                    errors.append({"row": item["row"], "identifier": item["fee_name"], "error": str(e)})

    return _bulk_response(
        mode=mode, entity=entity, institute_id=institute_id, institute_name=institute_info["name"],
        total_rows=len(rows), valid_rows=valid_rows, imported=imported, errors=errors,
    )


@fees_bulk_router.post("/student-fees/bulk-import")
async def bulk_import_student_fees_json(
    payload: BulkJsonRowsRequest, user: dict = Depends(require_bulk_admin)
):
    institute_id = resolve_institute_id(user, explicit_institute_id=payload.institute_id)
    entity = payload.entity if payload.entity in ("structures", "invoices") else "structures"
    return await _process_student_fees_bulk(payload.rows, entity, payload.mode, institute_id, user)


@fees_bulk_router.post("/student-fees/bulk-import/upload")
async def bulk_import_student_fees_file(
    file: UploadFile = File(...), entity: str = Form("structures"),
    mode: str = Form("PREVIEW"), institute_id: Optional[str] = Form(None),
    user: dict = Depends(require_bulk_admin),
):
    try:
        _, rows = parse_tabular_bytes(await file.read(), file.filename or "fees.csv")
        target_institute_id = resolve_institute_id(user, explicit_institute_id=institute_id)
        ent = entity if entity in ("structures", "invoices") else "structures"
        return await _process_student_fees_bulk(rows, ent, mode, target_institute_id, user)
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))


# ============================================================================
# 2. STAFF SALARY — TEMPLATE, EXPORT, BULK UPLOAD
# ============================================================================

SALARY_STRUCTURE_HEADERS = [
    "Staff Email", "Employee ID", "Basic Pay", "HRA", "DA", "TA",
    "Special Allowance", "Medical Allowance", "PF Deduction", "TDS",
    "Professional Tax", "Insurance Deduction", "Bank Name",
    "Account Number", "IFSC Code", "PAN Number", "Payment Mode",
]

SALARY_PAYOUT_HEADERS = [
    "Staff Email", "Employee ID", "Month", "Bonus", "Other Deductions",
    "Payment Status", "Payment Mode", "Transaction Reference", "Remarks",
]


@salary_bulk_router.get("/staff-salary/template")
async def download_staff_salary_template(
    entity: str = Query("structures", pattern="^(structures|payouts)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    user: dict = Depends(require_bulk_admin),
):
    if entity == "payouts":
        headers = SALARY_PAYOUT_HEADERS
        cur_m = datetime.now().strftime("%Y-%m")
        rows = [
            ["ramesh@shamiit.com", "", cur_m, 2500, 0, "Paid", "Direct Bank Transfer (NEFT/RTGS)", "NEFT-2026-001", "Monthly salary payout"],
            ["priya@shamiit.com", "", cur_m, 0, 500, "Paid", "Direct Bank Transfer (NEFT/RTGS)", "NEFT-2026-002", "Monthly salary payout"],
        ]
        fname, sheet = f"staff_salary_payouts_template.{format}", "Salary_Payouts_Template"
    else:
        headers = SALARY_STRUCTURE_HEADERS
        rows = [
            ["ramesh@shamiit.com", "", 45000, 18000, 4500, 2000, 3500, 1500, 3600, 2500, 200, 500, "HDFC Bank", "50100123456789", "HDFC0001234", "ABCDE1234F", "Direct Bank Transfer (NEFT/RTGS)"],
            ["priya@shamiit.com", "", 40000, 16000, 4000, 2000, 2500, 1500, 3200, 1500, 200, 500, "ICICI Bank", "000101234567", "ICIC0000001", "FGHIJ5678K", "Direct Bank Transfer (NEFT/RTGS)"],
        ]
        fname, sheet = f"staff_salary_structures_template.{format}", "Salary_Structures_Template"

    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


@salary_bulk_router.get("/staff-salary/export")
async def export_staff_salary_full(
    entity: str = Query("roster", pattern="^(roster|structures)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    month_str: Optional[str] = Query(None),
    user: dict = Depends(require_bulk_admin),
):
    institute_id = resolve_institute_id(user)
    m_str = month_str or datetime.now().strftime("%Y-%m")
    db_rows = await exec_proc(
        "SELECT public.fn_bulk_export_staff_salary(%s::UUID, %s, %s) AS result;",
        (institute_id, entity, m_str),
    ) or []

    if entity == "structures":
        headers = SALARY_STRUCTURE_HEADERS
        rows = [[
            r.get("email", ""), r.get("employee_id", ""),
            float(r.get("basic_pay") or 0), float(r.get("hra") or 0), float(r.get("da") or 0),
            float(r.get("ta") or 0), float(r.get("special_allowance") or 0), float(r.get("medical_allowance") or 0),
            float(r.get("pf_deduction") or 0), float(r.get("tds") or 0), float(r.get("professional_tax") or 200),
            float(r.get("insurance_deduction") or 0), r.get("bank_name", ""), r.get("account_number", ""),
            r.get("ifsc_code", ""), r.get("pan_number", ""), r.get("payment_mode", "Direct Bank Transfer (NEFT/RTGS)"),
        ] for r in db_rows]
        fname, sheet = f"staff_salary_structures_export.{format}", "Salary_Structures"
    else:
        headers = ["Staff Name", "Email", "Employee ID", "Department", "Role", "Basic Pay", "HRA", "Gross Salary", "Total Deductions", "Net Salary", "Payment Status", "Payment Mode", "Payslip Number"]
        rows = [[
            r.get("full_name", ""), r.get("email", ""), r.get("employee_id", ""),
            r.get("department", "Teaching"), r.get("role", ""),
            float(r.get("basic_pay") or 0), float(r.get("hra") or 0), float(r.get("gross_salary") or 0),
            float(r.get("total_deductions") or 0), float(r.get("net_salary") or 0),
            r.get("payment_status", "Pending"), r.get("payment_mode", ""), r.get("payslip_number", ""),
        ] for r in db_rows]
        fname, sheet = f"staff_salary_roster_{m_str}.{format}", "Staff_Salary_Roster"

    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


async def _process_staff_salary_bulk(
    rows: List[Dict[str, Any]], entity: str, mode: str, institute_id: str, user: dict
) -> Dict[str, Any]:
    institute_info = await _get_institute_info(institute_id)
    if not rows:
        raise HTTPException(status_code=400, detail="No rows provided for import.")

    is_preview = str(mode or "COMMIT").upper() == "PREVIEW"
    staff_db = await exec_proc("SELECT public.fn_bulk_get_staff_lookup(%s::UUID) AS result;", (institute_id,)) or []
    by_email = {str(s["email"]).strip().lower(): s for s in staff_db if s.get("email")}
    by_emp = {str(s["employee_id"]).strip().lower(): s for s in staff_db if s.get("employee_id")}

    valid_rows: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []

    if entity == "payouts":
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            email = get_field(raw, "staff_email", "email").lower()
            emp_id = get_field(raw, "employee_id", "emp_id").lower()
            month_str = get_field(raw, "month", "month_str") or datetime.now().strftime("%Y-%m")
            p_status = get_field(raw, "payment_status", "status") or "Paid"
            p_mode = get_field(raw, "payment_mode") or "Direct Bank Transfer (NEFT/RTGS)"
            txn_ref = get_field(raw, "transaction_reference", "ref") or ""
            remarks = get_field(raw, "remarks") or "Bulk payroll upload"

            staff = by_email.get(email) or by_emp.get(emp_id)
            row_errs: List[str] = []
            bonus = _parse_float_field(raw, ("bonus",), "Bonus", 0.0, row_errs)
            other_ded = _parse_float_field(raw, ("other_deductions",), "Other deductions", 0.0, row_errs)
            if not staff:
                row_errs.append("Staff member not found in your institute (match Staff Email or Employee ID)")
            if not re.match(r"^\d{4}-(0[1-9]|1[0-2])$", month_str):
                row_errs.append(f"Invalid Month '{month_str}' (use YYYY-MM)")
            if bonus is not None and bonus < 0:
                row_errs.append("Bonus must be >= 0")
            if other_ded is not None and other_ded < 0:
                row_errs.append("Other deductions must be >= 0")

            if row_errs:
                errors.append({"row": rnum, "identifier": email or emp_id or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue

            valid_rows.append({
                "row": rnum, "staff_id": str(staff["id"]), "staff_name": staff["full_name"],
                "month_str": month_str, "bonus": bonus, "other_deductions": other_ded,
                "payment_status": p_status, "payment_mode": p_mode,
                "transaction_reference": txn_ref, "remarks": remarks,
            })

        imported = 0
        if not is_preview:
            user_id = user.get("id")
            for item in valid_rows:
                try:
                    res = await exec_proc(
                        """
                        SELECT public.fn_bulk_process_staff_salary_payout_from_structure(
                            %s::UUID, %s::UUID, %s::TEXT, %s::NUMERIC, %s::NUMERIC,
                            %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT, %s::UUID
                        ) AS result;
                        """,
                        (
                            institute_id, item["staff_id"], item["month_str"],
                            item["bonus"], item["other_deductions"],
                            item["payment_status"], item["payment_mode"],
                            item["transaction_reference"], item["remarks"], user_id,
                        ),
                    ) or {}
                    if not res.get("success", True):
                        errors.append({"row": item["row"], "identifier": item["staff_name"], "error": res.get("error") or res.get("message", "Payout failed")})
                        continue
                    imported += 1
                except Exception as e:
                    errors.append({"row": item["row"], "identifier": item["staff_name"], "error": str(e)})
    else:
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            email = get_field(raw, "staff_email", "email").lower()
            emp_id = get_field(raw, "employee_id", "emp_id").lower()
            bank = get_field(raw, "bank_name") or "HDFC Bank"
            acc = get_field(raw, "account_number") or None
            ifsc = get_field(raw, "ifsc_code") or None
            pan = get_field(raw, "pan_number") or None
            pmode = get_field(raw, "payment_mode") or "Direct Bank Transfer (NEFT/RTGS)"

            staff = by_email.get(email) or by_emp.get(emp_id)
            row_errs = []
            basic = _parse_float_field(raw, ("basic_pay", "basic"), "Basic Pay", None, row_errs)
            hra = _parse_float_field(raw, ("hra",), "HRA", 0.0, row_errs)
            da = _parse_float_field(raw, ("da",), "DA", 0.0, row_errs)
            ta = _parse_float_field(raw, ("ta",), "TA", 0.0, row_errs)
            special = _parse_float_field(raw, ("special_allowance", "special"), "Special Allowance", 0.0, row_errs)
            medical = _parse_float_field(raw, ("medical_allowance", "medical"), "Medical Allowance", 0.0, row_errs)
            pf = _parse_float_field(raw, ("pf_deduction", "pf"), "PF Deduction", 0.0, row_errs)
            tds = _parse_float_field(raw, ("tds",), "TDS", 0.0, row_errs)
            ptax = _parse_float_field(raw, ("professional_tax", "ptax"), "Professional Tax", 200.0, row_errs)
            insurance = _parse_float_field(raw, ("insurance_deduction", "insurance"), "Insurance Deduction", 0.0, row_errs)

            if not staff:
                row_errs.append("Staff member not found in your institute (match Staff Email or Employee ID)")
            if basic is None or basic <= 0:
                row_errs.append("Basic Pay must be greater than 0")
            if any(x is not None and x < 0 for x in (hra, da, ta, special, medical, pf, tds, ptax, insurance)):
                row_errs.append("Allowances and deductions cannot be negative")

            if row_errs:
                errors.append({"row": rnum, "identifier": email or emp_id or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue

            valid_rows.append({
                "row": rnum, "staff_id": str(staff["id"]), "staff_name": staff["full_name"],
                "basic_pay": basic, "hra": hra or 0.0, "da": da or 0.0, "ta": ta or 0.0,
                "special_allowance": special or 0.0, "medical_allowance": medical or 0.0,
                "pf_deduction": pf or 0.0, "tds": tds or 0.0, "professional_tax": ptax or 0.0,
                "insurance_deduction": insurance or 0.0, "bank_name": bank,
                "account_number": acc, "ifsc_code": ifsc, "pan_number": pan, "payment_mode": pmode,
            })

        imported = 0
        if not is_preview:
            for item in valid_rows:
                try:
                    await exec_proc(
                        """
                        SELECT public.fn_create_staff_salary_structure(
                            %s::UUID, %s::UUID, %s::NUMERIC, %s::NUMERIC, %s::NUMERIC, %s::NUMERIC,
                            %s::NUMERIC, %s::NUMERIC, %s::NUMERIC, %s::NUMERIC, %s::NUMERIC, %s::NUMERIC,
                            %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT
                        ) AS result;
                        """,
                        (
                            institute_id, item["staff_id"], item["basic_pay"], item["hra"], item["da"],
                            item["ta"], item["special_allowance"], item["medical_allowance"],
                            item["pf_deduction"], item["tds"], item["professional_tax"],
                            item["insurance_deduction"], item["bank_name"], item["account_number"],
                            item["ifsc_code"], item["pan_number"], item["payment_mode"],
                        ),
                    )
                    imported += 1
                except Exception as e:
                    errors.append({"row": item["row"], "identifier": item["staff_name"], "error": str(e)})

    return _bulk_response(
        mode=mode, entity=entity, institute_id=institute_id, institute_name=institute_info["name"],
        total_rows=len(rows), valid_rows=valid_rows, imported=imported, errors=errors,
    )


@salary_bulk_router.post("/staff-salary/bulk-import")
async def bulk_import_staff_salary_json(
    payload: BulkJsonRowsRequest, user: dict = Depends(require_bulk_admin)
):
    institute_id = resolve_institute_id(user, explicit_institute_id=payload.institute_id)
    entity = payload.entity if payload.entity in ("structures", "payouts") else "structures"
    return await _process_staff_salary_bulk(payload.rows, entity, payload.mode, institute_id, user)


@salary_bulk_router.post("/staff-salary/bulk-import/upload")
async def bulk_import_staff_salary_file(
    file: UploadFile = File(...), entity: str = Form("structures"),
    mode: str = Form("PREVIEW"), institute_id: Optional[str] = Form(None),
    user: dict = Depends(require_bulk_admin),
):
    try:
        _, rows = parse_tabular_bytes(await file.read(), file.filename or "salary.csv")
        target_institute_id = resolve_institute_id(user, explicit_institute_id=institute_id)
        ent = entity if entity in ("structures", "payouts") else "structures"
        return await _process_staff_salary_bulk(rows, ent, mode, target_institute_id, user)
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))


# ============================================================================
# 3. LIBRARY — BOOKS & MEMBERS (TEMPLATE, EXPORT, UPLOAD)
# ============================================================================

LIBRARY_BOOK_HEADERS = [
    "Title", "Subtitle", "Author", "Publisher", "Category",
    "ISBN13", "ISBN10", "Year", "Pages", "Copies",
    "Rack", "Shelf", "Price", "Supplier",
]

LIBRARY_MEMBER_HEADERS = [
    "Email", "Phone", "Admission Number", "Membership Type", "Borrowing Limit",
]


@library_bulk_router.get("/books/template")
async def download_library_books_template(
    entity: str = Query("books", pattern="^(books|members)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    user: dict = Depends(require_bulk_admin),
):
    if entity == "members":
        headers = LIBRARY_MEMBER_HEADERS
        rows = [
            ["aarav@shamiit.com", "", "", "Student", 3],
            ["ramesh@shamiit.com", "", "", "Teacher", 5],
        ]
        fname, sheet = f"library_members_template.{format}", "Members_Template"
    else:
        headers = LIBRARY_BOOK_HEADERS
        rows = [
            ["The Psychology of Money", "Timeless Lessons on Wealth", "Morgan Housel", "Jaico Publishing", "Finance", "978-9390166268", "", 2020, 256, 4, "Rack A", "Shelf 1", 299.00, "Sapna Book House"],
            ["Concepts of Physics Vol 1", "", "H.C. Verma", "Bharati Bhawan", "Science", "978-8177091878", "", 2021, 462, 10, "Rack B", "Shelf 2", 480.00, "Academic Distributors"],
        ]
        fname, sheet = f"library_books_template.{format}", "Books_Template"
    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


@library_bulk_router.get("/members/export/full")
async def export_library_members_full(
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    user: dict = Depends(require_bulk_admin),
):
    institute_id = resolve_institute_id(user)
    db_rows = await exec_proc("SELECT public.fn_bulk_export_library_members(%s::UUID) AS result;", (institute_id,)) or []
    headers = ["Member Code", "Full Name", "Email", "Phone", "Role", "Membership Type", "Borrowing Limit", "Status", "Expiry Date"]
    rows = [[
        r.get("member_code", ""), r.get("full_name", ""), r.get("email", ""),
        r.get("phone", ""), r.get("role", ""), r.get("membership_type", ""),
        r.get("borrowing_limit", 3), r.get("status", "ACTIVE"), r.get("expiry_date", ""),
    ] for r in db_rows]
    fname = f"library_members_export.{format}"
    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": "Library_Members", "headers": headers, "rows": rows}]), fname, "xlsx")


async def _process_library_books_bulk(
    rows: List[Dict[str, Any]], mode: str, institute_id: str, user: dict
) -> Dict[str, Any]:
    institute_info = await _get_institute_info(institute_id)
    if not rows:
        raise HTTPException(status_code=400, detail="No rows provided for import.")

    is_preview = str(mode or "COMMIT").upper() == "PREVIEW"
    user_id = user.get("id")
    existing_list = await exec_proc("SELECT public.fn_bulk_get_library_existing_isbns(%s::UUID) AS result;", (institute_id,)) or []
    existing_isbns = {str(x).strip() for x in existing_list if x}

    valid_records: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []
    duplicates: List[Dict[str, Any]] = []

    for idx, raw in enumerate(rows, start=1):
        rnum = safe_int(raw.get("_row_number"), idx) or idx
        title = get_field(raw, "title", "book_title")
        subtitle = get_field(raw, "subtitle") or None
        author = get_field(raw, "author")
        publisher = get_field(raw, "publisher") or None
        category = get_field(raw, "category", "category_name") or "General"
        isbn13 = get_field(raw, "isbn13", "isbn", "isbn_13")
        isbn10 = get_field(raw, "isbn10", "isbn_10") or None
        rack = get_field(raw, "rack", "rack_location") or "Rack 1"
        shelf = get_field(raw, "shelf", "shelf_location") or "Shelf 1"
        supplier = get_field(raw, "supplier") or "Imported"

        row_errs: List[str] = []
        year = _parse_int_field(raw, ("year", "publication_year"), "Publication Year", 2026, row_errs)
        pages = _parse_int_field(raw, ("pages",), "Pages", None, row_errs)
        copies = _parse_int_field(raw, ("copies", "copies_count", "total_copies"), "Copies", 1, row_errs)
        price = _parse_float_field(raw, ("price", "purchase_price"), "Price", 0.0, row_errs)

        if not title:
            row_errs.append("Title is required")
        if not author:
            row_errs.append("Author is required")
        if copies is None or copies < 1 or copies > 500:
            row_errs.append("Copies must be between 1 and 500")
        if price is not None and price < 0:
            row_errs.append("Price cannot be negative")
        if year is not None and (year < 1400 or year > 2100):
            row_errs.append("Publication Year out of valid range (1400-2100)")

        if row_errs:
            errors.append({"row": rnum, "identifier": title or f"Row {rnum}", "error": "; ".join(row_errs)})
            continue

        if isbn13 and isbn13 in existing_isbns:
            msg = f"Duplicate ISBN '{isbn13}' already exists in this institute's catalogue"
            duplicates.append({"row_number": rnum, "isbn": isbn13, "title": title, "reason": msg})
            errors.append({"row": rnum, "identifier": title, "error": msg})
            continue
        if isbn13:
            existing_isbns.add(isbn13)

        valid_records.append({
            "row": rnum, "title": title, "subtitle": subtitle, "author": author,
            "publisher": publisher, "isbn13": isbn13, "isbn10": isbn10,
            "category_name": category, "publication_year": year, "pages": pages,
            "rack_location": rack, "shelf_location": shelf, "purchase_price": price,
            "supplier": supplier, "copies_count": copies,
        })

    imported = 0
    if not is_preview and valid_records:
        for item in valid_records:
            try:
                await exec_proc(
                    "SELECT public.fn_bulk_import_library_book_with_copies(%s::UUID, %s::UUID, %s::JSONB) AS result;",
                    (institute_id, user_id, json.dumps(item)),
                )
                imported += 1
            except Exception as e:
                errors.append({"row": item["row"], "identifier": item["title"], "error": str(e)})

    return _bulk_response(
        mode=mode, entity="books", institute_id=institute_id, institute_name=institute_info["name"],
        total_rows=len(rows), valid_rows=valid_records, imported=imported, errors=errors,
        extra={"duplicates": duplicates, "summary": {
            "total_processed": len(rows), "total_rows": len(rows),
            "valid_count": len(valid_records),
            "imported_count": len(valid_records) if is_preview else imported,
            "duplicates_count": len(duplicates),
            "invalid_count": len(errors) - len(duplicates),
            "failed_count": len(errors),
        }},
    )


async def _process_library_members_bulk(
    rows: List[Dict[str, Any]], mode: str, institute_id: str, user: dict
) -> Dict[str, Any]:
    institute_info = await _get_institute_info(institute_id)
    if not rows:
        raise HTTPException(status_code=400, detail="No rows provided for import.")

    is_preview = str(mode or "COMMIT").upper() == "PREVIEW"
    user_id = user.get("id")
    ctx = await exec_proc("SELECT public.fn_bulk_get_library_members_context(%s::UUID) AS result;", (institute_id,)) or {}
    profiles = ctx.get("profiles") or []
    existing_ids = set(ctx.get("existing_profile_ids") or [])
    by_email = {str(p["email"]).strip().lower(): p for p in profiles if p.get("email")}
    by_phone = {str(p["phone"]).strip(): p for p in profiles if p.get("phone")}
    by_adm = {str(p["admission_number"]).strip().lower(): p for p in profiles if p.get("admission_number")}
    by_emp = {str(p["employee_id"]).strip().lower(): p for p in profiles if p.get("employee_id")}

    valid_rows: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []
    seen_pids = set()

    for idx, raw in enumerate(rows, start=1):
        rnum = safe_int(raw.get("_row_number"), idx) or idx
        email = get_field(raw, "email").lower()
        phone = get_field(raw, "phone")
        adm = get_field(raw, "admission_number", "adm_no").lower()
        emp = get_field(raw, "employee_id", "emp_id").lower()
        prof = by_email.get(email) or by_phone.get(phone) or by_adm.get(adm) or by_emp.get(emp)
        row_errs: List[str] = []
        limit = _parse_int_field(raw, ("borrowing_limit",), "Borrowing Limit", 3, row_errs)
        if not prof:
            row_errs.append("User profile not found in your institute")
        elif str(prof["id"]) in existing_ids:
            row_errs.append("User is already an active library member")
        elif str(prof["id"]) in seen_pids:
            row_errs.append("Duplicate member inside uploaded file")

        if row_errs:
            errors.append({"row": rnum, "identifier": email or adm or phone or f"Row {rnum}", "error": "; ".join(row_errs)})
            continue

        seen_pids.add(str(prof["id"]))
        mtype = get_field(raw, "membership_type") or ("Teacher" if prof.get("role") == "teacher" else "Student")
        valid_rows.append({
            "row": rnum, "profile_id": str(prof["id"]), "full_name": prof.get("full_name", ""),
            "membership_type": mtype, "borrowing_limit": max(1, limit or 3),
        })

    imported = 0
    if not is_preview:
        for item in valid_rows:
            try:
                res = await exec_proc(
                    "SELECT public.fn_bulk_import_library_member(%s::UUID, %s::UUID, %s::UUID, %s, %s::INTEGER) AS result;",
                    (institute_id, user_id, item["profile_id"], item["membership_type"], item["borrowing_limit"]),
                ) or {}
                if not res.get("success"):
                    errors.append({"row": item["row"], "identifier": item["full_name"], "error": res.get("error", "Import failed")})
                else:
                    imported += 1
            except Exception as e:
                errors.append({"row": item["row"], "identifier": item["full_name"], "error": str(e)})

    return _bulk_response(
        mode=mode, entity="members", institute_id=institute_id, institute_name=institute_info["name"],
        total_rows=len(rows), valid_rows=valid_rows, imported=imported, errors=errors,
    )


@library_bulk_router.post("/books/import/upload")
async def import_books_file_upload(
    file: UploadFile = File(...), entity: str = Form("books"),
    mode: str = Form("PREVIEW"), institute_id: Optional[str] = Form(None),
    user: dict = Depends(require_bulk_admin),
):
    try:
        _, rows = parse_tabular_bytes(await file.read(), file.filename or "library.csv")
        target_institute_id = resolve_institute_id(user, explicit_institute_id=institute_id)
        if entity == "members":
            return await _process_library_members_bulk(rows, mode, target_institute_id, user)
        return await _process_library_books_bulk(rows, mode, target_institute_id, user)
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))


# ============================================================================
# 4. ATTENDANCE — TEMPLATE, EXPORT, BULK UPLOAD (STUDENT & STAFF)
# ============================================================================

STUDENT_ATTENDANCE_HEADERS = ["Student Email", "Admission Number", "Roll Number", "Class Name", "Attendance Date", "Status", "Remarks"]
STAFF_ATTENDANCE_HEADERS = ["Staff Email", "Employee ID", "Attendance Date", "Status", "Check In", "Check Out", "Is WFH", "Remarks"]
VALID_ATTENDANCE_STATUSES = {"PRESENT", "ABSENT", "LATE", "HALF_DAY", "ON_LEAVE"}


@attendance_bulk_router.get("/template")
async def download_attendance_template(
    entity: str = Query("student", pattern="^(student|staff)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    attendance_date: Optional[str] = Query(None),
    user: dict = Depends(require_bulk_admin),
):
    dt = attendance_date or date.today().isoformat()
    if entity == "staff":
        headers = STAFF_ATTENDANCE_HEADERS
        rows = [["ramesh@shamiit.com", "", dt, "PRESENT", "08:45", "16:30", "false", "On time"], ["priya@shamiit.com", "", dt, "LATE", "09:15", "16:30", "false", "Traffic delay"]]
        fname, sheet = f"staff_attendance_template.{format}", "Staff_Attendance_Template"
    else:
        headers = STUDENT_ATTENDANCE_HEADERS
        rows = [["aarav@shamiit.com", "", "1", "10A", dt, "PRESENT", ""], ["vihaan@shamiit.com", "", "2", "10A", dt, "ABSENT", "Parent informed"]]
        fname, sheet = f"student_attendance_template.{format}", "Student_Attendance_Template"

    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


@attendance_bulk_router.get("/export/all")
async def export_attendance_all(
    entity: str = Query("student", pattern="^(student|staff)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    attendance_date: Optional[str] = Query(None),
    user: dict = Depends(require_bulk_admin),
):
    institute_id = resolve_institute_id(user)
    dt = safe_date_str(attendance_date) if attendance_date else None
    db_rows = await exec_proc("SELECT public.fn_bulk_export_attendance(%s::UUID, %s, %s::DATE) AS result;", (institute_id, entity, dt)) or []
    if entity == "staff":
        headers = ["Staff Name", "Email", "Employee ID", "Department", "Date", "Status", "Check In", "Check Out", "Is WFH", "Remarks"]
        rows = [[r.get("full_name", ""), r.get("email", ""), r.get("employee_id", ""), r.get("department", ""), r.get("att_date", ""), r.get("status", "NOT_MARKED"), r.get("check_in", ""), r.get("check_out", ""), r.get("is_wfh", False), r.get("remarks", "")] for r in db_rows]
        fname, sheet = f"staff_attendance_export.{format}", "Staff_Attendance"
    else:
        headers = ["Student Name", "Email", "Admission No", "Roll No", "Class", "Date", "Status", "Remarks"]
        rows = [[r.get("full_name", ""), r.get("email", ""), r.get("admission_number", ""), r.get("roll_number") if r.get("roll_number") is not None else "", r.get("class_name", ""), r.get("att_date", ""), r.get("status", "NOT_MARKED"), r.get("remarks", "")] for r in db_rows]
        fname, sheet = f"student_attendance_export.{format}", "Student_Attendance"

    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


async def _process_attendance_bulk(
    rows: List[Dict[str, Any]], entity: str, mode: str, institute_id: str, user: dict
) -> Dict[str, Any]:
    institute_info = await _get_institute_info(institute_id)
    if not rows:
        raise HTTPException(status_code=400, detail="No rows provided for import.")

    is_preview = str(mode or "COMMIT").upper() == "PREVIEW"
    user_id = user.get("id")
    lookup = await exec_proc("SELECT public.fn_bulk_get_attendance_lookup(%s::UUID, %s) AS result;", (institute_id, entity)) or {}
    people = lookup.get("people") or []
    valid_rows: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []

    if entity == "staff":
        by_email = {str(s["email"]).strip().lower(): s for s in people if s.get("email")}
        by_emp = {str(s["employee_id"]).strip().lower(): s for s in people if s.get("employee_id")}

        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            email = get_field(raw, "staff_email", "email").lower()
            emp_id = get_field(raw, "employee_id", "emp_id").lower()
            att_date = safe_date_str(get_field(raw, "attendance_date", "date")) or date.today().isoformat()
            st = (get_field(raw, "status") or "PRESENT").upper().replace(" ", "_")
            check_in = get_field(raw, "check_in", "check_in_time") or None
            check_out = get_field(raw, "check_out", "check_out_time") or None
            is_wfh = safe_bool(get_field(raw, "is_wfh", "wfh"), False)
            remarks = get_field(raw, "remarks") or ""

            staff = by_email.get(email) or by_emp.get(emp_id)
            row_errs = []
            if not staff:
                row_errs.append("Staff member not found in your institute (match Staff Email or Employee ID)")
            if st not in VALID_ATTENDANCE_STATUSES:
                row_errs.append(f"Invalid Status '{st}' (use PRESENT, ABSENT, LATE, HALF_DAY, ON_LEAVE)")

            if row_errs:
                errors.append({"row": rnum, "identifier": email or emp_id or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue

            valid_rows.append({
                "row": rnum, "employee_id": str(staff["id"]), "staff_name": staff["full_name"],
                "attendance_date": att_date, "status": st, "check_in_time": check_in,
                "check_out_time": check_out, "is_wfh": is_wfh, "remarks": remarks,
            })

        imported = 0
        if not is_preview:
            for item in valid_rows:
                try:
                    await exec_proc(
                        "SELECT public.fn_bulk_upsert_staff_attendance(%s::UUID, %s::UUID, %s::UUID, %s::DATE, %s, %s::TIME, %s::TIME, %s, %s) AS result;",
                        (institute_id, user_id, item["employee_id"], item["attendance_date"], item["status"], item["check_in_time"], item["check_out_time"], item["is_wfh"], item["remarks"]),
                    )
                    imported += 1
                except Exception as e:
                    errors.append({"row": item["row"], "identifier": item["staff_name"], "error": str(e)})
    else:
        by_email = {str(s["email"]).strip().lower(): s for s in people if s.get("email")}
        by_adm = {str(s["admission_number"]).strip().lower(): s for s in people if s.get("admission_number")}
        by_class_roll = {(str(s.get("class") or "").strip().lower(), str(s["roll_number"]).strip()): s for s in people if s.get("roll_number") is not None}
        class_id_by_name = {str(c["name"]).strip().lower(): str(c["id"]) for c in (lookup.get("classes") or []) if c.get("name")}

        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            email = get_field(raw, "student_email", "email").lower()
            adm = get_field(raw, "admission_number", "adm_no").lower()
            roll = get_field(raw, "roll_number", "roll_no")
            cls_name = get_field(raw, "class_name", "class").lower()
            att_date = safe_date_str(get_field(raw, "attendance_date", "date")) or date.today().isoformat()
            st = (get_field(raw, "status") or "PRESENT").upper().replace(" ", "_")
            remarks = get_field(raw, "remarks") or ""

            student = by_email.get(email) or by_adm.get(adm) or (by_class_roll.get((cls_name, roll)) if roll else None)
            row_errs = []
            if not student:
                row_errs.append("Student not found in your institute (match Student Email, Admission Number, or Class + Roll Number)")
            if st not in VALID_ATTENDANCE_STATUSES:
                row_errs.append(f"Invalid Status '{st}' (use PRESENT, ABSENT, LATE, HALF_DAY, ON_LEAVE)")

            if row_errs:
                errors.append({"row": rnum, "identifier": email or adm or roll or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue

            resolved_cls = cls_name or str(student.get("class") or "").strip().lower()
            valid_rows.append({
                "row": rnum, "student_id": str(student["id"]), "student_name": student["full_name"],
                "class_id": class_id_by_name.get(resolved_cls), "attendance_date": att_date, "status": st, "remarks": remarks,
            })

        imported = 0
        if not is_preview:
            for item in valid_rows:
                try:
                    await exec_proc(
                        "SELECT public.fn_bulk_upsert_student_attendance(%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::DATE, %s, %s) AS result;",
                        (institute_id, user_id, item["student_id"], item["class_id"], item["attendance_date"], item["status"], item["remarks"]),
                    )
                    imported += 1
                except Exception as e:
                    errors.append({"row": item["row"], "identifier": item["student_name"], "error": str(e)})

    return _bulk_response(
        mode=mode, entity=entity, institute_id=institute_id, institute_name=institute_info["name"],
        total_rows=len(rows), valid_rows=valid_rows, imported=imported, errors=errors,
    )


@attendance_bulk_router.post("/bulk-import")
async def bulk_import_attendance_json(payload: BulkJsonRowsRequest, user: dict = Depends(require_bulk_admin)):
    institute_id = resolve_institute_id(user, explicit_institute_id=payload.institute_id)
    entity = payload.entity if payload.entity in ("student", "staff") else "student"
    return await _process_attendance_bulk(payload.rows, entity, payload.mode, institute_id, user)


@attendance_bulk_router.post("/bulk-import/upload")
async def bulk_import_attendance_file(
    file: UploadFile = File(...), entity: str = Form("student"),
    mode: str = Form("PREVIEW"), institute_id: Optional[str] = Form(None),
    user: dict = Depends(require_bulk_admin),
):
    try:
        _, rows = parse_tabular_bytes(await file.read(), file.filename or "attendance.csv")
        target_institute_id = resolve_institute_id(user, explicit_institute_id=institute_id)
        ent = entity if entity in ("student", "staff") else "student"
        return await _process_attendance_bulk(rows, ent, mode, target_institute_id, user)
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))


# ============================================================================
# 5. INVENTORY — TEMPLATE & BULK UPLOAD
# ============================================================================

INVENTORY_ITEM_HEADERS = [
    "SKU", "Barcode", "Item Name", "Category", "Unit", "Purchase Price",
    "Selling Price", "Min Stock", "Max Stock", "Reorder Quantity",
    "Initial Stock", "Store Code", "Description", "Status",
]

INVENTORY_STORE_HEADERS = [
    "Store Code", "Store Name", "Location", "Building", "Floor",
    "Department Name", "Contact Phone", "Capacity SqFt",
]


@inventory_bulk_router.get("/template")
async def download_inventory_template(
    entity: str = Query("items", pattern="^(items|stores)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    user: dict = Depends(require_bulk_admin),
):
    if entity == "stores":
        headers = INVENTORY_STORE_HEADERS
        rows = [["STR-MAIN", "Central Main Store", "Ground Floor, Admin Block", "Admin Block", "Ground", "Administration", "9876543210", 1200], ["STR-LAB", "Science Lab Store", "Block B, 1st Floor", "Block B", "First", "Science", "9876501234", 500]]
        fname, sheet = f"inventory_stores_template.{format}", "Inventory_Stores_Template"
    else:
        headers = INVENTORY_ITEM_HEADERS
        rows = [["SKU-STN-001", "890123450001", "A4 Copier Paper (500 Sheets)", "Stationery", "Ream", 220.0, 250.0, 20, 500, 50, 100, "", "75 GSM bright white A4 paper", "Active"], ["SKU-LAB-002", "890123450002", "Borosilicate Beaker 250ml", "Lab Equipment", "Pcs", 140.0, 180.0, 10, 200, 25, 40, "", "Heat resistant laboratory glassware", "Active"]]
        fname, sheet = f"inventory_items_template.{format}", "Inventory_Items_Template"

    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


async def _process_inventory_bulk(
    rows: List[Dict[str, Any]], entity: str, mode: str, institute_id: str, user: dict
) -> Dict[str, Any]:
    institute_info = await _get_institute_info(institute_id)
    if not rows:
        raise HTTPException(status_code=400, detail="No rows provided for import.")

    is_preview = str(mode or "COMMIT").upper() == "PREVIEW"
    user_id = user.get("id")
    ctx = await exec_proc("SELECT public.fn_bulk_get_inventory_context(%s::UUID) AS result;", (institute_id,)) or {}
    stores_list = ctx.get("stores") or []
    valid_rows: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []

    if entity == "stores":
        existing_codes = {str(s["store_code"]).upper() for s in stores_list if s.get("store_code")}
        seen_codes = set()

        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            code = get_field(raw, "store_code", "code").upper()
            name = get_field(raw, "store_name", "name")
            loc = get_field(raw, "location") or "Main Campus"
            bldg = get_field(raw, "building") or ""
            flr = get_field(raw, "floor") or ""
            dept = get_field(raw, "department_name", "department") or "General"
            phone = get_field(raw, "contact_phone", "phone") or ""
            row_errs: List[str] = []
            cap = _parse_int_field(raw, ("capacity_sqft", "capacity"), "Capacity SqFt", 500, row_errs)

            if not code:
                row_errs.append("Store Code is required")
            if not name:
                row_errs.append("Store Name is required")
            if code and code in seen_codes:
                row_errs.append(f"Duplicate Store Code '{code}' inside file")
            if code and code in existing_codes:
                row_errs.append(f"Store Code '{code}' already exists in this institute")

            if row_errs:
                errors.append({"row": rnum, "identifier": code or name or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            seen_codes.add(code)
            valid_rows.append({
                "row": rnum, "store_code": code, "store_name": name, "location": loc,
                "building": bldg, "floor": flr, "department_name": dept,
                "contact_phone": phone, "capacity_sqft": max(0, cap or 0),
            })

        imported = 0
        if not is_preview:
            for item in valid_rows:
                try:
                    await exec_proc("SELECT public.fn_bulk_upsert_inventory_store(%s::UUID, %s::JSONB) AS result;", (institute_id, json.dumps(item)))
                    imported += 1
                except Exception as e:
                    errors.append({"row": item["row"], "identifier": item["store_code"], "error": str(e)})
    else:
        store_by_code = {str(r["store_code"]).upper(): str(r["id"]) for r in stores_list if r.get("store_code") and r.get("is_active", True)}
        default_store_id = next(iter(store_by_code.values()), None)
        existing_skus = {str(s).upper() for s in (ctx.get("existing_skus") or []) if s}
        seen_skus = set()

        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            sku = get_field(raw, "sku").upper()
            barcode = get_field(raw, "barcode") or None
            name = get_field(raw, "item_name", "name")
            cat = get_field(raw, "category") or "Stationery"
            unit = get_field(raw, "unit") or "Pcs"
            store_code = get_field(raw, "store_code").upper()
            desc = get_field(raw, "description") or ""
            st = get_field(raw, "status") or "Active"

            row_errs = []
            p_price = _parse_float_field(raw, ("purchase_price", "cost_price"), "Purchase Price", 0.0, row_errs)
            s_price = _parse_float_field(raw, ("selling_price", "price"), "Selling Price", 0.0, row_errs)
            min_s = _parse_int_field(raw, ("min_stock", "min_stock_level"), "Min Stock", 10, row_errs)
            max_s = _parse_int_field(raw, ("max_stock", "max_stock_level"), "Max Stock", 1000, row_errs)
            reorder = _parse_int_field(raw, ("reorder_quantity",), "Reorder Quantity", 25, row_errs)
            init_stock = _parse_float_field(raw, ("initial_stock", "current_stock"), "Initial Stock", 0.0, row_errs)

            if not name:
                row_errs.append("Item Name is required")
            if p_price is not None and p_price < 0:
                row_errs.append("Purchase Price cannot be negative")
            if s_price is not None and s_price < 0:
                row_errs.append("Selling Price cannot be negative")
            if init_stock is not None and init_stock < 0:
                row_errs.append("Initial Stock cannot be negative")
            if min_s is not None and max_s is not None and min_s > max_s:
                row_errs.append("Min Stock cannot exceed Max Stock")
            if sku and sku in seen_skus:
                row_errs.append(f"Duplicate SKU '{sku}' inside file")
            if sku and sku in existing_skus:
                row_errs.append(f"SKU '{sku}' already exists in this institute")

            if row_errs:
                errors.append({"row": rnum, "identifier": sku or name or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            if sku:
                seen_skus.add(sku)

            resolved_store = store_by_code.get(store_code) if store_code else default_store_id
            valid_rows.append({
                "row": rnum, "sku": sku or None, "barcode": barcode, "item_name": name,
                "category": cat, "unit": unit, "purchase_price": p_price, "selling_price": s_price,
                "min_stock": max(0, min_s or 0), "max_stock": max(0, max_s or 1000),
                "reorder_quantity": max(0, reorder or 0), "initial_stock": init_stock or 0.0,
                "preferred_store_id": resolved_store, "description": desc, "status": st,
            })

        imported = 0
        if not is_preview:
            if not default_store_id and any(r["initial_stock"] > 0 for r in valid_rows):
                default_store_id = str(await exec_proc("SELECT public.fn_bulk_ensure_default_inventory_store(%s::UUID) AS result;", (institute_id,)) or "") or None

            for item in valid_rows:
                try:
                    payload_dict = {
                        "sku": item["sku"], "barcode": item["barcode"], "item_name": item["item_name"],
                        "category": item["category"], "unit": item["unit"],
                        "purchase_price": item["purchase_price"], "selling_price": item["selling_price"],
                        "min_stock": item["min_stock"], "max_stock": item["max_stock"],
                        "reorder_quantity": item["reorder_quantity"],
                        "preferred_store_id": item["preferred_store_id"] or default_store_id,
                        "description": item["description"], "status": item["status"],
                    }
                    res = await exec_proc("SELECT public.fn_inventory_upsert_item(%s::UUID, %s::JSONB, %s::UUID) AS res;", (institute_id, json.dumps(payload_dict), user_id)) or {}
                    if not res.get("success"):
                        errors.append({"row": item["row"], "identifier": item["item_name"], "error": res.get("error", "Save failed")})
                        continue
                    item_id = res.get("item_id") or (res.get("item") or {}).get("id")
                    store_id_use = item["preferred_store_id"] or default_store_id
                    if item["initial_stock"] > 0 and item_id and store_id_use:
                        await exec_proc(
                            "SELECT public.fn_inventory_receive_stock(%s::UUID, %s::JSONB, %s::UUID) AS res;",
                            (institute_id, json.dumps({"item_id": str(item_id), "store_id": str(store_id_use), "quantity": item["initial_stock"], "unit_rate": item["purchase_price"], "remarks": "Opening stock from bulk upload"}), user_id),
                        )
                    imported += 1
                except Exception as e:
                    errors.append({"row": item["row"], "identifier": item["item_name"], "error": str(e)})

    return _bulk_response(
        mode=mode, entity=entity, institute_id=institute_id, institute_name=institute_info["name"],
        total_rows=len(rows), valid_rows=valid_rows, imported=imported, errors=errors,
    )


@inventory_bulk_router.post("/bulk-import")
async def bulk_import_inventory_json(payload: BulkJsonRowsRequest, user: dict = Depends(require_bulk_admin)):
    institute_id = resolve_institute_id(user, explicit_institute_id=payload.institute_id)
    entity = payload.entity if payload.entity in ("items", "stores") else "items"
    return await _process_inventory_bulk(payload.rows, entity, payload.mode, institute_id, user)


@inventory_bulk_router.post("/bulk-import/upload")
async def bulk_import_inventory_file(
    file: UploadFile = File(...), entity: str = Form("items"),
    mode: str = Form("PREVIEW"), institute_id: Optional[str] = Form(None),
    user: dict = Depends(require_bulk_admin),
):
    try:
        _, rows = parse_tabular_bytes(await file.read(), file.filename or "inventory.csv")
        target_institute_id = resolve_institute_id(user, explicit_institute_id=institute_id)
        ent = entity if entity in ("items", "stores") else "items"
        return await _process_inventory_bulk(rows, ent, mode, target_institute_id, user)
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))


# ============================================================================
# 6. CAMPUS MANAGEMENT — TEMPLATE & BULK UPLOAD (BUILDINGS, FLOORS, ROOMS, FACILITIES)
# ============================================================================

CAMPUS_BUILDING_HEADERS = ["Building Code", "Building Name", "Building Type", "Total Floors", "Total Area", "Area Unit", "Construction Year", "Manager Name", "Manager Contact", "Department", "Status", "Address", "Description"]
CAMPUS_FLOOR_HEADERS = ["Building Code", "Floor Code", "Floor Name", "Floor Level", "Floor Type", "Area", "Status", "Description"]
CAMPUS_ROOM_HEADERS = ["Building Code", "Floor Code", "Room Number", "Room Name", "Room Type", "Capacity", "Status"]
CAMPUS_FACILITY_HEADERS = ["Facility Code", "Facility Name", "Category", "Building Code", "Floor Code", "Capacity", "Area", "Manager Name", "Manager Phone", "Status", "Description"]


@campus_bulk_router.get("/template")
async def download_campus_template(
    entity: str = Query("rooms", pattern="^(buildings|floors|rooms|facilities)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    user: dict = Depends(require_bulk_admin),
):
    if entity == "buildings":
        headers, rows, sheet = CAMPUS_BUILDING_HEADERS, [["B1", "Academic Block A", "Academic", 3, 25000, "sq ft", 2020, "Mr. Rajeev Menon", "9876543210", "Academics", "Active", "North Wing", "Main academic classrooms & labs"], ["B2", "Science & Innovation Wing", "Laboratory", 2, 14000, "sq ft", 2022, "Dr. Sunita Rao", "9876501122", "Science", "Active", "East Wing", "Physics, Chemistry & Robotics labs"]], "Buildings_Template"
    elif entity == "floors":
        headers, rows, sheet = CAMPUS_FLOOR_HEADERS, [["B1", "G", "Ground Floor", 0, "Ground", 8500, "Active", "Reception & Lower Primary"], ["B1", "F1", "First Floor", 1, "Standard", 8250, "Active", "Secondary Classrooms"]], "Floors_Template"
    elif entity == "facilities":
        headers, rows, sheet = CAMPUS_FACILITY_HEADERS, [["FAC-AUD-01", "Main Auditorium", "Auditorium", "B1", "G", 500, 6000, "Mr. Anand Verma", "9811122233", "Operational", "Central multi-purpose auditorium"], ["FAC-LAB-01", "AI & Robotics Lab", "Specialized Laboratory", "B1", "F1", 40, 1200, "Ms. Kavita Singh", "9822233344", "Operational", "Equipped with 40 workstations"]], "Facilities_Template"
    else:
        headers, rows, sheet = CAMPUS_ROOM_HEADERS, [["B1", "G", "G001", "Grade 1-A Classroom", "Classroom", 35, "Available"], ["B1", "F1", "101", "Physics Laboratory", "Science Lab", 30, "Available"]], "Rooms_Template"

    fname = f"campus_{entity}_template.{format}"
    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


async def _process_campus_bulk(
    rows: List[Dict[str, Any]], entity: str, mode: str, institute_id: str, user: dict
) -> Dict[str, Any]:
    institute_info = await _get_institute_info(institute_id)
    if not rows:
        raise HTTPException(status_code=400, detail="No rows provided for import.")

    is_preview = str(mode or "COMMIT").upper() == "PREVIEW"
    user_id = user.get("id")
    ctx = await exec_proc("SELECT public.fn_bulk_get_campus_context(%s::UUID) AS result;", (institute_id,)) or {}
    bld_by_code = {str(r["code"]).upper(): str(r["id"]) for r in (ctx.get("buildings") or []) if r.get("code")}
    flr_map = {(str(r["building_id"]), str(r["floor_code"]).upper()): str(r["id"]) for r in (ctx.get("floors") or []) if r.get("floor_code")}
    fac_codes = {str(c).upper() for c in (ctx.get("facility_codes") or []) if c}

    valid_rows: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []

    if entity == "buildings":
        seen = set()
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            code = get_field(raw, "building_code", "code").upper()
            name = get_field(raw, "building_name", "name")
            btype = get_field(raw, "building_type", "type") or "Academic"
            row_errs: List[str] = []
            floors_cnt = _parse_int_field(raw, ("total_floors", "floors"), "Total Floors", 1, row_errs)
            area = _parse_float_field(raw, ("total_area", "area"), "Total Area", 0.0, row_errs)
            area_unit = get_field(raw, "area_unit") or "sq ft"
            year = _parse_int_field(raw, ("construction_year", "year"), "Construction Year", None, row_errs)
            if not code:
                row_errs.append("Building Code is required")
            if not name:
                row_errs.append("Building Name is required")
            if floors_cnt is not None and floors_cnt < 1:
                row_errs.append("Total Floors must be >= 1")
            if code and code in seen:
                row_errs.append(f"Duplicate Building Code '{code}' inside file")
            if code and code in bld_by_code:
                row_errs.append(f"Building Code '{code}' already exists in this institute")

            if row_errs:
                errors.append({"row": rnum, "identifier": code or name or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            seen.add(code)
            valid_rows.append({
                "row": rnum, "code": code, "name": name, "building_type": btype,
                "total_floors": floors_cnt or 1, "total_area": max(0.0, area or 0.0),
                "area_unit": area_unit, "construction_year": year,
                "manager_name": get_field(raw, "manager_name") or None,
                "manager_contact": get_field(raw, "manager_contact", "manager_phone") or None,
                "department": get_field(raw, "department") or None,
                "status": get_field(raw, "status") or "Active",
                "address": get_field(raw, "address") or None,
                "description": get_field(raw, "description") or None,
            })

        imported = 0
        if not is_preview:
            for item in valid_rows:
                try:
                    payload_json = {k: v for k, v in item.items() if k != "row" and v is not None}
                    res = await exec_proc("SELECT public.fn_campus_upsert_building(%s::UUID, %s::JSONB, %s::UUID) AS res;", (institute_id, json.dumps(payload_json), user_id)) or {}
                    if not res.get("success"):
                        errors.append({"row": item["row"], "identifier": item["code"], "error": res.get("message", "Failed")})
                    else:
                        imported += 1
                except Exception as e:
                    errors.append({"row": item["row"], "identifier": item["code"], "error": str(e)})
    elif entity == "floors":
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            bcode = get_field(raw, "building_code").upper()
            fcode = get_field(raw, "floor_code", "code").upper()
            fname = get_field(raw, "floor_name", "name")
            bld_id = bld_by_code.get(bcode)
            row_errs = []
            flevel = _parse_int_field(raw, ("floor_level", "level"), "Floor Level", 0, row_errs)
            area = _parse_float_field(raw, ("area",), "Area", 0.0, row_errs)
            if not bld_id:
                row_errs.append(f"Building '{bcode}' not found in this institute")
            if not fcode:
                row_errs.append("Floor Code is required")
            if not fname:
                row_errs.append("Floor Name is required")

            if row_errs:
                errors.append({"row": rnum, "identifier": f"{bcode}/{fcode}" or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            valid_rows.append({
                "row": rnum, "building_id": bld_id, "building_code": bcode,
                "floor_code": fcode, "name": fname, "floor_level": flevel if flevel is not None else 0,
                "floor_type": get_field(raw, "floor_type") or "Standard",
                "area": max(0.0, area or 0.0), "status": get_field(raw, "status") or "Active",
                "description": get_field(raw, "description") or None,
            })

        imported = 0
        if not is_preview:
            for item in valid_rows:
                try:
                    payload_json = {k: v for k, v in item.items() if k not in ("row", "building_code") and v is not None}
                    res = await exec_proc("SELECT public.fn_campus_upsert_floor(%s::UUID, %s::JSONB, %s::UUID) AS res;", (institute_id, json.dumps(payload_json), user_id)) or {}
                    if not res.get("success"):
                        errors.append({"row": item["row"], "identifier": item["floor_code"], "error": res.get("message", "Failed")})
                    else:
                        imported += 1
                except Exception as e:
                    errors.append({"row": item["row"], "identifier": item["floor_code"], "error": str(e)})
    elif entity == "facilities":
        seen = set()
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            code = get_field(raw, "facility_code", "code").upper()
            name = get_field(raw, "facility_name", "name")
            bcode = get_field(raw, "building_code").upper()
            fcode = get_field(raw, "floor_code").upper()
            row_errs = []
            cap = _parse_int_field(raw, ("capacity",), "Capacity", 50, row_errs)
            area = _parse_float_field(raw, ("area",), "Area", 0.0, row_errs)
            if not code:
                row_errs.append("Facility Code is required")
            if not name:
                row_errs.append("Facility Name is required")
            if code and code in seen:
                row_errs.append(f"Duplicate Facility Code '{code}' inside file")
            if code and code in fac_codes:
                row_errs.append(f"Facility Code '{code}' already exists in this institute")

            if row_errs:
                errors.append({"row": rnum, "identifier": code or name or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            seen.add(code)
            bld_id = bld_by_code.get(bcode) if bcode else None
            flr_id = flr_map.get((bld_id, fcode)) if (bld_id and fcode) else None
            valid_rows.append({
                "row": rnum, "code": code, "name": name,
                "category": get_field(raw, "category") or "Specialized Laboratory",
                "building_id": bld_id, "floor_id": flr_id,
                "capacity": max(0, cap or 0), "area": max(0.0, area or 0.0),
                "manager_name": get_field(raw, "manager_name") or None,
                "manager_phone": get_field(raw, "manager_phone", "phone") or None,
                "status": get_field(raw, "status") or "Operational",
                "description": get_field(raw, "description") or None,
            })

        imported = 0
        if not is_preview:
            for item in valid_rows:
                try:
                    await exec_proc("SELECT public.fn_bulk_insert_campus_facility(%s::UUID, %s::UUID, %s::JSONB) AS res;", (institute_id, user_id, json.dumps(item)))
                    imported += 1
                except Exception as e:
                    errors.append({"row": item["row"], "identifier": item["code"], "error": str(e)})
    else:
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            bcode = get_field(raw, "building_code").upper()
            fcode = get_field(raw, "floor_code").upper()
            room_num = get_field(raw, "room_number", "room_no")
            room_name = get_field(raw, "room_name", "name")
            rtype = get_field(raw, "room_type", "type") or "Classroom"
            row_errs = []
            cap = _parse_int_field(raw, ("capacity", "max_capacity"), "Capacity", 40, row_errs)
            bld_id = bld_by_code.get(bcode)
            flr_id = flr_map.get((bld_id, fcode)) if bld_id else None
            if not bcode or not fcode or not room_num:
                row_errs.append("building_code, floor_code, and room_number are required")
            elif not bld_id:
                row_errs.append(f"Building '{bcode}' not found in this institute")
            elif not flr_id:
                row_errs.append(f"Floor '{fcode}' not found in building '{bcode}'")

            if row_errs:
                errors.append({"row": rnum, "identifier": f"{bcode}/{fcode}/{room_num}" or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            valid_rows.append({
                "row": rnum, "building_code": bcode, "floor_code": fcode,
                "room_number": room_num, "room_name": room_name or f"{rtype} {room_num}",
                "room_type": rtype, "capacity": max(0, cap or 40),
                "status": get_field(raw, "status", "operational_status") or "Available",
            })

        imported = 0
        if not is_preview and valid_rows:
            sp_res = await exec_proc("SELECT public.fn_campus_bulk_import_rooms(%s::UUID, %s::JSONB, %s::UUID) AS res;", (institute_id, json.dumps(valid_rows), user_id)) or {}
            imported = int(sp_res.get("imported_count") or 0)
            for sp_err in sp_res.get("errors") or []:
                errors.append({"row": sp_err.get("row", 0), "identifier": "Room", "error": sp_err.get("error", "Import error")})

    return _bulk_response(
        mode=mode, entity=entity, institute_id=institute_id, institute_name=institute_info["name"],
        total_rows=len(rows), valid_rows=valid_rows, imported=imported, errors=errors,
    )


@campus_bulk_router.post("/bulk-import")
async def bulk_import_campus_json(payload: BulkJsonRowsRequest, user: dict = Depends(require_bulk_admin)):
    institute_id = resolve_institute_id(user, explicit_institute_id=payload.institute_id)
    entity = payload.entity if payload.entity in ("buildings", "floors", "rooms", "facilities") else "rooms"
    return await _process_campus_bulk(payload.rows, entity, payload.mode, institute_id, user)


@campus_bulk_router.post("/bulk-import/upload")
async def bulk_import_campus_file(
    file: UploadFile = File(...), entity: str = Form("rooms"),
    mode: str = Form("PREVIEW"), institute_id: Optional[str] = Form(None),
    user: dict = Depends(require_bulk_admin),
):
    try:
        _, rows = parse_tabular_bytes(await file.read(), file.filename or "campus.csv")
        target_institute_id = resolve_institute_id(user, explicit_institute_id=institute_id)
        ent = entity if entity in ("buildings", "floors", "rooms", "facilities") else "rooms"
        return await _process_campus_bulk(rows, ent, mode, target_institute_id, user)
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))


# ============================================================================
# 7. ACADEMICS — CLASSES, SECTIONS & SUBJECTS (TEMPLATE, EXPORT, UPLOAD)
# ============================================================================

ACADEMIC_CLASS_HEADERS = ["Class Name", "Code", "Stage", "Academic Year", "Display Order", "Status"]
ACADEMIC_SECTION_HEADERS = ["Class", "Section Name", "Section Code", "Capacity", "Room Number", "Academic Year", "Status"]
ACADEMIC_SUBJECT_HEADERS = ["Subject Name", "Code", "Type", "Periods Per Week", "Is Optional", "Status"]


@academics_bulk_router.get("/bulk/template")
async def download_academics_template(
    entity: str = Query("classes", pattern="^(classes|sections|subjects)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    user: dict = Depends(require_bulk_admin),
):
    if entity == "sections":
        headers, rows, sheet = ACADEMIC_SECTION_HEADERS, [["Class 10", "Section A", "10A", 40, "Room 101", "2026-27", "ACTIVE"], ["Class 10", "Section B", "10B", 40, "Room 102", "2026-27", "ACTIVE"]], "Sections_Template"
    elif entity == "subjects":
        headers, rows, sheet = ACADEMIC_SUBJECT_HEADERS, [["Mathematics", "MATH10", "Core", 6, "false", "ACTIVE"], ["Computer Science", "CS10", "Elective", 4, "true", "ACTIVE"]], "Subjects_Template"
    else:
        headers, rows, sheet = ACADEMIC_CLASS_HEADERS, [["Class 9", "C9", "Secondary", "2026-27", 9, "ACTIVE"], ["Class 10", "C10", "Secondary", "2026-27", 10, "ACTIVE"]], "Classes_Template"

    fname = f"academics_{entity}_template.{format}"
    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


@academics_bulk_router.get("/bulk/export")
async def export_academics_full(
    entity: str = Query("classes", pattern="^(classes|sections|subjects)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    academic_year: str = Query("2026-27"),
    user: dict = Depends(require_bulk_admin),
):
    institute_id = resolve_institute_id(user)
    db_rows = await exec_proc("SELECT public.fn_bulk_export_academics(%s::UUID, %s, %s) AS result;", (institute_id, entity, academic_year)) or []
    if entity == "sections":
        headers = ACADEMIC_SECTION_HEADERS
        rows = [[r.get("class_name", ""), r.get("section_name", ""), r.get("section_code", ""), r.get("capacity", 40), r.get("room_number", ""), r.get("academic_year", academic_year), r.get("status", "ACTIVE")] for r in db_rows]
        sheet = "Academic_Sections"
    elif entity == "subjects":
        headers = ACADEMIC_SUBJECT_HEADERS
        rows = [[r.get("subject_name", ""), r.get("code", ""), r.get("type", "Core"), r.get("periods_per_week", 5), r.get("is_optional", False), r.get("status", "ACTIVE")] for r in db_rows]
        sheet = "Academic_Subjects"
    else:
        headers = ACADEMIC_CLASS_HEADERS
        rows = [[r.get("class_name", ""), r.get("code", ""), r.get("stage", "Secondary"), r.get("academic_year", academic_year), r.get("display_order", 1), r.get("status", "ACTIVE")] for r in db_rows]
        sheet = "Academic_Classes"

    fname = f"academics_{entity}_export.{format}"
    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


async def _process_academics_bulk(
    rows: List[Dict[str, Any]], entity: str, mode: str, institute_id: str, user: dict
) -> Dict[str, Any]:
    institute_info = await _get_institute_info(institute_id)
    if not rows:
        raise HTTPException(status_code=400, detail="No rows provided for import.")

    is_preview = str(mode or "COMMIT").upper() == "PREVIEW"
    user_id = user.get("id")
    valid_rows: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []

    if entity == "sections":
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            cname = get_field(raw, "class", "class_name")
            sname = get_field(raw, "section_name", "name")
            scode = get_field(raw, "section_code", "code").upper()
            row_errs: List[str] = []
            cap = _parse_int_field(raw, ("capacity",), "Capacity", 40, row_errs)
            if not cname:
                row_errs.append("Class Name is required")
            if not sname:
                row_errs.append("Section Name is required")
            if row_errs:
                errors.append({"row": rnum, "identifier": f"{cname}/{sname}" or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            valid_rows.append({
                "row": rnum, "class_name": cname, "section_name": sname,
                "section_code": scode, "capacity": cap or 40,
                "room_number": get_field(raw, "room_number", "room") or None,
                "academic_year": get_field(raw, "academic_year") or "2026-27",
                "status": (get_field(raw, "status") or "ACTIVE").upper(),
            })
        proc_name = "public.fn_bulk_upsert_academic_section"
    elif entity == "subjects":
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            sub_name = get_field(raw, "subject_name", "name")
            code = get_field(raw, "code").upper()
            row_errs = []
            periods = _parse_int_field(raw, ("periods_per_week", "periods"), "Periods Per Week", 5, row_errs)
            if not sub_name:
                row_errs.append("Subject Name is required")
            if not code:
                row_errs.append("Subject Code is required")
            if row_errs:
                errors.append({"row": rnum, "identifier": code or sub_name or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            valid_rows.append({
                "row": rnum, "subject_name": sub_name, "code": code,
                "type": get_field(raw, "type") or "Core",
                "periods_per_week": periods or 5,
                "is_optional": safe_bool(get_field(raw, "is_optional", "optional"), False),
                "status": (get_field(raw, "status") or "ACTIVE").upper(),
            })
        proc_name = "public.fn_bulk_upsert_academic_subject"
    else:
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            cname = get_field(raw, "class_name", "name")
            code = get_field(raw, "code").upper()
            row_errs = []
            order = _parse_int_field(raw, ("display_order", "order"), "Display Order", idx, row_errs)
            if not cname:
                row_errs.append("Class Name is required")
            if row_errs:
                errors.append({"row": rnum, "identifier": code or cname or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            valid_rows.append({
                "row": rnum, "class_name": cname, "code": code,
                "stage": get_field(raw, "stage") or "Secondary",
                "academic_year": get_field(raw, "academic_year") or "2026-27",
                "display_order": order or idx,
                "status": (get_field(raw, "status") or "ACTIVE").upper(),
            })
        proc_name = "public.fn_bulk_upsert_academic_class"

    imported = 0
    if not is_preview:
        for item in valid_rows:
            try:
                res = await exec_proc(f"SELECT {proc_name}(%s::UUID, %s::UUID, %s::JSONB) AS res;", (institute_id, user_id, json.dumps(item))) or {}
                if not res.get("success"):
                    errors.append({"row": item["row"], "identifier": item.get("code") or item.get("class_name") or item.get("subject_name"), "error": res.get("error", "Save failed")})
                else:
                    imported += 1
            except Exception as e:
                errors.append({"row": item["row"], "identifier": f"Row {item['row']}", "error": str(e)})

    return _bulk_response(
        mode=mode, entity=entity, institute_id=institute_id, institute_name=institute_info["name"],
        total_rows=len(rows), valid_rows=valid_rows, imported=imported, errors=errors,
    )


@academics_bulk_router.post("/bulk-import")
async def bulk_import_academics_json(payload: BulkJsonRowsRequest, user: dict = Depends(require_bulk_admin)):
    institute_id = resolve_institute_id(user, explicit_institute_id=payload.institute_id)
    entity = payload.entity if payload.entity in ("classes", "sections", "subjects") else "classes"
    return await _process_academics_bulk(payload.rows, entity, payload.mode, institute_id, user)


@academics_bulk_router.post("/bulk-import/upload")
async def bulk_import_academics_file(
    file: UploadFile = File(...), entity: str = Form("classes"),
    mode: str = Form("PREVIEW"), institute_id: Optional[str] = Form(None),
    user: dict = Depends(require_bulk_admin),
):
    try:
        _, rows = parse_tabular_bytes(await file.read(), file.filename or "academics.csv")
        target_institute_id = resolve_institute_id(user, explicit_institute_id=institute_id)
        ent = entity if entity in ("classes", "sections", "subjects") else "classes"
        return await _process_academics_bulk(rows, ent, mode, target_institute_id, user)
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))


# ============================================================================
# 8. TRANSPORT & FLEET — VEHICLES, ROUTES & STOPS (TEMPLATE, EXPORT, UPLOAD)
# ============================================================================

TRANSPORT_VEHICLE_HEADERS = ["Vehicle No", "Bus Number", "Registration No", "Make Model", "Year", "Fuel Type", "Seating Capacity", "Chassis No", "Engine No", "Status"]
TRANSPORT_ROUTE_HEADERS = ["Route Code", "Route Name", "Area Zone", "Distance KM", "Start Time", "End Time", "Vehicle No", "Status"]
TRANSPORT_STOP_HEADERS = ["Route Code", "Stop Code", "Stop Name", "Stop Order", "Stop Type", "Landmark", "Latitude", "Longitude", "Estimated Arrival", "Radius Meters", "Status"]


@transport_bulk_router.get("/bulk/template")
async def download_transport_template(
    entity: str = Query("vehicles", pattern="^(vehicles|routes|stops)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    user: dict = Depends(require_bulk_admin),
):
    if entity == "routes":
        headers, rows, sheet = TRANSPORT_ROUTE_HEADERS, [["RT-NORTH-01", "North Campus Express", "North Zone", 18.5, "07:15", "08:25", "KA01-EDU-1001", "Active"], ["RT-SOUTH-02", "South City Corridor", "South Zone", 22.0, "07:10", "08:30", "KA01-EDU-1002", "Active"]], "Bus_Routes_Template"
    elif entity == "stops":
        headers, rows, sheet = TRANSPORT_STOP_HEADERS, [["RT-NORTH-01", "STP-01", "City Center Gate", 1, "Pickup", "Near Metro Exit 2", 12.9716, 77.5946, "07:25", 200, "Active"], ["RT-NORTH-01", "STP-02", "Tech Park Junction", 2, "Pickup", "Opposite Tower B", 12.9810, 77.6050, "07:45", 200, "Active"]], "Route_Stops_Template"
    else:
        headers, rows, sheet = TRANSPORT_VEHICLE_HEADERS, [["KA01-EDU-1001", "BUS-01", "KA01AB1001", "Tata Starbus Ultra", 2024, "Diesel", 48, "CHS1001", "ENG1001", "Active"], ["KA01-EDU-1002", "BUS-02", "KA01AB1002", "Ashok Leyland Lynx", 2023, "CNG", 40, "CHS1002", "ENG1002", "Active"]], "Vehicles_Template"

    fname = f"transport_{entity}_template.{format}"
    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


@transport_bulk_router.get("/bulk/export")
async def export_transport_full(
    entity: str = Query("vehicles", pattern="^(vehicles|routes|stops)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    user: dict = Depends(require_bulk_admin),
):
    institute_id = resolve_institute_id(user)
    db_rows = await exec_proc("SELECT public.fn_bulk_export_transport(%s::UUID, %s) AS result;", (institute_id, entity)) or []
    if entity == "routes":
        headers = TRANSPORT_ROUTE_HEADERS
        rows = [[r.get("route_code", ""), r.get("route_name", ""), r.get("area_zone", ""), float(r.get("distance_km") or 0), r.get("start_time", ""), r.get("end_time", ""), r.get("vehicle_no", ""), r.get("status", "Active")] for r in db_rows]
        sheet = "Transport_Routes"
    elif entity == "stops":
        headers = TRANSPORT_STOP_HEADERS
        rows = [[r.get("route_code", ""), r.get("stop_code", ""), r.get("stop_name", ""), r.get("stop_order", 1), r.get("stop_type", "Pickup"), r.get("landmark", ""), float(r.get("latitude") or 0), float(r.get("longitude") or 0), r.get("estimated_arrival", ""), r.get("radius_meters", 200), r.get("status", "Active")] for r in db_rows]
        sheet = "Route_Stops"
    else:
        headers = TRANSPORT_VEHICLE_HEADERS
        rows = [[r.get("vehicle_no", ""), r.get("bus_number", ""), r.get("registration_no", ""), r.get("make_model", ""), r.get("year", ""), r.get("fuel_type", "Diesel"), r.get("seating_capacity", 40), r.get("chassis_no", ""), r.get("engine_no", ""), r.get("status", "Active")] for r in db_rows]
        sheet = "Transport_Vehicles"

    fname = f"transport_{entity}_export.{format}"
    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


async def _process_transport_bulk(
    rows: List[Dict[str, Any]], entity: str, mode: str, institute_id: str, user: dict
) -> Dict[str, Any]:
    institute_info = await _get_institute_info(institute_id)
    if not rows:
        raise HTTPException(status_code=400, detail="No rows provided for import.")

    is_preview = str(mode or "COMMIT").upper() == "PREVIEW"
    user_id = user.get("id")
    valid_rows: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []

    if entity == "routes":
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            code = get_field(raw, "route_code", "code").upper()
            name = get_field(raw, "route_name", "name")
            row_errs: List[str] = []
            dist = _parse_float_field(raw, ("distance_km", "distance"), "Distance KM", 0.0, row_errs)
            if not code:
                row_errs.append("Route Code is required")
            if not name:
                row_errs.append("Route Name is required")
            if row_errs:
                errors.append({"row": rnum, "identifier": code or name or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            valid_rows.append({
                "row": rnum, "route_code": code, "route_name": name,
                "area_zone": get_field(raw, "area_zone", "zone") or None,
                "distance_km": max(0.0, dist or 0.0),
                "start_time": get_field(raw, "start_time") or None,
                "end_time": get_field(raw, "end_time") or None,
                "vehicle_no": get_field(raw, "vehicle_no") or None,
                "status": get_field(raw, "status") or "Active",
            })
        proc_name = "public.fn_bulk_upsert_transport_route"
    elif entity == "stops":
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            rcode = get_field(raw, "route_code").upper()
            sname = get_field(raw, "stop_name", "name")
            row_errs = []
            lat = _parse_float_field(raw, ("latitude", "lat"), "Latitude", None, row_errs)
            lng = _parse_float_field(raw, ("longitude", "lng", "lon"), "Longitude", None, row_errs)
            order = _parse_int_field(raw, ("stop_order", "order"), "Stop Order", idx, row_errs)
            radius = _parse_int_field(raw, ("radius_meters", "radius"), "Radius Meters", 200, row_errs)
            if not rcode:
                row_errs.append("Route Code is required")
            if not sname:
                row_errs.append("Stop Name is required")
            if lat is None or not (-90 <= lat <= 90):
                row_errs.append("Valid Latitude (-90..90) is required")
            if lng is None or not (-180 <= lng <= 180):
                row_errs.append("Valid Longitude (-180..180) is required")
            if row_errs:
                errors.append({"row": rnum, "identifier": f"{rcode}/{sname}" or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            valid_rows.append({
                "row": rnum, "route_code": rcode,
                "stop_code": get_field(raw, "stop_code") or None,
                "stop_name": sname, "stop_order": max(1, order or idx),
                "stop_type": get_field(raw, "stop_type") or "Pickup",
                "landmark": get_field(raw, "landmark") or None,
                "latitude": lat, "longitude": lng,
                "estimated_arrival": get_field(raw, "estimated_arrival") or None,
                "radius_meters": max(10, radius or 200),
                "status": get_field(raw, "status") or "Active",
            })
        proc_name = "public.fn_bulk_upsert_transport_stop"
    else:
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            vno = get_field(raw, "vehicle_no", "vehicle_number").upper()
            row_errs = []
            year = _parse_int_field(raw, ("year",), "Year", None, row_errs)
            cap = _parse_int_field(raw, ("seating_capacity", "capacity"), "Seating Capacity", 40, row_errs)
            if not vno:
                row_errs.append("Vehicle No is required")
            if cap is not None and cap < 1:
                row_errs.append("Seating Capacity must be >= 1")
            if row_errs:
                errors.append({"row": rnum, "identifier": vno or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            valid_rows.append({
                "row": rnum, "vehicle_no": vno,
                "bus_number": get_field(raw, "bus_number") or None,
                "registration_no": get_field(raw, "registration_no") or None,
                "make_model": get_field(raw, "make_model", "model") or None,
                "year": year, "fuel_type": get_field(raw, "fuel_type") or "Diesel",
                "seating_capacity": cap or 40,
                "chassis_no": get_field(raw, "chassis_no") or None,
                "engine_no": get_field(raw, "engine_no") or None,
                "status": get_field(raw, "status") or "Active",
            })
        proc_name = "public.fn_bulk_upsert_transport_vehicle"

    imported = 0
    if not is_preview:
        for item in valid_rows:
            try:
                res = await exec_proc(f"SELECT {proc_name}(%s::UUID, %s::UUID, %s::JSONB) AS res;", (institute_id, user_id, json.dumps(item))) or {}
                if not res.get("success"):
                    errors.append({"row": item["row"], "identifier": item.get("vehicle_no") or item.get("route_code") or item.get("stop_name"), "error": res.get("error", "Save failed")})
                else:
                    imported += 1
            except Exception as e:
                errors.append({"row": item["row"], "identifier": f"Row {item['row']}", "error": str(e)})

    return _bulk_response(
        mode=mode, entity=entity, institute_id=institute_id, institute_name=institute_info["name"],
        total_rows=len(rows), valid_rows=valid_rows, imported=imported, errors=errors,
    )


@transport_bulk_router.post("/bulk-import")
async def bulk_import_transport_json(payload: BulkJsonRowsRequest, user: dict = Depends(require_bulk_admin)):
    institute_id = resolve_institute_id(user, explicit_institute_id=payload.institute_id)
    entity = payload.entity if payload.entity in ("vehicles", "routes", "stops") else "vehicles"
    return await _process_transport_bulk(payload.rows, entity, payload.mode, institute_id, user)


@transport_bulk_router.post("/bulk-import/upload")
async def bulk_import_transport_file(
    file: UploadFile = File(...), entity: str = Form("vehicles"),
    mode: str = Form("PREVIEW"), institute_id: Optional[str] = Form(None),
    user: dict = Depends(require_bulk_admin),
):
    try:
        _, rows = parse_tabular_bytes(await file.read(), file.filename or "transport.csv")
        target_institute_id = resolve_institute_id(user, explicit_institute_id=institute_id)
        ent = entity if entity in ("vehicles", "routes", "stops") else "vehicles"
        return await _process_transport_bulk(rows, ent, mode, target_institute_id, user)
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))


# ============================================================================
# 9. HOSTEL MANAGEMENT — BUILDINGS & ROOMS (TEMPLATE, EXPORT, UPLOAD)
# ============================================================================

HOSTEL_BUILDING_HEADERS = ["Hostel Code", "Hostel Name", "Gender Policy", "Building Type", "Total Floors", "Address", "Description", "Status"]
HOSTEL_ROOM_HEADERS = ["Hostel Code", "Floor Code", "Floor Number", "Room Number", "Room Name", "Room Type", "Capacity", "Monthly Fee", "Gender Restriction", "Status"]


@hostel_bulk_router.get("/bulk/template")
async def download_hostel_template(
    entity: str = Query("rooms", pattern="^(buildings|rooms)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    user: dict = Depends(require_bulk_admin),
):
    if entity == "buildings":
        headers, rows, sheet = HOSTEL_BUILDING_HEADERS, [["HB1", "Aryabhatta Boys Hostel", "BOYS", "Hostel", 4, "North Campus", "Senior Boys Residence", "OPERATIONAL"], ["HG1", "Sarojini Girls Hostel", "GIRLS", "Hostel", 4, "South Campus", "Girls Residence", "OPERATIONAL"]], "Hostel_Buildings_Template"
    else:
        headers, rows, sheet = HOSTEL_ROOM_HEADERS, [["HB1", "G", 0, "G-101", "Room G-101", "Double Sharing", 2, 6500, "BOYS", "AVAILABLE"], ["HB1", "F1", 1, "F1-201", "Room F1-201", "Triple Sharing", 3, 5500, "BOYS", "AVAILABLE"]], "Hostel_Rooms_Template"

    fname = f"hostel_{entity}_template.{format}"
    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


@hostel_bulk_router.get("/bulk/export")
async def export_hostel_full(
    entity: str = Query("rooms", pattern="^(buildings|rooms)$"),
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    user: dict = Depends(require_bulk_admin),
):
    institute_id = resolve_institute_id(user)
    db_rows = await exec_proc("SELECT public.fn_bulk_export_hostel(%s::UUID, %s) AS result;", (institute_id, entity)) or []
    if entity == "buildings":
        headers = HOSTEL_BUILDING_HEADERS
        rows = [[r.get("hostel_code", ""), r.get("hostel_name", ""), r.get("gender_policy", "BOYS"), r.get("building_type", "Hostel"), r.get("total_floors", 1), r.get("address", ""), r.get("description", ""), r.get("status", "OPERATIONAL")] for r in db_rows]
        sheet = "Hostel_Buildings"
    else:
        headers = HOSTEL_ROOM_HEADERS
        rows = [[r.get("hostel_code", ""), r.get("floor_code", ""), r.get("floor_number", 0), r.get("room_number", ""), r.get("room_name", ""), r.get("room_type", "Standard"), r.get("capacity", 2), float(r.get("monthly_fee") or 6000), r.get("gender_restriction", "BOYS"), r.get("status", "AVAILABLE")] for r in db_rows]
        sheet = "Hostel_Rooms"

    fname = f"hostel_{entity}_export.{format}"
    if format == "csv":
        return _stream_file(build_csv_bytes(headers, rows), fname, "csv")
    return _stream_file(build_xlsx_bytes([{"name": sheet, "headers": headers, "rows": rows}]), fname, "xlsx")


async def _process_hostel_bulk(
    rows: List[Dict[str, Any]], entity: str, mode: str, institute_id: str, user: dict
) -> Dict[str, Any]:
    institute_info = await _get_institute_info(institute_id)
    if not rows:
        raise HTTPException(status_code=400, detail="No rows provided for import.")

    is_preview = str(mode or "COMMIT").upper() == "PREVIEW"
    user_id = user.get("id")
    valid_rows: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []

    if entity == "buildings":
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            hcode = get_field(raw, "hostel_code", "code").upper()
            hname = get_field(raw, "hostel_name", "name")
            row_errs: List[str] = []
            floors = _parse_int_field(raw, ("total_floors", "floors"), "Total Floors", 1, row_errs)
            if not hcode:
                row_errs.append("Hostel Code is required")
            if not hname:
                row_errs.append("Hostel Name is required")
            if row_errs:
                errors.append({"row": rnum, "identifier": hcode or hname or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            valid_rows.append({
                "row": rnum, "hostel_code": hcode, "hostel_name": hname,
                "gender_policy": (get_field(raw, "gender_policy") or "BOYS").upper(),
                "building_type": get_field(raw, "building_type") or "Hostel",
                "total_floors": max(1, floors or 1),
                "address": get_field(raw, "address") or None,
                "description": get_field(raw, "description") or None,
                "status": (get_field(raw, "status") or "OPERATIONAL").upper(),
            })
        proc_name = "public.fn_bulk_upsert_hostel_building"
    else:
        for idx, raw in enumerate(rows, start=1):
            rnum = safe_int(raw.get("_row_number"), idx) or idx
            hcode = get_field(raw, "hostel_code", "building_code").upper()
            rnum_str = get_field(raw, "room_number", "room_no")
            row_errs = []
            fnum = _parse_int_field(raw, ("floor_number",), "Floor Number", 0, row_errs)
            cap = _parse_int_field(raw, ("capacity", "target_capacity"), "Capacity", 2, row_errs)
            fee = _parse_float_field(raw, ("monthly_fee", "fee"), "Monthly Fee", 6000.0, row_errs)
            if not hcode:
                row_errs.append("Hostel Code is required")
            if not rnum_str:
                row_errs.append("Room Number is required")
            if row_errs:
                errors.append({"row": rnum, "identifier": f"{hcode}/{rnum_str}" or f"Row {rnum}", "error": "; ".join(row_errs)})
                continue
            valid_rows.append({
                "row": rnum, "hostel_code": hcode,
                "floor_code": (get_field(raw, "floor_code") or "G").upper(),
                "floor_number": fnum if fnum is not None else 0,
                "room_number": rnum_str,
                "room_name": get_field(raw, "room_name") or f"Room {rnum_str}",
                "room_type": get_field(raw, "room_type") or "Standard",
                "capacity": max(1, cap or 2),
                "monthly_fee": max(0.0, fee or 0.0),
                "gender_restriction": (get_field(raw, "gender_restriction") or "BOYS").upper(),
                "status": (get_field(raw, "status") or "AVAILABLE").upper(),
            })
        proc_name = "public.fn_bulk_upsert_hostel_room"

    imported = 0
    if not is_preview:
        for item in valid_rows:
            try:
                res = await exec_proc(f"SELECT {proc_name}(%s::UUID, %s::UUID, %s::JSONB) AS res;", (institute_id, user_id, json.dumps(item))) or {}
                if not res.get("success"):
                    errors.append({"row": item["row"], "identifier": item.get("hostel_code") or item.get("room_number"), "error": res.get("error", "Save failed")})
                else:
                    imported += 1
            except Exception as e:
                errors.append({"row": item["row"], "identifier": f"Row {item['row']}", "error": str(e)})

    return _bulk_response(
        mode=mode, entity=entity, institute_id=institute_id, institute_name=institute_info["name"],
        total_rows=len(rows), valid_rows=valid_rows, imported=imported, errors=errors,
    )


@hostel_bulk_router.post("/bulk-import")
async def bulk_import_hostel_json(payload: BulkJsonRowsRequest, user: dict = Depends(require_bulk_admin)):
    institute_id = resolve_institute_id(user, explicit_institute_id=payload.institute_id)
    entity = payload.entity if payload.entity in ("buildings", "rooms") else "rooms"
    return await _process_hostel_bulk(payload.rows, entity, payload.mode, institute_id, user)


@hostel_bulk_router.post("/bulk-import/upload")
async def bulk_import_hostel_file(
    file: UploadFile = File(...), entity: str = Form("rooms"),
    mode: str = Form("PREVIEW"), institute_id: Optional[str] = Form(None),
    user: dict = Depends(require_bulk_admin),
):
    try:
        _, rows = parse_tabular_bytes(await file.read(), file.filename or "hostel.csv")
        target_institute_id = resolve_institute_id(user, explicit_institute_id=institute_id)
        ent = entity if entity in ("buildings", "rooms") else "rooms"
        return await _process_hostel_bulk(rows, ent, mode, target_institute_id, user)
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))


# ============================================================================
# 10. ONE-STOP INSTITUTE ONBOARDING SUITE
# ============================================================================

class OnboardCompleteRequest(BaseModel):
    name: str
    institute_type: str = "Institute"
    board: Optional[str] = "CBSE"
    address: Optional[str] = None
    phone: Optional[str] = None
    subscription_tier: str = "premium"
    subscription_status: str = "active"
    pricing_model: str = "per_student"
    pricing_rate: float = 10.0
    max_students: int = 2000
    admin_full_name: str
    admin_email: str
    admin_password: str
    admin_phone: Optional[str] = None
    enable_mail_server: bool = False
    mail_plan_code: Optional[str] = "mail_starter"


@onboarding_suite_router.post("/onboard-complete", summary="One-Click Complete Institute & Primary Admin Onboarding")
async def onboard_complete_institute(
    payload: OnboardCompleteRequest,
    user: dict = Depends(require_any_role("super_admin")),
):
    """Create a brand new Institute/Institute/College, its primary Admin login, default store, and optional mail config via stored procs."""
    name = (payload.name or "").strip()
    admin_email = (payload.admin_email or "").strip().lower()
    if not name:
        raise HTTPException(status_code=400, detail="Institute name is required")
    if not admin_email or not re.match(r"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$", admin_email):
        raise HTTPException(status_code=400, detail="Valid primary admin email is required")
    if not payload.admin_password or len(payload.admin_password) < 8:
        raise HTTPException(status_code=400, detail="Admin password must be at least 8 characters long")

    avail = await exec_proc("SELECT public.fn_onboard_check_institute_and_admin_available(%s, %s) AS res;", (name, admin_email)) or {}
    if not avail.get("ok"):
        raise HTTPException(status_code=400, detail=avail.get("error", "Institute or Admin already exists."))

    institute_id = str(uuid.uuid4())
    sb = get_supabase()
    created_auth_id = None
    try:
        await exec_proc(
            """
            SELECT public.fn_onboard_create_institute_record(
                %s::UUID, %s, %s, %s, %s, %s, %s, %s, %s::NUMERIC, %s::INTEGER, %s, %s
            ) AS res;
            """,
            (
                institute_id, name, payload.address, payload.phone, payload.board or payload.institute_type,
                payload.subscription_status or "active", payload.subscription_tier or "premium",
                payload.pricing_model, payload.pricing_rate, payload.max_students,
                payload.admin_full_name.strip(), admin_email,
            ),
        )
        auth_resp = await sb.auth().admin_create_user({
            "email": admin_email,
            "password": payload.admin_password,
            "email_confirm": True,
            "app_metadata": {"role": "admin", "institute_id": institute_id},
        })
        created_auth_id = auth_resp.user.id
        gen_uid = f"ADM-{uuid.uuid4().hex[:6].upper()}"
        await exec_proc(
            """
            SELECT public.fn_onboard_finalize_admin_and_mail(
                %s::UUID, %s::UUID, %s, %s, %s, %s, %s::BOOLEAN, %s
            ) AS res;
            """,
            (
                institute_id, created_auth_id, gen_uid, payload.admin_full_name.strip(),
                admin_email, payload.admin_phone, payload.enable_mail_server,
                payload.mail_plan_code or "mail_starter",
            ),
        )
        return {
            "success": True,
            "message": f"Institute '{name}' and primary admin created successfully.",
            "data": {
                "institute_id": institute_id,
                "institute_name": name,
                "admin_user_id": created_auth_id,
                "admin_email": admin_email,
            },
        }
    except Exception as e:
        if created_auth_id:
            try:
                import httpx
                admin_url = f"{settings.SUPABASE_URL}/auth/v1/admin/users/{created_auth_id}"
                headers = {"apikey": settings.SUPABASE_SERVICE_ROLE_KEY, "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}"}
                async with httpx.AsyncClient() as client:
                    await client.delete(admin_url, headers=headers, timeout=5.0)
            except Exception:
                pass
        try:
            await exec_proc("SELECT public.fn_onboard_rollback_institute(%s::UUID);", (institute_id,))
        except Exception:
            pass
        raise HTTPException(status_code=500, detail=f"Institute onboarding failed: {str(e)}")


@onboarding_suite_router.get("/onboarding-template", summary="Download Master Multi-Sheet Institute Onboarding Workbook (.xlsx)")
async def download_master_onboarding_workbook(user: dict = Depends(require_bulk_admin)):
    """Download a single Excel workbook containing ready-to-edit templates for all institute modules."""
    from app.api.auth import USER_TEMPLATE_HEADERS

    guide_rows = [
        ["1. Users", "Add Students, Teachers, Admins, Finance, HR, Librarian, etc. (Password >= 8 chars)"],
        ["2. Campus_Buildings", "Define campus buildings first (e.g. B1, B2)."],
        ["3. Campus_Floors", "Define floors linked by Building Code (e.g. B1 -> G, F1)."],
        ["4. Campus_Rooms", "Define rooms linked by Building Code + Floor Code."],
        ["5. Campus_Facilities", "Define labs, auditoriums, sports facilities."],
        ["6. Academic_Classes", "Define Classes/Grades for the academic year."],
        ["7. Academic_Sections", "Define Sections linked by Class Name."],
        ["8. Academic_Subjects", "Define Subject catalog."],
        ["9. Fee_Structures", "Define tuition/lab/transport fee structures per class & cycle."],
        ["10. Salary_Structures", "Define base pay & allowances matched by Staff Email or Employee ID."],
        ["11. Library_Books", "Define library catalog titles & copy counts."],
        ["12. Inventory_Items", "Define initial stock items & SKUs."],
        ["13. Transport_Vehicles", "Define institute/college buses & vehicles."],
        ["14. Bus_Routes", "Define transport routes linked optionally by Vehicle No."],
        ["15. Hostel_Buildings", "Define hostel blocks (e.g. HB1, HG1)."],
        ["16. Hostel_Rooms", "Define hostel rooms & beds linked by Hostel Code."],
        ["17. Attendance", "Optional initial student attendance rows (Student Email, Date, Status)."],
        ["Institute Tagging", "All sheets are automatically tagged to the selected/logged-in Institute."],
    ]
    sheets = [
        {"name": "Instructions", "headers": ["Sheet / Step", "How to Fill & Upload"], "rows": guide_rows},
        {"name": "Users", "headers": USER_TEMPLATE_HEADERS, "rows": [
            ["Aarav Mehta", "aarav.new@institute.edu", "9876543210", "Welcome@123", "student", "10A", "Science", "Student", "101", "", "ADM-001", "Male", "2010-05-14", "Campus Hostel", "Active"],
            ["Priya Nair", "priya.new@institute.edu", "9876501234", "Welcome@123", "teacher", "", "Teaching", "Lecturer", "", "EMP-001", "", "Female", "1989-11-22", "Faculty Quarters", "Active"],
        ]},
        {"name": "Campus_Buildings", "headers": CAMPUS_BUILDING_HEADERS, "rows": [["B1", "Main Academic Block", "Academic", 3, 25000, "sq ft", 2022, "Admin", "9876543210", "Academics", "Active", "Main Campus", "Primary academic block"]]},
        {"name": "Campus_Floors", "headers": CAMPUS_FLOOR_HEADERS, "rows": [["B1", "G", "Ground Floor", 0, "Ground", 8500, "Active", "Reception & Offices"]]},
        {"name": "Campus_Rooms", "headers": CAMPUS_ROOM_HEADERS, "rows": [["B1", "G", "G001", "Room 10-A", "Classroom", 40, "Available"]]},
        {"name": "Campus_Facilities", "headers": CAMPUS_FACILITY_HEADERS, "rows": [["FAC-01", "Central Library Hall", "Library", "B1", "G", 120, 2500, "Librarian", "9876543210", "Operational", "Main reading hall"]]},
        {"name": "Academic_Classes", "headers": ACADEMIC_CLASS_HEADERS, "rows": [["Class 10", "C10", "Secondary", "2026-27", 10, "ACTIVE"]]},
        {"name": "Academic_Sections", "headers": ACADEMIC_SECTION_HEADERS, "rows": [["Class 10", "Section A", "10A", 40, "G001", "2026-27", "ACTIVE"]]},
        {"name": "Academic_Subjects", "headers": ACADEMIC_SUBJECT_HEADERS, "rows": [["Mathematics", "MATH10", "Core", 6, "false", "ACTIVE"]]},
        {"name": "Fee_Structures", "headers": FEE_STRUCTURE_HEADERS, "rows": [["Tuition Fee", "Tuition", "10", "All Sections", "Monthly", "Monthly", 4500, 10, 5, 100, "FLAT", "2026-27", "true", "false", "Monthly tuition"]]},
        {"name": "Salary_Structures", "headers": SALARY_STRUCTURE_HEADERS, "rows": [["priya.new@institute.edu", "EMP-001", 40000, 16000, 4000, 2000, 3000, 1500, 3200, 1500, 200, 500, "HDFC Bank", "501001122334", "HDFC0001234", "ABCDE1234F", "Direct Bank Transfer (NEFT/RTGS)"]]},
        {"name": "Library_Books", "headers": LIBRARY_BOOK_HEADERS, "rows": [["Concepts of Physics", "", "H.C. Verma", "Bharati Bhawan", "Science", "978-8177091878", "", 2021, 462, 5, "Rack A", "Shelf 1", 450.0, "Academic Books"]]},
        {"name": "Inventory_Items", "headers": INVENTORY_ITEM_HEADERS, "rows": [["SKU-001", "", "Whiteboard Marker Pack", "Stationery", "Box", 120.0, 150.0, 10, 200, 20, 50, "", "Pack of 10 markers", "Active"]]},
        {"name": "Transport_Vehicles", "headers": TRANSPORT_VEHICLE_HEADERS, "rows": [["KA01-EDU-1001", "BUS-01", "KA01AB1001", "Tata Starbus Ultra", 2024, "Diesel", 48, "CHS1001", "ENG1001", "Active"]]},
        {"name": "Bus_Routes", "headers": TRANSPORT_ROUTE_HEADERS, "rows": [["RT-01", "North Campus Express", "North Zone", 18.5, "07:15", "08:25", "KA01-EDU-1001", "Active"]]},
        {"name": "Hostel_Buildings", "headers": HOSTEL_BUILDING_HEADERS, "rows": [["HB1", "Aryabhatta Hostel", "BOYS", "Hostel", 4, "North Wing", "Boys residence", "OPERATIONAL"]]},
        {"name": "Hostel_Rooms", "headers": HOSTEL_ROOM_HEADERS, "rows": [["HB1", "G", 0, "G-101", "Room G-101", "Double Sharing", 2, 6500, "BOYS", "AVAILABLE"]]},
        {"name": "Attendance", "headers": STUDENT_ATTENDANCE_HEADERS, "rows": [["aarav.new@institute.edu", "ADM-001", "101", "10A", date.today().isoformat(), "PRESENT", "First day orientation"]]},
    ]
    return _stream_file(build_xlsx_bytes(sheets), "EduSHAMIIT_Master_Institute_Onboarding_Workbook.xlsx", "xlsx")


@onboarding_suite_router.post("/onboard-workbook", summary="Upload & Process Master Multi-Sheet Institute Onboarding Workbook (.xlsx)")
async def upload_master_onboarding_workbook(
    file: UploadFile = File(...),
    mode: str = Form("COMMIT"),
    institute_id: Optional[str] = Form(None),
    user: dict = Depends(require_bulk_admin),
):
    """
    Parse a multi-sheet .xlsx Master Onboarding Workbook and process each populated sheet
    in dependency order via stored procedures, tagging 100% of records to the target/logged-in institute.
    """
    from app.api.auth import _execute_bulk_import_users_logic

    target_institute_id = resolve_institute_id(user, explicit_institute_id=institute_id)
    institute_info = await _get_institute_info(target_institute_id)

    try:
        sheets_map = parse_multi_sheet_xlsx(await file.read())
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))

    norm_sheets = {re.sub(r"[^a-z0-9]+", "_", k.strip().lower()).strip("_"): v for k, v in sheets_map.items()}
    results: Dict[str, Any] = {}
    total_imported = 0
    total_failed = 0

    async def _run_step(key: str, fn):
        nonlocal total_imported, total_failed
        rows = norm_sheets.get(key) or []
        if not rows:
            return
        res = await fn(rows)
        results[key] = res
        total_imported += int(res.get("imported") or res.get("imported_count") or 0)
        total_failed += int(res.get("failed") or res.get("failed_count") or 0)

    await _run_step("users", lambda r: _execute_bulk_import_users_logic(r, "student", target_institute_id, mode, user))
    await _run_step("campus_buildings", lambda r: _process_campus_bulk(r, "buildings", mode, target_institute_id, user))
    await _run_step("campus_floors", lambda r: _process_campus_bulk(r, "floors", mode, target_institute_id, user))
    await _run_step("campus_rooms", lambda r: _process_campus_bulk(r, "rooms", mode, target_institute_id, user))
    await _run_step("campus_facilities", lambda r: _process_campus_bulk(r, "facilities", mode, target_institute_id, user))
    await _run_step("academic_classes", lambda r: _process_academics_bulk(r, "classes", mode, target_institute_id, user))
    await _run_step("academic_sections", lambda r: _process_academics_bulk(r, "sections", mode, target_institute_id, user))
    await _run_step("academic_subjects", lambda r: _process_academics_bulk(r, "subjects", mode, target_institute_id, user))
    await _run_step("fee_structures", lambda r: _process_student_fees_bulk(r, "structures", mode, target_institute_id, user))
    await _run_step("salary_structures", lambda r: _process_staff_salary_bulk(r, "structures", mode, target_institute_id, user))
    await _run_step("library_books", lambda r: _process_library_books_bulk(r, mode, target_institute_id, user))
    await _run_step("inventory_items", lambda r: _process_inventory_bulk(r, "items", mode, target_institute_id, user))
    await _run_step("transport_vehicles", lambda r: _process_transport_bulk(r, "vehicles", mode, target_institute_id, user))
    await _run_step("bus_routes", lambda r: _process_transport_bulk(r, "routes", mode, target_institute_id, user))
    await _run_step("transport_stops", lambda r: _process_transport_bulk(r, "stops", mode, target_institute_id, user))
    await _run_step("hostel_buildings", lambda r: _process_hostel_bulk(r, "buildings", mode, target_institute_id, user))
    await _run_step("hostel_rooms", lambda r: _process_hostel_bulk(r, "rooms", mode, target_institute_id, user))
    await _run_step("attendance", lambda r: _process_attendance_bulk(r, "student", mode, target_institute_id, user))

    return {
        "success": True,
        "mode": str(mode or "COMMIT").upper(),
        "institute_id": target_institute_id,
        "institute_name": institute_info["name"],
        "total_imported": total_imported,
        "total_failed": total_failed,
        "modules": results,
    }
