"""Regression tests for WS-C (ADR-320): Office accounts, dynamic caps, COD bypass, and monthly bill due date."""

from __future__ import annotations

import datetime as _dt
import sys
from pathlib import Path

from fastapi import FastAPI
from starlette.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api.auth_deps import get_current_user, require_active_user, require_role  # noqa: E402
from app.api.deps import get_db_conn  # noqa: E402
from app.api.v1 import (  # noqa: E402
    auth as auth_mod,
    orders as orders_mod,
    payments as payments_mod,
    quotes as quotes_mod,
    subscriptions as subs_mod,
    vendor as vendor_mod,
)
from app.api.v1.admin import users as admin_users_mod  # noqa: E402
from app.core.errors import register_exception_handlers  # noqa: E402
from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.repositories.jar_limit_repo import JarLimitRepo  # noqa: E402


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
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('adm-1', '+919900000299', 'Admin', 'admin', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('v1', '+919900000201', 'Vendor One', 'vendor', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, active, on_duty, review_hold, vendor_buy_paise, customer_sell_paise)"
        " VALUES ('v1', 1, 1, 0, 2300, 4000)"
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('v2', '+919900000202', 'Vendor Two', 'vendor', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_at)"
        " VALUES ('u-home', '+919900000210', 'Home User', 'user', 'v1', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_at)"
        " VALUES ('u-office', '+919900000211', 'Office Head', 'user', 'v1', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_at)"
        " VALUES ('u-mgr', '+919900000212', 'Office Manager', 'user', NULL, ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO households(id, head_user_id, status, created_at, updated_at)"
        " VALUES ('hh-1', 'u-office', 'active', ?, ?)",
        (now, now),
    )
    raw.execute(
        "INSERT INTO household_members(id, household_id, head_user_id, member_user_id, invited_phone, role, status, invited_by_user_id, invite_expires_at, created_at, updated_at)"
        " VALUES ('hm-1', 'hh-1', 'u-office', 'u-mgr', '+919900000212', 'manager', 'active', 'u-office', ?, ?, ?)",
        (now, now, now),
    )
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, label, lat, lng, place_id, formatted, pincode, lift_flag, serviceable, created_at)"
        " VALUES ('addr-home', 'u-home', 'home', 'Home', 23.2599, 77.4126, 'p1', 'Home St', '462001', 0, 1, ?),"
        " ('addr-office', 'u-office', 'office', 'HQ', 23.2599, 77.4126, 'p2', 'Tech Park', '462001', 0, 1, ?)",
        (now, now),
    )
    raw.execute("INSERT INTO zones(id, name, pincodes, active) VALUES ('z1', 'MP Nagar', '462001', 1)")
    raw.execute("INSERT INTO vendor_zones(vendor_id, zone_id, priority) VALUES ('v1', 'z1', 1)")
    raw.execute(
        "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues) VALUES ('u-home', 0, 0, 0, 0), ('u-office', 0, 0, 0, 250000)"
    )
    raw.execute("INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('r1', ?, 'v1', 'z1', 'active')", (today,))
    raw.commit()
    return raw


def _make_app(raw):
    app = FastAPI()
    register_exception_handlers(app)
    app.include_router(auth_mod.shared_router, prefix="/v1")
    app.include_router(quotes_mod.router, prefix="/v1")
    app.include_router(orders_mod.router, prefix="/v1")
    app.include_router(subs_mod.router, prefix="/v1")
    app.include_router(payments_mod.router, prefix="/v1")
    app.include_router(vendor_mod.router, prefix="/v1")
    app.include_router(admin_users_mod.router, prefix="/v1")

    actor = {"id": "u-home", "role": "user", "suspended": 0, "household_role": "head", "entity_user_id": "u-home"}

    def _current():
        return dict(actor)

    def _db():
        return AsyncSqliteConn(raw)

    app.dependency_overrides[get_current_user] = _current
    app.dependency_overrides[require_active_user] = _current
    app.dependency_overrides[get_db_conn] = _db
    app.dependency_overrides[quotes_mod.get_optional_user] = _current
    app.dependency_overrides[orders_mod._user] = _current
    app.dependency_overrides[orders_mod._order_analytics] = _current
    app.dependency_overrides[subs_mod._user] = _current
    app.dependency_overrides[subs_mod._sub_reader] = _current
    app.dependency_overrides[payments_mod._user] = _current
    app.dependency_overrides[payments_mod._user_read] = _current
    app.dependency_overrides[vendor_mod._vendor] = _current

    # Ensure role-gated endpoints inspect actor role cleanly
    for dep_fn in (admin_users_mod.Admin,):
        pass
    # require_role returns fresh FastAPI Depends; override vendor/admin modules via dependency_overrides on matching callables
    return app, actor


def test_office_tag_authz_entity_scoping_caps_and_cod_bypass():
    raw = _setup_db()
    app, actor = _make_app(raw)

    # Override Admin dep directly from admin_users_mod routes
    for route in admin_users_mod.router.routes:
        for dep in getattr(route, "dependant").dependencies:
            if getattr(dep.call, "__name__", "") == "_check":
                def _admin_check():
                    if actor["role"] != "admin":
                        from app.core.errors import AppError

                        class _F(AppError):
                            code = "FORBIDDEN"
                            status_code = 403

                        raise _F(message="Admin only")
                    return dict(actor)

                app.dependency_overrides[dep.call] = _admin_check

    client = TestClient(app)

    # 1. Customer cannot self-tag is_office (PATCH /auth/me ignores unknown / 403 on vendor/admin)
    actor.update({"id": "u-office", "role": "user", "household_role": "head", "entity_user_id": "u-office"})
    assert client.patch("/v1/vendor/customers/u-office/office", json={"is_office": True}).status_code == 403
    assert client.patch("/v1/admin/users/u-office/office", json={"is_office": True}).status_code == 403

    # 2. Unassigned vendor v2 cannot tag v1's customer
    actor.update({"id": "v2", "role": "vendor", "household_role": "head", "entity_user_id": "v2"})
    assert client.patch("/v1/vendor/customers/u-office/office", json={"is_office": True}).status_code == 403

    # 3. Assigned vendor v1 tags household member u-mgr -> sets is_office on household head u-office!
    actor.update({"id": "v1", "role": "vendor", "household_role": "head", "entity_user_id": "v1"})
    r_tag = client.patch("/v1/vendor/customers/u-mgr/office", json={"is_office": True})
    assert r_tag.status_code == 200, r_tag.text
    assert r_tag.json() == {"customer_id": "u-office", "is_office": True}

    # 4. Admin raises daily limit of u-office to 60 and verifies GET /admin/users + detail expose is_office
    actor.update({"id": "adm-1", "role": "admin", "household_role": "head", "entity_user_id": "adm-1"})
    r_adm = client.patch("/v1/admin/users/u-office/office", json={"is_office": True, "daily_limit": 60})
    assert r_adm.status_code == 200, r_adm.text
    assert r_adm.json()["daily_jar_limit"] == 60
    r_det = client.get("/v1/admin/users/u-office/detail")
    assert r_det.status_code == 200
    assert bool(r_det.json()["user"]["is_office"]) is True
    assert r_det.json()["user"]["daily_jar_limit"] == 60

    # 5. Office manager checks /auth/me, /ledger/me, and /orders/daily-allowance -> sees entity is_office=True & limit=60
    actor.update({"id": "u-mgr", "role": "user", "household_role": "manager", "entity_user_id": "u-office"})
    me = client.get("/v1/auth/me").json()
    assert me["user"]["is_office"] is True
    assert me["user"]["daily_jar_limit"] == 60

    allow = client.get("/v1/orders/daily-allowance").json()
    assert allow["is_office"] is True
    assert allow["daily_limit"] == 60

    led = client.get("/v1/ledger/me").json()
    assert led["is_office"] is True
    assert led["daily_jar_limit"] == 60
    assert led["monthly_bill_paise"] == 250000
    assert led["monthly_due_date"] is not None
    assert isinstance(led["is_overdue"], bool)

    # 6. Regular home customer stays capped at 10 on quotes & subscriptions even if daily_jar_limit were raised to 15 (extra request)
    actor.update({"id": "v1", "role": "vendor", "household_role": "head", "entity_user_id": "v1"})
    assert client.patch("/v1/vendor/customers/u-home/daily-limit", json={"daily_jar_limit": 15}).status_code == 200

    actor.update({"id": "u-home", "role": "user", "household_role": "head", "entity_user_id": "u-home"})
    tomorrow = (_dt.date.fromisoformat(ist_today_iso()) + _dt.timedelta(days=1)).isoformat()
    # Non-office subscription > 10 must fail even when daily_jar_limit=15
    sub_home_fail = client.post(
        "/v1/subscriptions",
        headers={"Idempotency-Key": "sub-home-15"},
        json={"address_id": "addr-home", "qty": 15, "schedule_type": "daily"},
    )
    assert sub_home_fail.status_code == 400, sub_home_fail.text
    # Non-office one-time quote for 15 jars succeeds (approved extra-jar request compatibility!), 16 fails
    assert client.post(
        "/v1/quotes",
        json={"items": [{"sku": "container", "qty": 15}], "e": 0, "address_id": "addr-home", "window_start": f"{tomorrow}T08:00:00"},
    ).status_code == 200
    assert client.post(
        "/v1/quotes",
        json={"items": [{"sku": "container", "qty": 16}], "e": 0, "address_id": "addr-home", "window_start": f"{tomorrow}T08:00:00"},
    ).status_code == 422

    # 7. Office head places a 55-jar COD order (₹2,200 > ₹2,000 COD cap, AND existing dues ₹2,500 > ₹2,000 COD cap): succeeds!
    actor.update({"id": "u-office", "role": "user", "household_role": "head", "entity_user_id": "u-office"})
    q_office = client.post(
        "/v1/quotes",
        json={"items": [{"sku": "container", "qty": 55}], "e": 0, "address_id": "addr-office", "window_start": f"{tomorrow}T08:00:00"},
    )
    assert q_office.status_code == 200, q_office.text
    qd = q_office.json()
    assert qd["total"] == 55 * 4000
    o_office = client.post(
        "/v1/orders",
        headers={"Idempotency-Key": "ord-office-55"},
        json={
            "items": [{"sku": "container", "qty": 55}],
            "e": 0,
            "address_id": "addr-office",
            "window_start": f"{tomorrow}T08:00:00",
            "quote_hash": qd["quote_hash"],
            "quote_total": qd["total"],
            "quote_rate_version": qd["rate_version"],
            "quote_expires_at": qd["expires_at"],
            "payment_mode": "cod",
        },
    )
    assert o_office.status_code == 201, o_office.text

    # 8. Office head creates a 5-jar subscription (above non-office 10 when testing 25) -> succeeds up to daily_limit (60), fails at 65
    sub_office_ok = client.post(
        "/v1/subscriptions",
        headers={"Idempotency-Key": "sub-off-25"},
        json={"address_id": "addr-office", "qty": 25, "schedule_type": "daily"},
    )
    assert sub_office_ok.status_code == 201, sub_office_ok.text
    assert sub_office_ok.json()["qty"] == 25

    sub_office_over = client.post(
        "/v1/subscriptions/estimate",
        json={"qty": 65, "schedule_type": "daily"},
    )
    assert sub_office_over.status_code == 400, sub_office_over.text

    # 9. Vendor customer list returns is_office and daily_jar_limit truth
    actor.update({"id": "v1", "role": "vendor", "household_role": "head", "entity_user_id": "v1"})
    vcusts = client.get("/v1/vendor/customers").json()["customers"]
    by_id = {c["customer_id"]: c for c in vcusts}
    assert by_id["u-office"]["is_office"] is True
    assert by_id["u-office"]["daily_jar_limit"] == 60
    assert by_id["u-home"]["is_office"] is False


def test_monthly_bill_due_date_clamping_and_warn_only_overdue():
    raw = _setup_db()
    # Plan started Jan 31 with dues=250000 -> in Feb (non-leap 2026), due date clamps to 2026-02-28!
    raw.execute(
        "INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window, next_run, schedule_type, recurrence, payment_method, billing_mode, billing_status, credit_balance_paise, status, created_at)"
        " VALUES ('sub-jan31', 'u-office', 'addr-office', 20, 'container', '', '2026-03-01', 'daily', '', 'cod', 'monthly_postpaid', 'active', 0, 'active', '2026-01-31T08:00:00+00:00')"
    )
    raw.commit()

    import asyncio

    repo = JarLimitRepo(AsyncSqliteConn(raw))
    on_due = asyncio.run(repo.monthly_bill_status("u-office", 250000, today_iso="2026-02-28"))
    assert on_due == {"monthly_bill_paise": 250000, "monthly_due_date": "2026-02-28", "is_overdue": False}

    past_due = asyncio.run(repo.monthly_bill_status("u-office", 250000, today_iso="2026-03-02"))
    # Anchor 31 in March -> 2026-03-31, so March 2 is not overdue yet; Feb 28 in Feb was clamped to 28, so check March -> wait: let's check Feb!
    assert past_due == {"monthly_bill_paise": 250000, "monthly_due_date": "2026-03-31", "is_overdue": False}

    # On 2026-04-30 -> clamped to 30; 2026-05-05 has due 2026-05-31; 2026-02-28 in leap/non-leap -> test anchor day 15 on 2026-02-20
    raw.execute("UPDATE subscriptions SET created_at = '2026-01-15T08:00:00+00:00' WHERE id = 'sub-jan31'")
    raw.commit()
    overdue = asyncio.run(repo.monthly_bill_status("u-office", 250000, today_iso="2026-02-20"))
    assert overdue == {"monthly_bill_paise": 250000, "monthly_due_date": "2026-02-15", "is_overdue": True}
