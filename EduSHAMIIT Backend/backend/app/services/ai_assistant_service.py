"""
EduSHAMIIT AI Assistant Service Layer.
Comprehensive service for:
- Conversations CRUD (Pin, Archive, Rename, Delete, Search, Export)
- Message Feedback & Regeneration
- Tool Registry, Preview, & Execution with Confirmation Workflow
- AI Usage & Token Tracking
- Role-Aware Smart Suggestions
"""
import uuid
import json
import time
from datetime import datetime, timezone
from typing import Optional, List, Dict, Any

from app.services.supabase_client import get_supabase


class AIConversationService:
    """Manages multi-tenant, user-isolated chat conversations."""

    @staticmethod
    async def list_conversations(
        user_id: str,
        institute_id: str,
        search: Optional[str] = None,
        is_archived: bool = False,
        limit: int = 50,
        offset: int = 0
    ) -> List[Dict[str, Any]]:
        sb = get_supabase()
        try:
            # Auto-reconcile any historical sessions present in ai_chat_history
            await AIConversationService._reconcile_missing_conversations(user_id, institute_id)

            query = sb.table("ai_conversations") \
                .select("*") \
                .eq("user_id", user_id) \
                .eq("institute_id", institute_id) \
                .eq("is_archived", is_archived)

            if search:
                query = query.ilike("title", f"%{search}%")

            # Order by pinned first, then latest updated
            query = query.order("is_pinned", ascending=False) \
                .order("updated_at", ascending=False) \
                .limit(limit) \
                .offset(offset)

            res = await query.aexecute()
            conversations = res.data or []

            # Enhance each conversation with snippet and message count (instant from columns, fallback if empty)
            for c in conversations:
                if not c.get("last_message"):
                    sid = c.get("id")
                    latest_msg_res = await sb.table("ai_chat_history") \
                        .select("content, created_at, role") \
                        .eq("session_id", sid) \
                        .order("created_at", ascending=False) \
                        .limit(1) \
                        .aexecute()
                    latest_msgs = latest_msg_res.data or []
                    if latest_msgs:
                        c["last_message"] = latest_msgs[0].get("content", "")[:90]
                        c["last_message_at"] = latest_msgs[0].get("created_at")
                    else:
                        c["last_message"] = "No messages yet"
                        c["last_message_at"] = c.get("updated_at")

            return conversations
        except Exception as e:
            print(f"[AIConversationService.list_conversations] Error: {e}")
            return []

    @staticmethod
    async def _reconcile_missing_conversations(user_id: str, institute_id: str):
        """Auto-reconcile sessions present in ai_chat_history into ai_conversations."""
        try:
            sb = get_supabase()
            hist_res = await sb.table("ai_chat_history") \
                .select("session_id, content, role, created_at") \
                .eq("user_id", user_id) \
                .order("created_at", ascending=True) \
                .limit(200) \
                .aexecute()
            
            hist_items = hist_res.data or []
            if not hist_items:
                return

            sessions_map = {}
            for row in hist_items:
                sid = row.get("session_id")
                if sid:
                    if sid not in sessions_map:
                        sessions_map[sid] = []
                    sessions_map[sid].append(row)

            conv_res = await sb.table("ai_conversations") \
                .select("id, title") \
                .eq("user_id", user_id) \
                .aexecute()
            existing_map = {c["id"]: c.get("title", "") for c in (conv_res.data or []) if c.get("id")}

            generic_titles = {
                "new chat", "untitled", "fee collection report", 
                "new conversation", "hi", "hello", "hey", "conversation", 
                "general inquiry", "general consultation"
            }

            from app.services.langchain_agent import generate_smart_title, is_greeting_text

            for sid, msgs in sessions_map.items():
                substantive_msg = next((m["content"] for m in msgs if m.get("role") == "user" and m.get("content") and not is_greeting_text(m.get("content"))), None)
                if not substantive_msg:
                    substantive_msg = next((m["content"] for m in msgs if m.get("role") == "user" and m.get("content")), "General Consultation")
                
                smart_title = generate_smart_title(substantive_msg)
                last_created = msgs[-1].get("created_at") or datetime.now(timezone.utc).isoformat()
                first_created = msgs[0].get("created_at") or datetime.now(timezone.utc).isoformat()

                if sid not in existing_map:
                    await sb.table("ai_conversations").insert({
                        "id": sid,
                        "institute_id": institute_id,
                        "user_id": user_id,
                        "title": smart_title,
                        "context_module": "general",
                        "is_pinned": False,
                        "is_archived": False,
                        "created_at": first_created,
                        "updated_at": last_created
                    }).aexecute()
                    existing_map[sid] = smart_title
                else:
                    curr_title = existing_map[sid]
                    if curr_title.lower() in generic_titles and smart_title.lower() not in generic_titles:
                        await sb.table("ai_conversations").update({
                            "title": smart_title,
                            "updated_at": last_created
                        }).eq("id", sid).aexecute()
                        existing_map[sid] = smart_title
        except Exception as e:
            print(f"[_reconcile_missing_conversations] Warning: {e}")

    @staticmethod
    async def create_conversation(
        user_id: str,
        institute_id: str,
        title: Optional[str] = None,
        context_module: str = "general",
        model: str = "gemini-2.5-flash"
    ) -> Dict[str, Any]:
        sb = get_supabase()
        conv_id = str(uuid.uuid4())
        data = {
            "id": conv_id,
            "institute_id": institute_id,
            "user_id": user_id,
            "title": title or "New Chat",
            "context_module": context_module,
            "is_pinned": False,
            "is_archived": False,
            "model": model,
            "created_at": datetime.now(timezone.utc).isoformat(),
            "updated_at": datetime.now(timezone.utc).isoformat()
        }
        await sb.table("ai_conversations").insert(data).aexecute()
        return data

    @staticmethod
    async def get_conversation(conv_id: str, user_id: str, institute_id: str) -> Optional[Dict[str, Any]]:
        sb = get_supabase()
        try:
            res = await sb.table("ai_conversations") \
                .select("*") \
                .eq("id", conv_id) \
                .eq("user_id", user_id) \
                .eq("institute_id", institute_id) \
                .aexecute()
            if res.data and len(res.data) > 0:
                return res.data[0]
            return None
        except Exception:
            return None

    @staticmethod
    async def update_conversation(
        conv_id: str,
        user_id: str,
        institute_id: str,
        title: Optional[str] = None,
        is_pinned: Optional[bool] = None,
        is_archived: Optional[bool] = None,
        context_module: Optional[str] = None
    ) -> Optional[Dict[str, Any]]:
        sb = get_supabase()
        update_data = {"updated_at": datetime.now(timezone.utc).isoformat()}
        if title is not None:
            update_data["title"] = title.strip()
        if is_pinned is not None:
            update_data["is_pinned"] = is_pinned
        if is_archived is not None:
            update_data["is_archived"] = is_archived
        if context_module is not None:
            update_data["context_module"] = context_module

        res = await sb.table("ai_conversations") \
            .update(update_data) \
            .eq("id", conv_id) \
            .eq("user_id", user_id) \
            .eq("institute_id", institute_id) \
            .aexecute()
        return res.data[0] if res.data else None

    @staticmethod
    async def delete_conversation(conv_id: str, user_id: str, institute_id: str) -> bool:
        sb = get_supabase()
        # Delete messages first
        await sb.table("ai_chat_history") \
            .delete() \
            .eq("session_id", conv_id) \
            .eq("user_id", user_id) \
            .eq("institute_id", institute_id) \
            .aexecute()
        # Delete attachments
        await sb.table("ai_attachments") \
            .delete() \
            .eq("session_id", conv_id) \
            .eq("user_id", user_id) \
            .eq("institute_id", institute_id) \
            .aexecute()
        # Delete conversation
        res = await sb.table("ai_conversations") \
            .delete() \
            .eq("id", conv_id) \
            .eq("user_id", user_id) \
            .eq("institute_id", institute_id) \
            .aexecute()
        return True

    @staticmethod
    async def export_conversation(conv_id: str, user_id: str, institute_id: str, format_type: str = "json") -> Dict[str, Any]:
        sb = get_supabase()
        conv = await AIConversationService.get_conversation(conv_id, user_id, institute_id)
        if not conv:
            raise ValueError("Conversation not found")

        msgs_res = await sb.table("ai_chat_history") \
            .select("role, content, created_at, tool_calls") \
            .eq("session_id", conv_id) \
            .eq("user_id", user_id) \
            .eq("institute_id", institute_id) \
            .order("created_at", ascending=True) \
            .aexecute()
        messages = msgs_res.data or []

        if format_type == "text":
            text_lines = [f"Conversation: {conv.get('title')}", f"Exported: {datetime.now(timezone.utc).isoformat()}", "="*40, ""]
            for m in messages:
                role = "User" if m["role"] == "user" else "Shami AI Assistant"
                text_lines.append(f"[{m.get('created_at')}] {role}:")
                text_lines.append(m.get("content", ""))
                text_lines.append("-" * 30)
            return {"format": "text", "content": "\n".join(text_lines), "filename": f"chat_{conv_id}.txt"}

        return {
            "format": "json",
            "conversation": conv,
            "messages": messages,
            "exported_at": datetime.now(timezone.utc).isoformat()
        }


class AIMessageService:
    """Handles feedback, message history and regeneration."""

    @staticmethod
    async def submit_feedback(
        message_id: str,
        user_id: str,
        institute_id: str,
        rating: int,
        feedback_text: Optional[str] = None,
        category: Optional[str] = None
    ) -> Dict[str, Any]:
        sb = get_supabase()
        # Update ai_chat_history
        await sb.table("ai_chat_history") \
            .update({"feedback_rating": rating, "feedback_text": feedback_text}) \
            .eq("id", message_id) \
            .aexecute()

        # Insert detailed feedback log
        res = await sb.table("ai_feedback").insert({
            "institute_id": institute_id,
            "user_id": user_id,
            "message_id": message_id,
            "rating": rating,
            "feedback_text": feedback_text,
            "category": category
        }).aexecute()

        return {"success": True, "message": "Feedback submitted successfully"}


class AIUsageService:
    """Tracks token consumption, estimated costs and quota metrics."""

    @staticmethod
    async def log_usage(
        institute_id: str,
        user_id: str,
        session_id: str,
        provider: str,
        model: str,
        prompt_tokens: int,
        completion_tokens: int,
        duration_ms: int,
        status: str = "success"
    ):
        try:
            sb = get_supabase()
            total_tokens = prompt_tokens + completion_tokens
            # Rough standard blended pricing calculation: ~$0.15 / 1M tokens for Flash
            estimated_cost = (total_tokens / 1_000_000.0) * 0.15

            await sb.table("ai_usage_logs").insert({
                "institute_id": institute_id,
                "user_id": user_id,
                "session_id": session_id,
                "provider": provider,
                "model": model,
                "prompt_tokens": prompt_tokens,
                "completion_tokens": completion_tokens,
                "total_tokens": total_tokens,
                "estimated_cost": estimated_cost,
                "duration_ms": duration_ms,
                "status": status
            }).aexecute()
        except Exception as e:
            print(f"[AIUsageService.log_usage] Failed: {e}")

    @staticmethod
    async def get_usage_summary(institute_id: str, user_id: Optional[str] = None) -> Dict[str, Any]:
        sb = get_supabase()
        try:
            q = sb.table("ai_usage_logs").select("*").eq("institute_id", institute_id)
            if user_id:
                q = q.eq("user_id", user_id)
            res = await q.limit(1000).aexecute()
            logs = res.data or []

            total_requests = len(logs)
            total_tokens = sum(l.get("total_tokens", 0) for l in logs)
            total_cost = sum(float(l.get("estimated_cost", 0) or 0) for l in logs)
            avg_duration = (sum(l.get("duration_ms", 0) for l in logs) / total_requests) if total_requests > 0 else 0

            return {
                "success": True,
                "total_requests": total_requests,
                "total_tokens": total_tokens,
                "estimated_cost_inr": total_cost * 86.0, # Approximate USD to INR
                "average_latency_ms": round(avg_duration, 1),
                "model_breakdown": {
                    "gemini-1.5-flash": sum(1 for l in logs if "flash" in l.get("model", "")),
                    "gemini-2.5-pro": sum(1 for l in logs if "pro" in l.get("model", "")),
                }
            }
        except Exception as e:
            return {"success": False, "error": str(e), "total_requests": 0, "total_tokens": 0}


class AISuggestionsService:
    """Generates dynamic role-specific smart suggestion chips and quick action definitions."""

    @staticmethod
    def get_role_context(role: str, user: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        from app.services.rbac_service import has_permission

        clean_role = (role or "admin").lower().strip()
        is_root = bool(isinstance(user, dict) and (user.get("is_system_root") or "*" in (user.get("permissions") or [])))
        has_hydrated_perms = bool(isinstance(user, dict) and "permissions" in user and (user.get("permissions") is not None))
        denied = set((user or {}).get("denied_permissions") or []) if isinstance(user, dict) else set()

        def _can(perms: tuple, roles: tuple) -> bool:
            if any(p in denied for p in perms):
                return False
            if is_root:
                return clean_role not in ("student", "parent") or not perms or any("student" in p or "parent" in p for p in perms)
            if has_hydrated_perms and (user.get("permissions")):
                return has_permission(user, *perms)
            return clean_role in roles

        all_modules = [
            {"id": "students", "name": "Student Management", "icon": "people", "route": "/admin/students", "perms": ("users.screen.main.view", "users.access", "admissions.screen.main.view"), "roles": ("super_admin", "admin", "principal", "director", "registrar")},
            {"id": "academics", "name": "Academic Management", "icon": "institute", "route": "/admin/classes", "perms": ("classes.screen.main.view", "classes.access", "academic_teacher_portal.screen.classes.view"), "roles": ("super_admin", "admin", "principal", "director", "teacher")},
            {"id": "attendance", "name": "Attendance Hub", "icon": "fact_check", "route": "/admin/attendance", "perms": ("attendance.screen.main.view", "attendance.access", "attendance.view", "academic_teacher_portal.screen.attendance.view"), "roles": ("super_admin", "admin", "principal", "director", "teacher", "hr")},
            {"id": "fees", "name": "Fee Management", "icon": "payments", "route": "/admin/student-fees", "perms": ("fee_management.screen.student_fees.view", "fee_management.access", "fees.view"), "roles": ("super_admin", "admin", "principal", "director", "finance", "accountant")},
            {"id": "hr", "name": "HR & Staff", "icon": "badge", "route": "/admin/hr/overview", "perms": ("hr_suite.screen.overview.view", "hr_suite.access", "staff_payroll.access"), "roles": ("super_admin", "admin", "principal", "director", "hr")},
            {"id": "transport", "name": "Transport Fleet", "icon": "directions_bus", "route": "/admin/fleet", "perms": ("bus_tracking.screen.vehicles.view", "bus_tracking.access", "driver_portal.screen.dashboard.view"), "roles": ("super_admin", "admin", "principal", "director", "transport", "driver")},
            {"id": "library", "name": "Library Circulation", "icon": "menu_book", "route": "/admin/library", "perms": ("library_catalog.screen.main.view", "library_catalog.access"), "roles": ("super_admin", "admin", "principal", "director", "librarian")},
            {"id": "hostel", "name": "Hostel Management", "icon": "apartment", "route": "/admin/hostel", "perms": ("hostel_mgmt.screen.main.view", "hostel_mgmt.access"), "roles": ("super_admin", "admin", "principal", "director", "warden", "hostel_warden")},
            {"id": "notices", "name": "Notices & Circulars", "icon": "campaign", "route": "/admin/notices", "perms": ("notices.screen.main.view", "notices.access", "academic_teacher_portal.screen.notices.view"), "roles": ("super_admin", "admin", "principal", "director", "teacher", "hr")},
            {"id": "timetable", "name": "Timetable Assistant", "icon": "calendar_month", "route": "/admin/timetable", "perms": ("classes.screen.main.view", "classes.access", "academic_teacher_portal.screen.dashboard.view"), "roles": ("super_admin", "admin", "principal", "director", "teacher")},
        ]

        connected_modules = [
            {"id": m["id"], "name": m["name"], "icon": m["icon"], "route": m["route"], "is_accessible": True}
            for m in all_modules
            if _can(m["perms"], m["roles"])
        ]

        quick_actions = []
        suggested_questions = []

        if clean_role == "student":
            quick_actions = [
                {"id": "my_timetable", "label": "My Timetable", "icon": "schedule", "prompt": "Show my timetable for today."},
                {"id": "my_homework", "label": "Pending Homework", "icon": "assignment", "prompt": "What homework assignments are pending for me?"},
                {"id": "my_fees", "label": "Fee Status", "icon": "currency_rupee", "prompt": "Check my fee payment balance and pending dues."},
                {"id": "my_bus", "label": "Bus Location", "icon": "directions_bus", "prompt": "Where is my institute bus right now?"},
                {"id": "my_exams", "label": "Exam Schedule", "icon": "quiz", "prompt": "Show my upcoming exam schedule and dates."},
                {"id": "study_plan", "label": "Study Plan", "icon": "auto_stories", "prompt": "Create a personalized study revision plan for me."},
            ]
            suggested_questions = [
                "Show my timetable for today.",
                "What homework is due tomorrow?",
                "Where is my institute bus?",
                "Show my attendance percentage.",
                "Explain the concept of Photosynthesis.",
            ]
            connected_modules = [
                {"id": "timetable", "name": "My Timetable", "icon": "calendar_month", "route": "/student/timetable", "is_accessible": True},
                {"id": "homework", "name": "Homework", "icon": "assignment", "route": "/student/homework", "is_accessible": True},
                {"id": "attendance", "name": "My Attendance", "icon": "fact_check", "route": "/student/attendance", "is_accessible": True},
                {"id": "fees", "name": "My Fees", "icon": "payments", "route": "/student/fees", "is_accessible": True},
                {"id": "exams", "name": "Exams & Results", "icon": "quiz", "route": "/student/exams", "is_accessible": True},
            ]
        elif clean_role == "parent":
            quick_actions = [
                {"id": "child_att", "label": "Child Attendance", "icon": "fact_check", "prompt": "Show my child's attendance summary."},
                {"id": "child_res", "label": "Exam Results", "icon": "quiz", "prompt": "Show my child's recent exam results."},
                {"id": "child_fees", "label": "Fee Balance", "icon": "currency_rupee", "prompt": "Check my child's fee balance and dues."},
                {"id": "notices", "label": "Notices", "icon": "campaign", "prompt": "Show recent institute notices."},
            ]
            suggested_questions = [
                "Show my child's attendance report.",
                "What are the pending fee dues?",
                "Show recent institute circulars.",
            ]
        elif clean_role == "teacher":
            quick_actions = [
                {"id": "class_students", "label": "Class Students", "icon": "group", "prompt": "Get student roster for Class 10-A."},
                {"id": "attendance_stats", "label": "Attendance Stats", "icon": "fact_check", "prompt": "Show attendance stats for today."},
                {"id": "lesson_plan", "label": "Create Lesson Plan", "icon": "menu_book", "prompt": "Create a 45-minute lesson plan for Class 9 Physics."},
                {"id": "gen_questions", "label": "Question Paper", "icon": "quiz", "prompt": "Generate 10 mixed questions on Quadratic Equations for Class 10."},
                {"id": "my_schedule", "label": "Teacher Schedule", "icon": "calendar_month", "prompt": "Show my teaching schedule for this week."},
                {"id": "draft_notice", "label": "Draft Notice", "icon": "campaign", "prompt": "Draft a homework reminder notice for Class 10."},
            ]
            suggested_questions = [
                "Show attendance stats for Class 10-A.",
                "Identify at-risk students with low scores.",
                "Create a 45-minute lesson plan on Thermodynamics.",
                "Show my pending evaluation tasks.",
                "Where do I mark daily attendance in ERP?",
            ]
        else:
            if _can(("fee_management.screen.student_fees.view", "fee_management.access", "fees.view"), ("super_admin", "admin", "principal", "director", "finance", "accountant")):
                quick_actions.append({"id": "fee_report", "label": "Fee Report", "icon": "currency_rupee", "prompt": "Show me the fee collection report for this month for all classes."})
                suggested_questions.append("Show fee collection and pending dues summary.")
            if _can(("attendance.screen.main.view", "attendance.access", "attendance.view"), ("super_admin", "admin", "principal", "director", "hr")):
                quick_actions.append({"id": "att_query", "label": "Attendance Query", "icon": "event_available", "prompt": "Show me today's attendance summary for all classes."})
                suggested_questions.append("Show me today's student and staff attendance.")
            if _can(("users.screen.main.view", "users.access", "admissions.screen.main.view"), ("super_admin", "admin", "principal", "director", "registrar")):
                quick_actions.append({"id": "student_search", "label": "Student Search", "icon": "person_search", "prompt": "Show student enrollment overview across all classes."})
                suggested_questions.append("Show admission pipeline and student enrollment stats.")
            if _can(("hr_suite.screen.overview.view", "hr_suite.access", "staff_payroll.access"), ("super_admin", "admin", "principal", "director", "hr")):
                quick_actions.append({"id": "hr_overview", "label": "HR & Workforce", "icon": "badge", "prompt": "Summarize HR staff, pending leaves, and active recruitments."})
                suggested_questions.append("How many active job openings and pending leaves do we have?")
            if _can(("library_catalog.screen.main.view", "library_catalog.access"), ("super_admin", "admin", "principal", "director", "librarian")):
                quick_actions.append({"id": "library_sum", "label": "Library Status", "icon": "menu_book", "prompt": "Show library circulation and overdue books summary."})
            if _can(("hostel_mgmt.screen.main.view", "hostel_mgmt.access"), ("super_admin", "admin", "principal", "director", "warden", "hostel_warden")):
                quick_actions.append({"id": "hostel_sum", "label": "Hostel Status", "icon": "apartment", "prompt": "Show hostel bed occupancy and open complaints."})
            if _can(("bus_tracking.screen.vehicles.view", "bus_tracking.access"), ("super_admin", "admin", "principal", "director", "transport", "driver")):
                quick_actions.append({"id": "fleet_sum", "label": "Transport Fleet", "icon": "directions_bus", "prompt": "Show transport routes and vehicle fleet summary."})
            if _can(("notices.screen.main.view", "notices.access"), ("super_admin", "admin", "principal", "director")):
                quick_actions.append({"id": "draft_notice", "label": "Draft Notice", "icon": "campaign", "prompt": "Draft a notice for parents regarding the upcoming institute event."})
            quick_actions.append({"id": "nav_guide", "label": "My Permissions & Guide", "icon": "explore", "prompt": "What can you help me with based on my role and permissions?"})
            if not suggested_questions:
                suggested_questions = ["What ERP screens can I access?", "Show recent institute notices."]

        return {
            "role": clean_role,
            "quick_actions": quick_actions,
            "suggested_questions": suggested_questions,
            "connected_modules": connected_modules,
        }

    @staticmethod
    async def get_dynamic_suggestions(role: str, user_id: str, institute_id: str, user: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        """Generate smart suggestions merging role/RBAC capabilities with user's recent chat activity."""
        base = AISuggestionsService.get_role_context(role, user=user)
        if not user_id or not institute_id:
            return base
        import uuid as _uuid
        try:
            _uuid.UUID(str(user_id))
            _uuid.UUID(str(institute_id))
        except Exception:
            return base

        try:
            sb = get_supabase()
            # Fetch recent user messages
            res = await sb.table("ai_chat_history") \
                .select("content, created_at") \
                .eq("user_id", user_id) \
                .eq("institute_id", institute_id) \
                .eq("role", "user") \
                .order("created_at", ascending=False) \
                .limit(10) \
                .aexecute()

            messages = res.data or []
            if not messages:
                return base

            joined_history = " ".join([m.get("content", "").lower() for m in messages])
            history_questions = []

            # Fee topic detection
            if any(k in joined_history for k in ["fee", "dues", "collection", "payment"]):
                history_questions.append("Compare this month's fee collection with last month.")
                history_questions.append("List students with pending fees > ₹ 10,000.")

            # Attendance topic detection
            if any(k in joined_history for k in ["attendance", "absent", "present"]):
                history_questions.append("Which classes had the lowest attendance this week?")
                history_questions.append("Summarize staff attendance for today.")

            # Timetable / Exams detection
            if any(k in joined_history for k in ["timetable", "schedule", "exam", "period"]):
                history_questions.append("Generate schedule for upcoming terminal exams.")
                history_questions.append("Show Class 10 timetable changes.")

            # Notices detection
            if any(k in joined_history for k in ["notice", "circular", "announcement"]):
                history_questions.append("Draft an urgent circular for tomorrow's holiday.")

            # Bus / Transport detection
            if any(k in joined_history for k in ["bus", "transport", "driver", "route"]):
                history_questions.append("Show vehicles with pending fitness certificates.")

            if history_questions:
                # Merge history questions at the top of suggested questions (deduped)
                merged_questions = []
                for q in history_questions + base["suggested_questions"]:
                    if q not in merged_questions:
                        merged_questions.append(q)
                base["suggested_questions"] = merged_questions[:8]
                base["has_past_activity"] = True
                base["recent_topics"] = [
                    t for t in ["Fees", "Attendance", "Timetable", "Notices", "Transport"]
                    if t.lower() in joined_history
                ]
        except Exception as e:
            print(f"[AISuggestionsService] History analysis exception: {e}")

        return base
