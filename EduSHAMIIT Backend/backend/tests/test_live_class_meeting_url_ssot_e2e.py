import time
import uuid
import jwt
import pytest
import requests

BASE_URL = "http://127.0.0.1:8082/api"
INSTITUTE_A = "11111111-1111-1111-1111-111111111111"
INSTITUTE_B = "22222222-2222-2222-2222-222222222222"
ADMIN_USER_ID = "5198c4b0-f1cb-45db-9649-41688d0438ba"
OUTSIDER_USER_ID = "99999999-9999-9999-9999-999999999999"
JWT_SECRET = "super-secret-jwt-token-with-at-least-32-characters-long"


def _make_headers(user_id: str, role: str, institute_id: str) -> dict:
    payload = {
        "sub": user_id,
        "role": role,
        "institute_id": institute_id,
        "exp": int(time.time()) + 3600,
    }
    token = jwt.encode(payload, JWT_SECRET, algorithm="HS256")
    return {
        "Authorization": f"Bearer {token}",
        "Content-Type": "application/json",
    }


ADMIN_HEADERS = _make_headers(ADMIN_USER_ID, "super_admin", INSTITUTE_A)
ASSIGNED_TEACHER_ID = "55555555-0000-0000-0000-000000000024"
UNASSIGNED_TEACHER_ID = "55555555-0000-0000-0000-000000000029"
ASSIGNED_STUDENT_ID = "41000019-0000-0000-0000-000000000019"
ASSIGNED_TEACHER_HEADERS = _make_headers(ASSIGNED_TEACHER_ID, "teacher", INSTITUTE_A)
UNASSIGNED_TEACHER_HEADERS = _make_headers(UNASSIGNED_TEACHER_ID, "teacher", INSTITUTE_A)
ASSIGNED_STUDENT_HEADERS = _make_headers(ASSIGNED_STUDENT_ID, "student", INSTITUTE_A)
OUTSIDER_HEADERS = _make_headers(OUTSIDER_USER_ID, "super_admin", INSTITUTE_B)


def _get_first_calendar_id(headers: dict) -> str:
    r = requests.get(f"{BASE_URL}/calendars", headers=headers, timeout=15)
    assert r.status_code == 200, r.text
    cals = r.json().get("data") or []
    assert len(cals) > 0, "Expected at least one calendar for test institute"
    return cals[0]["id"]


def test_calendar_ssot_unique_meeting_url_and_org_isolation():
    cal_id = _get_first_calendar_id(ADMIN_HEADERS)
    unique_suffix = uuid.uuid4().hex[:6]
    title = f"E2E SSOT CS Class {unique_suffix}"
    sched_id = None
    lc_id = None

    try:
        # 1. Schedule a 'Class' on Calendar without manual URL (triggers backend SSOT sync & unique /meet/ URL)
        now_dt = time.strftime("%Y-%m-%dT10:00:00.000")
        end_dt = time.strftime("%Y-%m-%dT11:00:00.000")
        create_res = requests.post(
            f"{BASE_URL}/schedules",
            headers=ADMIN_HEADERS,
            json={
                "calendar_id": cal_id,
                "title": title,
                "description": "E2E SSOT verification",
                "schedule_type": "Class",
                "category": "General",
                "color": "#2563EB",
                "priority": "normal",
                "start_time": now_dt,
                "end_time": end_dt,
                "is_all_day": False,
                "timezone": "Asia/Kolkata",
                "visibility": "shared",
                "target_roles": ["teacher"],
                "target_class_sections": [],
                "target_user_ids": [],
            },
            timeout=20,
        )
        assert create_res.status_code == 200, create_res.text
        sched_data = create_res.json().get("data") or {}
        sched_id = sched_data.get("id")
        assert sched_id, f"Missing schedule id: {create_res.text}"

        # 2. Verify it is immediately visible in Live Class Management (Single Source of Truth)
        list_res = requests.get(
            f"{BASE_URL}/live-classes/my-classes",
            headers=ADMIN_HEADERS,
            params={"date_filter": "all", "search": title, "page": 1, "page_size": 10},
            timeout=20,
        )
        assert list_res.status_code == 200, list_res.text
        items = (list_res.json().get("data") or {}).get("items") or []
        matched = [it for it in items if it.get("schedule_id") == sched_id or it.get("topic") == title]
        assert len(matched) == 1, f"Expected exactly 1 synced live class, got {len(matched)}: {items}"
        lc_item = matched[0]
        lc_id = lc_item["id"]
        room_code = lc_item["room_code"]
        assert room_code.startswith("edu-"), f"Expected Google-Meet-style room code, got {room_code}"
        assert "/meet/" in lc_item["meeting_link"], f"Expected /meet/ unique URL, got {lc_item['meeting_link']}"

        # 3. Verify deduplication when StartNewClassDialog calls /sessions/instant with same schedule_id
        upsert_res = requests.post(
            f"{BASE_URL}/live-classes/sessions/instant",
            headers=ADMIN_HEADERS,
            json={
                "schedule_id": sched_id,
                "title": title,
                "description": "Upsert test",
                "duration_minutes": 60,
                "recording_enabled": True,
            },
            timeout=20,
        )
        assert upsert_res.status_code == 200, upsert_res.text
        list_res2 = requests.get(
            f"{BASE_URL}/live-classes/my-classes",
            headers=ADMIN_HEADERS,
            params={"date_filter": "all", "search": title, "page": 1, "page_size": 10},
            timeout=20,
        )
        items2 = (list_res2.json().get("data") or {}).get("items") or []
        matched2 = [it for it in items2 if it.get("schedule_id") == sched_id]
        assert len(matched2) == 1, f"Duplicate live_classes created for schedule_id {sched_id}!"

        # 4. Verify Calendar update syncs back to Live Class
        updated_title = f"{title} Updated"
        patch_res = requests.patch(
            f"{BASE_URL}/schedules/{sched_id}",
            headers=ADMIN_HEADERS,
            json={"title": updated_title},
            timeout=20,
        )
        assert patch_res.status_code == 200, patch_res.text

        # 5. Authorize join as org host with start_if_host=True -> gets join_token + livekit_token + Live status
        auth_res = requests.post(
            f"{BASE_URL}/live-classes/meetings/{room_code}/authorize-join",
            headers=ADMIN_HEADERS,
            json={"start_if_host": True},
            timeout=20,
        )
        assert auth_res.status_code == 200, auth_res.text
        auth_data = auth_res.json().get("data") or {}
        assert auth_data.get("authorized") is True
        assert auth_data.get("is_host") is True
        join_token = auth_data.get("join_token")
        assert join_token and auth_data.get("livekit_token")
        assert (auth_data.get("session") or {}).get("title") == updated_title
        assert (auth_data.get("session") or {}).get("status") == "Live"

        # 6. Verify joining WITH valid token succeeds for same org
        token_join_res = requests.post(
            f"{BASE_URL}/live-classes/meetings/{room_code}/authorize-join",
            headers=ADMIN_HEADERS,
            json={"token": join_token},
            timeout=20,
        )
        assert token_join_res.status_code == 200, token_join_res.text

        # 7. Security: Outside organization user CANNOT join (even with the valid join_token!)
        outsider_res = requests.post(
            f"{BASE_URL}/live-classes/meetings/{room_code}/authorize-join",
            headers=OUTSIDER_HEADERS,
            json={"token": join_token},
            timeout=20,
        )
        assert outsider_res.status_code == 403, f"Outsider should get 403, got {outsider_res.status_code}: {outsider_res.text}"

        # 8. Security: Outside organization user CANNOT obtain LiveKit room token via /livekit/token
        outsider_lk = requests.get(
            f"{BASE_URL}/livekit/token",
            headers=OUTSIDER_HEADERS,
            params={"room": lc_id},
            timeout=20,
        )
        assert outsider_lk.status_code == 403, f"Outsider /livekit/token should get 403, got {outsider_lk.status_code}: {outsider_lk.text}"

        # 9. Security: Unauthenticated anonymous user is rejected (401)
        anon_res = requests.post(
            f"{BASE_URL}/live-classes/meetings/{room_code}/authorize-join",
            json={"token": join_token},
            timeout=20,
        )
        assert anon_res.status_code == 401, f"Anonymous user should get 401, got {anon_res.status_code}"

        # 10. Security: Tampered join_token is rejected (403)
        tampered_res = requests.post(
            f"{BASE_URL}/live-classes/meetings/{room_code}/authorize-join",
            headers=ADMIN_HEADERS,
            json={"token": join_token + "tampered"},
            timeout=20,
        )
        assert tampered_res.status_code == 403, f"Tampered token should get 403, got {tampered_res.status_code}"

        # 11. Reverse SSOT cleanup: Deleting live class also soft-deletes Calendar schedule
        del_res = requests.delete(f"{BASE_URL}/live-classes/sessions/{lc_id}", headers=ADMIN_HEADERS, timeout=20)
        assert del_res.status_code == 200, del_res.text
        lc_id = None

        sched_after_del = requests.get(f"{BASE_URL}/schedules/{sched_id}", headers=ADMIN_HEADERS, timeout=15)
        assert sched_after_del.status_code == 404, f"Expected linked schedule to be soft-deleted, got {sched_after_del.status_code}"
        sched_id = None
    finally:
        if lc_id:
            try:
                requests.delete(f"{BASE_URL}/live-classes/sessions/{lc_id}", headers=ADMIN_HEADERS, timeout=10)
            except Exception:
                pass
        if sched_id:
            try:
                requests.delete(f"{BASE_URL}/schedules/{sched_id}", headers=ADMIN_HEADERS, timeout=10)
            except Exception:
                pass


def test_calendar_meeting_auto_link_join_works_without_polluting_classes():
    cal_id = _get_first_calendar_id(ADMIN_HEADERS)
    unique_code = f"edu-{uuid.uuid4().hex[:4]}-{uuid.uuid4().hex[:4]}"
    title = f"E2E AutoLink Meeting {unique_code}"
    sched_id = None

    try:
        create_res = requests.post(
            f"{BASE_URL}/schedules",
            headers=ADMIN_HEADERS,
            json={
                "calendar_id": cal_id,
                "title": title,
                "description": "Calendar Meeting with Auto Link",
                "schedule_type": "Meeting",
                "category": "General",
                "color": "#2563EB",
                "priority": "normal",
                "start_time": time.strftime("%Y-%m-%dT14:00:00.000"),
                "end_time": time.strftime("%Y-%m-%dT15:00:00.000"),
                "is_all_day": False,
                "timezone": "Asia/Kolkata",
                "visibility": "shared",
                "virtual_meeting_provider": "edushamiit",
                "virtual_meeting_url": f"http://localhost:59553/meet/{unique_code}",
                "target_roles": ["teacher"],
                "target_class_sections": [],
                "target_user_ids": [],
            },
            timeout=20,
        )
        assert create_res.status_code == 200, create_res.text
        sched_id = (create_res.json().get("data") or {}).get("id")
        assert sched_id

        # Same-org user can join the Auto Link /meet/<unique_code>
        auth_res = requests.post(
            f"{BASE_URL}/live-classes/meetings/{unique_code}/authorize-join",
            headers=ADMIN_HEADERS,
            json={"start_if_host": True},
            timeout=20,
        )
        assert auth_res.status_code == 200, auth_res.text
        assert (auth_res.json().get("data") or {}).get("authorized") is True

        # Outsider is blocked (403)
        outsider_res = requests.post(
            f"{BASE_URL}/live-classes/meetings/{unique_code}/authorize-join",
            headers=OUTSIDER_HEADERS,
            json={"start_if_host": False},
            timeout=20,
        )
        assert outsider_res.status_code == 403

        # Meeting does NOT pollute My Classes grid
        list_res = requests.get(
            f"{BASE_URL}/live-classes/my-classes",
            headers=ADMIN_HEADERS,
            params={"date_filter": "all", "search": title, "page": 1, "page_size": 10},
            timeout=20,
        )
        assert list_res.status_code == 200
        items = (list_res.json().get("data") or {}).get("items") or []
        assert len(items) == 0, f"Calendar Meeting should not appear in My Classes grid: {items}"
    finally:
        if sched_id:
            try:
                requests.delete(f"{BASE_URL}/schedules/{sched_id}", headers=ADMIN_HEADERS, timeout=10)
            except Exception:
                pass



def test_assigned_people_participant_visibility_for_teacher():
    cal_id = _get_first_calendar_id(ADMIN_HEADERS)
    unique_suffix = uuid.uuid4().hex[:6]
    title = f"E2E Assigned Group Class {unique_suffix}"
    sched_id = None

    try:
        now_dt = time.strftime("%Y-%m-%dT12:00:00.000")
        end_dt = time.strftime("%Y-%m-%dT13:00:00.000")
        create_res = requests.post(
            f"{BASE_URL}/schedules",
            headers=ADMIN_HEADERS,
            json={
                "calendar_id": cal_id,
                "title": title,
                "description": "Assigned teacher visibility check",
                "schedule_type": "Class",
                "category": "General",
                "color": "#2563EB",
                "priority": "normal",
                "start_time": now_dt,
                "end_time": end_dt,
                "is_all_day": False,
                "timezone": "Asia/Kolkata",
                "visibility": "shared",
                "target_roles": [],
                "target_class_sections": [],
                "target_user_ids": [ASSIGNED_TEACHER_ID, ASSIGNED_STUDENT_ID],
            },
            timeout=20,
        )
        assert create_res.status_code == 200, create_res.text
        sched_id = (create_res.json().get("data") or {}).get("id")
        assert sched_id

        # Assigned teacher (part of Assign People group) MUST see the class in Live Class Management
        assigned_res = requests.get(
            f"{BASE_URL}/live-classes/my-classes",
            headers=ASSIGNED_TEACHER_HEADERS,
            params={"date_filter": "all", "search": title, "page": 1, "page_size": 10},
            timeout=20,
        )
        assert assigned_res.status_code == 200, assigned_res.text
        assigned_items = (assigned_res.json().get("data") or {}).get("items") or []
        matched = [it for it in assigned_items if it.get("schedule_id") == sched_id]
        assert len(matched) == 1, f"Assigned teacher should see class, got {assigned_items}"

        # Unassigned teacher MUST NOT see private/group-scoped class in their My Classes grid
        unassigned_res = requests.get(
            f"{BASE_URL}/live-classes/my-classes",
            headers=UNASSIGNED_TEACHER_HEADERS,
            params={"date_filter": "all", "search": title, "page": 1, "page_size": 10},
            timeout=20,
        )
        assert unassigned_res.status_code == 200, unassigned_res.text
        unassigned_items = (unassigned_res.json().get("data") or {}).get("items") or []
        assert len([it for it in unassigned_items if it.get("schedule_id") == sched_id]) == 0

        # Assigned student joins via the unique /meet/<room_code> (must get is_host=False)
        room_code = matched[0]["room_code"]
        lc_id = matched[0]["id"]
        auth_res = requests.post(
            f"{BASE_URL}/live-classes/meetings/{room_code}/authorize-join",
            headers=ASSIGNED_STUDENT_HEADERS,
            json={"start_if_host": False},
            timeout=20,
        )
        assert auth_res.status_code == 200, auth_res.text
        auth_data = auth_res.json().get("data") or {}
        assert auth_data.get("authorized") is True
        assert auth_data.get("is_host") is False, "Non-host student joining via link must NOT get is_host=True"

        # Host also joins
        host_auth = requests.post(
            f"{BASE_URL}/live-classes/meetings/{room_code}/authorize-join",
            headers=ADMIN_HEADERS,
            json={"start_if_host": True},
            timeout=20,
        )
        assert host_auth.status_code == 200, host_auth.text
        assert (host_auth.json().get("data") or {}).get("is_host") is True

        # Both participants MUST appear consistently in conduct session
        conduct_res = requests.get(
            f"{BASE_URL}/live-classes/sessions/{lc_id}/conduct",
            headers=ASSIGNED_STUDENT_HEADERS,
            timeout=20,
        )
        assert conduct_res.status_code == 200, conduct_res.text
        parts = ((conduct_res.json().get("data") or {}).get("participants")) or []
        part_ids = {p.get("id") or p.get("user_id") for p in parts}
        assert ADMIN_USER_ID in part_ids and ASSIGNED_STUDENT_ID in part_ids, f"Expected both users in participants: {parts}"

        # Chat sent by assigned student MUST persist and be readable by host
        chat_post = requests.post(
            f"{BASE_URL}/live-classes/{lc_id}/chat",
            headers=ASSIGNED_STUDENT_HEADERS,
            json={"message": "Hello from assigned student"},
            timeout=20,
        )
        assert chat_post.status_code == 200, chat_post.text
        chat_hist = requests.get(
            f"{BASE_URL}/live-classes/{lc_id}/chat",
            headers=ADMIN_HEADERS,
            timeout=20,
        )
        assert chat_hist.status_code == 200, chat_hist.text
        chats = (chat_hist.json().get("data") or {}).get("chats") or []
        assert any(c.get("text") == "Hello from assigned student" and c.get("sender_id") == ASSIGNED_STUDENT_ID for c in chats)
    finally:
        if sched_id:
            try:
                requests.delete(f"{BASE_URL}/schedules/{sched_id}", headers=ADMIN_HEADERS, timeout=10)
            except Exception:
                pass


def test_calendar_meeting_auto_link_join_works_without_polluting_classes():
    cal_id = _get_first_calendar_id(ADMIN_HEADERS)
    unique_code = f"edu-{uuid.uuid4().hex[:4]}-{uuid.uuid4().hex[:4]}"
    title = f"E2E AutoLink Meeting {unique_code}"
    sched_id = None

    try:
        create_res = requests.post(
            f"{BASE_URL}/schedules",
            headers=ADMIN_HEADERS,
            json={
                "calendar_id": cal_id,
                "title": title,
                "description": "Calendar Meeting with Auto Link",
                "schedule_type": "Meeting",
                "category": "General",
                "color": "#2563EB",
                "priority": "normal",
                "start_time": time.strftime("%Y-%m-%dT14:00:00.000"),
                "end_time": time.strftime("%Y-%m-%dT15:00:00.000"),
                "is_all_day": False,
                "timezone": "Asia/Kolkata",
                "visibility": "shared",
                "virtual_meeting_provider": "edushamiit",
                "virtual_meeting_url": f"http://localhost:59553/meet/{unique_code}",
                "target_roles": ["teacher"],
                "target_class_sections": [],
                "target_user_ids": [],
            },
            timeout=20,
        )
        assert create_res.status_code == 200, create_res.text
        sched_id = (create_res.json().get("data") or {}).get("id")
        assert sched_id

        # Same-org user can join the Auto Link /meet/<unique_code>
        auth_res = requests.post(
            f"{BASE_URL}/live-classes/meetings/{unique_code}/authorize-join",
            headers=ADMIN_HEADERS,
            json={"start_if_host": True},
            timeout=20,
        )
        assert auth_res.status_code == 200, auth_res.text
        assert (auth_res.json().get("data") or {}).get("authorized") is True

        # Outsider is blocked (403)
        outsider_res = requests.post(
            f"{BASE_URL}/live-classes/meetings/{unique_code}/authorize-join",
            headers=OUTSIDER_HEADERS,
            json={"start_if_host": False},
            timeout=20,
        )
        assert outsider_res.status_code == 403

        # Meeting does NOT pollute My Classes grid
        list_res = requests.get(
            f"{BASE_URL}/live-classes/my-classes",
            headers=ADMIN_HEADERS,
            params={"date_filter": "all", "search": title, "page": 1, "page_size": 10},
            timeout=20,
        )
        assert list_res.status_code == 200
        items = (list_res.json().get("data") or {}).get("items") or []
        assert len(items) == 0, f"Calendar Meeting should not appear in My Classes grid: {items}"
    finally:
        if sched_id:
            try:
                requests.delete(f"{BASE_URL}/schedules/{sched_id}", headers=ADMIN_HEADERS, timeout=10)
            except Exception:
                pass


