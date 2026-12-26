"""Async DB facade: one call shape for D1 (prod) and sqlite (local/tests).

Supports Cloudflare D1 Read Replication via ``DB.withSession(constraint)``,
Read-Your-Writes bookmarks (``session.getBookmark()``), and primary-read
circuit-breaker fallback to read replicas (or optional ``DB_DR`` binding) for
resilient read availability when a primary route experiences transient errors.
"""

from __future__ import annotations

import sqlite3
import time

from app.core.observability import record_db


class D1BatchError(RuntimeError):
    """A D1 statement/batch reported failure; never return partial results."""


class PrimaryDbUnavailableError(D1BatchError):
    """Primary D1 node unavailable for a write mutation."""


_OVERLOAD_MARKERS = ("overloaded", "too many requests", "too many api requests", "rate limit", "database is locked")


def is_overload_error(exc: BaseException | str) -> bool:
    """True when a D1 failure is capacity shedding, not a code/SQL bug (ADR-327)."""
    msg = str(exc).lower()
    return any(m in msg for m in _OVERLOAD_MARKERS)


_PRIMARY_CIRCUIT_COOLDOWN_S = 15.0
_primary_circuit_until: float = 0.0


def reset_primary_circuit() -> None:
    """Test / admin recovery hook to reset the primary-read circuit breaker."""
    global _primary_circuit_until
    _primary_circuit_until = 0.0


def _result_error(res) -> str:
    err = getattr(res, "error", None)
    if err is None and isinstance(res, dict):
        err = res.get("error")
    return str(err or "statement failed")[:200]


def _result_ok(res) -> bool:
    success = getattr(res, "success", None)
    if success is None and isinstance(res, dict):
        success = res.get("success")
    return success is not False


def _result_results(res) -> list:
    results = getattr(res, "results", None)
    if results is None and isinstance(res, dict):
        results = res.get("results")
    return list(results or [])


def _result_meta(res):
    meta = getattr(res, "meta", None)
    if meta is None and isinstance(res, dict):
        meta = res.get("meta")
    return meta


def _row_to_dict(row) -> dict:
    if isinstance(row, dict):
        return row
    to_py = getattr(row, "to_py", None)
    if callable(to_py):
        try:
            # depth=1 performs a fast shallow conversion rather than recursive deep traversal
            value = to_py(depth=1)
            return dict(value) if isinstance(value, dict) else {"value": value}
        except TypeError:
            try:
                value = to_py()
                return dict(value) if isinstance(value, dict) else {"value": value}
            except Exception:
                pass
        except Exception:
            pass
    try:
        return dict(row)
    except Exception:
        return {"value": row}


class Rows:
    """Cursor-compatible result (fetchone/fetchall/rowcount)."""

    def __init__(self, rows: list[dict], rowcount: int = 0):
        self._rows = rows
        self.rowcount = rowcount

    def fetchone(self) -> dict | None:
        return self._rows[0] if self._rows else None

    def fetchall(self) -> list[dict]:
        return list(self._rows)

    def __iter__(self):
        return iter(self._rows)

    def __len__(self) -> int:
        return len(self._rows)


_READ_PREFIXES = ("select", "with", "pragma", "explain")


def _is_read(sql: str) -> bool:
    first = sql.strip().split(None, 1)
    return bool(first) and first[0].lower() in _READ_PREFIXES


def _meta_int(meta, name: str) -> int | None:
    value = getattr(meta, name, None)
    if value is None and isinstance(meta, dict):
        value = meta.get(name)
    return int(value) if isinstance(value, (int, float)) else None


class D1Conn:
    """Async connection over a D1 database binding with optional Sessions API."""

    def __init__(
        self,
        binding,
        *,
        session_constraint: str = "first-unconstrained",
        fallback_binding=None,
    ):
        self._raw_db = binding
        self._fallback_db = fallback_binding
        self._constraint = session_constraint or "first-unconstrained"
        self._session = None
        self.wrote = False
        self.shed_class: str | None = None
        self.consistency_mode = (
            "primary" if self._constraint == "first-primary" else "replica"
        )
        self._db = self._open_handle(self._raw_db, self._constraint)

    def _open_handle(self, binding, constraint: str):
        global _primary_circuit_until
        if binding is None:
            return None
        with_session = getattr(binding, "withSession", None)
        if not callable(with_session):
            self._session = None
            return binding
        effective = constraint
        if effective == "first-primary" and time.monotonic() < _primary_circuit_until:
            effective = "first-unconstrained"
            self.consistency_mode = "replica-fallback"
        try:
            sess = with_session(effective)
            self._session = sess
            return sess
        except Exception:
            self._session = None
            return binding

    def get_bookmark(self) -> str | None:
        sess = self._session
        if sess is None:
            return None
        getter = getattr(sess, "getBookmark", None)
        if not callable(getter):
            return None
        try:
            bm = getter()
            return str(bm) if bm else None
        except Exception:
            return None

    async def _run_read_once(self, db_handle, sql: str, params: tuple):
        stmt = db_handle.prepare(sql)
        if params:
            stmt = stmt.bind(*params)
        res = await stmt.all()
        if not _result_ok(res):
            raise D1BatchError(f"D1 read failed: {_result_error(res)}")
        results = _result_results(res)
        meta = _result_meta(res)
        rows_read = _meta_int(meta, "rows_read")
        record_db(
            queries=1,
            roundtrips=1,
            rows_read=len(results) if rows_read is None else rows_read,
        )
        return Rows([_row_to_dict(r) for r in results], rowcount=len(results))

    async def execute(self, sql: str, params: tuple = ()) -> Rows:
        global _primary_circuit_until
        if _is_read(sql):
            try:
                return await self._run_read_once(self._db, sql, params)
            except Exception as sys_exc:
                # If a primary-pinned read fails transiently, fall back to read
                # replica or optional secondary DR D1 binding instead of crashing reads.
                if self._constraint == "first-primary":
                    _primary_circuit_until = time.monotonic() + _PRIMARY_CIRCUIT_COOLDOWN_S
                    replica_handle = self._open_handle(self._raw_db, "first-unconstrained")
                    if replica_handle is not None and replica_handle is not self._db:
                        self._db = replica_handle
                        self.consistency_mode = "replica-fallback"
                        try:
                            return await self._run_read_once(replica_handle, sql, params)
                        except Exception:
                            pass
                if self._fallback_db is not None:
                    dr_handle = self._open_handle(self._fallback_db, "first-unconstrained")
                    if dr_handle is not None:
                        self._db = dr_handle
                        self.consistency_mode = "replica-fallback"
                        return await self._run_read_once(dr_handle, sql, params)
                if is_overload_error(sys_exc):
                    self.shed_class = "d1-overload"
                raise

        stmt = self._db.prepare(sql)
        if params:
            stmt = stmt.bind(*params)
        try:
            res = await stmt.run()
        except Exception as write_exc:
            if is_overload_error(write_exc):
                self.shed_class = "d1-overload"
            raise
        if not _result_ok(res):
            err_msg = _result_error(res)
            if is_overload_error(err_msg):
                self.shed_class = "d1-overload"
            raise D1BatchError(f"D1 write failed: {err_msg}")
        self.wrote = True
        meta = _result_meta(res)
        changes = _meta_int(meta, "changes")
        rows_written = _meta_int(meta, "rows_written")
        record_db(
            queries=1,
            roundtrips=1,
            rows_read=_meta_int(meta, "rows_read") or 0,
            rows_written=(changes or 0) if rows_written is None else rows_written,
        )
        return Rows([], rowcount=changes or 0)

    async def batch(self, statements: list[tuple[str, tuple]]) -> list[Rows]:
        """Execute multiple SQL statements in a single network round trip via D1 batch."""
        if not statements:
            return []
        stmts = []
        for sql, params in statements:
            stmt = self._db.prepare(sql)
            if params:
                stmt = stmt.bind(*params)
            stmts.append(stmt)
        res_list = list(await self._db.batch(stmts) or [])
        if len(res_list) != len(statements):
            raise D1BatchError(
                f"D1 batch returned {len(res_list)} results for {len(statements)} statements"
            )
        for index, res in enumerate(res_list):
            if not _result_ok(res):
                err_msg = _result_error(res)
                if is_overload_error(err_msg):
                    self.shed_class = "d1-overload"
                raise D1BatchError(
                    f"D1 batch statement {index} failed: {err_msg}"
                )
        out = []
        rows_read = 0
        rows_written = 0
        for (sql, _), res in zip(statements, res_list):
            meta = _result_meta(res)
            if _is_read(sql):
                results = _result_results(res)
                meta_read = _meta_int(meta, "rows_read")
                rows_read += len(results) if meta_read is None else meta_read
                out.append(Rows([_row_to_dict(r) for r in results], rowcount=len(results)))
            else:
                changes = _meta_int(meta, "changes")
                meta_written = _meta_int(meta, "rows_written")
                rows_written += (
                    (changes or 0) if meta_written is None else meta_written
                )
                out.append(Rows([], rowcount=changes or 0))
                self.wrote = True
        record_db(
            queries=len(statements),
            roundtrips=1,
            rows_read=rows_read,
            rows_written=rows_written,
        )
        return out

    def commit(self) -> None:
        """No-op: D1 auto-commits every statement (see ADR T2 caveat)."""

    def rollback(self) -> None:
        """No-op: nothing to roll back on D1 (same caveat)."""


class AsyncSqliteConn:
    """Async-shaped wrapper over a stdlib sqlite3 connection (local/tests)."""

    def __init__(self, conn: sqlite3.Connection):
        self._conn = conn
        self.wrote = False
        self.shed_class: str | None = None

    async def execute(self, sql: str, params: tuple = ()) -> Rows:
        cur = self._conn.execute(sql, params)
        rows = [dict(r) for r in cur.fetchall()]
        count = cur.rowcount if cur.rowcount and cur.rowcount >= 0 else len(rows)
        if _is_read(sql):
            record_db(queries=1, roundtrips=1, rows_read=len(rows))
        else:
            self.wrote = True
            record_db(
                queries=1,
                roundtrips=1,
                rows_written=count if cur.rowcount and cur.rowcount >= 0 else 0,
            )
        return Rows(rows, rowcount=count)

    async def batch(self, statements: list[tuple[str, tuple]]) -> list[Rows]:
        """All-or-nothing sqlite batch (matches D1's transaction contract)."""
        if not statements:
            return []
        started = not self._conn.in_transaction
        if started:
            self._conn.execute("BEGIN IMMEDIATE")
        out = []
        rows_read = 0
        rows_written = 0
        try:
            for sql, params in statements:
                cur = self._conn.execute(sql, params)
                rows = [dict(r) for r in cur.fetchall()]
                count = cur.rowcount if cur.rowcount and cur.rowcount >= 0 else len(rows)
                if _is_read(sql):
                    rows_read += len(rows)
                else:
                    self.wrote = True
                    if cur.rowcount and cur.rowcount >= 0:
                        rows_written += cur.rowcount
                out.append(Rows(rows, rowcount=count))
        except Exception:
            self._conn.rollback()
            raise
        record_db(
            queries=len(statements),
            roundtrips=1,
            rows_read=rows_read,
            rows_written=rows_written,
        )
        return out

    def executescript(self, sql: str) -> None:
        """Setup escape hatch (migrations in tests); never used by repos."""
        self._conn.executescript(sql)
        self._conn.commit()

    def commit(self) -> None:
        self._conn.commit()

    def rollback(self) -> None:
        self._conn.rollback()
