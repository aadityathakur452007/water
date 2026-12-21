from __future__ import annotations

import hashlib
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

from app.core.errors import ConflictError, ValidationError
from app.db import get_connection
from app.db_d1 import AsyncSqliteConn
from app.jobs.scheduler import run_due_subscriptions
from app.services.subscription_service import SubscriptionService
from app.services.vendor_service import VendorService

API_ROOT = Path(__file__).resolve().parents[1]


def _make_db():
    c = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        c.executescript(p.read_text(encoding="utf-8"))
    return c


def _seed_vendor(raw, vid: str, phone: str, name: str, tok: str) -> None:
    now = datetime.now(timezone.utc).isoformat()
    exp = (datetime.now(timezone.utc) + timedelta(hours=1)).isoformat()
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at) VALUES (?, ?, ?, 'vendor', 0, ?)",
        (vid, phone, name, now),
    )
    raw.execute(
        "INSERT INTO sessions(id, user_id, token_hash, refresh_hash, role, device_fp,"
        " family_id, expires_at, created_at) VALUES (?, ?, ?, ?, 'vendor', 'd', 'f', ?, ?)",
        (f"ses-{vid}", vid, hashlib.sha256(tok.encode()).hexdigest(),
         hashlib.sha256(f"r:{tok}".encode()).hexdigest(), exp, now),
    )
    # This fixture exercises refill pricing math, so its vendors explicitly
    # support refill (the 046 default for new profiles is refill-off).
    raw.execute(
        "INSERT INTO vendor_profile(user_id, supports_refill) VALUES (?, 1)", (vid,),
    )
    raw.commit()


@pytest.mark.asyncio
async def test_vendor_add_customer_rates_and_ssdlc_guards():
    raw = _make_db()
    conn = AsyncSqliteConn(raw)
    _seed_vendor(raw, "v1", "+919826011111", "Vendor One", "tok-v1")
    _seed_vendor(raw, "v2", "+919826022222", "Vendor Two", "tok-v2")
    svc = VendorService(conn)

    # Reject repeating / dummy Indian numbers
    for bad_phone in ("9999999999", "8888888888", "9876543210", "5123456789"):
        with pytest.raises(ValidationError):
            await svc.add_customer("v1", {"name": "Bad Phone", "phone": bad_phone})

    # Reject out-of-bounds rates (< ₹20 or > ₹100)
    with pytest.raises(ValidationError):
        await svc.add_customer("v1", {
            "name": "Low Rate", "phone": "9826054321", "container_paise": 1900,
        })
    with pytest.raises(ValidationError):
        await svc.add_customer("v1", {
            "name": "High Rate", "phone": "9826054321", "container_paise": 10100,
        })

    # Happy path: onboard paper-register customer with ₹32 container + held=2 + dues=₹150 + sub
    created = await svc.add_customer("v1", {
        "name": "Rajesh Sharma",
        "phone": "9826012345",
        "address": "14 Arera Colony",
        "pincode": "462016",
        "container_paise": 3200,
        "opening_held": 2,
        "opening_dues_paise": 15000,
        "start_subscription": True,
        "schedule_type": "daily",
        "sub_qty": 2,
        "sub_sku_mix": "container",
    })
    cid = created["customer_id"]
    assert created["container_paise"] == 3200
    assert created["subscription_id"] is not None

    # Duplicate / existing customer onboarding blocked for ALL vendors (409 Conflict)
    with pytest.raises(ConflictError):
        await svc.add_customer("v2", {"name": "Steal", "phone": "9826012345"})
    with pytest.raises(ConflictError):
        await svc.add_customer("v1", {"name": "Duplicate", "phone": "9826012345"})
    with pytest.raises(ConflictError):
        await svc.set_customer_rate("v2", cid, 3000)

    # Vendor customer directory lists new customer with custom rate & opening khata
    listed = await svc.today_customers("v1")
    row = next(c for c in listed["customers"] if c["customer_id"] == cid)
    assert row["container_paise"] == 3200
    assert row["has_custom_rate"] is True
    assert row["held"] == 2
    assert row["dues"] == 15000

    # Subscription estimate & daily scheduler use custom ₹32 rate (2 jars × ₹32 = ₹64/day, ₹1920/mo)
    est = await SubscriptionService(conn).estimate_first_cycle(cid, 2, "container", "daily")
    assert est["water_bill"] == 6400
    assert est["monthly_estimate_paise"] == 6400 * 30

    sub_row = raw.execute("SELECT next_run FROM subscriptions WHERE id = ?", (created["subscription_id"],)).fetchone()
    run = await run_due_subscriptions(conn, sub_row["next_run"])
    assert len(run["created"]) == 1
    assert run["created"][0]["total"] == 6400


@pytest.mark.asyncio
async def test_vendor_added_customer_syncs_when_customer_registers():
    from app.services.auth_helpers import AccountExistsError
    from app.services.auth_service import AuthService

    raw = _make_db()
    conn = AsyncSqliteConn(raw)
    _seed_vendor(raw, "v1", "+919826011111", "Vendor One", "tok-v1")
    svc = VendorService(conn)
    auth = AuthService(conn)

    created = await svc.add_customer("v1", {
        "name": "Meera Patel",
        "phone": "9826077777",
        "address": "22 Shahpura",
        "pincode": "462039",
        "refill_paise": 2600,
        "container_paise": 3100,
        "opening_held": 3,
        "opening_dues_paise": 9000,
        "start_subscription": True,
        "schedule_type": "daily",
        "sub_qty": 1,
    })
    cid = created["customer_id"]

    # Customer later creates their own app account with the same phone.
    reg = await auth.user_register(
        name="Meera P",
        phone="9826077777",
        email="meera@example.com",
        password="StrongPassword123!",
        device_id="dev-meera-1",
    )
    assert reg["user_id"] == cid
    me = await auth.me(cid)
    assert me["user"]["assigned_vendor_id"] == "v1"
    assert me["user"]["name"] == "Meera P"
    assert me["addresses_count"] == 1
    assert me["ledger_summary"]["held"] == 3
    assert me["ledger_summary"]["dues"] == 9000

    # Existing address, subscription, custom rate, and ledger remain linked to the same user id.
    addr_count = raw.execute(
        "SELECT COUNT(*) FROM addresses WHERE user_id = ?", (cid,)
    ).fetchone()[0]
    sub_count = raw.execute(
        "SELECT COUNT(*) FROM subscriptions WHERE user_id = ? AND schedule_type = 'daily'",
        (cid,),
    ).fetchone()[0]
    rate_row = raw.execute(
        "SELECT refill_paise, container_paise FROM vendor_customer_rates WHERE customer_id = ?",
        (cid,),
    ).fetchone()
    assert addr_count == 1
    assert sub_count == 1
    assert rate_row["container_paise"] == 3100

    # Password login works, and duplicate registration is now blocked with AccountExistsError.
    login = await auth.user_login("9826077777", "StrongPassword123!", "dev-meera-2")
    assert login["user_id"] == cid
    with pytest.raises(AccountExistsError):
        await auth.user_register(
            name="Meera Dup",
            phone="9826077777",
            email="",
            password="StrongPassword123!",
            device_id="dev-meera-3",
        )
