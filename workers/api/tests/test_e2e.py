"""E4 backend E2E: full order lifecycle through the REAL app (main.create_app).

Covers user-flows.md flow 1 (first order) + flow 5 (payment) end to end:
otp start->verify->me, address, quote, order create (201 + deposit math),
COD confirm -> dues, admin-assign, vendor triple + PoD -> delivered,
ledger/dues/reconcile consistency, second order -> cancel (void + reversal),
plus ssdlc abuse cases (cross-user 404, tampered total, double-cancel).

Patterns reused from test_auth.py (FakeVerifier), test_orders.py (quote-bound
payload builder), test_payments.py (_rzp kit), test_vendor.py (session
seed shape). Only new file: this one.

Deviations (no HTTP path exists in v1, driven direct-DB and noted):
- placed->accepted->picked->packed and assigned->dispatched go through
  OrderRepo.transition: no API endpoint exposes accept/pick/pack/dispatch.
- payments router calls module-global get_provider() directly (not Depends),
  so the live provider is patched at app.api.v1.payments.get_provider with
  dummy keys + stubbed Orders API; auth uses Depends(get_verifier) so
  dependency_overrides applies there.
"""

import hashlib
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))
if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))

from app.adapters.firebase import UnauthError  # noqa: E402
from app.db import get_connection, init_schema  # noqa: E402

MIGRATIONS = [
    "002_auth.sql",
    "003_addresses.sql",
    "004_orders.sql",
    "005_payments.sql",
    "006_aftermath.sql",
    "007_ops.sql",
    "010_config_audit.sql",
    "011_port.sql",  # full address-format columns (repo INSERT requires them)
    "015_pod_otp.sql",
    "019_rate_counters.sql",
    "020_user_email.sql",
    "022_vendor_leaves_and_sub_cancel.sql",
    "026_user_password.sql",
    "027_pod_otp_lifecycle.sql",
    "028_p0_money_monthly.sql",
    "029_p0_correctness.sql",
]

USER_PHONE = "+919876543210"
USER2_PHONE = "+919876543211"
VENDOR_PHONE = "+919876543212"
ADMIN_PHONE = "+919876543213"
WINDOW = "2026-10-01T08:00:00+00:00"
FUTURE = (datetime.now(timezone.utc) + timedelta(days=365)).isoformat()
NOW = datetime.now(timezone.utc).isoformat()


class FakeVerifier:
    """Maps id_token -> claims; unknown token -> 401 (mirrors test_auth.py)."""

    def __init__(self, mapping):
        self.mapping = mapping

    def verify_id_token(self, token: str) -> dict:
        if token not in self.mapping:
            raise UnauthError("Invalid session.", {})
        return dict(self.mapping[token])


@pytest.fixture()
def client(monkeypatch):
    from fastapi.testclient import TestClient

    from _rzp import real_provider
    from app.adapters.firebase import get_verifier
    from app.api import deps as deps_mod
    from app.api.v1 import payments as payments_mod
    from app.main import create_app

    c = get_connection(":memory:")
    for name in MIGRATIONS:
        c.executescript((API_ROOT / "src" / "app" / "db" / "migrations" / name).read_text())
    init_schema(c)  # config/audit_log shape (admin writes audit)
    c.commit()

    deps_mod.set_test_connection(c)  # belt-and-braces alongside the override
    provider = real_provider(monkeypatch)
    monkeypatch.setattr(payments_mod, "get_provider", lambda: provider)

    app = create_app()
    app.dependency_overrides[deps_mod.get_db] = lambda: c
    app.dependency_overrides[get_verifier] = lambda: FakeVerifier(
        {
            "good-user": {"uid": "fake-uid-user", "phone_number": USER_PHONE},
            "good-user2": {"uid": "fake-uid-user2", "phone_number": USER2_PHONE},
        }
    )
    try:
        yield TestClient(app), c
    finally:
        deps_mod.set_test_connection(None)


def _auth(token):
    return {"Authorization": f"Bearer {token}"}


def _quote_payload(address_id):
    return {
        "items": [{"sku": "container", "qty": 2}],
        "e": 0,
        "address_id": address_id,
        "window_start": WINDOW,
    }


def _order_payload(quote, address_id, mode="cod"):
    return {
        "items": [{"sku": "container", "qty": 2}],
        "e": 0,
        "address_id": address_id,
        "window_start": WINDOW,
        "quote_hash": quote["quote_hash"],
        "quote_total": quote["total"],
        "quote_rate_version": "v1",
        "quote_expires_at": (datetime.now(timezone.utc) + timedelta(minutes=15)).isoformat(),
        "payment_mode": mode,
    }


async def _seed_admin_vendor(conn):
    """Direct-DB seed: zone + vendor/admin users + sessions (no HTTP path)."""
    from app.db_d1 import AsyncSqliteConn  # noqa: E402
    from app.services.dispatch_service import ensure_profile  # noqa: E402

    conn.execute("INSERT INTO zones(id, name, pincodes, active) VALUES ('z1', 'Z1', '560001', 1)")
    for uid, phone, role in (
        ("vendor-1", VENDOR_PHONE, "vendor"),
        ("admin-1", ADMIN_PHONE, "admin"),
    ):
        conn.execute(
            "INSERT INTO users(id, phone, name, role, language, kyc_status, suspended, created_at)"
            " VALUES (?, ?, ?, ?, 'hi', 'verified', 0, ?)",
            (uid, phone, role.title(), role, NOW),
        )
        conn.execute(
            "INSERT INTO sessions(id, user_id, token_hash, refresh_hash, role, device_fp,"
            " family_id, expires_at, created_at) VALUES (?, ?, ?, ?, ?, 'd', 'f', ?, ?)",
            (
                f"ses-{uid}", uid,
                hashlib.sha256(f"tok-{uid}".encode()).hexdigest(),
                hashlib.sha256(f"r:tok-{uid}".encode()).hexdigest(),
                role, FUTURE, FUTURE,
            ),
        )
    conn.execute("INSERT INTO vendor_zones(vendor_id, zone_id, priority) VALUES ('vendor-1', 'z1', 0)")
    await ensure_profile(AsyncSqliteConn(conn), "vendor-1")
    conn.commit()


async def _drive_to(conn, order_id, *states):
    from app.db_d1 import AsyncSqliteConn  # noqa: E402
    from app.repositories.order_repo import OrderRepo  # noqa: E402

    repo = OrderRepo(AsyncSqliteConn(conn))
    for to in states:
        await repo.transition(order_id, to, {"id": "admin-1", "role": "admin"}, "e2e drive")


async def test_e2e_full_lifecycle(client):
    http, conn = client

    # (1) password register -> login -> me ------------------------------------
    password = "correct-horse-9"
    r = http.post(
        "/v1/auth/user/register",
        json={"name": "E2E User", "email": "e2e@example.com",
              "phone": USER_PHONE, "password": password,
              "device": {"id": "dev-e2e"}},
    )
    assert r.status_code == 200, r.text
    assert http.post(
        "/v1/auth/otp/start", json={"phone": USER_PHONE}
    ).json()["error"]["code"] == "OTP_RETIRED"
    r = http.post(
        "/v1/auth/user/login",
        json={"phone": USER_PHONE, "password": password,
              "device": {"id": "dev-e2e"}},
    )
    assert r.status_code == 200, r.text
    user_tok = r.json()["access_token"]
    assert r.json()["role"] == "user"
    me = http.get("/v1/auth/me", headers=_auth(user_tok))
    assert me.status_code == 200, me.text
    user_id = me.json()["user"]["id"]
    assert me.json()["user"]["phone"] == USER_PHONE
    assert me.json()["ledger_summary"] == {
        "held": 0, "deposit_paid": 0, "deposit_refunded": 0, "dues": 0,
    }

    # (2) address create -------------------------------------------------------
    r = http.post(
        "/v1/addresses",
        json={"type": "home", "lat": 12.9716, "lng": 77.5946, "pincode": "560001"},
        headers=_auth(user_tok),
    )
    assert r.status_code == 201, r.text
    address_id = r.json()["id"]

    # (3) 048 single-container quote: 2 containers (6000) + 0 deposit = 6000 ------
    quote = http.post("/v1/quotes", json=_quote_payload(address_id)).json()
    assert (quote["water_bill"], quote["deposit_due"], quote["total"]) == (6000, 0, 6000)

    # (4) order create: 201 + server-frozen totals, no deposit ledger ------
    r = http.post(
        "/v1/orders", json=_order_payload(quote, address_id),
        headers={**_auth(user_tok), "Idempotency-Key": "e2e-o1"},
    )
    assert r.status_code == 201, r.text
    order = r.json()
    assert (order["state"], order["total"]) == ("placed", 6000)
    assert (order["water_bill"], order["deposit_due"]) == (6000, 0)
    oid = order["id"]
    me = http.get("/v1/auth/me", headers=_auth(user_tok)).json()
    assert me["ledger_summary"]["deposit_paid"] == 0

    # (5) COD confirm -> dues --------------------------------------------------
    r = http.post(f"/v1/orders/{oid}/cod-confirm", headers=_auth(user_tok))
    assert r.status_code == 200, r.text
    assert r.json()["payment_status"] == "unpaid" and r.json()["dues"] == 6000
    assert http.get("/v1/billing/dues", headers=_auth(user_tok)).json()["dues"] == 6000
    inv = http.get(f"/v1/invoices/{oid}", headers=_auth(user_tok)).json()
    assert inv["total"] == 6000 and inv["amount_due"] == 6000

    # (6) admin seed direct-DB -> assign to vendor ------------------------------
    await _seed_admin_vendor(conn)
    await _drive_to(conn, oid, "accepted", "picked", "packed")
    r = http.post(
        f"/v1/admin/orders/{oid}/assign", json={"vendor_id": "vendor-1"},
        headers=_auth("tok-admin-1"),
    )
    assert r.status_code == 200, r.text
    stop_id = r.json()["stop_id"]
    assert r.json()["version"] == 1

    # (7) vendor triple + PoD -> delivered --------------------------------------
    r = http.post(
        f"/v1/vendor/stops/{stop_id}/triple",
        json={"fulls_given": 2, "empties_back": 1, "cash": 0, "upi": 0,
              "caps_missing": 0, "version": 1},
        headers={**_auth("tok-vendor-1"), "Idempotency-Key": "e2e-triple-1"},
    )
    assert r.status_code == 200, r.text
    assert r.json()["status"] == "done"
    await _drive_to(conn, oid, "dispatched")
    from app.db_d1 import AsyncSqliteConn  # noqa: E402
    from app.services.dispatch_service import set_delivery_window  # noqa: E402

    await set_delivery_window(AsyncSqliteConn(conn), stop_id)
    detail = http.get(f"/v1/orders/{oid}", headers=_auth(user_tok)).json()
    assert detail["delivery_otp_state"] == "active", detail
    assert detail["delivery_otp_expires_at"]
    code = detail["delivery_otp"]
    r = http.post(
        f"/v1/vendor/stops/{stop_id}/pod",
        json={"delivery_otp": code, "seal_ok": True},
        headers=_auth("tok-vendor-1"),
    )
    assert r.status_code == 200, r.text
    detail = http.get(f"/v1/orders/{oid}", headers=_auth(user_tok)).json()
    assert detail["state"] == "delivered"
    assert detail["bill"]["total"] == 6000

    # (8) ledger/dues/reconcile consistent ---------------------------------------
    me = http.get("/v1/auth/me", headers=_auth(user_tok)).json()["ledger_summary"]
    assert (me["held"], me["deposit_paid"], me["deposit_refunded"]) == (1, 0, 0)
    inv = http.get(f"/v1/invoices/{oid}", headers=_auth(user_tok)).json()
    assert inv["water_bill"] + inv["deposit_due"] + inv["cap_charge"] - inv["paid"] == inv["amount_due"]
    assert inv["amount_due"] == 6000  # COD unpaid: bill = water+deposit-payments
    dues = http.get("/v1/billing/dues", headers=_auth(user_tok)).json()
    assert dues["dues"] == 6000
    assert any(line["order_id"] == oid and line["due"] == 6000 for line in dues["lines"])
    rec = http.get("/v1/admin/reconciliation", headers=_auth("tok-admin-1")).json()
    assert rec["jars_out"] == me["held"] == 1
    assert rec["deposit_liability"] == me["deposit_paid"] - me["deposit_refunded"] == 0
    assert rec["dues_receivable"] == 6000

    # (9) second order -> cancel -> void. The user is now assigned to
    # vendor-1 (refill off by default since 046), so this order is container.
    quote2 = http.post(
        "/v1/quotes",
        json={"items": [{"sku": "container", "qty": 2}], "e": 0,
              "address_id": address_id, "window_start": WINDOW},
        headers=_auth(user_tok),
    ).json()
    payload2 = _order_payload(quote2, address_id)
    payload2["items"] = [{"sku": "container", "qty": 2}]
    r = http.post(
        "/v1/orders", json=payload2,
        headers={**_auth(user_tok), "Idempotency-Key": "e2e-o2"},
    )
    assert r.status_code == 201, r.text
    oid2 = r.json()["id"]
    r = http.post(
        f"/v1/orders/{oid2}/cancel", json={"reason": "changed mind"},
        headers={**_auth(user_tok), "Idempotency-Key": "e2e-c1"},
    )
    assert r.status_code == 200, r.text
    cancelled = r.json()
    assert cancelled == {
        "order_id": oid2, "state": "cancelled", "bill_total": 0,
        "deposit_reversed": 0, "refund": None,  # unpaid COD: void, no refund row
    }
    me = http.get("/v1/auth/me", headers=_auth(user_tok)).json()["ledger_summary"]
    assert (me["deposit_paid"], me["deposit_refunded"]) == (0, 0)
    rec = http.get("/v1/admin/reconciliation", headers=_auth("tok-admin-1")).json()
    assert rec["deposit_liability"] == 0

    # (10) abuse ------------------------------------------------------------------
    # cross-user read: not-yours == not-found (no oracle)
    r = http.post(
        "/v1/auth/user/register",
        json={"name": "E2E Other", "phone": "+919876543211",
              "password": password, "device": {"id": "dev-e2e-2"}},
    )
    assert r.status_code == 200, r.text
    r = http.post(
        "/v1/auth/user/login",
        json={"phone": "+919876543211", "password": password,
              "device": {"id": "dev-e2e-2"}},
    )
    assert r.status_code == 200, r.text
    user2_tok = r.json()["access_token"]
    assert http.get(f"/v1/orders/{oid}", headers=_auth(user2_tok)).status_code == 404
    # tampered total: server recomputes the quote, client echo is rejected
    bad = dict(payload2)
    bad["quote_total"] = 1
    r = http.post(
        "/v1/orders", json=bad,
        headers={**_auth(user_tok), "Idempotency-Key": "e2e-tamper"},
    )
    assert r.status_code == 409, r.text
    assert r.json()["error"]["code"] == "STALE_QUOTE"
    # double-cancel: same key replays the single outcome, zero new writes
    again = http.post(
        f"/v1/orders/{oid2}/cancel", json={"reason": "changed mind"},
        headers={**_auth(user_tok), "Idempotency-Key": "e2e-c1"},
    )
    assert again.status_code == 200, again.text
    assert again.json() == cancelled  # identical outcome, zero new writes
    assert conn.execute(
        "SELECT COUNT(*) c FROM refunds WHERE order_id = ?", (oid2,)
    ).fetchone()["c"] == 0
    other_key = http.post(
        f"/v1/orders/{oid2}/cancel", json={"reason": "other reason"},
        headers={**_auth(user_tok), "Idempotency-Key": "e2e-c2"},
    )
    assert other_key.status_code == 409, other_key.text
    assert other_key.json()["error"]["code"] == "ALREADY_CANCELLED"
    assert other_key.json()["error"]["details"]["bill_total"] == 0
