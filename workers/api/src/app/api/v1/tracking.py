"""Live Rider Tracking REST & WebSocket endpoints (Rider, Vendor, Admin)."""

from __future__ import annotations

import json
import time
from typing import Any

from fastapi import APIRouter, Depends, HTTPException, Query, Request, WebSocket, WebSocketDisconnect
from fastapi.responses import Response

from app.api.auth_deps import require_household_scope, require_role
from app.api.deps import get_db_conn
from app.core.errors import ConflictError, get_trace_id
from app.core.http_utils import actor_id as _aid, entity_id as _eid, user_id as _uid
from app.core.worker_env import current_env, env_get
from app.repositories.session_repo import SessionRepo
from app.repositories.tracking_repo import TrackingRepo
from app.services.tracking_service import (
    MAX_WS_FRAME_BYTES,
    LocationPingIn,
    RateLimitExceededError,
    RoutePlanIn,
    TrackingConfigPatchIn,
    TrackingNotEligibleError,
    TrackingService,
    TrackingSessionIn,
    invalidate_tracking_config_cache,
    local_shard_hub,
    mint_ws_ticket,
    shard_for_vendor,
    verify_ws_ticket,
)

rider_tracking_router = APIRouter(tags=["rider-tracking"])
vendor_tracking_router = APIRouter(tags=["vendor-tracking"])
admin_tracking_router = APIRouter(tags=["admin-tracking"])
customer_tracking_router = APIRouter(tags=["customer-tracking"])

_rider = require_role("rider")
_vendor = require_role("vendor")
_admin = require_role("admin")
_customer = require_household_scope("head", "manager", "receiver", active_only=False)

# Per-isolate HTTP fallback rate limiter (30 req/min per key)
_HTTP_LIMIT_WINDOW_S = 60.0
_HTTP_LIMIT_MAX = 30
_http_hits: dict[str, list[float]] = {}


def _enforce_http_rate(key: str) -> None:
    now = time.monotonic()
    hits = [t for t in _http_hits.get(key, []) if now - t < _HTTP_LIMIT_WINDOW_S]
    if len(hits) >= _HTTP_LIMIT_MAX:
        raise RateLimitExceededError("Too many tracking requests.", {"retry_after_s": 5})
    hits.append(now)
    if len(_http_hits) > 4096:
        _http_hits.clear()
    _http_hits[key] = hits


def _do_namespace(request: Request | None = None):
    env = None
    if request is not None:
        env = request.scope.get("env")
    env = env or current_env()
    if env is None:
        return None
    return getattr(env, "TRACKING_SHARD", None)


async def _auth_ws_bearer(conn, token: str, allowed_roles: set[str]) -> dict[str, Any] | None:
    import hashlib
    from app.core.time_utils import is_expired

    if not token:
        return None
    su = await SessionRepo(conn).find_session_user_by_access_hash(hashlib.sha256(token.encode()).hexdigest())
    if su is None or su.get("revoked_at") is not None or is_expired(su.get("expires_at", "")):
        return None
    if su.get("role") not in allowed_roles or bool(su.get("suspended")) or bool(su.get("head_suspended")):
        return None
    uid = str(su["user_id"])
    if su.get("role") == "user" and su.get("member_role") in ("manager", "receiver") and su.get("member_head_user_id"):
        uid = str(su["member_head_user_id"])
    return {
        "id": uid,
        "actor_user_id": str(su["user_id"]),
        "entity_user_id": uid,
        "role": su["role"],
        "name": su.get("name"),
        "phone": su.get("phone"),
    }


def _shard_stub(ns: Any, shard_id: int):
    name = f"shard-{shard_id}"
    if hasattr(ns, "getByName"):
        return ns.getByName(name)
    return ns.get(ns.idFromName(name))


async def _forward_ws_to_do(request: Request, ns: Any, *, shard_id: int, role: str, user_id: str, vendor_id: str = "", min_interval_s: int = 5):
    stub = _shard_stub(ns, shard_id)
    url = (
        f"https://track.internal/internal/ws"
        f"?role={role}&user_id={user_id}&vendor_id={vendor_id}&min_interval_s={min_interval_s}"
    )
    do_resp = await stub.fetch(url, headers=dict(request.headers))
    ws_obj = getattr(do_resp, "webSocket", None)
    return Response(status_code=do_resp.status, headers={"Upgrade": "websocket"}, media_type=None) if ws_obj is None else do_resp


# -- Rider Tracking Routes -----------------------------------------------------

@rider_tracking_router.get("/rider/tracking/policy")
async def get_rider_tracking_policy(conn=Depends(get_db_conn), user=Depends(_rider)):
    return await TrackingService(conn).evaluate_rider_eligibility(_uid(user), require_armed=True)


@rider_tracking_router.post("/rider/tracking/session")
async def set_rider_tracking_session(
    payload: TrackingSessionIn,
    request: Request,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    rid = _uid(user)
    res = await TrackingService(conn).set_session_state(rid, payload.action)
    ns = _do_namespace(request)
    if ns is not None and payload.action in ("stop", "pause") and res.get("vendor_id"):
        try:
            stub = _shard_stub(ns, int(res["shard_id"]))
            await stub.fetch(
                "https://track.internal/internal/rider-event",
                method="POST",
                headers={"content-type": "application/json"},
                body=json.dumps({
                    "type": "rider_stopped" if payload.action == "stop" else "rider_paused",
                    "rider_id": rid,
                    "vendor_id": res["vendor_id"],
                }),
            )
        except Exception:
            pass
    return res


@rider_tracking_router.post("/rider/tracking/ping")
async def post_rider_tracking_ping(
    payload: LocationPingIn,
    request: Request,
    conn=Depends(get_db_conn),
    user=Depends(_rider),
):
    rid = _uid(user)
    _enforce_http_rate(f"rider:{rid}")
    return await TrackingService(conn).ingest_http_ping(
        rid, payload, do_namespace=_do_namespace(request)
    )


@rider_tracking_router.post("/rider/tracking/ws-ticket")
async def issue_rider_ws_ticket(user=Depends(_rider)):
    _enforce_http_rate(f"rider_ticket:{_uid(user)}")
    ticket = mint_ws_ticket(user, ttl_s=60)
    return {**ticket, "ws_origin": env_get("TRACK_WS_ORIGIN") or ""}


@rider_tracking_router.post("/rider/tracking/route-plan")
async def post_rider_route_plan(payload: RoutePlanIn, conn=Depends(get_db_conn), user=Depends(_rider)):
    """Road geometry + leg distances for the rider's own stops (ADR-358).

    Server re-validates stop ownership and may silently re-sequence pending
    stops (≥5% saving, locked stop fixed). OSRM failures degrade to
    straight-line geometry in-band; this endpoint never 500s for routing.
    """
    rid = _uid(user)
    _enforce_http_rate(f"rider_route:{rid}")
    return await TrackingService(conn).route_plan(rid, payload)


@rider_tracking_router.websocket("/rider/tracking/ws")
async def rider_tracking_ws(websocket: WebSocket, conn=Depends(get_db_conn)):
    ticket = websocket.query_params.get("ticket", "").strip()
    ticket_user = verify_ws_ticket(ticket, expected_role="rider") if ticket else None
    if ticket_user is not None:
        user = {"id": ticket_user["uid"], "role": "rider"}
    else:
        auth = websocket.headers.get("authorization", "")
        _, _, bearer = auth.partition(" ")
        user = await _auth_ws_bearer(conn, bearer.strip(), {"rider"})
    if user is None:
        await websocket.close(code=4401)
        return

    svc = TrackingService(conn)
    try:
        policy = await svc.evaluate_rider_eligibility(str(user["id"]), require_armed=False)
    except TrackingNotEligibleError:
        await websocket.close(code=4403)
        return

    if not policy["eligible"]:
        await websocket.close(code=4403)
        return

    await websocket.accept()
    vendor_id = str(policy["vendor_id"])
    shard_id = int(policy["shard_id"])
    min_interval = int(policy["policy"]["min_ping_interval_s"])
    await websocket.send_text(json.dumps({"type": "connected", "shard_id": shard_id, "policy": policy["policy"]}))

    hub = local_shard_hub()
    try:
        while True:
            raw = await websocket.receive_text()
            if len(raw.encode("utf-8")) > MAX_WS_FRAME_BYTES:
                await websocket.close(code=1009)
                return
            if raw.strip() == "ping":
                await websocket.send_text('{"type":"pong"}')
                continue
            data = json.loads(raw)
            if data.get("type") == "ping":
                await websocket.send_text('{"type":"pong"}')
                continue
            ping = LocationPingIn.model_validate(data)
            if policy.get("active_order_ids"):
                # Fan-out is server policy truth only (ADR-359 G1): never widen
                # with client-supplied active_order_ids.
                merged = list(policy["active_order_ids"])[:50]
                ping = ping.model_copy(
                    update={
                        "active_order_id": (
                            ping.active_order_id
                            if ping.active_order_id in merged
                            else policy.get("active_order_id")
                        ),
                        "active_stop_id": ping.active_stop_id or policy.get("active_stop_id"),
                        "active_order_ids": merged,
                    }
                )
            try:
                res = await hub.ingest(
                    shard_id=shard_id,
                    rider_id=str(user["id"]),
                    vendor_id=vendor_id,
                    ping=ping,
                    min_interval_s=min_interval,
                )
                if res["status"] == "accepted":
                    await TrackingRepo(conn).upsert_live_status(res["event"])
                await websocket.send_text(json.dumps({
                    "type": "ack",
                    "status": res["status"],
                    "seq": res["event"].get("last_seq"),
                    "server_ts": res["event"].get("server_ts"),
                }))
            except RateLimitExceededError as exc:
                await websocket.send_text(json.dumps({"type": "error", "code": exc.code, "message": exc.message}))
    except WebSocketDisconnect:
        return


# -- Vendor Tracking Routes (strictly vendor-scoped) ---------------------------

@vendor_tracking_router.get("/vendor/tracking/live")
async def get_vendor_live_tracking(
    request: Request,
    status: str | None = Query(default=None),
    conn=Depends(get_db_conn),
    user=Depends(_vendor),
):
    vid = _uid(user)
    _enforce_http_rate(f"vendor:{vid}")
    return await TrackingService(conn).get_live_snapshot(
        vendor_id=vid,
        status_filter=status,
        do_namespace=_do_namespace(request),
    )


@vendor_tracking_router.post("/vendor/tracking/route-plan")
async def post_vendor_route_plan(payload: RoutePlanIn, conn=Depends(get_db_conn), user=Depends(_vendor)):
    """Same route plan for one of the vendor's own riders (ADR-359 scope)."""
    vid = _uid(user)
    _enforce_http_rate(f"vendor_route:{vid}")
    if not payload.rider_id:
        raise HTTPException(status_code=422, detail="rider_id is required")
    row = (
        await conn.execute(
            "SELECT assigned_vendor_id FROM users WHERE id = ? AND role = 'rider'",
            (payload.rider_id,),
        )
    ).fetchone()
    if row is None or str(row["assigned_vendor_id"] or "") != vid:
        raise HTTPException(status_code=404, detail="Rider not found")
    return await TrackingService(conn).route_plan(payload.rider_id, payload)


@vendor_tracking_router.post("/vendor/tracking/ws-ticket")
async def issue_vendor_ws_ticket(user=Depends(_vendor)):
    _enforce_http_rate(f"vendor_ticket:{_uid(user)}")
    ticket = mint_ws_ticket(user, ttl_s=60)
    return {**ticket, "ws_origin": env_get("TRACK_WS_ORIGIN") or ""}


@vendor_tracking_router.websocket("/vendor/tracking/ws")
async def vendor_tracking_ws(websocket: WebSocket, conn=Depends(get_db_conn)):
    ticket = websocket.query_params.get("ticket", "").strip()
    ticket_user = verify_ws_ticket(ticket, expected_role="vendor") if ticket else None
    if ticket_user is not None:
        user = {"id": ticket_user["uid"], "role": "vendor"}
    else:
        auth = websocket.headers.get("authorization", "")
        _, _, bearer = auth.partition(" ")
        user = await _auth_ws_bearer(conn, bearer.strip(), {"vendor"})
    if user is None:
        await websocket.close(code=4401)
        return

    vid = str(user["id"])
    await websocket.accept()
    hub = local_shard_hub()
    tag = f"vendor:{vid}"
    hub.subscribe(tag, websocket)
    try:
        snapshot = await TrackingService(conn).get_live_snapshot(vendor_id=vid)
        await websocket.send_text(json.dumps({"type": "snapshot", **snapshot}))
        while True:
            msg = await websocket.receive_text()
            if _is_ws_ping(msg):
                await websocket.send_text('{"type":"pong"}')
    except WebSocketDisconnect:
        pass
    finally:
        hub.unsubscribe(tag, websocket)


# -- Admin Tracking Routes (global view + config) ------------------------------

@admin_tracking_router.post("/admin/tracking/ws-ticket")
async def issue_admin_ws_ticket(user=Depends(_admin)):
    _enforce_http_rate(f"admin_ticket:{_uid(user)}")
    ticket = mint_ws_ticket(user, ttl_s=60)
    ops_origin = env_get("TRACK_WS_ORIGIN") or ""
    return {**ticket, "ws_origin": ops_origin}


@admin_tracking_router.get("/admin/tracking/live")
async def get_admin_live_tracking(
    request: Request,
    vendor_id: str | None = Query(default=None),
    zone_id: str | None = Query(default=None),
    status: str | None = Query(default=None),
    q: str | None = Query(default=None, max_length=80),
    conn=Depends(get_db_conn),
    user=Depends(_admin),
):
    _enforce_http_rate(f"admin_live:{_uid(user)}")
    return await TrackingService(conn).get_live_snapshot(
        vendor_id=vendor_id,
        zone_id=zone_id,
        status_filter=status,
        query=q,
        do_namespace=_do_namespace(request),
    )


@admin_tracking_router.get("/admin/config/tracking")
async def get_admin_tracking_config(conn=Depends(get_db_conn), user=Depends(_admin)):
    return {"config": await TrackingRepo(conn).get_tracking_config()}


@admin_tracking_router.patch("/admin/config/tracking")
async def patch_admin_tracking_config(
    payload: TrackingConfigPatchIn,
    request: Request,
    conn=Depends(get_db_conn),
    user=Depends(_admin),
):
    raw = payload.model_dump(exclude_unset=True)
    if "tracking_window_start_ist" in raw and "tracking_window_end_ist" in raw:
        if str(raw["tracking_window_start_ist"]) >= str(raw["tracking_window_end_ist"]):
            raise ConflictError("tracking_window_start_ist must be before tracking_window_end_ist.", {})
    updates: dict[str, str] = {}
    for k, v in raw.items():
        if isinstance(v, bool):
            updates[k] = "1" if v else "0"
        elif v is not None:
            updates[k] = str(v)
    updated = await TrackingRepo(conn).set_tracking_config(
        updates, updated_by=_uid(user), trace_id=get_trace_id(request)
    )
    invalidate_tracking_config_cache()
    return {"config": updated}


@admin_tracking_router.websocket("/admin/tracking/ws")
async def admin_tracking_ws(websocket: WebSocket, conn=Depends(get_db_conn)):
    ticket = websocket.query_params.get("ticket", "").strip()
    user = None
    if ticket:
        user = verify_ws_ticket(ticket, expected_role="admin")
    if user is None:
        auth = websocket.headers.get("authorization", "")
        _, _, bearer = auth.partition(" ")
        token = bearer.strip() or websocket.cookies.get("sh_session", "")
        user = await _auth_ws_bearer(conn, token, {"admin"})
    if user is None:
        await websocket.close(code=4401)
        return

    await websocket.accept()
    hub = local_shard_hub()
    hub.subscribe("admin", websocket)
    try:
        snapshot = await TrackingService(conn).get_live_snapshot()
        await websocket.send_text(json.dumps({"type": "snapshot", **snapshot}))
        while True:
            msg = await websocket.receive_text()
            if _is_ws_ping(msg):
                await websocket.send_text('{"type":"pong"}')
    except WebSocketDisconnect:
        pass
    finally:
        hub.unsubscribe("admin", websocket)


def _is_ws_ping(msg: str) -> bool:
    t = msg.strip()
    if t == "ping":
        return True
    if t.startswith("{"):
        try:
            return json.loads(t).get("type") == "ping"
        except Exception:
            return False
    return False


def _public_customer_tracking(snap: dict) -> dict:
    """ADR-359 G4: internal routing ids never leave the server to customers."""
    out = dict(snap)
    out.pop("vendor_id", None)
    out.pop("shard_id", None)
    return out


# -- Customer Order Tracking Routes (strictly owner-scoped) --------------------

@customer_tracking_router.get("/orders/{order_id}/tracking")
async def get_customer_order_tracking(
    order_id: str,
    request: Request,
    conn=Depends(get_db_conn),
    user=Depends(_customer),
):
    uid = _eid(user)
    _enforce_http_rate(f"cust_track:{uid}")
    snap = await TrackingService(conn).get_customer_order_tracking(
        uid, order_id, do_namespace=_do_namespace(request)
    )
    return _public_customer_tracking(snap)


@customer_tracking_router.post("/orders/{order_id}/tracking/ws-ticket")
async def issue_customer_order_ws_ticket(
    order_id: str,
    request: Request,
    conn=Depends(get_db_conn),
    user=Depends(_customer),
):
    uid = _eid(user)
    _enforce_http_rate(f"cust_ticket:{uid}")
    snap = await TrackingService(conn).get_customer_order_tracking(
        uid, order_id, do_namespace=_do_namespace(request)
    )
    ticket_user = {**user, "id": uid}
    ticket = mint_ws_ticket(ticket_user, ttl_s=60, vendor_id=snap.get("vendor_id"), order_id=order_id)
    return {**ticket, "ws_origin": env_get("TRACK_WS_ORIGIN") or "", "shard_id": snap["shard_id"]}


@customer_tracking_router.websocket("/orders/{order_id}/tracking/ws")
async def customer_order_tracking_ws(order_id: str, websocket: WebSocket, conn=Depends(get_db_conn)):
    ticket = websocket.query_params.get("ticket", "").strip()
    ticket_user = verify_ws_ticket(ticket, expected_role="user", expected_order_id=order_id) if ticket else None
    if ticket_user is not None:
        uid = str(ticket_user["uid"])
    else:
        auth = websocket.headers.get("authorization", "")
        _, _, bearer = auth.partition(" ")
        authed = await _auth_ws_bearer(conn, bearer.strip(), {"user"})
        if authed is None:
            await websocket.close(code=4401)
            return
        uid = str(authed["id"])

    try:
        snapshot = await TrackingService(conn).get_customer_order_tracking(uid, order_id)
    except Exception:
        await websocket.close(code=4404)
        return

    await websocket.accept()
    hub = local_shard_hub()
    tag = f"order:{order_id}"
    hub.subscribe(tag, websocket)
    try:
        await websocket.send_text(
            json.dumps({"type": "order_snapshot", **_public_customer_tracking(snapshot)})
        )
        while True:
            msg = await websocket.receive_text()
            if _is_ws_ping(msg):
                await websocket.send_text('{"type":"pong"}')
    except WebSocketDisconnect:
        pass
    finally:
        hub.unsubscribe(tag, websocket)


_cust_any = require_household_scope("head", "manager", "receiver", "pending_invite", active_only=False)


@customer_tracking_router.post("/customer/events/ws-ticket")
async def issue_customer_events_ws_ticket(user=Depends(_cust_any)):
    uid = _aid(user)
    eid = _eid(user)
    _enforce_http_rate(f"cust_ev_ticket:{uid}")
    ticket = mint_ws_ticket({"id": uid, "role": "user"}, ttl_s=60, entity_id=eid)
    return {**ticket, "ws_origin": env_get("TRACK_WS_ORIGIN") or "", "entity_user_id": eid}


@customer_tracking_router.websocket("/customer/events/ws")
async def customer_events_ws(websocket: WebSocket, conn=Depends(get_db_conn)):
    ticket = websocket.query_params.get("ticket", "").strip()
    t_user = verify_ws_ticket(ticket, expected_role="user") if ticket else None
    if t_user is not None:
        actor_uid = str(t_user["uid"])
        entity_uid = str(t_user.get("eid") or actor_uid)
    else:
        auth = websocket.headers.get("authorization", "")
        _, _, bearer = auth.partition(" ")
        authed = await _auth_ws_bearer(conn, bearer.strip(), {"user"})
        if authed is None:
            await websocket.close(code=4401)
            return
        actor_uid = str(authed["actor_user_id"])
        entity_uid = str(authed["entity_user_id"])

    await websocket.accept()
    hub = local_shard_hub()
    e_tag = f"entity:{entity_uid}"
    a_tag = f"actor:{actor_uid}"
    hub.subscribe(e_tag, websocket)
    hub.subscribe(a_tag, websocket)
    try:
        await websocket.send_text(json.dumps({"type": "connected", "entity_user_id": entity_uid}))
        while True:
            msg = await websocket.receive_text()
            if _is_ws_ping(msg):
                await websocket.send_text('{"type":"pong"}')
    except WebSocketDisconnect:
        pass
    finally:
        hub.unsubscribe(e_tag, websocket)
        hub.unsubscribe(a_tag, websocket)
