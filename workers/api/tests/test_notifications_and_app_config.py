"""Task 9a (WS-I1) tests: notifications feed isolation, mark-read, /v1/app-config allowlist."""

from __future__ import annotations

import asyncio
from pathlib import Path

from app.api.middleware import _THROTTLED_PATHS
from app.api.v1.notifications import (
    NotificationsReadIn,
    get_public_app_config,
    list_notifications,
    mark_notifications_read,
)
from app.db import get_connection
from app.db_d1 import AsyncSqliteConn
from app.db_schema import reset_schema_cache
from app.services.notifications import emit_notification

MIGRATIONS = Path(__file__).resolve().parents[1] / "src" / "app" / "db" / "migrations"


def _fresh_conn() -> AsyncSqliteConn:
    reset_schema_cache()
    raw = get_connection(":memory:")
    for sql_file in sorted(MIGRATIONS.glob("*.sql")):
        raw.executescript(sql_file.read_text(encoding="utf-8"))
    return AsyncSqliteConn(raw)


def test_notifications_user_isolation_and_mark_read() -> None:
    async def _run() -> None:
        conn = _fresh_conn()
        await emit_notification(
            conn,
            user_id="u1",
            event_type="referral_credited",
            entity_type="referral",
            entity_id="r1",
            payload={"amount_paise": 3000},
        )
        await emit_notification(
            conn,
            user_id="u2",
            event_type="leave_approved",
            entity_type="vendor_leave",
            entity_id="l1",
            payload={"start_date": "2026-12-28"},
        )

        res1 = await list_notifications(since=None, limit=50, user={"id": "u1"}, conn=conn)
        assert res1["unread_count"] == 1
        assert len(res1["items"]) == 1
        assert res1["items"][0]["type"] == "referral_credited"
        assert res1["items"][0]["payload"]["amount_paise"] == 3000

        # u1 cannot mark u2's notification as read.
        res2_before = await list_notifications(since=None, limit=50, user={"id": "u2"}, conn=conn)
        u2_id = res2_before["items"][0]["id"]
        mr = await mark_notifications_read(NotificationsReadIn(ids=[u2_id]), user={"id": "u1"}, conn=conn)
        assert mr["updated"] == 0

        # u1 marking all read affects only u1.
        mr_all = await mark_notifications_read(NotificationsReadIn(all=True), user={"id": "u1"}, conn=conn)
        assert mr_all["updated"] == 1
        res1_after = await list_notifications(since=None, limit=50, user={"id": "u1"}, conn=conn)
        assert res1_after["unread_count"] == 0
        res2_after = await list_notifications(since=None, limit=50, user={"id": "u2"}, conn=conn)
        assert res2_after["unread_count"] == 1

    asyncio.run(_run())


def test_app_config_strict_allowlist_and_throttled() -> None:
    async def _run() -> None:
        conn = _fresh_conn()
        assert "/v1/app-config" in _THROTTLED_PATHS
        conn._conn.execute(
            "INSERT OR REPLACE INTO config(key, value) VALUES"
            " ('internal_secret_key', 'TOP_SECRET'),"
            " ('support_phone_user', '+919999988888'),"
            " ('min_version_soft_user', '1.2.0')"
        )
        conn._conn.commit()

        cfg = await get_public_app_config(app="user", conn=conn)
        assert cfg["app"] == "user"
        assert cfg["support"]["phone"] == "+919999988888"
        assert cfg["version"]["min_soft"] == "1.2.0"
        assert cfg["rates"]["damage_charge_per_jar_paise"] == 65000
        assert "TOP_SECRET" not in str(cfg)
        assert "internal_secret_key" not in str(cfg)

    asyncio.run(_run())
