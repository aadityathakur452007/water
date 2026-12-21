"""046 regressions: rider qty cap, COD advance credit, platform margin.

Service-level seeds use the full sorted migration set (046 included).
HTTP margin test registers a real app customer and walks catalog->quote->order.
"""
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))
if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))

from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.services.vendor._common import QtyExceedsOrderError  # noqa: E402
from app.services.vendor_service import VendorService  # noqa: E402

NOW = datetime.now(timezone.utc).isoformat()
PHONE = "+919876543250"


def _make_db():
    c = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        c.executescript(p.read_text(encoding="utf-8"))
    return c


def _seed_order_stop(raw, *, customer_id="cust-1", vendor_id="vend-1", order_qty=1,
                     total=3000, held=1, dues=0, offline=1, daily_limit=2):
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at,"
        " is_offline_customer, daily_jar_limit) VALUES (?, ?, 'Cust', 'user', 0, ?, ?, ?)",
        (customer_id, "+919000000001", NOW, offline, daily_limit),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at)"
        " VALUES (?, ?, 'Vend', 'vendor', 0, ?)",
        (vendor_id, "+919000000002", NOW),
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, in_hand, supports_refill) VALUES (?, 0, 0)",
        (vendor_id,),
    )
    raw.execute(
        "UPDATE users SET assigned_vendor_id = ? WHERE id = ?", (vendor_id, customer_id),
    )
    raw.execute(
        "INSERT INTO ledger(customer_id, held, dues) VALUES (?, ?, ?)",
        (customer_id, held, dues),
    )
    raw.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('route-1', ?, ?, 'z1', 'active')",
        (ist_today_iso(), vendor_id),
    )
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, water_bill, deposit_due,"
        " cap_charge, total, payment_mode, payment_status, state, window_start,"
        " idempotency_key, payload_hash, quote_hash, quote_rate_version, created_at)"
        " VALUES ('ord-1', ?, 'addr-1', ?, ?, 0, ?, 0, 0, ?, 'cod', 'unpaid', 'assigned',"
        " '2026-10-01T08:00:00+00:00', 'idem-1', 'ph', 'qh', 'v1', ?)",
        (customer_id, f'[{{"sku": "container", "qty": {order_qty}}}]', order_qty, total, total, NOW),
    )
    raw.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp,"
        " empties_exp, version, status) VALUES ('stop-1', 'route-1', 'ord-1', ?, 1, ?, 0, 1, 'pending')",
        (customer_id, order_qty),
    )
    raw.commit()


@pytest.mark.asyncio
async def test_pod_rejects_over_supply_beyond_ordered_qty():
    raw = _make_db()
    _seed_order_stop(raw, order_qty=1, total=3000)
    svc = VendorService(AsyncSqliteConn(raw))
    with pytest.raises(QtyExceedsOrderError):
        await svc.pod_complete("vend-1", "stop-1", {
            "delivery_otp": "", "fulls_given": 100, "empties_count": 0, "cash": 0,
        })
    stop = raw.execute("SELECT status FROM stops WHERE id = 'stop-1'").fetchone()
    assert stop["status"] == "pending"


@pytest.mark.asyncio
async def test_triple_rejects_over_supply_beyond_ordered_qty():
    raw = _make_db()
    _seed_order_stop(raw, order_qty=2, total=6000)
    svc = VendorService(AsyncSqliteConn(raw))
    with pytest.raises(QtyExceedsOrderError):
        await svc.triple_commit("vend-1", "stop-1", {
            "fulls_given": 50, "empties_back": 0, "cash": 0, "upi": 0,
            "caps_missing": 0, "version": 1,
        })


@pytest.mark.asyncio
async def test_pod_excess_cash_becomes_advance_credit():
    raw = _make_db()
    _seed_order_stop(raw, order_qty=1, total=3000, held=1, dues=2000)
    svc = VendorService(AsyncSqliteConn(raw))
    out = await svc.pod_complete("vend-1", "stop-1", {
        "delivery_otp": "", "fulls_given": 1, "empties_count": 1, "cash": 10000,
    })
    assert out["status"] == "done"
    led = raw.execute(
        "SELECT dues, advance_paise FROM ledger WHERE customer_id = 'cust-1'").fetchone()
    assert led["dues"] == 0
    # 10000 cash = 3000 order + 2000 past dues + 5000 advance credit.
    assert led["advance_paise"] == 5000
    prof = raw.execute(
        "SELECT in_hand FROM vendor_profile WHERE user_id = 'vend-1'").fetchone()
    assert prof["in_hand"] == 10000
    order = raw.execute(
        "SELECT payment_status FROM orders WHERE id = 'ord-1'").fetchone()
    assert order["payment_status"] == "paid_cash"


@pytest.mark.asyncio
async def test_advance_credit_auto_applies_to_next_order():
    raw = _make_db()
    _seed_order_stop(raw, order_qty=1, total=3000, held=1, dues=0)
    raw.execute("UPDATE ledger SET advance_paise = 5000 WHERE customer_id = 'cust-1'")
    raw.commit()
    svc = VendorService(AsyncSqliteConn(raw))
    await svc.pod_complete("vend-1", "stop-1", {
        "delivery_otp": "", "fulls_given": 1, "empties_count": 1, "cash": 0,
    })
    led = raw.execute(
        "SELECT dues, advance_paise FROM ledger WHERE customer_id = 'cust-1'").fetchone()
    assert led["dues"] == 0
    assert led["advance_paise"] == 2000
    pay = raw.execute(
        "SELECT method, provider_ref, amount FROM payments WHERE order_id = 'ord-1'").fetchone()
    assert pay["provider_ref"].startswith("advance:") and pay["amount"] == 3000


@pytest.mark.asyncio
async def test_mark_daily_caps_qty_and_credits_excess_cash():
    raw = _make_db()
    _seed_order_stop(raw, order_qty=1, total=3000, held=0, dues=1000, daily_limit=2)
    # No pending stop for the daily-mark path: remove the seeded stop.
    raw.execute("DELETE FROM stops WHERE id = 'stop-1'")
    raw.execute("UPDATE users SET created_via = 'vendor' WHERE id = 'cust-1'")
    raw.execute(
        "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise,"
        " container_paise, updated_at) VALUES ('vend-1', 'cust-1', 2500, 3200, ?)",
        (NOW,),
    )
    raw.commit()
    svc = VendorService(AsyncSqliteConn(raw))
    with pytest.raises(QtyExceedsOrderError):
        await svc.mark_daily_delivery("vend-1", "cust-1", {
            "delivered": True, "fulls_given": 50, "empties_returned": 0,
            "cash_paise": 0, "paid_today": True,
        })
    out = await svc.mark_daily_delivery("vend-1", "cust-1", {
        "delivered": True, "fulls_given": 1, "empties_returned": 0,
        "cash_paise": 10000, "paid_today": True,
    })
    # charge = 1 x container rate 3200; dues 1000 paid; advance = 5800.
    assert out["advance_balance_paise"] == 5800
    led = raw.execute(
        "SELECT dues, advance_paise FROM ledger WHERE customer_id = 'cust-1'").fetchone()
    assert led["dues"] == 0 and led["advance_paise"] == 5800


@pytest.mark.asyncio
async def test_record_payment_days_credits_advance_without_tagging():
    raw = _make_db()
    _seed_order_stop(raw, order_qty=1, total=3000, held=1, dues=3000)
    raw.execute(
        "INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window,"
        " next_run, schedule_type, payment_method, billing_mode, billing_status,"
        " status, paid_through_date, paid_days_count)"
        " VALUES ('sub-1', 'cust-1', 'addr-1', 1, 'container', '', '2026-10-02',"
        " 'daily', 'cod', 'monthly_postpaid', 'active', 'active', '2026-10-10', 5)"
    )
    raw.commit()
    svc = VendorService(AsyncSqliteConn(raw))
    out = await svc.record_payment_days("vend-1", "cust-1", {
        "days_paid": 7, "cash_paise": 10000, "settle_dues": True,
    })
    assert out["dues_pay_paise"] == 3000
    assert out["advance_credit_paise"] == 7000
    assert out["advance_balance_paise"] == 7000
    sub = raw.execute("SELECT paid_through_date FROM subscriptions WHERE id = 'sub-1'").fetchone()
    assert sub["paid_through_date"] == "2026-10-10"  # untouched: no tagging


# -- HTTP margin chain --------------------------------------------------------


@pytest.fixture()
def http_client():
    from fastapi.testclient import TestClient

    from app.api import deps as deps_mod
    from app.main import create_app

    c = _make_db()
    deps_mod.set_test_connection(c)
    app = create_app()
    app.dependency_overrides[deps_mod.get_db] = lambda: c
    try:
        yield TestClient(app), c
    finally:
        deps_mod.set_test_connection(None)


def _auth(token):
    return {"Authorization": f"Bearer {token}"}


def test_margin_applies_to_app_customer_not_vendor_customer(http_client):
    http, conn = client = http_client
    conn.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at)"
        " VALUES ('vend-m', '+919876543240', 'Margin Vendor', 'vendor', 0, ?)",
        (NOW,),
    )
    conn.execute(
        "INSERT INTO vendor_profile(user_id, supports_refill) VALUES ('vend-m', 0)")
    conn.execute(
        "INSERT INTO config(key, value, effective_from, updated_by, updated_at)"
        " VALUES ('platform_margin_paise', '1000', ?, 'admin', ?)",
        (NOW, NOW),
    )
    conn.commit()

    r = http.post(
        "/v1/auth/user/register",
        json={"name": "Margin User", "email": "m@example.com", "phone": PHONE,
              "password": "correct-horse-9", "device": {"id": "dev-m"}},
    )
    assert r.status_code == 200, r.text
    r = http.post(
        "/v1/auth/user/login",
        json={"phone": PHONE, "password": "correct-horse-9", "device": {"id": "dev-m"}},
    )
    token = r.json()["access_token"]
    me = http.get("/v1/auth/me", headers=_auth(token)).json()
    uid = me["user"]["id"]
    conn.execute("UPDATE users SET assigned_vendor_id = 'vend-m' WHERE id = ?", (uid,))
    conn.commit()

    # App-acquired customer, no vendor rate row: base 3000 + margin 1000.
    r = http.get("/v1/catalog", headers=_auth(token))
    assert r.status_code == 200, r.text
    assert {s["id"]: s["price_paise"] for s in r.json()["skus"]} == {"container": 4000}

    addr = http.post(
        "/v1/addresses",
        json={"type": "home", "lat": 12.9716, "lng": 77.5946, "pincode": "560001"},
        headers=_auth(token),
    )
    assert addr.status_code == 201, addr.text
    address_id = addr.json()["id"]
    quote = http.post(
        "/v1/quotes",
        json={"items": [{"sku": "container", "qty": 2}], "e": 0,
              "address_id": address_id, "window_start": "2026-10-01T08:00:00+00:00"},
        headers=_auth(token),
    )
    assert quote.status_code == 200, quote.text
    q = quote.json()
    assert q["total"] == 8000
    order = http.post(
        "/v1/orders",
        json={
            "items": [{"sku": "container", "qty": 2}], "e": 0,
            "address_id": address_id, "window_start": "2026-10-01T08:00:00+00:00",
            "quote_hash": q["quote_hash"], "quote_total": q["total"],
            "quote_rate_version": q["rate_version"],
            "quote_expires_at": q["expires_at"], "payment_mode": "cod",
        },
        headers={**_auth(token), "Idempotency-Key": "margin-o1"},
    )
    assert order.status_code == 201, order.text
    snap = conn.execute(
        "SELECT platform_margin_paise FROM orders WHERE id = ?",
        (order.json()["id"],),
    ).fetchone()
    assert snap["platform_margin_paise"] == 2000  # Rs10 x 2 jars

    # Shodasha-acquired customer ignores any stale vendor_customer_rates row
    # (vendors cannot override Admin sell price for Shodasha customers).
    conn.execute(
        "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise,"
        " container_paise, updated_at) VALUES ('vend-m', ?, 2500, 3200, ?)",
        (uid, NOW),
    )
    conn.commit()
    r = http.get("/v1/catalog", headers=_auth(token))
    assert {s["id"]: s["price_paise"] for s in r.json()["skus"]} == {"container": 4000}

    # Whereas a vendor-created customer keeps their custom rate and pays zero margin.
    conn.execute("UPDATE users SET created_via = 'vendor' WHERE id = ?", (uid,))
    conn.commit()
    r = http.get("/v1/catalog", headers=_auth(token))
    assert {s["id"]: s["price_paise"] for s in r.json()["skus"]} == {"container": 3200}
