#!/usr/bin/env bash
# Nocticas gate — portable recipe for ANY CI (GitLab, CircleCI, Jenkins, local).
# Same contract as the GitHub Action, no GitHub-specific bits.
#
# Usage:
#   NOCTICAS_API_KEY=... NOCTICAS_TARGET=https://preview.example.com \
#   ./recipe.sh .nocticas/checkout-flow.json
#
# Exits 0 only on a "passed" verdict; non-zero on failed/error/timeout — so your pipeline blocks on a red.
set -euo pipefail

GATE="${1:?usage: recipe.sh <gate.json>}"
: "${NOCTICAS_API_KEY:?NOCTICAS_API_KEY is required}"
: "${NOCTICAS_TARGET:?NOCTICAS_TARGET is required}"
API="${NOCTICAS_API_BASE:-https://app.nocticas.com/api}"
TIMEOUT="${NOCTICAS_TIMEOUT:-300}"
POLL="${NOCTICAS_POLL:-3}"

command -v jq >/dev/null 2>&1 || { echo "jq is required"; exit 1; }
[[ -f "$GATE" ]] || { echo "Gate file not found: $GATE"; exit 1; }

REQ=$(jq -n --arg t "$NOCTICAS_TARGET" --slurpfile s "$GATE" '{mode:"deterministic", target:$t, script:$s[0]}')
ID=$(curl -fsS -X POST "$API/runs" -H "x-nocticas-key: $NOCTICAS_API_KEY" -H "content-type: application/json" -d "$REQ" | jq -r '.id // empty')
[[ -n "$ID" ]] || { echo "Failed to start run"; exit 1; }
echo "Started Nocticas run $ID; polling…"

STATUS="queued"; E=0
while (( E < TIMEOUT )); do
  sleep "$POLL"; E=$(( E + POLL ))
  STATUS=$(curl -fsS "$API/runs/$ID" -H "x-nocticas-key: $NOCTICAS_API_KEY" | jq -r '.status // "error"')
  case "$STATUS" in passed|failed|error) break ;; *) echo "  …$STATUS (${E}s)";; esac
done

echo "Verdict: $STATUS (run $ID)"
[[ "$STATUS" == "passed" ]] && exit 0 || exit 1
