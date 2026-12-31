"""Payments router: thin HTTP boundary (parse, validate DTO, map to service).

Bare paths — mounted under ``/v1`` by the integrator. Webhook has NO session
auth (HMAC only, ssdlc); everything else uses ``get_current_user`` /
``require_active_user`` / ``require_role('admin')``. Actor id/role always come
from the session, never the body (H1).
"""

from fastapi import APIRouter, Depends, Header, Query, Request
from pydantic import BaseModel, Field

from app.adapters.upi import get_provider
from app.api.auth_deps import require_admin_perm, require_household_scope
from app.api.deps import get_db_conn
from app.repositories.ledger_repo import LedgerRepo
from app.repositories.order_repo import OrderRepo
from app.repositories.payment_repo import PaymentRepo
from app.services.payment_service import PaymentService

router = APIRouter(tags=["payments"])

# 045: admin refund writes live in their own router so the customer Worker
# never mounts them (paths unchanged; only the owning surface moves).
admin_router = APIRouter(tags=["payments"])

# Module-level so tests can override this exact dep (same pattern as
# vendor.py `_vendor`): user-money writes are a Head-only surface.
_user = require_household_scope("head")
_user_read = require_household_scope("head", active_only=False)


class UpiIntentIn(BaseModel):
    order_id: str = Field(min_length=1)


class SubscriptionIntentIn(BaseModel):
    subscription_id: str = Field(min_length=1)


class DuesPickupRequestIn(BaseModel):
    amount_paise: int | None = Field(default=None, ge=100, le=10000000)
    note: str | None = Field(default=None, max_length=240)


from app.core.http_utils import entity_id as _eid, require_idempotency_key as _require_idem, user_id as _uid


def _service(conn) -> PaymentService:
    return PaymentService(PaymentRepo(conn), OrderRepo(conn), LedgerRepo(conn), get_provider())


@router.post("/payments/upi-intent", status_code=201)
async def upi_intent(payload: UpiIntentIn, conn=Depends(get_db_conn),
               user=Depends(_user),
               idem: str | None = Header(default=None, alias="Idempotency-Key")):
    return await _service(conn).intent(_eid(user), payload.order_id.strip(), _require_idem(idem))


@router.post("/webhooks/upi")
async def upi_webhook(request: Request, conn=Depends(get_db_conn)):
    raw = await request.body()
    sig = (request.headers.get("X-Razorpay-Signature")
           or request.headers.get("X-UPI-Signature")
           or request.headers.get("X-Signature"))
    return await _service(conn).webhook_ingest(raw, sig)


@router.post("/orders/{order_id}/cod-confirm")
async def cod_confirm(order_id: str, conn=Depends(get_db_conn), user=Depends(_user)):
    return await _service(conn).cod_confirm(_eid(user), order_id)


@router.post("/orders/{order_id}/switch-to-cod")
async def switch_to_cod(order_id: str, conn=Depends(get_db_conn), user=Depends(_user)):
    """Owner-only fallback: convert this unpaid UPI order to COD in place."""
    return await _service(conn).switch_to_cod(_eid(user), order_id)


@router.post("/payments/dues-intent", status_code=201)
async def dues_intent(conn=Depends(get_db_conn), user=Depends(_user),
                idem: str | None = Header(default=None, alias="Idempotency-Key")):
    return await _service(conn).dues_intent(_eid(user), _require_idem(idem))


@router.post("/payments/subscription-intent", status_code=201)
async def subscription_intent(payload: SubscriptionIntentIn, conn=Depends(get_db_conn),
                              user=Depends(_user),
                              idem: str | None = Header(default=None, alias="Idempotency-Key")):
    return await _service(conn).subscription_intent(
        _eid(user), payload.subscription_id.strip(), _require_idem(idem))


@router.post("/billing/dues/request", status_code=201)
async def request_dues_cash_pickup(
    payload: DuesPickupRequestIn | None = None,
    conn=Depends(get_db_conn),
    user=Depends(_user),
    idem: str | None = Header(default=None, alias="Idempotency-Key"),
):
    from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

    body = payload or DuesPickupRequestIn()
    return await DuesCollectionService(conn).request_cash_pickup(
        _eid(user),
        requested_paise=body.amount_paise,
        note=body.note,
        idem_key=_require_idem(idem),
    )


@router.delete("/billing/dues/request/{request_id}")
async def cancel_dues_cash_pickup(
    request_id: str,
    conn=Depends(get_db_conn),
    user=Depends(_user),
):
    from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

    return await DuesCollectionService(conn).cancel_cash_pickup(_eid(user), request_id)


@router.get("/billing/dues")
async def billing_dues(conn=Depends(get_db_conn), user=Depends(_user_read)):
    from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

    uid = _eid(user)
    dues_out = await _service(conn).get_dues(uid)
    status_out = await DuesCollectionService(conn).get_customer_status(uid)
    return {
        **dues_out,
        "cod_only": True,
        "active_request": status_out["active_request"],
        "recent_receipt": status_out["recent_receipt"],
    }


# 014: wallet truth for the app (held + deposit wallet + dues in one call).
# The Flutter ledgerMe() already calls GET /ledger/me — it 404'd before.
@router.get("/ledger/me")
async def ledger_me(conn=Depends(get_db_conn), user=Depends(_user_read)):
    from app.repositories.jar_limit_repo import JarLimitRepo  # noqa: PLC0415
    from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

    uid = _eid(user)
    led = await LedgerRepo(conn).get(uid)
    paid = int(led.get("deposit_paid", 0))
    refunded = int(led.get("deposit_refunded", 0))
    dues_paise = int(led.get("dues", 0))
    limits = JarLimitRepo(conn)
    is_office, daily_limit = await limits.get_office_and_limit(uid)
    bill = await limits.monthly_bill_status(uid, dues_paise)
    status_out = await DuesCollectionService(conn).get_customer_status(uid)
    referral_count = 0
    referral_credits_paise = 0
    try:
        rrow = (await conn.execute(
            "SELECT COUNT(*) AS c, COALESCE(SUM(amount_paise), 0) AS total"
            " FROM referral_credits WHERE referrer_id = ?",
            (uid,),
        )).fetchone()
        if rrow is not None:
            referral_count = int(rrow["c"] or 0)
            referral_credits_paise = int(rrow["total"] or 0)
    except Exception:
        pass
    return {
        "held": int(led.get("held", 0)),
        "deposit_paid": paid,
        "deposit_refunded": refunded,
        "wallet_held": max(0, paid - refunded),
        "dues": dues_paise,
        "advance_paise": int(led.get("advance_paise", 0) or 0),
        "referral_count": referral_count,
        "referral_credits_paise": referral_credits_paise,
        "cod_only": True,
        "is_office": is_office,
        "daily_jar_limit": daily_limit,
        "monthly_bill_paise": bill["monthly_bill_paise"],
        "monthly_due_date": bill["monthly_due_date"],
        "is_overdue": bill["is_overdue"],
        "active_request": status_out["active_request"],
        "recent_receipt": status_out["recent_receipt"],
    }


@router.get("/payments/me")
async def payments_me(limit: int = Query(default=50, ge=1, le=100),
                      conn=Depends(get_db_conn), user=Depends(_user)):
    return {"data": await PaymentRepo(conn).list_user_payments(_eid(user), limit=limit)}


@router.get("/invoices/{order_id}")
async def invoice(order_id: str, conn=Depends(get_db_conn), user=Depends(_user_read)):
    return await _service(conn).get_invoice(_eid(user), order_id)


@admin_router.post("/refunds/{refund_id}/claim")
async def refund_claim(refund_id: str, conn=Depends(get_db_conn), user=Depends(require_admin_perm("refunds.act"))):
    return await _service(conn).claim_refund(_uid(user), refund_id)


@admin_router.post("/refunds/{refund_id}/done")
async def refund_done(refund_id: str, conn=Depends(get_db_conn), user=Depends(require_admin_perm("refunds.act"))):
    return await _service(conn).complete_refund(_uid(user), refund_id, "done")


@admin_router.post("/refunds/{refund_id}/failed")
async def refund_failed(refund_id: str, conn=Depends(get_db_conn), user=Depends(require_admin_perm("refunds.act"))):
    return await _service(conn).complete_refund(_uid(user), refund_id, "failed")
