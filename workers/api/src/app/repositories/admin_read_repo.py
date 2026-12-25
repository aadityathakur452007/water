"""Admin-panel read repository (F-SA super-admin panel, contract §3/§4.11).

Read-only SQL aggregates that power the super-admin web panel. Deliberately
separate from ``user_repo``/``order_repo`` — those are shared with the Flutter
apps and must not gain admin-only queries (zero regression surface). Money is
integer paise; clocks ISO-8601 UTC TEXT (substr(x,1,10) = calendar day).
Every query is parameterized (ssdlc); cursor paging uses ``rowid`` (stable in
SQLite/D1, single-writer semantics keep it monotonic for reads).

Async (Phase-B T2): methods await the shared facade (D1 in prod, sqlite
locally) — call shapes are otherwise unchanged. Business days are IST
(`date(x, '+330 minutes')`), never UTC.
"""

from __future__ import annotations

import sqlite3

from app.core.time_utils import ist_today_iso as ist_today
from app.db_d1 import AsyncSqliteConn, D1Conn

Conn = D1Conn | AsyncSqliteConn

IST_OFFSET_MINUTES = 330  # business days are IST (UTC+5:30), not UTC


def _page(rows: list[sqlite3.Row], limit: int) -> tuple[list[dict], str]:
    """Cursor page: fetch limit+1, next_cursor = rowid of the extra row."""
    has_more = len(rows) > limit
    rows = rows[:limit]
    data = [dict(r) for r in rows]
    next_cursor = str(rows[-1]["_rowid"]) if has_more and rows else ""
    return data, next_cursor


class AdminReadRepo:
    """Data access for the super-admin panel (reads only — writes stay in services)."""

    def __init__(self, conn: Conn):
        self._conn = conn

    # -- overview metrics (GET /admin/metrics/overview) -----------------------

    async def daily_series(self, since_day: str) -> list[dict]:
        import datetime as _dt

        utc_floor = (_dt.date.fromisoformat(since_day) - _dt.timedelta(days=1)).isoformat()
        rows = (
            await self._conn.execute(
                "SELECT date(created_at, '+330 minutes') AS day,"
                " COUNT(*) AS orders,"
                " COALESCE(SUM(total), 0) AS gmv_paise,"
                " SUM(CASE WHEN state = 'delivered' THEN 1 ELSE 0 END) AS delivered,"
                " SUM(CASE WHEN state = 'cancelled' THEN 1 ELSE 0 END) AS cancelled,"
                " SUM(CASE WHEN state = 'failed' THEN 1 ELSE 0 END) AS failed,"
                " SUM(CASE WHEN payment_mode = 'upi' THEN 1 ELSE 0 END) AS upi_orders,"
                " SUM(CASE WHEN payment_mode = 'cod' THEN 1 ELSE 0 END) AS cod_orders"
                " FROM orders WHERE created_at >= ? AND date(created_at, '+330 minutes') >= ?"
                " GROUP BY day ORDER BY day",
                (utc_floor, since_day),
            )
        ).fetchall()
        return [dict(r) for r in rows]

    async def on_time_series(self, since_day: str) -> list[dict]:
        """Delivered orders vs on-time (delivered event <= window_end) per day."""
        import datetime as _dt

        utc_floor = (_dt.date.fromisoformat(since_day) - _dt.timedelta(days=1)).isoformat()
        rows = (
            await self._conn.execute(
                "SELECT date(o.created_at, '+330 minutes') AS day,"
                " COUNT(*) AS delivered,"
                " SUM(CASE WHEN e.created_at <= CASE WHEN o.window_end > ''"
                "     THEN o.window_end ELSE o.window_start END THEN 1 ELSE 0 END) AS on_time"
                " FROM order_events e JOIN orders o ON o.id = e.order_id"
                " WHERE e.to_state = 'delivered' AND o.created_at >= ? AND date(o.created_at, '+330 minutes') >= ?"
                " GROUP BY day ORDER BY day",
                (utc_floor, since_day),
            )
        ).fetchall()
        return [dict(r) for r in rows]

    async def money_totals(self) -> dict:
        res_led, res_pay, res_col = await self._conn.batch([
            (
                "SELECT COALESCE(SUM(held), 0) AS jars_held,"
                " COALESCE(SUM(deposit_paid - deposit_refunded), 0) AS deposit_liability_paise,"
                " COALESCE(SUM(dues), 0) AS dues_paise"
                " FROM ledger",
                (),
            ),
            (
                "SELECT COALESCE(SUM(CASE WHEN status = 'paid' THEN net ELSE 0 END), 0) AS paid_paise,"
                " COALESCE(SUM(CASE WHEN status != 'paid' THEN net ELSE 0 END), 0) AS pending_paise"
                " FROM payouts",
                (),
            ),
            (
                "SELECT COALESCE(SUM(CASE WHEN method = 'upi' THEN amount ELSE 0 END), 0) AS upi_paise,"
                " COALESCE(SUM(CASE WHEN method = 'cod' THEN amount ELSE 0 END), 0) AS cod_paise"
                " FROM payments WHERE status = 'paid'",
                (),
            ),
        ])
        ledger = res_led.fetchone()
        payouts = res_pay.fetchone()
        collected = res_col.fetchone()
        return {
            "jars_held": int(ledger["jars_held"]),
            "deposit_liability_paise": int(ledger["deposit_liability_paise"]),
            "dues_paise": int(ledger["dues_paise"]),
            "payouts_paid_paise": int(payouts["paid_paise"]),
            "payouts_pending_paise": int(payouts["pending_paise"]),
            "collected_upi_paise": int(collected["upi_paise"]),
            "collected_cod_paise": int(collected["cod_paise"]),
        }

    # -- directories -----------------------------------------------------------

    async def users_page(
        self,
        *,
        query: str,
        role: str,
        suspended: int | None,
        source: str = "",
        vendor_id: str = "",
        limit: int,
        cursor: int,
    ) -> tuple[list[dict], str]:
        from app.db_schema import user_columns  # noqa: PLC0415

        u_cols = await user_columns(self._conn)
        has_assigned = "assigned_vendor_id" in u_cols
        has_offline = "is_offline_customer" in u_cols
        has_origin = "created_via" in u_cols and "created_by_vendor_id" in u_cols
        has_deleted = "deleted_at" in u_cols  # 055 tombstones

        where, args = [], []
        if has_deleted:  # default list hides gone accounts; source=deleted shows only them
            if source == "deleted":
                where.append("(u.deleted_at IS NOT NULL AND u.deleted_at != '')")
            else:
                where.append("(u.deleted_at IS NULL OR u.deleted_at = '')")
        if query:
            where.append("(u.phone LIKE ? OR u.name LIKE ? OR u.id = ?)")
            like = f"%{query}%"
            args.extend([like, like, query])
        if role:
            where.append("u.role = ?")
            args.append(role)
        if suspended is not None:
            where.append("u.suspended = ?")
            args.append(suspended)
        if source == "vendor":
            where.append("u.role = 'user'")
            if has_origin:
                where.append("u.created_via = 'vendor'")
            elif has_offline:
                where.append("u.is_offline_customer = 1")
            else:
                where.append("1 = 0")
        elif source == "app":
            where.append("u.role = 'user'")
            if has_origin:
                where.append("(u.created_via IS NULL OR u.created_via = 'app')")
            elif has_offline:
                where.append("COALESCE(u.is_offline_customer, 0) = 0")
        if vendor_id:
            if has_origin and has_assigned:
                where.append("(u.assigned_vendor_id = ? OR u.created_by_vendor_id = ?)")
                args.extend([vendor_id, vendor_id])
            elif has_assigned:
                where.append("u.assigned_vendor_id = ?")
                args.append(vendor_id)
        if cursor > 0:
            where.append("u.rowid < ?")
            args.append(cursor)
        clause = ("WHERE " + " AND ".join(where)) if where else ""

        assigned_sel = (
            "u.assigned_vendor_id,"
            " (SELECT name FROM users WHERE id = u.assigned_vendor_id) AS assigned_vendor_name"
            if has_assigned
            else "NULL AS assigned_vendor_id, NULL AS assigned_vendor_name"
        )
        off_sel = "u.is_offline_customer" if has_offline else "0 AS is_offline_customer"
        orig_sel = (
            "u.created_via, u.created_by_vendor_id,"
            " (SELECT name FROM users WHERE id = u.created_by_vendor_id) AS created_by_vendor_name"
            if has_origin
            else "'app' AS created_via, NULL AS created_by_vendor_id, NULL AS created_by_vendor_name"
        )
        del_sel = (
            "u.deleted_at, u.deleted_earnings_paise, u.deleted_orders"
            if has_deleted
            else "NULL AS deleted_at, 0 AS deleted_earnings_paise, 0 AS deleted_orders"
        )
        rows = (
            await self._conn.execute(
                f"SELECT u.id, u.phone, u.name, u.role, u.kyc_status, u.suspended,"  # noqa: S608
                f" u.suspended_reason, u.suspended_at, u.created_at, {assigned_sel},"
                f" {off_sel}, {orig_sel}, {del_sel}, u.rowid AS _rowid"
                f" FROM users u {clause} ORDER BY u.rowid DESC LIMIT ?",
                (*args, limit + 1),
            )
        ).fetchall()
        items, next_cursor = _page(rows, limit)
        if items:
            try:
                from app.repositories.customer_rate_repo import ensure_rates_table  # noqa: PLC0415

                await ensure_rates_table(self._conn)
                rrows = (await self._conn.execute(
                    "SELECT vendor_id, customer_id, refill_paise, container_paise FROM vendor_customer_rates"
                )).fetchall()
                rates_map = {
                    (str(r["vendor_id"]), str(r["customer_id"])): (
                        int(r["refill_paise"]), int(r["container_paise"]),
                    )
                    for r in rrows
                }
                for it in items:
                    vid = str(it.get("assigned_vendor_id") or "")
                    cid = str(it.get("id") or "")
                    pair = rates_map.get((vid, cid))
                    if pair is not None:
                        it["custom_refill_paise"] = pair[0]
                        it["custom_container_paise"] = pair[1]
            except Exception:
                pass
        return items, next_cursor

    async def user_detail(self, user_id: str) -> dict | None:
        from app.db_schema import user_columns  # noqa: PLC0415

        u_cols = await user_columns(self._conn)
        has_assigned = "assigned_vendor_id" in u_cols
        has_offline = "is_offline_customer" in u_cols
        has_origin = "created_via" in u_cols and "created_by_vendor_id" in u_cols
        assigned_sel = (
            "assigned_vendor_id,"
            " (SELECT name FROM users v WHERE v.id = users.assigned_vendor_id) AS assigned_vendor_name"
            if has_assigned
            else "NULL AS assigned_vendor_id, NULL AS assigned_vendor_name"
        )
        off_sel = "is_offline_customer" if has_offline else "0 AS is_offline_customer"
        orig_sel = (
            "created_via, created_by_vendor_id,"
            " (SELECT name FROM users v WHERE v.id = users.created_by_vendor_id) AS created_by_vendor_name"
            if has_origin
            else "'app' AS created_via, NULL AS created_by_vendor_id, NULL AS created_by_vendor_name"
        )
        del_sel = (
            "deleted_at, deleted_earnings_paise, deleted_orders"
            if "deleted_at" in u_cols
            else "NULL AS deleted_at, 0 AS deleted_earnings_paise, 0 AS deleted_orders"
        )
        user = (
            await self._conn.execute(
                f"SELECT id, phone, firebase_uid, name, role, language, kyc_status, suspended,"  # noqa: S608
                f" suspended_reason, suspended_by, suspended_at, created_at, {assigned_sel},"
                f" {off_sel}, {orig_sel}, {del_sel} FROM users WHERE id = ?",
                (user_id,),
            )
        ).fetchone()
        if user is None:
            return None
        # Consolidated query: reduces 6 D1/Pyodide round-trips to 1, preventing CPU timeout.
        agg = (
            await self._conn.execute(
                "SELECT "
                "  (SELECT COUNT(*) FROM orders WHERE user_id = ?) AS orders_count,"
                "  (SELECT COALESCE(SUM(total), 0) FROM orders WHERE user_id = ?) AS spend_paise,"
                "  (SELECT MAX(created_at) FROM orders WHERE user_id = ?) AS last_order_at,"
                "  (SELECT held FROM ledger WHERE customer_id = ?) AS held,"
                "  (SELECT deposit_paid FROM ledger WHERE customer_id = ?) AS deposit_paid,"
                "  (SELECT deposit_refunded FROM ledger WHERE customer_id = ?) AS deposit_refunded,"
                "  (SELECT dues FROM ledger WHERE customer_id = ?) AS dues,"
                "  (SELECT COUNT(*) FROM sessions WHERE user_id = ? AND revoked_at IS NULL) AS active_sessions,"
                "  (SELECT COUNT(*) FROM device_tokens WHERE user_id = ?) AS devices,"
                "  (SELECT COUNT(*) FROM strikes WHERE subject_id = ? AND cleared_at IS NULL) AS open_strikes",
                (user_id, user_id, user_id, user_id, user_id, user_id, user_id, user_id, user_id, user_id),
            )
        ).fetchone() or {}
        o_cols = await order_columns(self._conn) if "order_columns" in globals() else set()
        try:
            from app.db_schema import order_columns as _oc  # noqa: PLC0415

            o_cols = await _oc(self._conn)
        except Exception:
            o_cols = set()
        actor_sel = (
            ", o.actor_user_id, (SELECT au.name FROM users au WHERE au.id = o.actor_user_id) AS actor_name"
            if "actor_user_id" in o_cols
            else ", NULL AS actor_user_id, NULL AS actor_name"
        )
        recent = (
            await self._conn.execute(
                f"SELECT o.id, o.total, o.state, o.payment_status, o.created_at{actor_sel}"  # noqa: S608
                " FROM orders o WHERE o.user_id = ? ORDER BY o.created_at DESC LIMIT 10",
                (user_id,),
            )
        ).fetchall()
        household_info = None
        try:
            from app.repositories.household_repo import HouseholdRepo  # noqa: PLC0415
            from app.services.household_service import HouseholdService  # noqa: PLC0415

            hh_summary = await HouseholdService(self._conn).summary_for_actor(user_id)
            if hh_summary is not None:
                hh_own = await HouseholdRepo(self._conn).get_household_by_head(user_id)
                members = (
                    await HouseholdRepo(self._conn).list_members(str(hh_own["id"]))
                    if hh_own is not None
                    else []
                )
                household_info = {
                    **hh_summary,
                    "members": [
                        {
                            "id": str(m["id"]),
                            "member_user_id": m.get("member_user_id"),
                            "name": m.get("member_name") or "",
                            "phone": str(m["invited_phone"]),
                            "role": str(m["role"]),
                            "status": str(m["status"]),
                            "created_at": m.get("created_at"),
                            "accepted_at": m.get("accepted_at"),
                        }
                        for m in members
                    ],
                }
        except Exception:
            household_info = None
        held = agg.get("held")
        ledger_present = held is not None
        from app.repositories.customer_rate_repo import resolve_customer_pricing  # noqa: PLC0415

        pricing_info = await resolve_customer_pricing(self._conn, user_id)
        return {
            "user": dict(user),
            "pricing": pricing_info,
            "orders_count": int(agg.get("orders_count") or 0),
            "spend_paise": int(agg.get("spend_paise") or 0),
            "last_order_at": agg.get("last_order_at"),
            "ledger": {
                "held": int(agg.get("held") or 0),
                "deposit_paid": int(agg.get("deposit_paid") or 0),
                "deposit_refunded": int(agg.get("deposit_refunded") or 0),
                "dues": int(agg.get("dues") or 0),
            } if ledger_present else {"held": 0, "deposit_paid": 0, "deposit_refunded": 0, "dues": 0},
            "active_sessions": int(agg.get("active_sessions") or 0),
            "devices": int(agg.get("devices") or 0),
            "open_strikes": int(agg.get("open_strikes") or 0),
            "recent_orders": [dict(r) for r in recent],
            "household": household_info,
        }

    async def vendor_detail(self, vendor_id: str) -> dict | None:
        from app.db_schema import (  # noqa: PLC0415
            user_columns,
            vendor_counter_sales_columns,
            vendor_customer_rates_columns,
        )

        u_cols = await user_columns(self._conn)
        has_assigned = "assigned_vendor_id" in u_cols
        has_offline = "is_offline_customer" in u_cols
        has_origin = "created_via" in u_cols and "created_by_vendor_id" in u_cols
        has_archived = "is_archived" in u_cols
        has_rates = await vendor_customer_rates_columns(self._conn)
        has_counter = bool(await vendor_counter_sales_columns(self._conn))

        stmts: list[tuple[str, tuple]] = [
            (
                "SELECT id, phone, name, role, kyc_status, suspended, suspended_reason,"
                " suspended_at, created_at FROM users WHERE id = ?",
                (vendor_id,),
            ),
            (
                "SELECT * FROM vendor_profile WHERE user_id = ?",
                (vendor_id,),
            ),
            (
                "SELECT z.id, z.name, vz.priority FROM vendor_zones vz"
                " JOIN zones z ON z.id = vz.zone_id WHERE vz.vendor_id = ?",
                (vendor_id,),
            ),
            (
                "SELECT COUNT(*) AS stops_done, COALESCE(SUM(fulls_exp), 0) AS jars_out"
                " FROM stops WHERE status = 'done' AND route_id IN"
                " (SELECT id FROM routes WHERE vendor_id = ?)",
                (vendor_id,),
            ),
            (
                "SELECT id, period, stops_done, gross_fee, deductions, net, status, created_at"
                " FROM payouts WHERE vendor_id = ? ORDER BY created_at DESC LIMIT 10",
                (vendor_id,),
            ),
            (
                "SELECT id, kind, severity, note, created_at FROM strikes"
                " WHERE subject_id = ? ORDER BY created_at DESC LIMIT 10",
                (vendor_id,),
            ),
            # ADR-292: per-vendor 30d series for admin charts (index-backed:
            # idx_routes_vendor_date + idx_vcs_vendor_date), same batch.
            (
                "SELECT r.date AS d, COUNT(*) AS stops,"
                " COALESCE(SUM(s.fulls_exp), 0) AS jars"
                " FROM stops s JOIN routes r ON r.id = s.route_id"
                " WHERE r.vendor_id = ? AND s.status = 'done'"
                " AND r.date >= date('now', '-29 days')"
                " GROUP BY r.date ORDER BY r.date",
                (vendor_id,),
            ),
        ]
        if has_counter:
            stmts.append((
                "SELECT sale_date AS d, COALESCE(SUM(qty), 0) AS jars,"
                " COALESCE(SUM(cash_paise), 0) AS cash_paise,"
                " COALESCE(SUM(upi_paise), 0) AS upi_paise"
                " FROM vendor_counter_sales"
                " WHERE vendor_id = ? AND sale_date >= date('now', '-29 days')"
                " GROUP BY sale_date ORDER BY sale_date",
                (vendor_id,),
            ))
        if has_assigned:
            arch_filter = " AND COALESCE(u.is_archived, 0) = 0" if has_archived else ""
            off_sel = "COALESCE(u.is_offline_customer, 0) AS is_offline_customer" if has_offline else "0 AS is_offline_customer"
            orig_sel = (
                "COALESCE(u.created_via, 'app') AS created_via, u.created_by_vendor_id"
                if has_origin
                else "'app' AS created_via, NULL AS created_by_vendor_id"
            )
            where_vendor = (
                "(u.assigned_vendor_id = ? OR u.created_by_vendor_id = ?)"
                if has_origin
                else "u.assigned_vendor_id = ?"
            )
            where_args: tuple[object, ...] = (vendor_id, vendor_id) if has_origin else (vendor_id,)
            rate_join = (
                " LEFT JOIN vendor_customer_rates r ON r.vendor_id = ? AND r.customer_id = u.id"
                if has_rates
                else ""
            )
            adm_sel = (
                ", r.admin_margin_paise AS custom_admin_margin_paise"
                if ("admin_margin_paise" in has_rates)
                else ", NULL AS custom_admin_margin_paise"
            )
            rate_sel = (
                f", r.refill_paise AS custom_refill_paise, r.container_paise AS custom_container_paise{adm_sel}"
                if has_rates
                else ", NULL AS custom_refill_paise, NULL AS custom_container_paise, NULL AS custom_admin_margin_paise"
            )
            cust_args: tuple[object, ...] = (vendor_id, *where_args) if has_rates else where_args
            stmts.append((
                f"SELECT u.id, u.name, u.phone, u.suspended, u.created_at, u.assigned_vendor_id,"  # noqa: S608
                f" {off_sel}, {orig_sel}, COALESCE(l.held, 0) AS held, COALESCE(l.dues, 0) AS dues{rate_sel}"
                f" FROM users u LEFT JOIN ledger l ON l.customer_id = u.id{rate_join}"
                f" WHERE u.role = 'user'{arch_filter} AND {where_vendor}"
                " ORDER BY u.created_at DESC LIMIT 200",
                cust_args,
            ))

        results = await self._conn.batch(stmts)
        user = results[0].fetchone()
        if user is None:
            return None
        profile = results[1].fetchone()
        zones = results[2].fetchall()
        stops = results[3].fetchone() or {"stops_done": 0, "jars_out": 0}
        payouts = results[4].fetchall()
        strikes = results[5].fetchall()
        route_series = results[6].fetchall()
        counter_idx = 7 if has_counter else None
        cust_idx = (8 if has_counter else 7) if has_assigned else None
        raw_customers = results[cust_idx].fetchall() if cust_idx is not None and len(results) > cust_idx else []

        series_by_date: dict[str, dict] = {}
        for r in route_series:
            d = str(r["d"] or "")[:10]
            if d:
                series_by_date[d] = {
                    "date": d,
                    "stops": int(r["stops"] or 0),
                    "jars": int(r["jars"] or 0),
                    "counter_jars": 0,
                    "cash_paise": 0,
                    "upi_paise": 0,
                }
        if counter_idx is not None and len(results) > counter_idx:
            for r in results[counter_idx].fetchall():
                d = str(r["d"] or "")[:10]
                if not d:
                    continue
                row = series_by_date.setdefault(d, {
                    "date": d, "stops": 0, "jars": 0,
                    "counter_jars": 0, "cash_paise": 0, "upi_paise": 0,
                })
                row["counter_jars"] += int(r["jars"] or 0)
                row["cash_paise"] += int(r["cash_paise"] or 0)
                row["upi_paise"] += int(r["upi_paise"] or 0)
        daily_series = [series_by_date[d] for d in sorted(series_by_date)]
        customers = []
        vendor_entered = vendor_offline = vendor_claimed = app_assigned = 0
        for c in raw_customers:
            row = dict(c)
            cv = str(row.get("created_via") or "app")
            is_off = bool(int(row.get("is_offline_customer") or 0))
            is_vc = cv == "vendor"
            row["is_offline_customer"] = is_off
            row["is_vendor_created"] = is_vc
            if is_vc:
                vendor_entered += 1
                if is_off:
                    vendor_offline += 1
                else:
                    vendor_claimed += 1
            else:
                app_assigned += 1
            customers.append(row)
        from app.repositories.customer_rate_repo import default_vendor_pricing  # noqa: PLC0415

        def_buy, def_sell, _ = await default_vendor_pricing(self._conn)
        prof_dict = dict(profile) if profile else None
        if prof_dict is not None:
            buy = int(prof_dict["vendor_buy_paise"]) if prof_dict.get("vendor_buy_paise") is not None else def_buy
            sell = int(prof_dict["customer_sell_paise"]) if prof_dict.get("customer_sell_paise") is not None else def_sell
            vcm = (
                int(prof_dict["vendor_customer_margin_paise"])
                if prof_dict.get("vendor_customer_margin_paise") is not None
                else 0
            )
            prof_dict["vendor_buy_paise"] = buy
            prof_dict["customer_sell_paise"] = sell
            prof_dict["margin_paise"] = max(0, sell - buy)
            prof_dict["vendor_customer_margin_paise"] = vcm
            for row in customers:
                is_vc = bool(row.get("is_vendor_created"))
                if is_vc:
                    c_sell = int(row["custom_container_paise"]) if row.get("custom_container_paise") is not None else sell
                    c_adm = int(row["custom_admin_margin_paise"]) if row.get("custom_admin_margin_paise") is not None else None
                    eff_m = max(0, min(c_sell, c_adm if c_adm is not None else vcm))
                    row["effective_sell_paise"] = c_sell
                    row["effective_margin_paise"] = eff_m
                else:
                    row["effective_sell_paise"] = sell
                    row["effective_margin_paise"] = max(0, sell - buy)
        return {
            "vendor": dict(user),
            "profile": prof_dict,
            "zones": [dict(z) for z in zones],
            "stops_done": int(stops.get("stops_done") or 0),
            "jars_delivered": int(stops.get("jars_out") or 0),
            "payouts": [dict(p) for p in payouts],
            "strikes": [dict(s) for s in strikes],
            "customers": customers,
            "customer_summary": {
                "total": len(customers),
                "vendor_entered": vendor_entered,
                "vendor_offline": vendor_offline,
                "vendor_claimed": vendor_claimed,
                "app_assigned": app_assigned,
            },
            "daily_series": daily_series,
        }

    # -- money surfaces ----------------------------------------------------------

    async def payments_page(
        self, *, status: str, method: str, query: str, limit: int, cursor: int
    ) -> tuple[list[dict], str]:
        where, args = [], []
        if status:
            where.append("p.status = ?")
            args.append(status)
        if method:
            where.append("p.method = ?")
            args.append(method)
        if query:
            # Server-driven search (the UI must send this, never filter a page).
            like = f"%{query}%"
            where.append("(p.provider_ref LIKE ? OR p.order_id LIKE ?"
                         " OR u.phone LIKE ? OR u.name LIKE ?)")
            args.extend([like, like, like, like])
        if cursor > 0:
            where.append("p.rowid < ?")
            args.append(cursor)
        clause = ("WHERE " + " AND ".join(where)) if where else ""
        rows = (
            await self._conn.execute(
                "SELECT p.id, p.order_id, p.user_id, p.amount, p.method, p.provider_ref,"
                " p.status, p.created_at, p.verified_at, p.rowid AS _rowid,"
                " o.state AS order_state, o.payment_status AS order_payment_status,"
                " u.name AS user_name, u.phone AS user_phone"
                " FROM payments p"
                " LEFT JOIN orders o ON o.id = p.order_id"
                " LEFT JOIN users u ON u.id = p.user_id"
                f" {clause} ORDER BY p.rowid DESC LIMIT ?",
                (*args, limit + 1),
            )
        ).fetchall()
        items, next_cursor = _page(rows, limit)
        if items:
            try:
                from app.repositories.customer_rate_repo import ensure_rates_table  # noqa: PLC0415

                await ensure_rates_table(self._conn)
                rrows = (await self._conn.execute(
                    "SELECT vendor_id, customer_id, refill_paise, container_paise FROM vendor_customer_rates"
                )).fetchall()
                rates_map = {
                    (str(r["vendor_id"]), str(r["customer_id"])): (
                        int(r["refill_paise"]), int(r["container_paise"]),
                    )
                    for r in rrows
                }
                for it in items:
                    vid = str(it.get("assigned_vendor_id") or "")
                    cid = str(it.get("id") or "")
                    pair = rates_map.get((vid, cid))
                    if pair is not None:
                        it["custom_refill_paise"] = pair[0]
                        it["custom_container_paise"] = pair[1]
            except Exception:
                pass
        return items, next_cursor

    async def refunds_page(self, *, status: str, limit: int, cursor: int) -> tuple[list[dict], str]:
        where, args = [], []
        if status:
            where.append("rf.status = ?")
            args.append(status)
        if cursor > 0:
            where.append("rf.rowid < ?")
            args.append(cursor)
        clause = ("WHERE " + " AND ".join(where)) if where else ""
        rows = (
            await self._conn.execute(
                "SELECT rf.id, rf.order_id, rf.subscription_id, rf.payment_id, rf.amount,"
                " rf.method, rf.upi_id, rf.status, rf.claimed_by, rf.created_at, rf.done_at,"
                " rf.rowid AS _rowid,"
                " u.name AS user_name, u.phone AS user_phone"
                " FROM refunds rf"
                " LEFT JOIN payments pay ON pay.id = rf.payment_id"
                " LEFT JOIN orders o ON o.id = rf.order_id"
                " LEFT JOIN subscriptions s ON s.id = rf.subscription_id"
                " LEFT JOIN users u ON u.id = COALESCE(o.user_id, s.user_id)"
                f" {clause} ORDER BY rf.rowid DESC LIMIT ?",
                (*args, limit + 1),
            )
        ).fetchall()
        items, next_cursor = _page(rows, limit)
        if items:
            try:
                from app.repositories.customer_rate_repo import ensure_rates_table  # noqa: PLC0415

                await ensure_rates_table(self._conn)
                rrows = (await self._conn.execute(
                    "SELECT vendor_id, customer_id, refill_paise, container_paise FROM vendor_customer_rates"
                )).fetchall()
                rates_map = {
                    (str(r["vendor_id"]), str(r["customer_id"])): (
                        int(r["refill_paise"]), int(r["container_paise"]),
                    )
                    for r in rrows
                }
                for it in items:
                    vid = str(it.get("assigned_vendor_id") or "")
                    cid = str(it.get("id") or "")
                    pair = rates_map.get((vid, cid))
                    if pair is not None:
                        it["custom_refill_paise"] = pair[0]
                        it["custom_container_paise"] = pair[1]
            except Exception:
                pass
        return items, next_cursor

    async def ledger_page(self, *, limit: int, cursor: int) -> tuple[list[dict], str]:
        where, args = [], []
        if cursor > 0:
            where.append("l.rowid < ?")
            args.append(cursor)
        clause = ("WHERE " + " AND ".join(where)) if where else ""
        rows = (
            await self._conn.execute(
                "SELECT l.customer_id, l.held, l.deposit_paid, l.deposit_refunded, l.dues,"
                " l.rowid AS _rowid, u.name AS customer_name, u.phone AS customer_phone"
                " FROM ledger l LEFT JOIN users u ON u.id = l.customer_id"
                f" {clause} ORDER BY l.rowid DESC LIMIT ?",
                (*args, limit + 1),
            )
        ).fetchall()
        items, next_cursor = _page(rows, limit)
        if items:
            try:
                from app.repositories.customer_rate_repo import ensure_rates_table  # noqa: PLC0415

                await ensure_rates_table(self._conn)
                rrows = (await self._conn.execute(
                    "SELECT vendor_id, customer_id, refill_paise, container_paise FROM vendor_customer_rates"
                )).fetchall()
                rates_map = {
                    (str(r["vendor_id"]), str(r["customer_id"])): (
                        int(r["refill_paise"]), int(r["container_paise"]),
                    )
                    for r in rrows
                }
                for it in items:
                    vid = str(it.get("assigned_vendor_id") or "")
                    cid = str(it.get("id") or "")
                    pair = rates_map.get((vid, cid))
                    if pair is not None:
                        it["custom_refill_paise"] = pair[0]
                        it["custom_container_paise"] = pair[1]
            except Exception:
                pass
        return items, next_cursor
