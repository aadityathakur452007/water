"""Quote route: Pydantic boundary validation -> pure pricing service -> 200 quote.

OVER_LIMIT uses an AppError subclass (B1's hierarchy pattern: per-error code +
status_code as class attrs); B1's central handler renders the contract envelope.
Pydantic boundary failures surface via B1's validation handler (400 VALIDATION).
"""
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends

from app.api.auth_deps import get_optional_user
from app.api.deps import get_db_conn, get_settings
from app.core.errors import AppError
from app.repositories.customer_rate_repo import get_effective_rates
from app.schemas.catalog import QuoteIn, QuoteOut
from app.services import pricing

router = APIRouter(tags=["quotes"])

MAX_JARS_PER_QUOTE = 10  # EC-O03 hard stop; tanker-stop policy lives in orders (B3)


class OverLimitError(AppError):
    code = "OVER_LIMIT"
    status_code = 422


@router.post("/quotes", response_model=QuoteOut, status_code=200)
async def create_quote(
    payload: QuoteIn,
    conn=Depends(get_db_conn),
    user: dict | None = Depends(get_optional_user),
) -> QuoteOut:
    from app.api.auth_deps import HouseholdForbiddenError  # noqa: PLC0415
    from app.core.http_utils import entity_id as _eid, household_role as _hrole  # noqa: PLC0415
    from app.repositories.customer_rate_repo import (  # noqa: PLC0415
        default_vendor_pricing,
        resolve_customer_pricing,
    )
    from app.repositories.ledger_repo import LedgerRepo  # noqa: PLC0415

    s = get_settings()
    deposit_paid = 0
    if isinstance(user, dict):
        if str(user.get("role") or "") == "user" and _hrole(user) not in ("head", "manager"):
            raise HouseholdForbiddenError(
                message="Your household role does not permit creating quotes.",
                details={"role": _hrole(user), "required": ["head", "manager"]},
            )
        uid = _eid(user)
        resolved = await resolve_customer_pricing(conn, uid)
        eff_rates = {
            "container": int(resolved["sell_paise"]),
            "deposit": s.deposit_per_jar_paise,
        }
        if s.deposit_per_jar_paise > 0 and uid:
            try:
                led = await LedgerRepo(conn).get(uid)
                deposit_paid = max(0, int(led.get("deposit_paid", 0)) - int(led.get("deposit_refunded", 0)))
            except Exception:
                deposit_paid = 0
    else:
        _, default_sell, legacy_margin = await default_vendor_pricing(conn)
        eff_rates = {
            "container": (default_sell + legacy_margin) or s.rate_container_paise,
            "deposit": s.deposit_per_jar_paise,
        }
    q = pricing.compute_quote(
        [{"sku": i.sku, "qty": i.qty} for i in payload.items],
        payload.e,
        eff_rates,
        address_id=payload.address_id,
        window_start=payload.window_start,
        # Single source of truth: pricing.RATE_VERSION (Settings has no
        # rate_version field; order_service compares against the constant).
        rate_version=pricing.RATE_VERSION,
        deposit_already_paid_paise=deposit_paid,
    )
    if q["n_total"] > MAX_JARS_PER_QUOTE:
        raise OverLimitError(
            message="Maximum 10 jars per order. For larger (tanker) requirements, please contact support.",
            details={"n": q["n_total"], "max": MAX_JARS_PER_QUOTE},
        )
    ttl = int(getattr(s, "quote_ttl_minutes", 15))
    return QuoteOut(
        water_bill=q["water_bill"],
        deposit_due=q["deposit_due"],
        cap_note=q["cap_note"],
        total=q["total"],
        quote_hash=q["quote_hash"],
        rate_version=q["rate_version"],
        expires_at=datetime.now(timezone.utc) + timedelta(minutes=ttl),
    )
