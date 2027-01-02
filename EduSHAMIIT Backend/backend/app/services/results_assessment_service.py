"""
Results & Assessment Enterprise Service Layer
Executes PostgreSQL Stored Procedures (Migrations 605-608) via call_proc
and provides PDF (ReportLab) & Excel (OpenPyXL) generation + bulk CSV/XLSX mark import.
"""
from __future__ import annotations

import csv
import io
from datetime import datetime
from typing import Any, Dict, List, Optional, Tuple

from reportlab.graphics.charts.barcharts import VerticalBarChart
from reportlab.graphics.charts.legends import Legend
from reportlab.graphics.shapes import Drawing, String
from reportlab.lib import colors
from reportlab.lib.pagesizes import A4, landscape
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.platypus import HRFlowable, Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle

from app.services.xp_engine import call_proc, serialize_val  # reuse central pooled proc caller


async def ra_proc(proc_name: str, arg_casts: List[str], params: tuple) -> Any:
    """Execute Results & Assessment stored procedure and serialize output."""
    res = await call_proc(proc_name, arg_casts, params)
    return serialize_val(res)


async def check_ra_permission(institute_id: str, role: str, module: str, action: str) -> bool:
    """Enforce role permission via fn_ra_has_permission."""
    res = await call_proc(
        "fn_ra_has_permission",
        ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT"],
        (institute_id, role or "", module, action),
    )
    return bool(res)


def _ascii_safe(val: Any, fallback: str = "-") -> str:
    """Normalize display strings for standard Helvetica PDF fonts (strip non-Latin-1 dashes cleanly)."""
    s = str(val if val is not None else fallback).strip()
    if not s:
        return fallback
    return s.replace("\u2014", "-").replace("\u2013", "-").replace("\u2022", "|")


def _safe_hex_color(raw: Any, default_hex: str) -> colors.Color:
    """Resolve safe ReportLab HexColor from branding JSONB config."""
    try:
        val = str(raw or "").strip()
        if val.startswith("#") and len(val) in (4, 7):
            return colors.HexColor(val)
    except Exception:
        pass
    return colors.HexColor(default_hex)


def _draw_page_chrome(border_style: str, primary_color: colors.Color, accent_color: colors.Color, watermark_text: str):
    """Return canvas callback rendering heritage double frames or seal watermarks."""
    def _on_page(canvas, doc):
        canvas.saveState()
        w, h = doc.pagesize
        if border_style == "double_frame":
            canvas.setStrokeColor(primary_color)
            canvas.setLineWidth(2.0)
            canvas.rect(14, 14, w - 28, h - 28)
            canvas.setStrokeColor(accent_color)
            canvas.setLineWidth(0.8)
            canvas.rect(18, 18, w - 36, h - 36)
        elif border_style in ("classic_grid", "solid_accent", "transcript_ledger"):
            canvas.setStrokeColor(primary_color)
            canvas.setLineWidth(1.0)
            canvas.rect(16, 16, w - 32, h - 32)
        if watermark_text:
            canvas.setFillColor(colors.Color(0.82, 0.84, 0.88, alpha=0.22))
            canvas.setFont("Helvetica-Bold", 34)
            canvas.translate(w / 2.0, h / 2.0)
            canvas.rotate(32)
            canvas.drawCentredString(0, 0, watermark_text[:28])
        canvas.restoreState()
    return _on_page


def _build_subject_comparison_chart(matrix_rows: List[Dict[str, Any]], width: float, primary_col: colors.Color, accent_col: colors.Color) -> Optional[Drawing]:
    """Build Highest / Class Avg / Obtained percentage vertical bar chart matching CBSE visual reports."""
    chart_rows = [r for r in matrix_rows if r.get("percentage") is not None]
    if not chart_rows:
        return None
    chart_rows = chart_rows[:10]
    labels = [_ascii_safe(r.get("subject_name"), "Sub")[:11] for r in chart_rows]
    highest_vals = [float(r.get("class_highest_pct") or r.get("percentage") or 0) for r in chart_rows]
    avg_vals = [float(r.get("class_avg_pct") or r.get("percentage") or 0) for r in chart_rows]
    stu_vals = [float(r.get("percentage") or 0) for r in chart_rows]

    drawing = Drawing(width, 138)
    bc = VerticalBarChart()
    bc.x = 34
    bc.y = 26
    bc.width = max(180, width - 52)
    bc.height = 88
    bc.data = [highest_vals, avg_vals, stu_vals]
    bc.valueAxis.valueMin = 0
    bc.valueAxis.valueMax = 100
    bc.valueAxis.valueStep = 25
    bc.valueAxis.labels.fontSize = 6.5
    bc.categoryAxis.categoryNames = labels
    bc.categoryAxis.labels.fontSize = 6.5
    bc.categoryAxis.labels.boxAnchor = "n"
    bc.groupSpacing = 8
    bc.barSpacing = 1.5
    bc.bars[0].fillColor = primary_col
    bc.bars[1].fillColor = colors.HexColor("#F59E0B")
    bc.bars[2].fillColor = accent_col
    drawing.add(bc)

    legend = Legend()
    legend.x = width * 0.28
    legend.y = 128
    legend.fontName = "Helvetica"
    legend.fontSize = 7
    legend.alignment = "right"
    legend.columnMaximum = 1
    legend.deltax = 80
    legend.colorNamePairs = [
        (primary_col, "Highest %"),
        (colors.HexColor("#F59E0B"), "Class Average %"),
        (accent_col, "Student Obtained %"),
    ]
    drawing.add(legend)
    return drawing


def generate_report_card_pdf(detail_payload: Dict[str, Any], template_override: Optional[Dict[str, Any]] = None) -> bytes:
    """
    Generate a template-driven A4 Academic Marksheet / Transcript PDF using ReportLab.
    Supports Institute (CBSE/Heritage/Trait Rubric), Analytical, Coaching & College/University CBCS Transcripts.
    Strictly hides 0% weightage columns and XP values; dynamically displays cumulative Grace column only when grace > 0.
    """
    res = detail_payload.get("result") or {}
    institute = detail_payload.get("institute") or {}
    versions = detail_payload.get("versions") or []
    matrix = detail_payload.get("marksheet_matrix") or {}
    attendance = detail_payload.get("attendance") or {}
    tpl = template_override or detail_payload.get("active_template") or {}
    branding = tpl.get("branding_config") if isinstance(tpl.get("branding_config"), dict) else {}
    content_opts = tpl.get("content_options") if isinstance(tpl.get("content_options"), dict) else {}
    calc_snap = res.get("calculation_config_snapshot") if isinstance(res.get("calculation_config_snapshot"), dict) else {}

    style_key = str(branding.get("style_key") or tpl.get("template_code") or "CBSE_CLASSIC_GRAPH").upper()
    is_higher_ed = style_key == "UNIVERSITY_CBCS_TRANSCRIPT"
    primary_col = _safe_hex_color(branding.get("primary_color"), "#1E3A8A")
    accent_col = _safe_hex_color(branding.get("accent_color"), "#10B981")
    border_style = str(branding.get("border_style") or "classic_grid")

    raw_cols = matrix.get("columns") or []
    matrix_cols = [c for c in raw_cols if float(c.get("weightage_pct") or 0) > 0]
    matrix_rows = matrix.get("rows") or []
    subjects = res.get("subject_breakdown") or []

    # Cumulative Grace check: only render Grace column when student received > 0 grace across any subject
    has_grace = bool(matrix.get("has_grace")) or any(float(r.get("grace_marks") or 0) > 0 for r in matrix_rows)
    total_grace = float(matrix.get("total_grace_marks") or sum(float(r.get("grace_marks") or 0) for r in matrix_rows))
    show_credits = bool(content_opts.get("show_credits_sgpa")) or is_higher_ed
    show_graph = bool(calc_snap.get("show_graphical_analysis", content_opts.get("performance_graph", False)))
    show_co_scholastic = bool(calc_snap.get("show_co_scholastic", content_opts.get("co_scholastic", False))) and not is_higher_ed
    show_attendance = bool(calc_snap.get("show_attendance", content_opts.get("include_attendance", True)))
    show_rank = bool(calc_snap.get("show_rank", content_opts.get("class_rank", True))) and not is_higher_ed

    use_matrix = bool(matrix_rows) and bool(matrix_cols)
    layout_pref = str(tpl.get("layout") or ("Landscape" if len(matrix_cols) >= 3 else "Portrait"))
    pagesize = landscape(A4) if (layout_pref == "Landscape" or (use_matrix and len(matrix_cols) >= 4)) else A4
    margin = 24

    buf = io.BytesIO()
    doc = SimpleDocTemplate(buf, pagesize=pagesize, leftMargin=margin, rightMargin=margin, topMargin=22, bottomMargin=22)
    styles = getSampleStyleSheet()

    title_style = ParagraphStyle("RaTitle", parent=styles["Heading1"], fontName="Helvetica-Bold", fontSize=16, textColor=primary_col, spaceAfter=2, alignment=1)
    addr_style = ParagraphStyle("RaAddr", parent=styles["Normal"], fontSize=8.2, textColor=colors.HexColor("#475569"), spaceAfter=3, alignment=1)
    banner_style = ParagraphStyle("RaBanner", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=9.6, textColor=accent_col, spaceAfter=5, alignment=1)
    subtitle_style = ParagraphStyle("RaSub", parent=styles["Normal"], fontSize=8.0, leading=10.5, textColor=colors.HexColor("#334155"), spaceAfter=4)
    section_style = ParagraphStyle("RaSec", parent=styles["Heading3"], fontName="Helvetica-Bold", fontSize=10.0, textColor=primary_col, spaceBefore=5, spaceAfter=4)
    cell_hdr_style = ParagraphStyle("RaCellHdr", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=7.2, leading=8.8, textColor=colors.white, alignment=1)
    cell_sub_style = ParagraphStyle("RaCellSub", parent=styles["Normal"], fontName="Helvetica-Bold", fontSize=7.8, leading=9.5, textColor=colors.HexColor("#0F172A"), alignment=0)
    cell_num_style = ParagraphStyle("RaCellNum", parent=styles["Normal"], fontName="Helvetica", fontSize=7.4, leading=9.2, textColor=colors.HexColor("#1E293B"), alignment=1)

    institute_name = _ascii_safe(institute.get("name"), "EduSHAMIIT Institution")
    institute_addr = _ascii_safe(institute.get("address"), "")
    institute_phone = _ascii_safe(institute.get("phone"), "")
    board_tag = _ascii_safe(institute.get("board"), "")
    contact_parts = [p for p in [institute_addr, institute_phone, f"Affiliation: {board_tag}" if board_tag and board_tag != "-" else ""] if p and p != "-"]
    contact_line = " | ".join(contact_parts)

    default_banner = "OFFICIAL SEMESTER GRADE TRANSCRIPT (CBCS)" if is_higher_ed else "ACADEMIC ASSESSMENT & PROGRESS REPORT"
    custom_title = _ascii_safe(matrix.get("result_title") or calc_snap.get("result_title"), default_banner)
    d_from = matrix.get("date_from") or calc_snap.get("date_from")
    d_to = matrix.get("date_to") or calc_snap.get("date_to")
    period_str = f" ({d_from} to {d_to})" if (d_from and d_to) else ""

    elements = [
        Paragraph(institute_name.upper(), title_style),
        *([Paragraph(contact_line, addr_style)] if contact_line else []),
        Paragraph(
            f"{custom_title.upper()}{period_str} | SESSION {res.get('academic_year', '2026-27')} | Revision v{res.get('current_version_no', 1)}",
            banner_style,
        ),
        HRFlowable(width="100%", thickness=1.8, color=primary_col),
        Spacer(1, 7),
    ]

    avail_w = pagesize[0] - (margin * 2)
    info_w = [avail_w * 0.17, avail_w * 0.33, avail_w * 0.18, avail_w * 0.32]
    rank_val = f"#{res.get('class_rank') or '-'} / #{res.get('section_rank') or '-'}" if show_rank else "Not Applicable"
    att_pct_val = attendance.get("percentage")
    att_days = int(attendance.get("total_days") or 0)
    att_pres = int(attendance.get("present_days") or 0)
    att_str = f"{att_pres}/{att_days} Days ({att_pct_val}%)" if att_days > 0 else (f"{att_pct_val}%" if att_pct_val is not None else "Recorded in Register")

    info_data = [
        ["Student Name", _ascii_safe(res.get("student_name")), "Enrollment / Adm No." if is_higher_ed else "Admission Number", _ascii_safe(res.get("admission_number"))],
        ["Programme / Class" if is_higher_ed else "Class & Section", f"{_ascii_safe(res.get('class_name'))} - {_ascii_safe(res.get('section_name'))}", "Academic Standing" if not show_rank else "Class / Section Rank", _ascii_safe(res.get("promotion_status"), "PROMOTED") if not show_rank else rank_val],
        ["Aggregate Score", f"{res.get('percentage', 0)}% ({_ascii_safe(res.get('grade'))} | {'SGPA' if is_higher_ed else 'CGPA'} {res.get('cgpa') or res.get('grade_point') or 0})", "Final Outcome", f"{_ascii_safe(res.get('result_status'))} ({'Published' if res.get('is_published') else 'Provisional'})"],
    ]
    if show_attendance:
        info_data.append(["Father's Name", _ascii_safe(res.get("father_name")), "Attendance", att_str])

    info_table = Table(info_data, colWidths=info_w)
    info_table.setStyle(
        TableStyle([
            ("BACKGROUND", (0, 0), (0, -1), colors.HexColor("#F1F5F9")),
            ("BACKGROUND", (2, 0), (2, -1), colors.HexColor("#F1F5F9")),
            ("FONTNAME", (0, 0), (0, -1), "Helvetica-Bold"),
            ("FONTNAME", (2, 0), (2, -1), "Helvetica-Bold"),
            ("FONTSIZE", (0, 0), (-1, -1), 8.2),
            ("GRID", (0, 0), (-1, -1), 0.5, colors.HexColor("#CBD5E1")),
            ("PADDING", (0, 0), (-1, -1), 4.5),
        ])
    )
    sec_heading = "Course Credits & Component Grade Statement" if is_higher_ed else "Scholastic Performance Statement (Weighted Subject Assessment)"
    elements.extend([info_table, Spacer(1, 7), Paragraph(sec_heading, section_style)])

    if use_matrix:
        header = [
            Paragraph("<b>#</b>", cell_hdr_style),
            Paragraph("<b>Course / Subject</b>" if is_higher_ed else "<b>Subject</b>", cell_hdr_style),
        ]
        if show_credits:
            header.append(Paragraph("<b>Credits</b>", cell_hdr_style))
        header.extend([
            Paragraph(f"<b>{_ascii_safe(c.get('label', c.get('type_code')))}</b><br/>({c.get('weightage_pct', 0)}% wt)", cell_hdr_style)
            for c in matrix_cols
        ])
        if has_grace:
            header.append(Paragraph("<b>Grace</b>", cell_hdr_style))
        header.extend([
            Paragraph("<b>Final %</b>", cell_hdr_style),
            Paragraph("<b>Grade</b>", cell_hdr_style),
            Paragraph("<b>GP</b>", cell_hdr_style),
            Paragraph("<b>Result</b>", cell_hdr_style),
        ])

        m_rows = [header]
        tot_credits = 0
        for idx, r in enumerate(matrix_rows, 1):
            cells = r.get("cells") or {}
            row_vals = [
                Paragraph(str(idx), cell_num_style),
                Paragraph(_ascii_safe(r.get("subject_name")), cell_sub_style),
            ]
            if show_credits:
                cr = int(float(r.get("credits") or 4))
                tot_credits += cr
                row_vals.append(Paragraph(str(cr), cell_num_style))
            for c in matrix_cols:
                tcode = str(c.get("type_code") or "")
                cd = cells.get(tcode)
                if cd and float(cd.get("raw_max") or 0) > 0:
                    raw_obt = cd.get("raw_obtained", 0)
                    raw_max = cd.get("raw_max", 0)
                    raw_pct = cd.get("raw_percentage") if cd.get("raw_percentage") is not None else cd.get("percentage", 0)
                    row_vals.append(Paragraph(f"{raw_obt}/{raw_max}<br/>({raw_pct}%)", cell_num_style))
                else:
                    row_vals.append(Paragraph("-", cell_num_style))
            if has_grace:
                g_val = float(r.get("grace_marks") or 0)
                row_vals.append(Paragraph(f"<b>+{g_val:g}</b>" if g_val > 0 else "-", cell_num_style))
            pct_val = r.get("percentage")
            row_vals.extend([
                Paragraph(f"<b>{pct_val}%</b>" if pct_val is not None else "Pending", cell_num_style),
                Paragraph(f"<b>{_ascii_safe(r.get('grade'), '-')}</b>", cell_num_style),
                Paragraph(str(r.get("grade_point") or 0), cell_num_style),
                Paragraph(_ascii_safe(r.get("status"), "PENDING"), cell_num_style),
            ])
            m_rows.append(row_vals)

        agg_row = [Paragraph("", cell_num_style), Paragraph("<b>OVERALL AGGREGATE</b>", cell_sub_style)]
        if show_credits:
            agg_row.append(Paragraph(f"<b>{tot_credits}</b>", cell_num_style))
        agg_row.extend([Paragraph("-", cell_num_style) for _ in matrix_cols])
        if has_grace:
            agg_row.append(Paragraph(f"<b>+{total_grace:g}</b>" if total_grace > 0 else "-", cell_num_style))
        agg_row.extend([
            Paragraph(f"<b>{res.get('percentage', 0)}%</b>", cell_num_style),
            Paragraph(f"<b>{_ascii_safe(res.get('grade'), '-')}</b>", cell_num_style),
            Paragraph(f"<b>{res.get('cgpa') or res.get('grade_point') or 0}</b>", cell_num_style),
            Paragraph(f"<b>{_ascii_safe(res.get('result_status'), '-')}</b>", cell_num_style),
        ])
        m_rows.append(agg_row)

        sr_w = 20.0
        sub_w = max(100.0, min(140.0, avail_w * 0.16))
        cred_w = [34.0] if show_credits else []
        grace_w = [34.0] if has_grace else []
        tail_w = [42.0, 32.0, 26.0, 54.0]
        fixed_total = sr_w + sub_w + sum(cred_w) + sum(grace_w) + sum(tail_w)
        dyn_w = max(40.0, (avail_w - fixed_total) / max(1, len(matrix_cols)))
        col_widths = [sr_w, sub_w] + cred_w + [dyn_w for _ in matrix_cols] + grace_w + tail_w

        sub_table = Table(m_rows, colWidths=col_widths, repeatRows=1)
        sub_table.setStyle(
            TableStyle([
                ("BACKGROUND", (0, 0), (-1, 0), primary_col),
                ("BACKGROUND", (0, -1), (-1, -1), colors.HexColor("#EFF6FF")),
                ("ROWBACKGROUNDS", (0, 1), (-1, -2), [colors.white, colors.HexColor("#F8FAFC")]),
                ("GRID", (0, 0), (-1, -1), 0.5, colors.HexColor("#CBD5E1")),
                ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
                ("TOPPADDING", (0, 0), (-1, -1), 3.5),
                ("BOTTOMPADDING", (0, 0), (-1, -1), 3.5),
                ("LEFTPADDING", (0, 0), (-1, -1), 3),
                ("RIGHTPADDING", (0, 0), (-1, -1), 3),
            ])
        )
        elements.append(sub_table)
    else:
        sub_rows = [["#", "Subject", "Obtained", "Maximum", *(["Grace"] if has_grace else []), "Percentage", "Grade", "GP", "Outcome"]]
        for idx, s in enumerate(subjects, 1):
            g_val = float(s.get("grace_marks") or 0)
            sub_rows.append([
                str(idx),
                _ascii_safe(s.get("subject_name")),
                str(s.get("raw_obtained_marks") or s.get("obtained_marks") or 0),
                str(s.get("raw_max_marks") or s.get("max_marks") or 100),
                *([f"+{g_val:g}" if g_val > 0 else "-"] if has_grace else []),
                f"{s.get('percentage', 0)}%",
                _ascii_safe(s.get("grade"), "-"),
                str(s.get("grade_point") or 0),
                "Pass" if s.get("is_pass", True) else "Fail",
            ])
        sub_rows.append([
            "", "OVERALL AGGREGATE",
            str(res.get("total_obtained_marks") or 0),
            str(res.get("total_max_marks") or 0),
            *([f"+{total_grace:g}" if total_grace > 0 else "-"] if has_grace else []),
            f"{res.get('percentage', 0)}%",
            _ascii_safe(res.get("grade"), "-"),
            str(res.get("cgpa") or res.get("grade_point") or 0),
            _ascii_safe(res.get("result_status"), "-"),
        ])
        col_w = [24, avail_w - (404 if has_grace else 366), 58, 58, *([38] if has_grace else []), 68, 42, 36, 72]
        sub_table = Table(sub_rows, colWidths=col_w)
        sub_table.setStyle(
            TableStyle([
                ("BACKGROUND", (0, 0), (-1, 0), primary_col),
                ("TEXTCOLOR", (0, 0), (-1, 0), colors.white),
                ("FONTNAME", (0, 0), (-1, 0), "Helvetica-Bold"),
                ("FONTNAME", (0, -1), (-1, -1), "Helvetica-Bold"),
                ("BACKGROUND", (0, -1), (-1, -1), colors.HexColor("#EFF6FF")),
                ("FONTSIZE", (0, 0), (-1, -1), 8.2),
                ("GRID", (0, 0), (-1, -1), 0.5, colors.HexColor("#CBD5E1")),
                ("ALIGN", (2, 1), (-1, -1), "CENTER"),
                ("PADDING", (0, 0), (-1, -1), 4.5),
            ])
        )
        elements.append(sub_table)

    elements.append(Spacer(1, 7))

    # Optional Co-Scholastic & Discipline / Affective Traits Matrix (for K-12 templates)
    if show_co_scholastic:
        co_data = [
            ["CO-SCHOLASTIC AREAS (3-Point Scale)", "Grade", "DISCIPLINE & BEHAVIOURAL TRAITS", "Rating"],
            ["Art & Creative Education", "A", "Regularity & Punctuality", "A"],
            ["Work & Vocational Skills", "A", "Respectfulness & Conduct", "A"],
            ["Health & Physical Education", "A", "Teamwork & Initiative", "A"],
        ]
        co_w = [avail_w * 0.34, avail_w * 0.14, avail_w * 0.38, avail_w * 0.14]
        co_table = Table(co_data, colWidths=co_w)
        co_table.setStyle(
            TableStyle([
                ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#E2E8F0")),
                ("FONTNAME", (0, 0), (-1, 0), "Helvetica-Bold"),
                ("FONTSIZE", (0, 0), (-1, -1), 7.6),
                ("GRID", (0, 0), (-1, -1), 0.45, colors.HexColor("#CBD5E1")),
                ("ALIGN", (1, 0), (1, -1), "CENTER"),
                ("ALIGN", (3, 0), (3, -1), "CENTER"),
                ("PADDING", (0, 0), (-1, -1), 3.8),
            ])
        )
        elements.extend([co_table, Spacer(1, 6)])

    # Optional Graphical Subject Performance Comparison (Highest vs Class Avg vs Obtained)
    if show_graph:
        chart = _build_subject_comparison_chart(matrix_rows, avail_w, primary_col, accent_col)
        if chart is not None:
            elements.extend([
                Paragraph("Graphical Subject Analysis (Class Highest vs Average vs Student Obtained)", section_style),
                chart,
                Spacer(1, 4),
            ])

    custom_remark = _ascii_safe(calc_snap.get("custom_remarks") or res.get("teacher_remarks"), "")
    if custom_remark and custom_remark != "-":
        elements.append(Paragraph(f"<b>Remarks:</b> {custom_remark}", subtitle_style))

    elements.append(Paragraph(f"<b>Promotion / Standing:</b> {_ascii_safe(res.get('promotion_status'), 'PROMOTED / ELIGIBLE')}", subtitle_style))
    elements.append(Paragraph("<b>Grading Key:</b> A1 (91-100) | A2 (81-90) | B1 (71-80) | B2 (61-70) | C1 (51-60) | C2 (41-50) | D (33-40) | E (&lt;33)", subtitle_style))
    if versions:
        elements.append(Paragraph(f"<b>Verification Trace:</b> Version v{versions[0].get('version_no', 1)} | {_ascii_safe(versions[0].get('revision_reason'), 'Verified')}", subtitle_style))
    if branding.get("footer_text"):
        elements.append(Paragraph(f"<i>{_ascii_safe(branding.get('footer_text'))}</i>", subtitle_style))

    elements.append(Spacer(1, 16))
    sig_labels = (
        ["Course Coordinator / HOD", "Controller of Examinations", "Registrar / Dean"]
        if is_higher_ed
        else ["Parent's Signature", "Class Teacher", "Principal / Head of Institution"]
    )
    sig_w = [avail_w / 3.0, avail_w / 3.0, avail_w / 3.0]
    sig_table = Table([sig_labels], colWidths=sig_w)
    sig_table.setStyle(
        TableStyle([
            ("LINEABOVE", (0, 0), (-1, 0), 0.8, colors.HexColor("#64748B")),
            ("ALIGN", (0, 0), (-1, 0), "CENTER"),
            ("FONTSIZE", (0, 0), (-1, 0), 8.2),
            ("TOPPADDING", (0, 0), (-1, 0), 5),
        ])
    )
    elements.append(sig_table)
    wm = institute_name if branding.get("watermark") else ""
    chrome_cb = _draw_page_chrome(border_style, primary_col, accent_col, wm)
    doc.build(elements, onFirstPage=chrome_cb, onLaterPages=chrome_cb)
    return buf.getvalue()


def generate_excel_workbook(title: str, headers: List[str], rows: List[List[Any]]) -> bytes:
    """Create styled XLSX export using OpenPyXL."""
    import openpyxl
    from openpyxl.styles import Alignment, Font, PatternFill

    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = title[:31]
    ws.append(headers)
    header_fill = PatternFill(start_color="1E40AF", end_color="1E40AF", fill_type="solid")
    header_font = Font(color="FFFFFF", bold=True)
    for col_idx in range(1, len(headers) + 1):
        c = ws.cell(row=1, column=col_idx)
        c.fill = header_fill
        c.font = header_font
        c.alignment = Alignment(horizontal="center")

    for r in rows:
        ws.append(r)

    for col in ws.columns:
        max_len = max((len(str(c.value or "")) for c in col), default=10)
        ws.column_dimensions[col[0].column_letter].width = min(40, max(12, max_len + 3))

    buf = io.BytesIO()
    wb.save(buf)
    return buf.getvalue()


def parse_marks_import_file(filename: str, raw_bytes: bytes, roster_map: Dict[str, str], max_marks: float) -> Tuple[List[Dict[str, Any]], List[Dict[str, Any]]]:
    """
    Parse CSV or XLSX mark import file into validated entries + structured error list.
    Expected columns: student_id / admission_number / roll_number, obtained_marks, grace_marks, attendance_status, remarks
    """
    parsed_rows: List[Dict[str, Any]] = []
    lower_name = (filename or "").lower()
    if lower_name.endswith(".xlsx") or lower_name.endswith(".xls"):
        import openpyxl

        wb = openpyxl.load_workbook(io.BytesIO(raw_bytes), read_only=True, data_only=True)
        ws = wb.active
        iter_rows = list(ws.iter_rows(values_only=True))
        if not iter_rows:
            return [], [{"row": 1, "error": "Empty workbook"}]
        headers = [str(h or "").strip().lower() for h in iter_rows[0]]
        for idx, values in enumerate(iter_rows[1:], start=2):
            row_dict = {headers[i]: values[i] for i in range(min(len(headers), len(values)))}
            row_dict["_row_num"] = idx
            parsed_rows.append(row_dict)
    else:
        text = raw_bytes.decode("utf-8-sig", errors="replace")
        reader = csv.DictReader(io.StringIO(text))
        for idx, row in enumerate(reader, start=2):
            norm = {str(k or "").strip().lower(): v for k, v in row.items()}
            norm["_row_num"] = idx
            parsed_rows.append(norm)

    valid: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []

    for r in parsed_rows:
        row_num = r.get("_row_num", 0)
        sid = str(r.get("student_id") or "").strip()
        adm = str(r.get("admission_number") or r.get("admission no") or "").strip().lower()
        roll = str(r.get("roll_number") or r.get("roll no") or "").strip().lower()
        target_id = sid if sid in roster_map.values() else roster_map.get(adm) or roster_map.get(f"roll:{roll}")

        if not target_id:
            errors.append({"row": row_num, "error": f"Student not matched in assessment roster (adm='{adm}', roll='{roll}')"})
            continue

        att = str(r.get("attendance_status") or r.get("status") or "PRESENT").strip().upper()
        if att not in ("PRESENT", "ABSENT", "EXEMPTED", "MEDICAL_LEAVE", "MALPRACTICE"):
            att = "PRESENT"

        obt_raw = r.get("obtained_marks") if r.get("obtained_marks") is not None else r.get("marks")
        grace_raw = r.get("grace_marks") or 0
        try:
            grace_val = float(grace_raw) if str(grace_raw).strip() != "" else 0.0
        except Exception:
            errors.append({"row": row_num, "error": f"Invalid grace marks value: {grace_raw}"})
            continue

        if att == "PRESENT":
            try:
                obt_val = float(obt_raw) if str(obt_raw or "").strip() != "" else None
            except Exception:
                errors.append({"row": row_num, "error": f"Invalid obtained marks value: {obt_raw}"})
                continue
            if obt_val is not None and (obt_val < 0 or obt_val > max_marks):
                errors.append({"row": row_num, "error": f"Marks {obt_val} out of valid range [0, {max_marks}]"})
                continue
        else:
            obt_val = None

        valid.append({
            "student_id": target_id,
            "attendance_status": att,
            "obtained_marks": obt_val,
            "grace_marks": grace_val,
            "remarks": str(r.get("remarks") or "").strip(),
        })

    return valid, errors
