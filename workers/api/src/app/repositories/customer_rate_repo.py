"""Per-customer & per-vendor container pricing repository (bounded ₹20–₹100).

Single source of truth for:
- Per-vendor Buy Price (what Admin pays vendor) & Customer Sell Price (what
  Shodasha-acquired users pay). Defaults come from `config`
  (`default_vendor_buy_paise`=2300, `default_customer_sell_paise`=3000).
- Admin Margin = max(0, customer_sell_paise - vendor_buy_paise).
- Vendor-entered customers (`created_via='vendor'`) use custom
  `vendor_customer_rates.container_paise` with ₹0 Admin margin and ₹0 buy share.
- Vendors CANNOT set or edit rates for Shodasha-acquired customers.
"""

from __future__ import annotations

from typing import Any

from app.core.db_utils import write_audit
from app.core.errors import AppError, ConflictError, NotFoundError, ValidationError
from app.core.time_utils import utc_now_iso
from app.db import WRITE_LOCK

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


async def default_vendor_pricing(conn: Any) -> tuple[int, int, int]:
    """Return (default_buy_paise, default_sell_paise, legacy_margin_paise) from config."""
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
    return buy, sell, legacy_margin


async def platform_margin_paise(conn: Any) -> int:
    """Legacy fallback flat margin from config; 0 when unset/unavailable."""
    _, _, legacy_margin = await default_vendor_pricing(conn)
    return legacy_margin


async def vendor_pricing(conn: Any, vendor_id: str) -> tuple[int, int]:
    """Return (vendor_buy_paise, customer_sell_paise) for a vendor, falling back to config defaults."""
    def_buy, def_sell, legacy_margin = await default_vendor_pricing(conn)
    if not vendor_id:
        return def_buy, def_sell + legacy_margin
    try:
        from app.db_schema import vendor_profile_columns  # noqa: PLC0415

        vp_cols = await vendor_profile_columns(conn)
        has_buy = "vendor_buy_paise" in vp_cols
        has_sell = "customer_sell_paise" in vp_cols
        if not has_buy and not has_sell:
            return def_buy, def_sell + legacy_margin
        sel_buy = "vendor_buy_paise" if has_buy else "NULL AS vendor_buy_paise"
        sel_sell = "customer_sell_paise" if has_sell else "NULL AS customer_sell_paise"
        row = (await conn.execute(
            f"SELECT {sel_buy}, {sel_sell} FROM vendor_profile WHERE user_id = ?",
            (vendor_id,),
        )).fetchone()
        if row is not None:
            raw_buy = row["vendor_buy_paise"]
            raw_sell = row["customer_sell_paise"]
            buy = int(raw_buy) if raw_buy is not None else def_buy
            if raw_sell is not None:
                sell = int(raw_sell)
            else:
                sell = def_sell + legacy_margin
            return buy, sell
    except Exception:
        pass
    return def_buy, def_sell + legacy_margin


async def resolve_customer_pricing(
    conn: Any, user_id: str, base_sell_paise: int | None = None,
) -> dict[str, Any]:
    """Resolve authoritative container pricing & margin for a customer.

    - Vendor-entered customers (`created_via == 'vendor'`): custom container rate
      (if set) else config default sell; 0 buy obligation, 0 Admin margin, editable
      by vendor.
    - Shodasha-acquired customers (`created_via != 'vendor'`): vendor's Admin-set
      `customer_sell_paise` (or config default + legacy fallback), buy = vendor's
      `vendor_buy_paise`, margin = max(0, sell - buy), NEVER editable by vendor.
    """
    def_buy, def_sell, legacy_margin = await default_vendor_pricing(conn)
    fallback_sell = base_sell_paise if base_sell_paise is not None else def_sell
    out: dict[str, Any] = {
        "sell_paise": fallback_sell + legacy_margin,
        "buy_paise": def_buy,
        "margin_paise": max(0, (fallback_sell + legacy_margin) - def_buy),
        "is_vendor_created": False,
        "is_rate_editable": False,
    }
    if not user_id:
        return out
    try:
        from app.db_schema import user_columns, vendor_profile_columns  # noqa: PLC0415

        u_cols = await user_columns(conn)
        if "assigned_vendor_id" not in u_cols:
            return out
        cv_sel = ", u.created_via" if "created_via" in u_cols else ", 'app' AS created_via"
        vp_cols = await vendor_profile_columns(conn)
        vb_sel = ", vp.vendor_buy_paise" if "vendor_buy_paise" in vp_cols else ", NULL AS vendor_buy_paise"
        vs_sel = ", vp.customer_sell_paise" if "customer_sell_paise" in vp_cols else ", NULL AS customer_sell_paise"
        row = (await conn.execute(
            f"SELECT u.assigned_vendor_id{cv_sel}, r.container_paise{vb_sel}{vs_sel}"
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
        if is_vendor_created:
            sell = int(row["container_paise"]) if row["container_paise"] is not None else fallback_sell
            return {
                "sell_paise": sell,
                "buy_paise": 0,
                "margin_paise": 0,
                "is_vendor_created": True,
                "is_rate_editable": True,
            }
        if not assigned:
            sell = fallback_sell + legacy_margin
            return {
                "sell_paise": sell,
                "buy_paise": 0,
                "margin_paise": 0,
                "is_vendor_created": False,
                "is_rate_editable": False,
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
        }
    except Exception:
        return out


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
        return out, False
    resolved = await resolve_customer_pricing(conn, user_id, base_rates.get("container"))
    out["container"] = int(resolved["sell_paise"])
    return out, False


async def get_effective_rates(conn: Any, customer_id: str, base_rates: dict[str, int]) -> dict[str, int]:
    """Resolve authoritative container rate for customer."""
    out = dict(base_rates)
    if not customer_id:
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

    # Support legacy 4-arg callers `(conn, cid, refill, container)` cleanly.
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
) -> int:
    """Re-price pending unpaid COD orders for all Shodasha-acquired customers under vendor."""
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
    return total_updated


async def set_customer_rates(
    conn: Any,
    vendor_id: str,
    customer_id: str,
    container_paise: int,
    _legacy_second: int | None = None,
) -> dict[str, Any]:
    # Support legacy callers passing (refill, container) or single (container).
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
        repriced = await reprice_pending_orders(conn, customer_id, container)
        await write_audit(
            conn,
            actor=vendor_id,
            actor_role="vendor",
            action="vendor.customer_rate.set",
            entity="vendor_customer_rates",
            entity_id=f"{vendor_id}:{customer_id}",
            before="",
            after=f"container={container},repriced={repriced}",
        )
        conn.commit()
    return {
        "vendor_id": vendor_id,
        "customer_id": customer_id,
        "container_paise": container,
        "repriced_orders": repriced,
        "updated_at": now,
    }
