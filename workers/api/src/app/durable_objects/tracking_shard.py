"""Cloudflare Python Durable Object: sharded live rider tracking with SQLite & WS Hibernation."""

from __future__ import annotations

import json
import time
from typing import Any
from urllib.parse import parse_qs, urlparse

from app.core.time_utils import utc_now_iso
from app.db_d1 import D1Conn
from app.repositories.tracking_repo import TrackingRepo
from app.services.tracking_service import (
    MAX_RATE_STRIKES,
    MAX_WS_FRAME_BYTES,
    LocationPingIn,
    RateLimitExceededError,
    compute_freshness,
    validate_location_event,
)

try:
    from js import WebSocketPair
    from workers import DurableObject, Response
except Exception:  # pragma: no cover - local unit-test fallback without workerd
    WebSocketPair = None  # type: ignore[assignment]

    class DurableObject:  # type: ignore[no-redef]
        def __init__(self, ctx, env):
            self.ctx = ctx
            self.env = env

    class Response:  # type: ignore[no-redef]
        def __init__(self, body=None, status=200, headers=None, webSocket=None):
            self.body = body
            self.status = status
            self.headers = headers or {}
            self.webSocket = webSocket


_DEFAULT_FLUSH_MS = 30_000


def _parse_order_ids_json(raw: Any) -> list[str]:
    if isinstance(raw, list):
        return [str(x) for x in raw if x]
    if isinstance(raw, str) and raw.strip():
        try:
            decoded = json.loads(raw)
            if isinstance(decoded, list):
                return [str(x) for x in decoded if x]
        except Exception:
            pass
    return []


def _json_response(payload: dict[str, Any], status: int = 200) -> Response:
    return Response(
        json.dumps(payload),
        status=status,
        headers={"content-type": "application/json"},
    )


class TrackingShardDO(DurableObject):
    """Sharded Durable Object coordinating live rider WebSockets & D1 checkpoints."""

    def __init__(self, ctx, env):
        super().__init__(ctx, env)
        self._mem: dict[str, dict[str, Any]] = {}
        self._dirty: set[str] = set()
        self._last_ping_ms: dict[str, float] = {}
        self._last_notify_ms: dict[str, float] = {}
        self._flush_ms: int = _DEFAULT_FLUSH_MS
        self._send_fails: dict[int, int] = {}
        self._init_storage()

    def _init_storage(self) -> None:
        sql = getattr(getattr(self.ctx, "storage", None), "sql", None)
        if sql is None:
            return
        sql.exec(
            "CREATE TABLE IF NOT EXISTS rider_live_state ("
            " rider_id TEXT PRIMARY KEY,"
            " vendor_id TEXT NOT NULL,"
            " active_order_id TEXT,"
            " active_stop_id TEXT,"
            " lat REAL NOT NULL,"
            " lng REAL NOT NULL,"
            " accuracy_m REAL NOT NULL DEFAULT 0,"
            " heading_deg REAL NOT NULL DEFAULT 0,"
            " speed_mps REAL NOT NULL DEFAULT 0,"
            " tracking_state TEXT NOT NULL DEFAULT 'transmitting',"
            " connectivity TEXT NOT NULL DEFAULT 'online',"
            " is_mock INTEGER NOT NULL DEFAULT 0,"
            " battery_pct INTEGER,"
            " last_seq INTEGER NOT NULL DEFAULT 0,"
            " session_id TEXT,"
            " active_order_ids_json TEXT,"
            " trail_json TEXT,"
            " device_ts TEXT NOT NULL,"
            " server_ts TEXT NOT NULL,"
            " dirty INTEGER NOT NULL DEFAULT 0"
            ")"
        )
        for alter in (
            "ALTER TABLE rider_live_state ADD COLUMN session_id TEXT",
            "ALTER TABLE rider_live_state ADD COLUMN active_order_ids_json TEXT",
            "ALTER TABLE rider_live_state ADD COLUMN trail_json TEXT",
        ):
            try:
                sql.exec(alter)
            except Exception:
                pass
        sql.exec(
            "CREATE INDEX IF NOT EXISTS idx_do_live_vendor ON rider_live_state (vendor_id, server_ts)"
        )
        try:
            rows = sql.exec("SELECT * FROM rider_live_state").toArray()
            for r in rows:
                item = dict(r) if isinstance(r, dict) else {
                    k: getattr(r, k, None) for k in (
                        "rider_id", "vendor_id", "active_order_id", "active_stop_id",
                        "lat", "lng", "accuracy_m", "heading_deg", "speed_mps",
                        "tracking_state", "connectivity", "is_mock", "battery_pct",
                        "last_seq", "session_id", "active_order_ids_json", "trail_json",
                        "device_ts", "server_ts", "dirty",
                    )
                }
                item["active_order_ids"] = _parse_order_ids_json(
                    item.get("active_order_ids_json")
                )
                try:
                    raw_trail = item.get("trail_json")
                    parsed_trail = json.loads(raw_trail) if isinstance(raw_trail, str) and raw_trail else []
                    item["trail"] = parsed_trail if isinstance(parsed_trail, list) else []
                except Exception:
                    item["trail"] = []
                if item.get("active_order_id") and item["active_order_id"] not in item["active_order_ids"]:
                    item["active_order_ids"].append(item["active_order_id"])
                rid = str(item["rider_id"])
                self._mem[rid] = item
                if int(item.get("dirty") or 0) == 1:
                    self._dirty.add(rid)
        except Exception:
            pass

    def _persist_state(self, event: dict[str, Any], *, dirty: bool = True) -> None:
        # Persist first, memory second (durable-objects rule): if the SQL
        # write throws, in-memory state must not run ahead of storage.
        rid = str(event["rider_id"])
        sql = getattr(getattr(self.ctx, "storage", None), "sql", None)
        if sql is None:
            self._mem[rid] = dict(event)
            if dirty:
                self._dirty.add(rid)
            return
        order_ids = list(
            dict.fromkeys(
                [
                    *[str(x) for x in (event.get("active_order_ids") or []) if x],
                    *([str(event["active_order_id"])] if event.get("active_order_id") else []),
                ]
            )
        )
        trail_list = event.get("trail") if isinstance(event.get("trail"), list) else []
        sql.exec(
            "INSERT INTO rider_live_state("
            " rider_id, vendor_id, active_order_id, active_stop_id, lat, lng,"
            " accuracy_m, heading_deg, speed_mps, tracking_state, connectivity,"
            " is_mock, battery_pct, last_seq, session_id, active_order_ids_json, trail_json,"
            " device_ts, server_ts, dirty"
            ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
            " ON CONFLICT(rider_id) DO UPDATE SET"
            " vendor_id = excluded.vendor_id,"
            " active_order_id = excluded.active_order_id,"
            " active_stop_id = excluded.active_stop_id,"
            " lat = excluded.lat,"
            " lng = excluded.lng,"
            " accuracy_m = excluded.accuracy_m,"
            " heading_deg = excluded.heading_deg,"
            " speed_mps = excluded.speed_mps,"
            " tracking_state = excluded.tracking_state,"
            " connectivity = excluded.connectivity,"
            " is_mock = excluded.is_mock,"
            " battery_pct = excluded.battery_pct,"
            " last_seq = excluded.last_seq,"
            " session_id = excluded.session_id,"
            " active_order_ids_json = excluded.active_order_ids_json,"
            " trail_json = excluded.trail_json,"
            " device_ts = excluded.device_ts,"
            " server_ts = excluded.server_ts,"
            " dirty = excluded.dirty",
            rid,
            str(event["vendor_id"]),
            event.get("active_order_id"),
            event.get("active_stop_id"),
            float(event["lat"]),
            float(event["lng"]),
            float(event.get("accuracy_m") or 0.0),
            float(event.get("heading_deg") or 0.0),
            float(event.get("speed_mps") or 0.0),
            str(event.get("tracking_state") or "transmitting"),
            str(event.get("connectivity") or "online"),
            1 if event.get("is_mock") else 0,
            int(event["battery_pct"]) if event.get("battery_pct") is not None else None,
            int(event.get("last_seq") or event.get("seq") or 0),
            event.get("session_id"),
            json.dumps(order_ids),
            json.dumps(trail_list[-120:]),
            str(event.get("device_ts") or utc_now_iso()),
            str(event.get("server_ts") or utc_now_iso()),
            1 if dirty else 0,
        )
        self._mem[rid] = dict(event)
        if dirty:
            self._dirty.add(rid)

    async def _ensure_alarm(self, flush_ms: int = _DEFAULT_FLUSH_MS) -> None:
        storage = getattr(self.ctx, "storage", None)
        if storage is None:
            return
        try:
            existing = await storage.getAlarm()
            if existing is None:
                await storage.setAlarm(int(time.time() * 1000) + max(30_000, flush_ms))
        except Exception:
            pass

    def _broadcast(
        self,
        vendor_id: str,
        payload: dict[str, Any],
        *,
        order_id: str | None = None,
        order_ids: list[str] | None = None,
    ) -> None:
        raw = json.dumps(payload)
        sent: set[int] = set()
        for tag in ("admin", f"vendor:{vendor_id}"):
            try:
                sockets = self.ctx.getWebSockets(tag)
            except Exception:
                sockets = []
            for ws in sockets:
                oid = id(ws)
                if oid in sent:
                    continue
                sent.add(oid)
                try:
                    ws.send(raw)
                    self._send_fails.pop(oid, None)
                except Exception:
                    fails = self._send_fails.get(oid, 0) + 1
                    self._send_fails[oid] = fails
                    if fails >= 5:
                        try:
                            ws.close(1008, "Slow consumer")
                        except Exception:
                            pass
        all_orders = list(dict.fromkeys([*(order_ids or []), *([order_id] if order_id else [])]))
        rider_obj = payload.get("rider") if isinstance(payload.get("rider"), dict) else {}
        is_stopped = payload.get("type") in ("rider_stopped", "rider_paused")
        for target_oid in all_orders:
            try:
                order_sockets = self.ctx.getWebSockets(f"order:{target_oid}")
            except Exception:
                order_sockets = []
            if not order_sockets:
                continue
            order_msg = json.dumps(
                payload
                if payload.get("type") == "order_state"
                else {
                    "type": "order_location",
                    "order_id": target_oid,
                    "rider_assigned": True,
                    "freshness": "stopped" if is_stopped else "live",
                    "age_seconds": 0,
                    "server_ts": rider_obj.get("server_ts") or utc_now_iso(),
                    "tracking_active": not is_stopped,
                    "lat": rider_obj.get("lat"),
                    "lng": rider_obj.get("lng"),
                    "trail": rider_obj.get("trail") or [],
                    "heading_deg": rider_obj.get("heading_deg"),
                    "speed_mps": rider_obj.get("speed_mps"),
                    "accuracy_m": rider_obj.get("accuracy_m"),
                    "is_mock": bool(rider_obj.get("is_mock")),
                }
            )
            for ws in order_sockets:
                try:
                    ws.send(order_msg)
                except Exception:
                    pass

    async def _process_ping(
        self,
        *,
        rider_id: str,
        vendor_id: str,
        ping_dict: dict[str, Any],
        min_interval_s: int,
        fallback_order_ids: list[str] | None = None,
    ) -> dict[str, Any]:
        now_ms = time.time() * 1000.0
        prev_ms = self._last_ping_ms.get(rider_id)
        if prev_ms is not None and (now_ms - prev_ms) < max(1, min_interval_s) * 1000.0:
            raise RateLimitExceededError(
                f"Updates faster than {min_interval_s}s are throttled.",
                {"retry_after_s": max(1, int(min_interval_s - (now_ms - prev_ms) / 1000.0))},
            )
        ping = LocationPingIn.model_validate(ping_dict)
        prev = self._mem.get(rider_id)
        normalized, status = validate_location_event(
            ping,
            rider_id=rider_id,
            vendor_id=vendor_id,
            last_state=prev,
        )
        if status == "accepted":
            merged_orders = list(
                dict.fromkeys([
                    *(normalized.get("active_order_ids") or []),
                    *(fallback_order_ids or []),
                    *((prev or {}).get("active_order_ids") or []),
                    *([normalized["active_order_id"]] if normalized.get("active_order_id") else []),
                ])
            )[:50]
            if fallback_order_ids:
                # ADR-359 G1: when the edge supplied the server policy list,
                # fan-out may contain only those orders.
                _allowed = set(fallback_order_ids)
                merged_orders = [oid for oid in merged_orders if oid in _allowed]
            normalized["active_order_ids"] = merged_orders
            if not normalized.get("active_order_id") and merged_orders:
                normalized["active_order_id"] = merged_orders[0]
            self._last_ping_ms[rider_id] = now_ms
            self._persist_state(normalized, dirty=True)
            await self._ensure_alarm(self._flush_ms)
            self._broadcast(
                vendor_id,
                {"type": "rider_location", "rider": normalized},
                order_id=normalized.get("active_order_id"),
                order_ids=merged_orders,
            )
        return {"status": status, "event": normalized}

    async def fetch(self, request) -> Response:
        parsed = urlparse(str(request.url))
        path = parsed.path
        qs = parse_qs(parsed.query)

        if path == "/internal/ws":
            if WebSocketPair is None:
                return _json_response({"error": "WebSockets unavailable"}, status=501)
            role = (qs.get("role") or [""])[0]
            user_id = (qs.get("user_id") or [""])[0]
            vendor_id = (qs.get("vendor_id") or [""])[0]
            order_id = (qs.get("order_id") or [""])[0]
            entity_id = (qs.get("entity_id") or [""])[0]
            qs_rider_id = (qs.get("rider_id") or [""])[0]
            qs_order_ids = [x for x in (qs.get("order_ids") or [""])[0].split(",") if x][:50]
            stale_s = int((qs.get("stale_s") or ["120"])[0] or 120)
            offline_s = int((qs.get("offline_s") or ["300"])[0] or 300)
            min_interval_s = int((qs.get("min_interval_s") or ["5"])[0] or 5)
            if role not in ("admin", "vendor", "rider", "user") or not user_id:
                return _json_response({"error": "Invalid WS context"}, status=403)
            if role in ("vendor", "rider") and not vendor_id:
                return _json_response({"error": "Vendor context missing"}, status=403)
            if role == "user" and not order_id and not entity_id:
                return _json_response({"error": "Order or entity context missing"}, status=403)

            pair = WebSocketPair.new()
            client, server = pair[0], pair[1]
            if role == "admin":
                tags = ["admin"]
            elif role == "vendor":
                tags = [f"vendor:{vendor_id}"]
            elif role == "user":
                tags = ([f"order:{order_id}"] if order_id else []) + (
                    [f"entity:{entity_id}", f"actor:{user_id}"] if entity_id else []
                )
            else:
                tags = [f"rider:{user_id}", f"vendor:{vendor_id}"]
            self.ctx.acceptWebSocket(server, tags)
            server.serializeAttachment(
                json.dumps({
                    "role": role,
                    "user_id": user_id,
                    "vendor_id": vendor_id,
                    "active_order_ids": qs_order_ids,
                    "min_interval_s": min_interval_s,
                    "strikes": 0,
                })
            )
            try:
                flush_s = int((qs.get("flush_s") or ["30"])[0] or 30)
                self._flush_ms = max(30_000, flush_s * 1000)
            except ValueError:
                pass
            if role in ("admin", "vendor"):
                # ADR-359 G3: fail closed — a vendor attach without a vendor_id
                # receives nothing, never every rider.
                riders = [
                    dict(v) for v in self._mem.values()
                    if role == "admin" or (vendor_id and v.get("vendor_id") == vendor_id)
                ]
                try:
                    server.send(json.dumps({"type": "snapshot", "riders": riders}))
                except Exception:
                    pass
            elif role == "user" and order_id:
                rider = (self._mem.get(qs_rider_id) if qs_rider_id else None) or next(
                    (
                        v for v in self._mem.values()
                        if v.get("active_order_id") == order_id
                        or order_id in (v.get("active_order_ids") or [])
                    ),
                    None,
                )
                # ADR-359 G2: viewer attach is read-only. Fan-out membership is
                # built at rider ingest from server policy, never mutated here.
                try:
                    if rider is not None:
                        freshness, age_s = compute_freshness(
                            rider.get("server_ts"),
                            rider.get("tracking_state"),
                            stale_after_s=stale_s,
                            offline_after_s=offline_s,
                        )
                        has_coords = rider.get("lat") is not None and rider.get("lng") is not None and not (
                            float(rider.get("lat") or 0.0) == 0.0 and float(rider.get("lng") or 0.0) == 0.0
                        )
                        server.send(json.dumps({
                            "type": "order_snapshot",
                            "order_id": order_id,
                            "rider_assigned": True,
                            "freshness": freshness if has_coords else "idle",
                            "age_seconds": age_s if has_coords else None,
                            "server_ts": rider.get("server_ts") or utc_now_iso(),
                            "tracking_active": freshness == "live" and has_coords,
                            "lat": rider.get("lat") if has_coords else None,
                            "lng": rider.get("lng") if has_coords else None,
                            "trail": (rider.get("trail") or []) if has_coords else [],
                            "heading_deg": rider.get("heading_deg") if has_coords else None,
                            "speed_mps": rider.get("speed_mps") if has_coords else None,
                            "accuracy_m": rider.get("accuracy_m") if has_coords else None,
                            "is_mock": bool(rider.get("is_mock")),
                        }))
                    else:
                        server.send(json.dumps({
                            "type": "order_snapshot",
                            "order_id": order_id,
                            "rider_assigned": False,
                            "freshness": "idle",
                            "age_seconds": None,
                            "server_ts": utc_now_iso(),
                            "tracking_active": False,
                        }))
                except Exception:
                    pass
            return Response(None, status=101, webSocket=client)

        if path == "/internal/rider":
            rider_id = (qs.get("rider_id") or [None])[0]
            item = self._mem.get(rider_id) if rider_id else None
            return _json_response({"rider": dict(item) if item else None})

        if path == "/internal/snapshot":
            vendor_id = (qs.get("vendor_id") or [None])[0]
            riders = [
                dict(v)
                for v in self._mem.values()
                if not vendor_id or v.get("vendor_id") == vendor_id
            ]
            return _json_response({"riders": riders})

        if path == "/internal/ingest":
            body = json.loads(await request.text())
            try:
                self._flush_ms = max(30_000, int(body.get("flush_s") or 30) * 1000)
            except (TypeError, ValueError):
                pass
            try:
                res = await self._process_ping(
                    rider_id=str(body["rider_id"]),
                    vendor_id=str(body["vendor_id"]),
                    ping_dict=dict(body["ping"]),
                    min_interval_s=int(body.get("min_interval_s") or 5),
                )
                return _json_response(res, status=200)
            except RateLimitExceededError as exc:
                return _json_response({"code": exc.code, "message": exc.message, **exc.details}, status=429)
            except Exception as exc:
                return _json_response({"code": "VALIDATION", "message": str(exc)}, status=422)

        if path == "/internal/rider-event":
            body = json.loads(await request.text())
            rid = str(body.get("rider_id") or "")
            vid = str(body.get("vendor_id") or "")
            ev_type = str(body.get("type") or "rider_stopped")
            order_ids: list[str] = []
            if rid and rid in self._mem and ev_type in ("rider_stopped", "rider_paused"):
                existing = self._mem[rid]
                order_ids = list(existing.get("active_order_ids") or [])
                if existing.get("active_order_id") and existing["active_order_id"] not in order_ids:
                    order_ids.append(existing["active_order_id"])
                cur = {
                    **existing,
                    "tracking_state": "ended" if ev_type == "rider_stopped" else "paused",
                    "server_ts": utc_now_iso(),
                }
                self._persist_state(cur, dirty=True)
                await self._ensure_alarm(self._flush_ms)
            if vid:
                self._broadcast(
                    vid,
                    {"type": ev_type, "rider_id": rid, "vendor_id": vid},
                    order_ids=order_ids,
                )
            return _json_response({"ok": True})

        if path == "/internal/order-event":
            body = json.loads(await request.text())
            oid = str(body.get("order_id") or "")
            vid = str(body.get("vendor_id") or "")
            new_state = str(body.get("state") or "")
            if oid and new_state in ("delivered", "cancelled", "failed", "rejected"):
                for rider in self._mem.values():
                    orders = list(rider.get("active_order_ids") or [])
                    if oid in orders:
                        rider["active_order_ids"] = [x for x in orders if x != oid]
                        if rider.get("active_order_id") == oid:
                            rider["active_order_id"] = rider["active_order_ids"][0] if rider["active_order_ids"] else None
            if oid:
                self._broadcast(
                    vid or "__none__",
                    {
                        "type": "order_state",
                        "order_id": oid,
                        "state": new_state,
                        "server_ts": utc_now_iso(),
                    },
                    order_id=oid,
                )
            return _json_response({"ok": True})

        if path == "/internal/notify":
            body = json.loads(await request.text())
            raw_tags = body.get("tags") or []
            tags = [str(t) for t in raw_tags if t]
            scope = str(body.get("scope") or "orders")
            res_id = body.get("id")
            if tags:
                now_ms = time.time() * 1000.0
                active_tags: list[str] = []
                for t in tags:
                    k = f"{t}:{scope}:{res_id or ''}"
                    if now_ms - self._last_notify_ms.get(k, 0.0) >= 250.0:
                        self._last_notify_ms[k] = now_ms
                        active_tags.append(t)
                if len(self._last_notify_ms) > 2048:
                    self._last_notify_ms.clear()
                if active_tags:
                    msg = json.dumps({
                        "type": "sync",
                        "scope": scope,
                        "id": res_id,
                        "server_ts": utc_now_iso(),
                    })
                    sent_ws: set[int] = set()
                    for tag in active_tags:
                        try:
                            sockets = self.ctx.getWebSockets(tag)
                        except Exception:
                            sockets = []
                        for ws in sockets:
                            oid_ws = id(ws)
                            if oid_ws in sent_ws:
                                continue
                            sent_ws.add(oid_ws)
                            try:
                                ws.send(msg)
                            except Exception:
                                pass
            return _json_response({"ok": True})

        return _json_response({"error": "Not found"}, status=404)

    async def webSocketMessage(self, ws, message) -> None:
        raw_att = ws.deserializeAttachment()
        att = json.loads(raw_att) if isinstance(raw_att, str) and raw_att else {}
        role = att.get("role")
        raw_str = message if isinstance(message, str) else str(message)
        if role != "rider":
            # Admin, vendor & customer sockets are read-only subscribers (accept text or JSON ping)
            trimmed = raw_str.strip()
            if trimmed == "ping":
                ws.send('{"type":"pong"}')
                return
            try:
                if trimmed.startswith("{") and json.loads(trimmed).get("type") == "ping":
                    ws.send('{"type":"pong"}')
            except Exception:
                pass
            return

        if len(raw_str.encode("utf-8")) > MAX_WS_FRAME_BYTES:
            ws.close(1009, "Frame too large")
            return

        if raw_str.strip() == "ping":
            ws.send('{"type":"pong"}')
            return

        try:
            payload = json.loads(raw_str)
            if payload.get("type") == "ping":
                ws.send('{"type":"pong"}')
                return
            res = await self._process_ping(
                rider_id=str(att["user_id"]),
                vendor_id=str(att["vendor_id"]),
                ping_dict=payload,
                min_interval_s=int(att.get("min_interval_s") or 5),
                fallback_order_ids=list(att.get("active_order_ids") or []),
            )
            ws.send(json.dumps({
                "type": "ack",
                "status": res["status"],
                "seq": res["event"].get("last_seq"),
                "server_ts": res["event"].get("server_ts"),
            }))
        except RateLimitExceededError as exc:
            strikes = int(att.get("strikes") or 0) + 1
            att["strikes"] = strikes
            ws.serializeAttachment(json.dumps(att))
            ws.send(json.dumps({"type": "error", "code": exc.code, "message": exc.message}))
            if strikes >= MAX_RATE_STRIKES:
                ws.close(4029, "Rate limit exceeded")
        except Exception as exc:
            ws.send(json.dumps({"type": "error", "code": "INVALID_FRAME", "message": str(exc)[:160]}))

    async def webSocketClose(self, ws, code, reason, wasClean) -> None:
        try:
            ws.close(code, reason)
        except Exception:
            pass

    async def webSocketError(self, ws, error) -> None:
        try:
            ws.close(1011, "Socket error")
        except Exception:
            pass

    async def alarm(self) -> None:
        """Flush dirty rider coordinates to D1 in one batched statement."""
        if not self._dirty:
            return
        db = getattr(self.env, "DB", None)
        dirty_ids = list(self._dirty)
        events = [self._mem[rid] for rid in dirty_ids if rid in self._mem]
        if db is not None and events:
            try:
                await TrackingRepo(D1Conn(db)).batch_upsert_live_status(events)
                for rid in dirty_ids:
                    self._dirty.discard(rid)
                    if rid in self._mem:
                        self._persist_state(self._mem[rid], dirty=False)
            except Exception:
                # Retry on next alarm window if D1 had a transient failure
                await self._ensure_alarm(60_000)
