from __future__ import annotations

import datetime as _dt
import hashlib
import json
import uuid

from app.db import WRITE_LOCK
from app.services.subscription._common import (  # noqa: F401
    BILLING_MODES,
    Conn,
    InsufficientCreditError,
    MAX_PLAN_JARS,
    PAYMENT_METHODS,
    RESUME_LEAD_HOURS,
    ResumeTooSoonError,
    SCHEDULE_TYPES,
    SKIP_CUTOFF_HOUR,
    SubNotFoundError,
    SubValidationError,
    _advance,
    _due_today,
    _ensure_billing_mode,
    _monthly_estimate,
    _now,
    _parse_day,
    _parse_dt,
    _row,
)

from app.services.subscription._common import reset_billing_mode_cache  # noqa: F401
from app.services.subscription.billing import SubBillingMixin
from app.services.subscription.schedule import SubScheduleMixin


class SubscriptionService(SubBillingMixin, SubScheduleMixin):
    """Owner-scoped subscription use-cases (IDOR: miss -> 404, no oracle)."""

    def __init__(self, conn: Conn):
        self._conn = conn

    async def estimate_first_cycle(
        self, user_id: str, qty: int, sku_mix: str, schedule_type: str = "daily",
    ) -> dict:
        """Phase 7 F5: server first-cycle amount (water + once-only deposit).

        Same math the doorstep order will carry: dominant-SKU water bill +
        container deposit unless the wallet already holds one. Pure read —
        the sheet shows this on Pay instead of client math.
        """
        from app.repositories.ledger_repo import LedgerRepo  # noqa: PLC0415 (lazy, light)
        from app.services import pricing  # noqa: PLC0415 (leaf module, no cycle)

        q = max(0, int(qty or 0))
        sku = "container" if str(sku_mix or "").strip().lower() == "container" else "refill"
        from app.core.config import get_settings  # noqa: PLC0415
        from app.repositories.customer_rate_repo import get_effective_rates  # noqa: PLC0415

        s = get_settings()
        base_rates = {"refill": int(s.rate_refill_paise), "container": int(s.rate_container_paise),
                      "deposit": int(s.deposit_per_jar_paise)}
        rates = await get_effective_rates(self._conn, user_id, base_rates)
        try:
            paid = int((await LedgerRepo(self._conn).get(user_id)).get("deposit_paid", 0))
        except Exception:
            paid = 0
        quote = pricing.compute_quote([{"sku": sku, "qty": q}], 0, rates,
                                      deposit_already_paid_paise=paid)
        monthly_est = _monthly_estimate(
            q, sku, schedule_type,
            refill_paise=rates["refill"], container_paise=rates["container"],
        )
        return {"water_bill": quote["water_bill"], "deposit_due": quote["deposit_due"],
                "total": quote["total"], "rate_version": quote["rate_version"],
                "monthly_estimate_paise": monthly_est,
                "monthly_topup_paise": monthly_est}

    # -- create / list ----------------------------------------------------

    async def create(self, user_id: str, payload: dict, idempotency_key: str = "") -> dict:
        qty = int(payload.get("qty", 0))
        if qty < 1:
            raise SubValidationError(message="Quantity must be >= 1.", details={})
        if qty > MAX_PLAN_JARS:
            raise SubValidationError(
                message="Maximum 10 jars per plan. Reduce the quantity.",
                details={"qty": qty, "max": MAX_PLAN_JARS})
        address_id = str(payload.get("address_id") or "").strip()
        if not address_id:
            raise SubValidationError(message="address_id required.", details={})
        if not await self._owned_address(user_id, address_id):
            raise SubNotFoundError(message="Address not found.", details={"id": address_id})
        schedule = str(payload.get("schedule_type") or "daily")
        if schedule not in SCHEDULE_TYPES:
            raise SubValidationError(
                message=f"schedule_type must be one of {', '.join(SCHEDULE_TYPES)}.",
                details={"schedule_type": schedule})
        recurrence = str(payload.get("recurrence") or "")
        payment_method = str(payload.get("payment_method") or "cod").strip().lower()
        if payment_method not in PAYMENT_METHODS:
            raise SubValidationError(
                message="Only Cash on Delivery (cod) subscriptions are supported.",
                details={"payment_method": payment_method})
        billing_mode = str(payload.get("billing_mode") or "monthly_postpaid").strip().lower()
        if billing_mode not in BILLING_MODES:
            raise SubValidationError(
                message="Only monthly_postpaid (Monthly bill · COD) subscriptions are supported.",
                details={"billing_mode": billing_mode})
        sku_mix_chk = str(payload.get("sku_mix") or "refill").strip().lower()
        if sku_mix_chk == "refill":
            from app.repositories.customer_rate_repo import vendor_supports_refill  # noqa: PLC0415
            if not await vendor_supports_refill(self._conn, user_id):
                raise SubValidationError(
                    message="Your assigned vendor supplies 20L + New Jar only (no refills).",
                    details={"code": "VENDOR_NO_REFILL"})
        key = (idempotency_key or "").strip()
        scoped = f"POST /v1/subscriptions:{key}" if key else ""
        idem_phash = hashlib.sha256(json.dumps(
            {"a": address_id, "q": qty, "s": schedule, "r": recurrence,
             "p": payment_method, "b": billing_mode},
            sort_keys=True).encode()).hexdigest() if key else ""
        if key:
            # Double-tap guard: same sheet-open key replays the minted row.
            row = (await self._conn.execute(
                "SELECT payload_hash, result FROM idempotency_keys WHERE user_id=? AND scoped_key=?",
                (user_id, scoped),
            )).fetchone()
            if row is not None:
                if row["payload_hash"] != idem_phash:
                    from app.repositories.payment_repo import PayloadMismatchError  # noqa: PLC0415 (lazy, light)

                    raise PayloadMismatchError(
                        message="Idempotency-Key was already used with a different payload.",
                        details={"user_id": user_id})
                out = json.loads(row["result"])
                out["first_cycle_estimate"] = await self.estimate_first_cycle(
                    user_id, qty, payload.get("sku_mix"), schedule)
                return out
        await _ensure_billing_mode(self._conn)
        from app.db_schema import subscription_columns  # noqa: PLC0415

        sub_cols = await subscription_columns(self._conn)
        cancel_filter = " AND canceled_at IS NULL" if "canceled_at" in sub_cols else ""
        active_row = (await self._conn.execute(
            f"SELECT COUNT(*) AS n FROM subscriptions WHERE user_id=? AND status != 'canceled'{cancel_filter}",  # noqa: S608
            (user_id,),
        )).fetchone()
        if active_row is not None and int(active_row["n"] or 0) >= 1:
            raise SubValidationError(
                message="You already have an active plan. Cancel it before starting a new one.",
                details={"active_plans": int(active_row["n"]), "max": 1})
        next_run = _parse_day(payload.get("next_run")) or self._default_next_run()
        await _ensure_billing_mode(self._conn)
        sub = {
            "id": uuid.uuid4().hex,
            "user_id": user_id,
            "address_id": address_id,
            "qty": qty,
            "sku_mix": str(payload.get("sku_mix") or "refill"),
            "window": str(payload.get("window") or ""),
            "next_run": next_run,
            "schedule_type": schedule,
            "recurrence": recurrence,
            "payment_method": "cod",
            "billing_mode": "monthly_postpaid",
            "billing_status": "active",
            "status": "active",
        }
        with WRITE_LOCK:
            try:
                await self._conn.execute(
                    "INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window,"
                    " next_run, schedule_type, recurrence, payment_method, billing_mode,"
                    " billing_status, credit_balance_paise,"
                    " tier, discount_pct, perks, status, hold_from, hold_to)"
                    " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0,"
                    " NULL, NULL, NULL, 'active', NULL, NULL)",
                    (sub["id"], user_id, address_id, qty, sub["sku_mix"], sub["window"],
                     next_run, schedule, recurrence, sub["payment_method"], sub["billing_mode"],
                     sub["billing_status"]),
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        out = await self.get_owned(user_id, sub["id"]) or sub
        out["first_cycle_estimate"] = await self.estimate_first_cycle(
            user_id, qty, payload.get("sku_mix"), schedule)
        if key:
            with WRITE_LOCK:
                try:
                    await self._conn.execute(
                        "INSERT OR IGNORE INTO idempotency_keys(user_id, scoped_key, order_id,"
                        " payload_hash, result, created_at) VALUES (?,?,?,?,?,?)",
                        (user_id, scoped, sub["id"], idem_phash,
                         json.dumps(out), _dt.datetime.now(_dt.timezone.utc).isoformat()),
                    )
                    self._conn.commit()
                except Exception:
                    self._conn.rollback()
                    raise
        return out

    async def list(self, user_id: str) -> list[dict]:
        await _ensure_billing_mode(self._conn)
        from app.core.time_utils import ist_today_iso  # noqa: PLC0415
        from app.services import pricing  # noqa: PLC0415

        today_str = ist_today_iso()
        orders_sql = (
            "SELECT o.id, o.state, o.delivery_otp, o.window_start, o.idempotency_key,"
            " o.payment_status, o.total, s.status AS stop_status, ru.name AS rider_name"
            " FROM orders o"
            " LEFT JOIN stops s ON s.order_id = o.id"
            " LEFT JOIN users ru ON ru.id = s.rider_id"
            " WHERE o.user_id = ? AND o.state IN ('placed', 'accepted', 'picked', 'packed', 'assigned', 'dispatched')"
            " AND o.idempotency_key LIKE '%sub:%'"
        )
        try:
            res_subs, res_rates, res_orders = await self._conn.batch([
                ("SELECT * FROM subscriptions WHERE user_id = ? ORDER BY rowid", (user_id,)),
                (
                    "SELECT r.refill_paise, r.container_paise"
                    " FROM users u"
                    " JOIN vendor_customer_rates r"
                    "   ON r.vendor_id = u.assigned_vendor_id AND r.customer_id = u.id"
                    " WHERE u.id = ?",
                    (user_id,),
                ),
                (orders_sql, (user_id,)),
            ])
            rrow = res_rates.fetchone()
            order_rows = res_orders.fetchall()
        except Exception:
            # Minimal test schemas may omit vendor_customer_rates, stops, or order columns like delivery_otp
            res_subs = await self._conn.execute(
                "SELECT * FROM subscriptions WHERE user_id = ? ORDER BY rowid", (user_id,),
            )
            rrow = None
            order_rows = []
            try:
                rrow = (await self._conn.execute(
                    "SELECT r.refill_paise, r.container_paise"
                    " FROM users u"
                    " JOIN vendor_customer_rates r"
                    "   ON r.vendor_id = u.assigned_vendor_id AND r.customer_id = u.id"
                    " WHERE u.id = ?",
                    (user_id,),
                )).fetchone()
            except Exception:
                pass
            try:
                order_rows = (await self._conn.execute(orders_sql, (user_id,))).fetchall()
            except Exception:
                pass
        rows = res_subs.fetchall()
        refill_p = int(rrow["refill_paise"]) if rrow is not None else pricing.REFILL_PAISE
        container_p = int(rrow["container_paise"]) if rrow is not None else pricing.CONTAINER_PAISE
        subs = [self._decorate_sub(_row(r), refill_p, container_p) for r in rows]
        if not subs:
            return []
        today_orders = {}
        for o in order_rows:
            key = o["idempotency_key"] or ""
            sub_part = key.split("sub:", 1)[1] if "sub:" in key else ""
            parts = sub_part.split(":")
            if len(parts) >= 2 and parts[1] == today_str:
                today_orders[parts[0]] = {
                    "order_id": o["id"],
                    "state": o["state"],
                    "delivery_otp": o["delivery_otp"],
                    "window_start": o["window_start"],
                    "payment_status": o["payment_status"],
                    "total": o["total"],
                    "stop_status": o["stop_status"],
                    "rider_name": o["rider_name"],
                }
        for s in subs:
            if s.get("id") in today_orders:
                s["today_order"] = today_orders[s["id"]]
        return subs

    async def get_owned(self, user_id: str, sub_id: str) -> dict | None:
        await _ensure_billing_mode(self._conn)
        row = (await self._conn.execute(
            "SELECT * FROM subscriptions WHERE id = ? AND user_id = ?", (sub_id, user_id)
        )).fetchone()
        if row is None:
            return None
        from app.repositories.config_repo import ConfigRepo  # noqa: PLC0415
        from app.repositories.customer_rate_repo import get_effective_rates  # noqa: PLC0415

        cfg = await ConfigRepo(self._conn).runtime_config()
        eff = await get_effective_rates(
            self._conn, user_id, {"refill": cfg["refill"], "container": cfg["container"]},
        )
        sub = self._decorate_sub(_row(row), eff["refill"], eff["container"])
        from app.core.time_utils import ist_today_iso  # noqa: PLC0415

        today_str = ist_today_iso()
        try:
            o = (await self._conn.execute(
                "SELECT o.id, o.state, o.delivery_otp, o.window_start, o.payment_status, o.total,"
                " s.status AS stop_status, ru.name AS rider_name"
                " FROM orders o"
                " LEFT JOIN stops s ON s.order_id = o.id"
                " LEFT JOIN users ru ON ru.id = s.rider_id"
                " WHERE o.user_id = ? AND o.state IN ('placed', 'accepted', 'picked', 'packed', 'assigned', 'dispatched')"
                " AND (o.idempotency_key = ? OR o.idempotency_key = ?)",
                (user_id, f"POST /v1/orders:sub:{sub_id}:{today_str}", f"sub:{sub_id}:{today_str}"),
            )).fetchone()
            if o is not None:
                sub["today_order"] = {
                    "order_id": o["id"],
                    "state": o["state"],
                    "delivery_otp": o["delivery_otp"],
                    "window_start": o["window_start"],
                    "payment_status": o["payment_status"],
                    "total": o["total"],
                    "stop_status": o["stop_status"],
                    "rider_name": o["rider_name"],
                }
        except Exception:
            pass
        return sub

    @staticmethod
    def _decorate_sub(
        d: dict,
        refill_paise: int | None = None,
        container_paise: int | None = None,
    ) -> dict:
        if d.get("canceled_at") or d.get("status") == "canceled":
            d["status"] = "canceled"
        d["billing_mode"] = str(d.get("billing_mode") or "monthly_postpaid")
        d["payment_method"] = str(d.get("payment_method") or "cod")
        d["billing_status"] = "canceled" if d.get("canceled_at") or d.get("status") == "canceled" else str(d.get("billing_status") or "active")
        d["credit_balance_paise"] = int(d.get("credit_balance_paise") or 0)
        due_today = _due_today(
            d.get("qty"), d.get("sku_mix"),
            refill_paise=refill_paise, container_paise=container_paise,
        )
        d["due_today_paise"] = due_today
        d["monthly_estimate_paise"] = _monthly_estimate(
            d.get("qty"), d.get("sku_mix"), d.get("schedule_type"),
            refill_paise=refill_paise, container_paise=container_paise,
        )
        d["low_balance"] = False
        return d
