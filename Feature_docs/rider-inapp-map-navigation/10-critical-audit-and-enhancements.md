# 10 — Critical audit round: bugs found, fixed, checked-clean, remaining

Scope: map/tracking/routing surfaces (rider, vendor, customer, admin) +
tracking backend. Skills: security-audit (guidance), unslop, impeccable,
animate, flutter-ui-essentials. Evidence bar: file:line source only.

## Bugs found and fixed this round

| # | Severity | Bug | Fix |
|---|---|---|---|
| B1 | **High (correctness)** | Route map marked a stop `done` whenever the PodSheet *closed* — including rider dismiss/back. Local route then advanced past an undelivered stop and stopped routing to it. | `DeliveryScreen._openPodSheet` now resolves an outcome (`delivered`/`failed`/`cancelled`/`dismissed`) via callbacks; route map advances only on delivered/failed/cancelled, with the matching local status. Offline-queued counts as delivered (existing semantics). |
| B2 | Medium | Server route-plan cache key rounded origin to 3 decimals (~110 m cell): an off-route reroute within the same cell returned the *pre-reroute* geometry for up to 120 s. | Cache cell tightened to 4 decimals (~11 m). |
| B3 | Medium | Route-plan stop coordinates came from the *live* address row, diverging from the frozen order snapshot the rider actually drives to (ADR-102) when a customer edited their address after ordering. | Coordinates now `COALESCE(json_extract(address_snapshot_json), addresses.*)` with a plain-join fallback for minimal pre-snapshot DBs. |
| B4 | Medium | Seq-persist failure during auto-optimize would 500 the route-plan response after computing a valid plan. | Persist wrapped: failure logs and returns the plan (order applies for the revision; server seq reconciles next revision). |
| B5 | Medium (UX truth) | Vendor fleet route geometry fetched once per rider selection; after stops completed, line/progress stayed stale, and progress text hardcoded "Stop 1 of N". | Refetch keyed by rider + pending stop-id set; progress now "Stop {done+1} of {total}"; tap on a rider pin fetches immediately. |
| B6 | Medium (guidance) | Rider's own puck was a static dot — no indication of movement/direction on the one screen where it matters most. | Puck now rotates a navigation arrow to the live bearing (computed from successive fixes ≥5 m apart); vendor (heading arrow + tween), customer (rotating arrow, `tracking_cards.dart:1307`) and admin (MapLibre `text-rotate` on `heading_deg`) already had heading — rider was the odd one out. |
| B7 | Low (low-network) | Routing fetch failure on the rider map was silent; distance quietly became straight-line with no explanation. | Next-stop card now says "straight-line · route could not be loaded, showing stops in order" — degraded but explicit. |

## Checked and found sound (no change)

- Customer puck already interpolates heading (shortest-angle) and glides
  (`tracking_cards.dart:1127-1312`); admin rotates heading markers
  (`fleet-map.tsx:158-165`); vendor puck tweens position+heading over 650 ms.
- `httpx.AsyncClient` in the route proxy matches existing Worker adapters
  (`upi.py`, `sms.py`) — supported in this runtime.
- RBAC G1–G4 fixes from ADR-360 re-verified by targeted tests (36 passed).
- Tile-error retry, attribution visibility, dark-tile switching on rider;
  `RepaintBoundary` + persistent controllers on vendor/customer.

## States & messages inventory (what each surface shows)

| Surface | Live | Stale | Shed/paused | Offline/no-route |
|---|---|---|---|---|
| Rider | "Sharing live location" pill; puck+bearing; dist/ETA card | queued-count copy ("N points queued safely") | buffered on phone, auto-flush | straight-line distances, stops in order, explicit route-unavailable line |
| Vendor | live pucks + selected route/progress | age-greyed pins, stale count | pins keep age chips; route geometry cached | pins-only fleet, list fallback |
| Customer | moving puck toward own stop, stops-ahead count | freshness label + last-seen age | "paused · last seen X" (05 design; rendering via existing freshness) | idle/stopped states, no fake-live |
| Admin | fleet map + table, live counts | stale/offline counts by freshness | "live paused" KPI state | table fallback |

## Low-network behaviour (verified paths)

Rider: GPS buffered on-device (100-point ring, flush on reconnect); route
plan failure degrades in-band (pins + straight-line + explicit copy), never
blocks PodSheet. Vendor/admin/customer: WS-first with stretched HTTP
fallback (180 s mobile / 120 s sidebar, ADR-317); DO snapshot-on-attach
means a reconnecting viewer gets current positions without polling storms.
Tiles: 200 MB / 7-day on-device cache on all Flutter maps.

## Fleetbase comparison (what we took, what we deliberately skip)

Taken: optimiser-vs-renderer separation (OSRM trip vs route), shared
driver/ops route truth, revision-scoped recomputation. Skipped: VROOM
service (overkill ≤25 stops), route-history/audit timeline (no product
ask yet), driver-proposed edits workflow (auto-optimize is server-owned;
if vendors want veto, the preview variant in doc 03 P2 is the seam).

## Remaining risks (honest)

1. Physical-device smoke still owed: OEM swipe-away survival, sunlight
   legibility, bearing puck at speed.
2. `TRACKING_OSRM_BASE_URL` defaults to the public demo — self-host before
   fleet scale (one env var; endpoint already proxied/cached).
3. Customer road-segment trimming (doc 07) not yet built — customer still
   sees the simple rider→own-stop view from ADR-351, no full route.
4. DO fan-out policy is connect-time; a stop assigned mid-shift joins the
   rider's fan-out on reconnect/next ingest policy refresh — bounded by
   the rider's route refresh cycle, accepted tradeoff.
