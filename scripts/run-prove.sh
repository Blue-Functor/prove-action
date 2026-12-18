#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
source "$PROVE_ACTION_DIR/scripts/claude-flags.sh"

platform=${1:?platform}
out="$PROVE_ROOT/out/$platform"
mkdir -p "$out"

if [[ "${PROVE_SMOKE:-false}" == true ]]; then
  exec bash "$PROVE_ACTION_DIR/scripts/smoke.sh" "$platform"
fi

notes_file="$PROVE_ROOT/review/notes.md"
review="none: the code review wasn't ready"
[[ -s "$notes_file" ]] && review=$(cat "$notes_file")

overrides=$(paste -sd, "$PROVE_ROOT/env-overrides.txt" 2>/dev/null | sed 's/,/, /g')
instructions="${PROVE_NOTES:-}"
[[ -n "$instructions" ]] || instructions="what this pull request changes. Read its description and its diff against the base branch to work that out."

case $platform in
  web) device="No device to boot: use Playwright's Chromium on this runner." ;;
  *) device=$(cat "$PROVE_ROOT/device-$platform.txt" 2>/dev/null || echo "none was booted, so get one yourself as the skill says") ;;
esac
dev_client=$(cat "$PROVE_ROOT/dev-client-$platform.txt" 2>/dev/null || echo "Not applicable.")

minutes="${PROVE_MINUTES:-30}"
(( minutes > 10 )) && minutes=$((minutes - 5))

jq -n \
  --slurpfile pr "$PROVE_ROOT/pr.json" \
  --arg repo "$GITHUB_REPOSITORY" \
  --arg level "${PROVE_LEVEL:-standard}" \
  --arg platform "$platform" \
  --arg instructions "$instructions" \
  --arg review "$review" \
  --arg repo_dir "$PROVE_REPO_DIR" \
  --arg device "$device" \
  --arg dev_client "$dev_client" \
  --arg port 8101 \
  --arg overrides "${overrides:-none}" \
  --arg out "$out" \
  --arg minutes "$minutes" \
  '{
    pr: $pr[0].number, title: $pr[0].title, body: ($pr[0].body | if length > 4000 then .[0:4000] + " (cut)" else . end),
    sha: $pr[0].sha, head: $pr[0].head, base: $pr[0].base,
    repo: $repo, level: $level, platform: $platform, instructions: $instructions, review: $review,
    repo_dir: $repo_dir, device: $device, dev_client: $dev_client, port: $port, overrides: $overrides,
    out: $out, minutes: $minutes
  }' > "$PROVE_ROOT/prompt-vars-$platform.json"

prompt=$(node "$PROVE_ACTION_DIR/scripts/fill.mjs" "$PROVE_ACTION_DIR/prompts/ci-prove.md" "$PROVE_ROOT/prompt-vars-$platform.json")
printf '%s\n' "$prompt" > "$PROVE_ROOT/prompt-$platform.md"

claude_flags
log "Running /prove ${PROVE_LEVEL:-standard} $platform with ${PROVE_MODEL:-claude-sonnet-5-5}"
cd "$PROVE_REPO_DIR"
status=0
claude -p "$prompt" $CLAUDE_FLAGS > "$PROVE_ROOT/transcript-$platform.jsonl" 2> "$PROVE_ROOT/claude-$platform.err" || status=$?
[[ $status -eq 0 ]] || warn "Claude Code exited with $status; see the finalize step."
jq -e . "$out/verdict.json" >/dev/null 2>&1 || warn "The check ended without a valid verdict.json."
