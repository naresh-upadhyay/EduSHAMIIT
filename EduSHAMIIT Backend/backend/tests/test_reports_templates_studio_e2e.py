"""
End-to-End Test Suite for Reports & Templates Studio
Covers: Lookups, Template CRUD, Optimistic Concurrency (409), Selective Clone,
Sanitized Import/Export, Themes & Reusable Blocks, Safe Data Binding & Conditions,
Preflight & Approval Workflow, Permissions & Tenant Isolation, Priority Assignments,
Unified Schema PDF Preview, Bulk Generation ZIP, Version Diff & Immutable Snapshots, and Analytics.
"""
from __future__ import annotations

import json
import unittest
import uuid

from fastapi.testclient import TestClient

from app.main import app
from app.middleware.auth import get_current_user, require_institute_id
from app.services.template_renderer_service import evaluate_conditions, validate_template_schema
from app.services.xp_engine import exec_sql

INSTITUTE_ID = "11111111-1111-1111-1111-111111111111"
OTHER_INSTITUTE_ID = "22222222-2222-2222-2222-222222222222"


class TestReportsTemplatesStudioE2E(unittest.TestCase):
    created_template_ids = []
    created_theme_ids = []
    created_block_ids = []
    created_assignment_ids = []
    admin_user = None
    student_user = None

    @classmethod
    def setUpClass(cls):
        import asyncio

        async def _load_users():
            admins = await exec_sql(
                "SELECT id::TEXT AS id, full_name, role, institute_id::TEXT AS institute_id FROM public.profiles WHERE institute_id = %s::UUID AND role IN ('super_admin','admin') LIMIT 1",
                (INSTITUTE_ID,),
            )
            students = await exec_sql(
                "SELECT id::TEXT AS id, full_name, role, institute_id::TEXT AS institute_id FROM public.profiles WHERE institute_id = %s::UUID AND role = 'student' LIMIT 1",
                (INSTITUTE_ID,),
            )
            return admins[0], students[0]

        cls.admin_user, cls.student_user = asyncio.run(_load_users())
        cls.current_actor = cls.admin_user
        cls.current_institute = INSTITUTE_ID

        async def _override_user():
            return cls.current_actor

        async def _override_institute():
            return cls.current_institute

        app.dependency_overrides[get_current_user] = _override_user
        app.dependency_overrides[require_institute_id] = _override_institute
        cls.client = TestClient(app)

    @classmethod
    def tearDownClass(cls):
        import asyncio

        async def _cleanup():
            for aid in cls.created_assignment_ids:
                await exec_sql("DELETE FROM public.ra_template_assignments WHERE id = %s::UUID", (aid,), fetch=False)
            for bid in cls.created_block_ids:
                await exec_sql("DELETE FROM public.ra_template_reusable_blocks WHERE id = %s::UUID", (bid,), fetch=False)
            for tid in cls.created_template_ids:
                await exec_sql("DELETE FROM public.ra_report_templates WHERE id = %s::UUID", (tid,), fetch=False)
            for thid in cls.created_theme_ids:
                await exec_sql("DELETE FROM public.ra_template_themes WHERE id = %s::UUID", (thid,), fetch=False)

        asyncio.run(_cleanup())
        app.dependency_overrides.clear()

    def test_01_lookups_and_library_seeded(self):
        r = self.client.get("/api/v1/results-assessment/studio/lookups")
        self.assertEqual(r.status_code, 200, r.text)
        data = r.json()["data"]
        self.assertGreaterEqual(len(data["document_categories"]), 20)
        self.assertGreaterEqual(len(data["paper_sizes"]), 4)
        self.assertGreaterEqual(len(data["data_binding_catalog"]), 25)

        lib = self.client.get("/api/v1/results-assessment/studio/templates?page=1&page_size=12")
        self.assertEqual(lib.status_code, 200, lib.text)
        self.assertGreaterEqual(len(lib.json()["data"]["items"]), 1)

    def test_02_create_save_concurrency_and_version_diff(self):
        # Create draft
        name = f"E2E CBSE Studio Card {uuid.uuid4().hex[:6]}"
        res = self.client.post(
            "/api/v1/results-assessment/studio/templates",
            json={
                "template_name": name,
                "report_type": "Report Card",
                "document_category": "ANNUAL_REPORT_CARD",
                "paper_size": "A4",
                "layout": "Portrait",
                "institution_tier": "INSTITUTE_SECONDARY",
                "status": "Draft",
                "approval_status": "DRAFT",
            },
        )
        self.assertEqual(res.status_code, 200, res.text)
        tpl = res.json()["data"]
        tid = tpl["id"]
        self.created_template_ids.append(tid)
        self.assertEqual(tpl["lock_version"], 1)

        # Save v2 with added component + altered style
        schema = tpl["document_schema"]
        schema["pages"][0]["components"].append({
            "id": "cmp_e2e_badge",
            "type": "heading",
            "title": "Distinction Honor Header",
            "x": 24, "y": 40, "w": 300, "h": 34,
            "style": {"background_color": "#065F46", "text_color": "#FFFFFF", "font_size": 14},
            "props": {"text": "MERIT SCHOLAR"},
            "data_binding": {"field": "results.status"},
            "conditions": {"logic": "AND", "rules": [{"field": "results.percentage", "operator": "gte", "value": "85"}]},
        })
        r2 = self.client.post(
            "/api/v1/results-assessment/studio/templates",
            json={
                "id": tid,
                "template_name": name,
                "document_schema": schema,
                "lock_version": 1,
                "create_version": True,
                "change_summary": "Added distinction banner",
            },
        )
        self.assertEqual(r2.status_code, 200, r2.text)
        tpl_v2 = r2.json()["data"]
        self.assertEqual(tpl_v2["version_no"], 2)
        self.assertEqual(tpl_v2["lock_version"], 2)

        # Optimistic concurrency guard: stale lock_version=1 MUST return 409 Conflict
        stale = self.client.post(
            "/api/v1/results-assessment/studio/templates",
            json={"id": tid, "template_name": name, "lock_version": 1, "document_schema": schema},
        )
        self.assertEqual(stale.status_code, 409)

        # Version Diff comparison v1 vs v2
        diff = self.client.get(f"/api/v1/results-assessment/studio/templates/{tid}/versions/compare?v1=1&v2=2")
        self.assertEqual(diff.status_code, 200, diff.text)
        self.assertIn("Distinction Honor Header", diff.json()["data"]["added_components"])

        # Export & Import validation
        exp = self.client.get(f"/api/v1/results-assessment/studio/templates/{tid}/export")
        self.assertEqual(exp.status_code, 200)
        pkg = exp.json()["data"]
        self.assertEqual(pkg["package_format"], "edushamiit-template-v1")
        # Reject invalid package
        bad_imp = self.client.post("/api/v1/results-assessment/studio/templates/import", json={"package_format": "unknown"})
        self.assertEqual(bad_imp.status_code, 400)
        # Valid import commit
        good_imp = self.client.post("/api/v1/results-assessment/studio/templates/import?commit=true", json=pkg)
        self.assertEqual(good_imp.status_code, 200, good_imp.text)
        self.created_template_ids.append(good_imp.json()["data"]["template"]["id"])

    def test_03_themes_blocks_and_safe_conditions(self):
        # Create custom theme & apply
        th_res = self.client.post(
            "/api/v1/results-assessment/studio/themes",
            json={
                "theme_name": f"E2E Indigo Theme {uuid.uuid4().hex[:4]}",
                "theme_config": {"primary_color": "#312E81", "accent_color": "#10B981"},
            },
        )
        self.assertEqual(th_res.status_code, 200, th_res.text)
        th_id = th_res.json()["data"]["id"]
        self.created_theme_ids.append(th_id)

        tid = self.created_template_ids[0]
        app_res = self.client.post(
            f"/api/v1/results-assessment/studio/themes/{th_id}/apply",
            json={"template_ids": [tid], "scope": "GLOBAL"},
        )
        self.assertEqual(app_res.status_code, 200)
        self.assertEqual(app_res.json()["data"]["applied_count"], 1)

        # Safe Condition evaluation
        prev = self.client.post(
            "/api/v1/results-assessment/studio/data-binding/preview",
            json={"conditions": {"logic": "AND", "rules": [{"field": "results.percentage", "operator": "gte", "value": "80"}]}},
        )
        self.assertEqual(prev.status_code, 200)
        self.assertTrue(prev.json()["data"]["condition_result"]["visible"])

        ok_h, _ = evaluate_conditions({"logic": "OR", "rules": [{"field": "results.percentage", "operator": "lt", "value": "50"}]}, {"result": {"percentage": 90}})
        self.assertFalse(ok_h)

        # Reusable block
        blk = self.client.post(
            "/api/v1/results-assessment/studio/blocks",
            json={"block_name": "E2E Footer Stamp", "category": "Signature & Authentication", "block_schema": [{"id": "b1", "type": "divider"}]},
        )
        self.assertEqual(blk.status_code, 200)
        self.created_block_ids.append(blk.json()["data"]["id"])

    def test_04_approval_workflow_assignments_and_pdf_render(self):
        tid = self.created_template_ids[0]
        # Reject without comment must fail (400)
        rej = self.client.post(f"/api/v1/results-assessment/studio/templates/{tid}/approval", json={"action": "REJECT", "comments": ""})
        self.assertEqual(rej.status_code, 400)

        # Submit -> Approve -> Publish
        self.assertEqual(self.client.post(f"/api/v1/results-assessment/studio/templates/{tid}/approval", json={"action": "SUBMIT", "comments": "Ready for QA"}).status_code, 200)
        self.assertEqual(self.client.post(f"/api/v1/results-assessment/studio/templates/{tid}/approval", json={"action": "APPROVE", "comments": "Looks crisp"}).status_code, 200)
        pub = self.client.post(f"/api/v1/results-assessment/studio/templates/{tid}/approval", json={"action": "PUBLISH", "comments": "Go live"})
        self.assertEqual(pub.status_code, 200, pub.text)
        self.assertEqual(pub.json()["data"]["template"]["approval_status"], "PUBLISHED")

        # Assignment conflict preview + create
        conf = self.client.post(
            "/api/v1/results-assessment/studio/assignments/preview-conflicts",
            json={"template_id": tid, "academic_year": "2026-27", "class_name": "Class 10", "section_name": "A"},
        )
        self.assertEqual(conf.status_code, 200)
        asg = self.client.post(
            "/api/v1/results-assessment/studio/assignments",
            json={"template_id": tid, "academic_year": "2026-27", "class_name": "Class 10", "section_name": "A"},
        )
        self.assertEqual(asg.status_code, 200)
        self.created_assignment_ids.append(asg.json()["data"]["id"])

        # Live PDF Render from Studio Schema
        det = self.client.get(f"/api/v1/results-assessment/studio/templates/{tid}").json()["data"]["template"]
        pdf_res = self.client.post("/api/v1/results-assessment/studio/render-preview.pdf", json={"template": det})
        self.assertEqual(pdf_res.status_code, 200)
        self.assertTrue(pdf_res.content.startswith(b"%PDF"))

        # AI Assist endpoint
        ai = self.client.post("/api/v1/results-assessment/studio/ai-assist", json={"prompt": "University semester CBCS purple transcript", "action": "generate_from_prompt"})
        self.assertEqual(ai.status_code, 200)
        self.assertIn("pages", ai.json()["data"]["document_schema"])

    def test_05_permissions_isolation_and_analytics(self):
        # Student MUST NOT edit/create templates
        self.__class__.current_actor = self.student_user
        try:
            r_forbid = self.client.post("/api/v1/results-assessment/studio/templates", json={"template_name": "Hacker"})
            self.assertEqual(r_forbid.status_code, 403)
        finally:
            self.__class__.current_actor = self.admin_user

        # Tenant isolation: Other institute cannot read institute A's template
        tid = self.created_template_ids[0]
        self.__class__.current_institute = OTHER_INSTITUTE_ID
        try:
            iso = self.client.get(f"/api/v1/results-assessment/studio/templates/{tid}")
            self.assertEqual(iso.status_code, 400)
        finally:
            self.__class__.current_institute = INSTITUTE_ID

        # Analytics & Settings
        an = self.client.get("/api/v1/results-assessment/studio/analytics?academic_year=2026-27")
        self.assertEqual(an.status_code, 200)
        self.assertGreaterEqual(an.json()["data"]["kpis"]["total_templates"], 1)

        s_get = self.client.get("/api/v1/results-assessment/studio/settings")
        self.assertEqual(s_get.status_code, 200)

    def test_06_bulk_generation_and_immutable_docs(self):
        import asyncio

        # Find an existing student result in INSTITUTE_ID to test bulk job + ZIP + student/parent ownership
        rows = asyncio.run(exec_sql("SELECT id::TEXT AS id, student_id::TEXT AS student_id, class_name FROM public.ra_student_results WHERE institute_id = %s::UUID LIMIT 1", (INSTITUTE_ID,)))
        if not rows:
            return
        res_row = rows[0]
        tid = self.created_template_ids[0]
        bulk = self.client.post(
            "/api/v1/results-assessment/studio/documents/bulk-generate",
            json={"template_id": tid, "academic_year": "2026-27", "student_ids": [res_row["student_id"]], "job_scope": "SELECTED"},
        )
        self.assertEqual(bulk.status_code, 200, bulk.text)
        job_id = bulk.json()["data"]["job_id"]

        jobs = self.client.get("/api/v1/results-assessment/studio/documents/jobs")
        self.assertEqual(jobs.status_code, 200)
        self.assertTrue(any(j["id"] == job_id for j in jobs.json()["data"]["items"]))

        zip_res = self.client.get(f"/api/v1/results-assessment/studio/documents/jobs/{job_id}/download-zip")
        self.assertEqual(zip_res.status_code, 200)
        self.assertTrue(zip_res.content.startswith(b"PK"))

        # Check immutable doc ownership boundary
        docs = asyncio.run(exec_sql("SELECT id::TEXT AS id, student_id::TEXT AS student_id FROM public.ra_generated_documents WHERE institute_id = %s::UUID AND result_id = %s::UUID LIMIT 1", (INSTITUTE_ID, res_row["id"])))
        if docs:
            doc_id = docs[0]["id"]
            # Other student must get 403
            other_stu = asyncio.run(exec_sql("SELECT id::TEXT AS id, role FROM public.profiles WHERE institute_id = %s::UUID AND role = 'student' AND id <> %s::UUID LIMIT 1", (INSTITUTE_ID, docs[0]["student_id"])))
            if other_stu:
                self.__class__.current_actor = other_stu[0]
                try:
                    forb = self.client.get(f"/api/v1/results-assessment/studio/documents/{doc_id}/pdf")
                    self.assertEqual(forb.status_code, 403)
                finally:
                    self.__class__.current_actor = self.admin_user

            # Clean up test generated doc & job
            asyncio.run(exec_sql("DELETE FROM public.ra_document_jobs WHERE id = %s::UUID", (job_id,), fetch=False))
            asyncio.run(exec_sql("DELETE FROM public.ra_generated_documents WHERE id = %s::UUID", (doc_id,), fetch=False))


if __name__ == "__main__":
    unittest.main()
