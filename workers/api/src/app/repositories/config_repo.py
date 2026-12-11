"""Config repository — the only place that touches ``config``/``audit_log`` SQL.

Services stay DB-agnostic; FastAPI injects this via ``Depends`` (B1).
All queries are parameterized (ssdlc: never string-concatenate SQL).

Rate units: integer paise per contract §0 / B1 Settings, e.g.
``{"refill": 2800, "container": 3000, "deposit": 15000, "cap": 300}``
(= Rs 28 / Rs 30 / Rs 150 / Rs 3 — Shodasha scope locks, UNVALIDATED
per ADR-007b until the local survey).

Async (Phase-B T2): methods await the shared facade (D1 in prod, sqlite
locally) — call shapes are otherwise unchanged.
"""

from __future__ import annotations

import datetime as _dt
import uuid

from app.core.errors import ValidationError
from app.db import WRITE_LOCK
from app.db_d1 import AsyncSqliteConn, D1Conn

Conn = D1Conn | AsyncSqliteConn

try:  # B1-owned Settings; ImportError (e.g. deps not installed) falls back.
    from app.core.config import Settings as _Settings
except ImportError:
    _Settings = None  # type: ignore[assignment]

RATE_KEYS = ("refill", "container", "deposit", "cap")

# Typed bounds for live config keys managed by Admin Config UI (key -> (min, max)).
INT_CONFIG_BOUNDS: dict[str, tuple[int, int]] = {
    "refill": (2500, 10000),
    "container": (2500, 10000),
    "deposit": (0, 100000),
    "cap": (0, 5000),
    "damage": (0, 200000),
    "cod_max": (10000, 1000000),
    "cod_cap": (10000, 1000000),
    "hold_block_limit": (1, 50),
    "rate_min": (2500, 10000),
    "rate_max": (2500, 10000),
    "daily_jar_limit": (1, 100),
    "custody_watch_paise": (0, 10000000),
}
BOOL_CONFIG_KEYS = frozenset({
    "vendor_access_enabled",
    "access_code_login_enabled",
    "demo_login_enabled",
})

_runtime_cfg_cache: dict[int, dict[str, int]] = {}


def _conn_scope(conn: Conn) -> int:
    raw = getattr(conn, "_conn", None)
    return 0 if raw is None else id(raw)


def invalidate_runtime_config_cache(conn: Conn | None = None) -> None:
    if conn is None:
        _runtime_cfg_cache.clear()
    else:
        _runtime_cfg_cache.pop(_conn_scope(conn), None)


def validate_config_patch(key: str, value: str) -> tuple[str, str]:
    """Validate and normalize Admin config key/value pairs at the trust boundary."""
    k = str(key or "").strip()
    v = str(value if value is not None else "").strip()
    if not k:
        raise ValidationError("Config key is required.", {"key": key})
    if k in BOOL_CONFIG_KEYS:
        if v not in ("0", "1"):
            raise ValidationError(
                f"{k} must be '0' or '1'.",
                {"key": k, "value": v},
            )
        return k, v
    if k in INT_CONFIG_BOUNDS:
        lo, hi = INT_CONFIG_BOUNDS[k]
        try:
            num = int(v)
        except (TypeError, ValueError) as exc:
            raise ValidationError(
                f"{k} must be a whole integer ({lo}–{hi}).",
                {"key": k, "value": v},
            ) from exc
        if num < lo or num > hi:
            raise ValidationError(
                f"{k} must be between {lo} and {hi}.",
                {"key": k, "min": lo, "max": hi, "value": num},
            )
        return k, str(num)
    if not v or len(v) > 4096:
        raise ValidationError("Config value must be 1–4096 characters.", {"key": k})
    return k, v

# B1 Settings attribute per rate key.
_SETTINGS_ATTRS = {
    "refill": "rate_refill_paise",
    "container": "rate_container_paise",
    "deposit": "deposit_per_jar_paise",
    "cap": "cap_charge_paise",
}

# Scope-lock values in paise (mirror B1 Settings defaults).
_FALLBACK_DEFAULTS = {"refill": "2800", "container": "3000", "deposit": "0", "cap": "300"}


def _default_rates() -> dict[str, str]:
    """Seed defaults straight from B1 ``Settings`` when present, else scope locks.

    Reads pydantic v2 field defaults via ``model_fields`` — no ``Settings()``
    instantiation, so no env/``.env`` side effects at seed time.
    """
    rates = dict(_FALLBACK_DEFAULTS)
    if _Settings is not None:
        fields = getattr(_Settings, "model_fields", None) or {}
        for key in RATE_KEYS:
            default = getattr(fields.get(_SETTINGS_ATTRS[key]), "default", None)
            if default is not None:
                rates[key] = str(default)
    return rates


def _now() -> str:
    return _dt.datetime.now(_dt.timezone.utc).isoformat()


class ConfigRepo:
    """Data access for runtime config + its audit trail."""

    def __init__(self, conn: Conn):
        self._conn = conn

    async def get(self, key: str, default: str | None = None) -> str | None:
        cur = await self._conn.execute("SELECT value FROM config WHERE key = ?", (key,))
        row = cur.fetchone()
        return row["value"] if row is not None else default

    async def set(
        self,
        key: str,
        value: object,
        updated_by: str = "system",
        trace_id: str | None = None,
    ) -> None:
        now = _now()
        text = str(value)
        with WRITE_LOCK:
            await self._conn.execute(
                "INSERT INTO config(key, value, effective_from, updated_by, updated_at)"
                " VALUES (?, ?, ?, ?, ?)"
                " ON CONFLICT(key) DO UPDATE SET value=excluded.value,"
                " effective_from=excluded.effective_from,"
                " updated_by=excluded.updated_by, updated_at=excluded.updated_at",
                (key, text, now, updated_by, now),
            )
            await self._conn.execute(
                "INSERT INTO audit_log(actor, action, entity, entity_id, trace_id, created_at)"
                " VALUES (?, ?, ?, ?, ?, ?)",
                (updated_by, "config.set", "config", key, trace_id or uuid.uuid4().hex[:8], now),
            )
            self._conn.commit()
        invalidate_runtime_config_cache(self._conn)

    async def runtime_config(self) -> dict[str, int]:
        """Read-only live config values (D1 `config` table over Settings defaults)."""
        scope = _conn_scope(self._conn)
        cached_val = _runtime_cfg_cache.get(scope)
        if cached_val is not None:
            return dict(cached_val)

        defaults: dict[str, int] = {
            "refill": 2800,
            "container": 3000,
            "deposit": 0,
            "cap": 300,
            "damage": 65000,
            "cod_max": 200000,
            "hold_block_limit": 3,
            "rate_min": 2500,
            "rate_max": 10000,
            "daily_jar_limit": 10,
            "custody_watch_paise": 300000,
        }
        if _Settings is not None:
            try:
                from app.core.config import get_settings  # noqa: PLC0415

                s = get_settings()
                defaults["refill"] = int(s.rate_refill_paise)
                defaults["container"] = int(s.rate_container_paise)
                defaults["deposit"] = int(s.deposit_per_jar_paise)
                defaults["cap"] = int(s.cap_charge_paise)
            except Exception:
                pass

        keys = tuple(defaults.keys()) + ("cod_cap",)
        placeholders = ", ".join("?" for _ in keys)
        try:
            rows = (
                await self._conn.execute(
                    f"SELECT key, value FROM config WHERE key IN ({placeholders})",  # noqa: S608
                    keys,
                )
            ).fetchall()
        except Exception:
            rows = []

        out = dict(defaults)
        for r in rows:
            rk = str(r["key"])
            target = "cod_max" if rk == "cod_cap" and "cod_max" not in {str(x["key"]) for x in rows} else rk
            if target not in out:
                continue
            try:
                parsed = int(str(r["value"]).strip())
            except (TypeError, ValueError):
                continue
            lo, hi = INT_CONFIG_BOUNDS.get(target, (0, 100_000_000))
            if lo <= parsed <= hi:
                out[target] = parsed

        if out["rate_min"] > out["rate_max"]:
            out["rate_min"], out["rate_max"] = 2500, 10000
        if len(_runtime_cfg_cache) > 128:
            for k in [k for k in _runtime_cfg_cache if k != 0]:
                _runtime_cfg_cache.pop(k, None)
        _runtime_cfg_cache[scope] = dict(out)
        return dict(out)

    async def all_rates(self) -> dict[str, int]:
        """Seed {refill, container, deposit, cap} on first use, then return them."""
        defaults = _default_rates()
        now = _now()
        with WRITE_LOCK:
            # Facade has no executemany: same INSERT OR IGNORE per key, same semantics.
            for k, v in defaults.items():
                await self._conn.execute(
                    "INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at)"
                    " VALUES (?, ?, ?, ?, ?)",
                    (k, v, now, "seed", now),
                )
            self._conn.commit()
        rows = (
            await self._conn.execute(
                "SELECT key, value FROM config WHERE key IN (?, ?, ?, ?)", RATE_KEYS
            )
        ).fetchall()
        rates = dict(defaults)
        rates.update({r["key"]: r["value"] for r in rows})
        return {k: int(rates[k]) for k in RATE_KEYS}
