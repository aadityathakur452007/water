"""Tests for Task 6a (WS-F1): POST /v1/rider/sync offline outbox & ownership/idempotency parity."""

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


def _setup_sync_fixture():
    reset_schema_cache()
    raw = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        if p.name in ("009_demo.sql", "011_port.sql"):
            continue
        raw.executescript(p.read_text(encoding="utf-8"))

    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    today = ist_today_iso()
    exp = (_dt.datetime.now(_dt.timezone.utc) + _dt.timedelta(hours=4)).isoformat()

    raw.executemany(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, password_hash, is_offline_customer, created_at)"
        " VALUES (?, ?, ?, ?, ?, 'hash', 0, ?)",
        [
            ("v1", "+919900000010", "Vendor 1", "vendor", None, now),
            ("v2", "+919900000020", "Vendor 2", "vendor", None, now),
            ("r1", "+919900000011", "Rider 1", "rider", "v1", now),
            ("r2", "+919900000012", "Rider 2", "rider", "v1", now),
            ("u1", "+919900000013", "Customer 1", "user", "v1", now),
            ("u2", "+919900000014", "Customer 2", "user", "v2", now),
        ],
    )
    raw.executemany(
        "INSERT INTO vendor_profile(user_id, active, on_duty, in_hand, vendor_buy_paise, customer_sell_paise)"
        " VALUES (?, 1, 1, 0, 2300, 3000)",
        [("v1",), ("v2",)],
    )
    raw.executemany(
        "INSERT INTO rider_profile(user_id, duty_status) VALUES (?, 'on_duty')",
        [("r1",), ("r2",)],
    )
    raw.executemany(
        "INSERT INTO addresses(id, user_id, type, label, formatted, pincode, serviceable, created_at)"
        " VALUES (?, ?, 'home', 'Home', 'B-12 Bhopal', '462011', 1, ?)",
        [("a1", "u1", now), ("a2", "u2", now)],
    )
    raw.executemany(
        "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues, advance_paise)"
        " VALUES (?, ?, 0, 0, 0, 0)",
        [("u1", 3), ("u2", 2)],
    )
    raw.executemany(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge,"
        " total, payment_mode, payment_status, state, window_start, window_end, idempotency_key,"
        " platform_margin_paise, vendor_buy_paise, created_at)"
        " VALUES (?, ?, ?, ?, 2, 0, 0, 6000, 0, 0, 6000, 'cod', 'unpaid', 'dispatched', ?, ?, ?, 1400, 4600, ?)",
        [
            ("ord-1", "u1", "a1", json.dumps([{"sku": "container", "qty": 2}]), f"{today}T08:00:00+05:30", f"{today}T10:00:00+05:30", "k1", now),
            ("ord-2", "u1", "a1", json.dumps([{"sku": "container", "qty": 2}]), f"{today}T08:00:00+05:30", f"{today}T10:00:00+05:30", "k2", now),
            ("ord-other", "u2", "a2", json.dumps([{"sku": "container", "qty": 2}]), f"{today}T08:00:00+05:30", f"{today}T10:00:00+05:30", "k3", now),
        ],
    )
    raw.executemany(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES (?, ?, ?, 'z1', 'active')",
        [("rt-v1", today, "v1"), ("rt-v2", today, "v2")],
    )
    raw.executemany(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp,"
        " version, status, rider_id, pod_otp, pod_otp_expires_at, pod_attempts)"
        " VALUES (?, ?, ?, ?, ?, 2, 2, 1, 'pending', ?, ?, ?, 0)",
        [
            ("stop-own", "rt-v1", "ord-1", "u1", 1, None, "1234", exp),
            ("stop-r2", "rt-v1", "ord-2", "u1", 2, "r2", "5678", exp),
            ("stop-v2", "rt-v2", "ord-other", "u2", 1, None, "9999", exp),
        ],
    )
    raw.commit()

    app = create_app()
    ac = AsyncSqliteConn(raw)
    rider_user = {
        "id": "r1",
        "sub": "r1",
        "role": "rider",
        "name": "Rider 1",
        "phone": "+919900000011",
        "suspended": 0,
        "deleted_at": None,
        "deletion_purge_after": None,
    }
    app.dependency_overrides[get_db_conn] = lambda: ac
    app.dependency_overrides[get_current_user] = lambda: rider_user
    app.dependency_overrides[rider_mod._rider] = lambda: rider_user
    return TestClient(app), raw


def test_rider_sync_batch_applies_pod_damage_caps_and_isolates_foreign_stops():
    client, raw = _setup_sync_fixture()
    try:
        res = client.post(
            "/v1/rider/sync",
            json={
                "items": [
                    {
                        "stop_id": "stop-own",
                        "pod": True,
                        "delivery_otp": "1234",
                        "empties_count": 3,
                        "damaged_empties": 1,
                        "caps_missing": 1,
                        "empty_condition": "cracked",
                        "seal_ok": True,
                        "fulls_given": 2,
                        "cash": 6000,
                        "idempotency_key": "idem-stop-own-1",
                    },
                    {
                        "stop_id": "stop-r2",
                        "pod": True,
                        "delivery_otp": "5678",
                        "empties_count": 1,
                        "fulls_given": 2,
                        "cash": 0,
                        "idempotency_key": "idem-stop-r2",
                    },
                    {
                        "stop_id": "stop-v2",
                        "pod": True,
                        "delivery_otp": "9999",
                        "empties_count": 1,
                        "fulls_given": 2,
                        "cash": 0,
                        "idempotency_key": "idem-stop-v2",
                    },
                ]
            },
        )
        assert res.status_code == 200, res.text
        body = res.json()
        assert body["applied"] == ["stop-own"]
        assert body["replayed"] == []
        rejected_by_id = {r["stop_id"]: r["code"] for r in body["rejected"]}
        assert rejected_by_id == {"stop-r2": "NOT_FOUND", "stop-v2": "NOT_FOUND"}

        stop_row = raw.execute(
            "SELECT status, rider_id FROM stops WHERE id = 'stop-own'"
        ).fetchone()
        assert stop_row["status"] == "done"
        assert stop_row["rider_id"] == "r1"

        # 1 damaged jar (₹650 = 65000p) + 1 missing cap (₹3 = 300p) = 65300p dues
        led = raw.execute("SELECT held, dues FROM ledger WHERE customer_id = 'u1'").fetchone()
        assert led["dues"] == 65300
    finally:
        raw.close()


def test_rider_sync_replays_live_timeout_with_same_idempotency_key():
    client, raw = _setup_sync_fixture()
    try:
        # Simulate live /complete succeeding on server before client hit network timeout
        live_res = client.post(
            "/v1/rider/stops/stop-own/complete",
            json={
                "delivery_otp": "1234",
                "empties_count": 2,
                "cash": 6000,
                "fulls_given": 2,
                "damaged_empties": 0,
                "caps_missing": 0,
                "seal_ok": True,
                "idempotency_key": "idem-timeout-replay",
            },
        )
        assert live_res.status_code == 200, live_res.text

        # Now client flushes the queued PoD with the exact same idempotency_key via /sync
        sync_res = client.post(
            "/v1/rider/sync",
            json={
                "items": [
                    {
                        "stop_id": "stop-own",
                        "pod": True,
                        "delivery_otp": "1234",
                        "empties_count": 2,
                        "cash": 6000,
                        "fulls_given": 2,
                        "damaged_empties": 0,
                        "caps_missing": 0,
                        "seal_ok": True,
                        "idempotency_key": "idem-timeout-replay",
                    }
                ]
            },
        )
        assert sync_res.status_code == 200, sync_res.text
        body = sync_res.json()
        assert body["applied"] == []
        assert body["replayed"] == ["stop-own"]
        assert body["rejected"] == []
    finally:
        raw.close()


def test_rider_sync_requires_on_duty():
    client, raw = _setup_sync_fixture()
    try:
        raw.execute("UPDATE rider_profile SET duty_status = 'off_duty' WHERE user_id = 'r1'")
        raw.commit()
        res = client.post("/v1/rider/sync", json={"items": []})
        assert res.status_code == 400
    finally:
        raw.close()
