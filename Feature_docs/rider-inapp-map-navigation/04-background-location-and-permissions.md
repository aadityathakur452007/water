# 04 — Background location & permissions: fewer asks, screen-off survival

## What we already have (keep it)

- A `flutter_foreground_task` service (`FOREGROUND_SERVICE_LOCATION`,
  persistent notification) whose isolate owns GPS + buffering + WebSocket +
  HTTP fallback (`tracking_service.dart:29-31`, manifest `:45-48`).
- Adaptive cadence: frequent fixes while moving, sparse while stationary
  (distance filter does this — Android's cheapest battery lever), local
  `LocationPingBuffer` so a dead network never loses fixes, flush on
  reconnect. This matches Android's guidance: balanced accuracy + distance
  filtering for sustained work, high accuracy only in foreground.
- Auto-stop when the route completes; never tracks off-duty (primer promise,
  `permission_primer_sheet.dart:82-85`).

## The permission problem, precisely

Android rules that matter (developer.android.com):
1. A **location foreground service started while the app is visible** needs
   While-in-use permission + the FGS declaration — nothing more.
2. **Starting that service from the background** (boot receiver, restart
   after kill) additionally needs "Allow all the time"
   (`ACCESS_BACKGROUND_LOCATION`), which on Android 11+ has no in-dialog
   button — the user is sent to Settings (our native channel,
   `MainActivity.kt:21-39`, exists for this).
3. Battery-optimisation exemption is a *separate* system setting, most
   relevant on aggressive OEM skins (Xiaomi/Oppo/Vivo/Realme).

Today we demand all three up front (While-in-use → Always → battery), which
is why riders stall. Only riders whose service must *self-start* need (2).

## Recommended model (Q3) — foreground-first, Hybrid

- **One ask at Go-on-duty (visible tap):** While-in-use + start the existing
  foreground service immediately. Tracking then survives screen-off, app
  switch and Maps-style interruptions with the persistent notification —
  no Always needed for the normal shift.
- **Always ("Allow all the time") becomes an optional, explained upgrade**,
  offered in situ only if the service actually died/stale-detected (see
  Detection) or the rider swipes the app away mid-route. Copy says exactly
  why: "so GPS can restart itself after your phone closes the app".
- **Battery exemption likewise moves from up-front to on-evidence:** prompt
  once, in context ("GPS stopped twice on this phone — allow unrestricted
  battery so it keeps running in your pocket"), never at sign-up.
- Manifest keeps the declarations (they enable the upgrade path); the UX
  stops demanding them. Play Console: if ACCESS_BACKGROUND_LOCATION stays
  declared, the background-location declaration form still applies — flag
  for the owner; dropping the declaration entirely is a stricter variant
  (loses boot-restart) noted as Q3 option C.

## Survival ladder (what keeps working when)

| Rider does | Foreground-first | With Always upgrade |
|---|---|---|
| Screen off / pocket | Works (FGS isolate) | Works |
| Switches apps / opens map card | Works | Works |
| Swipes app from recents | Service process typically survives (own isolate); some OEMs kill | Most likely to survive/restart |
| Phone reboots mid-shift | No restart until app reopened | `RECEIVE_BOOT_COMPLETED` restart |
| OEM battery killer kills it | Detected stale → in-context fix prompt | Same, less often |

Honest boundary: no app can promise survival against a user force-stop.
We promise detection + a one-tap recovery + truthful stale states instead.

## Detection (cheap, no server load)

- Rider: foreground isolate heartbeats status to main isolate only when UI
  is alive; on resume, if `lastSentAt` is older than the cadence window
  while `pendingStops > 0`, re-check permission/service state and surface
  the single fix action (existing `TrackingStatusCard`/`_fixAction`,
  `permission_primer_sheet.dart:118-140` — reused, reworded).
- Vendor/customer/admin: freshness already computed server-side
  (live/stale/offline). A stale rider shows "last seen X min ago" — never a
  frozen pin pretending to move (see `05` shed states).
- Battery: distance-filter ≥10–25 m moving, ≥60 s stationary floor, accuracy
  `balanced` in background / `high` only while the route map is in
  foreground. No wake-lock held between fixes (manifest WAKE_LOCK is for
  the brief flush, keep it that way).

## Copy rules for every ask (unslop × Android)

- One plain sentence of benefit before each system dialog ("So customers
  can see you arriving"), no exclamation marks, no ALL-CAPS labels.
- Never ask twice in one sitting; a declined ask degrades to
  While-in-use-only tracking, and deliveries still work — navigation in-app
  (P0/P1) needs location only for the puck/reroute and must degrade to
  pins + list without it.
- Denied-forever → single "Open App Settings" action (existing pattern).
