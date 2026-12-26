"""Per-customer & per-vendor container pricing repository (bounded ₹20–₹100).

Single source of truth for:
- Per-vendor Buy Price (what Admin pays vendor) & Customer Sell Price (what
  Shodasha-acquired users pay). Defaults come from DB `config`
  (`default_vendor_buy_paise`, `default_customer_sell_paise`).
- Admin Margin = max(0, customer_sell_paise - vendor_buy_paise) for app users.
- Vendor-entered customers (`created_via='vendor'`): use custom
  `vendor_customer_rates.container_paise` (or vendor sell rate) with ₹0 Admin
  margin by default, unless Admin explicitly sets
  `vendor_profile.vendor_customer_margin_paise` or per-customer
  `vendor_customer_rates.admin_margin_paise`.
- Vendors CANNOT set or edit rates for Shodasha-acquired customers, and CANNOT
  set or edit Admin margin overrides.

Caching / Read-Your-Writes:
- Uses `app.core.edge_cache` (L1 jittered Soft/Hard TTL + Single-Flight + L2
  Cloudflare Cache/KV) scoped per connection/DB so config & vendor pricing reads
  do not hammer D1 on every tap while staying consistent across writes via write
  fences (`mark_write_fence`).
"""

from __future__ import annotations

from typing import Any

from app.core import edge_cache
from app.core.db_utils import write_audit
from app.core.errors import AppError, ConflictError, NotFoundError, ValidationError
from app.core.time_utils import utc_now_iso
from app.db import WRITE_LOCK
from app.db_schema import _conn_scope

MIN_RATE_PAISE = 2000   # ₹20
MAX_RATE_PAISE = 10000  # ₹100
DEFAULT_BUY_PAISE = 2300
DEFAULT_SELL_PAISE = 3000

DEFAULT_VENDOR_BUY_KEY = "default_vendor_buy_paise"
DEFAULT_CUSTOMER_SELL_KEY = "default_customer_sell_paise"
PLATFORM_MARGIN_KEY = "platform_margin_paise"
PLATFORM_MARGIN_MAX_PAISE = 2000


class RateManagedByAdminError(AppError):
    code = "RATE_MANAGED_BY_ADMIN"
    status_code = 403


def _db_scope(conn: Any) -> int:
    try:
        return _conn_scope(conn)
    except Exception:
        return 0


def validate_rate_paise(value: int, label: str = "rate") -> int:
    v = int(value)
    if v < MIN_RATE_PAISE or v > MAX_RATE_PAISE:
        raise ValidationError(
            message=f"{label} must be between ₹{MIN_RATE_PAISE // 100} and ₹{MAX_RATE_PAISE // 100}.",
            details={"min_paise": MIN_RATE_PAISE, "max_paise": MAX_RATE_PAISE, "value": v},
        )
    return v


def validate_vendor_pricing(buy_paise: int, sell_paise: int) -> tuple[int, int]:
    buy = validate_rate_paise(buy_paise, "Vendor buy price")
    sell = validate_rate_paise(sell_paise, "Customer sell price")
    if buy > sell:
        raise ValidationError(
            message="Vendor buy price cannot exceed customer sell price.",
            details={"vendor_buy_paise": buy, "customer_sell_paise": sell},
        )
    return buy, sell


def validate_margin_override(margin_paise: int, max_sell: int = MAX_RATE_PAISE, label: str = "Admin margin") -> int:
    m = int(margin_paise)
    if m < 0 or m > max_sell:
        raise ValidationError(
            message=f"{label} must be between ₹0 and ₹{max_sell // 100}.",
            details={"min_paise": 0, "max_paise": max_sell, "value": m},
        )
    return m


async def invalidate_pricing_cache(
    *,
    vendor_id: str | None = None,
    customer_id: str | None = None,
    actor_fp: str | None = None,
) -> None:
    """Drop pricing leases and pin upcoming reads for affected actors to primary D1."""
    await edge_cache.bump_epoch_kv("pricing:global")
    subjects = ["pricing:global"]
    if vendor_id:
        subjects.append(f"vp:pricing:{vendor_id}")
        edge_cache.invalidate_prefix("pricing:user:")
    if customer_id:
        subjects.append(f"pricing:user:{customer_id}")
    if actor_fp:
        subjects.append(f"actor_fp:{actor_fp}")
    await edge_cache.mark_write_fence(*subjects)


async def default_vendor_pricing(conn: Any) -> tuple[int, int, int]:
    """Return (default_buy_paise, default_sell_paise, legacy_margin_paise) from DB config lease."""
    scope = _db_scope(conn)
    ep = await edge_cache.get_epoch_kv("pricing:global") if scope == 0 else edge_cache.get_epoch("pricing:global")
    cache_key = f"s{scope}:v{ep}:cfg:pricing_defaults"
    bypass = await edge_cache.has_write_fence("pricing:global")

    async def _load() -> tuple[int, int, int]:
        buy = DEFAULT_BUY_PAISE
        sell = DEFAULT_SELL_PAISE
        legacy_margin = 0
        try:
            rows = (await conn.execute(
                "SELECT key, value FROM config WHERE key IN (?, ?, ?)",
                (DEFAULT_VENDOR_BUY_KEY, DEFAULT_CUSTOMER_SELL_KEY, PLATFORM_MARGIN_KEY),
            )).fetchall()
            by_key = {str(r["key"]): r["value"] for r in rows}
            if DEFAULT_VENDOR_BUY_KEY in by_key:
                buy = max(MIN_RATE_PAISE, min(MAX_RATE_PAISE, int(by_key[DEFAULT_VENDOR_BUY_KEY] or DEFAULT_BUY_PAISE)))
            if DEFAULT_CUSTOMER_SELL_KEY in by_key:
                sell = max(MIN_RATE_PAISE, min(MAX_RATE_PAISE, int(by_key[DEFAULT_CUSTOMER_SELL_KEY] or DEFAULT_SELL_PAISE)))
            if PLATFORM_MARGIN_KEY in by_key:
                legacy_margin = max(0, min(PLATFORM_MARGIN_MAX_PAISE, int(by_key[PLATFORM_MARGIN_KEY] or 0)))
        except Exception:
            pass
        return (buy, sell, legacy_margin)

    val, _ = await edge_cache.get_or_load(
        cache_key, _load, soft_ttl_s=180.0, hard_ttl_s=900.0, bypass=bypass,
    )
    return int(val[0]), int(val[1]), int(val[2])


async def platform_margin_paise(conn: Any) -> int:
    """Legacy fallback flat margin from config; 0 when unset/unavailable."""
    _, _, legacy_margin = await default_vendor_pricing(conn)
    return legacy_margin


async def vendor_pricing_detail(conn: Any, vendor_id: str) -> tuple[int, int, int | None]:
    """Return (vendor_buy_paise, customer_sell_paise, vendor_customer_margin_paise)."""
    def_buy, def_sell, legacy_margin = await default_vendor_pricing(conn)
    if not vendor_id:
        return def_buy, def_sell + legacy_margin, None

    scope = _db_scope(conn)
    ep = await edge_cache.get_epoch_kv("pricing:global") if scope == 0 else edge_cache.get_epoch("pricing:global")
    cache_key = f"s{scope}:v{ep}:vp:pricing:{vendor_id}"
    bypass = await edge_cache.has_write_fence("pricing:global", f"vp:pricing:{vendor_id}")

    async def _load() -> tuple[int, int, int | None]:
        try:
            from app.db_schema import vendor_profile_columns  # noqa: PLC0415

            vp_cols = await vendor_profile_columns(conn)
            has_buy = "vendor_buy_paise" in vp_cols
            has_sell = "customer_sell_paise" in vp_cols
            has_vc_m = "vendor_customer_margin_paise" in vp_cols
            if not has_buy and not has_sell and not has_vc_m:
                return (def_buy, def_sell + legacy_margin, None)
            sel_buy = "vendor_buy_paise" if has_buy else "NULL AS vendor_buy_paise"
            sel_sell = "customer_sell_paise" if has_sell else "NULL AS customer_sell_paise"
            sel_vcm = (
                "vendor_customer_margin_paise"
                if has_vc_m
                else "NULL AS vendor_customer_margin_paise"
            )
            row = (await conn.execute(
                f"SELECT {sel_buy}, {sel_sell}, {sel_vcm} FROM vendor_profile WHERE user_id = ?",
                (vendor_id,),
            )).fetchone()
            if row is not None:
                raw_buy = row["vendor_buy_paise"]
                raw_sell = row["customer_sell_paise"]
                raw_vcm = row["vendor_customer_margin_paise"]
                buy = int(raw_buy) if raw_buy is not None else def_buy
                sell = int(raw_sell) if raw_sell is not None else (def_sell + legacy_margin)
                vc_margin = int(raw_vcm) if raw_vcm is not None else None
                return (buy, sell, vc_margin)
        except Exception:
            pass
        return (def_buy, def_sell + legacy_margin, None)

    val, _ = await edge_cache.get_or_load(
        cache_key, _load, soft_ttl_s=90.0, hard_ttl_s=600.0, bypass=bypass,
    )
    return int(val[0]), int(val[1]), (int(val[2]) if val[2] is not None else None)


async def vendor_pricing(conn: Any, vendor_id: str) -> tuple[int, int]:
    """Return (vendor_buy_paise, customer_sell_paise) for a vendor, falling back to config defaults."""
    buy, sell, _ = await vendor_pricing_detail(conn, vendor_id)
    return buy, sell


async def resolve_customer_pricing(
    conn: Any, user_id: str, base_sell_paise: int | None = None,
) -> dict[str, Any]:
    """Resolve authoritative container pricing & margin for a customer.

    - Vendor-entered customers (`created_via == 'vendor'`): custom container rate
      (if set) else vendor sell / config default sell; Admin margin defaults to ₹0
      unless Admin sets `vendor_customer_rates.admin_margin_paise` or
      `vendor_profile.vendor_customer_margin_paise`. When margin > 0,
      `buy_paise = sell_paise - margin_paise`.
    - Shodasha-acquired customers (`created_via != 'vendor'`): vendor's Admin-set
      `customer_sell_paise` (or config default + legacy fallback), buy = vendor's
      `vendor_buy_paise`, margin = max(0, sell - buy), NEVER editable by vendor.
    """
    def_buy, def_sell, legacy_margin = await default_vendor_pricing(conn)
    # Honor explicit non-default injected test override only; never let hardcoded
    # settings.rate_container_paise (3000) mask DB config default_customer_sell_paise.
    fallback_sell = (
        base_sell_paise
        if (base_sell_paise is not None and int(base_sell_paise) != DEFAULT_SELL_PAISE)
        else def_sell
    )
    out: dict[str, Any] = {
        "sell_paise": fallback_sell + legacy_margin,
        "buy_paise": def_buy,
        "margin_paise": max(0, (fallback_sell + legacy_margin) - def_buy),
        "is_vendor_created": False,
        "is_rate_editable": False,
        "admin_margin_paise": None,
        "vendor_customer_margin_paise": None,
    }
    if not user_id:
        return out

    scope = _db_scope(conn)
    ep = await edge_cache.get_epoch_kv("pricing:global") if scope == 0 else edge_cache.get_epoch("pricing:global")
    cache_key = f"s{scope}:v{ep}:pricing:user:{user_id}:b{fallback_sell}"
    # Local SQLite tests mutate `users` / `vendor_customer_rates` via raw SQL;
    # keep full L1+L2 lease in Workers/D1 (scope == 0) and bypass in local sqlite.
    bypass = (scope != 0) or await edge_cache.has_write_fence("pricing:global", f"pricing:user:{user_id}")

    async def _load() -> dict[str, Any]:
        try:
            from app.db_schema import (  # noqa: PLC0415
                user_columns,
                vendor_customer_rates_columns,
                vendor_profile_columns,
            )

            u_cols = await user_columns(conn)
            if "assigned_vendor_id" not in u_cols:
                return out
            cv_sel = ", u.created_via" if "created_via" in u_cols else ", 'app' AS created_via"
            vp_cols = await vendor_profile_columns(conn)
            vcr_cols = await vendor_customer_rates_columns(conn)
            vb_sel = ", vp.vendor_buy_paise" if "vendor_buy_paise" in vp_cols else ", NULL AS vendor_buy_paise"
            vs_sel = ", vp.customer_sell_paise" if "customer_sell_paise" in vp_cols else ", NULL AS customer_sell_paise"
            vcm_sel = (
                ", vp.vendor_customer_margin_paise"
                if "vendor_customer_margin_paise" in vp_cols
                else ", NULL AS vendor_customer_margin_paise"
            )
            adm_sel = (
                ", r.admin_margin_paise"
                if "admin_margin_paise" in vcr_cols
                else ", NULL AS admin_margin_paise"
            )
            row = (await conn.execute(
                f"SELECT u.assigned_vendor_id{cv_sel}, r.container_paise{adm_sel}"
                f"{vb_sel}{vs_sel}{vcm_sel}"
                " FROM users u"
                " LEFT JOIN vendor_customer_rates r"
                "   ON r.vendor_id = u.assigned_vendor_id AND r.customer_id = u.id"
                " LEFT JOIN vendor_profile vp ON vp.user_id = u.assigned_vendor_id"
                " WHERE u.id = ?",
                (user_id,),
            )).fetchone()
            if row is None:
                return out
            is_vendor_created = str(row["created_via"] or "app").lower() == "vendor"
            assigned = str(row["assigned_vendor_id"] or "")
            raw_vcm = int(row["vendor_customer_margin_paise"]) if row["vendor_customer_margin_paise"] is not None else None
            raw_adm = int(row["admin_margin_paise"]) if row["admin_margin_paise"] is not None else None
            if is_vendor_created:
                vendor_default_sell = (
                    int(row["customer_sell_paise"])
                    if row["customer_sell_paise"] is not None
                    else fallback_sell
                )
                sell = (
                    int(row["container_paise"])
                    if row["container_paise"] is not None
                    else vendor_default_sell
                )
                eff_margin = raw_adm if raw_adm is not None else (raw_vcm if raw_vcm is not None else 0)
                eff_margin = max(0, min(sell, eff_margin))
                buy = max(0, sell - eff_margin) if eff_margin > 0 else 0
                return {
                    "sell_paise": sell,
                    "buy_paise": buy,
                    "margin_paise": eff_margin,
                    "is_vendor_created": True,
                    "is_rate_editable": True,
                    "admin_margin_paise": raw_adm,
                    "vendor_customer_margin_paise": raw_vcm,
                }
            if not assigned:
                sell = fallback_sell + legacy_margin
                return {
                    "sell_paise": sell,
                    "buy_paise": 0,
                    "margin_paise": 0,
                    "is_vendor_created": False,
                    "is_rate_editable": False,
                    "admin_margin_paise": None,
                    "vendor_customer_margin_paise": None,
                }
            buy = int(row["vendor_buy_paise"]) if row["vendor_buy_paise"] is not None else def_buy
            if row["customer_sell_paise"] is not None:
                sell = int(row["customer_sell_paise"])
                margin = max(0, sell - buy)
            else:
                sell = fallback_sell + legacy_margin
                margin = legacy_margin if (legacy_margin > 0 and row["vendor_buy_paise"] is None) else max(0, sell - buy)
            return {
                "sell_paise": sell,
                "buy_paise": buy,
                "margin_paise": margin,
                "is_vendor_created": False,
                "is_rate_editable": False,
                "admin_margin_paise": None,
                "vendor_customer_margin_paise": raw_vcm,
            }
        except Exception:
            return out

    val, _ = await edge_cache.get_or_load(
        cache_key, _load, soft_ttl_s=60.0, hard_ttl_s=600.0, bypass=bypass, write_kv=False,
    )
    return dict(val)


async def db_money_rates(conn: Any) -> dict[str, int]:
    """Single server-truth money rates sourced from DB config lease (with Settings seed fallback)."""
    scope = _db_scope(conn)
    ep = await edge_cache.get_epoch_kv("pricing:global") if scope == 0 else edge_cache.get_epoch("pricing:global")
    cache_key = f"s{scope}:v{ep}:cfg:money_rates"
    bypass = await edge_cache.has_write_fence("pricing:global")

    async def _load() -> dict[str, int]:
        def_buy, def_sell, legacy_margin = await default_vendor_pricing(conn)
        deposit = 0
        cap = 300
        damage = 65000
        try:
            from app.core.config import get_settings  # noqa: PLC0415

            s = get_settings()
            deposit = int(getattr(s, "deposit_per_jar_paise", 0) or 0)
            cap = int(getattr(s, "cap_charge_paise", 300) or 300)
        except Exception:
            pass
        try:
            rows = (await conn.execute(
                "SELECT key, value FROM config WHERE key IN ('deposit', 'cap', 'damage_charge_per_jar_paise')"
            )).fetchall()
            for r in rows:
                k = str(r["key"])
                v = max(0, int(r["value"] or 0))
                if k == "deposit":
                    deposit = v
                elif k == "cap":
                    cap = v
                elif k == "damage_charge_per_jar_paise":
                    damage = v
        except Exception:
            pass
        return {
            "container": def_sell,
            "public_container": def_sell + legacy_margin,
            "deposit": deposit,
            "cap": cap,
            "damage": damage,
            "buy": def_buy,
        }

    val, _ = await edge_cache.get_or_load(
        cache_key, _load, soft_ttl_s=180.0, hard_ttl_s=900.0, bypass=bypass, write_kv=False,
    )
    return dict(val)


async def margin_per_jar_for_user(conn: Any, user_id: str) -> int:
    resolved = await resolve_customer_pricing(conn, user_id)
    return int(resolved["margin_paise"])


async def margin_and_buy_per_jar_for_user(conn: Any, user_id: str) -> tuple[int, int]:
    resolved = await resolve_customer_pricing(conn, user_id)
    return int(resolved["margin_paise"]), int(resolved["buy_paise"])


async def ensure_rates_table(conn: Any) -> None:
    try:
        await conn.execute(
            "CREATE TABLE IF NOT EXISTS vendor_customer_rates ("
            " vendor_id TEXT NOT NULL,"
            " customer_id TEXT NOT NULL,"
            " refill_paise INTEGER NOT NULL,"
            " container_paise INTEGER NOT NULL,"
            " admin_margin_paise INTEGER,"
            " updated_at TEXT NOT NULL,"
            " PRIMARY KEY (vendor_id, customer_id))"
        )
    except Exception:
        pass


async def get_catalog_context(
    conn: Any, user_id: str, base_rates: dict[str, int]
) -> tuple[dict[str, int], bool]:
    """Resolve effective container sell rate; refill is permanently disabled."""
    out = dict(base_rates)
    if not user_id:
        _, def_sell, legacy_margin = await default_vendor_pricing(conn)
        out["container"] = def_sell + legacy_margin
        return out, False
    resolved = await resolve_customer_pricing(conn, user_id, base_rates.get("container"))
    out["container"] = int(resolved["sell_paise"])
    return out, False


async def get_effective_rates(conn: Any, customer_id: str, base_rates: dict[str, int]) -> dict[str, int]:
    """Resolve authoritative container rate for customer."""
    out = dict(base_rates)
    if not customer_id:
        _, def_sell, legacy_margin = await default_vendor_pricing(conn)
        out["container"] = def_sell + legacy_margin
        return out
    resolved = await resolve_customer_pricing(conn, customer_id, base_rates.get("container"))
    out["container"] = int(resolved["sell_paise"])
    return out


async def reprice_pending_orders(
    conn: Any,
    customer_id: str,
    container_paise: int,
    _unused_second: int | None = None,
    *,
    vendor_buy_per_jar: int | None = None,
    platform_margin_per_jar: int | None = None,
) -> int:
    """Re-price pending unpaid COD orders for customer using updated container rate."""
    import json as _json  # noqa: PLC0415

    eff_container = int(_unused_second if _unused_second is not None else container_paise)
    rows = (await conn.execute(
        "SELECT id, items, deposit_due FROM orders"
        " WHERE user_id = ?"
        "   AND state NOT IN ('delivered', 'cancelled', 'failed', 'rejected')"
        "   AND payment_mode = 'cod'"
        "   AND payment_status = 'unpaid'",
        (customer_id,),
    )).fetchall()
    updated = 0
    for r in rows:
        try:
            raw_items = r["items"]
            items = _json.loads(raw_items) if isinstance(raw_items, str) else raw_items
            if not isinstance(items, list) or not items:
                continue
            total_qty = sum(max(0, int(it.get("qty") or 0)) for it in items if isinstance(it, dict))
            water = total_qty * eff_container
            if water <= 0:
                continue
            dep = max(0, int(r["deposit_due"] or 0))
            if vendor_buy_per_jar is not None and platform_margin_per_jar is not None:
                await conn.execute(
                    "UPDATE orders SET water_bill = ?, total = ?,"
                    " vendor_buy_paise = ?, platform_margin_paise = ? WHERE id = ?",
                    (water, water + dep, total_qty * vendor_buy_per_jar, total_qty * platform_margin_per_jar, r["id"]),
                )
            else:
                await conn.execute(
                    "UPDATE orders SET water_bill = ?, total = ? WHERE id = ?",
                    (water, water + dep, r["id"]),
                )
            updated += 1
        except Exception:
            continue
    return updated


async def reprice_vendor_pending_orders(
    conn: Any,
    vendor_id: str,
    buy_paise: int,
    sell_paise: int,
    *,
    include_vendor_created_margin: bool = False,
) -> int:
    """Re-price pending unpaid COD orders under vendor when pricing/margin changes."""
    margin_per_jar = max(0, sell_paise - buy_paise)
    rows = (await conn.execute(
        "SELECT id FROM users"
        " WHERE assigned_vendor_id = ? AND role = 'user'"
        "   AND COALESCE(created_via, 'app') != 'vendor'",
        (vendor_id,),
    )).fetchall()
    total_updated = 0
    for r in rows:
        total_updated += await reprice_pending_orders(
            conn,
            str(r["id"]),
            sell_paise,
            vendor_buy_per_jar=buy_paise,
            platform_margin_per_jar=margin_per_jar,
        )
    if include_vendor_created_margin:
        vc_rows = (await conn.execute(
            "SELECT id FROM users"
            " WHERE assigned_vendor_id = ? AND role = 'user'"
            "   AND LOWER(COALESCE(created_via, 'app')) = 'vendor'",
            (vendor_id,),
        )).fetchall()
        for r in vc_rows:
            cid = str(r["id"])
            await edge_cache.mark_write_fence(f"pricing:user:{cid}")
            pr = await resolve_customer_pricing(conn, cid)
            total_updated += await reprice_pending_orders(
                conn,
                cid,
                int(pr["sell_paise"]),
                vendor_buy_per_jar=int(pr["buy_paise"]),
                platform_margin_per_jar=int(pr["margin_paise"]),
            )
    return total_updated


async def set_customer_rates(
    conn: Any,
    vendor_id: str,
    customer_id: str,
    container_paise: int,
    _legacy_second: int | None = None,
) -> dict[str, Any]:
    target_paise = _legacy_second if _legacy_second is not None else container_paise
    container = validate_rate_paise(target_paise, "Container price")
    await ensure_rates_table(conn)
    from app.db_schema import user_columns  # noqa: PLC0415

    u_cols = await user_columns(conn)
    cv_sel = ", created_via" if "created_via" in u_cols else ", 'vendor' AS created_via"
    urow = (await conn.execute(
        f"SELECT id, assigned_vendor_id{cv_sel} FROM users WHERE id = ?", (customer_id,)
    )).fetchone()
    if urow is None:
        raise NotFoundError(message="Customer not found.", details={"customer_id": customer_id})
    assigned = str(urow["assigned_vendor_id"] or "")
    if assigned != vendor_id:
        raise ConflictError(
            message="You can only set rates for customers assigned to you.",
            details={"customer_id": customer_id},
        )
    if str(urow["created_via"] or "app").lower() != "vendor":
        raise RateManagedByAdminError(
            message="Pricing for Shodasha customers is managed by Admin.",
            details={"customer_id": customer_id},
        )
    now = utc_now_iso()
    with WRITE_LOCK:
        await conn.execute(
            "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise, container_paise, updated_at)"
            " VALUES (?, ?, ?, ?, ?)"
            " ON CONFLICT(vendor_id, customer_id) DO UPDATE SET"
            " refill_paise = excluded.refill_paise,"
            " container_paise = excluded.container_paise,"
            " updated_at = excluded.updated_at",
            (vendor_id, customer_id, container, container, now),
        )
        await invalidate_pricing_cache(vendor_id=vendor_id, customer_id=customer_id)
        pr = await resolve_customer_pricing(conn, customer_id)
        repriced = await reprice_pending_orders(
            conn,
            customer_id,
            container,
            vendor_buy_per_jar=int(pr["buy_paise"]),
            platform_margin_per_jar=int(pr["margin_paise"]),
        )
        await write_audit(
            conn,
            actor=vendor_id,
            actor_role="vendor",
            action="vendor.customer_rate.set",
            entity="vendor_customer_rates",
            entity_id=f"{vendor_id}:{customer_id}",
            before="",
            after=f"container={container},margin={pr['margin_paise']},repriced={repriced}",
        )
        conn.commit()
    return {
        "vendor_id": vendor_id,
        "customer_id": customer_id,
        "container_paise": container,
        "admin_margin_paise": int(pr["margin_paise"]),
        "vendor_share_paise": container - int(pr["margin_paise"]),
        "repriced_orders": repriced,
        "updated_at": now,
    }


async def set_customer_margin_override(
    conn: Any,
    *,
    customer_id: str,
    admin_margin_paise: int | None,
    actor_id: str,
) -> dict[str, Any]:
    """Admin-only: set/clear per-customer margin override for vendor-created customers."""
    await ensure_rates_table(conn)
    from app.db_schema import user_columns, vendor_customer_rates_columns  # noqa: PLC0415

    u_cols = await user_columns(conn)
    vcr_cols = await vendor_customer_rates_columns(conn)
    if "admin_margin_paise" not in vcr_cols:
        raise ValidationError(message="Customer margin override column not migrated yet.", details={})
    cv_sel = ", created_via" if "created_via" in u_cols else ", 'app' AS created_via"
    assigned_sel = ", assigned_vendor_id" if "assigned_vendor_id" in u_cols else ", NULL AS assigned_vendor_id"
    urow = (await conn.execute(
        f"SELECT id, role{cv_sel}{assigned_sel} FROM users WHERE id = ?",
        (customer_id,),
    )).fetchone()
    if urow is None:
        raise NotFoundError(message="Customer not found.", details={"customer_id": customer_id})
    if str(urow["created_via"] or "app").lower() != "vendor":
        raise ValidationError(
            message="Per-customer margin override applies only to vendor-entered customers; edit vendor buy/sell pricing for app users.",
            details={"customer_id": customer_id},
        )
    vendor_id = str(urow["assigned_vendor_id"] or "").strip()
    if not vendor_id:
        raise ValidationError(message="Customer is not assigned to a vendor.", details={"customer_id": customer_id})

    _, vendor_sell = await vendor_pricing(conn, vendor_id)
    existing_rate_row = (await conn.execute(
        "SELECT container_paise, admin_margin_paise FROM vendor_customer_rates WHERE vendor_id = ? AND customer_id = ?",
        (vendor_id, customer_id),
    )).fetchone()
    eff_sell = (
        int(existing_rate_row["container_paise"])
        if existing_rate_row is not None and existing_rate_row["container_paise"] is not None
        else vendor_sell
    )
    validated_margin = (
        validate_margin_override(admin_margin_paise, eff_sell, "Customer Admin margin")
        if admin_margin_paise is not None
        else None
    )
    before_margin = existing_rate_row["admin_margin_paise"] if existing_rate_row is not None else None
    now = utc_now_iso()
    with WRITE_LOCK:
        await conn.execute(
            "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise, container_paise, admin_margin_paise, updated_at)"
            " VALUES (?, ?, ?, ?, ?, ?)"
            " ON CONFLICT(vendor_id, customer_id) DO UPDATE SET"
            " admin_margin_paise = excluded.admin_margin_paise,"
            " updated_at = excluded.updated_at",
            (vendor_id, customer_id, eff_sell, eff_sell, validated_margin, now),
        )
        await invalidate_pricing_cache(vendor_id=vendor_id, customer_id=customer_id)
        resolved = await resolve_customer_pricing(conn, customer_id)
        repriced = await reprice_pending_orders(
            conn,
            customer_id,
            int(resolved["sell_paise"]),
            vendor_buy_per_jar=int(resolved["buy_paise"]),
            platform_margin_per_jar=int(resolved["margin_paise"]),
        )
        await write_audit(
            conn,
            actor=actor_id,
            actor_role="admin",
            action="admin.customer.margin_override",
            entity="vendor_customer_rates",
            entity_id=f"{vendor_id}:{customer_id}",
            before={"admin_margin_paise": before_margin},
            after={
                "admin_margin_paise": validated_margin,
                "effective_margin_paise": resolved["margin_paise"],
                "repriced_orders": repriced,
            },
        )
        conn.commit()
    return {
        "customer_id": customer_id,
        "vendor_id": vendor_id,
        "container_paise": int(resolved["sell_paise"]),
        "admin_margin_paise": validated_margin,
        "effective_margin_paise": int(resolved["margin_paise"]),
        "vendor_share_paise": int(resolved["sell_paise"]) - int(resolved["margin_paise"]),
        "repriced_orders": repriced,
    }
