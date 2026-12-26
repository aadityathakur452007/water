"""Regression tests for WS-D (F9, REQ-A4, REQ-A9): Vendor leave scheduling, zone auto-cover, no-rebind, and Trust review."""

from __future__ import annotations

import asyncio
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
from app.api.v1 import subscriptions as subs_mod, vendor as vendor_mod  # noqa: E402
from app.api.v1.admin import ops_support as admin_ops_mod  # noqa: E402
from app.core.errors import ConflictError, register_exception_handlers  # noqa: E402
from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.jobs.scheduler import run_due_subscriptions  # noqa: E402
from app.services.dispatch_service import assign_order  # noqa: E402
from app.services.subscription_service import SubscriptionService  # noqa: E402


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
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('adm-1', '+919900000399', 'Admin', 'admin', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('v1', '+919900000301', 'Primary Vendor', 'vendor', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, active, on_duty, review_hold, vendor_buy_paise, customer_sell_paise)"
        " VALUES ('v1', 1, 1, 0, 2300, 3500)"
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('v2', '+919900000302', 'Zone Peer Vendor', 'vendor', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, active, on_duty, review_hold, vendor_buy_paise, customer_sell_paise)"
        " VALUES ('v2', 1, 1, 0, 2300, 3500)"
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_at)"
        " VALUES ('u1', '+919900000310', 'Customer One', 'user', 'v1', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, label, lat, lng, place_id, formatted, pincode, lift_flag, serviceable, created_at)"
        " VALUES ('addr-1', 'u1', 'home', 'Home', 23.2599, 77.4126, 'p1', 'MP Nagar', '462001', 0, 1, ?)",
        (now,),
    )
    raw.execute("INSERT INTO zones(id, name, pincodes, active) VALUES ('z1', 'MP Nagar', '462001', 1)")
    raw.execute("INSERT INTO vendor_zones(vendor_id, zone_id, priority) VALUES ('v1', 'z1', 1), ('v2', 'z1', 2)")
    raw.execute("INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues) VALUES ('u1', 0, 0, 0, 0)")
    raw.execute(
        "INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window, next_run, schedule_type, recurrence, payment_method, billing_mode, billing_status, credit_balance_paise, status, created_at)"
        " VALUES ('sub-1', 'u1', 'addr-1', 2, 'container', '', ?, 'daily', '', 'cod', 'monthly_postpaid', 'active', 0, 'active', ?)",
        (today, now),
    )
    raw.commit()
    return raw


def _make_client(raw):
    app = FastAPI()
    register_exception_handlers(app)
    app.include_router(vendor_mod.router, prefix="/v1")
    app.include_router(subs_mod.router, prefix="/v1")
    app.include_router(admin_ops_mod.router, prefix="/v1")

    actor = {"id": "adm-1", "role": "admin", "suspended": 0, "household_role": "head", "entity_user_id": "adm-1"}

    def _current():
        return dict(actor)

    def _db():
        return AsyncSqliteConn(raw)

    app.dependency_overrides[get_current_user] = _current
    app.dependency_overrides[require_active_user] = _current
    app.dependency_overrides[get_db_conn] = _db
    app.dependency_overrides[vendor_mod._vendor] = _current
    app.dependency_overrides[subs_mod._sub_reader] = _current
    for route in admin_ops_mod.router.routes:
        for dep in getattr(route, "dependant").dependencies:
            if getattr(dep.call, "__name__", "") == "_check":
                app.dependency_overrides[dep.call] = _current
    return TestClient(app), actor


def test_leave_zone_auto_cover_serves_without_rebind_and_skip_when_no_cover():
    raw = _setup_db()
    client, actor = _make_client(raw)
    today = ist_today_iso()
    end_d = (_dt.date.fromisoformat(today) + _dt.timedelta(days=2)).isoformat()

    # 1. Vendor v1 requests leave for [today, today+2]
    actor.update({"id": "v1", "role": "vendor", "entity_user_id": "v1"})
    req = client.post(
        "/v1/vendor/leaves",
        json={"start_date": today, "end_date": end_d, "reason": "Family function"},
    )
    assert req.status_code == 201, req.text
    leave_id = req.json()["id"]

    # 2. Self-cover rejected by admin review
    actor.update({"id": "adm-1", "role": "admin", "entity_user_id": "adm-1"})
    self_cov = client.post(
        f"/v1/admin/vendor-leaves/{leave_id}/review",
        json={"action": "approved", "cover_vendor_id": "v1"},
    )
    assert self_cov.status_code == 400

    # 3. Admin approves without manual cover -> zone auto-cover selects v2 in zone z1 so customer gets delivery WITHOUT rebinding!
    app_res = client.post(
        f"/v1/admin/vendor-leaves/{leave_id}/review",
        json={"action": "approved", "note": "Zone peer covers"},
    )
    assert app_res.status_code == 200, app_res.text

    # Customer subscription does NOT show disrupted skip notice while peer v2 covers
    actor.update({"id": "u1", "role": "user", "entity_user_id": "u1"})
    sub_list = client.get("/v1/subscriptions").json()["data"]
    assert len(sub_list) == 1
    assert "vendor_leave" not in sub_list[0]

    # Scheduler generates today's order routed to peer vendor v2, while users.assigned_vendor_id stays 'v1'!
    res = asyncio.run(run_due_subscriptions(AsyncSqliteConn(raw), today=today))
    assert len(res["created"]) == 1, res
    order_id = res["created"][0]["order_id"]
    assigned = raw.execute("SELECT assigned_vendor_id FROM users WHERE id = 'u1'").fetchone()["assigned_vendor_id"]
    assert assigned == "v1", "Cover routing must NEVER rebind assigned_vendor_id!"
    stop_vendor = raw.execute(
        "SELECT r.vendor_id FROM stops s JOIN routes r ON r.id = s.route_id WHERE s.order_id = ?",
        (order_id,),
    ).fetchone()["vendor_id"]
    assert stop_vendor == "v2"

    # 4. Now suppose v2 is ALSO unavailable (on leave or inactive): next subscription due date skips via _advance_past + shows resume_date!
    raw.execute("UPDATE vendor_profile SET active = 0 WHERE user_id = 'v2'")
    raw.commit()
    tomorrow = (_dt.date.fromisoformat(today) + _dt.timedelta(days=1)).isoformat()
    sub_list_after = client.get("/v1/subscriptions").json()["data"]
    assert "vendor_leave" in sub_list_after[0]
    expected_resume = (_dt.date.fromisoformat(end_d) + _dt.timedelta(days=1)).isoformat()
    assert sub_list_after[0]["vendor_leave"]["resume_date"] == expected_resume

    res_skip = asyncio.run(run_due_subscriptions(AsyncSqliteConn(raw), today=tomorrow))
    assert len(res_skip["created"]) == 0, res_skip
    new_next = raw.execute("SELECT next_run FROM subscriptions WHERE id = 'sub-1'").fetchone()["next_run"]
    assert new_next == (_dt.date.fromisoformat(tomorrow) + _dt.timedelta(days=1)).isoformat()


def test_assign_order_rejects_on_leave_vendor():
    raw = _setup_db()
    today = ist_today_iso()
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    raw.execute(
        "INSERT INTO vendor_leaves(id, vendor_id, start_date, end_date, reason, status, created_at)"
        " VALUES ('lv-block', 'v1', ?, ?, 'Trip', 'approved', ?)",
        (today, today, now),
    )
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, water_bill, deposit_due, cap_charge, total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, payload_hash, quote_hash, quote_rate_version, created_at)"
        " VALUES ('ord-1', 'u1', 'addr-1', '[{\"sku\":\"container\",\"qty\":1}]', 1, 0, 3500, 0, 0, 3500, 'cod', 'unpaid', 'packed', ?, ?, 'k1', 'h1', 'qh1', 'v1', ?)",
        (f"{today}T08:00:00", f"{today}T12:00:00", now),
    )
    raw.commit()

    exc = None
    try:
        asyncio.run(assign_order(AsyncSqliteConn(raw), "ord-1", "v1", {"id": "adm-1", "role": "admin"}))
    except ConflictError as e:
        exc = e
    assert exc is not None and "leave" in exc.message.lower()
