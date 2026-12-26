"""Cloudflare-aware multi-tier cache with stampede, avalanche, and RYW protection.

Architecture:
1. **L1 Isolate Memory**: soft TTL + hard TTL + ±25% decorrelated jitter
   (prevents cache avalanche where hot keys expire simultaneously).
2. **Single-Flight Coalescing**: concurrent cache misses for the same key share
   one in-flight loader Future (prevents DB stampede / thundering herd).
3. **Soft-TTL Stale-While-Revalidate (SWR)**: requests between ``soft_exp`` and
   ``hard_exp`` return immediately while triggering at most ONE background refresh.
4. **L2 Cloudflare Edge Cache API (optional inside Workers)**: shares cached JSON
   inside the local PoP across Worker isolates using per-user/entity internal URLs.
5. **Cross-Worker Write Fence & Epoch (optional Workers KV ``PRICING_CACHE``)**:
   when a user/vendor/admin mutates pricing, a short primary-pin write fence ensures
   immediate subsequent reads by that actor/subject bypass cache and query D1
   ``withSession("first-primary")`` (Read-Your-Writes), then repopulate cache.
6. **Primary Failure Resilience (LKG Fallback)**: if the authoritative loader fails
   with a transient DB error while a hard-expired Last-Known-Good value exists,
   return the LKG snapshot with ``freshness = "stale-cache"`` instead of 500.
"""

from __future__ import annotations

import asyncio
from dataclasses import dataclass
import json
import random
import time
from typing import Any, Awaitable, Callable

from app.core import worker_env

_MAX_L1_ENTRIES = 1024
_WRITE_FENCE_TTL_S = 15.0
_DEFAULT_SOFT_TTL_S = 90.0
_DEFAULT_HARD_TTL_S = 900.0
_KV_MIN_TTL_S = 60  # Cloudflare KV minimum expirationTtl is 60 seconds.


@dataclass
class _CacheEntry:
    value: Any
    soft_exp: float
    hard_exp: float
    created_at: float


_l1_store: dict[str, _CacheEntry] = {}
_inflight: dict[str, asyncio.Future[Any]] = {}
_bg_refreshing: set[str] = set()
_write_fences: dict[str, float] = {}
_epochs: dict[str, int] = {}
_epoch_exp: dict[str, float] = {}
_EPOCH_POLL_S = 30.0
_KV_EPOCH_TTL_S = 2_592_000


def _jittered(ttl_s: float, spread: float = 0.25) -> float:
    if ttl_s <= 0:
        return 0.0
    low = max(0.1, 1.0 - spread)
    high = 1.0 + spread
    return ttl_s * random.uniform(low, high)


def _kv_binding(env: Any | None = None) -> Any | None:
    target = env if env is not None else worker_env.current_env()
    if target is None:
        return None
    kv = getattr(target, "PRICING_CACHE", None)
    if kv is None and hasattr(target, "get"):
        try:
            kv = target.get("PRICING_CACHE")
        except Exception:
            kv = None
    return kv


def _edge_cache() -> Any | None:
    """Return Cloudflare ``caches.default`` inside Workers, else ``None``."""
    try:
        import js  # type: ignore[import-not-found]

        caches = getattr(js, "caches", None)
        return getattr(caches, "default", None) if caches is not None else None
    except Exception:
        return None


def _internal_cache_url(key: str) -> str:
    safe = "".join(ch if (ch.isalnum() or ch in "-_.:") else "_" for ch in key)
    return f"https://cache.shodasha.internal/v2/{safe}"


def bump_epoch(scope: str) -> int:
    nxt = max(_epochs.get(scope, 0) + 1, int(time.time() * 1000))
    _epochs[scope] = nxt
    _epoch_exp[scope] = time.monotonic() + _EPOCH_POLL_S
    return nxt


def get_epoch(scope: str) -> int:
    return _epochs.get(scope, 0)


async def bump_epoch_kv(scope: str, *, env: Any | None = None) -> int:
    """Increment epoch locally and publish to PRICING_CACHE KV so all Workers invalidate."""
    nxt = bump_epoch(scope)
    kv = _kv_binding(env)
    if kv is not None and hasattr(kv, "put"):
        try:
            await kv.put(f"epoch:{scope}", str(nxt), expirationTtl=_KV_EPOCH_TTL_S)
        except Exception:
            pass
    return nxt


async def get_epoch_kv(scope: str, *, env: Any | None = None) -> int:
    """Fetch distributed epoch (with 2s L1 poll cooldown to keep KV reads minimal)."""
    now = time.monotonic()
    if now < _epoch_exp.get(scope, 0.0) and scope in _epochs:
        return _epochs[scope]
    kv = _kv_binding(env)
    if kv is not None and hasattr(kv, "get"):
        try:
            raw = await kv.get(f"epoch:{scope}")
            if raw is not None:
                val = int(str(raw).strip() or 0)
                if val > _epochs.get(scope, 0):
                    _epochs[scope] = val
            _epoch_exp[scope] = now + _EPOCH_POLL_S
        except Exception:
            pass
    return _epochs.get(scope, 0)


def mark_local_write_fence(*subjects: str, ttl_s: float = _WRITE_FENCE_TTL_S) -> None:
    """Fast L1-only RYW pin (zero KV write) for single-isolate/same-client writes."""
    now = time.monotonic()
    deadline = now + max(1.0, ttl_s)
    for subj in subjects:
        s = (subj or "").strip()
        if not s:
            continue
        _write_fences[s] = deadline
        invalidate_prefix(s)


async def mark_write_fence(
    *subjects: str,
    ttl_s: float = _WRITE_FENCE_TTL_S,
    env: Any | None = None,
) -> None:
    """Pin upcoming reads for ``subjects`` to primary D1 and invalidate L1 entries."""
    now = time.monotonic()
    deadline = now + max(1.0, ttl_s)
    wall_deadline = time.time() + max(1.0, ttl_s)
    kv = _kv_binding(env)
    for subj in subjects:
        s = (subj or "").strip()
        if not s:
            continue
        _write_fences[s] = deadline
        invalidate_prefix(s)
        if kv is not None and hasattr(kv, "put"):
            try:
                await kv.put(
                    f"rwfence:{s}",
                    json.dumps({"until": wall_deadline}),
                    expirationTtl=max(_KV_MIN_TTL_S, int(ttl_s) + 45),
                )
            except Exception:
                pass
    if len(_write_fences) > _MAX_L1_ENTRIES:
        expired = [k for k, v in _write_fences.items() if v <= now]
        for k in expired:
            _write_fences.pop(k, None)


async def has_write_fence(*subjects: str, env: Any | None = None) -> bool:
    """True if any subject wrote recently and needs primary-DB Read-Your-Writes."""
    now = time.monotonic()
    for subj in subjects:
        s = (subj or "").strip()
        if not s:
            continue
        local_until = _write_fences.get(s)
        if local_until is not None:
            if local_until > now:
                return True
            _write_fences.pop(s, None)
    kv = _kv_binding(env)
    if kv is not None and hasattr(kv, "get"):
        wall_now = time.time()
        for subj in subjects:
            s = (subj or "").strip()
            if not s:
                continue
            try:
                raw = await kv.get(f"rwfence:{s}")
                if raw:
                    data = json.loads(str(raw))
                    if float(data.get("until") or 0) > wall_now:
                        _write_fences[s] = now + max(1.0, float(data["until"]) - wall_now)
                        return True
            except Exception:
                pass
    return False


def invalidate(key: str) -> None:
    _l1_store.pop(key, None)


def invalidate_prefix(prefix: str) -> None:
    for k in [k for k in _l1_store if k.startswith(prefix) or prefix in k]:
        _l1_store.pop(k, None)


async def _l2_get(key: str) -> tuple[Any, float, float] | None:
    cache = _edge_cache()
    if cache is not None:
        try:
            resp = await cache.match(_internal_cache_url(key))
            if resp is not None:
                payload = json.loads(await resp.text())
                return (
                    payload.get("value"),
                    float(payload.get("soft_until") or 0),
                    float(payload.get("hard_until") or 0),
                )
        except Exception:
            pass
    kv = _kv_binding()
    if kv is not None and hasattr(kv, "get"):
        try:
            raw = await kv.get(f"cache:{key}")
            if raw:
                payload = json.loads(str(raw))
                return (
                    payload.get("value"),
                    float(payload.get("soft_until") or 0),
                    float(payload.get("hard_until") or 0),
                )
        except Exception:
            pass
    return None


async def _l2_put(
    key: str,
    value: Any,
    soft_ttl_s: float,
    hard_ttl_s: float,
    *,
    write_kv: bool = True,
) -> None:
    wall_now = time.time()
    payload = {
        "value": value,
        "soft_until": wall_now + soft_ttl_s,
        "hard_until": wall_now + hard_ttl_s,
    }
    encoded = json.dumps(payload, default=str)
    cache = _edge_cache()
    if cache is not None:
        try:
            import js  # type: ignore[import-not-found]

            init = {"status": 200, "headers": {"content-type": "application/json", "Cache-Control": f"public, max-age={max(1, int(hard_ttl_s))}"}}
            resp = js.Response.new(encoded, js.Object.fromEntries([["status", 200]]))
            # Best-effort store; headers optional when wrapped JSON carries soft/hard timestamps.
            del init
            await cache.put(_internal_cache_url(key), resp)
        except Exception:
            pass
    kv = _kv_binding() if write_kv else None
    if kv is not None and hasattr(kv, "put"):
        try:
            await kv.put(
                f"cache:{key}",
                encoded,
                expirationTtl=max(_KV_MIN_TTL_S, int(hard_ttl_s)),
            )
        except Exception:
            pass


def _put_l1(key: str, value: Any, soft_ttl_s: float, hard_ttl_s: float) -> _CacheEntry:
    now = time.monotonic()
    s_ttl = _jittered(soft_ttl_s)
    h_ttl = max(s_ttl, _jittered(hard_ttl_s, spread=0.15))
    if len(_l1_store) >= _MAX_L1_ENTRIES:
        stale = [k for k, v in _l1_store.items() if now >= v.hard_exp]
        for k in stale[:128]:
            _l1_store.pop(k, None)
        if len(_l1_store) >= _MAX_L1_ENTRIES:
            _l1_store.clear()
    entry = _CacheEntry(
        value=value,
        soft_exp=now + s_ttl,
        hard_exp=now + h_ttl,
        created_at=now,
    )
    _l1_store[key] = entry
    return entry


async def _single_flight_load(
    key: str,
    loader: Callable[[], Awaitable[Any]],
    soft_ttl_s: float,
    hard_ttl_s: float,
    *,
    write_kv: bool = True,
) -> Any:
    existing = _inflight.get(key)
    if existing is not None:
        return await asyncio.shield(existing)

    loop = asyncio.get_running_loop()
    fut: asyncio.Future[Any] = loop.create_future()
    fut.add_done_callback(lambda f: f.exception() if not f.cancelled() else None)
    _inflight[key] = fut
    try:
        val = await loader()
        _put_l1(key, val, soft_ttl_s, hard_ttl_s)
        await _l2_put(key, val, soft_ttl_s, hard_ttl_s, write_kv=write_kv)
        if not fut.done():
            fut.set_result(val)
        return val
    except BaseException as exc:
        if not fut.done():
            fut.set_exception(exc)
        raise
    finally:
        if _inflight.get(key) is fut:
            _inflight.pop(key, None)


def _schedule_bg_refresh(
    key: str,
    loader: Callable[[], Awaitable[Any]],
    soft_ttl_s: float,
    hard_ttl_s: float,
    *,
    write_kv: bool = True,
) -> None:
    if key in _bg_refreshing or key in _inflight:
        return
    _bg_refreshing.add(key)

    async def _runner() -> None:
        try:
            await _single_flight_load(key, loader, soft_ttl_s, hard_ttl_s, write_kv=write_kv)
        except Exception:
            pass
        finally:
            _bg_refreshing.discard(key)

    try:
        asyncio.create_task(_runner())
    except RuntimeError:
        _bg_refreshing.discard(key)


async def get_or_load(
    key: str,
    loader: Callable[[], Awaitable[Any]],
    *,
    soft_ttl_s: float = _DEFAULT_SOFT_TTL_S,
    hard_ttl_s: float = _DEFAULT_HARD_TTL_S,
    bypass: bool = False,
    write_kv: bool = True,
) -> tuple[Any, str]:
    """Return ``(value, source)`` where ``source`` is ``fresh|l1|l1-swr|l2|l2-swr|stale-lkg``."""
    now = time.monotonic()
    lkg_entry = _l1_store.get(key)

    if not bypass:
        if lkg_entry is not None:
            if now < lkg_entry.soft_exp:
                return lkg_entry.value, "l1"
            if now < lkg_entry.hard_exp:
                _schedule_bg_refresh(key, loader, soft_ttl_s, hard_ttl_s, write_kv=write_kv)
                return lkg_entry.value, "l1-swr"

        l2 = await _l2_get(key)
        if l2 is not None:
            val, soft_until, hard_until = l2
            wall_now = time.time()
            if wall_now < soft_until:
                _put_l1(key, val, max(1.0, soft_until - wall_now), max(5.0, hard_until - wall_now))
                return val, "l2"
            if wall_now < hard_until:
                _put_l1(key, val, 1.0, max(5.0, hard_until - wall_now))
                _schedule_bg_refresh(key, loader, soft_ttl_s, hard_ttl_s, write_kv=write_kv)
                return val, "l2-swr"

    try:
        val = await _single_flight_load(key, loader, soft_ttl_s, hard_ttl_s, write_kv=write_kv)
        return val, "fresh"
    except Exception:
        if lkg_entry is not None:
            return lkg_entry.value, "stale-lkg"
        raise


def clear() -> None:
    """Reset in-memory state (pytest teardown hook)."""
    _l1_store.clear()
    _bg_refreshing.clear()
    _write_fences.clear()
    _epochs.clear()
    _epoch_exp.clear()
