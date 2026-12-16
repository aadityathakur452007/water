"""RFC 9562 time-ordered UUIDv7 generator for SQLite / Cloudflare D1 primary keys.

Replaces random UUIDv4 inserts on hot tables (orders, stops, order_events,
ledger_events, payments, sessions, users, audit_log) so B-tree inserts append
sequentially without random page splits, while emitting 32-char lowercase hex
strings compatible with every existing TEXT primary key and validator.
"""

from __future__ import annotations

import os
import threading
import time

_LOCK = threading.Lock()
_LAST_MS = 0
_RAND_A = 0


def new_uuid7() -> str:
    """Return a monotonic RFC 9562 UUIDv7 as a 32-character lowercase hex string."""
    global _LAST_MS, _RAND_A
    with _LOCK:
        now_ms = time.time_ns() // 1_000_000
        if now_ms > _LAST_MS:
            _LAST_MS = now_ms
            _RAND_A = int.from_bytes(os.urandom(2), "big") & 0x0FFF
        else:
            # Keep monotonic order even when multiple IDs generate in the same ms.
            _RAND_A = (_RAND_A + 1) & 0x0FFF
            if _RAND_A == 0:
                _LAST_MS += 1
            now_ms = _LAST_MS
        seq_12 = _RAND_A

    rand_b = int.from_bytes(os.urandom(8), "big") & 0x3FFF_FFFF_FFFF_FFFF
    raw = (
        ((now_ms & 0xFFFF_FFFF_FFFF) << 80)
        | (0x7 << 76)
        | (seq_12 << 64)
        | (0b10 << 62)
        | rand_b
    )
    return f"{raw:032x}"
