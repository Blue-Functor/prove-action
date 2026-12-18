#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

cmd=$(app_json '.install // empty')
if [[ -z "$cmd" ]]; then
  log "The recipe has no install command."
  exit 0
fi

cwd=$(app_json '.cwd // empty')
cd "$PROVE_REPO_DIR/$cwd"
log "Installing: $cmd"
bash -c "$cmd"
