"""Regression tests for REQ-A15 (confirm_delivery reconciliation + family receiver UX)."""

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
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.main import create_app  # noqa: E402


def _setup(*, advance: int = 0):
    reset_schema_cache()
    raw = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        if p.name in ("009_demo.sql", "011_port.sql"):
            continue
        raw.executescript(p.read_text(encoding="utf-8"))

    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('u-head', '+919900000040', 'Head', 'user', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('u-recv', '+919900000041', 'Family', 'user', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO households(id, head_user_id, status, created_at, updated_at)"
        " VALUES ('hh-1', 'u-head', 'active', ?, ?)",
        (now, now),
    )
    raw.execute(
        "INSERT INTO household_members(id, household_id, head_user_id, member_user_id, invited_phone,"
        " role, status, invited_by_user_id, invite_expires_at, created_at, updated_at)"
        " VALUES ('hm-1', 'hh-1', 'u-head', 'u-recv', '+919900000041', 'receiver', 'active', 'u-head', '2099-01-01T00:00:00Z', ?, ?)",
        (now, now),
    )
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, label, formatted, pincode, serviceable, created_at)"
        " VALUES ('a1', 'u-head', 'home', 'Home', 'B-12 Bhopal', '462011', 1, ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues, advance_paise)"
        " VALUES ('u-head', 0, 0, 0, 0, ?)",
        (advance,),
    )
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge,"
        " total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, created_at)"
        " VALUES ('ord-1', 'u-head', 'a1', ?, 2, 0, 0, 6000, 0, 0, 6000, 'cod', 'unpaid', 'assigned', '2026-12-20T08:00:00+05:30', '2026-12-20T10:00:00+05:30', 'k1', ?)",
        (json.dumps([{"sku": "container", "qty": 2}]), now),
    )
    raw.commit()

    ac = AsyncSqliteConn(raw)
    app = create_app()
    app.dependency_overrides[get_db_conn] = lambda: ac
    return raw, app


def test_cod_confirm_then_self_confirm_clears_dues_without_double_post():
    raw, app = _setup()
    head = {"id": "u-head", "role": "user", "sub": "u-head", "entity_user_id": "u-head", "household_role": "head", "suspended": 0}
    app.dependency_overrides[get_current_user] = lambda: head
    app.dependency_overrides[pay_mod._user] = lambda: head
    app.dependency_overrides[ord_mod._delivery_actor] = lambda: head
    client = TestClient(app)

    # First cod-confirm posts 6000 to dues
    r1 = client.post("/v1/orders/ord-1/cod-confirm")
    assert r1.status_code == 200, r1.text
    assert raw.execute("SELECT dues FROM ledger WHERE customer_id = 'u-head'").fetchone()[0] == 6000

    # Customer self-confirms cash_paid=True -> clears dues and records payment
    r2 = client.post("/v1/orders/ord-1/confirm-delivery", json={"received": True, "cash_paid": True})
    assert r2.status_code == 200, r2.text
    assert r2.json()["payment_status"] == "paid_cash"
    led = raw.execute("SELECT held, dues FROM ledger WHERE customer_id = 'u-head'").fetchone()
    assert (led["held"], led["dues"]) == (2, 0)


def test_self_confirm_unpaid_applies_advance_without_double_dues():
    raw, app = _setup(advance=4000)
    head = {"id": "u-head", "role": "user", "sub": "u-head", "entity_user_id": "u-head", "household_role": "head", "suspended": 0}
    app.dependency_overrides[get_current_user] = lambda: head
    app.dependency_overrides[pay_mod._user] = lambda: head
    app.dependency_overrides[ord_mod._delivery_actor] = lambda: head
    client = TestClient(app)

    client.post("/v1/orders/ord-1/cod-confirm")
    assert raw.execute("SELECT dues FROM ledger WHERE customer_id = 'u-head'").fetchone()[0] == 6000

    r = client.post("/v1/orders/ord-1/confirm-delivery", json={"received": True, "cash_paid": False})
    assert r.status_code == 200, r.text
    assert r.json()["payment_status"] == "partial_dues"
    led = raw.execute("SELECT held, dues, advance_paise FROM ledger WHERE customer_id = 'u-head'").fetchone()
    assert (led["held"], led["dues"], led["advance_paise"]) == (2, 2000, 0)


def test_family_receiver_can_confirm_receipt_without_settling_cash_or_cancelling():
    raw, app = _setup()
    recv = {
        "id": "u-recv",
        "actor_user_id": "u-recv",
        "entity_user_id": "u-head",
        "household_role": "receiver",
        "role": "user",
        "sub": "u-recv",
        "suspended": 0,
    }
    app.dependency_overrides[get_current_user] = lambda: recv
    app.dependency_overrides[ord_mod._delivery_actor] = lambda: recv
    client = TestClient(app)

    # Receiver cannot cancel
    r_cancel = client.post("/v1/orders/ord-1/confirm-delivery", json={"received": False, "reschedule_today": False})
    assert r_cancel.status_code == 403

    # Receiver can confirm receipt (even if client passed cash_paid=True, backend preserves unpaid/dues)
    r_ok = client.post("/v1/orders/ord-1/confirm-delivery", json={"received": True, "cash_paid": True})
    assert r_ok.status_code == 200, r_ok.text
    body = r_ok.json()
    assert body["state"] == "delivered"
    assert body["total"] is None  # redacted for receiver
    order_row = raw.execute("SELECT payment_status FROM orders WHERE id = 'ord-1'").fetchone()
    assert order_row["payment_status"] == "unpaid"
    led = raw.execute("SELECT held, dues FROM ledger WHERE customer_id = 'u-head'").fetchone()
    assert (led["held"], led["dues"]) == (2, 6000)
