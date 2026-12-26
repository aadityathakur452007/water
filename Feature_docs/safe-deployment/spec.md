# Safe Deployment — Gradual Rollouts, Migration Playbook & Resilience/Efficiency Upgrades

**Status:** APPROVED v2 + IMPLEMENTED 2026-12-26 — Phase A (gradual CI pipeline + migration lint/playbook) and Phase B quick wins B3 (traces on) + B5 (KV poll 30s) deployed to all Workers via the new pipeline (drill + primaries/gateways/standbys runs green). B1/B2/B4 + Phase C remain planned slices (`plan.md`).
**Date:** 2026-12-26
**Branch (proposed):** `063-safe-deployment`, stacked on `062-worker-auto-healing` tip.
**Skills applied:** `workers-best-practices` (observability: logs **and** traces on; no unbounded buffering), `cloudflare` (verified limits/products), `wrangler` (verified `versions upload` / `versions deploy <id>@<pct>` mechanics locally).
**Owner decisions locked 2026-12-26:** rollout = **automated metric gates** (5→25→50→100, auto-rollback on breach); staging = **preview-URL smokes only** (no new staging scripts); prod migrations = **off-peak IST + backup/bookmark first**; phasing **A → B → C** approved as direction.

---

## 1. Problem

Production deploys are instant 100% swaps (`pywrangler deploy` ×13 + admin build, manual or CI-on-merge), and migrations have historically been applied by hand (`--file`, ledger drift had to be backfilled in ADR-326). A bad version or a destructive migration hits 100% of live traffic/users at once, with rollback = manual redeploy. Separately, several efficiency debts threaten the Workers **Free** budget (100k requests/day, 1k KV writes/day, 10ms CPU) as users grow.

## 2. Goals / non-goals

**Goals**
1. Every prod deploy: upload (0% traffic) → preview smoke → gradual % rollout with automated health gates and auto-rollback. No big-bang deploys.
2. Prod migrations can never destroy data mid-release: expand→backfill→contract across releases, additive-only within a release, backup + Time-Travel bookmark before every prod apply, staging-first, off-peak IST.
3. Cut Free-budget burn: pause fallback polling while WS connected, cap retry amplification, deepen `/health`, enable traces, ETag/edge-cache public catalog, tune KV epoch polling.
4. Finish async offload: rollup/scheduler queues + DLQ visibility (carried from ADR-327 deferrals).

**Non-goals**
- No full staging environments per surface (owner decision: preview-URL smokes only).
- No Workers Paid upgrade, no Cloudflare Load Balancer in this spec (triggers already defined in ADR-327 §8).
- No feature-flag/A-B product experimentation framework (Flagship) — version-% splitting covers infra canaries; product flags stay in DB `config`.
- No change to money-path synchronous/idempotent semantics.

## 3. Current state (verified)

- CI `.github/workflows/deploy-workers.yml`: tests → instant `pywrangler deploy` per script on push to `main`. (Known risk from ADR-304: the `CLOUDFLARE_API_TOKEN` GitHub secret was reported invalid in Dec — Phase A Task 0 re-verifies/rotates it; local OAuth deploys worked throughout.)
- Wrangler supports the needed mechanics: `versions upload` (0% traffic, preview URL), `versions deploy <version-id>@<percentage>` splits, rollback by re-deploying prior version at 100% (versions retained 30 days / last 100).
- D1 ledger is now clean through `054` (ADR-326 backfill); future applies must use `wrangler d1 migrations apply` only.
- `shodasha-staging` D1 exists (used by `water` env.staging); no staging scripts for other surfaces (by owner decision, smokes use preview URLs).
- Traces are `enabled:false` in configs (logs persisted). `/health` is static-ok and does not probe D1.

## 4. Phase A — Deployment safety (CI + workflow, no app code)

### 4.1 Rollout pipeline (per script, primaries before standbys)

```
merge/PR ─► pytest ─► versions upload (tag: git SHA) ─► preview smoke
        ─► deploy 5% ─► bake ─► gate ─► 25% ─► bake ─► gate ─► 50% ─► bake ─► gate ─► 100%
                     ▲ breach at any gate: auto-rollback (prior version @100%), alert, stop pipeline
```

- **Order:** primary scripts first (`water`, `water-vendor`, `water-rider`, `water-admin`, `water-ops`, gateways); standby scripts after their primary reaches 100% (standbys carry ~no normal traffic, so canary % there proves nothing). `shodasha-admin` follows the same upload→% path (Nitro build output).
- **Bake/gate defaults (tunable in workflow):** 5%→15min, 25%→30min, 50%→30min. Gates computed from Workers Logs/GraphQL analytics over the bake window vs pre-deploy baseline: 5xx rate delta, `exceededCpu`/`exceededMemory` invocations, p95 latency regression. Breach ⇒ rollback + pipeline halt + notify (GitHub failure + log artifact).
- **Spike first (Task A0):** verify `pywrangler versions upload/deploy` parity for Python workers; fallback = `wrangler versions` with the pywrangler-produced bundle. Cron-bearing scripts (`water`, `water-gateway`): during split either version may run cron ticks — acceptable because `cron_tick` claims are CAS/idempotent, but spec requires confirming no double-send in scheduler reminders during drill.
- **Compatibility rule (load-bearing):** old+new code run side-by-side on the same DB/config/queues during rollout. Code must tolerate both schemas (existing `pragma_table_info` probe pattern), queue producer/consumer must be cross-version safe, config keys additive only. Any change violating this must ship as two releases (expand first).
- **Manual override:** `workflow_dispatch` with percentage input + instant-100% escape hatch (owner-only, logged).

### 4.2 Migration playbook (prod)

1. **Author:** additive-only in the shipping release (`ADD COLUMN` nullable/defaulted, `CREATE TABLE/INDEX IF NOT EXISTS`). CI lint rejects `DROP`/`RENAME`/`ALTER COLUMN`/type changes and `NOT NULL` without default on existing tables. Multi-statement files applied in order, one migration per file, ledger via `wrangler d1 migrations apply` exclusively (never `--file` to prod again).
2. **Staging-first:** apply to `shodasha-staging`, run preview smoke (health, catalog, auth read-path, one synthetic write on staging D1 via `water` staging env), record result in PR.
3. **Pre-flight (prod, off-peak IST window 01:00–05:00 configurable):** `wrangler d1 export --remote` backup uploaded to R2 (`backups/d1/<date>-<head>.sql`), Time-Travel bookmark id noted in PR/context, `migrations list` reviewed, table sizes checked (index builds lock writes briefly — trivial at current MB scale, rule recorded for growth).
4. **Apply + verify:** prod apply, schema-probe queries (columns/tables/indexes present), row-count sanity vs pre-flight, `migrations list` clean. Paired code deploys only after migration verifies (or before, if code is probe-tolerant — either order acceptable within the compatibility rule).
5. **Backfill:** separate chunked job (cron/queue, ≤1k rows/tick, resumable), never one giant `UPDATE`.
6. **Contract (next release, ≥24h after 100% bake):** drops/tightening only here. Rollback of expand migrations = none needed (old code ignores additions); Time-Travel restore = last resort (discards post-bookmark writes; requires owner approval, never during peak).

## 5. Phase B — Resilience & efficiency (app code, small slices)

| # | Item | Design |
|---|---|---|
| B1 | Pause fallback polling while WS connected | Mobile + admin: pollers (`useSyncPoll` equiv.) stop while socket open/healthy; resume on disconnect with jittered backoff. Biggest Free-budget saver as users grow |
| B2 | Retry budgets | Gateway + BFF: retries capped at ~10% of recent request volume (token bucket per isolate); prevents 3–9× amplification during outages |
| B3 | Traces on (health already deep) | Audit correction 2026-12-26: `/health` already probes D1 (`SELECT 1`, 5s cache, 503 degraded — `api/health.py`), so B3 reduces to `observability.traces.enabled=true` with sampling so canary gates have latency/CPU signals. Optional: split shallow liveness (no DB) for gateway monitor if probe cost matters |
| B4 | Public catalog ETag/304 + `s-maxage` | Guest/catalog responses get validators; edge cache serves unchanged payloads at ~zero origin cost |
| B5 | KV epoch poll tuning | `edge_cache.get_epoch_kv` poll 2s→30s + jitter (epoch bumps are rare; fences still protect writers) — saves shared KV read budget |

Each item ships behind existing patterns (config kill-switch where applicable) and its own tests.

## 6. Phase C — Async completion & budget automation (carried from ADR-327)

- `rollup-batch` queue: PoD/counter-sale/daily-sheet commits write an outbox row in the same D1 batch; consumer applies rollup deltas via `batch()` (replay-safe keys).
- `scheduler-jobs` queue: cron fans out chunked jobs (reminders/purges) instead of one long tick.
- DLQ admin view (list + replay for side-effect queues only; money paths never auto-replay).
- Daily budget check: scheduled script (GraphQL analytics, read-only API token secret) reporting requests/day, KV ops, D1 rows vs Free ceilings; alert at 70%/90%.
- TrackingShard scaling trigger: shard count env bump procedure when connected sockets exceed documented threshold (measure first).

## 7. Verification (per phase)

- **A:** drill on a non-critical script (`water-gateway-3`): upload a deliberately broken version (health 500), run pipeline — expect smoke-or-gate rejection + auto-rollback, **zero prod impact**; then a good version through all gates. Migration drill: additive migration staging→prod off-peak with export+bookmark recorded, expand/contract split demonstrated on a throwaway column.
- **B:** each slice unit-tested as in ADR-327 style; request-count before/after from logs (poll-pause, retry budget) in staging/preview.
- **C:** queue round-trips per queue (existing notify pattern), DLQ drill with poison message, backfill resumability test.
- All phases: existing suites green (pytest, flutter analyze/test, admin tsc); post-deploy live checks as established (health, catalog, 401s, vendor-create repro cleaned).

## 8. Risks & open spikes

- `pywrangler` versions-parity (A0 spike) — fallback path exists (wrangler CLI on pywrangler bundle).
- GitHub `CLOUDFLARE_API_TOKEN` secret validity (A0 verify/rotate by owner; pipeline cannot run on a dead secret).
- GraphQL analytics token scopes for gates/budget (read-only Analytics token; never reuse deploy token if avoidable).
- Cron double-execution during split deploys — mitigated by CAS/idempotency, confirmed in A drill.
- Automated gates false-positive during genuine traffic spikes — thresholds baseline-relative with owner-tunable config, manual override always available.

## 9. Approval gate

Owner approval unlocks: implementation plan (tasks per phase) + branch `063-safe-deployment`. Phase A Task 0 (secret + pywrangler spike) precedes any pipeline change.

## 10. Scaling roadmap 0 → 100k users (research amendment, ADR-329)

Senior-scale patterns applied (Google SRE cascading-failure guidance, Netflix adaptive concurrency/Gradient2, Azure throttling guide, Cloudflare D1 best-practices): **bounded queues + reject early, load shedding by priority, circuit breakers per dependency, bulkheads, retry budgets, cache-aside with stale-on-error, read/write split, queue-based load leveling for side-effects, gradual rollouts with error budgets, cell/shard readiness (shard key preserved before it's needed), capacity triggers measured — not guessed.**

| Stage | binding constraint | design response (already in spec unless noted) |
|---|---|---|
| 0 → ~200 app users | **Free 100k requests/day**: fallback polling alone ≈480 req/day/user at 180s cadence (flow.md stretched pollers) → wall at ~200 idle users | B1 pause polling while WS connected; adaptive poll backoff; ETag catalog (B4) |
| ~200 → 2k | D1 primary write throughput (single-threaded; ~1÷avg-query-duration) + cron tick throughput (**60 dues/tick ≈ 5,760/day hard cap** — verified `jobs/scheduler.py:_DUE_LIMIT`) | Phase C scheduler-jobs queue fan-out (raises tick ceiling by parallelism); `batch()` discipline; rollup queue |
| ~2k → 10k | KV reads/day (epoch polling per isolate), session-cache D1 reads, CPU 10ms Free, subrequests 50/invocation | B5 KV poll 30s+jitter; Paid trigger evaluation (ADR-327 §8: >70k req/day sustained); adaptive concurrency limiter at gateway (Gradient2-style: limit inflight per binding from latency gradient, shed writes before reads) |
| 10k → 100k | Single D1 (500MB Free / 10GB Paid, one writer) | **Cell split by `zone_id`** (shard key already on users/zones — locality + stable identity satisfied): D1-per-zone fleet, zone-authoritative routing; cross-zone admin aggregates via fan-out read model. Do not pre-shard: measured triggers only (D1 size >400MB, sustained overload errors, write p95 regression) |
| Throughout | Deploy/migration risk grows with users | Phase A rollout gates + expand/contract playbook (this spec) |

**RTO/RPO targets:** RTO — worker failover seconds (breaker), bad deploy rollback minutes (prior version), D1 restore = last resort (Time-Travel 7d Free + R2 exports; RPO = export cadence, target daily once >1k users). Error budgets: rollout gates already encode burn-rate checks; add monthly game-day drill (broken-version canary + D1-overload shed drill) once Phase A lands.

## 11. Flaw register (audit of CURRENT system, 2026-12-26)

| # | Flaw | Bites at | Evidence | Fix (phase) |
|---|---|---|---|---|
| F1 | Scheduler due-cap 60/tick ⇒ ≤5,760 subscription generations/day | ~5k daily subs | `jobs/scheduler.py:_DUE_LIMIT=60`, cron `*/15` on `water` | C: scheduler-jobs queue fan-out; interim: raise limit + tick cadence review |
| F2 | Fallback polling burns Free request budget idle | ~200 app users | flow.md: 180s mobile / 120s admin stretched pollers coexisting with WS | B1 pause-while-WS-connected |
| F3 | Gateway rate-limit buckets are per-isolate memory | any abuse at scale | `entry_gateway._edge_hits` dict; cleared at 4096 keys | B2: shared counters (DO/KV) or accept porous + per-user in-worker quotas on expensive endpoints |
| F4 | Retry amplification (client × gateway × BFF GET×3) | first outage at scale | `worker-client.server.ts` retry5xx maxAttempts≥3; gateway safe-retry | B2 retry budgets |
| F5 | Single queue consumer = `water` customer script | notify outage if customer surface broken/deployed bad | `wrangler queues info`: 1 consumer `worker:water` | C: dedicated tiny consumer script, decoupled from customer deploys |
| F6 | Legacy `audit_log` schema drops before/after payloads | compliance/forensics at any scale | remote `pragma_table_info(audit_log)`: actor/action/entity only; `db_utils.build_audit_stmt` legacy branch | B/C: expand migration to contract audit schema (probe pattern exists) |
| F7 | No scheduled D1 backups (Time Travel 7d Free only) | any data-loss incident | no export cron/config found; playbook adds pre-migration exports only | A: weekly R2 export cron → daily at trigger |
| F8 | KV epoch polling every 2s/isolate | ~1k+ concurrent isolates | `edge_cache.get_epoch_kv` L1 poll `_EPOCH_POLL_S` | B5: 30s + jitter |
| F9 | TrackingShard count = 2 (hot shard under vendor skew) | large fleets / one big vendor | `realtime_notify._shard_count` default `"2"` | C: socket-count trigger → raise count (env, no code change) |
| F10 | Traces disabled in all configs | canary gating blind | wrangler configs `traces.enabled:false` | B3: sampled traces on |
| F11 | No WAF possible on `workers.dev` (no custom domain/zone) | public abuse at scale | routes are `*.workers.dev`; controls are in-worker only | Accept until custom domain; in-worker quotas (F3) + Turnstile on public forms when domain lands |
| F12 | Standbys share the one D1 — failover ≠ DB-failure cure | D1 outage/overload | all surface configs bind same `da762aad…` DB | Already designed: shed-class handling (ADR-327); DB-level cure is §10 cell split at trigger |

Scale-ready strengths to keep: per-surface bulkhead scripts, binding breakers, read replication + RYW fences, epoch cache with stale-on-error, idempotent money paths, DO hibernation realtime, chunked scheduler/purge writers, probe-tolerant schema reads.
