"""Tests for Admin Panel Completeness (RBAC, Broadcasts, Reports Export, Live CMS)."""

from __future__ import annotations

import asyncio
import csv
import io
import json
import sys
from pathlib import Path

import pytest

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.core.admin_rbac import ALL_ADMIN_PERMISSIONS, resolve_admin_permissions  # noqa: E402
from app.db import get_connection, init_schema  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402

MIGRATIONS = Path(__file__).resolve().parents[1] / "src" / "app" / "db" / "migrations"


def _fresh_conn():
    reset_schema_cache()
    raw = get_connection(":memory:")
    for sql_file in sorted(MIGRATIONS.glob("*.sql")):
        raw.executescript(sql_file.read_text(encoding="utf-8"))
    init_schema(raw)
    return raw


def _seed_sample_data(c) -> None:
    c.execute(
        "INSERT OR REPLACE INTO users(id, phone, name, role, language, kyc_status, suspended, created_at, admin_role, admin_permissions_json)"
        " VALUES"
        " ('admin1', '+911111111111', 'Owner', 'admin', 'en', 'none', 0, '2026-10-01T10:00:00Z', 'super_admin', '{}'),"
        " ('v1', '+912222222222', 'Vendor One', 'vendor', 'hi', 'verified', 0, '2026-10-01T10:00:00Z', 'super_admin', '{}'),"
        " ('r1', '+913333333333', 'Rider One', 'rider', 'hi', 'verified', 0, '2026-10-01T10:00:00Z', 'super_admin', '{}'),"
        " ('u1', '+914444444444', '=FORMULA_NAME', 'user', 'en', 'none', 0, '2026-10-01T10:00:00Z', 'super_admin', '{}'),"
        " ('u_susp', '+915555555555', 'Suspended User', 'user', 'en', 'none', 1, '2026-10-01T10:00:00Z', 'super_admin', '{}')"
    )
    c.execute(
        "INSERT OR REPLACE INTO vendor_profile(user_id, max_stops_per_shift, max_jars_per_shift,"
        " per_stop_fee, active, on_duty, in_hand, vendor_buy_paise, customer_sell_paise)"
        " VALUES ('v1', 25, 60, 1500, 1, 1, 2500, 2000, 3500)"
    )
    c.execute(
        "INSERT OR REPLACE INTO addresses(id, user_id, type, lat, lng, pincode, serviceable, created_at)"
        " VALUES ('a1', 'u1', 'home', 28.6, 77.2, '110001', 1, '2026-10-01T10:00:00Z')"
    )
    c.execute(
        "INSERT OR REPLACE INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due,"
        " cap_charge, total, payment_mode, payment_status, state, window_start, window_end,"
        " idempotency_key, payload_hash, quote_hash, quote_rate_version, created_at)"
        " VALUES ('o1', 'u1', 'a1', '[{\"sku\":\"container\",\"qty\":2}]', 2, 1, 0, 7000, 0, 0, 7000,"
        " 'upi', 'paid_upi', 'delivered', '2026-10-02T08:00:00Z', '2026-10-02T09:00:00Z',"
        " 'k1', '', '', 'v1', '2026-10-02T08:00:00Z')"
    )
    c.execute(
        "INSERT OR REPLACE INTO payments(id, order_id, user_id, amount, method, status, created_at)"
        " VALUES ('pay1', 'o1', 'u1', 7000, 'upi', 'paid', '2026-10-02T08:05:00Z')"
    )
    c.execute(
        "INSERT OR REPLACE INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues)"
        " VALUES ('u1', 2, 30000, 0, 1500)"
    )
    c.commit()


def _client(c, user: dict):
    pytest.importorskip("httpx")
    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from app.api import auth_deps
    from app.api.deps import get_db_conn
    from app.api.v1.admin import router as admin_router
    from app.api.v1.catalog import router as catalog_router
    from app.api.v1.notifications import router as notif_router
    from app.api.v1.payments import admin_router as payments_admin_router
    from app.core.errors import register_exception_handlers

    app = FastAPI()
    register_exception_handlers(app)
    app.include_router(admin_router, prefix="/v1")
    app.include_router(payments_admin_router, prefix="/v1/admin")
    app.include_router(catalog_router, prefix="/v1")
    app.include_router(notif_router, prefix="/v1")
    app.dependency_overrides[get_db_conn] = lambda: AsyncSqliteConn(c)
    app.dependency_overrides[auth_deps.get_current_user] = lambda: user
    app.dependency_overrides[auth_deps.get_optional_user] = lambda: user if user.get("role") == "user" else None
    return TestClient(app)


def _admin_user(role: str, *, uid: str = "admin1", grant: list[str] | None = None, revoke: list[str] | None = None) -> dict:
    perms = resolve_admin_permissions(role, {"grant": grant or [], "revoke": revoke or []})
    return {
        "id": uid,
        "role": "admin",
        "admin_role": role,
        "permissions": perms,
        "phone": "+911111111111",
        "suspended": False,
        "session_id": "s1",
        "family_id": "f1",
        "device_fp": "d1",
    }


def test_rbac_resolution_and_route_enforcement() -> None:
    c = _fresh_conn()
    _seed_sample_data(c)

    # Viewer: read allowed, mutations / team / broadcasts / content denied.
    viewer = _client(c, _admin_user("viewer", uid="v_adm"))
    assert viewer.get("/v1/admin/users").status_code == 200
    assert viewer.get("/v1/admin/payments").status_code == 200
    assert viewer.get("/v1/admin/reports/orders/export").status_code == 200
    assert viewer.post("/v1/admin/users/u1/suspend", json={"reason": "test"}).status_code == 403
    assert viewer.post("/v1/admin/notifications/broadcast", json={"title": "Hello", "body": "Body text", "kind": "offer", "audience": "user"}).status_code == 403
    assert viewer.patch("/v1/admin/content", json={"home_banner_title": "Test"}).status_code == 403
    assert viewer.get("/v1/admin/team").status_code == 403
    assert viewer.post("/v1/admin/refunds/r1/done").status_code == 403

    # Ops: broadcast + dispatch allowed, finance + config denied.
    ops = _client(c, _admin_user("ops", uid="ops_adm"))
    assert ops.post("/v1/admin/notifications/broadcast", json={"title": "Notice", "body": "Morning delivery active", "kind": "announcement", "audience": "user"}).status_code == 201
    assert ops.get("/v1/admin/payments").status_code == 403
    assert ops.patch("/v1/admin/config", json={"items": []}).status_code == 403

    # Finance: payments + finance exports allowed, vendor verify + content edit denied.
    fin = _client(c, _admin_user("finance", uid="fin_adm"))
    assert fin.get("/v1/admin/payments").status_code == 200
    assert fin.get("/v1/admin/reports/payments/export").status_code == 200
    assert fin.post("/v1/admin/vendors/v1/verify").status_code == 403
    assert fin.patch("/v1/admin/content", json={"home_banner_enabled": True}).status_code == 403

    # Custom override grants & revokes work cleanly.
    custom = _client(c, _admin_user("viewer", uid="c_adm", grant=["content.edit"], revoke=["reports.export"]))
    assert custom.get("/v1/admin/content").status_code == 200
    assert custom.get("/v1/admin/reports/orders/export").status_code == 403


def test_team_management_and_self_lockout_guard() -> None:
    c = _fresh_conn()
    _seed_sample_data(c)
    owner = _client(c, _admin_user("super_admin", uid="admin1"))

    # Create ops sub-admin with extra content.edit grant
    created = owner.post("/v1/admin/team", json={
        "name": "Ops Lead",
        "phone": "+919820417329",
        "password": "StrongPassword!99",
        "admin_role": "ops",
        "grant": ["content.edit"],
        "revoke": [],
    })
    assert created.status_code == 201, created.text
    member = created.json()
    assert member["admin_role"] == "ops"
    assert "content.edit" in member["permissions"]
    assert "ops.dispatch" in member["permissions"]

    # List team returns owner and newly added member
    listed = owner.get("/v1/admin/team")
    assert listed.status_code == 200
    ids = {m["id"] for m in listed.json()["data"]}
    assert {"admin1", member["id"]}.issubset(ids)

    # Patch member to finance + revoke reports.export
    patched = owner.patch(f"/v1/admin/team/{member['id']}", json={
        "admin_role": "finance",
        "grant": [],
        "revoke": ["reports.export"],
    })
    assert patched.status_code == 200
    pm = patched.json()
    assert pm["admin_role"] == "finance"
    assert "finance.view" in pm["permissions"]
    assert "reports.export" not in pm["permissions"]

    # AuthService.me returns the persisted finance role & overridden permissions for that member
    from app.services.auth_service import AuthService

    async def _check_member_me():
        me = await AuthService(AsyncSqliteConn(c), None).me(member["id"])
        assert me["user"]["admin_role"] == "finance"
        assert "finance.view" in me["user"]["permissions"]
        assert "reports.export" not in me["user"]["permissions"]

    asyncio.run(_check_member_me())

    # Self-lockout protection: owner cannot remove own super_admin/team.manage or suspend self
    assert owner.patch("/v1/admin/team/admin1", json={"admin_role": "viewer"}).status_code == 400
    assert owner.patch("/v1/admin/team/admin1", json={"revoke": ["team.manage"]}).status_code == 400
    assert owner.patch("/v1/admin/team/admin1", json={"suspended": True}).status_code == 400


def test_broadcast_notifications_fanout_and_history() -> None:
    c = _fresh_conn()
    _seed_sample_data(c)
    owner = _client(c, _admin_user("super_admin", uid="admin1"))

    res = owner.post("/v1/admin/notifications/broadcast", json={
        "title": "Summer Hydration Offer",
        "body": "Flat zero convenience fee on weekend 20L refills.",
        "kind": "offer",
        "audience": "all",
    })
    assert res.status_code == 201
    body = res.json()
    # Reaches v1, r1, u1 (all non-admin roles, skipping u_susp suspended=1) -> 3 recipients
    assert body["recipient_count"] == 3

    # Customer u1 sees announcement in /v1/notifications
    u1_client = _client(c, {"id": "u1", "role": "user", "phone": "+914444444444", "suspended": False})
    inbox = u1_client.get("/v1/notifications")
    assert inbox.status_code == 200
    items = inbox.json()["items"]
    assert len(items) == 1
    assert items[0]["type"] == "offer"
    assert items[0]["payload"]["title"] == "Summer Hydration Offer"

    # Broadcast history endpoint lists it
    hist = owner.get("/v1/admin/notifications/broadcasts")
    assert hist.status_code == 200
    assert len(hist.json()["data"]) == 1


def test_reports_csv_exports_and_formula_neutralization() -> None:
    c = _fresh_conn()
    _seed_sample_data(c)
    owner = _client(c, _admin_user("super_admin", uid="admin1"))

    for key in ("orders", "payments", "revenue_commission", "custody_dues", "vendor_settlement"):
        r = owner.get(f"/v1/admin/reports/{key}/export?from=2026-10-01&to=2026-10-31")
        assert r.status_code == 200, key
        assert "text/csv" in r.headers["content-type"]
        rows = list(csv.reader(io.StringIO(r.text)))
        assert len(rows) >= 2, f"Expected rows for {key}"

    # Verify formula injection neutralization on customer name '=FORMULA_NAME'
    orders_csv = owner.get("/v1/admin/reports/orders/export?from=2026-10-01&to=2026-10-31").text
    assert "'=FORMULA_NAME" in orders_csv
    assert ",=FORMULA_NAME" not in orders_csv

    # Unknown report key fails cleanly
    assert owner.get("/v1/admin/reports/unknown_key/export").status_code == 400


def test_cms_content_reflects_in_catalog_and_app_config() -> None:
    c = _fresh_conn()
    _seed_sample_data(c)
    owner = _client(c, _admin_user("super_admin", uid="admin1"))

    patch = owner.patch("/v1/admin/content", json={
        "home_banner_enabled": True,
        "home_banner_title": "Monsoon Purity Guarantee",
        "home_banner_subtitle": "Sealed 20L UV+RO jars tested every batch",
        "home_banner_tone": "offer",
        "home_offer_badge": "₹0 Delivery",
        "catalog_container_title": "Shodasha Pure 20L Jar",
        "catalog_container_subtitle": "Bisleri-grade TDS balanced water",
        "support_hours_user": "6 AM – 10 PM",
    })
    assert patch.status_code == 200
    data = patch.json()
    assert data["home_banner_enabled"] is True
    assert data["home_offer_badge"] == "₹0 Delivery"

    # Public catalog reflects live CMS values
    pub = _client(c, {"id": "anon", "role": "guest"})
    cat = pub.get("/v1/catalog")
    assert cat.status_code == 200, cat.text
    cjson = cat.json()
    assert cjson["container_title"] == "Shodasha Pure 20L Jar"
    assert cjson["container_subtitle"] == "Bisleri-grade TDS balanced water"
    assert cjson["offer_badge"] == "₹0 Delivery"
    assert cjson["banner"] == {
        "title": "Monsoon Purity Guarantee",
        "subtitle": "Sealed 20L UV+RO jars tested every batch",
        "tone": "offer",
    }

    # Public app-config reflects CMS & support hours
    cfg = pub.get("/v1/app-config?app=user")
    assert cfg.status_code == 200
    cfg_json = cfg.json()
    assert cfg_json["support"]["hours"] == "6 AM – 10 PM"
    assert cfg_json["cms"]["home_banner_enabled"] is True
    assert cfg_json["cms"]["home_banner_title"] == "Monsoon Purity Guarantee"
    assert cfg_json["cms"]["home_offer_badge"] == "₹0 Delivery"
    assert cfg_json["cms"]["catalog_container_title"] == "Shodasha Pure 20L Jar"

    # AuthService.me includes permissions for admin
    from app.services.auth_service import AuthService

    async def _check_me():
        me = await AuthService(AsyncSqliteConn(c), None).me("admin1")
        assert me["user"]["admin_role"] == "super_admin"
        assert set(me["user"]["permissions"]) == set(ALL_ADMIN_PERMISSIONS)

    asyncio.run(_check_me())
