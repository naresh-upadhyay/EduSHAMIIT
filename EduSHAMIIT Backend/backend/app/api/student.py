from fastapi import APIRouter, Depends, Query, HTTPException, UploadFile, File, Form
from pydantic import BaseModel
from typing import Optional, List
from datetime import datetime, timedelta, timezone, date
import asyncio
import base64
import hashlib
import hmac
import json
import os
import uuid
import httpx

from app.middleware.auth import get_current_user, require_institute_id, require_student, require_module_rbac
from app.services.db_pool import call_sp, exec_sql
from app.services.supabase_client import get_supabase
from app.cache.redis_client import get_cached, set_cached
from app.config import settings

router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("academic_student_portal.screen.dashboard.view", "users.screen.main.view", "admissions.screen.main.view"),
        create_keys=("academic_student_portal.screen.leave.create", "academic_student_portal.screen.documents.create", "academic_student_portal.screen.messaging.create", "academic_student_portal.screen.exams.view", "academic_student_portal.screen.homework.view", "academic_student_portal.screen.lms.view", "users.screen.main.update"),
        update_keys=("academic_student_portal.screen.leave.update", "academic_student_portal.screen.documents.update", "academic_student_portal.screen.messaging.update", "academic_student_portal.screen.profile.view", "academic_student_portal.screen.settings.view", "users.screen.main.update"),
        delete_keys=("academic_student_portal.screen.leave.delete", "academic_student_portal.screen.documents.delete", "academic_student_portal.screen.messaging.delete", "users.screen.main.delete"),
    ))])
def _calculate_grade(pct):
    if pct >= 90: return "A+"
    if pct >= 80: return "A"
    if pct >= 70: return "B+"
    if pct >= 60: return "B"
    if pct >= 50: return "C"
    if pct >= 40: return "D"
    return "F"


@router.get("/dashboard")
async def student_dashboard(user=Depends(require_student), institute_id=Depends(require_institute_id)):
    """Real data-driven student dashboard backed 100% by PostgreSQL stored procedures (no hardcoded defaults)."""
    res = await call_sp(
        "fn_get_student_real_dashboard",
        "%s::UUID, %s::UUID",
        (institute_id, user["id"]),
    )
    if not res or not res.get("success"):
        raise HTTPException(
            status_code=404,
            detail=(res or {}).get("error", "Student dashboard profile unavailable"),
        )

    data = dict(res.get("data") or {})

    # Quick Access strictly mapped ONLY to verified implemented routes in app_router.dart (no Settings / Courses 404s)
    data["quick_access"] = [
        {"title": "LMS", "icon": "🎓", "route": "/student/lms", "bg": "ECFDF5"},
        {"title": "Calendar", "icon": "📅", "route": "/student/calendar", "bg": "EEF2FF"},
        {"title": "Results", "icon": "📊", "route": "/student/results", "bg": "FDF4FF"},
        {"title": "Work", "icon": "📌", "route": "/student/work", "bg": "FDF2F8"},
        {"title": "Attendance", "icon": "📋", "route": "/student/attendance", "bg": "EFF6FF"},
        {"title": "Exams", "icon": "✍️", "route": "/student/exams", "bg": "EEF2FF"},
        {"title": "Fees", "icon": "💳", "route": "/student/fees", "bg": "ECFDF5"},
        {"title": "Notices", "icon": "📢", "route": "/student/notices", "bg": "FFF7ED"},
        {"title": "Library", "icon": "📖", "route": "/student/library", "bg": "FAF5FF"},
        {"title": "Transport", "icon": "🚌", "route": "/student/transport", "bg": "EFF6FF"},
        {"title": "Leaderboard", "icon": "🏆", "route": "/student/leaderboard", "bg": "F0FDF4"},
        {"title": "Live Class", "icon": "🔴", "route": "/student/live-classes", "bg": "FFE4E6", "badge": True},
        {"title": "Leave", "icon": "✉️", "route": "/student/leave-application", "bg": "FEF2F2"},
        {"title": "Messages", "icon": "💬", "route": "/student/messaging", "bg": "E0E7FF"},
        {"title": "AI Chat", "icon": "🤖", "route": "/student/ai-chat", "bg": "F0FDF4"},
        {"title": "Documents", "icon": "📁", "route": "/student/documents", "bg": "EFF6FF"},
        {"title": "Profile", "icon": "👤", "route": "/student/profile", "bg": "FAF5FF"},
    ]

    result = {"success": True, "institute_id": institute_id, "data": data}
    await set_cached(institute_id, "dashboard", result, user["id"], ttl=60)
    return result


@router.get("/timetable")
async def student_timetable(day: str = "monday", date: Optional[str] = None, user=Depends(require_student), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    
    if date:
        try:
            target_date = datetime.strptime(date, "%Y-%m-%d").date()
            day_num = target_date.weekday()
            day_names = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
            day = day_names[day_num]
        except Exception:
            day_map = {"monday": 0, "tuesday": 1, "wednesday": 2, "thursday": 3, "friday": 4, "saturday": 5, "sunday": 6}
            day_num = day_map.get(day.lower(), 0)
            today_weekday = datetime.now().weekday()
            target_date = (datetime.now() + timedelta(days=(day_num - today_weekday))).date()
    else:
        day_map = {"monday": 0, "tuesday": 1, "wednesday": 2, "thursday": 3, "friday": 4, "saturday": 5, "sunday": 6}
        day_num = day_map.get(day.lower(), 0)
        today_weekday = datetime.now().weekday()
        target_date = (datetime.now() + timedelta(days=(day_num - today_weekday))).date()
        
    target_date_str = target_date.isoformat()
    student_class = user.get("class")
    
    # Fallback: if class is missing from JWT (old token or refresh bug), fetch from profile
    if not student_class:
        profile_res = await sb.table("profiles").select("class").eq("id", user["id"]).maybe_single().aexecute()
        if profile_res.data:
            student_class = profile_res.data.get("class")
    
    # Fetch timetable entries for the given day_of_week
    db_schedule = (await sb.table("timetable")
                    .select("*, subjects(name, icon, color), profiles!teacher_id(full_name)")
                    .eq("institute_id", institute_id)
                    .eq("class", student_class)
                    .eq("day_of_week", day_num)
                    .order("start_time")
                    .aexecute()).data
                    
    schedule = []
    for idx, slot in enumerate(db_schedule):
        sub_name = slot.get("subjects", {}).get("name") if slot.get("subjects") else "Subject"
        if slot.get("custom_subject"):
            sub_name = slot["custom_subject"]
            
        teacher_name = slot.get("profiles", {}).get("full_name") if slot.get("profiles") else "Teacher"
        
        period_number = slot.get("slot_type") or "regular"
        if period_number == "regular":
            period_number = str(idx + 1)
            
        schedule.append({
            "id": slot.get("id", ""),
            "subject": sub_name,
            "teacher_name": teacher_name,
            "room_number": slot.get("room", "Room 101"),
            "start_time": slot["start_time"],
            "end_time": slot["end_time"],
            "day": day.capitalize(),
            "day_of_week": day.capitalize(),
            "period_number": period_number,
        })

    # Fetch live classes scheduled for this student on this date
    try:
        start_ts = f"{target_date_str}T00:00:00Z"
        end_ts = f"{target_date_str}T23:59:59Z"
        query = (sb.table("live_classes")
                            .select("*, subjects(name), profiles!teacher_id(full_name)")
                            .eq("institute_id", institute_id)
                            .gte("scheduled_at", start_ts)
                            .lte("scheduled_at", end_ts))
        if student_class:
            query = query.eq("target_class", student_class)
        db_live_classes = (await query.aexecute()).data or []
        for lc in db_live_classes:
            try:
                dt = datetime.fromisoformat(lc["scheduled_at"].replace("Z", "+00:00"))
                start_time = dt.strftime("%H:%M:%S")
                end_dt = dt + timedelta(minutes=lc.get("duration_minutes", 60))
                end_time = end_dt.strftime("%H:%M:%S")
            except Exception:
                start_time = "14:00:00"
                end_time = "15:00:00"
                
            teacher_name = lc.get("profiles", {}).get("full_name") if lc.get("profiles") else "Teacher"
            
            schedule.append({
                "id": lc["id"],
                "subject": f"💻 Live Class: {lc['title']}",
                "teacher_name": teacher_name,
                "room_number": lc.get("meeting_link") or lc.get("stream_url") or "EduSHAMIIT Live Room",
                "start_time": start_time,
                "end_time": end_time,
                "day": day.capitalize(),
                "day_of_week": day.capitalize(),
                "period_number": "Live Class",
                "platform": lc.get("platform", "In-App"),
                "meeting_link": lc.get("meeting_link") or lc.get("stream_url") or "",
            })
    except Exception:
        pass

    # Sort timetable chronologically
    schedule.sort(key=lambda x: x["start_time"])
        
    return {"success": True, "institute_id": institute_id, "data": {"schedule": schedule, "day": day, "class": student_class}}



@router.get("/results/portal")
async def student_results_portal(
    academic_year: str = "ALL",
    term_code: str = "ALL",
    source_filter: str = "ALL",
    subject_name: str = "",
    search: str = "",
    page: int = 1,
    page_size: int = 20,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Unified Student Results & Academic Performance Portal backed by PostgreSQL stored procedure (Exams + Homework + Work Assignments + Results & Assessment)."""
    res = await call_sp(
        "fn_get_student_academic_results_portal",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s, %s::INT, %s::INT",
        (
            institute_id,
            user["id"],
            academic_year or "ALL",
            term_code or "ALL",
            source_filter or "ALL",
            (subject_name or "").strip(),
            (search or "").strip(),
            page,
            page_size,
        ),
    )
    if not res or not res.get("success"):
        raise HTTPException(
            status_code=404,
            detail=(res or {}).get("error", "Academic results portal unavailable for this student"),
        )
    data = res.get("data") if isinstance(res.get("data"), dict) else res
    return {"success": True, "institute_id": institute_id, "data": data}


@router.get("/results")
async def student_results(category: str = "All", user=Depends(require_student), institute_id=Depends(require_institute_id)):
    """
    Fetch student exam results from exam_submissions joined with published exams.
    Also includes legacy 'results' table data if present.
    Returns data in the format expected by ExamResult.fromJson().
    """
    sb = get_supabase()

    # ── Primary source: published exam_submissions ──────────────────────────
    subs_res = await sb.table("exam_submissions").select(
        "id, exam_id, score, grade_letter, class_rank, is_pass, graded_at, "
        "exams(id, title, total_marks, passing_marks, exam_type, institute_id, results_published_at, subject_name)"
    ).eq("student_id", user["id"]).aexecute()

    submissions = subs_res.data or []

    formatted_results = []
    for sub in submissions:
        exam = sub.get("exams") or {}
        # Only show results that are published
        if not exam.get("results_published_at"):
            continue

        score = float(sub.get("score") or 0)
        total_marks = float(exam.get("total_marks") or 100)
        pct = (score / total_marks * 100) if total_marks > 0 else 0
        grade = sub.get("grade_letter") or _calculate_grade(pct)

        # Filter by exam_type if requested
        exam_type = exam.get("exam_type") or "General"
        if category != "All" and exam_type != category:
            continue

        subj = exam.get("subjects") or {}

        formatted_results.append({
            "id": sub.get("id", ""),
            "exam_title": exam.get("title", "Unknown Exam"),
            "subject": exam.get("subject_name") or subj.get("name", "Unknown"),
            "subject_icon": subj.get("icon", "📚"),
            "exam_date": exam.get("results_published_at") or sub.get("graded_at") or "",
            "marks_obtained": score,
            "max_marks": total_marks,
            "grade": grade,
            "rank": sub.get("class_rank"),
            "exam_type": exam_type,
            "is_pass": sub.get("is_pass", False),
            "remarks": "Pass" if sub.get("is_pass") else "Fail",
        })

    # ── Fallback / legacy: results table ───────────────────────────────────
    legacy_res = await sb.table("results").select("*, subjects(name, icon)").eq("institute_id", institute_id).eq("student_id", user["id"]).order("created_at", ascending=False).aexecute()
    legacy_rows = legacy_res.data or []
    for r in legacy_rows:
        subj = r.get("subjects") or {}
        marks_obtained = float(r.get("marks_obtained") or 0)
        total_marks = float(r.get("total_marks") or 100)
        pct = (marks_obtained / total_marks * 100) if total_marks > 0 else 0
        grade = r.get("grade") or _calculate_grade(pct)
        exam_type = r.get("exam_type") or "General"
        if category != "All" and exam_type != category:
            continue
        formatted_results.append({
            "id": r.get("id", ""),
            "exam_title": r.get("exam_title") or r.get("title") or "Exam",
            "subject": subj.get("name") or r.get("subject") or "Unknown",
            "subject_icon": subj.get("icon", "📚"),
            "exam_date": r.get("exam_date") or r.get("created_at") or "",
            "marks_obtained": marks_obtained,
            "max_marks": total_marks,
            "grade": grade,
            "rank": r.get("rank"),
            "exam_type": exam_type,
            "remarks": r.get("remarks"),
        })

    # Sort by exam_date descending
    formatted_results.sort(key=lambda x: x.get("exam_date") or "", reverse=True)

    total_score = sum(float(r["marks_obtained"]) for r in formatted_results)
    max_score = sum(float(r["max_marks"]) for r in formatted_results)
    avg_score = (total_score / max_score * 100) if max_score > 0 else 0

    return {
        "success": True,
        "institute_id": institute_id,
        "data": formatted_results
    }


@router.post("/results/pdf")
async def student_download_results_pdf(
    request: dict,
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    """
    Generate and download a PDF report card for selected or all exam results in a college/university format.
    """
    from io import BytesIO
    from fastapi.responses import StreamingResponse
    from reportlab.lib.pagesizes import letter
    from reportlab.lib import colors
    from reportlab.lib.enums import TA_CENTER, TA_LEFT, TA_RIGHT, TA_JUSTIFY
    from reportlab.lib.styles import getSampleStyleSheet, ParagraphStyle
    from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, Table, TableStyle, HRFlowable
    from reportlab.lib.units import inch
    
    sb = get_supabase()
    
    # 1. Fetch student profile and institute info
    profile_res = await sb.table("profiles").select("*").eq("id", user["id"]).maybe_single().aexecute()
    profile = profile_res.data or {}
    
    institute_res = await sb.table("institutes").select("*").eq("id", institute_id).maybe_single().aexecute()
    institute = institute_res.data or {}
    institute_name = institute.get("name", "EDUSHAMIIT ACADEMY")

    # 2. Fetch exam_submissions
    subs_res = await sb.table("exam_submissions").select(
        "id, exam_id, score, grade_letter, class_rank, is_pass, graded_at, "
        "exams(id, title, total_marks, passing_marks, exam_type, institute_id, results_published_at, subject_name)"
    ).eq("student_id", user["id"]).aexecute()
    submissions = subs_res.data or []

    formatted_results = []
    for sub in submissions:
        exam = sub.get("exams") or {}
        # Only show results that are published
        if not exam.get("results_published_at"):
            continue

        score = float(sub.get("score") or 0)
        total_marks = float(exam.get("total_marks") or 100)
        pct = (score / total_marks * 100) if total_marks > 0 else 0
        grade = sub.get("grade_letter") or _calculate_grade(pct)
        exam_type = exam.get("exam_type") or "General"
        subj = exam.get("subjects") or {}

        formatted_results.append({
            "id": sub.get("id", ""),
            "exam_title": exam.get("title", "Unknown Exam"),
            "subject": exam.get("subject_name") or subj.get("name", "Unknown"),
            "exam_date": exam.get("results_published_at")[:10] if exam.get("results_published_at") else "",
            "marks_obtained": score,
            "max_marks": total_marks,
            "passing_marks": float(exam.get("passing_marks") or (total_marks * 0.4)),
            "grade": grade,
            "rank": sub.get("class_rank"),
            "exam_type": exam_type,
            "is_pass": sub.get("is_pass", False) or (score >= float(exam.get("passing_marks") or (total_marks * 0.4))),
            "remarks": "Pass" if (sub.get("is_pass") or (score >= float(exam.get("passing_marks") or (total_marks * 0.4)))) else "Fail",
        })

    # 3. Fetch legacy results table
    legacy_res = await sb.table("results").select("*, subjects(name, icon)").eq("institute_id", institute_id).eq("student_id", user["id"]).order("created_at", ascending=False).aexecute()
    legacy_rows = legacy_res.data or []
    for r in legacy_rows:
        subj = r.get("subjects") or {}
        marks_obtained = float(r.get("marks_obtained") or 0)
        total_marks = float(r.get("total_marks") or 100)
        pct = (marks_obtained / total_marks * 100) if total_marks > 0 else 0
        grade = r.get("grade") or _calculate_grade(pct)
        exam_type = r.get("exam_type") or "General"
        pass_m = float(r.get("passing_marks") or (total_marks * 0.4))
        is_pass = marks_obtained >= pass_m
        formatted_results.append({
            "id": r.get("id", ""),
            "exam_title": r.get("exam_title") or r.get("title") or "Exam",
            "subject": subj.get("name") or r.get("subject") or "Unknown",
            "exam_date": r.get("exam_date")[:10] if r.get("exam_date") else (r.get("created_at")[:10] if r.get("created_at") else ""),
            "marks_obtained": marks_obtained,
            "max_marks": total_marks,
            "passing_marks": pass_m,
            "grade": grade,
            "rank": r.get("rank"),
            "exam_type": exam_type,
            "is_pass": is_pass,
            "remarks": r.get("remarks") or ("Pass" if is_pass else "Fail"),
        })

    # 4. Filter results based on exam_ids if provided
    selected_ids = request.get("exam_ids", [])
    if selected_ids:
        id_set = set(selected_ids)
        formatted_results = [r for r in formatted_results if r["id"] in id_set]

    # Sort chronologically by date
    formatted_results.sort(key=lambda x: x.get("exam_date") or "", reverse=True)

    if not formatted_results:
        raise HTTPException(status_code=400, detail="No exam results selected or found.")

    buffer = BytesIO()
    doc = SimpleDocTemplate(
        buffer,
        pagesize=letter,
        rightMargin=36,
        leftMargin=36,
        topMargin=36,
        bottomMargin=36
    )
    
    # Theme color definitions
    C_BRAND = colors.HexColor("#4F46E5") # Indigo
    C_BRAND_LIGHT = colors.HexColor("#EEF2FF")
    C_BORDER = colors.HexColor("#E2E8F0")
    C_TEXT = colors.HexColor("#1E293B")
    C_DARK = colors.HexColor("#0F172A")
    
    styles = getSampleStyleSheet()
    
    title_style = ParagraphStyle(
        'InstituteTitle', parent=styles['Normal'],
        fontSize=18, leading=22, fontName='Helvetica-Bold',
        textColor=C_BRAND, alignment=TA_CENTER, spaceAfter=4
    )
    subtitle_style = ParagraphStyle(
        'ReportSubtitle', parent=styles['Normal'],
        fontSize=11, leading=14, fontName='Helvetica-Bold',
        textColor=colors.HexColor("#475569"), alignment=TA_CENTER, spaceAfter=15
    )
    section_title = ParagraphStyle(
        'SectionTitle', parent=styles['Normal'],
        fontSize=11, leading=14, fontName='Helvetica-Bold',
        textColor=C_DARK, spaceBefore=12, spaceAfter=6
    )
    body_style = ParagraphStyle(
        'BodyTextCustom', parent=styles['Normal'],
        fontSize=8.5, leading=11, fontName='Helvetica',
        textColor=C_TEXT
    )
    body_bold = ParagraphStyle(
        'BodyTextBold', parent=styles['Normal'],
        fontSize=8.5, leading=11, fontName='Helvetica-Bold',
        textColor=C_DARK
    )
    body_center = ParagraphStyle(
        'BodyTextCenter', parent=styles['Normal'],
        fontSize=8.5, leading=11, fontName='Helvetica',
        textColor=C_TEXT, alignment=TA_CENTER
    )
    body_center_bold = ParagraphStyle(
        'BodyTextCenterBold', parent=styles['Normal'],
        fontSize=8.5, leading=11, fontName='Helvetica-Bold',
        textColor=C_DARK, alignment=TA_CENTER
    )
    body_right_bold = ParagraphStyle(
        'BodyTextRightBold', parent=styles['Normal'],
        fontSize=8.5, leading=11, fontName='Helvetica-Bold',
        textColor=C_DARK, alignment=TA_RIGHT
    )

    story = []
    story.append(Paragraph(institute_name.upper(), title_style))
    story.append(Paragraph("OFFICIAL ACADEMIC TRANSCRIPT / REPORT CARD", subtitle_style))
    story.append(HRFlowable(width='100%', thickness=2, color=C_BRAND, spaceAfter=15))

    # Student details table
    student_info = [
        [
            Paragraph("<b>Student Name:</b>", body_style), Paragraph(str(profile.get("full_name", "Student")), body_bold),
            Paragraph("<b>Roll Number:</b>", body_style), Paragraph(str(profile.get("roll_number", "N/A")), body_bold)
        ],
        [
            Paragraph("<b>Class & Section:</b>", body_style), Paragraph(f"{profile.get('class', 'N/A')} - {profile.get('section', 'A')}", body_bold),
            Paragraph("<b>Academic Year:</b>", body_style), Paragraph("2026", body_bold)
        ],
        [
            Paragraph("<b>Email:</b>", body_style), Paragraph(str(profile.get("email", "N/A")), body_bold),
            Paragraph("<b>Date of Issue:</b>", body_style), Paragraph(datetime.now().strftime("%d %B %Y"), body_bold)
        ]
    ]
    
    info_table = Table(student_info, colWidths=[1.4*inch, 2.2*inch, 1.2*inch, 2.7*inch])
    info_table.setStyle(TableStyle([
        ('ALIGN', (0, 0), (-1, -1), 'LEFT'),
        ('VALIGN', (0, 0), (-1, -1), 'MIDDLE'),
        ('BOTTOMPADDING', (0, 0), (-1, -1), 3),
        ('TOPPADDING', (0, 0), (-1, -1), 3),
        ('LEFTPADDING', (0, 0), (-1, -1), 0),
        ('RIGHTPADDING', (0, 0), (-1, -1), 0),
    ]))
    story.append(info_table)
    story.append(Spacer(1, 8))
    story.append(HRFlowable(width='100%', thickness=1, color=C_BORDER, spaceAfter=12))

    # Results table
    table_headers = [
        Paragraph("<b>SUBJECT</b>", body_bold),
        Paragraph("<b>EXAM TITLE</b>", body_bold),
        Paragraph("<b>TYPE</b>", body_bold),
        Paragraph("<b>MAX</b>", body_center_bold),
        Paragraph("<b>PASS</b>", body_center_bold),
        Paragraph("<b>OBTAINED</b>", body_center_bold),
        Paragraph("<b>%</b>", body_center_bold),
        Paragraph("<b>GRADE</b>", body_center_bold),
        Paragraph("<b>REMARKS</b>", body_center_bold)
    ]
    table_data = [table_headers]
    
    total_max = 0.0
    total_obtained = 0.0
    total_exams = len(formatted_results)
    passed_exams = 0
    
    for r in formatted_results:
        max_m = r["max_marks"]
        obt_m = r["marks_obtained"]
        pass_m = r["passing_marks"]
        pct = (obt_m / max_m * 100) if max_m > 0 else 0.0
        
        total_max += max_m
        total_obtained += obt_m
        
        is_pass = r["is_pass"]
        if is_pass:
            passed_exams += 1
            remark_text = f"<font color='#059669'><b>PASS</b></font>"
        else:
            remark_text = f"<font color='#DC2626'><b>FAIL</b></font>"
            
        table_data.append([
            Paragraph(str(r["subject"]), body_style),
            Paragraph(str(r["exam_title"]), body_style),
            Paragraph(str(r["exam_type"]), body_style),
            Paragraph(f"{max_m:.0f}", body_center),
            Paragraph(f"{pass_m:.0f}", body_center),
            Paragraph(f"{obt_m:.1f}", body_center_bold),
            Paragraph(f"{pct:.1f}%", body_center),
            Paragraph(str(r["grade"]), body_center_bold),
            Paragraph(remark_text, body_center)
        ])
        
    results_table = Table(table_data, colWidths=[1.2*inch, 1.8*inch, 0.9*inch, 0.5*inch, 0.5*inch, 0.9*inch, 0.6*inch, 0.5*inch, 0.6*inch])
    results_table.setStyle(TableStyle([
        ('VALIGN', (0, 0), (-1, -1), 'MIDDLE'),
        ('BACKGROUND', (0, 0), (-1, 0), C_BRAND_LIGHT),
        ('GRID', (0, 0), (-1, -1), 0.5, C_BORDER),
        ('BOTTOMPADDING', (0, 0), (-1, -1), 5),
        ('TOPPADDING', (0, 0), (-1, -1), 5),
        ('LEFTPADDING', (0, 0), (-1, -1), 4),
        ('RIGHTPADDING', (0, 0), (-1, -1), 4),
    ]))
    
    story.append(Paragraph("Academic Performance Ledger", section_title))
    story.append(results_table)
    story.append(Spacer(1, 10))

    # Summary table
    agg_pct = (total_obtained / total_max * 100) if total_max > 0 else 0.0
    final_grade = _calculate_grade(agg_pct)
    final_status = "PASSED" if passed_exams == total_exams else "PROMOTED WITH FAILURES" if passed_exams > 0 else "FAILED"
    
    summary_data = [
        [
            Paragraph("<b>Total Exams:</b>", body_style), Paragraph(str(total_exams), body_bold),
            Paragraph("<b>Aggregate Percentage:</b>", body_style), Paragraph(f"{agg_pct:.2f}%", body_bold)
        ],
        [
            Paragraph("<b>Total Maximum Marks:</b>", body_style), Paragraph(f"{total_max:.0f}", body_bold),
            Paragraph("<b>Overall Grade:</b>", body_style), Paragraph(final_grade, body_bold)
        ],
        [
            Paragraph("<b>Total Marks Obtained:</b>", body_style), Paragraph(f"{total_obtained:.1f}", body_bold),
            Paragraph("<b>Result Status:</b>", body_style), Paragraph(f"<font color='{'#059669' if final_status == 'PASSED' else '#DC2626'}'><b>{final_status}</b></font>", body_bold)
        ]
    ]
    
    summary_table = Table(summary_data, colWidths=[1.8*inch, 1.8*inch, 1.8*inch, 2.1*inch])
    summary_table.setStyle(TableStyle([
        ('BACKGROUND', (0, 0), (-1, -1), colors.HexColor("#F8FAFC")),
        ('BOX', (0, 0), (-1, -1), 1, C_BORDER),
        ('ALIGN', (0, 0), (-1, -1), 'LEFT'),
        ('VALIGN', (0, 0), (-1, -1), 'MIDDLE'),
        ('BOTTOMPADDING', (0, 0), (-1, -1), 5),
        ('TOPPADDING', (0, 0), (-1, -1), 5),
        ('LEFTPADDING', (0, 0), (-1, -1), 8),
        ('RIGHTPADDING', (0, 0), (-1, -1), 8),
    ]))
    story.append(Paragraph("Consolidated Academic Summary", section_title))
    story.append(summary_table)
    story.append(Spacer(1, 30))

    # Signatures
    sig_data = [
        [Paragraph("", body_style), Paragraph("", body_style)],
        [Spacer(1, 25), Spacer(1, 25)],
        [Paragraph("<b>Class Teacher Signature</b>", body_style), Paragraph("<b>Controller of Examinations / Principal</b>", body_right_bold)],
    ]
    sig_table = Table(sig_data, colWidths=[3.75*inch, 3.75*inch])
    sig_table.setStyle(TableStyle([
        ('LINEBELOW', (0, 0), (0, 0), 1, colors.HexColor("#94A3B8")),
        ('LINEBELOW', (1, 0), (1, 0), 1, colors.HexColor("#94A3B8")),
        ('ALIGN', (0, 0), (0, -1), 'LEFT'),
        ('ALIGN', (1, 0), (1, -1), 'RIGHT'),
        ('VALIGN', (0, 0), (-1, -1), 'BOTTOM'),
        ('LEFTPADDING', (0, 0), (-1, -1), 0),
        ('RIGHTPADDING', (0, 0), (-1, -1), 0),
    ]))
    story.append(sig_table)

    doc.build(story)
    buffer.seek(0)
    
    clean_name = profile.get('full_name', 'Student').replace(' ', '_')
    filename = f"ReportCard_{clean_name}.pdf"
    
    return StreamingResponse(
        buffer,
        media_type="application/pdf",
        headers={
            "Content-Disposition": f"attachment; filename={filename}"
        }
    )


async def _auto_publish_scheduled_exams(sb, institute_id: str):
    from datetime import datetime, timezone
    try:
        now = datetime.now(timezone.utc).isoformat()
        # Update 1: release_time is not null and release_time <= now
        await sb.table("exams")\
            .update({"status": "published"})\
            .eq("institute_id", institute_id)\
            .in_("status", ["scheduled", "ready"])\
            .not_is("release_time", "null")\
            .lte("release_time", now)\
            .aexecute()
            
        # Update 2: release_time is null and start_time is not null and start_time <= now
        await sb.table("exams")\
            .update({"status": "published"})\
            .eq("institute_id", institute_id)\
            .in_("status", ["scheduled", "ready"])\
            .is_("release_time", "null")\
            .not_is("start_time", "null")\
            .lte("start_time", now)\
            .aexecute()
    except Exception as e:
        print(f"Error auto-publishing exams in backend: {e}", flush=True)


@router.get("/exams")
async def student_exams(
    status_tab: str = Query("all"),
    type: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    search: Optional[str] = Query(""),
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    sort_by: str = Query("date"),
    sort_order: str = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(50, ge=1, le=100),
    user=Depends(require_student),
    institute_id=Depends(require_institute_id),
):
    """Retrieve student-eligible published/scheduled examinations via PostgreSQL stored procedure."""
    res = await call_sp(
        "fn_get_student_exams_portal",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::DATE, %s::DATE, %s, %s, %s, %s",
        (
            institute_id,
            user["id"],
            status_tab or "all",
            type or None,
            status or None,
            (search or "").strip(),
            start_date or None,
            end_date or None,
            sort_by or "date",
            sort_order or "desc",
            page,
            page_size,
        ),
    )
    if not res:
        res = {
            "exams": [],
            "total_count": 0,
            "page": page,
            "page_size": page_size,
            "total_pages": 1,
            "tab_counts": {"all": 0, "upcoming": 0, "ongoing": 0, "completed": 0},
            "kpis": {},
            "calendar_dates": [],
            "types": [],
        }
    return {"success": True, "institute_id": institute_id, "data": res}


@router.get("/homework")
async def student_homework(status: str = "all", user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    student_class = user.get("class")
    if not student_class:
        return {"success": True, "institute_id": institute_id, "data": {"homework": []}}
    
    # Parallelize homework and submissions
    hw_task = sb.table("homework").select("*, subjects(name, icon)").eq("institute_id", institute_id).eq("class", student_class).eq("status", "active").order("due_date").aexecute()
    sub_task = sb.table("homework_submissions").select("homework_id, status, marks, grade, teacher_remarks, attachment_url, submission_text, submitted_at").eq("student_id", user["id"]).aexecute()
    
    hw_res, sub_res = await asyncio.gather(hw_task, sub_task)
    homework = hw_res.data or []
    submissions = sub_res.data or []
    
    sub_map = {s["homework_id"]: s for s in submissions}
    filtered = []
    for hw in homework:
        sub = sub_map.get(hw["id"])
        
        # Resolve subjects mapping
        subj = hw.get("subjects") or {}
        hw["subject"] = subj.get("name", "Unknown")
        hw["subject_icon"] = subj.get("icon", "📚")
        
        # Resolve status, marks, details to match Flutter models
        hw["status"] = sub["status"] if sub else "pending"
        hw["submission_status"] = sub["status"] if sub else None
        hw["marks_obtained"] = sub.get("marks") if sub else None
        hw["marks"] = sub.get("marks") if sub else None
        hw["grade"] = sub.get("grade") if sub else None
        hw["teacher_remarks"] = sub.get("teacher_remarks") if sub else None
        hw["submission_url"] = sub.get("attachment_url") if sub else None
        hw["submission_text"] = sub.get("submission_text") if sub else None
        hw["submitted_at"] = sub.get("submitted_at") if sub else None
        attachments = hw.get("attachments")
        if attachments:
            if isinstance(attachments, list) and len(attachments) > 0:
                hw["attachment_url"] = attachments[0]
            elif isinstance(attachments, str):
                hw["attachment_url"] = attachments
            else:
                hw["attachment_url"] = None
        else:
            hw["attachment_url"] = None
        
        # Filter by status parameter (pending, submitted, graded)
        if status == "all" or (status == "pending" and (not sub or sub["status"] == "returned")) or (status == "submitted" and sub and sub["status"] == "submitted") or (status == "graded" and sub and sub["status"] == "graded"):
            filtered.append(hw)
            
    return {"success": True, "institute_id": institute_id, "data": {"homework": filtered}}


@router.post("/homework/submit")
async def submit_homework_body(request: dict, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    return await submit_homework(homework_id=None, request=request, user=user, institute_id=institute_id)


@router.post("/homework/{homework_id}/submit")
async def submit_homework(homework_id: Optional[str] = None, request: Optional[dict] = None, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    request = request or {}
    sb = get_supabase()
    hw_id = homework_id or request.get("homework_id")
    if not hw_id:
        return {"success": False, "message": "Missing homework_id"}
        
    existing = await sb.table("homework_submissions").select("id, status, homework(due_date)").eq("homework_id", hw_id).eq("student_id", user["id"]).maybe_single().aexecute()
    
    attachment = request.get("attachment_url") or request.get("file_url")
    text = request.get("submission_text", "")
    
    if existing.data:
        sub = existing.data
        status_val = sub.get("status") or ""
        homework_dict = sub.get("homework") or {}
        due_date_str = homework_dict.get("due_date")
        
        is_due_over = False
        if due_date_str:
            try:
                due_date = datetime.strptime(due_date_str, "%Y-%m-%d").date()
                if due_date < datetime.now(timezone.utc).date():
                    is_due_over = True
            except Exception:
                pass
        
        can_update = False
        if status_val == "returned":
            can_update = True
        elif status_val == "submitted" and not is_due_over:
            can_update = True
            
        if can_update:
            await sb.table("homework_submissions").update({
                "submission_text": text,
                "attachment_url": attachment,
                "submitted_at": datetime.now(timezone.utc).isoformat(),
                "status": "submitted",
                "grade": None,
                "marks": None,
                "teacher_remarks": None,
                "graded_by": None,
                "graded_at": None
            }).eq("id", sub["id"]).aexecute()
            return {"success": True, "institute_id": institute_id, "message": "Homework submission updated successfully"}
        else:
            if status_val == "graded":
                return {"success": False, "message": "This homework has already been graded and cannot be updated"}
            elif is_due_over:
                return {"success": False, "message": "Due date is over; you cannot update this submission"}
            else:
                return {"success": False, "message": "Already submitted"}
        
    await sb.table("homework_submissions").insert({
        "institute_id": institute_id, 
        "homework_id": hw_id, 
        "student_id": user["id"], 
        "submission_text": text, 
        "attachment_url": attachment, 
        "status": "submitted"
    }).aexecute()
    
    try:
        await sb.rpc("update_student_xp", {"p_institute_id": institute_id, "p_student_id": user["id"], "p_xp_to_add": 50, "p_action": "homework_submission"}).aexecute()
    except Exception:
        pass
        
    return {"success": True, "institute_id": institute_id, "message": "Homework submitted! +50 XP"}


@router.get("/attendance")
async def student_attendance(
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
    month: Optional[int] = None,
    year: Optional[int] = None,
    status_filter: str = "ALL",
    subject_id: Optional[str] = None,
    search: str = "",
    page: int = 1,
    page_size: int = 20,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Unified Student Attendance Portal backed by PostgreSQL stored procedure (synced with Admin Attendance Management & Leave)."""
    res = await call_sp(
        "fn_get_student_attendance_portal",
        "%s::UUID, %s::UUID, %s::DATE, %s::DATE, %s::INT, %s::INT, %s, %s::UUID, %s, %s::INT, %s::INT",
        (
            institute_id,
            user["id"],
            start_date or None,
            end_date or None,
            month,
            year,
            (status_filter or "ALL").strip(),
            subject_id or None,
            (search or "").strip(),
            page,
            page_size,
        ),
    )
    if not res or not res.get("success"):
        raise HTTPException(
            status_code=404,
            detail=(res or {}).get("error", "Attendance portal unavailable for this student"),
        )
    data = res.get("data") if isinstance(res.get("data"), dict) else res
    return {"success": True, "institute_id": institute_id, "data": data}


@router.post("/attendance/correction-requests")
async def student_submit_attendance_correction(
    request: dict,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Submit an attendance correction/regularization request routed directly to Admin Attendance Management."""
    res = await call_sp(
        "fn_submit_attendance_correction_request",
        "%s::UUID, %s::UUID, %s::DATE, %s, %s::INT, %s::UUID, %s, %s, %s",
        (
            institute_id,
            user["id"],
            request.get("attendance_date"),
            request.get("scope") or "DAILY",
            request.get("period_number"),
            request.get("subject_id") or None,
            request.get("requested_status") or "PRESENT",
            request.get("reason") or "",
            request.get("evidence_url") or None,
        ),
    )
    if not res or not res.get("success"):
        raise HTTPException(
            status_code=400,
            detail=(res or {}).get("error", "Failed to submit correction request"),
        )
    return {"success": True, "institute_id": institute_id, "data": res}


@router.get("/fees")
async def student_fees(
    status: Optional[str] = None,
    academic_year: Optional[str] = None,
    fee_type: Optional[str] = None,
    search: Optional[str] = None,
    from_date: Optional[str] = None,
    to_date: Optional[str] = None,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Unified Student Fee Portal backed 100% by PostgreSQL stored procedure (synced with Admin Student Fee Management)."""
    portal = await call_sp(
        "fn_get_student_fee_portal",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::DATE, %s::DATE",
        (
            institute_id,
            user["id"],
            academic_year or None,
            status or "ALL",
            fee_type or "ALL",
            (search or "").strip(),
            from_date or None,
            to_date or None,
        ),
    )
    if not portal or not portal.get("success"):
        return {
            "success": True,
            "institute_id": institute_id,
            "data": {
                "total_outstanding": 0.0,
                "total_paid": 0.0,
                "fees": [],
                "invoices": [],
                "pending_fees": [],
                "pending_invoices": [],
                "recent_payments": [],
                "payments": [],
                "concessions": [],
                "penalties": [],
                "refunds": [],
                "audit_logs": [],
                "summary": {},
            },
        }

    summary = portal.get("summary") or {}
    invoices = portal.get("invoices") or []
    pending_invoices = portal.get("pending_invoices") or []
    payments = portal.get("payments") or []

    payload = {
        **portal,
        "total_outstanding": float(summary.get("total_outstanding", 0.0)),
        "total_paid": float(summary.get("total_paid", 0.0)),
        "fees": invoices,
        "pending_fees": pending_invoices,
        "recent_payments": payments[:5],
    }
    return {"success": True, "institute_id": institute_id, "data": payload}


@router.post("/fees/pay")
async def student_self_pay_fees(
    body: dict,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Student self-payment (single or multi-invoice, instant or UTR verification) via stored procedure."""
    raw_ids = body.get("invoice_ids")
    inv_ids = []
    if isinstance(raw_ids, list):
        inv_ids = [str(x).strip() for x in raw_ids if str(x).strip()]
    elif body.get("invoice_id"):
        inv_ids = [str(body.get("invoice_id")).strip()]

    try:
        amount = float(body.get("amount") or 0)
    except Exception:
        amount = 0.0

    payment_method = (body.get("payment_method") or "UPI").strip()
    tx_ref = (body.get("transaction_reference") or "").strip() or None
    remarks = (body.get("remarks") or "").strip() or None
    submit_verif = bool(body.get("submit_for_verification", True))
    if (user.get("role") or "").lower() == "student":
        # Students cannot mark external payments settled without verification unless verified via gateway webhook/admin
        submit_verif = True

    res = await call_sp(
        "fn_student_self_pay_fees",
        "%s::UUID, %s::UUID, %s::UUID[], %s::NUMERIC, %s, %s, %s, %s::BOOLEAN",
        (
            institute_id,
            user["id"],
            inv_ids or None,
            amount,
            payment_method,
            tx_ref,
            remarks,
            submit_verif,
        ),
    )
    if not res or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("message", "Unable to process fee payment"))
    return res


@router.post("/fees/settle-advance")
async def student_settle_advance_credit(
    body: Optional[dict] = None,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Settle student's open invoice(s) using their available Advance Credit Wallet via stored procedure."""
    body = body or {}
    invoice_id = (body.get("invoice_id") or "").strip() or None
    user_name = user.get("full_name") or "Student"
    user_email = user.get("email") or ""
    user_role = user.get("role") or "student"

    if invoice_id:
        # Verify ownership using student portal SP (zero direct SQL)
        portal = await call_sp(
            "fn_get_student_fee_portal",
            "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::DATE, %s::DATE",
            (institute_id, user["id"], "ALL", "ALL", "ALL", "", None, None),
        )
        owned = any(str(inv.get("id")) == invoice_id for inv in ((portal or {}).get("pending_invoices") or []))
        if not owned:
            raise HTTPException(status_code=403, detail="Invoice not found or not owned by your account")
        res = await call_sp(
            "fn_settle_invoice_from_advance",
            "%s::UUID, %s::UUID, %s::UUID, %s, %s, %s",
            (institute_id, invoice_id, user["id"], user_name, user_email, user_role),
        )
    else:
        res = await call_sp(
            "fn_settle_student_invoices_from_advance",
            "%s::UUID, %s::UUID, %s::UUID, %s, %s, %s",
            (institute_id, user["id"], user["id"], user_name, user_email, user_role),
        )

    if not res or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("message", "Unable to settle from advance credit"))
    return res


@router.post("/fees/payment-intents")
async def create_student_portal_payment_intent(
    body: dict,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Generate dynamic UPI QR intent strictly scoped to the logged-in student."""
    from app.api.payments_management import CreatePaymentIntentPayload, create_student_fee_payment_intent

    raw_ids = body.get("invoice_ids")
    inv_ids = [str(x).strip() for x in raw_ids if str(x).strip()] if isinstance(raw_ids, list) else None

    payload = CreatePaymentIntentPayload(
        student_id=str(user["id"]),
        invoice_id=(body.get("invoice_id") or None),
        invoice_ids=inv_ids or None,
        amount=float(body.get("amount") or 0),
        payment_method=str(body.get("payment_method") or "UPI"),
        notes=body.get("notes") or "Student Portal Online Fee Payment",
    )
    scoped_user = {**user, "institute_id": institute_id, "home_institute_id": institute_id, "effective_institute_id": institute_id}
    return await create_student_fee_payment_intent(payload=payload, current_user=scoped_user)


@router.get("/fees/payment-intents/{intent_id}/status")
async def get_student_portal_payment_intent_status(
    intent_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Poll dynamic UPI QR intent status for the logged-in student."""
    from app.api.payments_management import get_payment_intent_status

    scoped_user = {**user, "institute_id": institute_id, "home_institute_id": institute_id, "effective_institute_id": institute_id}
    return await get_payment_intent_status(intent_id=intent_id, current_user=scoped_user)


@router.post("/fees/payment-intents/{intent_id}/submit-utr")
async def submit_student_portal_utr(
    intent_id: str,
    body: dict,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Submit 12-digit UTR reference from Student Portal via stored procedure."""
    from app.api.payments_management import SubmitUtrPayload, submit_intent_utr

    payload = SubmitUtrPayload(utr_number=str(body.get("utr_number") or ""))
    scoped_user = {**user, "institute_id": institute_id, "home_institute_id": institute_id, "effective_institute_id": institute_id}
    return await submit_intent_utr(intent_id=intent_id, payload=payload, current_user=scoped_user)


@router.get("/transport")
async def student_transport(user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    transport = (
        await sb.table("student_transport")
        .select("*")
        .eq("institute_id", institute_id)
        .eq("student_id", user["id"])
        .maybe_single()
        .aexecute()
    ).data
    if not transport:
        return {"success": True, "institute_id": institute_id, "data": {"route": None, "your_stop": None, "live_location": None}}

    route_id = transport.get("transport_route_id") or transport.get("route_id")
    stop_id = transport.get("transport_stop_id") or transport.get("stop_id")

    route_data = None
    if route_id:
        route_data = (
            await sb.table("transport_routes")
            .select("*")
            .eq("institute_id", institute_id)
            .eq("id", route_id)
            .maybe_single()
            .aexecute()
        ).data

    stop_name = None
    if stop_id:
        stop_row = (
            await sb.table("transport_route_stops")
            .select("stop_name")
            .eq("institute_id", institute_id)
            .eq("id", stop_id)
            .maybe_single()
            .aexecute()
        ).data
        stop_name = stop_row.get("stop_name") if stop_row else None

    bus_location = None
    try:
        if route_data and route_data.get("vehicle_id"):
            veh = (
                await sb.table("vehicles")
                .select("id, current_lat, current_lng, speed, heading, last_ping_at, live_status")
                .eq("institute_id", institute_id)
                .eq("id", route_data["vehicle_id"])
                .maybe_single()
                .aexecute()
            ).data
            if veh and veh.get("current_lat") is not None and veh.get("current_lng") is not None:
                bus_location = {
                    "latitude": float(veh["current_lat"]),
                    "longitude": float(veh["current_lng"]),
                    "speed": float(veh["speed"] or 0),
                    "heading": float(veh["heading"] or 0),
                    "recorded_at": veh.get("last_ping_at"),
                    "live_status": veh.get("live_status") or "offline",
                }
        if bus_location is None and route_id:
            trip_row = (
                await sb.table("vehicle_trips")
                .select("*")
                .eq("institute_id", institute_id)
                .eq("route_id", route_id)
                .order("created_at", ascending=False)
                .limit(1)
                .maybe_single()
                .aexecute()
            ).data
            if trip_row:
                bus_location = trip_row
    except Exception:
        pass

    return {
        "success": True,
        "institute_id": institute_id,
        "data": {
            "route": route_data,
            "your_stop": stop_name,
            "live_location": bus_location,
        },
    }


def _parse_hhmm(value: str | None):
    if not value:
        return None
    for fmt in ("%H:%M:%S", "%H:%M"):
        try:
            return datetime.strptime(value, fmt)
        except Exception:
            continue
    return None


@router.get("/transport/route")
async def get_student_transport_route(user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    from app.services.db_pool import call_sp
    bundle = await call_sp(
        "fn_student_get_transport_bundle",
        "%s::UUID, %s::UUID",
        (institute_id, user["id"]),
    ) or {}
    if isinstance(bundle, str):
        import json as _json
        bundle = _json.loads(bundle)
    if not bundle.get("found"):
        raise HTTPException(status_code=404, detail="No transport route assigned to this student")

    transport = bundle.get("transport") or {}
    route_id = bundle.get("route_id")
    stop_id = bundle.get("stop_id")
    route = bundle.get("route")
    resolved_route_id = bundle.get("resolved_route_id")
    driver = bundle.get("driver")
    vehicle = bundle.get("vehicle")
    stops = bundle.get("stops") or []
    active_trip = bundle.get("active_trip")
    completed_stop_ids = set(bundle.get("completed_stop_ids") or [])
    student_log_status = bundle.get("student_log_status")
    alerts = bundle.get("alerts") or []
    assigned_stop_row = bundle.get("assigned_stop_row")

    live_updates = []
    for alert in alerts:
        created_at_str = alert.get("created_at") or ""
        time_str = ""
        if created_at_str:
            try:
                created_at_dt = datetime.fromisoformat(created_at_str.replace("Z", "+00:00"))
                time_str = created_at_dt.strftime("%I:%M %p")
            except Exception:
                time_str = created_at_str[:16]
        live_updates.append({
            "time": time_str,
            "message": f"{alert['title']}: {alert.get('message', '')}" if alert.get("message") else alert.get("title", ""),
        })

    # Determine student status label cleanly
    raw_live_status = (
        (vehicle.get("live_status") if vehicle else None)
        or (route.get("live_status") if route else None)
        or ("on_route" if active_trip and active_trip.get("status") == "in_progress" else "offline")
    )
    if student_log_status == "picked":
        my_stop_status = "Boarded"
    elif student_log_status == "dropped":
        my_stop_status = "Dropped"
    elif student_log_status == "absent":
        my_stop_status = "Marked Absent"
    elif raw_live_status in ("on_route", "delayed", "returning"):
        my_stop_status = "On the way"
    else:
        my_stop_status = "Scheduled"

    next_stop_name = (route.get("next_stop") if route else None)
    next_order = None
    if next_stop_name:
        for ns in stops:
            if ns.get("stop_name") == next_stop_name:
                next_order = ns.get("stop_order")
                break

    formatted_stops = []
    my_stop_data = None
    for s in stops:
        arrival_time_str = s.get("estimated_arrival") or "07:00 AM"
        parsed_t = _parse_hhmm(arrival_time_str)
        if parsed_t:
            arrival_time_str = parsed_t.strftime("%I:%M %p")

        lat_val = float(s["latitude"]) if s.get("latitude") is not None else None
        lng_val = float(s["longitude"]) if s.get("longitude") is not None else None
        is_completed = str(s["id"]) in completed_stop_ids or (
            next_order is not None and s.get("stop_order") is not None and s["stop_order"] < next_order
        )

        stop_item = {
            "id": s["id"],
            "stop_name": s["stop_name"],
            "arrival_time": arrival_time_str,
            "is_boarded": is_completed,
            "stop_order": s.get("stop_order") or 0,
            "latitude": lat_val,
            "longitude": lng_val,
        }
        formatted_stops.append(stop_item)

        if stop_id and str(s["id"]) == str(stop_id):
            my_stop_data = {
                "stop_name": s["stop_name"],
                "pickup_time": arrival_time_str,
                "distance_km": 0.0,
                "time_minutes": 0,
                "status": my_stop_status,
                "stop_order": s.get("stop_order") or 0,
                "latitude": lat_val,
                "longitude": lng_val,
            }

    if not my_stop_data and assigned_stop_row:
        arr_t = assigned_stop_row.get("estimated_arrival") or "07:00 AM"
        parsed_t = _parse_hhmm(arr_t)
        if parsed_t:
            arr_t = parsed_t.strftime("%I:%M %p")
        my_stop_data = {
            "stop_name": assigned_stop_row.get("stop_name") or "Assigned Stop",
            "pickup_time": arr_t,
            "distance_km": 0.0,
            "time_minutes": 0,
            "status": my_stop_status,
            "stop_order": assigned_stop_row.get("stop_order") or 1,
            "latitude": float(assigned_stop_row["latitude"]) if assigned_stop_row.get("latitude") is not None else None,
            "longitude": float(assigned_stop_row["longitude"]) if assigned_stop_row.get("longitude") is not None else None,
        }

    # Calculate route duration cleanly
    total_duration = 0
    if route:
        start_dt = _parse_hhmm(route.get("start_time"))
        end_dt = _parse_hhmm(route.get("end_time"))
        if start_dt and end_dt:
            diff_min = int((end_dt - start_dt).total_seconds() / 60)
            total_duration = diff_min if diff_min > 0 else 0

    # Resolve live GPS location honestly (no fake fallback coordinates)
    live_location_payload = None
    if vehicle and vehicle.get("current_lat") is not None and vehicle.get("current_lng") is not None:
        live_location_payload = {
            "latitude": float(vehicle["current_lat"]),
            "longitude": float(vehicle["current_lng"]),
            "recorded_at": vehicle.get("last_ping_at") or datetime.now(timezone.utc).isoformat(),
        }
    elif route and route.get("latitude") is not None and route.get("longitude") is not None:
        live_location_payload = {
            "latitude": float(route["latitude"]),
            "longitude": float(route["longitude"]),
            "recorded_at": route.get("updated_at") or datetime.now(timezone.utc).isoformat(),
        }

    return {
        "success": True,
        "data": {
            "route_id": str(resolved_route_id or ""),
            "route_code": (route.get("route_code") if route else "") or "",
            "route_name": (route.get("route_name") if route else "") or "",
            "bus_number": (vehicle.get("vehicle_no") or vehicle.get("registration_no") or vehicle.get("bus_number")) if vehicle else "",
            "driver_name": (driver.get("name") if driver else "") or "",
            "driver_phone": (driver.get("phone") if driver else "") or "",
            "attendant_name": (route.get("assistant_name") if route else None) or "",
            "attendant_phone": (route.get("assistant_phone") if route else None) or "",
            "status": str(raw_live_status).upper(),
            "last_updated": (vehicle.get("last_ping_at") if vehicle else None) or (route.get("updated_at") if route else None),
            "total_distance": float(route.get("distance_km") or 0) if route else 0.0,
            "total_stops": len(formatted_stops),
            "total_duration": total_duration,
            "next_stop": next_stop_name or (my_stop_data["stop_name"] if my_stop_data else ""),
            "next_stop_distance": 0.0,
            "estimated_arrival": (route.get("next_stop_eta") if route else None) or (my_stop_data["pickup_time"] if my_stop_data else ""),
            "time_left_minutes": int((vehicle.get("delay_minutes") if vehicle else None) or (route.get("delay_minutes") if route else 0) or 0),
            "distance_left_km": 0.0,
            "my_stop": my_stop_data,
            "stops": formatted_stops,
            "live_location": live_location_payload,
            "live_updates": live_updates,
        },
    }


@router.post("/transport/issue")
async def report_student_transport_issue(body: dict, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    title = str(body.get("title") or "Student Transport Issue").strip()
    message = str(body.get("message") or "").strip()
    if not message:
        raise HTTPException(status_code=400, detail="Issue description is required")

    transport_row = (
        await sb.table("student_transport")
        .select("route_id, transport_route_id")
        .eq("institute_id", institute_id)
        .eq("student_id", user["id"])
        .maybe_single()
        .aexecute()
    ).data
    route_id = (
        body.get("route_id")
        or (transport_row.get("transport_route_id") or transport_row.get("route_id") if transport_row else None)
    )

    payload = {
        "institute_id": institute_id,
        "alert_type": "student_issue",
        "severity": "warning",
        "title": title,
        "message": f"[{user.get('full_name') or 'Student'}] {message}",
        "is_resolved": False,
        "created_by": user["id"],
        "updated_by": user["id"],
    }
    if route_id:
        payload["route_id"] = route_id

    res = await sb.table("vehicle_live_alerts").insert(payload).aexecute()
    return {"success": True, "data": res.data[0] if res.data else payload}


# ==============================================================================
# ENTERPRISE STUDENT / GUARDIAN TRANSPORT MODULE (SP-BACKED + LIVE WS)
# ==============================================================================

class TransportChangeRequestCreate(BaseModel):
    requested_route_id: str
    requested_stop_id: str
    requested_drop_stop_id: Optional[str] = None
    effective_from: str
    reason: str
    notes: Optional[str] = None
    student_id: Optional[str] = None


class StudentAvailabilityRequest(BaseModel):
    status: str  # 'going' | 'at_stop' | 'not_travelling'
    trip_type: Optional[str] = "pickup"
    service_date: Optional[str] = None
    note: Optional[str] = None
    share_location: bool = False
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    accuracy_m: Optional[float] = None
    student_id: Optional[str] = None


class MarkAlertsReadRequest(BaseModel):
    alert_ids: Optional[List[str]] = None
    student_id: Optional[str] = None


class AlertPreferencesUpdateRequest(BaseModel):
    trip_updates: Optional[bool] = None
    delays: Optional[bool] = None
    route_changes: Optional[bool] = None
    arrival_reminder_minutes: Optional[int] = None
    mute_non_critical: Optional[bool] = None
    emergency_alerts: Optional[bool] = True


async def _resolve_authorized_student(user: dict, institute_id: str, requested_student_id: Optional[str] = None):
    req_sid = None
    if requested_student_id and str(requested_student_id).strip():
        try:
            req_sid = str(uuid.UUID(str(requested_student_id).strip()))
        except Exception:
            raise HTTPException(status_code=400, detail="Invalid student_id format")
    res = await call_sp(
        "fn_resolve_authorized_students",
        "%s::UUID, %s::UUID, %s::UUID",
        (institute_id, user["id"], req_sid),
    )
    if not res or not res.get("success"):
        raise HTTPException(
            status_code=403,
            detail=(res or {}).get("error", "Not authorized to access student transport"),
        )
    return res["student_id"], res.get("wards") or [], res.get("requester_role")


def _sign_bus_pass_token(payload_dict: dict) -> str:
    raw_json = json.dumps(payload_dict, sort_keys=True, separators=(",", ":")).encode("utf-8")
    b64 = base64.urlsafe_b64encode(raw_json).decode("ascii").rstrip("=")
    secret = (settings.JWT_SECRET or "edushamiit-bus-pass-secret").encode("utf-8")
    sig = hmac.new(secret, b64.encode("ascii"), hashlib.sha256).hexdigest()
    return f"{b64}.{sig}"


@router.get("/transport/wards")
async def get_transport_authorized_wards(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    student_id, wards, role = await _resolve_authorized_student(user, institute_id, None)
    return {
        "success": True,
        "data": {
            "default_student_id": student_id,
            "requester_role": role,
            "wards": wards,
        },
    }


async def _fallback_transport_overview(
    institute_id: str,
    student_id: str,
    trip_type: Optional[str] = None,
) -> dict:
    """Resilient direct-SQL fallback for student transport overview when DB SP hits unassigned RECORD."""
    students = await exec_sql(
        "SELECT id, full_name, class, roll_number, phone, avatar_url FROM public.profiles WHERE id = %s::UUID AND institute_id = %s::UUID LIMIT 1",
        (student_id, institute_id),
    )
    if not students:
        raise HTTPException(status_code=404, detail="Student not found")
    stu = students[0]
    stu_obj = {
        "id": str(stu["id"]),
        "full_name": stu.get("full_name") or "",
        "class_name": stu.get("class") or "",
        "roll_number": str(stu.get("roll_number") or ""),
        "avatar_url": stu.get("avatar_url"),
    }

    assigns = await exec_sql(
        "SELECT * FROM public.student_transport WHERE institute_id = %s::UUID AND student_id = %s::UUID LIMIT 1",
        (institute_id, student_id),
    )
    if not assigns:
        return {
            "success": True,
            "assigned": False,
            "student": stu_obj,
            "message": "No institute bus route assigned yet. Contact Transport Office or submit a route request.",
        }

    assign = assigns[0]
    route_id = str(assign.get("transport_route_id") or assign.get("route_id") or "")
    pickup_stop_id = str(assign.get("transport_stop_id") or assign.get("stop_id") or "") or None
    drop_stop_id = str(assign.get("drop_stop_id") or pickup_stop_id or "") or None

    routes = await exec_sql(
        "SELECT * FROM public.transport_routes WHERE (id = %s::UUID OR vehicle_id = %s::UUID) AND institute_id = %s::UUID LIMIT 1",
        (route_id, route_id, institute_id),
    ) if route_id else []
    if not routes:
        return {
            "success": True,
            "assigned": False,
            "student": stu_obj,
            "message": "Assigned bus route is unavailable. Contact Transport Office.",
        }

    route = routes[0]
    route_id = str(route["id"])

    vehicle = None
    if route.get("vehicle_id"):
        v_rows = await exec_sql("SELECT * FROM public.vehicles WHERE id = %s::UUID LIMIT 1", (str(route["vehicle_id"]),))
        vehicle = v_rows[0] if v_rows else None

    driver = None
    if route.get("driver_id"):
        d_rows = await exec_sql(
            """
            SELECT d.*,
                   COALESCE(dp.full_name, d.driver_code, '') AS name,
                   COALESCE(dp.phone, '') AS phone,
                   dp.avatar_url AS photo_url
            FROM public.drivers d
            LEFT JOIN public.profiles dp ON dp.id = d.profile_id
            WHERE d.id = %s::UUID
            LIMIT 1
            """,
            (str(route["driver_id"]),),
        )
        driver = d_rows[0] if d_rows else None

    trips = await exec_sql(
        """
        SELECT * FROM public.vehicle_trips
        WHERE institute_id = %s::UUID AND route_id = %s::UUID
        ORDER BY CASE WHEN status IN ('in_progress', 'paused') THEN 1 ELSE 2 END,
                 updated_at DESC NULLS LAST, created_at DESC
        LIMIT 1
        """,
        (institute_id, route_id),
    )
    trip = trips[0] if trips else None

    direction = (trip_type or (trip.get("trip_type") if trip else None) or "").strip().lower()
    if direction not in ("pickup", "drop"):
        rt = str(route.get("route_type") or "").lower()
        direction = "drop" if ("drop" in rt and "pickup" not in rt) else "pickup"

    stops_rows = await exec_sql(
        """
        SELECT * FROM public.transport_route_stops
        WHERE route_id = %s::UUID AND (status IS NULL OR status != 'Deleted')
        ORDER BY CASE WHEN %s = 'drop' THEN -stop_order ELSE stop_order END ASC
        """,
        (route_id, direction),
    )

    stops_out = []
    my_pickup_name, my_pickup_time, my_pickup_landmark = "Assigned Stop", "--", ""
    my_pickup_lat, my_pickup_lng = None, None
    my_drop_name, my_drop_time = "Assigned Stop", "--"

    def _fmt_t(val):
        if val is None:
            return "--"
        if hasattr(val, "strftime"):
            return val.strftime("%I:%M %p")
        return str(val)

    for idx, s in enumerate(stops_rows, start=1):
        sid = str(s["id"])
        t_fmt = _fmt_t(s.get("estimated_arrival"))
        if pickup_stop_id and sid == pickup_stop_id:
            my_pickup_name = s.get("stop_name") or "Assigned Stop"
            my_pickup_time = t_fmt if t_fmt != "--" else "--"
            my_pickup_landmark = s.get("landmark") or ""
            my_pickup_lat = float(s["latitude"]) if s.get("latitude") is not None else None
            my_pickup_lng = float(s["longitude"]) if s.get("longitude") is not None else None
        if drop_stop_id and sid == drop_stop_id:
            my_drop_name = s.get("stop_name") or "Assigned Stop"
            my_drop_time = t_fmt if t_fmt != "--" else "--"

        stops_out.append({
            "id": sid,
            "stop_name": s.get("stop_name") or "",
            "stop_code": s.get("stop_code") or "",
            "stop_order": s.get("stop_order") or idx,
            "sequence": idx,
            "stop_type": s.get("stop_type") or "Pickup & Drop",
            "landmark": s.get("landmark") or "",
            "scheduled_time": None if t_fmt == "--" else t_fmt,
            "scheduled_time_raw": str(s["estimated_arrival"]) if s.get("estimated_arrival") is not None else None,
            "actual_arrival": None,
            "status": "pending",
            "is_completed": False,
            "is_skipped": False,
            "is_my_stop": sid == (drop_stop_id if direction == "drop" else pickup_stop_id),
            "is_my_pickup_stop": sid == pickup_stop_id,
            "is_my_drop_stop": sid == drop_stop_id,
            "latitude": float(s["latitude"]) if s.get("latitude") is not None else None,
            "longitude": float(s["longitude"]) if s.get("longitude") is not None else None,
            "distance_km": None,
            "eta_minutes": None,
        })

    lat = (
        (vehicle.get("current_lat") if vehicle else None)
        or (trip.get("current_lat") if trip else None)
        or route.get("latitude")
    )
    lng = (
        (vehicle.get("current_lng") if vehicle else None)
        or (trip.get("current_lng") if trip else None)
        or route.get("longitude")
    )

    contacts = await exec_sql(
        """
        SELECT id, title, role_name, phone_number, is_primary, icon_type
        FROM public.emergency_contacts
        WHERE institute_id = %s::UUID OR institute_id IS NULL
        ORDER BY is_primary DESC, created_at ASC
        """,
        (institute_id,),
    )
    updates = await exec_sql(
        """
        SELECT id, title, COALESCE(message, '') AS message, COALESCE(severity, 'info') AS severity,
               COALESCE(alert_type, 'general') AS alert_type, created_at
        FROM public.vehicle_live_alerts
        WHERE institute_id = %s::UUID AND (route_id = %s::UUID OR route_id IS NULL)
        ORDER BY created_at DESC LIMIT 5
        """,
        (institute_id, route_id),
    )

    ist_today = (datetime.now(timezone.utc) + timedelta(hours=5, minutes=30)).date()
    avail_rows = await exec_sql(
        """
        SELECT status, COALESCE(note, '') AS note, share_location, latitude, longitude, location_updated_at
        FROM public.student_transport_availability
        WHERE institute_id = %s::UUID AND student_id = %s::UUID AND service_date = %s::DATE AND trip_type = %s
        LIMIT 1
        """,
        (institute_id, student_id, ist_today, direction),
    )
    avail = avail_rows[0] if avail_rows else {"status": "going", "note": "", "share_location": False}

    trip_status = trip.get("status") if trip else None
    calc_label = "Trip has not started yet"
    calc_sub = f"Scheduled start {_fmt_t(route.get('start_time'))}"
    calc_tone = "neutral"
    calc_code = "trip_not_started"
    if trip_status in ("in_progress", "paused"):
        calc_code = "on_way_to_institute" if direction == "pickup" else "return_trip_started"
        calc_label = "Bus is on the way to Institute" if direction == "pickup" else "Return trip started"
        calc_sub = "Active route"
        calc_tone = "live"
    elif trip_status == "completed":
        calc_code = "trip_completed"
        calc_label = "Trip completed"
        calc_sub = "Completed recently"
        calc_tone = "success"

    return {
        "success": True,
        "assigned": True,
        "student": stu_obj,
        "assignment": {
            "route_id": route_id,
            "pickup_stop_id": pickup_stop_id,
            "drop_stop_id": drop_stop_id,
            "seat_no": assign.get("seat_no"),
            "status": assign.get("status") or "active",
            "pickup_enabled": bool(assign.get("pickup_enabled", True)),
            "drop_enabled": bool(assign.get("drop_enabled", True)),
        },
        "route": {
            "id": route_id,
            "route_code": route.get("route_code") or "",
            "route_name": route.get("route_name") or "",
            "route_type": route.get("route_type") or "Pickup & Drop",
            "distance_km": float(route.get("distance_km") or 0),
            "estimated_duration_mins": 0,
            "start_time": _fmt_t(route.get("start_time")),
            "end_time": _fmt_t(route.get("end_time")),
            "live_status": (vehicle.get("live_status") if vehicle else None) or route.get("live_status") or "offline",
            "next_stop": route.get("next_stop") or "",
            "next_stop_eta": route.get("next_stop_eta") or "",
            "delay_minutes": int((trip.get("delay_minutes") if trip else None) or (vehicle.get("delay_minutes") if vehicle else None) or route.get("delay_minutes") or 0),
            "assistant_name": route.get("assistant_name") or "",
            "assistant_phone": route.get("assistant_phone") or "",
            "total_stops": len(stops_out),
            "completed_stops": 0,
        },
        "vehicle": None if not vehicle else {
            "id": str(vehicle["id"]),
            "bus_number": vehicle.get("bus_number") or vehicle.get("registration_no") or vehicle.get("vehicle_no") or "Institute Bus",
            "registration_no": vehicle.get("registration_no") or vehicle.get("vehicle_no") or "",
            "vehicle_type": vehicle.get("vehicle_type") or "Bus",
            "make_model": vehicle.get("make_model") or vehicle.get("model") or "",
            "seating_capacity": vehicle.get("seating_capacity") or vehicle.get("total_capacity") or 40,
            "live_status": vehicle.get("live_status") or "offline",
            "speed": float(vehicle.get("speed") or 0),
            "heading": float(vehicle.get("heading") or 0),
        },
        "driver": None if not driver else {
            "id": str(driver["id"]),
            "name": driver.get("name") or "",
            "phone": driver.get("phone") or "",
            "license_no": driver.get("license_no") or "",
            "photo_url": driver.get("photo_url"),
            "status": driver.get("status") or "active",
            "can_contact": bool((driver.get("phone") or "").strip()),
        },
        "active_trip": None if not trip else {
            "id": str(trip["id"]),
            "status": trip.get("status"),
            "trip_type": trip.get("trip_type") or direction,
            "scheduled_start": trip.get("scheduled_start").isoformat() if hasattr(trip.get("scheduled_start"), "isoformat") else trip.get("scheduled_start"),
            "actual_start": trip.get("actual_start").isoformat() if hasattr(trip.get("actual_start"), "isoformat") else trip.get("actual_start"),
            "actual_end": trip.get("actual_end").isoformat() if hasattr(trip.get("actual_end"), "isoformat") else trip.get("actual_end"),
            "delay_minutes": int(trip.get("delay_minutes") or 0),
            "bus_position_ratio": float(trip.get("bus_position_ratio") or 0),
            "current_stop_index": int(trip.get("current_stop_index") or 0),
            "elapsed_seconds": int(trip.get("elapsed_seconds") or 0),
        },
        "trip_direction": direction,
        "gps": {
            "latitude": float(lat) if lat is not None else None,
            "longitude": float(lng) if lng is not None else None,
            "speed": float(vehicle.get("speed") or 0) if vehicle else 0.0,
            "heading": float(vehicle.get("heading") or 0) if vehicle else 0.0,
            "last_updated": None,
            "age_seconds": None,
            "is_stale": True,
            "gps_status": "unavailable" if (lat is None or lng is None) else ("live" if trip_status in ("in_progress", "paused") else "offline"),
            "warning_message": "Live GPS signal is unavailable for this bus." if (lat is None or lng is None) else None,
        },
        "calculated_status": {"code": calc_code, "label": calc_label, "sublabel": calc_sub, "tone": calc_tone},
        "eta": {
            "eta_my_stop_minutes": None,
            "eta_institute_minutes": None,
            "next_stop_name": route.get("next_stop") or "",
            "next_stop_eta_minutes": None,
            "distance_to_my_stop_km": None,
            "distance_to_institute_km": None,
            "institute_eta_clock": _fmt_t(route.get("end_time")),
            "last_updated": None,
        },
        "timeline": [
            {"key": "departed", "label": "Departed", "time": _fmt_t(route.get("start_time")), "completed": trip_status in ("in_progress", "paused", "completed"), "active": trip_status in ("in_progress", "paused")},
            {"key": "on_route", "label": "On Route", "time": "--", "completed": trip_status == "completed", "active": trip_status in ("in_progress", "paused")},
            {"key": "my_stop", "label": "My Stop", "time": f"~ {my_pickup_time}" if my_pickup_time != "--" else "--", "completed": trip_status == "completed", "active": False},
            {"key": "institute", "label": "Institute", "time": _fmt_t(route.get("end_time")), "completed": trip_status == "completed", "active": False},
        ],
        "my_stop_card": {
            "pickup_stop_id": pickup_stop_id,
            "pickup_stop_name": my_pickup_name,
            "pickup_time": my_pickup_time,
            "drop_stop_id": drop_stop_id,
            "drop_stop_name": my_drop_name or my_pickup_name,
            "drop_time": my_drop_time,
            "landmark": my_pickup_landmark,
            "latitude": my_pickup_lat,
            "longitude": my_pickup_lng,
        },
        "student_trip_status": "yet_to_pick",
        "on_leave_today": False,
        "leave_details": None,
        "availability": avail,
        "stops": stops_out,
        "recent_updates": [
            {
                "id": str(u["id"]),
                "title": u["title"],
                "message": u["message"],
                "severity": u["severity"],
                "alert_type": u["alert_type"],
                "created_at": u["created_at"].isoformat() if hasattr(u.get("created_at"), "isoformat") else u.get("created_at"),
            }
            for u in updates
        ],
        "emergency_contacts": [
            {
                "id": str(c["id"]),
                "title": c["title"],
                "role_name": c["role_name"],
                "phone_number": c["phone_number"],
                "is_primary": c["is_primary"],
                "icon_type": c["icon_type"],
            }
            for c in contacts
        ],
    }


@router.get("/transport/overview")
async def get_student_transport_overview(
    trip_type: Optional[str] = Query(None),
    student_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    resolved_student_id, wards, requester_role = await _resolve_authorized_student(user, institute_id, student_id)
    try:
        res = await call_sp(
            "fn_get_student_transport_overview",
            "%s::UUID, %s::UUID, %s::TEXT",
            (institute_id, resolved_student_id, trip_type),
        )
    except Exception:
        res = await _fallback_transport_overview(institute_id, resolved_student_id, trip_type)
    if not res or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Transport overview unavailable"))
    data = dict(res)
    data["wards"] = wards
    data["requester_role"] = requester_role
    return {"success": True, "institute_id": institute_id, "data": data}


@router.get("/transport/routes")
async def get_student_transport_routes(
    student_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    resolved_student_id, wards, requester_role = await _resolve_authorized_student(user, institute_id, student_id)
    try:
        res = await call_sp(
            "fn_get_student_transport_routes_info",
            "%s::UUID, %s::UUID",
            (institute_id, resolved_student_id),
        )
    except Exception:
        overview = await _fallback_transport_overview(institute_id, resolved_student_id, None)
        avail_routes = await exec_sql(
            """
            SELECT r.id, r.route_code, r.route_name, COALESCE(r.route_type, 'Pickup & Drop') AS route_type,
                   COALESCE(r.distance_km, 0) AS distance_km,
                   COALESCE(NULLIF(v.bus_number, ''), NULLIF(v.registration_no, ''), v.vehicle_no, 'Unassigned') AS bus_number,
                   COALESCE(dp.full_name, d.driver_code, v.driver_name, 'Unassigned') AS driver_name
            FROM public.transport_routes r
            LEFT JOIN public.vehicles v ON v.id = r.vehicle_id
            LEFT JOIN public.drivers d ON d.id = r.driver_id
            LEFT JOIN public.profiles dp ON dp.id = d.profile_id
            WHERE r.institute_id = %s::UUID AND LOWER(COALESCE(r.status, 'active')) IN ('active', 'draft')
            ORDER BY r.route_name ASC
            """,
            (institute_id,),
        )
        for ar in avail_routes:
            ar["id"] = str(ar["id"])
            ar["distance_km"] = float(ar.get("distance_km") or 0)
            stops = await exec_sql(
                """
                SELECT id, stop_name, stop_order, COALESCE(stop_type, 'Pickup & Drop') AS stop_type,
                       estimated_arrival, latitude, longitude
                FROM public.transport_route_stops
                WHERE route_id = %s::UUID AND (status IS NULL OR status != 'Deleted')
                ORDER BY stop_order ASC
                """,
                (ar["id"],),
            )
            ar["stops"] = [
                {
                    "id": str(s["id"]),
                    "stop_name": s["stop_name"],
                    "stop_order": s["stop_order"],
                    "stop_type": s["stop_type"],
                    "scheduled_time": s["estimated_arrival"].strftime("%I:%M %p") if hasattr(s.get("estimated_arrival"), "strftime") else None,
                    "latitude": float(s["latitude"]) if s.get("latitude") is not None else None,
                    "longitude": float(s["longitude"]) if s.get("longitude") is not None else None,
                }
                for s in stops
            ]
        res = {"success": True, "overview": overview, "available_routes": avail_routes, "change_requests": []}
    if not res or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Routes unavailable"))
    data = dict(res)
    data["wards"] = wards
    data["requester_role"] = requester_role
    return {"success": True, "institute_id": institute_id, "data": data}


@router.get("/transport/change-requests")
async def get_student_transport_change_requests(
    student_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    resolved_student_id, _, _ = await _resolve_authorized_student(user, institute_id, student_id)
    try:
        res = await call_sp(
            "fn_get_student_transport_routes_info",
            "%s::UUID, %s::UUID",
            (institute_id, resolved_student_id),
        )
        return {"success": True, "data": (res or {}).get("change_requests") or []}
    except Exception:
        rows = await exec_sql(
            """
            SELECT cr.*, COALESCE(curr_r.route_name, '') AS current_route_name,
                   COALESCE(curr_s.stop_name, '') AS current_stop_name,
                   COALESCE(req_r.route_name, '') AS requested_route_name,
                   COALESCE(req_s.stop_name, '') AS requested_stop_name
            FROM public.student_transport_change_requests cr
            LEFT JOIN public.transport_routes curr_r ON curr_r.id = cr.current_route_id
            LEFT JOIN public.transport_route_stops curr_s ON curr_s.id = cr.current_stop_id
            LEFT JOIN public.transport_routes req_r ON req_r.id = cr.requested_route_id
            LEFT JOIN public.transport_route_stops req_s ON req_s.id = cr.requested_stop_id
            WHERE cr.institute_id = %s::UUID AND cr.student_id = %s::UUID
            ORDER BY cr.created_at DESC
            """,
            (institute_id, resolved_student_id),
        )
        return {"success": True, "data": rows}


@router.post("/transport/change-requests")
async def submit_student_transport_change_request(
    payload: TransportChangeRequestCreate,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    resolved_student_id, _, _ = await _resolve_authorized_student(user, institute_id, payload.student_id)
    try:
        eff_date = date.fromisoformat(payload.effective_from.strip())
    except Exception:
        raise HTTPException(status_code=400, detail="effective_from must be YYYY-MM-DD")

    if not payload.reason or not payload.reason.strip():
        raise HTTPException(status_code=400, detail="Reason is required")

    drop_stop = payload.requested_drop_stop_id or None
    res = await call_sp(
        "fn_submit_transport_change_request",
        "%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::DATE, %s::TEXT, %s::TEXT, %s::UUID",
        (
            institute_id,
            resolved_student_id,
            user["id"],
            payload.requested_route_id,
            payload.requested_stop_id,
            eff_date,
            payload.reason.strip(),
            payload.notes.strip() if payload.notes else None,
            drop_stop,
        ),
    )
    if not res or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to submit route change request"))

    try:
        from app.services.transport_ws import transport_ws_manager
        await transport_ws_manager.broadcast_event(
            payload.requested_route_id,
            "change_request_submitted",
            res.get("data") or {},
        )
    except Exception:
        pass

    return {"success": True, "message": res.get("message"), "data": res.get("data")}


@router.get("/transport/schedule")
async def get_student_transport_schedule(
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    student_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    resolved_student_id, wards, requester_role = await _resolve_authorized_student(user, institute_id, student_id)
    ist_today = (datetime.now(timezone.utc) + timedelta(hours=5, minutes=30)).date()
    try:
        sd = date.fromisoformat(start_date) if start_date else ist_today
        ed = date.fromisoformat(end_date) if end_date else (sd + timedelta(days=6))
    except Exception:
        raise HTTPException(status_code=400, detail="Dates must be YYYY-MM-DD")

    try:
        res = await call_sp(
            "fn_get_student_transport_schedule",
            "%s::UUID, %s::UUID, %s::DATE, %s::DATE",
            (institute_id, resolved_student_id, sd, ed),
        )
    except Exception:
        overview = await _fallback_transport_overview(institute_id, resolved_student_id, None)
        days = []
        if overview.get("assigned"):
            cur = sd
            route_info = overview.get("route") or {}
            my_stop = overview.get("my_stop_card") or {}
            bus_lbl = (overview.get("vehicle") or {}).get("bus_number") or "Assigned Bus"
            drv_name = (overview.get("driver") or {}).get("name") or ""
            while cur <= ed:
                is_sun = cur.weekday() == 6
                days.append({
                    "date": cur.isoformat(),
                    "day_name": cur.strftime("%a"),
                    "day_status": "weekly_off" if is_sun else "operational",
                    "academic_label": "Sunday / Weekly Off" if is_sun else "Operational",
                    "is_operational": not is_sun,
                    "on_leave": False,
                    "availability_status": "going",
                    "bus_number": bus_lbl,
                    "driver_name": drv_name,
                    "route_name": route_info.get("route_name") or "",
                    "pickup_summary": None if is_sun else {
                        "enabled": True,
                        "stop_name": my_stop.get("pickup_stop_name") or "Assigned Stop",
                        "time": my_stop.get("pickup_time") or "--",
                        "direction": "Home -> Institute",
                        "start_time": route_info.get("start_time") or "06:30 AM",
                        "end_time": route_info.get("end_time") or "07:30 AM",
                        "stops": [],
                    },
                    "drop_summary": None if is_sun else {
                        "enabled": True,
                        "stop_name": my_stop.get("drop_stop_name") or "Assigned Stop",
                        "time": my_stop.get("drop_time") or "--",
                        "direction": "Institute -> Home",
                        "start_time": "03:10 PM",
                        "end_time": "04:00 PM",
                        "stops": [],
                    },
                })
                cur += timedelta(days=1)
        res = {
            "success": True,
            "assigned": bool(overview.get("assigned")),
            "route_id": (overview.get("route") or {}).get("id"),
            "route_name": (overview.get("route") or {}).get("route_name") or "",
            "notice": "Schedule reflects official Transport Routes.",
            "days": days,
        }

    if not res or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to load transport schedule"))

    data = dict(res)
    data["wards"] = wards
    data["requester_role"] = requester_role
    return {"success": True, "institute_id": institute_id, "data": data}


@router.get("/transport/my-bus")
async def get_student_my_bus(
    student_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    resolved_student_id, wards, requester_role = await _resolve_authorized_student(user, institute_id, student_id)
    try:
        res = await call_sp(
            "fn_get_student_my_bus_and_pass",
            "%s::UUID, %s::UUID",
            (institute_id, resolved_student_id),
        )
    except Exception:
        ov = await _fallback_transport_overview(institute_id, resolved_student_id, None)
        res = {
            "success": True,
            "assigned": bool(ov.get("assigned")),
            "institute_name": "EduSHAMIIT",
            "overview": ov,
            "vehicle_details": ov.get("vehicle"),
            "driver_details": ov.get("driver"),
            "attendant_details": {
                "name": (ov.get("route") or {}).get("assistant_name") or "",
                "phone": (ov.get("route") or {}).get("assistant_phone") or "",
                "assigned": bool(((ov.get("route") or {}).get("assistant_name") or "").strip()),
            },
        }
    if not res or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Bus profile unavailable"))
    data = dict(res)
    data["wards"] = wards
    data["requester_role"] = requester_role
    return {"success": True, "institute_id": institute_id, "data": data}


@router.get("/transport/bus-pass")
async def get_student_bus_pass(
    student_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    resolved_student_id, _, _ = await _resolve_authorized_student(user, institute_id, student_id)
    try:
        res = await call_sp(
            "fn_get_student_my_bus_and_pass",
            "%s::UUID, %s::UUID",
            (institute_id, resolved_student_id),
        )
    except Exception:
        ov = await _fallback_transport_overview(institute_id, resolved_student_id, None)
        res = {"success": True, "assigned": bool(ov.get("assigned")), "institute_name": "EduSHAMIIT", "overview": ov, "vehicle_details": ov.get("vehicle")}
    if not res or not res.get("success") or not res.get("assigned"):
        raise HTTPException(status_code=404, detail="No active transport pass assigned")

    overview = res.get("overview") or {}
    assignment = overview.get("assignment") or {}
    stu = overview.get("student") or {}
    route = overview.get("route") or {}
    vehicle = res.get("vehicle_details") or {}
    my_stop = overview.get("my_stop_card") or {}

    now_utc = datetime.now(timezone.utc)
    expires_at = (now_utc + timedelta(hours=24)).isoformat()
    pass_claims = {
        "v": 1,
        "institute_id": str(institute_id),
        "student_id": str(resolved_student_id),
        "route_id": str(assignment.get("route_id") or ""),
        "stop_id": str(assignment.get("pickup_stop_id") or ""),
        "seat_no": assignment.get("seat_no") or "",
        "exp": int((now_utc + timedelta(hours=24)).timestamp()),
    }
    qr_token = _sign_bus_pass_token(pass_claims)

    return {
        "success": True,
        "data": {
            "pass_code": f"BUS-{str(route.get('route_code') or 'SCH').upper()}-{str(resolved_student_id)[:6].upper()}",
            "qr_token": qr_token,
            "issued_at": now_utc.isoformat(),
            "expires_at": expires_at,
            "institute_name": res.get("institute_name") or "EduSHAMIIT",
            "student_id": resolved_student_id,
            "student_name": stu.get("full_name") or "",
            "class_name": stu.get("class_name") or "",
            "roll_number": stu.get("roll_number") or "",
            "avatar_url": stu.get("avatar_url"),
            "route_name": route.get("route_name") or "",
            "route_code": route.get("route_code") or "",
            "bus_number": vehicle.get("bus_number") or "",
            "pickup_stop_name": my_stop.get("pickup_stop_name") or "",
            "pickup_time": my_stop.get("pickup_time") or "",
            "drop_stop_name": my_stop.get("drop_stop_name") or "",
            "drop_time": my_stop.get("drop_time") or "",
            "seat_no": assignment.get("seat_no") or "",
            "status": assignment.get("status") or "active",
        },
    }


@router.post("/transport/availability")
async def set_student_transport_availability(
    payload: StudentAvailabilityRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    resolved_student_id, _, _ = await _resolve_authorized_student(user, institute_id, payload.student_id)
    svc_date = None
    if payload.service_date:
        try:
            svc_date = date.fromisoformat(payload.service_date)
        except Exception:
            raise HTTPException(status_code=400, detail="service_date must be YYYY-MM-DD")

    res = await call_sp(
        "fn_set_student_trip_availability",
        "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::DATE, %s::TEXT, %s::BOOLEAN, %s::NUMERIC, %s::NUMERIC, %s::NUMERIC",
        (
            institute_id,
            resolved_student_id,
            payload.status,
            payload.trip_type or "pickup",
            svc_date,
            payload.note,
            bool(payload.share_location),
            payload.latitude,
            payload.longitude,
            payload.accuracy_m,
        ),
    )
    if not res or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to update availability"))

    route_id = res.get("route_id")
    if route_id:
        try:
            from app.services.transport_ws import transport_ws_manager
            await transport_ws_manager.broadcast_event(
                str(route_id),
                "student_availability_updated",
                {
                    "student_id": resolved_student_id,
                    "student_name": res.get("student_name"),
                    "trip_id": res.get("trip_id"),
                    "availability": res.get("data"),
                },
            )
        except Exception:
            pass

    return {"success": True, "data": res.get("data"), "trip_id": res.get("trip_id")}


@router.get("/transport/alerts")
async def get_student_transport_alerts(
    category: str = Query("all"),
    limit: int = Query(50),
    student_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    resolved_student_id, _, _ = await _resolve_authorized_student(user, institute_id, student_id)
    res = await call_sp(
        "fn_get_student_transport_alerts",
        "%s::UUID, %s::UUID, %s::UUID, %s::TEXT, %s::INT",
        (institute_id, resolved_student_id, user["id"], category, limit),
    )
    return {"success": True, "data": res or {"unread_count": 0, "items": []}}


@router.post("/transport/alerts/read")
async def mark_student_transport_alerts_read(
    payload: MarkAlertsReadRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    await _resolve_authorized_student(user, institute_id, payload.student_id)
    clean_ids = None
    if payload.alert_ids:
        clean_ids = []
        for aid in payload.alert_ids:
            try:
                clean_ids.append(str(uuid.UUID(str(aid))))
            except Exception:
                pass
        if not clean_ids:
            clean_ids = None
    res = await call_sp(
        "fn_mark_transport_alerts_read",
        "%s::UUID, %s::UUID, %s::UUID[]",
        (institute_id, user["id"], clean_ids),
    )
    return {"success": True, "data": res}


@router.get("/transport/alert-preferences")
async def get_student_transport_alert_prefs(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    await _resolve_authorized_student(user, institute_id, None)
    res = await call_sp(
        "fn_get_or_update_transport_alert_prefs",
        "%s::UUID, %s::UUID, %s::JSONB",
        (institute_id, user["id"], None),
    )
    return {"success": True, "data": (res or {}).get("data")}


@router.put("/transport/alert-preferences")
async def update_student_transport_alert_prefs(
    payload: AlertPreferencesUpdateRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    await _resolve_authorized_student(user, institute_id, None)
    upd = payload.dict(exclude_none=True)
    upd["emergency_alerts"] = True
    res = await call_sp(
        "fn_get_or_update_transport_alert_prefs",
        "%s::UUID, %s::UUID, %s::JSONB",
        (institute_id, user["id"], json.dumps(upd)),
    )
    return {"success": True, "data": (res or {}).get("data")}


@router.get("/notices")
async def student_notices(category: str = "All", user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    
    student_class = user.get("class")
    if not student_class:
        profile_res = await sb.table("profiles").select("class").eq("id", user["id"]).maybe_single().aexecute()
        if profile_res.data:
            student_class = profile_res.data.get("class")
            
    query = sb.table("notices").select("*").eq("institute_id", institute_id).eq("status", "published")
    query = query.or_("target_audience.eq.all,target_audience.eq.students,target_audience.is.null")
        
    if category and category.lower() != "all":
        query = query.ilike("category", category)
        
    raw_notices = (await query.order("published_at", ascending=False).limit(50).aexecute()).data or []
    if student_class:
        notices = [
            n for n in raw_notices
            if not n.get("target_classes") or student_class in (n.get("target_classes") or []) or "all" in (n.get("target_classes") or [])
        ][:20]
    else:
        notices = raw_notices[:20]
    
    # Enrich notices with registrations count and student registration status
    notice_ids = [n["id"] for n in notices if n.get("id")]
    if notice_ids:
        # Fetch registrations for these notices
        reg_res = (await sb.table("notice_registrations")
                   .select("notice_id, student_id")
                   .in_("notice_id", notice_ids)
                   .aexecute()).data or []
        
        # Aggregate registrations count and check if registered
        reg_counts = {}
        my_registrations = set()
        for r in reg_res:
            nid = r.get("notice_id")
            sid = r.get("student_id")
            if nid:
                reg_counts[nid] = reg_counts.get(nid, 0) + 1
                if sid == user["id"]:
                    my_registrations.add(nid)
                    
        for n in notices:
            nid = n.get("id")
            n["registration_count"] = reg_counts.get(nid, 0)
            n["registered"] = nid in my_registrations
    else:
        for n in notices:
            n["registration_count"] = 0
            n["registered"] = False
            
    return {"success": True, "institute_id": institute_id, "data": {"notices": notices}}


@router.post("/notices/{notice_id}/register")
async def register_notice(notice_id: str, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    try:
        # Check if the notice exists and is an Event
        notice_res = await sb.table("notices").select("id, category").eq("id", notice_id).maybe_single().aexecute()
        if not notice_res.data:
            raise HTTPException(status_code=404, detail="Notice not found")
        
        # Check category (allow case-insensitive comparison)
        category = notice_res.data.get("category") or ""
        if category.lower() != "event":
            raise HTTPException(status_code=400, detail="Notice is not an event")

        await sb.table("notice_registrations").insert({
            "institute_id": institute_id, 
            "notice_id": notice_id, 
            "student_id": user["id"],
            "status": "registered"
        }).aexecute()
    except HTTPException:
        raise
    except Exception as e:
        if "23505" in str(e) or "duplicate key" in str(e).lower():
            return {"success": True, "message": "Already registered for this notice"}
        raise HTTPException(status_code=500, detail=f"Registration failed: {str(e)}")
    return {"success": True, "message": "Registered successfully"}



@router.get("/events")
async def student_events(user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    events = (await sb.table("events").select("*").eq("institute_id", institute_id).gte("event_date", datetime.now().date().isoformat()).order("event_date").aexecute()).data
    return {"success": True, "institute_id": institute_id, "data": {"events": events}}


@router.post("/events/{event_id}/register")
async def register_event(event_id: str, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    try:
        await sb.table("event_registrations").insert({
            "institute_id": institute_id, "event_id": event_id, "student_id": user["id"]
        }).aexecute()
        
        # Award XP for event registration/participation
        try:
            from app.services.supabase_client import award_xp
            await award_xp(
                sb, institute_id, user["id"], None, "event_participation", event_id,
                "Registered for event",
                idempotency_key=f"evt:{event_id}:{user['id']}",
                rule_code="STU_EVENT_PARTICIPATION",
            )
        except Exception as e:
            print(f"Error awarding event XP: {str(e)}", flush=True)
            
    except HTTPException:
        raise
    except Exception as e:
        if "23505" in str(e) or "duplicate key" in str(e).lower():
            return {"success": True, "message": "Already registered for this event"}
        raise HTTPException(status_code=500, detail=f"Registration failed: {str(e)}")
    return {"success": True, "message": "Registered successfully"}


@router.get("/achievements")
async def student_achievements(
    exclude_leaderboards: bool = False,
    exclude_history: bool = False,
    user=Depends(get_current_user), 
    institute_id=Depends(require_institute_id)
):
    # Try to load from Redis cache first
    cache_resource = "student_achievements"
    cache_id = f"{user['id']}:{exclude_leaderboards}:{exclude_history}"
    cached_data = await get_cached(institute_id, cache_resource, cache_id)
    if cached_data:
        return cached_data

    sb = get_supabase()
    
    # JIT Evaluate/Update all badges & progress
    from app.services.badge_rules import evaluate_and_update_student_badges
    await evaluate_and_update_student_badges(sb, institute_id, user["id"])
    
    # 1. Fetch student profile details (after potential XP updates!)
    p_res = await sb.table("profiles").select("*").eq("id", user["id"]).single().aexecute()
    profile = p_res.data or {}
    
    # 2. Fetch student achievements & badges
    a_res = await sb.table("student_achievements").select("*, achievements(name, description, icon, rarity, xp_reward)").eq("institute_id", institute_id).eq("student_id", user["id"]).order("earned_at", ascending=False).aexecute()
    earned_list = a_res.data or []
    
    student_xp = profile.get("xp_points", 0)
    
    # Calculate Ranks via database count query (highly scalable)
    class_name = profile.get("class") or ""
    class_rank = 1
    if class_name:
        class_rank_res = await sb.table("profiles").select("id").count("exact").eq("institute_id", institute_id).eq("class", class_name).eq("role", "student").gt("xp_points", student_xp).aexecute()
        class_rank = (class_rank_res.count or 0) + 1
            
    institute_rank_res = await sb.table("profiles").select("id").count("exact").eq("institute_id", institute_id).eq("role", "student").gt("xp_points", student_xp).aexecute()
    institute_rank = (institute_rank_res.count or 0) + 1
            
    # Class Leaderboard (optional on initial dashboard fetch)
    class_leaderboard = []
    if not exclude_leaderboards and class_name:
        class_res = await sb.table("profiles").select("id, full_name, xp_points, learning_streak").eq("institute_id", institute_id).eq("class", class_name).eq("role", "student").order("xp_points", ascending=False).limit(50).aexecute()
        for rank_idx, s in enumerate(class_res.data or []):
            class_leaderboard.append({
                "rank": rank_idx + 1,
                "student_id": s["id"],
                "full_name": s.get("full_name", "Student"),
                "xp_points": s.get("xp_points", 0),
                "learning_streak": s.get("learning_streak", 0)
            })
        
    # Institute Leaderboard (optional on initial dashboard fetch)
    institute_leaderboard = []
    if not exclude_leaderboards:
        institute_res = await sb.table("profiles").select("id, full_name, xp_points, learning_streak").eq("institute_id", institute_id).eq("role", "student").order("xp_points", ascending=False).limit(50).aexecute()
        for rank_idx, s in enumerate(institute_res.data or []):
            institute_leaderboard.append({
                "rank": rank_idx + 1,
                "student_id": s["id"],
                "full_name": s.get("full_name", "Student"),
                "xp_points": s.get("xp_points", 0),
                "learning_streak": s.get("learning_streak", 0)
            })
        
    # Map unlocked and locked achievements
    unlocked_achievements = []
    locked_achievements = []
    
    for row in earned_list:
        ach = row.get("achievements") or {}
        if not ach:
            continue
            
        progress_val = float(row.get("progress") or 0.0)
        is_locked = row.get("earned_at") is None or progress_val < 100.0
        
        item = {
            "id": row.get("achievement_id"),
            "title": ach.get("name", "Badge"),
            "description": ach.get("description", ""),
            "icon": ach.get("icon", "🏆"),
            "rarity": ach.get("rarity", "common"),
            "xp_reward": ach.get("xp_reward", 0),
            "earned_at": row.get("earned_at"),
            "progress": progress_val,
            "is_locked": is_locked
        }
        
        if is_locked:
            locked_achievements.append(item)
        else:
            unlocked_achievements.append(item)
        
    # Fetch recent XP history
    xp_history = []
    if not exclude_history:
        tx_res = await sb.table("xp_transactions").select("*").eq("institute_id", institute_id).eq("student_id", user["id"]).order("created_at", ascending=False).limit(20).aexecute()
        for tx in (tx_res.data or []):
            xp_history.append({
                "id": tx["id"],
                "amount": tx["amount"],
                "source_type": tx["source_type"],
                "description": tx.get("description") or f"Earned XP via {tx['source_type']}",
                "created_at": tx["created_at"]
            })
        
    response_data = {
        "success": True, 
        "institute_id": institute_id, 
        "data": {
            "xp_points": student_xp, 
            "learning_streak": profile.get("learning_streak", 0), 
            "best_streak": profile.get("best_streak", 0),
            "class_rank": class_rank,
            "institute_rank": institute_rank,
            "unlocked_achievements": unlocked_achievements,
            "locked_achievements": locked_achievements,
            "class_leaderboard": class_leaderboard,
            "institute_leaderboard": institute_leaderboard,
            "xp_history": xp_history
        }
    }
    
    # Cache for 60 seconds (1 minute) to speed up sequential refreshes
    await set_cached(institute_id, cache_resource, response_data, cache_id, ttl=60)
    
    return response_data


@router.get("/achievements/xp-history")
async def get_student_xp_history(
    limit: int = 50, 
    offset: int = 0, 
    user=Depends(get_current_user), 
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    res = await sb.table("xp_transactions").select("*").eq("institute_id", institute_id).eq("student_id", user["id"]).order("created_at", ascending=False).limit(limit).offset(offset).aexecute()
    
    tx_list = []
    for tx in (res.data or []):
        tx_list.append({
            "id": tx["id"],
            "amount": tx["amount"],
            "source_type": tx["source_type"],
            "description": tx.get("description") or f"Earned XP via {tx['source_type']}",
            "created_at": tx["created_at"]
        })
    return {"success": True, "data": tx_list}



@router.get("/my-requests")
async def get_student_my_requests(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Unified tracker for all pending/decided student approval requests."""
    from app.services.db_pool import call_sp
    data = await call_sp(
        "fn_student_get_my_requests",
        "%s::UUID, %s::UUID",
        (institute_id, user["id"]),
    ) or {"items": [], "total": 0}
    return {"success": True, "data": data}


@router.get("/hostel/leave-outing")
async def get_student_hostel_outings(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch hostel admission summary & outing/leave requests for logged-in student."""
    from app.services.db_pool import call_sp
    data = await call_sp(
        "fn_student_get_hostel_outings",
        "%s::UUID, %s::UUID",
        (institute_id, user["id"]),
    ) or {"has_hostel_admission": False, "requests": []}
    return {"success": True, "data": data}


@router.post("/hostel/leave-outing")
async def submit_student_hostel_outing(
    request: dict,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Submit a hostel leave or outing request as the logged-in student."""
    from app.services.db_pool import call_sp
    payload = dict(request or {})
    payload["student_id"] = str(user["id"])
    res = await call_sp(
        "fn_hostel_leave_outing_create_or_update",
        "%s::UUID, %s::UUID, %s::JSONB",
        (institute_id, user["id"], json.dumps(payload)),
    ) or {}
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("message") or "Failed to submit hostel outing request")
    try:
        from app.services.notification_hub import emit_role_notifications
        req_obj = res.get("data") if isinstance(res.get("data"), dict) else res
        rid = str((req_obj or {}).get("id") or "")
        await emit_role_notifications(
            institute_id=str(institute_id),
            roles=("owner", "super_admin", "admin", "hostel_warden"),
            title=f"Hostel Outing Request: {user.get('full_name') or 'Student'}",
            message=f"{payload.get('request_type') or 'OUTING'} to {payload.get('destination') or 'campus out'}",
            notif_type="hostel_outing",
            category="Hostel",
            priority="normal",
            reference_id=rid or None,
            reference_type="hostel_leave_outing_request",
            action_url=f"/admin/hostel?tab=outing&request_id={rid}" if rid else "/admin/hostel?tab=outing",
            portal_scope="admin",
            actor_id=str(user["id"]),
            actor_name=user.get("full_name"),
        )
    except Exception:
        pass
    return {"success": True, "data": res}


@router.post("/hostel/leave-outing/{request_id}/cancel")
async def cancel_student_hostel_outing(
    request_id: str,
    request: Optional[dict] = None,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    from app.services.db_pool import call_sp
    from app.services.db_pool import exec_sql
    own = await exec_sql(
        "SELECT student_id::TEXT AS student_id FROM public.hostel_leave_outing_requests WHERE id = %s::UUID AND institute_id = %s::UUID AND deleted_at IS NULL LIMIT 1;",
        (request_id, institute_id),
    ) or []
    if not own or str(own[0].get("student_id")) != str(user["id"]):
        raise HTTPException(status_code=404, detail="Hostel outing request not found")
    res = await call_sp(
        "fn_hostel_leave_outing_cancel",
        "%s::UUID, %s::UUID, %s::UUID, %s::JSONB",
        (institute_id, user["id"], request_id, json.dumps({"reason": (request or {}).get("reason") or "Cancelled by student"})),
    ) or {}
    return {"success": True, "data": res}


@router.post("/leave/apply")
async def apply_leave(request: dict, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    from app.services.db_pool import call_sp
    res = await call_sp(
        "fn_apply_leave_request",
        "%s::UUID, %s::UUID, %s, %s::DATE, %s::DATE, %s, %s, %s, %s, %s::NUMERIC",
        (
            institute_id,
            user["id"],
            request.get("leave_type"),
            request.get("start_date"),
            request.get("end_date"),
            request.get("reason") or "",
            request.get("half_day_type") or "FULL_DAY",
            request.get("attachment_url"),
            request.get("contact_number"),
            request.get("billable_days"),
        ),
    )
    if not res or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("message") or (res or {}).get("error") or "Failed to submit leave")
    return {"success": True, "message": res.get("message") or "Leave application submitted", "data": res.get("data")}


@router.get("/profile")
async def student_profile(user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()

    # Fetch raw profile, stats, and documents concurrently
    profile_task = sb.table("profiles").select("*").eq("id", user["id"]).single().aexecute()
    stats_task = sb.table("student_profile_stats").select(
        "avg_score,attendance_pct,class_rank,badges_count"
    ).eq("student_id", user["id"]).maybe_single().aexecute()
    docs_task = sb.table("documents").select("id, document_type, file_name, file_url, verification_status").eq("user_id", user["id"]).aexecute()

    profile_res, stats_res, docs_res = await asyncio.gather(profile_task, stats_task, docs_task)
    p = profile_res.data or {}
    s = stats_res.data or {}
    docs = docs_res.data or []

    # Build a consistently-named response the Flutter app can rely on
    data = {
        # Identity
        "id":                p.get("id"),
        "name":              p.get("full_name", ""),
        "class":             p.get("class", ""),
        "roll_number":       str(p.get("roll_number", "")),
        "session":           p.get("session", ""),
        "avatar_url":        p.get("avatar_url"),
        # Stats (computed)
        "avg_score":         str(s.get("avg_score", "0")),
        "attendance_pct":    str(s.get("attendance_pct", "0")),
        "rank":              str(s.get("class_rank", "-")),
        "badges":            str(s.get("badges_count", "0")),
        # Personal info
        "gender":            p.get("gender", ""),
        "date_of_birth":     str(p.get("date_of_birth", "")) if p.get("date_of_birth") else "",
        "blood_group":       p.get("blood_group", ""),
        "email":             p.get("email", ""),
        "phone":             p.get("phone", ""),
        "admission_number":  p.get("admission_number", ""),
        "nationality":       p.get("nationality", ""),
        "religion":          p.get("religion", ""),
        "category":          p.get("category", ""),
        "address":           p.get("address", ""),
        "house":             p.get("house", ""),
        # Guardian info
        "father_name":       p.get("father_name", ""),
        "father_occupation": p.get("father_occupation", ""),
        "father_phone":      p.get("father_phone", ""),
        "mother_name":       p.get("mother_name", ""),
        "mother_occupation": p.get("mother_occupation", ""),
        "mother_phone":      p.get("mother_phone", ""),
        "local_guardian":    p.get("local_guardian", ""),
        # XP / gamification
        "xp_points":         p.get("xp_points", 0),
        "learning_streak":   p.get("learning_streak", 0),
        # Documents
        "documents":         docs,
    }
    return {"success": True, "institute_id": institute_id, "data": data}


@router.put("/profile")
async def update_student_profile(request: dict, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    """Update editable profile fields for a student."""
    sb = get_supabase()

    # Allowed editable fields (students cannot change class/roll/session themselves)
    allowed_fields = {
        "full_name", "phone", "email", "address", "blood_group",
        "gender", "date_of_birth", "category",
        "father_name", "father_occupation", "father_phone",
        "mother_name", "mother_occupation", "mother_phone",
        "local_guardian", "nationality", "religion",
    }

    update_data = {k: v for k, v in request.items() if k in allowed_fields}
    if not update_data:
        raise HTTPException(status_code=400, detail="No valid fields provided for update")

    update_data["updated_at"] = datetime.now(timezone.utc).isoformat()

    await sb.table("profiles").update(update_data).eq("id", user["id"]).aexecute()
    return {"success": True, "message": "Profile updated successfully"}


@router.post("/profile/avatar")
async def upload_avatar(
    avatar: UploadFile = File(...),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Upload a profile photo and save the public URL to profiles.avatar_url."""
    image_bytes = await avatar.read()
    if len(image_bytes) == 0:
        raise HTTPException(status_code=400, detail="Empty image file")
    if len(image_bytes) > 5 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="Image too large. Maximum 5 MB.")

    content_type = avatar.content_type or "application/octet-stream"
    if content_type == "application/octet-stream":
        if avatar.filename and avatar.filename.lower().endswith(".png"):
            content_type = "image/png"
        else:
            content_type = "image/jpeg"

    # Determine extension
    ext_map = {"image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "image/gif": "gif"}
    ext = ext_map.get(content_type, "jpg")
    storage_path = f"avatars/{user['id']}.{ext}"

    # Upload to Supabase Storage via REST API
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    storage_url = f"{supabase_url}/storage/v1/object/{storage_path}"
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": content_type,
        "x-upsert": "true",
    }

    async with httpx.AsyncClient(timeout=30.0) as client:
        upload_response = await client.post(storage_url, headers=headers, content=image_bytes)

    if upload_response.status_code not in (200, 201):
        raise HTTPException(
            status_code=500,
            detail=f"Storage upload failed: {upload_response.text}"
        )

    # Build public URL with a cache-busting query parameter
    timestamp = int(datetime.now(timezone.utc).timestamp())
    from app.middleware.auth import get_public_supabase_url
    public_url_base = get_public_supabase_url(supabase_url)
    public_url = f"{public_url_base}/storage/v1/object/public/{storage_path}?t={timestamp}"

    # Persist public URL in profiles
    sb = get_supabase()
    await sb.table("profiles").update({"avatar_url": public_url}).eq("id", user["id"]).aexecute()

    return {"success": True, "data": {"avatar_url": public_url}}


@router.post("/profile/document")
async def upload_document(
    document: UploadFile = File(...),
    document_type: str = Form(...),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Upload a document and add it to the user's documents list."""
    import uuid
    sb = get_supabase()
    
    # 1. Validate file
    if not document.filename:
        raise HTTPException(status_code=400, detail="Filename missing")
    ext = document.filename.split('.')[-1].lower() if '.' in document.filename else ''
    if ext not in ["pdf", "jpg", "jpeg", "png"]:
        raise HTTPException(status_code=400, detail="Invalid file type. Allowed: PDF, JPG, PNG")

    file_bytes = await document.read()
    if len(file_bytes) == 0:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(file_bytes) > 5 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="File too large. Maximum 5 MB.")

    # 2. Upload to Supabase Storage
    doc_id = str(uuid.uuid4())
    storage_path = f"documents/{user['id']}/{doc_id}.{ext}"
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    storage_url = f"{supabase_url}/storage/v1/object/{storage_path}"
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": document.content_type or "application/octet-stream",
        "x-upsert": "true",
    }

    async with httpx.AsyncClient(timeout=30.0) as client:
        upload_response = await client.post(storage_url, headers=headers, content=file_bytes)

    if upload_response.status_code not in (200, 201):
        raise HTTPException(
            status_code=500,
            detail=f"Storage upload failed: {upload_response.text}"
        )

    from app.middleware.auth import get_public_supabase_url
    public_url_base = get_public_supabase_url(supabase_url)
    public_url = f"{public_url_base}/storage/v1/object/public/{storage_path}"

    # 3. Insert into documents table
    doc_data = {
        "id": doc_id,
        "institute_id": institute_id,
        "user_id": user["id"],
        "document_type": document_type,
        "file_name": document.filename,
        "file_url": public_url,
        "verification_status": "pending"
    }
    await sb.table("documents").insert(doc_data).aexecute()

    return {"success": True, "message": "Document uploaded successfully", "data": doc_data}




@router.get("/courses")
async def student_courses(user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    student_class = user.get("class")
    
    # 1. Resolve class from profiles if not in JWT token
    if not student_class:
        profile_res = await sb.table("profiles").select("class").eq("id", user["id"]).maybe_single().aexecute()
        if profile_res.data:
            student_class = profile_res.data.get("class")
            
    # 2. Fetch courses and statistics in parallel
    if student_class:
        subjects_task = sb.table("subjects").select("*").eq("institute_id", institute_id).eq("class", student_class).aexecute()
    else:
        class _EmptyQueryResult:
            data = []

        async def _empty_subjects_result():
            return _EmptyQueryResult()

        subjects_task = _empty_subjects_result()
        
    subs_task = sb.table("exam_submissions").select(
        "score, exams(total_marks, results_published_at, subject_id, subject_name)"
    ).eq("student_id", user["id"]).aexecute()
    
    legacy_task = sb.table("results").select(
        "marks_obtained, total_marks, subject_id, subjects(id, name)"
    ).eq("institute_id", institute_id).eq("student_id", user["id"]).aexecute()
    
    hw_subs_task = sb.table("homework_submissions").select(
        "marks, status, homework(max_marks, subjects(id, name))"
    ).eq("student_id", user["id"]).aexecute()
    
    # Gather in parallel
    if student_class:
        subjects_res, subs_res, legacy_res, hw_subs_res = await asyncio.gather(
            subjects_task, subs_task, legacy_task, hw_subs_task
        )
        
        # Deduplicate subjects by name
        unique_subjects = {}
        for s in (subjects_res.data or []):
            name_lower = s["name"].strip().lower()
            if name_lower not in unique_subjects:
                unique_subjects[name_lower] = s
                
        subject_ids = [s["id"] for s in unique_subjects.values()]
        if subject_ids:
            courses_res = await sb.table("courses").select("*, subjects(*), profiles!teacher_id(full_name)").eq("institute_id", institute_id).in_("subject_id", subject_ids).aexecute()
            db_courses = courses_res.data or []
        else:
            db_courses = []
    else:
        # Fallback if no student_class
        _, subs_res, legacy_res, hw_subs_res = await asyncio.gather(
            subjects_task, subs_task, legacy_task, hw_subs_task
        )
        courses_res = await sb.table("courses").select("*, subjects(*), profiles!teacher_id(full_name)").eq("institute_id", institute_id).aexecute()
        db_courses = courses_res.data or []

    # 3. Compile subject-wise performance averages
    exam_stats = {} # subject_name_lower -> {"score": float, "max": float}
    hw_stats = {} # subject_name_lower -> {"score": float, "max": float}
    
    # Process exam submissions
    for sub in (subs_res.data or []):
        exam = sub.get("exams") or {}
        if not exam.get("results_published_at"):
            continue
        subj = exam.get("subjects") or {}
        subj_name = (exam.get("subject_name") or subj.get("name", "")).strip().lower()
        if subj_name:
            score_val = float(sub.get("score") or 0)
            total_marks = float(exam.get("total_marks") or 100)
            if subj_name not in exam_stats:
                exam_stats[subj_name] = {"score": 0.0, "max": 0.0}
            exam_stats[subj_name]["score"] += score_val
            exam_stats[subj_name]["max"] += total_marks
            
    # Process legacy results
    for r in (legacy_res.data or []):
        subj = r.get("subjects") or {}
        subj_name = subj.get("name") or r.get("subject") or ""
        subj_name = subj_name.strip().lower()
        if subj_name:
            score_val = float(r.get("marks_obtained") or 0)
            total_marks = float(r.get("total_marks") or 100)
            if subj_name not in exam_stats:
                exam_stats[subj_name] = {"score": 0.0, "max": 0.0}
            exam_stats[subj_name]["score"] += score_val
            exam_stats[subj_name]["max"] += total_marks
            
    # Process homework submissions
    for hs in (hw_subs_res.data or []):
        if hs.get("status") == "graded" or hs.get("marks") is not None:
            hw = hs.get("homework") or {}
            subj = hw.get("subjects") or {}
            subj_name = subj.get("name", "").strip().lower()
            if subj_name:
                score_val = float(hs.get("marks") or 0)
                max_marks = float(hw.get("max_marks") or 25)
                if subj_name not in hw_stats:
                    hw_stats[subj_name] = {"score": 0.0, "max": 0.0}
                hw_stats[subj_name]["score"] += score_val
                hw_stats[subj_name]["max"] += max_marks

    # 4. Enhance course data with batched chapter/topic progress (eliminates 3N N+1 loop!)
    progress_by_course = {}
    course_ids = [str(c["id"]) for c in db_courses if c.get("id")]
    if course_ids:
        try:
            progress_by_course = await call_sp(
                "fn_student_courses_progress_batch",
                "%s::UUID, %s::UUID[]",
                (str(user["id"]), course_ids),
            ) or {}
        except Exception as e:
            print(f"Error fetching batched course progress: {str(e)}")

    enhanced_courses = []
    seen_subject_names = set()
    for c in db_courses:
        subj = c.get("subjects") or {}
        subj_name = subj.get("name", "Subject").strip()
        if not subj_name:
            continue
        subj_name_lower = subj_name.lower()
        if subj_name_lower in seen_subject_names:
            continue
        seen_subject_names.add(subj_name_lower)
        
        teacher_name = c.get("profiles", {}).get("full_name") if c.get("profiles") else "Teacher"
        
        # Default metrics derived strictly from verified DB state (no synthetic mock values)
        score = "N/A"
        progress = 0.0
        chapters_count = f"{subj.get('total_chapters', 0)} chapters"
        
        # Calculate combined average score for subject (60% exams, 40% homeworks)
        has_exams = subj_name_lower in exam_stats and exam_stats[subj_name_lower]["max"] > 0
        has_hw = subj_name_lower in hw_stats and hw_stats[subj_name_lower]["max"] > 0
        
        exam_avg = 0.0
        if has_exams:
            exam_avg = (exam_stats[subj_name_lower]["score"] / exam_stats[subj_name_lower]["max"]) * 100
            
        hw_avg = 0.0
        if has_hw:
            hw_avg = (hw_stats[subj_name_lower]["score"] / hw_stats[subj_name_lower]["max"]) * 100
            
        combined_val = None
        if has_exams and has_hw:
            combined_val = (exam_avg * 0.6) + (hw_avg * 0.4)
        elif has_exams:
            combined_val = exam_avg
        elif has_hw:
            combined_val = hw_avg
            
        if combined_val is not None:
            score = f"{int(round(combined_val))}%"

        # Calculate real chapters and progress from batched SP result (zero per-course DB calls)
        prog_row = progress_by_course.get(str(c["id"])) or {}
        real_chapters_count = int(prog_row.get("chapters_count") or 0)
        if real_chapters_count > 0:
            chapters_count = f"{real_chapters_count} chapters"
            real_topics_count = int(prog_row.get("topics_count") or 0)
            if real_topics_count > 0:
                real_completed_count = int(prog_row.get("completed_count") or 0)
                progress = real_completed_count / real_topics_count
            else:
                progress = 0.0

        # Check if high-fidelity mockup columns exist in database record
        db_syllabus_coverage = c.get("syllabus_coverage")
        db_upcoming_topics = c.get("upcoming_topics")
        db_resources_text = c.get("resources_text")
        db_chapters_count = c.get("chapters_count")

        # Static realistic detail data matching the mockup EXACTLY (Fallback logic)
        syllabus_coverage = []
        upcoming_topics = []
        resources_text = ""

        if db_syllabus_coverage or db_upcoming_topics or db_resources_text or db_chapters_count:
            syllabus_coverage = db_syllabus_coverage if db_syllabus_coverage else []
            upcoming_topics = db_upcoming_topics if db_upcoming_topics else []
            resources_text = db_resources_text if db_resources_text else ""
            if db_chapters_count and real_chapters_count == 0:
                chapters_count = db_chapters_count

        if combined_val is not None:
            score = f"{int(round(combined_val))}%"

        enhanced_courses.append({
            "id": c["id"],
            "name": subj_name,
            "teacher": teacher_name,
            "chapters": chapters_count,
            "score": score,
            "progress": progress,
            "icon": subj.get("icon", "📚"),
            "color_hex": subj.get("color", "#4F46E5"),
            "description": c.get("description", ""),
            "syllabus_coverage": syllabus_coverage,
            "upcoming_topics": upcoming_topics,
            "resources_text": resources_text,
        })
        
    return {"success": True, "institute_id": institute_id, "data": {"courses": enhanced_courses}}


@router.get("/courses/{course_id}")
async def student_course_detail_alias(course_id: str, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    res = await student_course_details(course_id, user=user, institute_id=institute_id)
    course = dict((res.get("data") or {}).get("course") or {})
    course["chapters"] = (res.get("data") or {}).get("chapters") or []
    return {"success": True, "data": course}


@router.post("/courses/{course_id}/start")
async def student_start_course(course_id: str, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    course_res = await sb.table("courses").select("id").eq("id", course_id).eq("institute_id", institute_id).maybe_single().aexecute()
    if not course_res.data:
        raise HTTPException(status_code=404, detail="Course not found")
    return {"success": True, "message": "Course started", "course_id": course_id}


@router.get("/live-classes/recordings/{recording_id}")
async def student_get_live_class_recording(recording_id: str, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    rec = await sb.table("live_class_recordings").select("*").eq("id", recording_id).eq("institute_id", institute_id).maybe_single().aexecute()
    if not rec.data:
        raise HTTPException(status_code=404, detail="Recording not found")
    return {"success": True, "data": rec.data}


@router.get("/courses/{course_id}/details")
async def student_course_details(course_id: str, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    # Fetch course first to verify
    course_res = await sb.table("courses").select("*, subjects(*)").eq("id", course_id).eq("institute_id", institute_id).maybe_single().aexecute()
    if not course_res.data:
        raise HTTPException(status_code=404, detail="Course not found")
    
    # Fetch chapters
    chapters_res = await sb.table("course_chapters").select("*").eq("course_id", course_id).eq("institute_id", institute_id).order("chapter_order", ascending=True).aexecute()
    chapters = chapters_res.data or []
    
    # Fetch topics
    if chapters:
        chapter_ids = [c["id"] for c in chapters]
        topics_res = await sb.table("course_topics").select("*").in_("chapter_id", chapter_ids).order("topic_order", ascending=True).aexecute()
        topics = topics_res.data or []
    else:
        topics = []
        
    # Fetch student's progress for these topics
    completed_topics = set()
    if topics:
        topic_ids = [t["id"] for t in topics]
        try:
            progress_res = await sb.table("student_topic_progress")\
                .select("topic_id")\
                .eq("student_id", user["id"])\
                .in_("topic_id", topic_ids)\
                .eq("completed", True)\
                .aexecute()
            if progress_res.data:
                completed_topics = {p["topic_id"] for p in progress_res.data}
        except Exception as e:
            print(f"Error fetching topic progress details: {str(e)}")

    # Map topics to chapters with completed status
    for c in chapters:
        c["topics"] = []
        for t in topics:
            if t["chapter_id"] == c["id"]:
                t_copy = dict(t)
                t_copy["completed"] = t["id"] in completed_topics
                c["topics"].append(t_copy)
        
    return {
        "success": True,
        "data": {
            "course": course_res.data,
            "chapters": chapters
        }
    }


@router.post("/courses/topics/{topic_id}/progress")
async def update_topic_progress(
    topic_id: str,
    request: dict,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id)
):
    completed = request.get("completed", True)
    sb = get_supabase()
    
    # Verify the topic exists
    topic_res = await sb.table("course_topics").select("id").eq("id", topic_id).maybe_single().aexecute()
    if not topic_res.data:
        raise HTTPException(status_code=404, detail="Topic not found")
        
    if completed:
        # Insert or upsert progress record
        progress_data = {
            "institute_id": institute_id,
            "student_id": user["id"],
            "topic_id": topic_id,
            "completed": True,
            "updated_at": "now()"
        }
        res = await sb.table("student_topic_progress").upsert(
            progress_data,
            on_conflict="student_id,topic_id"
        ).aexecute()
    else:
        # Delete progress record
        res = await sb.table("student_topic_progress")\
            .delete()\
            .eq("student_id", user["id"])\
            .eq("topic_id", topic_id)\
            .aexecute()
            
    return {"success": True, "completed": completed}


@router.get("/notifications")
async def student_notifications(
    is_read: str = None,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id)
):
    from app.services.db_pool import exec_sql as _exec_sql
    from app.services.notification_hub import resolve_action_url
    uid = str(user["id"])
    read_filter = ""
    if is_read == "true":
        read_filter = "AND (CASE WHEN n.user_id IS NULL THEN COALESCE(nrr.is_read, FALSE) ELSE COALESCE(n.is_read, FALSE) END) = TRUE"
    elif is_read == "false":
        read_filter = "AND (CASE WHEN n.user_id IS NULL THEN COALESCE(nrr.is_read, FALSE) ELSE COALESCE(n.is_read, FALSE) END) = FALSE"
    rows = await _exec_sql(
        f"""
        SELECT n.*,
               CASE WHEN n.user_id IS NULL THEN COALESCE(nrr.is_read, FALSE) ELSE COALESCE(n.is_read, FALSE) END AS is_read,
               CASE WHEN n.user_id IS NULL AND COALESCE(nrr.status, '') <> '' THEN nrr.status ELSE COALESCE(n.status, 'New') END AS status
        FROM public.notifications n
        LEFT JOIN public.notification_read_receipts nrr
          ON nrr.notification_id = n.id AND nrr.user_id = %s::uuid
        WHERE (n.institute_id IS NULL OR n.institute_id = %s::uuid)
          AND (
              n.user_id = %s::uuid
              OR (n.user_id IS NULL AND NOT COALESCE(nrr.is_dismissed, FALSE) AND LOWER(COALESCE(n.category, '')) IN ('announcement', 'system_alert', 'general'))
          )
          {read_filter}
        ORDER BY n.created_at DESC
        LIMIT 50;
        """,
        (uid, str(institute_id), uid),
    ) or []
    notifications = []
    for r in rows:
        item = {k: (v.isoformat() if hasattr(v, "isoformat") else (str(v) if isinstance(v, __import__("uuid").UUID) else v)) for k, v in r.items()}
        meta = item.get("metadata") if isinstance(item.get("metadata"), dict) else {}
        item["action_url"] = resolve_action_url(
            reference_type=item.get("reference_type"),
            reference_id=item.get("reference_id"),
            notif_type=item.get("type"),
            category=item.get("category"),
            portal_scope="student",
            metadata={"action_url": item.get("action_url"), **meta} if item.get("action_url") and str(item.get("action_url")).startswith("/student") else meta,
        )
        notifications.append(item)
    unread_count = sum(1 for n in notifications if not n.get("is_read", False))
    return {"success": True, "institute_id": institute_id, "data": {"notifications": notifications, "unread_count": unread_count}}


@router.put("/notifications/{notification_id}/read")
@router.patch("/notifications/{notification_id}/read")
async def student_mark_notification_read(notification_id: str, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    from app.services.notification_hub import mark_notification_read_for_user
    await mark_notification_read_for_user(notification_id, str(user["id"]), True, None)
    return {"success": True}


@router.patch("/notifications/read-all")
async def student_mark_all_notifications_read(user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    from app.services.db_pool import exec_sql as _exec_sql
    uid = str(user["id"])
    await _exec_sql(
        "UPDATE public.notifications SET is_read = TRUE, read_at = COALESCE(read_at, NOW()), updated_at = NOW() WHERE user_id = %s::uuid AND COALESCE(is_read, FALSE) = FALSE;",
        (uid,),
        fetch=False,
    )
    await _exec_sql(
        """
        INSERT INTO public.notification_read_receipts (notification_id, user_id, is_read, read_at)
        SELECT n.id, %s::UUID, TRUE, NOW()
        FROM public.notifications n
        WHERE n.user_id IS NULL
          AND (n.institute_id IS NULL OR n.institute_id = %s::uuid)
        ON CONFLICT (notification_id, user_id) DO UPDATE SET is_read = TRUE, read_at = COALESCE(public.notification_read_receipts.read_at, NOW()), updated_at = NOW();
        """,
        (uid, str(institute_id)),
        fetch=False,
    )
    return {"success": True}


@router.delete("/notifications/{notification_id}")
async def student_delete_notification(notification_id: str, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    from app.services.db_pool import exec_sql as _exec_sql
    uid = str(user["id"])
    rows = await _exec_sql("SELECT user_id FROM public.notifications WHERE id = %s::uuid LIMIT 1;", (notification_id,))
    if rows and rows[0].get("user_id") is None:
        await _exec_sql(
            """
            INSERT INTO public.notification_read_receipts (notification_id, user_id, is_read, is_dismissed, read_at)
            VALUES (%s::UUID, %s::UUID, TRUE, TRUE, NOW())
            ON CONFLICT (notification_id, user_id) DO UPDATE SET is_dismissed = TRUE, is_read = TRUE, updated_at = NOW();
            """,
            (notification_id, uid),
            fetch=False,
        )
    else:
        await _exec_sql("DELETE FROM public.notifications WHERE id = %s::uuid AND user_id = %s::uuid;", (notification_id, uid), fetch=False)
    return {"success": True}


@router.get("/live-classes")
async def student_live_classes(user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    student_class = None
    if user.get("role") == "student":
        student_class = user.get("class")
        if not student_class:
            profile_res = await sb.table("profiles").select("class").eq("id", user["id"]).maybe_single().aexecute()
            if profile_res.data:
                student_class = profile_res.data.get("class")
            
    query = (sb.table("live_classes")
               .select("*, subjects(name, icon, color), profiles!teacher_id(full_name), live_class_recordings(duration)")
               .eq("institute_id", institute_id))
    if student_class:
        query = query.eq("target_class", student_class)
    classes = (await query.order("scheduled_at").aexecute()).data or []
               
    live_list = []
    upcoming_list = []
    recorded_list = []
    
    from datetime import datetime, timezone
    now = datetime.now(timezone.utc)
    
    for c in classes:
        subj = c.get("subjects") or {}
        subj_name = subj.get("name", "Subject")
        teacher_name = c.get("profiles", {}).get("full_name") if c.get("profiles") else "Teacher"
        
        status = c.get("status")
        
        # Calculate dynamic times if possible
        started_str = "Started 25 min ago"
        time_str = "2:00 PM"
        time_until_str = "In 1h 30m"
        date_str = "Mar 25 · 45 min"
        
        try:
            scheduled_at_dt = datetime.fromisoformat(c["scheduled_at"].replace("Z", "+00:00"))
            diff = now - scheduled_at_dt
            diff_minutes = int(diff.total_seconds() / 60)
            
            # Format started
            if diff_minutes >= 0:
                started_str = f"Started {diff_minutes} min ago"
            else:
                started_str = f"Starts in {abs(diff_minutes)} min"
                
            # Format time
            time_str = scheduled_at_dt.strftime("%I:%M %p")
            
            # Format timeUntil
            diff_hours = abs(diff.total_seconds()) / 3600
            if diff_hours < 1:
                time_until_str = f"In {int(abs(diff.total_seconds()) / 60)}m"
            else:
                hours_part = int(diff_hours)
                mins_part = int((diff_hours - hours_part) * 60)
                time_until_str = f"In {hours_part}h" if mins_part == 0 else f"In {hours_part}h {mins_part}m"
                
            # Format duration cleanly
            duration_str = None
            recs = c.get("live_class_recordings")
            if recs:
                rec_duration = None
                if isinstance(recs, list) and len(recs) > 0:
                    rec_duration = recs[0].get("duration")
                elif isinstance(recs, dict):
                    rec_duration = recs.get("duration")
                
                if rec_duration is not None:
                    h = rec_duration // 3600
                    m = (rec_duration % 3600) // 60
                    s = rec_duration % 60
                    if h > 0:
                        duration_str = f"{h}h {m}m" if s == 0 else f"{h}h {m}m {s}s"
                    elif m > 0:
                        duration_str = f"{m}m {s}s"
                    else:
                        duration_str = f"{s}s"
            
            if not duration_str:
                duration_str = f"{c.get('duration_minutes', 45)} min"

            # Format date
            date_str = f"{scheduled_at_dt.strftime('%b %d')} · {duration_str}"
        except Exception:
            pass
            
        mapped = {
            "id": c["id"],
            "teacher_id": c.get("teacher_id"),
            "subject": c["title"], # To match mockup "Physics — Optics Chapter 9"
            "subject_name": subj_name,
            "title": c.get("title", ""),
            "description": c.get("description", ""),
            "teacher": teacher_name,
            "started": started_str,
            "viewers": c.get("viewer_count", 0),
            "time": time_str,
            "timeUntil": time_until_str,
            "date": date_str,
            "icon": subj.get("icon", "📚"),
            "color_hex": subj.get("color", "#4F46E5"),
            "isLive": status == "live",
            "type": status,
            "stream_url": c.get("stream_url"),
            "recording_url": c.get("recording_url"),
            "meeting_link": c.get("meeting_link"),
            "platform": c.get("platform", "In-App")
        }
        
        if status == "live":
            live_list.append(mapped)
        elif status == "scheduled":
            upcoming_list.append(mapped)
        elif status in ("recorded", "completed"):
            recorded_list.append(mapped)
            
    return {
        "success": True, 
        "institute_id": institute_id, 
        "data": {
            "live": live_list,
            "upcoming": upcoming_list,
            "recorded": recorded_list
        }
    }


@router.post("/live-classes/{live_class_id}/join")
async def join_live_class(live_class_id: str, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    res = await sb.table("live_classes").select("viewer_count").eq("id", live_class_id).eq("institute_id", institute_id).maybe_single().aexecute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Live class not found in your institute")
    current_viewers = res.data.get("viewer_count") or 0
    await sb.table("live_classes").update({"viewer_count": current_viewers + 1}).eq("id", live_class_id).eq("institute_id", institute_id).aexecute()
    return {"success": True}


@router.post("/live-classes/{live_class_id}/reminder")
async def set_live_class_reminder(live_class_id: str, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    lc_res = await sb.table("live_classes").select("id, title, scheduled_at").eq("id", live_class_id).eq("institute_id", institute_id).maybe_single().aexecute()
    if not lc_res.data:
        raise HTTPException(status_code=404, detail="Live class not found in your institute")
    await sb.table("notifications").insert({
        "user_id": user.get("id"),
        "institute_id": institute_id,
        "title": f"Reminder: {lc_res.data.get('title') or 'Live Class'}",
        "message": f"You set a reminder for live class at {lc_res.data.get('scheduled_at') or 'scheduled time'}.",
        "type": "live_class_reminder",
        "is_read": False,
    }).aexecute()
    return {"success": True, "message": "Reminder saved!"}


@router.get("/live-classes/{live_class_id}/comments")
async def get_live_class_comments(live_class_id: str, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    comments = (await sb.table("live_class_comments")
                .select("*, profiles!user_id(full_name, avatar_url, role)")
                .eq("live_class_id", live_class_id)
                .eq("institute_id", institute_id)
                .order("created_at", ascending=True)
                .aexecute()).data or []
                
    top_level = []
    replies_by_parent = {}
    
    for c in comments:
        prof = c.get("profiles") or {}
        time_str = "Just now"
        try:
            created_at_dt = datetime.fromisoformat(c["created_at"].replace("Z", "+00:00"))
            time_str = created_at_dt.strftime("%b %d, %I:%M %p")
        except Exception:
            pass
            
        mapped = {
            "id": c["id"],
            "user_id": c.get("user_id"),
            "user": prof.get("full_name", "User"),
            "avatar": prof.get("avatar_url") or (prof.get("full_name", "U")[0] if prof.get("full_name") else "U"),
            "text": c["comment"],
            "time": time_str,
            "likes": c.get("likes", 0),
            "pinned": c.get("is_pinned", False),
            "role": prof.get("role", "student"),
            "parent_id": c.get("parent_id"),
            "is_edited": c.get("is_edited", False),
            "replies": []
        }
        
        pid = c.get("parent_id")
        if pid:
            replies_by_parent.setdefault(str(pid), []).append(mapped)
        else:
            top_level.append(mapped)
            
    # Associate replies with parents
    for parent in top_level:
        parent["replies"] = replies_by_parent.get(parent["id"], [])
        
    # Reverse top-level comments so newest threads appear at the top
    top_level.reverse()
    
    return {"success": True, "data": {"comments": top_level}}


@router.post("/live-classes/{live_class_id}/comments")
async def add_live_class_comment(live_class_id: str, request: dict, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    comment_text = request.get("comment")
    if not comment_text:
        raise HTTPException(status_code=400, detail="comment text is required")
        
    user_res = await sb.table("profiles").select("full_name, avatar_url, role").eq("id", user["id"]).single().aexecute()
    prof = user_res.data or {}
    user_role = prof.get("role", "student")
    
    is_pinned = False
    if user_role == "teacher" or user.get("role") == "teacher":
        is_pinned = request.get("is_pinned", False)
        
    parent_id = request.get("parent_id")
        
    data = {
        "institute_id": institute_id,
        "live_class_id": live_class_id,
        "user_id": user["id"],
        "comment": comment_text,
        "is_pinned": is_pinned,
        "likes": 0,
        "parent_id": parent_id,
        "is_edited": False
    }
    res = await sb.table("live_class_comments").insert(data).aexecute()
    new_comment = res.data[0] if res.data else {}
    
    return {
        "success": True, 
        "data": {
            "id": new_comment.get("id"),
            "user_id": user["id"],
            "user": prof.get("full_name", "User"),
            "avatar": prof.get("avatar_url") or (prof.get("full_name", "U")[0] if prof.get("full_name") else "U"),
            "text": comment_text,
            "time": "Just now",
            "likes": 0,
            "pinned": is_pinned,
            "role": user_role,
            "parent_id": parent_id,
            "is_edited": False,
            "replies": []
        }
    }


@router.put("/live-classes/{live_class_id}/comments/{comment_id}")
async def edit_live_class_comment(
    live_class_id: str,
    comment_id: str,
    request: dict,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    comment_text = request.get("comment")
    if not comment_text:
        raise HTTPException(status_code=400, detail="comment text is required")
        
    # 1. Fetch comment to verify owner
    comment_res = await sb.table("live_class_comments").select("*").eq("id", comment_id).maybe_single().aexecute()
    if not comment_res.data:
        raise HTTPException(status_code=404, detail="Comment not found")
        
    comment_data = comment_res.data
    if str(comment_data.get("user_id")) != str(user["id"]):
        raise HTTPException(status_code=403, detail="You can only edit your own comments")
        
    # 2. Update comment text and is_edited
    res = await sb.table("live_class_comments").update({
        "comment": comment_text,
        "is_edited": True
    }).eq("id", comment_id).aexecute()
    
    return {"success": True, "data": res.data[0] if res.data else {}}


@router.delete("/live-classes/{live_class_id}/comments/{comment_id}")
async def delete_live_class_comment(
    live_class_id: str,
    comment_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    
    # 1. Fetch comment to verify permissions
    comment_res = await sb.table("live_class_comments").select("*").eq("id", comment_id).maybe_single().aexecute()
    if not comment_res.data:
        raise HTTPException(status_code=404, detail="Comment not found")
        
    comment_data = comment_res.data
    is_owner = str(comment_data.get("user_id")) == str(user["id"])
    is_teacher = user.get("role") in ("teacher", "admin", "teacher_admin")
    
    if not is_owner:
        raise HTTPException(status_code=403, detail="You do not have permission to delete this comment")
        
    # 2. Delete the comment
    await sb.table("live_class_comments").delete().eq("id", comment_id).aexecute()
    return {"success": True, "message": "Comment deleted successfully"}




@router.get("/leaderboard")
async def student_leaderboard(
    scope: str = "class", 
    limit: int = 50, 
    offset: int = 0, 
    user=Depends(require_student), 
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    student_class = user.get("class")
    if not student_class:
        profile_res = await sb.table("profiles").select("class").eq("id", user["id"]).maybe_single().aexecute()
        if profile_res.data:
            student_class = profile_res.data.get("class")
            
    query = sb.table("profiles").select("id, full_name, xp_points, learning_streak, avatar_url, class").eq("institute_id", institute_id).eq("role", "student").order("xp_points", ascending=False)
    
    if scope == "class" and student_class:
        query = query.eq("class", student_class)
        
    res = await query.limit(limit).offset(offset).aexecute()
    students = res.data or []
    
    leaderboard_data = []
    for idx, s in enumerate(students):
        leaderboard_data.append({
            "rank": offset + idx + 1,
            "student_id": s["id"],
            "full_name": s.get("full_name", "Student"),
            "class_name": s.get("class") or "",
            "xp_points": s.get("xp_points", 0),
            "learning_streak": s.get("learning_streak", 0),
            "avatar_url": s.get("avatar_url")
        })
        
    return {
        "success": True, 
        "institute_id": institute_id, 
        "data": {
            "leaderboard": leaderboard_data, 
            "class": student_class,
            "scope": scope
        }
    }



@router.get("/settings")
async def get_settings(user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    settings = (await sb.table("user_settings").select("*").eq("user_id", user["id"]).maybe_single().aexecute()).data
    return {"success": True, "institute_id": institute_id, "data": settings or {}}


@router.put("/settings")
async def update_settings(request: dict, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    await sb.table("user_settings").upsert({"institute_id": institute_id, "user_id": user["id"], **request}, on_conflict="user_id").aexecute()
    return {"success": True, "message": "Settings updated"}


@router.post("/change-password")
async def change_password(request: dict, user=Depends(get_current_user)):
    current_pw = request.get("currentPassword")
    new_pw = request.get("newPassword")
    
    if not current_pw or not new_pw:
        raise HTTPException(status_code=400, detail="Current and new password required")
        
    sb = get_supabase()
    
    # 1. Get email (fallback if not in token)
    email = user.get("email")
    if not email:
        try:
            profile_res = await sb.table("profiles").select("email").eq("id", user["id"]).maybe_single().aexecute()
            if profile_res.data:
                email = profile_res.data.get("email")
        except Exception as e:
            print(f"Error fetching email fallback: {str(e)}")
            
    if not email:
        raise HTTPException(status_code=400, detail="User email not found")

    # 2. Verify current password by attempting to sign in
    try:
        await sb.auth().sign_in_with_password({
            "email": email,
            "password": current_pw,
        })
    except Exception as e:
        print(f"Password verification failed for {email}: {str(e)}")
        raise HTTPException(status_code=400, detail=f"Current password incorrect: {str(e)}")
        
    # 2. Update to new password
    try:
        # Use the admin update to override password directly
        await sb.auth().admin_update_user(user["id"], {"password": new_pw})
        return {"success": True, "message": "Password changed successfully"}
    except Exception as e:
        print(f"Password update failed: {str(e)}")
        raise HTTPException(status_code=500, detail=f"Failed to update password: {str(e)}")


@router.post("/logout")
async def logout(user=Depends(get_current_user)):
    return {"success": True, "message": "Logged out"}


# ============================================================================
# LIBRARY SYSTEM ENDPOINTS (STUDENT BORROWER ROLE)
# ============================================================================

@router.get("/library")
async def get_student_library_dashboard(
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    from datetime import datetime, timezone
    sb = get_supabase()
    
    # 1. Fetch borrows with books joined
    borrows_res = await sb.table("library_borrows")\
        .select("*, library_books(*)")\
        .eq("institute_id", institute_id)\
        .eq("student_id", user["id"])\
        .order("borrowed_at", ascending=False)\
        .aexecute()
    
    borrows = borrows_res.data or []
    
    # Calculate fine dynamically for overdue, unreturned books
    now_dt = datetime.now(timezone.utc)
    for b in borrows:
        if b.get("status") == "borrowed" and not b.get("returned_at") and b.get("due_at"):
            try:
                due_dt = datetime.fromisoformat(b["due_at"].replace("Z", "+00:00"))
                if due_dt.tzinfo is None:
                    due_dt = due_dt.replace(tzinfo=timezone.utc)
                if now_dt > due_dt:
                    days_overdue = (now_dt - due_dt).days
                    if days_overdue > 0:
                        b["fine_amount"] = float(days_overdue * 5)
            except Exception:
                pass

    # 2. Fetch student's book requests
    requests_res = await sb.table("library_requests")\
        .select("*")\
        .eq("institute_id", institute_id)\
        .eq("student_id", user["id"])\
        .order("created_at", ascending=False)\
        .aexecute()
    
    requests = requests_res.data or []

    # 3. Fetch books
    books_res = await sb.table("library_books")\
        .select("*")\
        .eq("institute_id", institute_id)\
        .order("title")\
        .limit(50)\
        .aexecute()
    
    books = books_res.data or []

    return {
        "success": True,
        "institute_id": institute_id,
        "data": {
            "borrows": borrows,
            "requests": requests,
            "books": books
        }
    }


@router.get("/library/books")
async def get_library_books(
    search: Optional[str] = None,
    category: Optional[str] = None,
    is_digital: Optional[bool] = None,
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    q = sb.table("library_books").select("*").eq("institute_id", institute_id)
    
    if search:
        q = q.or_(f"title.ilike.%{search}%,author.ilike.%{search}%,isbn.ilike.%{search}%")
    if category:
        q = q.eq("category", category)
    if is_digital is not None:
        q = q.eq("is_digital", is_digital)
        
    res = await q.aexecute()
    return {
        "success": True,
        "institute_id": institute_id,
        "data": res.data or []
    }


@router.post("/library/borrow")
async def borrow_book(
    request: dict,
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    from datetime import datetime, timezone
    book_id = request.get("book_id")
    if not book_id:
        raise HTTPException(status_code=400, detail="book_id is required")
        
    sb = get_supabase()
    # Fetch book details
    book_res = await sb.table("library_books").select("*").eq("id", book_id).eq("institute_id", institute_id).maybe_single().aexecute()
    book = book_res.data
    if not book:
        raise HTTPException(status_code=404, detail="Book not found")
        
    # Check if student already has active request/borrow for this book
    active_res = await sb.table("library_borrows")\
        .select("*")\
        .eq("book_id", book_id)\
        .eq("student_id", user["id"])\
        .in_("status", ["requested", "borrowed", "pending_renew", "pending_return"])\
        .aexecute()
        
    if active_res.data:
        raise HTTPException(status_code=400, detail="You already have an active borrow or request for this book")

    # If digital, borrow is instantly active and doesn't decrement copy count
    is_digital = book.get("is_digital", False)
    status = "ISSUED" if is_digital else "WAITING"
    
    # Check available copies for physical books
    if not is_digital and book.get("available_copies", 0) <= 0:
        raise HTTPException(status_code=400, detail="No physical copies of this book are currently available")

    # Create borrow record
    now_dt = datetime.now(timezone.utc)
    due_dt = now_dt + timedelta(days=14)
    import random
    txn_num = f"TXN-REQ-{random.randint(1000, 9999)}"

    # Check member profile mapping
    member_res = await sb.table("library_members").select("id").eq("profile_id", user["id"]).eq("institute_id", institute_id).maybe_single().aexecute()
    member_id = member_res.data.get("id") if member_res.data else None
    
    borrow_data = {
        "institute_id": institute_id,
        "book_id": book_id,
        "student_id": user["id"],
        "member_id": member_id,
        "transaction_code": txn_num,
        "transaction_type": "REQUEST_TO_ISSUE" if not is_digital else "DIGITAL_ISSUE",
        "issue_date": now_dt.date().isoformat(),
        "borrowed_at": now_dt.isoformat(),
        "due_date": due_dt.date().isoformat(),
        "due_at": due_dt.isoformat(),
        "renewals_used": 0,
        "max_renewals": 2,
        "status": status,
        "fine_amount": 0.0
    }
    
    insert_res = await sb.table("library_borrows").insert(borrow_data).aexecute()
    if not insert_res.data:
        raise HTTPException(status_code=500, detail="Failed to create borrow record")

    return {
        "success": True,
        "message": "eBook borrowed instantly" if is_digital else "Borrow request submitted successfully",
        "data": insert_res.data[0]
    }


@router.post("/library/borrows/{borrow_id}/renew")
async def renew_borrow(
    borrow_id: str,
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    from datetime import datetime, timezone
    sb = get_supabase()
    
    # Fetch borrow record
    borrow_res = await sb.table("library_borrows").select("*, library_books(*)").eq("id", borrow_id).eq("institute_id", institute_id).maybe_single().aexecute()
    borrow = borrow_res.data
    if not borrow:
        raise HTTPException(status_code=404, detail="Borrow record not found")
        
    if borrow["student_id"] != user["id"]:
        raise HTTPException(status_code=403, detail="Not authorized to renew this book")
        
    if borrow["status"].upper() not in ["ISSUED", "BORROWED", "RENEWED"]:
        raise HTTPException(status_code=400, detail=f"Cannot renew book with status '{borrow['status']}'")
        
    if borrow.get("renewals_used", 0) >= borrow.get("max_renewals", 2):
        raise HTTPException(status_code=400, detail="Maximum renewals limit reached")

    # If digital, auto-approve the renewal instantly
    book = borrow.get("library_books") or {}
    if book.get("is_digital", False):
        new_due = datetime.fromisoformat(borrow["due_at"].replace("Z", "+00:00")) + timedelta(days=14)
        update_res = await sb.table("library_borrows")\
            .update({
                "renewals_used": borrow["renewals_used"] + 1,
                "due_at": new_due.isoformat(),
                "due_date": new_due.date().isoformat(),
                "status": "RENEWED"
            })\
            .eq("id", borrow_id)\
            .aexecute()
        return {
            "success": True,
            "message": "eBook renewal auto-approved instantly",
            "data": update_res.data[0]
        }

    # For physical books, set to pending_renew / RENEW_REQUEST
    update_res = await sb.table("library_borrows")\
        .update({
            "status": "pending_renew",
            "transaction_type": "RENEW_REQUEST"
        })\
        .eq("id", borrow_id)\
        .aexecute()
        
    return {
        "success": True,
        "message": "Renewal request submitted to librarian",
        "data": update_res.data[0]
    }


@router.post("/library/borrows/{borrow_id}/return")
async def return_borrow(
    borrow_id: str,
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    from datetime import datetime, timezone
    sb = get_supabase()
    
    # Fetch borrow record
    borrow_res = await sb.table("library_borrows").select("*, library_books(*)").eq("id", borrow_id).eq("institute_id", institute_id).maybe_single().aexecute()
    borrow = borrow_res.data
    if not borrow:
        raise HTTPException(status_code=404, detail="Borrow record not found")
        
    if borrow["student_id"] != user["id"]:
        raise HTTPException(status_code=403, detail="Not authorized to return this book")
        
    if borrow["status"].upper() not in ["ISSUED", "BORROWED", "RENEWED", "OVERDUE"]:
        raise HTTPException(status_code=400, detail=f"Book must be in an issued state before requesting return (current status: '{borrow['status']}')")

    # If digital, auto-approve return instantly
    book = borrow.get("library_books") or {}
    if book.get("is_digital", False):
        update_res = await sb.table("library_borrows")\
            .update({
                "status": "RETURNED",
                "is_returned": True,
                "return_date": datetime.now(timezone.utc).date().isoformat(),
                "returned_at": datetime.now(timezone.utc).isoformat()
            })\
            .eq("id", borrow_id)\
            .aexecute()
        return {
            "success": True,
            "message": "eBook returned instantly",
            "data": update_res.data[0]
        }

    # For physical books, use fn_library_raise_return_request to log activity and transition state
    res = await exec_sql(
        """
        SELECT public.fn_library_raise_return_request(%s::uuid, %s::uuid, %s::uuid, %s) AS result;
        """,
        (institute_id, borrow_id, user["id"], "Requested via student portal")
    )
    result = res[0]["result"] if (res and res[0].get("result")) else {}
    return {
        "success": True,
        "message": result.get("message", "Return request submitted to librarian. Please return the physical book."),
        "data": result
    }


@router.post("/library/requests")
async def submit_acquisition_request(
    request: dict,
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    title = request.get("title")
    author = request.get("author")
    isbn = request.get("isbn")
    reason = request.get("reason")
    
    if not title or not author:
        raise HTTPException(status_code=400, detail="title and author are required")
        
    sb = get_supabase()
    request_data = {
        "institute_id": institute_id,
        "student_id": user["id"],
        "requester_user_id": user["id"],
        "title": title,
        "author": author,
        "isbn": isbn,
        "reason": reason,
        "request_type": "Book",
        "status": "NEW"
    }
    
    insert_res = await sb.table("library_requests").insert(request_data).aexecute()
    if not insert_res.data:
        raise HTTPException(status_code=500, detail="Failed to submit acquisition request")
        
    return {
        "success": True,
        "message": "Acquisition request submitted successfully",
        "data": insert_res.data[0]
    }


@router.get("/library/recommendations")
async def get_library_recommendations(
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    import json
    import os
    sb = get_supabase()
    
    # 1. Fetch available books in the institute library
    books_res = await sb.table("library_books").select("*").eq("institute_id", institute_id).limit(100).aexecute()
    books = books_res.data or []
    
    if not books:
        return {"success": True, "data": []}
        
    # 2. Fetch student details (class, subjects) to personalize
    profile_res = await sb.table("profiles").select("*, institute_id").eq("id", user["id"]).maybe_single().aexecute()
    profile = profile_res.data or {}
    student_class = profile.get("class", "Unknown")
    
    # 3. Call ChatGoogleGenerativeAI (Gemini) if possible
    recommended_books = []
    google_api_key = os.getenv("GOOGLE_API_KEY")
    
    if google_api_key and not google_api_key.startswith("AIza-placeholder"):
        try:
            from langchain_google_genai import ChatGoogleGenerativeAI
            llm = ChatGoogleGenerativeAI(
                model=os.getenv("GEMINI_MODEL", "gemini-2.5-flash-lite"),
                temperature=0.4,
                google_api_key=google_api_key
            )
            
            # Format list of books for Gemini
            books_input = [{"id": b["id"], "title": b["title"], "author": b["author"], "category": b["category"]} for b in books]
            
            prompt = (
                f"You are Shami, an AI librarian for a student portal. "
                f"We have a student named {profile.get('full_name', 'Student')} in class {student_class}. "
                f"Here is the list of books in our institute library: {json.dumps(books_input[:30])}.\n\n"
                f"Please select the top 3 best books that are most suitable for this student. "
                f"For each recommended book, provide the exact book ID from the list, and write a custom personalized 'reason' (why they should read it based on their grade level/class) and a brief 'description'.\n\n"
                f"Respond ONLY with a JSON list of objects, structured like: "
                f"[{{\"id\": \"book-id-here\", \"reason\": \"Personalized reason for recommendation\", \"description\": \"Brief book description\"}}]. "
                f"Do not include any markdown backticks or extra text, just raw JSON."
            )
            
            response = llm.invoke(prompt)
            content = response.content.strip()
            # Clean JSON markers if Gemini included them
            if content.startswith("```"):
                lines = content.splitlines()
                if lines[0].startswith("```json") or lines[0].startswith("```"):
                    content = "\n".join(lines[1:-1])
            
            recommendations_meta = json.loads(content)
            
            # Match metadata back with books list
            rec_id_map = {item["id"]: item for item in recommendations_meta if "id" in item}
            for b in books:
                if b["id"] in rec_id_map:
                    meta = rec_id_map[b["id"]]
                    recommended_books.append({
                        **b,
                        "recommendation_reason": meta.get("reason", "Highly recommended for your class."),
                        "description": meta.get("description", b.get("description", ""))
                    })
        except Exception as e:
            print(f"Gemini library recommendation failed: {str(e)}", flush=True)

    # 4. Fallback if Gemini key is missing or failed: pick books by category or class
    if not recommended_books:
        # Default rule: pick up to 3 books
        for b in books[:3]:
            recommended_books.append({
                **b,
                "recommendation_reason": "Curated pick based on popular student choices in your class.",
                "description": b.get("description", "A fantastic resource for studying and expanding your knowledge.")
            })
            
    return {
        "success": True,
        "institute_id": institute_id,
        "data": recommended_books
    }


@router.post("/library/borrows/{borrow_id}/cancel")
async def cancel_borrow_request(
    borrow_id: str,
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    
    # Fetch borrow
    borrow_res = await sb.table("library_borrows").select("*").eq("id", borrow_id).eq("institute_id", institute_id).maybe_single().aexecute()
    borrow = borrow_res.data
    if not borrow:
        raise HTTPException(status_code=404, detail="Borrow record not found")
        
    if borrow["student_id"] != user["id"]:
        raise HTTPException(status_code=403, detail="Not authorized to cancel this borrow request")
        
    if borrow["status"] != "requested":
        raise HTTPException(status_code=400, detail=f"Cannot cancel borrow request with status '{borrow['status']}'")
        
    # Update status to cancelled
    update_res = await sb.table("library_borrows")\
        .update({"status": "cancelled"})\
        .eq("id", borrow_id)\
        .aexecute()
        
    return {
        "success": True,
        "message": "Borrow request cancelled successfully",
        "data": update_res.data[0] if update_res.data else {}
    }


@router.post("/library/requests/{request_id}/cancel")
async def cancel_acquisition_request(
    request_id: str,
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    
    # Fetch request
    req_res = await sb.table("library_requests").select("*").eq("id", request_id).eq("institute_id", institute_id).maybe_single().aexecute()
    req = req_res.data
    if not req:
        raise HTTPException(status_code=404, detail="Acquisition request not found")
        
    if req["student_id"] != user["id"]:
        raise HTTPException(status_code=403, detail="Not authorized to cancel this request")
        
    if (req.get("status") or "").strip().lower() not in ("new", "pending"):
        raise HTTPException(status_code=400, detail=f"Cannot cancel request with status '{req['status']}'")
        
    # Update status to cancelled
    update_res = await sb.table("library_requests")\
        .update({"status": "cancelled"})\
        .eq("id", request_id)\
        .aexecute()
        
    return {
        "success": True,
        "message": "Acquisition request cancelled successfully",
        "data": update_res.data[0] if update_res.data else {}
    }


# ─── ONLINE EXAMS STUDENT ENDPOINTS ───

@router.get("/exams/{exam_id}/online")
async def student_get_online_exam(exam_id: str, user=Depends(require_student), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    await _auto_publish_scheduled_exams(sb, institute_id)
    # Fetch exam details
    exam_res = await sb.table("exams").select("*, profiles!teacher_id(full_name)").eq("id", exam_id).eq("institute_id", institute_id).maybe_single().aexecute()
    exam = exam_res.data
    if not exam:
        raise HTTPException(status_code=404, detail="Exam not found")
        
    status = exam.get("status") or "draft"
    if status not in ("published", "scheduled", "ready", "completed"):
        raise HTTPException(status_code=403, detail="Exam is not published yet.")
        
    if status in ("scheduled", "ready"):
        release_time_str = exam.get("release_time")
        if release_time_str:
            try:
                from dateutil.parser import parse
                from datetime import datetime, timezone
                release_time = parse(release_time_str)
                now = datetime.now(timezone.utc)
                if release_time > now:
                    raise HTTPException(status_code=403, detail="Exam is not published yet.")
            except Exception:
                raise HTTPException(status_code=403, detail="Exam is not published yet.")
        else:
            raise HTTPException(status_code=403, detail="Exam is not published yet.")
        
    # Fetch questions
    q_res = await sb.table("exam_questions").select("*").eq("exam_id", exam_id).order("order_number").aexecute()
    questions = q_res.data
    
    # Fetch student's submission if any
    sub_res = await sb.table("exam_submissions").select("*").eq("exam_id", exam_id).eq("student_id", user["id"]).maybe_single().aexecute()
    submission = sub_res.data

    # Fetch student's session if any
    sess_res = await sb.table("exam_sessions").select("*").eq("exam_id", exam_id).eq("student_id", user["id"]).maybe_single().aexecute()
    session = sess_res.data
    
    # Strip passcode from exam details payload to prevent network logs leakage
    passcode_val = exam.get("passcode")
    exam["has_passcode"] = bool(passcode_val and passcode_val.strip())
    exam.pop("passcode", None)

    # If student has submitted, or the exam is graded, we can show answers.
    # Otherwise, strip correct answers to prevent cheating!
    if not submission or submission.get("status") == "active":
        for q in questions:
            q.pop("correct_answer", None)
            
    return {
        "success": True,
        "institute_id": institute_id,
        "data": {
            "exam": exam,
            "questions": questions,
            "submission": submission,
            "session": session
        }
    }


@router.post("/exams/{exam_id}/verify-passcode")
async def student_verify_exam_passcode(exam_id: str, request: dict, user=Depends(require_student), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    # Check if passcode matches
    exam_res = await sb.table("exams").select("passcode").eq("id", exam_id).maybe_single().aexecute()
    if not exam_res.data:
        raise HTTPException(status_code=404, detail="Exam not found")
        
    exam_passcode = exam_res.data.get("passcode")
    if exam_passcode and exam_passcode.strip():
        provided = request.get("passcode")
        if not provided or provided.strip() != exam_passcode.strip():
            return {"success": False, "message": "Invalid passcode. Please enter the correct exam passcode."}
            
    return {"success": True, "message": "Passcode verified successfully"}


@router.post("/exams/{exam_id}/session/start")
async def student_start_exam_session(exam_id: str, request: Optional[dict] = None, user=Depends(require_student), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    
    # Check if passcode is required
    exam_res = await sb.table("exams").select("passcode").eq("id", exam_id).maybe_single().aexecute()
    if not exam_res.data:
        raise HTTPException(status_code=404, detail="Exam not found")
        
    exam_passcode = exam_res.data.get("passcode")
    if exam_passcode and exam_passcode.strip():
        provided = (request or {}).get("passcode")
        if not provided or provided.strip() != exam_passcode.strip():
            raise HTTPException(status_code=401, detail="Invalid passcode. Please enter the correct exam passcode.")

    # Check if session already exists
    existing = await sb.table("exam_sessions").select("*").eq("exam_id", exam_id).eq("student_id", user["id"]).maybe_single().aexecute()
    if existing.data:
        sess_status = existing.data.get("status")
        if sess_status == "active":
            return {"success": True, "data": existing.data}
        elif sess_status == "completed":
            raise HTTPException(status_code=403, detail="Exam session has already been completed.")
        elif sess_status == "suspended":
            raise HTTPException(status_code=403, detail="You have been suspended from this exam.")
        
    now_time = datetime.now(timezone.utc).strftime("%H:%M:%S")
    initial_logs = [
        {"time": now_time, "event": "Camera & Mic initialization successful", "severity": "info"},
        {"time": now_time, "event": "Student entered live exam workspace", "severity": "info"}
    ]
    new_session = {
        "exam_id": exam_id,
        "student_id": user["id"],
        "institute_id": institute_id,
        "started_at": datetime.now(timezone.utc).isoformat(),
        "status": "active",
        "proctor_logs": initial_logs
    }
    try:
        with open("/tmp/debug.log", "a") as f:
            f.write(f"NEW SESSION PAYLOAD: {new_session}\n")
    except Exception as ex:
        pass
    res = await sb.table("exam_sessions").insert(new_session).aexecute()
    try:
        with open("/tmp/debug.log", "a") as f:
            f.write(f"DB INSERT RESPONSE DATA: {res.data}\n")
    except Exception as ex:
        pass
    return {"success": True, "data": res.data[0] if res.data else {}}


@router.post("/exams/{exam_id}/session/ping")
async def student_ping_exam_session(
    exam_id: str,
    request: dict,
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    warnings_count = request.get("warnings_count", 0)
    active_question = request.get("active_question")
    is_online = request.get("is_online", True)
    log_event = request.get("log_event")
    
    camera_active = request.get("camera_active")
    mic_active = request.get("mic_active")
    
    update_data = {
        "warnings_count": warnings_count,
        "is_online": is_online,
        "last_ping": datetime.now(timezone.utc).isoformat()
    }
    if active_question:
        update_data["active_question"] = active_question
    if camera_active is not None:
        update_data["camera_active"] = camera_active
    if mic_active is not None:
        update_data["mic_active"] = mic_active
        
    sess_res = await sb.table("exam_sessions").select("*")\
        .eq("exam_id", exam_id)\
        .eq("student_id", user["id"])\
        .eq("status", "active")\
        .maybe_single().aexecute()
        
    sess = sess_res.data
    if not sess:
        raise HTTPException(status_code=404, detail="Active exam session not found")
        
    db_warnings = sess.get("warnings_count", 0) or 0
    update_data["warnings_count"] = max(warnings_count, db_warnings)
    
    current_logs = sess.get("proctor_logs") or []
    if not isinstance(current_logs, list):
        current_logs = []
        
    now_time = datetime.now(timezone.utc).strftime("%H:%M:%S")
    if warnings_count > db_warnings:
        if not log_event:
            log_event = f"Warning issued: focus loss detected (Count: {warnings_count})"
            
    if log_event:
        current_logs.append({
            "time": now_time,
            "event": log_event,
            "severity": "warning" if "warning" in log_event.lower() else "info"
        })
        update_data["proctor_logs"] = current_logs
        
    res = await sb.table("exam_sessions").update(update_data).eq("id", sess["id"]).aexecute()
    
    updated_sess = res.data[0] if res.data else sess
    return {
        "success": True,
        "data": {
            "id": updated_sess["id"],
            "warnings_count": updated_sess.get("warnings_count", 0),
            "is_paused": updated_sess.get("is_paused", False),
            "extra_minutes": updated_sess.get("extra_minutes", 0),
            "teacher_message": updated_sess.get("teacher_message"),
            "status": updated_sess.get("status", "active"),
            "started_at": updated_sess.get("started_at"),
            "proctor_logs": updated_sess.get("proctor_logs", [])
        }
    }


@router.post("/exams/upload")
async def student_upload_exam_file(
    file: UploadFile = File(...),
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    """Upload a subjective answer sheet to Supabase storage and return its public URL."""
    file_bytes = await file.read()
    if len(file_bytes) == 0:
        raise HTTPException(status_code=400, detail="Empty file")
        
    supabase_url = settings.SUPABASE_URL
    public_url_base = os.environ.get("PUBLIC_URL", supabase_url)
    
    content_type = file.content_type or "application/octet-stream"
    filename = file.filename or "file.bin"
    
    ext = "bin"
    if "." in filename:
        ext = filename.split(".")[-1]
        
    import uuid
    unique_id = uuid.uuid4().hex
    storage_path = f"avatars/exam_{user['id']}_{unique_id}.{ext}"
    storage_url = f"{supabase_url}/storage/v1/object/{storage_path}"
    
    headers = {
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": content_type
    }
    
    async with httpx.AsyncClient() as client:
        upload_response = await client.post(storage_url, headers=headers, content=file_bytes)
        if upload_response.status_code not in (200, 201):
            put_response = await client.put(storage_url, headers=headers, content=file_bytes)
            if put_response.status_code not in (200, 201):
                raise HTTPException(status_code=500, detail=f"Upload failed: {put_response.text}")
                
    from app.middleware.auth import get_public_supabase_url
    public_url_base_replaced = get_public_supabase_url(public_url_base)
    public_url = f"{public_url_base_replaced}/storage/v1/object/public/{storage_path}"
    return {
        "success": True, 
        "data": {
            "url": public_url, 
            "filename": filename, 
            "content_type": content_type
        }
    }


@router.post("/exams/{exam_id}/submit")
async def student_submit_exam(exam_id: str, request: dict, user=Depends(require_student), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    answers = request.get("answers", {}) # {"q_id": "answer"}
    
    exam_chk = await sb.table("exams").select("id").eq("id", exam_id).eq("institute_id", institute_id).limit(1).maybe_single().aexecute()
    if not exam_chk or not exam_chk.data:
        raise HTTPException(status_code=404, detail="Examination not found")

    # Fetch all questions to check correct answers
    q_res = await sb.table("exam_questions").select("*").eq("exam_id", exam_id).aexecute()
    questions = q_res.data
    
    total_score = 0
    has_subjective = False
    
    for q in questions:
        q_id = q["id"]
        q_type = q["question_type"]
        correct = q.get("correct_answer")
        student_ans = answers.get(q_id)
        options = q.get("options")
        
        if q_type == "subjective":
            has_subjective = True
        elif q_type == "single_select":
            if correct is not None and student_ans is not None:
                match = False
                sa = str(student_ans).strip().upper()
                co = str(correct).strip().upper()
                if sa == co:
                    match = True
                elif len(co) == 1 and 'A' <= co <= 'Z' and options and isinstance(options, list):
                    idx = ord(co) - ord('A')
                    if 0 <= idx < len(options):
                        opt_val = str(options[idx]).strip().upper()
                        if sa == opt_val:
                            match = True
                elif len(sa) == 1 and 'A' <= sa <= 'Z' and options and isinstance(options, list):
                    idx = ord(sa) - ord('A')
                    if 0 <= idx < len(options):
                        opt_val = str(options[idx]).strip().upper()
                        if co == opt_val:
                            match = True
                if match:
                    total_score += q.get("marks", 0)
        elif q_type == "multi_select":
            if correct is not None and student_ans is not None:
                def normalize_to_text(val_str):
                    vals = [v.strip().upper() for v in str(val_str).split(",") if v.strip()]
                    normalized = set()
                    for v in vals:
                        if len(v) == 1 and 'A' <= v <= 'Z' and options and isinstance(options, list):
                            idx = ord(v) - ord('A')
                            if 0 <= idx < len(options):
                                normalized.add(str(options[idx]).strip().upper())
                                continue
                        normalized.add(v)
                    return normalized
                norm_student = normalize_to_text(student_ans)
                norm_correct = normalize_to_text(correct)
                if norm_student == norm_correct and len(norm_correct) > 0:
                    total_score += q.get("marks", 0)
        else:
            if correct is not None and student_ans is not None:
                # Compare answers (case insensitive, trimmed)
                if str(student_ans).strip().lower() == str(correct).strip().lower():
                    total_score += q.get("marks", 0)
                
    is_auto_save = request.get("is_auto_save", False)
    
    if is_auto_save:
        status = "active"
    else:
        status = "submitted" if has_subjective else "graded"
        
        # Update active session to ended
        await sb.table("exam_sessions").update({
            "status": "completed",
            "ended_at": datetime.now(timezone.utc).isoformat()
        }).eq("exam_id", exam_id).eq("student_id", user["id"]).eq("status", "active").aexecute()
    
    # Check if there is an existing submission (e.g. from auto-save / updates)
    existing = await sb.table("exam_submissions").select("*").eq("exam_id", exam_id).eq("student_id", user["id"]).maybe_single().aexecute()
    
    submission_data = {
        "exam_id": exam_id,
        "student_id": user["id"],
        "answers": answers,
        "score": total_score if (not has_subjective and not is_auto_save) else None,
        "status": status,
        "submitted_at": datetime.now(timezone.utc).isoformat(),
        "graded_at": datetime.now(timezone.utc).isoformat() if (not has_subjective and not is_auto_save) else None
    }
    
    if existing.data:
        res = await sb.table("exam_submissions").update(submission_data).eq("id", existing.data["id"]).aexecute()
    else:
        res = await sb.table("exam_submissions").insert(submission_data).aexecute()
        
    return {"success": True, "status": status, "score": total_score if (not has_subjective and not is_auto_save) else None, "data": res.data[0] if res.data else {}}


@router.get("/exams/{exam_id}/result")
async def student_get_exam_result(
    exam_id: str,
    user=Depends(require_student),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    
    # 1. Fetch exam details
    exam_res = await sb.table("exams").select("title, total_marks, passing_marks, target_classes, status, end_time, counts_toward_result, results_published_at").eq("id", exam_id).maybe_single().aexecute()
    exam_data = exam_res.data
    if not exam_data:
        raise HTTPException(status_code=404, detail="Exam not found")

    is_over = (
        str(exam_data.get("status") or "").lower() in ("completed", "published")
        or (
            exam_data.get("end_time") is not None
            and datetime.fromisoformat(str(exam_data["end_time"]).replace("Z", "+00:00")) <= datetime.now(timezone.utc)
        )
    )
    if not exam_data.get("results_published_at") and not is_over and exam_data.get("counts_toward_result", True):
        raise HTTPException(status_code=403, detail="Results will be available once the examination is over or published.")
        
    # 2. Fetch student's submission
    sub_res = await sb.table("exam_submissions").select("*").eq("exam_id", exam_id).eq("student_id", user["id"]).maybe_single().aexecute()
    sub = sub_res.data
    if not sub:
        raise HTTPException(status_code=404, detail="Submission not found for this student")
        
    # 3. Fetch questions
    q_res = await sb.table("exam_questions").select("id, question_text, question_type, options, correct_answer, marks").eq("exam_id", exam_id).aexecute()
    questions = q_res.data or []
    
    # 4. Fetch session details to get duration and warnings count
    sess_res = await sb.table("exam_sessions").select("started_at, ended_at, warnings_count").eq("exam_id", exam_id).eq("student_id", user["id"]).maybe_single().aexecute()
    sess = sess_res.data or {}
    
    # Calculate statistics
    total_questions = len(questions)
    correct_answers = 0
    incorrect_answers = 0
    skipped_answers = 0
    question_review = []  # per-question review list
    
    answers = sub.get("answers") or {}
    
    # Topic breakdown map
    # We define topics based on keywords
    topic_mapping = {
        "Optics": ["light", "optics", "lens", "mirror", "refraction", "reflection", "prism"],
        "Thermodynamics": ["heat", "thermo", "temperature", "entropy", "carnot", "gas", "pressure", "volume"],
        "Electromagnetism": ["charge", "current", "magnetic", "electric", "field", "volt", "resistance", "wire", "circuit", "ohm"],
        "Kinematics": ["speed", "velocity", "acceleration", "motion", "force", "gravity", "momentum", "mass", "newton"]
    }
    
    topic_scores = {topic: {"correct": 0, "total": 0} for topic in topic_mapping}
    topic_scores["General"] = {"correct": 0, "total": 0}
    
    def _resolve_option_letter_to_text(letter_or_text, options_list):
        """If the value is a single letter A-Z and options exist, resolve to option text."""
        if not letter_or_text:
            return letter_or_text
        s = str(letter_or_text).strip()
        if len(s) == 1 and 'A' <= s.upper() <= 'Z' and options_list and isinstance(options_list, list):
            idx = ord(s.upper()) - ord('A')
            if 0 <= idx < len(options_list):
                return str(options_list[idx])
        return s
    
    for q_idx, q in enumerate(questions):
        q_id = q["id"]
        q_type = q["question_type"]
        correct_val = q.get("correct_answer")
        student_ans = answers.get(q_id)
        q_marks = float(q.get("marks") or 1.0)
        options_list = q.get("options") or []
        
        # Categorize question into topic
        q_text_lower = q.get("question_text", "").lower()
        matched_topic = "General"
        for topic, keywords in topic_mapping.items():
            if any(kw in q_text_lower for kw in keywords):
                matched_topic = topic
                break
                
        topic_scores[matched_topic]["total"] += 1
        
        # Determine per-question result
        q_status = "skipped"  # skipped | correct | incorrect | partial
        marks_obtained = 0.0
        student_ans_display = None
        correct_ans_display = None
        teacher_feedback = None

        # Build human-readable correct answer display
        if q_type in ("single_select", "multi_select"):
            if correct_val:
                if isinstance(correct_val, str) and "," in correct_val:
                    correct_ans_display = ", ".join(
                        _resolve_option_letter_to_text(v.strip(), options_list)
                        for v in correct_val.split(",") if v.strip()
                    )
                else:
                    correct_ans_display = _resolve_option_letter_to_text(correct_val, options_list)
        elif q_type == "subjective":
            correct_ans_display = correct_val  # model answer / rubric
        else:
            correct_ans_display = str(correct_val) if correct_val is not None else None
        
        if student_ans is None:
            skipped_answers += 1
            q_status = "skipped"
            student_ans_display = None
        elif q_type == "subjective":
            # For subjective questions, check if awarded marks > 50% of question marks
            awarded = 0.0
            student_ans_text = None
            if isinstance(student_ans, dict):
                awarded = float(student_ans.get("awarded_marks") or 0.0)
                student_ans_text = student_ans.get("answer_text") or student_ans.get("text")
                teacher_feedback = student_ans.get("feedback") or student_ans.get("remarks")
            else:
                student_ans_text = str(student_ans)
            student_ans_display = student_ans_text
            marks_obtained = awarded
            if awarded >= (q_marks * 0.5):
                correct_answers += 1
                topic_scores[matched_topic]["correct"] += 1
                q_status = "correct" if awarded >= q_marks else "partial"
            else:
                incorrect_answers += 1
                q_status = "incorrect"
        elif q_type == "single_select":
            student_ans_display = _resolve_option_letter_to_text(student_ans, options_list)
            if correct_val is not None and student_ans is not None:
                match = False
                sa = str(student_ans).strip().upper()
                co = str(correct_val).strip().upper()
                if sa == co:
                    match = True
                elif len(co) == 1 and 'A' <= co <= 'Z' and options_list:
                    idx = ord(co) - ord('A')
                    if 0 <= idx < len(options_list):
                        opt_val = str(options_list[idx]).strip().upper()
                        if sa == opt_val:
                            match = True
                elif len(sa) == 1 and 'A' <= sa <= 'Z' and options_list:
                    idx = ord(sa) - ord('A')
                    if 0 <= idx < len(options_list):
                        opt_val = str(options_list[idx]).strip().upper()
                        if co == opt_val:
                            match = True
                if match:
                    correct_answers += 1
                    topic_scores[matched_topic]["correct"] += 1
                    q_status = "correct"
                    marks_obtained = q_marks
                else:
                    incorrect_answers += 1
                    q_status = "incorrect"
            else:
                incorrect_answers += 1
                q_status = "incorrect"
        elif q_type == "multi_select":
            if correct_val is not None and student_ans is not None:
                def normalize_to_text(val_str):
                    vals = [v.strip().upper() for v in str(val_str).split(",") if v.strip()]
                    normalized = set()
                    for v in vals:
                        if len(v) == 1 and 'A' <= v <= 'Z' and options_list:
                            idx = ord(v) - ord('A')
                            if 0 <= idx < len(options_list):
                                normalized.add(str(options_list[idx]).strip().upper())
                                continue
                        normalized.add(v)
                    return normalized
                norm_student = normalize_to_text(student_ans)
                norm_correct = normalize_to_text(correct_val)
                # Build display from raw student answer
                if isinstance(student_ans, str):
                    student_ans_display = ", ".join(
                        _resolve_option_letter_to_text(v.strip(), options_list)
                        for v in student_ans.split(",") if v.strip()
                    )
                else:
                    student_ans_display = str(student_ans)
                if norm_student == norm_correct and len(norm_correct) > 0:
                    correct_answers += 1
                    topic_scores[matched_topic]["correct"] += 1
                    q_status = "correct"
                    marks_obtained = q_marks
                else:
                    incorrect_answers += 1
                    q_status = "incorrect"
            else:
                incorrect_answers += 1
                q_status = "incorrect"
        else:
            student_ans_display = str(student_ans) if student_ans is not None else None
            if correct_val is not None and student_ans is not None:
                # Compare answers (case insensitive, trimmed)
                if str(student_ans).strip().lower() == str(correct_val).strip().lower():
                    correct_answers += 1
                    topic_scores[matched_topic]["correct"] += 1
                    q_status = "correct"
                    marks_obtained = q_marks
                else:
                    incorrect_answers += 1
                    q_status = "incorrect"

        # Append to per-question review
        question_review.append({
            "number": q_idx + 1,
            "question": q.get("question_text", ""),
            "type": q_type,
            "options": options_list,
            "max_marks": q_marks,
            "marks_obtained": marks_obtained,
            "student_answer": student_ans_display,
            "correct_answer": correct_ans_display,
            "status": q_status,
            "teacher_feedback": teacher_feedback,
        })
                
    # Calculate duration
    time_taken = "N/A"
    started = sess.get("started_at")
    ended = sess.get("ended_at")
    if started and ended:
        try:
            from dateutil.parser import parse
            s_dt = parse(started)
            e_dt = parse(ended)
            diff = e_dt - s_dt
            secs = diff.total_seconds()
            mins = int(secs // 60)
            hrs = mins // 60
            mins = mins % 60
            if hrs > 0:
                time_taken = f"{hrs}h {mins}m"
            else:
                time_taken = f"{mins}m"
        except Exception:
            pass
            
    warnings_count = sess.get("warnings_count", 0) or 0
    integrity = "Excellent (0 warnings)"
    if warnings_count > 3:
        integrity = f"Suspicious ({warnings_count} warnings)"
    elif warnings_count > 0:
        integrity = f"Good ({warnings_count} warnings)"
        
    # Format topic stats
    topic_stats = []
    weakest_topic = None
    min_accuracy = 101.0
    
    for topic, stats in topic_scores.items():
        if stats["total"] > 0:
            acc = round((stats["correct"] / stats["total"]) * 100)
            topic_stats.append({
                "name": topic,
                "accuracy": acc,
                "count": f"{stats['correct']}/{stats['total']}"
            })
            if acc < min_accuracy:
                min_accuracy = acc
                weakest_topic = topic
                
    # AI Revision recommendation
    recommendation = "You performed well overall! Keep up the good work and continue practicing mock exams."
    if weakest_topic and min_accuracy < 75:
        recommendation = f"Your score in {weakest_topic} ({min_accuracy}%) is relatively weak. We suggest reviewing relevant textbook chapters and attempting specialized practice questions."
        
    # If there are teacher remarks, show them
    if sub.get("remarks"):
        recommendation += f" Teacher's Remarks: {sub.get('remarks')}"
        
    # Get total class count to show e.g. "Rank 14th of 45 students"
    class_students_res = await sb.table("profiles").select("id").count("exact").eq("role", "student").eq("class", user.get("class") or '10A').aexecute()
    class_total = class_students_res.count or 15
    
    # Calculate grade and pass status dynamically if not published yet
    score = float(sub.get("score") or 0.0)
    total_marks = float(exam_data.get("total_marks") or 100.0)
    passing_marks = float(exam_data.get("passing_marks") or (total_marks * 0.4))
    pct = (score / total_marks * 100) if total_marks > 0 else 0
    
    grade_letter = sub.get("grade_letter")
    if not grade_letter:
        if pct >= 90: grade_letter = "A+"
        elif pct >= 80: grade_letter = "A"
        elif pct >= 70: grade_letter = "B+"
        elif pct >= 60: grade_letter = "B"
        elif pct >= 50: grade_letter = "C"
        elif pct >= 40: grade_letter = "D"
        else: grade_letter = "F"
        
    is_pass = sub.get("is_pass")
    if is_pass is None:
        is_pass = score >= passing_marks

    return {
        "success": True,
        "data": {
            "exam_title": exam_data.get("title"),
            "score_obtained": score,
            "total_marks": total_marks,
            "rank": sub.get("class_rank"),
            "class_total": class_total,
            "grade": grade_letter,
            "is_pass": is_pass,
            "status": "PASS" if is_pass else "FAIL",
            "total_questions": total_questions,
            "correct_answers": correct_answers,
            "incorrect_answers": incorrect_answers,
            "skipped_answers": skipped_answers,
            "time_taken": time_taken,
            "accuracy_ratio": round((correct_answers / total_questions * 100) if total_questions > 0 else 0, 1),
            "integrity_rating": integrity,
            "topic_stats": topic_stats,
            "recommendation": recommendation,
            "question_review": question_review,
        }
    }



