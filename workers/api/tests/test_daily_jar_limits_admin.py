"""Regression tests for REQ-A5: admin daily-limit setter + household head scoping."""

from __future__ import annotations

import datetime as _dt
import sys
from pathlib import Path

from starlette.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api.auth_deps import get_current_user  # noqa: E402
from app.api.deps import get_db_conn  # noqa: E402
from app.api.v1.admin import _common as admin_common  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.main import create_app  # noqa: E402


def _setup_admin():
    reset_schema_cache()
    raw = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        if p.name in ("009_demo.sql", "011_port.sql"):
            continue
        raw.executescript(p.read_text(encoding="utf-8"))

    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('adm-1', '+919900000099', 'Admin', 'admin', ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, daily_jar_limit, created_at)"
        " VALUES ('u-head', '+919900000020', 'Head User', 'user', 10, ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO users(id, phone, name, role, daily_jar_limit, created_at)"
        " VALUES ('u-mgr', '+919900000021', 'Manager User', 'user', 10, ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO households(id, head_user_id, status, created_at, updated_at)"
        " VALUES ('hh-1', 'u-head', 'active', ?, ?)",
        (now, now),
    )
    raw.execute(
        "INSERT INTO household_members(id, household_id, head_user_id, member_user_id, invited_phone,"
        " role, status, invited_by_user_id, invite_expires_at, created_at, updated_at)"
        " VALUES ('hm-1', 'hh-1', 'u-head', 'u-mgr', '+919900000021', 'manager', 'active', 'u-head', '2099-01-01T00:00:00Z', ?, ?)",
        (now, now),
    )
    raw.commit()

    ac = AsyncSqliteConn(raw)
    app = create_app()
    app.dependency_overrides[get_db_conn] = lambda: ac
    admin_user = {"id": "adm-1", "role": "admin", "sub": "adm-1", "suspended": 0, "deleted_at": None}
    app.dependency_overrides[get_current_user] = lambda: admin_user
    app.dependency_overrides[admin_common.Admin] = lambda: admin_user
    return raw, TestClient(app)


def test_admin_daily_limit_setter_and_household_head_scoping():
    raw, client = _setup_admin()
    # Direct head update
    r1 = client.patch("/v1/admin/users/u-head/daily-limit", json={"daily_limit": 50})
    assert r1.status_code == 200, r1.text
    assert r1.json() == {"customer_id": "u-head", "daily_jar_limit": 50}
    assert raw.execute("SELECT daily_jar_limit FROM users WHERE id = 'u-head'").fetchone()[0] == 50

    # Calling with household member resolves and updates head row
    r2 = client.patch("/v1/admin/users/u-mgr/daily-limit", json={"daily_limit": 80})
    assert r2.status_code == 200, r2.text
    assert r2.json() == {"customer_id": "u-head", "daily_jar_limit": 80}
    assert raw.execute("SELECT daily_jar_limit FROM users WHERE id = 'u-head'").fetchone()[0] == 80

    # Bool must be rejected (Python isinstance(True, int) trap)
    r3 = client.patch("/v1/admin/users/u-head/daily-limit", json={"daily_limit": True})
    assert r3.status_code == 400

    # Out of bounds rejected
    r4 = client.patch("/v1/admin/users/u-head/daily-limit", json={"daily_limit": 101})
    assert r4.status_code == 400
