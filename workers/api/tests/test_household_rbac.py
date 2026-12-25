"""Comprehensive unit, security, concurrency, and RBAC tests for Customer Household RBAC."""

from __future__ import annotations

import asyncio
import datetime as _dt
import json
import sys
from pathlib import Path

import pytest
from starlette.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.adapters import sms as sms_mod  # noqa: E402
from app.adapters.sms import FakeSmsProvider  # noqa: E402
from app.api import auth_deps  # noqa: E402
from app.api.deps import get_db_conn  # noqa: E402
from app.core import edge_bloom, edge_cache  # noqa: E402
from app.core.passwords import hash_password  # noqa: E402
from app.services.auth_helpers import hash_token  # noqa: E402
from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.jobs import scheduler as sched_mod  # noqa: E402
from app.main import create_app  # noqa: E402
from app.services.auth_service import AuthService, reset_rate_limits  # noqa: E402
from app.services.household_service import (  # noqa: E402
    HouseholdCapReachedError,
    HouseholdPhoneConflictError,
    HouseholdRejoinCooldownError,
    HouseholdService,
)

MIGRATIONS_DIR = API_ROOT / "src" / "app" / "db" / "migrations"


@pytest.fixture(autouse=True)
def _isolated_caches():
    reset_rate_limits()
    reset_schema_cache()
    auth_deps.reset_session_cache()
    edge_cache.clear()
    edge_bloom.reset_bloom_cache()
    yield
    reset_rate_limits()
    reset_schema_cache()
    auth_deps.reset_session_cache()
    edge_cache.clear()
    edge_bloom.reset_bloom_cache()


def _setup_app(*, skip_demo: bool = True):
    c = get_connection(":memory:")
    for path in sorted(MIGRATIONS_DIR.glob("*.sql")):
        if skip_demo and path.name in ("009_demo.sql", "011_port.sql"):
            continue
        c.executescript(path.read_text(encoding="utf-8"))
    c.commit()
    ac = AsyncSqliteConn(c)
    app = create_app()
    app.dependency_overrides[get_db_conn] = lambda: ac
    return c, ac, TestClient(app)


async def _seed_user(
    ac: AsyncSqliteConn,
    *,
    uid: str,
    phone: str,
    name: str,
    role: str = "user",
    created_via: str = "app",
    assigned_vendor_id: str | None = None,
    daily_jar_limit: int | None = None,
    password: str = "WaterPass123!",
    created_at: str | None = None,
) -> None:
    pw_hash = await hash_password(password)
    ts = created_at or _dt.datetime.now(_dt.timezone.utc).isoformat()
    await ac.execute(
        "INSERT INTO users(id, phone, name, password_hash, role, created_via, assigned_vendor_id, daily_jar_limit, created_at)"
        " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
        (uid, phone, name, pw_hash, role, created_via, assigned_vendor_id, daily_jar_limit if daily_jar_limit is not None else 10, ts),
    )
    if role == "user":
        await ac.execute(
            "INSERT OR IGNORE INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues, advance_paise)"
            " VALUES (?, 0, 0, 0, 0, 0)",
            (uid,),
        )
    ac.commit()


async def _issue_token(ac: AsyncSqliteConn, uid: str, *, jti_suffix: str) -> str:
    access_token = f"tok_{uid}_{jti_suffix}"
    token_hash = hash_token(access_token)
    refresh_hash = hash_token(f"ref_{uid}_{jti_suffix}")
    now = _dt.datetime.now(_dt.timezone.utc)
    exp = (now + _dt.timedelta(days=7)).isoformat()
    await ac.execute(
        "INSERT INTO sessions(id, user_id, family_id, token_hash, refresh_hash, expires_at, created_at)"
        " VALUES (?, ?, ?, ?, ?, ?, ?)",
        (f"sess_{uid}_{jti_suffix}", uid, f"fam_{uid}", token_hash, refresh_hash, exp, now.isoformat()),
    )
    ac.commit()
    return access_token


@pytest.mark.asyncio
async def test_edge_bloom_math_privacy_dirty_tail_and_rebuild():
    _, ac, _ = _setup_app()
    assert edge_bloom.BLOOM_BITS == 1_440_000
    assert edge_bloom.BLOOM_PROBES == 10

    pepper = b"test-pepper-key-32-bytes-long-ok"
    bitset = bytearray(edge_bloom.BLOOM_BYTES)
    inserted = {f"+919800{idx:06d}" for idx in range(2000)}
    for ph in inserted:
        edge_bloom.bloom_add(bitset, pepper, ph)
    for ph in inserted:
        assert edge_bloom.bloom_contains(bitset, pepper, ph)

    # Empirical false positive rate well below 0.1% (<0.002 safety bound)
    false_positives = 0
    for idx in range(5000):
        probe_phone = f"+917700{idx:06d}"
        if edge_bloom.bloom_contains(bitset, pepper, probe_phone):
            false_positives += 1
    assert (false_positives / 5000.0) < 0.002

    # Serialized snapshot must contain zero raw phone numbers
    await _seed_user(ac, uid="u_bloom_1", phone="+919911223344", name="Bloom One")
    snap = await edge_bloom.rebuild_snapshot(ac)
    assert snap is not None
    serialized = edge_bloom._serialize_snapshot(snap)
    assert "+919911223344" not in serialized
    assert "9911223344" not in serialized

    # Dirty-tail guarantee: insert a user AFTER snap.built_at without updating L1 bitset -> zero false negatives
    future_ts = (_dt.datetime.now(_dt.timezone.utc) + _dt.timedelta(seconds=2)).isoformat()
    await _seed_user(ac, uid="u_bloom_tail", phone="+919911223399", name="Dirty Tail", created_at=future_ts)
    assert await edge_bloom.phone_exists_or_live_invite(ac, "+919911223399") is True

    # Deleted user disappears once snapshot rebuilds
    await ac.execute("DELETE FROM users WHERE id = 'u_bloom_tail'")
    ac.commit()
    await edge_bloom.rebuild_snapshot(ac)
    assert await edge_bloom.phone_exists_or_live_invite(ac, "+919911223399") is False


@pytest.mark.asyncio
async def test_uniform_409_conflict_across_all_roles_anti_enumeration_and_invite_onboarding(monkeypatch):
    _, ac, client = _setup_app()
    fake_sms = FakeSmsProvider()
    monkeypatch.setattr(sms_mod, "get_sms_provider", lambda _s=None: fake_sms)

    await _seed_user(ac, uid="v1", phone="+919000000001", name="Vendor V1", role="vendor")
    await _seed_user(ac, uid="r1", phone="+919000000002", name="Rider R1", role="rider")
    await _seed_user(ac, uid="a1", phone="+919000000003", name="Admin A1", role="admin")
    await _seed_user(ac, uid="cust_app", phone="+919000000004", name="App Cust", role="user", created_via="app")
    await _seed_user(
        ac,
        uid="cust_vendor",
        phone="+919000000005",
        name="Vendor Added Head",
        role="user",
        created_via="vendor",
        assigned_vendor_id="v1",
        daily_jar_limit=6,
    )
    await _seed_user(ac, uid="head_other", phone="+919000000006", name="Other Head", role="user")
    await _seed_user(ac, uid="head_1", phone="+919000000010", name="Main Head", role="user")

    head_tok = await _issue_token(ac, "head_1", jti_suffix="1")
    other_head_tok = await _issue_token(ac, "head_other", jti_suffix="1")

    # Reserve a phone in another household first
    r_other = client.post(
        "/v1/household/invites",
        headers={"Authorization": f"Bearer {other_head_tok}"},
        json={"phone": "+919000000099", "role": "receiver"},
    )
    assert r_other.status_code == 201

    # Every conflicted phone MUST return the exact same 409 role-blind message
    conflicted = [
        "+919000000010",  # Head's own phone
        "+919000000004",  # Existing app customer
        "+919000000005",  # Existing vendor-added customer
        "+919000000001",  # Vendor
        "+919000000002",  # Rider
        "+919000000003",  # Admin
        "+919000000099",  # Pending invite in another household
    ]
    bodies = set()
    for ph in conflicted:
        reset_rate_limits()
        await ac.execute("DELETE FROM rate_counters")
        ac.commit()
        resp = client.post(
            "/v1/household/invites",
            headers={"Authorization": f"Bearer {head_tok}"},
            json={"phone": ph, "role": "receiver"},
        )
        assert resp.status_code == 409, f"Expected 409 for {ph}, got {resp.status_code}: {resp.text}"
        payload = resp.json()
        assert payload["error"]["code"] == "HOUSEHOLD_PHONE_CONFLICT"
        bodies.add(payload["error"]["message"])
    assert bodies == {"This phone number already exists or cannot be added."}

    # Create valid invite for brand-new phone -> pending_invite
    reset_rate_limits()
    await ac.execute("DELETE FROM rate_counters")
    ac.commit()
    inv_resp = client.post(
        "/v1/household/invites",
        headers={"Authorization": f"Bearer {head_tok}"},
        json={"phone": "+919111222333", "role": "manager"},
    )
    assert inv_resp.status_code == 201
    inv_data = inv_resp.json()
    invite_id = inv_data["invite"]["id"]
    assert inv_data["slots_used"] == 2
    assert inv_data["slots_remaining"] == 3

    # Anti-enumeration OTP start: identical 200 payload for unknown vs invited phone, SMS only sent for real invite
    start_unknown = client.post("/v1/auth/household-invite/otp/start", json={"phone": "+919444555666"})
    assert start_unknown.status_code == 200
    assert len(fake_sms.sent) == 0

    start_invited = client.post("/v1/auth/household-invite/otp/start", json={"phone": "+919111222333"})
    assert start_invited.status_code == 200
    assert start_unknown.json().keys() == start_invited.json().keys()
    assert len(fake_sms.sent) == 1
    otp_code = fake_sms.sent[-1]["code"]

    # Mandatory password: short password fails cleanly without consuming invite
    bad_pw = client.post(
        "/v1/auth/household-invite/otp/verify",
        json={
            "phone": "+919111222333",
            "code": otp_code,
            "name": "Asha Member",
            "password": "short",
            "device": {"id": "dev-asha-1"},
        },
    )
    assert bad_pw.status_code in (400, 422)

    # Valid password succeeds -> user created with created_via='household_invite', role remains pending_invite until Accept
    ok_verify = client.post(
        "/v1/auth/household-invite/otp/verify",
        json={
            "phone": "+919111222333",
            "code": otp_code,
            "name": "Asha Member",
            "password": "AshaStrongPass1!",
            "device": {"id": "dev-asha-1"},
        },
    )
    assert ok_verify.status_code == 200
    verify_body = ok_verify.json()
    member_tok = verify_body["access_token"]
    assert verify_body["pending_invite"]["id"] == invite_id

    # Before tapping Accept Invite: member has role='pending_invite' and cannot view orders
    hh_before = client.get("/v1/household", headers={"Authorization": f"Bearer {member_tok}"})
    assert hh_before.status_code == 200
    assert hh_before.json()["role"] == "pending_invite"
    assert client.get("/v1/orders", headers={"Authorization": f"Bearer {member_tok}"}).status_code == 403

    # Explicit consent: Accept Invite promotes member -> manager on Head's entity
    acc_resp = client.post(
        f"/v1/household/invites/{invite_id}/accept",
        headers={"Authorization": f"Bearer {member_tok}"},
    )
    assert acc_resp.status_code == 200
    assert acc_resp.json()["role"] == "manager"

    me_after = client.get("/v1/auth/me", headers={"Authorization": f"Bearer {member_tok}"})
    assert me_after.status_code == 200
    assert me_after.json()["household"]["role"] == "manager"
    assert me_after.json()["household"]["entity_user_id"] == "head_1"


@pytest.mark.asyncio
async def test_invite_rate_limits_rejoin_cooldown_churn_and_concurrent_cap():
    _, ac, client = _setup_app()
    await _seed_user(ac, uid="head_race", phone="+919200000001", name="Race Head", role="user")
    svc = HouseholdService(ac)

    # Concurrent spike: 8 simultaneous invites on same household -> max 4 non-head slots admitted
    reset_rate_limits()
    await ac.execute("UPDATE config SET value = '20' WHERE key = 'household_daily_invite_limit'")
    ac.commit()

    results = await asyncio.gather(
        *[
            svc.create_invite(head_user_id="head_race", raw_phone=f"+91920000100{i}", role="receiver")
            for i in range(8)
        ],
        return_exceptions=True,
    )
    successes = [r for r in results if isinstance(r, dict)]
    cap_errors = [r for r in results if isinstance(r, HouseholdCapReachedError)]
    assert len(successes) == 4
    assert len(cap_errors) == 4

    view = await svc.get_view({"id": "head_race", "actor_user_id": "head_race", "household_role": "head"})
    assert view["slots_used"] == 5
    assert view["slots_remaining"] == 0

    # 5/day Head invite rate limit check on a fresh Head
    await _seed_user(ac, uid="head_rate", phone="+919200000002", name="Rate Head", role="user")
    rate_tok = await _issue_token(ac, "head_rate", jti_suffix="1")
    await ac.execute("UPDATE config SET value = '5' WHERE key = 'household_daily_invite_limit'")
    ac.commit()
    reset_rate_limits()
    for i in range(5):
        # Invite then immediately cancel first 4 so slot cap isn't hit before daily cap 5/5
        r = client.post(
            "/v1/household/invites",
            headers={"Authorization": f"Bearer {rate_tok}"},
            json={"phone": f"+91920000200{i}", "role": "receiver"},
        )
        assert r.status_code == 201
        if i < 4:
            inv_id = r.json()["invite"]["id"]
            assert client.delete(
                f"/v1/household/invites/{inv_id}",
                headers={"Authorization": f"Bearer {rate_tok}"},
            ).status_code == 200
    r_sixth = client.post(
        "/v1/household/invites",
        headers={"Authorization": f"Bearer {rate_tok}"},
        json={"phone": "+919200002009", "role": "receiver"},
    )
    assert r_sixth.status_code == 429

    # Decline + 7-day rejoin cooldown + eligible rejoin
    await _seed_user(ac, uid="head_cd", phone="+919200000003", name="Cooldown Head", role="user")
    reset_rate_limits()
    inv_cd = await svc.create_invite(head_user_id="head_cd", raw_phone="+919200003001", role="receiver")
    inv_cd_id = inv_cd["invite"]["id"]
    await _seed_user(
        ac,
        uid="invitee_cd",
        phone="+919200003001",
        name="Cooldown Invitee",
        role="user",
        created_via="household_invite",
    )
    await ac.execute("UPDATE household_members SET member_user_id = 'invitee_cd' WHERE id = ?", (inv_cd_id,))
    ac.commit()

    await svc.decline_invite(actor_user_id="invitee_cd", invite_id=inv_cd_id)
    with pytest.raises(HouseholdRejoinCooldownError):
        await svc.create_invite(head_user_id="head_cd", raw_phone="+919200003001", role="receiver")

    # Age cooldown past 7 days -> eligible rejoin succeeds for clean household_invite user
    expired_cd = (_dt.datetime.now(_dt.timezone.utc) - _dt.timedelta(days=1)).isoformat()
    await ac.execute("UPDATE household_members SET cooldown_until = ? WHERE id = ?", (expired_cd, inv_cd_id))
    ac.commit()
    reinvite = await svc.create_invite(head_user_id="head_cd", raw_phone="+919200003001", role="manager")
    assert reinvite["invite"]["role"] == "manager"

    # If a former member has a standalone order, rejoin MUST return uniform conflict instead
    await ac.execute("UPDATE household_members SET status = 'left' WHERE id = ?", (reinvite["invite"]["id"],))
    await ac.execute(
        "INSERT INTO addresses(id, user_id, type, label, lat, lng, formatted, pincode, serviceable, created_at)"
        " VALUES ('addr_cd', 'invitee_cd', 'home', 'Own Home', 23.2599, 77.4126, '10 Main Rd', '462011', 1, datetime('now'))"
    )
    ac.commit()
    with pytest.raises(HouseholdPhoneConflictError):
        await svc.create_invite(head_user_id="head_cd", raw_phone="+919200003001", role="receiver")


@pytest.mark.asyncio
async def test_rbac_matrix_custom_vendor_rate_redaction_and_actor_attribution():
    _, ac, client = _setup_app()
    now_utc = _dt.datetime.now(_dt.timezone.utc)
    today = ist_today_iso()
    old_day = (now_utc - _dt.timedelta(days=5)).isoformat()

    # Vendor + Vendor-added Head with custom vendor_customer_rates & daily_jar_limit=6
    await _seed_user(ac, uid="v1", phone="+919300000001", name="Vendor V1", role="vendor")
    await ac.execute("INSERT INTO vendor_profile(user_id, active, review_hold) VALUES ('v1', 1, 0)")
    await _seed_user(
        ac,
        uid="head_v",
        phone="+919300000002",
        name="Vendor Head",
        role="user",
        created_via="vendor",
        assigned_vendor_id="v1",
        daily_jar_limit=6,
    )
    await ac.execute(
        "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise, container_paise, updated_at)"
        " VALUES ('v1', 'head_v', 4200, 4200, ?)",
        (now_utc.isoformat(),),
    )
    await ac.execute(
        "INSERT INTO addresses(id, user_id, type, label, lat, lng, formatted, pincode, serviceable, created_at)"
        " VALUES ('addr_h1', 'head_v', 'home', 'Head Home', 23.2599, 77.4126, '42 Lake Rd', '462011', 1, ?)",
        (now_utc.isoformat(),),
    )
    await ac.execute(
        "INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, schedule_type, status, billing_mode, payment_method)"
        " VALUES ('sub_h1', 'head_v', 'addr_h1', 2, 'container', 'daily', 'active', 'per_delivery', 'cod')"
    )
    await ac.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge, total,"
        " payment_mode, payment_status, delivery_otp, state, window_start, window_end, idempotency_key, created_at)"
        " VALUES ('ord_today', 'head_v', 'addr_h1', '[]', 2, 0, 0, 8400, 0, 0, 8400,"
        " 'cod', 'unpaid', '4821', 'dispatched', ?, ?, 'k_today', ?)",
        (f"{today}T07:00:00+05:30", f"{today}T09:00:00+05:30", now_utc.isoformat()),
    )
    await ac.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge, total,"
        " payment_mode, payment_status, state, window_start, window_end, idempotency_key, created_at)"
        " VALUES ('ord_old', 'head_v', 'addr_h1', '[]', 1, 0, 0, 4200, 0, 0, 4200,"
        " 'cod', 'paid_cash', 'delivered', '2020-01-01T07:00:00+05:30', '2020-01-01T09:00:00+05:30', 'k_old', ?)",
        (old_day,),
    )
    ac.commit()

    svc = HouseholdService(ac)
    mgr_inv = await svc.create_invite(head_user_id="head_v", raw_phone="+919300000003", role="manager")
    rcv_inv = await svc.create_invite(head_user_id="head_v", raw_phone="+919300000004", role="receiver")
    await _seed_user(ac, uid="mgr_1", phone="+919300000003", name="Manager One", created_via="household_invite")
    await _seed_user(ac, uid="rcv_1", phone="+919300000004", name="Receiver One", created_via="household_invite")
    await ac.execute("UPDATE household_members SET member_user_id = 'mgr_1' WHERE id = ?", (mgr_inv["invite"]["id"],))
    await ac.execute("UPDATE household_members SET member_user_id = 'rcv_1' WHERE id = ?", (rcv_inv["invite"]["id"],))
    ac.commit()
    await svc.accept_invite(actor_user_id="mgr_1", invite_id=mgr_inv["invite"]["id"])
    await svc.accept_invite(actor_user_id="rcv_1", invite_id=rcv_inv["invite"]["id"])

    head_tok = await _issue_token(ac, "head_v", jti_suffix="1")
    mgr_tok = await _issue_token(ac, "mgr_1", jti_suffix="1")
    rcv_tok = await _issue_token(ac, "rcv_1", jti_suffix="1")

    # 1. Manager RBAC: allowed quote/order/skip/address-read/support, denied wallet/address-write/sub-create/household
    quote_r = client.post(
        "/v1/quotes",
        headers={"Authorization": f"Bearer {mgr_tok}"},
        json={
            "items": [{"sku": "container", "qty": 2}],
            "e": 0,
            "address_id": "addr_h1",
            "window_start": f"{today}T10:00:00+05:30",
        },
    )
    assert quote_r.status_code == 200, quote_r.text
    quote_json = quote_r.json()
    assert quote_json["water_bill"] == 8400  # Head's custom Rs 42 rate * 2

    ord_r = client.post(
        "/v1/orders",
        headers={"Authorization": f"Bearer {mgr_tok}", "Idempotency-Key": "mgr-order-1"},
        json={
            "items": [{"sku": "container", "qty": 2}],
            "e": 0,
            "address_id": "addr_h1",
            "window_start": f"{today}T10:00:00+05:30",
            "quote_hash": quote_json["quote_hash"],
            "quote_total": quote_json["total"],
            "quote_rate_version": quote_json["rate_version"],
            "quote_expires_at": quote_json["expires_at"],
            "payment_mode": "cod",
        },
    )
    assert ord_r.status_code == 201, ord_r.text
    created_order = ord_r.json()
    assert created_order["user_id"] == "head_v"
    assert created_order["actor_user_id"] == "mgr_1"
    assert created_order["water_bill"] == 8400

    # Order event attribution stores mgr_1 as actor_id on the placed event
    ev_row = (await ac.execute(
        "SELECT actor_id FROM order_events WHERE order_id = ? AND to_state = 'placed' LIMIT 1",
        (created_order["id"],),
    )).fetchone()
    assert ev_row is not None and ev_row["actor_id"] == "mgr_1"

    # Manager daily_jar_limit allowance reflects Head's entity allowance (6 limit)
    alw = client.get("/v1/orders/daily-allowance", headers={"Authorization": f"Bearer {mgr_tok}"})
    assert alw.status_code == 200
    assert alw.json()["daily_limit"] == 6

    # Manager can view addresses and skip today's subscription delivery
    assert client.get("/v1/addresses", headers={"Authorization": f"Bearer {mgr_tok}"}).status_code == 200
    skip_r = client.post(
        "/v1/subscriptions/sub_h1/skips",
        headers={"Authorization": f"Bearer {mgr_tok}"},
        json={"date": today},
    )
    assert skip_r.status_code == 201, skip_r.text

    # Manager denied Head-only endpoints (403 HOUSEHOLD_FORBIDDEN)
    for method, path, body in [
        ("POST", "/v1/addresses", {"type": "home", "label": "X", "formatted": "Road 1", "pincode": "462011"}),
        ("GET", "/v1/ledger/me", None),
        ("GET", "/v1/billing/dues", None),
        ("GET", "/v1/payments/me", None),
        ("GET", "/v1/invoices/ord_today", None),
        ("POST", "/v1/subscriptions", {"address_id": "addr_h1", "qty": 1, "sku_mix": "container", "schedule_type": "daily", "payment_method": "cod"}),
        ("POST", "/v1/household/invites", {"phone": "+919300000099", "role": "receiver"}),
    ]:
        r = client.request(method, path, headers={"Authorization": f"Bearer {mgr_tok}"}, json=body)
        assert r.status_code == 403, f"Manager should be 403 on {method} {path}, got {r.status_code}: {r.text}"
        assert r.json()["error"]["code"] == "HOUSEHOLD_FORBIDDEN"

    # 2. Receiver RBAC: sees today's orders redacted, confirms delivery with actor_id attribution, denied writes/old orders
    rcv_list = client.get("/v1/orders", headers={"Authorization": f"Bearer {rcv_tok}"})
    assert rcv_list.status_code == 200
    ids = {o["id"] for o in rcv_list.json()["data"]}
    assert "ord_today" in ids
    assert "ord_old" not in ids
    today_item = next(o for o in rcv_list.json()["data"] if o["id"] == "ord_today")
    assert today_item["water_bill"] is None
    assert today_item["total"] is None
    assert today_item["delivery_otp"] == "4821"

    assert client.get("/v1/orders/ord_old", headers={"Authorization": f"Bearer {rcv_tok}"}).status_code == 403
    assert client.get("/v1/orders/ord_today/tracking", headers={"Authorization": f"Bearer {rcv_tok}"}).status_code == 200

    conf_r = client.post(
        "/v1/orders/ord_today/confirm-delivery",
        headers={"Authorization": f"Bearer {rcv_tok}"},
        json={"received": True},
    )
    assert conf_r.status_code == 200
    conf_ev = (await ac.execute(
        "SELECT actor_id, to_state FROM order_events WHERE order_id = 'ord_today' ORDER BY created_at DESC LIMIT 1",
    )).fetchone()
    assert conf_ev is not None and conf_ev["actor_id"] == "rcv_1" and conf_ev["to_state"] == "delivered"

    # Manager can file a complaint on the delivered order (audit_log actor = mgr_1)
    comp_r = client.post(
        "/v1/complaints",
        headers={"Authorization": f"Bearer {mgr_tok}"},
        json={"order_id": "ord_today", "reason_code": "late_delivery", "text": "Seal check"},
    )
    assert comp_r.status_code == 201, comp_r.text
    comp_aud = (await ac.execute(
        "SELECT actor FROM audit_log WHERE entity = 'complaints' AND entity_id = ?",
        (comp_r.json()["id"],),
    )).fetchone()
    assert comp_aud is not None and comp_aud["actor"] == "mgr_1"

    # Receiver subscriptions redacted
    rcv_subs = client.get("/v1/subscriptions", headers={"Authorization": f"Bearer {rcv_tok}"})
    assert rcv_subs.status_code == 200
    sub0 = rcv_subs.json()["data"][0]
    assert sub0.get("due_today_paise") is None
    assert sub0.get("monthly_estimate_paise") is None
    assert sub0.get("container_paise") is None

    # Receiver denied manager & head endpoints
    for method, path, body in [
        ("POST", "/v1/quotes", {"items": [{"sku": "container", "qty": 1}], "e": 0, "address_id": "addr_h1", "window_start": f"{today}T10:00:00+05:30"}),
        ("GET", "/v1/orders/summary", None),
        ("GET", "/v1/orders/stats", None),
        ("GET", "/v1/addresses", None),
        ("GET", "/v1/complaints", None),
        ("GET", "/v1/ledger/me", None),
        ("POST", "/v1/subscriptions/sub_h1/skips", {"date": today}),
    ]:
        r = client.request(method, path, headers={"Authorization": f"Bearer {rcv_tok}"}, json=body)
        assert r.status_code == 403, f"Receiver should be 403 on {method} {path}, got {r.status_code}"

    # Verify Head still has full access to summary & ledger
    assert client.get("/v1/ledger/me", headers={"Authorization": f"Bearer {head_tok}"}).status_code == 200


@pytest.mark.asyncio
async def test_session_cache_write_fence_revocation_deletion_and_admin_cascade(monkeypatch):
    monkeypatch.setenv("AUTH_SESSION_CACHE_TTL_S", "10")
    _, ac, client = _setup_app()
    await _seed_user(ac, uid="admin_1", phone="+919400000001", name="Admin", role="admin")
    await _seed_user(ac, uid="head_1", phone="+919400000002", name="Head", role="user")

    svc = HouseholdService(ac)
    inv_m = await svc.create_invite(head_user_id="head_1", raw_phone="+919400000003", role="manager")
    inv_r = await svc.create_invite(head_user_id="head_1", raw_phone="+919400000004", role="receiver")
    await _seed_user(ac, uid="mem_m", phone="+919400000003", name="Mem M", created_via="household_invite")
    await _seed_user(ac, uid="mem_r", phone="+919400000004", name="Mem R", created_via="household_invite")
    await ac.execute("UPDATE household_members SET member_user_id = 'mem_m' WHERE id = ?", (inv_m["invite"]["id"],))
    await ac.execute("UPDATE household_members SET member_user_id = 'mem_r' WHERE id = ?", (inv_r["invite"]["id"],))
    ac.commit()
    await svc.accept_invite(actor_user_id="mem_m", invite_id=inv_m["invite"]["id"])
    await svc.accept_invite(actor_user_id="mem_r", invite_id=inv_r["invite"]["id"])

    head_tok = await _issue_token(ac, "head_1", jti_suffix="1")
    mgr_tok = await _issue_token(ac, "mem_m", jti_suffix="1")
    rcv_tok = await _issue_token(ac, "mem_r", jti_suffix="1")
    adm_tok = await _issue_token(ac, "admin_1", jti_suffix="1")

    # Populate 10s _session_cache for mem_m and mem_r
    assert client.get("/v1/orders/summary", headers={"Authorization": f"Bearer {mgr_tok}"}).status_code == 200
    assert client.get("/v1/orders", headers={"Authorization": f"Bearer {rcv_tok}"}).status_code == 200
    assert len(auth_deps._session_cache) >= 2

    # Downgrade mem_m -> receiver: MUST revoke cached session immediately via write-fence + _session_cache eviction
    patch_r = client.patch(
        f"/v1/household/members/{inv_m['invite']['id']}/role",
        headers={"Authorization": f"Bearer {head_tok}"},
        json={"role": "receiver"},
    )
    assert patch_r.status_code == 200
    # Cached old manager token is immediately 401 inside 10s TTL window
    assert client.get("/v1/orders/summary", headers={"Authorization": f"Bearer {mgr_tok}"}).status_code == 401

    # Fresh session reflects downgraded role (403 on summary)
    mgr_tok2 = await _issue_token(ac, "mem_m", jti_suffix="2")
    assert client.get("/v1/orders/summary", headers={"Authorization": f"Bearer {mgr_tok2}"}).status_code == 403

    # Head account deletion is blocked while active members remain
    del_blocked = client.post(
        "/v1/account/deletion-request",
        headers={"Authorization": f"Bearer {head_tok}"},
    )
    assert del_blocked.status_code == 409
    assert del_blocked.json()["error"]["details"].get("code") == "HOUSEHOLD_MEMBERS_ACTIVE"

    # Admin user-detail exposes household block with active members
    adm_detail = client.get("/v1/admin/users/head_1/detail", headers={"Authorization": f"Bearer {adm_tok}"})
    assert adm_detail.status_code == 200
    hh_detail = adm_detail.json()["household"]
    assert hh_detail["role"] == "head"
    assert len(hh_detail["members"]) == 2

    # Admin suspending Head cascades session revocation + household write-fence to all active members
    susp = client.post(
        "/v1/admin/users/head_1/suspend",
        headers={"Authorization": f"Bearer {adm_tok}"},
        json={"reason": "Abuse check", "level": "suspend"},
    )
    assert susp.status_code == 200
    assert susp.json()["household_members_revoked"] == 2
    assert client.get("/v1/orders", headers={"Authorization": f"Bearer {rcv_tok}"}).status_code == 401
    assert client.get("/v1/orders", headers={"Authorization": f"Bearer {mgr_tok2}"}).status_code == 401

    # Scheduler expires stale pending_invite rows cleanly
    await ac.execute("INSERT INTO users(id, phone, name, role, created_at) VALUES ('h_exp', '+919400000099', 'Exp Head', 'user', datetime('now'))")
    hh_exp = await svc._repo.get_or_create_household("h_exp")
    past_iso = (_dt.datetime.now(_dt.timezone.utc) - _dt.timedelta(hours=2)).isoformat()
    await ac.execute(
        "INSERT INTO household_members(id, household_id, head_user_id, invited_phone, role, status, invited_by_user_id, invite_expires_at, created_at, updated_at)"
        " VALUES ('hm_exp', ?, 'h_exp', '+919400000088', 'receiver', 'pending_invite', 'h_exp', ?, datetime('now'), datetime('now'))",
        (hh_exp["id"], past_iso),
    )
    ac.commit()
    sched_res = await sched_mod.run_all(ac)
    assert sched_res["household_invites_expired"] >= 1
    row_after = (await ac.execute("SELECT status FROM household_members WHERE id = 'hm_exp'")).fetchone()
    assert row_after["status"] == "expired"
