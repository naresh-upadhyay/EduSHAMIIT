"""
Comprehensive End-to-End Automated Test Suite & Edge-Case Verification
for EduSHAMIIT Leaderboard & XP Platform (Stored Procedures + Full CRUD + Security + Concurrency).
"""
import os
import sys
import uuid
import unittest

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

import psycopg2
from psycopg2.extras import RealDictCursor
from fastapi.testclient import TestClient

from app.main import app
from app.middleware.auth import get_current_user, require_institute_id
from app.services.xp_engine import award_xp_event

DATABASE_URL = os.environ.get(
    "DATABASE_URL",
    "postgresql://postgres:postgres@supabase-db:5432/postgres",
)


def db_exec(sql: str, params: tuple = (), fetch: bool = True):
    conn = psycopg2.connect(DATABASE_URL)
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(sql, params) if params else cur.execute(sql)
            res = [dict(r) for r in cur.fetchall()] if fetch else []
        conn.commit()
        return res
    finally:
        conn.close()


class LeaderboardXpE2ETests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.institute_a = str(uuid.uuid4())
        cls.institute_b = str(uuid.uuid4())
        cls.admin_a = str(uuid.uuid4())
        cls.teacher_a = str(uuid.uuid4())
        cls.staff_a = str(uuid.uuid4())
        cls.student_a1 = str(uuid.uuid4())
        cls.student_a2 = str(uuid.uuid4())
        cls.admin_b = str(uuid.uuid4())

        db_exec(
            """
            INSERT INTO public.institutes (id, name, owner_email, board, address)
            VALUES (%s::UUID, %s, %s, 'CBSE', 'North Campus'),
                   (%s::UUID, %s, %s, 'ICSE', 'South Campus');
            """,
            (
                cls.institute_a, f"XP Test Academy A {cls.institute_a[:6]}", f"adm_a_{cls.institute_a[:6]}@test.local",
                cls.institute_b, f"XP Test Academy B {cls.institute_b[:6]}", f"adm_b_{cls.institute_b[:6]}@test.local",
            ),
            fetch=False,
        )

        db_exec(
            """
            INSERT INTO public.profiles (id, user_id, institute_id, email, full_name, role, class, department, designation, xp_points)
            VALUES
                (%s::UUID, %s::UUID, %s::UUID, %s, 'Admin Alpha', 'admin', NULL, 'Administration', 'Director', 0),
                (%s::UUID, %s::UUID, %s::UUID, %s, 'Teacher Maya', 'teacher', 'Grade 10', 'Mathematics', 'Senior Teacher', 0),
                (%s::UUID, %s::UUID, %s::UUID, %s, 'Ops Ravi', 'library', NULL, 'Operations', 'Head Librarian', 0),
                (%s::UUID, %s::UUID, %s::UUID, %s, 'Student Aarav', 'student', '10A', NULL, NULL, 0),
                (%s::UUID, %s::UUID, %s::UUID, %s, 'Student Diya', 'student', '10A', NULL, NULL, 0),
                (%s::UUID, %s::UUID, %s::UUID, %s, 'Admin Beta', 'admin', NULL, 'Administration', 'Principal', 0);
            """,
            (
                cls.admin_a, cls.admin_a, cls.institute_a, f"adma_{cls.admin_a[:6]}@test.local",
                cls.teacher_a, cls.teacher_a, cls.institute_a, f"tcha_{cls.teacher_a[:6]}@test.local",
                cls.staff_a, cls.staff_a, cls.institute_a, f"stfa_{cls.staff_a[:6]}@test.local",
                cls.student_a1, cls.student_a1, cls.institute_a, f"s1_{cls.student_a1[:6]}@test.local",
                cls.student_a2, cls.student_a2, cls.institute_a, f"s2_{cls.student_a2[:6]}@test.local",
                cls.admin_b, cls.admin_b, cls.institute_b, f"admb_{cls.admin_b[:6]}@test.local",
            ),
            fetch=False,
        )

        db_exec(
            "INSERT INTO public.xp_module_settings (institute_id, xp_enabled, leaderboard_enabled, public_student_ranking, show_full_names_public) VALUES (%s::UUID, TRUE, TRUE, TRUE, TRUE) ON CONFLICT (institute_id) DO NOTHING;",
            (cls.institute_a,),
            fetch=False,
        )
        db_exec(
            """
            INSERT INTO public.xp_levels (institute_id, recipient_type_code, level_number, level_name, min_xp, max_xp, badge_icon)
            VALUES (%s::UUID, 'STUDENT', 1, 'Bronze', 0, 499, '🥉'),
                   (%s::UUID, 'STUDENT', 2, 'Silver', 500, 1499, '🥈'),
                   (%s::UUID, 'STUDENT', 3, 'Gold', 1500, 4999, '🥇')
            ON CONFLICT DO NOTHING;
            """,
            (cls.institute_a, cls.institute_a, cls.institute_a),
            fetch=False,
        )
        db_exec(
            """
            INSERT INTO public.xp_rules (institute_id, rule_code, activity_name, activity_category_code, recipient_type_code, xp_amount, max_per_day, is_active)
            VALUES (%s::UUID, 'TEST_DAILY_CAP_RULE', 'Daily Attendance Bonus', 'ATTENDANCE', 'STUDENT', 30, 50, TRUE)
            ON CONFLICT DO NOTHING;
            """,
            (cls.institute_a,),
            fetch=False,
        )

        cls.active_user = {"id": cls.admin_a, "role": "admin", "institute_id": cls.institute_a, "full_name": "Admin Alpha"}
        cls.active_institute = cls.institute_a

        async def _override_user():
            return cls.active_user

        async def _override_institute():
            return cls.active_institute

        app.dependency_overrides[get_current_user] = _override_user
        app.dependency_overrides[require_institute_id] = _override_institute
        cls.client = TestClient(app)

    @classmethod
    def tearDownClass(cls):
        app.dependency_overrides.clear()
        for table in (
            "xp_appeals", "xp_approval_records", "xp_reward_redemptions", "xp_rewards",
            "xp_goal_comments", "xp_goal_progress_updates", "xp_goal_assignments",
            "xp_goal_milestones", "xp_goal_key_results", "xp_goals",
            "xp_competition_submissions", "xp_competition_participants",
            "xp_competition_team_members", "xp_competition_teams", "xp_competitions",
            "xp_leaderboard_snapshots", "xp_transactions", "recipient_xp_wallets",
            "xp_rules", "xp_levels", "xp_module_settings",
            "student_achievements", "achievements", "notifications",
        ):
            try:
                db_exec(f"DELETE FROM public.{table} WHERE institute_id IN (%s::UUID, %s::UUID);", (cls.institute_a, cls.institute_b), fetch=False)
            except Exception:
                pass
        db_exec("DELETE FROM public.profiles WHERE id IN (%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::UUID) OR email LIKE '%%@test.local';",
                (cls.admin_a, cls.teacher_a, cls.staff_a, cls.student_a1, cls.student_a2, cls.admin_b), fetch=False)
        db_exec("DELETE FROM public.institutes WHERE id IN (%s::UUID, %s::UUID) OR name LIKE 'XP Test Academy %%';", (cls.institute_a, cls.institute_b), fetch=False)

    def _as_user(self, uid: str, role: str, institute_id: str, name: str):
        LeaderboardXpE2ETests.active_user = {"id": uid, "role": role, "institute_id": institute_id, "full_name": name}
        LeaderboardXpE2ETests.active_institute = institute_id

    # --- 1. Stored Procedure Architecture Audit + Universal Lookup Integration ---
    def test_01_stored_procs_and_lookup_integration(self):
        cnt = db_exec("SELECT COUNT(*)::INT AS c FROM information_schema.routines WHERE routine_schema = 'public' AND routine_name LIKE 'fn_xp_%';")[0]["c"]
        self.assertGreaterEqual(cnt, 60, "Expected >= 60 fn_xp_* PostgreSQL stored procedures")

        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        r = self.client.get("/api/v1/xp/filters/options")
        self.assertEqual(r.status_code, 200, r.text)
        lookups = r.json()["data"]["lookups"]
        for req_key in ("REWARD_CATEGORY", "COMPETITION_CATEGORY", "ACHIEVEMENT_CATEGORY", "GOAL_CATEGORY", "RECIPIENT_TYPE", "RANKING_PERIOD", "XP_ACTIVITY_CATEGORY", "FINANCIAL_YEAR"):
            self.assertGreater(len(lookups.get(req_key, [])), 0, f"Empty lookup {req_key}")
        self.assertNotIn("ACADEMIC_TERM", lookups, "Redundant ACADEMIC_TERM lookup key must not exist")

        # Verify roles returned as structured objects and all xp_levels icons are valid non-mojibake UTF-8
        roles = r.json()["data"].get("roles", [])
        self.assertGreater(len(roles), 0)
        self.assertIsInstance(roles[0], dict)
        self.assertIn("name", roles[0])
        bad_icons = db_exec("SELECT COUNT(*)::INT AS c FROM public.xp_levels WHERE badge_icon ~ '[\\x80-\\x9F]' OR badge_icon LIKE 'ðŸ%%';")[0]["c"]
        self.assertEqual(bad_icons, 0, "xp_levels still contains mojibake icons")

        seeded = db_exec("SELECT institute_id FROM public.lookup_keys WHERE key_code = 'COMPETITION_CATEGORY' AND deleted_at IS NULL LIMIT 1;")
        self._as_user(self.admin_a, "admin", str(seeded[0]["institute_id"]), "Seeded Admin")
        lu = self.client.get("/api/lookups/code/COMPETITION_CATEGORY")
        self.assertEqual(lu.status_code, 200)
        self.assertGreater(len(lu.json().get("values", [])), 0)

    # --- 2. XP Engine: Daily Cap, Idempotency, Approval, Negative Deduction Guard, Reversal, RBAC ---
    def test_02_xp_engine_caps_idempotency_approval_reversal_rbac(self):
        import asyncio
        loop = asyncio.new_event_loop()
        try:
            r1 = loop.run_until_complete(award_xp_event(
                institute_id=self.institute_a, recipient_id=self.student_a1, amount=30, source_type="attendance",
                source_id=str(uuid.uuid4()), description="Morning check-in", rule_code="TEST_DAILY_CAP_RULE", idempotency_key="cap:s1:1"
            ))
            self.assertEqual(r1["amount"], 30)
            rdup = loop.run_until_complete(award_xp_event(
                institute_id=self.institute_a, recipient_id=self.student_a1, amount=30, source_type="attendance",
                source_id=str(uuid.uuid4()), description="Dup check-in", rule_code="TEST_DAILY_CAP_RULE", idempotency_key="cap:s1:1"
            ))
            self.assertTrue(rdup.get("duplicate_prevented"))
            r2 = loop.run_until_complete(award_xp_event(
                institute_id=self.institute_a, recipient_id=self.student_a1, amount=30, source_type="attendance",
                source_id=str(uuid.uuid4()), description="Afternoon check-in", rule_code="TEST_DAILY_CAP_RULE", idempotency_key="cap:s1:2"
            ))
            self.assertEqual(r2["amount"], 20)
            r3 = loop.run_until_complete(award_xp_event(
                institute_id=self.institute_a, recipient_id=self.student_a1, amount=30, source_type="attendance",
                source_id=str(uuid.uuid4()), description="Evening cap hit", rule_code="TEST_DAILY_CAP_RULE", idempotency_key="cap:s1:3"
            ))
            self.assertTrue(r3.get("skipped"))
        finally:
            loop.close()

        # Student RBAC check: student cannot manually award XP
        self._as_user(self.student_a1, "student", self.institute_a, "Student Aarav")
        forbid = self.client.post("/api/v1/xp/award", json={"recipient_id": self.student_a1, "amount": 100, "description": "Self cheat"})
        self.assertEqual(forbid.status_code, 403)

        # Admin negative deduction greater than wallet fails cleanly
        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        neg = self.client.post("/api/v1/xp/award", json={"recipient_id": self.student_a1, "amount": -9999, "description": "Excess deduction"})
        self.assertEqual(neg.status_code, 400)

        # Approval workflow + Level up to Silver + Reversal back to Bronze
        pend = self.client.post("/api/v1/xp/award", json={"recipient_id": self.student_a1, "amount": 500, "category_code": "ACADEMIC", "description": "Olympiad First", "requires_approval": True})
        self.assertEqual(pend.status_code, 200)
        tx_id = pend.json()["data"]["transaction_id"]
        self.assertEqual(pend.json()["data"]["approval_status"], "PENDING")

        self.assertEqual(self.client.post(f"/api/v1/xp/transactions/{tx_id}/approve", json={}).status_code, 200)
        w = self.client.get(f"/api/v1/xp/rewards/wallet/{self.student_a1}").json()["data"]["wallet"]
        self.assertEqual(w["available_xp"], 550)
        self.assertEqual(w["current_level_name"], "Silver")

        # Reversing same tx twice must fail 400 on second call
        self.assertEqual(self.client.post("/api/v1/xp/reverse", json={"transaction_id": tx_id, "reason": "Audit reversal"}).status_code, 200)
        self.assertEqual(self.client.post("/api/v1/xp/reverse", json={"transaction_id": tx_id, "reason": "Double reverse"}).status_code, 400)

    # --- 3. Leaderboards Scoping, Snapshots & Privacy ---
    def test_03_leaderboards_scoping_snapshots_and_privacy(self):
        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        self.client.post("/api/v1/xp/award", json={"recipient_id": self.teacher_a, "amount": 250, "category_code": "LEADERSHIP", "description": "Mentoring"})
        self.client.post("/api/v1/xp/award", json={"recipient_id": self.staff_a, "amount": 320, "category_code": "OPERATIONAL_EXCELLENCE", "description": "Ops Award"})

        snap = self.client.post("/api/v1/xp/leaderboard/snapshots/capture?period_code=CURRENT_TERM")
        self.assertEqual(snap.status_code, 200)

        t_ids = {r["id"] for r in self.client.get("/api/v1/xp/leaderboard?recipient_type=TEACHER").json()["data"]["items"]}
        self.assertIn(self.teacher_a, t_ids)
        self.assertNotIn(self.staff_a, t_ids)

        s_ids = {r["id"] for r in self.client.get("/api/v1/xp/leaderboard?recipient_type=NON_TEACHING_STAFF").json()["data"]["items"]}
        self.assertIn(self.staff_a, s_ids)
        self.assertNotIn(self.teacher_a, s_ids)

        inst = self.client.get("/api/v1/xp/leaderboard?recipient_type=INSTITUTION").json()["data"]["items"]
        self.assertTrue(any("normalized_score" in r for r in inst))

        # Disable public_student_ranking
        self.client.put("/api/v1/xp/settings", json={"public_student_ranking": False})
        self._as_user(self.student_a1, "student", self.institute_a, "Student Aarav")
        priv = self.client.get("/api/v1/xp/leaderboard?recipient_type=STUDENT").json()["data"]["items"]
        self.assertEqual(len(priv), 1)
        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        self.client.put("/api/v1/xp/settings", json={"public_student_ranking": True})

    # --- 4. Competitions Full CRUD + Lifecycle + Leave/Rejoin + Finalize ---
    def test_04_competitions_full_crud_and_edge_cases(self):
        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        c = self.client.post("/api/v1/xp/competitions", json={"title": "Robotics Sprint", "category_code": "STEM_TECH", "recipient_type_code": "STUDENT", "max_xp": 400, "status": "DRAFT"})
        self.assertEqual(c.status_code, 200)
        comp_id = c.json()["data"]["id"]

        # Update Competition (PUT)
        upd = self.client.put(f"/api/v1/xp/competitions/{comp_id}", json={"title": "Robotics Sprint v2", "category_code": "STEM_TECH", "recipient_type_code": "STUDENT", "max_xp": 500})
        self.assertEqual(upd.status_code, 200)
        self.assertEqual(upd.json()["data"]["title"], "Robotics Sprint v2")

        # Cannot join DRAFT competition -> 400; invalid transition DRAFT -> COMPLETED -> 400
        self._as_user(self.student_a1, "student", self.institute_a, "Student Aarav")
        self.assertEqual(self.client.post(f"/api/v1/xp/competitions/{comp_id}/join", json={}).status_code, 400)
        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        self.assertEqual(self.client.post(f"/api/v1/xp/competitions/{comp_id}/transition", json={"target_status": "COMPLETED"}).status_code, 400)

        self.assertEqual(self.client.post(f"/api/v1/xp/competitions/{comp_id}/transition", json={"target_status": "ACTIVE"}).status_code, 200)
        self._as_user(self.student_a1, "student", self.institute_a, "Student Aarav")
        self.assertEqual(self.client.post(f"/api/v1/xp/competitions/{comp_id}/join", json={}).status_code, 200)
        self.assertEqual(self.client.post(f"/api/v1/xp/competitions/{comp_id}/leave").status_code, 200)
        self.assertEqual(self.client.post(f"/api/v1/xp/competitions/{comp_id}/join", json={}).status_code, 200)
        sub = self.client.post(f"/api/v1/xp/competitions/{comp_id}/submit", json={"title": "Bot Video", "notes": "Done"}).json()["data"]

        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        self.assertEqual(self.client.post(f"/api/v1/xp/competitions/{comp_id}/submissions/{sub['id']}/review", json={"decision": "APPROVED", "score_awarded": 95}).status_code, 200)
        fin1 = self.client.post(f"/api/v1/xp/competitions/{comp_id}/finalize-results").json()["data"]
        fin2 = self.client.post(f"/api/v1/xp/competitions/{comp_id}/finalize-results").json()["data"]
        self.assertEqual(fin1["finalized_count"], 1)
        self.assertEqual(fin2["finalized_count"], 0)

        # Delete Competition (DELETE) & verify 404
        self.assertEqual(self.client.delete(f"/api/v1/xp/competitions/{comp_id}").status_code, 200)
        self.assertEqual(self.client.get(f"/api/v1/xp/competitions/{comp_id}").status_code, 404)

    # --- 5. Goals & OKRs Full CRUD (Goal + Key Results + Milestones + Evidence Guard + ERP Sync) ---
    def test_05_goals_okr_full_crud_and_edge_cases(self):
        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        g = self.client.post("/api/v1/xp/goals", json={
            "title": "Math Mastery OKR", "recipient_type_code": "STUDENT", "owner_id": self.student_a2, "xp_reward": 200,
            "evidence_required": True, "assignee_ids": [self.student_a2],
            "key_results": [{"title": "Worksheets", "target_value": 10, "metric_source": "MANUAL", "weight": 1.0}],
        }).json()["data"]
        gid = g["id"]

        # Update Goal (PUT)
        self.assertEqual(self.client.put(f"/api/v1/xp/goals/{gid}", json={"title": "Math Mastery OKR Updated", "xp_reward": 250}).status_code, 200)

        # Add, Update, Delete Key Result
        kr = self.client.post(f"/api/v1/xp/goals/{gid}/key-results", json={"title": "Extra Quiz KR", "target_value": 5, "weight": 1.0}).json()["data"]
        self.assertEqual(self.client.put(f"/api/v1/xp/goals/{gid}/key-results/{kr['id']}", json={"title": "Extra Quiz KR v2", "target_value": 10, "current_value": 5}).status_code, 200)

        # Evidence required edge case: progress update without evidence must return 400
        self.assertEqual(self.client.post(f"/api/v1/xp/goals/{gid}/progress", json={"key_result_id": kr["id"], "new_value": 8}).status_code, 400)
        self.assertEqual(self.client.post(f"/api/v1/xp/goals/{gid}/progress", json={"key_result_id": kr["id"], "new_value": 10, "evidence_url": "/static/proof.pdf"}).status_code, 200)

        # Milestones CRUD
        ms = self.client.post(f"/api/v1/xp/goals/{gid}/milestones", json={"title": "Halfway", "target_pct": 50, "xp_reward": 40}).json()["data"]
        self.assertEqual(self.client.put(f"/api/v1/xp/goals/{gid}/milestones/{ms['id']}", json={"title": "Halfway Updated", "target_pct": 60, "xp_reward": 50}).status_code, 200)
        self.assertEqual(self.client.post(f"/api/v1/xp/goals/{gid}/milestones/{ms['id']}/approve").status_code, 200)

        # ERP Sync & Complete Goal
        self.assertEqual(self.client.post(f"/api/v1/xp/goals/{gid}/sync-erp").status_code, 200)
        self.assertEqual(self.client.post(f"/api/v1/xp/goals/{gid}/complete").status_code, 200)

        # Delete KR, Milestone & Goal
        self.assertEqual(self.client.delete(f"/api/v1/xp/goals/{gid}/key-results/{kr['id']}").status_code, 200)
        self.assertEqual(self.client.delete(f"/api/v1/xp/goals/{gid}/milestones/{ms['id']}").status_code, 200)
        self.assertEqual(self.client.delete(f"/api/v1/xp/goals/{gid}").status_code, 200)
        self.assertEqual(self.client.get(f"/api/v1/xp/goals/{gid}").status_code, 404)

    # --- 6. Achievements Full CRUD + Award + Revoke ---
    def test_06_achievements_full_crud(self):
        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        a = self.client.post("/api/v1/xp/achievements", json={"name": "Mentor Badge", "criteria": "Help peers", "xp_reward": 150, "recipient_type": "STUDENT"}).json()["data"]
        aid = a["id"]
        self.assertEqual(self.client.put(f"/api/v1/xp/achievements/{aid}", json={"name": "Mentor Star Pro", "xp_reward": 150, "recipient_type": "STUDENT"}).status_code, 200)

        b4 = self.client.get(f"/api/v1/xp/rewards/wallet/{self.student_a2}").json()["data"]["wallet"]["available_xp"]
        self.assertEqual(self.client.post(f"/api/v1/xp/achievements/{aid}/award", json={"recipient_id": self.student_a2}).status_code, 200)
        mid = self.client.get(f"/api/v1/xp/rewards/wallet/{self.student_a2}").json()["data"]["wallet"]["available_xp"]
        self.assertEqual(mid, b4 + 150)

        self.assertEqual(self.client.post(f"/api/v1/xp/achievements/{aid}/revoke", json={"recipient_id": self.student_a2, "reason": "Audit"}).status_code, 200)
        after = self.client.get(f"/api/v1/xp/rewards/wallet/{self.student_a2}").json()["data"]["wallet"]["available_xp"]
        self.assertEqual(after, b4)

        self.assertEqual(self.client.delete(f"/api/v1/xp/achievements/{aid}").status_code, 200)

    # --- 7. Rewards Full CRUD + Atomic Redeem + Cancel Refund + Rating ---
    def test_07_rewards_full_crud_atomicity_and_rating(self):
        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        rw = self.client.post("/api/v1/xp/rewards", json={"title": "Lab Kit", "xp_cost": 100, "stock_quantity": 2, "is_physical": True, "requires_approval": True}).json()["data"]
        rwid = rw["id"]
        self.assertEqual(self.client.put(f"/api/v1/xp/rewards/{rwid}", json={"title": "Lab Kit Pro", "xp_cost": 100, "stock_quantity": 2, "requires_approval": True}).status_code, 200)

        self._as_user(self.student_a2, "student", self.institute_a, "Student Diya")
        # Request exceeds stock -> 400
        self.assertEqual(self.client.post("/api/v1/xp/rewards/redeem", json={"reward_id": rwid, "quantity": 5}).status_code, 400)

        # Valid redeem 1 + cancel -> refunds XP & stock
        red1 = self.client.post("/api/v1/xp/rewards/redeem", json={"reward_id": rwid, "quantity": 1, "idempotency_key": "r_cancel_1"}).json()["data"]["redemption"]["id"]
        w_res = self.client.get(f"/api/v1/xp/rewards/wallet/{self.student_a2}").json()["data"]["wallet"]
        self.assertEqual(w_res["reserved_xp"], 100)
        self.assertEqual(self.client.post(f"/api/v1/xp/rewards/redemptions/{red1}/cancel").status_code, 200)
        w_ref = self.client.get(f"/api/v1/xp/rewards/wallet/{self.student_a2}").json()["data"]["wallet"]
        self.assertEqual(w_ref["reserved_xp"], 0)

        # Redeem 2 -> approve -> deliver -> rate 5 stars
        red2 = self.client.post("/api/v1/xp/rewards/redeem", json={"reward_id": rwid, "quantity": 1, "idempotency_key": "r_deliv_2"}).json()["data"]["redemption"]["id"]
        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        self.assertEqual(self.client.post(f"/api/v1/xp/rewards/redemptions/{red2}/approve", json={}).status_code, 200)
        self.assertEqual(self.client.post(f"/api/v1/xp/rewards/redemptions/{red2}/deliver", json={"delivery_reference": "COUNTER-2"}).status_code, 200)
        self._as_user(self.student_a2, "student", self.institute_a, "Student Diya")
        self.assertEqual(self.client.post(f"/api/v1/xp/rewards/redemptions/{red2}/rate", json={"rating": 5, "feedback": "Awesome"}).status_code, 200)

        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        self.assertEqual(self.client.delete(f"/api/v1/xp/rewards/{rwid}").status_code, 200)

    # --- 8. Rules, Levels, Appeals Full CRUD + Exports + Tenant Isolation ---
    def test_08_rules_levels_appeals_exports_and_isolation(self):
        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")
        rule = self.client.post("/api/v1/xp/rules", json={"rule_code": "EDGE_RULE_1", "activity_name": "Edge Rule", "xp_amount": 45}).json()["data"]
        self.assertEqual(self.client.put(f"/api/v1/xp/rules/{rule['id']}", json={"rule_code": "EDGE_RULE_1", "activity_name": "Edge Rule Edited", "xp_amount": 60, "is_active": False}).status_code, 200)
        self.assertEqual(self.client.delete(f"/api/v1/xp/rules/{rule['id']}").status_code, 200)

        lvl = self.client.post("/api/v1/xp/settings/levels", json={"recipient_type_code": "STUDENT", "level_number": 9, "level_name": "Legend", "min_xp": 20000}).json()["data"]
        self.assertEqual(self.client.delete(f"/api/v1/xp/settings/levels/{lvl['id']}").status_code, 200)

        # Verify Level progression rules & Tie handling settings apply live to Leaderboard rankings
        custom_lvl = self.client.post("/api/v1/xp/settings/levels", json={
            "recipient_type_code": "STUDENT", "level_number": 8, "level_name": "Star Scholar",
            "min_xp": 40, "badge_icon": "🌟", "badge_color": "#EC4899",
        }).json()["data"]
        lb_lvl = self.client.get("/api/v1/xp/leaderboard?recipient_type=STUDENT").json()["data"]["items"]
        a1_row = next((x for x in lb_lvl if x["id"] == self.student_a1), None)
        self.assertIsNotNone(a1_row)
        self.assertEqual(a1_row["level_name"], "Star Scholar")
        self.assertEqual(a1_row["level_icon"], "🌟")
        self.assertEqual(self.client.delete(f"/api/v1/xp/settings/levels/{custom_lvl['id']}").status_code, 200)

        # Tie handling check on equal-XP students
        self.client.post("/api/v1/xp/award", json={"recipient_id": self.student_a2, "amount": 50, "description": "Tie match"})
        self.client.put("/api/v1/xp/settings", json={"tie_handling": "COMPETITION_RANK"})
        comp_ranks = {x["id"]: x["rank"] for x in self.client.get("/api/v1/xp/leaderboard?recipient_type=STUDENT").json()["data"]["items"]}
        self.assertEqual(comp_ranks[self.student_a1], comp_ranks[self.student_a2])
        self.client.put("/api/v1/xp/settings", json={"tie_handling": "SEQUENTIAL"})
        seq_ranks = {x["id"]: x["rank"] for x in self.client.get("/api/v1/xp/leaderboard?recipient_type=STUDENT").json()["data"]["items"]}
        self.assertNotEqual(seq_ranks[self.student_a1], seq_ranks[self.student_a2])
        self.client.put("/api/v1/xp/settings", json={"tie_handling": "COMPETITION_RANK"})

        ap = self.client.post("/api/v1/xp/appeals", json={"entity_type": "XP_TRANSACTION", "entity_id": str(uuid.uuid4()), "reason": "Missing bonus points"}).json()["data"]
        self.assertEqual(self.client.post(f"/api/v1/xp/appeals/{ap['id']}/resolve", json={"decision": "APPROVED", "resolution_notes": "Credited"}).status_code, 200)
        self.assertEqual(self.client.delete(f"/api/v1/xp/appeals/{ap['id']}").status_code, 200)

        self.assertEqual(self.client.get("/api/v1/xp/analytics/summary").status_code, 200)
        self.assertEqual(self.client.get("/api/v1/xp/analytics/export?format=csv&recipient_type=STUDENT").status_code, 200)
        self.assertTrue(self.client.get("/api/v1/xp/analytics/export?format=xlsx&recipient_type=STUDENT").content.startswith(b"PK"))
        self.assertTrue(self.client.get("/api/v1/xp/analytics/export?format=pdf&recipient_type=STUDENT").content.startswith(b"%PDF"))

        # Multi-tenant isolation
        g_a = self.client.post("/api/v1/xp/goals", json={"title": "Tenant A Private Goal"}).json()["data"]["id"]
        self._as_user(self.admin_b, "admin", self.institute_b, "Admin Beta")
        self.assertEqual(self.client.get(f"/api/v1/xp/goals/{g_a}").status_code, 404)
        self.assertEqual(self.client.delete(f"/api/v1/xp/goals/{g_a}").status_code, 404)

    # --- 9. Local Image/Document Evidence Upload & Static Retrieval ---
    def test_09_evidence_upload_and_retrieval(self):
        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")

        # Empty upload must reject with 400
        bad = self.client.post("/api/v1/xp/evidence/upload", files={"file": ("empty.png", b"", "image/png")})
        self.assertEqual(bad.status_code, 400)

        # Valid PNG header bytes upload -> records DB document + serves binary via /evidence/file/
        png_bytes = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15c4"
        up = self.client.post(
            "/api/v1/xp/evidence/upload",
            files={"file": ("proof_photo.png", png_bytes, "image/png")},
        )
        self.assertEqual(up.status_code, 200, up.text)
        data = up.json()["data"]
        self.assertIsNotNone(data.get("document_id"))
        self.assertTrue(data["file_url"].startswith("/api/v1/xp/evidence/file/"))
        self.assertEqual(data["file_name"], "proof_photo.png")

        # Retrieve uploaded evidence image
        fetched = self.client.get(data["file_url"])
        self.assertEqual(fetched.status_code, 200)
        self.assertEqual(fetched.content, png_bytes)
        self.assertIn("image/png", fetched.headers.get("content-type", ""))

    # --- 10. DB-Wide Column Sorting & Dynamic Page Size Across All Listing Grids ---
    def test_10_db_sorting_and_pagination_across_grids(self):
        self._as_user(self.admin_a, "admin", self.institute_a, "Admin Alpha")

        # Leaderboard global sorting (by name ASC vs DESC, total_xp ASC) + custom page_size=1
        lb_asc = self.client.get("/api/v1/xp/leaderboard?recipient_type=STUDENT&sort_by=name&sort_order=ASC&page=1&page_size=1")
        self.assertEqual(lb_asc.status_code, 200, lb_asc.text)
        d_asc = lb_asc.json()["data"]
        self.assertEqual(d_asc["page_size"], 1)
        self.assertEqual(len(d_asc["items"]), 1)
        lb_desc = self.client.get("/api/v1/xp/leaderboard?recipient_type=STUDENT&sort_by=name&sort_order=DESC&page=1&page_size=1")
        self.assertEqual(lb_desc.status_code, 200, lb_desc.text)
        d_desc = lb_desc.json()["data"]
        if d_asc["total_records"] > 1:
            self.assertGreaterEqual(d_desc["items"][0]["full_name"].lower(), d_asc["items"][0]["full_name"].lower())

        # Competitions sorting & page_size
        comp_res = self.client.get("/api/v1/xp/competitions?sort_by=title&sort_order=ASC&page=1&page_size=10")
        self.assertEqual(comp_res.status_code, 200, comp_res.text)
        self.assertIn("total_records", comp_res.json()["data"])

        # Goals sorting & page_size
        goal_res = self.client.get("/api/v1/xp/goals?sort_by=progress&sort_order=DESC&page=1&page_size=10")
        self.assertEqual(goal_res.status_code, 200, goal_res.text)
        self.assertIn("total_records", goal_res.json()["data"])

        # Achievements sorting & page_size
        ach_res = self.client.get("/api/v1/xp/achievements?sort_by=xp_reward&sort_order=DESC&page=1&page_size=10")
        self.assertEqual(ach_res.status_code, 200, ach_res.text)
        self.assertIn("total_records", ach_res.json()["data"])

        # Rewards sorting & page_size
        rew_res = self.client.get("/api/v1/xp/rewards?sort_by=xp_cost&sort_order=ASC&page=1&page_size=10")
        self.assertEqual(rew_res.status_code, 200, rew_res.text)
        self.assertIn("total_records", rew_res.json()["data"])

        # Financial Year SSOT filtering across overview, leaderboard, competitions, goals & analytics
        ov_cur = self.client.get("/api/v1/xp/overview?academic_year=2026-27")
        self.assertEqual(ov_cur.status_code, 200, ov_cur.text)
        ov_past = self.client.get("/api/v1/xp/overview?academic_year=FY_2025_26")
        self.assertEqual(ov_past.status_code, 200, ov_past.text)
        self.assertEqual(ov_past.json()["data"]["kpis"]["total_xp_issued"], 0)
        self.assertEqual(self.client.get("/api/v1/xp/leaderboard?recipient_type=STUDENT&financial_year=FY_2026_27").status_code, 200)
        self.assertEqual(self.client.get("/api/v1/xp/competitions?financial_year=2025-26").json()["data"]["total_records"], 0)
        self.assertEqual(self.client.get("/api/v1/xp/goals?financial_year=2025-26").json()["data"]["total_records"], 0)
        self.assertEqual(self.client.get("/api/v1/xp/analytics/summary?financial_year=2025-26").status_code, 200)


if __name__ == "__main__":
    unittest.main(verbosity=2)
