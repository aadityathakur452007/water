from __future__ import annotations

import hashlib
import hmac
import json
import logging

from app.core.errors import AppError, ConflictError, NotFoundError, ValidationError
from app.db import WRITE_LOCK
from app.db_schema import stop_columns
from app.repositories.order_repo import OrderRepo
from app.services import delivery_code
from app.services.vendor._common import (
    CASH_ENDPOINT,
    DeliveryCodeExpiredError,
    DeliveryCodeUnavailableError,
    GPS_FLAG_M,
    POD_MAX_ATTEMPTS,
    PayloadMismatchError,
    PodLockedError,
    StaleStopError,
    TRIPLE_ENDPOINT,
    _haversine_m,
    _now,
    _parse_items,
    _pod_lifecycle,
    _stop_field_cols,
    _today,
    _triple_core,
    apply_stop_cap_and_damage_charges,
    assert_fulls_within_expected,
    is_otp_required_for_stop,
    reprice_order_for_partial_delivery,
    resolve_stop_coords,
    resolved_stop_fulls,
)

log = logging.getLogger(__name__)

class VendorRoutesMixin:
    async def today_route(self, vendor_id: str, date: str | None = None) -> dict:
        day = date or _today()
        extra = await _stop_field_cols(self._conn)
        ij = ", s.items_json" if extra["items_json"] else ""
        ins = ", o.instructions" if extra["instructions"] else ""
        fr = ", s.failure_reason" if extra["failure_reason"] else ""
        asnap = ", o.address_snapshot_json" if extra["address_snapshot_json"] else ""
        rid_col = ", s.rider_id, ru.name AS rider_name" if extra["rider_id"] else ""
        rid_join = " LEFT JOIN users ru ON ru.id = s.rider_id" if extra["rider_id"] else ""
        rec_col = ", s.receipt_state" if extra["receipt_state"] else ""
        from app.db_schema import (  # noqa: PLC0415
            order_columns,
            subscription_columns,
            user_columns,
            vendor_customer_rates_columns,
            vendor_profile_columns,
        )
        u_cols = await user_columns(self._conn)
        o_cols = await order_columns(self._conn)
        vcr_cols = await vendor_customer_rates_columns(self._conn)
        vp_cols = await vendor_profile_columns(self._conn)
        pw_col = ", u.password_hash" if "password_hash" in u_cols else ""
        off_col = ", u.is_offline_customer" if "is_offline_customer" in u_cols else ""
        req_user_otp_col = ", u.require_delivery_otp" if "require_delivery_otp" in u_cols else ""
        req_ord_otp_col = ", o.require_otp" if "require_otp" in o_cols else ""
        has_origin = "created_via" in u_cols
        orig_col = ", u.created_via" if has_origin else ""
        has_vcr = "container_paise" in vcr_cols
        vcr_col = ", vcr.container_paise AS custom_container_paise" if has_vcr else ""
        vcr_join = " LEFT JOIN vendor_customer_rates vcr ON vcr.vendor_id = r.vendor_id AND vcr.customer_id = s.customer_id" if has_vcr else ""
        vp_sell_col = ", vp.customer_sell_paise AS vp_sell_paise" if "customer_sell_paise" in vp_cols else ", NULL AS vp_sell_paise"
        vp_join = " LEFT JOIN vendor_profile vp ON vp.user_id = r.vendor_id" if "customer_sell_paise" in vp_cols else ""
        res_route, res_stops = await self._conn.batch([
            (
                f"SELECT r.id, r.date, r.vendor_id, r.zone, r.status{vp_sell_col}"
                f" FROM routes r{vp_join} WHERE r.vendor_id = ? AND r.date = ?",
                (vendor_id, day),
            ),
            (
                "SELECT s.id, s.route_id, s.order_id, s.return_id, s.customer_id, s.seq,"
                " s.fulls_exp, s.empties_exp, s.version, s.triple, s.status, s.synced_at,"
                " o.payment_mode, o.payment_status, o.total, o.deposit_due, o.state AS order_state,"
                " o.window_start, o.items AS order_items, o.idempotency_key AS order_idempotency_key,"
                " a.label AS address_label, a.formatted AS address_text, a.pincode, a.lat, a.lng,"
                f" u.name AS customer_name, u.phone AS customer_phone{pw_col}{off_col}{orig_col}{req_user_otp_col}{req_ord_otp_col}"
                f"{rid_col}{rec_col}{vcr_col}{ij}{ins}{fr}{asnap}"
                " FROM stops s"
                " JOIN routes r ON r.id = s.route_id"
                " LEFT JOIN orders o ON o.id = s.order_id"
                " LEFT JOIN returns ret ON ret.id = s.return_id"
                " LEFT JOIN addresses a ON a.id = COALESCE(o.address_id, ret.address_id)"
                " LEFT JOIN users u ON u.id = s.customer_id"
                f"{rid_join}{vcr_join}"
                " WHERE r.vendor_id = ? AND (r.date = ? OR substr(o.window_start, 1, 10) = ?)"
                " ORDER BY s.seq",
                (vendor_id, day, day),
            ),
        ])
        route = res_route.fetchone()
        rows = res_stops.fetchall()
        if route is None and not rows:
            return {"route": None, "stops": [], "loading": {"take_fulls": 0, "expect_empties": 0}, "skip": []}
        if route is None and rows:
            route = (await self._conn.execute(
                "SELECT id, date, vendor_id, zone, status FROM routes WHERE id = ?",
                (rows[0]["route_id"],),
            )).fetchone()
        stops = [self._stop_out(dict(r)) for r in rows]

        cust_ids = list({s["customer_id"] for s in stops if s.get("customer_id")})
        order_ids = list({s["order_id"] for s in stops if s.get("order_id")})
        held_by_customer: dict[str, int] = {}
        dues_by_customer: dict[str, int] = {}
        paid_by_order: dict[str, int] = {}
        dues_posted_orders: set[str] = set()
        sub_meta_by_cust: dict[str, dict] = {}
        batch2: list[tuple[str, tuple]] = []
        if cust_ids:
            cph = ",".join("?" for _ in cust_ids)
            batch2.append((
                f"SELECT customer_id, held, dues FROM ledger WHERE customer_id IN ({cph})",  # noqa: S608
                tuple(cust_ids),
            ))
            sub_cols = await subscription_columns(self._conn)
            bc_sel = "billing_cycle" if "billing_cycle" in sub_cols else "'monthly' AS billing_cycle"
            pt_sel = "paid_through_date" if "paid_through_date" in sub_cols else "NULL AS paid_through_date"
            batch2.append((
                f"SELECT user_id, status, {bc_sel}, {pt_sel} FROM subscriptions WHERE user_id IN ({cph})",  # noqa: S608
                tuple(cust_ids),
            ))
        if order_ids:
            oph = ",".join("?" for _ in order_ids)
            batch2.append((
                f"SELECT o.id AS order_id,"  # noqa: S608
                f" COALESCE((SELECT SUM(p.amount) FROM payments p WHERE p.order_id = o.id AND p.status IN ('paid', 'partial')), 0) AS s,"
                f" EXISTS(SELECT 1 FROM ledger_events le WHERE le.ref_type = 'order' AND le.ref_id = o.id AND le.kind = 'dues' AND le.d_dues > 0) AS dues_posted"
                f" FROM orders o WHERE o.id IN ({oph})",
                tuple(order_ids),
            ))
        if batch2:
            b2_res = await self._conn.batch(batch2)
            idx = 0
            if cust_ids:
                for lr in b2_res[idx].fetchall():
                    lcid = str(lr["customer_id"])
                    held_by_customer[lcid] = max(0, int(lr["held"] or 0))
                    dues_by_customer[lcid] = max(0, int(lr["dues"] or 0))
                idx += 1
                for sr in b2_res[idx].fetchall():
                    uid = str(sr["user_id"])
                    if uid not in sub_meta_by_cust or sr["status"] == "active":
                        sub_meta_by_cust[uid] = {
                            "billing_cycle": sr["billing_cycle"] or "monthly",
                            "paid_through_date": sr["paid_through_date"],
                        }
                idx += 1
            if order_ids:
                for pr in b2_res[idx].fetchall():
                    oid_k = str(pr["order_id"])
                    paid_by_order[oid_k] = int(pr["s"] or 0)
                    if int(pr["dues_posted"] or 0):
                        dues_posted_orders.add(oid_k)

        from app.repositories.customer_rate_repo import vendor_pricing  # noqa: PLC0415

        _vp_sell = route.get("vp_sell_paise") if route is not None else None
        if _vp_sell is not None:
            vendor_sell = int(_vp_sell)
        else:
            _, vendor_sell = await vendor_pricing(self._conn, vendor_id)

        seen_dues_customers: set[str] = set()
        for s in stops:
            # Address snapshot overlay: frozen address snapshot takes precedence
            # so customer address book edits do not drift an in-flight delivery stop
            if s.get("address_snapshot_json"):
                try:
                    snap = json.loads(s["address_snapshot_json"]) if isinstance(s["address_snapshot_json"], str) else s["address_snapshot_json"]
                    if isinstance(snap, dict):
                        if snap.get("formatted"):
                            s["address_text"] = snap["formatted"]
                        if snap.get("label"):
                            s["address_label"] = snap["label"]
                        if snap.get("pincode"):
                            s["pincode"] = snap["pincode"]
                        if snap.get("customer_name"):
                            s["customer_name"] = snap["customer_name"]
                        if snap.get("customer_phone") or snap.get("phone"):
                            s["customer_phone"] = snap.get("customer_phone") or snap.get("phone")
                except Exception:
                    pass
            held = int(held_by_customer.get(s.get("customer_id"), 0))
            qty = max(1, int(s.get("fulls_exp") or 1))
            s["jars_held"] = held
            s["max_empties"] = max(held, qty)
            s["hold_blocked"] = False
            raw_pw = s.pop("password_hash", None)
            raw_off = s.pop("is_offline_customer", None)
            raw_u_otp = s.pop("require_delivery_otp", None)
            raw_o_otp = s.pop("require_otp", None)
            if "is_offline_customer" in u_cols:
                s["is_offline_customer"] = bool(int(raw_off or 0))
            else:
                s["is_offline_customer"] = not bool((str(raw_pw or "")).strip())
            if s["is_offline_customer"] or not s.get("order_id"):
                s["otp_required"] = False
            elif raw_o_otp is not None:
                s["otp_required"] = bool(int(raw_o_otp))
            elif raw_u_otp is not None:
                s["otp_required"] = bool(int(raw_u_otp))
            else:
                s["otp_required"] = True
            rlat, rlng, psrc = resolve_stop_coords(
                s.get("lat"), s.get("lng"), s.get("address_snapshot_json")
            )
            s["lat"] = rlat
            s["lng"] = rlng
            s["pin_source"] = psrc
            sub_meta = sub_meta_by_cust.get(s.get("customer_id") or "", {})
            paid_through = sub_meta.get("paid_through_date")
            s["billing_cycle"] = sub_meta.get("billing_cycle", "monthly")
            s["paid_through_date"] = paid_through
            is_covered_advance = bool(paid_through and str(paid_through) >= day and s.get("is_subscription"))
            s["is_advance_paid"] = is_covered_advance
            s["paid_sum"] = int(paid_by_order.get(s.get("order_id"), 0))
            cid_s = s.get("customer_id") or ""
            raw_dues = dues_by_customer.get(cid_s, 0)
            s["dues"] = raw_dues
            raw_cc = s.pop("custom_container_paise", None)
            is_vc = str(s.get("created_via") or ("vendor" if s["is_offline_customer"] else "app")).lower() == "vendor"
            container_p = int(raw_cc) if (is_vc and raw_cc is not None) else vendor_sell
            s["container_paise"] = container_p
            s["daily_rate_paise"] = self._calc_daily_rate_paise(s.get("items"), qty, container_p)
            triple_obj = s.get("triple") if isinstance(s.get("triple"), dict) else {}
            pod_obj = triple_obj.get("pod") if isinstance(triple_obj.get("pod"), dict) else {}
            s["cash_collected"] = int(pod_obj.get("cash") or triple_obj.get("cash") or 0)
            s["unpaid_today"] = bool(triple_obj.get("unpaid_today") or s.get("payment_status") == "unpaid_udhaar")
            is_sub = bool(s.get("is_subscription"))
            is_paid = (s.get("payment_status") or "").lower() in ("paid", "paid_upi", "paid_cash")
            is_link_sent = (s.get("payment_status") or "").lower() == "link_sent"
            is_closed = s.get("status") in ("cancelled", "failed") or s.get("order_state") == "cancelled"
            oid_s = str(s.get("order_id") or "")
            already_in_dues = oid_s in dues_posted_orders
            if is_sub or is_covered_advance or is_paid or is_link_sent or s["unpaid_today"] or is_closed or already_in_dues:
                order_rem = 0
            else:
                order_rem = max(0, int(s.get("total") or 0) - s["paid_sum"])
            dues_for_stop = 0
            if not is_sub and raw_dues > 0 and s.get("status") == "pending" and not s["unpaid_today"] and cid_s and cid_s not in seen_dues_customers:
                dues_for_stop = raw_dues
                seen_dues_customers.add(cid_s)
            s["order_amount_due"] = order_rem
            s["past_dues"] = dues_for_stop
            s["amount_due"] = order_rem + dues_for_stop
        # TODO: SKIP list also covers paused subs / late skips once scheduler lands.
        active_stops = [
            s for s in stops
            if s.get("status") not in ("cancelled", "failed")
            and s.get("order_state") != "cancelled"
        ]
        return {
            "route": dict(route),
            "stops": stops,
            "loading": {
                "take_fulls": sum(s["fulls_exp"] for s in active_stops),
                "expect_empties": sum(s["empties_exp"] for s in active_stops),
            },
            "skip": [s for s in stops if s["status"] == "skipped"],
        }

    # 016: zone-scoped placed pool — a vendor sees ONLY placed orders whose
    # address pincode falls in a zone they serve (vendor_zones). Matching
    # semantics mirror dispatch_service.order_zone (exact pincode-cluster
    # token match); NULL/unzoned pincodes match nothing, so unzoned orders
    # stay admin-queue-only (contract §9.1). Proves no cross-vendor read.
    async def placed_pool(self, vendor_id: str, limit: int = 50) -> dict:
        from app.core.db_utils import table_cols  # noqa: PLC0415

        user_cols = await table_cols(self._conn, "users")
        has_assigned = "assigned_vendor_id" in user_cols
        assigned_clause = "u.assigned_vendor_id = ? OR " if has_assigned else ""
        params: tuple = (vendor_id, vendor_id, max(1, min(int(limit), 50))) if has_assigned else (vendor_id, max(1, min(int(limit), 50)))
        rows = (await self._conn.execute(
            "SELECT o.id AS order_id, o.user_id AS customer_id, u.name AS customer_name,"
            " o.n, o.total, o.deposit_due, o.payment_mode, o.payment_status, o.window_start,"
            " a.label AS address_label, a.formatted AS address_text, a.pincode"
            " FROM orders o"
            " LEFT JOIN addresses a ON a.id = o.address_id"
            " LEFT JOIN users u ON u.id = o.user_id"
            " WHERE o.state = 'placed' AND o.id NOT IN"
            " (SELECT order_id FROM stops WHERE order_id IS NOT NULL)"
            f" AND ({assigned_clause}EXISTS ("
            "   SELECT 1 FROM zones z JOIN vendor_zones vz"
            "   ON vz.zone_id = z.id AND vz.vendor_id = ?"
            "   WHERE z.active = 1"
            "     AND instr(',' || replace(COALESCE(z.pincodes, ''), ' ', '') || ',', ',' || a.pincode || ',') > 0"
            " ))"
            " ORDER BY o.created_at DESC LIMIT ?",
            params,
        )).fetchall()
        return {"data": [dict(r) for r in rows]}

    async def get_stop(self, vendor_id: str, stop_id: str) -> dict:
        return self._stop_out(await self._owned_stop(vendor_id, stop_id))

    # -- triple -------------------------------------------------------------------

    async def triple_commit(self, vendor_id: str, stop_id: str, payload: dict,
                      idempotency_key: str = "") -> dict:
        """One atomic commit: version fence → invariant → ledger → stop row.

        Stale version → 409 STALE_STOP. tendered−change≠cash → 400. Ledger
        never-negative → 422 (propagates from LedgerRepo, no partial write).
        Same-key replay → stored outcome (checked BEFORE the version fence so
        a retried success never 409s); same-payload replay → current row.
        Every successful commit bumps stops.version so a concurrent retry or
        edited offline replay with the old version fences instead of
        double-applying the ledger.
        """
        from app.services.dispatch_service import write_audit  # noqa: PLC0415 (lazy, lock-safe)

        version = payload.get("version")
        if version is None:
            raise ValidationError(message="version is required.", details={})
        core = _triple_core(payload)
        if any(v < 0 for v in core.values()):
            raise ValidationError(message="Triple counts must be >= 0.", details=core)
        tendered, change = payload.get("tendered"), payload.get("change_given")
        if tendered is not None and change is not None and int(tendered) - int(change) != core["cash"]:
            raise ValidationError(
                message="tendered − change must equal cash.",
                details={"tendered": tendered, "change_given": change, "cash": core["cash"]},
            )
        scoped = f"{TRIPLE_ENDPOINT}:{idempotency_key}" if idempotency_key else ""
        phash = hashlib.sha256(json.dumps(core, sort_keys=True).encode()).hexdigest()
        with WRITE_LOCK:
            stop = await self._owned_stop(vendor_id, stop_id)
            if scoped:
                stored = await self._idem_get(vendor_id, scoped)
                if stored is not None:
                    if stored["payload_hash"] != phash:
                        raise PayloadMismatchError(
                            message="Idempotency-Key was already used with a different payload.",
                            details={"stop_id": stop_id},
                        )
                    return json.loads(stored["result"])
            current = json.loads(stop["triple"]) if stop["triple"] else {}
            if stop["status"] == "done" and current and _triple_core(current) == core:
                # Same-payload replay (keyless sync retry after a bump):
                # this IS our commit — return it, never 409, never re-apply.
                out = self._stop_out(stop)  # zero new writes
                if scoped:
                    await self._idem_put(vendor_id, scoped, stop_id, phash, out)
                return {**out, "replay": True}
            if int(stop["version"]) != int(version):
                raise StaleStopError(
                    message="Stop was reassigned. Pull the fresh route.",
                    details={"stop_id": stop_id, "expected": stop["version"], "got": version},
                )
            await assert_fulls_within_expected(self._conn, stop, core["fulls_given"])
            damaged_empties = int(payload.get("damaged_empties") or 0)
            if damaged_empties < 0 or damaged_empties > core["empties_back"]:
                raise ValidationError(
                    message="Damaged jars cannot exceed empty jars returned.",
                    details={"damaged_empties": damaged_empties, "empties_back": core["empties_back"]},
                )
            usable_empties_chk = max(0, core["empties_back"] - damaged_empties)
            if core["caps_missing"] > usable_empties_chk:
                raise ValidationError(
                    message="Missing caps cannot exceed usable empty jars returned.",
                    details={"caps_missing": core["caps_missing"], "usable_empties": usable_empties_chk},
                )
            from app.repositories.customer_rate_repo import db_money_rates  # noqa: PLC0415

            mr = await db_money_rates(self._conn)
            empty_cond = str(payload.get("empty_condition") or "ok").lower()
            usable_empties = usable_empties_chk
            try:
                if stop.get("order_id"):
                    await reprice_order_for_partial_delivery(
                        self._conn,
                        self.ledger,
                        str(stop["order_id"]),
                        core["fulls_given"],
                        vendor_id,
                    )
                await self.ledger.apply_event(
                    stop["customer_id"] or stop_id,
                    d_held=core["fulls_given"] - usable_empties,
                    ref=f"stop:{stop_id}",
                    actor=vendor_id,
                    reason="doorstep triple",
                    commit=False,
                )
                await apply_stop_cap_and_damage_charges(
                    self._conn,
                    self.ledger,
                    stop_id=stop_id,
                    order_id=stop.get("order_id"),
                    customer_id=stop.get("customer_id"),
                    actor_id=vendor_id,
                    caps_missing=core["caps_missing"],
                    damaged_empties=damaged_empties,
                    cap_rate=int(mr["cap"]),
                    damage_rate=int(mr["damage"]),
                )
                if damaged_empties > 0 or empty_cond != "ok":
                    try:
                        import uuid
                        dc_id = uuid.uuid4().hex
                        await self._conn.execute(
                            "INSERT INTO damaged_containers (id, order_id, stop_id, customer_id, vendor_id, qty, condition, note, created_at)"
                            " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                            (
                                dc_id,
                                stop.get("order_id"),
                                stop_id,
                                stop.get("customer_id"),
                                vendor_id,
                                max(1, damaged_empties),
                                empty_cond,
                                str(payload.get("damage_note") or ""),
                                _now(),
                            ),
                        )
                    except Exception:
                        pass
                triple = {
                    **core,
                    "tendered": tendered,
                    "change_given": change,
                    "seal_ok": payload.get("seal_ok"),
                    "pod": current.get("pod"),
                    "damaged_empties": damaged_empties if damaged_empties > 0 else None,
                    "empty_condition": empty_cond if empty_cond != "ok" else None,
                }
                await self._conn.execute(
                    "UPDATE stops SET triple = ?, status = 'done', synced_at = ?, version = version + 1 WHERE id = ?",
                    (json.dumps({k: v for k, v in triple.items() if v is not None}), _now(), stop_id),
                )
                await write_audit(self._conn, actor=vendor_id, action="vendor.triple",
                                  entity="stops", entity_id=stop_id)
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
            fresh = await self._owned_stop(vendor_id, stop_id)
            out = self._stop_out(fresh)
            if scoped:
                await self._idem_put(vendor_id, scoped, stop_id, phash, out)
            return out

    # -- PoD ----------------------------------------------------------------------

    async def cash_post(self, vendor_id: str, stop_id: str, amount: int) -> dict:
        """Post doorstep cash to money truth (F2: closes the COD loop).

        Vendor-scoped via _owned_stop (cross-vendor → 404, zero writes).
        Phase 8 §8.3: ONE lock + ONE commit covers the payment writes AND
        the in_hand bump (was two txns: mark_paid_cash's own + the bump's).
        On sqlite that is one atomic txn; on D1 (per-statement commits) the
        statements are adjacent under the single-writer so no other write
        interleaves, and the deterministic (stop, amount) dedupe makes any
        retry or replay safe — never a double-post.

        Dedupe is deterministic on (stop, amount): same-stop same-amount
        retries replay the stored outcome; a different amount (partial
        top-up) is a new scope and posts the remainder. No client key
        needed — the dedupe dimension is fully server-known.
        """
        if amount is None or int(amount) <= 0:
            raise ValidationError(message="Cash amount must be > 0.", details={"stop_id": stop_id})
        core = {"stop_id": stop_id, "amount": int(amount)}
        scoped = f"{CASH_ENDPOINT}:{stop_id}:{int(amount)}"
        phash = hashlib.sha256(json.dumps(core, sort_keys=True).encode()).hexdigest()
        stop = await self._owned_stop(vendor_id, stop_id)
        if not stop["order_id"]:
            raise ValidationError(message="Stop has no order to post cash against.",
                                  details={"stop_id": stop_id})
        stored = await self._idem_get(vendor_id, scoped)
        if stored is not None:
            if stored["payload_hash"] != phash:
                raise PayloadMismatchError(
                    message="Cash scope was already used with a different payload.",
                    details={"stop_id": stop_id},
                )
            return {**json.loads(stored["result"]), "replay": True}
        from app.repositories.payment_repo import PaymentRepo
        from app.services.dispatch_service import ensure_profile, write_audit

        with WRITE_LOCK:
            try:
                # COD derive (046): order -> past dues -> advance credit.
                # Reads above are pre-lock (fail-cheap, zero writes); amounts
                # are re-derived under the lock so a concurrent duplicate
                # still fences instead of double-posting.
                pay_repo = PaymentRepo(self._conn)
                orow = (await self._conn.execute(
                    "SELECT total FROM orders WHERE id = ?", (stop["order_id"],),
                )).fetchone()
                remaining = 0
                if orow is not None:
                    remaining = max(0, int(orow["total"] or 0)
                                    - int(await pay_repo.paid_sum_for_order(stop["order_id"])))
                pay_amt = min(int(amount), remaining)
                out = None
                if pay_amt > 0:
                    out = await pay_repo.mark_paid_cash_locked(
                        stop["order_id"], pay_amt, vendor_id)
                rest = int(amount) - pay_amt
                cust_id = stop.get("customer_id")
                if rest > 0 and cust_id:
                    dues_now = max(0, int((await self.ledger.get(cust_id)).get("dues") or 0))
                    dues_pay = min(rest, dues_now)
                    if dues_pay > 0:
                        await self.ledger.apply_event(
                            cust_id, d_dues=-dues_pay, ref=f"cash:{stop['order_id']}",
                            actor=vendor_id, reason="doorstep cash dues collected",
                            commit=False,
                        )
                    excess = rest - dues_pay
                    if excess > 0:
                        await self.ledger.apply_event(
                            cust_id, d_advance=excess, ref=f"advance:{stop_id}",
                            actor=vendor_id, reason="excess doorstep cash credited as advance",
                            commit=False,
                        )
                await pay_repo.apply_advance_locked(stop["order_id"], vendor_id)
                await ensure_profile(self._conn, vendor_id)
                await self._conn.execute(
                    "UPDATE vendor_profile SET in_hand = in_hand + ? WHERE user_id = ?",
                    (int(amount), vendor_id),
                )
                await write_audit(self._conn, actor=vendor_id, action="vendor.cash",
                                  entity="stops", entity_id=stop_id)
                self._conn.commit()
                if out is None:
                    out = {"payment": None,
                           "order": await pay_repo._order(stop["order_id"]),
                           "ledger": await self.ledger.get(cust_id) if cust_id else {}}
            except Exception:
                self._conn.rollback()
                raise
        result = {"stop_id": stop_id, "order_id": stop["order_id"],
                  "payment": out["payment"], "order": out["order"], "ledger": out["ledger"]}
        await self._idem_put(vendor_id, scoped, stop_id, phash, result)
        return result

    async def pod_complete(self, vendor_id: str, stop_id: str, payload: dict) -> dict:
        """Delivery-code-gated PoD with a 24h window and replay-safe close.

        Wrong codes read as not-found (no stop oracle) and lock after five
        attempts. Expired/unavailable/locked codes are explicit 410/429s, never
        a deterministic fallback. Replaying a completed close returns the
        current outcome without the code (offline-outbox safety).
        """
        from app.services.dispatch_service import write_audit  # noqa: PLC0415 (lazy, lock-safe)

        stop = await self._owned_stop(vendor_id, stop_id)
        try:
            closed = bool((json.loads(stop["triple"]) if stop["triple"] else {}).get("pod"))
        except (ValueError, TypeError):
            closed = False
        if stop["order_id"] and stop["status"] == "done" and closed:
            # Completed-close replay (offline outbox flush after success): the
            # code is already deleted, so the previous outcome is the proof.
            return {**self._stop_out(stop), "replay": True}
        if stop["order_id"]:
            otp_needed = await is_otp_required_for_stop(
                self._conn,
                customer_id=stop.get("customer_id"),
                order_id=stop.get("order_id"),
            )
            provided = str(payload.get("delivery_otp", ""))
            if otp_needed:
                life = await _pod_lifecycle(self._conn, stop_id)
            if otp_needed:
                if not life["has_otp"]:
                    raise DeliveryCodeUnavailableError(
                        "Delivery code is unavailable for this stop.",
                        {"stop_id": stop_id},
                    )
                if int(life["attempts"]) >= POD_MAX_ATTEMPTS:
                    raise PodLockedError(
                        message="Too many wrong codes — request a new delivery code.",
                        details={"stop_id": stop_id},
                    )
                if delivery_code.expired(life["expires_at"]):
                    # Expiry is terminal even before the scheduler purge runs.
                    with WRITE_LOCK:
                        try:
                            await self._conn.execute(
                                "UPDATE stops SET pod_otp = NULL, pod_attempts = 0 WHERE id = ?",
                                (stop_id,),
                            )
                            self._conn.commit()
                        except Exception:
                            self._conn.rollback()
                            raise
                    raise DeliveryCodeExpiredError(
                        "Delivery code expired. Request a new code.",
                        {"stop_id": stop_id},
                    )
                expected = life["code"]
                if not expected:
                    raise DeliveryCodeUnavailableError(
                        "Delivery code is unavailable for this stop.",
                        {"stop_id": stop_id},
                    )
                if not hmac.compare_digest(provided, str(expected)):
                    new_attempts = int(life["attempts"]) + 1
                    locked = new_attempts >= POD_MAX_ATTEMPTS
                    with WRITE_LOCK:
                        try:
                            if locked:
                                await self._conn.execute(
                                    "UPDATE stops SET pod_attempts = ?, pod_otp = NULL WHERE id = ?",
                                    (new_attempts, stop_id),
                                )
                            else:
                                await self._conn.execute(
                                    "UPDATE stops SET pod_attempts = pod_attempts + 1 WHERE id = ?",
                                    (stop_id,),
                                )
                            self._conn.commit()
                        except Exception:
                            self._conn.rollback()
                            raise
                    if locked:
                        raise PodLockedError(
                            message="Too many wrong codes — request a new delivery code.",
                            details={"stop_id": stop_id},
                        )
                    raise NotFoundError(message="Stop not found.", details={"id": stop_id})
        # Qty cap (046): a rider/vendor may never supply more jars than the
        # order/subscription/daily allowance for this stop. Extra jars go
        # through a real extra order (user quick-order / counter-sale).
        if payload.get("fulls_given") is not None:
            await assert_fulls_within_expected(
                self._conn, stop, int(payload["fulls_given"] or 0))
        try:
            current_pre = json.loads(stop["triple"]) if stop["triple"] else {}
        except (ValueError, TypeError):
            current_pre = {}
        has_atomic_handover_pre = (
            payload.get("fulls_given") is not None and "fulls_given" not in current_pre
        )
        if has_atomic_handover_pre:
            empties_pre = max(0, int(payload.get("empties_count") or 0))
            damaged_pre = max(0, int(payload.get("damaged_empties") or 0))
            caps_pre = max(0, int(payload.get("caps_missing") or 0))
            if damaged_pre > empties_pre:
                raise ValidationError(
                    message="Damaged jars cannot exceed empty jars returned.",
                    details={"damaged_empties": damaged_pre, "empties_back": empties_pre},
                )
            usable_pre = max(0, empties_pre - damaged_pre)
            if caps_pre > usable_pre:
                raise ValidationError(
                    message="Missing caps cannot exceed usable empty jars returned.",
                    details={"caps_missing": caps_pre, "usable_empties": usable_pre},
                )
            if stop["order_id"]:
                with WRITE_LOCK:
                    try:
                        await reprice_order_for_partial_delivery(
                            self._conn,
                            self.ledger,
                            str(stop["order_id"]),
                            max(0, int(payload["fulls_given"])),
                            vendor_id,
                        )
                        self._conn.commit()
                    except Exception:
                        self._conn.rollback()
                        raise
        from app.repositories.customer_rate_repo import db_money_rates  # noqa: PLC0415

        mr = await db_money_rates(self._conn)
        gps: dict = {}
        if payload.get("lat") is not None and payload.get("lng") is not None:
            pin = await self._stop_pin(stop)
            dist = _haversine_m(float(payload["lat"]), float(payload["lng"]), *pin) if pin else 0.0
            gps = {"lat": payload["lat"], "lng": payload["lng"],
                   "dist_m": round(dist, 1), "flagged": bool(pin) and dist > GPS_FLAG_M}
        if stop["order_id"]:
            order = (await self._conn.execute(
                "SELECT state, total, payment_mode, payment_status, idempotency_key, window_start"
                " FROM orders WHERE id = ?", (stop["order_id"],))).fetchone()
            cash_precheck = int(payload.get("cash", 0) or 0)
            if cash_precheck < 0:
                raise ValidationError(message="Cash amount must be >= 0.", details={"stop_id": stop_id})
            # COD derive model (046): no cash cap here — the in-lock waterfall
            # applies cash to order -> past dues -> advance credit, so excess
            # cash is credited, never rejected or silently dropped.
            if order is not None and order["state"] in ("assigned", "dispatched"):
                # Own txn inside OrderRepo (WRITE_LOCK is not reentrant — never nest it).
                await OrderRepo(self._conn).transition(
                    stop["order_id"], "delivered", {"id": vendor_id, "role": "vendor"}, "pod otp verified")
            elif order is not None and order["state"] != "delivered":
                raise ConflictError(
                    message=f"PoD needs an assigned or dispatched order (now {order['state']}).",
                    details={"order_id": stop["order_id"], "state": order["state"]},
                )
        with WRITE_LOCK:
            try:
                fresh = await self._owned_stop(vendor_id, stop_id)
                current = json.loads(fresh["triple"]) if fresh["triple"] else {}
                cash_paise = int(payload.get("cash", 0) or 0)
                unpaid_today = bool(payload.get("unpaid_today")) and cash_paise == 0
                pod = {"empties_count": payload.get("empties_count", 0), "cash": cash_paise,
                       "unpaid_today": True if unpaid_today else None,
                       "seal_ok": payload.get("seal_ok"), "gps": gps or None,
                       "completed_at": _now(), "completed_by": vendor_id}
                current["pod"] = {k: v for k, v in pod.items() if v is not None}
                if cash_paise > 0 and not current.get("cash"):
                    current["cash"] = cash_paise
                if unpaid_today:
                    current["unpaid_today"] = True

                # Atomic handover fields when submitted directly in PoD (single-request handover)
                has_atomic_handover = (
                    payload.get("fulls_given") is not None and "fulls_given" not in current
                )
                fulls_given = (
                    max(0, int(payload["fulls_given"]))
                    if payload.get("fulls_given") is not None
                    else max(0, int(fresh.get("fulls_exp") or 0))
                )
                empties_ret = max(0, int(payload.get("empties_count") or 0))
                damaged_empties = max(0, int(payload.get("damaged_empties") or 0))
                caps_missing = max(0, int(payload.get("caps_missing") or 0))
                empty_cond = str(payload.get("empty_condition") or "ok").lower()
                if has_atomic_handover:
                    if damaged_empties > empties_ret:
                        raise ValidationError(
                            message="Damaged jars cannot exceed empty jars returned.",
                            details={"damaged_empties": damaged_empties, "empties_back": empties_ret},
                        )
                    usable_chk = max(0, empties_ret - damaged_empties)
                    if caps_missing > usable_chk:
                        raise ValidationError(
                            message="Missing caps cannot exceed usable empty jars returned.",
                            details={"caps_missing": caps_missing, "usable_empties": usable_chk},
                        )
                    current["fulls_given"] = fulls_given
                    current["empties_back"] = empties_ret
                    if caps_missing > 0:
                        current["caps_missing"] = caps_missing
                    if damaged_empties > 0:
                        current["damaged_empties"] = damaged_empties
                    if empty_cond != "ok":
                        current["empty_condition"] = empty_cond

                stop_cols = await stop_columns(self._conn)
                sets = ["triple = ?", "status = 'done'", "synced_at = ?"]
                for name in ("pod_otp", "pod_otp_expires_at", "pod_attempts"):
                    if name in stop_cols:
                        sets.append(f"{name} = {'0' if name == 'pod_attempts' else 'NULL'}")
                await self._conn.execute(
                    f"UPDATE stops SET {', '.join(sets)} WHERE id = ?",  # noqa: S608
                    (json.dumps(current), _now(), stop_id),
                )
                cash_posted_in_pod = False
                cust_id = fresh.get("customer_id")
                if has_atomic_handover and cust_id:
                    await apply_stop_cap_and_damage_charges(
                        self._conn,
                        self.ledger,
                        stop_id=stop_id,
                        order_id=stop.get("order_id"),
                        customer_id=str(cust_id),
                        actor_id=vendor_id,
                        caps_missing=caps_missing,
                        damaged_empties=damaged_empties,
                        cap_rate=int(mr["cap"]),
                        damage_rate=int(mr["damage"]),
                    )
                idem_key_f = str(fresh.get("order_idempotency_key") or "")
                is_sub_stop = ":sub:" in idem_key_f or idem_key_f.startswith("sub:")
                if stop["order_id"] and unpaid_today:
                    if not is_sub_stop:
                        orow = (await self._conn.execute(
                            "SELECT total, payment_status FROM orders WHERE id = ?",
                            (stop["order_id"],),
                        )).fetchone()
                        unpaid_amt = int(orow["total"] or 0) if orow else 0
                        if unpaid_amt > 0 and cust_id:
                            await self.ledger.apply_event(
                                cust_id,
                                d_dues=unpaid_amt,
                                ref=f"order:{stop['order_id']}",
                                actor=vendor_id,
                                reason="customer did not pay today (udhaar)",
                                commit=False,
                            )
                elif cash_paise > 0:
                    from app.repositories.payment_repo import PaymentRepo  # noqa: PLC0415
                    from app.services.dispatch_service import ensure_profile  # noqa: PLC0415

                    pay_repo = PaymentRepo(self._conn)
                    order_rem_now = 0
                    if stop["order_id"] and not is_sub_stop:
                        orow = (await self._conn.execute(
                            "SELECT total, payment_status FROM orders WHERE id = ?",
                            (stop["order_id"],),
                        )).fetchone()
                        if orow is not None and (orow["payment_status"] or "").lower() not in ("paid", "paid_upi", "paid_cash"):
                            paid_now = int(await pay_repo.paid_sum_for_order(stop["order_id"]))
                            order_rem_now = max(0, int(orow["total"] or 0) - paid_now)
                    order_pay = min(cash_paise, order_rem_now)
                    if order_pay > 0 and stop["order_id"]:
                        await pay_repo.mark_paid_cash_locked(
                            stop["order_id"], order_pay, vendor_id
                        )
                    rem_after_order = cash_paise - order_pay
                    dues_pay = 0
                    if rem_after_order > 0 and cust_id:
                        led_dues = (await self._conn.execute(
                            "SELECT dues FROM ledger WHERE customer_id = ?",
                            (cust_id,),
                        )).fetchone()
                        dues_now = max(0, int(led_dues["dues"] or 0)) if led_dues else 0
                        dues_pay = min(rem_after_order, dues_now)
                        if dues_pay > 0:
                            await self.ledger.apply_event(
                                cust_id,
                                d_dues=-dues_pay,
                                ref=f"stop:{stop_id}",
                                actor=vendor_id,
                                reason="vendor cash dues collected",
                                commit=False,
                            )
                    # COD derive (046): excess cash becomes advance credit;
                    # in_hand custody tracks the full physical cash received.
                    excess_advance = rem_after_order - dues_pay
                    if excess_advance > 0 and cust_id:
                        await self.ledger.apply_event(
                            cust_id,
                            d_advance=excess_advance,
                            ref=f"advance:{stop_id}",
                            actor=vendor_id,
                            reason="excess doorstep cash credited as advance",
                            commit=False,
                        )
                    if cash_paise > 0:
                        await ensure_profile(self._conn, vendor_id)
                        await self._conn.execute(
                            "UPDATE vendor_profile SET in_hand = in_hand + ? WHERE user_id = ?",
                            (cash_paise, vendor_id),
                        )
                        cash_posted_in_pod = True
                # COD derive (046): any still-unpaid delivered remainder
                # becomes dues exactly once (postpaid-sub transitions and
                # cod-confirm already posted theirs — _dues_posted fences),
                # then stored advance credit auto-applies to the order.
                if stop["order_id"] and cust_id:
                    from app.repositories.payment_repo import PaymentRepo  # noqa: PLC0415

                    _pay_repo = PaymentRepo(self._conn)
                    _orow = (await self._conn.execute(
                        "SELECT total FROM orders WHERE id = ?", (stop["order_id"],),
                    )).fetchone()
                    if _orow is not None and not await _pay_repo._dues_posted(stop["order_id"]):
                        _paid_now = int(await _pay_repo.paid_sum_for_order(stop["order_id"]))
                        _rem = int(_orow["total"] or 0) - _paid_now
                        if _rem > 0:
                            await self.ledger.apply_event(
                                cust_id, d_dues=_rem, ref=f"order:{stop['order_id']}",
                                actor=vendor_id, reason="cod remainder carried", commit=False,
                            )
                    await _pay_repo.apply_advance_locked(stop["order_id"], vendor_id)
                # Sync customer jar custody (held) on PoD completion
                if cust_id and (has_atomic_handover or "fulls_given" not in current):
                    try:
                        fulls_deliv = fulls_given if has_atomic_handover else max(0, int(fresh.get("fulls_exp") or 1))
                        usable_empties = max(0, empties_ret - damaged_empties) if has_atomic_handover else empties_ret
                        d_held = fulls_deliv - usable_empties
                        led_row = (await self._conn.execute(
                            "SELECT held, dues FROM ledger WHERE customer_id = ?",
                            (cust_id,),
                        )).fetchone()
                        cur_held = max(0, int(led_row["held"] or 0)) if led_row else 0
                        d_held = max(-cur_held, d_held)
                        if d_held != 0:
                            await self.ledger.apply_event(
                                cust_id,
                                d_held=d_held,
                                ref=f"stop:{stop_id}",
                                actor=vendor_id,
                                reason="pod delivery",
                                commit=False,
                            )
                    except Exception:
                        pass
                if has_atomic_handover and (damaged_empties > 0 or empty_cond != "ok"):
                    try:
                        import uuid
                        await self._conn.execute(
                            "INSERT INTO damaged_containers (id, order_id, stop_id, customer_id, vendor_id, qty, condition, note, created_at)"
                            " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                            (
                                uuid.uuid4().hex,
                                stop.get("order_id"),
                                stop_id,
                                cust_id,
                                vendor_id,
                                max(1, damaged_empties),
                                empty_cond,
                                "",
                                _now(),
                            ),
                        )
                    except Exception:
                        pass
                # ADR-293 read-model delta (same tx): legacy derivation from
                # the final triple, keyed by the route's day.
                try:
                    from app.services.vendor.rollup import bump_vendor_rollup  # noqa: PLC0415
                    from app.services.vendor.sheet_and_analytics import _stop_cash_upi  # noqa: PLC0415

                    rrow = (await self._conn.execute(
                        "SELECT date FROM routes WHERE id = ?", (fresh.get("route_id"),)
                    )).fetchone()
                    if rrow is not None:
                        r_cash, r_upi = _stop_cash_upi(current)
                        r_jars = resolved_stop_fulls(current.get("pod"), current, fresh.get("fulls_exp"))
                        r_rider = fresh.get("rider_id") if "rider_id" in fresh.keys() else None
                        await bump_vendor_rollup(
                            self._conn, vendor_id, str(rrow["date"])[:10],
                            stops=1,
                            jars=r_jars,
                            sub_jars=r_jars if is_sub_stop else 0,
                            app_jars=0 if is_sub_stop else r_jars,
                            sub_collected_paise=(r_cash + r_upi) if is_sub_stop else 0,
                            app_collected_paise=0 if is_sub_stop else (r_cash + r_upi),
                            cash_paise=r_cash,
                            upi_paise=r_upi,
                            rider_cash_paise=r_cash if r_rider else 0,
                            vendor_cash_paise=0 if r_rider else r_cash,
                        )
                except Exception:
                    pass  # rollup is a read model; never fail a delivery on it
                await write_audit(self._conn, actor=vendor_id, action="vendor.pod",
                                  entity="stops", entity_id=stop_id)
                if cust_id:
                    _fulls_chk = fulls_given if has_atomic_handover else max(0, int(fresh.get("fulls_exp") or 1))
                    if _fulls_chk > 0 or stop.get("order_id"):
                        await self.ledger.award_referral_credit_locked(
                            cust_id,
                            order_id=str(stop.get("order_id") or "") or None,
                            actor=vendor_id,
                        )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        stop_after = await self._owned_stop(vendor_id, stop_id)
        from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

        await emit_sync_signal(
            vendor_id=vendor_id,
            rider_id=str(stop_after.get("rider_id") or "") or None,
            entity_user_id=str(stop_after.get("customer_id") or "") or None,
            order_id=str(stop_after.get("order_id") or "") or None,
            admin=True,
            scope="orders",
            resource_id=str(stop_after.get("order_id") or stop_id),
        )
        return {**self._stop_out(stop_after), "cash_posted": cash_posted_in_pod}

    async def fail_stop(self, vendor_id: str, stop_id: str, reason_code: str, note: str = "") -> dict:
        """Vendor reports a delivery failure / RTO (Door Locked, Unreachable, Refused)."""
        from app.repositories.order_repo import OrderRepo
        from app.services.dispatch_service import clear_stop_delivery_code, write_audit

        valid_reasons = {"DOOR_LOCKED", "CUSTOMER_UNREACHABLE", "CUSTOMER_REFUSED", "INCORRECT_ADDRESS", "RESCHEDULE_REQUESTED"}
        code = str(reason_code or "DOOR_LOCKED").upper().strip()
        if code not in valid_reasons:
            code = "DOOR_LOCKED"

        stop = await self._owned_stop(vendor_id, stop_id)
        if stop["status"] == "done":
            raise ConflictError(message="Completed stop cannot be marked failed.", details={"stop_id": stop_id})

        failure_desc = f"{code}: {note}".strip(": ")
        if stop.get("order_id"):
            try:
                # Own txn inside OrderRepo (WRITE_LOCK is not reentrant — never nest it).
                await OrderRepo(self._conn).transition(
                    stop["order_id"], "failed", {"id": vendor_id, "role": "vendor"}, f"RTO: {code}"
                )
            except Exception as e:
                log.error("Failed to transition order %s to failed: %s", stop.get("order_id"), e)

        with WRITE_LOCK:
            try:
                try:
                    await self._conn.execute(
                        "UPDATE stops SET status = 'failed', failure_reason = ?, synced_at = ?, version = version + 1 WHERE id = ?",
                        (failure_desc, _now(), stop_id),
                    )
                except Exception:
                    # In case failure_reason column is absent on pre-migration DB
                    await self._conn.execute(
                        "UPDATE stops SET status = 'failed', synced_at = ?, version = version + 1 WHERE id = ?",
                        (_now(), stop_id),
                    )
                await clear_stop_delivery_code(self._conn, stop_id)
                await write_audit(self._conn, actor=vendor_id, action="vendor.stop_failed",
                                  entity="stops", entity_id=stop_id)
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

        fresh = await self._owned_stop(vendor_id, stop_id)
        from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

        await emit_sync_signal(
            vendor_id=vendor_id,
            rider_id=str(fresh.get("rider_id") or "") or None,
            entity_user_id=str(fresh.get("customer_id") or "") or None,
            order_id=str(fresh.get("order_id") or "") or None,
            admin=True,
            scope="orders",
            resource_id=str(fresh.get("order_id") or stop_id),
        )
        return self._stop_out(fresh)

    # -- sync ---------------------------------------------------------------------

    async def sync_batch(self, vendor_id: str, items: list[dict]) -> dict:
        """Offline queue flush. Per-stop txns (server-wins ledger); stale entries
        are rejected individually, never fail the batch. Replays are no-ops.
        Phase 8 §8.2: at most 200 items per call (router-enforced); clients
        page the outbox at 100."""
        applied, rejected, replayed = [], [], []
        for it in items:
            sid = it.get("stop_id", "")
            try:
                if it.get("pod") is True:
                    # Offline PoD close: same gate as live (OTP + lockout);
                    # replays of a completed close return the stored outcome.
                    out = await self.pod_complete(vendor_id, sid, it)
                else:
                    out = await self.triple_commit(vendor_id, sid, it, str(it.get("idempotency_key", "")))
                # F2: queued cash rides the triple; post after jars applied.
                # Already-paid 409 = money truth already recorded → absorbed.
                cash = int(it.get("cash_amount", 0) or 0)
                if cash > 0:
                    try:
                        await self.cash_post(vendor_id, sid, cash)
                    except ConflictError:
                        pass
                (replayed if out.get("replay") else applied).append(sid)
            except AppError as e:
                rejected.append({"stop_id": sid, "code": e.code, "message": e.message})
        return {"applied": applied, "replayed": replayed, "rejected": rejected}

    async def _owned_stop(self, vendor_id: str, stop_id: str) -> dict:
        from app.api.deps import get_settings  # noqa: PLC0415
        from app.db_schema import subscription_columns, user_columns  # noqa: PLC0415

        extra = await _stop_field_cols(self._conn)
        ij = ", s.items_json" if extra["items_json"] else ""
        fr = ", s.failure_reason" if extra["failure_reason"] else ""
        ins = ", o.instructions" if extra["instructions"] else ""
        snap_col = ", o.address_snapshot_json" if extra["address_snapshot_json"] else ""
        rid_col = ", s.rider_id, ru.name AS rider_name" if extra["rider_id"] else ""
        rid_join = " LEFT JOIN users ru ON ru.id = s.rider_id" if extra["rider_id"] else ""
        rec_col = ", s.receipt_state" if extra["receipt_state"] else ""
        u_cols = await user_columns(self._conn)
        pw_col = ", u.password_hash" if "password_hash" in u_cols else ""
        off_col = ", u.is_offline_customer" if "is_offline_customer" in u_cols else ""
        row = (await self._conn.execute(
            "SELECT s.id, s.route_id, s.order_id, s.return_id, s.customer_id, s.seq,"
            " s.fulls_exp, s.empties_exp, s.version, s.triple, s.status, s.synced_at,"
            " o.payment_mode, o.payment_status, o.total, o.deposit_due, o.state AS order_state,"
            " o.window_start, o.items AS order_items, o.idempotency_key AS order_idempotency_key,"
            " a.label AS address_label, a.formatted AS address_text, a.pincode,"
            f" u.name AS customer_name, u.phone AS customer_phone{pw_col}{off_col}"
            f"{rid_col}{ij}{fr}{ins}{snap_col}"
            " FROM stops s JOIN routes r ON r.id = s.route_id"
            " LEFT JOIN orders o ON o.id = s.order_id"
            " LEFT JOIN returns ret ON ret.id = s.return_id"
            " LEFT JOIN addresses a ON a.id = COALESCE(o.address_id, ret.address_id)"
            " LEFT JOIN users u ON u.id = s.customer_id"
            f"{rid_join}"
            " WHERE s.id = ? AND r.vendor_id = ?",
            (stop_id, vendor_id),
        )).fetchone()
        if row is None:  # IDOR rule: not-yours reads as not-found (no oracle)
            raise NotFoundError(message="Stop not found.", details={"id": stop_id})
        stop = dict(row)
        if stop.get("address_snapshot_json"):
            try:
                snap = json.loads(stop["address_snapshot_json"]) if isinstance(stop["address_snapshot_json"], str) else stop["address_snapshot_json"]
                if isinstance(snap, dict):
                    if snap.get("formatted"):
                        stop["address_text"] = snap["formatted"]
                    if snap.get("label"):
                        stop["address_label"] = snap["label"]
                    if snap.get("pincode"):
                        stop["pincode"] = snap["pincode"]
                    if snap.get("customer_name"):
                        stop["customer_name"] = snap["customer_name"]
                    if snap.get("customer_phone") or snap.get("phone"):
                        stop["customer_phone"] = snap.get("customer_phone") or snap.get("phone")
            except Exception:
                pass
        # Wait: ensure LEFT JOIN returns ret is present in query if COALESCE(o.address_id, ret.address_id) used!
        # Let's include LEFT JOIN returns ret ON ret.id = s.return_id below!
        raw_pw = stop.pop("password_hash", None)
        raw_off = stop.pop("is_offline_customer", None)
        if "is_offline_customer" in u_cols:
            stop["is_offline_customer"] = bool(int(raw_off or 0))
        else:
            stop["is_offline_customer"] = not bool((str(raw_pw or "")).strip())

        from app.repositories.customer_rate_repo import resolve_customer_pricing, vendor_pricing  # noqa: PLC0415

        cust_id = stop.get("customer_id")
        held = 0
        raw_dues = 0
        paid = 0
        paid_through: str | None = None
        billing_cycle = "monthly"
        if cust_id:
            resolved_p = await resolve_customer_pricing(self._conn, str(cust_id))
            container_p = int(resolved_p["sell_paise"])
        else:
            _, container_p = await vendor_pricing(self._conn, vendor_id)

        batch_q: list[tuple[str, tuple]] = []
        if cust_id:
            batch_q.append(("SELECT held, dues FROM ledger WHERE customer_id = ?", (cust_id,)))
            sub_cols = await subscription_columns(self._conn)
            bc_sel = "billing_cycle" if "billing_cycle" in sub_cols else "'monthly' AS billing_cycle"
            pt_sel = "paid_through_date" if "paid_through_date" in sub_cols else "NULL AS paid_through_date"
            batch_q.append((
                f"SELECT status, {bc_sel}, {pt_sel} FROM subscriptions WHERE user_id = ? ORDER BY rowid DESC",  # noqa: S608
                (cust_id,),
            ))
        if stop.get("order_id"):
            batch_q.append((
                "SELECT COALESCE(SUM(amount), 0) AS s FROM payments"
                " WHERE order_id = ? AND status IN ('paid', 'partial')",
                (stop["order_id"],),
            ))
        if batch_q:
            bq_res = await self._conn.batch(batch_q)
            idx = 0
            if cust_id:
                lrow = bq_res[idx].fetchone()
                if lrow is not None:
                    held = max(0, int(lrow["held"] or 0))
                    raw_dues = max(0, int(lrow["dues"] or 0))
                idx += 1
                for sr in bq_res[idx].fetchall():
                    if sr["status"] == "active" or paid_through is None:
                        billing_cycle = sr["billing_cycle"] or "monthly"
                        paid_through = sr["paid_through_date"]
                        if sr["status"] == "active":
                            break
                idx += 1
            if stop.get("order_id"):
                prow = bq_res[idx].fetchone()
                paid = int(prow["s"] or 0) if prow is not None else 0

        qty = max(1, int(stop.get("fulls_exp") or 1))
        stop["held"] = held
        stop["jars_held"] = held
        stop["max_empties"] = max(held, qty)
        stop["dues"] = raw_dues
        stop["hold_blocked"] = False
        stop["paid_sum"] = paid
        stop["billing_cycle"] = billing_cycle
        stop["paid_through_date"] = paid_through
        stop["container_paise"] = container_p
        parsed_items = _parse_items(stop.get("items_json")) or _parse_items(stop.get("order_items"))
        stop["daily_rate_paise"] = self._calc_daily_rate_paise(parsed_items, qty, container_p)

        idem_key = str(stop.get("order_idempotency_key") or "")
        is_sub = ":sub:" in idem_key or idem_key.startswith("sub:")
        day = _today()
        is_covered_advance = bool(paid_through and str(paid_through) >= day and is_sub)
        stop["is_advance_paid"] = is_covered_advance

        try:
            triple_obj = json.loads(stop["triple"]) if isinstance(stop.get("triple"), str) and stop.get("triple") else (
                stop.get("triple") if isinstance(stop.get("triple"), dict) else {}
            )
        except (ValueError, TypeError):
            triple_obj = {}
        pod_obj = triple_obj.get("pod") if isinstance(triple_obj.get("pod"), dict) else {}
        stop["cash_collected"] = int(pod_obj.get("cash") or triple_obj.get("cash") or 0)
        stop["unpaid_today"] = bool(triple_obj.get("unpaid_today") or stop.get("payment_status") == "unpaid_udhaar")

        is_paid = (stop.get("payment_status") or "").lower() in ("paid", "paid_upi", "paid_cash")
        is_link_sent = (stop.get("payment_status") or "").lower() == "link_sent"
        is_closed = stop.get("status") in ("cancelled", "failed") or stop.get("order_state") == "cancelled"
        already_in_dues = False
        if stop.get("order_id"):
            from app.repositories.payment_repo import PaymentRepo  # noqa: PLC0415
            already_in_dues = await PaymentRepo(self._conn)._dues_posted(stop["order_id"])
        if is_sub or is_covered_advance or is_paid or is_link_sent or stop["unpaid_today"] or is_closed or already_in_dues:
            order_rem = 0
        else:
            order_rem = max(0, int(stop.get("total") or 0) - paid)
        past_dues = raw_dues if (not is_sub and raw_dues > 0 and stop.get("status") == "pending" and not stop["unpaid_today"]) else 0
        stop["order_amount_due"] = order_rem
        stop["past_dues"] = past_dues
        stop["amount_due"] = order_rem + past_dues
        return stop

    @staticmethod
    def _calc_daily_rate_paise(items: object, qty: int, container_p: int, _unused: int | None = None) -> int:
        rate = _unused if _unused is not None else container_p
        if isinstance(items, list) and items:
            total = sum(max(0, int(it.get("qty") or 0)) * rate for it in items if isinstance(it, dict))
            if total > 0:
                return total
        return max(1, qty) * rate

    async def _stop_pin(self, stop: dict) -> tuple[float, float] | None:
        if not stop["order_id"]:
            return None
        row = (await self._conn.execute(
            "SELECT a.lat, a.lng FROM orders o JOIN addresses a ON a.id = o.address_id"
            " WHERE o.id = ?", (stop["order_id"],))).fetchone()
        if row is None or row["lat"] is None or row["lng"] is None:
            return None
        return (float(row["lat"]), float(row["lng"]))

    @staticmethod
    def _stop_out(stop: dict) -> dict:
        try:
            triple = json.loads(stop["triple"]) if stop.get("triple") else None
        except (ValueError, TypeError):
            triple = None
        out = {**stop, "triple": triple}
        # §3.2: SKU snapshot (dispatch promise) with the frozen order items as
        # fallback; contact + instructions, honest empties on every shape.
        out["items"] = _parse_items(out.pop("items_json", None)) or _parse_items(out.pop("order_items", None))
        out["customer_name"] = stop.get("customer_name") or ""
        out["customer_phone"] = stop.get("customer_phone") or ""
        out["instructions"] = stop.get("instructions") or ""
        idem_key = str(out.pop("order_idempotency_key", None) or "")
        out["is_subscription"] = ":sub:" in idem_key or idem_key.startswith("sub:")
        out["receipt_state"] = stop.get("receipt_state") or "pending"
        if out.get("order_state") == "cancelled" or str(out.get("failure_reason") or "").startswith("CANCELLED"):
            out["status"] = "cancelled"
        return out

    async def mark_receipt_state(self, vendor_id: str, stop_ids: list[str], state: str) -> dict:
        if state not in ("sent", "dismissed"):
            raise ValidationError("Invalid receipt state", {"state": state})
        cleaned = [s.strip() for s in stop_ids if isinstance(s, str) and s.strip()]
        if not cleaned or len(cleaned) > 200:
            raise ValidationError("Invalid stop_ids count", {"count": len(cleaned)})
        if "receipt_state" not in await stop_columns(self._conn):
            return {"updated": 0, "state": state}
        placeholders = ",".join("?" for _ in cleaned)
        with WRITE_LOCK:
            cur = await self._conn.execute(
                f"UPDATE stops SET receipt_state = ? "
                f"WHERE id IN ({placeholders}) "
                f"AND route_id IN (SELECT id FROM routes WHERE vendor_id = ?)",
                (state, *cleaned, vendor_id),
            )
            self._conn.commit()
        return {"updated": cur.rowcount or 0, "state": state}

    async def _idem_get(self, vendor_id: str, scoped: str) -> dict | None:
        row = (await self._conn.execute(
            "SELECT payload_hash, result FROM idempotency_keys WHERE user_id = ? AND scoped_key = ?",
            (vendor_id, scoped),
        )).fetchone()
        return dict(row) if row is not None else None

    async def _idem_put(self, vendor_id: str, scoped: str, stop_id: str, phash: str, outcome: dict) -> None:
        await self._conn.execute(
            "INSERT OR IGNORE INTO idempotency_keys(user_id, scoped_key, order_id,"
            " payload_hash, result, created_at) VALUES (?, ?, ?, ?, ?, ?)",
            (vendor_id, scoped, stop_id, phash, json.dumps(outcome), _now()),
        )
        self._conn.commit()
