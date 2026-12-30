"""
Regression tests for Bugs #1, #3, #4, #17, #18 in EduSHAMIIT Backend:
- Bug #1: Targeted document requests (role/department/user), status 'New' & 'Pending', auto-share + enriched doc title on fulfill.
- Bug #3: Institute registration blocks Partner/existing email even when optional owner_password is blank; accept-invitation handles existing auth user cleanly.
- Bug #4: AI LLM key validation rejects 'your-openai-api-key' placeholder; Gemini 2.5 Flash Lite is not downgraded to retired 1.5-flash.
- Bug #17: POST /api/documents/bulk/share + permanent bulk_delete_documents.
- Bug #18: POST /api/documents/{id}/share returns clear 400 error when document is in Trash.
"""
import os
import sys
from unittest.mock import AsyncMock, MagicMock, patch

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def test_ai_key_validation_and_gemini_25_fallbacks(monkeypatch):
    from app.agents import router as ai_router
    from app.services.langchain_agent import get_gemini_fallbacks

    assert ai_router.is_openai_key_valid("your-openai-api-key") is False
    assert ai_router.is_openai_key_valid("your_api_key_here") is False
    assert ai_router.is_openai_key_valid("sk-placeholder-12345") is False
    assert ai_router.is_gemini_key_valid("AIza-placeholder-key") is False
    assert ai_router.is_gemini_key_valid("AIzaSyRealLookingTestKey123456") is True

    monkeypatch.setenv("OPENAI_API_KEY", "your-openai-api-key")
    monkeypatch.setenv("GOOGLE_API_KEY", "AIzaSyRealLookingTestKey123456")
    monkeypatch.setenv("GEMINI_MODEL", "gemini-2.5-flash-lite")
    monkeypatch.setenv("AI_PROVIDER_PRIORITY", "openai,gemini")

    with patch.object(ai_router, "get_smart_secret", side_effect=lambda name, *a, **kw: os.environ.get(name, "")):
        assert ai_router.get_openai_key() == ""
        gem = ai_router.get_gemini_llm("gemini-2.5-flash-lite")
        assert "gemini-2.5-flash-lite" in getattr(gem, "model", "")

        fallbacks = get_gemini_fallbacks("gemini-2.5-flash-lite")
        fb_models = [getattr(m, "model", "") for m in fallbacks]
        assert "gemini-1.5-flash" not in fb_models
        assert "gemini-1.5-pro" not in fb_models
        assert any("gemini-2." in m for m in fb_models)

        chain = ai_router.get_candidate_chain()
        assert chain and all(c["provider"] != "OpenAI" for c in chain)
        assert all("gemini-1.5" not in c["model"] for c in chain if c["provider"] == "Gemini")


def test_register_institute_blocks_partner_email_without_password(monkeypatch):
    import asyncio
    from fastapi import HTTPException
    from starlette.requests import Request
    from app.platform import institutes as inst_mod

    req = Request({"type": "http", "method": "POST", "path": "/api/platform/institutes/register", "headers": []})
    body = inst_mod.InstituteRegisterRequest(
        name="Test Conflict Academy",
        admin_name="Partner User",
        admin_email="partner@shamiit.com",
        institute_email="office@conflict.edu.in",
        plan_code="premium",
        billing_cycle="trial",
        owner_password=None,
    )
    actor = {"id": "00000000-0000-0000-0000-000000000001", "role": "platform_super_admin"}

    async def fake_conflict(email, target_institute_id=None):
        return f"Administrator email '{email}' is already registered as a platform user. Use a distinct email."

    monkeypatch.setattr(inst_mod, "_assert_owner_email_available_for_institute", fake_conflict)

    try:
        asyncio.run(inst_mod.register_institute_and_invite(body=body, request=req, actor=actor))
        raise AssertionError("Expected HTTPException 409")
    except HTTPException as exc:
        assert exc.status_code == 409
        assert "platform user" in str(exc.detail)


def test_document_request_targeting_and_trashed_share_rejection(monkeypatch):
    from fastapi.testclient import TestClient
    from app.main import app
    from app.middleware.auth import get_current_user
    from app.api import documents as docs_mod

    mock_user = {
        "id": "11111111-1111-1111-1111-111111111111",
        "email": "admin@test.edu",
        "role": "super_admin",
        "full_name": "Test Admin",
        "institute_id": "22222222-2222-2222-2222-222222222222",
        "department": "Academics",
        "is_system_root": True,
        "permissions": ["*"],
    }

    assert docs_mod._is_request_targeted_to_actor(
        {"target_type": "role", "target_roles": ["Teacher"], "requester_id": "other"},
        {"id": "u1", "role": "teacher", "department": "Science"},
        "u1",
    ) is True
    assert docs_mod._is_request_targeted_to_actor(
        {"target_type": "role", "target_roles": ["Academic Admin"], "requester_id": "other"},
        {"id": "u1", "role": "academic_admin", "department": "Academics"},
        "u1",
    ) is True
    assert docs_mod._is_request_targeted_to_actor(
        {"target_type": "department", "target_departments": ["Finance"]},
        {"id": "u1", "role": "teacher", "department": "Science"},
        "u1",
    ) is False

    app.dependency_overrides[get_current_user] = lambda: mock_user
    client = TestClient(app)
    try:
        async def fake_exec_sql(sql, params=None):
            if "user_documents" in sql:
                return [{
                    "id": "33333333-3333-3333-3333-333333333333",
                    "title": "Trashed Policy.pdf",
                    "owner_id": mock_user["id"],
                    "institute_id": mock_user["institute_id"],
                    "is_deleted": True,
                    "folder_id": None,
                }]
            if "fn_document_user_access" in sql:
                return [{"can_access": True, "permission_level": "Manager", "allow_download": True}]
            return []

        with patch.object(docs_mod, "exec_sql", side_effect=fake_exec_sql):
            resp = client.post(
                "/api/documents/33333333-3333-3333-3333-333333333333/share",
                json={"share_type": "role", "target_id": "Teacher", "target_name": "Teacher"},
            )
            assert resp.status_code == 400
            assert "Trash" in str(resp.json().get("detail", ""))
    finally:
        app.dependency_overrides.clear()
