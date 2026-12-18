#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

platform=${1:?platform}
dir="$PROVE_ROOT/dev-client/$platform"
logs="$PROVE_ROOT/out/$platform/ci-logs"
mkdir -p "$dir" "$logs"

dev_client=$(jq -c --arg p "$platform" '.dev_client[$p] // {}' "$PROVE_ROOT/app.json")
profile=$(jq -r '.eas_profile // empty' <<<"$dev_client")
url=$(jq -r '.url // empty' <<<"$dev_client")
app_dir="$PROVE_REPO_DIR/$(app_json '.path // "."')"
note=""

eas() {
  (cd "$app_dir" && npx -y "eas-cli@${PROVE_EAS_CLI_VERSION:-latest}" "$@")
}

finish() {
  set_output path "$1"
  set_env "PROVE_DEV_CLIENT_${platform}" "$1"
  printf '%s\n' "$2" > "$PROVE_ROOT/dev-client-$platform.txt"
  log "$2"
  exit 0
}

if [[ -n "$profile" ]]; then
  [[ -n "${EXPO_TOKEN:-}" ]] || die "The recipe's $platform dev client is the EAS profile '$profile', but the EXPO_TOKEN secret isn't set in this repo."

  fingerprint=$(eas fingerprint:generate -p "$platform" --build-profile "$profile" --json --non-interactive 2>"$logs/fingerprint.log" | jq -r '.hash // empty') || true
  [[ -n "$fingerprint" ]] || die "Couldn't compute the $platform fingerprint; see ci-logs/fingerprint.log in the proof artifact."

  simulator=""
  [[ "$platform" == ios ]] && simulator="--simulator"
  build=$(eas build:list -p "$platform" $simulator --build-profile "$profile" --fingerprint-hash "$fingerprint" \
    --status finished --limit 1 --json --non-interactive 2>"$logs/eas-build-list.log" | jq -c '.[0] // empty') || true
  how="Reused EAS build"

  if [[ -z "$build" ]]; then
    [[ "${PROVE_BUILD_ON_MISS:-true}" == true ]] || die "No finished EAS '$profile' build for fingerprint ${fingerprint:0:12}, and build_on_miss is off."
    log "No EAS '$profile' build for fingerprint ${fingerprint:0:12} yet: native code changed. Building on EAS and waiting."
    build=$(eas build -p "$platform" --profile "$profile" --non-interactive --wait --json 2>"$logs/eas-build.log" | jq -c '.[0] // empty') || true
    [[ -n "$build" ]] || die "The EAS build didn't finish; see ci-logs/eas-build.log in the proof artifact."
    how="Built on EAS"
  fi

  url=$(jq -r '.artifacts.applicationArchiveUrl // .artifacts.buildUrl // empty' <<<"$build")
  [[ -n "$url" ]] || die "EAS build $(jq -r .id <<<"$build") has no file to download."
  note="$how $(jq -r .id <<<"$build") (profile $profile, fingerprint ${fingerprint:0:12})"
fi

[[ -n "$url" ]] || finish "" "No prebuilt dev client in the recipe for $platform: /prove builds it as the recipe says."

file="$dir/download"
curl -sSfL --retry 3 "$url" -o "$file" || die "Couldn't download the $platform dev client."
[[ -n "$note" ]] || note="Downloaded from the recipe's url"

case $platform in
  android)
    mv "$file" "$dir/app.apk"
    finish "$dir/app.apk" "$note, installed on the emulator."
    ;;
  ios)
    mkdir -p "$dir/unpacked"
    tar -xzf "$file" -C "$dir/unpacked" || die "The iOS dev client isn't a .tar.gz with a simulator .app inside."
    app=$(find "$dir/unpacked" -maxdepth 4 -type d -name '*.app' | head -1)
    [[ -n "$app" ]] || die "No .app inside the iOS dev client download."
    finish "$app" "$note, installed on the simulator."
    ;;
  *)
    finish "" "Dev clients only apply to android and ios."
    ;;
esac
