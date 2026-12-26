"""Task 10a (WS-J1) tests: admin riders, subscriptions, and damage-charges reads."""

from __future__ import annotations

import asyncio
from pathlib import Path

from app.api.v1.admin.finance import (
    admin_damage_charges,
    admin_list_riders,
    admin_list_subscriptions,
)
from app.db import get_connection
from app.db_d1 import AsyncSqliteConn
from app.db_schema import reset_schema_cache

MIGRATIONS = Path(__file__).resolve().parents[1] / "src" / "app" / "db" / "migrations"


def _fresh_conn() -> AsyncSqliteConn:
    reset_schema_cache()
    raw = get_connection(":memory:")
    for sql_file in sorted(MIGRATIONS.glob("*.sql")):
        raw.executescript(sql_file.read_text(encoding="utf-8"))
    return AsyncSqliteConn(raw)


def test_admin_wsj_reads_single_join() -> None:
    async def _run() -> None:
        conn = _fresh_conn()
        raw = conn._conn
        raw.execute(
            "INSERT INTO users(id, phone, name, role, suspended, created_at)"
            " VALUES ('v1', '+919800000001', 'Vendor One', 'vendor', 0, '2026-01-01T00:00:00Z')"
        )
        raw.execute(
            "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id, created_at)"
            " VALUES ('r1', '+919811111111', 'Rider One', 'rider', 0, 'v1', '2026-01-01T00:00:00Z')"
        )
        raw.execute(
            "INSERT INTO rider_profile(user_id, duty_status, monthly_pay_paise, per_stop_fee_paise)"
            " VALUES ('r1', 'on_duty', 1200000, 1500)"
        )
        raw.execute(
            "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id, created_at)"
            " VALUES ('c1', '+919822222222', 'Cust One', 'user', 0, 'v1', '2026-01-01T00:00:00Z')"
        )
        raw.execute(
            "INSERT INTO addresses(id, user_id, label, formatted, pincode, lat, lng, created_at)"
            " VALUES ('a1', 'c1', 'Home', '12 MG Road', '462001', 23.25, 77.41, '2026-01-01T00:00:00Z')"
        )
        raw.execute(
            "INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window, status, next_run, schedule_type)"
            " VALUES ('sub1', 'c1', 'a1', 2, 'container', 'morning', 'active', '2026-12-27', 'daily')"
        )
        raw.execute(
            "INSERT INTO orders(id, user_id, address_id, items, n, e, water_bill, deposit_due,"
            " cap_charge, damage_charge_paise, total, payment_mode, state, window_start,"
            " quote_hash, idempotency_key, payload_hash, created_at)"
            " VALUES ('o1', 'c1', 'a1', '[]', 1, 0, 3000, 0, 0, 65000, 68000, 'cod', 'delivered',"
            " '2026-12-26T07:00:00+05:30', 'qh', 'ik-1', 'ph-1', '2026-12-26T01:00:00Z')"
        )
        raw.commit()

        admin_user = {"id": "a_admin", "role": "admin"}
        riders = await admin_list_riders(limit=50, conn=conn, user=admin_user)
        assert len(riders["data"]) == 1
        assert riders["data"][0]["vendor_name"] == "Vendor One"
        assert riders["data"][0]["monthly_pay_paise"] == 1200000

        subs = await admin_list_subscriptions(status="active", limit=50, conn=conn, user=admin_user)
        assert len(subs["data"]) == 1
        assert subs["data"][0]["customer_name"] == "Cust One"
        assert subs["data"][0]["vendor_name"] == "Vendor One"

        dmg = await admin_damage_charges(limit=50, conn=conn, user=admin_user)
        assert dmg["total_damage_paise"] == 65000
        assert dmg["orders_count"] == 1
        assert dmg["items"][0]["id"] == "o1"

    asyncio.run(_run())
