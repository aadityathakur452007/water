"""Tests for vendor-customer delivery verification, app-join OTP backfill, and order sync."""

from __future__ import annotations

import sqlite3
from pathlib import Path

import pytest

from app.core.errors import ConflictError, ValidationError
from app.core.time_utils import ist_today_iso
from app.db import init_schema
from app.db_d1 import AsyncSqliteConn
from app.repositories.order_repo import OrderRepo
from app.repositories.user_repo import UserRepo
from app.services.auth_service import AuthService
from app.services.order_service import OrderService
from app.services.rider_service import RiderService
from app.services.vendor_service import VendorService

MIGRATIONS_DIR = Path(__file__).resolve().parents[1] / "src" / "app" / "db" / "migrations"


def _make_db() -> sqlite3.Connection:
    conn = sqlite3.connect(":memory:")
    conn.row_factory = sqlite3.Row
    init_schema(conn)
    for path in sorted(MIGRATIONS_DIR.glob("*.sql")):
        conn.executescript(path.read_text(encoding="utf-8"))
    return conn


def _seed_vendor_and_rider(conn: sqlite3.Connection) -> None:
    conn.execute(
        "INSERT INTO users(id, phone, name, role, kyc_status, suspended, created_at)"
        " VALUES ('v1', '+919826000010', 'Vendor One', 'vendor', 'verified', 0, datetime('now'))"
    )
    conn.execute(
        "INSERT INTO vendor_profile(user_id, active, on_duty, max_stops_per_shift, max_jars_per_shift, updated_at)"
        " VALUES ('v1', 1, 1, 50, 100, datetime('now'))"
    )
    conn.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, suspended, created_at)"
        " VALUES ('r1', '+919826000011', 'Rider One', 'rider', 'v1', 0, datetime('now'))"
    )
    conn.execute(
        "INSERT INTO rider_profile(user_id, duty_status, tracking_armed, updated_at)"
        " VALUES ('r1', 'on_duty', 1, datetime('now'))"
    )
    conn.commit()


@pytest.mark.asyncio
async def test_claim_backfills_otp_and_enforces_rider_otp_and_history():
    raw = _make_db()
    _seed_vendor_and_rider(raw)
    conn = AsyncSqliteConn(raw)
    vsvc = VendorService(conn)
    rsvc = RiderService(conn)
    today = ist_today_iso()

    # 1. Vendor adds offline customer
    added = await vsvc.add_customer("v1", {
        "name": "Ramesh Register",
        "phone": "9826000012",
        "address": "12 MP Nagar",
        "pincode": "462011",
    })
    cid = added["customer_id"]

    # Seed a pending order + stop without OTP while offline
    raw.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('rt1', ?, 'v1', '', 'open')",
        (today,),
    )
    addr = raw.execute("SELECT id FROM addresses WHERE user_id = ? LIMIT 1", (cid,)).fetchone()
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge,"
        " total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, payload_hash,"
        " quote_hash, quote_rate_version, created_at)"
        " VALUES ('ord1', ?, ?, '[{\"sku\":\"container\",\"qty\":1}]', 1, 0, 0, 3000, 0, 0, 3000,"
        " 'cod', 'unpaid', 'dispatched', ?, ?, 'k1', '', '', 'v1', datetime('now'))",
        (cid, addr["id"], f"{today}T09:00:00Z", f"{today}T09:30:00Z"),
    )
    raw.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, version, status)"
        " VALUES ('st1', 'rt1', 'ord1', ?, 1, 1, 0, 1, 'pending')",
        (cid,),
    )
    raw.commit()

    # 2. Same customer joins the User App -> flips offline=0 & backfills OTP
    auth = AuthService(conn)
    reg = await auth.user_register(
        name="Ramesh App",
        phone="9826000012",
        email=None,
        password="Password@123",
        device_id="dev-user-1",
    )
    assert reg["user_id"] == cid
    claimed_row = raw.execute(
        "SELECT assigned_vendor_id, is_offline_customer FROM users WHERE id = ?",
        (cid,),
    ).fetchone()
    assert claimed_row["assigned_vendor_id"] == "v1"
    assert claimed_row["is_offline_customer"] == 0

    st_row = raw.execute("SELECT pod_otp FROM stops WHERE id = 'st1'").fetchone()
    ord_row = raw.execute("SELECT delivery_otp FROM orders WHERE id = 'ord1'").fetchone()
    assert st_row["pod_otp"] and len(st_row["pod_otp"]) == 4
    assert ord_row["delivery_otp"] == st_row["pod_otp"]

    # 3. Vendor mark_daily_delivery & commit_daily_sheet cannot bypass OTP on app customer with pending stop
    with pytest.raises(ConflictError) as exc_mark:
        await vsvc.mark_daily_delivery("v1", cid, {"delivered": True, "fulls_given": 1})
    assert exc_mark.value.details["code"] == "APP_CUSTOMER_PENDING_STOP"

    with pytest.raises(ConflictError) as exc_sheet:
        await vsvc.commit_daily_sheet("v1", {
            "date": today,
            "customer_entries": [{"customer_id": cid, "delivery_qty": 1, "payment_mode": "cash", "collected_paise": 2800}],
        })
    assert exc_sheet.value.details["code"] == "APP_CUSTOMER_PENDING_STOP"

    # 4. Rider cannot use OTP-free counter sale on app-joined customer
    with pytest.raises(ValidationError) as exc_cs:
        await rsvc.record_counter_sale("r1", {
            "sale_kind": "extra_jars",
            "customer_id": cid,
            "qty": 1,
            "payment_mode": "cash",
        })
    assert exc_cs.value.details["code"] == "APP_CUSTOMER_OTP_REQUIRED"

    # 5. Rider uses Quick Order -> creates dispatched order with OTP visible to customer, not rider
    qo = await rsvc.create_quick_order("r1", cid, {"sku": "container_20l", "qty": 2, "empties_returned": 1})
    assert "delivery_otp" not in qo
    assert "delivery_otp" not in qo["stop"]

    osvc = OrderService(OrderRepo(conn), vsvc.ledger, __import__("app.services.pricing", fromlist=["pricing"]), {"container": 3000, "deposit": 15000})
    detail = await osvc.detail(cid, qo["order_id"])
    otp = detail["delivery_otp"]
    assert otp and len(otp) == 4

    # Rider completes quick order with OTP from User App
    res = await rsvc.complete_stop("r1", qo["stop_id"], {
        "delivery_otp": otp,
        "empties_count": 1,
        "cash": 6000,
    })
    assert res["status"] == "delivered"


@pytest.mark.asyncio
async def test_offline_pending_stop_settles_without_duplicate_and_shows_in_user_orders():
    raw = _make_db()
    _seed_vendor_and_rider(raw)
    conn = AsyncSqliteConn(raw)
    vsvc = VendorService(conn)
    rsvc = RiderService(conn)
    today = ist_today_iso()

    added = await vsvc.add_customer("v1", {
        "name": "Offline Cust",
        "phone": "9826000013",
        "address": "22 Arera",
        "pincode": "462016",
    })
    cid = added["customer_id"]

    # Seed pending scheduled stop for offline customer
    raw.execute("INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('rt2', ?, 'v1', '', 'open')", (today,))
    raw.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, version, status)"
        " VALUES ('st2', 'rt2', NULL, ?, 1, 1, 0, 1, 'pending')",
        (cid,),
    )
    raw.commit()

    # Mark daily delivery settles st2 instead of inserting duplicate seq=99
    out = await vsvc.mark_daily_delivery("v1", cid, {
        "delivered": True,
        "fulls_given": 1,
        "empties_returned": 0,
        "paid_today": True,
        "cash_paise": 2800,
    })
    assert out["stop_id"] == "st2"
    cnt = raw.execute("SELECT COUNT(*) AS c FROM stops WHERE customer_id = ?", (cid,)).fetchone()["c"]
    assert cnt == 1

    # Rider logs offline extra jars -> also surfaces in GET /v1/orders once customer joins User App
    await rsvc.record_counter_sale("r1", {
        "sale_kind": "extra_jars",
        "customer_id": cid,
        "qty": 2,
        "empties_returned": 1,
        "payment_mode": "cash",
    })

    await AuthService(conn).user_register(
        name="Offline Joined",
        phone="9826000013",
        email=None,
        password="Password@123",
        device_id="dev-user-2",
    )
    listed = await OrderRepo(conn).list_by_user(cid, limit=20)
    ids = {o["id"] for o in listed[0]}
    assert "vstop:st2" in ids
    assert any(i.startswith("vcs:") for i in ids)
    stats = await OrderRepo(conn).delivered_stats(cid)
    assert stats["total_delivered_jars"] == 3


@pytest.mark.asyncio
async def test_rider_bounds_extra_jars_cash_advance_and_extra_jar_flag():
    raw = _make_db()
    _seed_vendor_and_rider(raw)
    conn = AsyncSqliteConn(raw)
    vsvc = VendorService(conn)
    rsvc = RiderService(conn)

    # 1. App customer joins
    reg = await AuthService(conn).user_register(
        name="Bound App Cust",
        phone="9826000014",
        email=None,
        password="Password@123",
        device_id="dev-user-3",
    )
    cid = reg["user_id"]
    raw.execute("UPDATE users SET assigned_vendor_id = 'v1' WHERE id = ?", (cid,))
    raw.commit()

    # 2. Extra jars > 5 rejected on quick order & counter sale
    with pytest.raises(ValidationError):
        await rsvc.create_quick_order("r1", cid, {"sku": "container_20l", "qty": 6})
    with pytest.raises(ValidationError):
        await rsvc.record_counter_sale("r1", {"sale_kind": "guest_order", "customer_label": "Walkin", "qty": 6})

    # 3. Quick order sets is_extra_jar_order = True on detail & list
    qo = await rsvc.create_quick_order("r1", cid, {"sku": "container_20l", "qty": 2})
    osvc = OrderService(OrderRepo(conn), vsvc.ledger, __import__("app.services.pricing", fromlist=["pricing"]), {"container": 3000, "deposit": 15000})
    detail = await osvc.detail(cid, qo["order_id"])
    assert detail["is_extra_jar_order"] is True
    listed = await osvc.list(cid, limit=10)
    assert any(o["id"] == qo["order_id"] and o.get("is_extra_jar_order") is True for o in listed["data"])

    # 4. PoD rejects excess cash beyond due + ₹500 (₹60 order -> max ₹560 = 56000 paise)
    otp = detail["delivery_otp"]
    with pytest.raises(ValidationError):
        await rsvc.complete_stop("r1", qo["stop_id"], {"delivery_otp": otp, "empties_count": 0, "cash": 60000})

    # 5. Offline counter sale also rejects excess cash beyond sale + dues + ₹500
    off = await vsvc.add_customer("v1", {"name": "Off Cust", "phone": "9826000015", "address": "Arera", "pincode": "462016"})
    with pytest.raises(ValidationError):
        await rsvc.record_counter_sale("r1", {
            "sale_kind": "extra_jars",
            "customer_id": off["customer_id"],
            "qty": 1,
            "payment_mode": "cash",
            "collected_paise": 60000,
        })

