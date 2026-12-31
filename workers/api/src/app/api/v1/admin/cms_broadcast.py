"""Admin Broadcast Notifications & Live Content CMS endpoints."""

from __future__ import annotations

import json
import sqlite3
import uuid

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel, ConfigDict, Field

from app.api.deps import get_db_conn
from app.core.cms import load_cms_content
from app.core.errors import ValidationError
from app.core.http_utils import user_id as _uid
from app.core.time_utils import utc_now_iso as _now
from app.db import WRITE_LOCK
from app.services.realtime_notify import emit_sync_signal
from app.api.v1.admin._common import AdminPerm, _audit

router = APIRouter(tags=["admin"])


class BroadcastCreateIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    title: str = Field(min_length=3, max_length=120)
    body: str = Field(min_length=4, max_length=500)
    kind: str = Field(default="announcement", pattern=r"^(announcement|offer|alert)$")
    audience: str = Field(default="user", pattern=r"^(user|vendor|rider|all)$")


class ContentPatchIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    home_banner_enabled: bool | None = None
    home_banner_title: str | None = Field(default=None, max_length=120)
    home_banner_subtitle: str | None = Field(default=None, max_length=240)
    home_banner_tone: str | None = Field(default=None, pattern=r"^(info|offer|warning)$")
    home_offer_badge: str | None = Field(default=None, max_length=48)
    catalog_container_title: str | None = Field(default=None, min_length=2, max_length=80)
    catalog_container_subtitle: str | None = Field(default=None, max_length=160)
    support_hours_user: str | None = Field(default=None, max_length=80)


@router.get("/admin/notifications/broadcasts")
async def list_broadcasts(
    limit: int = Query(default=30, ge=1, le=100),
    conn=Depends(get_db_conn),
    user=AdminPerm("notifications.send"),
):
    try:
        rows = (await conn.execute(
            "SELECT id, title, body, kind, audience, recipient_count, created_by, created_at"
            " FROM admin_announcements ORDER BY created_at DESC LIMIT ?",
            (limit,),
        )).fetchall()
        return {"data": [dict(r) for r in rows]}
    except sqlite3.OperationalError:
        return {"data": []}


@router.post("/admin/notifications/broadcast", status_code=201)
async def send_broadcast(
    payload: BroadcastCreateIn,
    conn=Depends(get_db_conn),
    user=AdminPerm("notifications.send"),
):
    title = payload.title.strip()
    body = payload.body.strip()
    if len(title) < 3 or len(body) < 4:
        raise ValidationError(message="Title and message cannot be blank.")

    target_roles = (
        ("user", "vendor", "rider")
        if payload.audience == "all"
        else (payload.audience,)
    )
    ph = ",".join("?" for _ in target_roles)
    users = (await conn.execute(
        f"SELECT id, role FROM users WHERE role IN ({ph}) AND suspended = 0",  # noqa: S608
        target_roles,
    )).fetchall()

    now = _now()
    ann_id = uuid.uuid4().hex
    payload_json = json.dumps({
        "announcement_id": ann_id,
        "title": title,
        "body": body,
        "kind": payload.kind,
    })

    recipient_count = 0
    with WRITE_LOCK:
        for u in users:
            uid = str(u["id"])
            try:
                await conn.execute(
                    "INSERT INTO notifications(id, user_id, type, entity_type, entity_id, payload_json, created_at)"
                    " VALUES (?, ?, ?, 'announcement', ?, ?, ?)",
                    (uuid.uuid4().hex, uid, payload.kind, ann_id, payload_json, now),
                )
                recipient_count += 1
            except sqlite3.OperationalError:
                break
        try:
            await conn.execute(
                "INSERT INTO admin_announcements(id, title, body, kind, audience, recipient_count, created_by, created_at)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                (ann_id, title, body, payload.kind, payload.audience, recipient_count, _uid(user), now),
            )
        except sqlite3.OperationalError as exc:
            raise ValidationError(
                message="Announcements table missing — apply migration 060 first."
            ) from exc
        await _audit(
            conn,
            user,
            "notifications.broadcast",
            "admin_announcements",
            ann_id,
            "",
            {"audience": payload.audience, "kind": payload.kind, "recipient_count": recipient_count},
        )
        conn.commit()

    # Best-effort sync wakeup for connected clients.
    for role in target_roles:
        try:
            await emit_sync_signal(scope="notifications", entity_id=ann_id, tag=role)
        except Exception:  # noqa: BLE001
            pass

    return {
        "id": ann_id,
        "title": title,
        "body": body,
        "kind": payload.kind,
        "audience": payload.audience,
        "recipient_count": recipient_count,
        "created_at": now,
    }


@router.get("/admin/content")
async def get_admin_content(
    conn=Depends(get_db_conn),
    user=AdminPerm("content.edit"),
):
    return await load_cms_content(conn)


@router.patch("/admin/content")
async def patch_admin_content(
    payload: ContentPatchIn,
    conn=Depends(get_db_conn),
    user=AdminPerm("content.edit"),
):
    from app.core import memo  # noqa: PLC0415
    from app.repositories.customer_rate_repo import invalidate_pricing_cache  # noqa: PLC0415

    updates: dict[str, str] = {}
    if payload.home_banner_enabled is not None:
        updates["home_banner_enabled"] = "1" if payload.home_banner_enabled else "0"
    if payload.home_banner_title is not None:
        updates["home_banner_title"] = payload.home_banner_title.strip()
    if payload.home_banner_subtitle is not None:
        updates["home_banner_subtitle"] = payload.home_banner_subtitle.strip()
    if payload.home_banner_tone is not None:
        updates["home_banner_tone"] = payload.home_banner_tone.strip()
    if payload.home_offer_badge is not None:
        updates["home_offer_badge"] = payload.home_offer_badge.strip()
    if payload.catalog_container_title is not None:
        updates["catalog_container_title"] = payload.catalog_container_title.strip()
    if payload.catalog_container_subtitle is not None:
        updates["catalog_container_subtitle"] = payload.catalog_container_subtitle.strip()
    if payload.support_hours_user is not None:
        updates["support_hours_user"] = payload.support_hours_user.strip()

    now = _now()
    if updates:
        with WRITE_LOCK:
            for k, v in updates.items():
                await conn.execute(
                    "INSERT INTO config(key, value, effective_from, updated_by, updated_at)"
                    " VALUES (?, ?, ?, ?, ?)"
                    " ON CONFLICT(key) DO UPDATE SET value = excluded.value,"
                    " effective_from = excluded.effective_from, updated_by = excluded.updated_by,"
                    " updated_at = excluded.updated_at",
                    (k, v, now, _uid(user), now),
                )
            await _audit(conn, user, "content.update", "config", "cms", "", updates)
            conn.commit()
        memo.invalidate("catalog")
        await invalidate_pricing_cache()

    return await get_admin_content(conn=conn, user=user)
