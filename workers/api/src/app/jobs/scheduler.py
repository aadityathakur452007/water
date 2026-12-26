"""Scheduler jobs — idempotent, infra-free (future cron/Workers Cron Trigger calls these).

Each job takes ``conn`` (DI, same seam as the services), returns a result dict,
and never sends anything itself: ``collect_reminders`` returns payloads for the
FCM/WhatsApp senders; ``run_due_subscriptions`` creates real orders.

CLI: ``python -m app.jobs.scheduler [db_path]`` runs all three + prints JSON.
"""

from __future__ import annotations

import asyncio
import datetime as _dt
import json
import logging
import sqlite3
import sys

from app.core.errors import AppError
from app.db import WRITE_LOCK
from app.db_d1 import AsyncSqliteConn, D1Conn
from app.repositories.ledger_repo import LedgerRepo
from app.repositories.order_repo import OrderRepo
from app.services import pricing
from app.services.order_service import IdempotentReplayError, OrderService
from app.services.subscription_service import SubscriptionService

# Retention (contract §0 + §2 audit note): orders/triples 72h, payments/refunds
# 30d; money audit rows 1yr, operational reads 90d.
ORDERS_RETENTION_H = 72
PAYMENTS_RETENTION_D = 30
OPS_AUDIT_RETENTION_D = 90
MONEY_AUDIT_RETENTION_D = 365

# Scoped-key classes: payments/refunds purge at 30d, everything order/triple at
# 72h (cancel keys are order writes → 72h; refund-claim keys match '%refund%').
PAY_KEY_PREFIX = "POST /v1/payments"

# audit_log rows matching these (action + entity, lowercase) are money/role/state
# writes → 1yr; everything else is an operational read → 90d.
MONEY_KEEP = ("ledger", "dues", "refund", "payment", "payout", "invoice",
              "deposit", "config", "cancel_override", "write_off")

QUOTE_TTL_MIN = 15
SUB_WINDOW_START = "08:00:00+00:00"  # subs carry free-text window; orders need an ISO slot

# Phase 8 §8.2: bounded background work — descriptor batches, ledger pages,
# purge IN-chunks. Small literals (never config) per the minimum-code mandate.
# Phase 1A: 60 due subs/tick (≤30 min drain for a 100-sub cluster) and 90-param
# purge chunks (D1's 100-bound-parameter limit leaves headroom for filters).
_SCHED_BATCH = 100
_LEDGER_PAGE = 500
_PURGE_CHUNK = 90
_DUE_LIMIT = 60

Conn = D1Conn | AsyncSqliteConn

log = logging.getLogger(__name__)


def _now() -> _dt.datetime:
    return _dt.datetime.now(_dt.timezone.utc)


def _rates() -> dict:
    try:
        from app.api.deps import get_settings  # noqa: PLC0415

        s = get_settings()
        return {"container": int(s.rate_container_paise),
                "deposit": int(s.deposit_per_jar_paise)}
    except Exception:
        return {"container": pricing.CONTAINER_PAISE,
                "deposit": pricing.DEPOSIT_PAISE}


async def _db_rates(conn: Conn) -> dict:
    try:
        from app.repositories.customer_rate_repo import db_money_rates  # noqa: PLC0415

        mr = await db_money_rates(conn)
        return {"container": int(mr["container"]), "deposit": int(mr["deposit"])}
    except Exception:
        return _rates()


def _order_service(conn: Conn, rates: dict | None = None) -> OrderService:
    return OrderService(OrderRepo(conn), LedgerRepo(conn), pricing, rates or _rates())


async def run_due_subscriptions(conn: Conn, today: object = None) -> dict:
    """Run ``process_due`` then create one order per descriptor, fresh quote.

    Order creation (and prepaid settlement) must succeed before ``next_run``
    is advanced. A failure records a backoff and leaves the plan due; the next
    tick replays the same ``sub:{sub}:{date}`` key, so a delivery is never
    skipped and no second order is created. Bounded to ``_DUE_LIMIT`` rows.
    """
    sub_svc = SubscriptionService(conn)
    due_backlog = await sub_svc.due_backlog(today)
    due = await sub_svc.process_due(today, limit=_DUE_LIMIT)
    date = due["date"]
    rates = await _db_rates(conn)
    svc = _order_service(conn, rates)
    created: list[dict] = []
    failed: list[dict] = []
    low_balance: list[dict] = list(due.get("low_balance") or [])
    pending = list(due["generated"])
    total = len(pending)

    async def _fail(d: dict, code: str, message: str) -> None:
        entry = {"sub_id": d["sub_id"], "user_id": d["user_id"],
                 "code": code, "message": str(message)[:200]}
        try:
            entry.update(await sub_svc.record_due_failure(
                str(d["sub_id"]), code, message))
        except Exception:  # noqa: BLE001 — a failed failure-write must not kill the tick
            pass
        failed.append(entry)
        log.warning("due_failed sub=%s attempts=%s code=%s",
                    d["sub_id"], entry.get("attempts"), code)

    while pending:
        batch, pending = pending[:_SCHED_BATCH], pending[_SCHED_BATCH:]
        for d in batch:
            items = [{"sku": "container", "qty": int(d["qty"])}]
            window_start = f"{d['date']}T{SUB_WINDOW_START}"
            billing_mode = "monthly_postpaid"
            try:
                from app.repositories.customer_rate_repo import get_effective_rates  # noqa: PLC0415
                from app.repositories.ledger_repo import LedgerRepo
                led = await LedgerRepo(conn).get(str(d["user_id"]))
                dep_paid = max(0, int(led.get("deposit_paid", 0) or 0) - int(led.get("deposit_refunded", 0) or 0))
                eff_rates = await get_effective_rates(conn, str(d["user_id"]), rates)
                q = pricing.compute_quote(items, 0, eff_rates, address_id=d["address_id"],
                                          window_start=window_start, rate_version=pricing.RATE_VERSION,
                                          deposit_already_paid_paise=dep_paid)
                # COD-only ecosystem: all subscriptions settle via monthly_postpaid COD.
                payment_mode = "cod"
                payload = {
                    "items": items, "e": 0, "address_id": d["address_id"], "window_start": window_start,
                    "quote_hash": q["quote_hash"], "quote_total": q["total"],
                    "quote_rate_version": q["rate_version"],
                    "quote_expires_at": (_now() + _dt.timedelta(minutes=QUOTE_TTL_MIN)).isoformat(),
                    "payment_mode": payment_mode,
                }
                order = await svc.create(
                    str(d["user_id"]),
                    payload,
                    f"sub:{d['sub_id']}:{date}",
                    cover_vendor_id=str(d["cover_vendor_id"]) if d.get("cover_vendor_id") else None,
                )
                if billing_mode == "monthly_prepaid":
                    await sub_svc.settle_prepaid_order(
                        str(d["sub_id"]), str(order["id"]), int(q["water_bill"]))
                await sub_svc.advance_due(str(d["sub_id"]), d["date"], date)
                created.append({"order_id": order["id"], "sub_id": d["sub_id"],
                                "user_id": d["user_id"], "total": order["total"],
                                "billing_mode": billing_mode})
            except IdempotentReplayError as e:
                order = (e.details or {}).get("order") or {}
                try:
                    if billing_mode == "monthly_prepaid" and order.get("id"):
                        await sub_svc.settle_prepaid_order(
                            str(d["sub_id"]), str(order["id"]), int(q["water_bill"]))
                    await sub_svc.advance_due(str(d["sub_id"]), d["date"], date)
                    created.append({"order_id": order.get("id"), "sub_id": d["sub_id"],
                                    "user_id": d["user_id"], "total": order.get("total"),
                                    "replayed": True})
                except AppError as e2:
                    await _fail(d, e2.code, e2.message)
                except Exception as e2:  # noqa: BLE001
                    await _fail(d, "SERVER", str(e2))
            except AppError as e:
                await _fail(d, e.code, e.message)
            except Exception as e:  # never let one descriptor kill the run
                await _fail(d, "SERVER", str(e))
        done = total - len(pending)
        log.info("due_subscriptions date=%s progress=%d/%d created=%d failed=%d low=%d",
                 date, done, total, len(created), len(failed), len(low_balance))
    return {"date": date, "due_backlog": due_backlog, "processed": total,
            "created": created, "resumed": due["resumed"], "failed": failed,
            "low_balance": low_balance}


async def collect_reminders(conn: Conn, today: object = None) -> dict:
    """Build reminder payloads only — no sending (FCM/WhatsApp senders own that).

    No real pushes here (no secrets): the future sender queues via
    fcm.queue_or_log ONLY if an outbox table exists, else this structured log.

    dues: ledger.dues > 0 · low_balance: held jars not covered by deposit net ·
    resume: paused subs whose hold_to falls within [today, today+2d].
    Phase 8 §8.2: ledger reads page by customer_id keyset (500/page) — never
    a full-table load into one list.
    """
    tday = str(today) if today is not None else _now().date().isoformat()
    horizon = (_dt.date.fromisoformat(tday) + _dt.timedelta(days=2)).isoformat()
    deposit = (await _db_rates(conn))["deposit"]
    dues: list[dict] = []
    low: list[dict] = []
    last = ""
    while True:
        page = (await conn.execute(
            "SELECT customer_id, held, deposit_paid, deposit_refunded, dues FROM ledger"
            " WHERE customer_id > ? ORDER BY customer_id LIMIT ?", (last, _LEDGER_PAGE))).fetchall()
        if not page:
            break
        for r in page:
            if int(r["dues"]) > 0:
                dues.append({"kind": "dues_reminder", "user_id": r["customer_id"],
                             "dues_paise": int(r["dues"]),
                             "message": f"Rs {int(r['dues']) / 100:.2f} due. Pay via UPI or at the door.",
                             "channels": ["fcm", "whatsapp"]})
            net = int(r["deposit_paid"]) - int(r["deposit_refunded"])
            cover = int(r["held"]) * deposit
            if int(r["held"]) > 0 and net < cover:
                low.append({"kind": "low_balance", "user_id": r["customer_id"], "held": int(r["held"]),
                            "deposit_net_paise": net, "shortfall_paise": cover - net,
                            "message": f"Deposit short by Rs {(cover - net) / 100:.2f} for {r['held']} jars held.",
                            "channels": ["fcm", "whatsapp"]})
        last = page[-1]["customer_id"]
        if len(page) < _LEDGER_PAGE:
            break
    resume = [{"kind": "resume_reminder", "user_id": r["user_id"], "sub_id": r["id"],
               "hold_to": r["hold_to"],
               "message": f"Subscription resumes after {r['hold_to']}. Reply to extend the hold.",
               "channels": ["fcm", "whatsapp"]}
              for r in (await conn.execute(
                  "SELECT id, user_id, hold_to FROM subscriptions WHERE status = 'paused'"
                  " AND hold_to IS NOT NULL AND hold_to >= ? AND hold_to <= ?", (tday, horizon))).fetchall()]
    log.info("reminders date=%s dues=%d low=%d resume=%d (payloads only, no sends)",
             tday, len(dues), len(low), len(resume))
    return {"date": tday, "dues": dues, "low_balance": low, "resume": resume,
            "total": len(dues) + len(low) + len(resume)}


async def _cols(conn: Conn, table: str) -> set[str]:
    try:
        return {r["name"] for r in (await conn.execute(f"PRAGMA table_info({table})")).fetchall()}
    except sqlite3.OperationalError:
        return set()


async def purge_expired(conn: Conn, now: _dt.datetime | None = None) -> dict:
    """Delete rows past retention; idempotent (replay deletes nothing new).

    Quotes are stateless (TTL enforced at POST /v1/orders) → count + note only.
    Phase 8 §8.2: IN-list deletes run in bounded chunks (90 params, below
    D1's 100-bound-parameter limit) with the lock released (and committed)
    between chunks — one giant txn never holds the D1 single writer for the
    whole audit table.
    """
    now = now or _now()
    cutoff_72h = (now - _dt.timedelta(hours=ORDERS_RETENTION_H)).isoformat()
    cutoff_30d = (now - _dt.timedelta(days=PAYMENTS_RETENTION_D)).isoformat()
    cutoff_ops = (now - _dt.timedelta(days=OPS_AUDIT_RETENTION_D)).isoformat()
    cutoff_money = (now - _dt.timedelta(days=MONEY_AUDIT_RETENTION_D)).isoformat()
    pay_filter = "(scoped_key LIKE 'POST /v1/payments%' OR scoped_key LIKE '%refund%')"

    async def _delete_chunked(ids: list) -> int:
        """DELETE one 90-chunk per lock-hold; returns rows deleted."""
        done = 0
        for i in range(0, len(ids), _PURGE_CHUNK):
            chunk = ids[i:i + _PURGE_CHUNK]
            with WRITE_LOCK:
                try:
                    await conn.execute(
                        f"DELETE FROM audit_log WHERE rowid IN ({','.join('?' * len(chunk))})",  # noqa: S608
                        chunk)
                    conn.commit()
                    done += len(chunk)
                except Exception:
                    conn.rollback()
                    raise
        return done

    with WRITE_LOCK:
        try:
            cur = await conn.execute(
                f"DELETE FROM idempotency_keys WHERE created_at < ? AND {pay_filter}", (cutoff_30d,))
            n_30d = cur.rowcount or 0
            cur = await conn.execute(
                f"DELETE FROM idempotency_keys WHERE created_at < ? AND NOT {pay_filter}", (cutoff_72h,))
            n_72h = cur.rowcount or 0
            # Phase 8 §8.4: rate windows are 1h; anything older than 2h is dead.
            # Time-range delete (no IN list); missing table (pre-019) → 0.
            try:
                cutoff_rate = (now - _dt.timedelta(hours=2)).isoformat()
                await conn.execute("DELETE FROM rate_counters WHERE window_start < ?", (cutoff_rate,))
            except Exception:
                pass
            conn.commit()
        except sqlite3.OperationalError:
            conn.rollback()
            n_72h = n_30d = 0
    n_ops = n_money = 0
    if "created_at" in await _cols(conn, "audit_log"):
        old = (await conn.execute(
            "SELECT rowid AS rid, COALESCE(action,'') AS action, COALESCE(entity,'') AS entity"
            " FROM audit_log WHERE created_at < ?", (cutoff_ops,))).fetchall()
        kill_ops, maybe_money = [], []
        for r in old:
            blob = f"{r['action']} {r['entity']}".lower()
            (maybe_money if any(k in blob for k in MONEY_KEEP) else kill_ops).append(r["rid"])
        n_ops = await _delete_chunked(kill_ops)
        if maybe_money:
            # Chunk the money-row probe too: one bounded placeholder list
            # per 90 (D1's 100-bound-parameter limit).
            ancient_ids: list = []
            for i in range(0, len(maybe_money), _PURGE_CHUNK):
                chunk = maybe_money[i:i + _PURGE_CHUNK]
                ancient_ids += [r["rid"] for r in (await conn.execute(
                    f"SELECT rowid AS rid FROM audit_log WHERE created_at < ? AND rowid IN"
                    f" ({','.join('?' * len(chunk))})", (cutoff_money, *chunk))).fetchall()]
            n_money = await _delete_chunked(ancient_ids)
    quotes = 0
    if "quotes" in {r["name"] for r in (await conn.execute(
            "SELECT name FROM sqlite_master WHERE type='table'")).fetchall()}:
        if "expires_at" in await _cols(conn, "quotes"):
            with WRITE_LOCK:
                try:
                    cur = await conn.execute("DELETE FROM quotes WHERE expires_at < ?", (now.isoformat(),))
                    quotes = cur.rowcount or 0
                    conn.commit()
                except Exception:
                    conn.rollback()
                    raise
    return {"idempotency_72h_deleted": n_72h, "idempotency_30d_deleted": n_30d,
            "audit_ops_deleted": n_ops, "audit_money_deleted": n_money,
            "expired_quotes": quotes,
            "quotes_note": "quotes are stateless (15-min TTL enforced at POST /v1/orders); nothing stored"}


async def purge_delivery_codes(conn: Conn, now: _dt.datetime | None = None) -> dict:
    """Remove expired/terminal delivery secrets; keep the expiry tombstone.

    The code is deleted at expiry (or terminal state) but ``pod_otp_expires_at``
    stays so the customer UI can show "expired" and offer a reissue. Idempotent.
    Reissue slots older than 48h are purged by time range (no IN list).
    """
    now = now or _now()
    reissues_deleted = 0
    try:
        with WRITE_LOCK:
            cur = await conn.execute(
                "DELETE FROM delivery_code_reissues WHERE created_at < ?",
                ((now - _dt.timedelta(hours=48)).isoformat(),),
            )
            reissues_deleted = cur.rowcount or 0
            conn.commit()
    except Exception:  # noqa: BLE001 — pre-029 DB may not have the table yet
        conn.rollback()
    cols = await _cols(conn, "stops")
    if "pod_otp" not in cols:
        return {"expired_cleared": 0, "terminal_cleared": 0,
                "reissues_deleted": reissues_deleted}
    terminal = (
        "status IN ('failed', 'skipped') OR order_id IN"
        " (SELECT id FROM orders WHERE state IN ('cancelled', 'rejected', 'failed'))"
    )
    sets = ["pod_otp = NULL"]
    if "pod_attempts" in cols:
        sets.append("pod_attempts = 0")
    if "pod_otp_expires_at" in cols:
        sets.append("pod_otp_expires_at = NULL")
    with WRITE_LOCK:
        try:
            expired_cleared = 0
            if "pod_otp_expires_at" in cols:
                cur = await conn.execute(
                    "UPDATE stops SET pod_otp = NULL"
                    " WHERE pod_otp IS NOT NULL AND pod_otp_expires_at IS NOT NULL"
                    " AND pod_otp_expires_at <= ?",
                    (now.isoformat(),),
                )
                expired_cleared = cur.rowcount or 0
            cur = await conn.execute(
                f"UPDATE stops SET {', '.join(sets)} WHERE pod_otp IS NOT NULL AND ({terminal})",  # noqa: S608
                (),
            )
            terminal_cleared = cur.rowcount or 0
            # ``done`` is also set by the triple, which can arrive before the
            # PoD code is used. Only a closed triple is truly terminal.
            done = (await conn.execute(
                "SELECT id, triple FROM stops WHERE status = 'done' AND pod_otp IS NOT NULL"
            )).fetchall()
            closed_ids = []
            for row in done:
                try:
                    triple = json.loads(row["triple"] or "{}")
                except (TypeError, ValueError):
                    triple = {}
                if triple.get("pod"):
                    closed_ids.append(row["id"])
            if closed_ids:
                marks = ", ".join("?" for _ in closed_ids)
                cur = await conn.execute(
                    f"UPDATE stops SET {', '.join(sets)} WHERE id IN ({marks})",  # noqa: S608
                    tuple(closed_ids),
                )
                terminal_cleared += cur.rowcount or 0
            conn.commit()
        except sqlite3.OperationalError:
            conn.rollback()
            return {"expired_cleared": 0, "terminal_cleared": 0,
                    "reissues_deleted": reissues_deleted}
    return {"expired_cleared": expired_cleared, "terminal_cleared": terminal_cleared,
            "reissues_deleted": reissues_deleted}


async def cron_tick(conn: Conn, today: object = None,
                    now: _dt.datetime | None = None) -> dict:
    """One production cron invocation: run every job and log the summary."""
    from app.core.observability import current_metrics, reset_metrics, start_metrics  # noqa: PLC0415

    started = _now()
    _, token = start_metrics()
    try:
        summary = await run_all(conn, today, now)
        metrics = current_metrics()
        if metrics is not None:
            summary["db_queries"] = metrics.db_queries
            summary["db_roundtrips"] = metrics.db_roundtrips
        summary["duration_ms"] = int((_now() - started).total_seconds() * 1000)
        try:
            log.info("cron tick %s", json.dumps(summary, default=str))
        except Exception:  # noqa: BLE001, S110 — logging must never fail the tick
            pass
        return summary
    finally:
        reset_metrics(token)


async def run_all(conn: Conn, today: object = None,
            now: _dt.datetime | None = None) -> dict:
    """Run every job once; returns the combined summary."""
    from app.core.edge_bloom import rebuild_snapshot  # noqa: PLC0415
    from app.repositories.household_repo import HouseholdRepo  # noqa: PLC0415
    from app.services.account_deletion import purge_due_account_deletions  # noqa: PLC0415

    hh_expired = 0
    try:
        hh_expired = await HouseholdRepo(conn).expire_stale_invites()
    except Exception:
        hh_expired = 0
    deletions = await purge_due_account_deletions(conn, now)
    try:
        await rebuild_snapshot(conn)
    except Exception:
        pass
    return {"due": await run_due_subscriptions(conn, today),
            "reminders": await collect_reminders(conn, today),
            "purge": await purge_expired(conn, now),
            "delivery_codes": await purge_delivery_codes(conn, now),
            "account_deletions": deletions,
            "household_invites_expired": hh_expired}


def main(argv: list[str] | None = None) -> dict:
    """CLI: ``python -m app.jobs.scheduler [db_path]`` — prints JSON summary."""
    from app.db import get_connection  # noqa: PLC0415
    from app.db_d1 import AsyncSqliteConn  # noqa: PLC0415

    args = argv if argv is not None else sys.argv[1:]
    raw = get_connection(args[0]) if args else get_connection()
    try:
        summary = asyncio.run(run_all(AsyncSqliteConn(raw)))
    finally:
        raw.close()
    print(json.dumps(summary, default=str))
    return summary


if __name__ == "__main__":
    main()
