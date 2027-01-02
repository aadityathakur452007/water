from __future__ import annotations

from fastapi import APIRouter, Depends, Header, Query
from pydantic import BaseModel, Field

from app.api.auth_deps import require_role
from app.api.deps import get_db_conn
from app.api.v1.vendor import SyncIn
from app.services.rider_service import RiderService

router = APIRouter(tags=["rider"])

_rider = require_role("rider")


from app.core.http_utils import user_id as _uid


def _svc(conn=Depends(get_db_conn)) -> RiderService:
    return RiderService(conn)


class RiderPodIn(BaseModel):
    delivery_otp: str = Field(default="", max_length=8, pattern=r"^(\d{4,8})?$")
    empties_count: int = Field(ge=0, le=100, default=0)
    cash: int = Field(ge=0, le=999900, default=0)
    unpaid_today: bool = False
    fulls_given: int | None = Field(ge=0, le=100, default=None)
    damaged_empties: int = Field(ge=0, le=100, default=0)
    caps_missing: int = Field(ge=0, le=100, default=0)
    empty_condition: str | None = Field(default=None, max_length=32)
    seal_ok: bool | None = None
    lat: float | None = None
    lng: float | None = None
    idempotency_key: str | None = Field(default=None, max_length=128)


class RiderPaymentDaysIn(BaseModel):
    days_paid: int = Field(ge=0, le=365, default=0)
    cash_paise: int = Field(ge=0, le=10000000, default=0)
    settle_dues: bool = True


class RiderFailIn(BaseModel):
    reason_code: str = Field(min_length=1, max_length=50, pattern=r"^[a-zA-Z0-9_\-]+$")
    note: str = Field(default="", max_length=500)


class RiderCashDeclarationIn(BaseModel):
    declared_paise: int = Field(ge=0, le=100_000_000)
    note: str = Field(default="", max_length=500)
    duty_off: bool = True


class RiderCancelIn(BaseModel):
    cancel_otp: str | None = Field(default=None, max_length=8)
    reason: str = Field(default="CUSTOMER_UNREACHABLE", min_length=1, max_length=200)
    note: str = Field(default="", max_length=500)


class RiderPinIn(BaseModel):
    lat: float = Field(ge=-90.0, le=90.0)
    lng: float = Field(ge=-180.0, le=180.0)


class RiderDutyIn(BaseModel):
    status: str = Field(pattern=r"^(on_duty|off_duty|shift_ended)$")


class RiderCounterSaleIn(BaseModel):
    sale_kind: str = Field(default="extra_jars", pattern=r"^(guest_order|extra_order|extra_jars)$")
    customer_id: str | None = Field(default=None, max_length=64)
    customer_label: str = Field(default="", max_length=100)
    sku: str = Field(default="container_20l", max_length=24)
    qty: int = Field(ge=1, le=5)
    empties_returned: int = Field(default=0, ge=0, le=50)
    unit_paise: int | None = Field(default=None, ge=2000, le=10000)
    payment_mode: str = Field(default="cash", pattern=r"^(cash|udhaar)$")
    collected_paise: int | None = Field(default=None, ge=0, le=999900)
    note: str = Field(default="", max_length=300)
    idempotency_key: str | None = Field(default=None, max_length=80)


class RiderQuickOrderIn(BaseModel):
    sku: str = Field(default="container_20l", max_length=24)
    qty: int = Field(default=1, ge=1, le=5)
    empties_returned: int = Field(default=0, ge=0, le=50)
    idempotency_key: str | None = Field(default=None, max_length=80)


class RiderCollectEmptiesIn(BaseModel):
    empties_collected: int = Field(ge=1, le=50)
    damaged_empties: int = Field(default=0, ge=0, le=50)
    caps_missing: int = Field(default=0, ge=0, le=50)
    empty_condition: str | None = Field(default=None, max_length=32)
    note: str = Field(default="", max_length=240)
    idempotency_key: str | None = Field(default=None, max_length=80)


class RiderCollectDuesIn(BaseModel):
    customer_id: str = Field(min_length=1, max_length=64)
    amount_paise: int = Field(ge=1, le=10000000)
    request_id: str | None = Field(default=None, max_length=64)
    verification_code: str | None = Field(default=None, max_length=12)
    note: str | None = Field(default=None, max_length=240)
    idempotency_key: str | None = Field(default=None, max_length=80)


@router.get("/rider/me")
async def get_rider_me(user=Depends(_rider)):
    return {
        "id": user["id"],
        "name": user.get("name"),
        "phone": user.get("phone"),
        "role": user.get("role"),
    }


@router.get("/rider/duty")
async def get_rider_duty(conn=Depends(get_db_conn), user=Depends(_rider)):
    return await _svc(conn).get_duty(_uid(user))


@router.post("/rider/duty")
async def set_rider_duty(payload: RiderDutyIn, conn=Depends(get_db_conn), user=Depends(_rider)):
    return await _svc(conn).set_duty(_uid(user), payload.status)


@router.get("/rider/routes/today")
async def rider_today_route(
    date: str | None = Query(default=None),
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).routes_today(_uid(user), date)


@router.post("/rider/stops/{stop_id}/complete")
async def rider_complete_stop(
    stop_id: str,
    payload: RiderPodIn,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
    idem: str | None = Header(default=None, alias="Idempotency-Key"),
):
    body = payload.model_dump(exclude_none=True, mode="json")
    if idem and not body.get("idempotency_key"):
        body["idempotency_key"] = idem.strip()
    return await _svc(conn).complete_stop(_uid(user), stop_id, body)


@router.post("/rider/stops/{stop_id}/fail")
async def rider_fail_stop(
    stop_id: str,
    payload: RiderFailIn,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).fail_stop(_uid(user), stop_id, payload.reason_code, payload.note)


@router.post("/rider/stops/{stop_id}/cancel")
async def rider_cancel_stop(
    stop_id: str,
    payload: RiderCancelIn,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).cancel_stop(
        _uid(user),
        stop_id,
        payload.cancel_otp,
        payload.reason,
        payload.note,
    )


@router.get("/rider/customers/{customer_id}/history")
async def rider_customer_history(
    customer_id: str,
    limit: int = Query(default=30, ge=1, le=50),
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).customer_history(_uid(user), customer_id, limit=limit)


@router.post("/rider/stops/{stop_id}/pin")
async def rider_update_stop_pin(
    stop_id: str,
    payload: RiderPinIn,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).update_stop_pin(_uid(user), stop_id, payload.lat, payload.lng)


@router.post("/rider/customers/{customer_id}/payment-days")
async def rider_record_payment_days(
    customer_id: str,
    payload: RiderPaymentDaysIn,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    from app.services.vendor_service import VendorService  # noqa: PLC0415
    rider = await _svc(conn)._get_rider(_uid(user))
    vendor_id = rider.get("assigned_vendor_id")
    if not vendor_id:
        from app.core.errors import ValidationError  # noqa: PLC0415
        raise ValidationError("Rider is not assigned to a vendor.", {})
    return await VendorService(conn).record_payment_days(
        vendor_id,
        customer_id,
        payload.model_dump(mode="json"),
        actor_id=_uid(user),
        actor_role="rider",
    )


@router.get("/rider/customers")
async def rider_vendor_customers(
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).list_vendor_customers(_uid(user))


@router.post("/rider/counter-sale", status_code=201)
async def rider_record_counter_sale(
    payload: RiderCounterSaleIn,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).record_counter_sale(_uid(user), payload.model_dump(mode="json"))


@router.post("/rider/customers/{customer_id}/quick-order", status_code=201)
async def rider_create_quick_order(
    customer_id: str,
    payload: RiderQuickOrderIn,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).create_quick_order(_uid(user), customer_id, payload.model_dump(mode="json"))


@router.post("/rider/customers/{customer_id}/collect-empties")
async def rider_collect_empties(
    customer_id: str,
    payload: RiderCollectEmptiesIn,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
    idem: str | None = Header(default=None, alias="Idempotency-Key"),
):
    data = payload.model_dump(mode="json")
    if idem and not data.get("idempotency_key"):
        data["idempotency_key"] = idem
    return await _svc(conn).collect_empties(_uid(user), customer_id, data)


@router.get("/rider/money")
async def rider_money_pos(
    date: str | None = None,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).money_pos(_uid(user), date=date)


@router.post("/rider/money/collect")
async def rider_collect_dues_cash(
    payload: RiderCollectDuesIn,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
    idem: str | None = Header(default=None, alias="Idempotency-Key"),
):
    return await _svc(conn).collect_dues(
        _uid(user),
        customer_id=payload.customer_id.strip(),
        amount_paise=payload.amount_paise,
        request_id=(payload.request_id or "").strip() or None,
        verification_code=(payload.verification_code or "").strip() or None,
        note=payload.note,
        idem_key=(idem or payload.idempotency_key or "").strip() or None,
    )


@router.post("/rider/sync")
async def rider_sync_outbox(
    payload: SyncIn,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).sync_batch(
        _uid(user),
        [i.model_dump() for i in payload.items],
    )


@router.get("/rider/cash-declaration/preview")
async def rider_cash_declaration_preview(
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).cash_declaration_preview(_uid(user))


@router.post("/rider/cash-declaration", status_code=201)
async def rider_submit_cash_declaration(
    payload: RiderCashDeclarationIn,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).submit_cash_declaration(
        _uid(user),
        declared_paise=payload.declared_paise,
        note=payload.note,
        duty_off=payload.duty_off,
    )


@router.get("/rider/earnings")
async def rider_earnings(
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    return await _svc(conn).earnings(_uid(user))


