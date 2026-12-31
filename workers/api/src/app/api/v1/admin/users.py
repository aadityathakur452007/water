from __future__ import annotations

import datetime as _dt
import uuid

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel, Field

from app.api.auth_deps import get_current_user, require_role  # noqa: F401
from app.api.deps import get_db_conn
from app.core.errors import ConflictError, NotFoundError, ValidationError
from app.core.http_utils import user_id as _uid
from app.core.phone_utils import normalize_indian_phone
from app.core.time_utils import ist_today_iso, utc_now_iso as _now
from app.db import WRITE_LOCK
from app.db_schema import subscription_columns, user_columns
from app.repositories.admin_read_repo import AdminReadRepo
from app.repositories.customer_rate_repo import ensure_rates_table, validate_rate_paise
from app.repositories.ledger_repo import LedgerRepo
from app.services import pricing
from app.services.auth_service import AuthService
from app.api.v1.admin._common import *  # noqa: F401, F403

router = APIRouter(tags=["admin"])


class AdminCreateCustomerIn(BaseModel):
    name: str = Field(min_length=2, max_length=100)
    phone: str = Field(min_length=10, max_length=16)
    address: str = Field(default="", max_length=300)
    pincode: str = Field(default="", max_length=10)
    created_via: str = Field(default="vendor", pattern=r"^(vendor|app)$")
    vendor_id: str | None = Field(default=None, max_length=64)
    container_paise: int | None = Field(default=None, ge=2000, le=10000)
    opening_held: int = Field(default=0, ge=0, le=50)
    opening_dues_paise: int = Field(default=0, ge=0, le=500000)
    start_subscription: bool = False
    is_office: bool = False
    schedule_type: str = Field(default="daily", pattern=r"^(daily|alternate)$")
    sub_qty: int = Field(default=1, ge=1, le=100)
    sub_sku_mix: str = Field(default="container", max_length=24)
    billing_cycle: str = Field(default="monthly", pattern=r"^(daily|weekly|15_days|monthly)$")
    initial_paid_days: int = Field(default=0, ge=0, le=365)


@router.post("/admin/users", status_code=201)
async def admin_create_customer(
    payload: AdminCreateCustomerIn,
    conn=Depends(get_db_conn),
    user=AdminPerm("users.manage"),
):
    """Create a customer from Admin with explicit Shodasha App vs Vendor origin differentiation."""
    name = payload.name.strip()
    if len(name) < 2:
        raise ValidationError(message="Customer name must be at least 2 characters.")
    try:
        phone = normalize_indian_phone(payload.phone)
    except ValueError as exc:
        raise ValidationError(message=str(exc), details={"field": "phone"}) from exc

    address_text = payload.address.strip()
    pincode = payload.pincode.strip()
    if pincode and (len(pincode) != 6 or not pincode.isdigit() or pincode.startswith("0")):
        raise ValidationError(message="Enter a valid 6-digit Indian pincode.", details={"field": "pincode"})

    vendor_id = (payload.vendor_id or "").strip() or None
    if payload.created_via == "vendor" and not vendor_id:
        raise ValidationError(
            message="Select the vendor partner for vendor-entered customers.",
            details={"field": "vendor_id"},
        )
    if vendor_id:
        vrow = (await conn.execute(
            "SELECT id, name, role, suspended FROM users WHERE id = ? AND role = 'vendor'",
            (vendor_id,),
        )).fetchone()
        if vrow is None:
            raise NotFoundError(message="Selected vendor not found.", details={"vendor_id": vendor_id})
        if bool(vrow["suspended"]):
            raise ValidationError(message="Cannot assign a suspended vendor.", details={"vendor_id": vendor_id})

    existing = (await conn.execute("SELECT id, role FROM users WHERE phone = ?", (phone,))).fetchone()
    if existing is not None:
        raise ConflictError(
            message="A user with this mobile number already exists.",
            details={"phone": phone, "existing_id": str(existing["id"])},
        )

    from app.repositories.customer_rate_repo import default_vendor_pricing  # noqa: PLC0415

    _, def_sell, _ = await default_vendor_pricing(conn)
    container_paise = validate_rate_paise(
        payload.container_paise if payload.container_paise is not None else def_sell,
        "Container price",
    )
    await ensure_rates_table(conn)
    u_cols = await user_columns(conn)
    sub_cols = await subscription_columns(conn)
    now = _now()
    today_iso = ist_today_iso()
    customer_id = uuid.uuid4().hex
    is_offline = 1 if payload.created_via == "vendor" else 0
    created_by_vendor = vendor_id if payload.created_via == "vendor" else None
    sub_cap = 100 if payload.is_office else 20
    if payload.start_subscription and payload.sub_qty > sub_cap:
        raise ValidationError(
            message=f"Subscription qty must be between 1 and {sub_cap}.",
            details={"sub_qty": payload.sub_qty, "max": sub_cap},
        )
    sub_id: str | None = None

    with WRITE_LOCK:
        try:
            cols = ["id", "phone", "name", "role", "suspended", "created_at"]
            vals: list[object] = [customer_id, phone, name, "user", 0, now]
            if "assigned_vendor_id" in u_cols:
                cols.append("assigned_vendor_id")
                vals.append(vendor_id)
            if "is_offline_customer" in u_cols:
                cols.append("is_offline_customer")
                vals.append(is_offline)
            if "created_via" in u_cols:
                cols.append("created_via")
                vals.append(payload.created_via)
            if "created_by_vendor_id" in u_cols:
                cols.append("created_by_vendor_id")
                vals.append(created_by_vendor)
            if "is_office" in u_cols:
                cols.append("is_office")
                vals.append(1 if payload.is_office else 0)

            marks = ",".join("?" for _ in cols)
            await conn.execute(
                f"INSERT INTO users({', '.join(cols)}) VALUES ({marks})",  # noqa: S608
                tuple(vals),
            )

            addr_id: str | None = None
            if address_text or payload.start_subscription:
                addr_id = uuid.uuid4().hex
                await conn.execute(
                    "INSERT INTO addresses(id, user_id, label, formatted, pincode, created_at)"
                    " VALUES (?, ?, 'Home', ?, ?, ?)",
                    (addr_id, customer_id, address_text or "Registered delivery address", pincode or "462001", now),
                )

            if vendor_id and payload.created_via == "vendor":
                await conn.execute(
                    "INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise, container_paise, updated_at)"
                    " VALUES (?, ?, ?, ?, ?)",
                    (vendor_id, customer_id, container_paise, container_paise, now),
                )

            if payload.opening_held > 0 or payload.opening_dues_paise > 0:
                for sql, params in LedgerRepo(conn).build_event_stmts(
                    customer_id,
                    d_held=payload.opening_held,
                    d_dues=payload.opening_dues_paise,
                    ref=f"admin_create:{_uid(user)}",
                    actor=_uid(user),
                    reason="admin customer onboarding",
                ):
                    await conn.execute(sql, params)

            if payload.start_subscription and addr_id is not None:
                sub_id = uuid.uuid4().hex
                nxt = (_dt.date.fromisoformat(today_iso) + _dt.timedelta(days=1)).isoformat()
                sku_mix = "container"
                paid_through = (
                    (_dt.date.fromisoformat(today_iso) + _dt.timedelta(days=payload.initial_paid_days - 1)).isoformat()
                    if payload.initial_paid_days > 0 else None
                )
                created_col = ", created_at" if "created_at" in sub_cols else ""
                created_val = ", ?" if "created_at" in sub_cols else ""
                created_arg = (now,) if "created_at" in sub_cols else ()
                if "billing_cycle" in sub_cols and "paid_through_date" in sub_cols:
                    await conn.execute(
                        f"INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window,"  # noqa: S608
                        f" next_run, schedule_type, recurrence, payment_method, billing_mode,"
                        f" billing_status, credit_balance_paise, status, billing_cycle,"
                        f" paid_through_date, paid_days_count{created_col})"
                        f" VALUES (?, ?, ?, ?, ?, '', ?, ?, '', 'cod', 'monthly_postpaid', 'active', 0, 'active', ?, ?, ?{created_val})",
                        (sub_id, customer_id, addr_id, payload.sub_qty, sku_mix, nxt, payload.schedule_type,
                         payload.billing_cycle, paid_through, payload.initial_paid_days, *created_arg),
                    )
                else:
                    await conn.execute(
                        f"INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window,"  # noqa: S608
                        f" next_run, schedule_type, recurrence, payment_method, billing_mode, status{created_col})"
                        f" VALUES (?, ?, ?, ?, ?, '', ?, ?, '', 'cod', 'monthly_postpaid', 'active'{created_val})",
                        (sub_id, customer_id, addr_id, payload.sub_qty, sku_mix, nxt, payload.schedule_type, *created_arg),
                    )

            await _audit(
                conn, user, "user.create", "users", customer_id, "",
                {"created_via": payload.created_via, "vendor_id": vendor_id, "phone": phone},
            )
            conn.commit()
        except Exception:
            conn.rollback()
            raise

    return {
        "customer_id": customer_id,
        "name": name,
        "phone": phone,
        "created_via": payload.created_via,
        "created_by_vendor_id": created_by_vendor,
        "assigned_vendor_id": vendor_id,
        "is_offline_customer": bool(is_offline),
        "subscription_id": sub_id,
    }

@router.get("/admin/users")
async def admin_users(query: str | None = Query(default=None, max_length=80),
                role: str | None = Query(default=None, pattern=r"^(user|vendor|admin)$"),
                suspended: int | None = Query(default=None, ge=0, le=1),
                source: str | None = Query(default=None, pattern=r"^(vendor|app|deleted)$"),
                vendor_id: str | None = Query(default=None, max_length=64),
                unassigned: int | None = Query(default=None, ge=0, le=1),
                limit: int = Query(default=50, ge=1, le=200),
                cursor: str = Query(default=""),
                conn=Depends(get_db_conn), user=AdminPerm("users.view")):
    data, next_cursor = await AdminReadRepo(conn).users_page(
        query=(query or "").strip(), role=role or "", suspended=suspended,
        source=source or "", vendor_id=(vendor_id or "").strip(),
        unassigned=unassigned,
        limit=limit, cursor=_cursor(cursor))
    # Phase 6 S6.3: directory totals for the analytics Customers card
    # (trust-style counts ride the list read — one GROUP BY, no new route).
    from app.core.db_utils import table_cols  # noqa: PLC0415

    _live = (" WHERE (deleted_at IS NULL OR deleted_at = '')"
             if "deleted_at" in await table_cols(conn, "users") else "")
    by_role = {str(r["role"]): int(r["c"]) for r in (await conn.execute(
        f"SELECT role, COUNT(*) c FROM users{_live} GROUP BY role")).fetchall()}
    return {"data": data, "next_cursor": next_cursor,
            "counts": {"total": sum(by_role.values()), **by_role}}


class UserMarginOverrideIn(BaseModel):
    admin_margin_paise: int | None = Field(default=None, ge=0, le=10000)


@router.patch("/admin/users/{user_id}/margin")
async def admin_user_margin_patch(
    user_id: str,
    payload: UserMarginOverrideIn,
    conn=Depends(get_db_conn),
    user=AdminPerm("config.edit"),
):
    from app.repositories.customer_rate_repo import set_customer_margin_override  # noqa: PLC0415

    return await set_customer_margin_override(
        conn,
        customer_id=user_id,
        admin_margin_paise=payload.admin_margin_paise,
        actor_id=_uid(user),
    )


@router.get("/admin/users/{user_id}/detail")
async def admin_user_detail(user_id: str, conn=Depends(get_db_conn), user=AdminPerm("users.view")):
    detail = await AdminReadRepo(conn).user_detail(user_id)
    if detail is None:
        raise NotFoundError(message="User not found.", details={"id": user_id})
    return detail


@router.get("/admin/vendors/{vendor_id}/detail")
async def admin_vendor_detail(vendor_id: str, conn=Depends(get_db_conn), user=AdminPerm("users.view")):
    detail = await AdminReadRepo(conn).vendor_detail(vendor_id)
    if detail is None:
        raise NotFoundError(message="Vendor not found.", details={"id": vendor_id})
    return detail


@router.post("/admin/users/{user_id}/suspend")
async def admin_suspend_user(user_id: str, payload: SuspendIn,
                       conn=Depends(get_db_conn), user=AdminPerm("users.manage")):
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
        now = _now()
        await conn.execute(
            "UPDATE users SET suspended = 1, suspended_reason = ?, suspended_by = ?,"
            " suspended_at = ? WHERE id = ?",
            (f"[{payload.level}] {payload.reason}", _uid(user), now, user_id),
        )
        revoked = 0
        member_ids: list[str] = []
        hh_id: str | None = None
        fence_hashes: list[str] = []
        if payload.level == "suspend":
            if row["role"] == "user":
                try:
                    hh_row = (await conn.execute(
                        "SELECT id FROM households WHERE head_user_id = ?", (user_id,),
                    )).fetchone()
                    if hh_row is not None:
                        hh_id = str(hh_row["id"])
                    mem_rows = (await conn.execute(
                        "SELECT member_user_id FROM household_members"
                        " WHERE head_user_id = ? AND status = 'active' AND member_user_id IS NOT NULL",
                        (user_id,),
                    )).fetchall()
                    member_ids = [str(m["member_user_id"]) for m in mem_rows]
                except Exception:
                    pass
            target_uids = [user_id, *member_ids]
            t_marks = ",".join("?" for _ in target_uids)
            try:
                h_rows = (await conn.execute(
                    f"SELECT token_hash FROM sessions WHERE user_id IN ({t_marks}) AND revoked_at IS NULL",
                    tuple(target_uids),
                )).fetchall()
                fence_hashes = [str(h["token_hash"]) for h in h_rows if h.get("token_hash")]
            except Exception:
                fence_hashes = []
            cur = await conn.execute(
                f"UPDATE sessions SET revoked_at = ? WHERE user_id IN ({t_marks}) AND revoked_at IS NULL",
                (now, *target_uids),
            )
            revoked = cur.rowcount if cur.rowcount and cur.rowcount > 0 else 0

        repooled_stops = 0
        detached_riders = 0
        if row["role"] == "vendor":
            # 1. Deactivate vendor profile
            await conn.execute(
                "UPDATE vendor_profile SET active = 0, review_hold = 1, updated_at = ? WHERE user_id = ?",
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
                "repooled_stops": repooled_stops, "detached_riders": detached_riders,
                "household_members_revoked": len(member_ids)})
        conn.commit()
    if payload.level == "suspend":
        try:
            from app.api.auth_deps import invalidate_user_sessions_cache  # noqa: PLC0415
            from app.core.edge_cache import mark_write_fence  # noqa: PLC0415
            from app.core.worker_env import current_env  # noqa: PLC0415

            invalidate_user_sessions_cache([user_id, *member_ids])
            subjects = [f"actor_fp:{th[:16]}" for th in fence_hashes]
            if hh_id:
                subjects.append(f"household:{hh_id}")
            if subjects:
                await mark_write_fence(*subjects, ttl_s=15.0, env=current_env())
        except Exception:
            pass
    return {"user_id": user_id, "level": payload.level,
            "suspended": True, "revoked_sessions": revoked,
            "repooled_stops": repooled_stops, "detached_riders": detached_riders,
            "household_members_revoked": len(member_ids)}


@router.post("/admin/users/{user_id}/unsuspend")
async def admin_unsuspend_user(user_id: str, conn=Depends(get_db_conn), user=AdminPerm("users.manage")):
    with WRITE_LOCK:
        row = (await conn.execute("SELECT * FROM users WHERE id = ?", (user_id,))).fetchone()
        if row is None:
            raise NotFoundError(message="User not found.", details={"id": user_id})
        now = _now()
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
    conn=Depends(get_db_conn), user=AdminPerm("users.manage"),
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
    user=AdminPerm("users.manage"),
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
            repack_ids = [str(p["id"]) for p in unrouted if str(p["state"]) == "assigned"]
            if repack_ids:
                marks = ",".join("?" * len(repack_ids))
                await conn.execute(
                    f"UPDATE orders SET state = 'packed' WHERE id IN ({marks})",
                    tuple(repack_ids),
                )
            for p_order in unrouted:
                oid = str(p_order["id"])
                try:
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
    user=AdminPerm("users.manage"),
):
    from app.repositories.jar_limit_repo import JarLimitRepo

    raw_limit = payload.get("daily_limit")
    if isinstance(raw_limit, bool) or not isinstance(raw_limit, int):
        raise ValidationError(message="daily_limit must be an integer between 1 and 100.")
    return await JarLimitRepo(conn).set_daily_limit(
        customer_id=user_id,
        limit=raw_limit,
    )


@router.patch("/admin/users/{user_id}/office")
async def admin_set_user_office(
    user_id: str,
    payload: dict,
    conn=Depends(get_db_conn),
    user=AdminPerm("users.manage"),
):
    from app.repositories.jar_limit_repo import JarLimitRepo

    raw_flag = payload.get("is_office")
    if not isinstance(raw_flag, bool):
        raise ValidationError(message="is_office must be a boolean.")
    repo = JarLimitRepo(conn)
    out = await repo.set_office_flag(
        customer_id=user_id,
        is_office=raw_flag,
        actor_id=_uid(user),
    )
    if "daily_limit" in payload and payload.get("daily_limit") is not None:
        raw_limit = payload.get("daily_limit")
        if isinstance(raw_limit, bool) or not isinstance(raw_limit, int):
            raise ValidationError(message="daily_limit must be an integer between 1 and 100.")
        lim_out = await repo.set_daily_limit(customer_id=user_id, limit=raw_limit)
        out["daily_jar_limit"] = lim_out["daily_jar_limit"]
    return out


@router.get("/admin/assisted-reset-requests")
async def admin_list_assisted_reset_requests(
    status: str = "pending",
    limit: int = 50,
    conn=Depends(get_db_conn),
    user=AdminPerm("users.view"),
):
    """List customer assisted password reset requests for Admin review."""
    st = status if status in ("pending", "completed", "dismissed", "all") else "pending"
    lim = max(1, min(200, int(limit or 50)))
    try:
        if st == "all":
            rows = (await conn.execute(
                "SELECT r.id, r.user_id, r.phone, r.status, r.handled_by, r.handled_at, r.created_at,"
                " u.name AS user_name, u.assigned_vendor_id, v.name AS vendor_name"
                " FROM assisted_reset_requests r"
                " LEFT JOIN users u ON u.id = r.user_id"
                " LEFT JOIN users v ON v.id = u.assigned_vendor_id"
                " ORDER BY r.created_at DESC LIMIT ?",
                (lim,),
            )).fetchall()
        else:
            rows = (await conn.execute(
                "SELECT r.id, r.user_id, r.phone, r.status, r.handled_by, r.handled_at, r.created_at,"
                " u.name AS user_name, u.assigned_vendor_id, v.name AS vendor_name"
                " FROM assisted_reset_requests r"
                " LEFT JOIN users u ON u.id = r.user_id"
                " LEFT JOIN users v ON v.id = u.assigned_vendor_id"
                " WHERE r.status = ? ORDER BY r.created_at DESC LIMIT ?",
                (st, lim),
            )).fetchall()
    except Exception:  # noqa: BLE001 — pre-056 DB fallback
        rows = []
    return {"requests": [dict(r) for r in rows]}


@router.post("/admin/users/{user_id}/temp-password")
async def admin_issue_temp_password(
    user_id: str,
    conn=Depends(get_db_conn),
    user=AdminPerm("users.manage"),
):
    """Issue a 24h temporary password for any customer (revokes all sessions, forces change)."""
    from app.adapters.firebase import get_verifier  # noqa: PLC0415
    from app.services.auth_service import AuthService  # noqa: PLC0415

    svc = AuthService(conn, get_verifier())
    return await svc.issue_temp_password(user_id, actor_id=_uid(user))


@router.post("/admin/users/{user_id}/settle-lost-jars")
async def admin_settle_lost_jars(
    user_id: str,
    payload: dict | None = None,
    conn=Depends(get_db_conn),
    user=AdminPerm("users.manage"),
):
    from app.repositories.jar_limit_repo import JarLimitRepo  # noqa: PLC0415
    from app.services.account_deletion import settle_lost_jars  # noqa: PLC0415

    body = payload or {}
    entity_uid = await JarLimitRepo(conn)._entity_user_id(user_id)
    exit_id = str(body.get("exit_id") or f"admin:{_uid(user)}:{entity_uid}").strip()
    return await settle_lost_jars(
        conn,
        entity_uid,
        exit_id=exit_id,
        actor_id=_uid(user),
        reason=str(body.get("reason") or "unreturned jars settled by admin")[:200],
    )


