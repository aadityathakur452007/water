# Spec: Google-Maps-Style Resilient Location, Long-Lived Staff Sessions & Human Trust UI (072)

## Goals (Addressing Owner's 5 Points)
1. **Eliminate Unexpected Rider/Vendor Logouts & Cut Worker Load (`workers/api`):**
   - For `role in ("rider", "vendor")`, `_issue_tokens()` and `refresh()` (`auth_service.py`) issue long-lived staff sessions (`STAFF_ACCESS_TTL_DAYS = 180`, `STAFF_REFRESH_TTL_DAYS = 365`, `STAFF_ABSOLUTE_SESSION_DAYS = 365`).
   - Customers (`user`) and `admin` retain strict 30-minute access TTL + 30-day session cap (`ACCESS_TTL_MIN`, `ABSOLUTE_SESSION_DAYS`).
   - Zero 30-minute refresh storms or D1 write load from Rider/Vendor tokens, while `users.suspended = 1` and `sessions.revoked_at` still terminate access immediately on the next request.
2. **Copy Google Maps' Instant Cold-Start / Indoor Location Flow (`apps/rider_app`):**
   - **Coarse-to-Fine Lock:** On shift/tracking start, immediately inspect `Geolocator.getLastKnownPosition()` (`<100ms` cache) -> if absent/stale, run a 1-shot `LocationAccuracy.medium` (`4s` timeout, Wi-Fi/Cell triangulation indoors) -> then stream `LocationAccuracy.high` seamlessly.
   - Eliminates `"Waiting for GPS"` stalls when a rider logs in inside a building/plant or stands still at startup.
3. **Copy Google Maps / Swiggy Background Survival (`apps/rider_app`):**
   - **Consolidate into Single Isolate + Native Android Foreground Service:** Retire the duplicate `FlutterForegroundTask` isolate + duplicate `ApiClient` split; use `geolocator`'s native `AndroidSettings(foregroundNotificationConfig: ForegroundNotificationConfig(enableWakeLock: true, enableWifiLock: true, setOngoing: true, ...))` inside the main isolate.
   - Add a **20-second resilient heartbeat timer** inside `RiderTrackingEngine` while `on_duty`: flushes `LocationPingBuffer` reliably and re-emits the latest known coordinate when stationary `>= 35s`, preventing false `stale`/`offline` drops.
   - Keep quiet 1-tap Battery Optimization exemption check inside `TrackingStatusCard` for Xiaomi/Oppo/Vivo/Realme/Samsung devices.
4. **Trust-Building Human Status UI Everywhere (`user_app_donor`, `vendor_app`, `admin_app`):**
   - Replace technical status labels (`Waiting for GPS`, `Stale`, `Idle`, `Stopped`) with clear human activity states derived cleanly from server `freshness`, `speed_mps`, `pending_stops`, and `tracking_state`:
     - **`On the way`** (`live` and moving `speed_mps >= 0.8`)
     - **`At a delivery`** / **`Delivering nearby`** (`live` and stationary `< 0.8 m/s` with active stops)
     - **`Waiting / Ready`** (`idle` or stationary between stops)
     - **`Low signal · Last seen Xm ago`** (`stale` / `offline`, keeping last pin visible on map without alarmist walls)
5. **Keep External Google Maps Fallback Clean & Calm:**
   - Preserve the Apple-Jelly `JellyMapPill` (`ExternalMapLink`) fallback across Customer, Rider, Vendor, and Admin views.
