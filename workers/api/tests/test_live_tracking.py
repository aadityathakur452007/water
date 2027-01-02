"""Tests for Live Rider Tracking: eligibility, sharding, rate limits, authz, WS, and SQLite pool."""

from __future__ import annotations

import datetime as _dt
import hashlib
import json
import sys
from pathlib import Path

import pytest
from starlette.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api.deps import get_db_conn
from app.db import get_connection, get_pooled_connection
from app.db_d1 import AsyncSqliteConn
from app.db_schema import reset_schema_cache
from app.factory import create_app
from app.services.tracking_service import (
    LocationPingIn,
    compute_freshness,
    evaluate_window,
    reset_tracking_caches,
    shard_for_vendor,
    validate_location_event,
)

MIG_DIR = API_ROOT / "src" / "app" / "db" / "migrations"
MIGS = [
    "002_auth.sql",
    "003_addresses.sql",
    "004_orders.sql",
    "005_payments.sql",
    "007_ops.sql",
    "010_config_audit.sql",
    "014_access_codes.sql",
    "015_pod_otp.sql",
    "016_stop_fields.sql",
    "019_rate_counters.sql",
    "020_user_email.sql",
    "024_user_assigned_vendor.sql",
    "026_user_password.sql",
    "027_pod_otp_lifecycle.sql",
    "028_p0_money_monthly.sql",
    "029_p0_correctness.sql",
    "030_rider_dispatch.sql",
    "031_users_role_rider.sql",
    "033_rider_profile_and_vendor_capacity.sql",
    "040_live_tracking.sql",
    "059_tracking_session_id.sql",
]

DAY = (_dt.datetime.now(_dt.timezone.utc) + _dt.timedelta(hours=5, minutes=30)).date().isoformat()
NOW_ISO = _dt.datetime.now(_dt.timezone.utc).isoformat()
EXPIRY = (_dt.datetime.now(_dt.timezone.utc) + _dt.timedelta(hours=12)).isoformat()


def _h(t: str) -> str:
    return hashlib.sha256(t.encode()).hexdigest()


def _seed():
    reset_schema_cache()
    reset_tracking_caches()
    c = get_connection(":memory:")
    c.executescript("\n".join((MIG_DIR / m).read_text(encoding="utf-8") for m in MIGS))
    c.execute(
        "INSERT INTO users (id, phone, name, role, assigned_vendor_id, created_at) VALUES "
        "('admin1', '+919800000000', 'Root Admin', 'admin', NULL, ?),"
        "('v1', '+919800000001', 'Vendor One', 'vendor', NULL, ?),"
        "('v2', '+919800000002', 'Vendor Two', 'vendor', NULL, ?),"
        "('u1', '+919800000003', 'Customer One', 'user', 'v1', ?),"
        "('r1', '+919800000004', 'Rider One', 'rider', 'v1', ?),"
        "('r2', '+919800000005', 'Rider Two', 'rider', 'v2', ?)",
        (NOW_ISO, NOW_ISO, NOW_ISO, NOW_ISO, NOW_ISO, NOW_ISO),
    )
    c.execute(
        "INSERT INTO rider_profile (user_id, duty_status, tracking_armed, updated_at) VALUES "
        "('r1', 'on_duty', 1, ?), ('r2', 'on_duty', 1, ?)",
        (NOW_ISO, NOW_ISO),
    )
    c.execute(
        "INSERT INTO zones (id, name, pincodes, active) VALUES ('z1', 'MP Nagar', '462001', 1)"
    )
    c.execute("INSERT INTO vendor_zones (vendor_id, zone_id, priority) VALUES ('v1', 'z1', 0)")
    c.execute(
        "INSERT INTO addresses (id, user_id, type, label, formatted, pincode, lat, lng, created_at) "
        "VALUES ('a1', 'u1', 'home', 'Home', 'MP Nagar Zone 1', '462001', 23.233, 77.434, ?)",
        (NOW_ISO,),
    )
    c.execute(
        "INSERT INTO orders (id, user_id, address_id, items, n, e, water_bill, total, payment_mode, payment_status, state, window_start, idempotency_key, created_at) "
        "VALUES ('o1', 'u1', 'a1', '[]', 2, 0, 5600, 5600, 'cod', 'unpaid', 'dispatched', ?, 'k1', ?)",
        (NOW_ISO, NOW_ISO),
    )
    c.execute(
        "INSERT INTO routes (id, date, vendor_id, zone, status) VALUES "
        "('rt1', ?, 'v1', 'z1', 'open'), ('rt2', ?, 'v2', 'z1', 'open')",
        (DAY, DAY),
    )
    c.execute(
        "INSERT INTO stops (id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, status, rider_id) "
        "VALUES ('s1', 'rt1', 'o1', 'u1', 1, 2, 0, 'pending', 'r1'),"
        "('s2', 'rt2', NULL, 'u1', 1, 1, 0, 'pending', 'r2')",
    )
    c.execute(
        "INSERT INTO sessions (id, user_id, role, device_fp, token_hash, refresh_hash, family_id, expires_at, refresh_expires_at, session_expires_at, created_at) VALUES "
        "('sa', 'admin1', 'admin', 'd', ?, 'ra', 'fa', ?, ?, ?, ?),"
        "('sv1', 'v1', 'vendor', 'd', ?, 'rv1', 'fv1', ?, ?, ?, ?),"
        "('sv2', 'v2', 'vendor', 'd', ?, 'rv2', 'fv2', ?, ?, ?, ?),"
        "('sr1', 'r1', 'rider', 'd', ?, 'rr1', 'fr1', ?, ?, ?, ?),"
        "('sr2', 'r2', 'rider', 'd', ?, 'rr2', 'fr2', ?, ?, ?, ?)",
        (
            _h("tok-admin"), EXPIRY, EXPIRY, EXPIRY, NOW_ISO,
            _h("tok-v1"), EXPIRY, EXPIRY, EXPIRY, NOW_ISO,
            _h("tok-v2"), EXPIRY, EXPIRY, EXPIRY, NOW_ISO,
            _h("tok-r1"), EXPIRY, EXPIRY, EXPIRY, NOW_ISO,
            _h("tok-r2"), EXPIRY, EXPIRY, EXPIRY, NOW_ISO,
        ),
    )
    # Force wide shift window for unit tests regardless of wall clock
    c.execute("UPDATE config SET value = '00:00' WHERE key = 'tracking_window_start_ist'")
    c.execute("UPDATE config SET value = '23:59' WHERE key = 'tracking_window_end_ist'")
    c.execute("UPDATE config SET value = '1' WHERE key = 'tracking_min_ping_interval_s'")
    c.commit()
    return c


def _client(conn, surface: str = "all") -> TestClient:
    app = create_app(surface)
    app.dependency_overrides[get_db_conn] = lambda: AsyncSqliteConn(conn)
    return TestClient(app)


def test_consistent_shard_distribution():
    shards = {shard_for_vendor(f"vendor-{i}", 4) for i in range(40)}
    assert shards == {0, 1, 2, 3}
    assert shard_for_vendor("v1", 4) == shard_for_vendor("v1", 4)


def test_window_and_grace_evaluation():
    cfg = {
        "tracking_window_start_ist": "07:45",
        "tracking_window_end_ist": "12:30",
        "tracking_post_window_grace_min": "60",
    }
    # 09:00 IST = 03:30 UTC
    in_win, reason = evaluate_window(
        cfg, has_active_stops=False, now_utc=_dt.datetime(2026, 12, 16, 3, 30, tzinfo=_dt.timezone.utc)
    )
    assert in_win is True and reason == "within_shift_window"

    # 13:00 IST = 07:30 UTC (inside grace ONLY when stops remain active)
    grace_ok, reason_g = evaluate_window(
        cfg, has_active_stops=True, now_utc=_dt.datetime(2026, 12, 16, 7, 30, tzinfo=_dt.timezone.utc)
    )
    assert grace_ok is True and reason_g == "post_window_grace_active_stops"
    grace_no, _ = evaluate_window(
        cfg, has_active_stops=False, now_utc=_dt.datetime(2026, 12, 16, 7, 30, tzinfo=_dt.timezone.utc)
    )
    assert grace_no is False

    # 16:00 IST = 10:30 UTC -> closed
    out_win, reason_o = evaluate_window(
        cfg, has_active_stops=True, now_utc=_dt.datetime(2026, 12, 16, 10, 30, tzinfo=_dt.timezone.utc)
    )
    assert out_win is False and reason_o == "outside_shift_window"


def test_validation_dedup_jump_and_freshness():
    t0 = _dt.datetime(2026, 12, 16, 4, 0, 0, tzinfo=_dt.timezone.utc)
    p1 = LocationPingIn(seq=1, lat=23.2599, lng=77.4126, accuracy_m=10.0, device_ts=t0.isoformat())
    ev1, st1 = validate_location_event(p1, rider_id="r1", vendor_id="v1", now_utc=t0)
    assert st1 == "accepted"

    # Duplicate seq
    _, st_dup = validate_location_event(p1, rider_id="r1", vendor_id="v1", last_state=ev1, now_utc=t0)
    assert st_dup == "duplicate"

    # Unreasonable jump (>140 km/h with poor accuracy)
    t1 = t0 + _dt.timedelta(seconds=5)
    p_jump = LocationPingIn(seq=2, lat=28.6139, lng=77.2090, accuracy_m=80.0, device_ts=t1.isoformat())
    _, st_jump = validate_location_event(p_jump, rider_id="r1", vendor_id="v1", last_state=ev1, now_utc=t1)
    assert st_jump == "jump_ignored"

    assert compute_freshness(t0.isoformat(), "transmitting", now_utc=t0 + _dt.timedelta(seconds=20))[0] == "live"
    assert compute_freshness(t0.isoformat(), "transmitting", now_utc=t0 + _dt.timedelta(seconds=90))[0] == "live"
    assert compute_freshness(t0.isoformat(), "transmitting", now_utc=t0 + _dt.timedelta(seconds=150))[0] == "stale"
    assert compute_freshness(t0.isoformat(), "transmitting", now_utc=t0 + _dt.timedelta(seconds=400))[0] == "offline"


def test_tracking_http_ping_isolation_and_rate_limit():
    conn = _seed()
    client = _client(conn)

    # Rider 1 transmits valid GPS ping
    r1 = client.post(
        "/v1/rider/tracking/ping",
        headers={"Authorization": "Bearer tok-r1"},
        json={
            "seq": 1,
            "lat": 23.251,
            "lng": 77.411,
            "accuracy_m": 8.0,
            "speed_mps": 5.5,
            "device_ts": _dt.datetime.now(_dt.timezone.utc).isoformat(),
        },
    )
    assert r1.status_code == 200
    assert r1.json()["status"] == "accepted"

    # Immediate second ping hits 429 rate limit (min_ping_interval_s = 1)
    r_fast = client.post(
        "/v1/rider/tracking/ping",
        headers={"Authorization": "Bearer tok-r1"},
        json={
            "seq": 2,
            "lat": 23.252,
            "lng": 77.412,
            "device_ts": _dt.datetime.now(_dt.timezone.utc).isoformat(),
        },
    )
    assert r_fast.status_code == 429

    # Rider 2 transmits under Vendor 2
    r2 = client.post(
        "/v1/rider/tracking/ping",
        headers={"Authorization": "Bearer tok-r2"},
        json={
            "seq": 1,
            "lat": 23.290,
            "lng": 77.450,
            "device_ts": _dt.datetime.now(_dt.timezone.utc).isoformat(),
        },
    )
    assert r2.status_code == 200

    # Vendor 1 sees ONLY r1, never r2
    v1_live = client.get("/v1/vendor/tracking/live", headers={"Authorization": "Bearer tok-v1"})
    assert v1_live.status_code == 200
    v1_ids = {r["rider_id"] for r in v1_live.json()["riders"]}
    assert v1_ids == {"r1"}

    # Admin sees BOTH r1 and r2
    adm_live = client.get("/v1/admin/tracking/live", headers={"Authorization": "Bearer tok-admin"})
    assert adm_live.status_code == 200
    adm_ids = {r["rider_id"] for r in adm_live.json()["riders"]}
    assert adm_ids == {"r1", "r2"}

    # Rider cannot call Admin or Vendor tracking endpoints
    assert client.get("/v1/admin/tracking/live", headers={"Authorization": "Bearer tok-r1"}).status_code == 403
    assert client.get("/v1/vendor/tracking/live", headers={"Authorization": "Bearer tok-r1"}).status_code == 403


def test_websocket_fanout_isolation_and_admin_ticket():
    conn = _seed()
    client = _client(conn)

    # Admin, vendors, and rider mint single-use WS tickets (no raw tokens in query strings)
    t_res = client.post("/v1/admin/tracking/ws-ticket", headers={"Authorization": "Bearer tok-admin"})
    assert t_res.status_code == 200
    ticket = t_res.json()["ticket"]

    v1_ticket = client.post("/v1/vendor/tracking/ws-ticket", headers={"Authorization": "Bearer tok-v1"}).json()["ticket"]
    v2_ticket = client.post("/v1/vendor/tracking/ws-ticket", headers={"Authorization": "Bearer tok-v2"}).json()["ticket"]
    r1_ticket = client.post("/v1/rider/tracking/ws-ticket", headers={"Authorization": "Bearer tok-r1"}).json()["ticket"]

    # Legacy query-param ?token= is rejected
    with pytest.raises(Exception):
        with client.websocket_connect("/v1/vendor/tracking/ws?token=tok-v1"):
            pass

    with client.websocket_connect(f"/v1/admin/tracking/ws?ticket={ticket}") as ws_admin, \
         client.websocket_connect(f"/v1/vendor/tracking/ws?ticket={v1_ticket}") as ws_v1, \
         client.websocket_connect(f"/v1/vendor/tracking/ws?ticket={v2_ticket}") as ws_v2, \
         client.websocket_connect(f"/v1/rider/tracking/ws?ticket={r1_ticket}") as ws_r1:

        assert json.loads(ws_admin.receive_text())["type"] == "snapshot"
        assert json.loads(ws_v1.receive_text())["type"] == "snapshot"
        assert json.loads(ws_v2.receive_text())["type"] == "snapshot"
        assert json.loads(ws_r1.receive_text())["type"] == "connected"

        ws_r1.send_text(json.dumps({
            "seq": 10,
            "lat": 23.255,
            "lng": 77.415,
            "accuracy_m": 6.0,
            "device_ts": _dt.datetime.now(_dt.timezone.utc).isoformat(),
        }))
        ack = json.loads(ws_r1.receive_text())
        assert ack["type"] == "ack"
        assert ack["status"] == "accepted"

        adm_msg = json.loads(ws_admin.receive_text())
        v1_msg = json.loads(ws_v1.receive_text())
        assert adm_msg["type"] == "rider_location"
        assert adm_msg["rider"]["rider_id"] == "r1"
        assert v1_msg["type"] == "rider_location"
        assert v1_msg["rider"]["rider_id"] == "r1"

        # Vendor 2 stays isolated: only receives pong to its own ping, never r1's frame
        ws_v2.send_text("ping")
        assert json.loads(ws_v2.receive_text())["type"] == "pong"


def test_role_surfaces_and_sqlite_pool(tmp_path):
    # Role surfaces mount cleanly
    assert "/v1/vendor/tracking/live" in create_app("vendor").openapi()["paths"]
    assert "/v1/rider/tracking/policy" in create_app("rider").openapi()["paths"]
    assert "/v1/admin/tracking/live" in create_app("admin").openapi()["paths"]
    assert "/v1/rider/tracking/ping" in create_app("track").openapi()["paths"]

    # Pooled SQLite reuses connection & sets WAL pragma
    db_file = tmp_path / "pool_test.db"
    c1 = get_pooled_connection(db_file)
    c2 = get_pooled_connection(db_file)
    assert c1 is c2
    mode = c1.execute("PRAGMA journal_mode").fetchone()[0]
    assert str(mode).lower() == "wal"
    c1.close()


def test_golden_dart_payloads_and_session_seq():
    """Exact rider-app payload shapes (nulls, http_fallback) must validate."""
    t0 = _dt.datetime.now(_dt.timezone.utc)
    stationary = LocationPingIn.model_validate({
        "seq": 5, "lat": 23.251, "lng": 77.411, "accuracy_m": 12.0,
        "heading_deg": None, "speed_mps": None,
        "connectivity": "http_fallback",
        "device_ts": t0.isoformat(), "session_id": "sess-old",
    })
    ev, status = validate_location_event(
        stationary, rider_id="r1", vendor_id="v1", now_utc=t0,
    )
    assert status == "accepted"
    assert ev["heading_deg"] == 0.0 and ev["speed_mps"] == 0.0
    assert ev["session_id"] == "sess-old"

    # Same session, replayed seq -> duplicate
    _, dup = validate_location_event(
        LocationPingIn.model_validate({
            "seq": 5, "lat": 23.251, "lng": 77.411,
            "connectivity": "reconnected", "device_ts": t0.isoformat(),
            "session_id": "sess-old",
        }),
        rider_id="r1", vendor_id="v1", last_state=ev, now_utc=t0,
    )
    assert dup == "duplicate"

    # New device/session: seq reset to 1 accepted (F1 fix)
    ev2, status2 = validate_location_event(
        LocationPingIn.model_validate({
            "seq": 1, "lat": 23.260, "lng": 77.420,
            "device_ts": (t0 + _dt.timedelta(seconds=90)).isoformat(),
            "session_id": "sess-new",
        }),
        rider_id="r1", vendor_id="v1", last_state=ev, now_utc=t0,
    )
    assert status2 == "accepted"
    assert ev2["last_seq"] == 1


def test_gps_lock_and_customer_coords_and_reason():
    from app.services.tracking_service import (
        mint_ws_ticket,
        verify_ws_ticket,
    )

    conn = _seed()
    conn.execute(
        "INSERT INTO sessions (id, user_id, role, device_fp, token_hash, refresh_hash, family_id, expires_at, refresh_expires_at, session_expires_at, created_at)"
        " VALUES ('su1', 'u1', 'user', 'd', ?, 'ru1', 'fu1', ?, ?, ?, ?)",
        (_h("tok-u1"), EXPIRY, EXPIRY, EXPIRY, NOW_ISO),
    )
    conn.commit()
    client = _client(conn)

    # r1 is on_duty + armed with a pending stop: manual GPS stop is locked (409)
    locked = client.post(
        "/v1/rider/tracking/session",
        headers={"Authorization": "Bearer tok-r1"},
        json={"action": "stop"},
    )
    assert locked.status_code == 409

    # Live ping lands, then customer tracking exposes coords while dispatched
    ping = client.post(
        "/v1/rider/tracking/ping",
        headers={"Authorization": "Bearer tok-r1"},
        json={
            "seq": 1, "lat": 23.251, "lng": 77.411, "accuracy_m": 8.0,
            "heading_deg": 42.0, "device_ts": _dt.datetime.now(_dt.timezone.utc).isoformat(),
        },
    )
    assert ping.status_code == 200
    cust = _client(conn, "track").get("/v1/orders/o1/tracking", headers={"Authorization": "Bearer tok-u1"})
    assert cust.status_code == 200
    body = cust.json()
    assert body["lat"] == 23.251 and body["lng"] == 77.411
    assert body["is_active"] if "is_active" in body else body["freshness"] in ("live", "stale", "idle")

    # Snapshot carries a tracking_reason for riders without coords (r2 has none yet)
    adm = client.get("/v1/admin/tracking/live", headers={"Authorization": "Bearer tok-admin"}).json()
    r2 = next(r for r in adm["riders"] if r["rider_id"] == "r2")
    assert r2["tracking_reason"] in ("waiting_for_gps", "outside_shift_window", "no_active_stops")

    # Admin multi-shard ticket: burn=False verifies twice, burn=True only once
    minted = mint_ws_ticket({"id": "admin1", "role": "admin"}, ttl_s=60)
    ticket = minted["ticket"]
    assert verify_ws_ticket(ticket, expected_role="admin", burn=False) is not None
    assert verify_ws_ticket(ticket, expected_role="admin", burn=False) is not None
    assert verify_ws_ticket(ticket, expected_role="admin") is not None
    assert verify_ws_ticket(ticket, expected_role="admin") is None


def test_tracking_config_memo_invalidation_and_count():
    from app.core import memo as _memo
    from app.services.tracking_service import invalidate_tracking_config_cache

    _memo.set("tracking_config", {"tracking_enabled": "1"}, 30.0)
    assert _memo.get("tracking_config") is not None
    invalidate_tracking_config_cache()
    assert _memo.get("tracking_config") is None

    conn = _seed()
    pol = _client(conn).get("/v1/rider/tracking/policy", headers={"Authorization": "Bearer tok-r1"})
    assert pol.status_code == 200
    assert pol.json()["active_stop_count"] == 1
    assert pol.json()["active_stop_id"] == "s1"


def test_multistop_customer_ws_fanout_and_preserve_last_coords(monkeypatch):
    conn = _seed()
    conn.execute(
        "INSERT INTO users (id, phone, name, role, assigned_vendor_id, created_at) "
        "VALUES ('u2', '+919800000006', 'Customer Two', 'user', 'v1', ?)",
        (NOW_ISO,),
    )
    conn.execute(
        "INSERT INTO orders (id, user_id, address_id, items, n, e, water_bill, total, payment_mode, payment_status, state, window_start, idempotency_key, created_at) "
        "VALUES ('o2', 'u2', 'a1', '[]', 1, 0, 2800, 2800, 'cod', 'unpaid', 'dispatched', ?, 'k2', ?)",
        (NOW_ISO, NOW_ISO),
    )
    conn.execute(
        "INSERT INTO stops (id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, status, rider_id) "
        "VALUES ('s3', 'rt1', 'o2', 'u2', 2, 1, 0, 'pending', 'r1')",
    )
    conn.execute(
        "INSERT INTO sessions (id, user_id, role, device_fp, token_hash, refresh_hash, family_id, expires_at, refresh_expires_at, session_expires_at, created_at) VALUES "
        "('su1', 'u1', 'user', 'd', ?, 'ru1', 'fu1', ?, ?, ?, ?),"
        "('su2', 'u2', 'user', 'd', ?, 'ru2', 'fu2', ?, ?, ?, ?)",
        (_h("tok-u1"), EXPIRY, EXPIRY, EXPIRY, NOW_ISO, _h("tok-u2"), EXPIRY, EXPIRY, EXPIRY, NOW_ISO),
    )
    conn.commit()
    client = _client(conn)

    r1_ticket = client.post("/v1/rider/tracking/ws-ticket", headers={"Authorization": "Bearer tok-r1"}).json()["ticket"]
    o2_ticket = client.post("/v1/orders/o2/tracking/ws-ticket", headers={"Authorization": "Bearer tok-u2"}).json()["ticket"]
    v1_ticket = client.post("/v1/vendor/tracking/ws-ticket", headers={"Authorization": "Bearer tok-v1"}).json()["ticket"]

    with client.websocket_connect(f"/v1/orders/o2/tracking/ws?ticket={o2_ticket}") as ws_o2, \
         client.websocket_connect(f"/v1/vendor/tracking/ws?ticket={v1_ticket}") as ws_v1, \
         client.websocket_connect(f"/v1/rider/tracking/ws?ticket={r1_ticket}") as ws_r1:
        assert json.loads(ws_o2.receive_text())["type"] == "order_snapshot"
        assert json.loads(ws_v1.receive_text())["type"] == "snapshot"
        assert json.loads(ws_r1.receive_text())["type"] == "connected"

        # Stop #2 customer WS should receive live order_location even when rider omits active_order_ids
        ws_r1.send_text(json.dumps({
            "seq": 12,
            "session_id": "sess-A",
            "lat": 23.257,
            "lng": 77.417,
            "heading_deg": 90.0,
            "device_ts": _dt.datetime.now(_dt.timezone.utc).isoformat(),
        }))
        assert json.loads(ws_r1.receive_text())["status"] == "accepted"
        o2_msg = json.loads(ws_o2.receive_text())
        assert o2_msg["type"] == "order_location"
        assert o2_msg["order_id"] == "o2"
        assert o2_msg["lat"] == 23.257

        # JSON heartbeat {"type":"ping"} works on vendor & customer sockets too
        ws_v1.send_text('{"type":"ping"}')
        # First frame on ws_v1 might be rider_location from above, drain until pong
        frames = [json.loads(ws_v1.receive_text()), json.loads(ws_v1.receive_text())]
        assert any(f.get("type") == "pong" for f in frames)

    # Complete all stops so rider can go off_duty / pause, verify last real coords NOT wiped to 0,0
    conn.execute("UPDATE stops SET status = 'done' WHERE rider_id = 'r1'")
    conn.commit()
    stop_res = client.post(
        "/v1/rider/tracking/session",
        headers={"Authorization": "Bearer tok-r1"},
        json={"action": "stop"},
    )
    assert stop_res.status_code == 200
    row = conn.execute("SELECT lat, lng, tracking_state FROM rider_live_status WHERE rider_id = 'r1'").fetchone()
    assert row is not None
    assert float(row["lat"]) == 23.257 and float(row["lng"]) == 77.417
    assert row["tracking_state"] == "ended"

    # Session reset in D1 updates last_seq cleanly to lower seq under new session_id
    conn.execute("UPDATE stops SET status = 'pending' WHERE id = 's1'")
    conn.execute("UPDATE rider_profile SET tracking_armed = 1 WHERE user_id = 'r1'")
    conn.commit()
    monkeypatch.setenv("WS_TICKET_SECRET", "strong-custom-secret")
    from app.services.tracking_service import mint_ws_ticket, verify_ws_ticket

    tk = mint_ws_ticket({"id": "v1", "role": "vendor"})["ticket"]
    assert verify_ws_ticket(tk, expected_role="vendor") is not None


def test_osrm_route_parse_swaps_lng_lat():
    from app.services.tracking_service import TrackingService

    data = {
        "code": "Ok",
        "routes": [
            {
                "geometry": {"coordinates": [[77.41, 23.25], [77.42, 23.26]]},
                "legs": [{"distance": 1500.0, "duration": 300.0}],
                "distance": 1500.0,
                "duration": 300.0,
            }
        ],
    }
    geometry, legs, total_m, total_s = TrackingService._parse_osrm_route(data)
    assert geometry == [[23.25, 77.41], [23.26, 77.42]]  # [lat, lng] for flutter_map
    assert legs == [(1500.0, 300.0)]
    assert (total_m, total_s) == (1500.0, 300.0)


def test_trip_rest_order_maps_waypoint_index():
    from app.services.tracking_service import TrackingService

    # Input coords: 0=start(locked), 1=A, 2=B, 3=C. Visit order: start, C, A, B.
    data = {
        "waypoints": [
            {"waypoint_index": 0},
            {"waypoint_index": 2},
            {"waypoint_index": 3},
            {"waypoint_index": 1},
        ]
    }
    assert TrackingService._trip_rest_order(data, ["A", "B", "C"]) == ["C", "A", "B"]
    # Degenerate payload keeps input order.
    assert TrackingService._trip_rest_order({}, ["A", "B"]) == ["A", "B"]


def test_public_customer_tracking_strips_internal_ids():
    from app.api.v1.tracking import _public_customer_tracking

    out = _public_customer_tracking({"vendor_id": "v1", "shard_id": 1, "lat": 23.25, "state": "dispatched"})
    assert out == {"lat": 23.25, "state": "dispatched"}


def test_ws_ticket_fails_closed_in_prod_when_secret_missing(monkeypatch):
    from app.services.tracking_service import (
        WsSecretNotConfiguredError,
        mint_ws_ticket,
        verify_ws_ticket,
    )

    monkeypatch.setenv("APP_ENV", "prod")
    monkeypatch.delenv("WS_TICKET_SECRET", raising=False)
    monkeypatch.delenv("API_SECRET", raising=False)
    monkeypatch.setenv("FIREBASE_PROJECT_ID", "water-delivery-system-26")

    with pytest.raises(WsSecretNotConfiguredError) as exc:
        mint_ws_ticket({"id": "admin1", "role": "admin"})
    assert exc.value.status_code == 503
    assert verify_ws_ticket("eyJ0IjoiMSJ9.deadbeef", expected_role="admin") is None


def test_on_duty_rider_eligible_between_deliveries_without_stops():
    conn = _seed()
    conn.execute("UPDATE stops SET status = 'done' WHERE rider_id = 'r1'")
    conn.execute("DELETE FROM rider_profile WHERE user_id = 'r1'")
    conn.commit()
    client = _client(conn)

    pol = client.get("/v1/rider/tracking/policy", headers={"Authorization": "Bearer tok-r1"})
    assert pol.status_code == 200
    assert pol.json()["eligible"] is True

    ping = client.post(
        "/v1/rider/tracking/ping",
        headers={"Authorization": "Bearer tok-r1"},
        json={
            "seq": 1,
            "lat": 23.2599,
            "lng": 77.4126,
            "accuracy_m": 10.0,
            "device_ts": _dt.datetime.now(_dt.timezone.utc).isoformat(),
        },
    )
    assert ping.status_code == 200
    adm = client.get("/v1/admin/tracking/live", headers={"Authorization": "Bearer tok-admin"}).json()
    r1 = next(r for r in adm["riders"] if r["rider_id"] == "r1")
    assert r1["has_location"] is True
    assert r1["freshness"] == "live"
