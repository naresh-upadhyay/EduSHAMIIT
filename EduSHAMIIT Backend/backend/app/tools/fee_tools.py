"""
Fee Tools - Role- & Tenant-Scoped Read-Only Fee Lookup (Zero Destructive Actions)
================================================================================
- Enforces student/parent self-scope (prevents IDOR across student_ids).
- Queries live `student_fee_invoices` & `student_fee_payments` (with legacy fallback).
- Payment link creation / collection / refunds are handled manually in `/admin/student-fees`.
"""
from langchain_core.tools import tool
from app.services.supabase_client import get_supabase
from app.middleware.auth import get_current_user_context, get_current_user_id
from app.services.rbac_service import has_permission


def get_fee_tools(institute_id: str):
    """Return RBAC-gated fee tools scoped to this institute."""

    @tool
    def get_fee_status(student_id: str = "") -> dict:
        """Get fee payment status, pending dues, and payment history for a student.
        Input: student_id (UUID, optional — locked to self for students or ward_student_id for parents).
        Use when a student, parent, or authorized finance/admin staff asks about a student's fee balance."""
        try:
            user = get_current_user_context()
            role = (user.get("role") or "").lower().strip()
            uid = user.get("id") or get_current_user_id()

            if role in ("student", "guest"):
                if student_id and str(student_id).strip() != str(uid):
                    return {"success": False, "error": "Access denied: Students can only view their own fee status."}
                sid = uid
            elif role == "parent":
                ward_id = str(user.get("ward_student_id") or "").strip()
                if not ward_id:
                    return {"success": False, "error": "No linked student ward found on your parent profile."}
                if student_id and str(student_id).strip() != ward_id:
                    return {"success": False, "error": "Access denied: Parents can only view their linked child's fees."}
                sid = ward_id
            else:
                if user and user.get("permissions") and not user.get("is_system_root") and "*" not in set(user.get("permissions") or []):
                    if not has_permission(
                        user,
                        "fee_management.screen.student_fees.view",
                        "fee_management.screen.student_fees.read",
                        "fee_management.access",
                        "fees.view",
                        "academic_student_portal.screen.fees.view",
                    ):
                        return {"success": False, "error": "Permission denied: Missing fee view permission."}
                sid = student_id or uid

            if not sid:
                return {"success": False, "error": "Missing student_id."}

            supabase = get_supabase()
            inv_resp = supabase.table("student_fee_invoices").select(
                "id, invoice_number, fee_type, total_billed, paid_amount, balance_amount, status, due_date"
            ).eq("institute_id", institute_id).eq("student_id", sid).execute()
            invoices = inv_resp.data or []

            if invoices:
                pay_resp = supabase.table("student_fee_payments").select(
                    "id, receipt_number, amount_paid, payment_method, payment_date, status"
                ).eq("institute_id", institute_id).eq("student_id", sid).order("payment_date", ascending=False).limit(5).execute()
                payments = pay_resp.data or []
                total_fees = sum(float(i.get("total_billed") or 0) for i in invoices)
                paid_amount = sum(float(i.get("paid_amount") or 0) for i in invoices)
                pending_amount = sum(max(0.0, float(i.get("balance_amount") or 0)) for i in invoices)
                return {
                    "success": True,
                    "student_id": sid,
                    "total_fees": total_fees,
                    "paid_amount": paid_amount,
                    "pending_amount": pending_amount,
                    "invoices": invoices,
                    "payments": payments,
                }

            fees_resp = supabase.table("fees").select("*").eq("institute_id", institute_id).eq("student_id", sid).execute()
            fees = fees_resp.data or []
            payments_resp = supabase.table("payments").select("*").eq("institute_id", institute_id).eq("student_id", sid).execute()
            payments = payments_resp.data or []
            total_fees = sum(float(f.get("amount") or 0) for f in fees)
            paid_amount = sum(float(p.get("amount") or 0) for p in payments if p.get("status") == "success")
            pending_amount = max(0.0, total_fees - paid_amount)
            return {
                "success": True,
                "student_id": sid,
                "total_fees": total_fees,
                "paid_amount": paid_amount,
                "pending_amount": pending_amount,
                "fees": fees,
                "payments": payments,
            }
        except Exception as e:
            return {"success": False, "error": str(e)}

    return [get_fee_status]
