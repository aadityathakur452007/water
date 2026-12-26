"""Regression tests for REQ-A1: rider fulls_given schema, partial delivery billing, and replay."""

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
from app.api.v1 import rider as rider_mod  # noqa: E402
from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.main import create_app  # noqa: E402


def _setup_rider_app(*, order_qty: int = 3, unit_paise: int = 3000, held: int = 2, paid_upi: bool = False):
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
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('v1', '+919900000010', 'Vendor 1', 'vendor', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, active, on_duty, in_hand, vendor_buy_paise, customer_sell_paise)"
        " VALUES ('v1', 1, 1, 0, 2300, 3000)",
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_at)"
        " VALUES ('r1', '+919900000011', 'Rider 1', 'rider', 'v1', ?)",
        (now,),
    )
    raw.execute("INSERT INTO rider_profile(user_id, duty_status) VALUES ('r1', 'on_duty')")
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, password_hash, is_offline_customer, created_at)"
        " VALUES ('u1', '+919900000012', 'Customer 1', 'user', 'v1', 'hash', 0, ?)",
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
    total = order_qty * unit_paise
    pmode = "upi" if paid_upi else "cod"
    pstatus = "paid_upi" if paid_upi else "unpaid"
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge,"
        " total, payment_mode, payment_status, state, window_start, window_end, idempotency_key,"
        " platform_margin_paise, vendor_buy_paise, created_at)"
        " VALUES ('ord-1', 'u1', 'a1', ?, ?, 0, 0, ?, 0, 0, ?, ?, ?, 'dispatched', ?, ?, 'k1', ?, ?, ?)",
        (
            json.dumps([{"sku": "container", "qty": order_qty}]),
            order_qty,
            total,
            total,
            pmode,
            pstatus,
            f"{today}T08:00:00+05:30",
            f"{today}T10:00:00+05:30",
            order_qty * 700,
            order_qty * 2300,
            now,
        ),
    )
    if paid_upi:
        raw.execute(
            "INSERT INTO payments(id, order_id, user_id, amount, method, provider_ref, status, created_at)"
            " VALUES ('pay-1', 'ord-1', 'u1', ?, 'upi', 'upi_ref_1', 'paid', ?)",
            (total, now),
        )
    raw.execute("INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('rt-1', ?, 'v1', 'z1', 'active')", (today,))
    raw.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, rider_id, seq, fulls_exp, empties_exp,"
        " status, pod_otp, pod_otp_expires_at, pod_attempts, version)"
        " VALUES ('stop-1', 'rt-1', 'ord-1', 'u1', 'r1', 1, ?, 0, 'pending', '123456', '2099-01-01T00:00:00Z', 0, 1)",
        (order_qty,),
    )
    raw.commit()

    ac = AsyncSqliteConn(raw)
    app = create_app()
    app.dependency_overrides[get_db_conn] = lambda: ac
    rider_user = {"id": "r1", "role": "rider", "sub": "r1", "suspended": 0, "deleted_at": None, "deletion_purge_after": None}
    app.dependency_overrides[get_current_user] = lambda: rider_user
    app.dependency_overrides[rider_mod._rider] = lambda: rider_user
    return raw, TestClient(app)


def test_rider_partial_delivery_bills_and_moves_custody_by_actuals():
    raw, client = _setup_rider_app(order_qty=3, unit_paise=3000, held=2)
    res = client.post(
        "/v1/rider/stops/stop-1/complete",
        json={
            "delivery_otp": "123456",
            "fulls_given": 2,
            "empties_count": 2,
            "cash": 6000,
            "idempotency_key": "rider-pod-partial-1",
        },
    )
    assert res.status_code == 200, res.text
    assert res.json()["status"] == "delivered"

    order = raw.execute(
        "SELECT n, water_bill, total, payment_status, platform_margin_paise, vendor_buy_paise FROM orders WHERE id = 'ord-1'"
    ).fetchone()
    assert (order["n"], order["water_bill"], order["total"]) == (2, 6000, 6000)
    assert order["payment_status"] == "paid_cash"
    assert (order["platform_margin_paise"], order["vendor_buy_paise"]) == (1400, 4600)

    led = raw.execute("SELECT held, dues, advance_paise FROM ledger WHERE customer_id = 'u1'").fetchone()
    # Started held=2, delivered 2, returned 2 -> held stays 2; paid 6000 == repriced 6000 -> dues=0
    assert (led["held"], led["dues"], led["advance_paise"]) == (2, 0, 0)

    # Idempotency replay with same key returns replay=True without double-posting
    replay = client.post(
        "/v1/rider/stops/stop-1/complete",
        json={
            "delivery_otp": "123456",
            "fulls_given": 2,
            "empties_count": 2,
            "cash": 6000,
            "idempotency_key": "rider-pod-partial-1",
        },
    )
    assert replay.status_code == 200
    assert replay.json()["replay"] is True

    # Different payload with same idempotency_key -> 422
    mismatch = client.post(
        "/v1/rider/stops/stop-1/complete",
        json={
            "delivery_otp": "123456",
            "fulls_given": 1,
            "empties_count": 2,
            "cash": 3000,
            "idempotency_key": "rider-pod-partial-1",
        },
    )
    assert mismatch.status_code == 422


def test_rider_zero_fulls_given_does_not_fallback_to_expected():
    raw, client = _setup_rider_app(order_qty=2, unit_paise=3000, held=1)
    res = client.post(
        "/v1/rider/stops/stop-1/complete",
        json={
            "delivery_otp": "123456",
            "fulls_given": 0,
            "empties_count": 1,
            "cash": 0,
        },
    )
    assert res.status_code == 200, res.text
    order = raw.execute("SELECT n, water_bill, total FROM orders WHERE id = 'ord-1'").fetchone()
    assert (order["n"], order["water_bill"], order["total"]) == (0, 0, 0)
    led = raw.execute("SELECT held, dues FROM ledger WHERE customer_id = 'u1'").fetchone()
    assert (led["held"], led["dues"]) == (0, 0)


def test_rider_partial_delivery_on_prepaid_upi_credits_overpayment_to_advance():
    raw, client = _setup_rider_app(order_qty=3, unit_paise=3000, held=0, paid_upi=True)
    res = client.post(
        "/v1/rider/stops/stop-1/complete",
        json={
            "delivery_otp": "123456",
            "fulls_given": 2,
            "empties_count": 0,
            "cash": 0,
        },
    )
    assert res.status_code == 200, res.text
    order = raw.execute("SELECT n, total, payment_status FROM orders WHERE id = 'ord-1'").fetchone()
    assert (order["n"], order["total"], order["payment_status"]) == (2, 6000, "paid_upi")
    led = raw.execute("SELECT held, dues, advance_paise FROM ledger WHERE customer_id = 'u1'").fetchone()
    assert (led["held"], led["dues"], led["advance_paise"]) == (2, 0, 3000)
