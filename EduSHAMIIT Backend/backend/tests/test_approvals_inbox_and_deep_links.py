import inspect
from app.main import app


def test_edu_approval_routes_registered():
    paths = {getattr(r, "path", "") for r in app.routes}
    assert "/api/platform/approvals/pending" in paths
    assert "/api/admin/institutes/approvals/pending" in paths
    assert "/api/platform/compat/v1-work/items/{item_id}/transition" in paths
    assert "/api/platform/compat/schedules/{schedule_id}/decision" in paths
    assert "/api/finance/vouchers/{voucher_id}/decide" in paths
    assert "/api/hr/policies/{policy_id}/approve" in paths
    assert "/api/hr/policies/{policy_id}/reject" in paths
    assert "/api/schedules/{schedule_id}/decision" in paths
    assert "/api/documents/{doc_id}/approve" in paths
    assert "/api/documents/{doc_id}/reject" in paths
    assert "/api/space-bookings/decision/{booking_id}" in paths
    assert "/api/v1/xp/goals/{goal_id}/milestones/{milestone_id}/approve" in paths
    assert "/api/v1/xp/goals/{goal_id}/milestones/{milestone_id}/reject" in paths
    assert "/api/inventory/purchase-orders/{po_id}/approve" in paths
    assert "/api/inventory/purchase-orders/{po_id}/reject" in paths
    assert "/api/library/requests/{request_id}/approve" in paths


def test_edu_finance_decide_voucher_sp_arg_order_and_header():
    from app.api.finance import decide_voucher

    src = inspect.getsource(decide_voucher)
    assert "%s::UUID, %s::UUID, %s, %s::UUID, %s, %s::BOOLEAN" in src
    assert "(target_institute, v_uuid, decision, actor_id, reason, allow_self)" in src
    assert "x-institute-id" in src.lower()


def test_edu_compat_work_schedule_and_sp_delegations():
    from app.platform.compat import compat_work_transition, compat_cal_decide_schedule
    from app.api.leaderboard_xp_modules import reject_goal_milestone
    from app.api.inventory import approve_purchase_order, reject_purchase_order
    from app.api.library import approve_library_request
    from app.middleware.auth import _hydrate_user_rbac

    assert "fn_platform_compat_work_transition" in inspect.getsource(compat_work_transition)
    assert "fn_calendar_decide_schedule" in inspect.getsource(compat_cal_decide_schedule)
    assert "fn_xp_reject_milestone" in inspect.getsource(reject_goal_milestone)
    assert "fn_inventory_decide_purchase_order" in inspect.getsource(approve_purchase_order)
    assert "fn_inventory_decide_purchase_order" in inspect.getsource(reject_purchase_order)
    assert "created_by" not in inspect.getsource(approve_purchase_order)
    assert "fn_library_decide_request" in inspect.getsource(approve_library_request)
    rbac_src = inspect.getsource(_hydrate_user_rbac)
    assert "fn_platform_resolve_identity" in rbac_src
    assert "partner_id" in rbac_src


def test_edu_hr_calendar_documents_use_stored_procedures():
    from app.api.hr_documents import approve_policy, reject_policy
    from app.api.calendar import decide_schedule_approval
    from app.api.documents import approve_document, reject_document

    assert "fn_hr_decide_policy" in inspect.getsource(approve_policy)
    assert "fn_hr_decide_policy" in inspect.getsource(reject_policy)
    assert "fn_calendar_decide_schedule" in inspect.getsource(decide_schedule_approval)
    assert "?event_id=" in inspect.getsource(decide_schedule_approval)
    assert "fn_decide_document_approval" in inspect.getsource(approve_document)
    assert "fn_decide_document_approval" in inspect.getsource(reject_document)
    assert "?doc_id=" in inspect.getsource(approve_document)
    assert "da.created_at" not in inspect.getsource(approve_document)
