"""
Multi-Tenant Institute Public Website API
=========================================
Strictly resolves the tenant institute from the verified request hostname
(never trusts unauthenticated client-supplied `institute_id`).

100% PostgreSQL Stored-Procedure / Function driven (zero direct SQL queries).
Exposes zero private student data, individual exam results, medical records,
live transport GPS/student routes, or CCTV/security internals.
"""

from __future__ import annotations

import hashlib
import html
import io
import json
import os
import re
import uuid
from pathlib import Path
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, HTTPException, Query, Request
from fastapi.responses import FileResponse, PlainTextResponse, Response
from pydantic import BaseModel, Field
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.pdfgen import canvas

from app.api.contact import _sanitize_html
from app.cache.public_response_cache import PUBLIC_CACHE_TTL_SECONDS, get_or_build_public_json
from app.cache.redis_client import get_redis
from app.services.db_pool import call_sp
from app.services.seo_disk_cache import PUBLIC_CACHE_CONTROL, write_snapshot
from app.services.domain_service import (
    extract_request_hostname,
    is_local_or_ip_host,
    normalize_hostname,
    resolve_tenant_by_host,
)

router = APIRouter(prefix="/public", tags=["Institute Public Website"])

ALLOWED_CONTENT_TYPES = {
    "news",
    "announcement",
    "achievement",
    "testimonial",
    "leadership",
    "principal_message",
    "timeline",
    "accreditation",
    "policy",
    "faq",
    "download",
    "important_date",
    "highlight",
    "teaching_item",
    "support_service",
}

_SAFE_ASSET_NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.\-]{0,120}\.(png|jpg|jpeg|webp|svg)$", re.IGNORECASE)
_ASSET_SEARCH_DIRS = [
    Path("/app/static_public_ui"),
    Path(__file__).resolve().parents[2] / "static_public_ui",
    Path("/app/assets/public_ui"),
    Path(__file__).resolve().parents[2] / "assets" / "public_ui",
]


def _safe_uuid(val: Optional[str]) -> Optional[str]:
    if not val:
        return None
    try:
        return str(uuid.UUID(str(val).strip()))
    except Exception:
        return None


def _sanitize_section_config(section_type: str, cfg: Any) -> Any:
    if not isinstance(cfg, dict):
        return cfg
    out = dict(cfg)
    if section_type == "custom_html_sandbox" and isinstance(out.get("html"), str):
        out["html"] = _sanitize_html(out["html"])
    if isinstance(out.get("body"), str):
        out["body"] = _sanitize_html(out["body"])
    return out


def _localize_text_tokens(val: str, ctx_map: Dict[str, str]) -> str:
    if not val or ("{" not in val and "greenwood" not in val.lower()):
        return val
    res = val
    adm_email = ctx_map.get("admissions_email") or ctx_map.get("email") or ""
    gen_email = ctx_map.get("email") or ""
    web_domain = ctx_map.get("website") or ""
    if adm_email:
        res = re.sub(r"admissions@greenwoodschool\.edu\.in", adm_email, res, flags=re.IGNORECASE)
    if gen_email:
        res = re.sub(r"[A-Za-z0-9._+-]+@greenwoodschool\.edu\.in", gen_email, res, flags=re.IGNORECASE)
    if web_domain:
        res = re.sub(r"greenwoodschool\.edu\.in", web_domain, res, flags=re.IGNORECASE)
    for k, v in ctx_map.items():
        if v is None:
            continue
        res = res.replace(f"{{{{{k}}}}}", str(v))
        res = res.replace(f"{{{k}}}", str(v))
    inst_name = ctx_map.get("institute_name") or ""
    if inst_name and inst_name.lower() != "greenwood public school":
        res = res.replace("Greenwood Public School", inst_name)
        res = re.sub(r"\bGreenwood\b", inst_name, res)
    return res


def _localize_payload_recursive(obj: Any, ctx_map: Dict[str, str]) -> Any:
    if not ctx_map:
        return obj
    if isinstance(obj, str):
        return _localize_text_tokens(obj, ctx_map)
    if isinstance(obj, list):
        return [_localize_payload_recursive(item, ctx_map) for item in obj]
    if isinstance(obj, dict):
        return {k: _localize_payload_recursive(v, ctx_map) for k, v in obj.items()}
    return obj


async def resolve_public_institute(
    request: Request,
    host: Optional[str] = None,
) -> Dict[str, Any]:
    """
    Resolve an active institute strictly from verified hostname/domain mapping.
    Never accepts an unauthenticated client-supplied `institute_id`.
    """
    resolved_host, source = extract_request_hostname(request, explicit_host=host)
    if not resolved_host or is_local_or_ip_host(resolved_host):
        row = await call_sp("fn_public_resolve_local_institute")
        if not isinstance(row, dict) or not row.get("success"):
            raise HTTPException(status_code=404, detail="No active institute configured for this host")
        return {
            "institute_id": row["institute_id"],
            "institute_name": row.get("institute_name") or "",
            "host": resolved_host or "localhost",
            "source": source,
            "is_local": True,
        }

    tenant = await resolve_tenant_by_host(resolved_host)
    if not tenant or not tenant.get("is_active", True):
        raise HTTPException(status_code=404, detail="No active institute website found for this domain")
    if tenant.get("is_partner_domain") or tenant.get("portal_type") in ("partner", "partners_console"):
        raise HTTPException(status_code=404, detail="Host belongs to a partner portal, not an institute website")
    inst_id = tenant.get("institute_id")
    if not inst_id:
        raise HTTPException(status_code=404, detail="Institute mapping incomplete for this domain")
    return {
        "institute_id": str(inst_id),
        "institute_name": tenant.get("institute_name") or "",
        "host": normalize_hostname(tenant.get("domain") or resolved_host),
        "source": source,
        "is_local": False,
    }


async def _ensure_seeded(institute_id: str) -> None:
    await call_sp("fn_public_ensure_seeded", "%s::UUID", (institute_id,))


@router.get("/media-asset/{filename}")
async def get_public_media_asset(filename: str):
    """Serve staged public website images safely with immutable cache headers."""
    clean = (filename or "").strip()
    if not _SAFE_ASSET_NAME.match(clean) or ".." in clean or "/" in clean or "\\" in clean:
        raise HTTPException(status_code=400, detail="Invalid asset name")
    for base_dir in _ASSET_SEARCH_DIRS:
        candidate = (base_dir / clean).resolve()
        if candidate.is_file() and candidate.parent == base_dir.resolve():
            ext = candidate.suffix.lower()
            media_type = {
                ".png": "image/png",
                ".jpg": "image/jpeg",
                ".jpeg": "image/jpeg",
                ".webp": "image/webp",
                ".svg": "image/svg+xml",
            }.get(ext, "application/octet-stream")
            headers = {
                "Cache-Control": "public, max-age=86400",
                "X-Content-Type-Options": "nosniff",
            }
            if media_type == "image/svg+xml":
                headers["Content-Security-Policy"] = "sandbox; default-src 'none'; style-src 'unsafe-inline'"
            return FileResponse(
                path=str(candidate),
                media_type=media_type,
                headers=headers,
            )
    raise HTTPException(status_code=404, detail="Media asset not found")


@router.get("/documents/{doc_name}")
async def download_public_document(
    doc_name: str,
    request: Request,
    host: Optional[str] = Query(None),
):
    """Generate and stream a clean institutional PDF document from DB data."""
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    bundle = await call_sp("fn_public_render_institute_website", "%s::UUID, %s::UUID", (inst_id, None))
    inst = (bundle or {}).get("institute") or {}
    brand = inst.get("name") or ctx["institute_name"] or "Institute"
    address = inst.get("address") or ""
    phone = inst.get("phone") or ""
    email = inst.get("email") or ""

    clean_title = re.sub(r"\.(pdf|doc|docx)$", "", doc_name, flags=re.IGNORECASE).replace("-", " ").title()
    buf = io.BytesIO()
    pdf = canvas.Canvas(buf, pagesize=A4)
    width, height = A4

    pdf.setFillColorRGB(0.043, 0.227, 0.510)
    pdf.rect(0, height - 34 * mm, width, 34 * mm, fill=1, stroke=0)
    pdf.setFillColorRGB(1, 1, 1)
    pdf.setFont("Helvetica-Bold", 18)
    pdf.drawString(18 * mm, height - 16 * mm, brand)
    pdf.setFont("Helvetica", 10)
    pdf.drawString(18 * mm, height - 23 * mm, f"{address}  |  {phone}  |  {email}".strip(" |"))

    pdf.setFillColorRGB(0.06, 0.14, 0.30)
    pdf.setFont("Helvetica-Bold", 16)
    pdf.drawString(18 * mm, height - 50 * mm, clean_title)
    pdf.setFont("Helvetica", 10.5)
    pdf.setFillColorRGB(0.25, 0.30, 0.38)
    pdf.drawString(18 * mm, height - 58 * mm, f"Official Document Published by {brand}")
    pdf.line(18 * mm, height - 62 * mm, width - 18 * mm, height - 62 * mm)

    y = height - 74 * mm
    lines = [
        f"Institution: {brand}",
        f"Document Reference: {doc_name}",
        f"Academic Session: 2025 – 2026 / 2026 – 27",
        "",
        "Overview:",
        f"This official information document is dynamically generated for {brand}.",
        "Please refer to the institute's online Admissions, Academics, and Policies",
        "portals for the latest updates, fee schedules, and submission guidelines.",
        "",
        f"Admissions & Support Contact: {phone} | {email}",
    ]
    for ln in lines:
        pdf.drawString(18 * mm, y, ln)
        y -= 7 * mm

    pdf.showPage()
    pdf.save()
    buf.seek(0)
    safe_dl = re.sub(r"[^A-Za-z0-9_.\-]", "_", doc_name)
    if not safe_dl.lower().endswith(".pdf"):
        safe_dl += ".pdf"
    return Response(
        content=buf.getvalue(),
        media_type="application/pdf",
        headers={"Content-Disposition": f'attachment; filename="{safe_dl}"'},
    )


@router.get("/website")
async def get_public_institute_website(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        bundle = await call_sp(
            "fn_public_render_institute_website",
            "%s::UUID, %s::UUID",
            (inst_id, cid),
        )
        if not isinstance(bundle, dict) or not bundle.get("success"):
            raise HTTPException(status_code=404, detail="Institute website not available")

        hp = bundle.get("homepage") or {}
        if isinstance(hp.get("sections"), list):
            for s in hp["sections"]:
                if isinstance(s, dict):
                    s["config"] = _sanitize_section_config(str(s.get("section_type") or ""), s.get("config"))

        bundle["integrations"] = await call_sp("fn_public_get_integrations", "%s::UUID", (inst_id,)) or {}
        bundle["host"] = ctx["host"]
        bundle["active_campus_id"] = cid
        inst_ctx = await call_sp("fn_public_institute_context", "%s::UUID, %s::UUID", (inst_id, cid)) or {}
        bundle = _localize_payload_recursive(bundle, {str(k): str(v or "") for k, v in inst_ctx.items()})
        return {"success": True, "data": bundle}

    cache_key = f"pub_edu:{inst_id}:website:{ctx['host']}:{cid or 'all'}"
    return await get_or_build_public_json(cache_key, _build, request=request)


@router.get("/navigation")
async def get_public_navigation(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    menu_key: str = Query("header"),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_get_navigation",
            "%s::UUID, %s::UUID, %s",
            (inst_id, cid, menu_key),
        )
        return {"success": True, "data": data or {"menu_key": menu_key, "items": []}}

    cache_key = f"pub_edu:{inst_id}:nav:{menu_key}:{cid or 'all'}"
    return await get_or_build_public_json(cache_key, _build, request=request)


@router.get("/pages/{slug:path}")
async def get_public_page_by_slug(
    slug: str,
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)
    clean_slug = slug.strip("/").lower() or "home"

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        redir = await call_sp("fn_public_get_redirect", "%s::UUID, %s", (inst_id, clean_slug))
        if isinstance(redir, dict) and redir.get("to_path"):
            return {"success": True, "redirect": redir}

        res = await call_sp(
            "fn_public_render_institute_page",
            "%s::UUID, %s, %s::UUID, %s::BOOLEAN",
            (inst_id, clean_slug, cid, False),
        )
        if not isinstance(res, dict) or not res.get("success"):
            raise HTTPException(status_code=404, detail="Page not found")

        for s in res.get("sections") or []:
            if isinstance(s, dict):
                s["config"] = _sanitize_section_config(str(s.get("section_type") or ""), s.get("config"))
        return {"success": True, "data": res}

    cache_key = f"pub_edu:{inst_id}:page:{clean_slug}:{cid or 'all'}"
    return await get_or_build_public_json(cache_key, _build, request=request)


@router.get("/content/{content_type}")
async def get_public_content_list(
    content_type: str,
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    limit: int = Query(50, ge=1, le=200),
):
    ctype = (content_type or "").strip().lower()
    if ctype not in ALLOWED_CONTENT_TYPES:
        raise HTTPException(status_code=400, detail="Unsupported content type")

    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)
    q_sig = hashlib.sha1(f"{category or ''}|{search or ''}|{limit}".encode("utf-8")).hexdigest()[:12]

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_get_content_list",
            "%s::UUID, %s, %s::UUID, %s, %s, %s::INTEGER",
            (inst_id, ctype, cid, category, search, limit),
        )
        return {"success": True, "data": data or {"items": [], "count": 0}}

    return await get_or_build_public_json(f"pub_edu:{inst_id}:content:{ctype}:{cid or 'all'}:{q_sig}", _build, request=request)


@router.get("/news")
async def get_public_news(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    limit: int = Query(30, ge=1, le=100),
):
    return await get_public_content_list("news", request, host=host, campus_id=campus_id, category=category, search=search, limit=limit)


@router.get("/news/{slug}")
async def get_public_news_detail(slug: str, request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    clean_slug = slug.strip().lower()

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        row = await call_sp("fn_public_get_news_detail", "%s::UUID, %s", (inst_id, slug))
        if not row:
            raise HTTPException(status_code=404, detail="Article not found")
        return {"success": True, "data": row}

    return await get_or_build_public_json(f"pub_edu:{inst_id}:news:{clean_slug}", _build, request=request)


@router.get("/events")
async def get_public_events(
    request: Request,
    host: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    limit: int = Query(50, ge=1, le=200),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_get_events",
            "%s::UUID, %s, %s::INTEGER",
            (inst_id, category, limit),
        )
        return {"success": True, "data": data or {"events": [], "count": 0}}

    return await get_or_build_public_json(f"pub_edu:{inst_id}:events:{(category or 'all').lower()}:{limit}", _build, request=request)


@router.get("/academics")
async def get_public_academics(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_get_academics",
            "%s::UUID, %s::UUID",
            (inst_id, cid),
        )
        return {"success": True, "data": data or {}}

    return await get_or_build_public_json(f"pub_edu:{inst_id}:academics:{cid or 'all'}", _build, request=request)


@router.get("/admissions")
async def get_public_admissions_bundle(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_get_admissions",
            "%s::UUID, %s::UUID",
            (inst_id, cid),
        )
        return {"success": True, "data": data or {}}

    return await get_or_build_public_json(f"pub_edu:{inst_id}:admissions:{cid or 'all'}", _build, request=request)


@router.get("/facilities")
async def get_public_facilities(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_get_facilities",
            "%s::UUID, %s::UUID, %s",
            (inst_id, cid, category),
        )
        return {"success": True, "data": data or {"facilities": [], "count": 0}}

    return await get_or_build_public_json(f"pub_edu:{inst_id}:facilities:{cid or 'all'}:{(category or 'all').lower()}", _build, request=request)


@router.get("/campus-life")
async def get_public_campus_life(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    section_type: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_get_campus_life",
            "%s::UUID, %s::UUID, %s, %s",
            (inst_id, cid, section_type, category),
        )
        return {"success": True, "data": data or {"items": [], "count": 0}}

    return await get_or_build_public_json(
        f"pub_edu:{inst_id}:campus_life:{cid or 'all'}:{(section_type or 'all').lower()}:{(category or 'all').lower()}",
        _build,
        request=request,
    )


@router.get("/galleries")
async def get_public_galleries(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    academic_session: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_get_galleries",
            "%s::UUID, %s::UUID, %s, %s",
            (inst_id, cid, category, academic_session),
        )
        return {"success": True, "data": data or {"albums": []}}

    return await get_or_build_public_json(
        f"pub_edu:{inst_id}:galleries:{cid or 'all'}:{(category or 'all').lower()}:{(academic_session or 'all').lower()}",
        _build,
        request=request,
    )


@router.get("/galleries/{slug}")
async def get_public_gallery_detail(slug: str, request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        album = await call_sp("fn_public_get_gallery_detail", "%s::UUID, %s", (inst_id, slug))
        if not album:
            raise HTTPException(status_code=404, detail="Album not found")
        return {"success": True, "data": album}

    return await get_or_build_public_json(f"pub_edu:{inst_id}:gallery:{slug.strip().lower()}", _build, request=request)


@router.get("/contact")
async def get_public_contact_info(request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp("fn_public_get_contact_info", "%s::UUID", (inst_id,))
        return {"success": True, "data": data or {}}

    return await get_or_build_public_json(f"pub_edu:{inst_id}:contact", _build, request=request)


class NewsletterIn(BaseModel):
    email: str = Field(..., min_length=5, max_length=200)
    recaptcha_token: Optional[str] = Field(None, max_length=4000)


@router.post("/newsletter")
async def subscribe_newsletter(payload: NewsletterIn, request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    ip_addr = (request.client.host if request.client else "")[:64]
    from app.services.seo_ssr_service import verify_recaptcha_token
    if not await verify_recaptcha_token(ctx["institute_id"], payload.recaptcha_token, ip_addr):
        raise HTTPException(status_code=400, detail="reCAPTCHA verification failed. Please retry.")
    email = payload.email.strip().lower()
    if not re.match(r"^[^@\s]+@[^@\s]+\.[^@\s]+$", email):
        raise HTTPException(status_code=400, detail="Please enter a valid email address")
    return await call_sp("fn_public_subscribe_newsletter", "%s::UUID, %s", (ctx["institute_id"], email))


@router.get("/forms/{slug}")
async def get_public_form(slug: str, request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    await _ensure_seeded(ctx["institute_id"])
    form = await call_sp("fn_public_get_form", "%s::UUID, %s", (ctx["institute_id"], slug))
    if not form:
        raise HTTPException(status_code=404, detail="Form not found")
    return {"success": True, "data": form}


@router.post("/forms/{slug}/submit")
async def submit_public_form(slug: str, payload: Dict[str, Any], request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    if payload.get("_website") or payload.get("honeypot"):
        return {"success": True, "message": "Thank you! Your submission has been received."}

    ip_addr = (request.client.host if request.client else "unknown")[:64]
    from app.services.seo_ssr_service import verify_recaptcha_token
    if not await verify_recaptcha_token(ctx["institute_id"], payload.get("recaptcha_token"), ip_addr):
        raise HTTPException(status_code=400, detail="reCAPTCHA verification failed. Please retry.")

    sanitized: Dict[str, Any] = {}
    for k, val in payload.items():
        if k in ("recaptcha_token", "_website", "honeypot"):
            continue
        if isinstance(val, str):
            sanitized[k] = _sanitize_html(val)[:4000]
        else:
            sanitized[k] = val

    res = await call_sp(
        "fn_public_submit_form",
        "%s::UUID, %s, %s::JSONB, %s",
        (ctx["institute_id"], slug, json.dumps(sanitized), ip_addr),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error") or "Form submission failed")
    return res


class AnalyticsEventIn(BaseModel):
    event_type: str = Field("page_view", max_length=64)
    page_path: str = Field("/", max_length=500)
    referrer: Optional[str] = Field(None, max_length=500)
    device_type: Optional[str] = Field(None, max_length=32)
    campus_id: Optional[str] = None
    duration_ms: Optional[int] = Field(None, ge=0, le=86400000)
    is_bounce: Optional[bool] = None


@router.post("/analytics/event")
async def track_public_analytics_event(payload: AnalyticsEventIn, request: Request, host: Optional[str] = Query(None)):
    try:
        ctx = await resolve_public_institute(request, host=host)
    except HTTPException:
        return {"success": True, "ignored": True}
    ip_addr = request.client.host if request.client else ""
    ua = request.headers.get("user-agent", "")
    session_hash = hashlib.sha256(f"{ctx['institute_id']}:{ip_addr}:{ua}".encode()).hexdigest()[:24]
    await call_sp(
        "fn_public_track_analytics",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s, %s::INTEGER, %s::BOOLEAN",
        (
            ctx["institute_id"],
            _safe_uuid(payload.campus_id),
            payload.event_type[:64],
            payload.page_path[:500],
            (payload.referrer or "")[:500] or None,
            (payload.device_type or "")[:32] or None,
            session_hash,
            payload.duration_ms,
            payload.is_bounce,
        ),
    )
    return {"success": True}


@router.get("/sitemap.xml")
async def get_public_sitemap_xml(request: Request, host: Optional[str] = Query(None)):
    from app.services.seo_ssr_service import site_origin
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cache_host = (ctx["host"] or "default").lower()
    cache_key = f"seo_feed:v1:sitemap:{cache_host}"

    if os.environ.get("TESTING") != "1":
        try:
            rc = get_redis()
            if rc is not None:
                cached = await rc.get(cache_key)
                if cached:
                    xml_str = cached.decode("utf-8") if isinstance(cached, bytes) else str(cached)
                    etag = f'W/"{hashlib.sha1(xml_str.encode("utf-8")).hexdigest()[:20]}"'
                    inm = (request.headers.get("if-none-match") or "").strip()
                    hdrs = {"Cache-Control": PUBLIC_CACHE_CONTROL, "ETag": etag, "X-SEO-Cache": "HIT"}
                    if inm and (inm == "*" or etag in inm or etag.replace("W/", "") in inm):
                        return Response(status_code=304, headers=hdrs)
                    return Response(content=xml_str, media_type="application/xml", headers=hdrs)
        except Exception:
            pass

    base = site_origin(request, ctx["host"]) or f"https://{ctx['host']}"
    pages = await call_sp("fn_public_get_sitemap_slugs", "%s::UUID", (inst_id,)) or []

    seen = set()
    entries = []
    for p in pages:
        raw_slug = str(p.get("slug") or "/").strip()
        rel = "/" if raw_slug in ("", "/", "home") else ("/" + raw_slug.strip("/"))
        if rel in seen:
            continue
        seen.add(rel)
        upd = str(p.get("updated_at") or "")[:10]
        prio = str(p.get("priority") or ("1.0" if rel == "/" else "0.85"))
        freq = "daily" if rel == "/" else "weekly"
        lastmod_xml = f"<lastmod>{html.escape(upd)}</lastmod>" if len(upd) == 10 else ""
        entries.append(
            f"  <url><loc>{html.escape(base + rel)}</loc>{lastmod_xml}<changefreq>{freq}</changefreq><priority>{html.escape(prio)}</priority></url>"
        )

    xml = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
        + "\n".join(entries)
        + "\n</urlset>\n"
    )
    if os.environ.get("TESTING") != "1":
        try:
            rc = get_redis()
            if rc is not None:
                await rc.setex(cache_key, PUBLIC_CACHE_TTL_SECONDS, xml)
        except Exception:
            pass
    write_snapshot(cache_host, "sitemap", xml)
    etag = f'W/"{hashlib.sha1(xml.encode("utf-8")).hexdigest()[:20]}"'
    hdrs = {"Cache-Control": PUBLIC_CACHE_CONTROL, "ETag": etag, "X-SEO-Cache": "MISS"}
    inm = (request.headers.get("if-none-match") or "").strip()
    if inm and (inm == "*" or etag in inm or etag.replace("W/", "") in inm):
        return Response(status_code=304, headers=hdrs)
    return Response(content=xml, media_type="application/xml", headers=hdrs)


@router.get("/robots.txt", response_class=PlainTextResponse)
async def get_public_robots_txt(request: Request, host: Optional[str] = Query(None)):
    from app.services.seo_ssr_service import site_origin
    ctx = await resolve_public_institute(request, host=host)
    cache_host = (ctx["host"] or "default").lower()
    cache_key = f"seo_feed:v1:robots:{cache_host}"

    if os.environ.get("TESTING") != "1":
        try:
            rc = get_redis()
            if rc is not None:
                cached = await rc.get(cache_key)
                if cached:
                    txt = cached.decode("utf-8") if isinstance(cached, bytes) else str(cached)
                    return PlainTextResponse(
                        txt,
                        headers={"Cache-Control": PUBLIC_CACHE_CONTROL, "X-SEO-Cache": "HIT"},
                    )
        except Exception:
            pass

    base = site_origin(request, ctx["host"]) or f"https://{ctx['host']}"
    body = (
        "User-agent: *\n"
        "Allow: /\n"
        "Disallow: /admin/\n"
        "Disallow: /admin\n"
        "Disallow: /student/\n"
        "Disallow: /teacher/\n"
        "Disallow: /staff/\n"
        "Disallow: /partners/\n"
        "Disallow: /login\n"
        "Disallow: /api/\n"
        "Disallow: /auth/\n"
        "Disallow: /rest/\n\n"
        "User-agent: AhrefsBot\nCrawl-delay: 10\n\n"
        "User-agent: SemrushBot\nCrawl-delay: 10\n\n"
        "User-agent: PetalBot\nCrawl-delay: 10\n\n"
        "User-agent: MJ12bot\nCrawl-delay: 10\n\n"
        "User-agent: DotBot\nCrawl-delay: 10\n\n"
        f"Sitemap: {base}/sitemap.xml\n"
    )
    if os.environ.get("TESTING") != "1":
        try:
            rc = get_redis()
            if rc is not None:
                await rc.setex(cache_key, PUBLIC_CACHE_TTL_SECONDS, body)
        except Exception:
            pass
    write_snapshot(cache_host, "robots", body)
    return PlainTextResponse(
        body,
        headers={"Cache-Control": PUBLIC_CACHE_CONTROL, "X-SEO-Cache": "MISS"},
    )


@router.get("/rss.xml")
async def get_public_rss_xml(request: Request, host: Optional[str] = Query(None)):
    from app.services.seo_ssr_service import site_origin
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cache_host = (ctx["host"] or "default").lower()
    cache_key = f"seo_feed:v1:rss:{cache_host}"

    if os.environ.get("TESTING") != "1":
        try:
            rc = get_redis()
            if rc is not None:
                cached = await rc.get(cache_key)
                if cached:
                    rss_str = cached.decode("utf-8") if isinstance(cached, bytes) else str(cached)
                    etag = f'W/"{hashlib.sha1(rss_str.encode("utf-8")).hexdigest()[:20]}"'
                    inm = (request.headers.get("if-none-match") or "").strip()
                    hdrs = {"Cache-Control": PUBLIC_CACHE_CONTROL, "ETag": etag, "X-SEO-Cache": "HIT"}
                    if inm and (inm == "*" or etag in inm or etag.replace("W/", "") in inm):
                        return Response(status_code=304, headers=hdrs)
                    return Response(content=rss_str, media_type="application/rss+xml", headers=hdrs)
        except Exception:
            pass

    base = site_origin(request, ctx["host"]) or f"https://{ctx['host']}"
    data = await call_sp("fn_public_seo_render_data", "%s::UUID, %s", (inst_id, "/")) or {}
    inst = data.get("institute") or {}
    org_name = str(inst.get("name") or ctx["institute_name"] or "Institute Portal")
    news = data.get("recent_news") or []
    items_xml = []
    for n in news:
        slug = str(n.get("slug") or "").strip("/")
        if not slug:
            continue
        link = f"{base}/news-events/{slug}"
        pub_s = str(n.get("published_at") or "")
        pub_tag = f"<pubDate>{html.escape(pub_s)}</pubDate>" if pub_s else ""
        items_xml.append(
            f"  <item><title>{html.escape(str(n.get('title') or ''))}</title>"
            f"<link>{html.escape(link)}</link><guid isPermaLink=\"true\">{html.escape(link)}</guid>"
            f"<description>{html.escape(str(n.get('summary') or ''))}</description>{pub_tag}</item>"
        )
    rss = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom">\n'
        "<channel>\n"
        f"  <title>{html.escape(org_name)} — News &amp; Announcements</title>\n"
        f"  <link>{html.escape(base + '/news-events')}</link>\n"
        f'  <atom:link href="{html.escape(base + "/rss.xml")}" rel="self" type="application/rss+xml"/>\n'
        f"  <description>Latest official news, circulars and academic updates from {html.escape(org_name)}.</description>\n"
        + "\n".join(items_xml)
        + "\n</channel>\n</rss>\n"
    )
    if os.environ.get("TESTING") != "1":
        try:
            rc = get_redis()
            if rc is not None:
                await rc.setex(cache_key, PUBLIC_CACHE_TTL_SECONDS, rss)
        except Exception:
            pass
    write_snapshot(cache_host, "rss", rss)
    etag = f'W/"{hashlib.sha1(rss.encode("utf-8")).hexdigest()[:20]}"'
    hdrs = {"Cache-Control": PUBLIC_CACHE_CONTROL, "ETag": etag, "X-SEO-Cache": "MISS"}
    inm = (request.headers.get("if-none-match") or "").strip()
    if inm and (inm == "*" or etag in inm or etag.replace("W/", "") in inm):
        return Response(status_code=304, headers=hdrs)
    return Response(content=rss, media_type="application/rss+xml", headers=hdrs)


@router.get("/indexnow-key.txt", response_class=PlainTextResponse)
@router.get("/indexnow-key/{key_candidate}.txt", response_class=PlainTextResponse)
async def get_public_indexnow_key(
    request: Request,
    key_candidate: Optional[str] = None,
    host: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    integ = await call_sp("fn_public_get_integrations", "%s::UUID", (ctx["institute_id"],)) or {}
    actual_key = str(integ.get("indexnow_key") or "").strip()
    if not actual_key:
        raise HTTPException(status_code=404, detail="IndexNow key not configured")
    if key_candidate and key_candidate.strip() != actual_key:
        raise HTTPException(status_code=404, detail="Not found")
    write_snapshot(ctx["host"], "indexnow", actual_key)
    return PlainTextResponse(actual_key, headers={"Cache-Control": PUBLIC_CACHE_CONTROL})


@router.get("/seo-render")
async def seo_bot_render_endpoint(
    request: Request,
    path: str = Query("/"),
    host: Optional[str] = Query(None),
):
    from app.services.seo_ssr_service import render_bot_seo_html
    ctx = await resolve_public_institute(request, host=host)
    return await render_bot_seo_html(ctx["institute_id"], path, request, resolved_host=ctx["host"])


# =============================================================================
# Public Announcements, Achievements, Academic Achievements & Birthdays APIs
# =============================================================================
class PublicBirthdayWishPayload(BaseModel):
    student_profile_id: Optional[str] = None
    campus_id: Optional[str] = None
    sender_name: str = Field(..., min_length=2, max_length=100)
    sender_role: str = Field("Well-wisher", max_length=60)
    message: str = Field(..., min_length=2, max_length=500)


async def _localize_public_data(inst_id: str, cid: Optional[str], data: Any) -> Any:
    inst_ctx = await call_sp("fn_public_institute_context", "%s::UUID, %s::UUID", (inst_id, cid)) or {}
    if isinstance(inst_ctx, dict) and inst_ctx:
        return _localize_payload_recursive(data, {str(k): str(v or "") for k, v in inst_ctx.items()})
    return data


@router.get("/announcements")
async def get_public_announcements_listing(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    academic_session: Optional[str] = Query(None),
    month: Optional[int] = Query(None, ge=1, le=12),
    search: Optional[str] = Query(None),
    sort: str = Query("latest"),
    page: int = Query(1, ge=1),
    page_size: int = Query(5, ge=1, le=50),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)
    q_sig = hashlib.sha1(f"{category or ''}|{academic_session or ''}|{month or ''}|{search or ''}|{sort}|{page}|{page_size}".encode("utf-8")).hexdigest()[:12]

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_list_announcements",
            "%s::UUID, %s::UUID, %s, %s, %s::INTEGER, %s, %s, %s::INTEGER, %s::INTEGER",
            (inst_id, cid, category, academic_session, month, search, sort, page, page_size),
        ) or {}
        localized = await _localize_public_data(inst_id, cid, data)
        return {"success": True, "data": localized}

    return await get_or_build_public_json(f"pub_edu:{inst_id}:ann_list:{cid or 'all'}:{q_sig}", _build, request=request)


@router.get("/announcements/{slug}")
async def get_public_announcement_detail(
    slug: str,
    request: Request,
    host: Optional[str] = Query(None),
    increment_view: bool = Query(True),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    clean_slug = slug.strip().lower()

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_get_announcement_by_slug",
            "%s::UUID, %s, %s::BOOLEAN",
            (inst_id, slug, False),
        ) or {}
        if not data.get("found"):
            raise HTTPException(status_code=404, detail="Announcement not found")
        localized = await _localize_public_data(inst_id, None, data)
        return {"success": True, "data": localized}

    return await get_or_build_public_json(f"pub_edu:{inst_id}:ann_detail:{clean_slug}", _build, request=request)


@router.get("/achievements/categories")
async def get_public_achievement_categories(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_list_achievements",
            "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::INTEGER, %s::INTEGER, %s, %s, %s::INTEGER, %s::INTEGER",
            (inst_id, cid, None, None, None, None, None, None, None, "latest", 1, 1),
        ) or {}
        return {
            "success": True,
            "data": {
                "categories": data.get("categories", []),
                "levels": data.get("levels", []),
                "statistics": data.get("statistics", {}),
                "academic_statistics": data.get("academic_statistics", {}),
            },
        }

    return await get_or_build_public_json(f"pub_edu:{inst_id}:ach_cats:{cid or 'all'}", _build, request=request)


@router.get("/achievements/statistics")
async def get_public_achievement_statistics(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)

    async def _build() -> Dict[str, Any]:
        data = await call_sp(
            "fn_public_list_achievements",
            "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::INTEGER, %s::INTEGER, %s, %s, %s::INTEGER, %s::INTEGER",
            (inst_id, cid, None, None, None, None, None, None, None, "latest", 1, 1),
        ) or {}
        return {
            "success": True,
            "data": {
                "statistics": data.get("statistics", {}),
                "academic_statistics": data.get("academic_statistics", {}),
                "categories": data.get("categories", []),
            },
        }

    return await get_or_build_public_json(f"pub_edu:{inst_id}:ach_stats:{cid or 'all'}", _build, request=request)


@router.get("/achievements")
async def get_public_achievements_listing(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    level: Optional[str] = Query(None),
    class_grade: Optional[str] = Query(None),
    academic_session: Optional[str] = Query(None),
    month: Optional[int] = Query(None, ge=1, le=12),
    year: Optional[int] = Query(None, ge=2000, le=2100),
    search: Optional[str] = Query(None),
    sort: str = Query("latest"),
    page: int = Query(1, ge=1),
    page_size: int = Query(9, ge=1, le=60),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)
    q_sig = hashlib.sha1(
        f"{category or ''}|{level or ''}|{class_grade or ''}|{academic_session or ''}|{month or ''}|{year or ''}|{search or ''}|{sort}|{page}|{page_size}".encode("utf-8")
    ).hexdigest()[:12]

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_list_achievements",
            "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::INTEGER, %s::INTEGER, %s, %s, %s::INTEGER, %s::INTEGER",
            (inst_id, cid, category, level, class_grade, academic_session, month, year, search, sort, page, page_size),
        ) or {}
        localized = await _localize_public_data(inst_id, cid, data)
        return {"success": True, "data": localized}

    return await get_or_build_public_json(f"pub_edu:{inst_id}:ach_list:{cid or 'all'}:{q_sig}", _build, request=request)


@router.get("/achievements/{slug}")
async def get_public_achievement_detail(
    slug: str,
    request: Request,
    host: Optional[str] = Query(None),
    increment_view: bool = Query(True),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    clean_slug = slug.strip().lower()

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_get_achievement_by_slug",
            "%s::UUID, %s, %s::BOOLEAN",
            (inst_id, slug, False),
        ) or {}
        if not data.get("found"):
            raise HTTPException(status_code=404, detail="Achievement not found")
        localized = await _localize_public_data(inst_id, None, data)
        return {"success": True, "data": localized}

    return await get_or_build_public_json(f"pub_edu:{inst_id}:ach_detail:{clean_slug}", _build, request=request)


@router.get("/birthdays")
async def get_public_birthdays(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    month: Optional[int] = Query(None, ge=1, le=12),
    year: Optional[int] = Query(None, ge=2000, le=2100),
    client_date: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    cid = _safe_uuid(campus_id)
    safe_cdate = client_date if (client_date and re.match(r"^\d{4}-\d{2}-\d{2}$", client_date.strip())) else None

    async def _build() -> Dict[str, Any]:
        await _ensure_seeded(inst_id)
        data = await call_sp(
            "fn_public_get_birthdays",
            "%s::UUID, %s::UUID, %s::INTEGER, %s::INTEGER, %s::DATE",
            (inst_id, cid, month, year, safe_cdate),
        ) or {}
        localized = await _localize_public_data(inst_id, cid, data)
        return {"success": True, "data": localized}

    return await get_or_build_public_json(
        f"pub_edu:{inst_id}:birthdays:{cid or 'all'}:{month or 'cur'}:{year or 'cur'}:{safe_cdate or 'today'}",
        _build,
        request=request,
        redis_ttl=3600,
    )


@router.post("/birthdays/wishes")
async def post_public_birthday_wish(
    payload: PublicBirthdayWishPayload,
    request: Request,
    host: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    try:
        res = await call_sp(
            "fn_public_send_birthday_wish",
            "%s::UUID, %s::UUID, %s::UUID, %s, %s, %s",
            (
                inst_id,
                _safe_uuid(payload.campus_id),
                _safe_uuid(payload.student_profile_id),
                html.escape(payload.sender_name.strip()),
                html.escape(payload.sender_role.strip()),
                html.escape(payload.message.strip()),
            ),
        )
        return {"success": True, "data": res or {}}
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))

