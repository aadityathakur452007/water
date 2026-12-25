"""Household RBAC service: invite/accept/decline/role-change/remove/leave + revocation fences."""

from __future__ import annotations

import datetime as _dt
from typing import Any

from app.api.auth_deps import invalidate_user_sessions_cache
from app.core import edge_bloom, edge_cache
from app.core.db_utils import write_audit
from app.core.errors import AppError, ConflictError, NotFoundError, ValidationError
from app.core.time_utils import utc_now_iso
from app.db import WRITE_LOCK
from app.repositories.config_repo import ConfigRepo
from app.repositories.household_repo import HouseholdRepo
from app.repositories.session_repo import SessionRepo
from app.repositories.user_repo import UserRepo
from app.services.auth_helpers import mask_phone, normalize_phone

VALID_MEMBER_ROLES = ("manager", "receiver")

DEFAULT_MAX_NON_HEAD = 4
DEFAULT_INVITE_TTL_H = 48
DEFAULT_DAILY_INVITE_LIMIT = 5
DEFAULT_MONTHLY_CHURN_LIMIT = 8
DEFAULT_COOLDOWN_DAYS = 7


class HouseholdPhoneConflictError(AppError):
    code = "HOUSEHOLD_PHONE_CONFLICT"
    status_code = 409


class HouseholdCapReachedError(AppError):
    code = "HOUSEHOLD_CAP_REACHED"
    status_code = 409


class HouseholdRejoinCooldownError(AppError):
    code = "HOUSEHOLD_REJOIN_COOLDOWN"
    status_code = 409


def permissions_for_role(hh_role: str) -> list[str]:
    if hh_role == "head":
        return [
            "orders:read", "orders:write", "orders:confirm",
            "subscriptions:read", "subscriptions:write", "subscriptions:skip",
            "addresses:read", "addresses:write",
            "wallet:read", "wallet:write",
            "support:write", "household:manage",
        ]
    if hh_role == "manager":
        return [
            "orders:read", "orders:write", "orders:confirm",
            "subscriptions:read", "subscriptions:skip",
            "addresses:read", "support:write",
        ]
    if hh_role == "receiver":
        return ["orders:today_read", "orders:confirm", "subscriptions:today_read"]
    return []


async def revoke_and_fence_users(
    conn: Any,
    user_ids: list[str],
    *,
    household_id: str | None = None,
    revoke_sessions: bool = True,
    env: Any | None = None,
) -> int:
    """Revoke member sessions and emit cross-worker L1/KV write-fences immediately."""
    clean_ids = [str(u) for u in dict.fromkeys(user_ids) if u]
    if not clean_ids and not household_id:
        return 0
    srepo = SessionRepo(conn)
    if revoke_sessions and clean_ids:
        hashes = await srepo.revoke_users_and_collect_hashes(clean_ids)
    elif clean_ids:
        hashes = await srepo.active_token_hashes_for_users(clean_ids)
    else:
        hashes = []
    invalidate_user_sessions_cache(clean_ids)
    subjects: list[str] = [f"actor_fp:{th[:16]}" for th in hashes if th]
    if household_id:
        subjects.append(f"household:{household_id}")
    if subjects:
        await edge_cache.mark_write_fence(*subjects, ttl_s=15.0, env=env)
    from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

    for u in clean_ids:
        await emit_sync_signal(env, actor_user_id=u, scope="household", resource_id=household_id)
    return len(hashes)


class HouseholdService:
    def __init__(self, conn: Any, env: Any | None = None):
        self._conn = conn
        self._env = env
        self._repo = HouseholdRepo(conn)
        self._users = UserRepo(conn)

    async def _cfg_int(self, key: str, default: int, lo: int, hi: int) -> int:
        try:
            raw = await ConfigRepo(self._conn).get(key, str(default))
            return max(lo, min(hi, int(raw)))
        except Exception:
            return default

    async def summary_for_actor(self, actor_id: str) -> dict | None:
        """Compact household summary embedded inside GET /v1/auth/me."""
        user = await self._users.find_by_id(actor_id)
        if user is None or user.get("role") != "user":
            return None
        phone = str(user.get("phone") or "")
        active = await self._repo.get_active_membership(actor_id)
        if active is not None:
            hh_role = str(active["role"])
            return {
                "household_id": str(active["household_id"]),
                "role": hh_role,
                "entity_user_id": str(active["head_user_id"]),
                "head_name": active.get("head_name") or "Household Head",
                "member_count": None,
                "permissions": permissions_for_role(hh_role),
                "pending_invite": None,
            }
        pending = await self._repo.get_pending_invite_for_actor(actor_id, phone)
        if pending is not None:
            return {
                "household_id": None,
                "role": "pending_invite",
                "entity_user_id": actor_id,
                "head_name": pending.get("head_name") or "Household Head",
                "member_count": None,
                "permissions": [],
                "pending_invite": {
                    "id": str(pending["id"]),
                    "household_id": str(pending["household_id"]),
                    "head_name": pending.get("head_name") or "Household Head",
                    "role": str(pending["role"]),
                    "permissions": permissions_for_role(str(pending["role"])),
                    "expires_at": str(pending["invite_expires_at"]),
                },
            }
        hh = await self._repo.get_household_by_head(actor_id)
        member_count = 1
        hh_id = None
        if hh is not None:
            hh_id = str(hh["id"])
            members = await self._repo.list_members(hh_id)
            member_count = 1 + len(members)
        return {
            "household_id": hh_id,
            "role": "head",
            "entity_user_id": actor_id,
            "head_name": user.get("name") or "You",
            "member_count": member_count,
            "permissions": permissions_for_role("head"),
            "pending_invite": None,
        }

    async def get_view(self, user: dict) -> dict:
        """Role-scoped view for GET /v1/household."""
        actor_uid = str(user.get("actor_user_id") or user["id"])
        hh_role = str(user.get("household_role") or "head")
        if hh_role == "pending_invite":
            summary = await self.summary_for_actor(actor_uid)
            return {
                "household_id": None,
                "role": "pending_invite",
                "entity_user_id": actor_uid,
                "pending_invite": (summary or {}).get("pending_invite"),
                "members": [],
            }
        if hh_role in ("manager", "receiver"):
            active = await self._repo.get_active_membership(actor_uid)
            if active is None:
                return {"household_id": None, "role": "head", "entity_user_id": actor_uid, "members": []}
            return {
                "household_id": str(active["household_id"]),
                "role": hh_role,
                "entity_user_id": str(active["head_user_id"]),
                "head_name": active.get("head_name") or "Household Head",
                "head_phone_masked": mask_phone(str(active.get("head_phone") or "")) if active.get("head_phone") else "",
                "accepted_at": active.get("accepted_at"),
                "permissions": permissions_for_role(hh_role),
                "pending_invite": None,
                "members": [],
            }
        hh = await self._repo.get_or_create_household(actor_uid)
        await self._repo.expire_stale_invites(household_id=str(hh["id"]))
        members = await self._repo.list_members(str(hh["id"]))
        max_non_head = await self._cfg_int("household_max_non_head_members", DEFAULT_MAX_NON_HEAD, 1, 4)
        active_cnt = sum(1 for m in members if m["status"] == "active")
        pending_cnt = sum(1 for m in members if m["status"] == "pending_invite")
        used_non_head = active_cnt + pending_cnt
        return {
            "household_id": str(hh["id"]),
            "role": "head",
            "entity_user_id": actor_uid,
            "max_total_phones": max_non_head + 1,
            "active_count": active_cnt,
            "pending_count": pending_cnt,
            "slots_used": 1 + used_non_head,
            "slots_remaining": max(0, max_non_head - used_non_head),
            "pending_invite": None,
            "members": [
                {
                    "id": str(m["id"]),
                    "member_user_id": m.get("member_user_id"),
                    "name": m.get("member_name") or "",
                    "phone": str(m["invited_phone"]),
                    "phone_masked": mask_phone(str(m["invited_phone"])),
                    "role": str(m["role"]),
                    "status": str(m["status"]),
                    "invite_expires_at": m.get("invite_expires_at"),
                    "accepted_at": m.get("accepted_at"),
                    "created_at": m.get("created_at"),
                }
                for m in members
            ],
        }

    async def create_invite(
        self,
        *,
        head_user_id: str,
        raw_phone: str,
        role: str,
        ip: str = "unknown",
    ) -> dict:
        from app.services.auth_service import AuthService  # noqa: PLC0415

        clean_role = (role or "receiver").strip().lower()
        if clean_role not in VALID_MEMBER_ROLES:
            raise ValidationError("Role must be manager or receiver.", {"role": role})

        daily_limit = await self._cfg_int("household_daily_invite_limit", DEFAULT_DAILY_INVITE_LIMIT, 1, 20)
        await AuthService(self._conn)._limit_checks([
            (f"hh-invite:head:{head_user_id}", daily_limit, 86400),
            (f"hh-invite:ip:{ip or 'unknown'}", 20, 3600),
        ])

        phone_n = normalize_phone(raw_phone)
        head = await self._users.find_by_id(head_user_id)
        if head is None or head.get("role") != "user":
            raise ValidationError("Only customer accounts can invite family members.", {})
        if str(head.get("phone") or "") == phone_n:
            raise HouseholdPhoneConflictError("This phone number already exists or cannot be added.", {})

        hh = await self._repo.get_or_create_household(head_user_id)
        hh_id = str(hh["id"])
        await self._repo.expire_stale_invites(household_id=hh_id)

        max_non_head = await self._cfg_int("household_max_non_head_members", DEFAULT_MAX_NON_HEAD, 1, 4)
        churn_limit = await self._cfg_int("household_monthly_churn_limit", DEFAULT_MONTHLY_CHURN_LIMIT, 4, 20)
        ttl_hours = await self._cfg_int("household_invite_ttl_hours", DEFAULT_INVITE_TTL_H, 24, 48)

        monthly_churn = await self._repo.count_monthly_churn(hh_id, days=30)
        if monthly_churn >= churn_limit:
            raise HouseholdCapReachedError(
                "Monthly household invite limit reached. Try again later.",
                {"monthly_churn": monthly_churn, "limit": churn_limit},
            )

        cooldown_until = await self._repo.active_rejoin_cooldown(hh_id, phone_n)
        if cooldown_until is not None:
            raise HouseholdRejoinCooldownError(
                "This member recently left or was removed. Please wait before re-inviting.",
                {"cooldown_until": cooldown_until},
            )

        rejoin_uid: str | None = None
        if await edge_bloom.phone_exists_or_live_invite(self._conn, phone_n, env=self._env):
            rejoin_uid = await self._repo.is_eligible_rejoin_user(hh_id, phone_n)
            if rejoin_uid is None:
                raise HouseholdPhoneConflictError(
                    "This phone number already exists or cannot be added.",
                    {},
                )

        try:
            inv = await self._repo.atomic_insert_invite(
                household_id=hh_id,
                head_user_id=head_user_id,
                invited_phone=phone_n,
                role=clean_role,
                ttl_hours=ttl_hours,
                max_non_head=max_non_head,
                member_user_id=rejoin_uid,
            )
        except ConflictError as exc:
            err_code = (exc.details or {}).get("code")
            if err_code == "HOUSEHOLD_CAP_REACHED":
                raise HouseholdCapReachedError(exc.message, exc.details) from exc
            if err_code == "HOUSEHOLD_PHONE_CONFLICT":
                raise HouseholdPhoneConflictError(exc.message, {}) from exc
            raise
        edge_bloom.record_phone_in_l1(self._conn, phone_n, env=self._env)
        with WRITE_LOCK:
            await write_audit(
                self._conn,
                actor=head_user_id,
                actor_role="user",
                action="household.invite_created",
                entity="household_members",
                entity_id=str(inv["id"]),
                after=f"role={clean_role}",
            )
            self._conn.commit()
        view = await self.get_view({"id": head_user_id, "actor_user_id": head_user_id, "household_role": "head"})
        return {
            "invite": {
                "id": str(inv["id"]),
                "phone": str(inv["invited_phone"]),
                "phone_masked": mask_phone(str(inv["invited_phone"])),
                "role": str(inv["role"]),
                "status": str(inv["status"]),
                "invite_expires_at": str(inv["invite_expires_at"]),
            },
            "slots_used": view["slots_used"],
            "slots_remaining": view["slots_remaining"],
        }

    async def cancel_invite(self, *, head_user_id: str, invite_id: str) -> dict:
        hh = await self._repo.get_household_by_head(head_user_id)
        if hh is None:
            raise NotFoundError("Invite not found.", {"id": invite_id})
        row = await self._repo.get_member_for_head(str(hh["id"]), invite_id)
        if row is None or row["status"] != "pending_invite":
            raise NotFoundError("Pending invite not found.", {"id": invite_id})
        now = utc_now_iso()
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE household_members SET status = 'expired', updated_at = ? WHERE id = ? AND status = 'pending_invite'",
                (now, invite_id),
            )
            await write_audit(
                self._conn,
                actor=head_user_id,
                actor_role="user",
                action="household.invite_cancelled",
                entity="household_members",
                entity_id=invite_id,
            )
            self._conn.commit()
        if row.get("member_user_id"):
            await revoke_and_fence_users(
                self._conn,
                [str(row["member_user_id"])],
                household_id=str(hh["id"]),
                revoke_sessions=False,
                env=self._env,
            )
        return {"ok": True, "invite_id": invite_id}

    async def change_role(self, *, head_user_id: str, member_id: str, new_role: str) -> dict:
        clean_role = (new_role or "").strip().lower()
        if clean_role not in VALID_MEMBER_ROLES:
            raise ValidationError("Role must be manager or receiver.", {"role": new_role})
        hh = await self._repo.get_household_by_head(head_user_id)
        if hh is None:
            raise NotFoundError("Member not found.", {"id": member_id})
        row = await self._repo.get_member_for_head(str(hh["id"]), member_id)
        if row is None or row["status"] not in ("active", "pending_invite"):
            raise NotFoundError("Member not found.", {"id": member_id})
        old_role = str(row["role"])
        now = utc_now_iso()
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE household_members SET role = ?, updated_at = ? WHERE id = ?",
                (clean_role, now, member_id),
            )
            await write_audit(
                self._conn,
                actor=head_user_id,
                actor_role="user",
                action="household.role_changed",
                entity="household_members",
                entity_id=member_id,
                before=old_role,
                after=clean_role,
            )
            self._conn.commit()
        if row.get("member_user_id") and old_role != clean_role:
            await revoke_and_fence_users(
                self._conn,
                [str(row["member_user_id"])],
                household_id=str(hh["id"]),
                revoke_sessions=True,
                env=self._env,
            )
        return {"ok": True, "member_id": member_id, "role": clean_role}

    async def remove_member(self, *, head_user_id: str, member_id: str) -> dict:
        hh = await self._repo.get_household_by_head(head_user_id)
        if hh is None:
            raise NotFoundError("Member not found.", {"id": member_id})
        row = await self._repo.get_member_for_head(str(hh["id"]), member_id)
        if row is None or row["status"] not in ("active", "pending_invite"):
            raise NotFoundError("Member not found.", {"id": member_id})
        if row["status"] == "pending_invite":
            return await self.cancel_invite(head_user_id=head_user_id, invite_id=member_id)
        cooldown_days = await self._cfg_int("household_rejoin_cooldown_days", DEFAULT_COOLDOWN_DAYS, 1, 30)
        now_dt = _dt.datetime.now(_dt.timezone.utc)
        now = now_dt.isoformat()
        cooldown_until = (now_dt + _dt.timedelta(days=cooldown_days)).isoformat()
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE household_members SET status = 'removed', removed_at = ?, removed_by_user_id = ?,"
                " cooldown_until = ?, updated_at = ? WHERE id = ? AND status = 'active'",
                (now, head_user_id, cooldown_until, now, member_id),
            )
            await write_audit(
                self._conn,
                actor=head_user_id,
                actor_role="user",
                action="household.member_removed",
                entity="household_members",
                entity_id=member_id,
            )
            self._conn.commit()
        if row.get("member_user_id"):
            await revoke_and_fence_users(
                self._conn,
                [str(row["member_user_id"])],
                household_id=str(hh["id"]),
                revoke_sessions=True,
                env=self._env,
            )
        return {"ok": True, "member_id": member_id}

    async def leave(self, *, actor_user_id: str) -> dict:
        active = await self._repo.get_active_membership(actor_user_id)
        if active is None:
            raise ConflictError("Only appointed household members can leave a household.", {})
        cooldown_days = await self._cfg_int("household_rejoin_cooldown_days", DEFAULT_COOLDOWN_DAYS, 1, 30)
        now_dt = _dt.datetime.now(_dt.timezone.utc)
        now = now_dt.isoformat()
        cooldown_until = (now_dt + _dt.timedelta(days=cooldown_days)).isoformat()
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE household_members SET status = 'left', removed_at = ?, removed_by_user_id = ?,"
                " cooldown_until = ?, updated_at = ? WHERE id = ? AND status = 'active'",
                (now, actor_user_id, cooldown_until, now, str(active["id"])),
            )
            await write_audit(
                self._conn,
                actor=actor_user_id,
                actor_role="user",
                action="household.member_left",
                entity="household_members",
                entity_id=str(active["id"]),
            )
            self._conn.commit()
        await revoke_and_fence_users(
            self._conn,
            [actor_user_id],
            household_id=str(active["household_id"]),
            revoke_sessions=True,
            env=self._env,
        )
        return {"ok": True, "cooldown_until": cooldown_until}

    async def accept_invite(self, *, actor_user_id: str, invite_id: str) -> dict:
        user = await self._users.find_by_id(actor_user_id)
        if user is None or user.get("role") != "user":
            raise NotFoundError("Invite not found.", {"id": invite_id})
        phone = str(user.get("phone") or "")
        now = utc_now_iso()
        inv = (await self._conn.execute(
            "SELECT * FROM household_members WHERE id = ? AND status = 'pending_invite'",
            (invite_id,),
        )).fetchone()
        if inv is None:
            raise NotFoundError("Invite not found or already handled.", {"id": invite_id})
        if inv["member_user_id"] and str(inv["member_user_id"]) != actor_user_id:
            raise NotFoundError("Invite not found.", {"id": invite_id})
        if not inv["member_user_id"] and str(inv["invited_phone"]) != phone:
            raise NotFoundError("Invite not found.", {"id": invite_id})
        if str(inv["invite_expires_at"]) <= now:
            with WRITE_LOCK:
                await self._conn.execute(
                    "UPDATE household_members SET status = 'expired', updated_at = ? WHERE id = ?",
                    (now, invite_id),
                )
                self._conn.commit()
            raise ConflictError("This invite has expired. Ask your household Head for a new invite.", {})

        with WRITE_LOCK:
            cur = await self._conn.execute(
                "UPDATE household_members SET status = 'active', member_user_id = ?, accepted_at = ?, updated_at = ?"
                " WHERE id = ? AND status = 'pending_invite'",
                (actor_user_id, now, now, invite_id),
            )
            await write_audit(
                self._conn,
                actor=actor_user_id,
                actor_role="user",
                action="household.invite_accepted",
                entity="household_members",
                entity_id=invite_id,
                after=f"role={inv['role']}",
            )
            self._conn.commit()
        if int(cur.rowcount or 0) == 0:
            raise ConflictError("Invite already handled.", {})
        await revoke_and_fence_users(
            self._conn,
            [actor_user_id],
            household_id=str(inv["household_id"]),
            revoke_sessions=False,
            env=self._env,
        )
        from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

        await emit_sync_signal(
            self._env,
            entity_user_id=str(inv["head_user_id"]),
            scope="household",
            resource_id=str(inv["household_id"]),
        )
        return await self.summary_for_actor(actor_user_id) or {}

    async def decline_invite(self, *, actor_user_id: str, invite_id: str) -> dict:
        user = await self._users.find_by_id(actor_user_id)
        if user is None or user.get("role") != "user":
            raise NotFoundError("Invite not found.", {"id": invite_id})
        phone = str(user.get("phone") or "")
        inv = (await self._conn.execute(
            "SELECT * FROM household_members WHERE id = ? AND status = 'pending_invite'",
            (invite_id,),
        )).fetchone()
        if inv is None:
            raise NotFoundError("Invite not found.", {"id": invite_id})
        if inv["member_user_id"] and str(inv["member_user_id"]) != actor_user_id:
            raise NotFoundError("Invite not found.", {"id": invite_id})
        if not inv["member_user_id"] and str(inv["invited_phone"]) != phone:
            raise NotFoundError("Invite not found.", {"id": invite_id})

        cooldown_days = await self._cfg_int("household_rejoin_cooldown_days", DEFAULT_COOLDOWN_DAYS, 1, 30)
        now_dt = _dt.datetime.now(_dt.timezone.utc)
        now = now_dt.isoformat()
        cooldown_until = (now_dt + _dt.timedelta(days=cooldown_days)).isoformat()
        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE household_members SET status = 'declined', cooldown_until = ?, updated_at = ?"
                " WHERE id = ? AND status = 'pending_invite'",
                (cooldown_until, now, invite_id),
            )
            await write_audit(
                self._conn,
                actor=actor_user_id,
                actor_role="user",
                action="household.invite_declined",
                entity="household_members",
                entity_id=invite_id,
            )
            self._conn.commit()
        await revoke_and_fence_users(
            self._conn,
            [actor_user_id],
            household_id=str(inv["household_id"]),
            revoke_sessions=False,
            env=self._env,
        )
        return {"ok": True, "invite_id": invite_id}
