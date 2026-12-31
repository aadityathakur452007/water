# 02 — Research: OSM in Flutter, routing, background GPS, multi-stop

Sources read 2026-12-31. Production choices are justified against these, plus
what this repo already runs (vendor/customer `flutter_map`, DO tracking).

## In-app OSM map in Flutter (the rendering layer)

- State of practice is `flutter_map` (v8.x) + `latlong2`: `TileLayer` for
  raster tiles, `MarkerLayer`/`CircleLayer`/`PolylineLayer` for pins, halo and
  route line, persistent `MapController`. This is exactly what vendor
  (`fleet_map_sheet.dart:328`) and customer (`tracking_cards.dart:1231`)
  already ship — rider should reuse, not reinvent.
- Tiles: keep the repo's Carto Voyager raster (configurable
  `map_raster_tile_url`, ADR-351) with `BuiltInMapCachingProvider`. OSM Tile
  Usage Policy requires: visible attribution (bottom-right, never hidden
  under a sheet), a clear identifying User-Agent (`userAgentPackageName`),
  honouring cache headers / ≥7-day local cache, no bulk scraping, no
  `Cache-Control: no-cache`. Built-in caching in flutter_map ≥8.2 is designed
  to comply. Dark tiles: Carto `dark_matter` style URL switched by
  brightness (same provider, attribution "© OpenStreetMap contributors © CARTO").
  Source: operations.osmfoundation.org/policies/tiles; docs.fleaflet.dev caching.

## Road routing (the "which roads, how far, how long" layer)

- **OSRM** (Open Source Routing Machine) is the default free, no-key router
  for OSM: `GET /route/v1/driving/{lng,lat};…?overview=full&geometries=geojson&steps=true`
  returns road geometry, per-leg `distance` (metres) and `duration`
  (seconds), plus turn-by-turn steps. One request can take many waypoints —
  i.e. rider → stop1 → stop2 → … in a single call (project-osrm.org docs).
- Topology gotcha: OSRM takes `lng,lat`; `flutter_map`/`latlong2` take
  `LatLng(lat,lng)`. Every tutorial swaps them; a unit test must pin the swap.
- The **public demo server** (`router.project-osrm.org`) is a demo, not a
  production SLA: fine for development, risky as the permanent dependency for
  every rider reroute. Real options ranked in `03` §Routing host:
  (a) our Worker proxies + caches OSRM (one call per route revision, shared by
  rider/vendor/admin, breaker can shed it), (b) self-hosted OSRM with a
  Bhopal/MP extract, (c) direct-to-demo as interim only.
- **Valhalla** is the credible alternative router (built-in costing profiles,
  optimised-route endpoint); not needed unless OSRM's driving profile bites.

## Turn-by-turn navigation packages (researched, mostly rejected)

- `flutter_osrm_navigation` (pub.dev, v0.1.0, Dec 2026): full turn-by-turn on
  flutter_map — maneuvers, voice, off-route rerouting, stops-on-the-way,
  OSRM/Valhalla backends. Feature-complete but **brand new** (v0.1, minimal
  adoption). Adopting it sight-unseen for a delivery fleet is maintainer risk.
- `ferrostar_flutter`: mature navigation core (BSD-3), draws nothing — bring
  your own map; real maneuver/banner/voice engine. The right choice *if* full
  voice turn-by-turn becomes a hard requirement.
- `turn_by_turn`: pure-Dart engine, no map dependency, OSRM adapter is ~dozens
  of lines. Middle ground.
- **Recommendation (ponytail):** build the small slice we need on top of the
  `flutter_map` we already ship — route polyline, next-maneuver distance from
  OSRM `steps=true`, off-route detection by distance-to-polyline, debounced
  reroute, arrival at next stop. No new navigation dependency until a rider
  actually needs spoken turns. Owner decision Q1 can override this.

## Multi-stop sequencing vs routing (Fleetbase/HR lesson)

Fleetbase (open-source fleet platform) explicitly decouples the two jobs we
must not conflate (fleetbase.io/docs/fleet-ops/settings/routing):

| Job | Question | Engine examples | Needed here? |
|---|---|---|---|
| Sequencing / optimisation | In what order should stops be visited? | VROOM solver, OSRM Trip, Google `optimize:true` | Optional preview later |
| Routing / rendering | Draw the roads for this sequence; distance + ETA | OSRM route, Valhalla, Google Directions | **Yes, now** |

- VROOM-Project/vroom solves TSP/VRP/TW with time windows/capacity in
  milliseconds — powerful, and far beyond a ≤25-stop single-rider morning
  route whose order dispatch already set. Fleetbase's own built-in solver
  caps ~50 stops; our shift cap is 25.
- Fleetbase driver/dispatch sharing (their navigator redesign): driver and
  dispatcher edit the *same* sequenced manifest; edits carry a revision
  number + 409 on conflict; changes broadcast live. That model maps onto our
  existing sync-signal/DO notify rails — but it is Phase 2, not Phase 1.
- Traccar / OwnTracks patterns (prior audit ADR-351): device-side buffering
  with monotonic sequence, server coalescing, snapshot+delta to viewers,
  freshness states — already our TrackingShardDO design. Keep.

## Background location on Android (what Android itself says)

- developer.android.com "Optimize location use": long-running background
  tracking = **foreground service** with persistent notification; avoid
  `PRIORITY_HIGH_ACCURACY` sustained in background (battery); use balanced
  accuracy + distance filtering; largest acceptable interval.
- Foreground-service type `location` requires `FOREGROUND_SERVICE_LOCATION`
  and a granted location permission; it **cannot be started from background**
  on while-in-use alone — `ACCESS_BACKGROUND_LOCATION` ("Allow all the time")
  is what lifts that. Starting from a visible tap (Go on duty / Start route)
  is the exempt, recommended path.
- On Android 11+ there is no in-dialog "Allow all the time"; the system sends
  the user to Settings — hence our native channel hack
  (`MainActivity.kt:21-39`). Any flow that *needs* Always must explain, then
  deep-link; any flow that doesn't, must not ask.
- Flutter-specific: `geolocator`'s `foregroundNotificationConfig` (via
  `AndroidSettings`) keeps fixes while the app is backgrounded but dies if the
  task is swiped away; a `flutter_foreground_task` isolate owning its own
  engine (our current design) survives screen-off and app-switch. Keep ours;
  see `04`.

## Existing projects that coordinate rider + ops views

- **Fleetbase Fleet-Ops + Navigator**: dispatch sees before/after on the map
  when re-sequencing; drivers pin/edit stops; route history + live broadcast.
  Their separation of optimiser vs renderer is the architecture to copy.
- **Traccar**: pure tracking (positions, geofences, reports) — no routing;
  proves the buffer/coalesce/snapshot viewer model, nothing about navigation.
- **OwnTracks**: movement-triggered publish over MQTT; proof that
  distance-filtered sends (not timers) keep battery sane — mirrors our
  moving/stationary adaptive cadence.
- **Google Maps / Waze (proprietary)**: the UX riders already expect —
  next-turn banner, distance-to-turn measured *along the road*, off-route
  reroute with the old line kept until the new one lands. We copy the UX
  rules, not the closed stack (also: no Google API key/billing in this repo).
