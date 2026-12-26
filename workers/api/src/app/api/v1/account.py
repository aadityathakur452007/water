"""Own-account deletion endpoints (055, ADR-303).

Identity comes only from the Bearer session (ssdlc: no client-supplied user id);
there is deliberately no cancel endpoint — a fresh login cancels (see
``services/account_deletion.py``).
"""

from __future__ import annotations

from fastapi import APIRouter, Depends

from app.api.auth_deps import get_current_user, require_household_scope
from app.api.deps import get_db_conn
from app.core.http_utils import actor_id as _aid, entity_id as _eid
from app.services.account_deletion import deletion_status, request_deletion, settle_lost_jars

router = APIRouter(prefix="/account", tags=["account"])
_head = require_household_scope("head")


@router.post("/deletion-request")
async def post_deletion_request(user: dict = Depends(get_current_user),
                                conn=Depends(get_db_conn)):
    return await request_deletion(conn, user)


@router.get("/deletion-status")
async def get_deletion_status(user: dict = Depends(get_current_user),
                              conn=Depends(get_db_conn)):
    return await deletion_status(conn, str(user["id"]))


@router.post("/settle-lost-jars")
async def post_settle_lost_jars(
    user: dict = Depends(_head),
    conn=Depends(get_db_conn),
):
    """Settle unreturned jars at exit so held reaches 0 and dues reflect damage policy."""
    eid = _eid(user)
    return await settle_lost_jars(
        conn,
        eid,
        exit_id=f"account:{eid}",
        actor_id=_aid(user),
        reason="unreturned jars settled on customer account exit",
    )
