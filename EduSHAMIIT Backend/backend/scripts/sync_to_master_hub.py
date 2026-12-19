"""
One-Time / Idempotent Backfill Script: EduSHAMIIT -> SHAMIIT Master Hub
=========================================================================
Syncs existing EduSHAMIIT institutes, institute_domains, platform_users, and
institute profiles to the SHAMIIT Central Identity & Hub API (`/api/internal/identity/sync`).

Usage (inside edushamiit-api container or host with MASTER_CONTROL_PLANE_URL & MASTER_SYNC_SECRET):
    python scripts/sync_to_master_hub.py
"""
from __future__ import annotations

import os
import sys

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

import httpx
from app.services.db_pool import exec_sql_sync
from app.services.master_hub_client import master_hub_base_url, master_sync_secret


def run_sync() -> None:
    base = master_hub_base_url()
    secret = master_sync_secret()
    if not base or not secret:
        raise RuntimeError("MASTER_CONTROL_PLANE_URL and MASTER_SYNC_SECRET must be set.")

    institutes = exec_sql_sync(
        """
        SELECT id::text, name, institute_code AS code, subscription_status, custom_domain,
               institute_email AS official_email, owner_email AS primary_owner_email,
               owner_name AS primary_owner_name
        FROM public.institutes
        WHERE deleted_at IS NULL
        ORDER BY created_at ASC;
        """
    )
    orgs_payload = [
        {
            "id": r["id"],
            "name": r["name"],
            "code": r.get("code") or "",
            "org_type": "INSTITUTE",
            "app_code": "edushamiit_admin",
            "status": str(r.get("subscription_status") or "active").lower(),
            "primary_domain": r.get("custom_domain") or "",
            "owner_email": r.get("primary_owner_email") or r.get("official_email") or "",
            "owner_name": r.get("primary_owner_name") or "",
        }
        for r in institutes
    ]

    domains = exec_sql_sync(
        """
        SELECT institute_id::text AS org_id, domain, portal_type,
               is_primary, is_active, enforce_https, dns_status, tls_status
        FROM public.institute_domains
        WHERE is_active = TRUE;
        """
    )
    domains_payload = [
        {
            "org_id": d["org_id"],
            "domain": d["domain"],
            "portal_type": d.get("portal_type") or "admin",
            "app_code": "edushamiit_partners" if d.get("portal_type") == "partners" else "edushamiit_admin",
            "is_primary": bool(d.get("is_primary", True)),
            "is_active": bool(d.get("is_active", True)),
            "enforce_https": bool(d.get("enforce_https", True)),
            "dns_status": d.get("dns_status") or "pending",
            "tls_status": d.get("tls_status") or "pending",
        }
        for d in domains
        if d.get("org_id") and d.get("domain")
    ]

    profiles = exec_sql_sync(
        """
        SELECT p.id::text, p.institute_id::text AS org_id, p.email, p.full_name, p.role, p.department, p.status
        FROM public.profiles p
        INNER JOIN public.institutes i ON i.id = p.institute_id AND i.deleted_at IS NULL
        WHERE p.email IS NOT NULL AND p.email <> ''
        ORDER BY p.created_at ASC;
        """
    )
    identities_payload = [
        {
            "email": p["email"],
            "org_id": p["org_id"],
            "role_code": p.get("role") or "user",
            "portal_scope": "admin",
            "app_code": "edushamiit_admin",
            "full_name": p.get("full_name") or "",
            "auth_user_id": p["id"],
            "external_user_id": p["id"],
            "department": p.get("department") or "",
            "status": str(p.get("status") or "active").lower(),
            "source_stack": "edushamiit",
        }
        for p in profiles
        if p.get("email") and p.get("org_id")
    ]

    url = f"{base}/api/internal/identity/sync"
    # Send in batches of 200 identities so payload stays lightweight
    chunk = 200
    first_chunk = identities_payload[:chunk]
    resp = httpx.post(
        url,
        json={"organizations": orgs_payload, "domains": domains_payload, "identities": first_chunk},
        headers={"X-Master-Sync-Secret": secret},
        timeout=30.0,
    )
    resp.raise_for_status()
    total_res = resp.json()
    for i in range(chunk, len(identities_payload), chunk):
        r2 = httpx.post(
            url,
            json={"identities": identities_payload[i : i + chunk]},
            headers={"X-Master-Sync-Secret": secret},
            timeout=30.0,
        )
        r2.raise_for_status()
    print(f"Synced orgs={len(orgs_payload)}, domains={len(domains_payload)}, identities={len(identities_payload)} -> {total_res}")


if __name__ == "__main__":
    run_sync()
