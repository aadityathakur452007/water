"""Order service — business rules ONLY (no SQL here beyond repo calls, no FastAPI).

Owns: quote re-verification (server-computed money, SEC-P), policy gates
(OVER_LIMIT N>10, HOLD_BLOCKED held>3), §10 cancel matrix, reschedule guard.
Idempotency: scoped keys ``endpoint:key`` UNIQUE(user_id, scoped_key);
same-payload replay returns the original outcome, changed payload -> 422.
"""

from __future__ import annotations

import datetime as _dt
import hashlib
import json

from app.core.errors import (
    AppError,
    ConflictError,
    NotFoundError,
    RateLimitedError,
    ValidationError,
)
from app.db import WRITE_LOCK
from app.repositories.ledger_repo import LedgerRepo
from app.repositories.order_repo import (
    AlreadyCancelledError,
    OrderRepo,
)
from app.services import delivery_code

CREATE_ENDPOINT = "POST /v1/orders"
MAX_JARS_PER_ORDER = 10  # EC-O03 hard stop; >10 = tanker-stop, contact support
HOLD_BLOCK_LIMIT = 3  # VR-12: held > 3 blocks new orders until jars return
COD_MAX_PAISE = 200000  # Rs 2,000: COD cap for one order and for carried dues
RESCHEDULABLE = {"placed", "accepted", "picked", "packed"}  # pre-dispatch only


class StaleQuoteError(AppError):
    code = "STALE_QUOTE"
    status_code = 409


class OverLimitError(AppError):
    code = "OVER_LIMIT"
    status_code = 422


class HoldBlockedError(AppError):
    code = "HOLD_BLOCKED"
    status_code = 422


class CodNotAllowedError(AppError):
    code = "COD_NOT_ALLOWED"
    status_code = 422


class PayloadMismatchError(AppError):
    code = "PAYLOAD_MISMATCH"
    status_code = 422


class IdempotentReplayError(AppError):
    code = "IDEMPOTENT_REPLAY"
    status_code = 409


class CodeActiveError(AppError):
    code = "CODE_ACTIVE"
    status_code = 409


def _stop_status(stop: dict) -> str | None:
    """A tripled-but-not-closed stop is still awaiting the delivery code."""
    status = stop.get("status")
    if status == "done" and not stop.get("pod_closed"):
        return "pending"
    return status


def _delivery_view(order_state: str, stop: dict | None, order: dict | None = None) -> dict:
    if order_state == "delivered":
        return {
            "delivery_otp": None,
            "delivery_otp_expires_at": None,
            "delivery_otp_state": "used",
            "delivery_otp_reissue_available": False,
        }
    direct_otp = order.get("delivery_otp") if order else None
    if stop is not None:
        effective_code = stop.get("pod_otp") or direct_otp
        state = delivery_code.state(
            order_state=order_state,
            stop_status=_stop_status(stop),
            code=effective_code,
            code_expires_at=stop.get("pod_otp_expires_at"),
            attempts=int(stop.get("pod_attempts") or 0),
        )
        return {
            "delivery_otp": effective_code if state == "active" else (direct_otp if order_state in {"placed", "accepted", "picked", "packed", "assigned", "dispatched"} else None),
            "delivery_otp_expires_at": (
                stop.get("pod_otp_expires_at")
                if state in {"active", "expired", "locked"} else None
            ),
            "delivery_otp_state": state,
            "delivery_otp_reissue_available": delivery_code.reissue_available(
                order_state=order_state,
                stop_status=_stop_status(stop),
                code_state=state,
            ),
        }
    if direct_otp and order_state in {"placed", "accepted", "picked", "packed", "assigned", "dispatched"}:
        return {
            "delivery_otp": direct_otp,
            "delivery_otp_expires_at": None,
            "delivery_otp_state": "active",
            "delivery_otp_reissue_available": False,
        }
    return {
        "delivery_otp": None,
        "delivery_otp_expires_at": None,
        "delivery_otp_state": "none",
        "delivery_otp_reissue_available": False,
    }


def _now() -> _dt.datetime:
    return _dt.datetime.now(_dt.timezone.utc)


def _parse_dt(v: object) -> _dt.datetime | None:
    if isinstance(v, _dt.datetime):
        dt = v
    elif isinstance(v, str):
        try:
            dt = _dt.datetime.fromisoformat(v)
        except ValueError:
            return None
    else:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=_dt.timezone.utc)
    return dt


def _payload_hash(payload: dict) -> str:
    canonical = json.dumps(
        {
            "items": sorted(
                ({"sku": i["sku"], "qty": int(i["qty"])} for i in payload.get("items", [])),
                key=lambda x: (x["sku"], x["qty"]),
            ),
            "e": int(payload.get("e", 0)),
            "address_id": payload.get("address_id", ""),
            "window_start": payload.get("window_start", ""),
            "quote_hash": payload.get("quote_hash", ""),
            "quote_total": int(payload.get("quote_total", 0)),
            "payment_mode": payload.get("payment_mode", "cod"),
        },
        sort_keys=True,
        separators=(",", ":"),
    )
    return hashlib.sha256(canonical.encode()).hexdigest()


class OrderService:
    """Service-per-use-case for orders (python card: services stay DB-agnostic)."""

    def __init__(self, order_repo: OrderRepo, ledger_repo: LedgerRepo, pricing, rates: dict):
        self.orders = order_repo
        self.ledger = ledger_repo
        self.pricing = pricing
        self.rates = rates

    # -- create -----------------------------------------------------------

    async def create(
        self,
        user_id: str,
        payload: dict,
        idempotency_key: str,
        *,
        is_scheduled_subscription: bool = False,
    ) -> dict:
        if not idempotency_key or not str(idempotency_key).strip():
            raise ValidationError(message="Idempotency-Key header required.", details={})
        scoped = f"{CREATE_ENDPOINT}:{idempotency_key}"
        phash = _payload_hash(payload)
        existing = await self.orders.find_by_scoped_key(user_id, scoped)
        if existing is not None:
            self._check_replay(existing, phash)
        items = [{"sku": i["sku"], "qty": int(i["qty"])} for i in payload.get("items", [])]
        e = int(payload.get("e", 0))
        n = sum(i["qty"] for i in items)
        if n < 1 or e > n:
            raise ValidationError(message="Invalid items/empties.", details={"n": n, "e": e})
        payment_mode = str(payload.get("payment_mode") or "cod").strip().lower()
        if payment_mode not in ("upi", "cod"):
            raise ValidationError(message="payment_mode must be upi or cod.",
                                  details={"payment_mode": payment_mode})

        # Quote re-verification: recompute server-side, compare total + hash (C5).
        current_rv = str(getattr(self.pricing, "RATE_VERSION", "v1"))
        if str(payload.get("quote_rate_version", "")) != current_rv:
            raise StaleQuoteError(message="Rate version moved. Please re-quote.",
                                   details={"quote_rate_version": payload.get("quote_rate_version"),
                                            "current": current_rv})
        # Once-only wallet-held deposit: refill never, container only when
        # ledger holds < one deposit. Accept the pre-waiver quote too so old
        # /quotes estimates (full deposit) don't STALE-loop the first waived order.
        led_now = await self.ledger.get(user_id)
        held_paid = int(led_now.get("deposit_paid", 0)) - int(led_now.get("deposit_refunded", 0))
        held_jars = int(led_now.get("held", 0))
        if e > held_jars:
            # Returning more empties than the ledger says are with the customer
            # would waive a deposit that was never paid.
            raise ValidationError(
                message="Returned empties cannot exceed jars on hold.",
                details={"e": e, "held": held_jars},
            )
        from app.repositories.customer_rate_repo import (  # noqa: PLC0415
            get_effective_rates,
            vendor_supports_refill,
        )

        if any(i["sku"] == "refill" for i in items):
            if not await vendor_supports_refill(self.orders._conn, user_id):
                raise ValidationError(
                    message="Your assigned vendor supplies 20L + New Jar only (no refills).",
                    details={"code": "VENDOR_NO_REFILL"},
                )

        from app.repositories.config_repo import ConfigRepo  # noqa: PLC0415

        cfg = await ConfigRepo(self.orders._conn).runtime_config()
        cod_max = int(cfg.get("cod_max", COD_MAX_PAISE))
        base_rates = {
            "refill": int(self.rates.get("refill", cfg["refill"])),
            "container": int(self.rates.get("container", cfg["container"])),
            "deposit": int(self.rates.get("deposit", cfg["deposit"])),
        }
        eff_rates = await get_effective_rates(self.orders._conn, user_id, base_rates)
        try:
            q = self.pricing.compute_quote(
                items, e, eff_rates,
                address_id=payload.get("address_id", ""),
                window_start=payload.get("window_start", ""),
                rate_version=current_rv,
                deposit_already_paid_paise=held_paid,
            )
            q_full = self.pricing.compute_quote(
                items, e, eff_rates,
                address_id=payload.get("address_id", ""),
                window_start=payload.get("window_start", ""),
                rate_version=current_rv,
                deposit_already_paid_paise=0,
            )
        except ValueError as ex:
            raise ValidationError(message=str(ex), details={}) from ex
        if int(payload.get("quote_total", -1)) == int(q_full["total"]) and payload.get("quote_hash") == q_full["quote_hash"]:
            pass  # pre-waiver estimate: totals below use the waived q
        elif int(payload.get("quote_total", -1)) != int(q["total"]) or payload.get("quote_hash") != q["quote_hash"]:
            raise StaleQuoteError(message="Quote changed or mismatched. Please re-quote.",
                                   details={"expected_total": q["total"]})
        expires = _parse_dt(payload.get("quote_expires_at"))
        if expires is None or expires <= _now():
            raise StaleQuoteError(message="Quote expired. Please re-quote.", details={})

        from app.repositories.jar_limit_repo import JarLimitRepo

        allowance = await JarLimitRepo(self.orders._conn).get_daily_allowance(
            user_id,
            payload.get("address_id"),
            str(payload.get("window_start") or "")[:10] or None,
        )
        effective_order_max = max(MAX_JARS_PER_ORDER, int(allowance["daily_limit"]))
        if q["n_total"] > effective_order_max:
            raise OverLimitError(
                message=f"Maximum {effective_order_max} jars per order. For larger (tanker) requirements, please contact support.",
                details={"n": q["n_total"], "max": effective_order_max},
            )
        if not is_scheduled_subscription:
            if allowance["used_today"] + q["n_total"] > allowance["daily_limit"]:
                raise OverLimitError(
                    message=(
                        f"Daily limit of {allowance['daily_limit']} jars reached "
                        f"({allowance['used_today']} ordered today). Call or request your vendor for extra jars."
                    ),
                    details={
                        "used_today": allowance["used_today"],
                        "daily_limit": allowance["daily_limit"],
                        "remaining": allowance["remaining"],
                        "requested": q["n_total"],
                        "reason": "DAILY_JAR_LIMIT_REACHED",
                    },
                )
        if payment_mode == "cod" and int(q["total"]) > cod_max:
            raise CodNotAllowedError(
                message=f"Cash on Delivery is available only up to Rs {cod_max // 100:,}. "
                        "Choose UPI for this order.",
                details={"total": int(q["total"]), "max": cod_max},
            )
        if payment_mode == "cod" and int(led_now.get("dues", 0)) > cod_max:
            raise CodNotAllowedError(
                message=f"Cash on Delivery is unavailable with dues over Rs {cod_max // 100:,}. "
                        "Pay your dues or choose UPI.",
                details={"dues": int(led_now.get("dues", 0)), "max": cod_max},
            )

        # Freeze address snapshot & block IDOR access to another user's address.
        addr_snapshot = None
        try:
            from app.repositories.address_repo import AddressRepo
            addr_row = await AddressRepo(self.orders._conn).get_owned(payload["address_id"], user_id)
            if addr_row is None:
                other = (await self.orders._conn.execute(
                    "SELECT 1 FROM addresses WHERE id = ? AND user_id != ?",
                    (payload["address_id"], user_id),
                )).fetchone()
                if other is not None:
                    raise NotFoundError(message="Address not found.", details={"id": payload["address_id"]})
            if addr_row:
                addr_snapshot = json.dumps({
                    "id": addr_row.get("id"),
                    "formatted": addr_row.get("formatted"),
                    "label": addr_row.get("label"),
                    "pincode": addr_row.get("pincode"),
                    "lat": addr_row.get("lat"),
                    "lng": addr_row.get("lng"),
                    "house_no": addr_row.get("house_no"),
                    "street": addr_row.get("street"),
                    "area": addr_row.get("area"),
                    "phone": addr_row.get("phone"),
                })
        except Exception:
            pass

        window_end = self._window_end(str(payload.get("window_start", "")))
        order = {
            "user_id": user_id,
            "address_id": payload["address_id"],
            "items": items,
            "n": n,
            "e": e,
            "water_bill": q["water_bill"],
            "deposit_due": q["deposit_due"],
            "total": q["total"],
            "payment_mode": payment_mode,
            "window_start": payload["window_start"],
            "window_end": window_end,
            "idempotency_key": scoped,
            "payload_hash": phash,
            "quote_hash": q["quote_hash"],
            "quote_rate_version": current_rv,
            "_actor": user_id,
            "delivery_otp": delivery_code.mint(),
        }
        if addr_snapshot:
            order["address_snapshot_json"] = addr_snapshot
        try:
            created = await self.orders.insert(
                order,
                {"customer_id": user_id, "actor": user_id, "reason": "order deposit"},
            )
            try:
                from app.services.dispatch_service import auto_assign_trusted_vendor  # noqa: PLC0415
                auto_res = await auto_assign_trusted_vendor(self.orders._conn, created["id"], user_id)
                if auto_res is not None:
                    created["state"] = "assigned"
            except Exception:
                pass
            return created
        except ConflictError:
            # Lost a concurrent insert race: fall back to the replay path.
            existing = await self.orders.find_by_scoped_key(user_id, scoped)
            if existing is not None:
                self._check_replay(existing, phash)
            raise

    @staticmethod
    def _check_replay(existing: dict, phash: str) -> None:
        if existing.get("payload_hash") != phash:
            raise PayloadMismatchError(
                message="Idempotency-Key was already used with a different payload.",
                details={"order_id": existing["id"]},
            )
        raise IdempotentReplayError(message="Duplicate request: returning the original order.",
                                    details={"order": existing})

    # -- read -------------------------------------------------------------

    async def detail(self, user_id: str, order_id: str) -> dict:
        order = await self.orders.find_owned(order_id, user_id)
        if order is None:
            raise NotFoundError(message="Order not found.", details={"id": order_id})
        events = await self.orders.events(order_id)
        # F1/034: the delivery code is owner-only and only while the latest
        # stop is active. Expired/locked/unavailable rows expose state + reissue,
        # never a fallback code. Delivered rows are "used".
        stop = await self.orders.stop_delivery_state(order_id)
        delivery = _delivery_view(order["state"], stop, order)
        stops_ahead: int | None = None
        rider_info: dict | None = None
        if order["state"] in ("assigned", "dispatched"):
            try:
                # One join replaces three sequential reads: the pending stop,
                # its stops-ahead count, and the rider contact.
                row = (await self.orders._conn.execute(
                    "SELECT s.id, s.route_id, s.seq, s.rider_id, r.vendor_id,"
                    " (SELECT COUNT(*) FROM stops x WHERE x.route_id = s.route_id"
                    "   AND x.status = 'pending' AND x.seq < s.seq) AS ahead,"
                    " u.name AS vendor_name, u.phone AS vendor_phone,"
                    " p.name AS prof_name, p.phone AS prof_phone,"
                    " ru.name AS rider_name, ru.phone AS rider_phone"
                    " FROM stops s"
                    " JOIN routes r ON r.id = s.route_id"
                    " JOIN users u ON u.id = r.vendor_id"
                    " LEFT JOIN vendor_profile p ON p.user_id = r.vendor_id"
                    " LEFT JOIN users ru ON ru.id = s.rider_id"
                    " WHERE s.order_id = ? AND s.status = 'pending'",
                    (order_id,)
                )).fetchone()
                if row is not None:
                    stops_ahead = int(row["ahead"] or 0)
                    r_name = row["rider_name"]
                    r_phone = row["rider_phone"]
                    if not r_name or not str(r_name).strip():
                        r_name = row["prof_name"] or row["vendor_name"] or "Water Delivery Partner"
                        r_phone = row["prof_phone"] or row["vendor_phone"] or ""
                    rider_info = {
                        "name": r_name,
                        "phone": r_phone,
                        "stops_ahead": stops_ahead,
                    }
            except Exception:
                pass

        delivery_address = None
        if order.get("address_snapshot_json"):
            try:
                delivery_address = json.loads(order["address_snapshot_json"])
            except Exception:
                pass

        failure_reason = stop.get("failure_reason") if stop else None

        return {
            **order,
            "delivery_address": delivery_address,
            **delivery,
            "failure_reason": failure_reason,
            "stops_ahead": stops_ahead,
            "tracker": {"steps": ["placed", "packed", "dispatched", "delivered"], "current": order["state"]},
            "rider": rider_info,
            "bill": {
                "water_bill": order["water_bill"],
                "deposit_due": order["deposit_due"],
                "cap_charge": order["cap_charge"],
                "total": order["total"],
                "payment_status": order["payment_status"],
            },
            "events": events,
        }

    async def reissue_delivery_code(self, user_id: str, order_id: str) -> dict:
        """Owner reissue for expired/locked/unavailable, max 3/order/24h.

        The rate limit lives in ``delivery_code_reissues``: the insert, the
        stop update, and the audit row share one batch, so a concurrent pair
        can never mint more than three codes or audit a code it did not write.
        """
        order = await self.orders.find_owned(order_id, user_id)
        if order is None:
            raise NotFoundError(message="Order not found.", details={"id": order_id})
        if order["state"] != "dispatched":
            raise ConflictError(
                message="A delivery code can only be reissued after dispatch.",
                details={"state": order["state"]},
            )
        stop = await self.orders.stop_delivery_state(order_id)
        if stop is None or _stop_status(stop) != "pending":
            raise NotFoundError(
                message="This order has no active delivery stop.",
                details={"order_id": order_id},
            )
        since = (delivery_code.now() - _dt.timedelta(
            hours=delivery_code.REISSUE_WINDOW_HOURS)).isoformat()
        from app.core.db_utils import build_audit_stmt  # noqa: PLC0415

        with WRITE_LOCK:
            for attempt in range(3):
                # Re-check under the lock: a concurrent reissue may have just
                # made the code active, and the table count is the truth.
                fresh = await self.orders.stop_delivery_state(order_id)
                current = delivery_code.state(
                    order_state=order["state"],
                    stop_status=_stop_status(fresh or stop),
                    code=(fresh or stop).get("pod_otp"),
                    code_expires_at=(fresh or stop).get("pod_otp_expires_at"),
                    attempts=int((fresh or stop).get("pod_attempts") or 0),
                )
                if current not in {"expired", "locked", "unavailable"}:
                    raise CodeActiveError(
                        "The current delivery code is still active.",
                        {"state": current},
                    )
                row = (await self.orders._conn.execute(
                    "SELECT COUNT(*) c FROM delivery_code_reissues"
                    " WHERE order_id = ? AND created_at >= ?",
                    (order_id, since),
                )).fetchone()
                used = int(row["c"]) if row is not None else 0
                if used >= delivery_code.REISSUE_LIMIT:
                    raise RateLimitedError(
                        "Delivery code reissue limit reached. Try again later or contact support.",
                        {"retry_after_s": delivery_code.REISSUE_WINDOW_HOURS * 3600,
                         "limit": delivery_code.REISSUE_LIMIT},
                    )
                seq_row = (await self.orders._conn.execute(
                    "SELECT COALESCE(MAX(seq), 0) + 1 AS seq"
                    " FROM delivery_code_reissues WHERE order_id = ?",
                    (order_id,),
                )).fetchone()
                seq = int(seq_row["seq"])
                code = delivery_code.mint()
                expiry = delivery_code.expires_at()
                now = delivery_code.iso()
                guard = ("EXISTS (SELECT 1 FROM delivery_code_reissues"
                         " WHERE order_id = ? AND seq = ?)", (order_id, seq))
                stmts: list[tuple[str, tuple]] = [
                    (
                        "INSERT INTO delivery_code_reissues(order_id, seq, created_at)"
                        " SELECT ?, ?, ? WHERE EXISTS ("
                        "   SELECT 1 FROM stops s JOIN orders o ON o.id = s.order_id"
                        "   WHERE s.id = ? AND s.status = 'pending'"
                        "     AND o.state = 'dispatched')",
                        (order_id, seq, now, stop["id"]),
                    ),
                    (
                        "UPDATE stops SET pod_otp = ?, pod_otp_expires_at = ?,"
                        " pod_attempts = 0 WHERE id = ? AND status = 'pending'"
                        f" AND {guard[0]}",
                        (code, expiry, stop["id"], *guard[1]),
                    ),
                ]
                stmts.extend(await build_audit_stmt(
                    self.orders._conn, actor=user_id, actor_role="user",
                    action="order.delivery_code_reissue", entity="orders",
                    entity_id=order_id, before=current, after="active",
                    guard=guard,
                ))
                try:
                    rows = await self.orders._conn.batch(stmts)
                except Exception as e:
                    # PK(order_id, seq): another request won this sequence.
                    text = str(e).lower()
                    if ("unique" in text or "constraint" in text) and attempt < 2:
                        continue
                    raise
                self.orders._conn.commit()
                if rows[0].rowcount == 0:
                    raise NotFoundError(
                        message="This order has no active delivery stop.",
                        details={"order_id": order_id},
                    )
                return {
                    "reissued": True,
                    "delivery_otp": code,
                    "delivery_otp_expires_at": expiry,
                    "delivery_otp_state": "active",
                    "delivery_otp_reissue_available": False,
                }
            raise RateLimitedError(
                "Delivery code reissue is busy. Try again in a moment.",
                {"retry_after_s": 5, "limit": delivery_code.REISSUE_LIMIT},
            )

    async def list(self, user_id: str, limit: int = 20, cursor: str | None = None) -> dict:
        data, next_cursor = await self.orders.list_by_user(user_id, limit, cursor)
        for item in data:
            if item.get("delivery_otp") and item.get("state") in {"placed", "accepted", "picked", "packed", "assigned", "dispatched"}:
                item["delivery_otp_state"] = "active"
            elif item.get("state") == "delivered":
                item["delivery_otp_state"] = "used"
        return {"data": data, "next_cursor": next_cursor}

    # -- cancel (§10 matrix) ----------------------------------------------

    async def cancel(self, user_id: str, order_id: str, reason: str, idempotency_key: str) -> dict:
        if not idempotency_key or not str(idempotency_key).strip():
            raise ValidationError(message="Idempotency-Key header required.", details={})
        order = await self.orders.find_owned(order_id, user_id)
        if order is None:
            raise NotFoundError(message="Order not found.", details={"id": order_id})
        scoped = f"POST /v1/orders/{order_id}/cancel:{idempotency_key}"
        phash = hashlib.sha256(reason.encode()).hexdigest()
        stored = await self._idem_get(user_id, scoped)
        if stored is not None:
            if stored["payload_hash"] != phash:
                raise PayloadMismatchError(
                    message="Idempotency-Key was already used with a different payload.",
                    details={"order_id": order_id},
                )
            return json.loads(stored["result"])  # same-outcome replay, zero new writes
        state = order["state"]
        if state == "cancelled":
            # Different key, already settled: same outcome, no second refund row.
            raise AlreadyCancelledError(
                message="Order already cancelled.",
                details=await self._cancelled_outcome(order_id),
            )
        if state == "delivered":
            raise ConflictError(
                message="Delivered orders cannot be cancelled. Please raise a complaint.",
                details={"from": state, "to": "cancelled"},
            )
        outcome = await self.orders.cancel_settle(order_id, {"id": user_id, "role": "user"})
        await self._idem_put(user_id, scoped, order_id, phash, outcome)
        return outcome

    async def _cancelled_outcome(self, order_id: str) -> dict:
        row = (await self.orders._conn.execute(
            "SELECT id, user_id, deposit_due FROM orders WHERE id = ?", (order_id,)
        )).fetchone()
        refund = (await self.orders._conn.execute(
            "SELECT id, payment_id, amount, method, status, claimed_by, claimed_at"
            " FROM refunds WHERE order_id = ?",
            (order_id,),
        )).fetchone()
        return {
            "order_id": order_id,
            "state": "cancelled",
            "bill_total": 0,
            "deposit_reversed": int(row["deposit_due"]) if row else 0,
            "refund": dict(refund) if refund is not None else None,
        }

    async def confirm_delivery(
        self,
        user_id: str,
        order_id: str,
        received: bool,
        cash_paid: bool = True,
        notes: str = "",
        reschedule_today: bool = False,
    ) -> dict:
        """Customer self-confirmation for assigned/dispatched deliveries with settlement guard."""
        import uuid

        from app.core.state_machines import (
            RESCHEDULABLE_ORDER_STATES,
            validate_delivery_resolution,
            validate_order_transition,
        )
        from app.core.time_utils import ist_today_iso

        order = await self.orders.find_owned(order_id, user_id)
        if order is None:
            raise NotFoundError(message="Order not found.", details={"id": order_id})

        state = str(order["state"])
        if state == "delivered":
            return await self.detail(user_id, order_id)
        if state not in ("assigned", "dispatched"):
            raise ConflictError(
                message=f"Cannot confirm delivery while order is {state}.",
                details={"state": state},
            )

        if not received:
            if reschedule_today:
                if state not in RESCHEDULABLE_ORDER_STATES:
                    raise ConflictError(
                        message="Dispatched orders cannot be self-rescheduled to today.",
                        details={"state": state},
                    )
                today_str = ist_today_iso()
                new_start = f"{today_str}T07:00:00+05:30"
                with WRITE_LOCK:
                    await self.orders._conn.execute(
                        "UPDATE orders SET window_start = ? WHERE id = ?",
                        (new_start, order_id),
                    )
                    await self.orders._event(
                        order_id, state, state, user_id, "user",
                        "stale order rescheduled to today morning by customer"
                    )
                    self.orders._conn.commit()
                return await self.detail(user_id, order_id)
            return await self.cancel(
                user_id=user_id,
                order_id=order_id,
                reason="customer_reported_not_delivered",
                idempotency_key=f"self_confirm_cancel:{order_id}",
            )

        # Validate state transition and payment settlement before touching ledger/orders.
        validate_order_transition(state, "delivered", actor_role="vendor")
        pmode = str(order.get("payment_mode") or "cod").lower()
        pstatus = str(order.get("payment_status") or "unpaid").lower()
        is_sub = "sub:" in str(order.get("idempotency_key") or "")
        total_amount = int(order.get("total") or 0)
        ok, reason = validate_delivery_resolution(
            payment_mode=pmode,
            payment_status=pstatus,
            is_subscription=is_sub,
            cash_collected=(pmode == "cod" and cash_paid),
            unpaid_today=(pmode == "cod" and not cash_paid),
            amount_due=total_amount,
        )
        if not ok:
            raise ConflictError(
                message=f"Cannot confirm delivery: {reason}.",
                details={"reason": reason, "payment_mode": pmode, "payment_status": pstatus},
            )

        raw_items = order.get("items")
        try:
            items = json.loads(raw_items) if isinstance(raw_items, str) else (raw_items or [])
            delivered_jars = sum(max(0, int(it.get("qty", 0))) for it in items) if items else max(1, int(order.get("n") or 1))
        except Exception:
            delivered_jars = max(1, int(order.get("n") or 1))
        returned_empties = max(0, int(order.get("e") or 0))
        led_now = await self.ledger.get(user_id)
        cur_held = int(led_now.get("held", 0) or 0)
        d_held = max(-cur_held, delivered_jars - returned_empties)
        now_iso = _dt.datetime.now(_dt.timezone.utc).isoformat()

        with WRITE_LOCK:
            upd = await self.orders._conn.execute(
                "UPDATE orders SET state = 'delivered' WHERE id = ? AND state IN ('assigned', 'dispatched')",
                (order_id,),
            )
            if not getattr(upd, "rowcount", 0):
                self.orders._conn.rollback()
                raise ConflictError(message="Order state changed concurrently.", details={"id": order_id})

            await self.orders._conn.execute(
                "UPDATE stops SET status = 'done', synced_at = ? WHERE order_id = ? AND status = 'pending'",
                (now_iso, order_id),
            )
            if d_held != 0:
                await LedgerRepo(self.orders._conn).apply_event(
                    customer_id=user_id,
                    d_held=d_held,
                    ref=f"order:{order_id}",
                    actor=user_id,
                    reason="customer self-confirmed delivery (+jar custody)",
                    commit=False,
                )
            if pmode == "cod":
                if cash_paid:
                    await self.orders._conn.execute(
                        "UPDATE orders SET payment_status = 'paid_cash' WHERE id = ?",
                        (order_id,),
                    )
                    existing_p = (await self.orders._conn.execute(
                        "SELECT id FROM payments WHERE order_id = ? AND status IN ('paid', 'paid_cash')",
                        (order_id,),
                    )).fetchone()
                    if not existing_p:
                        await self.orders._conn.execute(
                            "INSERT INTO payments (id, order_id, user_id, amount, status, method, created_at) VALUES (?, ?, ?, ?, 'paid', 'cod', ?)",
                            (uuid.uuid4().hex, order_id, user_id, total_amount, now_iso),
                        )
                        if total_amount > 0:
                            stop_v = (await self.orders._conn.execute(
                                "SELECT r.vendor_id FROM stops s JOIN routes r ON r.id = s.route_id"
                                " WHERE s.order_id = ? LIMIT 1",
                                (order_id,),
                            )).fetchone()
                            if stop_v is not None and stop_v["vendor_id"]:
                                await self.orders._conn.execute(
                                    "UPDATE vendor_profile SET in_hand = in_hand + ? WHERE user_id = ?",
                                    (total_amount, stop_v["vendor_id"]),
                                )
                else:
                    await self.orders._conn.execute(
                        "UPDATE orders SET payment_status = 'unpaid' WHERE id = ?",
                        (order_id,),
                    )
                    if total_amount > 0:
                        await LedgerRepo(self.orders._conn).apply_event(
                            customer_id=user_id,
                            d_dues=total_amount,
                            ref=f"order:{order_id}",
                            actor=user_id,
                            reason="unpaid doorstep cash added to dues on self-confirmation",
                            commit=False,
                        )

            await self.orders._event(
                order_id, state, "delivered", user_id, "user",
                f"delivered: customer self-attestation (cash_paid={cash_paid}, notes={notes})"
            )
            self.orders._conn.commit()

        return await self.detail(user_id, order_id)

    # -- reschedule (pre-dispatch only) ------------------------------------

    async def reschedule(self, user_id: str, order_id: str, window_start: str,
                     idempotency_key: str = "") -> dict:
        order = await self.orders.find_owned(order_id, user_id)
        if order is None:
            raise NotFoundError(message="Order not found.", details={"id": order_id})
        if order["state"] not in RESCHEDULABLE:
            raise ConflictError(
                message="Reschedule is allowed only before dispatch. Call support to cancel instead.",
                details={"from": order["state"], "to": order["state"]},
            )
        key = (idempotency_key or "").strip()
        scoped = f"POST /v1/orders/{order_id}/reschedule:{key}" if key else ""
        phash = hashlib.sha256(str(window_start).encode()).hexdigest() if key else ""
        if key:
            # Retry-safe window moves: same key+window replays the stored row.
            existing = await self._idem_get(user_id, scoped)
            if existing is not None:
                if existing.get("payload_hash") != phash:
                    raise PayloadMismatchError(
                        message="Idempotency-Key was already used with a different payload.",
                        details={"order_id": order_id})
                return json.loads(existing["result"])
        out = await self.orders.update_window(
            order_id, window_start, self._window_end(window_start), {"id": user_id, "role": "user"})
        if key:
            await self._idem_put(user_id, scoped, order_id, phash, out)
        return out

    async def set_instructions(self, user_id: str, order_id: str, note: str) -> dict:
        """Owner delivery note: pre-dispatch states only, ≤500 chars."""
        order = await self.orders.find_owned(order_id, user_id)
        if order is None:
            raise NotFoundError(message="Order not found.", details={"id": order_id})
        if order["state"] not in RESCHEDULABLE:
            raise ConflictError(
                message="Instructions can only change before dispatch.",
                details={"from": order["state"], "to": order["state"]},
            )
        text = str(note or "").strip()
        if len(text) > 500:
            raise ValidationError(message="Instructions must be at most 500 characters.", details={})
        try:
            cols = {r["name"] for r in (await self.orders._conn.execute(
                "SELECT name FROM pragma_table_info('orders')")).fetchall()}
        except Exception:
            cols = set()
        if "instructions" not in cols:
            raise ValidationError(message="Instructions need migration 016 applied.", details={})
        return await self.orders.update_instructions(
            order_id, text, {"id": user_id, "role": "user"})

    async def tracking(self, user_id: str, order_id: str) -> dict:
        """Status-only tracking resource (no bill/ledger): state + tracker +
        rider + window + delivery code + event timeline, owner-scoped."""
        d = await self.detail(user_id, order_id)
        return {
            "order_id": d["id"],
            "state": d["state"],
            "failure_reason": d.get("failure_reason"),
            "tracker": d["tracker"],
            "rider": d["rider"],
            "window_start": d.get("window_start"),
            "window_end": d.get("window_end"),
            "delivery_otp": d["delivery_otp"],
            "delivery_otp_expires_at": d["delivery_otp_expires_at"],
            "delivery_otp_state": d["delivery_otp_state"],
            "delivery_otp_reissue_available": d["delivery_otp_reissue_available"],
            "events": d["events"],
        }

    # -- internals --------------------------------------------------------

    @staticmethod
    def _window_end(window_start: str) -> str:
        dt = _parse_dt(window_start)
        if dt is None:
            return ""
        return (dt + _dt.timedelta(minutes=30)).isoformat()

    async def _idem_get(self, user_id: str, scoped: str) -> dict | None:
        row = (await self.orders._conn.execute(
            "SELECT payload_hash, result FROM idempotency_keys WHERE user_id = ? AND scoped_key = ?",
            (user_id, scoped),
        )).fetchone()
        return dict(row) if row is not None else None

    async def _idem_put(self, user_id: str, scoped: str, order_id: str, phash: str, outcome: dict) -> None:
        from app.db import WRITE_LOCK

        with WRITE_LOCK:
            await self.orders._conn.execute(
                "INSERT OR IGNORE INTO idempotency_keys(user_id, scoped_key, order_id,"
                " payload_hash, result, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                (user_id, scoped, order_id, phash, json.dumps(outcome), _now().isoformat()),
            )
            self.orders._conn.commit()
