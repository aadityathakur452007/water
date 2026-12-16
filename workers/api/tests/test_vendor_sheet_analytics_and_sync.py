from __future__ import annotations

from datetime import datetime, timezone
from pathlib import Path

import pytest

from app.api.v1.admin.users import AdminCreateCustomerIn, admin_create_customer
from app.core.errors import ConflictError, NotFoundError, ValidationError
from app.core.time_utils import ist_today_iso
from app.db import get_connection
from app.db_d1 import AsyncSqliteConn
from app.db_schema import reset_schema_cache
from app.services.rider_service import RiderService
from app.services.vendor_service import VendorService

API_ROOT = Path(__file__).resolve().parents[1]


def _make_db():
    reset_schema_cache()
    c = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        c.executescript(p.read_text(encoding="utf-8"))
    return c


def _seed_actors(raw):
    now = datetime.now(timezone.utc).isoformat()
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at)"
        " VALUES ('v1', '+919999000011', 'Vendor Alpha', 'vendor', 0, ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, on_duty, in_hand, per_stop_fee)"
        " VALUES ('v1', 1, 0, 500)",
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id, created_at)"
        " VALUES ('r1', '+919999000022', 'Rider One', 'rider', 0, 'v1', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO rider_profile(user_id, duty_status) VALUES ('r1', 'on_duty')",
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at)"
        " VALUES ('adm1', '+919999000099', 'Admin One', 'admin', 0, ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, password_hash, assigned_vendor_id,"
        " is_offline_customer, created_via, created_at)"
        " VALUES ('u_app', '+919826100001', 'App Signup User', 'user', 'pbkdf2$h', 'v1', 0, 'app', ?)",
        (now,),
    )
    raw.commit()


@pytest.mark.asyncio
async def test_subscription_upsert_on_existing_vendor_customer():
    raw = _make_db()
    _seed_actors(raw)
    conn = AsyncSqliteConn(raw)
    vsvc = VendorService(conn)

    added = await vsvc.add_customer(
        "v1",
        {"name": "Ramesh Gupta", "phone": "9826100002", "address": "42 MP Nagar", "pincode": "462011"},
    )
    cid = added["customer_id"]

    # Create monthly plan on existing customer without initial subscription
    created = await vsvc.upsert_customer_subscription(
        "v1",
        cid,
        {
            "status": "active",
            "qty": 2,
            "schedule_type": "daily",
            "sku_mix": "refill",
            "billing_cycle": "monthly",
            "billing_mode": "monthly_postpaid",
            "paid_days": 15,
        },
    )
    assert created["status"] == "active"
    assert created["qty"] == 2
    assert created["paid_through_date"] is not None

    # Update to paused alternate weekly container plan
    paused = await vsvc.upsert_customer_subscription(
        "v1",
        cid,
        {
            "status": "paused",
            "qty": 3,
            "schedule_type": "alternate",
            "sku_mix": "container",
            "billing_cycle": "15_days",
            "billing_mode": "monthly_prepaid",
        },
    )
    assert paused["status"] == "paused"
    assert paused["qty"] == 3
    assert paused["sku_mix"] == "container"

    # today_customers reflects subscription metadata
    custs = await vsvc.today_customers("v1")
    by_id = {c["customer_id"]: c for c in custs["customers"]}
    assert by_id[cid]["subscription_status"] == "paused"
    assert by_id[cid]["subscription_qty"] == 3
    assert by_id[cid]["subscription_schedule"] == "alternate"

    # Cancel sets canceled_at cleanly without breaking status CHECK constraint
    canceled = await vsvc.upsert_customer_subscription(
        "v1",
        cid,
        {"status": "canceled", "qty": 3, "schedule_type": "alternate", "sku_mix": "container"},
    )
    assert canceled["status"] == "canceled"

    with pytest.raises(NotFoundError):
        await vsvc.upsert_customer_subscription("other_vendor", cid, {"status": "active", "qty": 1})


@pytest.mark.asyncio
async def test_daily_excel_sheet_commit_earnings_and_analytics():
    raw = _make_db()
    _seed_actors(raw)
    conn = AsyncSqliteConn(raw)
    vsvc = VendorService(conn)
    today = ist_today_iso()

    added = await vsvc.add_customer(
        "v1",
        {
            "name": "Sita Verma",
            "phone": "9826100003",
            "refill_paise": 3000,
            "container_paise": 3500,
            "opening_held": 1,
            "opening_dues_paise": 2000,
        },
    )
    cid = added["customer_id"]

    # Batch commit: regular delivery (2 jars cash = 6000 + 2000 dues) + 1 extra jar (UPI = 3000) + walk-in guest order (cash = 6000)
    sheet = await vsvc.commit_daily_sheet(
        "v1",
        {
            "date": today,
            "customer_entries": [
                {
                    "customer_id": cid,
                    "delivery_qty": 2,
                    "extra_qty": 1,
                    "sku": "refill_20l",
                    "empties_returned": 1,
                    "payment_mode": "cash",
                    "collected_paise": 6000,
                    "dues_collected_paise": 2000,
                },
            ],
            "guest_entries": [
                {
                    "sale_kind": "guest_order",
                    "customer_label": "Walk-in Shop Event",
                    "sku": "container_20l",
                    "qty": 2,
                    "empties_returned": 0,
                    "unit_paise": 3000,
                    "payment_mode": "cash",
                    "idempotency_key": "guest-evt-1",
                },
                {
                    "sale_kind": "guest_order",
                    "customer_label": "Office Counter",
                    "sku": "refill_20l",
                    "qty": 3,
                    "empties_returned": 3,
                    "payment_mode": "upi",
                    "idempotency_key": "guest-evt-2",
                },
            ],
        },
    )
    assert sheet["saved_stops"] == 1
    assert sheet["saved_sales"] == 3
    # Total jars = 2 (delivery) + 1 (extra cash/upi -> note extra inherits cash unless delivery) + 2 (guest) + 3 (guest) = 8
    totals = sheet["totals"]
    assert totals["total_jars"] == 8
    assert totals["guest_jars"] == 5
    assert totals["extra_jars"] == 1
    # Cash = 6000 + 2000 (customer delivery + dues) + 3000 (customer extra) + 6000 (walk-in) = 17000
    assert totals["cash_paise"] == 17000
    # UPI = 3 * 2800 (default refill) = 8400
    assert totals["upi_paise"] == 8400
    assert totals["in_hand_paise"] == 17000

    # Earnings reflects stops + vendor_counter_sales accurately
    earn = await vsvc.earnings("v1", today)
    assert earn["cash_total"] == 17000
    assert earn["vendor_cash_today"] == 17000
    assert earn["upi_total"] == 8400
    assert earn["in_hand"] == 17000
    assert earn["counter_jars_today"] == 6

    # Re-committing same guest idempotency key does NOT duplicate
    dup = await vsvc.commit_daily_sheet(
        "v1",
        {
            "date": today,
            "guest_entries": [
                {
                    "sale_kind": "guest_order",
                    "customer_label": "Walk-in Shop Event",
                    "sku": "container_20l",
                    "qty": 2,
                    "unit_paise": 3000,
                    "payment_mode": "cash",
                    "idempotency_key": "guest-evt-1",
                },
            ],
        },
    )
    assert dup["totals"]["cash_paise"] == 17000

    # Guest udhaar without customer_label fails validation
    with pytest.raises(ValidationError):
        await vsvc.commit_daily_sheet(
            "v1",
            {
                "date": today,
                "guest_entries": [
                    {"sale_kind": "guest_order", "customer_label": "", "qty": 1, "payment_mode": "udhaar"},
                ],
            },
        )

    # Analytics reflects real DB figures
    analytics = await vsvc.analytics_dashboard("v1", days=7)
    assert analytics["window_days"] == 7
    assert analytics["summary"]["total_collected_paise"] == 25400
    assert analytics["summary"]["cash_collected_paise"] == 17000
    assert analytics["summary"]["upi_collected_paise"] == 8400
    assert analytics["summary"]["total_jars"] == 8
    assert analytics["summary"]["guest_jars"] == 5
    assert analytics["customers"]["vendor_created"] == 1
    assert analytics["customers"]["shodasha_app"] == 1
    assert analytics["customers"]["new_in_window"] == 2
    assert len(analytics["daily_series"]) == 7


@pytest.mark.asyncio
async def test_rider_vendor_customer_sync_and_admin_create():
    raw = _make_db()
    _seed_actors(raw)
    conn = AsyncSqliteConn(raw)
    vsvc = VendorService(conn)
    rsvc = RiderService(conn)
    today = ist_today_iso()

    # Admin creates a vendor-entered customer and a Shodasha app customer
    admin_actor = {"id": "adm1", "role": "admin"}
    c_vendor = await admin_create_customer(
        AdminCreateCustomerIn(
            name="Admin Added Vendor Cust",
            phone="9826200001",
            address="15 Arera Colony",
            pincode="462016",
            created_via="vendor",
            vendor_id="v1",
            refill_paise=2600,
            container_paise=3200,
            opening_held=2,
            start_subscription=True,
            sub_qty=2,
        ),
        conn=conn,
        user=admin_actor,
    )
    assert c_vendor["created_via"] == "vendor"
    assert c_vendor["is_offline_customer"] is True

    c_app = await admin_create_customer(
        AdminCreateCustomerIn(
            name="Admin Added Shodasha Cust",
            phone="9826200002",
            created_via="app",
            vendor_id="v1",
        ),
        conn=conn,
        user=admin_actor,
    )
    assert c_app["created_via"] == "app"
    assert c_app["is_offline_customer"] is False

    # Duplicate phone blocked
    with pytest.raises(ConflictError):
        await admin_create_customer(
            AdminCreateCustomerIn(
                name="Dup", phone="9826200001", created_via="vendor", vendor_id="v1",
            ),
            conn=conn,
            user=admin_actor,
        )

    # Rider lists synced vendor customers (sees both origin types + subscription status)
    synced = await rsvc.list_vendor_customers("r1")
    by_id = {c["customer_id"]: c for c in synced["customers"]}
    assert by_id[c_vendor["customer_id"]]["created_via"] == "vendor"
    assert by_id[c_vendor["customer_id"]]["is_offline_customer"] is True
    assert by_id[c_vendor["customer_id"]]["subscription_status"] == "active"
    assert by_id[c_app["customer_id"]]["created_via"] == "app"

    # On-duty rider records quick OTP-less extra jar delivery -> syncs to earnings + rider route summary
    sale = await rsvc.record_counter_sale(
        "r1",
        {
            "sale_kind": "extra_jars",
            "customer_id": c_vendor["customer_id"],
            "sku": "refill_20l",
            "qty": 2,
            "empties_returned": 1,
            "payment_mode": "cash",
        },
    )
    assert sale["cash_paise"] == 5200  # 2 * custom rate 2600

    route = await rsvc.routes_today("r1", today)
    assert route["summary"]["cash_collected_today"] == 5200

    earn = await vsvc.earnings("v1", today)
    assert earn["rider_cash_today"] == 5200
    assert earn["in_hand"] == 5200


@pytest.mark.asyncio
async def test_rollup_row_and_analytics_cache_invalidation():
    """ADR-293: writes bump vendor_day_rollup and invalidate cached analytics."""
    from app.core import memo

    raw = _make_db()
    _seed_actors(raw)
    conn = AsyncSqliteConn(raw)
    vsvc = VendorService(conn)
    today = ist_today_iso()

    await vsvc.analytics_dashboard("v1", days=7)  # warm the cache
    key = "vendor-analytics:v1:7"
    assert memo.get(key) is not None
    ver_before = memo.version(key)

    await vsvc.record_counter_sale(
        "v1",
        {"sale_kind": "guest_order", "customer_label": "Rollup Guest",
         "sku": "refill_20l", "qty": 2, "payment_mode": "cash"},
        actor_id="v1",
    )
    assert memo.version(key) > ver_before
    assert memo.get(key) is None  # invalidated by the write bump

    row = raw.execute(
        "SELECT counter_jars, guest_jars, cash_paise, rider_cash_paise, vendor_cash_paise"
        " FROM vendor_day_rollup WHERE vendor_id = 'v1' AND day = ?",
        (today,),
    ).fetchone()
    assert row is not None
    assert row["counter_jars"] == 2
    assert row["guest_jars"] == 2
    assert row["cash_paise"] == 5600
    assert row["vendor_cash_paise"] == 5600

    analytics = await vsvc.analytics_dashboard("v1", days=7)
    assert analytics["summary"]["guest_jars"] == 2
    assert analytics["summary"]["cash_collected_paise"] == 5600
