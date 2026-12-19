"""055 account deletion: request (+blockers) -> 20d grace -> login cancels -> purge.

Service-level seeds use the full sorted migration set (047 included); the
register/login/status chain runs over HTTP like test_first_order_after_login.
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

from app.core.errors import ConflictError  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.services.account_deletion import (  # noqa: E402
    deletion_status,
    purge_due_account_deletions,
    request_deletion,
)
from app.services.auth_service import reset_rate_limits  # noqa: E402

NOW = datetime.now(timezone.utc)
PHONE = "+919876543260"
PASSWORD = "correct-horse-9"


@pytest.fixture(autouse=True)
def _clean():
    reset_rate_limits()
    yield
    reset_rate_limits()


def _make_db():
    c = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        c.executescript(p.read_text(encoding="utf-8"))
    c.commit()
    return c


@pytest.fixture()
def client():
    from fastapi.testclient import TestClient

    from app.api import deps as deps_mod
    from app.main import create_app

    c = _make_db()
    deps_mod.set_test_connection(c)
    app = create_app()
    app.dependency_overrides[deps_mod.get_db] = lambda: c
    try:
        yield TestClient(app), c
    finally:
        deps_mod.set_test_connection(None)


def _clear_session_cache():
    from app.api.auth_deps import reset_session_cache

    reset_session_cache()


def _register(http, phone=PHONE):
    r = http.post("/v1/auth/user/register", json={
        "name": "Delete Me", "email": "del@example.com", "phone": phone,
        "password": PASSWORD, "device": {"id": "dev-del"},
    })
    assert r.status_code == 200, r.text
    return r.json()


def _login(http, phone=PHONE):
    r = http.post("/v1/auth/user/login", json={
        "phone": phone, "password": PASSWORD, "device": {"id": "dev-del"},
    })
    assert r.status_code == 200, r.text
    return r.json()


def _auth(token):
    return {"Authorization": f"Bearer {token}"}


def _seed_user(raw, uid, phone, role="user", ledger=None):
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at)"
        " VALUES (?, ?, ?, ?, 0, ?)",
        (uid, phone, uid.title(), role, NOW.isoformat()),
    )
    if ledger:
        raw.execute(
            "INSERT INTO ledger(customer_id, held, dues, advance_paise) VALUES (?, ?, ?, ?)",
            (uid, ledger.get("held", 0), ledger.get("dues", 0), ledger.get("advance", 0)),
        )
    raw.commit()


async def _expect_blocker(conn, uid, role, code):
    with pytest.raises(ConflictError) as ei:
        await request_deletion(conn, {"id": uid, "role": role})
    assert ei.value.details["code"] == code


# -- HTTP chain: request -> sessions dead -> fresh login cancels ----------------

def test_request_schedules_revokes_and_login_cancels(client):
    http, raw = client
    token = _register(http)["access_token"]
    r = http.post("/v1/account/deletion-request", headers=_auth(token))
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["pending"] is True
    expected = (NOW + timedelta(days=20)).date()
    assert body["purge_after"][:10] == expected.isoformat()

    _clear_session_cache()  # isolate memo TTL is 10s by design; drop it like a new isolate
    assert http.get("/v1/account/deletion-status", headers=_auth(token)).status_code == 401

    token2 = _login(http)["access_token"]  # fresh login cancels
    st = http.get("/v1/account/deletion-status", headers=_auth(token2))
    assert st.status_code == 200 and st.json()["pending"] is False
    actions = [r[0] for r in raw.execute("SELECT action FROM audit_log").fetchall()]
    assert "account.deletion_requested" in actions
    assert "account.deletion_cancelled_on_login" in actions


# -- service-level blockers / idempotency ---------------------------------------

@pytest.mark.asyncio
async def test_blockers_dues_jars_advance():
    raw = _make_db()
    _seed_user(raw, "u1", "+919000000201", ledger={"dues": 500, "held": 2, "advance": 0})
    conn = AsyncSqliteConn(raw)
    await _expect_blocker(conn, "u1", "user", "DUES_PENDING")
    raw.execute("UPDATE ledger SET dues = 0 WHERE customer_id = 'u1'")
    raw.commit()
    await _expect_blocker(conn, "u1", "user", "JARS_NOT_RETURNED")
    raw.execute("UPDATE ledger SET held = 0, advance_paise = 700 WHERE customer_id = 'u1'")
    raw.commit()
    await _expect_blocker(conn, "u1", "user", "ADVANCE_PENDING")


@pytest.mark.asyncio
async def test_admin_cannot_request_and_repeat_is_idempotent():
    raw = _make_db()
    _seed_user(raw, "adm1", "+919000000202", role="admin")
    _seed_user(raw, "u2", "+919000000203")
    conn = AsyncSqliteConn(raw)
    await _expect_blocker(conn, "adm1", "admin", "ROLE_NOT_ALLOWED")
    first = await request_deletion(conn, {"id": "u2", "role": "user"})
    second = await request_deletion(conn, {"id": "u2", "role": "user"})
    assert second["purge_after"] == first["purge_after"]  # repeated taps never extend


@pytest.mark.asyncio
async def test_subscription_cancelled_on_request():
    raw = _make_db()
    _seed_user(raw, "u3", "+919000000204")
    raw.execute(
        "INSERT INTO subscriptions(id, user_id, address_id, qty, status)"
        " VALUES ('sub-1', 'u3', 'addr-x', 1, 'active')"
    )
    raw.commit()
    await request_deletion(AsyncSqliteConn(raw), {"id": "u3", "role": "user"})
    row = raw.execute(
        "SELECT status, canceled_at FROM subscriptions WHERE id = 'sub-1'"
    ).fetchone()
    assert row[0] == "paused" and row[1]  # canonical cancel: paused + canceled_at


# -- purge -----------------------------------------------------------------------

def _seed_delivered_order(raw, uid):
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, water_bill, deposit_due,"
        " cap_charge, total, payment_mode, payment_status, state, window_start,"
        " idempotency_key, payload_hash, quote_hash, quote_rate_version, created_at)"
        " VALUES ('ord-del', ?, 'addr-1', '[{\"sku\": \"container\", \"qty\": 2}]', 2, 0,"
        " 6000, 0, 0, 6000, 'cod', 'paid_cash', 'delivered',"
        " '2026-10-01T08:00:00+00:00', 'idem-del', 'ph', 'qh', 'v1', ?)",
        (uid, NOW.isoformat()),
    )
    raw.execute(
        "INSERT OR IGNORE INTO addresses(id, user_id, label, formatted, pincode, created_at)"
        " VALUES ('addr-1', ?, 'Home', '1 Street, Bhopal', '462001', ?)",
        (uid, NOW.isoformat()),
    )
    raw.commit()


def _backdate(raw, uid):
    raw.execute(
        "UPDATE users SET deletion_purge_after = ? WHERE id = ?",
        ((NOW - timedelta(days=1)).isoformat(), uid),
    )
    raw.commit()


@pytest.mark.asyncio
async def test_purge_noop_before_due_then_tombstones_and_frees_phone():
    raw = _make_db()
    _seed_user(raw, "u4", "+919000000205", ledger={})
    _seed_delivered_order(raw, "u4")
    conn = AsyncSqliteConn(raw)
    await request_deletion(conn, {"id": "u4", "role": "user"})
    assert (await purge_due_account_deletions(conn, NOW))["purged"] == 0

    _backdate(raw, "u4")
    out = await purge_due_account_deletions(conn, NOW)
    assert out["purged"] == 1
    row = raw.execute(
        "SELECT phone, name, password_hash, deleted_at, deleted_earnings_paise, deleted_orders"
        " FROM users WHERE id = 'u4'"
    ).fetchone()
    assert row["phone"] is None and row["name"] == "Deleted user"
    assert row["deleted_at"] and row["deleted_earnings_paise"] == 6000 and row["deleted_orders"] == 1
    assert raw.execute("SELECT COUNT(*) FROM addresses WHERE user_id = 'u4'").fetchone()[0] == 0
    assert raw.execute("SELECT COUNT(*) FROM orders WHERE user_id = 'u4'").fetchone()[0] == 1
    actions = [r[0] for r in raw.execute("SELECT action FROM audit_log").fetchall()]
    assert "account.purged" in actions


@pytest.mark.asyncio
async def test_purge_defers_when_blocker_appears():
    raw = _make_db()
    _seed_user(raw, "u5", "+919000000206", ledger={})
    conn = AsyncSqliteConn(raw)
    await request_deletion(conn, {"id": "u5", "role": "user"})
    raw.execute("INSERT INTO ledger(customer_id, held, dues) VALUES ('u5', 0, 500)")
    raw.commit()
    _backdate(raw, "u5")
    out = await purge_due_account_deletions(conn, NOW)
    assert out == {"purged": 0, "deferred": 1, "errors": 0}
    assert raw.execute("SELECT phone FROM users WHERE id = 'u5'").fetchone()[0] is not None


@pytest.mark.asyncio
async def test_vendor_blocked_by_riders_then_purges_and_unassigns():
    raw = _make_db()
    _seed_user(raw, "vend1", "+919000000207", role="vendor")
    raw.execute("INSERT INTO vendor_profile(user_id, in_hand) VALUES ('vend1', 0)")
    _seed_user(raw, "cust1", "+919000000208", ledger={})
    _seed_user(raw, "ride1", "+919000000209", role="rider")
    raw.execute(
        "UPDATE users SET assigned_vendor_id = 'vend1' WHERE id IN ('cust1', 'ride1')"
    )
    raw.commit()
    conn = AsyncSqliteConn(raw)
    await _expect_blocker(conn, "vend1", "vendor", "ACTIVE_RIDERS")
    raw.execute("UPDATE users SET suspended = 1 WHERE id = 'ride1'")
    raw.commit()
    await request_deletion(conn, {"id": "vend1", "role": "vendor"})
    _backdate(raw, "vend1")
    assert (await purge_due_account_deletions(conn, NOW))["purged"] == 1
    cust = raw.execute("SELECT assigned_vendor_id FROM users WHERE id = 'cust1'").fetchone()[0]
    ride = raw.execute("SELECT assigned_vendor_id FROM users WHERE id = 'ride1'").fetchone()[0]
    assert cust is None and ride is None
    assert raw.execute("SELECT COUNT(*) FROM vendor_profile WHERE user_id = 'vend1'").fetchone()[0] == 0


@pytest.mark.asyncio
async def test_admin_list_hides_tombstone_until_deleted_filter():
    from app.repositories.admin_read_repo import AdminReadRepo

    raw = _make_db()
    _seed_user(raw, "u6", "+919000000211", ledger={})
    _seed_user(raw, "u7", "+919000000212", ledger={})
    _seed_delivered_order(raw, "u6")
    conn = AsyncSqliteConn(raw)
    await request_deletion(conn, {"id": "u6", "role": "user"})
    _backdate(raw, "u6")
    await purge_due_account_deletions(conn, NOW)

    repo = AdminReadRepo(conn)
    live, _ = await repo.users_page(query="", role="", suspended=None, limit=50, cursor=0)
    assert {r["id"] for r in live} == {"u7"}
    gone, _ = await repo.users_page(
        query="", role="", suspended=None, source="deleted", limit=50, cursor=0)
    assert [r["id"] for r in gone] == ["u6"]
    assert gone[0]["name"] == "Deleted user"
    assert gone[0]["deleted_earnings_paise"] == 6000 and gone[0]["deleted_orders"] == 1


@pytest.mark.asyncio
async def test_rider_on_duty_blocker():
    raw = _make_db()
    _seed_user(raw, "ride2", "+919000000210", role="rider")
    raw.execute("INSERT INTO rider_profile(user_id, duty_status) VALUES ('ride2', 'on_duty')")
    raw.commit()
    conn = AsyncSqliteConn(raw)
    await _expect_blocker(conn, "ride2", "rider", "ON_DUTY")
    raw.execute("UPDATE rider_profile SET duty_status = 'off_duty' WHERE user_id = 'ride2'")
    raw.commit()
    st = await request_deletion(conn, {"id": "ride2", "role": "rider"})
    assert st["pending"] is True
    assert (await deletion_status(conn, "ride2"))["purge_after"] == st["purge_after"]
