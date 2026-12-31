"""Public catalog routes. Rates/hours come from settings (B1: app.core.config)."""
import datetime as dt
import uuid

from fastapi import APIRouter, Depends, Query, Request
from pydantic import BaseModel, Field

from app.api.auth_deps import get_optional_user
from app.api.caching import cached
from app.api.deps import get_db_conn, get_settings
from app.core import memo
from app.core.cms import catalog_cms_fields, load_cms_content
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
    pincode: str | None = Query(default=None, pattern=_PINCODE_RE),
    conn=Depends(get_db_conn),
    user: dict | None = Depends(get_optional_user),
) -> object:
    from app.api.auth_deps import HouseholdForbiddenError  # noqa: PLC0415
    from app.core import edge_cache  # noqa: PLC0415
    from app.core.http_utils import entity_id as _eid, household_role as _hrole  # noqa: PLC0415
    from app.repositories.customer_rate_repo import (  # noqa: PLC0415
        db_money_rates,
        resolve_customer_pricing,
        vendor_pricing,
    )

    if isinstance(user, dict) and str(user.get("role") or "") == "user":
        hh_r = _hrole(user)
        if hh_r == "receiver":
            raise HouseholdForbiddenError(
                message="Your household role does not permit browsing the catalog.",
                details={"role": hh_r, "required": ["head", "manager"]},
            )
        if hh_r in ("head", "manager"):
            s = get_settings()
            uid = _eid(user)
            resolved = await resolve_customer_pricing(conn, uid)
            mr = await db_money_rates(conn)
            cms = catalog_cms_fields(await load_cms_content(conn))
            skus = [SkuOut(id="container", price_paise=int(resolved["sell_paise"]))]
            user_body = CatalogOut(
                skus=skus,
                deposit_per_jar=int(mr["deposit"]),
                cap_charge=int(mr["cap"]),
                hours=str(getattr(s, "business_hours", _HOURS_DEFAULT)),
                holidays=list(getattr(s, "holidays", None) or []),
                **cms,
            ).model_dump(mode="json")
            return cached(user_body, request, private=True)  # type: ignore[arg-type]

    bypass = request.headers.get("x-read-fresh") == "1" or await edge_cache.has_write_fence("pricing:global")
    ep = await edge_cache.get_epoch_kv("pricing:global", env=request.scope.get("env"))
    raw_conn = getattr(conn, "_conn", None)
    scope = 0 if raw_conn is None else id(raw_conn)
    if scope != 0:
        bypass = True
    # Direct unit-test calls without FastAPI DI leave Query(default=None) as FieldInfo.
    pin = pincode if isinstance(pincode, str) and pincode else None

    async def _build_public_catalog() -> dict:
        s = get_settings()
        mr = await db_money_rates(conn)
        sell_paise = int(mr.get("public_container", mr["container"]))
        serviceable = True
        zone_matched: bool | None = None
        if pin:
            serviceable = _is_serviceable(pin)
            has_zones = False
            try:
                has_zones = (await conn.execute(
                    "SELECT 1 FROM zones WHERE active = 1 LIMIT 1"
                )).fetchone() is not None
            except Exception:
                has_zones = False
            if has_zones:
                from app.services.dispatch_service import (  # noqa: PLC0415
                    least_loaded_vendor,
                    lookup_zone_by_pincode,
                )

                zone_id = await lookup_zone_by_pincode(conn, pin)
                picked = await least_loaded_vendor(conn, zone_id) if zone_id else None
                if picked is not None:
                    _, sell_paise = await vendor_pricing(conn, str(picked["vendor_id"]))
                    zone_matched = True
                else:
                    zone_matched = False
                    serviceable = False
        cms = catalog_cms_fields(await load_cms_content(conn))
        return CatalogOut(
            skus=[
                SkuOut(id="container", price_paise=sell_paise),
            ],
            deposit_per_jar=int(mr["deposit"]),
            cap_charge=int(mr["cap"]),
            hours=str(getattr(s, "business_hours", _HOURS_DEFAULT)),
            holidays=list(getattr(s, "holidays", None) or []),
            serviceable=serviceable,
            zone_matched=zone_matched,
            **cms,
        ).model_dump(mode="json")

    cache_key = (
        f"s{scope}:public:catalog:v{ep}:pin:{pin}"
        if pin
        else f"public:catalog:v{ep}"
    )
    body = None if bypass else memo.get(cache_key)
    if body is None:
        body, source = await edge_cache.get_or_load(
            cache_key,
            _build_public_catalog,
            soft_ttl_s=_PUBLIC_TTL_S,
            hard_ttl_s=900.0,
            bypass=bypass,
            write_kv=not bool(pin),
        )
        memo.set(cache_key, body, _PUBLIC_TTL_S)
        if source == "stale-lkg":
            request.state.data_freshness = "stale-cache"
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
