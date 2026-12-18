#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

all="${PROVE_ALL_SECRETS:-}"
[[ -n "$all" ]] || all='{}'

missing=""
while IFS=$'\t' read -r env_name secret_name; do
  [[ -n "$env_name" ]] || continue
  value=$(jq -r --arg s "$secret_name" '.[$s] // empty' <<<"$all")
  if [[ -z "$value" ]]; then
    missing="$missing $secret_name (for $env_name),"
    continue
  fi
  set_env "$env_name" "$value"
done < <(app_json '.secrets // {} | to_entries[] | [.key, .value] | @tsv')
[[ -z "$missing" || "$all" == '{}' ]] || warn "These secrets aren't set in this repo:${missing%,}. The check may stop where it needs them."

: > "$PROVE_ROOT/env-overrides.txt"
while IFS= read -r line; do
  [[ "$line" =~ ^[[:space:]]*$ ]] && continue
  [[ "$line" == *=* ]] || die "Each line of the env input is NAME=value; got '$line'."
  name=${line%%=*}
  name=${name//[[:space:]]/}
  [[ "$name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || die "'$name' isn't a valid environment variable name."
  set_env "$name" "${line#*=}"
  printf '%s\n' "$name" >> "$PROVE_ROOT/env-overrides.txt"
done <<<"${PROVE_ENV_OVERRIDES:-}"
