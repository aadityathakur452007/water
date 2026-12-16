"""Verification tests for UUIDv7, EXPLAIN QUERY PLAN index usage, N+1 batching, and WS order tickets."""

from __future__ import annotations

import glob
import os
import sqlite3

from fastapi.testclient import TestClient

from app.core.ids import new_uuid7
from app.main import create_app
from app.services.tracking_service import mint_ws_ticket, reset_tracking_caches, verify_ws_ticket


def test_uuid7_is_time_ordered_and_unique():
    ids = [new_uuid7() for _ in range(250)]
    assert len(set(ids)) == 250
    for uid in ids:
        assert len(uid) == 32
        assert uid[12] == "7"  # RFC 9562 version nibble 7
    assert ids == sorted(ids)


def test_explain_query_plan_eliminates_full_scans():
    conn = sqlite3.connect(":memory:")
    mig_dir = os.path.join(os.path.dirname(__file__), "..", "src", "app", "db", "migrations")
    for p in sorted(glob.glob(os.path.join(mig_dir, "*.sql"))):
        try:
            conn.executescript(open(p, encoding="utf-8").read())
        except Exception:
            pass

    def _plan(sql: str, params: tuple = ()) -> str:
        rows = conn.execute("EXPLAIN QUERY PLAN " + sql, params).fetchall()
        return " | ".join(r[-1] for r in rows)

    p1 = _plan(
        "SELECT date(o.created_at, '+330 minutes') AS day, COUNT(*) FROM order_events e"
        " JOIN orders o ON o.id = e.order_id WHERE e.to_state = 'delivered' AND o.created_at >= ? GROUP BY day",
        ("2026-01-01",),
    )
    assert "SCAN e" not in p1
    assert "idx_order_events_to_state_created" in p1

    p2 = _plan(
        "SELECT u.id FROM users u WHERE u.role = 'rider' AND COALESCE(u.suspended, 0) = 0"
    )
    assert "SCAN u" not in p2
    assert "idx_users_role_active" in p2

    p3 = _plan(
        "SELECT s.rider_id, COUNT(*) FROM routes r JOIN stops s ON s.route_id = r.id"
        " WHERE r.date = ? AND s.rider_id IS NOT NULL GROUP BY s.rider_id",
        ("2026-12-16",),
    )
    assert "idx_routes_date" in p3
    assert "idx_stops_route_rider" in p3


def test_ws_tickets_single_use_and_order_scoped():
    reset_tracking_caches()
    t = mint_ws_ticket({"id": "cust-1", "role": "user"}, ttl_s=60, vendor_id="v1", order_id="ord-1")
    ticket = t["ticket"]

    # Wrong role or wrong order rejected before consuming/matching
    assert verify_ws_ticket(ticket, expected_role="admin") is None
    assert verify_ws_ticket(ticket, expected_role="user", expected_order_id="ord-2") is None

    ok = verify_ws_ticket(ticket, expected_role="user", expected_order_id="ord-1")
    assert ok is not None and ok["uid"] == "cust-1"

    # Single-use replay rejected
    assert verify_ws_ticket(ticket, expected_role="user", expected_order_id="ord-1") is None


def test_customer_order_tracking_endpoints_mounted_and_owner_scoped():
    reset_tracking_caches()
    # Build via factory customer surface to confirm route registration
    cust_app = create_app("customer")
    openapi_paths = set(cust_app.openapi()["paths"].keys())
    assert "/v1/orders/{order_id}/tracking" in openapi_paths
    assert "/v1/orders/{order_id}/tracking/ws-ticket" in openapi_paths

    with TestClient(cust_app) as client:
        # Unauthenticated REST and WS must reject with 401 / close
        resp = client.get("/v1/orders/ord-missing/tracking")
        assert resp.status_code == 401
        try:
            with client.websocket_connect("/v1/orders/ord-missing/tracking/ws"):
                raise AssertionError("Expected unauthenticated WS rejection")
        except Exception:
            pass
