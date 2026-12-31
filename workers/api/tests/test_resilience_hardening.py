"""Tests for 067 hardening: field-level extra=forbid, request deadlines,
selective RYW fences, and optimistic version locking on orders & subscriptions.
"""

from __future__ import annotations

import asyncio
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api.deps import get_db_conn, get_settings  # noqa: E402
from app.api.middleware import RequestDeadlineMiddleware  # noqa: E402
from app.core.errors import StaleConflictError, register_exception_handlers  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.main import create_app  # noqa: E402
from app.migrate import migrate  # noqa: E402
from app.repositories.ledger_repo import LedgerRepo  # noqa: E402
from app.repositories.order_repo import OrderRepo  # noqa: E402
from app.services import pricing  # noqa: E402
from app.services.order_service import OrderService  # noqa: E402
from app.services.subscription_service import SubscriptionService  # noqa: E402


def _migrated_conn(tmp_path: Path):
    db_file = tmp_path / "resilience.db"
    migrate(str(db_file))
    raw = get_connection(str(db_file))
    return raw, AsyncSqliteConn(raw)


def _seed_user_and_address(raw, uid: str = "u-ver-1", addr_id: str = "addr-ver-1") -> None:
    now = datetime.now(timezone.utc).isoformat()
    raw.execute(
        "INSERT OR IGNORE INTO users(id, phone, name, role, created_at) VALUES (?, ?, ?, 'user', ?)",
        (uid, "9876543210", "Test User", now),
    )
    raw.execute(
        "INSERT OR IGNORE INTO addresses(id, user_id, type, lat, lng, formatted, pincode, created_at)"
        " VALUES (?, ?, 'home', 23.2599, 77.4126, '10 Lake Road', '462001', ?)",
        (addr_id, uid, now),
    )
    raw.commit()


def test_extra_fields_rejected_on_write_dtos(tmp_path: Path):
    app = create_app("all")
    raw, aconn = _migrated_conn(tmp_path)
    _seed_user_and_address(raw)
    from app.api.auth_deps import get_current_user, require_active_user

    async def _db():
        yield aconn

    fake_user = {"id": "u-ver-1", "role": "user", "suspended": 0, "household_role": "head", "entity_user_id": "u-ver-1"}
    app.dependency_overrides[get_db_conn] = _db
    app.dependency_overrides[get_current_user] = lambda: fake_user
    app.dependency_overrides[require_active_user] = lambda: fake_user
    c = TestClient(app)

    # Attempt privilege-escalation field injection on /v1/auth/me
    r_me = c.patch("/v1/auth/me", json={"name": "Safe Name", "role": "admin", "admin_role": "super_admin"})
    assert r_me.status_code == 400
    assert r_me.json()["error"]["code"] == "VALIDATION"

    # Attempt extra field injection on /v1/quotes
    r_quote = c.post(
        "/v1/quotes",
        json={
            "items": [{"sku": "container", "qty": 1}],
            "e": 0,
            "address_id": "addr-ver-1",
            "window_start": "2026-12-31T08:00:00+00:00",
            "price_paise": 0,
        },
    )
    assert r_quote.status_code == 400
    assert r_quote.json()["error"]["code"] == "VALIDATION"


def test_request_deadline_middleware_returns_504():
    app = FastAPI()
    app.add_middleware(RequestDeadlineMiddleware)
    register_exception_handlers(app)

    @app.get("/slow")
    async def slow():
        await asyncio.sleep(1.5)
        return {"ok": True}

    c = TestClient(app)
    r = c.get("/slow", headers={"X-Request-Deadline-Ms": "1000"})
    assert r.status_code == 504
    body = r.json()
    assert body["error"]["code"] == "REQUEST_DEADLINE_EXCEEDED"
    assert r.headers["X-Content-Type-Options"] == "nosniff"


@pytest.mark.asyncio
async def test_optimistic_version_on_order_reschedule_and_cancel(tmp_path: Path):
    raw, conn = _migrated_conn(tmp_path)
    _seed_user_and_address(raw)
    s = get_settings()
    rates = {"container": s.rate_container_paise, "deposit": s.deposit_per_jar_paise}
    svc = OrderService(OrderRepo(conn), LedgerRepo(conn), pricing, rates)
    window = (datetime.now(timezone.utc) + timedelta(days=1)).isoformat()
    q = pricing.compute_quote(
        [{"sku": "container", "qty": 1}],
        0,
        rates,
        address_id="addr-ver-1",
        window_start=window,
    )
    order = await svc.create(
        "u-ver-1",
        {
            "items": [{"sku": "container", "qty": 1}],
            "e": 0,
            "address_id": "addr-ver-1",
            "window_start": window,
            "quote_hash": q["quote_hash"],
            "quote_total": q["total"],
            "quote_rate_version": q["rate_version"],
            "quote_expires_at": (datetime.now(timezone.utc) + timedelta(minutes=15)).isoformat(),
            "payment_mode": "cod",
        },
        "idem-ver-order-1",
    )
    assert order["version"] == 1

    # Matching expected_version=1 advances version to 2
    next_win = (datetime.now(timezone.utc) + timedelta(days=2)).isoformat()
    updated = await svc.reschedule("u-ver-1", order["id"], next_win, expected_version=1)
    assert updated["version"] == 2

    # Stale expected_version=1 fails with 409 STALE_CONFLICT
    with pytest.raises(StaleConflictError):
        await svc.reschedule("u-ver-1", order["id"], next_win, expected_version=1)

    # Matching expected_version=2 cancels cleanly; stale cancel fails
    with pytest.raises(StaleConflictError):
        await svc.cancel("u-ver-1", order["id"], "changed mind", "idem-cancel-stale", expected_version=1)
    cancelled = await svc.cancel("u-ver-1", order["id"], "changed mind", "idem-cancel-ok", expected_version=2)
    assert cancelled["state"] == "cancelled"


@pytest.mark.asyncio
async def test_optimistic_version_on_subscription_schedule(tmp_path: Path):
    raw, conn = _migrated_conn(tmp_path)
    _seed_user_and_address(raw)
    svc = SubscriptionService(conn)
    sub = await svc.create(
        "u-ver-1",
        {"address_id": "addr-ver-1", "qty": 1, "schedule_type": "daily"},
        "idem-sub-ver-1",
    )
    assert sub["version"] == 1

    paused = await svc.pause("u-ver-1", sub["id"], "2026-12-31", "2027-01-03", expected_version=1)
    assert paused["version"] == 2

    with pytest.raises(StaleConflictError):
        await svc.resume(
            "u-ver-1",
            sub["id"],
            (datetime.now(timezone.utc) + timedelta(days=2)).isoformat(),
            expected_version=1,
        )

    resumed = await svc.resume(
        "u-ver-1",
        sub["id"],
        (datetime.now(timezone.utc) + timedelta(days=2)).isoformat(),
        expected_version=2,
    )
    assert resumed["version"] == 3
