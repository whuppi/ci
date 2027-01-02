#!/usr/bin/env bash
# Probe only: what locks the iOS 18.0 simulator, and what lifts the lock.
# lock.sh before <udid>      the variant's preferences, written before the first boot, and a
#                            watcher that takes the screen every 10 seconds for 10 minutes
# lock.sh watch <udid>       that watcher
# lock.sh ladder <v> <udid>  shows a page; while the device stays locked, a second boot, then
#                            the Home key through Simulator.app; exit 0 when a page was drawn
# lock.sh record <v> <udid>  SpringBoard's own lines since the boot, and the crash reports
# lock.sh keys <v>           the lock and dim names in the runtime's SpringBoard binaries
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
variant="${PROBE_VARIANT:-asis}"
out="${GITHUB_WORKSPACE:-$PWD}/test-results"
mkdir -p "$out"
pre="$out/ios-simulator-walk-lock"

limited() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }
say() { echo "$(date -u +%H:%M:%S) $*" | tee -a "$pre.log"; }
notice() { say "$*"; echo "::notice::probe $variant: $*"; }
prefs() { echo "$HOME/Library/Developer/CoreSimulator/Devices/$1/data/Library/Preferences"; }

# Both the runtime's own notifyutil and the Mac's are tried: which one answers is not known.
lockstate() {
  local a b
  a="$(limited 30 xcrun simctl spawn "$1" notifyutil -g com.apple.springboard.lockstate 2>&1 | tr '\n' ' ' | cut -c1-160)"
  b="$(limited 30 xcrun simctl spawn "$1" /usr/bin/notifyutil -g com.apple.springboard.lockstate 2>&1 | tr '\n' ' ' | cut -c1-160)"
  echo "notifyutil: [$a] host binary: [$b]"
}

shot() { limited 60 xcrun simctl io "$1" screenshot "$pre-$2.png" > /dev/null 2>&1; }

proof() { # <udid> <label>
  local status=0 t=$SECONDS locked
  (cd "${GITHUB_WORKSPACE:-$PWD}" && IOS_SIMULATOR_UDID="$1" IOS_SIMULATOR_PAGE_LIMIT=240 \
    bash "$here/../../actions/capabilities/ios-simulator/prove_safari_page.sh") >> "$pre-page.log" 2>&1 || status=$?
  locked="$(limited 300 xcrun simctl spawn "$1" log show --last 6m --info --style compact \
    --predicate 'eventMessage CONTAINS "because the device is locked"' 2>/dev/null | grep -c 'device is locked')"
  shot "$1" "after-$2"
  notice "$2: page ended $status after $((SECONDS - t))s; 'device is locked' lines in the last 6 min: $locked; $(lockstate "$1")"
  return "$status"
}

case "$1" in
  before)
    udid="$2" dir="$(prefs "$2")"
    say "variant $variant; before the boot the preference folder holds: $(find "$dir" -type f 2>/dev/null | tr '\n' ' ' | cut -c1-300)"
    mkdir -p "$dir"
    # plutil writes the file itself; `defaults write` hands it to cfprefsd, which left none
    # here.
    file="$dir/com.apple.springboard.plist"
    if [ "$variant" != asis ] && [ ! -f "$file" ]; then plutil -create xml1 "$file"; fi
    case "$variant" in
      ever) plutil -replace SBDontLockEver -bool YES "$file" ;;
      all)
        for key in SBDontLockEver SBDontLockAfterCrash SBDontDimOrLockOnAC SBDisableAutoDim; do
          plutil -replace "$key" -bool YES "$file"
        done
        plutil -replace SBAutoLockTime -integer -1 "$file"
        plutil -replace SBAutoDimTime -integer -1 "$file"
        ;;
    esac
    say "written: $(plutil -p "$dir/com.apple.springboard.plist" 2>&1 | tr '\n' ' ' | cut -c1-300)"
    nohup bash "$here/probe_lock.sh" watch "$udid" > /dev/null 2>&1 < /dev/null &
    ;;
  watch)
    for n in $(seq 1 60); do
      state="$(lockstate "$2")"
      echo "$(date -u +%H:%M:%S) look $n: $state" >> "$pre-watch.log"
      if shot "$2" "look$(printf '%02d' "$n")"; then :; fi
      sleep 10
    done
    ;;
  ladder)
    v="$2" udid="$3"
    say "after the boot the preferences read: $(plutil -p "$(prefs "$udid")/com.apple.springboard.plist" 2>&1 | tr '\n' ' ' | cut -c1-400)"
    shot "$udid" "before-first-page"
    proof "$udid" "first-boot" && exit 0

    say "second boot of the same device"
    limited 600 xcrun simctl shutdown "$udid"
    limited 900 xcrun simctl bootstatus "$udid" -b >> "$pre.log" 2>&1
    shot "$udid" "second-boot"
    proof "$udid" "second-boot" && exit 0

    say "Home key through Simulator.app"
    open -a "$DEVELOPER_DIR/Applications/Simulator.app" --args -CurrentDeviceUDID "$udid" >> "$pre.log" 2>&1
    say "open Simulator.app exit $?"
    sleep 60
    for press in 1 2; do
      limited 60 osascript -e 'tell application "Simulator" to activate' -e 'delay 2' \
        -e 'tell application "System Events" to keystroke "h" using {command down, shift down}' >> "$pre.log" 2>&1
      say "Home key press $press: osascript exit $?"
      sleep 15
      shot "$udid" "home$press"
    done
    proof "$udid" "home-key" && exit 0
    exit 1
    ;;
  record)
    udid="$3"
    limited 900 xcrun simctl spawn "$udid" log show --last 3h --info --style compact \
      --predicate 'process == "SpringBoard" AND (eventMessage CONTAINS[c] "lock" OR eventMessage CONTAINS[c] "idle" OR eventMessage CONTAINS[c] "backlight" OR eventMessage CONTAINS[c] "dim" OR eventMessage CONTAINS[c] "crash")' 2>&1 |
      cut -c1-400 > "$pre-springboard.log"
    say "SpringBoard lines kept: $(wc -l < "$pre-springboard.log")"
    limited 600 xcrun simctl spawn "$udid" log show --last 3h --style compact \
      --predicate 'process == "launchd_sim" AND eventMessage CONTAINS "SpringBoard"' 2>&1 | cut -c1-300 > "$pre-launchd.log"
    say "SpringBoard crash reports: $(find "$HOME/Library/Logs/DiagnosticReports" "$HOME/Library/Developer/CoreSimulator/Devices/$udid/data/Library/Logs/CrashReporter" -name 'SpringBoard*' 2>/dev/null | tr '\n' ' ')"
    ;;
  keys)
    v="$2"
    root="$(xcrun simctl list runtimes -j | jq -r --arg v "$v" '.runtimes[] | select(.version == $v or (.version | startswith($v + "."))) | (.runtimeRoot // (.bundlePath + "/Contents/Resources/RuntimeRoot"))' | head -1)"
    say "iOS $v runtime root: $root"
    for f in System/Library/CoreServices/SpringBoard.app/SpringBoard \
      System/Library/PrivateFrameworks/SpringBoard.framework/SpringBoard \
      System/Library/PrivateFrameworks/SpringBoardFoundation.framework/SpringBoardFoundation; do
      if [ -f "$root/$f" ]; then
        strings - "$root/$f" > "${TMPDIR:-/tmp}/probe-strings"
        grep -E '^_?(SB|sb)[A-Za-z0-9]*(Lock|Dim|Idle)[A-Za-z0-9]*$|^(dontLock|dontDim|autoLock|autoDim)[A-Za-z0-9]*$' "${TMPDIR:-/tmp}/probe-strings" |
          sort -u > "$pre-keys-$v-$(basename "$f").log"
        say "iOS $v $(basename "$f"): $(wc -c < "$root/$f" | tr -d ' ') bytes, $(wc -l < "$pre-keys-$v-$(basename "$f").log" | tr -d ' ') names"
        rm -f "${TMPDIR:-/tmp}/probe-strings"
      else
        say "iOS $v: no file $f"
      fi
    done
    ;;
esac
