"""Tests for per-address/per-user daily jar limits & vendor extra-jar requests."""

from __future__ import annotations

import datetime as dt
import json
import sys
from pathlib import Path

import pytest

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.core.errors import AppError, ConflictError  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.repositories.jar_limit_repo import JarLimitRepo  # noqa: E402


def _conn() -> AsyncSqliteConn:
    raw = get_connection(":memory:")
    raw.executescript(
        """
        CREATE TABLE users (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            phone TEXT NOT NULL,
            role TEXT NOT NULL,
            assigned_vendor_id TEXT,
            daily_jar_limit INTEGER NOT NULL DEFAULT 10,
            created_at TEXT NOT NULL
        );
        CREATE TABLE addresses (
            id TEXT PRIMARY KEY,
            user_id TEXT NOT NULL,
            label TEXT NOT NULL,
            formatted TEXT NOT NULL,
            lat REAL NOT NULL,
            lng REAL NOT NULL,
            pincode TEXT NOT NULL,
            created_at TEXT NOT NULL
        );
        """
    )
    mig_dir = API_ROOT / "src" / "app" / "db" / "migrations"
    raw.executescript((mig_dir / "004_orders.sql").read_text(encoding="utf-8"))
    raw.executescript((mig_dir / "036_daily_jar_limits_and_requests.sql").read_text(encoding="utf-8").replace(
        "ALTER TABLE users ADD COLUMN daily_jar_limit INTEGER NOT NULL DEFAULT 10;",
        "",
    ))
    return AsyncSqliteConn(raw)


@pytest.mark.asyncio
async def test_daily_jar_allowance_and_vendor_request_flow():
    conn = _conn()
    ist = dt.timezone(dt.timedelta(hours=5, minutes=30))
    today = dt.datetime.now(ist).date().isoformat()
    now_iso = dt.datetime.now(dt.timezone.utc).isoformat()

    await conn.execute(
        "INSERT INTO users (id, name, phone, role, assigned_vendor_id, created_at) "
        "VALUES ('v1', 'Vendor One', '+919900000001', 'vendor', NULL, ?)",
        (now_iso,),
    )
    await conn.execute(
        "INSERT INTO users (id, name, phone, role, assigned_vendor_id, created_at) "
        "VALUES ('v2', 'Vendor Two', '+919900000002', 'vendor', NULL, ?)",
        (now_iso,),
    )
    await conn.execute(
        "INSERT INTO users (id, name, phone, role, assigned_vendor_id, created_at) "
        "VALUES ('u1', 'Customer One', '+919876543210', 'user', 'v1', ?)",
        (now_iso,),
    )
    await conn.execute(
        "INSERT INTO addresses (id, user_id, label, formatted, lat, lng, pincode, created_at) "
        "VALUES ('a1', 'u1', 'Home', '12 Arera Colony', 23.2, 77.4, '462016', ?)",
        (now_iso,),
    )
    await conn.execute(
        "INSERT INTO orders (id, user_id, address_id, items, n, water_bill, total, state, "
        "window_start, window_end, payment_mode, idempotency_key, created_at) "
        "VALUES ('o1', 'u1', 'a1', ?, 10, 28000, 28000, 'placed', ?, ?, 'cod', 'k1', ?)",
        (
            json.dumps([{"sku": "refill", "qty": 10}]),
            f"{today}T07:00:00+05:30",
            f"{today}T12:00:00+05:30",
            now_iso,
        ),
    )
    conn.commit()

    repo = JarLimitRepo(conn)
    allowance = await repo.get_daily_allowance("u1", "a1", today)
    assert allowance["daily_limit"] == 10
    assert allowance["used_today"] == 10
    assert allowance["remaining"] == 0

    req = await repo.create_extra_request("u1", "a1", 4, "Family event")
    assert req["status"] == "pending"
    assert req["vendor_id"] == "v1"

    with pytest.raises(ConflictError):
        await repo.create_extra_request("u1", "a1", 2, "Duplicate")

    with pytest.raises(AppError) as exc:
        await repo.decide_request("v2", req["id"], True)
    assert exc.value.status_code == 403

    pending = await repo.list_vendor_requests("v1")
    assert len(pending) == 1
    assert pending[0]["requested_qty"] == 4

    decided = await repo.decide_request("v1", req["id"], True)
    assert decided["status"] == "approved"
    assert decided["daily_jar_limit"] == 14

    updated = await repo.get_daily_allowance("u1", "a1", today)
    assert updated["remaining"] == 4

    with pytest.raises(AppError) as exc2:
        await repo.set_daily_limit("u1", 20, vendor_id="v2")
    assert exc2.value.status_code == 403

    res = await repo.set_daily_limit("u1", 20, vendor_id="v1")
    assert res["daily_jar_limit"] == 20
