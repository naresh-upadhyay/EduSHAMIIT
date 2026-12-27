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
from app.services.db_pool import call_sp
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
            return FileResponse(
                path=str(candidate),
                media_type=media_type,
                headers={"Cache-Control": "public, max-age=86400"},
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

    bundle["host"] = ctx["host"]
    bundle["active_campus_id"] = cid
    return {"success": True, "data": bundle}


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
    await _ensure_seeded(inst_id)

    data = await call_sp(
        "fn_public_get_navigation",
        "%s::UUID, %s::UUID, %s",
        (inst_id, cid, menu_key),
    )
    return {"success": True, "data": data or {"menu_key": menu_key, "items": []}}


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

    data = await call_sp(
        "fn_public_get_content_list",
        "%s::UUID, %s, %s::UUID, %s, %s, %s::INTEGER",
        (inst_id, ctype, cid, category, search, limit),
    )
    return {"success": True, "data": data or {"items": [], "count": 0}}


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
    row = await call_sp("fn_public_get_news_detail", "%s::UUID, %s", (ctx["institute_id"], slug))
    if not row:
        raise HTTPException(status_code=404, detail="Article not found")
    return {"success": True, "data": row}


@router.get("/events")
async def get_public_events(
    request: Request,
    host: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    limit: int = Query(50, ge=1, le=200),
):
    ctx = await resolve_public_institute(request, host=host)
    data = await call_sp(
        "fn_public_get_events",
        "%s::UUID, %s, %s::INTEGER",
        (ctx["institute_id"], category, limit),
    )
    return {"success": True, "data": data or {"events": [], "count": 0}}


@router.get("/academics")
async def get_public_academics(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    data = await call_sp(
        "fn_public_get_academics",
        "%s::UUID, %s::UUID",
        (ctx["institute_id"], _safe_uuid(campus_id)),
    )
    return {"success": True, "data": data or {}}


@router.get("/admissions")
async def get_public_admissions_bundle(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    data = await call_sp(
        "fn_public_get_admissions",
        "%s::UUID, %s::UUID",
        (ctx["institute_id"], _safe_uuid(campus_id)),
    )
    return {"success": True, "data": data or {}}


@router.get("/facilities")
async def get_public_facilities(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    data = await call_sp(
        "fn_public_get_facilities",
        "%s::UUID, %s::UUID, %s",
        (ctx["institute_id"], _safe_uuid(campus_id), category),
    )
    return {"success": True, "data": data or {"facilities": [], "count": 0}}


@router.get("/campus-life")
async def get_public_campus_life(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    section_type: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    data = await call_sp(
        "fn_public_get_campus_life",
        "%s::UUID, %s::UUID, %s, %s",
        (ctx["institute_id"], _safe_uuid(campus_id), section_type, category),
    )
    return {"success": True, "data": data or {"items": [], "count": 0}}


@router.get("/galleries")
async def get_public_galleries(
    request: Request,
    host: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    academic_session: Optional[str] = Query(None),
):
    ctx = await resolve_public_institute(request, host=host)
    data = await call_sp(
        "fn_public_get_galleries",
        "%s::UUID, %s::UUID, %s, %s",
        (ctx["institute_id"], _safe_uuid(campus_id), category, academic_session),
    )
    return {"success": True, "data": data or {"albums": []}}


@router.get("/galleries/{slug}")
async def get_public_gallery_detail(slug: str, request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    album = await call_sp("fn_public_get_gallery_detail", "%s::UUID, %s", (ctx["institute_id"], slug))
    if not album:
        raise HTTPException(status_code=404, detail="Album not found")
    return {"success": True, "data": album}


@router.get("/contact")
async def get_public_contact_info(request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    data = await call_sp("fn_public_get_contact_info", "%s::UUID", (ctx["institute_id"],))
    return {"success": True, "data": data or {}}


class NewsletterIn(BaseModel):
    email: str = Field(..., min_length=5, max_length=200)


@router.post("/newsletter")
async def subscribe_newsletter(payload: NewsletterIn, request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    email = payload.email.strip().lower()
    if not re.match(r"^[^@\s]+@[^@\s]+\.[^@\s]+$", email):
        raise HTTPException(status_code=400, detail="Please enter a valid email address")
    return await call_sp("fn_public_subscribe_newsletter", "%s::UUID, %s", (ctx["institute_id"], email))


@router.get("/forms/{slug}")
async def get_public_form(slug: str, request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    form = await call_sp("fn_public_get_form", "%s::UUID, %s", (ctx["institute_id"], slug))
    if not form:
        raise HTTPException(status_code=404, detail="Form not found")
    return {"success": True, "data": form}


@router.post("/forms/{slug}/submit")
async def submit_public_form(slug: str, payload: Dict[str, Any], request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    if payload.get("_website") or payload.get("honeypot"):
        return {"success": True, "message": "Thank you! Your submission has been received."}

    sanitized: Dict[str, Any] = {}
    for k, val in payload.items():
        if isinstance(val, str):
            sanitized[k] = _sanitize_html(val)[:4000]
        else:
            sanitized[k] = val

    ip_addr = (request.client.host if request.client else "unknown")[:64]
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
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s",
        (
            ctx["institute_id"],
            _safe_uuid(payload.campus_id),
            payload.event_type[:64],
            payload.page_path[:500],
            (payload.referrer or "")[:500] or None,
            (payload.device_type or "")[:32] or None,
            session_hash,
        ),
    )
    return {"success": True}


@router.get("/sitemap.xml")
async def get_public_sitemap_xml(request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    inst_id = ctx["institute_id"]
    base = f"https://{ctx['host']}"
    static_paths = [
        "/", "/about", "/about/principal-message", "/about/leadership", "/about/journey",
        "/about/accreditations", "/about/policies", "/academics", "/academics/programmes",
        "/academics/grades", "/academics/assessment", "/academics/calendar",
        "/academics/teaching-learning", "/academics/student-support",
        "/admissions", "/admissions/process", "/admissions/eligibility", "/admissions/fees",
        "/admissions/important-dates", "/admissions/downloads", "/admissions/faqs",
        "/admissions/contact", "/admissions/apply", "/admissions/track",
        "/campus-life", "/campus-life/co-curricular", "/campus-life/sports",
        "/campus-life/clubs", "/campus-life/arts-culture", "/campus-life/community-service",
        "/campus-life/trips", "/campus-life/events", "/campus-life/gallery",
        "/campus-life/student-life", "/facilities", "/facilities/classrooms",
        "/facilities/laboratories", "/facilities/library", "/facilities/sports",
        "/facilities/arts-spaces", "/facilities/technology", "/facilities/health-safety",
        "/facilities/transport", "/facilities/cafeteria", "/facilities/campus-security",
        "/news-events", "/careers", "/contact",
    ]
    pages = await call_sp("fn_public_get_sitemap_slugs", "%s::UUID", (inst_id,))
    urls = list(static_paths)
    for p in pages or []:
        s = str(p.get("slug") or "").strip("/")
        if s and f"/{s}" not in urls:
            urls.append(f"/page/{s}")

    items_xml = "\n".join(
        f"  <url><loc>{html.escape(base + u)}</loc></url>" for u in dict.fromkeys(urls)
    )
    xml = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
        f"{items_xml}\n"
        "</urlset>\n"
    )
    return Response(content=xml, media_type="application/xml")


@router.get("/robots.txt", response_class=PlainTextResponse)
async def get_public_robots_txt(request: Request, host: Optional[str] = Query(None)):
    ctx = await resolve_public_institute(request, host=host)
    return PlainTextResponse(
        f"User-agent: *\nAllow: /\nDisallow: /admin\nDisallow: /student\nDisallow: /api/\nSitemap: https://{ctx['host']}/api/v1/public/sitemap.xml\n"
    )
