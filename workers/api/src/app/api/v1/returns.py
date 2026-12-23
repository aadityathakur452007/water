"""Return routes: retired standalone empty-jar pickup endpoints.

Empty jar collection is tied directly to deliveries (`empties_count` at doorstep).
These endpoints remain mounted solely to return 410 Gone with role checks intact.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field

from app.api.auth_deps import get_current_user, require_role
from app.api.deps import get_db_conn
from app.core.errors import AppError

router = APIRouter(tags=["returns"])
ops_router = APIRouter(tags=["returns"])

_vendor = require_role("vendor")
_user = require_role("user")


class ReturnsRetiredError(AppError):
    code = "RETURNS_RETIRED"
    status_code = 410


def _retired() -> ReturnsRetiredError:
    return ReturnsRetiredError(
        message="Standalone empty jar pickup has been retired. Empty jars are collected during water deliveries.",
        details={"code": "RETURNS_RETIRED"},
    )


class ReturnIn(BaseModel):
    qty: int = Field(ge=1, le=30)
    address_id: str = Field(min_length=1)
    upi_id: str | None = Field(default=None, max_length=100)


@router.post("/returns", status_code=410)
async def create_return(payload: ReturnIn, user=Depends(_user), conn=Depends(get_db_conn)):
    raise _retired()


@router.get("/returns", status_code=410)
async def list_returns(user=Depends(get_current_user), conn=Depends(get_db_conn)):
    raise _retired()


class PickupIn(BaseModel):
    empties_collected: int = Field(ge=0)
    caps_missing: int = Field(ge=0, default=0)


@ops_router.post("/returns/{return_id}/pickup", status_code=410)
async def pickup_return(
    return_id: str,
    payload: PickupIn,
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    raise _retired()
