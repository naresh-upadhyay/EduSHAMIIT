#!/usr/bin/env python3
"""
SHAMIIT Edge SSL Agent
======================
Lightweight host daemon that clears conflicting static host vhosts (for custom
Partner/Institute domains), issues/renews Let's Encrypt TLS certificates, and
wires them into Nginx `ssl_certs.map` / `ssl_keys.map` on demand.
"""

from __future__ import annotations

import hmac
import ipaddress
import json
import os
import re
import shutil
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple
from urllib.parse import parse_qs, urlparse

HOST = os.environ.get("SSL_AGENT_BIND", "0.0.0.0")
PORT = int(os.environ.get("SSL_AGENT_PORT", "8899"))
AGENT_SECRET = (os.environ.get("SSL_AGENT_SECRET") or os.environ.get("MASTER_SYNC_SECRET") or "").strip()
ACME_WEBROOT = Path(os.environ.get("ACME_WEBROOT", "/var/www/edushamiit-acme"))
SSL_DIR = Path(os.environ.get("EDUSHAMIIT_SSL_DIR", "/etc/nginx/edushamiit_ssl"))
CERTS_STORE = SSL_DIR / "certs"
CERTS_MAP = SSL_DIR / "ssl_certs.map"
KEYS_MAP = SSL_DIR / "ssl_keys.map"
LETSENCRYPT_LIVE = Path(os.environ.get("LETSENCRYPT_LIVE_DIR", "/etc/letsencrypt/live"))
NGINX_DOMAINS_DIR = Path(os.environ.get("NGINX_DOMAINS_DIR", "/etc/nginx/conf.d/domains"))
DISABLED_VHOSTS_DIR = SSL_DIR / "disabled_hestia_vhosts"
DEFAULT_EMAIL = (os.environ.get("ACME_EMAIL") or "admin@shamiit.com").strip()

_RESERVED_HOST_VHOSTS = {
    "shamiit.com",
    "www.shamiit.com",
    "master.shamiit.com",
    "panel.shamiit.com",
    "eduapi.shamiit.com",
    "pgsql.shamiit.com",
}

_DOMAIN_RE = re.compile(
    r"^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$"
)
_CERTBOT_LOCK = threading.Lock()


def _is_trusted_caller(client_ip: str) -> bool:
    try:
        ip = ipaddress.ip_address(client_ip.split("%")[0])
        return ip.is_loopback or ip.is_private
    except ValueError:
        return False


def _normalize_domain(raw: str) -> str:
    dom = (raw or "").strip().lower()
    if "://" in dom:
        dom = dom.split("://", 1)[1]
    dom = dom.split("/", 1)[0].split("?", 1)[0].split(":", 1)[0].rstrip(".")
    return dom


def _is_hestia_placeholder_docroot(dom: str) -> bool:
    """Return True if `/home/user/web/<dom>/public_html` is absent or only Hestia's Coming Soon page."""
    docroot = Path(f"/home/user/web/{dom}/public_html")
    if not docroot.exists():
        return True
    try:
        entries = {p.name for p in docroot.iterdir()}
    except Exception:
        return False
    if not entries:
        return True
    if not entries.issubset({"index.html", "robots.txt", ".htaccess"}):
        return False
    idx = docroot / "index.html"
    if not idx.exists():
        return True
    try:
        if idx.stat().st_size > 16384:
            return False
        snippet = idx.read_text(encoding="utf-8", errors="ignore")
        return "Coming Soon" in snippet
    except Exception:
        return False


def _is_protected_host_vhost(dom: str) -> bool:
    if not dom or dom in _RESERVED_HOST_VHOSTS:
        return True
    if dom.startswith(("webmail.", "srv", "panel.", "eduapi.", "pgsql.")):
        return True
    # Protect real Hestia sites (Nextcloud, WordPress, Vite apps), while allowing
    # empty/default Hestia "Coming Soon" vhosts like crm.shamiit.com to route dynamically.
    return not _is_hestia_placeholder_docroot(dom)


def _disable_shadowing_hestia_vhosts(dom: str) -> bool:
    """
    If Hestia previously created static placeholder vhosts (`/etc/nginx/conf.d/domains/<dom>.conf`
    or `<dom>.ssl.conf`), move those symlinks out so host Nginx's dynamic `default_server`
    gateway (`187.127.158.6.conf` -> `127.0.0.1:8082`) handles HTTP/HTTPS + ACME challenges.
    """
    if _is_protected_host_vhost(dom) or not NGINX_DOMAINS_DIR.exists():
        return False
    moved_any = False
    DISABLED_VHOSTS_DIR.mkdir(parents=True, exist_ok=True)
    for suffix in (".conf", ".ssl.conf"):
        cand = NGINX_DOMAINS_DIR / f"{dom}{suffix}"
        if cand.exists() or cand.is_symlink():
            dest = DISABLED_VHOSTS_DIR / f"{dom}{suffix}"
            try:
                if dest.exists() or dest.is_symlink():
                    dest.unlink()
                shutil.move(str(cand), str(dest))
                moved_any = True
            except Exception:
                try:
                    cand.unlink()
                    moved_any = True
                except Exception:
                    pass
    if moved_any:
        test_proc = subprocess.run(["nginx", "-t"], capture_output=True, text=True, timeout=10)
        if test_proc.returncode == 0:
            reload_proc = subprocess.run(["systemctl", "reload", "nginx"], capture_output=True, text=True, timeout=10)
            if reload_proc.returncode != 0:
                subprocess.run(["nginx", "-s", "reload"], capture_output=True, text=True, timeout=10)
            time.sleep(0.4)
    return moved_any


def _read_x509_meta(cert_path: Path) -> Dict[str, str]:
    if not cert_path.exists():
        return {}
    try:
        proc = subprocess.run(
            ["openssl", "x509", "-in", str(cert_path), "-noout", "-subject", "-issuer", "-dates"],
            capture_output=True,
            text=True,
            timeout=5,
        )
        if proc.returncode != 0:
            return {}
        meta: Dict[str, str] = {}
        for line in proc.stdout.splitlines():
            if "=" in line:
                k, v = line.split("=", 1)
                meta[k.strip().lower()] = v.strip()
        return meta
    except Exception:
        return {}


def _cert_valid_for_days(cert_path: Path, min_days: int = 20) -> bool:
    if not cert_path.exists():
        return False
    try:
        proc = subprocess.run(
            ["openssl", "x509", "-in", str(cert_path), "-noout", "-checkend", str(min_days * 86400)],
            capture_output=True,
            text=True,
            timeout=5,
        )
        return proc.returncode == 0
    except Exception:
        return False


def _sync_cert_to_nginx_store(domain: str) -> Optional[Tuple[Path, Path]]:
    le_dir = LETSENCRYPT_LIVE / domain
    le_cert = le_dir / "fullchain.pem"
    le_key = le_dir / "privkey.pem"
    if not le_cert.exists() or not le_key.exists():
        return None

    dest_dir = CERTS_STORE / domain
    dest_dir.mkdir(parents=True, exist_ok=True)
    dest_cert = dest_dir / "fullchain.pem"
    dest_key = dest_dir / "privkey.pem"

    shutil.copyfile(le_cert.resolve(), dest_cert)
    shutil.copyfile(le_key.resolve(), dest_key)

    os.chmod(dest_dir, 0o755)
    os.chmod(dest_cert, 0o644)
    try:
        shutil.chown(dest_key, user="root", group="www-data")
        os.chmod(dest_key, 0o640)
    except Exception:
        os.chmod(dest_key, 0o644)
    return dest_cert, dest_key


def _import_existing_hestia_cert(domain: str) -> Optional[Tuple[Path, Path]]:
    hestia_ssl = Path(f"/home/user/conf/web/{domain}/ssl")
    h_cert = hestia_ssl / f"{domain}.pem"
    h_key = hestia_ssl / f"{domain}.key"
    if not _cert_valid_for_days(h_cert, min_days=7) or not h_key.exists():
        return None
    dest_dir = CERTS_STORE / domain
    dest_dir.mkdir(parents=True, exist_ok=True)
    dest_cert = dest_dir / "fullchain.pem"
    dest_key = dest_dir / "privkey.pem"
    shutil.copyfile(h_cert.resolve(), dest_cert)
    shutil.copyfile(h_key.resolve(), dest_key)
    os.chmod(dest_dir, 0o755)
    os.chmod(dest_cert, 0o644)
    try:
        shutil.chown(dest_key, user="root", group="www-data")
        os.chmod(dest_key, 0o640)
    except Exception:
        os.chmod(dest_key, 0o644)
    return dest_cert, dest_key


def rebuild_ssl_maps_and_reload() -> Tuple[bool, str, List[str]]:
    SSL_DIR.mkdir(parents=True, exist_ok=True)
    CERTS_STORE.mkdir(parents=True, exist_ok=True)

    if LETSENCRYPT_LIVE.exists():
        for d in sorted(LETSENCRYPT_LIVE.iterdir()):
            if d.is_dir() and _DOMAIN_RE.match(d.name.lower()):
                try:
                    _sync_cert_to_nginx_store(d.name.lower())
                except Exception:
                    pass

    cert_lines: List[str] = []
    key_lines: List[str] = []
    domains: List[str] = []
    for d in sorted(CERTS_STORE.iterdir()):
        if not d.is_dir():
            continue
        dom = d.name.lower()
        cert_f = d / "fullchain.pem"
        key_f = d / "privkey.pem"
        if _DOMAIN_RE.match(dom) and cert_f.exists() and key_f.exists():
            cert_lines.append(f"{dom} {cert_f};")
            key_lines.append(f"{dom} {key_f};")
            domains.append(dom)

    old_certs = CERTS_MAP.read_text(encoding="utf-8") if CERTS_MAP.exists() else ""
    old_keys = KEYS_MAP.read_text(encoding="utf-8") if KEYS_MAP.exists() else ""

    tmp_certs = SSL_DIR / "ssl_certs.map.tmp"
    tmp_keys = SSL_DIR / "ssl_keys.map.tmp"
    tmp_certs.write_text("\n".join(cert_lines) + ("\n" if cert_lines else ""), encoding="utf-8")
    tmp_keys.write_text("\n".join(key_lines) + ("\n" if key_lines else ""), encoding="utf-8")
    os.replace(tmp_certs, CERTS_MAP)
    os.replace(tmp_keys, KEYS_MAP)

    test_proc = subprocess.run(["nginx", "-t"], capture_output=True, text=True, timeout=10)
    if test_proc.returncode != 0:
        CERTS_MAP.write_text(old_certs, encoding="utf-8")
        KEYS_MAP.write_text(old_keys, encoding="utf-8")
        return False, f"nginx -t failed: {test_proc.stderr.strip() or test_proc.stdout.strip()}", domains

    reload_proc = subprocess.run(["systemctl", "reload", "nginx"], capture_output=True, text=True, timeout=10)
    if reload_proc.returncode != 0:
        subprocess.run(["nginx", "-s", "reload"], capture_output=True, text=True, timeout=10)
    time.sleep(0.6)
    return True, "ok", domains


def issue_letsencrypt_cert(domain: str, email: Optional[str] = None, force: bool = False) -> Dict[str, Any]:
    dom = _normalize_domain(domain)
    if not dom or len(dom) > 253 or not _DOMAIN_RE.match(dom):
        return {"success": False, "error": f"Invalid domain hostname: {domain}"}

    ACME_WEBROOT.mkdir(parents=True, exist_ok=True)
    challenge_dir = ACME_WEBROOT / ".well-known" / "acme-challenge"
    challenge_dir.mkdir(parents=True, exist_ok=True)
    os.chmod(ACME_WEBROOT, 0o755)

    use_email = (email or DEFAULT_EMAIL or "admin@shamiit.com").strip()
    if "@" not in use_email:
        use_email = "admin@shamiit.com"

    with _CERTBOT_LOCK:
        # Clear any old Hestia static vhost shadowing this domain BEFORE ACME challenge & routing!
        _disable_shadowing_hestia_vhosts(dom)

        existing_cert = CERTS_STORE / dom / "fullchain.pem"
        if not force and _cert_valid_for_days(existing_cert, min_days=20):
            ok, msg, _ = rebuild_ssl_maps_and_reload()
            meta = _read_x509_meta(existing_cert)
            return {
                "success": ok,
                "domain": dom,
                "tls_status": "active" if ok else "error",
                "reused": True,
                "issuer": meta.get("issuer", ""),
                "not_before": meta.get("notbefore", ""),
                "not_after": meta.get("notafter", ""),
                "message": f"Existing Let's Encrypt certificate is active for https://{dom}." if ok else msg,
                "error": None if ok else msg,
            }

        cmd = [
            "certbot",
            "certonly",
            "--webroot",
            "-w",
            str(ACME_WEBROOT),
            "-d",
            dom,
            "--non-interactive",
            "--agree-tos",
            "--email",
            use_email,
            "--keep-until-expiring",
            "--no-eff-email",
        ]
        if force:
            cmd.append("--force-renewal")

        t0 = time.time()
        try:
            proc = subprocess.run(cmd, capture_output=True, text=True, timeout=90)
        except subprocess.TimeoutExpired:
            return {
                "success": False,
                "domain": dom,
                "tls_status": "error",
                "error": "Let's Encrypt ACME verification timed out after 90s.",
            }

        elapsed = round(time.time() - t0, 2)
        if proc.returncode != 0:
            # Fallback to existing valid Hestia certificate if Certbot hits ACME rate limits
            imported = _import_existing_hestia_cert(dom)
            if imported:
                ok, msg, _ = rebuild_ssl_maps_and_reload()
                meta = _read_x509_meta(imported[0])
                return {
                    "success": ok,
                    "domain": dom,
                    "tls_status": "active" if ok else "error",
                    "reused": True,
                    "elapsed_sec": elapsed,
                    "issuer": meta.get("issuer", ""),
                    "not_before": meta.get("notbefore", ""),
                    "not_after": meta.get("notafter", ""),
                    "message": f"Activated existing Let's Encrypt certificate for https://{dom}" if ok else msg,
                    "error": None if ok else msg,
                }

            raw_err = (proc.stderr or proc.stdout or "").strip()
            short_err = raw_err.splitlines()[-1] if raw_err else "Certbot failed"
            for line in raw_err.splitlines():
                if "Detail:" in line or "Some challenges have failed" in line or "too many certificates" in line:
                    short_err = line.strip()
                    break
            return {
                "success": False,
                "domain": dom,
                "tls_status": "error",
                "elapsed_sec": elapsed,
                "error": short_err,
                "details": raw_err[-1200:],
            }

        synced = _sync_cert_to_nginx_store(dom)
        if not synced:
            return {
                "success": False,
                "domain": dom,
                "tls_status": "error",
                "error": f"Certbot succeeded but certificate files were missing for {dom}",
            }

        ok, msg, _ = rebuild_ssl_maps_and_reload()
        meta = _read_x509_meta(synced[0])
        return {
            "success": ok,
            "domain": dom,
            "tls_status": "active" if ok else "error",
            "reused": False,
            "elapsed_sec": elapsed,
            "issuer": meta.get("issuer", ""),
            "not_before": meta.get("notbefore", ""),
            "not_after": meta.get("notafter", ""),
            "message": f"Let's Encrypt SSL issued and activated for https://{dom}" if ok else msg,
            "error": None if ok else msg,
        }


class SslAgentHandler(BaseHTTPRequestHandler):
    server_version = "SHAMIIT-SSL-Agent/1.1"

    def log_message(self, format: str, *args: Any) -> None:
        pass

    def _send_json(self, code: int, payload: Dict[str, Any]) -> None:
        raw = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def _authorize(self) -> bool:
        client_ip = self.client_address[0] if self.client_address else ""
        if not _is_trusted_caller(client_ip):
            self._send_json(403, {"success": False, "error": "Forbidden caller network"})
            return False
        if AGENT_SECRET:
            provided = (self.headers.get("X-SSL-Agent-Secret") or "").strip()
            if not provided or not hmac.compare_digest(provided, AGENT_SECRET):
                self._send_json(403, {"success": False, "error": "Invalid SSL agent secret"})
                return False
        return True

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        if parsed.path == "/health":
            self._send_json(200, {"status": "ok", "service": "shamiit-ssl-agent"})
            return
        if not self._authorize():
            return
        if parsed.path == "/ssl/status":
            qs = parse_qs(parsed.query)
            dom = _normalize_domain((qs.get("domain") or [""])[0])
            cert_f = CERTS_STORE / dom / "fullchain.pem"
            meta = _read_x509_meta(cert_f)
            self._send_json(200, {
                "success": True,
                "domain": dom,
                "has_cert": cert_f.exists(),
                "valid": _cert_valid_for_days(cert_f, min_days=1),
                "issuer": meta.get("issuer", ""),
                "not_before": meta.get("notbefore", ""),
                "not_after": meta.get("notafter", ""),
            })
            return
        self._send_json(404, {"success": False, "error": "Not found"})

    def do_POST(self) -> None:
        if not self._authorize():
            return
        length = int(self.headers.get("Content-Length") or 0)
        body_raw = self.rfile.read(min(length, 65536)) if length > 0 else b"{}"
        try:
            body = json.loads(body_raw.decode("utf-8") or "{}")
        except Exception:
            body = {}

        parsed = urlparse(self.path)
        if parsed.path == "/ssl/issue":
            dom = str(body.get("domain") or "")
            email = body.get("email")
            force = bool(body.get("force", False))
            res = issue_letsencrypt_cert(dom, email=email, force=force)
            self._send_json(200 if res.get("success") else 422, res)
            return
        if parsed.path == "/ssl/sync":
            ok, msg, domains = rebuild_ssl_maps_and_reload()
            self._send_json(200 if ok else 500, {"success": ok, "message": msg, "domains": domains})
            return
        self._send_json(404, {"success": False, "error": "Not found"})


def main() -> None:
    SSL_DIR.mkdir(parents=True, exist_ok=True)
    CERTS_STORE.mkdir(parents=True, exist_ok=True)
    ACME_WEBROOT.mkdir(parents=True, exist_ok=True)
    rebuild_ssl_maps_and_reload()
    httpd = ThreadingHTTPServer((HOST, PORT), SslAgentHandler)
    httpd.serve_forever()


if __name__ == "__main__":
    main()
