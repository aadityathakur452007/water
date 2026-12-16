"""Vendor day rollup (read model, ADR-293).

Delta upserts inside the existing write transactions (PoD, counter sale,
daily-sheet commit) so `analytics_dashboard` reads one indexed row per day
instead of scanning stops/orders/counter sales. No-op when the 044 table
is absent (pre-migration DBs keep the legacy live aggregation). Every bump
invalidates the vendor's cached analytics (jittered TTL + version guard in
app/core/memo.py), so reads converge immediately after writes.
"""

from __future__ import annotations

from app.core import memo
from app.core.time_utils import utc_now_iso
from app.db_schema import vendor_day_rollup_columns

_COLS = (
    "stops", "jars", "sub_jars", "app_jars",
    "sub_collected_paise", "app_collected_paise",
    "cash_paise", "upi_paise", "udhaar_paise",
    "rider_cash_paise", "vendor_cash_paise",
    "counter_cash_paise", "counter_upi_paise",
    "counter_jars", "guest_jars", "extra_jars",
)


async def bump_vendor_rollup(conn, vendor_id: str, day: str, **deltas: int) -> bool:
    """Add deltas to one (vendor, day) rollup row. Caller owns the tx/lock."""
    vals = {c: int(deltas.get(c, 0) or 0) for c in _COLS}
    if not any(vals.values()):
        return False
    if not await vendor_day_rollup_columns(conn):
        return False
    sets = ", ".join(f"{c} = vendor_day_rollup.{c} + excluded.{c}" for c in _COLS)
    await conn.execute(
        "INSERT INTO vendor_day_rollup("
        " vendor_id, day, stops, jars, sub_jars, app_jars,"
        " sub_collected_paise, app_collected_paise, cash_paise, upi_paise, udhaar_paise,"
        " rider_cash_paise, vendor_cash_paise, counter_cash_paise, counter_upi_paise,"
        " counter_jars, guest_jars, extra_jars, version, updated_at)"
        " VALUES (?, ?, "
        + ", ".join("?" for _ in _COLS)
        + ", 1, ?)"
        f" ON CONFLICT(vendor_id, day) DO UPDATE SET {sets},"
        " version = vendor_day_rollup.version + 1, updated_at = excluded.updated_at",
        (vendor_id, day, *vals.values(), utc_now_iso()),
    )
    memo.invalidate_prefix(f"vendor-analytics:{vendor_id}:")
    return True
