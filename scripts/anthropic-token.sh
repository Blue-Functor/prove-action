#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[[ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ]] || die "No GitHub OIDC token is available. The calling workflow needs 'permissions: id-token: write'."
for name in ANTHROPIC_ORGANIZATION_ID ANTHROPIC_SERVICE_ACCOUNT_ID ANTHROPIC_FEDERATION_RULE_ID; do
  [[ -n "${!name:-}" ]] || die "$name is empty. Set the anthropic_* inputs in the calling workflow (README, Anthropic)."
done
[[ -z "${ANTHROPIC_API_KEY:-}" ]] || warn "ANTHROPIC_API_KEY is set and wins over Workload Identity Federation."

jwt_file="$PROVE_ROOT/anthropic-jwt"
bash "$PROVE_ACTION_DIR/scripts/anthropic-token-refresh.sh" "$jwt_file" once || die "Couldn't fetch a GitHub OIDC token for Anthropic."

set_env ANTHROPIC_IDENTITY_TOKEN_FILE "$jwt_file"
set_env ANTHROPIC_ORGANIZATION_ID "$ANTHROPIC_ORGANIZATION_ID"
set_env ANTHROPIC_SERVICE_ACCOUNT_ID "$ANTHROPIC_SERVICE_ACCOUNT_ID"
set_env ANTHROPIC_FEDERATION_RULE_ID "$ANTHROPIC_FEDERATION_RULE_ID"
[[ -z "${ANTHROPIC_WORKSPACE_ID:-}" ]] || set_env ANTHROPIC_WORKSPACE_ID "$ANTHROPIC_WORKSPACE_ID"

nohup bash "$PROVE_ACTION_DIR/scripts/anthropic-token-refresh.sh" "$jwt_file" loop > "$PROVE_ROOT/anthropic-refresh.log" 2>&1 &
log "Anthropic: federated login set up; the GitHub token is refreshed every 4 minutes."
