# Specification: Cross-Platform SQL, UUIDv7, SSDLC, Real-Time & Navigation Optimization

## Status
Approved (Options 1A, 2A, 3A, 4A) — Implementing on `feature/perf-ssdlc-nav`.

## 1. Objectives & Constraints
- **SQL & D1 Efficiency (`workers/api`):** Eliminate full table scans (`SCAN`) proven via `EXPLAIN QUERY PLAN`, remove remaining Python `await`-inside-loop N+1 queries, introduce pure-Python RFC 9562 time-ordered UUIDv7 primary keys (`new_uuid7()`), and isolate-cache slow config reads (`memo.py`) within Cloudflare Free Plan limits (100k req/day, 100k D1 writes/day, 10ms CPU).
- **Warm Isolate & Real-Time Effect Without D1 Load:** Keep D1 free of live GPS pressure by routing real-time Rider, Vendor, Admin, and Customer order updates through `TrackingShardDO` (DO SQLite + WebSocket Hibernation) while coalescing D1 writes to 30s `alarm()` batches.
- **SSDLC Hardening (`ssdlc`):** Replace raw query-param `?token=` Bearer transport on WebSockets with 60s single-use HMAC-signed tickets (`mint_ws_ticket`/`verify_ws_ticket`) across Rider, Vendor, Admin, and User surfaces; preserve strict owner/role isolation (`order:<id>`, `vendor:<id>`, `admin`).
- **Navigation & Flutter/Web UI Performance (`design-basics`, `flutter-ui-essentials`, `performance_engineering`, `impeccable`):**
  - **Admin (`apps/admin_app`):** Clickable Order & Vendor deep links inside `RiderDetailPanel`, live fleet sidebar indicator pill, mobile nav close-on-navigate.
  - **Vendor (`apps/vendor_app`):** Live freshness badges + 1-tap Map trigger inside `RidersScreen`, `RepaintBoundary` around `FlutterMap` and list cards.
  - **Rider (`apps/rider_app`):** Coordinate-first Maps launch (`lat,lng` before address string) on `DeliveryScreen`, WS ticket auth, smoother `Delivery <-> Shift` location-fix jump, `RepaintBoundary` on stop cards.
  - **User (`apps/user_app_donor`, Option 1A):** Order-scoped real-time WebSocket updates (`order:<id>`) on `TrackingScreen` with live rider status chip and polling fallback — zero heavy map library bloat (< 40 MB APK budget preserved).

## 2. Verification Plan
1. `EXPLAIN QUERY PLAN` proof showing zero `SCAN e` / `SCAN u` / temp B-tree sorts on audited queries after `041_perf_uuid7_and_indexes.sql`.
2. Backend `uv run pytest -q` (including UUIDv7 ordering, index plan, N+1 query budget, and `order:<id>` WS authz tests).
3. `apps/admin_app` (`biome check`, `pnpm build`, Cloudflare dry-run), `apps/vendor_app` (`flutter analyze`, `flutter test`), `apps/rider_app` (`flutter analyze`, `flutter test`), `apps/user_app_donor` (`flutter analyze`, `flutter test`).
4. Apply migration `041` remotely, deploy Workers & `shodasha-admin`, and sync `context/{progress-tracker,flow,decision}.md` (`ADR-288`).
