# Implementation Plan — Safe Deployment (branch `063-safe-deployment`)

Spec: `spec.md` v2 (approved 2026-12-26, ADR-328/329). Stacked on `062` tip.

## Tasks

- [x] **A0 spikes:** `pywrangler versions` parity verified (passthrough to wrangler: upload/deploy/list). GH secrets exist (`CLOUDFLARE_API_TOKEN` updated 2026-12-21) — validity proven by drill dispatch (T5); if dead, owner rotates (pipeline code unaffected).
- [ ] **A1 — Migration lint:** `workers/api/scripts/check_migration_safety.py` (stdlib only): fail on `DROP`, `RENAME`, `ALTER COLUMN`, `ADD COLUMN ... NOT NULL` without `DEFAULT`, `DELETE FROM` without `WHERE`. CI lints files changed in the push. Unit tests in `tests/test_worker_auto_healing.py` (extended) or colocated test file.
- [ ] **A2 — Gradual workflow:** `.github/workflows/deploy-gradual.yml` (`workflow_dispatch` v1; switch push-to-`main` trigger after drill): per-script upload (tag=SHA) → preview smoke (`/health` or `/gateway/health`, catalog for `water`) → `versions deploy` 5→25→50→100 with configurable bakes (defaults 15/30/30 min) → synthetic gate curls per step → auto-rollback to captured prior version on any failure. Targets: config list input (backend scripts) + `admin` special-case (Nitro build → versions upload). Primaries-before-standbys ordering encoded in target presets.
- [ ] **A3 — Drill:** local manual gradual rollout on `water-gateway-3` (upload → smoke → 5/25/50/100, verifying `/gateway/health` between steps), then CI dispatch drill on same script with 1-min bakes. Broken-version drill (health-500 build) only if a safe throwaway version can be produced without touching prod code paths — otherwise documented as deferred (preview smoke is the same gate, exercised with a bad preview URL).
- [ ] **B3/B5 quick wins:** traces `enabled:true` in all `workers/api/wrangler*.jsonc`; `_EPOCH_POLL_S` 2.0→30.0 in `edge_cache.py`.
- [ ] **B1/B2/B4 (planned, next slices):** poll-pause-while-WS (3 Flutter apps + device feel-check), retry budgets (gateway/BFF token buckets), catalog ETag/`s-maxage`. Each own PR-sized slice with tests; not stubbed here.
- [ ] **C (planned):** rollup/scheduler queues (from ADR-327 plan), dedicated notify-consumer script (F5), DLQ admin page, daily budget automation script, weekly R2 D1 export (F7).
- [ ] **Verify + deploy:** full pytest; gradual local deploy of `water` + `water-admin` (B3/B5 carriers) via versions steps; other scripts adopt B3/B5 on next CI gradual run (documented skew, behavior-compatible).
- [ ] **Context + commit/push** branch `063` (merge to `main` still owner decision; flipping the push trigger in `deploy-workers.yml` to gradual is a follow-up after drill proof).

## Rollback for this branch's deploys

Each script's prior version id is captured in deploy output / ADR-328 update; rollback = `uv run pywrangler versions deploy --config <cfg> <prior-id>@100 -y`.
