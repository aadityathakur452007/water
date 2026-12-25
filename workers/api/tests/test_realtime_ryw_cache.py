"""Tests for DO NOTIFY push signals, KV epoch cache versioning, RYW fences, and strict money rates."""

from __future__ import annotations

import datetime as _dt
import json
from pathlib import Path
import sys
import time
from types import SimpleNamespace

import pytest
from starlette.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api import auth_deps  # noqa: E402
from app.api.deps import get_db_conn  # noqa: E402
from app.api.ws_edge import _auth_d1_user  # noqa: E402
from app.core import edge_cache, memo, worker_env  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.durable_objects.tracking_shard import TrackingShardDO  # noqa: E402
from app.main import create_app  # noqa: E402
from app.repositories.config_repo import ConfigRepo  # noqa: E402
from app.repositories.customer_rate_repo import db_money_rates, default_vendor_pricing  # noqa: E402
from app.services.auth_helpers import hash_token  # noqa: E402
from app.services.realtime_notify import emit_sync_signal  # noqa: E402
from app.services.subscription_service import SubscriptionService  # noqa: E402
from app.services.tracking_service import local_shard_hub  # noqa: E402
from app.services.vendor._common import resolved_stop_fulls  # noqa: E402

MIGRATIONS_DIR = API_ROOT / "src" / "app" / "db" / "migrations"


class _FakeKv:
    def __init__(self) -> None:
        self.data: dict[str, str] = {}

    async def get(self, key: str):
        return self.data.get(key)

    async def put(self, key: str, value: str, expirationTtl: int = 60) -> None:  # noqa: N803
        self.data[key] = str(value)


@pytest.fixture(autouse=True)
def _reset_caches():
    edge_cache.clear()
    memo.clear()
    reset_schema_cache()
    auth_deps.reset_session_cache()
    local_shard_hub().reset()
    yield
    edge_cache.clear()
    memo.clear()
    reset_schema_cache()
    auth_deps.reset_session_cache()
    local_shard_hub().reset()


def _setup_app():
    c = get_connection(":memory:")
    for path in sorted(MIGRATIONS_DIR.glob("*.sql")):
        if path.name in ("009_demo.sql", "011_port.sql"):
            continue
        c.executescript(path.read_text(encoding="utf-8"))
    c.commit()
    ac = AsyncSqliteConn(c)
    app = create_app()
    app.dependency_overrides[get_db_conn] = lambda: ac
    return c, ac, TestClient(app)


@pytest.mark.asyncio
async def test_kv_epoch_invalidation_and_ryw_fence_expiry(monkeypatch):
    _, ac, _ = _setup_app()
    kv = _FakeKv()
    fake_env = SimpleNamespace(PRICING_CACHE=kv)
    monkeypatch.setattr(worker_env, "current_env", lambda: fake_env)
    # Force _db_scope to 0 only for testing D1 KV epoch path cleanly via bump_epoch_kv/get_epoch_kv
    ep0 = await edge_cache.get_epoch_kv("pricing:global", env=fake_env)
    assert ep0 == 0

    await ConfigRepo(ac).set("default_customer_sell_paise", "3500", updated_by="admin_1")
    ep1 = await edge_cache.get_epoch_kv("pricing:global", env=fake_env)
    assert ep1 > ep0
    assert "epoch:pricing:global" in kv.data
    assert "rwfence:pricing:global" in kv.data

    # Simulate a second Worker isolate clearing local memory: still gets ep1 from KV!
    edge_cache.clear()
    ep_other_isolate = await edge_cache.get_epoch_kv("pricing:global", env=fake_env)
    assert ep_other_isolate == ep1
    assert await edge_cache.has_write_fence("pricing:global", env=fake_env) is True

    # Write-tracker on AsyncSqliteConn & L1 fence expiry back to replica/cache
    await ac.execute("SELECT 1")
    ac.wrote = False
    await ac.execute("UPDATE config SET value = '3500' WHERE key = 'default_customer_sell_paise'")
    assert ac.wrote is True

    edge_cache.mark_local_write_fence("actor_fp:deadbeef", ttl_s=1.0)
    assert await edge_cache.has_write_fence("actor_fp:deadbeef", env=fake_env) is True
    edge_cache._write_fences["actor_fp:deadbeef"] = time.monotonic() - 1.0
    assert await edge_cache.has_write_fence("actor_fp:deadbeef", env=fake_env) is False


@pytest.mark.asyncio
async def test_money_rates_db_truth_net_deposit_and_explicit_zero_fulls():
    _, ac, client = _setup_app()
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    await ac.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('u1', '+919500000001', 'Cust One', 'user', ?)",
        (now,),
    )
    await ac.execute(
        "INSERT INTO addresses(id, user_id, type, label, lat, lng, formatted, pincode, serviceable, created_at)"
        " VALUES ('a1', 'u1', 'home', 'Home', 23.2599, 77.4126, '1 Lake Rd', '462011', 1, ?)",
        (now,),
    )
    # Gross deposit_paid == 10000, deposit_refunded == 10000 -> net held deposit == 0
    await ac.execute(
        "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues, advance_paise)"
        " VALUES ('u1', 0, 10000, 10000, 0, 0)"
    )
    ac.commit()

    await ConfigRepo(ac).set("default_customer_sell_paise", "3600", updated_by="admin")
    await ConfigRepo(ac).set("deposit", "10000", updated_by="admin")
    await ConfigRepo(ac).set("cap", "400", updated_by="admin")

    mr = await db_money_rates(ac)
    assert mr["container"] == 3600
    assert mr["deposit"] == 10000
    assert mr["cap"] == 400
    _, def_sell, _ = await default_vendor_pricing(ac)
    assert def_sell == 3600

    tok = "tok_money_u1"
    await ac.execute(
        "INSERT INTO sessions(id, user_id, family_id, token_hash, refresh_hash, expires_at, created_at)"
        " VALUES ('s_m1', 'u1', 'f1', ?, ?, '2099-01-01T00:00:00+00:00', ?)",
        (hash_token(tok), hash_token("ref_m1"), now),
    )
    ac.commit()

    cat_r = client.get("/v1/catalog", headers={"Authorization": f"Bearer {tok}"})
    assert cat_r.status_code == 200
    assert cat_r.json()["skus"][0]["price_paise"] == 3600
    assert cat_r.json()["deposit_per_jar"] == 10000
    assert cat_r.json()["cap_charge"] == 400

    q_r = client.post(
        "/v1/quotes",
        headers={"Authorization": f"Bearer {tok}"},
        json={
            "items": [{"sku": "container", "qty": 1}],
            "e": 0,
            "address_id": "a1",
            "window_start": "2099-01-01T08:00:00+05:30",
        },
    )
    assert q_r.status_code == 200
    assert q_r.json()["water_bill"] == 3600
    assert q_r.json()["deposit_due"] == 10000

    # Net deposit parity in SubscriptionService.estimate_first_cycle
    est = await SubscriptionService(ac).estimate_first_cycle("u1", 1, "container", "daily")
    assert est["water_bill"] == 3600
    assert est["deposit_due"] == 10000

    # Explicit 0 fulls_given NEVER falls back to 1
    assert resolved_stop_fulls({"fulls_given": 0}, {"fulls_given": 2}, 2) == 0
    assert resolved_stop_fulls(None, {"fulls_given": 0}, 2) == 0
    assert resolved_stop_fulls(None, None, 0) == 0


@pytest.mark.asyncio
async def test_do_notify_ws_events_and_household_ws_edge_auth():
    _, ac, client = _setup_app()
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    await ac.execute("INSERT INTO users(id, phone, name, role, created_at) VALUES ('h1', '+919600000001', 'Head', 'user', ?)", (now,))
    await ac.execute("INSERT INTO users(id, phone, name, role, created_at) VALUES ('m1', '+919600000002', 'Mgr', 'user', ?)", (now,))
    await ac.execute("INSERT INTO households(id, head_user_id, status, created_at, updated_at) VALUES ('hh1', 'h1', 'active', ?, ?)", (now, now))
    await ac.execute(
        "INSERT INTO household_members(id, household_id, head_user_id, member_user_id, invited_phone, role, status, invited_by_user_id, invite_expires_at, created_at, updated_at)"
        " VALUES ('hm1', 'hh1', 'h1', 'm1', '+919600000002', 'manager', 'active', 'h1', '2099-01-01', ?, ?)",
        (now, now),
    )
    mgr_tok = "tok_ws_m1"
    await ac.execute(
        "INSERT INTO sessions(id, user_id, family_id, token_hash, refresh_hash, expires_at, created_at)"
        " VALUES ('s_ws1', 'm1', 'f_ws1', ?, ?, '2099-01-01T00:00:00+00:00', ?)",
        (hash_token(mgr_tok), hash_token("ref_ws1"), now),
    )
    ac.commit()

    # ws_edge._auth_d1_user resolves manager's entity_user_id = 'h1' and blocks if head is suspended
    ws_user = await _auth_d1_user(ac, mgr_tok, {"user"})
    assert ws_user is not None
    assert ws_user["actor_user_id"] == "m1"
    assert ws_user["entity_user_id"] == "h1"

    await ac.execute("UPDATE users SET suspended = 1 WHERE id = 'h1'")
    ac.commit()
    assert await _auth_d1_user(ac, mgr_tok, {"user"}) is None
    await ac.execute("UPDATE users SET suspended = 0 WHERE id = 'h1'")
    ac.commit()

    # Customer events WS ticket + WebSocket receives DO sync broadcast
    t_res = client.post("/v1/customer/events/ws-ticket", headers={"Authorization": f"Bearer {mgr_tok}"})
    assert t_res.status_code == 200
    ticket = t_res.json()["ticket"]
    assert t_res.json()["entity_user_id"] == "h1"

    with client.websocket_connect(f"/v1/customer/events/ws?ticket={ticket}") as ws:
        hello = json.loads(ws.receive_text())
        assert hello["type"] == "connected"
        assert hello["entity_user_id"] == "h1"
        await emit_sync_signal(entity_user_id="h1", scope="orders", resource_id="ord-sync-1")
        ev = json.loads(ws.receive_text())
        assert ev["type"] == "sync"
        assert ev["scope"] == "orders"
        assert ev["id"] == "ord-sync-1"

    # TrackingShardDO /internal/notify coalesces & delivers unique messages by tag
    sent_frames: list[str] = []

    class _FakeWs:
        def send(self, txt: str) -> None:
            sent_frames.append(txt)

    ws_a, ws_b = _FakeWs(), _FakeWs()

    class _FakeCtx:
        storage = None

        def getWebSockets(self, tag: str):  # noqa: N802
            if tag == "vendor:v1":
                return [ws_a]
            if tag == "admin":
                return [ws_a, ws_b]  # ws_a overlaps across both tags; must only receive once
            return []

    do = TrackingShardDO(_FakeCtx(), SimpleNamespace())
    req1 = SimpleNamespace(
        url="https://track.internal/internal/notify",
        text=lambda: _async_str(json.dumps({"tags": ["vendor:v1", "admin"], "scope": "orders", "id": "o1"})),
    )
    resp1 = await do.fetch(req1)
    assert resp1.status == 200
    assert len(sent_frames) == 2

    # Repeat within 250ms debounce window is coalesced (0 extra frames)
    await do.fetch(req1)
    assert len(sent_frames) == 2


async def _async_str(s: str) -> str:
    return s
