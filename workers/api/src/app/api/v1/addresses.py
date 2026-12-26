"""Address routes: Pydantic boundary -> service rules -> AddressRepo -> 2xx.

Bare `router` (mounted under /v1 by the app factory — same pattern as
quotes.py). Every endpoint is owner-scoped behind session auth (C1 owns
app.api.auth_deps; the ImportError fallback below is slice-2 scaffolding only
and raises 401 until C1 lands — this file never defines auth itself).

IDOR: repo miss -> NotFoundError (same shape as not-found, no oracle §3).
Pydantic boundary failures -> 400 VALIDATION via B1's handler. Active-order
edit/delete blocks -> 409 STATE_CONFLICT from the repo.
Reads stay on get_current_user (suspended users keep history); create/update/
delete need require_active_user (suspended -> 403, zero writes).
"""

from fastapi import APIRouter, Depends, Response

from app.api.deps import get_db_conn
from app.core.errors import NotFoundError

try:  # C1 owns app.api.auth_deps; fallback 401s until it lands.
    from app.api.auth_deps import get_current_user, require_active_user, require_household_scope  # type: ignore
except ImportError:  # pragma: no cover

    async def get_current_user():  # type: ignore
        from fastapi import HTTPException

        raise HTTPException(status_code=401, detail="Unauthorized")

    async def require_active_user():  # type: ignore
        from fastapi import HTTPException

        raise HTTPException(status_code=401, detail="Unauthorized")

    def require_household_scope(*_roles: str, active_only: bool = True):  # type: ignore
        return require_active_user if active_only else get_current_user


from app.core.http_utils import entity_id as _eid  # noqa: E402
from app.repositories.address_repo import AddressRepo  # noqa: E402
from app.schemas.addresses import AddressIn, AddressOut, AddressPatch  # noqa: E402
from app.services import address_service  # noqa: E402

router = APIRouter(tags=["addresses"])
_addr_reader = require_household_scope("head", "manager", active_only=False)
_addr_head = require_household_scope("head")


def _user_id(user) -> str:
    return _eid(user)


def _to_out(row: dict, needs_pin_confirm: bool = False) -> AddressOut:
    return AddressOut(
        id=str(row["id"]),
        type=row["type"],
        label=row.get("label"),
        lat=float(row["lat"]),
        lng=float(row["lng"]),
        place_id=row.get("place_id"),
        formatted=row.get("formatted"),
        landmark=row.get("landmark"),
        pincode=str(row["pincode"]),
        lift_flag=bool(row.get("lift_flag")),
        serviceable=bool(row.get("serviceable", 1)),
        needs_pin_confirm=needs_pin_confirm,
        created_at=row.get("created_at"),
        house=row.get("house"),
        street=row.get("street"),
        area=row.get("area"),
        phone=row.get("phone"),
    )


@router.get("/addresses", response_model=list[AddressOut])
async def list_addresses(user=Depends(_addr_reader), conn=Depends(get_db_conn)):
    rows = await AddressRepo(conn).list_by_user(_user_id(user))
    return [_to_out(r) for r in rows]


async def _notify_vendor_customer_changed(conn, uid: str) -> None:
    from app.db_schema import user_columns  # noqa: PLC0415
    from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

    if "assigned_vendor_id" not in await user_columns(conn):
        return
    u_row = (await conn.execute("SELECT assigned_vendor_id FROM users WHERE id = ?", (uid,))).fetchone()
    if u_row and u_row["assigned_vendor_id"]:
        await emit_sync_signal(vendor_id=str(u_row["assigned_vendor_id"]), scope="customers", resource_id=uid)


@router.post("/addresses", response_model=AddressOut, status_code=201)
async def create_address(payload: AddressIn, user=Depends(_addr_head), conn=Depends(get_db_conn)):
    from app.services.dispatch_service import assign_customer_by_pincode  # noqa: PLC0415

    uid = _user_id(user)
    address_service.verify_place_id_stub(payload.place_id)
    serviceable = address_service.serviceability(payload.pincode)
    row = await AddressRepo(conn).create(uid, payload, serviceable=serviceable)
    await assign_customer_by_pincode(conn, uid, payload.pincode)
    await _notify_vendor_customer_changed(conn, uid)
    return _to_out(row, address_service.needs_pin_confirm(payload.accuracy_m))


@router.patch("/addresses/{addr_id}", response_model=AddressOut)
async def update_address(addr_id: str, payload: AddressPatch, user=Depends(_addr_head), conn=Depends(get_db_conn)):
    from app.services.dispatch_service import assign_customer_by_pincode  # noqa: PLC0415

    uid = _user_id(user)
    repo = AddressRepo(conn)
    if await repo.get_owned(addr_id, uid) is None:
        raise NotFoundError("Address not found", {"id": addr_id})
    data = payload.model_dump(exclude_unset=True)
    serviceable = address_service.serviceability(data["pincode"]) if data.get("pincode") else None
    row = await repo.update_owned(addr_id, uid, data, serviceable=serviceable)
    if row is None:  # raced delete
        raise NotFoundError("Address not found", {"id": addr_id})
    if data.get("pincode"):
        await assign_customer_by_pincode(conn, uid, str(data["pincode"]))
    await _notify_vendor_customer_changed(conn, uid)
    return _to_out(row, address_service.needs_pin_confirm(data.get("accuracy_m")))


@router.delete("/addresses/{addr_id}", status_code=204)
async def delete_address(addr_id: str, user=Depends(_addr_head), conn=Depends(get_db_conn)):
    ok = await AddressRepo(conn).delete_owned(addr_id, _user_id(user))
    if not ok:
        raise NotFoundError("Address not found", {"id": addr_id})
    return Response(status_code=204)
