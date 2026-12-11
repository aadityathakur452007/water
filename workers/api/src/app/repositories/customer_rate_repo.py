"""Per-customer custom jar rates repository (vendor-scoped, bounded ₹25–₹100)."""

from __future__ import annotations

from typing import Any

from app.core.db_utils import write_audit
from app.core.errors import ConflictError, NotFoundError, ValidationError
from app.core.time_utils import utc_now_iso
from app.db import WRITE_LOCK

MIN_RATE_PAISE = 2500   # ₹25
MAX_RATE_PAISE = 10000  # ₹100


def validate_rate_paise(value: int, label: str = "rate") -> int:
    v = int(value)
    if v < MIN_RATE_PAISE or v > MAX_RATE_PAISE:
        raise ValidationError(
            message=f"{label} must be between ₹{MIN_RATE_PAISE // 100} and ₹{MAX_RATE_PAISE // 100}.",
            details={"min_paise": MIN_RATE_PAISE, "max_paise": MAX_RATE_PAISE, "value": v},
        )
    return v


async def ensure_rates_table(conn: Any) -> None:
    try:
        await conn.execute(
            "CREATE TABLE IF NOT EXISTS vendor_customer_rates ("
            " vendor_id TEXT NOT NULL,"
            " customer_id TEXT NOT NULL,"
            " refill_paise INTEGER NOT NULL CHECK (refill_paise >= 2500 AND refill_paise <= 10000),"
            " container_paise INTEGER NOT NULL CHECK (container_paise >= 2500 AND container_paise <= 10000),"
            " updated_at TEXT NOT NULL,"
            " PRIMARY KEY (vendor_id, customer_id))"
        )
    except Exception:
        pass


async def get_catalog_context(
    conn: Any, user_id: str, base_rates: dict[str, int]
) -> tuple[dict[str, int], bool]:
    """Resolve effective rates + vendor supports_refill in 1 single SQL roundtrip."""
    out = dict(base_rates)
    supports_refill = True
    if not user_id:
        return out, supports_refill
    try:
        from app.db_schema import user_columns, vendor_profile_columns  # noqa: PLC0415

        u_cols = await user_columns(conn)
        if "assigned_vendor_id" not in u_cols:
            return out, supports_refill
        vp_cols = await vendor_profile_columns(conn)
        sr_sel = ", vp.supports_refill" if "supports_refill" in vp_cols else ", 1 AS supports_refill"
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
            if row["refill_paise"] is not None:
                out["refill"] = int(row["refill_paise"])
            if row["container_paise"] is not None:
                out["container"] = int(row["container_paise"])
            if row["supports_refill"] is not None:
                supports_refill = bool(int(row["supports_refill"]))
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
    """Return False when user's assigned vendor has supports_refill = 0."""
    if not user_id:
        return True
    try:
        from app.db_schema import user_columns, vendor_profile_columns  # noqa: PLC0415

        u_cols = await user_columns(conn)
        vp_cols = await vendor_profile_columns(conn)
        if "assigned_vendor_id" not in u_cols or "supports_refill" not in vp_cols:
            return True
        row = (await conn.execute(
            "SELECT vp.supports_refill FROM users u"
            " JOIN vendor_profile vp ON vp.user_id = u.assigned_vendor_id"
            " WHERE u.id = ?",
            (user_id,),
        )).fetchone()
        if row is not None and row["supports_refill"] is not None:
            return bool(int(row["supports_refill"]))
    except Exception:
        pass
    return True
