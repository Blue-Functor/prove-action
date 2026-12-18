#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

pr=$(jq -r .number "$PROVE_ROOT/pr.json")
sha=$(jq -r .sha "$PROVE_ROOT/pr.json")
artifacts="$PROVE_ROOT/artifacts"
render="$PROVE_ROOT/comment"
run_url="${GITHUB_SERVER_URL:-https://github.com}/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
mkdir -p "$artifacts" "$render"

started=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID" --jq '.run_started_at' 2>/dev/null || true)
minutes=null
if [[ -n "$started" ]]; then
  minutes=$(node -e 'const s = Date.parse(process.argv[1]); console.log(Number.isNaN(s) ? "null" : Math.max(1, Math.round((Date.now() - s) / 60000)))' "$started")
fi

needs=${PROVE_NEEDS:-}
[[ -n "$needs" ]] || needs='{}'

jq -n \
  --arg sha "$sha" \
  --arg run_url "$run_url" \
  --arg level "${PROVE_LEVEL:-standard}" \
  --arg model "${PROVE_MODEL:-claude-sonnet-5-5}" \
  --arg platforms "${PROVE_PLATFORMS:-android}" \
  --argjson minutes "$minutes" \
  --argjson needs "$needs" \
  '{sha: $sha, run_url: $run_url, level: $level, model: $model, platforms: $platforms, minutes: $minutes, needs: $needs}' \
  > "$PROVE_ROOT/meta.json"

node "$PROVE_ACTION_DIR/scripts/render-comment.mjs" --root "$artifacts" --prefix prove- --meta "$PROVE_ROOT/meta.json" \
  --review "$artifacts/prove-review/review.md" --previous "$PROVE_ROOT/previous.md" --out "$render" || die "Couldn't render the comment."

summary() {
  {
    sed -n '/^### prove (CI)/,/<!-- prove-ci:compact-end -->/p' "$render/comment.md" | grep -v '^<!-- prove-ci'
    [[ -z "${1:-}" ]] || printf '\n%s\n' "$1"
  } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
}

status() {
  local state description target
  state=$(jq -r .state "$render/result.json")
  description=$(jq -r .description "$render/result.json")
  target=${1:-$run_url}
  gh api "repos/$GITHUB_REPOSITORY/statuses/$sha" -f state="$state" -f context=prove \
    -f description="$description" -f target_url="$target" >/dev/null \
    || warn "Couldn't set the prove commit status. The calling workflow needs 'statuses: write'."
}

shrink_images() {
  local tool=""
  if command -v magick >/dev/null; then tool=magick
  elif command -v convert >/dev/null; then tool=convert
  fi
  [[ -n "$tool" ]] || return 0
  find "$render" -maxdepth 1 -type f \( -name '*.png' -o -name '*.jpg' -o -name '*.jpeg' \) -print0 |
    while IFS= read -r -d '' image; do
      "$tool" "$image" -resize '720x1600>' "$image" 2>/dev/null || true
    done
}

ensure_gh_attach() {
  if gh pr comment --help 2>/dev/null | grep -q -- '--attach'; then return 0; fi
  log "This runner's gh has no --attach; fetching the latest gh."
  local dir="$PROVE_ROOT/gh" arch=amd64
  [[ "$(uname -m)" == aarch64 || "$(uname -m)" == arm64 ]] && arch=arm64
  mkdir -p "$dir"
  gh release download -R cli/cli --pattern "gh_*_linux_${arch}.tar.gz" -D "$dir" --clobber >/dev/null || return 1
  tar -xzf "$dir"/gh_*_linux_"${arch}".tar.gz -C "$dir" || return 1
  PATH="$(dirname "$(find "$dir" -path '*/bin/gh' | head -1)"):$PATH"
  export PATH
  gh pr comment --help 2>/dev/null | grep -q -- '--attach'
}

[[ -s "$render/comment.md" ]] || die "Couldn't render the comment."

if [[ -z "${PROVE_BOT_TOKEN:-}" ]]; then
  warn "PROVE_BOT_TOKEN isn't set in this repo, so nothing was posted on the PR. The result is in this summary and in the run's artifacts."
  summary "Not posted: PROVE_BOT_TOKEN isn't set."
  status
  exit 0
fi

shrink_images
ensure_gh_attach || die "Couldn't get a gh with --attach."

attach=()
while IFS= read -r name; do
  [[ -n "$name" ]] && attach+=(--attach "$render/$name")
done < <(jq -r '.attachments[]' "$render/result.json")

edit=()
if [[ -s "$PROVE_ROOT/previous.md" && "${PROVE_LAST_IS_OURS:-false}" == true ]]; then
  edit=(--edit-last --create-if-none)
fi

wait=30
deadline=$((SECONDS + ${PROVE_POST_RETRY_SECONDS:-1080}))
while :; do
  if url=$(GH_TOKEN="$PROVE_BOT_TOKEN" gh pr comment "$pr" -R "$GITHUB_REPOSITORY" --body-file "$render/comment.md" "${edit[@]}" "${attach[@]}" 2>"$PROVE_ROOT/post.err"); then
    break
  fi
  if grep -q -i -E '429|rate limit|too many requests|secondary rate' "$PROVE_ROOT/post.err" && (( SECONDS + wait < deadline )); then
    warn "GitHub is limiting uploads; trying again in ${wait}s."
    sleep "$wait"
    wait=$(( wait * 2 > 240 ? 240 : wait * 2 ))
    continue
  fi
  if grep -q -E '404|Not Found' "$PROVE_ROOT/post.err"; then
    warn "Upload refused (404). The bot user needs the Write role on $GITHUB_REPOSITORY to attach files."
  fi
  sed 's/^/  /' "$PROVE_ROOT/post.err" >&2
  summary "Posting failed; see the post step's log."
  status
  exit 1
done

url=$(grep -o 'https://[^ ]*' <<<"$url" | tail -1)
log "Posted: ${url:-the PR}"
summary "Posted on the PR: ${url:-#$pr}"
status "${url:-}"
