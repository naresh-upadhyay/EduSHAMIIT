"""
SSRF & Outbound Network Guardrails
==================================
Validates HTTP(S) webhook/probe URLs and TCP endpoints before the backend opens
outbound network connections, blocking loopback, RFC1918 private networks,
link-local cloud metadata (169.254.169.254), and reserved ranges.
"""
from __future__ import annotations

import ipaddress
import os
import socket
from urllib.parse import urlparse

from fastapi import HTTPException

_BLOCKED_HOSTNAMES = {
    "localhost",
    "localhost.localdomain",
    "metadata.google.internal",
    "metadata.goog",
    "169.254.169.254",
    "100.100.100.200",
    "0.0.0.0",
    "::",
    "::1",
    "host.docker.internal",
}


def _is_disallowed_ip(ip_str: str) -> bool:
    try:
        ip_obj = ipaddress.ip_address(ip_str)
    except ValueError:
        return True
    return bool(
        ip_obj.is_private
        or ip_obj.is_loopback
        or ip_obj.is_link_local
        or ip_obj.is_multicast
        or ip_obj.is_reserved
        or ip_obj.is_unspecified
    )


def validate_external_url(raw_url: str, *, allow_local_echo: bool = False) -> str:
    """Validate an outbound HTTP/HTTPS URL against SSRF targets."""
    u = (raw_url or "").strip()
    parsed = urlparse(u)
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        raise HTTPException(status_code=400, detail="URL must be a valid http:// or https:// address")

    host = (parsed.hostname or "").strip().lower()
    if not host:
        raise HTTPException(status_code=400, detail="URL hostname is required")

    # Allow only the explicitly built-in self-test echo endpoint when flagged
    if allow_local_echo and (parsed.path or "").rstrip("/").endswith("/webhooks/echo-receiver"):
        if host in ("localhost", "127.0.0.1", "edu.shamiit.com", "shamiit.com"):
            return u

    if os.environ.get("TESTING") == "1" and host in ("localhost", "127.0.0.1"):
        return u

    if host in _BLOCKED_HOSTNAMES or host.endswith((".internal", ".local", ".localhost")):
        raise HTTPException(status_code=400, detail="Blocked internal or metadata target host")

    # Reject raw IP literals in private/reserved/loopback ranges
    try:
        ipaddress.ip_address(host)
        if _is_disallowed_ip(host):
            raise HTTPException(status_code=400, detail="Blocked private or loopback IP address")
        return u
    except ValueError:
        pass

    # Resolve DNS names and ensure every resolved address is globally routable
    try:
        port = parsed.port or (443 if parsed.scheme == "https" else 80)
        infos = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
    except socket.gaierror:
        raise HTTPException(status_code=400, detail=f"Unable to resolve target hostname '{host}'")

    for info in infos:
        resolved_ip = info[4][0].split("%")[0]
        if _is_disallowed_ip(resolved_ip):
            raise HTTPException(status_code=400, detail="Target hostname resolves to blocked internal IP")

    return u


def validate_external_tcp_host(host: str, port: int) -> None:
    """Validate outbound TCP host/port (blocks Docker/host internal ports & metadata)."""
    clean_host = (host or "").strip().lower()
    if not clean_host or clean_host in _BLOCKED_HOSTNAMES or clean_host.endswith((".internal", ".local", ".localhost")):
        raise HTTPException(status_code=400, detail="Blocked internal TCP target host")
    if port < 1 or port > 65535:
        raise HTTPException(status_code=400, detail="Invalid TCP port")
    try:
        infos = socket.getaddrinfo(clean_host, port, type=socket.SOCK_STREAM)
    except socket.gaierror:
        raise HTTPException(status_code=400, detail=f"Unable to resolve TCP host '{clean_host}'")
    for info in infos:
        resolved_ip = info[4][0].split("%")[0]
        if _is_disallowed_ip(resolved_ip):
            raise HTTPException(status_code=400, detail="TCP host resolves to blocked internal IP")
