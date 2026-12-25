"""Tests for D1 sessions/bookmarks, EdgeLeaseCache stampede/RYW, gateway HA,
vendor-added customer margin overrides, and DB-truth pricing (no 3000 masking).
"""

from __future__ import annotations

import asyncio
import json
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

_SRC = Path(__file__).resolve().parents[1] / "src"
if str(_SRC) not in sys.path:
    sys.path.insert(0, str(_SRC))

from app.core import edge_cache  # noqa: E402
from app.core.memo import clear as clear_memo  # noqa: E402
from app.db import get_connection, init_schema  # noqa: E402
from app.db_d1 import AsyncSqliteConn, D1Conn, reset_primary_circuit  # noqa: E402
from app.migrate import migrate  # noqa: E402
from app.repositories.customer_rate_repo import (  # noqa: E402
    resolve_customer_pricing,
    set_customer_margin_override,
    set_customer_rates,
)
from app.services.subscription_service import SubscriptionService  # noqa: E402


def _seeded_conn():
    clear_memo()
    conn = get_connection(":memory:")
    init_schema(conn)
    mig_dir = Path(__file__).resolve().parents[1] / "src" / "app" / "db" / "migrations"
    for p in sorted(mig_dir.glob("*.sql")):
        conn.executescript(p.read_text(encoding="utf-8"))
    conn.commit()
    return AsyncSqliteConn(conn)


@pytest.mark.asyncio
async def test_single_flight_prevents_cache_stampede():
    clear_memo()
    calls = 0

    async def slow_loader():
        nonlocal calls
        calls += 1
        await asyncio.sleep(0.02)
        return {"sell_paise": 3500}

    results = await asyncio.gather(
        *[
            edge_cache.get_or_load("stampede-key", slow_loader, soft_ttl_s=30, hard_ttl_s=120)
            for _ in range(15)
        ]
    )
    assert calls == 1
    assert all(r[0]["sell_paise"] == 3500 for r in results)


@pytest.mark.asyncio
async def test_write_fence_bypasses_cache_and_serves_lkg_on_db_error():
    clear_memo()
    v1, s1 = await edge_cache.get_or_load("u:1", lambda: asyncio.sleep(0, result={"rate": 3200}), soft_ttl_s=60)
    assert v1 == {"rate": 3200}
    assert s1 == "fresh"

    await edge_cache.mark_write_fence("u:1")
    assert await edge_cache.has_write_fence("u:1") is True

    v2, s2 = await edge_cache.get_or_load(
        "u:1",
        lambda: asyncio.sleep(0, result={"rate": 3400}),
        soft_ttl_s=60,
        bypass=True,
    )
    assert v2 == {"rate": 3400}
    assert s2 == "fresh"

    async def fail_loader():
        raise RuntimeError("D1 primary unreachable")

    v3, s3 = await edge_cache.get_or_load("u:1", fail_loader, bypass=True)
    assert v3 == {"rate": 3400}
    assert s3 == "stale-lkg"


@pytest.mark.asyncio
async def test_d1_sessions_bookmark_and_primary_read_replica_fallback():
    reset_primary_circuit()
    calls: list[str] = []

    class _Session:
        def __init__(self, constraint: str, fail_primary: bool):
            self.constraint = constraint
            self.fail_primary = fail_primary

        def prepare(self, sql: str):
            session = self

            class _Stmt:
                def bind(self, *args):
                    return self

                async def all(self):
                    if session.fail_primary and session.constraint == "first-primary":
                        raise RuntimeError("primary timeout")
                    return {"success": True, "results": [{"ok": 1}], "meta": {"rows_read": 1}}

                async def run(self):
                    return {"success": True, "meta": {"changes": 1}}

            return _Stmt()

        def getBookmark(self):
            return f"bm:{self.constraint}"

    class _FakeBinding:
        def withSession(self, constraint: str):
            calls.append(constraint)
            return _Session(constraint, fail_primary=True)

    d1 = D1Conn(_FakeBinding(), session_constraint="first-primary")
    res = await d1.execute("SELECT 1")
    assert res.fetchone() == {"ok": 1}
    assert d1.consistency_mode == "replica-fallback"
    assert d1.get_bookmark() == "bm:first-unconstrained"
    assert calls == ["first-primary", "first-unconstrained"]
    reset_primary_circuit()


@pytest.mark.asyncio
async def test_db_config_default_not_masked_by_3000_and_vendor_customer_margin_override():
    conn = _seeded_conn()
    await conn.execute("UPDATE config SET value = '3500' WHERE key = 'default_customer_sell_paise'")
    await conn.execute(
        "INSERT INTO users(id, phone, name, role, kyc_status, suspended, created_at)"
        " VALUES ('v1', '+919900000001', 'Vendor One', 'vendor', 'verified', 0, '2026-01-01')"
    )
    await conn.execute(
        "INSERT INTO vendor_profile(user_id, vendor_buy_paise, customer_sell_paise, vendor_customer_margin_paise)"
        " VALUES ('v1', 2300, 3500, NULL)"
    )
    await conn.execute(
        "INSERT INTO users(id, phone, name, role, kyc_status, suspended, assigned_vendor_id, created_via, is_offline_customer, created_at)"
        " VALUES ('c_app', '+919900000002', 'App User', 'user', 'verified', 0, 'v1', 'app', 0, '2026-01-01')"
    )
    await conn.execute(
        "INSERT INTO users(id, phone, name, role, kyc_status, suspended, assigned_vendor_id, created_via, is_offline_customer, created_at)"
        " VALUES ('c_ven', '+919900000003', 'Vendor Cust', 'user', 'verified', 0, 'v1', 'vendor', 1, '2026-01-01')"
    )
    conn.commit()

    # Even if a legacy caller passes 3000, DB 3500 must win!
    app_p = await resolve_customer_pricing(conn, "c_app", base_sell_paise=3000)
    assert app_p["sell_paise"] == 3500
    assert app_p["buy_paise"] == 2300
    assert app_p["margin_paise"] == 1200

    # Vendor sets custom rate 2600 -> Rs 0 admin margin by default
    await set_customer_rates(conn, "v1", "c_ven", 2600)
    ven_p = await resolve_customer_pricing(conn, "c_ven", base_sell_paise=3000)
    assert ven_p["sell_paise"] == 2600
    assert ven_p["margin_paise"] == 0
    assert ven_p["buy_paise"] == 0

    # Admin sets customer-specific margin override = 400 paise (Rs 4)
    out = await set_customer_margin_override(conn, customer_id="c_ven", admin_margin_paise=400, actor_id="admin-1")
    assert out["effective_margin_paise"] == 400
    assert out["vendor_share_paise"] == 2200
    ven_p2 = await resolve_customer_pricing(conn, "c_ven")
    assert ven_p2["sell_paise"] == 2600
    assert ven_p2["margin_paise"] == 400
    assert ven_p2["buy_paise"] == 2200


@pytest.mark.asyncio
async def test_vendor_added_customer_subscription_receives_today_otp_and_rate():
    from app.core.time_utils import ist_today_iso

    conn = _seeded_conn()
    today = ist_today_iso()
    await conn.execute(
        "INSERT INTO users(id, phone, name, role, kyc_status, suspended, created_at)"
        " VALUES ('v1', '+919900000010', 'V1', 'vendor', 'verified', 0, '2026-01-01')"
    )
    await conn.execute(
        "INSERT INTO users(id, phone, name, role, kyc_status, suspended, assigned_vendor_id, created_via, created_at)"
        " VALUES ('vc1', '+919900000011', 'VC1', 'user', 'verified', 0, 'v1', 'vendor', '2026-01-01')"
    )
    await conn.execute(
        "INSERT INTO addresses(id, user_id, label, formatted, pincode, created_at)"
        " VALUES ('a1', 'vc1', 'Home', 'Sector 5', '462001', '2026-01-01')"
    )
    await conn.execute(
        "INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window, next_run, schedule_type, recurrence, payment_method, billing_mode, status)"
        " VALUES ('sub1', 'vc1', 'a1', 2, 'container', '08:00', ?, 'alternate', '', 'cod', 'monthly_postpaid', 'active')",
        (today,),
    )
    await conn.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge, total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, payload_hash, quote_hash, quote_rate_version, delivery_otp, created_at)"
        " VALUES ('ord1', 'vc1', 'a1', ?, 2, 0, 0, 5000, 0, 0, 5000, 'cod', 'unpaid', 'dispatched', ?, ?, 'vendor-route-1', '', '', 'v1', '482910', ?)",
        (json.dumps([{"sku": "container", "qty": 2}]), f"{today}T08:00:00", f"{today}T12:00:00", f"{today}T06:00:00"),
    )
    await set_customer_rates(conn, "v1", "vc1", 2500)
    conn.commit()

    subs = await SubscriptionService(conn).list("vc1")
    assert len(subs) == 1
    assert subs[0]["container_paise"] == 2500
    assert subs[0]["schedule_type"] == "alternate"
    assert subs[0]["today_order"] is not None
    assert subs[0]["today_order"]["delivery_otp"] == "482910"


@pytest.mark.asyncio
async def test_gateway_active_passive_failover_and_circuit_breaker():
    gw_tests = pytest.importorskip("tests.test_gateway_routing")
    gw = gw_tests._load_gateway()
    gw.reset_circuits()

    calls = []

    class _Binding:
        def __init__(self, name: str, status: int, exc: bool = False):
            self.name = name
            self.status = status
            self.exc = exc

        async def fetch(self, req):
            calls.append(self.name)
            if self.exc:
                raise RuntimeError("upstream down")
            return gw.Response("ok", status=self.status, headers={})

    class _FakeReq:
        def __init__(self, url: str, method: str = "GET", headers: dict | None = None):
            self.url = url
            self.method = method
            self.headers = headers or {}

    class _RespHeaders(dict):
        def set(self, k, v):
            self[k] = v

    orig_resp = gw.Response

    def _resp(body="", status=200, headers=None):
        r = SimpleNamespace(body=body, status=status, headers=_RespHeaders(headers or {}))
        return r

    gw.Response = _resp
    try:
        inst = gw.Default()
        inst.env = SimpleNamespace(
            GATEWAY_NAME="water-gateway",
            WATER_VENDOR=_Binding("WATER_VENDOR", 503),
            WATER_VENDOR_STANDBY=_Binding("WATER_VENDOR_STANDBY", 200),
            WATER_OPS=_Binding("WATER_OPS", 200),
        )
        r = await inst.fetch(_FakeReq("https://gw.test/v1/vendor/customers"))
        assert r.status == 200
        assert calls == ["WATER_VENDOR", "WATER_VENDOR_STANDBY"]
        assert r.headers["X-Upstream-Binding"] == "WATER_VENDOR_STANDBY"
        assert r.headers["X-Failover-From"] == "WATER_VENDOR"

        # Second call goes directly to standby while circuit is open!
        calls.clear()
        r2 = await inst.fetch(_FakeReq("https://gw.test/v1/vendor/customers"))
        assert r2.status == 200
        assert calls == ["WATER_VENDOR_STANDBY"]
    finally:
        gw.Response = orig_resp
        gw.reset_circuits()
