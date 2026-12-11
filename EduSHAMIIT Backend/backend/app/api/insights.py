import os
import httpx
from datetime import datetime, timedelta
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel
from typing import Optional, List
from app.middleware.auth import get_current_user, require_permission, is_cross_institution_caller, resolve_institute_id
from app.services.db_pool import exec_sql
from app.services.supabase_client import get_supabase

router = APIRouter()
require_super_admin_or_director = require_permission("ai_insights.screen.main.view")

class ChatPayload(BaseModel):
    message: str


def _format_inr(amount: float) -> str:
    val = int(round(amount or 0))
    s = str(abs(val))
    if len(s) > 3:
        last3 = s[-3:]
        rest = s[:-3]
        parts = []
        while len(rest) > 2:
            parts.append(rest[-2:])
            rest = rest[:-2]
        if rest:
            parts.append(rest)
        formatted = ",".join(reversed(parts)) + "," + last3
    else:
        formatted = s
    return f"₹ {'-' if val < 0 else ''}{formatted}"


@router.get("")
async def get_insights(
    institute_id: Optional[str] = Query(None),
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    period: Optional[str] = Query("daily"),
    user=Depends(require_super_admin_or_director),
):
    sb = get_supabase()
    is_cross_inst = is_cross_institution_caller(user)
    if not is_cross_inst:
        institute_id = resolve_institute_id(user, None if institute_id in (None, "", "All Institutions") else institute_id)
    target_sid = None if (not institute_id or institute_id == "All Institutions") else str(institute_id)

    try:
        end_dt = datetime.strptime(end_date[:10], "%Y-%m-%d") if end_date else datetime.utcnow()
    except Exception:
        end_dt = datetime.utcnow()
    try:
        start_dt = datetime.strptime(start_date[:10], "%Y-%m-%d") if start_date else (end_dt - timedelta(days=6))
    except Exception:
        start_dt = end_dt - timedelta(days=6)
    start_str = start_dt.strftime("%Y-%m-%d")
    end_str = end_dt.strftime("%Y-%m-%d")

    try:
        # 1. Fetch insights / recommendations / predictions strictly scoped to institute
        q_insights = sb.table("ai_insights").select("*")
        q_recs = sb.table("ai_recommendations").select("*")
        q_preds = sb.table("ai_predictions").select("*")
        if target_sid:
            q_insights = q_insights.eq("institute_id", target_sid)
            q_recs = q_recs.eq("institute_id", target_sid)
            q_preds = q_preds.eq("institute_id", target_sid)
        else:
            q_insights = q_insights.is_("institute_id", "null")
            q_recs = q_recs.is_("institute_id", "null")
            q_preds = q_preds.is_("institute_id", "null")

        res_insights = await q_insights.order("created_at", ascending=False).aexecute()
        res_recs = await q_recs.order("created_at", ascending=False).aexecute()
        res_preds = await q_preds.order("created_at", ascending=False).aexecute()

        insights_list = res_insights.data or []
        recs_list = res_recs.data or []
        preds_list = res_preds.data or []

        # 2. Real institute KPIs from database
        kpi_rows = await exec_sql(
            """
            SELECT
                (SELECT COUNT(*) FROM public.profiles p
                 WHERE (%s::uuid IS NULL OR p.institute_id = %s::uuid)
                   AND COALESCE(p.status, 'Active') <> 'Inactive') AS active_users,
                (SELECT COUNT(*) FROM public.profiles p
                 WHERE (%s::uuid IS NULL OR p.institute_id = %s::uuid)
                   AND p.role = 'student'
                   AND p.created_at::date BETWEEN %s::date AND %s::date) AS new_admissions,
                (SELECT COUNT(*) FROM public.notifications n
                 WHERE (%s::uuid IS NULL OR n.institute_id = %s::uuid)
                   AND LOWER(COALESCE(n.category, '')) = 'system_alert'
                   AND LOWER(COALESCE(n.status, 'New')) <> 'resolved') AS system_alerts,
                (SELECT COUNT(*) FROM public.notifications n
                 WHERE (%s::uuid IS NULL OR n.institute_id = %s::uuid)
                   AND LOWER(COALESCE(n.category, '')) = 'system_alert'
                   AND LOWER(COALESCE(n.priority, '')) = 'critical'
                   AND LOWER(COALESCE(n.status, 'New')) <> 'resolved') AS critical_alerts,
                (SELECT COUNT(*) FROM public.notifications n
                 WHERE (%s::uuid IS NULL OR n.institute_id = %s::uuid)
                   AND LOWER(COALESCE(n.category, '')) = 'system_alert'
                   AND LOWER(COALESCE(n.priority, '')) IN ('warning', 'high')
                   AND LOWER(COALESCE(n.status, 'New')) <> 'resolved') AS warning_alerts,
                (SELECT COUNT(*) FROM public.it_support_tickets t
                 WHERE (%s::uuid IS NULL OR t.institute_id = %s::uuid)
                   AND COALESCE(t.status, 'Open') NOT IN ('Closed', 'Resolved')) AS open_tickets,
                (SELECT COALESCE(SUM(pay.amount_paid), 0) FROM public.student_fee_payments pay
                 WHERE (%s::uuid IS NULL OR pay.institute_id = %s::uuid)
                   AND UPPER(COALESCE(pay.status, 'SUCCESS')) IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS')) AS fees_collected,
                (SELECT COALESCE(ROUND(AVG(CASE WHEN adr.status = 'present' THEN 100.0 ELSE 0.0 END), 1), 0)
                 FROM public.attendance_daily_records adr
                 WHERE (%s::uuid IS NULL OR adr.institute_id = %s::uuid)) AS attendance_avg
            """,
            (
                target_sid, target_sid,
                target_sid, target_sid, start_str, end_str,
                target_sid, target_sid,
                target_sid, target_sid,
                target_sid, target_sid,
                target_sid, target_sid,
                target_sid, target_sid,
                target_sid, target_sid,
            ),
        )
        kr = kpi_rows[0] if kpi_rows else {}
        active_users_count = int(kr.get("active_users") or 0)
        new_admissions = int(kr.get("new_admissions") or 0)
        system_alerts_count = int(kr.get("system_alerts") or 0)
        critical_alerts = int(kr.get("critical_alerts") or 0)
        warning_alerts = int(kr.get("warning_alerts") or 0)
        tickets_count = int(kr.get("open_tickets") or 0)
        fees_collected_val = float(kr.get("fees_collected") or 0)
        attendance_avg_val = float(kr.get("attendance_avg") or 0)

        # 3. User Activity Trend from audit_logs
        if (period or "daily").lower() == "weekly":
            trend_rows = await exec_sql(
                """
                WITH buckets AS (
                    SELECT generate_series(0, 5) AS idx
                )
                SELECT
                    'Wk ' || (6 - b.idx)::text AS label,
                    COUNT(a.id)::int AS events_count,
                    COUNT(DISTINCT a.user_email)::int AS active_users_count
                FROM buckets b
                LEFT JOIN public.audit_logs a
                  ON (%s::uuid IS NULL OR a.institute_id = %s::uuid)
                 AND a.created_at >= DATE_TRUNC('week', %s::date::timestamp) - (b.idx * INTERVAL '1 week')
                 AND a.created_at < DATE_TRUNC('week', %s::date::timestamp) - ((b.idx - 1) * INTERVAL '1 week')
                GROUP BY b.idx
                ORDER BY b.idx DESC;
                """,
                (target_sid, target_sid, end_str, end_str),
            )
        else:
            trend_rows = await exec_sql(
                """
                WITH days AS (
                    SELECT generate_series(%s::date, %s::date, INTERVAL '1 day')::date AS d
                )
                SELECT
                    TO_CHAR(days.d, 'DD Mon') AS label,
                    COUNT(a.id)::int AS events_count,
                    COUNT(DISTINCT a.user_email)::int AS active_users_count
                FROM days
                LEFT JOIN public.audit_logs a
                  ON (%s::uuid IS NULL OR a.institute_id = %s::uuid)
                 AND a.created_at::date = days.d
                GROUP BY days.d
                ORDER BY days.d ASC;
                """,
                (start_str, end_str, target_sid, target_sid),
            )

        # 4. Top Modules by Usage from audit_logs
        mod_rows = await exec_sql(
            """
            WITH mods AS (
                SELECT COALESCE(NULLIF(TRIM(module), ''), 'General') AS module_name, COUNT(*)::int AS cnt
                FROM public.audit_logs
                WHERE (%s::uuid IS NULL OR institute_id = %s::uuid)
                GROUP BY 1
                ORDER BY 2 DESC
                LIMIT 5
            ),
            tot AS (
                SELECT GREATEST(COALESCE(SUM(cnt), 0), 1) AS total_cnt FROM mods
            )
            SELECT m.module_name AS module, m.cnt AS count,
                   ROUND((m.cnt::numeric / t.total_cnt) * 100, 1)::float AS percentage
            FROM mods m, tot t
            ORDER BY m.cnt DESC;
            """,
            (target_sid, target_sid),
        )

        # Health score derived dynamically from open critical alerts and unresolved tickets
        health_score = max(0, min(100, 100 - (critical_alerts * 5) - min(20, warning_alerts * 2) - min(15, tickets_count))) if active_users_count > 0 else 0
        health_status = "Healthy" if health_score >= 85 else ("Attention" if health_score >= 60 else ("No Data" if active_users_count == 0 else "Critical"))

        metrics = {
            "overall_health_score": health_score,
            "overall_health_status": health_status,
            "active_users": active_users_count,
            "active_users_change": f"{new_admissions} new" if new_admissions else "Active",
            "system_alerts": system_alerts_count,
            "notifications": system_alerts_count,
            "critical_alerts": critical_alerts,
            "warning_alerts": warning_alerts,
            "predicted_issues": len(preds_list),
            "automation_savings": len(recs_list) * 2,
            "new_admissions": new_admissions,
            "new_admissions_change": "This Period",
            "fees_collected": _format_inr(fees_collected_val),
            "fees_collected_raw": fees_collected_val,
            "fees_collected_change": "Verified",
            "attendance_avg": attendance_avg_val,
            "attendance_avg_change": "Recorded Avg",
            "support_tickets": tickets_count,
            "support_tickets_change": "Open",
            "system_uptime": 100.0 if active_users_count > 0 else 0.0,
            "system_uptime_change": "Online",
            "automation_executions": len(recs_list),
            "automation_executions_change": "Active Rules",
        }

        return {
            "success": True,
            "data": {
                "insights": insights_list,
                "recommendations": recs_list,
                "predictions": preds_list,
                "metrics": metrics,
                "user_activity_trend": trend_rows or [],
                "top_modules": mod_rows or [],
                "date_range": {"start_date": start_str, "end_date": end_str},
            },
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to fetch insights data: {e}")

@router.post("/chat")
async def chat_with_ai_assistant(payload: ChatPayload, user=Depends(require_super_admin_or_director)):
    message = payload.message.strip()
    if not message:
        raise HTTPException(status_code=400, detail="Message cannot be empty")
        
    google_api_key = os.getenv("GOOGLE_API_KEY")
    gemini_model = os.getenv("GEMINI_MODEL", "gemini-2.5-flash-lite")
    
    context = (
        "You are Shami, an intelligent AI administrative assistant for the EduSHAMIIT ERP system.\n"
        "Answer the user's question directly, clearly, and concisely based only on verified system state."
    )
    
    response_text = ""
    
    if google_api_key and not google_api_key.startswith("AIza-placeholder"):
        url = f"https://generativelanguage.googleapis.com/v1beta/models/{gemini_model}:generateContent?key={google_api_key}"
        headers = {"Content-Type": "application/json"}
        req_body = {
            "contents": [
                {
                    "role": "user",
                    "parts": [
                        {"text": f"{context}\n\nUser Question: {message}\nAI Response:"}
                    ]
                }
            ],
            "generationConfig": {
                "temperature": 0.3,
                "maxOutputTokens": 256
            }
        }
        
        try:
            async with httpx.AsyncClient(timeout=15.0) as client:
                res = await client.post(url, headers=headers, json=req_body)
                if res.status_code == 200:
                    data = res.json()
                    candidates = data.get("candidates", [])
                    if candidates:
                        parts = candidates[0].get("content", {}).get("parts", [])
                        if parts:
                            response_text = parts[0].get("text", "").strip()
                else:
                    print(f"Gemini API returned status {res.status_code}: {res.text}")
        except Exception as e:
            print(f"Error calling Gemini API: {e}")
            
    if not response_text:
        raise HTTPException(status_code=503, detail="AI Insights service is currently unavailable (AI provider key not configured or unreachable)")

    # Store in public.ai_chat_history
    sb = get_supabase()
    try:
        await sb.table("ai_chat_history").insert({
            "user_id": user.get("id"),
            "message": message,
            "response": response_text
        }).aexecute()
    except Exception as e:
        print(f"Failed to save chat history: {e}")

    return {
        "success": True,
        "response": response_text
    }

@router.get("/chat/history")
async def get_chat_history(user=Depends(require_super_admin_or_director)):
    sb = get_supabase()
    try:
        res = await sb.table("ai_chat_history").select("*").eq("user_id", user.get("id")).order("created_at", ascending=False).limit(15).aexecute()
        # Return in chronological order for UI display
        history = list(reversed(res.data or []))
        return {
            "success": True,
            "data": history
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to fetch chat history: {e}")
