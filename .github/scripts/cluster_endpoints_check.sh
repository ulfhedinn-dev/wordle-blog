#!/usr/bin/env bash
# Check the highland k3s cluster's public endpoints from outside, through Cloudflare.
# Usage: cluster_endpoints_check.sh
# Exits non-zero with a one-line reason on stdout's last line if any endpoint is unhealthy.
set -euo pipefail

FAILED=()

# check <name> <url> <allowed status codes, space-separated> [jq expression the JSON body must satisfy]
check() {
  local name="$1" url="$2" codes="$3" filter="${4:-}" body code
  body=$(mktemp)
  code=$(curl -sS -o "$body" -w '%{http_code}' --max-time 20 "$url" 2>/dev/null) || code="000"
  if [[ " $codes " != *" $code "* ]]; then
    echo "FAIL ${name}: ${url} returned HTTP ${code} (expected ${codes})."
    FAILED+=("${name} (HTTP ${code})")
  elif [ -n "$filter" ] && ! jq -e "$filter" "$body" >/dev/null 2>&1; then
    echo "FAIL ${name}: ${url} returned HTTP ${code} but not a healthy body."
    FAILED+=("${name} (unhealthy)")
  else
    echo "OK   ${name}: HTTP ${code}"
  fi
  rm -f "$body"
}

check grafana   https://grafana.ulfhedinn.net/api/health   "200"     '.database == "ok"'
check paperclip https://paperclip.ulfhedinn.net/api/health "200"     '.status == "ok"'
# The registry answers 401 (login required) when it's up; that's healthy here.
check registry  https://registry.ulfhedinn.net/v2/         "200 401"

if [ "${#FAILED[@]}" -gt 0 ]; then
  echo "Cluster endpoints down: ${FAILED[*]}."
  exit 1
fi
echo "OK: grafana, paperclip and registry are reachable from outside."
