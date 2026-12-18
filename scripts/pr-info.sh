#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

pr="${PROVE_PR:-}"
[[ "$pr" =~ ^[0-9]+$ ]] || die "The pr input must be a pull request number, got '$pr'."

info=$(gh api "repos/$GITHUB_REPOSITORY/pulls/$pr") || die "Couldn't read PR #$pr in $GITHUB_REPOSITORY."

head_repo=$(jq -r '.head.repo.full_name // ""' <<<"$info")
[[ "$head_repo" == "$GITHUB_REPOSITORY" ]] || die "PR #$pr comes from ${head_repo:-a deleted fork}. prove only checks PRs whose branch is in $GITHUB_REPOSITORY."

jq '{number, title, body: (.body // ""), state, merged, url: .html_url, sha: .head.sha, head: .head.ref, base: .base.ref}' <<<"$info" > "$PROVE_ROOT/pr.json"

set_output sha "$(jq -r .sha "$PROVE_ROOT/pr.json")"
set_output base "$(jq -r .base "$PROVE_ROOT/pr.json")"
set_output head "$(jq -r .head "$PROVE_ROOT/pr.json")"

state=$(jq -r .state "$PROVE_ROOT/pr.json")
[[ "$state" == open ]] || warn "PR #$pr is $state. Checking its last head commit anyway."
log "PR #$pr: $(jq -r '.title' "$PROVE_ROOT/pr.json") at $(jq -r '.sha[0:7]' "$PROVE_ROOT/pr.json")"
