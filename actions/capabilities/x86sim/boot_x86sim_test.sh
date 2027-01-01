#!/usr/bin/env bash
# Tests: boot_x86sim.sh
# Proves boot_x86sim.sh offline: a stub x86sim records each call, and a stub stands for the
# page proof. Cases: a runtime goes the whole way, in order, and the row gets the xcrun
# program, the IOS_SIMULATOR_* values and the results; a first boot that does not reach the
# home screen is tried once more; each step that fails, and a boot that hangs, fails with
# its own line and leaves the row no values.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" > /dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

cat > "$dir/x86sim" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
[ "${FAILS:-no call}" = "$*" ] && exit 1
[ "${HANGS:-no call}" = "$*" ] && sleep 20
case "$*" in
  "runtime list all --json")
    echo '{"runtimes":[{"platform":"ios","version":"27.2","build":"24B8117","beta":false,"alt_of":""},{"platform":"ios","version":"27.2","build":"24BETA","beta":true,"alt_of":""},{"platform":"ios","version":"26.5","build":"23F77","beta":false,"alt_of":""}]}' ;;
  "--phone row-phone wait home "*)
    [ -z "${BOOT_HANGS:-}" ] || sleep 20
    tries=$(cat "$CALLS.tries" 2>/dev/null || echo 0)
    echo $((tries + 1)) > "$CALLS.tries"
    [ "$tries" -ge "${FIRST_BOOTS_FAIL:-0}" ] || exit 1
    [ "$tries" -lt "${BOOTS_FAIL_FROM:-99}" ] || exit 1
    ;;
  "tool xcrun simctl list devices -j")
    echo "{\"devices\":{\"r\":[{\"udid\":\"U-1\",\"name\":\"${LISTED:-row-phone}\",\"state\":\"Booted\"}]}}" ;;
esac
STUB
cat > "$dir/prove" <<'STUB'
#!/usr/bin/env bash
echo "prove $IOS_SIMULATOR_UDID $(command -v xcrun)" >> "$CALLS"
[ -z "${PROVE_FAILS:-}" ] || exit 1
STUB
chmod +x "$dir/x86sim" "$dir/prove"

# run <expected exit> [VAR=value...]
run() {
  local want="$1" status=0
  shift
  : > "$dir/calls"
  rm -f "$dir/calls.tries"
  rm -rf "${dir:?}/tmp"
  mkdir -p "$dir/tmp/x86sim/bin" "$dir/tmp/runner"
  cp "$dir/x86sim" "$dir/tmp/x86sim/bin/x86sim"
  : > "$dir/result"
  echo "3.50 2.25 1.00 2/300 4000" > "$dir/loadavg"
  env CALLS="$dir/calls" X86SIM_TMP="$dir/tmp" RUNNER_TEMP="$dir/tmp/runner" X86SIM_PROVE="$dir/prove" X86SIM_LOADAVG="$dir/loadavg" \
    RESULT_FILE="$dir/result" GITHUB_WORKSPACE="$dir/workspace" INPUTS_MODEL="iPhone 17e" INPUTS_RUNTIME=27.2 \
    ${@+"$@"} bash "$here/boot_x86sim.sh" > "$dir/out" 2>&1 || status=$?
  [ "$status" = "$want" ] || { cat "$dir/out" >&2; fail "exit $status, expected $want for $*"; }
}
env_file() { printf '%s\n' "$dir/tmp/runner/run-env.sh"; }

run 0
expected="runtime list all --json
runtime fetch 24B8117
device create --model iPhone 17e --os 24B8117 row-phone
aot --device row-phone update
fidelity row-phone fast
start row-phone --wait 120
--phone row-phone wait home 900
stop row-phone
start row-phone --wait 120
--phone row-phone wait home 900
tool xcrun simctl list devices -j"
got="$(grep -v '^prove ' "$dir/calls")"
[ "$got" = "$expected" ] || { printf '%s\n' "$got" >&2; fail "the calls are not the expected ones, in order"; }
[ "$(tail -n 1 "$dir/calls")" = "prove U-1 $dir/tmp/x86sim/stub/xcrun" ] || fail "Safari was not proved after the second start"
has "$dir/out" "x86sim: the first boot took "
has "$dir/out" "x86sim: the second boot took "
has "$dir/out" "x86sim: the host's load before the Safari proof: 3.50 2.25 1.00 on "
grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}$' "$dir/tmp/x86sim/second-boot" || fail "the time of the second boot is not kept"
has "$dir/calls" "prove U-1 $dir/tmp/x86sim/stub/xcrun"
has "$dir/out" "x86sim: iOS 27.2 by x86Sim"
has "$dir/out" "on Linux, not Apple's simulator on a Mac"
has "$dir/result" "udid=U-1"
has "$dir/result" "ios=27.2"
has "$dir/result" "build=24B8117"
ok "a runtime goes the whole way, in order, and the results name it"

values="$(bash -c '. "$1"; printf "%s|" "$IOS_SIMULATOR_UDID" "$IOS_SIMULATOR_RUNTIME" "$IOS_SIMULATOR_VERSION" "$IOS_SIMULATOR_BUILD" "$IOS_SIMULATOR_DEVELOPER_DIR" "$IOS_SIMULATOR_EVIDENCE"; command -v xcrun' _ "$(env_file)")"
[ "$values" = "U-1|27.2|27.2|24B8117||$dir/workspace/test-results|$dir/tmp/x86sim/stub/xcrun" ] || fail "the row's values: $values"
has "$dir/tmp/x86sim/stub/xcrun" "XCRUN_X86SIM_PHONE=row-phone XCRUN_X86SIM_UDID=U-1"
: > "$dir/calls"
env CALLS="$dir/calls" "$dir/tmp/x86sim/stub/xcrun" simctl terminate U-1 com.apple.mobilesafari
has "$dir/calls" "--phone row-phone terminate com.apple.mobilesafari"
ok "the row gets the values of the ios-simulator capability and an xcrun that reaches the phone"

tools="$dir/tmp/x86sim/tools"
values="$(bash -c '. "$1"; printf "%s|" "$IOS_SIMULATOR_PLISTBUDDY" "$PHONE_PS" "$LOST_PAGE_PS" "$LOST_PAGE_SIGNAL" "$LOST_PAGE_REPORT"' _ "$(env_file)")"
[ "$values" = "$tools/plistbuddy|$tools/phone-ps|$tools/phone-ps|KILL|$tools/lost-page|" ] || fail "the values for the checks: $values"
has "$tools/lost-page" "x86sim_lost_page.sh"
printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>K</key><string>v1</string></dict></plist>' > "$dir/list.plist"
[ "$("$tools/plistbuddy" -c "Print :K" "$dir/list.plist")" = v1 ] || fail "the plist reader of the row does not read"
: > "$dir/calls"
env CALLS="$dir/calls" "$tools/phone-ps" -Ao pid,args > /dev/null 2>&1 || true
has "$dir/calls" "--phone row-phone ps --json"
[ ! -e "$dir/tmp/x86sim/stub/ps" ] || fail "a ps on the row's PATH would take the runner's place"
ok "the checks get a plist reader, the phone's process list and the signal"

run 0 INPUTS_RUNTIME= INPUTS_MODEL="iPhone 16"
has "$dir/calls" "runtime fetch 24B8117"
has "$(env_file)" "IOS_SIMULATOR_RUNTIME=newest"
run 0 INPUTS_RUNTIME=26.5
has "$dir/calls" "runtime fetch 23F77"
ok "no runtime is the newest proven one, and a version is looked up in the catalogue"

run 0 FIRST_BOOTS_FAIL=1
has "$dir/out" "::warning::x86sim: the first boot did not reach the home screen"
[ "$(grep -c '^start row-phone' "$dir/calls")" = 3 ] || fail "a hung first boot was not tried again before the second"
run 1 FIRST_BOOTS_FAIL=9
has "$dir/out" "::error::x86sim: iOS 27.2 did not reach its home screen on the first boot in 900 seconds, twice"
run 1 BOOTS_FAIL_FROM=1
has "$dir/out" "did not reach its home screen on the second boot in 900 seconds, twice"
hasnt "$dir/calls" "list devices"
run 1 FAILS="stop row-phone"
has "$dir/out" "stopping the device after its first boot failed"
[ "$(grep -c '^start row-phone' "$dir/calls")" = 1 ] || fail "a device that did not stop was started again"
run 1 BOOT_HANGS=1 X86SIM_BOOT_LIMIT=1
has "$dir/out" "did not end in 1 seconds"
hasnt "$dir/calls" "list devices"
ok "a first boot is tried once more, and a boot that fails or hangs twice fails the row"

run 1 INPUTS_RUNTIME=26.2
has "$dir/out" "crashes at boot on x86Sim"
[ ! -s "$dir/calls" ] || fail "x86sim was called for a refused runtime"
run 1 INPUTS_MODEL=
has "$dir/out" "needs a device model"
run 1 INPUTS_RUNTIME=27.9
has "$dir/out" "x86Sim's catalogue has no iOS 27.9; its iOS versions: 26.5, 27.2"
hasnt "$dir/calls" "runtime fetch"
ok "a refused runtime, a missing model and a version the catalogue lacks fail before a download"

run 1 FAILS="runtime fetch 24B8117"
has "$dir/out" "::error::x86sim: iOS 27.2 (24B8117) could not be fetched"
hasnt "$dir/calls" "device create"
run 1 FAILS="aot --device row-phone update"
has "$dir/out" "the translation of iOS 27.2 failed"
run 1 FAILS="device create --model iPhone 17e --os 24B8117 row-phone"
has "$dir/out" "creating the iPhone 17e on iOS 27.2 failed"
run 1 FAILS="fidelity row-phone fast"
has "$dir/out" "setting the fidelity failed"
run 1 FAILS="tool xcrun simctl list devices -j"
has "$dir/out" "x86Sim did not list its devices"
run 1 LISTED=another
has "$dir/out" "the list of devices has no row-phone"
[ ! -e "$(env_file)" ] || fail "a row with no phone got values"
ok "each step that fails says which, and the row gets no values"

# hung <limit set to 1> <call of x86sim that never ends> <line of the failure>
hung() {
  run 1 "$1" HANGS="$2"
  has "$dir/out" "did not end in 1 seconds"
  has "$dir/out" "$3"
}
hung X86SIM_COMMAND_LIMIT=1 "runtime list all --json" "catalogue of runtimes could not be read"
hung X86SIM_FETCH_LIMIT=1 "runtime fetch 24B8117" "could not be fetched"
hung X86SIM_TRANSLATE_LIMIT=1 "aot --device row-phone update" "the translation of iOS 27.2 failed"
ok "each step that hangs is ended at its own limit"

run 1 PROVE_FAILS=1
has "$dir/out" "::error::x86sim: Safari on iOS 27.2 did not load a page"
hasnt "$dir/out" "x86sim: iOS 27.2 by x86Sim"
ok "a phone whose Safari loads no page fails the row"

rm -rf "${dir:?}/tmp"
mkdir -p "$dir/tmp"
status=0
env X86SIM_TMP="$dir/tmp" INPUTS_MODEL=x bash "$here/boot_x86sim.sh" > "$dir/out" 2>&1 || status=$?
[ "$status" = 1 ] || fail "a boot with nothing installed exited $status"
has "$dir/out" "install_x86sim.sh did not run"
ok "a boot with nothing installed is refused"
echo "boot_x86sim_test: all cases pass"
