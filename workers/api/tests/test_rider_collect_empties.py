"""Tests for standalone rider empty-jar collection (POST /v1/rider/customers/{id}/collect-empties)."""

from __future__ import annotations

import datetime as _dt
import sys
from pathlib import Path

from starlette.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api.auth_deps import get_current_user  # noqa: E402
from app.api.deps import get_db_conn  # noqa: E402
from app.api.v1 import rider as rider_mod  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.main import create_app  # noqa: E402


def _setup_fixture():
    reset_schema_cache()
    raw = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        if p.name in ("009_demo.sql", "011_port.sql"):
            continue
        raw.executescript(p.read_text(encoding="utf-8"))

    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    raw.executemany(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, password_hash, is_offline_customer, created_at)"
        " VALUES (?, ?, ?, ?, ?, 'hash', 0, ?)",
        [
            ("v1", "+919900000010", "Vendor 1", "vendor", None, now),
            ("v2", "+919900000020", "Vendor 2", "vendor", None, now),
            ("r1", "+919900000011", "Rider 1", "rider", "v1", now),
            ("u1", "+919900000013", "Customer 1", "user", "v1", now),
            ("u2", "+919900000014", "Customer 2", "user", "v2", now),
        ],
    )
    raw.executemany(
        "INSERT INTO vendor_profile(user_id, active, on_duty, in_hand, vendor_buy_paise, customer_sell_paise)"
        " VALUES (?, 1, 1, 0, 2300, 3000)",
        [("v1",), ("v2",)],
    )
    raw.execute("INSERT INTO rider_profile(user_id, duty_status) VALUES ('r1', 'on_duty')")
    raw.executemany(
        "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues, advance_paise)"
        " VALUES (?, ?, 0, 0, 0, 0)",
        [("u1", 3), ("u2", 2)],
    )
    raw.commit()

    app = create_app()
    conn = AsyncSqliteConn(raw)
    rider_actor = {"id": "r1", "role": "rider", "assigned_vendor_id": "v1"}

    async def _db():
        yield conn

    app.dependency_overrides[get_db_conn] = _db
    app.dependency_overrides[get_current_user] = lambda: rider_actor
    app.dependency_overrides[rider_mod._rider] = lambda: rider_actor
    return raw, TestClient(app)


def test_rider_collect_empties_decrements_held_and_replays_idempotently() -> None:
    raw, client = _setup_fixture()
    try:
        r1 = client.post(
            "/v1/rider/customers/u1/collect-empties",
            json={"empties_collected": 2, "damaged_empties": 1, "caps_missing": 1},
            headers={"Idempotency-Key": "collect-1"},
        )
        assert r1.status_code == 200, r1.text
        data = r1.json()
        assert data["held"] == 1
        assert data["dues"] == 65000 + 300
        assert data["replay"] is False

        # Replay with same idempotency key does not double-decrement or double-charge
        r_dup = client.post(
            "/v1/rider/customers/u1/collect-empties",
            json={"empties_collected": 2, "damaged_empties": 1, "caps_missing": 1},
            headers={"Idempotency-Key": "collect-1"},
        )
        assert r_dup.status_code == 200, r_dup.text
        assert r_dup.json()["replay"] is True

        led = raw.execute("SELECT held, dues FROM ledger WHERE customer_id = 'u1'").fetchone()
        assert int(led["held"]) == 1
        assert int(led["dues"]) == 65300

        # Cannot collect more than remaining held (1)
        r_over = client.post(
            "/v1/rider/customers/u1/collect-empties",
            json={"empties_collected": 2},
        )
        assert r_over.status_code == 400

        # Cross-vendor customer is rejected
        r_cross = client.post(
            "/v1/rider/customers/u2/collect-empties",
            json={"empties_collected": 1},
        )
        assert r_cross.status_code == 404
    finally:
        client.close()
        raw.close()
