from __future__ import annotations


from fastapi import APIRouter, Depends, Query

from app.api.auth_deps import get_current_user, require_role  # noqa: F401
from app.api.deps import get_db_conn
from app.core.errors import ValidationError
from app.core.http_utils import user_id as _uid
from app.db import WRITE_LOCK
from app.repositories.order_repo import OrderRepo
from app.services.dispatch_service import (
    assign_order,
    auto_repool,
    generate_routes,
    reassign_order,
    set_delivery_window,
)
from app.api.v1.admin._common import *  # noqa: F401, F403

router = APIRouter(tags=["admin"])

# -- orders queue + dispatch --------------------------------------------------

@router.get("/admin/orders")
async def orders_queue(state: str | None = Query(default=None),
                 payment_status: str | None = Query(default=None),  # F-SA additive filter
                 query: str | None = Query(default=None, max_length=80),  # F-SA: user_id/phone search
                 limit: int = Query(default=50, ge=1, le=200),
                 cursor: str = Query(default=""),  # F-SA: rowid cursor (backward compatible)
                 conn=Depends(get_db_conn), user=AdminPerm("users.view")):
    args: list[object] = []
    clauses = []
    if state:
        clauses.append("o.state = ?")
        args.append(state)
    if payment_status:
        clauses.append("o.payment_status = ?")
        args.append(payment_status)
    if query:
        clauses.append("(o.user_id IN (SELECT id FROM users WHERE phone LIKE ?) OR o.user_id = ? OR o.id = ?)")
        like = f"%{query}%"
        args.extend([like, query, query])
    if cursor:
        try:
            clauses.append("o.rowid < ?")
            args.append(int(cursor))
        except ValueError:
            pass
    where = ("WHERE " + " AND ".join(clauses)) if clauses else ""
    from app.db_schema import stop_columns  # noqa: PLC0415

    stop_cols = await stop_columns(conn)
    has_rider_id = "rider_id" in stop_cols
    has_triple = "triple" in stop_cols
    rider_select = ", ru.name AS rider_name" if has_rider_id else ", NULL AS rider_name"
    triple_select = ", s.triple AS stop_triple" if has_triple else ", NULL AS stop_triple"
    rider_join = " LEFT JOIN users ru ON ru.id = s.rider_id" if has_rider_id else ""
    stops_join = " LEFT JOIN stops s ON s.order_id = o.id" if stop_cols else ""

    rows = (await conn.execute(
        f"SELECT o.id, o.user_id, o.n, o.e, o.water_bill, o.deposit_due, o.cap_charge, o.total,"
        f" o.payment_status, o.state, o.window_start, o.created_at"
        f"{triple_select}{rider_select},"
        f" COALESCE(l.dues, 0) AS customer_dues_paise,"
        f" o.rowid AS _rowid"
        f" FROM orders o"
        f"{stops_join}{rider_join}"
        f" LEFT JOIN ledger l ON l.customer_id = o.user_id"
        f" {where} ORDER BY o.rowid DESC LIMIT ?",  # noqa: S608
        (*args, limit + 1),
    )).fetchall()
    import json  # noqa: PLC0415
    data = []
    for r in rows[:limit]:
        d = dict(r)
        cash_collected = 0
        try:
            triple_raw = d.pop("stop_triple", None)
            triple_obj = json.loads(triple_raw) if isinstance(triple_raw, str) and triple_raw else (
                triple_raw if isinstance(triple_raw, dict) else {}
            )
            pod_obj = triple_obj.get("pod") if isinstance(triple_obj.get("pod"), dict) else {}
            cash_collected = int(pod_obj.get("cash") or triple_obj.get("cash") or 0)
        except Exception:
            cash_collected = 0
        d["cash_collected_paise"] = cash_collected
        data.append(d)
    next_cursor = str(rows[limit]["_rowid"]) if len(rows) > limit else ""
    return {"data": data, "next_cursor": next_cursor}


@router.post("/admin/orders/{order_id}/assign")
async def admin_assign(order_id: str, payload: AssignIn, conn=Depends(get_db_conn), user=AdminPerm("ops.dispatch")):
    return await assign_order(conn, order_id, payload.vendor_id, {"id": _uid(user), "role": "admin"})

@router.post("/admin/orders/{order_id}/reassign")
async def admin_reassign(order_id: str, payload: ReassignIn,
                  conn=Depends(get_db_conn), user=AdminPerm("ops.dispatch")):
    return await reassign_order(conn, order_id, payload.vendor_id,
                          {"id": _uid(user), "role": "admin"}, payload.reason)


@router.post("/admin/orders/{order_id}/accept")
async def admin_accept(order_id: str, conn=Depends(get_db_conn), user=AdminPerm("ops.dispatch")):
    out = await OrderRepo(conn).transition(
        order_id, "accepted", {"id": _uid(user), "role": "admin"}, "dispatcher accept")
    with WRITE_LOCK:
        await _audit(conn, user, "order.accept", "orders", order_id, "", "accepted")
        conn.commit()
    return out


@router.post("/admin/orders/{order_id}/reject")
async def admin_reject(order_id: str, payload: RejectIn,
                conn=Depends(get_db_conn), user=AdminPerm("ops.dispatch")):
    out = await OrderRepo(conn).transition(
        order_id, "rejected", {"id": _uid(user), "role": "admin"}, payload.reason)
    with WRITE_LOCK:
        await _audit(conn, user, "order.reject", "orders", order_id, "", payload.reason)
        conn.commit()
    return out


@router.post("/admin/orders/{order_id}/pack")
async def admin_pack(order_id: str, conn=Depends(get_db_conn), user=AdminPerm("ops.dispatch")):
    actor = {"id": _uid(user), "role": "admin"}
    await OrderRepo(conn).transition(order_id, "picked", actor, "dispatcher single-touch pack")
    out = await OrderRepo(conn).transition(order_id, "packed", actor, "dispatcher single-touch pack")
    with WRITE_LOCK:
        await _audit(conn, user, "order.pack", "orders", order_id, "", "packed")
        conn.commit()
    return out


@router.post("/admin/routes/{route_id}/dispatch")
async def admin_dispatch_route(route_id: str, conn=Depends(get_db_conn), user=AdminPerm("ops.dispatch")):
    actor = {"id": _uid(user), "role": "admin"}
    stops = (await conn.execute(
        "SELECT s.id, s.order_id, o.state AS order_state"
        " FROM stops s LEFT JOIN orders o ON o.id = s.order_id"
        " WHERE s.route_id = ? AND s.status = 'pending' AND s.order_id IS NOT NULL",
        (route_id,),
    )).fetchall()
    dispatched, skipped = [], []
    audit_stop_ids: list[str] = []
    for s in stops:
        ostate = s["order_state"]
        if ostate is None or str(ostate) != "assigned":
            skipped.append({"stop_id": s["id"], "state": str(ostate) if ostate else "missing"})
            continue
        await OrderRepo(conn).transition(s["order_id"], "dispatched", actor, f"route {route_id} dispatched")
        await set_delivery_window(conn, s["id"])
        audit_stop_ids.append(str(s["id"]))
        dispatched.append(s["id"])
    if audit_stop_ids:
        with WRITE_LOCK:
            for sid in audit_stop_ids:
                await _audit(conn, user, "admin.dispatch", "stops", sid, "", "dispatched")
            conn.commit()
    return {"route_id": route_id, "dispatched": dispatched, "skipped": skipped}


@router.post("/admin/orders/{order_id}/cancel-override")
async def admin_cancel_override(order_id: str, payload: CancelOverrideIn,
                          conn=Depends(get_db_conn), user=AdminPerm("ops.dispatch")):
    outcome = await OrderRepo(conn).cancel_settle(order_id, {"id": _uid(user), "role": "admin"})
    with WRITE_LOCK:
        await _audit(conn, user, "order.cancel_override", "orders", order_id, "", payload.reason)
        conn.commit()
    return outcome


@router.post("/admin/routes/generate")
async def admin_generate_routes(payload: dict, conn=Depends(get_db_conn), user=AdminPerm("ops.dispatch")):
    try:
        date, zone_id = str(payload.get("date", "")), str(payload.get("zone", payload.get("zone_id", "")))
    except AttributeError:
        raise ValidationError(message="Body must be {date, zone}.", details={})
    return await generate_routes(conn, date, zone_id, {"id": _uid(user), "role": "admin"})


@router.post("/admin/vendors/{vendor_id}/repool")
async def admin_repool(vendor_id: str, conn=Depends(get_db_conn), user=AdminPerm("ops.dispatch")):
    return await auto_repool(conn, vendor_id, {"id": _uid(user), "role": "admin"})


# -- vendors ------------------------------------------------------------------

