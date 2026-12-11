"""
End-to-End Integration & Lifecycle Test Suite for Results & Assessment Platform.
Covers Scenarios A-E, Exams/Work Assignment Sync, CSV Import Validation,
Centralized Calculation Engine, Moderation Maker-Checker, Idempotent Publication,
Revaluation + Fee Invoice + Result Versioning, Remedial/Improvement, All 12 Settings Sub-tabs,
Audit Logs, PDF Report Card, XLSX Exports, and Student/Parent Isolation.
"""
from __future__ import annotations

import json
import os
import unittest
import uuid
from fastapi.testclient import TestClient

os.environ["TESTING"] = "1"

from app.main import app
from app.middleware.auth import get_current_user, require_institute_id
from app.services.xp_engine import get_db_conn

INSTITUTE_ID = "11111111-1111-1111-1111-111111111111"
ADMIN_ID = "cdfdbae0-b7f9-4a38-b5c7-bb42ddc9b45e"
STUDENT_ID = "00000000-0000-0000-0000-000000000001"
PARENT_ID = "30000000-0000-0000-0000-000000000001"

CURRENT_USER: dict = {
    "id": ADMIN_ID,
    "institute_id": INSTITUTE_ID,
    "role": "admin",
    "full_name": "System Admin",
}


async def _override_user():
    return dict(CURRENT_USER)


async def _override_institute():
    return INSTITUTE_ID


class TestResultsAssessmentE2E(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        app.dependency_overrides[get_current_user] = _override_user
        app.dependency_overrides[require_institute_id] = _override_institute
        cls.client = TestClient(app)
        # Ensure clean teacher profile ID in DB for maker-checker test
        conn = get_db_conn()
        try:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT id, full_name FROM public.profiles WHERE institute_id = %s::UUID AND role = 'teacher' LIMIT 1",
                    (INSTITUTE_ID,),
                )
                row = cur.fetchone()
                cls.teacher_id = str(row[0]) if row else ADMIN_ID
        finally:
            conn.close()

    @classmethod
    def tearDownClass(cls):
        app.dependency_overrides.clear()

    def _set_role(self, user_id: str, role: str, name: str):
        CURRENT_USER["id"] = user_id
        CURRENT_USER["role"] = role
        CURRENT_USER["full_name"] = name

    def test_01_filters_and_erp_bridge(self):
        self._set_role(ADMIN_ID, "admin", "System Admin")
        res = self.client.get("/api/v1/results-assessment/filters/options")
        self.assertEqual(res.status_code, 200)
        data = res.json()["data"]
        self.assertTrue(len(data["financial_years"]) >= 1)
        self.assertTrue(len(data["terms"]) >= 1)
        self.assertTrue(len(data["assessment_types"]) >= 8)
        self.assertTrue(len(data["grading_schemes"]) >= 1)
        self.assertTrue(len(data["roles"]) >= 1)
        self.assertGreater(len(data.get("subject_offerings", [])), 0)

        # Verify both EXAM & WORK_ASSIGNMENT records appear in Evaluation Registry
        ex_res = self.client.get("/api/v1/results-assessment/assessments?assessment_source=EXAM&page_size=5")
        self.assertEqual(ex_res.status_code, 200)
        self.assertGreater(ex_res.json()["data"]["total_count"], 0)

        wk_res = self.client.get("/api/v1/results-assessment/assessments?assessment_source=WORK_ASSIGNMENT&page_size=5")
        self.assertEqual(wk_res.status_code, 200)
        self.assertGreater(wk_res.json()["data"]["total_count"], 0)

    def test_02_lifecycle_create_marks_moderation_maker_checker_publish(self):
        self._set_role(ADMIN_ID, "admin", "System Admin")
        # 1. Create Assessment
        create_res = self.client.post(
            "/api/v1/results-assessment/assessments",
            json={
                "title": f"E2E Physics Practical {uuid.uuid4().hex[:6]}",
                "assessment_type_code": "PRACTICAL",
                "academic_year": "2026-27",
                "term_code": "ALL",
                "class_name": "Class 10",
                "section_name": "All",
                "subject_name": "Science",
                "max_marks": 50,
                "passing_marks": 20,
                "weightage_pct": 15,
                "assigned_evaluator_id": self.teacher_id,
            },
        )
        self.assertEqual(create_res.status_code, 200, create_res.text)
        ass_id = create_res.json()["data"]["id"]

        # 2. Load Roster + Save Draft Marks + Absent non-zero test
        marks_get = self.client.get(f"/api/v1/results-assessment/marks/{ass_id}?page=1&page_size=10")
        self.assertEqual(marks_get.status_code, 200)
        roster = marks_get.json()["data"]["items"]
        self.assertGreater(len(roster), 0)

        # Save valid marks for Student 1 & Absent for Student 2 if present
        entries = [
            {"student_id": STUDENT_ID, "attendance_status": "PRESENT", "obtained_marks": 44, "grace_marks": 2, "remarks": "Strong lab skills"}
        ]
        if len(roster) > 1 and roster[1]["student_id"] != STUDENT_ID:
            entries.append({"student_id": roster[1]["student_id"], "attendance_status": "ABSENT", "remarks": "Medical absence"})

        save_res = self.client.put(
            f"/api/v1/results-assessment/marks/{ass_id}",
            json={"entries": entries, "submit_mode": True, "reason": "E2E submission"},
        )
        self.assertEqual(save_res.status_code, 200, save_res.text)

        # Verify invalid over-max marks rejected cleanly with 400
        bad_save = self.client.put(
            f"/api/v1/results-assessment/marks/{ass_id}",
            json={"entries": [{"student_id": STUDENT_ID, "attendance_status": "PRESENT", "obtained_marks": 99}], "submit_mode": False},
        )
        self.assertEqual(bad_save.status_code, 400)

        # 3. Maker-Checker: Assigned teacher cannot self-approve
        self._set_role(self.teacher_id, "teacher", "Teacher")
        self_mod = self.client.post(
            "/api/v1/results-assessment/moderation/action",
            json={"assessment_ids": [ass_id], "action": "APPROVE", "remarks": "Self approve attempt"},
        )
        self.assertEqual(self_mod.status_code, 403)

        # 4. Return without remarks blocked
        self._set_role(ADMIN_ID, "admin", "System Admin")
        bad_ret = self.client.post(
            "/api/v1/results-assessment/moderation/action",
            json={"assessment_ids": [ass_id], "action": "RETURN", "remarks": ""},
        )
        self.assertEqual(bad_ret.status_code, 400)

        # 5. Approve moderation -> Locks marks
        mod_ok = self.client.post(
            "/api/v1/results-assessment/moderation/action",
            json={"assessment_ids": [ass_id], "action": "FINALIZE", "remarks": "Verified & Approved"},
        )
        self.assertEqual(mod_ok.status_code, 200, mod_ok.text)

        # Verify CSV import invalid range error reporting after unlocking via REOPEN
        self.client.post(
            "/api/v1/results-assessment/moderation/action",
            json={"assessment_ids": [ass_id], "action": "REOPEN", "remarks": "Audit import check"},
        )
        csv_body = "student_id,attendance_status,obtained_marks,grace_marks,remarks\n" f"{STUDENT_ID},PRESENT,46,0,Rechecked\nUNKNOWN-999,PRESENT,20,0,BadRow\n"
        imp_res = self.client.post(
            f"/api/v1/results-assessment/marks/{ass_id}/import",
            files={"file": ("marks.csv", csv_body.encode("utf-8"), "text/csv")},
        )
        self.assertEqual(imp_res.status_code, 200, imp_res.text)
        self.assertEqual(imp_res.json()["data"]["imported_count"], 1)
        self.assertEqual(imp_res.json()["data"]["error_count"], 1)

        # Re-approve & Validate Publication
        self.client.post(
            "/api/v1/results-assessment/moderation/action",
            json={"assessment_ids": [ass_id], "action": "FINALIZE", "remarks": "Re-approved"},
        )

        # Cleanup synthetic assessment at end after testing result calculation
        calc_res = self.client.post(
            "/api/v1/results-assessment/results/calculate",
            json={"academic_year": "2026-27", "term_code": "ALL", "class_name": "Class 10"},
        )
        self.assertEqual(calc_res.status_code, 200)

        val_res = self.client.get("/api/v1/results-assessment/publications/validate?academic_year=2026-27&term_code=ALL")
        self.assertEqual(val_res.status_code, 200)
        self.assertTrue(val_res.json()["data"]["can_publish"])

        idem = f"e2e-pub-{uuid.uuid4().hex[:8]}"
        pub1 = self.client.post(
            "/api/v1/results-assessment/publications/publish",
            json={"academic_year": "2026-27", "term_code": "ALL", "idempotency_key": idem},
        )
        self.assertEqual(pub1.status_code, 200, pub1.text)
        pub2 = self.client.post(
            "/api/v1/results-assessment/publications/publish",
            json={"academic_year": "2026-27", "term_code": "ALL", "idempotency_key": idem},
        )
        self.assertEqual(pub2.status_code, 200)
        self.assertTrue(pub2.json()["data"].get("idempotent_replay"))

        # Archive temporary E2E assessment
        self.client.delete(f"/api/v1/results-assessment/assessments/{ass_id}?archive_only=true")

    def test_03_gradebook_results_pdf_revaluation_and_portal(self):
        self._set_role(ADMIN_ID, "admin", "System Admin")
        gb = self.client.get("/api/v1/results-assessment/gradebook?academic_year=2026-27&term_code=ALL&class_name=Class%2010")
        self.assertEqual(gb.status_code, 200)
        self.assertIn("columns", gb.json()["data"])

        res_list = self.client.get("/api/v1/results-assessment/results?academic_year=2026-27&term_code=ALL")
        self.assertEqual(res_list.status_code, 200)
        items = res_list.json()["data"]["items"]
        self.assertGreater(len(items), 0)
        res_id = items[0]["id"]
        target_student = items[0]["student_id"]
        subjects = items[0].get("subject_breakdown") or [{"subject_name": "Mathematics", "obtained_marks": 70, "max_marks": 100}]
        sub_name = subjects[0]["subject_name"]

        # Test Report Card PDF generation
        pdf_res = self.client.get(f"/api/v1/results-assessment/results/{res_id}/report-card.pdf")
        self.assertEqual(pdf_res.status_code, 200)
        self.assertEqual(pdf_res.headers.get("content-type"), "application/pdf")
        self.assertTrue(pdf_res.content.startswith(b"%PDF"))

        # Test Excel Export
        xlsx_res = self.client.get("/api/v1/results-assessment/results-export/xlsx")
        self.assertEqual(xlsx_res.status_code, 200)
        self.assertGreater(len(xlsx_res.content), 500)

        # Test Revaluation Submit -> Creates Fee Invoice -> Approve -> Preserves Result Version History
        rv_sub = self.client.post(
            "/api/v1/results-assessment/revaluation",
            json={
                "student_id": target_student,
                "result_id": res_id,
                "subject_name": sub_name,
                "request_type": "REVALUATION",
                "original_marks": float(subjects[0].get("obtained_marks") or 50),
                "max_marks": float(subjects[0].get("max_marks") or 100),
                "reason": "E2E totalling verification",
                "waive_fee": False,
            },
        )
        self.assertEqual(rv_sub.status_code, 200, rv_sub.text)
        rv_id = rv_sub.json()["data"]["id"]
        self.assertIsNotNone(rv_sub.json()["data"].get("fee_invoice_id"))

        rv_app = self.client.post(
            f"/api/v1/results-assessment/revaluation/{rv_id}/action",
            json={
                "action": "APPROVE",
                "revised_marks": min(float(subjects[0].get("max_marks") or 100), float(subjects[0].get("obtained_marks") or 50) + 4),
                "reviewer_remarks": "Verified 4 unmarked marks",
            },
        )
        self.assertEqual(rv_app.status_code, 200, rv_app.text)

        detail_after = self.client.get(f"/api/v1/results-assessment/results/{res_id}")
        self.assertEqual(detail_after.status_code, 200)
        self.assertGreaterEqual(len(detail_after.json()["data"]["versions"]), 2)

        # Student & Parent Portal Verification
        self._set_role(STUDENT_ID, "student", "Aarav Sharma")
        # Student cannot publish results
        forb = self.client.post("/api/v1/results-assessment/publications/publish", json={"academic_year": "2026-27", "term_code": "ALL"})
        self.assertEqual(forb.status_code, 403)

        stu_portal = self.client.get("/api/v1/results-assessment/portal/overview")
        self.assertEqual(stu_portal.status_code, 200)
        for pr in stu_portal.json()["data"].get("published_results", []):
            self.assertTrue(pr["is_published"])

        # Parent cannot access arbitrary unlinked student
        self._set_role(PARENT_ID, "parent", "Rajesh Sharma")
        unauth_ward = self.client.get(f"/api/v1/results-assessment/portal/overview?student_id={uuid.uuid4()}")
        self.assertEqual(unauth_ward.status_code, 403)

    def test_04_analytics_remedial_settings_and_audit(self):
        self._set_role(ADMIN_ID, "admin", "System Admin")
        an = self.client.get("/api/v1/results-assessment/analytics/insights")
        self.assertEqual(an.status_code, 200)
        self.assertIn("subject_analysis", an.json()["data"])

        # Verify strict filter consistency across analytics, moderation pagination, publication batches, and revaluation
        an_c5 = self.client.get("/api/v1/results-assessment/analytics/insights?academic_year=2026-27&term_code=ALL&class_name=Class%205&section_name=5-A")
        self.assertEqual(an_c5.status_code, 200)
        an_c5_d = an_c5.json()["data"]
        if an_c5_d["kpis"]["total_students"] == 0:
            self.assertEqual(an_c5_d["term_trend"], [])
            self.assertEqual(an_c5_d["class_comparison"], [])

        mod = self.client.get("/api/v1/results-assessment/moderation/queue?academic_year=2026-27&term_code=ALL&class_name=Class%205&section_name=5-A&page=1&page_size=5")
        self.assertEqual(mod.status_code, 200)
        mod_d = mod.json()["data"]
        self.assertEqual(mod_d["page_size"], 5)
        self.assertEqual(mod_d["total_count"], mod_d["kpis"]["total_assessments"])

        rev_c5 = self.client.get("/api/v1/results-assessment/revaluation?academic_year=2026-27&term_code=ALL&class_name=Class%205&section_name=5-A&page=1&page_size=5")
        self.assertEqual(rev_c5.status_code, 200)
        rev_d = rev_c5.json()["data"]
        self.assertEqual(rev_d["total_count"], rev_d["kpis"]["total_requests"])

        pub_b = self.client.get("/api/v1/results-assessment/publications/batches?academic_year=2026-27&page=1&page_size=5")
        self.assertEqual(pub_b.status_code, 200)
        self.assertEqual(pub_b.json()["data"]["page_size"], 5)

        rem = self.client.get("/api/v1/results-assessment/remedial")
        self.assertEqual(rem.status_code, 200)
        self.assertGreater(len(rem.json()["data"]["programs"]), 0)

        ident = self.client.post("/api/v1/results-assessment/remedial/identify-at-risk?threshold=70")
        self.assertEqual(ident.status_code, 200)

        # Settings endpoints checks
        for path in [
            "/api/v1/results-assessment/settings/weightage-rules",
            "/api/v1/results-assessment/settings/grading-schemes",
            "/api/v1/results-assessment/settings/report-templates",
            "/api/v1/results-assessment/settings/notification-rules",
            "/api/v1/results-assessment/settings/role-scopes",
            "/api/v1/results-assessment/settings/audit-logs",
        ]:
            r = self.client.get(path)
            self.assertEqual(r.status_code, 200, f"Failed GET {path}: {r.text}")

    def test_05_rich_settings_crud_and_bulk_workflows(self):
        self._set_role(ADMIN_ID, "admin", "System Admin")

        # 1. Settings sections save & round-trip via filters/options (including notification/access keys)
        sections = {
            "general": {"module_enabled": True, "decimal_places": 2, "absent_code": "AB", "best_of_attempts": 2},
            "result_publication": {"allow_scheduled_publication": True, "rc_show_qr": True},
            "moderation": {"auto_moderation_threshold_pct": 5, "approval_sla_hours": 48, "prevent_self_approval": True},
            "revaluation": {"revaluation_fee": 500, "window_end_days": 15, "eligible_for": "ALL_PUBLISHED"},
            "remedial": {"at_risk_threshold_pct": 40, "score_policy": "BEST_OF_ATTEMPTS"},
            "notifications": {"enable_app": True, "enable_email": True, "quiet_hours_enabled": True},
            "access": {"enforce_rbac_strictly": True, "enforce_maker_checker": True},
            "audit": {"capture_mark_edits": True, "capture_exports": True},
        }
        for sec, payload in sections.items():
            put_res = self.client.put(f"/api/v1/results-assessment/settings/{sec}", json=payload)
            self.assertEqual(put_res.status_code, 200, f"PUT settings/{sec} failed: {put_res.text}")

        fo = self.client.get("/api/v1/results-assessment/filters/options")
        self.assertEqual(fo.status_code, 200)
        fo_settings = fo.json()["data"]["settings"]
        self.assertEqual(fo_settings["general"]["absent_code"], "AB")
        self.assertTrue(fo_settings["notifications"]["quiet_hours_enabled"])
        self.assertTrue(fo_settings["access"]["enforce_rbac_strictly"])

        # Student must be blocked from mutating settings
        self._set_role(STUDENT_ID, "student", "Aarav Sharma")
        forb_set = self.client.put("/api/v1/results-assessment/settings/general", json={"module_enabled": False})
        self.assertEqual(forb_set.status_code, 403)
        self._set_role(ADMIN_ID, "admin", "System Admin")

        # 2. Assessment Types Full CRUD (including rule booleans in fn_ra_get_filter_options)
        uid_sfx = uuid.uuid4().hex[:5].upper()
        at_create = self.client.post(
            "/api/v1/results-assessment/settings/assessment-types",
            json={
                "type_name": f"E2E Oral Viva {uid_sfx}",
                "type_code": f"E2E_VIVA_{uid_sfx}",
                "category": "Practical",
                "default_weightage": 15,
                "marks_entry_mode": "NUMERICAL",
                "calculation_mode": "BEST_OF",
                "allow_revaluation": True,
                "require_moderation": True,
                "status": "Active",
            },
        )
        self.assertEqual(at_create.status_code, 200, at_create.text)
        at_id = at_create.json()["data"]["id"]

        fo2 = self.client.get("/api/v1/results-assessment/filters/options").json()["data"]["assessment_types"]
        matched_at = [x for x in fo2 if x["id"] == at_id]
        self.assertEqual(len(matched_at), 1)
        self.assertEqual(matched_at[0]["calculation_mode"], "BEST_OF")
        self.assertTrue(matched_at[0]["allow_revaluation"])

        self.assertEqual(self.client.delete(f"/api/v1/results-assessment/settings/assessment-types/{at_id}").status_code, 200)

        # 3. Weightage Rules CRUD
        wr = self.client.post(
            "/api/v1/results-assessment/settings/weightage-rules",
            json={
                "academic_year": "2026-27",
                "assessment_type_code": "UNIT_TEST",
                "assessment_label": f"E2E Quiz {uid_sfx}",
                "weightage_pct": 10,
                "max_marks": 50,
                "min_passing_pct": 40,
                "grace_marks_cap": 3,
                "missing_policy": "EXCLUDE_EXEMPTED",
                "is_included": False,
            },
        )
        self.assertEqual(wr.status_code, 200, wr.text)
        wr_id = wr.json()["data"]["id"]
        self.assertEqual(self.client.delete(f"/api/v1/results-assessment/settings/weightage-rules/{wr_id}").status_code, 200)

        # 4. Grading Scheme + Grade Scale Tiers CRUD
        gs = self.client.post(
            "/api/v1/results-assessment/settings/grading-schemes",
            json={
                "name": f"E2E Custom Scale {uid_sfx}",
                "grade_type": "Letter Grade",
                "default_pass_percentage": 45,
                "is_default": False,
                "rules_json": {"calculate_from_pct": True, "show_grade_points": True},
                "promotion_rules_json": {"fail_if_any_subject_fails": True},
                "details": [
                    {"grade": "S", "min_percentage": 85, "max_percentage": 100, "grade_point": 10, "remarks": "Super", "is_passing": True},
                    {"grade": "P", "min_percentage": 45, "max_percentage": 84.9, "grade_point": 7, "remarks": "Pass", "is_passing": True},
                    {"grade": "F", "min_percentage": 0, "max_percentage": 44.9, "grade_point": 0, "remarks": "Fail", "is_passing": False},
                ],
            },
        )
        self.assertEqual(gs.status_code, 200, gs.text)
        gs_id = gs.json()["data"]["scheme_id"]
        self.assertEqual(self.client.delete(f"/api/v1/results-assessment/settings/grading-schemes/{gs_id}").status_code, 200)

        # 5. Remedial Program CRUD + Delete
        rp = self.client.post(
            "/api/v1/results-assessment/remedial/programs",
            json={"program_type": "REMEDIAL", "title": f"E2E Math Booster {uid_sfx}", "purpose": "Close gaps", "duration_weeks": 4, "sessions_per_week": 2},
        )
        self.assertEqual(rp.status_code, 200, rp.text)
        rp_id = rp.json()["data"]["id"]
        self.assertEqual(self.client.delete(f"/api/v1/results-assessment/remedial/programs/{rp_id}").status_code, 200)

        # 6. Report Template & Notification Rule CRUD + Delete
        rt = self.client.post(
            "/api/v1/results-assessment/settings/report-templates",
            json={"template_name": f"E2E Card {uid_sfx}", "report_type": "Report Card", "format": "PDF", "paper_size": "A4", "content_options": {"include_qr": True}},
        )
        self.assertEqual(rt.status_code, 200)
        self.assertEqual(self.client.delete(f"/api/v1/results-assessment/settings/report-templates/{rt.json()['data']['id']}").status_code, 200)

        nr = self.client.post(
            "/api/v1/results-assessment/settings/notification-rules",
            json={"event_trigger": f"E2E_EVT_{uid_sfx}", "category": "Publication", "template_name": "E2E Alert", "channels": ["EMAIL", "APP"], "recipient_groups": ["STUDENT"]},
        )
        self.assertEqual(nr.status_code, 200)
        self.assertEqual(self.client.delete(f"/api/v1/results-assessment/settings/notification-rules/{nr.json()['data']['id']}").status_code, 200)

        # 7. Bulk Revaluation edge case (empty list) & Audit Log category/status filters
        bulk_empty = self.client.post("/api/v1/results-assessment/revaluation/bulk-action", json={"request_ids": [], "action": "UNDER_REVIEW"})
        self.assertEqual(bulk_empty.status_code, 200)
        self.assertEqual(bulk_empty.json()["data"]["updated_count"], 0)

        aud_filtered = self.client.get("/api/v1/results-assessment/settings/audit-logs?category=Settings&status=Success&page=1&page_size=5")
        self.assertEqual(aud_filtered.status_code, 200)
        self.assertGreater(len(aud_filtered.json()["data"]["items"]), 0)

    def test_07_applies_to_scope_and_exam_deep_link(self):
        self._set_role(ADMIN_ID, "admin", "System Admin")
        fo = self.client.get("/api/v1/results-assessment/filters/options").json()["data"]
        types_by_code = {t["type_code"]: t for t in fo.get("assessment_types", [])}
        self.assertIn("PRACTICAL", types_by_code)
        self.assertIn("ASSIGNMENT", types_by_code)
        self.assertIn("CLASSWORK", types_by_code)
        self.assertEqual(types_by_code["ASSIGNMENT"].get("applies_to"), "WORK_ASSIGNMENT")
        self.assertEqual(types_by_code["CLASSWORK"].get("applies_to"), "WORK_ASSIGNMENT")
        self.assertEqual(types_by_code["PRACTICAL"].get("applies_to"), "EXAM")

        # Test exam_id filter on both /assessments and /results
        ex_id = str(uuid.uuid4())
        r1 = self.client.get(f"/api/v1/results-assessment/assessments?exam_id={ex_id}")
        r2 = self.client.get(f"/api/v1/results-assessment/results?exam_id={ex_id}")
        self.assertEqual(r1.status_code, 200)
        self.assertEqual(r2.status_code, 200)
        self.assertEqual(r1.json()["data"]["total_count"], 0)
        self.assertEqual(r2.json()["data"]["total_count"], 0)

    def test_08_work_sync_xp_dedup_matrix_and_pdf(self):
        self._set_role(ADMIN_ID, "admin", "System Admin")
        # 1. Verify canonical deduplicated FY codes ('2026-27', '2025-26')
        fo = self.client.get("/api/v1/results-assessment/filters/options").json()["data"]
        fy_codes = [y["code"] for y in fo.get("financial_years", [])]
        self.assertEqual(len(fy_codes), len(set(fy_codes)), "Duplicate FY options returned")
        self.assertIn("2026-27", fy_codes)
        self.assertIn("2025-26", fy_codes)

        # 2. Deduplicated overall candidate results in Financial Year
        res_list = self.client.get("/api/v1/results-assessment/results?academic_year=2026-27&term_code=ALL&page_size=100")
        self.assertEqual(res_list.status_code, 200, res_list.text)
        items = res_list.json()["data"]["items"]
        seen_students = [r["student_id"] for r in items]
        self.assertEqual(len(seen_students), len(set(seen_students)), "Duplicate student rows found in FY results!")

        if items:
            first_id = items[0]["id"]
            # 3. Verify Weighted Marksheet Matrix & PDF Export
            detail_res = self.client.get(f"/api/v1/results-assessment/results/{first_id}")
            self.assertEqual(detail_res.status_code, 200, detail_res.text)
            detail_data = detail_res.json()["data"]
            matrix = detail_data.get("marksheet_matrix") or {}
            self.assertGreater(len(matrix.get("columns") or []), 0)
            self.assertGreater(len(matrix.get("rows") or []), 0)
            row_subs = [r["subject_name"].lower() for r in matrix["rows"]]
            self.assertEqual(len(row_subs), len(set(row_subs)), "Duplicate subject rows in marksheet matrix!")

            pdf_res = self.client.get(f"/api/v1/results-assessment/results/{first_id}/report-card.pdf")
            self.assertEqual(pdf_res.status_code, 200)
            self.assertTrue(pdf_res.content.startswith(b"%PDF"))

        # 4. Eligible Assessments Selector + Work Homework Sync / Exclusion + Edit Assignees
        elig_res = self.client.get("/api/v1/results-assessment/results/eligible-assessments?academic_year=2026-27&term_code=ALL")
        self.assertEqual(elig_res.status_code, 200, elig_res.text)
        elig_items = elig_res.json()["data"].get("items") or []
        self.assertGreater(len(elig_items), 0)

        # Fetch a class + subject for Work Item test
        conn = get_db_conn()
        with conn.cursor() as cur:
            cur.execute("SELECT id, name FROM public.academic_classes WHERE institute_id=%s::UUID AND deleted_at IS NULL LIMIT 1", (INSTITUTE_ID,))
            cls_row = cur.fetchone()
            cur.execute("SELECT id, name FROM public.academic_subjects WHERE institute_id=%s::UUID AND deleted_at IS NULL LIMIT 1", (INSTITUTE_ID,))
            sub_row = cur.fetchone()
        conn.close()

        if cls_row and sub_row:
            wk_title = f"E2E Homework {uuid.uuid4().hex[:6]}"
            cw = self.client.post(
                "/api/v1/work/items",
                json={
                    "title": wk_title,
                    "work_type": "HOMEWORK",
                    "priority": "MEDIUM",
                    "status": "NEW",
                    "category": "Academic",
                    "class_id": str(cls_row[0]),
                    "subject_id": str(sub_row[0]),
                    "subject_name": str(sub_row[1]),
                    "max_marks": 25,
                    "academic_session": "2026-27",
                    "term_code": "TERM_1",
                    "counts_toward_result": True,
                    "xp_reward": 40,
                    "assignment_mode": "CLASS_SECTION",
                    "target_role": "student",
                    "assignee_ids": [STUDENT_ID, self.teacher_id],
                },
            )
            self.assertEqual(cw.status_code, 200, cw.text)
            wid = cw.json().get("id") or cw.json().get("item_id")
            self.assertTrue(wid)

            # Verify live trigger synced it to RA Evaluation
            ra_wk = self.client.get(f"/api/v1/results-assessment/assessments?assessment_source=WORK_ASSIGNMENT&search={wk_title}")
            self.assertEqual(ra_wk.status_code, 200)
            self.assertGreaterEqual(ra_wk.json()["data"]["total_count"], 1)

            # Verify Edit retains/removes assignees AND converts to XP-only (excluded from RA)
            upd = self.client.patch(
                f"/api/v1/work/items/{wid}",
                json={
                    "assignee_ids": [STUDENT_ID],
                    "counts_toward_result": False,
                    "xp_reward": 65,
                    "term_code": "TERM_2",
                },
            )
            self.assertEqual(upd.status_code, 200, upd.text)
            det = self.client.get(f"/api/v1/work/items/{wid}").json()
            item_det = det.get("item") or det
            self.assertEqual(len(item_det.get("assignees") or []), 1)
            self.assertFalse(item_det.get("counts_toward_result"))
            self.assertEqual(item_det.get("xp_reward"), 65)

            ra_after = self.client.get(f"/api/v1/results-assessment/assessments?assessment_source=WORK_ASSIGNMENT&search={wk_title}")
            self.assertEqual(ra_after.json()["data"]["total_count"], 0, "XP-only homework must be excluded from RA assessments")

            # Clean up synthetic test work item
            self.client.delete(f"/api/v1/work/items/{wid}")

    def test_09_weightage_section_zero_exclusion_and_date_fy(self):
        self._set_role(ADMIN_ID, "admin", "System Admin")
        conn = get_db_conn()
        with conn.cursor() as cur:
            cur.execute("SELECT id, name FROM public.academic_classes WHERE institute_id=%s::UUID AND deleted_at IS NULL LIMIT 1", (INSTITUTE_ID,))
            cls_row = cur.fetchone()
            cur.execute("SELECT id, name FROM public.academic_subjects WHERE institute_id=%s::UUID AND deleted_at IS NULL LIMIT 1", (INSTITUTE_ID,))
            sub_row = cur.fetchone()
        conn.close()

        # 1. Verify Work Item derives Financial Year automatically from start_date / due_date (no manual AY / Term needed)
        if cls_row and sub_row:
            wk_title = f"E2E DateFY {uuid.uuid4().hex[:6]}"
            cw = self.client.post(
                "/api/v1/work/items",
                json={
                    "title": wk_title,
                    "work_type": "HOMEWORK",
                    "priority": "MEDIUM",
                    "status": "NEW",
                    "category": "Academic",
                    "class_id": str(cls_row[0]),
                    "subject_id": str(sub_row[0]),
                    "subject_name": str(sub_row[1]),
                    "max_marks": 20,
                    "start_date": "2025-11-10",
                    "due_date": "2025-11-15",
                    "counts_toward_result": True,
                    "xp_reward": 30,
                    "assignment_mode": "CLASS_SECTION",
                    "target_role": "student",
                    "assignee_ids": [STUDENT_ID],
                },
            )
            self.assertEqual(cw.status_code, 200, cw.text)
            wid = cw.json().get("id") or cw.json().get("item_id")
            self.assertTrue(wid)
            try:
                det = self.client.get(f"/api/v1/work/items/{wid}").json()
                item_det = det.get("item") or det
                self.assertEqual(item_det.get("academic_session"), "2025-26")
                self.assertFalse(item_det.get("term_code"))

                ra_wk = self.client.get(
                    f"/api/v1/results-assessment/assessments?assessment_source=WORK_ASSIGNMENT&academic_year=2025-26&search={wk_title}"
                )
                self.assertEqual(ra_wk.status_code, 200, ra_wk.text)
                self.assertGreaterEqual(ra_wk.json()["data"]["total_count"], 1)
            finally:
                self.client.delete(f"/api/v1/work/items/{wid}")

        # 2. Verify Class > Section > Subject 0% Weightage Rule Excludes Assessment Marks & Hides 0% Columns
        wr_id = None
        ass_id = None
        try:
            wr = self.client.post(
                "/api/v1/results-assessment/settings/weightage-rules",
                json={
                    "academic_year": "2026-27",
                    "class_name": "Class 10",
                    "section_name": "10-A",
                    "subject_name": "Science",
                    "assessment_type_code": "UNIT_TEST",
                    "assessment_label": f"E2E Zero UT {uuid.uuid4().hex[:5]}",
                    "weightage_pct": 0,
                    "max_marks": 20,
                    "min_passing_pct": 40,
                    "grace_marks_cap": 0,
                    "missing_policy": "EXCLUDE_EXEMPTED",
                    "is_included": False,
                },
            )
            self.assertEqual(wr.status_code, 200, wr.text)
            wr_id = wr.json()["data"]["id"]
            self.assertEqual(wr.json()["data"]["section_name"], "10-A")

            ass = self.client.post(
                "/api/v1/results-assessment/assessments",
                json={
                    "title": f"E2E Zero UT Sci {uuid.uuid4().hex[:5]}",
                    "assessment_type_code": "UNIT_TEST",
                    "academic_year": "2026-27",
                    "term_code": "ALL",
                    "class_name": "Class 10",
                    "section_name": "10-A",
                    "subject_name": "Science",
                    "max_marks": 20,
                    "passing_marks": 8,
                    "weightage_pct": 20,
                },
            )
            self.assertEqual(ass.status_code, 200, ass.text)
            ass_id = ass.json()["data"]["id"]

            sv = self.client.put(
                f"/api/v1/results-assessment/marks/{ass_id}",
                json={
                    "entries": [{"student_id": STUDENT_ID, "attendance_status": "PRESENT", "obtained_marks": 20, "grace_marks": 0}],
                    "submit_mode": False,
                    "reason": "Zero-weight test",
                },
            )
            self.assertEqual(sv.status_code, 200, sv.text)

            calc = self.client.post(
                "/api/v1/results-assessment/results/calculate",
                json={
                    "academic_year": "2026-27",
                    "term_code": "ALL",
                    "class_name": "Class 10",
                    "section_name": "10-A",
                    "create_revision": True,
                    "revision_reason": "Verify 0% Class>Section>Subject exclusion",
                },
            )
            self.assertEqual(calc.status_code, 200, calc.text)

            res_list = self.client.get(
                f"/api/v1/results-assessment/results?academic_year=2026-27&term_code=ALL&class_name=Class%2010&section_name=10-A&search=Aarav"
            ).json()["data"]["items"]
            aarav = next((r for r in res_list if r["student_id"] == STUDENT_ID), None)
            self.assertIsNotNone(aarav)

            detail = self.client.get(f"/api/v1/results-assessment/results/{aarav['id']}").json()["data"]
            matrix = detail.get("marksheet_matrix") or {}
            cols = matrix.get("columns") or []
            for col in cols:
                self.assertGreater(float(col.get("weightage_pct") or 0), 0.0, f"0% column leaked: {col}")
            for row in matrix.get("rows") or []:
                self.assertNotIn("â€”", str(row.get("grade") or ""))
                if row.get("subject_name") == "Science":
                    self.assertNotIn("UNIT_TEST", (row.get("cells") or {}))

            # 3. Verify global Configure & Calculate updates result even when all assessments excluded
            excl = self.client.post(
                "/api/v1/results-assessment/results/calculate",
                json={
                    "academic_year": "2026-27",
                    "term_code": "ALL",
                    "class_name": "Class 10",
                    "section_name": "10-A",
                    "create_revision": True,
                    "included_assessment_ids": [str(uuid.uuid4())],
                    "revision_reason": "Verify excluding all assessments updates result",
                },
            )
            self.assertEqual(excl.status_code, 200, excl.text)
            aarav_after = self.client.get(f"/api/v1/results-assessment/results/{aarav['id']}").json()["data"]["result"]
            self.assertEqual(float(aarav_after.get("total_max_marks") or 0), 0.0)
            self.assertEqual(aarav_after.get("result_status"), "WITHHELD")

            pdf_res = self.client.get(f"/api/v1/results-assessment/results/{aarav['id']}/report-card.pdf")
            self.assertEqual(pdf_res.status_code, 200)
            self.assertTrue(pdf_res.content.startswith(b"%PDF"))
        finally:
            if ass_id:
                self.client.delete(f"/api/v1/results-assessment/assessments/{ass_id}?archive_only=false")
            if wr_id:
                self.client.delete(f"/api/v1/results-assessment/settings/weightage-rules/{wr_id}")
            self.client.post(
                "/api/v1/results-assessment/results/calculate",
                json={"academic_year": "2026-27", "term_code": "ALL", "class_name": "Class 10", "section_name": "10-A"},
            )

    def test_10_moderation_parity_grace_separation_date_range_and_templates(self):
        self._set_role(ADMIN_ID, "admin", "System Admin")

        # 1. Moderation Queue vs Evaluation targeted roster count parity (Class 5 sections 5-A / 5-B)
        ev_items = self.client.get("/api/v1/results-assessment/assessments?academic_year=2026-27&class_name=Class%205&page_size=20").json()["data"]["items"]
        mod_items = self.client.get("/api/v1/results-assessment/moderation/queue?academic_year=2026-27&term_code=ALL&class_name=Class%205&page_size=20").json()["data"]["items"]
        ev_map = {x["id"]: x for x in ev_items}
        for m in mod_items:
            if m["id"] in ev_map:
                self.assertEqual(m["total_students"], ev_map[m["id"]]["total_students"])
                self.assertEqual(m["evaluated_count"], ev_map[m["id"]]["evaluated_students"])

        # 2. Verify Date Range Filtering on Eligible Assessments
        empty_range = self.client.get("/api/v1/results-assessment/results/eligible-assessments?academic_year=2026-27&date_from=2020-01-01&date_to=2020-01-02")
        self.assertEqual(empty_range.status_code, 200)
        self.assertEqual(len(empty_range.json()["data"]["items"]), 0)

        # 3. Verify Cumulative Grace Separation + Conditional has_grace + Multi-Template PDF
        ass1_id = None
        ass2_id = None
        custom_tpl_id = None
        orig_default_id = None
        try:
            tpls = self.client.get("/api/v1/results-assessment/settings/report-templates").json()["data"]["items"]
            codes = {t.get("template_code") for t in tpls if t.get("template_code")}
            self.assertIn("CBSE_CLASSIC_GRAPH", codes)
            self.assertIn("UNIVERSITY_CBCS_TRANSCRIPT", codes)
            orig_default_id = next((t["id"] for t in tpls if t.get("is_default")), None)

            # Create custom University template & toggle default cleanly
            ct = self.client.post(
                "/api/v1/results-assessment/settings/report-templates",
                json={
                    "template_name": f"E2E Univ Transcript {uuid.uuid4().hex[:5]}",
                    "recommended_for": "B.Tech / M.Tech Semesters",
                    "institution_tier": "HIGHER_ED",
                    "report_type": "Transcript",
                    "format": "PDF",
                    "layout": "Portrait",
                    "is_default": True,
                    "branding_config": {"style_key": "UNIVERSITY_CBCS_TRANSCRIPT", "primary_color": "#0F172A", "accent_color": "#2563EB"},
                    "content_options": {"show_credits_sgpa": True, "performance_graph": True, "include_grades": True, "show_grace_if_given": True},
                    "status": "Active",
                },
            )
            self.assertEqual(ct.status_code, 200, ct.text)
            custom_tpl_id = ct.json()["data"]["id"]
            self.assertTrue(ct.json()["data"]["is_default"])

            # Create 2 Mathematics assessments with +2 and +3 grace marks -> cumulative +5 grace on Result Card
            a1 = self.client.post(
                "/api/v1/results-assessment/assessments",
                json={
                    "title": f"E2E Math Grace 1 {uuid.uuid4().hex[:4]}",
                    "assessment_type_code": "UNIT_TEST",
                    "academic_year": "2026-27",
                    "term_code": "ALL",
                    "class_name": "Class 10",
                    "section_name": "10-A",
                    "subject_name": "Mathematics",
                    "max_marks": 50,
                    "passing_marks": 18,
                    "weightage_pct": 20,
                    "assessment_date": "2026-08-15",
                },
            )
            a2 = self.client.post(
                "/api/v1/results-assessment/assessments",
                json={
                    "title": f"E2E Math Grace 2 {uuid.uuid4().hex[:4]}",
                    "assessment_type_code": "TERM_EXAM",
                    "academic_year": "2026-27",
                    "term_code": "ALL",
                    "class_name": "Class 10",
                    "section_name": "10-A",
                    "subject_name": "Mathematics",
                    "max_marks": 50,
                    "passing_marks": 18,
                    "weightage_pct": 60,
                    "assessment_date": "2026-08-20",
                },
            )
            self.assertEqual(a1.status_code, 200, a1.text)
            self.assertEqual(a2.status_code, 200, a2.text)
            ass1_id = a1.json()["data"]["id"]
            ass2_id = a2.json()["data"]["id"]

            self.assertEqual(
                self.client.put(
                    f"/api/v1/results-assessment/marks/{ass1_id}",
                    json={"entries": [{"student_id": STUDENT_ID, "attendance_status": "PRESENT", "obtained_marks": 40, "grace_marks": 2}], "submit_mode": False},
                ).status_code,
                200,
            )
            self.assertEqual(
                self.client.put(
                    f"/api/v1/results-assessment/marks/{ass2_id}",
                    json={"entries": [{"student_id": STUDENT_ID, "attendance_status": "PRESENT", "obtained_marks": 40, "grace_marks": 3}], "submit_mode": False},
                ).status_code,
                200,
            )

            calc = self.client.post(
                "/api/v1/results-assessment/results/calculate",
                json={
                    "academic_year": "2026-27",
                    "term_code": "ALL",
                    "class_name": "Class 10",
                    "section_name": "10-A",
                    "create_revision": True,
                    "revision_reason": "Verify cumulative grace + custom template",
                    "result_config": {
                        "result_title": "Term I Analytical Transcript",
                        "date_from": "2026-08-01",
                        "date_to": "2026-08-31",
                        "template_id": custom_tpl_id,
                        "show_graphical_analysis": True,
                    },
                },
            )
            self.assertEqual(calc.status_code, 200, calc.text)

            c10 = self.client.get("/api/v1/results-assessment/results?academic_year=2026-27&term_code=ALL&class_name=Class%2010&section_name=10-A&search=Aarav").json()["data"]["items"]
            aarav = next((r for r in c10 if r["student_id"] == STUDENT_ID), None)
            self.assertIsNotNone(aarav)

            det = self.client.get(f"/api/v1/results-assessment/results/{aarav['id']}").json()["data"]
            matrix = det["marksheet_matrix"]
            self.assertTrue(matrix["has_grace"], "Expected has_grace=True when grace was awarded")
            self.assertGreaterEqual(float(matrix["total_grace_marks"]), 5.0)
            math_row = next((r for r in matrix["rows"] if r["subject_name"] == "Mathematics"), None)
            self.assertIsNotNone(math_row)
            self.assertEqual(float(math_row["grace_marks"]), 5.0)
            # Raw cell marks stay separated WITHOUT grace (40, not 42/43)
            self.assertEqual(float(math_row["cells"]["UNIT_TEST"]["raw_obtained"]), 40.0)
            self.assertEqual(float(math_row["cells"]["TERM_EXAM"]["raw_obtained"]), 40.0)

            # Verify no-grace student hides Grace column (has_grace == False)
            c5 = self.client.get("/api/v1/results-assessment/results?academic_year=2026-27&term_code=ALL&class_name=Class%205&section_name=5-B&search=Balram").json()["data"]["items"]
            if c5:
                b_det = self.client.get(f"/api/v1/results-assessment/results/{c5[0]['id']}").json()["data"]
                self.assertFalse(b_det["marksheet_matrix"]["has_grace"], "No-grace student must hide Grace column")

            # Verify multi-template PDF rendering (CBSE, University CBCS, Heritage)
            for tpl_code in ["CBSE_CLASSIC_GRAPH", "UNIVERSITY_CBCS_TRANSCRIPT", "ORNAMENTAL_HERITAGE"]:
                tid = next((t["id"] for t in tpls if t.get("template_code") == tpl_code), None)
                if tid:
                    pdf_res = self.client.get(f"/api/v1/results-assessment/results/{aarav['id']}/report-card.pdf?template_id={tid}")
                    self.assertEqual(pdf_res.status_code, 200)
                    self.assertTrue(pdf_res.content.startswith(b"%PDF"))
        finally:
            if ass1_id:
                self.client.delete(f"/api/v1/results-assessment/assessments/{ass1_id}?archive_only=false")
            if ass2_id:
                self.client.delete(f"/api/v1/results-assessment/assessments/{ass2_id}?archive_only=false")
            if orig_default_id:
                self.client.post("/api/v1/results-assessment/settings/report-templates", json={"id": orig_default_id, "is_default": True})
            if custom_tpl_id:
                self.client.delete(f"/api/v1/results-assessment/settings/report-templates/{custom_tpl_id}")
            self.client.post(
                "/api/v1/results-assessment/results/calculate",
                json={"academic_year": "2026-27", "term_code": "ALL", "class_name": "Class 10", "section_name": "10-A"},
            )

    def test_10_universal_db_sorting_across_all_grids(self):
        self._set_role(ADMIN_ID, "admin", "System Admin")
        # 1. Assessment Registry: verify every column sort_by across pages
        for col in ["assessment_code", "assessment_source", "title", "class_name", "max_marks", "evaluator", "progress", "evaluation_status"]:
            for order in ["asc", "desc"]:
                res = self.client.get(f"/api/v1/results-assessment/assessments?sort_by={col}&sort_order={order}&page=1&page_size=5")
                self.assertEqual(res.status_code, 200, f"/assessments {col} {order}: {res.text}")
        a_asc = [x["title"].lower() for x in self.client.get("/api/v1/results-assessment/assessments?sort_by=title&sort_order=asc&page_size=25").json()["data"]["items"]]
        a_desc = [x["title"].lower() for x in self.client.get("/api/v1/results-assessment/assessments?sort_by=title&sort_order=desc&page_size=25").json()["data"]["items"]]
        if len(a_asc) > 1:
            self.assertEqual(a_asc, sorted(a_asc))
            self.assertEqual(a_desc, sorted(a_desc, reverse=True))

        # 2. Student Marks Roster: verify every column sort_by
        ass_items = self.client.get("/api/v1/results-assessment/assessments?page_size=1").json()["data"]["items"]
        if ass_items:
            aid = ass_items[0]["id"]
            for col in ["admission_number", "student_name", "roll_number", "attendance_status", "obtained_marks", "grace_marks", "percentage", "grade", "evaluation_status", "remarks"]:
                for order in ["asc", "desc"]:
                    r = self.client.get(f"/api/v1/results-assessment/marks/{aid}?sort_by={col}&sort_order={order}&page=1&page_size=5")
                    self.assertEqual(r.status_code, 200, f"/marks {col} {order}: {r.text}")

        # 3. Gradebook Grid (static + dynamic ass:<uuid> across pages)
        for col in ["admission_number", "student_name", "roll_number", "total_obtained", "percentage", "grade"]:
            for order in ["asc", "desc"]:
                g = self.client.get(f"/api/v1/results-assessment/gradebook?academic_year=2026-27&class_name=All%20Classes&sort_by={col}&sort_order={order}&page=1&page_size=5")
                self.assertEqual(g.status_code, 200, f"/gradebook {col} {order}: {g.text}")
        gb_p1 = self.client.get("/api/v1/results-assessment/gradebook?academic_year=2026-27&class_name=All%20Classes&sort_by=student_name&sort_order=asc&page=1&page_size=5").json()["data"]
        gb_p2 = self.client.get("/api/v1/results-assessment/gradebook?academic_year=2026-27&class_name=All%20Classes&sort_by=student_name&sort_order=asc&page=2&page_size=5").json()["data"]
        p1_names = [x["student_name"].lower() for x in gb_p1["items"]]
        p2_names = [x["student_name"].lower() for x in gb_p2["items"]]
        if p1_names and p2_names:
            self.assertLessEqual(p1_names[-1], p2_names[0], "DB sort across gradebook pages failed")
        gb_cols = gb_p1.get("columns") or []
        if gb_cols:
            dyn_sort = self.client.get(f"/api/v1/results-assessment/gradebook?academic_year=2026-27&class_name=All%20Classes&sort_by=ass:{gb_cols[0]['assessment_id']}&sort_order=desc&page=1&page_size=5")
            self.assertEqual(dyn_sort.status_code, 200, dyn_sort.text)

        # 4. Moderation Queue, Results Registry, Publication Batches, Revaluation, Audit Logs & Studio Assignments
        for col in ["title", "class_name", "evaluated_count", "class_avg", "evaluator_name", "moderation_status"]:
            self.assertEqual(self.client.get(f"/api/v1/results-assessment/moderation/queue?sort_by={col}&sort_order=asc&page_size=5").status_code, 200)
        for col in ["admission_number", "student_name", "class_name", "total_obtained_marks", "percentage", "grade", "result_status", "is_published", "class_rank"]:
            self.assertEqual(self.client.get(f"/api/v1/results-assessment/results?academic_year=2026-27&sort_by={col}&sort_order=desc&page_size=5").status_code, 200)
        for col in ["publication_code", "published_count", "status", "created_at"]:
            self.assertEqual(self.client.get(f"/api/v1/results-assessment/publications/batches?sort_by={col}&sort_order=asc&page_size=5").status_code, 200)
        for col in ["request_no", "student_name", "subject_name", "request_type", "original_marks", "fee_status", "status"]:
            self.assertEqual(self.client.get(f"/api/v1/results-assessment/revaluation?sort_by={col}&sort_order=asc&page_size=5").status_code, 200)
        for col in ["occurred_at", "actor_name", "action", "event_category", "target_name", "result"]:
            self.assertEqual(self.client.get(f"/api/v1/results-assessment/settings/audit-logs?sort_by={col}&sort_order=asc&page_size=5").status_code, 200)
        for col in ["template_name", "class_name", "exam_title", "priority_score"]:
            self.assertEqual(self.client.get(f"/api/v1/results-assessment/studio/assignments?sort_by={col}&sort_order=asc").status_code, 200)


if __name__ == "__main__":
    unittest.main()
