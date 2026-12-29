import asyncio
import unittest
import uuid

from fastapi.testclient import TestClient

from app.core.platform_security import get_platform_user
from app.main import app
from app.services.db_pool import exec_sql


def test_partner_messaging_full_crud_isolation_attachments_and_alignment():
    async def _load():
        partners = await exec_sql(
            """
            SELECT DISTINCT ON (COALESCE(pu.partner_id, fpu.partner_id))
                COALESCE(pu.partner_id, fpu.partner_id) AS pid,
                pu.id AS uid,
                pu.email,
                pu.full_name
            FROM public.platform_users pu
            LEFT JOIN public.federated_partner_users fpu ON fpu.platform_user_id = pu.id
            WHERE pu.deleted_at IS NULL
              AND lower(pu.status) = 'active'
              AND COALESCE(pu.partner_id, fpu.partner_id) IS NOT NULL
            LIMIT 2;
            """
        )
        return partners

    p_rows = asyncio.run(_load())
    assert p_rows, "At least 1 active partner user required"
    p1_id = str(p_rows[0]["pid"])
    u1_id = str(p_rows[0]["uid"])
    p2_id = str(p_rows[1]["pid"]) if len(p_rows) > 1 else str(uuid.uuid4())
    u2_other_partner_id = str(p_rows[1]["uid"]) if len(p_rows) > 1 else str(uuid.uuid4())

    # Create temporary second user inside partner 1 for real same-tenant DM + Group + Isolation E2E
    temp_u2_id = str(uuid.uuid4())
    temp_u2_email = f"msg_peer_{temp_u2_id[:8]}@partner1.local"

    async def _seed_peer():
        await exec_sql(
            """
            INSERT INTO auth.users (
                id, instance_id, email, encrypted_password, email_confirmed_at,
                raw_app_meta_data, raw_user_meta_data, aud, role, created_at, updated_at
            )
            VALUES (
                %s::uuid, '00000000-0000-0000-0000-000000000000'::uuid, %s, 'test-hash', NOW(),
                '{"provider":"email","providers":["email"]}'::jsonb, '{"full_name":"Partner Peer Two"}'::jsonb,
                'authenticated', 'authenticated', NOW(), NOW()
            )
            ON CONFLICT (id) DO NOTHING;
            """,
            (temp_u2_id, temp_u2_email),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.platform_users (id, email, full_name, partner_id, status, is_platform_owner)
            VALUES (%s::uuid, %s, 'Partner Peer Two', %s::uuid, 'active', FALSE);
            """,
            (temp_u2_id, temp_u2_email, p1_id),
            fetch=False,
        )

    asyncio.run(_seed_peer())

    actor1 = {
        "id": u1_id,
        "email": p_rows[0]["email"],
        "full_name": p_rows[0]["full_name"] or "Partner Admin 1",
        "partner_id": p1_id,
        "is_platform_user": True,
        "is_platform_owner": False,
        "is_system_root": False,
        "permissions": ["*"],
        "roles": [{"name": "platform_super_admin"}],
    }
    actor1_peer = {
        "id": temp_u2_id,
        "email": temp_u2_email,
        "full_name": "Partner Peer Two",
        "partner_id": p1_id,
        "is_platform_user": True,
        "is_platform_owner": False,
        "is_system_root": False,
        "permissions": ["*"],
        "roles": [{"name": "platform_support"}],
    }
    actor_other_partner = {
        "id": u2_other_partner_id,
        "email": p_rows[1]["email"] if len(p_rows) > 1 else "other@partner2.local",
        "full_name": "Other Partner Admin",
        "partner_id": p2_id,
        "is_platform_user": True,
        "is_platform_owner": False,
        "is_system_root": False,
        "permissions": ["*"],
        "roles": [{"name": "platform_super_admin"}],
    }
    actor_no_partner = {
        "id": u1_id,
        "email": actor1["email"],
        "full_name": "Missing Scope",
        "partner_id": None,
        "is_platform_user": True,
        "is_platform_owner": False,
        "is_system_root": False,
        "permissions": ["*"],
        "roles": [{"name": "platform_support"}],
    }

    app.dependency_overrides[get_platform_user] = lambda: actor1
    client = TestClient(app)

    dm_thread_id = None
    grp_id = None
    try:
        # 1. Fail-closed search if non-root user lacks partner_id
        app.dependency_overrides[get_platform_user] = lambda: actor_no_partner
        assert client.get("/api/platform/compat/users/search?q=").json()["data"]["users"] == []

        # 2. Same-partner search finds temp_u2_id, excludes root 0000...0001 and excludes other partner
        app.dependency_overrides[get_platform_user] = lambda: actor1
        srch = client.get("/api/platform/compat/users/search?q=").json()["data"]["users"]
        srch_ids = {u["id"] for u in srch}
        assert temp_u2_id in srch_ids
        assert "00000000-0000-0000-0000-000000000001" not in srch_ids
        if len(p_rows) > 1:
            assert u2_other_partner_id not in srch_ids

        # 3. Cross-partner message send & contact details MUST be forbidden (403)
        if len(p_rows) > 1:
            cross_send = client.post("/api/platform/compat/messages/send", json={"receiver_id": u2_other_partner_id, "content": "leak"})
            assert cross_send.status_code == 403
            cross_cd = client.get(f"/api/platform/compat/messages/contact-details/{u2_other_partner_id}")
            assert cross_cd.status_code == 403

        # 4. Upload image + PDF attachment & send DM
        up = client.post(
            "/api/platform/compat/messages/upload",
            files={"file": ("partner_doc.pdf", b"%PDF-1.4 sample", "application/pdf")},
        )
        assert up.status_code == 200 and up.json()["success"], up.text
        f_meta = up.json()["data"]

        s1 = client.post(
            "/api/platform/compat/messages/send",
            json={
                "receiver_id": temp_u2_id,
                "content": "Partner attachment msg",
                "message_type": "file",
                "attachment_url": f_meta["url"],
                "file_name": f_meta["filename"],
                "file_size": f_meta["file_size"],
            },
        )
        assert s1.status_code == 200 and s1.json()["success"], s1.text
        dm_thread_id = s1.json()["thread_id"]
        m1 = s1.json()["data"]["message"]
        assert m1["attachment_url"] == f_meta["url"]

        # 5. Sender is_me == True (right side); Peer is_me == False (left side) + unread tracking
        c1 = client.get(f"/api/platform/compat/messages/chat?chat_id={temp_u2_id}").json()["data"]["messages"]
        assert any(m["id"] == m1["id"] and m["is_me"] is True for m in c1)

        app.dependency_overrides[get_platform_user] = lambda: actor1_peer
        convs_p = client.get("/api/platform/compat/messages").json()["data"]["conversations"]
        assert any(c["id"] == dm_thread_id and c["unread_count"] >= 1 for c in convs_p)
        c2 = client.get(f"/api/platform/compat/messages/chat?chat_id={dm_thread_id}").json()["data"]["messages"]
        assert any(m["id"] == m1["id"] and m["is_me"] is False for m in c2)
        convs_p_after = client.get("/api/platform/compat/messages").json()["data"]["conversations"]
        assert [c for c in convs_p_after if c["id"] == dm_thread_id][0]["unread_count"] == 0

        # 6. Other partner cannot read or send into Partner 1's thread
        if len(p_rows) > 1:
            app.dependency_overrides[get_platform_user] = lambda: actor_other_partner
            assert client.get(f"/api/platform/compat/messages/chat?chat_id={dm_thread_id}").json()["data"]["messages"] == []
            assert client.post("/api/platform/compat/messages/send", json={"chat_id": dm_thread_id, "content": "hijack"}).status_code == 403

        # 7. Group CRUD + React/Pin + Clear + Block/Unblock + Delete
        app.dependency_overrides[get_platform_user] = lambda: actor1
        assert client.post("/api/platform/compat/messages/react", json={"message_id": m1["id"], "emoji": "👍"}).status_code == 200
        assert client.post("/api/platform/compat/messages/pin", json={"message_id": m1["id"], "is_pinned": True}).status_code == 200
        gc = client.post("/api/platform/compat/groups/create", json={"name": "__e2e_partner_grp__", "description": "Partner squad", "member_ids": [temp_u2_id]})
        assert gc.status_code == 200 and gc.json()["success"]
        grp_id = gc.json()["data"]["group"]["id"]
        assert len(client.get(f"/api/platform/compat/groups/{grp_id}/members").json()["data"]["members"]) == 2
        assert client.post("/api/platform/compat/messages/send", json={"group_id": grp_id, "content": "Partner group msg"}).status_code == 200

        assert client.post(f"/api/platform/compat/users/{temp_u2_id}/block").status_code == 200
        assert temp_u2_id in client.get("/api/platform/compat/users/blocked").json()["data"]["blocked_ids"]
        assert client.post("/api/platform/compat/messages/send", json={"receiver_id": temp_u2_id, "content": "blocked"}).status_code == 403
        assert client.post(f"/api/platform/compat/users/{temp_u2_id}/unblock").status_code == 200

        assert client.post("/api/platform/compat/messages/clear", json={"chat_id": dm_thread_id}).status_code == 200
        assert client.delete(f"/api/platform/compat/messages/{m1['id']}").status_code == 200
        assert client.delete(f"/api/platform/compat/groups/{grp_id}").status_code == 200
    finally:
        async def _clean():
            await exec_sql("DELETE FROM public.platform_blocked_users WHERE blocker_id = %s::uuid OR blocked_id = %s::uuid;", (temp_u2_id, temp_u2_id), fetch=False)
            for tid in (x for x in (dm_thread_id, grp_id) if x):
                await exec_sql("DELETE FROM public.platform_message_threads WHERE id = %s::uuid;", (tid,), fetch=False)
            await exec_sql("DELETE FROM public.platform_users WHERE id = %s::uuid;", (temp_u2_id,), fetch=False)
            await exec_sql("DELETE FROM auth.users WHERE id = %s::uuid;", (temp_u2_id,), fetch=False)

        asyncio.run(_clean())
        app.dependency_overrides.clear()


class PartnerMessagingE2ETest(unittest.TestCase):
    def test_partner_messaging(self):
        test_partner_messaging_full_crud_isolation_attachments_and_alignment()


if __name__ == "__main__":
    unittest.main()
