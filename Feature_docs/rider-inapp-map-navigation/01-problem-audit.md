# 01 — Problem audit (current code, verified)

## P1. Rider Navigate leaves the app (the headline bug)

- `_navigateToLocation` builds `https://www.google.com/maps/search/?api=1&query=…`
  and launches it external (`apps/rider_app/lib/features/delivery/delivery_screen.dart:86-105`).
- The stop-card Navigate bubble passes `stop['lat']/stop['lng']` into it
  (`delivery_screen.dart:524-530`).
- Effect: rider exits to Google Maps, loses stop sequence, next-stop context,
  Call/Mark-Delivered actions and the tracking sheet; returning means
  re-finding the app and the stop. No distance, no remaining stops, no reroute.
- `pod_sheet.dart:167` also `launchUrl`s externally (call flow) — fine for
  dialling, wrong pattern for navigation.

## P2. Rider app has no map at all; the other apps already solved this

- `apps/rider_app/pubspec.yaml:36-47` — deps are storage/http/geolocator/
  foreground-task/battery/connectivity. **No `flutter_map`, no `latlong2`.**
- Vendor fleet map is in-app: `FlutterMap` + Carto raster + accuracy halo +
  heading marker, persistent controller (`apps/vendor_app/lib/features/tracking/fleet_map_sheet.dart:328-409`).
- Customer tracking is in-app: `FlutterMap` + `PolylineLayer` + markers
  (`apps/user_app_donor/lib/features/orders/widgets/tracking_cards.dart:1231-1266`),
  address pin picker likewise (`pin_picker_sheet.dart:97-118`).
- Rider APK headroom is the tightest gate: 20,818,340 B vs 22,000,000 B gate
  (ADR-341, progress-tracker). `flutter_map` is pure Dart and already ships in
  the other two apps, but the rider arm64 APK **must be re-measured** after
  adding `flutter_map ^8.4.0` + `latlong2` (same pins vendor/customer use).

## P3. There is no road routing or real distance anywhere

- Grep for `osrm|routing|distanceBetween` across `apps/` returns **zero** hits.
- Customer "route line" is a straight dashed polyline between two points, not
  roads. Vendor map shows pins only. No ETA/distance is road-based today.
- Straight-line (haversine) distance would lie on real roads; the spec uses
  OSRM road distance/duration, with haversine only as a labelled offline
  fallback (`03-solution-spec.md` §Distance).

## P4. Coordinates exist for rider stops, but are not guaranteed

- Backend rider route includes per-stop `lat`/`lng`
  (`workers/api/src/app/services/rider_service.py:1531-1532`).
- They originate from the customer address pin (ADR-334 pin picker); older or
  vendor-typed addresses may carry a default/zero pin. The map must render
  pin-less stops honestly (list position kept, "pin not set" state, no fake
  distance) instead of dropping them or plotting 0,0.

## P5. Too many permission asks, asked too early

Manifest (`apps/rider_app/android/app/src/main/AndroidManifest.xml:5-12`):
FINE + COARSE + BACKGROUND_LOCATION + FOREGROUND_SERVICE(_LOCATION) +
WAKE_LOCK + RECEIVE_BOOT_COMPLETED + REQUEST_IGNORE_BATTERY_OPTIMIZATIONS.

- Flow today: primer sheet (2 steps) → While-in-use → "Allow all the time"
  via native channel (`MainActivity.kt:21-39`, `tracking_service.dart:532-570`)
  → separate battery-exemption prompt (`permission_primer_sheet.dart:224-237`).
- Every rider must succeed at all of these on a budget phone with an OEM
  battery killer, before live tracking works. Each extra ask loses riders.
- Android's own guidance (see `04`): a *foreground service of type location*
  started while the app is visible needs only While-in-use; "Allow all the
  time" is for starting from background/reboot. We ask for the maximum on
  day one — that is the friction the owner fears, and it is avoidable.

## P6. Background survival is already built — but fragile at the edges

- GPS/WS/buffering already run inside the foreground-service isolate
  (`tracking_service.dart:29-31`, `_RiderForegroundTaskHandler`), with
  `autoRunOnBoot`, a listenable 100-point buffer and Spirit of ADR-351.
  Quitting the *UI* does not stop it; force-stop / OEM kill / swipe-away on
  some skins still can.
- Correct remaining work is detection + honest stale states + one-tap fix
  only when needed — not a new background stack (`04`).

## P7. Live tracking load is well-designed; the overload *experience* is missing

- Hot state lives in `TrackingShardDO`, D1 flushed by coalesced `alarm()`
  (≥30 s) (`tracking_shard.py:208-215,641-657`) — pings do not hit D1 per-fix.
- A D1 primary-read breaker and gateway breaker exist
  (`db_d1.py:35,160,210`; ADR-327), shedding with `D1_OVERLOADED` +
  `X-Shed-Class` (`deps.py:67-69`).
- Missing: a tracking-specific shed state. When the shard/DO is overloaded,
  riders keep buffering but viewers (customer/vendor/admin) can spin or show a
  frozen pin as if live. Spec in `05`: shed snapshot polls first, coalesce
  deltas, keep ingest; viewers see "Live tracking paused — last seen X min
  ago, rider is on the way", never a fake-live pin.

## P8. Vendor/admin cannot see the rider's route, only the rider's dot

- Vendor map plots rider pins (`fleet_map_sheet.dart:380-409`); it does not
  draw the rider's stop sequence, next stop, or progress along the route.
- Admin (MapLibre) shows fleet pins. Neither answers the owner's question:
  "which stops remain, in what order, how far to the next?"
- Fix is shared geometry — the same sequenced stops + route line the rider
  sees — served from the route the rider already loads (`03` §Vendor/Admin).
