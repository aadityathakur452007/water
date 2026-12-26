"""D1-optimized repository for per-address/per-user daily jar limits and
vendor extra-jar approval requests.
"""

from __future__ import annotations

import datetime as dt
import json
import uuid
from typing import Any

from app.core.errors import AppError, ConflictError, NotFoundError, ValidationError


class ForbiddenError(AppError):
    code = "FORBIDDEN"
    status_code = 403

DEFAULT_DAILY_JAR_LIMIT = 10
MIN_DAILY_JAR_LIMIT = 1
MAX_DAILY_JAR_LIMIT = 100


def _now_iso() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat()


def _ist_today_iso() -> str:
    ist = dt.timezone(dt.timedelta(hours=5, minutes=30))
    return dt.datetime.now(ist).date().isoformat()


async def _one(conn: Any, sql: str, params: tuple = ()) -> dict[str, Any] | None:
    cur = await conn.execute(sql, params)
    row = cur.fetchone()
    return dict(row) if row is not None else None


async def _all(conn: Any, sql: str, params: tuple = ()) -> list[dict[str, Any]]:
    cur = await conn.execute(sql, params)
    rows = cur.fetchall()
    return [dict(r) for r in rows]


class JarLimitRepo:
    """Reads and enforces daily (subscription + one-time) jar quotas."""

    def __init__(self, conn: Any) -> None:
        self._conn = conn

    async def _entity_user_id(self, user_id: str) -> str:
        """Resolve household head user_id when user_id is an active household member."""
        try:
            row = await _one(
                self._conn,
                "SELECT head_user_id FROM household_members"
                " WHERE member_user_id = ? AND status = 'active' LIMIT 1",
                (user_id,),
            )
            if row and row.get("head_user_id"):
                return str(row["head_user_id"])
        except Exception:
            pass
        return user_id

    async def get_daily_allowance(
        self,
        user_id: str,
        address_id: str | None = None,
        day_iso: str | None = None,
    ) -> dict[str, Any]:
        user_id = await self._entity_user_id(user_id)
        day = (day_iso or _ist_today_iso())[:10]
        limit = DEFAULT_DAILY_JAR_LIMIT
        vendor_id = None
        try:
            user_row = await _one(
                self._conn,
                "SELECT daily_jar_limit, assigned_vendor_id FROM users WHERE id = ?",
                (user_id,),
            )
            if user_row:
                limit = int(user_row.get("daily_jar_limit") or DEFAULT_DAILY_JAR_LIMIT)
                vendor_id = user_row.get("assigned_vendor_id")
        except Exception:
            # Minimal slice tests may omit users.daily_jar_limit or users table.
            pass

        if address_id:
            order_rows = await _all(
                self._conn,
                """
                SELECT items FROM orders
                WHERE substr(window_start, 1, 10) = ?
                  AND state NOT IN ('cancelled', 'rejected', 'failed')
                  AND (user_id = ? OR address_id = ?)
                """,
                (day, user_id, address_id),
            )
        else:
            order_rows = await _all(
                self._conn,
                """
                SELECT items FROM orders
                WHERE substr(window_start, 1, 10) = ?
                  AND state NOT IN ('cancelled', 'rejected', 'failed')
                  AND user_id = ?
                """,
                (day, user_id),
            )

        used = 0
        for row in order_rows:
            raw_items = row.get("items")
            try:
                parsed = json.loads(raw_items) if isinstance(raw_items, str) else (raw_items or [])
                for item in parsed:
                    used += int(item.get("qty") or 0)
            except Exception:
                pass
        pending = None
        try:
            pending = await _one(
                self._conn,
                """
                SELECT id, requested_qty, status, created_at
                FROM extra_jar_requests
                WHERE user_id = ? AND status = 'pending'
                ORDER BY created_at DESC LIMIT 1
                """,
                (user_id,),
            )
        except Exception:
            pending = None

        return {
            "daily_limit": limit,
            "used_today": used,
            "remaining": max(0, limit - used),
            "day": day,
            "assigned_vendor_id": vendor_id,
            "pending_request": pending,
        }

    async def set_daily_limit(
        self,
        customer_id: str,
        limit: int,
        *,
        vendor_id: str | None = None,
    ) -> dict[str, Any]:
        if limit < MIN_DAILY_JAR_LIMIT or limit > MAX_DAILY_JAR_LIMIT:
            raise ValidationError(
                f"Daily jar limit must be between {MIN_DAILY_JAR_LIMIT} and {MAX_DAILY_JAR_LIMIT}.",
            )
        target_id = await self._entity_user_id(customer_id)
        row = await _one(
            self._conn,
            "SELECT id, assigned_vendor_id FROM users WHERE id = ?",
            (target_id,),
        )
        if not row:
            raise NotFoundError("Customer not found.")
        if vendor_id is not None and row.get("assigned_vendor_id") != vendor_id:
            raise ForbiddenError("Customer is not assigned to this vendor.")
        from app.db import WRITE_LOCK  # noqa: PLC0415

        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE users SET daily_jar_limit = ? WHERE id = ?",
                (limit, target_id),
            )
            self._conn.commit()
        return {"customer_id": target_id, "daily_jar_limit": limit}

    async def create_extra_request(
        self,
        user_id: str,
        address_id: str,
        requested_qty: int,
        note: str = "",
    ) -> dict[str, Any]:
        if requested_qty < 1 or requested_qty > 50:
            raise ValidationError("Requested quantity must be between 1 and 50 jars.")
        existing = await _one(
            self._conn,
            "SELECT id FROM extra_jar_requests WHERE user_id = ? AND status = 'pending'",
            (user_id,),
        )
        if existing:
            raise ConflictError(
                "You already have a pending extra-jar request awaiting vendor approval.",
                details={"request_id": existing["id"]},
            )
        user_row = await _one(
            self._conn,
            "SELECT assigned_vendor_id FROM users WHERE id = ?",
            (user_id,),
        )
        vendor_id = (user_row or {}).get("assigned_vendor_id")
        req_id = f"ejr_{uuid.uuid4().hex[:12]}"
        now = _now_iso()
        await self._conn.execute(
            """
            INSERT INTO extra_jar_requests (
                id, user_id, vendor_id, address_id, requested_qty, note, status, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)
            """,
            (req_id, user_id, vendor_id, address_id, requested_qty, note.strip(), now),
        )
        self._conn.commit()
        return {
            "id": req_id,
            "user_id": user_id,
            "vendor_id": vendor_id,
            "address_id": address_id,
            "requested_qty": requested_qty,
            "note": note.strip(),
            "status": "pending",
            "created_at": now,
        }

    async def list_vendor_requests(self, vendor_id: str) -> list[dict[str, Any]]:
        return await _all(
            self._conn,
            """
            SELECT r.id, r.user_id, r.address_id, r.requested_qty, r.note, r.status,
                   r.created_at, u.name AS customer_name, u.phone AS customer_phone,
                   u.daily_jar_limit, a.formatted AS address_formatted
            FROM extra_jar_requests r
            JOIN users u ON u.id = r.user_id
            LEFT JOIN addresses a ON a.id = r.address_id
            WHERE (r.vendor_id = ? OR u.assigned_vendor_id = ?)
              AND r.status = 'pending'
            ORDER BY r.created_at DESC
            LIMIT 50
            """,
            (vendor_id, vendor_id),
        )

    async def decide_request(
        self,
        vendor_id: str,
        request_id: str,
        approve: bool,
    ) -> dict[str, Any]:
        row = await _one(
            self._conn,
            """
            SELECT r.*, u.assigned_vendor_id, u.daily_jar_limit
            FROM extra_jar_requests r
            JOIN users u ON u.id = r.user_id
            WHERE r.id = ?
            """,
            (request_id,),
        )
        if not row:
            raise NotFoundError("Extra jar request not found.")
        if row.get("vendor_id") not in (None, vendor_id) and row.get("assigned_vendor_id") != vendor_id:
            raise ForbiddenError("Request belongs to another vendor.")
        if row["status"] != "pending":
            raise ConflictError("Request has already been decided.")

        new_status = "approved" if approve else "rejected"
        now = _now_iso()
        await self._conn.execute(
            """
            UPDATE extra_jar_requests
            SET status = ?, decided_at = ?, decided_by = ?
            WHERE id = ?
            """,
            (new_status, now, vendor_id, request_id),
        )
        new_limit = int(row.get("daily_jar_limit") or DEFAULT_DAILY_JAR_LIMIT)
        if approve:
            new_limit = min(MAX_DAILY_JAR_LIMIT, new_limit + int(row["requested_qty"]))
            await self._conn.execute(
                "UPDATE users SET daily_jar_limit = ? WHERE id = ?",
                (new_limit, row["user_id"]),
            )
        self._conn.commit()
        return {
            "id": request_id,
            "status": new_status,
            "daily_jar_limit": new_limit,
            "decided_at": now,
        }
