"""Durable per-user notifications feed helpers (WS-I1).

NEVER calls fcm.queue_or_log (which commits itself). Call ``record_notification``
inside an open caller transaction, or ``emit_notification`` post-commit
(best-effort, swallows errors so feed hiccups never break writes).
"""

from __future__ import annotations

import json
import logging
import uuid

from app.core.time_utils import utc_now_iso
from app.db import WRITE_LOCK

log = logging.getLogger(__name__)


async def record_notification(
    conn,
    *,
    user_id: str,
    event_type: str,
    entity_type: str | None = None,
    entity_id: str | None = None,
    payload: dict | None = None,
    created_at: str | None = None,
) -> str | None:
    """Insert a notification row using the caller's open transaction (no commit)."""
    uid = str(user_id or "").strip()
    if not uid:
        return None
    nid = uuid.uuid4().hex
    now = created_at or utc_now_iso()
    body = json.dumps(payload or {}, separators=(",", ":"))
    try:
        await conn.execute(
            "INSERT INTO notifications(id, user_id, type, entity_type, entity_id, payload_json, created_at)"
            " VALUES (?, ?, ?, ?, ?, ?, ?)",
            (nid, uid, str(event_type)[:64], entity_type, entity_id, body, now),
        )
        return nid
    except Exception:  # noqa: BLE001 — optional table on minimal pre-057 test DBs
        log.debug("record_notification skipped type=%s user=%s", event_type, uid, exc_info=True)
        return None


async def emit_notification(
    conn,
    *,
    user_id: str,
    event_type: str,
    entity_type: str | None = None,
    entity_id: str | None = None,
    payload: dict | None = None,
) -> str | None:
    """Best-effort post-commit notification write (owns its own lock/commit)."""
    try:
        with WRITE_LOCK:
            nid = await record_notification(
                conn,
                user_id=user_id,
                event_type=event_type,
                entity_type=entity_type,
                entity_id=entity_id,
                payload=payload,
            )
            if nid is not None:
                conn.commit()
            return nid
    except Exception:  # noqa: BLE001 — feed must never break primary write path
        log.exception("emit_notification failed type=%s user=%s", event_type, user_id)
        return None
