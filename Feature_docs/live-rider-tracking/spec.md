# Feature Spec: Reliable Live Rider Tracking Across All Applications

**Branch:** `feature/live-rider-tracking`  
**Skills Applied:** `tech-selection`, `sitemap`, `user-flows`, `folder-structure`, `design-patterns`, `ssdlc`, `durable-objects`, `workers-best-practices`, `wrangler`, `design-basics`, `premium-design`, `ui-checklist`, `context7-mcp`

---

## 1. Architecture & Cloudflare Free-Plan Calibration

### 1.1 Multi-Worker & Sharding Topology
We preserve existing Workers (`water`, `water-ops`, `water-admin`) for zero-downtime backward compatibility with deployed APKs, and add role-isolated entrypoints plus a dedicated sharded Durable Object & Edge Traffic Router:

| Worker Name | Config (`workers/api/`) | Entrypoint | Responsibility |
|---|---|---|---|
| `water` | `wrangler.jsonc` | `src/entry.py` | Customer (`user_app_donor`) APIs + 15-min cron |
| `water-ops` | `wrangler.ops.jsonc` | `src/entry_ops.py` | Backward-compatible Vendor + Rider APIs (legacy APK target) + `TRACKING_SHARD` DO binding |
| `water-vendor` | `wrangler.vendor.jsonc` | `src/entry_vendor.py` | Dedicated Vendor surface (`vendor_app`) + `TRACKING_SHARD` binding |
| `water-rider` | `wrangler.rider.jsonc` | `src/entry_rider.py` | Dedicated Rider surface (`rider_app`) + `TRACKING_SHARD` binding |
| `water-admin` | `wrangler.admin.jsonc` | `src/entry_admin.py` | Dedicated Admin BFF surface (`admin_app`) + `TRACKING_SHARD` binding |
| `water-track` | `wrangler.track.jsonc` | `src/entry_track.py` | Dedicated **Live Tracking & `TrackingShardDO` Host** (Python `DurableObject` + SQLite + WebSocket Hibernation) |
| `water-gateway` | `wrangler.gateway.jsonc` | `src/entry_gateway.py` | Free-Plan **Edge Load-Routing Gateway** via Cloudflare Service Bindings (`WATER_USER`, `WATER_VENDOR`, `WATER_RIDER`, `WATER_ADMIN`, `WATER_TRACK`), health-aware dispatch, consistent-hash shard routing (`sha256(vendor_id) % N`), and unified rate limiting |

> **Free-Plan Budget Verification**:
> - **Workers Free**: 100k requests/day, 10ms CPU/fetch, 128 MB RAM. Service Binding subrequests do not double-count Worker requests.
> - **Durable Objects Free**: 100k requests/day (inbound WebSocket frames metered **20:1**; outbound broadcasts **0**), 13,000 GB-s/day (**0 GB-s** while hibernated), SQLite backend (`new_sqlite_classes: ["TrackingShardDO"]`, 5 GB storage).
> - **D1 Free**: 100k row writes/day, 5M row reads/day.
> - **At 500 concurrent riders** (4h morning window `08:00–12:00 IST`, adaptive `10s` moving / `45s` idle ≈ 4.5 pings/min/rider): ~540k inbound WS frames = **~27k DO billable requests/day** + ~5k connects/alarms ≈ **~34k DO requests/day** (34% of Free limit). `120s` coalesced D1 flush alarm writes **~15k–30k rows/day** (≤30% of D1 Free limit).
> - **Upgrade Trigger to Paid Plan**: Increase `TRACKING_SHARD_COUNT` (`2` → `8`/`16`) and tighten `TRACKING_D1_FLUSH_S` (`120` → `30`) via `wrangler` vars with **zero code rewrite**.

### 1.2 Database Connection Pooling & SQLite Optimization
1. **Local / Dev / Test SQLite (`app/db.py`, `app/db_d1.py`, `app/api/deps.py`)**:
   - Maintain a process-wide pooled/reused `sqlite3.Connection` registry keyed by resolved DB path (`get_pooled_connection`) rather than opening a fresh connection on every request.
   - Apply SQLite performance PRAGMAs on connection init: `journal_mode=WAL`, `synchronous=NORMAL`, `temp_store=MEMORY`, `cache_size=-8000`, `busy_timeout=5000`, `foreign_keys=ON`.
2. **Durable Object SQLite (`TrackingShardDO`, `self.ctx.storage.sql`)**:
   - Initialize `rider_live_state` + `(vendor_id, server_ts)` index once in `__init__` inside `blockConcurrencyWhile` (when supported) or idempotent guard.
   - Write-through pattern ("persist first in DO SQLite, cache in memory second") with **zero D1 calls on hot GPS pings**.
   - Single DO `alarm()` every `120s` (only armed when dirty riders exist; zero alarms outside shift) flushes dirty states to `env.DB` via one `D1Conn.batch()` UPSERT.
3. **Cloudflare D1 (`040_live_tracking.sql`)**:
   - `rider_live_status` table (`rider_id TEXT PRIMARY KEY`, `vendor_id`, `active_order_id`, `active_stop_id`, `lat`, `lng`, `accuracy_m`, `heading_deg`, `speed_mps`, `tracking_state`, `is_mock`, `battery_pct`, `last_seq`, `device_ts`, `server_ts`, `updated_at`) with composite index `idx_rider_live_vendor_updated (vendor_id, updated_at DESC)` and `idx_rider_live_order (active_order_id)`.
   - Seed `config` keys with `INSERT OR IGNORE` (`tracking_enabled=1`, `tracking_window_start_ist=07:45`, `tracking_window_end_ist=12:30`, `tracking_post_window_grace_min=60`, `tracking_moving_interval_s=10`, `tracking_stationary_interval_s=45`, `tracking_distance_filter_m=25`, `tracking_min_ping_interval_s=5`, `tracking_stale_after_s=45`, `tracking_offline_after_s=180`).

---

## 2. Tracking Eligibility, State Machines & Data Contracts

### 2.1 Configurable Operational Schedule (Rule 1A)
- Fix `RiderService.ensure_rider_profile()` so newly provisioned riders initialize to `duty_status = 'off_duty'` (instead of `'on_duty'`).
- `TrackingEligibilityService.evaluate(conn, rider_id)` returns authoritative eligibility:
  1. `tracking_enabled == '1'` in `config`
  2. Rider exists (`role == 'rider'`), `not suspended`, `assigned_vendor_id` present
  3. `rider_profile.duty_status == 'on_duty'`
  4. Rider has `>= 1` pending stop today (`s.status = 'pending' AND (s.rider_id = ? OR s.rider_id IS NULL)`)
  5. Current IST time (`HH:MM`) is within `[window_start, window_end]` **OR** within `[window_end, window_end + post_window_grace_min]` while `active_stop_count > 0`
- Returned in `GET /v1/rider/tracking/policy` and embedded in `GET /v1/rider/routes/today` (`tracking_policy` block).

### 2.2 Location Event Schema
```json
{
  "event_id": "uuid-v4",
  "seq": 42,
  "rider_id": "u_rider_1",
  "vendor_id": "u_vendor_1",
  "active_order_id": "ord_123",
  "active_stop_id": "stop_456",
  "lat": 23.2599,
  "lng": 77.4126,
  "accuracy_m": 8.5,
  "heading_deg": 142.0,
  "speed_mps": 6.4,
  "device_ts": "2026-12-16T03:15:10Z",
  "server_ts": "2026-12-16T03:15:11Z",
  "tracking_state": "transmitting",
  "connectivity": "online",
  "battery_pct": 78,
  "is_mock": false
}
```

### 2.3 Validation, Rate Limiting & Deduplication
- **Payload bounds**: `lat ∈ [-90, 90]`, `lng ∈ [-180, 180]`, `accuracy_m ∈ [0, 5000]`, `speed_mps ∈ [0, 60]`, `heading_deg ∈ [0, 360]`, max WS frame `2048` bytes.
- **Clock skew & freshness**: Reject `device_ts` > 120s in the future or > 24h old (`422` / WS `error` frame).
- **Sequence & Replay**: If `seq <= last_seq` for the same session/shift, ack idempotently without re-broadcasting.
- **Unreasonable GPS Jump Filter**: If time delta `dt > 0` and Haversine speed `dist / dt > 38.9 m/s` (`140 km/h`) with `accuracy_m > 35m`, drop/flag as jump anomaly without moving the live pin.
- **Rate Limiting**:
  - DO WebSocket: enforce `min_ping_interval_s` (default `5s`, burst allowance `2`), disconnect with close code `4029` after repeated floods.
  - HTTP `/v1/rider/tracking/ping` fallback & `/v1/admin/tracking/ws-ticket`: token-bucket / `rate_counters` limit (`30 req/min` per rider/IP → `429 Retry-After`).

---

## 3. Map Provider, Libraries & Rendering Stack

- **Admin Dashboard (`apps/admin_app`, TanStack Start + React 19)**: `maplibre-gl` + configurable **OpenFreeMap** vector style URL (zero key, zero card, commercial-safe) with **GeoJSON clustering** (`cluster: true`) and direct `source.setData()` updates (**zero full-page React re-renders**). Includes automatic **Table Fallback** when WebGL or tiles fail.
- **Vendor App (`apps/vendor_app`, Flutter `3.50.2`)**: `flutter_map` (`8.4.0`) + `latlong2` (100% pure Dart, **0 MB native `.so` APK bloat**, AGP `9.3.1` / Kotlin `2.4.20` safe) using configurable tile URL template + **List Fallback** on tile error.
- **Rider App (`apps/rider_app`, Flutter `3.50.2`)**: `geolocator` + `flutter_foreground_task` (`android:foregroundServiceType="location"`), **100-point bounded local ring buffer**, **latest valid fix restored first on reconnect**, and all 13 UI states.
- **Stale & Offline Thresholds**: `Live` (`< 45s`), `Stale` (`45s – 180s`), `Offline` (`> 180s` or explicit disconnect).

---

## 4. Security (STRIDE) & Access Control Matrix

| Surface | Auth Mechanism | Scope Enforcement |
|---|---|---|
| Rider WS / Ping | `sessions` Bearer token (`role='rider'`) | Server derives `rider_id` & `vendor_id` from D1; client cannot spoof `vendor_id` or `rider_id`. |
| Vendor WS / Live Snapshot | `sessions` Bearer token (`role='vendor'`) | `TrackingShardDO` tag `vendor:{vendor_id}` + SQL `WHERE vendor_id = ?`; Vendor A never sees Vendor B. |
| Admin WS / Live Snapshot | `sh_session` HttpOnly cookie → BFF mints 60s single-use HMAC WS ticket (`POST /v1/admin/tracking/ws-ticket`) | Verified `role='admin'` before ticket minting and DO tag `"admin"` attachment. |
| Future Customer WS (`user_app_donor`) | `sessions` Bearer (`role='user'`) | Reserved DO tag `order:{order_id}` gated by `orders.user_id == uid` and `state == 'dispatched'`. |

---

## 5. Failure & Recovery Matrix

| Failure Mode | Detection | Rider Sees | Admin / Vendor Sees | Local Buffer | Recovery |
|---|---|---|---|---|---|
| 10-min Offline / Network Switch | WS close / ping timeout | `Connection interrupted` + buffered count | `Stale` (45s+) → `Offline` (3m+) + last-seen time | Up to 100 valid fixes in ring buffer | Exponential backoff WS reconnect; **send latest valid fix first** |
| GPS Disabled / Permission Revoked | `Geolocator.getServiceStatusStream` + permission check | `Location services disabled` / `Permission required` + Settings CTA | Status badge `gps_disabled` / `permission_revoked` | Preserved | One-tap Settings deep link; auto-resumes on return |
| Android OS Kill / Reboot | `flutter_foreground_task` sticky service + startup policy sync | Persistent notification while active; `Tracking stopped` when done | `Offline` until service/app restarts | Ring buffer persisted to `SharedPreferences` | Re-evaluates `tracking_policy` on boot/launch |
| Worker `5xx` / WS Outage | WS close / HTTP `5xx` | `Reconnecting` + backoff timer | Map shows `Reconnecting · Polling fallback` banner | Retained up to 100 points | Client falls back to `POST /ping` (throttled) and Admin/Vendor fall back to `30s` polling |
| Rider Reassigned / Order Completed | `stops` state change | Next stop becomes active or `Tracking stopped` | Marker detaches completed order immediately | N/A | Backend emits `rider_state` update / `GET /routes/today` refresh |
| Map Tile CDN Outage | Tile error listener | Unaffected (GPS ingestion has zero map dependency) | Automatic **Table / List Fallback** with coords + last ping | N/A | Retry button + configurable tile URL |
