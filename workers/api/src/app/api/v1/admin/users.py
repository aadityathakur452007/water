from __future__ import annotations


from fastapi import APIRouter, Depends, Query

from app.api.auth_deps import get_current_user, require_role  # noqa: F401
from app.api.deps import get_db_conn
from app.core.errors import NotFoundError, ValidationError
from app.core.http_utils import user_id as _uid
from app.core.time_utils import utc_now_iso as _now
from app.db import WRITE_LOCK
from app.repositories.admin_read_repo import AdminReadRepo
from app.services.auth_service import AuthService
from app.api.v1.admin._common import *  # noqa: F401, F403

router = APIRouter(tags=["admin"])

@router.get("/admin/users")
async def admin_users(query: str | None = Query(default=None, max_length=80),
                role: str | None = Query(default=None, pattern=r"^(user|vendor|admin)$"),
                suspended: int | None = Query(default=None, ge=0, le=1),
                limit: int = Query(default=50, ge=1, le=200),
                cursor: str = Query(default=""),
                conn=Depends(get_db_conn), user=Admin):
    data, next_cursor = await AdminReadRepo(conn).users_page(
        query=(query or "").strip(), role=role or "", suspended=suspended,
        limit=limit, cursor=_cursor(cursor))
    # Phase 6 S6.3: directory totals for the analytics Customers card
    # (trust-style counts ride the list read — one GROUP BY, no new route).
    by_role = {str(r["role"]): int(r["c"]) for r in (await conn.execute(
        "SELECT role, COUNT(*) c FROM users GROUP BY role")).fetchall()}
    return {"data": data, "next_cursor": next_cursor,
            "counts": {"total": sum(by_role.values()), **by_role}}


@router.get("/admin/users/{user_id}/detail")
async def admin_user_detail(user_id: str, conn=Depends(get_db_conn), user=Admin):
    detail = await AdminReadRepo(conn).user_detail(user_id)
    if detail is None:
        raise NotFoundError(message="User not found.", details={"id": user_id})
    return detail


@router.get("/admin/vendors/{vendor_id}/detail")
async def admin_vendor_detail(vendor_id: str, conn=Depends(get_db_conn), user=Admin):
    detail = await AdminReadRepo(conn).vendor_detail(vendor_id)
    if detail is None:
        raise NotFoundError(message="Vendor not found.", details={"id": vendor_id})
    return detail


@router.post("/admin/users/{user_id}/suspend")
async def admin_suspend_user(user_id: str, payload: SuspendIn,
                       conn=Depends(get_db_conn), user=Admin):
    """§14.5 block: restrict (flag only) or suspend (flag + revoke all sessions).
    Never deletes the account; never touches admins (no lockout path).
    If user is a vendor:
    - deactivates vendor_profile and sets review_hold
    - auto-repools active/pending stops back to zone pool
    - disassociates attached riders and revokes their sessions
    """
    with WRITE_LOCK:
        row = (await conn.execute("SELECT * FROM users WHERE id = ?", (user_id,))).fetchone()
        if row is None:
            raise NotFoundError(message="User not found.", details={"id": user_id})
        if row["role"] == "admin":
            raise ValidationError(message="Admin accounts cannot be suspended from the panel.")
        from app.db_schema import user_columns  # noqa: PLC0415

        u_cols = await user_columns(conn)
        now = _now()
        access_val = "restricted" if payload.level == "restrict" else "suspended"
        if "access_level" in u_cols:
            await conn.execute(
                "UPDATE users SET suspended = 1, access_level = ?, suspended_reason = ?, suspended_by = ?,"
                " suspended_at = ? WHERE id = ?",
                (access_val, f"[{payload.level}] {payload.reason}", _uid(user), now, user_id),
            )
        else:
            await conn.execute(
                "UPDATE users SET suspended = 1, suspended_reason = ?, suspended_by = ?,"
                " suspended_at = ? WHERE id = ?",
                (f"[{payload.level}] {payload.reason}", _uid(user), now, user_id),
            )
        revoked = 0
        if payload.level == "suspend":
            cur = await conn.execute(
                "UPDATE sessions SET revoked_at = ? WHERE user_id = ? AND revoked_at IS NULL",
                (now, user_id),
            )
            revoked = cur.rowcount if cur.rowcount and cur.rowcount > 0 else 0

        repooled_stops = 0
        detached_riders = 0
        if row["role"] == "vendor":
            # 1. Deactivate vendor profile and take off duty
            await conn.execute(
                "UPDATE vendor_profile SET active = 0, on_duty = 0, review_hold = 1, updated_at = ? WHERE user_id = ?",
                (now, user_id),
            )
            # 2. Auto-repool active/pending stops
            from app.services.dispatch_service import auto_repool  # noqa: PLC0415
            try:
                res = await auto_repool(conn, user_id, actor=user)
                repooled_stops = int(res.get("repooled", 0))
            except Exception:
                pass
            # 3. Disassociate attached riders and revoke rider sessions
            riders = (await conn.execute(
                "SELECT id FROM users WHERE assigned_vendor_id = ? AND role = 'rider'",
                (user_id,),
            )).fetchall()
            if riders:
                detached_riders = len(riders)
                r_ids = [str(r["id"]) for r in riders]
                await conn.execute(
                    "UPDATE users SET assigned_vendor_id = NULL WHERE assigned_vendor_id = ? AND role = 'rider'",
                    (user_id,),
                )
                placeholders = ",".join("?" for _ in r_ids)
                cur_riders = await conn.execute(
                    f"UPDATE sessions SET revoked_at = ? WHERE user_id IN ({placeholders}) AND revoked_at IS NULL",
                    (now, *r_ids),
                )
                revoked += cur_riders.rowcount if cur_riders.rowcount and cur_riders.rowcount > 0 else 0

        await _audit(conn, user, f"user.{payload.level}", "users", user_id,
               {"suspended": bool(row["suspended"]), "reason": row["suspended_reason"]},
               {"level": payload.level, "reason": payload.reason, "revoked_sessions": revoked,
                "repooled_stops": repooled_stops, "detached_riders": detached_riders})
        conn.commit()
    return {"user_id": user_id, "level": payload.level,
            "suspended": True, "revoked_sessions": revoked,
            "repooled_stops": repooled_stops, "detached_riders": detached_riders}


@router.post("/admin/users/{user_id}/unsuspend")
async def admin_unsuspend_user(user_id: str, conn=Depends(get_db_conn), user=Admin):
    with WRITE_LOCK:
        row = (await conn.execute("SELECT * FROM users WHERE id = ?", (user_id,))).fetchone()
        if row is None:
            raise NotFoundError(message="User not found.", details={"id": user_id})
        from app.db_schema import user_columns  # noqa: PLC0415

        u_cols = await user_columns(conn)
        now = _now()
        if "access_level" in u_cols:
            await conn.execute(
                "UPDATE users SET suspended = 0, access_level = 'active', suspended_reason = NULL,"
                " suspended_by = NULL, suspended_at = NULL WHERE id = ?",
                (user_id,),
            )
        else:
            await conn.execute(
                "UPDATE users SET suspended = 0, suspended_reason = NULL, suspended_by = NULL,"
                " suspended_at = NULL WHERE id = ?",
                (user_id,),
            )
        if row["role"] == "vendor":
            await conn.execute(
                "UPDATE vendor_profile SET active = 1, review_hold = 0, updated_at = ? WHERE user_id = ?",
                (now, user_id),
            )
        await _audit(conn, user, "user.unsuspend", "users", user_id,
               {"suspended": bool(row["suspended"]), "reason": row["suspended_reason"]},
               {"suspended": False})
        conn.commit()
    return {"user_id": user_id, "suspended": False}


@router.post("/admin/users/{user_id}/password-reset")
async def admin_password_reset(
    user_id: str, payload: PasswordResetIn,
    conn=Depends(get_db_conn), user=Admin,
):
    """Support-only reset: new hash, all sessions revoked, admin audit row.

    There is no customer self-service reset in 034; a forgotten password is
    handled through this door.
    """
    return await AuthService(conn, None).reset_user_password(
        user_id, payload.new_password, actor_id=_uid(user)
    )


@router.post("/admin/users/{user_id}/assign-vendor")
async def admin_assign_user_vendor(
    user_id: str,
    payload: AssignUserVendorIn,
    conn=Depends(get_db_conn),
    user=Admin,
):
    """Directly assign or unassign a customer to a vendor.

    Enables admin to bind customer upon registration to a trusted vendor
    so all subsequent orders route to that vendor without repetitive manual clicks.
    """
    with WRITE_LOCK:
        target = (await conn.execute("SELECT id, name, role, assigned_vendor_id FROM users WHERE id = ?", (user_id,))).fetchone()
        if target is None:
            raise NotFoundError(message="User not found.", details={"id": user_id})

        vendor_id = (payload.vendor_id or "").strip() or None
        vendor_name = None
        if vendor_id:
            vendor = (await conn.execute("SELECT id, name, role, suspended FROM users WHERE id = ? AND role = 'vendor'", (vendor_id,))).fetchone()
            if vendor is None:
                raise NotFoundError(message="Vendor not found or not an active vendor.", details={"vendor_id": vendor_id})
            if bool(vendor["suspended"]):
                raise ValidationError(message="Cannot assign a suspended vendor.", details={"vendor_id": vendor_id})
            vendor_name = vendor["name"]

        before_vendor = target["assigned_vendor_id"]
        await conn.execute(
            "UPDATE users SET assigned_vendor_id = ? WHERE id = ?",
            (vendor_id, user_id),
        )
        await _audit(
            conn,
            user,
            "user.assign_vendor",
            "users",
            user_id,
            {"assigned_vendor_id": before_vendor},
            {"assigned_vendor_id": vendor_id},
        )
        routed_orders: list[str] = []
        routing_warnings: list[dict] = []
        if vendor_id:
            from app.services.dispatch_service import assign_order

            unrouted = (await conn.execute(
                "SELECT id, state FROM orders WHERE user_id = ? AND ("
                "  state IN ('placed', 'accepted', 'picked', 'packed')"
                "  OR (state = 'assigned' AND NOT EXISTS ("
                "    SELECT 1 FROM stops s WHERE s.order_id = orders.id AND s.status IN ('pending', 'done')"
                "  ))"
                ")",
                (user_id,),
            )).fetchall()
            actor = {"id": user["id"], "role": "admin"}
            for p_order in unrouted:
                oid = str(p_order["id"])
                try:
                    if str(p_order["state"]) == "assigned":
                        # Orphaned assigned order without active stop: fail then repool through assign_order.
                        from app.services.dispatch_service import reassign_order  # noqa: PLC0415

                        await reassign_order(conn, oid, vendor_id, "re-routed on vendor assignment", actor)
                    else:
                        await assign_order(conn, oid, vendor_id, actor)
                    routed_orders.append(oid)
                except Exception as exc:
                    routing_warnings.append({"order_id": oid, "reason": str(exc)})
        conn.commit()

    return {
        "user_id": user_id,
        "assigned_vendor_id": vendor_id,
        "assigned_vendor_name": vendor_name,
        "routed_orders": routed_orders,
        "routing_warnings": routing_warnings,
        "success": True,
    }


@router.patch("/admin/users/{user_id}/daily-limit")
async def admin_set_user_daily_limit(
    user_id: str,
    payload: dict,
    conn=Depends(get_db_conn),
    user=Admin,
):
    from app.repositories.jar_limit_repo import JarLimitRepo

    raw_limit = payload.get("daily_limit")
    if not isinstance(raw_limit, int):
        raise ValidationError(message="daily_limit must be an integer between 1 and 100.")
    with WRITE_LOCK:
        return await JarLimitRepo(conn).set_daily_limit(
            customer_id=user_id,
            limit=raw_limit,
        )


