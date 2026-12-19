"""Own-account deletion endpoints (055, ADR-303).

Identity comes only from the Bearer session (ssdlc: no client-supplied user id);
there is deliberately no cancel endpoint — a fresh login cancels (see
``services/account_deletion.py``).
"""

from __future__ import annotations

from fastapi import APIRouter, Depends

from app.api.auth_deps import get_current_user
from app.api.deps import get_db_conn
from app.services.account_deletion import deletion_status, request_deletion

router = APIRouter(prefix="/account", tags=["account"])


@router.post("/deletion-request")
async def post_deletion_request(user: dict = Depends(get_current_user),
                                conn=Depends(get_db_conn)):
    return await request_deletion(conn, user)


@router.get("/deletion-status")
async def get_deletion_status(user: dict = Depends(get_current_user),
                              conn=Depends(get_db_conn)):
    return await deletion_status(conn, str(user["id"]))
