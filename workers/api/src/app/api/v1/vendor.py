"""Vendor router: thin HTTP boundary (parse, validate DTO, map to service).

Bare paths — mounted under ``/v1`` by the integrator (this slice must NOT touch
app/main.py). Every route is behind ``require_role('vendor')`` (ssdlc: authz on
every endpoint, actor from the session, never the body).
"""

from fastapi import APIRouter, Depends, Header, Query
from pydantic import BaseModel, ConfigDict, Field
from typing import Any, Literal

from app.api.auth_deps import require_role
from app.api.deps import get_db_conn
from app.services.vendor_service import VendorService

router = APIRouter(tags=["vendor"])

_vendor = require_role("vendor")  # module-level so tests can override this exact dep


from app.core.http_utils import require_idempotency_key as _require_idem, user_id as _uid


def _svc(conn) -> VendorService:
    return VendorService(conn)


class DutyIn(BaseModel):
    on: bool
    declared_paise: int | None = Field(default=None, ge=0, le=100_000_000)
    note: str = Field(default="", max_length=500)


class TripleIn(BaseModel):
    fulls_given: int = Field(ge=0, le=100)
    empties_back: int = Field(ge=0, le=100)
    cash: int = Field(ge=0, default=0)
    upi: int = Field(ge=0, default=0)
    caps_missing: int = Field(ge=0, le=100, default=0)
    tendered: int | None = Field(ge=0, default=None)
    change_given: int | None = Field(ge=0, default=None)
    seal_ok: bool | None = None
    damaged_empties: int = Field(ge=0, le=100, default=0)
    empty_condition: str | None = None
    version: int


class FailStopIn(BaseModel):
    reason_code: str = Field(min_length=1, max_length=50)
    note: str = Field(default="", max_length=500)


class PodIn(BaseModel):
    delivery_otp: str = ""
    empties_count: int = Field(ge=0, le=100, default=0)
    cash: int = Field(ge=0, default=0)
    seal_ok: bool | None = None
    lat: float | None = None
    lng: float | None = None
    fulls_given: int | None = Field(ge=0, le=100, default=None)
    damaged_empties: int = Field(ge=0, le=100, default=0)
    caps_missing: int = Field(ge=0, le=100, default=0)
    empty_condition: str | None = None
    unpaid_today: bool = False


class SyncItemIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    stop_id: str = Field(min_length=1, max_length=64)
    pod: bool = False
    delivery_otp: str = Field(default="", max_length=8)
    empties_count: int = Field(ge=0, le=100, default=0)
    cash: int = Field(ge=0, le=10_000_000, default=0)
    cash_amount: int = Field(ge=0, le=10_000_000, default=0)
    seal_ok: bool | None = None
    lat: float | None = None
    lng: float | None = None
    fulls_given: int | None = Field(ge=0, le=100, default=None)
    empties_back: int = Field(ge=0, le=100, default=0)
    upi: int = Field(ge=0, le=10_000_000, default=0)
    caps_missing: int = Field(ge=0, le=100, default=0)
    tendered: int | None = Field(ge=0, le=10_000_000, default=None)
    change_given: int | None = Field(ge=0, le=10_000_000, default=None)
    damaged_empties: int = Field(ge=0, le=100, default=0)
    empty_condition: str | None = Field(default=None, max_length=32)
    version: int | None = Field(ge=0, default=None)
    idempotency_key: str = Field(default="", max_length=128)
    unpaid_today: bool = False


class SyncIn(BaseModel):
    # Phase 8 §8.2: hard cap 200 items per flush; clients page at 100
    # (server processes per-stop txns — one giant batch would hold the
    # D1 single writer for the whole queue).
    items: list[SyncItemIn] = Field(max_length=200)


class VerifyIn(BaseModel):
    agree: bool
    note: str = ""


class QualityCheckIn(BaseModel):
    agree: bool
    check: str = ""
    note: str = ""


class ProfileIn(BaseModel):
    name: str | None = Field(default=None, max_length=500)
    phone: str | None = Field(default=None, max_length=500)
    address: str | None = Field(default=None, max_length=500)
    hours: str | None = Field(default=None, max_length=500)


class SlotsIn(BaseModel):
    slots: dict[str, bool]


@router.post("/vendor/duty")
async def set_duty(payload: DutyIn, conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).duty(
        _uid(user),
        payload.on,
        declared_paise=payload.declared_paise,
        note=payload.note,
    )


@router.get("/vendor/routes/today")
async def routes_today(date: str | None = None, conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).today_route(_uid(user), date)


# 015: placed pool for the Pull button (simple, no geo/auto-assign).
# 016: zone-scoped — vendor sees only their zones' placed orders.
class ReceiptMarkIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    stop_ids: list[str] = Field(min_length=1, max_length=200)
    state: Literal["sent", "dismissed"]


@router.post("/vendor/stops/receipts/mark")
async def mark_whatsapp_receipts(
    payload: ReceiptMarkIn,
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    return await _svc(conn).mark_receipt_state(_uid(user), payload.stop_ids, payload.state)


@router.get("/vendor/placed")
async def placed_orders(limit: int = Query(default=20, ge=1, le=50),
                 conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).placed_pool(_uid(user), limit)


# Phase 2: the Pull button made real — self-assign one zone-scoped placed
# order (placed→accepted→picked→packed→assigned, route+stop created, PoD
# code minted). Zone/capacity gates inside are the pool enforcement.
@router.post("/vendor/placed/{order_id}/accept")
async def accept_placed_order(order_id: str, conn=Depends(get_db_conn), user=Depends(_vendor)):
    from app.services.dispatch_service import vendor_accept_order  # noqa: PLC0415 (lazy, cycle-safe)

    return await vendor_accept_order(conn, order_id, _uid(user))


@router.get("/vendor/stops/{stop_id}")
async def get_stop(stop_id: str, conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).get_stop(_uid(user), stop_id)


@router.post("/vendor/stops/{stop_id}/triple")
async def commit_triple(stop_id: str, payload: TripleIn,
                 conn=Depends(get_db_conn), user=Depends(_vendor),
                 idem: str | None = Header(default=None, alias="Idempotency-Key")):
    return await _svc(conn).triple_commit(
        _uid(user), stop_id, payload.model_dump(mode="json"), _require_idem(idem))


@router.post("/vendor/stops/{stop_id}/pod")
async def complete_pod(stop_id: str, payload: PodIn, conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).pod_complete(_uid(user), stop_id, payload.model_dump(exclude_none=True, mode="json"))


@router.post("/vendor/stops/{stop_id}/fail")
async def fail_stop(stop_id: str, payload: FailStopIn, conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).fail_stop(_uid(user), stop_id, payload.reason_code, payload.note)


class CashIn(BaseModel):
    amount: int = Field(ge=0)


# F2: doorstep cash → money truth (mark_paid_cash + dues reconcile).
# Dedupe is deterministic on (stop, amount) server-side — no client key.
@router.post("/vendor/stops/{stop_id}/cash")
async def post_cash(stop_id: str, payload: CashIn,
             conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).cash_post(_uid(user), stop_id, int(payload.amount))


@router.post("/vendor/sync")
async def sync_batch(payload: SyncIn, conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).sync_batch(_uid(user), [i.model_dump(exclude_unset=True) for i in payload.items])


@router.get("/vendor/earnings")
async def earnings(shift: str | None = None, conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).earnings(_uid(user), shift)


@router.get("/vendor/profile")
async def get_profile(conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).profile_get(_uid(user))


@router.patch("/vendor/profile")
async def save_profile(payload: ProfileIn, conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).profile_save(
        _uid(user), payload.model_dump(exclude_unset=True, mode="json"))


@router.get("/vendor/slots")
async def get_slots(conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).slots_get(_uid(user))


@router.put("/vendor/slots")
async def set_slots(payload: SlotsIn, conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).slots_set(_uid(user), payload.slots)


@router.get("/vendor/customers")
async def vendor_customers(date: str | None = None,
                     conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).today_customers(_uid(user), date)


class VendorAddCustomerIn(BaseModel):
    name: str = Field(min_length=2, max_length=100)
    phone: str = Field(min_length=10, max_length=16)
    address: str = Field(default="", max_length=300)
    pincode: str = Field(default="", max_length=10)
    container_paise: int | None = Field(default=None, ge=2000, le=10000)
    opening_held: int = Field(default=0, ge=0, le=50)
    opening_dues_paise: int = Field(default=0, ge=0, le=500000)
    start_subscription: bool = False
    is_office: bool = False
    schedule_type: str = Field(default="daily", pattern=r"^(daily|alternate)$")
    sub_qty: int = Field(default=1, ge=1, le=100)
    sub_sku_mix: str = Field(default="container", max_length=24)
    billing_cycle: str = Field(default="monthly", max_length=16)
    initial_paid_days: int = Field(default=0, ge=0, le=365)


@router.post("/vendor/customers", status_code=201)
async def vendor_add_customer(payload: VendorAddCustomerIn,
                              conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).add_customer(_uid(user), payload.model_dump(mode="json"))


class VendorEditCustomerIn(BaseModel):
    name: str | None = Field(default=None, min_length=2, max_length=100)
    phone: str | None = Field(default=None, max_length=20)
    address: str | None = Field(default=None, max_length=300)
    pincode: str | None = Field(default=None, max_length=10)


@router.patch("/vendor/customers/{customer_id}")
async def vendor_edit_customer(customer_id: str, payload: VendorEditCustomerIn,
                               conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).edit_customer(
        _uid(user), customer_id, payload.model_dump(exclude_unset=True),
    )


class VendorCustomerRateIn(BaseModel):
    container_paise: int = Field(ge=2000, le=10000)


@router.patch("/vendor/customers/{customer_id}/rate")
async def vendor_set_customer_rate(customer_id: str, payload: VendorCustomerRateIn,
                                   conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).set_customer_rate(
        _uid(user), customer_id, payload.container_paise,
    )


class CollectDuesIn(BaseModel):
    amount_paise: int | None = Field(default=None, ge=1, le=10000000)


class DailyDeliveryMarkIn(BaseModel):
    delivered: bool = True
    fulls_given: int = Field(default=1, ge=0, le=50)
    empties_returned: int = Field(default=0, ge=0, le=50)
    paid_today: bool = True
    cash_paise: int = Field(default=0, ge=0, le=10000000)


class PaymentDaysIn(BaseModel):
    days_paid: int = Field(default=0, ge=0, le=365)
    cash_paise: int = Field(default=0, ge=0, le=10000000)
    billing_cycle: str | None = Field(default=None, max_length=16)
    settle_dues: bool = True


@router.delete("/vendor/customers/{customer_id}")
async def vendor_delete_customer(customer_id: str,
                                 conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).delete_customer(_uid(user), customer_id)


@router.post("/vendor/customers/{customer_id}/collect-dues")
async def vendor_collect_customer_dues(customer_id: str, payload: CollectDuesIn,
                                       conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).collect_customer_dues(_uid(user), customer_id, payload.amount_paise)


@router.post("/vendor/customers/{customer_id}/daily-delivery")
async def vendor_mark_daily_delivery(customer_id: str, payload: DailyDeliveryMarkIn,
                                     conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).mark_daily_delivery(_uid(user), customer_id, payload.model_dump(mode="json"))


@router.post("/vendor/customers/{customer_id}/payment-days")
async def vendor_record_payment_days(customer_id: str, payload: PaymentDaysIn,
                                     conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).record_payment_days(_uid(user), customer_id, payload.model_dump(mode="json"))


class SubscriptionUpsertIn(BaseModel):
    status: str = Field(default="active", pattern=r"^(active|paused|canceled|cancelled)$")
    qty: int = Field(default=1, ge=1, le=100)
    schedule_type: str = Field(default="daily", pattern=r"^(daily|alternate)$")
    sku_mix: str = Field(default="container", max_length=24)
    billing_cycle: str = Field(default="monthly", pattern=r"^(daily|weekly|15_days|monthly)$")
    billing_mode: str = Field(default="monthly_postpaid", pattern=r"^(per_delivery|monthly_prepaid|monthly_postpaid)$")
    paid_days: int = Field(default=0, ge=0, le=365)


class SheetCustomerEntryIn(BaseModel):
    customer_id: str = Field(min_length=1, max_length=64)
    delivery_qty: int = Field(default=0, ge=0, le=50)
    extra_qty: int = Field(default=0, ge=0, le=50)
    sku: str = Field(default="container_20l", max_length=24)
    empties_returned: int = Field(default=0, ge=0, le=50)
    payment_mode: str = Field(default="cash", pattern=r"^(cash|upi|udhaar|advance)$")
    collected_paise: int = Field(default=0, ge=0, le=10000000)
    dues_collected_paise: int = Field(default=0, ge=0, le=10000000)
    note: str = Field(default="", max_length=300)


class SheetGuestEntryIn(BaseModel):
    sale_kind: str = Field(default="guest_order", pattern=r"^(guest_order|extra_order|extra_jars)$")
    customer_id: str | None = Field(default=None, max_length=64)
    customer_label: str = Field(default="", max_length=100)
    sku: str = Field(default="container_20l", max_length=24)
    qty: int = Field(ge=1, le=100)
    empties_returned: int = Field(default=0, ge=0, le=100)
    unit_paise: int | None = Field(default=None, ge=2000, le=10000)
    payment_mode: str = Field(default="cash", pattern=r"^(cash|upi|udhaar)$")
    collected_paise: int | None = Field(default=None, ge=0, le=10000000)
    note: str = Field(default="", max_length=300)
    idempotency_key: str | None = Field(default=None, max_length=80)


class DailySheetCommitIn(BaseModel):
    date: str | None = Field(default=None, max_length=16)
    customer_entries: list[SheetCustomerEntryIn] = Field(default_factory=list)
    guest_entries: list[SheetGuestEntryIn] = Field(default_factory=list)


@router.put("/vendor/customers/{customer_id}/subscription")
async def vendor_upsert_customer_subscription(
    customer_id: str,
    payload: SubscriptionUpsertIn,
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    return await _svc(conn).upsert_customer_subscription(
        _uid(user), customer_id, payload.model_dump(mode="json"),
    )


@router.get("/vendor/daily-sheet")
async def vendor_daily_sheet(
    date: str | None = Query(default=None, max_length=16),
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    return await _svc(conn).get_daily_sheet(_uid(user), date)


@router.post("/vendor/daily-sheet/commit")
async def vendor_commit_daily_sheet(
    payload: DailySheetCommitIn,
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    return await _svc(conn).commit_daily_sheet(
        _uid(user), payload.model_dump(mode="json"),
        actor_id=_uid(user), actor_role="vendor",
    )


@router.get("/vendor/analytics")
async def vendor_analytics(
    days: int = Query(default=7, ge=7, le=30),
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    return await _svc(conn).analytics_dashboard(_uid(user), days)


@router.get("/vendor/complaints")
async def vendor_complaints(limit: int = Query(default=100, ge=1, le=200),
                     cursor: str = Query(default=""),
                     conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).vendor_complaints(_uid(user), limit, cursor)


@router.get("/vendor/quality")
async def vendor_quality(limit: int = Query(default=100, ge=1, le=200),
                  cursor: str = Query(default=""),
                  conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).vendor_quality(_uid(user), limit, cursor)


@router.post("/complaints/{complaint_id}/verify")
async def verify_complaint(complaint_id: str, payload: VerifyIn,
                     conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).verify_complaint(_uid(user), complaint_id, payload.agree, payload.note)


@router.post("/quality/{incident_id}/vendor-check")
async def vendor_check_quality(incident_id: str, payload: QualityCheckIn,
                         conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).vendor_check_quality(
        _uid(user), incident_id, payload.agree, payload.check, payload.note)


# 027 RBAC: read-only own payouts + custody (approve stays admin-only).
@router.get("/vendor/payouts")
async def vendor_payouts(limit: int = Query(default=200, ge=1, le=200),
                  cursor: str = Query(default=""),
                  conn=Depends(get_db_conn), user=Depends(_vendor)):
    return await _svc(conn).payouts_for_vendor(_uid(user), limit, cursor)


class LeaveRequestIn(BaseModel):
    start_date: str = Field(min_length=1, max_length=32)
    end_date: str = Field(min_length=1, max_length=32)
    reason: str = Field(default="", max_length=500)
    cover_vendor_id: str | None = Field(default=None, max_length=64)


class StockoutIn(BaseModel):
    reason: str = Field(default="", max_length=500)


@router.post("/vendor/leaves", status_code=201)
async def request_vendor_leave(payload: LeaveRequestIn, conn=Depends(get_db_conn), user=Depends(_vendor)):
    """Vendor requests planned leave / holidays."""
    return await _svc(conn).request_leave(
        _uid(user), payload.start_date, payload.end_date, payload.reason,
        cover_vendor_id=payload.cover_vendor_id,
    )


@router.get("/vendor/leaves")
async def list_vendor_leaves(conn=Depends(get_db_conn), user=Depends(_vendor)):
    """List own leaves and approval status."""
    return {"data": await _svc(conn).list_leaves(_uid(user))}


@router.post("/vendor/stockout")
async def report_vendor_stockout(payload: StockoutIn = StockoutIn(), conn=Depends(get_db_conn), user=Depends(_vendor)):
    """Emergency SOS: vendor vehicle is out of stock mid-shift; repool remaining stops."""
    return await _svc(conn).stockout(_uid(user), payload.reason)

class RiderCreateIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)
    phone: str = Field(min_length=10, max_length=16,
                       pattern=r"^(\+91|91|0)?[6-9]\d{9}$")
    monthly_pay_paise: int | None = Field(default=None, ge=0, le=100_000_000)
    per_stop_fee_paise: int = Field(default=0, ge=0, le=1_000_000)


class RiderUpdateIn(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=100)
    monthly_pay_paise: int | None = Field(default=None, ge=0, le=100_000_000)
    per_stop_fee_paise: int | None = Field(default=None, ge=0, le=1_000_000)


class VendorCashDeclarationIn(BaseModel):
    declared_paise: int = Field(ge=0, le=100_000_000)
    note: str = Field(default="", max_length=500)


class CashDeclarationReviewIn(BaseModel):
    action: str = Field(pattern=r"^(confirm|dispute)$")
    note: str = Field(default="", max_length=500)


class AssignRiderIn(BaseModel):
    rider_id: str | None = None


@router.post("/vendor/riders", status_code=201)
async def create_vendor_rider(payload: RiderCreateIn, conn=Depends(get_db_conn), user=Depends(_vendor)):
    """Vendor onboards a delivery rider under their agency."""
    return await _svc(conn).create_rider(
        _uid(user),
        payload.name,
        payload.phone,
        monthly_pay_paise=payload.monthly_pay_paise,
        per_stop_fee_paise=payload.per_stop_fee_paise,
    )


@router.get("/vendor/riders")
async def list_vendor_riders(conn=Depends(get_db_conn), user=Depends(_vendor)):
    """List all riders working under this vendor agency."""
    return {"data": await _svc(conn).list_riders(_uid(user))}


@router.patch("/vendor/riders/{rider_id}")
async def update_vendor_rider(
    rider_id: str,
    payload: RiderUpdateIn,
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    """Update a rider's name and pay rates (monthly pay / per-stop fee)."""
    fields = {k: getattr(payload, k) for k in payload.model_fields_set}
    return await _svc(conn).update_rider(_uid(user), rider_id, fields=fields)


@router.get("/vendor/cash-declarations")
async def list_vendor_cash_declarations(
    limit: int = Query(default=50, ge=1, le=200),
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    return await _svc(conn).list_cash_declarations(_uid(user), limit=limit)


@router.post("/vendor/cash-declarations", status_code=201)
async def submit_vendor_cash_declaration(
    payload: VendorCashDeclarationIn,
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    return await _svc(conn).submit_cash_declaration(
        _uid(user),
        declared_paise=payload.declared_paise,
        note=payload.note,
    )


@router.post("/vendor/cash-declarations/{declaration_id}/review")
async def review_rider_cash_declaration(
    declaration_id: str,
    payload: CashDeclarationReviewIn,
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    return await _svc(conn).review_rider_cash_declaration(
        _uid(user),
        declaration_id,
        action=payload.action,
        note=payload.note,
    )


@router.post("/vendor/riders/{rider_id}/code")
async def reissue_vendor_rider_code(rider_id: str, conn=Depends(get_db_conn), user=Depends(_vendor)):
    """Rotate a rider's sign-in code; the previous code stops working at once."""
    return await _svc(conn).reissue_rider_code(_uid(user), rider_id)


@router.delete("/vendor/riders/{rider_id}")
async def delete_vendor_rider(rider_id: str, conn=Depends(get_db_conn), user=Depends(_vendor)):
    """Vendor permanently removes a rider from their fleet."""
    return await _svc(conn).delete_rider(_uid(user), rider_id)


@router.post("/vendor/stops/{stop_id}/cancel-otp")
async def issue_stop_cancel_otp(stop_id: str, conn=Depends(get_db_conn), user=Depends(_vendor)):
    """Vendor issues a 4-digit cancellation OTP for a rider to cancel a stop."""
    return await _svc(conn).issue_stop_cancel_otp(_uid(user), stop_id)


class BulkAssignRiderIn(BaseModel):
    stop_ids: list[str] = Field(min_length=1, max_length=200)
    rider_id: str | None = None


@router.post("/vendor/stops/bulk-assign-rider")
async def bulk_assign_stop_rider(payload: BulkAssignRiderIn, conn=Depends(get_db_conn), user=Depends(_vendor)):
    """Assign multiple pending stops to a rider (or unassign with null) atomically."""
    return await _svc(conn).bulk_assign_rider_to_stops(_uid(user), payload.stop_ids, payload.rider_id)


@router.post("/vendor/stops/{stop_id}/assign-rider")
async def assign_stop_rider(stop_id: str, payload: AssignRiderIn, conn=Depends(get_db_conn), user=Depends(_vendor)):
    """Assign a specific stop to a rider (or unassign with null)."""
    return await _svc(conn).assign_rider_to_stop(_uid(user), stop_id, payload.rider_id)


class DecideExtraRequestIn(BaseModel):
    approve: bool


class DailyLimitIn(BaseModel):
    daily_jar_limit: int = Field(ge=1, le=100)


class OfficeTagIn(BaseModel):
    is_office: bool


@router.post("/vendor/customers/{customer_id}/temp-password")
async def vendor_issue_customer_temp_password(
    customer_id: str,
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    """Issue a 24h temporary password for ANY customer assigned to this vendor."""
    from app.adapters.firebase import get_verifier  # noqa: PLC0415
    from app.services.auth_service import AuthService  # noqa: PLC0415

    svc = AuthService(conn, get_verifier())
    return await svc.issue_temp_password(
        customer_id,
        actor_id=_uid(user),
        vendor_id=_uid(user),
    )


@router.patch("/vendor/customers/{customer_id}/office")
async def set_customer_office(
    customer_id: str,
    payload: OfficeTagIn,
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    """Mark or unmark an assigned customer as an office account."""
    from app.repositories.jar_limit_repo import JarLimitRepo

    return await JarLimitRepo(conn).set_office_flag(
        customer_id,
        payload.is_office,
        vendor_id=_uid(user),
        actor_id=_uid(user),
    )


@router.get("/vendor/extra-requests")
async def list_vendor_extra_requests(conn=Depends(get_db_conn), user=Depends(_vendor)):
    """List pending customer extra-jar requests for this vendor."""
    from app.repositories.jar_limit_repo import JarLimitRepo
    return {"data": await JarLimitRepo(conn).list_vendor_requests(_uid(user))}


@router.post("/vendor/extra-requests/{request_id}/decide")
async def decide_vendor_extra_request(
    request_id: str,
    payload: DecideExtraRequestIn,
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    """Approve or decline a customer's extra-jar request."""
    from app.repositories.jar_limit_repo import JarLimitRepo
    return await JarLimitRepo(conn).decide_request(_uid(user), request_id, payload.approve)


class PinUpdateIn(BaseModel):
    lat: float = Field(ge=-90.0, le=90.0)
    lng: float = Field(ge=-180.0, le=180.0)


@router.get("/vendor/customers/{customer_id}/history")
async def get_vendor_customer_history(
    customer_id: str,
    limit: int = Query(default=30, ge=1, le=50),
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    return await _svc(conn).customer_history(_uid(user), customer_id, limit=limit)


@router.post("/vendor/customers/{customer_id}/pin")
async def update_vendor_customer_pin(
    customer_id: str,
    payload: PinUpdateIn,
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    return await _svc(conn).update_customer_pin(_uid(user), customer_id, payload.lat, payload.lng)


@router.patch("/vendor/customers/{customer_id}/daily-limit")
async def set_customer_daily_limit(
    customer_id: str,
    payload: DailyLimitIn,
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    """Raise or adjust an assigned customer's daily jar limit (1..100)."""
    from app.repositories.jar_limit_repo import JarLimitRepo
    return await JarLimitRepo(conn).set_daily_limit(
        customer_id,
        payload.daily_jar_limit,
        vendor_id=_uid(user),
    )

