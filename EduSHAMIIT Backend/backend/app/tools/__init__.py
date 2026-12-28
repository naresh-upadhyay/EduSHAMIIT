"""
EduSHAMIIT AI Tools - Enterprise tools registry for Shami AI assistant.
Role- & permission-based filtering + non-destructive enforcement ensures:
1. Users can only access tools their actual RBAC permissions allow.
2. Mutating/destructive tools (delete, approve, broadcast, IoT toggles, DB writes,
   payment link creation) are never bound to the AI — the AI guides users to the
   exact screen via `get_admin_navigation_guide` instead.
"""
from typing import Any, Dict, List, Optional, Sequence, Tuple
from app.tools.student_tools import get_student_tools
from app.tools.teacher_tools import get_teacher_tools
from app.tools.fee_tools import get_fee_tools
from app.tools.academic_tools import get_academic_tools
from app.tools.whatsapp_tools import get_whatsapp_tools
from app.tools.iot_tools import get_iot_tools
from app.tools.rag_tools import get_rag_tools
from app.tools.erp_enterprise_tools import get_erp_enterprise_tools
from app.middleware.auth import get_current_user_context
from app.services.rbac_service import has_permission


# Mutating / destructive tools must NEVER be auto-executed by AI; users perform them in UI
MUTATING_BLOCKED_TOOLS = {
    "create_razorpay_link",
    "send_whatsapp_message",
    "send_bulk_whatsapp",
    "control_classroom_device",
    "schedule_device_action",
    "create_notice",
    "auto_grade_homework",
    "submit_homework",
    "apply_leave",
    "upload_material",
}


# Per-tool dynamic RBAC permission requirements (matches rbac_permission_catalog)
TOOL_REQUIRED_PERMISSIONS: Dict[str, Tuple[str, ...]] = {
    # Enterprise / Admin / Finance / HR / Operations
    "get_fee_collection_report": ("fee_management.screen.student_fees.view", "fee_management.screen.student_fees.read", "fee_management.access", "fee_management.screen.finance_suite.view", "fees.view"),
    "get_pending_fee_students": ("fee_management.screen.student_fees.view", "fee_management.screen.student_fees.read", "fee_management.screen.fee_defaulters.view", "fee_management.access", "fees.view"),
    "get_institute_attendance_summary": ("attendance.screen.main.view", "attendance.screen.main.read", "attendance.access", "academic_teacher_portal.screen.attendance.view", "attendance.view"),
    "get_student_enrollment_overview": ("users.screen.main.view", "users.access", "admissions.screen.main.view", "admissions.access", "students.view"),
    "search_institute_students": ("users.screen.main.view", "users.access", "admissions.screen.main.view", "academic_teacher_portal.screen.student_directory.view"),
    "get_admission_pipeline_summary": ("admissions.screen.main.view", "admissions.screen.main.read", "admissions.access"),
    "get_exam_overview": ("exam_system.screen.list.view", "exam_system.access", "results_assessment.screen.main.view", "academic_teacher_portal.screen.exams.view", "academic_student_portal.screen.exams.view"),
    "get_hostel_status_summary": ("hostel_mgmt.screen.main.view", "hostel_mgmt.access", "academic_teacher_portal.screen.hostel.view"),
    "get_library_status_summary": ("library_catalog.screen.main.view", "library_catalog.access", "academic_teacher_portal.screen.library.view"),
    "get_transport_fleet_summary": ("bus_tracking.screen.vehicles.view", "bus_tracking.screen.routes.view", "bus_tracking.access", "driver_portal.screen.dashboard.view"),
    "get_hr_staff_summary": ("hr_suite.screen.overview.view", "hr_suite.access", "staff_payroll.screen.staff_registry.view", "staff_payroll.access"),
    "draft_institute_notice": ("notices.screen.main.view", "notices.access", "academic_teacher_portal.screen.notices.view"),
    "correlate_attendance_and_fees": ("fee_management.screen.student_fees.view", "attendance.screen.main.view", "attendance.view", "fees.view"),
    # Teacher read-only tools
    "get_class_students": ("academic_teacher_portal.screen.student_directory.view", "users.screen.main.view", "classes.screen.main.view"),
    "get_class_performance": ("academic_teacher_portal.screen.gradebook.view", "results_assessment.screen.main.view", "exam_system.screen.analytics.view"),
    "get_at_risk_students": ("academic_teacher_portal.screen.student_directory.view", "results_assessment.screen.main.view", "attendance.screen.main.view"),
    "get_submission_status": ("academic_teacher_portal.screen.submissions.view", "academic_teacher_portal.screen.homework.view", "lms.screen.reports.view"),
    "get_attendance_stats": ("academic_teacher_portal.screen.attendance.view", "attendance.screen.main.view", "attendance.view"),
    "get_teacher_schedule": ("academic_teacher_portal.screen.dashboard.view", "classes.screen.main.view"),
    "get_pending_tasks": ("academic_teacher_portal.screen.dashboard.view", "work_management.screen.main.view"),
    "generate_report": ("results_assessment.screen.main.view", "academic_teacher_portal.screen.results_assessment.view"),
    "get_leave_balance": ("academic_teacher_portal.screen.leave.view", "attendance.screen.main.tab.leaves.view"),
    "get_salary_info": ("academic_teacher_portal.screen.salary.view", "staff_payroll.screen.staff_salary.view"),
    "get_exam_analytics": ("exam_system.screen.analytics.view", "academic_teacher_portal.screen.exams.view", "results_assessment.screen.main.view"),
    "get_classroom_device_status": ("campus.screen.main.view", "campus.access"),
    # Student / Parent read-only self tools
    "get_timetable": ("academic_student_portal.screen.dashboard.view", "classes.screen.main.view", "academic_teacher_portal.screen.classes.view"),
    "get_homework": ("academic_student_portal.screen.homework.view", "lms.screen.home.view"),
    "get_fee_status": ("academic_student_portal.screen.fees.view", "fee_management.screen.student_fees.view", "fee_management.access", "fees.view"),
    "get_attendance": ("academic_student_portal.screen.attendance.view", "attendance.screen.main.view", "attendance.view"),
    "get_exam_info": ("academic_student_portal.screen.exams.view", "exam_system.screen.list.view"),
    "get_bus_location": ("academic_student_portal.screen.transport.view", "bus_tracking.screen.live_dashboard.view", "driver_portal.screen.dashboard.view"),
    "get_performance": ("academic_student_portal.screen.results.view", "results_assessment.screen.main.view"),
    "get_notifications": ("academic_student_portal.screen.notifications.view", "alerts_notifications.screen.main.view"),
    "get_library_status": ("academic_student_portal.screen.library.view", "library_catalog.screen.main.view"),
    "get_achievements": ("academic_student_portal.screen.achievements.view", "leaderboard_xp.screen.main.view"),
    "get_events": ("academic_student_portal.screen.calendar.view", "calendar.screen.main.view"),
    "get_leaderboard": ("academic_student_portal.screen.achievements.view", "leaderboard_xp.screen.main.view"),
    "get_notices": ("academic_student_portal.screen.notices.view", "notices.screen.main.view"),
    "get_live_class": ("academic_student_portal.screen.live_classes.view", "live_classes.screen.main.view"),
    "get_child_attendance": ("academic_student_portal.screen.attendance.view", "attendance.screen.main.view"),
    "get_child_results": ("academic_student_portal.screen.results.view", "results_assessment.screen.main.view"),
    # Safe academic generation & guidance tools (always safe / permissioned where noted)
    "get_admin_navigation_guide": (),
    "get_my_ai_capabilities": (),
    "answer_general": (),
    "get_institute_info": (),
    "search_curriculum": (),
    "explain_concept": (),
    "generate_study_plan": (),
    "generate_practice": (),
    "generate_questions": (),
    "create_lesson_plan": (),
    "generate_remedial_plan": (),
    "explain_pedagogy": (),
    "generate_document": (),
    "generate_image": (),
}


ROLE_TOOLS: Dict[str, List[str]] = {
    "super_admin": ["*"],
    "superadmin": ["*"],
    "institute_admin": ["*"],
    "instituteadmin": ["*"],
    "system_admin": ["*"],
    "systemadmin": ["*"],
    "admin": ["*"],
    "director": ["*"],
    "principal": ["*"],
    "registrar": [
        "get_student_enrollment_overview", "search_institute_students", "get_admission_pipeline_summary",
        "get_exam_overview", "get_notices", "generate_document", "get_admin_navigation_guide",
        "get_my_ai_capabilities", "answer_general",
    ],
    "hr": [
        "get_hr_staff_summary", "get_institute_attendance_summary", "get_leave_balance",
        "draft_institute_notice", "get_notices", "generate_document", "get_admin_navigation_guide",
        "get_my_ai_capabilities", "answer_general",
    ],
    "finance": [
        "get_fee_status", "get_fee_collection_report", "get_pending_fee_students",
        "search_institute_students", "correlate_attendance_and_fees", "generate_document",
        "get_admin_navigation_guide", "get_my_ai_capabilities", "answer_general",
    ],
    "accountant": [
        "get_fee_status", "get_fee_collection_report", "get_pending_fee_students",
        "search_institute_students", "correlate_attendance_and_fees", "generate_document",
        "get_admin_navigation_guide", "get_my_ai_capabilities", "answer_general",
    ],
    "librarian": [
        "get_library_status_summary", "get_library_status", "get_notices",
        "generate_document", "get_admin_navigation_guide", "get_my_ai_capabilities", "answer_general",
    ],
    "warden": [
        "get_hostel_status_summary", "get_notices", "generate_document",
        "get_admin_navigation_guide", "get_my_ai_capabilities", "answer_general",
    ],
    "hostel_warden": [
        "get_hostel_status_summary", "get_notices", "generate_document",
        "get_admin_navigation_guide", "get_my_ai_capabilities", "answer_general",
    ],
    "transport": [
        "get_transport_fleet_summary", "get_bus_location", "get_notices",
        "get_admin_navigation_guide", "get_my_ai_capabilities", "answer_general",
    ],
    "driver": [
        "get_transport_fleet_summary", "get_bus_location", "get_notices",
        "get_admin_navigation_guide", "get_my_ai_capabilities", "answer_general",
    ],
    "teacher": [
        "search_curriculum", "get_class_students", "get_class_performance",
        "get_at_risk_students", "generate_questions", "create_lesson_plan",
        "get_classroom_device_status", "get_submission_status",
        "generate_remedial_plan", "draft_institute_notice",
        "get_attendance_stats", "get_institute_attendance_summary", "get_teacher_schedule",
        "get_pending_tasks", "generate_report", "explain_pedagogy", "get_leave_balance",
        "get_salary_info", "get_exam_analytics", "get_exam_overview", "search_institute_students",
        "get_admin_navigation_guide", "get_my_ai_capabilities", "answer_general",
        "generate_image", "generate_document",
    ],
    "student": [
        "get_timetable", "get_homework", "get_fee_status", "get_attendance",
        "get_exam_info", "get_bus_location", "get_performance",
        "generate_study_plan", "explain_concept", "get_notifications",
        "get_library_status", "get_achievements", "get_events",
        "get_leaderboard", "get_notices", "answer_general", "generate_practice",
        "get_live_class", "get_admin_navigation_guide", "get_my_ai_capabilities",
        "generate_image", "generate_document",
    ],
    "parent": [
        "get_child_attendance", "get_child_results", "get_fee_status",
        "get_notifications", "get_notices", "get_bus_location",
        "get_admin_navigation_guide", "get_my_ai_capabilities", "answer_general",
    ],
    "guest": [
        "search_curriculum", "get_institute_info", "answer_general",
    ],
}


def get_all_tools(institute_id: str) -> list:
    """Return all read-only / safe AI tools scoped to this institute (deduplicated, fee_tools canonical)."""
    raw = [
        *get_erp_enterprise_tools(institute_id),
        *get_fee_tools(institute_id),
        *get_teacher_tools(institute_id),
        *get_student_tools(institute_id),
        *get_academic_tools(institute_id),
        *get_whatsapp_tools(institute_id),
        *get_iot_tools(institute_id),
        *get_rag_tools(institute_id),
    ]
    deduped = []
    seen = set()
    for t in raw:
        if t.name not in seen:
            seen.add(t.name)
            deduped.append(t)
    return deduped


def _user_permitted_for_tool(tool_name: str, user: Optional[Dict[str, Any]], role_is_wildcard: bool) -> bool:
    """Check dynamic RBAC permissions + explicit denials against TOOL_REQUIRED_PERMISSIONS."""
    if tool_name in MUTATING_BLOCKED_TOOLS:
        return False

    req_perms: Sequence[str] = TOOL_REQUIRED_PERMISSIONS.get(tool_name, ())
    if not user or not isinstance(user, dict):
        return True

    denied = set(user.get("denied_permissions") or [])
    if req_perms and any(p in denied for p in req_perms):
        return False

    if not req_perms:
        return True

    if user.get("is_system_root") is True or "*" in set(user.get("permissions") or []):
        return True

    # If user carries RBAC permissions from fn_rbac_get_effective_permissions, enforce them strictly
    if "permissions" in user and isinstance(user.get("permissions"), list):
        perms_list = user.get("permissions") or []
        if len(perms_list) > 0:
            return has_permission(user, *req_perms)
        # Empty permissions list on a non-root user means deny restricted tools
        if not role_is_wildcard:
            return False
        # Admin/wildcard role without hydrated permissions falls back to denied check only
        return True

    return True


def filter_tools_by_role(
    tools: list,
    role: str,
    institute_id: str,
    query: str = "",
    user: Optional[Dict[str, Any]] = None,
) -> list:
    """Filter tools strictly by role, dynamic RBAC permissions, and non-destructive policy."""
    ctx_user = user if isinstance(user, dict) else get_current_user_context()
    effective_role = (ctx_user.get("role") if ctx_user and ctx_user.get("role") else role) or "guest"
    raw_role = effective_role.lower().strip()
    clean_role = raw_role.replace("-", "_").replace(" ", "_")
    compact_role = clean_role.replace("_", "")

    allowed = (
        ROLE_TOOLS.get(clean_role)
        or ROLE_TOOLS.get(compact_role)
        or ROLE_TOOLS.get("guest", [])
    )
    role_is_wildcard = "*" in allowed

    tool_map: Dict[str, Any] = {}
    for t in tools:
        if t.name in MUTATING_BLOCKED_TOOLS:
            continue
        if not role_is_wildcard and t.name not in allowed:
            # Also allow if user explicitly received the required RBAC permission directly (e.g. custom role)
            req_perms = TOOL_REQUIRED_PERMISSIONS.get(t.name, ())
            has_explicit_rbac = bool(
                req_perms
                and ctx_user
                and (ctx_user.get("permissions"))
                and has_permission(ctx_user, *req_perms)
            )
            if not has_explicit_rbac:
                continue
        if not _user_permitted_for_tool(t.name, ctx_user, role_is_wildcard):
            continue
        if t.name not in tool_map:
            tool_map[t.name] = t

    # Token-budget pruning for broad wildcard roles (keep <= 18 focused tools)
    if role_is_wildcard and len(tool_map) > 18:
        q_lower = query.lower() if query else ""

        core_names = [
            "get_admin_navigation_guide",
            "get_my_ai_capabilities",
            "get_fee_collection_report",
            "get_institute_attendance_summary",
            "get_student_enrollment_overview",
            "search_institute_students",
            "get_notices",
            "generate_document",
            "generate_image",
            "answer_general",
        ]
        selected_names = set(core_names)

        domain_keywords = {
            ("bus", "transport", "driver", "route", "vehicle", "fleet"): [
                "get_bus_location", "get_transport_fleet_summary"
            ],
            ("book", "library", "issue", "fine", "return"): [
                "get_library_status", "get_library_status_summary"
            ],
            ("fee", "payment", "due", "collection", "receipt", "defaulter", "correlat"): [
                "get_pending_fee_students", "correlate_attendance_and_fees", "get_fee_status"
            ],
            ("hostel", "bed", "room", "warden", "outing", "complaint"): [
                "get_hostel_status_summary"
            ],
            ("exam", "test", "marks", "rank", "result", "grade", "admission"): [
                "get_exam_overview", "get_exam_analytics", "get_class_performance", "get_admission_pipeline_summary"
            ],
            ("hr", "staff", "teacher", "recruit", "hiring", "onboard", "policy", "leave", "salary"): [
                "get_hr_staff_summary", "get_leave_balance"
            ],
            ("notice", "circular", "announcement", "draft"): [
                "draft_institute_notice"
            ],
            ("iot", "device", "fan", "light", "ac", "projector"): [
                "get_classroom_device_status"
            ],
            ("student", "class", "section", "timetable", "schedule", "homework"): [
                "get_class_students", "get_at_risk_students", "get_timetable"
            ],
            ("navigate", "where", "how", "path", "delete", "edit", "approve", "refund", "role", "permission", "vault"): [
                "get_admin_navigation_guide", "get_my_ai_capabilities"
            ],
        }

        for kw_tuple, t_names in domain_keywords.items():
            if any(kw in q_lower for kw in kw_tuple):
                for tn in t_names:
                    selected_names.add(tn)

        if len(selected_names) < 16:
            for fallback_name in [
                "get_pending_fee_students",
                "get_hr_staff_summary",
                "get_exam_overview",
                "get_admission_pipeline_summary",
                "get_library_status_summary",
                "get_hostel_status_summary",
                "get_transport_fleet_summary",
                "get_timetable",
            ]:
                if len(selected_names) >= 17:
                    break
                selected_names.add(fallback_name)

        return [t for name, t in tool_map.items() if name in selected_names][:18]

    return list(tool_map.values())
