"""Cloudflare Workers Active-Passive Edge Gateway & Load Router (`water-gateway*`).

Routes incoming API & WebSocket traffic across role-isolated Workers via
zero-latency Service Bindings with per-binding health circuit breakers and
automatic active-passive failover across primary -> standby -> backup Workers.

Breaker v2 (ADR-327): exponential backoff + single-probe half-open, breaker
state shared across isolates via KV transition-only writes (Free-plan KV
write budget), cron `/health` monitor publishing transitions, and D1-overload
shedding — `X-Shed-Class: d1-overload` responses never trip/retry across
bindings (all bindings share one D1; the DB, not the worker, is overloaded).
"""

from __future__ import annotations

import json
import re
import time
from urllib.parse import unquote, urlparse

from workers import Response, WorkerEntrypoint

_EDGE_WINDOW_S = 60.0
_EDGE_MAX_PER_IP = 300
_AUTH_MAX_PER_IP = 60
_TRACKING_MAX_PER_IP = 900
_MAX_BODY_BYTES = 2 * 1024 * 1024
_CIRCUIT_COOLDOWN_S = 20.0
_CIRCUIT_MAX_COOLDOWN_S = 120.0
_SHARED_POLL_S = 10.0
_SHARED_TTL_S = 150
_OVERLOAD_WINDOW_S = 10.0
_OVERLOAD_SHED_THRESHOLD = 10
_SAFE_RETRY_METHODS = frozenset({"GET", "HEAD", "OPTIONS"})
_RETRYABLE_STATUSES = frozenset({502, 503, 504})
_SECURITY_HEADERS = {
    "Strict-Transport-Security": "max-age=31536000; includeSubDomains",
    "X-Content-Type-Options": "nosniff",
}

# Edge WAF (ADR-353): this account has no custom-domain zone, so Cloudflare
# zone WAF rules cannot attach to *.workers.dev hostnames — payload blocking
# lives here at the gateway instead (SafeLine catalogue translated; see
# Feature_docs/security-pentest-zap-mobsf-safeline/spec.md §6). Patterns are
# deliberately high-confidence (classic SQLi/XSS/RCE probes) to avoid false
# positives on legit names/addresses/free text; parameterized queries and
# server-side authz remain the real boundary (this is a seatbelt, not brakes).
_WAF_PATTERNS = [
    re.compile(p, re.IGNORECASE)
    for p in (
        r"union\s+(all\s+)?select\b",
        r"'\s*or\s+'?1'?\s*=\s*'?1",
        r"\bor\b\s+\d+\s*=\s*\d+",
        r";\s*(drop|delete|update|insert|truncate|alter)\b",
        r"information_schema",
        r"\b(sleep|benchmark)\s*\(",
        r"xp_cmdshell",
        r"<\s*script\b",
        r"<\s*iframe\b",
        r"javascript\s*:",
        r"\bon(error|load|click|mouseover|focus)\w*\s*=",
        r"\beval\s*\(",
        r"document\s*\.\s*cookie",
        r"/etc/passwd",
        r"(\.\./){2,}",
        r"\.\.\\",
        r"<!entity",
        r"169\.254\.169\.254",
        r"metadata\.google",
        r"\r\n",
    )
]
_WAF_SCANNER_UAS = ("sqlmap", "nikto", "nmap", "masscan", "zgrab", "hydra", "dirbuster", "gobuster")
_WAF_BODY_SCAN_LIMIT = 16384


def _waf_decode(s: str) -> str:
    for _ in range(2):
        d = unquote(s)
        if d == s:
            break
        s = d
    return s


def _waf_hit(text: str) -> bool:
    return any(p.search(text) for p in _WAF_PATTERNS)


def _waf_target_blocked(raw_target: str) -> bool:
    h = _waf_decode(raw_target)
    low = h.lower()
    if "\x00" in h:
        return True
    trimmed = low.rstrip("/")
    if ".php" in low or "/.git/" in low or trimmed.endswith("/.git") or "/.env/" in low or trimmed.endswith("/.env"):
        return True
    return _waf_hit(h)


def _waf_ua_blocked(ua: str) -> bool:
    u = (ua or "").lower()
    return any(s in u for s in _WAF_SCANNER_UAS)


async def _request_waf_blocked(request, path: str) -> bool:
    parsed = urlparse(str(getattr(request, "url", "") or ""))
    if _waf_target_blocked(f"{path}?{parsed.query}"):
        return True
    headers = getattr(request, "headers", None)
    ua = ""
    try:
        ua = (headers.get("user-agent") or "") if headers is not None else ""
    except Exception:
        ua = ""
    if _waf_ua_blocked(ua):
        return True
    method = str(getattr(request, "method", "GET") or "GET").upper()
    if method in ("POST", "PUT", "PATCH", "DELETE"):
        cloner = getattr(request, "clone", None)
        clone = None
        if callable(cloner):
            try:
                clone = cloner()
            except Exception:
                clone = None
        if clone is not None:  # never consume the real body without a clone
            text_fn = getattr(clone, "text", None)
            if callable(text_fn):
                try:
                    body = await text_fn()
                    if _waf_hit(_waf_decode(str(body)[:_WAF_BODY_SCAN_LIMIT])):
                        return True
                except Exception:
                    pass
    return False

_edge_hits: dict[str, list[float]] = {}
_circuit_until: dict[str, float] = {}
_trip_counts: dict[str, int] = {}
_shared_cache: dict[str, tuple[float, float]] = {}
_reported_state: dict[str, bool] = {}
_half_open_pending: set[str] = set()
_half_open_inflight: set[str] = set()
_overload_hits: list[float] = []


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


def _cooldown_for(binding_name: str) -> float:
    n = max(1, _trip_counts.get(binding_name, 1))
    return min(_CIRCUIT_COOLDOWN_S * (2 ** (n - 1)), _CIRCUIT_MAX_COOLDOWN_S)


def _trip_circuit(binding_name: str, now: float | None = None) -> None:
    ts = now if now is not None else time.monotonic()
    _trip_counts[binding_name] = _trip_counts.get(binding_name, 0) + 1
    _circuit_until[binding_name] = ts + _cooldown_for(binding_name)
    _half_open_pending.discard(binding_name)
    _half_open_inflight.discard(binding_name)


def _clear_circuit(binding_name: str) -> None:
    _circuit_until.pop(binding_name, None)
    _trip_counts.pop(binding_name, None)
    _half_open_pending.discard(binding_name)
    _half_open_inflight.discard(binding_name)


def reset_circuits() -> None:
    """Test hook to clear gateway circuit state."""
    _circuit_until.clear()
    _trip_counts.clear()
    _shared_cache.clear()
    _reported_state.clear()
    _half_open_pending.clear()
    _half_open_inflight.clear()
    _overload_hits.clear()


def _halfopen_begin(binding_name: str) -> bool:
    if binding_name in _half_open_inflight:
        return False
    _half_open_inflight.add(binding_name)
    return True


def _halfopen_end(binding_name: str) -> None:
    _half_open_inflight.discard(binding_name)
    _half_open_pending.discard(binding_name)


def _note_overload() -> None:
    _overload_hits.append(time.monotonic())


def _overload_count(now: float | None = None) -> int:
    ts = now if now is not None else time.monotonic()
    return sum(1 for t in _overload_hits if ts - t < _OVERLOAD_WINDOW_S)


def _resp_header(resp, name: str) -> str:
    try:
        return str(resp.headers.get(name) or "")
    except Exception:
        return ""


def _health_key(binding_name: str) -> str:
    return f"health:{binding_name}"


def _kv_of(env):
    return getattr(env, "PRICING_CACHE", None) if env is not None else None


def _parse_shared_until(raw) -> float:
    if not raw:
        return 0.0
    try:
        data = json.loads(raw) if isinstance(raw, str) else raw
        return float(data.get("until") or 0) if float(data.get("until") or 0) > time.time() and data.get("open") else 0.0
    except Exception:
        return 0.0


async def _shared_open_until(env, binding_name: str) -> float:
    """Shared breaker horizon (epoch seconds) for a binding; 0 = closed/unknown."""
    kv = _kv_of(env)
    if kv is None:
        return 0.0
    now_m = time.monotonic()
    cached = _shared_cache.get(binding_name)
    if cached is not None and now_m - cached[1] < _SHARED_POLL_S:
        return cached[0]
    until = 0.0
    try:
        until = _parse_shared_until(await kv.get(_health_key(binding_name)))
    except Exception:
        pass
    _shared_cache[binding_name] = (until, now_m)
    return until


async def _publish_health(env, binding_name: str, is_open: bool, until_epoch: float | None = None) -> None:
    """Publish breaker state to KV — transition-only (Free KV write budget)."""
    if _reported_state.get(binding_name) == is_open:
        return
    kv = _kv_of(env)
    if kv is None:
        _reported_state[binding_name] = is_open
        return
    until = float(until_epoch if until_epoch is not None else (time.time() + 120.0 if is_open else 0.0))
    try:
        current_until = _parse_shared_until(await kv.get(_health_key(binding_name)))
        if (current_until > time.time()) == is_open:
            _reported_state[binding_name] = is_open
            _shared_cache[binding_name] = (current_until, time.monotonic())
            return
        await kv.put(
            _health_key(binding_name),
            json.dumps({"open": is_open, "until": until if is_open else 0.0}),
            expirationTtl=_SHARED_TTL_S,
        )
        _reported_state[binding_name] = is_open
        _shared_cache[binding_name] = (until if is_open else 0.0, time.monotonic())
    except Exception:
        pass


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
        for _name, _value in _SECURITY_HEADERS.items():
            headers.set(_name, _value)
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


async def _send_gateway_alert(env, *, event: str, changed: list[str], unhealthy: list[str]) -> None:
    """Best-effort PII-free alert on health monitor failure transitions."""
    resend_key = str(getattr(env, "ALERT_RESEND_API_KEY", None) or "").strip()
    webhook_url = str(getattr(env, "ALERT_WEBHOOK_URL", None) or "").strip()
    if not resend_key and not webhook_url:
        return
    to_addr = str(getattr(env, "ALERT_TO_EMAIL", None) or "admin@shodasha.kz.ci").strip()
    from_addr = str(getattr(env, "ALERT_FROM_EMAIL", None) or "alerts@shodasha.kz.ci").strip()
    app_env = str(getattr(env, "APP_ENV", None) or "prod").strip()
    subject = f"[Shodasha {app_env}] {event}: {', '.join(unhealthy or changed)}"[:160]
    text = (
        f"Environment: {app_env}\n"
        f"Event: {event}\n"
        f"Changed: {', '.join(changed) or 'none'}\n"
        f"Unhealthy: {', '.join(unhealthy) or 'none'}"
    )
    try:
        from js import fetch as js_fetch  # noqa: PLC0415
    except Exception:
        return
    try:
        if resend_key:
            await js_fetch(
                "https://api.resend.com/emails",
                {
                    "method": "POST",
                    "headers": {
                        "authorization": f"Bearer {resend_key}",
                        "content-type": "application/json",
                    },
                    "body": json.dumps({
                        "from": from_addr,
                        "to": [to_addr],
                        "subject": subject,
                        "text": text,
                    }),
                },
            )
        if webhook_url:
            headers = {"content-type": "application/json"}
            token = str(getattr(env, "ALERT_WEBHOOK_TOKEN", None) or "").strip()
            if token:
                headers["authorization"] = f"Bearer {token}"
            await js_fetch(
                webhook_url,
                {
                    "method": "POST",
                    "headers": headers,
                    "body": json.dumps({
                        "env": app_env,
                        "event": event,
                        "to": to_addr,
                        "subject": subject,
                        "text": text,
                        "content": text,
                    }),
                },
            )
    except Exception:
        pass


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
                    "trip_counts": dict(_trip_counts),
                    "overload_hits_10s": _overload_count(),
                }),
                status=200,
                headers={"content-type": "application/json", "X-Gateway-Worker": gateway_name, **_SECURITY_HEADERS},
            )

        ip = request.headers.get("cf-connecting-ip") or "unknown"
        length = request.headers.get("content-length") or ""
        if length.isdigit() and int(length) > _MAX_BODY_BYTES:
            return Response(
                json.dumps({"error": {"code": "PAYLOAD_TOO_LARGE", "message": "Request body too large."}}),
                status=413,
                headers={"content-type": "application/json", **_SECURITY_HEADERS},
            )
        if not _allow_ip(ip, path):
            return Response(
                json.dumps({"error": {"code": "RATE_LIMITED", "message": "Edge rate limit exceeded."}}),
                status=429,
                headers={"content-type": "application/json", "Retry-After": "15", **_SECURITY_HEADERS},
            )
        if await _request_waf_blocked(request, path):
            return Response(
                json.dumps({"error": {"code": "WAF_BLOCKED", "message": "Request rejected by edge firewall."}}),
                status=403,
                headers={"content-type": "application/json", "X-Gateway-Worker": gateway_name, **_SECURITY_HEADERS},
            )

        method = str(getattr(request, "method", "GET") or "GET").upper()
        if method not in _SAFE_RETRY_METHODS and _overload_count() >= _OVERLOAD_SHED_THRESHOLD:
            return Response(
                json.dumps({"error": {"code": "D1_OVERLOADED", "message": "Database is busy — retry shortly."}}),
                status=503,
                headers={"content-type": "application/json", "Retry-After": "10", "X-Gateway-Worker": gateway_name, **_SECURITY_HEADERS},
            )

        chain = route_chain_for_path(path)
        bound = [(name, getattr(self.env, name, None)) for name in chain if getattr(self.env, name, None) is not None]
        if not bound:
            return Response(
                json.dumps({"error": {"code": "SERVICE_UNAVAILABLE", "message": f"Upstream {chain[0]} unbound."}}),
                status=503,
                headers={"content-type": "application/json", "X-Gateway-Worker": gateway_name, **_SECURITY_HEADERS},
            )

        now = time.monotonic()
        healthy: list[tuple[str, object]] = []
        halfopen: list[tuple[str, object]] = []
        tripped: list[tuple[str, object]] = []
        for n, b in bound:
            raw_until = _circuit_until.get(n, 0.0)
            if raw_until > now:
                tripped.append((n, b))
            elif raw_until > 0.0:
                _circuit_until.pop(n, None)
                _half_open_pending.add(n)
                (tripped if n in _half_open_inflight else halfopen).append((n, b))
            elif await _shared_open_until(self.env, n) > time.time():
                tripped.append((n, b))
            else:
                healthy.append((n, b))
        ordered = healthy + halfopen + tripped

        has_idem = bool(request.headers.get("idempotency-key"))
        can_retry_status = (method in _SAFE_RETRY_METHODS) or has_idem

        last_resp = None
        failover_from: str | None = None
        for idx, (name, binding) in enumerate(ordered):
            has_more = idx < len(ordered) - 1
            req_for_attempt = _clone_request_for_attempt(request, has_more)
            is_probe = name in _half_open_pending and _halfopen_begin(name)
            try:
                resp = await binding.fetch(req_for_attempt)
                status = int(getattr(resp, "status", 200) or 200)
                if _resp_header(resp, "x-shed-class") == "d1-overload":
                    _note_overload()
                    if is_probe:
                        _halfopen_end(name)
                    return _with_gateway_headers(
                        resp,
                        gateway_name=gateway_name,
                        upstream_name=name,
                        failover_from=failover_from,
                    )
                if status in _RETRYABLE_STATUSES:
                    _trip_circuit(name)
                    await _publish_health(self.env, name, True, time.time() + _cooldown_for(name))
                    if has_more and (can_retry_status or status == 503):
                        failover_from = failover_from or name
                        last_resp = resp
                        continue
                else:
                    _clear_circuit(name)
                    await _publish_health(self.env, name, False)
                return _with_gateway_headers(
                    resp,
                    gateway_name=gateway_name,
                    upstream_name=name,
                    failover_from=failover_from,
                )
            except Exception:
                _trip_circuit(name)
                await _publish_health(self.env, name, True, time.time() + _cooldown_for(name))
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
            headers={"content-type": "application/json", "Retry-After": "5", "X-Gateway-Worker": gateway_name, **_SECURITY_HEADERS},
        )

    async def scheduled(self, controller=None, env=None, ctx=None):
        """Cron health monitor (water-gateway only, `*/5`): probe each bound
        surface `/health` sequentially and publish breaker transitions to KV.
        Writes happen only on state change (Free KV write budget)."""
        env = getattr(self, "env", None) or env
        if env is None:
            return
        names = (
            "WATER_USER", "WATER_USER_STANDBY", "WATER_VENDOR", "WATER_VENDOR_STANDBY",
            "WATER_RIDER", "WATER_RIDER_STANDBY", "WATER_ADMIN", "WATER_ADMIN_STANDBY",
            "WATER_OPS", "WATER_TRACK",
        )
        changed: list[str] = []
        unhealthy: list[str] = []
        for name in names:
            binding = getattr(env, name, None)
            if binding is None:
                continue
            healthy = True
            try:
                resp = await binding.fetch("https://worker.internal/health")
                healthy = int(getattr(resp, "status", 500) or 500) < 500
            except Exception:
                healthy = False
            if not healthy:
                unhealthy.append(name)
            before = _reported_state.get(name)
            await _publish_health(env, name, not healthy, time.time() + 60.0 if not healthy else 0.0)
            if _reported_state.get(name) != before:
                changed.append(name)
        if unhealthy and changed:
            await _send_gateway_alert(env, event="worker_health_failed", changed=changed, unhealthy=unhealthy)
        print(json.dumps({"event": "health_monitor", "changed": changed, "unhealthy": unhealthy}))
