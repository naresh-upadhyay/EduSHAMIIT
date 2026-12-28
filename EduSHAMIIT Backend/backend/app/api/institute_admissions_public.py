"""
Public 7-Step Online Admission Application, Tracking, Interaction, Offer & Payment API
=====================================================================================
- 100% PostgreSQL Stored-Procedure / Function driven (zero direct SQL queries).
- Strict tenant resolution via verified hostname (never trusts client institute_id).
- Secure tracking token (SHA-256 hashed at rest) OR app_number + DOB + email lookup.
- Magic-byte verified document uploads (PDF/JPG/PNG/WEBP, max 5 MB default).
- Payments are marked `verified_paid` ONLY via HMAC-signed gateway webhook callback
  (never trusts frontend confirmation).
"""

from __future__ import annotations

import hashlib
import hmac
import io
import json
import os
import secrets
from datetime import datetime, timezone
from typing import Any, Dict, Optional

import httpx
from fastapi import APIRouter, File, Form, Header, HTTPException, Query, Request, UploadFile
from fastapi.responses import Response
from pydantic import BaseModel, Field
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.pdfgen import canvas

from app.api.contact import _detect_verified_mime
from app.api.institute_public_website import _safe_uuid, resolve_public_institute
from app.config import settings
from app.middleware.auth import get_public_supabase_url
from app.services.db_pool import call_sp

router = APIRouter(prefix="/public", tags=["Institute Public Admissions"])


def _hash_token(token: str) -> str:
    return hashlib.sha256(token.strip().encode("utf-8")).hexdigest()


def _verify_app_token(app_row: Dict[str, Any], token: Optional[str]) -> bool:
    if not token:
        return False
    expected = str(app_row.get("tracking_token_hash") or "")
    if not expected:
        return False
    return hmac.compare_digest(expected, _hash_token(token))


async def _fetch_app_for_tenant(inst_id: str, app_number: str) -> Dict[str, Any]:
    row = await call_sp("fn_admission_get_by_number", "%s::UUID, %s", (inst_id, app_number.strip()))
    if not isinstance(row, dict) or not row.get("id"):
        raise HTTPException(status_code=404, detail="Admission application not found")
    return row


def _public_app_projection(row: Dict[str, Any]) -> Dict[str, Any]:
    return {
        "id": str(row["id"]),
        "application_number": row["application_number"],
        "academic_session": row["academic_session"],
        "programme_id": str(row["programme_id"]) if row.get("programme_id") else None,
        "applying_grade": row.get("applying_grade"),
        "admission_type": row.get("admission_type") or "New Admission",
        "student_photo_url": row.get("student_photo_url"),
        "campus_id": str(row["campus_id"]) if row.get("campus_id") else None,
        "current_step": row.get("current_step") or 1,
        "status": row.get("status"),
        "applicant_info": row.get("applicant_info") or {},
        "parent_info": row.get("parent_info") or {},
        "address_info": row.get("address_info") or {},
        "academic_background": row.get("academic_background") or {},
        "additional_info": row.get("additional_info") or {},
        "declaration_accepted": bool(row.get("declaration_accepted")),
        "applicant_full_name": row.get("applicant_full_name"),
        "applicant_email": row.get("applicant_email"),
        "applicant_phone": row.get("applicant_phone"),
        "applicant_dob": row.get("applicant_dob"),
        "submitted_at": row["submitted_at"].isoformat() if hasattr(row.get("submitted_at"), "isoformat") else row.get("submitted_at"),
        "last_reviewed_at": row["last_reviewed_at"].isoformat() if hasattr(row.get("last_reviewed_at"), "isoformat") else row.get("last_reviewed_at"),
        "enrollment_reference": row.get("enrollment_reference"),
        "enrolled_at": row["enrolled_at"].isoformat() if hasattr(row.get("enrolled_at"), "isoformat") else row.get("enrolled_at"),
        "created_at": row["created_at"].isoformat() if hasattr(row.get("created_at"), "isoformat") else row.get("created_at"),
        "updated_at": row["updated_at"].isoformat() if hasattr(row.get("updated_at"), "isoformat") else row.get("updated_at"),
    }


class AdmissionCreateIn(BaseModel):
    campus_id: Optional[str] = None
    academic_session: str = Field("2026-27", max_length=32)
    programme_id: Optional[str] = None
    applying_grade: Optional[str] = Field(None, max_length=100)
    applicant_info: Dict[str, Any] = Field(default_factory=dict)


@router.post("/admission-applications")
async def create_admission_draft(
    payload: AdmissionCreateIn,
    request: Request,
    host: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]

    full_name = str(payload.applicant_info.get("full_name") or "").strip()[:150]
    if not full_name:
        raise HTTPException(status_code=400, detail="Applicant full name is required")

    yr = datetime.now(timezone.utc).strftime("%Y")
    app_number = f"ADM-{yr}-{secrets.token_hex(3).upper()}"
    tracking_token = secrets.token_urlsafe(24)

    row = await call_sp(
        "fn_admission_create_draft",
        "%s::UUID, %s::UUID, %s, %s::UUID, %s, %s::JSONB, %s, %s",
        (
            inst_id,
            _safe_uuid(payload.campus_id),
            payload.academic_session.strip()[:32],
            _safe_uuid(payload.programme_id),
            (payload.applying_grade or "").strip()[:100] or None,
            json.dumps(payload.applicant_info),
            app_number,
            _hash_token(tracking_token),
        ),
    )
    return {
        "success": True,
        "data": {
            "application": _public_app_projection(row),
            "tracking_token": tracking_token,
        },
    }


@router.put("/admission-applications/{app_number}")
async def update_admission_draft(
    app_number: str,
    payload: Dict[str, Any],
    request: Request,
    host: Optional[str] = Query(None),
    x_tracking_token: Optional[str] = Header(None),
):
    ctx = await resolve_public_institute(request, host=host)
    app_row = await _fetch_app_for_tenant(ctx["institute_id"], app_number)
    token = x_tracking_token or payload.get("tracking_token")
    if not _verify_app_token(app_row, token):
        raise HTTPException(status_code=403, detail="Invalid tracking token")

    res = await call_sp(
        "fn_admission_update_draft",
        "%s::UUID, %s, %s::JSONB",
        (ctx["institute_id"], app_number, json.dumps(payload)),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error") or "Update failed")
    return {"success": True, "data": _public_app_projection(res["application"])}


@router.post("/admission-applications/{app_number}/documents")
async def upload_admission_document(
    app_number: str,
    request: Request,
    file: UploadFile = File(...),
    doc_code: str = Form(...),
    doc_label: str = Form(...),
    tracking_token: Optional[str] = Form(None),
    host: Optional[str] = Query(None),
    x_tracking_token: Optional[str] = Header(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    app_row = await _fetch_app_for_tenant(inst_id, app_number)
    if not _verify_app_token(app_row, x_tracking_token or tracking_token):
        raise HTTPException(status_code=403, detail="Invalid tracking token")
    if app_row["status"] not in ("draft", "documents_required"):
        raise HTTPException(status_code=409, detail="Documents cannot be uploaded in the current application state")

    raw_bytes = await file.read()
    if not raw_bytes:
        raise HTTPException(status_code=400, detail="Uploaded file is empty")
    if len(raw_bytes) > 5 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="File exceeds 5 MB limit")

    orig_name = file.filename or "document.pdf"
    ext = orig_name.rsplit(".", 1)[-1].lower() if "." in orig_name else ""
    verified_mime = _detect_verified_mime(ext, raw_bytes)
    if verified_mime not in ("application/pdf", "image/jpeg", "image/png", "image/webp"):
        raise HTTPException(status_code=400, detail="Only verified PDF, JPG, PNG, or WEBP files are permitted")

    safe_code = "".join(c for c in doc_code if c.isalnum() or c in ("_", "-"))[:40] or "doc"
    ts = int(datetime.now(timezone.utc).timestamp())
    storage_path = f"admissions/{inst_id}/{app_row['application_number']}/{safe_code}_{ts}.{ext}"
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    upload_url = f"{supabase_url}/storage/v1/object/admission-documents/{storage_path}"
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": verified_mime,
        "x-upsert": "true",
    }
    async with httpx.AsyncClient(timeout=20.0) as client:
        up = await client.post(upload_url, headers=headers, content=raw_bytes)
        if up.status_code not in (200, 201):
            raise HTTPException(status_code=500, detail="Failed to store document securely")

    # Store protected API download URL instead of exposing public storage bucket URLs for PII docs
    private_ref_url = f"/api/v1/public/admission-applications/{app_row['application_number']}/documents/file?storage_path={storage_path}"
    v_status = "resubmitted" if app_row["status"] == "documents_required" else "pending"
    doc = await call_sp(
        "fn_admission_record_document",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s, %s, %s::BIGINT, %s",
        (inst_id, str(app_row["id"]), safe_code, doc_label[:120], orig_name[:180], storage_path, private_ref_url, verified_mime, len(raw_bytes), v_status),
    )
    if isinstance(doc, dict) and doc.get("id"):
        doc["download_url"] = f"/api/v1/public/admission-applications/{app_row['application_number']}/documents/{doc['id']}/download"
    return {"success": True, "data": doc}


@router.get("/admission-applications/{app_number}/documents/{doc_id}/download")
async def download_private_admission_document(
    app_number: str,
    doc_id: str,
    request: Request,
    token: Optional[str] = Query(None),
    email: Optional[str] = Query(None),
    dob: Optional[str] = Query(None),
    host: Optional[str] = Query(None),
    x_tracking_token: Optional[str] = Header(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    did = _safe_uuid(doc_id)
    if not did:
        raise HTTPException(status_code=400, detail="Invalid document ID")
    row = await call_sp(
        "fn_admission_get_document_for_access",
        "%s::UUID, %s, %s::UUID",
        (inst_id, app_number.strip(), did),
    )
    if not isinstance(row, dict) or not row.get("id"):
        raise HTTPException(status_code=404, detail="Document not found")

    ok = _verify_app_token(row, x_tracking_token or token)
    if not ok and email and dob:
        email_ok = str(row.get("applicant_email") or "").strip().lower() == email.strip().lower()
        dob_val = row.get("applicant_dob")
        dob_str = dob_val.isoformat() if hasattr(dob_val, "isoformat") else str(dob_val or "")
        ok = email_ok and bool(dob_str) and (dob_str[:10] == dob.strip()[:10])
    if not ok:
        raise HTTPException(status_code=403, detail="Invalid verification for document download")

    storage_path = str(row.get("storage_path") or "").lstrip("/")
    if not storage_path:
        raise HTTPException(status_code=404, detail="Document path missing")

    supabase_url = settings.SUPABASE_URL.rstrip("/")
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
    }
    async with httpx.AsyncClient(timeout=20.0) as client:
        dl = await client.get(f"{supabase_url}/storage/v1/object/admission-documents/{storage_path}", headers=headers)
        if dl.status_code != 200:
            dl = await client.get(f"{supabase_url}/storage/v1/object/avatars/{storage_path}", headers=headers)
        if dl.status_code != 200:
            raise HTTPException(status_code=404, detail="Stored document not found")

    fname = str(row.get("file_name") or "document").replace('"', "_")
    return Response(
        content=dl.content,
        media_type=str(row.get("mime_type") or "application/octet-stream"),
        headers={
            "Content-Disposition": f'inline; filename="{fname}"',
            "Cache-Control": "private, no-store",
            "X-Content-Type-Options": "nosniff",
        },
    )


@router.post("/admission-applications/{app_number}/submit")
async def submit_admission_application(
    app_number: str,
    request: Request,
    payload: Optional[Dict[str, Any]] = None,
    host: Optional[str] = Query(None),
    x_tracking_token: Optional[str] = Header(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    app_row = await _fetch_app_for_tenant(inst_id, app_number)
    body = payload or {}
    if not _verify_app_token(app_row, x_tracking_token or body.get("tracking_token")):
        raise HTTPException(status_code=403, detail="Invalid tracking token")

    decl = bool(body.get("declaration_accepted", app_row.get("declaration_accepted")))
    res = await call_sp(
        "fn_admission_submit_application",
        "%s::UUID, %s, %s::BOOLEAN",
        (inst_id, app_number, decl),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error") or "Submission failed")
    return {
        "success": True,
        "idempotent": bool(res.get("idempotent")),
        "data": _public_app_projection(res["application"]),
    }


@router.get("/admission-applications/{app_number}/acknowledgement.pdf")
async def download_application_acknowledgement_pdf(
    app_number: str,
    request: Request,
    token: Optional[str] = Query(None),
    email: Optional[str] = Query(None),
    dob: Optional[str] = Query(None),
    host: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    app_row = await _fetch_app_for_tenant(inst_id, app_number)

    ok = _verify_app_token(app_row, token)
    if not ok and email and dob:
        email_ok = str(app_row.get("applicant_email") or "").strip().lower() == email.strip().lower()
        dob_str = str(app_row.get("applicant_dob") or "")
        ok = email_ok and bool(dob_str) and (dob_str[:10] == dob.strip()[:10])
    if not ok:
        raise HTTPException(status_code=403, detail="Invalid verification for acknowledgement download")

    bundle = await call_sp("fn_public_render_institute_website", "%s::UUID, %s::UUID", (inst_id, None))
    brand = ((bundle or {}).get("institute") or {}).get("name") or ctx["institute_name"] or "Institute"

    buf = io.BytesIO()
    pdf = canvas.Canvas(buf, pagesize=A4)
    w, h = A4
    pdf.setFillColorRGB(0.043, 0.227, 0.510)
    pdf.rect(0, h - 30 * mm, w, 30 * mm, fill=1, stroke=0)
    pdf.setFillColorRGB(1, 1, 1)
    pdf.setFont("Helvetica-Bold", 17)
    pdf.drawString(18 * mm, h - 15 * mm, f"{brand} — Admission Acknowledgement")
    pdf.setFont("Helvetica", 10)
    pdf.drawString(18 * mm, h - 22 * mm, f"Application Number: {app_row['application_number']}")

    y = h - 46 * mm
    pdf.setFillColorRGB(0.08, 0.14, 0.28)
    pdf.setFont("Helvetica", 11)
    rows = [
        f"Student Name: {app_row.get('applicant_full_name') or '—'}",
        f"Applying Class: {app_row.get('applying_grade') or '—'}",
        f"Academic Session: {app_row.get('academic_session') or '—'}",
        f"Admission Type: {app_row.get('admission_type') or 'New Admission'}",
        f"Current Status: {str(app_row.get('status') or '').replace('_', ' ').title()}",
        f"Registered Email: {app_row.get('applicant_email') or '—'}",
        f"Registered Phone: {app_row.get('applicant_phone') or '—'}",
        f"Submitted At: {app_row.get('submitted_at') or '—'}",
    ]
    for r in rows:
        pdf.drawString(18 * mm, y, r)
        y -= 8 * mm
    pdf.showPage()
    pdf.save()
    buf.seek(0)
    return Response(
        content=buf.getvalue(),
        media_type="application/pdf",
        headers={"Content-Disposition": f'attachment; filename="Acknowledgement_{app_row["application_number"]}.pdf"'},
    )


class TrackLookupIn(BaseModel):
    application_number: str
    tracking_token: Optional[str] = None
    email: Optional[str] = None
    dob: Optional[str] = None


@router.post("/application-tracking")
async def track_admission_application(
    payload: TrackLookupIn,
    request: Request,
    host: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    app_row = await _fetch_app_for_tenant(inst_id, payload.application_number)

    ok = _verify_app_token(app_row, payload.tracking_token)
    if not ok and payload.email and payload.dob:
        email_ok = str(app_row.get("applicant_email") or "").strip().lower() == payload.email.strip().lower()
        dob_val = app_row.get("applicant_dob")
        dob_str = dob_val.isoformat() if hasattr(dob_val, "isoformat") else str(dob_val or "")
        ok = email_ok and bool(dob_str) and (dob_str[:10] == payload.dob.strip()[:10])
    if not ok:
        raise HTTPException(status_code=403, detail="Verification failed. Check your application number, tracking token, or registered email & DOB.")

    bundle = await call_sp("fn_admission_track_bundle", "%s::UUID, %s", (inst_id, payload.application_number.strip()))
    if not isinstance(bundle, dict):
        raise HTTPException(status_code=404, detail="Admission application not found")

    bundle["application"] = _public_app_projection(bundle["application"])
    return {"success": True, "data": bundle}


@router.post("/admission-applications/{app_number}/interaction/confirm")
async def confirm_or_reschedule_interaction(
    app_number: str,
    payload: Dict[str, Any],
    request: Request,
    host: Optional[str] = Query(None),
    x_tracking_token: Optional[str] = Header(None),
):
    ctx = await resolve_public_institute(request, host=host)
    app_row = await _fetch_app_for_tenant(ctx["institute_id"], app_number)
    if not _verify_app_token(app_row, x_tracking_token or payload.get("tracking_token")):
        raise HTTPException(status_code=403, detail="Invalid tracking token")

    res = await call_sp(
        "fn_admission_confirm_or_reschedule_interaction",
        "%s::UUID, %s, %s, %s",
        (
            ctx["institute_id"],
            app_number,
            str(payload.get("action") or "confirm"),
            str(payload.get("requested_reschedule_at") or "").strip() or None,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error") or "Action failed")
    return res


@router.post("/admission-applications/{app_number}/offer/accept")
async def accept_admission_offer(
    app_number: str,
    request: Request,
    payload: Optional[Dict[str, Any]] = None,
    host: Optional[str] = Query(None),
    x_tracking_token: Optional[str] = Header(None),
):
    ctx = await resolve_public_institute(request, host=host)
    app_row = await _fetch_app_for_tenant(ctx["institute_id"], app_number)
    body = payload or {}
    if not _verify_app_token(app_row, x_tracking_token or body.get("tracking_token")):
        raise HTTPException(status_code=403, detail="Invalid tracking token")

    res = await call_sp("fn_admission_accept_offer", "%s::UUID, %s", (ctx["institute_id"], app_number))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error") or "Could not accept offer")
    return res


@router.post("/admission-payments/initiate")
async def initiate_admission_payment(
    payload: Dict[str, Any],
    request: Request,
    host: Optional[str] = Query(None),
    x_tracking_token: Optional[str] = Header(None),
):
    ctx = await resolve_public_institute(request, host=host)
    app_number = str(payload.get("application_number") or "").strip()
    if not app_number:
        raise HTTPException(status_code=400, detail="application_number is required")
    app_row = await _fetch_app_for_tenant(ctx["institute_id"], app_number)
    if not _verify_app_token(app_row, x_tracking_token or payload.get("tracking_token")):
        raise HTTPException(status_code=403, detail="Invalid tracking token")

    order_id = f"ORD-ADM-{secrets.token_hex(6).upper()}"
    res = await call_sp(
        "fn_admission_initiate_payment",
        "%s::UUID, %s, %s, %s, %s, %s",
        (
            ctx["institute_id"],
            app_number,
            str(payload.get("gateway_provider") or "payment_bridge")[:40],
            str(payload.get("payment_method") or "online")[:40],
            str(payload.get("idempotency_key") or "").strip()[:120],
            order_id,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error") or "Payment initiation failed")
    return res


@router.post("/admission-payments/webhook")
async def admission_payment_webhook(
    request: Request,
    x_webhook_signature: Optional[str] = Header(None),
):
    """
    Gateway-authenticated callback endpoint.
    NEVER marks an admission paid from frontend state alone.
    Requires valid HMAC-SHA256 signature using ADMISSION_WEBHOOK_SECRET / PAYMENT_WEBHOOK_SECRET.
    """
    raw_body = await request.body()
    secret = (os.environ.get("ADMISSION_WEBHOOK_SECRET") or os.environ.get("PAYMENT_WEBHOOK_SECRET") or "").strip()
    if not secret:
        raise HTTPException(status_code=503, detail="Payment webhook secret is not configured")
    expected_sig = hmac.new(secret.encode("utf-8"), raw_body, hashlib.sha256).hexdigest()
    if not x_webhook_signature or not hmac.compare_digest(x_webhook_signature.strip().lower(), expected_sig.lower()):
        raise HTTPException(status_code=403, detail="Invalid webhook signature")

    body = json.loads(raw_body.decode("utf-8"))
    order_id = str(body.get("gateway_order_id") or "").strip()
    payment_id = str(body.get("gateway_payment_id") or "").strip()

    pay_row = await call_sp("fn_admission_lookup_payment_by_order", "%s", (order_id,))
    if not isinstance(pay_row, dict) or not pay_row.get("id"):
        raise HTTPException(status_code=404, detail="Payment order not found")

    if str(body.get("status") or "").lower() not in ("paid", "captured", "succeeded", "verified_paid"):
        await call_sp("fn_admission_mark_payment_failed", "%s::UUID, %s::JSONB", (pay_row["id"], json.dumps(body)))
        return {"success": True, "status": "failed"}

    res = await call_sp(
        "fn_admission_record_verified_payment",
        "%s::UUID, %s, %s, %s::JSONB",
        (pay_row["id"], payment_id, str(body.get("payment_method") or "online"), json.dumps(body)),
    )
    return {"success": True, "data": res}
