"""Cloudflare Workers entrypoint — customer surface (`water`) + cron.

Local dev and pytest keep using ``app.main:create_app()`` on uvicorn +
sqlite, untouched. Shape mirrors the official FastAPI + cron examples
(cloudflare/python-workers-examples): a ``Default`` entrypoint whose
``fetch`` bridges into FastAPI via the Workers ASGI server, with the
worker env (D1 binding, vars, secrets) passed through so request handlers
can reach it at ``request.scope["env"]``.
"""

import gc
from workers import WorkerEntrypoint

from app.core.worker_env import set_worker_env
from app.factory import create_app

app = create_app("customer", expose_docs=False)
_REQ_COUNT = 0


class Default(WorkerEntrypoint):
    async def fetch(self, request):
        global _REQ_COUNT
        # Pin the request env (vars/secrets/bindings) for this request —
        # readers via app.core.worker_env.env_get. os.environ is empty on
        # Workers, so without this every env lookup returns None in prod.
        set_worker_env(self.env)
        from app.api.ws_edge import maybe_handle_ws_upgrade

        ws_resp = await maybe_handle_ws_upgrade(request, self.env, surface="customer")
        if ws_resp is not None:
            return ws_resp

        from workers import asgi

        try:
            return await asgi.fetch(app, request.js_object, self.env)
        finally:
            _REQ_COUNT += 1
            gc.collect(1 if (_REQ_COUNT & 15) == 0 else 0)

    async def scheduled(self, controller, env, ctx):
        # The runtime hands ``scheduled`` the env as an argument, but it arrives
        # as None in production (verified via ``wrangler tail``: AttributeError
        # on ``env.DB``). The entrypoint instance always carries the bindings,
        # so prefer ``self.env`` and keep the argument only as a fallback.
        env = getattr(self, "env", None) or env
        set_worker_env(env)
        # Real tick: due subscriptions, reminders, retention purges. Errors
        # propagate so Cloudflare marks the invocation failed (and retries).
        from app.db_d1 import D1Conn
        from app.jobs.scheduler import cron_tick

        summary = await cron_tick(D1Conn(env.DB))
        try:
            print(f"water: cron tick {summary}")
        finally:
            gc.collect(1)
        return summary

    async def queue(self, batch):
        """Notify-dispatch consumer (ADR-327): deliver queued sync signals to
        TrackingShardDOs. At-least-once; delivery is coalesced/idempotent."""
        set_worker_env(self.env)
        from app.services.realtime_notify import deliver_sync_payload

        for msg in getattr(batch, "messages", []) or []:
            body = getattr(msg, "body", None)
            try:
                if isinstance(body, str):
                    import json as _json  # noqa: PLC0415

                    body = _json.loads(body)
                if isinstance(body, dict):
                    await deliver_sync_payload(self.env, body)
                ack = getattr(msg, "ack", None)
                if callable(ack):
                    ack()
            except Exception:
                attempts = int(getattr(msg, "attempts", 1) or 1)
                retry = getattr(msg, "retry", None)
                if callable(retry) and attempts < 5:
                    try:
                        retry()
                        continue
                    except Exception:
                        pass
                ack = getattr(msg, "ack", None)
                if callable(ack):
                    ack()
                print(f"water: notify queue drop after {attempts} attempts")
