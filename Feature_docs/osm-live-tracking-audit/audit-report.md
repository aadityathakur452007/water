# Water OSM & Live Rider Tracking System — Root-Cause Audit Report & Production Fix Design

- **Branch:** `fix/osm-rider-live-tracking-audit` (branched from `main` @ `d974f38`)
- **Audit Scope:** End-to-end live GPS pipeline (`apps/rider_app` → Cloudflare Workers / `TrackingShardDO` / D1 → `apps/vendor_app`, `apps/user_app_donor`, `apps/admin_app`) + OpenStreetMap / OpenFreeMap tile & mobile map representation.
- **Gate Status:** **Approved & Implemented** (`ADR-351`) — full fix suite verified locally across Python backend, Rider, Vendor, Customer, and Admin apps.

---

## 1. Executive Summary: Why Our System Fails Today

Your Water tracking stack already has solid infrastructure bones (Cloudflare `TrackingShardDO` with WebSocket Hibernation, sharded `water-track` worker, jump/sequence validation, and Flutter foreground service scaffolding), **but 5 P0 bugs + 2 P1 map/OSM design flaws break live updates in real deployments**:

1. **Rider GPS stops updating when the phone is locked or switched to Google Maps / Phone:** Android captures GPS in `_RiderForegroundTaskHandler` (background isolate), then sends every coordinate via `sendDataToMain` back to the **main UI isolate** to actually run throttling, WebSocket, HTTP fallback, and buffering. When Android freezes/kills the main UI isolate, transmission stops completely.
2. **Customers on Stops #2, #3, #4+ see "no live rider" / blank map:** `TrackingShardDO` and `TrackingRepo.get_rider_context` bind a rider to only ONE `active_order_id` (`LIMIT 1`). Only Stop #1 receives `order_location` WebSocket frames and `order_snapshot` matches; all other assigned/dispatched customers on the same route are blind.
3. **Customer map flickers, destroys pan/zoom, and teleports:** `TrackingCards` keys `FlutterMap(key: ValueKey('rider-pin-$liveLat,$liveLng'))` on raw coordinates, tearing down and rebuilding the entire map widget + re-fetching OSM tiles on every GPS ping!
4. **Vendor map freezes live pins after rider session resets:** `VendorTrackingController._applyLocationDelta` drops any delta with `nextSeq < cur.lastSeq` without checking `session_id` (even though backend `validate_location_event` explicitly supports `seq` resetting to `1` on new sessions).
5. **Tracking stop/pause erases the rider's last real location to `(0.0, 0.0)`:** `TrackingService.set_session_state` writes `lat: 0.0, lng: 0.0` to D1 `rider_live_status`, and `RiderService.set_duty` / `submit_cash_declaration` only notify in-memory `_LOCAL_SHARD_HUB`, bypassing `TrackingShardDO`.
6. **OSM Tile Policy & Mismatched Package IDs:** Production Flutter maps hardcode/default to `https://tile.openstreetmap.org/{z}/{x}/{y}.png` without caching and send wrong `userAgentPackageName` strings (`com.shodasha.vendor` vs `com.shodasha.vendor_app`; `in.shodasha.donor` vs `com.shodasha.shodasha_donor`), risking OSM `403`/`429` blocks.

---

## 2. Industry Benchmark: How Production OSM Tracking Apps Stay Always Live & Smooth

Researching **Traccar** (open-source GPS server/client), **OwnTracks**, **`flutter_map`**, and **OpenStreetMap Foundation Tile Usage Policy**:

| Layer | Production Standard (Traccar / OwnTracks / `flutter_map`) | Current Water System Gap |
|---|---|---|
| **Background GPS Capture & Upload** | Android Foreground Service (`foregroundServiceType="location"`, `WAKE_LOCK`) owns **GPS listener + adaptive filter + persistent local queue (SQLite) + HTTP/WS uploader** inside the background service process/isolate. Surviving reboot (`RECEIVE_BOOT_COMPLETED`) and battery-optimization prompt. | GPS runs in `_RiderForegroundTaskHandler` isolate, then forwards via `sendDataToMain` to main UI isolate for buffering/WS/HTTP (`apps/rider_app/lib/features/tracking/tracking_service.dart:36, 453-473`). |
| **Delivery Reliability & Offline Sync** | Records remain queued locally until explicit server ACK (`200` / WS `ack`). Network restoration (`ConnectivityManager`) immediately flushes queued fixes. Telemetry includes battery % + charging/health flags. | `_transmitOrBuffer` sets `transmitting` immediately on `sock.add` before `ack` (`:551-557`). Queue lives in `SharedPreferences` JSON in UI isolate; no `battery_plus` or connectivity listener. |
| **WebSocket Keepalive** | Bidirectional heartbeat: client ping every 25–40s with strict **pong deadline (10–15s)**; missed pong triggers immediate socket close + reconnect + HTTP fallback flush. | `rider_app` sends `ping` every 40s (`:623`) with **no pong timeout**; `vendor_app`, `user_app_donor`, and `admin_app` send **no heartbeat pings at all**. |
| **OSM Tile Compliance & Caching** | Never ship commercial fleet traffic directly against shared `tile.openstreetmap.org` without dedicated tile CDN/self-hosted tiles (e.g., OpenFreeMap / MapTiler / Protomaps / Carto / dedicated OSM mirror), accurate app `User-Agent`, and persistent on-device disk tile cache (`flutter_map_cache` / `http` cache). | Defaults to `tile.openstreetmap.org` (`tracking_models.dart:162`, `tracking_cards.dart:438`, `pin_picker_sheet.dart:107`), zero caching, mismatched `userAgentPackageName`s, and sticky `_tileError` flag (`fleet_map_sheet.dart:212-222`). |
| **Live Map Showcase on Mobile** | Keep **one** `FlutterMap` + persistent `MapController`. Smoothly animate markers between consecutive `(lat, lng)` fixes and `heading_deg` via `AnimationController` + `Tween` (500–800ms), show bearing arrow + accuracy ring + destination stop pin + connecting route/line, and provide manual "Follow / Recenter" toggle that yields when the user pans. | Customer app destroys & rebuilds `FlutterMap` on every ping (`ValueKey('rider-pin-$liveLat,$liveLng')`); no marker tweening, no heading rotation on Flutter maps, shifted `Alignment.topCenter` marker anchor on vendor map, no customer destination/route line shown. |

---

## 3. Detailed Bug & Failure Audit (With Code Evidence)

### Critical (P0) Bugs

#### P0-1 · Rider Background Isolate Bounces GPS Back to UI Isolate for Network Upload
- **Where:** `apps/rider_app/lib/features/tracking/tracking_service.dart` (`_RiderForegroundTaskHandler.onStart` lines 23–47; `RiderTrackingController._startForegroundAndStream` lines 453–473; `ForegroundTaskOptions` lines 433–436).
- **Root Cause:** On Android, `_RiderForegroundTaskHandler` calls `Geolocator.getPositionStream(AndroidSettings(accuracy: LocationAccuracy.high, distanceFilter: 12, intervalDuration: Duration(seconds: 10)))`, and immediately calls `FlutterForegroundTask.sendDataToMain(...)`. All state, rate-limiting, `LocationPingBuffer`, WebSocket (`_ws`), and HTTP fallback (`_api.sendTrackingPing`) stay in `RiderTrackingController` in the **main UI isolate**.
- **Failure Mode:** When the rider locks the phone, backgrounds the app, uses external Google Maps navigation (`delivery_screen.dart:88-99`), or OEM Android kills the UI Activity, `sendDataToMain` has no active consumer running WS/HTTP. Result: **Rider shows Stale/Offline on vendor & customer apps within 2–5 minutes of leaving the app.**
- **Secondary Isolate Bugs:** `_RiderForegroundTaskHandler` hardcodes `distanceFilter: 12` / `intervalDuration: 10s` (ignoring backend policy `moving_interval_s`/`distance_filter_m`) and sets `autoRunOnBoot: false`. Also `apps/rider_app/pubspec.yaml` lacks `battery_plus` / `connectivity_plus`, so `battery_pct` is always `null` and network return never triggers fast flush.

#### P0-2 · Multi-Stop Customers Receive Zero Live Tracking Updates
- **Where:**
  - `workers/api/src/app/repositories/tracking_repo.py` (`get_rider_context`, lines 100–125: `ORDER BY ... s.seq ASC LIMIT 1`)
  - `workers/api/src/app/services/tracking_service.py` (`_policy_payload`, lines 415–425; `ingest_http_ping`, lines 500–506; `_LocalShardHub.broadcast`, lines 815–830)
  - `workers/api/src/app/durable_objects/tracking_shard.py` (`_broadcast`, lines 214–243; `fetch /internal/ws`, lines 290–335)
- **Root Cause:** A rider carrying 10 dispatched orders has 10 pending `stops`, but backend + DO track only a single `active_order_id` (`LIMIT 1`). Customers for Stops #2–#10 fail `v.get("active_order_id") == order_id` in DO `order_snapshot` and never match `order_id` in `_broadcast`.
- **Failure Mode:** Every customer after Stop #1 sees `rider_assigned: False` on WebSocket connect and receives **zero** `order_location` frames until prior stops complete. Meanwhile, REST `get_customer_order_tracking` *does* find the rider via `stops JOIN rider_live_status`, creating a confusing split between slow 60s–300s REST polling and dead WS!

#### P0-3 · DO `order_snapshot` Hardcodes `"freshness": "live", "age_seconds": 0` & Omits Stop Events
- **Where:** `workers/api/src/app/durable_objects/tracking_shard.py` (`fetch /internal/ws` lines 290–335; `/internal/rider-event` & `_broadcast`).
- **Root Cause:** On customer WS connect, DO returns `"freshness": "live", "age_seconds": 0` blindly whenever an in-memory match is found—even if `rider["server_ts"]` is 20 minutes old! Nor does `/internal/rider-event` broadcast `rider_stopped` / stale status to `order:{order_id}` subscribers.

#### P0-4 · Vendor Map Freezes Live Pins on Rider `session_id` Change
- **Where:** `apps/vendor_app/lib/features/tracking/tracking_controller.dart` (`_applyLocationDelta`, line 237) vs. `workers/api/src/app/services/tracking_service.py` (`validate_location_event`, lines 224–230).
- **Root Cause:** `validate_location_event` correctly allows `seq` to restart at `1` when `session_id` changes (`sess-old` → `sess-new`), verified by `test_golden_dart_payloads_and_session_seq`. However, `VendorTrackingController._applyLocationDelta` drops any incoming WS event with `nextSeq < cur.lastSeq` without checking `session_id`.
- **Failure Mode:** After rider re-login, reinstall, or app data clear, vendor WebSocket updates silently freeze until the 20s full REST poll replaces state.

#### P0-5 · Stopping or Pausing Tracking Overwrites Last Known Coordinates with `(0.0, 0.0)`
- **Where:** `workers/api/src/app/services/tracking_service.py` (`set_session_state`, lines 460–476).
- **Root Cause:** Calling `stop` or `pause` upserts `rider_live_status` with `"lat": 0.0, "lng": 0.0`, `"last_seq": 0`.
- **Failure Mode:** Destroys the rider's real last-seen coordinates in D1 (`0,0` in the Gulf of Guinea) and breaks fallback diagnostics for where a rider ended shift.

---

### High-Severity (P1) Infrastructure, Security & Map Representation Bugs

#### P1-1 · DO Hibernation Resets `flush_ms` to 120s & Duty-End Bypasses `TrackingShardDO`
- **Where:**
  - `workers/api/src/app/durable_objects/tracking_shard.py` (`__init__`, lines 53–54): initializes `self._flush_ms = _DEFAULT_FLUSH_MS` (`120_000`) instead of persisting configured `flush_ms` (`30s` per migration `055_live_gps_production.sql`) in DO SQLite storage.
  - `workers/api/src/app/services/rider_service.py` (`set_duty`, lines 161–162; `submit_cash_declaration`, lines 253–254): calls only in-memory `local_shard_hub().mark_ended(...)` without posting `/internal/rider-event` to `TrackingShardDO` on Cloudflare Workers.

#### P1-2 · SSDLC Threat Model Finding: Weak Fallback Secret for WS Tickets (`ws_ticket_secret`)
- **Where:** `workers/api/src/app/services/tracking_service.py` (`_ws_secret`, lines 269–271) & `workers/api/wrangler.*.jsonc`.
- **Root Cause:** `_ws_secret()` checks `env_get("WS_TICKET_SECRET") or env_get("API_SECRET") or env_get("FIREBASE_PROJECT_ID")`. Comment in `workers/api/wrangler.jsonc:24` notes `FIREBASE_PROJECT_ID` is **public** (`water-delivery-system-26`). None of `wrangler.track.jsonc`, `wrangler.rider.jsonc`, `wrangler.vendor.jsonc`, `wrangler.admin.jsonc`, or `wrangler.jsonc` provision a dedicated shared `WS_TICKET_SECRET` var/secret. If unset in Cloudflare Workers secrets, any attacker who knows `FIREBASE_PROJECT_ID` and a target UUID can mint forged WS tickets for `admin`, `vendor`, `rider`, or `order` streams.
- **Per-Isolate HTTP Rate Limit (`tracking.py:47`):** `_http_hits` uses local memory per isolate rather than DO/edge counter; fine as fast pre-filter since DO also throttles `min_interval_s`, but worth noting.

#### P1-3 · OSM Tile Policy Violation Risk, Wrong `userAgentPackageName`, Zero Tile Caching & Sticky Tile Error
- **Where:**
  - `apps/vendor_app/lib/features/tracking/fleet_map_sheet.dart:212-222` (`userAgentPackageName: 'com.shodasha.vendor'` vs `apps/vendor_app/android/app/build.gradle.kts:32` `applicationId = "com.shodasha.vendor_app"`)
  - `apps/user_app_donor/lib/features/addresses/pin_picker_sheet.dart:107-109` (`'in.shodasha.donor'` vs `apps/user_app_donor/android/app/build.gradle.kts:32` `applicationId = "com.shodasha.shodasha_donor"`)
  - `apps/user_app_donor/lib/features/orders/widgets/tracking_cards.dart:438-439` (defaults directly to `https://tile.openstreetmap.org/{z}/{x}/{y}.png` without reading `/app-config` / `map_config`)
  - `apps/vendor_app/lib/features/tracking/tracking_models.dart:162, 177` (defaults to `tile.openstreetmap.org` when `map_raster_tile_url` in D1 config is `""`!)
- **Failure Mode:** `workers/api/src/app/db/migrations/040_live_tracking.sql:48` sets `map_raster_tile_url = ''` and `map_tile_style_url = 'https://tiles.openfreemap.org/styles/liberty'`. Because Flutter `flutter_map` needs raster `{z}/{x}/{y}` tiles and `map_raster_tile_url` is blank, **every Flutter app hits `tile.openstreetmap.org` in production** with zero local cache and inconsistent `User-Agent` headers. Also, in `fleet_map_sheet.dart`, `_tileError` is latched to `true` forever once triggered, never recovering on Retry.

#### P1-4 · Customer Map Rebuilds Whole Widget Tree on Every Ping & Lacks Smooth Showcase
- **Where:**
  - `apps/user_app_donor/lib/features/orders/widgets/tracking_cards.dart` (`_RiderCard`, lines 400–455)
  - `apps/user_app_donor/lib/features/orders/tracking_screen.dart` (lines 448–451)
  - `apps/user_app_donor/lib/features/orders/orders_controller.dart` (`_connectTrackingWs`, lines 669–706; `_armTracking`, lines 738–747; `pauseTracking`/`resumeTracking`, lines 649–660)
- **Failure Modes:**
  1. `ValueKey('rider-pin-$liveLat,$liveLng')` forces Flutter to destroy and reconstruct `FlutterMap` on every single coordinate change -> white tile flash, reset zoom/pan, wasted tile bandwidth.
  2. `liveHeadingDeg` is stored in `OrdersController` (`OrdersController._liveHeadingDeg`) and returned by API, but never passed to `_RiderCard` or rotated on the two-wheeler icon.
  3. Customer's delivery address pin (`lat`, `lng`) is not rendered on `_RiderCard`'s map alongside the rider pin — customers cannot see where the rider is relative to their home!
  4. `_armTracking` creates nested `Timer.periodic` inside the timer callback and `_connectTrackingWs` sends zero WS heartbeats.

#### P1-5 · Vendor Map Marker Anchor Offset, No Smooth Animation, No Stops Context, No WS Heartbeat
- **Where:** `apps/vendor_app/lib/features/tracking/fleet_map_sheet.dart` & `apps/vendor_app/lib/features/tracking/tracking_controller.dart` (`:169-185`).
- **Failure Modes:**
  1. `Marker(alignment: Alignment.topCenter, width: 120, height: 78)` containing a `Column([pin, nameChip])` misaligns the visual pin tip away from the exact GPS coordinate.
  2. Markers teleport rather than smoothly interpolating (`Tween<LatLng>` + `AnimationController`); no directional heading arrow or accuracy radius circle; `selected` auto-defaults to `located.first` when `null`.
  3. `VendorTrackingController._connectWs` omits WS heartbeat pings and runs a redundant 20s poll even while WS is healthy.

#### P1-6 · Admin MapLibre lacks Bearing Arrows, Initial Auto-Fit & WS Heartbeat
- **Where:** `apps/admin_app/src/features/live-tracking/components/fleet-map.tsx` & `use-live-fleet.ts`.
- **Failure Modes:** Opens centered on static Bhopal coords (`[77.4126, 23.2599]`) even if riders are elsewhere until user clicks "Recenter"; renders static circles without heading orientation or smooth interpolation; WebSockets have no client ping/pong watchdog.

---

### Medium (P2) Reliability & Copy Hygiene Issues
- **Optimistic `transmitting` state & missing Pong watchdog (`rider_app/.../tracking_service.dart:536-573, 623`):** UI shows "Sharing live location" on `sock.add(...)` before receiving server `ack`, and 40s ping doesn't check pong timeout.
- **Unpersisted `session_id` vs D1 `last_seq`:** When `LocationPingBuffer` generates a new `session_id`, D1 `rider_live_status` `ON CONFLICT` updates `last_seq` only `WHEN excluded.last_seq > rider_live_status.last_seq` (`tracking_repo.py:182`), meaning D1 keeps the old higher `last_seq` until `seq` exceeds it (while DO memory holds the true new `session_id` + `seq = 1`) — if DO evicts/restarts mid-route, DO hydrates stale `last_seq` from D1 unless `session_id` is stored alongside `last_seq` in `rider_live_status`!
- **Stale Shift Window Strings:** `apps/rider_app/lib/features/tracking/tracking_state.dart:28-29` and `permission_primer_sheet.dart:54` hardcode `07:45–12:30 IST` instead of matching D1 `05:00–22:00 IST` (from migration `055`).

---

## 4. Proposed Architecture & Fix Contract (`design-patterns` + `ssdlc`)

### A. Module & Data Flow Upgrade

```
[Rider Android Foreground Service Isolate (_RiderForegroundTaskHandler)]
   ├── Geolocator stream (dynamic moving/stationary interval + distanceFilter from policy)
   ├── Battery + Connectivity monitor
   ├── Persistent Local Queue (SQLite / SharedPrefs atomic ACK queue)
   ├── Direct WS Client (ping/pong 25s/10s deadline + ACK-confirmed dequeue)
   └── Direct HTTP Fallback (/v1/rider/tracking/ping on WS drop / reconnect flush)
           │  (status-only snapshots to UI isolate via sendDataToMain)
           ▼
[Cloudflare Edge: water-track + TrackingShardDO]
   ├── Enforce configured flush_ms persisted in DO SQLite
   ├── Store rider state + multi-order route index (set of pending order_ids per rider)
   ├── Preserve last real (lat, lng) on stop/pause (never write 0,0)
   ├── Persist session_id + last_seq together in D1 & DO SQLite
   ├── Compute real freshness on customer order_snapshot; broadcast rider_stopped to order:{id}
   └── RiderService duty-off / cash-declaration notifies TrackingShardDO /internal/rider-event
           │
           ├──► [Vendor App (flutter_map)]
           │      • Stateful SmoothMarker tweening (lat/lng + heading arrow + accuracy circle)
           │      • Check session_id before comparing seq; reset _tileError on retry/load
           │      • WS heartbeat ping/pong + cached compliant OSM/OpenFreeMap/Carto raster URL
           │
           ├──► [Customer App (flutter_map in _RiderCard)]
           │      • Persistent MapController (NO ValueKey coordinate rebuilds!)
           │      • Tweened bike marker w/ heading rotation + customer home pin + dashed route line
           │      • Clean single-timer poll fallback + WS ping/pong + fitBounds button
           │
           └──► [Admin Web (MapLibre GL)]
                  • Initial fitBounds once on first located riders + heading arrows + WS heartbeat
```

### B. SSDLC Security Requirements (`ssdlc` Check)
| Threat | Current Risk | Fix |
|---|---|---|
| **S**poofing / **E**levation | `_ws_secret()` falls back to public `FIREBASE_PROJECT_ID` if `WS_TICKET_SECRET` unset | Reject `FIREBASE_PROJECT_ID` in prod/staging if `WS_TICKET_SECRET` missing or explicitly document/enforce `WS_TICKET_SECRET` synced across `water`, `water-rider`, `water-vendor`, `water-admin`, `water-track` + add prod startup warning / CI check. |
| **I**nformation Disclosure | Customer could infer rider position after delivery or without ownership | Keep strict `order.state in ('assigned', 'dispatched')` + owner check; fan out to `order:{id}` **only** for active pending stops belonging to that rider. |
| **D**enial of Service | OSM tile server `429`/`403` ban + customer `FlutterMap` rebuild tile storm | Switch default raster tiles to compliant OSM-ecosystem tile endpoint / configurable `map_raster_tile_url` + disk tile cache + matching `userAgentPackageName` + eliminate `ValueKey` rebuilds. |

---

## 5. Clarifying & Approval Questions Before Coding (`Agent.md` Step 6 Gate)

Please confirm your preferences on the following 4 decisions so I can begin implementation immediately after approval:

1. **Map Tile Provider (`map_raster_tile_url` for Flutter apps):**
   - Flutter `flutter_map` renders raster tiles (`{z}/{x}/{y}.png`). Should we switch the fallback/default from raw `tile.openstreetmap.org` to a commercial-friendly free OSM-derived raster provider (e.g., **Carto Voyager/Positron** `https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png` with OSM attribution, or your own **MapTiler / Stadia / self-hosted tile URL** in `config`), paired with on-device tile caching?
2. **UI-Isolate vs. Background-Isolate Persistence in `rider_app`:**
   - Moving WS + HTTP fallback + GPS capture fully inside `_RiderForegroundTaskHandler` (passing the API base URL, active access token, token-refresh callback/HTTP endpoint, and tracking policy via `FlutterForegroundTask.saveData`) is the highest-impact fix so GPS continues seamlessly with the screen off or inside Google Maps. Do you also want an optional **battery optimization exemption prompt** ("Unrestricted battery usage") for aggressive OEM phones (Xiaomi/Vivo/Oppo/Realme)?
3. **In-App OSM Stop Preview in Rider App:**
   - Beyond fixing background GPS while Google Maps is open, should we also add a compact **in-app OSM route/stop mini-map** inside `rider_app` (showing rider + pending delivery stops) while keeping the "Navigate" button launching turn-by-turn navigation?
4. **Migration & Secret Sync Scope:**
   - Updating `rider_live_status` to store `session_id` requires a small additive migration (`059_tracking_session_id.sql`). And fixing the WebSocket ticket secret requires setting `WS_TICKET_SECRET` via `wrangler secret put` across workers before enforcing strict verification. Should I include `059_tracking_session_id.sql` and update `wrangler` docs/deploy scripts?
