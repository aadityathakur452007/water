# 05 — Live-tracking load & circuit breaker: protect D1, tell the truth

## Load shape today (why tracking is not the D1 problem)

- Rider sends fixes over WebSocket to `TrackingShardDO` (≤2 shards today);
  the DO holds hot state in memory/SQLite and coalesces to D1 via `alarm()`
  at ≥30 s (`tracking_shard.py:215,381-382,641-657`). Viewers get
  snapshot-on-attach + deltas over WS; HTTP snapshot is the fallback.
- So a rider moving every 10 s costs ~0 D1 writes; D1 sees one coalesced
  flush per shard per ≥30 s. This is the correct cache tier (ADR-343:
  DO hot state is the cache tier; KV-for-GPS was rejected).
- Existing breakers: D1 primary-read circuit (`db_d1.py:35,160,210`,
  15 s-style cooldown → replica/stale), gateway breaker v2 with
  half-open probes (ADR-327), `D1_OVERLOADED` 503 + `X-Shed-Class` header.

## What is missing (the owner's ask)

A **tracking-specific shed**: when the tracking path (DO fan-out, WS edge, or
D1 flush) is overloaded, stop amplifying *viewer* work first, tell every
surface the truth, and never let tracking pressure touch deliveries, OTP or
money paths. Priority order (ADR-343, adopted):

1. **Never shed:** rider ingest (fix accepted, buffered server-side/in DO).
2. **Coalesce:** viewer deltas thinned to latest-per-rider (already the DO
   model; under shed, broadcast at most 1 delta/rider/15 s).
3. **Shed first:** snapshot HTTP polls and new WS attaches get a typed
   busy response; existing sockets keep receiving thinned deltas.
4. **Shed routing next:** OSRM proxy (Q4-A) cache serves last geometry;
   fresh route computation pauses — rider map keeps pins/list (P1 design).

## Circuit-breaker behaviour (per surface)

| Surface | Normal | Breaker open (shed) | Copy shown (no `!`, no codes) |
|---|---|---|---|
| Rider app | WS live, fixes flush | Keeps/GPS buffers locally; send backoff 5→15→60 s; UI pill "Location saved on phone, will send when server is free" | Success tone on buffered count ("12 fixes saved on this phone") — reassurance, not error theatre |
| Customer tracking | Live pin moves | Pin freezes at last fix with age chip | "Live location paused — server is busy. Rider is on the way · Last seen 3 min ago" |
| Vendor fleet | Live pins + route | Pins age-grey; route line stays (geometry is cached, not live) | "Fleet updates paused · Showing last known positions from 4 min ago" |
| Admin live | Live fleet | Same stale treatment fleet-wide | KPI strip shows "Live paused" state, not fake-live counts |

Rules:
- **Never fake live.** A frozen pin always carries its age. Freshness
  thresholds already exist server-side (stale 120 s / offline 300 s config,
  ADR-345) — shed states reuse them plus a distinct "paused" reason so
  support can tell overload apart from a rider pocketing his phone.
- **Breaker signals:** DO-internal shed flag set when fan-out queue/lag or
  flush failures cross config thresholds; D1 flush failure already retries
  on next alarm (`tracking_shard.py:656-657`). Gateway passes
  `Retry-After` through; rider honours it with jittered backoff.
- **Half-open:** one probe attach per window; on success, deltas resume at
  full cadence. No thundering herd on recovery (jitter per rider via the
  existing seq/session spread).
- **Deliveries unaffected:** PoD/OTP/money endpoints are separate surfaces
  (`water-rider`/`water-ops`); tracking shed must never 503 them. This is
  a test: shed-on ⇒ rider still completes a stop.

## Success & error messaging (owner's "proper success and proper error")

State machine for the tracking pill/card (extends existing
`RiderTrackingState`, `tracking_state.dart`):

- `transmitting` — "Sharing live location" (success tint, quiet).
- `bufferedWhilePaused` (new) — "Server busy · 14 locations saved on this
  phone" (info tint, count tabular). Fixes auto-flush oldest-first.
- `pausedServerBusy` viewer-side — "Live location paused · Rider is on
  the way · Last seen 3 min ago" (warning tint, no red alarm — the rider
  is fine, the server is busy).
- `stale`/`offline` — existing copy, unchanged thresholds.
- Every error names the next action ("Will retry automatically") instead
  of a status code. Raw codes stay in logs/headers (`X-Shed-Class`,
  `Retry-After`), never in rider-facing text (repo law, ADR-302).

## Verification (when built)

- Backend: shed-flag unit tests (polls shed, ingest kept, deltas thinned),
  flush coalescing count assertion, PoD unaffected under shed.
- Rider widget/unit: backoff honours Retry-After, buffer cap + drop-oldest,
  pill copy per state in light+dark.
- Load sanity: 100-rider synthetic fan-out stays exact (method from
  ADR-345 hub test); D1 writes stay ~1 flush/shard/30 s under shed.
