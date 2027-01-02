"""
Shared PostgreSQL Connection Pool & Leader Election Helpers
===========================================================
Eliminates per-call psycopg2 TCP/auth handshake overhead and prevents
all Gunicorn workers from duplicating background polling loops.
"""

import asyncio
from contextlib import contextmanager
import logging
import os
import threading
from typing import Any, Dict, List, Optional

import psycopg2
from psycopg2 import pool as pg_pool
from psycopg2.extras import RealDictCursor

from app.config import settings

logger = logging.getLogger(__name__)

_pool: Optional[pg_pool.ThreadedConnectionPool] = None
_pool_lock = threading.Lock()
_leader_lock_handles: Dict[str, Any] = {}


def get_direct_dsn() -> str:
    """Return direct session-capable Postgres DSN (bypasses PgBouncer for LISTEN, locks & pg_dump)."""
    direct = str(getattr(settings, "DIRECT_DATABASE_URL", "") or "").strip()
    if direct:
        return direct
    dsn = str(getattr(settings, "DATABASE_URL", "") or "")
    return (
        dsn.replace("@edu-pgbouncer:6432/", "@db:5432/")
        .replace("@pgbouncer:6432/", "@db:5432/")
        .replace(":6432/", ":5432/")
    )


def _get_pool() -> pg_pool.ThreadedConnectionPool:
    global _pool
    if _pool is not None:
        return _pool
    with _pool_lock:
        if _pool is None:
            _pool = pg_pool.ThreadedConnectionPool(
                minconn=1,
                maxconn=max(5, int(os.environ.get("PG_POOL_MAXCONN", "15"))),
                dsn=settings.DATABASE_URL,
                connect_timeout=8,
                options="-c statement_timeout=30000 -c lock_timeout=5000",
            )
    return _pool


@contextmanager
def pooled_connection():
    """Borrow a pooled connection for multi-statement transactions and return it cleanly."""
    p, conn = _borrow_conn()
    broken = False
    try:
        yield conn
    except (psycopg2.OperationalError, psycopg2.InterfaceError):
        broken = True
        try:
            conn.rollback()
        except Exception:
            pass
        raise
    except Exception:
        try:
            conn.rollback()
        except Exception:
            pass
        raise
    finally:
        try:
            p.putconn(conn, close=broken or bool(conn.closed))
        except Exception:
            pass


def _borrow_conn():
    """Borrow a healthy connection from the pool, replacing stale ones if needed."""
    p = _get_pool()
    conn = p.getconn()
    try:
        if conn.closed:
            p.putconn(conn, close=True)
            conn = p.getconn()
    except Exception:
        try:
            p.putconn(conn, close=True)
        except Exception:
            pass
        conn = p.getconn()
    return p, conn


def exec_sql_sync(sql: str, params: tuple = (), fetch: bool = True) -> List[Dict[str, Any]]:
    """Run SQL synchronously using the shared connection pool."""
    p, conn = _borrow_conn()
    broken = False
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(sql, params)
            if fetch and cur.description:
                rows = cur.fetchall()
                conn.commit()
                return [dict(r) for r in rows]
            conn.commit()
            return []
    except (psycopg2.OperationalError, psycopg2.InterfaceError) as e:
        broken = True
        try:
            conn.rollback()
        except Exception:
            pass
        raise e
    except Exception as e:
        try:
            conn.rollback()
        except Exception:
            pass
        raise e
    finally:
        try:
            p.putconn(conn, close=broken or bool(conn.closed))
        except Exception:
            pass


def exec_one_sync(sql: str, params: tuple = ()) -> Optional[Dict[str, Any]]:
    """Run SQL synchronously and return the first row or None."""
    rows = exec_sql_sync(sql, params, fetch=True)
    return rows[0] if rows else None


async def exec_sql(sql: str, params: tuple = (), fetch: bool = True) -> List[Dict[str, Any]]:
    """Execute SQL or stored function asynchronously via pooled thread execution."""
    return await asyncio.to_thread(exec_sql_sync, sql, params, fetch)


async def exec_one(sql: str, params: tuple = ()) -> Optional[Dict[str, Any]]:
    """Execute SQL asynchronously and return the first row or None."""
    rows = await exec_sql(sql, params, fetch=True)
    return rows[0] if rows else None


async def call_sp(fn_name: str, arg_casts: str = "", params: tuple = ()) -> Any:
    """Invoke a PostgreSQL function `public.<fn_name>` and return its `res` column."""
    import re as _re
    if not _re.match(r"^[a-zA-Z_][a-zA-Z0-9_]*$", str(fn_name or "")):
        raise ValueError(f"Invalid stored procedure identifier: {fn_name!r}")
    rows = await exec_sql(f"SELECT public.{fn_name}({arg_casts}) AS res;", params)
    return rows[0]["res"] if rows else None


def call_sp_tx_sync(
    fn_name: str,
    arg_casts: str = "",
    params: tuple = (),
    institute_id: Optional[str] = None,
    actor_id: Optional[str] = None,
    support_session_id: Optional[str] = None,
) -> Any:
    """Invoke a PostgreSQL function inside a transaction with transaction-local tenant context."""
    import re as _re
    if not _re.match(r"^[a-zA-Z_][a-zA-Z0-9_]*$", str(fn_name or "")):
        raise ValueError(f"Invalid stored procedure identifier: {fn_name!r}")
    p, conn = _borrow_conn()
    broken = False
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "SELECT public.fn_set_tenant_context(%s::UUID, %s::UUID, %s::UUID);",
                (institute_id, actor_id, support_session_id),
            )
            cur.execute(f"SELECT public.{fn_name}({arg_casts}) AS res;", params)
            rows = cur.fetchall()
            conn.commit()
            return rows[0]["res"] if rows else None
    except (psycopg2.OperationalError, psycopg2.InterfaceError) as e:
        broken = True
        try:
            conn.rollback()
        except Exception:
            pass
        raise e
    except Exception as e:
        try:
            conn.rollback()
        except Exception:
            pass
        raise e
    finally:
        try:
            p.putconn(conn, close=broken or bool(conn.closed))
        except Exception:
            pass


async def call_sp_tx(
    fn_name: str,
    arg_casts: str = "",
    params: tuple = (),
    institute_id: Optional[str] = None,
    actor_id: Optional[str] = None,
    support_session_id: Optional[str] = None,
) -> Any:
    """Async wrapper for transaction-scoped tenant SP invocation."""
    return await asyncio.to_thread(
        call_sp_tx_sync, fn_name, arg_casts, params, institute_id, actor_id, support_session_id
    )


def try_acquire_worker_leader(lock_name: str = "edushamiit_bg_worker") -> bool:
    """
    Acquire an exclusive process-level OS file lock so only ONE Gunicorn worker
    runs singleton background schedulers/workers (avoids N-worker polling storms).
    On Windows (single dev process), always returns True.
    """
    if lock_name in _leader_lock_handles:
        return True
    try:
        import fcntl  # POSIX / Linux Docker containers

        lock_path = f"/tmp/{lock_name}.lock"
        fd = open(lock_path, "w")
        fcntl.flock(fd.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        fd.write(str(os.getpid()))
        fd.flush()
        _leader_lock_handles[lock_name] = fd
        return True
    except ImportError:
        return True
    except (BlockingIOError, OSError):
        return False
    except Exception:
        return False
