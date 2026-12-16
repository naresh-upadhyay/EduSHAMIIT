"""
Shared PostgreSQL / PostgREST client-error translator.

Maps safe client-facing database constraint/format/validation errors (e.g. invalid UUID
syntax 22P02, NOT NULL 23502, FK 23503, UNIQUE 23505, CHECK 23514, PL/pgSQL RAISE P0001)
into structured HTTP 4xx status codes while intentionally leaving server/schema bugs
(UndefinedColumn 42703, UndefinedTable 42P01, UndefinedFunction 42883, etc.) as HTTP 500.
"""
from __future__ import annotations

import json
import re
from typing import Optional, Tuple

_OP_FAILED_RE = re.compile(r"Operation failed:\s*(\{.*\})", re.DOTALL)


def _extract_pg_code_and_message(exc: BaseException) -> Tuple[Optional[str], str, Optional[str]]:
    pgcode = getattr(exc, "pgcode", None)
    diag = getattr(exc, "diag", None)
    col_name = getattr(diag, "column_name", None) if diag else None
    msg = str(exc) or ""

    if not pgcode:
        cause = getattr(exc, "__cause__", None) or getattr(exc, "__context__", None)
        if cause is not None:
            pgcode = getattr(cause, "pgcode", None)
            cause_diag = getattr(cause, "diag", None)
            if not col_name and cause_diag:
                col_name = getattr(cause_diag, "column_name", None)

    if not pgcode:
        m = _OP_FAILED_RE.search(msg)
        if m:
            try:
                payload = json.loads(m.group(1))
                pgcode = payload.get("code")
                detail = payload.get("details") or payload.get("message") or msg
                msg = str(detail)
            except Exception:
                pass

    return pgcode, msg, col_name


def _map_message_only(msg: str, col_name: Optional[str] = None) -> Optional[Tuple[int, str]]:
    low = msg.lower()
    if "invalid input syntax for type uuid" in low:
        return 422, "Invalid identifier or value format"
    if "null value in column" in low and "violates not-null constraint" in low:
        return 422, f"Missing required field: {col_name}" if col_name else "Missing required input field"
    if "violates foreign key constraint" in low:
        if "is not present in table" in low:
            return 404, "Referenced resource not found"
        return 400, "Operation blocked by related records or invalid reference"
    if "duplicate key value violates unique constraint" in low:
        return 409, "Record already exists with the same unique identifier"
    if "badly formed hexadecimal uuid string" in low:
        return 422, "Invalid UUID format"
    if "value too long for type" in low:
        return 422, "Input value exceeds maximum allowed length"
    if "violates check constraint" in low or "invalid input syntax for type" in low:
        return 422, "Invalid parameter or constraint value"
    return None


def translate_db_exception(exc: BaseException) -> Optional[Tuple[int, str]]:
    """Return (status_code, detail) for client-caused DB errors, else None."""
    while hasattr(exc, "exceptions") and getattr(exc, "exceptions", None) and len(exc.exceptions) == 1:
        exc = exc.exceptions[0]
    pgcode, msg, col_name = _extract_pg_code_and_message(exc)
    low = msg.lower()

    if pgcode == "22P02":
        return 422, "Invalid identifier or value format"

    if pgcode == "23502":
        if col_name:
            return 422, f"Missing required field: {col_name}"
        return 422, "Missing required input field"

    if pgcode == "23503":
        if "is not present in table" in low:
            return 404, "Referenced resource not found"
        return 400, "Operation blocked by related records or invalid reference"

    if pgcode == "23505":
        return 409, "Record already exists with the same unique identifier"

    if pgcode in ("22001", "22003", "22007", "22008", "23514", "22023"):
        return 422, "Invalid parameter or constraint value"

    if pgcode == "P0001":
        first_line = msg.splitlines()[0].strip() if msg else "Validation error"
        if "not found" in first_line.lower():
            return 404, first_line
        return 400, first_line

    fallback = _map_message_only(msg, col_name)
    if fallback:
        return fallback

    if isinstance(exc, ValueError) and "not found" in low:
        return 404, msg.splitlines()[0].strip()

    return None


def translate_wrapped_http_detail(detail: object) -> Optional[Tuple[int, str]]:
    """Translate HTTPException(500) detail when a router re-wrapped a client DB error."""
    if not isinstance(detail, str):
        return None
    m = _OP_FAILED_RE.search(detail)
    if m:
        try:
            payload = json.loads(m.group(1))
            code = payload.get("code")
            inner = str(payload.get("details") or payload.get("message") or detail)
            if code == "22P02":
                return 422, "Invalid identifier or value format"
            if code == "23502":
                return 422, "Missing required input field"
            if code == "23503":
                return (404, "Referenced resource not found") if "is not present in table" in inner.lower() else (400, "Operation blocked by related records or invalid reference")
            if code == "23505":
                return 409, "Record already exists with the same unique identifier"
            if code in ("22001", "22003", "22007", "22008", "23514", "22023"):
                return 422, "Invalid parameter or constraint value"
        except Exception:
            pass
    return _map_message_only(detail)
