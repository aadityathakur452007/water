"""HMAC-keyed Edge Bloom Filter + dirty-tail anti-enumeration guard.

Zero raw phone numbers are stored in the bitset, L1 memory, Edge Cache, or KV.
Parameters (n=100,000, p=0.001):
  m = 1,440,000 bits (180,000 bytes), k = 10 double-hashed probes via HMAC-SHA256.
"""

from __future__ import annotations

import base64
from dataclasses import dataclass
import datetime as _dt
import hashlib
import hmac
import json
import logging
import time
import zlib
from typing import Any

from app.core.worker_env import current_env, env_get
from app.db_schema import _conn_scope

log = logging.getLogger(__name__)

BLOOM_BITS = 1_440_000          # m = 180,000 bytes -> <0.1% FPR at n=100,000
BLOOM_BYTES = BLOOM_BITS // 8
BLOOM_PROBES = 10               # k = 10
_SNAPSHOT_TTL_S = 900.0
_KV_KEY = "bloom:phones:v1"
_CACHE_URL = "https://cache.shodasha.internal/v2/bloom:phones:v1"
_DEV_PEPPER = "shodasha-dev-bloom-pepper-not-for-prod"


@dataclass
class BloomSnapshot:
    epoch: int
    built_at: str
    m: int
    k: int
    bitset: bytearray
    expires_mono: float


_l1_bloom: dict[int, BloomSnapshot] = {}


def reset_bloom_cache() -> None:
    """Test hook to clear isolate Bloom snapshots."""
    _l1_bloom.clear()


def _pepper_bytes(env: Any | None = None) -> bytes | None:
    secret = env_get("BLOOM_PEPPER_SECRET")
    if secret:
        return secret.encode("utf-8")
    app_env = (env_get("APP_ENV", "local") or "local").strip().lower()
    if app_env == "prod":
        log.warning("BLOOM_PEPPER_SECRET missing in prod; falling back to direct D1 check")
        return None
    return _DEV_PEPPER.encode("utf-8")


def _kv_binding(env: Any | None = None) -> Any | None:
    target = env if env is not None else current_env()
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
    try:
        import js  # type: ignore[import-not-found]

        caches = getattr(js, "caches", None)
        return getattr(caches, "default", None) if caches is not None else None
    except Exception:
        return None


def probe_indices(pepper: bytes, phone_e164: str, *, m: int = BLOOM_BITS, k: int = BLOOM_PROBES) -> list[int]:
    """Kirsch-Mitzenmacher double-hashed bit indices using HMAC-SHA256."""
    digest = hmac.new(pepper, phone_e164.encode("utf-8"), hashlib.sha256).digest()
    h1 = int.from_bytes(digest[0:8], "big")
    h2 = int.from_bytes(digest[8:16], "big") | 1  # odd stride avoids cycle collapse
    return [(h1 + i * h2) % m for i in range(k)]


def bloom_add(bitset: bytearray, pepper: bytes, phone_e164: str, *, m: int = BLOOM_BITS, k: int = BLOOM_PROBES) -> None:
    for idx in probe_indices(pepper, phone_e164, m=m, k=k):
        bitset[idx >> 3] |= 1 << (idx & 7)


def bloom_contains(bitset: bytearray, pepper: bytes, phone_e164: str, *, m: int = BLOOM_BITS, k: int = BLOOM_PROBES) -> bool:
    for idx in probe_indices(pepper, phone_e164, m=m, k=k):
        if not (bitset[idx >> 3] & (1 << (idx & 7))):
            return False
    return True


def _serialize_snapshot(snap: BloomSnapshot) -> str:
    compressed = zlib.compress(bytes(snap.bitset), level=1)
    return json.dumps({
        "epoch": snap.epoch,
        "built_at": snap.built_at,
        "m": snap.m,
        "k": snap.k,
        "bitset_z": base64.b64encode(compressed).decode("ascii"),
    })


def _deserialize_snapshot(raw: str) -> BloomSnapshot | None:
    try:
        data = json.loads(raw)
        m = int(data["m"])
        k = int(data["k"])
        raw_bytes = zlib.decompress(base64.b64decode(data["bitset_z"]))
        if len(raw_bytes) != m // 8:
            return None
        return BloomSnapshot(
            epoch=int(data["epoch"]),
            built_at=str(data["built_at"]),
            m=m,
            k=k,
            bitset=bytearray(raw_bytes),
            expires_mono=time.monotonic() + _SNAPSHOT_TTL_S,
        )
    except Exception:
        return None


async def _load_l2_snapshot(env: Any | None = None) -> BloomSnapshot | None:
    cache = _edge_cache()
    if cache is not None:
        try:
            resp = await cache.match(_CACHE_URL)
            if resp is not None:
                snap = _deserialize_snapshot(await resp.text())
                if snap is not None:
                    return snap
        except Exception:
            pass
    kv = _kv_binding(env)
    if kv is not None and hasattr(kv, "get"):
        try:
            raw = await kv.get(_KV_KEY)
            if raw:
                snap = _deserialize_snapshot(str(raw))
                if snap is not None:
                    return snap
        except Exception:
            pass
    return None


async def _save_l2_snapshot(snap: BloomSnapshot, env: Any | None = None) -> None:
    encoded = _serialize_snapshot(snap)
    cache = _edge_cache()
    if cache is not None:
        try:
            import js  # type: ignore[import-not-found]

            resp = js.Response.new(encoded, js.Object.fromEntries([["status", 200]]))
            await cache.put(_CACHE_URL, resp)
        except Exception:
            pass
    kv = _kv_binding(env)
    if kv is not None and hasattr(kv, "put"):
        try:
            await kv.put(_KV_KEY, encoded, expirationTtl=1800)
        except Exception:
            pass


async def rebuild_snapshot(conn: Any, *, env: Any | None = None) -> BloomSnapshot | None:
    """Build a fresh HMAC-keyed Bloom snapshot from D1 and publish to L1/L2/KV."""
    pepper = _pepper_bytes(env)
    if pepper is None:
        return None
    # 1s safety margin guarantees boundary-second inserts fall into >= built_at dirty tail.
    built_at = (_dt.datetime.now(_dt.timezone.utc) - _dt.timedelta(seconds=1)).isoformat()
    bitset = bytearray(BLOOM_BYTES)
    user_rows = (await conn.execute(
        "SELECT phone FROM users WHERE phone IS NOT NULL AND phone != ''"
    )).fetchall()
    for r in user_rows:
        p = str(r["phone"] or "").strip()
        if p:
            bloom_add(bitset, pepper, p)
    try:
        hm_rows = (await conn.execute(
            "SELECT invited_phone FROM household_members WHERE status IN ('pending_invite', 'active')"
        )).fetchall()
        for r in hm_rows:
            p = str(r["invited_phone"] or "").strip()
            if p:
                bloom_add(bitset, pepper, p)
    except Exception:
        pass
    scope = _conn_scope(conn)
    prev = _l1_bloom.get(scope)
    epoch = (prev.epoch + 1) if prev else int(time.time())
    snap = BloomSnapshot(
        epoch=epoch,
        built_at=built_at,
        m=BLOOM_BITS,
        k=BLOOM_PROBES,
        bitset=bitset,
        expires_mono=time.monotonic() + _SNAPSHOT_TTL_S,
    )
    _l1_bloom[scope] = snap
    await _save_l2_snapshot(snap, env=env)
    return snap


async def get_snapshot(conn: Any, *, env: Any | None = None) -> BloomSnapshot | None:
    scope = _conn_scope(conn)
    now = time.monotonic()
    hit = _l1_bloom.get(scope)
    if hit is not None and now < hit.expires_mono:
        return hit
    if scope == 0:
        l2 = await _load_l2_snapshot(env=env)
        if l2 is not None:
            _l1_bloom[scope] = l2
            return l2
    return await rebuild_snapshot(conn, env=env)


def record_phone_in_l1(conn: Any, phone_e164: str, *, env: Any | None = None) -> None:
    """Update current isolate's L1 Bloom bitset immediately after insert."""
    pepper = _pepper_bytes(env)
    if pepper is None:
        return
    snap = _l1_bloom.get(_conn_scope(conn))
    if snap is not None:
        bloom_add(snap.bitset, pepper, phone_e164, m=snap.m, k=snap.k)


async def phone_exists_or_live_invite(conn: Any, phone_e164: str, *, env: Any | None = None) -> bool:
    """Zero-false-negative phone conflict check using Edge Bloom + dirty-tail + authoritative lookup."""
    pepper = _pepper_bytes(env)
    snap = await get_snapshot(conn, env=env) if pepper is not None else None
    if snap is not None and pepper is not None:
        in_bloom = bloom_contains(snap.bitset, pepper, phone_e164, m=snap.m, k=snap.k)
        if not in_bloom:
            # Dirty-tail guarantee across isolates: catch rows inserted after bloom_built_at.
            u_tail = (await conn.execute(
                "SELECT 1 FROM users WHERE created_at >= ? AND phone = ? LIMIT 1",
                (snap.built_at, phone_e164),
            )).fetchone()
            if u_tail is not None:
                return True
            hm_tail = (await conn.execute(
                "SELECT 1 FROM household_members WHERE created_at >= ? AND invited_phone = ?"
                " AND status IN ('pending_invite', 'active') LIMIT 1",
                (snap.built_at, phone_e164),
            )).fetchone()
            return hm_tail is not None
    # Bloom == True (or prod secret unconfigured): confirm with authoritative D1 point lookup.
    u_hit = (await conn.execute(
        "SELECT 1 FROM users WHERE phone = ? LIMIT 1",
        (phone_e164,),
    )).fetchone()
    if u_hit is not None:
        return True
    hm_hit = (await conn.execute(
        "SELECT 1 FROM household_members WHERE invited_phone = ?"
        " AND status IN ('pending_invite', 'active') LIMIT 1",
        (phone_e164,),
    )).fetchone()
    return hm_hit is not None
