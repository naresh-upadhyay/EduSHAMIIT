import asyncio
import unittest
import uuid

from fastapi.testclient import TestClient

from app.api.auth import get_current_user
from app.core.platform_security import get_platform_user
from app.main import app
from app.services.db_pool import exec_sql


def _recv_until(ws, expected_type: str):
    for _ in range(6):
        pkt = ws.receive_json()
        if pkt.get("type") == expected_type:
            return pkt
        assert pkt.get("type") == "signal_ack", f"Expected {expected_type} or signal_ack, got {pkt}"
    raise AssertionError(f"Did not receive {expected_type}")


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
                ans_pkt = _recv_until(ws_caller, "call_answer")
                assert ans_pkt["type"] == "call_answer" and ans_pkt["session_id"] == session_id

                # Update status answered -> ended & verify history + cleanup
                assert client.put(f"/api/calls/{session_id}/status", json={"status": "answered"}).status_code == 200
                ws_caller.send_json({"type": "call_hangup", "session_id": session_id, "to": [temp_u2_id]})
                hang_pkt = _recv_until(ws_callee, "call_hangup")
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


def test_edu_real_jwt_institute_mode_overlap_group_call_and_incoming_replay_e2e():
    """Verify real-JWT Institute Admin <-> Staff & Group calls work cleanly when
    the Admin user also exists in platform_users, using mode=institute + institute_id,
    call_ringing, call_renegotiate, call_media_state, GET /api/calls/incoming, and full DB cleanup."""
    from jose import jwt as jose_jwt
    from app.config import settings

    app.dependency_overrides.clear()

    async def _load_inst():
        rows = await exec_sql("SELECT id::text AS id FROM public.institutes ORDER BY created_at ASC LIMIT 1;")
        return rows

    inst_rows = asyncio.run(_load_inst())
    assert inst_rows, "Need at least 1 institute in EduSHAMIIT DB"
    inst_id = inst_rows[0]["id"]

    u_admin_id = str(uuid.uuid4())
    u_staff_id = str(uuid.uuid4())
    grp_id = str(uuid.uuid4())
    email_admin = f"inst_adm_{u_admin_id[:8]}@example.invalid"
    email_staff = f"inst_stf_{u_staff_id[:8]}@example.invalid"
    direct_session_id = None
    group_session_id = None

    async def _seed():
        # Seed auth.users + profiles + overlapping platform_users row for u_admin_id
        for uid, email, name, role in (
            (u_admin_id, email_admin, "Inst Overlap Admin", "admin"),
            (u_staff_id, email_staff, "Inst Call Staff", "teacher"),
        ):
            await exec_sql(
                """
                INSERT INTO auth.users (
                    id, instance_id, email, encrypted_password, email_confirmed_at,
                    raw_app_meta_data, raw_user_meta_data, aud, role, created_at, updated_at
                )
                VALUES (
                    %s::uuid, '00000000-0000-0000-0000-000000000000'::uuid, %s, 'test-hash', NOW(),
                    '{"provider":"email","providers":["email"]}'::jsonb, '{"full_name":"Test"}'::jsonb,
                    'authenticated', 'authenticated', NOW(), NOW()
                ) ON CONFLICT (id) DO NOTHING;
                """,
                (uid, email),
                fetch=False,
            )
            await exec_sql(
                """
                INSERT INTO public.profiles (id, institute_id, user_id, full_name, role, email, status)
                VALUES (%s::uuid, %s::uuid, %s, %s, %s, %s, 'Active');
                """,
                (uid, inst_id, uid, name, role, email),
                fetch=False,
            )
        await exec_sql(
            """
            INSERT INTO public.platform_users (id, email, full_name, status, is_platform_owner)
            VALUES (%s::uuid, %s, 'Inst Overlap Admin', 'active', FALSE)
            ON CONFLICT (id) DO NOTHING;
            """,
            (u_admin_id, email_admin),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.groups (id, institute_id, name, created_by)
            VALUES (%s::uuid, %s::uuid, 'Call E2E Group', %s::uuid);
            """,
            (grp_id, inst_id, u_admin_id),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.group_members (group_id, member_id, user_id, institute_id, role)
            VALUES
              (%s::uuid, %s::uuid, %s::uuid, %s::uuid, 'admin'),
              (%s::uuid, %s::uuid, %s::uuid, %s::uuid, 'member');
            """,
            (grp_id, u_admin_id, u_admin_id, inst_id, grp_id, u_staff_id, u_staff_id, inst_id),
            fetch=False,
        )

    asyncio.run(_seed())
    secret = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
    alg = settings.JWT_ALGORITHM or "HS256"
    tok_admin = jose_jwt.encode(
        {
            "sub": u_admin_id,
            "user_id": u_admin_id,
            "institute_id": inst_id,
            "role": "admin",
            "email": email_admin,
            "full_name": "Inst Overlap Admin",
            "exp": 9999999999,
        },
        secret,
        algorithm=alg,
    )
    tok_staff = jose_jwt.encode(
        {
            "sub": u_staff_id,
            "user_id": u_staff_id,
            "institute_id": inst_id,
            "role": "teacher",
            "email": email_staff,
            "full_name": "Inst Call Staff",
            "exp": 9999999999,
        },
        secret,
        algorithm=alg,
    )
    hdr_admin = {"Authorization": f"Bearer {tok_admin}", "X-Portal-Mode": "institute", "X-Institute-Id": inst_id}
    hdr_staff = {"Authorization": f"Bearer {tok_staff}", "X-Portal-Mode": "institute", "X-Institute-Id": inst_id}

    client = TestClient(app)
    try:
        with client.websocket_connect(f"/api/ws/calls?token={tok_staff}&mode=institute&institute_id={inst_id}") as ws_staff:
            hs = ws_staff.receive_json()
            assert hs["type"] == "connected" and hs["mode"] == "institute" and hs["user_id"] == u_staff_id

            with client.websocket_connect(f"/api/ws/calls?token={tok_admin}&mode=institute&institute_id={inst_id}") as ws_admin:
                ha = ws_admin.receive_json()
                assert ha["type"] == "connected" and ha["mode"] == "institute", f"Admin misrouted! {ha}"

                # Direct call: Admin -> Staff
                r_init = client.post("/api/calls/initiate", headers=hdr_admin, json={"callee_id": u_staff_id, "call_type": "audio"})
                assert r_init.status_code == 200 and r_init.json()["success"], r_init.text
                direct_session_id = r_init.json()["session_id"]

                ws_admin.send_json({
                    "type": "call_offer",
                    "session_id": direct_session_id,
                    "callee_id": u_staff_id,
                    "caller_name": "Inst Overlap Admin",
                    "call_type": "audio",
                    "sdp": {"type": "offer", "sdp": "v=0\r\ninst-offer"},
                })
                offer = _recv_until(ws_staff, "call_offer")
                assert offer["type"] == "call_offer" and offer["caller_id"] == u_admin_id

                ws_staff.send_json({"type": "call_ringing", "session_id": direct_session_id, "to": [u_admin_id]})
                assert _recv_until(ws_admin, "call_ringing")["type"] == "call_ringing"

                inc = client.get("/api/calls/incoming", headers=hdr_staff)
                assert inc.status_code == 200
                assert any(i.get("session_id") == direct_session_id for i in (inc.json().get("calls") or []))

                ws_staff.send_json({
                    "type": "call_answer",
                    "session_id": direct_session_id,
                    "caller_id": u_admin_id,
                    "to": [u_admin_id],
                    "sdp": {"type": "answer", "sdp": "v=0\r\ninst-answer"},
                })
                assert _recv_until(ws_admin, "call_answer")["type"] == "call_answer"
                assert client.put(f"/api/calls/{direct_session_id}/status", headers=hdr_staff, json={"status": "answered"}).status_code == 200

                ws_admin.send_json({
                    "type": "call_renegotiate",
                    "session_id": direct_session_id,
                    "to": [u_staff_id],
                    "call_type": "video",
                    "sdp": {"type": "offer", "sdp": "v=0\r\ninst-video-upgrade"},
                })
                assert _recv_until(ws_staff, "call_renegotiate")["type"] == "call_renegotiate"
                ws_admin.send_json({
                    "type": "call_media_state",
                    "session_id": direct_session_id,
                    "to": [u_staff_id],
                    "is_screen_sharing": True,
                    "call_type": "video",
                })
                assert _recv_until(ws_staff, "call_media_state")["is_screen_sharing"] is True
                assert client.put(f"/api/calls/{direct_session_id}/status", headers=hdr_admin, json={"status": "ended"}).status_code == 200

                # Group call fanout
                g_init = client.post("/api/calls/initiate", headers=hdr_admin, json={"group_id": grp_id, "call_type": "video"})
                assert g_init.status_code == 200 and g_init.json()["success"], g_init.text
                group_session_id = g_init.json()["session_id"]

                ws_admin.send_json({
                    "type": "call_offer",
                    "session_id": group_session_id,
                    "group_id": grp_id,
                    "group_name": "Call E2E Group",
                    "caller_name": "Inst Overlap Admin",
                    "call_type": "video",
                    "sdp": {"type": "offer", "sdp": "v=0\r\ninst-group-offer"},
                })
                g_offer = _recv_until(ws_staff, "call_offer")
                assert g_offer["type"] == "call_offer" and g_offer["session_id"] == group_session_id
                assert client.put(f"/api/calls/{group_session_id}/status", headers=hdr_admin, json={"status": "ended"}).status_code == 200
    finally:
        async def _clean():
            for sid in (direct_session_id, group_session_id):
                if sid:
                    await exec_sql("DELETE FROM public.call_sessions WHERE id = %s::uuid;", (sid,), fetch=False)
            await exec_sql("DELETE FROM public.group_members WHERE group_id = %s::uuid;", (grp_id,), fetch=False)
            await exec_sql("DELETE FROM public.groups WHERE id = %s::uuid;", (grp_id,), fetch=False)
            await exec_sql("DELETE FROM public.platform_users WHERE id = %s::uuid;", (u_admin_id,), fetch=False)
            await exec_sql("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[]);", ([u_admin_id, u_staff_id],), fetch=False)
            await exec_sql("DELETE FROM auth.users WHERE id = ANY(%s::uuid[]);", ([u_admin_id, u_staff_id],), fetch=False)

        asyncio.run(_clean())
        app.dependency_overrides.clear()


class PartnerAndAdminCallsE2ETest(unittest.TestCase):
    def test_calls_ws_and_isolation(self):
        test_partner_and_admin_webrtc_calls_ws_and_isolation_e2e()

    def test_edu_real_jwt_overlap_and_group_calls(self):
        test_edu_real_jwt_institute_mode_overlap_group_call_and_incoming_replay_e2e()


if __name__ == "__main__":
    unittest.main()
