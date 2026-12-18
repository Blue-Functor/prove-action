#!/usr/bin/env bash

claude_flags() {
  local help="$PROVE_ROOT/claude-help.txt"
  CLAUDE_FLAGS="--model ${PROVE_MODEL:-claude-sonnet-5-5} --plugin-dir $PROVE_PLUGIN_DIR --permission-mode bypassPermissions --output-format stream-json --verbose"
  if grep -q -- '--setting-sources' "$help" 2>/dev/null; then
    CLAUDE_FLAGS="$CLAUDE_FLAGS --setting-sources user"
  fi
  if grep -q -- '--max-turns' "$help" 2>/dev/null; then
    CLAUDE_FLAGS="$CLAUDE_FLAGS --max-turns ${PROVE_MAX_TURNS:-400}"
  fi
  export CLAUDE_CODE_SUBAGENT_MODEL="${PROVE_MODEL:-claude-sonnet-5-5}"
}

result_line() {
  [[ -s "$1" ]] || return 0
  jq -c 'select(.type == "result")' "$1" 2>/dev/null | tail -1 || true
}
