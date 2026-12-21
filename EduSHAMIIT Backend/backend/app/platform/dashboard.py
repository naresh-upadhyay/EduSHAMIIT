"""
Platform Dashboard & Analytics Endpoints (Real DB Aggregates & CSV Export)
"""

from __future__ import annotations

import csv
import io
from typing import Optional

from fastapi import APIRouter, Depends, Query, Request
from fastapi.responses import StreamingResponse

from app.core.platform_security import actor_partner_scope, record_platform_audit, require_platform_permission
from app.services.db_pool import call_sp

router = APIRouter(tags=["Platform Dashboard & Analytics"])


@router.get("/dashboard")
async def get_platform_dashboard(
    days: int = Query(30, ge=1, le=3650),
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    sort_by: str = Query("students"),
    sort_order: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.dashboard.read")),
):
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp(
        "fn_platform_get_dashboard_summary",
        "%s::INT, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s, %s, %s::UUID, %s::BOOLEAN",
        (days, start_date, end_date, sort_by, sort_order, pid, is_root),
    )
    return {"success": True, "data": data or {}}


@router.get("/analytics")
async def get_platform_analytics(
    days: int = Query(90, ge=1, le=3650),
    actor: dict = Depends(require_platform_permission("platform.analytics.read")),
):
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp("fn_platform_get_analytics", "%s::INT, %s::UUID, %s::BOOLEAN", (days, pid, is_root))
    return {"success": True, "data": data or {}}


@router.get("/analytics/export")
async def export_platform_analytics_csv(
    request: Request,
    days: int = Query(90, ge=1, le=3650),
    actor: dict = Depends(require_platform_permission("platform.analytics.export")),
):
    data = await call_sp("fn_platform_get_analytics", "%s::INT, %s::UUID, %s::BOOLEAN", (days, *actor_partner_scope(actor))) or {}
    buf = io.StringIO()
    writer = csv.writer(buf)
    writer.writerow(["Section", "Label", "Metric 1", "Metric 2", "Metric 3", "Metric 4"])
    for m in data.get("monthly_trends") or []:
        writer.writerow(["Monthly Trend", m.get("month"), f"Institutes={m.get('total_institutes')}", f"New={m.get('new_institutes')}", f"Students={m.get('students')}", f"Revenue={m.get('revenue')}"])
    for fa in data.get("feature_adoption") or []:
        writer.writerow(["Feature Adoption", fa.get("module_name"), f"Global={fa.get('globally_enabled')}", f"Institutes={fa.get('enabled_institutes')}", "", ""])
    for st in data.get("storage_top_institutes") or []:
        writer.writerow(["Storage", st.get("institute_name"), f"FilesMB={st.get('file_storage_mb')}", f"DBMB={st.get('db_size_mb')}", f"QuotaMB={st.get('quota_mb')}", f"Util%={st.get('utilization_pct')}"])

    await record_platform_audit(actor, "ANALYTICS_EXPORT_CSV", "platform_analytics", None, request=request)
    buf.seek(0)
    return StreamingResponse(
        iter([buf.getvalue()]),
        media_type="text/csv",
        headers={"Content-Disposition": "attachment; filename=platform_analytics_report.csv"},
    )
