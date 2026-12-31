"""
Multi-Tenant Enterprise SEO, Bot SSR HTML5 Prerenderer & Instant Indexing Service
==================================================================================
100% Stored-Procedure backed (`fn_public_seo_render_data`, `fn_cms_get_indexnow_payload`,
`fn_public_get_sitemap_slugs`, `fn_public_get_integrations`).
Never trusts client-supplied institute IDs or hardcodes single-tenant branding/URLs.
"""

from __future__ import annotations

import asyncio
import hashlib
import html as htmllib
import json
import os
import re
from datetime import datetime
from typing import Any, Dict, List, Optional
from urllib.parse import unquote

import httpx
from fastapi import Request
from fastapi.responses import HTMLResponse, RedirectResponse, Response

from app.cache.public_response_cache import PUBLIC_CACHE_TTL_SECONDS, invalidate_public_prefix
from app.cache.redis_client import get_redis
from app.services.db_pool import call_sp
from app.services.seo_disk_cache import (
    PUBLIC_CACHE_CONTROL,
    get_snapshot_stats,
    mark_warmed_now,
    purge_snapshots,
    write_snapshot,
)

_SAFE_GA4_RE = re.compile(r"^G-[A-Z0-9]{6,16}$")


def site_origin(request: Optional[Request] = None, resolved_host: Optional[str] = None) -> str:
    """Resolve active public scheme://host dynamically from proxy headers or resolved tenant host."""
    host_raw = ""
    proto = "https"
    if request is not None:
        xfh = (request.headers.get("x-forwarded-host") or "").split(",")[0].strip()
        host_raw = xfh or (request.headers.get("host") or "").strip()
        xfp = (request.headers.get("x-forwarded-proto") or "").split(",")[0].strip().lower()
        if xfp in ("http", "https"):
            proto = xfp
        elif request.url.scheme in ("http", "https"):
            proto = request.url.scheme
    if not host_raw and resolved_host:
        host_raw = resolved_host.strip()
    if not host_raw:
        return ""
    if host_raw.startswith(("localhost", "127.0.0.1")) and proto == "https" and (
        request is not None and request.url.scheme == "http" and not request.headers.get("x-forwarded-proto")
    ):
        proto = "http"
    return f"{proto}://{host_raw}".rstrip("/")


async def invalidate_seo_ssr_cache(
    host_prefix: Optional[str] = None,
    *,
    institute_id: Optional[str] = None,
    purge_cloudflare: bool = True,
) -> Dict[str, Any]:
    """
    Invalidate 24h Redis SSR HTML, XML feeds, public JSON, disk snapshots & CDN cache
    strictly scoped to `host_prefix` and/or `institute_id` so one tenant never wipes another.
    """
    redis_cleared = 0
    disk_cleared = 0
    target_hosts: List[str] = []

    if host_prefix and host_prefix.strip():
        target_hosts = [host_prefix.strip().lower()]
    elif institute_id and str(institute_id).strip():
        target_hosts = await resolve_scope_hosts("institute", str(institute_id).strip())

    if target_hosts:
        for h in target_hosts:
            disk_cleared += purge_snapshots(h)
            redis_cleared += await invalidate_public_prefix(f"pub_edu:host:{h}:")
        # Also sweep local dev fallback snapshot if local testing without custom domain
        if institute_id and "localhost" not in target_hosts:
            disk_cleared += purge_snapshots("localhost")
    elif not institute_id:
        # Global sweep (only permitted when neither host_prefix nor institute_id is set)
        disk_cleared = purge_snapshots(None)

    pub_prefix = f"pub_edu:{institute_id}:" if institute_id else "pub_edu:"
    redis_cleared += await invalidate_public_prefix(pub_prefix)

    if os.environ.get("TESTING") != "1":
        try:
            rc = get_redis()
            if rc is not None:
                patterns: List[str] = []
                if target_hosts:
                    for h in target_hosts:
                        patterns.append(f"seo_ssr:v1:{h}:*")
                        patterns.append(f"seo_feed:v1:*:{h}")
                elif not institute_id:
                    patterns = ["seo_ssr:v1:*", "seo_feed:v1:*"]
                else:
                    patterns = ["seo_ssr:v1:localhost:*", "seo_feed:v1:*:localhost"]
                for pattern in patterns:
                    async for key in rc.scan_iter(match=pattern):
                        await rc.delete(key)
                        redis_cleared += 1
        except Exception:
            pass

    cf_result: Dict[str, Any] = {"skipped": True}
    if purge_cloudflare and os.environ.get("TESTING") != "1" and (target_hosts or not institute_id):
        try:
            from app.services.cloudflare_saas_service import purge_cloudflare_cache_sync

            cf_urls: Optional[List[str]] = None
            if target_hosts:
                cf_urls = []
                for h in target_hosts[:6]:
                    cf_urls.extend([
                        f"https://{h}/sitemap.xml",
                        f"https://{h}/robots.txt",
                        f"https://{h}/rss.xml",
                        f"https://{h}/api/v1/public/website",
                        f"https://{h}/api/admin/system-config/public",
                    ])
            asyncio.create_task(
                asyncio.to_thread(
                    purge_cloudflare_cache_sync,
                    cf_urls[:30] if cf_urls else None,
                    purge_everything=(cf_urls is None),
                )
            )
            cf_result = {"scheduled": True, "scope": target_hosts or ["zone"]}
        except Exception:
            pass

    return {
        "redis_keys_cleared": redis_cleared,
        "disk_snapshots_cleared": disk_cleared,
        "hosts": target_hosts,
        "cloudflare": cf_result,
    }


async def ping_indexnow_for_institute(
    inst_id: str,
    request: Optional[Request] = None,
    slug: Optional[str] = None,
    resolved_host: Optional[str] = None,
) -> Dict[str, Any]:
    """Notify Bing, Yandex, Seznam, Naver & IndexNow ecosystem immediately on publish/update."""
    if os.environ.get("TESTING") == "1":
        return {"attempted": False, "status": "skipped_test_env", "urls": []}

    origin = site_origin(request, resolved_host)
    if not origin:
        return {"attempted": False, "status": "skipped_no_origin", "urls": []}

    # IndexNow rejects non-routable localhost domains; skip silently on local dev
    host_only = origin.split("://", 1)[-1].split("/", 1)[0].split(":", 1)[0].lower()
    if host_only in ("localhost", "127.0.0.1", "0.0.0.0"):
        return {"attempted": False, "status": "skipped_local_host", "urls": []}

    payload_sp = await call_sp(
        "fn_cms_get_indexnow_payload",
        "%s::UUID, %s",
        (inst_id, slug),
    ) or {}
    if not payload_sp.get("enabled", True):
        return {"attempted": False, "status": "disabled", "urls": []}

    key = str(payload_sp.get("key") or "").strip()
    paths = [str(p) for p in (payload_sp.get("paths") or []) if p]
    if not key or not paths:
        return {"attempted": False, "status": "skipped_no_urls", "urls": []}

    url_list = [f"{origin}{p if p.startswith('/') else '/' + p}" for p in paths[:500]]
    netloc = origin.split("://", 1)[-1].split("/", 1)[0]
    body = {
        "host": netloc,
        "key": key,
        "keyLocation": f"{origin}/{key}.txt",
        "urlList": url_list,
    }
    try:
        async with httpx.AsyncClient(timeout=6.0) as client:
            resp = await client.post(
                "https://api.indexnow.org/indexnow",
                json=body,
                headers={"Content-Type": "application/json; charset=utf-8"},
            )
            return {"attempted": True, "status": f"HTTP {resp.status_code}", "urls": url_list}
    except Exception as exc:
        return {"attempted": True, "status": f"Error ({type(exc).__name__})", "urls": url_list}


async def verify_recaptcha_token(
    inst_id: str,
    token: Optional[str],
    remote_ip: Optional[str] = None,
) -> bool:
    """Verify Google reCAPTCHA response token when enabled in tenant CMS Settings."""
    secrets_cfg = await call_sp("fn_cms_get_integration_secrets", "%s::UUID", (inst_id,)) or {}
    ic = secrets_cfg.get("integrations_config") or {}
    rec = ic.get("recaptcha") or {}
    if not rec.get("enabled"):
        return True
    secret_key = str(rec.get("secret_key") or "").strip()
    if not secret_key:
        # Config enabled without secret key: fail safely only if secret present
        return True
    tok = str(token or "").strip()
    if not tok:
        return False
    try:
        async with httpx.AsyncClient(timeout=5.0) as client:
            r = await client.post(
                "https://www.google.com/recaptcha/api/siteverify",
                data={"secret": secret_key, "response": tok, "remoteip": remote_ip or ""},
            )
            if r.status_code != 200:
                return False
            data = r.json()
            return bool(data.get("success"))
    except Exception:
        return False


def _esc(val: Any) -> str:
    return htmllib.escape(str(val) if val is not None else "", quote=True)


def _strip_tags_and_md(text: str) -> str:
    s = re.sub(r"<[^>]+>", " ", text or "")
    s = re.sub(r"[*_`#>\[\]]+", " ", s)
    return re.sub(r"\s+", " ", s).strip()


def _abs_url(origin: str, raw: Optional[str]) -> str:
    val = str(raw or "").strip()
    if not val:
        return ""
    if val.startswith(("http://", "https://")):
        return val
    if origin:
        return f"{origin}{val if val.startswith('/') else '/' + val}"
    return val


async def render_bot_seo_html(
    inst_id: str,
    raw_path: str,
    request: Request,
    resolved_host: Optional[str] = None,
) -> HTMLResponse | RedirectResponse:
    """Render live DB-driven semantic HTML5 + Schema.org JSON-LD + OpenGraph for bots & crawlers."""
    origin = site_origin(request, resolved_host)
    clean_path = "/" + unquote((raw_path or "/").split("?", 1)[0].split("#", 1)[0]).strip("/")
    if clean_path == "//":
        clean_path = "/"
    cache_host = (resolved_host or origin.split("://", 1)[-1] or "default").lower()
    cache_key = f"seo_ssr:v1:{cache_host}:{clean_path}"

    if os.environ.get("TESTING") != "1":
        try:
            rc = get_redis()
            if rc is not None:
                cached = await rc.get(cache_key)
                if cached:
                    cached_str = cached.decode("utf-8") if isinstance(cached, bytes) else str(cached)
                    etag = f'W/"{hashlib.sha1(cached_str.encode("utf-8")).hexdigest()[:20]}"'
                    inm = (request.headers.get("if-none-match") or "").strip()
                    robots_hdr = "noindex, nofollow" if 'name="robots" content="noindex' in cached_str else "index, follow"
                    hdrs = {
                        "X-SEO-Cache": "HIT",
                        "X-Robots-Tag": robots_hdr,
                        "Cache-Control": PUBLIC_CACHE_CONTROL,
                        "ETag": etag,
                    }
                    if inm and (inm == "*" or etag in inm or etag.replace("W/", "") in inm):
                        return Response(status_code=304, headers=hdrs)
                    return HTMLResponse(cached_str, status_code=200, headers=hdrs)
        except Exception:
            pass

    data = await call_sp("fn_public_seo_render_data", "%s::UUID, %s", (inst_id, clean_path)) or {}

    if isinstance(data.get("redirect"), dict) and data["redirect"].get("to_path"):
        redir = data["redirect"]
        to_p = str(redir["to_path"])
        target = to_p if to_p.startswith(("http://", "https://")) else f"{origin}{to_p if to_p.startswith('/') else '/' + to_p}"
        return RedirectResponse(url=target, status_code=int(redir.get("status_code") or 301))

    inst_ctx = await call_sp("fn_public_institute_context", "%s::UUID, %s::UUID", (inst_id, None)) or {}
    if isinstance(inst_ctx, dict) and inst_ctx:
        from app.api.institute_public_website import _localize_payload_recursive
        data = _localize_payload_recursive(data, {str(k): str(v or "") for k, v in inst_ctx.items()})

    inst = data.get("institute") or {}
    org_name = str(inst.get("name") or "Institute Portal").strip()
    tagline = str(inst.get("tagline") or "Learn · Grow · Lead").strip()
    logo_url = _abs_url(origin, inst.get("logo_url"))
    page = data.get("page")
    news_item = data.get("news_item")
    found = bool(data.get("found"))
    integ = data.get("integrations") or {}

    if news_item:
        title = f"{news_item.get('seo_title') or news_item.get('title') or 'News'} | {org_name}"
        desc = str(news_item.get("seo_description") or news_item.get("summary") or f"{org_name} news & updates.")[:300]
        h1 = str(news_item.get("title") or org_name)
        sub = str(news_item.get("summary") or "")
        og_type = "article"
        og_img = _abs_url(origin, news_item.get("image_url") or news_item.get("featured_image_url") or logo_url)
        canon = f"{origin}{clean_path}" if origin else clean_path
        robots = "index, follow, max-snippet:-1, max-image-preview:large, max-video-preview:-1"
        status_code = 200
        kw_str = org_name
    elif page:
        raw_seo_title = str(page.get("seo_title") or "").strip()
        raw_page_title = str(page.get("title") or org_name).strip()
        title = raw_seo_title or (f"{org_name} — {tagline}" if page.get("is_homepage") else f"{raw_page_title} | {org_name}")
        desc = str(
            page.get("seo_description")
            or page.get("subtitle")
            or f"Official website of {org_name}. Admissions, academics, facilities, news, and campus life."
        )[:300]
        h1 = raw_page_title
        sub = str(page.get("subtitle") or tagline)
        og_type = "website"
        og_img = _abs_url(origin, page.get("og_image_url") or page.get("hero_image_url") or logo_url)
        custom_canon = str(page.get("canonical_url") or "").strip()
        canon = _abs_url(origin, custom_canon) if custom_canon else (f"{origin}{'/' if page.get('is_homepage') else clean_path}")
        idx_on = page.get("indexing_enabled", True) is not False
        robots_raw = str(page.get("robots_directive") or "index, follow").strip()
        if not idx_on or "noindex" in robots_raw.lower():
            robots = "noindex, nofollow"
        else:
            robots = f"{robots_raw}, max-snippet:-1, max-image-preview:large, max-video-preview:-1" if "max-snippet" not in robots_raw else robots_raw
        status_code = 200
        kw_str = str(page.get("seo_keywords") or "").strip()
    else:
        title = f"{org_name} — Page Not Found"
        desc = f"Requested page on {org_name} could not be found."
        h1 = "Page Not Found"
        sub = org_name
        og_type = "website"
        og_img = logo_url
        canon = f"{origin}{clean_path}" if origin else clean_path
        robots = "noindex, nofollow"
        status_code = 404
        kw_str = ""

    og_title = str((page or {}).get("og_title") or title)
    og_desc = str((page or {}).get("og_description") or desc)

    # Schema.org JSON-LD Graph
    same_as = [
        str(s.get("url"))
        for s in (inst.get("social_links") or [])
        if isinstance(s, dict) and str(s.get("url") or "").startswith("http")
    ]
    org_node: Dict[str, Any] = {
        "@type": "EducationalOrganization",
        "@id": f"{origin}/#organization" if origin else "#organization",
        "name": org_name,
        "url": origin or "/",
        "description": desc,
    }
    if logo_url:
        org_node["logo"] = logo_url
    if inst.get("email"):
        org_node["email"] = inst["email"]
    if inst.get("phone"):
        org_node["telephone"] = inst["phone"]
    if inst.get("address"):
        org_node["address"] = {"@type": "PostalAddress", "streetAddress": inst["address"]}
    if same_as:
        org_node["sameAs"] = same_as

    graph: List[Dict[str, Any]] = [
        org_node,
        {
            "@type": "WebSite",
            "@id": f"{origin}/#website" if origin else "#website",
            "url": origin or "/",
            "name": org_name,
            "publisher": {"@id": org_node["@id"]},
        },
        {
            "@type": "NewsArticle" if news_item else "WebPage",
            "url": canon,
            "name": title,
            "headline": h1,
            "description": desc,
            "isPartOf": {"@id": f"{origin}/#website" if origin else "#website"},
        },
    ]

    if page and isinstance(page.get("json_ld"), dict) and page["json_ld"]:
        custom_ld = dict(page["json_ld"])
        custom_ld.pop("@context", None)
        graph.append(custom_ld)

    faqs = data.get("faqs") or []
    if faqs and (clean_path.endswith("/faqs") or clean_path == "/" or "faq" in clean_path):
        graph.append({
            "@type": "FAQPage",
            "mainEntity": [
                {
                    "@type": "Question",
                    "name": str(f.get("question") or ""),
                    "acceptedAnswer": {"@type": "Answer", "text": _strip_tags_and_md(str(f.get("answer") or ""))},
                }
                for f in faqs if f.get("question") and f.get("answer")
            ],
        })

    if clean_path != "/" and status_code == 200:
        graph.append({
            "@type": "BreadcrumbList",
            "itemListElement": [
                {"@type": "ListItem", "position": 1, "name": "Home", "item": f"{origin}/" if origin else "/"},
                {"@type": "ListItem", "position": 2, "name": h1, "item": canon},
            ],
        })

    # Semantic Navigation & Page Sections HTML
    nav_html = " | ".join(
        f'<a href="{_esc(n.get("url_path") or "/")}">{_esc(n.get("label") or "")}</a>'
        for n in (data.get("nav_links") or []) if n.get("label") and n.get("url_path")
    )

    sections_html: List[str] = []
    if news_item:
        body_clean = _strip_tags_and_md(str(news_item.get("body_md") or news_item.get("summary") or ""))
        sections_html.append(f"<article><h2>{_esc(h1)}</h2><p>{_esc(body_clean)}</p></article>")
    else:
        for sec in (data.get("sections") or []):
            s_title = str(sec.get("title") or "").strip()
            s_sub = str(sec.get("subtitle") or "").strip()
            s_content = _strip_tags_and_md(str(sec.get("content") or ""))
            cfg = sec.get("config") if isinstance(sec.get("config"), dict) else {}
            parts: List[str] = []
            if s_title:
                parts.append(f"<h2>{_esc(s_title)}</h2>")
            if s_sub:
                parts.append(f"<p><strong>{_esc(s_sub)}</strong></p>")
            for k in ("heading", "subheading", "description", "body", "quote"):
                v = str(cfg.get(k) or "").strip()
                if v and v not in (s_title, s_sub):
                    parts.append(f"<p>{_esc(_strip_tags_and_md(v))}</p>")
            if s_content:
                parts.append(f"<p>{_esc(s_content)}</p>")
            for list_key in ("cards", "items", "features", "stats"):
                arr = cfg.get(list_key)
                if isinstance(arr, list) and arr:
                    li = "".join(
                        f"<li>{_esc(it.get('title') or it.get('label') or '')}: {_esc(_strip_tags_and_md(str(it.get('description') or it.get('value') or '')))}</li>"
                        for it in arr if isinstance(it, dict)
                    )
                    if li:
                        parts.append(f"<ul>{li}</ul>")
            if parts:
                sections_html.append(f"<section>{''.join(parts)}</section>")

    news_links_html = "".join(
        f'<li><a href="/news-events/{_esc(n.get("slug"))}">{_esc(n.get("title"))}</a> — {_esc(n.get("summary") or "")}</li>'
        for n in (data.get("recent_news") or []) if n.get("slug")
    )
    progs_html = "".join(
        f"<li><strong>{_esc(p.get('title'))}</strong> ({_esc(p.get('level') or '')}) — {_esc(p.get('description') or '')}</li>"
        for p in (data.get("programmes") or [])
    )

    verif_tags = []
    if integ.get("google_site_verification"):
        verif_tags.append(f'<meta name="google-site-verification" content="{_esc(integ["google_site_verification"])}"/>')
    if integ.get("bing_site_verification"):
        verif_tags.append(f'<meta name="msvalidate.01" content="{_esc(integ["bing_site_verification"])}"/>')

    ga_id = str(integ.get("ga4_measurement_id") or "").strip()
    ga_script = ""
    if integ.get("ga4_enabled") and _SAFE_GA4_RE.match(ga_id):
        ga_script = (
            f'<script async src="https://www.googletagmanager.com/gtag/js?id={_esc(ga_id)}"></script>'
            f"<script>window.dataLayer=window.dataLayer||[];function gtag(){{dataLayer.push(arguments);}}"
            f"gtag('js',new Date());gtag('config','{_esc(ga_id)}');</script>"
        )

    ld_json = json.dumps({"@context": "https://schema.org", "@graph": graph}, ensure_ascii=False)
    html_doc = f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8"/>
<meta name="viewport" content="width=device-width,initial-scale=1"/>
<title>{_esc(title)}</title>
<meta name="description" content="{_esc(desc)}"/>
{f'<meta name="keywords" content="{_esc(kw_str)}"/>' if kw_str else ''}
<meta name="robots" content="{_esc(robots)}"/>
{chr(10).join(verif_tags)}
<link rel="canonical" href="{_esc(canon)}"/>
<link rel="alternate" type="application/rss+xml" title="{_esc(org_name)} RSS" href="{_esc((origin + '/rss.xml') if origin else '/rss.xml')}"/>
<link rel="sitemap" type="application/xml" title="{_esc(org_name)} Sitemap" href="{_esc((origin + '/sitemap.xml') if origin else '/sitemap.xml')}"/>
<meta property="og:type" content="{_esc(og_type)}"/>
<meta property="og:site_name" content="{_esc(org_name)}"/>
<meta property="og:title" content="{_esc(og_title)}"/>
<meta property="og:description" content="{_esc(og_desc)}"/>
<meta property="og:url" content="{_esc(canon)}"/>
{f'<meta property="og:image" content="{_esc(og_img)}"/>' if og_img else ''}
<meta name="twitter:card" content="summary_large_image"/>
<meta name="twitter:title" content="{_esc(og_title)}"/>
<meta name="twitter:description" content="{_esc(og_desc)}"/>
{f'<meta name="twitter:image" content="{_esc(og_img)}"/>' if og_img else ''}
<script type="application/ld+json">{ld_json}</script>
{ga_script}
</head>
<body>
<header>
  <p><strong>{_esc(org_name)}</strong> — {_esc(tagline)}</p>
  <nav aria-label="Primary Navigation">{nav_html or '<a href="/">Home</a> | <a href="/about">About Us</a> | <a href="/academics">Academics</a> | <a href="/admissions">Admissions</a> | <a href="/facilities">Facilities</a> | <a href="/news-events">News &amp; Events</a> | <a href="/contact">Contact</a>'}</nav>
</header>
<main>
  <h1>{_esc(h1)}</h1>
  <p>{_esc(sub)}</p>
  {''.join(sections_html)}
  {f'<section><h2>Academic Programmes</h2><ul>{progs_html}</ul></section>' if progs_html else ''}
  {f'<section><h2>Latest News &amp; Announcements</h2><ul>{news_links_html}</ul></section>' if news_links_html else ''}
</main>
<footer>
  <p>{_esc(org_name)} · {_esc(inst.get('address') or '')} · {_esc(inst.get('phone') or '')} · {_esc(inst.get('email') or '')}</p>
</footer>
</body>
</html>"""

    x_robots = "noindex, nofollow" if status_code == 404 or robots.startswith("noindex") else "index, follow"
    etag = f'W/"{hashlib.sha1(html_doc.encode("utf-8")).hexdigest()[:20]}"'
    if status_code == 200 and os.environ.get("TESTING") != "1":
        try:
            rc = get_redis()
            if rc is not None:
                await rc.setex(cache_key, PUBLIC_CACHE_TTL_SECONDS, html_doc)
        except Exception:
            pass
    if status_code == 200:
        write_snapshot(cache_host, "ssr", html_doc, route_path=clean_path)

    hdrs = {
        "X-SEO-Cache": "MISS",
        "X-Robots-Tag": x_robots,
        "Cache-Control": PUBLIC_CACHE_CONTROL if status_code == 200 else "no-cache",
        "ETag": etag,
    }
    inm = (request.headers.get("if-none-match") or "").strip()
    if status_code == 200 and inm and (inm == "*" or etag in inm or etag.replace("W/", "") in inm):
        return Response(status_code=304, headers=hdrs)

    return HTMLResponse(
        html_doc,
        status_code=status_code,
        headers=hdrs,
    )


async def resolve_scope_hosts(scope_type: str, scope_id: Optional[str]) -> List[str]:
    """Resolve active custom/portal hostnames strictly scoped to an institute or partner."""
    from app.services.domain_service import normalize_hostname

    hosts: List[str] = []
    seen = set()

    def _add(raw: Any) -> None:
        h = normalize_hostname(raw)
        if h and h not in seen:
            seen.add(h)
            hosts.append(h)

    try:
        if scope_type == "institute" and scope_id:
            res = await call_sp("fn_platform_domains_list", "%s::UUID, NULL, NULL, NULL, %s::BOOLEAN", (scope_id, True)) or {}
            for d in (res.get("domains") or []):
                if isinstance(d, dict) and str(d.get("institute_id") or "") == str(scope_id) and d.get("is_active", True):
                    _add(d.get("domain"))
        elif scope_type == "partner" and scope_id:
            res = await call_sp("fn_platform_domains_list", "NULL, NULL, NULL, %s::UUID, %s::BOOLEAN", (scope_id, False)) or {}
            for d in (res.get("domains") or []):
                if isinstance(d, dict) and d.get("is_active", True):
                    _add(d.get("domain"))
            from app.services.db_pool import exec_sql
            fp_rows = await exec_sql(
                "SELECT LOWER(TRIM(primary_domain)) AS domain FROM public.federated_partners "
                "WHERE id = %s::UUID AND deleted_at IS NULL AND NULLIF(TRIM(COALESCE(primary_domain, '')), '') IS NOT NULL;",
                (scope_id,),
            ) or []
            for r in fp_rows:
                _add(r.get("domain") if isinstance(r, dict) else None)
    except Exception:
        pass
    return hosts


async def purge_scope_public_cache(
    scope_type: str,
    scope_id: Optional[str],
    *,
    explicit_host: Optional[str] = None,
    purge_cloudflare: bool = True,
    warm_cache: bool = True,
    request: Optional[Request] = None,
) -> Dict[str, Any]:
    """Purge L1/L2/Disk/Cloudflare public website caches strictly within the caller's tenant scope."""
    from fastapi import HTTPException
    from app.services.domain_service import invalidate_domain_cache, normalize_hostname

    invalidate_domain_cache()
    scope_hosts = await resolve_scope_hosts(scope_type, scope_id)
    target_hosts: List[str] = scope_hosts

    if explicit_host and explicit_host.strip():
        clean_explicit = normalize_hostname(explicit_host)
        if not clean_explicit:
            raise HTTPException(status_code=400, detail="Invalid host specified")
        if scope_type != "global" and clean_explicit not in scope_hosts:
            raise HTTPException(status_code=403, detail="Access denied: Host does not belong to your tenant scope")
        target_hosts = [clean_explicit]

    total_redis = 0
    total_disk = 0
    if scope_type == "global" and not target_hosts:
        res = await invalidate_seo_ssr_cache(None, purge_cloudflare=purge_cloudflare)
        total_redis += int(res.get("redis_keys_cleared") or 0)
        total_disk += int(res.get("disk_snapshots_cleared") or 0)
    elif target_hosts:
        for idx, h in enumerate(target_hosts):
            res = await invalidate_seo_ssr_cache(
                h,
                institute_id=scope_id if (scope_type == "institute" and idx == 0) else None,
                purge_cloudflare=purge_cloudflare,
            )
            total_redis += int(res.get("redis_keys_cleared") or 0)
            total_disk += int(res.get("disk_snapshots_cleared") or 0)
    else:
        res = await invalidate_seo_ssr_cache(
            None,
            institute_id=scope_id if scope_type == "institute" else None,
            purge_cloudflare=False,
        )
        total_redis += int(res.get("redis_keys_cleared") or 0)
        total_disk += int(res.get("disk_snapshots_cleared") or 0)

    warmed_paths: List[str] = []
    if warm_cache and scope_type == "institute" and scope_id and request is not None:
        warm_targets = target_hosts or ["localhost"]
        for h in warm_targets[:5]:
            try:
                await render_bot_seo_html(scope_id, "/", request, resolved_host=h)
                warmed_paths.append(f"{h}:/")
            except Exception:
                pass
        if warmed_paths:
            mark_warmed_now()

    stats = get_snapshot_stats(target_hosts[0] if len(target_hosts) == 1 else None)
    return {
        "scope_type": scope_type,
        "scope_id": scope_id,
        "hosts": target_hosts,
        "redis_keys_cleared": total_redis,
        "disk_snapshots_cleared": total_disk,
        "warmed_paths": warmed_paths,
        "cloudflare_purge_scheduled": bool(purge_cloudflare and (target_hosts or scope_type == "global")),
        "stats": stats,
    }
