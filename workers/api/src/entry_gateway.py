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
# ADR-293 per-surface ceilings (per IP per window): auth is brute-force
# sensitive, tracking pings are legitimately chatty, everything else default.
_AUTH_MAX_PER_IP = 60
_TRACKING_MAX_PER_IP = 900
_MAX_BODY_BYTES = 2 * 1024 * 1024
_edge_hits: dict[str, list[float]] = {}


def _seg(path: str, prefix: str) -> bool:
    """Segment-aware prefix match: /v1/admin and /v1/admin/... match,
    /v1/administrator does not (ADR-294)."""
    return path == prefix or path.startswith(prefix + "/")


def route_binding_for_path(path: str) -> str:
    """Deterministic traffic steering from request path to role Worker binding."""
    if (
        path.startswith("/v1/admin/tracking/")
        or path.startswith("/v1/vendor/tracking/")
        or path.startswith("/v1/rider/tracking/")
        or (path.startswith("/v1/orders/") and (path.endswith("/tracking") or "/tracking/" in path))
    ):
        return "WATER_TRACK"
    if _seg(path, "/v1/admin") or _seg(path, "/v1/auth/admin") or _seg(path, "/v1/refunds"):
        return "WATER_ADMIN"
    if _seg(path, "/v1/vendor") or _seg(path, "/v1/auth/vendor"):
        return "WATER_VENDOR"
    if _seg(path, "/v1/rider") or _seg(path, "/v1/auth/rider"):
        return "WATER_RIDER"
    return "WATER_USER"


def _limit_for_path(path: str) -> int:
    if path.startswith("/v1/auth/"):
        return _AUTH_MAX_PER_IP
    if path.startswith("/v1/rider/tracking/ping") or path.startswith("/v1/vendor/tracking/"):
        return _TRACKING_MAX_PER_IP
    return _EDGE_MAX_PER_IP


def _allow_ip(ip: str, path: str = "") -> bool:
    now = time.monotonic()
    bucket = f"{ip}|{_limit_for_path(path)}"
    hits = [t for t in _edge_hits.get(bucket, []) if now - t < _EDGE_WINDOW_S]
    if len(hits) >= _limit_for_path(path):
        return False
    hits.append(now)
    if len(_edge_hits) > 4096:
        _edge_hits.clear()
    _edge_hits[bucket] = hits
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
        length = request.headers.get("content-length") or ""
        if length.isdigit() and int(length) > _MAX_BODY_BYTES:
            return Response(
                json.dumps({"error": {"code": "PAYLOAD_TOO_LARGE", "message": "Request body too large."}}),
                status=413,
                headers={"content-type": "application/json"},
            )
        if not _allow_ip(ip, path):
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
