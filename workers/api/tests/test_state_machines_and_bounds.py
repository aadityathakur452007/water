"""Regression suite for implicit state machines, ₹25–₹100 rate bounds, dynamic config, and exact paise math."""
from __future__ import annotations

import hashlib
import json
import sqlite3
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

from app.core import memo
from app.core.errors import ConflictError, ValidationError
from app.db import get_connection
from app.db_d1 import AsyncSqliteConn
from app.repositories.config_repo import (
    ConfigRepo,
    invalidate_runtime_config_cache,
    validate_config_patch,
)
from app.repositories.customer_rate_repo import get_effective_rates
from app.repositories.ledger_repo import LedgerRepo
from app.repositories.order_repo import OrderRepo
from app.services import pricing
from app.services.dispatch_service import auto_repool
from app.services.order_service import OrderService
from app.services.subscription_service import SubscriptionService
from app.services.vendor_service import VendorService

API_ROOT = Path(__file__).resolve().parents[1]


def _make_full_db():
    c = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        c.executescript(p.read_text(encoding="utf-8"))
    return c


def _seed_user(raw, uid: str, phone: str, role: str, *, vendor_id: str | None = None) -> None:
    now = datetime.now(timezone.utc).isoformat()
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, kyc_status, created_at, assigned_vendor_id)"
        " VALUES (?, ?, ?, ?, 0, 'verified', ?, ?)",
        (uid, phone, f"User {uid}", role, now, vendor_id),
    )


@pytest.mark.asyncio
async def test_config_bounds_and_live_invalidation():
    pytest.importorskip("httpx")
    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from app.api.auth_deps import get_optional_user, require_role
    from app.api.deps import get_db_conn
    from app.api.v1 import admin as admin_mod
    from app.api.v1 import catalog as catalog_mod
    from app.core.errors import register_exception_handlers

    raw = _make_full_db()
    conn = AsyncSqliteConn(raw)
    _seed_user(raw, "adm1", "+919826099999", "admin")
    raw.commit()

    # Bounds validation rejects < ₹25 or > ₹100
    with pytest.raises(ValidationError):
        validate_config_patch("refill", "2499")
    with pytest.raises(ValidationError):
        validate_config_patch("refill", "10001")
    with pytest.raises(ValidationError):
        validate_config_patch("container", "1500")
    assert validate_config_patch("refill", "2500") == ("refill", "2500")
    assert validate_config_patch("refill", "10000") == ("refill", "10000")

    cfg = await ConfigRepo(conn).runtime_config()
    assert cfg["rate_min"] == 2500
    assert cfg["rate_max"] == 10000

    app = FastAPI()
    register_exception_handlers(app)
    app.include_router(admin_mod.router, prefix="/v1")
    app.include_router(catalog_mod.router, prefix="/v1")

    admin_actor = {"id": "adm1", "role": "admin", "phone": "+919826099999", "suspended": False}

    async def _db_override():
        return conn

    app.dependency_overrides[get_db_conn] = _db_override
    app.dependency_overrides[admin_mod.Admin.dependency] = lambda: admin_actor
    app.dependency_overrides[get_optional_user] = lambda: None

    memo.clear()
    invalidate_runtime_config_cache(conn)
    client = TestClient(app)

    res_patch = client.patch("/v1/admin/config", json={"key": "refill", "value": "3400"})
    assert res_patch.status_code == 200, res_patch.text
    assert client.patch("/v1/admin/config", json={"key": "deposit", "value": "5000"}).status_code == 200
    assert client.patch("/v1/admin/config", json={"key": "damage", "value": "45000"}).status_code == 200

    res_cat = client.get("/v1/catalog")
    assert res_cat.status_code == 200, res_cat.text
    body = res_cat.json()
    skus = {s["id"]: s["price_paise"] for s in body["skus"]}
    assert skus["refill"] == 3400
    assert body["deposit_per_jar"] == 5000
    assert body["damage_charge"] == 45000
    assert body["rate_min_paise"] == 2500
    assert body["rate_max_paise"] == 10000


@pytest.mark.asyncio
async def test_vendor_customer_rates_2500_min_trigger_and_legacy_preserve():
    raw = _make_full_db()
    conn = AsyncSqliteConn(raw)
    _seed_user(raw, "v1", "+919826011111", "vendor")
    _seed_user(raw, "c1", "+919826022222", "user", vendor_id="v1")
    raw.commit()

    # DB trigger blocks inserting < 2500 or > 10000
    with pytest.raises(sqlite3.IntegrityError):
        raw.execute(
            "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise, container_paise, updated_at)"
            " VALUES ('v1', 'c1', 2400, 3000, '2026-10-01T00:00:00Z')"
        )
    with pytest.raises(sqlite3.IntegrityError):
        raw.execute(
            "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise, container_paise, updated_at)"
            " VALUES ('v1', 'c1', 3000, 10500, '2026-10-01T00:00:00Z')"
        )

    # Simulate pre-040 legacy row (drop trigger temporarily to seed legacy <2500 row)
    raw.execute("DROP TRIGGER IF EXISTS trg_vcr_bounds_ins")
    raw.execute(
        "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise, container_paise, updated_at)"
        " VALUES ('v1', 'c1', 2100, 2900, '2026-09-01T00:00:00Z')"
    )
    raw.commit()

    # Legacy row remains readable
    eff = await get_effective_rates(conn, "c1", {"refill": 2800, "container": 3000})
    assert eff["refill"] == 2100
    assert eff["container"] == 2900

    # Updating via SQLite trigger or VendorService rejects < 2500 and > 10000
    with pytest.raises(sqlite3.IntegrityError):
        raw.execute(
            "UPDATE vendor_customer_rates SET refill_paise = 2200 WHERE vendor_id = 'v1' AND customer_id = 'c1'"
        )
    svc = VendorService(conn)
    with pytest.raises(ValidationError):
        await svc.set_customer_rate("v1", "c1", 2499, 3000)
    with pytest.raises(ValidationError):
        await svc.set_customer_rate("v1", "c1", 2500, 10001)

    updated = await svc.set_customer_rate("v1", "c1", 2850, 3550)
    assert updated["refill_paise"] == 2850
    assert updated["container_paise"] == 3550


def test_pricing_partial_deposit_exact_paise_subtraction():
    quote = pricing.compute_quote(
        [{"sku": "container", "qty": 2}],
        e=0,
        rates={"refill": 2800, "container": 3000, "deposit": 15000},
        deposit_already_paid_paise=10000,
    )
    # 2 containers * ₹150 = ₹300 (30000 paise) - ₹100 held = ₹200 due (20000 paise)
    assert quote["water_bill"] == 6000
    assert quote["deposit_due"] == 20000
    assert quote["total"] == 26000


@pytest.mark.asyncio
async def test_confirm_delivery_locked_to_dispatched_and_settlement():
    raw = _make_full_db()
    conn = AsyncSqliteConn(raw)
    _seed_user(raw, "v1", "+919826011111", "vendor")
    _seed_user(raw, "u1", "+919826022222", "user", vendor_id="v1")
    raw.execute(
        "INSERT INTO vendor_profile(user_id, max_stops_per_shift, max_jars_per_shift, active, on_duty, in_hand)"
        " VALUES ('v1', 25, 60, 1, 1, 0)"
    )
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, lat, lng, pincode, serviceable, created_at)"
        " VALUES ('a1', 'u1', 'home', 23.25, 77.41, '462016', 1, '2026-10-01T00:00:00Z')"
    )
    for oid, st, pmode in (("ord_placed", "placed", "cod"), ("ord_upi", "dispatched", "upi"), ("ord_disp", "dispatched", "cod")):
        raw.execute(
            "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due,"
            " cap_charge, total, payment_mode, payment_status, state, window_start, window_end,"
            " idempotency_key, payload_hash, quote_hash, quote_rate_version, created_at)"
            " VALUES (?, 'u1', 'a1', ?, 3, 1, 0, 8400, 0, 0, 8400, ?, 'unpaid', ?,"
            " '2026-10-01T08:00:00Z', '2026-10-01T10:00:00Z', ?, ?, 'qh', 'v1', '2026-10-01T00:00:00Z')",
            (oid, json.dumps([{"sku": "refill", "qty": 3}]), pmode, st, f"k-{oid}", f"ph-{oid}"),
        )
    raw.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('rt1', '2026-10-01', 'v1', 'z1', 'open')"
    )
    raw.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, version, status)"
        " VALUES ('stp1', 'rt1', 'ord_disp', 'u1', 1, 3, 1, 1, 'pending')"
    )
    raw.commit()

    svc = OrderService(
        OrderRepo(conn),
        LedgerRepo(conn),
        pricing,
        {"refill": 2800, "container": 3000, "deposit": 0},
    )

    # Placed order cannot self-confirm delivery
    with pytest.raises(ConflictError):
        await svc.confirm_delivery("u1", "ord_placed", received=True, cash_paid=True)

    # Dispatched unpaid UPI order cannot self-confirm delivery
    with pytest.raises(ConflictError):
        await svc.confirm_delivery("u1", "ord_upi", received=True, cash_paid=False)

    # Dispatched COD with cash_paid=True transitions to delivered and updates ledger held = 3 - 1 = +2 & in_hand
    res = await svc.confirm_delivery("u1", "ord_disp", received=True, cash_paid=True)
    assert res["state"] == "delivered"
    led = await LedgerRepo(conn).get("u1")
    assert led["held"] == 2
    vp = raw.execute("SELECT in_hand FROM vendor_profile WHERE user_id = 'v1'").fetchone()
    assert int(vp["in_hand"]) == 8400


@pytest.mark.asyncio
async def test_subscription_cancel_writes_canceled_and_allows_resubscribe():
    raw = _make_full_db()
    conn = AsyncSqliteConn(raw)
    _seed_user(raw, "u1", "+919826022222", "user")
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, lat, lng, pincode, serviceable, created_at)"
        " VALUES ('a1', 'u1', 'home', 23.25, 77.41, '462016', 1, '2026-10-01T00:00:00Z')"
    )
    raw.commit()

    svc = SubscriptionService(conn)
    s1 = await svc.create("u1", {"address_id": "a1", "qty": 2, "schedule_type": "daily"})
    cancelled = await svc.cancel("u1", s1["id"], reason="done testing")
    assert cancelled["status"] == "canceled"
    db_row = raw.execute("SELECT status, canceled_at FROM subscriptions WHERE id = ?", (s1["id"],)).fetchone()
    assert db_row["status"] == "canceled"
    assert db_row["canceled_at"] is not None

    with pytest.raises(Exception):
        await svc.pause("u1", s1["id"], "2026-10-10", "2026-10-12")

    s2 = await svc.create("u1", {"address_id": "a1", "qty": 1, "schedule_type": "alternate"})
    assert s2["status"] == "active"


@pytest.mark.asyncio
async def test_returns_assigned_status_and_no_phantom_15000_deposit():
    pytest.importorskip("httpx")
    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from app.api.deps import get_db_conn
    from app.api.v1 import returns as ret_mod
    from app.api.v1.admin import ops_support as admin_ops_mod
    from app.core.errors import register_exception_handlers

    raw = _make_full_db()
    conn = AsyncSqliteConn(raw)
    _seed_user(raw, "adm1", "+919826099999", "admin")
    _seed_user(raw, "v1", "+919826011111", "vendor")
    _seed_user(raw, "u1", "+919826022222", "user", vendor_id="v1")
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, lat, lng, pincode, serviceable, created_at)"
        " VALUES ('a1', 'u1', 'home', 23.25, 77.41, '462016', 1, '2026-10-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO returns(id, user_id, qty, address_id, status, sla_due, created_at)"
        " VALUES ('ret1', 'u1', 1, 'a1', 'requested', '2026-10-20', '2026-10-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues)"
        " VALUES ('u1', 1, 0, 0, 0)"
    )
    raw.commit()

    app = FastAPI()
    register_exception_handlers(app)
    app.include_router(ret_mod.ops_router, prefix="/v1")
    app.include_router(admin_ops_mod.router, prefix="/v1")

    admin_actor = {"id": "adm1", "role": "admin", "phone": "+919826099999", "suspended": False}
    vendor_actor = {"id": "v1", "role": "vendor", "phone": "+919826011111", "suspended": False}

    async def _db_override():
        return conn

    app.dependency_overrides[get_db_conn] = _db_override
    app.dependency_overrides[admin_ops_mod.Admin.dependency] = lambda: admin_actor
    app.dependency_overrides[ret_mod._vendor] = lambda: vendor_actor

    invalidate_runtime_config_cache(conn)
    client = TestClient(app)

    r_assign = client.post("/v1/admin/returns/ret1/assign", json={"vendor_id": "v1"})
    assert r_assign.status_code == 200, r_assign.text
    assert raw.execute("SELECT status FROM returns WHERE id = 'ret1'").fetchone()["status"] == "assigned"

    r_pick = client.post("/v1/returns/ret1/pickup", json={"empties_collected": 1, "caps_missing": 0})
    assert r_pick.status_code == 200, r_pick.text
    assert raw.execute("SELECT status FROM returns WHERE id = 'ret1'").fetchone()["status"] == "picked"

    # Zero deposit_paid & zero default deposit config => must NOT fabricate ₹150 (15000 paise) refund
    r_ref = client.post("/v1/admin/returns/ret1/refund", json={"method": "upi", "qty": 1})
    assert r_ref.status_code == 400, r_ref.text
    assert r_ref.json()["error"]["code"] == "VALIDATION"


@pytest.mark.asyncio
async def test_admin_daily_limit_and_record_payment_days_dues_split():
    pytest.importorskip("httpx")
    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from app.api.deps import get_db_conn
    from app.api.v1.admin import users as admin_users_mod
    from app.core.errors import register_exception_handlers

    raw = _make_full_db()
    conn = AsyncSqliteConn(raw)
    _seed_user(raw, "adm1", "+919826099999", "admin")
    _seed_user(raw, "v1", "+919826011111", "vendor")
    _seed_user(raw, "c1", "+919826022222", "user", vendor_id="v1")
    raw.execute(
        "INSERT INTO vendor_profile(user_id, max_stops_per_shift, max_jars_per_shift, active, on_duty, in_hand)"
        " VALUES ('v1', 25, 60, 1, 1, 0)"
    )
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, lat, lng, pincode, serviceable, created_at)"
        " VALUES ('a1', 'c1', 'home', 23.25, 77.41, '462016', 1, '2026-10-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window, next_run,"
        " schedule_type, recurrence, payment_method, billing_mode, billing_status, status)"
        " VALUES ('sub1', 'c1', 'a1', 1, 'refill', 'morning', '2026-10-02', 'daily', 'daily',"
        " 'cod', 'monthly_postpaid', 'active', 'active')"
    )
    raw.execute(
        "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise, container_paise, updated_at)"
        " VALUES ('v1', 'c1', 3000, 3500, '2026-10-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues)"
        " VALUES ('c1', 1, 0, 0, 5000)"
    )
    raw.commit()

    app = FastAPI()
    register_exception_handlers(app)
    app.include_router(admin_users_mod.router, prefix="/v1")
    admin_actor = {"id": "adm1", "role": "admin", "phone": "+919826099999", "suspended": False}

    async def _db_override():
        return conn

    app.dependency_overrides[get_db_conn] = _db_override
    app.dependency_overrides[admin_users_mod.Admin.dependency] = lambda: admin_actor

    client = TestClient(app)
    res_lim = client.patch("/v1/admin/users/c1/daily-limit", json={"daily_limit": 7})
    assert res_lim.status_code == 200, res_lim.text
    assert raw.execute("SELECT daily_jar_limit FROM users WHERE id = 'c1'").fetchone()["daily_jar_limit"] == 7

    svc = VendorService(conn)
    with pytest.raises(ValidationError):
        await svc.record_payment_days("v1", "c1", {"days_paid": 2, "cash_paise": 0})

    # 2 days * 3000 = 6000 advance + 5000 past dues = 11000 paise total cash
    out = await svc.record_payment_days(
        "v1", "c1", {"days_paid": 2, "cash_paise": 11000, "settle_dues": True}
    )
    assert out["cash_paise"] == 11000
    assert out["days_paid"] == 2
    assert (await LedgerRepo(conn).get("c1"))["dues"] == 0
    vp = raw.execute("SELECT in_hand FROM vendor_profile WHERE user_id = 'v1'").fetchone()
    assert int(vp["in_hand"]) == 11000


@pytest.mark.asyncio
async def test_auto_repool_resets_otp_and_bumps_version():
    from app.core.time_utils import ist_today_iso

    raw = _make_full_db()
    conn = AsyncSqliteConn(raw)
    _seed_user(raw, "v1", "+919826011111", "vendor")
    _seed_user(raw, "u1", "+919826022222", "user", vendor_id="v1")
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, lat, lng, pincode, serviceable, created_at)"
        " VALUES ('a1', 'u1', 'home', 23.25, 77.41, '462016', 1, '2026-10-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due,"
        " cap_charge, total, payment_mode, payment_status, state, window_start, window_end,"
        " idempotency_key, payload_hash, quote_hash, quote_rate_version, created_at)"
        " VALUES ('ord1', 'u1', 'a1', '[]', 1, 0, 0, 2800, 0, 0, 2800, 'cod', 'unpaid', 'assigned',"
        " '2026-10-01T08:00:00Z', '2026-10-01T10:00:00Z', 'k1', 'ph1', 'qh', 'v1', '2026-10-01T00:00:00Z')"
    )
    today = ist_today_iso()
    raw.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('rt1', ?, 'v1', 'z1', 'open')",
        (today,),
    )
    raw.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, version, status, pod_otp, pod_attempts)"
        " VALUES ('stp1', 'rt1', 'ord1', 'u1', 1, 1, 0, 1, 'pending', '123456', 2)"
    )
    raw.commit()

    rep = await auto_repool(conn, "v1")
    assert rep["repooled"] == 1
    srow = raw.execute("SELECT status, version, pod_otp, pod_attempts FROM stops WHERE id = 'stp1'").fetchone()
    assert srow["status"] == "failed"
    assert srow["version"] == 2
    assert srow["pod_otp"] is None
    assert srow["pod_attempts"] == 0
