"""
Centralized Enterprise XP & Level Engine for EduSHAMIIT ERP.
Delegates all transactional state changes to PostgreSQL Stored Procedures (Migrations 599/600).
"""
from __future__ import annotations

import asyncio
import json
import logging
import uuid
from datetime import datetime
from decimal import Decimal
from typing import Any, Dict, List, Optional, Tuple

import psycopg2
from psycopg2.extras import RealDictCursor, register_uuid

from app.config import settings

register_uuid()
logger = logging.getLogger(__name__)


def get_db_conn():
    """Create a psycopg2 database connection using configured DATABASE_URL."""
    return psycopg2.connect(settings.DATABASE_URL, connect_timeout=8)


async def exec_sql(sql: str, params: tuple = (), fetch: bool = True) -> List[Dict[str, Any]]:
    """Execute parameterized SQL query asynchronously via psycopg2 connection pool."""
    def _run():
        conn = get_db_conn()
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(sql, params)
                if fetch:
                    rows = cur.fetchall()
                    conn.commit()
                    return [serialize_val(dict(r)) for r in rows]
                conn.commit()
                return []
        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()

    return await asyncio.to_thread(_run)


async def call_proc(proc_name: str, arg_casts: List[str], params: tuple) -> Any:
    """Execute a PostgreSQL stored procedure/function returning JSONB/scalar."""
    placeholders = ", ".join(arg_casts)
    sql = f"SELECT public.{proc_name}({placeholders}) AS res;"

    def _run():
        conn = get_db_conn()
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(sql, params)
                row = cur.fetchone()
                conn.commit()
                return row["res"] if row else None
        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()

    return await asyncio.to_thread(_run)


def call_proc_sync(proc_name: str, arg_casts: List[str], params: tuple) -> Any:
    """Synchronous stored-procedure invocation for worker/helper contexts."""
    placeholders = ", ".join(arg_casts)
    sql = f"SELECT public.{proc_name}({placeholders}) AS res;"
    conn = get_db_conn()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(sql, params)
            row = cur.fetchone()
            conn.commit()
            return row["res"] if row else None
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def serialize_val(val: Any) -> Any:
    """Recursively format dates, UUIDs, and Decimals for JSON responses."""
    if isinstance(val, datetime):
        return val.isoformat()
    if hasattr(val, "isoformat"):
        return val.isoformat()
    if isinstance(val, uuid.UUID):
        return str(val)
    if isinstance(val, Decimal):
        return float(val)
    if isinstance(val, list):
        return [serialize_val(v) for v in val]
    if isinstance(val, dict):
        return {k: serialize_val(v) for k, v in val.items()}
    return val


def resolve_recipient_type_from_role(role: Optional[str]) -> str:
    r = (role or "student").strip().lower()
    if r == "student":
        return "STUDENT"
    if r in ("teacher", "department_head", "principal"):
        return "TEACHER"
    if r == "institution":
        return "INSTITUTION"
    return "NON_TEACHING_STAFF"


def award_xp_sync(
    *,
    institute_id: str,
    recipient_id: str,
    amount: Optional[int] = None,
    source_type: str = "manual",
    source_id: Optional[str] = None,
    description: str = "",
    rule_code: Optional[str] = None,
    category_code: Optional[str] = None,
    recipient_type: Optional[str] = None,
    awarded_by: Optional[str] = None,
    idempotency_key: Optional[str] = None,
    requires_approval: bool = False,
    campus_id: Optional[str] = None,
    academic_year: Optional[str] = None,
    term_code: Optional[str] = None,
    percentage_ratio: Optional[float] = None,
) -> Dict[str, Any]:
    """Synchronously award XP by invoking PostgreSQL fn_xp_award_event."""
    try:
        res = call_proc_sync(
            "fn_xp_award_event",
            [
                "%s::UUID", "%s::UUID", "%s::INT", "%s::TEXT", "%s::UUID",
                "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::UUID", "%s::TEXT",
                "%s::BOOLEAN", "%s::TEXT", "%s::TEXT", "%s::NUMERIC",
            ],
            (
                institute_id,
                recipient_id,
                amount,
                source_type,
                source_id or None,
                description or "",
                rule_code,
                category_code,
                awarded_by or None,
                idempotency_key,
                requires_approval,
                academic_year,
                term_code,
                percentage_ratio,
            ),
        )
        return res if isinstance(res, dict) else {"success": False, "error": "Unexpected procedure response"}
    except Exception as e:
        logger.error(f"[XPEngine] award_xp_sync failed: {e}", exc_info=True)
        return {"success": False, "error": str(e)}


async def award_xp_event(**kwargs) -> Dict[str, Any]:
    return await asyncio.to_thread(lambda: award_xp_sync(**kwargs))


async def reverse_xp_transaction(
    institute_id: str,
    transaction_id: str,
    reversed_by: Optional[str],
    reason: str,
) -> Dict[str, Any]:
    try:
        res = await call_proc(
            "fn_xp_reverse_tx",
            ["%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT"],
            (institute_id, transaction_id, reversed_by or None, reason),
        )
        return res if isinstance(res, dict) else {"success": False, "error": "Reversal failed"}
    except Exception as e:
        logger.error(f"[XPEngine] reverse_xp_transaction failed: {e}", exc_info=True)
        return {"success": False, "error": str(e)}


async def approve_pending_xp(
    institute_id: str,
    transaction_id: str,
    reviewer_id: str,
    decision: str = "APPROVED",
    comments: str = "",
) -> Dict[str, Any]:
    try:
        res = await call_proc(
            "fn_xp_approve_reject_tx",
            ["%s::UUID", "%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT"],
            (institute_id, transaction_id, reviewer_id, decision, comments),
        )
        return res if isinstance(res, dict) else {"success": False, "error": "Approval update failed"}
    except Exception as e:
        logger.error(f"[XPEngine] approve_pending_xp failed: {e}", exc_info=True)
        return {"success": False, "error": str(e)}
