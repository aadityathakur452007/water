#!/usr/bin/env bash
# Gradual version rollout for one Worker script (ADR-328 Phase A).
# Usage: gradual_deploy.sh <config> <script-name> <health-path> <prod-origin> [bake5_s bake25_s bake50_s]
# Env: WRANGLER_CMD (default "uv run pywrangler"), EXTRA_GATE_URL (extra prod gate check)
# NOTE: trigger changes (routes/crons) are NOT versioned — apply once per
# trigger change with `wrangler triggers deploy --config <cfg>` (drill-proven).
set -euo pipefail

CFG="${1:?config}"; NAME="${2:?script name}"; HEALTH="${3:?health path}"; PROD="${4:?prod origin}"
BAKE5="${5:-900}"; BAKE25="${6:-1800}"; BAKE50="${7:-1800}"
WCMD="${WRANGLER_CMD:-uv run pywrangler}"
log() { echo "[gradual] $*"; }

prev=$($WCMD deployments list --name "$NAME" --config "$CFG" 2>/dev/null | grep -oE '\(100%\) [0-9a-f-]{36}' | awk '{print $2}' | head -1 || true)
log "prev=$prev"

rollback() {
  if [ -n "${prev:-}" ]; then
    log "ROLLBACK $NAME -> $prev"
    $WCMD versions deploy --config "$CFG" "${prev}@100" -y || true
  fi
}

gate() {
  for _ in 1 2 3; do
    curl -fsS --max-time 15 "$1" >/dev/null && return 0
    sleep 5
  done
  return 1
}

log "uploading $NAME ($CFG)"
$WCMD versions upload --config "$CFG" --message "${GITHUB_SHA:-local-drill}" 2>&1 | tee /tmp/gradual-upload.log
vid=$(grep -oE 'Version ID: [0-9a-f-]{36}' /tmp/gradual-upload.log | awk '{print $NF}' | head -1 || true)
preview=$(grep -oE 'https://[0-9a-zA-Z.-]+\.workers\.dev' /tmp/gradual-upload.log | head -1 || true)
if [ -z "${vid:-}" ]; then log "ERROR: could not parse Version ID from upload output"; exit 1; fi
log "uploaded $vid preview=$preview"

if [ -n "${preview:-}" ]; then
  gate "$preview$HEALTH" || { log "preview smoke FAILED"; rollback; exit 1; }
  log "preview smoke OK"
fi

for step in "5 $BAKE5" "25 $BAKE25" "50 $BAKE50" "100 0"; do
  set -- $step; pct="$1"; bake="$2"
  log "deploy $NAME @${pct}%"
  # wrangler >=4.177 requires specs to sum to 100%: pin remainder to prev version.
  specs="${vid}@${pct}"
  if [ "$pct" != "100" ] && [ -n "${prev:-}" ]; then specs="${specs} ${prev}@$((100 - pct))"; fi
  # shellcheck disable=SC2086
  $WCMD versions deploy --config "$CFG" $specs -y
  if [ "$bake" -gt 0 ]; then log "baking ${bake}s"; sleep "$bake"; fi
  if [ "$pct" != "100" ]; then
    gate "$PROD$HEALTH" || { log "gate FAILED @${pct}%"; rollback; exit 1; }
    log "gate OK @${pct}%"
  fi
done

gate "$PROD$HEALTH" || { log "final gate FAILED"; rollback; exit 1; }
if [ -n "${EXTRA_GATE_URL:-}" ]; then
  gate "$EXTRA_GATE_URL" || { log "extra gate FAILED: $EXTRA_GATE_URL"; rollback; exit 1; }
fi
log "DONE $NAME at $vid (prev=$prev)"
