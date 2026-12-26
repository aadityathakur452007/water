"""Real-time DO NOTIFY signal emitter (Postgres LISTEN/NOTIFY equivalent for D1).

After a worker commits a D1 mutation, call ``emit_sync_signal(...)`` with a
tiny scope/id payload. Connected Vendor, Rider, Customer, and Admin WebSockets
receive ``{"type": "sync", "scope": ..., "id": ...}`` via Cloudflare WebSocket
Hibernation (0 idle CPU) and fetch fresh data on demand instead of tight
polling. Failures are swallowed so signals never break a committed write.
"""

from __future__ import annotations

import json
import os
from typing import Any

from app.core.worker_env import current_env, env_get
from app.services.tracking_service import local_shard_hub, shard_for_vendor


def _shard_stub(ns: Any, name: str):
    if hasattr(ns, "getByName"):
        return ns.getByName(name)
    return ns.get(ns.idFromName(name))


def _shard_count(env: Any | None) -> int:
    raw = env_get("TRACKING_SHARD_COUNT") or os.getenv("TRACKING_SHARD_COUNT") or "2"
    try:
        return max(1, min(16, int(raw)))
    except (TypeError, ValueError):
        return 2


async def _post_notify(ns: Any, shard_name: str, payload: dict[str, Any]) -> None:
    try:
        stub = _shard_stub(ns, shard_name)
        await stub.fetch(
            "https://track.internal/internal/notify",
            method="POST",
            headers={"content-type": "application/json"},
            body=json.dumps(payload),
        )
    except Exception:
        pass


async def _deliver_tags(
    env: Any | None,
    *,
    shard_tags: list[str],
    hub_tags: list[str],
    scope: str,
    resource_id: Any,
    vendor_id: str | None,
    pool_broadcast: bool,
    admin: bool,
    order_id: str | None,
) -> None:
    """Direct DO delivery (queue consumer path + no-queue fallback)."""
    target_env = env if env is not None else current_env()
    ns = getattr(target_env, "TRACKING_SHARD", None) if target_env is not None else None
    if ns is None:
        return
    sc = _shard_count(target_env)
    if shard_tags:
        base_payload = {"tags": shard_tags, "scope": scope, "id": resource_id}
        if vendor_id and not pool_broadcast and not admin:
            await _post_notify(ns, f"shard-{shard_for_vendor(vendor_id, sc)}", base_payload)
        else:
            for idx in range(sc):
                await _post_notify(ns, f"shard-{idx}", base_payload)
    if hub_tags:
        await _post_notify(
            ns,
            "signal-hub",
            {"tags": hub_tags, "scope": scope, "id": resource_id},
        )


async def deliver_sync_payload(env: Any | None, payload: dict[str, Any]) -> None:
    """Queue-consumer entry: deliver one queued sync-signal payload (ADR-327)."""
    if not isinstance(payload, dict):
        return
    await _deliver_tags(
        env,
        shard_tags=list(payload.get("shard_tags") or []),
        hub_tags=list(payload.get("hub_tags") or []),
        scope=str(payload.get("scope") or "orders"),
        resource_id=payload.get("id") or payload.get("resource_id"),
        vendor_id=payload.get("vendor_id"),
        pool_broadcast=bool(payload.get("pool_broadcast")),
        admin=bool(payload.get("admin")),
        order_id=payload.get("order_id"),
    )


async def emit_sync_signal(
    env: Any | None = None,
    *,
    vendor_id: str | None = None,
    rider_id: str | None = None,
    entity_user_id: str | None = None,
    actor_user_id: str | None = None,
    order_id: str | None = None,
    admin: bool = False,
    pool_broadcast: bool = False,
    scope: str = "orders",
    resource_id: str | None = None,
) -> None:
    """Broadcast a lightweight invalidation signal to subscribed DO/local sockets."""
    shard_tags: list[str] = []
    if vendor_id:
        shard_tags.append(f"vendor:{vendor_id}")
    if rider_id:
        shard_tags.append(f"rider:{rider_id}")
    if order_id:
        shard_tags.append(f"order:{order_id}")
    if admin or pool_broadcast:
        shard_tags.append("admin")

    hub_tags: list[str] = []
    if entity_user_id:
        hub_tags.append(f"entity:{entity_user_id}")
    if actor_user_id:
        hub_tags.append(f"actor:{actor_user_id}")

    all_tags = shard_tags + hub_tags
    if not all_tags:
        return

    try:
        await local_shard_hub().broadcast_sync(
            all_tags,
            scope=scope,
            resource_id=resource_id or order_id,
        )
    except Exception:
        pass

    target_env = env if env is not None else current_env()
    payload: dict[str, Any] = {
        "shard_tags": shard_tags,
        "hub_tags": hub_tags,
        "scope": scope,
        "id": resource_id or order_id,
        "vendor_id": vendor_id,
        "admin": admin,
        "pool_broadcast": pool_broadcast,
        "order_id": order_id,
    }
    queue = getattr(target_env, "NOTIFY_QUEUE", None) if target_env is not None else None
    if queue is not None:
        try:
            await queue.send(payload)
            return
        except Exception:
            pass
    await _deliver_tags(
        target_env,
        shard_tags=shard_tags,
        hub_tags=hub_tags,
        scope=scope,
        resource_id=resource_id or order_id,
        vendor_id=vendor_id,
        pool_broadcast=pool_broadcast,
        admin=admin,
        order_id=order_id,
    )
