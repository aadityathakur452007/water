from __future__ import annotations

from datetime import datetime, timedelta, timezone
from pathlib import Path
import uuid

import pytest

from app.core.errors import ConflictError, ValidationError
from app.core.time_utils import ist_today_iso
from app.db import get_connection
from app.db_d1 import AsyncSqliteConn
from app.repositories.customer_rate_repo import vendor_supports_refill
from app.services.rider_service import RiderService
from app.services.subscription._common import SubValidationError
from app.services.subscription_service import SubscriptionService
from app.services.vendor_service import VendorService

API_ROOT = Path(__file__).resolve().parents[1]


def _make_db():
    c = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        c.executescript(p.read_text(encoding="utf-8"))
    return c


def _seed_vendor_and_rider(raw):
    now = datetime.now(timezone.utc).isoformat()
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at) VALUES (?, ?, ?, 'vendor', 0, ?)",
        ("v1", "+919826011111", "Vendor One", now),
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, active, on_duty, in_hand, supports_refill) VALUES ('v1', 1, 1, 0, 1)",
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id, created_at)"
        " VALUES ('r1', '+919826033333', 'Rider One', 'rider', 0, 'v1', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO rider_profile(user_id, duty_status) VALUES ('r1', 'on_duty')",
    )
    raw.commit()


@pytest.mark.asyncio
async def test_delete_customer_requires_dues_collection_first():
    raw = _make_db()
    conn = AsyncSqliteConn(raw)
    _seed_vendor_and_rider(raw)
    svc = VendorService(conn)

    res = await svc.add_customer("v1", {
        "name": "Ramesh",
        "phone": "9826044444",
        "opening_dues_paise": 5600,
    })
    cid = res["customer_id"]

    with pytest.raises(ConflictError) as exc:
        await svc.delete_customer("v1", cid)
    assert exc.value.details["code"] == "DUES_PENDING"
    assert exc.value.details["dues_paise"] == 5600

    col = await svc.collect_customer_dues("v1", cid)
    assert col["collected_paise"] == 5600
    assert col["remaining_dues_paise"] == 0

    deleted = await svc.delete_customer("v1", cid)
    assert deleted["deleted"] is True

    custs = await svc.today_customers("v1")
    assert all(c["customer_id"] != cid for c in custs["customers"])


@pytest.mark.asyncio
async def test_offline_otp_bypass_empty_return_on_zero_held_and_unpaid_today():
    raw = _make_db()
    conn = AsyncSqliteConn(raw)
    _seed_vendor_and_rider(raw)
    vsvc = VendorService(conn)
    rsvc = RiderService(conn)

    cust = await vsvc.add_customer("v1", {
        "name": "Offline User",
        "phone": "9826055555",
        "address": "12 Main Rd",
        "opening_held": 0,
    })
    cid = cust["customer_id"]
    day = ist_today_iso()
    now = datetime.now(timezone.utc).isoformat()
    oid = uuid.uuid4().hex
    rid = uuid.uuid4().hex
    sid = uuid.uuid4().hex

    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, deposit_due, total,"
        " payment_mode, payment_status, state, idempotency_key, window_start, created_at)"
        " VALUES (?, ?, (SELECT id FROM addresses WHERE user_id=? LIMIT 1), ?, 1, 0, 2800,"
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

    route = await rsvc.routes_today("r1", day)
    stop = route["stops"][0]
    assert stop["is_offline_customer"] is True
    assert stop["max_empties"] == 1  # unlocked for ₹28 refill even when held == 0

    # Complete without OTP and mark customer did not pay today
    done = await rsvc.complete_stop("r1", sid, {
        "delivery_otp": "",
        "empties_count": 1,
        "cash": 0,
        "unpaid_today": True,
    })
    assert done["status"] == "delivered"

    led = await vsvc.ledger.get(cid)
    assert led["held"] == 0
    assert led["dues"] == 2800

    earn = await vsvc.earnings("v1", day)
    assert earn["in_hand"] == 0
    assert earn["cash_total"] == 0


@pytest.mark.asyncio
async def test_vendor_daily_mark_and_payment_cycles():
    raw = _make_db()
    conn = AsyncSqliteConn(raw)
    _seed_vendor_and_rider(raw)
    vsvc = VendorService(conn)

    cust = await vsvc.add_customer("v1", {
        "name": "Cycle User",
        "phone": "9826066666",
        "address": "44 Park St",
        "start_subscription": True,
        "billing_cycle": "weekly",
        "initial_paid_days": 7,
    })
    cid = cust["customer_id"]

    # Vendor marks daily delivery (2 fulls, 1 empty, paid)
    mark = await vsvc.mark_daily_delivery("v1", cid, {
        "delivered": True,
        "fulls_given": 2,
        "empties_returned": 1,
        "paid_today": True,
        "cash_paise": 5600,
    })
    assert mark["fulls_given"] == 2
    assert mark["dues_added_paise"] == 0

    earn = await vsvc.earnings("v1")
    assert earn["vendor_cash_today"] == 5600
    assert earn["rider_cash_today"] == 0
    assert earn["in_hand"] == 5600

    # Record 15 more days paid
    pay = await vsvc.record_payment_days("v1", cid, {
        "days_paid": 15,
        "cash_paise": 42000,
        "billing_cycle": "15_days",
    })
    assert pay["days_paid"] == 15
    assert pay["billing_cycle"] == "15_days"
    assert pay["paid_through_date"] is not None


@pytest.mark.asyncio
async def test_non_refill_vendor_blocks_refill_orders_and_subscriptions():
    raw = _make_db()
    conn = AsyncSqliteConn(raw)
    _seed_vendor_and_rider(raw)
    raw.execute("UPDATE vendor_profile SET supports_refill = 0 WHERE user_id = 'v1'")
    raw.commit()
    vsvc = VendorService(conn)

    cust = await vsvc.add_customer("v1", {
        "name": "Jar Only Cust",
        "phone": "9826077777",
        "address": "99 Lake Rd",
    })
    cid = cust["customer_id"]
    addr_id = raw.execute("SELECT id FROM addresses WHERE user_id = ? LIMIT 1", (cid,)).fetchone()["id"]

    assert await vendor_supports_refill(conn, cid) is False

    ssvc = SubscriptionService(conn)
    with pytest.raises(SubValidationError) as exc:
        await ssvc.create(cid, {
            "address_id": addr_id,
            "qty": 1,
            "sku_mix": "refill",
            "schedule_type": "daily",
            "payment_method": "cod",
            "billing_mode": "monthly_postpaid",
        })
    assert exc.value.details["code"] == "VENDOR_NO_REFILL"


@pytest.mark.asyncio
async def test_rider_cash_not_double_counted_and_cancel_skips_paid_or_udhaar():
    raw = _make_db()
    conn = AsyncSqliteConn(raw)
    _seed_vendor_and_rider(raw)
    vsvc = VendorService(conn)
    rsvc = RiderService(conn)

    # Customer with prior dues (2800) + COD order (2800) -> Rider collects 5600
    cust = await vsvc.add_customer("v1", {
        "name": "NoDoubleCount",
        "phone": "9826088888",
        "address": "10 Oak Rd",
        "opening_dues_paise": 2800,
    })
    cid = cust["customer_id"]
    day = ist_today_iso()
    now = datetime.now(timezone.utc).isoformat()
    oid = uuid.uuid4().hex
    rid = uuid.uuid4().hex
    sid = uuid.uuid4().hex

    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, deposit_due, total,"
        " payment_mode, payment_status, state, idempotency_key, window_start, created_at)"
        " VALUES (?, ?, (SELECT id FROM addresses WHERE user_id=? LIMIT 1), ?, 1, 0, 2800,"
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

    await rsvc.complete_stop("r1", sid, {
        "delivery_otp": "",
        "empties_count": 0,
        "cash": 2800,
    })
    prof = raw.execute("SELECT in_hand FROM vendor_profile WHERE user_id = 'v1'").fetchone()
    # Must be exactly 2800, never 5600 (no double-counting between pod_complete and cash_post)
    assert int(prof["in_hand"]) == 2800

    # Test subscription cancel skips orders covered by paid_through_date
    cust2 = await vsvc.add_customer("v1", {
        "name": "AdvanceSubCust",
        "phone": "9826099999",
        "address": "20 Pine Rd",
        "start_subscription": True,
        "initial_paid_days": 5,
    })
    cid2 = cust2["customer_id"]
    sub_id2 = cust2["subscription_id"]
    oid2 = uuid.uuid4().hex
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, deposit_due, total,"
        " payment_mode, payment_status, state, idempotency_key, window_start, created_at)"
        " VALUES (?, ?, (SELECT id FROM addresses WHERE user_id=? LIMIT 1), ?, 1, 0, 2800,"
        " 'cod', 'unpaid', 'delivered', ?, ?, ?)",
        (oid2, cid2, cid2, '[{"sku":"refill","qty":1}]', f"sub:{sub_id2}:{day}", f"{day}T06:00:00", now),
    )
    raw.commit()

    cancel_res = await SubscriptionService(conn).cancel(cid2, sub_id2)
    assert cancel_res["unpaid_dues_posted_paise"] == 0
    assert cancel_res["total_dues_paise"] == 0
