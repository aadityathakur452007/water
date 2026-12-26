"""Task 8a (WS-H1) tests: assisted reset (REQ-A16), temp-password expiry/force-change, data export."""

from __future__ import annotations

import asyncio
import datetime as _dt
from pathlib import Path

import pytest

from app.adapters.firebase import UnauthError
from app.core.errors import NotFoundError
from app.db import get_connection
from app.db_d1 import AsyncSqliteConn
from app.db_schema import reset_schema_cache
from app.services.auth_service import AuthService

MIGRATIONS = Path(__file__).resolve().parents[1] / "src" / "app" / "db" / "migrations"


def _fresh_conn() -> AsyncSqliteConn:
    reset_schema_cache()
    raw = get_connection(":memory:")
    for sql_file in sorted(MIGRATIONS.glob("*.sql")):
        raw.executescript(sql_file.read_text(encoding="utf-8"))
    return AsyncSqliteConn(raw)


def _seed_users(conn: AsyncSqliteConn) -> None:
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
        "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id, created_via, created_at)"
        " VALUES ('c_app', '+919833333333', 'App Customer', 'user', 0, 'v1', 'app', '2026-01-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id, created_via, created_at)"
        " VALUES ('c_other', '+919844444444', 'Other Customer', 'user', 0, 'v2', 'app', '2026-01-01T00:00:00Z')"
    )
    raw.commit()


def test_assisted_reset_request_uniform_and_vendor_admin_temp_password() -> None:
    async def _run() -> None:
        conn = _fresh_conn()
        _seed_users(conn)
        svc = AuthService(conn, verifier=None)

        # Unknown and known phones return identical uniform message (no enumeration).
        r_unknown = await svc.request_assisted_reset("9999999999", ip="127.0.0.1")
        r_known = await svc.request_assisted_reset("9833333333", ip="127.0.0.1")
        assert r_unknown == r_known
        assert r_known["ok"] is True

        # Both rows queued in assisted_reset_requests.
        rows = conn._conn.execute("SELECT user_id, phone, status FROM assisted_reset_requests").fetchall()
        assert len(rows) == 2

        # Wrong vendor cannot reset foreign customer.
        with pytest.raises(NotFoundError):
            await svc.issue_temp_password("c_other", actor_id="v1", vendor_id="v1")

        # Assigned vendor CAN reset Shodasha app customer.
        res = await svc.issue_temp_password("c_app", actor_id="v1", vendor_id="v1")
        assert res["ok"] is True
        assert len(res["temp_password"]) == 8
        assert res["expires_at"].endswith("Z")

        # Pending request for c_app marked completed.
        st = conn._conn.execute(
            "SELECT status, handled_by FROM assisted_reset_requests WHERE user_id = 'c_app'"
        ).fetchone()
        assert st["status"] == "completed"
        assert st["handled_by"] == "v1"

        # Login with temp password works and flags must_change_password=True.
        sess = await svc.user_login("9833333333", res["temp_password"], "dev-1", ip="127.0.0.1")
        assert sess["must_change_password"] is True

        # Changing own password clears must_change_password & expiry.
        ch = await svc.change_own_password("c_app", "NewStrongPass99!")
        assert ch["must_change_password"] is False
        u = conn._conn.execute(
            "SELECT must_change_password, temp_password_expires_at FROM users WHERE id = 'c_app'"
        ).fetchone()
        assert u["must_change_password"] == 0
        assert u["temp_password_expires_at"] is None

        # Expired temp password is rejected on login.
        res2 = await svc.issue_temp_password("c_app", actor_id="admin1")
        past = (_dt.datetime.now(_dt.timezone.utc) - _dt.timedelta(hours=1)).isoformat().replace("+00:00", "Z")
        conn._conn.execute("UPDATE users SET temp_password_expires_at = ? WHERE id = 'c_app'", (past,))
        conn._conn.commit()
        with pytest.raises(UnauthError):
            await svc.user_login("9833333333", res2["temp_password"], "dev-2", ip="127.0.0.1")

    asyncio.run(_run())


def test_account_export_own_rows_only_and_no_secrets() -> None:
    async def _run() -> None:
        from app.api.v1.account import get_account_export

        conn = _fresh_conn()
        _seed_users(conn)
        conn._conn.execute(
            "INSERT INTO addresses(id, user_id, label, formatted, pincode, created_at)"
            " VALUES ('a1', 'c_app', 'Home', '12 MG Road', '462001', '2026-01-01T00:00:00Z'),"
            "        ('a2', 'c_other', 'Home', '99 Secret St', '462002', '2026-01-01T00:00:00Z')"
        )
        conn._conn.commit()

        data = await get_account_export(user={"id": "c_app"}, conn=conn)
        assert data["profile"]["id"] == "c_app"
        assert "password_hash" not in data["profile"]
        assert "firebase_uid" not in data["profile"]
        assert len(data["addresses"]) == 1
        assert data["addresses"][0]["id"] == "a1"

    asyncio.run(_run())
