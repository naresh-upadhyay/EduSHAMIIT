"""
Multi-Tenant Custom Domain Service, Dynamic Hosting Detector & DNS/TLS Prober
=============================================================================
- Detects the active server IPv4 and hosting domain dynamically (zero hardcoded
  host/IP assumptions, so the stack can move cleanly across servers/domains).
- Generates GitHub-Pages-style DNS instructions (CNAME/A + TXT) per domain.
- Resolves live DNS records (system resolver + DoH fallback) and probes HTTPS/TLS.
- Synchronizes Nginx static portal routing maps without container rebuilds.
- Enforces strict domain-to-institute login & session isolation across tenants.
"""

from __future__ import annotations

import asyncio
import ipaddress
import os
import re
import socket
import ssl
import time
import urllib.parse
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import httpx
from fastapi import HTTPException, Request

from app.services.db_pool import call_sp, exec_sql_sync

_HOST_CACHE: Dict[str, Tuple[Dict[str, Any], float]] = {}
_ALLOWED_ORIGINS_CACHE: Dict[str, Any] = {"ts": 0.0, "hosts": set()}
_PUBLIC_IP_CACHE: Dict[str, Any] = {"ts": 0.0, "ip": ""}
_PUBLIC_IPV6_CACHE: Dict[str, Any] = {"ts": 0.0, "ip": ""}
_PARTNER_MANIFEST_CACHE: Dict[str, Any] = {"ts": 0.0, "items": []}

_TENANT_CACHE_TTL = 15.0
_PUBLIC_IP_TTL = 600.0
_PARTNER_MANIFEST_TTL = 30.0

_DOMAIN_RE = re.compile(
    r"^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$"
)
_PARENTS = Path(__file__).resolve().parents
_DEFAULT_LOCAL_MAP = (
    (_PARENTS[4] if len(_PARENTS) > 4 else _PARENTS[-1])
    / "volumes"
    / "assets"
    / "nginx_domains"
    / "portal_map.conf"
)
_PORTAL_MAP_PATH = Path(
    os.environ.get(
        "NGINX_PORTAL_MAP_PATH",
        "/app/assets/nginx_domains/portal_map.conf"
        if os.path.exists("/app/assets")
        else str(_DEFAULT_LOCAL_MAP),
    )
)


def normalize_hostname(raw: Optional[str]) -> str:
    """Normalize a URL, origin, or host header into a clean lowercase hostname."""
    if not raw:
        return ""
    val = str(raw).strip().lower()
    if "," in val:
        val = val.split(",")[0].strip()
    if "://" in val:
        try:
            parsed = urllib.parse.urlparse(val)
            val = parsed.hostname or val
        except Exception:
            val = val.split("://", 1)[1]
    val = val.split("/", 1)[0].split("?", 1)[0].strip()
    if val.startswith("[") and "]" in val:
        val = val[1 : val.index("]")]
    elif ":" in val:
        val = val.split(":", 1)[0]
    return val.rstrip(".")


def is_local_or_ip_host(host: str) -> bool:
    """Return True for localhost, *.localhost, testserver, loopback, or raw IP literals."""
    h = normalize_hostname(host)
    if (
        not h
        or h in ("localhost", "testserver", "testclient", "edushamiit-api", "api", "nginx", "caddy")
        or h.endswith(".localhost")
    ):
        return True
    try:
        ipaddress.ip_address(h)
        return True
    except ValueError:
        return False


def get_partner_portal_hosts() -> List[str]:
    """
    Return normalized non-gateway hostnames explicitly configured in env.
    Never hardcodes `edu.shamiit.com`, `academic.shamiit.com`, `partners.shamiit.com`,
    or `platform.shamiit.com` — every partner/institute domain MUST belong to an active tenant.
    """
    gateway_hosts = {
        "shamiit.com",
        "www.shamiit.com",
        "master.shamiit.com",
        "eduapi.shamiit.com",
        "edu.shamiit.com",
        "academic.shamiit.com",
        "partners.shamiit.com",
        "platform.shamiit.com",
    }
    hosts: set[str] = set()
    for env_key in ("PARTNER_PORTAL_HOSTS", "PLATFORM_UI_HOSTS", "PLATFORM_HOSTNAMES"):
        for raw in (os.environ.get(env_key, "")).split(","):
            nh = normalize_hostname(raw)
            if nh and not is_local_or_ip_host(nh) and nh not in gateway_hosts:
                hosts.add(nh)
    return sorted(hosts)


def is_reserved_platform_host(host: str) -> bool:
    """Block binding localhost, raw IPs, API gateway hosts, or Master HQ hosts to a single institute."""
    h = normalize_hostname(host)
    if not h or is_local_or_ip_host(h):
        return True
    if h.startswith("eduapi.") or h.startswith("api.") or h.startswith("panel.") or h.startswith("master."):
        return True
    explicit_platform_hosts = {
        "shamiit.com",
        "www.shamiit.com",
        "master.shamiit.com",
        "eduapi.shamiit.com",
        *get_partner_portal_hosts(),
    }
    for env_key in ("PARTNER_PORTAL_HOSTS", "PLATFORM_HOSTNAMES", "PLATFORM_UI_HOSTS", "PLATFORM_PUBLIC_DOMAIN"):
        for x in (os.environ.get(env_key, "")).split(","):
            nx = normalize_hostname(x)
            if nx and nx not in ("partners.shamiit.com", "platform.shamiit.com", "edu.shamiit.com", "academic.shamiit.com"):
                explicit_platform_hosts.add(nx)
    for env_url in (
        os.environ.get("SITE_URL"),
        os.environ.get("SUPABASE_PUBLIC_URL"),
        os.environ.get("API_EXTERNAL_URL"),
        os.environ.get("LIVEKIT_PUBLIC_URL"),
    ):
        if env_url:
            nh = normalize_hostname(env_url)
            if nh:
                explicit_platform_hosts.add(nh)
    return h in explicit_platform_hosts


def extract_request_hostname(request: Request, explicit_host: Optional[str] = None) -> Tuple[str, str]:
    """
    Determine the UI domain initiating a request.
    Returns (hostname, source) where browser-controlled `origin` / `referer`
    take strict precedence over spoofable custom headers for security checks.
    """
    origin = normalize_hostname(request.headers.get("origin"))
    if origin and not is_local_or_ip_host(origin):
        return origin, "origin"

    referer = normalize_hostname(request.headers.get("referer"))
    if referer and not is_local_or_ip_host(referer):
        return referer, "referer"

    if explicit_host:
        eh = normalize_hostname(explicit_host)
        if eh:
            return eh, "explicit"

    tenant_hdr = normalize_hostname(
        request.headers.get("x-tenant-host") or request.headers.get("X-Tenant-Host")
    )
    if tenant_hdr and not is_local_or_ip_host(tenant_hdr):
        return tenant_hdr, "x-tenant-host"

    fwd_host = normalize_hostname(request.headers.get("x-forwarded-host"))
    if fwd_host:
        return fwd_host, "x-forwarded-host"

    host_hdr = normalize_hostname(request.headers.get("host"))
    if host_hdr:
        return host_hdr, "host"

    return origin or referer or "", "fallback"


_EDU_EPOCH_FILE = Path("/tmp/edushamiit_domain_cache.epoch")
_EDU_MANIFEST_FILE = Path("/tmp/edushamiit_partner_manifest.json")
_WORKER_EPOCH: List[str] = [""]


def _read_epoch_marker() -> str:
    try:
        if _EDU_EPOCH_FILE.exists():
            return _EDU_EPOCH_FILE.read_text(encoding="utf-8").strip()
    except Exception:
        pass
    return ""


def _bump_epoch_marker() -> None:
    marker = str(time.time_ns())
    _WORKER_EPOCH[0] = marker
    try:
        tmp = Path(f"/tmp/edushamiit_domain_cache.epoch.{os.getpid()}")
        tmp.write_text(marker, encoding="utf-8")
        tmp.replace(_EDU_EPOCH_FILE)
    except Exception:
        pass


def _sync_worker_domain_cache() -> None:
    cur = _read_epoch_marker()
    if cur and cur != _WORKER_EPOCH[0]:
        _HOST_CACHE.clear()
        _ALLOWED_ORIGINS_CACHE["ts"] = 0.0
        _ALLOWED_ORIGINS_CACHE["hosts"] = set()
        if _EDU_MANIFEST_FILE.exists():
            try:
                import json as _json
                payload = _json.loads(_EDU_MANIFEST_FILE.read_text(encoding="utf-8"))
                if isinstance(payload, dict) and isinstance(payload.get("items"), list):
                    _PARTNER_MANIFEST_CACHE["items"] = payload["items"]
                    _PARTNER_MANIFEST_CACHE["ts"] = float(payload.get("ts") or time.time())
            except Exception:
                pass
        _WORKER_EPOCH[0] = cur


def invalidate_domain_cache() -> None:
    _HOST_CACHE.clear()
    _ALLOWED_ORIGINS_CACHE["ts"] = 0.0
    _ALLOWED_ORIGINS_CACHE["hosts"] = set()
    _bump_epoch_marker()


def _detect_server_public_ip_sync() -> str:
    """Detect the server's live public IPv4 dynamically without hardcoding."""
    env_ip = (os.environ.get("PLATFORM_PUBLIC_IP") or "").strip()
    if env_ip:
        return env_ip

    now = time.time()
    if _PUBLIC_IP_CACHE["ip"] and (now - _PUBLIC_IP_CACHE["ts"] < _PUBLIC_IP_TTL):
        return _PUBLIC_IP_CACHE["ip"]

    detected = ""
    # Skip external network echo during isolated pytest runs when TESTING=1
    if os.environ.get("TESTING") != "1":
        for endpoint in ("https://api.ipify.org", "https://ifconfig.me/ip", "https://checkip.amazonaws.com"):
            try:
                with httpx.Client(timeout=1.5) as client:
                    resp = client.get(endpoint)
                cand = (resp.text or "").strip()
                ip_obj = ipaddress.ip_address(cand)
                if ip_obj.version == 4 and not ip_obj.is_private and not ip_obj.is_loopback:
                    detected = cand
                    break
            except Exception:
                continue

    if not detected:
        # Try resolving configured public URLs (e.g. SUPABASE_PUBLIC_URL / API_EXTERNAL_URL)
        for candidate_url in (
            os.environ.get("PLATFORM_PUBLIC_DOMAIN"),
            os.environ.get("LIVEKIT_PUBLIC_URL"),
            os.environ.get("SUPABASE_PUBLIC_URL"),
            os.environ.get("API_EXTERNAL_URL"),
        ):
            host = normalize_hostname(candidate_url)
            if host and not is_local_or_ip_host(host):
                try:
                    ips = socket.gethostbyname_ex(host)[2]
                    for ip_str in ips:
                        ip_obj = ipaddress.ip_address(ip_str)
                        if ip_obj.version == 4 and not ip_obj.is_private:
                            detected = ip_str
                            break
                    if detected:
                        break
                except Exception:
                    continue

    if not detected:
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
                s.connect(("8.8.8.8", 80))
                detected = s.getsockname()[0]
        except Exception:
            detected = "127.0.0.1"

    _PUBLIC_IP_CACHE["ip"] = detected
    _PUBLIC_IP_CACHE["ts"] = now
    return detected


def _resolve_a_records_sync(host: str) -> List[str]:
    if not host:
        return []
    try:
        infos = socket.getaddrinfo(host, None, socket.AF_INET, socket.SOCK_STREAM)
        ips = sorted({item[4][0] for item in infos if item[4]})
        return ips
    except Exception:
        return []


def _resolve_aaaa_records_sync(host: str) -> List[str]:
    if not host:
        return []
    try:
        infos = socket.getaddrinfo(host, None, socket.AF_INET6, socket.SOCK_STREAM)
        ips = sorted({item[4][0].split("%")[0] for item in infos if item[4]})
        return ips
    except Exception:
        return []


def _detect_server_public_ipv6_sync(platform_host: str = "") -> str:
    env_ip6 = (os.environ.get("PLATFORM_PUBLIC_IPV6") or "").strip()
    if env_ip6:
        return env_ip6
    now = time.time()
    if _PUBLIC_IPV6_CACHE["ip"] and (now - _PUBLIC_IPV6_CACHE["ts"] < _PUBLIC_IP_TTL):
        return _PUBLIC_IPV6_CACHE["ip"]
    detected = ""
    if platform_host and not is_local_or_ip_host(platform_host):
        v6s = _resolve_aaaa_records_sync(platform_host)
        for cand in v6s:
            try:
                ip_obj = ipaddress.ip_address(cand)
                if ip_obj.version == 6 and not ip_obj.is_private and not ip_obj.is_loopback:
                    detected = cand
                    break
            except ValueError:
                continue
    _PUBLIC_IPV6_CACHE["ip"] = detected
    _PUBLIC_IPV6_CACHE["ts"] = now
    return detected


def _doh_lookup_sync(domain: str, rtype: str) -> List[str]:
    """Query public DNS-over-HTTPS (no extra binary dependencies) for live CNAME/A/TXT records."""
    if os.environ.get("TESTING") == "1" or not domain:
        return []
    for url in (
        f"https://cloudflare-dns.com/dns-query?name={urllib.parse.quote(domain)}&type={rtype}",
        f"https://dns.google/resolve?name={urllib.parse.quote(domain)}&type={rtype}",
    ):
        try:
            with httpx.Client(timeout=2.5) as client:
                r = client.get(url, headers={"Accept": "application/dns-json"})
            if r.status_code == 200:
                answers = r.json().get("Answer") or []
                vals: List[str] = []
                for ans in answers:
                    data = str(ans.get("data") or "").strip().strip('"').rstrip(".")
                    if data:
                        vals.append(data)
                if vals:
                    return vals
        except Exception:
            continue
    return []


def get_dynamic_hosting_info(request: Optional[Request] = None) -> Dict[str, Any]:
    """
    Compute live platform hosting coordinates dynamically from the active HTTP
    request and server environment, never hardcoding a fixed domain or IP.
    """
    server_ip = _detect_server_public_ip_sync()

    req_host = ""
    req_scheme = "https"
    if request is not None:
        req_host, _ = extract_request_hostname(request)
        req_scheme = (
            (request.headers.get("x-forwarded-proto") or request.url.scheme or "https")
            .split(",")[0]
            .strip()
            .lower()
        )

    env_domain = normalize_hostname(os.environ.get("PLATFORM_PUBLIC_DOMAIN"))
    gateway_host = normalize_hostname(
        os.environ.get("PLATFORM_CNAME_TARGET")
        or os.environ.get("PLATFORM_EDGE_CNAME")
        or os.environ.get("SUPABASE_PUBLIC_URL")
        or os.environ.get("API_EXTERNAL_URL")
    )

    platform_host = (
        env_domain
        or (req_host if req_host and not is_local_or_ip_host(req_host) else "")
        or gateway_host
        or req_host
        or server_ip
    )

    platform_ips = _resolve_a_records_sync(platform_host) if platform_host and not is_local_or_ip_host(platform_host) else []
    gateway_ips = _resolve_a_records_sync(gateway_host) if gateway_host and not is_local_or_ip_host(gateway_host) else []

    platform_points_to_this_server = bool(server_ip and server_ip in platform_ips)
    gateway_points_to_this_server = bool(server_ip and server_ip in gateway_ips)

    explicit_cname = normalize_hostname(
        os.environ.get("PLATFORM_CNAME_TARGET") or os.environ.get("PLATFORM_EDGE_CNAME")
    )
    if explicit_cname:
        cname_target = explicit_cname
    elif platform_host and not is_local_or_ip_host(platform_host) and (
        platform_points_to_this_server or not platform_ips or not gateway_points_to_this_server
    ):
        cname_target = platform_host
    elif gateway_host and not is_local_or_ip_host(gateway_host) and gateway_points_to_this_server:
        cname_target = gateway_host
    else:
        cname_target = platform_host or server_ip

    cname_target_points_to_server = bool(
        (cname_target == platform_host and platform_points_to_this_server)
        or (cname_target == gateway_host and gateway_points_to_this_server)
    )

    platform_ipv6s = _resolve_aaaa_records_sync(platform_host) if platform_host and not is_local_or_ip_host(platform_host) else []
    server_ipv6 = _detect_server_public_ipv6_sync(platform_host)

    return {
        "platform_host": platform_host,
        "platform_origin": f"{req_scheme}://{platform_host}" if platform_host else "",
        "gateway_host": gateway_host,
        "server_public_ip": server_ip,
        "server_public_ipv6": server_ipv6,
        "platform_resolved_ips": platform_ips,
        "platform_resolved_ipv6s": platform_ipv6s,
        "cname_target": cname_target,
        "platform_points_to_server": platform_points_to_this_server,
        "cname_target_points_to_server": cname_target_points_to_server,
        "https_automation": "letsencrypt_edge_and_caddy",
        "portal_endpoints": {
            "admin_login_path": "/login",
            "academic_login_path": "/login",
            "health_path": "/health",
        },
    }


def split_domain_parts(domain: str) -> Tuple[str, str, bool]:
    """
    Split domain into (record_name, root_domain, is_apex).
    Handles both standard TLDs (institute.com) and 2-level ccTLDs (institute.edu.in, institute.co.uk).
    """
    clean = normalize_hostname(domain)
    labels = clean.split(".") if clean else []
    if len(labels) <= 2:
        return "@", clean, True
    second_level_suffixes = {
        "co.in", "edu.in", "ac.in", "org.in", "net.in", "gov.in",
        "co.uk", "ac.uk", "org.uk", "edu.au", "com.au", "co.za",
    }
    tail2 = ".".join(labels[-2:])
    if tail2 in second_level_suffixes and len(labels) == 3:
        return "@", clean, True
    if tail2 in second_level_suffixes and len(labels) > 3:
        return ".".join(labels[:-3]), ".".join(labels[-3:]), False
    return ".".join(labels[:-2]), ".".join(labels[-2:]), False


def build_dns_instructions(
    domain: str,
    hosting_info: Dict[str, Any],
    verification_token: str = "",
) -> Dict[str, Any]:
    """Return dynamic, provider-ready DNS records tailored for subdomain vs apex domains."""
    clean = normalize_hostname(domain)
    record_host, root_domain, is_apex = split_domain_parts(clean)
    server_ip = hosting_info.get("server_public_ip") or ""
    cname_target = hosting_info.get("cname_target") or ""
    cname_ready = bool(hosting_info.get("cname_target_points_to_server"))
    gateway_host = hosting_info.get("gateway_host") or ""
    gateway_differs = bool(gateway_host and gateway_host != cname_target and hosting_info.get("platform_points_to_server") is False)

    records: List[Dict[str, Any]] = []
    if is_apex:
        records.append({
            "role": "primary",
            "type": "A",
            "name": "@",
            "fqdn": clean,
            "value": server_ip or "<server-ip>",
            "ttl": "300 / Auto",
            "note": f"Points your apex domain directly to the EduSHAMIIT ingress server ({server_ip}).",
        })
        records.append({
            "role": "recommended_www",
            "type": "CNAME",
            "name": "www",
            "fqdn": f"www.{clean}",
            "value": clean,
            "ttl": "300 / Auto",
            "note": "Optional alias so www traffic routes identically.",
        })
    else:
        primary_cname = gateway_host if (gateway_differs and server_ip in _resolve_a_records_sync(gateway_host)) else cname_target
        records.append({
            "role": "primary",
            "type": "CNAME",
            "name": record_host,
            "fqdn": clean,
            "value": primary_cname or server_ip,
            "ttl": "300 / Auto",
            "note": (
                f"Point subdomain '{record_host}' to {primary_cname}. Works across DNS moves without updating every institute."
                if cname_ready or primary_cname == gateway_host
                else f"Once {primary_cname} points to {server_ip}, CNAME resolves automatically; or use the A record below immediately."
            ),
        })
        if server_ip:
            records.append({
                "role": "fallback_a" if cname_ready else "recommended_immediate_a",
                "type": "A",
                "name": record_host,
                "fqdn": clean,
                "value": server_ip,
                "ttl": "300 / Auto",
                "note": f"Direct IPv4 mapping to current host ({server_ip}). Activates HTTPS immediately even with Cloudflare proxy off.",
            })

    if verification_token:
        txt_name = "_edushamiit-verify" if is_apex else f"_edushamiit-verify.{record_host}"
        records.append({
            "role": "ownership_txt",
            "type": "TXT",
            "name": txt_name,
            "fqdn": f"_edushamiit-verify.{clean}",
            "value": f"edushamiit-verify={verification_token}",
            "ttl": "300 / Auto",
            "note": "Verifies domain ownership even when proxied behind Cloudflare/CDN.",
        })

    return {
        "domain": clean,
        "root_domain": root_domain,
        "record_host": record_host,
        "is_apex": is_apex,
        "server_public_ip": server_ip,
        "cname_target": cname_target,
        "cname_target_ready": cname_ready,
        "records": records,
    }


def _default_gateway_ip() -> Optional[str]:
    """Read the Linux container default gateway IP so host services are reachable without extra_hosts."""
    try:
        route_path = Path("/proc/net/route")
        if not route_path.exists():
            return None
        for line in route_path.read_text(encoding="utf-8").splitlines()[1:]:
            parts = line.strip().split()
            if len(parts) >= 3 and parts[1] == "00000000":
                gw_hex = parts[2]
                if len(gw_hex) == 8:
                    octets = [str(int(gw_hex[i : i + 2], 16)) for i in (6, 4, 2, 0)]
                    return ".".join(octets)
    except Exception:
        return None
    return None


def _discover_ssl_agent_urls() -> List[str]:
    urls: List[str] = []
    explicit = (os.environ.get("SSL_AGENT_URL") or "").strip().rstrip("/")
    if explicit:
        urls.append(explicit)
    urls.append("http://host.docker.internal:8899")
    gw = _default_gateway_ip()
    if gw:
        urls.append(f"http://{gw}:8899")
    urls.append("http://127.0.0.1:8899")
    seen: List[str] = []
    for u in urls:
        if u and u not in seen:
            seen.append(u)
    return seen


def _probe_trusted_https_cert_sync(domain: str, timeout_sec: float = 4.5) -> Dict[str, Any]:
    """Check if `https://<domain>:443` presents a valid CA-trusted cert AND actually routes to EduSHAMIIT."""
    try:
        ctx = ssl.create_default_context()
        with socket.create_connection((domain, 443), timeout=timeout_sec) as sock:
            with ctx.wrap_socket(sock, server_hostname=domain) as ssock:
                cert = ssock.getpeercert() or {}
                issuer_parts = []
                for rdn in cert.get("issuer") or ():
                    for k, v in rdn:
                        if k in ("organizationName", "commonName"):
                            issuer_parts.append(str(v))
                routing_ok = False
                route_err = ""
                try:
                    with httpx.Client(timeout=timeout_sec, verify=True, follow_redirects=False) as client:
                        hr = client.get(f"https://{domain}/api/health")
                    ct = (hr.headers.get("content-type") or "").lower()
                    if hr.status_code == 200 and "json" in ct:
                        routing_ok = True
                    else:
                        route_err = f"HTTPS port reachable, but https://{domain}/api/health returned {hr.status_code} ({ct or 'unknown'}) instead of EduSHAMIIT gateway"
                except Exception as exc:
                    route_err = f"HTTPS edge health check failed: {exc}"
                return {
                    "valid": True,
                    "routing_ok": routing_ok,
                    "route_error": route_err,
                    "issuer": ", ".join(issuer_parts) or "Let's Encrypt",
                    "not_after": str(cert.get("notAfter") or ""),
                }
    except Exception as exc:
        return {"valid": False, "routing_ok": False, "error": str(exc)}


def provision_ssl_via_edge_agent_sync(
    domain: str,
    email: Optional[str] = None,
    force: bool = False,
) -> Dict[str, Any]:
    """Issue a real Let's Encrypt certificate via host SSL agent and reload Nginx ssl_certs.map."""
    if os.environ.get("TESTING") == "1":
        return {"success": False, "tls_status": "pending", "error": "Skipped during TESTING=1"}

    secret = (os.environ.get("SSL_AGENT_SECRET") or os.environ.get("MASTER_SYNC_SECRET") or "").strip()
    acme_email = (email or os.environ.get("ACME_EMAIL") or "admin@shamiit.com").strip()
    payload = {"domain": domain, "email": acme_email, "force": bool(force)}
    last_agent_err = ""

    for base in _discover_ssl_agent_urls():
        try:
            with httpx.Client(timeout=95.0) as client:
                r = client.post(
                    f"{base}/ssl/issue",
                    json=payload,
                    headers={"X-SSL-Agent-Secret": secret},
                )
            data = r.json() if r.headers.get("content-type", "").startswith("application/json") else {}
            if r.status_code == 200 and data.get("success"):
                return {
                    "success": True,
                    "tls_status": "active",
                    "issuer": data.get("issuer") or "Let's Encrypt",
                    "not_after": data.get("not_after") or "",
                    "message": data.get("message") or f"Let's Encrypt SSL active for {domain}",
                }
            if data.get("error"):
                last_agent_err = str(data.get("error"))
                if r.status_code in (400, 422):
                    return {"success": False, "tls_status": "error", "error": last_agent_err}
        except Exception:
            continue

    caddy_https_port = int(os.environ.get("CADDY_HTTPS_INTERNAL_PORT", "8448"))
    for host_addr, port_num in (("caddy", 443), ("127.0.0.1", caddy_https_port)):
        try:
            ctx = ssl._create_unverified_context()
            with socket.create_connection((host_addr, port_num), timeout=15.0) as sock:
                with ctx.wrap_socket(sock, server_hostname=domain) as ssock:
                    if ssock.getpeercert(binary_form=True):
                        return {
                            "success": True,
                            "tls_status": "active",
                            "issuer": "ACME On-Demand TLS",
                            "not_after": "",
                            "message": f"On-Demand TLS activated for {domain}",
                        }
        except Exception:
            continue

    return {
        "success": False,
        "tls_status": "error" if last_agent_err else "pending",
        "error": last_agent_err or "Edge SSL Agent unreachable and external HTTPS verification pending.",
    }


async def verify_domain_dns_and_tls(
    domain_row: Dict[str, Any],
    hosting_info: Dict[str, Any],
    *,
    auto_ssl: bool = True,
    force_ssl: bool = False,
    acme_email: Optional[str] = None,
) -> Dict[str, Any]:
    """Run live DNS (A, AAAA, CNAME, TXT) + Let's Encrypt SSL provisioning & HTTPS probes."""
    domain = normalize_hostname(domain_row.get("domain"))
    domain_id = str(domain_row.get("id") or "")
    server_ip = str(hosting_info.get("server_public_ip") or "").strip()
    server_ipv6 = str(hosting_info.get("server_public_ipv6") or "").strip()
    cname_target = normalize_hostname(hosting_info.get("cname_target"))
    gateway_host = normalize_hostname(hosting_info.get("gateway_host"))
    token = str(domain_row.get("verification_token") or "").strip()
    enforce_https = bool(domain_row.get("enforce_https", True))

    def _probe_sync() -> Tuple[str, str, List[str], Optional[str], Optional[str], str, str, str]:
        ips = _resolve_a_records_sync(domain)
        doh_ips = _doh_lookup_sync(domain, "A")
        for ip in doh_ips:
            if ip not in ips:
                ips.append(ip)
        ipv6s = _resolve_aaaa_records_sync(domain)
        cnames = [normalize_hostname(c) for c in _doh_lookup_sync(domain, "CNAME") if normalize_hostname(c)]
        resolved_cname = cnames[0] if cnames else None
        txts = _doh_lookup_sync(f"_edushamiit-verify.{domain}", "TXT")
        txt_matched = bool(token and any(f"edushamiit-verify={token}" in t for t in txts))

        dns_points_here = bool(
            (server_ip and server_ip in ips)
            or (server_ipv6 and server_ipv6 in ipv6s)
            or (resolved_cname and resolved_cname in {c for c in (cname_target, gateway_host) if c})
        )

        last_error = None
        if dns_points_here or txt_matched:
            dns_status = "verified"
            if not dns_points_here and txt_matched:
                last_error = f"TXT verified (CDN/Proxy active), awaiting direct origin traffic to {server_ip}"
        elif ips or ipv6s or resolved_cname:
            dns_status = "error"
            got = ", ".join(ips or ipv6s) if (ips or ipv6s) else resolved_cname
            last_error = f"DNS resolves to {got}, expected {server_ip or cname_target}"
        else:
            dns_status = "pending"
            last_error = f"Waiting for DNS propagation (no A/CNAME record found yet for {domain})"

        tls_status = "pending"
        cert_issuer = ""
        cert_expires_at = ""
        ssl_message = ""

        # Auto-register & query Cloudflare for SaaS (Custom Hostnames) when configured in Vault
        cf_res: Dict[str, Any] = {}
        if enforce_https and os.environ.get("TESTING") != "1":
            try:
                from app.services.cloudflare_saas_service import (
                    ensure_custom_hostname_sync,
                    get_custom_hostname_status_sync,
                )
                cf_res = ensure_custom_hostname_sync(domain) if auto_ssl else get_custom_hostname_status_sync(domain)
                if cf_res.get("configured") and cf_res.get("active"):
                    dns_status = "verified"
                    tls_status = "active"
                    last_error = None
                    cert_issuer = cert_issuer or "Cloudflare Universal / SaaS Edge SSL"
                    ssl_message = f"Protected by Cloudflare for SaaS & SSL active ({domain})."
                elif cf_res.get("configured") and cf_res.get("success") and not ssl_message:
                    cf_st = cf_res.get("status") or "pending"
                    cf_ssl = cf_res.get("ssl_status") or "pending"
                    if cf_st == "active":
                        dns_status = "verified"
                    ssl_message = f"Cloudflare SaaS status: hostname={cf_st}, ssl={cf_ssl}."
                elif cf_res.get("configured") and cf_res.get("error") and not ssl_message:
                    ssl_message = f"Cloudflare SaaS notice: {cf_res['error']}"
            except Exception:
                pass

        # Support Cloudflare/CDN proxied domains where DNS A record points to proxy edge IPs
        # (not directly to server_ip) yet HTTPS already terminates with a valid cert and routes here.
        if tls_status != "active" and not dns_points_here and (ips or ipv6s or resolved_cname) and enforce_https and os.environ.get("TESTING") != "1":
            proxied_cert = None if force_ssl else _probe_trusted_https_cert_sync(domain)
            if proxied_cert and proxied_cert.get("valid") and proxied_cert.get("routing_ok"):
                dns_status = "verified"
                tls_status = "active"
                last_error = None
                cert_issuer = str(proxied_cert.get("issuer") or "Cloudflare / Let's Encrypt")
                cert_expires_at = str(proxied_cert.get("not_after") or "")
                ssl_message = f"Live via CDN/proxy with valid SSL ({cert_issuer})."

        if tls_status != "active" and dns_points_here and enforce_https and os.environ.get("TESTING") != "1":
            live_cert = None if force_ssl else _probe_trusted_https_cert_sync(domain)
            if live_cert and live_cert.get("valid") and live_cert.get("routing_ok"):
                tls_status = "active"
                cert_issuer = str(live_cert.get("issuer") or "Let's Encrypt")
                cert_expires_at = str(live_cert.get("not_after") or "")
                ssl_message = f"Valid SSL certificate active ({cert_issuer})."
            elif auto_ssl:
                issued = provision_ssl_via_edge_agent_sync(domain, email=acme_email, force=force_ssl)
                if issued.get("success"):
                    cert_issuer = str(issued.get("issuer") or "Let's Encrypt")
                    cert_expires_at = str(issued.get("not_after") or "")
                    verify_live = _probe_trusted_https_cert_sync(domain)
                    if verify_live.get("valid") and verify_live.get("routing_ok"):
                        tls_status = "active"
                        ssl_message = str(issued.get("message") or f"Let's Encrypt SSL active for {domain}")
                    elif issued.get("tls_status") == "active" and not verify_live.get("route_error"):
                        tls_status = "active"
                        ssl_message = str(issued.get("message") or f"Let's Encrypt SSL active for {domain}")
                    else:
                        tls_status = "error"
                        err_txt = str(verify_live.get("route_error") or verify_live.get("error") or "Edge proxy did not route to EduSHAMIIT")
                        ssl_message = err_txt
                        last_error = f"DNS verified, routing/SSL issue: {err_txt}"
                else:
                    tls_status = str(issued.get("tls_status") or "error")
                    err_txt = str(issued.get("error") or "SSL provisioning failed")
                    ssl_message = err_txt
                    last_error = f"DNS verified, SSL setup issue: {err_txt}"
            elif live_cert and live_cert.get("valid") and not live_cert.get("routing_ok"):
                tls_status = "error"
                err_txt = str(live_cert.get("route_error") or f"https://{domain} is intercepted by another web vhost")
                ssl_message = err_txt
                last_error = err_txt
        elif not dns_points_here and auto_ssl and force_ssl:
            ssl_message = last_error or f"Point A/CNAME DNS record for {domain} to {server_ip} before issuing SSL."

        return dns_status, tls_status, ips, resolved_cname, last_error, cert_issuer, cert_expires_at, ssl_message

    dns_status, tls_status, ips, resolved_cname, last_error, cert_issuer, cert_expires_at, ssl_message = await asyncio.to_thread(_probe_sync)

    if domain_id:
        import json as _json
        await asyncio.to_thread(
            exec_sql_sync,
            "SELECT public.fn_platform_domain_update_probe(%s::UUID, %s, %s, %s::JSONB, %s, %s)",
            (domain_id, dns_status, tls_status, _json.dumps(ips), resolved_cname, last_error),
            True,
        )
        invalidate_domain_cache()

    return {
        "dns_status": dns_status,
        "tls_status": tls_status,
        "resolved_ips": ips,
        "resolved_cname": resolved_cname,
        "last_error": last_error,
        "cert_issuer": cert_issuer,
        "cert_expires_at": cert_expires_at,
        "ssl_message": ssl_message,
        "ssl_provider": "lets_encrypt" if tls_status == "active" else None,
    }


def _master_control_plane_url() -> str:
    return (os.environ.get("MASTER_CONTROL_PLANE_URL") or "https://shamiit.com").rstrip("/")


def fetch_partner_domains_manifest_sync(force: bool = False) -> List[Dict[str, Any]]:
    """Fetch active Partner custom domains from SHAMIIT Master Control Plane."""
    _sync_worker_domain_cache()
    if os.environ.get("TESTING") == "1":
        return list(_PARTNER_MANIFEST_CACHE.get("items") or [])
    now = time.time()
    if not force and (now - float(_PARTNER_MANIFEST_CACHE.get("ts") or 0.0) < _PARTNER_MANIFEST_TTL):
        return list(_PARTNER_MANIFEST_CACHE.get("items") or [])
    base = _master_control_plane_url()
    if not base:
        return list(_PARTNER_MANIFEST_CACHE.get("items") or [])
    try:
        with httpx.Client(timeout=2.5) as client:
            r = client.get(f"{base}/api/public/partner-domains-manifest")
        if r.status_code == 200:
            items = ((r.json().get("data") or {}).get("domains")) or []
            if isinstance(items, list):
                _PARTNER_MANIFEST_CACHE["items"] = items
                _PARTNER_MANIFEST_CACHE["ts"] = now
                return items
    except Exception:
        pass
    return list(_PARTNER_MANIFEST_CACHE.get("items") or [])


def set_partner_manifest_cache(items: List[Dict[str, Any]]) -> None:
    now = time.time()
    clean_items = list(items or [])
    _PARTNER_MANIFEST_CACHE["items"] = clean_items
    _PARTNER_MANIFEST_CACHE["ts"] = now
    try:
        import json as _json
        tmp = Path(f"/tmp/edushamiit_partner_manifest.json.{os.getpid()}")
        tmp.write_text(_json.dumps({"ts": now, "items": clean_items}), encoding="utf-8")
        tmp.replace(_EDU_MANIFEST_FILE)
    except Exception:
        pass
    _bump_epoch_marker()


def resolve_tenant_by_host_sync(raw_host: Optional[str]) -> Optional[Dict[str, Any]]:
    """Synchronously resolve an incoming host to a registered Institute or Partner domain (15s TTL cache)."""
    _sync_worker_domain_cache()
    host = normalize_hostname(raw_host)
    if not host or is_local_or_ip_host(host):
        return None

    now = time.time()
    cached = _HOST_CACHE.get(host)
    if cached and (now - cached[1] < _TENANT_CACHE_TTL):
        return cached[0] if cached[0].get("matched") else None

    res: Dict[str, Any] = {"matched": False}
    try:
        rows = exec_sql_sync(
            "SELECT public.fn_public_resolve_domain_tenant(%s) AS res;",
            (host,),
            fetch=True,
        )
        res = (rows[0].get("res") if rows else None) or {"matched": False}
    except Exception:
        res = {"matched": False}

    if not res.get("matched") and os.environ.get("TESTING") != "1":
        # Check federated Partner custom domains from SHAMIIT Company Control Plane
        base = _master_control_plane_url()
        master_responded = False
        if base:
            try:
                with httpx.Client(timeout=2.5) as client:
                    r = client.get(f"{base}/api/public/partner-by-host", params={"host": host})
                if r.status_code == 200:
                    master_responded = True
                    payload = r.json().get("data") or {}
                    if (
                        payload.get("is_tenant_domain")
                        and (payload.get("is_partner_domain") or payload.get("portal_type") == "partner")
                        and bool(payload.get("is_active", True))
                    ):
                        res = {**payload, "matched": True}
                    else:
                        # Purge any stale local federated_partners row for this unregistered/revoked host
                        try:
                            exec_sql_sync(
                                "UPDATE public.federated_partners SET primary_domain = NULL, updated_at = NOW() WHERE LOWER(TRIM(COALESCE(primary_domain, ''))) = LOWER(%s);",
                                (host,),
                                fetch=False,
                            )
                        except Exception:
                            pass
            except Exception:
                pass
        if not master_responded and not res.get("matched"):
            # Fallback to local federated_partners table ONLY if Master was unreachable
            try:
                fp_rows = exec_sql_sync(
                    """
                    SELECT id::text AS partner_id, company_name, partner_code, status, primary_domain, branding
                    FROM public.federated_partners
                    WHERE deleted_at IS NULL
                      AND LOWER(COALESCE(status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
                      AND LOWER(TRIM(COALESCE(primary_domain, ''))) = LOWER(%s)
                    LIMIT 1;
                    """,
                    (host,),
                    fetch=True,
                )
                if fp_rows:
                    fp = fp_rows[0]
                    res = {
                        "matched": True,
                        "is_tenant_domain": True,
                        "is_partner_domain": True,
                        "portal_type": "partner",
                        "is_active": True,
                        "enforce_https": True,
                        "partner_id": fp.get("partner_id"),
                        "institute_id": fp.get("partner_id"),
                        "company_name": fp.get("company_name"),
                        "institute_name": fp.get("company_name"),
                        "partner_code": fp.get("partner_code"),
                        "subscription_status": fp.get("status"),
                        "domain": fp.get("primary_domain") or host,
                        "branding": fp.get("branding") or {},
                    }
            except Exception:
                pass

    _HOST_CACHE[host] = (res, now)
    return res if isinstance(res, dict) and res.get("matched") else None


async def resolve_tenant_by_host(raw_host: Optional[str]) -> Optional[Dict[str, Any]]:
    return await asyncio.to_thread(resolve_tenant_by_host_sync, raw_host)


def is_origin_allowed_by_domain_registry_sync(origin: Optional[str]) -> bool:
    """Allow CORS dynamically ONLY for configured portal hosts and active registered Partner/Institute domains."""
    _sync_worker_domain_cache()
    host = normalize_hostname(origin)
    if not host:
        return False
    if host in get_partner_portal_hosts():
        return True
    now = time.time()
    if now - float(_ALLOWED_ORIGINS_CACHE.get("ts") or 0.0) > 30.0:
        try:
            rows = exec_sql_sync(
                """
                SELECT LOWER(TRIM(domain)) AS d
                FROM public.institute_domains d
                JOIN public.institutes s ON s.id = d.institute_id
                LEFT JOIN public.federated_partners fp ON fp.id = s.partner_id
                WHERE d.is_active = TRUE
                  AND s.deleted_at IS NULL
                  AND LOWER(COALESCE(s.subscription_status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
                  AND (s.partner_id IS NULL OR (fp.id IS NOT NULL AND fp.deleted_at IS NULL AND LOWER(COALESCE(fp.status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')))
                UNION
                SELECT LOWER(REGEXP_REPLACE(SPLIT_PART(REGEXP_REPLACE(TRIM(COALESCE(custom_domain, '')), '^https?://', '', 'i'), '/', 1), ':\\d+$', '')) AS d
                FROM public.institutes s
                LEFT JOIN public.federated_partners fp ON fp.id = s.partner_id
                WHERE s.deleted_at IS NULL
                  AND LOWER(COALESCE(s.subscription_status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
                  AND (s.partner_id IS NULL OR (fp.id IS NOT NULL AND fp.deleted_at IS NULL AND LOWER(COALESCE(fp.status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')))
                  AND NULLIF(TRIM(COALESCE(s.custom_domain, '')), '') IS NOT NULL
                UNION
                SELECT LOWER(TRIM(primary_domain)) AS d
                FROM public.federated_partners
                WHERE deleted_at IS NULL
                  AND LOWER(COALESCE(status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
                  AND NULLIF(TRIM(COALESCE(primary_domain, '')), '') IS NOT NULL
                """,
                (),
                fetch=True,
            )
            _ALLOWED_ORIGINS_CACHE["hosts"] = {str(r["d"]) for r in (rows or []) if r.get("d")} | {
                normalize_hostname(item.get("domain"))
                for item in fetch_partner_domains_manifest_sync()
                if item.get("domain")
                and bool(item.get("is_active", True))
                and str(item.get("status") or "active").strip().lower() not in ("terminated", "cancelled", "archived", "suspended")
            }
            _ALLOWED_ORIGINS_CACHE["ts"] = now
        except Exception:
            pass
    return host in _ALLOWED_ORIGINS_CACHE.get("hosts", set())


def assert_domain_tenant_match(
    request: Optional[Request],
    user_institute_id: Optional[str],
    *,
    is_platform_login: bool = False,
    explicit_host: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    """
    Enforce strict tenant-domain isolation on login & authenticated requests:
    - If request arrives from an unregistered/global/platform host -> permitted.
    - If request arrives from a custom domain registered to Institute A:
      * Platform Admin login is blocked (`403`).
      * Disabled custom domains are blocked (`403`).
      * Any user whose home institute_id != Institute A is rejected (`403`).
    """
    if request is None:
        return None
    host, source = extract_request_hostname(request, explicit_host=explicit_host)
    if not host or is_local_or_ip_host(host) or is_reserved_platform_host(host):
        return None

    tenant = resolve_tenant_by_host_sync(host)
    if not tenant:
        raise HTTPException(
            status_code=403,
            detail=f"Domain '{host}' is not linked to any active organization. Please verify your custom domain configuration.",
        )

    if not tenant.get("is_active", True) or str(tenant.get("subscription_status") or "").lower() in ("terminated", "cancelled", "archived", "suspended"):
        raise HTTPException(
            status_code=403,
            detail=f"Portal domain '{host}' is currently disabled or its organization is inactive. Contact your administrator.",
        )

    is_partner_dom = bool(
        tenant.get("is_partner_domain")
        or str(tenant.get("portal_type") or "").lower() in ("partner", "partners_console")
    )
    if is_partner_dom:
        partner_status = str(tenant.get("subscription_status") or "active").lower()
        if partner_status in ("suspended", "terminated"):
            raise HTTPException(
                status_code=403,
                detail=f"Partner portal '{host}' is currently {partner_status}. Contact SHAMIIT Support.",
            )
        if not is_platform_login:
            raise HTTPException(
                status_code=403,
                detail=f"'{host}' is a dedicated Partner Management Portal. Please sign in through the Partner Portal.",
            )
        return tenant

    if is_platform_login:
        raise HTTPException(
            status_code=403,
            detail=f"Platform Administrator login is not permitted on institute portal domain '{host}'.",
        )

    expected_sid = str(tenant.get("institute_id") or "").strip().lower()
    actual_sid = str(user_institute_id or "").strip().lower()
    if not expected_sid or actual_sid != expected_sid:
        raise HTTPException(
            status_code=403,
            detail=(
                f"Access denied: Your account does not belong to {tenant.get('institute_name') or 'this institution'} "
                f"(registered for domain '{host}'). Please sign in from your own institute's portal URL."
            ),
        )
    return tenant


def sync_nginx_portal_map_sync() -> bool:
    """
    Generate dynamic Nginx map file (`/app/assets/nginx_domains/portal_map.conf`)
    mapping custom domains to `/usr/share/nginx/html/admin` vs `/academic`,
    and reload edushamiit-nginx cleanly if running via Docker socket.
    """
    try:
        rows = exec_sql_sync(
            """
            SELECT LOWER(TRIM(d.domain)) AS domain, d.portal_type
            FROM public.institute_domains d
            JOIN public.institutes s ON s.id = d.institute_id
            LEFT JOIN public.federated_partners fp ON fp.id = s.partner_id
            WHERE d.is_active = TRUE
              AND s.deleted_at IS NULL
              AND LOWER(COALESCE(s.subscription_status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
              AND (s.partner_id IS NULL OR (fp.id IS NOT NULL AND fp.deleted_at IS NULL AND LOWER(COALESCE(fp.status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')))
            ORDER BY d.domain ASC
            """,
            (),
            fetch=True,
        )
    except Exception:
        return False

    try:
        _PORTAL_MAP_PATH.parent.mkdir(parents=True, exist_ok=True)
        partner_hosts = set(get_partner_portal_hosts())
        gateway_entries = [
            "    localhost /usr/share/nginx/html/admin;",
            "    127.0.0.1 /usr/share/nginx/html/admin;",
            "    eduapi.shamiit.com /usr/share/nginx/html/partners;",
        ]
        partner_entries = [
            f"    {p_dom} /usr/share/nginx/html/partners;"
            for p_dom in sorted(partner_hosts)
            if _DOMAIN_RE.match(p_dom)
        ]
        domain_entries: List[str] = []
        seen_hosts = set(partner_hosts) | {"localhost", "127.0.0.1", "eduapi.shamiit.com"}
        for p_item in fetch_partner_domains_manifest_sync(force=True):
            p_dom = normalize_hostname(p_item.get("domain"))
            p_status = str(p_item.get("status") or "active").strip().lower()
            if not p_dom or not _DOMAIN_RE.match(p_dom) or p_dom in seen_hosts:
                continue
            if not bool(p_item.get("is_active", True)) or p_status in ("terminated", "cancelled", "archived", "suspended"):
                continue
            seen_hosts.add(p_dom)
            domain_entries.append(f"    {p_dom} /usr/share/nginx/html/partners;")
        try:
            fp_rows = exec_sql_sync(
                """
                SELECT LOWER(TRIM(primary_domain)) AS domain
                FROM public.federated_partners
                WHERE deleted_at IS NULL
                  AND LOWER(COALESCE(status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
                  AND NULLIF(TRIM(COALESCE(primary_domain, '')), '') IS NOT NULL;
                """,
                (),
                fetch=True,
            ) or []
            for fpr in fp_rows:
                fdom = normalize_hostname(fpr.get("domain"))
                if fdom and _DOMAIN_RE.match(fdom) and fdom not in seen_hosts:
                    seen_hosts.add(fdom)
                    domain_entries.append(f"    {fdom} /usr/share/nginx/html/partners;")
        except Exception:
            pass
        for r in (rows or []):
            dom = normalize_hostname(r.get("domain"))
            if not dom or not _DOMAIN_RE.match(dom) or dom in seen_hosts:
                continue
            seen_hosts.add(dom)
            ptype = str(r.get("portal_type") or "admin").lower()
            root_path = "/usr/share/nginx/html/partners" if ptype in ("partner", "partners_console") else "/usr/share/nginx/html/admin"
            domain_entries.append(f"    {dom} {root_path};")

        content_lines = [
            "# Auto-generated by domain_service — ONLY active registered Partner & Institute domains route",
            *gateway_entries,
            *partner_entries,
            *domain_entries,
            "",
        ]
        _PORTAL_MAP_PATH.write_text("\n".join(content_lines), encoding="utf-8")
    except Exception:
        return False

    # Send HUP reload to nginx container via docker-socket-proxy (preferred) or docker.sock (zero downtime)
    proxy_url = (os.environ.get("DOCKER_PROXY_URL") or "").strip().rstrip("/")
    sock_path = "/var/run/docker.sock"
    if proxy_url or os.path.exists(sock_path):
        try:
            client_ctx = (
                httpx.Client(base_url=proxy_url, timeout=2.5)
                if proxy_url
                else httpx.Client(base_url="http://localhost", transport=httpx.HTTPTransport(uds=sock_path), timeout=2.5)
            )
            with client_ctx as client:
                containers = client.get("/containers/json").json()
                for c in containers:
                    names = [n.lstrip("/") for n in (c.get("Names") or [])]
                    if "edushamiit-nginx" in names:
                        cid = c["Id"]
                        client.post(f"/containers/{cid}/kill?signal=HUP")
                        break
        except Exception:
            pass
    return True


async def sync_nginx_portal_map() -> bool:
    return await asyncio.to_thread(sync_nginx_portal_map_sync)


async def auto_sync_and_verify_saved_domain(
    institute_id: str,
    raw_domain: Optional[str],
    request: Optional[Request] = None,
    portal_type: str = "admin",
    actor_id: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    """Sync Nginx routing and auto-provision Let's Encrypt SSL after an institute profile/config save."""
    invalidate_domain_cache()
    clean_dom = normalize_hostname(raw_domain)
    if not clean_dom or is_local_or_ip_host(clean_dom) or is_reserved_platform_host(clean_dom):
        await sync_nginx_portal_map()
        return None
    await call_sp(
        "fn_platform_domain_upsert",
        "%s::UUID, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::BOOLEAN, %s::UUID, NULL",
        (institute_id, clean_dom, portal_type, True, True, True, actor_id),
    )
    await sync_nginx_portal_map()
    dom_list = await call_sp(
        "fn_platform_domains_list",
        "%s::UUID, NULL, NULL, NULL::UUID, TRUE",
        (institute_id,),
    )
    match = next(
        (d for d in (dom_list or {}).get("domains", []) if normalize_hostname(d.get("domain")) == clean_dom),
        None,
    )
    if not match:
        return None
    hosting_info = get_dynamic_hosting_info(request)
    probe = await verify_domain_dns_and_tls(match, hosting_info, auto_ssl=True)
    return {**match, **probe, "dns_instructions": build_dns_instructions(clean_dom, hosting_info, match.get("verification_token") or "")}
