"""
Security and Multi-Tenancy Tests for AI Assistant.
Validates:
- Role-based tool access permissions
- Tenant/Institute isolation
- Cross-user conversation protection
- Feedback rating boundaries
"""
import pytest
import uuid

from app.tools import get_all_tools, filter_tools_by_role
from app.services.ai_assistant_service import AIConversationService, AIMessageService


def test_role_based_tool_permissions(sample_institute_id):
    institute_id = sample_institute_id
    all_tools = get_all_tools(institute_id)

    # Student should NOT have fee collection reports, notice drafting, or device control
    student_tools = [t.name for t in filter_tools_by_role(all_tools, "student", institute_id)]
    assert "get_timetable" in student_tools
    assert "get_fee_status" in student_tools
    assert "get_fee_collection_report" not in student_tools
    assert "draft_institute_notice" not in student_tools

    # Admin should have enterprise reporting and administrative capabilities
    admin_tools = [t.name for t in filter_tools_by_role(all_tools, "admin", institute_id)]
    assert "get_fee_collection_report" in admin_tools
    assert "get_pending_fee_students" in admin_tools
    assert "get_institute_attendance_summary" in admin_tools
    assert "draft_institute_notice" in admin_tools


@pytest.mark.asyncio
async def test_cross_user_and_cross_institute_isolation(
    sample_institute_id, sample_user_id, sample_other_user_id, sample_other_institute_id
):
    institute_a = sample_institute_id
    institute_b = sample_other_institute_id
    user_a = sample_user_id
    user_b = sample_other_user_id

    # Create conversation for User A in Institute A
    conv_a = await AIConversationService.create_conversation(
        user_id=user_a,
        institute_id=institute_a,
        title="Institute A Private Chat"
    )
    conv_id = conv_a["id"]

    # User B in Institute A cannot fetch User A's conversation
    fetched_by_wrong_user = await AIConversationService.get_conversation(conv_id, user_b, institute_a)
    assert fetched_by_wrong_user is None

    # User A in Institute B cannot access conversations across institutes
    fetched_by_wrong_institute = await AIConversationService.get_conversation(conv_id, user_a, institute_b)
    assert fetched_by_wrong_institute is None

    # Cleanup
    await AIConversationService.delete_conversation(conv_id, user_a, institute_a)


from app.services.supabase_client import get_supabase

@pytest.mark.asyncio
async def test_feedback_rating_boundaries(sample_institute_id, sample_user_id):
    institute_id = sample_institute_id
    user_id = sample_user_id
    sb = get_supabase()
    session_id = str(uuid.uuid4())
    msg_id = str(uuid.uuid4())

    # Pre-insert message so foreign key constraint in ai_feedback is satisfied
    await sb.table("ai_chat_history").insert({
        "id": msg_id,
        "institute_id": institute_id,
        "user_id": user_id,
        "session_id": session_id,
        "role": "assistant",
        "content": "Test fee summary breakdown"
    }).aexecute()

    # Positive feedback
    pos_res = await AIMessageService.submit_feedback(
        message_id=msg_id,
        user_id=user_id,
        institute_id=institute_id,
        rating=1,
        feedback_text="Very clear breakdown"
    )
    assert pos_res["success"] is True

    # Negative feedback
    neg_res = await AIMessageService.submit_feedback(
        message_id=msg_id,
        user_id=user_id,
        institute_id=institute_id,
        rating=-1,
        feedback_text="Need class-wise details"
    )
    assert neg_res["success"] is True
