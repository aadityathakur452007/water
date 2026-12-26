"""Ledger repository — the only place that touches ``ledger``/``ledger_events`` SQL.

All money integer paise. Writes are parameterized (ssdlc). The never-negative
held guard raises 422 before any write. ``commit=False`` lets OrderRepo fold a
deposit entry into its single-transaction order insert (caller holds WRITE_LOCK).

Async (Phase-B T2): methods await the shared facade (D1 in prod, sqlite
locally) — call shapes are otherwise unchanged.
"""

from __future__ import annotations

import datetime as _dt

from app.core.errors import AppError
from app.core.ids import new_uuid7
from app.db import WRITE_LOCK
from app.db_d1 import AsyncSqliteConn, D1Conn

Conn = D1Conn | AsyncSqliteConn

_CHUNK = 90  # D1 allows 100 bound parameters per statement


class HoldNegativeError(AppError):
    code = "HOLD_NEGATIVE"
    status_code = 422


def _now() -> str:
    return _dt.datetime.now(_dt.timezone.utc).isoformat()


def _kind(d_held: int, d_deposit: int, d_dues: int, d_advance: int = 0) -> str:
    if d_deposit:
        return "deposit"
    if d_held:
        return "hold"
    if d_dues:
        return "dues"
    if d_advance:
        return "advance"
    return "adjust"


def _split_ref(ref: str) -> tuple[str, str]:
    if ":" in ref:
        t, _, i = ref.partition(":")
        return t, i
    return "", ref


class LedgerRepo:
    """Data access for the customer ledger + its audit trail."""

    def __init__(self, conn: Conn):
        self._conn = conn

    async def get(self, customer_id: str) -> dict:
        # One SELECT on 046+ schemas (advance included); pre-046 schemas
        # fall back to the legacy column list with advance=0.
        try:
            row = (
                await self._conn.execute(
                    "SELECT customer_id, held, deposit_paid, deposit_refunded, dues,"
                    " wallet_balance, rate_override, advance_paise FROM ledger WHERE customer_id = ?",
                    (customer_id,),
                )
            ).fetchone()
        except Exception:
            row = (
                await self._conn.execute(
                    "SELECT customer_id, held, deposit_paid, deposit_refunded, dues,"
                    " wallet_balance, rate_override, 0 AS advance_paise FROM ledger WHERE customer_id = ?",
                    (customer_id,),
                )
            ).fetchone()
        if row is None:
            return {
                "customer_id": customer_id,
                "held": 0,
                "deposit_paid": 0,
                "deposit_refunded": 0,
                "dues": 0,
                "wallet_balance": 0,
                "rate_override": None,
                "advance_paise": 0,
            }
        out = dict(row)
        out["advance_paise"] = int(out.get("advance_paise") or 0)
        return out

    async def advance_balance(self, customer_id: str) -> int:
        return int((await self.get(customer_id)).get("advance_paise") or 0)

    async def held_for_customers(self, customer_ids: list[str]) -> dict[str, int]:
        """Held-jar counts for many customers (chunked for D1's parameter cap)."""
        ids = list(dict.fromkeys(c for c in customer_ids if c))
        out: dict[str, int] = {}
        for i in range(0, len(ids), _CHUNK):
            chunk = ids[i:i + _CHUNK]
            marks = ",".join("?" * len(chunk))
            rows = (await self._conn.execute(
                f"SELECT customer_id, held FROM ledger WHERE customer_id IN ({marks})",
                tuple(chunk),
            )).fetchall()
            out.update({r["customer_id"]: int(r["held"]) for r in rows})
        return out

    async def held_and_dues_for_customers(self, customer_ids: list[str]) -> tuple[dict[str, int], dict[str, int]]:
        """Single-query batch lookup for both held-jars and dues (preserves 4-query budget)."""
        ids = list(dict.fromkeys(c for c in customer_ids if c))
        held_out: dict[str, int] = {}
        dues_out: dict[str, int] = {}
        for i in range(0, len(ids), _CHUNK):
            chunk = ids[i:i + _CHUNK]
            marks = ",".join("?" * len(chunk))
            rows = (await self._conn.execute(
                f"SELECT customer_id, held, dues FROM ledger WHERE customer_id IN ({marks})",
                tuple(chunk),
            )).fetchall()
            for r in rows:
                held_out[r["customer_id"]] = int(r["held"] or 0)
                dues_out[r["customer_id"]] = max(0, int(r["dues"] or 0))
        return held_out, dues_out

    async def apply_event(
        self,
        customer_id: str,
        d_held: int = 0,
        d_deposit: int = 0,
        d_dues: int = 0,
        d_advance: int = 0,
        ref: str = "",
        actor: str = "system",
        reason: str = "",
        commit: bool = True,
    ) -> dict:
        """Mutate ledger + append audit event. Never lets held go negative."""
        if commit:
            with WRITE_LOCK:
                row = await self._apply(customer_id, d_held, d_deposit, d_dues, d_advance, ref, actor, reason)
                self._conn.commit()
                return row
        return await self._apply(customer_id, d_held, d_deposit, d_dues, d_advance, ref, actor, reason)

    def build_event_stmts(
        self,
        customer_id: str,
        d_held: int = 0,
        d_deposit: int = 0,
        d_dues: int = 0,
        d_advance: int = 0,
        ref: str = "",
        actor: str = "system",
        reason: str = "",
        guard: tuple[str, tuple] | None = None,
    ) -> list[tuple[str, tuple]]:
        """Build SQL statements for mutating ledger + audit event for batch execution.

        ``guard`` is an optional ``(sql_condition, params)``; when present both
        statements only write if the condition is true. Money batches use this
        with a CAS token so a losing concurrent request writes nothing.
        """
        paid = max(0, int(d_deposit))
        refunded = max(0, -int(d_deposit))
        ref_type, ref_id = _split_ref(ref)
        where, guard_params = guard if guard else ("", ())
        suffix = f" WHERE {where}" if where else ""
        if int(d_advance) != 0:
            # Advance-moving events only (046+): callers probe the column
            # first and pass d_advance=0 on pre-046 schemas, so the legacy
            # statement shapes above stay byte-identical everywhere else.
            return [
                (
                    "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues,"
                    " advance_paise)"
                    f" SELECT ?, ?, ?, ?, ?, ?{suffix}"
                    " ON CONFLICT(customer_id) DO UPDATE SET held = held + excluded.held,"
                    " deposit_paid = deposit_paid + excluded.deposit_paid,"
                    " deposit_refunded = deposit_refunded + excluded.deposit_refunded,"
                    " dues = dues + excluded.dues,"
                    " advance_paise = MAX(0, ledger.advance_paise + excluded.advance_paise)",
                    (customer_id, int(d_held), paid, refunded, int(d_dues), int(d_advance), *guard_params),
                ),
                (
                    "INSERT INTO ledger_events(id, customer_id, kind, d_held, d_deposit, d_dues,"
                    " d_advance, ref_type, ref_id, actor_id, reason, created_at)"
                    f" SELECT ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?{suffix}",
                    (
                        new_uuid7(),
                        customer_id,
                        _kind(int(d_held), int(d_deposit), int(d_dues), int(d_advance)),
                        int(d_held),
                        int(d_deposit),
                        int(d_dues),
                        int(d_advance),
                        ref_type,
                        ref_id,
                        actor,
                        reason,
                        _now(),
                        *guard_params,
                    ),
                ),
            ]
        return [
            (
                "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues)"
                f" SELECT ?, ?, ?, ?, ?{suffix}"
                " ON CONFLICT(customer_id) DO UPDATE SET held = held + excluded.held,"
                " deposit_paid = deposit_paid + excluded.deposit_paid,"
                " deposit_refunded = deposit_refunded + excluded.deposit_refunded,"
                " dues = dues + excluded.dues",
                (customer_id, int(d_held), paid, refunded, int(d_dues), *guard_params),
            ),
            (
                "INSERT INTO ledger_events(id, customer_id, kind, d_held, d_deposit, d_dues,"
                " ref_type, ref_id, actor_id, reason, created_at)"
                f" SELECT ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?{suffix}",
                (
                    new_uuid7(),
                    customer_id,
                    _kind(int(d_held), int(d_deposit), int(d_dues)),
                    int(d_held),
                    int(d_deposit),
                    int(d_dues),
                    ref_type,
                    ref_id,
                    actor,
                    reason,
                    _now(),
                    *guard_params,
                ),
            ),
        ]

    async def _apply(
        self,
        customer_id: str,
        d_held: int,
        d_deposit: int,
        d_dues: int,
        d_advance: int,
        ref: str,
        actor: str,
        reason: str,
    ) -> dict:
        cur = await self.get(customer_id)
        if cur["held"] + int(d_held) < 0:
            raise HoldNegativeError(
                message="Ledger held jars cannot go negative.",
                details={"held": cur["held"], "d_held": int(d_held)},
            )
        # Advance balance never goes negative: clamp consumption to balance.
        d_advance = max(-int(cur.get("advance_paise") or 0), int(d_advance))
        paid = max(0, int(d_deposit))
        refunded = max(0, -int(d_deposit))
        has_adv = False
        if d_advance != 0:
            # Probe only on advance-moving events (046+ schemas); the legacy
            # path stays at the original query count on every other event.
            from app.db_schema import ledger_columns, ledger_event_columns  # noqa: PLC0415

            has_adv = (
                "advance_paise" in await ledger_columns(self._conn)
                and "d_advance" in await ledger_event_columns(self._conn)
            )
        if has_adv and d_advance != 0:
            await self._conn.execute(
                "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues,"
                " advance_paise)"
                " VALUES (?, ?, ?, ?, ?, ?)"
                " ON CONFLICT(customer_id) DO UPDATE SET held = held + excluded.held,"
                " deposit_paid = deposit_paid + excluded.deposit_paid,"
                " deposit_refunded = deposit_refunded + excluded.deposit_refunded,"
                " dues = dues + excluded.dues,"
                " advance_paise = MAX(0, ledger.advance_paise + excluded.advance_paise)",
                (customer_id, int(d_held), paid, refunded, int(d_dues), d_advance),
            )
            ref_type, ref_id = _split_ref(ref)
            await self._conn.execute(
                "INSERT INTO ledger_events(id, customer_id, kind, d_held, d_deposit, d_dues,"
                " d_advance, ref_type, ref_id, actor_id, reason, created_at)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    new_uuid7(),
                    customer_id,
                    _kind(int(d_held), int(d_deposit), int(d_dues), d_advance),
                    int(d_held),
                    int(d_deposit),
                    int(d_dues),
                    d_advance,
                    ref_type,
                    ref_id,
                    actor,
                    reason,
                    _now(),
                ),
            )
            return await self.get(customer_id)
        await self._conn.execute(
            "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues)"
            " VALUES (?, ?, ?, ?, ?)"
            " ON CONFLICT(customer_id) DO UPDATE SET held = held + excluded.held,"
            " deposit_paid = deposit_paid + excluded.deposit_paid,"
            " deposit_refunded = deposit_refunded + excluded.deposit_refunded,"
            " dues = dues + excluded.dues",
            (customer_id, int(d_held), paid, refunded, int(d_dues)),
        )
        ref_type, ref_id = _split_ref(ref)
        await self._conn.execute(
            "INSERT INTO ledger_events(id, customer_id, kind, d_held, d_deposit, d_dues,"
            " ref_type, ref_id, actor_id, reason, created_at)"
            " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                new_uuid7(),
                customer_id,
                _kind(int(d_held), int(d_deposit), int(d_dues), d_advance),
                int(d_held),
                int(d_deposit),
                int(d_dues),
                ref_type,
                ref_id,
                actor,
                reason,
                _now(),
            ),
        )
        return await self.get(customer_id)

    async def history(self, customer_id: str, limit: int = 50) -> list[dict]:
        rows = (
            await self._conn.execute(
                "SELECT id, kind, d_held, d_deposit, d_dues, ref_type, ref_id,"
                " actor_id, reason, created_at FROM ledger_events"
                " WHERE customer_id = ? ORDER BY created_at DESC LIMIT ?",
                (customer_id, max(1, min(int(limit), 100))),
            )
        ).fetchall()
        return [dict(r) for r in rows]

    async def award_referral_credit_locked(
        self,
        referee_id: str,
        *,
        order_id: str | None = None,
        actor: str = "system",
        amount_paise: int = 3000,
    ) -> dict | None:
        """Inside WRITE_LOCK (uncommitted): award once-only ₹30 advance credit to referrer."""
        if not referee_id:
            return None
        try:
            from app.db_schema import user_columns  # noqa: PLC0415

            u_cols = await user_columns(self._conn)
            if "referred_by_user_id" not in u_cols:
                return None
            rrow = (await self._conn.execute(
                "SELECT referred_by_user_id FROM users WHERE id = ?",
                (referee_id,),
            )).fetchone()
            ref_id = str(rrow["referred_by_user_id"] or "") if rrow else ""
            if not ref_id or ref_id == referee_id:
                return None
            del_sel = ", deleted_at" if "deleted_at" in u_cols else ""
            req_sel = ", deletion_requested_at" if "deletion_requested_at" in u_cols else ""
            referrer = (await self._conn.execute(
                f"SELECT id, role, suspended{del_sel}{req_sel} FROM users WHERE id = ?",  # noqa: S608
                (ref_id,),
            )).fetchone()
            if referrer is None or str(referrer["role"]) != "user" or bool(referrer["suspended"]):
                return None
            if "deleted_at" in u_cols and referrer["deleted_at"]:
                return None
            if "deletion_requested_at" in u_cols and referrer["deletion_requested_at"]:
                return None
            cur = await self._conn.execute(
                "INSERT OR IGNORE INTO referral_credits"
                " (id, referee_id, referrer_id, order_id, amount_paise, created_at)"
                " VALUES (?, ?, ?, ?, ?, ?)",
                (new_uuid7(), referee_id, ref_id, order_id, int(amount_paise), _now()),
            )
            if not (cur.rowcount and cur.rowcount > 0):
                return None
        except Exception:
            return None
        await self._apply(
            ref_id,
            0,
            0,
            0,
            int(amount_paise),
            ref=f"referral:{referee_id}",
            actor=actor,
            reason="referral reward credit",
        )
        from app.services.notifications import record_notification  # noqa: PLC0415

        await record_notification(
            self._conn,
            user_id=ref_id,
            event_type="referral_credited",
            entity_type="referral",
            entity_id=referee_id,
            payload={"amount_paise": int(amount_paise), "order_id": order_id},
        )
        return {"referee_id": referee_id, "referrer_id": ref_id, "amount_paise": int(amount_paise)}
