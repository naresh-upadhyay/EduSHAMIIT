import asyncio
import base64
import ctypes
import gc
import gzip
import hashlib
import hmac
import json
import mimetypes
import os
import secrets
from collections import defaultdict, deque
from datetime import date, datetime, time as dt_time, timedelta, timezone
from decimal import Decimal
from typing import Any, Dict, List, Optional, Set, Tuple
from urllib.parse import quote
from uuid import UUID

import httpx
import psycopg2
from psycopg2 import sql as pg_sql
from psycopg2.extras import RealDictCursor, execute_values

from app.config import settings
from app.services.minio_client import minio_client

try:
    from cryptography.fernet import Fernet, InvalidToken
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC
    CRYPTO_OK = True
except Exception:
    CRYPTO_OK = False


BACKUP_ROOT_DIR = "/app/assets/backups"
ASSETS_ROOT_DIR = "/app/assets"
ENC_MAGIC = b"EDUBKP2ENC:"
FORMAT_NAME = "EDUSHAMIIT_INSTITUTE_BACKUP"
FORMAT_VERSION = "2.1"

# Internal operational/audit/platform-infra tables excluded from tenant wipe & restore
EXCLUDED_PUBLIC_TABLES = {
    "schema_migrations",
    "platform_users",
    "platform_audit_logs",
    "platform_settings",
    "platform_sessions",
    "platform_subscriptions",
    "platform_support_sessions",
    "backup_records",
    "data_deletion_requests",
    "institute_storage_usage",
    "infra_metrics",
    "api_request_logs",
    "institute_backup_archives",
    "institute_backup_schedules",
}

SECTION_PREFIX_RULES: Dict[str, Tuple[str, ...]] = {
    "config": (
        "institutes",
        "system_configurations",
        "institute_",
        "lookup_",
        "role",
        "academic_years",
        "departments",
        "campuses",
    ),
    "users": (
        "profiles",
        "user_",
        "students",
        "teachers",
        "staff",
        "parents",
        "guardians",
        "hr_",
        "recruitment_",
        "onboarding_",
    ),
    "academics": (
        "class",
        "section",
        "subject",
        "timetable",
        "attendance",
        "exam",
        "result",
        "assessment",
        "grade",
        "lms_",
        "live_class",
        "live_broadcast",
        "broadcast_",
        "whiteboard",
        "work_",
        "leaderboard",
        "library",
        "assignment",
        "homework",
        "xp_",
        "academic_",
    ),
    "finance": (
        "fee",
        "payment",
        "invoice",
        "salary",
        "payroll",
        "finance",
        "expense",
        "transaction",
        "receipt",
        "discount",
        "scholarship",
    ),
    "communication": (
        "notice",
        "announcement",
        "message",
        "chat",
        "notification",
        "alert",
        "contact",
        "ticket",
        "email",
        "sms",
        "communication",
    ),
    "operations": (
        "hostel",
        "transport",
        "route",
        "vehicle",
        "visitor",
        "inventory",
        "campus",
        "space_",
        "maintenance",
        "safety",
        "device",
        "iot",
        "calendar",
        "schedule",
        "document",
    ),
}


def _release_process_memory() -> None:
    """Promptly return freed heap arenas to Linux kernel after large streaming backups/restores."""
    try:
        gc.collect()
    except Exception:
        pass
    try:
        libc = ctypes.CDLL("libc.so.6")
        libc.malloc_trim(0)
    except Exception:
        pass


def _now_utc() -> datetime:
    return datetime.now(timezone.utc)


def _derive_fernet_key(passphrase: str, salt: bytes) -> bytes:
    if not CRYPTO_OK:
        raise RuntimeError("Cryptography package is not available on this server")
    kdf = PBKDF2HMAC(
        algorithm=hashes.SHA256(),
        length=32,
        salt=salt,
        iterations=200000,
    )
    return base64.urlsafe_b64encode(kdf.derive(passphrase.encode("utf-8")))


def _default_vault_passphrase() -> str:
    key = (
        os.environ.get("VAULT_ENCRYPTION_KEY")
        or os.environ.get("JWT_SECRET")
        or os.environ.get("SUPABASE_JWT_SECRET")
        or os.environ.get("APP_SECRET_KEY")
    )
    if key:
        return key
    if os.environ.get("TESTING") == "1":
        return "pytest-ephemeral-backup-key"
    raise RuntimeError("VAULT_ENCRYPTION_KEY or JWT_SECRET must be set for backup encryption")


def _json_safe_value(val: Any) -> Any:
    if val is None or isinstance(val, (bool, int, float, str)):
        return val
    if isinstance(val, UUID):
        return str(val)
    if isinstance(val, datetime):
        return val.isoformat()
    if isinstance(val, date):
        return val.isoformat()
    if isinstance(val, dt_time):
        return val.isoformat()
    if isinstance(val, Decimal):
        return str(val)
    if isinstance(val, (bytes, bytearray, memoryview)):
        raw = bytes(val)
        return {"__b64__": base64.b64encode(raw).decode("ascii")}
    if isinstance(val, dict):
        return {str(k): _json_safe_value(v) for k, v in val.items()}
    if isinstance(val, (list, tuple, set)):
        return [_json_safe_value(v) for v in val]
    return str(val)


def _file_sha256_and_size(file_path: str) -> Tuple[str, int]:
    h = hashlib.sha256()
    total = 0
    with open(file_path, "rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
            total += len(chunk)
    return h.hexdigest(), total


def _iter_file_chunks(file_path: str, chunk_size: int = 1024 * 1024):
    with open(file_path, "rb") as f:
        while True:
            chunk = f.read(chunk_size)
            if not chunk:
                break
            yield chunk


def _collect_asset_tokens(val: Any, token_set: Set[str], max_tokens: int = 200000) -> None:
    if len(token_set) >= max_tokens or val is None:
        return
    if isinstance(val, str):
        s = val.strip()
        if 3 <= len(s) <= 512 and ("/" in s or "." in s):
            token_set.add(s)
            base_url = s.split("?", 1)[0]
            token_set.add(base_url)
            bn = os.path.basename(base_url)
            if bn:
                token_set.add(bn)
            if "/storage/v1/object/" in base_url:
                suffix = base_url.split("/storage/v1/object/", 1)[1].lstrip("/")
                token_set.add(suffix)
                if "/" in suffix:
                    parts = suffix.split("/", 2)
                    if parts[0] in ("public", "sign", "authenticated") and len(parts) == 3:
                        token_set.add(parts[2])
        return
    if isinstance(val, dict):
        for v in val.values():
            _collect_asset_tokens(v, token_set, max_tokens=max_tokens)
            if len(token_set) >= max_tokens:
                return
    elif isinstance(val, (list, tuple)):
        for v in val:
            _collect_asset_tokens(v, token_set, max_tokens=max_tokens)
            if len(token_set) >= max_tokens:
                return


def _canonical_row_bytes(row: Dict[str, Any]) -> bytes:
    return json.dumps(row, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")


def _compute_streaming_doc_digest(doc: Dict[str, Any]) -> str:
    section_digests: Dict[str, str] = {}
    tables = doc.get("tables") or {}
    ref_tables = doc.get("reference_tables") or {}
    storage = doc.get("storage") or {}

    for fq, rows in tables.items():
        if not rows:
            continue
        h = hashlib.sha256()
        for r in rows:
            h.update(_canonical_row_bytes(r))
            h.update(b"\n")
        section_digests[f"table:{fq}"] = h.hexdigest()

    for rfq, rows in ref_tables.items():
        if not rows:
            continue
        h = hashlib.sha256()
        for r in rows:
            h.update(_canonical_row_bytes(r))
            h.update(b"\n")
        section_digests[f"ref:{rfq}"] = h.hexdigest()

    storage_digests = {
        "buckets": [b.get("id") for b in (storage.get("buckets") or [])],
        "objects": [(o.get("bucket_id"), o.get("name"), o.get("sha256")) for o in (storage.get("objects") or [])],
        "local_assets": [(a.get("rel_path"), a.get("sha256")) for a in (storage.get("local_assets") or [])],
    }
    section_digests["storage"] = hashlib.sha256(
        json.dumps(storage_digests, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    ).hexdigest()

    return hashlib.sha256(
        json.dumps(section_digests, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    ).hexdigest()


def _canonical_payload_hash(tables_payload: Dict[str, Any], ref_payload: Dict[str, Any], storage_payload: Dict[str, Any]) -> str:
    envelope = {
        "tables": tables_payload,
        "reference_tables": ref_payload,
        "storage_digests": {
            "buckets": [b.get("id") for b in (storage_payload.get("buckets") or [])],
            "objects": [(o.get("bucket_id"), o.get("name"), o.get("sha256")) for o in (storage_payload.get("objects") or [])],
            "local_assets": [(a.get("rel_path"), a.get("sha256")) for a in (storage_payload.get("local_assets") or [])],
        },
    }
    canonical = json.dumps(envelope, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return hashlib.sha256(canonical).hexdigest()


def _matches_sections(table_name: str, include_sections: Optional[List[str]]) -> bool:
    if not include_sections or "all" in include_sections or "full" in include_sections:
        return True
    lower = table_name.lower()
    if lower in ("institutes", "system_configurations", "profiles"):
        return True
    for sec in include_sections:
        prefixes = SECTION_PREFIX_RULES.get(sec, ())
        for p in prefixes:
            if lower == p or lower.startswith(p):
                return True
    return False


def _get_schema_metadata(cur) -> Dict[str, Any]:
    cur.execute(
        """
        SELECT t.table_schema, t.table_name
        FROM information_schema.tables t
        WHERE t.table_schema = 'public'
          AND t.table_type = 'BASE TABLE'
        ORDER BY t.table_name;
        """
    )
    all_public_tables = [
        r["table_name"]
        for r in cur.fetchall()
        if r["table_name"] not in EXCLUDED_PUBLIC_TABLES and not r["table_name"].startswith("platform_")
    ]

    cur.execute(
        """
        SELECT
            c.table_schema,
            c.table_name,
            c.column_name,
            c.ordinal_position,
            c.data_type,
            c.udt_name,
            c.is_nullable,
            c.column_default,
            c.is_generated,
            c.is_identity,
            c.identity_generation
        FROM information_schema.columns c
        WHERE (c.table_schema = 'public' OR (c.table_schema = 'auth' AND c.table_name IN ('users', 'identities')))
        ORDER BY c.table_schema, c.table_name, c.ordinal_position;
        """
    )
    columns_by_table: Dict[str, List[Dict[str, Any]]] = defaultdict(list)
    for r in cur.fetchall():
        fq = f"{r['table_schema']}.{r['table_name']}"
        columns_by_table[fq].append(dict(r))

    cur.execute(
        """
        SELECT
            n.nspname AS table_schema,
            cls.relname AS table_name,
            att.attname AS column_name
        FROM pg_index ix
        JOIN pg_class cls ON cls.oid = ix.indrelid
        JOIN pg_namespace n ON n.oid = cls.relnamespace
        JOIN pg_attribute att ON att.attrelid = cls.oid AND att.attnum = ANY(ix.indkey)
        WHERE ix.indisprimary
          AND (n.nspname = 'public' OR (n.nspname = 'auth' AND cls.relname IN ('users', 'identities')))
        ORDER BY n.nspname, cls.relname, att.attnum;
        """
    )
    pks_by_table: Dict[str, List[str]] = defaultdict(list)
    for r in cur.fetchall():
        fq = f"{r['table_schema']}.{r['table_name']}"
        if r["column_name"] not in pks_by_table[fq]:
            pks_by_table[fq].append(r["column_name"])

    cur.execute(
        """
        SELECT
            cn.nspname AS child_schema,
            c_rel.relname AS child_table,
            ca.attname AS child_col,
            pn.nspname AS parent_schema,
            p_rel.relname AS parent_table,
            pa.attname AS parent_col,
            con.conname AS constraint_name
        FROM pg_constraint con
        JOIN pg_class c_rel ON c_rel.oid = con.conrelid
        JOIN pg_namespace cn ON cn.oid = c_rel.relnamespace
        JOIN pg_class p_rel ON p_rel.oid = con.confrelid
        JOIN pg_namespace pn ON pn.oid = p_rel.relnamespace
        JOIN LATERAL unnest(con.conkey, con.confkey) WITH ORDINALITY AS k(ck, pk, ord) ON TRUE
        JOIN pg_attribute ca ON ca.attrelid = c_rel.oid AND ca.attnum = k.ck
        JOIN pg_attribute pa ON pa.attrelid = p_rel.oid AND pa.attnum = k.pk
        WHERE con.contype = 'f'
          AND cn.nspname = 'public'
          AND pn.nspname IN ('public', 'auth')
        ORDER BY child_table, conname, k.ord;
        """
    )
    fks_by_child: Dict[str, List[Dict[str, str]]] = defaultdict(list)
    for r in cur.fetchall():
        fks_by_child[f"public.{r['child_table']}"].append(
            {
                "child_table": r["child_table"],
                "child_col": r["child_col"],
                "parent_schema": r["parent_schema"],
                "parent_table": r["parent_table"],
                "parent_fq": f"{r['parent_schema']}.{r['parent_table']}",
                "parent_col": r["parent_col"],
            }
        )

    return {
        "public_tables": all_public_tables,
        "columns_by_table": columns_by_table,
        "pks_by_table": pks_by_table,
        "fks_by_child": fks_by_child,
    }


def _discover_tenant_tables(
    meta: Dict[str, Any],
    include_sections: Optional[List[str]] = None,
) -> Tuple[List[str], Dict[str, str], Dict[str, int], List[str]]:
    """
    Identify all public tables scoped to an institute:
    - public.institutes (hop 0)
    - direct institute_id tables (hop 1)
    - multi-hop FK children reachable from institutes or direct institute_id tables (hop 2..N)
    - shared catalog/reference tables not bound to a single institute (for cross-server portability)
    Returns (topo_tenant_tables, scope_kind_by_fq, hop_depth_by_fq, reference_table_fqs).
    """
    public_tables = meta["public_tables"]
    columns_by_table = meta["columns_by_table"]
    fks_by_child = meta["fks_by_child"]

    scope_kind: Dict[str, str] = {}
    hop_depth: Dict[str, int] = {}

    if "institutes" in public_tables:
        scope_kind["public.institutes"] = "root_institute"
        hop_depth["public.institutes"] = 0

    for tbl in public_tables:
        fq = f"public.{tbl}"
        if not _matches_sections(tbl, include_sections):
            continue
        col_names = {c["column_name"] for c in columns_by_table.get(fq, [])}
        if "institute_id" in col_names:
            scope_kind[fq] = "direct_institute_id"
            hop_depth[fq] = 1

    # Expand multi-hop FK children strictly wave by wave so hop_depth is exact
    changed = True
    hop = 2
    while changed and hop <= 8:
        changed = False
        for tbl in public_tables:
            fq = f"public.{tbl}"
            if fq in scope_kind or not _matches_sections(tbl, include_sections):
                continue
            for fk in fks_by_child.get(fq, []):
                pfq = fk["parent_fq"]
                if pfq in scope_kind and pfq != fq:
                    scope_kind[fq] = "fk_child"
                    hop_depth[fq] = hop
                    changed = True
                    break
        hop += 1

    included_fqs = sorted(scope_kind.keys())
    included_set = set(included_fqs)

    # Sort tenant tables: Kahn topological sort, breaking cycles by lowest (hop_depth, indeg, name)
    adj: Dict[str, Set[str]] = defaultdict(set)
    indeg: Dict[str, int] = {fq: 0 for fq in included_fqs}
    for fq in included_fqs:
        for fk in fks_by_child.get(fq, []):
            pfq = fk["parent_fq"]
            if pfq in included_set and pfq != fq and fq not in adj[pfq]:
                adj[pfq].add(fq)
                indeg[fq] += 1

    remaining = set(included_fqs)
    topo: List[str] = []
    while remaining:
        zeros = sorted([fq for fq in remaining if indeg[fq] == 0], key=lambda x: (hop_depth.get(x, 9), x))
        if zeros:
            node = zeros[0]
        else:
            # Cycle tie-breaker: pick parent-most hop depth first
            node = min(remaining, key=lambda x: (hop_depth.get(x, 9), indeg[x], x))
        remaining.remove(node)
        topo.append(node)
        for nxt in sorted(adj.get(node, ())):
            if nxt in remaining:
                indeg[nxt] = max(0, indeg[nxt] - 1)

    reference_fqs = [
        f"public.{tbl}"
        for tbl in public_tables
        if f"public.{tbl}" not in included_set
        and (not include_sections or "all" in include_sections or "full" in include_sections)
    ]

    return topo, scope_kind, hop_depth, reference_fqs


def _stream_storage_assets_to_gz(
    gz_f,
    buckets: List[Dict[str, Any]],
    obj_rows: List[Dict[str, Any]],
    institute_id: str,
    exported_entity_ids: Set[str],
    asset_tokens: Set[str],
    include_all_storage: bool = False,
) -> Dict[str, Any]:
    """
    Stream matching Supabase Storage objects and /app/assets files directly into gz_f
    one object at a time (<20 MB peak RAM regardless of archive size).
    """
    sb_url = os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/")
    service_key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", os.environ.get("SERVICE_ROLE_KEY", ""))
    headers = {"Authorization": f"Bearer {service_key}", "apikey": service_key} if service_key else {}

    gz_f.write('{"buckets":')
    gz_f.write(json.dumps(buckets, separators=(",", ":"), ensure_ascii=False))
    gz_f.write(',"objects":[')

    obj_digests: List[Tuple[str, str, str]] = []
    local_digests: List[Tuple[str, str]] = []
    total_storage_bytes = 0
    first_obj = True

    with httpx.Client(timeout=30.0) as client:
        for obj in obj_rows:
            bucket_id = str(obj.get("bucket_id") or "")
            name = str(obj.get("name") or "")
            if not bucket_id or not name:
                continue

            is_match = include_all_storage
            if not is_match:
                bn = os.path.basename(name)
                if institute_id in name:
                    is_match = True
                elif obj.get("owner") and str(obj["owner"]) in exported_entity_ids:
                    is_match = True
                elif obj.get("owner_id") and str(obj["owner_id"]) in exported_entity_ids:
                    is_match = True
                elif name in asset_tokens or f"{bucket_id}/{name}" in asset_tokens or (bn and bn in asset_tokens):
                    is_match = True
                else:
                    first_seg = name.split("/", 1)[0].split(".", 1)[0]
                    if first_seg.startswith("group_"):
                        first_seg = first_seg[6:]
                    if first_seg in exported_entity_ids:
                        is_match = True

            if not is_match:
                continue

            raw_bytes: Optional[bytes] = None
            if headers:
                try:
                    encoded_name = quote(name, safe="/")
                    resp = client.get(f"{sb_url}/storage/v1/object/{bucket_id}/{encoded_name}", headers=headers)
                    if resp.status_code == 200:
                        raw_bytes = resp.content
                except Exception:
                    pass
            if raw_bytes is None and minio_client.s3:
                try:
                    s3_obj = minio_client.s3.get_object(Bucket=bucket_id, Key=name)
                    raw_bytes = s3_obj["Body"].read()
                except Exception:
                    pass

            if raw_bytes is not None:
                sha = hashlib.sha256(raw_bytes).hexdigest()
                sz = len(raw_bytes)
                item = {
                    "id": obj.get("id"),
                    "bucket_id": bucket_id,
                    "name": name,
                    "metadata": _json_safe_value(obj.get("metadata") or {}),
                    "size_bytes": sz,
                    "sha256": sha,
                    "data_b64": base64.b64encode(raw_bytes).decode("ascii"),
                }
                del raw_bytes
                if not first_obj:
                    gz_f.write(",")
                first_obj = False
                gz_f.write(json.dumps(item, separators=(",", ":"), ensure_ascii=False))
                del item
                obj_digests.append((bucket_id, name, sha))
                total_storage_bytes += sz

    gz_f.write('],"local_assets":[')
    first_asset = True

    if os.path.isdir(ASSETS_ROOT_DIR):
        for root, dirs, files in os.walk(ASSETS_ROOT_DIR):
            dirs[:] = [d for d in dirs if d != "backups"]
            for fn in files:
                full_p = os.path.join(root, fn)
                rel_p = os.path.relpath(full_p, ASSETS_ROOT_DIR).replace("\\", "/")
                is_asset_match = (
                    include_all_storage
                    or (institute_id in rel_p)
                    or (rel_p in asset_tokens)
                    or (fn in asset_tokens)
                )
                if not is_asset_match:
                    stem = fn.split(".", 1)[0]
                    if stem in exported_entity_ids:
                        is_asset_match = True
                if not is_asset_match:
                    continue
                try:
                    with open(full_p, "rb") as f:
                        fbytes = f.read()
                    sha = hashlib.sha256(fbytes).hexdigest()
                    sz = len(fbytes)
                    item = {
                        "rel_path": rel_p,
                        "size_bytes": sz,
                        "sha256": sha,
                        "data_b64": base64.b64encode(fbytes).decode("ascii"),
                    }
                    del fbytes
                    if not first_asset:
                        gz_f.write(",")
                    first_asset = False
                    gz_f.write(json.dumps(item, separators=(",", ":"), ensure_ascii=False))
                    del item
                    local_digests.append((rel_p, sha))
                    total_storage_bytes += sz
                except Exception:
                    pass

    total_files = len(obj_digests) + len(local_digests)
    gz_f.write(f'],"total_files":{total_files},"total_bytes":{total_storage_bytes}}}')

    return {
        "buckets_count": len(buckets),
        "objects_count": len(obj_digests),
        "local_assets_count": len(local_digests),
        "total_files": total_files,
        "total_bytes": total_storage_bytes,
        "storage_digests": {
            "buckets": [b.get("id") for b in buckets],
            "objects": obj_digests,
            "local_assets": local_digests,
        },
    }


def _export_storage_assets_sync(
    cur,
    institute_id: str,
    exported_entity_ids: Set[str],
    exported_url_blobs: List[str],
    include_all_storage: bool = False,
) -> Dict[str, Any]:
    """
    Export matching Supabase Storage buckets, objects, and /app/assets files
    for complete portable disaster recovery & server migration.
    """
    buckets: List[Dict[str, Any]] = []
    objects_out: List[Dict[str, Any]] = []
    local_assets_out: List[Dict[str, Any]] = []

    try:
        cur.execute("SELECT id, name, public, file_size_limit, allowed_mime_types FROM storage.buckets ORDER BY name;")
        buckets = [_json_safe_value(dict(b)) for b in cur.fetchall()]
    except Exception:
        buckets = []

    sb_url = os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/")
    service_key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", os.environ.get("SERVICE_ROLE_KEY", ""))
    headers = {"Authorization": f"Bearer {service_key}", "apikey": service_key} if service_key else {}

    combined_text_corpus = "\n".join(exported_url_blobs)

    try:
        cur.execute(
            """
            SELECT id::text AS id, bucket_id, name, owner::text AS owner, owner_id::text AS owner_id,
                   metadata, created_at, updated_at
            FROM storage.objects
            WHERE name NOT LIKE 'backups/%'
            ORDER BY bucket_id, name;
            """
        )
        obj_rows = [dict(r) for r in cur.fetchall()]
    except Exception:
        obj_rows = []

    with httpx.Client(timeout=20.0) as client:
        for obj in obj_rows:
            bucket_id = str(obj.get("bucket_id") or "")
            name = str(obj.get("name") or "")
            if not bucket_id or not name:
                continue

            # Determine institute ownership strictly unless include_all_storage is explicitly enabled
            is_match = include_all_storage
            if not is_match:
                if institute_id in name:
                    is_match = True
                elif obj.get("owner") and str(obj["owner"]) in exported_entity_ids:
                    is_match = True
                elif obj.get("owner_id") and str(obj["owner_id"]) in exported_entity_ids:
                    is_match = True
                elif name in combined_text_corpus:
                    is_match = True
                else:
                    first_seg = name.split("/", 1)[0].split(".", 1)[0]
                    if first_seg.startswith("group_"):
                        first_seg = first_seg[6:]
                    if first_seg in exported_entity_ids:
                        is_match = True

            if not is_match:
                continue

            raw_bytes: Optional[bytes] = None
            if headers:
                try:
                    encoded_name = quote(name, safe="/")
                    resp = client.get(f"{sb_url}/storage/v1/object/{bucket_id}/{encoded_name}", headers=headers)
                    if resp.status_code == 200:
                        raw_bytes = resp.content
                except Exception:
                    pass
            if raw_bytes is None and minio_client.s3:
                try:
                    s3_obj = minio_client.s3.get_object(Bucket=bucket_id, Key=name)
                    raw_bytes = s3_obj["Body"].read()
                except Exception:
                    pass

            if raw_bytes is not None:
                objects_out.append({
                    "id": obj.get("id"),
                    "bucket_id": bucket_id,
                    "name": name,
                    "metadata": _json_safe_value(obj.get("metadata") or {}),
                    "size_bytes": len(raw_bytes),
                    "sha256": hashlib.sha256(raw_bytes).hexdigest(),
                    "data_b64": base64.b64encode(raw_bytes).decode("ascii"),
                })

    # Walk /app/assets excluding backups directory
    if os.path.isdir(ASSETS_ROOT_DIR):
        for root, dirs, files in os.walk(ASSETS_ROOT_DIR):
            dirs[:] = [d for d in dirs if d != "backups"]
            for fn in files:
                full_p = os.path.join(root, fn)
                rel_p = os.path.relpath(full_p, ASSETS_ROOT_DIR).replace("\\", "/")
                is_asset_match = include_all_storage or (institute_id in rel_p) or (rel_p in combined_text_corpus) or (fn in combined_text_corpus)
                if not is_asset_match:
                    # Also match files whose parent stem UUID is in exported entities
                    stem = fn.split(".", 1)[0]
                    if stem in exported_entity_ids:
                        is_asset_match = True
                if not is_asset_match:
                    continue
                try:
                    with open(full_p, "rb") as f:
                        fbytes = f.read()
                    local_assets_out.append({
                        "rel_path": rel_p,
                        "size_bytes": len(fbytes),
                        "sha256": hashlib.sha256(fbytes).hexdigest(),
                        "data_b64": base64.b64encode(fbytes).decode("ascii"),
                    })
                except Exception:
                    pass

    total_storage_bytes = sum(o["size_bytes"] for o in objects_out) + sum(a["size_bytes"] for a in local_assets_out)
    return {
        "buckets": buckets,
        "objects": objects_out,
        "local_assets": local_assets_out,
        "total_files": len(objects_out) + len(local_assets_out),
        "total_bytes": total_storage_bytes,
    }


def _restore_storage_assets_sync(storage_doc: Dict[str, Any]) -> Dict[str, Any]:
    buckets = storage_doc.get("buckets") or []
    objects = storage_doc.get("objects") or []
    local_assets = storage_doc.get("local_assets") or []

    sb_url = os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/")
    service_key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", os.environ.get("SERVICE_ROLE_KEY", ""))
    headers = {"Authorization": f"Bearer {service_key}", "apikey": service_key} if service_key else {}

    buckets_ensured = 0
    objects_restored = 0
    assets_restored = 0
    failed_items: List[str] = []

    with httpx.Client(timeout=30.0) as client:
        for b in buckets:
            bid = str(b.get("id") or b.get("name") or "")
            if not bid:
                continue
            if headers:
                try:
                    resp = client.post(
                        f"{sb_url}/storage/v1/bucket",
                        headers=headers,
                        json={
                            "id": bid,
                            "name": str(b.get("name") or bid),
                            "public": bool(b.get("public", True)),
                        },
                    )
                    if resp.status_code in (200, 201, 400, 409):
                        buckets_ensured += 1
                except Exception:
                    pass
            if minio_client.s3:
                try:
                    minio_client.s3.create_bucket(Bucket=bid)
                except Exception:
                    pass

        for obj in objects:
            bucket_id = str(obj.get("bucket_id") or "")
            name = str(obj.get("name") or "")
            b64 = obj.get("data_b64") or ""
            expected_sha = str(obj.get("sha256") or "")
            if not bucket_id or not name or not b64:
                continue
            raw_bytes = base64.b64decode(b64)
            if expected_sha and hashlib.sha256(raw_bytes).hexdigest() != expected_sha:
                failed_items.append(f"storage:{bucket_id}/{name} (sha256 mismatch)")
                continue
            meta = obj.get("metadata") or {}
            mime = str(meta.get("mimetype") or mimetypes.guess_type(name)[0] or "application/octet-stream")
            uploaded = False
            if headers:
                try:
                    up_headers = {
                        **headers,
                        "Content-Type": mime,
                        "x-upsert": "true",
                    }
                    encoded_name = quote(name, safe="/")
                    resp = client.post(f"{sb_url}/storage/v1/object/{bucket_id}/{encoded_name}", headers=up_headers, content=raw_bytes)
                    if resp.status_code not in (200, 201):
                        resp = client.put(f"{sb_url}/storage/v1/object/{bucket_id}/{encoded_name}", headers=up_headers, content=raw_bytes)
                    if resp.status_code in (200, 201):
                        uploaded = True
                except Exception:
                    pass
            if not uploaded and minio_client.s3:
                try:
                    minio_client.s3.put_object(Bucket=bucket_id, Key=name, Body=raw_bytes, ContentType=mime)
                    uploaded = True
                except Exception:
                    pass
            if uploaded:
                objects_restored += 1
            else:
                failed_items.append(f"storage:{bucket_id}/{name}")

    real_assets_root = os.path.realpath(ASSETS_ROOT_DIR)
    for asset in local_assets:
        rel_p = str(asset.get("rel_path") or "").lstrip("/\\")
        b64 = asset.get("data_b64") or ""
        expected_sha = str(asset.get("sha256") or "")
        if not rel_p or not b64 or rel_p.startswith("backups/"):
            continue
        dest = os.path.realpath(os.path.join(real_assets_root, rel_p))
        if not dest.startswith(real_assets_root + os.sep):
            failed_items.append(f"asset:{rel_p} (unsafe path)")
            continue
        raw_bytes = base64.b64decode(b64)
        if expected_sha and hashlib.sha256(raw_bytes).hexdigest() != expected_sha:
            failed_items.append(f"asset:{rel_p} (sha256 mismatch)")
            continue
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest, "wb") as f:
            f.write(raw_bytes)
        assets_restored += 1

    return {
        "buckets_ensured": buckets_ensured,
        "storage_objects_restored": objects_restored,
        "local_assets_restored": assets_restored,
        "failed_storage_items": failed_items,
    }


def _upload_backup_file_to_storage(institute_id: str, file_name: str, file_path: str) -> Optional[str]:
    """Stream archive file directly from disk to Supabase Storage / S3 without buffering full archive in RAM."""
    backup_bucket = os.environ.get("SUPABASE_BACKUP_BUCKET", "institute-backups")
    object_key = f"backups/{institute_id}/{file_name}"
    try:
        supabase_url = os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/")
        service_key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", os.environ.get("SERVICE_ROLE_KEY", ""))
        if service_key:
            headers = {
                "Authorization": f"Bearer {service_key}",
                "apikey": service_key,
                "Content-Type": "application/octet-stream",
                "x-upsert": "true",
            }
            with httpx.Client(timeout=120.0) as client:
                client.post(
                    f"{supabase_url}/storage/v1/bucket",
                    headers={"Authorization": f"Bearer {service_key}", "apikey": service_key},
                    json={"id": backup_bucket, "name": backup_bucket, "public": False},
                )
                res = client.post(
                    f"{supabase_url}/storage/v1/object/{backup_bucket}/{object_key}",
                    headers=headers,
                    content=_iter_file_chunks(file_path),
                )
                if res.status_code in (200, 201):
                    return object_key
    except Exception as e:
        print(f"[Backup] Supabase storage upload warning: {e}")

    if minio_client.s3:
        try:
            try:
                minio_client.s3.head_bucket(Bucket=minio_client.bucket_name)
            except Exception:
                minio_client.s3.create_bucket(Bucket=minio_client.bucket_name)
            minio_client.s3.upload_file(
                file_path,
                minio_client.bucket_name,
                object_key,
                ExtraArgs={"ContentType": "application/octet-stream"},
            )
            return object_key
        except Exception as e:
            print(f"[Backup] S3 fallback upload warning: {e}")
    return None


def _upload_backup_to_storage(institute_id: str, file_name: str, data: bytes) -> Optional[str]:
    """Store archive files in Supabase Storage (keeping MinIO dedicated strictly to LiveKit Egress)."""
    backup_bucket = os.environ.get("SUPABASE_BACKUP_BUCKET", "institute-backups")
    object_key = f"backups/{institute_id}/{file_name}"
    try:
        supabase_url = os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/")
        service_key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", os.environ.get("SERVICE_ROLE_KEY", ""))
        if service_key:
            headers = {
                "Authorization": f"Bearer {service_key}",
                "apikey": service_key,
                "Content-Type": "application/octet-stream",
                "x-upsert": "true",
            }
            with httpx.Client(timeout=20.0) as client:
                # Ensure backup bucket exists in Supabase Storage
                client.post(
                    f"{supabase_url}/storage/v1/bucket",
                    headers={"Authorization": f"Bearer {service_key}", "apikey": service_key},
                    json={"id": backup_bucket, "name": backup_bucket, "public": False},
                )
                res = client.post(
                    f"{supabase_url}/storage/v1/object/{backup_bucket}/{object_key}",
                    headers=headers,
                    content=data,
                )
                if res.status_code in (200, 201):
                    return object_key
    except Exception as e:
        print(f"[Backup] Supabase storage upload warning: {e}")

    if minio_client.s3:
        try:
            try:
                minio_client.s3.head_bucket(Bucket=minio_client.bucket_name)
            except Exception:
                minio_client.s3.create_bucket(Bucket=minio_client.bucket_name)
            minio_client.s3.put_object(
                Bucket=minio_client.bucket_name,
                Key=object_key,
                Body=data,
                ContentType="application/octet-stream",
            )
            return object_key
        except Exception as e:
            print(f"[Backup] S3 fallback upload warning: {e}")
    return None


def _download_backup_from_storage(object_key: Optional[str]) -> Optional[bytes]:
    if not object_key:
        return None
    backup_bucket = os.environ.get("SUPABASE_BACKUP_BUCKET", "institute-backups")
    try:
        supabase_url = os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/")
        service_key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", os.environ.get("SERVICE_ROLE_KEY", ""))
        if service_key:
            headers = {"Authorization": f"Bearer {service_key}", "apikey": service_key}
            with httpx.Client(timeout=20.0) as client:
                for bkt in (backup_bucket, minio_client.bucket_name):
                    res = client.get(
                        f"{supabase_url}/storage/v1/object/{bkt}/{object_key}",
                        headers=headers,
                    )
                    if res.status_code == 200:
                        return res.content
    except Exception:
        pass
    if minio_client.s3:
        try:
            obj = minio_client.s3.get_object(Bucket=minio_client.bucket_name, Key=object_key)
            return obj["Body"].read()
        except Exception:
            pass
    return None


def _decode_archive_bytes(
    raw_bytes: bytes,
    passphrase: Optional[str] = None,
) -> Dict[str, Any]:
    if raw_bytes.startswith(ENC_MAGIC):
        if not CRYPTO_OK:
            raise ValueError("Cryptography library unavailable on server to decrypt archive")
        envelope = json.loads(raw_bytes[len(ENC_MAGIC):].decode("utf-8"))
        manifest = envelope.get("manifest") or {}
        if not passphrase:
            try_pass = _default_vault_passphrase()
            try:
                salt = base64.b64decode(envelope["salt"])
                fernet = Fernet(_derive_fernet_key(try_pass, salt))
                inner_bytes = fernet.decrypt(envelope["ciphertext"].encode("ascii"))
            except Exception:
                return {
                    "encrypted": True,
                    "requires_passphrase": True,
                    "manifest": manifest,
                    "checksum_valid": None,
                }
        else:
            try:
                salt = base64.b64decode(envelope["salt"])
                fernet = Fernet(_derive_fernet_key(passphrase, salt))
                inner_bytes = fernet.decrypt(envelope["ciphertext"].encode("ascii"))
            except InvalidToken:
                raise ValueError("Invalid decryption passphrase for backup archive")
        raw_json = gzip.decompress(inner_bytes).decode("utf-8")
        doc = json.loads(raw_json)
        doc["_was_encrypted"] = True
        return doc

    if raw_bytes[:2] == b"\x1f\x8b":
        raw_json = gzip.decompress(raw_bytes).decode("utf-8")
        doc = json.loads(raw_json)
        doc["_was_encrypted"] = False
        return doc

    if raw_bytes.lstrip()[:1] == b"{":
        doc = json.loads(raw_bytes.decode("utf-8"))
        doc["_was_encrypted"] = False
        return doc

    raise ValueError("Unsupported backup file format. Expected .edubkp.json.gz or .edubkp.enc")


def create_institute_backup_sync(
    institute_id: str,
    created_by: Optional[str] = None,
    backup_type: str = "manual",
    destination_mode: str = "both",
    scope: str = "full",
    include_sections: Optional[List[str]] = None,
    content_mode: str = "full_bundle",  # full_bundle | database_only | documents_only
    include_all_storage: bool = False,
    encrypt: bool = False,
    passphrase: Optional[str] = None,
    notes: Optional[str] = None,
) -> Dict[str, Any]:
    if content_mode not in ("full_bundle", "database_only", "documents_only"):
        content_mode = "full_bundle"
    if not include_sections:
        include_sections = ["all"] if scope == "full" else [scope]

    include_db = content_mode in ("full_bundle", "database_only")
    include_docs = content_mode in ("full_bundle", "documents_only")

    now_dt = _now_utc()
    now_iso = now_dt.isoformat()
    ts_slug = now_dt.strftime("%Y%m%d_%H%M%S")
    mode_tag = "DOC" if content_mode == "documents_only" else ("DB" if content_mode == "database_only" else "FULL")

    institute_dir = os.path.join(BACKUP_ROOT_DIR, str(institute_id))
    os.makedirs(institute_dir, exist_ok=True)
    tmp_gz_path = os.path.join(institute_dir, f".tmp_{secrets.token_hex(6)}.edubkp.json.gz")
    disk_path: Optional[str] = None

    conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=20)
    try:
        conn.set_session(readonly=True, isolation_level=psycopg2.extensions.ISOLATION_LEVEL_REPEATABLE_READ)
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("SELECT * FROM public.institutes WHERE id = %s::uuid;", (institute_id,))
            institute_row = cur.fetchone()
            if not institute_row:
                raise ValueError(f"Institution {institute_id} not found")
            institute_name = institute_row.get("name") or "Institute"
            institute_code = institute_row.get("institute_code") or institute_row.get("code") or institute_id[:8]

            safe_code = "".join(ch if ch.isalnum() or ch in ("-", "_") else "_" for ch in str(institute_code)).strip("_") or "INST"
            backup_code = f"BKP-{mode_tag}-{safe_code}-{ts_slug}-{secrets.token_hex(3).upper()}"

            meta = _get_schema_metadata(cur)
            topo_fqs, scope_kind, hop_depth, reference_fqs = _discover_tenant_tables(meta, include_sections=include_sections)

            needed_parent_cols: Set[Tuple[str, str]] = {("public.profiles", "id")}
            for fks_list in meta["fks_by_child"].values():
                for fk in fks_list:
                    needed_parent_cols.add((fk["parent_fq"], fk["parent_col"]))

            schema_columns: Dict[str, List[Dict[str, Any]]] = {}
            row_counts: Dict[str, int] = {}
            ref_counts: Dict[str, int] = {}
            section_digests: Dict[str, str] = {}
            exported_values: Dict[Tuple[str, str], Set[str]] = defaultdict(set)
            all_entity_ids: Set[str] = {str(institute_id)}
            asset_tokens: Set[str] = set()

            def _record_row_keys(fq_name: str, row_dict: Dict[str, Any]):
                for col_name, val in row_dict.items():
                    if val is None:
                        continue
                    if not isinstance(val, (dict, list, bytes, bytearray, memoryview)):
                        sval = str(val)
                        if (fq_name, col_name) in needed_parent_cols:
                            exported_values[(fq_name, col_name)].add(sval)
                        if col_name in ("id", "user_id", "group_id", "owner_id", "created_by") and len(sval) >= 32:
                            all_entity_ids.add(sval)
                        _collect_asset_tokens(sval, asset_tokens)
                    elif isinstance(val, (dict, list)) and val:
                        _collect_asset_tokens(val, asset_tokens)

            with gzip.open(tmp_gz_path, "wt", encoding="utf-8", compresslevel=6) as gz_f:
                gz_f.write('{"tables":{')
                first_table_written = False

                def _write_table_header(fq_name: str) -> None:
                    nonlocal first_table_written
                    if first_table_written:
                        gz_f.write(",")
                    first_table_written = True
                    gz_f.write(json.dumps(fq_name))
                    gz_f.write(":[")

                for fq in topo_fqs:
                    kind = scope_kind[fq]
                    tbl = fq.split(".", 1)[1]
                    schema_columns[fq] = [
                        {
                            "name": c["column_name"],
                            "data_type": c["data_type"],
                            "udt_name": c["udt_name"],
                            "is_nullable": c.get("is_nullable"),
                            "is_generated": c.get("is_generated"),
                        }
                        for c in meta["columns_by_table"].get(fq, [])
                    ]
                    if kind not in ("root_institute", "direct_institute_id"):
                        continue

                    if kind == "root_institute":
                        sql_q = pg_sql.SQL("SELECT * FROM {}.{} WHERE id = %s::uuid;").format(
                            pg_sql.Identifier("public"), pg_sql.Identifier(tbl)
                        )
                    else:
                        sid_udt = next(
                            (c["udt_name"] for c in meta["columns_by_table"].get(fq, []) if c["column_name"] == "institute_id"),
                            "uuid",
                        )
                        pred = "institute_id = %s::uuid" if sid_udt == "uuid" else "institute_id = %s::text"
                        sql_q = pg_sql.SQL("SELECT * FROM {}.{} WHERE " + pred + ";").format(
                            pg_sql.Identifier("public"), pg_sql.Identifier(tbl)
                        )

                    if include_db:
                        _write_table_header(fq)
                    row_hasher = hashlib.sha256()
                    cnt = 0
                    first_row = True
                    cur_name = f"bkp_{secrets.token_hex(4)}"
                    with conn.cursor(name=cur_name, cursor_factory=RealDictCursor) as stream_cur:
                        stream_cur.itersize = 10 if "versions" in tbl else 50
                        stream_cur.execute(sql_q, (institute_id,))
                        for raw_r in stream_cur:
                            safe = _json_safe_value(dict(raw_r))
                            _record_row_keys(fq, safe)
                            if include_db:
                                if not first_row:
                                    gz_f.write(",")
                                first_row = False
                                gz_f.write(json.dumps(safe, separators=(",", ":"), ensure_ascii=False))
                                row_hasher.update(_canonical_row_bytes(safe))
                                row_hasher.update(b"\n")
                            cnt += 1
                    if include_db:
                        gz_f.write("]")
                        row_counts[fq] = cnt
                        if cnt > 0:
                            section_digests[f"table:{fq}"] = row_hasher.hexdigest()

                max_hop = max(hop_depth.values()) if hop_depth else 1
                for wave in range(2, max_hop + 1):
                    wave_fqs = [fq for fq in topo_fqs if scope_kind[fq] == "fk_child" and hop_depth.get(fq) == wave]
                    for fq in wave_fqs:
                        tbl = fq.split(".", 1)[1]
                        fks = [
                            fk
                            for fk in meta["fks_by_child"].get(fq, [])
                            if fk["parent_fq"] in scope_kind and fk["parent_fq"] != fq
                        ]
                        if include_db:
                            _write_table_header(fq)
                        row_hasher = hashlib.sha256()
                        cnt = 0
                        first_row = True
                        seen_row_digests: Set[bytes] = set()

                        for fk in fks:
                            parent_vals = list(exported_values.get((fk["parent_fq"], fk["parent_col"]), ()))
                            if not parent_vals:
                                continue
                            child_cols = {c["column_name"]: c["udt_name"] for c in meta["columns_by_table"].get(fq, [])}
                            udt = child_cols.get(fk["child_col"], "text")
                            if udt == "uuid":
                                cast_arr = "%s::uuid[]"
                            elif udt in ("int4", "int8", "int2"):
                                cast_arr = f"%s::{udt}[]"
                            else:
                                cast_arr = "%s::text[]"
                            q = pg_sql.SQL("SELECT * FROM {}.{} WHERE {} = ANY(" + cast_arr + ");").format(
                                pg_sql.Identifier("public"),
                                pg_sql.Identifier(tbl),
                                pg_sql.Identifier(fk["child_col"]),
                            )
                            for offset in range(0, len(parent_vals), 500):
                                chunk_vals = parent_vals[offset:offset + 500]
                                cur_name = f"bkp_{secrets.token_hex(4)}"
                                with conn.cursor(name=cur_name, cursor_factory=RealDictCursor) as stream_cur:
                                    stream_cur.itersize = 10 if "versions" in tbl else 50
                                    stream_cur.execute(q, (chunk_vals,))
                                    for raw_r in stream_cur:
                                        safe = _json_safe_value(dict(raw_r))
                                        canon_b = _canonical_row_bytes(safe)
                                        dedup_digest = hashlib.blake2b(canon_b, digest_size=16).digest()
                                        if dedup_digest in seen_row_digests:
                                            continue
                                        seen_row_digests.add(dedup_digest)
                                        _record_row_keys(fq, safe)
                                        if include_db:
                                            if not first_row:
                                                gz_f.write(",")
                                            first_row = False
                                            gz_f.write(json.dumps(safe, separators=(",", ":"), ensure_ascii=False))
                                            row_hasher.update(canon_b)
                                            row_hasher.update(b"\n")
                                        cnt += 1
                        if include_db:
                            gz_f.write("]")
                            row_counts[fq] = cnt
                            if cnt > 0:
                                section_digests[f"table:{fq}"] = row_hasher.hexdigest()

                full_table_order: List[str] = []
                if include_db:
                    institute_user_ids = sorted(exported_values.get(("public.profiles", "id"), set()))
                    auth_table_order: List[str] = []
                    if institute_user_ids:
                        for auth_tbl, filter_col in (("users", "id"), ("identities", "user_id")):
                            fq_auth = f"auth.{auth_tbl}"
                            if fq_auth not in meta["columns_by_table"]:
                                continue
                            schema_columns[fq_auth] = [
                                {
                                    "name": c["column_name"],
                                    "data_type": c["data_type"],
                                    "udt_name": c["udt_name"],
                                    "is_nullable": c.get("is_nullable"),
                                    "is_generated": c.get("is_generated"),
                                }
                                for c in meta["columns_by_table"][fq_auth]
                            ]
                            _write_table_header(fq_auth)
                            row_hasher = hashlib.sha256()
                            cnt = 0
                            first_row = True
                            cur_name = f"bkp_{secrets.token_hex(4)}"
                            with conn.cursor(name=cur_name, cursor_factory=RealDictCursor) as stream_cur:
                                stream_cur.itersize = 50
                                stream_cur.execute(
                                    pg_sql.SQL("SELECT * FROM auth.{} WHERE {} = ANY(%s::uuid[]);").format(
                                        pg_sql.Identifier(auth_tbl), pg_sql.Identifier(filter_col)
                                    ),
                                    (institute_user_ids,),
                                )
                                for raw_r in stream_cur:
                                    safe = _json_safe_value(dict(raw_r))
                                    if not first_row:
                                        gz_f.write(",")
                                    first_row = False
                                    gz_f.write(json.dumps(safe, separators=(",", ":"), ensure_ascii=False))
                                    row_hasher.update(_canonical_row_bytes(safe))
                                    row_hasher.update(b"\n")
                                    cnt += 1
                            gz_f.write("]")
                            row_counts[fq_auth] = cnt
                            if cnt > 0:
                                section_digests[f"table:{fq_auth}"] = row_hasher.hexdigest()
                            auth_table_order.append(fq_auth)
                    full_table_order = auth_table_order + topo_fqs

                gz_f.write('},"reference_tables":{')
                if include_db:
                    first_ref_written = False
                    for rfq in reference_fqs:
                        rtbl = rfq.split(".", 1)[1]
                        schema_columns[rfq] = [
                            {
                                "name": c["column_name"],
                                "data_type": c["data_type"],
                                "udt_name": c["udt_name"],
                                "is_nullable": c.get("is_nullable"),
                                "is_generated": c.get("is_generated"),
                            }
                            for c in meta["columns_by_table"].get(rfq, [])
                        ]
                        row_hasher = hashlib.sha256()
                        cnt = 0
                        cur_name = f"bkp_{secrets.token_hex(4)}"
                        with conn.cursor(name=cur_name, cursor_factory=RealDictCursor) as stream_cur:
                            stream_cur.itersize = 100
                            stream_cur.execute(pg_sql.SQL("SELECT * FROM public.{};").format(pg_sql.Identifier(rtbl)))
                            for raw_r in stream_cur:
                                safe = _json_safe_value(dict(raw_r))
                                if cnt == 0:
                                    if first_ref_written:
                                        gz_f.write(",")
                                    first_ref_written = True
                                    gz_f.write(json.dumps(rfq))
                                    gz_f.write(":[")
                                else:
                                    gz_f.write(",")
                                gz_f.write(json.dumps(safe, separators=(",", ":"), ensure_ascii=False))
                                row_hasher.update(_canonical_row_bytes(safe))
                                row_hasher.update(b"\n")
                                cnt += 1
                        if cnt > 0:
                            gz_f.write("]")
                            ref_counts[rfq] = cnt
                            section_digests[f"ref:{rfq}"] = row_hasher.hexdigest()

                storage_buckets: List[Dict[str, Any]] = []
                storage_obj_rows: List[Dict[str, Any]] = []
                if include_docs:
                    try:
                        cur.execute("SELECT id, name, public, file_size_limit, allowed_mime_types FROM storage.buckets ORDER BY name;")
                        storage_buckets = [_json_safe_value(dict(b)) for b in cur.fetchall()]
                    except Exception:
                        storage_buckets = []
                    try:
                        cur.execute(
                            """
                            SELECT id::text AS id, bucket_id, name, owner::text AS owner, owner_id::text AS owner_id,
                                   metadata, created_at, updated_at
                            FROM storage.objects
                            WHERE name NOT LIKE 'backups/%'
                            ORDER BY bucket_id, name;
                            """
                        )
                        storage_obj_rows = [dict(r) for r in cur.fetchall()]
                    except Exception:
                        storage_obj_rows = []

                conn.close()
                conn = None

                gz_f.write('},"storage":')
                if include_docs:
                    storage_summary = _stream_storage_assets_to_gz(
                        gz_f=gz_f,
                        buckets=storage_buckets,
                        obj_rows=storage_obj_rows,
                        institute_id=institute_id,
                        exported_entity_ids=all_entity_ids,
                        asset_tokens=asset_tokens,
                        include_all_storage=include_all_storage,
                    )
                else:
                    gz_f.write('{"buckets":[],"objects":[],"local_assets":[],"total_files":0,"total_bytes":0}')
                    storage_summary = {
                        "buckets_count": 0,
                        "objects_count": 0,
                        "local_assets_count": 0,
                        "total_files": 0,
                        "total_bytes": 0,
                        "storage_digests": {"buckets": [], "objects": [], "local_assets": []},
                    }

                section_digests["storage"] = hashlib.sha256(
                    json.dumps(storage_summary["storage_digests"], sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
                ).hexdigest()
                payload_sha256 = hashlib.sha256(
                    json.dumps(section_digests, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
                ).hexdigest()

                non_empty_tables = sum(1 for cnt in row_counts.values() if cnt > 0) + sum(1 for cnt in ref_counts.values() if cnt > 0)
                total_rows = sum(row_counts.values()) + sum(ref_counts.values())
                combined_counts = {**{k: v for k, v in row_counts.items() if v > 0}, **{k: v for k, v in ref_counts.items() if v > 0}}

                manifest = {
                    "format": FORMAT_NAME,
                    "format_version": FORMAT_VERSION,
                    "payload_hash_algo": "streaming_section_sha256_v1",
                    "backup_code": backup_code,
                    "institute_id": str(institute_id),
                    "institute_name": institute_name,
                    "institute_code": institute_code,
                    "backup_type": backup_type,
                    "content_mode": content_mode,
                    "scope": scope,
                    "include_sections": include_sections,
                    "includes_database": include_db,
                    "includes_documents": include_docs,
                    "created_at": now_iso,
                    "created_by": str(created_by) if created_by else None,
                    "total_tables_scanned": len(full_table_order) + len(reference_fqs) if include_db else 0,
                    "non_empty_tables": non_empty_tables,
                    "total_rows": total_rows,
                    "reference_tables_count": len(ref_counts),
                    "storage_objects_count": storage_summary["objects_count"],
                    "local_assets_count": storage_summary["local_assets_count"],
                    "storage_total_files": storage_summary["total_files"],
                    "storage_total_bytes": storage_summary["total_bytes"],
                    "tables_sha256": payload_sha256,
                    "is_encrypted": bool(encrypt and CRYPTO_OK),
                    "table_row_counts": combined_counts,
                }

                gz_f.write(',"table_order":')
                gz_f.write(json.dumps(full_table_order, separators=(",", ":"), ensure_ascii=False))
                gz_f.write(',"hop_depth":')
                gz_f.write(json.dumps(hop_depth, separators=(",", ":"), ensure_ascii=False))
                gz_f.write(',"schema_columns":')
                gz_f.write(json.dumps(schema_columns, separators=(",", ":"), ensure_ascii=False))
                gz_f.write(',"manifest":')
                gz_f.write(json.dumps(manifest, separators=(",", ":"), ensure_ascii=False))
                gz_f.write("}")

            if encrypt and CRYPTO_OK:
                eff_pass = (passphrase or "").strip() or _default_vault_passphrase()
                salt = secrets.token_bytes(16)
                fernet = Fernet(_derive_fernet_key(eff_pass, salt))
                with open(tmp_gz_path, "rb") as gz_in:
                    token_str = fernet.encrypt(gz_in.read()).decode("ascii")
                enc_envelope = {
                    "kdf": "pbkdf2_sha256",
                    "iterations": 200000,
                    "salt": base64.b64encode(salt).decode("ascii"),
                    "manifest": manifest,
                    "ciphertext": token_str,
                }
                ext = "edubkp.enc"
                file_name = f"{backup_code}.{ext}"
                disk_path = os.path.join(institute_dir, file_name)
                with open(disk_path, "wb") as enc_out:
                    enc_out.write(ENC_MAGIC + json.dumps(enc_envelope, separators=(",", ":"), ensure_ascii=False).encode("utf-8"))
                try:
                    os.remove(tmp_gz_path)
                except Exception:
                    pass
            else:
                ext = "edubkp.json.gz"
                file_name = f"{backup_code}.{ext}"
                disk_path = os.path.join(institute_dir, file_name)
                os.replace(tmp_gz_path, disk_path)

            file_sha256, size_bytes = _file_sha256_and_size(disk_path)
    except Exception:
        try:
            if os.path.isfile(tmp_gz_path):
                os.remove(tmp_gz_path)
        except Exception:
            pass
        raise
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass

    minio_key: Optional[str] = None
    if destination_mode in ("cloud", "both"):
        minio_key = _upload_backup_file_to_storage(str(institute_id), file_name, disk_path)

    rw_conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=10)
    try:
        with rw_conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                INSERT INTO public.institute_backup_archives (
                    institute_id, backup_code, backup_type, scope, destination_mode,
                    file_name, file_path, minio_object_key, size_bytes,
                    total_tables, total_rows, checksum_sha256, is_encrypted,
                    format_version, manifest_json, status, notes, created_by, verified_at
                )
                VALUES (
                    %s::uuid, %s, %s, %s, %s,
                    %s, %s, %s, %s,
                    %s, %s, %s, %s,
                    %s, %s::jsonb, 'ready', %s, %s::uuid, NOW()
                )
                RETURNING *;
                """,
                (
                    institute_id,
                    backup_code,
                    backup_type,
                    content_mode,
                    destination_mode,
                    file_name,
                    disk_path,
                    minio_key,
                    size_bytes,
                    manifest["non_empty_tables"],
                    total_rows,
                    file_sha256,
                    bool(encrypt and CRYPTO_OK),
                    FORMAT_VERSION,
                    json.dumps(manifest),
                    notes,
                    created_by if created_by else None,
                ),
            )
            saved_record = dict(cur.fetchone())
            rw_conn.commit()
    finally:
        rw_conn.close()

    if size_bytes <= 8 * 1024 * 1024 and disk_path and os.path.isfile(disk_path):
        with open(disk_path, "rb") as rf:
            saved_record["archive_bytes"] = rf.read()
    _release_process_memory()
    return saved_record


def load_backup_bytes_for_record(record: Dict[str, Any]) -> bytes:
    file_path = record.get("file_path")
    if file_path and os.path.isfile(file_path):
        with open(file_path, "rb") as f:
            return f.read()
    minio_key = record.get("minio_object_key")
    cloud_bytes = _download_backup_from_storage(minio_key)
    if cloud_bytes:
        return cloud_bytes
    raise FileNotFoundError(f"Backup archive file not found on server disk or object storage ({record.get('file_name')})")


def _verify_archive_integrity(doc: Dict[str, Any]) -> bool:
    manifest = doc.get("manifest") or {}
    expected_sha = str(manifest.get("tables_sha256") or "")
    if not expected_sha:
        return True
    if manifest.get("payload_hash_algo") == "streaming_section_sha256_v1":
        actual_stream = _compute_streaming_doc_digest(doc)
        return hmac.compare_digest(actual_stream, expected_sha)
    tables = doc.get("tables") or {}
    ref_tables = doc.get("reference_tables") or {}
    storage = doc.get("storage") or {}
    actual_v21 = _canonical_payload_hash(tables, ref_tables, storage)
    if hmac.compare_digest(actual_v21, expected_sha):
        return True
    # Backward compatibility with format_version 2.0 digests
    legacy_canonical = json.dumps(tables, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    actual_v20 = hashlib.sha256(legacy_canonical).hexdigest()
    return hmac.compare_digest(actual_v20, expected_sha)


def verify_backup_record_sync(backup_id: str, verifier_user_id: Optional[str] = None, passphrase: Optional[str] = None) -> Dict[str, Any]:
    conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=10)
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("SELECT * FROM public.institute_backup_archives WHERE id = %s::uuid;", (backup_id,))
            rec = cur.fetchone()
            if not rec:
                raise ValueError("Backup archive record not found")
            rec = dict(rec)

        raw_bytes = load_backup_bytes_for_record(rec)
        actual_file_sha = hashlib.sha256(raw_bytes).hexdigest()
        file_sha_ok = hmac.compare_digest(actual_file_sha, str(rec.get("checksum_sha256") or ""))

        doc = _decode_archive_bytes(raw_bytes, passphrase=passphrase)
        tables_ok = True
        if not doc.get("requires_passphrase"):
            tables_ok = _verify_archive_integrity(doc)

        verified = bool(file_sha_ok and tables_ok)
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                UPDATE public.institute_backup_archives
                SET verified_at = NOW(),
                    verified_by = %s::uuid,
                    status = CASE WHEN %s THEN 'verified' ELSE 'corrupted' END
                WHERE id = %s::uuid
                RETURNING *;
                """,
                (verifier_user_id, verified, backup_id),
            )
            updated = dict(cur.fetchone())
            conn.commit()
        return {
            "verified": verified,
            "file_sha256_match": file_sha_ok,
            "payload_sha256_match": tables_ok,
            "requires_passphrase": bool(doc.get("requires_passphrase")),
            "actual_sha256": actual_file_sha,
            "expected_sha256": rec.get("checksum_sha256"),
            "record": _json_safe_value(updated),
        }
    finally:
        conn.close()


def inspect_backup_bytes_sync(
    raw_bytes: bytes,
    target_institute_id: Optional[str] = None,
    passphrase: Optional[str] = None,
) -> Dict[str, Any]:
    file_sha256 = hashlib.sha256(raw_bytes).hexdigest()
    doc = _decode_archive_bytes(raw_bytes, passphrase=passphrase)
    if doc.get("requires_passphrase"):
        return {
            "encrypted": True,
            "requires_passphrase": True,
            "file_sha256": file_sha256,
            "size_bytes": len(raw_bytes),
            "manifest": doc.get("manifest") or {},
        }

    manifest = doc.get("manifest") or {}
    tables = doc.get("tables") or {}
    ref_tables = doc.get("reference_tables") or {}
    storage = doc.get("storage") or {}
    checksum_valid = _verify_archive_integrity(doc)

    eff_institute_id = target_institute_id or manifest.get("institute_id")
    live_counts: Dict[str, int] = {}
    missing_tables: List[str] = []

    conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=10)
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("SELECT table_schema || '.' || table_name AS fq FROM information_schema.tables WHERE table_schema IN ('public', 'auth');")
            existing_tables = {r["fq"] for r in cur.fetchall()}
            for fq, rows in {**tables, **ref_tables}.items():
                if fq not in existing_tables:
                    missing_tables.append(fq)
                    continue
                if rows and eff_institute_id and fq.startswith("public."):
                    tbl = fq.split(".", 1)[1]
                    cur.execute(
                        "SELECT udt_name FROM information_schema.columns WHERE table_schema='public' AND table_name=%s AND column_name='institute_id';",
                        (tbl,),
                    )
                    col_r = cur.fetchone()
                    if col_r:
                        pred = "institute_id = %s::uuid" if col_r["udt_name"] == "uuid" else "institute_id = %s::text"
                        cur.execute(
                            pg_sql.SQL("SELECT COUNT(*) AS cnt FROM public.{} WHERE " + pred + ";").format(pg_sql.Identifier(tbl)),
                            (eff_institute_id,),
                        )
                        live_counts[fq] = int(cur.fetchone()["cnt"] or 0)
    finally:
        conn.close()

    table_breakdown = []
    for fq in (doc.get("table_order") or list(tables.keys())) + list(ref_tables.keys()):
        cnt = len(tables.get(fq) or ref_tables.get(fq) or [])
        if cnt > 0:
            table_breakdown.append({
                "table": fq,
                "archive_rows": cnt,
                "current_live_rows": live_counts.get(fq),
                "exists_in_target_db": fq not in missing_tables,
                "is_reference_table": fq in ref_tables,
            })

    storage_summary = {
        "buckets_count": len(storage.get("buckets") or []),
        "objects_count": len(storage.get("objects") or []),
        "local_assets_count": len(storage.get("local_assets") or []),
        "total_files": (len(storage.get("objects") or []) + len(storage.get("local_assets") or [])),
        "total_bytes": storage.get("total_bytes") or 0,
        "sample_files": [
            f"{o.get('bucket_id')}/{o.get('name')}" for o in (storage.get("objects") or [])[:12]
        ],
    }

    return {
        "encrypted": bool(doc.get("_was_encrypted")),
        "requires_passphrase": False,
        "checksum_valid": checksum_valid,
        "file_sha256": file_sha256,
        "size_bytes": len(raw_bytes),
        "manifest": manifest,
        "missing_tables_in_target": missing_tables,
        "table_breakdown": table_breakdown,
        "storage_summary": storage_summary,
    }


def _adapt_value_for_pg(val: Any, col_meta: Dict[str, Any]) -> Any:
    udt = str(col_meta.get("udt_name") or "").lower()
    data_type = str(col_meta.get("data_type") or "").upper()
    is_json = udt in ("json", "jsonb") or data_type in ("JSON", "JSONB")
    if val is None:
        # Preserve JSON literal 'null'::jsonb stored in NOT NULL jsonb columns (e.g. xp_goals.bonus_conditions)
        if is_json and str(col_meta.get("is_nullable") or "").upper() == "NO":
            return "null"
        return None
    if isinstance(val, dict) and "__b64__" in val and len(val) == 1:
        return psycopg2.Binary(base64.b64decode(val["__b64__"]))
    if is_json:
        if isinstance(val, (dict, list, bool, int, float)) or isinstance(val, str):
            return json.dumps(val, ensure_ascii=False)
    if data_type == "ARRAY" or udt.startswith("_"):
        if isinstance(val, list):
            if udt == "_jsonb":
                return [json.dumps(x, ensure_ascii=False) if not isinstance(x, str) else x for x in val]
            return val
    if isinstance(val, dict):
        return json.dumps(val, ensure_ascii=False)
    return val


def _insert_table_rows(
    cur,
    conn,
    fq: str,
    rows: List[Dict[str, Any]],
    live_columns: Dict[str, List[Dict[str, Any]]],
    live_pks: Dict[str, List[str]],
    conflict_mode: str = "upsert",  # upsert | ignore | insert
) -> int:
    schema_name, tbl_name = fq.split(".", 1)
    col_meta_map = {
        c["column_name"]: c
        for c in live_columns[fq]
        if str(c.get("is_generated") or "NEVER").upper() == "NEVER"
    }

    sample_keys: List[str] = []
    seen_k: Set[str] = set()
    for r in rows:
        for k in r.keys():
            if k in col_meta_map and k not in seen_k:
                seen_k.add(k)
                sample_keys.append(k)
    if not sample_keys:
        return 0

    pk_cols = [c for c in live_pks.get(fq, []) if c in seen_k]
    values_matrix = [
        tuple(_adapt_value_for_pg(r.get(col), col_meta_map[col]) for col in sample_keys)
        for r in rows
    ]

    cols_ident = pg_sql.SQL(", ").join(pg_sql.Identifier(c) for c in sample_keys)
    cast_exprs = []
    for col in sample_keys:
        udt = str(col_meta_map[col].get("udt_name") or "").lower()
        if udt == "uuid":
            cast_exprs.append("%s::uuid")
        elif udt == "jsonb":
            cast_exprs.append("%s::jsonb")
        elif udt == "json":
            cast_exprs.append("%s::json")
        elif udt == "inet":
            cast_exprs.append("%s::inet")
        elif udt == "_uuid":
            cast_exprs.append("%s::uuid[]")
        elif udt == "_jsonb":
            cast_exprs.append("%s::jsonb[]")
        else:
            cast_exprs.append("%s")
    row_template = "(" + ", ".join(cast_exprs) + ")"

    if conflict_mode == "ignore" and pk_cols:
        conflict_ident = pg_sql.SQL(", ").join(pg_sql.Identifier(c) for c in pk_cols)
        stmt = pg_sql.SQL("INSERT INTO {}.{} ({}) VALUES %s ON CONFLICT ({}) DO NOTHING;").format(
            pg_sql.Identifier(schema_name), pg_sql.Identifier(tbl_name), cols_ident, conflict_ident
        )
    elif pk_cols:
        update_cols = [c for c in sample_keys if c not in pk_cols]
        conflict_ident = pg_sql.SQL(", ").join(pg_sql.Identifier(c) for c in pk_cols)
        if update_cols:
            set_clause = pg_sql.SQL(", ").join(
                pg_sql.SQL("{c} = EXCLUDED.{c}").format(c=pg_sql.Identifier(c))
                for c in update_cols
            )
            stmt = pg_sql.SQL("INSERT INTO {}.{} ({}) VALUES %s ON CONFLICT ({}) DO UPDATE SET {};").format(
                pg_sql.Identifier(schema_name), pg_sql.Identifier(tbl_name), cols_ident, conflict_ident, set_clause
            )
        else:
            stmt = pg_sql.SQL("INSERT INTO {}.{} ({}) VALUES %s ON CONFLICT ({}) DO NOTHING;").format(
                pg_sql.Identifier(schema_name), pg_sql.Identifier(tbl_name), cols_ident, conflict_ident
            )
    else:
        stmt = pg_sql.SQL("INSERT INTO {}.{} ({}) VALUES %s;").format(
            pg_sql.Identifier(schema_name), pg_sql.Identifier(tbl_name), cols_ident
        )

    execute_values(cur, stmt.as_string(conn), values_matrix, template=row_template, page_size=250)

    if len(pk_cols) == 1 and schema_name == "public":
        pk_col = pk_cols[0]
        udt_pk = str(col_meta_map[pk_col].get("udt_name") or "").lower()
        if udt_pk in ("int2", "int4", "int8"):
            cur.execute("SELECT pg_get_serial_sequence(%s, %s) AS seq;", (f"{schema_name}.{tbl_name}", pk_col))
            seq_row = cur.fetchone()
            if seq_row and seq_row.get("seq"):
                cur.execute(
                    pg_sql.SQL("SELECT setval(%s, COALESCE((SELECT MAX({}) FROM {}.{}), 1), true);").format(
                        pg_sql.Identifier(pk_col), pg_sql.Identifier(schema_name), pg_sql.Identifier(tbl_name)
                    ),
                    (seq_row["seq"],),
                )

    return len(values_matrix)


def restore_institute_backup_sync(
    raw_bytes: bytes,
    caller_user_id: Optional[str] = None,
    target_institute_id: Optional[str] = None,
    restore_mode: str = "replace_institute",
    restore_content_scope: str = "auto",  # auto | database_only | documents_only | both
    passphrase: Optional[str] = None,
    create_safety_snapshot: bool = True,
    source_backup_id: Optional[str] = None,
) -> Dict[str, Any]:
    """
    Transactionally restore an institute backup archive (DB + Reference Catalogs + Auth + Supabase Storage + Disk Assets).
    """
    if restore_mode not in ("replace_institute", "merge_upsert"):
        raise ValueError("restore_mode must be 'replace_institute' or 'merge_upsert'")

    doc = _decode_archive_bytes(raw_bytes, passphrase=passphrase)
    if doc.get("requires_passphrase"):
        raise ValueError("Archive is encrypted and requires a valid passphrase")

    manifest = doc.get("manifest") or {}
    tables_data: Dict[str, List[Dict[str, Any]]] = doc.get("tables") or {}
    reference_data: Dict[str, List[Dict[str, Any]]] = doc.get("reference_tables") or {}
    storage_doc: Dict[str, Any] = doc.get("storage") or {}

    if not _verify_archive_integrity(doc):
        raise ValueError("Checksum verification failed! Archive payload is corrupted or tampered.")

    archive_institute_id = str(manifest.get("institute_id") or "")
    eff_institute_id = str(target_institute_id or archive_institute_id)
    if not eff_institute_id:
        raise ValueError("Could not determine target institute_id from archive manifest")
    if archive_institute_id and eff_institute_id != archive_institute_id:
        raise ValueError("Cross-institute ID remapping is not allowed; archive institute_id must match target institute_id")

    has_db_payload = bool(tables_data)
    has_doc_payload = bool((storage_doc.get("objects") or []) or (storage_doc.get("local_assets") or []))

    want_db = restore_content_scope in ("auto", "both", "database_only") and has_db_payload
    want_docs = restore_content_scope in ("auto", "both", "documents_only") and has_doc_payload

    safety_backup_code: Optional[str] = None
    if create_safety_snapshot and want_db and restore_mode == "replace_institute":
        try:
            safety = create_institute_backup_sync(
                institute_id=eff_institute_id,
                created_by=caller_user_id,
                backup_type="pre_restore",
                destination_mode="server",
                scope="full",
                content_mode="database_only",
                notes=f"Auto safety DB snapshot before restoring {manifest.get('backup_code') or 'uploaded archive'}",
            )
            safety_backup_code = safety.get("backup_code")
        except Exception as snap_err:
            if "not found" not in str(snap_err).lower():
                raise ValueError(f"Pre-restore safety snapshot failed: {snap_err}")

    restored_counts: Dict[str, int] = {}
    ref_restored_counts: Dict[str, int] = {}
    skipped_tables: List[str] = []

    if want_db:
        conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=45)
        conn.autocommit = False
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute("SET LOCAL session_replication_role = 'replica';")

                meta = _get_schema_metadata(cur)
                live_columns = meta["columns_by_table"]
                live_pks = meta["pks_by_table"]
                fks_by_child = meta["fks_by_child"]

                # Step 0: Upsert shared reference catalog tables (ON CONFLICT DO NOTHING) for new-server portability
                for rfq, rrows in reference_data.items():
                    if not rrows:
                        continue
                    if rfq not in live_columns:
                        skipped_tables.append(rfq)
                        continue
                    ref_restored_counts[rfq] = _insert_table_rows(
                        cur, conn, rfq, rrows, live_columns, live_pks, conflict_mode="ignore"
                    )

                # Step 1: In replace_institute mode, delete child hops from highest hop down to 2 BEFORE deleting direct_institute_id parents!
                if restore_mode == "replace_institute":
                    cur.execute(
                        "DELETE FROM auth.identities WHERE user_id IN (SELECT id FROM public.profiles WHERE institute_id = %s::uuid);",
                        (eff_institute_id,),
                    )

                    public_live_topo, live_scope_kind, live_hop_depth, _ = _discover_tenant_tables(meta, include_sections=["all"])

                    def _sid_pred_for(fq_name: str) -> str:
                        sid_udt = next(
                            (c["udt_name"] for c in live_columns.get(fq_name, []) if c["column_name"] == "institute_id"),
                            "uuid",
                        )
                        return "institute_id = %s::uuid" if sid_udt == "uuid" else "institute_id = %s::text"

                    def _build_institute_subquery(target_fq: str, depth: int = 0) -> Optional[pg_sql.Composed]:
                        if depth > 7:
                            return None
                        cols_map = {c["column_name"]: c["udt_name"] for c in live_columns.get(target_fq, [])}
                        if target_fq == "public.institutes":
                            return pg_sql.SQL("SELECT id FROM public.institutes WHERE id = %s::uuid")
                        if "institute_id" in cols_map:
                            return None
                        fks = [fk for fk in fks_by_child.get(target_fq, []) if fk["parent_schema"] == "public" and fk["parent_fq"] != target_fq]
                        for fk in fks:
                            pfq = fk["parent_fq"]
                            ptbl = fk["parent_table"]
                            pcols = {c["column_name"]: c["udt_name"] for c in live_columns.get(pfq, [])}
                            if pfq == "public.institutes":
                                c_udt = cols_map.get(fk["child_col"], "uuid")
                                rhs = "%s::uuid" if c_udt == "uuid" else "%s::text"
                                return pg_sql.SQL("{} = " + rhs).format(pg_sql.Identifier(fk["child_col"]))
                            if "institute_id" in pcols:
                                return pg_sql.SQL("{} IN (SELECT {} FROM public.{} WHERE " + _sid_pred_for(pfq) + ")").format(
                                    pg_sql.Identifier(fk["child_col"]),
                                    pg_sql.Identifier(fk["parent_col"]),
                                    pg_sql.Identifier(ptbl),
                                )
                            nested = _build_institute_subquery(pfq, depth + 1)
                            if nested is not None:
                                return pg_sql.SQL("{} IN (SELECT {} FROM public.{} WHERE {})").format(
                                    pg_sql.Identifier(fk["child_col"]),
                                    pg_sql.Identifier(fk["parent_col"]),
                                    pg_sql.Identifier(ptbl),
                                    nested,
                                )
                        return None

                    # Delete fk_child tables strictly highest hop_depth -> hop 2 WHILE direct_institute_id parents STILL EXIST!
                    max_live_hop = max(live_hop_depth.values()) if live_hop_depth else 1
                    for wave in range(max_live_hop, 1, -1):
                        for fq in public_live_topo:
                            if fq in ("public.institutes", "public.institute_backup_archives", "public.institute_backup_schedules"):
                                continue
                            if live_scope_kind.get(fq) == "fk_child" and live_hop_depth.get(fq) == wave:
                                tbl = fq.split(".", 1)[1]
                                where_expr = _build_institute_subquery(fq)
                                if where_expr is not None:
                                    cur.execute(
                                        pg_sql.SQL("DELETE FROM public.{} WHERE {};").format(
                                            pg_sql.Identifier(tbl), where_expr
                                        ),
                                        (eff_institute_id,),
                                    )

                    # Now safely delete all direct_institute_id tables (hop 1)
                    for fq in reversed(public_live_topo):
                        if fq in ("public.institutes", "public.institute_backup_archives", "public.institute_backup_schedules"):
                            continue
                        if live_scope_kind.get(fq) == "direct_institute_id":
                            tbl = fq.split(".", 1)[1]
                            cur.execute(
                                pg_sql.SQL("DELETE FROM public.{} WHERE " + _sid_pred_for(fq) + ";").format(pg_sql.Identifier(tbl)),
                                (eff_institute_id,),
                            )

                # Step 2: Insert / Upsert rows across all archived tenant tables (ON CONFLICT DO UPDATE keeps PKs resilient)
                raw_order = doc.get("table_order") or list(tables_data.keys())
                priority = [t for t in ("public.institutes", "auth.users", "auth.identities") if t in raw_order or t in tables_data]
                ordered_tables = priority + [t for t in raw_order if t not in priority]

                for fq in ordered_tables:
                    rows = tables_data.get(fq)
                    if not rows:
                        if fq in live_columns:
                            restored_counts[fq] = 0
                        continue
                    if fq not in live_columns:
                        skipped_tables.append(fq)
                        continue
                    inserted = _insert_table_rows(cur, conn, fq, rows, live_columns, live_pks, conflict_mode="upsert")
                    restored_counts[fq] = inserted

                if source_backup_id:
                    cur.execute(
                        "UPDATE public.institute_backup_archives SET restored_at = NOW(), restored_by = %s::uuid WHERE id = %s::uuid;",
                        (caller_user_id, source_backup_id),
                    )

                conn.commit()
        except Exception as e:
            conn.rollback()
            raise RuntimeError(f"Transactional restore failed and rolled back cleanly: {e}")
        finally:
            conn.close()

    # Step 3: Restore Storage Buckets, Objects & /app/assets files cleanly
    storage_restore_result = {"buckets_ensured": 0, "storage_objects_restored": 0, "local_assets_restored": 0, "failed_storage_items": []}
    if want_docs:
        storage_restore_result = _restore_storage_assets_sync(storage_doc)
        if not want_db and source_backup_id:
            uconn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=10)
            with uconn.cursor() as ucur:
                ucur.execute(
                    "UPDATE public.institute_backup_archives SET restored_at = NOW(), restored_by = %s::uuid WHERE id = %s::uuid;",
                    (caller_user_id, source_backup_id),
                )
                uconn.commit()
            uconn.close()

    total_restored = sum(restored_counts.values()) + sum(ref_restored_counts.values())
    return {
        "success": True,
        "institute_id": eff_institute_id,
        "institute_name": manifest.get("institute_name"),
        "restore_mode": restore_mode,
        "restore_content_scope": restore_content_scope,
        "backup_code": manifest.get("backup_code"),
        "safety_snapshot_code": safety_backup_code,
        "tables_restored": sum(1 for v in restored_counts.values() if v > 0) + sum(1 for v in ref_restored_counts.values() if v > 0),
        "total_rows_restored": total_restored,
        "expected_rows": manifest.get("total_rows"),
        "restored_counts": {k: v for k, v in restored_counts.items() if v > 0},
        "reference_tables_restored": {k: v for k, v in ref_restored_counts.items() if v > 0},
        "storage_restored": storage_restore_result,
        "skipped_tables": skipped_tables,
        "checksum_verified": True,
        "restored_at": _now_utc().isoformat(),
    }


def compute_next_run_at(frequency: str, run_hour_utc: int, run_minute_utc: int, from_dt: Optional[datetime] = None) -> datetime:
    base = from_dt or _now_utc()
    if frequency == "hourly":
        nxt = base.replace(minute=run_minute_utc, second=0, microsecond=0)
        if nxt <= base:
            nxt += timedelta(hours=1)
        return nxt
    candidate = base.replace(hour=run_hour_utc, minute=run_minute_utc, second=0, microsecond=0)
    if frequency == "weekly":
        return candidate + timedelta(days=7)
    if frequency == "monthly":
        if candidate <= base:
            candidate += timedelta(days=30)
        return candidate
    if candidate <= base:
        candidate += timedelta(days=1)
    return candidate


def _prune_institute_backups_sync(institute_id: str, retention_count: int, retention_days: int):
    conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=10)
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, file_path, minio_object_key, created_at
                FROM public.institute_backup_archives
                WHERE institute_id = %s::uuid
                  AND backup_type IN ('scheduled', 'manual')
                  AND status <> 'deleted'
                ORDER BY created_at DESC;
                """,
                (institute_id,),
            )
            rows = [dict(r) for r in cur.fetchall()]
            cutoff = _now_utc() - timedelta(days=max(1, retention_days))
            to_delete = []
            for idx, r in enumerate(rows):
                created = r["created_at"]
                if created and created.tzinfo is None:
                    created = created.replace(tzinfo=timezone.utc)
                if idx >= max(1, retention_count) or (created and created < cutoff):
                    to_delete.append(r)

            for r in to_delete:
                if r.get("file_path") and os.path.isfile(r["file_path"]):
                    try:
                        os.remove(r["file_path"])
                    except Exception:
                        pass
                cur.execute("UPDATE public.institute_backup_archives SET status = 'deleted' WHERE id = %s::uuid;", (str(r["id"]),))
            conn.commit()
    finally:
        conn.close()


def run_due_scheduled_backups_sync() -> int:
    """Atomically claim due schedules (30m crash lease) before creating backups so worker failures never crash-loop."""
    conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=10)
    try:
        conn.autocommit = False
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                WITH due AS (
                    SELECT id
                    FROM public.institute_backup_schedules
                    WHERE is_enabled = TRUE
                      AND (next_run_at IS NULL OR next_run_at <= NOW())
                    ORDER BY COALESCE(next_run_at, created_at) ASC
                    LIMIT 10
                    FOR UPDATE SKIP LOCKED
                )
                UPDATE public.institute_backup_schedules s
                SET last_status = 'running',
                    last_run_at = NOW(),
                    next_run_at = NOW() + INTERVAL '30 minutes',
                    updated_at = NOW()
                FROM due
                WHERE s.id = due.id
                RETURNING s.*;
                """
            )
            due_list = [dict(r) for r in cur.fetchall()]
            conn.commit()
    finally:
        conn.close()

    processed = 0
    for sched in due_list:
        sid = str(sched["institute_id"])
        freq = sched.get("frequency") or "daily"
        nxt = compute_next_run_at(
            freq,
            int(sched.get("run_hour_utc") or 2),
            int(sched.get("run_minute_utc") or 0),
        )
        try:
            sections = sched.get("include_sections") or ["all"]
            rec = create_institute_backup_sync(
                institute_id=sid,
                created_by=str(sched["updated_by"]) if sched.get("updated_by") else None,
                backup_type="scheduled",
                destination_mode=sched.get("destination_mode") or "both",
                scope=sched.get("backup_scope") or "full",
                include_sections=sections if isinstance(sections, list) else ["all"],
                content_mode="full_bundle",
                encrypt=bool(sched.get("encrypt_backups")),
                notes=f"Scheduled {freq} full DB + documents snapshot",
            )
            _prune_institute_backups_sync(sid, int(sched.get("retention_count") or 10), int(sched.get("retention_days") or 30))
            uconn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=10)
            with uconn.cursor() as ucur:
                ucur.execute(
                    """
                    UPDATE public.institute_backup_schedules
                    SET last_run_at = NOW(), next_run_at = %s, last_status = 'success',
                        last_backup_id = %s::uuid, updated_at = NOW()
                    WHERE id = %s::uuid;
                    """,
                    (nxt, str(rec["id"]), str(sched["id"])),
                )
                uconn.commit()
            uconn.close()
            processed += 1
        except Exception as e:
            print(f"[BackupScheduler] Failed scheduled backup for {sid}: {e}", flush=True)
            retry_at = nxt if freq == "hourly" else max(nxt, _now_utc() + timedelta(hours=1))
            try:
                uconn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=10)
                with uconn.cursor() as ucur:
                    ucur.execute(
                        "UPDATE public.institute_backup_schedules SET last_run_at = NOW(), next_run_at = %s, last_status = %s, updated_at = NOW() WHERE id = %s::uuid;",
                        (retry_at, f"failed: {str(e)[:120]}", str(sched["id"])),
                    )
                    uconn.commit()
                uconn.close()
            except Exception:
                pass
    return processed


async def start_backup_scheduler(interval_seconds: int = 60):
    print("[BackupScheduler] Institute backup scheduler started.", flush=True)
    await asyncio.sleep(min(max(interval_seconds, 5), 45))
    while True:
        try:
            await asyncio.to_thread(run_due_scheduled_backups_sync)
        except Exception as e:
            print(f"[BackupScheduler] Loop error: {e}", flush=True)
        await asyncio.sleep(interval_seconds)
