from __future__ import annotations


from app.core.errors import ValidationError
from app.db import WRITE_LOCK
from app.services.vendor._common import (
    _now,
)

class VendorDutyMixin:
    async def duty(
        self,
        vendor_id: str,
        on: bool,
        *,
        declared_paise: int | None = None,
        note: str = "",
    ) -> dict:
        from app.services.dispatch_service import ensure_profile
        from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

        prof = await ensure_profile(self._conn, vendor_id)
        since = _now()
        dcs = DuesCollectionService(self._conn)
        if not on and declared_paise is not None:
            await dcs.ensure_cash_declarations_table()
        declaration: dict | None = None
        with WRITE_LOCK:
            try:
                if on:
                    await self._conn.execute(
                        "UPDATE vendor_profile SET on_duty = 1, duty_on = ?,"
                        " duty_off = NULL WHERE user_id = ?",
                        (since, vendor_id),
                    )
                else:
                    if declared_paise is not None:
                        in_hand_now = int(prof.get("in_hand") or 0)
                        duty_ref = str(prof.get("duty_on") or since[:10])
                        declaration = await dcs.submit_cash_declaration(
                            actor_id=vendor_id,
                            actor_role="vendor",
                            vendor_id=vendor_id,
                            duty_ref=duty_ref,
                            system_total_paise=in_hand_now,
                            declared_paise=int(declared_paise),
                            note=note,
                            commit=False,
                        )
                    await self._conn.execute(
                        "UPDATE vendor_profile SET on_duty = 0, duty_off = ?"
                        " WHERE user_id = ?",
                        (since, vendor_id),
                    )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        repooled = 0
        if not on:
            # Duty-off keeps the promise on the confirm copy ("baki stops ruk
            # jayenge"): pending stops return to the zone pool in the same
            # flow, audited with the count. Separate txn — auto_repool owns
            # its lock (WRITE_LOCK is not reentrant).
            from app.services.dispatch_service import auto_repool, write_audit  # noqa: PLC0415 (lazy, lock-safe)

            repooled = int((await auto_repool(self._conn, vendor_id,
                                              {"id": vendor_id, "role": "vendor"}))["repooled"])
            with WRITE_LOCK:
                try:
                    await write_audit(self._conn, actor=vendor_id, action="vendor.duty_off",
                                      entity="vendors", entity_id=vendor_id)
                    self._conn.commit()
                except Exception:
                    self._conn.rollback()
                    raise
        out: dict = {"vendor_id": vendor_id, "duty_on": bool(on), "since": since, "repooled": repooled}
        if declaration is not None:
            out["declaration"] = declaration
        return out

    async def is_on_duty(self, vendor_id: str) -> bool:
        from app.services.dispatch_service import ensure_profile

        prof = await ensure_profile(self._conn, vendor_id)
        return bool(prof.get("on_duty"))

    async def stockout(self, vendor_id: str, reason: str = "") -> dict:
        """Vendor emergency SOS: vehicle is out of stock mid-route.
        Pending stops return to zone pool so backup vendors can fulfill them.
        """
        from app.services.dispatch_service import auto_repool, write_audit
        repooled = int((await auto_repool(self._conn, vendor_id,
                                          {"id": vendor_id, "role": "vendor"}))["repooled"])
        with WRITE_LOCK:
            try:
                await self._conn.execute(
                    "UPDATE vendor_profile SET on_duty = 0, duty_off = ? WHERE user_id = ?",
                    (_now(), vendor_id),
                )
                await write_audit(self._conn, actor=vendor_id, action="vendor.stockout",
                                  entity="vendors", entity_id=vendor_id,
                                  after=reason or "Emergency stockout reported")
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        return {
            "vendor_id": vendor_id,
            "status": "stockout_recorded",
            "repooled_stops": repooled,
            "message": f"Emergency recorded. {repooled} remaining stops sent for repooling.",
        }

    async def request_leave(
        self,
        vendor_id: str,
        start_date: str,
        end_date: str,
        reason: str = "",
        *,
        cover_vendor_id: str | None = None,
    ) -> dict:
        import uuid
        s_date, e_date = str(start_date).strip(), str(end_date).strip()
        if not s_date or not e_date or s_date > e_date:
            raise ValidationError(message="start_date must be <= end_date (YYYY-MM-DD).", details={})
        cover_id = (cover_vendor_id or "").strip() or None
        if cover_id:
            if cover_id == vendor_id:
                raise ValidationError(message="Cover vendor must be a different vendor.", details={})
            cov = (await self._conn.execute(
                "SELECT id, role, suspended FROM users WHERE id = ?",
                (cover_id,),
            )).fetchone()
            if cov is None or str(cov["role"]) != "vendor" or bool(cov["suspended"]):
                raise ValidationError(message="Selected cover vendor is unavailable.", details={})
        lid = uuid.uuid4().hex
        now = _now()
        with WRITE_LOCK:
            try:
                await self._conn.execute(
                    "INSERT INTO vendor_leaves(id, vendor_id, start_date, end_date, reason, cover_vendor_id, status, created_at)"
                    " VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)",
                    (lid, vendor_id, s_date, e_date, reason or "", cover_id, now),
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        row = (await self._conn.execute("SELECT * FROM vendor_leaves WHERE id = ?", (lid,))).fetchone()
        return dict(row)

    async def list_leaves(self, vendor_id: str) -> list[dict]:
        rows = (await self._conn.execute(
            "SELECT * FROM vendor_leaves WHERE vendor_id = ? ORDER BY created_at DESC",
            (vendor_id,),
        )).fetchall()
        return [dict(r) for r in rows]

    async def submit_cash_declaration(
        self,
        vendor_id: str,
        *,
        declared_paise: int,
        note: str = "",
    ) -> dict:
        from app.services.dispatch_service import ensure_profile
        from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

        prof = await ensure_profile(self._conn, vendor_id)
        sys_total = int(prof.get("in_hand") or 0)
        duty_ref = str(prof.get("duty_on") or _now()[:10])
        decl = await DuesCollectionService(self._conn).submit_cash_declaration(
            actor_id=vendor_id,
            actor_role="vendor",
            vendor_id=vendor_id,
            duty_ref=duty_ref,
            system_total_paise=sys_total,
            declared_paise=declared_paise,
            note=note,
        )
        return {"declaration": decl}

    async def list_cash_declarations(self, vendor_id: str, limit: int = 50) -> dict:
        from app.services.dispatch_service import ensure_profile
        from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

        prof = await ensure_profile(self._conn, vendor_id)
        dcs = DuesCollectionService(self._conn)
        rows = await dcs.list_cash_declarations(vendor_id=vendor_id, limit=limit)
        rider_rows = [r for r in rows if str(r.get("actor_role")) == "rider"]
        vendor_rows = [r for r in rows if str(r.get("actor_role")) == "vendor"]
        return {
            "in_hand_paise": int(prof.get("in_hand") or 0),
            "rider_declarations": rider_rows,
            "vendor_declarations": vendor_rows,
        }

    async def review_rider_cash_declaration(
        self,
        vendor_id: str,
        declaration_id: str,
        *,
        action: str,
        note: str = "",
    ) -> dict:
        from app.services.dues_collection_service import DuesCollectionService  # noqa: PLC0415

        decl = await DuesCollectionService(self._conn).review_cash_declaration(
            declaration_id=declaration_id,
            reviewer_id=vendor_id,
            reviewer_role="vendor",
            action=action,
            note=note,
            required_vendor_id=vendor_id,
            required_actor_role="rider",
        )
        return {"declaration": decl}
