"""Regression tests for REQ-A7 (cap charge) & REQ-A7b (damage charge + lost jar settlement)."""

from __future__ import annotations

import datetime as _dt
import json
import sys
from pathlib import Path

from starlette.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api.auth_deps import get_current_user  # noqa: E402
from app.api.deps import get_db_conn  # noqa: E402
from app.api.v1 import account as acct_mod, orders as ord_mod, payments as pay_mod, rider as rider_mod, subscriptions as sub_mod  # noqa: E402
from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.main import create_app  # noqa: E402


def _setup_env(*, held: int = 3):
    reset_schema_cache()
    raw = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        if p.name in ("009_demo.sql", "011_port.sql"):
            continue
        raw.executescript(p.read_text(encoding="utf-8"))

    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    today = ist_today_iso()
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('v1', '+919900000030', 'Vendor', 'vendor', ?)",
        (now,),
    )
    raw.execute("INSERT INTO vendor_profile(user_id, active, on_duty, in_hand) VALUES ('v1', 1, 1, 0)")
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_at)"
        " VALUES ('r1', '+919900000031', 'Rider', 'rider', 'v1', ?)",
        (now,),
    )
    raw.execute("INSERT INTO rider_profile(user_id, duty_status) VALUES ('r1', 'on_duty')")
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, password_hash, is_offline_customer, created_at)"
        " VALUES ('u1', '+919900000032', 'User', 'user', 'v1', 'hash', 0, ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, label, formatted, pincode, serviceable, created_at)"
        " VALUES ('a1', 'u1', 'home', 'Home', 'B-12 Bhopal', '462011', 1, ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues, advance_paise)"
        " VALUES ('u1', ?, 0, 0, 0, 0)",
        (held,),
    )
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge,"
        " total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, created_at)"
        " VALUES ('ord-1', 'u1', 'a1', ?, 2, 0, 0, 6000, 0, 0, 6000, 'cod', 'unpaid', 'dispatched', ?, ?, 'k1', ?)",
        (json.dumps([{"sku": "container", "qty": 2}]), f"{today}T08:00:00+05:30", f"{today}T10:00:00+05:30", now),
    )
    raw.execute("INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('rt-1', ?, 'v1', 'z1', 'active')", (today,))
    raw.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, rider_id, seq, fulls_exp, empties_exp,"
        " status, pod_otp, pod_otp_expires_at, pod_attempts, version)"
        " VALUES ('stop-1', 'rt-1', 'ord-1', 'u1', 'r1', 1, 2, 2, 'pending', '123456', '2099-01-01T00:00:00Z', 0, 1)",
    )
    raw.commit()
    return raw


def test_cap_and_damage_charge_posting_on_rider_pod_and_invoice():
    raw = _setup_env(held=3)
    ac = AsyncSqliteConn(raw)
    app = create_app()
    app.dependency_overrides[get_db_conn] = lambda: ac
    rider_user = {"id": "r1", "role": "rider", "sub": "r1", "suspended": 0, "deleted_at": None, "deletion_purge_after": None}
    cust_user = {"id": "u1", "role": "user", "sub": "u1", "suspended": 0, "deleted_at": None, "deletion_purge_after": None}
    app.dependency_overrides[get_current_user] = lambda: rider_user
    app.dependency_overrides[rider_mod._rider] = lambda: rider_user
    client = TestClient(app)

    # Cannot charge both cap AND full damage on the same damaged empty (2 returned: 1 damaged -> max 1 cap)
    bad = client.post(
        "/v1/rider/stops/stop-1/complete",
        json={
            "delivery_otp": "123456",
            "fulls_given": 2,
            "empties_count": 2,
            "damaged_empties": 1,
            "caps_missing": 2,
            "cash": 6000,
        },
    )
    assert bad.status_code == 400

    # Deliver 2, return 2 empties: 1 damaged (₹650), 1 usable missing cap (₹3); customer pays ₹63 cash (water ₹60 + cap ₹3)
    res = client.post(
        "/v1/rider/stops/stop-1/complete",
        json={
            "delivery_otp": "123456",
            "fulls_given": 2,
            "empties_count": 2,
            "damaged_empties": 1,
            "empty_condition": "contaminated",
            "caps_missing": 1,
            "cash": 6300,
            "idempotency_key": "cap-dmg-1",
        },
    )
    assert res.status_code == 200, res.text

    # Order columns bumped; orders.total stays 6000 (no double-count in get_dues)
    o = raw.execute("SELECT cap_charge, damage_charge_paise, total, payment_status FROM orders WHERE id = 'ord-1'").fetchone()
    assert (o["cap_charge"], o["damage_charge_paise"], o["total"], o["payment_status"]) == (300, 65000, 6000, "paid_cash")

    # Ledger: held = 3 + 2 - 1 usable = 4; dues = 300 + 65000 - 300 paid at door = 65000
    led = raw.execute("SELECT held, dues, advance_paise FROM ledger WHERE customer_id = 'u1'").fetchone()
    assert (led["held"], led["dues"], led["advance_paise"]) == (4, 65000, 0)

    # Ledger events carry distinct ref_types ('cap', 'damage') and payments table has NO cap/damage phantom cash
    ev_types = {
        r["ref_type"]: r["d_dues"]
        for r in raw.execute("SELECT ref_type, d_dues FROM ledger_events WHERE customer_id = 'u1' AND d_dues > 0").fetchall()
    }
    assert ev_types["cap"] == 300
    assert ev_types["damage"] == 65000
    pay_sum = raw.execute("SELECT COALESCE(SUM(amount), 0) FROM payments WHERE order_id = 'ord-1'").fetchone()[0]
    assert pay_sum == 6000

    # Invoice surfaces both cap_charge and damage_charge
    app.dependency_overrides[get_current_user] = lambda: cust_user
    app.dependency_overrides[pay_mod._user_read] = lambda: cust_user
    app.dependency_overrides[ord_mod._order_reader] = lambda: cust_user
    inv = client.get("/v1/invoices/ord-1")
    assert inv.status_code == 200, inv.text
    assert inv.json()["cap_charge"] == 300
    assert inv.json()["damage_charge"] == 65000

    detail = client.get("/v1/orders/ord-1")
    assert detail.status_code == 200, detail.text
    assert detail.json()["bill"]["cap_charge"] == 300
    assert detail.json()["bill"]["damage_charge"] == 65000


def test_condition_without_damaged_qty_logs_without_charging():
    raw = _setup_env(held=2)
    ac = AsyncSqliteConn(raw)
    app = create_app()
    app.dependency_overrides[get_db_conn] = lambda: ac
    rider_user = {"id": "r1", "role": "rider", "sub": "r1", "suspended": 0, "deleted_at": None, "deletion_purge_after": None}
    app.dependency_overrides[get_current_user] = lambda: rider_user
    app.dependency_overrides[rider_mod._rider] = lambda: rider_user
    client = TestClient(app)

    res = client.post(
        "/v1/rider/stops/stop-1/complete",
        json={
            "delivery_otp": "123456",
            "fulls_given": 2,
            "empties_count": 2,
            "damaged_empties": 0,
            "empty_condition": "scuffed",
            "cash": 6000,
        },
    )
    assert res.status_code == 200, res.text
    o = raw.execute("SELECT damage_charge_paise FROM orders WHERE id = 'ord-1'").fetchone()
    assert o["damage_charge_paise"] == 0
    led = raw.execute("SELECT dues FROM ledger WHERE customer_id = 'u1'").fetchone()
    assert led["dues"] == 0
    dmg = raw.execute("SELECT COUNT(*) FROM damaged_containers WHERE stop_id = 'stop-1'").fetchone()[0]
    assert dmg == 1


def test_lost_jars_exit_settlement_idempotent_and_configurable():
    raw = _setup_env(held=2)
    raw.execute("UPDATE config SET value = '70000' WHERE key = 'damage_charge_per_jar_paise'")
    raw.execute(
        "INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, schedule_type, status, billing_mode, billing_status)"
        " VALUES ('sub-1', 'u1', 'a1', 2, 'container', 'daily', 'active', 'monthly_postpaid', 'active')"
    )
    raw.commit()

    ac = AsyncSqliteConn(raw)
    app = create_app()
    app.dependency_overrides[get_db_conn] = lambda: ac
    cust_user = {"id": "u1", "role": "user", "sub": "u1", "suspended": 0, "deleted_at": None, "deletion_purge_after": None}
    app.dependency_overrides[get_current_user] = lambda: cust_user
    app.dependency_overrides[sub_mod._user] = lambda: cust_user
    app.dependency_overrides[acct_mod._head] = lambda: cust_user
    client = TestClient(app)

    # Subscription cancel with settle_lost_jars=True charges 2 * 70000 = 140000 and zeroes held
    r1 = client.post("/v1/subscriptions/sub-1/cancel", json={"reason": "Moving out", "settle_lost_jars": True})
    assert r1.status_code == 200, r1.text
    assert r1.json()["lost_jars_charge_paise"] == 140000
    assert r1.json()["total_dues_paise"] == 140000
    assert r1.json()["jars_to_return"] == 0
    led = raw.execute("SELECT held, dues FROM ledger WHERE customer_id = 'u1'").fetchone()
    assert (led["held"], led["dues"]) == (0, 140000)

    # Account exit settle-lost-jars when held == 0 is a clean no-op
    r2 = client.post("/v1/account/settle-lost-jars")
    assert r2.status_code == 200, r2.text
    assert r2.json()["settled_jars"] == 0
    assert r2.json()["charge_paise"] == 0
