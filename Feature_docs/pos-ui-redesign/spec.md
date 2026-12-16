# Spec: POS UI Redesign, Gateway-Only Apps, Rider Abort Fix (Phase 1) + Read-Model/Gateway Backend (Phase 2)

Approved decisions (2026-12-16): phased (UI now, backend spec'd), read-model tables + TTL cache with jitter/LWW, vendor tabs `Today / Money / Customers / Riders / More`, gateway `workers.dev` URL now (custom domain later), rider abort diagnosed + fixed this round.

## Phase 1 — UI (this round)

### 1.1 Vendor app: POS tab restructure (`apps/vendor_app/lib/features/shell/vendor_shell.dart`)
Current: `Route · Earnings · Support · More` (Customers/Riders pushed from More).
Target (5 tabs, `IndexedStack`):
```
┌ Today ─ Money ─ Customers ─ Riders ─ More ┐
│ Today     RouteScreen (duty lock off-duty) │
│ Money     EarningsScreen (real D1 analytics, ADR-291) │
│ Customers CustomersScreen (origin filter/badges) │
│ Riders    RidersScreen (fleet + tracking) │
│ More      MoreHubScreen: Duty, Daily Sheet, Sync, Support/Complaints, Profile, WhatsApp, Log out │
```
- Support/Complaints leaves the tab bar → tile inside More (`SupportScreen` pushed). Home (Today) shows no complaint/support chrome.
- `RouteScreen.onOpenCustomers` → select Customers tab (no push). MoreHub customers/riders tiles → select tabs.
- Off-duty lock CTA "View Earnings" → Money tab (index 1, unchanged).

Wireframe (Today tab, unchanged content, POS-dense):
```
[Header: Today's route        (+Add) (Sheet)]
[Live fleet strip]
[Today's summary card: jars · collect ₹X · CTA]
[Extra requests banner → sheet]
[Stop cards…] (47dp targets, tabular figures)
[                     ⌄ nav: Today● Money Customers Riders More ]
```

### 1.2 Gateway-only base URLs (all 3 Flutter apps)
- HTTP default `SHODASHA_API_BASE` → `https://water-gateway.adityathakur452007.workers.dev` (`/v1` suffix per app convention). Dev override unchanged.
- WebSocket: honor server `ws_origin` from ws-ticket responses (`TRACK_WS_ORIGIN` = track worker); clients currently ignore it and build WS from HTTP base — with gateway HTTP base that breaks (service bindings can't forward WS upgrades). `issueTrackingWsTicket()` caches `ws_origin`; `trackingWsUri()` prefers it.

### 1.3 Rider connection-abort fix (`apps/rider_app`)
Hypotheses (evidence-ranked):
1. WS URL built from `water-ops` HTTP base instead of `ws_origin` track host → upgrade rejected/aborted per retry. **Fix in 1.2.**
2. `WebSocket.connect().timeout(8s)`: on timeout the underlying socket may still connect and leak (never closed) → server-side abort logs. **Guard: close socket if generation changed/timed out.**
3. `_closeWs()` at `_connectWs` start fires old socket `onDone` → `_onWsClosed` schedules reconnect racing the new connect. **Generation counter: stale closes ignored.**
4. Overlapping `_loadRoute()` (45s poll + resume + duty toggle) → duplicate sockets/requests. **Single-flight guard.**
Same generation/timeout guards applied to vendor `tracking_controller.dart` `_connectWs` (identical pattern).

### 1.4 Admin vendor panel charts (`apps/admin_app` vendor detail)
Add real-data charts to `/dashboard/vendors/$vendorId` reusing existing recharts patterns from `dashboard/default/-components/`:
- Collections trend (bars, cash vs UPI) from backend daily series.
- Customer origin split (vendor-entered vs app) — single stacked bar / ranked list.
No mock/hardcoded data; if backend lacks per-vendor daily series, add `daily_series` to `vendor_detail` (small, indexed query) in this phase.

### 1.5 flutter-ui-essentials + ui-checklist audit (touched screens only)
- Every vertical scroll: `Scrollbar` (+ shared `ScrollController`), `BottomPadding` last item / `BottomPadding.of(minimum: 116)` for docked nav; no `SafeArea` wrapping scroll lists.
- `GestureDetector` → `behavior: HitTestBehavior.opaque`.
- Missing values → placeholder `-` (never literal `null`); numbers humanized (`rupees()`), tabular figures on money columns/steppers.
- Text fields: correct `keyboardType`/`autofillHints`, `textInputAction`, `autocorrect:false` on non-sentence fields, unfocus before sheets.
- Unslop: quiet chrome, one cobalt accent series, sentence case, no gradient/glow/emoji, 4px spacing grid.

## Phase 2 — Backend spec (approved design, build next round)
1. **Read model**: denormalized tables in same D1 (e.g. `vendor_daily_summary`, `customer_counts`, `analytics_daily`) refreshed synchronously in write tx (cheap delta upserts) or via hourly cron backfill; reads hit summaries, not joins over `orders/stops`.
2. **TTL cache + jitter**: isolate in-memory cache (exists: `memo.py` pattern) extended to analytics/catalog/customers with per-key TTL = base ± 20% jitter (decorrelated expiry, no thundering herd); `version`/`updated_at` stamp per row → last-write-wins on concurrent writes; write path bumps version + invalidates key.
3. **Gateway hardening**: all apps → `water-gateway` only (done 1.2); per-surface rate limits (auth stricter), `Retry-After`, request-size caps; origin workers unadvertised (documented residual risk on `*.workers.dev`; custom domain + Access later).
4. **Query budget**: new indexes per read-model query (`EXPLAIN QUERY PLAN` verified, ADR-281/288 pattern); keep ≤2 batch roundtrips per analytics read.
5. **Indexes**: `vendor_counter_sales(vendor_id, sale_date)` (043, done), `subscriptions(user_id, status)`, `ledger(customer_id)` — verify with `EXPLAIN` before adding.

## Verification (Phase 1)
- `workers/api`: pytest (admin vendor series if added) + wrangler dry-run.
- `apps/vendor_app` + `apps/rider_app`: `flutter analyze` 0 + `flutter test` all pass (update tab tests).
- `apps/admin_app`: biome 0 errors on edited files, build passes.
- Context sync (ADR-292).

## Security note
Two Cloudflare API tokens were pasted into chat (2026-12-16). They must be revoked/rotated by the account owner; agents must not use or store them.
