"""Customer Household RBAC routes (`/v1/household/*`)."""

from __future__ import annotations

from typing import Literal

from fastapi import APIRouter, Depends, Request
from pydantic import BaseModel, ConfigDict, Field

from app.api.auth_deps import get_current_user, require_household_scope
from app.api.deps import get_db_conn
from app.api.middleware import client_ip
from app.core.http_utils import actor_id as _aid
from app.services.household_service import HouseholdService

router = APIRouter(prefix="/household", tags=["household"])

_head = require_household_scope("head")
_member = require_household_scope("manager", "receiver")
_user_any = require_household_scope("head", "manager", "receiver", "pending_invite", active_only=False)
_invitee = require_household_scope("pending_invite")


class InviteCreateIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    phone: str = Field(min_length=10, max_length=16)
    role: Literal["manager", "receiver"] = "receiver"


class MemberRoleIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    role: Literal["manager", "receiver"]


def _svc(request: Request, conn) -> HouseholdService:
    return HouseholdService(conn, env=request.scope.get("env"))


@router.get("")
async def get_household(
    request: Request,
    conn=Depends(get_db_conn),
    user: dict = Depends(_user_any),
):
    return await _svc(request, conn).get_view(user)


@router.post("/invites", status_code=201)
async def create_household_invite(
    payload: InviteCreateIn,
    request: Request,
    conn=Depends(get_db_conn),
    user: dict = Depends(_head),
):
    return await _svc(request, conn).create_invite(
        head_user_id=_aid(user),
        raw_phone=payload.phone,
        role=payload.role,
        ip=client_ip(request),
    )


@router.delete("/invites/{invite_id}")
async def cancel_household_invite(
    invite_id: str,
    request: Request,
    conn=Depends(get_db_conn),
    user: dict = Depends(_head),
):
    return await _svc(request, conn).cancel_invite(
        head_user_id=_aid(user),
        invite_id=invite_id,
    )


@router.patch("/members/{member_id}/role")
async def update_household_member_role(
    member_id: str,
    payload: MemberRoleIn,
    request: Request,
    conn=Depends(get_db_conn),
    user: dict = Depends(_head),
):
    return await _svc(request, conn).change_role(
        head_user_id=_aid(user),
        member_id=member_id,
        new_role=payload.role,
    )


@router.delete("/members/{member_id}")
async def remove_household_member(
    member_id: str,
    request: Request,
    conn=Depends(get_db_conn),
    user: dict = Depends(_head),
):
    return await _svc(request, conn).remove_member(
        head_user_id=_aid(user),
        member_id=member_id,
    )


@router.post("/leave")
async def leave_household(
    request: Request,
    conn=Depends(get_db_conn),
    user: dict = Depends(_member),
):
    return await _svc(request, conn).leave(actor_user_id=_aid(user))


@router.post("/invites/{invite_id}/accept")
async def accept_household_invite(
    invite_id: str,
    request: Request,
    conn=Depends(get_db_conn),
    user: dict = Depends(_invitee),
):
    return await _svc(request, conn).accept_invite(
        actor_user_id=_aid(user),
        invite_id=invite_id,
    )


@router.post("/invites/{invite_id}/decline")
async def decline_household_invite(
    invite_id: str,
    request: Request,
    conn=Depends(get_db_conn),
    user: dict = Depends(_invitee),
):
    return await _svc(request, conn).decline_invite(
        actor_user_id=_aid(user),
        invite_id=invite_id,
    )
