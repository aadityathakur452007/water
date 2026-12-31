from __future__ import annotations

import datetime as _dt
import uuid

from app.core.errors import StaleConflictError
from app.db import WRITE_LOCK
from app.db_schema import subscription_columns
from app.services.subscription._common import (  # noqa: F401
    BILLING_MODES,
    Conn,
    InsufficientCreditError,
    MAX_PLAN_JARS,
    PAYMENT_METHODS,
    RESUME_LEAD_HOURS,
    ResumeTooSoonError,
    SCHEDULE_TYPES,
    SKIP_CUTOFF_HOUR,
    SubNotFoundError,
    SubValidationError,
    _advance,
    _due_today,
    _ensure_billing_mode,
    _monthly_estimate,
    _now,
    _parse_day,
    _parse_dt,
    _row,
)

class SubScheduleMixin:
    async def pause(
        self,
        user_id: str,
        sub_id: str,
        hold_from: object,
        hold_to: object,
        *,
        expected_version: int | None = None,
    ) -> dict:
        sub = await self.get_owned(user_id, sub_id)
        if sub is None:
            raise SubNotFoundError(message="Subscription not found.", details={"id": sub_id})
        if sub.get("canceled_at"):
            raise SubValidationError(message="Cannot modify a canceled subscription.", details={"id": sub_id})
        dfrom, dto = _parse_day(hold_from), _parse_day(hold_to)
        if dfrom is None or dto is None or dfrom > dto:
            raise SubValidationError(
                message="hold_from must be <= hold_to (YYYY-MM-DD).",
                details={"hold_from": hold_from, "hold_to": hold_to},
            )
        has_ver = "version" in await subscription_columns(self._conn)
        with WRITE_LOCK:
            try:
                if has_ver and expected_version is not None:
                    cur = await self._conn.execute(
                        "UPDATE subscriptions SET status = 'paused', hold_from = ?, hold_to = ?,"
                        " version = version + 1 WHERE id = ? AND version = ?",
                        (dfrom, dto, sub_id, int(expected_version)),
                    )
                    if getattr(cur, "rowcount", 0) == 0:
                        self._conn.rollback()
                        raise StaleConflictError(
                            message="Subscription was updated concurrently. Refresh and try again.",
                            details={"id": sub_id, "expected_version": int(expected_version)},
                        )
                elif has_ver:
                    await self._conn.execute(
                        "UPDATE subscriptions SET status = 'paused', hold_from = ?, hold_to = ?,"
                        " version = version + 1 WHERE id = ?",
                        (dfrom, dto, sub_id),
                    )
                else:
                    await self._conn.execute(
                        "UPDATE subscriptions SET status = 'paused', hold_from = ?, hold_to = ?"
                        " WHERE id = ?",
                        (dfrom, dto, sub_id),
                    )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        return await self.get_owned(user_id, sub_id)  # type: ignore[return-value]

    async def resume(
        self, user_id: str, sub_id: str, preferred_date: object,
        now: _dt.datetime | None = None,
        *,
        expected_version: int | None = None,
    ) -> dict:
        sub = await self.get_owned(user_id, sub_id)
        if sub is None:
            raise SubNotFoundError(message="Subscription not found.", details={"id": sub_id})
        if sub.get("canceled_at"):
            raise SubValidationError(message="Cannot modify a canceled subscription.", details={"id": sub_id})
        now = now or _now()
        pref = _parse_dt(preferred_date)
        if pref is None:
            raise SubValidationError(message="preferred_date must be ISO-8601.", details={})
        earliest = now + _dt.timedelta(hours=RESUME_LEAD_HOURS)
        if pref < earliest:  # >=24h guard (Bisleri ≥24h resume)
            raise ResumeTooSoonError(
                message="Resume needs 24h notice. Pick a later date.",
                details={"preferred_date": str(preferred_date),
                         "next_valid_date": earliest.isoformat()},
            )
        has_ver = "version" in await subscription_columns(self._conn)
        with WRITE_LOCK:
            try:
                if has_ver and expected_version is not None:
                    cur = await self._conn.execute(
                        "UPDATE subscriptions SET status = 'active', hold_from = NULL,"
                        " hold_to = NULL, next_run = ?, version = version + 1"
                        " WHERE id = ? AND version = ?",
                        (pref.date().isoformat(), sub_id, int(expected_version)),
                    )
                    if getattr(cur, "rowcount", 0) == 0:
                        self._conn.rollback()
                        raise StaleConflictError(
                            message="Subscription was updated concurrently. Refresh and try again.",
                            details={"id": sub_id, "expected_version": int(expected_version)},
                        )
                elif has_ver:
                    await self._conn.execute(
                        "UPDATE subscriptions SET status = 'active', hold_from = NULL,"
                        " hold_to = NULL, next_run = ?, version = version + 1 WHERE id = ?",
                        (pref.date().isoformat(), sub_id),
                    )
                else:
                    await self._conn.execute(
                        "UPDATE subscriptions SET status = 'active', hold_from = NULL,"
                        " hold_to = NULL, next_run = ? WHERE id = ?",
                        (pref.date().isoformat(), sub_id),
                    )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        return await self.get_owned(user_id, sub_id)  # type: ignore[return-value]

    async def skip(
        self, user_id: str, sub_id: str, date: object,
        now: _dt.datetime | None = None,
        *,
        expected_version: int | None = None,
    ) -> dict:
        sub = await self.get_owned(user_id, sub_id)
        if sub is None:
            raise SubNotFoundError(message="Subscription not found.", details={"id": sub_id})
        if sub.get("canceled_at"):
            raise SubValidationError(message="Cannot modify a canceled subscription.", details={"id": sub_id})
        day = _parse_day(date)
        now = now or _now()
        if day is None:
            raise SubValidationError(message="date must be YYYY-MM-DD.", details={})
        if day < now.date().isoformat():
            raise SubValidationError(message="Cannot skip a past date.", details={"date": day})
        late = 1 if (day == now.date().isoformat() and now.hour >= SKIP_CUTOFF_HOUR) else 0
        has_ver = "version" in await subscription_columns(self._conn)
        with WRITE_LOCK:
            try:
                if has_ver and expected_version is not None:
                    cur = await self._conn.execute(
                        "UPDATE subscriptions SET version = version + 1 WHERE id = ? AND version = ?",
                        (sub_id, int(expected_version)),
                    )
                    if getattr(cur, "rowcount", 0) == 0:
                        self._conn.rollback()
                        raise StaleConflictError(
                            message="Subscription was updated concurrently. Refresh and try again.",
                            details={"id": sub_id, "expected_version": int(expected_version)},
                        )
                elif has_ver:
                    await self._conn.execute(
                        "UPDATE subscriptions SET version = version + 1 WHERE id = ?",
                        (sub_id,),
                    )
                await self._conn.execute(
                    "INSERT OR IGNORE INTO skips(id, sub_id, date, late) VALUES (?, ?, ?, ?)",
                    (uuid.uuid4().hex, sub_id, day, late),
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        row = (await self._conn.execute(
            "SELECT id, sub_id, date, late FROM skips WHERE sub_id = ? AND date = ?",
            (sub_id, day),
        )).fetchone()
        out = _row(row)
        out["late_skip"] = bool(out["late"])
        if out["late_skip"]:
            out["cta"] = "Late skip — please call support so the vendor is informed."
        return out

    # -- due runner (job-callable; future cron calls this, never HTTP) -----

    async def process_due(self, today: object = None, limit: int = 60) -> dict:
        """Generate due-run descriptors + fire auto-resumes.

        Generated descriptors are NOT advanced here: the caller creates the
        order (and settles prepaid credit) first, then calls ``advance_due``.
        A failed creation leaves ``next_run`` due and records a backoff, so a
        cron failure can never skip a delivery. Skipped Sundays and resumes
        still advance in this pass. Bounded to ``limit`` rows per tick.
        """
        from app.core.time_utils import ist_today_iso  # noqa: PLC0415

        tday = _parse_day(today) if today is not None else ist_today_iso()
        assert tday is not None, "today must be a date"
        now = _now().isoformat()
        await _ensure_billing_mode(self._conn)
        resumed: list[dict] = []
        generated: list[dict] = []
        low_balance: list[dict] = []
        with WRITE_LOCK:
            try:
                paused = (await self._conn.execute(
                    "SELECT id, user_id FROM subscriptions"
                    " WHERE status = 'paused' AND canceled_at IS NULL"
                    " AND hold_to IS NOT NULL AND hold_to < ?"
                    " ORDER BY id LIMIT ?",
                    (tday, int(limit)),
                )).fetchall()
                if paused:
                    pids = [str(p["id"]) for p in paused]
                    marks = ",".join("?" * len(pids))
                    await self._conn.execute(
                        "UPDATE subscriptions SET status = 'active',"
                        " hold_from = NULL, hold_to = NULL"
                        f" WHERE status = 'paused' AND id IN ({marks})",
                        tuple(pids),
                    )
                    for p in paused:
                        resumed.append({"sub_id": p["id"], "user_id": p["user_id"]})
                due = (await self._conn.execute(
                    "SELECT * FROM subscriptions"
                    " WHERE status = 'active' AND canceled_at IS NULL AND next_run <> ''"
                    " AND next_run <= ?"
                    " AND (due_retry_at IS NULL OR due_retry_at <= ?)"
                    " AND NOT (hold_from IS NOT NULL AND hold_to IS NOT NULL"
                    "          AND hold_from <= next_run AND next_run <= hold_to)"
                    " ORDER BY next_run, id LIMIT ?",
                    (tday, now, int(limit)),
                )).fetchall()
                vendor_by_user: dict[str, str] = {}
                leaves_by_vendor: dict[str, list[dict]] = {}
                if due:
                    uids = sorted({str(s["user_id"]) for s in due})
                    umarks = ",".join("?" * len(uids))
                    try:
                        urows = (await self._conn.execute(
                            f"SELECT id, assigned_vendor_id FROM users WHERE id IN ({umarks})",  # noqa: S608
                            tuple(uids),
                        )).fetchall()
                        for ur in urows:
                            if ur["assigned_vendor_id"]:
                                vendor_by_user[str(ur["id"])] = str(ur["assigned_vendor_id"])
                        vids = sorted(set(vendor_by_user.values()))
                        if vids:
                            vmarks = ",".join("?" * len(vids))
                            lrows = (await self._conn.execute(
                                f"SELECT vendor_id, start_date, end_date, cover_vendor_id"  # noqa: S608
                                f" FROM vendor_leaves WHERE status = 'approved' AND end_date >= ? AND vendor_id IN ({vmarks})",
                                (min(str(s["next_run"]) for s in due), *vids),
                            )).fetchall()
                            for lr in lrows:
                                leaves_by_vendor.setdefault(str(lr["vendor_id"]), []).append(dict(lr))
                    except Exception:
                        vendor_by_user = {}
                        leaves_by_vendor = {}

                skipped_leave: list[dict] = []
                for s in due:
                    d = _dt.date.fromisoformat(s["next_run"])
                    d_str = d.isoformat()
                    if await self._skipped(s["id"], d_str):
                        await self._advance_past(s, _dt.date.fromisoformat(tday))
                        continue
                    vid = vendor_by_user.get(str(s["user_id"]))
                    active_leave = None
                    if vid:
                        for lr in leaves_by_vendor.get(vid, ()):
                            if str(lr["start_date"]) <= d_str <= str(lr["end_date"]):
                                active_leave = lr
                                break
                    cover_vid: str | None = None
                    if active_leave is not None and vid:
                        from app.services.dispatch_service import resolve_cover_vendor  # noqa: PLC0415

                        cover_vid = await resolve_cover_vendor(
                            self._conn,
                            vid,
                            d_str,
                            address_id=str(s["address_id"] or ""),
                            explicit_cover_id=(
                                str(active_leave["cover_vendor_id"])
                                if active_leave.get("cover_vendor_id")
                                else None
                            ),
                        )
                        if not cover_vid:
                            await self._advance_past(s, _dt.date.fromisoformat(tday))
                            skipped_leave.append({
                                "sub_id": s["id"],
                                "user_id": s["user_id"],
                                "vendor_id": vid,
                                "date": d_str,
                            })
                            continue
                    desc = {
                        "sub_id": s["id"], "user_id": s["user_id"],
                        "address_id": s["address_id"], "qty": s["qty"],
                        "sku_mix": s["sku_mix"], "window": s["window"],
                        "payment_method": "cod",
                        "billing_mode": "monthly_postpaid",
                        "date": d_str,
                    }
                    if cover_vid:
                        desc["cover_vendor_id"] = cover_vid
                    generated.append(desc)
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        out: dict = {"date": tday, "generated": generated, "resumed": resumed,
                     "low_balance": low_balance}
        if skipped_leave:
            out["skipped_leave"] = skipped_leave
        return out

    async def due_backlog(self, today: object = None) -> int:
        """Count due subs with the same filters as ``process_due``."""
        from app.core.time_utils import ist_today_iso  # noqa: PLC0415

        tday = _parse_day(today) if today is not None else ist_today_iso()
        assert tday is not None, "today must be a date"
        row = (await self._conn.execute(
            "SELECT COUNT(*) c FROM subscriptions"
            " WHERE status = 'active' AND canceled_at IS NULL AND next_run <> ''"
            " AND next_run <= ?"
            " AND (due_retry_at IS NULL OR due_retry_at <= ?)"
            " AND NOT (hold_from IS NOT NULL AND hold_to IS NOT NULL"
            "          AND hold_from <= next_run AND next_run <= hold_to)",
            (tday, _now().isoformat()),
        )).fetchone()
        return int(row["c"]) if row is not None else 0

    async def advance_due(self, sub_id: str, expected_next_run: str,
                          today: object = None) -> bool:
        """Advance ``next_run`` only if it still equals the processed date.

        Called after the order exists and prepaid credit is settled. A lost
        CAS means another tick already advanced it; harmless. Resets retry
        state so the plan is eligible on its next schedule.
        """
        sub = (await self._conn.execute(
            "SELECT next_run, schedule_type, recurrence FROM subscriptions WHERE id = ?",
            (sub_id,),
        )).fetchone()
        if sub is None or str(sub["next_run"]) != str(expected_next_run):
            return False
        from app.core.time_utils import ist_today_iso  # noqa: PLC0415

        tday = _parse_day(today) if today is not None else ist_today_iso()
        assert tday is not None, "today must be a date"
        nxt = _advance(_dt.date.fromisoformat(str(expected_next_run)),
                       sub["schedule_type"], sub["recurrence"])
        guard = 0
        while nxt <= _dt.date.fromisoformat(tday) and guard < 370:
            guard += 1
            nxt = _advance(nxt, sub["schedule_type"], sub["recurrence"])
        with WRITE_LOCK:
            cur = await self._conn.execute(
                "UPDATE subscriptions SET next_run = ?, due_attempts = 0,"
                " due_last_error = NULL, due_retry_at = NULL"
                " WHERE id = ? AND next_run = ?",
                (nxt.isoformat(), sub_id, str(expected_next_run)),
            )
            self._conn.commit()
            return cur.rowcount > 0

    async def record_due_failure(self, sub_id: str, code: str,
                                 message: str = "") -> dict:
        """Record a failed due run and back off 15m → 24h (no dead-letter)."""
        row = (await self._conn.execute(
            "SELECT due_attempts FROM subscriptions WHERE id = ?", (sub_id,)
        )).fetchone()
        attempts = int(row["due_attempts"] or 0) + 1 if row is not None else 1
        delay = min(15 * 60 * (2 ** (attempts - 1)), 24 * 3600)
        retry_at = (_now() + _dt.timedelta(seconds=delay)).isoformat()
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE subscriptions SET due_attempts = due_attempts + 1,"
                " due_last_error = ?, due_retry_at = ? WHERE id = ?",
                (str(message or code)[:200], retry_at, sub_id),
            )
            self._conn.commit()
        return {"sub_id": sub_id, "attempts": attempts, "code": code,
                "retry_at": retry_at, "retry_after_s": delay}

    # -- internals --------------------------------------------------------

    async def _advance_past(self, sub: dict, today: _dt.date) -> None:
        nxt = _advance(_dt.date.fromisoformat(sub["next_run"]),
                       sub["schedule_type"], sub["recurrence"])
        guard = 0
        while nxt <= today and guard < 370:
            guard += 1
            nxt = _advance(nxt, sub["schedule_type"], sub["recurrence"])
        await self._conn.execute(
            "UPDATE subscriptions SET next_run = ? WHERE id = ? AND next_run = ?",
            (nxt.isoformat(), sub["id"], sub["next_run"]),
        )

    async def _skipped(self, sub_id: str, day: str) -> bool:
        return (await self._conn.execute(
            "SELECT 1 FROM skips WHERE sub_id = ? AND date = ?", (sub_id, day)
        )).fetchone() is not None

    async def _owned_address(self, user_id: str, address_id: str) -> bool:
        try:
            row = (await self._conn.execute(
                "SELECT 1 FROM addresses WHERE id = ? AND user_id = ?", (address_id, user_id)
            )).fetchone()
        except Exception:
            return True  # addresses slice not migrated yet -> don't block
        return row is not None

    def _default_next_run(self) -> str:
        from app.core.time_utils import ist_today_iso  # noqa: PLC0415

        nxt = _dt.date.fromisoformat(ist_today_iso()) + _dt.timedelta(days=1)
        return nxt.isoformat()
