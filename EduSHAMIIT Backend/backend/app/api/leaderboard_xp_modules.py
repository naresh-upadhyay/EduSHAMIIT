"""
Leaderboard & XP Platform API — Competitions, Goals & OKRs, Achievements,
Rewards & Wallets, Analytics & Exports, Settings, Approvals, Appeals & Evidence.
All database operations execute strictly via PostgreSQL Stored Procedures (Migrations 599/600).
"""
from __future__ import annotations

import csv
import io
import json
import logging
import mimetypes
import os
import uuid
from datetime import datetime
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, File, HTTPException, Query, UploadFile
from fastapi.responses import FileResponse, StreamingResponse
from pydantic import BaseModel, Field

from app.api.leaderboard_xp import _has_permission, _require_permission, _resolve_target_institute, _sanitize_recipient_type
from app.middleware.auth import get_current_user, require_institute_id
from app.services.xp_engine import call_proc, serialize_val

logger = logging.getLogger(__name__)
router = APIRouter()
XP_EVIDENCE_DIR = os.path.abspath(
    os.path.join(os.path.dirname(__file__), "..", "..", "static", "uploads", "xp_evidence")
)


class CompetitionPayload(BaseModel):
    title: str = Field(..., min_length=2, max_length=250)
    description: Optional[str] = ""
    image_url: Optional[str] = None
    icon: str = "🚀"
    category_code: str = "ACADEMIC"
    competition_type_code: str = "INDIVIDUAL"
    recipient_type_code: str = "STUDENT"
    visibility: str = "PUBLIC"
    rules_text: Optional[str] = ""
    eligibility_json: Optional[Dict[str, Any]] = None
    audience_config: Optional[Dict[str, Any]] = None
    start_at: Optional[str] = None
    end_at: Optional[str] = None
    scoring_config: Optional[Dict[str, Any]] = None
    max_xp: int = Field(default=1000, ge=0, le=100000)
    participation_mode: str = "INDIVIDUAL"
    evidence_config: Optional[Dict[str, Any]] = None
    reward_config: Optional[Dict[str, Any]] = None
    status: str = "DRAFT"
    is_featured: bool = False
    campus_id: Optional[str] = None


class CompetitionTransitionRequest(BaseModel):
    target_status: str


class CompetitionJoinRequest(BaseModel):
    team_name: Optional[str] = None
    team_id: Optional[str] = None
    institution_id: Optional[str] = None


class CompetitionSubmitRequest(BaseModel):
    title: str = Field(..., min_length=2, max_length=250)
    notes: Optional[str] = ""
    evidence_url: Optional[str] = None
    evidence_document_id: Optional[str] = None


class SubmissionReviewRequest(BaseModel):
    decision: str
    score_awarded: Optional[float] = None
    comments: Optional[str] = ""


class GoalKeyResultInput(BaseModel):
    id: Optional[str] = None
    title: str = Field(..., min_length=2, max_length=250)
    metric_source: str = "MANUAL"
    erp_filter: Optional[Dict[str, Any]] = None
    baseline_value: float = 0.0
    target_value: float = 100.0
    current_value: float = 0.0
    unit: str = "%"
    weight: float = 1.0


class GoalPayload(BaseModel):
    title: str = Field(..., min_length=2, max_length=250)
    description: Optional[str] = ""
    icon: str = "🎯"
    category_code: str = "ACADEMIC_EXCELLENCE"
    recipient_type_code: str = "STUDENT"
    campus_id: Optional[str] = None
    academic_year: str = "2026-27"
    term_code: str = "CURRENT_TERM"
    owner_id: Optional[str] = None
    reviewer_id: Optional[str] = None
    start_date: Optional[str] = None
    end_date: Optional[str] = None
    priority_code: str = "MEDIUM"
    baseline_value: float = 0.0
    target_value: float = 100.0
    measurement_unit: str = "%"
    update_frequency: str = "WEEKLY"
    xp_reward: int = Field(default=300, ge=0, le=50000)
    bonus_conditions: Optional[Dict[str, Any]] = None
    evidence_required: bool = False
    approval_required: bool = False
    visibility: str = "PUBLIC"
    status_code: str = "ON_TRACK"
    is_featured: bool = False
    target_scope_config: Optional[Dict[str, Any]] = None
    key_results: Optional[List[GoalKeyResultInput]] = None
    assignee_ids: Optional[List[str]] = None


class GoalAssignRequest(BaseModel):
    assignee_ids: List[str]


class GoalProgressRequest(BaseModel):
    key_result_id: Optional[str] = None
    new_value: float
    notes: Optional[str] = ""
    evidence_url: Optional[str] = None
    evidence_document_id: Optional[str] = None


class GoalMilestoneRequest(BaseModel):
    title: str = Field(..., min_length=2, max_length=200)
    target_pct: float = 50.0
    xp_reward: Optional[int] = None
    xp_bonus: Optional[int] = None
    due_date: Optional[str] = None


class GoalCommentRequest(BaseModel):
    comment_text: str = Field(..., min_length=1, max_length=1000)


class AchievementPayload(BaseModel):
    name: str = Field(..., min_length=2, max_length=200)
    description: Optional[str] = ""
    icon: str = "🏅"
    category_code: str = "ACADEMIC_HONORS"
    recipient_type: str = "STUDENT"
    criteria: Optional[str] = ""
    xp_reward: int = Field(default=200, ge=0, le=50000)
    rarity: str = "common"
    is_automatic: bool = False
    requires_evidence: bool = False
    requires_approval: bool = False
    visibility: str = "PUBLIC"
    is_featured: bool = False
    is_active: bool = True


class AchievementAwardRequest(BaseModel):
    recipient_id: str
    evidence_url: Optional[str] = None


class AchievementRevokeRequest(BaseModel):
    recipient_id: str
    reason: str = Field(..., min_length=3, max_length=500)


class RewardPayload(BaseModel):
    title: str = Field(..., min_length=2, max_length=200)
    description: Optional[str] = ""
    category_code: str = "CERTIFICATES"
    reward_type_code: str = "DIGITAL_BADGE"
    recipient_type_code: str = "STUDENT"
    icon: str = "🎁"
    xp_cost: int = Field(..., ge=0, le=1000000)
    stock_quantity: Optional[int] = None
    is_physical: bool = False
    requires_approval: bool = True
    availability_status: str = "ACTIVE"
    is_featured: bool = False


class RedeemRewardRequest(BaseModel):
    reward_id: str
    quantity: int = Field(default=1, ge=1, le=20)
    recipient_id: Optional[str] = None
    idempotency_key: Optional[str] = None


class RedemptionActionRequest(BaseModel):
    comments: Optional[str] = ""
    delivery_reference: Optional[str] = None


class RedemptionRateRequest(BaseModel):
    rating: int = Field(..., ge=1, le=5)
    feedback: Optional[str] = ""


class ModuleSettingsPayload(BaseModel):
    xp_enabled: Optional[bool] = None
    leaderboard_enabled: Optional[bool] = None
    competitions_enabled: Optional[bool] = None
    okrs_enabled: Optional[bool] = None
    achievements_enabled: Optional[bool] = None
    rewards_enabled: Optional[bool] = None
    public_student_ranking: Optional[bool] = None
    show_full_names_public: Optional[bool] = None
    allow_appeals: Optional[bool] = None
    default_ranking_period: Optional[str] = None
    tie_handling: Optional[str] = None
    normalize_institution_scores: Optional[bool] = None


class LevelPayload(BaseModel):
    id: Optional[str] = None
    recipient_type_code: str = "STUDENT"
    level_number: int = Field(..., ge=1, le=100)
    level_name: str = Field(..., min_length=2, max_length=100)
    min_xp: int = Field(..., ge=0)
    max_xp: Optional[int] = None
    badge_icon: str = "⭐"
    badge_color: str = "#6366F1"
    description: Optional[str] = ""
    benefits: Optional[List[str]] = None
    is_active: bool = True


class AppealCreateRequest(BaseModel):
    entity_type: str
    entity_id: str
    reason: str = Field(..., min_length=5, max_length=1000)
    evidence_url: Optional[str] = None


class AppealResolveRequest(BaseModel):
    decision: str
    resolution_notes: str = ""


def _reject_institution_recipient(val: Optional[str]):
    if (val or "").strip().upper() == "INSTITUTION":
        raise HTTPException(
            status_code=400,
            detail="Institution-level XP entities are disabled; select Students or Teachers/Staff.",
        )


def _raise_if_proc_error(res: Any):
    if isinstance(res, dict) and res.get("error"):
        raise HTTPException(status_code=int(res.get("code") or 400), detail=res["error"])


# ============================================================================
# 1. COMPETITIONS WORKFLOWS (FULL CRUD)
# ============================================================================

@router.get("/competitions")
async def list_competitions(
    recipient_type: str = Query("ALL"),
    status: str = Query("ALL"),
    category_code: Optional[str] = Query(None),
    competition_type: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    my_only: bool = Query(False),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    sort_by: str = Query("featured"),
    sort_order: str = Query("DESC"),
    financial_year: Optional[str] = Query(None),
    academic_year: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    eff_rtype = _sanitize_recipient_type(recipient_type, "ALL")
    eff_fy = financial_year or academic_year
    data = await call_proc(
        "fn_xp_list_competitions",
        [
            "%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT",
            "%s::TEXT", "%s::TEXT", "%s::BOOLEAN", "%s::INT", "%s::INT",
            "%s::TEXT", "%s::TEXT", "%s::TEXT",
        ],
        (
            institute_id, user.get("id"), eff_rtype, status, category_code,
            competition_type, search, my_only, page, page_size, sort_by, sort_order, eff_fy,
        ),
    )
    return {"success": True, "data": serialize_val(data or {})}


@router.post("/competitions")
async def create_competition(
    req: CompetitionPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.competitions.manage")
    _reject_institution_recipient(req.recipient_type_code)
    row = await call_proc("fn_xp_upsert_competition", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, user.get("id"), None, json.dumps(req.model_dump())))
    return {"success": True, "data": serialize_val(row or {})}


@router.get("/competitions/{comp_id}")
async def get_competition_detail(
    comp_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    data = await call_proc("fn_xp_get_competition_detail", ["%s::UUID", "%s::UUID"], (institute_id, comp_id))
    if not data:
        raise HTTPException(status_code=404, detail="Competition not found")
    return {"success": True, "data": serialize_val(data)}


@router.put("/competitions/{comp_id}")
async def update_competition(
    comp_id: str,
    req: CompetitionPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.competitions.manage")
    _reject_institution_recipient(req.recipient_type_code)
    row = await call_proc("fn_xp_upsert_competition", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, user.get("id"), comp_id, json.dumps(req.model_dump(exclude_unset=True))))
    if not row:
        raise HTTPException(status_code=404, detail="Competition not found")
    return {"success": True, "data": serialize_val(row)}


@router.delete("/competitions/{comp_id}")
async def delete_competition(
    comp_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.competitions.manage")
    ok = await call_proc("fn_xp_delete_competition", ["%s::UUID", "%s::UUID", "%s::UUID"], (institute_id, user.get("id"), comp_id))
    if not ok:
        raise HTTPException(status_code=404, detail="Competition not found")
    return {"success": True, "message": "Competition deleted"}


@router.post("/competitions/{comp_id}/publish")
async def publish_competition(
    comp_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    return await transition_competition(comp_id, CompetitionTransitionRequest(target_status="ACTIVE"), institute_id, user)


@router.post("/competitions/{comp_id}/transition")
async def transition_competition(
    comp_id: str,
    req: CompetitionTransitionRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.competitions.manage")
    res = await call_proc("fn_xp_transition_competition", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT"], (institute_id, user.get("id"), comp_id, req.target_status))
    _raise_if_proc_error(res)
    return serialize_val(res)


@router.post("/competitions/{comp_id}/join")
async def join_competition(
    comp_id: str,
    req: CompetitionJoinRequest = CompetitionJoinRequest(),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    res = await call_proc(
        "fn_xp_join_competition",
        ["%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT", "%s::UUID", "%s::UUID"],
        (institute_id, user.get("id"), comp_id, req.team_name, req.team_id or None, None),
    )
    _raise_if_proc_error(res)
    return serialize_val(res)


@router.post("/competitions/{comp_id}/leave")
async def leave_competition(
    comp_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await call_proc("fn_xp_leave_competition", ["%s::UUID", "%s::UUID", "%s::UUID"], (institute_id, user.get("id"), comp_id))
    return {"success": True, "message": "Left competition."}


@router.post("/competitions/{comp_id}/submit")
async def submit_competition_evidence(
    comp_id: str,
    req: CompetitionSubmitRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    res = await call_proc("fn_xp_submit_competition", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, user.get("id"), comp_id, json.dumps(req.model_dump())))
    return serialize_val(res)


@router.post("/competitions/{comp_id}/submissions/{sub_id}/review")
async def review_competition_submission(
    comp_id: str,
    sub_id: str,
    req: SubmissionReviewRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.competitions.manage")
    res = await call_proc(
        "fn_xp_review_submission",
        ["%s::UUID", "%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT", "%s::NUMERIC", "%s::TEXT"],
        (institute_id, user.get("id"), comp_id, sub_id, req.decision, req.score_awarded, req.comments or ""),
    )
    _raise_if_proc_error(res)
    return serialize_val(res)


@router.post("/competitions/{comp_id}/finalize-results")
async def finalize_competition_results(
    comp_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.competitions.manage")
    res = await call_proc("fn_xp_finalize_competition", ["%s::UUID", "%s::UUID", "%s::UUID"], (institute_id, user.get("id"), comp_id))
    _raise_if_proc_error(res)
    return {"success": True, "data": serialize_val(res)}


# ============================================================================
# 2. GOALS & OKRs WORKFLOWS (FULL CRUD + KRs + MILESTONES + ERP SYNC)
# ============================================================================

@router.get("/goals")
async def list_goals(
    recipient_type: str = Query("ALL"),
    status_code: str = Query("ALL"),
    category_code: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    sort_by: str = Query("featured"),
    sort_order: str = Query("DESC"),
    financial_year: Optional[str] = Query(None),
    academic_year: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    eff_rtype = _sanitize_recipient_type(recipient_type, "ALL")
    eff_fy = financial_year or academic_year
    data = await call_proc(
        "fn_xp_list_goals",
        ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INT", "%s::INT", "%s::TEXT", "%s::TEXT", "%s::TEXT"],
        (institute_id, eff_rtype, status_code, category_code, search, page, page_size, sort_by, sort_order, eff_fy),
    )
    return {"success": True, "data": serialize_val(data or {})}


@router.post("/goals")
async def create_goal(
    req: GoalPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.goals.manage")
    _reject_institution_recipient(req.recipient_type_code)
    row = await call_proc("fn_xp_upsert_goal", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, user.get("id"), None, json.dumps(req.model_dump())))
    return {"success": True, "data": serialize_val(row or {})}


@router.get("/goals/{goal_id}")
async def get_goal_detail(
    goal_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    data = await call_proc("fn_xp_get_goal_detail", ["%s::UUID", "%s::UUID"], (institute_id, goal_id))
    if not data:
        raise HTTPException(status_code=404, detail="Goal not found")
    return {"success": True, "data": serialize_val(data)}


@router.put("/goals/{goal_id}")
async def update_goal(
    goal_id: str,
    req: GoalPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.goals.manage")
    _reject_institution_recipient(req.recipient_type_code)
    row = await call_proc("fn_xp_upsert_goal", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, user.get("id"), goal_id, json.dumps(req.model_dump(exclude_unset=True))))
    if not row:
        raise HTTPException(status_code=404, detail="Goal not found")
    return {"success": True, "data": serialize_val(row)}


@router.delete("/goals/{goal_id}")
async def delete_goal(
    goal_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.goals.manage")
    ok = await call_proc("fn_xp_delete_goal", ["%s::UUID", "%s::UUID", "%s::UUID"], (institute_id, user.get("id"), goal_id))
    if not ok:
        raise HTTPException(status_code=404, detail="Goal not found")
    return {"success": True, "message": "Goal deleted"}


@router.post("/goals/{goal_id}/assign")
async def assign_goal_participants(
    goal_id: str,
    req: GoalAssignRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.goals.manage")
    res = await call_proc("fn_xp_assign_goal", ["%s::UUID", "%s::UUID", "%s::UUID[]"], (institute_id, goal_id, req.assignee_ids))
    _raise_if_proc_error(res)
    return serialize_val(res)


@router.post("/goals/{goal_id}/key-results")
async def add_goal_key_result(
    goal_id: str,
    req: GoalKeyResultInput,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.goals.manage")
    row = await call_proc("fn_xp_upsert_key_result", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, goal_id, None, json.dumps(req.model_dump())))
    return {"success": True, "data": serialize_val(row or {})}


@router.put("/goals/{goal_id}/key-results/{kr_id}")
async def update_goal_key_result(
    goal_id: str,
    kr_id: str,
    req: GoalKeyResultInput,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.goals.manage")
    row = await call_proc("fn_xp_upsert_key_result", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, goal_id, kr_id, json.dumps(req.model_dump(exclude_unset=True))))
    if not row:
        raise HTTPException(status_code=404, detail="Key result not found")
    return {"success": True, "data": serialize_val(row)}


@router.delete("/goals/{goal_id}/key-results/{kr_id}")
async def delete_goal_key_result(
    goal_id: str,
    kr_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.goals.manage")
    ok = await call_proc("fn_xp_delete_key_result", ["%s::UUID", "%s::UUID", "%s::UUID"], (institute_id, goal_id, kr_id))
    if not ok:
        raise HTTPException(status_code=404, detail="Key result not found")
    return {"success": True, "message": "Key result removed"}


@router.post("/goals/{goal_id}/progress")
async def record_goal_progress(
    goal_id: str,
    req: GoalProgressRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    is_approver = await _has_permission(user, "xp.approve")
    res = await call_proc("fn_xp_record_goal_progress", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::BOOLEAN", "%s::JSONB"], (institute_id, user.get("id"), goal_id, is_approver, json.dumps(req.model_dump())))
    _raise_if_proc_error(res)
    return serialize_val(res)


@router.post("/goals/{goal_id}/sync-erp")
async def sync_goal_from_erp(
    goal_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    res = await call_proc("fn_xp_sync_goal_from_erp", ["%s::UUID", "%s::UUID"], (institute_id, goal_id))
    return serialize_val(res)


@router.post("/goals/{goal_id}/milestones")
async def add_goal_milestone(
    goal_id: str,
    req: GoalMilestoneRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.goals.manage")
    row = await call_proc("fn_xp_upsert_milestone", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, goal_id, None, json.dumps(req.model_dump())))
    return {"success": True, "data": serialize_val(row or {})}


@router.put("/goals/{goal_id}/milestones/{milestone_id}")
async def update_goal_milestone(
    goal_id: str,
    milestone_id: str,
    req: GoalMilestoneRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.goals.manage")
    row = await call_proc("fn_xp_upsert_milestone", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, goal_id, milestone_id, json.dumps(req.model_dump(exclude_unset=True))))
    if not row:
        raise HTTPException(status_code=404, detail="Milestone not found")
    return {"success": True, "data": serialize_val(row)}


@router.post("/goals/{goal_id}/milestones/{milestone_id}/approve")
async def approve_goal_milestone(
    goal_id: str,
    milestone_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.approve")
    row = await call_proc("fn_xp_approve_milestone", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::UUID"], (institute_id, user.get("id"), goal_id, milestone_id))
    if not row:
        raise HTTPException(status_code=404, detail="Milestone not found")
    return {"success": True, "data": serialize_val(row)}


@router.post("/goals/{goal_id}/milestones/{milestone_id}/reject")
async def reject_goal_milestone(
    goal_id: str,
    milestone_id: str,
    payload: Optional[Dict[str, Any]] = None,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.approve")
    reason = str((payload or {}).get("reason") or (payload or {}).get("comments") or "").strip()
    res = await call_proc(
        "fn_xp_reject_milestone",
        ["%s::UUID", "%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT"],
        (institute_id, user.get("id"), goal_id, milestone_id, reason),
    ) or {}
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error") or "Failed to reject milestone")
    return {"success": True, "data": serialize_val(res.get("data") or res)}


@router.delete("/goals/{goal_id}/milestones/{milestone_id}")
async def delete_goal_milestone(
    goal_id: str,
    milestone_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.goals.manage")
    ok = await call_proc("fn_xp_delete_milestone", ["%s::UUID", "%s::UUID", "%s::UUID"], (institute_id, goal_id, milestone_id))
    if not ok:
        raise HTTPException(status_code=404, detail="Milestone not found")
    return {"success": True, "message": "Milestone deleted"}


@router.post("/goals/{goal_id}/comments")
async def add_goal_comment(
    goal_id: str,
    req: GoalCommentRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    row = await call_proc("fn_xp_add_goal_comment", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT"], (institute_id, user.get("id"), goal_id, req.comment_text))
    return {"success": True, "data": serialize_val(row or {})}


@router.post("/goals/{goal_id}/complete")
async def complete_goal(
    goal_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.goals.manage")
    res = await call_proc("fn_xp_complete_goal", ["%s::UUID", "%s::UUID", "%s::UUID"], (institute_id, user.get("id"), goal_id))
    _raise_if_proc_error(res)
    return {"success": True, "message": "Goal completed and XP distributed."}


# ============================================================================
# 3. ACHIEVEMENTS ENGINE (FULL CRUD)
# ============================================================================

@router.get("/achievements")
async def list_achievements_catalog(
    recipient_type: str = Query("ALL"),
    category_code: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    sort_by: str = Query("featured"),
    sort_order: str = Query("DESC"),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    eff_rtype = _sanitize_recipient_type(recipient_type, "ALL")
    data = await call_proc(
        "fn_xp_list_achievements",
        ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INT", "%s::INT", "%s::TEXT", "%s::TEXT"],
        (institute_id, eff_rtype, category_code, search, page, page_size, sort_by, sort_order),
    )
    return {"success": True, "data": serialize_val(data or {})}


@router.post("/achievements")
async def create_achievement(
    req: AchievementPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.achievements.manage")
    _reject_institution_recipient(req.recipient_type)
    row = await call_proc("fn_xp_upsert_achievement", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, user.get("id"), None, json.dumps(req.model_dump())))
    return {"success": True, "data": serialize_val(row or {})}


@router.put("/achievements/{achievement_id}")
async def update_achievement(
    achievement_id: str,
    req: AchievementPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.achievements.manage")
    _reject_institution_recipient(req.recipient_type)
    row = await call_proc("fn_xp_upsert_achievement", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, user.get("id"), achievement_id, json.dumps(req.model_dump(exclude_unset=True))))
    if not row:
        raise HTTPException(status_code=404, detail="Achievement not found")
    return {"success": True, "data": serialize_val(row)}


@router.delete("/achievements/{achievement_id}")
async def delete_achievement(
    achievement_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.achievements.manage")
    ok = await call_proc("fn_xp_delete_achievement", ["%s::UUID", "%s::UUID"], (institute_id, achievement_id))
    if not ok:
        raise HTTPException(status_code=404, detail="Achievement not found")
    return {"success": True, "message": "Achievement deleted"}


@router.post("/achievements/{achievement_id}/award")
async def award_achievement_manual(
    achievement_id: str,
    req: AchievementAwardRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.achievements.manage")
    is_approver = await _has_permission(user, "xp.approve")
    res = await call_proc("fn_xp_award_achievement", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT", "%s::BOOLEAN"], (institute_id, user.get("id"), achievement_id, req.recipient_id, req.evidence_url, is_approver))
    _raise_if_proc_error(res)
    return serialize_val(res)


@router.post("/achievements/{achievement_id}/revoke")
async def revoke_achievement(
    achievement_id: str,
    req: AchievementRevokeRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.reverse")
    res = await call_proc("fn_xp_revoke_achievement", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT"], (institute_id, user.get("id"), achievement_id, req.recipient_id, req.reason))
    _raise_if_proc_error(res)
    return {"success": True, "message": "Achievement revoked and XP reversed."}


# ============================================================================
# 4. REWARDS CATALOGUE, WALLETS & ATOMIC REDEMPTION (FULL CRUD)
# ============================================================================

@router.get("/rewards")
async def list_rewards(
    recipient_type: str = Query("ALL"),
    category_code: Optional[str] = Query(None),
    availability: str = Query("ACTIVE"),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    sort_by: str = Query("featured"),
    sort_order: str = Query("DESC"),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    eff_rtype = _sanitize_recipient_type(recipient_type, "ALL")
    data = await call_proc(
        "fn_xp_list_rewards",
        ["%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INT", "%s::INT", "%s::TEXT", "%s::TEXT"],
        (institute_id, eff_rtype, category_code, availability, search, page, page_size, sort_by, sort_order),
    )
    return {"success": True, "data": serialize_val(data or {})}


@router.post("/rewards")
async def create_reward(
    req: RewardPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.rewards.manage")
    _reject_institution_recipient(req.recipient_type_code)
    row = await call_proc("fn_xp_upsert_reward", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, user.get("id"), None, json.dumps(req.model_dump())))
    return {"success": True, "data": serialize_val(row or {})}


@router.put("/rewards/{reward_id}")
async def update_reward(
    reward_id: str,
    req: RewardPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.rewards.manage")
    _reject_institution_recipient(req.recipient_type_code)
    row = await call_proc("fn_xp_upsert_reward", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, user.get("id"), reward_id, json.dumps(req.model_dump(exclude_unset=True))))
    if not row:
        raise HTTPException(status_code=404, detail="Reward not found")
    return {"success": True, "data": serialize_val(row)}


@router.delete("/rewards/{reward_id}")
async def delete_reward(
    reward_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.rewards.manage")
    ok = await call_proc("fn_xp_delete_reward", ["%s::UUID", "%s::UUID", "%s::UUID"], (institute_id, user.get("id"), reward_id))
    if not ok:
        raise HTTPException(status_code=404, detail="Reward not found")
    return {"success": True, "message": "Reward deleted"}


@router.get("/rewards/wallet/{recipient_id}")
async def get_reward_wallet(
    recipient_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    if (user.get("role") or "").lower() == "student" and str(user.get("id")) != recipient_id:
        raise HTTPException(status_code=403, detail="Students can only view their own wallet.")
    data = await call_proc("fn_xp_get_wallet", ["%s::UUID", "%s::UUID"], (institute_id, recipient_id))
    return {"success": True, "data": serialize_val(data or {})}


@router.post("/rewards/redeem")
async def redeem_reward(
    req: RedeemRewardRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.rewards.redeem")
    target_id = req.recipient_id or user.get("id")
    if (user.get("role") or "").lower() == "student" and str(target_id) != str(user.get("id")):
        raise HTTPException(status_code=403, detail="Students can only redeem rewards for themselves.")
    res = await call_proc("fn_xp_redeem_reward_atomic", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::UUID", "%s::INT", "%s::TEXT"], (institute_id, user.get("id"), target_id, req.reward_id, req.quantity, req.idempotency_key))
    _raise_if_proc_error(res)
    return {"success": True, "data": serialize_val(res)}


@router.get("/rewards/redemptions")
async def list_reward_redemptions(
    status_code: str = Query("ALL"),
    recipient_id: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    eff_rec = str(user.get("id")) if (user.get("role") or "").lower() == "student" else recipient_id
    rows = await call_proc("fn_xp_list_redemptions", ["%s::UUID", "%s::TEXT", "%s::UUID"], (institute_id, status_code, eff_rec or None))
    return {"success": True, "data": serialize_val(rows or [])}


@router.post("/rewards/redemptions/{redemption_id}/rate")
async def rate_reward_redemption(
    redemption_id: str,
    req: RedemptionRateRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    row = await call_proc("fn_xp_rate_redemption", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::INT", "%s::TEXT"], (institute_id, user.get("id"), redemption_id, req.rating, req.feedback or ""))
    if not row:
        raise HTTPException(status_code=404, detail="Redemption record not found for user")
    return {"success": True, "data": serialize_val(row)}


@router.post("/rewards/redemptions/{redemption_id}/{action}")
async def handle_redemption_action(
    redemption_id: str,
    action: str,
    req: RedemptionActionRequest = RedemptionActionRequest(),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    act = action.lower().strip()
    if act in ("approve", "reject", "deliver"):
        await _require_permission(user, "xp.approve")
    else:
        await _require_permission(user, "xp.view")
    res = await call_proc("fn_xp_redemption_action", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT"], (institute_id, user.get("id"), redemption_id, act, req.comments or "", req.delivery_reference))
    _raise_if_proc_error(res)
    return serialize_val(res)


# ============================================================================
# 5. ANALYTICS & REAL EXPORTS (CSV / EXCEL / PDF)
# ============================================================================

@router.get("/analytics/summary")
async def get_analytics_summary(
    institution_id: Optional[str] = Query(None),
    recipient_type: str = Query("ALL"),
    financial_year: Optional[str] = Query(None),
    academic_year: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    eff_institute = _resolve_target_institute(user, institute_id, institution_id)
    eff_rtype = _sanitize_recipient_type(recipient_type, "ALL")
    eff_fy = financial_year or academic_year
    data = await call_proc("fn_xp_get_analytics_summary", ["%s::UUID", "%s::TEXT", "%s::TEXT"], (eff_institute, eff_rtype, eff_fy))
    return {"success": True, "data": serialize_val(data or {})}


@router.get("/analytics/export")
async def export_xp_report(
    format: str = Query("csv"),
    recipient_type: str = Query("STUDENT"),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.analytics.export")
    fmt = format.lower().strip()
    rtype = _sanitize_recipient_type(recipient_type, "STUDENT")
    rows = await call_proc("fn_xp_get_export_rows", ["%s::UUID", "%s::TEXT"], (institute_id, rtype)) or []
    filename_base = f"edushamiit_xp_{rtype.lower()}_{datetime.now().strftime('%Y%m%d_%H%M')}"

    if fmt == "csv":
        from app.utils.csv_safety import SafeCsvDictWriter
        buf = io.StringIO()
        headers = list(rows[0].keys()) if rows else ["name", "group_name", "total_xp", "available_xp", "level"]
        writer = SafeCsvDictWriter(buf, fieldnames=headers)
        writer.writeheader()
        for r in rows:
            writer.writerow({k: r.get(k, "") for k in headers})
        return StreamingResponse(io.BytesIO(buf.getvalue().encode("utf-8-sig")), media_type="text/csv", headers={"Content-Disposition": f"attachment; filename={filename_base}.csv"})

    if fmt == "xlsx":
        import openpyxl
        wb = openpyxl.Workbook()
        ws = wb.active
        ws.title = f"XP {rtype.title()}"
        headers = list(rows[0].keys()) if rows else ["name", "group_name", "total_xp", "available_xp", "level"]
        ws.append([h.upper() for h in headers])
        for r in rows:
            ws.append([r.get(h, "") for h in headers])
        buf = io.BytesIO()
        wb.save(buf)
        buf.seek(0)
        return StreamingResponse(buf, media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", headers={"Content-Disposition": f"attachment; filename={filename_base}.xlsx"})

    if fmt == "pdf":
        from reportlab.lib.pagesizes import letter
        from reportlab.pdfgen import canvas
        buf = io.BytesIO()
        c = canvas.Canvas(buf, pagesize=letter)
        c.setFont("Helvetica-Bold", 14)
        c.drawString(40, 750, f"EduSHAMIIT Performance & XP Report ({rtype})")
        c.setFont("Helvetica", 9)
        c.drawString(40, 735, f"Generated: {datetime.now().strftime('%Y-%m-%d %H:%M')} | Institution: {institute_id}")
        y = 705
        for idx, r in enumerate(rows[:40], 1):
            line = f"#{idx}  {r.get('name', '')}  |  {r.get('group_name', r.get('category', ''))}  |  {r.get('total_xp', 0)} XP"
            c.drawString(40, y, line[:95])
            y -= 16
            if y < 50:
                c.showPage()
                y = 750
        c.save()
        buf.seek(0)
        return StreamingResponse(buf, media_type="application/pdf", headers={"Content-Disposition": f"attachment; filename={filename_base}.pdf"})

    raise HTTPException(status_code=400, detail="Unsupported format. Use csv, xlsx, or pdf.")


# ============================================================================
# 6. SETTINGS, LEVELS CRUD, APPROVALS, APPEALS CRUD & EVIDENCE
# ============================================================================

@router.get("/settings")
async def get_xp_settings(
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    data = await call_proc("fn_xp_get_settings", ["%s::UUID"], (institute_id,))
    return {"success": True, "data": serialize_val(data or {})}


@router.put("/settings")
async def update_xp_settings(
    req: ModuleSettingsPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.settings.manage")
    row = await call_proc("fn_xp_update_settings", ["%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, user.get("id"), json.dumps(req.model_dump(exclude_none=True))))
    return {"success": True, "data": serialize_val(row or {})}


@router.get("/settings/levels")
async def list_xp_levels(
    recipient_type: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    rows = await call_proc("fn_xp_list_levels", ["%s::UUID", "%s::TEXT"], (institute_id, recipient_type))
    return {"success": True, "data": serialize_val(rows or [])}


@router.post("/settings/levels")
async def upsert_xp_level(
    req: LevelPayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.settings.manage")
    _reject_institution_recipient(req.recipient_type_code)
    row = await call_proc("fn_xp_upsert_level", ["%s::UUID", "%s::JSONB"], (institute_id, json.dumps(req.model_dump())))
    return {"success": True, "data": serialize_val(row or {})}


@router.delete("/settings/levels/{level_id}")
async def delete_xp_level(
    level_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.settings.manage")
    ok = await call_proc("fn_xp_delete_level", ["%s::UUID", "%s::UUID"], (institute_id, level_id))
    if not ok:
        raise HTTPException(status_code=404, detail="Level not found")
    return {"success": True, "message": "Level deleted"}


@router.get("/approvals")
async def list_pending_approvals(
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.approve")
    data = await call_proc("fn_xp_get_approvals", ["%s::UUID"], (institute_id,))
    return {"success": True, "data": serialize_val(data or {})}


@router.post("/appeals")
async def create_appeal(
    req: AppealCreateRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    row = await call_proc("fn_xp_create_appeal", ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::UUID", "%s::TEXT", "%s::TEXT"], (institute_id, user.get("id"), req.entity_type, req.entity_id, req.reason, req.evidence_url))
    return {"success": True, "data": serialize_val(row or {})}


@router.get("/appeals")
async def list_appeals(
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    rows = await call_proc("fn_xp_list_appeals", ["%s::UUID"], (institute_id,))
    return {"success": True, "data": serialize_val(rows or [])}


@router.post("/appeals/{appeal_id}/resolve")
async def resolve_appeal(
    appeal_id: str,
    req: AppealResolveRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.approve")
    row = await call_proc("fn_xp_resolve_appeal", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT"], (institute_id, user.get("id"), appeal_id, req.decision, req.resolution_notes))
    if not row:
        raise HTTPException(status_code=404, detail="Appeal not found")
    return {"success": True, "data": serialize_val(row)}


@router.delete("/appeals/{appeal_id}")
async def delete_appeal(
    appeal_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    is_admin = await _has_permission(user, "xp.approve")
    ok = await call_proc("fn_xp_delete_appeal", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::BOOLEAN"], (institute_id, user.get("id"), appeal_id, is_admin))
    if not ok:
        raise HTTPException(status_code=404, detail="Appeal not found or permission denied")
    return {"success": True, "message": "Appeal deleted"}


@router.post("/evidence/upload")
async def upload_xp_evidence(
    file: UploadFile = File(...),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    content = await file.read()
    if not content:
        raise HTTPException(status_code=400, detail="Uploaded file is empty")
    if len(content) > 15 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="File exceeds 15 MB limit")

    os.makedirs(XP_EVIDENCE_DIR, exist_ok=True)
    orig_name = os.path.basename(file.filename or "evidence.bin")
    ext = os.path.splitext(orig_name)[1].lower()
    mime = file.content_type or mimetypes.guess_type(orig_name)[0] or "application/octet-stream"
    if not ext or ext == ".bin":
        guessed_ext = mimetypes.guess_extension(mime) or ".bin"
        ext = ".jpg" if guessed_ext == ".jpe" else guessed_ext

    fname = f"xp_{uuid.uuid4().hex[:12]}{ext}"
    fpath = os.path.join(XP_EVIDENCE_DIR, fname)
    with open(fpath, "wb") as f:
        f.write(content)

    url = f"/api/v1/xp/evidence/file/{fname}"
    doc_id = await call_proc(
        "fn_xp_record_evidence_doc",
        ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::BIGINT"],
        (institute_id, user.get("id"), orig_name, url, mime, len(content)),
    )
    return {
        "success": True,
        "data": {
            "document_id": str(doc_id) if doc_id else None,
            "file_url": url,
            "file_name": orig_name,
            "mime_type": mime,
            "size_bytes": len(content),
        },
    }


@router.get("/evidence/file/{filename}")
async def get_xp_evidence_file(filename: str, user=Depends(get_current_user)):
    safe_name = os.path.basename(filename)
    if not safe_name or safe_name != filename or ".." in safe_name:
        raise HTTPException(status_code=400, detail="Invalid filename")
    fpath = os.path.join(XP_EVIDENCE_DIR, safe_name)
    if not os.path.isfile(fpath):
        raise HTTPException(status_code=404, detail="Evidence file not found")
    mime = mimetypes.guess_type(safe_name)[0] or "application/octet-stream"
    return FileResponse(
        fpath,
        media_type=mime,
        headers={
            "Content-Disposition": f'inline; filename="{safe_name}"',
            "Cache-Control": "public, max-age=86400",
        },
    )
