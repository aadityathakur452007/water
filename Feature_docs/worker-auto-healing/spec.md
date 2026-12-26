# Worker Auto-Healing — Health-Aware Routing, D1 Protection & Side-Effect Queues

**Status:** APPROVED + IMPLEMENTED 2026-12-26 (Phases 0–1 + Phase 2 notify-queue slice; `rollup-batch`/`scheduler-jobs` queues deferred to follow-up slices — see `plan.md`). Deployed to all production Workers from branch `062-worker-auto-healing`.
**Date:** 2026-12-26
**Branch (proposed):** `062-worker-auto-healing`, stacked on `061-growth-deposit-ops-expansion` tip (`6fb9f8f`, currently deployed to prod but unmerged).
**Skills applied:** `cloudflare` (product/limit verification), `wrangler` (deploy/ops mechanics).
**Owner decisions locked 2026-12-26:** account = **Workers Free**; Phase 1 priority = **health + D1 protection**; Queues scope = **side-effects only**; breaker state = **shared (KV transitions) + cron monitor**.

---

## 1. Problem statement

Today the platform runs 13 hand-deployed Worker scripts (active + standbys + 3 gateways, same Python codebase) plus `shodasha-admin`. Scaling/failure handling is manual and partial:

- Workers *scripts* cannot scale capacity — Cloudflare auto-scales **isolates**; deploying more script names adds routing redundancy, not throughput.
- Gateway failover exists (`entry_gateway.py`: primary → standby → ops chain, 20s per-binding circuit breakers, idempotency-safe retry) but breaker state is **per-isolate in-memory**: it resets on isolate churn, differs per PoP, and an unhealthy-but-responsive worker (slow, D1-overloaded) is not detected by status code alone.
- D1 is a **single-threaded database** (one Durable Object behind it): throughput ≈ 1 ÷ average query duration; excess load queues, then fails with `overloaded` errors. Our in-worker primary-read circuit (15s) helps reads only.
- "Connection pool" on Workers = **max 6 simultaneous subrequests waiting for headers per invocation** (D1/KV/fetch/queue sends all count). No pooling API exists; discipline = batching + serialization.
- Free-plan ceilings are hard budget failures: **100,000 requests/day** (Error 1027 hard stop), D1 500 MB/db, Queues 24h retention, 50 subrequests/invocation, 10ms CPU — every design choice below is budgeted against these.
- Deploy is manual (`pywrangler deploy` ×13 + admin build). A bad deploy today needs manual rollback.

**Goal:** a system that (a) detects unhealthy/overloaded workers and stops sending them traffic, (b) protects D1/KV/cache budgets so overload degrades gracefully instead of cascading, (c) absorbs bursts of non-critical work in Queues, and (d) makes every failure response deterministic (typed errors, safe retries, no partial money states) — all inside Free-plan limits, with explicit Paid upgrade triggers.

## 2. Verified platform facts (Cloudflare docs, fetched 2026-12-26)

| Fact | Limit / behavior | Design consequence |
|---|---|---|
| Workers scaling | Isolates auto-scale globally; no general RPS limit | No autoscaler/autoprovisioning needed or possible; "prune" = retire standby script names, not capacity |
| Workers Free requests | 100,000/day, then Error 1027 | Request budget guard + shedding priorities (§5.4); monitor at 70%/90% |
| Workers CPU | Free 10ms; Paid default 30s (max 5min) | Keep handlers lean (already ~2ms avg class); heavy jobs → Queue consumers/DO |
| Memory | 128MB/isolate; runtime spawns new isolate instead of killing in-flight | No action; avoid buffering large bodies |
| Simultaneous subrequests | 6/invocation (waiting-for-headers phase) | §6 connection budget rules |
| D1 throughput | Single-threaded; 1ms avg query ⇒ ~1,000 qps ceiling; queue→`overloaded` error | `batch()` (counts as 1 query), indexes, read replicas, write shedding (§5.3) |
| D1 size | 500MB Free / 10GB Paid per DB | Current ~1MB; revisit only on growth |
| D1 queries/invocation | 1,000 Free | Our handlers use ~14 — large headroom; keep batched reads |
| KV (Free) | 100k reads/day, 1k writes/day per account | Health state written **only on transitions**, never per-probe (§5.2) |
| Queues | 5,000 msg/s per queue; batch ≤100; ≤250 concurrent consumers; retries ≤100; retention 24h Free / ≤14d Paid; 25GB backlog | Side-effect queues viable on Free if drained <24h + DLQ alerting (§5.5) |
| Cron triggers | 5/account Free | Budget: existing `water` */15 + 1 monitor cron max |
| Service bindings | Zero-latency worker-to-worker, share 6-connection limit | Gateway chain stays binding-based (faster than DNS Load Balancer) |

## 3. Goals / non-goals

**Goals**
1. Unhealthy or overloaded surface workers stop receiving traffic within one breaker window, consistently across PoPs/isolates (shared state), and rejoin only after a successful half-open probe.
2. D1 overload never cascades into 500 storms or partial money writes: reads degrade to stale cache, writes return typed `503 + Retry-After`, in-flight money ops complete or roll back via existing idempotency keys.
3. Burst side-effects (notifications, rollups, scheduler reminders, sync signals) absorb spikes in Queues with DLQ instead of occupying request budget/CPU.
4. Free-plan budgets (requests/day, KV writes, subrequests) are measured and guarded with explicit shed order.
5. Bad deploys roll back in minutes (Versions gradual deploy + rollback), deploys triggered by merge-to-`main` CI (exists) instead of manual `pywrangler` runs.

**Non-goals (explicit)**
- No custom-domain Cloudflare Load Balancer ($ add-on) in Phase 1 — binding-level breakers are faster and free. Revisit only with a custom domain.
- No async orders/payments/PoD. Money-path writes stay synchronous, transactional-per-handler, idempotent.
- No D1 sharding/multi-DB until measured throughput/size demands it (Phase 3 trigger).
- No Workers Paid upgrade in Phase 1 — upgrade is a measured decision (§8 triggers), not a precaution.

## 4. Current state (as-built, verified)

- **Routing:** 3 gateway workers → service bindings per surface (`WATER_USER/VENDOR/RIDER/ADMIN/TRACK` → `*_STANDBY` → `WATER_OPS`), 20s breakers, diagnostic headers (`X-Gateway-Worker`, `X-Upstream-Binding`, `X-Failover-From`), safe-retry only for idempotent requests.
- **BFF:** `shodasha-admin` → `WATER_API` binding (→ `water-admin`), standby binding optional; `OPS_API` → `water-ops`.
- **Data:** D1 primary writes; read replication with `withSession` + 15s `actor_fp` RYW fence + `X-D1-Bookmark`; edge cache = L1 leases + `caches.default` + KV `PRICING_CACHE` epochs (single-flight, stale-on-error already).
- **Realtime:** DO WebSocket hibernation signals (`shodasha:sync`) with stretched polling fallback — already a graceful-degradation pattern queues must not break.
- **Gaps:** breaker state per-isolate; no active health probing; no D1-overload response contract at gateway level; no Queues (side-effects run inline); no request-budget guard; deploy manual.

## 5. Target design

### 5.1 Topology

```text
Flutter apps / Admin BFF
        │
        ▼
┌──────────────────────── GATEWAYS ×3 (existing) ────────────────────────┐
│ route chain per surface → binding breaker v2 (§5.2)                     │
│ passive health from real traffic + shared KV transition state           │
│ rate limits per surface/IP (existing) + budget shed order (§5.4)        │
└──────┬───────────────┬──────────────┬───────────────┬──────────────────┘
       ▼               ▼              ▼               ▼
  water / water-2  water-vendor…  water-rider…   water-admin / water-ops
       │               │              │               │
       └───────────────┴────── D1 (primary writes · replicas reads) ──────┘
       │               │              │
       ├─► Queues (side-effects) ─► consumers ─► D1 batch writes / DO notify
       └─► KV PRICING_CACHE epochs + edge cache (stale-on-error)
Cron monitor (in `water` cron): probe /health ×13 every 5 min ─► transition-only KV writes
```

### 5.2 Health-aware routing (Phase 1)

- **Passive signals (zero extra requests):** gateway already observes status/latency per binding. Extend breaker inputs: 5xx rate, p95 latency vs surface budget, D1-overload error class passthrough headers from surface workers.
- **Shared state, transition-only writes:** KV keys `health:{surface}:{binding}` ∈ `{ok, open}` + `until` timestamp, written **only when state changes** (expected «1k KV writes/day Free budget). Each isolate caches state with the existing 2s epoch-poll pattern (`edge_cache`) — reads are L1/KV-cached, writes rare. Stale/absent state ⇒ assume ok (fail-open to primary, breaker still trips locally).
- **Half-open:** when cooldown expires, exactly one probe request (real traffic flagged, or monitor's `/health`) decides re-admission; success closes circuit + writes transition, failure re-opens with backoff (20s → 60s → 120s cap).
- **Active monitor:** extend existing `water` cron (*/15) — or one added 5-min cron (Free allows 5/account) — to `fetch` each surface `/health` (13 probes ≈ 3.7k req/day at 5-min cadence, ~4% of budget; sequential in one invocation stays under 50 subrequests). Monitor only *publishes transitions* found via KV read-modify-write, and emits Analytics Engine counters for trips/probes. It never sits in the request path.
- **Slow-but-200 detection:** surface workers add `X-Shed-Class` response header when serving from stale cache or when D1 latency budget exceeded; gateway treats repeated shed-class responses as degradation signal (open circuit to standby, which likely shares the same D1 — see §7 note: standbys share D1, so D1 overload ≠ worker fault; gateway must shed, not just fail over, when *all* bindings report D1 overload).

### 5.3 D1 protection (Phase 1)

- **Batch discipline:** multi-statement reads/writes via `conn.batch()` (1 query against invocation budget, 1 round-trip). Audit of hot paths already batched (rollups, sync) — extend to remaining sequential loops found in Phase 0 profiling.
- **Overload response contract:** catch D1 overload-class errors in `D1Conn` → set surface shed flag for 15s (existing primary circuit pattern generalized):
  - Reads: serve L1/KV stale lease (`stale-lkg` already in edge cache) else replica read; never 500 for cacheable GETs.
  - Writes: return `503 {code:"D1_OVERLOADED", retry_after_s}` — clients already retry (mobile `retryPost` on quotes/estimates; extend safe-retry list to idempotent POSTs only, always with idempotency keys).
- **Write coalescing:** rollup bumps + notification feed inserts move to Queue consumers (§5.5) writing via `batch()` of ≤100 — converts 1000 small writes into batches, respecting D1 single-thread throughput.
- **Read-your-writes preserved:** existing 15s fence + bookmarks unchanged; shedding never serves pre-write stale to the *acting* user (fence forces primary or typed error).

### 5.4 Request-budget & shedding (Free plan, Phase 1)

- **Counters:** Analytics Engine events for shed/breaker/D1-overload occurrences (rare-event writes only — no per-request writes on Free).
- **Budget visibility:** daily request totals from Cloudflare GraphQL Analytics (admin-side script in `workers/api/scripts/`, read-only token/OAuth) — v1 is manual/weekly; automation via Workers Paid triggers (§8).
- **Shed order when budget pressure detected (manual flag in KV `budget:shed` set by operator/script):** (1) stale-cache reads only, (2) pause scheduler-originated writes, (3) 429 on non-critical surfaces (tracking pings already DO-batched), (4) never shed auth or money writes — those fail typed instead of silently queuing.

### 5.5 Queues for side-effects (Phase 2, consumer in same scripts)

| Queue | Producer (post-commit only) | Consumer work | Idempotency / failure |
|---|---|---|---|
| `notify-dispatch` | order/dispatch/household services after commit | DO `/internal/notify` signal (replaces inline call) | At-least-once; DO handler already coalesces 250ms — duplicates harmless |
| `rollup-batch` | PoD/counter-sale/daily-sheet commits | `vendor_day_rollup` delta upserts via `batch()` | Delta keys per (vendor, day, ref) — replay-safe |
| `scheduler-jobs` | cron `water` | reminders/dunning/purge ticks fanned out per chunk | Each job carries target id; replays skip completed (existing CAS) |
| `dead-letter` (DLQ per queue) | Queue retry exhaustion (≤100) | Operator review via admin page (list/replay) — no auto-replay to money paths | Alert counter on DLQ arrival |

Python Workers queue-consumer handlers added to surface entries; consumers respect 6-connection budget by sequential batch processing. Free retention 24h ⇒ consumers must drain <24h; DLQ depth >0 for 1h = alert (Phase 2 exit criterion).

### 5.6 Failure handling matrix (mid-request failures)

| Failure moment | System behavior | User-visible result |
|---|---|---|
| Worker isolate crashes mid-handler | Binding fetch throws → gateway trips breaker, retries next binding **only if idempotent or idempotency-keyed**; else typed `502` | Safe retry or clear error; no double-charge (keys) |
| D1 overloaded during money write | Statement fails before commit (D1 per-statement atomicity) → handler returns `503 D1_OVERLOADED`; no partial ledger (single-statement/batched txs only) | Client retries with same key; ledger consistent |
| Surface worker down, standby up | Breaker opens ≤20s (shared state: ~seconds), traffic shifts | Brief latency blip, no errors after trip |
| All bindings D1-overloaded (shared DB) | Gateway shed mode: stale reads, typed 503 writes (§5.3) | Degraded but alive; recovers automatically |
| KV unavailable | Epoch reads fall back to L1/DB (existing try/except) | Slightly more D1 reads; no outage |
| Queue backlog grows | Consumers ≤250 concurrent batch-drain; producers unaffected (post-commit) | Notifications/rollups lag; orders unaffected |
| Bad deploy | Versions gradual rollout (1%→25%→100%) + one-command rollback to prior version (data untouched) | Rollback in minutes; migrations additive-only rule prevents schema breakage |
| Free daily request cap hit (1027) | Platform hard stop — prevented by §5.4 monitoring; shed flag set at 70% | Operator paged by counter script before hard stop |

### 5.7 Connection-budget rules (the "pool")

1. Per invocation: ≤6 concurrent header-waiting subrequests — serialize independent D1/KV/fetch calls into `batch()` or sequential awaits; never `Promise.all`-style fan-out >4.
2. `batch()` = 1 query + 1 round-trip — default for ≥2 statements.
3. Cache-first reads (L1 → KV epoch → D1), single-flight on misses (existing).
4. BFF→binding and gateway→binding calls count toward the caller's 6 — gateway chains must stay sequential (already), never parallel-probe in-request.
5. Queue sends are fire-and-forget post-commit (1 subrequest, batched `sendBatch` ≤100 msgs/256KB).

## 6. Rollout phases

- **Phase 0 — Measure (no behavior change):** confirm Free-plan counters baseline (requests/day, D1 rows read/written via dashboard/GraphQL), add Analytics Engine counters for breaker trips + D1 errors, profile hot handlers for sequential-query loops. Exit: baseline numbers recorded in spec addendum.
- **Phase 1 — Health + D1 protection:** breaker v2 (shared transition state, half-open, backoff), cron health monitor, D1 overload contract + shed responses, budget shed flag. Exit: kill-test — deploy a deliberately failing version to a standby binding, verify traffic shifts <60s and recovers; D1 overload simulated via load script → stale reads + typed 503s, zero 500s on cached GETs.
- **Phase 2 — Queues:** `notify-dispatch`, `rollup-batch`, `scheduler-jobs` + DLQs + admin DLQ view. Exit: side-effect lag dashboards, DLQ test message round-trip, 24h-drain verified.
- **Phase 3 — Only if triggers hit (§8):** Workers Paid upgrade evaluation, CF Load Balancer for custom domain, D1 read-replica tuning or tenant sharding study.

## 7. Known constraints & risks

- Standbys share the same D1 — worker failover does **not** cure DB overload; §5.3 shedding is the cure, failover cures code/isolate faults. Spec keeps these signals separate.
- Free KV write budget (1k/day) forbids per-probe state writes — transition-only design is mandatory, not stylistic.
- Free queue retention 24h: a consumer outage >24h loses side-effects; mitigated by DLQ + counters, accepted until Paid trigger.
- Python Workers queue-consumer API surface is thinner than JS — verify handler shape in Phase 2 spike before committing queue list.
- Breaker sharing via KV is eventually consistent (~2s poll) — acceptable: local breaker still trips instantly per isolate.

## 8. Upgrade triggers (evidence, not vibes)

| Trigger | Action |
|---|---|
| Sustained >70k requests/day (7-day avg) or any 1027 event | Workers Paid evaluation (removes daily cap + 10ms CPU) |
| D1 size >400MB or overload errors in prod weekly | Paid (10GB) + query/index audit; sharding study only beyond that |
| Queue messages expiring undrained or DLQ retention needed >24h | Paid (14d retention) |
| Custom domain for apps | CF Load Balancer + health monitors in front of gateways |

## 9. Verification plan (per phase, detail in implementation plan)

- Existing suites stay green (workers pytest, flutter analyze/test, admin tsc) — no money-path behavior changes in Phase 1.
- New tests: breaker transition/half-open unit tests; D1-overload contract tests (mock conn raising overload → stale/503 paths); monitor transition-write tests (assert no write when state unchanged — KV budget guard).
- Live drills on standby bindings only (never prod primary): failing-version drill, overload shed drill.
- Post-deploy: `/health` ×13, gateway catalog, unauth 401s, temp-session vendor-create repro (established pattern, targeted cleanup).

## 10. Approval gate

Owner approval of this spec (§5–§6 scope: Phases 0–2, Free plan, side-effects-only queues) unlocks: implementation plan + branch `062-worker-auto-healing`. Any scope widening (Paid upgrade, async money writes, Load Balancer purchase) needs separate approval.
