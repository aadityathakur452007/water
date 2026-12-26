"""Own-account deletion endpoints (055, ADR-303).

Identity comes only from the Bearer session (ssdlc: no client-supplied user id);
there is deliberately no cancel endpoint — a fresh login cancels (see
``services/account_deletion.py``).
"""

from __future__ import annotations

from fastapi import APIRouter, Depends

from app.api.auth_deps import get_current_user, require_household_scope
from app.api.deps import get_db_conn
from app.core.http_utils import actor_id as _aid, entity_id as _eid
from app.services.account_deletion import deletion_status, request_deletion, settle_lost_jars

router = APIRouter(prefix="/account", tags=["account"])
_head = require_household_scope("head")


@router.post("/deletion-request")
async def post_deletion_request(user: dict = Depends(get_current_user),
                                conn=Depends(get_db_conn)):
    return await request_deletion(conn, user)


@router.get("/deletion-status")
async def get_deletion_status(user: dict = Depends(get_current_user),
                              conn=Depends(get_db_conn)):
    return await deletion_status(conn, str(user["id"]))


@router.post("/settle-lost-jars")
async def post_settle_lost_jars(
    user: dict = Depends(_head),
    conn=Depends(get_db_conn),
):
    """Settle unreturned jars at exit so held reaches 0 and dues reflect damage policy."""
    eid = _eid(user)
    return await settle_lost_jars(
        conn,
        eid,
        exit_id=f"account:{eid}",
        actor_id=_aid(user),
        reason="unreturned jars settled on customer account exit",
    )


@router.get("/export")
async def get_account_export(
    user: dict = Depends(get_current_user),
    conn=Depends(get_db_conn),
):
    """Export own-account data as JSON across all roles (user/vendor/rider).

    Never returns password hashes, tokens, or another user's rows.
    """
    from app.core.time_utils import utc_now_iso  # noqa: PLC0415

    uid = str(user["id"])
    u_row = (await conn.execute(
        "SELECT id, phone, name, email, role, language, created_at FROM users WHERE id = ?",
        (uid,),
    )).fetchone()
    profile = dict(u_row) if u_row is not None else {"id": uid}

    async def _safe_rows(sql: str, params: tuple) -> list[dict]:
        try:
            return [dict(r) for r in (await conn.execute(sql, params)).fetchall()]
        except Exception:  # noqa: BLE001 — optional tables on minimal DBs
            return []

    addresses = await _safe_rows(
        "SELECT id, type, label, formatted, landmark, pincode, lat, lng, created_at"
        " FROM addresses WHERE user_id = ? ORDER BY created_at DESC",
        (uid,),
    )
    orders = await _safe_rows(
        "SELECT id, state, items, n, e, water_bill, deposit_due, cap_charge, damage_charge_paise,"
        " total, payment_mode, payment_status, window_start, created_at"
        " FROM orders WHERE user_id = ? ORDER BY created_at DESC LIMIT 500",
        (uid,),
    )
    subscriptions = await _safe_rows(
        "SELECT id, status, schedule_type, qty, sku_mix, billing_mode, billing_cycle, created_at, canceled_at"
        " FROM subscriptions WHERE user_id = ? ORDER BY created_at DESC",
        (uid,),
    )
    ledger_rows = await _safe_rows(
        "SELECT customer_id, held, dues, deposit_paid, deposit_refunded, advance_paise"
        " FROM ledger WHERE customer_id = ?",
        (uid,),
    )
    declarations = await _safe_rows(
        "SELECT id, actor_role, duty_ref, system_total_paise, declared_paise, variance_paise,"
        " status, note, created_at FROM cash_declarations WHERE actor_id = ? ORDER BY created_at DESC LIMIT 200",
        (uid,),
    )
    return {
        "exported_at": utc_now_iso(),
        "profile": profile,
        "addresses": addresses,
        "orders": orders,
        "subscriptions": subscriptions,
        "ledger": ledger_rows[0] if ledger_rows else None,
        "cash_declarations": declarations,
    }
