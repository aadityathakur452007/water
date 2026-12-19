"""Per-isolate schema probes.

Migrations are static at runtime: a column set cannot change inside an
isolate's lifetime, so probing once removes a PRAGMA from every hot read.
Only schema metadata is cached here — never request or user data.
"""

from __future__ import annotations

from app.db_d1 import AsyncSqliteConn, D1Conn

Conn = D1Conn | AsyncSqliteConn

_cols_cache: dict[tuple[int, str], frozenset[str]] = {}
_rates_table_ready: bool = False


def _conn_scope(conn: Conn) -> int:
    """Isolate-wide scope (0) for D1Conn; per-sqlite3.Connection id in tests."""
    raw = getattr(conn, "_conn", None)
    return 0 if raw is None else id(raw)


async def _table_cols(conn: Conn, table: str) -> frozenset[str]:
    scope = _conn_scope(conn)
    key = (scope, table)
    cached = _cols_cache.get(key)
    if cached is not None:
        return cached
    try:
        rows = (await conn.execute(
            f"SELECT name FROM pragma_table_info('{table}')"  # noqa: S608 (literal table)
        )).fetchall()
    except Exception:
        return frozenset()
    if len(_cols_cache) > 256:
        for k in [k for k in _cols_cache if k[0] != 0]:
            _cols_cache.pop(k, None)
    cols = frozenset(str(r["name"]) for r in rows)
    _cols_cache[key] = cols
    return cols


async def stop_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "stops")


async def order_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "orders")


async def user_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "users")


async def subscription_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "subscriptions")


async def vendor_profile_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "vendor_profile")


async def vendor_customer_rates_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "vendor_customer_rates")


async def rider_profile_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "rider_profile")


async def rider_live_status_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "rider_live_status")


async def vendor_counter_sales_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "vendor_counter_sales")


async def vendor_day_rollup_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "vendor_day_rollup")


async def dues_collection_requests_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "dues_collection_requests")


async def dues_cash_receipts_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "dues_cash_receipts")


async def ledger_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "ledger")


async def ledger_event_columns(conn: Conn) -> frozenset[str]:
    return await _table_cols(conn, "ledger_events")


def is_rates_table_ready() -> bool:
    return _rates_table_ready


def mark_rates_table_ready() -> None:
    global _rates_table_ready
    _rates_table_ready = True


def reset_schema_cache() -> None:  # tests only
    global _rates_table_ready
    _cols_cache.clear()
    _rates_table_ready = False
