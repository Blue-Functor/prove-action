#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[[ "$(uname -s)" == Darwin ]] || die "iOS needs a macOS runner."
logs="$PROVE_ROOT/out/ios/ci-logs"
mkdir -p "$logs"

if [[ -n "${PROVE_XCODE:-}" ]]; then
  sudo xcode-select -s "/Applications/Xcode_${PROVE_XCODE}.app" || die "Xcode $PROVE_XCODE isn't on this runner."
fi

level="${PROVE_LEVEL:-standard}"
want=$(jq -r --arg l "$level" '(.devices.ios[$l] // .devices.ios.standard // [])[0] // empty | tostring' "$PROVE_ROOT/app.json")
runtimes=$(xcrun simctl list runtimes -j)

pick_runtime() {
  jq -r --arg v "$1" '[.runtimes[] | select(.isAvailable and .platform == "iOS") | select($v == "" or .version == $v or (.version | startswith($v + ".")))]
    | sort_by(.version | split(".") | map(tonumber)) | last | .identifier // empty' <<<"$runtimes"
}

runtime=$(pick_runtime "$want")
if [[ -z "$runtime" ]]; then
  [[ -z "$want" ]] || warn "No iOS $want runtime on this runner; using the newest one."
  runtime=$(pick_runtime "")
fi
[[ -n "$runtime" ]] || die "No iOS simulator runtime on this runner."
version=$(jq -r --arg r "$runtime" '.runtimes[] | select(.identifier == $r) | .version' <<<"$runtimes")

device_type=$(jq -r --arg r "$runtime" '[.runtimes[] | select(.identifier == $r) | .supportedDeviceTypes[]
  | select(.productFamily == "iPhone") | select(.name | test("^iPhone [0-9]+$"))]
  | sort_by(.name | capture("(?<n>[0-9]+)").n | tonumber) | last | .identifier // empty' <<<"$runtimes")
[[ -n "$device_type" ]] || device_type=$(jq -r --arg r "$runtime" '[.runtimes[] | select(.identifier == $r) | .supportedDeviceTypes[] | select(.productFamily == "iPhone")] | last | .identifier' <<<"$runtimes")
device_name=$(jq -r --arg r "$runtime" --arg d "$device_type" '.runtimes[] | select(.identifier == $r) | .supportedDeviceTypes[] | select(.identifier == $d) | .name' <<<"$runtimes")

udid=$(xcrun simctl create prove-ios "$device_type" "$runtime")
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b > "$logs/bootstatus.log" 2>&1 || die "The simulator didn't boot; see ci-logs/bootstatus.log."

bundle=$(app_json '.ids.ios // empty')
app="${PROVE_DEV_CLIENT_ios:-}"
installed="no dev client installed yet"
if [[ -n "$app" ]]; then
  xcrun simctl install "$udid" "$app" > "$logs/install.log" 2>&1 || die "Couldn't install the dev client; see ci-logs/install.log."
  installed="dev client installed"
fi

location=$(app_json '.devices.location // empty | if type == "array" then "\(.[0]),\(.[1])" else empty end')
if [[ -n "$location" ]]; then
  xcrun simctl location "$udid" set "$location" || warn "Couldn't set the simulator's location."
fi

if [[ -n "$bundle" ]]; then
  for name in $(app_json '.devices.grant // [] | .[]'); do
    case $name in
      location|photos|camera|contacts|microphone) service=$name ;;
      notifications) warn "simctl can't grant notifications; the app may ask."; continue ;;
      *) warn "Don't know the iOS privacy service for '$name'."; continue ;;
    esac
    xcrun simctl privacy "$udid" grant "$service" "$bundle" >/dev/null 2>&1 || warn "Couldn't grant $service to $bundle."
  done
fi

printf 'iOS %s\n' "$version" > "$PROVE_ROOT/label-ios.txt"
printf 'iOS %s simulator, %s, udid %s, %s%s. No Simulator window: everything works headless.\n' \
  "$version" "$device_name" "$udid" "$installed" "${location:+, location set to $location}" > "$PROVE_ROOT/device-ios.txt"
printf '%s\n' "$udid" > "$PROVE_ROOT/udid-ios.txt"
set_output udid "$udid"
log "$(cat "$PROVE_ROOT/device-ios.txt")"
