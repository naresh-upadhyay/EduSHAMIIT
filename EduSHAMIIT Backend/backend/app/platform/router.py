"""
Master Platform Owner Administration Router
===========================================
Mounts all `/api/platform/*` and `/api/v1/platform/*` endpoints cleanly.
"""

from fastapi import APIRouter

from app.platform import (
    auth,
    compat,
    dashboard,
    domains,
    infra_apis,
    lookups,
    modules_admin,
    operations,
    public_website,
    institutes,
    search,
    subscriptions,
    support_sessions,
    users_roles,
    workspace,
)

router = APIRouter()
router.include_router(auth.router)
router.include_router(lookups.router)
router.include_router(dashboard.router)
router.include_router(domains.router)
router.include_router(institutes.router)
router.include_router(users_roles.router)
router.include_router(support_sessions.router)
router.include_router(subscriptions.router)
router.include_router(operations.router)
router.include_router(public_website.router)
router.include_router(modules_admin.router)
router.include_router(infra_apis.router)
router.include_router(workspace.router)
router.include_router(search.router)
router.include_router(compat.router)
