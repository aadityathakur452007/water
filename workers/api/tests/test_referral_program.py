"""Regression tests for WS-E (F11, REQ-A8): referral signup capture, once-only ₹30 credit on first delivery, and deleted-referrer guard."""

from __future__ import annotations

import datetime as _dt
import sys
from pathlib import Path

from fastapi import FastAPI
from starlette.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api.auth_deps import get_current_user, require_active_user  # noqa: E402
from app.api.deps import get_db_conn  # noqa: E402
from app.api.v1 import auth as auth_mod, orders as orders_mod, payments as payments_mod, vendor as vendor_mod  # noqa: E402
from app.core.errors import register_exception_handlers  # noqa: E402
from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402


def _setup_db():
    reset_schema_cache()
    raw = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        if p.name == "009_demo.sql":
            continue
        raw.executescript(p.read_text(encoding="utf-8"))

    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    today = ist_today_iso()
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('v1', '+919900000401', 'Vendor One', 'vendor', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, active, on_duty, review_hold, vendor_buy_paise, customer_sell_paise)"
        " VALUES ('v1', 1, 1, 0, 2300, 3500)"
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_at)"
        " VALUES ('ref-1', '+919826000001', 'Referrer Alice', 'user', 'v1', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_at)"
        " VALUES ('ref-del', '+919826000002', 'Deleting Bob', 'user', 'v1', ?)",
        (now,),
    )
    raw.execute(
        "UPDATE users SET deletion_requested_at = ? WHERE id = 'ref-del'",
        (now,),
    )
    # Vendor-onboarded precreated customer (no password_hash yet)
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, is_offline_customer, created_via, created_by_vendor_id, created_at)"
        " VALUES ('u-claim', '+919826000003', 'Claim Carol', 'user', 'v1', 1, 'vendor', 'v1', ?)",
        (now,),
    )
    raw.execute("INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues) VALUES ('ref-1', 0, 0, 0, 0)")
    raw.execute("INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('rt-1', ?, 'v1', '', 'active')", (today,))
    raw.commit()
    return raw


def _make_client(raw):
    app = FastAPI()
    register_exception_handlers(app)
    app.include_router(auth_mod.customer_router, prefix="/v1")
    app.include_router(orders_mod.router, prefix="/v1")
    app.include_router(payments_mod.router, prefix="/v1")
    app.include_router(vendor_mod.router, prefix="/v1")

    actor = {"id": "ref-1", "role": "user", "suspended": 0, "household_role": "head", "entity_user_id": "ref-1"}

    def _current():
        return dict(actor)

    def _db():
        return AsyncSqliteConn(raw)

    app.dependency_overrides[get_current_user] = _current
    app.dependency_overrides[require_active_user] = _current
    app.dependency_overrides[get_db_conn] = _db
    app.dependency_overrides[orders_mod._user] = _current
    app.dependency_overrides[payments_mod._user_read] = _current
    app.dependency_overrides[vendor_mod._vendor] = _current
    return TestClient(app), actor


def test_referral_signup_capture_once_only_credit_on_pod_and_self_confirm():
    raw = _setup_db()
    client, actor = _make_client(raw)
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    today = ist_today_iso()

    # 1. Fresh registration with valid referrer phone (+919826000001 -> ref-1)
    r_fresh = client.post(
        "/v1/auth/user/register",
        json={
            "name": "Fresh Dan",
            "phone": "9826000010",
            "password": "Password1!",
            "referrer_phone": "9826000001",
            "device": {"id": "dev-dan"},
        },
    )
    assert r_fresh.status_code == 200, r_fresh.text
    dan_id = r_fresh.json()["user_id"]
    assert raw.execute("SELECT referred_by_user_id FROM users WHERE id = ?", (dan_id,)).fetchone()["referred_by_user_id"] == "ref-1"

    # 2. Claim pre-created customer row with referrer_phone also stores referred_by_user_id
    r_claim = client.post(
        "/v1/auth/user/register",
        json={
            "name": "Claim Carol",
            "phone": "+919826000003",
            "password": "Password1!",
            "referrer_phone": "+919826000001",
            "device": {"id": "dev-carol"},
        },
    )
    assert r_claim.status_code == 200, r_claim.text
    assert raw.execute("SELECT referred_by_user_id FROM users WHERE id = 'u-claim'").fetchone()["referred_by_user_id"] == "ref-1"

    # 3. Unknown / self / staff referrer phone is silently ignored without failing signup
    r_unk = client.post(
        "/v1/auth/user/register",
        json={
            "name": "Eve NoRef",
            "phone": "9826000011",
            "password": "Password1!",
            "referrer_phone": "9999999999",
            "device": {"id": "dev-eve"},
        },
    )
    assert r_unk.status_code == 200, r_unk.text
    assert raw.execute("SELECT referred_by_user_id FROM users WHERE id = ?", (r_unk.json()["user_id"],)).fetchone()["referred_by_user_id"] is None

    # 4. First completed delivery for Dan via vendor PoD awards ₹30 (3000 paise) advance once only
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, label, lat, lng, place_id, formatted, pincode, lift_flag, serviceable, created_at)"
        " VALUES ('a-dan', ?, 'home', 'Dan Home', 23.2599, 77.4126, 'pd1', 'MP Nagar', '462001', 0, 1, ?)",
        (dan_id, now),
    )
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, water_bill, deposit_due, cap_charge, total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, payload_hash, quote_hash, quote_rate_version, delivery_otp, created_at)"
        " VALUES ('o-dan-1', ?, 'a-dan', '[{\"sku\":\"container\",\"qty\":1}]', 1, 0, 3500, 0, 0, 3500, 'cod', 'unpaid', 'assigned', ?, ?, 'k-d1', 'h1', 'qh1', 'v1', '1234', ?),"
        " ('o-dan-2', ?, 'a-dan', '[{\"sku\":\"container\",\"qty\":1}]', 1, 0, 3500, 0, 0, 3500, 'cod', 'unpaid', 'assigned', ?, ?, 'k-d2', 'h2', 'qh2', 'v1', '5678', ?)",
        (dan_id, f"{today}T08:00:00", f"{today}T12:00:00", now, dan_id, f"{today}T08:00:00", f"{today}T12:00:00", now),
    )
    raw.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, pod_otp, status)"
        " VALUES ('s-d1', 'rt-1', 'o-dan-1', ?, 1, 1, 0, '1234', 'pending'),"
        " ('s-d2', 'rt-1', 'o-dan-2', ?, 2, 1, 0, '5678', 'pending')",
        (dan_id, dan_id),
    )
    raw.commit()

    actor.update({"id": "v1", "role": "vendor", "entity_user_id": "v1"})
    p1 = client.post(
        "/v1/vendor/stops/s-d1/pod",
        json={"delivery_otp": "1234", "fulls_given": 1, "empties_returned": 0, "cash_paise": 3500},
    )
    assert p1.status_code == 200, p1.text
    assert raw.execute("SELECT advance_paise FROM ledger WHERE customer_id = 'ref-1'").fetchone()["advance_paise"] == 3000

    # Second order delivery for same referee Dan must NOT award a second ₹30
    p2 = client.post(
        "/v1/vendor/stops/s-d2/pod",
        json={"delivery_otp": "5678", "fulls_given": 1, "empties_returned": 0, "cash_paise": 3500},
    )
    assert p2.status_code == 200, p2.text
    assert raw.execute("SELECT advance_paise FROM ledger WHERE customer_id = 'ref-1'").fetchone()["advance_paise"] == 3000

    # 5. Customer self-confirm path for u-claim awards second ₹30 (referrer advance -> 6000)
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, water_bill, deposit_due, cap_charge, total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, payload_hash, quote_hash, quote_rate_version, created_at)"
        " VALUES ('o-claim-1', 'u-claim', 'a-c', '[{\"sku\":\"container\",\"qty\":1}]', 1, 0, 3500, 0, 0, 3500, 'cod', 'unpaid', 'dispatched', ?, ?, 'k-c1', 'hc1', 'qhc1', 'v1', ?)",
        (f"{today}T08:00:00", f"{today}T12:00:00", now),
    )
    raw.commit()
    actor.update({"id": "u-claim", "role": "user", "household_role": "head", "entity_user_id": "u-claim"})
    sc = client.post("/v1/orders/o-claim-1/confirm-delivery", json={"received": True, "cash_paid": True})
    assert sc.status_code == 200, sc.text

    # Wallet /ledger/me for ref-1 surfaces both advance_paise and referral counts
    actor.update({"id": "ref-1", "role": "user", "household_role": "head", "entity_user_id": "ref-1"})
    led = client.get("/v1/ledger/me").json()
    assert led["advance_paise"] == 6000
    assert led["referral_count"] == 2
    assert led["referral_credits_paise"] == 6000


def test_referral_skips_deletion_pending_referrer():
    raw = _setup_db()
    client, actor = _make_client(raw)
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    today = ist_today_iso()

    # Force a referee linked to deletion-pending ref-del
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, referred_by_user_id, created_at)"
        " VALUES ('u-delref', '+919826000099', 'Ref Of Deleting', 'user', 'v1', 'ref-del', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, water_bill, deposit_due, cap_charge, total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, payload_hash, quote_hash, quote_rate_version, created_at)"
        " VALUES ('o-delref', 'u-delref', 'a-dr', '[{\"sku\":\"container\",\"qty\":1}]', 1, 0, 3500, 0, 0, 3500, 'cod', 'unpaid', 'dispatched', ?, ?, 'k-dr', 'hdr', 'qdr', 'v1', ?)",
        (f"{today}T08:00:00", f"{today}T12:00:00", now),
    )
    raw.commit()

    actor.update({"id": "u-delref", "role": "user", "household_role": "head", "entity_user_id": "u-delref"})
    assert client.post("/v1/orders/o-delref/confirm-delivery", json={"received": True, "cash_paid": False}).status_code == 200
    assert raw.execute("SELECT COUNT(*) c FROM referral_credits WHERE referee_id = 'u-delref'").fetchone()["c"] == 0
