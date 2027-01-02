"""Live rider tracking business rules, shard routing, validation, and local DO hub."""

from __future__ import annotations

import asyncio
import base64
import datetime as _dt
import hashlib
import hmac
import json
import logging
import math
import time
from typing import Any

import httpx
from pydantic import BaseModel, Field

from app.core import memo as _memo
from app.core.errors import AppError, ConflictError, NotFoundError, ValidationError
from app.core.ids import new_uuid7
from app.core.time_utils import ist_today_iso, parse_utc_dt, utc_now, utc_now_iso
from app.core.worker_env import env_get
from app.db import WRITE_LOCK
from app.repositories.tracking_repo import TRACKING_CONFIG_DEFAULTS, TrackingRepo

log = logging.getLogger(__name__)

MAX_SPEED_MPS = 38.9  # ~140 km/h jump guard
MAX_CLOCK_FUTURE_S = 120
MAX_CLOCK_PAST_S = 86400
MAX_WS_FRAME_BYTES = 2048
MAX_RATE_STRIKES = 5
_CONFIG_CACHE_TTL_S = 60.0
_config_cache: tuple[float, dict[str, str]] | None = None
_used_tickets: dict[str, float] = {}
_route_plan_cache: dict[str, tuple[float, dict[str, Any]]] = {}
_ROUTE_PLAN_TTL_S = 120.0
_OSRM_MIN_SAVING = 0.95  # auto-optimize only when ≥5% shorter (doc 03 guardrail)


class RateLimitExceededError(AppError):
    code = "RATE_LIMITED"
    status_code = 429


class TrackingNotEligibleError(AppError):
    code = "TRACKING_NOT_ELIGIBLE"
    status_code = 403


class LocationPingIn(BaseModel):
    event_id: str = Field(default_factory=new_uuid7, min_length=4, max_length=64)
    seq: int = Field(ge=0, le=10_000_000, default=1)
    session_id: str | None = Field(default=None, max_length=64)
    active_order_id: str | None = Field(default=None, max_length=64)
    active_order_ids: list[str] = Field(default_factory=list, max_length=50)
    active_stop_id: str | None = Field(default=None, max_length=64)
    lat: float = Field(ge=-90.0, le=90.0)
    lng: float = Field(ge=-180.0, le=180.0)
    accuracy_m: float | None = Field(ge=0.0, le=5000.0, default=10.0)
    heading_deg: float | None = Field(ge=0.0, le=360.0, default=0.0)
    speed_mps: float | None = Field(ge=0.0, le=60.0, default=0.0)
    device_ts: str = Field(min_length=10, max_length=64)
    tracking_state: str = Field(default="transmitting", pattern=r"^(active|transmitting|paused|idle|ended)$")
    connectivity: str = Field(default="online", pattern=r"^(online|reconnecting|buffered|http_fallback|reconnected)$")
    battery_pct: int | None = Field(default=None, ge=0, le=100)
    is_mock: bool = False


class TrackingSessionIn(BaseModel):
    action: str = Field(pattern=r"^(start|stop|pause)$")


class RoutePlanIn(BaseModel):
    """Rider/vendor route-plan request (ADR-358/359).

    stop_ids are candidate pending stops; the server re-validates ownership
    and may silently re-sequence them (auto-optimize, ≥5% saving only).
    rider_id is used only by the vendor surface and is re-checked against
    the vendor's fleet server-side — never trusted from the client.
    """

    origin_lat: float = Field(ge=-90.0, le=90.0)
    origin_lng: float = Field(ge=-180.0, le=180.0)
    stop_ids: list[str] = Field(min_length=1, max_length=25)
    locked_stop_id: str | None = Field(default=None, max_length=64)
    rider_id: str | None = Field(default=None, max_length=64)


class TrackingConfigPatchIn(BaseModel):
    tracking_enabled: bool | None = None
    tracking_window_start_ist: str | None = Field(default=None, pattern=r"^\d{2}:\d{2}$")
    tracking_window_end_ist: str | None = Field(default=None, pattern=r"^\d{2}:\d{2}$")
    tracking_post_window_grace_min: int | None = Field(default=None, ge=0, le=240)
    tracking_moving_interval_s: int | None = Field(default=None, ge=5, le=120)
    tracking_stationary_interval_s: int | None = Field(default=None, ge=15, le=300)
    tracking_distance_filter_m: int | None = Field(default=None, ge=5, le=200)
    tracking_min_ping_interval_s: int | None = Field(default=None, ge=2, le=60)
    tracking_stale_after_s: int | None = Field(default=None, ge=15, le=600)
    tracking_offline_after_s: int | None = Field(default=None, ge=60, le=1800)
    tracking_shard_count: int | None = Field(default=None, ge=1, le=32)
    tracking_d1_flush_s: int | None = Field(default=None, ge=30, le=600)
    map_tile_style_url: str | None = Field(default=None, max_length=300)
    map_raster_tile_url: str | None = Field(default=None, max_length=300)


def reset_tracking_caches() -> None:
    """Test hook for clearing isolate config cache & in-memory shard hub."""
    global _config_cache
    _config_cache = None
    _used_tickets.clear()
    _LOCAL_SHARD_HUB.reset()


async def load_tracking_config(conn) -> dict[str, str]:
    """Read tracking config with 30s isolate TTL memo (bypassed on sqlite test DBs)."""
    global _config_cache
    is_d1 = getattr(conn, "_conn", None) is None
    now = time.monotonic()
    if is_d1:
        cached = _memo.get("tracking_config")
        if isinstance(cached, dict):
            return dict(cached)
        if _config_cache is not None and (now - _config_cache[0]) < _CONFIG_CACHE_TTL_S:
            return dict(_config_cache[1])
    cfg = await TrackingRepo(conn).get_tracking_config()
    if is_d1:
        _config_cache = (now, dict(cfg))
        _memo.set("tracking_config", dict(cfg), 30.0)
    return cfg


def invalidate_tracking_config_cache() -> None:
    global _config_cache
    _config_cache = None
    _memo.invalidate("tracking_config")


def shard_for_vendor(vendor_id: str, shard_count: int) -> int:
    """Deterministic consistent-hash shard index in [0, max(1, shard_count) - 1]."""
    n = max(1, int(shard_count))
    digest = hashlib.sha256(str(vendor_id).encode("utf-8")).digest()
    val = int.from_bytes(digest[:4], "big")
    return val % n


def _parse_hhmm(hhmm: str, fallback: tuple[int, int]) -> int:
    try:
        parts = hhmm.strip().split(":")
        h, m = int(parts[0]), int(parts[1])
        if 0 <= h <= 23 and 0 <= m <= 59:
            return h * 60 + m
    except Exception:
        pass
    return fallback[0] * 60 + fallback[1]


def ist_minutes_now(now_utc: _dt.datetime | None = None) -> int:
    dt = (now_utc or utc_now()) + _dt.timedelta(hours=5, minutes=30)
    return dt.hour * 60 + dt.minute


def evaluate_window(
    cfg: dict[str, str],
    *,
    has_active_stops: bool,
    now_utc: _dt.datetime | None = None,
) -> tuple[bool, str]:
    """Evaluate configurable IST shift window + post-window active-stop grace."""
    start_m = _parse_hhmm(cfg.get("tracking_window_start_ist", "07:45"), (7, 45))
    end_m = _parse_hhmm(cfg.get("tracking_window_end_ist", "12:30"), (12, 30))
    grace_m = max(0, int(cfg.get("tracking_post_window_grace_min", "60") or 60))
    cur_m = ist_minutes_now(now_utc)

    in_primary = start_m <= cur_m <= end_m
    if in_primary:
        return True, "within_shift_window"
    if has_active_stops and end_m < cur_m <= (end_m + grace_m):
        return True, "post_window_grace_active_stops"
    return False, "outside_shift_window"


def haversine_m(a_lat: float, a_lng: float, b_lat: float, b_lng: float) -> float:
    r = 6371000.0
    p1, p2 = math.radians(a_lat), math.radians(b_lat)
    dp = math.radians(b_lat - a_lat)
    dl = math.radians(b_lng - a_lng)
    h = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2.0 * r * math.asin(math.sqrt(min(1.0, h)))


def compute_freshness(
    server_ts: str | None,
    tracking_state: str | None,
    *,
    stale_after_s: int = 120,
    offline_after_s: int = 300,
    now_utc: _dt.datetime | None = None,
) -> tuple[str, int | None]:
    """Classify rider connectivity freshness without hiding stale coordinates."""
    if not server_ts:
        return "offline", None
    dt = parse_utc_dt(server_ts)
    if dt is None:
        return "offline", None
    age_s = max(0, int(((now_utc or utc_now()) - dt).total_seconds()))
    if tracking_state == "ended":
        return "stopped", age_s
    if age_s > offline_after_s:
        return "offline", age_s
    if age_s > stale_after_s:
        return "stale", age_s
    return "live", age_s


def validate_location_event(
    ping: LocationPingIn,
    *,
    rider_id: str,
    vendor_id: str,
    last_state: dict[str, Any] | None = None,
    now_utc: _dt.datetime | None = None,
) -> tuple[dict[str, Any], str]:
    """Validate freshness, sequence ordering, and unreasonable GPS jumps.

    Returns (normalized_event_dict, status) where status is 'accepted',
    'duplicate', or 'jump_ignored'.
    """
    now = now_utc or utc_now()
    dev_dt = parse_utc_dt(ping.device_ts)
    if dev_dt is None:
        raise ValidationError("Invalid device_ts ISO timestamp.", {"device_ts": ping.device_ts})
    skew_s = (dev_dt - now).total_seconds()
    if skew_s > MAX_CLOCK_FUTURE_S:
        raise ValidationError("device_ts is too far in the future.", {"skew_s": round(skew_s, 1)})
    if skew_s < -MAX_CLOCK_PAST_S:
        raise ValidationError("device_ts is stale (>24h).", {"skew_s": round(skew_s, 1)})

    if last_state is not None:
        prev_seq = int(last_state.get("last_seq") or 0)
        same_session = not (
            ping.session_id
            and last_state.get("session_id")
            and str(ping.session_id) != str(last_state.get("session_id"))
        )
        if same_session and ping.seq > 0 and ping.seq <= prev_seq:
            return dict(last_state), "duplicate"
        prev_dt = parse_utc_dt(last_state.get("device_ts"))
        prev_lat = last_state.get("lat")
        prev_lng = last_state.get("lng")
        has_prev_coords = (
            prev_lat is not None
            and prev_lng is not None
            and not (float(prev_lat) == 0.0 and float(prev_lng) == 0.0)
        )
        if prev_dt is not None and has_prev_coords:
            dt_s = (dev_dt - prev_dt).total_seconds()
            if dt_s > 0:
                dist_m = haversine_m(
                    float(prev_lat),
                    float(prev_lng),
                    float(ping.lat),
                    float(ping.lng),
                )
                implied_speed = dist_m / dt_s
                if implied_speed > MAX_SPEED_MPS and float(ping.accuracy_m or 0.0) > 35.0:
                    return dict(last_state), "jump_ignored"

    order_ids = list(
        dict.fromkeys(
            oid
            for oid in [*(ping.active_order_ids or []), ping.active_order_id]
            if isinstance(oid, str) and oid.strip()
        )
    )[:50]
    primary_order_id = ping.active_order_id or (order_ids[0] if order_ids else None)

    lat_r = round(float(ping.lat), 6)
    lng_r = round(float(ping.lng), 6)
    prev_trail: list[list[float]] = []
    if last_state is not None:
        same_sess = not (
            ping.session_id
            and last_state.get("session_id")
            and str(ping.session_id) != str(last_state.get("session_id"))
        )
        if same_sess and isinstance(last_state.get("trail"), list):
            prev_trail = [
                [float(pt[0]), float(pt[1])]
                for pt in last_state["trail"]
                if isinstance(pt, (list, tuple)) and len(pt) >= 2
            ]
    if not (lat_r == 0.0 and lng_r == 0.0):
        if not prev_trail or haversine_m(prev_trail[-1][0], prev_trail[-1][1], lat_r, lng_r) >= 20.0:
            prev_trail.append([lat_r, lng_r])
    trail = prev_trail[-120:]

    server_ts = now.isoformat()
    normalized = {
        "event_id": ping.event_id,
        "seq": int(ping.seq),
        "last_seq": int(ping.seq),
        "rider_id": rider_id,
        "vendor_id": vendor_id,
        "active_order_id": primary_order_id,
        "active_order_ids": order_ids,
        "active_stop_id": ping.active_stop_id,
        "lat": lat_r,
        "lng": lng_r,
        "trail": trail,
        "session_id": ping.session_id,
        "accuracy_m": round(float(ping.accuracy_m or 0.0), 1),
        "heading_deg": round(float(ping.heading_deg or 0.0), 1),
        "speed_mps": round(float(ping.speed_mps or 0.0), 2),
        "device_ts": dev_dt.isoformat(),
        "server_ts": server_ts,
        "tracking_state": ping.tracking_state,
        "connectivity": ping.connectivity,
        "battery_pct": ping.battery_pct,
        "is_mock": bool(ping.is_mock),
    }
    return normalized, "accepted"


# -- Stateless HMAC WS Tickets (60s single-use for Admin BFF -> WS) ------------

class WsSecretNotConfiguredError(AppError):
    code = "WS_SECRET_UNCONFIGURED"
    status_code = 503


_warned_ws_secret = False


def _ws_secret() -> bytes | None:
    """Return HMAC key bytes for WS tickets, or None in prod if unconfigured."""
    global _warned_ws_secret
    secret = env_get("WS_TICKET_SECRET") or env_get("API_SECRET")
    if not secret:
        app_env = (env_get("APP_ENV", "local") or "local").strip().lower()
        if app_env in ("prod", "production", "staging"):
            if not _warned_ws_secret:
                _warned_ws_secret = True
                log.error(
                    "WS_TICKET_SECRET is missing in %s; failing closed on WS tickets. "
                    "Set identical WS_TICKET_SECRET across workers via wrangler secret put.",
                    app_env,
                )
            return None
        secret = "shodasha-local-ws-secret"
    return hashlib.sha256(secret.encode("utf-8")).digest()


def mint_ws_ticket(
    user: dict[str, Any],
    *,
    ttl_s: int = 60,
    vendor_id: str | None = None,
    order_id: str | None = None,
    entity_id: str | None = None,
) -> dict[str, Any]:
    secret_key = _ws_secret()
    if secret_key is None:
        raise WsSecretNotConfiguredError(
            "Live tracking WebSocket tickets are unavailable: WS_TICKET_SECRET is not configured."
        )
    now_s = int(time.time())
    payload: dict[str, Any] = {
        "uid": str(user["id"]),
        "role": str(user["role"]),
        "jti": new_uuid7()[:16],
        "exp": now_s + max(15, min(300, ttl_s)),
    }
    if vendor_id:
        payload["vid"] = str(vendor_id)
    if order_id:
        payload["oid"] = str(order_id)
    if entity_id:
        payload["eid"] = str(entity_id)
    raw = json.dumps(payload, separators=(",", ":"), sort_keys=True).encode("utf-8")
    b64 = base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")
    sig = hmac.new(secret_key, b64.encode("ascii"), hashlib.sha256).hexdigest()
    return {"ticket": f"{b64}.{sig}", "expires_in_s": payload["exp"] - now_s}


def verify_ws_ticket(
    ticket: str,
    *,
    expected_role: str | None = "admin",
    expected_order_id: str | None = None,
    burn: bool = True,
) -> dict[str, Any] | None:
    secret_key = _ws_secret()
    if secret_key is None:
        return None
    if not ticket or "." not in ticket:
        return None
    b64, _, sig = ticket.partition(".")
    expected_sig = hmac.new(secret_key, b64.encode("ascii"), hashlib.sha256).hexdigest()
    if not hmac.compare_digest(expected_sig, sig):
        return None
    pad = "=" * ((4 - len(b64) % 4) % 4)
    try:
        data = json.loads(base64.urlsafe_b64decode(b64 + pad).decode("utf-8"))
    except Exception:
        return None
    now_s = time.time()
    if float(data.get("exp") or 0) < now_s:
        return None
    if expected_role and data.get("role") != expected_role:
        return None
    if expected_order_id and data.get("oid") != expected_order_id:
        return None
    jti = str(data.get("jti") or "")
    if not jti:
        return None
    # Prune expired jtis and prevent replay within the same isolate
    for stale in [k for k, exp in _used_tickets.items() if exp < now_s]:
        _used_tickets.pop(stale, None)
    if burn and jti in _used_tickets:
        return None
    if burn:
        _used_tickets[jti] = float(data["exp"])
    return data


# -- Eligibility & Policy Service ----------------------------------------------

class TrackingService:
    def __init__(self, conn):
        self._conn = conn
        self._repo = TrackingRepo(conn)

    async def evaluate_rider_eligibility(
        self,
        rider_id: str,
        *,
        now_utc: _dt.datetime | None = None,
        require_armed: bool = True,
    ) -> dict[str, Any]:
        cfg = await load_tracking_config(self._conn)
        ctx = await self._repo.get_rider_context(rider_id)
        if ctx is None:
            raise TrackingNotEligibleError("Rider not found.", {"rider_id": rider_id})
        user = ctx["user"]
        if user.get("role") != "rider" or bool(user.get("suspended")):
            raise TrackingNotEligibleError("Rider account is inactive or suspended.", {"rider_id": rider_id})
        vendor_id = user.get("assigned_vendor_id")
        if not vendor_id:
            return self._policy_payload(
                cfg,
                rider_id=rider_id,
                vendor_id=None,
                eligible=False,
                reason="unassigned_vendor",
                duty_status="off_duty",
                tracking_armed=False,
                active_stops=[],
            )

        prof = ctx["profile"] or {"duty_status": "on_duty", "tracking_armed": 1}
        duty_status = str(prof.get("duty_status") or "on_duty")
        # Any on_duty rider is eligible to share GPS during shift hours; if a
        # profile row had tracking_armed=0 from before duty toggle, treat on_duty
        # as armed so Vendor & Admin can always see active riders.
        armed = bool(int(prof.get("tracking_armed") or (1 if duty_status == "on_duty" else 0)))
        stops = ctx["active_stops"]
        stop_count = int(ctx.get("active_stop_count") or len(stops))
        has_stops = stop_count > 0

        if cfg.get("tracking_enabled", "1") != "1":
            eligible, reason = False, "tracking_disabled_by_admin"
        elif duty_status != "on_duty":
            eligible, reason = False, "rider_off_duty"
        elif require_armed and not armed:
            eligible, reason = False, "shift_not_started"
        else:
            in_win, win_reason = evaluate_window(cfg, has_active_stops=has_stops, now_utc=now_utc)
            eligible, reason = in_win, win_reason

        return self._policy_payload(
            cfg,
            rider_id=rider_id,
            vendor_id=str(vendor_id),
            eligible=eligible,
            reason=reason,
            duty_status=duty_status,
            tracking_armed=armed,
            active_stops=stops,
            active_stop_count=stop_count,
        )

    def _policy_payload(
        self,
        cfg: dict[str, str],
        *,
        rider_id: str,
        vendor_id: str | None,
        eligible: bool,
        reason: str,
        duty_status: str,
        tracking_armed: bool,
        active_stops: list[dict[str, Any]],
        active_stop_count: int | None = None,
    ) -> dict[str, Any]:
        shard_count = max(1, int(cfg.get("tracking_shard_count", "2") or 2))
        shard_id = shard_for_vendor(vendor_id, shard_count) if vendor_id else 0
        primary_stop = active_stops[0] if active_stops else None
        active_order_ids = list(
            dict.fromkeys(
                str(s["order_id"])
                for s in active_stops
                if s.get("order_id")
            )
        )
        return {
            "rider_id": rider_id,
            "vendor_id": vendor_id,
            "eligible": eligible,
            "reason": reason,
            "duty_status": duty_status,
            "tracking_armed": tracking_armed,
            "active_stop_count": active_stop_count if active_stop_count is not None else len(active_stops),
            "active_order_id": primary_stop.get("order_id") if primary_stop else None,
            "active_order_ids": active_order_ids,
            "active_stop_id": primary_stop.get("stop_id") if primary_stop else None,
            "shard_id": shard_id,
            "shard_count": shard_count,
            "policy": {
                "enabled": cfg.get("tracking_enabled", "1") == "1",
                "window_start_ist": cfg.get("tracking_window_start_ist", "05:00"),
                "window_end_ist": cfg.get("tracking_window_end_ist", "22:00"),
                "post_window_grace_min": int(cfg.get("tracking_post_window_grace_min", "60") or 60),
                "moving_interval_s": int(cfg.get("tracking_moving_interval_s", "10") or 10),
                "stationary_interval_s": int(cfg.get("tracking_stationary_interval_s", "45") or 45),
                "distance_filter_m": int(cfg.get("tracking_distance_filter_m", "25") or 25),
                "min_ping_interval_s": int(cfg.get("tracking_min_ping_interval_s", "5") or 5),
                "stale_after_s": int(cfg.get("tracking_stale_after_s", "120") or 120),
                "offline_after_s": int(cfg.get("tracking_offline_after_s", "300") or 300),
                "d1_flush_s": int(cfg.get("tracking_d1_flush_s", "30") or 30),
            },
        }

    async def set_session_state(self, rider_id: str, action: str) -> dict[str, Any]:
        if action in ("stop", "pause"):
            ctx = await self._repo.get_rider_context(rider_id)
            prof = (ctx or {}).get("profile") or {}
            pending = int((ctx or {}).get("active_stop_count") or 0)
            if str(prof.get("duty_status") or "") == "on_duty" and pending > 0:
                raise ConflictError(
                    "GPS stays on until today's deliveries are complete.",
                    {"code": "GPS_LOCKED_ACTIVE_ROUTE", "pending_stops": pending},
                )
        if action == "start":
            await self._repo.set_tracking_armed(rider_id, True)
            policy = await self.evaluate_rider_eligibility(rider_id, require_armed=True)
            return policy
        await self._repo.set_tracking_armed(rider_id, False)
        policy = await self.evaluate_rider_eligibility(rider_id, require_armed=True)
        vendor_id = policy.get("vendor_id")
        if vendor_id:
            await _LOCAL_SHARD_HUB.mark_ended(rider_id, str(vendor_id))
            await self._repo.mark_live_status_state(
                rider_id=rider_id,
                tracking_state="ended" if action == "stop" else "paused",
            )
        return policy

    async def ingest_http_ping(
        self,
        rider_id: str,
        ping: LocationPingIn,
        *,
        do_namespace: object | None = None,
    ) -> dict[str, Any]:
        policy = await self.evaluate_rider_eligibility(rider_id, require_armed=False)
        if not policy["eligible"]:
            raise TrackingNotEligibleError(
                f"Live tracking is inactive ({policy['reason']}).",
                {"reason": policy["reason"]},
            )
        vendor_id = str(policy["vendor_id"])
        min_interval = int(policy["policy"]["min_ping_interval_s"])
        shard_id = int(policy["shard_id"])

        # Fan-out set is server truth only (ADR-359 G1): client-supplied
        # active_order_ids are never trusted to widen who receives this
        # rider's location. Intersect with the eligibility policy list.
        policy_order_ids = list(policy.get("active_order_ids") or [])
        merged_order_ids = policy_order_ids[:50]
        if ping.active_order_id and ping.active_order_id not in merged_order_ids:
            ping = ping.model_copy(update={"active_order_id": None})
        update_fields: dict[str, Any] = {}
        if not ping.active_order_id and policy.get("active_order_id"):
            update_fields["active_order_id"] = policy.get("active_order_id")
            update_fields["active_stop_id"] = policy.get("active_stop_id")
        if merged_order_ids and merged_order_ids != list(ping.active_order_ids or []):
            update_fields["active_order_ids"] = merged_order_ids
        if update_fields:
            ping = ping.model_copy(update=update_fields)

        if do_namespace is not None:
            try:
                stub = _get_shard_stub(do_namespace, shard_id)
                resp = await stub.fetch(
                    "https://track.internal/internal/ingest",
                    method="POST",
                    headers={"content-type": "application/json"},
                    body=json.dumps({
                        "rider_id": rider_id,
                        "vendor_id": vendor_id,
                        "min_interval_s": min_interval,
                        "flush_s": int(policy["policy"].get("d1_flush_s") or 30),
                        "ping": ping.model_dump(mode="json"),
                    }),
                )
                data = json.loads(await resp.text())
                if resp.status == 429:
                    raise RateLimitExceededError("Too many location updates.", data)
                if resp.status >= 400:
                    raise ValidationError(data.get("message", "Invalid location ping."), data)
                return data
            except (RateLimitExceededError, ValidationError):
                raise
            except Exception:
                # DO transient failure must never drop rider GPS: write directly to D1.
                log.warning("DO tracking ingest failed for rider %s; falling back to D1", rider_id, exc_info=True)

        res = await _LOCAL_SHARD_HUB.ingest(
            shard_id=shard_id,
            rider_id=rider_id,
            vendor_id=vendor_id,
            ping=ping,
            min_interval_s=min_interval,
        )
        if res["status"] == "accepted":
            await self._repo.upsert_live_status(res["event"])
        return res

    # -- Route plan (OSRM proxy, ADR-358): geometry + legs + silent optimize --
    # One cached computation per (rider, origin cell, stop set, locked stop)
    # revision. Any OSRM failure degrades to labelled straight-line geometry;
    # routing must never 500 a rider's map (breaker-shed = fallback, doc 05).

    @staticmethod
    async def _osrm_json(path: str) -> dict[str, Any] | None:
        base = (env_get("TRACKING_OSRM_BASE_URL") or "https://router.project-osrm.org").rstrip("/")
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                resp = await client.get(base + path)
        except Exception:
            return None
        if resp.status_code != 200:
            return None
        try:
            data = resp.json()
        except Exception:
            return None
        return data if isinstance(data, dict) and data.get("code") == "Ok" else None

    @staticmethod
    def _coords_param(points: list[tuple[float, float]]) -> str:
        return ";".join(f"{lng},{lat}" for lat, lng in points)

    @staticmethod
    def _parse_osrm_route(data: dict[str, Any]) -> tuple[list[list[float]], list[tuple[float, float]], float, float] | None:
        try:
            route = (data.get("routes") or [None])[0]
            if not route:
                return None
            geometry = [
                [round(float(lat), 6), round(float(lng), 6)]
                for lng, lat in route["geometry"]["coordinates"]
            ]
            legs = [
                (float(leg.get("distance") or 0.0), float(leg.get("duration") or 0.0))
                for leg in (route.get("legs") or [])
            ]
            return geometry, legs, float(route.get("distance") or 0.0), float(route.get("duration") or 0.0)
        except Exception:
            return None

    async def _osrm_route(self, origin: tuple[float, float], stops: list[dict[str, Any]]):
        points = [origin, *[(float(s["lat"]), float(s["lng"])) for s in stops]]
        data = await self._osrm_json(
            f"/route/v1/driving/{self._coords_param(points)}?overview=full&geometries=geojson"
        )
        return self._parse_osrm_route(data) if data else None

    @staticmethod
    def _trip_rest_order(data: dict[str, Any], rest_ids: list[str]) -> list[str]:
        # OSRM trip waypoints[i].waypoint_index = visit position of input i.
        # Input 0 is the fixed start (locked stop or origin); 1.. are rest.
        pairs: list[tuple[int, int]] = []
        for idx, wp in enumerate(data.get("waypoints") or []):
            wi = wp.get("waypoint_index")
            if isinstance(wi, int):
                pairs.append((wi, idx))
        ordered = [idx for _wi, idx in sorted(pairs) if idx >= 1]
        rest = [rest_ids[i - 1] for i in ordered if 1 <= i <= len(rest_ids)]
        return rest if len(rest) == len(rest_ids) else list(rest_ids)

    async def _persist_stop_order(self, ordered_rows: list[dict[str, Any]]) -> None:
        """Persist optimized seq for pending stops, grouped by route (1 txn)."""
        by_route: dict[str, list[dict[str, Any]]] = {}
        for row in ordered_rows:
            by_route.setdefault(str(row["route_id"]), []).append(row)
        with WRITE_LOCK:
            for route_id, rows in by_route.items():
                base_row = (
                    await self._conn.execute(
                        "SELECT COALESCE(MAX(seq), 0) AS mx FROM stops WHERE route_id = ? AND status != 'pending'",
                        (route_id,),
                    )
                ).fetchone()
                nxt = int(base_row["mx"] or 0)
                for row in rows:
                    nxt += 1
                    await self._conn.execute(
                        "UPDATE stops SET seq = ? WHERE id = ? AND status = 'pending'",
                        (nxt, row["stop_id"]),
                    )
            self._conn.commit()

    async def route_plan(self, rider_id: str, payload: RoutePlanIn) -> dict[str, Any]:
        requested = list(dict.fromkeys(payload.stop_ids))
        today = ist_today_iso()
        ph = ",".join("?" * len(requested))
        # Frozen order snapshot coordinates win over the live address row
        # (ADR-102: the rider drives to the address as ordered). Minimal
        # pre-snapshot test DBs fall back to the plain address join.
        def _sql(lat_expr: str, lng_expr: str) -> str:
            return (
                f"SELECT s.id AS stop_id, s.seq AS seq, s.route_id AS route_id, {lat_expr} AS lat, {lng_expr} AS lng"
                " FROM stops s JOIN routes r ON r.id = s.route_id"
                " LEFT JOIN orders o ON o.id = s.order_id"
                " LEFT JOIN addresses a ON a.id = o.address_id"
                f" WHERE s.id IN ({ph}) AND s.status = 'pending'"
                " AND (r.date = ? OR substr(o.window_start, 1, 10) = ?)"
                " AND (s.rider_id = ? OR (s.rider_id IS NULL AND r.vendor_id ="
                "      (SELECT assigned_vendor_id FROM users WHERE id = ?)))"
            )

        params = (*requested, today, today, rider_id, rider_id)
        try:
            rows = (
                await self._conn.execute(
                    _sql(
                        "COALESCE(NULLIF(CAST(json_extract(o.address_snapshot_json, '$.lat') AS REAL), 0.0), NULLIF(a.lat, 0.0))",
                        "COALESCE(NULLIF(CAST(json_extract(o.address_snapshot_json, '$.lng') AS REAL), 0.0), NULLIF(a.lng, 0.0))",
                    ),
                    params,
                )
            ).fetchall()
        except Exception:
            rows = (await self._conn.execute(_sql("NULLIF(a.lat, 0.0)", "NULLIF(a.lng, 0.0)"), params)).fetchall()
        by_id = {str(r["stop_id"]): dict(r) for r in rows}
        found = [by_id[sid] for sid in requested if sid in by_id]
        if not found:
            raise NotFoundError("No pending stops found for this rider.", {"stop_ids": requested})

        def _coord(stop: dict[str, Any]) -> tuple[float, float] | None:
            lat, lng = stop.get("lat"), stop.get("lng")
            if lat is None or lng is None:
                return None
            lat_f, lng_f = float(lat), float(lng)
            return None if (lat_f == 0.0 and lng_f == 0.0) else (lat_f, lng_f)

        origin = (float(payload.origin_lat), float(payload.origin_lng))
        routable = [s for s in found if _coord(s) is not None]
        missing = [s for s in found if _coord(s) is None]
        locked = None
        if payload.locked_stop_id:
            locked = next((s for s in routable if s["stop_id"] == payload.locked_stop_id), None)

        cache_key = hashlib.sha256(
            json.dumps(
                {
                    "rider": rider_id,
                    "origin": [round(origin[0], 4), round(origin[1], 4)],
                    "ids": [s["stop_id"] for s in found],
                    "locked": locked["stop_id"] if locked else None,
                },
                sort_keys=True,
            ).encode()
        ).hexdigest()
        cached = _route_plan_cache.get(cache_key)
        if cached and (time.monotonic() - cached[0]) < _ROUTE_PLAN_TTL_S:
            return json.loads(json.dumps(cached[1]))

        ordered: list[dict[str, Any]] = list(routable)
        routing = "osrm"
        optimized = False
        geometry: list[list[float]] = [[origin[0], origin[1]]]
        leg_pairs: list[tuple[float, float]] = []
        total_m = 0.0
        total_s = 0.0

        parsed = await self._osrm_route(origin, ordered) if ordered else None
        if parsed is None:
            routing = "straight-line"
            prev = origin
            for stop in ordered:
                pt = _coord(stop) or prev
                d = haversine_m(prev[0], prev[1], pt[0], pt[1])
                leg_pairs.append((d, d / 5.0))
                geometry.append([pt[0], pt[1]])
                prev = pt
            total_m = sum(d for d, _ in leg_pairs)
            total_s = sum(d for _, d in leg_pairs)
        else:
            geometry, leg_pairs, total_m, total_s = parsed
            if len(routable) >= 3:
                rest = routable[1:] if locked else routable
                start = _coord(locked) or origin  # type: ignore[arg-type]
                trip_points = [start, *[_coord(s) for s in rest]]  # type: ignore[misc]
                trip = await self._osrm_json(
                    f"/trip/v1/driving/{self._coords_param(trip_points)}"
                    "?source=first&roundtrip=false&overview=false&geometries=geojson"
                )
                if trip:
                    rest_ids = [str(s["stop_id"]) for s in rest]
                    rest_ordered_ids = self._trip_rest_order(trip, rest_ids)
                    by_stop = {str(s["stop_id"]): s for s in routable}
                    candidate = ([locked] if locked else []) + [by_stop[sid] for sid in rest_ordered_ids]
                    if [s["stop_id"] for s in candidate] != [s["stop_id"] for s in routable]:
                        cand = await self._osrm_route(origin, candidate)
                        if cand and cand[2] < total_m * _OSRM_MIN_SAVING:
                            ordered = candidate
                            geometry, leg_pairs, total_m, total_s = cand
                            optimized = True

        legs_out: list[dict[str, Any]] = []
        for i, stop in enumerate(ordered):
            d, dur = leg_pairs[i] if i < len(leg_pairs) else (0.0, 0.0)
            legs_out.append(
                {
                    "stop_id": stop["stop_id"],
                    "distance_m": round(float(d), 1),
                    "duration_s": round(float(dur), 1),
                    "pin_missing": False,
                }
            )
        for stop in missing:
            legs_out.append(
                {"stop_id": stop["stop_id"], "distance_m": 0.0, "duration_s": 0.0, "pin_missing": True}
            )

        if optimized:
            try:
                await self._persist_stop_order([*ordered, *missing])
            except Exception:
                # Persist failure must not 500 the rider's map: the computed
                # order still applies for this route revision client-side.
                log.warning("route_plan seq persist failed for rider %s", rider_id, exc_info=True)

        result: dict[str, Any] = {
            "routing": routing,
            "optimized": optimized,
            "ordered_stop_ids": [s["stop_id"] for s in ordered] + [s["stop_id"] for s in missing],
            "legs": legs_out,
            "geometry": geometry,
            "total_distance_m": round(float(total_m), 1),
            "total_duration_s": round(float(total_s), 1),
        }
        _route_plan_cache[cache_key] = (time.monotonic(), json.loads(json.dumps(result)))
        return result

    async def get_live_snapshot(
        self,
        *,
        vendor_id: str | None = None,
        zone_id: str | None = None,
        status_filter: str | None = None,
        query: str | None = None,
        do_namespace: object | None = None,
    ) -> dict[str, Any]:
        cfg = await load_tracking_config(self._conn)
        stale_s = int(cfg.get("tracking_stale_after_s", "120") or 120)
        offline_s = int(cfg.get("tracking_offline_after_s", "300") or 300)
        shard_count = max(1, int(cfg.get("tracking_shard_count", "2") or 2))

        rows = await self._repo.list_live_riders(
            vendor_id=vendor_id,
            zone_id=zone_id,
            query=query,
        )

        # Merge hotter in-memory / DO shard state over D1 snapshot in parallel
        hot_by_rider: dict[str, dict[str, Any]] = {}
        if do_namespace is not None:
            shards = [shard_for_vendor(vendor_id, shard_count)] if vendor_id else list(range(shard_count))

            async def _fetch_shard(sid: int) -> list[dict[str, Any]]:
                try:
                    stub = _get_shard_stub(do_namespace, sid)
                    qs = f"?vendor_id={vendor_id}" if vendor_id else ""
                    resp = await stub.fetch(f"https://track.internal/internal/snapshot{qs}")
                    if resp.status == 200:
                        payload = json.loads(await resp.text())
                        return list(payload.get("riders", []))
                except Exception:
                    return []
                return []

            shard_lists = await asyncio.gather(*(_fetch_shard(sid) for sid in shards))
            for items in shard_lists:
                for item in items:
                    hot_by_rider[str(item["rider_id"])] = item
        else:
            for item in _LOCAL_SHARD_HUB.snapshot(vendor_id=vendor_id):
                hot_by_rider[str(item["rider_id"])] = item

        enriched: list[dict[str, Any]] = []
        counts = {"live": 0, "stale": 0, "offline": 0, "stopped": 0, "idle": 0}
        for r in rows:
            rid = str(r["rider_id"])
            hot = hot_by_rider.get(rid)
            if hot and (not r.get("server_ts") or str(hot.get("server_ts") or "") >= str(r.get("server_ts") or "")):
                for k in ("lat", "lng", "trail", "accuracy_m", "heading_deg", "speed_mps", "tracking_state",
                          "connectivity", "is_mock", "battery_pct", "last_seq", "session_id",
                          "device_ts", "server_ts", "active_order_id", "active_stop_id"):
                    if hot.get(k) is not None:
                        r[k] = hot[k]

            has_coords = r.get("lat") is not None and r.get("lng") is not None and not (
                float(r["lat"]) == 0.0 and float(r["lng"]) == 0.0
            )
            if not has_coords:
                freshness, age_s = ("idle" if r.get("duty_status") == "on_duty" else "offline"), None
            else:
                freshness, age_s = compute_freshness(
                    r.get("server_ts"),
                    r.get("tracking_state"),
                    stale_after_s=stale_s,
                    offline_after_s=offline_s,
                )
            counts[freshness] = counts.get(freshness, 0) + 1
            r["freshness"] = freshness
            r["age_seconds"] = age_s
            r["has_location"] = has_coords
            if not has_coords:
                if str(r.get("duty_status") or "") != "on_duty":
                    r["tracking_reason"] = "rider_off_duty"
                else:
                    in_win, _ = evaluate_window(
                        cfg,
                        has_active_stops=int(r.get("pending_stops") or 0) > 0,
                    )
                    r["tracking_reason"] = "waiting_for_gps" if in_win else "outside_shift_window"
            else:
                r["tracking_reason"] = None
            if status_filter and status_filter != "all":
                if status_filter == "active" and freshness not in ("live", "stale"):
                    continue
                if status_filter != "active" and freshness != status_filter:
                    continue
            enriched.append(r)

        raster_url = (cfg.get("map_raster_tile_url") or "").strip() or TRACKING_CONFIG_DEFAULTS["map_raster_tile_url"]
        return {
            "riders": enriched,
            "counts": counts,
            "shard_count": shard_count,
            "map_config": {
                "tile_style_url": cfg.get("map_tile_style_url", TRACKING_CONFIG_DEFAULTS["map_tile_style_url"]),
                "raster_tile_url": raster_url,
                "stale_after_s": stale_s,
                "offline_after_s": offline_s,
            },
            "generated_at": utc_now_iso(),
        }

    async def get_customer_order_ws_context(self, user_id: str, order_id: str) -> dict[str, Any]:
        """Internal owner-verified WS routing context (never serialized directly to clients)."""
        row = await self._repo.get_order_tracking_context(order_id, user_id)
        if row is None:
            raise NotFoundError("Order not found.", {"order_id": order_id})
        cfg = await load_tracking_config(self._conn)
        stale_s = int(cfg.get("tracking_stale_after_s", "120") or 120)
        offline_s = int(cfg.get("tracking_offline_after_s", "300") or 300)
        shard_count = max(1, int(cfg.get("tracking_shard_count", "2") or 2))
        vendor_id = str(row.get("vendor_id") or "")
        rider_id = str(row.get("rider_id") or "")
        order_state = str(row.get("order_state") or "")
        shard_id = shard_for_vendor(vendor_id, shard_count) if vendor_id else 0
        is_active = order_state in {"assigned", "dispatched"} and bool(rider_id)
        return {
            "order_id": str(row["order_id"]),
            "state": order_state,
            "shard_id": shard_id,
            "vendor_id": vendor_id,
            "rider_id": rider_id if is_active else "",
            "stale_after_s": stale_s,
            "offline_after_s": offline_s,
        }

    async def get_customer_order_tracking(
        self,
        user_id: str,
        order_id: str,
        *,
        do_namespace: object | None = None,
    ) -> dict[str, Any]:
        """Owner-scoped customer view of delivery tracking (Option 1A: status + freshness)."""
        row = await self._repo.get_order_tracking_context(order_id, user_id)
        if row is None:
            raise NotFoundError("Order not found.", {"order_id": order_id})

        cfg = await load_tracking_config(self._conn)
        stale_s = int(cfg.get("tracking_stale_after_s", "120") or 120)
        offline_s = int(cfg.get("tracking_offline_after_s", "300") or 300)
        shard_count = max(1, int(cfg.get("tracking_shard_count", "2") or 2))

        vendor_id = str(row.get("vendor_id") or "")
        rider_id = str(row.get("rider_id") or "")
        shard_id = shard_for_vendor(vendor_id, shard_count) if vendor_id else 0

        server_ts = row.get("server_ts")
        tracking_state = row.get("tracking_state")
        if rider_id:
            hot: dict[str, Any] | None = None
            if do_namespace is not None and vendor_id:
                try:
                    stub = _get_shard_stub(do_namespace, shard_id)
                    resp = await stub.fetch(f"https://track.internal/internal/rider?rider_id={rider_id}")
                    if resp.status == 200:
                        hot = json.loads(await resp.text()).get("rider")
                except Exception:
                    hot = None
            else:
                hot = _LOCAL_SHARD_HUB.get_rider(rider_id)
            if hot and (not server_ts or str(hot.get("server_ts") or "") >= str(server_ts or "")):
                server_ts = hot.get("server_ts")
                tracking_state = hot.get("tracking_state")
                for _k in ("lat", "lng", "trail", "accuracy_m", "heading_deg", "speed_mps", "is_mock"):
                    if hot.get(_k) is not None:
                        row[_k] = hot[_k]

        active_states = {"assigned", "dispatched"}
        is_active = str(row.get("order_state") or "") in active_states and bool(rider_id)
        if is_active and server_ts:
            freshness, age_s = compute_freshness(
                server_ts,
                tracking_state,
                stale_after_s=stale_s,
                offline_after_s=offline_s,
            )
        elif is_active:
            freshness, age_s = "idle", None
        else:
            freshness, age_s = "stopped", None

        _lat = row.get("lat")
        _lng = row.get("lng")
        if _lat is not None and _lng is not None and float(_lat) == 0.0 and float(_lng) == 0.0:
            _lat = _lng = None
        _dlat = row.get("destination_lat")
        _dlng = row.get("destination_lng")
        if _dlat is not None and _dlng is not None and float(_dlat) == 0.0 and float(_dlng) == 0.0:
            _dlat = _dlng = None
        raster_url = (cfg.get("map_raster_tile_url") or "").strip() or TRACKING_CONFIG_DEFAULTS["map_raster_tile_url"]
        return {
            "order_id": str(row["order_id"]),
            "state": str(row["order_state"]),
            "window_start": row.get("window_start"),
            "window_end": row.get("window_end"),
            "rider_assigned": bool(rider_id),
            "rider_name": row.get("rider_name") if rider_id else None,
            "freshness": freshness,
            "age_seconds": age_s,
            "server_ts": server_ts,
            "tracking_active": freshness == "live",
            "lat": _lat if is_active else None,
            "lng": _lng if is_active else None,
            "trail": (row.get("trail") or []) if is_active else [],
            "destination_lat": _dlat,
            "destination_lng": _dlng,
            "map_raster_tile_url": raster_url,
            "accuracy_m": row.get("accuracy_m") if is_active else None,
            "heading_deg": row.get("heading_deg") if is_active else None,
            "speed_mps": row.get("speed_mps") if is_active else None,
            "is_mock": bool(row.get("is_mock")) if is_active else False,
            "shard_id": shard_id,
            "vendor_id": vendor_id,
        }


def _get_shard_stub(do_namespace: Any, shard_id: int):
    name = f"shard-{shard_id}"
    if hasattr(do_namespace, "getByName"):
        return do_namespace.getByName(name)
    obj_id = do_namespace.idFromName(name)
    return do_namespace.get(obj_id)


# -- Local / Test In-Memory Shard Hub (mirrors TrackingShardDO semantics) ------

class _LocalShardHub:
    def __init__(self) -> None:
        self._state: dict[str, dict[str, Any]] = {}
        self._last_ping_mono: dict[str, float] = {}
        self._subscribers: dict[str, set[Any]] = {}

    def reset(self) -> None:
        self._state.clear()
        self._last_ping_mono.clear()
        self._subscribers.clear()

    async def ingest(
        self,
        *,
        shard_id: int,
        rider_id: str,
        vendor_id: str,
        ping: LocationPingIn,
        min_interval_s: int,
    ) -> dict[str, Any]:
        now_m = time.monotonic()
        last_m = self._last_ping_mono.get(rider_id)
        if last_m is not None and (now_m - last_m) < max(1, min_interval_s):
            raise RateLimitExceededError(
                f"Location updates faster than {min_interval_s}s are throttled.",
                {"retry_after_s": max(1, int(min_interval_s - (now_m - last_m)))},
            )
        prev = self._state.get(rider_id)
        normalized, status = validate_location_event(
            ping,
            rider_id=rider_id,
            vendor_id=vendor_id,
            last_state=prev,
        )
        if status == "accepted":
            self._last_ping_mono[rider_id] = now_m
            self._state[rider_id] = normalized
            await self.broadcast(
                vendor_id,
                {"type": "rider_location", "shard_id": shard_id, "rider": normalized},
                order_id=normalized.get("active_order_id"),
                order_ids=list(normalized.get("active_order_ids") or []),
            )
        return {"status": status, "shard_id": shard_id, "event": normalized}

    async def mark_ended(self, rider_id: str, vendor_id: str) -> None:
        cur = self._state.get(rider_id)
        if cur:
            order_ids = list(cur.get("active_order_ids") or [])
            if cur.get("active_order_id") and cur["active_order_id"] not in order_ids:
                order_ids.append(cur["active_order_id"])
            cur = {**cur, "tracking_state": "ended", "server_ts": utc_now_iso()}
            self._state[rider_id] = cur
            await self.broadcast(
                vendor_id,
                {"type": "rider_stopped", "rider_id": rider_id, "vendor_id": vendor_id},
                order_ids=order_ids,
            )

    def snapshot(self, *, vendor_id: str | None = None) -> list[dict[str, Any]]:
        if vendor_id:
            return [dict(v) for v in self._state.values() if v.get("vendor_id") == vendor_id]
        return [dict(v) for v in self._state.values()]

    def get_rider(self, rider_id: str) -> dict[str, Any] | None:
        item = self._state.get(rider_id)
        return dict(item) if item else None

    def subscribe(self, tag: str, ws: Any) -> None:
        self._subscribers.setdefault(tag, set()).add(ws)

    def unsubscribe(self, tag: str, ws: Any) -> None:
        group = self._subscribers.get(tag)
        if group:
            group.discard(ws)

    async def broadcast(
        self,
        vendor_id: str,
        message: dict[str, Any],
        *,
        order_id: str | None = None,
        order_ids: list[str] | None = None,
    ) -> None:
        raw = json.dumps(message)
        targets = set(self._subscribers.get("admin", set())) | set(self._subscribers.get(f"vendor:{vendor_id}", set()))
        dead = []
        for ws in targets:
            try:
                await ws.send_text(raw)
            except Exception:
                dead.append(ws)
        all_orders = list(dict.fromkeys([*(order_ids or []), *([order_id] if order_id else [])]))
        rider_obj = message.get("rider") if isinstance(message.get("rider"), dict) else {}
        is_stopped = message.get("type") in ("rider_stopped", "rider_paused")
        for oid in all_orders:
            order_sockets = set(self._subscribers.get(f"order:{oid}", set()))
            if not order_sockets:
                continue
            order_msg = json.dumps({
                "type": "order_location",
                "order_id": oid,
                "rider_assigned": True,
                "freshness": "stopped" if is_stopped else "live",
                "age_seconds": 0,
                "server_ts": rider_obj.get("server_ts") or utc_now_iso(),
                "tracking_active": not is_stopped,
                "lat": rider_obj.get("lat"),
                "lng": rider_obj.get("lng"),
                "trail": rider_obj.get("trail") or [],
                "heading_deg": rider_obj.get("heading_deg"),
                "speed_mps": rider_obj.get("speed_mps"),
                "accuracy_m": rider_obj.get("accuracy_m"),
                "is_mock": bool(rider_obj.get("is_mock")),
            })
            for ws in order_sockets:
                try:
                    await ws.send_text(order_msg)
                except Exception:
                    dead.append(ws)
        for ws in dead:
            for s in self._subscribers.values():
                s.discard(ws)

    async def broadcast_sync(
        self,
        tags: list[str],
        *,
        scope: str = "orders",
        resource_id: str | None = None,
    ) -> None:
        raw = json.dumps({
            "type": "sync",
            "scope": scope,
            "id": resource_id,
            "server_ts": utc_now_iso(),
        })
        targets: set[Any] = set()
        for tag in tags:
            targets |= set(self._subscribers.get(tag, set()))
        dead = []
        for ws in targets:
            try:
                await ws.send_text(raw)
            except Exception:
                dead.append(ws)
        for ws in dead:
            for s in self._subscribers.values():
                s.discard(ws)


_LOCAL_SHARD_HUB = _LocalShardHub()


def local_shard_hub() -> _LocalShardHub:
    return _LOCAL_SHARD_HUB
