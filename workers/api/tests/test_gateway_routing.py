"""ADR-294: gateway path->worker routing + per-surface limits.

The gateway never authenticates; it only steers by path. Authorization is
enforced server-side in each role worker (a user token on an admin route
still gets 401/403 there). These tests pin the steering so an admin path
can never land on the user worker (or vice versa) by accident.
"""

from __future__ import annotations

import sys
import types


def _load_gateway():
    # entry_gateway imports the Cloudflare-only `workers` module; stub it.
    stub = types.ModuleType("workers")

    class _E:
        pass

    stub.WorkerEntrypoint = _E  # type: ignore[attr-defined]
    stub.Response = object  # type: ignore[attr-defined]
    sys.modules.setdefault("workers", stub)
    import entry_gateway

    return entry_gateway


gw = _load_gateway()


def test_admin_paths_route_to_admin_worker_only():
    for p in ("/v1/admin/users", "/v1/admin/vendors/v1/detail", "/v1/auth/admin/login", "/v1/refunds"):
        assert gw.route_binding_for_path(p) == "WATER_ADMIN", p


def test_vendor_and_rider_paths_route_to_their_workers():
    assert gw.route_binding_for_path("/v1/vendor/customers") == "WATER_VENDOR"
    assert gw.route_binding_for_path("/v1/auth/vendor/login") == "WATER_VENDOR"
    assert gw.route_binding_for_path("/v1/rider/routes/today") == "WATER_RIDER"
    assert gw.route_binding_for_path("/v1/auth/rider/login") == "WATER_RIDER"


def test_tracking_paths_route_to_track_worker():
    for p in (
        "/v1/admin/tracking/live",
        "/v1/vendor/tracking/live",
        "/v1/rider/tracking/ws",
        "/v1/rider/tracking/ping",
        "/v1/orders/abc/tracking",
        "/v1/orders/abc/tracking/ws-ticket",
    ):
        assert gw.route_binding_for_path(p) == "WATER_TRACK", p


def test_customer_paths_route_to_user_worker():
    for p in ("/v1/orders", "/v1/catalog", "/v1/auth/login", "/v1/auth/register", "/v1/subscriptions", "/v1/wallet"):
        assert gw.route_binding_for_path(p) == "WATER_USER", p


def test_admin_lookalike_prefixes_do_not_escape():
    # Path steering alone never grants access: even if a lookalike path
    # lands on the user worker, admin data requires an admin session there.
    assert gw.route_binding_for_path("/v1/administrator") == "WATER_USER"
    assert gw.route_binding_for_path("/v1/vendorx") == "WATER_USER"


def test_per_surface_limits():
    assert gw._limit_for_path("/v1/auth/admin/login") == gw._AUTH_MAX_PER_IP
    assert gw._limit_for_path("/v1/auth/login") == gw._AUTH_MAX_PER_IP
    assert gw._limit_for_path("/v1/rider/tracking/ping") == gw._TRACKING_MAX_PER_IP
    assert gw._limit_for_path("/v1/vendor/tracking/live") == gw._TRACKING_MAX_PER_IP
    assert gw._limit_for_path("/v1/orders") == gw._EDGE_MAX_PER_IP
    assert gw._AUTH_MAX_PER_IP < gw._EDGE_MAX_PER_IP < gw._TRACKING_MAX_PER_IP
