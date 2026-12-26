"""Task 7 (WS-G) Vendor Ops tests: bulk-assign, customer edit, duty caps & address visibility."""

from __future__ import annotations

import asyncio
import sqlite3
from pathlib import Path

import pytest

from app.core.errors import ConflictError, NotFoundError
from app.db import get_connection
from app.db_d1 import AsyncSqliteConn
from app.db_schema import reset_schema_cache
from app.services.vendor_service import VendorService

MIGRATIONS = Path(__file__).resolve().parents[1] / "src" / "app" / "db" / "migrations"


def _fresh_conn() -> AsyncSqliteConn:
    reset_schema_cache()
    raw = get_connection(":memory:")
    for sql_file in sorted(MIGRATIONS.glob("*.sql")):
        raw.executescript(sql_file.read_text(encoding="utf-8"))
    return AsyncSqliteConn(raw)


def _seed_vendor_and_team(conn: AsyncSqliteConn) -> None:
    raw = conn._conn
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at)"
        " VALUES ('v1', '+919800000001', 'Vendor One', 'vendor', 0, '2026-01-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at)"
        " VALUES ('v2', '+919800000002', 'Vendor Two', 'vendor', 0, '2026-01-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, name, on_duty, max_stops_per_shift, max_jars_per_shift)"
        " VALUES ('v1', 'Vendor One', 1, 30, 60)"
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, name, on_duty, max_stops_per_shift, max_jars_per_shift)"
        " VALUES ('v2', 'Vendor Two', 1, 20, 120)"
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id, created_at)"
        " VALUES ('r1', '+919811111111', 'Rider One', 'rider', 0, 'v1', '2026-01-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO rider_profile(user_id, duty_status)"
        " VALUES ('r1', 'on_duty')"
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id, created_via, created_by_vendor_id, created_at)"
        " VALUES ('c_vendor', '+919822222222', 'Shop A', 'user', 0, 'v1', 'vendor', 'v1', '2026-01-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id, created_via, created_at)"
        " VALUES ('c_app', '+919833333333', 'App User', 'user', 0, 'v1', 'app', '2026-01-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id, created_via, created_at)"
        " VALUES ('c_other', '+919844444444', 'Other User', 'user', 0, 'v2', 'app', '2026-01-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO addresses(id, user_id, label, formatted, pincode, created_at)"
        " VALUES ('a1', 'c_app', 'Home', '12 MG Road', '462001', '2026-01-01T00:00:00Z')"
    )
    raw.commit()


def test_profile_get_exposes_duty_caps_and_elevates_legacy_60() -> None:
    async def _run() -> None:
        conn = _fresh_conn()
        _seed_vendor_and_team(conn)
        svc = VendorService(conn)

        p1 = await svc.profile_get("v1")
        assert p1["max_stops_per_shift"] == 30
        assert p1["max_jars_per_shift"] == 250  # legacy 60 elevated to match dispatch_service

        p2 = await svc.profile_get("v2")
        assert p2["max_stops_per_shift"] == 20
        assert p2["max_jars_per_shift"] == 120

    asyncio.run(_run())


def test_bulk_assign_rider_and_load_counts() -> None:
    async def _run() -> None:
        conn = _fresh_conn()
        _seed_vendor_and_team(conn)
        from app.services.vendor._common import _today

        today = _today()
        raw = conn._conn
        raw.execute(
            "INSERT INTO routes(id, vendor_id, date)"
            " VALUES ('rt1', 'v1', ?)",
            (today,),
        )
        raw.execute(
            "INSERT INTO routes(id, vendor_id, date)"
            " VALUES ('rt2', 'v2', ?)",
            (today,),
        )
        raw.execute(
            "INSERT INTO stops(id, route_id, customer_id, seq, fulls_exp, empties_exp, status)"
            " VALUES ('s1', 'rt1', 'c_vendor', 1, 1, 0, 'pending'),"
            "        ('s2', 'rt1', 'c_app', 2, 1, 0, 'pending'),"
            "        ('s3', 'rt1', 'c_app', 3, 1, 0, 'done'),"
            "        ('s_other', 'rt2', 'c_other', 1, 1, 0, 'pending')"
        )
        raw.commit()

        svc = VendorService(conn)
        with pytest.raises(NotFoundError):
            await svc.bulk_assign_rider_to_stops("v1", ["s1", "s_other"], "r1")
        with pytest.raises(ConflictError):
            await svc.bulk_assign_rider_to_stops("v1", ["s1", "s3"], "r1")

        res = await svc.bulk_assign_rider_to_stops("v1", ["s1", "s2", "s1"], "r1")
        assert res["assigned_count"] == 2
        assert res["rider_id"] == "r1"

        riders = await svc.list_riders("v1")
        assert len(riders) == 1
        assert riders[0]["duty_status"] == "on_duty"
        assert riders[0]["active_stops"] == 2

        await svc.bulk_assign_rider_to_stops("v1", ["s1", "s2"], None)
        riders_after = await svc.list_riders("v1")
        assert riders_after[0]["active_stops"] == 0

    asyncio.run(_run())


def test_edit_customer_permissions_and_today_customers_address() -> None:
    async def _run() -> None:
        conn = _fresh_conn()
        _seed_vendor_and_team(conn)
        svc = VendorService(conn)

        # App customer: vendor can edit name + address + pincode, NOT phone.
        res_app = await svc.edit_customer(
            "v1",
            "c_app",
            {"name": "App User Updated", "address": "99 Lake View", "pincode": "462016"},
        )
        assert res_app["name"] == "App User Updated"
        assert res_app["address"] == "99 Lake View"
        assert res_app["pincode"] == "462016"

        with pytest.raises(ConflictError) as exc_info:
            await svc.edit_customer("v1", "c_app", {"phone": "+919855555555"})
        assert exc_info.value.details.get("code") == "CUSTOMER_MANAGED_BY_ADMIN"

        # Vendor-added customer: phone editable, duplicate phone rejected 409.
        with pytest.raises(ConflictError):
            await svc.edit_customer("v1", "c_vendor", {"phone": "+919833333333"})

        res_v = await svc.edit_customer(
            "v1",
            "c_vendor",
            {"name": "Shop A Plus", "phone": "+919866666666", "address": "Plot 5", "pincode": "462003"},
        )
        assert res_v["name"] == "Shop A Plus"
        assert res_v["phone"] == "+919866666666"

        # Foreign customer blocked.
        with pytest.raises(NotFoundError):
            await svc.edit_customer("v1", "c_other", {"name": "Sneaky"})

        # today_customers exposes updated address + pincode in single batch.
        tc = await svc.today_customers("v1")
        by_id = {c["customer_id"]: c for c in tc["customers"]}
        assert by_id["c_app"]["customer_name"] == "App User Updated"
        assert by_id["c_app"]["customer_address"] == "99 Lake View"
        assert by_id["c_app"]["customer_pincode"] == "462016"
        assert by_id["c_vendor"]["customer_name"] == "Shop A Plus"
        assert by_id["c_vendor"]["customer_address"] == "Plot 5"
        assert by_id["c_vendor"]["customer_pincode"] == "462003"

    asyncio.run(_run())
