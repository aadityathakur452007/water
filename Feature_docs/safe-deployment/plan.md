# Implementation Plan — Safe Deployment (branch `063-safe-deployment`)

Spec: `spec.md` v2 (approved 2026-12-26, ADR-328/329). Stacked on `062` tip.

## Tasks

- [x] **A0 spikes:** `pywrangler versions` parity verified (passthrough to wrangler: upload/deploy/list). GH secrets exist (`CLOUDFLARE_API_TOKEN` updated 2026-12-21) — validity proven by drill dispatch (T5); if dead, owner rotates (pipeline code unaffected).
- [x] **A1 — Migration lint:** `workers/api/scripts/check_migration_safety.py` (stdlib only): fail on `DROP`, `RENAME`, `ALTER COLUMN`, `ADD COLUMN ... NOT NULL` without `DEFAULT`, `DELETE FROM` without `WHERE`. CI lints files changed in the push. Unit tests in `tests/test_worker_auto_healing.py` (extended) or colocated test file.
- [x] **A2 — Gradual workflow:** `.github/workflows/deploy-gradual.yml` (`workflow_dispatch` v1; switch push-to-`main` trigger after drill): per-script upload (tag=SHA) → preview smoke (`/health` or `/gateway/health`, catalog for `water`) → `versions deploy` 5→25→50→100 with configurable bakes (defaults 15/30/30 min) → synthetic gate curls per step → auto-rollback to captured prior version on any failure. Targets: config list input (backend scripts) + `admin` special-case (Nitro build → versions upload). Primaries-before-standbys ordering encoded in target presets.
- [x] **A3 — Drill:** local manual gradual rollout on `water-gateway-3` passed all gates (`c0944b22`); CI dispatch drill passed (`51927373207`) after fixing wrangler-4.177 remainder-spec bug (`new@pct prev@(100-pct)`) + YAML step-name colon. Broken-version drill deferred (needs throwaway bad build; preview-smoke gate proven with good builds only).
- [x] **B3/B5 quick wins:** traces `enabled:true` in all 13 `workers/api/wrangler*.jsonc`; `_EPOCH_POLL_S` 2.0→30.0 in `edge_cache.py`.
- [ ] **B1/B2/B4 (planned, next slices):** poll-pause-while-WS (3 Flutter apps + device feel-check), retry budgets (gateway/BFF token buckets), catalog ETag/`s-maxage`. Each own PR-sized slice with tests; not stubbed here.
- [ ] **C (planned):** rollup/scheduler queues (from ADR-327 plan), dedicated notify-consumer script (F5), DLQ admin page, daily budget automation script, weekly R2 D1 export (F7).
- [x] **Verify + deploy:** pytest `680 passed, 1 skipped`; ALL scripts rolled to B3/B5 build via CI gradual runs (primaries `51927943456`, gateways `51927947191`, standbys `51927950337`, all exit 0; drill bakes 1-min — real traffic gets spec defaults 15/30/30). Follow-up: flip push-to-`main` trigger to gradual workflow after owner review (old instant workflow retained meanwhile).
- [x] **Context + commit/push** branch `063` (merge to `main` still owner decision).

## Rollback for this branch's deploys

Each script's prior version id is captured in deploy output / ADR-328 update; rollback = `uv run pywrangler versions deploy --config <cfg> <prior-id>@100 -y`.
