"""
ERP Enterprise Tools for EduSHAMIIT AI Assistant (SP-Backed, Role & Permission Gated).
===================================================================================
- Calls PostgreSQL stored procedures (`fn_ai_admin_*`) via `call_sp_tx_sync` with strict
  `p_institute_id` tenant scoping (zero direct table queries, zero fabricated fallback numbers).
- Enforces dynamic RBAC (`rbac_service.has_permission`) inside every tool.
- Zero destructive/mutating operations: for create/edit/delete/approve/refund/secret/device
  requests, uses `get_admin_navigation_guide` to check permissions and return the exact
  clickable `/admin/...`, `/teacher/...`, or `/student/...` route so the user can act safely.
"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, date as dt_date, timedelta
from typing import Any, Dict, List, Optional, Sequence

from langchain_core.tools import tool

from app.middleware.auth import get_current_user_context, get_current_user_id
from app.services.db_pool import call_sp_tx_sync, exec_one_sync
from app.services.rbac_service import has_permission


def format_inr(amount: float) -> str:
    """Format numeric amount into Indian Rupee notation (e.g. ₹ 12,84,500)."""
    try:
        val = int(round(float(amount or 0)))
        s = str(abs(val))
        if len(s) <= 3:
            res = s
        else:
            last3 = s[-3:]
            rest = s[:-3]
            chunks = []
            while len(rest) > 2:
                chunks.append(rest[-2:])
                rest = rest[:-2]
            if rest:
                chunks.append(rest)
            chunks.reverse()
            res = ",".join(chunks) + "," + last3
        prefix = "-₹ " if val < 0 else "₹ "
        return f"{prefix}{res}"
    except Exception:
        return f"₹ {amount}"


def _is_uuid(val: Optional[str]) -> bool:
    if not val:
        return False
    try:
        uuid.UUID(str(val).strip())
        return True
    except Exception:
        return False


def _call_sp_sync(fn_name: str, arg_casts: str, params: tuple, institute_id: str) -> Any:
    """Invoke a PostgreSQL function via pooled sync helper; requires valid institute UUID."""
    if not _is_uuid(institute_id):
        return {}
    actor_id = get_current_user_id() or None
    res = call_sp_tx_sync(
        fn_name,
        arg_casts,
        params,
        institute_id=institute_id,
        actor_id=actor_id if _is_uuid(actor_id) else None,
    )
    if isinstance(res, str):
        try:
            return json.loads(res)
        except Exception:
            return {}
    return res or {}


def _check_tool_rbac(required_perms: Sequence[str], action_label: str, fallback_roles: Sequence[str] = ()) -> Optional[str]:
    """Verify current user context satisfies RBAC permissions or denied list."""
    user = get_current_user_context()
    if not user:
        return None
    if not required_perms:
        return None
    denied = set(user.get("denied_permissions") or [])
    if any(p in denied for p in required_perms):
        return (
            f"⛔ Access denied: Your account explicitly denies permission to {action_label}. "
            "Please contact your Institute Administrator if you need access."
        )
    if user.get("is_system_root") is True or "*" in set(user.get("permissions") or []):
        return None
    if user.get("permissions"):
        if has_permission(user, *required_perms):
            return None
        return (
            f"⛔ Permission denied: Your role lacks the required permission (`{required_perms[0]}`) "
            f"to {action_label}. Ask your Institute Administrator in [Roles & Permissions](/admin/roles)."
        )
    role = (user.get("role") or "").lower().strip()
    if fallback_roles and role and role not in fallback_roles and role not in ("super_admin", "superadmin", "admin", "principal", "director", "institute_admin"):
        return f"⛔ Permission denied: Role '{role}' cannot {action_label}."
    return None


# Exact Flutter GoRouter + RBAC Navigation Catalog for EduSHAMIIT
ADMIN_NAVIGATION_CATALOG: List[Dict[str, Any]] = [
    {
        "key": "dashboard",
        "title": "Institute Dashboard",
        "route": "/admin/dashboard",
        "keywords": ("dashboard", "overview", "home", "kpi", "analytics"),
        "permissions": ("dashboard.screen.main.view", "dashboard.access"),
        "roles": ("super_admin", "admin", "principal", "director", "institute_admin"),
        "how_to": "View executive KPIs, institute activity, and quick links.",
    },
    {
        "key": "students",
        "title": "Student Management",
        "route": "/admin/students",
        "keywords": ("student", "profile", "roll", "admission number", "enroll", "transfer certificate", "delete student", "edit student", "promote"),
        "permissions": ("users.screen.main.view", "users.access", "admissions.screen.main.view"),
        "roles": ("super_admin", "admin", "principal", "director", "teacher", "registrar"),
        "how_to": "Add, edit, promote, archive, or manage student records manually in [Student Management](/admin/students).",
    },
    {
        "key": "admissions",
        "title": "Admissions & Applications",
        "route": "/admin/admissions",
        "keywords": ("admission", "enquiry", "inquiry", "applicant", "shortlist", "enroll applicant", "approve admission", "reject admission"),
        "permissions": ("admissions.screen.main.view", "admissions.access"),
        "roles": ("super_admin", "admin", "principal", "director", "registrar"),
        "how_to": "Review admission applications, schedule assessments, approve/reject, or enroll applicants in [Admissions & Applications](/admin/admissions).",
    },
    {
        "key": "student_fees",
        "title": "Student Fees & Dues",
        "route": "/admin/student-fees",
        "keywords": ("fee", "dues", "invoice", "payment", "receipt", "refund", "concession", "discount", "waive", "defaulter", "razorpay", "collect"),
        "permissions": ("fee_management.screen.student_fees.view", "fee_management.access", "fees.view"),
        "roles": ("super_admin", "admin", "principal", "director", "finance", "accountant"),
        "how_to": "Generate invoices, collect payments, apply concessions, send reminders, or process refunds in [Student Fees & Dues](/admin/student-fees).",
    },
    {
        "key": "finance",
        "title": "Finance & Accounting Suite",
        "route": "/admin/finance",
        "keywords": ("finance", "accounting", "ledger", "expense", "voucher", "budget", "profit", "pnl"),
        "permissions": ("fee_management.screen.finance_suite.view", "fee_management.access"),
        "roles": ("super_admin", "admin", "principal", "director", "finance", "accountant"),
        "how_to": "Manage institute accounting ledgers, expenses, and financial statements in [Finance & Accounting](/admin/finance).",
    },
    {
        "key": "attendance",
        "title": "Attendance Management Hub",
        "route": "/admin/attendance",
        "keywords": ("attendance", "absent", "present", "leave", "approve leave", "mark attendance", "override attendance"),
        "permissions": ("attendance.screen.main.view", "attendance.access", "attendance.view"),
        "roles": ("super_admin", "admin", "principal", "director", "teacher", "hr"),
        "how_to": "Mark daily/period attendance, review correction requests, or approve/reject leaves in [Attendance Management Hub](/admin/attendance).",
    },
    {
        "key": "classes",
        "title": "Classes, Sections & Timetable",
        "route": "/admin/classes",
        "keywords": ("class", "section", "timetable", "schedule", "subject", "period"),
        "permissions": ("classes.screen.main.view", "classes.access"),
        "roles": ("super_admin", "admin", "principal", "director", "teacher"),
        "how_to": "Configure classes, sections, subjects, and timetables in [Classes & Sections](/admin/classes) or [Timetables](/admin/timetable).",
    },
    {
        "key": "exams",
        "title": "Exams & Assessments",
        "route": "/admin/exams",
        "keywords": ("exam", "test", "paper", "question bank", "evaluate", "publish result", "marks", "gradebook", "results"),
        "permissions": ("exam_system.screen.list.view", "exam_system.access", "results_assessment.screen.main.view"),
        "roles": ("super_admin", "admin", "principal", "director", "teacher"),
        "how_to": "Create/publish exams, evaluate scripts, or release results in [Exams](/admin/exams) and [Results & Assessment](/admin/results-assessment).",
    },
    {
        "key": "hr_overview",
        "title": "HR & Workforce Suite",
        "route": "/admin/hr/overview",
        "keywords": ("hr", "staff", "recruitment", "job", "candidate", "hire", "onboarding", "policy", "policies", "training"),
        "permissions": ("hr_suite.screen.overview.view", "hr_suite.access"),
        "roles": ("super_admin", "admin", "principal", "director", "hr"),
        "how_to": "Manage job openings, hiring, onboarding checklists, training, and policies in [HR Overview](/admin/hr/overview) (Recruitment: [HR Recruitment](/admin/hr/recruitment), Onboarding: [HR Onboarding](/admin/hr/onboarding), Policies: [HR Policies](/admin/hr/policies)).",
    },
    {
        "key": "staff_salary",
        "title": "Staff Payroll & Salary",
        "route": "/admin/staff-salary",
        "keywords": ("salary", "payroll", "payslip", "advance", "disburse", "payout"),
        "permissions": ("staff_payroll.screen.staff_salary.view", "staff_payroll.access"),
        "roles": ("super_admin", "admin", "principal", "director", "finance", "accountant", "hr"),
        "how_to": "Configure salary structures, process monthly payroll, and release payslips in [Staff Payroll & Salary](/admin/staff-salary).",
    },
    {
        "key": "hostel",
        "title": "Hostel & Room Management",
        "route": "/admin/hostel",
        "keywords": ("hostel", "room", "bed", "warden", "boarding", "complaint", "allot"),
        "permissions": ("hostel_mgmt.screen.main.view", "hostel_mgmt.access"),
        "roles": ("super_admin", "admin", "principal", "director", "warden", "hostel_warden"),
        "how_to": "Allot rooms/beds, manage hostel admissions, and resolve maintenance complaints in [Hostel Management](/admin/hostel).",
    },
    {
        "key": "library",
        "title": "Library Circulation & Catalogue",
        "route": "/admin/library",
        "keywords": ("library", "book", "issue", "return", "overdue", "isbn", "fine"),
        "permissions": ("library_catalog.screen.main.view", "library_catalog.access"),
        "roles": ("super_admin", "admin", "principal", "director", "librarian"),
        "how_to": "Add books, issue/return copies, and manage library fines in [Library Circulation](/admin/library).",
    },
    {
        "key": "transport",
        "title": "Transport, Fleet & Routes",
        "route": "/admin/fleet",
        "keywords": ("bus", "transport", "fleet", "vehicle", "driver", "route", "gps", "stop"),
        "permissions": ("bus_tracking.screen.vehicles.view", "bus_tracking.screen.routes.view", "bus_tracking.access"),
        "roles": ("super_admin", "admin", "principal", "director", "transport", "driver"),
        "how_to": "Manage vehicles in [Fleet Management](/admin/fleet), routes/stops in [Route Management](/admin/route-management), and live tracking in [Vehicle Dashboard](/admin/vehicle-dashboard).",
    },
    {
        "key": "notices",
        "title": "Notices & Announcements",
        "route": "/admin/notices",
        "keywords": ("notice", "announcement", "circular", "broadcast", "whatsapp", "sms", "publish notice"),
        "permissions": ("notices.screen.main.view", "notices.access"),
        "roles": ("super_admin", "admin", "principal", "director", "teacher"),
        "how_to": "Create, approve, schedule, or publish official circulars in [Notices & Circulars](/admin/notices) or [Announcements](/admin/announcements).",
    },
    {
        "key": "campus_devices",
        "title": "Campus Facilities & Smart Devices",
        "route": "/admin/campus/device-management",
        "keywords": ("iot", "device", "fan", "light", "ac", "projector", "switch", "smart room", "space booking", "maintenance"),
        "permissions": ("campus.screen.main.view", "campus.access"),
        "roles": ("super_admin", "admin", "principal", "director", "teacher"),
        "how_to": "Control classroom devices or manage campus facilities in [Device Management](/admin/campus/device-management) and [Campus Hub](/admin/campus).",
    },
    {
        "key": "website_cms",
        "title": "Public Website CMS & SEO",
        "route": "/admin/website",
        "keywords": ("website", "cms", "page", "seo", "theme", "menu", "navigation", "media", "banner"),
        "permissions": ("website_cms.view", "system_config.screen.main.view"),
        "roles": ("super_admin", "admin", "principal", "director"),
        "how_to": "Customize pages, themes, navigation, forms, and SEO in [Website CMS](/admin/website) ([Pages](/admin/website/pages), [Page Builder](/admin/website/builder), [SEO](/admin/website/seo)).",
    },
    {
        "key": "users_roles",
        "title": "Users, Roles & Permissions",
        "route": "/admin/roles",
        "keywords": ("role", "permission", "rbac", "user account", "create user", "delete user", "access control"),
        "permissions": ("roles_permissions.screen.main.view", "users.screen.main.view"),
        "roles": ("super_admin", "admin", "institute_admin"),
        "how_to": "Manage users in [User Directory](/admin/users) and edit or publish role permissions in [Roles & Permissions](/admin/roles).",
    },
    {
        "key": "vault_audit",
        "title": "Vault Secrets & Security Audit Logs",
        "route": "/admin/vault",
        "keywords": ("vault", "secret", "api key", "gemini", "grok", "groq", "audit", "security", "backup"),
        "permissions": ("vault_secrets.screen.main.view", "audit_logs.screen.main.view"),
        "roles": ("super_admin", "institute_admin"),
        "how_to": "Rotate AI/gateway credentials in [Vault & Secrets](/admin/vault) and review audit trails in [Audit Logs](/admin/audit-log).",
    },
    {
        "key": "student_portal",
        "title": "Student Self-Service Portal",
        "route": "/student/dashboard",
        "keywords": ("my timetable", "my homework", "my fees", "my exams", "apply leave", "submit homework", "student portal"),
        "permissions": ("academic_student_portal.screen.dashboard.view",),
        "roles": ("student",),
        "how_to": "Submit homework in [Student Homework](/student/homework), apply for leave in [Leave Application](/student/leave-application), or pay fees in [My Fees](/student/fees).",
    },
    {
        "key": "teacher_portal",
        "title": "Teacher Academic Portal",
        "route": "/teacher/dashboard",
        "keywords": ("grade homework", "my classes", "teacher attendance", "upload material", "teacher portal"),
        "permissions": ("academic_teacher_portal.screen.dashboard.view",),
        "roles": ("teacher",),
        "how_to": "Grade submissions in [Submissions](/teacher/submissions), mark attendance in [Attendance](/teacher/attendance), or share materials in [LMS](/teacher/lms).",
    },
]


def _entry_permitted_for_user(entry: Dict[str, Any], user: Dict[str, Any]) -> bool:
    if not user:
        return True
    req = entry.get("permissions") or ()
    denied = set(user.get("denied_permissions") or [])
    if req and any(p in denied for p in req):
        return False
    if user.get("is_system_root") is True or "*" in set(user.get("permissions") or []):
        role = (user.get("role") or "").lower().strip()
        if role == "student" and entry["key"] not in ("student_portal",):
            return False
        return True
    if user.get("permissions") and req:
        return has_permission(user, *req)
    role = (user.get("role") or "").lower().strip()
    return role in (entry.get("roles") or ())


def get_erp_enterprise_tools(institute_id: str) -> List[Any]:
    """Return SP-backed, RBAC-gated non-destructive enterprise ERP tools scoped to institute_id."""

    @tool
    def get_fee_collection_report(date_or_month: str = "this_month", class_name: str = "") -> str:
        """Generate real institute fee collection report with total billed, collected, pending, and collection rate.
        Input: date_or_month (e.g. 'this_month', 'April 2026'), optional class_name.
        Use when authorized user asks for fee collection summary, revenue, or collection rate."""
        err = _check_tool_rbac(
            ("fee_management.screen.student_fees.view", "fee_management.screen.student_fees.read", "fee_management.access", "fee_management.screen.finance_suite.view", "fees.view"),
            "view institute fee collection reports",
            fallback_roles=("finance", "accountant"),
        )
        if err:
            return err
        try:
            data = _call_sp_sync(
                "fn_ai_admin_fee_collection_report",
                "%s::UUID, %s",
                (institute_id, class_name or None),
                institute_id,
            )
            billed = float(data.get("total_billed") or 0)
            collected = float(data.get("total_collected") or 0)
            pending = float(data.get("total_pending") or 0)
            rate = float(data.get("collection_rate") or 0)
            inv_count = int(data.get("invoice_count") or 0)
            overdue_count = int(data.get("overdue_count") or 0)

            title_date = date_or_month.replace("_", " ").title() if date_or_month != "this_month" else "Current Session"
            scope_lbl = f" ({class_name})" if class_name else " (All Classes)"

            lines = [
                f"Here is the live fee collection report for **{title_date}**{scope_lbl}.",
                "",
                f"• Total Billed ({inv_count} invoices): {format_inr(billed)}",
                f"• Total Collected: {format_inr(collected)}",
                f"• Total Pending: {format_inr(pending)}",
                f"• Overdue Invoices: {overdue_count}",
                f"• Collection Rate: {rate:.1f}%",
            ]
            breakdown = data.get("class_breakdown") or []
            if breakdown:
                lines.append("")
                lines.append("**Top Classes by Pending Dues:**")
                for b in breakdown[:5]:
                    lines.append(f"  - {b.get('class_name')}: Collected {format_inr(b.get('collected', 0))} | Pending {format_inr(b.get('pending', 0))}")

            lines.extend([
                "",
                f":::card type=\"fee_report\" title=\"Fee Collection Report - {title_date}\" subtitle=\"Class-wise, Student-wise and Summary View\" action=\"View Report\" url=\"/admin/student-fees\" :::",
            ])
            return "\n".join(lines)
        except Exception as e:
            return f"Error retrieving fee collection report: {str(e)}"

    @tool
    def get_pending_fee_students(class_name: str = "", limit: int = 50) -> str:
        """List students with outstanding pending fees, total defaulters, and student-wise dues.
        Input: optional class_name (e.g. 'Class 10'), limit of rows (default 50, max 100).
        Use when authorized user asks for pending fees, fee defaulters, or an Excel/CSV fee roster."""
        err = _check_tool_rbac(
            ("fee_management.screen.student_fees.view", "fee_management.screen.student_fees.read", "fee_management.screen.fee_defaulters.view", "fee_management.access", "fees.view"),
            "view pending student fees",
            fallback_roles=("finance", "accountant"),
        )
        if err:
            return err
        try:
            data = _call_sp_sync(
                "fn_ai_admin_pending_fee_students",
                "%s::UUID, %s, %s::INT",
                (institute_id, class_name or None, max(1, min(int(limit or 50), 100))),
                institute_id,
            )
            rows = data.get("rows") or []
            if not rows:
                return "No outstanding pending fee invoices found for the selected criteria. Open [Student Fees](/admin/student-fees) to inspect fee schedules."

            lines = [
                "### 📋 Outstanding Pending Fees Summary",
                f"• Total Pending Students: {int(data.get('total_students') or 0)}",
                f"• Total Outstanding Balance: {format_inr(data.get('total_pending_dues') or 0)}",
                f"• Highest Pending Amount: {format_inr(data.get('highest_amount') or 0)}",
                f"• Lowest Pending Amount: {format_inr(data.get('lowest_amount') or 0)}",
                "",
                "### 📊 Student-Wise Detailed Pending Fee Roster",
                "| Student Name | Class | Roll No | Admission No | Fee Type | Total Billed | Paid Amount | Pending Dues | Status | Due Date |",
                "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |",
            ]
            for r in rows:
                lines.append(
                    f"| {r.get('name')} | {r.get('class')} | {r.get('roll')} | {r.get('adm_no')} | {r.get('fee_type')} | {format_inr(r.get('billed', 0))} | {format_inr(r.get('paid', 0))} | {format_inr(r.get('balance', 0))} | {r.get('status')} | {r.get('due_date')} |"
                )
            lines.extend([
                "",
                ":::card type=\"pending_fee_list\" title=\"Pending Fee Defaulters List\" subtitle=\"Student-wise outstanding balances and reminder status\" action=\"View Full Pending Fee List\" url=\"/admin/student-fees\" :::",
            ])
            return "\n".join(lines)
        except Exception as e:
            return f"Error retrieving pending fee students: {str(e)}"

    @tool
    def get_institute_attendance_summary(date: str = "today", class_name: str = "") -> str:
        """Get live institute-wide or class-specific student and staff attendance metrics for a date.
        Input: date ('today', 'yesterday', or 'YYYY-MM-DD' / 'DD/MM/YYYY'), optional class_name."""
        err = _check_tool_rbac(
            ("attendance.screen.main.view", "attendance.screen.main.read", "attendance.access", "academic_teacher_portal.screen.attendance.view", "attendance.view"),
            "view attendance analytics",
            fallback_roles=("teacher", "hr"),
        )
        if err:
            return err
        try:
            d_clean = (date or "today").strip().lower()
            target_dt = datetime.now().date()
            if d_clean == "yesterday":
                target_dt = target_dt - timedelta(days=1)
            elif d_clean not in ("", "today"):
                for fmt in ("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y"):
                    try:
                        target_dt = datetime.strptime(d_clean, fmt).date()
                        break
                    except ValueError:
                        continue

            data = _call_sp_sync(
                "fn_ai_admin_attendance_summary",
                "%s::UUID, %s::DATE, %s",
                (institute_id, target_dt.isoformat(), class_name or None),
                institute_id,
            )
            total = int(data.get("total_students") or 0)
            present = int(data.get("present") or 0)
            absent = int(data.get("absent") or 0)
            late = int(data.get("late") or 0)
            on_leave = int(data.get("on_leave") or 0)
            rate = float(data.get("attendance_rate") or 0)
            staff_tot = int(data.get("staff_total_marked") or 0)
            staff_pres = int(data.get("staff_present") or 0)

            lines = [
                f"📊 **Attendance Summary for {target_dt.strftime('%d/%m/%Y')}**",
                "",
                f"• Total Student Records Marked: {total}",
                f"• Present: {present} ({rate:.1f}%)",
                f"• Absent: {absent} | Late: {late} | On Leave: {on_leave}",
                f"• Staff Present Today: {staff_pres} / {staff_tot} marked",
            ]
            cls_stats = data.get("class_breakdown") or []
            if cls_stats:
                lines.append("")
                lines.append("**Class-wise Breakdown (Lowest First):**")
                for c in cls_stats[:6]:
                    lines.append(f"  - {c.get('class_name')}: {c.get('present')}/{c.get('total')} ({c.get('rate')}%)")

            lines.extend([
                "",
                ":::card type=\"attendance_summary\" title=\"Daily Attendance Overview\" subtitle=\"Class-by-class live attendance registers\" action=\"Open Attendance Hub\" url=\"/admin/attendance\" :::",
            ])
            return "\n".join(lines)
        except Exception as e:
            return f"Error retrieving attendance summary: {str(e)}"

    @tool
    def get_student_enrollment_overview(class_name: str = "") -> str:
        """Get live student enrollment counts, active/inactive profiles, class distribution, and admission pipeline totals."""
        err = _check_tool_rbac(
            ("users.screen.main.view", "users.access", "admissions.screen.main.view", "admissions.access", "students.view"),
            "view student enrollment statistics",
            fallback_roles=("teacher", "registrar"),
        )
        if err:
            return err
        try:
            data = _call_sp_sync(
                "fn_ai_admin_student_enrollment_overview",
                "%s::UUID, %s",
                (institute_id, class_name or None),
                institute_id,
            )
            lines = [
                "👥 **Student Enrollment Overview**",
                "",
                f"• Total Enrolled Students: {int(data.get('total_enrolled') or 0)}",
                f"• Active Profiles: {int(data.get('active_profiles') or 0)}",
                f"• Inactive / Locked Profiles: {int(data.get('inactive_profiles') or 0)}",
                f"• Pending Admission Applications: {int(data.get('pending_admissions') or 0)}",
                f"• Enrolled via Admissions: {int(data.get('enrolled_admissions') or 0)}",
            ]
            cb = data.get("class_breakdown") or []
            if cb:
                lines.append("")
                lines.append("**Class-wise Enrollment:**")
                for item in cb[:8]:
                    lines.append(f"  - {item.get('class_name')}: {item.get('count')} students")

            lines.extend([
                "",
                ":::card type=\"student_overview\" title=\"Student Enrollment Directory\" subtitle=\"Student rosters, admission numbers and profile verifications\" action=\"Open Student Management\" url=\"/admin/students\" :::",
            ])
            return "\n".join(lines)
        except Exception as e:
            return f"Error retrieving student enrollment: {str(e)}"

    @tool
    def search_institute_students(query: str = "", class_name: str = "", limit: int = 15) -> str:
        """Search enrolled students by name, roll number, or admission number (non-sensitive summary).
        Input: query (name/roll/admission number), optional class_name, limit (max 50)."""
        err = _check_tool_rbac(
            ("users.screen.main.view", "users.access", "admissions.screen.main.view", "academic_teacher_portal.screen.student_directory.view"),
            "search student directory",
            fallback_roles=("teacher", "registrar", "finance", "accountant"),
        )
        if err:
            return err
        try:
            data = _call_sp_sync(
                "fn_ai_admin_student_search",
                "%s::UUID, %s, %s, %s::INT",
                (institute_id, query or None, class_name or None, max(1, min(int(limit or 15), 50))),
                institute_id,
            )
            students = data.get("students") or []
            if not students:
                return f"No students matched query '{query}' in class '{class_name or 'All'}'."
            lines = [f"🔎 Found **{int(data.get('total_matching') or len(students))}** matching student(s):", ""]
            for s in students:
                lines.append(
                    f"• **{s.get('full_name')}** — Class: {s.get('class')} | Roll: {s.get('roll_number')} | Adm: {s.get('admission_number')} | Status: {s.get('status')}"
                )
            lines.append("\nManage student profiles in [Student Management](/admin/students).")
            return "\n".join(lines)
        except Exception as e:
            return f"Error searching students: {str(e)}"

    @tool
    def get_admission_pipeline_summary() -> str:
        """Get live admissions application funnel grouped by workflow status and applying grade."""
        err = _check_tool_rbac(
            ("admissions.screen.main.view", "admissions.screen.main.read", "admissions.access"),
            "view admission pipeline",
            fallback_roles=("registrar",),
        )
        if err:
            return err
        try:
            data = _call_sp_sync("fn_ai_admin_admission_pipeline", "%s::UUID", (institute_id,), institute_id)
            total = int(data.get("total_applications") or 0)
            lines = ["🎓 **Admissions Pipeline Summary**", "", f"• Total Admission Applications: {total}"]
            for s in (data.get("by_status") or []):
                lines.append(f"  - {str(s.get('status', '')).replace('_', ' ').title()}: {s.get('count')}")
            if data.get("by_grade"):
                lines.append("")
                lines.append("**Top Applied Grades:**")
                for g in data["by_grade"][:6]:
                    lines.append(f"  - {g.get('grade')}: {g.get('count')}")
            lines.append("\nReview or process applications in [Admissions & Applications](/admin/admissions).")
            return "\n".join(lines)
        except Exception as e:
            return f"Error retrieving admission pipeline: {str(e)}"

    @tool
    def get_exam_overview(class_name: str = "", limit: int = 15) -> str:
        """Get upcoming and recent institute examinations and published result metrics."""
        err = _check_tool_rbac(
            ("exam_system.screen.list.view", "exam_system.access", "results_assessment.screen.main.view", "academic_teacher_portal.screen.exams.view", "academic_student_portal.screen.exams.view"),
            "view examination schedule",
            fallback_roles=("teacher", "student", "parent"),
        )
        if err:
            return err
        try:
            data = _call_sp_sync(
                "fn_ai_admin_exam_schedule_overview",
                "%s::UUID, %s, %s::INT",
                (institute_id, class_name or None, max(1, min(int(limit or 15), 30))),
                institute_id,
            )
            exams = data.get("exams") or []
            lines = [
                "📝 **Examinations Overview**",
                "",
                f"• Total Exams: {int(data.get('total_exams') or 0)} (Upcoming: {int(data.get('upcoming_exams') or 0)}, Published Results: {int(data.get('published_exams') or 0)})",
            ]
            for e in exams[:10]:
                dt = str(e.get("exam_date") or "TBD")[:10]
                lines.append(f"  - **{e.get('title')}** ({e.get('subject_name')}) • Date: {dt} | Status: {e.get('status')}")
            lines.append("\nOpen [Exams](/admin/exams) or [Results & Assessment](/admin/results-assessment).")
            return "\n".join(lines)
        except Exception as e:
            return f"Error retrieving exams overview: {str(e)}"

    @tool
    def get_hostel_status_summary() -> str:
        """Get live hostel rooms, bed occupancy, active boarders, and open maintenance complaints."""
        err = _check_tool_rbac(
            ("hostel_mgmt.screen.main.view", "hostel_mgmt.access", "academic_teacher_portal.screen.hostel.view"),
            "view hostel occupancy",
            fallback_roles=("warden", "hostel_warden"),
        )
        if err:
            return err
        try:
            data = _call_sp_sync("fn_ai_admin_hostel_summary", "%s::UUID", (institute_id,), institute_id)
            total_beds = int(data.get("total_beds") or 0)
            occ = int(data.get("occupied_beds") or 0)
            pct = (occ / total_beds * 100.0) if total_beds > 0 else 0.0
            lines = [
                "🏨 **Hostel Management & Occupancy Overview**",
                "",
                f"• Total Rooms: {int(data.get('total_rooms') or 0)}",
                f"• Total Bed Capacity: {total_beds}",
                f"• Occupied Beds: {occ} ({pct:.1f}%)",
                f"• Vacant Beds Available: {int(data.get('vacant_beds') or 0)}",
                f"• Active Hostel Admissions: {int(data.get('active_admissions') or 0)}",
                f"• Open Complaints: {int(data.get('open_complaints') or 0)}",
                "",
                ":::card type=\"hostel_summary\" title=\"Hostel Occupancy & Facilities\" subtitle=\"Real-time bed allocation and warden maintenance desk\" action=\"Open Hostel Management\" url=\"/admin/hostel\" :::",
            ]
            return "\n".join(lines)
        except Exception as e:
            return f"Error retrieving hostel status: {str(e)}"

    @tool
    def get_library_status_summary() -> str:
        """Get live library titles, copies available, issued books, and overdue returns."""
        err = _check_tool_rbac(
            ("library_catalog.screen.main.view", "library_catalog.access", "academic_teacher_portal.screen.library.view"),
            "view library circulation stats",
            fallback_roles=("librarian",),
        )
        if err:
            return err
        try:
            data = _call_sp_sync("fn_ai_admin_library_summary", "%s::UUID", (institute_id,), institute_id)
            lines = [
                "📚 **Library Circulation & Stock Summary**",
                "",
                f"• Catalogued Titles: {int(data.get('total_titles') or 0)} ({int(data.get('total_copies') or 0)} total copies)",
                f"• Available Copies: {int(data.get('available_copies') or 0)}",
                f"• Currently Issued / Borrowed: {int(data.get('currently_issued') or 0)}",
                f"• Overdue Returns: {int(data.get('overdue_count') or 0)}",
                "",
                ":::card type=\"library_summary\" title=\"Library Circulation Desk\" subtitle=\"Catalogue search, book issue tracking, and overdue reminders\" action=\"Open Library Desk\" url=\"/admin/library\" :::",
            ]
            return "\n".join(lines)
        except Exception as e:
            return f"Error retrieving library status: {str(e)}"

    @tool
    def get_transport_fleet_summary() -> str:
        """Get live transport routes, vehicle counts, on-route status, and students on board."""
        err = _check_tool_rbac(
            ("bus_tracking.screen.vehicles.view", "bus_tracking.screen.routes.view", "bus_tracking.access", "driver_portal.screen.dashboard.view"),
            "view transport fleet status",
            fallback_roles=("transport", "driver"),
        )
        if err:
            return err
        try:
            data = _call_sp_sync("fn_ai_admin_transport_summary", "%s::UUID", (institute_id,), institute_id)
            lines = [
                "🚌 **Transport Fleet & Routes Summary**",
                "",
                f"• Bus Routes: {int(data.get('active_routes') or 0)} active / {int(data.get('total_routes') or 0)} total",
                f"• Registered Vehicles: {int(data.get('active_vehicles') or 0)} active / {int(data.get('total_vehicles') or 0)} total",
                f"• On-Route Right Now: {int(data.get('on_route_vehicles') or 0)}",
                f"• Students On Board: {int(data.get('students_on_board') or 0)}",
                "",
                ":::card type=\"transport_summary\" title=\"Transport Fleet Tracking\" subtitle=\"Live GPS routes, stops and driver assignments\" action=\"Open Fleet Management\" url=\"/admin/fleet\" :::",
            ]
            return "\n".join(lines)
        except Exception as e:
            return f"Error retrieving transport fleet summary: {str(e)}"

    @tool
    def get_hr_staff_summary() -> str:
        """Get live HR overview: total staff, teachers, leave requests, active jobs, onboarding, and policies."""
        err = _check_tool_rbac(
            ("hr_suite.screen.overview.view", "hr_suite.access", "staff_payroll.screen.staff_registry.view", "staff_payroll.access"),
            "view HR and workforce metrics",
            fallback_roles=("hr",),
        )
        if err:
            return err
        try:
            data = _call_sp_sync("fn_ai_admin_hr_workforce_summary", "%s::UUID", (institute_id,), institute_id)
            lines = [
                "💼 **HR & Workforce Operational Overview**",
                "",
                f"• Total Non-Student Staff: {int(data.get('total_staff') or 0)} (Teachers: {int(data.get('teaching_staff') or 0)})",
                f"• Staff Present Today: {int(data.get('staff_present_today') or 0)}",
                f"• Pending Leave Requests: {int(data.get('pending_leaves') or 0)}",
                f"• Active Job Openings: {int(data.get('active_job_openings') or 0)} (Open Applications: {int(data.get('open_applications') or 0)})",
                f"• In-Progress Onboardings: {int(data.get('active_onboardings') or 0)}",
                f"• Published HR Policies: {int(data.get('published_policies') or 0)}",
                "",
                ":::card type=\"hr_summary\" title=\"HR & Staff Management Desk\" subtitle=\"Staff directory, recruitment, onboarding and policy records\" action=\"Open HR Suite\" url=\"/admin/hr/overview\" :::",
            ]
            return "\n".join(lines)
        except Exception as e:
            return f"Error retrieving HR staff summary: {str(e)}"

    @tool
    def draft_institute_notice(title: str, content: str, target_audience: str = "All", is_urgent: bool = False) -> str:
        """Draft a formal notice preview WITHOUT publishing it to the database.
        Input: title, content, target_audience, is_urgent."""
        err = _check_tool_rbac(
            ("notices.screen.main.view", "notices.access", "academic_teacher_portal.screen.notices.view"),
            "draft institute notices",
            fallback_roles=("teacher",),
        )
        if err:
            return err
        lines = [
            "📝 **Notice Draft Preview (Not Published Automatically)**",
            "",
            f"**Title:** {title}",
            f"**Audience:** {target_audience}",
            f"**Priority:** {'🚨 Urgent' if is_urgent else 'Standard'}",
            "",
            "**Draft Body:**",
            f"> {content}",
            "",
            "To review and publish this notice manually, open [Notices & Circulars](/admin/notices).",
        ]
        return "\n".join(lines)

    @tool
    def correlate_attendance_and_fees(class_name: str = "") -> str:
        """Live cross-module correlation linking 60-day student attendance rates with pending fee balances."""
        err = _check_tool_rbac(
            ("fee_management.screen.student_fees.view", "fee_management.access", "fees.view"),
            "analyze fee data for correlation",
            fallback_roles=("finance", "accountant"),
        )
        if err:
            return err
        err_att = _check_tool_rbac(
            ("attendance.screen.main.view", "attendance.access", "attendance.view"),
            "analyze attendance data for correlation",
            fallback_roles=("teacher",),
        )
        if err_att:
            return err_att
        try:
            data = _call_sp_sync(
                "fn_ai_admin_attendance_fee_correlation",
                "%s::UUID, %s",
                (institute_id, class_name or None),
                institute_id,
            )
            scope = class_name or "All Classes"
            lines = [
                f"🔍 **Cross-Module Intelligence ({scope} — Last 60 Days)**",
                "",
                f"• Total Students Analyzed: {int(data.get('analyzed_students') or 0)} (with attendance logs: {int(data.get('with_attendance_data') or 0)})",
                f"• Fees Cleared & Regular Attendance (≥80%): {int(data.get('cleared_regular') or 0)}",
                f"• Fees Cleared & Low Attendance (<80%): {int(data.get('cleared_low_att') or 0)}",
                f"• Pending Dues & Regular Attendance: {int(data.get('due_regular') or 0)}",
                f"• Pending Dues & Low Attendance (<80%): {int(data.get('due_low_att') or 0)}",
                "",
                ":::card type=\"cross_module_insight\" title=\"Attendance & Fee Correlation\" subtitle=\"Compare in Reports Hub\" action=\"Open Reports Hub\" url=\"/admin/reports\" :::",
            ]
            return "\n".join(lines)
        except Exception as e:
            return f"Error computing correlation: {str(e)}"

    @tool
    def get_admin_navigation_guide(topic: str = "") -> str:
        """Find exact ERP navigation path & permission guidance when a user asks how to perform an action
        (including create/edit/delete/approve/refund/role changes/device control/vault keys)."""
        user = get_current_user_context()
        q = (topic or "").lower().strip()

        matched: List[Dict[str, Any]] = []
        for entry in ADMIN_NAVIGATION_CATALOG:
            if not q or any(kw in q for kw in entry["keywords"]) or q in entry["title"].lower() or q in entry["key"]:
                matched.append(entry)

        if not matched:
            matched = [e for e in ADMIN_NAVIGATION_CATALOG if _entry_permitted_for_user(e, user)][:8]

        topic_suffix = f' for "{topic}"' if topic else ''
        lines = [
            f"🧭 **ERP Navigation & Action Guide**{topic_suffix}:",
            "",
        ]
        for entry in matched[:6]:
            permitted = _entry_permitted_for_user(entry, user)
            status_badge = "✅ Permitted for your account" if permitted else "🔒 Requires additional RBAC permission (contact Administrator)"
            lines.append(f"• **[{entry['title']}]({entry['route']})** — {status_badge}")
            lines.append(f"  {entry['how_to']}")

        lines.extend([
            "",
            "*Note: For institutional security, destructive and state-changing actions (delete, refund, approve, role/permission edits, API secrets, broadcasts, device toggles) are performed manually by authorized users on the linked screen.*",
        ])
        return "\n".join(lines)

    @tool
    def get_my_ai_capabilities() -> str:
        """Summarize the logged-in user's role, permitted modules, accessible screens, and safe AI capabilities."""
        user = get_current_user_context()
        role = user.get("role") or "user"
        is_root = bool(user.get("is_system_root"))
        perms = list(user.get("permissions") or [])
        accessible = [e for e in ADMIN_NAVIGATION_CATALOG if _entry_permitted_for_user(e, user)]

        lines = [
            f"🛡️ **Your Access & AI Assistant Profile**",
            "",
            f"• Role: **{role}**{' (System Root)' if is_root else ''}",
            f"• Granted Permission Keys: **{'All (`*`)' if is_root or '*' in perms else len(perms)}**",
            f"• Safety Policy: Read-only analytics, drafts, study help, document exports, and step-by-step UI navigation. Destructive/mutating changes are never run automatically.",
            "",
            "**Accessible ERP Screens for Your Account:**",
        ]
        for e in accessible[:12]:
            lines.append(f"  - [{e['title']}]({e['route']})")
        return "\n".join(lines)

    return [
        get_fee_collection_report,
        get_pending_fee_students,
        get_institute_attendance_summary,
        get_student_enrollment_overview,
        search_institute_students,
        get_admission_pipeline_summary,
        get_exam_overview,
        get_hostel_status_summary,
        get_library_status_summary,
        get_transport_fleet_summary,
        get_hr_staff_summary,
        draft_institute_notice,
        correlate_attendance_and_fees,
        get_admin_navigation_guide,
        get_my_ai_capabilities,
    ]
