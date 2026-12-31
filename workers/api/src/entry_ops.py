"""Cloudflare Workers entrypoint — vendor + rider surface (`water-ops`).

Same fetch bridge and env pinning as ``entry.py``, minus the cron handler:
subscription/reminder jobs run only on ``water`` so they cannot double-run.
"""

import gc
from workers import WorkerEntrypoint

from app.api.ws_edge import maybe_handle_ws_upgrade
from app.core.worker_env import set_worker_env
from app.factory import create_app

app = create_app("ops", expose_docs=False)
_REQ_COUNT = 0


class Default(WorkerEntrypoint):
    async def fetch(self, request):
        global _REQ_COUNT
        set_worker_env(self.env)
        ws_resp = await maybe_handle_ws_upgrade(request, self.env, surface="ops")
        if ws_resp is not None:
            return ws_resp
        from workers import asgi

        try:
            return await asgi.fetch(app, request.js_object, self.env)
        finally:
            _REQ_COUNT += 1
            gc.collect(1 if (_REQ_COUNT & 15) == 0 else 0)
