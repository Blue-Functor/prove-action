#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
source "$PROVE_ACTION_DIR/scripts/claude-flags.sh"

out="$PROVE_ROOT/out/review"
mkdir -p "$out"

if [[ "${PROVE_SMOKE:-false}" == true ]]; then
  printf 'Smoke run: the code review was skipped.\n' > "$out/review.md"
  printf 'Smoke run: no review notes.\n' > "$out/notes.md"
  echo '{}' > "$out/meta.json"
  exit 0
fi

jq -n \
  --slurpfile pr "$PROVE_ROOT/pr.json" \
  --arg repo "$GITHUB_REPOSITORY" \
  --arg repo_dir "$PROVE_REPO_DIR" \
  --arg out "$out" \
  '{pr: $pr[0].number, title: $pr[0].title, base: $pr[0].base, head: $pr[0].head, repo: $repo, repo_dir: $repo_dir, out: $out}' \
  > "$PROVE_ROOT/prompt-vars-review.json"
prompt=$(node "$PROVE_ACTION_DIR/scripts/fill.mjs" "$PROVE_ACTION_DIR/prompts/review.md" "$PROVE_ROOT/prompt-vars-review.json")

claude_flags
log "Reviewing PR #$(jq -r .number "$PROVE_ROOT/pr.json") with the pr-reviewer"
cd "$PROVE_REPO_DIR"
transcript="$PROVE_ROOT/transcript-review.jsonl"
claude -p "$prompt" $CLAUDE_FLAGS > "$transcript" 2> "$PROVE_ROOT/claude-review.err" || warn "Claude Code exited with $?."

result=$(result_line "$transcript")
[[ -n "$result" ]] || result='{}'
if [[ ! -s "$out/review.md" ]]; then
  jq -r '.result // empty' <<<"$result" > "$out/review.md"
fi
[[ -s "$out/review.md" ]] || echo "The code review didn't finish. The run log has the details." > "$out/review.md"
jq '{cost_usd: (.total_cost_usd // null), duration_ms: (.duration_ms // null), turns: (.num_turns // null)}' <<<"$result" > "$out/meta.json"
