#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
source "$PROVE_ACTION_DIR/scripts/claude-flags.sh"

platform=${1:?platform}
out="$PROVE_ROOT/out/$platform"
mkdir -p "$out/ci-logs"
label=$(platform_label "$platform")

result=$(result_line "$PROVE_ROOT/transcript-$platform.jsonl")
[[ -n "$result" ]] || result='{}'

if ! jq -e '.verdict' "$out/verdict.json" >/dev/null 2>&1; then
  reason="The check ended before it wrote a verdict: setup failed, it ran out of time, or the agent stopped early. The run log has the details."
  jq -n --arg p "$platform" --arg label "$label" --arg r "$reason" \
    '{platform: $p, verdict: "COULD NOT VERIFY", line: "\($label): could not verify. \($r)", not_checked: [$r]}' > "$out/verdict.json"
fi

app_platforms='[]'
[[ -s "$PROVE_ROOT/app.json" ]] && app_platforms=$(jq -c '.platforms // []' "$PROVE_ROOT/app.json")

jq \
  --arg platform "$platform" \
  --arg label "$label" \
  --arg sha "$(jq -r '.sha // empty' "$PROVE_ROOT/pr.json" 2>/dev/null)" \
  --arg device "$(cat "$PROVE_ROOT/device-$platform.txt" 2>/dev/null)" \
  --arg dev_client "$(cat "$PROVE_ROOT/dev-client-$platform.txt" 2>/dev/null)" \
  --arg model "${PROVE_MODEL:-claude-sonnet-5-5}" \
  --argjson app_platforms "$app_platforms" \
  --argjson result "$result" \
  '.platform = $platform | .ci = {
    label: $label, sha: $sha, device: $device, dev_client: $dev_client, model: $model,
    app_platforms: $app_platforms,
    cost_usd: ($result.total_cost_usd // null), turns: ($result.num_turns // null), duration_ms: ($result.duration_ms // null)
  }' "$out/verdict.json" > "$out/verdict.json.tmp" && mv "$out/verdict.json.tmp" "$out/verdict.json"

cp "$PROVE_ROOT/claude-$platform.err" "$out/ci-logs/claude.err" 2>/dev/null || true
if [[ "${PROVE_KEEP_TRANSCRIPT:-false}" == true ]]; then
  cp "$PROVE_ROOT/transcript-$platform.jsonl" "$out/ci-logs/transcript.jsonl" 2>/dev/null || true
fi

log "$(jq -r '.line // .verdict' "$out/verdict.json")"
