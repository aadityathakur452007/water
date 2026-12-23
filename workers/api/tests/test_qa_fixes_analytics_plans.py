"""Regression tests for plan rebuild after cancel and customer analytics math."""

from __future__ import annotations

import datetime as _dt
import json
import sys
from pathlib import Path

import pytest

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.core.time_utils import ist_today_iso
from app.db import get_connection, init_schema
from app.db_d1 import AsyncSqliteConn
from app.repositories.order_repo import OrderRepo
from app.services.subscription_service import SubscriptionService


def _conn():
    raw = get_connection(":memory:")
    init_schema(raw)
    migs = sorted((API_ROOT / "src" / "app" / "db" / "migrations").glob("*.sql"))
    for p in migs:
        try:
            raw.executescript(p.read_text(encoding="utf-8"))
        except Exception as exc:
            if "duplicate column" not in str(exc).lower():
                raise
    return AsyncSqliteConn(raw)


@pytest.mark.asyncio
async def test_rebuild_plan_after_cancel_preserves_history():
    conn = _conn()
    await conn.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('u1', '+919000000001', 'Priya', 'user', '2026-12-01T00:00:00Z')"
    )
    await conn.execute(
        "INSERT INTO addresses(id, user_id, label, formatted, pincode, created_at)"
        " VALUES ('a1', 'u1', 'Home', '12 MP Nagar', '462011', '2026-12-01T00:00:00Z')"
    )
    conn.commit()

    svc = SubscriptionService(conn)
    first = await svc.create("u1", {
        "address_id": "a1", "qty": 2, "schedule_type": "alternate",
        "payment_method": "cod", "billing_mode": "monthly_postpaid",
    })
    assert first["status"] == "active"

    canceled = await svc.cancel("u1", first["id"], reason="Testing rebuild")
    assert canceled["status"] == "canceled"

    rebuilt = await svc.create("u1", {
        "address_id": "a1", "qty": 1, "schedule_type": "daily",
        "payment_method": "cod", "billing_mode": "monthly_postpaid",
    })
    assert rebuilt["status"] == "active"
    assert rebuilt["qty"] == 1
    assert rebuilt["id"] != first["id"]

    listed = await svc.list("u1")
    statuses = {s["id"]: s["status"] for s in listed}
    assert statuses[first["id"]] == "canceled"
    assert statuses[rebuilt["id"]] == "active"


@pytest.mark.asyncio
async def test_customer_analytics_includes_dues_partial_and_orderless_stops():
    conn = _conn()
    today = ist_today_iso()
    today_d = _dt.date.fromisoformat(today)
    d1 = (today_d - _dt.timedelta(days=2)).isoformat()
    d2 = (today_d - _dt.timedelta(days=1)).isoformat()

    await conn.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_via, created_at)"
        " VALUES ('v1', '+919000000002', 'Vendor', 'vendor', NULL, 'app', '2026-12-01T00:00:00Z')"
    )
    await conn.execute(
        "INSERT INTO vendor_profile(user_id, vendor_buy_paise, customer_sell_paise, active, on_duty, updated_at)"
        " VALUES ('v1', 2300, 3000, 1, 1, '2026-12-01T00:00:00Z')"
    )
    await conn.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_via, created_at)"
        " VALUES ('u1', '+919000000001', 'Priya', 'user', 'v1', 'app', '2026-12-01T00:00:00Z')"
    )
    await conn.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, water_bill, deposit_due, cap_charge,"
        " total, payment_mode, payment_status, state, window_start, idempotency_key, created_at)"
        " VALUES"
        " ('o1', 'u1', 'a1', '[{\"sku\":\"container\",\"qty\":2}]', 2, 6000, 0, 0, 6000, 'cod', 'paid_cash', 'delivered', ?, 'k1', ?),"
        " ('o2', 'u1', 'a1', '[{\"sku\":\"container\",\"qty\":2}]', 2, 6000, 0, 0, 6000, 'cod', 'unpaid', 'delivered', ?, 'k2', ?),"
        " ('o3', 'u1', 'a1', '[{\"sku\":\"container\",\"qty\":2}]', 2, 6000, 0, 0, 6000, 'cod', 'partial_dues', 'delivered', ?, 'k3', ?)",
        (f"{d1}T08:00:00+05:30", f"{d1}T02:30:00Z", f"{d2}T08:00:00+05:30", f"{d2}T02:30:00Z", f"{today}T08:00:00+05:30", f"{today}T02:30:00Z"),
    )
    await conn.execute(
        "INSERT INTO payments(id, order_id, user_id, amount, method, provider_ref, status, created_at)"
        " VALUES ('p3', 'o3', 'u1', 3000, 'cod', 'cash:o3', 'partial', ?)",
        (f"{today}T03:00:00Z",),
    )
    # Orderless vendor stop today: 1 jar unpaid -> ₹30 billed at customer's DB sell_paise
    await conn.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('r1', ?, 'v1', 'z1', 'active')",
        (today,),
    )
    await conn.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, status, triple, synced_at)"
        " VALUES ('s1', 'r1', NULL, 'u1', 1, 1, 0, 'done', '{\"fulls_given\":1,\"cash\":0,\"upi\":0}', ?)",
        (f"{today}T04:00:00Z",),
    )
    conn.commit()

    out = await OrderRepo(conn).customer_analytics("u1", days=7)
    d7 = out["days_7"]
    assert d7["containers"] == 7
    assert d7["spent_paise"] == 21000
    assert d7["cash_paise"] == 9000   # 6000 (o1) + 3000 (o3 partial)
    assert d7["dues_paise"] == 12000  # 6000 (o2) + 3000 (o3 remainder) + 3000 (orderless stop)
    by_day = {p["date"]: p for p in out["daily_series"]}
    assert by_day[d1]["total_paise"] == 6000
    assert by_day[d2]["total_paise"] == 6000 and by_day[d2]["dues_paise"] == 6000
    assert by_day[today]["total_paise"] == 9000 and by_day[today]["cash_paise"] == 3000 and by_day[today]["dues_paise"] == 6000
