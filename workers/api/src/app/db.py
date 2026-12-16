"""Slice-1 SQLite bootstrap (stdlib ``sqlite3`` only).

Minimal slice-1 schema — just ``config`` + ``audit_log``. Auth/order/jar
tables (and Alembic) arrive with slice-2.

Thread-safety: connections use ``check_same_thread=False``; all writes
must hold the module-level :data:`WRITE_LOCK`. (On Workers there are no
threads; the lock is a harmless no-op there.)

Cloudflare path (T2): production uses the D1 binding (``env.DB``), which
is async-only (``prepare/bind/all/run``), while every repository here
speaks sync ``sqlite3``. :func:`get_d1` is the seam T2 threads through
``get_db()`` when it converts repositories to async; until then local
dev and pytest stay on sqlite exactly as before.
"""

from __future__ import annotations

import os
import sqlite3
import threading

class _SafeWriteLock:
    """Safe write lock that never deadlocks the Pyodide event loop across `await`.

    On Cloudflare Workers (Pyodide), D1 handles edge SQLite concurrency and single-writer
    semantics. Blocking the single-threaded Pyodide event loop with a synchronous
    threading.Lock while another coroutine awaits D1 causes instant deadlocks.
    In local dev and tests, it falls back to a re-entrant threading.RLock.
    """

    def __init__(self):
        self._lock = threading.RLock()

    def acquire(self, blocking: bool = True, timeout: float = -1) -> bool:
        from app.core.worker_env import current_env

        if current_env() is not None or os.environ.get("APP_ENV") == "prod":
            return True
        return self._lock.acquire(blocking, timeout)

    def release(self) -> None:
        from app.core.worker_env import current_env

        if current_env() is not None or os.environ.get("APP_ENV") == "prod":
            return
        try:
            self._lock.release()
        except RuntimeError:
            pass

    def __enter__(self):
        self.acquire()
        return self

    def __exit__(self, exc_type, exc_val, exc_tb):
        self.release()
        return False


WRITE_LOCK = _SafeWriteLock()

_SCHEMA = """
CREATE TABLE IF NOT EXISTS config (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL,
    effective_from TEXT,
    updated_by TEXT,
    updated_at TEXT
);
CREATE TABLE IF NOT EXISTS audit_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    actor TEXT,
    action TEXT,
    entity TEXT,
    entity_id TEXT,
    trace_id TEXT,
    created_at TEXT
);
"""


_POOL_LOCK = threading.Lock()
_SQLITE_POOL: dict[str, sqlite3.Connection] = {}


def _apply_sqlite_pragmas(conn: sqlite3.Connection, *, persistent: bool = False) -> None:
    """Tune SQLite for low-latency concurrent reads and safe write serialization."""
    try:
        conn.execute("PRAGMA temp_store = MEMORY")
        conn.execute("PRAGMA cache_size = -8000")
        conn.execute("PRAGMA busy_timeout = 5000")
        if persistent:
            conn.execute("PRAGMA journal_mode = WAL")
            conn.execute("PRAGMA synchronous = NORMAL")
    except sqlite3.Error:
        pass


def get_connection(path: str | os.PathLike | None = None) -> sqlite3.Connection:
    """Open a SQLite connection with ``Row`` row factory and tuned PRAGMAs.

    Args:
        path: DB file path. Defaults to ``SHODASHA_DB_PATH`` env var,
            else ``":memory:"`` (tests / local).
    """
    if path is None:
        path = os.environ.get("SHODASHA_DB_PATH", ":memory:")
    raw = str(path)
    conn = sqlite3.connect(raw, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    _apply_sqlite_pragmas(conn, persistent=raw != ":memory:")
    return conn


def get_pooled_connection(path: str | os.PathLike | None = None) -> sqlite3.Connection:
    """Reuse a tuned persistent SQLite connection per resolved path in local dev."""
    if path is None:
        path = os.environ.get("SHODASHA_DB_PATH", ":memory:")
    raw = str(path)
    if raw == ":memory:":
        return get_connection(raw)
    key = os.path.abspath(raw)
    with _POOL_LOCK:
        conn = _SQLITE_POOL.get(key)
        if conn is not None:
            try:
                conn.execute("SELECT 1")
                return conn
            except sqlite3.Error:
                _SQLITE_POOL.pop(key, None)
        conn = get_connection(raw)
        _SQLITE_POOL[key] = conn
        return conn


def init_schema(conn: sqlite3.Connection) -> None:
    """Create the minimal slice-1 tables (idempotent)."""
    with WRITE_LOCK:
        conn.executescript(_SCHEMA)
        conn.commit()


def get_d1(env) -> object | None:
    """Return the D1 binding from a Workers env object (``None`` locally).

    Args:
        env: the Worker env (``self.env`` in the entrypoint, or
            ``request.scope["env"]`` inside a route). Locally there is no
            env object, so this returns ``None`` and callers fall back to
            :func:`get_connection`.
    """
    return getattr(env, "DB", None)
