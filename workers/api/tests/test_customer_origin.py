from __future__ import annotations

from datetime import datetime, timezone
from pathlib import Path

import pytest

from app.db import get_connection
from app.db_d1 import AsyncSqliteConn
from app.repositories.admin_read_repo import AdminReadRepo
from app.repositories.user_repo import UserRepo
from app.services.vendor_service import VendorService

API_ROOT = Path(__file__).resolve().parents[1]


def _make_db():
    c = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        c.executescript(p.read_text(encoding="utf-8"))
    return c


@pytest.mark.asyncio
async def test_customer_origin_persists_through_claim_and_admin_queries():
    raw = _make_db()
    conn = AsyncSqliteConn(raw)
    now = datetime.now(timezone.utc).isoformat()
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at) VALUES ('v1', '+919999000001', 'Vendor One', 'vendor', 0, ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, password_hash, assigned_vendor_id, is_offline_customer, created_at)"
        " VALUES ('u-app', '+919826000002', 'App Customer', 'user', 'pbkdf2$hash', 'v1', 0, ?)",
        (now,),
    )
    raw.commit()

    vsvc = VendorService(conn)
    added = await vsvc.add_customer(
        "v1",
        {
            "name": "Register Customer",
            "phone": "9826000001",
            "address": "12 Link Road",
            "pincode": "462001",
            "refill_paise": 2500,
            "container_paise": 3000,
            "opening_held": 2,
            "opening_dues_paise": 5000,
        },
    )
    cid = added["customer_id"]
    assert added["created_via"] == "vendor"
    assert added["created_by_vendor_id"] == "v1"

    # Vendor directory exposes permanent origin + offline state.
    vcusts = await vsvc.today_customers("v1")
    by_id = {c["customer_id"]: c for c in vcusts["customers"]}
    assert by_id[cid]["created_via"] == "vendor"
    assert by_id[cid]["is_vendor_created"] is True
    assert by_id[cid]["is_offline_customer"] is True
    assert by_id["u-app"]["created_via"] == "app"
    assert by_id["u-app"]["is_vendor_created"] is False

    # Customer later signs up on the mobile app: is_offline_customer flips to 0,
    # while created_via='vendor' and created_by_vendor_id='v1' remain immutable.
    await UserRepo(conn).claim_precreated_user(
        user_id=cid,
        name="Register Customer",
        password_hash="pbkdf2$new",
    )
    row = raw.execute(
        "SELECT is_offline_customer, created_via, created_by_vendor_id FROM users WHERE id = ?",
        (cid,),
    ).fetchone()
    assert row["is_offline_customer"] == 0
    assert row["created_via"] == "vendor"
    assert row["created_by_vendor_id"] == "v1"

    # AdminReadRepo filters & vendor_detail separate vendor-entered vs app customers.
    admin_repo = AdminReadRepo(conn)
    vendor_only, _ = await admin_repo.users_page(
        query="", role="user", suspended=None, source="vendor", limit=50, cursor=0,
    )
    assert [u["id"] for u in vendor_only] == [cid]
    assert vendor_only[0]["created_by_vendor_name"] == "Vendor One"

    app_only, _ = await admin_repo.users_page(
        query="", role="user", suspended=None, source="app", limit=50, cursor=0,
    )
    assert [u["id"] for u in app_only] == ["u-app"]

    vdetail = await admin_repo.vendor_detail("v1")
    assert vdetail is not None
    assert vdetail["customer_summary"] == {
        "total": 2,
        "vendor_entered": 1,
        "vendor_offline": 0,
        "vendor_claimed": 1,
        "app_assigned": 1,
    }
    # ADR-292: per-vendor 30d series present (empty here: no stops/counter sales).
    assert vdetail["daily_series"] == []
