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

try:  # C1 owns app.api.auth_deps; real session auth takes precedence.
    from app.api.auth_deps import get_current_user, require_active_user, require_role  # type: ignore[import-not-found]
except ImportError:  # test-local stub: identity from headers only.

    def get_current_user(request: Request) -> dict:
        return {
            "id": request.headers.get("X-User-Id", "test-user"),
            "role": request.headers.get("X-User-Role", "user"),
        }

    def require_active_user(request: Request) -> dict:
        return get_current_user(request)

    def require_role(*roles: str):
        def _dep(request: Request) -> dict:
            return get_current_user(request)

        return _dep


router = APIRouter(tags=["orders"])

# Module-level so tests can override this exact dep (same pattern as
# vendor.py `_vendor`): creation is a user-role-only write.
_user = require_role("user")


from app.core.http_utils import require_idempotency_key as _require_idem, user_id as _uid


def _service(conn) -> OrderService:
    s = get_settings()
    rates = {
        "refill": s.rate_refill_paise,
        "container": s.rate_container_paise,
        "deposit": s.deposit_per_jar_paise,
    }
    return OrderService(OrderRepo(conn), LedgerRepo(conn), pricing, rates)


@router.post("/orders", response_model=OrderOut, status_code=201)
async def create_order(
    payload: OrderIn,
    conn=Depends(get_db_conn),
    user=Depends(_user),
    idem: str | None = Header(default=None, alias="Idempotency-Key"),
):
    return await _service(conn).create(_uid(user), payload.model_dump(mode="json"), _require_idem(idem))


@router.get("/orders", response_model=OrderListOut)
async def list_orders(
    conn=Depends(get_db_conn),
    user=Depends(get_current_user),
    limit: int = Query(default=20, ge=1, le=50),
    cursor: str | None = Query(default=None),
):
    return await _service(conn).list(_uid(user), limit, cursor)


class ExtraJarRequestIn(BaseModel):
    address_id: str = Field(min_length=1, max_length=128)
    requested_qty: int = Field(ge=1, le=50)
    note: str = Field(default="", max_length=300)


@router.get("/orders/daily-allowance")
async def get_daily_allowance(
    address_id: str | None = Query(default=None),
    conn=Depends(get_db_conn),
    user=Depends(get_current_user),
):
    from app.repositories.jar_limit_repo import JarLimitRepo
    return await JarLimitRepo(conn).get_daily_allowance(_uid(user), address_id)


@router.post("/orders/extra-requests", status_code=201)
async def create_extra_jar_request(
    payload: ExtraJarRequestIn,
    conn=Depends(get_db_conn),
    user=Depends(require_active_user),
):
    from app.repositories.jar_limit_repo import JarLimitRepo
    return await JarLimitRepo(conn).create_extra_request(
        _uid(user),
        payload.address_id,
        payload.requested_qty,
        payload.note,
    )


@router.get("/orders/stats")
async def get_order_stats(
    conn=Depends(get_db_conn),
    user=Depends(get_current_user),
):
    """Lightweight aggregate stats for delivered orders & jars."""
    return await OrderRepo(conn).delivered_stats(_uid(user))


@router.get("/orders/summary")
async def get_order_summary(
    days: int = Query(default=30, ge=7, le=30),
    conn=Depends(get_db_conn),
    user=Depends(get_current_user),
):
    """Period consumption/spend summary (7D / 30D / All) + daily chart series."""
    return await OrderRepo(conn).customer_analytics(_uid(user), days=days)


@router.get("/orders/{order_id}", response_model=OrderDetailOut)
async def get_order(order_id: str, conn=Depends(get_db_conn), user=Depends(get_current_user)):
    return await _service(conn).detail(_uid(user), order_id)


@router.get("/orders/{order_id}/tracking")
async def get_tracking(order_id: str, conn=Depends(get_db_conn), user=Depends(get_current_user)):
    return await _service(conn).tracking(_uid(user), order_id)


@router.post("/orders/{order_id}/delivery-code/reissue")
async def reissue_delivery_code(
    order_id: str, conn=Depends(get_db_conn), user=Depends(require_active_user)
):
    """Owner-only reissue for expired/locked/unavailable; 3 per 24h."""
    return await _service(conn).reissue_delivery_code(_uid(user), order_id)


class InstructionsIn(BaseModel):
    instructions: str = Field(default="", max_length=500)


@router.patch("/orders/{order_id}/instructions")
async def set_instructions(order_id: str, payload: InstructionsIn,
                     conn=Depends(get_db_conn), user=Depends(require_active_user)):
    return await _service(conn).set_instructions(_uid(user), order_id, payload.instructions)


@router.post("/orders/{order_id}/cancel", response_model=CancelOut)
async def cancel_order(
    order_id: str,
    payload: CancelIn,
    conn=Depends(get_db_conn),
    user=Depends(require_active_user),
    idem: str | None = Header(default=None, alias="Idempotency-Key"),
):
    return await _service(conn).cancel(_uid(user), order_id, payload.reason, _require_idem(idem))


@router.post("/orders/{order_id}/reschedule", response_model=OrderOut)
async def reschedule_order(
    order_id: str,
    payload: RescheduleIn,
    conn=Depends(get_db_conn),
    user=Depends(require_active_user),
    idem: str | None = Header(default=None, alias="Idempotency-Key"),
):
    return await _service(conn).reschedule(
        _uid(user), order_id, payload.window_start, (idem or "").strip())


@router.post("/orders/{order_id}/confirm-delivery", response_model=OrderDetailOut)
async def confirm_delivery(
    order_id: str,
    payload: ConfirmDeliveryIn,
    conn=Depends(get_db_conn),
    user=Depends(require_active_user),
):
    return await _service(conn).confirm_delivery(
        _uid(user),
        order_id,
        received=payload.received,
        cash_paid=payload.cash_paid,
        notes=payload.notes,
        reschedule_today=payload.reschedule_today,
    )
