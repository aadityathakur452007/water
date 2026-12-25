# Spec — Real-Time DO `NOTIFY`, Cross-Worker RYW, Lease Cache Versioning & Strict Money Integrity

> **Status:** DRAFT SPEC (`2026-12-25`) — awaiting explicit owner approval before any implementation (`AGENTS.md` Rule 1).
> **Target Branch:** `061-realtime-notify-ryw-cache-money` off `main` (`f23e926`, D1 head = `050_household_rbac.sql`).
> **Skills Loaded:** `design-patterns` (reusing `TrackingShardDO` + `edge_cache`), `user-flows` (WS push + fallback recovery sequences), `ssdlc` (STRIDE threat model + cross-tenant tag isolation).

---

## 1. Executive Architecture (Minimum Code That Scales Without Overloading D1)

Cloudflare D1 is HTTP/RPC SQLite without Postgres `LISTEN`/`NOTIFY`. Because every D1 mutation passes through our Workers API, **the API mutation path itself emits the invalidation signal immediately after `conn.commit()`**:

1. **Option A (`LISTEN`/`NOTIFY` via existing `TrackingShardDO` + WebSocket Hibernation):**
   - Zero new Durable Object class, zero Redis/Kafka, **0 CPU cost for idle WebSocket connections** via `ctx.acceptWebSocket(server, tags)` in [tracking_shard.py](file:///c:/Users/Hp/Water/workers/api/src/app/durable_objects/tracking_shard.py).
   - Signals carry **tiny IDs/scopes only** (`{"type":"sync","scope":"orders","id":"...","v":123}`) — never full payloads or guarantees. Clients refresh affected views immediately on signal arrival and stretch periodic polling from `45s–60s` down to a `180s–300s` safety fallback (recovering missed events after disconnects).
2. **Global Read-Your-Writes (RYW) with `15s` Primary Pin → Replica/Cache Return:**
   - Every request that writes to D1 automatically marks a **`15s` `write_fence`** (`actor_fp:<hash[:16]>` + target subjects like `entity:<head_id>`, `vendor:<vid>`) AND emits `X-D1-Bookmark`.
   - Reads inside the 15s fence hit `DB.withSession("first-primary")` (never stale replica). After 15s (or once the bookmark is satisfied), reads return automatically to nearest D1 read replicas (`first-unconstrained` / `X-D1-Bookmark`) and edge cache.
3. **True Cross-Worker Cache Lease Versioning (`PRICING_CACHE` KV + Epoch Keys):**
   - Provision and bind a single Cloudflare KV namespace (`PRICING_CACHE`) across all active + standby Workers in `workers/api/wrangler*.jsonc`.
   - Embed monotonic KV/L1 version epochs (`v={epoch}`) directly inside cache keys in [edge_cache.py](file:///c:/Users/Hp/Water/workers/api/src/app/core/edge_cache.py), [customer_rate_repo.py](file:///c:/Users/Hp/Water/workers/api/src/app/repositories/customer_rate_repo.py), [catalog.py](file:///c:/Users/Hp/Water/workers/api/src/app/api/v1/catalog.py), and [memo.py](file:///c:/Users/Hp/Water/workers/api/src/app/core/memo.py), fixing today's disconnected `bump_epoch()` bug so updates across `water-admin`, `water-vendor`, `water-rider`, and `water` invalidate globally at once.
4. **Zero-Assumption Server-Truth Money Math:**
   - Eliminate all hardcoded `rate_container_paise` (`3000`), `deposit_per_jar_paise` (`0` vs `15000`), and silent `|| 1` jar quantity assumptions; route all rate/deposit lookups through one versioned DB `ConfigRepo` lease (`fail closed` on invalid/missing money config, explicit `0` vs `N` delivery counts).
   - Harmonized with [Feature_docs/growth-deposit-ops-expansion/spec.md](file:///c:/Users/Hp/Water/Feature_docs/growth-deposit-ops-expansion/spec.md) (`051`/`052`): does **not** alter `RiderPodIn.fulls_given` or damage-charge fee policy (`₹0` upfront deposit / `₹650` damage) — only removes unsafe silent fallback constants on existing endpoints cleanly.

---

## 2. Gap Audit Baseline (Verified in Current Repo)

| Layer | What Exists Today | Gap Fixed by This Spec |
|---|---|---|
| **Client Polling** | Vendor route `45s`, Rider route `45s`, Donor active orders `60s`, Admin metrics/stops `60s` | Clients push-refresh via DO WS (`{"type":"sync",...}`), relaxing fallback timers to `180s`–`300s` (~75–85% fewer idle D1 `SELECT`s) |
| **WS Subscriptions** | Vendor/Rider/Admin/Tracked-Order on `TrackingShardDO` (`water-track`), but `/internal/order-event` unused | Emit `sync` signals from post-commit mutations; add lightweight Customer events WS (`/v1/customer/events/ws`); fix household `entity_user_id` check in [ws_edge.py](file:///c:/Users/Hp/Water/workers/api/src/app/api/ws_edge.py#L36-L48) |
| **D1 RYW Fencing** | Manual `mark_write_fence` on pricing, household & admin suspend; Flutter echoes `X-D1-Bookmark` | Automatic `15s` post-write `actor_fp` + `entity` fence on *any* DB write via `D1Conn.wrote` + `trace_middleware`; propagate `X-D1-Bookmark` in Admin Web [worker-client.server.ts](file:///c:/Users/Hp/Water/apps/admin_app/src/server/worker-client.server.ts) |
| **KV & Epochs** | `edge_cache.py` checks optional `PRICING_CACHE`, but `wrangler*.jsonc` binds no KV; `bump_epoch()` unused in cache keys | Bind real `PRICING_CACHE` KV in `wrangler*.jsonc`; store `epoch:{scope}` in KV + include `v={epoch}` in all lease keys |
| **Money Config** | `quotes.py`, `orders.py`, `catalog.py`, `subscription_service.py`, `scheduler.py` fall back to `Settings` / `15000` / `\|\| 1` | Single DB `ConfigRepo` lease for container/deposit defaults (`net` deposit everywhere); stop `\|\| 1` fabrication in `vendor/*` |

---

## 3. Data Classification & STRIDE Threat Model (SSDLC Phase 1–2)

- **Trust Boundaries:** Client (`user_app_donor`, `vendor_app`, `rider_app`, `admin_app`) ↔ Cloudflare Gateway (`water-gateway`) ↔ Surface Worker (`water`, `water-vendor`, `water-rider`, `water-admin`, `water-track`) ↔ Internal DO / `PRICING_CACHE` KV / D1 Primary & Replicas.
- **Signals contain NO PII, NO OTPs, NO money totals** — only opaque `{type: "sync", scope, id?, epoch}` notifications; clients still fetch authorized state over authenticated REST endpoints enforcing `require_household_scope` / `require_role`.

| Threat | Vector | Mitigation |
|---|---|---|
| **Spoofing / Cross-Tenant WS Snooping** | Malicious user subscribes to another `vendor:{id}`, `entity:{head_id}`, or `admin` channel | [ws_edge.py](file:///c:/Users/Hp/Water/workers/api/src/app/api/ws_edge.py) validates D1 session OR HMAC WS ticket, enforces role, resolves `entity_user_id` via `household_members`, and assigns DO tags server-side only (never trusting client tag params). |
| **Tampering (`X-D1-Bookmark` / Headers)** | Client sends forged `X-D1-Bookmark` or floods `X-Read-Fresh: 1` to force primary D1 exhaustion | Malformed bookmarks fall back safely in D1 Sessions; `X-Read-Fresh: 1` allowed only for authenticated sessions under active rate/throttle limits; cache keys/epochs never accept client overrides. |
| **Repudiation / Stale Money Calc** | Vendor delivery or quote uses fallback `3000`/`15000`/`\|\| 1` after partial write | Fail closed (`503`/`422`) or read authoritative DB `ConfigRepo` lease with `v={epoch}`; store exact `fulls_given` (`0` stays `0`, never `1`). |
| **Information Disclosure via Signal** | Broadcast leaks order items, phone, or dues | Signals carry only `type="sync"`, `scope`, optional UUID `id`, and server timestamp/epoch; unauthorized sockets never join foreign tags; `receiver` tabs ignore wallet/billing scopes. |
| **DoS (WS / DO Fan-Out Flood)** | Rapid order retries flood DO shards or unassigned pool fans out across shards | `TrackingShardDO` shares existing `2` shards (`shard_for_vendor`) + one `"signal-hub"` instance; coalesce duplicate signal broadcasts inside a `250ms` micro-window per tag in DO memory; non-blocking fire-and-forget post-commit emit (signal failure never fails a committed write). |
| **Elevation via Cached Stale Role/Price** | Demoted member or repriced customer hits stale L1 isolate cache | `mark_write_fence(actor_fp, household, ttl_s=15.0)` written to KV + `epoch:{scope}` incremented in KV invalidates every Worker isolate immediately. |

---

## 4. Real-Time DO `NOTIFY` Flow & Fallback Recovery (`user-flows` Skill)

```mermaid
sequenceDiagram
    participant C1 as Actor A (Customer / Admin / Vendor)
    participant API as Workers API (deps + routes)
    participant D1P as D1 Primary (first-primary)
    participant KV as PRICING_CACHE KV
    participant DO as TrackingShardDO (WS Hibernation)
    participant C2 as Listening Clients (Vendor / Rider / Household / Admin)

    C1->>API: POST/PATCH mutation
    API->>D1P: withSession("first-primary") write + COMMIT
    API->>KV: mark_write_fence(actor_fp, entity, ttl=15s) + bump_epoch(scope)
    API--)DO: POST /internal/notify {targets, scope, id} (non-blocking)
    API-->>C1: 200/201 + X-D1-Bookmark (client pins 15s RYW)
    DO-->>C2: WS push {"type":"sync","scope":"orders","id":"..."}
    C2->>API: Debounced GET (with X-D1-Bookmark / fence -> first-primary inside 15s)
    Note over API,KV: After 15s fence expiry, routine reads return to D1 replica + versioned L1/L2/KV cache
```

### Channel & Trigger Matrix

| Channel / WS Route | DO Instance & Tags | Emitting Mutations (Post-Commit) | Client Action & Fallback Timer |
|---|---|---|---|
| `/v1/vendor/tracking/ws` | `shard-{vid % N}`: `vendor:{vid}` (+ `pool` broadcast across `0..N-1` when `assigned_vendor_id IS NULL`) | Customer `order.create/cancel/reschedule/confirm`, `extra_request`, `dues_request`, Rider `pod/fail/assign` | Refresh `routeController.load()` + `refreshPlaced()`; discovery timer `45s` → **`180s`** when `WS == live` (re-fetch once on WS reconnect) |
| `/v1/rider/tracking/ws` | `shard-{vid % N}`: `rider:{uid}` | Vendor `route.assign/reassign/bulk_assign`, Customer `cancel/reschedule`, Admin `suspend` | Refresh `routeController.load()`; duty poll `45s` → **`180s`** when `WS == live` |
| `/v1/customer/events/ws` *(new)* + `/v1/orders/{id}/tracking/ws` | `"signal-hub"` (`entity:{entity_user_id}`, `actor:{actor_user_id}`) + `shard-{vid % N}` (`order:{oid}`) | Vendor `accept/dispatch/pod/fail`, Customer/Co-Manager `order.create/cancel`, Head `household` invite/role/remove | Refresh affected controller (`orders.refresh()`, `household.load()`); active-order timer `60s` → **`180s`** when `WS == live` |
| `/v1/admin/tracking/ws` | `shard-0..N-1`: `admin` | `order.create/fail`, `complaint.created`, `leave_requested`, `rider_pod` | Refresh live fleet/sidebar badge counts (`nav-main.tsx` / `stop-list.tsx`) `60s` → **`180s`** when `WS == live` |

*(No changes required to SQLite D1 tables — zero new D1 migration needed for DO signals or KV cache versioning.)*

---

## 5. Exact Engineering Changes Required Across Components

### 5.1 Cloudflare Infrastructure (`workers/api/wrangler*.jsonc`)
- Provision one Cloudflare KV namespace **`PRICING_CACHE`** (prod + preview/staging IDs) via logged-in `wrangler kv namespace create PRICING_CACHE`.
- Add `"kv_namespaces": [{"binding": "PRICING_CACHE", "id": "..."}]` to `wrangler.jsonc`, `wrangler.standby.jsonc`, `wrangler.vendor.jsonc`, `wrangler.vendor-standby.jsonc`, `wrangler.rider.jsonc`, `wrangler.rider-standby.jsonc`, `wrangler.admin.jsonc`, `wrangler.admin-standby.jsonc`, `wrangler.ops.jsonc`, and `wrangler.track.jsonc`.
- Bind `"TRACKING_SHARD"` (`script_name: "water-track"`) on all standby Workers (`wrangler.standby.jsonc`, `wrangler.vendor-standby.jsonc`, `wrangler.rider-standby.jsonc`, `wrangler.admin-standby.jsonc`) as well so failover Workers can also emit `NOTIFY` signals.

### 5.2 Auto RYW Fence + Distributed Epoch Cache (`workers/api`)
- **`src/app/db_d1.py`**: Track `self.wrote: bool = False` on `D1Conn` and `AsyncSqliteConn` whenever `execute()`/`batch()` runs a non-read SQL statement (`not _is_read(...)`).
- **`src/app/api/deps.py`**:
  - In `get_db_conn`: check `has_write_fence("pricing:global", f"actor_fp:{fp}", f"entity:{eid}", env=env)` where `eid` (optional header/cached actor-entity map or post-auth re-check if needed) routes pinned actors/entities to `withSession("first-primary")`.
  - In `trace_middleware`: if `method not in ("GET", "HEAD", "OPTIONS")` or `getattr(db_conn, "wrote", False)` and `status_code < 500`, automatically record `actor_fp:{fp}` (15s TTL) via `mark_write_fence` when `fp` is present, and emit `X-D1-Bookmark`.
- **`src/app/core/edge_cache.py` & `src/app/core/memo.py`**:
  - Upgrade `bump_epoch(scope, env=...)` and `get_epoch(scope, env=...)` to persist monotonic epoch values in `PRICING_CACHE` KV (`epoch:{scope}`) with a `2s` local L1 cooldown (bypasses immediately when local write bumped it).
  - Embed `v{epoch}` inside keys in `customer_rate_repo.py` (`s{scope}:v{ep}:cfg:pricing_defaults`, `s{scope}:v{ep}:pricing:user:{uid}:b{...}`), `catalog.py`, and `memo.py` (for `vendor-analytics:{vendor_id}`), replacing broken isolate-only invalidations.
- **`apps/admin_app/src/server/worker-client.server.ts`**:
  - Read `X-D1-Bookmark` from upstream Worker responses and forward the client/session bookmark on subsequent BFF calls (`X-D1-Bookmark` header) so Admin SSR/actions get seamless RYW.

### 5.3 DO `NOTIFY` Signal Emitter (`workers/api` + 4 Clients)
- **`src/app/durable_objects/tracking_shard.py`**:
  - Support `tag` subscriptions for `entity:{entity_id}` & `actor:{actor_id}` on `"signal-hub"` and add `/internal/notify` endpoint (`{tags: [...], scope, id?, actor_id?}`) broadcasting `{"type":"sync","scope":...,"id":...,"server_ts":...}` via `ctx.getWebSockets(tag)`.
- **`src/app/services/realtime_notify.py` *(new helper, ~60 lines)***:
  - `async def emit_sync_signal(env, *, vendor_id=None, rider_id=None, entity_user_id=None, actor_user_id=None, order_id=None, admin=False, scope="orders", resource_id=None)` — sends non-blocking internal DO fetches cleanly (swallows errors + never blocks commit/response; uses `asyncio.create_task` or bounded await with short timeout inside Workers).
- **`src/app/api/ws_edge.py` & `src/app/api/v1/tracking.py`**:
  - Fix `_auth_d1_user` in `ws_edge.py` to honor `household_members` (`entity_user_id` + `head_suspended`), matching `tracking.py`.
  - Add `/v1/customer/events/ws` (auth via Bearer/WS ticket, subscribes customer/member to `"signal-hub"` tags `entity:{entity_user_id}` and `actor:{actor_user_id}`).
- **Mutation Emit Points (`order_service.py`, `vendor/routes.py`, `vendor/fleet_and_profile.py`, `household_service.py`, `dues_collection_service.py`, `complaints.py`)**:
  - Call `emit_sync_signal(...)` after commit for placed/assigned/dispatched/delivered/cancelled orders, extra jar requests, dues requests, and household role/member changes.
- **Clients (`apps/vendor_app`, `apps/rider_app`, `apps/user_app_donor`, `apps/admin_app`)**:
  - Handle incoming `type == "sync"` frames over WebSocket with a `400ms` debounce before triggering targeted `refresh(silent: true)`, extend fallback poll timers (`45s/60s` → `180s`) ONLY when the WebSocket is actively connected (`live`), and trigger a catch-up `refresh()` on WS reconnect.

### 5.4 Money Integrity Hardening (`workers/api`)
- **Single Config Lease (`customer_rate_repo.py` / `config_repo.py`)**:
  - Add `ConfigRepo(conn).money_rates()` (backed by versioned `edge_cache`) returning DB-authoritative `container_sell_paise`, `vendor_buy_paise`, `deposit_per_jar_paise`, and `damage_charge_per_jar_paise`.
  - Wire `catalog.py`, `quotes.py`, `orders.py`, `subscription_service.py`, `scheduler.py`, and `ops_support.py` to read from this single DB helper instead of `get_settings().deposit_per_jar_paise`, `rate_container_paise`, or `or 15000`.
- **Net Deposit Everywhere**: Ensure `subscription_service.estimate_first_cycle` and `scheduler` compute `max(0, deposit_paid - deposit_refunded)` cleanly matching `OrderService.create()`.
- **Remove Silent `|| 1` Jar Assumptions**:
  - In `vendor/fleet_and_profile.py` and `vendor/sheet_and_analytics.py`, respect explicit `0` (`fulls_given == 0`) instead of `fulls_given or fulls_exp or 1`; only treat `None` as unset.

---

## 6. Verification & Regression Test Plan

1. **Backend (`workers/api/tests/test_realtime_ryw_cache.py`)**:
   - Mock `PRICING_CACHE` KV + two simulated isolate `edge_cache` / `memo` instances: verify `mark_write_fence(actor_fp, ttl_s=15.0)` pins subsequent reads to `first-primary` across Workers/isolates for `15s` and resumes replica reads at `t > 15s`.
   - Verify `bump_epoch()` + `get_epoch()` persists in KV and invalidates cached `default_vendor_pricing` / `resolve_customer_pricing` / `catalog` immediately across Workers without waiting for 900s TTL.
   - Verify `TrackingShardDO` `/internal/notify` routes `sync` messages only to matching `vendor:{vid}`, `rider:{uid}`, `entity:{eid}`, `actor:{aid}`, `order:{oid}`, and `admin` tags, and verify `ws_edge._auth_d1_user` resolves `household` `entity_user_id` & rejects `head_suspended`.
   - Money invariant tests: verify zero fallback to hardcoded `3000`/`15000`, verify DB `config` change updates `catalog`/`quotes`/`orders`/`estimate` in lockstep, verify net deposit (`paid - refunded`) parity, and verify explicit `fulls_given = 0` stays `0` (`₹0` bill, never `|| 1`).
2. **Existing Regressions**: Re-run full `workers/api` (`uv run pytest -q`), `apps/user_app_donor`, `apps/vendor_app`, `apps/rider_app` (`flutter analyze` + `flutter test`), `apps/admin_app` (`npx tsc --noEmit`), and validate all 13 `wrangler*.jsonc` configs.
