"""Tracking repository — parameterized D1/SQLite persistence for live rider tracking."""

from __future__ import annotations

import sqlite3
from typing import Any

from app.core.time_utils import ist_today_iso, utc_now_iso
from app.db import WRITE_LOCK
from app.db_d1 import AsyncSqliteConn, D1Conn
from app.db_schema import rider_live_status_columns, rider_profile_columns, stop_columns, user_columns

Conn = D1Conn | AsyncSqliteConn

TRACKING_CONFIG_DEFAULTS: dict[str, str] = {
    "tracking_enabled": "1",
    "tracking_window_start_ist": "05:00",
    "tracking_window_end_ist": "22:00",
    "tracking_post_window_grace_min": "60",
    "tracking_moving_interval_s": "10",
    "tracking_stationary_interval_s": "45",
    "tracking_distance_filter_m": "25",
    "tracking_min_ping_interval_s": "5",
    "tracking_stale_after_s": "120",
    "tracking_offline_after_s": "300",
    "tracking_shard_count": "2",
    "tracking_d1_flush_s": "30",
    "map_tile_style_url": "https://tiles.openfreemap.org/styles/liberty",
    "map_raster_tile_url": "https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png",
}


class TrackingRepo:
    """Data access for ``rider_live_status``, rider eligibility, and tracking config."""

    def __init__(self, conn: Conn):
        self._conn = conn

    async def get_tracking_config(self) -> dict[str, str]:
        cfg = dict(TRACKING_CONFIG_DEFAULTS)
        keys = tuple(cfg.keys())
        ph = ",".join("?" for _ in keys)
        try:
            rows = (
                await self._conn.execute(
                    f"SELECT key, value FROM config WHERE key IN ({ph})",  # noqa: S608
                    keys,
                )
            ).fetchall()
            for r in rows:
                cfg[str(r["key"])] = str(r["value"])
        except sqlite3.OperationalError:
            pass
        return cfg

    async def set_tracking_config(
        self, updates: dict[str, str], updated_by: str, trace_id: str
    ) -> dict[str, str]:
        now = utc_now_iso()
        stmts: list[tuple[str, tuple]] = []
        for k, v in updates.items():
            if k not in TRACKING_CONFIG_DEFAULTS:
                continue
            stmts.append((
                "INSERT INTO config(key, value, effective_from, updated_by, updated_at)"
                " VALUES (?, ?, ?, ?, ?)"
                " ON CONFLICT(key) DO UPDATE SET value = excluded.value,"
                " effective_from = excluded.effective_from,"
                " updated_by = excluded.updated_by, updated_at = excluded.updated_at",
                (k, str(v), now, updated_by, now),
            ))
            stmts.append((
                "INSERT INTO audit_log(actor, action, entity, entity_id, trace_id, created_at)"
                " VALUES (?, ?, ?, ?, ?, ?)",
                (updated_by, "tracking.config.set", "config", k, trace_id, now),
            ))
        if stmts:
            with WRITE_LOCK:
                await self._conn.batch(stmts)
                self._conn.commit()
        return await self.get_tracking_config()

    async def get_rider_context(self, rider_id: str, day: str | None = None) -> dict[str, Any] | None:
        """Load rider identity, vendor, duty status, and today's active stop summary in 1 batch."""
        today = day or ist_today_iso()
        rp_cols = await rider_profile_columns(self._conn)
        st_cols = await stop_columns(self._conn)
        armed_sel = "tracking_armed" if "tracking_armed" in rp_cols else "0 AS tracking_armed"
        has_rider_id = "rider_id" in st_cols

        stmts: list[tuple[str, tuple]] = [
            (
                "SELECT id, name, phone, role, assigned_vendor_id, suspended FROM users WHERE id = ?",
                (rider_id,),
            ),
            (
                f"SELECT duty_status, duty_on, duty_off, {armed_sel} FROM rider_profile WHERE user_id = ?",  # noqa: S608
                (rider_id,),
            ),
        ]
        if has_rider_id:
            # Eligibility consumers need only the count + primary stop
            # (ADR-348 perf): return COUNT(*) + LIMIT 1 instead of every
            # matching pending stop row (no addresses join).
            _pred = (
                "(r.date = ? OR substr(o.window_start, 1, 10) = ?)"
                " AND s.status = 'pending'"
                " AND (s.rider_id = ? OR (s.rider_id IS NULL AND r.vendor_id = "
                "      (SELECT assigned_vendor_id FROM users WHERE id = ?)))"
            )
            stmts.append((
                "SELECT"
                f" (SELECT COUNT(*) FROM stops s JOIN routes r ON r.id = s.route_id"
                f"  LEFT JOIN orders o ON o.id = s.order_id WHERE {_pred}) AS active_stop_count,"
                " s.id AS stop_id, s.order_id AS order_id, s.seq AS seq, s.rider_id AS rider_id"
                " FROM stops s"
                " JOIN routes r ON r.id = s.route_id"
                " LEFT JOIN orders o ON o.id = s.order_id"
                f" WHERE {_pred}"
                " ORDER BY CASE WHEN s.rider_id = ? THEN 0 ELSE 1 END, s.seq ASC LIMIT 50",
                (today, today, rider_id, rider_id,
                 today, today, rider_id, rider_id, rider_id),
            ))

        res = await self._conn.batch(stmts)
        urow = res[0].fetchone()
        if urow is None:
            return None
        prow = res[1].fetchone()
        stop_rows = [dict(r) for r in res[2].fetchall()] if has_rider_id and len(res) > 2 else []
        active_stop_count = int(stop_rows[0].get("active_stop_count") or 0) if stop_rows else 0
        return {
            "user": dict(urow),
            "profile": dict(prow) if prow else None,
            "active_stops": stop_rows,
            "active_stop_count": active_stop_count,
        }

    async def set_tracking_armed(self, rider_id: str, armed: bool) -> None:
        rp_cols = await rider_profile_columns(self._conn)
        if "tracking_armed" not in rp_cols:
            return
        now = utc_now_iso()
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE rider_profile SET tracking_armed = ?, updated_at = ? WHERE user_id = ?",
                (1 if armed else 0, now, rider_id),
            )
            self._conn.commit()

    async def upsert_live_status(self, event: dict[str, Any]) -> None:
        await self.batch_upsert_live_status([event])

    async def batch_upsert_live_status(self, events: list[dict[str, Any]]) -> int:
        if not events:
            return 0
        cols = await rider_live_status_columns(self._conn)
        if not cols:
            return 0
        has_session_col = "session_id" in cols
        now = utc_now_iso()
        stmts: list[tuple[str, tuple]] = []
        for ev in events:
            if has_session_col:
                stmts.append((
                    "INSERT INTO rider_live_status("
                    "rider_id, vendor_id, active_order_id, active_stop_id, lat, lng,"
                    " accuracy_m, heading_deg, speed_mps, tracking_state, connectivity,"
                    " is_mock, battery_pct, last_seq, session_id, device_ts, server_ts, updated_at"
                    ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
                    " ON CONFLICT(rider_id) DO UPDATE SET"
                    " vendor_id = excluded.vendor_id,"
                    " active_order_id = excluded.active_order_id,"
                    " active_stop_id = excluded.active_stop_id,"
                    " lat = excluded.lat,"
                    " lng = excluded.lng,"
                    " accuracy_m = excluded.accuracy_m,"
                    " heading_deg = excluded.heading_deg,"
                    " speed_mps = excluded.speed_mps,"
                    " tracking_state = excluded.tracking_state,"
                    " connectivity = excluded.connectivity,"
                    " is_mock = excluded.is_mock,"
                    " battery_pct = excluded.battery_pct,"
                    " last_seq = CASE"
                    "   WHEN excluded.session_id IS NOT NULL AND excluded.session_id != COALESCE(rider_live_status.session_id, '')"
                    "     THEN excluded.last_seq"
                    "   WHEN excluded.last_seq > rider_live_status.last_seq"
                    "     THEN excluded.last_seq"
                    "   ELSE rider_live_status.last_seq"
                    " END,"
                    " session_id = COALESCE(excluded.session_id, rider_live_status.session_id),"
                    " device_ts = excluded.device_ts,"
                    " server_ts = excluded.server_ts,"
                    " updated_at = excluded.updated_at",
                    (
                        str(ev["rider_id"]),
                        str(ev["vendor_id"]),
                        ev.get("active_order_id"),
                        ev.get("active_stop_id"),
                        float(ev["lat"]),
                        float(ev["lng"]),
                        float(ev.get("accuracy_m") or 0.0),
                        float(ev.get("heading_deg") or 0.0),
                        float(ev.get("speed_mps") or 0.0),
                        str(ev.get("tracking_state") or "transmitting"),
                        str(ev.get("connectivity") or "online"),
                        1 if ev.get("is_mock") else 0,
                        int(event_bp) if (event_bp := ev.get("battery_pct")) is not None else None,
                        int(ev.get("seq") or ev.get("last_seq") or 0),
                        ev.get("session_id"),
                        str(ev.get("device_ts") or now),
                        str(ev.get("server_ts") or now),
                        now,
                    ),
                ))
            else:
                stmts.append((
                    "INSERT INTO rider_live_status("
                    "rider_id, vendor_id, active_order_id, active_stop_id, lat, lng,"
                    " accuracy_m, heading_deg, speed_mps, tracking_state, connectivity,"
                    " is_mock, battery_pct, last_seq, device_ts, server_ts, updated_at"
                    ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
                    " ON CONFLICT(rider_id) DO UPDATE SET"
                    " vendor_id = excluded.vendor_id,"
                    " active_order_id = excluded.active_order_id,"
                    " active_stop_id = excluded.active_stop_id,"
                    " lat = excluded.lat,"
                    " lng = excluded.lng,"
                    " accuracy_m = excluded.accuracy_m,"
                    " heading_deg = excluded.heading_deg,"
                    " speed_mps = excluded.speed_mps,"
                    " tracking_state = excluded.tracking_state,"
                    " connectivity = excluded.connectivity,"
                    " is_mock = excluded.is_mock,"
                    " battery_pct = excluded.battery_pct,"
                    " last_seq = CASE WHEN excluded.last_seq > rider_live_status.last_seq"
                    "           THEN excluded.last_seq ELSE rider_live_status.last_seq END,"
                    " device_ts = excluded.device_ts,"
                    " server_ts = excluded.server_ts,"
                    " updated_at = excluded.updated_at",
                    (
                        str(ev["rider_id"]),
                        str(ev["vendor_id"]),
                        ev.get("active_order_id"),
                        ev.get("active_stop_id"),
                        float(ev["lat"]),
                        float(ev["lng"]),
                        float(ev.get("accuracy_m") or 0.0),
                        float(ev.get("heading_deg") or 0.0),
                        float(ev.get("speed_mps") or 0.0),
                        str(ev.get("tracking_state") or "transmitting"),
                        str(ev.get("connectivity") or "online"),
                        1 if ev.get("is_mock") else 0,
                        int(ev["battery_pct"]) if ev.get("battery_pct") is not None else None,
                        int(ev.get("seq") or ev.get("last_seq") or 0),
                        str(ev.get("device_ts") or now),
                        str(ev.get("server_ts") or now),
                        now,
                    ),
                ))
        with WRITE_LOCK:
            await self._conn.batch(stmts)
            self._conn.commit()
        return len(stmts)

    async def mark_live_status_state(self, rider_id: str, tracking_state: str) -> None:
        """Update live status state on stop/pause without overwriting real coordinates."""
        cols = await rider_live_status_columns(self._conn)
        if not cols:
            return
        now = utc_now_iso()
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE rider_live_status"
                " SET tracking_state = ?, active_order_id = NULL, active_stop_id = NULL,"
                " server_ts = ?, updated_at = ?"
                " WHERE rider_id = ?",
                (tracking_state, now, now, rider_id),
            )
            self._conn.commit()

    async def list_live_riders(
        self,
        *,
        vendor_id: str | None = None,
        zone_id: str | None = None,
        query: str | None = None,
        day: str | None = None,
    ) -> list[dict[str, Any]]:
        """Read active/on-duty riders joined with latest live coordinates & stop counts."""
        today = day or ist_today_iso()
        cols = await rider_live_status_columns(self._conn)
        has_live = bool(cols)
        rp_cols = await rider_profile_columns(self._conn)
        has_rp = bool(rp_cols)

        u_cols = await user_columns(self._conn)
        # suspended/is_archived are NOT NULL DEFAULT 0 (verified prod schema
        # 2026-12-26) so plain equality lets existing indexes serve the filter.
        clauses = ["u.role = 'rider'", "u.suspended = 0", "u.assigned_vendor_id IS NOT NULL"]
        if "is_archived" in u_cols:
            clauses.append("u.is_archived = 0")
        args: list[Any] = [today]
        sc_vendor_sql = ""
        if vendor_id:
            # Push vendor scope into the stop-count subquery (its placeholder
            # precedes outer WHERE placeholders in SQL text order).
            sc_vendor_sql = " AND r.vendor_id = ?"
            args.append(vendor_id)

        if vendor_id:
            clauses.append("u.assigned_vendor_id = ?")
            args.append(vendor_id)
        if zone_id:
            clauses.append(
                "EXISTS (SELECT 1 FROM vendor_zones vz WHERE vz.vendor_id = u.assigned_vendor_id AND vz.zone_id = ?)"
            )
            args.append(zone_id)
        if query:
            like = f"%{query.strip()}%"
            clauses.append(
                "(u.name LIKE ? OR u.phone LIKE ? OR vu.name LIKE ?"
                + (" OR rls.active_order_id LIKE ?" if has_live else "")
                + ")"
            )
            args.extend([like, like, like])
            if has_live:
                args.append(like)

        where = " AND ".join(clauses)
        has_session_col = "session_id" in cols
        session_sel = ", rls.session_id" if has_session_col else ", NULL AS session_id"
        live_select = (
            ", rls.lat, rls.lng, rls.accuracy_m, rls.heading_deg, rls.speed_mps,"
            " rls.tracking_state, rls.connectivity, rls.is_mock, rls.battery_pct,"
            f" rls.last_seq{session_sel}, rls.device_ts, rls.server_ts, rls.updated_at,"
            " rls.active_order_id, rls.active_stop_id"
            if has_live
            else ", NULL AS lat, NULL AS lng, NULL AS accuracy_m, NULL AS heading_deg,"
            " NULL AS speed_mps, NULL AS tracking_state, NULL AS connectivity,"
            " 0 AS is_mock, NULL AS battery_pct, 0 AS last_seq, NULL AS session_id, NULL AS device_ts,"
            " NULL AS server_ts, NULL AS updated_at, NULL AS active_order_id, NULL AS active_stop_id"
        )
        live_join = " LEFT JOIN rider_live_status rls ON rls.rider_id = u.id" if has_live else ""
        rp_select = (
            ", COALESCE(rp.duty_status, 'on_duty') AS duty_status, rp.duty_on, rp.duty_off"
            if has_rp
            else ", 'on_duty' AS duty_status, NULL AS duty_on, NULL AS duty_off"
        )
        rp_join = " LEFT JOIN rider_profile rp ON rp.user_id = u.id" if has_rp else ""

        sql = (
            f"SELECT u.id AS rider_id, u.name AS rider_name, u.phone AS rider_phone,"  # noqa: S608
            f" u.assigned_vendor_id AS vendor_id, vu.name AS vendor_name,"
            f" (SELECT vz.zone_id FROM vendor_zones vz WHERE vz.vendor_id = u.assigned_vendor_id ORDER BY vz.priority LIMIT 1) AS zone_id,"
            f" COALESCE(sc.pending_stops, 0) AS pending_stops,"
            f" COALESCE(sc.done_stops, 0) AS completed_stops"
            f"{rp_select}{live_select}"
            f" FROM users u"
            f" LEFT JOIN users vu ON vu.id = u.assigned_vendor_id"
            f" LEFT JOIN ("
            f"   SELECT s.rider_id, "
            f"          SUM(CASE WHEN s.status = 'pending' THEN 1 ELSE 0 END) AS pending_stops,"
            f"          SUM(CASE WHEN s.status = 'done' THEN 1 ELSE 0 END) AS done_stops"
            f"   FROM routes r JOIN stops s ON s.route_id = r.id"
            f"   WHERE r.date = ?{sc_vendor_sql} AND s.rider_id IS NOT NULL"
            f"   GROUP BY s.rider_id"
            f" ) sc ON sc.rider_id = u.id"
            f"{rp_join}{live_join}"
            f" WHERE {where}"
            f" ORDER BY COALESCE(rls.server_ts, '') DESC, u.name ASC"
            f" LIMIT 500"
        )
        rows = (await self._conn.execute(sql, tuple(args))).fetchall()
        return [dict(r) for r in rows]

    async def get_order_tracking_context(self, order_id: str, user_id: str) -> dict[str, Any] | None:
        """Single-query owner-verified lookup joining stop + rider + live state."""
        cols = await rider_live_status_columns(self._conn)
        has_live = bool(cols)
        s_cols = await stop_columns(self._conn)
        has_rider = "rider_id" in s_cols
        live_select = (
            ", rls.server_ts AS server_ts, rls.tracking_state AS tracking_state,"
            " rls.lat AS lat, rls.lng AS lng, rls.accuracy_m AS accuracy_m,"
            " rls.heading_deg AS heading_deg, rls.speed_mps AS speed_mps, rls.is_mock AS is_mock"
            if has_live and has_rider
            else ", NULL AS server_ts, NULL AS tracking_state,"
            " NULL AS lat, NULL AS lng, NULL AS accuracy_m,"
            " NULL AS heading_deg, NULL AS speed_mps, NULL AS is_mock"
        )
        live_join = " LEFT JOIN rider_live_status rls ON rls.rider_id = s.rider_id" if (has_live and has_rider) else ""
        rider_select = (
            ", s.rider_id AS rider_id, ru.name AS rider_name, r.vendor_id AS vendor_id"
            if has_rider
            else ", NULL AS rider_id, NULL AS rider_name, r.vendor_id AS vendor_id"
        )
        rider_join = " LEFT JOIN users ru ON ru.id = s.rider_id" if has_rider else ""
        addr_select = ", a.lat AS destination_lat, a.lng AS destination_lng"
        sql = (
            f"SELECT o.id AS order_id, o.state AS order_state, o.window_start, o.window_end"  # noqa: S608
            f"{addr_select}{rider_select}{live_select}"
            f" FROM orders o"
            f" LEFT JOIN addresses a ON a.id = o.address_id"
            f" LEFT JOIN stops s ON s.order_id = o.id AND s.status != 'failed'"
            f" LEFT JOIN routes r ON r.id = s.route_id"
            f"{rider_join}{live_join}"
            f" WHERE o.id = ? AND o.user_id = ?"
            f" ORDER BY s.version DESC LIMIT 1"
        )
        row = (await self._conn.execute(sql, (order_id, user_id))).fetchone()
        return dict(row) if row is not None else None
