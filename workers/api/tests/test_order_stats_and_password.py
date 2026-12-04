"""Tests for OrderRepo.delivered_stats aggregate query and password symbol rule."""

from __future__ import annotations

import pytest

from app.core.errors import ValidationError
from app.db import get_connection
from app.db_d1 import AsyncSqliteConn
from app.repositories.order_repo import OrderRepo
from app.services.auth_helpers import validate_password


def test_validate_password_requires_symbol():
    with pytest.raises(ValidationError):
        validate_password("Water1234")  # missing symbol
    with pytest.raises(ValidationError):
        validate_password("Water1!")  # too short
    assert validate_password("Water123!") == "Water123!"


@pytest.mark.asyncio
async def test_orders_stats_counts_delivered_only():
    raw = get_connection(":memory:")
    raw.executescript(
        """
        CREATE TABLE orders (
            id TEXT PRIMARY KEY,
            user_id TEXT NOT NULL,
            state TEXT NOT NULL,
            refill_qty INTEGER NOT NULL DEFAULT 0,
            container_qty INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL
        );
        INSERT INTO orders (id, user_id, state, refill_qty, container_qty, created_at) VALUES
            ('o1', 'u1', 'delivered', 3, 1, '2026-12-01T10:00:00Z'),
            ('o2', 'u1', 'delivered', 2, 0, '2026-12-02T10:00:00Z'),
            ('o3', 'u1', 'placed', 5, 2, '2026-12-03T10:00:00Z'),
            ('o4', 'u1', 'cancelled', 4, 0, '2026-12-03T11:00:00Z'),
            ('o5', 'u2', 'delivered', 10, 0, '2026-12-03T12:00:00Z');
        """
    )
    conn = AsyncSqliteConn(raw)
    stats = await OrderRepo(conn).delivered_stats("u1")
    assert stats == {
        "total_delivered_orders": 2,
        "total_refill_jars": 5,
        "total_new_jars": 1,
        "total_delivered_jars": 6,
    }
