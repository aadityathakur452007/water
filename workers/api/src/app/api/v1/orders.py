"""Orders router: thin HTTP boundary (parse, validate DTO, map to service).

Bare paths — mounted under ``/v1`` by the app factory/integrator. Reads stay on
``get_current_user`` (suspended users keep history); writes need an active user
(``require_active_user``), and creation additionally requires ``role=='user'``
(module ``_user`` gate — vendors/admins never mint orders as themselves).
Actor id/role always come from the session, never the body (H1).
"""
from fastapi import APIRouter, Depends, Header, Query, Request
from pydantic import BaseModel, Field

from app.api.deps import get_db_conn, get_settings
from app.repositories.ledger_repo import LedgerRepo
from app.repositories.order_repo import OrderRepo
from app.schemas.orders import (
    CancelIn,
    CancelOut,
    ConfirmDeliveryIn,
    OrderDetailOut,
    OrderIn,
    OrderListOut,
    OrderOut,
    RescheduleIn,
)
from app.services import pricing
from app.services.order_service import OrderService

from app.api.auth_deps import (
    HouseholdForbiddenError,
    get_current_user,
    require_active_user,
    require_household_scope,
    require_role,
)
from app.core.http_utils import (
    actor_id as _aid,
    entity_id as _eid,
    household_role as _hrole,
    require_idempotency_key as _require_idem,
    user_id as _uid,
)
from app.core.time_utils import ist_today_iso


router = APIRouter(tags=["orders"])

# Module-level so tests can override this exact dep.
_user = require_household_scope("head", "manager")
_order_reader = require_household_scope("head", "manager", "receiver", active_only=False)
_order_analytics = require_household_scope("head", "manager", active_only=False)
_delivery_actor = require_household_scope("head", "manager", "receiver")

_ACTIVE_STATES = frozenset({"placed", "accepted", "picked", "packed", "assigned", "dispatched"})


def _is_today_or_active(order: dict, today: str) -> bool:
    if str(order.get("state") or "") in _ACTIVE_STATES:
        return True
    w = str(order.get("window_start") or "")[:10]
    c = str(order.get("created_at") or "")[:10]
    return w == today or c == today


def _redact_receiver_order(order: dict) -> dict:
    out = dict(order)
    for k in ("water_bill", "deposit_due", "cap_charge", "total", "payment_mode", "payment_status", "quote_hash"):
        out[k] = None
    if "bill" in out:
        out["bill"] = {}
    return out


def _service(conn) -> OrderService:
    s = get_settings()
    rates = {
        "refill": s.rate_refill_paise,
        "container": s.rate_container_paise,
        "deposit": s.deposit_per_jar_paise,
    }
    return OrderService(OrderRepo(conn), LedgerRepo(conn), pricing, rates)


async def _db_service(conn) -> OrderService:
    from app.repositories.customer_rate_repo import db_money_rates  # noqa: PLC0415

    mr = await db_money_rates(conn)
    rates = {
        "refill": int(mr["container"]),
        "container": int(mr["container"]),
        "deposit": int(mr["deposit"]),
    }
    return OrderService(OrderRepo(conn), LedgerRepo(conn), pricing, rates)


@router.post("/orders", response_model=OrderOut, status_code=201)
async def create_order(
    payload: OrderIn,
    conn=Depends(get_db_conn),
    user=Depends(_user),
    idem: str | None = Header(default=None, alias="Idempotency-Key"),
):
    return await (await _db_service(conn)).create(
        _eid(user),
        payload.model_dump(mode="json"),
        _require_idem(idem),
        actor_id=_aid(user),
        actor_role=_hrole(user),
    )


@router.get("/orders", response_model=OrderListOut)
async def list_orders(
    conn=Depends(get_db_conn),
    user=Depends(_order_reader),
    limit: int = Query(default=20, ge=1, le=50),
    cursor: str | None = Query(default=None),
):
    res = await _service(conn).list(_eid(user), limit, cursor)
    if _hrole(user) == "receiver":
        today = ist_today_iso()
        filtered = [_redact_receiver_order(o) for o in res["data"] if _is_today_or_active(o, today)]
        return {"data": filtered, "next_cursor": None}
    return res


class ExtraJarRequestIn(BaseModel):
    address_id: str = Field(min_length=1, max_length=128)
    requested_qty: int = Field(ge=1, le=50)
    note: str = Field(default="", max_length=300)


@router.get("/orders/daily-allowance")
async def get_daily_allowance(
    address_id: str | None = Query(default=None),
    conn=Depends(get_db_conn),
    user=Depends(_order_analytics),
):
    from app.repositories.jar_limit_repo import JarLimitRepo
    return await JarLimitRepo(conn).get_daily_allowance(_eid(user), address_id)


@router.post("/orders/extra-requests", status_code=201)
async def create_extra_jar_request(
    payload: ExtraJarRequestIn,
    conn=Depends(get_db_conn),
    user=Depends(_user),
):
    from app.repositories.jar_limit_repo import JarLimitRepo
    return await JarLimitRepo(conn).create_extra_request(
        _eid(user),
        payload.address_id,
        payload.requested_qty,
        payload.note,
    )


@router.get("/orders/stats")
async def get_order_stats(
    conn=Depends(get_db_conn),
    user=Depends(_order_analytics),
):
    """Lightweight aggregate stats for delivered orders & jars."""
    return await OrderRepo(conn).delivered_stats(_eid(user))


@router.get("/orders/summary")
async def get_order_summary(
    days: int = Query(default=30, ge=7, le=30),
    conn=Depends(get_db_conn),
    user=Depends(_order_analytics),
):
    """Period consumption/spend summary (7D / 30D / All) + daily chart series."""
    return await OrderRepo(conn).customer_analytics(_eid(user), days=days)


@router.get("/orders/{order_id}", response_model=OrderDetailOut)
async def get_order(order_id: str, conn=Depends(get_db_conn), user=Depends(_order_reader)):
    detail = await _service(conn).detail(_eid(user), order_id)
    if _hrole(user) == "receiver":
        if not _is_today_or_active(detail, ist_today_iso()):
            raise HouseholdForbiddenError(
                message="Your household role only allows viewing today's deliveries.",
                details={"role": "receiver"},
            )
        return _redact_receiver_order(detail)
    return detail


@router.get("/orders/{order_id}/tracking")
async def get_tracking(order_id: str, conn=Depends(get_db_conn), user=Depends(_order_reader)):
    return await _service(conn).tracking(_eid(user), order_id)


@router.post("/orders/{order_id}/delivery-code/reissue")
async def reissue_delivery_code(
    order_id: str, conn=Depends(get_db_conn), user=Depends(_delivery_actor)
):
    """Owner/household reissue for expired/locked/unavailable; 3 per 24h."""
    return await _service(conn).reissue_delivery_code(_eid(user), order_id, actor_id=_aid(user))


class InstructionsIn(BaseModel):
    instructions: str = Field(default="", max_length=500)


@router.patch("/orders/{order_id}/instructions")
async def set_instructions(order_id: str, payload: InstructionsIn,
                     conn=Depends(get_db_conn), user=Depends(_user)):
    return await _service(conn).set_instructions(
        _eid(user), order_id, payload.instructions, actor_id=_aid(user), actor_role=_hrole(user)
    )


@router.post("/orders/{order_id}/cancel", response_model=CancelOut)
async def cancel_order(
    order_id: str,
    payload: CancelIn,
    conn=Depends(get_db_conn),
    user=Depends(_user),
    idem: str | None = Header(default=None, alias="Idempotency-Key"),
):
    return await _service(conn).cancel(
        _eid(user), order_id, payload.reason, _require_idem(idem),
        actor_id=_aid(user), actor_role=_hrole(user),
        expected_version=payload.expected_version,
    )


@router.post("/orders/{order_id}/reschedule", response_model=OrderOut)
async def reschedule_order(
    order_id: str,
    payload: RescheduleIn,
    conn=Depends(get_db_conn),
    user=Depends(_user),
    idem: str | None = Header(default=None, alias="Idempotency-Key"),
):
    return await _service(conn).reschedule(
        _eid(user), order_id, payload.window_start, (idem or "").strip(),
        actor_id=_aid(user), actor_role=_hrole(user),
        expected_version=payload.expected_version,
    )


@router.post("/orders/{order_id}/confirm-delivery", response_model=OrderDetailOut)
async def confirm_delivery(
    order_id: str,
    payload: ConfirmDeliveryIn,
    conn=Depends(get_db_conn),
    user=Depends(_delivery_actor),
):
    detail = await (await _db_service(conn)).confirm_delivery(
        _eid(user),
        order_id,
        received=payload.received,
        cash_paid=payload.cash_paid,
        notes=payload.notes,
        reschedule_today=payload.reschedule_today,
        actor_id=_aid(user),
        actor_role=_hrole(user),
    )
    if _hrole(user) == "receiver":
        return _redact_receiver_order(detail)
    return detail
