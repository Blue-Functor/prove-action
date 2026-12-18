#!/usr/bin/env bash
set -euo pipefail

PROVE_ROOT="${PROVE_ROOT:-${RUNNER_TEMP:-/tmp}/prove}"
PROVE_ACTION_DIR="${PROVE_ACTION_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PROVE_REPO_DIR="${PROVE_REPO_DIR:-${GITHUB_WORKSPACE:-$PWD}/repo}"
PROVE_PLUGIN_DIR="${PROVE_PLUGIN_DIR:-${GITHUB_WORKSPACE:-$PWD}/.prove/plugin}"
mkdir -p "$PROVE_ROOT"

log() { printf '[prove] %s\n' "$*" >&2; }
warn() { printf '::warning::%s\n' "$*" >&2; }
die() { printf '::error::%s\n' "$*" >&2; exit 1; }

set_output() {
  local name=$1 value=$2 delim="prove_${RANDOM}${RANDOM}"
  printf '%s<<%s\n%s\n%s\n' "$name" "$delim" "$value" "$delim" >> "${GITHUB_OUTPUT:-/dev/null}"
}

set_env() {
  local name=$1 value=$2 delim="prove_${RANDOM}${RANDOM}"
  printf '%s<<%s\n%s\n%s\n' "$name" "$delim" "$value" "$delim" >> "${GITHUB_ENV:-/dev/null}"
  export "$name=$value"
}

app_json() { jq -r "$@" "$PROVE_ROOT/app.json"; }

platform_label() {
  local platform=$1 file="$PROVE_ROOT/label-$1.txt"
  if [[ -s "$file" ]]; then cat "$file"; return; fi
  case $platform in
    android) echo Android ;;
    ios) echo iOS ;;
    web) echo Web ;;
    *) echo "$platform" ;;
  esac
}
