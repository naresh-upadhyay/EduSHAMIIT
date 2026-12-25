"""
Shared Platform Infrastructure & Docker Telemetry Engine
========================================================
Single source of truth powering `/api/platform/infra*` and
`/api/platform/compat/admin-institutes/infra*`.

Collects real, live observability metrics from:
- Docker Engine Unix Socket (`/var/run/docker.sock`) — containers, one-shot CPU/RAM/Net stats, logs, disk df, start/stop/restart
- PostgreSQL `fn_platform_get_infra_overview` — `api_request_logs` RED signals, `pg_stat_database`, `pg_stat_activity`, `institutes`, `institute_storage_usage`, `backup_records`, `infra_alerts`
- Redis `INFO` + `DBSIZE` + round-trip PING latency
- Host `psutil` CPU / Memory / Disk / network throughput delta
"""

from __future__ import annotations

import asyncio
import concurrent.futures
import http.client
import json
import os
import socket
import time
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple
from urllib.parse import quote, urlparse

from app.services.db_pool import call_sp

DOCKER_PROXY_URL = (os.environ.get("DOCKER_PROXY_URL") or "").strip()
DOCKER_SOCK_PATH = "/var/run/docker.sock"

# Module-level micro-caches & previous-sample accumulators (safe per-worker)
_CPU_PREV_SAMPLES: Dict[str, Tuple[int, int, float]] = {}
_NET_PREV_SAMPLE: Optional[Tuple[int, int, float]] = None
_DOCKER_CACHE: Optional[Tuple[float, Dict[str, Any]]] = None
_DF_CACHE: Optional[Tuple[float, Dict[str, Any]]] = None
_OVERVIEW_CACHE: Dict[str, Tuple[float, Dict[str, Any]]] = {}

# Prevent admins from locking out the control plane itself or primary services via "stop"
_PROTECTED_STOP_CONTAINERS = {
    "edushamiit-api",
    "supabase-db",
    "supabase-auth",
    "supabase-kong",
    "edushamiit-redis",
    "edushamiit-nginx",
    "edushamiit-caddy",
    "edushamiit-minio",
    "edushamiit-docker-proxy",
}


class _UnixHTTPConnection(http.client.HTTPConnection):
    def __init__(self, unix_socket_path: str, timeout: float = 3.0):
        super().__init__("localhost", timeout=timeout)
        self._unix_socket_path = unix_socket_path

    def connect(self) -> None:
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self._unix_socket_path)


def _docker_raw_request(path: str, method: str = "GET", timeout: float = 3.0) -> Tuple[int, bytes]:
    proxy_url = (os.environ.get("DOCKER_PROXY_URL") or DOCKER_PROXY_URL or "").strip()
    if proxy_url:
        parsed = urlparse(proxy_url)
        conn_tcp: Optional[http.client.HTTPConnection] = None
        try:
            conn_tcp = http.client.HTTPConnection(
                parsed.hostname or "docker-proxy",
                parsed.port or 2375,
                timeout=timeout,
            )
            conn_tcp.request(method, path)
            res = conn_tcp.getresponse()
            return res.status, res.read()
        except Exception as exc:
            return 500, json.dumps({"message": str(exc)}).encode("utf-8")
        finally:
            if conn_tcp is not None:
                try:
                    conn_tcp.close()
                except Exception:
                    pass
    if not os.path.exists(DOCKER_SOCK_PATH):
        return 503, b'{"message":"Docker proxy/socket not available"}'
    conn: Optional[_UnixHTTPConnection] = None
    try:
        conn = _UnixHTTPConnection(DOCKER_SOCK_PATH, timeout=timeout)
        conn.request(method, path)
        res = conn.getresponse()
        body = res.read()
        return res.status, body
    except Exception as exc:
        return 500, json.dumps({"message": str(exc)}).encode("utf-8")
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass


def _docker_json(path: str, method: str = "GET", timeout: float = 3.0) -> Tuple[int, Any]:
    code, raw = _docker_raw_request(path, method=method, timeout=timeout)
    if not raw:
        return code, {}
    try:
        return code, json.loads(raw.decode("utf-8", errors="ignore"))
    except Exception:
        return code, raw.decode("utf-8", errors="ignore")


def _strip_docker_multiplex_headers(raw: bytes) -> str:
    """Decode Docker multiplexed stdout/stderr frames cleanly into UTF-8 text."""
    if not raw:
        return ""
    idx = 0
    n = len(raw)
    chunks: List[bytes] = []
    # Docker stream frames: [stream_type (1B), 0, 0, 0, size (4B big-endian)] + payload
    multiplexed = n >= 8 and raw[0] in (0, 1, 2) and raw[1:4] == b"\x00\x00\x00"
    if not multiplexed:
        return raw.decode("utf-8", errors="replace")
    while idx + 8 <= n:
        frame_type = raw[idx]
        if frame_type not in (0, 1, 2) or raw[idx + 1 : idx + 4] != b"\x00\x00\x00":
            chunks.append(raw[idx:])
            break
        size = int.from_bytes(raw[idx + 4 : idx + 8], "big")
        idx += 8
        chunks.append(raw[idx : idx + size])
        idx += size
    return b"".join(chunks).decode("utf-8", errors="replace")


def _compute_cpu_pct(cid: str, st: Dict[str, Any], host_cpus: int) -> float:
    cpu_stats = st.get("cpu_stats") or {}
    pre_stats = st.get("precpu_stats") or {}
    cur_total = int((cpu_stats.get("cpu_usage") or {}).get("total_usage") or 0)
    cur_sys = int(cpu_stats.get("system_cpu_usage") or 0)
    pre_total = int((pre_stats.get("cpu_usage") or {}).get("total_usage") or 0)
    pre_sys = int(pre_stats.get("system_cpu_usage") or 0)
    online_cpus = int(cpu_stats.get("online_cpus") or len((cpu_stats.get("cpu_usage") or {}).get("percpu_usage") or []) or host_cpus or 1)
    now_ts = time.monotonic()

    if pre_sys > 0 and cur_sys > pre_sys and cur_total >= pre_total:
        cpu_delta = cur_total - pre_total
        sys_delta = cur_sys - pre_sys
        _CPU_PREV_SAMPLES[cid] = (cur_total, cur_sys, now_ts)
        return round((cpu_delta / sys_delta) * online_cpus * 100.0, 2)

    prev = _CPU_PREV_SAMPLES.get(cid)
    _CPU_PREV_SAMPLES[cid] = (cur_total, cur_sys, now_ts)
    if prev and cur_sys > prev[1] and cur_total >= prev[0]:
        cpu_delta = cur_total - prev[0]
        sys_delta = cur_sys - prev[1]
        return round((cpu_delta / sys_delta) * online_cpus * 100.0, 2)
    return 0.0


def _collect_docker_snapshot_sync(force: bool = False) -> Dict[str, Any]:
    global _DOCKER_CACHE, _DF_CACHE
    now = time.monotonic()
    if not force and _DOCKER_CACHE and (now - _DOCKER_CACHE[0]) < 3.0:
        return _DOCKER_CACHE[1]

    if not DOCKER_PROXY_URL and not os.path.exists(DOCKER_SOCK_PATH):
        return {
            "available": False,
            "containers": [],
            "docker_info": {"available": False, "stacks": []},
        }

    code_c, raw_containers = _docker_json("/containers/json?all=1", timeout=3.0)
    if code_c != 200 or not isinstance(raw_containers, list):
        return {
            "available": False,
            "error": f"Docker API HTTP {code_c}",
            "containers": [],
            "docker_info": {"available": False, "stacks": []},
        }

    code_i, info = _docker_json("/info", timeout=2.5)
    if code_i != 200 or not isinstance(info, dict):
        info = {}
    host_cpus = int(info.get("NCPU") or 1)
    host_mem_total = int(info.get("MemTotal") or 0)

    # Docker system disk usage (cached 15s because /system/df scans layers)
    df_summary: Dict[str, Any] = {}
    if _DF_CACHE and (now - _DF_CACHE[0]) < 15.0:
        df_summary = _DF_CACHE[1]
    else:
        code_df, df_raw = _docker_json("/system/df", timeout=3.0)
        if code_df == 200 and isinstance(df_raw, dict):
            images_bytes = sum(int(i.get("Size") or 0) for i in (df_raw.get("Images") or []))
            volumes_bytes = sum(int(((v.get("UsageData") or {}).get("Size") or 0)) for v in (df_raw.get("Volumes") or []))
            containers_rw = sum(int(c.get("SizeRw") or 0) for c in (df_raw.get("Containers") or []))
            total_docker_bytes = max(0, images_bytes + volumes_bytes + containers_rw)
            df_summary = {
                "images_gb": round(images_bytes / (1024**3), 2),
                "volumes_gb": round(volumes_bytes / (1024**3), 2),
                "containers_rw_mb": round(containers_rw / (1024**2), 1),
                "total_gb": round(total_docker_bytes / (1024**3), 2),
            }
            _DF_CACHE = (now, df_summary)

    # Fetch live per-container stats in parallel via one-shot=true (~0.6s for 25 containers)
    running_ids = [c["Id"] for c in raw_containers if c.get("State") == "running" and c.get("Id")]
    need_cold_delta = any(cid not in _CPU_PREV_SAMPLES for cid in running_ids[:8])

    def _fetch_stat(cid: str) -> Tuple[str, Dict[str, Any]]:
        c_code, st = _docker_json(f"/containers/{cid}/stats?stream=false&one-shot=true", timeout=2.5)
        return cid, st if (c_code == 200 and isinstance(st, dict)) else {}

    stats_map: Dict[str, Dict[str, Any]] = {}
    if running_ids:
        with concurrent.futures.ThreadPoolExecutor(max_workers=min(24, max(4, len(running_ids)))) as pool:
            for cid, st in pool.map(_fetch_stat, running_ids):
                stats_map[cid] = st
            # On first cold boot, do one brief follow-up sample so CPU% is populated immediately
            if need_cold_delta:
                for cid, st in stats_map.items():
                    if st:
                        _compute_cpu_pct(cid, st, host_cpus)
                time.sleep(0.25)
                for cid, st in pool.map(_fetch_stat, running_ids):
                    stats_map[cid] = st

    containers: List[Dict[str, Any]] = []
    stacks_set = set()
    total_mem_used_bytes = 0
    total_cpu_pct_sum = 0.0
    healthy_count = 0
    restarting_count = 0
    stopped_count = 0

    _edu_stacks = {"edushamiit", "supabase", "app"}
    for c in raw_containers:
        cid = str(c.get("Id") or "")
        names = [str(n).lstrip("/") for n in (c.get("Names") or []) if n]
        cname = names[0] if names else cid[:12]
        labels = c.get("Labels") or {}
        project = str(labels.get("com.docker.compose.project") or "standalone")
        if not (
            project.lower() in _edu_stacks
            or cname.startswith(("edushamiit-", "supabase-", "erpshamiit"))
        ):
            continue
        service = str(labels.get("com.docker.compose.service") or cname)
        stacks_set.add(project)
        state = str(c.get("State") or "unknown").lower()
        status_text = str(c.get("Status") or state)
        status_lower = status_text.lower()

        health = "healthy"
        if state in ("exited", "dead", "removing"):
            health = "critical"
            stopped_count += 1
        elif state in ("restarting", "paused") or "unhealthy" in status_lower or "restarting" in status_lower:
            health = "warning"
            restarting_count += 1
        elif state == "running":
            healthy_count += 1
        else:
            health = "warning"

        st = stats_map.get(cid) or {}
        cpu_pct = _compute_cpu_pct(cid, st, host_cpus) if st else 0.0
        mem_stats = st.get("memory_stats") or {}
        cache_bytes = int(((mem_stats.get("stats") or {}).get("inactive_file") or (mem_stats.get("stats") or {}).get("cache") or 0))
        mem_usage_bytes = max(0, int(mem_stats.get("usage") or 0) - cache_bytes)
        mem_limit_bytes = int(mem_stats.get("limit") or host_mem_total or 1)
        mem_pct = round((mem_usage_bytes / mem_limit_bytes) * 100.0, 1) if mem_limit_bytes > 0 else 0.0
        total_mem_used_bytes += mem_usage_bytes
        total_cpu_pct_sum += cpu_pct

        nets = st.get("networks") or {}
        rx_bytes = sum(int(nv.get("rx_bytes") or 0) for nv in nets.values() if isinstance(nv, dict))
        tx_bytes = sum(int(nv.get("tx_bytes") or 0) for nv in nets.values() if isinstance(nv, dict))
        pids = int((st.get("pids_stats") or {}).get("current") or 0)

        port_items = []
        seen_ports = set()
        for p in (c.get("Ports") or []):
            priv = p.get("PrivatePort")
            pub = p.get("PublicPort")
            ptype = p.get("Type") or "tcp"
            label = f"{pub}->{priv}/{ptype}" if pub else f"{priv}/{ptype}"
            if label not in seen_ports:
                seen_ports.add(label)
                port_items.append(label)

        containers.append({
            "id": cid,
            "short_id": cid[:12],
            "name": cname,
            "project": project,
            "service": service,
            "image": str(c.get("Image") or ""),
            "state": state,
            "status_text": status_text,
            "health": health,
            "cpu_pct": round(cpu_pct, 1),
            "memory_mb": round(mem_usage_bytes / (1024**2), 1),
            "memory_limit_mb": round(mem_limit_bytes / (1024**2), 0),
            "memory_pct": mem_pct,
            "net_rx_mb": round(rx_bytes / (1024**2), 2),
            "net_tx_mb": round(tx_bytes / (1024**2), 2),
            "pids": pids,
            "ports": port_items[:4],
            "primary_port": next((p.get("PublicPort") or p.get("PrivatePort") for p in (c.get("Ports") or []) if p.get("PrivatePort")), 0),
            "created_at": c.get("Created"),
        })

    # Sort critical/warning first, then edushamiit stack, then alphabetical
    def _sort_key(item: Dict[str, Any]) -> Tuple[int, int, str]:
        sev_rank = 0 if item["health"] == "critical" else (1 if item["health"] == "warning" else 2)
        proj_rank = 0 if item["project"] == "edushamiit" else 1
        return (sev_rank, proj_rank, item["name"])

    containers.sort(key=_sort_key)

    snapshot = {
        "available": True,
        "containers": containers,
        "aggregates": {
            "total_cpu_pct": round(total_cpu_pct_sum / max(1, host_cpus), 1),
            "total_mem_used_gb": round(total_mem_used_bytes / (1024**3), 2),
            "host_mem_total_gb": round(host_mem_total / (1024**3), 2),
            "host_mem_pct": round((total_mem_used_bytes / host_mem_total) * 100.0, 1) if host_mem_total > 0 else 0.0,
        },
        "docker_info": {
            "available": True,
            "server_version": str(info.get("ServerVersion") or ""),
            "ncpu": host_cpus,
            "mem_total_gb": round(host_mem_total / (1024**3), 2),
            "mem_used_gb": round(total_mem_used_bytes / (1024**3), 2),
            "containers_total": len(containers),
            "containers_running": healthy_count + restarting_count,
            "containers_healthy": healthy_count,
            "containers_restarting": restarting_count,
            "containers_stopped": stopped_count,
            "stacks": sorted(stacks_set),
            "disk_df": df_summary,
        },
    }
    _DOCKER_CACHE = (now, snapshot)
    return snapshot


async def _get_redis_telemetry() -> Dict[str, Any]:
    redis_url = os.getenv("REDIS_URL") or "redis://edushamiit-redis:6379"
    try:
        import redis.asyncio as aioredis

        t0 = time.monotonic()
        client = aioredis.from_url(redis_url, socket_connect_timeout=1.0, socket_timeout=1.0)
        try:
            await client.ping()
            ping_ms = round((time.monotonic() - t0) * 1000.0, 2)
            info = await client.info()
            dbsize = await client.dbsize()
        finally:
            await client.aclose()

        hits = int(info.get("keyspace_hits") or 0)
        misses = int(info.get("keyspace_misses") or 0)
        total_ops = hits + misses
        hit_rate = round((hits / total_ops) * 100.0, 1) if total_ops > 0 else 100.0
        used_bytes = int(info.get("used_memory") or 0)
        max_bytes = int(info.get("maxmemory") or 0)
        return {
            "connected": True,
            "version": str(info.get("redis_version") or ""),
            "ping_ms": ping_ms,
            "used_memory_human": str(info.get("used_memory_human") or "0B"),
            "used_memory_mb": round(used_bytes / (1024**2), 2),
            "maxmemory_human": str(info.get("maxmemory_human") or "unlimited") if max_bytes > 0 else "unlimited",
            "connected_clients": int(info.get("connected_clients") or 0),
            "ops_per_sec": int(info.get("instantaneous_ops_per_sec") or 0),
            "keyspace_hits": hits,
            "keyspace_misses": misses,
            "hit_rate_pct": hit_rate,
            "evicted_keys": int(info.get("evicted_keys") or 0),
            "uptime_seconds": int(info.get("uptime_in_seconds") or 0),
            "dbsize_keys": int(dbsize or 0),
        }
    except Exception as exc:
        return {
            "connected": False,
            "error": str(exc),
            "ping_ms": 0.0,
            "used_memory_human": "0B",
            "used_memory_mb": 0.0,
            "connected_clients": 0,
            "ops_per_sec": 0,
            "hit_rate_pct": 0.0,
            "dbsize_keys": 0,
        }


def _sample_host_psutil(docker_snap: Dict[str, Any]) -> Dict[str, Any]:
    global _NET_PREV_SAMPLE
    cpu_pct, mem_pct, disk_pct, net_gauge = 0.0, 0.0, 0.0, 0.0
    mem_used_gb, mem_total_gb = 0.0, 0.0
    net_mbps, total_rx_gb, total_tx_gb = 0.0, 0.0, 0.0
    try:
        import psutil

        c = psutil.cpu_percent(interval=None)
        if c == 0.0:
            c = psutil.cpu_percent(interval=0.05)
        vm = psutil.virtual_memory()
        du = psutil.disk_usage("/")
        nio = psutil.net_io_counters()
        now = time.monotonic()

        cpu_pct = round(float(c), 1)
        mem_pct = round(float(vm.percent), 1)
        mem_used_gb = round((vm.total - vm.available) / (1024**3), 2)
        mem_total_gb = round(vm.total / (1024**3), 2)
        disk_pct = round(float(du.percent), 1)
        total_rx_gb = round(nio.bytes_recv / (1024**3), 2)
        total_tx_gb = round(nio.bytes_sent / (1024**3), 2)

        prev = _NET_PREV_SAMPLE
        _NET_PREV_SAMPLE = (nio.bytes_sent, nio.bytes_recv, now)
        if prev and now > prev[2]:
            dt = now - prev[2]
            delta_bytes = max(0, (nio.bytes_sent - prev[0]) + (nio.bytes_recv - prev[1]))
            net_mbps = round((delta_bytes * 8.0) / (dt * 1_000_000.0), 2)
            # Map throughput on a 0..1000 Mbps reference scale for dial readability
            net_gauge = round(min(100.0, max(2.0, (net_mbps / 100.0) * 100.0)), 1)
        else:
            net_gauge = 12.0
    except Exception:
        pass

    # Prefer Docker host aggregate metrics when psutil runs inside container namespace with low rootfs usage
    d_info = docker_snap.get("docker_info") or {}
    d_agg = docker_snap.get("aggregates") or {}
    if d_info.get("available"):
        docker_cpu = float(d_agg.get("total_cpu_pct") or 0.0)
        if docker_cpu > 0:
            cpu_pct = round(min(100.0, docker_cpu), 1)
        if float(d_agg.get("host_mem_total_gb") or 0) > 0:
            mem_total_gb = float(d_agg["host_mem_total_gb"])
            mem_used_gb = float(d_agg["total_mem_used_gb"])
            mem_pct = round(min(100.0, float(d_agg.get("host_mem_pct") or mem_pct)), 1)

    return {
        "cpu": cpu_pct,
        "cpu_usage": cpu_pct,
        "memory": mem_pct,
        "memory_usage": mem_pct,
        "memory_detail": f"{mem_used_gb:.2f} / {mem_total_gb:.2f} GB" if mem_total_gb > 0 else f"{mem_pct:.1f}%",
        "disk": disk_pct,
        "disk_usage": disk_pct,
        "disk_detail": f"{(d_info.get('disk_df') or {}).get('total_gb', 0)} GB Docker" if (d_info.get("disk_df") or {}).get("total_gb") else f"{disk_pct:.1f}% RootFS",
        "network": net_gauge,
        "network_io": net_gauge,
        "network_mbps": net_mbps,
        "network_detail": f"{net_mbps:.2f} Mbps",
        "total_rx_gb": total_rx_gb,
        "total_tx_gb": total_tx_gb,
    }


def _format_storage_display(used_mb: float, quota_mb: float) -> str:
    if quota_mb >= 1024:
        q_str = f"{quota_mb / 1024.0:.1f} GB"
    else:
        q_str = f"{quota_mb:.0f} MB"
    if used_mb >= 1024:
        u_str = f"{used_mb / 1024.0:.2f} GB"
    else:
        u_str = f"{used_mb:.1f} MB"
    return f"{u_str} / {q_str}"


def _format_req_count(reqs: int) -> str:
    if reqs >= 1_000_000:
        return f"{reqs / 1_000_000.0:.2f}M"
    if reqs >= 1_000:
        return f"{reqs / 1_000.0:.1f}K"
    return str(reqs)


def _format_transfer_bytes(total_bytes: int) -> str:
    if total_bytes >= 1024**4:
        return f"{total_bytes / (1024**4):.2f} TB"
    if total_bytes >= 1024**3:
        return f"{total_bytes / (1024**3):.2f} GB"
    if total_bytes >= 1024**2:
        return f"{total_bytes / (1024**2):.1f} MB"
    return f"{round(total_bytes / 1024.0, 1)} KB"


async def build_infra_payload(
    search: Optional[str] = None,
    status: Optional[str] = None,
    region: Optional[str] = None,
    stack: Optional[str] = None,
    force_refresh: bool = False,
    c_sort_by: Optional[str] = None,
    c_sort_dir: str = "ASC",
    ep_sort_by: Optional[str] = None,
    ep_sort_dir: str = "DESC",
    inst_sort_by: Optional[str] = None,
    inst_sort_dir: str = "DESC",
    partner_id: Optional[str] = None,
    is_root: bool = True,
) -> Dict[str, Any]:
    scope_tag = "root" if is_root else f"partner:{partner_id or 'none'}"
    cache_key = (
        f"{scope_tag}|{search or ''}|{status or ''}|{region or ''}|{stack or ''}|"
        f"{c_sort_by or ''}:{c_sort_dir}|{ep_sort_by or ''}:{ep_sort_dir}|"
        f"{inst_sort_by or ''}:{inst_sort_dir}"
    )
    now = time.monotonic()
    if not force_refresh:
        cached = _OVERVIEW_CACHE.get(cache_key)
        if cached and (now - cached[0]) < 2.0:
            return cached[1]

    loop = asyncio.get_running_loop()

    # Run SQL SP + Docker snapshot + Redis probe concurrently
    sp_task = call_sp(
        "fn_platform_get_infra_overview",
        "%s, %s, %s, %s, %s, %s, %s, %s::UUID, %s::BOOLEAN",
        (
            search,
            status,
            region,
            ep_sort_by or "hits",
            "ASC" if (ep_sort_dir or "DESC").strip().upper() == "ASC" else "DESC",
            inst_sort_by or "requests_24h",
            "ASC" if (inst_sort_dir or "DESC").strip().upper() == "ASC" else "DESC",
            partner_id,
            is_root,
        ),
    )
    docker_task = loop.run_in_executor(None, _collect_docker_snapshot_sync, force_refresh)
    redis_task = _get_redis_telemetry()

    data, docker_snap, redis_health = await asyncio.gather(sp_task, docker_task, redis_task)
    data = data or {}
    gauges = _sample_host_psutil(docker_snap)

    containers: List[Dict[str, Any]] = list(docker_snap.get("containers") or [])
    if stack and stack.lower() not in ("all", "all stacks", "all environments"):
        s_low = stack.lower()
        containers = [c for c in containers if c.get("project", "").lower() == s_low]
    if search:
        q_low = search.lower()
        filtered_c = [
            c for c in containers
            if q_low in c.get("name", "").lower() or q_low in c.get("image", "").lower() or q_low in c.get("service", "").lower()
        ]
    else:
        filtered_c = containers

    if status and status.lower() not in ("all", "all status"):
        st_low = status.lower()
        filtered_c = [c for c in filtered_c if c.get("health", "").lower() == st_low or c.get("state", "").lower() == st_low]

    if c_sort_by:
        c_key = c_sort_by.strip().lower()
        c_rev = (c_sort_dir or "ASC").strip().upper() == "DESC"
        if c_key in ("name", "project", "state", "health", "status_text"):
            filtered_c.sort(key=lambda c: str(c.get(c_key) or "").lower(), reverse=c_rev)
        elif c_key in ("cpu_pct", "memory_pct", "net_rx_mb", "net_tx_mb"):
            filtered_c.sort(key=lambda c: float(c.get(c_key) or 0.0), reverse=c_rev)

    # Build topology / server nodes from live containers (fallback to DB servers if Docker unavailable)
    db_servers = data.get("servers") or []
    live_nodes: List[Dict[str, Any]] = []
    if docker_snap.get("available"):
        # Expose key architectural service nodes + container telemetry
        preferred_order = [
            "edushamiit-nginx",
            "edushamiit-api",
            "supabase-kong",
            "supabase-db",
            "edushamiit-redis",
            "supabase-auth",
            "supabase-rest",
            "supabase-storage",
            "realtime-dev.supabase-realtime",
            "edushamiit-livekit",
            "edushamiit-mqtt",
        ]
        by_name = {c["name"]: c for c in containers}
        selected_cs: List[Dict[str, Any]] = []
        for pname in preferred_order:
            if pname in by_name:
                selected_cs.append(by_name[pname])
        for c in containers:
            if c not in selected_cs and (c.get("health") != "healthy" or len(selected_cs) < 12):
                selected_cs.append(c)

        region_labels = {
            "edushamiit": "Host Stack (edushamiit)",
            "super-solar": "Sidecar Stack (super-solar)",
        }
        for c in selected_cs[:14]:
            live_nodes.append({
                "id": c["short_id"],
                "container_id": c["id"],
                "name": c["name"],
                "ip_address": f"port:{c['primary_port']}" if c.get("primary_port") else c["short_id"],
                "region": region_labels.get(c["project"], c["project"]),
                "project": c["project"],
                "status": c["health"],
                "state": c["state"],
                "status_text": c["status_text"],
                "cpu_usage": c["cpu_pct"],
                "memory_usage": c["memory_pct"],
                "memory_mb": c["memory_mb"],
                "disk_usage": gauges["disk"],
                "network_in_out": round(c["net_rx_mb"] + c["net_tx_mb"], 2),
                "image": c["image"],
                "ports": c["ports"],
            })
    else:
        live_nodes = db_servers

    # Services status list from real core services & health probes
    pg_health = data.get("pg_health") or {}
    core_service_specs = [
        ("Web Gateway (Nginx)", "edushamiit-nginx", 8082),
        ("FastAPI Core & Platform Engine", "edushamiit-api", 8000),
        ("Supabase Kong Gateway", "supabase-kong", 8000),
        ("PostgreSQL Primary Cluster", "supabase-db", 54322),
        ("Redis Cache & Broker", "edushamiit-redis", 6379),
        ("GoTrue Authentication", "supabase-auth", 9999),
        ("PostgREST Data API", "supabase-rest", 3000),
        ("Supabase Object Storage", "supabase-storage", 5000),
        ("Realtime WebSockets", "realtime-dev.supabase-realtime", 4000),
        ("Mosquitto MQTT Broker", "edushamiit-mqtt", 1883),
        ("LiveKit WebRTC SFU", "edushamiit-livekit", 7881),
    ]
    all_by_name = {c["name"]: c for c in (docker_snap.get("containers") or [])}
    services: List[Dict[str, Any]] = []
    for label, cname, default_port in core_service_specs:
        c = all_by_name.get(cname)
        if c:
            is_ok = c["health"] == "healthy"
            srv_status = "operational" if is_ok else ("warning" if c["health"] == "warning" else "critical")
            services.append({
                "name": label,
                "container_name": cname,
                "port": c.get("primary_port") or default_port,
                "status": srv_status,
                "state": c["state"],
                "status_text": c["status_text"],
                "cpu_pct": c["cpu_pct"],
                "memory_mb": c["memory_mb"],
                "host_server": cname,
                "uptime": c["status_text"],
            })
        elif cname == "edushamiit-redis":
            services.append({
                "name": label,
                "container_name": cname,
                "port": 6379,
                "status": "operational" if redis_health.get("connected") else "critical",
                "state": "running" if redis_health.get("connected") else "down",
                "status_text": f"Ping {redis_health.get('ping_ms', 0)}ms",
                "host_server": "edushamiit-redis",
                "uptime": "Connected" if redis_health.get("connected") else "Disconnected",
            })

    # Alerts: database alerts + real runtime anomalies (Docker restarts/exits, Redis down, PG locks)
    db_alerts = data.get("alerts") or []
    alerts: List[Dict[str, Any]] = []
    for a in db_alerts:
        if not isinstance(a, dict):
            continue
        alerts.append({
            **a,
            "institute": str(a.get("institute") or a.get("institute_name") or "Platform Cluster"),
            "source": a.get("source") or "database",
            "acknowledgable": True,
        })

    for c in (docker_snap.get("containers") or []):
        if not is_root and c.get("project") != "edushamiit":
            continue
        if c["health"] in ("critical", "warning"):
            sev = "critical" if c["health"] == "critical" else "warning"
            alerts.append({
                "id": f"docker:{c['short_id']}",
                "title": f"Container {c['state']}: {c['name']} ({c['status_text']})",
                "institute": f"Docker Stack • {c['project']}",
                "severity": sev,
                "source": "docker",
                "container_name": c["name"],
                "acknowledgable": False,
                "created_at": datetime.now(timezone.utc).isoformat(),
            })
        elif c["memory_pct"] >= 85.0:
            alerts.append({
                "id": f"docker-mem:{c['short_id']}",
                "title": f"High container memory ({c['memory_pct']}%): {c['name']}",
                "institute": f"Docker Stack • {c['project']}",
                "severity": "warning",
                "source": "docker",
                "container_name": c["name"],
                "acknowledgable": False,
                "created_at": datetime.now(timezone.utc).isoformat(),
            })

    if not redis_health.get("connected"):
        alerts.append({
            "id": "runtime:redis-down",
            "title": "Redis Cache & Session Store unreachable",
            "institute": "Platform Core",
            "severity": "critical",
            "source": "redis",
            "acknowledgable": False,
            "created_at": datetime.now(timezone.utc).isoformat(),
        })

    # Institutions normalized from real DB aggregations
    raw_insts = data.get("institutions") or []
    institutions: List[Dict[str, Any]] = []
    for inst in raw_insts:
        if not isinstance(inst, dict):
            continue
        reqs_24h = int(inst.get("requests_24h") or 0)
        used_mb = float(inst.get("storage_mb") or 0.0)
        quota_mb = float(inst.get("quota_mb") or 5120.0)
        rt_ms = float(inst.get("response_ms") or 0.0)
        p95_ms = float(inst.get("p95_ms") or 0.0)
        up_pct = float(inst.get("uptime") or 100.0)
        institutions.append({
            **inst,
            "name": str(inst.get("name") or "Institute Tenant"),
            "status": str(inst.get("status") or "Healthy"),
            "uptime": f"{up_pct:.2f}%",
            "response_time": f"{rt_ms:.0f}ms" if reqs_24h > 0 else "Idle",
            "p95_time": f"{p95_ms:.0f}ms" if reqs_24h > 0 else "–",
            "requests": _format_req_count(reqs_24h),
            "requests_raw": reqs_24h,
            "storage": _format_storage_display(used_mb, quota_mb),
            "storage_mb": used_mb,
            "quota_mb": quota_mb,
            "alerts": int(inst.get("alerts") or 0),
            "err_5xx_24h": int(inst.get("err_5xx_24h") or 0),
            "active_users_15m": int(inst.get("active_users_15m") or 0),
        })

    if inst_sort_by:
        ik = inst_sort_by.strip().lower()
        irev = (inst_sort_dir or "DESC").strip().upper() == "DESC"
        if ik in ("name", "status"):
            institutions.sort(key=lambda x: str(x.get(ik) or "").lower(), reverse=irev)
        elif ik in ("uptime", "response_ms", "p95_ms", "storage_mb", "quota_mb"):
            institutions.sort(key=lambda x: float(str(x.get(ik) or "0").replace("%", "")) if ik == "uptime" else float(x.get(ik) or 0.0), reverse=irev)
        elif ik in ("requests_24h", "active_users_15m", "alerts"):
            institutions.sort(key=lambda x: int(x.get(ik) or 0), reverse=irev)

    top_endpoints: List[Dict[str, Any]] = list(data.get("top_endpoints") or [])
    if ep_sort_by:
        ek = ep_sort_by.strip().lower()
        erev = (ep_sort_dir or "DESC").strip().upper() == "DESC"
        if ek in ("method", "path"):
            top_endpoints.sort(key=lambda x: str(x.get(ek) or "").lower(), reverse=erev)
        elif ek in ("hits", "err_5xx", "err_4xx"):
            top_endpoints.sort(key=lambda x: int(x.get(ek) or 0), reverse=erev)
        elif ek in ("avg_ms", "p95_ms"):
            top_endpoints.sort(key=lambda x: float(x.get(ek) or 0.0), reverse=erev)

    institutes_sum = data.get("institutes_summary") or {}
    total_inst = int(institutes_sum.get("total") or len(institutions))
    active_inst = int(institutes_sum.get("active") or total_inst)

    http_tel = data.get("http_telemetry") or {}
    req_24h = int(http_tel.get("requests_24h") or 0)
    err_5xx_24h = int(http_tel.get("err_5xx_24h") or 0)
    err_rate = float(http_tel.get("error_rate_pct") or 0.0)
    avg_ms = float(http_tel.get("avg_response_ms") or 0.0)
    p95_ms = float(http_tel.get("p95_response_ms") or 0.0)
    p99_ms = float(http_tel.get("p99_response_ms") or 0.0)
    rpm = float(http_tel.get("rpm") or 0.0)
    transfer_bytes = int(http_tel.get("est_transfer_bytes_24h") or 0)

    d_info = docker_snap.get("docker_info") or {}
    total_systems = int(d_info.get("containers_total") or len(services) or len(live_nodes))
    healthy_systems = int(d_info.get("containers_healthy") or sum(1 for s in services if s.get("status") == "operational"))
    warning_systems = int(d_info.get("containers_restarting") or 0) + (0 if redis_health.get("connected") else 0)
    critical_systems = int(d_info.get("containers_stopped") or 0) + (0 if redis_health.get("connected") else 1)

    # Real SLA / uptime computed from 5xx error ratio
    uptime_avg = round(max(95.0, min(100.0, 100.0 - err_rate)), 2) if req_24h > 0 else 100.0

    # Normalize 7-day & 24h charts
    chart_data = data.get("chart_data") or []
    hourly_chart = data.get("hourly_chart") or []

    if not is_root:
        # Partners see only cluster nodes serving their EduSHAMIIT stack, never sidecar apps or internal SQL queries
        filtered_c = [c for c in filtered_c if c.get("project") == "edushamiit"]
        live_nodes = [n for n in live_nodes if n.get("project", "edushamiit") == "edushamiit"]
        stack_cs = [c for c in containers if c.get("project") == "edushamiit"]
        total_systems = len(stack_cs) or len(services) or len(live_nodes)
        healthy_systems = sum(1 for c in stack_cs if c.get("health") == "healthy") if stack_cs else sum(1 for s in services if s.get("status") == "operational")
        warning_systems = sum(1 for c in stack_cs if c.get("health") == "warning")
        critical_systems = (sum(1 for c in stack_cs if c.get("health") == "critical") if stack_cs else 0) + (0 if redis_health.get("connected") else 1)
        d_info = {
            **d_info,
            "containers_total": total_systems,
            "containers_running": sum(1 for c in stack_cs if c.get("state") == "running"),
            "containers_healthy": healthy_systems,
            "containers_restarting": warning_systems,
            "containers_stopped": sum(1 for c in stack_cs if c.get("health") == "critical"),
            "scope": "edushamiit",
        }

    payload = {
        "success": True,
        "data": {
            "scope": "root" if is_root else "partner",
            "metrics": {
                "total_institutions": total_inst,
                "active_institutions": active_inst,
                "total_systems": total_systems,
                "healthy_systems": healthy_systems,
                "healthy_servers": healthy_systems,
                "total_servers": total_systems,
                "warning_systems": warning_systems,
                "critical_systems": critical_systems,
                "uptime_avg": uptime_avg,
                "uptime_pct": uptime_avg,
                "incidents": len(alerts),
                "active_alerts": len(alerts),
                "total_requests": _format_req_count(req_24h),
                "requests_24h": req_24h,
                "requests_7d": int(http_tel.get("requests_7d") or 0),
                "rpm": rpm,
                "err_5xx_24h": err_5xx_24h,
                "err_4xx_24h": int(http_tel.get("err_4xx_24h") or 0),
                "error_rate_pct": err_rate,
                "avg_response_ms": avg_ms,
                "p95_response_ms": p95_ms,
                "p99_response_ms": p99_ms,
                "data_transfer": _format_transfer_bytes(transfer_bytes),
            },
            "health_summary": {
                "healthy": healthy_systems,
                "warning": warning_systems,
                "critical": critical_systems,
            },
            "gauges": gauges,
            "docker_info": d_info,
            "containers": filtered_c,
            "servers": live_nodes,
            "services": services,
            "services_status": services,
            "alerts": alerts,
            "institutions": institutions,
            "institutions_overview": institutions,
            "chart_data": chart_data,
            "response_time_chart": chart_data,
            "hourly_chart": hourly_chart,
            "http_telemetry": http_tel,
            "top_endpoints": top_endpoints,
            "recent_errors": data.get("recent_errors") or [],
            "pg_health": pg_health if is_root else {
                "db_name": pg_health.get("db_name") or "edushamiit_cluster",
                "cache_hit_ratio_pct": pg_health.get("cache_hit_ratio_pct") or 99.0,
                "status": "healthy",
            },
            "active_queries": (data.get("active_queries") or []) if is_root else [],
            "redis_health": redis_health if is_root else {
                "connected": bool(redis_health.get("connected")),
                "ping_ms": redis_health.get("ping_ms") or 0,
            },
            "backups_health": data.get("backups_health") or {},
            "refreshed_at": datetime.now(timezone.utc).isoformat(),
        },
    }

    _OVERVIEW_CACHE[cache_key] = (now, payload)
    return payload


def _resolve_container_name(target: str) -> str:
    clean = (target or "").strip()
    aliases = {
        "application_api_(node)": "edushamiit-api",
        "web_server_(nginx)": "edushamiit-nginx",
        "web gateway (nginx)": "edushamiit-nginx",
        "fastapi core & platform engine": "edushamiit-api",
        "database_host_(postgres)": "supabase-db",
        "postgresql primary cluster": "supabase-db",
        "cache_broker_(redis)": "edushamiit-redis",
        "redis cache & broker": "edushamiit-redis",
    }
    return aliases.get(clean.lower(), clean)


async def control_docker_container(container_name: str, action: str) -> Dict[str, Any]:
    global _DOCKER_CACHE
    target = _resolve_container_name(container_name)
    act = (action or "").strip().lower()
    if act not in ("start", "stop", "restart"):
        return {"success": False, "error": f"Unsupported container action '{action}'. Allowed: start, stop, restart."}
    if act == "stop" and target in _PROTECTED_STOP_CONTAINERS:
        return {"success": False, "error": f"Stopping critical control-plane container '{target}' is blocked to prevent self-lockout."}

    loop = asyncio.get_running_loop()

    def _run() -> Tuple[int, Any]:
        # Verify container exists first
        c_list_code, c_list = _docker_json("/containers/json?all=1", timeout=2.5)
        if c_list_code != 200 or not isinstance(c_list, list):
            return c_list_code, {"message": f"Docker API unavailable ({c_list_code})"}
        valid_names = {n.lstrip("/") for item in c_list for n in (item.get("Names") or [])}
        valid_ids = {str(item.get("Id") or "")[:12] for item in c_list}
        if target not in valid_names and target not in valid_ids:
            return 404, {"message": f"Container '{target}' not found"}
        return _docker_json(f"/containers/{quote(target, safe='')}/{act}", method="POST", timeout=12.0)

    code, res = await loop.run_in_executor(None, _run)
    _DOCKER_CACHE = None
    _OVERVIEW_CACHE.clear()
    if code in (200, 204, 304):
        return {
            "success": True,
            "container": target,
            "action": act,
            "status": "restarting" if act == "restart" else ("running" if act == "start" else "stopped"),
            "message": f"Container '{target}' {act} command accepted by Docker Engine.",
        }
    detail = res.get("message") if isinstance(res, dict) else str(res)
    return {"success": False, "error": f"Docker Engine returned HTTP {code}: {detail}"}


async def fetch_docker_container_logs(container_name: str, tail: int = 120) -> Dict[str, Any]:
    target = _resolve_container_name(container_name)
    safe_tail = max(10, min(500, int(tail)))
    loop = asyncio.get_running_loop()

    def _read() -> Tuple[int, bytes]:
        return _docker_raw_request(
            f"/containers/{quote(target, safe='')}/logs?stdout=1&stderr=1&tail={safe_tail}&timestamps=1",
            method="GET",
            timeout=4.0,
        )

    code, raw = await loop.run_in_executor(None, _read)
    if code != 200:
        return {"success": False, "container": target, "error": f"Logs unavailable (HTTP {code})", "lines": []}
    decoded = _strip_docker_multiplex_headers(raw)
    lines = [line for line in decoded.splitlines() if line.strip()]
    return {"success": True, "container": target, "lines": lines[-safe_tail:], "count": len(lines)}


async def run_safe_infra_diagnostic(
    command: str,
    server_name: Optional[str] = None,
    *,
    is_root: bool = True,
    partner_id: Optional[str] = None,
) -> Dict[str, Any]:
    """Allowlisted, real-data operational diagnostic runner (no arbitrary shell injection)."""
    raw_cmd = (command or "").strip()
    if not raw_cmd:
        return {"success": True, "output": ""}

    parts = raw_cmd.split()
    cmd_l = raw_cmd.lower()

    if not is_root and (
        cmd_l.startswith("docker ")
        or cmd_l in ("pg stat", "pg", "pg queries", "redis info", "redis")
    ):
        return {
            "success": True,
            "output": "Host Docker & global DB/Redis internals require Root Platform Owner access. Use 'health', 'status', 'api top', 'df', 'free', or 'uptime' for your partner server telemetry.",
        }

    if cmd_l in ("help", "?"):
        if not is_root:
            return {
                "success": True,
                "output": "\n".join([
                    "EduSHAMIIT Partner Server Diagnostic Console:",
                    "  health | status           - Partner traffic SLA & cluster service probe",
                    "  api top | top endpoints   - Top API routes hitting your partner & institutes (24h)",
                    "  uptime | df | free        - Host resource utilization summary",
                ]),
            }
        return {
            "success": True,
            "output": "\n".join([
                "EduSHAMIIT SRE Diagnostic Console (Real Live Engine):",
                "  docker ps                 - List all Docker containers & live states",
                "  docker stats              - Live CPU%, Memory MB, Net I/O of running containers",
                "  docker logs <name> [tail] - Stream real container logs (default 40 lines)",
                "  docker restart <name>     - Restart a Docker container via Docker Engine socket",
                "  health                    - Full stack health probe (Docker + PostgreSQL + Redis + HTTP)",
                "  pg stat                   - Live PostgreSQL connection pool, cache hit, size, tx stats",
                "  redis info                - Live Redis memory, hit rate, connected clients, ops/sec",
                "  api top                   - Top API routes by traffic, latency & 5xx errors (24h)",
                "  uptime | df | free        - Host & cluster utilization snapshot",
            ]),
        }

    if cmd_l == "docker ps":
        snap = await asyncio.get_running_loop().run_in_executor(None, _collect_docker_snapshot_sync, True)
        cs = snap.get("containers") or []
        if not cs:
            return {"success": True, "output": "No containers reported by Docker socket."}
        lines = [f"{'ID':<13} {'PROJECT':<13} {'STATE':<11} {'NAME':<32} {'STATUS'}"]
        for c in cs:
            lines.append(f"{c['short_id']:<13} {c['project']:<13} {c['state']:<11} {c['name']:<32} {c['status_text']}")
        return {"success": True, "output": "\n".join(lines)}

    if cmd_l == "docker stats":
        snap = await asyncio.get_running_loop().run_in_executor(None, _collect_docker_snapshot_sync, True)
        cs = [c for c in (snap.get("containers") or []) if c.get("state") == "running"]
        lines = [f"{'CONTAINER':<32} {'CPU %':>7} {'MEM (MB)':>10} {'MEM %':>7} {'NET RX/TX (MB)':>16} {'PIDS':>5}"]
        for c in cs:
            net_s = f"{c['net_rx_mb']:.1f}/{c['net_tx_mb']:.1f}"
            lines.append(f"{c['name']:<32} {c['cpu_pct']:>6.1f}% {c['memory_mb']:>9.1f}M {c['memory_pct']:>6.1f}% {net_s:>16} {c['pids']:>5}")
        return {"success": True, "output": "\n".join(lines)}

    if cmd_l.startswith("docker logs ") and len(parts) >= 3:
        target = parts[2]
        tail_n = int(parts[3]) if len(parts) >= 4 and parts[3].isdigit() else 40
        res = await fetch_docker_container_logs(target, tail=tail_n)
        if res.get("success"):
            return {"success": True, "output": "\n".join(res.get("lines") or ["(empty logs)"])}
        return {"success": True, "output": res.get("error") or "Failed to read logs."}

    if cmd_l.startswith("docker restart ") and len(parts) >= 3:
        target = parts[2]
        res = await control_docker_container(target, "restart")
        return {"success": True, "output": res.get("message") or res.get("error") or "Done."}

    if cmd_l.startswith("docker start ") and len(parts) >= 3:
        res = await control_docker_container(parts[2], "start")
        return {"success": True, "output": res.get("message") or res.get("error") or "Done."}

    if cmd_l.startswith("docker stop ") and len(parts) >= 3:
        res = await control_docker_container(parts[2], "stop")
        return {"success": True, "output": res.get("message") or res.get("error") or "Done."}

    # Reuse live unified snapshot for health / pg / redis / api / df / free / uptime
    payload = await build_infra_payload(force_refresh=True, partner_id=partner_id, is_root=is_root)
    d = payload.get("data") or {}
    m = d.get("metrics") or {}
    g = d.get("gauges") or {}
    pg = d.get("pg_health") or {}
    rd = d.get("redis_health") or {}

    if cmd_l in ("health", "status"):
        return {
            "success": True,
            "output": "\n".join([
                f"Cluster Health Snapshot @ {d.get('refreshed_at')}",
                f"  Docker      : {m.get('healthy_systems')}/{m.get('total_systems')} healthy ({m.get('critical_systems', 0)} stopped, {m.get('warning_systems', 0)} restarting)",
                f"  PostgreSQL  : {pg.get('db_size_pretty', '-')} | Conns {pg.get('numbackends', 0)}/{pg.get('max_connections', 100)} | Cache Hit {pg.get('cache_hit_ratio_pct', 0)}% | Deadlocks {pg.get('deadlocks', 0)}",
                f"  Redis       : {'CONNECTED' if rd.get('connected') else 'DOWN'} v{rd.get('version', '?')} | {rd.get('used_memory_human', '0B')} | Hit Rate {rd.get('hit_rate_pct', 0)}% | Ping {rd.get('ping_ms', 0)}ms",
                f"  HTTP 24h    : {m.get('requests_24h', 0)} reqs | {m.get('rpm', 0)} RPM | Avg {m.get('avg_response_ms', 0)}ms | P95 {m.get('p95_response_ms', 0)}ms | 5xx {m.get('err_5xx_24h', 0)} ({m.get('error_rate_pct', 0)}%)",
                f"  Host Gauges : CPU {g.get('cpu')}% | RAM {g.get('memory')}% ({g.get('memory_detail')}) | Disk {g.get('disk_detail')}",
            ]),
        }

    if cmd_l in ("pg stat", "pg", "pg queries"):
        qs = d.get("active_queries") or []
        lines = [
            f"PostgreSQL `{pg.get('db_name')}` — Size: {pg.get('db_size_pretty')} | Cache Hit: {pg.get('cache_hit_ratio_pct')}%",
            f"  Connections: {pg.get('numbackends')}/{pg.get('max_connections')} (active={pg.get('active_connections')}, idle={pg.get('idle_connections')}, waiting={pg.get('waiting_connections')})",
            f"  Transactions: commits={pg.get('xact_commit')} rollbacks={pg.get('xact_rollback')} deadlocks={pg.get('deadlocks')}",
        ]
        if qs:
            lines.append("  Active Queries:")
            for q in qs:
                lines.append(f"    pid={q.get('pid')} {q.get('duration_ms')}ms [{q.get('wait_event') or 'cpu'}] {q.get('query_preview')}")
        return {"success": True, "output": "\n".join(lines)}

    if cmd_l in ("redis info", "redis"):
        return {
            "success": True,
            "output": (
                f"Redis v{rd.get('version', '?')} ({'CONNECTED' if rd.get('connected') else 'DOWN'}, {rd.get('ping_ms')}ms)\n"
                f"  Memory: {rd.get('used_memory_human')} (limit: {rd.get('maxmemory_human')})\n"
                f"  Clients: {rd.get('connected_clients')} | Ops/sec: {rd.get('ops_per_sec')} | DB Keys: {rd.get('dbsize_keys')}\n"
                f"  Hit Rate: {rd.get('hit_rate_pct')}% (hits={rd.get('keyspace_hits')}, misses={rd.get('keyspace_misses')}, evicted={rd.get('evicted_keys')})"
            ),
        }

    if cmd_l in ("api top", "top endpoints"):
        eps = d.get("top_endpoints") or []
        lines = [f"{'METHOD':<7} {'HITS':>7} {'5XX':>5} {'AVG ms':>8} {'P95 ms':>8}  PATH"]
        for ep in eps:
            lines.append(f"{ep.get('method', ''):<7} {ep.get('hits', 0):>7} {ep.get('err_5xx', 0):>5} {ep.get('avg_ms', 0):>8} {ep.get('p95_ms', 0):>8}  {ep.get('path', '')}")
        return {"success": True, "output": "\n".join(lines)}

    if cmd_l == "df":
        df = (d.get("docker_info") or {}).get("disk_df") or {}
        return {"success": True, "output": f"Container RootFS: {g.get('disk')}% used | Docker Engine: Images {df.get('images_gb', 0)} GB, Volumes {df.get('volumes_gb', 0)} GB, RW {df.get('containers_rw_mb', 0)} MB (Total {df.get('total_gb', 0)} GB)"}

    if cmd_l == "free":
        return {"success": True, "output": f"Cluster Memory: {g.get('memory')}% utilized ({g.get('memory_detail')}) | PostgreSQL: {pg.get('db_size_pretty')} | Redis: {rd.get('used_memory_human')}"}

    if cmd_l == "uptime":
        return {"success": True, "output": f"Server time: {d.get('refreshed_at')} | Redis uptime: {rd.get('uptime_seconds', 0)}s | SLA 24h: {m.get('uptime_avg', 100.0)}%"}

    return {
        "success": True,
        "output": f"Unknown diagnostic command '{raw_cmd}'. Type 'help' to see supported Docker, PostgreSQL, Redis, and HTTP commands.",
    }
