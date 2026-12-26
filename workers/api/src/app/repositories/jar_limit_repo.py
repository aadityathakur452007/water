"""D1-optimized repository for per-address/per-user daily jar limits and
vendor extra-jar approval requests.
"""

from __future__ import annotations

import calendar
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

    async def get_office_and_limit(self, user_id: str) -> tuple[bool, int]:
        """Return (is_office, daily_jar_limit) resolved for the household entity head."""
        target_id = await self._entity_user_id(user_id)
        is_office = False
        limit = DEFAULT_DAILY_JAR_LIMIT
        try:
            from app.db_schema import user_columns  # noqa: PLC0415

            u_cols = await user_columns(self._conn)
            sel = []
            if "is_office" in u_cols:
                sel.append("is_office")
            if "daily_jar_limit" in u_cols:
                sel.append("daily_jar_limit")
            if sel:
                row = await _one(
                    self._conn,
                    f"SELECT {', '.join(sel)} FROM users WHERE id = ?",  # noqa: S608
                    (target_id,),
                )
                if row:
                    if "is_office" in row:
                        is_office = bool(int(row.get("is_office") or 0))
                    if "daily_jar_limit" in row:
                        limit = max(
                            MIN_DAILY_JAR_LIMIT,
                            min(MAX_DAILY_JAR_LIMIT, int(row.get("daily_jar_limit") or DEFAULT_DAILY_JAR_LIMIT)),
                        )
        except Exception:
            pass
        return is_office, limit

    async def monthly_bill_status(
        self,
        user_id: str,
        dues_paise: int,
        *,
        today_iso: str | None = None,
    ) -> dict[str, Any]:
        """Compute running monthly bill & clamped due date (warn-only when overdue)."""
        target_id = await self._entity_user_id(user_id)
        dues = max(0, int(dues_paise or 0))
        tday = dt.date.fromisoformat((today_iso or _ist_today_iso())[:10])

        def _parse_date(val: Any) -> dt.date | None:
            raw = str(val or "").strip()[:10]
            if len(raw) != 10:
                return None
            try:
                return dt.date.fromisoformat(raw)
            except ValueError:
                return None

        sub_start: dt.date | None = None
        has_sub = False
        try:
            from app.db_schema import subscription_columns  # noqa: PLC0415

            sub_cols = await subscription_columns(self._conn)
            ca_filter = " AND canceled_at IS NULL" if "canceled_at" in sub_cols else ""
            bs_filter = " AND COALESCE(billing_status, 'active') != 'canceled'" if "billing_status" in sub_cols else ""
            created_sel = "created_at" if "created_at" in sub_cols else "NULL AS created_at"
            srow = await _one(
                self._conn,
                f"SELECT {created_sel}, next_run FROM subscriptions"  # noqa: S608
                f" WHERE user_id = ?{ca_filter}{bs_filter} ORDER BY rowid DESC LIMIT 1",
                (target_id,),
            )
            if srow is not None:
                has_sub = True
                sub_start = _parse_date(srow.get("created_at"))
        except Exception:
            pass

        if not has_sub and dues == 0:
            return {"monthly_bill_paise": 0, "monthly_due_date": None, "is_overdue": False}

        user_created: dt.date | None = None
        try:
            urow = await _one(self._conn, "SELECT created_at FROM users WHERE id = ?", (target_id,))
            if urow:
                user_created = _parse_date(urow.get("created_at"))
        except Exception:
            pass

        anchor_date = sub_start or user_created or tday
        anchor_day = anchor_date.day

        def _clamped_due(y: int, m: int) -> dt.date:
            last_day = calendar.monthrange(y, m)[1]
            return dt.date(y, m, min(anchor_day, last_day))

        def _next_month(y: int, m: int) -> tuple[int, int]:
            return (y + 1, 1) if m == 12 else (y, m + 1)

        due_this_month = _clamped_due(tday.year, tday.month)
        if sub_start is not None and sub_start.year == tday.year and sub_start.month == tday.month and dues == 0:
            ny, nm = _next_month(tday.year, tday.month)
            due_date = _clamped_due(ny, nm)
            is_overdue = False
        elif dues > 0:
            due_date = due_this_month
            is_overdue = tday > due_this_month
        else:
            if tday <= due_this_month:
                due_date = due_this_month
            else:
                ny, nm = _next_month(tday.year, tday.month)
                due_date = _clamped_due(ny, nm)
            is_overdue = False

        return {
            "monthly_bill_paise": dues,
            "monthly_due_date": due_date.isoformat(),
            "is_overdue": is_overdue,
        }

    async def get_daily_allowance(
        self,
        user_id: str,
        address_id: str | None = None,
        day_iso: str | None = None,
    ) -> dict[str, Any]:
        user_id = await self._entity_user_id(user_id)
        day = (day_iso or _ist_today_iso())[:10]
        is_office, limit = await self.get_office_and_limit(user_id)
        vendor_id = None
        try:
            user_row = await _one(
                self._conn,
                "SELECT assigned_vendor_id FROM users WHERE id = ?",
                (user_id,),
            )
            if user_row:
                vendor_id = user_row.get("assigned_vendor_id")
        except Exception:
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
            "is_office": is_office,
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
        from app.db_schema import user_columns  # noqa: PLC0415

        target_id = await self._entity_user_id(customer_id)
        u_cols = await user_columns(self._conn)
        origin_sel = ", created_by_vendor_id" if "created_by_vendor_id" in u_cols else ""
        row = await _one(
            self._conn,
            f"SELECT id, role, assigned_vendor_id{origin_sel} FROM users WHERE id = ?",  # noqa: S608
            (target_id,),
        )
        if not row or str(row.get("role") or "") != "user":
            raise NotFoundError("Customer not found.")
        if vendor_id is not None:
            assigned = row.get("assigned_vendor_id")
            created_by = row.get("created_by_vendor_id")
            if assigned != vendor_id and created_by != vendor_id:
                raise ForbiddenError("Customer is not assigned to this vendor.")
        from app.db import WRITE_LOCK  # noqa: PLC0415

        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE users SET daily_jar_limit = ? WHERE id = ?",
                (limit, target_id),
            )
            self._conn.commit()
        return {"customer_id": target_id, "daily_jar_limit": limit}

    async def set_office_flag(
        self,
        customer_id: str,
        is_office: bool,
        *,
        vendor_id: str | None = None,
        actor_id: str | None = None,
    ) -> dict[str, Any]:
        from app.core.db_utils import write_audit  # noqa: PLC0415
        from app.db import WRITE_LOCK  # noqa: PLC0415
        from app.db_schema import user_columns  # noqa: PLC0415

        u_cols = await user_columns(self._conn)
        if "is_office" not in u_cols:
            raise ValidationError("Office flag column is unavailable on this database.")
        target_id = await self._entity_user_id(customer_id)
        origin_sel = ", created_by_vendor_id" if "created_by_vendor_id" in u_cols else ""
        row = await _one(
            self._conn,
            f"SELECT id, role, assigned_vendor_id{origin_sel}, is_office FROM users WHERE id = ?",  # noqa: S608
            (target_id,),
        )
        if not row or str(row.get("role") or "") != "user":
            raise NotFoundError("Customer not found.")
        if vendor_id is not None:
            assigned = row.get("assigned_vendor_id")
            created_by = row.get("created_by_vendor_id")
            if assigned != vendor_id and created_by != vendor_id:
                raise ForbiddenError("Customer is not assigned to this vendor.")
        val = 1 if is_office else 0
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE users SET is_office = ? WHERE id = ?",
                (val, target_id),
            )
            await write_audit(
                self._conn,
                actor=actor_id or vendor_id or "admin",
                action="set_office",
                entity="user",
                entity_id=target_id,
                before=str(int(row.get("is_office") or 0)),
                after=str(val),
            )
            self._conn.commit()
        return {"customer_id": target_id, "is_office": bool(val)}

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
