import os
import httpx
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel
from typing import Optional, List
from app.middleware.auth import get_current_user, require_permission
from app.services.rbac_service import has_permission
from app.services.supabase_client import get_supabase

router = APIRouter()
require_super_admin_or_director = require_permission("ai_insights.screen.main.view")

class ChatPayload(BaseModel):
    message: str

@router.get("")
async def get_insights(school_id: Optional[str] = Query(None), user=Depends(require_super_admin_or_director)):
    sb = get_supabase()
    is_cross_inst = bool(user.get("is_system_root")) or has_permission(user, "platform.feature.switch_institution")
    if not is_cross_inst:
        caller_school_id = user.get("effective_school_id") or user.get("school_id")
        if not caller_school_id:
            raise HTTPException(status_code=403, detail="Institute context required")
        school_id = str(caller_school_id)
    try:
        # 1. Fetch insights
        q_insights = sb.table("ai_insights").select("*")
        if school_id and school_id != "All Institutions":
            q_insights = q_insights.or_(f"school_id.eq.{school_id},school_id.is.null")
        else:
            q_insights = q_insights.is_("school_id", "null")
        res_insights = await q_insights.order("created_at", ascending=False).aexecute()
        
        # 2. Fetch recommendations
        q_recs = sb.table("ai_recommendations").select("*")
        if school_id and school_id != "All Institutions":
            q_recs = q_recs.or_(f"school_id.eq.{school_id},school_id.is.null")
        else:
            q_recs = q_recs.is_("school_id", "null")
        res_recs = await q_recs.order("created_at", ascending=False).aexecute()
        
        # 3. Fetch predictions
        q_preds = sb.table("ai_predictions").select("*")
        if school_id and school_id != "All Institutions":
            q_preds = q_preds.or_(f"school_id.eq.{school_id},school_id.is.null")
        else:
            q_preds = q_preds.is_("school_id", "null")
        res_preds = await q_preds.order("created_at", ascending=False).aexecute()

        # Real DB counts instead of hardcoded figures
        is_filtered = bool(school_id and school_id != "All Institutions")
        q_users = sb.table("profiles").select("id", count="exact")
        q_tickets = sb.table("it_support_tickets").select("id", count="exact")
        if is_filtered:
            q_users = q_users.eq("school_id", school_id)
            q_tickets = q_tickets.eq("school_id", school_id)
        users_res = await q_users.aexecute()
        tickets_res = await q_tickets.aexecute()
        active_users_count = users_res.count if getattr(users_res, "count", None) is not None else len(users_res.data or [])
        tickets_count = tickets_res.count if getattr(tickets_res, "count", None) is not None else len(tickets_res.data or [])

        insights_list = res_insights.data or []
        recs_list = res_recs.data or []
        preds_list = res_preds.data or []

        metrics = {
            "overall_health_score": 100 if active_users_count > 0 else 0,
            "overall_health_status": "Healthy" if active_users_count > 0 else "No Data",
            "active_users": active_users_count,
            "active_users_change": "0%",
            "notifications": len(insights_list),
            "critical_alerts": sum(1 for i in insights_list if str(i.get("severity", "")).lower() == "critical"),
            "warning_alerts": sum(1 for i in insights_list if str(i.get("severity", "")).lower() == "warning"),
            "predicted_issues": len(preds_list),
            "automation_savings": 0,
            "new_admissions": 0,
            "new_admissions_change": "0%",
            "fees_collected": "₹ 0",
            "fees_collected_change": "0%",
            "attendance_avg": 0,
            "attendance_avg_change": "0%",
            "support_tickets": tickets_count,
            "support_tickets_change": "0%",
            "system_uptime": 100.0,
            "system_uptime_change": "0%",
            "automation_executions": len(recs_list),
            "automation_executions_change": "0%",
        }
        
        return {
            "success": True,
            "data": {
                "insights": insights_list,
                "recommendations": recs_list,
                "predictions": preds_list,
                "metrics": metrics
            }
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
