# Implementation Plan — Worker Auto-Healing (branch `062-worker-auto-healing`)

Spec: `spec.md` (approved 2026-12-26). Free plan. No money-path behavior changes.

## Tasks

- [x] **T1 — Gateway breaker v2** (`workers/api/src/entry_gateway.py`): exponential backoff (20s→120s cap), half-open single-probe, shared KV transition state (`health:{binding}`, write-on-change only, deduped read-before-write, 2s L1 poll), D1-overload shed counting (`X-Shed-Class` responses never trip/retry across bindings — shared DB), write-shed `503 D1_OVERLOADED` after 10 overload hits/10s. Add `PRICING_CACHE` KV binding to 3 gateway configs; cron `*/5` + `scheduled()` health monitor (transition writes only) on `water-gateway` only.
- [x] **T2 — D1 overload contract** (`db_d1.py`, `core/errors.py`, `api/deps.py`): `is_overload_error()` classifier; `D1Conn.shed_class="d1-overload"` on terminal overload failures; unhandled handler maps overload → `503 D1_OVERLOADED` + `Retry-After: 5`; trace middleware emits `X-Shed-Class` header.
- [x] **T3 — Notify queue slice** (`services/realtime_notify.py`, `entry.py`, wrangler configs): refactor DO delivery into `deliver_sync_payload()`; `emit_sync_signal` prefers `NOTIFY_QUEUE.send()` when bound (fallback = direct DO, local/tests unchanged); `water` becomes sole consumer (`queue()` handler, per-message ack/retry); create queues `shodasha-notify-dispatch` + `shodasha-notify-dlq` (retries 10 → DLQ); producer bindings on all surface configs (incl. standbys), consumer config on `wrangler.jsonc` only.
- [x] **T4 — Tests**: gateway backoff/half-open/shared-state dedupe/overload-shed unit tests (new `tests/test_worker_auto_healing.py`); overload handler mapping test; notify queue-preference test. Full `uv run pytest -q` green (`679 passed, 1 skipped`).
- [x] **T5 — Deploy + verify**: queues created → surfaces + gateways deployed 2026-12-26 → `wrangler queues info` shows 9 producers / 1 consumer (`water`) → gateway `/gateway/health` v2 fields live, catalog 200, unauth 401, temp-session vendor-create 201 repro (targeted cleanup). Version ids recorded in ADR-327.
- [x] **T6 — Context sync + commit/push** branch `062` (no merge to `main` without owner say-so).

## Deferred within Phase 2 (follow-up tasks, spec remains source of truth)

- `rollup-batch` queue (delta writes currently inside PoD txns — needs outbox-style refactor, separate slice).
- `scheduler-jobs` queue fan-out (cron remains single-writer in `water`).
- Admin DLQ viewer page; Analytics Engine counters (Phase 0 uses persisted Workers Logs structured events instead — zero new bindings, Free-safe).

## Phase 0 baseline (recorded at deploy time)

- Plan: Workers Free. Requests/day, D1 size, KV usage: from Cloudflare dashboard at deploy; recorded in `context/progress-tracker.md` ADR entry.
- Existing counters reused: gateway `/gateway/health` `open_circuits`, trace-middleware JSON logs (`http_request` events with status/db counters), `wrangler tail` for drills.
