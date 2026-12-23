"""Tests for confirm_delivery container custody, billing_dues split, and /orders/summary."""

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
from app.api.v1 import orders as ord_mod, payments as pay_mod  # noqa: E402
from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.main import create_app  # noqa: E402


def _setup_app():
    reset_schema_cache()
    c = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        if p.name in ("009_demo.sql", "011_port.sql"):
            continue
        c.executescript(p.read_text(encoding="utf-8"))

    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    c.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('u1', '+919900000001', 'Test User', 'user', ?)",
        (now,),
    )
    c.execute(
        "INSERT INTO addresses(id, user_id, type, label, formatted, pincode, serviceable, created_at)"
        " VALUES ('a1', 'u1', 'home', 'Home', 'B-12 Bhopal', '462011', 1, ?)",
        (now,),
    )
    c.execute(
        "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues, advance_paise)"
        " VALUES ('u1', 0, 0, 0, 0, 0)"
    )
    c.commit()

    ac = AsyncSqliteConn(c)
    app = create_app()
    app.dependency_overrides[get_db_conn] = lambda: ac
    user = {"id": "u1", "role": "user", "sub": "u1", "suspended": 0, "deleted_at": None, "deletion_purge_after": None}
    app.dependency_overrides[get_current_user] = lambda: user
    app.dependency_overrides[ord_mod._user] = lambda: user
    app.dependency_overrides[pay_mod._user] = lambda: user
    return c, TestClient(app)


def test_confirm_delivery_adds_container_jar_custody():
    c, client = _setup_app()
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    c.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge, total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, created_at)"
        " VALUES ('ord-container-1', 'u1', 'a1', ?, 2, 0, 0, 6000, 0, 0, 6000, 'cod', 'unpaid', 'assigned', '2026-12-20T08:00:00+05:30', '2026-12-20T10:00:00+05:30', 'k1', ?)",
        (json.dumps([{"sku": "container", "qty": 2}]), now),
    )
    c.commit()

    res = client.post(
        "/v1/orders/ord-container-1/confirm-delivery",
        json={"received": True, "cash_paid": True},
    )
    assert res.status_code == 200, res.text
    body = res.json()
    assert body["state"] == "delivered"
    assert body["payment_status"] == "paid_cash"

    held = c.execute("SELECT held FROM ledger WHERE customer_id = 'u1'").fetchone()[0]
    assert held == 2


def test_billing_dues_separates_payable_dues_from_upcoming_orders():
    c, client = _setup_app()
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    c.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge, total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, created_at)"
        " VALUES ('ord-active-cod', 'u1', 'a1', ?, 1, 0, 0, 3000, 0, 0, 3000, 'cod', 'unpaid', 'dispatched', '2026-12-23T08:00:00+05:30', '2026-12-23T10:00:00+05:30', 'k2', ?)",
        (json.dumps([{"sku": "container", "qty": 1}]), now),
    )
    c.commit()

    r1 = client.get("/v1/billing/dues")
    assert r1.status_code == 200, r1.text
    d1 = r1.json()
    assert d1["payable_dues"] == 0
    assert d1["upcoming_order_due"] == 3000
    assert d1["dues"] == 3000

    c.execute("UPDATE ledger SET dues = 4500 WHERE customer_id = 'u1'")
    c.commit()
    r2 = client.get("/v1/billing/dues")
    assert r2.status_code == 200
    d2 = r2.json()
    assert d2["payable_dues"] == 4500
    assert d2["upcoming_order_due"] == 3000
    assert d2["dues"] == 7500


def test_orders_summary_returns_7d_30d_all_and_daily_series():
    c, client = _setup_app()
    today_d = _dt.date.fromisoformat(ist_today_iso())
    d_today = today_d.isoformat()
    d_3 = (today_d - _dt.timedelta(days=3)).isoformat()
    d_15 = (today_d - _dt.timedelta(days=15)).isoformat()
    d_45 = (today_d - _dt.timedelta(days=45)).isoformat()
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    items1 = json.dumps([{"sku": "container", "qty": 1}])
    items2 = json.dumps([{"sku": "container", "qty": 2}])

    c.executemany(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge, total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, created_at)"
        " VALUES (?, 'u1', 'a1', ?, ?, 0, 0, ?, 0, 0, ?, ?, ?, ?, ?, ?, ?, ?)",
        [
            ("s1", items1, 1, 3000, 3000, "upi", "paid_upi", "delivered", f"{d_today}T08:00:00+05:30", f"{d_today}T10:00:00+05:30", "s1", now),
            ("s2", items2, 2, 6000, 6000, "cod", "paid_cash", "delivered", f"{d_3}T08:00:00+05:30", f"{d_3}T10:00:00+05:30", "s2", now),
            ("s3", items1, 1, 3000, 3000, "cod", "paid_cash", "delivered", f"{d_15}T08:00:00+05:30", f"{d_15}T10:00:00+05:30", "s3", now),
            ("s4", items1, 1, 3000, 3000, "cod", "paid_cash", "delivered", f"{d_45}T08:00:00+05:30", f"{d_45}T10:00:00+05:30", "s4", now),
            ("s5", items1, 1, 3000, 3000, "cod", "unpaid", "cancelled", f"{d_3}T12:00:00+05:30", f"{d_3}T14:00:00+05:30", "s5", now),
        ],
    )
    c.commit()

    res = client.get("/v1/orders/summary?days=30")
    assert res.status_code == 200, res.text
    j = res.json()
    assert j["days_7"]["orders"] == 2
    assert j["days_7"]["containers"] == 3
    assert j["days_7"]["spent_paise"] == 9000
    assert j["days_7"]["upi_paise"] == 3000
    assert j["days_7"]["cash_paise"] == 6000
    assert j["days_7"]["cancelled"] == 1

    assert j["days_30"]["orders"] == 3
    assert j["days_30"]["containers"] == 4
    assert j["days_30"]["spent_paise"] == 12000

    assert j["all_time"]["orders"] == 4
    assert j["all_time"]["containers"] == 5
    assert j["all_time"]["spent_paise"] == 15000
    assert len(j["daily_series"]) == 30
