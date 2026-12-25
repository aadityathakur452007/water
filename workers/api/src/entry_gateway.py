"""Cloudflare Workers Active-Passive Edge Gateway & Load Router (`water-gateway*`).

Routes incoming API & WebSocket traffic across role-isolated Workers via
zero-latency Service Bindings with per-binding health circuit breakers and
automatic active-passive failover across primary -> standby -> backup Workers.
"""

from __future__ import annotations

import json
import time
from urllib.parse import urlparse

from workers import Response, WorkerEntrypoint

_EDGE_WINDOW_S = 60.0
_EDGE_MAX_PER_IP = 300
_AUTH_MAX_PER_IP = 60
_TRACKING_MAX_PER_IP = 900
_MAX_BODY_BYTES = 2 * 1024 * 1024
_CIRCUIT_COOLDOWN_S = 20.0
_SAFE_RETRY_METHODS = frozenset({"GET", "HEAD", "OPTIONS"})
_RETRYABLE_STATUSES = frozenset({502, 503, 504})

_edge_hits: dict[str, list[float]] = {}
_circuit_until: dict[str, float] = {}


def _seg(path: str, prefix: str) -> bool:
    """Segment-aware prefix match: /v1/admin matches /v1/admin/..., not /v1/administrator."""
    return path == prefix or path.startswith(prefix + "/")


def route_chain_for_path(path: str) -> tuple[str, ...]:
    """Ordered active-passive upstream Service Binding chain for ``path``."""
    if (
        path.startswith("/v1/admin/tracking/")
        or path.startswith("/v1/vendor/tracking/")
        or path.startswith("/v1/rider/tracking/")
        or (path.startswith("/v1/orders/") and (path.endswith("/tracking") or "/tracking/" in path))
    ):
        return ("WATER_TRACK", "WATER_TRACK_STANDBY")
    if _seg(path, "/v1/admin") or _seg(path, "/v1/auth/admin") or _seg(path, "/v1/refunds"):
        return ("WATER_ADMIN", "WATER_ADMIN_STANDBY")
    if _seg(path, "/v1/vendor") or _seg(path, "/v1/auth/vendor"):
        return ("WATER_VENDOR", "WATER_VENDOR_STANDBY", "WATER_OPS")
    if _seg(path, "/v1/rider") or _seg(path, "/v1/auth/rider"):
        return ("WATER_RIDER", "WATER_RIDER_STANDBY", "WATER_OPS")
    return ("WATER_USER", "WATER_USER_STANDBY")


def route_binding_for_path(path: str) -> str:
    """Primary binding name for deterministic steering (back-compat API)."""
    return route_chain_for_path(path)[0]


def _is_circuit_open(binding_name: str, now: float | None = None) -> bool:
    ts = now if now is not None else time.monotonic()
    until = _circuit_until.get(binding_name, 0.0)
    if until > ts:
        return True
    if binding_name in _circuit_until:
        _circuit_until.pop(binding_name, None)
    return False


def _trip_circuit(binding_name: str, now: float | None = None) -> None:
    ts = now if now is not None else time.monotonic()
    _circuit_until[binding_name] = ts + _CIRCUIT_COOLDOWN_S


def _clear_circuit(binding_name: str) -> None:
    _circuit_until.pop(binding_name, None)


def reset_circuits() -> None:
    """Test hook to clear gateway circuit state."""
    _circuit_until.clear()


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


def _with_gateway_headers(
    response,
    *,
    gateway_name: str,
    upstream_name: str,
    failover_from: str | None = None,
):
    """Clone/append gateway telemetry headers cleanly onto Response."""
    try:
        headers = response.headers
        headers.set("X-Gateway-Worker", gateway_name)
        headers.set("X-Upstream-Binding", upstream_name)
        if failover_from:
            headers.set("X-Failover-From", failover_from)
        return response
    except Exception:
        return response


def _clone_request_for_attempt(request, has_more: bool):
    if not has_more:
        return request
    cloner = getattr(request, "clone", None)
    if callable(cloner):
        try:
            return cloner()
        except Exception:
            return request
    return request


class Default(WorkerEntrypoint):
    async def fetch(self, request):
        path = urlparse(str(request.url)).path
        gateway_name = str(getattr(self.env, "GATEWAY_NAME", None) or "water-gateway")
        if path == "/gateway/health":
            return Response(
                json.dumps({
                    "ok": True,
                    "gateway": gateway_name,
                    "failover": "active-passive",
                    "chains": {
                        "user": ["WATER_USER", "WATER_USER_STANDBY"],
                        "vendor": ["WATER_VENDOR", "WATER_VENDOR_STANDBY", "WATER_OPS"],
                        "rider": ["WATER_RIDER", "WATER_RIDER_STANDBY", "WATER_OPS"],
                        "admin": ["WATER_ADMIN", "WATER_ADMIN_STANDBY"],
                        "track": ["WATER_TRACK", "WATER_TRACK_STANDBY"],
                    },
                    "open_circuits": [
                        name for name in list(_circuit_until) if _is_circuit_open(name)
                    ],
                }),
                status=200,
                headers={"content-type": "application/json", "X-Gateway-Worker": gateway_name},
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

        chain = route_chain_for_path(path)
        bound = [(name, getattr(self.env, name, None)) for name in chain if getattr(self.env, name, None) is not None]
        if not bound:
            return Response(
                json.dumps({"error": {"code": "SERVICE_UNAVAILABLE", "message": f"Upstream {chain[0]} unbound."}}),
                status=503,
                headers={"content-type": "application/json", "X-Gateway-Worker": gateway_name},
            )

        now = time.monotonic()
        healthy = [(n, b) for n, b in bound if not _is_circuit_open(n, now)]
        tripped = [(n, b) for n, b in bound if _is_circuit_open(n, now)]
        ordered = healthy + tripped

        method = str(getattr(request, "method", "GET") or "GET").upper()
        has_idem = bool(request.headers.get("idempotency-key"))
        can_retry_status = (method in _SAFE_RETRY_METHODS) or has_idem

        last_resp = None
        failover_from: str | None = None
        for idx, (name, binding) in enumerate(ordered):
            has_more = idx < len(ordered) - 1
            req_for_attempt = _clone_request_for_attempt(request, has_more)
            try:
                resp = await binding.fetch(req_for_attempt)
                status = int(getattr(resp, "status", 200) or 200)
                if status in _RETRYABLE_STATUSES:
                    _trip_circuit(name)
                    if has_more and (can_retry_status or status == 503):
                        failover_from = failover_from or name
                        last_resp = resp
                        continue
                else:
                    _clear_circuit(name)
                return _with_gateway_headers(
                    resp,
                    gateway_name=gateway_name,
                    upstream_name=name,
                    failover_from=failover_from,
                )
            except Exception:
                _trip_circuit(name)
                failover_from = failover_from or name
                continue

        if last_resp is not None:
            return _with_gateway_headers(
                last_resp,
                gateway_name=gateway_name,
                upstream_name=ordered[-1][0],
                failover_from=failover_from,
            )
        return Response(
            json.dumps({"error": {"code": "UPSTREAM_UNAVAILABLE", "message": "All upstream workers failed health check."}}),
            status=503,
            headers={"content-type": "application/json", "Retry-After": "5", "X-Gateway-Worker": gateway_name},
        )
