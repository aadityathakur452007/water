from __future__ import annotations

import datetime as _dt
import hashlib
import json
import secrets
import uuid

from app.core.errors import ConflictError, NotFoundError, ValidationError
from app.db import WRITE_LOCK
from app.services.vendor._common import (
    RIDER_CODE_TTL_DAYS,
    QtyExceedsOrderError,
    _decode_cursor,
    _encode_cursor,
    _ensure_stop_cancel_cols,
    _now,
    _today,
    assert_fulls_within_expected,
    daily_jar_limit_for,
    resolved_stop_fulls,
)

class VendorFleetMixin:
    async def earnings(self, vendor_id: str, shift: str | None = None) -> dict:
        from app.db_schema import (  # noqa: PLC0415
            order_columns,
            stop_columns,
            user_columns,
            vendor_counter_sales_columns,
        )

        day = shift or _today()
        stop_cols = await stop_columns(self._conn)
        o_cols = await order_columns(self._conn)
        u_cols = await user_columns(self._conn)
        vcs_cols = await vendor_counter_sales_columns(self._conn)
        rid_sel = ", s.rider_id" if "rider_id" in stop_cols else ", NULL AS rider_id"
        margin_sel = ", COALESCE(o.platform_margin_paise, 0) AS platform_margin_paise" if "platform_margin_paise" in o_cols else ", 0 AS platform_margin_paise"
        buy_sel = ", COALESCE(o.vendor_buy_paise, 0) AS vendor_buy_paise" if "vendor_buy_paise" in o_cols else ", 0 AS vendor_buy_paise"
        orig_sel = ", COALESCE(u.created_via, 'app') AS customer_origin" if "created_via" in u_cols else ", 'app' AS customer_origin"
        u_join = " LEFT JOIN users u ON u.id = s.customer_id" if "created_via" in u_cols else ""
        stmts: list[tuple[str, tuple]] = [
            (
                f"SELECT s.triple, s.fulls_exp, COALESCE(o.total, 0) AS order_total{rid_sel}{margin_sel}{buy_sel}{orig_sel} FROM stops s"  # noqa: S608
                " JOIN routes r ON r.id = s.route_id"
                " LEFT JOIN orders o ON o.id = s.order_id"
                f"{u_join}"
                " WHERE r.vendor_id = ? AND (r.date = ? OR substr(o.window_start, 1, 10) = ?)"
                " AND s.status = 'done'",
                (vendor_id, day, day),
            ),
            (
                "SELECT in_hand, per_stop_fee FROM vendor_profile WHERE user_id = ?",
                (vendor_id,),
            ),
        ]
        if vcs_cols:
            vcs_orig = ", COALESCE(u.created_via, 'vendor') AS customer_origin" if "created_via" in u_cols else ", 'vendor' AS customer_origin"
            vcs_u_join = " LEFT JOIN users u ON u.id = vcs.customer_id" if "created_via" in u_cols else ""
            stmts.append((
                f"SELECT vcs.recorded_by_role, COALESCE(SUM(vcs.cash_paise), 0) AS cash_p,"  # noqa: S608
                " COALESCE(SUM(vcs.upi_paise), 0) AS upi_p,"
                " COALESCE(SUM(vcs.udhaar_paise), 0) AS udhaar_p,"
                " COALESCE(SUM(vcs.qty), 0) AS jars_qty,"
                f" COUNT(*) AS cnt{vcs_orig}"
                f" FROM vendor_counter_sales vcs{vcs_u_join} WHERE vcs.vendor_id = ? AND vcs.sale_date = ?"
                f" GROUP BY vcs.recorded_by_role{', COALESCE(u.created_via, \'vendor\')' if 'created_via' in u_cols else ''}",
                (vendor_id, day),
            ))
        res_batch = await self._conn.batch(stmts)
        res_stops, res_prof = res_batch[0], res_batch[1]
        rows = res_stops.fetchall()
        cash = upi = rider_cash = vendor_cash = held_cash = held_upi = flagged = done = 0
        shodasha_jars = vendor_own_jars = 0
        shodasha_share = shodasha_margin = vendor_own_paise = 0
        for r in rows:
            try:
                t = json.loads(r["triple"]) if r["triple"] else {}
            except (ValueError, TypeError):
                t = {}
            done += 1
            pod_obj = t.get("pod") if isinstance(t.get("pod"), dict) else {}
            c = int(pod_obj.get("cash") or t.get("cash") or 0)
            u = int(t.get("upi") or 0)
            jars = resolved_stop_fulls(pod_obj, t, r["fulls_exp"])
            cash += c
            upi += u
            if r["rider_id"]:
                rider_cash += c
            else:
                vendor_cash += c
            if pod_obj.get("gps", {}).get("flagged"):
                flagged += 1
                held_cash += c
                held_upi += u

            origin = str(r["customer_origin"] or "app")
            if origin != "vendor":
                shodasha_jars += jars
                marg = int(r["platform_margin_paise"] or 0)
                buy = int(r["vendor_buy_paise"] or 0)
                gross = c + u if (c + u) > 0 else int(r["order_total"] or 0)
                shodasha_margin += marg
                shodasha_share += buy if buy > 0 else max(0, gross - marg)
            else:
                vendor_own_jars += jars
                vendor_own_paise += c + u

        counter_cash = counter_upi = counter_udhaar = counter_jars = counter_count = 0
        if len(res_batch) > 2:
            for cr in res_batch[2].fetchall():
                cc = int(cr["cash_p"] or 0)
                cu = int(cr["upi_p"] or 0)
                jq = int(cr["jars_qty"] or 0)
                counter_cash += cc
                counter_upi += cu
                counter_udhaar += int(cr["udhaar_p"] or 0)
                counter_jars += jq
                counter_count += int(cr["cnt"] or 0)
                cash += cc
                upi += cu
                if cr["recorded_by_role"] == "rider":
                    rider_cash += cc
                else:
                    vendor_cash += cc
                if str(cr["customer_origin"] or "vendor") != "vendor":
                    shodasha_jars += jq
                    shodasha_share += cc + cu
                else:
                    vendor_own_jars += jq
                    vendor_own_paise += cc + cu

        prof_row = res_prof.fetchone()
        in_hand = int(prof_row["in_hand"]) if prof_row and prof_row["in_hand"] is not None else 0
        per_stop_fee = int(prof_row["per_stop_fee"]) if prof_row and prof_row["per_stop_fee"] is not None else 0
        earned_payout = done * per_stop_fee
        vendor_net_today = shodasha_share + vendor_own_paise + earned_payout

        return {
            "shift": day,
            "stops_done": done,
            "cash_total": cash,
            "rider_cash_today": rider_cash,
            "vendor_cash_today": vendor_cash,
            "upi_total": upi,
            "counter_cash_today": counter_cash,
            "counter_upi_today": counter_upi,
            "counter_udhaar_today": counter_udhaar,
            "counter_jars_today": counter_jars,
            "counter_count_today": counter_count,
            "in_hand": in_hand,
            "per_stop_fee": per_stop_fee,
            "earned_payout": earned_payout,
            "vendor_net_today_paise": vendor_net_today,
            "shodasha_margin_today_paise": shodasha_margin,
            "shodasha_share_today_paise": shodasha_share,
            "vendor_own_today_paise": vendor_own_paise,
            "shodasha_jars_today": shodasha_jars,
            "vendor_own_jars_today": vendor_own_jars,
            "flagged_stops": flagged,
            "flagged_hold": held_cash + held_upi,  # §11: accrues, held out of payouts till cleared
            "note": "GPS-flagged stops accrue but are held out of payouts until admin clears the flag.",
        }

    # -- payouts (027 RBAC: READ-ONLY own payouts + custody) --------------------

    async def payouts_for_vendor(self, vendor_id: str, limit: int = 200,
                               cursor: str | None = None) -> dict:
        """Own payouts + in_hand custody. Owner-scoped by construction
        (``payouts WHERE vendor_id=?``); approve stays admin-only.
        Phase 8 §8.2: 200-cap + created_at|id cursor (same shape as orders)."""
        limit = max(1, min(int(limit), 200))
        args: list[object] = [vendor_id]
        cursor_sql = ""
        decoded = _decode_cursor(cursor or "")
        if decoded is not None:
            cursor_sql = " AND (created_at < ? OR (created_at = ? AND id < ?))"
            args += [decoded[0], decoded[0], decoded[1]]
        rows = (await self._conn.execute(
            "SELECT id, period, stops_done, gross_fee, deductions, net, status,"
            f" approved_by, created_at FROM payouts WHERE vendor_id = ?{cursor_sql}"  # noqa: S608
            " ORDER BY created_at DESC, id DESC LIMIT ?",
            (*args, limit + 1),
        )).fetchall()
        page = rows[:limit]
        next_cursor = _encode_cursor(page[-1]["created_at"], page[-1]["id"]) if len(rows) > limit else None
        try:
            prof = (await self._conn.execute(
                "SELECT in_hand FROM vendor_profile WHERE user_id = ?", (vendor_id,))).fetchone()
            in_hand = int(prof["in_hand"]) if prof is not None else 0
        except Exception:
            in_hand = 0  # pre-007 DBs: honest 0, never 500
        return {
            "payouts": [dict(r) for r in page],
            "in_hand": in_hand,
            "next_cursor": next_cursor,
            "note": "Payouts are approved by the agency; this view is read-only.",
        }

    # -- profile + slots (011_port: server vendor profile, Slice 1) --------------

    async def profile_get(self, vendor_id: str) -> dict:
        from app.repositories.customer_rate_repo import vendor_pricing_detail  # noqa: PLC0415
        from app.services.dispatch_service import (  # noqa: PLC0415
            DEFAULT_MAX_JARS_PER_SHIFT,
            DEFAULT_MAX_STOPS_PER_SHIFT,
        )

        buy_p, sell_p, vc_margin_p = await vendor_pricing_detail(self._conn, vendor_id)
        blank = {
            "user_id": vendor_id,
            "name": "",
            "phone": "",
            "address": "",
            "hours": "",
            "updated_at": None,
            "on_duty": False,
            "max_stops_per_shift": DEFAULT_MAX_STOPS_PER_SHIFT,
            "max_jars_per_shift": DEFAULT_MAX_JARS_PER_SHIFT,
            "vendor_buy_paise": buy_p,
            "customer_sell_paise": sell_p,
            "default_container_paise": sell_p,
            "vendor_customer_margin_paise": vc_margin_p or 0,
        }
        cols = {r["name"] for r in (await self._conn.execute(
            "SELECT name FROM pragma_table_info('vendor_profile')")).fetchall()}
        if "user_id" not in cols:
            return dict(blank)
        want = ("user_id", "name", "phone", "address", "hours",
                "updated_at", "on_duty", "max_stops_per_shift", "max_jars_per_shift")
        sel = ", ".join(k for k in want if k in cols)
        row = (await self._conn.execute(
            f"SELECT {sel} FROM vendor_profile WHERE user_id = ?",  # noqa: S608 (allowlisted cols)
            (vendor_id,),
        )).fetchone()
        if row is None:
            return dict(blank)
        out = dict(blank)
        out.update({k: v for k, v in dict(row).items() if v is not None})
        # Phase 5 §5.3: duty truth for the vendor switch (NULL → off).
        out["on_duty"] = bool(out.get("on_duty"))
        raw_stops = out.get("max_stops_per_shift")
        out["max_stops_per_shift"] = int(raw_stops) if raw_stops is not None else DEFAULT_MAX_STOPS_PER_SHIFT
        raw_jars = out.get("max_jars_per_shift")
        max_jars = int(raw_jars) if raw_jars is not None else DEFAULT_MAX_JARS_PER_SHIFT
        # Match dispatch_service.py: elevate legacy default 60 to mindful baseline (250).
        out["max_jars_per_shift"] = DEFAULT_MAX_JARS_PER_SHIFT if max_jars == 60 else max_jars
        return out

    async def profile_save(self, vendor_id: str, patch: dict) -> dict:
        allow = ("name", "phone", "address", "hours")
        fields = {k: str(patch.get(k) or "")[:500] for k in allow if k in patch}
        current = await self.profile_get(vendor_id)
        merged = {**current, **fields, "updated_at": _now()}
        with WRITE_LOCK:
            try:
                await self._conn.execute(
                    "INSERT INTO vendor_profile(user_id, name, phone, address, hours, updated_at)"
                    " VALUES (?, ?, ?, ?, ?, ?)"
                    " ON CONFLICT(user_id) DO UPDATE SET"
                    " name=excluded.name, phone=excluded.phone,"
                    " address=excluded.address, hours=excluded.hours, updated_at=excluded.updated_at",
                    (vendor_id, merged["name"], merged["phone"],
                     merged["address"], merged["hours"], merged["updated_at"]),
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        return await self.profile_get(vendor_id)

    async def slots_get(self, vendor_id: str) -> dict:
        rows = (await self._conn.execute(
            "SELECT slot_key, enabled FROM vendor_slots WHERE user_id = ?",
            (vendor_id,),
        )).fetchall()
        return {"user_id": vendor_id,
                "slots": {r["slot_key"]: bool(r["enabled"]) for r in rows}}

    async def slots_set(self, vendor_id: str, slots: dict) -> dict:
        items = {str(k)[:80]: (1 if v else 0) for k, v in dict(slots).items()}
        if len(items) > 50:
            raise ValidationError(message="Too many slots (max 50).", details={})
        with WRITE_LOCK:
            try:
                for key, enabled in items.items():
                    await self._conn.execute(
                        "INSERT INTO vendor_slots(user_id, slot_key, enabled) VALUES (?, ?, ?)"
                        " ON CONFLICT(user_id, slot_key) DO UPDATE SET enabled=excluded.enabled",
                        (vendor_id, key, enabled),
                    )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        return await self.slots_get(vendor_id)

    # -- customers (011_port: derived from today_route stops — Water-native) -----

    async def today_customers(self, vendor_id: str, date: str | None = None) -> dict:
        from app.db_schema import (  # noqa: PLC0415
            subscription_columns,
            user_columns,
            vendor_customer_rates_columns,
        )
        from app.services import pricing  # noqa: PLC0415

        day = date or _today()
        user_cols = await user_columns(self._conn)
        vcr_cols = await vendor_customer_rates_columns(self._conn)
        has_adm_margin = "admin_margin_paise" in vcr_cols
        adm_sel = ", admin_margin_paise" if has_adm_margin else ", NULL AS admin_margin_paise"
        has_assigned = "assigned_vendor_id" in user_cols
        has_origin = "created_via" in user_cols and "created_by_vendor_id" in user_cols
        u_off_sel = ", u.is_offline_customer" if "is_offline_customer" in user_cols else ""
        u_orig_sel = ", u.created_via, u.created_by_vendor_id" if has_origin else ""
        u_lim_sel = ", u.daily_jar_limit" if "daily_jar_limit" in user_cols else ""
        u_ofc_sel = ", u.is_office" if "is_office" in user_cols else ""

        batch1: list[tuple[str, tuple]] = [
            (
                f"SELECT s.id AS stop_id, s.customer_id, s.seq, s.fulls_exp, s.empties_exp,"
                f" s.status, s.order_id, u.name AS customer_name, u.phone AS customer_phone{u_off_sel}{u_orig_sel}{u_lim_sel}{u_ofc_sel}"
                " FROM stops s JOIN routes r ON r.id = s.route_id"
                " LEFT JOIN users u ON u.id = s.customer_id"
                " WHERE r.vendor_id = ? AND r.date = ? ORDER BY s.seq",
                (vendor_id, day),
            ),
            (
                f"SELECT customer_id, refill_paise, container_paise{adm_sel}"
                " FROM vendor_customer_rates WHERE vendor_id = ?",
                (vendor_id,),
            ),
        ]
        if has_assigned:
            arch_filter = " AND COALESCE(is_archived, 0) = 0" if "is_archived" in user_cols else ""
            pw_sel = ", password_hash" if "password_hash" in user_cols else ""
            off_sel = ", is_offline_customer" if "is_offline_customer" in user_cols else ""
            orig_sel = ", created_via, created_by_vendor_id" if has_origin else ""
            lim_sel = ", daily_jar_limit" if "daily_jar_limit" in user_cols else ""
            ofc_sel = ", is_office" if "is_office" in user_cols else ""
            batch1.append((
                f"SELECT id, name, phone{pw_sel}{off_sel}{orig_sel}{lim_sel}{ofc_sel} FROM users"
                f" WHERE assigned_vendor_id = ? AND role = 'user' AND suspended = 0{arch_filter}"
                " ORDER BY created_at DESC",
                (vendor_id,),
            ))

        try:
            res1 = await self._conn.batch(batch1)
        except Exception:
            # Fallback if vendor_customer_rates doesn't exist yet on minimal pre-035 test DB
            res1 = await self._conn.batch([batch1[0], *batch1[2:]])
            res1.insert(1, None)  # type: ignore[arg-type]

        rows = res1[0].fetchall()
        grouped: dict[str, dict] = {}
        for r in rows:
            cid = r["customer_id"] or ""
            g = grouped.setdefault(cid, {
                "customer_id": cid,
                "customer_name": r["customer_name"] or cid,
                "customer_phone": r["customer_phone"],
                "stops": [], "fulls_exp": 0, "empties_exp": 0, "done": 0,
            })
            if "is_offline_customer" in user_cols:
                g["is_offline_customer"] = bool(int(r["is_offline_customer"] or 0))
            if has_origin:
                cv = str(r["created_via"] or "app")
                g["created_via"] = cv
                g["created_by_vendor_id"] = r["created_by_vendor_id"]
                g["is_vendor_created"] = cv == "vendor"
            if "daily_jar_limit" in user_cols:
                g["daily_jar_limit"] = int(r["daily_jar_limit"] or 10)
            if "is_office" in user_cols:
                g["is_office"] = bool(int(r["is_office"] or 0))
            g["stops"].append({"stop_id": r["stop_id"], "seq": r["seq"],
                               "status": r["status"], "order_id": r["order_id"]})
            g["fulls_exp"] += int(r["fulls_exp"] or 0)
            g["empties_exp"] += int(r["empties_exp"] or 0)
            g["done"] += 1 if r["status"] == "done" else 0

        rates_by_cid: dict[str, tuple[int, int, int | None]] = {}
        if res1[1] is not None:
            for rr in res1[1].fetchall():
                raw_adm = rr.get("admin_margin_paise") if isinstance(rr, dict) else None
                rates_by_cid[str(rr["customer_id"])] = (
                    int(rr["refill_paise"]),
                    int(rr["container_paise"]),
                    int(raw_adm) if raw_adm is not None else None,
                )

        if has_assigned and len(res1) > 2:
            for br in res1[2].fetchall():
                cid = str(br["id"])
                if "is_offline_customer" in user_cols:
                    is_offline = bool(int(br["is_offline_customer"] or 0))
                elif "password_hash" in user_cols:
                    is_offline = not bool((str(br["password_hash"] or "")).strip())
                else:
                    is_offline = False
                entry = grouped.setdefault(cid, {
                    "customer_id": cid,
                    "customer_name": br["name"] or br["phone"] or cid,
                    "customer_phone": br["phone"],
                    "stops": [], "fulls_exp": 0, "empties_exp": 0, "done": 0,
                })
                entry["is_offline_customer"] = is_offline
                if has_origin:
                    cv = str(br["created_via"] or "app")
                    entry["created_via"] = cv
                    entry["created_by_vendor_id"] = br["created_by_vendor_id"]
                    entry["is_vendor_created"] = cv == "vendor"
                if "daily_jar_limit" in user_cols:
                    entry["daily_jar_limit"] = int(br["daily_jar_limit"] or 10)
                if "is_office" in user_cols:
                    entry["is_office"] = bool(int(br["is_office"] or 0))

        cids = [cid for cid in grouped if cid]
        held_by_cid: dict[str, int] = {}
        dues_by_cid: dict[str, int] = {}
        adv_by_cid: dict[str, int] = {}
        sub_by_cid: dict[str, dict] = {}
        addr_by_cid: dict[str, tuple[str, str]] = {}
        if cids:
            ph = ",".join("?" for _ in cids)
            from app.db_schema import ledger_columns  # noqa: PLC0415

            _led_cols = await ledger_columns(self._conn)
            adv_sel = ", advance_paise" if "advance_paise" in _led_cols else ", 0 AS advance_paise"
            sub_cols = await subscription_columns(self._conn)
            bc_sel = "billing_cycle" if "billing_cycle" in sub_cols else "'monthly' AS billing_cycle"
            bm_sel = "billing_mode" if "billing_mode" in sub_cols else "'monthly_postpaid' AS billing_mode"
            ca_sel = "canceled_at" if "canceled_at" in sub_cols else "NULL AS canceled_at"
            pt_sel = "paid_through_date" if "paid_through_date" in sub_cols else "NULL AS paid_through_date"
            pd_sel = "paid_days_count" if "paid_days_count" in sub_cols else "0 AS paid_days_count"
            addr_cols = {
                r["name"] for r in (await self._conn.execute(
                    "SELECT name FROM pragma_table_info('addresses')"
                )).fetchall()
            }
            addr_batch_stmt: tuple[str, tuple] | None = None
            if "user_id" in addr_cols and "formatted" in addr_cols:
                pin_sel = ", COALESCE(pincode, '') AS pincode" if "pincode" in addr_cols else ", '' AS pincode"
                addr_batch_stmt = (
                    f"SELECT user_id, COALESCE(formatted, '') AS formatted{pin_sel}"  # noqa: S608
                    f" FROM addresses WHERE user_id IN ({ph}) ORDER BY rowid ASC",
                    tuple(cids),
                )
            stmts2 = [
                (
                    f"SELECT customer_id, held, dues{adv_sel} FROM ledger WHERE customer_id IN ({ph})",  # noqa: S608
                    tuple(cids),
                ),
                (
                    f"SELECT id, user_id, status, schedule_type, qty, sku_mix, {bm_sel}, {bc_sel}, {ca_sel}, {pt_sel}, {pd_sel}"  # noqa: S608
                    f" FROM subscriptions WHERE user_id IN ({ph})",
                    tuple(cids),
                ),
            ]
            if addr_batch_stmt is not None:
                stmts2.append(addr_batch_stmt)
            res2 = await self._conn.batch(stmts2)
            for lr in res2[0].fetchall():
                lcid = str(lr["customer_id"])
                held_by_cid[lcid] = max(0, int(lr["held"] or 0))
                dues_by_cid[lcid] = max(0, int(lr["dues"] or 0))
                adv_by_cid[lcid] = max(0, int(lr["advance_paise"] or 0))
            for sr in res2[1].fetchall():
                if sr["canceled_at"] is not None:
                    continue
                uid = str(sr["user_id"])
                if uid not in sub_by_cid or sr["status"] == "active":
                    sub_by_cid[uid] = dict(sr)
            if len(res2) > 2:
                for ar in res2[2].fetchall():
                    # ORDER BY rowid ASC so latest address wins per customer.
                    addr_by_cid[str(ar["user_id"])] = (
                        str(ar["formatted"] or "").strip(),
                        str(ar["pincode"] or "").strip(),
                    )

        customers = list(grouped.values())
        import datetime as _dt

        from app.repositories.customer_rate_repo import vendor_pricing_detail  # noqa: PLC0415

        open_pickups_by_cid: dict[str, dict] = {}
        try:
            prows = (await self._conn.execute(
                "SELECT id, customer_id, requested_amount_paise, note, created_at"
                " FROM dues_collection_requests"
                " WHERE vendor_id = ? AND status = 'requested'"
                " ORDER BY created_at DESC",
                (vendor_id,),
            )).fetchall()
            for pr in prows:
                pcid = str(pr["customer_id"])
                open_pickups_by_cid.setdefault(pcid, {
                    "id": str(pr["id"]),
                    "requested_amount_paise": int(pr["requested_amount_paise"] or 0),
                    "note": str(pr["note"] or ""),
                    "created_at": str(pr["created_at"]),
                })
        except Exception:
            pass

        vendor_buy, vendor_sell, vc_margin = await vendor_pricing_detail(self._conn, vendor_id)
        today_d = _dt.date.fromisoformat(day)
        for g in customers:
            cid = g["customer_id"]
            g["held"] = held_by_cid.get(cid, 0)
            g["dues"] = dues_by_cid.get(cid, 0)
            g["advance_paise"] = adv_by_cid.get(cid, 0)
            req = open_pickups_by_cid.get(cid)
            g["pending_dues_pickup"] = req if (req is not None and g["dues"] > 0) else None
            addr_fmt, addr_pin = addr_by_cid.get(cid, ("", ""))
            g["customer_address"] = addr_fmt
            g["customer_pincode"] = addr_pin
            g.setdefault("is_offline_customer", False)
            g.setdefault("created_via", "vendor" if g["is_offline_customer"] else "app")
            g.setdefault("created_by_vendor_id", None)
            g["is_vendor_created"] = g["created_via"] == "vendor"
            g.setdefault("daily_jar_limit", 10)
            g.setdefault("is_office", False)
            custom = rates_by_cid.get(cid)
            container_p = custom[1] if (g["is_vendor_created"] and custom) else vendor_sell
            if g["is_vendor_created"]:
                cust_adm = custom[2] if custom else None
                eff_margin = cust_adm if cust_adm is not None else (vc_margin or 0)
                eff_margin = max(0, min(container_p, eff_margin))
            else:
                eff_margin = max(0, vendor_sell - vendor_buy)
            g["container_paise"] = container_p
            g["admin_margin_paise"] = eff_margin
            g["vendor_share_paise"] = container_p - eff_margin
            g["has_custom_rate"] = g["is_vendor_created"] and custom is not None
            g["is_rate_editable"] = g["is_vendor_created"]
            sub = sub_by_cid.get(cid)
            sub_status = (
                "canceled"
                if (sub and sub.get("canceled_at"))
                else (str(sub.get("status") or "") if sub else None)
            )
            g["subscription_id"] = sub.get("id") if sub else None
            g["subscription_status"] = sub_status
            g["subscription_schedule"] = str((sub.get("schedule_type") if sub else None) or "daily")
            g["subscription_qty"] = max(1, int((sub.get("qty") if sub else None) or 1))
            g["subscription_sku_mix"] = "container"
            g["billing_mode"] = str((sub.get("billing_mode") if sub else None) or "monthly_postpaid")
            g["billing_cycle"] = (sub.get("billing_cycle") or "monthly") if sub else "monthly"
            sub_qty = max(1, int((sub.get("qty") if sub else None) or g.get("fulls_exp") or 1))
            g["daily_rate_paise"] = sub_qty * container_p
            pt = sub.get("paid_through_date") if sub else None
            g["paid_through_date"] = pt
            if pt:
                try:
                    rem = (_dt.date.fromisoformat(str(pt)) - today_d).days + 1
                    g["paid_days_remaining"] = max(0, rem)
                except ValueError:
                    g["paid_days_remaining"] = 0
            else:
                g["paid_days_remaining"] = 0
        return {"date": day, "customers": customers}

    async def add_customer(self, vendor_id: str, payload: dict) -> dict:
        """Onboard a vendor's existing paper-register customer with optional custom rate."""
        from app.core.db_utils import table_cols, write_audit  # noqa: PLC0415
        from app.core.phone_utils import normalize_indian_phone  # noqa: PLC0415
        from app.core.time_utils import ist_today_iso, utc_now_iso  # noqa: PLC0415
        from app.repositories.customer_rate_repo import (  # noqa: PLC0415
            default_vendor_pricing,
            ensure_rates_table,
            validate_rate_paise,
        )

        name = str(payload.get("name") or "").strip()
        if len(name) < 2:
            raise ValidationError(message="Customer name must be at least 2 characters.", details={})
        try:
            phone = normalize_indian_phone(str(payload.get("phone") or ""))
        except ValueError as exc:
            raise ValidationError(message=str(exc), details={"field": "phone"}) from exc

        address_text = str(payload.get("address") or "").strip()
        pincode = str(payload.get("pincode") or "").strip()
        if address_text and pincode and (len(pincode) != 6 or not pincode.isdigit() or pincode.startswith("0")):
            raise ValidationError(message="Enter a valid 6-digit Indian pincode.", details={"field": "pincode"})

        _, def_sell, _ = await default_vendor_pricing(self._conn)
        raw_container = payload.get("container_paise")
        container_paise = validate_rate_paise(
            int(raw_container) if raw_container is not None else def_sell, "Container price",
        )
        opening_held = max(0, min(50, int(payload.get("opening_held") or 0)))
        opening_dues = max(0, min(500000, int(payload.get("opening_dues_paise") or 0)))

        start_sub = bool(payload.get("start_subscription"))
        is_office = bool(payload.get("is_office", False))
        schedule_type = str(payload.get("schedule_type") or "daily").strip().lower()
        if schedule_type not in ("daily", "alternate"):
            schedule_type = "daily"
        sub_cap = 100 if is_office else 10
        sub_qty = max(1, min(sub_cap, int(payload.get("sub_qty") or 1)))
        sub_sku = "container"

        await ensure_rates_table(self._conn)
        user_cols = await table_cols(self._conn, "users")
        now = utc_now_iso()

        has_origin = "created_via" in user_cols and "created_by_vendor_id" in user_cols
        existing = (await self._conn.execute(
            "SELECT id, role, assigned_vendor_id FROM users WHERE phone = ?",
            (phone,),
        )).fetchone()

        if existing is not None:
            raise ConflictError(
                message="A customer with this mobile number already exists.",
                details={"phone": phone},
            )
        try:
            from app.repositories.household_repo import HouseholdRepo  # noqa: PLC0415

            if await HouseholdRepo(self._conn).has_live_slot_for_phone(phone):
                raise ConflictError(
                    message="A customer with this mobile number already exists.",
                    details={"phone": phone},
                )
        except ConflictError:
            raise
        except Exception:
            pass
        customer_id = uuid.uuid4().hex
        is_new = True
        created_via = "vendor"
        created_by_vendor_id = vendor_id

        addr_id: str | None = None
        sub_id: str | None = None

        with WRITE_LOCK:
            try:
                if is_new:
                    is_off_val = 1 if payload.get("is_offline_customer", True) else 0
                    if has_origin and "assigned_vendor_id" in user_cols and "is_offline_customer" in user_cols:
                        await self._conn.execute(
                            "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id,"
                            " is_offline_customer, created_via, created_by_vendor_id, created_at)"
                            " VALUES (?, ?, ?, 'user', 0, ?, ?, 'vendor', ?, ?)",
                            (customer_id, phone, name, vendor_id, is_off_val, vendor_id, now),
                        )
                    elif "assigned_vendor_id" in user_cols and "is_offline_customer" in user_cols:
                        await self._conn.execute(
                            "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id, is_offline_customer, created_at)"
                            " VALUES (?, ?, ?, 'user', 0, ?, ?, ?)",
                            (customer_id, phone, name, vendor_id, is_off_val, now),
                        )
                    elif "assigned_vendor_id" in user_cols:
                        await self._conn.execute(
                            "INSERT INTO users(id, phone, name, role, suspended, assigned_vendor_id, created_at)"
                            " VALUES (?, ?, ?, 'user', 0, ?, ?)",
                            (customer_id, phone, name, vendor_id, now),
                        )
                    else:
                        await self._conn.execute(
                            "INSERT INTO users(id, phone, name, role, suspended, created_at)"
                            " VALUES (?, ?, ?, 'user', 0, ?)",
                            (customer_id, phone, name, now),
                        )
                else:
                    if "assigned_vendor_id" in user_cols:
                        await self._conn.execute(
                            "UPDATE users SET assigned_vendor_id = ?, name = COALESCE(NULLIF(name, ''), ?) WHERE id = ?",
                            (vendor_id, name, customer_id),
                        )
                if is_new and "is_office" in user_cols and is_office:
                    await self._conn.execute(
                        "UPDATE users SET is_office = 1 WHERE id = ?",
                        (customer_id,),
                    )

                if address_text:
                    addr_cols = await table_cols(self._conn, "addresses")
                    addr_id = uuid.uuid4().hex
                    raw_lat = payload.get("lat")
                    raw_lng = payload.get("lng")
                    lat_v = float(raw_lat) if isinstance(raw_lat, (int, float)) and abs(float(raw_lat)) > 0.0001 else None
                    lng_v = float(raw_lng) if isinstance(raw_lng, (int, float)) and abs(float(raw_lng)) > 0.0001 else None
                    if "pincode" in addr_cols and "formatted" in addr_cols:
                        if lat_v is not None and lng_v is not None and "lat" in addr_cols and "lng" in addr_cols:
                            await self._conn.execute(
                                "INSERT INTO addresses(id, user_id, label, formatted, pincode, lat, lng, created_at)"
                                " VALUES (?, ?, 'Home', ?, ?, ?, ?, ?)",
                                (addr_id, customer_id, address_text, pincode or "462001", lat_v, lng_v, now),
                            )
                        else:
                            await self._conn.execute(
                                "INSERT INTO addresses(id, user_id, label, formatted, pincode, created_at)"
                                " VALUES (?, ?, 'Home', ?, ?, ?)",
                                (addr_id, customer_id, address_text, pincode or "462001", now),
                            )
                    else:
                        await self._conn.execute(
                            "INSERT INTO addresses(id, user_id, label, created_at) VALUES (?, ?, ?, ?)",
                            (addr_id, customer_id, address_text, now),
                        )
                else:
                    arow = (await self._conn.execute(
                        "SELECT id FROM addresses WHERE user_id = ? ORDER BY rowid DESC LIMIT 1",
                        (customer_id,),
                    )).fetchone()
                    if arow is not None:
                        addr_id = str(arow["id"])

                await self._conn.execute(
                    "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise, container_paise, updated_at)"
                    " VALUES (?, ?, ?, ?, ?)"
                    " ON CONFLICT(vendor_id, customer_id) DO UPDATE SET"
                    " refill_paise = excluded.refill_paise,"
                    " container_paise = excluded.container_paise,"
                    " updated_at = excluded.updated_at",
                    (vendor_id, customer_id, container_paise, container_paise, now),
                )

                # Opening register balance: only on new customers or accounts with zero prior ledger events
                if opening_held > 0 or opening_dues > 0:
                    prior = (await self._conn.execute(
                        "SELECT 1 FROM ledger_events WHERE customer_id = ? LIMIT 1",
                        (customer_id,),
                    )).fetchone()
                    if prior is None:
                        for sql, params in self.ledger.build_event_stmts(
                            customer_id,
                            d_held=opening_held,
                            d_dues=opening_dues,
                            ref=f"vendor_onboard:{vendor_id}",
                            actor=vendor_id,
                            reason="opening paper register balance",
                        ):
                            await self._conn.execute(sql, params)

                if start_sub and addr_id is not None:
                    sub_id = uuid.uuid4().hex
                    today_iso = ist_today_iso()
                    nxt = (_dt.date.fromisoformat(today_iso) + _dt.timedelta(days=1)).isoformat()
                    billing_cycle = str(payload.get("billing_cycle") or "monthly").strip().lower()
                    if billing_cycle not in ("daily", "weekly", "15_days", "monthly"):
                        billing_cycle = "monthly"
                    init_paid_days = max(0, min(365, int(payload.get("initial_paid_days") or 0)))
                    paid_through = (
                        (_dt.date.fromisoformat(today_iso) + _dt.timedelta(days=init_paid_days - 1)).isoformat()
                        if init_paid_days > 0 else None
                    )
                    sub_cols = await table_cols(self._conn, "subscriptions")
                    created_col = ", created_at" if "created_at" in sub_cols else ""
                    created_val = ", ?" if "created_at" in sub_cols else ""
                    created_arg = (now,) if "created_at" in sub_cols else ()
                    if "billing_cycle" in sub_cols and "paid_through_date" in sub_cols:
                        await self._conn.execute(
                            f"INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window,"  # noqa: S608
                            f" next_run, schedule_type, recurrence, payment_method, billing_mode,"
                            f" billing_status, credit_balance_paise, status, billing_cycle, paid_through_date, paid_days_count{created_col})"
                            f" VALUES (?, ?, ?, ?, ?, '', ?, ?, '', 'cod', 'monthly_postpaid', 'active', 0, 'active', ?, ?, ?{created_val})",
                            (sub_id, customer_id, addr_id, sub_qty, sub_sku, nxt, schedule_type, billing_cycle, paid_through, init_paid_days, *created_arg),
                        )
                    else:
                        await self._conn.execute(
                            f"INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window,"  # noqa: S608
                            f" next_run, schedule_type, recurrence, payment_method, billing_mode,"
                            f" billing_status, credit_balance_paise, status{created_col})"
                            f" VALUES (?, ?, ?, ?, ?, '', ?, ?, '', 'cod', 'monthly_postpaid', 'active', 0, 'active'{created_val})",
                            (sub_id, customer_id, addr_id, sub_qty, sub_sku, nxt, schedule_type, *created_arg),
                        )

                await write_audit(
                    self._conn,
                    actor=vendor_id,
                    actor_role="vendor",
                    action="vendor.customer.onboard",
                    entity="users",
                    entity_id=customer_id,
                    before="",
                    after=f"container={container_paise},held={opening_held},dues={opening_dues}",
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

        return {
            "customer_id": customer_id,
            "name": name,
            "phone": phone,
            "container_paise": container_paise,
            "opening_held": opening_held,
            "opening_dues_paise": opening_dues,
            "subscription_id": sub_id,
            "is_new": is_new,
            "created_via": created_via,
            "created_by_vendor_id": created_by_vendor_id,
        }

    async def set_customer_rate(
        self, vendor_id: str, customer_id: str, container_paise: int, _unused: int | None = None,
    ) -> dict:
        from app.repositories.customer_rate_repo import set_customer_rates  # noqa: PLC0415

        target = _unused if _unused is not None else container_paise
        return await set_customer_rates(
            self._conn, vendor_id, customer_id, target,
        )

    async def delete_customer(self, vendor_id: str, customer_id: str) -> dict:
        """Archive a vendor-created customer after verifying zero unpaid dues, keeping all history."""
        from app.core.db_utils import table_cols, write_audit  # noqa: PLC0415
        from app.core.time_utils import utc_now_iso  # noqa: PLC0415
        from app.db_schema import subscription_columns  # noqa: PLC0415

        user_cols = await table_cols(self._conn, "users")
        if "assigned_vendor_id" not in user_cols:
            raise ValidationError(message="Customer ownership not supported.", details={})
        orig_sel = ", COALESCE(created_via, 'vendor') AS created_via" if "created_via" in user_cols else ", 'vendor' AS created_via"
        row = (await self._conn.execute(
            f"SELECT id, assigned_vendor_id, name{orig_sel} FROM users WHERE id = ? AND role = 'user'",  # noqa: S608
            (customer_id,),
        )).fetchone()
        if row is None or str(row["assigned_vendor_id"] or "") != vendor_id:
            raise NotFoundError(message="Customer not found.", details={"customer_id": customer_id})
        if str(row["created_via"] or "vendor") != "vendor":
            raise ConflictError(
                message="Shodasha app customers are managed by Admin.",
                details={"code": "CUSTOMER_MANAGED_BY_ADMIN", "customer_id": customer_id},
            )

        led = await self.ledger.get(customer_id)
        dues = max(0, int(led.get("dues") or 0))
        if dues > 0:
            raise ConflictError(
                message=f"Collect ₹{dues // 100} pending dues before deleting this customer.",
                details={"code": "DUES_PENDING", "dues_paise": dues, "customer_id": customer_id},
            )

        sub_cols = await subscription_columns(self._conn)
        now_iso = utc_now_iso()
        with WRITE_LOCK:
            try:
                if "is_archived" in user_cols:
                    await self._conn.execute(
                        "UPDATE users SET is_archived = 1, assigned_vendor_id = NULL WHERE id = ?",
                        (customer_id,),
                    )
                else:
                    await self._conn.execute(
                        "UPDATE users SET suspended = 1, assigned_vendor_id = NULL WHERE id = ?",
                        (customer_id,),
                    )
                # Subscriptions CHECK allows only ('active','paused'); mark canceled via paused + canceled_at.
                if "canceled_at" in sub_cols:
                    if "cancel_reason" in sub_cols:
                        await self._conn.execute(
                            "UPDATE subscriptions SET status = 'paused', canceled_at = ?, cancel_reason = 'deleted_by_vendor'"
                            " WHERE user_id = ? AND canceled_at IS NULL",
                            (now_iso, customer_id),
                        )
                    else:
                        await self._conn.execute(
                            "UPDATE subscriptions SET status = 'paused', canceled_at = ?"
                            " WHERE user_id = ? AND canceled_at IS NULL",
                            (now_iso, customer_id),
                        )
                else:
                    await self._conn.execute(
                        "UPDATE subscriptions SET status = 'paused' WHERE user_id = ? AND status = 'active'",
                        (customer_id,),
                    )
                await write_audit(
                    self._conn,
                    actor=vendor_id,
                    actor_role="vendor",
                    action="vendor.customer.delete",
                    entity="users",
                    entity_id=customer_id,
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        return {"deleted": True, "customer_id": customer_id}

    async def collect_customer_dues(self, vendor_id: str, customer_id: str, amount_paise: int | None = None) -> dict:
        """Collect pending customer dues in cash and credit vendor_profile.in_hand."""
        from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

        row = (await self._conn.execute(
            "SELECT id, assigned_vendor_id FROM users WHERE id = ? AND role = 'user'",
            (customer_id,),
        )).fetchone()
        if row is None or str(row["assigned_vendor_id"] or "") != vendor_id:
            raise NotFoundError(message="Customer not found.", details={"customer_id": customer_id})

        led = await self.ledger.get(customer_id)
        dues = max(0, int(led.get("dues") or 0))
        if dues <= 0:
            return {"customer_id": customer_id, "collected_paise": 0, "remaining_dues_paise": 0}
        target_paise = dues if amount_paise is None else int(amount_paise)
        res = await DuesCollectionService(self._conn).collect_dues_cash(
            actor_id=vendor_id,
            actor_role="vendor",
            vendor_id=vendor_id,
            customer_id=customer_id,
            amount_paise=target_paise,
            note="Vendor desk cash collection",
        )
        return {
            "customer_id": customer_id,
            "collected_paise": int(res["collected_paise"]),
            "remaining_dues_paise": int(res["remaining_dues_paise"]),
        }

    async def mark_daily_delivery(self, vendor_id: str, customer_id: str, payload: dict) -> dict:
        """Vendor directly marks daily jar delivery/return/payment for an added customer."""
        import json as _json
        import uuid as _uuid
        from app.core.db_utils import table_cols, write_audit  # noqa: PLC0415
        from app.core.time_utils import ist_today_iso, utc_now_iso  # noqa: PLC0415
        from app.repositories.customer_rate_repo import get_effective_rates  # noqa: PLC0415
        from app.services.dispatch_service import ensure_profile  # noqa: PLC0415

        u_cols = await table_cols(self._conn, "users")
        off_sel = ", is_offline_customer" if "is_offline_customer" in u_cols else ""
        pw_sel = ", password_hash" if "password_hash" in u_cols else ""
        row = (await self._conn.execute(
            f"SELECT id, assigned_vendor_id, name{off_sel}{pw_sel} FROM users WHERE id = ? AND role = 'user'",  # noqa: S608
            (customer_id,),
        )).fetchone()
        if row is None or str(row["assigned_vendor_id"] or "") != vendor_id:
            raise NotFoundError(message="Customer not found.", details={"customer_id": customer_id})
        if "is_offline_customer" in u_cols:
            is_offline = bool(int(row["is_offline_customer"] or 0))
        elif "password_hash" in u_cols:
            is_offline = not bool(str(row["password_hash"] or "").strip())
        else:
            is_offline = False

        delivered = bool(payload.get("delivered", True))
        fulls_given = max(0, int(payload.get("fulls_given") or 0)) if delivered else 0
        empties_returned = max(0, int(payload.get("empties_returned") or 0))
        paid_today = bool(payload.get("paid_today", True))
        cash_paise = max(0, int(payload.get("cash_paise") or 0)) if delivered else 0
        day = ist_today_iso()
        now = utc_now_iso()

        from app.repositories.customer_rate_repo import resolve_customer_pricing  # noqa: PLC0415

        resolved = await resolve_customer_pricing(self._conn, customer_id)
        unit_rate = int(resolved["sell_paise"])
        charge_paise = fulls_given * unit_rate

        led_pre = await self.ledger.get(customer_id)
        cur_held = max(0, int(led_pre.get("held") or 0))
        cur_dues = max(0, int(led_pre.get("dues") or 0))
        cur_adv = max(0, int(led_pre.get("advance_paise") or 0))
        # COD derive waterfall (046): charge -> past dues -> advance credit;
        # stored advance covers any shortfall. paid_today is legacy input
        # from older apps and no longer gates anything.
        _shortfall = 0
        _dues_pay = 0
        _adv_used = 0
        _adv_credit = 0
        if delivered:
            _shortfall = max(0, charge_paise - cash_paise)
            _excess = max(0, cash_paise - charge_paise)
            _dues_pay = min(cur_dues, _excess)
            _excess -= _dues_pay
            _adv_used = min(cur_adv, _shortfall)
            _shortfall -= _adv_used
            _adv_credit = _excess
        d_dues_calc = (_shortfall - _dues_pay) if delivered else 0
        d_advance_calc = (_adv_credit - _adv_used) if delivered else 0

        with WRITE_LOCK:
            try:
                pstop = (await self._conn.execute(
                    "SELECT s.id, s.order_id, s.fulls_exp, s.customer_id,"
                    " o.items AS order_items, o.state AS order_state"
                    " FROM stops s JOIN routes r ON r.id = s.route_id"
                    " LEFT JOIN orders o ON o.id = s.order_id"
                    " WHERE r.vendor_id = ? AND r.date = ? AND s.customer_id = ? AND s.status = 'pending'"
                    " ORDER BY s.seq ASC LIMIT 1",
                    (vendor_id, day, customer_id),
                )).fetchone()
                if delivered:
                    if pstop is not None:
                        await assert_fulls_within_expected(
                            self._conn, dict(pstop), fulls_given)
                    else:
                        _lim = await daily_jar_limit_for(self._conn, customer_id)
                        if fulls_given > _lim:
                            raise QtyExceedsOrderError(
                                message=f"Cannot deliver {fulls_given} jars against a daily allowance of {_lim}.",
                                details={"expected": _lim, "fulls_given": fulls_given,
                                         "customer_id": customer_id},
                            )
                if pstop is not None and pstop["order_id"] and not is_offline:
                    raise ConflictError(
                        message="Customer uses the User App and has a pending order today — complete it with their delivery OTP in Today's Route.",
                        details={"code": "APP_CUSTOMER_PENDING_STOP", "stop_id": str(pstop["id"]), "customer_id": customer_id},
                    )

                triple_data = {
                    "fulls_given": fulls_given,
                    "empties_back": empties_returned,
                    "cash": cash_paise,
                    "unpaid_today": delivered and _shortfall > 0,
                    "pod": {
                        "empties_count": empties_returned,
                        "cash": cash_paise,
                        "completed_at": now,
                        "completed_by": vendor_id,
                    },
                }
                status_val = "done" if delivered else "failed"
                stop_cols = await table_cols(self._conn, "stops")
                if pstop is not None:
                    stop_id = str(pstop["id"])
                    sets = ["status = ?", "triple = ?", "synced_at = ?"]
                    vals: list[object] = [status_val, _json.dumps(triple_data), now]
                    if "failure_reason" in stop_cols:
                        sets.append("failure_reason = ?")
                        vals.append("" if delivered else "NOT_DELIVERED_BY_VENDOR")
                    if "pod_otp" in stop_cols:
                        sets.append("pod_otp = NULL")
                    if "pod_attempts" in stop_cols:
                        sets.append("pod_attempts = 0")
                    vals.append(stop_id)
                    await self._conn.execute(
                        f"UPDATE stops SET {', '.join(sets)} WHERE id = ?",  # noqa: S608
                        tuple(vals),
                    )
                    p_oid = pstop["order_id"]
                    p_ostate = str(pstop["order_state"] or "")
                    if p_oid and p_ostate in ("assigned", "dispatched"):
                        from app.core.ids import new_uuid7  # noqa: PLC0415
                        next_ostate = "delivered" if delivered else "failed"
                        await self._conn.execute(
                            "UPDATE orders SET state = ? WHERE id = ?",
                            (next_ostate, p_oid),
                        )
                        await self._conn.execute(
                            "INSERT INTO order_events(id, order_id, from_state, to_state, actor_id, actor_role, reason, created_at)"
                            " VALUES (?, ?, ?, ?, ?, 'vendor', 'vendor daily delivery mark', ?)",
                            (new_uuid7(), p_oid, p_ostate, next_ostate, vendor_id, now),
                        )
                else:
                    rrow = (await self._conn.execute(
                        "SELECT id FROM routes WHERE vendor_id = ? AND date = ? LIMIT 1",
                        (vendor_id, day),
                    )).fetchone()
                    if rrow is None:
                        route_id = _uuid.uuid4().hex
                        await self._conn.execute(
                            "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES (?, ?, ?, '', 'active')",
                            (route_id, day, vendor_id),
                        )
                    else:
                        route_id = str(rrow["id"])

                    stop_id = _uuid.uuid4().hex
                    if "failure_reason" in stop_cols:
                        await self._conn.execute(
                            "INSERT INTO stops(id, route_id, customer_id, seq, fulls_exp, empties_exp,"
                            " status, triple, version, synced_at, failure_reason)"
                            " VALUES (?, ?, ?, 99, ?, ?, ?, ?, 1, ?, ?)",
                            (
                                stop_id, route_id, customer_id, fulls_given, empties_returned,
                                status_val, _json.dumps(triple_data), now,
                                "" if delivered else "NOT_DELIVERED_BY_VENDOR",
                            ),
                        )
                    else:
                        await self._conn.execute(
                            "INSERT INTO stops(id, route_id, customer_id, seq, fulls_exp, empties_exp,"
                            " status, triple, version, synced_at)"
                            " VALUES (?, ?, ?, 99, ?, ?, ?, ?, 1, ?)",
                            (stop_id, route_id, customer_id, fulls_given, empties_returned, status_val, _json.dumps(triple_data), now),
                        )

                d_held = max(-cur_held, fulls_given - empties_returned)
                d_dues = d_dues_calc
                d_advance = d_advance_calc
                if d_held != 0 or d_dues != 0 or d_advance != 0:
                    await self.ledger.apply_event(
                        customer_id,
                        d_held=d_held,
                        d_dues=d_dues,
                        d_advance=d_advance,
                        ref=f"daily_mark:{stop_id}",
                        actor=vendor_id,
                        reason="vendor daily delivery mark",
                        commit=False,
                    )
                if cash_paise > 0:
                    await ensure_profile(self._conn, vendor_id)
                    await self._conn.execute(
                        "UPDATE vendor_profile SET in_hand = in_hand + ? WHERE user_id = ?",
                        (cash_paise, vendor_id),
                    )
                await write_audit(
                    self._conn,
                    actor=vendor_id,
                    actor_role="vendor",
                    action="vendor.customer.daily_delivery",
                    entity="stops",
                    entity_id=stop_id,
                    after=f"delivered={delivered},fulls={fulls_given},empties={empties_returned},cash={cash_paise}",
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        return {
            "stop_id": stop_id,
            "customer_id": customer_id,
            "delivered": delivered,
            "fulls_given": fulls_given,
            "empties_returned": empties_returned,
            "cash_paise": cash_paise,
            "dues_added_paise": d_dues,
            "advance_paise": d_advance,
            "advance_balance_paise": cur_adv + d_advance,
        }

    async def record_payment_days(
        self,
        vendor_id: str,
        customer_id: str,
        payload: dict,
        *,
        actor_id: str | None = None,
        actor_role: str = "vendor",
    ) -> dict:
        """Record doorstep cash for a customer (046 COD derive).

        Cash applies to past dues first (unless settle_dues=False), the
        remainder becomes advance credit consumed by future charges.
        ``days_paid``/``billing_cycle`` are accepted for old-app compat:
        billing_cycle still updates the subscription column when provided,
        but no prepaid/postpaid tagging happens here any more and
        paid_through_date is left untouched (legacy rows keep honouring).
        """
        from app.core.db_utils import table_cols, write_audit  # noqa: PLC0415
        from app.services.dispatch_service import ensure_profile  # noqa: PLC0415

        row = (await self._conn.execute(
            "SELECT id, assigned_vendor_id FROM users WHERE id = ? AND role = 'user'",
            (customer_id,),
        )).fetchone()
        if row is None or str(row["assigned_vendor_id"] or "") != vendor_id:
            raise NotFoundError(message="Customer not found.", details={"customer_id": customer_id})

        days_paid = max(0, min(365, int(payload.get("days_paid") or 0)))
        cash_paise = max(0, int(payload.get("cash_paise") or 0))
        settle_dues = bool(payload.get("settle_dues", True))
        billing_cycle = payload.get("billing_cycle")
        if billing_cycle is not None:
            billing_cycle = str(billing_cycle).strip().lower()
            if billing_cycle not in ("daily", "weekly", "15_days", "monthly"):
                raise ValidationError(message="Invalid billing_cycle.", details={"billing_cycle": billing_cycle})

        sub_cols = await table_cols(self._conn, "subscriptions")
        dues_pay = 0
        advance_credit = 0
        with WRITE_LOCK:
            try:
                led = await self.ledger.get(customer_id)
                dues_now = max(0, int(led.get("dues") or 0))
                if settle_dues and cash_paise > 0 and dues_now > 0:
                    dues_pay = min(cash_paise, dues_now)
                    await self.ledger.apply_event(
                        customer_id,
                        d_dues=-dues_pay,
                        ref=f"payment_days:{actor_id or vendor_id}",
                        actor=actor_id or vendor_id,
                        reason="doorstep cash applied to dues",
                        commit=False,
                    )
                advance_credit = cash_paise - dues_pay
                if advance_credit > 0:
                    await self.ledger.apply_event(
                        customer_id,
                        d_advance=advance_credit,
                        ref=f"advance:{actor_id or vendor_id}",
                        actor=actor_id or vendor_id,
                        reason="doorstep cash credited as advance",
                        commit=False,
                    )
                if billing_cycle and "billing_cycle" in sub_cols:
                    srow = (await self._conn.execute(
                        "SELECT id FROM subscriptions"
                        " WHERE user_id = ? AND status = 'active' ORDER BY rowid DESC LIMIT 1",
                        (customer_id,),
                    )).fetchone()
                    if srow is not None:
                        await self._conn.execute(
                            "UPDATE subscriptions SET billing_cycle = ? WHERE id = ?",
                            (billing_cycle, srow["id"]),
                        )
                if cash_paise > 0:
                    await ensure_profile(self._conn, vendor_id)
                    await self._conn.execute(
                        "UPDATE vendor_profile SET in_hand = in_hand + ? WHERE user_id = ?",
                        (cash_paise, vendor_id),
                    )
                await write_audit(
                    self._conn,
                    actor=actor_id or vendor_id,
                    actor_role=actor_role,
                    action=f"{actor_role}.customer.payment_days",
                    entity="users",
                    entity_id=customer_id,
                    after=f"cash={cash_paise},dues_pay={dues_pay},advance_credit={advance_credit}",
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

        paid_through: str | None = None
        if "paid_through_date" in sub_cols:
            srow = (await self._conn.execute(
                "SELECT paid_through_date FROM subscriptions"
                " WHERE user_id = ? AND status = 'active' ORDER BY rowid DESC LIMIT 1",
                (customer_id,),
            )).fetchone()
            if srow is not None:
                paid_through = srow["paid_through_date"]
        return {
            "customer_id": customer_id,
            "days_paid": days_paid,
            "cash_paise": cash_paise,
            "billing_cycle": billing_cycle,
            "paid_through_date": paid_through,
            "dues_pay_paise": dues_pay,
            "advance_credit_paise": advance_credit,
            "advance_balance_paise": await self.ledger.advance_balance(customer_id),
        }

    # -- vendor complaint queue (011_port: ticket thread reads, verify writes) ---

    async def vendor_complaints(self, vendor_id: str, limit: int = 100,
                                cursor: str | None = None) -> dict:
        """Phase 8 §8.2: 200-cap + created_at|id cursor (was fixed LIMIT 100)."""
        limit = max(1, min(int(limit), 200))
        args: list[object] = [vendor_id]
        cursor_sql = ""
        decoded = _decode_cursor(cursor or "")
        if decoded is not None:
            cursor_sql = " AND (c.created_at < ? OR (c.created_at = ? AND c.id < ?))"
            args += [decoded[0], decoded[0], decoded[1]]
        rows = (await self._conn.execute(
            "SELECT c.id, c.order_id, c.reason_code, c.text, c.status,"
            " c.vendor_agree, c.created_at FROM complaints c"
            " JOIN stops s ON s.order_id = c.order_id"
            f" JOIN routes r ON r.id = s.route_id AND r.vendor_id = ?{cursor_sql}"  # noqa: S608
            " ORDER BY c.created_at DESC, c.id DESC LIMIT ?",
            (*args, limit + 1),
        )).fetchall()
        page = rows[:limit]
        next_cursor = _encode_cursor(page[-1]["created_at"], page[-1]["id"]) if len(rows) > limit else None
        return {"data": [dict(r) for r in page], "next_cursor": next_cursor}

    async def vendor_quality(self, vendor_id: str, limit: int = 100,
                             cursor: str | None = None) -> dict:
        """Quality incidents on this vendor's route orders (replaces the
        manual-id crutch): owned by the same stop join as complaints.
        Phase 8 §8.2: 200-cap + created_at|id cursor (was fixed LIMIT 100)."""
        limit = max(1, min(int(limit), 200))
        args: list[object] = [vendor_id]
        cursor_sql = ""
        decoded = _decode_cursor(cursor or "")
        if decoded is not None:
            cursor_sql = " AND (q.created_at < ? OR (q.created_at = ? AND q.id < ?))"
            args += [decoded[0], decoded[0], decoded[1]]
        rows = (await self._conn.execute(
            "SELECT q.id, q.order_id, q.reason_code, q.status,"
            " q.vendor_agree, q.created_at FROM quality_incidents q"
            " JOIN stops s ON s.order_id = q.order_id"
            f" JOIN routes r ON r.id = s.route_id AND r.vendor_id = ?{cursor_sql}"  # noqa: S608
            " ORDER BY q.created_at DESC, q.id DESC LIMIT ?",
            (*args, limit + 1),
        )).fetchall()
        page = rows[:limit]
        next_cursor = _encode_cursor(page[-1]["created_at"], page[-1]["id"]) if len(rows) > limit else None
        return {"data": [dict(r) for r in page], "next_cursor": next_cursor}

    # -- complaint + quality verification (§14.3) ---------------------------------------

    async def verify_complaint(self, vendor_id: str, complaint_id: str, agree: bool, note: str = "") -> dict:
        """Vendor countersigns a complaint it may be party to — but never
        closes it: agree → ``vendor_confirmed`` (mandatory ≥10-char note) and
        only an admin release writes ``resolved``; disagree → ``under_review``.
        """
        from app.services.dispatch_service import write_audit  # noqa: PLC0415 (lazy, lock-safe)

        with WRITE_LOCK:
            row = (await self._conn.execute(
                "SELECT c.id, c.order_id, c.status FROM complaints c"
                " JOIN stops s ON s.order_id = c.order_id"
                " JOIN routes r ON r.id = s.route_id AND r.vendor_id = ?"
                " WHERE c.id = ?",
                (vendor_id, complaint_id),
            )).fetchone()
            if row is None:
                raise NotFoundError(message="Complaint not found.", details={"id": complaint_id})
            # Ownership first (no oracle), then the countersign rule: agree
            # needs a real explanation — the vendor never writes `resolved`.
            if agree and len(note.strip()) < 10:
                raise ValidationError(
                    message="Vendor note must explain the confirmation (at least 10 characters).",
                    details={"id": complaint_id})
            # agree → vendor_confirmed (admin releases to resolved);
            # disagree → frozen, 48h admin triage.
            status = "vendor_confirmed" if agree else "under_review"
            try:
                await self._conn.execute(
                    "UPDATE complaints SET vendor_agree = ?, vendor_note = ?, status = ?,"
                    " resolved_at = ? WHERE id = ?",
                    (1 if agree else 0, note[:500], status, None, complaint_id),
                )
                await write_audit(self._conn, actor=vendor_id, action="vendor.complaint_verify",
                                  entity="complaints", entity_id=complaint_id)
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        return {**dict(row), "vendor_agree": 1 if agree else 0, "vendor_note": note[:500], "status": status}

    async def vendor_check_quality(self, vendor_id: str, incident_id: str, agree: bool,
                                 check: str = "", note: str = "") -> dict:
        """F4: door/pickup verification on the quality_incidents table (single
        truth with admin). Ownership via the incident's order on this vendor's
        route — else 404, no oracle. Agree → confirmed; disagree stays open
        with vendor_agree=0,         frozen for 48h admin triage (CHECK allows only
        open/confirmed/rejected)."""
        from app.services.dispatch_service import write_audit  # noqa: PLC0415 (lazy, lock-safe)

        with WRITE_LOCK:
            row = (await self._conn.execute(
                "SELECT * FROM quality_incidents WHERE id = ?", (incident_id,))).fetchone()
            if row is None:
                raise NotFoundError(message="Quality incident not found.", details={"id": incident_id})
            link = (await self._conn.execute(
                "SELECT 1 FROM stops s JOIN routes r ON r.id = s.route_id"
                " WHERE s.order_id = ? AND r.vendor_id = ?",
                (row["order_id"], vendor_id),
            )).fetchone()
            if link is None:
                raise NotFoundError(message="Quality incident not found.", details={"id": incident_id})
            try:
                await self._conn.execute(
                    "UPDATE quality_incidents SET vendor_agree = ?, vendor_check = ?,"
                    " vendor_note = ?, status = ? WHERE id = ?",
                    (1 if agree else 0, check[:80], note[:500],
                     "confirmed" if agree else "open", incident_id),
                )
                await write_audit(self._conn, actor=vendor_id, action="vendor.quality_check",
                                  entity="quality_incidents", entity_id=incident_id)
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
            fresh = (await self._conn.execute(
                "SELECT * FROM quality_incidents WHERE id = ?", (incident_id,))).fetchone()
            return dict(fresh)

    async def create_rider(
        self,
        vendor_id: str,
        name: str,
        phone: str,
        *,
        monthly_pay_paise: int | None = None,
        per_stop_fee_paise: int = 0,
    ) -> dict:
        from app.db_schema import rider_profile_columns  # noqa: PLC0415
        from app.services.auth_service import normalize_phone  # noqa: PLC0415

        phone_n = normalize_phone(phone)
        now_iso = _dt.datetime.now(_dt.timezone.utc).isoformat()
        rp_cols = await rider_profile_columns(self._conn)
        has_pay_cols = (
            "monthly_pay_paise" in rp_cols and "per_stop_fee_paise" in rp_cols
        )
        fee = max(0, int(per_stop_fee_paise or 0))
        with WRITE_LOCK:
            existing = (await self._conn.execute(
                "SELECT id, phone, name, role, assigned_vendor_id FROM users WHERE phone = ?",
                (phone_n,),
            )).fetchone()
            if existing is not None:
                # Onboarding must never rewrite an existing account's role or
                # owner: that let a vendor turn any customer/admin phone into
                # their rider and then sign in as it (phone-only rider login).
                if str(existing["role"]) != "rider":
                    raise ConflictError(
                        "This number already belongs to another account.",
                        {"phone": phone_n},
                    )
                if str(existing["assigned_vendor_id"] or "") != str(vendor_id):
                    raise ConflictError(
                        "This rider belongs to another vendor.",
                        {"phone": phone_n},
                    )
                rider_id = existing["id"]
                await self._conn.execute(
                    "UPDATE users SET name = ?, suspended = 0 WHERE id = ?",
                    (name.strip(), rider_id),
                )
            else:
                rider_id = str(uuid.uuid4())
                await self._conn.execute(
                    "INSERT INTO users (id, phone, name, role, assigned_vendor_id, suspended, created_at) "
                    "VALUES (?, ?, ?, 'rider', ?, 0, ?)",
                    (rider_id, phone_n, name.strip(), vendor_id, now_iso),
                )
            if has_pay_cols:
                await self._conn.execute(
                    "INSERT INTO rider_profile(user_id, duty_status, monthly_pay_paise, per_stop_fee_paise, updated_at)"
                    " VALUES (?, 'on_duty', ?, ?, ?)"
                    " ON CONFLICT(user_id) DO UPDATE SET"
                    " monthly_pay_paise = excluded.monthly_pay_paise,"
                    " per_stop_fee_paise = excluded.per_stop_fee_paise,"
                    " updated_at = excluded.updated_at",
                    (rider_id, monthly_pay_paise, fee, now_iso),
                )
            self._conn.commit()
        rider = {
            "id": rider_id,
            "name": name.strip(),
            "phone": phone_n,
            "vendor_id": vendor_id,
            "monthly_pay_paise": monthly_pay_paise,
            "per_stop_fee_paise": fee,
        }
        return {**rider, **await self._issue_rider_code(vendor_id, rider_id)}

    async def update_rider(
        self,
        vendor_id: str,
        rider_id: str,
        *,
        fields: dict[str, object],
    ) -> dict:
        from app.db_schema import rider_profile_columns  # noqa: PLC0415

        owned = (await self._conn.execute(
            "SELECT id, phone, name, role, assigned_vendor_id, suspended FROM users"
            " WHERE id = ? AND role = 'rider' AND assigned_vendor_id = ?",
            (rider_id, vendor_id),
        )).fetchone()
        if owned is None:
            raise NotFoundError("Rider not found.", {"id": rider_id})
        now_iso = _dt.datetime.now(_dt.timezone.utc).isoformat()
        rp_cols = await rider_profile_columns(self._conn)
        has_pay_cols = (
            "monthly_pay_paise" in rp_cols and "per_stop_fee_paise" in rp_cols
        )
        with WRITE_LOCK:
            if "name" in fields and str(fields["name"] or "").strip():
                await self._conn.execute(
                    "UPDATE users SET name = ? WHERE id = ?",
                    (str(fields["name"]).strip(), rider_id),
                )
            if has_pay_cols and (
                "monthly_pay_paise" in fields or "per_stop_fee_paise" in fields
            ):
                cur_rp = (await self._conn.execute(
                    "SELECT monthly_pay_paise, per_stop_fee_paise FROM rider_profile WHERE user_id = ?",
                    (rider_id,),
                )).fetchone()
                cur_monthly = cur_rp["monthly_pay_paise"] if cur_rp else None
                cur_fee = int(cur_rp["per_stop_fee_paise"] or 0) if cur_rp else 0
                next_monthly = (
                    fields["monthly_pay_paise"]
                    if "monthly_pay_paise" in fields
                    else cur_monthly
                )
                next_fee = (
                    max(0, int(fields["per_stop_fee_paise"] or 0))
                    if "per_stop_fee_paise" in fields
                    else cur_fee
                )
                await self._conn.execute(
                    "INSERT INTO rider_profile(user_id, duty_status, monthly_pay_paise, per_stop_fee_paise, updated_at)"
                    " VALUES (?, 'on_duty', ?, ?, ?)"
                    " ON CONFLICT(user_id) DO UPDATE SET"
                    " monthly_pay_paise = excluded.monthly_pay_paise,"
                    " per_stop_fee_paise = excluded.per_stop_fee_paise,"
                    " updated_at = excluded.updated_at",
                    (rider_id, next_monthly, next_fee, now_iso),
                )
            self._conn.commit()
        riders = await self.list_riders(vendor_id)
        for r in riders:
            if r["id"] == rider_id:
                return r
        return dict(owned)

    async def _issue_rider_code(self, vendor_id: str, rider_id: str) -> dict:
        """Mint the rider's sign-in code, replacing any live one.

        Keeping exactly one live code per rider makes rotation honest: the old
        code dies the moment a new one is issued. Open sessions are untouched —
        the code is a door key, not the session itself.
        """
        from app.repositories.access_code_repo import AccessCodeRepo  # noqa: PLC0415

        code = f"{secrets.randbelow(900000) + 100000}"
        expires_at = (
            _dt.datetime.now(_dt.timezone.utc)
            + _dt.timedelta(days=RIDER_CODE_TTL_DAYS)
        ).isoformat()
        repo = AccessCodeRepo(self._conn)
        await repo.revoke_all(rider_id, "rider")
        await repo.issue(
            code_id=uuid.uuid4().hex,
            user_id=rider_id,
            code_hash=hashlib.sha256(code.encode()).hexdigest(),
            masked_hint=f"\u2022\u2022{code[-2:]}",
            expected_role="rider",
            expires_at=expires_at,
            created_by=vendor_id,
        )
        return {"access_code": code, "access_code_expires_at": expires_at}

    async def reissue_rider_code(self, vendor_id: str, rider_id: str) -> dict:
        """Rotate a rider's sign-in code; the previous code stops working."""
        owned = (await self._conn.execute(
            "SELECT id FROM users WHERE id = ? AND role = 'rider' AND assigned_vendor_id = ?",
            (rider_id, vendor_id),
        )).fetchone()
        if owned is None:
            raise NotFoundError("Rider not found.", {"id": rider_id})
        return {"id": rider_id, **await self._issue_rider_code(vendor_id, rider_id)}

    async def list_riders(self, vendor_id: str) -> list[dict]:
        from app.db_schema import rider_profile_columns  # noqa: PLC0415

        rp_cols = await rider_profile_columns(self._conn)
        has_rp = "duty_status" in rp_cols
        has_pay = "monthly_pay_paise" in rp_cols and "per_stop_fee_paise" in rp_cols
        duty_expr = "COALESCE(rp.duty_status, 'on_duty') AS duty_status" if has_rp else "'on_duty' AS duty_status"
        pay_expr = (
            ", rp.monthly_pay_paise, COALESCE(rp.per_stop_fee_paise, 0) AS per_stop_fee_paise"
            if has_pay
            else ", NULL AS monthly_pay_paise, 0 AS per_stop_fee_paise"
        )
        rp_join = " LEFT JOIN rider_profile rp ON rp.user_id = u.id" if has_rp else ""
        today = _today()
        rows = (await self._conn.execute(
            f"SELECT u.id, u.phone, u.name, u.role, u.assigned_vendor_id, u.suspended,"  # noqa: S608
            f" {duty_expr}{pay_expr},"
            " COALESCE(st.active_stops, 0) AS active_stops"
            " FROM users u"
            f"{rp_join}"
            " LEFT JOIN ("
            "   SELECT s.rider_id, COUNT(*) AS active_stops"
            "   FROM stops s JOIN routes r ON r.id = s.route_id"
            "   WHERE r.vendor_id = ? AND r.date = ? AND s.status = 'pending' AND s.rider_id IS NOT NULL"
            "   GROUP BY s.rider_id"
            " ) st ON st.rider_id = u.id"
            " WHERE u.assigned_vendor_id = ? AND u.role = 'rider'"
            " ORDER BY u.created_at DESC",
            (vendor_id, today, vendor_id),
        )).fetchall()
        return [dict(r) for r in rows]

    async def assign_rider_to_stop(self, vendor_id: str, stop_id: str, rider_id: str | None) -> dict:
        from app.db import WRITE_LOCK
        from app.core.errors import NotFoundError

        stop = (await self._conn.execute(
            "SELECT s.id, r.vendor_id FROM stops s JOIN routes r ON s.route_id = r.id WHERE s.id = ?",
            (stop_id,),
        )).fetchone()
        if stop is None or stop["vendor_id"] != vendor_id:
            raise NotFoundError("Stop not found.", {"stop_id": stop_id})

        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE stops SET rider_id = ? WHERE id = ?",
                (rider_id, stop_id),
            )
            self._conn.commit()
        from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

        await emit_sync_signal(vendor_id=vendor_id, rider_id=rider_id, scope="route", resource_id=stop_id)
        return {"stop_id": stop_id, "rider_id": rider_id}

    async def edit_customer(self, vendor_id: str, customer_id: str, payload: dict) -> dict:
        """Edit an assigned customer's name/address (and phone for vendor-added customers only)."""
        from app.core.db_utils import table_cols, write_audit  # noqa: PLC0415
        from app.core.phone_utils import normalize_indian_phone  # noqa: PLC0415
        from app.core.time_utils import utc_now_iso  # noqa: PLC0415
        from app.repositories.jar_limit_repo import JarLimitRepo  # noqa: PLC0415
        from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

        entity_id = await JarLimitRepo(self._conn)._entity_user_id(customer_id)
        user_cols = await table_cols(self._conn, "users")
        orig_sel = ", created_via" if "created_via" in user_cols else ", 'app' AS created_via"
        row = (await self._conn.execute(
            f"SELECT id, role, assigned_vendor_id, name, phone{orig_sel} FROM users WHERE id = ?",  # noqa: S608
            (entity_id,),
        )).fetchone()
        if row is None or str(row["role"]) != "user" or str(row["assigned_vendor_id"] or "") != vendor_id:
            raise NotFoundError("Customer not found.", {"customer_id": customer_id})

        is_vendor_created = str(row["created_via"] or "app") == "vendor"
        new_name: str | None = None
        if "name" in payload and payload["name"] is not None:
            cleaned = str(payload["name"]).strip()
            if len(cleaned) < 2:
                raise ValidationError(message="Customer name must be at least 2 characters.", details={"field": "name"})
            new_name = cleaned[:100]

        new_phone: str | None = None
        if "phone" in payload and payload["phone"] is not None and str(payload["phone"]).strip() != "":
            try:
                norm_phone = normalize_indian_phone(str(payload["phone"]))
            except ValueError as exc:
                raise ValidationError(message=str(exc), details={"field": "phone"}) from exc
            if norm_phone != str(row["phone"] or ""):
                if not is_vendor_created:
                    raise ConflictError(
                        message="Only vendor-added customer phone numbers can be edited.",
                        details={"code": "CUSTOMER_MANAGED_BY_ADMIN", "customer_id": entity_id},
                    )
                existing = (await self._conn.execute(
                    "SELECT id FROM users WHERE phone = ? AND id != ?",
                    (norm_phone, entity_id),
                )).fetchone()
                if existing is not None:
                    raise ConflictError(
                        message="A customer with this mobile number already exists.",
                        details={"phone": norm_phone},
                    )
                try:
                    from app.repositories.household_repo import HouseholdRepo  # noqa: PLC0415

                    if await HouseholdRepo(self._conn).has_live_slot_for_phone(norm_phone):
                        raise ConflictError(
                            message="A customer with this mobile number already exists.",
                            details={"phone": norm_phone},
                        )
                except ConflictError:
                    raise
                except Exception:
                    pass
                new_phone = norm_phone

        has_addr_patch = "address" in payload and payload["address"] is not None
        has_pin_patch = "pincode" in payload and payload["pincode"] is not None
        new_addr = str(payload.get("address") or "").strip()[:300] if has_addr_patch else None
        new_pin = str(payload.get("pincode") or "").strip() if has_pin_patch else None
        if new_pin is not None and new_pin != "" and (len(new_pin) != 6 or not new_pin.isdigit() or new_pin.startswith("0")):
            raise ValidationError(message="Enter a valid 6-digit Indian pincode.", details={"field": "pincode"})

        if new_name is None and new_phone is None and not has_addr_patch and not has_pin_patch:
            raise ValidationError(message="No changes provided.", details={})

        now = utc_now_iso()
        addr_cols = await table_cols(self._conn, "addresses")
        latest_addr = None
        if (has_addr_patch or has_pin_patch) and "user_id" in addr_cols:
            latest_addr = (await self._conn.execute(
                "SELECT id FROM addresses WHERE user_id = ? ORDER BY rowid DESC LIMIT 1",
                (entity_id,),
            )).fetchone()

        with WRITE_LOCK:
            try:
                sets: list[str] = []
                params: list[object] = []
                if new_name is not None:
                    sets.append("name = ?")
                    params.append(new_name)
                if new_phone is not None:
                    sets.append("phone = ?")
                    params.append(new_phone)
                if sets:
                    params.append(entity_id)
                    await self._conn.execute(
                        f"UPDATE users SET {', '.join(sets)} WHERE id = ?",  # noqa: S608
                        tuple(params),
                    )
                if (has_addr_patch or has_pin_patch) and "user_id" in addr_cols and "formatted" in addr_cols:
                    if latest_addr is not None:
                        a_sets: list[str] = []
                        a_params: list[object] = []
                        if has_addr_patch:
                            a_sets.append("formatted = ?")
                            a_params.append(new_addr or "")
                        if has_pin_patch and "pincode" in addr_cols:
                            a_sets.append("pincode = ?")
                            a_params.append(new_pin or "")
                        if a_sets:
                            a_params.append(latest_addr["id"])
                            await self._conn.execute(
                                f"UPDATE addresses SET {', '.join(a_sets)} WHERE id = ?",  # noqa: S608
                                tuple(a_params),
                            )
                    elif new_addr or new_pin:
                        aid = uuid.uuid4().hex
                        if "pincode" in addr_cols:
                            await self._conn.execute(
                                "INSERT INTO addresses(id, user_id, label, formatted, pincode, created_at)"
                                " VALUES (?, ?, 'Home', ?, ?, ?)",
                                (aid, entity_id, new_addr or "", new_pin or "", now),
                            )
                        else:
                            await self._conn.execute(
                                "INSERT INTO addresses(id, user_id, label, formatted, created_at)"
                                " VALUES (?, ?, 'Home', ?, ?)",
                                (aid, entity_id, new_addr or "", now),
                            )
                await write_audit(
                    self._conn,
                    actor=vendor_id,
                    action="vendor.customer_edit",
                    entity="users",
                    entity_id=entity_id,
                    after=json.dumps({
                        "name": new_name if new_name is not None else row["name"],
                        "phone_changed": new_phone is not None,
                        "address_changed": bool(has_addr_patch or has_pin_patch),
                    }),
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

        await emit_sync_signal(vendor_id=vendor_id, entity_user_id=entity_id, scope="customers", resource_id=entity_id)
        return {
            "customer_id": entity_id,
            "name": new_name if new_name is not None else row["name"],
            "phone": new_phone if new_phone is not None else row["phone"],
            "address": new_addr if has_addr_patch else None,
            "pincode": new_pin if has_pin_patch else None,
        }

    async def bulk_assign_rider_to_stops(
        self,
        vendor_id: str,
        stop_ids: list[str],
        rider_id: str | None,
    ) -> dict:
        """Assign multiple pending owned stops to a rider in one atomic transaction."""
        from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

        ids = list(dict.fromkeys(str(s).strip() for s in stop_ids if str(s).strip()))
        if not ids:
            raise ValidationError(message="Select at least one stop.", details={"field": "stop_ids"})
        if len(ids) > 200:
            raise ValidationError(message="Too many stops selected (max 200).", details={"field": "stop_ids"})

        if rider_id is not None:
            rid = (await self._conn.execute(
                "SELECT id, role, assigned_vendor_id, suspended FROM users WHERE id = ?",
                (rider_id,),
            )).fetchone()
            if rid is None or str(rid["role"]) != "rider" or str(rid["assigned_vendor_id"] or "") != vendor_id:
                raise NotFoundError("Rider not found.", {"rider_id": rider_id})
            if bool(rid["suspended"]):
                raise ValidationError(message="Selected rider is suspended.", details={"rider_id": rider_id})

        ph = ",".join("?" for _ in ids)
        rows = (await self._conn.execute(
            f"SELECT s.id, s.status, r.vendor_id FROM stops s JOIN routes r ON s.route_id = r.id"  # noqa: S608
            f" WHERE s.id IN ({ph})",
            tuple(ids),
        )).fetchall()
        found = {str(r["id"]): r for r in rows}
        for sid in ids:
            row = found.get(sid)
            if row is None or str(row["vendor_id"]) != vendor_id:
                raise NotFoundError("Stop not found.", {"stop_id": sid})
            if str(row["status"]) != "pending":
                raise ConflictError("Only pending stops can be assigned.", {"stop_id": sid})

        with WRITE_LOCK:
            try:
                await self._conn.execute(
                    f"UPDATE stops SET rider_id = ? WHERE id IN ({ph}) AND status = 'pending'",  # noqa: S608
                    (rider_id, *ids),
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

        await emit_sync_signal(vendor_id=vendor_id, rider_id=rider_id, scope="route")
        return {"assigned_count": len(ids), "stop_ids": ids, "rider_id": rider_id}

    async def delete_rider(self, vendor_id: str, rider_id: str) -> dict:
        owned = (await self._conn.execute(
            "SELECT id FROM users WHERE id = ? AND role = 'rider' AND assigned_vendor_id = ?",
            (rider_id, vendor_id),
        )).fetchone()
        if owned is None:
            raise NotFoundError("Rider not found.", {"id": rider_id})
        now = _now()
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE users SET assigned_vendor_id = NULL WHERE id = ?",
                (rider_id,),
            )
            await self._conn.execute(
                "UPDATE access_codes SET revoked_at = ? WHERE user_id = ? AND revoked_at IS NULL",
                (now, rider_id),
            )
            await self._conn.execute(
                "UPDATE sessions SET revoked_at = ? WHERE user_id = ? AND revoked_at IS NULL",
                (now, rider_id),
            )
            await self._conn.execute(
                "UPDATE stops SET rider_id = NULL WHERE rider_id = ? AND status = 'pending'",
                (rider_id,),
            )
            self._conn.commit()
        return {"status": "removed", "rider_id": rider_id}

    async def issue_stop_cancel_otp(self, vendor_id: str, stop_id: str) -> dict:
        stop = await self._owned_stop(vendor_id, stop_id)
        if stop["status"] == "done":
            raise ConflictError(message="Completed stop cannot be cancelled.", details={"stop_id": stop_id})
        await _ensure_stop_cancel_cols(self._conn)
        otp = f"{secrets.randbelow(9000) + 1000}"
        now = _now()
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE stops SET cancel_otp = ?, cancel_otp_created_at = ? WHERE id = ?",
                (otp, now, stop_id),
            )
            self._conn.commit()
        return {"stop_id": stop_id, "cancel_otp": otp}

    async def customer_history(self, vendor_id: str, customer_id: str, limit: int = 30) -> dict:
        """Vendor-scoped customer order, jar custody, dues, and pin history."""
        from app.db_schema import stop_columns, user_columns  # noqa: PLC0415
        from app.repositories.household_repo import HouseholdRepo  # noqa: PLC0415
        from app.services.vendor._common import _parse_items  # noqa: PLC0415

        head_id = await HouseholdRepo(self._conn).resolve_head_id(customer_id)
        u_cols = await user_columns(self._conn)
        otp_sel = ", require_delivery_otp" if "require_delivery_otp" in u_cols else ""
        off_sel = ", is_offline_customer" if "is_offline_customer" in u_cols else ""
        urow = (await self._conn.execute(
            f"SELECT id, name, phone, assigned_vendor_id{otp_sel}{off_sel} FROM users WHERE id = ?",  # noqa: S608
            (head_id,),
        )).fetchone()
        if urow is None:
            raise NotFoundError("Customer not found.", {"customer_id": customer_id})
        if str(urow["assigned_vendor_id"] or "") != vendor_id:
            # Allow if customer has a stop on any route belonging to this vendor
            has_stop = (await self._conn.execute(
                "SELECT 1 FROM stops s JOIN routes r ON r.id = s.route_id"
                " WHERE r.vendor_id = ? AND s.customer_id = ? LIMIT 1",
                (vendor_id, head_id),
            )).fetchone()
            if has_stop is None:
                raise NotFoundError("Customer not found.", {"customer_id": customer_id})

        arow = (await self._conn.execute(
            "SELECT id, formatted, landmark, pincode, lat, lng FROM addresses"
            " WHERE user_id = ? ORDER BY rowid DESC LIMIT 1",
            (head_id,),
        )).fetchone()
        lrow = (await self._conn.execute(
            "SELECT held, dues FROM ledger WHERE customer_id = ?",
            (head_id,),
        )).fetchone()
        srow = (await self._conn.execute(
            "SELECT id, schedule_type, qty, status, billing_mode FROM subscriptions"
            " WHERE user_id = ? ORDER BY created_at DESC LIMIT 1",
            (head_id,),
        )).fetchone()

        lim = max(1, min(int(limit), 50))
        s_cols = await stop_columns(self._conn)
        rid_sel = ", ru.name AS rider_name, ru.phone AS rider_phone" if "rider_id" in s_cols else ", NULL AS rider_name, NULL AS rider_phone"
        rid_join = " LEFT JOIN users ru ON ru.id = s.rider_id" if "rider_id" in s_cols else ""
        fr_sel = ", s.failure_reason" if "failure_reason" in s_cols else ", NULL AS failure_reason"

        stop_rows = (await self._conn.execute(
            f"SELECT s.id AS stop_id, s.order_id, s.status AS stop_status, s.synced_at,"  # noqa: S608
            f" s.fulls_exp, s.empties_exp, s.triple, r.date AS route_date{fr_sel}{rid_sel},"
            " o.state AS order_state, o.total, o.payment_mode, o.payment_status,"
            " o.window_start, o.items AS order_items, o.created_at AS order_created_at"
            " FROM stops s"
            " JOIN routes r ON r.id = s.route_id"
            " LEFT JOIN orders o ON o.id = s.order_id"
            f"{rid_join}"
            " WHERE s.customer_id = ? AND r.vendor_id = ?"
            " ORDER BY COALESCE(s.synced_at, o.created_at, r.date) DESC LIMIT ?",
            (head_id, vendor_id, lim),
        )).fetchall()

        history: list[dict] = []
        for sr in stop_rows:
            d = dict(sr)
            try:
                triple = json.loads(d["triple"]) if d.get("triple") else {}
            except (TypeError, ValueError):
                triple = {}
            pod = triple.get("pod") if isinstance(triple.get("pod"), dict) else {}
            qty = int(pod.get("fulls_given") if pod.get("fulls_given") is not None else (d.get("fulls_exp") or 1))
            empties = int(pod.get("empties_count") if pod.get("empties_count") is not None else (d.get("empties_exp") or 0))
            cash = int(pod.get("cash") or triple.get("cash") or 0)
            history.append({
                "stop_id": d["stop_id"],
                "order_id": d.get("order_id"),
                "date": d.get("route_date") or str(d.get("window_start") or "")[:10],
                "status": d.get("order_state") or d.get("stop_status") or "pending",
                "stop_status": d.get("stop_status") or "pending",
                "qty": qty,
                "empties": empties,
                "total_paise": int(d.get("total") or cash),
                "cash_collected_paise": cash,
                "payment_mode": d.get("payment_mode") or "cod",
                "payment_status": d.get("payment_status") or "unpaid",
                "delivered_at": d.get("synced_at") or pod.get("completed_at"),
                "rider_name": d.get("rider_name") or "",
                "rider_phone": d.get("rider_phone") or "",
                "failure_reason": d.get("failure_reason") or "",
                "items": _parse_items(d.get("order_items")),
            })

        addr_lat = float(arow["lat"]) if arow and arow["lat"] is not None else None
        addr_lng = float(arow["lng"]) if arow and arow["lng"] is not None else None
        if addr_lat == 0.0 and addr_lng == 0.0:
            addr_lat = addr_lng = None

        return {
            "customer": {
                "id": head_id,
                "name": urow["name"] or "Customer",
                "phone": urow["phone"] or "",
                "require_delivery_otp": (
                    bool(int(urow["require_delivery_otp"]))
                    if "require_delivery_otp" in u_cols and urow["require_delivery_otp"] is not None
                    else True
                ),
                "address": (arow["formatted"] if arow else "") or "",
                "landmark": (arow["landmark"] if arow else "") or "",
                "pincode": (arow["pincode"] if arow else "") or "",
                "lat": addr_lat,
                "lng": addr_lng,
            },
            "ledger": {
                "held": max(0, int(lrow["held"] or 0)) if lrow else 0,
                "dues": max(0, int(lrow["dues"] or 0)) if lrow else 0,
            },
            "subscription": dict(srow) if srow is not None else None,
            "orders": history,
        }

    async def update_customer_pin(self, vendor_id: str, customer_id: str, lat: float, lng: float) -> dict:
        """Update customer's latest address coordinates (vendor/rider doorstep pin)."""
        from app.repositories.household_repo import HouseholdRepo  # noqa: PLC0415

        if not (-90.0 <= lat <= 90.0 and -180.0 <= lng <= 180.0) or (abs(lat) < 0.0001 and abs(lng) < 0.0001):
            raise ValidationError("Valid GPS coordinates required.", {"lat": lat, "lng": lng})
        head_id = await HouseholdRepo(self._conn).resolve_head_id(customer_id)
        urow = (await self._conn.execute(
            "SELECT assigned_vendor_id FROM users WHERE id = ?",
            (head_id,),
        )).fetchone()
        if urow is None or str(urow["assigned_vendor_id"] or "") != vendor_id:
            has_stop = (await self._conn.execute(
                "SELECT 1 FROM stops s JOIN routes r ON r.id = s.route_id"
                " WHERE r.vendor_id = ? AND s.customer_id = ? LIMIT 1",
                (vendor_id, head_id),
            )).fetchone()
            if has_stop is None:
                raise NotFoundError("Customer not found.", {"customer_id": customer_id})

        arow = (await self._conn.execute(
            "SELECT id FROM addresses WHERE user_id = ? ORDER BY rowid DESC LIMIT 1",
            (head_id,),
        )).fetchone()
        if arow is None:
            raise NotFoundError("Customer has no address to pin.", {"customer_id": customer_id})
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE addresses SET lat = ?, lng = ? WHERE id = ?",
                (float(lat), float(lng), arow["id"]),
            )
            self._conn.commit()
        return {"customer_id": head_id, "address_id": arow["id"], "lat": float(lat), "lng": float(lng)}
