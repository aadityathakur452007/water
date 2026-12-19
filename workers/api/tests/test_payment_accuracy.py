"""Regression tests for DB-driven payment accuracy, dynamic repricing, and bounds."""
from __future__ import annotations

import uuid
from datetime import datetime, timedelta, timezone

import pytest

from app.core.errors import ValidationError
from app.core.time_utils import ist_today_iso
from app.db_d1 import AsyncSqliteConn
from app.repositories.customer_rate_repo import set_customer_rates
from app.repositories.order_repo import OrderRepo
from app.services.rider_service import RiderService
from app.services.vendor_service import VendorService
from tests.test_vendor_ops_and_cycles import _make_db, _seed_vendor_and_rider


@pytest.mark.asyncio
async def test_separated_order_and_past_dues_and_overpay_rejected():
    raw = _make_db()
    conn = AsyncSqliteConn(raw)
    _seed_vendor_and_rider(raw)
    vsvc = VendorService(conn)
    rsvc = RiderService(conn)

    cust = await vsvc.add_customer("v1", {
        "name": "Split Dues",
        "phone": "9826012345",
        "address": "10 Main Rd",
        "refill_paise": 3500,
        "container_paise": 4000,
        "opening_dues_paise": 5000,
    })
    cid = cust["customer_id"]
    day = ist_today_iso()
    now = datetime.now(timezone.utc).isoformat()
    oid = uuid.uuid4().hex
    rid = uuid.uuid4().hex
    sid = uuid.uuid4().hex

    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, water_bill, deposit_due, total,"
        " payment_mode, payment_status, state, idempotency_key, window_start, created_at)"
        " VALUES (?, ?, (SELECT id FROM addresses WHERE user_id=? LIMIT 1), ?, 1, 3500, 0, 3500,"
        " 'cod', 'unpaid', 'assigned', ?, ?, ?)",
        (oid, cid, cid, '[{"sku":"refill","qty":1}]', f"ord:{oid}", f"{day}T08:00:00", now),
    )
    raw.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES (?, ?, 'v1', '', 'active')",
        (rid, day),
    )
    raw.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp,"
        " status, version, pod_otp, pod_otp_expires_at)"
        " VALUES (?, ?, ?, ?, 1, 1, 0, 'pending', 1, '1234', ?)",
        (sid, rid, oid, cid, (datetime.now(timezone.utc) + timedelta(hours=12)).isoformat()),
    )
    raw.commit()

    vroute = await vsvc.today_route("v1", day)
    vstop = vroute["stops"][0]
    assert vstop["order_amount_due"] == 3500
    assert vstop["past_dues"] == 5000
    assert vstop["amount_due"] == 8500
    assert vstop["daily_rate_paise"] == 3500

    vdetail = await vsvc.get_stop("v1", sid)
    assert vdetail["order_amount_due"] == 3500
    assert vdetail["past_dues"] == 5000
    assert vdetail["amount_due"] == 8500
    assert vdetail["is_offline_customer"] is True

    rroute = await rsvc.routes_today("r1", day)
    rstop = rroute["stops"][0]
    assert rstop["order_amount_due"] == 3500
    assert rstop["past_dues"] == 5000
    assert rstop["amount_due"] == 8500
    assert rstop["daily_rate_paise"] == 3500

    # 046 COD derive: over-collection settles order + past dues and credits
    # the excess as advance (9000 = 8500 due + 500 advance).
    await rsvc.complete_stop("r1", sid, {
        "delivery_otp": "",
        "empties_count": 0,
        "cash": 9000,
    })
    ord_row = raw.execute("SELECT payment_status FROM orders WHERE id = ?", (oid,)).fetchone()
    led_row = raw.execute(
        "SELECT dues, advance_paise FROM ledger WHERE customer_id = ?", (cid,)).fetchone()
    prof_row = raw.execute("SELECT in_hand FROM vendor_profile WHERE user_id = 'v1'").fetchone()
    assert ord_row["payment_status"] == "paid_cash"
    assert int(led_row["dues"]) == 0
    assert int(led_row["advance_paise"]) == 500
    assert int(prof_row["in_hand"]) == 9000


@pytest.mark.asyncio
async def test_rate_change_reprices_pending_cod_orders_only_and_advance_paid_skips_dues():
    raw = _make_db()
    conn = AsyncSqliteConn(raw)
    _seed_vendor_and_rider(raw)
    vsvc = VendorService(conn)

    cust = await vsvc.add_customer("v1", {
        "name": "Dynamic Rate Cust",
        "phone": "9826054321",
        "address": "22 Lake View",
        "refill_paise": 2800,
        "container_paise": 3000,
        "start_subscription": True,
        "initial_paid_days": 5,
    })
    cid = cust["customer_id"]
    sub_id = cust["subscription_id"]
    day = ist_today_iso()
    now = datetime.now(timezone.utc).isoformat()
    addr_id = raw.execute("SELECT id FROM addresses WHERE user_id = ? LIMIT 1", (cid,)).fetchone()["id"]

    oid_pending = uuid.uuid4().hex
    oid_delivered = uuid.uuid4().hex
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, water_bill, deposit_due, total,"
        " payment_mode, payment_status, state, idempotency_key, window_start, created_at)"
        " VALUES (?, ?, ?, ?, 2, 5600, 0, 5600, 'cod', 'unpaid', 'assigned', ?, ?, ?)",
        (oid_pending, cid, addr_id, '[{"sku":"refill","qty":2}]', f"ord:{oid_pending}", f"{day}T08:00:00", now),
    )
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, water_bill, deposit_due, total,"
        " payment_mode, payment_status, state, idempotency_key, window_start, created_at)"
        " VALUES (?, ?, ?, ?, 1, 2800, 0, 2800, 'cod', 'unpaid', 'delivered', ?, ?, ?)",
        (oid_delivered, cid, addr_id, '[{"sku":"refill","qty":1}]', f"ord:{oid_delivered}", f"{day}T06:00:00", now),
    )
    raw.commit()

    res = await set_customer_rates(conn, "v1", cid, 4000, 4500)
    assert res["repriced_orders"] == 1
    p_row = raw.execute("SELECT water_bill, total FROM orders WHERE id = ?", (oid_pending,)).fetchone()
    d_row = raw.execute("SELECT water_bill, total FROM orders WHERE id = ?", (oid_delivered,)).fetchone()
    assert int(p_row["water_bill"]) == 8000 and int(p_row["total"]) == 8000
    assert int(d_row["water_bill"]) == 2800 and int(d_row["total"]) == 2800

    # Advance-paid subscription order must NOT post ledger.dues when delivered
    oid_sub = uuid.uuid4().hex
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, water_bill, deposit_due, total,"
        " payment_mode, payment_status, state, idempotency_key, window_start, created_at)"
        " VALUES (?, ?, ?, ?, 1, 4000, 0, 4000, 'cod', 'unpaid', 'dispatched', ?, ?, ?)",
        (oid_sub, cid, addr_id, '[{"sku":"refill","qty":1}]', f"POST /v1/orders:sub:{sub_id}:{day}", f"{day}T08:00:00", now),
    )
    raw.commit()
    await OrderRepo(conn).transition(oid_sub, "delivered", {"id": "v1", "role": "vendor"}, "advance covered")
    led_after = raw.execute("SELECT dues FROM ledger WHERE customer_id = ?", (cid,)).fetchone()
    assert led_after is None or int(led_after["dues"]) == 0


@pytest.mark.asyncio
async def test_vendor_daily_mark_and_payment_days_enforce_limits():
    raw = _make_db()
    conn = AsyncSqliteConn(raw)
    _seed_vendor_and_rider(raw)
    vsvc = VendorService(conn)

    cust = await vsvc.add_customer("v1", {
        "name": "Limit Guard",
        "phone": "9826076543",
        "address": "11 Cedar Ln",
        "refill_paise": 3000,
        "start_subscription": True,
    })
    cid = cust["customer_id"]

    # 046 COD derive: no cash caps — excess over charge+dues is advance credit.
    out = await vsvc.mark_daily_delivery("v1", cid, {
        "delivered": True,
        "fulls_given": 1,
        "empties_returned": 0,
        "paid_today": True,
        "cash_paise": 9900,
    })
    # charge uses refill rate 3000; dues 0 -> advance 6900.
    assert out["advance_balance_paise"] == 6900

    out2 = await vsvc.record_payment_days("v1", cid, {
        "days_paid": 2,
        "cash_paise": 10000,
    })
    assert out2["advance_balance_paise"] == 6900 + 10000
