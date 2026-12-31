"""Edge hardening (ssdlc Phase 6): security headers, CORS allowlist, body cap, anon throttle.

Contract §0 rate table: catalog/windows/serviceability 120/IP/min → 429 + Retry-After.
All rejections use the §0 error envelope {error: {code, message, details, trace_id}}.
"""

import asyncio
import threading
import time

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

import logging

from app.api.deps import get_settings
from app.core.errors import error_envelope, get_trace_id
from app.core.worker_env import env_get

log = logging.getLogger(__name__)

_THROTTLED_PATHS = frozenset({"/v1/catalog", "/v1/windows", "/v1/serviceability", "/v1/app-config", "/v1/quotes"})
_THROTTLE_WINDOW_S = 60
_THROTTLE_MAX_KEYS = 2048

_throttle_hits: dict[str, list[float]] = {}
_throttle_lock = threading.Lock()
# TODO(D1): D1-backed counters (multi-isolate). This dict is per-process:
# each Worker isolate counts on its own, so global limits are approximate
# for the anon throttle (same caveat as services.auth_service.RateLimiter).
# Phase 8 §8.4 narrowed the gap for AUTH paths (D1 truth in rate_counters);
# this anon edge throttle keeps the L1 shape — public catalog reads stay
# cheap and never pay a D1 read per request.


def _secure(response: JSONResponse) -> JSONResponse:
    response.headers["Strict-Transport-Security"] = "max-age=31536000; includeSubDomains"
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["X-Frame-Options"] = "DENY"
    response.headers["Referrer-Policy"] = "strict-origin-when-cross-origin"
    response.headers["Content-Security-Policy"] = "default-src 'self'"
    return response


async def security_headers_middleware(request: Request, call_next):
    return _secure(await call_next(request))


_DEADLINE_SKIP_PATHS = frozenset({"/health", "/ready"})
_KV_RYW_PREFIXES = ("/v1/admin/", "/v1/vendor/customers", "/v1/addresses")


class RequestDeadlineMiddleware:
    """Pure ASGI middleware bounding server CPU/D1 work with an explicit deadline.

    Implemented as pure ASGI (not BaseHTTPMiddleware) so ``asyncio.wait_for``
    never deadlocks Starlette's BaseHTTPMiddleware request-body stream pump.
    """

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope.get("type") != "http":
            await self.app(scope, receive, send)
            return

        path = (scope.get("path") or "/").rstrip("/") or "/"
        if path in _DEADLINE_SKIP_PATHS:
            await self.app(scope, receive, send)
            return

        headers = {
            k.decode("latin-1").lower(): v.decode("latin-1")
            for k, v in (scope.get("headers") or [])
        }
        default_ms = max(1_000, int(get_settings().request_deadline_ms))
        method = str(scope.get("method") or "GET").upper()
        raw_hint = headers.get("x-request-deadline-ms", "").strip()
        deadline_ms = default_ms
        if raw_hint.isdigit():
            hint = max(1_000, min(25_000, int(raw_hint)))
            deadline_ms = hint if method in ("GET", "HEAD") else max(25_000, default_ms)
        elif method not in ("GET", "HEAD", "OPTIONS"):
            deadline_ms = max(25_000, default_ms)

        response_started = False

        async def _send(message):
            nonlocal response_started
            if message.get("type") == "http.response.start":
                response_started = True
            await send(message)

        try:
            await asyncio.wait_for(
                self.app(scope, receive, _send),
                timeout=deadline_ms / 1000.0,
            )
        except asyncio.TimeoutError:
            log.warning("request_deadline_exceeded path=%s deadline_ms=%d", path, deadline_ms)
            if not response_started:
                from app.core.errors import safe_trace_id  # noqa: PLC0415

                trace_id = safe_trace_id(headers.get("x-trace-id"))
                resp = _secure(
                    JSONResponse(
                        status_code=504,
                        content=error_envelope(
                            "REQUEST_DEADLINE_EXCEEDED",
                            "Request timed out on server.",
                            {"deadline_ms": deadline_ms},
                            trace_id,
                        ),
                    )
                )
                resp.headers["X-Trace-Id"] = trace_id
                await resp(scope, receive, send)


def _too_large(request: Request, maximum: int) -> JSONResponse:
    trace_id = get_trace_id(request)
    return _secure(
        JSONResponse(
            status_code=413,
            content=error_envelope(
                "PAYLOAD_TOO_LARGE",
                "Request body too large.",
                {"max_bytes": maximum},
                trace_id,
            ),
        )
    )


async def body_cap_middleware(request: Request, call_next):
    if request.method in ("GET", "HEAD", "OPTIONS"):
        return await call_next(request)
    maximum = get_settings().body_max_bytes
    claimed = (request.headers.get("content-length") or "").strip()
    if claimed.isdigit() and int(claimed) > maximum:
        return _too_large(request, maximum)
    # Stream with early reject (ADR-355): never buffer more than maximum+1
    # bytes, even for chunked bodies with no/lying Content-Length. The old
    # `len(await request.body())` buffered the ENTIRE body before checking —
    # a memory-exhaustion vector on direct surface-worker hits.
    chunks: list[bytes] = []
    total = 0
    async for chunk in request.stream():
        total += len(chunk)
        if total > maximum:
            return _too_large(request, maximum)
        chunks.append(chunk)
    request._body = b"".join(chunks)  # Starlette cache: downstream body()/json() reuse
    return await call_next(request)


def _throttled(request: Request, retry_after_s: int) -> JSONResponse:
    trace_id = get_trace_id(request)
    response = JSONResponse(
        status_code=429,
        content=error_envelope(
            "RATE_LIMITED",
            "Too many requests.",
            {"retry_after_s": retry_after_s},
            trace_id,
        ),
    )
    response.headers["Retry-After"] = str(retry_after_s)
    return _secure(response)


def client_ip(request: Request) -> str:
    """Rate-key IP. Cloudflare overwrites CF-Connecting-IP on Workers; local
    and test runs fall back to the socket peer. Never logged."""
    cf = (request.headers.get("cf-connecting-ip") or "").strip()
    if cf:
        return cf[:45]
    host = request.client.host if request.client and request.client.host else ""
    return host or "unknown"


def _prune_throttle(now: float) -> None:
    """Drop expired keys, then the oldest insertions until under the cap."""
    stale = [k for k, hits in _throttle_hits.items()
             if not hits or hits[-1] <= now - _THROTTLE_WINDOW_S]
    for k in stale:
        _throttle_hits.pop(k, None)
    while len(_throttle_hits) > _THROTTLE_MAX_KEYS:
        _throttle_hits.pop(next(iter(_throttle_hits)), None)


def _throttle_limit() -> int:
    """Settings default, overridable per Worker env (staging benchmark)."""
    raw = env_get("THROTTLE_ANON_PER_MIN")
    if raw:
        try:
            return max(0, int(raw))
        except (TypeError, ValueError):
            pass
    return get_settings().throttle_anon_per_min


async def throttle_middleware(request: Request, call_next):
    path = request.url.path.rstrip("/") or "/"
    if request.method == "OPTIONS" or path not in _THROTTLED_PATHS:
        return await call_next(request)
    limit = _throttle_limit()
    key = f"throttle:{client_ip(request)}:{path}"
    now = time.monotonic()
    with _throttle_lock:
        if key not in _throttle_hits:
            _prune_throttle(now)
        hits = [t for t in _throttle_hits.get(key, []) if t > now - _THROTTLE_WINDOW_S]
        if len(hits) >= limit:
            retry = int(max(1, _THROTTLE_WINDOW_S - (now - hits[0])))
            # Never log the client IP (Phase 0 redaction contract).
            log.warning("rate_limit edge_hit path=%s retry_after_s=%d", path, retry)
            return _throttled(request, retry)
        hits.append(now)
        _throttle_hits[key] = hits
    return await call_next(request)


def reset_throttle() -> None:  # tests only
    with _throttle_lock:
        _throttle_hits.clear()


def configure_cors(app: FastAPI) -> None:
    """Allowlist-only CORS (never * with credentials); empty allowlist denies cross-origin."""
    origins = get_settings().allowed_origins
    app.add_middleware(
        CORSMiddleware,
        allow_origins=origins,
        allow_credentials=bool(origins),
        allow_methods=["*"],
        allow_headers=["*"],
        expose_headers=[
            "X-Trace-Id",
            "X-D1-Bookmark",
            "X-DB-Consistency",
            "X-Gateway-Worker",
            "X-Upstream-Binding",
            "X-Failover-From",
        ],
    )
