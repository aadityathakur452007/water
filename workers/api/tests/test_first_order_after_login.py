"""First-login -> catalog -> quote -> order -> list regression chain.

Covers the "first order after sign-in fails, refetch works" report from the
backend side: a brand-new password user (no ledger/address/rates rows) must
be able to read the authed catalog, get a Bearer quote carrying
``rate_version``, create the order, and see it in ``GET /orders`` — plus the
no-refill vendor variant (custom container-only catalog, refill rejected).
"""
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))
if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))

from app.services import pricing  # noqa: E402

PHONE = "+919876543299"
WINDOW = "2026-10-01T08:00:00+00:00"
NOW = datetime.now(timezone.utc).isoformat()


@pytest.fixture()
def client():
    from fastapi.testclient import TestClient

    from app.api import deps as deps_mod
    from app.db import get_connection
    from app.main import create_app

    c = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        c.executescript(p.read_text(encoding="utf-8"))
    c.commit()

    deps_mod.set_test_connection(c)
    app = create_app()
    app.dependency_overrides[deps_mod.get_db] = lambda: c
    try:
        yield TestClient(app), c
    finally:
        deps_mod.set_test_connection(None)


def _auth(token):
    return {"Authorization": f"Bearer {token}"}


def _register_login(http, phone=PHONE):
    r = http.post(
        "/v1/auth/user/register",
        json={
            "name": "First Order User",
            "email": "first@example.com",
            "phone": phone,
            "password": "correct-horse-9",
            "device": {"id": "dev-first"},
        },
    )
    assert r.status_code == 200, r.text
    r = http.post(
        "/v1/auth/user/login",
        json={
            "phone": phone,
            "password": "correct-horse-9",
            "device": {"id": "dev-first"},
        },
    )
    assert r.status_code == 200, r.text
    return r.json()["access_token"]


def _address(http, token):
    r = http.post(
        "/v1/addresses",
        json={"type": "home", "lat": 12.9716, "lng": 77.5946, "pincode": "560001"},
        headers=_auth(token),
    )
    assert r.status_code == 201, r.text
    return r.json()["id"]


def _quote_order(http, token, address_id, sku, qty, idem):
    quote = http.post(
        "/v1/quotes",
        json={
            "items": [{"sku": sku, "qty": qty}],
            "e": 0,
            "address_id": address_id,
            "window_start": WINDOW,
        },
        headers=_auth(token),
    )
    assert quote.status_code == 200, quote.text
    q = quote.json()
    r = http.post(
        "/v1/orders",
        json={
            "items": [{"sku": sku, "qty": qty}],
            "e": 0,
            "address_id": address_id,
            "window_start": WINDOW,
            "quote_hash": q["quote_hash"],
            "quote_total": q["total"],
            "quote_rate_version": q["rate_version"],
            "quote_expires_at": q["expires_at"],
            "payment_mode": "cod",
        },
        headers={**_auth(token), "Idempotency-Key": idem},
    )
    return q, r


def test_first_login_catalog_quote_order_list(client):
    http, _conn = client
    token = _register_login(http)

    # Authed catalog: private/no-store, container-only base rate (no vendor
    # assigned yet; refill is off by default since 046).
    r = http.get("/v1/catalog", headers=_auth(token))
    assert r.status_code == 200, r.text
    assert "private" in r.headers.get("cache-control", "")
    assert [s["price_paise"] for s in r.json()["skus"]] == [3000]

    address_id = _address(http, token)
    q, r = _quote_order(http, token, address_id, "refill", 2, "first-order-1")
    assert q["rate_version"] == pricing.RATE_VERSION
    assert q["total"] == 5600
    assert r.status_code == 201, r.text
    order_id = r.json()["id"]

    listed = http.get("/v1/orders?limit=10", headers=_auth(token))
    assert listed.status_code == 200, listed.text
    ids = [o["id"] for o in listed.json()["data"]]
    assert order_id in ids


def test_no_refill_vendor_custom_rates_first_order(client):
    http, conn = client
    conn.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at)"
        " VALUES ('vendor-nr', '+919876543298', 'No Refill Vendor', 'vendor', 0, ?)",
        (NOW,),
    )
    conn.execute(
        "INSERT INTO vendor_profile(user_id, supports_refill) VALUES ('vendor-nr', 0)"
    )
    conn.commit()

    token = _register_login(http)
    me = http.get("/v1/auth/me", headers=_auth(token)).json()
    user_id = me["user"]["id"]
    conn.execute(
        "UPDATE users SET assigned_vendor_id = 'vendor-nr' WHERE id = ?", (user_id,)
    )
    conn.execute(
        "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise,"
        " container_paise, updated_at) VALUES ('vendor-nr', ?, 2500, 3200, ?)",
        (user_id, NOW),
    )
    conn.commit()

    # Authed catalog for this customer: container only, at the custom price.
    r = http.get("/v1/catalog", headers=_auth(token))
    assert r.status_code == 200, r.text
    skus = {s["id"]: s["price_paise"] for s in r.json()["skus"]}
    assert skus == {"container": 3200}

    address_id = _address(http, token)

    # Refill is rejected for a supports_refill=0 vendor.
    _q, r = _quote_order(http, token, address_id, "refill", 1, "nr-refill-1")
    assert r.status_code == 400, r.text
    assert r.json()["error"]["details"]["code"] == "VENDOR_NO_REFILL"

    # Container at the custom rate succeeds on the first attempt.
    q, r = _quote_order(http, token, address_id, "container", 1, "nr-cont-1")
    assert q["total"] == 3200
    assert r.status_code == 201, r.text


def test_rate_version_round_trips_through_order(client, monkeypatch):
    http, _conn = client
    monkeypatch.setattr(pricing, "RATE_VERSION", "v2")
    token = _register_login(http)
    address_id = _address(http, token)

    q, r = _quote_order(http, token, address_id, "refill", 1, "rv-v2-1")
    assert q["rate_version"] == "v2"
    assert r.status_code == 201, r.text
