#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

: > "$PROVE_ROOT/previous.md"
set_env PROVE_LAST_IS_OURS false
[[ -n "${PROVE_BOT_TOKEN:-}" ]] || exit 0

pr=$(jq -r .number "$PROVE_ROOT/pr.json")
me=$(GH_TOKEN="$PROVE_BOT_TOKEN" gh api user --jq .login 2>/dev/null) || { warn "PROVE_BOT_TOKEN doesn't work: GitHub didn't accept it."; exit 0; }

last=$(GH_TOKEN="$PROVE_BOT_TOKEN" gh api --paginate "repos/$GITHUB_REPOSITORY/issues/$pr/comments?per_page=100" \
  --jq ".[] | select(.user.login == \"$me\") | {id, body}" 2>/dev/null | jq -s 'last // empty') || true
[[ -n "$last" ]] || exit 0

jq -r .body <<<"$last" > "$PROVE_ROOT/previous.md"
if grep -qF '<!-- prove-ci -->' "$PROVE_ROOT/previous.md"; then
  set_env PROVE_LAST_IS_OURS true
else
  : > "$PROVE_ROOT/previous.md"
fi
