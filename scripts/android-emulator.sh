#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mode=${1:?mode}
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
[[ -n "$sdk" ]] || die "ANDROID_HOME isn't set on this runner."

api=$(app_json '.devices.android_api // 36 | tostring')
variant="${PROVE_ANDROID_IMAGE:-google_apis}"
case "$(uname -m)" in
  arm64|aarch64) abi=arm64-v8a ;;
  *) abi=x86_64 ;;
esac
image="system-images;android-$api;$variant;$abi"
avd=prove-android
port=5554
serial="emulator-$port"
snapshot=prove-ready
export ANDROID_AVD_HOME="$HOME/.android/avd"
sdkmanager="$sdk/cmdline-tools/latest/bin/sdkmanager"
avdmanager="$sdk/cmdline-tools/latest/bin/avdmanager"
emulator="$sdk/emulator/emulator"
adb="$sdk/platform-tools/adb"
logs="$PROVE_ROOT/out/android/ci-logs"
mkdir -p "$logs" "$ANDROID_AVD_HOME"

enable_kvm() {
  [[ "$(uname -s)" == Linux ]] || return 0
  echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules >/dev/null
  sudo udevadm control --reload-rules
  sudo udevadm trigger --name-match=kvm
  sudo udevadm settle --timeout=10 || true
  [[ -e /dev/kvm ]] || die "This runner has no /dev/kvm, so the Android emulator can't run. $(grep -c -E 'vmx|svm' /proc/cpuinfo) CPU flags for virtualization."
  if [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
    sudo chmod 666 /dev/kvm || true
  fi
  [[ -r /dev/kvm && -w /dev/kvm ]] || die "/dev/kvm isn't usable on this runner ($(ls -l /dev/kvm)), so the Android emulator can't run."
  log "KVM: $(ls -l /dev/kvm)"
}

boot() {
  nohup "$emulator" -avd "$avd" -port "$port" -no-window -gpu swiftshader_indirect -no-boot-anim -no-audio \
    -camera-back none -camera-front none -memory 3072 "$@" > "$logs/emulator.log" 2>&1 &
  timeout 300 "$adb" -s "$serial" wait-for-device || die "The emulator never came up; see ci-logs/emulator.log in the proof artifact."
  local deadline=$((SECONDS + 420))
  until [[ "$("$adb" -s "$serial" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; do
    (( SECONDS < deadline )) || die "The emulator didn't finish booting in 7 minutes; see ci-logs/emulator.log."
    sleep 5
  done
}

wait_for_home() {
  local deadline=$((SECONDS + $1)) focus="" settled=0
  "$adb" -s "$serial" shell settings put global hide_error_dialogs 1 >/dev/null 2>&1 || true
  while (( SECONDS < deadline )); do
    focus=$("$adb" -s "$serial" shell dumpsys window 2>/dev/null | grep -m1 'mCurrentFocus=' | tr -d '\r' || true)
    if [[ "$focus" == *"Not Responding"* || "$focus" == *"isn't responding"* || "$focus" == *"Application Error"* ]]; then
      settled=0
      "$adb" -s "$serial" shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
    elif [[ "$focus" == *Launcher* ]]; then
      settled=$((settled + 1))
      (( settled >= 3 )) && return 0
    else
      settled=0
      "$adb" -s "$serial" shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
    fi
    sleep 5
  done
  warn "The emulator's home screen didn't settle in time (last focus: ${focus:-none})."
  return 1
}

grant_permissions() {
  local package=$1 name permission
  for name in $(app_json '.devices.grant // [] | .[]'); do
    case $name in
      location) permission="ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION" ;;
      notifications) permission="POST_NOTIFICATIONS" ;;
      photos) permission="READ_MEDIA_IMAGES" ;;
      camera) permission="CAMERA" ;;
      contacts) permission="READ_CONTACTS" ;;
      microphone) permission="RECORD_AUDIO" ;;
      *) warn "Don't know the Android permission for '$name'."; continue ;;
    esac
    for p in $permission; do
      "$adb" -s "$serial" shell pm grant "$package" "android.permission.$p" >/dev/null 2>&1 || warn "Couldn't grant $p to $package."
    done
  done
}

free_disk() {
  [[ "$(uname -s)" == Linux ]] || return 0
  local before after
  before=$(df -h / | awk 'NR==2 {print $4}')
  sudo rm -rf /usr/share/dotnet /opt/ghc /usr/local/.ghcup /opt/hostedtoolcache/CodeQL /usr/share/swift \
    /usr/local/share/boost /usr/local/share/powershell /usr/local/julia* /opt/az 2>/dev/null || true
  after=$(df -h / | awk 'NR==2 {print $4}')
  log "Disk: $before free, $after after removing toolchains this job doesn't use"
}

ensure_tools() {
  local missing=()
  [[ -x "$emulator" ]] || missing+=(emulator)
  [[ -x "$adb" ]] || missing+=(platform-tools)
  (( ${#missing[@]} )) || return 0
  [[ -x "$sdkmanager" ]] || die "No sdkmanager at $sdkmanager, so the Android tools can't be installed."
  log "Installing ${missing[*]}"
  yes | "$sdkmanager" --licenses >/dev/null 2>&1 || true
  "$sdkmanager" --install "${missing[@]}" > "$logs/sdkmanager-tools.log" 2>&1 || die "Couldn't install ${missing[*]}; see ci-logs/sdkmanager-tools.log."
}

ensure_tools

case $mode in
  prepare)
    free_disk
    version=$(sed -n 's/^Pkg.Revision=//p' "$sdk/emulator/source.properties" 2>/dev/null | head -1 || true)
    set_output key "prove-avd-$(uname -s)-$abi-$api-$variant-${version:-unknown}-v2"
    set_output paths "$sdk/system-images/android-$api/$variant/$abi
$ANDROID_AVD_HOME"
    ;;

  create)
    enable_kvm
    if [[ ! -d "$sdk/system-images/android-$api/$variant/$abi" ]]; then
      yes | "$sdkmanager" --licenses >/dev/null 2>&1 || true
      log "Installing $image"
      "$sdkmanager" --install "$image" > "$logs/sdkmanager.log" 2>&1 || die "Couldn't install $image; see ci-logs/sdkmanager.log."
    fi
    echo no | "$avdmanager" create avd -n "$avd" -k "$image" -d pixel_7 --force > "$logs/avdmanager.log" 2>&1 \
      || die "Couldn't create the AVD; see ci-logs/avdmanager.log."
    log "Cold boot to make a snapshot (only when the AVD cache misses)"
    boot -no-snapshot-load -no-snapshot-save
    wait_for_home 600 || die "The emulator never reached a working home screen, so no snapshot was saved; see ci-logs/emulator.log."
    sleep 15
    wait_for_home 120 || die "The emulator's home screen stopped responding before the snapshot."
    "$adb" -s "$serial" emu avd snapshot save "$snapshot" >/dev/null
    "$adb" -s "$serial" emu kill >/dev/null 2>&1 || true
    for _ in $(seq 1 30); do
      pgrep -f qemu-system >/dev/null || break
      sleep 2
    done
    find "$ANDROID_AVD_HOME" -name '*.lock' -prune -exec rm -rf {} + 2>/dev/null || true
    log "AVD and snapshot: $(du -sh "$ANDROID_AVD_HOME" | cut -f1); disk free: $(df -h / | awk 'NR==2 {print $4}')"
    ;;

  start)
    enable_kvm
    if [[ -d "$ANDROID_AVD_HOME/$avd.avd/snapshots/$snapshot" ]]; then
      boot -snapshot "$snapshot" -no-snapshot-save
      how="booted from a cached snapshot"
    else
      boot -no-snapshot
      how="cold boot"
    fi
    wait_for_home 240 || how="$how, home screen slow to respond"

    package=$(app_json '.ids.android // empty')
    apk="${PROVE_DEV_CLIENT_android:-}"
    installed="no dev client installed yet"
    if [[ -n "$apk" ]]; then
      "$adb" -s "$serial" install -r "$apk" > "$logs/install.log" 2>&1 || die "Couldn't install the dev client; see ci-logs/install.log."
      installed="dev client installed"
    fi

    location=$(app_json '.devices.location // empty | if type == "array" then "\(.[1]) \(.[0])" else empty end')
    if [[ -n "$location" ]]; then
      "$adb" -s "$serial" emu geo fix $location >/dev/null
    fi
    if [[ -n "$package" && -n "$apk" ]]; then
      grant_permissions "$package"
    fi

    printf 'Android %s\n' "$api" > "$PROVE_ROOT/label-android.txt"
    printf 'Android %s emulator (%s, %s), serial %s, console port %s, %s, %s%s.\n' \
      "$api" "$variant" "$abi" "$serial" "$port" "$how" "$installed" \
      "${location:+, location set to $(app_json '.devices.location | "\(.[0]),\(.[1])"')}" > "$PROVE_ROOT/device-android.txt"
    set_output serial "$serial"
    log "$(cat "$PROVE_ROOT/device-android.txt")"
    ;;

  *)
    die "Unknown mode $mode"
    ;;
esac
