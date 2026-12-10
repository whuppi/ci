#!/usr/bin/env bash
# Proves install_runtime.sh offline. Nothing is downloaded, mounted or
# installed: stubs stand in for xcrun, hdiutil, pkgutil, installer, the
# download script and the command that runs as root, and every call is logged.
# Covers:
#   order      fetch, attach, expand, detach, flatten, install, then the device
#   package    the PackageInfo that reaches the installer has the install location
#   skip       a runtime that is already listed is neither fetched nor mounted
#   refusals   an unknown or empty runtime, before any command runs; an empty
#              model; a failed fetch, before the mount
#   cleanup    a failed expand still detaches; the work folder is gone after
#              every run
#   device     created once and reused; an unknown model lists the runtime's
#              device types and creates nothing
#   limit      a command that never ends is ended when its limit runs out
#   result     the udid and runtime lines of RESULT_FILE
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../../.."
script="$here/install_runtime.sh"
# shellcheck source=/dev/null
source "$root/tool/versions.env"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/tmp"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs -------------------------------------------------------------
# State lives in $STATE (a folder per case): `calls` is the log, `installed`
# exists once the runtime is installed, `device` holds the created device's id.

cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "xcrun $*" >> "$STATE/calls"
case "$*" in
  "simctl list runtimes -j")
    echo '{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-15-5","supportedDeviceTypes":[{"name":"iPhone 13"},{"name":"iPhone 8"}]}]}' ;;
  "simctl list runtimes")
    echo "== Runtimes =="
    echo "iOS 17.5 (17.5 - 21F79) - com.apple.CoreSimulator.SimRuntime.iOS-17-5"
    if [ -e "$STATE/installed" ]; then echo "iOS 15.5 (15.5 - 19F70) - com.apple.CoreSimulator.SimRuntime.iOS-15-5"; fi
    if [ -e "$STATE/unavailable" ]; then echo "iOS 15.5 (15.5 - 19F70) - com.apple.CoreSimulator.SimRuntime.iOS-15-5 (unavailable, broken)"; fi ;;
  "simctl list devices")
    echo "== Devices =="
    echo "-- iOS 17.5 --"
    echo "    ci-15.5 (11111111-2222-3333-4444-555555555555) (Shutdown)"
    if [ -e "$STATE/device" ]; then
      echo "-- iOS 15.5 --"
      echo "    iPhone 8 (99999999-2222-3333-4444-555555555555) (Shutdown)"
      echo "    ci-15.5 ($(cat "$STATE/device")) (Shutdown)"
    fi ;;
  "simctl create ci-15.5 iPhone 13 com.apple.CoreSimulator.SimRuntime.iOS-15-5")
    echo "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE" > "$STATE/device"
    cat "$STATE/device" ;;
  simctl\ create*)
    echo "Invalid device type: $*" >&2
    exit 1 ;;
  *) echo "unexpected xcrun call: $*" >&2; exit 1 ;;
esac
STUB

cat > "$dir/bin/hdiutil" <<'STUB'
#!/usr/bin/env bash
echo "hdiutil $*" >> "$STATE/calls"
case "$1" in
  attach)
    if [ -n "${HANG_ATTACH:-}" ]; then echo "$$" > "$STATE/hung.pid"; exec sleep 30; fi
    prev=""
    for a in "$@"; do [ "$prev" = -mountpoint ] && mkdir -p "$a" && : > "$a/Runtime.pkg"; prev="$a"; done ;;
  detach) ;;
esac
STUB

cat > "$dir/bin/pkgutil" <<'STUB'
#!/usr/bin/env bash
echo "pkgutil $*" >> "$STATE/calls"
case "$1" in
  --expand)
    [ -z "${EXPAND_FAILS:-}" ] || exit 1
    mkdir -p "$3"
    echo '<pkg-info format-version="2" identifier="com.apple.pkg.iPhoneSimulatorSDK15_5">' > "$3/PackageInfo" ;;
  --flatten) cp "$2/PackageInfo" "$3" ;;
esac
STUB

cat > "$dir/bin/installer" <<'STUB'
#!/usr/bin/env bash
echo "installer $*" >> "$STATE/calls"
cp "$2" "$STATE/installed-package"
: > "$STATE/installed"
STUB

cat > "$dir/bin/asroot" <<'STUB'
#!/usr/bin/env bash
echo "root $*" >> "$STATE/calls"
exec "$@"
STUB

cat > "$dir/bin/fetch" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2" >> "$STATE/calls"
[ -z "${FETCH_FAILS:-}" ] || exit 1
echo "disk image" > "$3"
STUB
chmod +x "$dir/bin"/*

# run <state-name> [VAR=value ...]: runs the script in a fresh or kept state
# folder with the stubs first on the path; sets $status and $STATE.
run() {
  STATE="$dir/state-$1"
  shift
  mkdir -p "$STATE"
  : > "$STATE/calls"
  : > "$STATE/result"
  status=0
  env STATE="$STATE" PATH="$dir/bin:$PATH" RESULT_FILE="$STATE/result" \
    IOS_SIMULATOR_AS_ROOT="$dir/bin/asroot" IOS_SIMULATOR_FETCH="$dir/bin/fetch" \
    IOS_SIMULATOR_TMP="$dir/tmp" INPUTS_RUNTIME=15.5 INPUTS_MODEL='iPhone 13' "$@" \
    bash "$script" > "$STATE/out" 2> "$STATE/err" || status=$?
}

nth() { grep -n -F -- "$1" "$STATE/calls" | sed -n 1p | cut -d: -f1 || true; }
count() { grep -c -F -- "$1" "$STATE/calls" || true; }
leftovers() { find "$dir/tmp" -mindepth 1 | wc -l | tr -d ' '; }

# --- a fresh install -------------------------------------------------------

run fresh
[ "$status" = 0 ] || { cat "$STATE/err" >&2; fail "a fresh install exited $status"; }
prev=0
for step in "fetch $IOS_RUNTIME_15_5_URL $IOS_RUNTIME_15_5_SHA256" "hdiutil attach" "pkgutil --expand" "hdiutil detach" "pkgutil --flatten" "root installer -pkg" "xcrun simctl create ci-15.5 iPhone 13"; do
  n="$(nth "$step")"
  [ -n "$n" ] || fail "no call '$step': $(cat "$STATE/calls")"
  [ "$n" -gt "$prev" ] || fail "'$step' ran out of order: $(cat "$STATE/calls")"
  prev="$n"
done
ok "fetch, attach, expand, detach, flatten, install and the device, in that order, with the pinned address and hash"

grep -F -- "-target /" "$STATE/calls" > /dev/null || fail "installer has no -target /"
grep -F 'install-location="/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 15.5.simruntime"' "$STATE/installed-package" > /dev/null \
  || fail "the installed package's PackageInfo has no install location: $(cat "$STATE/installed-package")"
[ "$(grep -c -F '<pkg-info install-location=' "$STATE/installed-package")" = 1 ] || fail "the install location is not on the pkg-info line: $(cat "$STATE/installed-package")"
ok "the PackageInfo that reaches the installer carries the install location"

[ "$(count 'xcrun simctl create')" = 1 ] || fail "the device was not created once"
grep -F "udid=AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE" "$STATE/result" > /dev/null || fail "no udid line: $(cat "$STATE/result")"
grep -F "runtime=15.5" "$STATE/result" > /dev/null || fail "no runtime line: $(cat "$STATE/result")"
[ "$(leftovers)" = 0 ] || fail "the work folder is left behind: $(find "$dir/tmp")"
ok "the result file has the udid and the runtime, and nothing is left in the temp folder"

# --- the same state again: the runtime and the device are reused ----------

before="$(cat "$STATE/device")"
run fresh
[ "$status" = 0 ] || { cat "$STATE/err" >&2; fail "a second run exited $status"; }
[ "$(count 'fetch ')" = 0 ] && [ "$(count 'hdiutil')" = 0 ] && [ "$(count 'installer')" = 0 ] || fail "an installed runtime was fetched or installed again: $(cat "$STATE/calls")"
[ "$(count 'xcrun simctl create')" = 0 ] || fail "the device was created again"
grep -F "udid=$before" "$STATE/result" > /dev/null || fail "the second run named another device: $(cat "$STATE/result")"
ok "an installed runtime skips the fetch and the install, and the device is created once and reused"

# --- a runtime listed as unavailable is not installed ----------------------

mkdir -p "$dir/state-unavailable"
: > "$dir/state-unavailable/unavailable"
run unavailable
[ "$status" = 0 ] || { cat "$STATE/err" >&2; fail "a run with an unavailable runtime exited $status"; }
[ "$(count 'fetch ')" = 1 ] || fail "a runtime marked unavailable was not installed again: $(cat "$STATE/calls")"
ok "a runtime marked unavailable counts as not installed"

# --- refusals ---------------------------------------------------------------

run unknown INPUTS_RUNTIME=16.0
[ "$status" = 1 ] || fail "an unknown runtime exited $status, expected 1"
[ ! -s "$STATE/calls" ] || fail "an unknown runtime ran commands: $(cat "$STATE/calls")"
grep -F "known runtimes: 15.5" "$STATE/err" > /dev/null || fail "no list of known runtimes: $(cat "$STATE/err")"
run empty INPUTS_RUNTIME=
[ "$status" = 1 ] && [ ! -s "$STATE/calls" ] || fail "an empty runtime did not stop before any command"
ok "an unknown or empty runtime is refused with the known values, before any command"

run nomodel INPUTS_MODEL=
[ "$status" = 1 ] && [ ! -s "$STATE/calls" ] || fail "an empty model did not stop before any command"
ok "an empty model is refused before any command"

run fetchfail FETCH_FAILS=1
[ "$status" = 1 ] || fail "a failed fetch exited $status, expected 1"
[ "$(count 'hdiutil')" = 0 ] && [ "$(count 'installer')" = 0 ] || fail "a failed fetch went on: $(cat "$STATE/calls")"
[ "$(leftovers)" = 0 ] || fail "the work folder is left behind after a failed fetch"
ok "a failed fetch stops before the mount and leaves nothing behind"

# --- cleanup ----------------------------------------------------------------

run expandfail EXPAND_FAILS=1
[ "$status" = 1 ] || fail "a failed expand exited $status, expected 1"
a="$(nth 'hdiutil attach')"
d="$(nth 'hdiutil detach')"
[ -n "$a" ] && [ -n "$d" ] && [ "$d" -gt "$a" ] || fail "the mount was not detached after a failed expand: $(cat "$STATE/calls")"
[ "$(count 'installer')" = 0 ] || fail "a failed expand still installed"
[ "$(leftovers)" = 0 ] || fail "the work folder is left behind after a failed expand"
ok "a failed expand still detaches the mount, installs nothing and removes the work folder"

# --- the device model -------------------------------------------------------

run badmodel INPUTS_MODEL='iPhone 16'
[ "$status" = 1 ] || fail "an unknown model exited $status, expected 1"
[ ! -e "$STATE/device" ] || fail "a device was made for an unknown model"
grep -F "iPhone 13" "$STATE/err" > /dev/null && grep -F "iPhone 8" "$STATE/err" > /dev/null || fail "the error does not list the device types: $(cat "$STATE/err")"
ok "a model the runtime does not have lists its device types and creates nothing"

# --- the time limit ---------------------------------------------------------

started=$SECONDS
run hang HANG_ATTACH=1 IOS_SIMULATOR_LIMIT_LONG=1
[ "$status" = 1 ] || fail "a hung mount exited $status, expected 1"
[ $((SECONDS - started)) -lt 20 ] || fail "a hung mount was not ended by its limit"
grep -F "did not end in 1 seconds" "$STATE/err" > /dev/null || fail "no limit message: $(cat "$STATE/err")"
pid="$(cat "$STATE/hung.pid")"
if kill -0 "$pid" 2>/dev/null; then kill -9 "$pid" 2>/dev/null || true; fail "the hung command is still running"; fi
ok "a command that never ends is ended when its limit runs out"

echo "install_runtime_test: all cases pass"
