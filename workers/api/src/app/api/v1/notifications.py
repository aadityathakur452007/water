"""Notifications feed & public allowlisted /v1/app-config endpoints (WS-I1)."""

from __future__ import annotations

import json

from fastapi import APIRouter, Depends, Query, Request
from pydantic import BaseModel, Field

from app.api.auth_deps import get_current_user
from app.api.caching import cached
from app.api.deps import get_db_conn
from app.core.time_utils import utc_now_iso
from app.db import WRITE_LOCK

router = APIRouter(tags=["platform"])

# Strict allowlist for GET /v1/app-config (REQ-A13). Raw config table is never exposed.
_APP_CONFIG_DEFAULTS: dict[str, str] = {
    "deposit_per_jar_paise": "0",
    "cap_charge_paise": "300",
    "damage_charge_per_jar_paise": "65000",
    "support_phone_user": "",
    "support_whatsapp_user": "",
    "support_hours_user": "7 AM – 9 PM",
    "support_phone_vendor": "",
    "support_whatsapp_vendor": "",
    "support_hours_vendor": "7 AM – 9 PM",
    "support_phone_rider": "",
    "support_whatsapp_rider": "",
    "support_hours_rider": "7 AM – 9 PM",
    "min_version_soft_user": "1.0.0",
    "min_version_hard_user": "1.0.0",
    "min_version_soft_vendor": "1.0.0",
    "min_version_hard_vendor": "1.0.0",
    "min_version_soft_rider": "1.0.0",
    "min_version_hard_rider": "1.0.0",
    "home_banner_enabled": "0",
    "home_banner_title": "",
    "home_banner_subtitle": "",
    "home_banner_tone": "info",
    "home_offer_badge": "",
    "catalog_container_title": "20L Water Container",
    "catalog_container_subtitle": "Pure RO + UV water · Food-grade 20L container",
}

_COMMON_KEYS = (
    "deposit_per_jar_paise",
    "cap_charge_paise",
    "damage_charge_per_jar_paise",
    "home_banner_enabled",
    "home_banner_title",
    "home_banner_subtitle",
    "home_banner_tone",
    "home_offer_badge",
    "catalog_container_title",
    "catalog_container_subtitle",
)


class NotificationsReadIn(BaseModel):
    ids: list[str] = Field(default_factory=list, max_length=200)
    all: bool = False


@router.get("/notifications")
async def list_notifications(
    since: str | None = Query(default=None, max_length=64),
    limit: int = Query(default=50, ge=1, le=200),
    user: dict = Depends(get_current_user),
    conn=Depends(get_db_conn),
):
    """List current user's durable notification feed (strictly user_id-scoped)."""
    uid = str(user["id"])
    try:
        if since:
            rows = (await conn.execute(
                "SELECT id, type, entity_type, entity_id, payload_json, read_at, created_at"
                " FROM notifications WHERE user_id = ? AND created_at > ?"
                " ORDER BY created_at DESC LIMIT ?",
                (uid, since.strip(), limit),
            )).fetchall()
        else:
            rows = (await conn.execute(
                "SELECT id, type, entity_type, entity_id, payload_json, read_at, created_at"
                " FROM notifications WHERE user_id = ?"
                " ORDER BY created_at DESC LIMIT ?",
                (uid, limit),
            )).fetchall()
        unread_row = (await conn.execute(
            "SELECT COUNT(*) AS cnt FROM notifications WHERE user_id = ? AND read_at IS NULL",
            (uid,),
        )).fetchone()
        unread_count = int(unread_row["cnt"] or 0) if unread_row is not None else 0
    except Exception:  # noqa: BLE001 — pre-057 DB fallback
        return {"items": [], "unread_count": 0}

    items = []
    for r in rows:
        try:
            payload = json.loads(r["payload_json"] or "{}")
        except Exception:  # noqa: BLE001
            payload = {}
        items.append({
            "id": r["id"],
            "type": r["type"],
            "entity_type": r["entity_type"],
            "entity_id": r["entity_id"],
            "payload": payload,
            "read_at": r["read_at"],
            "created_at": r["created_at"],
        })
    return {"items": items, "unread_count": unread_count}


@router.post("/notifications/read")
async def mark_notifications_read(
    payload: NotificationsReadIn,
    user: dict = Depends(get_current_user),
    conn=Depends(get_db_conn),
):
    """Mark own notifications as read (ids list or all=true)."""
    uid = str(user["id"])
    now = utc_now_iso()
    updated = 0
    try:
        with WRITE_LOCK:
            if payload.all:
                cur = await conn.execute(
                    "UPDATE notifications SET read_at = ? WHERE user_id = ? AND read_at IS NULL",
                    (now, uid),
                )
                updated = int(getattr(cur, "rowcount", 0) or 0)
            else:
                ids = [str(i).strip() for i in payload.ids if str(i).strip()]
                if ids:
                    ph = ",".join("?" for _ in ids)
                    cur = await conn.execute(
                        f"UPDATE notifications SET read_at = ? WHERE user_id = ? AND read_at IS NULL AND id IN ({ph})",  # noqa: S608
                        (now, uid, *ids),
                    )
                    updated = int(getattr(cur, "rowcount", 0) or 0)
            conn.commit()
    except Exception:  # noqa: BLE001 — pre-057 DB fallback
        pass
    return {"ok": True, "updated": updated}


@router.get("/app-config")
async def get_public_app_config(
    request: Request = None,  # type: ignore[assignment]
    app: str = Query(default="user", max_length=16),
    conn=Depends(get_db_conn),
):
    """Public allowlisted app config (support contacts, version floors, money display rates)."""
    role = app.strip().lower()
    if role not in ("user", "vendor", "rider"):
        role = "user"
    role_keys = (
        f"support_phone_{role}",
        f"support_whatsapp_{role}",
        f"support_hours_{role}",
        f"min_version_soft_{role}",
        f"min_version_hard_{role}",
    )
    want_keys = (*_COMMON_KEYS, *role_keys)
    values = {k: _APP_CONFIG_DEFAULTS[k] for k in want_keys}
    try:
        ph = ",".join("?" for _ in want_keys)
        rows = (await conn.execute(
            f"SELECT key, value FROM config WHERE key IN ({ph})",  # noqa: S608
            want_keys,
        )).fetchall()
        for r in rows:
            k = str(r["key"])
            if k in values and r["value"] is not None:
                values[k] = str(r["value"])
    except Exception:  # noqa: BLE001 — return defaults if config table absent
        pass

    body = {
        "app": role,
        "support": {
            "phone": values[f"support_phone_{role}"],
            "whatsapp": values[f"support_whatsapp_{role}"],
            "hours": values[f"support_hours_{role}"],
        },
        "version": {
            "min_soft": values[f"min_version_soft_{role}"],
            "min_hard": values[f"min_version_hard_{role}"],
        },
        "rates": {
            "deposit_per_jar_paise": int(values["deposit_per_jar_paise"] or 0),
            "cap_charge_paise": int(values["cap_charge_paise"] or 300),
            "damage_charge_per_jar_paise": int(values["damage_charge_per_jar_paise"] or 65000),
        },
        "cms": {
            "home_banner_enabled": values["home_banner_enabled"] in ("1", "true", "True"),
            "home_banner_title": values["home_banner_title"],
            "home_banner_subtitle": values["home_banner_subtitle"],
            "home_banner_tone": values["home_banner_tone"] or "info",
            "home_offer_badge": values["home_offer_badge"],
            "catalog_container_title": values["catalog_container_title"],
            "catalog_container_subtitle": values["catalog_container_subtitle"],
        },
    }
    if request is None:
        return body
    return cached(body, request, max_age_s=300)
