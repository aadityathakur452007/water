"""Task 8b (WS-H2) tests: REQ-A11 custody-bounded empties (e <= held, e > n allowed, anon e=0)."""

from __future__ import annotations

import asyncio
from pathlib import Path

import pytest
from starlette.testclient import TestClient

from app.api.auth_deps import get_optional_user
from app.api.deps import get_db_conn
from app.api.v1 import quotes as quotes_mod
from app.core.errors import ValidationError
from app.db import get_connection
from app.db_d1 import AsyncSqliteConn
from app.db_schema import reset_schema_cache
from app.main import create_app
from app.schemas.catalog import QuoteIn
from app.schemas.orders import OrderIn

MIGRATIONS = Path(__file__).resolve().parents[1] / "src" / "app" / "db" / "migrations"


def _setup_fixture():
    reset_schema_cache()
    raw = get_connection(":memory:")
    for sql_file in sorted(MIGRATIONS.glob("*.sql")):
        raw.executescript(sql_file.read_text(encoding="utf-8"))
    raw.execute(
        "INSERT INTO users(id, phone, name, role, suspended, created_at)"
        " VALUES ('u1', '+919833333333', 'Cust One', 'user', 0, '2026-01-01T00:00:00Z')"
    )
    raw.execute(
        "INSERT INTO ledger(customer_id, held, dues, deposit_paid, deposit_refunded, advance_paise)"
        " VALUES ('u1', 4, 0, 0, 0, 0)"
    )
    raw.commit()
    return AsyncSqliteConn(raw)


def test_schemas_allow_e_greater_than_n() -> None:
    q = QuoteIn(
        items=[{"sku": "container", "qty": 1}],
        e=3,
        address_id="addr-1",
        window_start="2026-12-27T07:00:00+05:30",
    )
    assert q.e == 3

    o = OrderIn(
        items=[{"sku": "container", "qty": 1}],
        e=3,
        address_id="addr-1",
        window_start="2026-12-27T07:00:00+05:30",
        quote_hash="abc",
        quote_total=3000,
        quote_rate_version="v1",
        quote_expires_at="2026-12-27T08:00:00Z",
    )
    assert o.e == 3


def test_quotes_custody_bounds_and_anon_forces_zero() -> None:
    async def _run() -> None:
        conn = _setup_fixture()
        payload = QuoteIn(
            items=[{"sku": "container", "qty": 1}],
            e=3,
            address_id="addr-1",
            window_start="2026-12-27T07:00:00+05:30",
        )
        # Authed user with held=4, n=1 -> e=3 allowed; extra_max = 4 - min(1,4) = 3.
        out = await quotes_mod.create_quote(
            payload,
            conn=conn,
            user={"id": "u1", "role": "user", "household_role": "head"},
        )
        assert out.held_jars == 4
        assert out.extra_max == 3

        # e > held rejected.
        bad = QuoteIn(
            items=[{"sku": "container", "qty": 1}],
            e=5,
            address_id="addr-1",
            window_start="2026-12-27T07:00:00+05:30",
        )
        with pytest.raises(ValidationError):
            await quotes_mod.create_quote(
                bad,
                conn=conn,
                user={"id": "u1", "role": "user", "household_role": "head"},
            )

        # Anonymous caller forces e=0, held_jars=0, extra_max=0.
        anon = await quotes_mod.create_quote(payload, conn=conn, user=None)
        assert anon.held_jars == 0
        assert anon.extra_max == 0

    asyncio.run(_run())
