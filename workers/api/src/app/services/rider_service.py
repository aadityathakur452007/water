from __future__ import annotations

import datetime as _dt
import hashlib
import json
import re
import sqlite3
from typing import Any

from app.adapters.firebase import UnauthError
from app.core.errors import AppError, ConflictError, NotFoundError, ValidationError
from app.core.time_utils import ist_today_iso as _today
from app.repositories.payment_repo import PayloadMismatchError
from app.services.vendor_service import VendorService


MAX_RIDER_CASH_PAISE = 999_900
MAX_RIDER_ADVANCE_EXCESS_PAISE = 50_000
MAX_RIDER_EXTRA_JARS = 5


def mask_phone(phone: str | None) -> str:
    """Mask customer phone number to prevent poaching and direct off-platform circumvention."""
    if not phone:
        return ""
    digits = re.sub(r"\D", "", phone)
    if len(digits) >= 10:
        last10 = digits[-10:]
        prefix = f"+{digits[:-10]} " if len(digits) > 10 else "+91 "
        return f"{prefix}{last10[:2]}*** **{last10[-3:]}"
    if len(digits) >= 6:
        return f"{digits[:2]}***{digits[-2:]}"
    return "***"


class RiderService:
    def __init__(self, conn: sqlite3.Connection):
        self._conn = conn
        self._vendor_svc = VendorService(conn)

    async def _get_rider(self, rider_id: str) -> dict:
        row = (await self._conn.execute(
            "SELECT id, name, phone, role, assigned_vendor_id, suspended FROM users WHERE id = ?",
            (rider_id,),
        )).fetchone()
        if row is None or row["role"] != "rider":
            raise UnauthError("Rider not found or unauthorized.", {})
        if bool(row["suspended"]):
            raise UnauthError("Rider account is suspended.", {})
        return dict(row)

    async def ensure_rider_profile(self, rider_id: str) -> dict:
        from app.db import WRITE_LOCK

        cols = {r["name"] for r in (await self._conn.execute(
            "SELECT name FROM pragma_table_info('rider_profile')")).fetchall()}
        if "user_id" not in cols:
            with WRITE_LOCK:
                await self._conn.execute(
                    "CREATE TABLE IF NOT EXISTS rider_profile ("
                    "user_id TEXT PRIMARY KEY REFERENCES users(id),"
                    " duty_status TEXT NOT NULL DEFAULT 'on_duty',"
                    " duty_on TEXT, duty_off TEXT, updated_at TEXT)"
                )
                self._conn.commit()
        row = (await self._conn.execute(
            "SELECT * FROM rider_profile WHERE user_id = ?", (rider_id,)
        )).fetchone()
        if row is None:
            now_iso = _dt.datetime.now(_dt.timezone.utc).isoformat()
            has_armed = "tracking_armed" in cols
            with WRITE_LOCK:
                if has_armed:
                    await self._conn.execute(
                        "INSERT OR IGNORE INTO rider_profile(user_id, duty_status, duty_on, tracking_armed, updated_at)"
                        " VALUES (?, 'on_duty', ?, 1, ?)",
                        (rider_id, now_iso, now_iso),
                    )
                else:
                    await self._conn.execute(
                        "INSERT OR IGNORE INTO rider_profile(user_id, duty_status, duty_on, updated_at)"
                        " VALUES (?, 'on_duty', ?, ?)",
                        (rider_id, now_iso, now_iso),
                    )
                self._conn.commit()
            row = (await self._conn.execute(
                "SELECT * FROM rider_profile WHERE user_id = ?", (rider_id,)
            )).fetchone()
        return dict(row)

    async def get_duty(self, rider_id: str) -> dict:
        rider = await self._get_rider(rider_id)
        prof = await self.ensure_rider_profile(rider_id)
        return {
            "rider_id": rider_id,
            "name": rider.get("name"),
            "duty_status": prof.get("duty_status", "on_duty"),
            "duty_on": prof.get("duty_on"),
            "duty_off": prof.get("duty_off"),
            "pending_cash_declaration": bool(prof.get("pending_duty_ref")),
            "pending_system_total_paise": int(prof.get("pending_system_total_paise") or 0),
        }

    async def set_duty(self, rider_id: str, new_status: str) -> dict:
        from app.core.state_machines import validate_rider_duty_transition
        from app.db import WRITE_LOCK
        from app.db_schema import rider_profile_columns
        from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

        rider = await self._get_rider(rider_id)
        prof = await self.ensure_rider_profile(rider_id)
        current = prof.get("duty_status", "on_duty")
        validate_rider_duty_transition(current, new_status)

        rp_cols = await rider_profile_columns(self._conn)
        has_pending_cols = (
            "pending_duty_ref" in rp_cols and "pending_system_total_paise" in rp_cols
        )
        dcs = DuesCollectionService(self._conn)

        if new_status == "on_duty" and prof.get("pending_duty_ref"):
            err = ConflictError(
                "Submit your cash declaration from the previous shift before starting duty.",
                details={
                    "duty_ref": prof.get("pending_duty_ref"),
                    "system_total_paise": int(prof.get("pending_system_total_paise") or 0),
                },
            )
            err.code = "DECLARATION_REQUIRED"
            raise err

        pending_ref: str | None = None
        pending_sys = 0
        if new_status == "off_duty" and has_pending_cols:
            duty_ref = str(prof.get("duty_on") or _today())
            already_declared = await dcs.has_declaration_for_ref(rider_id, "rider", duty_ref)
            if not already_declared:
                sys_cash = await dcs.rider_shift_cash_total(rider_id, prof.get("duty_on"))
                if sys_cash > 0:
                    pending_ref = duty_ref
                    pending_sys = sys_cash

        now_iso = _dt.datetime.now(_dt.timezone.utc).isoformat()
        armed_sql = ", tracking_armed = ?" if "tracking_armed" in rp_cols else ""
        armed_val = (1 if new_status == "on_duty" else 0,) if "tracking_armed" in rp_cols else ()
        pend_sql = (
            ", pending_duty_ref = ?, pending_system_total_paise = ?"
            if has_pending_cols
            else ""
        )
        pend_val = (
            ((None, 0) if new_status == "on_duty" else (pending_ref, pending_sys))
            if has_pending_cols
            else ()
        )
        with WRITE_LOCK:
            if new_status == "on_duty":
                await self._conn.execute(
                    f"UPDATE rider_profile SET duty_status = ?, duty_on = ?, duty_off = NULL{armed_sql}{pend_sql}, updated_at = ? WHERE user_id = ?",  # noqa: S608
                    (new_status, now_iso, *armed_val, *pend_val, now_iso, rider_id),
                )
            else:
                await self._conn.execute(
                    f"UPDATE rider_profile SET duty_status = ?, duty_off = ?{armed_sql}{pend_sql}, updated_at = ? WHERE user_id = ?",  # noqa: S608
                    (new_status, now_iso, *armed_val, *pend_val, now_iso, rider_id),
                )
            self._conn.commit()
        if new_status != "on_duty" and rider.get("assigned_vendor_id"):
            await self._notify_tracking_ended(rider_id, str(rider["assigned_vendor_id"]))
        return await self.get_duty(rider_id)

    async def _notify_tracking_ended(self, rider_id: str, vendor_id: str) -> None:
        from app.core.worker_env import current_env  # noqa: PLC0415
        from app.repositories.tracking_repo import TrackingRepo  # noqa: PLC0415
        from app.services.tracking_service import (  # noqa: PLC0415
            load_tracking_config,
            local_shard_hub,
            shard_for_vendor,
        )

        await local_shard_hub().mark_ended(rider_id, vendor_id)
        try:
            await TrackingRepo(self._conn).mark_live_status_state(rider_id, "ended")
        except Exception:
            pass
        env = current_env()
        ns = getattr(env, "TRACKING_SHARD", None) if env is not None else None
        if ns is None:
            return
        try:
            cfg = await load_tracking_config(self._conn)
            sc = max(1, int(cfg.get("tracking_shard_count", "2") or 2))
            sid = shard_for_vendor(vendor_id, sc)
            stub = ns.getByName(f"shard-{sid}") if hasattr(ns, "getByName") else ns.get(ns.idFromName(f"shard-{sid}"))
            await stub.fetch(
                "https://track.internal/internal/rider-event",
                method="POST",
                headers={"content-type": "application/json"},
                body=json.dumps({
                    "type": "rider_stopped",
                    "rider_id": rider_id,
                    "vendor_id": vendor_id,
                }),
            )
        except Exception:
            pass

    async def cash_declaration_preview(self, rider_id: str) -> dict:
        from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

        rider = await self._get_rider(rider_id)
        prof = await self.ensure_rider_profile(rider_id)
        dcs = DuesCollectionService(self._conn)
        pending_ref = prof.get("pending_duty_ref")
        if pending_ref:
            duty_ref = str(pending_ref)
            sys_total = int(prof.get("pending_system_total_paise") or 0)
            pending = True
        else:
            duty_ref = str(prof.get("duty_on") or _today())
            sys_total = await dcs.rider_shift_cash_total(rider_id, prof.get("duty_on"))
            pending = False
        recent = await dcs.list_cash_declarations(actor_id=rider_id, actor_role="rider", limit=5)
        return {
            "duty_ref": duty_ref,
            "duty_status": prof.get("duty_status", "on_duty"),
            "vendor_id": rider.get("assigned_vendor_id"),
            "system_total_paise": sys_total,
            "pending_declaration": pending,
            "recent": recent,
        }

    async def submit_cash_declaration(
        self,
        rider_id: str,
        *,
        declared_paise: int,
        note: str = "",
        duty_off: bool = True,
    ) -> dict:
        from app.db import WRITE_LOCK
        from app.db_schema import rider_profile_columns
        from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

        rider = await self._get_rider(rider_id)
        vendor_id = str(rider.get("assigned_vendor_id") or "").strip()
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})
        prof = await self.ensure_rider_profile(rider_id)
        dcs = DuesCollectionService(self._conn)
        await dcs.ensure_cash_declarations_table()

        pending_ref = prof.get("pending_duty_ref")
        if pending_ref:
            duty_ref = str(pending_ref)
            sys_total = int(prof.get("pending_system_total_paise") or 0)
        else:
            duty_ref = str(prof.get("duty_on") or _today())
            sys_total = await dcs.rider_shift_cash_total(rider_id, prof.get("duty_on"))

        rp_cols = await rider_profile_columns(self._conn)
        has_pending_cols = (
            "pending_duty_ref" in rp_cols and "pending_system_total_paise" in rp_cols
        )
        now_iso = _dt.datetime.now(_dt.timezone.utc).isoformat()
        transition_off = bool(duty_off and prof.get("duty_status") == "on_duty")

        with WRITE_LOCK:
            decl = await dcs.submit_cash_declaration(
                actor_id=rider_id,
                actor_role="rider",
                vendor_id=vendor_id,
                duty_ref=duty_ref,
                system_total_paise=sys_total,
                declared_paise=declared_paise,
                note=note,
                commit=False,
            )
            sets = ["updated_at = ?"]
            vals: list[object] = [now_iso]
            if has_pending_cols:
                sets.extend(["pending_duty_ref = NULL", "pending_system_total_paise = 0"])
            if transition_off:
                sets.extend(["duty_status = 'off_duty'", "duty_off = ?"])
                vals.append(now_iso)
                if "tracking_armed" in rp_cols:
                    sets.append("tracking_armed = 0")
            vals.append(rider_id)
            await self._conn.execute(
                f"UPDATE rider_profile SET {', '.join(sets)} WHERE user_id = ?",  # noqa: S608
                tuple(vals),
            )
            self._conn.commit()
        if transition_off:
            await self._notify_tracking_ended(rider_id, vendor_id)
        return {
            "declaration": decl,
            "duty": await self.get_duty(rider_id),
        }

    async def earnings(self, rider_id: str) -> dict:
        await self._get_rider(rider_id)
        prof = await self.ensure_rider_profile(rider_id)
        today = _today()
        month_prefix = f"{today[:7]}%"
        rows = (await self._conn.execute(
            "SELECT COALESCE(r.date, substr(s.synced_at, 1, 10)) AS stop_day"
            " FROM stops s JOIN routes r ON r.id = s.route_id"
            " WHERE s.rider_id = ? AND s.status = 'done'"
            " AND (r.date LIKE ? OR substr(COALESCE(s.synced_at, ''), 1, 10) LIKE ?)",
            (rider_id, month_prefix, month_prefix),
        )).fetchall()
        stops_month = len(rows)
        stops_today = sum(1 for row in rows if str(row["stop_day"] or "") == today)
        monthly_raw = prof.get("monthly_pay_paise")
        monthly_pay = int(monthly_raw) if monthly_raw is not None else None
        per_stop_fee = max(0, int(prof.get("per_stop_fee_paise") or 0))
        return {
            "rider_id": rider_id,
            "date": today,
            "month": today[:7],
            "stops_today": stops_today,
            "stops_month": stops_month,
            "monthly_pay_paise": monthly_pay,
            "per_stop_fee_paise": per_stop_fee,
            "estimated_today_paise": stops_today * per_stop_fee,
            "estimated_month_paise": stops_month * per_stop_fee,
            "is_estimate": True,
        }

    async def routes_today(self, rider_id: str, date: str | None = None) -> dict:
        rider = await self._get_rider(rider_id)
        vendor_id = rider.get("assigned_vendor_id")
        if not vendor_id:
            return {"rider": rider, "stops": [], "summary": {"total": 0, "delivered": 0, "pending": 0}}

        day = date or _today()
        from app.db_schema import order_columns, stop_columns, subscription_columns, user_columns  # noqa: PLC0415
        from app.services.vendor._common import resolve_stop_coords  # noqa: PLC0415

        cols = await stop_columns(self._conn)
        fr_col = ", s.failure_reason" if "failure_reason" in cols else ""
        ij_col = ", s.items_json" if "items_json" in cols else ""

        # Fetch stops for this vendor on today's IST date (either route.date == day
        # or order window_start == day, so early-morning IST cron orders always surface)
        u_cols = await user_columns(self._conn)
        o_cols = await order_columns(self._conn)
        pw_col = ", u.password_hash" if "password_hash" in u_cols else ""
        off_col = ", u.is_offline_customer" if "is_offline_customer" in u_cols else ""
        req_u_otp_col = ", u.require_delivery_otp" if "require_delivery_otp" in u_cols else ""
        req_o_otp_col = ", o.require_otp" if "require_otp" in o_cols else ""
        snap_col = ", o.address_snapshot_json" if "address_snapshot_json" in o_cols else ""
        has_origin = "created_via" in u_cols and "created_by_vendor_id" in u_cols
        orig_col = ", u.created_via, u.created_by_vendor_id" if has_origin else ""
        query = (
            f"SELECT s.id, s.route_id, s.order_id, s.return_id, s.customer_id, s.seq, s.fulls_exp, s.empties_exp, "
            f" s.status, s.triple, s.synced_at, s.rider_id{fr_col}{ij_col}, "
            " o.payment_mode, o.payment_status, o.total, o.state AS order_state, o.instructions,"
            f" o.window_start, o.idempotency_key, o.items AS order_items{req_o_otp_col}{snap_col}, "
            " a.formatted AS address_text, a.landmark, a.lift_flag, a.lat, a.lng, "
            f" u.name AS customer_name, u.phone AS customer_phone{pw_col}{off_col}{orig_col}{req_u_otp_col} "
            " FROM stops s "
            " JOIN routes r ON r.id = s.route_id "
            " LEFT JOIN orders o ON o.id = s.order_id "
            " LEFT JOIN returns ret ON ret.id = s.return_id "
            " LEFT JOIN addresses a ON a.id = COALESCE(o.address_id, ret.address_id) "
            " LEFT JOIN users u ON u.id = s.customer_id "
            " WHERE r.vendor_id = ? AND (r.date = ? OR substr(o.window_start, 1, 10) = ?) "
            " AND (s.rider_id = ? OR s.rider_id IS NULL) "
            " AND (o.window_start IS NULL OR length(o.window_start) < 10 "
            "      OR substr(o.window_start, 5, 1) != '-' "
            "      OR substr(o.window_start, 1, 10) >= ?) "
            " ORDER BY s.seq ASC"
        )
        rows = (await self._conn.execute(query, (vendor_id, day, day, rider_id, day))).fetchall()
        route_id = rows[0]["route_id"] if rows else None

        # Batch-load subscriptions, ledger (held + dues), custom rates, payments, and rider profile in 1 roundtrip
        cust_ids = list({r["customer_id"] for r in rows if r["customer_id"]})
        order_ids = list({r["order_id"] for r in rows if r["order_id"]})
        subs_by_customer: dict[str, tuple[str, str, str, str | None]] = {}
        held_by_customer: dict[str, int] = {}
        dues_by_customer: dict[str, int] = {}
        rates_by_customer: dict[str, tuple[int, int]] = {}
        paid_by_order: dict[str, int] = {}
        dues_posted_orders: set[str] = set()
        batch_stmts: list[tuple[str, tuple]] = []
        if cust_ids:
            ph = ",".join("?" for _ in cust_ids)
            sub_cols = await subscription_columns(self._conn)
            bm_sel = "billing_mode" if "billing_mode" in sub_cols else "'monthly_postpaid' AS billing_mode"
            bc_sel = "billing_cycle" if "billing_cycle" in sub_cols else "'monthly' AS billing_cycle"
            pt_sel = "paid_through_date" if "paid_through_date" in sub_cols else "NULL AS paid_through_date"
            batch_stmts.append((
                f"SELECT user_id, {bm_sel}, {bc_sel}, {pt_sel}, status FROM subscriptions"  # noqa: S608
                f" WHERE user_id IN ({ph})",
                tuple(cust_ids),
            ))
            batch_stmts.append((
                f"SELECT customer_id, held, dues FROM ledger WHERE customer_id IN ({ph})",  # noqa: S608
                tuple(cust_ids),
            ))
            batch_stmts.append((
                f"SELECT customer_id, refill_paise, container_paise FROM vendor_customer_rates"  # noqa: S608
                f" WHERE vendor_id = ? AND customer_id IN ({ph})",
                (vendor_id, *cust_ids),
            ))
        if order_ids:
            oph = ",".join("?" for _ in order_ids)
            batch_stmts.append((
                f"SELECT order_id, COALESCE(SUM(amount), 0) AS s FROM payments"  # noqa: S608
                f" WHERE order_id IN ({oph}) AND status IN ('paid', 'partial') GROUP BY order_id",
                tuple(order_ids),
            ))
            batch_stmts.append((
                f"SELECT DISTINCT ref_id FROM ledger_events WHERE ref_type = 'order'"  # noqa: S608
                f" AND kind = 'dues' AND d_dues > 0 AND ref_id IN ({oph})",
                tuple(order_ids),
            ))
        batch_stmts.append((
            "SELECT user_id, duty_status, duty_on, duty_off, updated_at FROM rider_profile WHERE user_id = ?",
            (rider_id,),
        ))
        prof_row = None
        try:
            batch_res = await self._conn.batch(batch_stmts)
            idx = 0
            if cust_ids:
                for sr in batch_res[idx].fetchall():
                    uid = str(sr["user_id"])
                    st = str(sr["status"] or "")
                    bm = str(sr["billing_mode"] or "")
                    bc = str(sr["billing_cycle"] or "monthly")
                    pt = sr["paid_through_date"]
                    if uid not in subs_by_customer or st == "active":
                        subs_by_customer[uid] = (st, bm, bc, str(pt) if pt else None)
                idx += 1
                for lr in batch_res[idx].fetchall():
                    cid = str(lr["customer_id"])
                    held_by_customer[cid] = max(0, int(lr["held"] or 0))
                    dues_by_customer[cid] = max(0, int(lr["dues"] or 0))
                idx += 1
                for rr in batch_res[idx].fetchall():
                    rates_by_customer[str(rr["customer_id"])] = (
                        int(rr["refill_paise"]),
                        int(rr["container_paise"]),
                    )
                idx += 1
            if order_ids:
                for pr in batch_res[idx].fetchall():
                    paid_by_order[str(pr["order_id"])] = int(pr["s"] or 0)
                idx += 1
                for dr in batch_res[idx].fetchall():
                    dues_posted_orders.add(str(dr["ref_id"]))
                idx += 1
            prof_row = batch_res[idx].fetchone()
        except Exception:
            # Minimal test schemas may omit rider_profile, subscriptions, ledger, rates, or payments
            if cust_ids or order_ids:
                for stmt_sql, stmt_params in batch_stmts[:-1]:
                    try:
                        res = await self._conn.execute(stmt_sql, stmt_params)
                        if "FROM subscriptions" in stmt_sql:
                            for sr in res.fetchall():
                                uid = str(sr["user_id"])
                                st = str(sr["status"] or "")
                                bm = str(sr["billing_mode"] or "")
                                bc = str(sr["billing_cycle"] or "monthly")
                                pt = sr["paid_through_date"]
                                if uid not in subs_by_customer or st == "active":
                                    subs_by_customer[uid] = (st, bm, bc, str(pt) if pt else None)
                        elif "FROM ledger" in stmt_sql:
                            for lr in res.fetchall():
                                cid = str(lr["customer_id"])
                                held_by_customer[cid] = max(0, int(lr["held"] or 0))
                                dues_by_customer[cid] = max(0, int(lr["dues"] or 0))
                        elif "FROM vendor_customer_rates" in stmt_sql:
                            for rr in res.fetchall():
                                rates_by_customer[str(rr["customer_id"])] = (
                                    int(rr["refill_paise"]),
                                    int(rr["container_paise"]),
                                )
                        elif "FROM payments" in stmt_sql:
                            for pr in res.fetchall():
                                paid_by_order[str(pr["order_id"])] = int(pr["s"] or 0)
                        elif "FROM ledger_events" in stmt_sql:
                            for dr in res.fetchall():
                                dues_posted_orders.add(str(dr["ref_id"]))
                    except Exception:
                        pass
            prof_row = await self.ensure_rider_profile(rider_id)

        from app.repositories.customer_rate_repo import vendor_pricing  # noqa: PLC0415
        from app.services.vendor._common import _parse_items  # noqa: PLC0415
        _, vendor_sell = await vendor_pricing(self._conn, str(vendor_id))

        seen_dues_customers: set[str] = set()
        stops: list[dict[str, Any]] = []
        for r in rows:
            d = dict(r)
            cust_id = d.get("customer_id")
            sub_info = subs_by_customer.get(cust_id) if cust_id else None
            is_sub = sub_info is not None and sub_info[0] == "active"
            billing_cycle = sub_info[2] if sub_info is not None else "monthly"
            paid_through_date = sub_info[3] if sub_info is not None else None
            is_advance_paid = bool(paid_through_date and paid_through_date >= day)
            idem_key = str(d.get("idempotency_key") or "")
            is_sub_order = is_sub and (idem_key.startswith("sub:") or ":sub:" in idem_key)
            dues_paise = dues_by_customer.get(cust_id, 0) if cust_id else 0
            jars_held = held_by_customer.get(cust_id, 0) if cust_id else 0
            if "is_offline_customer" in u_cols:
                is_offline_customer = bool(int(d.get("is_offline_customer") or 0))
            elif "password_hash" in d:
                is_offline_customer = not bool((str(d.get("password_hash") or "")).strip())
            else:
                is_offline_customer = False
            if has_origin:
                created_via = str(d.get("created_via") or "app")
                created_by_vendor_id = d.get("created_by_vendor_id")
            else:
                created_via = "vendor" if is_offline_customer else "app"
                created_by_vendor_id = None
            is_vendor_created = created_via == "vendor"
            sub_status = sub_info[0] if sub_info is not None else None

            stop_status = d["status"]
            order_state = d.get("order_state") or ""
            failure_reason = d.get("failure_reason") or ""
            if order_state == "cancelled" or failure_reason.startswith("CANCELLED"):
                stop_status = "cancelled"

            cash_collected = 0
            unpaid_today = (d.get("payment_status") or "").lower() == "unpaid_udhaar"
            try:
                triple_raw = d.get("triple")
                triple_obj = json.loads(triple_raw) if isinstance(triple_raw, str) and triple_raw else (
                    triple_raw if isinstance(triple_raw, dict) else {}
                )
                pod_obj = triple_obj.get("pod") if isinstance(triple_obj.get("pod"), dict) else {}
                cash_collected = int(pod_obj.get("cash") or triple_obj.get("cash") or 0)
                if triple_obj.get("unpaid_today"):
                    unpaid_today = True
            except Exception:
                cash_collected = 0

            is_cod = (d.get("payment_mode") or "").lower() == "cod"
            pstatus = (d.get("payment_status") or "unpaid").lower()
            is_paid = pstatus in ("paid", "paid_upi", "paid_cash")
            is_link_sent = pstatus == "link_sent"
            paid_sum = paid_by_order.get(str(d.get("order_id") or ""), 0)
            is_closed = stop_status in ("cancelled", "failed") or order_state == "cancelled"
            already_in_dues = str(d.get("order_id") or "") in dues_posted_orders

            if not is_cod or is_paid or is_link_sent or is_sub_order or is_advance_paid or unpaid_today or is_closed or already_in_dues:
                order_amt = 0
            else:
                order_amt = max(0, int(d.get("total") or 0) - paid_sum)

            # 3-case payment resolution (separated order_amount_due + past_dues):
            # 1. Active subscription scheduled refill (`sub:`) or advance-paid days: ₹0 daily cash
            # 2. Cancelled/inactive subscription with pending dues: collect dues once + order COD
            # 3. Extra jar or regular one-time order: collect order COD total (or ₹0 if prepaid)
            past_dues = 0
            if not is_sub_order and not is_sub and dues_paise > 0 and stop_status == "pending" and not unpaid_today and cust_id and cust_id not in seen_dues_customers:
                past_dues = dues_paise
                seen_dues_customers.add(cust_id)
            is_monthly_dues = past_dues > 0
            amount_due = order_amt + past_dues

            qty = int(d["fulls_exp"] or 1)
            max_empties = max(jars_held, qty)
            cust_rates = rates_by_customer.get(cust_id) if cust_id else None
            container_p = cust_rates[1] if (is_vendor_created and cust_rates) else vendor_sell
            parsed_items = _parse_items(d.get("items_json")) or _parse_items(d.get("order_items"))
            daily_rate_paise = self._vendor_svc._calc_daily_rate_paise(parsed_items, qty, container_p)
            rlat, rlng, pin_source = resolve_stop_coords(
                d.get("lat"), d.get("lng"), d.get("address_snapshot_json")
            )
            if is_offline_customer or not d.get("order_id"):
                otp_required = False
            elif d.get("require_otp") is not None:
                otp_required = bool(int(d["require_otp"]))
            elif d.get("require_delivery_otp") is not None:
                otp_required = bool(int(d["require_delivery_otp"]))
            else:
                otp_required = True

            stops.append({
                "id": d["id"],
                "seq": d["seq"],
                "status": stop_status,
                "order_state": order_state,
                "failure_reason": failure_reason,
                "order_id": d["order_id"],
                "customer_id": cust_id,
                "customer_name": d["customer_name"] or "Customer",
                "customer_phone": (d["customer_phone"] or "").strip(),
                "is_offline_customer": is_offline_customer,
                "otp_required": otp_required,
                "created_via": created_via,
                "created_by_vendor_id": created_by_vendor_id,
                "is_vendor_created": is_vendor_created,
                "subscription_status": sub_status,
                "quantity": qty,
                "jars_held": jars_held,
                "max_empties": max_empties,
                "empties_expected": max_empties,
                "payment_mode": "cod" if is_cod else "prepaid",
                "payment_status": pstatus,
                "is_paid": is_paid,
                "unpaid_today": unpaid_today,
                "cash_collected": cash_collected,
                "order_amount_due": order_amt,
                "past_dues": past_dues,
                "amount_due": amount_due,
                "order_amount": order_amt,
                "daily_rate_paise": daily_rate_paise,
                "container_paise": container_p,
                "is_subscription": is_sub_order,
                "billing_cycle": billing_cycle,
                "paid_through_date": paid_through_date,
                "is_advance_paid": is_advance_paid,
                "is_monthly_dues": is_monthly_dues,
                "monthly_dues": past_dues,
                "billing_mode": "monthly_postpaid" if is_sub_order else "one_time",
                "window_start": d.get("window_start") or "",
                "synced_at": d.get("synced_at"),
                "lat": rlat,
                "lng": rlng,
                "pin_source": pin_source,
                "address": {
                    "formatted": d["address_text"] or "Delivery address",
                    "landmark": d["landmark"] or "",
                    "has_lift": bool(d.get("lift_flag")),
                    "lat": rlat,
                    "lng": rlng,
                },
                "instructions": d.get("instructions") or "",
            })

        total = len(stops)
        delivered = sum(1 for s in stops if s["status"] == "done")
        pending = sum(1 for s in stops if s["status"] == "pending")
        cash_collected_today = sum(int(s.get("cash_collected") or 0) for s in stops if s["status"] == "done")
        try:
            from app.db_schema import vendor_counter_sales_columns  # noqa: PLC0415

            if await vendor_counter_sales_columns(self._conn):
                crow = (await self._conn.execute(
                    "SELECT COALESCE(SUM(cash_paise), 0) AS c FROM vendor_counter_sales"
                    " WHERE vendor_id = ? AND recorded_by_user_id = ? AND sale_date = ?",
                    (vendor_id, rider_id, day),
                )).fetchone()
                if crow is not None:
                    cash_collected_today += int(crow["c"] or 0)
        except Exception:
            pass
        prof = dict(prof_row) if prof_row is not None else await self.ensure_rider_profile(rider_id)
        tracking_policy = None
        try:
            from app.services.tracking_service import TrackingService  # noqa: PLC0415

            tracking_policy = await TrackingService(self._conn).evaluate_rider_eligibility(
                rider_id, require_armed=True
            )
        except Exception:
            tracking_policy = None

        return {
            "rider": rider,
            "route_id": route_id,
            "date": day,
            "duty_status": prof.get("duty_status", "on_duty"),
            "stops": stops,
            "summary": {
                "total": total,
                "delivered": delivered,
                "pending": pending,
                "cash_collected_today": cash_collected_today,
            },
            "tracking_policy": tracking_policy,
        }

    async def complete_stop(self, rider_id: str, stop_id: str, payload: dict) -> dict:
        rider = await self._get_rider(rider_id)
        prof = await self.ensure_rider_profile(rider_id)
        if prof.get("duty_status") != "on_duty":
            raise ValidationError("Rider must be on duty to deliver stops.",
                                  details={"duty_status": prof.get("duty_status")})
        vendor_id = rider.get("assigned_vendor_id")
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})

        from app.db import WRITE_LOCK
        from app.services.dispatch_service import write_audit

        # Verify stop belongs to a route owned by the rider's vendor
        stop = (await self._conn.execute(
            "SELECT s.id, s.order_id, r.vendor_id, s.rider_id, s.customer_id, s.fulls_exp FROM stops s JOIN routes r ON s.route_id = r.id WHERE s.id = ?",
            (stop_id,),
        )).fetchone()
        if stop is None or stop["vendor_id"] != vendor_id:
            raise NotFoundError("Stop not found.", {"stop_id": stop_id})

        # Security check: If stop is explicitly assigned to another rider, reject
        if stop["rider_id"] is not None and stop["rider_id"] != rider_id:
            raise NotFoundError("Stop not found.", {"stop_id": stop_id})

        # Enforce empty jar limit + cash advance ceiling (max ₹9,999 and max due + ₹500 advance)
        sanitized_payload = dict(payload)
        idem_key = str(sanitized_payload.pop("idempotency_key", "") or "").strip()
        scoped_idem = f"POST /v1/rider/stops/{stop_id}/complete:{idem_key}" if idem_key else ""
        phash = (
            hashlib.sha256(json.dumps(sanitized_payload, sort_keys=True).encode()).hexdigest()
            if scoped_idem
            else ""
        )
        if scoped_idem:
            stored = (await self._conn.execute(
                "SELECT payload_hash, result FROM idempotency_keys WHERE user_id = ? AND scoped_key = ?",
                (rider_id, scoped_idem),
            )).fetchone()
            if stored is not None:
                if stored["payload_hash"] != phash:
                    raise PayloadMismatchError(
                        message="Idempotency-Key was already used with a different payload.",
                        details={"stop_id": stop_id},
                    )
                return {**json.loads(stored["result"]), "replay": True}
        cust_id = stop["customer_id"]
        dues_now = 0
        if cust_id:
            try:
                led = (await self._conn.execute(
                    "SELECT held, dues FROM ledger WHERE customer_id = ?",
                    (cust_id,),
                )).fetchone()
                jars_held = max(0, int(led["held"] or 0)) if led is not None else 0
                dues_now = max(0, int(led["dues"] or 0)) if led is not None else 0
                if "empties_count" in sanitized_payload:
                    fulls_exp = max(1, int(stop["fulls_exp"] or 1))
                    req_empties = max(0, int(sanitized_payload.get("empties_count") or 0))
                    sanitized_payload["empties_count"] = min(req_empties, max(jars_held, fulls_exp))
            except Exception:
                pass

        cash_amt = int(sanitized_payload.get("cash") or 0)
        if cash_amt > MAX_RIDER_CASH_PAISE:
            raise ValidationError(
                "Cash collected cannot exceed ₹9,999 per stop.",
                {"cash": cash_amt, "max_cash_paise": MAX_RIDER_CASH_PAISE},
            )
        if cash_amt > 0:
            order_due = 0
            if stop["order_id"]:
                orow = (await self._conn.execute(
                    "SELECT n, total, payment_status, idempotency_key FROM orders WHERE id = ?",
                    (stop["order_id"],),
                )).fetchone()
                if orow is not None:
                    idem_k = str(orow["idempotency_key"] or "")
                    is_sub = ":sub:" in idem_k or idem_k.startswith("sub:")
                    if not is_sub and orow["payment_status"] not in ("paid_upi", "paid_cash"):
                        raw_total = max(0, int(orow["total"] or 0))
                        orig_n = max(1, int(orow["n"] or 1))
                        fulls_req = sanitized_payload.get("fulls_given")
                        if fulls_req is not None and 0 <= int(fulls_req) < orig_n:
                            order_due = (raw_total * max(0, int(fulls_req))) // orig_n
                        else:
                            order_due = raw_total
            extra_fees = 0
            caps_req = max(0, int(sanitized_payload.get("caps_missing") or 0))
            dmg_req = max(0, int(sanitized_payload.get("damaged_empties") or 0))
            if caps_req > 0 or dmg_req > 0:
                from app.repositories.customer_rate_repo import db_money_rates  # noqa: PLC0415

                mr = await db_money_rates(self._conn)
                extra_fees = caps_req * int(mr["cap"]) + dmg_req * int(mr["damage"])
            expected_due = order_due + dues_now + extra_fees
            max_allowed_cash = min(MAX_RIDER_CASH_PAISE, expected_due + MAX_RIDER_ADVANCE_EXCESS_PAISE)
            if cash_amt > max_allowed_cash:
                raise ValidationError(
                    f"Cash collected cannot exceed ₹{max_allowed_cash // 100} (due + max ₹500 advance).",
                    {"cash": cash_amt, "max_allowed_paise": max_allowed_cash},
                )

        # Link rider_id before pod_complete so vendor route/stop reflects the rider
        if stop["rider_id"] is None:
            with WRITE_LOCK:
                await self._conn.execute(
                    "UPDATE stops SET rider_id = ? WHERE id = ?",
                    (rider_id, stop_id),
                )
                self._conn.commit()

        # Delegate to proven, hardened VendorService.pod_complete
        result = await self._vendor_svc.pod_complete(vendor_id, stop_id, sanitized_payload)

        try:
            await write_audit(
                self._conn,
                actor=rider_id,
                action="rider.complete_stop",
                entity="stops",
                entity_id=stop_id,
            )
        except Exception:
            pass

        # If cash was collected (> 0) and pod_complete did NOT already post it
        # (e.g. dues-only stop where order.total == 0), clear dues & credit in_hand once.
        cash_amt = int(sanitized_payload.get("cash") or 0)
        if cash_amt > 0 and cust_id and not result.get("replay") and not result.get("cash_posted"):
            try:
                from app.repositories.ledger_repo import LedgerRepo
                led = (await self._conn.execute(
                    "SELECT dues FROM ledger WHERE customer_id = ?",
                    (cust_id,),
                )).fetchone()
                dues_now = max(0, int(led["dues"] or 0)) if led else 0
                if dues_now > 0:
                    clear_amt = min(cash_amt, dues_now)
                    await LedgerRepo(self._conn).apply_event(
                        cust_id,
                        d_dues=-clear_amt,
                        ref=f"stop:{stop_id}",
                        actor=rider_id,
                        reason="rider cash dues collected",
                    )
            except Exception:
                pass
            try:
                await self._vendor_svc.cash_post(vendor_id, stop_id, cash_amt)
            except Exception:
                pass

        out_resp = {
            "status": "delivered",
            "stop_id": stop_id,
            "replay": result.get("replay", False),
        }
        if scoped_idem and not out_resp["replay"]:
            with WRITE_LOCK:
                await self._conn.execute(
                    "INSERT OR IGNORE INTO idempotency_keys(user_id, scoped_key, order_id,"
                    " payload_hash, result, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                    (
                        rider_id,
                        scoped_idem,
                        stop_id,
                        phash,
                        json.dumps({"status": "delivered", "stop_id": stop_id}),
                        _dt.datetime.now(_dt.timezone.utc).isoformat(),
                    ),
                )
                self._conn.commit()
        return out_resp

    async def fail_stop(self, rider_id: str, stop_id: str, reason_code: str, note: str = "") -> dict:
        from app.services.dispatch_service import write_audit

        rider = await self._get_rider(rider_id)
        prof = await self.ensure_rider_profile(rider_id)
        if prof.get("duty_status") != "on_duty":
            raise ValidationError("Rider must be on duty to update stops.",
                                  details={"duty_status": prof.get("duty_status")})
        vendor_id = rider.get("assigned_vendor_id")
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})

        stop = (await self._conn.execute(
            "SELECT s.id, r.vendor_id, s.rider_id FROM stops s JOIN routes r ON s.route_id = r.id WHERE s.id = ?",
            (stop_id,),
        )).fetchone()
        if stop is None or stop["vendor_id"] != vendor_id:
            raise NotFoundError("Stop not found.", {"stop_id": stop_id})

        if stop["rider_id"] is not None and stop["rider_id"] != rider_id:
            raise NotFoundError("Stop not found.", {"stop_id": stop_id})

        out = await self._vendor_svc.fail_stop(vendor_id, stop_id, reason_code, note)
        try:
            await write_audit(
                self._conn,
                actor=rider_id,
                action="rider.fail_stop",
                entity="stops",
                entity_id=stop_id,
            )
        except Exception:
            pass
        return out

    async def cancel_stop(
        self,
        rider_id: str,
        stop_id: str,
        cancel_otp: str | None = None,
        reason: str = "CUSTOMER_UNREACHABLE",
        note: str = "",
    ) -> dict:
        from app.db import WRITE_LOCK
        from app.core.errors import ConflictError, NotFoundError, ValidationError
        from app.repositories.order_repo import OrderRepo
        from app.services.dispatch_service import write_audit
        from app.services.notifications import emit_notification
        from app.services.realtime_notify import emit_sync_signal

        rider = await self._get_rider(rider_id)
        prof = await self.ensure_rider_profile(rider_id)
        if prof.get("duty_status") != "on_duty":
            raise ValidationError(
                "Rider must be on duty to cancel stops.",
                {"duty_status": prof.get("duty_status")},
            )
        vendor_id = rider.get("assigned_vendor_id")
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})

        clean_reason = (reason or "").strip()
        if not clean_reason:
            raise ValidationError("Cancellation reason is required.", {"reason": reason})

        stop = (await self._conn.execute(
            "SELECT s.id, s.route_id, s.order_id, s.customer_id, s.status, s.rider_id,"
            " r.vendor_id, u.name AS customer_name"
            " FROM stops s JOIN routes r ON s.route_id = r.id"
            " LEFT JOIN users u ON u.id = s.customer_id WHERE s.id = ?",
            (stop_id,),
        )).fetchone()
        if stop is None or stop["vendor_id"] != vendor_id:
            raise NotFoundError("Stop not found.", {"stop_id": stop_id})
        if stop["rider_id"] is not None and stop["rider_id"] != rider_id:
            raise NotFoundError("Stop not found.", {"stop_id": stop_id})
        if stop["status"] in ("done", "failed"):
            raise ConflictError("Stop is already finalized.", {"status": stop["status"]})

        order_id = stop["order_id"]
        cust_id = stop["customer_id"]
        if order_id:
            try:
                await OrderRepo(self._conn).cancel_settle(
                    order_id, {"id": rider_id, "role": "rider"}
                )
            except Exception:
                try:
                    await OrderRepo(self._conn).transition(
                        order_id,
                        "cancelled",
                        {"id": rider_id, "role": "rider"},
                        f"Rider cancelled: {clean_reason}",
                    )
                except Exception:
                    pass

        reason_text = f"CANCELLED: {clean_reason}" + (f" — {note.strip()}" if note and note.strip() else "")
        now = _dt.datetime.now(_dt.timezone.utc).isoformat()
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE stops SET status = 'failed', failure_reason = ?, synced_at = ? WHERE id = ?",
                (reason_text, now, stop_id),
            )
            self._conn.commit()

        try:
            await write_audit(
                self._conn,
                actor=rider_id,
                action="rider.cancel_stop",
                entity="stops",
                entity_id=stop_id,
            )
        except Exception:
            pass

        rider_name = str(rider.get("name") or "Rider").strip()
        cust_name = str(stop["customer_name"] or "Customer").strip()
        await emit_notification(
            self._conn,
            user_id=str(vendor_id),
            event_type="order_cancelled_by_rider",
            entity_type="stop",
            entity_id=stop_id,
            payload={
                "title": f"Stop cancelled by {rider_name}",
                "body": f"{cust_name} ({clean_reason})",
                "reason": clean_reason,
                "rider_name": rider_name,
            },
        )
        if cust_id:
            await emit_notification(
                self._conn,
                user_id=str(cust_id),
                event_type="order_cancelled",
                entity_type="order" if order_id else "stop",
                entity_id=str(order_id or stop_id),
                payload={
                    "title": "Delivery cancelled",
                    "body": f"Your delivery was cancelled by {rider_name} ({clean_reason}).",
                    "reason": clean_reason,
                    "rider_name": rider_name,
                },
            )
        await emit_sync_signal(
            vendor_id=str(vendor_id),
            rider_id=rider_id,
            entity_user_id=str(cust_id) if cust_id else None,
            order_id=str(order_id) if order_id else None,
            scope="route",
            resource_id=stop_id,
        )

        return {"stop_id": stop_id, "status": "cancelled", "reason": clean_reason}

    async def customer_history(self, rider_id: str, customer_id: str, limit: int = 30) -> dict:
        rider = await self._get_rider(rider_id)
        vendor_id = rider.get("assigned_vendor_id")
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})
        return await self._vendor_svc.customer_history(str(vendor_id), customer_id, limit=limit)

    async def update_stop_pin(self, rider_id: str, stop_id: str, lat: float, lng: float) -> dict:
        rider = await self._get_rider(rider_id)
        vendor_id = rider.get("assigned_vendor_id")
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})
        stop = (await self._conn.execute(
            "SELECT s.id, s.customer_id, s.order_id, s.rider_id, r.vendor_id"
            " FROM stops s JOIN routes r ON r.id = s.route_id WHERE s.id = ?",
            (stop_id,),
        )).fetchone()
        if stop is None or stop["vendor_id"] != vendor_id:
            raise NotFoundError("Stop not found.", {"stop_id": stop_id})
        if stop["rider_id"] is not None and stop["rider_id"] != rider_id:
            raise NotFoundError("Stop not found.", {"stop_id": stop_id})
        if not stop["customer_id"]:
            raise ValidationError("Stop has no customer linked.", {"stop_id": stop_id})
        return await self._vendor_svc.update_customer_pin(str(vendor_id), str(stop["customer_id"]), lat, lng)

    async def list_vendor_customers(self, rider_id: str) -> dict:
        """Synced vendor customer directory (vendor-entered & app) for on-duty quick deliveries."""
        rider = await self._get_rider(rider_id)
        vendor_id = rider.get("assigned_vendor_id")
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})
        directory = await self._vendor_svc.today_customers(vendor_id)
        customers = directory.get("customers") or []
        cids = [str(c["customer_id"]) for c in customers if c.get("customer_id")]
        addr_by_cid: dict[str, dict] = {}
        if cids:
            ph = ",".join("?" for _ in cids)
            arows = (await self._conn.execute(
                f"SELECT user_id, formatted, landmark, pincode, lift_flag FROM addresses"  # noqa: S608
                f" WHERE user_id IN ({ph}) ORDER BY rowid ASC",
                tuple(cids),
            )).fetchall()
            for ar in arows:
                addr_by_cid[str(ar["user_id"])] = {
                    "formatted": ar["formatted"] or ar["landmark"] or "Delivery address",
                    "landmark": ar["landmark"] or "",
                    "pincode": ar["pincode"] or "",
                    "has_lift": bool(ar["lift_flag"]),
                }
        for c in customers:
            c["address"] = addr_by_cid.get(
                str(c["customer_id"]),
                {"formatted": "Delivery address", "landmark": "", "pincode": "", "has_lift": False},
            )
        return {
            "date": directory.get("date"),
            "vendor_id": vendor_id,
            "customers": customers,
        }

    async def record_counter_sale(self, rider_id: str, payload: dict) -> dict:
        """Allow an on-duty rider to record a vendor-customer quick delivery or guest/extra jar."""
        rider = await self._get_rider(rider_id)
        prof = await self.ensure_rider_profile(rider_id)
        if prof.get("duty_status") != "on_duty":
            raise ValidationError(
                "Rider must be on duty to log deliveries or extra jars.",
                details={"duty_status": prof.get("duty_status")},
            )
        qty = int(payload.get("qty") or 0)
        if qty < 1 or qty > MAX_RIDER_EXTRA_JARS:
            raise ValidationError(
                f"Riders can log at most {MAX_RIDER_EXTRA_JARS} extra jars per delivery.",
                details={"qty": qty, "max_qty": MAX_RIDER_EXTRA_JARS},
            )
        vendor_id = rider.get("assigned_vendor_id")
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})
        return await self._vendor_svc.record_counter_sale(
            vendor_id,
            payload,
            actor_id=rider_id,
            actor_role="rider",
        )

    async def collect_empties(self, rider_id: str, customer_id: str, payload: dict) -> dict:
        """Collect standalone empty jars from an assigned customer (0 full jars delivered)."""
        import uuid as _uuid
        from app.core.db_utils import table_cols  # noqa: PLC0415
        from app.core.time_utils import utc_now_iso  # noqa: PLC0415
        from app.db import WRITE_LOCK  # noqa: PLC0415
        from app.repositories.customer_rate_repo import db_money_rates  # noqa: PLC0415
        from app.repositories.ledger_repo import LedgerRepo  # noqa: PLC0415
        from app.services.dispatch_service import write_audit  # noqa: PLC0415
        from app.services.vendor._common import PayloadMismatchError, apply_stop_cap_and_damage_charges  # noqa: PLC0415

        rider = await self._get_rider(rider_id)
        prof = await self.ensure_rider_profile(rider_id)
        if prof.get("duty_status") != "on_duty":
            raise ValidationError(
                "Rider must be on duty to collect empty jars.",
                details={"duty_status": prof.get("duty_status")},
            )
        vendor_id = str(rider.get("assigned_vendor_id") or "").strip()
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})

        u_cols = await table_cols(self._conn, "users")
        susp_sel = ", suspended" if "suspended" in u_cols else ""
        del_sel = ", deleted_at" if "deleted_at" in u_cols else ""
        cust = (await self._conn.execute(
            f"SELECT id, assigned_vendor_id{susp_sel}{del_sel} FROM users WHERE id = ? AND role = 'user'",  # noqa: S608
            (customer_id,),
        )).fetchone()
        if cust is None or str(cust["assigned_vendor_id"] or "") != vendor_id:
            raise NotFoundError("Customer not found.", {"customer_id": customer_id})
        if "deleted_at" in u_cols and cust["deleted_at"]:
            raise NotFoundError("Customer not found.", {"customer_id": customer_id})
        if "suspended" in u_cols and cust["suspended"]:
            raise ConflictError("Account is suspended.", {"customer_id": customer_id})

        empties_collected = int(payload.get("empties_collected") or 0)
        damaged_empties = max(0, int(payload.get("damaged_empties") or 0))
        caps_missing = max(0, int(payload.get("caps_missing") or 0))
        empty_cond = str(payload.get("empty_condition") or "cracked").strip().lower()
        note = str(payload.get("note") or "").strip()[:240]
        if empties_collected < 1 or empties_collected > 50:
            raise ValidationError(
                "empties_collected must be between 1 and 50.",
                {"empties_collected": empties_collected},
            )
        if damaged_empties > empties_collected:
            raise ValidationError(
                "Damaged jars cannot exceed empty jars collected.",
                {"damaged_empties": damaged_empties, "empties_collected": empties_collected},
            )
        usable_empties = max(0, empties_collected - damaged_empties)
        if caps_missing > usable_empties:
            raise ValidationError(
                "Missing caps cannot exceed usable empty jars collected.",
                {"caps_missing": caps_missing, "usable_empties": usable_empties},
            )

        idem_key = str(payload.get("idempotency_key") or "").strip()
        scoped_idem = (
            f"POST /v1/rider/customers/{customer_id}/collect-empties:{idem_key}"
            if idem_key
            else ""
        )
        phash = (
            hashlib.sha256(
                json.dumps(
                    {
                        "customer_id": customer_id,
                        "empties_collected": empties_collected,
                        "damaged_empties": damaged_empties,
                        "caps_missing": caps_missing,
                        "empty_condition": empty_cond if damaged_empties > 0 else "",
                    },
                    sort_keys=True,
                ).encode()
            ).hexdigest()
            if scoped_idem
            else ""
        )

        mr = await db_money_rates(self._conn)
        ledger = LedgerRepo(self._conn)
        collect_id = _uuid.uuid4().hex
        now = utc_now_iso()

        with WRITE_LOCK:
            if scoped_idem:
                stored = (await self._conn.execute(
                    "SELECT payload_hash, result FROM idempotency_keys WHERE user_id = ? AND scoped_key = ?",
                    (rider_id, scoped_idem),
                )).fetchone()
                if stored is not None:
                    if stored["payload_hash"] != phash:
                        raise PayloadMismatchError(
                            message="Idempotency-Key was already used with a different payload.",
                            details={"customer_id": customer_id},
                        )
                    return {**json.loads(stored["result"]), "replay": True}

            led = await ledger.get(customer_id)
            cur_held = max(0, int(led.get("held") or 0))
            if cur_held <= 0:
                raise ValidationError(
                    "Customer has no held jars to collect.",
                    {"held": cur_held},
                )
            if empties_collected > cur_held:
                raise ValidationError(
                    f"Cannot collect {empties_collected} empty jars; customer only holds {cur_held}.",
                    {"empties_collected": empties_collected, "held": cur_held},
                )

            try:
                updated_led = await ledger.apply_event(
                    customer_id,
                    d_held=-empties_collected,
                    ref=f"rider_collect:{collect_id}",
                    actor=rider_id,
                    reason=note or "rider empty jar collection",
                    commit=False,
                )
                if caps_missing > 0 or damaged_empties > 0:
                    await apply_stop_cap_and_damage_charges(
                        self._conn,
                        ledger,
                        stop_id=f"collect:{collect_id}",
                        order_id=None,
                        customer_id=customer_id,
                        actor_id=rider_id,
                        caps_missing=caps_missing,
                        damaged_empties=damaged_empties,
                        cap_rate=int(mr["cap"]),
                        damage_rate=int(mr["damage"]),
                    )
                    updated_led = await ledger.get(customer_id)
                if damaged_empties > 0:
                    try:
                        await self._conn.execute(
                            "INSERT INTO damaged_containers (id, order_id, stop_id, customer_id, vendor_id, qty, condition, note, created_at)"
                            " VALUES (?, NULL, NULL, ?, ?, ?, ?, ?, ?)",
                            (
                                _uuid.uuid4().hex,
                                customer_id,
                                vendor_id,
                                damaged_empties,
                                empty_cond,
                                note,
                                now,
                            ),
                        )
                    except Exception:
                        pass
                await write_audit(
                    self._conn,
                    actor=rider_id,
                    actor_role="rider",
                    action="rider.collect_empties",
                    entity="ledger",
                    entity_id=customer_id,
                    after=json.dumps({
                        "collect_id": collect_id,
                        "empties_collected": empties_collected,
                        "damaged_empties": damaged_empties,
                        "caps_missing": caps_missing,
                    }),
                )
                out_resp = {
                    "collect_id": collect_id,
                    "customer_id": customer_id,
                    "empties_collected": empties_collected,
                    "damaged_empties": damaged_empties,
                    "caps_missing": caps_missing,
                    "held": int(updated_led.get("held") or 0),
                    "dues": int(updated_led.get("dues") or 0),
                    "replay": False,
                }
                if scoped_idem:
                    await self._conn.execute(
                        "INSERT OR IGNORE INTO idempotency_keys(user_id, scoped_key, order_id,"
                        " payload_hash, result, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                        (
                            rider_id,
                            scoped_idem,
                            collect_id,
                            phash,
                            json.dumps(out_resp),
                            now,
                        ),
                    )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

        from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

        await emit_sync_signal(
            vendor_id=vendor_id,
            rider_id=rider_id,
            entity_user_id=customer_id,
            admin=True,
            scope="wallet",
            resource_id=customer_id,
        )
        return out_resp

    async def create_quick_order(self, rider_id: str, customer_id: str, payload: dict) -> dict:
        """Create an OTP-verified dispatched order + stop for an app-joined customer."""
        import uuid as _uuid
        from app.api.deps import get_settings  # noqa: PLC0415
        from app.core.db_utils import table_cols  # noqa: PLC0415
        from app.core.ids import new_uuid7  # noqa: PLC0415
        from app.core.time_utils import utc_now_iso  # noqa: PLC0415
        from app.db import WRITE_LOCK  # noqa: PLC0415
        from app.services import delivery_code  # noqa: PLC0415
        from app.services.dispatch_service import write_audit  # noqa: PLC0415

        rider = await self._get_rider(rider_id)
        prof = await self.ensure_rider_profile(rider_id)
        if prof.get("duty_status") != "on_duty":
            raise ValidationError(
                "Rider must be on duty to start an OTP delivery.",
                details={"duty_status": prof.get("duty_status")},
            )
        vendor_id = str(rider.get("assigned_vendor_id") or "").strip()
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})

        u_cols = await table_cols(self._conn, "users")
        off_sel = ", is_offline_customer" if "is_offline_customer" in u_cols else ""
        pw_sel = ", password_hash" if "password_hash" in u_cols else ""
        cust = (await self._conn.execute(
            f"SELECT id, name, phone, assigned_vendor_id{off_sel}{pw_sel} FROM users WHERE id = ? AND role = 'user'",  # noqa: S608
            (customer_id,),
        )).fetchone()
        if cust is None or str(cust["assigned_vendor_id"] or "") != vendor_id:
            raise NotFoundError("Customer not found.", {"customer_id": customer_id})

        if "is_offline_customer" in u_cols:
            is_offline = bool(int(cust["is_offline_customer"] or 0))
        elif "password_hash" in u_cols:
            is_offline = not bool(str(cust["password_hash"] or "").strip())
        else:
            is_offline = False

        raw_sku = str(payload.get("sku") or "container_20l").strip().lower()
        if raw_sku in ("refill", "refill_20l"):
            raise ValidationError("Only 20L Water Container is supported.", {"sku": raw_sku})
        sku = "container"
        raw_qty = int(payload.get("qty") or 1)
        if raw_qty < 1 or raw_qty > MAX_RIDER_EXTRA_JARS:
            raise ValidationError(
                f"Riders can request at most {MAX_RIDER_EXTRA_JARS} extra jars per order.",
                {"qty": raw_qty, "max_qty": MAX_RIDER_EXTRA_JARS},
            )
        qty = raw_qty
        empties = max(0, min(50, int(payload.get("empties_returned") or 0)))

        from app.repositories.customer_rate_repo import resolve_customer_pricing  # noqa: PLC0415

        resolved_p = await resolve_customer_pricing(self._conn, customer_id)
        unit_paise = int(resolved_p["sell_paise"])
        margin_per_jar = int(resolved_p["margin_paise"])
        buy_per_jar = int(resolved_p["buy_paise"])
        total_paise = qty * unit_paise
        day = _today()
        now = utc_now_iso()
        idem_key = (str(payload.get("idempotency_key") or "").strip()) or _uuid.uuid4().hex
        scoped_idem = f"POST /v1/rider/quick-order:{idem_key}"

        existing_order = (await self._conn.execute(
            "SELECT id FROM orders WHERE user_id = ? AND idempotency_key = ? LIMIT 1",
            (customer_id, scoped_idem),
        )).fetchone()
        if existing_order is not None:
            ex_stop = (await self._conn.execute(
                "SELECT id FROM stops WHERE order_id = ? ORDER BY version DESC LIMIT 1",
                (existing_order["id"],),
            )).fetchone()
            route_data = await self.routes_today(rider_id, day)
            for s in route_data.get("stops") or []:
                if ex_stop is not None and s["id"] == ex_stop["id"]:
                    return {"stop": s, "order_id": existing_order["id"], "replay": True}

        arow = (await self._conn.execute(
            "SELECT id, formatted, landmark, lift_flag FROM addresses WHERE user_id = ? ORDER BY rowid DESC LIMIT 1",
            (customer_id,),
        )).fetchone()
        o_cols = await table_cols(self._conn, "orders")
        s_cols = await table_cols(self._conn, "stops")
        a_cols = await table_cols(self._conn, "addresses")
        led_row = (await self._conn.execute(
            "SELECT held, dues FROM ledger WHERE customer_id = ?",
            (customer_id,),
        )).fetchone()
        jars_held = max(0, int(led_row["held"] or 0)) if led_row is not None else 0
        e_count = min(empties, max(jars_held, qty))
        otp_code = delivery_code.mint()
        expires_at = delivery_code.expires_at()
        order_id = new_uuid7()
        stop_id = new_uuid7()
        items_json = json.dumps([{"sku": sku, "qty": qty}])
        win_end = (_dt.datetime.now(_dt.timezone.utc) + _dt.timedelta(minutes=30)).isoformat()

        with WRITE_LOCK:
            try:
                if arow is not None:
                    addr_id = str(arow["id"])
                else:
                    addr_id = new_uuid7()
                    if "formatted" in a_cols and "pincode" in a_cols:
                        await self._conn.execute(
                            "INSERT INTO addresses(id, user_id, label, formatted, pincode, created_at)"
                            " VALUES (?, ?, 'Home', 'Registered delivery address', '462001', ?)",
                            (addr_id, customer_id, now),
                        )
                    else:
                        await self._conn.execute(
                            "INSERT INTO addresses(id, user_id, label, created_at) VALUES (?, ?, 'Home', ?)",
                            (addr_id, customer_id, now),
                        )

                r_row = (await self._conn.execute(
                    "SELECT id FROM routes WHERE vendor_id = ? AND date = ? LIMIT 1",
                    (vendor_id, day),
                )).fetchone()
                if r_row is None:
                    route_id = new_uuid7()
                    await self._conn.execute(
                        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES (?, ?, ?, '', 'open')",
                        (route_id, day, vendor_id),
                    )
                else:
                    route_id = str(r_row["id"])

                seq_row = (await self._conn.execute(
                    "SELECT COALESCE(MAX(seq), 0) + 1 AS nxt FROM stops WHERE route_id = ?",
                    (route_id,),
                )).fetchone()
                seq = int(seq_row["nxt"] or 1)

                o_fields = [
                    "id", "user_id", "address_id", "items", "n", "e", "m",
                    "water_bill", "deposit_due", "cap_charge", "total",
                    "payment_mode", "payment_status", "state",
                    "window_start", "window_end", "idempotency_key",
                    "payload_hash", "quote_hash", "quote_rate_version", "created_at",
                ]
                o_vals: list[object] = [
                    order_id, customer_id, addr_id, items_json, qty, e_count, 0,
                    total_paise, 0, 0, total_paise,
                    "cod", "unpaid", "dispatched",
                    now, win_end, scoped_idem,
                    "", "", "v1", now,
                ]
                if "delivery_otp" in o_cols:
                    o_fields.append("delivery_otp")
                    o_vals.append(otp_code)
                if "platform_margin_paise" in o_cols:
                    o_fields.append("platform_margin_paise")
                    o_vals.append(margin_per_jar * qty)
                if "vendor_buy_paise" in o_cols:
                    o_fields.append("vendor_buy_paise")
                    o_vals.append(buy_per_jar * qty)
                if "refill_qty" in o_cols:
                    o_fields.append("refill_qty")
                    o_vals.append(0)
                if "container_qty" in o_cols:
                    o_fields.append("container_qty")
                    o_vals.append(qty)
                await self._conn.execute(
                    f"INSERT INTO orders({', '.join(o_fields)}) VALUES ({', '.join('?' for _ in o_fields)})",  # noqa: S608
                    tuple(o_vals),
                )
                await self._conn.execute(
                    "INSERT INTO order_events(id, order_id, from_state, to_state, actor_id, actor_role, reason, created_at)"
                    " VALUES (?, ?, NULL, 'dispatched', ?, 'rider', 'rider quick delivery', ?)",
                    (new_uuid7(), order_id, rider_id, now),
                )

                s_fields = [
                    "id", "route_id", "order_id", "customer_id", "seq",
                    "fulls_exp", "empties_exp", "version", "status",
                ]
                s_vals: list[object] = [
                    stop_id, route_id, order_id, customer_id, seq,
                    qty, e_count, 1, "pending",
                ]
                if "rider_id" in s_cols:
                    s_fields.append("rider_id")
                    s_vals.append(rider_id)
                if "items_json" in s_cols:
                    s_fields.append("items_json")
                    s_vals.append(items_json)
                if "pod_otp" in s_cols:
                    s_fields.append("pod_otp")
                    s_vals.append(otp_code)
                if "pod_otp_expires_at" in s_cols:
                    s_fields.append("pod_otp_expires_at")
                    s_vals.append(expires_at)
                await self._conn.execute(
                    f"INSERT INTO stops({', '.join(s_fields)}) VALUES ({', '.join('?' for _ in s_fields)})",  # noqa: S608
                    tuple(s_vals),
                )
                await write_audit(
                    self._conn,
                    actor=rider_id,
                    actor_role="rider",
                    action="rider.quick_order",
                    entity="orders",
                    entity_id=order_id,
                    after=f"customer={customer_id},qty={qty},sku={sku},offline={is_offline}",
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

        route_data = await self.routes_today(rider_id, day)
        created_stop = next(
            (s for s in (route_data.get("stops") or []) if s["id"] == stop_id),
            None,
        )
        return {
            "order_id": order_id,
            "stop_id": stop_id,
            "stop": created_stop,
            "is_offline_customer": is_offline,
        }

    async def money_pos(self, rider_id: str, date: str | None = None) -> dict:
        from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

        return await DuesCollectionService(self._conn).get_rider_money_pos(rider_id, day=date)

    async def collect_dues(
        self,
        rider_id: str,
        *,
        customer_id: str,
        amount_paise: int,
        request_id: str | None = None,
        verification_code: str | None = None,
        note: str | None = None,
        idem_key: str | None = None,
    ) -> dict:
        from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

        rider = await self._get_rider(rider_id)
        prof = await self.ensure_rider_profile(rider_id)
        if prof.get("duty_status") != "on_duty":
            raise ValidationError(
                "Go On Duty before collecting cash dues.",
                details={"duty_status": prof.get("duty_status")},
            )
        vendor_id = str(rider.get("assigned_vendor_id") or "").strip()
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})
        return await DuesCollectionService(self._conn).collect_dues_cash(
            actor_id=rider_id,
            actor_role="rider",
            vendor_id=vendor_id,
            customer_id=customer_id,
            amount_paise=amount_paise,
            request_id=request_id,
            verification_code=verification_code,
            note=note,
            idem_key=idem_key,
        )

    async def sync_batch(self, rider_id: str, items: list[dict]) -> dict:
        """Offline outbox flush for riders. Validates on-duty status and stop
        ownership (vendor + unassigned-or-self rider), then executes PoD close
        through `complete_stop` (preserving money caps, dues settlement, and
        idempotency parity) or delegates triple commits to `VendorService.sync_batch`."""
        from app.db import WRITE_LOCK

        rider = await self._get_rider(rider_id)
        prof = await self.ensure_rider_profile(rider_id)
        if prof.get("duty_status") != "on_duty":
            raise ValidationError(
                "Rider must be on duty to sync deliveries.",
                details={"duty_status": prof.get("duty_status")},
            )
        vendor_id = str(rider.get("assigned_vendor_id") or "").strip()
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})

        applied: list[str] = []
        replayed: list[str] = []
        rejected: list[dict] = []

        stop_ids = list({
            str(it.get("stop_id") or "").strip()
            for it in items
            if str(it.get("stop_id") or "").strip()
        })
        stop_map: dict[str, dict] = {}
        if stop_ids:
            ph = ",".join("?" for _ in stop_ids)
            rows = (
                await self._conn.execute(
                    f"SELECT s.id, r.vendor_id, s.rider_id FROM stops s JOIN routes r ON s.route_id = r.id WHERE s.id IN ({ph})",  # noqa: S608
                    tuple(stop_ids),
                )
            ).fetchall()
            stop_map = {str(r["id"]): dict(r) for r in rows}

        for it in items:
            sid = str(it.get("stop_id") or "").strip()
            row = stop_map.get(sid)
            if (
                row is None
                or row["vendor_id"] != vendor_id
                or (row["rider_id"] is not None and row["rider_id"] != rider_id)
            ):
                rejected.append({
                    "stop_id": sid,
                    "code": "NOT_FOUND",
                    "message": "Stop not found.",
                })
                continue
            try:
                if it.get("pod") is True:
                    cash_amt = int(it.get("cash") or 0) or int(it.get("cash_amount") or 0)
                    raw_pod: dict[str, Any] = {
                        "delivery_otp": str(it.get("delivery_otp") or "").strip(),
                        "empties_count": int(it.get("empties_count") or 0),
                        "cash": cash_amt,
                        "unpaid_today": bool(it.get("unpaid_today", False)),
                        "fulls_given": it.get("fulls_given"),
                        "damaged_empties": int(it.get("damaged_empties") or 0),
                        "caps_missing": int(it.get("caps_missing") or 0),
                        "empty_condition": it.get("empty_condition"),
                        "seal_ok": it.get("seal_ok"),
                        "lat": it.get("lat"),
                        "lng": it.get("lng"),
                        "idempotency_key": str(it.get("idempotency_key") or "").strip() or None,
                    }
                    pod_payload = {k: v for k, v in raw_pod.items() if v is not None}
                    out = await self.complete_stop(rider_id, sid, pod_payload)
                    (replayed if out.get("replay") else applied).append(sid)
                else:
                    if row["rider_id"] is None:
                        with WRITE_LOCK:
                            await self._conn.execute(
                                "UPDATE stops SET rider_id = ? WHERE id = ?",
                                (rider_id, sid),
                            )
                            self._conn.commit()
                    sub = await self._vendor_svc.sync_batch(vendor_id, [it])
                    applied.extend(sub.get("applied") or [])
                    replayed.extend(sub.get("replayed") or [])
                    rejected.extend(sub.get("rejected") or [])
            except AppError as e:
                rejected.append({
                    "stop_id": sid,
                    "code": e.code,
                    "message": e.message,
                })
        return {"applied": applied, "replayed": replayed, "rejected": rejected}
