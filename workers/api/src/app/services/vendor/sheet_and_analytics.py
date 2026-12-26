"""Vendor subscription upsert, Excel-style daily sheet, counter/guest sales, and analytics."""

from __future__ import annotations

import datetime as _dt
import json
import uuid

from app.core.db_utils import table_cols, write_audit
from app.core.errors import NotFoundError, ValidationError
from app.core.time_utils import ist_today_iso, utc_now_iso
from app.db import WRITE_LOCK
from app.db_schema import (
    ledger_columns,
    order_columns,
    stop_columns,
    subscription_columns,
    user_columns,
    vendor_counter_sales_columns,
    vendor_day_rollup_columns,
)
from app.services.vendor._common import (
    QtyExceedsOrderError,
    assert_fulls_within_expected,
    daily_jar_limit_for,
    resolved_stop_fulls,
)
from app.services.vendor.rollup import bump_vendor_rollup


def _norm_sku(raw: str | None) -> str:
    s = (raw or "container_20l").strip().lower()
    if s in ("refill", "refill_20l"):
        raise ValidationError("Only 20L Water Container is supported.", {"sku": raw})
    return "container_20l"


def _sku_short(sku_norm: str) -> str:
    return "container"


def _stop_cash_upi(triple_raw: object) -> tuple[int, int]:
    try:
        t = json.loads(triple_raw) if isinstance(triple_raw, str) and triple_raw else (
            triple_raw if isinstance(triple_raw, dict) else {}
        )
    except (ValueError, TypeError):
        return 0, 0
    pod = t.get("pod") if isinstance(t.get("pod"), dict) else {}
    cash = int(pod.get("cash") or t.get("cash") or 0)
    upi = int(pod.get("upi") or t.get("upi") or 0)
    return max(0, cash), max(0, upi)


class VendorSheetAnalyticsMixin:
    async def upsert_customer_subscription(
        self, vendor_id: str, customer_id: str, payload: dict,
    ) -> dict:
        """Create, update, pause, resume, or cancel a customer's recurring jar plan."""
        u_cols = await user_columns(self._conn)
        has_origin = "created_by_vendor_id" in u_cols
        orig_sel = ", created_by_vendor_id" if has_origin else ""
        cust = (await self._conn.execute(
            f"SELECT id, role, assigned_vendor_id{orig_sel} FROM users WHERE id = ?",  # noqa: S608
            (customer_id,),
        )).fetchone()
        if cust is None or str(cust["role"]) != "user":
            raise NotFoundError("Customer not found.", {"customer_id": customer_id})
        assigned = str(cust["assigned_vendor_id"] or "")
        created_by = str(cust["created_by_vendor_id"] or "") if has_origin else ""
        if assigned != vendor_id and created_by != vendor_id:
            raise NotFoundError("Customer not found.", {"customer_id": customer_id})

        raw_status = str(payload.get("status") or "active").strip().lower()
        if raw_status not in ("active", "paused", "canceled", "cancelled"):
            raise ValidationError("Invalid subscription status.", {"status": raw_status})
        is_cancel = raw_status in ("canceled", "cancelled")
        db_status = "active" if raw_status == "active" else "paused"

        from app.repositories.jar_limit_repo import JarLimitRepo  # noqa: PLC0415

        is_office, daily_limit = await JarLimitRepo(self._conn).get_office_and_limit(customer_id)
        eff_max = min(100, max(1, daily_limit)) if is_office else 20
        qty = int(payload.get("qty") or 1)
        if qty < 1 or qty > eff_max:
            raise ValidationError(f"Subscription qty must be between 1 and {eff_max}.", {"qty": qty, "max": eff_max})

        schedule_type = str(payload.get("schedule_type") or "daily").strip().lower()
        if schedule_type not in ("daily", "alternate"):
            raise ValidationError("schedule_type must be daily or alternate.", {"schedule_type": schedule_type})

        sku_mix = _sku_short(_norm_sku(payload.get("sku_mix")))
        billing_cycle = str(payload.get("billing_cycle") or "monthly").strip().lower()
        if billing_cycle not in ("daily", "weekly", "15_days", "monthly"):
            raise ValidationError("Invalid billing_cycle.", {"billing_cycle": billing_cycle})

        billing_mode = str(payload.get("billing_mode") or "monthly_postpaid").strip().lower()
        if billing_mode not in ("per_delivery", "monthly_prepaid", "monthly_postpaid"):
            raise ValidationError("Invalid billing_mode.", {"billing_mode": billing_mode})

        paid_days = int(payload.get("paid_days") or 0)
        if paid_days < 0 or paid_days > 365:
            raise ValidationError("paid_days must be between 0 and 365.", {"paid_days": paid_days})

        today_iso = ist_today_iso()
        now = utc_now_iso()
        sub_cols = await subscription_columns(self._conn)

        ca_filter = " AND canceled_at IS NULL" if "canceled_at" in sub_cols else ""
        bs_filter = " AND COALESCE(billing_status, 'active') != 'canceled'" if "billing_status" in sub_cols else ""
        existing = (await self._conn.execute(
            "SELECT id, address_id, paid_through_date, paid_days_count"
            f" FROM subscriptions WHERE user_id = ?{ca_filter}{bs_filter} ORDER BY rowid DESC LIMIT 1",  # noqa: S608
            (customer_id,),
        )).fetchone()
        if existing is None and is_cancel:
            raise NotFoundError("No active subscription to cancel.", {"customer_id": customer_id})

        paid_through: str | None = (
            str(existing["paid_through_date"])
            if existing is not None and "paid_through_date" in sub_cols and existing["paid_through_date"]
            else None
        )
        if paid_days > 0:
            paid_through = (
                _dt.date.fromisoformat(today_iso) + _dt.timedelta(days=paid_days - 1)
            ).isoformat()

        with WRITE_LOCK:
            try:
                if existing is not None:
                    sub_id = str(existing["id"])
                    sets = [
                        "qty = ?",
                        "sku_mix = ?",
                        "schedule_type = ?",
                        "status = ?",
                    ]
                    params: list[object] = [qty, sku_mix, schedule_type, db_status]
                    if "billing_mode" in sub_cols:
                        sets.append("billing_mode = ?")
                        params.append(billing_mode)
                    if "billing_cycle" in sub_cols:
                        sets.append("billing_cycle = ?")
                        params.append(billing_cycle)
                    if "billing_status" in sub_cols:
                        sets.append("billing_status = ?")
                        params.append("canceled" if is_cancel else "active")
                    if "canceled_at" in sub_cols:
                        sets.append("canceled_at = ?")
                        params.append(now if is_cancel else None)
                    if "paid_through_date" in sub_cols and paid_days > 0:
                        sets.append("paid_through_date = ?")
                        params.append(paid_through)
                    if "paid_days_count" in sub_cols and paid_days > 0:
                        sets.append("paid_days_count = ?")
                        params.append(paid_days)
                    params.append(sub_id)
                    await self._conn.execute(
                        f"UPDATE subscriptions SET {', '.join(sets)} WHERE id = ?",  # noqa: S608
                        tuple(params),
                    )
                else:
                    arow = (await self._conn.execute(
                        "SELECT id FROM addresses WHERE user_id = ? ORDER BY rowid DESC LIMIT 1",
                        (customer_id,),
                    )).fetchone()
                    if arow is not None:
                        addr_id = str(arow["id"])
                    else:
                        addr_id = uuid.uuid4().hex
                        addr_cols = await table_cols(self._conn, "addresses")
                        if "pincode" in addr_cols and "formatted" in addr_cols:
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

                    sub_id = uuid.uuid4().hex
                    nxt = (_dt.date.fromisoformat(today_iso) + _dt.timedelta(days=1)).isoformat()
                    created_col = ", created_at" if "created_at" in sub_cols else ""
                    created_val = ", ?" if "created_at" in sub_cols else ""
                    created_arg = (now,) if "created_at" in sub_cols else ()
                    if "billing_cycle" in sub_cols and "paid_through_date" in sub_cols:
                        await self._conn.execute(
                            f"INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window,"  # noqa: S608
                            f" next_run, schedule_type, recurrence, payment_method, billing_mode,"
                            f" billing_status, credit_balance_paise, status, billing_cycle,"
                            f" paid_through_date, paid_days_count{created_col})"
                            f" VALUES (?, ?, ?, ?, ?, '', ?, ?, '', 'cod', ?, 'active', 0, ?, ?, ?, ?{created_val})",
                            (
                                sub_id, customer_id, addr_id, qty, sku_mix, nxt, schedule_type,
                                billing_mode, db_status, billing_cycle, paid_through, paid_days, *created_arg,
                            ),
                        )
                    else:
                        await self._conn.execute(
                            f"INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window,"  # noqa: S608
                            f" next_run, schedule_type, recurrence, payment_method, billing_mode, status{created_col})"
                            f" VALUES (?, ?, ?, ?, ?, '', ?, ?, '', 'cod', ?, ?{created_val})",
                            (sub_id, customer_id, addr_id, qty, sku_mix, nxt, schedule_type, billing_mode, db_status, *created_arg),
                        )

                await write_audit(
                    self._conn,
                    actor=vendor_id,
                    actor_role="vendor",
                    action="vendor.customer.subscription.upsert",
                    entity="subscriptions",
                    entity_id=sub_id,
                    after=f"status={raw_status},qty={qty},schedule={schedule_type},sku={sku_mix},cycle={billing_cycle}",
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

        return {
            "subscription_id": sub_id,
            "customer_id": customer_id,
            "status": "canceled" if is_cancel else db_status,
            "qty": qty,
            "schedule_type": schedule_type,
            "sku_mix": sku_mix,
            "billing_cycle": billing_cycle,
            "billing_mode": billing_mode,
            "paid_through_date": paid_through,
        }

    async def _record_counter_sale_tx(
        self,
        *,
        vendor_id: str,
        actor_id: str,
        actor_role: str,
        sale_date: str,
        payload: dict,
        rates_cache: dict[str, tuple[int, int]],
        ledger_cache: dict[str, tuple[int, int]],
    ) -> tuple[dict, int]:
        """Insert one guest/extra order/extra jars ledger row inside an open WRITE_LOCK tx."""
        from app.api.deps import get_settings  # noqa: PLC0415

        vcs_cols = await vendor_counter_sales_columns(self._conn)
        if not vcs_cols:
            raise ValidationError("Counter sales table is not initialized.", {})

        idem = (str(payload.get("idempotency_key") or "").strip()) or None
        if idem:
            prev = (await self._conn.execute(
                "SELECT id, sale_kind, customer_id, customer_label, sku, qty, empties_returned,"
                " unit_paise, total_paise, payment_mode, cash_paise, upi_paise, udhaar_paise,"
                " recorded_by_role, note, created_at FROM vendor_counter_sales WHERE idempotency_key = ?",
                (idem,),
            )).fetchone()
            if prev is not None:
                return dict(prev), 0

        sale_kind = str(payload.get("sale_kind") or "guest_order").strip().lower()
        if sale_kind not in ("guest_order", "extra_order", "extra_jars"):
            raise ValidationError("Invalid sale_kind.", {"sale_kind": sale_kind})

        cust_id = (str(payload.get("customer_id") or "").strip()) or None
        if cust_id is None and sale_kind != "guest_order":
            raise ValidationError("customer_id is required for extra_order/extra_jars.", {})
        if cust_id is not None and cust_id not in ledger_cache:
            raise NotFoundError("Customer not found.", {"customer_id": cust_id})

        cust_label = str(payload.get("customer_label") or "").strip()[:100]
        if cust_id is not None and not cust_label:
            cust_label = str(payload.get("_customer_name") or "Customer")[:100]

        sku = _norm_sku(payload.get("sku"))
        qty = int(payload.get("qty") or 0)
        if qty < 1 or qty > 100:
            raise ValidationError("qty must be between 1 and 100.", {"qty": qty})
        empties = max(0, min(100, int(payload.get("empties_returned") or 0)))

        from app.repositories.customer_rate_repo import (  # noqa: PLC0415
            default_vendor_pricing,
            resolve_customer_pricing,
        )

        _, def_sell, legacy_margin = await default_vendor_pricing(self._conn)
        if cust_id:
            resolved_c = await resolve_customer_pricing(self._conn, cust_id)
            default_unit = int(resolved_c["sell_paise"])
        elif cust_id and cust_id in rates_cache:
            default_unit = int(rates_cache[cust_id][1])
        else:
            default_unit = int(def_sell + legacy_margin)
        raw_unit = payload.get("unit_paise")
        unit_paise = int(raw_unit) if raw_unit is not None else default_unit
        if unit_paise < 2000 or unit_paise > 10000:
            raise ValidationError("Unit rate must be ₹20–₹100.", {"unit_paise": unit_paise})

        payment_mode = str(payload.get("payment_mode") or "cash").strip().lower()
        if payment_mode not in ("cash", "upi", "udhaar"):
            raise ValidationError("payment_mode must be cash, upi, or udhaar.", {"payment_mode": payment_mode})
        if cust_id is None and payment_mode == "udhaar" and len(cust_label) < 2:
            raise ValidationError("Guest name/note (min 2 chars) is required for guest credit.", {})

        total_paise = qty * unit_paise
        _cached = ledger_cache.get(cust_id, (0, 0, 0)) if cust_id else (0, 0, 0)
        cur_held, cur_dues = int(_cached[0]), int(_cached[1])
        cur_adv = int(_cached[2]) if len(_cached) > 2 else 0

        raw_collected = payload.get("collected_paise")
        if payment_mode == "udhaar":
            collected = 0
        else:
            collected = int(raw_collected) if raw_collected is not None else total_paise
        if collected < 0:
            raise ValidationError("collected_paise cannot be negative.", {})
        if actor_role == "rider":
            if collected > 999900:
                raise ValidationError(
                    "Cash collected cannot exceed ₹9,999.",
                    {"collected_paise": collected, "max_cash_paise": 999900},
                )
            max_rider_collected = min(999900, total_paise + cur_dues + 50000)
            if cust_id is not None and collected > max_rider_collected:
                raise ValidationError(
                    f"Cash collected cannot exceed ₹{max_rider_collected // 100} (sale + dues + max ₹500 advance).",
                    {"collected_paise": collected, "max_allowed_paise": max_rider_collected},
                )
        # COD derive (046): excess over sale+dues becomes advance credit
        # (customer sales only; guests must pay the exact sale total).
        if cust_id is None and payment_mode in ("cash", "upi") and collected != total_paise:
            collected = total_paise

        cash_paise = collected if payment_mode == "cash" else 0
        upi_paise = collected if payment_mode == "upi" else 0
        # Net credit after stored advance covers the shortfall (046).
        _shortfall = max(0, total_paise - collected)
        _adv_used = min(cur_adv, _shortfall) if cust_id else 0
        _shortfall -= _adv_used
        udhaar_paise = _shortfall

        sale_id = uuid.uuid4().hex
        now = utc_now_iso()
        note = str(payload.get("note") or "").strip()[:300]

        await self._conn.execute(
            "INSERT INTO vendor_counter_sales("
            " id, vendor_id, recorded_by_user_id, recorded_by_role, sale_date, sale_kind,"
            " customer_id, customer_label, sku, qty, empties_returned, unit_paise, total_paise,"
            " payment_mode, cash_paise, upi_paise, udhaar_paise, note, idempotency_key, created_at"
            ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                sale_id, vendor_id, actor_id, actor_role, sale_date, sale_kind,
                cust_id, cust_label, sku, qty, empties, unit_paise, total_paise,
                payment_mode, cash_paise, upi_paise, udhaar_paise, note, idem, now,
            ),
        )
        await bump_vendor_rollup(
            self._conn, vendor_id, sale_date,
            cash_paise=cash_paise,
            upi_paise=upi_paise,
            udhaar_paise=udhaar_paise,
            rider_cash_paise=cash_paise if actor_role == "rider" else 0,
            vendor_cash_paise=0 if actor_role == "rider" else cash_paise,
            counter_cash_paise=cash_paise,
            counter_upi_paise=upi_paise,
            counter_jars=qty,
            guest_jars=qty if sale_kind == "guest_order" else 0,
            extra_jars=0 if sale_kind == "guest_order" else qty,
        )

        if cust_id is not None:
            d_held = max(-cur_held, qty - empties)
            _excess = max(0, collected - total_paise)
            _dues_pay = min(cur_dues, _excess)
            _excess -= _dues_pay
            d_dues = _shortfall - _dues_pay
            d_advance = _excess - _adv_used
            if d_held != 0 or d_dues != 0 or d_advance != 0:
                for sql, params in self.ledger.build_event_stmts(
                    cust_id,
                    d_held=d_held,
                    d_dues=d_dues,
                    d_advance=d_advance,
                    ref=f"counter_sale:{sale_id}",
                    actor=actor_id,
                    reason=f"{actor_role} {sale_kind}",
                ):
                    await self._conn.execute(sql, params)
            ledger_cache[cust_id] = (
                max(0, cur_held + d_held),
                max(0, cur_dues + d_dues),
                max(0, cur_adv + d_advance),
            )

        return {
            "id": sale_id,
            "sale_kind": sale_kind,
            "customer_id": cust_id,
            "customer_label": cust_label,
            "sku": sku,
            "qty": qty,
            "empties_returned": empties,
            "unit_paise": unit_paise,
            "total_paise": total_paise,
            "payment_mode": payment_mode,
            "cash_paise": cash_paise,
            "upi_paise": upi_paise,
            "udhaar_paise": udhaar_paise,
            "recorded_by_role": actor_role,
            "note": note,
            "created_at": now,
        }, cash_paise

    async def record_counter_sale(
        self, vendor_id: str, payload: dict, *, actor_id: str, actor_role: str = "vendor",
    ) -> dict:
        """Single counter/guest/extra jar entry wrapper with lock and in_hand sync."""
        from app.services.dispatch_service import ensure_profile  # noqa: PLC0415

        sale_date = str(payload.get("sale_date") or ist_today_iso()).strip()
        cust_id = (str(payload.get("customer_id") or "").strip()) or None
        rates_cache: dict[str, tuple[int, int]] = {}
        ledger_cache: dict[str, tuple[int, int]] = {}
        if cust_id is not None:
            u_cols = await user_columns(self._conn)
            off_sel = ", is_offline_customer" if "is_offline_customer" in u_cols else ""
            pw_sel = ", password_hash" if "password_hash" in u_cols else ""
            urow = (await self._conn.execute(
                f"SELECT id, name, assigned_vendor_id{off_sel}{pw_sel} FROM users WHERE id = ? AND role = 'user'",  # noqa: S608
                (cust_id,),
            )).fetchone()
            if urow is None or str(urow["assigned_vendor_id"] or "") != vendor_id:
                raise NotFoundError("Customer not found.", {"customer_id": cust_id})
            if "is_offline_customer" in u_cols:
                is_offline = bool(int(urow["is_offline_customer"] or 0))
            elif "password_hash" in u_cols:
                is_offline = not bool(str(urow["password_hash"] or "").strip())
            else:
                is_offline = False
            if actor_role == "rider" and not is_offline:
                raise ValidationError(
                    "App customer requires OTP verification. Use Quick Order + OTP handover.",
                    {"code": "APP_CUSTOMER_OTP_REQUIRED", "customer_id": cust_id},
                )
            payload = {**payload, "_customer_name": urow["name"] or "Customer"}
            rrow = (await self._conn.execute(
                "SELECT refill_paise, container_paise FROM vendor_customer_rates"
                " WHERE vendor_id = ? AND customer_id = ?",
                (vendor_id, cust_id),
            )).fetchone()
            if rrow is not None:
                rates_cache[cust_id] = (int(rrow["refill_paise"]), int(rrow["container_paise"]))
            led = await self.ledger.get(cust_id)
            ledger_cache[cust_id] = (
                max(0, int(led.get("held") or 0)),
                max(0, int(led.get("dues") or 0)),
                max(0, int(led.get("advance_paise") or 0)),
            )

        with WRITE_LOCK:
            try:
                entry, cash_added = await self._record_counter_sale_tx(
                    vendor_id=vendor_id,
                    actor_id=actor_id,
                    actor_role=actor_role,
                    sale_date=sale_date,
                    payload=payload,
                    rates_cache=rates_cache,
                    ledger_cache=ledger_cache,
                )
                if cash_added > 0:
                    await ensure_profile(self._conn, vendor_id)
                    await self._conn.execute(
                        "UPDATE vendor_profile SET in_hand = in_hand + ? WHERE user_id = ?",
                        (cash_added, vendor_id),
                    )
                await write_audit(
                    self._conn,
                    actor=actor_id,
                    actor_role=actor_role,
                    action=f"{actor_role}.counter_sale",
                    entity="vendor_counter_sales",
                    entity_id=entry["id"],
                    after=f"kind={entry['sale_kind']},qty={entry['qty']},cash={entry['cash_paise']},upi={entry['upi_paise']}",
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        return entry

    async def get_daily_sheet(self, vendor_id: str, date: str | None = None) -> dict:
        """Spreadsheet-ready customer rows, counter/guest sales, and custody totals for one day."""
        from app.repositories.customer_rate_repo import default_vendor_pricing  # noqa: PLC0415

        day = (date or ist_today_iso()).strip()
        directory = await self.today_customers(vendor_id, day)
        customers = directory["customers"]
        _, def_sell, legacy_margin = await default_vendor_pricing(self._conn)

        vcs_cols = await vendor_counter_sales_columns(self._conn)
        stop_cols = await stop_columns(self._conn)
        rid_sel = ", s.rider_id" if "rider_id" in stop_cols else ", NULL AS rider_id"

        batch_stmts: list[tuple[str, tuple]] = [
            (
                f"SELECT s.customer_id, s.fulls_exp, s.empties_exp, s.status, s.triple{rid_sel}"  # noqa: S608
                " FROM stops s JOIN routes r ON r.id = s.route_id"
                " WHERE r.vendor_id = ? AND r.date = ? AND s.status = 'done'",
                (vendor_id, day),
            ),
            (
                "SELECT in_hand FROM vendor_profile WHERE user_id = ?",
                (vendor_id,),
            ),
        ]
        if vcs_cols:
            batch_stmts.append((
                "SELECT id, sale_kind, customer_id, customer_label, sku, qty, empties_returned,"
                " unit_paise, total_paise, payment_mode, cash_paise, upi_paise, udhaar_paise,"
                " recorded_by_role, note, created_at"
                " FROM vendor_counter_sales WHERE vendor_id = ? AND sale_date = ?"
                " ORDER BY created_at DESC",
                (vendor_id, day),
            ))

        res = await self._conn.batch(batch_stmts)
        done_by_cid: dict[str, dict[str, int]] = {}
        route_cash = route_upi = route_rider_cash = route_vendor_cash = route_jars = route_empties = 0
        for sr in res[0].fetchall():
            cid = str(sr["customer_id"] or "")
            c_val, u_val = _stop_cash_upi(sr["triple"])
            try:
                t = json.loads(sr["triple"]) if sr["triple"] else {}
            except (ValueError, TypeError):
                t = {}
            pod = t.get("pod") if isinstance(t.get("pod"), dict) else {}
            fulls = resolved_stop_fulls(pod, t, sr["fulls_exp"])
            empties = int(pod.get("empties_count") or t.get("empties_back") or 0)
            route_jars += fulls
            route_empties += empties
            route_cash += c_val
            route_upi += u_val
            if sr["rider_id"]:
                route_rider_cash += c_val
            else:
                route_vendor_cash += c_val
            if cid:
                agg = done_by_cid.setdefault(cid, {"jars": 0, "empties": 0, "cash": 0, "upi": 0})
                agg["jars"] += fulls
                agg["empties"] += empties
                agg["cash"] += c_val
                agg["upi"] += u_val

        prof_row = res[1].fetchone()
        in_hand = int(prof_row["in_hand"]) if prof_row and prof_row["in_hand"] is not None else 0

        counter_sales: list[dict] = []
        extra_by_cid: dict[str, dict[str, int]] = {}
        guest_jars = extra_jars = counter_cash = counter_upi = counter_udhaar = counter_empties = 0
        counter_rider_cash = counter_vendor_cash = 0
        if len(res) > 2:
            for row in res[2].fetchall():
                item = dict(row)
                counter_sales.append(item)
                q = int(item["qty"] or 0)
                emp = int(item["empties_returned"] or 0)
                cp = int(item["cash_paise"] or 0)
                up = int(item["upi_paise"] or 0)
                dp = int(item["udhaar_paise"] or 0)
                counter_cash += cp
                counter_upi += up
                counter_udhaar += dp
                counter_empties += emp
                if item["recorded_by_role"] == "rider":
                    counter_rider_cash += cp
                else:
                    counter_vendor_cash += cp
                if item["sale_kind"] == "guest_order":
                    guest_jars += q
                else:
                    extra_jars += q
                cid = item.get("customer_id")
                if cid:
                    cagg = extra_by_cid.setdefault(
                        str(cid), {"jars": 0, "empties": 0, "cash": 0, "upi": 0, "dues": 0},
                    )
                    cagg["jars"] += q
                    cagg["empties"] += emp
                    cagg["cash"] += cp
                    cagg["upi"] += up
                    cagg["dues"] += dp

        rows = []
        for c in customers:
            cid = str(c["customer_id"])
            dc = done_by_cid.get(cid, {})
            ec = extra_by_cid.get(cid, {})
            rows.append({
                "customer_id": cid,
                "name": c["customer_name"],
                "phone": c.get("customer_phone"),
                "created_via": c.get("created_via", "app"),
                "is_vendor_created": bool(c.get("is_vendor_created")),
                "is_offline_customer": bool(c.get("is_offline_customer")),
                "subscription_status": c.get("subscription_status"),
                "subscription_qty": c.get("subscription_qty", 1),
                "subscription_sku_mix": "container",
                "billing_cycle": c.get("billing_cycle", "monthly"),
                "paid_days_remaining": c.get("paid_days_remaining", 0),
                "container_paise": c.get("container_paise", def_sell + legacy_margin),
                "held": c.get("held", 0),
                "dues_paise": c.get("dues", 0),
                "today_delivered_jars": dc.get("jars", 0),
                "today_extra_jars": ec.get("jars", 0),
                "today_empties": dc.get("empties", 0) + ec.get("empties", 0),
                "today_cash_paise": dc.get("cash", 0) + ec.get("cash", 0),
                "today_upi_paise": dc.get("upi", 0) + ec.get("upi", 0),
                "today_udhaar_paise": ec.get("dues", 0),
            })

        return {
            "date": day,
            "rows": rows,
            "counter_sales": counter_sales,
            "totals": {
                "total_jars": route_jars + guest_jars + extra_jars,
                "route_jars": route_jars,
                "guest_jars": guest_jars,
                "extra_jars": extra_jars,
                "empties_returned": route_empties + counter_empties,
                "cash_paise": route_cash + counter_cash,
                "vendor_cash_paise": route_vendor_cash + counter_vendor_cash,
                "rider_cash_paise": route_rider_cash + counter_rider_cash,
                "upi_paise": route_upi + counter_upi,
                "udhaar_paise": counter_udhaar,
                "in_hand_paise": in_hand,
            },
        }

    async def commit_daily_sheet(
        self, vendor_id: str, payload: dict, *, actor_id: str | None = None, actor_role: str = "vendor",
    ) -> dict:
        """Atomic multi-row daily Excel sheet commit for customer deliveries + guest/extra orders."""
        from app.services.dispatch_service import ensure_profile  # noqa: PLC0415

        today_iso = ist_today_iso()
        day = (str(payload.get("date") or today_iso)).strip()
        try:
            day_d = _dt.date.fromisoformat(day)
            today_d = _dt.date.fromisoformat(today_iso)
        except ValueError as exc:
            raise ValidationError("Invalid date format (expected YYYY-MM-DD).", {"date": day}) from exc
        if day_d > today_d or (today_d - day_d).days > 7:
            raise ValidationError("Daily sheet date must be today or within the last 7 days.", {"date": day})

        customer_entries = list(payload.get("customer_entries") or [])
        guest_entries = list(payload.get("guest_entries") or [])
        if not customer_entries and not guest_entries:
            raise ValidationError("At least one customer or guest row is required.", {})
        if len(customer_entries) + len(guest_entries) > 200:
            raise ValidationError("Maximum 200 rows per daily sheet save.", {})

        actor = actor_id or vendor_id
        cids: list[str] = []
        for entry in customer_entries:
            cid = str(entry.get("customer_id") or "").strip()
            if not cid:
                raise ValidationError("customer_id is required on customer_entries.", {})
            cids.append(cid)
        for g in guest_entries:
            gcid = (str(g.get("customer_id") or "").strip()) or None
            if gcid:
                cids.append(gcid)
        uniq_cids = list(dict.fromkeys(cids))

        from app.core.errors import ConflictError  # noqa: PLC0415
        from app.repositories.customer_rate_repo import vendor_pricing  # noqa: PLC0415

        _, vendor_sell = await vendor_pricing(self._conn, vendor_id)
        names_cache: dict[str, str] = {}
        offline_cache: dict[str, bool] = {}
        rates_cache: dict[str, tuple[int, int]] = {}
        ledger_cache: dict[str, tuple[int, int, int]] = {}
        pending_stop_cache: dict[str, dict] = {}
        paid_through_cache: dict[str, str] = {}
        u_cols = await user_columns(self._conn)
        off_sel = ", is_offline_customer" if "is_offline_customer" in u_cols else ""
        pw_sel = ", password_hash" if "password_hash" in u_cols else ""
        led_cols = await ledger_columns(self._conn)
        adv_sel = ", advance_paise" if "advance_paise" in led_cols else ", 0 AS advance_paise"
        sub_cols_pt = await subscription_columns(self._conn)
        pt_sel = "paid_through_date" if "paid_through_date" in sub_cols_pt else "NULL AS paid_through_date"
        if uniq_cids:
            ph = ",".join("?" for _ in uniq_cids)
            res = await self._conn.batch([
                (
                    f"SELECT id, name, assigned_vendor_id{off_sel}{pw_sel} FROM users WHERE id IN ({ph}) AND role = 'user'",  # noqa: S608
                    tuple(uniq_cids),
                ),
                (
                    f"SELECT customer_id, refill_paise, container_paise FROM vendor_customer_rates"  # noqa: S608
                    f" WHERE vendor_id = ? AND customer_id IN ({ph})",
                    (vendor_id, *uniq_cids),
                ),
                (
                    f"SELECT customer_id, held, dues{adv_sel} FROM ledger WHERE customer_id IN ({ph})",  # noqa: S608
                    tuple(uniq_cids),
                ),
                (
                    f"SELECT s.id, s.customer_id, s.order_id, s.fulls_exp,"
                    f" o.items AS order_items, o.state AS order_state"  # noqa: S608
                    f" FROM stops s JOIN routes r ON r.id = s.route_id"
                    f" LEFT JOIN orders o ON o.id = s.order_id"
                    f" WHERE r.vendor_id = ? AND r.date = ? AND s.status = 'pending'"
                    f" AND s.customer_id IN ({ph}) ORDER BY s.seq ASC",
                    (vendor_id, day, *uniq_cids),
                ),
                (
                    f"SELECT user_id, {pt_sel} FROM subscriptions"
                    f" WHERE user_id IN ({ph}) AND status = 'active'"
                    + (" AND canceled_at IS NULL" if "canceled_at" in sub_cols_pt else "")
                    + " ORDER BY rowid DESC",  # noqa: S608
                    tuple(uniq_cids),
                ),
            ])
            for ur in res[0].fetchall():
                if str(ur["assigned_vendor_id"] or "") == vendor_id:
                    uid_s = str(ur["id"])
                    names_cache[uid_s] = str(ur["name"] or "Customer")
                    if "is_offline_customer" in u_cols:
                        offline_cache[uid_s] = bool(int(ur["is_offline_customer"] or 0))
                    elif "password_hash" in u_cols:
                        offline_cache[uid_s] = not bool(str(ur["password_hash"] or "").strip())
                    else:
                        offline_cache[uid_s] = False
            for cid in uniq_cids:
                if cid not in names_cache:
                    raise NotFoundError("Customer not found or not assigned to vendor.", {"customer_id": cid})
            for rr in res[1].fetchall():
                rates_cache[str(rr["customer_id"])] = (int(rr["refill_paise"]), int(rr["container_paise"]))
            for lr in res[2].fetchall():
                ledger_cache[str(lr["customer_id"])] = (
                    max(0, int(lr["held"] or 0)),
                    max(0, int(lr["dues"] or 0)),
                    max(0, int(lr["advance_paise"] or 0)),
                )
            for sr in res[3].fetchall():
                scid = str(sr["customer_id"])
                pending_stop_cache.setdefault(scid, {
                    "id": str(sr["id"]),
                    "order_id": sr["order_id"],
                    "customer_id": sr["customer_id"],
                    "fulls_exp": sr["fulls_exp"],
                    "order_items": sr["order_items"],
                    "order_state": sr["order_state"],
                })
            for pr in res[4].fetchall():
                _pt = pr["paid_through_date"]
                if _pt:
                    paid_through_cache.setdefault(str(pr["user_id"]), str(_pt))
            for cid in uniq_cids:
                ledger_cache.setdefault(cid, (0, 0, 0))
            # Resolve rates via single source of truth (vendor-entered custom rate
            # vs Shodasha-acquired vendor sell price).
            from app.repositories.customer_rate_repo import resolve_customer_pricing  # noqa: PLC0415

            for _cid in uniq_cids:
                _res_p = await resolve_customer_pricing(self._conn, _cid)
                _sell = int(_res_p["sell_paise"])
                rates_cache[_cid] = (_sell, _sell)

        from app.api.deps import get_settings  # noqa: PLC0415

        settings = get_settings()
        now = utc_now_iso()
        stop_cols = await stop_columns(self._conn)
        total_cash_added = 0
        saved_stops = 0
        saved_sales = 0

        with WRITE_LOCK:
            try:
                rrow = (await self._conn.execute(
                    "SELECT id FROM routes WHERE vendor_id = ? AND date = ? LIMIT 1",
                    (vendor_id, day),
                )).fetchone()
                route_id: str | None = str(rrow["id"]) if rrow is not None else None

                for entry in customer_entries:
                    cid = str(entry["customer_id"]).strip()
                    deliv_qty = max(0, int(entry.get("delivery_qty") or 0))
                    extra_qty = max(0, int(entry.get("extra_qty") or 0))
                    empties = max(0, int(entry.get("empties_returned") or 0))
                    pmode = str(entry.get("payment_mode") or "cash").strip().lower()
                    if pmode not in ("cash", "upi", "udhaar", "advance"):
                        raise ValidationError("Invalid payment_mode on customer row.", {"payment_mode": pmode})
                    sku_norm = _norm_sku(entry.get("sku"))
                    unit_rate = (
                        rates_cache[cid][1]
                        if cid in rates_cache
                        else (vendor_sell if 'vendor_sell' in locals() else settings.rate_container_paise)
                    )
                    collected = max(0, int(entry.get("collected_paise") or 0))
                    dues_col = max(0, int(entry.get("dues_collected_paise") or 0))

                    # Regular daily delivery / empties / dues settlement row
                    if deliv_qty > 0 or empties > 0 or dues_col > 0:
                        cur_held, cur_dues, cur_adv = ledger_cache[cid]
                        # Legacy advance tagging (old apps) and legacy
                        # paid-through coverage both waive today's charge;
                        # new apps send cash/upi only and the backend derives.
                        _pt_cov = paid_through_cache.get(cid)
                        charge = 0 if (pmode == "advance" or (_pt_cov and day <= _pt_cov)) else deliv_qty * unit_rate
                        effective_collect = (collected + dues_col) if pmode in ("cash", "upi") else dues_col
                        # COD derive (046): excess over charge+dues becomes
                        # advance credit instead of a rejection.
                        _shortfall = max(0, charge - effective_collect)
                        _excess = max(0, effective_collect - charge)
                        _dues_pay = min(cur_dues, _excess)
                        _excess -= _dues_pay
                        _adv_used = min(cur_adv, _shortfall)
                        _shortfall -= _adv_used
                        d_advance_row = _excess - _adv_used
                        d_dues_row = _shortfall - _dues_pay
                        cash_p = (collected + dues_col) if pmode == "cash" else (dues_col if pmode == "advance" else 0)
                        upi_p = (collected + dues_col) if pmode == "upi" else 0

                        pending_stop = pending_stop_cache.pop(cid, None)
                        if pending_stop and pending_stop.get("order_id") and not offline_cache.get(cid, False):
                            raise ConflictError(
                                f"{names_cache[cid]} uses the User App and has a pending order today — complete it with their delivery OTP in Today's Route.",
                                {"code": "APP_CUSTOMER_PENDING_STOP", "customer_id": cid, "stop_id": pending_stop["id"]},
                            )

                        if deliv_qty > 0:
                            if pending_stop is not None:
                                await assert_fulls_within_expected(
                                    self._conn, pending_stop, deliv_qty)
                            else:
                                _lim = await daily_jar_limit_for(self._conn, cid)
                                if deliv_qty > _lim:
                                    raise QtyExceedsOrderError(
                                        message=f"Cannot deliver {deliv_qty} jars against a daily allowance of {_lim}.",
                                        details={"expected": _lim, "fulls_given": deliv_qty,
                                                 "customer_id": cid},
                                    )
                        triple_data = {
                            "fulls_given": deliv_qty,
                            "empties_back": empties,
                            "cash": cash_p,
                            "upi": upi_p,
                            "unpaid_today": deliv_qty > 0 and pmode == "udhaar",
                            "pod": {
                                "empties_count": empties,
                                "cash": cash_p,
                                "upi": upi_p,
                                "completed_at": now,
                                "completed_by": actor,
                            },
                        }
                        if pending_stop is not None:
                            stop_id = str(pending_stop["id"])
                            clear_otp = ", pod_otp = NULL, pod_attempts = 0" if "pod_otp" in stop_cols else ""
                            await self._conn.execute(
                                f"UPDATE stops SET status = 'done', triple = ?, synced_at = ?{clear_otp} WHERE id = ?",  # noqa: S608
                                (json.dumps(triple_data), now, stop_id),
                            )
                            p_oid = pending_stop.get("order_id")
                            p_ostate = str(pending_stop.get("order_state") or "")
                            if p_oid and p_ostate in ("assigned", "dispatched"):
                                from app.core.ids import new_uuid7  # noqa: PLC0415
                                await self._conn.execute(
                                    "UPDATE orders SET state = 'delivered' WHERE id = ?",
                                    (p_oid,),
                                )
                                await self._conn.execute(
                                    "INSERT INTO order_events(id, order_id, from_state, to_state, actor_id, actor_role, reason, created_at)"
                                    " VALUES (?, ?, ?, 'delivered', ?, ?, ?, ?)",
                                    (new_uuid7(), p_oid, p_ostate, actor, actor_role, "settled via daily sheet", now),
                                )
                        else:
                            if route_id is None:
                                route_id = uuid.uuid4().hex
                                await self._conn.execute(
                                    "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES (?, ?, ?, '', 'active')",
                                    (route_id, day, vendor_id),
                                )
                            stop_id = uuid.uuid4().hex
                            if "failure_reason" in stop_cols:
                                await self._conn.execute(
                                    "INSERT INTO stops(id, route_id, customer_id, seq, fulls_exp, empties_exp,"
                                    " status, triple, version, synced_at, failure_reason)"
                                    " VALUES (?, ?, ?, 99, ?, ?, 'done', ?, 1, ?, '')",
                                    (stop_id, route_id, cid, deliv_qty, empties, json.dumps(triple_data), now),
                                )
                            else:
                                await self._conn.execute(
                                    "INSERT INTO stops(id, route_id, customer_id, seq, fulls_exp, empties_exp,"
                                    " status, triple, version, synced_at)"
                                    " VALUES (?, ?, ?, 99, ?, ?, 'done', ?, 1, ?)",
                                    (stop_id, route_id, cid, deliv_qty, empties, json.dumps(triple_data), now),
                                )

                        d_held = max(-cur_held, deliv_qty - empties)
                        d_dues = d_dues_row
                        d_advance = d_advance_row
                        if d_held != 0 or d_dues != 0 or d_advance != 0:
                            for sql, params in self.ledger.build_event_stmts(
                                cid,
                                d_held=d_held,
                                d_dues=d_dues,
                                d_advance=d_advance,
                                ref=f"sheet_stop:{stop_id}",
                                actor=actor,
                                reason="daily excel sheet delivery",
                            ):
                                await self._conn.execute(sql, params)
                        ledger_cache[cid] = (
                            max(0, cur_held + d_held),
                            max(0, cur_dues + d_dues),
                            max(0, cur_adv + d_advance),
                        )
                        await bump_vendor_rollup(
                            self._conn, vendor_id, day,
                            stops=1,
                            jars=deliv_qty,
                            app_jars=deliv_qty,
                            app_collected_paise=cash_p + upi_p,
                            cash_paise=cash_p,
                            upi_paise=upi_p,
                            rider_cash_paise=cash_p if actor_role == "rider" else 0,
                            vendor_cash_paise=0 if actor_role == "rider" else cash_p,
                        )
                        total_cash_added += cash_p
                        saved_stops += 1

                    # Customer extra jars on same row
                    if extra_qty > 0:
                        extra_pmode = "cash" if pmode == "advance" else pmode
                        _, cash_ex = await self._record_counter_sale_tx(
                            vendor_id=vendor_id,
                            actor_id=actor,
                            actor_role=actor_role,
                            sale_date=day,
                            payload={
                                "sale_kind": "extra_jars",
                                "customer_id": cid,
                                "_customer_name": names_cache[cid],
                                "sku": sku_norm,
                                "qty": extra_qty,
                                "empties_returned": 0 if deliv_qty > 0 else empties,
                                "payment_mode": extra_pmode,
                                "collected_paise": None if deliv_qty > 0 else collected,
                                "note": str(entry.get("note") or "")[:300],
                            },
                            rates_cache=rates_cache,
                            ledger_cache=ledger_cache,
                        )
                        total_cash_added += cash_ex
                        saved_sales += 1

                for g in guest_entries:
                    gcid = (str(g.get("customer_id") or "").strip()) or None
                    g_payload = dict(g)
                    if gcid:
                        g_payload["_customer_name"] = names_cache[gcid]
                    _, cash_g = await self._record_counter_sale_tx(
                        vendor_id=vendor_id,
                        actor_id=actor,
                        actor_role=actor_role,
                        sale_date=day,
                        payload=g_payload,
                        rates_cache=rates_cache,
                        ledger_cache=ledger_cache,
                    )
                    total_cash_added += cash_g
                    saved_sales += 1

                if total_cash_added > 0:
                    await ensure_profile(self._conn, vendor_id)
                    await self._conn.execute(
                        "UPDATE vendor_profile SET in_hand = in_hand + ? WHERE user_id = ?",
                        (total_cash_added, vendor_id),
                    )
                await write_audit(
                    self._conn,
                    actor=actor,
                    actor_role=actor_role,
                    action="vendor.daily_sheet.commit",
                    entity="vendor_counter_sales",
                    entity_id=day,
                    after=f"stops={saved_stops},sales={saved_sales},cash={total_cash_added}",
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

        sheet = await self.get_daily_sheet(vendor_id, day)
        sheet["saved_stops"] = saved_stops
        sheet["saved_sales"] = saved_sales
        return sheet

    async def analytics_dashboard(self, vendor_id: str, days: int = 7) -> dict:
        """Query-budgeted real D1 analytics for earnings trends, customer mix, and money collected.

        ADR-293: served from vendor_day_rollup (one indexed row/day) with a
        version-guarded, jittered-TTL isolate cache; falls back to the legacy
        live stops/counter aggregation when the rollup table is absent.
        """
        from app.core import memo  # noqa: PLC0415

        win = days if days in (7, 14, 30) else 7
        today_iso = ist_today_iso()
        today_d = _dt.date.fromisoformat(today_iso)
        cur_start_d = today_d - _dt.timedelta(days=win - 1)
        prev_start_d = today_d - _dt.timedelta(days=2 * win - 1)
        cur_start = cur_start_d.isoformat()
        prev_start = prev_start_d.isoformat()

        cache_key = f"vendor-analytics:{vendor_id}:{win}"
        cache_ver = memo.version(cache_key)
        cached = memo.get(cache_key)
        if isinstance(cached, tuple) and cached[0] == cache_ver:
            return cached[1]

        stop_cols = await stop_columns(self._conn)
        o_cols = await order_columns(self._conn)
        u_cols = await user_columns(self._conn)
        vcs_cols = await vendor_counter_sales_columns(self._conn)
        rollup_cols = await vendor_day_rollup_columns(self._conn)
        has_rollup = bool(rollup_cols)
        rid_sel = ", s.rider_id" if "rider_id" in stop_cols else ", NULL AS rider_id"
        arch_filter = " AND COALESCE(is_archived, 0) = 0" if "is_archived" in u_cols else ""
        origin_expr = "COALESCE(created_via, 'app')" if "created_via" in u_cols else "'app'"
        margin_sel = ", COALESCE(o.platform_margin_paise, 0) AS platform_margin_paise" if "platform_margin_paise" in o_cols else ", 0 AS platform_margin_paise"
        buy_sel = ", COALESCE(o.vendor_buy_paise, 0) AS vendor_buy_paise" if "vendor_buy_paise" in o_cols else ", 0 AS vendor_buy_paise"
        stop_u_join = " LEFT JOIN users u ON u.id = s.customer_id" if "created_via" in u_cols else ""
        stop_orig_sel = ", COALESCE(u.created_via, 'app') AS customer_origin" if "created_via" in u_cols else ", 'app' AS customer_origin"

        first_stmt: tuple[str, tuple] = (
            (
                "SELECT day AS d, jars, sub_jars, app_jars, sub_collected_paise,"
                " app_collected_paise, cash_paise, upi_paise, udhaar_paise,"
                " rider_cash_paise, vendor_cash_paise, counter_cash_paise,"
                " counter_upi_paise, counter_jars, guest_jars, extra_jars"
                " FROM vendor_day_rollup"
                " WHERE vendor_id = ? AND day >= ? AND day <= ? ORDER BY day",
                (vendor_id, prev_start, today_iso),
            )
            if has_rollup else
            (
                f"SELECT COALESCE(r.date, substr(o.window_start, 1, 10)) AS d,"  # noqa: S608
                f" s.fulls_exp, s.triple{rid_sel}, o.idempotency_key"
                " FROM stops s JOIN routes r ON r.id = s.route_id"
                " LEFT JOIN orders o ON o.id = s.order_id"
                " WHERE r.vendor_id = ? AND r.date >= ? AND r.date <= ? AND s.status = 'done'",
                (vendor_id, prev_start, today_iso),
            )
        )
        stmts: list[tuple[str, tuple]] = [
            first_stmt,
            (
                f"SELECT {origin_expr} AS origin, COUNT(*) AS total_count,"  # noqa: S608
                " SUM(CASE WHEN substr(created_at, 1, 10) >= ? THEN 1 ELSE 0 END) AS new_cur,"
                " SUM(CASE WHEN substr(created_at, 1, 10) >= ? AND substr(created_at, 1, 10) < ? THEN 1 ELSE 0 END) AS new_prev"
                f" FROM users WHERE assigned_vendor_id = ? AND role = 'user' AND suspended = 0{arch_filter}"
                f" GROUP BY {origin_expr}",
                (cur_start, prev_start, cur_start, vendor_id),
            ),
            (
                "SELECT COUNT(*) AS active_subs FROM subscriptions s"
                " JOIN users u ON u.id = s.user_id"
                " WHERE u.assigned_vendor_id = ? AND u.role = 'user' AND s.status = 'active'",
                (vendor_id,),
            ),
            (
                "SELECT COALESCE(SUM(l.dues), 0) AS total_dues, COALESCE(SUM(l.held), 0) AS total_held"
                " FROM ledger l JOIN users u ON u.id = l.customer_id"
                " WHERE u.assigned_vendor_id = ? AND u.role = 'user'",
                (vendor_id,),
            ),
            (
                "SELECT in_hand, per_stop_fee FROM vendor_profile WHERE user_id = ?",
                (vendor_id,),
            ),
        ]
        split_idx: int | None = None
        split_vcs_idx: int | None = None
        if vcs_cols and not has_rollup:
            stmts.append((
                "SELECT sale_date, sale_kind, recorded_by_role,"
                " COALESCE(SUM(qty), 0) AS jars,"
                " COALESCE(SUM(cash_paise), 0) AS cash_p,"
                " COALESCE(SUM(upi_paise), 0) AS upi_p,"
                " COALESCE(SUM(udhaar_paise), 0) AS udhaar_p"
                " FROM vendor_counter_sales"
                " WHERE vendor_id = ? AND sale_date >= ? AND sale_date <= ?"
                " GROUP BY sale_date, sale_kind, recorded_by_role",
                (vendor_id, prev_start, today_iso),
            ))

        split_idx = len(stmts)
        stmts.append((
            f"SELECT COALESCE(r.date, substr(o.window_start, 1, 10)) AS d,"  # noqa: S608
            f" s.fulls_exp, s.triple, COALESCE(o.total, 0) AS order_total{margin_sel}{buy_sel}{stop_orig_sel}"
            " FROM stops s JOIN routes r ON r.id = s.route_id"
            " LEFT JOIN orders o ON o.id = s.order_id"
            f"{stop_u_join}"
            " WHERE r.vendor_id = ? AND r.date >= ? AND r.date <= ? AND s.status = 'done'",
            (vendor_id, cur_start, today_iso),
        ))
        if vcs_cols:
            split_vcs_idx = len(stmts)
            vcs_u_join = " LEFT JOIN users u ON u.id = vcs.customer_id" if "created_via" in u_cols else ""
            vcs_orig = "COALESCE(u.created_via, 'vendor')" if "created_via" in u_cols else "'vendor'"
            stmts.append((
                f"SELECT vcs.sale_date AS d, {vcs_orig} AS customer_origin,"  # noqa: S608
                " COALESCE(SUM(vcs.qty), 0) AS jars,"
                " COALESCE(SUM(vcs.cash_paise + vcs.upi_paise), 0) AS collected_p"
                f" FROM vendor_counter_sales vcs{vcs_u_join}"
                " WHERE vcs.vendor_id = ? AND vcs.sale_date >= ? AND vcs.sale_date <= ?"
                f" GROUP BY vcs.sale_date, {vcs_orig}",
                (vendor_id, cur_start, today_iso),
            ))

        res = await self._conn.batch(stmts)

        # Build zero-filled daily buckets for current window
        series_map: dict[str, dict] = {}
        for offset in range(win):
            d_obj = cur_start_d + _dt.timedelta(days=offset)
            d_iso = d_obj.isoformat()
            series_map[d_iso] = {
                "date": d_iso,
                "label": d_obj.strftime("%d %b"),
                "cash_paise": 0,
                "upi_paise": 0,
                "udhaar_paise": 0,
                "total_collected_paise": 0,
                "jars": 0,
                "guest_jars": 0,
                "extra_jars": 0,
                "shodasha_jars": 0,
                "vendor_own_jars": 0,
                "shodasha_collected_paise": 0,
                "vendor_own_collected_paise": 0,
                "vendor_shodasha_share_paise": 0,
                "shodasha_margin_paise": 0,
                "vendor_net_paise": 0,
            }

        cur_cash = cur_vendor_cash = cur_rider_cash = cur_upi = cur_udhaar = 0
        prev_collected = 0
        cur_jars = guest_jars = extra_jars = sub_jars = app_jars = 0
        sub_collected = app_collected = counter_collected = 0

        if has_rollup:
            for rr in res[0].fetchall():
                d_iso = str(rr["d"] or "")[:10]
                r_cash = int(rr["cash_paise"] or 0)
                r_upi = int(rr["upi_paise"] or 0)
                if d_iso >= cur_start and d_iso <= today_iso:
                    cur_cash += r_cash
                    cur_upi += r_upi
                    cur_udhaar += int(rr["udhaar_paise"] or 0)
                    cur_vendor_cash += int(rr["vendor_cash_paise"] or 0)
                    cur_rider_cash += int(rr["rider_cash_paise"] or 0)
                    cur_jars += int(rr["jars"] or 0) + int(rr["counter_jars"] or 0)
                    guest_jars += int(rr["guest_jars"] or 0)
                    extra_jars += int(rr["extra_jars"] or 0)
                    sub_jars += int(rr["sub_jars"] or 0)
                    app_jars += int(rr["app_jars"] or 0)
                    sub_collected += int(rr["sub_collected_paise"] or 0)
                    app_collected += int(rr["app_collected_paise"] or 0)
                    counter_collected += int(rr["counter_cash_paise"] or 0) + int(rr["counter_upi_paise"] or 0)
                    if d_iso in series_map:
                        bucket = series_map[d_iso]
                        bucket["cash_paise"] += r_cash
                        bucket["upi_paise"] += r_upi
                        bucket["udhaar_paise"] += int(rr["udhaar_paise"] or 0)
                        bucket["total_collected_paise"] += r_cash + r_upi
                        bucket["jars"] += int(rr["jars"] or 0) + int(rr["counter_jars"] or 0)
                        bucket["guest_jars"] += int(rr["guest_jars"] or 0)
                        bucket["extra_jars"] += int(rr["extra_jars"] or 0)
                elif d_iso >= prev_start and d_iso < cur_start:
                    prev_collected += r_cash + r_upi

        for sr in ([] if has_rollup else res[0].fetchall()):
            d_iso = str(sr["d"] or "")[:10]
            c_val, u_val = _stop_cash_upi(sr["triple"])
            try:
                t = json.loads(sr["triple"]) if sr["triple"] else {}
            except (ValueError, TypeError):
                t = {}
            jars = resolved_stop_fulls(t.get("pod") if isinstance(t.get("pod"), dict) else None, t, sr["fulls_exp"])
            idem = str(sr["idempotency_key"] or "")
            is_sub = idem.startswith("sub:") or ":sub:" in idem
            if d_iso >= cur_start and d_iso <= today_iso:
                cur_cash += c_val
                cur_upi += u_val
                if sr["rider_id"]:
                    cur_rider_cash += c_val
                else:
                    cur_vendor_cash += c_val
                cur_jars += jars
                if is_sub:
                    sub_jars += jars
                    sub_collected += c_val + u_val
                else:
                    app_jars += jars
                    app_collected += c_val + u_val
                if d_iso in series_map:
                    bucket = series_map[d_iso]
                    bucket["cash_paise"] += c_val
                    bucket["upi_paise"] += u_val
                    bucket["total_collected_paise"] += c_val + u_val
                    bucket["jars"] += jars
            elif d_iso >= prev_start and d_iso < cur_start:
                prev_collected += c_val + u_val

        if len(res) > 5 and not has_rollup:
            for cr in res[5].fetchall():
                d_iso = str(cr["sale_date"] or "")[:10]
                cp = int(cr["cash_p"] or 0)
                up = int(cr["upi_p"] or 0)
                dp = int(cr["udhaar_p"] or 0)
                jars = int(cr["jars"] or 0)
                kind = str(cr["sale_kind"] or "")
                role = str(cr["recorded_by_role"] or "vendor")
                if d_iso >= cur_start and d_iso <= today_iso:
                    cur_cash += cp
                    cur_upi += up
                    cur_udhaar += dp
                    if role == "rider":
                        cur_rider_cash += cp
                    else:
                        cur_vendor_cash += cp
                    cur_jars += jars
                    counter_collected += cp + up
                    if kind == "guest_order":
                        guest_jars += jars
                    else:
                        extra_jars += jars
                    if d_iso in series_map:
                        bucket = series_map[d_iso]
                        bucket["cash_paise"] += cp
                        bucket["upi_paise"] += up
                        bucket["udhaar_paise"] += dp
                        bucket["total_collected_paise"] += cp + up
                        bucket["jars"] += jars
                        if kind == "guest_order":
                            bucket["guest_jars"] += jars
                        else:
                            bucket["extra_jars"] += jars
                elif d_iso >= prev_start and d_iso < cur_start:
                    prev_collected += cp + up

        shodasha_jars_tot = vendor_own_jars_tot = 0
        shodasha_coll_tot = vendor_own_coll_tot = 0
        shodasha_share_tot = shodasha_margin_tot = 0
        if split_idx is not None and len(res) > split_idx:
            for sp in res[split_idx].fetchall():
                d_iso = str(sp["d"] or "")[:10]
                c_val, u_val = _stop_cash_upi(sp["triple"])
                try:
                    t = json.loads(sp["triple"]) if sp["triple"] else {}
                except (ValueError, TypeError):
                    t = {}
                jars = resolved_stop_fulls(t.get("pod") if isinstance(t.get("pod"), dict) else None, t, sp["fulls_exp"])
                coll = c_val + u_val
                orig = str(sp["customer_origin"] or "app")
                if orig != "vendor":
                    marg = int(sp["platform_margin_paise"] or 0)
                    buy = int(sp["vendor_buy_paise"] or 0)
                    gross = coll if coll > 0 else int(sp["order_total"] or 0)
                    share = buy if buy > 0 else max(0, gross - marg)
                    shodasha_jars_tot += jars
                    shodasha_coll_tot += coll
                    shodasha_margin_tot += marg
                    shodasha_share_tot += share
                    if d_iso in series_map:
                        b = series_map[d_iso]
                        b["shodasha_jars"] += jars
                        b["shodasha_collected_paise"] += coll
                        b["vendor_shodasha_share_paise"] += share
                        b["shodasha_margin_paise"] += marg
                        b["vendor_net_paise"] += share
                else:
                    vendor_own_jars_tot += jars
                    vendor_own_coll_tot += coll
                    if d_iso in series_map:
                        b = series_map[d_iso]
                        b["vendor_own_jars"] += jars
                        b["vendor_own_collected_paise"] += coll
                        b["vendor_net_paise"] += coll

        if split_vcs_idx is not None and len(res) > split_vcs_idx:
            for vr in res[split_vcs_idx].fetchall():
                d_iso = str(vr["d"] or "")[:10]
                jars = int(vr["jars"] or 0)
                coll = int(vr["collected_p"] or 0)
                orig = str(vr["customer_origin"] or "vendor")
                if orig != "vendor":
                    shodasha_jars_tot += jars
                    shodasha_coll_tot += coll
                    shodasha_share_tot += coll
                    if d_iso in series_map:
                        b = series_map[d_iso]
                        b["shodasha_jars"] += jars
                        b["shodasha_collected_paise"] += coll
                        b["vendor_shodasha_share_paise"] += coll
                        b["vendor_net_paise"] += coll
                else:
                    vendor_own_jars_tot += jars
                    vendor_own_coll_tot += coll
                    if d_iso in series_map:
                        b = series_map[d_iso]
                        b["vendor_own_jars"] += jars
                        b["vendor_own_collected_paise"] += coll
                        b["vendor_net_paise"] += coll

        vendor_customers = app_customers = new_vendor_cur = new_app_cur = new_prev = 0
        for ur in res[1].fetchall():
            origin = str(ur["origin"] or "app")
            tot = int(ur["total_count"] or 0)
            nc = int(ur["new_cur"] or 0)
            np = int(ur["new_prev"] or 0)
            new_prev += np
            if origin == "vendor":
                vendor_customers += tot
                new_vendor_cur += nc
            else:
                app_customers += tot
                new_app_cur += nc

        sub_row = res[2].fetchone()
        active_subs = int(sub_row["active_subs"] or 0) if sub_row is not None else 0
        led_row = res[3].fetchone()
        total_dues = max(0, int(led_row["total_dues"] or 0)) if led_row is not None else 0
        total_held = max(0, int(led_row["total_held"] or 0)) if led_row is not None else 0
        prof_row = res[4].fetchone()
        in_hand = int(prof_row["in_hand"] or 0) if prof_row is not None else 0

        total_collected = cur_cash + cur_upi
        delta_pct = (
            round(((total_collected - prev_collected) / prev_collected) * 100.0, 1)
            if prev_collected > 0
            else (100.0 if total_collected > 0 else 0.0)
        )

        result = {
            "window_days": win,
            "start_date": cur_start,
            "end_date": today_iso,
            "summary": {
                "total_collected_paise": total_collected,
                "prev_collected_paise": prev_collected,
                "collected_delta_pct": delta_pct,
                "cash_collected_paise": cur_cash,
                "vendor_cash_paise": cur_vendor_cash,
                "rider_cash_paise": cur_rider_cash,
                "upi_collected_paise": cur_upi,
                "udhaar_added_paise": cur_udhaar,
                "in_hand_paise": in_hand,
                "outstanding_dues_paise": total_dues,
                "jars_held": total_held,
                "total_jars": cur_jars,
                "guest_jars": guest_jars,
                "extra_jars": extra_jars,
                "subscription_jars": sub_jars,
                "app_jars": app_jars,
                "shodasha_jars": shodasha_jars_tot,
                "vendor_own_jars": vendor_own_jars_tot,
                "shodasha_collected_paise": shodasha_coll_tot,
                "vendor_own_collected_paise": vendor_own_coll_tot,
                "vendor_shodasha_share_paise": shodasha_share_tot,
                "shodasha_margin_paise": shodasha_margin_tot,
                "vendor_net_earnings_paise": shodasha_share_tot + vendor_own_coll_tot,
            },
            "customers": {
                "total": vendor_customers + app_customers,
                "vendor_created": vendor_customers,
                "shodasha_app": app_customers,
                "active_subscriptions": active_subs,
                "new_in_window": new_vendor_cur + new_app_cur,
                "new_prev_window": new_prev,
                "new_vendor_in_window": new_vendor_cur,
                "new_app_in_window": new_app_cur,
            },
            "collection_mix": {
                "counter_and_guest_paise": counter_collected,
                "subscription_paise": sub_collected,
                "app_order_paise": app_collected,
            },
            "daily_series": list(series_map.values()),
        }
        # Last-write-wins fill: only cache if no write invalidated mid-compute.
        if memo.version(cache_key) == cache_ver:
            memo.set_jittered(cache_key, (cache_ver, result), 30)
        return result
