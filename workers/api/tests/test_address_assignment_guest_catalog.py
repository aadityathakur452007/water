"""Regression tests for WS-B (REQ-A10): address-save assignment, guest /catalog?pincode=, and unassigned queue."""

from __future__ import annotations

import datetime as _dt
import importlib.util
import sys
from pathlib import Path

from starlette.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api.auth_deps import get_current_user  # noqa: E402
from app.api.deps import get_db_conn  # noqa: E402
from app.api.v1 import addresses as addr_mod, catalog as cat_mod  # noqa: E402
from app.api.v1.admin import _common as admin_common  # noqa: E402
from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.main import create_app  # noqa: E402


def _setup_db():
    reset_schema_cache()
    raw = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        if p.name == "009_demo.sql":
            continue
        raw.executescript(p.read_text(encoding="utf-8"))

    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    today = ist_today_iso()
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('adm-1', '+919900000199', 'Admin', 'admin', ?)",
        (now,),
    )
    # Zone 1 covers two comma-space pincodes: 462001, 462002
    raw.execute(
        "INSERT INTO zones(id, name, pincodes, active) VALUES ('z1', 'MP Nagar', '462001, 462002', 1)"
    )
    # Vendor A (busy: 2 stops today), price 3200
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('v-busy', '+919900000101', 'Vendor Busy', 'vendor', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, active, on_duty, review_hold, vendor_buy_paise, customer_sell_paise)"
        " VALUES ('v-busy', 1, 1, 0, 2300, 3200)"
    )
    raw.execute("INSERT INTO vendor_zones(vendor_id, zone_id, priority) VALUES ('v-busy', 'z1', 1)")
    raw.execute("INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('rt-busy', ?, 'v-busy', 'z1', 'active')", (today,))
    raw.execute(
        "INSERT INTO stops(id, route_id, seq, fulls_exp, status) VALUES ('s-b1', 'rt-busy', 1, 2, 'pending'), ('s-b2', 'rt-busy', 2, 2, 'pending')"
    )

    # Vendor B (on approved leave today, 0 stops), price 2900 -> must be skipped!
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('v-leave', '+919900000102', 'Vendor Leave', 'vendor', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, active, on_duty, review_hold, vendor_buy_paise, customer_sell_paise)"
        " VALUES ('v-leave', 1, 1, 0, 2300, 2900)"
    )
    raw.execute("INSERT INTO vendor_zones(vendor_id, zone_id, priority) VALUES ('v-leave', 'z1', 1)")
    raw.execute(
        "INSERT INTO vendor_leaves(id, vendor_id, start_date, end_date, status, created_at)"
        " VALUES ('lv-1', 'v-leave', ?, ?, 'approved', ?)",
        (today, today, now),
    )

    # Vendor C (0 stops, active, not on leave), price 3500 -> least-loaded winner!
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('v-best', '+919900000103', 'Vendor Best', 'vendor', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO vendor_profile(user_id, active, on_duty, review_hold, vendor_buy_paise, customer_sell_paise)"
        " VALUES ('v-best', 1, 1, 0, 2300, 3500)"
    )
    raw.execute("INSERT INTO vendor_zones(vendor_id, zone_id, priority) VALUES ('v-best', 'z1', 2)")

    # Customers
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('u1', '+919900000110', 'User One', 'user', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('u2', '+919900000111', 'User Two', 'user', ?)",
        (now,),
    )
    raw.commit()
    return raw


def test_guest_catalog_pincode_matches_address_save_assignment_and_never_rebinds():
    raw = _setup_db()
    ac = AsyncSqliteConn(raw)
    app = create_app()
    app.dependency_overrides[get_db_conn] = lambda: ac
    client = TestClient(app)

    # 1. Guest browses /catalog?pincode=462002 (2nd pincode in comma-space cluster) -> gets v-best sell_paise=3500
    g_ok = client.get("/v1/catalog?pincode=462002")
    assert g_ok.status_code == 200, g_ok.text
    g_data = g_ok.json()
    assert g_data["serviceable"] is True
    assert g_data["zone_matched"] is True
    assert g_data["skus"][0]["price_paise"] == 3500

    # 2. Guest browses unmapped pincode -> serviceable=False, zone_matched=False, fallback price
    g_miss = client.get("/v1/catalog?pincode=400001")
    assert g_miss.status_code == 200, g_miss.text
    assert g_miss.json()["serviceable"] is False
    assert g_miss.json()["zone_matched"] is False

    # 3. u1 signs up & saves address with 462002 -> auto-assigned to v-best; authed catalog price matches guest quote (3500)!
    u1 = {"id": "u1", "role": "user", "sub": "u1", "suspended": 0, "deleted_at": None, "deletion_purge_after": None}
    app.dependency_overrides[get_current_user] = lambda: u1
    app.dependency_overrides[addr_mod._addr_head] = lambda: u1
    r_addr = client.post(
        "/v1/addresses",
        json={
            "type": "home",
            "label": "Home",
            "lat": 23.2599,
            "lng": 77.4126,
            "pincode": "462002",
            "formatted": "Plot 9, MP Nagar",
        },
    )
    assert r_addr.status_code == 201, r_addr.text
    u1_row = raw.execute("SELECT assigned_vendor_id FROM users WHERE id = 'u1'").fetchone()
    assert u1_row["assigned_vendor_id"] == "v-best"

    app.dependency_overrides[cat_mod.get_optional_user] = lambda: u1
    u_cat = client.get("/v1/catalog")
    assert u_cat.status_code == 200, u_cat.text
    assert u_cat.json()["skus"][0]["price_paise"] == 3500

    # 4. Adding a second zone & saving another address for u1 must NOT rebind u1
    raw.execute("INSERT INTO zones(id, name, pincodes, active) VALUES ('z2', 'Arera', '462016', 1)")
    raw.execute("INSERT INTO vendor_zones(vendor_id, zone_id, priority) VALUES ('v-busy', 'z2', 1)")
    raw.commit()
    r_addr2 = client.post(
        "/v1/addresses",
        json={
            "type": "office",
            "label": "Office",
            "lat": 23.22,
            "lng": 77.43,
            "pincode": "462016",
            "formatted": "E-4 Arera Colony",
        },
    )
    assert r_addr2.status_code == 201, r_addr2.text
    assert raw.execute("SELECT assigned_vendor_id FROM users WHERE id = 'u1'").fetchone()["assigned_vendor_id"] == "v-best"

    # 5. u2 saves unmapped pincode 400001 -> stays unassigned, then PATCH to 462016 assigns v-busy
    u2 = {"id": "u2", "role": "user", "sub": "u2", "suspended": 0, "deleted_at": None, "deletion_purge_after": None}
    app.dependency_overrides[get_current_user] = lambda: u2
    app.dependency_overrides[addr_mod._addr_head] = lambda: u2
    r_u2 = client.post(
        "/v1/addresses",
        json={
            "type": "home",
            "label": "Home",
            "lat": 19.07,
            "lng": 72.87,
            "pincode": "400001",
            "formatted": "Fort Mumbai",
        },
    )
    assert r_u2.status_code == 201, r_u2.text
    u2_addr_id = r_u2.json()["id"]
    assert raw.execute("SELECT assigned_vendor_id FROM users WHERE id = 'u2'").fetchone()["assigned_vendor_id"] is None

    # Admin unassigned queue lists u2 with latest_pincode=400001, excludes u1
    adm = {"id": "adm-1", "role": "admin", "sub": "adm-1", "suspended": 0, "deleted_at": None}
    app.dependency_overrides[get_current_user] = lambda: adm
    app.dependency_overrides[admin_common.Admin] = lambda: adm
    q_res = client.get("/v1/admin/users?unassigned=1")
    assert q_res.status_code == 200, q_res.text
    ids = [u["id"] for u in q_res.json()["data"]]
    assert ids == ["u2"]
    assert q_res.json()["data"][0]["latest_pincode"] == "400001"

    # PATCH u2's address to mapped 462016 -> auto-assigns v-busy
    app.dependency_overrides[get_current_user] = lambda: u2
    app.dependency_overrides[addr_mod._addr_head] = lambda: u2
    r_patch = client.patch(f"/v1/addresses/{u2_addr_id}", json={"pincode": "462016"})
    assert r_patch.status_code == 200, r_patch.text
    assert raw.execute("SELECT assigned_vendor_id FROM users WHERE id = 'u2'").fetchone()["assigned_vendor_id"] == "v-busy"


def test_placed_pool_matches_comma_space_pincodes_and_suggest_script():
    raw = _setup_db()
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    today = ist_today_iso()
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, label, formatted, pincode, serviceable, created_at)"
        " VALUES ('a-pool', 'u2', 'home', 'Home', 'Zone 2nd Pin', '462002', 1, ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, label, formatted, pincode, serviceable, created_at)"
        " VALUES ('a-unmapped', 'u1', 'home', 'Home', 'Unmapped', '462099', 1, ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge,"
        " total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, created_at)"
        " VALUES ('ord-pool', 'u2', 'a-pool', '[{\"sku\":\"container\",\"qty\":1}]', 1, 0, 0, 3000, 0, 0,"
        " 3000, 'cod', 'unpaid', 'placed', ?, ?, 'k-pool', ?)",
        (f"{today}T08:00:00+05:30", f"{today}T10:00:00+05:30", now),
    )
    raw.commit()

    from app.services.vendor_service import VendorService  # noqa: E402
    import asyncio  # noqa: E402

    pool = asyncio.run(VendorService(AsyncSqliteConn(raw)).placed_pool("v-best"))
    assert any(row["order_id"] == "ord-pool" for row in pool["data"])

    spec = importlib.util.spec_from_file_location(
        "suggest_zone_pincodes",
        API_ROOT / "scripts" / "suggest_zone_pincodes.py",
    )
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    report = mod.collect_pincode_suggestions(raw)
    assert [u["pincode"] for u in report["unmapped_pincodes"]] == ["462099"]
