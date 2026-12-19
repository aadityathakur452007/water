"""Per-customer custom jar rates repository (vendor-scoped, bounded ₹20–₹100)."""

from __future__ import annotations

from typing import Any

from app.core.db_utils import write_audit
from app.core.errors import ConflictError, NotFoundError, ValidationError
from app.core.time_utils import utc_now_iso
from app.db import WRITE_LOCK

MIN_RATE_PAISE = 2000   # ₹20
MAX_RATE_PAISE = 10000  # ₹100


def validate_rate_paise(value: int, label: str = "rate") -> int:
    v = int(value)
    if v < MIN_RATE_PAISE or v > MAX_RATE_PAISE:
        raise ValidationError(
            message=f"{label} must be between ₹{MIN_RATE_PAISE // 100} and ₹{MAX_RATE_PAISE // 100}.",
            details={"min_paise": MIN_RATE_PAISE, "max_paise": MAX_RATE_PAISE, "value": v},
        )
    return v


PLATFORM_MARGIN_KEY = "platform_margin_paise"
PLATFORM_MARGIN_MAX_PAISE = 2000


async def platform_margin_paise(conn: Any) -> int:
    """Admin-set flat per-jar margin (config table); 0 when unset/unavailable."""
    try:
        from app.repositories.config_repo import ConfigRepo  # noqa: PLC0415

        raw = await ConfigRepo(conn).get(PLATFORM_MARGIN_KEY, "0")
        return max(0, min(PLATFORM_MARGIN_MAX_PAISE, int(raw or 0)))
    except Exception:
        return 0


async def margin_per_jar_for_user(conn: Any, user_id: str) -> int:
    """Margin applies only to Shodasha-acquired customers (created_via='app'
    or legacy default) with an assigned vendor and NO vendor rate row.
    Vendor-entered customers and vendor-priced customers pay zero margin."""
    if not user_id:
        return 0
    try:
        margin = await platform_margin_paise(conn)
        if not margin:
            return 0
        from app.db_schema import user_columns  # noqa: PLC0415

        u_cols = await user_columns(conn)
        if "assigned_vendor_id" not in u_cols:
            return 0
        cv_sel = ", created_via" if "created_via" in u_cols else ", 'app' AS created_via"
        row = (await conn.execute(
            f"SELECT u.assigned_vendor_id{cv_sel},"
            " (SELECT 1 FROM vendor_customer_rates r"
            "   WHERE r.vendor_id = u.assigned_vendor_id AND r.customer_id = u.id) AS has_rate"
            " FROM users u WHERE u.id = ?",
            (user_id,),
        )).fetchone()
        if row is None or not str(row["assigned_vendor_id"] or ""):
            return 0
        if row["has_rate"] is not None:
            return 0
        if str(row["created_via"] or "app").lower() == "vendor":
            return 0
        return margin
    except Exception:
        return 0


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
    """Resolve effective rates + vendor supports_refill (+ platform margin
    for app-acquired customers without a vendor rate row)."""
    out = dict(base_rates)
    supports_refill = False
    if not user_id:
        return out, supports_refill
    try:
        from app.db_schema import user_columns, vendor_profile_columns  # noqa: PLC0415

        u_cols = await user_columns(conn)
        if "assigned_vendor_id" not in u_cols:
            return out, supports_refill
        vp_cols = await vendor_profile_columns(conn)
        sr_sel = ", vp.supports_refill" if "supports_refill" in vp_cols else ", 0 AS supports_refill"
        row = (await conn.execute(
            f"SELECT r.refill_paise, r.container_paise{sr_sel}"
            " FROM users u"
            " LEFT JOIN vendor_customer_rates r"
            "   ON r.vendor_id = u.assigned_vendor_id AND r.customer_id = u.id"
            " LEFT JOIN vendor_profile vp ON vp.user_id = u.assigned_vendor_id"
            " WHERE u.id = ?",
            (user_id,),
        )).fetchone()
        if row is not None:
            has_custom = row["refill_paise"] is not None or row["container_paise"] is not None
            if row["refill_paise"] is not None:
                out["refill"] = int(row["refill_paise"])
            if row["container_paise"] is not None:
                out["container"] = int(row["container_paise"])
            if row["supports_refill"] is not None:
                supports_refill = bool(int(row["supports_refill"]))
            if not has_custom:
                margin = await margin_per_jar_for_user(conn, user_id)
                if margin:
                    for _k in ("refill", "container"):
                        if _k in out:
                            out[_k] = int(out[_k]) + margin
    except Exception:
        pass
    return out, supports_refill


async def get_effective_rates(conn: Any, customer_id: str, base_rates: dict[str, int]) -> dict[str, int]:
    """Resolve custom rate for customer if bound to a vendor with an override, else base_rates."""
    out = dict(base_rates)
    if not customer_id:
        return out
    try:
        rrow = (await conn.execute(
            "SELECT r.refill_paise, r.container_paise"
            " FROM users u"
            " JOIN vendor_customer_rates r"
            "   ON r.vendor_id = u.assigned_vendor_id AND r.customer_id = u.id"
            " WHERE u.id = ?",
            (customer_id,),
        )).fetchone()
        if rrow is not None:
            out["refill"] = int(rrow["refill_paise"])
            out["container"] = int(rrow["container_paise"])
        else:
            margin = await margin_per_jar_for_user(conn, customer_id)
            if margin:
                for _k in ("refill", "container"):
                    if _k in out:
                        out[_k] = int(out[_k]) + margin
    except Exception:
        pass
    return out


async def reprice_pending_orders(
    conn: Any,
    customer_id: str,
    refill_paise: int,
    container_paise: int,
) -> int:
    """Re-price pending unpaid COD orders for customer using updated rates.

    Delivered, cancelled, failed, rejected, or already-paid/partial/link_sent
    orders remain frozen. Runs inside caller's WRITE_LOCK transaction when called
    from set_customer_rates or add_customer.
    """
    import json as _json  # noqa: PLC0415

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
            water = 0
            for it in items:
                if not isinstance(it, dict):
                    continue
                qty = max(0, int(it.get("qty") or 0))
                sku = str(it.get("sku") or "refill").strip().lower()
                unit = container_paise if sku == "container" else refill_paise
                water += qty * unit
            if water <= 0:
                continue
            dep = max(0, int(r["deposit_due"] or 0))
            await conn.execute(
                "UPDATE orders SET water_bill = ?, total = ? WHERE id = ?",
                (water, water + dep, r["id"]),
            )
            updated += 1
        except Exception:
            continue
    return updated


async def set_customer_rates(
    conn: Any,
    vendor_id: str,
    customer_id: str,
    refill_paise: int,
    container_paise: int,
) -> dict[str, Any]:
    refill = validate_rate_paise(refill_paise, "Refill price")
    container = validate_rate_paise(container_paise, "Container price")
    await ensure_rates_table(conn)
    urow = (await conn.execute(
        "SELECT id, assigned_vendor_id FROM users WHERE id = ?", (customer_id,)
    )).fetchone()
    if urow is None:
        raise NotFoundError(message="Customer not found.", details={"customer_id": customer_id})
    assigned = str(urow["assigned_vendor_id"] or "")
    if assigned != vendor_id:
        raise ConflictError(
            message="You can only set rates for customers assigned to you.",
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
            (vendor_id, customer_id, refill, container, now),
        )
        repriced = await reprice_pending_orders(conn, customer_id, refill, container)
        await write_audit(
            conn,
            actor=vendor_id,
            actor_role="vendor",
            action="vendor.customer_rate.set",
            entity="vendor_customer_rates",
            entity_id=f"{vendor_id}:{customer_id}",
            before="",
            after=f"refill={refill},container={container},repriced={repriced}",
        )
        conn.commit()
    return {
        "vendor_id": vendor_id,
        "customer_id": customer_id,
        "refill_paise": refill,
        "container_paise": container,
        "repriced_orders": repriced,
        "updated_at": now,
    }


async def vendor_supports_refill(conn: Any, user_id: str) -> bool:
    """Whether refill is allowed for this user.

    Assigned vendor present -> their vendor_profile.supports_refill
    (missing profile/column = False, refill-off default since 046).
    No assigned vendor -> True (legacy/unassigned compat; order_service
    additionally checks the auto-assignable zone vendor before creation).
    """
    if not user_id:
        return False
    try:
        from app.db_schema import user_columns, vendor_profile_columns  # noqa: PLC0415

        u_cols = await user_columns(conn)
        if "assigned_vendor_id" not in u_cols:
            return True
        urow = (await conn.execute(
            "SELECT assigned_vendor_id FROM users WHERE id = ?", (user_id,),
        )).fetchone()
        if urow is None:
            return False
        assigned = str(urow["assigned_vendor_id"] or "")
        if not assigned:
            return True
        vp_cols = await vendor_profile_columns(conn)
        if "supports_refill" not in vp_cols:
            return False
        row = (await conn.execute(
            "SELECT vp.supports_refill FROM vendor_profile vp WHERE vp.user_id = ?",
            (assigned,),
        )).fetchone()
        if row is not None and row["supports_refill"] is not None:
            return bool(int(row["supports_refill"]))
    except Exception:
        pass
    return False
