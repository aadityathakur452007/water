"""Account deletion: request → 20-day grace → cron purge to tombstone (055, ADR-303).

Spec: ``Feature_docs/account-deletion-purge/spec.md``. No new Worker: the purge
runs inside the existing ``water`` cron tick (``scheduler.run_all``). Fresh login
(password or access code) before ``deletion_purge_after`` cancels the request —
``AuthService._issue_session`` calls :func:`cancel_pending_on_login`.

Purge is a **tombstone**, not a row delete: PII is scrubbed (phone freed for
re-register, sessions/addresses/profiles/access codes deleted) but the ``users``
row and financial history stay, so Admin can still attribute how much was earned
under that gone account. An earnings snapshot is frozen on the row at purge.
"""

from __future__ import annotations

import datetime as _dt
import json
import logging

from app.core.db_utils import table_cols, write_audit
from app.core.errors import ConflictError, NotFoundError, ValidationError
from app.db import WRITE_LOCK
from app.repositories.config_repo import ConfigRepo
from app.repositories.ledger_repo import LedgerRepo
from app.repositories.session_repo import SessionRepo

log = logging.getLogger(__name__)

GRACE_KEY = "deletion_grace_days"
DEFAULT_GRACE_DAYS = 20
_PURGE_LIMIT = 20


def _now() -> _dt.datetime:
    return _dt.datetime.now(_dt.timezone.utc)


async def _supported(conn) -> bool:
    return "deletion_purge_after" in await table_cols(conn, "users")


async def grace_days(conn) -> int:
    try:
        raw = await ConfigRepo(conn).get(GRACE_KEY, str(DEFAULT_GRACE_DAYS))
    except Exception:  # noqa: BLE001 — pre-010 DB: fall back to the locked default
        return DEFAULT_GRACE_DAYS
    try:
        return max(1, min(90, int(raw)))  # clamp: config typos must not strand accounts
    except (TypeError, ValueError):
        return DEFAULT_GRACE_DAYS


async def deletion_status(conn, user_id: str) -> dict:
    """Own-account schedule view for the apps' countdown banner."""
    if not await _supported(conn):
        return {"pending": False, "purge_after": None, "requested_at": None,
                "grace_days": await grace_days(conn)}
    row = (await conn.execute(
        "SELECT deletion_requested_at, deletion_purge_after, deleted_at FROM users WHERE id = ?",
        (user_id,),
    )).fetchone()
    if row is None:
        raise NotFoundError("Account not found.", {"id": user_id})
    purge_after = row["deletion_purge_after"]
    return {
        "pending": purge_after is not None,
        "requested_at": row["deletion_requested_at"],
        "purge_after": purge_after,
        "deleted_at": row["deleted_at"],
        "grace_days": await grace_days(conn),
    }


async def _blockers(conn, user_id: str, role: str) -> list[dict]:
    """Reasons deletion cannot be requested/purged yet (empty = clear)."""
    out: list[dict] = []
    led = await LedgerRepo(conn).get(user_id)
    dues = max(0, int(led.get("dues") or 0))
    held = max(0, int(led.get("held") or 0))
    advance = max(0, int(led.get("advance_paise") or 0))
    if dues > 0:
        out.append({"code": "DUES_PENDING", "dues_paise": dues})
    if held > 0:
        out.append({"code": "JARS_NOT_RETURNED", "held": held})
    if advance > 0:
        out.append({"code": "ADVANCE_PENDING", "advance_paise": advance})

    terminal = "('delivered','failed','cancelled')"
    if role == "user":
        try:
            active_hh = (await conn.execute(
                "SELECT id FROM household_members WHERE member_user_id = ? AND status = 'active' LIMIT 1",
                (user_id,),
            )).fetchone()
            if active_hh is not None:
                out.append({"code": "HOUSEHOLD_MEMBER_MUST_LEAVE"})
            else:
                hh_cnt = (await conn.execute(
                    "SELECT COUNT(*) AS n FROM household_members WHERE head_user_id = ? AND status = 'active'",
                    (user_id,),
                )).fetchone()
                if hh_cnt is not None and int(hh_cnt["n"] or 0) > 0:
                    out.append({"code": "HOUSEHOLD_MEMBERS_ACTIVE", "count": int(hh_cnt["n"])})
        except Exception:
            pass
        n = (await conn.execute(
            f"SELECT COUNT(*) AS n FROM orders WHERE user_id = ? AND state NOT IN {terminal}",
            (user_id,),
        )).fetchone()["n"]
    elif role == "vendor":
        n = (await conn.execute(
            "SELECT COUNT(*) AS n FROM orders o WHERE o.state NOT IN " + terminal
            + " AND EXISTS (SELECT 1 FROM stops s JOIN routes r ON r.id = s.route_id"
              " WHERE s.order_id = o.id AND r.vendor_id = ?)",
            (user_id,),
        )).fetchone()["n"]
    else:  # rider
        n = (await conn.execute(
            "SELECT COUNT(*) AS n FROM stops WHERE rider_id = ? AND status = 'pending'",
            (user_id,),
        )).fetchone()["n"]
    if n:
        out.append({"code": "OPEN_WORK", "count": int(n)})

    if role == "vendor":
        prof = (await conn.execute(
            "SELECT in_hand FROM vendor_profile WHERE user_id = ?", (user_id,),
        )).fetchone()
        if prof is not None and int(prof["in_hand"] or 0) != 0:
            out.append({"code": "CASH_NOT_HANDED_OVER", "in_hand_paise": int(prof["in_hand"])})
        rider_sql = (
            "SELECT COUNT(*) AS n FROM users WHERE role = 'rider'"
            " AND assigned_vendor_id = ? AND suspended = 0"
        )
        if "deleted_at" in await table_cols(conn, "users"):
            rider_sql += " AND (deleted_at IS NULL OR deleted_at = '')"
        riders = (await conn.execute(rider_sql, (user_id,))).fetchone()["n"]
        if riders:
            out.append({"code": "ACTIVE_RIDERS", "count": int(riders)})
    if role == "rider":
        prof = (await conn.execute(
            "SELECT duty_status FROM rider_profile WHERE user_id = ?", (user_id,),
        )).fetchone()
        if prof is not None and (prof["duty_status"] or "on_duty") == "on_duty":
            out.append({"code": "ON_DUTY"})
    return out


_BLOCKER_MESSAGES = {
    "DUES_PENDING": "Settle outstanding dues before deleting your account.",
    "JARS_NOT_RETURNED": "Return all jars before deleting your account.",
    "ADVANCE_PENDING": "You have advance credit pending. Contact support for a refund first.",
    "OPEN_WORK": "You still have open deliveries. Finish or cancel them first.",
    "CASH_NOT_HANDED_OVER": "Hand over cash in hand before deleting your account.",
    "ACTIVE_RIDERS": "Reassign or remove your riders before deleting your account.",
    "ON_DUTY": "Go off duty before deleting your account.",
    "HOUSEHOLD_MEMBERS_ACTIVE": "Remove active household members before deleting your account.",
    "HOUSEHOLD_MEMBER_MUST_LEAVE": "Leave your current household before deleting your account.",
}


async def _cancel_subscriptions(conn, user_id: str, now_iso: str) -> None:
    """Canonical cancel shape (subscription/billing.py): status CHECK only allows
    active|paused, so cancel = paused + canceled_at stamp."""
    if "canceled_at" in await table_cols(conn, "subscriptions"):
        await conn.execute(
            "UPDATE subscriptions SET status = 'paused', canceled_at = ?"
            " WHERE user_id = ? AND canceled_at IS NULL",
            (now_iso, user_id),
        )
    else:
        await conn.execute(
            "UPDATE subscriptions SET status = 'paused' WHERE user_id = ? AND status = 'active'",
            (user_id,),
        )


async def request_deletion(conn, user: dict) -> dict:
    """Schedule own-account deletion. Idempotent: a repeat request returns the
    existing schedule unchanged (tapping again never extends the grace)."""
    user_id, role = str(user["id"]), str(user.get("role") or "user")
    if role == "admin":
        raise ConflictError("Admin accounts cannot be deleted this way.",
                            {"code": "ROLE_NOT_ALLOWED"})
    if not await _supported(conn):
        raise ValidationError("Account deletion is not available yet. Try again later.", {})
    row = (await conn.execute(
        "SELECT deletion_purge_after, deleted_at FROM users WHERE id = ?", (user_id,),
    )).fetchone()
    if row is None:
        raise NotFoundError("Account not found.", {"id": user_id})
    if row["deleted_at"]:
        raise ConflictError("This account has already been deleted.", {"code": "ALREADY_DELETED"})
    if row["deletion_purge_after"]:
        return await deletion_status(conn, user_id)

    blockers = await _blockers(conn, user_id, role)
    if blockers:
        first = blockers[0]
        raise ConflictError(_BLOCKER_MESSAGES[first["code"]], first)

    now = _now()
    purge_after = (now + _dt.timedelta(days=await grace_days(conn))).isoformat()
    with WRITE_LOCK:
        try:
            await conn.execute(
                "UPDATE users SET deletion_requested_at = ?, deletion_purge_after = ? WHERE id = ?",
                (now.isoformat(), purge_after, user_id),
            )
            await _cancel_subscriptions(conn, user_id, now.isoformat())
            await write_audit(
                conn, actor=user_id, actor_role=role, action="account.deletion_requested",
                entity="users", entity_id=user_id,
                after=json.dumps({"purge_after": purge_after}),
            )
            conn.commit()
        except Exception:
            conn.rollback()
            raise
    # Returning requires a fresh login — and a fresh login cancels (see module doc).
    await SessionRepo(conn).revoke_user(user_id)
    log.info("account deletion scheduled user=%s purge_after=%s", user_id, purge_after)
    return await deletion_status(conn, user_id)


async def cancel_pending_on_login(conn, user_id: str, role: str) -> bool:
    """Fresh credential login cancels a pending deletion. Called from
    ``AuthService._issue_session`` (every login path). Best-effort at call sites."""
    if not user_id or not await _supported(conn):
        return False
    row = (await conn.execute(
        "SELECT deletion_purge_after FROM users WHERE id = ?", (user_id,),
    )).fetchone()
    if row is None or not row["deletion_purge_after"]:
        return False
    with WRITE_LOCK:
        try:
            await conn.execute(
                "UPDATE users SET deletion_requested_at = NULL, deletion_purge_after = NULL"
                " WHERE id = ? AND deletion_purge_after IS NOT NULL",
                (user_id,),
            )
            await write_audit(
                conn, actor=user_id, actor_role=role or "user",
                action="account.deletion_cancelled_on_login",
                entity="users", entity_id=user_id,
                before=json.dumps({"purge_after": row["deletion_purge_after"]}),
            )
            conn.commit()
        except Exception:
            conn.rollback()
            raise
    log.info("account deletion cancelled on login user=%s", user_id)
    return True


_EARNINGS_SQL = {
    "user": (
        "SELECT COUNT(*) AS n, COALESCE(SUM(water_bill), 0) AS paise FROM orders"
        " WHERE user_id = ? AND state = 'delivered'"
    ),
    "vendor": (
        "SELECT COUNT(*) AS n, COALESCE(SUM(water_bill), 0) AS paise FROM ("
        " SELECT DISTINCT o.id, o.water_bill FROM orders o"
        " JOIN stops s ON s.order_id = o.id JOIN routes r ON r.id = s.route_id"
        " WHERE r.vendor_id = ? AND o.state = 'delivered')"
    ),
    "rider": (
        "SELECT COUNT(*) AS n, COALESCE(SUM(water_bill), 0) AS paise FROM ("
        " SELECT DISTINCT o.id, o.water_bill FROM orders o"
        " JOIN stops s ON s.order_id = o.id"
        " WHERE s.rider_id = ? AND s.status = 'done' AND o.state = 'delivered')"
    ),
}


async def _table_exists(conn, table: str) -> bool:
    row = (await conn.execute(
        "SELECT 1 AS x FROM sqlite_master WHERE type = 'table' AND name = ?", (table,),
    )).fetchone()
    return row is not None


async def _purge_one(conn, user_id: str, role: str, now_iso: str) -> str:
    """Tombstone one due account. Returns 'purged' or 'deferred' (blocker reappeared)."""
    if await _blockers(conn, user_id, role):
        log.warning("account purge deferred user=%s role=%s blocker reappeared", user_id, role)
        return "deferred"
    earn = (await conn.execute(_EARNINGS_SQL.get(role, _EARNINGS_SQL["user"]), (user_id,))).fetchone()
    earnings, orders_n = int(earn["paise"] or 0), int(earn["n"] or 0)
    cols = await table_cols(conn, "users")
    scrub = ["phone = NULL", "name = 'Deleted user'", "suspended = 1",
             "suspended_reason = 'Account deleted'", "assigned_vendor_id = NULL",
             "deletion_purge_after = NULL", "deleted_at = ?",
             "deleted_earnings_paise = ?", "deleted_orders = ?"]
    scrub_params: list = [now_iso, earnings, orders_n]
    for col, stmt in (("email", "email = ''"), ("firebase_uid", "firebase_uid = NULL"),
                      ("password_hash", "password_hash = ''")):
        if col in cols:
            scrub.append(stmt)
    with WRITE_LOCK:
        try:
            for table, col in (("sessions", "user_id"), ("addresses", "user_id"),
                               ("device_tokens", "user_id"), ("access_codes", "user_id"),
                               ("vendor_profile", "user_id"), ("rider_profile", "user_id"),
                               ("rider_live_status", "rider_id"), ("ledger", "customer_id")):
                if await _table_exists(conn, table):
                    await conn.execute(f"DELETE FROM {table} WHERE {col} = ?", (user_id,))
            # Vendor gone: their customers/riders become unassigned (riders keep
            # accounts; vendor request was already blocked while riders were active).
            await conn.execute(
                "UPDATE users SET assigned_vendor_id = NULL WHERE assigned_vendor_id = ?",
                (user_id,),
            )
            await _cancel_subscriptions(conn, user_id, now_iso)
            try:
                await conn.execute(
                    "UPDATE household_members SET status = 'expired', updated_at = ?"
                    " WHERE head_user_id = ? AND status = 'pending_invite'",
                    (now_iso, user_id),
                )
            except Exception:
                pass
            await conn.execute(
                f"UPDATE users SET {', '.join(scrub)} WHERE id = ?",
                (*scrub_params, user_id),
            )
            await write_audit(
                conn, actor="system", actor_role="system", action="account.purged",
                entity="users", entity_id=user_id,
                after=json.dumps({"earnings_paise": earnings, "orders": orders_n}),
            )
            conn.commit()
        except Exception:
            conn.rollback()
            raise
    log.info("account purged user=%s role=%s earnings_paise=%s orders=%s",
             user_id, role, earnings, orders_n)
    return "purged"


async def purge_due_account_deletions(conn, now: _dt.datetime | None = None,
                                      limit: int = _PURGE_LIMIT) -> dict:
    """Cron job: tombstone every account whose grace expired. Bounded + indexed."""
    if not await _supported(conn):
        return {"purged": 0, "deferred": 0, "errors": 0, "skipped": "pre-047"}
    now_iso = (now or _now()).isoformat()
    rows = (await conn.execute(
        "SELECT id, role FROM users WHERE deletion_purge_after IS NOT NULL"
        " AND deletion_purge_after <= ? ORDER BY deletion_purge_after LIMIT ?",
        (now_iso, int(limit)),
    )).fetchall()
    purged = deferred = errors = 0
    for r in rows:
        try:
            outcome = await _purge_one(conn, str(r["id"]), str(r["role"] or "user"), now_iso)
        except Exception:  # noqa: BLE001 — one bad account must not block the rest
            errors += 1
            log.exception("account purge failed user=%s", r["id"])
            continue
        if outcome == "purged":
            purged += 1
        else:
            deferred += 1
    if purged > 0:
        try:
            from app.core.edge_bloom import rebuild_snapshot  # noqa: PLC0415

            await rebuild_snapshot(conn)
        except Exception:
            pass
    return {"purged": purged, "deferred": deferred, "errors": errors}


async def settle_lost_jars(
    conn,
    user_id: str,
    exit_id: str,
    actor_id: str,
    reason: str = "unreturned jars settled at exit",
) -> dict:
    """Convert unreturned jars (held > 0) into damage dues once per exit_id (REQ-A7b).

    Idempotent on (ref_type='lost', ref_id='{user_id}:{exit_id}').
    Clears ledger.held to 0 and posts held * damage_charge_per_jar_paise to dues
    so neither user (double-charge) nor vendor/admin (asset loss) loses out.
    """
    from app.repositories.customer_rate_repo import db_money_rates  # noqa: PLC0415

    mr = await db_money_rates(conn)
    damage_rate = max(0, int(mr.get("damage", 65000)))
    ref_id = f"{user_id}:{exit_id}"
    repo = LedgerRepo(conn)
    with WRITE_LOCK:
        try:
            seen = (await conn.execute(
                "SELECT 1 FROM ledger_events WHERE ref_type = 'lost' AND ref_id = ? LIMIT 1",
                (ref_id,),
            )).fetchone()
            if seen is not None:
                led_now = await repo.get(user_id)
                return {
                    "user_id": user_id,
                    "exit_id": exit_id,
                    "settled_jars": 0,
                    "charge_paise": 0,
                    "already_settled": True,
                    "held": int(led_now.get("held") or 0),
                    "dues_paise": int(led_now.get("dues") or 0),
                }
            led = await repo.get(user_id)
            held = max(0, int(led.get("held") or 0))
            charge = held * damage_rate if (held > 0 and damage_rate > 0) else 0
            if held > 0 and charge > 0:
                led = await repo.apply_event(
                    user_id,
                    d_held=-held,
                    d_dues=charge,
                    ref=f"lost:{ref_id}",
                    actor=actor_id,
                    reason=reason,
                    commit=False,
                )
                await write_audit(
                    conn,
                    actor=actor_id,
                    actor_role="system",
                    action="account.lost_jars_settled",
                    entity="ledger",
                    entity_id=user_id,
                    after=json.dumps({"exit_id": exit_id, "jars": held, "charge_paise": charge}),
                )
                conn.commit()
            return {
                "user_id": user_id,
                "exit_id": exit_id,
                "settled_jars": held if charge > 0 else 0,
                "charge_paise": charge,
                "already_settled": False,
                "held": int(led.get("held") or 0),
                "dues_paise": int(led.get("dues") or 0),
            }
        except Exception:
            conn.rollback()
            raise
