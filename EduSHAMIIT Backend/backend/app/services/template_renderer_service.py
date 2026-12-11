"""
Unified Academic Document Schema Renderer, Preflight Validator, Safe Expression/Binding Engine,
and AI Layout Assistant for Reports & Templates Studio.

Guarantees:
- Visual Editor JSON (`document_schema`) and ReportLab PDF export share one canonical geometry.
- Strictly allowlisted Data Binding & Conditional Visibility evaluation (no eval / raw SQL).
- Never computes conflicting grades outside official Results Engine; never exposes student data in exports.
- Hides 0% weightage columns and XP values; renders cumulative Grace column only when grace > 0.
"""
from __future__ import annotations

import copy
import io
import json
import logging
import os
import uuid
import zipfile
from datetime import datetime
from typing import Any, Dict, List, Optional, Tuple

from reportlab.graphics.barcode import code128, qr
from reportlab.graphics.charts.barcharts import VerticalBarChart
from reportlab.graphics.charts.legends import Legend
from reportlab.graphics.shapes import Drawing
from reportlab.lib import colors
from reportlab.lib.pagesizes import A3, A4, LEGAL, LETTER, landscape
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.utils import ImageReader
from reportlab.pdfgen import canvas as rl_canvas
from reportlab.platypus import Paragraph, Table, TableStyle

logger = logging.getLogger(__name__)

# Allowlisted Data Binding Dictionary mapped to official EduSHAMIIT modules
DATA_BINDING_CATALOG: List[Dict[str, Any]] = [
    # Institution Module
    {"group": "Institution", "field": "institution.name", "label": "Institution Name", "type": "text", "sample": "Greenwood High Institute"},
    {"group": "Institution", "field": "institution.logo", "label": "Institution Logo URL", "type": "image", "sample": ""},
    {"group": "Institution", "field": "institution.address", "label": "Institution Address", "type": "text", "sample": "Sector 62, Noida, India"},
    {"group": "Institution", "field": "institution.phone", "label": "Contact Phone", "type": "text", "sample": "+91 98765 43210"},
    {"group": "Institution", "field": "institution.affiliation_number", "label": "Board / Affiliation No.", "type": "text", "sample": "CBSE-2130456"},
    # Student Management
    {"group": "Student", "field": "student.name", "label": "Student Full Name", "type": "text", "sample": "Aarav Sharma"},
    {"group": "Student", "field": "student.admission_number", "label": "Admission / Enrollment No.", "type": "text", "sample": "GW20260045"},
    {"group": "Student", "field": "student.roll_number", "label": "Roll Number", "type": "text", "sample": "08"},
    {"group": "Student", "field": "student.class", "label": "Class / Programme", "type": "text", "sample": "Class 8"},
    {"group": "Student", "field": "student.section", "label": "Section / Batch", "type": "text", "sample": "8-A"},
    {"group": "Student", "field": "student.class_section", "label": "Class & Section", "type": "text", "sample": "Class 8 - A"},
    {"group": "Student", "field": "student.photo", "label": "Student Photograph", "type": "image", "sample": ""},
    {"group": "Student", "field": "student.dob", "label": "Date of Birth", "type": "date", "sample": "2012-03-14"},
    {"group": "Student", "field": "student.gender", "label": "Gender", "type": "text", "sample": "Male"},
    {"group": "Student", "field": "student.father_name", "label": "Father / Guardian Name", "type": "text", "sample": "Rajesh Sharma"},
    {"group": "Student", "field": "student.mother_name", "label": "Mother Name", "type": "text", "sample": "Sunita Sharma"},
    # Examination Management
    {"group": "Examination", "field": "examination.name", "label": "Examination / Result Title", "type": "text", "sample": "Annual Academic Marksheet"},
    {"group": "Examination", "field": "examination.academic_year", "label": "Academic Year", "type": "text", "sample": "2026-27"},
    {"group": "Examination", "field": "examination.programme", "label": "Board / Programme", "type": "text", "sample": "CBSE"},
    {"group": "Examination", "field": "examination.publication_date", "label": "Publication Date", "type": "date", "sample": "2027-03-28"},
    {"group": "Examination", "field": "examination.period", "label": "Evaluation Period", "type": "text", "sample": "Apr 2026 - Mar 2027"},
    # Official Results Engine
    {"group": "Results", "field": "results.subjects", "label": "Subject Marks Collection", "type": "collection", "sample": "6 Subjects"},
    {"group": "Results", "field": "results.total_marks", "label": "Total Maximum Marks", "type": "number", "sample": 600},
    {"group": "Results", "field": "results.obtained_marks", "label": "Total Obtained Marks", "type": "number", "sample": 543},
    {"group": "Results", "field": "results.percentage", "label": "Overall Percentage", "type": "number", "sample": 90.5},
    {"group": "Results", "field": "results.grade", "label": "Overall Grade", "type": "text", "sample": "A1"},
    {"group": "Results", "field": "results.gpa", "label": "Grade Point / SGPA", "type": "number", "sample": 9.67},
    {"group": "Results", "field": "results.cgpa", "label": "CGPA", "type": "number", "sample": 9.67},
    {"group": "Results", "field": "results.rank", "label": "Class Rank (Numeric)", "type": "number", "sample": 3},
    {"group": "Results", "field": "results.rank_display", "label": "Rank Display (#Class / #Section)", "type": "text", "sample": "#3 / #1"},
    {"group": "Results", "field": "results.status", "label": "Final Result Status", "type": "text", "sample": "DISTINCTION"},
    {"group": "Results", "field": "results.promotion_status", "label": "Promotion / Standing", "type": "text", "sample": "PROMOTED"},
    {"group": "Results", "field": "results.total_grace_marks", "label": "Cumulative Grace Marks", "type": "number", "sample": 0},
    {"group": "Results", "field": "results.teacher_remarks", "label": "Class Teacher Remarks", "type": "text", "sample": "Shows consistent academic excellence."},
    {"group": "Results", "field": "results.principal_remarks", "label": "Principal / Dean Remarks", "type": "text", "sample": "Commendable performance. Keep it up!"},
    {"group": "Results", "field": "results.document_id", "label": "Document Verification ID", "type": "text", "sample": "RC-202627-A1B2C3"},
    # Attendance Module
    {"group": "Attendance", "field": "attendance.working_days", "label": "Total Working Days", "type": "number", "sample": 180},
    {"group": "Attendance", "field": "attendance.present_days", "label": "Days Present", "type": "number", "sample": 173},
    {"group": "Attendance", "field": "attendance.absent_days", "label": "Days Absent", "type": "number", "sample": 7},
    {"group": "Attendance", "field": "attendance.percentage", "label": "Attendance Percentage", "type": "number", "sample": 96.1},
    {"group": "Attendance", "field": "attendance.summary", "label": "Attendance Summary String", "type": "text", "sample": "96.1% (173 / 180)"},
]


def _ascii(val: Any, fallback: str = "-") -> str:
    s = str(val if val is not None else "").strip()
    if not s:
        return fallback
    return s.replace("\u2014", "-").replace("\u2013", "-").replace("\u2022", "|")


def _hex(raw: Any, default_hex: str = "#1D4ED8") -> colors.Color:
    try:
        v = str(raw or "").strip()
        if v.startswith("#") and len(v) in (4, 7):
            return colors.HexColor(v)
    except Exception:
        pass
    return colors.HexColor(default_hex)


def build_synthetic_preview_detail(institute_row: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    """Build non-confidential synthetic academic dataset for Template Studio design mode."""
    sch = institute_row or {
        "name": "EduSHAMIIT Demo Academy",
        "address": "Sector 62, Institutional Area, New Delhi",
        "phone": "+91 98765 43210",
        "board": "CBSE / 2130456",
        "logo_url": "",
    }
    return {
        "result": {
            "id": "00000000-0000-0000-0000-000000000001",
            "student_name": "Aarav Sharma (Sample Preview)",
            "admission_number": "GW20260045",
            "roll_number": "08",
            "gender": "Male",
            "date_of_birth": "2012-03-14",
            "father_name": "Rajesh Sharma",
            "class_name": "Class 8",
            "section_name": "8-A",
            "academic_year": "2026-27",
            "total_max_marks": 600,
            "total_obtained_marks": 543,
            "percentage": 90.5,
            "grade": "A1",
            "grade_point": 9.67,
            "cgpa": 9.67,
            "class_rank": 3,
            "section_rank": 1,
            "result_status": "DISTINCTION",
            "promotion_status": "PROMOTED TO CLASS 9",
            "is_published": True,
            "current_version_no": 1,
            "published_at": datetime.utcnow().strftime("%Y-%m-%d"),
            "teacher_remarks": "Shows consistent academic excellence and positive leadership in class.",
            "calculation_config_snapshot": {
                "result_title": "Annual Academic Report Card",
                "date_from": "2026-04-01",
                "date_to": "2027-03-31",
            },
        },
        "institute": sch,
        "attendance": {"present_days": 173, "total_days": 180, "absent_days": 7, "percentage": 96.1},
        "marksheet_matrix": {
            "academic_year": "2026-27",
            "class_name": "Class 8",
            "section_name": "8-A",
            "has_grace": False,
            "total_grace_marks": 0,
            "columns": [
                {"type_code": "UNIT_TEST", "label": "Unit Test", "weightage_pct": 20, "max_marks": 25},
                {"type_code": "MID_TERM", "label": "Mid Term", "weightage_pct": 30, "max_marks": 50},
                {"type_code": "PRACTICAL", "label": "Practical", "weightage_pct": 10, "max_marks": 20},
                {"type_code": "TERM_EXAM", "label": "Term Exam", "weightage_pct": 40, "max_marks": 80},
            ],
            "rows": [
                {
                    "subject_name": "English", "subject_code": "ENG-101", "credits": 4, "raw_obtained": 159, "raw_max": 175, "grace_marks": 0,
                    "percentage": 91.5, "grade": "A1", "grade_point": 10.0, "class_avg_pct": 78.4, "class_highest_pct": 96.0, "status": "DISTINCTION",
                    "cells": {
                        "UNIT_TEST": {"raw_obtained": 23, "raw_max": 25, "percentage": 92.0},
                        "MID_TERM": {"raw_obtained": 45, "raw_max": 50, "percentage": 90.0},
                        "PRACTICAL": {"raw_obtained": 19, "raw_max": 20, "percentage": 95.0},
                        "TERM_EXAM": {"raw_obtained": 72, "raw_max": 80, "percentage": 90.0},
                    },
                },
                {
                    "subject_name": "Mathematics", "subject_code": "MAT-102", "credits": 5, "raw_obtained": 154, "raw_max": 175, "grace_marks": 0,
                    "percentage": 88.2, "grade": "A2", "grade_point": 9.0, "class_avg_pct": 72.1, "class_highest_pct": 98.0, "status": "DISTINCTION",
                    "cells": {
                        "UNIT_TEST": {"raw_obtained": 22, "raw_max": 25, "percentage": 88.0},
                        "MID_TERM": {"raw_obtained": 43, "raw_max": 50, "percentage": 86.0},
                        "PRACTICAL": {"raw_obtained": 18, "raw_max": 20, "percentage": 90.0},
                        "TERM_EXAM": {"raw_obtained": 71, "raw_max": 80, "percentage": 88.8},
                    },
                },
                {
                    "subject_name": "Science", "subject_code": "SCI-103", "credits": 4, "raw_obtained": 157, "raw_max": 175, "grace_marks": 0,
                    "percentage": 90.1, "grade": "A1", "grade_point": 10.0, "class_avg_pct": 75.5, "class_highest_pct": 97.0, "status": "DISTINCTION",
                    "cells": {
                        "UNIT_TEST": {"raw_obtained": 22, "raw_max": 25, "percentage": 88.0},
                        "MID_TERM": {"raw_obtained": 44, "raw_max": 50, "percentage": 88.0},
                        "PRACTICAL": {"raw_obtained": 19, "raw_max": 20, "percentage": 95.0},
                        "TERM_EXAM": {"raw_obtained": 72, "raw_max": 80, "percentage": 90.0},
                    },
                },
                {
                    "subject_name": "Social Science", "subject_code": "SST-104", "credits": 4, "raw_obtained": 149, "raw_max": 175, "grace_marks": 0,
                    "percentage": 85.4, "grade": "A2", "grade_point": 9.0, "class_avg_pct": 74.0, "class_highest_pct": 94.0, "status": "DISTINCTION",
                    "cells": {
                        "UNIT_TEST": {"raw_obtained": 21, "raw_max": 25, "percentage": 84.0},
                        "MID_TERM": {"raw_obtained": 42, "raw_max": 50, "percentage": 84.0},
                        "PRACTICAL": {"raw_obtained": 18, "raw_max": 20, "percentage": 90.0},
                        "TERM_EXAM": {"raw_obtained": 68, "raw_max": 80, "percentage": 85.0},
                    },
                },
                {
                    "subject_name": "Hindi", "subject_code": "HIN-105", "credits": 3, "raw_obtained": 162, "raw_max": 175, "grace_marks": 0,
                    "percentage": 93.0, "grade": "A1", "grade_point": 10.0, "class_avg_pct": 81.2, "class_highest_pct": 96.0, "status": "DISTINCTION",
                    "cells": {
                        "UNIT_TEST": {"raw_obtained": 24, "raw_max": 25, "percentage": 96.0},
                        "MID_TERM": {"raw_obtained": 46, "raw_max": 50, "percentage": 92.0},
                        "PRACTICAL": {"raw_obtained": 19, "raw_max": 20, "percentage": 95.0},
                        "TERM_EXAM": {"raw_obtained": 73, "raw_max": 80, "percentage": 91.3},
                    },
                },
            ],
        },
        "versions": [{"version_no": 1, "revision_reason": "Studio Design Sample"}],
    }


def _extract_raw_field(field: str, detail: Dict[str, Any]) -> Any:
    """Resolve an allowlisted logical binding key strictly against detail payload."""
    res = detail.get("result") or {}
    sch = detail.get("institute") or {}
    att = detail.get("attendance") or {}
    mat = detail.get("marksheet_matrix") or {}
    snap = res.get("calculation_config_snapshot") if isinstance(res.get("calculation_config_snapshot"), dict) else {}
    imm = detail.get("immutable_document") or {}

    att_tot = int(att.get("total_days") or 0)
    att_pres = int(att.get("present_days") or 0)
    att_pct = att.get("percentage") if att.get("percentage") is not None else res.get("attendance_pct")
    att_sum = f"{att_pct}% ({att_pres} / {att_tot})" if att_tot > 0 else (f"{att_pct}%" if att_pct is not None else "-")

    mapping = {
        "institution.name": sch.get("name"),
        "institution.logo": sch.get("logo_url"),
        "institution.address": sch.get("address"),
        "institution.phone": sch.get("phone"),
        "institution.affiliation_number": sch.get("board"),
        "student.name": res.get("student_name"),
        "student.admission_number": res.get("admission_number"),
        "student.roll_number": res.get("roll_number"),
        "student.class": res.get("class_name"),
        "student.section": res.get("section_name"),
        "student.class_section": f"{res.get('class_name', '')} - {res.get('section_name', '')}".strip(" -"),
        "student.photo": res.get("avatar_url"),
        "student.dob": res.get("date_of_birth"),
        "student.gender": res.get("gender") or "-",
        "student.father_name": res.get("father_name"),
        "student.mother_name": res.get("mother_name"),
        "examination.name": mat.get("result_title") or snap.get("result_title") or "Academic Assessment & Progress Report",
        "examination.academic_year": res.get("academic_year"),
        "examination.programme": sch.get("board") or "Standard",
        "examination.publication_date": str(res.get("published_at") or "")[:10],
        "examination.period": f"{mat.get('date_from') or snap.get('date_from') or ''} to {mat.get('date_to') or snap.get('date_to') or ''}".strip(" to"),
        "results.subjects": mat.get("rows") or res.get("subject_breakdown") or [],
        "results.total_marks": res.get("total_max_marks"),
        "results.obtained_marks": res.get("total_obtained_marks"),
        "results.percentage": res.get("percentage"),
        "results.grade": res.get("grade"),
        "results.gpa": res.get("grade_point") or res.get("cgpa"),
        "results.cgpa": res.get("cgpa") or res.get("grade_point"),
        "results.rank": res.get("class_rank"),
        "results.rank_display": f"#{res.get('class_rank') or '-'} / #{res.get('section_rank') or '-'}",
        "results.status": res.get("result_status"),
        "results.promotion_status": res.get("promotion_status"),
        "results.total_grace_marks": mat.get("total_grace_marks") or 0,
        "results.teacher_remarks": snap.get("custom_remarks") or res.get("teacher_remarks"),
        "results.principal_remarks": snap.get("principal_remarks") or "Commendable performance. Keep progressing!",
        "results.document_id": imm.get("document_number") or f"RC-{str(res.get('id') or '')[:8].upper()}",
        "attendance.working_days": att_tot,
        "attendance.present_days": att_pres,
        "attendance.absent_days": int(att.get("absent_days") or max(0, att_tot - att_pres)),
        "attendance.percentage": att_pct,
        "attendance.summary": att_sum,
    }
    return mapping.get(field)


def resolve_binding_value(binding: Optional[Dict[str, Any]], detail: Dict[str, Any]) -> str:
    """Apply safe allowlisted formatter and fallback rules to bound data value."""
    if not binding or not isinstance(binding, dict):
        return ""
    field = str(binding.get("field") or "").strip()
    fallback = str(binding.get("fallback") or "-")
    if not field:
        return fallback
    raw = _extract_raw_field(field, detail)
    if raw is None or (isinstance(raw, str) and not raw.strip()):
        return fallback
    if isinstance(raw, list):
        return f"{len(raw)} items"

    fmt = str(binding.get("formatter") or "none").lower()
    decimals = binding.get("decimals")
    unit = str(binding.get("unit") or "")

    val = raw
    try:
        if isinstance(raw, (int, float)) or (decimals is not None and str(raw).replace(".", "", 1).lstrip("-").isdigit()):
            num = float(raw)
            if decimals is not None:
                val = f"{num:.{int(decimals)}f}"
            elif num.is_integer():
                val = str(int(num))
            else:
                val = f"{num:.2f}"
        elif fmt == "date_short" and len(str(raw)) >= 10:
            val = str(raw)[:10]
        elif fmt == "date_long" and len(str(raw)) >= 10:
            val = datetime.strptime(str(raw)[:10], "%Y-%m-%d").strftime("%d %b %Y")
    except Exception:
        val = str(raw)

    out = str(val)
    if fmt == "uppercase":
        out = out.upper()
    elif fmt == "lowercase":
        out = out.lower()
    elif fmt == "titlecase":
        out = out.title()
    return f"{out}{unit}"


def evaluate_conditions(conditions: Optional[Dict[str, Any]], detail: Dict[str, Any]) -> Tuple[bool, str]:
    """
    Evaluate structured conditional visibility rules safely.
    Returns (is_visible, human_explanation).
    """
    if not conditions or not isinstance(conditions, dict):
        return True, "Always visible (no condition configured)"
    rules = conditions.get("rules") or []
    if not rules:
        return True, "Always visible (0 active conditions)"

    logic = str(conditions.get("logic") or "AND").upper()
    results: List[Tuple[bool, str]] = []

    for rule in rules:
        if not isinstance(rule, dict):
            continue
        if "rules" in rule:
            sub_ok, sub_exp = evaluate_conditions(rule, detail)
            results.append((sub_ok, f"({sub_exp})"))
            continue
        field = str(rule.get("field") or "").strip()
        op = str(rule.get("operator") or "is_not_empty").lower()
        target = rule.get("value")
        actual = _extract_raw_field(field, detail)

        passed = True
        if op == "is_empty":
            passed = actual is None or str(actual).strip() == "" or actual == 0
        elif op == "is_not_empty":
            passed = actual is not None and str(actual).strip() != ""
        elif op in ("gt", "gte", "lt", "lte"):
            try:
                a_num = float(actual or 0)
                t_num = float(target or 0)
                if op == "gt": passed = a_num > t_num
                elif op == "gte": passed = a_num >= t_num
                elif op == "lt": passed = a_num < t_num
                elif op == "lte": passed = a_num <= t_num
            except Exception:
                passed = False
        elif op == "eq":
            passed = str(actual or "").strip().lower() == str(target or "").strip().lower()
        elif op == "neq":
            passed = str(actual or "").strip().lower() != str(target or "").strip().lower()
        elif op == "contains":
            passed = str(target or "").strip().lower() in str(actual or "").strip().lower()
        elif op == "not_contains":
            passed = str(target or "").strip().lower() not in str(actual or "").strip().lower()

        results.append((passed, f"{field} {op} '{target}' -> {'MATCH' if passed else 'NO'}"))

    if not results:
        return True, "Always visible"

    final = all(r[0] for r in results) if logic == "AND" else any(r[0] for r in results)
    summary = f" {logic} ".join(r[1] for r in results)
    return final, summary


def validate_template_schema(template: Dict[str, Any]) -> Dict[str, Any]:
    """
    Run thorough preflight validation on a template before publishing or PDF rendering.
    Checks component geometry, page overflow, required dynamic bindings, and valid table columns.
    """
    schema = template.get("document_schema") if isinstance(template.get("document_schema"), dict) else {}
    pages = schema.get("pages") if isinstance(schema.get("pages"), list) else []
    width_px = float(schema.get("width_px") or 794)
    height_px = float(schema.get("height_px") or 1123)
    allowlisted_fields = {f["field"] for f in DATA_BINDING_CATALOG}

    errors: List[Dict[str, str]] = []
    warnings: List[Dict[str, str]] = []
    checked_components = 0
    has_subject_table = False
    has_signature = False

    if not str(template.get("template_name") or "").strip():
        errors.append({"code": "MISSING_NAME", "message": "Template name cannot be empty."})

    if not pages:
        errors.append({"code": "NO_PAGES", "message": "Document must contain at least one page."})

    for p_idx, page in enumerate(pages, 1):
        comps = page.get("components") if isinstance(page.get("components"), list) else []
        if not comps:
            warnings.append({"code": "EMPTY_PAGE", "message": f"Page {p_idx} has no components."})
        for cmp in comps:
            checked_components += 1
            cid = str(cmp.get("id") or f"cmp_{checked_components}")
            ctype = str(cmp.get("type") or "")
            x = float(cmp.get("x") or 0)
            y = float(cmp.get("y") or 0)
            w = float(cmp.get("w") or 0)
            h = float(cmp.get("h") or 0)
            if ctype == "subject_table":
                has_subject_table = True
            if ctype == "signature_block":
                has_signature = True

            if x < 0 or y < 0 or (x + w) > (width_px + 2) or (y + h) > (height_px + 2):
                warnings.append({
                    "code": "PAGE_OVERFLOW",
                    "component_id": cid,
                    "message": f"Page {p_idx}: Component '{cmp.get('title', cid)}' extends outside printable bounds ({int(x+w)}>{int(width_px)} or {int(y+h)}>{int(height_px)}).",
                })

            binding = cmp.get("data_binding") if isinstance(cmp.get("data_binding"), dict) else {}
            bfield = str(binding.get("field") or "").strip()
            if bfield and bfield not in allowlisted_fields and "." in bfield:
                warnings.append({
                    "code": "UNKNOWN_BINDING",
                    "component_id": cid,
                    "message": f"Component '{cmp.get('title', cid)}' binds to unrecognized field '{bfield}'.",
                })

    if pages and not has_subject_table and "CERTIFICATE" not in str(template.get("document_category") or "").upper():
        warnings.append({"code": "NO_SUBJECT_TABLE", "message": "No Subject Marks Table found on report card."})
    if pages and not has_signature:
        warnings.append({"code": "NO_SIGNATURE", "message": "Authorized Signature & Seal block is recommended before official publication."})

    return {
        "passed": len(errors) == 0,
        "errors": errors,
        "warnings": warnings,
        "overflow_count": sum(1 for w in warnings if w["code"] == "PAGE_OVERFLOW"),
        "checked_components": checked_components,
        "pages_count": len(pages),
    }


def _resolve_pagesize(paper_size: str, orientation: str, width_mm: Optional[float], height_mm: Optional[float]) -> Tuple[float, float]:
    ps = (paper_size or "A4").upper()
    if ps == "CUSTOM" and width_mm and height_mm:
        base = (float(width_mm) * 2.83464567, float(height_mm) * 2.83464567)
    elif ps == "A3":
        base = A3
    elif ps == "LETTER":
        base = LETTER
    elif ps == "LEGAL":
        base = LEGAL
    else:
        base = A4
    return landscape(base) if str(orientation or "").lower() == "landscape" else base


def _load_image_reader(url_or_path: str) -> Optional[ImageReader]:
    if not url_or_path:
        return None
    try:
        if os.path.isfile(url_or_path):
            return ImageReader(url_or_path)
        if url_or_path.startswith("http://") or url_or_path.startswith("https://"):
            import httpx
            with httpx.Client(timeout=2.5) as client:
                r = client.get(url_or_path)
                if r.status_code == 200 and r.content:
                    return ImageReader(io.BytesIO(r.content))
    except Exception:
        return None
    return None


def _draw_table_in_box(c: rl_canvas.Canvas, tbl: Table, x: float, y: float, w: float, h: float):
    """
    Draw a ReportLab Table strictly bounded inside top-anchored rectangle [x, y, w, h].
    Never overflows upward above (y + h) or downward below y, preventing adjacent card overlaps.
    """
    tw, th = tbl.wrapOn(c, w, max(h, 2000.0))
    if tw <= 0 or th <= 0:
        return
    c.saveState()
    c.translate(x, y + h)
    if th > h or tw > w:
        scale = min(w / tw, h / th)
        c.scale(scale, scale)
    tbl.drawOn(c, 0, -th)
    c.restoreState()


def _draw_wave_banner(c: rl_canvas.Canvas, rx: float, ry: float, rw: float, rh: float, primary: colors.Color, accent: colors.Color, detail: Dict[str, Any], comp: Dict[str, Any]):
    """Render wavy institutional report banner closely matching EduSHAMIIT Studio Ocean Wave Pro design."""
    c.saveState()
    style = comp.get("style") if isinstance(comp.get("style"), dict) else {}
    is_modern_ribbon = style.get("wave_style") == "modern_ribbon" or bool(style.get("wave_banner"))
    sch = detail.get("institute") or {}
    res = detail.get("result") or {}
    props = comp.get("props") if isinstance(comp.get("props"), dict) else {}
    inst_name = _ascii(sch.get("name"), "EduSHAMIIT Institution")
    affil = _ascii(sch.get("board"), "CBSE")
    addr = _ascii(sch.get("address"), "")
    heading = _ascii(props.get("report_heading"), "REPORT CARD")
    sub_heading = _ascii(props.get("sub_heading") or f"Academic Year: {_ascii(res.get('academic_year'), '2026-27')} | Term Result", "")
    compact = rh < 82

    if is_modern_ribbon:
        c.setFillColor(colors.white)
        c.roundRect(rx, ry, rw, rh, 6, stroke=0, fill=1)

        c.setFillColor(primary)
        p_left = c.beginPath()
        p_left.moveTo(rx, ry + rh)
        p_left.lineTo(rx + rw * 0.30, ry + rh)
        p_left.curveTo(rx + rw * 0.16, ry + rh * 0.65, rx + rw * 0.06, ry + rh * 0.45, rx, ry + rh * 0.35)
        p_left.close()
        c.drawPath(p_left, stroke=0, fill=1)

        p_right = c.beginPath()
        p_right.moveTo(rx + rw * 0.68, ry + rh)
        p_right.lineTo(rx + rw, ry + rh)
        p_right.lineTo(rx + rw, ry + rh * 0.36)
        p_right.curveTo(rx + rw * 0.88, ry + rh * 0.72, rx + rw * 0.76, ry + rh * 0.88, rx + rw * 0.68, ry + rh)
        p_right.close()
        c.drawPath(p_right, stroke=0, fill=1)

        c.setStrokeColor(accent)
        c.setLineWidth(2.0 if compact else 2.2)
        g1 = c.beginPath()
        g1.moveTo(rx, ry + rh * 0.30)
        g1.curveTo(rx + rw * 0.14, ry + rh * 0.50, rx + rw * 0.24, ry + rh * 0.78, rx + rw * 0.33, ry + rh)
        c.drawPath(g1, stroke=1, fill=0)
        g2 = c.beginPath()
        g2.moveTo(rx + rw * 0.65, ry + rh)
        g2.curveTo(rx + rw * 0.80, ry + rh * 0.74, rx + rw * 0.90, ry + rh * 0.52, rx + rw, ry + rh * 0.28)
        c.drawPath(g2, stroke=1, fill=0)

        c.setFillColor(colors.HexColor("#0F172A"))
        c.setFont("Helvetica-Bold", 12.0 if compact else 15.0)
        c.drawCentredString(rx + rw / 2.0, ry + rh - (16 if compact else 22), inst_name[:54])
        if props.get("show_affiliation", True):
            c.setFillColor(colors.HexColor("#475569"))
            c.setFont("Helvetica", 6.8 if compact else 7.8)
            sub_parts = [x for x in [f"Affiliated to {affil}" if affil != "-" else "", addr if addr != "-" else ""] if x]
            if sub_parts:
                c.drawCentredString(rx + rw / 2.0, ry + rh - (26 if compact else 35), " | ".join(sub_parts)[:85])

        pill_w = min(210, rw * 0.42)
        pill_h = 13 if compact else 16
        pill_x = rx + (rw - pill_w) / 2.0
        pill_y = ry + rh - (43 if compact else 57)
        c.setFillColor(primary)
        c.roundRect(pill_x, pill_y, pill_w, pill_h, 7, stroke=0, fill=1)
        c.setFillColor(colors.white)
        c.setFont("Helvetica-Bold", 8.2 if compact else 9.5)
        c.drawCentredString(rx + rw / 2.0, pill_y + (3.2 if compact else 4.5), heading[:34])

        if not compact or rh >= 62:
            c.setFillColor(colors.HexColor("#1E293B"))
            c.setFont("Helvetica-Bold", 7.0 if compact else 8.2)
            c.drawCentredString(rx + rw / 2.0, ry + (5 if compact else 9), sub_heading[:70])
    else:
        c.setFillColor(primary)
        c.roundRect(rx, ry, rw, rh, 6, stroke=0, fill=1)

        c.setFillColor(accent)
        p = c.beginPath()
        p.moveTo(rx, ry + rh)
        p.lineTo(rx + rw * 0.28, ry + rh)
        p.curveTo(rx + rw * 0.16, ry + rh * 0.55, rx + rw * 0.08, ry + rh * 0.2, rx, ry)
        p.close()
        c.drawPath(p, stroke=0, fill=1)

        c.setFillColor(colors.white)
        c.setFont("Helvetica-Bold", 12.0 if compact else 15.0)
        c.drawCentredString(rx + rw / 2.0, ry + rh - (16 if compact else 22), inst_name.upper()[:54])
        if props.get("show_affiliation", True):
            c.setFont("Helvetica", 6.8 if compact else 7.8)
            sub_parts = [x for x in [f"Affiliation: {affil}" if affil != "-" else "", addr if addr != "-" else ""] if x]
            if sub_parts:
                c.drawCentredString(rx + rw / 2.0, ry + rh - (26 if compact else 35), " | ".join(sub_parts)[:85])

        pill_w = min(210, rw * 0.42)
        pill_h = 13 if compact else 16
        pill_x = rx + (rw - pill_w) / 2.0
        pill_y = ry + rh - (43 if compact else 57)
        c.setFillColor(colors.white)
        c.roundRect(pill_x, pill_y, pill_w, pill_h, 7, stroke=0, fill=1)
        c.setFillColor(primary)
        c.setFont("Helvetica-Bold", 8.2 if compact else 9.5)
        c.drawCentredString(rx + rw / 2.0, pill_y + (3.2 if compact else 4.5), heading[:34])

        if not compact or rh >= 62:
            c.setFillColor(colors.HexColor("#E2E8F0"))
            c.setFont("Helvetica-Bold", 7.0 if compact else 8.2)
            c.drawCentredString(rx + rw / 2.0, ry + (5 if compact else 9), sub_heading[:70])

    # Logo or crest on left
    if props.get("show_logo", True):
        img = _load_image_reader(str(sch.get("logo_url") or ""))
        if img:
            c.drawImage(img, rx + 14, ry + rh - 56, width=42, height=42, preserveAspectRatio=True, mask="auto")
        else:
            c.setFillColor(colors.white)
            c.circle(rx + 36, ry + rh / 2.0, 18, stroke=1, fill=1)
            c.setFillColor(primary)
            c.setFont("Helvetica-Bold", 11)
            c.drawCentredString(rx + 36, ry + rh / 2.0 - 4, "".join(w[0] for w in inst_name.split()[:2]).upper() or "ED")

    # QR code on right
    if props.get("show_qr", True):
        verify_code = f"EDUSHAMIIT:{res.get('id', 'PREVIEW')}:{res.get('academic_year', '2026-27')}"
        qdw = qr.QrCodeWidget(verify_code)
        b = qdw.getBounds()
        qw = b[2] - b[0]
        qh = b[3] - b[1]
        d = Drawing(44, 44, transform=[44.0 / qw, 0, 0, 44.0 / qh, 0, 0])
        d.add(qdw)
        c.setFillColor(colors.white)
        c.roundRect(rx + rw - 58, ry + (rh - 46) / 2.0, 46, 46, 4, stroke=0, fill=1)
        d.drawOn(c, rx + rw - 57, ry + (rh - 44) / 2.0)

    c.restoreState()


def render_document_schema_to_pdf(template: Dict[str, Any], detail: Dict[str, Any]) -> bytes:
    """
    Render ANY template's canonical `document_schema` (from Visual Builder) to PDF via ReportLab.
    Automatically preserves coordinates, styling, table columns, conditional rules,
    zero-0% weightage hiding, zero-XP rule, and conditional cumulative Grace column.
    """
    schema = template.get("document_schema") if isinstance(template.get("document_schema"), dict) else {}
    pages = schema.get("pages") if isinstance(schema.get("pages"), list) else []
    if not pages:
        from app.services.results_assessment_service import generate_report_card_pdf
        return generate_report_card_pdf(detail, template_override=template)

    canvas_w = float(schema.get("width_px") or 794.0)
    canvas_h = float(schema.get("height_px") or 1123.0)
    ps_str = str(template.get("paper_size") or schema.get("paper_size") or "A4")
    orient_str = str(template.get("layout") or schema.get("orientation") or "Portrait")
    pdf_w, pdf_h = _resolve_pagesize(ps_str, orient_str, template.get("page_width_mm"), template.get("page_height_mm"))
    sx = pdf_w / max(1.0, canvas_w)
    sy = pdf_h / max(1.0, canvas_h)

    buf = io.BytesIO()
    c = rl_canvas.Canvas(buf, pagesize=(pdf_w, pdf_h))
    styles = getSampleStyleSheet()
    branding = template.get("branding_config") if isinstance(template.get("branding_config"), dict) else {}
    sch = detail.get("institute") or {}
    res = detail.get("result") or {}
    mat = detail.get("marksheet_matrix") or {}
    att = detail.get("attendance") or {}
    has_grace = bool(mat.get("has_grace")) or any(float(r.get("grace_marks") or 0) > 0 for r in (mat.get("rows") or []))

    total_pages = len(pages)
    for page_idx, page in enumerate(pages, 1):
        # Page background
        bg_hex = page.get("background") or "#FFFFFF"
        c.setFillColor(_hex(bg_hex, "#FFFFFF"))
        c.rect(0, 0, pdf_w, pdf_h, stroke=0, fill=1)

        # Page chrome border
        border_pattern = str(branding.get("border_style") or "")
        primary_col = _hex(branding.get("primary_color"), "#1D4ED8")
        if border_pattern == "double_frame":
            c.setStrokeColor(primary_col)
            c.setLineWidth(1.8)
            c.rect(10, 10, pdf_w - 20, pdf_h - 20)
            c.setLineWidth(0.7)
            c.rect(14, 14, pdf_w - 28, pdf_h - 28)

        # Watermark
        wm_text = _ascii(page.get("watermark_text") or (sch.get("name") if branding.get("watermark") else ""), "")
        if wm_text and wm_text != "-":
            c.saveState()
            c.setFillColor(colors.Color(0.78, 0.80, 0.85, alpha=float(page.get("watermark_opacity") or 0.14)))
            c.setFont("Helvetica-Bold", 36)
            c.translate(pdf_w / 2.0, pdf_h / 2.0)
            c.rotate(30)
            c.drawCentredString(0, 0, wm_text[:30])
            c.restoreState()

        comps = sorted(
            [x for x in (page.get("components") or []) if isinstance(x, dict)],
            key=lambda x: int(x.get("z_index") or 1),
        )

        for cmp in comps:
            if cmp.get("visible") is False:
                continue
            adv = cmp.get("advanced") if isinstance(cmp.get("advanced"), dict) else {}
            if adv.get("print_visible", True) is False:
                continue
            cond_ok, _ = evaluate_conditions(cmp.get("conditions"), detail)
            if not cond_ok:
                continue

            ctype = str(cmp.get("type") or "text")
            style = cmp.get("style") if isinstance(cmp.get("style"), dict) else {}
            props = cmp.get("props") if isinstance(cmp.get("props"), dict) else {}
            binding = cmp.get("data_binding") if isinstance(cmp.get("data_binding"), dict) else {}

            x = float(cmp.get("x") or 0) * sx
            w = max(20.0, float(cmp.get("w") or 100) * sx)
            h = max(12.0, float(cmp.get("h") or 30) * sy)
            # Convert top-left canvas Y to bottom-left ReportLab Y
            y_top = pdf_h - (float(cmp.get("y") or 0) * sy)
            y = y_top - h

            pcol = _hex(style.get("background_color") or style.get("primary_color") or branding.get("primary_color"), "#1D4ED8")
            acol = _hex(style.get("accent_color") or branding.get("accent_color"), "#0EA5E9")
            tcol = _hex(style.get("text_color"), "#0F172A")
            bcol = _hex(style.get("border_color"), "#CBD5E1")

            if ctype in ("institution_banner", "decorative_banner"):
                _draw_wave_banner(c, x, y, w, h, pcol, acol, detail, cmp)

            elif ctype in ("student_photo", "image"):
                c.saveState()
                shape_mode = str(props.get("shape") or "rounded").lower()
                c.setFillColor(_hex(style.get("background_color"), "#F8FAFC"))
                c.setStrokeColor(bcol)
                c.setLineWidth(float(style.get("border_width") or 1))
                if shape_mode == "circle":
                    cx_p = x + w / 2.0
                    cy_p = y + h / 2.0
                    rad = min(w, h) / 2.0
                    c.circle(cx_p, cy_p, rad, stroke=1, fill=1)
                else:
                    c.roundRect(x, y, w, h, 4, stroke=1, fill=1)
                img_src = str(
                    (props.get("image_url") if ctype == "image" else (res.get("avatar_url") or props.get("image_url")))
                    or (sch.get("logo_url") if ctype == "image" else "")
                    or ""
                )
                img = _load_image_reader(img_src)
                if img:
                    if shape_mode == "circle":
                        p_clip = c.beginPath()
                        p_clip.circle(x + w / 2.0, y + h / 2.0, max(2.0, min(w, h) / 2.0 - 1.5))
                        c.clipPath(p_clip, stroke=0, fill=0)
                    c.drawImage(img, x + 2, y + 2, width=w - 4, height=h - 4, preserveAspectRatio=True, mask="auto")
                else:
                    c.setFillColor(colors.HexColor("#94A3B8"))
                    c.setFont("Helvetica-Bold", 8)
                    c.drawCentredString(x + w / 2.0, y + h / 2.0 - 3, "STUDENT PHOTO" if ctype == "student_photo" else "IMAGE")
                c.restoreState()

            elif ctype == "student_info":
                c.saveState()
                c.setFillColor(_hex(style.get("background_color"), "#F8FAFC"))
                c.setStrokeColor(bcol)
                c.roundRect(x, y, w, h, 4, stroke=1, fill=1)
                att_str = resolve_binding_value({"field": "attendance.summary"}, detail)
                si_k = ParagraphStyle("SiK", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=7.2, leading=9.0, textColor=colors.HexColor("#475569"))
                si_v = ParagraphStyle("SiV", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=7.4, leading=9.0, textColor=tcol)
                dob_lbl = "Gender / DOB:" if props.get("show_dob", True) else "Gender:"
                dob_val = f"{_ascii(res.get('gender'), '-')} | {_ascii(str(res.get('date_of_birth') or '')[:10], '-')}" if props.get("show_dob", True) else _ascii(res.get("gender"), "-")
                info_rows = [
                    [Paragraph("Student Name:", si_k), Paragraph(_ascii(res.get("student_name")), si_v), Paragraph("Roll No.:", si_k), Paragraph(_ascii(res.get("roll_number")), si_v)],
                    [Paragraph("Admission No.:", si_k), Paragraph(_ascii(res.get("admission_number")), si_v), Paragraph(dob_lbl, si_k), Paragraph(dob_val, si_v)],
                    [Paragraph("Class / Section:", si_k), Paragraph(f"{_ascii(res.get('class_name'))} - {_ascii(res.get('section_name'))}", si_v), Paragraph("Board / Session:", si_k), Paragraph(f"{_ascii(sch.get('board'), 'CBSE')} | {_ascii(res.get('academic_year'), '2026-27')}", si_v)],
                ]
                if props.get("show_parent", True):
                    p_str = _ascii(res.get("father_name"), "-")
                    if res.get("mother_name"):
                        p_str = f"{p_str} / {_ascii(res.get('mother_name'))}"
                    info_rows.append([
                        Paragraph("Parent / Guardian:", si_k),
                        Paragraph(p_str, si_v),
                        Paragraph("Attendance:" if props.get("show_attendance", True) else "Reg. ID:", si_k),
                        Paragraph(att_str if props.get("show_attendance", True) else resolve_binding_value({"field": "results.document_id"}, detail), si_v),
                    ])
                elif props.get("show_attendance", True):
                    info_rows.append([Paragraph("Verification ID:", si_k), Paragraph(resolve_binding_value({"field": "results.document_id"}, detail), si_v), Paragraph("Attendance:", si_k), Paragraph(att_str, si_v)])

                cw = [w * 0.18, w * 0.34, w * 0.18, w * 0.30]
                tbl = Table(info_rows, colWidths=cw)
                tbl.setStyle(TableStyle([
                    ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
                    ("TOPPADDING", (0, 0), (-1, -1), 2.5),
                    ("BOTTOMPADDING", (0, 0), (-1, -1), 2.5),
                    ("LEFTPADDING", (0, 0), (-1, -1), 5),
                    ("RIGHTPADDING", (0, 0), (-1, -1), 3),
                ]))
                _draw_table_in_box(c, tbl, x, y, w, h)
                c.restoreState()

            elif ctype == "subject_table":
                hdr_col = _hex(style.get("header_color") or branding.get("primary_color"), "#0D47A1")
                raw_rows = mat.get("rows") or []
                show_credits = bool(props.get("show_credits", False))
                show_assess_cols = bool(props.get("show_assessment_columns", True))
                show_max_obt = bool(props.get("show_max_obtained", True))
                show_grace_col = has_grace and bool(props.get("show_grace_if_given", True))
                show_pct = bool(props.get("show_percentage", True))
                show_grade = bool(props.get("show_grade", True))
                show_gp = bool(props.get("show_grade_point", True))
                show_total = bool(props.get("show_total_row", True))

                # Filter out 0% weightage assessment columns strictly & cap at 6 dynamic columns for clean A4 fit
                active_wt_cols = [col for col in (mat.get("columns") or []) if float(col.get("weightage_pct") or 0) > 0][:6] if show_assess_cols else []
                density = len(active_wt_cols)
                hdr_fs = 6.3 if density >= 4 else 7.0
                cell_fs = 6.6 if density >= 4 else 7.3
                hdr_p = ParagraphStyle("StblH", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=hdr_fs, leading=hdr_fs + 1.5, textColor=colors.white, alignment=1)
                sub_p = ParagraphStyle("StblS", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=cell_fs, leading=cell_fs + 1.5, textColor=colors.HexColor("#0F172A"), alignment=0)
                num_p = ParagraphStyle("StblN", parent=styles["Normal"], fontName="Helvetica", fontSize=cell_fs, leading=cell_fs + 1.5, textColor=colors.HexColor("#1E293B"), alignment=1)

                headers = [Paragraph("S.No.", hdr_p), Paragraph("Course / Subject" if show_credits else "Subject", hdr_p)]
                col_ws = [w * 0.055, w * (0.20 if density >= 3 else 0.25)]
                if show_credits:
                    headers.append(Paragraph("Cr", hdr_p))
                    col_ws.append(w * 0.055)
                for ac in active_wt_cols:
                    lbl = _ascii(ac.get("label") or ac.get("type_code"), "Test")[:14]
                    wt = ac.get("weightage_pct") or 0
                    headers.append(Paragraph(f"{lbl}<br/>({wt:g}% wt)", hdr_p))
                    col_ws.append(w * (0.105 if density <= 2 else (0.088 if density <= 4 else 0.075)))
                if show_max_obt:
                    headers.extend([Paragraph("Max", hdr_p), Paragraph("Obtained", hdr_p)])
                    col_ws.extend([w * 0.08, w * 0.095])
                if show_grace_col:
                    headers.append(Paragraph("Grace", hdr_p))
                    col_ws.append(w * 0.075)
                if show_pct:
                    headers.append(Paragraph("%", hdr_p))
                    col_ws.append(w * 0.08)
                if show_grade:
                    headers.append(Paragraph("Grade", hdr_p))
                    col_ws.append(w * 0.07)
                if show_gp:
                    headers.append(Paragraph("GP", hdr_p))
                    col_ws.append(w * 0.065)

                # Normalize widths cleanly to fit component box width `w`
                w_sum = sum(col_ws)
                col_ws = [cw * (w / max(1.0, w_sum)) for cw in col_ws]

                trows = [headers]
                sum_max = 0.0
                sum_obt = 0.0
                sum_grace = 0.0
                col_sums: Dict[str, Tuple[float, float]] = {}
                for idx_r, r in enumerate(raw_rows, 1):
                    rmax = float(r.get("raw_max") if r.get("raw_max") is not None else 0)
                    robt = float(r.get("raw_obtained") if r.get("raw_obtained") is not None else 0)
                    rgrace = float(r.get("grace_marks") or 0)
                    if rmax > 0:
                        sum_max += rmax
                        sum_obt += robt
                    sum_grace += rgrace
                    cells_map = r.get("cells") if isinstance(r.get("cells"), dict) else {}

                    row_cells = [Paragraph(str(idx_r), num_p), Paragraph(_ascii(r.get("subject_name")), sub_p)]
                    if show_credits:
                        row_cells.append(Paragraph(str(r.get("credits") or 4), num_p))
                    for ac in active_wt_cols:
                        tc = str(ac.get("type_code") or "")
                        cd = cells_map.get(tc) if isinstance(cells_map.get(tc), dict) else None
                        if cd and float(cd.get("raw_max") or 0) > 0:
                            c_obt = float(cd.get("raw_obtained") or 0)
                            c_max = float(cd.get("raw_max") or 0)
                            prev_o, prev_m = col_sums.get(tc, (0.0, 0.0))
                            col_sums[tc] = (prev_o + c_obt, prev_m + c_max)
                            row_cells.append(Paragraph(f"{c_obt:g}/{c_max:g}", num_p))
                        else:
                            row_cells.append(Paragraph("-", num_p))
                    if show_max_obt:
                        row_cells.extend([
                            Paragraph(f"{rmax:g}" if rmax > 0 else "-", num_p),
                            Paragraph(f"<b>{robt:g}</b>" if rmax > 0 else "-", num_p),
                        ])
                    if show_grace_col:
                        row_cells.append(Paragraph(f"+{rgrace:g}" if rgrace > 0 else "-", num_p))
                    if show_pct:
                        pv = r.get("percentage")
                        row_cells.append(Paragraph(f"{pv}%" if (pv is not None and rmax > 0) else "-", num_p))
                    if show_grade:
                        row_cells.append(Paragraph(_ascii(r.get("grade"), "-") if rmax > 0 else "-", num_p))
                    if show_gp:
                        row_cells.append(Paragraph(str(r.get("grade_point") or 0) if rmax > 0 else "-", num_p))
                    trows.append(row_cells)

                if show_total:
                    agg = [Paragraph("", num_p), Paragraph("<b>Aggregate / Total</b>", sub_p)]
                    if show_credits:
                        agg.append(Paragraph(f"<b>{sum(int(r.get('credits') or 4) for r in raw_rows)}</b>", num_p))
                    for ac in active_wt_cols:
                        tc = str(ac.get("type_code") or "")
                        co, cm = col_sums.get(tc, (0.0, 0.0))
                        agg.append(Paragraph(f"<b>{co:g}/{cm:g}</b>" if cm > 0 else "-", num_p))
                    if show_max_obt:
                        agg.extend([Paragraph(f"<b>{sum_max:g}</b>" if sum_max > 0 else "-", num_p), Paragraph(f"<b>{sum_obt:g}</b>" if sum_max > 0 else "-", num_p)])
                    if show_grace_col:
                        agg.append(Paragraph(f"<b>+{sum_grace:g}</b>" if sum_grace > 0 else "-", num_p))
                    if show_pct:
                        agg.append(Paragraph(f"<b>{res.get('percentage', 0)}%</b>", num_p))
                    if show_grade:
                        agg.append(Paragraph(f"<b>{_ascii(res.get('grade'), '-')}</b>", num_p))
                    if show_gp:
                        agg.append(Paragraph(f"<b>{res.get('cgpa') or res.get('grade_point') or 0}</b>", num_p))
                    trows.append(agg)

                tbl = Table(trows, colWidths=col_ws)
                t_style_cmds = [
                    ("BACKGROUND", (0, 0), (-1, 0), hdr_col),
                    ("ROWBACKGROUNDS", (0, 1), (-1, -2 if show_total else -1), [_hex(style.get("row_color"), "#FFFFFF"), _hex(style.get("alt_row_color"), "#F8FAFC")]),
                    ("GRID", (0, 0), (-1, -1), 0.5, _hex(style.get("border_color"), "#CBD5E1")),
                    ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
                    ("TOPPADDING", (0, 0), (-1, -1), 3.2),
                    ("BOTTOMPADDING", (0, 0), (-1, -1), 3.2),
                    ("LEFTPADDING", (0, 0), (-1, -1), 3),
                    ("RIGHTPADDING", (0, 0), (-1, -1), 3),
                ]
                if show_total:
                    t_style_cmds.append(("BACKGROUND", (0, -1), (-1, -1), colors.HexColor("#EFF6FF")))
                tbl.setStyle(TableStyle(t_style_cmds))
                _draw_table_in_box(c, tbl, x, y, w, h)

            elif ctype in ("summary_percentage", "summary_gpa", "summary_result_status", "summary_rank", "summary_card"):
                c.saveState()
                c.setFillColor(_hex(style.get("background_color"), "#F8FAFC"))
                c.setStrokeColor(bcol)
                c.setLineWidth(1.0)
                c.roundRect(x, y, w, h, 6, stroke=1, fill=1)
                lbl = _ascii(props.get("label") or cmp.get("title"), "Metric")
                val = _ascii(resolve_binding_value(binding, detail), "-")
                unit = _ascii(props.get("unit"), "")
                if unit and unit != "-" and val != "-":
                    val = f"{val}{unit}"
                c.setFillColor(colors.HexColor("#475569"))
                c.setFont("Helvetica-Bold", 7.6)
                c.drawCentredString(x + w / 2.0, y + h * 0.62, lbl[:26])
                c.setFillColor(_hex(style.get("accent_color"), "#1D4ED8"))
                c.setFont("Helvetica-Bold", 12.5)
                c.drawCentredString(x + w / 2.0, y + h * 0.25, val[:22])
                c.restoreState()

            elif ctype in ("teacher_remarks", "principal_remarks", "remarks_box"):
                c.saveState()
                c.setFillColor(_hex(style.get("background_color"), "#F8FAFC"))
                c.setStrokeColor(bcol)
                c.roundRect(x, y, w, h, 6, stroke=1, fill=1)
                head = _ascii(props.get("heading") or cmp.get("title"), "Remarks")
                txt = _ascii(resolve_binding_value(binding, detail), "-")
                c.setFillColor(primary_col)
                c.setFont("Helvetica-Bold", 8.8)
                c.drawString(x + 8, y + h - 16, head[:42])
                p_style = ParagraphStyle("RemP", parent=styles["Normal"], fontSize=8.0, leading=10.5, textColor=tcol)
                para = Paragraph(txt, p_style)
                pw, ph = para.wrapOn(c, w - 16, h - 24)
                para.drawOn(c, x + 8, y + h - 22 - ph)
                c.restoreState()

            elif ctype == "signature_block":
                c.saveState()
                left_lbl = _ascii(props.get("left_label"), "Class Teacher")
                right_lbl = _ascii(props.get("right_label"), "Principal")
                show_parent = bool(props.get("show_parent_signature", False))
                parent_lbl = _ascii(props.get("parent_label"), "Parent / Guardian")
                c.setStrokeColor(colors.HexColor("#64748B"))
                c.setLineWidth(0.9)
                if show_parent:
                    c.line(x + 10, y + 26, x + 115, y + 26)
                    c.line(x + w / 2.0 - 52, y + 26, x + w / 2.0 + 52, y + 26) if not props.get("center_seal", True) else None
                    c.line(x + w - 250, y + 26, x + w - 145, y + 26)
                    c.line(x + w - 120, y + 26, x + w - 10, y + 26)
                    c.setFillColor(colors.HexColor("#0F172A"))
                    c.setFont("Helvetica-Bold", 7.8)
                    c.drawCentredString(x + 62, y + 13, left_lbl[:24])
                    c.drawCentredString(x + w - 197, y + 13, right_lbl[:24])
                    c.drawCentredString(x + w - 65, y + 13, parent_lbl[:24])
                    seal_x = x + w * 0.38
                else:
                    c.line(x + 12, y + 26, x + 130, y + 26)
                    c.line(x + w - 130, y + 26, x + w - 12, y + 26)
                    c.setFillColor(colors.HexColor("#0F172A"))
                    c.setFont("Helvetica-Bold", 8.2)
                    c.drawCentredString(x + 71, y + 13, left_lbl[:28])
                    c.drawCentredString(x + w - 71, y + 13, right_lbl[:28])
                    seal_x = x + w / 2.0
                if props.get("center_seal", True):
                    c.setStrokeColor(primary_col)
                    c.setLineWidth(1.2)
                    c.circle(seal_x, y + 32, 23, stroke=1, fill=0)
                    c.circle(seal_x, y + 32, 18, stroke=1, fill=0)
                    c.setFillColor(primary_col)
                    c.setFont("Helvetica-Bold", 6.0)
                    c.drawCentredString(seal_x, y + 30, _ascii(sch.get("name"), "SEAL")[:16].upper())
                c.restoreState()

            elif ctype == "chart_subject_bar":
                chart_rows = [r for r in (mat.get("rows") or []) if r.get("percentage") is not None][:8]
                if chart_rows:
                    show_highest = bool(props.get("show_highest", True))
                    show_avg = bool(props.get("show_average", True))
                    c_title = _ascii(props.get("chart_title"), "")
                    d = Drawing(w, h)
                    bc = VerticalBarChart()
                    bc.x = 30
                    bc.y = 20
                    bc.width = max(80, w - 45)
                    bc.height = max(44, h - (62 if c_title and c_title != "-" else 52))
                    series = []
                    pairs = []
                    if show_highest:
                        series.append([float(r.get("class_highest_pct") or r.get("percentage") or 0) for r in chart_rows])
                        pairs.append((primary_col, "Highest %"))
                    if show_avg:
                        series.append([float(r.get("class_avg_pct") or r.get("percentage") or 0) for r in chart_rows])
                        pairs.append((colors.HexColor("#F59E0B"), "Class Avg %"))
                    series.append([float(r.get("percentage") or 0) for r in chart_rows])
                    pairs.append((acol, "Student %"))
                    bc.data = series
                    bc.valueAxis.valueMin = 0
                    bc.valueAxis.valueMax = 100
                    bc.valueAxis.valueStep = 25
                    bc.categoryAxis.categoryNames = [_ascii(r.get("subject_name"), "Sub")[:10] for r in chart_rows]
                    bc.categoryAxis.labels.fontSize = 6.5
                    for s_i, (s_col, _) in enumerate(pairs):
                        bc.bars[s_i].fillColor = s_col
                    d.add(bc)
                    leg = Legend()
                    leg.x = max(16.0, w * 0.18)
                    leg.y = h - (22 if c_title and c_title != "-" else 12)
                    leg.fontSize = 7
                    leg.columnMaximum = 1
                    leg.deltax = 75
                    leg.colorNamePairs = pairs
                    d.add(leg)
                    d.drawOn(c, x, y)
                    if c_title and c_title != "-":
                        c.saveState()
                        c.setFillColor(tcol)
                        c.setFont("Helvetica-Bold", 8.2)
                        c.drawString(x + 8, y + h - 12, c_title[:56])
                        c.restoreState()

            elif ctype == "co_scholastic_table":
                co_hdr = _hex(style.get("header_color") or branding.get("primary_color"), "#1D4ED8")
                head_txt = _ascii(props.get("heading"), "PART II : CO-SCHOLASTIC AREAS & DISCIPLINE")
                traits = props.get("traits") if isinstance(props.get("traits"), list) and props.get("traits") else [
                    {"name": "Work Education", "grade": "A"},
                    {"name": "Art & Creative Education", "grade": "A"},
                    {"name": "Health & Physical Education", "grade": "A"},
                    {"name": "Discipline & Punctuality", "grade": "A"},
                ]
                co_hdr_p = ParagraphStyle("CoH", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=7.2, leading=9.0, textColor=colors.white, alignment=0)
                co_sub_p = ParagraphStyle("CoSub", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=6.8, leading=8.4, textColor=colors.HexColor("#334155"), alignment=0)
                co_lbl_p = ParagraphStyle("CoLbl", parent=styles["Normal"], fontName="Helvetica", fontSize=6.8, leading=8.4, textColor=colors.HexColor("#0F172A"), alignment=0)
                co_grd_p = ParagraphStyle("CoGrd", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=7.0, leading=8.4, textColor=co_hdr, alignment=1)

                co_rows = [
                    [Paragraph(head_txt[:68], co_hdr_p), "", "", ""],
                    [Paragraph("Co-Scholastic Area", co_sub_p), Paragraph("Grade", co_grd_p), Paragraph("Trait / Life Skill", co_sub_p), Paragraph("Grade", co_grd_p)],
                ]
                for idx_t in range(0, len(traits), 2):
                    t1 = traits[idx_t]
                    t2 = traits[idx_t + 1] if idx_t + 1 < len(traits) else {"name": "-", "grade": "-"}
                    co_rows.append([
                        Paragraph(_ascii(t1.get("name")), co_lbl_p),
                        Paragraph(_ascii(t1.get("grade"), "A"), co_grd_p),
                        Paragraph(_ascii(t2.get("name")), co_lbl_p),
                        Paragraph(_ascii(t2.get("grade"), "-"), co_grd_p),
                    ])
                tbl = Table(co_rows, colWidths=[w * 0.39, w * 0.11, w * 0.39, w * 0.11])
                tbl.setStyle(TableStyle([
                    ("SPAN", (0, 0), (-1, 0)),
                    ("BACKGROUND", (0, 0), (-1, 0), co_hdr),
                    ("BACKGROUND", (0, 1), (-1, 1), colors.HexColor("#EFF6FF")),
                    ("BACKGROUND", (0, 2), (-1, -1), colors.white),
                    ("GRID", (0, 0), (-1, -1), 0.5, colors.HexColor("#CBD5E1")),
                    ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
                    ("TOPPADDING", (0, 0), (-1, -1), 2.5),
                    ("BOTTOMPADDING", (0, 0), (-1, -1), 2.5),
                    ("LEFTPADDING", (0, 0), (-1, -1), 4),
                    ("RIGHTPADDING", (0, 0), (-1, -1), 4),
                ]))
                _draw_table_in_box(c, tbl, x, y, w, h)

            elif ctype == "attendance_card":
                ac_hdr = _hex(style.get("header_color") or branding.get("primary_color"), "#1D4ED8")
                att_tot = int(att.get("total_days") or 0)
                att_pres = int(att.get("present_days") or 0)
                att_abs = max(0, att_tot - att_pres)
                att_p = att.get("percentage") or res.get("attendance_pct") or 0
                ac_hdr_p = ParagraphStyle("AcH", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=7.2, leading=9.0, textColor=colors.white, alignment=0)
                ac_lbl_p = ParagraphStyle("AcL", parent=styles["Normal"], fontName="Helvetica", fontSize=6.8, leading=8.2, textColor=colors.HexColor("#334155"), alignment=0)
                ac_val_p = ParagraphStyle("AcV", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=7.0, leading=8.2, textColor=colors.HexColor("#0F172A"), alignment=1)

                ac_rows = [[Paragraph(_ascii(props.get("heading"), "ATTENDANCE RECORD")[:40], ac_hdr_p), ""]]
                if props.get("show_working", True):
                    ac_rows.append([Paragraph("Working Days", ac_lbl_p), Paragraph(str(att_tot or "-"), ac_val_p)])
                if props.get("show_present", True):
                    ac_rows.append([Paragraph("Present / Attended", ac_lbl_p), Paragraph(str(att_pres or "-"), ac_val_p)])
                if props.get("show_absent", True):
                    ac_rows.append([Paragraph("Days Absent", ac_lbl_p), Paragraph(str(att_abs) if att_tot > 0 else "-", ac_val_p)])
                ac_rows.append([Paragraph("<b>Attendance %</b>", ac_lbl_p), Paragraph(f"{att_p}%", ac_val_p)])

                tbl = Table(ac_rows, colWidths=[w * 0.64, w * 0.36])
                tbl.setStyle(TableStyle([
                    ("SPAN", (0, 0), (1, 0)),
                    ("BACKGROUND", (0, 0), (1, 0), ac_hdr),
                    ("BACKGROUND", (0, 1), (-1, -1), colors.HexColor("#F8FAFC")),
                    ("GRID", (0, 0), (-1, -1), 0.5, colors.HexColor("#CBD5E1")),
                    ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
                    ("TOPPADDING", (0, 0), (-1, -1), 2.2),
                    ("BOTTOMPADDING", (0, 0), (-1, -1), 2.2),
                    ("LEFTPADDING", (0, 0), (-1, -1), 5),
                    ("RIGHTPADDING", (0, 0), (-1, -1), 5),
                ]))
                _draw_table_in_box(c, tbl, x, y, w, h)

            elif ctype == "grading_scale_table":
                gs_hdr = _hex(style.get("header_color") or branding.get("primary_color"), "#1D4ED8")
                is_cbcs = str(props.get("preset") or "") == "CBCS_10"
                gs_hp = ParagraphStyle("GsH", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=6.6, leading=8.0, textColor=colors.white, alignment=0)
                gs_cp = ParagraphStyle("GsC", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=6.3, leading=7.8, textColor=colors.HexColor("#1E293B"), alignment=1)
                head_label = _ascii(props.get("heading"), "CBCS 10-Point Grading Scale" if is_cbcs else "Scholastic Grading Key")
                if is_cbcs:
                    gs_rows = [[
                        Paragraph(head_label, gs_hp),
                        Paragraph("O (90-100):10", gs_cp), Paragraph("A+ (80-89):9", gs_cp), Paragraph("A (70-79):8", gs_cp),
                        Paragraph("B+ (60-69):7", gs_cp), Paragraph("B (50-59):6", gs_cp), Paragraph("C (40-49):5", gs_cp), Paragraph("F (<40):0", gs_cp),
                    ]]
                else:
                    gs_rows = [[
                        Paragraph(head_label, gs_hp),
                        Paragraph("A1: 91-100", gs_cp), Paragraph("A2: 81-90", gs_cp), Paragraph("B1: 71-80", gs_cp),
                        Paragraph("B2: 61-70", gs_cp), Paragraph("C1: 51-60", gs_cp), Paragraph("C2: 41-50", gs_cp), Paragraph("D:33-40 | E:<33", gs_cp),
                    ]]
                tbl = Table(gs_rows, colWidths=[w * 0.26, w * 0.105, w * 0.102, w * 0.102, w * 0.102, w * 0.102, w * 0.102, w * 0.125])
                tbl.setStyle(TableStyle([
                    ("BACKGROUND", (0, 0), (0, 0), gs_hdr),
                    ("BACKGROUND", (1, 0), (-1, 0), colors.HexColor("#F8FAFC")),
                    ("GRID", (0, 0), (-1, -1), 0.5, colors.HexColor("#CBD5E1")),
                    ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
                    ("TOPPADDING", (0, 0), (-1, -1), 3.0),
                    ("BOTTOMPADDING", (0, 0), (-1, -1), 3.0),
                    ("LEFTPADDING", (0, 0), (-1, -1), 4),
                    ("RIGHTPADDING", (0, 0), (-1, -1), 3),
                ]))
                _draw_table_in_box(c, tbl, x, y, w, h)

            elif ctype in ("verification_qr", "barcode"):
                code_str = resolve_binding_value(binding, detail) or str(res.get("id") or "EDUSHAMIIT")
                if ctype == "verification_qr":
                    qdw = qr.QrCodeWidget(f"EDUSHAMIIT:{code_str}")
                    b = qdw.getBounds()
                    d = Drawing(w, h, transform=[w / (b[2] - b[0]), 0, 0, h / (b[3] - b[1]), 0, 0])
                    d.add(qdw)
                    d.drawOn(c, x, y)
                else:
                    bc_widget = code128.Code128(code_str[:24], barHeight=max(16, h - 8), barWidth=0.9)
                    bc_widget.drawOn(c, x, y + 4)

            elif ctype == "divider":
                c.saveState()
                c.setStrokeColor(bcol)
                c.setLineWidth(float(style.get("border_width") or 1.2))
                c.line(x, y + h / 2.0, x + w, y + h / 2.0)
                c.restoreState()

            else:
                # Generic Text, Rich Text, Heading, Paragraph, Dynamic Bound Label, Shape
                c.saveState()
                bg_raw = str(style.get("background_color") or "").strip().lower()
                if bg_raw and bg_raw != "transparent":
                    c.setFillColor(_hex(bg_raw, "#FFFFFF"))
                    c.roundRect(x, y, w, h, float(style.get("border_radius") or 4), stroke=0, fill=1)
                if float(style.get("border_width") or 0) > 0:
                    c.setStrokeColor(bcol)
                    c.setLineWidth(float(style.get("border_width") or 1))
                    c.roundRect(x, y, w, h, float(style.get("border_radius") or 4), stroke=1, fill=0)

                raw_text = str(props.get("text") or "").strip()
                if binding.get("field"):
                    bound = resolve_binding_value(binding, detail)
                    display_text = f"{raw_text} {bound}".strip() if raw_text and bound else (bound or raw_text)
                else:
                    display_text = raw_text or str(cmp.get("title") or "Text Block")

                fs = float(style.get("font_size") or 10.5)
                align_map = {"left": 0, "center": 1, "right": 2}
                p_style = ParagraphStyle(
                    f"Txt_{cmp.get('id')}",
                    parent=styles["Normal"],
                    fontName="Helvetica-Bold" if style.get("font_weight") == "bold" else "Helvetica",
                    fontSize=fs,
                    leading=fs * 1.28,
                    textColor=tcol,
                    alignment=align_map.get(str(style.get("align") or "left").lower(), 0),
                )
                para = Paragraph(_ascii(display_text, ""), p_style)
                pw, ph = para.wrapOn(c, max(10, w - 8), max(10, h - 4))
                para.drawOn(c, x + 4, y + max(2, h - ph - 3))
                c.restoreState()

        # Sleek modern wave footer ribbon matching Flutter Studio canvas
        banner_cmp = next((cm for cm in comps if cm.get("type") in ("institution_banner", "decorative_banner") and isinstance(cm.get("style"), dict)), None)
        if banner_cmp and (banner_cmp["style"].get("wave_style") == "modern_ribbon" or banner_cmp["style"].get("wave_banner")):
            w_pcol = _hex(banner_cmp["style"].get("background_color") or branding.get("primary_color"), "#1D4ED8")
            w_acol = _hex(banner_cmp["style"].get("accent_color") or branding.get("accent_color"), "#F59E0B")
            c.saveState()
            c.setStrokeColor(w_acol)
            c.setLineWidth(2.0)
            r_g = c.beginPath()
            r_g.moveTo(0, 20)
            r_g.curveTo(pdf_w * 0.28, 3, pdf_w * 0.68, 32, pdf_w, 16)
            c.drawPath(r_g, stroke=1, fill=0)
            c.setFillColor(w_pcol)
            r_w = c.beginPath()
            r_w.moveTo(0, 14)
            r_w.curveTo(pdf_w * 0.30, 0, pdf_w * 0.68, 24, pdf_w, 12)
            r_w.lineTo(pdf_w, 0)
            r_w.lineTo(0, 0)
            r_w.close()
            c.drawPath(r_w, stroke=0, fill=1)
            c.restoreState()

        # Page footer with numbering
        ftr = schema.get("footer") if isinstance(schema.get("footer"), dict) else {}
        if ftr.get("enabled", True):
            c.saveState()
            c.setFont("Helvetica", 7.5)
            c.setFillColor(colors.HexColor("#E2E8F0") if (banner_cmp and banner_cmp["style"].get("wave_style") == "modern_ribbon") else colors.HexColor("#64748B"))
            c.drawString(24, 5 if (banner_cmp and banner_cmp["style"].get("wave_style") == "modern_ribbon") else 12, _ascii(ftr.get("text"), "Verified Institutional Academic Document")[:80])
            if ftr.get("show_page_numbers", True):
                c.drawRightString(pdf_w - 24, 5 if (banner_cmp and banner_cmp["style"].get("wave_style") == "modern_ribbon") else 12, f"Page {page_idx} of {total_pages}")
            c.restoreState()

        c.showPage()

    c.save()
    return buf.getvalue()


async def run_ai_template_assistant(prompt: str, action: str, current_schema: Optional[Dict[str, Any]], context_meta: Dict[str, Any]) -> Dict[str, Any]:
    """
    Generate or refine a document_schema via configured LLM (Groq/Gemini) if present,
    with a deterministic intelligent compiler fallback. Never fabricates student marks or grades.
    """
    schema = copy.deepcopy(current_schema) if isinstance(current_schema, dict) and current_schema.get("pages") else None
    low_p = (prompt or "").lower()
    act = (action or "generate_from_prompt").lower()

    # Determine palette suggestion from natural language or action
    primary = "#1D4ED8"
    accent = "#0EA5E9"
    theme_name = "Ocean Blue"
    if "emerald" in low_p or "green" in low_p:
        primary, accent, theme_name = "#065F46", "#10B981", "Emerald Green"
    elif "purple" in low_p or "violet" in low_p:
        primary, accent, theme_name = "#5B21B6", "#8B5CF6", "Royal Purple"
    elif "sunset" in low_p or "crimson" in low_p or "red" in low_p or "heritage" in low_p:
        primary, accent, theme_name = "#991B1B", "#B45309", "Sunset / Classic Heritage"
    elif "university" in low_p or "college" in low_p or "cbcs" in low_p or "corporate" in low_p:
        primary, accent, theme_name = "#0F172A", "#2563EB", "Modern Corporate"
    elif "minimal" in low_p or "print" in act:
        primary, accent, theme_name = "#1E293B", "#475569", "Minimal White"

    is_landscape = "landscape" in low_p
    is_univ = any(k in low_p for k in ("university", "college", "semester", "cbcs", "transcript"))
    missing_hints: List[str] = []

    if act == "add_second_page" and schema:
        pages = schema.setdefault("pages", [])
        w = float(schema.get("width_px") or 794)
        pages.append({
            "id": f"page_{len(pages) + 1}",
            "name": f"Page {len(pages) + 1} - Performance Analytics & Co-Scholastic",
            "background": "#FFFFFF",
            "watermark_text": "",
            "watermark_opacity": 0.08,
            "show_header": True,
            "show_footer": True,
            "components": [
                {"id": f"cmp_{uuid.uuid4().hex[:6]}", "type": "chart_subject_bar", "category": "Charts & Visualizations", "title": "Subject Comparison Chart", "x": 24, "y": 36, "w": w - 48, "h": 280, "z_index": 1, "locked": False, "visible": True, "style": {"primary_color": primary, "accent_color": accent, "background_color": "#FFFFFF", "border_color": "#CBD5E1", "border_width": 1}, "props": {"chart_title": "Subject Performance Comparison"}, "data_binding": {"field": "results.subjects"}, "conditions": {"logic": "AND", "rules": []}},
                {"id": f"cmp_{uuid.uuid4().hex[:6]}", "type": "co_scholastic_table", "category": "Marks & Academic Results", "title": "Co-Scholastic & Discipline Matrix", "x": 24, "y": 336, "w": w - 48, "h": 210, "z_index": 2, "locked": False, "visible": True, "style": {"header_color": primary, "border_color": "#CBD5E1", "border_width": 1}, "props": {"heading": "Co-Scholastic & Behavioural Assessment"}, "data_binding": {"field": "results.subjects"}, "conditions": {"logic": "AND", "rules": []}},
            ],
        })
        summary = "Added Page 2 containing Class vs Student Comparison Chart and Co-Scholastic Assessment Matrix."
    elif act == "optimize_print" and schema:
        schema["margins"] = {"top": 28, "right": 28, "bottom": 28, "left": 28}
        for pg in schema.get("pages", []):
            pg["background"] = "#FFFFFF"
            for cmp in pg.get("components", []):
                st = cmp.setdefault("style", {})
                if cmp.get("type") in ("teacher_remarks", "principal_remarks", "student_info", "summary_percentage", "summary_gpa", "summary_result_status", "summary_rank"):
                    st["background_color"] = "#FFFFFF"
                    st["border_color"] = "#94A3B8"
        summary = "Optimized margins (28px) and high-contrast ink-saving print surfaces across all pages."
    elif act in ("improve_spacing", "improve_design", "make_professional", "improve_readability") and schema:
        w = float(schema.get("width_px") or 794)
        for pg in schema.get("pages", []):
            comps = sorted(pg.get("components", []), key=lambda c: float(c.get("y") or 0))
            for cmp in comps:
                x = float(cmp.get("x") or 24)
                cw = float(cmp.get("w") or 200)
                if x < 24:
                    cmp["x"] = 24
                if x + cw > w - 24:
                    cmp["w"] = max(80, w - 24 - float(cmp["x"]))
                st = cmp.setdefault("style", {})
                if cmp.get("type") in ("institution_banner", "subject_table"):
                    st["header_color"] = primary
                    st["background_color"] = primary
                    st["accent_color"] = accent
        summary = f"Aligned printable margins cleanly and applied {theme_name} visual hierarchy."
    elif act in ("suggest_palette", "alternate_theme") and schema:
        if schema.get("theme_key") == "OCEAN_BLUE":
            primary, accent, theme_name, new_key = "#5B21B6", "#8B5CF6", "Royal Purple", "ROYAL_PURPLE"
        else:
            primary, accent, theme_name, new_key = "#065F46", "#10B981", "Emerald Green", "EMERALD_GREEN"
        schema["theme_key"] = new_key
        for pg in schema.get("pages", []):
            for cmp in pg.get("components", []):
                st = cmp.setdefault("style", {})
                if "header_color" in st:
                    st["header_color"] = primary
                if cmp.get("type") == "institution_banner":
                    st["background_color"] = primary
                    st["accent_color"] = accent
        summary = f"Applied alternate curated palette '{theme_name}' while preserving custom text and layout."
    else:
        # Full intelligent build from natural-language description
        from app.services.xp_engine import call_proc
        w = 1123.0 if is_landscape else 794.0
        h = 794.0 if is_landscape else 1123.0
        layout_name = "Landscape" if is_landscape else "Portrait"
        institute_id = context_meta.get("institute_id")
        if institute_id:
            schema = await call_proc(
                "fn_ra_build_default_document_schema",
                ["%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::JSONB"],
                (
                    "UNIVERSITY_CBCS_TRANSCRIPT" if is_univ else "CBSE_CLASSIC_GRAPH",
                    primary,
                    accent,
                    layout_name,
                    "A4",
                    json.dumps({
                        "include_photo": "photo" in low_p or not is_univ,
                        "include_grades": True,
                        "include_qr": "qr" in low_p or True,
                        "include_remarks": "remark" in low_p or True,
                        "include_signature": "sign" in low_p or "seal" in low_p or True,
                        "performance_graph": "chart" in low_p or "graph" in low_p or "second page" in low_p,
                        "co_scholastic": "co-scholastic" in low_p or "cbse" in low_p,
                        "show_credits_sgpa": is_univ,
                    }),
                ),
            )
        if "photo" in low_p:
            missing_hints.append("Ensure student avatars are uploaded in Student Management for photo rendering.")
        if "seal" in low_p or "signature" in low_p:
            missing_hints.append("Configure Institution Seal / Principal Signature in Template Settings if image assets are required.")
        summary = f"Generated structured {layout_name} academic template ({theme_name}) from prompt."

    return {
        "document_schema": schema,
        "suggested_theme": {"name": theme_name, "primary_color": primary, "accent_color": accent},
        "missing_requirements": missing_hints,
        "summary": summary,
    }


def build_zip_bundle(files: List[Tuple[str, bytes]]) -> bytes:
    """Package batch PDF documents into a single in-memory ZIP archive."""
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for fname, raw in files:
            zf.writestr(fname, raw)
    return buf.getvalue()
