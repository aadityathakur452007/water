"""ADR-327: gateway breaker v2, D1 overload contract, notify queue preference."""

from __future__ import annotations

import asyncio
import sys
import types


def _load_gateway():
    stub = types.ModuleType("workers")

    class _E:
        pass

    stub.WorkerEntrypoint = _E  # type: ignore[attr-defined]
    stub.Response = object  # type: ignore[attr-defined]
    sys.modules.setdefault("workers", stub)
    import entry_gateway

    return entry_gateway


gw = _load_gateway()


class _FakeKV:
    def __init__(self):
        self.store: dict[str, str] = {}
        self.puts = 0

    async def get(self, key):
        return self.store.get(key)

    async def put(self, key, value, expirationTtl=None):
        self.puts += 1
        self.store[key] = value


def test_breaker_backoff_grows_and_caps():
    gw.reset_circuits()
    gw._trip_circuit("WATER_USER", now=1000.0)
    assert gw._circuit_until["WATER_USER"] == 1020.0
    gw._trip_circuit("WATER_USER", now=1020.0)
    assert gw._circuit_until["WATER_USER"] == 1060.0  # 40s
    for t in (1060.0, 1140.0, 1260.0, 1380.0, 1500.0):
        gw._trip_circuit("WATER_USER", now=t)
    assert gw._circuit_until["WATER_USER"] - 1500.0 <= gw._CIRCUIT_MAX_COOLDOWN_S


def test_halfopen_single_probe():
    gw.reset_circuits()
    gw._half_open_pending.add("WATER_ADMIN")
    assert gw._halfopen_begin("WATER_ADMIN") is True
    assert gw._halfopen_begin("WATER_ADMIN") is False
    gw._halfopen_end("WATER_ADMIN")
    assert "WATER_ADMIN" not in _half_open_pending_set()
    assert gw._halfopen_begin("WATER_ADMIN") is True


def _half_open_pending_set():
    return gw._half_open_pending


def test_shared_health_publish_is_transition_only():
    gw.reset_circuits()
    kv = _FakeKV()
    env = types.SimpleNamespace(PRICING_CACHE=kv)
    far = 4_102_444_800.0  # year 2100 epoch
    asyncio.run(gw._publish_health(env, "WATER_USER", True, until_epoch=far))
    assert kv.puts == 1
    asyncio.run(gw._publish_health(env, "WATER_USER", True, until_epoch=far))
    assert kv.puts == 1  # same-isolate dedupe
    gw.reset_circuits()  # fresh isolate: KV read must dedupe instead of writing
    asyncio.run(gw._publish_health(env, "WATER_USER", True, until_epoch=far))
    assert kv.puts == 1
    asyncio.run(gw._publish_health(env, "WATER_USER", False))
    assert kv.puts == 2
    until = asyncio.run(gw._shared_open_until(env, "WATER_USER"))
    assert until == 0.0


def test_overload_window_counting():
    gw.reset_circuits()
    for _ in range(gw._OVERLOAD_SHED_THRESHOLD):
        gw._note_overload()
    assert gw._overload_count() >= gw._OVERLOAD_SHED_THRESHOLD
    import time

    assert gw._overload_count(now=time.monotonic() + 11.0) == 0


def test_is_overload_error_classifier():
    from app.db_d1 import is_overload_error

    assert is_overload_error("D1_ERROR: database overloaded") is True
    assert is_overload_error("Too Many Requests by single Worker invocation") is True
    assert is_overload_error("near \"SELEC\": syntax error") is False


def test_unhandled_handler_maps_overload_to_503():
    from app.core.errors import unhandled_handler
    from app.db_d1 import D1BatchError

    req = types.SimpleNamespace(state=types.SimpleNamespace(trace_id="trace1"), headers={})
    resp = asyncio.run(unhandled_handler(req, D1BatchError("D1 write failed: overloaded")))
    assert resp.status_code == 503
    assert resp.body.decode().find("D1_OVERLOADED") >= 0
    assert resp.headers.get("retry-after") == "5"


class _FakeQueue:
    def __init__(self):
        self.sent: list = []

    async def send(self, payload):
        self.sent.append(payload)


def test_migration_lint_rules():
    import importlib.util
    from pathlib import Path

    spec = importlib.util.spec_from_file_location(
        "check_migration_safety",
        Path(__file__).parent.parent / "scripts" / "check_migration_safety.py",
    )
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    assert mod.check_text("ALTER TABLE t ADD COLUMN c TEXT;", "ok.sql") == []
    assert mod.check_text("ALTER TABLE t ADD COLUMN c INTEGER NOT NULL DEFAULT 0;", "ok.sql") == []
    assert mod.check_text("DROP TABLE t;", "bad.sql")
    assert mod.check_text("ALTER TABLE t RENAME TO t2;", "bad.sql")
    assert mod.check_text("ALTER TABLE t ADD COLUMN c TEXT NOT NULL;", "bad.sql")
    assert mod.check_text("DELETE FROM t;", "bad.sql")
    assert mod.check_text("DELETE FROM t WHERE id = 1;", "ok.sql") == []


def test_emit_sync_signal_prefers_queue_binding():
    from app.services.realtime_notify import emit_sync_signal

    q = _FakeQueue()
    env = types.SimpleNamespace(NOTIFY_QUEUE=q, TRACKING_SHARD=None)
    asyncio.run(emit_sync_signal(env, vendor_id="v1", order_id="o1", scope="orders"))
    assert len(q.sent) == 1
    assert q.sent[0]["shard_tags"] == ["vendor:v1", "order:o1"]
    assert q.sent[0]["id"] == "o1"


def test_ops_alert_cooldown_and_pii_free_payload(monkeypatch):
    import httpx
    from app.core.alerts import build_alert_payload, reset_alert_cooldown, send_ops_alert

    reset_alert_cooldown()
    payload = build_alert_payload(
        event="unhandled_500",
        target="/v1/orders",
        detail="RuntimeError",
        trace_id="tr-abc",
    )
    assert payload["to"] == "admin@shodasha.kz.ci"
    assert "phone" not in payload and "password" not in payload

    calls = []

    class _FakeResp:
        status_code = 200

    class _FakeClient:
        def __init__(self, *a, **kw):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

        async def post(self, url, headers=None, json=None, content=None):
            calls.append((url, json, content))
            return _FakeResp()

    monkeypatch.setenv("ALERT_RESEND_API_KEY", "re_dummy")
    monkeypatch.setattr(httpx, "AsyncClient", _FakeClient)

    assert asyncio.run(send_ops_alert(event="unhandled_500", target="/v1/orders", detail="RuntimeError")) is True
    assert asyncio.run(send_ops_alert(event="unhandled_500", target="/v1/orders", detail="RuntimeError")) is False
    assert len(calls) == 1
    assert calls[0][0] == "https://api.resend.com/emails"
    assert calls[0][1]["to"] == ["admin@shodasha.kz.ci"]
