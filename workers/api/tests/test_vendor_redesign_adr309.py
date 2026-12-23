"""Tests for ADR-309: vendor delete_customer CHECK fix + Shodasha/Own earnings & chart split."""

from __future__ import annotations

import datetime as _dt
import json
import sys
import uuid
from pathlib import Path

import pytest

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.core.errors import ConflictError  # noqa: E402
from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.services.vendor_service import VendorService  # noqa: E402


def _setup_db():
    reset_schema_cache()
    c = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        if p.name in ("009_demo.sql", "011_port.sql"):
            continue
        c.executescript(p.read_text(encoding="utf-8"))
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    c.execute(
        "INSERT INTO users(id, phone, name, role, created_via, created_at) VALUES ('v1', '+919826011111', 'QA Vendor', 'vendor', 'app', ?)",
        (now,),
    )
    c.execute(
        "INSERT INTO vendor_profile(user_id, active, on_duty, in_hand, vendor_buy_paise, customer_sell_paise, updated_at)"
        " VALUES ('v1', 1, 1, 0, 2300, 3000, ?)",
        (now,),
    )
    c.commit()
    return c, AsyncSqliteConn(c)


@pytest.mark.asyncio
async def test_vendor_delete_customer_with_active_subscription_preserves_history():
    raw, conn = _setup_db()
    svc = VendorService(conn)

    res = await svc.add_customer("v1", {
        "name": "Kirana Regular",
        "phone": "9826044001",
        "container_paise": 2600,
    })
    cid = res["customer_id"]
    await svc.upsert_customer_subscription("v1", cid, {
        "status": "active",
        "qty": 2,
        "schedule_type": "daily",
        "sku_mix": "container",
    })
    # Record a past delivered order for history
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    day = ist_today_iso()
    raw.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('r-del', ?, 'v1', 'z1', 'open')",
        (day,),
    )
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, water_bill, deposit_due, total, payment_mode, payment_status, state, window_start, idempotency_key, created_at)"
        " VALUES ('o-del-1', ?, 'a-del', ?, 1, 2600, 0, 2600, 'cod', 'paid_cash', 'delivered', ?, 'k-del', ?)",
        (cid, json.dumps([{"sku": "container", "qty": 1}]), f"{day}T08:00:00+05:30", now),
    )
    raw.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, status, triple)"
        " VALUES ('s-del-1', 'r-del', 'o-del-1', ?, 1, 1, 1, 'done', ?)",
        (cid, json.dumps({"fulls_given": 1, "empties_back": 1, "cash": 2600, "upi": 0})),
    )
    raw.commit()

    out = await svc.delete_customer("v1", cid)
    assert out == {"deleted": True, "customer_id": cid}

    u = raw.execute("SELECT is_archived, assigned_vendor_id FROM users WHERE id = ?", (cid,)).fetchone()
    assert u["is_archived"] == 1
    assert u["assigned_vendor_id"] is None

    sub = raw.execute("SELECT status, canceled_at FROM subscriptions WHERE user_id = ?", (cid,)).fetchone()
    assert sub["status"] == "paused"
    assert sub["canceled_at"] is not None

    # Order history remains intact
    o = raw.execute("SELECT total, state FROM orders WHERE id = 'o-del-1'").fetchone()
    assert o["total"] == 2600
    assert o["state"] == "delivered"


@pytest.mark.asyncio
async def test_vendor_delete_rejects_shodasha_app_customer():
    raw, conn = _setup_db()
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_via, created_at)"
        " VALUES ('u-app-1', '+919826099999', 'App User', 'user', 'v1', 'app', ?)",
        (now,),
    )
    raw.commit()
    svc = VendorService(conn)

    with pytest.raises(ConflictError) as exc:
        await svc.delete_customer("v1", "u-app-1")
    assert exc.value.details["code"] == "CUSTOMER_MANAGED_BY_ADMIN"


@pytest.mark.asyncio
async def test_vendor_earnings_and_analytics_split_shodasha_vs_own():
    raw, conn = _setup_db()
    day = ist_today_iso()
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()

    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_via, created_at) VALUES"
        " ('u-app', '+919826000010', 'App Customer', 'user', 'v1', 'app', ?),"
        " ('u-own', '+919826000011', 'Own Customer', 'user', 'v1', 'vendor', ?)",
        (now, now),
    )
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, label, formatted, pincode, serviceable, created_at) VALUES"
        " ('a-app', 'u-app', 'home', 'Home', 'Addr 1', '462011', 1, ?),"
        " ('a-own', 'u-own', 'home', 'Shop', 'Addr 2', '462011', 1, ?)",
        (now, now),
    )
    raw.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('rt-1', ?, 'v1', 'z1', 'open')",
        (day,),
    )
    items1 = json.dumps([{"sku": "container", "qty": 1}])
    # Shodasha app customer: sell 3000 (₹30), buy 2300 (₹23), margin 700 (₹7)
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, water_bill, deposit_due, total, payment_mode, payment_status, state, window_start, idempotency_key, created_at, platform_margin_paise, vendor_buy_paise)"
        " VALUES ('o-app', 'u-app', 'a-app', ?, 1, 3000, 0, 3000, 'cod', 'paid_cash', 'delivered', ?, ?, ?, 700, 2300)",
        (items1, f"{day}T08:00:00+05:30", uuid.uuid4().hex, now),
    )
    # Vendor own customer: rate 2600 (₹26), buy 0, margin 0
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, water_bill, deposit_due, total, payment_mode, payment_status, state, window_start, idempotency_key, created_at, platform_margin_paise, vendor_buy_paise)"
        " VALUES ('o-own', 'u-own', 'a-own', ?, 1, 2600, 0, 2600, 'cod', 'paid_cash', 'delivered', ?, ?, ?, 0, 0)",
        (items1, f"{day}T09:00:00+05:30", uuid.uuid4().hex, now),
    )
    raw.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, status, triple) VALUES"
        " ('st-app', 'rt-1', 'o-app', 'u-app', 1, 1, 1, 'done', ?),"
        " ('st-own', 'rt-1', 'o-own', 'u-own', 2, 1, 1, 'done', ?)",
        (
            json.dumps({"fulls_given": 1, "empties_back": 1, "cash": 3000, "upi": 0}),
            json.dumps({"fulls_given": 1, "empties_back": 1, "cash": 2600, "upi": 0}),
        ),
    )
    raw.commit()

    svc = VendorService(conn)
    earn = await svc.earnings("v1", shift=day)
    assert earn["vendor_net_today_paise"] == 4900
    assert earn["shodasha_margin_today_paise"] == 700
    assert earn["shodasha_share_today_paise"] == 2300
    assert earn["vendor_own_today_paise"] == 2600
    assert earn["shodasha_jars_today"] == 1
    assert earn["vendor_own_jars_today"] == 1

    analytics = await svc.analytics_dashboard("v1", days=7)
    s = analytics["summary"]
    assert s["vendor_net_earnings_paise"] == 4900
    assert s["shodasha_margin_paise"] == 700
    assert s["shodasha_jars"] == 1
    assert s["vendor_own_jars"] == 1
    today_pt = [p for p in analytics["daily_series"] if p["date"] == day][0]
    assert today_pt["vendor_shodasha_share_paise"] == 2300
    assert today_pt["shodasha_margin_paise"] == 700
    assert today_pt["vendor_own_collected_paise"] == 2600
    assert today_pt["vendor_net_paise"] == 4900
