#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

platform=${1:?platform}
out="$PROVE_ROOT/out/$platform"
mkdir -p "$out/ci-logs"
label=$(platform_label "$platform")
checks='[]'
failed=""

check() {
  local step=$1 file=$2 ok=$3
  local result=pass
  [[ "$ok" == true && -s "$out/$file" ]] || { result=fail; failed="$failed $step;"; }
  checks=$(jq -c --arg s "$step" --arg f "$file" --arg r "$result" '. + [{step: $s, expected: "A non-empty \($f)", saw: (if $r == "pass" then "Saved" else "Nothing saved" end), result: $r, screenshot: $f}]' <<<"$checks")
}

case $platform in
  android)
    adb="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}/platform-tools/adb"
    serial=emulator-5554
    ok=true; "$adb" -s "$serial" exec-out screencap -p > "$out/01-home.png" || ok=false
    check "Screenshot of the home screen" 01-home.png "$ok"
    started=$SECONDS
    "$adb" -s "$serial" shell am start -W -a android.settings.SETTINGS > "$out/ci-logs/settings-start.txt" 2>&1 || true
    until "$adb" -s "$serial" shell dumpsys window 2>/dev/null | grep -m1 'mCurrentFocus=' | grep -q -i settings || (( SECONDS - started > 60 )); do
      sleep 2
    done
    log "Settings took $((SECONDS - started))s to open on this runner"
    sleep 3
    "$adb" -s "$serial" shell rm -f /sdcard/prove-smoke.mp4 >/dev/null 2>&1 || true
    "$adb" -s "$serial" shell screenrecord --size 720x1600 --bit-rate 4000000 /sdcard/prove-smoke.mp4 &
    sleep 2
    "$adb" -s "$serial" shell input swipe 360 1300 360 400 600 >/dev/null 2>&1 || true
    sleep 3
    "$adb" -s "$serial" shell pkill -INT screenrecord >/dev/null 2>&1 || true
    wait || true
    sleep 2
    ok=true; "$adb" -s "$serial" pull /sdcard/prove-smoke.mp4 "$out/02-settings-scroll.mp4" >/dev/null 2>&1 || ok=false
    check "Recording of Settings scrolling" 02-settings-scroll.mp4 "$ok"
    ok=true; "$adb" -s "$serial" exec-out screencap -p > "$out/03-settings.png" || ok=false
    check "Screenshot of Settings" 03-settings.png "$ok"
    shots='[{"file":"01-home.png","caption":"Home screen"},{"file":"03-settings.png","caption":"Settings after scrolling"}]'
    recordings='[{"file":"02-settings-scroll.mp4","caption":"Scrolling Settings"}]'
    ;;
  ios)
    udid=$(cat "$PROVE_ROOT/udid-ios.txt" 2>/dev/null || true)
    [[ -n "$udid" ]] || udid=booted
    ok=true; xcrun simctl io "$udid" screenshot "$out/01-home.png" >/dev/null 2>&1 || ok=false
    check "Screenshot of the home screen" 01-home.png "$ok"
    xcrun simctl io "$udid" recordVideo --codec h264 --force "$out/02-settings.mov" >/dev/null 2>&1 &
    recorder=$!
    sleep 2
    xcrun simctl launch "$udid" com.apple.Preferences >/dev/null 2>&1 || true
    sleep 4
    kill -INT "$recorder" 2>/dev/null || true
    wait "$recorder" 2>/dev/null || true
    check "Recording of opening Settings" 02-settings.mov true
    ok=true; xcrun simctl io "$udid" screenshot "$out/03-settings.png" >/dev/null 2>&1 || ok=false
    check "Screenshot of Settings" 03-settings.png "$ok"
    shots='[{"file":"01-home.png","caption":"Home screen"},{"file":"03-settings.png","caption":"Settings"}]'
    recordings='[{"file":"02-settings.mov","caption":"Opening Settings"}]'
    ;;
  web)
    ok=true; npx -y playwright screenshot --viewport-size=1280,800 https://example.com "$out/01-example.png" >/dev/null 2>&1 || ok=false
    check "Screenshot of example.com in Chromium" 01-example.png "$ok"
    shots='[{"file":"01-example.png","caption":"example.com in Chromium"}]'
    recordings='[]'
    ;;
  *)
    die "Unknown platform $platform"
    ;;
esac

if [[ -z "$failed" ]]; then
  verdict=PASS
  line="$label: smoke run passed. The device booted, and screenshots and a recording were saved. /prove didn't run."
else
  verdict="COULD NOT VERIFY"
  line="$label: smoke run failed at:${failed%;}."
fi

jq -n --arg p "$platform" --arg v "$verdict" --arg l "$line" --argjson c "$checks" --argjson s "$shots" --argjson r "$recordings" \
  '{platform: $p, verdict: $v, line: $l, summary: "Smoke run: tests the runner, the device, the artifacts and the comment, without Claude.", checks: $c,
    key_screenshots: [$s[] | select(.file as $f | $c | any(.screenshot == $f and .result == "pass"))],
    recordings: [$r[] | select(.file as $f | $c | any(.screenshot == $f and .result == "pass"))],
    not_checked: ["The app itself: smoke runs don'"'"'t start it or run /prove"]}' > "$out/verdict.json"
log "$line"
