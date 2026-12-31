# 09 — Failure register, research ledger, question ledger

## Failures found (product/UX/perf — from `01-problem-audit.md`)

| # | Failure | Evidence |
|---|---|---|
| P1 | Rider Navigate exits to Google Maps | `delivery_screen.dart:86-105` |
| P2 | Rider app has no map; vendor/customer already do | rider pubspec has no flutter_map; `fleet_map_sheet.dart:328`, `tracking_cards.dart:1231` |
| P3 | No road routing/distance anywhere | 0 OSRM/routing hits in `apps/` |
| P4 | Stop coordinates may be missing/crude | lat/lng present (`rider_service.py:1531`) but pin-less addresses exist |
| P5 | Permission asks maximal up front (3 barriers) | manifest + primer flow (`04`) |
| P6 | Background survival fragile at OEM edges | isolate design sound; kill detection is the gap |
| P7 | No tracking-specific overload state for viewers | DO/breakers exist; shed UX missing (`05`) |
| P8 | Vendor/admin see rider dot, not route/progress | pins only (`fleet_map_sheet.dart:380`) |

## Hardening gaps found this round (RBAC — from `07`)

| # | Gap | Class |
|---|---|---|
| G1 | Rider-supplied `active_order_ids` merged into fan-out unvalidated (`tracking_service.py:528`, `tracking.py:215`) | Confirmed by source |
| G2 | Customer DO attach mutates rider fan-out state (`tracking_shard.py:404`) | Confirmed by source |
| G3 | DO vendor snapshot fail-open when vendor_id empty (`tracking_shard.py:388`) | Hardening (edge currently sets it) |
| G4 | Customer payload leaks `vendor_id`/`shard_id` (`tracking_service.py:787`) | Info/low |
| W1 | Household `receiver` role tracking access vs ADR-316 intent | Watch — owner confirm |

All four fixes are small, server-side, and testable without devices;
none is claimed exploitable beyond its stated effect (guidance-mode
evidence bar: principal, boundary, concrete result named in `07`).

## Research ledger

- Web searches run: **4** threads (flutter_map+OSRM navigation; Android
  background location/battery; OSM tile policy/caching; Traccar/OwnTracks/
  Fleetbase/VROOM multi-stop coordination).
- External sources read and cited in `02`: OSRM HTTP API docs; pub.dev —
  flutter_osrm_navigation (v0.1.0, rejected: too new), ferrostar_flutter,
  turn_by_turn; Fleetbase routing-settings + orchestrator + navigator
  redesign docs; VROOM-Project/vroom; OwnTracks booklet; developer.android.com
  background-location/battery/FGS pages; OSMF Tile Usage Policy; CARTO
  basemap terms; flutter_map caching/offline docs; MotoNav example app.
- Repo-internal research reused: ADR-287/288 (tracking architecture),
  ADR-327 (gateway breaker), ADR-342–345 (GPS gap analysis + scale review),
  ADR-351 (OSM production fixes). No production endpoints were probed.

## Question ledger

- Round 1 asked: **6**. Answered: **6/6** — guided map ✓, silent
  auto-optimize ✓ (override, guardrails added), foreground-first
  permissions ✓, Worker-proxy routing ✓, rider+vendor scope ✓,
  paused-with-age overload ✓.
- Round 2 asked: **3**. Answered: **3/3** (all recommended options) — exact
  anonymized `stops_ahead` count for customer · rider name + tap-to-call kept ·
  household receiver = today-only tracking of own household (resolves W1).
  Total asked across rounds: **9**, answered **9/9**.
