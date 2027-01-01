"""Customer cash dues pickup requests & Rider Money POS reconciliation."""

from __future__ import annotations

import datetime as _dt
import hmac
import json as _json
import secrets

from app.core.db_utils import write_audit
from app.core.errors import ConflictError, NotFoundError, ValidationError
from app.core.ids import new_uuid7
from app.core.time_utils import ist_today_iso, utc_now_iso
from app.db import WRITE_LOCK
from app.db_schema import (
    dues_cash_receipts_columns,
    dues_collection_requests_columns,
    reset_schema_cache,
)
from app.repositories.ledger_repo import LedgerRepo
from app.services.dispatch_service import ensure_profile
from app.services.rider_service import mask_phone

_DDL_STATEMENTS: tuple[str, ...] = (
    "CREATE TABLE IF NOT EXISTS dues_collection_requests ("
    " id TEXT PRIMARY KEY,"
    " customer_id TEXT NOT NULL REFERENCES users(id),"
    " vendor_id TEXT NOT NULL REFERENCES users(id),"
    " requested_amount_paise INTEGER NOT NULL CHECK (requested_amount_paise > 0),"
    " collected_amount_paise INTEGER NOT NULL DEFAULT 0 CHECK (collected_amount_paise >= 0),"
    " status TEXT NOT NULL DEFAULT 'requested'"
    "   CHECK (status IN ('requested', 'collected', 'cancelled')),"
    " verification_code TEXT NOT NULL,"
    " collected_by_rider_id TEXT REFERENCES users(id),"
    " collected_by_role TEXT,"
    " idempotency_key TEXT,"
    " note TEXT,"
    " created_at TEXT NOT NULL,"
    " updated_at TEXT NOT NULL,"
    " collected_at TEXT"
    ")",
    "CREATE INDEX IF NOT EXISTS idx_dcr_vendor_status"
    " ON dues_collection_requests(vendor_id, status, created_at DESC)",
    "CREATE INDEX IF NOT EXISTS idx_dcr_customer_status"
    " ON dues_collection_requests(customer_id, status, created_at DESC)",
    "CREATE UNIQUE INDEX IF NOT EXISTS uq_dcr_open_customer"
    " ON dues_collection_requests(customer_id) WHERE status = 'requested'",
    "CREATE TABLE IF NOT EXISTS dues_cash_receipts ("
    " id TEXT PRIMARY KEY,"
    " vendor_id TEXT NOT NULL REFERENCES users(id),"
    " customer_id TEXT NOT NULL REFERENCES users(id),"
    " request_id TEXT REFERENCES dues_collection_requests(id),"
    " actor_id TEXT NOT NULL REFERENCES users(id),"
    " actor_role TEXT NOT NULL,"
    " amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),"
    " dues_before_paise INTEGER NOT NULL CHECK (dues_before_paise >= 0),"
    " dues_after_paise INTEGER NOT NULL CHECK (dues_after_paise >= 0),"
    " verified_with_code INTEGER NOT NULL DEFAULT 0,"
    " sale_date TEXT NOT NULL,"
    " idempotency_key TEXT,"
    " note TEXT,"
    " created_at TEXT NOT NULL"
    ")",
    "CREATE INDEX IF NOT EXISTS idx_dcash_vendor_date"
    " ON dues_cash_receipts(vendor_id, sale_date, created_at DESC)",
    "CREATE INDEX IF NOT EXISTS idx_dcash_customer_date"
    " ON dues_cash_receipts(customer_id, created_at DESC)",
    "CREATE UNIQUE INDEX IF NOT EXISTS uq_dcash_actor_idem"
    " ON dues_cash_receipts(actor_id, idempotency_key) WHERE idempotency_key IS NOT NULL",
)


def _gen_code() -> str:
    return f"{secrets.randbelow(9000) + 1000:04d}"


def _serialize_request(row: dict, *, include_code: bool) -> dict:
    out = {
        "id": str(row["id"]),
        "customer_id": str(row["customer_id"]),
        "vendor_id": str(row["vendor_id"]),
        "requested_amount_paise": int(row["requested_amount_paise"] or 0),
        "collected_amount_paise": int(row.get("collected_amount_paise") or 0),
        "status": str(row["status"]),
        "has_verification_code": bool(str(row.get("verification_code") or "").strip()),
        "collected_by_rider_id": row.get("collected_by_rider_id"),
        "collected_by_role": row.get("collected_by_role"),
        "note": row.get("note") or "",
        "created_at": str(row["created_at"]),
        "updated_at": str(row["updated_at"]),
        "collected_at": row.get("collected_at"),
    }
    if include_code:
        out["verification_code"] = str(row["verification_code"])
    return out


class DuesCollectionService:
    """Coordinates Customer cash dues pickup requests and Rider Money POS collection."""

    def __init__(self, conn):
        self._conn = conn
        self._ledger = LedgerRepo(conn)

    async def ensure_tables(self) -> None:
        req_cols = await dues_collection_requests_columns(self._conn)
        rec_cols = await dues_cash_receipts_columns(self._conn)
        if req_cols and rec_cols:
            return
        with WRITE_LOCK:
            for sql in _DDL_STATEMENTS:
                await self._conn.execute(sql)
            self._conn.commit()
        reset_schema_cache()

    async def _require_customer(self, customer_id: str) -> dict:
        row = (await self._conn.execute(
            "SELECT id, name, phone, role, assigned_vendor_id, suspended FROM users WHERE id = ?",
            (customer_id,),
        )).fetchone()
        if row is None or row["role"] != "user":
            raise NotFoundError("Customer not found.", {"customer_id": customer_id})
        if bool(row["suspended"]):
            raise ConflictError("Account is suspended.", {"customer_id": customer_id})
        return dict(row)

    async def get_customer_status(self, customer_id: str) -> dict:
        """Return customer's open pickup request (with 4-digit code) and latest receipt."""
        req_cols = await dues_collection_requests_columns(self._conn)
        rec_cols = await dues_cash_receipts_columns(self._conn)
        if not req_cols:
            return {"active_request": None, "recent_receipt": None}

        open_row = (await self._conn.execute(
            "SELECT * FROM dues_collection_requests"
            " WHERE customer_id = ? AND status = 'requested'"
            " ORDER BY created_at DESC LIMIT 1",
            (customer_id,),
        )).fetchone()

        receipt_row = None
        if rec_cols:
            receipt_row = (await self._conn.execute(
                "SELECT r.id, r.amount_paise, r.dues_before_paise, r.dues_after_paise,"
                " r.actor_role, r.verified_with_code, r.sale_date, r.created_at,"
                " COALESCE(u.name, 'Delivery partner') AS collector_name"
                " FROM dues_cash_receipts r LEFT JOIN users u ON u.id = r.actor_id"
                " WHERE r.customer_id = ? ORDER BY r.created_at DESC LIMIT 1",
                (customer_id,),
            )).fetchone()

        return {
            "active_request": _serialize_request(dict(open_row), include_code=True) if open_row else None,
            "recent_receipt": dict(receipt_row) if receipt_row else None,
        }

    async def request_cash_pickup(
        self,
        customer_id: str,
        requested_paise: int | None,
        note: str | None,
        idem_key: str,
    ) -> dict:
        """Create or update an open cash-pickup request for customer pending dues."""
        await self.ensure_tables()
        key = (idem_key or "").strip()
        if not key:
            raise ValidationError("Idempotency-Key header required.", {})

        cust = await self._require_customer(customer_id)
        vendor_id = str(cust.get("assigned_vendor_id") or "").strip()
        if not vendor_id:
            raise ValidationError(
                "No vendor assigned yet. Place a COD order or link a vendor first.",
                {"code": "VENDOR_NOT_ASSIGNED"},
            )

        led = await self._ledger.get(customer_id)
        dues = max(0, int(led.get("dues") or 0))
        if dues <= 0:
            raise ValidationError("No pending dues to clear.", {"code": "NO_DUES_PENDING"})

        req_amt = dues if requested_paise is None else int(requested_paise)
        if req_amt <= 0 or req_amt > dues:
            raise ValidationError(
                f"Cash pickup amount Rs {req_amt // 100} must be within pending dues Rs {dues // 100}.",
                {"code": "DUES_EXCEEDED", "dues_paise": dues, "requested_paise": req_amt},
            )

        clean_note = str(note or "").strip()[:240]
        now = utc_now_iso()

        replay = (await self._conn.execute(
            "SELECT * FROM dues_collection_requests WHERE customer_id = ? AND idempotency_key = ?",
            (customer_id, key),
        )).fetchone()
        if replay is not None:
            return {
                "request": _serialize_request(dict(replay), include_code=True),
                "dues_paise": dues,
                "replay": True,
            }

        open_row = (await self._conn.execute(
            "SELECT * FROM dues_collection_requests WHERE customer_id = ? AND status = 'requested'",
            (customer_id,),
        )).fetchone()

        with WRITE_LOCK:
            try:
                if open_row is not None:
                    req_id = str(open_row["id"])
                    await self._conn.execute(
                        "UPDATE dues_collection_requests"
                        " SET vendor_id = ?, requested_amount_paise = ?, note = ?, idempotency_key = ?, updated_at = ?"
                        " WHERE id = ? AND status = 'requested'",
                        (vendor_id, req_amt, clean_note, key, now, req_id),
                    )
                else:
                    req_id = new_uuid7()
                    code = _gen_code()
                    await self._conn.execute(
                        "INSERT INTO dues_collection_requests("
                        " id, customer_id, vendor_id, requested_amount_paise, collected_amount_paise,"
                        " status, verification_code, idempotency_key, note, created_at, updated_at"
                        ") VALUES (?, ?, ?, ?, 0, 'requested', ?, ?, ?, ?, ?)",
                        (req_id, customer_id, vendor_id, req_amt, code, key, clean_note, now, now),
                    )
                await write_audit(
                    self._conn,
                    actor=customer_id,
                    actor_role="user",
                    action="customer.dues_pickup.requested",
                    entity="dues_collection_requests",
                    entity_id=req_id,
                    after=f"requested_paise={req_amt},dues_paise={dues}",
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

        fresh = (await self._conn.execute(
            "SELECT * FROM dues_collection_requests WHERE id = ?", (req_id,)
        )).fetchone()
        rider_rows = (await self._conn.execute(
            "SELECT id FROM users WHERE role = 'rider' AND assigned_vendor_id = ? AND suspended = 0",
            (vendor_id,),
        )).fetchall()
        rider_ids = [str(rr["id"]) for rr in rider_rows if rr["id"]]

        from app.services.notifications import emit_notification  # noqa: PLC0415
        from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

        notif_payload = {
            "request_id": req_id,
            "customer_id": customer_id,
            "customer_name": str(cust.get("name") or "Customer"),
            "dues_paise": dues,
            "requested_amount_paise": req_amt,
            "note": clean_note,
        }
        await emit_notification(
            self._conn,
            user_id=vendor_id,
            event_type="dues_pickup_requested",
            entity_type="dues_collection_requests",
            entity_id=req_id,
            payload=notif_payload,
        )
        for rid in rider_ids:
            await emit_notification(
                self._conn,
                user_id=rid,
                event_type="dues_pickup_requested",
                entity_type="dues_collection_requests",
                entity_id=req_id,
                payload=notif_payload,
            )

        await emit_sync_signal(
            vendor_id=vendor_id,
            entity_user_id=customer_id,
            scope="wallet",
            resource_id=req_id,
        )
        for rid in rider_ids:
            await emit_sync_signal(
                vendor_id=vendor_id,
                rider_id=rid,
                scope="money",
                resource_id=req_id,
            )
        return {
            "request": _serialize_request(dict(fresh), include_code=True),
            "dues_paise": dues,
        }

    async def cancel_cash_pickup(self, customer_id: str, request_id: str) -> dict:
        await self.ensure_tables()
        row = (await self._conn.execute(
            "SELECT * FROM dues_collection_requests WHERE id = ? AND customer_id = ?",
            (request_id, customer_id),
        )).fetchone()
        if row is None:
            raise NotFoundError("Cash pickup request not found.", {"request_id": request_id})
        if row["status"] != "requested":
            raise ConflictError("Request is already finalized.", {"status": row["status"]})

        now = utc_now_iso()
        with WRITE_LOCK:
            try:
                await self._conn.execute(
                    "UPDATE dues_collection_requests SET status = 'cancelled', updated_at = ?"
                    " WHERE id = ? AND status = 'requested'",
                    (now, request_id),
                )
                await write_audit(
                    self._conn,
                    actor=customer_id,
                    actor_role="user",
                    action="customer.dues_pickup.cancelled",
                    entity="dues_collection_requests",
                    entity_id=request_id,
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        fresh = (await self._conn.execute(
            "SELECT * FROM dues_collection_requests WHERE id = ?", (request_id,)
        )).fetchone()
        return {"request": _serialize_request(dict(fresh), include_code=False)}

    async def get_rider_money_pos(self, rider_id: str, day: str | None = None) -> dict:
        """Build Rider Money POS snapshot: pickup requests, unpaid/paid lists, and custody totals."""
        from app.services.rider_service import RiderService  # noqa: PLC0415
        from app.services.vendor_service import VendorService  # noqa: PLC0415

        await self.ensure_tables()
        rider_svc = RiderService(self._conn)
        rider = await rider_svc._get_rider(rider_id)
        prof = await rider_svc.ensure_rider_profile(rider_id)
        vendor_id = str(rider.get("assigned_vendor_id") or "").strip()
        if not vendor_id:
            raise ValidationError("Rider is not assigned to a vendor.", {})

        sale_day = (day or ist_today_iso()).strip()
        directory = await VendorService(self._conn).today_customers(vendor_id, sale_day)
        raw_customers = directory.get("customers") or []
        cids = [str(c["customer_id"]) for c in raw_customers if c.get("customer_id")]

        # Load addresses + open requests + today's cash dues receipts + delivery cash
        addr_by_cid: dict[str, str] = {}
        if cids:
            marks = ",".join("?" for _ in cids)
            arows = (await self._conn.execute(
                f"SELECT user_id, formatted, landmark FROM addresses WHERE user_id IN ({marks}) ORDER BY rowid ASC",  # noqa: S608
                tuple(cids),
            )).fetchall()
            for ar in arows:
                addr_by_cid[str(ar["user_id"])] = str(ar["formatted"] or ar["landmark"] or "Delivery address")

        req_rows = (await self._conn.execute(
            "SELECT r.*, COALESCE(u.name, 'Customer') AS customer_name, u.phone AS customer_phone,"
            " COALESCE(u.created_via, 'app') AS created_via,"
            " COALESCE(u.is_offline_customer, 0) AS is_offline_customer"
            " FROM dues_collection_requests r"
            " JOIN users u ON u.id = r.customer_id"
            " WHERE r.vendor_id = ? AND r.status = 'requested'"
            " ORDER BY r.created_at DESC",
            (vendor_id,),
        )).fetchall()
        open_req_by_cid: dict[str, dict] = {str(r["customer_id"]): dict(r) for r in req_rows}

        receipt_rows = (await self._conn.execute(
            "SELECT d.*, COALESCE(u.name, 'Customer') AS customer_name,"
            " COALESCE(act.name, 'Delivery partner') AS collector_name"
            " FROM dues_cash_receipts d"
            " JOIN users u ON u.id = d.customer_id"
            " LEFT JOIN users act ON act.id = d.actor_id"
            " WHERE d.vendor_id = ? AND d.sale_date = ?"
            " ORDER BY d.created_at DESC",
            (vendor_id, sale_day),
        )).fetchall()

        dues_paid_today_by_cid: dict[str, int] = {}
        last_paid_at_by_cid: dict[str, str] = {}
        dues_collected_today = 0
        recent_collections: list[dict] = []
        for rec in receipt_rows:
            cid = str(rec["customer_id"])
            amt = int(rec["amount_paise"] or 0)
            dues_collected_today += amt
            dues_paid_today_by_cid[cid] = dues_paid_today_by_cid.get(cid, 0) + amt
            last_paid_at_by_cid.setdefault(cid, str(rec["created_at"]))
            recent_collections.append({
                "id": str(rec["id"]),
                "customer_id": cid,
                "customer_name": str(rec["customer_name"]),
                "collector_name": str(rec["collector_name"]),
                "actor_role": str(rec["actor_role"]),
                "amount_paise": amt,
                "dues_after_paise": int(rec["dues_after_paise"] or 0),
                "verified_with_code": bool(rec["verified_with_code"]),
                "note": rec["note"] or "",
                "created_at": str(rec["created_at"]),
            })

        # Also count route + counter cash today for a true daily cash summary
        stop_rows = (await self._conn.execute(
            "SELECT s.customer_id, s.triple FROM stops s JOIN routes r ON r.id = s.route_id"
            " WHERE r.vendor_id = ? AND r.date = ? AND s.status = 'done'",
            (vendor_id, sale_day),
        )).fetchall()
        delivery_cash_by_cid: dict[str, int] = {}
        delivery_cash_today = 0
        import json as _json  # noqa: PLC0415

        for sr in stop_rows:
            try:
                t = _json.loads(sr["triple"]) if sr["triple"] else {}
            except (ValueError, TypeError):
                t = {}
            pod = t.get("pod") if isinstance(t.get("pod"), dict) else {}
            cash = int(pod.get("cash") or t.get("cash") or 0)
            delivery_cash_today += cash
            if sr["customer_id"]:
                cid = str(sr["customer_id"])
                delivery_cash_by_cid[cid] = delivery_cash_by_cid.get(cid, 0) + cash

        counter_rows = (await self._conn.execute(
            "SELECT customer_id, COALESCE(SUM(cash_paise), 0) AS cash"
            " FROM vendor_counter_sales WHERE vendor_id = ? AND sale_date = ? GROUP BY customer_id",
            (vendor_id, sale_day),
        )).fetchall()
        for cr in counter_rows:
            c = int(cr["cash"] or 0)
            delivery_cash_today += c
            if cr["customer_id"]:
                cid = str(cr["customer_id"])
                delivery_cash_by_cid[cid] = delivery_cash_by_cid.get(cid, 0) + c

        vp = (await self._conn.execute(
            "SELECT in_hand FROM vendor_profile WHERE user_id = ?", (vendor_id,)
        )).fetchone()
        vendor_in_hand = int(vp["in_hand"] or 0) if vp else 0

        pos_customers: list[dict] = []
        total_pending_dues = 0
        requested_count = 0
        unpaid_count = 0
        paid_today_count = 0

        for c in raw_customers:
            cid = str(c["customer_id"])
            dues = max(0, int(c.get("dues") if c.get("dues") is not None else (c.get("dues_paise") or 0)))
            total_pending_dues += dues
            req = open_req_by_cid.get(cid)
            dues_paid_today = dues_paid_today_by_cid.get(cid, 0)
            deliv_cash_today = delivery_cash_by_cid.get(cid, 0)
            paid_today_total = dues_paid_today + deliv_cash_today

            if req is not None and dues > 0:
                pstate = "pickup_requested"
                requested_count += 1
                unpaid_count += 1
            elif dues > 0:
                pstate = "unpaid"
                unpaid_count += 1
            elif paid_today_total > 0:
                pstate = "paid_today"
                paid_today_count += 1
            else:
                pstate = "clear"

            is_vendor_origin = bool(c.get("is_vendor_created")) or str(c.get("created_via") or "") == "vendor"
            phone_val = str(c.get("customer_phone") or c.get("phone") or "")
            pos_customers.append({
                "customer_id": cid,
                "name": str(c.get("customer_name") or c.get("name") or "Customer"),
                "phone": phone_val if is_vendor_origin else mask_phone(phone_val),
                "address": addr_by_cid.get(cid, "Delivery address"),
                "origin": "vendor" if is_vendor_origin else "app",
                "is_subscribed": str(c.get("subscription_status") or "") == "active",
                "held_jars": int(c.get("held") if c.get("held") is not None else (c.get("held_jars") or 0)),
                "dues_paise": dues,
                "advance_paise": max(0, int(c.get("advance_paise") or 0)),
                "paid_today_paise": paid_today_total,
                "dues_paid_today_paise": dues_paid_today,
                "last_collected_at": last_paid_at_by_cid.get(cid),
                "payment_state": pstate,
                "active_request": (
                    {
                        "id": str(req["id"]),
                        "requested_amount_paise": min(dues, int(req["requested_amount_paise"] or dues)),
                        "has_verification_code": bool(str(req.get("verification_code") or "").strip()),
                        "note": req.get("note") or "",
                        "created_at": str(req["created_at"]),
                    }
                    if req is not None and dues > 0
                    else None
                ),
            })

        state_rank = {"pickup_requested": 0, "unpaid": 1, "paid_today": 2, "clear": 3}
        pos_customers.sort(key=lambda item: (state_rank.get(item["payment_state"], 9), -int(item["dues_paise"]), str(item["name"]).lower()))

        requests_out = []
        for r in req_rows:
            cid = str(r["customer_id"])
            matching = next((c for c in pos_customers if c["customer_id"] == cid), None)
            live_dues = int(matching["dues_paise"]) if matching else 0
            if live_dues <= 0:
                continue
            requests_out.append({
                "id": str(r["id"]),
                "customer_id": cid,
                "customer_name": str(r["customer_name"] or "Customer"),
                "address": addr_by_cid.get(cid, "Delivery address"),
                "requested_amount_paise": min(live_dues, int(r["requested_amount_paise"] or live_dues)),
                "dues_paise": live_dues,
                "has_verification_code": True,
                "note": r["note"] or "",
                "created_at": str(r["created_at"]),
            })

        return {
            "date": sale_day,
            "vendor_id": vendor_id,
            "summary": {
                "duty_status": prof.get("duty_status", "on_duty"),
                "total_pending_dues_paise": total_pending_dues,
                "dues_collected_today_paise": dues_collected_today,
                "delivery_cash_today_paise": delivery_cash_today,
                "total_cash_collected_today_paise": dues_collected_today + delivery_cash_today,
                "requested_count": requested_count,
                "unpaid_count": unpaid_count,
                "paid_today_count": paid_today_count,
                "vendor_in_hand_paise": vendor_in_hand,
            },
            "requests": requests_out,
            "customers": pos_customers,
            "recent_collections": recent_collections[:25],
        }

    async def collect_dues_cash(
        self,
        *,
        actor_id: str,
        actor_role: str,
        vendor_id: str,
        customer_id: str,
        amount_paise: int,
        request_id: str | None = None,
        verification_code: str | None = None,
        note: str | None = None,
        idem_key: str | None = None,
    ) -> dict:
        """Strictly verify and collect cash dues against server ledger.dues, updating vendor.in_hand."""
        await self.ensure_tables()
        clean_idem = (idem_key or "").strip() or None
        if clean_idem is not None:
            replay = (await self._conn.execute(
                "SELECT * FROM dues_cash_receipts WHERE actor_id = ? AND idempotency_key = ?",
                (actor_id, clean_idem),
            )).fetchone()
            if replay is not None:
                return {
                    "receipt": dict(replay),
                    "customer_id": customer_id,
                    "collected_paise": int(replay["amount_paise"]),
                    "remaining_dues_paise": int(replay["dues_after_paise"]),
                    "replay": True,
                }

        crow = (await self._conn.execute(
            "SELECT id, name, assigned_vendor_id FROM users WHERE id = ? AND role = 'user'",
            (customer_id,),
        )).fetchone()
        if crow is None or str(crow["assigned_vendor_id"] or "") != vendor_id:
            raise NotFoundError("Customer not found under your vendor.", {"customer_id": customer_id})

        led = await self._ledger.get(customer_id)
        dues_before = max(0, int(led.get("dues") or 0))
        if dues_before <= 0:
            raise ValidationError(
                "Customer has no pending dues to collect.",
                {"code": "NO_DUES_PENDING", "dues_paise": 0},
            )

        amt = int(amount_paise)
        if amt <= 0:
            raise ValidationError("Collected cash must be greater than Rs 0.", {"code": "INVALID_AMOUNT"})
        if amt > dues_before:
            raise ValidationError(
                f"Entered cash Rs {amt // 100} exceeds customer pending dues Rs {dues_before // 100}.",
                {"code": "DUES_EXCEEDED", "dues_paise": dues_before, "attempted_paise": amt},
            )

        # Look up any open customer request for verification enforcement
        open_req = None
        if request_id:
            open_req = (await self._conn.execute(
                "SELECT * FROM dues_collection_requests WHERE id = ? AND customer_id = ? AND vendor_id = ?",
                (request_id, customer_id, vendor_id),
            )).fetchone()
            if open_req is None:
                raise NotFoundError("Dues pickup request not found.", {"request_id": request_id})
            if open_req["status"] != "requested":
                raise ConflictError("This cash pickup request is already settled.", {"status": open_req["status"]})
        else:
            open_req = (await self._conn.execute(
                "SELECT * FROM dues_collection_requests"
                " WHERE customer_id = ? AND vendor_id = ? AND status = 'requested'"
                " ORDER BY created_at DESC LIMIT 1",
                (customer_id, vendor_id),
            )).fetchone()

        verified_with_code = 0
        if open_req is not None and actor_role == "rider":
            expected = str(open_req["verification_code"] or "").strip()
            provided = str(verification_code or "").strip()
            if not expected or not hmac.compare_digest(expected, provided):
                raise ValidationError(
                    "Invalid 4-digit settlement code. Ask the customer for the code shown in Wallet.",
                    {"code": "INVALID_VERIFICATION_CODE"},
                )
            verified_with_code = 1

        receipt_id = new_uuid7()
        now = utc_now_iso()
        sale_day = ist_today_iso()
        clean_note = str(note or "").strip()[:240]
        dues_after = dues_before - amt
        req_id = str(open_req["id"]) if open_req is not None else None

        with WRITE_LOCK:
            try:
                await self._ledger.apply_event(
                    customer_id,
                    d_dues=-amt,
                    ref=f"dues_cash:{receipt_id}",
                    actor=actor_id,
                    reason=f"{actor_role} collected cash dues",
                    commit=False,
                )
                await ensure_profile(self._conn, vendor_id)
                await self._conn.execute(
                    "UPDATE vendor_profile SET in_hand = in_hand + ? WHERE user_id = ?",
                    (amt, vendor_id),
                )
                await self._conn.execute(
                    "INSERT INTO dues_cash_receipts("
                    " id, vendor_id, customer_id, request_id, actor_id, actor_role,"
                    " amount_paise, dues_before_paise, dues_after_paise,"
                    " verified_with_code, sale_date, idempotency_key, note, created_at"
                    ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    (
                        receipt_id, vendor_id, customer_id, req_id, actor_id, actor_role,
                        amt, dues_before, dues_after, verified_with_code,
                        sale_day, clean_idem, clean_note, now,
                    ),
                )
                if req_id is not None:
                    await self._conn.execute(
                        "UPDATE dues_collection_requests"
                        " SET status = 'collected', collected_amount_paise = ?,"
                        " collected_by_rider_id = ?, collected_by_role = ?,"
                        " collected_at = ?, updated_at = ?, note = COALESCE(NULLIF(?, ''), note)"
                        " WHERE id = ? AND status = 'requested'",
                        (amt, actor_id, actor_role, now, now, clean_note, req_id),
                    )
                await write_audit(
                    self._conn,
                    actor=actor_id,
                    actor_role=actor_role,
                    action=f"{actor_role}.dues.collect_cash",
                    entity="users",
                    entity_id=customer_id,
                    before=f"dues_paise={dues_before}",
                    after=f"collected_paise={amt},dues_after_paise={dues_after},verified={verified_with_code}",
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

        from app.core import memo  # noqa: PLC0415

        memo.invalidate_prefix(f"vendor-analytics:{vendor_id}:")
        from app.services.notifications import emit_notification  # noqa: PLC0415
        from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

        collected_payload = {
            "receipt_id": receipt_id,
            "customer_id": customer_id,
            "customer_name": str(crow["name"] or "Customer"),
            "collected_paise": amt,
            "remaining_dues_paise": dues_after,
            "actor_role": actor_role,
        }
        await emit_notification(
            self._conn,
            user_id=customer_id,
            event_type="dues_cash_collected",
            entity_type="dues_cash_receipts",
            entity_id=receipt_id,
            payload=collected_payload,
        )
        if actor_role != "vendor":
            await emit_notification(
                self._conn,
                user_id=vendor_id,
                event_type="dues_cash_collected",
                entity_type="dues_cash_receipts",
                entity_id=receipt_id,
                payload=collected_payload,
            )

        await emit_sync_signal(
            vendor_id=vendor_id,
            rider_id=actor_id if actor_role == "rider" else None,
            entity_user_id=customer_id,
            scope="wallet",
            resource_id=receipt_id,
        )
        receipt = (await self._conn.execute(
            "SELECT * FROM dues_cash_receipts WHERE id = ?", (receipt_id,)
        )).fetchone()
        return {
            "receipt": dict(receipt) if receipt else {"id": receipt_id, "amount_paise": amt},
            "customer_id": customer_id,
            "customer_name": str(crow["name"] or "Customer"),
            "collected_paise": amt,
            "remaining_dues_paise": dues_after,
            "verified_with_code": bool(verified_with_code),
        }

    # -- F8 Cash Custody Declarations (tally-only, never mutates in_hand) -----

    async def ensure_cash_declarations_table(self) -> None:
        rows = (await self._conn.execute(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'cash_declarations'"
        )).fetchall()
        if rows:
            return
        with WRITE_LOCK:
            await self._conn.execute(
                "CREATE TABLE IF NOT EXISTS cash_declarations ("
                " id TEXT PRIMARY KEY,"
                " actor_id TEXT NOT NULL REFERENCES users(id),"
                " actor_role TEXT NOT NULL,"
                " vendor_id TEXT NOT NULL REFERENCES users(id),"
                " duty_ref TEXT NOT NULL,"
                " system_total_paise INTEGER NOT NULL,"
                " declared_paise INTEGER NOT NULL,"
                " variance_paise INTEGER NOT NULL,"
                " note TEXT NOT NULL DEFAULT '',"
                " status TEXT NOT NULL DEFAULT 'submitted',"
                " confirmed_by TEXT REFERENCES users(id),"
                " confirmed_at TEXT,"
                " created_at TEXT NOT NULL"
                ")"
            )
            await self._conn.execute(
                "CREATE INDEX IF NOT EXISTS idx_cash_declarations_vendor_role_time"
                " ON cash_declarations(vendor_id, actor_role, created_at DESC)"
            )
            await self._conn.execute(
                "CREATE INDEX IF NOT EXISTS idx_cash_declarations_actor_time"
                " ON cash_declarations(actor_id, created_at DESC)"
            )
            self._conn.commit()
        reset_schema_cache()

    @staticmethod
    def _parse_iso_utc(raw: str | None) -> _dt.datetime | None:
        s = (raw or "").strip()
        if not s:
            return None
        if s.endswith("Z"):
            s = f"{s[:-1]}+00:00"
        try:
            dt = _dt.datetime.fromisoformat(s)
        except ValueError:
            return None
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=_dt.timezone.utc)
        return dt.astimezone(_dt.timezone.utc)

    async def rider_shift_cash_total(self, rider_id: str, since_iso: str | None) -> int:
        """Sum delivery + dues + counter cash physically collected by rider since shift start."""
        today_ist = ist_today_iso()
        shift_dt = self._parse_iso_utc(since_iso)
        if shift_dt is None:
            ist_tz = _dt.timezone(_dt.timedelta(hours=5, minutes=30))
            shift_dt = _dt.datetime.strptime(today_ist, "%Y-%m-%d").replace(tzinfo=ist_tz).astimezone(_dt.timezone.utc)
            floor_ist_day = today_ist
        else:
            ist_tz = _dt.timezone(_dt.timedelta(hours=5, minutes=30))
            floor_ist_day = min(today_ist, shift_dt.astimezone(ist_tz).date().isoformat())

        total = 0
        stop_rows = (await self._conn.execute(
            "SELECT s.triple, s.synced_at, r.date FROM stops s JOIN routes r ON r.id = s.route_id"
            " WHERE s.rider_id = ? AND s.status = 'done' AND (r.date >= ? OR substr(COALESCE(s.synced_at, ''), 1, 10) >= ?)",
            (rider_id, floor_ist_day, floor_ist_day),
        )).fetchall()
        for sr in stop_rows:
            ts = self._parse_iso_utc(sr["synced_at"])
            if ts is not None:
                if ts < shift_dt:
                    continue
            elif str(sr["date"] or "") < floor_ist_day:
                continue
            try:
                t = _json.loads(sr["triple"]) if sr["triple"] else {}
            except (ValueError, TypeError):
                t = {}
            pod = t.get("pod") if isinstance(t.get("pod"), dict) else {}
            total += max(0, int(pod.get("cash") or t.get("cash") or 0))

        dues_rows = (await self._conn.execute(
            "SELECT amount_paise, created_at FROM dues_cash_receipts"
            " WHERE actor_id = ? AND actor_role = 'rider' AND sale_date >= ?",
            (rider_id, floor_ist_day),
        )).fetchall()
        for dr in dues_rows:
            ts = self._parse_iso_utc(dr["created_at"])
            if ts is None or ts >= shift_dt:
                total += max(0, int(dr["amount_paise"] or 0))

        try:
            vcs_rows = (await self._conn.execute(
                "SELECT cash_paise, created_at FROM vendor_counter_sales"
                " WHERE recorded_by_user_id = ? AND recorded_by_role = 'rider' AND sale_date >= ?",
                (rider_id, floor_ist_day),
            )).fetchall()
            for vr in vcs_rows:
                ts = self._parse_iso_utc(vr["created_at"])
                if ts is None or ts >= shift_dt:
                    total += max(0, int(vr["cash_paise"] or 0))
        except Exception:
            pass
        return total

    async def has_declaration_for_ref(self, actor_id: str, actor_role: str, duty_ref: str) -> bool:
        await self.ensure_cash_declarations_table()
        row = (await self._conn.execute(
            "SELECT 1 FROM cash_declarations WHERE actor_id = ? AND actor_role = ? AND duty_ref = ? LIMIT 1",
            (actor_id, actor_role, duty_ref),
        )).fetchone()
        return row is not None

    async def submit_cash_declaration(
        self,
        *,
        actor_id: str,
        actor_role: str,
        vendor_id: str,
        duty_ref: str,
        system_total_paise: int,
        declared_paise: int,
        note: str = "",
        commit: bool = True,
    ) -> dict:
        await self.ensure_cash_declarations_table()
        if declared_paise < 0:
            raise ValidationError("Declared amount cannot be negative.", {"declared_paise": declared_paise})
        decl_id = new_uuid7()
        now = utc_now_iso()
        variance = int(declared_paise) - int(system_total_paise)
        clean_note = (note or "").strip()[:500]
        if commit:
            with WRITE_LOCK:
                await self._insert_declaration_locked(
                    decl_id=decl_id,
                    actor_id=actor_id,
                    actor_role=actor_role,
                    vendor_id=vendor_id,
                    duty_ref=duty_ref,
                    system_total_paise=int(system_total_paise),
                    declared_paise=int(declared_paise),
                    variance_paise=variance,
                    note=clean_note,
                    now=now,
                )
                self._conn.commit()
        else:
            await self._insert_declaration_locked(
                decl_id=decl_id,
                actor_id=actor_id,
                actor_role=actor_role,
                vendor_id=vendor_id,
                duty_ref=duty_ref,
                system_total_paise=int(system_total_paise),
                declared_paise=int(declared_paise),
                variance_paise=variance,
                note=clean_note,
                now=now,
            )
        row = (await self._conn.execute(
            "SELECT d.*, COALESCE(u.name, '') AS actor_name, COALESCE(v.name, '') AS vendor_name"
            " FROM cash_declarations d"
            " LEFT JOIN users u ON u.id = d.actor_id"
            " LEFT JOIN users v ON v.id = d.vendor_id"
            " WHERE d.id = ?",
            (decl_id,),
        )).fetchone()
        return dict(row) if row else {
            "id": decl_id,
            "actor_id": actor_id,
            "actor_role": actor_role,
            "vendor_id": vendor_id,
            "duty_ref": duty_ref,
            "system_total_paise": int(system_total_paise),
            "declared_paise": int(declared_paise),
            "variance_paise": variance,
            "note": clean_note,
            "status": "submitted",
            "created_at": now,
        }

    async def _insert_declaration_locked(
        self,
        *,
        decl_id: str,
        actor_id: str,
        actor_role: str,
        vendor_id: str,
        duty_ref: str,
        system_total_paise: int,
        declared_paise: int,
        variance_paise: int,
        note: str,
        now: str,
    ) -> None:
        await self._conn.execute(
            "INSERT INTO cash_declarations("
            " id, actor_id, actor_role, vendor_id, duty_ref,"
            " system_total_paise, declared_paise, variance_paise,"
            " note, status, created_at"
            ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'submitted', ?)",
            (
                decl_id,
                actor_id,
                actor_role,
                vendor_id,
                duty_ref,
                system_total_paise,
                declared_paise,
                variance_paise,
                note,
                now,
            ),
        )
        await write_audit(
            self._conn,
            actor=actor_id,
            actor_role=actor_role,
            action=f"{actor_role}.cash_declaration",
            entity="cash_declarations",
            entity_id=decl_id,
            after=f"system={system_total_paise},declared={declared_paise},variance={variance_paise}",
        )

    async def list_cash_declarations(
        self,
        *,
        vendor_id: str | None = None,
        actor_id: str | None = None,
        actor_role: str | None = None,
        limit: int = 50,
    ) -> list[dict]:
        await self.ensure_cash_declarations_table()
        clauses: list[str] = []
        args: list[object] = []
        if vendor_id:
            clauses.append("d.vendor_id = ?")
            args.append(vendor_id)
        if actor_id:
            clauses.append("d.actor_id = ?")
            args.append(actor_id)
        if actor_role:
            clauses.append("d.actor_role = ?")
            args.append(actor_role)
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        args.append(max(1, min(200, int(limit))))
        rows = (await self._conn.execute(
            f"SELECT d.*, COALESCE(u.name, '') AS actor_name, COALESCE(v.name, '') AS vendor_name,"  # noqa: S608
            " COALESCE(c.name, '') AS confirmer_name"
            " FROM cash_declarations d"
            " LEFT JOIN users u ON u.id = d.actor_id"
            " LEFT JOIN users v ON v.id = d.vendor_id"
            " LEFT JOIN users c ON c.id = d.confirmed_by"
            f" {where} ORDER BY d.created_at DESC LIMIT ?",
            tuple(args),
        )).fetchall()
        return [dict(r) for r in rows]

    async def review_cash_declaration(
        self,
        *,
        declaration_id: str,
        reviewer_id: str,
        reviewer_role: str,
        action: str,
        note: str = "",
        required_vendor_id: str | None = None,
        required_actor_role: str | None = None,
    ) -> dict:
        await self.ensure_cash_declarations_table()
        if action not in ("confirm", "dispute"):
            raise ValidationError("Action must be 'confirm' or 'dispute'.", {"action": action})
        row = (await self._conn.execute(
            "SELECT * FROM cash_declarations WHERE id = ?",
            (declaration_id,),
        )).fetchone()
        if row is None:
            raise NotFoundError("Cash declaration not found.", {"id": declaration_id})
        if required_vendor_id and str(row["vendor_id"]) != required_vendor_id:
            raise NotFoundError("Cash declaration not found.", {"id": declaration_id})
        if required_actor_role and str(row["actor_role"]) != required_actor_role:
            raise ValidationError(
                "You cannot review this declaration type.",
                {"actor_role": row["actor_role"]},
            )
        new_status = "confirmed" if action == "confirm" else "disputed"
        now = utc_now_iso()
        clean_note = (note or "").strip()[:500]
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE cash_declarations SET status = ?, confirmed_by = ?, confirmed_at = ?,"
                " note = CASE WHEN ? != '' THEN ? ELSE note END WHERE id = ?",
                (new_status, reviewer_id, now, clean_note, clean_note, declaration_id),
            )
            await write_audit(
                self._conn,
                actor=reviewer_id,
                actor_role=reviewer_role,
                action=f"{reviewer_role}.cash_declaration.{new_status}",
                entity="cash_declarations",
                entity_id=declaration_id,
                before=str(row["status"]),
                after=new_status,
            )
            self._conn.commit()
        fresh = (await self._conn.execute(
            "SELECT d.*, COALESCE(u.name, '') AS actor_name, COALESCE(v.name, '') AS vendor_name,"
            " COALESCE(c.name, '') AS confirmer_name"
            " FROM cash_declarations d"
            " LEFT JOIN users u ON u.id = d.actor_id"
            " LEFT JOIN users v ON v.id = d.vendor_id"
            " LEFT JOIN users c ON c.id = d.confirmed_by"
            " WHERE d.id = ?",
            (declaration_id,),
        )).fetchone()
        return dict(fresh) if fresh else {"id": declaration_id, "status": new_status}
