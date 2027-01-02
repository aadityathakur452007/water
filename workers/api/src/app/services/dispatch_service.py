"""Dispatch service — zone routing + capacity + stops (contract §9).

Business rules ONLY (no FastAPI). One D1 transaction per write (single-writer
serializes concurrent orders — C4); capacity re-checked at commit, never before.
State Machine: assign requires ``packed``; reassign keeps ``assigned`` with the
quoted price frozen (never touches ``orders.total``). Stop ``version`` fencing:
reassign bumps the version; triple/PoD on a stale version -> 409 STALE_STOP.

ssdlc: all SQL parameterized; actor id/role always := session values passed in
by the router, never client-supplied (H1). Money in paise (depot counts are jars).
"""

from __future__ import annotations

import datetime as _dt
import sqlite3

from app.core.errors import AppError, ConflictError, NotFoundError, ValidationError
from app.core.ids import new_uuid7
from app.core.state_machines import (
    DEFAULT_MAX_JARS_PER_SHIFT,
    DEFAULT_MAX_STOPS_PER_SHIFT,
)
from app.db import WRITE_LOCK
from app.db_d1 import AsyncSqliteConn, D1Conn
from app.services import delivery_code


class CapacityExceededError(AppError):
    code = "CAPACITY_EXCEEDED"
    status_code = 422


class ZoneMismatchError(AppError):
    code = "ZONE_MISMATCH"
    status_code = 422


class StaleStopError(AppError):
    code = "STALE_STOP"
    status_code = 409


class CustodyBlockedError(AppError):
    code = "CUSTODY_BLOCKED"
    status_code = 409


Conn = D1Conn | AsyncSqliteConn


from app.core.db_utils import (
    actor_id as _actor_id,
    get_actor_role as _role,
    table_cols as _cols,
    write_audit,
)
from app.core.time_utils import ist_today_iso as _today, utc_now_iso as _now

async def _mint_stop_pod_otp(conn: Conn) -> str | None:
    """Random PoD code for a new order stop, or None on pre-015 DBs.

    The 015 columns are read-gated (tolerates DBs where the migration is not
    applied yet); legacy rows verify against the deterministic fallback.
    """
    from app.services.vendor_service import _has_pod_cols  # noqa: PLC0415 (lazy, cycle-safe)

    if not await _has_pod_cols(conn):
        return None
    return delivery_code.mint()


async def clear_stop_delivery_code(conn: Conn, stop_id: str, *, status: str | None = None) -> None:
    """Remove a stop's secret and lifecycle counters (terminal/cancel/reassign)."""
    cols = await _cols(conn, "stops")
    sets = []
    args: list[object] = []
    if status is not None:
        sets.append("status = ?")
        args.append(status)
    if "pod_otp" in cols:
        sets.append("pod_otp = NULL")
    if "pod_otp_expires_at" in cols:
        sets.append("pod_otp_expires_at = NULL")
    if "pod_attempts" in cols:
        sets.append("pod_attempts = 0")
    if not sets:
        return
    args.append(stop_id)
    await conn.execute(
        f"UPDATE stops SET {', '.join(sets)} WHERE id = ?",  # noqa: S608 — fixed column names
        tuple(args),
    )


async def set_delivery_window(conn: Conn, stop_id: str,
                              at: _dt.datetime | None = None) -> str | None:
    """Arm a dispatched stop: keep/mint the code, set expiry = dispatch + 24h.

    Called after the order transition so a failed write leaves an assigned
    order with a code but no window; the customer can still reissue. Pre-027
    databases have no expiry column, so this is a no-op there.
    """
    cols = await _cols(conn, "stops")
    if "pod_otp_expires_at" not in cols:
        return None
    row = (await conn.execute(
        "SELECT pod_otp FROM stops WHERE id = ?", (stop_id,)
    )).fetchone()
    if row is None:
        raise NotFoundError(message="Stop not found.", details={"id": stop_id})
    code = str(row["pod_otp"]) if row["pod_otp"] else delivery_code.mint()
    expiry = delivery_code.expires_at(at)
    with WRITE_LOCK:
        sets = ["pod_otp = ?", "pod_otp_expires_at = ?"]
        args: list[object] = [code, expiry]
        if "pod_attempts" in cols:
            sets.append("pod_attempts = 0")
        args.append(stop_id)
        await conn.execute(
            f"UPDATE stops SET {', '.join(sets)} WHERE id = ?",  # noqa: S608
            tuple(args),
        )
        conn.commit()
    return expiry


async def _has_items_json_col(conn: Conn) -> bool:
    """Whether this DB has the 016 stops.items_json column (else NULL/fallback)."""
    try:
        names = {r["name"] for r in (
            await conn.execute("SELECT name FROM pragma_table_info('stops')")).fetchall()}
    except Exception:
        return False
    return "items_json" in names


# audit helpers live in app.core.db_utils (re-exported above for callers)


async def ensure_profile(conn: Conn, vendor_id: str) -> dict:
    """Fetch vendor_profile, creating defaults on first use (caller locks).

    F5: converges the 007-ops vs 011-port shape conflict in code — whichever
    shape won first-wins gets the missing columns (PRAGMA + conditional
    ALTER; truly idempotent on any applied DB, no migration needed).
    Missing table (pre-007/011 DBs) is created in the merged shape.
    """
    cols = {r["name"] for r in (await conn.execute(
        "SELECT name FROM pragma_table_info('vendor_profile')")).fetchall()}
    if "user_id" not in cols:  # table absent
        await conn.execute(
            "CREATE TABLE vendor_profile ("
            "user_id TEXT PRIMARY KEY REFERENCES users(id),"
            f" max_stops_per_shift INTEGER NOT NULL DEFAULT {DEFAULT_MAX_STOPS_PER_SHIFT},"
            f" max_jars_per_shift INTEGER NOT NULL DEFAULT {DEFAULT_MAX_JARS_PER_SHIFT},"
            " per_stop_fee INTEGER NOT NULL DEFAULT 0,"
            " active INTEGER NOT NULL DEFAULT 1,"
            " on_duty INTEGER NOT NULL DEFAULT 0,"
            " in_hand INTEGER NOT NULL DEFAULT 0,"
            " kyc_note TEXT NOT NULL DEFAULT '',"
            " review_hold INTEGER NOT NULL DEFAULT 0,"
            " duty_on TEXT, duty_off TEXT,"
            " name TEXT NOT NULL DEFAULT '', phone TEXT NOT NULL DEFAULT '',"
            " address TEXT NOT NULL DEFAULT '', hours TEXT NOT NULL DEFAULT '',"
            " supports_refill INTEGER NOT NULL DEFAULT 0,"
            " updated_at TEXT)")
        cols = _PROFILE_UNION
    else:
        for col, ddl in _PROFILE_COLS.items():
            if col not in cols:
                await conn.execute(f"ALTER TABLE vendor_profile ADD COLUMN {ddl}")  # noqa: S608
    row = (await conn.execute("SELECT * FROM vendor_profile WHERE user_id = ?", (vendor_id,))).fetchone()
    if row is None:
        if "supports_refill" in cols:
            await conn.execute(
                "INSERT OR IGNORE INTO vendor_profile(user_id, supports_refill) VALUES (?, 0)",
                (vendor_id,),
            )
        else:
            await conn.execute("INSERT OR IGNORE INTO vendor_profile(user_id) VALUES (?)", (vendor_id,))
        row = (await conn.execute("SELECT * FROM vendor_profile WHERE user_id = ?", (vendor_id,))).fetchone()
    return dict(row)


_PROFILE_UNION = {
    "user_id", "max_stops_per_shift", "max_jars_per_shift", "per_stop_fee",
    "active", "on_duty", "in_hand", "kyc_note", "review_hold",
    "duty_on", "duty_off", "name", "phone", "address", "hours", "updated_at",
    "supports_refill", "vendor_buy_paise", "customer_sell_paise",
}

# Column DDL for convergence ALTERs (NOT NULL ⇒ needs explicit DEFAULT).
_PROFILE_COLS = {
    "max_stops_per_shift": f"max_stops_per_shift INTEGER NOT NULL DEFAULT {DEFAULT_MAX_STOPS_PER_SHIFT}",
    "max_jars_per_shift": f"max_jars_per_shift INTEGER NOT NULL DEFAULT {DEFAULT_MAX_JARS_PER_SHIFT}",
    "per_stop_fee": "per_stop_fee INTEGER NOT NULL DEFAULT 0",
    "active": "active INTEGER NOT NULL DEFAULT 1",
    "on_duty": "on_duty INTEGER NOT NULL DEFAULT 0",
    "in_hand": "in_hand INTEGER NOT NULL DEFAULT 0",
    "kyc_note": "kyc_note TEXT NOT NULL DEFAULT ''",
    "review_hold": "review_hold INTEGER NOT NULL DEFAULT 0",
    "duty_on": "duty_on TEXT",
    "duty_off": "duty_off TEXT",
    "name": "name TEXT NOT NULL DEFAULT ''",
    "phone": "phone TEXT NOT NULL DEFAULT ''",
    "address": "address TEXT NOT NULL DEFAULT ''",
    "hours": "hours TEXT NOT NULL DEFAULT ''",
    "supports_refill": "supports_refill INTEGER NOT NULL DEFAULT 0",
    "vendor_buy_paise": "vendor_buy_paise INTEGER",
    "customer_sell_paise": "customer_sell_paise INTEGER",
    "updated_at": "updated_at TEXT",
}


async def lookup_zone_by_pincode(conn: Conn, pincode: str) -> str | None:
    """Resolve active zone_id for a 6-digit pincode via zones.pincodes CSV."""
    from app.services.address_service import lookup_zone  # noqa: PLC0415

    pin = str(pincode or "").strip()
    if not pin:
        return None
    try:
        zones = (await conn.execute("SELECT id, pincodes, active FROM zones WHERE active = 1")).fetchall()
    except sqlite3.OperationalError:
        try:
            zones = (await conn.execute("SELECT id, pincodes FROM zones")).fetchall()
        except sqlite3.OperationalError:
            return None
    return lookup_zone(pin, 0.0, 0.0, zones=zones)


async def order_zone(conn: Conn, order: dict) -> str | None:
    """Order -> zone via address pincode cluster match (GPS polygon = slice-3)."""
    addr = (await conn.execute("SELECT pincode FROM addresses WHERE id = ?", (order["address_id"],))).fetchone()
    if addr is None:
        return None
    return await lookup_zone_by_pincode(conn, str(addr["pincode"]))


async def _load(conn: Conn, vendor_id: str, date: str) -> tuple[int, int]:
    """(stops_today, jars_allocated) for capacity — fenced stops don't count."""
    rows = (await conn.execute(
        "SELECT s.fulls_exp AS f FROM stops s JOIN routes r ON s.route_id = r.id"
        " WHERE r.vendor_id = ? AND r.date = ? AND s.status != 'failed'",
        (vendor_id, date),
    )).fetchall()
    return len(rows), sum(int(r["f"] or 0) for r in rows)


async def _check_capacity(conn: Conn, vendor_id: str, need_jars: int, date: str) -> dict:
    u = (await conn.execute("SELECT suspended FROM users WHERE id = ?", (vendor_id,))).fetchone()
    if u is not None and bool(u["suspended"]):
        raise CapacityExceededError(message="Vendor is suspended.", details={"vendor_id": vendor_id})
    prof = await ensure_profile(conn, vendor_id)
    if not int(prof.get("active", 1)) or int(prof.get("review_hold", 0)):
        raise CapacityExceededError(message="Vendor is not available for new stops.",
                                    details={"vendor_id": vendor_id})
    stops, jars = await _load(conn, vendor_id, date)
    raw_stops = prof.get("max_stops_per_shift")
    max_stops = int(raw_stops) if raw_stops is not None else DEFAULT_MAX_STOPS_PER_SHIFT
    raw_jars = prof.get("max_jars_per_shift")
    max_jars = int(raw_jars) if raw_jars is not None else DEFAULT_MAX_JARS_PER_SHIFT
    # If legacy default 60 is present on an uncustomized profile, elevate to mindful baseline (250)
    if max_jars == 60:
        max_jars = DEFAULT_MAX_JARS_PER_SHIFT
    if stops + 1 > max_stops:
        raise CapacityExceededError(message="Vendor stop capacity reached.",
                                    details={"stops": stops, "max": max_stops})
    if jars + int(need_jars) > max_jars:
        raise CapacityExceededError(message="Vendor jar capacity reached.",
                                    details={"jars": jars, "max": max_jars})
    return prof


async def _check_zone(conn: Conn, order: dict, vendor_id: str) -> str | None:
    zone_id = await order_zone(conn, order)
    if zone_id is None:
        return None
    attached = (await conn.execute(
        "SELECT 1 FROM vendor_zones WHERE vendor_id = ? AND zone_id = ?", (vendor_id, zone_id)
    )).fetchone()
    if attached is None:
        raise ZoneMismatchError(message="Vendor does not serve this order's zone.",
                                details={"zone_id": zone_id, "vendor_id": vendor_id})
    return zone_id


async def _route_for(conn: Conn, vendor_id: str, date: str, zone: str) -> str:
    row = (await conn.execute(
        "SELECT id FROM routes WHERE vendor_id = ? AND date = ?", (vendor_id, date)
    )).fetchone()
    if row is not None:
        return str(row["id"])
    rid = new_uuid7()
    await conn.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES (?, ?, ?, ?, 'open')",
        (rid, date, vendor_id, zone or ""),
    )
    return rid


async def route_for_vendor(conn: Conn, vendor_id: str, date: str | None = None) -> str:
    """F8: find-or-create a vendor's route for a date (manual returns assign).
    If vendor has an approved leave on this date, routes to their cover vendor.
    Zone = vendor's priority-0 zone ("" when zoneless — pool semantics stay)."""
    day = date or _today()
    target_vid = vendor_id
    try:
        leave = (await conn.execute(
            "SELECT cover_vendor_id FROM vendor_leaves"
            " WHERE vendor_id = ? AND status = 'approved' AND start_date <= ? AND end_date >= ?",
            (vendor_id, day, day),
        )).fetchone()
        if leave and leave["cover_vendor_id"]:
            target_vid = str(leave["cover_vendor_id"])
    except Exception:
        pass
    zrow = (await conn.execute(
        "SELECT zone_id FROM vendor_zones WHERE vendor_id = ? ORDER BY priority LIMIT 1",
        (target_vid,))).fetchone()
    return await _route_for(conn, target_vid, day, str(zrow["zone_id"]) if zrow else "")


async def _event(conn: Conn, order_id: str, frm: str | None, to: str,
           actor: object, reason: str) -> None:
    await conn.execute(
        "INSERT INTO order_events(id, order_id, from_state, to_state, actor_id,"
        " actor_role, reason, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
        (new_uuid7(), order_id, frm, to, _actor_id(actor), _role(actor), reason, _now()),
    )


async def least_loaded_vendor(conn: Conn, zone_id: str, date: str | None = None) -> dict | None:
    """Deterministic pick (§9.2): fewest stops, then jars, then priority, duty_on.
    Excludes vendors on approved leave for the date."""
    date = date or _today()
    try:
        on_leave = {
            r["vendor_id"] for r in (await conn.execute(
                "SELECT vendor_id FROM vendor_leaves"
                " WHERE status = 'approved' AND start_date <= ? AND end_date >= ?",
                (date, date),
            )).fetchall()
        }
    except Exception:
        on_leave = set()
    u_cols = await _cols(conn, "users")
    del_clause = " AND (u.deleted_at IS NULL OR u.deleted_at = '')" if "deleted_at" in u_cols else ""
    cands = (await conn.execute(
        "SELECT vz.vendor_id AS vid, vz.priority AS pri, p.max_stops_per_shift, p.duty_on"
        " FROM vendor_zones vz"
        " JOIN vendor_profile p ON p.user_id = vz.vendor_id"
        " JOIN users u ON u.id = vz.vendor_id"
        f" WHERE vz.zone_id = ? AND p.active = 1 AND COALESCE(p.review_hold, 0) = 0 AND COALESCE(u.suspended, 0) = 0{del_clause}",  # noqa: S608
        (zone_id,),
    )).fetchall()
    eligible = [c for c in cands if str(c["vid"]) not in on_leave]
    load_by_vendor: dict[str, tuple[int, int]] = {}
    if eligible:
        vids = [str(c["vid"]) for c in eligible]
        marks = ",".join("?" * len(vids))
        load_rows = (await conn.execute(
            f"SELECT r.vendor_id AS vid, COUNT(s.id) AS stops, COALESCE(SUM(s.fulls_exp), 0) AS jars"
            f" FROM routes r JOIN stops s ON s.route_id = r.id"
            f" WHERE r.date = ? AND s.status != 'failed' AND r.vendor_id IN ({marks})"
            f" GROUP BY r.vendor_id",
            (date, *vids),
        )).fetchall()
        for lr in load_rows:
            load_by_vendor[str(lr["vid"])] = (int(lr["stops"] or 0), int(lr["jars"] or 0))
    best: tuple | None = None
    best_id: str | None = None
    for c in eligible:
        vid = str(c["vid"])
        stops, jars = load_by_vendor.get(vid, (0, 0))
        raw_stops = c["max_stops_per_shift"]
        max_stops = int(raw_stops) if raw_stops is not None else DEFAULT_MAX_STOPS_PER_SHIFT
        if stops >= max_stops:
            continue
        key = (stops, jars, int(c["pri"] or 0), str(c["duty_on"] or ""))
        if best is None or key < best:
            best, best_id = key, vid
    if best_id is None:
        return None
    return {"vendor_id": best_id, "stops": best[0], "jars": best[1]}


async def approved_leave_on(conn: Conn, vendor_id: str, date: str) -> dict | None:
    """Return active approved leave row if vendor_id is on leave on date."""
    if not vendor_id or not date:
        return None
    try:
        row = (await conn.execute(
            "SELECT id, vendor_id, start_date, end_date, cover_vendor_id"
            " FROM vendor_leaves"
            " WHERE vendor_id = ? AND status = 'approved' AND start_date <= ? AND end_date >= ?"
            " ORDER BY created_at DESC LIMIT 1",
            (vendor_id, date, date),
        )).fetchone()
        return dict(row) if row is not None else None
    except Exception:
        return None


async def _is_cover_eligible(conn: Conn, cover_id: str, on_leave_vendor_id: str, date: str) -> bool:
    if not cover_id or cover_id == on_leave_vendor_id:
        return False
    u_cols = await _cols(conn, "users")
    del_clause = " AND (u.deleted_at IS NULL OR u.deleted_at = '')" if "deleted_at" in u_cols else ""
    try:
        row = (await conn.execute(
            "SELECT u.id FROM users u"
            " LEFT JOIN vendor_profile p ON p.user_id = u.id"
            f" WHERE u.id = ? AND u.role = 'vendor' AND COALESCE(u.suspended, 0) = 0"
            f" AND COALESCE(p.active, 1) = 1 AND COALESCE(p.review_hold, 0) = 0{del_clause}",  # noqa: S608
            (cover_id,),
        )).fetchone()
    except Exception:
        return False
    if row is None:
        return False
    return (await approved_leave_on(conn, cover_id, date)) is None


async def resolve_cover_vendor(
    conn: Conn,
    vendor_id: str,
    date: str,
    *,
    address_id: str | None = None,
    zone_id: str | None = None,
    explicit_cover_id: str | None = None,
) -> str | None:
    """Resolve an eligible cover vendor on date: explicit admin cover first, then peer vendor in zone."""
    if explicit_cover_id and await _is_cover_eligible(conn, explicit_cover_id, vendor_id, date):
        return explicit_cover_id
    eff_zone = (zone_id or "").strip() or None
    if eff_zone is None and address_id:
        try:
            arow = (await conn.execute(
                "SELECT pincode FROM addresses WHERE id = ?",
                (address_id,),
            )).fetchone()
            if arow and arow["pincode"]:
                eff_zone = await lookup_zone_by_pincode(conn, str(arow["pincode"]))
        except Exception:
            eff_zone = None
    if eff_zone is None:
        try:
            zrow = (await conn.execute(
                "SELECT zone_id FROM vendor_zones WHERE vendor_id = ? ORDER BY priority LIMIT 1",
                (vendor_id,),
            )).fetchone()
            if zrow and zrow["zone_id"]:
                eff_zone = str(zrow["zone_id"])
        except Exception:
            eff_zone = None
    if eff_zone:
        try:
            picked = await least_loaded_vendor(conn, eff_zone, date=date)
            if picked is not None:
                cand = str(picked["vendor_id"])
                if cand != vendor_id and await _is_cover_eligible(conn, cand, vendor_id, date):
                    return cand
        except Exception:
            pass
    return None


async def assign_customer_by_pincode(conn: Conn, user_id: str, pincode: str) -> str | None:
    """Auto-assign an unassigned customer to the least-loaded vendor in their pincode's zone.

    Never rebinds an already-assigned customer. Invalidates pricing cache and
    notifies vendor + customer + admin on assignment.
    """
    pin = str(pincode or "").strip()
    if not user_id or not pin:
        return None
    if "assigned_vendor_id" not in await _cols(conn, "users"):
        return None
    urow = (await conn.execute(
        "SELECT assigned_vendor_id FROM users WHERE id = ?",
        (user_id,),
    )).fetchone()
    if urow is None or urow["assigned_vendor_id"]:
        return None
    zone_id = await lookup_zone_by_pincode(conn, pin)
    if not zone_id:
        return None
    try:
        picked = await least_loaded_vendor(conn, zone_id)
    except sqlite3.OperationalError:
        return None
    if not picked:
        return None
    vendor_id = str(picked["vendor_id"])
    with WRITE_LOCK:
        cur = await conn.execute(
            "UPDATE users SET assigned_vendor_id = ? WHERE id = ? AND (assigned_vendor_id IS NULL OR assigned_vendor_id = '')",
            (vendor_id, user_id),
        )
        assigned = bool(cur.rowcount and cur.rowcount > 0)
        if assigned:
            await write_audit(
                conn,
                actor="system",
                actor_role="system",
                action="user.auto_assign_vendor",
                entity="users",
                entity_id=user_id,
                after=f"vendor={vendor_id} zone={zone_id} pincode={pin}",
            )
        conn.commit()
    if not assigned:
        return None
    from app.repositories.customer_rate_repo import invalidate_pricing_cache  # noqa: PLC0415
    from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

    await invalidate_pricing_cache(vendor_id=vendor_id, customer_id=user_id)
    await emit_sync_signal(
        vendor_id=vendor_id,
        entity_user_id=user_id,
        admin=True,
        scope="profile",
        resource_id=user_id,
    )
    return vendor_id


async def assign_order(
    conn: Conn,
    order_id: str,
    vendor_id: str,
    actor: object,
    *,
    rebind_customer: bool = True,
) -> dict:
    """Assign a packed order: zone match + leave check + capacity re-check INSIDE one txn (C4)."""
    with WRITE_LOCK:
        order = (await conn.execute("SELECT * FROM orders WHERE id = ?", (order_id,))).fetchone()
        if order is None:
            raise NotFoundError(message="Order not found.", details={"id": order_id})
        order = dict(order)
        if order["state"] != "packed":
            if order["state"] in ("placed", "accepted", "picked"):
                from app.repositories.order_repo import OrderRepo  # noqa: PLC0415

                repo = OrderRepo(conn)
                if order["state"] == "placed":
                    await repo.transition(order_id, "accepted", actor, "single-touch pack")
                    await repo.transition(order_id, "picked", actor, "single-touch pack")
                    await repo.transition(order_id, "packed", actor, "single-touch pack")
                elif order["state"] == "accepted":
                    await repo.transition(order_id, "picked", actor, "single-touch pack")
                    await repo.transition(order_id, "packed", actor, "single-touch pack")
                elif order["state"] == "picked":
                    await repo.transition(order_id, "packed", actor, "single-touch pack")
                order = dict((await conn.execute("SELECT * FROM orders WHERE id = ?", (order_id,))).fetchone())
            else:
                raise ConflictError(message=f"Only packed orders can be assigned (now {order['state']}).",
                                    details={"from": order["state"], "to": "assigned"})
        vendor = (await conn.execute("SELECT id, suspended FROM users WHERE id = ?", (vendor_id,))).fetchone()
        if vendor is None:
            raise NotFoundError(message="Vendor not found.", details={"id": vendor_id})
        if bool(vendor["suspended"]):
            raise ValidationError(message="Cannot assign order to a suspended vendor.", details={"vendor_id": vendor_id})
        order_day = str(order.get("window_start") or "")[:10] or _today()
        if await approved_leave_on(conn, vendor_id, order_day) is not None:
            raise ConflictError(
                message="Vendor is on approved leave for this delivery date.",
                details={"vendor_id": vendor_id, "date": order_day},
            )
        is_assigned_vendor = False
        try:
            user_assigned = (await conn.execute("SELECT assigned_vendor_id FROM users WHERE id = ?", (order["user_id"],))).fetchone()
            is_assigned_vendor = bool(user_assigned and user_assigned["assigned_vendor_id"] == vendor_id)
        except Exception:
            pass
        if not is_assigned_vendor and rebind_customer:
            zone_id = await _check_zone(conn, order, vendor_id)
        elif not is_assigned_vendor:
            zone_id = await order_zone(conn, order)
        else:
            zone_id = await order_zone(conn, order)
        date = _today()
        await _check_capacity(conn, vendor_id, int(order["n"]), date)
        try:
            route_id = await _route_for(conn, vendor_id, date, zone_id or "")
            n_stops = (await conn.execute(
                "SELECT COUNT(*) c FROM stops WHERE route_id = ?", (route_id,)
            )).fetchone()["c"]
            stop_id = new_uuid7()
            req_otp = True
            if order.get("require_otp") is not None:
                req_otp = bool(int(order["require_otp"]))
            else:
                try:
                    from app.db_schema import user_columns  # noqa: PLC0415
                    if "require_delivery_otp" in await user_columns(conn):
                        urow = (await conn.execute(
                            "SELECT require_delivery_otp FROM users WHERE id = ?",
                            (order["user_id"],),
                        )).fetchone()
                        if urow is not None and urow["require_delivery_otp"] is not None:
                            req_otp = bool(int(urow["require_delivery_otp"]))
                except Exception:
                    pass
            pod_code = (order.get("delivery_otp") or await _mint_stop_pod_otp(conn)) if req_otp else None
            cols = "id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, version"
            vals: tuple = (stop_id, route_id, order_id, order["user_id"], int(n_stops) + 1,
                           int(order["n"]), int(order["e"]), 1)
            if await _has_items_json_col(conn):  # 016 snapshot: SKUs as promised
                cols += ", items_json"
                vals = (*vals, str(order.get("items") or "[]"))
            if pod_code is not None:
                cols += ", pod_otp"
                vals = (*vals, pod_code)
                try:
                    await conn.execute(
                        "UPDATE orders SET delivery_otp = ? WHERE id = ? AND (delivery_otp IS NULL OR delivery_otp = '')",
                        (pod_code, order_id),
                    )
                except Exception:
                    pass
            placeholders = ", ".join(["?"] * len(vals))
            await conn.execute(
                f"INSERT INTO stops({cols}, status) VALUES ({placeholders}, 'pending')",  # noqa: S608
                vals,
            )
            await conn.execute("UPDATE orders SET state = 'assigned' WHERE id = ?", (order_id,))
            await _event(conn, order_id, "packed", "assigned", actor, f"assigned to {vendor_id}")
            # Bind customer to this trusted vendor only on normal assignment (never cover override).
            if rebind_customer:
                try:
                    await conn.execute("UPDATE users SET assigned_vendor_id = ? WHERE id = ?", (vendor_id, order["user_id"]))
                except Exception:
                    pass  # Tolerant on test DBs where migration 024 is not run
            conn.commit()
        except (ConflictError, NotFoundError, CapacityExceededError, ZoneMismatchError):
            conn.rollback()
            raise
        except Exception:
            conn.rollback()
            raise
    from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

    await emit_sync_signal(
        vendor_id=vendor_id,
        entity_user_id=str(order["user_id"]),
        order_id=order_id,
        admin=True,
        scope="orders",
        resource_id=order_id,
    )
    return {"order_id": order_id, "vendor_id": vendor_id, "route_id": route_id,
            "stop_id": stop_id, "version": 1}


async def auto_assign_trusted_vendor(
    conn: Conn,
    order_id: str,
    user_id: str,
    *,
    cover_vendor_id: str | None = None,
) -> dict | None:
    """Auto-assign a new order to the customer's vendor (or cover vendor without rebinding).

    When the assigned vendor has an approved leave on the order's date and no
    cover vendor override was passed, leaves one-off placed orders in the
    shared zone pool so another active zone vendor can fulfill them.
    """
    order = (await conn.execute("SELECT * FROM orders WHERE id = ?", (order_id,))).fetchone()
    if not order or str(order["state"]) not in ("placed", "accepted", "picked", "packed"):
        return None
    order_dict = dict(order)
    order_day = str(order_dict.get("window_start") or "")[:10] or _today()
    rebind = True
    if cover_vendor_id:
        vendor_id = cover_vendor_id
        rebind = False
    else:
        try:
            urow = (await conn.execute("SELECT assigned_vendor_id FROM users WHERE id = ?", (user_id,))).fetchone()
        except Exception:
            return None
        if not urow or not urow["assigned_vendor_id"]:
            return None
        vendor_id = str(urow["assigned_vendor_id"])
        leave = await approved_leave_on(conn, vendor_id, order_day)
        if leave is not None:
            return None

    vendor = (await conn.execute("SELECT id, suspended FROM users WHERE id = ?", (vendor_id,))).fetchone()
    if not vendor or bool(vendor["suspended"]):
        return None
    if await approved_leave_on(conn, vendor_id, order_day) is not None:
        return None
    try:
        await _check_capacity(conn, vendor_id, int(order_dict["n"]), _today())
    except Exception:
        pass

    actor = {"id": "system", "role": "admin"}
    try:
        out = await assign_order(conn, order_id, vendor_id, actor, rebind_customer=rebind)
        return out
    except Exception:
        return None


async def vendor_accept_order(conn: Conn, order_id: str, vendor_id: str) -> dict:
    """Vendor Pull made real: self-assign one zone-scoped placed order.

    Single-touch for the field (placed→accepted→picked→packed→assigned in one
    call, one audit event row each) ending in the shared assign_order path
    (zone+capacity re-checked, route+stop created, PoD code minted). Replay:
    an existing pending stop on this vendor's route returns as-is. The
    zone/capacity gates inside assign_order are the pool enforcement — an
    out-of-zone or over-capacity pull fails like any assign.
    """
    from app.repositories.order_repo import OrderRepo  # noqa: PLC0415 (lazy, cycle-safe)

    actor = {"id": vendor_id, "role": "vendor"}
    repo = OrderRepo(conn)
    existing = (await conn.execute(
        "SELECT s.id, s.route_id, s.version FROM stops s JOIN routes r ON r.id = s.route_id"
        " WHERE s.order_id = ? AND r.vendor_id = ? AND s.status = 'pending'"
        " ORDER BY s.version DESC LIMIT 1",
        (order_id, vendor_id),
    )).fetchone()
    if existing is not None:
        return {"order_id": order_id, "vendor_id": vendor_id, "route_id": existing["route_id"],
                "stop_id": existing["id"], "version": int(existing["version"]), "replay": True}
    order = (await conn.execute("SELECT id, state FROM orders WHERE id = ?", (order_id,))).fetchone()
    if order is None:
        from app.core.errors import NotFoundError  # noqa: PLC0415 (lazy, import-light)

        raise NotFoundError(message="Order not found.", details={"id": order_id})
    if str(order["state"]) != "placed":
        from app.core.errors import ConflictError  # noqa: PLC0415 (lazy, import-light)

        raise ConflictError(message="Only placed orders can be pulled (now %s)." % order["state"],
                            details={"id": order_id, "state": order["state"]})
    full = (await conn.execute("SELECT * FROM orders WHERE id = ?", (order_id,))).fetchone()
    # Fail cheap: leave + zone + capacity are verified BEFORE the first transition.
    order_day = str(full["window_start"] or "")[:10] or _today()
    if await approved_leave_on(conn, vendor_id, order_day) is not None:
        raise ConflictError(
            message="You are on approved leave for this delivery date.",
            details={"vendor_id": vendor_id, "date": order_day},
        )
    await _check_zone(conn, dict(full), vendor_id)
    await _check_capacity(conn, vendor_id, int(full["n"]), _today())
    await repo.transition(order_id, "accepted", actor, "vendor pull from placed pool")
    await repo.transition(order_id, "picked", actor, "vendor single-touch pack")
    await repo.transition(order_id, "packed", actor, "vendor single-touch pack")
    out = await assign_order(conn, order_id, vendor_id, actor)
    with WRITE_LOCK:
        try:
            await write_audit(conn, actor=vendor_id, action="vendor.accept",
                              entity="orders", entity_id=order_id)
            conn.commit()
        except Exception:
            conn.rollback()
            raise
    return out


async def reassign_order(conn: Conn, order_id: str, new_vendor_id: str,
                   actor: object, reason: str = "") -> dict:
    """Reassign at frozen price: fence the old stop, bump version on the new one."""
    with WRITE_LOCK:
        order = (await conn.execute("SELECT * FROM orders WHERE id = ?", (order_id,))).fetchone()
        if order is None:
            raise NotFoundError(message="Order not found.", details={"id": order_id})
        order = dict(order)
        if order["state"] != "assigned":
            raise ConflictError(message="Only assigned orders can be reassigned.",
                                details={"from": order["state"]})
        old = (await conn.execute(
            "SELECT * FROM stops WHERE order_id = ? AND status = 'pending'"
            " ORDER BY version DESC LIMIT 1", (order_id,)
        )).fetchone()
        if old is None:
            raise ConflictError(message="No active stop to reassign.", details={"order_id": order_id})
        old = dict(old)
        if (await conn.execute("SELECT id FROM users WHERE id = ?", (new_vendor_id,))).fetchone() is None:
            raise NotFoundError(message="Vendor not found.", details={"id": new_vendor_id})
        zone_id = await _check_zone(conn, order, new_vendor_id)
        date = _today()
        leave_day = str(order.get("window_start") or "")[:10] or date
        if await approved_leave_on(conn, new_vendor_id, leave_day) is not None:
            raise ConflictError(
                message="Vendor is on approved leave for this delivery date.",
                details={"vendor_id": new_vendor_id, "date": leave_day},
            )
        await _check_capacity(conn, new_vendor_id, int(order["n"]), date)
        try:
            await clear_stop_delivery_code(conn, old["id"], status="failed")
            route_id = await _route_for(conn, new_vendor_id, date, zone_id or "")
            n_stops = (await conn.execute(
                "SELECT COUNT(*) c FROM stops WHERE route_id = ?", (route_id,)
            )).fetchone()["c"]
            new_id = new_uuid7()
            new_version = int(old["version"]) + 1
            pod_code = await _mint_stop_pod_otp(conn)  # fresh code: the failed stop dies with its own
            snapshot = str(order.get("items") or "[]")
            cols = "id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp, version"
            vals = (new_id, route_id, order_id, order["user_id"], int(n_stops) + 1,
                    int(order["n"]), int(order["e"]), new_version)
            if await _has_items_json_col(conn):
                cols += ", items_json"
                vals = (*vals, snapshot)
            if pod_code is not None:
                cols += ", pod_otp"
                vals = (*vals, pod_code)
                try:
                    await conn.execute(
                        "UPDATE orders SET delivery_otp = ? WHERE id = ? AND (delivery_otp IS NULL OR delivery_otp = '')",
                        (pod_code, order_id),
                    )
                except Exception:
                    pass
            placeholders = ", ".join(["?"] * len(vals))
            await conn.execute(
                f"INSERT INTO stops({cols}, status) VALUES ({placeholders}, 'pending')",  # noqa: S608
                vals,
            )
            await _event(conn, order_id, "assigned", "assigned", actor,
                   reason or f"reassigned to {new_vendor_id}")
            conn.commit()
        except (ConflictError, NotFoundError, CapacityExceededError, ZoneMismatchError):
            conn.rollback()
            raise
        except Exception:
            conn.rollback()
            raise
    return {"order_id": order_id, "old_stop_id": old["id"], "old_version": int(old["version"]),
            "stop_id": new_id, "version": new_version, "route_id": route_id,
            "total_frozen": int(order["total"])}


async def check_stop_fresh(conn: Conn, stop_id: str, version: int) -> dict:
    """Fencing read for triple/PoD writes: stale version -> 409 STALE_STOP (C14)."""
    row = (await conn.execute("SELECT id, version, status FROM stops WHERE id = ?", (stop_id,))).fetchone()
    if row is None:
        raise NotFoundError(message="Stop not found.", details={"id": stop_id})
    if int(row["version"]) != int(version):
        raise StaleStopError(message="Stop was reassigned. Refresh the route and retry.",
                             details={"stop_id": stop_id, "expected": int(row["version"]),
                                      "got": int(version)})
    if row["status"] != "pending":
        raise StaleStopError(message="Stop is no longer active.",
                             details={"stop_id": stop_id, "status": row["status"]})
    return dict(row)


async def generate_routes(conn: Conn, date: str, zone_id: str, actor: object = "system") -> dict:
    """Build day routes for a zone: due subs + requested returns; take-X/expect-Y
    loading; depot_stock sufficiency warn + decrement fulls (Finder-A22/A25)."""
    if not str(date).strip():
        raise ValidationError(message="date is required.", details={})
    zone = (await conn.execute("SELECT id, pincodes FROM zones WHERE id = ?", (zone_id,))).fetchone()
    if zone is None:
        raise NotFoundError(message="Zone not found.", details={"id": zone_id})
    pins = {p.strip() for p in str(zone["pincodes"] or "").split(",") if p.strip()}
    with WRITE_LOCK:
        try:
            subs = (await conn.execute(
                "SELECT s.id, s.qty, s.address_id FROM subscriptions s"
                " WHERE s.status = 'active' AND s.next_run <= ?", (date,)
            )).fetchall()
            due = [dict(r) for r in subs if await _addr_in_zone(conn, r["address_id"], pins)]
            due_rets: list[dict] = []  # Standalone empty-jar pickup stops retired; empties collect at deliveries.
            take = sum(int(s["qty"] or 0) for s in due)
            expect = sum(int(s["qty"] or 0) for s in due)  # empties expected back
            vendors = (await conn.execute(
                "SELECT vendor_id FROM vendor_zones WHERE zone_id = ?", (zone_id,)
            )).fetchall()
            routes: list[dict] = []
            for v in vendors:
                vid = str(v["vendor_id"])
                routes.append({"route_id": await _route_for(conn, vid, date, zone_id), "vendor_id": vid})
            for i, r in enumerate(due_rets):  # queue pickups round-robin
                if not routes:
                    break
                rt = routes[i % len(routes)]
                n = (await conn.execute("SELECT COUNT(*) c FROM stops WHERE route_id = ?",
                                 (rt["route_id"],))).fetchone()["c"]
                await conn.execute(
                    "INSERT INTO stops(id, route_id, return_id, customer_id, seq,"
                    " fulls_exp, empties_exp, version, status)"
                    " VALUES (?, ?, ?, ?, ?, 0, ?, 1, 'pending')",
                    (new_uuid7(), rt["route_id"], r["id"], r["user_id"], int(n) + 1,
                     int(r["qty"] or 0)),
                )
            depot = (await conn.execute("SELECT fulls FROM depot_stock WHERE depot_id = 'main'")).fetchone()
            have = int(depot["fulls"]) if depot is not None else 0
            warning = f"insufficient depot stock: need {take}, have {have}" if take > have else ""
            if depot is not None:
                await conn.execute("UPDATE depot_stock SET fulls = MAX(0, fulls - ?), updated_at = ?"
                             " WHERE depot_id = 'main'", (take, _now()))
            after = (await conn.execute("SELECT fulls FROM depot_stock WHERE depot_id = 'main'")).fetchone()
            conn.commit()
        except (NotFoundError, ValidationError):
            conn.rollback()
            raise
        except Exception:
            conn.rollback()
            raise
    return {"date": date, "zone_id": zone_id, "routes": routes, "take": take,
            "expect": expect, "warning": warning,
            "depot": {"before": have, "after": int(after["fulls"]) if after is not None else 0}}


async def _addr_in_zone(conn: Conn, address_id: str, pins: set[str]) -> bool:
    if not pins:
        return True
    row = (await conn.execute("SELECT pincode FROM addresses WHERE id = ?", (address_id,))).fetchone()
    return row is not None and str(row["pincode"]).strip() in pins


async def auto_repool(conn: Conn, vendor_id: str, actor: object = "system") -> dict:
    """Off-duty sweep: vendor's pending stops return to the zone pool (§9.2.5)."""
    with WRITE_LOCK:
        try:
            rows = (await conn.execute(
                "SELECT s.id, s.order_id FROM stops s JOIN routes r ON s.route_id = r.id"
                " WHERE r.vendor_id = ? AND r.date = ? AND s.status = 'pending'",
                (vendor_id, _today()),
            )).fetchall()
            if rows:
                sids = [str(r["id"]) for r in rows]
                marks = ",".join("?" * len(sids))
                stmts: list[tuple[str, tuple]] = [
                    (f"UPDATE stops SET status = 'failed' WHERE id IN ({marks})", tuple(sids)),
                ]
                now_ts = _now()
                aid, arole = _actor_id(actor), _role(actor)
                reason = f"repooled from {vendor_id} (off-duty)"
                for r in rows:
                    if r["order_id"]:
                        stmts.append((
                            "INSERT INTO order_events(id, order_id, from_state, to_state, actor_id,"
                            " actor_role, reason, created_at) VALUES (?, ?, 'assigned', 'assigned', ?, ?, ?, ?)",
                            (new_uuid7(), r["order_id"], aid, arole, reason, now_ts),
                        ))
                await conn.batch(stmts)
            conn.commit()
        except Exception:
            conn.rollback()
            raise
    return {"vendor_id": vendor_id, "repooled": len(rows)}
