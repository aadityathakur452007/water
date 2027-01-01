"""PII-free operational error alerts (500s, D1 overload, breaker trips).

Best-effort, rate-capped (once per 5 min per event+target), zero PII/secrets:
only sends environment, event name, route template, trace_id, and short code.
Configured via worker secrets/vars:
  - ALERT_RESEND_API_KEY (+ ALERT_FROM_EMAIL, ALERT_TO_EMAIL) -> Resend email
  - ALERT_WEBHOOK_URL (+ optional ALERT_WEBHOOK_TOKEN) -> Slack/Discord/relay
"""

from __future__ import annotations

import json
import logging
import time

import httpx

from app.core.worker_env import env_get

log = logging.getLogger(__name__)

_COOLDOWN_S = 300.0
_last_sent: dict[str, float] = {}
DEFAULT_ALERT_TO = "admin@shodasha.kz.ci"
DEFAULT_ALERT_FROM = "alerts@shodasha.kz.ci"


def reset_alert_cooldown() -> None:  # tests only
    _last_sent.clear()


def _should_send(event: str, target: str, now: float | None = None) -> bool:
    ts = now if now is not None else time.monotonic()
    key = f"{event}:{target}"
    prev = _last_sent.get(key)
    if prev is not None and ts - prev < _COOLDOWN_S:
        return False
    if len(_last_sent) > 256:
        _last_sent.clear()
    _last_sent[key] = ts
    return True


def build_alert_payload(
    *,
    event: str,
    target: str,
    detail: str,
    trace_id: str = "",
) -> dict[str, str]:
    app_env = (env_get("APP_ENV") or "local").strip()[:24]
    to_addr = (env_get("ALERT_TO_EMAIL") or DEFAULT_ALERT_TO).strip()
    from_addr = (env_get("ALERT_FROM_EMAIL") or DEFAULT_ALERT_FROM).strip()
    subject = f"[Shodasha {app_env}] {event}: {target}"[:160]
    text = (
        f"Environment: {app_env}\n"
        f"Event: {event}\n"
        f"Target: {target}\n"
        f"Detail: {detail[:200]}\n"
        f"Trace ID: {trace_id[:64]}"
    )
    return {
        "env": app_env,
        "event": event,
        "target": target,
        "detail": detail[:200],
        "trace_id": trace_id[:64],
        "to": to_addr,
        "from": from_addr,
        "subject": subject,
        "text": text,
        "content": text,
    }


async def send_ops_alert(
    *,
    event: str,
    target: str,
    detail: str,
    trace_id: str = "",
) -> bool:
    """Send a PII-free operational alert when configured; never raises."""
    resend_key = (env_get("ALERT_RESEND_API_KEY") or "").strip()
    webhook_url = (env_get("ALERT_WEBHOOK_URL") or "").strip()
    if not resend_key and not webhook_url:
        return False
    if not _should_send(event, target):
        return False

    payload = build_alert_payload(
        event=event,
        target=target,
        detail=detail,
        trace_id=trace_id,
    )
    sent = False
    try:
        async with httpx.AsyncClient(timeout=4.0) as client:
            if resend_key:
                resp = await client.post(
                    "https://api.resend.com/emails",
                    headers={
                        "Authorization": f"Bearer {resend_key}",
                        "Content-Type": "application/json",
                    },
                    json={
                        "from": payload["from"],
                        "to": [payload["to"]],
                        "subject": payload["subject"],
                        "text": payload["text"],
                    },
                )
                sent = sent or (200 <= resp.status_code < 300)
            if webhook_url:
                headers = {"Content-Type": "application/json"}
                token = (env_get("ALERT_WEBHOOK_TOKEN") or "").strip()
                if token:
                    headers["Authorization"] = f"Bearer {token}"
                resp = await client.post(
                    webhook_url,
                    headers=headers,
                    content=json.dumps(payload),
                )
                sent = sent or (200 <= resp.status_code < 300)
    except Exception:  # noqa: BLE001 — alerting must never crash request handling
        log.debug("ops_alert send failed event=%s target=%s", event, target)
    return sent
