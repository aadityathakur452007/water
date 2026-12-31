# Rider in-app map navigation — research pack (066)

Status: **implemented locally (ADR-360), pending device smoke + owner merge decision.**
Branch `066-rider-inapp-map-navigation`, worktree `C:\Users\Hp\Water-rider-nav-066`, off `main@b9c0fc5`.
Verification: backend 36 targeted passed; rider analyze 0 + 34/34 tests + APK 21,003,565 B ≤ 22 MB gate; vendor analyze 0 + 114/114 tests.

## Read in this order

| File | Question it answers |
|---|---|
| `01-problem-audit.md` | What is broken today, proven with file:line |
| `02-research-osm-flutter.md` | How OSM-in-Flutter, routing and background GPS are done elsewhere |
| `03-solution-spec.md` | What we build, in phases, and what we deliberately do not build |
| `04-background-location-and-permissions.md` | Fewer permission asks, screen-off survival, low battery cost |
| `05-live-tracking-load-and-circuit-breaker.md` | Keeping D1/Workers unloaded; what viewers see when tracking sheds load |
| `06-design-direction.md` | Senior-designer vocabulary, anti-AI-slop rules, motion, dark/light |
| `07-role-based-visibility-rbac.md` | Who may see which rider/stops (RBAC matrix + gaps G1–G4) |
| `08-frontend-backend-matching-and-optimization.md` | Feature→endpoint→DB-cost map; DB/app optimization |
| `09-failure-register-and-questions.md` | Failure count (8+4), research ledger, question ledger |
| `10-critical-audit-and-enhancements.md` | Audit round 2: bugs B1–B7 fixed, checked-clean areas, states/low-network matrix |

## One-paragraph verdict

The rider is the only app with no map: its Navigate button leaves the app for
Google Maps (`delivery_screen.dart:86-105`), so the rider loses the stop list,
the delivery flow and the live-tracking context at the exact moment he needs
them. Vendor and customer apps already render in-app OSM maps with
`flutter_map`. The fix is one shared route-map feature in the rider app —
numbered stops in dispatch order, a road route line, real road distance/ETA,
rerouting when the rider deviates, next-stop card kept one tap from the
existing delivery sheet — plus the same geometry shown to vendor/admin.
Routing (OSRM) and stop sequencing are two separate jobs; we need the first
now and only an optional preview of the second. Live tracking already has a
sound Durable-Object design; it needs a tracking-specific shed state, not a
rewrite. Permissions can drop from three asks to one in the common case by
starting the existing foreground service from a visible tap.

## Owner decisions (locked 2026-12-31)

1. Navigation depth: **guided in-app map** (no voice turn-by-turn).
2. Stop order: **auto-optimize silently** (owner override of recommendation) —
   with guardrails in `03-solution-spec.md` §Auto-optimize: only remaining
   pending stops reorder, only when saving is material, current target locked
   while en route, and vendor/admin/customer all see the same resulting order.
3. Permissions: **foreground-first, one ask** (While-in-use; Always/battery
   only on evidence — `04`).
4. Routing host: **Worker proxy + cache** (Q4-A in `03`).
5. Scope: **rider map + vendor view first** (P0+P1); customer/admin polish after.
6. Overload behaviour: **paused with age-stamped last-seen pin** (`05`).

Build still needs the owner's explicit approval after reading this pack.

## Verify this pack

- Every current-state claim in `01` has a file:line you can open.
- External claims in `02` link to the source read (pub.dev, project-osrm.org,
  developer.android.com, operations.osmfoundation.org, fleetbase.io).
- Nothing here is implemented, deployed, or migrated. APK-size and device
  risks are listed in `03` §Risks, not hidden.
