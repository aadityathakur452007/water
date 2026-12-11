"""Public catalog routes. Rates/hours come from settings (B1: app.core.config)."""
import datetime as dt
import uuid

from fastapi import APIRouter, Depends, Query, Request
from pydantic import BaseModel, Field

from app.api.auth_deps import get_optional_user
from app.api.caching import cached
from app.api.deps import get_db_conn, get_settings
from app.core import memo
from app.core.errors import ValidationError
from app.schemas.catalog import CatalogOut, SkuOut

router = APIRouter(tags=["catalog"])

_PINCODE_RE = r"^[1-9]\d{5}$"
_HOURS_DEFAULT = "08:00-20:00, all days"
WINDOW_HORIZON_DAYS = 30
# Matches the ETag freshness window below: repeat reads are a dict hit, not a
# Worker recompute. workers.dev has no zone Cache Rule, so the isolate memo is
# what actually keeps these routes off the hot path.
_PUBLIC_TTL_S = 300


def _prefixes() -> list[str]:
    raw = getattr(get_settings(), "serviceable_prefixes", None)
    if raw is None:
        from app.core.worker_env import env_get  # noqa: PLC0415 (request env first)

        raw = env_get("SERVICEABLE_PREFIXES", "")
    if isinstance(raw, str):
        return [p.strip() for p in raw.split(",") if p.strip()]
    return [str(p).strip() for p in raw if str(p).strip()]


def _is_serviceable(pincode: str) -> bool:
    prefixes = _prefixes()
    return not prefixes or any(pincode.startswith(p) for p in prefixes)


@router.get("/catalog")
async def get_catalog(
    request: Request,
    conn=Depends(get_db_conn),
    user: dict | None = Depends(get_optional_user),
) -> object:
    if not isinstance(user, dict):
        body = memo.get("catalog")
        if body is not None:
            return cached(body, request)  # type: ignore[arg-type]

    from app.repositories.config_repo import ConfigRepo  # noqa: PLC0415

    s = get_settings()
    cfg = await ConfigRepo(conn).runtime_config()
    if isinstance(user, dict):
        from app.repositories.customer_rate_repo import get_catalog_context  # noqa: PLC0415

        base = {
            "refill": cfg["refill"],
            "container": cfg["container"],
            "deposit": cfg["deposit"],
        }
        uid = str(user.get("id") or "")
        eff, supports_refill = await get_catalog_context(conn, uid, base)
        daily_limit = cfg["daily_jar_limit"]
        try:
            from app.db_schema import user_columns  # noqa: PLC0415

            if "daily_jar_limit" in await user_columns(conn):
                urow = (await conn.execute(
                    "SELECT daily_jar_limit FROM users WHERE id = ?", (uid,)
                )).fetchone()
                if urow is not None and urow["daily_jar_limit"] is not None:
                    daily_limit = int(urow["daily_jar_limit"])
        except Exception:
            pass
        skus = [SkuOut(id="container", price_paise=eff["container"])]
        if supports_refill:
            skus.insert(0, SkuOut(id="refill", price_paise=eff["refill"]))
        user_body = CatalogOut(
            skus=skus,
            deposit_per_jar=cfg["deposit"],
            cap_charge=cfg["cap"],
            damage_charge=cfg["damage"],
            cod_max_paise=cfg["cod_max"],
            hold_block_limit=cfg["hold_block_limit"],
            rate_min_paise=cfg["rate_min"],
            rate_max_paise=cfg["rate_max"],
            daily_jar_limit=daily_limit,
            hours=str(getattr(s, "business_hours", _HOURS_DEFAULT)),
            holidays=list(getattr(s, "holidays", None) or []),
        ).model_dump(mode="json")
        return cached(user_body, request, private=True)  # type: ignore[arg-type]

    # Phase 8 §8.5: cached 5 min + ETag, invalidated on admin config patch.
    body = CatalogOut(
        skus=[
            SkuOut(id="refill", price_paise=cfg["refill"]),
            SkuOut(id="container", price_paise=cfg["container"]),
        ],
        deposit_per_jar=cfg["deposit"],
        cap_charge=cfg["cap"],
        damage_charge=cfg["damage"],
        cod_max_paise=cfg["cod_max"],
        hold_block_limit=cfg["hold_block_limit"],
        rate_min_paise=cfg["rate_min"],
        rate_max_paise=cfg["rate_max"],
        daily_jar_limit=cfg["daily_jar_limit"],
        hours=str(getattr(s, "business_hours", _HOURS_DEFAULT)),
        holidays=list(getattr(s, "holidays", None) or []),
    ).model_dump(mode="json")
    memo.set("catalog", body, _PUBLIC_TTL_S)
    return cached(body, request)  # type: ignore[arg-type]


# 014: all-days delivery — Sundays serviceable, holidays still skip.
def _next_serviceable_day(day: dt.date | None) -> dt.date:
    holidays = set(getattr(get_settings(), "holidays", None) or [])
    d = day or dt.date.today()
    while d.isoformat() in holidays:
        d += dt.timedelta(days=1)
    return d


@router.get("/windows")
async def get_windows(request: Request, date: dt.date | None = None,
                pincode: str | None = Query(default=None, pattern=_PINCODE_RE)):
    # Bounded cache cardinality: past dates normalize to today, anything
    # beyond the booking horizon is rejected (audit P1-10).
    today = dt.date.today()
    day_in = date or today
    if day_in < today:
        day_in = today
    if day_in > today + dt.timedelta(days=WINDOW_HORIZON_DAYS):
        raise ValidationError(
            f"Choose a delivery date within the next {WINDOW_HORIZON_DAYS} days.",
            {"date": day_in.isoformat()},
        )
    day = _next_serviceable_day(day_in)
    key = f"windows:{day.isoformat()}:{pincode or '-'}"
    body = memo.get(key)
    if body is not None:
        return cached(body, request)  # type: ignore[arg-type]
    if pincode is not None and not _is_serviceable(pincode):
        body = {"date": day.isoformat(), "windows": [], "serviceable": False,
                "lead_capture": True}
    else:
        slots = []
        for h in range(8, 20):
            for m in (0, 30):
                eh, em = (h, 30) if m == 0 else (h + 1, 0)
                slots.append({"start": f"{h:02d}:{m:02d}", "end": f"{eh:02d}:{em:02d}",
                              "capacity_left": None})
        body = {"date": day.isoformat(), "windows": slots, "serviceable": True}
    memo.set(key, body, _PUBLIC_TTL_S)
    return cached(body, request)  # type: ignore[arg-type]


@router.get("/serviceability")
def check_serviceability(request: Request, pincode: str = Query(pattern=_PINCODE_RE)):
    key = f"serviceability:{pincode}"
    body = memo.get(key)
    if body is None:
        body = {"serviceable": _is_serviceable(pincode), "pincode": pincode}
        memo.set(key, body, _PUBLIC_TTL_S)
    return cached(body, request)  # type: ignore[arg-type]


class LeadIn(BaseModel):
    phone: str = Field(min_length=10, max_length=16)
    pincode: str = Field(pattern=_PINCODE_RE)
    lat: float | None = None
    lng: float | None = None


@router.post("/leads", status_code=201)
async def capture_lead(payload: LeadIn, conn=Depends(get_db_conn)):
    """Unserved-pincode lead capture (windows returns lead_capture:true into
    this table). Public by design; rows are human-triaged, never auto-acted on."""
    lid = uuid.uuid4().hex
    await conn.execute(
        "INSERT INTO leads(id, phone, pincode, lat, lng, source, created_at)"
        " VALUES (?, ?, ?, ?, ?, 'windows', ?)",
        (lid, payload.phone.strip(), payload.pincode,
         payload.lat, payload.lng,
         dt.datetime.now(dt.timezone.utc).isoformat()),
    )
    conn.commit()
    return {"id": lid}
