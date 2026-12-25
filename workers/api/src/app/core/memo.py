"""Tiny per-isolate TTL memo for slow-moving reads (045 worker split).

Workers have no shared memory across isolates, so this is deliberately a
process-local dict: each isolate pays at most one upstream lookup per key per
TTL window. Values must be plain JSON-ready objects (never ORM rows or
request-scoped connection handles). Tests clear it between cases.
"""

from __future__ import annotations

import random
import time

_MAX_ENTRIES = 512
_store: dict[str, tuple[float, object]] = {}
# ADR-293: per-key version counters for last-write-wins cache fills.
# invalidate() bumps the version; a fill that started before the bump
# sees a version mismatch and discards its (now stale) result.
_versions: dict[str, int] = {}


def get(key: str) -> object | None:
    hit = _store.get(key)
    if hit is None:
        return None
    expires_at, value = hit
    if time.monotonic() >= expires_at:
        _store.pop(key, None)
        return None
    return value


def set(key: str, value: object, ttl_s: float) -> None:  # noqa: A001 - module API
    if ttl_s <= 0:
        return
    if len(_store) >= _MAX_ENTRIES:
        _store.clear()
    _store[key] = (time.monotonic() + ttl_s, value)


def set_jittered(key: str, value: object, ttl_s: float) -> None:
    """TTL ±20% jitter so keys written together don't expire together
    (ADR-293: decorrelated expiry, no thundering herd on refill)."""
    if ttl_s <= 0:
        return
    set(key, value, ttl_s * random.uniform(0.8, 1.2))


def version(key: str) -> int:
    return _versions.get(key, 0)


def invalidate(key: str) -> None:
    """Drop the entry and bump its version (last-write-wins for fills)."""
    _versions[key] = _versions.get(key, 0) + 1
    _store.pop(key, None)


def invalidate_prefix(prefix: str) -> None:
    for key in [k for k in _versions if k.startswith(prefix)]:
        invalidate(key)
    for key in [k for k in _store if k.startswith(prefix)]:
        invalidate(key)


def clear() -> None:
    """Test hook / manual reset."""
    _store.clear()
    _versions.clear()
    try:
        from app.core import edge_cache  # noqa: PLC0415

        edge_cache.clear()
    except Exception:
        pass
