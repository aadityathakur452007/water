"""Tests for 069: OTP preference, direct rider cancel, coords/pin, history, and live trail."""

from __future__ import annotations

import datetime as _dt
import json
import sys
from pathlib import Path

from starlette.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api.auth_deps import get_current_user, require_active_user  # noqa: E402
from app.api.deps import get_db_conn  # noqa: E402
from app.api.v1 import rider as rider_mod  # noqa: E402
from app.api.v1 import vendor as vendor_mod  # noqa: E402
from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.main import create_app  # noqa: E402
from app.services.tracking_service import LocationPingIn, validate_location_event  # noqa: E402


def _setup(actor_role: str = "rider"):
    reset_schema_cache()
    raw = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        if p.name in ("009_demo.sql", "011_port.sql"):
            continue
        raw.executescript(p.read_text(encoding="utf-8"))

    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    today = ist_today_iso()
    raw.executemany(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, password_hash, is_offline_customer, require_delivery_otp, created_at)"
        " VALUES (?, ?, ?, ?, ?, 'hash', 0, ?, ?)",
        [
            ("v1", "+919900000010", "Vendor 1", "vendor", None, 1, now),
            ("v2", "+919900000020", "Vendor 2", "vendor", None, 1, now),
            ("r1", "+919900000011", "Rider 1", "rider", "v1", 1, now),
            ("u1", "+919900000013", "Customer 1", "user", "v1", 1, now),
            ("u2", "+919900000014", "Customer NoOTP", "user", "v1", 0, now),
            ("u3", "+919900000015", "Other Vendor Cust", "user", "v2", 1, now),
        ],
    )
    raw.executemany(
        "INSERT INTO vendor_profile(user_id, active, on_duty, in_hand, vendor_buy_paise, customer_sell_paise)"
        " VALUES (?, 1, 1, 0, 2300, 3000)",
        [("v1",), ("v2",)],
    )
    raw.execute("INSERT INTO rider_profile(user_id, duty_status) VALUES ('r1', 'on_duty')")
    raw.executemany(
        "INSERT INTO addresses(id, user_id, type, label, lat, lng, formatted, pincode, serviceable, created_at)"
        " VALUES (?, ?, 'home', 'Home', ?, ?, ?, '462016', 1, ?)",
        [
            ("a1", "u1", 23.2599, 77.4126, "12 Arera Colony", now),
            ("a2", "u2", 23.2610, 77.4150, "45 MP Nagar", now),
            ("a3", "u3", 23.2700, 77.4200, "99 Other Zone", now),
        ],
    )
    raw.executemany(
        "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues, advance_paise)"
        " VALUES (?, 2, 0, 0, 3000, 0)",
        [("u1",), ("u2",), ("u3",)],
    )
    raw.executemany(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge, total,"
        " payment_mode, payment_status, state, window_start, window_end, idempotency_key, quote_rate_version, created_at, delivery_otp, require_otp)"
        " VALUES (?, ?, ?, ?, 1, 0, 0, 3000, 0, 0, 3000, 'cod', 'unpaid', 'dispatched', ?, '', ?, 'v1', ?, ?, ?)",
        [
            ("o1", "u1", "a1", json.dumps([{"sku": "container", "qty": 1}]), f"{today}T09:00:00", "k1", now, "1234", 1),
            ("o2", "u2", "a2", json.dumps([{"sku": "container", "qty": 1}]), f"{today}T09:30:00", "k2", now, None, 0),
        ],
    )
    raw.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('rt1', ?, 'v1', 'z1', 'open')",
        (today,),
    )
    raw.executemany(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, status, rider_id, pod_otp, version)"
        " VALUES (?, 'rt1', ?, ?, ?, 1, 1, 'pending', 'r1', ?, 1)",
        [
            ("s1", "o1", "u1", 1, "1234"),
            ("s2", "o2", "u2", 2, None),
        ],
    )
    raw.commit()

    app = create_app()
    conn = AsyncSqliteConn(raw)
    actors = {
        "rider": {"id": "r1", "role": "rider", "name": "Rider 1", "phone": "+919900000011", "assigned_vendor_id": "v1"},
        "vendor": {"id": "v1", "role": "vendor", "name": "Vendor 1", "phone": "+919900000010"},
        "user": {"id": "u1", "role": "user", "name": "Customer 1", "phone": "+919900000013"},
    }
    actor = actors[actor_role]

    async def _db():
        yield conn

    app.dependency_overrides[get_db_conn] = _db
    app.dependency_overrides[get_current_user] = lambda: actor
    app.dependency_overrides[require_active_user] = lambda: actor
    app.dependency_overrides[rider_mod._rider] = lambda: actors["rider"]
    app.dependency_overrides[vendor_mod._vendor] = lambda: actors["vendor"]
    return raw, TestClient(app)


def test_routes_expose_coords_and_otp_required() -> None:
    _, client = _setup("rider")
    r_rider = client.get("/v1/rider/routes/today")
    assert r_rider.status_code == 200, r_rider.text
    stops = {s["id"]: s for s in r_rider.json()["stops"]}
    assert stops["s1"]["lat"] == 23.2599
    assert stops["s1"]["lng"] == 77.4126
    assert stops["s1"]["pin_source"] == "exact"
    assert stops["s1"]["otp_required"] is True
    assert stops["s2"]["otp_required"] is False

    r_vendor = client.get("/v1/vendor/routes/today")
    assert r_vendor.status_code == 200, r_vendor.text
    vstops = {s["id"]: s for s in r_vendor.json()["stops"]}
    assert vstops["s1"]["lat"] == 23.2599
    assert vstops["s1"]["otp_required"] is True
    assert vstops["s2"]["otp_required"] is False


def test_no_otp_order_completes_without_otp_while_otp_order_enforces() -> None:
    _, client = _setup("rider")
    # s1 requires OTP -> missing OTP fails
    fail_r = client.post(
        "/v1/rider/stops/s1/complete",
        json={"delivery_otp": "", "empties_count": 1, "cash": 3000},
    )
    assert fail_r.status_code >= 400

    # s2 opted out of OTP -> completes cleanly without OTP
    ok_r = client.post(
        "/v1/rider/stops/s2/complete",
        json={"delivery_otp": "", "empties_count": 1, "cash": 3000},
    )
    assert ok_r.status_code == 200, ok_r.text
    assert ok_r.json()["status"] == "delivered"


def test_rider_direct_cancel_without_otp_settles_and_notifies() -> None:
    raw, client = _setup("rider")
    res = client.post(
        "/v1/rider/stops/s1/cancel",
        json={"reason": "DOOR_LOCKED", "note": "Customer away"},
    )
    assert res.status_code == 200, res.text
    assert res.json()["status"] == "cancelled"

    srow = raw.execute("SELECT status, failure_reason FROM stops WHERE id = 's1'").fetchone()
    assert srow["status"] == "failed"
    assert "DOOR_LOCKED" in srow["failure_reason"]

    orow = raw.execute("SELECT state FROM orders WHERE id = 'o1'").fetchone()
    assert orow["state"] == "cancelled"

    notifs = [
        (r["user_id"], r["type"])
        for r in raw.execute("SELECT user_id, type FROM notifications").fetchall()
    ]
    assert ("v1", "order_cancelled_by_rider") in notifs
    assert ("u1", "order_cancelled") in notifs


def test_customer_history_and_pin_update_scoped() -> None:
    raw, client = _setup("vendor")
    hist = client.get("/v1/vendor/customers/u1/history")
    assert hist.status_code == 200, hist.text
    body = hist.json()
    assert body["customer"]["id"] == "u1"
    assert body["ledger"]["held"] == 2
    assert len(body["orders"]) == 1

    # Cross-vendor customer history must 404
    cross = client.get("/v1/vendor/customers/u3/history")
    assert cross.status_code == 404

    # Rider history & pin update
    r_hist = client.get("/v1/rider/customers/u1/history")
    assert r_hist.status_code == 200
    pin_res = client.post("/v1/rider/stops/s1/pin", json={"lat": 23.2655, "lng": 77.4199})
    assert pin_res.status_code == 200, pin_res.text
    arow = raw.execute("SELECT lat, lng FROM addresses WHERE id = 'a1'").fetchone()
    assert round(arow["lat"], 4) == 23.2655

    # Reject Null Island (0, 0)
    bad_pin = client.post("/v1/rider/stops/s1/pin", json={"lat": 0.0, "lng": 0.0})
    assert bad_pin.status_code == 400


def test_customer_otp_preference_toggle() -> None:
    raw, client = _setup("user")
    r = client.patch("/v1/auth/me", json={"require_delivery_otp": False})
    assert r.status_code == 200, r.text
    assert r.json()["user"]["require_delivery_otp"] is False
    row = raw.execute("SELECT require_delivery_otp FROM users WHERE id = 'u1'").fetchone()
    assert row["require_delivery_otp"] == 0


def test_live_trail_accumulates_and_resets_on_new_session() -> None:
    now = _dt.datetime.now(_dt.timezone.utc)
    p1 = LocationPingIn(seq=1, session_id="sess-1", lat=23.2500, lng=77.4100, accuracy_m=8.0, device_ts=now.isoformat())
    s1, st1 = validate_location_event(p1, rider_id="r1", vendor_id="v1", now_utc=now)
    assert st1 == "accepted"
    assert s1["trail"] == [[23.25, 77.41]]

    # 5m move -> trail stays 1 point (deduped <20m)
    p2 = LocationPingIn(seq=2, session_id="sess-1", lat=23.25002, lng=77.41002, accuracy_m=8.0, device_ts=(now + _dt.timedelta(seconds=5)).isoformat())
    s2, st2 = validate_location_event(p2, rider_id="r1", vendor_id="v1", last_state=s1, now_utc=now + _dt.timedelta(seconds=5))
    assert st2 == "accepted"
    assert len(s2["trail"]) == 1

    # >100m move -> appended to trail
    p3 = LocationPingIn(seq=3, session_id="sess-1", lat=23.2520, lng=77.4120, accuracy_m=8.0, device_ts=(now + _dt.timedelta(seconds=15)).isoformat())
    s3, st3 = validate_location_event(p3, rider_id="r1", vendor_id="v1", last_state=s2, now_utc=now + _dt.timedelta(seconds=15))
    assert st3 == "accepted"
    assert len(s3["trail"]) == 2

    # New session resets trail
    p4 = LocationPingIn(seq=1, session_id="sess-2", lat=23.2550, lng=77.4150, accuracy_m=8.0, device_ts=(now + _dt.timedelta(seconds=25)).isoformat())
    s4, st4 = validate_location_event(p4, rider_id="r1", vendor_id="v1", last_state=s3, now_utc=now + _dt.timedelta(seconds=25))
    assert st4 == "accepted"
    assert len(s4["trail"]) == 1


def test_vendor_whatsapp_receipt_mark_scoped_and_exposed() -> None:
    raw, client = _setup("vendor")
    raw.execute("UPDATE stops SET status = 'done' WHERE id = 's1'")
    raw.execute("INSERT OR IGNORE INTO routes (id, vendor_id, date, status) VALUES ('r2', 'v2', date('now'), 'open')")
    raw.execute(
        "INSERT INTO stops (id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, status, version) "
        "VALUES ('s_other', 'r2', 'o1', 'u1', 1, 1, 0, 'done', 1)"
    )
    raw.commit()

    rt = client.get("/v1/vendor/routes/today")
    assert rt.status_code == 200
    s1 = next(s for s in rt.json()["stops"] if s["id"] == "s1")
    assert s1["receipt_state"] == "pending"

    # Cross-vendor stop update must affect 0 rows
    other_res = client.post("/v1/vendor/stops/receipts/mark", json={"stop_ids": ["s_other"], "state": "dismissed"})
    assert other_res.status_code == 200
    assert other_res.json()["updated"] == 0

    # Own stop mark as sent updates DB & surfaces on route reload
    mark_res = client.post("/v1/vendor/stops/receipts/mark", json={"stop_ids": ["s1"], "state": "sent"})
    assert mark_res.status_code == 200
    assert mark_res.json()["updated"] == 1
    rt2 = client.get("/v1/vendor/routes/today")
    s1_after = next(s for s in rt2.json()["stops"] if s["id"] == "s1")
    assert s1_after["receipt_state"] == "sent"

    # Invalid state rejected
    bad = client.post("/v1/vendor/stops/receipts/mark", json={"stop_ids": ["s1"], "state": "invalid"})
    assert bad.status_code == 400
