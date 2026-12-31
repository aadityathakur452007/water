"""Subscription routes: bare router (mounted under /v1 by the integrator).

All endpoints owner-scoped behind session auth (ssdlc: never trust client
identity). Creation needs role=='user'; other writes need an active
(non-suspended) user; reads allow suspended users (contract §14.1 — history
preserved, never a dead end).
DTOs live here next to their only consumer (same pattern as auth.py).
"""

from fastapi import APIRouter, Depends, Header
from pydantic import BaseModel, ConfigDict, Field

from app.api.auth_deps import require_household_scope
from app.api.deps import get_db_conn
from app.core.db_utils import write_audit
from app.core.http_utils import actor_id as _aid, entity_id as _eid, household_role as _hrole
from app.db import WRITE_LOCK
from app.services.subscription_service import SubscriptionService

router = APIRouter(tags=["subscriptions"])

# Module-level so tests can override this exact dep.
_user = require_household_scope("head")
_sub_skipper = require_household_scope("head", "manager")
_sub_reader = require_household_scope("head", "manager", "receiver", active_only=False)


def _redact_sub_for_receiver(sub: dict) -> dict:
    out = dict(sub)
    for k in ("due_today_paise", "monthly_estimate_paise", "credit_balance_paise", "container_paise"):
        if k in out:
            out[k] = None
    to = out.get("today_order")
    if isinstance(to, dict):
        out["today_order"] = {**to, "total": None, "payment_status": None}
    return out


class SubCreateIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    address_id: str = Field(min_length=1)
    qty: int = Field(ge=1, le=100)
    sku_mix: str = Field(default="container", max_length=32)
    window: str = Field(default="", max_length=64)
    schedule_type: str = Field(default="daily", max_length=16)
    recurrence: str = Field(default="", max_length=64)
    payment_method: str = Field(default="cod", max_length=16)
    billing_mode: str = Field(default="monthly_postpaid", max_length=24)
    next_run: str | None = Field(default=None, max_length=32)


class PauseIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    hold_from: str = Field(min_length=1, max_length=32)
    hold_to: str = Field(min_length=1, max_length=32)
    expected_version: int | None = Field(default=None, ge=1)


class ResumeIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    preferred_date: str = Field(min_length=1, max_length=64)
    expected_version: int | None = Field(default=None, ge=1)


class SkipIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    date: str = Field(min_length=1, max_length=32)
    expected_version: int | None = Field(default=None, ge=1)


@router.post("/subscriptions", status_code=201)
async def create_subscription(payload: SubCreateIn, user=Depends(_user),
                        conn=Depends(get_db_conn),
                        idem: str | None = Header(default=None, alias="Idempotency-Key")):
    return await SubscriptionService(conn).create(
        _eid(user), payload.model_dump(mode="json"), (idem or "").strip())


class SubEstimateIn(BaseModel):
    qty: int = Field(ge=1, le=100)
    sku_mix: str = Field(default="container", max_length=32)
    schedule_type: str = Field(default="daily", max_length=16)


@router.post("/subscriptions/estimate")
async def estimate_subscription(payload: SubEstimateIn, user=Depends(_user),
                          conn=Depends(get_db_conn)):
    """Phase 7 F5: pure first-cycle amount (water + once-only deposit) —
    no write. The sheet shows this on Pay instead of client math."""
    return await SubscriptionService(conn).estimate_first_cycle(
        _eid(user), payload.qty, payload.sku_mix, payload.schedule_type)


@router.get("/subscriptions")
async def list_subscriptions(user=Depends(_sub_reader), conn=Depends(get_db_conn)):
    items = await SubscriptionService(conn).list(_eid(user))
    if _hrole(user) == "receiver":
        items = [_redact_sub_for_receiver(s) for s in items]
    return {"data": items}


@router.post("/subscriptions/{sub_id}/pause")
async def pause_subscription(sub_id: str, payload: PauseIn, user=Depends(_user),
                       conn=Depends(get_db_conn)):
    sub = await SubscriptionService(conn).pause(
        _eid(user), sub_id, payload.hold_from, payload.hold_to,
        expected_version=payload.expected_version,
    )
    return {**sub, "fcm": "pause_confirm queued"}


@router.post("/subscriptions/{sub_id}/resume")
async def resume_subscription(sub_id: str, payload: ResumeIn, user=Depends(_user),
                        conn=Depends(get_db_conn)):
    return await SubscriptionService(conn).resume(
        _eid(user), sub_id, payload.preferred_date,
        expected_version=payload.expected_version,
    )


@router.post("/subscriptions/{sub_id}/skips", status_code=201)
async def skip_subscription(sub_id: str, payload: SkipIn, user=Depends(_sub_skipper),
                      conn=Depends(get_db_conn)):
    res = await SubscriptionService(conn).skip(
        _eid(user), sub_id, payload.date,
        expected_version=payload.expected_version,
    )
    with WRITE_LOCK:
        await write_audit(
            conn, actor=_aid(user), actor_role="user",
            action="subscription.skip", entity="subscriptions", entity_id=sub_id,
            after=f"date={payload.date}",
        )
        conn.commit()
    return res


class CancelSubIn(BaseModel):
    reason: str = Field(default="", max_length=500)
    upi_id: str | None = Field(default=None, max_length=100)
    settle_lost_jars: bool = False


@router.post("/subscriptions/{sub_id}/cancel")
async def cancel_subscription(
    sub_id: str,
    payload: CancelSubIn,
    user=Depends(_user),
    conn=Depends(get_db_conn),
):
    """Cancel subscription: prorates unused water days and schedules empty bottle pickup."""
    return await SubscriptionService(conn).cancel(
        _eid(user),
        sub_id,
        payload.reason,
        payload.upi_id or "",
        settle_lost_jars=payload.settle_lost_jars,
    )

