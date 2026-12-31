# 08 — Frontend↔backend matching, DB optimization, app optimization

Principle: every pixel on every surface traces to one endpoint, one query
shape, one cache/breaker rule. No surface polls what a socket already pushes,
and no endpoint returns another role's rows "to filter on the client".

## Feature → surface → endpoint → cost map

| Feature | Rider app | Vendor app | Admin web | Customer app | Backend cost |
|---|---|---|---|---|---|
| Live rider puck | Sends (isolate) | WS deltas, own fleet | WS deltas, all | WS deltas, own order only | DO memory; D1 flush ≥30 s coalesced |
| Route stops sequence | `GET /v1/rider/routes/today` (own) | Existing route screens (own vendor) | Fleet/order views | — (count only) | Rider route is the already-batched read (ADR-283 budget) |
| Road geometry + leg dist/ETA | New proxy route (P1) | Same proxy response, selected rider | Same, later slice | **Trimmed segment to own stop only** | 1 OSRM call per route revision, cached; shed-first under breaker |
| Auto-optimize order | Map follows result | Sees resulting seq | Sees resulting seq | `stops_ahead` recomputed server-side | OSRM Trip on revision change only; `seq` persisted in 1 txn |
| Off-route reroute | Rider-local detection → proxy (debounced) | Sees new line via shared geometry | Same | Segment updates rider→own stop | ≤1 in-flight per rider, backoff |
| Overload paused state | Buffer count pill | Age chips on pins | "Live paused" KPI state | Age chip on pin | DO shed flag; polls shed first (`05`) |

## Database optimization (what exists, what P1 adds)

Already sound — keep, don't churn:
- Tracking hot state in DO; D1 writes coalesced by `alarm()` (≥30 s) —
  fixes never write per-ping (`tracking_shard.py:641-657`).
- Customer tracking context is **one JOIN** with owner predicate
  (`tracking_repo.py:400-412`); admin fleet snapshot is single-query,
  index-backed, zero full scans (ADR-288); rider route is batch-loaded
  (ADR-283). Indexes `idx_stops_route_rider_status` / `idx_stops_rider_route_seq`
  exist (migration 041) covering the `stops_ahead` subquery shape
  (`order_service.py:454-455`) — re-verify with EXPLAIN during P1, don't add blind indexes.
- Config/policy reads are memo-cached (30 s); eligibility is evaluated once
  per WS connect; HTTP-fallback pings re-evaluate — acceptable because
  fallback is the rare path, but P1 adds a ≤10 s per-rider memo to be safe.

P1 additions (minimal):
- Routing proxy cache keyed by `(route_revision, stop_ids_hash, rounded_origin)`
  in the existing epoch/memo cache tier — geometry is revision-scoped, so a
  cache hit serves rider+vendor+admin identically with zero OSRM calls.
- Auto-optimize persists `seq` updates in one transaction per revision
  (expand-only, no new columns) so every surface counts stops the same way.
- No new tables for maps. `rider_live_status` already carries latest fix;
  history remains out of scope (ADR-345 P2).

## App optimization (per surface)

- **Rider (new map):** reuse vendor/customer patterns — persistent
  `MapController`, `BuiltInMapCachingProvider` (200 MB / 7-day), tiles by
  brightness with one `TileLayer` swap, camera moves only on state changes
  (open, next-stop advance, follow toggle) — never per GPS fix. Reroute is
  single-flight + backoff. GPS stream already lives in the foreground
  isolate with distance filtering; the map reads it, adds no polling.
  **Gate: rider arm64 APK ≤ 22,000,000 B** after adding flutter_map.
- **Vendor:** map already `RepaintBoundary`-wrapped with a persistent
  controller (`fleet_map_sheet.dart:327-349`); route layers render from the
  snapshot/geometry revision, not per-delta rebuilds. WS-first with
  stretched HTTP fallback (180 s mobile) already in place (ADR-317).
- **Customer:** keep the small tracking card; segment geometry replaces the
  straight dashed line; no stop list UI added (privacy + calm).
- **Admin web:** MapLibre clustering already handles fleet scale; route
  layer is one more GeoJSON source update on revision change, not per-ping.
- All surfaces: tabular figures for distance/ETA/counts (no digit jitter),
  solid (not glass) cards over bright maps for outdoor legibility,
  `disableAnimations` gates on every motion (repo law).

## Motion rules per surface (animate skill, applied)

- Frequency gate: puck/card motion seen all shift ⇒ near-imperceptible or
  none; purpose must be spatial consistency or state indication.
- Allowed: puck glide between fixes, camera glide on next-stop change,
  card advance on completion, check pop once. Curves: repo ease-out only;
  durations 140–300 ms; transform/opacity only; never scale(0), never
  keyframed toasts, never layout properties.
- Banned here: radar sweeps, pulsing pins, glowing route lines, bouncy
  camera zooms, staggered list fly-ins on every refresh, 3D tilt theatre.

## Failure accounting (research summary — see also `09`)

- External research: 4 search threads; ~16 sources read/cited in `02`
  (OSRM docs, pub.dev package pages ×3, Fleetbase docs ×3, VROOM, OwnTracks,
  android.com ×4 guidance pages, OSM tile policy, CARTO terms, flutter_map docs).
- Product failures confirmed in current code: **8** (P1–P8, `01`).
- RBAC hardening gaps found this round: **4** (G1–G4, `07`) + 1 watch item.
- Questions asked to owner: **6** in round 1 — 6 answered (5 recommended
  accepted, 1 override: silent auto-optimize with guardrails).
