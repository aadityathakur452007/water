"""Shared FastAPI dependencies: settings, trace middleware, db session."""

from collections.abc import Iterator
from functools import lru_cache
import hashlib
from time import perf_counter

from fastapi import Request

from app.core.config import Settings
from app.core.errors import TRACE_HEADER, safe_trace_id
from app.core.observability import (
    elapsed_ms,
    log_request,
    reset_metrics,
    start_metrics,
)


def _bearer_fingerprint(request: Request) -> str | None:
    auth = (request.headers.get("authorization") or "").strip()
    if auth.lower().startswith("bearer "):
        tok = auth[7:].strip()
        if tok:
            return hashlib.sha256(tok.encode()).hexdigest()[:16]
    cookie_tok = (request.cookies.get("sh_session") or "").strip()
    if cookie_tok:
        return hashlib.sha256(cookie_tok.encode()).hexdigest()[:16]
    return None


@lru_cache
def get_settings() -> Settings:
    return Settings()


async def trace_middleware(request: Request, call_next):
    """Outermost request middleware: sanitize trace id, propagate D1 bookmark, log."""
    trace_id = safe_trace_id(request.headers.get(TRACE_HEADER))
    request.state.trace_id = trace_id
    metrics, token = start_metrics()
    started = perf_counter()
    status_code = 500
    try:
        response = await call_next(request)
        status_code = response.status_code
        response.headers[TRACE_HEADER] = trace_id
        db_conn = getattr(request.state, "db_conn", None)
        if db_conn is not None and hasattr(db_conn, "get_bookmark"):
            bm = db_conn.get_bookmark()
            if bm:
                response.headers["X-D1-Bookmark"] = bm
        if status_code < 500 and (
            (request.method or "GET").upper() not in ("GET", "HEAD", "OPTIONS")
            or bool(getattr(db_conn, "wrote", False))
        ):
            fp = _bearer_fingerprint(request)
            if fp:
                from app.core.edge_cache import mark_local_write_fence, mark_write_fence  # noqa: PLC0415

                mark_local_write_fence(f"actor_fp:{fp}", ttl_s=15.0)
                path = request.url.path
                if path.startswith(("/v1/admin/", "/v1/vendor/customers", "/v1/addresses")):
                    env = request.scope.get("env")
                    await mark_write_fence(f"actor_fp:{fp}", ttl_s=15.0, env=env)
        freshness = getattr(request.state, "data_freshness", None) or (
            getattr(db_conn, "consistency_mode", None) if db_conn is not None else None
        )
        if freshness:
            response.headers["X-DB-Consistency"] = str(freshness)
        shed_class = getattr(db_conn, "shed_class", None) if db_conn is not None else None
        if shed_class:
            response.headers["X-Shed-Class"] = str(shed_class)
        return response
    finally:
        try:
            log_request(
                request,
                status_code=status_code,
                duration_ms=elapsed_ms(started),
                metrics=metrics,
                trace_id=trace_id,
            )
        except Exception:  # noqa: BLE001 - never break the request path
            pass
        reset_metrics(token)


def get_db() -> Iterator:
    # B3 owns app.db. Lazy import so slice-1 health tests pass before db.py lands.
    from app.db import get_connection  # noqa: PLC0415

    if _TEST_CONNECTION is not None:
        yield _TEST_CONNECTION
        return
    yield get_connection()


_TEST_CONNECTION = None


def set_test_connection(conn) -> None:
    """Test hook (integrator-added for C1): route get_db to an in-memory DB."""
    global _TEST_CONNECTION
    _TEST_CONNECTION = conn


async def get_db_conn(request: Request):
    """D1 session-aware connection selector with Read-Your-Writes routing.

    - Mutating requests and requests within an active actor/pricing write fence
      use ``withSession("first-primary")`` so writes and immediate post-write
      reads never hit a lagging replica.
    - Normal reads honor the client's ``X-D1-Bookmark`` (or ``first-unconstrained``)
      to route across nearest D1 read replicas while keeping sequential consistency.
    - Local dev / pytest fall back to ``AsyncSqliteConn`` identically.
    """
    from app.core.edge_cache import has_write_fence  # noqa: PLC0415
    from app.core.worker_env import current_env  # noqa: PLC0415
    from app.db import get_d1, get_pooled_connection  # noqa: PLC0415
    from app.db_d1 import AsyncSqliteConn, D1Conn  # noqa: PLC0415

    existing = getattr(request.state, "db_conn", None)
    if existing is not None:
        return existing

    if isinstance(_TEST_CONNECTION, (D1Conn, AsyncSqliteConn)):
        return _TEST_CONNECTION
    if _TEST_CONNECTION is not None:
        return AsyncSqliteConn(_TEST_CONNECTION)

    env = request.scope.get("env") or current_env()
    binding = get_d1(env)
    if binding is not None:
        method = (request.method or "GET").upper()
        fp = _bearer_fingerprint(request)
        fenced = False
        if method in ("GET", "HEAD", "OPTIONS"):
            subjects = ["pricing:global"]
            if fp:
                subjects.append(f"actor_fp:{fp}")
            fenced = await has_write_fence(*subjects, env=env)
        if (
            method not in ("GET", "HEAD", "OPTIONS")
            or request.headers.get("x-read-fresh") == "1"
            or fenced
        ):
            constraint = "first-primary"
        else:
            bookmark = (request.headers.get("x-d1-bookmark") or "").strip()
            constraint = bookmark if bookmark else "first-unconstrained"
        fallback_binding = getattr(env, "DB_DR", None)
        conn = D1Conn(
            binding,
            session_constraint=constraint,
            fallback_binding=fallback_binding,
        )
        request.state.db_conn = conn
        return conn
    conn = AsyncSqliteConn(get_pooled_connection())
    request.state.db_conn = conn
    return conn
