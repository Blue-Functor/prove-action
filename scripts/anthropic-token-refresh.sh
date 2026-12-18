#!/usr/bin/env bash
set -uo pipefail

file=$1
mode=${2:-once}

fetch() {
  local token
  token=$(curl -sSf --retry 3 -H "Authorization: Bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
    "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=https://api.anthropic.com" | jq -r '.value // empty') || return 1
  [[ -n "$token" ]] || return 1
  (umask 077 && printf '%s' "$token" > "$file.tmp") && mv "$file.tmp" "$file"
}

if [[ "$mode" == once ]]; then
  fetch
  exit $?
fi

while sleep 240; do
  fetch || printf 'refresh failed at %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
done
