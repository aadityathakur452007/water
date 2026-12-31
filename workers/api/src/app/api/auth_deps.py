"""Session auth dependencies (C1 owns this file).

``get_current_user`` is the seam every other slice imports: orders/addresses
routers do ``from app.api.auth_deps import get_current_user`` with an
ImportError fallback that retires once this file lands.

Suspend rule (contract §0 C2 + §14.1): ``users.suspended`` is re-read on EVERY
request — the 30-min Bearer never outlives a block. Suspended users still GET
their profile (200 + restrictions); writes die in ``require_active_user``
(user) or ``require_role`` (vendor reads notice-only).
"""

from __future__ import annotations

import hashlib
import time

from fastapi import Depends, HTTPException, Request

from app.api.deps import get_db_conn
from app.core.edge_cache import has_write_fence
from app.core.errors import AppError
from app.core.time_utils import is_expired as _expired
from app.repositories.session_repo import SessionRepo


class HouseholdForbiddenError(AppError):
    code = "HOUSEHOLD_FORBIDDEN"
    status_code = 403

# 045: per-isolate session memo. One `sessions JOIN users` read currently runs
# on EVERY authenticated request; at 10 ms CPU that lookup is a large share of
# the budget. 10 s TTL means a suspend/logout can take up to 10 s to reach a
# different isolate. Admin sessions are never cached (low volume, high risk).
_SESSION_TTL_DEFAULT_S = 10.0
_SESSION_CACHE_MAX = 4096
_session_cache: dict[str, tuple[float, dict]] = {}


def _hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def _session_ttl_s() -> float:
    from app.core.worker_env import env_get  # noqa: PLC0415

    raw = env_get("AUTH_SESSION_CACHE_TTL_S")
    if raw is None:
        return _SESSION_TTL_DEFAULT_S
    try:
        return max(0.0, float(raw))
    except (TypeError, ValueError):
        return _SESSION_TTL_DEFAULT_S


def reset_session_cache() -> None:
    """Test hook / manual reset."""
    _session_cache.clear()


def invalidate_request_session(request: Request) -> None:
    """Drop this request's Bearer token from the memo (logout path)."""
    token = _bearer(request)
    if token:
        _session_cache.pop(_hash(token), None)


def invalidate_user_sessions_cache(user_ids: set[str] | list[str]) -> None:
    """Drop cached sessions for affected actors in this isolate."""
    targets = {str(u) for u in user_ids if u}
    if not targets:
        return
    for k in [k for k, (_, u) in _session_cache.items() if str(u.get("actor_user_id") or u.get("id")) in targets]:
        _session_cache.pop(k, None)


def _bearer(request: Request) -> str | None:
    """Bearer token from the Authorization header, or the admin-web session
    cookie ``sh_session`` (contract §0: Flutter uses Bearer, admin web uses an
    HttpOnly cookie against the same API). Cookie tokens are hashed the same way.
    """
    auth = request.headers.get("Authorization", "")
    scheme, _, token = auth.partition(" ")
    if scheme.lower() == "bearer" and token.strip():
        return token.strip()
    return request.cookies.get("sh_session") or None


_SAFE_METHODS = frozenset({"GET", "HEAD", "OPTIONS"})


def _same_origin(request: Request) -> bool:
    """True when the request proves it came from this API's own origin.

    Browsers attach ``Origin`` to every cross-origin unsafe request (and to
    same-origin POSTs in current engines), so one comparison is enough to tell
    a first-party form/fetch from a CSRF attempt. A cookie write with no
    Origin/Referer at all is not a browser same-origin form: deny it.
    """
    candidate = (request.headers.get("origin") or "").strip()
    if not candidate:
        referer = (request.headers.get("referer") or "").strip()
        if referer:
            parts = referer.split("/")
            candidate = "/".join(parts[:3]) if len(parts) >= 3 else ""
    if not candidate or candidate == "null":
        return False
    host = (request.headers.get("host") or "").strip().lower()
    if not host:
        return False
    scheme, _, netloc = candidate.partition("://")
    netloc = netloc.split("/", 1)[0].lower()
    return bool(netloc) and netloc == host and scheme in ("http", "https")


def _reject_cross_site_cookie_write(request: Request) -> None:
    """CSRF gate for cookie-authenticated unsafe methods.

    Bearer tokens are immune (a browser never attaches them automatically).
    Requests carrying an Authorization header skip this gate entirely, so
    every app using Bearer is unaffected.
    """
    auth = (request.headers.get("Authorization") or "").strip()
    if auth:
        return
    if not request.cookies.get("sh_session"):
        return
    if request.method.upper() in _SAFE_METHODS:
        return
    if _same_origin(request):
        return
    raise HTTPException(status_code=403, detail="Cross-origin request rejected.")


# _expired imported from app.core.time_utils above


async def get_current_user(request: Request, conn=Depends(get_db_conn)) -> dict:
    """Bearer session -> user dict. Missing/bad/expired/revoked -> 401 UNAUTH."""
    _reject_cross_site_cookie_write(request)
    token = _bearer(request)
    if token is None:
        raise HTTPException(status_code=401, detail="Unauthorized")
    token_hash = _hash(token)
    ttl_s = _session_ttl_s()
    env = request.scope.get("env")
    if ttl_s > 0:
        hit = _session_cache.get(token_hash)
        if hit is not None and time.monotonic() - hit[0] < ttl_s:
            cached_user = hit[1]
            fence_subjects = [f"actor_fp:{token_hash[:16]}"]
            hh_id = cached_user.get("household_id")
            if hh_id:
                fence_subjects.append(f"household:{hh_id}")
            if not await has_write_fence(*fence_subjects, env=env):
                return dict(cached_user)
            _session_cache.pop(token_hash, None)
    su = await SessionRepo(conn).find_session_user_by_access_hash(token_hash)
    if su is None or su.get("revoked_at") is not None or _expired(su.get("expires_at", "")):
        raise HTTPException(status_code=401, detail="Unauthorized")
    actor_uid = str(su["user_id"])
    role = str(su["role"])
    member_role = su.get("member_role")
    member_head = su.get("member_head_user_id")
    pending_invite_id = su.get("pending_invite_id")
    if role == "user" and member_role in ("manager", "receiver") and member_head:
        resolved_entity = str(member_head)
        resolved_hh_role = str(member_role)
    elif role == "user" and pending_invite_id:
        resolved_entity = actor_uid
        resolved_hh_role = "pending_invite"
    else:
        resolved_entity = actor_uid
        resolved_hh_role = "head" if role == "user" else ""
    head_suspended = bool(su.get("head_suspended"))
    head_del = su.get("head_deletion_purge_after")
    admin_role = ""
    admin_perms: list[str] = []
    if role == "admin":
        from app.core.admin_rbac import normalize_admin_role, resolve_admin_permissions  # noqa: PLC0415

        admin_role = normalize_admin_role(su.get("admin_role"))
        admin_perms = list(
            resolve_admin_permissions(admin_role, su.get("admin_permissions_json"))
        )
    user = {
        "id": actor_uid,
        "actor_user_id": actor_uid,
        "entity_user_id": resolved_entity,
        "household_id": su.get("household_id"),
        "household_role": resolved_hh_role,
        "pending_invite_id": pending_invite_id,
        "head_suspended": head_suspended,
        "head_deletion_purge_after": head_del,
        "role": role,
        "admin_role": admin_role,
        "permissions": admin_perms,
        "phone": su["phone"],
        "name": su.get("name"),
        "suspended": bool(su.get("suspended")) or head_suspended,
        "suspended_reason": su.get("suspended_reason") or su.get("head_suspended_reason"),
        "deletion_purge_after": su.get("deletion_purge_after") or head_del,
        "deleted_at": su.get("deleted_at"),
        "session_id": su["session_id"],
        "family_id": su["family_id"],
        "device_fp": su["device_fp"],
    }
    if ttl_s > 0 and user["role"] != "admin":
        if len(_session_cache) >= _SESSION_CACHE_MAX:
            _session_cache.clear()
        _session_cache[token_hash] = (time.monotonic(), user)
    return user


async def get_optional_user(request: Request, conn=Depends(get_db_conn)) -> dict | None:
    """Best-effort Bearer session -> user dict, or None when anonymous/invalid."""
    if _bearer(request) is None:
        return None
    try:
        return await get_current_user(request, conn)
    except HTTPException:
        return None


def require_active_user(user: dict = Depends(get_current_user)) -> dict:
    """Write gate for users: suspended -> 403 FORBIDDEN (pay-dues/appeal only)."""
    if user.get("suspended"):
        raise HTTPException(status_code=403, detail="Account suspended.")
    if user.get("deletion_purge_after"):  # 055: pending deletion = read-only until fresh login
        raise HTTPException(status_code=403, detail="Account deletion is scheduled. Sign in again to cancel it.")
    if user.get("must_change_password"):  # 056: temp-password session must change password first
        raise HTTPException(status_code=403, detail="Please change your temporary password before continuing.")
    return user


def require_role(*roles: str):
    """Write gate for vendors/admins: wrong role OR suspended -> 403 FORBIDDEN."""

    def _dep(user: dict = Depends(get_current_user)) -> dict:
        if user.get("role") not in roles or user.get("suspended") or user.get("deletion_purge_after"):
            raise HTTPException(status_code=403, detail="Forbidden.")
        return user

    return _dep


def require_admin_perm(perm: str):
    """Granular admin RBAC gate: verifies role=='admin', active status, and perm."""

    def _dep(user: dict = Depends(get_current_user)) -> dict:
        if user.get("role") != "admin" or user.get("suspended") or user.get("deletion_purge_after"):
            raise HTTPException(status_code=403, detail="Forbidden.")
        if "permissions" in user:
            perms = user.get("permissions") or ()
        else:
            from app.core.admin_rbac import resolve_admin_permissions  # noqa: PLC0415

            perms = resolve_admin_permissions(
                user.get("admin_role"), user.get("admin_permissions_json")
            )
        if perm not in perms:
            raise HTTPException(
                status_code=403,
                detail=f"Missing required admin permission: {perm}.",
            )
        return user

    return _dep


def require_household_scope(*allowed_hh_roles: str, active_only: bool = True):
    """Customer RBAC gate: enforces role=='user' and household_role in allowed_hh_roles."""

    def _dep(user: dict = Depends(get_current_user)) -> dict:
        if user.get("role") != "user":
            raise HTTPException(status_code=403, detail="Forbidden.")
        if active_only and (user.get("suspended") or user.get("deletion_purge_after") or user.get("must_change_password")):
            if user.get("must_change_password"):
                msg = "Please change your temporary password before continuing."
            elif user.get("deletion_purge_after"):
                msg = "Account deletion is scheduled. Sign in again to cancel it."
            else:
                msg = "Account suspended."
            raise HTTPException(status_code=403, detail=msg)
        hh_role = str(user.get("household_role") or "head")
        if hh_role not in allowed_hh_roles:
            raise HouseholdForbiddenError(
                message="Your household role does not permit this action.",
                details={"role": hh_role, "required": list(allowed_hh_roles)},
            )
        return user

    return _dep
