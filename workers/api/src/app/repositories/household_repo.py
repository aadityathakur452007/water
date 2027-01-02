"""Household repository: parameterized D1/SQLite access for households and members."""

from __future__ import annotations

import datetime as _dt
import sqlite3
from typing import Any

from app.core.errors import ConflictError
from app.core.ids import new_uuid7
from app.core.time_utils import utc_now_iso
from app.db import WRITE_LOCK


class HouseholdRepo:
    """SQL boundary for ``households`` and ``household_members``."""

    def __init__(self, conn: Any):
        self._conn = conn

    async def get_household_by_head(self, head_user_id: str) -> dict | None:
        row = (await self._conn.execute(
            "SELECT * FROM households WHERE head_user_id = ?",
            (head_user_id,),
        )).fetchone()
        return dict(row) if row is not None else None

    async def get_or_create_household(self, head_user_id: str) -> dict:
        existing = await self.get_household_by_head(head_user_id)
        if existing is not None:
            return existing
        hh_id = new_uuid7()
        now = utc_now_iso()
        with WRITE_LOCK:
            await self._conn.execute(
                "INSERT OR IGNORE INTO households(id, head_user_id, status, created_at, updated_at)"
                " VALUES (?, ?, 'active', ?, ?)",
                (hh_id, head_user_id, now, now),
            )
            self._conn.commit()
        created = await self.get_household_by_head(head_user_id)
        assert created is not None
        return created

    async def list_members(self, household_id: str) -> list[dict]:
        rows = (await self._conn.execute(
            "SELECT hm.*, u.name AS member_name"
            " FROM household_members hm"
            " LEFT JOIN users u ON u.id = hm.member_user_id"
            " WHERE hm.household_id = ? AND hm.status IN ('active', 'pending_invite')"
            " ORDER BY CASE hm.status WHEN 'active' THEN 0 ELSE 1 END, hm.created_at ASC",
            (household_id,),
        )).fetchall()
        return [dict(r) for r in rows]

    async def get_member_for_head(self, household_id: str, member_id: str) -> dict | None:
        row = (await self._conn.execute(
            "SELECT hm.*, u.name AS member_name"
            " FROM household_members hm"
            " LEFT JOIN users u ON u.id = hm.member_user_id"
            " WHERE hm.id = ? AND hm.household_id = ?",
            (member_id, household_id),
        )).fetchone()
        return dict(row) if row is not None else None

    async def get_active_membership(self, actor_user_id: str) -> dict | None:
        row = (await self._conn.execute(
            "SELECT hm.*, hu.name AS head_name, hu.phone AS head_phone"
            " FROM household_members hm"
            " JOIN users hu ON hu.id = hm.head_user_id"
            " WHERE hm.member_user_id = ? AND hm.status = 'active'"
            " LIMIT 1",
            (actor_user_id,),
        )).fetchone()
        return dict(row) if row is not None else None

    async def resolve_head_id(self, user_id: str) -> str:
        try:
            mem = await self.get_active_membership(user_id)
            if mem and mem.get("head_user_id"):
                return str(mem["head_user_id"])
        except Exception:
            pass
        return str(user_id)

    async def get_pending_invite_for_actor(self, actor_user_id: str, phone: str) -> dict | None:
        now = utc_now_iso()
        row = (await self._conn.execute(
            "SELECT hm.*, hu.name AS head_name"
            " FROM household_members hm"
            " JOIN users hu ON hu.id = hm.head_user_id"
            " WHERE (hm.member_user_id = ? OR (hm.member_user_id IS NULL AND hm.invited_phone = ?))"
            " AND hm.status = 'pending_invite' AND hm.invite_expires_at > ?"
            " ORDER BY hm.created_at DESC LIMIT 1",
            (actor_user_id, phone, now),
        )).fetchone()
        return dict(row) if row is not None else None

    async def get_valid_pending_invite_by_phone(self, phone_e164: str) -> dict | None:
        now = utc_now_iso()
        row = (await self._conn.execute(
            "SELECT hm.*, hu.name AS head_name"
            " FROM household_members hm"
            " JOIN users hu ON hu.id = hm.head_user_id"
            " WHERE hm.invited_phone = ? AND hm.status = 'pending_invite'"
            " AND hm.invite_expires_at > ?"
            " ORDER BY hm.created_at DESC LIMIT 1",
            (phone_e164, now),
        )).fetchone()
        return dict(row) if row is not None else None

    async def has_live_slot_for_phone(self, phone_e164: str) -> bool:
        now = utc_now_iso()
        row = (await self._conn.execute(
            "SELECT 1 FROM household_members"
            " WHERE invited_phone = ? AND ("
            "   status = 'active' OR (status = 'pending_invite' AND invite_expires_at > ?)"
            " ) LIMIT 1",
            (phone_e164, now),
        )).fetchone()
        return row is not None

    async def active_rejoin_cooldown(self, household_id: str, phone_e164: str) -> str | None:
        now = utc_now_iso()
        row = (await self._conn.execute(
            "SELECT cooldown_until FROM household_members"
            " WHERE household_id = ? AND invited_phone = ?"
            " AND cooldown_until IS NOT NULL AND cooldown_until > ?"
            " ORDER BY cooldown_until DESC LIMIT 1",
            (household_id, phone_e164, now),
        )).fetchone()
        return str(row["cooldown_until"]) if row is not None else None

    async def is_eligible_rejoin_user(self, household_id: str, phone_e164: str) -> str | None:
        """Return user_id if phone belongs ONLY to a departed invite-created member
        of THIS household with zero standalone orders, ledger, addresses, or plans."""
        urow = (await self._conn.execute(
            "SELECT id, role, created_via, suspended, deleted_at FROM users WHERE phone = ?",
            (phone_e164,),
        )).fetchone()
        if urow is None:
            return None
        if urow["role"] != "user" or urow["created_via"] != "household_invite" or urow["suspended"] or urow["deleted_at"]:
            return None
        uid = str(urow["id"])
        # Must have prior membership in THIS household and no active/pending membership anywhere
        prior = (await self._conn.execute(
            "SELECT 1 FROM household_members WHERE household_id = ? AND member_user_id = ?"
            " AND status IN ('removed', 'left', 'declined', 'expired') LIMIT 1",
            (household_id, uid),
        )).fetchone()
        if prior is None:
            return None
        live = (await self._conn.execute(
            "SELECT 1 FROM household_members WHERE member_user_id = ? AND status IN ('active', 'pending_invite') LIMIT 1",
            (uid,),
        )).fetchone()
        if live is not None:
            return None
        standalone = (await self._conn.execute(
            "SELECT"
            " (SELECT COUNT(*) FROM orders WHERE user_id = ?) AS o_cnt,"
            " (SELECT COUNT(*) FROM subscriptions WHERE user_id = ?) AS s_cnt,"
            " (SELECT COUNT(*) FROM addresses WHERE user_id = ?) AS a_cnt,"
            " (SELECT COUNT(*) FROM ledger_events WHERE customer_id = ?) AS l_cnt",
            (uid, uid, uid, uid),
        )).fetchone()
        if standalone is None or any(int(standalone[k] or 0) > 0 for k in ("o_cnt", "s_cnt", "a_cnt", "l_cnt")):
            return None
        return uid

    async def count_monthly_churn(self, household_id: str, days: int = 30) -> int:
        since = (_dt.datetime.now(_dt.timezone.utc) - _dt.timedelta(days=days)).isoformat()
        row = (await self._conn.execute(
            "SELECT COUNT(*) AS n FROM household_members"
            " WHERE household_id = ? AND created_at >= ?",
            (household_id, since),
        )).fetchone()
        return int(row["n"] or 0) if row is not None else 0

    async def expire_stale_invites(self, *, household_id: str | None = None) -> int:
        now = utc_now_iso()
        with WRITE_LOCK:
            if household_id:
                cur = await self._conn.execute(
                    "UPDATE household_members SET status = 'expired', updated_at = ?"
                    " WHERE household_id = ? AND status = 'pending_invite' AND invite_expires_at <= ?",
                    (now, household_id, now),
                )
            else:
                cur = await self._conn.execute(
                    "UPDATE household_members SET status = 'expired', updated_at = ?"
                    " WHERE status = 'pending_invite' AND invite_expires_at <= ?",
                    (now, now),
                )
            self._conn.commit()
            return int(cur.rowcount or 0)

    async def atomic_insert_invite(
        self,
        *,
        household_id: str,
        head_user_id: str,
        invited_phone: str,
        role: str,
        ttl_hours: int,
        max_non_head: int,
        member_user_id: str | None = None,
    ) -> dict:
        """Atomically enforce <= max_non_head active+pending members under WRITE_LOCK."""
        inv_id = new_uuid7()
        now_dt = _dt.datetime.now(_dt.timezone.utc)
        now = now_dt.isoformat()
        expires = (now_dt + _dt.timedelta(hours=ttl_hours)).isoformat()
        with WRITE_LOCK:
            try:
                cur = await self._conn.execute(
                    "INSERT INTO household_members("
                    " id, household_id, head_user_id, member_user_id, invited_phone, role,"
                    " status, invited_by_user_id, invite_expires_at, created_at, updated_at)"
                    " SELECT ?, ?, ?, ?, ?, ?, 'pending_invite', ?, ?, ?, ?"
                    " WHERE (SELECT COUNT(*) FROM household_members"
                    "        WHERE household_id = ? AND status IN ('pending_invite', 'active')) < ?",
                    (
                        inv_id, household_id, head_user_id, member_user_id, invited_phone,
                        role, head_user_id, expires, now, now, household_id, max_non_head,
                    ),
                )
                self._conn.commit()
            except sqlite3.IntegrityError as exc:
                self._conn.rollback()
                raise ConflictError(
                    message="This phone number already exists or cannot be added.",
                    details={"code": "HOUSEHOLD_PHONE_CONFLICT"},
                ) from exc
        if int(cur.rowcount or 0) == 0:
            raise ConflictError(
                message="Your household already has the maximum of 5 phones (including pending invites).",
                details={"code": "HOUSEHOLD_CAP_REACHED", "max_members": max_non_head},
            )
        row = (await self._conn.execute(
            "SELECT * FROM household_members WHERE id = ?", (inv_id,),
        )).fetchone()
        assert row is not None
        return dict(row)

    async def active_member_user_ids(self, head_user_id: str) -> list[str]:
        rows = (await self._conn.execute(
            "SELECT member_user_id FROM household_members"
            " WHERE head_user_id = ? AND status = 'active' AND member_user_id IS NOT NULL",
            (head_user_id,),
        )).fetchall()
        return [str(r["member_user_id"]) for r in rows]
