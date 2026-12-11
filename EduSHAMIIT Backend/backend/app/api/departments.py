"""
Standardized Departments Management API for EduSHAMIIT ERP.
Provides a unified Single Source of Truth (SSOT) endpoint for department lookups,
integrating with public.lookup_values and public.fn_get_standard_departments.
"""
from fastapi import APIRouter, Depends, HTTPException, Query, Request
from typing import Optional, List, Dict, Any
import logging
import asyncio
import psycopg2
from psycopg2.extras import RealDictCursor

from app.config import settings
from app.middleware.auth import get_current_user, require_institute_id

logger = logging.getLogger(__name__)
router = APIRouter()


async def exec_sql(sql: str, params: tuple = (), fetch: bool = True) -> List[Dict[str, Any]]:
    """Execute raw parameterized SQL query asynchronously via psycopg2."""
    def _run():
        conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=5)
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(sql, params)
                if fetch:
                    rows = cur.fetchall()
                    conn.commit()
                    return [dict(r) for r in rows]
                else:
                    conn.commit()
                    return []
        except Exception as e:
            conn.rollback()
            raise e
        finally:
            conn.close()

    return await asyncio.to_thread(_run)


@router.get("", summary="Get Standardized Departments")
@router.get("/", summary="Get Standardized Departments")
async def get_standard_departments(
    request: Request,
    institute_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
    resolved_institute_id: str = Depends(require_institute_id),
):
    """
    Unified Single Source of Truth (SSOT) endpoint for institution departments.
    Resolves official departments backed by public.fn_get_standard_departments.
    """
    from app.middleware.auth import resolve_institute_id
    effective_institute_id = resolve_institute_id(user, explicit_institute_id=institute_id) if institute_id else resolved_institute_id

    try:
        sql = "SELECT public.fn_get_standard_departments(%s::UUID) AS result;"
        rows = await exec_sql(sql, (effective_institute_id,))
        if rows and rows[0].get("result"):
            return rows[0]["result"]
        raise HTTPException(status_code=500, detail="Failed to retrieve departments")
    except Exception as e:
        logger.error(f"[Departments] Failed to retrieve departments: {e}", exc_info=True)
        raise HTTPException(status_code=500, detail=str(e))
