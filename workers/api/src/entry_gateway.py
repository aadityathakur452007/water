"""Cloudflare Workers Edge Gateway & Free-Plan Load Router (`water-gateway`).

Routes incoming API & WebSocket traffic across role-isolated Workers via
zero-latency Service Bindings (WATER_USER, WATER_VENDOR, WATER_RIDER,
WATER_ADMIN, WATER_TRACK), applies edge rate limiting, and provides a
lightweight health/topology endpoint without requiring paid Load Balancers.
"""

from __future__ import annotations

import json
import time
from urllib.parse import urlparse

from workers import Response, WorkerEntrypoint

_EDGE_WINDOW_S = 60.0
_EDGE_MAX_PER_IP = 300
_edge_hits: dict[str, list[float]] = {}


def route_binding_for_path(path: str) -> str:
    """Deterministic traffic steering from request path to role Worker binding."""
    if (
        path.startswith("/v1/admin/tracking/")
        or path.startswith("/v1/vendor/tracking/")
        or path.startswith("/v1/rider/tracking/")
        or (path.startswith("/v1/orders/") and (path.endswith("/tracking") or "/tracking/" in path))
    ):
        return "WATER_TRACK"
    if path.startswith("/v1/admin") or path.startswith("/v1/auth/admin") or path.startswith("/v1/refunds"):
        return "WATER_ADMIN"
    if path.startswith("/v1/vendor") or path.startswith("/v1/auth/vendor"):
        return "WATER_VENDOR"
    if path.startswith("/v1/rider") or path.startswith("/v1/auth/rider"):
        return "WATER_RIDER"
    return "WATER_USER"


def _allow_ip(ip: str) -> bool:
    now = time.monotonic()
    hits = [t for t in _edge_hits.get(ip, []) if now - t < _EDGE_WINDOW_S]
    if len(hits) >= _EDGE_MAX_PER_IP:
        return False
    hits.append(now)
    if len(_edge_hits) > 4096:
        _edge_hits.clear()
    _edge_hits[ip] = hits
    return True


class Default(WorkerEntrypoint):
    async def fetch(self, request):
        path = urlparse(str(request.url)).path
        if path == "/gateway/health":
            return Response(
                json.dumps({
                    "ok": True,
                    "gateway": "water-gateway",
                    "routes": ["WATER_USER", "WATER_VENDOR", "WATER_RIDER", "WATER_ADMIN", "WATER_TRACK"],
                }),
                status=200,
                headers={"content-type": "application/json"},
            )

        ip = request.headers.get("cf-connecting-ip") or "unknown"
        if not _allow_ip(ip):
            return Response(
                json.dumps({"error": {"code": "RATE_LIMITED", "message": "Edge rate limit exceeded."}}),
                status=429,
                headers={"content-type": "application/json", "Retry-After": "15"},
            )

        binding_name = route_binding_for_path(path)
        binding = getattr(self.env, binding_name, None)
        if binding is None:
            # Graceful fallback to WATER_OPS when split vendor/rider workers are absent
            if binding_name in ("WATER_VENDOR", "WATER_RIDER"):
                binding = getattr(self.env, "WATER_OPS", None)
        if binding is None:
            return Response(
                json.dumps({"error": {"code": "SERVICE_UNAVAILABLE", "message": f"Upstream {binding_name} unbound."}}),
                status=503,
                headers={"content-type": "application/json"},
            )
        return await binding.fetch(request)
