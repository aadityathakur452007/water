"""Order repository — order rows + State Machine SQL only.

Multi-row writes (insert, transition, cancel_settle) commit exactly once (C3):
insert folds the deposit ledger entry into the same transaction via
``LedgerRepo.apply_event(commit=False)``. Owner scoping (find_owned) makes IDOR
structural — wrong-owner reads return None, service maps to 404 (no oracle).

Async (Phase-B T2): methods await the shared facade (D1 in prod, sqlite
locally) — call shapes are otherwise unchanged.
"""

from __future__ import annotations

import datetime as _dt
import json
import sqlite3

from app.core.errors import AppError, ConflictError, NotFoundError, StaleConflictError, ValidationError
from app.core.ids import new_uuid7
from app.core.state_machines import (
    LEGAL_ORDER_TRANSITIONS,
    OVERRIDE_FROM,
    OVERRIDE_ROLES,
    NeedDispatchOverrideError,
    validate_order_transition,
)
from app.db import WRITE_LOCK
from app.db_d1 import AsyncSqliteConn, D1Conn
from app.db_schema import order_columns, stop_columns
from app.repositories.ledger_repo import LedgerRepo

Conn = D1Conn | AsyncSqliteConn


class AlreadyCancelledError(AppError):
    code = "ALREADY_CANCELLED"
    status_code = 409


# Canonical State Machine (contract §2 / ADR-201). Payment is a separate field, never a state.
LEGAL: dict[str, set[str]] = LEGAL_ORDER_TRANSITIONS

_ORDER_COLS = (
    "id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge,"
    " total, payment_mode, payment_status, state, window_start, window_end,"
    " idempotency_key, payload_hash, quote_hash, quote_rate_version, created_at"
)


def build_restore_order_credit_stmts(
    order_id: str,
    *,
    sub_id: str,
    total: int,
    now: str,
    guard: tuple[str, tuple] | None = None,
) -> list[tuple[str, tuple]]:
    """Build SQL statements to restore a canceled prepaid order's credit to a live plan."""
    where, guard_params = guard if guard else ("", ())
    suffix = f" AND {where}" if where else ""
    active = "canceled_at IS NULL AND billing_status != 'canceled'"
    return [
        (
            "INSERT OR IGNORE INTO subscription_credit_entries(id, subscription_id,"
            " user_id, delta, kind, ref, created_at)"
            " SELECT ?, id, user_id, ?, 'order_refund', ?, ? FROM subscriptions"
            f" WHERE id=? AND {active}{suffix}",
            (new_uuid7(), int(total), f"order:{order_id}", now, sub_id,
             *guard_params),
        ),
        (
            "UPDATE subscriptions SET credit_balance_paise = (SELECT COALESCE(SUM(delta), 0)"
            " FROM subscription_credit_entries WHERE subscription_id = ?)"
            f" WHERE id=? AND {active}{suffix}",
            (sub_id, sub_id, *guard_params),
        ),
        (
            "UPDATE payments SET status='failed' WHERE order_id=?"
            " AND provider_ref LIKE 'subcredit:%'"
            " AND EXISTS (SELECT 1 FROM subscriptions WHERE id=?"
            f" AND {active}{suffix})",
            (order_id, sub_id, *guard_params),
        ),
    ]


def _now() -> str:
    return _dt.datetime.now(_dt.timezone.utc).isoformat()


def _order_guard(order_id: str, token: str) -> tuple[str, tuple]:
    """SQL condition that only the batch which wrote ``mutation_token`` sees."""
    return ("EXISTS (SELECT 1 FROM orders WHERE id = ? AND mutation_token = ?)",
            (order_id, token))


def _role(actor: object) -> str:
    if isinstance(actor, dict):
        return str(actor.get("role") or "user")
    return str(getattr(actor, "role", None) or "user")


def _actor_id(actor: object) -> str:
    if isinstance(actor, dict):
        return str(actor.get("id") or "system")
    return str(getattr(actor, "id", None) or "system")


def _row(order: sqlite3.Row) -> dict:
    d = dict(order)
    d["version"] = int(d["version"]) if d.get("version") is not None else 1
    d["is_extra_jar_order"] = str(d.get("idempotency_key") or "").startswith("POST /v1/rider/quick-order:")
    try:
        d["items"] = json.loads(d["items"]) if isinstance(d["items"], str) else d["items"]
    except (ValueError, TypeError):
        pass
    return d


class OrderRepo:
    """Data access for orders + order_events + cancel settlement."""

    def __init__(self, conn: Conn):
        self._conn = conn

    # -- reads ------------------------------------------------------------

    async def find_owned(self, order_id: str, user_id: str) -> dict | None:
        row = (
            await self._conn.execute(
                "SELECT * FROM orders WHERE id = ? AND user_id = ?",
                (order_id, user_id),
            )
        ).fetchone()
        return _row(row) if row is not None else None

    async def find_by_scoped_key(self, user_id: str, scoped_key: str) -> dict | None:
        row = (
            await self._conn.execute(
                "SELECT * FROM orders WHERE user_id = ? AND idempotency_key = ?",
                (user_id, scoped_key),
            )
        ).fetchone()
        return _row(row) if row is not None else None

    async def find_vendor_recorded_owned(self, synthetic_id: str, user_id: str) -> dict | None:
        """Resolve a synthetic ``vcs:<id>`` or ``vstop:<id>`` order view for owner."""
        if synthetic_id.startswith("vcs:"):
            sid = synthetic_id[4:]
            try:
                r = (await self._conn.execute(
                    "SELECT id, vendor_id, sale_date, sku, qty, empties_returned, unit_paise,"
                    " total_paise, payment_mode, cash_paise, upi_paise, udhaar_paise, created_at"
                    " FROM vendor_counter_sales WHERE id = ? AND customer_id = ?",
                    (sid, user_id),
                )).fetchone()
            except Exception:
                return None
            if r is None:
                return None
            return self._counter_sale_as_order(dict(r), user_id)
        if synthetic_id.startswith("vstop:"):
            sid = synthetic_id[6:]
            r = (await self._conn.execute(
                "SELECT s.id, s.fulls_exp, s.empties_exp, s.status, s.triple, s.synced_at, r.date, r.vendor_id"
                " FROM stops s JOIN routes r ON r.id = s.route_id"
                " WHERE s.id = ? AND s.customer_id = ? AND s.order_id IS NULL",
                (sid, user_id),
            )).fetchone()
            if r is None:
                return None
            return self._vendor_stop_as_order(dict(r), user_id)
        return None

    @staticmethod
    def _counter_sale_as_order(r: dict, user_id: str) -> dict:
        sku_short = "container" if str(r.get("sku") or "").startswith("container") else "refill"
        qty = int(r.get("qty") or 1)
        cash_p = int(r.get("cash_paise") or 0)
        upi_p = int(r.get("upi_paise") or 0)
        total_p = int(r.get("total_paise") or 0)
        pmode = "upi" if upi_p > 0 and cash_p == 0 else "cod"
        pstatus = "paid_upi" if upi_p > 0 else ("paid_cash" if cash_p >= total_p and total_p > 0 else ("partial_dues" if cash_p > 0 else "unpaid"))
        created = str(r.get("created_at") or f"{r.get('sale_date', '')}T09:00:00Z")
        return {
            "id": f"vcs:{r['id']}",
            "user_id": user_id,
            "address_id": "",
            "items": [{"sku": sku_short, "qty": qty}],
            "n": qty,
            "e": int(r.get("empties_returned") or 0),
            "water_bill": total_p,
            "deposit_due": 0,
            "cap_charge": 0,
            "damage_charge_paise": 0,
            "total": total_p,
            "payment_mode": pmode,
            "payment_status": pstatus,
            "state": "delivered",
            "window_start": created,
            "window_end": "",
            "quote_hash": "vendor-recorded",
            "quote_rate_version": "v1",
            "created_at": created,
            "delivery_otp": None,
            "delivery_otp_state": "used",
        }

    @staticmethod
    def _vendor_stop_as_order(r: dict, user_id: str) -> dict:
        try:
            t = json.loads(r.get("triple") or "{}") if isinstance(r.get("triple"), str) else (r.get("triple") or {})
        except (TypeError, ValueError):
            t = {}
        pod = t.get("pod") if isinstance(t.get("pod"), dict) else {}
        qty = max(0, int(t.get("fulls_given") if t.get("fulls_given") is not None else (r.get("fulls_exp") or 0)))
        empties = max(0, int(pod.get("empties_count") if pod.get("empties_count") is not None else (r.get("empties_exp") or 0)))
        cash_p = max(0, int(pod.get("cash") or t.get("cash") or 0))
        upi_p = max(0, int(pod.get("upi") or t.get("upi") or 0))
        total_p = cash_p + upi_p
        pmode = "upi" if upi_p > 0 and cash_p == 0 else "cod"
        pstatus = "paid_upi" if upi_p > 0 else ("paid_cash" if cash_p > 0 else "unpaid")
        state = "delivered" if r.get("status") == "done" else "failed"
        created = str(r.get("synced_at") or pod.get("completed_at") or f"{r.get('date', '')}T09:00:00Z")
        return {
            "id": f"vstop:{r['id']}",
            "user_id": user_id,
            "address_id": "",
            "items": [{"sku": "refill", "qty": max(1, qty)}],
            "n": qty,
            "e": empties,
            "water_bill": total_p,
            "deposit_due": 0,
            "cap_charge": 0,
            "damage_charge_paise": 0,
            "total": total_p,
            "payment_mode": pmode,
            "payment_status": pstatus,
            "state": state,
            "window_start": created,
            "window_end": "",
            "quote_hash": "vendor-recorded",
            "quote_rate_version": "v1",
            "created_at": created,
            "delivery_otp": None,
            "delivery_otp_state": "used" if state == "delivered" else "none",
        }

    async def list_by_user(self, user_id: str, limit: int = 20, cursor: str | None = None) -> tuple[list[dict], str | None]:
        limit = max(1, min(int(limit), 50))
        args: list[object] = [user_id]
        cursor_sql = ""
        cursor_ts: str | None = None
        cursor_oid: str | None = None
        if cursor:
            import base64

            try:
                ts, _, oid = base64.urlsafe_b64decode(cursor.encode()).decode().rpartition("|")
                if not ts or not oid:
                    raise ValueError
            except (ValueError, UnicodeDecodeError):
                raise ValidationError(message="Bad cursor.", details={}) from None
            cursor_ts, cursor_oid = ts, oid
            cursor_sql = " AND (created_at < ? OR (created_at = ? AND id < ?))"
            args += [ts, ts, oid]
        cols = _ORDER_COLS
        try:
            ocols = {
                r["name"]
                for r in (await self._conn.execute("SELECT name FROM pragma_table_info('orders')")).fetchall()
            }
            if "delivery_otp" in ocols:
                cols += ", delivery_otp"
            if "damage_charge_paise" in ocols:
                cols += ", damage_charge_paise"
        except Exception:
            pass
        rows = (
            await self._conn.execute(
                f"SELECT {cols} FROM orders WHERE user_id = ?{cursor_sql}"  # noqa: S608
                " ORDER BY created_at DESC, id DESC LIMIT ?",
                (*args, limit + 1),
            )
        ).fetchall()
        merged: list[dict] = [_row(r) for r in rows]

        # Also include vendor/rider counter-sales & orderless vendor stops for this customer
        # so vendor-added customers who join the User App see their full delivery history.
        try:
            vcs_rows = (await self._conn.execute(
                "SELECT id, vendor_id, sale_date, sku, qty, empties_returned, unit_paise,"
                " total_paise, payment_mode, cash_paise, upi_paise, udhaar_paise, created_at"
                " FROM vendor_counter_sales WHERE customer_id = ?"
                " ORDER BY created_at DESC, id DESC LIMIT ?",
                (user_id, limit + 1),
            )).fetchall()
            for vr in vcs_rows:
                item = self._counter_sale_as_order(dict(vr), user_id)
                if cursor_ts is not None and (item["created_at"], item["id"]) >= (cursor_ts, cursor_oid or ""):
                    continue
                merged.append(item)
        except Exception:
            pass

        try:
            vs_rows = (await self._conn.execute(
                "SELECT s.id, s.fulls_exp, s.empties_exp, s.status, s.triple, s.synced_at, r.date, r.vendor_id"
                " FROM stops s JOIN routes r ON r.id = s.route_id"
                " WHERE s.customer_id = ? AND s.order_id IS NULL AND s.status IN ('done', 'failed')"
                " ORDER BY COALESCE(s.synced_at, r.date) DESC, s.id DESC LIMIT ?",
                (user_id, limit + 1),
            )).fetchall()
            for sr in vs_rows:
                item = self._vendor_stop_as_order(dict(sr), user_id)
                if cursor_ts is not None and (item["created_at"], item["id"]) >= (cursor_ts, cursor_oid or ""):
                    continue
                merged.append(item)
        except Exception:
            pass

        merged.sort(key=lambda x: (str(x.get("created_at") or ""), str(x.get("id") or "")), reverse=True)
        page = merged[:limit]
        next_cursor = None
        if len(merged) > limit and page:
            import base64

            last = page[-1]
            next_cursor = base64.urlsafe_b64encode(f"{last['created_at']}|{last['id']}".encode()).decode()
        return page, next_cursor

    async def delivered_stats(self, user_id: str) -> dict:
        """Lifetime delivered orders & jars across orders, counter sales, and vendor stops."""
        from app.core.db_utils import table_cols  # noqa: PLC0415

        o_cols = await table_cols(self._conn, "orders")
        orders_count = 0
        refills = 0
        new_jars = 0
        if "refill_qty" in o_cols and "container_qty" in o_cols:
            row = (
                await self._conn.execute(
                    "SELECT COUNT(*) AS total_delivered_orders,"
                    " COALESCE(SUM(refill_qty), 0) AS total_refill_jars,"
                    " COALESCE(SUM(container_qty), 0) AS total_new_jars"
                    " FROM orders WHERE user_id = ? AND state = 'delivered'",
                    (user_id,),
                )
            ).fetchone()
            if row is not None:
                orders_count = int(row["total_delivered_orders"] or 0)
                refills = int(row["total_refill_jars"] or 0)
                new_jars = int(row["total_new_jars"] or 0)
        else:
            orows = (
                await self._conn.execute(
                    "SELECT items, n FROM orders WHERE user_id = ? AND state = 'delivered'",
                    (user_id,),
                )
            ).fetchall()
            orders_count = len(orows)
            for r in orows:
                parsed = None
                try:
                    parsed = json.loads(r["items"]) if isinstance(r["items"], str) else r["items"]
                except (TypeError, ValueError):
                    parsed = None
                if isinstance(parsed, list) and parsed:
                    for it in parsed:
                        if not isinstance(it, dict):
                            continue
                        q = max(0, int(it.get("qty") or 0))
                        if "container" in str(it.get("sku") or ""):
                            new_jars += q
                        else:
                            refills += q
                else:
                    refills += max(0, int(r["n"] or 0))
        try:
            vrow = (await self._conn.execute(
                "SELECT COUNT(*) AS c,"
                " COALESCE(SUM(CASE WHEN sku LIKE 'container%' THEN 0 ELSE qty END), 0) AS r_qty,"
                " COALESCE(SUM(CASE WHEN sku LIKE 'container%' THEN qty ELSE 0 END), 0) AS c_qty"
                " FROM vendor_counter_sales WHERE customer_id = ?",
                (user_id,),
            )).fetchone()
            if vrow is not None:
                orders_count += int(vrow["c"] or 0)
                refills += int(vrow["r_qty"] or 0)
                new_jars += int(vrow["c_qty"] or 0)
        except Exception:
            pass
        try:
            srow = (await self._conn.execute(
                "SELECT COUNT(*) AS c, COALESCE(SUM(fulls_exp), 0) AS q"
                " FROM stops WHERE customer_id = ? AND order_id IS NULL AND status = 'done'",
                (user_id,),
            )).fetchone()
            if srow is not None:
                orders_count += int(srow["c"] or 0)
                refills += int(srow["q"] or 0)
        except Exception:
            pass
        return {
            "total_delivered_orders": orders_count,
            "total_refill_jars": refills,
            "total_new_jars": new_jars,
            "total_delivered_jars": refills + new_jars,
        }

    async def customer_analytics(self, user_id: str, days: int = 30) -> dict:
        """Period consumption & spend summary (7D / 30D / All) + daily cash/UPI series."""
        from app.core.time_utils import ist_today_iso, parse_utc_dt  # noqa: PLC0415

        win = days if days in (7, 14, 30) else 30
        today_iso = ist_today_iso()
        today_d = _dt.date.fromisoformat(today_iso)
        cutoff_7d = (today_d - _dt.timedelta(days=6)).isoformat()
        cutoff_30d = (today_d - _dt.timedelta(days=29)).isoformat()
        series_start = (today_d - _dt.timedelta(days=win - 1)).isoformat()

        def _blank_bucket() -> dict:
            return {
                "orders": 0,
                "containers": 0,
                "spent_paise": 0,
                "cash_paise": 0,
                "upi_paise": 0,
                "dues_paise": 0,
                "cancelled": 0,
            }

        b7, b30, ball = _blank_bucket(), _blank_bucket(), _blank_bucket()
        series_map: dict[str, dict] = {}
        for off in range(win):
            d_obj = today_d - _dt.timedelta(days=win - 1 - off)
            d_iso = d_obj.isoformat()
            series_map[d_iso] = {
                "date": d_iso,
                "label": d_obj.strftime("%d %b"),
                "cash_paise": 0,
                "upi_paise": 0,
                "dues_paise": 0,
                "total_paise": 0,
                "jars": 0,
                "orders": 0,
            }

        def _day_for(window_start: object, created_at: object) -> str:
            ws = str(window_start or "").strip()
            if len(ws) >= 10 and ws[4:5] == "-" and ws[7:8] == "-":
                return ws[:10]
            parsed = parse_utc_dt(created_at)
            if parsed is not None:
                return (parsed + _dt.timedelta(hours=5, minutes=30)).date().isoformat()
            ca = str(created_at or "").strip()
            return ca[:10] if len(ca) >= 10 else today_iso

        orows = (
            await self._conn.execute(
                "SELECT id, n, items, total, payment_mode, payment_status, state, window_start, created_at"
                " FROM orders WHERE user_id = ? AND state IN ('delivered', 'cancelled', 'rejected', 'failed')",
                (user_id,),
            )
        ).fetchall()

        partial_ids = [
            str(r["id"]) for r in orows
            if str(r["state"] or "").lower() == "delivered"
            and str(r["payment_status"] or "").lower() == "partial_dues"
            and r["id"]
        ]
        partial_payments: dict[str, tuple[int, int]] = {}
        if partial_ids:
            try:
                ph = ",".join("?" for _ in partial_ids)
                prows = (
                    await self._conn.execute(
                        f"SELECT order_id, LOWER(COALESCE(method, 'cod')) AS method, COALESCE(SUM(amount), 0) AS amt"  # noqa: S608
                        f" FROM payments WHERE order_id IN ({ph}) AND status IN ('paid', 'partial')"
                        " GROUP BY order_id, LOWER(COALESCE(method, 'cod'))",
                        tuple(partial_ids),
                    )
                ).fetchall()
                for pr in prows:
                    oid_k = str(pr["order_id"])
                    c_cur, u_cur = partial_payments.get(oid_k, (0, 0))
                    amt_v = max(0, int(pr["amt"] or 0))
                    if str(pr["method"]) == "upi":
                        u_cur += amt_v
                    else:
                        c_cur += amt_v
                    partial_payments[oid_k] = (c_cur, u_cur)
            except Exception:
                pass

        for r in orows:
            st = str(r["state"] or "").lower()
            day = _day_for(r["window_start"], r["created_at"])
            targets = [ball]
            if cutoff_30d <= day <= today_iso:
                targets.append(b30)
            if cutoff_7d <= day <= today_iso:
                targets.append(b7)

            if st != "delivered":
                for b in targets:
                    b["cancelled"] += 1
                continue

            qty = max(0, int(r["n"] or 0))
            if qty == 0 and r["items"]:
                try:
                    parsed = json.loads(r["items"]) if isinstance(r["items"], str) else r["items"]
                    if isinstance(parsed, list):
                        qty = sum(max(0, int(it.get("qty") or 0)) for it in parsed if isinstance(it, dict))
                except (TypeError, ValueError):
                    qty = 0
            tot = max(0, int(r["total"] or 0))
            pm = str(r["payment_mode"] or "").lower()
            ps = str(r["payment_status"] or "").lower()
            if ps == "paid_upi" or (pm == "upi" and ps == "paid"):
                cash_p, upi_p, dues_p = 0, tot, 0
            elif ps in ("unpaid", "unpaid_udhaar"):
                cash_p, upi_p, dues_p = 0, 0, tot
            elif ps == "partial_dues":
                paid_c, paid_u = partial_payments.get(str(r["id"]), (0, 0))
                paid_sum = min(tot, paid_c + paid_u)
                cash_p = min(tot, paid_c)
                upi_p = min(max(0, tot - cash_p), paid_u)
                dues_p = max(0, tot - paid_sum)
            else:
                cash_p, upi_p, dues_p = tot, 0, 0

            for b in targets:
                b["orders"] += 1
                b["containers"] += qty
                b["spent_paise"] += tot
                b["cash_paise"] += cash_p
                b["upi_paise"] += upi_p
                b["dues_paise"] += dues_p
            if series_start <= day <= today_iso and day in series_map:
                pt = series_map[day]
                pt["cash_paise"] += cash_p
                pt["upi_paise"] += upi_p
                pt["dues_paise"] += dues_p
                pt["total_paise"] += cash_p + upi_p + dues_p
                pt["jars"] += qty
                pt["orders"] += 1

        try:
            from app.repositories.customer_rate_repo import resolve_customer_pricing  # noqa: PLC0415
            from app.services import pricing  # noqa: PLC0415

            resolved_rate = await resolve_customer_pricing(
                self._conn, user_id, pricing.CONTAINER_PAISE,
            )
            sell_paise = max(0, int(resolved_rate["sell_paise"]))
            vs_rows = (
                await self._conn.execute(
                    "SELECT s.fulls_exp, s.triple, s.synced_at, r.date"
                    " FROM stops s JOIN routes r ON r.id = s.route_id"
                    " WHERE s.customer_id = ? AND s.order_id IS NULL AND s.status = 'done'",
                    (user_id,),
                )
            ).fetchall()
            for sr in vs_rows:
                day = _day_for(sr["date"], sr["synced_at"])
                try:
                    t = json.loads(sr["triple"] or "{}") if isinstance(sr["triple"], str) else (sr["triple"] or {})
                except (TypeError, ValueError):
                    t = {}
                pod = t.get("pod") if isinstance(t.get("pod"), dict) else {}
                qty = max(0, int(t.get("fulls_given") if t.get("fulls_given") is not None else (sr["fulls_exp"] or 0)))
                cp = max(0, int(pod.get("cash") or t.get("cash") or 0))
                up = max(0, int(pod.get("upi") or t.get("upi") or 0))
                billed = max(cp + up, qty * sell_paise)
                dp = max(0, billed - cp - up)
                targets = [ball]
                if cutoff_30d <= day <= today_iso:
                    targets.append(b30)
                if cutoff_7d <= day <= today_iso:
                    targets.append(b7)
                for b in targets:
                    b["orders"] += 1
                    b["containers"] += qty
                    b["spent_paise"] += billed
                    b["cash_paise"] += cp
                    b["upi_paise"] += up
                    b["dues_paise"] += dp
                if series_start <= day <= today_iso and day in series_map:
                    pt = series_map[day]
                    pt["cash_paise"] += cp
                    pt["upi_paise"] += up
                    pt["dues_paise"] += dp
                    pt["total_paise"] += billed
                    pt["jars"] += qty
                    pt["orders"] += 1
        except Exception:
            pass

        try:
            vrows = (
                await self._conn.execute(
                    "SELECT sale_date, qty, total_paise, cash_paise, upi_paise, udhaar_paise"
                    " FROM vendor_counter_sales WHERE customer_id = ?",
                    (user_id,),
                )
            ).fetchall()
            for vr in vrows:
                day = str(vr["sale_date"] or "")[:10]
                if not day:
                    continue
                qty = max(0, int(vr["qty"] or 0))
                tot = max(0, int(vr["total_paise"] or 0))
                cp = max(0, int(vr["cash_paise"] or 0))
                up = max(0, int(vr["upi_paise"] or 0))
                dp = max(0, int(vr["udhaar_paise"] or 0))
                targets = [ball]
                if cutoff_30d <= day <= today_iso:
                    targets.append(b30)
                if cutoff_7d <= day <= today_iso:
                    targets.append(b7)
                for b in targets:
                    b["orders"] += 1
                    b["containers"] += qty
                    b["spent_paise"] += tot
                    b["cash_paise"] += cp
                    b["upi_paise"] += up
                    b["dues_paise"] += dp
                if series_start <= day <= today_iso and day in series_map:
                    pt = series_map[day]
                    pt["cash_paise"] += cp
                    pt["upi_paise"] += up
                    pt["dues_paise"] += dp
                    pt["total_paise"] += cp + up + dp
                    pt["jars"] += qty
                    pt["orders"] += 1
        except Exception:
            pass

        return {
            "window_days": win,
            "days_7": b7,
            "days_30": b30,
            "all_time": ball,
            "daily_series": list(series_map.values()),
        }

    async def events(self, order_id: str) -> list[dict]:
        rows = (
            await self._conn.execute(
                "SELECT id, from_state, to_state, actor_id, actor_role, reason, created_at"
                " FROM order_events WHERE order_id = ? ORDER BY created_at",
                (order_id,),
            )
        ).fetchall()
        return [dict(r) for r in rows]

    async def stop_delivery_state(self, order_id: str) -> dict | None:
        """Latest stop row with the delivery-code lifecycle fields.

        Tolerates pre-015/027 schemas by returning empty/NULL defaults. Read-only;
        the service resolves active/expired/locked/unavailable from these fields.
        """
        cols = await stop_columns(self._conn)
        selected = ["id", "status", "version"]
        for name in ("pod_otp", "pod_otp_expires_at", "pod_attempts", "triple", "failure_reason"):
            if name in cols:
                selected.append(name)
        row = (
            await self._conn.execute(
                f"SELECT {', '.join(selected)} FROM stops WHERE order_id = ?"  # noqa: S608
                " ORDER BY version DESC LIMIT 1",
                (order_id,),
            )
        ).fetchone()
        if row is None:
            return None
        out = dict(row)
        out.setdefault("pod_otp", None)
        out.setdefault("pod_otp_expires_at", None)
        out.setdefault("pod_attempts", 0)
        out.setdefault("failure_reason", None)
        out["pod_otp"] = str(out["pod_otp"]) if out["pod_otp"] else None
        try:
            triple = json.loads(out.get("triple") or "{}")
        except (TypeError, ValueError):
            triple = {}
        out["pod_closed"] = bool(triple.get("pod"))
        return out

    # -- writes (each = exactly one transaction) --------------------------

    async def _table_cols(self) -> set[str]:
        try:
            from app.db_schema import order_columns  # noqa: PLC0415
            cols = await order_columns(self._conn)
            if cols:
                return set(cols)
        except Exception:
            pass
        try:
            rows = (await self._conn.execute("SELECT name FROM pragma_table_info('orders')")).fetchall()
            if rows:
                return {r["name"] for r in rows}
        except Exception:
            pass
        try:
            rows = (await self._conn.execute("PRAGMA table_info(orders)")).fetchall()
            return {r["name"] for r in rows}
        except Exception:
            return set()

    async def insert(self, order: dict, deposit_event: dict | None = None) -> dict:
        """Insert order + placed event + deposit ledger entry in ONE transaction/roundtrip."""
        order = {
            "id": order.get("id") or new_uuid7(),
            "m": 0,
            "cap_charge": 0,
            "payment_status": "unpaid",
            "state": "placed",
            "window_end": "",
            "created_at": _now(),
            **{k: v for k, v in order.items() if v is not None},
        }
        items_json = order["items"] if isinstance(order["items"], str) else json.dumps(order["items"])

        stmts: list[tuple[str, tuple]] = []
        tcols = await self._table_cols()
        has_snapshot = bool(order.get("address_snapshot_json")) and ("address_snapshot_json" in tcols or not tcols)
        has_otp = bool(order.get("delivery_otp")) and ("delivery_otp" in tcols or not tcols)

        cols = [
            "id", "user_id", "address_id", "items", "n", "e", "m", "water_bill",
            "deposit_due", "cap_charge", "total", "payment_mode", "payment_status", "state",
            "window_start", "window_end", "idempotency_key", "payload_hash", "quote_hash",
            "quote_rate_version", "created_at",
        ]
        vals = [
            order["id"], order["user_id"], order["address_id"], items_json,
            order["n"], order["e"], order["m"], order["water_bill"],
            order["deposit_due"], order["cap_charge"], order["total"],
            order["payment_mode"], order["payment_status"], "placed",
            order["window_start"], order["window_end"], order["idempotency_key"],
            order.get("payload_hash", ""), order.get("quote_hash", ""),
            order.get("quote_rate_version", "v1"), order["created_at"],
        ]
        if has_snapshot:
            cols.append("address_snapshot_json")
            vals.append(order["address_snapshot_json"])
        if has_otp:
            cols.append("delivery_otp")
            vals.append(order["delivery_otp"])
        if "platform_margin_paise" in tcols or not tcols:
            cols.append("platform_margin_paise")
            vals.append(int(order.get("platform_margin_paise") or 0))
        if "vendor_buy_paise" in tcols:
            cols.append("vendor_buy_paise")
            vals.append(int(order.get("vendor_buy_paise") or 0))
        if "actor_user_id" in tcols:
            cols.append("actor_user_id")
            vals.append(order.get("actor_user_id") or order["user_id"])
        if "require_otp" in tcols and order.get("require_otp") is not None:
            cols.append("require_otp")
            vals.append(1 if order["require_otp"] else 0)

        ph = ", ".join(["?"] * len(vals))
        stmts.append((
            f"INSERT INTO orders({', '.join(cols)}) VALUES ({ph})",
            tuple(vals),
        ))

        stmts.append((
            "INSERT INTO order_events(id, order_id, from_state, to_state, actor_id, actor_role, reason, created_at)"
            " VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            (
                new_uuid7(), order["id"], None, "placed",
                order.get("_actor", "system"), order.get("_actor_role", "user"), "order placed", _now(),
            ),
        ))

        if deposit_event and int(order["deposit_due"]) > 0:
            stmts.extend(LedgerRepo(self._conn).build_event_stmts(
                deposit_event["customer_id"],
                d_deposit=int(order["deposit_due"]),
                ref=f"order:{order['id']}",
                actor=deposit_event.get("actor", "system"),
                reason=deposit_event.get("reason", "order deposit"),
            ))

        try:
            with WRITE_LOCK:
                await self._conn.batch(stmts)
                self._conn.commit()
        except sqlite3.IntegrityError as e:
            self._conn.rollback()
            raise ConflictError(message="Order already exists.", details={"scoped_key": order["idempotency_key"]}) from e
        except Exception as e:
            if "delivery_otp" in str(e) and has_otp:
                # Tolerance fallback for schemas without migration 032
                cols_no_otp = [c for c in cols if c != "delivery_otp"]
                vals_no_otp = [vals[i] for i, c in enumerate(cols) if c != "delivery_otp"]
                ph_no_otp = ", ".join(["?"] * len(vals_no_otp))
                fallback_stmts = [(f"INSERT INTO orders({', '.join(cols_no_otp)}) VALUES ({ph_no_otp})", tuple(vals_no_otp)), *stmts[1:]]
                try:
                    with WRITE_LOCK:
                        await self._conn.batch(fallback_stmts)
                        self._conn.commit()
                except Exception:
                    self._conn.rollback()
                    raise
            else:
                self._conn.rollback()
                raise

        # Construct and return the order representation directly (eliminates redundant SELECT roundtrip)
        return {
            "id": order["id"],
            "user_id": order["user_id"],
            "address_id": order["address_id"],
            "items": json.loads(items_json) if isinstance(items_json, str) else items_json,
            "n": order["n"],
            "e": order["e"],
            "m": order.get("m", 0),
            "water_bill": order["water_bill"],
            "deposit_due": order["deposit_due"],
            "cap_charge": order.get("cap_charge", 0),
            "damage_charge_paise": order.get("damage_charge_paise", 0),
            "total": order["total"],
            "payment_mode": order["payment_mode"],
            "payment_status": order.get("payment_status", "unpaid"),
            "state": "placed",
            "window_start": order["window_start"],
            "window_end": order["window_end"],
            "idempotency_key": order["idempotency_key"],
            "payload_hash": order.get("payload_hash", ""),
            "quote_hash": order.get("quote_hash", ""),
            "quote_rate_version": order.get("quote_rate_version", "v1"),
            "platform_margin_paise": int(order.get("platform_margin_paise") or 0),
            "created_at": order["created_at"],
            "version": 1,
            "address_snapshot_json": order.get("address_snapshot_json"),
            "delivery_otp": order.get("delivery_otp"),
            "require_otp": bool(order["require_otp"]) if order.get("require_otp") is not None else None,
            "actor_user_id": order.get("actor_user_id") or order["user_id"],
        }

    async def transition(self, order_id: str, to_state: str, actor: object, reason: str = "") -> dict:
        """Enforce the machine in one batch; illegal/lost CAS -> 409.

        The first statement is a state compare-and-set. Every later statement
        is guarded by the token it writes, so a concurrent transition writes
        exactly one event and at most one postpaid dues entry.
        """
        with WRITE_LOCK:
            row = (
                await self._conn.execute(f"SELECT {_ORDER_COLS} FROM orders WHERE id = ?", (order_id,))  # noqa: S608
            ).fetchone()
            if row is None:
                raise NotFoundError(message="Order not found.", details={"id": order_id})
            order = _row(row)
            from_state = order["state"]
            validate_order_transition(from_state, to_state, _role(actor))
            token = new_uuid7()
            guard = _order_guard(order_id, token)
            stmts: list[tuple[str, tuple]] = [
                (
                    "UPDATE orders SET state = ?, mutation_token = ?"
                    " WHERE id = ? AND state = ?",
                    (to_state, token, order_id, from_state),
                ),
                (
                    "INSERT INTO order_events(id, order_id, from_state, to_state, actor_id,"
                    " actor_role, reason, created_at) SELECT ?, ?, ?, ?, ?, ?, ?, ?"
                    f" WHERE {guard[0]}",
                    (new_uuid7(), order_id, from_state, to_state, _actor_id(actor),
                     _role(actor), reason, _now(), *guard[1]),
                ),
            ]
            if to_state == "delivered":
                stmts.extend(await self._post_postpaid_dues_stmts(order, guard))
            rows = await self._conn.batch(stmts)
            self._conn.commit()
            if rows[0].rowcount == 0:
                fresh = (
                    await self._conn.execute(
                        "SELECT state FROM orders WHERE id = ?", (order_id,)
                    )
                ).fetchone()
                current = str(fresh["state"]) if fresh is not None else from_state
                raise ConflictError(
                    message=f"Illegal transition {current} -> {to_state}.",
                    details={"from": current, "to": to_state},
                )
            updated = (
                await self._conn.execute(
                    f"SELECT {_ORDER_COLS} FROM orders WHERE id = ?", (order_id,)  # noqa: S608
                )
            ).fetchone()
        return _row(updated)

    async def _post_postpaid_dues(self, order: dict) -> None:
        """Monthly postpaid: a delivered order becomes real ledger dues.

        Scheduler-created orders carry ``POST /v1/orders:sub:<sub_id>:<date>``.
        Only ``monthly_postpaid`` plans accrue here — prepaid was already
        debited from subscription credit at creation, and per-delivery orders
        collect per order. Idempotent on the order's dues event, so a retried
        PoD or admin transition cannot double-bill.
        """
        key = str(order.get("idempotency_key") or "")
        if ":sub:" not in key:
            return
        sub_id = key.split(":sub:", 1)[1].split(":", 1)[0]
        from app.db_schema import subscription_columns  # noqa: PLC0415
        sub_cols = await subscription_columns(self._conn)
        pt_sel = ", paid_through_date" if "paid_through_date" in sub_cols else ""
        sub = (await self._conn.execute(
            f"SELECT billing_mode{pt_sel} FROM subscriptions WHERE id = ? AND user_id = ?",  # noqa: S608
            (sub_id, order["user_id"]),
        )).fetchone()
        if sub is None or str(sub.get("billing_mode")) != "monthly_postpaid":
            return []
        paid_through = sub.get("paid_through_date")
        win_day = str(order.get("window_start") or "")[:10]
        if paid_through and win_day and win_day <= str(paid_through):
            return
        posted = (await self._conn.execute(
            "SELECT 1 FROM ledger_events WHERE ref_type='order' AND ref_id=?"
            " AND kind='dues' AND d_dues>0 LIMIT 1", (order["id"],))).fetchone()
        if posted is not None:
            return
        paid = (await self._conn.execute(
            "SELECT COALESCE(SUM(amount), 0) AS paid FROM payments WHERE order_id=?"
            " AND status IN ('paid','partial')", (order["id"],))).fetchone()
        due = int(order["total"]) - int(paid["paid"] if paid is not None else 0)
        if due <= 0:
            return
        await LedgerRepo(self._conn).apply_event(
            order["user_id"], d_dues=due, ref=f"order:{order['id']}",
            actor="system", reason="postpaid delivery", commit=False,
        )

    async def _post_postpaid_dues_stmts(
        self, order: dict, guard: tuple[str, tuple]
    ) -> list[tuple[str, tuple]]:
        """Build the postpaid dues ledger statements for the transition batch."""
        key = str(order.get("idempotency_key") or "")
        if ":sub:" not in key:
            return []
        sub_id = key.split(":sub:", 1)[1].split(":", 1)[0]
        from app.db_schema import subscription_columns  # noqa: PLC0415
        sub_cols = await subscription_columns(self._conn)
        pt_sel = ", paid_through_date" if "paid_through_date" in sub_cols else ""
        sub = (await self._conn.execute(
            f"SELECT billing_mode{pt_sel} FROM subscriptions WHERE id = ? AND user_id = ?",  # noqa: S608
            (sub_id, order["user_id"]),
        )).fetchone()
        if sub is None or str(sub.get("billing_mode")) != "monthly_postpaid":
            return []
        paid_through = sub.get("paid_through_date")
        win_day = str(order.get("window_start") or "")[:10]
        if paid_through and win_day and win_day <= str(paid_through):
            return []
        posted = (await self._conn.execute(
            "SELECT 1 FROM ledger_events WHERE ref_type='order' AND ref_id=?"
            " AND kind='dues' AND d_dues>0 LIMIT 1", (order["id"],))).fetchone()
        if posted is not None:
            return []
        paid = (await self._conn.execute(
            "SELECT COALESCE(SUM(amount), 0) AS paid FROM payments WHERE order_id=?"
            " AND status IN ('paid','partial')", (order["id"],))).fetchone()
        due = int(order["total"]) - int(paid["paid"] if paid is not None else 0)
        if due <= 0:
            return []
        return LedgerRepo(self._conn).build_event_stmts(
            order["user_id"], d_dues=due, ref=f"order:{order['id']}",
            actor="system", reason="postpaid delivery", guard=guard,
        )

    async def update_window(
        self,
        order_id: str,
        window_start: str,
        window_end: str,
        actor: object,
        *,
        expected_version: int | None = None,
    ) -> dict:
        has_ver = "version" in await order_columns(self._conn)
        with WRITE_LOCK:
            try:
                if has_ver and expected_version is not None:
                    cur_upd = await self._conn.execute(
                        "UPDATE orders SET window_start = ?, window_end = ?, version = version + 1"
                        " WHERE id = ? AND version = ?",
                        (window_start, window_end, order_id, int(expected_version)),
                    )
                    if getattr(cur_upd, "rowcount", 0) == 0:
                        self._conn.rollback()
                        raise StaleConflictError(
                            message="Order was updated concurrently. Refresh and try again.",
                            details={"id": order_id, "expected_version": int(expected_version)},
                        )
                elif has_ver:
                    await self._conn.execute(
                        "UPDATE orders SET window_start = ?, window_end = ?, version = version + 1 WHERE id = ?",
                        (window_start, window_end, order_id),
                    )
                else:
                    await self._conn.execute(
                        "UPDATE orders SET window_start = ?, window_end = ? WHERE id = ?",
                        (window_start, window_end, order_id),
                    )
                cur = (
                    await self._conn.execute("SELECT state FROM orders WHERE id = ?", (order_id,))
                ).fetchone()
                await self._event(order_id, cur["state"], cur["state"], _actor_id(actor), _role(actor),
                            f"rescheduled to {window_start}")
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        sel_cols = f"{_ORDER_COLS}, version" if has_ver else _ORDER_COLS
        return _row((
            await self._conn.execute(f"SELECT {sel_cols} FROM orders WHERE id = ?", (order_id,))  # noqa: S608
        ).fetchone())

    async def update_instructions(self, order_id: str, instructions: str, actor: object) -> dict:
        """Owner delivery note (≤500 chars); state untouched, event logged."""
        with WRITE_LOCK:
            try:
                await self._conn.execute(
                    "UPDATE orders SET instructions = ? WHERE id = ?",
                    (instructions, order_id),
                )
                cur = (
                    await self._conn.execute("SELECT state FROM orders WHERE id = ?", (order_id,))
                ).fetchone()
                await self._event(order_id, cur["state"], cur["state"], _actor_id(actor), _role(actor),
                            "instructions updated")
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        # instructions stays out of _ORDER_COLS (pre-016 tolerance) — merged here.
        return {**_row((
            await self._conn.execute(f"SELECT {_ORDER_COLS} FROM orders WHERE id = ?", (order_id,))  # noqa: S608
        ).fetchone()), "instructions": instructions}

    async def _stop_code_stmts(
        self, order_id: str, guard: tuple[str, tuple]
    ) -> list[tuple[str, tuple]]:
        """Build the pending-stop code clear and cancellation for the cancel batch."""
        cols = {r["name"] for r in (
            await self._conn.execute("SELECT name FROM pragma_table_info('stops')")
        ).fetchall()}
        sets = ["status = 'failed'"]
        if "failure_reason" in cols:
            sets.append("failure_reason = 'CANCELLED_BY_CUSTOMER'")
        if "pod_otp" in cols:
            sets.append("pod_otp = NULL")
        if "pod_otp_expires_at" in cols:
            sets.append("pod_otp_expires_at = NULL")
        if "pod_attempts" in cols:
            sets.append("pod_attempts = 0")
        return [(
            f"UPDATE stops SET {', '.join(sets)}"  # noqa: S608
            f" WHERE order_id = ? AND status = 'pending' AND {guard[0]}",
            (order_id, *guard[1]),
        )]

    async def cancel_settle(
        self,
        order_id: str,
        actor: object,
        *,
        expected_version: int | None = None,
    ) -> dict:
        """§10 settlement in ONE batch: state CAS + void + compensating ledger
        rows + refund row iff money moved. Already-cancelled -> 409 with the
        same outcome (no second refund: UNIQUE(payment_id))."""
        has_ver = "version" in await order_columns(self._conn)
        with WRITE_LOCK:
            cols = f"{_ORDER_COLS}, version" if has_ver else _ORDER_COLS
            row = (
                await self._conn.execute(f"SELECT {cols} FROM orders WHERE id = ?", (order_id,))  # noqa: S608
            ).fetchone()
            if row is None:
                raise NotFoundError(message="Order not found.", details={"id": order_id})
            order = _row(row)
            if order["state"] == "cancelled":
                raise AlreadyCancelledError(message="Order already cancelled.",
                                            details=await self._outcome(order))
            if has_ver and expected_version is not None and int(order.get("version") or 1) != int(expected_version):
                raise StaleConflictError(
                    message="Order was updated concurrently. Refresh and try again.",
                    details={"id": order_id, "expected_version": int(expected_version)},
                )
            from_state = order["state"]
            if "cancelled" not in LEGAL.get(from_state, set()):
                raise ConflictError(
                    message=f"Order cannot be cancelled from {from_state}.",
                    details={"from": from_state, "to": "cancelled"},
                )
            if from_state in OVERRIDE_FROM and _role(actor) not in OVERRIDE_ROLES:
                raise NeedDispatchOverrideError(
                    message="Post-assign cancel needs the dispatcher. Call support to cancel.",
                    details={"from": from_state, "to": "cancelled"},
                )

            paid_rows = (await self._conn.execute(
                "SELECT id, amount, provider_ref FROM payments WHERE order_id=?"
                " AND status IN ('paid','partial')", (order_id,))).fetchall()
            credit_rows = [
                p for p in paid_rows
                if str(p.get("provider_ref") or "").startswith("subcredit:")
            ]
            credit_total = sum(int(p["amount"]) for p in credit_rows)
            sub_id = ""
            if credit_rows:
                parts = str(credit_rows[0].get("provider_ref") or "").split(":")
                sub_id = parts[1] if len(parts) > 1 else ""

            token = new_uuid7()
            credit_claim = f"credit:{token}"
            guard = _order_guard(order_id, token)
            now = _now()
            stmts: list[tuple[str, tuple]] = [
                (
                    (
                        "UPDATE orders SET state = 'cancelled', payment_status = 'unpaid',"
                        " mutation_token = ?, version = version + 1 WHERE id = ? AND state = ? AND version = ?"
                        if (has_ver and expected_version is not None)
                        else (
                            "UPDATE orders SET state = 'cancelled', payment_status = 'unpaid',"
                            " mutation_token = ?, version = version + 1 WHERE id = ? AND state = ?"
                            if has_ver
                            else "UPDATE orders SET state = 'cancelled', payment_status = 'unpaid',"
                            " mutation_token = ? WHERE id = ? AND state = ?"
                        )
                    ),
                    (
                        (token, order_id, from_state, int(expected_version))
                        if (has_ver and expected_version is not None)
                        else (token, order_id, from_state)
                    ),
                ),
                (
                    "UPDATE payments SET refund_id = ? WHERE order_id = ?"
                    " AND status IN ('paid','partial')"
                    " AND COALESCE(provider_ref, '') NOT LIKE 'subcredit:%'"
                    " AND refund_id IS NULL"
                    f" AND {guard[0]}",
                    (token, order_id, *guard[1]),
                ),
                (
                    "UPDATE payments SET refund_id = ? WHERE order_id = ?"
                    " AND status IN ('paid','partial') AND provider_ref LIKE 'subcredit:%'"
                    " AND refund_id IS NULL"
                    f" AND {guard[0]}",
                    (credit_claim, order_id, *guard[1]),
                ),
                (
                    "UPDATE payments SET status = 'failed' WHERE order_id = ?"
                    " AND status = 'link_sent'"
                    f" AND {guard[0]}",
                    (order_id, *guard[1]),
                ),
            ]
            stmts.extend(await self._stop_code_stmts(order_id, guard))
            stmts.append((
                "INSERT INTO order_events(id, order_id, from_state, to_state, actor_id,"
                " actor_role, reason, created_at) SELECT ?, ?, ?, ?, ?, ?, ?, ?"
                f" WHERE {guard[0]}",
                (new_uuid7(), order_id, from_state, "cancelled", _actor_id(actor),
                 _role(actor), "cancel settled", now, *guard[1]),
            ))
            if int(order["deposit_due"]) > 0:  # compensating reversal of the deposit entry
                stmts.extend(LedgerRepo(self._conn).build_event_stmts(
                    order["user_id"], d_deposit=-int(order["deposit_due"]),
                    ref=f"order:{order_id}", actor=_actor_id(actor),
                    reason="cancel void: deposit reversed", guard=guard,
                ))
            if credit_total > 0 and sub_id:
                stmts.extend(build_restore_order_credit_stmts(
                    order_id, sub_id=sub_id, total=credit_total, now=now, guard=guard))
            stmts.append((
                "INSERT OR IGNORE INTO refunds(id, order_id, payment_id, amount, method,"
                " status, claimed_by, claimed_at, attempts, created_at, done_at)"
                " SELECT ?, order_id, ?, COALESCE(SUM(amount), 0), ?, 'pending',"
                " NULL, NULL, 0, ?, NULL"
                " FROM payments WHERE order_id=? AND status IN ('paid','partial')"
                " AND ((refund_id=? AND COALESCE(provider_ref, '') NOT LIKE 'subcredit:%')"
                " OR (refund_id=? AND provider_ref LIKE 'subcredit:%'"
                "     AND NOT EXISTS (SELECT 1 FROM subscriptions WHERE id=?"
                "                     AND canceled_at IS NULL AND billing_status != 'canceled')))"
                " HAVING COALESCE(SUM(amount), 0) > 0",
                (token, order_id, order["payment_mode"], now, order_id,
                 token, credit_claim, sub_id),
            ))
            rows = await self._conn.batch(stmts)
            self._conn.commit()
            if rows[0].rowcount == 0:
                fresh = _row((
                    await self._conn.execute(
                        f"SELECT {_ORDER_COLS} FROM orders WHERE id = ?", (order_id,))  # noqa: S608
                ).fetchone())
                if fresh["state"] == "cancelled":
                    raise AlreadyCancelledError(
                        message="Order already cancelled.",
                        details=await self._outcome(fresh))
                raise ConflictError(
                    message=f"Order cannot be cancelled from {fresh['state']}.",
                    details={"from": fresh["state"], "to": "cancelled"},
                )
            fresh = _row((
                await self._conn.execute(f"SELECT {_ORDER_COLS} FROM orders WHERE id = ?", (order_id,))  # noqa: S608
            ).fetchone())
            return await self._outcome(fresh)

    # -- internals --------------------------------------------------------

    async def _event(self, order_id: str, from_state: str | None, to_state: str,
               actor_id: str, actor_role: str, reason: str) -> None:
        await self._conn.execute(
            "INSERT INTO order_events(id, order_id, from_state, to_state, actor_id,"
            " actor_role, reason, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            (new_uuid7(), order_id, from_state, to_state, actor_id, actor_role, reason, _now()),
        )

    async def _outcome(self, order: dict) -> dict:
        refund = (
            await self._conn.execute(
                "SELECT id, payment_id, amount, method, status, claimed_by, claimed_at"
                " FROM refunds WHERE order_id = ?"
                " ORDER BY CASE WHEN payment_id = ? THEN 0 ELSE 1 END, created_at"
                " LIMIT 1",
                (order["id"], order["id"]),
            )
        ).fetchone()
        return {
            "order_id": order["id"],
            "state": "cancelled",
            "bill_total": 0,  # void: bill recomputed from events, never the stored total
            "deposit_reversed": int(order["deposit_due"]),
            "refund": dict(refund) if refund is not None else None,
        }
