"""Quote route: Pydantic boundary validation -> pure pricing service -> 200 quote.

OVER_LIMIT uses an AppError subclass (B1's hierarchy pattern: per-error code +
status_code as class attrs); B1's central handler renders the contract envelope.
Pydantic boundary failures surface via B1's validation handler (400 VALIDATION).
"""
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends

from app.api.auth_deps import get_optional_user
from app.api.deps import get_db_conn, get_settings
from app.core.errors import AppError, ValidationError
from app.repositories.config_repo import ConfigRepo
from app.repositories.customer_rate_repo import get_effective_rates, vendor_supports_refill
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
    s = get_settings()
    cfg = await ConfigRepo(conn).runtime_config()
    base_rates = {
        "refill": cfg["refill"],
        "container": cfg["container"],
        "deposit": cfg["deposit"],
    }
    uid = str(user.get("id") or "") if isinstance(user, dict) else ""
    if uid and any(i.sku == "refill" and i.qty > 0 for i in payload.items):
        if not await vendor_supports_refill(conn, uid):
            raise ValidationError(
                message="Your assigned vendor supplies 20L + New Jar only (no refills).",
                details={"code": "VENDOR_NO_REFILL"},
            )
    eff_rates = (
        await get_effective_rates(conn, uid, base_rates)
        if uid
        else base_rates
    )
    deposit_held = 0
    max_jars = max(MAX_JARS_PER_QUOTE, int(cfg.get("daily_jar_limit", MAX_JARS_PER_QUOTE)))
    if uid:
        try:
            from app.repositories.jar_limit_repo import JarLimitRepo  # noqa: PLC0415
            from app.repositories.ledger_repo import LedgerRepo  # noqa: PLC0415

            led = await LedgerRepo(conn).get(uid)
            deposit_held = max(0, int(led.get("deposit_paid", 0)) - int(led.get("deposit_refunded", 0)))
            allowance = await JarLimitRepo(conn).get_daily_allowance(uid, payload.address_id)
            max_jars = max(MAX_JARS_PER_QUOTE, int(allowance.get("daily_limit") or max_jars))
        except Exception:
            deposit_held = 0

    q = pricing.compute_quote(
        [{"sku": i.sku, "qty": i.qty} for i in payload.items],
        payload.e,
        eff_rates,
        address_id=payload.address_id,
        window_start=payload.window_start,
        rate_version=str(getattr(s, "rate_version", pricing.RATE_VERSION)),
        deposit_already_paid_paise=deposit_held,
    )
    if q["n_total"] > max_jars:
        raise OverLimitError(
            message=f"Maximum {max_jars} jars per order. For larger (tanker) requirements, please contact support.",
            details={"n": q["n_total"], "max": max_jars},
        )
    ttl = int(getattr(s, "quote_ttl_minutes", 15))
    return QuoteOut(
        water_bill=q["water_bill"],
        deposit_due=q["deposit_due"],
        cap_note=q["cap_note"],
        total=q["total"],
        quote_hash=q["quote_hash"],
        expires_at=datetime.now(timezone.utc) + timedelta(minutes=ttl),
    )
