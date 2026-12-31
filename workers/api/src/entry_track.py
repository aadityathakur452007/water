"""Cloudflare Workers entrypoint — dedicated Live Tracking & TrackingShardDO (`water-track`)."""

import gc
from workers import WorkerEntrypoint

from app.api.ws_edge import maybe_handle_ws_upgrade
from app.core.worker_env import set_worker_env
from app.durable_objects.tracking_shard import TrackingShardDO
from app.factory import create_app

app = create_app("track", expose_docs=False)
_REQ_COUNT = 0

__all__ = ["Default", "TrackingShardDO"]


class Default(WorkerEntrypoint):
    async def fetch(self, request):
        global _REQ_COUNT
        set_worker_env(self.env)
        ws_resp = await maybe_handle_ws_upgrade(request, self.env, surface="track")
        if ws_resp is not None:
            return ws_resp
        from workers import asgi

        try:
            return await asgi.fetch(app, request.js_object, self.env)
        finally:
            _REQ_COUNT += 1
            gc.collect(1 if (_REQ_COUNT & 15) == 0 else 0)
