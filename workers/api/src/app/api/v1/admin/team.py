"""Admin Team RBAC endpoints (`/v1/admin/team`)."""

from __future__ import annotations

import json
import uuid

from fastapi import APIRouter, Depends
from pydantic import BaseModel, ConfigDict, Field

from app.api.auth_deps import invalidate_user_sessions_cache
from app.api.deps import get_db_conn
from app.core.admin_rbac import (
    ALL_ADMIN_PERMISSIONS,
    ROLE_LABELS,
    ROLE_PRESETS,
    normalize_admin_role,
    parse_overrides_json,
    resolve_admin_permissions,
)
from app.core.edge_cache import mark_write_fence
from app.core.errors import ConflictError, NotFoundError, ValidationError
from app.core.http_utils import user_id as _uid
from app.core.phone_utils import normalize_indian_phone
from app.core.time_utils import utc_now_iso as _now
from app.core.worker_env import current_env
from app.db import WRITE_LOCK
from app.db_schema import user_columns
from app.repositories.session_repo import SessionRepo
from app.api.v1.admin._common import AdminPerm, _audit

router = APIRouter(tags=["admin"])
_ALL_SET = frozenset(ALL_ADMIN_PERMISSIONS)


class TeamCreateIn(BaseModel):
    name: str = Field(min_length=2, max_length=100)
    phone: str = Field(min_length=10, max_length=16)
    admin_role: str = Field(default="ops", pattern=r"^(super_admin|ops|finance|viewer)$")
    grant: list[str] = Field(default_factory=list, max_length=20)
    revoke: list[str] = Field(default_factory=list, max_length=20)


class TeamPatchIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: str | None = Field(default=None, min_length=2, max_length=100)
    admin_role: str | None = Field(default=None, pattern=r"^(super_admin|ops|finance|viewer)$")
    grant: list[str] | None = Field(default=None, max_length=20)
    revoke: list[str] | None = Field(default=None, max_length=20)
    suspended: bool | None = None


def _clean_perms(items: list[str]) -> list[str]:
    bad = [p for p in items if p not in _ALL_SET]
    if bad:
        raise ValidationError(message=f"Unknown permission(s): {', '.join(bad)}", details={"invalid": bad})
    return list(dict.fromkeys(items))


async def _revoke_member_sessions(conn, member_id: str) -> None:
    try:
        hashes = await SessionRepo(conn).revoke_users_and_collect_hashes([member_id])
        invalidate_user_sessions_cache([member_id])
        if hashes:
            await mark_write_fence(*(f"actor_fp:{h[:16]}" for h in hashes), ttl_s=15.0, env=current_env())
    except Exception:  # noqa: BLE001
        pass


@router.get("/admin/team")
async def list_admin_team(
    conn=Depends(get_db_conn),
    user=AdminPerm("team.manage"),
):
    u_cols = await user_columns(conn)
    has_rbac = "admin_role" in u_cols and "admin_permissions_json" in u_cols
    sel = (
        "id, name, phone, suspended, created_at, admin_role, admin_permissions_json"
        if has_rbac
        else "id, name, phone, suspended, created_at"
    )
    rows = (await conn.execute(
        f"SELECT {sel} FROM users WHERE role = 'admin' ORDER BY created_at ASC",  # noqa: S608
    )).fetchall()
    data = []
    for r in rows:
        a_role = normalize_admin_role(r["admin_role"] if has_rbac else "super_admin")
        raw_ov = r["admin_permissions_json"] if has_rbac else "{}"
        grant, revoke = parse_overrides_json(raw_ov)
        data.append({
            "id": str(r["id"]),
            "name": r["name"] or "Admin",
            "phone": r["phone"] or "",
            "suspended": bool(r["suspended"]),
            "created_at": r["created_at"],
            "admin_role": a_role,
            "grant": grant,
            "revoke": revoke,
            "permissions": list(resolve_admin_permissions(a_role, raw_ov)),
        })
    return {
        "data": data,
        "presets": {k: {"label": ROLE_LABELS[k], "permissions": list(v)} for k, v in ROLE_PRESETS.items()},
        "all_permissions": list(ALL_ADMIN_PERMISSIONS),
    }


@router.post("/admin/team", status_code=201)
async def create_admin_member(
    payload: TeamCreateIn,
    conn=Depends(get_db_conn),
    user=AdminPerm("team.manage"),
):
    name = payload.name.strip()
    if len(name) < 2:
        raise ValidationError(message="Name must be at least 2 characters.")
    try:
        phone = normalize_indian_phone(payload.phone)
    except ValueError as exc:
        raise ValidationError(message=str(exc), details={"field": "phone"}) from exc

    grant = _clean_perms(payload.grant)
    revoke = _clean_perms(payload.revoke)
    a_role = normalize_admin_role(payload.admin_role)
    ov_json = json.dumps({"grant": grant, "revoke": revoke})

    existing = (await conn.execute("SELECT id, role FROM users WHERE phone = ?", (phone,))).fetchone()
    if existing is not None:
        raise ConflictError(
            message="A user with this mobile number already exists.",
            details={"phone": phone, "role": str(existing["role"])},
        )

    u_cols = await user_columns(conn)
    if "admin_role" not in u_cols or "admin_permissions_json" not in u_cols:
        raise ValidationError(message="Team RBAC columns missing — apply migration 060 first.")

    mid = uuid.uuid4().hex
    now = _now()
    with WRITE_LOCK:
        await conn.execute(
            "INSERT INTO users(id, phone, name, role, suspended, admin_role, admin_permissions_json, created_at)"
            " VALUES (?, ?, ?, 'admin', 0, ?, ?, ?)",
            (mid, phone, name, a_role, ov_json, now),
        )
        await _audit(
            conn,
            user,
            "team.create",
            "users",
            mid,
            "",
            {"name": name, "phone": phone, "admin_role": a_role, "grant": grant, "revoke": revoke},
        )
        conn.commit()
    return {
        "id": mid,
        "name": name,
        "phone": phone,
        "admin_role": a_role,
        "permissions": list(resolve_admin_permissions(a_role, ov_json)),
        "suspended": False,
        "created_at": now,
    }


@router.patch("/admin/team/{member_id}")
async def update_admin_member(
    member_id: str,
    payload: TeamPatchIn,
    conn=Depends(get_db_conn),
    user=AdminPerm("team.manage"),
):
    u_cols = await user_columns(conn)
    if "admin_role" not in u_cols or "admin_permissions_json" not in u_cols:
        raise ValidationError(message="Team RBAC columns missing — apply migration 060 first.")

    row = (await conn.execute(
        "SELECT id, name, phone, role, suspended, admin_role, admin_permissions_json"
        " FROM users WHERE id = ? AND role = 'admin'",
        (member_id,),
    )).fetchone()
    if row is None:
        raise NotFoundError(message="Team member not found.", details={"id": member_id})

    cur_role = normalize_admin_role(row["admin_role"])
    cur_grant, cur_revoke = parse_overrides_json(row["admin_permissions_json"])
    next_name = payload.name.strip() if payload.name is not None else (row["name"] or "Admin")
    next_role = normalize_admin_role(payload.admin_role) if payload.admin_role is not None else cur_role
    next_grant = _clean_perms(payload.grant) if payload.grant is not None else cur_grant
    next_revoke = _clean_perms(payload.revoke) if payload.revoke is not None else cur_revoke
    next_suspended = bool(payload.suspended) if payload.suspended is not None else bool(row["suspended"])
    next_ov_json = json.dumps({"grant": next_grant, "revoke": next_revoke})
    next_perms = resolve_admin_permissions(next_role, next_ov_json)

    if str(member_id) == _uid(user) and next_suspended:
        raise ValidationError(message="You cannot suspend your own admin account.")

    # Self-lockout / last-super-admin guard: keep at least one active admin with team.manage.
    had_manage = "team.manage" in resolve_admin_permissions(cur_role, row["admin_permissions_json"])
    loses_manage = next_suspended or ("team.manage" not in next_perms)
    if had_manage and loses_manage:
        others = (await conn.execute(
            "SELECT id, admin_role, admin_permissions_json FROM users"
            " WHERE role = 'admin' AND suspended = 0 AND id != ?",
            (member_id,),
        )).fetchall()
        other_manager = any(
            "team.manage" in resolve_admin_permissions(o["admin_role"], o["admin_permissions_json"])
            for o in others
        )
        if not other_manager:
            raise ValidationError(
                message="At least one active Super Admin with Team management access must remain.",
            )

    with WRITE_LOCK:
        await conn.execute(
            "UPDATE users SET name = ?, admin_role = ?, admin_permissions_json = ?, suspended = ?"
            " WHERE id = ?",
            (next_name, next_role, next_ov_json, 1 if next_suspended else 0, member_id),
        )
        await _audit(
            conn,
            user,
            "team.update",
            "users",
            member_id,
            {"admin_role": cur_role, "suspended": bool(row["suspended"])},
            {"name": next_name, "admin_role": next_role, "grant": next_grant, "revoke": next_revoke, "suspended": next_suspended},
        )
        conn.commit()

    if next_suspended or next_role != cur_role or next_ov_json != (row["admin_permissions_json"] or "{}"):
        await _revoke_member_sessions(conn, member_id)

    return {
        "id": member_id,
        "name": next_name,
        "phone": row["phone"] or "",
        "admin_role": next_role,
        "grant": next_grant,
        "revoke": next_revoke,
        "permissions": list(next_perms),
        "suspended": next_suspended,
    }
