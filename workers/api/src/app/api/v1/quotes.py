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
    from app.core.errors import ValidationError  # noqa: PLC0415
    from app.repositories.customer_rate_repo import (  # noqa: PLC0415
        db_money_rates,
        resolve_customer_pricing,
    )
    from app.repositories.ledger_repo import LedgerRepo  # noqa: PLC0415

    s = get_settings()
    mr = await db_money_rates(conn)
    deposit_paid = 0
    held_jars = 0
    eff_e = 0
    eff_max = MAX_JARS_PER_QUOTE
    if isinstance(user, dict):
        if str(user.get("role") or "") == "user" and _hrole(user) not in ("head", "manager"):
            raise HouseholdForbiddenError(
                message="Your household role does not permit creating quotes.",
                details={"role": _hrole(user), "required": ["head", "manager"]},
            )
        uid = _eid(user)
        if str(user.get("role") or "") == "user":
            from app.repositories.jar_limit_repo import JarLimitRepo  # noqa: PLC0415

            _, daily_limit = await JarLimitRepo(conn).get_office_and_limit(uid)
            eff_max = max(MAX_JARS_PER_QUOTE, min(100, daily_limit))
        resolved = await resolve_customer_pricing(conn, uid)
        eff_rates = {
            "container": int(resolved["sell_paise"]),
            "deposit": int(mr["deposit"]),
        }
        try:
            led = await LedgerRepo(conn).get(uid)
            held_jars = max(0, int(led.get("held", 0)))
            if int(mr["deposit"]) > 0 and uid:
                deposit_paid = max(0, int(led.get("deposit_paid", 0)) - int(led.get("deposit_refunded", 0)))
        except Exception:
            held_jars = 0
            deposit_paid = 0
        eff_e = int(payload.e)
        if eff_e > held_jars:
            raise ValidationError(
                message="Returned empties cannot exceed jars on hold.",
                details={"e": eff_e, "held": held_jars},
            )
    else:
        eff_rates = {
            "container": int(mr.get("public_container", mr["container"])),
            "deposit": int(mr["deposit"]),
        }
        # Anonymous quotes force e=0 (REQ-A11).
        eff_e = 0
    q = pricing.compute_quote(
        [{"sku": i.sku, "qty": i.qty} for i in payload.items],
        eff_e,
        eff_rates,
        address_id=payload.address_id,
        window_start=payload.window_start,
        # Single source of truth: pricing.RATE_VERSION (Settings has no
        # rate_version field; order_service compares against the constant).
        rate_version=pricing.RATE_VERSION,
        deposit_already_paid_paise=deposit_paid,
    )
    if q["n_total"] > eff_max:
        raise OverLimitError(
            message=f"Maximum {eff_max} jars per order. For larger (tanker) requirements, please contact support.",
            details={"n": q["n_total"], "max": eff_max},
        )
    extra_max = max(0, held_jars - min(q["n_total"], held_jars)) if isinstance(user, dict) else 0
    ttl = int(getattr(s, "quote_ttl_minutes", 15))
    return QuoteOut(
        water_bill=q["water_bill"],
        deposit_due=q["deposit_due"],
        cap_note=q["cap_note"],
        total=q["total"],
        quote_hash=q["quote_hash"],
        rate_version=q["rate_version"],
        expires_at=datetime.now(timezone.utc) + timedelta(minutes=ttl),
        held_jars=held_jars,
        extra_max=extra_max,
    )
