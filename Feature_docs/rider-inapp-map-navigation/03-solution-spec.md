# 03 — Solution spec (owner decisions locked 2026-12-31; build approval still required)

Locked choices: guided in-app map · **silent auto-optimize of remaining stops**
(owner override — guardrails below) · Worker-proxy routing · rider+vendor scope
first · foreground-first permissions · paused-with-age overload states.

## Goal in one sentence

From the rider's stop list, one tap opens an in-app route map showing every
remaining stop numbered in order, the road route to them, live distance/ETA
to the next stop and rerouting when he deviates — with the same stops visible
to vendor and admin — without leaving the app or loading the database per fix.

## Non-goals (deliberate, ponytail)

- No spoken turn-by-turn voice guidance in Phase 1 (owner Q1: guided map).
- No VROOM/self-hosted optimiser service. Stop re-sequencing uses OSRM Trip
  inside the Worker proxy (owner Q2: silent auto-optimize, guardrails below).
- No new backend tables for the map itself; stops already carry lat/lng.
- No removal of the external-maps escape hatch (quiet overflow action only).

## Rider experience (the main change)

New feature module `apps/rider_app/lib/features/route_map/` (feature-first:
`model/`, `service/`, `controller/`, `widgets/`, public `index.dart`),
reached from Delivery tab. The stop-card Navigate bubble changes target:
in-app map, focused on that stop. Google Maps link survives only as a small
overflow "Open in Google Maps" on the next-stop card.

Screen anatomy (top → bottom):

1. **Map (fills screen).** Carto tiles (light Voyager / dark dark_matter by
   `Theme.brightness`), attribution always visible bottom-right above the
   sheet. Layers: road route line with white/light casing, numbered stop
   beads in dispatch order (completed = muted check, next = enlarged accent,
   upcoming = numbered), rider puck with heading rotation + accuracy halo.
   Camera: fit rider + next stop on open; follow toggle (re-centre button,
   48dp); user pan pauses following (existing vendor pattern).
2. **Next-stop card (bottom sheet peek).** Stop number + "of N left", customer
   name, short address + landmark, jars + cash due, **road distance and ETA
   to this stop** (tabular figures), three 48dp actions: primary
   `Mark delivered` (opens existing PodSheet — unchanged), `Call`, and the
   quiet directions row `Guides you along the route` state. Tapping a stop
   bead or list row moves the card + camera; nothing calls the backend.
3. **Stop strip (swipe up / handle).** Remaining stops in order, each row:
   number bead, name, distance from rider (road, from the computed route's
   cumulative legs — not N network calls), done state. Completing a stop via
   PodSheet auto-advances the card and recomputes the line from the new
   position through remaining stops.

Rider motion along the route updates the puck locally from the existing
foreground-isolate GPS stream (no new polling, no new permission).

## Distance, ETA, rerouting (the "smart" part, kept small)

- **Road distance/ETA:** one OSRM `route` request per geometry revision:
  origin = rider position (or last fix), waypoints = remaining stops with
  pins, `overview=full&geometries=geojson&steps=true`. Leg distances/durations
  from the response drive the card + strip. Cached by
  (stop-ids + completed-set + rounded origin) — recomputed only on: open,
  stop completion, new stop assigned, or rider off-route. Never per GPS fix.
- **Offline/no-pin fallback:** if routing fails or a stop has no pin, fall
  back to haversine straight-line distances labelled "straight-line" in the
  UI, and keep the sequenced pins/list (which need no network). Never show a
  straight-line number as if it were road distance.
- **Off-route reroute:** rider >60 m from the polyline for 2 consecutive
  fixes (point-to-segment distance over the line's points) → one reroute
  request in flight at a time, exponential backoff on failure, old line stays
  until a new one arrives. GPS-noise guards: ignore fixes with accuracy
  >100 m for reroute decisions; don't reroute within 30 m of the next stop.
- **Arrival:** within 40 m of next stop (or rider taps card) → card switches
  to "You have arrived · Mark delivered" emphasis. No geofence server calls.

## Routing host (Q4 — pick one before build)

| Option | Cost/effort | Risk | Verdict |
|---|---|---|---|
| A. Worker proxy + cache | Small backend route; cache by route revision in KV/memo (repo already has epoch cache) | One more endpoint; protects limits | **Recommended** — rider+vendor+admin share one geometry, breaker sheds routing first, no public-demo dependency |
| B. Direct to public OSRM demo | Zero backend | Demo server is not a prod SLA; may rate-limit/block | Dev/interim only |
| C. Self-host OSRM (MP extract) | Server to run/update | Most control, most ops | Later, if volume justifies |

## Vendor & admin (same geometry, no extra DB load)

- Vendor fleet map (`fleet_map_sheet.dart`): when a rider is selected, draw
  that rider's remaining numbered stops + route line (same API response the
  rider map used — geometry revision shared), header chip
  "Stop 3 of 9 · next: Ramesh · 1.2 km". Uses existing WS snapshot +
  `GET /v1/rider/routes/today` data; no per-fix polling added.
- Admin MapLibre: same layers fed by the same snapshot (later slice in the
  same phase if Q5 includes admin).
- Customer tracking: replace straight dashed line with the road line to the
  customer's own stop + "M stops before you" (already computed server-side);
  no change to OTP/dues flows.

## Phases (each ends analyze+test green; APK gate re-measured in P0)

- **P0 — In-app rider map, pins + sequence (no routing yet).** Add
  `flutter_map ^8.4.0` + `latlong2` to rider (same pins as vendor/customer);
  route-map screen with numbered stops, next-stop card, follow camera,
  dark/light tiles, pin-less stop handling, external-maps overflow.
  Navigate bubble retargeted in-app. Widget tests: light/dark contrast,
  pin-less stop, card actions call existing PodSheet/call paths.
  **Gate: rider arm64 APK ≤ 22,000,000 B re-measured.**
- **P1 — Road routing + distance/ETA + reroute (rider), shared geometry
  (vendor, then admin/customer).** OSRM client + chosen host (Q4), leg
  distances, off-route reroute with debounce/backoff, haversine fallback
  labelling, vendor selected-rider route layers. Unit tests: lng/lat swap,
  off-route detection, reroute single-flight, fallback labelling.
- **Auto-optimize (owner-locked, folded into P1) — silent, with guardrails.**
  The Worker route endpoint runs OSRM Trip over the rider's *remaining pending*
  stops and orders them by shortest road route, then persists the new `seq`
  in one transaction keyed by route revision (idempotent) before responding —
  so rider, vendor, admin and customer "stops ahead" all read the same truth.
  Guardrails: (1) never reorder completed/skipped stops or a stop the rider is
  already en route to — current target locks until delivered/skipped;
  (2) keep dispatch order unless optimized total distance saves ≥5% (avoids
  churn for a 100 m gain); (3) recompute only on new assignment, stop
  completion, or rider opening the map — never continuously while moving;
  (4) vendor sees the resulting order in the shared geometry (silent to the
  rider = no preview dialog, not hidden from ops). Offline: rider keeps the
  last optimized order cached on-device.

## Auto-optimize rationale and accepted risk

Owner chose silent auto-optimize over fixed dispatch order and over a
preview/accept step. Accepted consequence: the vendor's planned sequence can
change without a confirm tap — mitigated by the ≥5% saving threshold, the
en-route lock, and ops sharing the resulting order. If field feedback shows
vendors dispatching by geography they know better than OSRM, the fallback is
the P2 preview variant (same computation, accept/reject added) with no data
model change.
- **P3 — Permission simplification + tracking shed states** (`04`, `05`).
  Ships independently; can land before or after P1.

## Folder placement (when approved)

- Rider: `apps/rider_app/lib/features/route_map/{model,service,controller,widgets}`
  + thin entry from `delivery_screen.dart`. No flat `components/`.
- Vendor: extend `features/tracking/` (existing home of the fleet map).
- Shared tile/attribution config stays server-driven (`map_raster_tile_url`)
  with a dark variant key added beside it if Q4-A is chosen.

## Risks (stated, not hidden)

1. Rider APK size gate (22 MB) — measure in P0 before building further.
2. Address pins: vendor-typed customers may have crude pins; route quality
   follows pin quality. Mitigation: pin-less honest states; long-term,
   rider "pin was wrong" nudge is out of scope here.
3. OSRM public demo reliability if Q4-B chosen for interim.
4. OEM battery killers still kill some foreground services (`04` §Detection).
5. Two sequential sessions must not share this worktree (repo history, ADR-345).
