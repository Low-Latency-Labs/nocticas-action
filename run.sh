#!/usr/bin/env bash
# Nocticas E2E Gate — start a pinned deterministic run, poll for the verdict, exit non-zero on red.
# Thin client: the browser runs on Nocticas's servers, not the runner. ~1 job, seconds of runner time.
set -euo pipefail

: "${NOCTICAS_API_KEY:?api-key is required}"
: "${NOCTICAS_GATE:?gate path is required}"
: "${NOCTICAS_TARGET:?target is required}"
API="${NOCTICAS_API_BASE:-https://app.nocticas.com/api}"
TIMEOUT="${NOCTICAS_TIMEOUT:-300}"
POLL="${NOCTICAS_POLL:-3}"
FAIL_ON_ERROR="${NOCTICAS_FAIL_ON_ERROR:-true}"

out() { if [[ -n "${GITHUB_OUTPUT:-}" ]]; then echo "$1=$2" >> "$GITHUB_OUTPUT"; fi; }
err() { echo "::error::$1" 2>/dev/null || echo "ERROR: $1"; }

command -v jq >/dev/null 2>&1 || { err "jq is required (preinstalled on ubuntu-latest runners)"; exit 1; }
[[ -f "$NOCTICAS_GATE" ]] || { err "Gate file not found: $NOCTICAS_GATE"; exit 1; }
jq -e 'type=="array"' "$NOCTICAS_GATE" >/dev/null 2>&1 || { err "Gate file must be a JSON array of steps: $NOCTICAS_GATE"; exit 1; }

# Build the deterministic run request: { mode, target, script:<gate file contents> }
REQ=$(jq -n --arg target "$NOCTICAS_TARGET" --slurpfile script "$NOCTICAS_GATE" \
  '{mode:"deterministic", target:$target, script:$script[0]}')

echo "→ Submitting gate '$NOCTICAS_GATE' against $NOCTICAS_TARGET"
RESP=$(curl -fsS -X POST "$API/runs" \
  -H "x-nocticas-key: $NOCTICAS_API_KEY" \
  -H "content-type: application/json" \
  -d "$REQ") || { err "Failed to start run (HTTP error from $API/runs). Check api-key, api-base, and network egress."; exit 1; }

RUN_ID=$(echo "$RESP" | jq -r '.id // empty')
[[ -n "$RUN_ID" ]] || { err "No run id in response: $RESP"; exit 1; }
out "run-id" "$RUN_ID"
echo "→ Started run $RUN_ID — polling for a verdict (timeout ${TIMEOUT}s)…"

STATUS="queued"; ELAPSED=0
while (( ELAPSED < TIMEOUT )); do
  sleep "$POLL"; ELAPSED=$(( ELAPSED + POLL ))
  R=$(curl -fsS "$API/runs/$RUN_ID" -H "x-nocticas-key: $NOCTICAS_API_KEY") || continue
  STATUS=$(echo "$R" | jq -r '.status // "error"')
  case "$STATUS" in
    passed|failed|error) break ;;
    *) echo "   …$STATUS (${ELAPSED}s)" ;;
  esac
done
[[ "$STATUS" == "queued" || "$STATUS" == "running" ]] && STATUS="timeout"
out "verdict" "$STATUS"

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo "### Nocticas gate — \`$NOCTICAS_GATE\`"
    echo ""
    echo "| | |"
    echo "|--|--|"
    echo "| Target | \`$NOCTICAS_TARGET\` |"
    echo "| Run | \`$RUN_ID\` |"
    echo "| Verdict | **$STATUS** |"
  } >> "$GITHUB_STEP_SUMMARY"
fi

case "$STATUS" in
  passed)
    echo "✅ Nocticas gate PASSED (run $RUN_ID)"; exit 0 ;;
  failed)
    err "❌ Nocticas gate FAILED (run $RUN_ID)"; exit 1 ;;
  error)
    if [[ "$FAIL_ON_ERROR" == "true" ]]; then
      err "⚠️ Nocticas run errored — harness fault, not a pass (run $RUN_ID). Set fail-on-error: false to tolerate."; exit 1
    else
      echo "⚠️ Nocticas run errored (run $RUN_ID); fail-on-error=false, not blocking."; exit 0
    fi ;;
  *)
    err "⏱️ Timed out after ${TIMEOUT}s waiting for a verdict (run $RUN_ID)."; exit 1 ;;
esac
