"""Edge WebSocket upgrade bridge for Cloudflare Python Workers -> TrackingShardDO.

Intercepts WebSocket Upgrade requests inside WorkerEntrypoint.fetch() before
ASGI (since ASGI does not carry Cloudflare's 101 WebSocketPair response from
a Durable Object stub). Authenticates via D1 session or signed Admin WS ticket,
checks role/eligibility, and forwards directly to the consistent-hashed
TrackingShardDO instance.
"""

from __future__ import annotations

import hashlib
from urllib.parse import parse_qs, urlparse

from app.core.time_utils import is_expired
from app.db_d1 import D1Conn
from app.repositories.session_repo import SessionRepo
from app.services.tracking_service import (
    TrackingNotEligibleError,
    TrackingService,
    load_tracking_config,
    shard_for_vendor,
    verify_ws_ticket,
)


def _bearer_header(request) -> str:
    auth = request.headers.get("Authorization") or request.headers.get("authorization") or ""
    scheme, _, token = auth.partition(" ")
    if scheme.lower() == "bearer" and token.strip():
        return token.strip()
    return ""


async def _auth_d1_user(conn: D1Conn, token: str, allowed_roles: set[str]) -> dict | None:
    if not token:
        return None
    su = await SessionRepo(conn).find_session_user_by_access_hash(
        hashlib.sha256(token.encode()).hexdigest()
    )
    if su is None or su.get("revoked_at") is not None or is_expired(su.get("expires_at", "")):
        return None
    if su.get("role") not in allowed_roles or bool(su.get("suspended")) or bool(su.get("head_suspended")):
        return None
    actor_uid = str(su["user_id"])
    entity_uid = actor_uid
    hh_role = "head" if su.get("role") == "user" else ""
    if su.get("role") == "user" and su.get("member_role") in ("manager", "receiver") and su.get("member_head_user_id"):
        entity_uid = str(su["member_head_user_id"])
        hh_role = str(su["member_role"])
    elif su.get("role") == "user" and su.get("pending_invite_id"):
        hh_role = "pending_invite"
    return {
        "id": entity_uid,
        "actor_user_id": actor_uid,
        "entity_user_id": entity_uid,
        "household_role": hh_role,
        "role": su["role"],
        "name": su.get("name"),
        "phone": su.get("phone"),
    }


def _shard_stub(ns, shard_id: int):
    name = f"shard-{shard_id}"
    if hasattr(ns, "getByName"):
        return ns.getByName(name)
    return ns.get(ns.idFromName(name))


async def maybe_handle_ws_upgrade(request, env, *, surface: str):
    """Return a DO WebSocket Response if request is a tracked WS upgrade, else None."""
    upgrade = (request.headers.get("Upgrade") or request.headers.get("upgrade") or "").lower()
    if upgrade != "websocket":
        return None

    parsed = urlparse(str(request.url))
    path = parsed.path
    qs = parse_qs(parsed.query)
    ns = getattr(env, "TRACKING_SHARD", None)
    db = getattr(env, "DB", None)
    if ns is None or db is None:
        return None

    from workers import Response

    conn = D1Conn(db)
    cfg = await load_tracking_config(conn)
    shard_count = max(1, int(cfg.get("tracking_shard_count", "2") or 2))
    min_interval = int(cfg.get("tracking_min_ping_interval_s", "5") or 5)
    flush_s = int(cfg.get("tracking_d1_flush_s", "30") or 30)

    if path == "/v1/rider/tracking/ws" and surface in ("all", "ops", "rider", "track"):
        ticket = (qs.get("ticket") or [""])[0].strip()
        ticket_user = verify_ws_ticket(ticket, expected_role="rider") if ticket else None
        if ticket_user is not None:
            uid = str(ticket_user["uid"])
        else:
            token = _bearer_header(request)
            user = await _auth_d1_user(conn, token, {"rider"})
            if user is None:
                return Response("Unauthorized", status=401)
            uid = str(user["id"])
        try:
            policy = await TrackingService(conn).evaluate_rider_eligibility(uid, require_armed=False)
        except TrackingNotEligibleError as exc:
            return Response(exc.message, status=403)
        if not policy["eligible"]:
            return Response(f"Tracking inactive: {policy['reason']}", status=403)
        stub = _shard_stub(ns, int(policy["shard_id"]))
        order_ids_csv = ",".join(str(x) for x in (policy.get("active_order_ids") or []))
        target = (
            f"https://track.internal/internal/ws"
            f"?role=rider&user_id={uid}&vendor_id={policy['vendor_id']}"
            f"&min_interval_s={min_interval}&flush_s={flush_s}&order_ids={order_ids_csv}"
        )
        return await stub.fetch(target, request)

    if path == "/v1/vendor/tracking/ws" and surface in ("all", "ops", "vendor", "track"):
        ticket = (qs.get("ticket") or [""])[0].strip()
        ticket_user = verify_ws_ticket(ticket, expected_role="vendor") if ticket else None
        if ticket_user is not None:
            vid = str(ticket_user["uid"])
        else:
            token = _bearer_header(request)
            user = await _auth_d1_user(conn, token, {"vendor"})
            if user is None:
                return Response("Unauthorized", status=401)
            vid = str(user["id"])
        shard_id = shard_for_vendor(vid, shard_count)
        stub = _shard_stub(ns, shard_id)
        target = f"https://track.internal/internal/ws?role=vendor&user_id={vid}&vendor_id={vid}"
        return await stub.fetch(target, request)

    if path == "/v1/admin/tracking/ws" and surface in ("all", "admin", "track"):
        ticket = (qs.get("ticket") or [""])[0].strip()
        user = verify_ws_ticket(ticket, expected_role="admin", burn=False) if ticket else None
        if user is not None:
            uid = str(user["uid"])
        else:
            token = _bearer_header(request)
            authed = await _auth_d1_user(conn, token, {"admin"})
            if authed is None:
                return Response("Unauthorized", status=401)
            uid = str(authed["id"])
        try:
            shard_id = max(0, min(shard_count - 1, int((qs.get("shard") or ["0"])[0] or 0)))
        except ValueError:
            shard_id = 0
        stub = _shard_stub(ns, shard_id)
        target = f"https://track.internal/internal/ws?role=admin&user_id={uid}"
        return await stub.fetch(target, request)

    if path.startswith("/v1/orders/") and path.endswith("/tracking/ws") and surface in ("all", "customer", "track"):
        parts = [p for p in path.split("/") if p]
        order_id = parts[2] if len(parts) == 5 else ""
        if not order_id:
            return Response("Bad order path", status=400)
        ticket = (qs.get("ticket") or [""])[0].strip()
        t_user = verify_ws_ticket(ticket, expected_role="user", expected_order_id=order_id) if ticket else None
        if t_user is not None:
            uid = str(t_user["uid"])
        else:
            token = _bearer_header(request)
            authed = await _auth_d1_user(conn, token, {"user"})
            if authed is None:
                return Response("Unauthorized", status=401)
            uid = str(authed["id"])
        try:
            ws_ctx = await TrackingService(conn).get_customer_order_ws_context(uid, order_id)
        except Exception:
            return Response("Order not found", status=404)
        stub = _shard_stub(ns, int(ws_ctx["shard_id"]))
        target = (
            f"https://track.internal/internal/ws"
            f"?role=user&user_id={uid}&order_id={order_id}"
            f"&rider_id={ws_ctx['rider_id']}"
            f"&stale_s={ws_ctx['stale_after_s']}&offline_s={ws_ctx['offline_after_s']}"
        )
        return await stub.fetch(target, request)

    if path == "/v1/customer/events/ws" and surface in ("all", "customer", "track"):
        ticket = (qs.get("ticket") or [""])[0].strip()
        t_user = verify_ws_ticket(ticket, expected_role="user") if ticket else None
        if t_user is not None:
            actor_uid = str(t_user["uid"])
            entity_uid = str(t_user.get("eid") or actor_uid)
        else:
            token = _bearer_header(request)
            authed = await _auth_d1_user(conn, token, {"user"})
            if authed is None:
                return Response("Unauthorized", status=401)
            actor_uid = str(authed["actor_user_id"])
            entity_uid = str(authed["entity_user_id"])
        stub = ns.getByName("signal-hub") if hasattr(ns, "getByName") else ns.get(ns.idFromName("signal-hub"))
        target = f"https://track.internal/internal/ws?role=user&user_id={actor_uid}&entity_id={entity_uid}"
        return await stub.fetch(target, request)

    return None
