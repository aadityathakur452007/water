# Feature Spec: Server-Truth Pricing, Cloudflare Multi-Tier Cache + D1 Sessions, Active-Passive HA & Admin Margin Override

**Branch:** `059-server-truth-pricing-ha-cache` (created off `main`)
**Scope:** Backend & Gateway (`workers/api`), Admin Web (`apps/admin_app`), Flutter Apps (`apps/user_app_donor`, `apps/vendor_app`, `apps/rider_app`), CI (`deploy-workers.yml`)
**Skills Loaded:** `cloudflare`, `workers-best-practices`, `wrangler`, `durable-objects`, `design-patterns`, `ssdlc`, `performance_engineering`, `flutter-ui-essentials`

---

## 1. Spec & Codebase Audit — Problems Identified

### A. Problems Found in Initial Spec
1. **Isolate-only `memo` is NOT cross-worker consistent:** Separate Cloudflare Workers (`water`, `water-vendor`, `water-rider`, `water-admin`, `water-gateway`) and PoP isolates do not share Python module memory (`app/core/memo.py`). Calling `memo.invalidate()` inside `water-admin` leaves `water` (Customer) and `water-vendor` isolates stale until TTL expiry.
2. **Cache stampede & avalanche missing:** A plain fixed TTL expires simultaneously across hot keys (**avalanche**), and N concurrent cold misses trigger N duplicate D1 queries (**stampede**).
3. **Read-Your-Writes after price/margin mutations missing:** D1 global read replication is asynchronous; reading immediately after a Vendor/Admin/Customer write can hit a lagging replica or edge cache unless tied to **D1 Sessions (`withSession` + `X-D1-Bookmark`)** and a **short write-fence primary pin**.
4. **D1 Primary Failure Honesty & Resilience:** Cloudflare D1 read replicas are read-only and managed by Cloudflare (developers cannot manually promote a replica to a writable primary; recovery uses Cloudflare infrastructure + Time Travel). However, the previous spec had **zero** read circuit-breaker / replica-fallback / Last-Known-Good (LKG) stale cache serving on D1 primary read errors.
5. **Single Points of Failure (SPOFs) unaddressed:**
   - Only ONE gateway Worker (`water-gateway`) and single role Workers (`water-admin`, `water-vendor`, `water-rider`, `water`).
   - `.github/workflows/deploy-workers.yml` did not deploy `water-gateway`, `water-vendor`, `water-rider`, or `water-track`!
   - `entry_gateway.py` only fell back vendor/rider when the binding was `None` — NOT on upstream `5xx` or exceptions, and had zero standby workers for Admin or User.
   - Flutter & Admin clients pointed at a single origin without automatic failover.

### B. Problems Found in Codebase
1. **`apps/user_app_donor` shows wrong price on jar `+`/`-`:**
   - `BookingSheet.stepActive()` mutates `containerQty` without clearing `serverTotalPaise`/`serverWaterPaise`, `_loadQuote()` silently drops taps when `_quoteLoading == true`, `_canPay()` does not enforce `currentHash == frozenHash`, and subscription flows skip `_fetchEstimate()` if `_subTotal != null`.
   - `PlanBuilderSheet` shows stale `_estimate` during loads without sequence-gating or debouncing.
   - `ApiClient.catalog()` caches authenticated pricing in memory for 300s (`_readCache`), hiding Admin/Vendor rate updates.
2. **Hardcoded `3000`/`2300`/`0` constants override DB truth:**
   - `catalog.py`, `subscription_service.py`, `quotes.py`, `vendor/routes.py`, `vendor/sheet_and_analytics.py`, `customer_rate_repo.py` (`fallback_sell = base_sell_paise ...` overrides DB `config.default_customer_sell_paise` when `3000` is passed!).
   - `quotes.py` passes `deposit_already_paid_paise=0` instead of reading `LedgerRepo` like `OrderService.create()`.
   - `vendor_app` defaults `containerPaise = 3000` and parses null to `0`; `rider_app` parses null to `0`; `admin_app` hardcodes `?? 2300` and `?? 3000`.
3. **Vendor-Added Customer Pricing & OTP/Subscription Visibility:**
   - No vendor-level or customer-level Admin margin override (`vendor_profile.vendor_customer_margin_paise`, `vendor_customer_rates.admin_margin_paise`).
   - `SubscriptionService.list()` matches `today_order` only via `idempotency_key LIKE '%sub:%'`, missing vendor/dispatch stops, and Flutter `SubscriptionEntry.fromApi()` hardcodes `billingMode`, `paymentMethod`, and ignores `schedule_type` and unit price (`container_paise`).

---

## 2. Cloudflare Platform Architecture (Caching, D1 Replication, Read-Your-Writes & HA)

### 2.1 Cloudflare Caching Hierarchy + Stampede & Avalanche Protection (`app/core/edge_cache.py`)
1. **Tier 1 (Isolate RAM):** `app/core/memo.py` with **Soft TTL + Hard TTL** (`stale-while-revalidate` in process) and **decorrelated random jitter (±25%)** to eliminate synchronized cache avalanche.
2. **Tier 2 (Cloudflare Edge Cache API / KV Lease):**
   - **Edge Cache API (`caches.default`)** inside Cloudflare PoP (no per-write quota) using explicit cache keys scoped cleanly per entity/user (`https://cache.shodasha.internal/v2/pricing/u/{user_id}?ep={epoch}`) + `Cache-Control: public, max-age={soft}, stale-while-revalidate={hard}` (stored internally, NEVER exposed unkeyed to browser CDN!).
   - **Optional Cloudflare Workers KV (`env.PRICING_CACHE`)** when bound: cross-Worker / cross-PoP storage for tiny write-fence markers (`rw_fence:{actor_id}` with 60s min TTL) and epoch versions so writes on `water-admin` or `water-vendor` invalidate pricing leases on `water` across Workers. (When KV binding is absent in dev/unprovisioned env, degrades cleanly to D1 `config` epoch + `X-D1-Bookmark` header.)
3. **Single-Flight Stampede Guard:** Per-key `asyncio.Future` coalescing ensures 100 simultaneous cache misses execute **1** D1 query, never 100.
4. **SWR + Background Refresh:** Requests hitting between `soft_exp` and `hard_exp` immediately return the valid leased price while a single coalesced background task refreshes the cache.
5. **Fast Logical Price Calculation:** All line-item / quote / monthly calculation runs in pure integer arithmetic (`workers/api/src/app/services/pricing.py`) from the resolved unit rate (`sell_paise`, `buy_paise`, `margin_paise`), never float/double and never duplicated on mobile clients.

### 2.2 D1 Read Replication, Sessions (`withSession`), Bookmarks & Primary Failure Resilience (`db_d1.py`, `deps.py`)
- **Primary vs Read Replica Routing:**
  - Request context attaches a single request-scoped `D1Conn` session via `env.DB.withSession(constraint)` (gracefully bypassed to `env.DB` / `AsyncSqliteConn` when `withSession` is unavailable in SQLite/older mocks).
  - **Write requests (`POST/PUT/PATCH/DELETE`)** OR **reads inside an active Read-Your-Writes fence (`rw_fence` / `X-Read-Fresh: 1`)** start with `"first-primary"` so the actor ALWAYS reads from Main/Primary D1 immediately after modifying data!
  - **Normal `GET` reads** start with the client's `X-D1-Bookmark` header if supplied, otherwise `"first-unconstrained"` (nearest Cloudflare D1 Read Replica) — guaranteeing sequential consistency and low latency.
  - Every HTTP response sets `X-D1-Bookmark: <session.getBookmark()>` + `X-DB-Consistency: primary|replica|cache|replica-fallback|stale-cache`.
- **Resilience When Primary D1 Fails (Honest Cloudflare Model):**
  - Cloudflare manages internal D1 primary consensus automatically (replicas cannot be manually promoted to writable primary).
  - When a `"first-primary"` read fails with a transient/primary error, `D1Conn` opens a 15s primary-read circuit breaker and **transparently retries the read against `withSession("first-unconstrained")` (Read Replica)** (or optional `env.DB_DR` secondary D1 if configured), then falls back to LKG cached read data if both fail (`X-DB-Consistency: stale-cache`).
  - Failed writes fail cleanly (`503 PRIMARY_DB_UNAVAILABLE` + `Retry-After`) so money operations are never faked against read-only replicas.

### 2.3 Active-Passive Multi-Gateway & Multi-Worker Failover (Zero SPOF)
1. **3 Edge Gateways (Active + Standby + Tertiary):**
   - `water-gateway` (`wrangler.gateway.jsonc`), `water-gateway-2` (`wrangler.gateway-standby.jsonc`), `water-gateway-3` (`wrangler.gateway-edge.jsonc`).
2. **Primary + Standby Workers for Every Role Surface:**
   - `water` (`water-2` standby) — Customer API + Cron
   - `water-vendor` (`water-vendor-2` / `water-ops` standby) — Vendor API
   - `water-rider` (`water-rider-2` / `water-ops` standby) — Rider API
   - `water-admin` (`water-admin-2` standby) — Admin BFF API
   - `water-track` (`water-track-2` standby) — Tracking DO / WS
3. **Gateway Health-Aware Routing & Circuit Breaker (`src/entry_gateway.py`):**
   - `resolve_upstream_chain(path)` returns ordered `[primary_binding, standby_binding, tertiary_binding]`.
   - Tracks 20s per-binding circuit state. Automatically fails over on unbound/exception or retryable `502/503/504` (only for safe methods `GET/HEAD/OPTIONS` or requests carrying `Idempotency-Key`, or before upstream execution on connection/binding failure — never double-submitting non-idempotent writes!).
   - Emits `X-Gateway-Worker`, `X-Upstream-Binding`, and `X-Failover-From` headers + expanded `/gateway/health`.
4. **Client Failover (`apps/user_app_donor`, `vendor_app`, `rider_app`, `admin_app`):**
   - Flutter `ApiClient` accepts ordered fallback bases (`SHODASHA_API_FALLBACK_BASES`) and rotates on socket/timeout/`502/503/504` (safe reads / idempotent retries), while persisting & forwarding `X-D1-Bookmark`.
   - Admin `worker-client.server.ts` fails over `WATER_API` -> `WATER_API_STANDBY` / `OPS_API` -> `OPS_API_STANDBY` and fallback HTTP URLs, forwarding `X-D1-Bookmark`.

---

## 3. Data Model, Margin Math & All-App DB Truth

- **Migration `049_customer_margin_override.sql`:**
  - `vendor_profile.vendor_customer_margin_paise INTEGER` (nullable; `NULL` -> `0`, default ₹0 Admin margin on vendor-added customers).
  - `vendor_customer_rates.admin_margin_paise INTEGER` (nullable; `NULL` -> inherit vendor setting).
  - Seed `config` keys `default_vendor_buy_paise = '2300'`, `default_customer_sell_paise = '3000'`.
- **Margin Resolution (`customer_rate_repo.py`):**
  - Vendor-added (`created_via == 'vendor'`): `sell = custom.container_paise ?? vendor.sell`; `margin = clamp(custom.admin_margin_paise ?? vendor.vc_margin ?? 0, 0, sell)`; `buy = (sell - margin) if margin > 0 else 0`.
  - App-acquired (`created_via == 'app'`): `buy = vendor.buy`; `sell = vendor.sell`; `margin = max(0, sell - buy)`.
  - Zero `base_sell_paise = 3000` overrides anywhere; `quotes.py` reads live `deposit_paid` from `LedgerRepo` to match `OrderService.create()`.
- **Admin Endpoints & UI:**
  - `PATCH /v1/admin/vendors/{id}/pricing` adds optional `vendor_customer_margin_paise` (`0..5000`), reprices pending vendor-added customer COD orders if needed, invalidates cache, and bumps write fence.
  - `PATCH /v1/admin/users/{id}/margin` sets `admin_margin_paise` (`null` or `0..10000`) for vendor-added customers, reprices pending COD orders, audits before/after, invalidates cache, and bumps write fence.
  - `AdminReadRepo.user_detail` returns live `pricing` breakdown; Admin Web (`vendor-detail.tsx`, `vendors.tsx`, `add-vendor-dialog.tsx`, `user-detail.tsx`) removes `2300`/`3000` fallbacks and adds margin override controls.
- **User App UI & Vendor-Customer Sync:**
  - `BookingSheet` / `BookingController` / `PlanBuilderSheet`: immediate quote/estimate invalidation (`'Updating…'`), sequence-gated server fetches, Pay/Confirm disabled until current hash & latest seq match.
  - `SubscriptionService.list()` & `SubscriptionEntry.fromApi()`: return & parse real `schedule_type`, `billing_mode`, `payment_method`, `container_paise`, and active `today_order` (`delivery_otp`) even for non-`sub:` vendor/dispatch orders.
  - `vendor_app` & `rider_app`: read DB defaults via `/vendor/profile` (`default_container_paise`) and treat null customer rates as `'Rate pending'` / `'—'` rather than hardcoded `₹30` or `₹0`.
