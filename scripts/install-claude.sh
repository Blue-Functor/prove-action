#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

version="${PROVE_CLAUDE_CODE_VERSION:-latest}"
npm install -g "@anthropic-ai/claude-code@$version" >/dev/null 2>&1 || die "Couldn't install Claude Code $version."
log "Claude Code $(claude --version)"

claude --help > "$PROVE_ROOT/claude-help.txt" 2>&1 || true
grep -q -- '--plugin-dir' "$PROVE_ROOT/claude-help.txt" || die "This Claude Code has no --plugin-dir flag, so it can't load the prove plugin."
[[ -f "$PROVE_PLUGIN_DIR/.claude-plugin/plugin.json" ]] || die "The prove plugin isn't at $PROVE_PLUGIN_DIR."
