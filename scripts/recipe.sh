#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

recipe="$PROVE_REPO_DIR/.claude/prove/recipe.yml"
[[ -f "$recipe" ]] || die "The PR head has no .claude/prove/recipe.yml. Run /prove once on a laptop to write the bundle, then commit it."
ruby "$PROVE_ACTION_DIR/scripts/recipe-to-json.rb" "$recipe" > "$PROVE_ROOT/recipe.json"

platform="${PROVE_PLATFORM:-}"
app="${PROVE_APP_INPUT:-}"
if [[ -z "$app" ]]; then
  app=$(jq -r --arg p "$platform" '[.apps | to_entries[] | select($p == "" or ((.value.platforms // []) | index($p)) != null)] | first | .key // empty' "$PROVE_ROOT/recipe.json")
fi
[[ -n "$app" ]] || die "No app in recipe.yml ships on ${platform:-any platform}."

jq --arg app "$app" '.apps[$app] // error("recipe.yml has no app named \($app)")' "$PROVE_ROOT/recipe.json" > "$PROVE_ROOT/app.json"
set_env PROVE_APP "$app"
set_output app "$app"

cd "$PROVE_REPO_DIR"
pm="" lockfile=""
if [[ -f yarn.lock ]]; then pm=yarn lockfile=repo/yarn.lock
elif [[ -f pnpm-lock.yaml ]]; then pm=pnpm lockfile=repo/pnpm-lock.yaml
elif [[ -f package-lock.json ]]; then pm=npm lockfile=repo/package-lock.json
fi
set_output pm "$pm"
set_output lockfile "$lockfile"

node_version_file=""
for f in .nvmrc .node-version; do
  if [[ -f "$f" ]]; then node_version_file="repo/$f"; break; fi
done
set_output node_version_file "$node_version_file"

corepack=false
if [[ -f package.json ]] && jq -e '.packageManager' package.json >/dev/null 2>&1; then corepack=true; fi
set_output corepack "$corepack"

log "App '$app' ($(app_json '.kind // "unknown kind"')) at $(app_json '.path // "."')"
