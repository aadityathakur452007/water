"""ADR-305 regressions: single container SKU, vendor buy/sell pricing, margin, guardrails."""
from __future__ import annotations

import hashlib
import json
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))
if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))

from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402

NOW = datetime.now(timezone.utc).isoformat()
EXP = (datetime.now(timezone.utc) + timedelta(hours=2)).isoformat()


def _make_db():
    c = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        c.executescript(p.read_text(encoding="utf-8"))
    return c


def _seed_session(conn, uid: str, phone: str, name: str, role: str, tok: str, **extra) -> None:
    cols = {"id": uid, "phone": phone, "name": name, "role": role, "suspended": 0, "created_at": NOW}
    cols.update(extra)
    placeholders = ", ".join("?" for _ in cols)
    conn.execute(f"INSERT INTO users({', '.join(cols)}) VALUES ({placeholders})", tuple(cols.values()))
    conn.execute(
        "INSERT INTO sessions(id, user_id, token_hash, refresh_hash, role, device_fp,"
        " family_id, expires_at, created_at) VALUES (?, ?, ?, ?, ?, 'd', 'f', ?, ?)",
        (
            f"ses-{uid}",
            uid,
            hashlib.sha256(tok.encode()).hexdigest(),
            hashlib.sha256(f"r:{tok}".encode()).hexdigest(),
            role,
            EXP,
            NOW,
        ),
    )


@pytest.fixture()
def client():
    from fastapi.testclient import TestClient

    from app.api import deps as deps_mod
    from app.core import memo
    from app.main import create_app

    memo.invalidate("catalog")
    c = _make_db()
    deps_mod.set_test_connection(c)
    app = create_app()
    app.dependency_overrides[deps_mod.get_db] = lambda: c
    try:
        yield TestClient(app), c
    finally:
        memo.invalidate("catalog")
        deps_mod.set_test_connection(None)


def _h(tok: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {tok}"}


def test_refill_and_weekly_rejected_across_customer_endpoints(client):
    http, conn = client
    _seed_session(conn, "cust-r", "+919826100001", "Cust R", "user", "tok-cust-r")
    conn.execute(
        "INSERT INTO addresses(id, user_id, type, lat, lng, formatted, pincode, label,"
        " created_at) VALUES ('addr-r', 'cust-r', 'home', 23.25, 77.41,"
        " '10 MP Nagar', '462011', 'Home', ?)",
        (NOW,),
    )
    conn.commit()

    # Refill rejected on /quotes, /orders, /subscriptions
    rq = http.post(
        "/v1/quotes",
        headers=_h("tok-cust-r"),
        json={"items": [{"sku": "refill", "qty": 1}], "e": 0, "address_id": "addr-r", "window_start": EXP},
    )
    assert rq.status_code in (400, 422)

    ro = http.post(
        "/v1/orders",
        headers={**_h("tok-cust-r"), "Idempotency-Key": "ord-refill-reject"},
        json={
            "items": [{"sku": "refill", "qty": 1}],
            "e": 0,
            "address_id": "addr-r",
            "window_start": EXP,
            "quote_hash": "x",
            "quote_total": 2800,
            "quote_rate_version": "v1",
            "quote_expires_at": EXP,
            "payment_mode": "cod",
        },
    )
    assert ro.status_code in (400, 422)

    for bad_sched in ("weekly", "custom"):
        rs = http.post(
            "/v1/subscriptions",
            headers=_h("tok-cust-r"),
            json={"schedule_type": bad_sched, "sku_mix": "container", "qty_per_delivery": 1, "address_id": "addr-r"},
        )
        assert rs.status_code in (400, 422)

    rs_refill = http.post(
        "/v1/subscriptions",
        headers=_h("tok-cust-r"),
        json={"schedule_type": "daily", "sku_mix": "refill", "qty_per_delivery": 1, "address_id": "addr-r"},
    )
    assert rs_refill.status_code in (400, 422)


def test_vendor_guardrails_existing_phone_and_admin_rate_lock(client):
    http, conn = client
    _seed_session(conn, "v-guard", "+919826100002", "Vend G", "vendor", "tok-vg")
    conn.execute("INSERT INTO vendor_profile(user_id, active, on_duty) VALUES ('v-guard', 1, 1)")
    _seed_session(
        conn,
        "u-app",
        "+919826100003",
        "Shodasha App User",
        "user",
        "tok-uapp",
        created_via="app",
        assigned_vendor_id="v-guard",
    )
    _seed_session(conn, "u-unassigned", "+919826100004", "Other App User", "user", "tok-uother", created_via="app")
    conn.commit()

    # Vendor cannot onboard any phone that already exists in Shodasha (409)
    for dup_phone in ("9826100003", "+919826100004"):
        r = http.post(
            "/v1/vendor/customers",
            headers=_h("tok-vg"),
            json={"name": "Try Claim", "phone": dup_phone, "container_paise": 3500},
        )
        assert r.status_code == 409, r.text

    # Vendor cannot change rates of a Shodasha-acquired customer (403 RATE_MANAGED_BY_ADMIN)
    r_rate = http.patch(
        "/v1/vendor/customers/u-app/rate",
        headers=_h("tok-vg"),
        json={"container_paise": 3600},
    )
    assert r_rate.status_code == 403, r_rate.text
    assert "RATE_MANAGED_BY_ADMIN" in json.dumps(r_rate.json())

    # Vendor CAN onboard a fresh customer and update that vendor-created customer's rate
    r_add = http.post(
        "/v1/vendor/customers",
        headers=_h("tok-vg"),
        json={
            "name": "Offline Cust",
            "phone": "9826100005",
            "container_paise": 3200,
            "start_subscription": True,
            "schedule_type": "alternate",
            "sub_qty": 1,
        },
    )
    assert r_add.status_code == 201, r_add.text
    off_id = r_add.json()["customer_id"]

    r_ok = http.patch(
        f"/v1/vendor/customers/{off_id}/rate",
        headers=_h("tok-vg"),
        json={"container_paise": 3500},
    )
    assert r_ok.status_code == 200, r_ok.text
    assert r_ok.json()["container_paise"] == 3500


def test_admin_vendor_pricing_reprice_reconciliation_and_payout(client):
    http, conn = client
    _seed_session(conn, "adm-1", "+919826100010", "Admin One", "admin", "tok-adm")
    conn.execute("INSERT INTO zones(id, pincodes) VALUES ('z-p', '462016')")
    conn.commit()

    # Invalid buy > sell rejected
    r_bad = http.post(
        "/v1/admin/vendors",
        headers=_h("tok-adm"),
        json={
            "name": "Bad Price Vend",
            "phone": "9826100011",
            "zone_id": "z-p",
            "vendor_buy_paise": 3500,
            "customer_sell_paise": 3000,
        },
    )
    assert r_bad.status_code in (400, 422)

    # Valid vendor create with custom buy=2200, sell=3200 (margin=1000)
    r_v = http.post(
        "/v1/admin/vendors",
        headers=_h("tok-adm"),
        json={
            "name": "Fair Price Vend",
            "phone": "9826100012",
            "zone_id": "z-p",
            "vendor_buy_paise": 2200,
            "customer_sell_paise": 3200,
            "auto_verify": True,
        },
    )
    assert r_v.status_code in (200, 201), r_v.text
    v_data = r_v.json()
    vid = v_data["id"]
    assert v_data["vendor_buy_paise"] == 2200
    assert v_data["customer_sell_paise"] == 3200
    assert v_data["margin_paise"] == 1000

    # Shodasha app customer + address + pending COD order + delivered UPI/COD orders
    _seed_session(
        conn,
        "u-sho",
        "+919826100013",
        "Shodasha Buyer",
        "user",
        "tok-usho",
        created_via="app",
        assigned_vendor_id=vid,
    )
    conn.execute(
        "INSERT INTO addresses(id, user_id, type, lat, lng, formatted, pincode, label,"
        " created_at) VALUES ('addr-sho', 'u-sho', 'home', 23.25, 77.41,"
        " '22 Arera', '462016', 'Home', ?)",
        (NOW,),
    )
    # Vendor-entered customer whose custom ₹36 rate must stay untouched on vendor reprice
    _seed_session(
        conn,
        "u-vcust",
        "+919826100014",
        "Vendor Cust",
        "user",
        "tok-uvcust",
        created_via="vendor",
        assigned_vendor_id=vid,
    )
    conn.execute(
        "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise, container_paise, updated_at)"
        " VALUES (?, 'u-vcust', 3600, 3600, ?)",
        (vid, NOW),
    )
    conn.commit()

    # Catalog shows only container at ₹32 (3200)
    cat = http.get("/v1/catalog", headers=_h("tok-usho")).json()
    assert not cat.get("supports_refill", False)
    assert [(s["id"], s["price_paise"]) for s in cat["skus"]] == [("container", 3200)]

    # Place a pending COD order for 2 containers @ 3200 (sell=6400, buy=4400, margin=2000)
    q = http.post(
        "/v1/quotes",
        headers=_h("tok-usho"),
        json={"items": [{"sku": "container", "qty": 2}], "e": 0, "address_id": "addr-sho", "window_start": EXP},
    ).json()
    assert q["water_bill"] == 6400

    o = http.post(
        "/v1/orders",
        headers={**_h("tok-usho"), "Idempotency-Key": "ord-sho-1"},
        json={
            "items": [{"sku": "container", "qty": 2}],
            "e": 0,
            "address_id": "addr-sho",
            "window_start": EXP,
            "quote_hash": q["quote_hash"],
            "quote_total": q["total"],
            "quote_rate_version": q["rate_version"],
            "quote_expires_at": EXP,
            "payment_mode": "cod",
        },
    )
    assert o.status_code in (200, 201), o.text
    oid = o.json()["id"]
    row_ord = conn.execute(
        "SELECT water_bill, vendor_buy_paise, platform_margin_paise FROM orders WHERE id = ?",
        (oid,),
    ).fetchone()
    assert row_ord["water_bill"] == 6400
    assert row_ord["vendor_buy_paise"] == 4400
    assert row_ord["platform_margin_paise"] == 2000

    # Admin reprices vendor to buy=2300, sell=3500 (margin=1200) -> reprices pending COD order for u-sho
    r_patch = http.patch(
        f"/v1/admin/vendors/{vid}/pricing",
        headers=_h("tok-adm"),
        json={"vendor_buy_paise": 2300, "customer_sell_paise": 3500},
    )
    assert r_patch.status_code == 200, r_patch.text
    assert r_patch.json()["repriced_orders"] == 1

    row_ord2 = conn.execute(
        "SELECT water_bill, total, vendor_buy_paise, platform_margin_paise FROM orders WHERE id = ?",
        (oid,),
    ).fetchone()
    assert row_ord2["water_bill"] == 7000
    assert row_ord2["vendor_buy_paise"] == 4600
    assert row_ord2["platform_margin_paise"] == 2400

    # Vendor-entered customer still keeps ₹36 (3600)
    cat_vc = http.get("/v1/catalog", headers=_h("tok-uvcust")).json()
    assert [(s["id"], s["price_paise"]) for s in cat_vc["skus"]] == [("container", 3600)]

    # Mark order delivered + completed stop today so reconciliation & payout math can be verified
    today = ist_today_iso()
    conn.execute("UPDATE orders SET state = 'delivered', payment_status = 'paid_cash' WHERE id = ?", (oid,))
    conn.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('rt-p', ?, ?, 'z-p', 'active')",
        (today, vid),
    )
    conn.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp,"
        " version, status) VALUES ('st-cod', 'rt-p', ?, 'u-sho', 1, 2, 0, 1, 'done')",
        (oid,),
    )
    # Also add a delivered UPI order (1 jar, sell=3500, buy=2300, margin=1200)
    conn.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, water_bill, deposit_due, cap_charge,"
        " total, vendor_buy_paise, platform_margin_paise, payment_mode, payment_status, state, window_start,"
        " idempotency_key, payload_hash, quote_hash, quote_rate_version, created_at)"
        " VALUES ('ord-upi', 'u-sho', 'addr-sho', '[{\"sku\":\"container\",\"qty\":1}]', 1, 0, 3500, 0, 0,"
        " 3500, 2300, 1200, 'upi', 'paid_upi', 'delivered', ?, 'k-upi', 'p', 'q', 'v1', ?)",
        (NOW, NOW),
    )
    conn.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp,"
        " version, status) VALUES ('st-upi', 'rt-p', 'ord-upi', 'u-sho', 2, 1, 0, 1, 'done')",
    )
    conn.commit()

    recon = http.get(f"/v1/admin/reconciliation?date={today}", headers=_h("tok-adm")).json()
    assert recon["platform_margin_today_paise"] == 3600  # 2400 COD + 1200 UPI
    assert recon["vendor_buy_today_paise"] == 6900       # 4600 COD + 2300 UPI
    assert recon["margin_owed_today_paise"] == 2400      # COD margin collected by vendor

    per_stop_fee = conn.execute(
        "SELECT per_stop_fee FROM vendor_profile WHERE user_id = ?", (vid,)
    ).fetchone()["per_stop_fee"]
    pay = http.post(
        "/v1/admin/payouts/generate",
        headers=_h("tok-adm"),
        json={"vendor_id": vid, "period": today[:7]},
    )
    assert pay.status_code in (200, 201), pay.text
    row_p = pay.json()
    # 2 stops * per_stop_fee + upi_vendor_buy(2300) gross; deductions = cod_margin_paise(2400)
    assert row_p["gross_fee"] == 2 * int(per_stop_fee) + 2300
    assert row_p["deductions"] == 2400
    assert row_p["net"] == (2 * int(per_stop_fee) + 2300) - 2400
