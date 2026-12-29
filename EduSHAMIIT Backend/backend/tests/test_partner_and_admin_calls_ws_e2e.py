import asyncio
import unittest
import uuid

from fastapi.testclient import TestClient

from app.api.auth import get_current_user
from app.core.platform_security import get_platform_user
from app.main import app
from app.services.db_pool import exec_sql


def test_partner_and_admin_webrtc_calls_ws_and_isolation_e2e():
    async def _load():
        inst_rows = await exec_sql(
            """
            SELECT id, institute_id, email, full_name, role
            FROM public.profiles
            WHERE institute_id IS NOT NULL
            ORDER BY created_at ASC
            LIMIT 2;
            """
        )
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
        return inst_rows, partners

    inst_rows, p_rows = asyncio.run(_load())
    assert len(inst_rows) >= 1, "Need institute profile"
    assert len(p_rows) >= 1, "Need partner user"

    p1_id = str(p_rows[0]["pid"])
    u1_id = str(p_rows[0]["uid"])
    p2_id = str(p_rows[1]["pid"]) if len(p_rows) > 1 else str(uuid.uuid4())
    u2_other_id = str(p_rows[1]["uid"]) if len(p_rows) > 1 else str(uuid.uuid4())

    temp_u2_id = str(uuid.uuid4())
    temp_u2_email = f"call_peer_{temp_u2_id[:8]}@partner1.local"

    async def _seed_peer():
        await exec_sql(
            """
            INSERT INTO auth.users (
                id, instance_id, email, encrypted_password, email_confirmed_at,
                raw_app_meta_data, raw_user_meta_data, aud, role, created_at, updated_at
            )
            VALUES (
                %s::uuid, '00000000-0000-0000-0000-000000000000'::uuid, %s, 'test-hash', NOW(),
                '{"provider":"email","providers":["email"]}'::jsonb, '{"full_name":"Call Peer Two"}'::jsonb,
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
            VALUES (%s::uuid, %s, 'Call Peer Two', %s::uuid, 'active', FALSE);
            """,
            (temp_u2_id, temp_u2_email, p1_id),
            fetch=False,
        )

    asyncio.run(_seed_peer())

    actor1 = {
        "id": u1_id,
        "email": p_rows[0]["email"],
        "full_name": p_rows[0]["full_name"] or "Partner Caller",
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
        "full_name": "Call Peer Two",
        "partner_id": p1_id,
        "is_platform_user": True,
        "is_platform_owner": False,
        "is_system_root": False,
        "permissions": ["*"],
        "roles": [{"name": "platform_support"}],
    }
    actor_other = {
        "id": u2_other_id,
        "email": p_rows[1]["email"] if len(p_rows) > 1 else "other@partner2.local",
        "full_name": "Other Partner",
        "partner_id": p2_id,
        "is_platform_user": True,
        "is_platform_owner": False,
        "is_system_root": False,
        "permissions": ["*"],
        "roles": [{"name": "platform_super_admin"}],
    }

    session_id = None
    client = TestClient(app)
    try:
        # 1. Cross-partner call initiation MUST fail with 403
        if len(p_rows) > 1:
            app.dependency_overrides[get_platform_user] = lambda: actor1
            cross = client.post("/api/calls/initiate", json={"callee_id": u2_other_id, "call_type": "video"})
            assert cross.status_code == 403, cross.text

        # 2. Same-partner WebSocket /api/ws/calls + REST session lifecycle (offer -> answer -> ICE -> hangup)
        app.dependency_overrides[get_platform_user] = lambda: actor1_peer
        with client.websocket_connect("/api/ws/calls") as ws_callee:
            hello2 = ws_callee.receive_json()
            assert hello2["type"] == "connected" and hello2["user_id"] == temp_u2_id

            # Callee WS pings & gets pong
            ws_callee.send_json({"type": "ping"})
            pong = ws_callee.receive_json()
            assert pong["type"] == "pong"

            app.dependency_overrides[get_platform_user] = lambda: actor1
            with client.websocket_connect("/api/ws/calls") as ws_caller:
                hello1 = ws_caller.receive_json()
                assert hello1["type"] == "connected" and hello1["user_id"] == u1_id

                init_resp = client.post("/api/calls/initiate", json={"callee_id": temp_u2_id, "call_type": "video"})
                assert init_resp.status_code == 200 and init_resp.json()["success"], init_resp.text
                session_id = init_resp.json()["session_id"]
                assert "iceServers" in init_resp.json()["ice_config"]

                # Send WebRTC offer over WS -> callee receives call_offer with server-verified caller_id
                ws_caller.send_json({
                    "type": "call_offer",
                    "session_id": session_id,
                    "callee_id": temp_u2_id,
                    "call_type": "video",
                    "sdp": {"type": "offer", "sdp": "v=0\r\nfake-offer"},
                })
                offer_pkt = ws_callee.receive_json()
                assert offer_pkt["type"] == "call_offer"
                assert offer_pkt["caller_id"] == u1_id
                assert offer_pkt["session_id"] == session_id

                # HTTP fallback signal also delivers ICE candidate cleanly
                sig_resp = client.post("/api/calls/signal", json={
                    "type": "ice_candidate",
                    "session_id": session_id,
                    "to": [temp_u2_id],
                    "candidate": {"candidate": "candidate:1 1 UDP 2130706431 1.2.3.4 54321 typ host", "sdpMid": "0", "sdpMLineIndex": 0},
                })
                assert sig_resp.status_code == 200 and sig_resp.json()["delivered"] >= 1
                ice_pkt = ws_callee.receive_json()
                assert ice_pkt["type"] == "ice_candidate"

                # Callee sends answer -> caller receives call_answer
                app.dependency_overrides[get_platform_user] = lambda: actor1_peer
                ws_callee.send_json({
                    "type": "call_answer",
                    "session_id": session_id,
                    "caller_id": u1_id,
                    "to": [u1_id],
                    "sdp": {"type": "answer", "sdp": "v=0\r\nfake-answer"},
                })
                ans_pkt = ws_caller.receive_json()
                assert ans_pkt["type"] == "call_answer" and ans_pkt["session_id"] == session_id

                # Update status answered -> ended & verify history + cleanup
                assert client.put(f"/api/calls/{session_id}/status", json={"status": "answered"}).status_code == 200
                ws_caller.send_json({"type": "call_hangup", "session_id": session_id, "to": [temp_u2_id]})
                hang_pkt = ws_callee.receive_json()
                assert hang_pkt["type"] == "call_hangup"
                assert client.put(f"/api/calls/{session_id}/status", json={"status": "ended"}).status_code == 200
                hist = client.get("/api/calls/history").json()["data"]["calls"]
                assert any(c["id"] == session_id and c["status"] == "ended" for c in hist)

        # 3. Other partner cannot see or update Partner 1's call session
        if len(p_rows) > 1:
            app.dependency_overrides[get_platform_user] = lambda: actor_other
            assert client.put(f"/api/calls/{session_id}/status", json={"status": "ended"}).status_code == 404

        # 4. Institute ERP Admin User (/api/calls/ice-config & /api/ws/calls) still works intact
        app.dependency_overrides.clear()
        inst_user = {
            "id": str(inst_rows[0]["id"]),
            "sub": str(inst_rows[0]["id"]),
            "institute_id": str(inst_rows[0]["institute_id"]),
            "role": inst_rows[0]["role"] or "admin",
            "email": inst_rows[0]["email"],
            "full_name": inst_rows[0]["full_name"] or "Admin",
        }
        app.dependency_overrides[get_current_user] = lambda: inst_user
        assert client.get("/api/calls/ice-config").status_code == 200
        with client.websocket_connect("/api/ws/calls") as ws_inst:
            assert ws_inst.receive_json()["mode"] == "institute"
    finally:
        async def _clean():
            if session_id:
                await exec_sql("DELETE FROM public.platform_call_sessions WHERE id = %s::uuid;", (session_id,), fetch=False)
            await exec_sql("DELETE FROM public.platform_users WHERE id = %s::uuid;", (temp_u2_id,), fetch=False)
            await exec_sql("DELETE FROM auth.users WHERE id = %s::uuid;", (temp_u2_id,), fetch=False)

        asyncio.run(_clean())
        app.dependency_overrides.clear()


class PartnerAndAdminCallsE2ETest(unittest.TestCase):
    def test_calls_ws_and_isolation(self):
        test_partner_and_admin_webrtc_calls_ws_and_isolation_e2e()


if __name__ == "__main__":
    unittest.main()
