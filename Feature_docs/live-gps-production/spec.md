# Live GPS Production — Gap Analysis & Spec

- **Status:** APPROVED TO BUILD 2026-12-26 ("right the speck and build it step by step"). Earlier partial edits were reverted when owner corrected to analysis-only; that halt is lifted by this instruction. Implementation follows §4 P0+P1 as refined by §8/§9. Decisions adopted: **D-L1** event-primary lifecycle + wide IST guardrail (05:00–22:00 default, grace unchanged), **D-L2** soft prompt (dismiss visible/flagged) + locked-once-started (no manual GPS off while pending stops; server 409), **D-L3** per-session seq (`session_id` scopes seq baseline), **D-L4** track standby config created (deploy stays under gradual pipeline). P2 (history/ETA/geofence) NOT in this build.
- **Date:** 2026-12-26
- **Branch:** `064-live-gps-production` (off `063-safe-deployment` tip `267ab08`)
- **Skills loaded:** `caveman` (voice), `ast-context` (surgical extraction), `find-skills` (Fleetbase research), `investigate-first` (evidence-ranked diagnosis; rule applied: no edit until one credible mechanism explains evidence — several proven below by execution)
- **Owner complaint:** "rider GPS system is dummy only; make it production-ready with real coordinates working across vendor and admin."

---

## 1. Verdict (evidence-ranked)

The GPS stack is **real by design** (ADR-287, 2026-12-16: `TrackingShardDO` + Hibernation WS + D1 `rider_live_status` + rider `Geolocator` stream + vendor `flutter_map` + admin MapLibre). It is **effectively dummy in production** because of contract breaks between the rider app and backend, plus one dead consumer path. Ranked by evidence strength:

| # | Defect | Evidence | Effect |
|---|--------|----------|--------|
| D1 | **Backend rejects real rider payloads.** Stationary Android reports `heading=-1`/`speed<0`; rider Dart sends `heading_deg: null`, `speed_mps: null` (`tracking_service.dart:462-463`). Backend `LocationPingIn` declares non-optional `float` (`tracking_service.py:52-53`). | Proven by execution 2026-12-26: `null-heading REJECTED`, `null-speed REJECTED` (pydantic v2) | Every stationary ping dropped. Rider standing still (most of delivery time) never appears live. |
| D2 | **HTTP-fallback pings always rejected.** Dart sends `connectivity: 'http_fallback'` (no WS) and `'reconnected'` (buffered restore) (`tracking_service.dart:467,638`). Backend pattern allows only `online\|reconnecting\|buffered` (`tracking_service.py:56`). | Proven by execution: both `REJECTED` | WS-down fallback path dead. Points buffer locally, then rejected on restore too. Total silent loss. |
| D3 | **WS failures silent on rider.** Server rejects ping → DO sends `{"type":"error","code":"INVALID_FRAME"}` (`tracking_shard.py:432-433`). Rider listener handles only `type == 'sync'` (`tracking_service.dart:616`); `_transmitOrBuffer` treats `sock.add()` success as delivered and already advanced `_lastTransmitAt`/seq (`:453-509`). | Code read | No retry, no buffer, no UI warning. Looks live on rider phone, empty on vendor/admin. Worst failure mode: invisible. |
| D4 | **Vendor WS deltas never applied.** DO broadcasts `{"type":"rider_location","rider":{...}}` (`tracking_shard.py:247`). Admin parses that shape correctly (`use-live-fleet.ts:179`). Vendor controller expects `type == 'location'` with flat `ev['lat']` fields (`tracking_controller.dart:205,236-267`) — no such message exists. Poll timer is cancelled once WS connects (`:175`), so vendor map freezes at connect-time snapshot until socket drops. | Code read, both sides | Vendor "live" map static/dummy. Poll fallback (20s) only runs when WS is down — exactly backwards. |
| D5 | **`TRACK_WS_ORIGIN` missing in 9 of 13 worker configs.** Present only in `wrangler.jsonc`, `wrangler.standby.jsonc`, `wrangler.admin*.jsonc`. Rider/vendor tickets are minted by `water-rider`/`water-vendor` workers → `ws_origin: ""` → apps fall back to gateway base URL for WS (`api_client.dart:449-468`). Gateway forwards via service binding; WS upgrade through binding to track worker is unproven in prod. | `rg TRACK_WS_ORIGIN workers/api -g wrangler*.jsonc` | Rider WS likely never connects direct to `water-track`; combined with D2, both transports broken → zero pings. Needs live probe to confirm which leg fails first. |
| D6 | **Admin single ticket reused across shards gets consumed.** `verify_ws_ticket` burns `jti` in per-isolate `_used_tickets` (`tracking_service.py:317-323`). Admin opens `shard_count` (default 2) sockets with one ticket sequentially in the same isolate (`use-live-fleet.ts:141-143`) → shard 1+ verify fails → falls back to bearer/cookie (absent cross-origin) → 401. | Code read | Half of admin fleet view potentially dead; depends on `shard_for_vendor` distribution. |
| D7 | **Foreground service does no location work.** `_RiderForegroundTaskHandler.onStart/onRepeatEvent` empty; `eventAction: ForegroundTaskEventAction.nothing()` (`tracking_service.dart:22-31,396`). Real GPS stream lives in main isolate (`Geolocator.getPositionStream` `:433`). Screen-off/Android may freeze main isolate; notification persists but no fixes. Manifest correctly declares `foregroundServiceType="location"` + `ACCESS_BACKGROUND_LOCATION`. | Code read | Screen-off tracking unreliable — the exact case that matters on a moving rider. |
| D8 | **Eligibility window makes testing look broken.** Tracking only when `tracking_enabled=1` AND `on_duty` AND `tracking_armed` AND ≥1 pending stop AND IST window `07:45–12:30` (+60m grace only with active stops) (`tracking_service.py:366-376`). Outside → WS 403, ping 403 `TRACKING_NOT_ELIGIBLE`. | Code read + migration 040 defaults | Any test outside morning window, or rider with no pending stops, shows "no GPS". Correct product policy, but invisible to tester. Rider UI has `blockReason`, vendor/admin show only idle/offline. |
| D9 | **Freshness race:** stationary ping interval 45s == `stale_after_s` 45s (`tracking_repo.py` defaults). Stationary rider oscillates live→stale→live. | Config defaults read | Map flicker; vendor/admin counts jump. |
| D10 | **No location history.** Only latest fix kept (`rider_live_status` + DO SQLite `rider_live_state`). DO flushes latest-dirty only (`tracking_shard.py:447-463`, alarm default 120s ignoring `tracking_d1_flush_s` config). No trail, no playback, no km travelled, no arrival detection. | Code read | Cannot audit "was rider actually there", cannot show route walked. |
| D11 | **Customer gets no coordinates by design.** `get_customer_order_tracking` returns freshness/age only, no lat/lng (`tracking_service.py:669-682`); DO `order_location` frame likewise coord-free. Donor app removed `flutter_map` in ADR-186 address redesign. | Code read | Customer app can show "rider active/idle" text only. If owner expects a map pin in customer app, that feature does not exist. → clarification Q1. |
| D12 | **Mock/demo surfaces look live.** Admin `mock-resolver.ts:113-159` serves fake Bangalore riders (`12.9784,77.6408`) when `API_MODE=mock`; emulator `is_mock` pings accepted and broadcast identically (flagged in payload, not badged distinctly in vendor/admin UI). Address save still defaults lat/lng to Bhopal center `23.2599,77.4126` (ADR-186) — delivery addresses have no real coords for ETA/geofence. | Code read | Demo coords mistaken for rider GPS; ETA-to-customer impossible until addresses carry real pins. |

**Test-suite blind spot:** `test_live_tracking.py` forces window `00:00–23:59` (`:125-126`) and never sends null heading / `http_fallback` connectivity (grep: no matches). Backend tests pass canonical payloads; the Dart payload was never contract-tested. That is why 585-test green suite coexisted with dead prod GPS.

---

## 2. Fleetbase (github.com/fleetbase/fleetbase) — what it is

Open-source modular logistics OS (AGPL-3.0 / commercial dual license; 5.2k★). Patterns only — **no code copy** (AGPL copyleft risk for a proprietary network service).

### 2.1 Technology stack (verified in repo, 2026-12-26)

| Layer | Fleetbase | Ours |
|-------|-----------|------|
| API | PHP ≥8.2, Laravel 12 + Octane on FrankenPHP; modules as Composer extensions (`fleetops-api`, `storefront-api`, `ledger-api`, `pallet-api`, `valhalla-api`, `vroom-api`, `core-api`, `customer-portal-api`, `ai`) | Python FastAPI-style on Cloudflare Workers (Pyodide), split workers + gateway |
| Database | MySQL 8 (binlog off — telematics ingest volume blew past 300GB locally, per `docker-compose.yml` comment) | D1 SQLite (single DB, edge) |
| Cache/Queue | Redis 4 (cache, queue DB 1, broadcast) + Laravel queue worker + go-crond scheduler | KV epoch cache + Queues (notify slice live, ADR-327) + cron |
| Realtime | Separate SocketCluster server (`socket/`, Node ≥22, `socketcluster-server` 17) with JWT subscription auth + signed internal publish endpoint (port 8001 internal) | `TrackingShardDO` WebSocket Hibernation + `ws_edge.py` ticket auth — equivalent role, zero extra server |
| Console | Ember.js SPA (`console/`, nginx :4200), window/tab workspace over one live map, fleetbase.config.json | TanStack Start + React 19 + MapLibre (admin), Flutter (vendor/rider/customer) |
| Routing | OSRM (`OSRM_HOST=https://router.project-osrm.org`), Valhalla extension (routing), VROOM extension (route optimization) | None. Straight-line only; rider navigates via external intent |
| Mobile | React Native apps: Navigator (driver: route to waypoint, PoD photo/signature/scan, offers, chat, inspections, offline sync), Passenger, Storefront | Flutter: rider (foreground task + Geolocator), vendor, customer |
| Extensibility | Extension registry, per-order-type activity flows, custom fields, webhooks | Hard-coded state machines in Python services |

### 2.2 Fleetbase features relevant to GPS (and our gap)

| Fleetbase feature | What it does | Ours | Gap severity |
|--------------------|--------------|------|--------------|
| Live tracking on one map | Drivers/vehicles/orders live with geofences + service zones | Admin MapLibre + vendor flutter_map exist; broken by D1–D6, not by missing UI | **P0 fix contract, UI exists** |
| Navigator driver app | Today's route, turn navigation to next waypoint with distance/time-to-go, background location, offline queue+sync | Rider: stop list + external navigate; background isolate empty (D7); offline buffer exists but restore rejected (D2) | P0/P1 |
| Telematics ingest | Continuous device/sensor feed into DB history (volume problem documented) | Latest-fix only (D10) | P2 sampled history |
| Geofences/service zones | Polygon zones, enter/exit events | Zones are pincode CSV only; no polygon, no arrival events | P2 |
| Routing (Valhalla/OSRM) | Road route polyline + ETA between waypoints | None | P2 ETA (OSRM HTTP is cheap to borrow as pattern) |
| Route optimization (VROOM) | TSP/VRP stop sequencing | Static seq by creation order | Out of scope now (YAGNI at current scale) |
| Proof of delivery | Photo/signature/scan + location | OTP + PoD lat/lng fields exist in `RiderPodIn` (`rider.py:33-34`); persistence/use in `complete_stop` to verify in P0 test | Verify, then optional distance check P2 |
| Socket auth | JWT per subscription channel + authorize endpoint | HMAC 60s single-use tickets (stronger), but D6 reuse bug | P0 fix |
| Order activity flows | Configurable stages per order type | Fixed state machine | Out of scope |

### 2.3 Borrow / do-not-borrow decision

- **Borrow patterns:** (1) driver-app background-isolate location as the primary producer; (2) one canonical realtime event shape consumed identically by all surfaces; (3) sampled location history for audit; (4) ETA via routing HTTP API; (5) geofence arrival = distance check (client-side, no polygons needed at our scale).
- **Do NOT borrow:** Laravel/MySQL/Redis/SocketCluster stack (our Workers+D1+DO already covers these roles at lower ops cost), Ember console, extension registry, VROOM optimization, telematics hardware ingest. AGPL code must not enter this repo.
- **Ponytail check:** every P0 item is a deletion/alignment fix, not new infra. No new service, no new vendor, no paid tier required (DO Hibernation + D1 flush already Free-plan shaped; history sampled at flush cadence to respect 100k writes/day).

---

## 3. How it should work (target flow)

```
Rider app (background isolate owns GPS)
  Geolocator stream ──▶ adaptive throttle (moving 10s/25m · stationary 45s)
       │                      │ null-safe encoding (heading/speed ?? 0)
       │                      ▼
       │              WS to water-track (direct, ws_origin from ticket)
       │                      │  └─ on error frame / disconnect ─▶ buffer (≤100)
       │                      ▼ HTTP ping fallback (same contract)
       ▼
ws_edge.py (ticket or bearer, eligibility check)
       ▼
TrackingShardDO shard-{hash(vendor)%N}   [SQLite rider_live_state, Hibernation]
       ├── broadcast rider_location ──▶ Admin WS (all shards) ──▶ MapLibre pins live
       ├── broadcast rider_location ──▶ Vendor WS (own shard)  ──▶ flutter_map pins move
       └── broadcast order_location ──▶ Customer WS (order tag)─▶ freshness + (Q1) pin
       ▼ alarm() ≤30s coalesced
D1 rider_live_status (latest) + rider_location_history (sampled, P2)
```

Freshness contract: `stale_after_s` must exceed stationary interval by ≥2× (e.g. stationary 45s → stale 120s → offline 300s). All surfaces compute freshness from `server_ts` with the same thresholds (admin already does; vendor freshness tick uses map_config thresholds — keep).

---

## 4. Phased plan (minimal first)

### P0 — Contract fixes (no new infra, est. small diff)
1. **One payload contract, both sides tolerant:** backend `LocationPingIn` — `heading_deg`/`speed_mps` accept null → coerce 0; `connectivity` pattern extended (`online|reconnecting|buffered|http_fallback|reconnected`) OR rider sends canonical values. Pick backend-tolerant (one place, all old APKs fixed server-side). Also accept missing `is_mock` etc. already defaulted.
2. **Rider surfaces server errors:** handle `error`/`ack` frames; on reject → buffer point + state `connectionInterrupted` (exists) so WS loss behaves like HTTP loss. Never advance "sent" bookkeeping on `sock.add()` alone — advance on ack or timeout→buffer.
3. **Vendor delta shape:** parse `rider_location` + nested `rider` (mirror admin). Keep 20s poll running as safety net regardless of WS state (cheap: snapshot is one indexed query; or poll 60s when WS live). Delete dead `location` branch.
4. **`TRACK_WS_ORIGIN` in all 13 wrangler configs** (rider/vendor/track/ops/gateways missing today).
5. **Ticket multi-shard:** admin mints per-shard tickets (or ticket carries shard scope, verify does not burn on shard fan-out). Simplest: `verify_ws_ticket(..., burn=False)` for admin shard connections + keep burn for rider publish. Decide in plan.
6. **DO alarm flush reads config** `tracking_d1_flush_s` (default 30s) instead of hard-coded 120s.
7. **Contract tests:** replay exact Dart payloads (null heading/speed, `http_fallback`, `reconnected`, buffered-restore) against HTTP ping + WS ingest + DO `_process_ping`; vendor-shape test decoding a real DO broadcast frame; multi-shard admin ticket test. Flutter widget/unit tests for vendor delta + rider error-frame buffering.
8. **Live probe (device/emulator + prod):** rider on-duty in window → ping → DO state → admin snapshot → vendor snapshot; screen-off 5 min; airplane-mode 2 min → reconnect. Record which of D5 legs actually fails in prod before/after fix.

### P1 — Production background tracking + showcase
9. **Foreground-task isolate owns location:** move `Geolocator` stream + WS/HTTP transmit into `flutter_foreground_task` handler (background isolate), main isolate becomes UI/state mirror via task data channel. WakeLock keep. Fallback: if isolate complexity explodes in plan spike, keep main-isolate stream but add Android 15 `foregroundServiceType="location"` compliance check + OEM battery guidance in primer sheet. (Spike decides; spec does not pre-commit to the riskiest rewrite.)
10. **Freshness thresholds:** config defaults stale 120s / offline 300s; admin/vendor/customer all read `map_config`. Rider stale monitor aligns (currently 60s hard-coded → use policy values).
11. **Eligibility transparency:** vendor/admin rider cards show reason text (`outside_shift_window`, `no_active_stops`, `shift_not_started`) instead of bare idle/offline. Admin tracking-policy card already can widen window for tests/ops.
12. **`is_mock` badge** on vendor/admin pins + accuracy circle emphasis when `accuracy_m > 50` (poor fix ≠ dummy fix).
13. **Customer pin (pending Q1):** if approved — add `lat/lng/heading` to owner-scoped customer tracking response + `order_location` frame; donor app adds lightweight map (flutter_map back, OSM tiles, rider marker + customer marker) or navigate-only card. Privacy: only while order `assigned/dispatched` + rider live; coords dropped after delivery (freshness API already gates).

### P2 — History, ETA, arrival (only on owner yes)
14. `rider_location_history` table; DO alarm flush appends latest-dirty per rider (sampled 30s → ~2,880 rows/rider-morning worst case; batch insert). Admin/vendor trail polyline for selected rider today.
15. ETA: rider→next-stop OSRM route duration via Worker `fetch` (keyless demo server for now; self-hosted Valhalla later only if volume warrants). Show in rider stop card + vendor/admin detail. Requires real stop coords (D12: address pin capture at order/address-save — separate surface, scope carefully).
16. Arrival geofence-lite: rider within 50m of next stop coords → "Arrived" hint in rider app (no server event, no money effect).
17. PoD geo-proof check: persisted PoD lat/lng vs stop address distance → flag in vendor stop detail (audit only, never block delivery).

### Explicitly out
Fleetbase adoption/fork, Laravel migration, VROOM sequencing, polygon geofences, turn-by-turn navigation (external Maps intent stays), continuous 1s pinging, paid map tiles.

---

## 5. Frontend lag summary (owner asked specifically)

- **Rider:** producer exists but fragile — empty foreground handler (D7), null-unsafe encoding (D1), error-blind transmit (D3), no battery % sent (backend supports `battery_pct`, Dart never sets it — minor, add if trivial).
- **Vendor:** consumer shape mismatch kills live updates (D4); poll safety-net logic inverted; map/list UI itself is fine (markers, freshness colors, fit bounds all present) — it just never receives deltas.
- **Admin:** best surface (MapLibre clusters, freshness decay ticks, snapshot+delta merge) undermined by ticket fan-out (D6) and mock-mode dummy data in dev (D12). No heading rotation on pins (circles only) — acceptable minimal.
- **Customer:** no map at all, freshness text only (D11). Decision needed (Q1).

Backend sync rule going forward: **the Dart event map is the contract** — backend schema tests must replay golden Dart payloads (captured fixture), not hand-invented payloads.

---

## 6. Clarifying questions (approval gate)

See questions.md / session questions. Implementation starts only after owner answers + explicit approval (Agent.md Step 6).

## 7. Verification plan (when approved)

- `workers/api`: pytest tracking suite incl. new contract tests; live curl WS ticket + ping against local worker.
- `rider_app`/`vendor_app`: `flutter analyze` 0, `flutter test` incl. new delta/error-frame tests.
- `admin_app`: `npx tsc --noEmit` (validation only on request per its AGENTS.md) + manual live page check.
- Device matrix: screen on/off, stationary (heading −1), moving, airplane→reconnect, outside window reason, mock-location badge.

---

## 8. Senior-Scale Design Review (2026-12-26, analysis only)

Skills loaded for this section: `durable-objects`, `workers-best-practices`, `cloudflare`, `design-patterns` (`.agents/design-patterns/SKILL.md`: smallest structure that satisfies the requirement; no layer without a requirement), `ssdlc` (`.agents/ssdlc/SKILL.md`: security requirements + trust boundaries at design time), `find-skills`.

**find-skills verdict:** searched ecosystem (`npx skills find "durable objects realtime scaling"`). Best partial matches were weak: `secondsky/claude-skills@cloudflare-durable-objects` (238 installs — below the 1K trust threshold), `enzosrs/system-design-skill@system-designer-pro` (3 installs — reject), `base44-platform-actors` (5.6K, wrong domain). Installed official `cloudflare` / `durable-objects` / `workers-best-practices` skills already cover this domain better. **Decision: install nothing;** use the installed official skills as the senior-design gate for any future GPS change.

### 8.1 What is right (keep — senior-verified)

| Decision | Why it is correct at scale |
|---|---|
| TrackingShardDO with WebSocket Hibernation | Idle cost ≈ 0; DO wakes per message/alarm. Correct primitive vs a SocketCluster-style always-on server. |
| Deterministic `shard_for_vendor` consistent hash | Same vendor → same DO, no lookup table, no coordination service. |
| Snapshot + delta merge (admin) | Snapshot on connect, deltas after, poll only as fallback. Industry-standard realtime shape (same as Fleetbase channels). |
| Seq + clock-skew + jump validation (`validate_location_event`) | Rejects stale/replayed/impossible fixes; freshness computed from `server_ts`, never trusting device clock. |
| Latest-only offline buffer prune | Prevents reconnect thundering herd — a classic cascading-failure trap, already avoided. |
| Capped exponential reconnect (2s→30s) | Bounds retry amplification (ADR-329 F2 lesson applied correctly here). |
| Role/vendor-scoped reads + HMAC ticket bound to role/order | Correct trust boundary (ssdlc): rider publishes only its own fixes; vendor sees only its riders; customer sees only own order. |
| Alarm-coalesced D1 flush (idea) | Batched writes respect D1 single-writer + Free write budget. Wiring defect is D8.6 below, not the idea. |

### 8.2 False assumptions (what we assumed wrong — and the correction principle)

| # | Assumption | Reality | Correction principle |
|---|-----------|---------|----------------------|
| A1 | "Green tests = GPS works" | Tests forced 24h window and invented backend-shaped payloads; real Dart payloads rejected (D1/D2) | Contract tests must replay golden payloads captured from the real client, per surface |
| A2 | "Socket send success = delivered" | `sock.add()` succeeding says nothing; server rejects via error frame rider ignores (D3) | Delivery = ack or explicit error→buffer. Never advance sent-state optimistically on a realtime channel |
| A3 | "In-isolate hub broadcasts to everyone" | `_LocalShardHub` exists per Worker isolate; prod only works because `ws_edge` forwards upgrades to the DO. Local fallback paths are split-brain | One broadcast authority: the DO. Local hub only as test double, never as prod path |
| A4 | "Module-level state is shared" | `_used_tickets`, `_http_hits`, `_config_cache`, `_LOCAL_SHARD_HUB` are per-isolate (workers-best-practices anti-pattern: module-level mutable request state). Causes both D6 (false burn) and replay-acceptance across isolates | Shared state lives in DO storage or D1/KV; isolate memory is cache only, never correctness |
| A5 | "Shard count 2 is the scaling plan" | 2 global DOs = 2 coordination atoms for all vendors; hot-vendor imbalance has nowhere to go (durable-objects anti-pattern: near-global DO bottleneck) | Coordination atom = vendor fleet. Per-vendor DO (`getByName(vendor_id)`) at trigger (§8.4); count becomes unbounded and self-balancing |
| A6 | "Polling fallback covers WS failure" | Vendor cancels poll exactly when WS connects, and its delta parser is broken — frozen forever with WS up (D4) | Safety net must be independent of the primary path's health signal; poll slower (60s) while live, never zero |
| A7 | "Cache in front of DB makes GPS fast" (owner question, corrected) | KV writes cap (1k/day Free) makes KV unusable per-ping; cached coords go stale = fake pins | Hot truth tier = DO SQLite/memory; D1 = durable snapshot; KV/memo = config only |
| A8 | "Latest fix is enough" | No history → no dispute audit, no trail, PoD coords unverifiable (D10) | Sampled breadcrumbs written by the same alarm flush that already exists — no new write path |
| A9 | "`tracking_d1_flush_s` config controls flush" | DO ignores it; hard-coded 120s alarm (D8/P0.6) | Config that exists must be wired or deleted; dead config = false operator trust |
| A10 | "Eligibility gates are invisible implementation detail" | Off-hours/off-duty reads as "GPS dummy" to owner, vendor, tester (D8) | Every gate emits a reason string rendered on all surfaces; policy without observability looks like failure |

### 8.3 Failure matrix (senior check — current vs correct behavior)

| Failure | Current | Correct at scale |
|---|---|---|
| Rider WS server-rejects ping | Silent drop, rider UI says transmitting | Error frame → buffer + visible state (P0.2) |
| DO evicted/hibernated mid-day | SQLite reloads in ctor; `_last_ping_ms`/notify coalescing lost (rate-limit window resets) | Acceptable: persist rate window in SQLite row if abuse appears; today impact = one extra accepted ping |
| D1 flush fails | Alarm re-arms 60s, dirty set retained | Already correct. Keep. |
| Device clock wrong | ±120s future rejected, −24h rejected | Already correct. Keep. |
| Spoofed accurate fix (mock GPS, available in-range) | Accepted; `is_mock` flagged but unbadged in UI | Badge + accuracy circle emphasis; never silently present mock as real (P1.12) |
| Gateway/standby failover during WS | HTTP binding failover does not carry upgraded sockets; client reconnect + re-ticket | Correct pattern already (re-mint per connect); ensure `ws_origin` present in every config so reconnect lands on track (P0.4) |
| Admin opens many dashboards | Each = 2 shard sockets + 20s snapshot fan-out | Bounded by shard count; memoize snapshot 5s per isolate at trigger (§8.4) |
| All riders reconnect after network outage | Latest-only prune prevents flood (good); ticket mint rate-limit 30/min/isolate may 429 legitimate burst | Mint limit is per-isolate bucket (ADR-329 F1) — at >100 riders use KV-backed counter or raise + DO-side dedupe |

### 8.4 Scale math + measured triggers (Free plan unless noted)

| Resource | Math | Wall | Trigger → action |
|---|---|---|---|
| HTTP-fallback pings | 360/hr/rider moving → ~1,700/day/rider in window | Workers Free 100k req/day shared across ALL APIs | WS must be primary (P0.4/5 are budget fixes, not just features). ~50 riders HTTP-only would eat the whole day |
| D1 flush rows | riders × (3600/120) × 5h ≈ 150×riders/day | D1 Free 100k rows written/day | 100 riders ≈ 15k/day fine. At 500+ riders or 30s flush: sampled history adds same order — budget ~45k/day, still inside; recheck at 1,000 riders |
| DO ping throughput | moving rider = 6 msg/min; 500 riders = 50 msg/s over 2 shards = 25/s/shard Python DO | Single-threaded DO per shard | >20 msg/s/shard sustained → per-vendor DOs (A5) or shard_count↑ with rehash pain. Per-vendor avoids rehash |
| Admin snapshot fan-out | shards × DO fetches per poll | Latency + DO wakeups per dashboard | >8 shards/vendors → memoize snapshot 5s/isolate; deltas carry freshness between polls |
| Ticket mint | 30/min/isolate bucket | False 429s cluster-wide are impossible (per-isolate), false rejects under burst are real | Shared KV counter only if mint 429s observed in logs |
| Battery | 10s GPS + radio wakeups | Android OEM kills | Background-isolate producer + adaptive intervals (already policy-driven); battery_pct reporting (backend supports, Dart never sends) |

### 8.5 Security (ssdlc pass, design-time)

- **Spoofing:** jump guard only fires when `accuracy_m > 35`; accurate mock fixes pass. Mitigation is product-level (badge, PoD distance audit), not cryptographic — device GPS is inherently untrusted input. State this honestly; do not claim proof.
- **Tampering:** seq monotonic + server_ts overwrite prevents replay ordering attacks within a rider. Ticket is role/order-bound, 60s TTL. Burn-store placement is the A4 defect.
- **Information disclosure:** customer coords (new, P1.13) must exist only owner-scoped + only while `assigned/dispatched`; strip on terminal states (already the shape in §4 return). Rider phone masking already enforced elsewhere — keep coords away from list endpoints.
- **Elevation:** vendor snapshot scoped by `assigned_vendor_id` in SQL — correct. Admin global view is the only unscoped read; keep it behind admin role + ticket.
- **Retention:** GPS history (P2) is personal data. Design-time requirement: retention cap + purge with account deletion (ADR-303 flow must include history rows). Decide retention before building history, not after.

### 8.6 How to utilize going forward (process corrections)

1. **Skill gate:** no DO/Worker tracking change without loading `durable-objects` + `workers-best-practices` and stating the rule applied (Agent.md Step 2 exists for this — it was not applied to the ADR-287 build's contract surfaces).
2. **Golden-payload contract tests** per client (A1) — the cheapest senior-level fix with the highest defect yield.
3. **Config honesty:** every config key either wired and tested or deleted (A9).
4. **Module-state ban:** new shared mutable state goes to DO/D1/KV explicitly; isolate memory documented as cache-with-TTL (A4).
5. **Triggers, not guesses:** shard/atom changes, history, ETA only on measured triggers in §8.4 (design-patterns: smallest structure first; ADR-329 philosophy).

---

## 9. Fan-Out Scaling, Failure Register & GPS Lifecycle (2026-12-26, analysis only)

Owner direction this round: (a) many viewers (vendor + admin + customer) watch one rider; riders write concurrently; viewers are read-only waiters — prioritize correctly; (b) find every failure/edge case (DB, server, frontend↔backend contract); (c) rider identity icon on vendor/admin/customer maps; (d) no 24/7 tracking — morning/event lifecycle: prompt rider to enable GPS when new deliveries appear, rider cannot switch GPS off until today's deliveries are done, GPS auto-closes when route completes.

### 9.1 Fan-out topology and priority (the scaling core)

**Invariant: exactly one writer per rider (the rider device). Everyone else is a read-only subscriber.** No viewer ever writes GPS state. This is already the tag model (`vendor:{id}`, `admin`, `order:{id}` subscribe; only rider socket publishes) — keep it sacred; it is what makes scaling linear instead of quadratic.

```
1 rider device ──10s ping──▶ TrackingShardDO (1 atom)
                                   ├── write: DO SQLite (local, sync, µs)
                                   ├── push: rider_location ──▶ vendor sockets (tag vendor:{v})
                                   │                     └──▶ admin sockets (tag admin, every shard)
                                   └── push: order_location ──▶ customer socket (tag order:{o})
                                   └── alarm ≤120s ──▶ D1 rider_live_status (batched, durable)
```

Cost shape: write cost O(1) per ping regardless of viewer count. Read cost O(viewers) but push-only to interested tags; viewers never query per ping. Snapshot HTTP joins only on connect/reconnect/poll-fallback.

**Bottleneck order as scale grows (senior ranking):**

| Rank | Bottleneck | Why | Correct response (design) |
|------|-----------|-----|---------------------------|
| 1 | DO single thread shared by ingest + broadcast + internal snapshot fetches | One DO = one serialized execution context; a slow snapshot fetch delays ping processing for every rider in the shard | Priority inside the atom: ingest first, snapshot served from Worker-side memo (5s) or D1 replica, never recomputed per poll. At per-vendor atoms (§8 A5) contention scope shrinks to one fleet |
| 2 | Admin global fan-in | Admin socket per shard today (2); per-vendor future = sockets per vendor DO | Bounded by shard/vendor count; trigger >8 → admin reads D1-replica snapshot + subscribes deltas only for selected/visible scope, or one relay DO. Measure first |
| 3 | Broadcast to slow/dead viewer sockets | Hibernated sockets buffer in runtime; a dead-but-open socket wastes send attempts per ping | Per-socket failure counter → close socket after N failures; client reconnects + snapshot resync. Never let one viewer tax every ping |
| 4 | Connection churn (mobile networks) | Each reconnect = ticket mint + snapshot + state | Already right shape (latest-only buffer, capped backoff). Add DO snapshot-on-attach (§9.3 F6) so resync is one frame, not HTTP round-trip |
| 5 | D1 flush writes | Batched latest per rider per alarm | Already correct; history sampling (P2) rides the same flush |

**Priority shedding order under load (design rule, tie to ADR-327 `X-Shed-Class`):**
1. Rider ingest — never shed. DO-local SQLite write is the cheapest operation in the system; shedding it loses truth.
2. WS deltas to viewers — coalesce per rider (250ms–1s) before ever dropping; ping cadence is 10s, so coalescing is invisible.
3. Snapshot/poll reads — shed first to D1 replica + memo; freshness labels make staleness honest.
4. History appends (P2) — increase sampling interval under load.
5. Customer `order_location` — coalesce hardest (customer needs "rider nearby/arriving", not 10s pins).

### 9.2 How frontend/backend should work with the database (contract)

- **Hot path never touches D1 synchronously.** Ping → DO SQLite → broadcast. D1 is written only by alarm flush (latest snapshot) and read only for eligibility/config (memoized) and cold snapshot seed. This already holds on the DO path; the HTTP-ping path via `water-rider` must keep forwarding to DO ingest (it does when `TRACKING_SHARD` bound) and never write D1 then DO.
- **Viewers read DO-first, D1-second.** `get_live_snapshot` merge (hot over D1) is the correct pattern — keep. A viewer poll that hits D1 replica while DO is healthy still works because merge prefers hotter `server_ts`.
- **Server is source of truth for eligibility and lifecycle** (§9.4): rider client proposes, server disposes (window, pending stops, duty, armed). Client-side gating alone is spoofable by a modified APK.
- **Freshness is the honesty layer:** every surface renders age + freshness from `server_ts`; stale ≠ fake-live. Under any DB/server failure the map degrades to "last seen … ago", never to invented pins. Mock fixtures (admin `mock-resolver`) must never share a code path with prod snapshots in the same build flavor without a visible MOCK badge (today: dev-only, but unbadged).

### 9.3 Failure & edge-case register (beyond D1–D12)

| # | Case | Current behavior | Correct design |
|---|------|------------------|----------------|
| F1 | New device / reinstall: seq resets to 1 while server `last_seq` is thousands | All pings dropped as `duplicate` until seq overtakes — potentially forever | Seq scoped per (rider, session): ping carries `session_id` (boot UUID, persisted); server resets seq baseline when session changes and `device_ts` is newer. Or server accepts monotonic `device_ts` as ordering when seq resets. Design decision needed before P0 |
| F2 | Two devices, same rider account, both tracking | Interleaved seq → half dropped as duplicates; position flaps between devices | One active session per rider server-side: newest session wins, older socket gets `superseded` close. Vendor sees one coherent pin |
| F3 | `water-track` down (no standby config exists today — 13 configs, track is primary-only) | WS path dead; HTTP ping routes `*/tracking/*` → track binding only | Track standby config + gateway chain (same pattern as other surfaces, ADR-314). Today this is the single point of failure for all live GPS |
| F4 | D1 overloaded/down | DO ingest unaffected (local SQLite) — correct; flush retries on alarm; snapshot reads degrade to replica/cache | Keep ordering. Viewer freshness labels expose degradation. Never fall back to synchronous D1 write per ping |
| F5 | Rider revokes location permission in OS settings mid-route | Stream errors → client stale state; vendor sees coords freeze → offline after thresholds | Surface reason `permission_revoked` (client detects + best-effort HTTP report without GPS fix — a fix-less heartbeat event). Honest limit: server cannot force GPS on a device whose OS forbids it |
| F6 | Viewer reconnects after drop | Admin re-fetches HTTP snapshot then subscribes; vendor relies on snapshot frame that DO never sends on attach (DO accepts socket silently) — gap until next poll | DO sends scope snapshot frame immediately on attach (vendor: shard riders for that vendor; admin: shard riders). One frame, no HTTP dependency |
| F7 | OEM battery kill / app force-stop | No pings; freshness decays live→stale→offline truthfully | No server fix exists. Mitigation is product: primer guidance (battery exemption request), vendor sees `last seen` age. Never fake-extend freshness |
| F8 | Indoor/tunnel: accuracy 500m–5km, fixes jump | Jump guard only drops when accuracy >35m AND speed impossible — poor fixes accepted, pin wanders | Render accuracy circle; vendor/admin should visually distrust low-accuracy pins. Do not tighten guard — legit poor coverage must not look like spoofing |
| F9 | Route completes same minute a new order stop appears | Eligibility flips pending 0→1; tracking stops then must restart | Lifecycle state machine (§9.4) handles as continuous: close only when pending==0 at a route-sync boundary AND no stop created within grace tick; re-prompt is automatic, not a new manual flow |
| F10 | Vendor sets rider duty off mid-route | Session stop rides on rider's own duty toggle call; a non-cooperative rider simply keeps app open | Server truth: vendor duty-off must also end tracking eligibility server-side (evaluate checks duty from D1) — already true; rider stream then gets 403 on next ping/WS message. Add explicit `rider_stopped` broadcast on vendor duty-off |
| F11 | Rider app open, duty on, zero pending stops (between routes) | `no_active_stops` → tracking off, pin frozen at last fix with ended/stopped freshness | Correct if rendered as "Route complete · last seen HH:MM" (§9.4), wrong if rendered as offline |
| F12 | Clock/timezone: device in another timezone, travel | `device_ts` UTC ISO; freshness server_ts-based; window computed IST server-side | Already correct. Device local time must never drive eligibility |
| F13 | Failed stops count toward "route complete"? | Pending filter is `status='pending'` only | Terminal = done + failed + skipped all count as complete for auto-close. A route of only failed stops should close GPS and show reason `route_complete` (with failed count in vendor UI), not stay locked forever |

### 9.4 GPS lifecycle state machine (owner direction, refined)

Replace "clock window only" thinking with an **event-driven lifecycle**; keep the IST window as an admin-configurable guardrail (anti-abuse bound), not the primary gate. (Owner previously preferred keeping the morning window; this event model supersedes it — flagged as decision D-L1 below.)

```
                 new pending stops appear (route sync)
  ┌─────────┐  ──────────────────────────────▶  ┌──────────────┐
  │  IDLE   │                                     │ GPS_PROMPTED │  rider sees primer:
  │ no route│  ◀──────────────────────────────  │  (not armed) │  "Share live location
  └─────────┘   route empty at sync boundary     └──────┬───────┘   for today's deliveries?"
       ▲                                                │ rider accepts (duty on + session start)
       │                                                ▼
       │                                         ┌──────────────┐
       │      pending stops == 0 (all terminal)  │   TRACKING   │  LOCKED_ON: no manual off.
       └────────────────────────────────────────  │   _LOCKED    │  Stop button absent/disabled
                    server marks ended            └──────┬───────┘  with reason (see below).
                    reason=route_complete                │
                                                         │ OS permission revoked / app killed
                                                         ▼
                                                  ┌──────────────┐
                                                  │ UNAVAILABLE  │  vendor/admin see reason;
                                                  │ (honest)     │  resumes automatically when
                                                  └──────────────┘  permission returns + prompt
```

Rules:
1. **Prompt on new deliveries:** route sync finds pending stops + duty on + not armed → primer sheet (exists) framed as today's delivery sharing, one tap enables (permission flow ADR-310) + session start. Dismiss/not-now → persistent banner on route screen "GPS off — vendor cannot see your live location"; vendor/admin rider shows reason `rider_not_armed`. Design choice (D-L2): soft (deliveries allowed, visibly flagged) vs hard (PoD blocked until tracking on). Recommendation: soft at launch — hard block risks a rider stuck at a door; revisit if riders abuse dismissal.
2. **Locked on:** while pending stops > 0, no manual GPS off in rider UI (today stop only rides duty-off — keep coupling, and server enforces: session-stop request while server-side pending > 0 and reason ≠ route_complete → `409 GPS_LOCKED_ACTIVE_ROUTE`). Duty-off mid-route: confirm sheet ("N deliveries still pending — vendor will be notified") + server ends eligibility (F10). Honest limits: OS revoke, battery death, uninstall cannot be prevented — server detects via freshness + fix-less heartbeat (F5), never pretends control it lacks.
3. **Auto-close on completion:** pending == 0 at sync boundary → client stops stream, calls session stop; server verifies pending==0 from D1 (not rider's word), marks `ended`, broadcasts `rider_stopped` reason `route_complete`. All surfaces render "Route complete · last seen HH:MM:SS · accuracy ±Xm" — a closed state, not offline. New stop same day re-enters GPS_PROMPTED automatically (F9).
4. **Window guardrail:** admin config window (default widen suggested 05:00–22:00, from current 07:45–12:30) bounds abuse (tracking cannot run at 3am even with stops); inside guardrail, events rule. **Decision D-L1 for owner:** replace clock-primary with event-primary + wide guardrail (recommended — matches "delivered all → close" direction and fixes daytime testing), or keep narrow morning window as primary gate.
5. **Battery honesty:** locked-on does not mean 24/7 drain — adaptive intervals + auto-close mean GPS radio active only during earning route. State this in primer copy to riders.

### 9.5 Rider identity in UI (owner request)

Current state: admin = colored circle + name label (MapLibre text layer exists); vendor = generic two-wheeler glyph in freshness-colored circle, name only after tap (card); customer = no map, no pin.

Design (minimal, consistent iconography):
- **One rider glyph everywhere:** two-wheeler/bike icon (Lucide `Bike` web / Material `two_wheeler` Flutter — vendor already uses it). Admin: replace/augment plain circles with bike-glyph symbol layer rotated by `heading_deg` when speed > 1 m/s (MapLibre `icon-rotate` + `rotation-alignment: map`); keep colored ring/dot for freshness so rotation+color both read. Clusters keep numbers.
- **Name without tap:** admin labels exist. Vendor: selected-rider label chip anchored under marker (FlutterMap `Marker` with column: icon + name pill) — only selected to avoid clutter; list view already names all. Customer: rider marker = avatar circle with rider initial + small bike glyph badge; customer marker = home pin; straight connector only (road routing is P2 ETA scope, not this).
- **Freshness must not be color-only:** keep age text (`12s ago`, exists in vendor card) adjacent to selected pin on all surfaces; color-blind safe.
- **Mock/poor-accuracy honesty in iconography:** `is_mock` → hollow/grey badge "Mock location"; accuracy > 50m → accuracy circle rendered (admin: radius layer; vendor/customer: circle overlay). A precise-looking pin for a ±800m fix is a lying UI.

### 9.6 Decisions needed from owner (no code until answered)

- **D-L1:** event-primary lifecycle + wide guardrail window (recommended) vs keep narrow 07:45–12:30 window primary?
- **D-L2:** rider dismisses GPS prompt → soft allow deliveries + flagged (recommended) vs hard-block PoD until GPS on?
- **D-L3:** F1 seq-reset handling: per-session seq (recommended) vs server device_ts ordering?
- **D-L4:** track standby built as part of any future P0 (F3 single point) — yes/no?
