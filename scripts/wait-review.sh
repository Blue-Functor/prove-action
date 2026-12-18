#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

dest="$PROVE_ROOT/review"
mkdir -p "$dest"
deadline=$((SECONDS + ${PROVE_REVIEW_WAIT_SECONDS:-300}))
run="repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"

artifact_id() {
  gh api "$run/artifacts?per_page=100&name=prove-review" --jq '[.artifacts[] | select(.expired | not)] | first | .id // empty' 2>/dev/null
}

review_done() {
  [[ "$(gh api "$run/jobs?per_page=100" --jq '[.jobs[] | select(.name | test("(^|/ )review$"))] | first | .status // empty' 2>/dev/null)" == completed ]]
}

while :; do
  id=$(artifact_id || true)
  if [[ -n "$id" ]] && gh api "repos/$GITHUB_REPOSITORY/actions/artifacts/$id/zip" > "$PROVE_ROOT/review.zip" 2>/dev/null \
     && unzip -o -q "$PROVE_ROOT/review.zip" -d "$dest"; then
    log "Got the code review notes."
    exit 0
  fi
  if [[ -z "$id" ]] && review_done && [[ -z "$(artifact_id || true)" ]]; then
    warn "The code review ended without notes; checking without them."
    exit 0
  fi
  if (( SECONDS >= deadline )); then
    warn "The code review wasn't ready in time; checking without its notes."
    exit 0
  fi
  sleep 15
done
