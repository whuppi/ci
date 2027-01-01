#!/usr/bin/env bash
# Tests: xcrun_stub.sh
# Proves xcrun_stub.sh offline: a stub x86sim records each call. Cases: every call our
# scripts make reaches x86Sim as its own command, on the row's phone, whether the phone is
# named by id, name or `booted`; the list of booted devices is cut to the booted ones; any
# other call, another device or a missing setting is refused.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

cat > "$dir/x86sim" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in
  *"list devices"*) echo '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2":[{"udid":"U-1","name":"ci-1","state":"Booted"},{"udid":"U-2","name":"other","state":"Shutdown"}]}}' ;;
esac
STUB
chmod +x "$dir/x86sim"

# run <expected exit> <words of xcrun...>
run() {
  local want="$1" status=0
  shift
  : > "$dir/calls"
  env CALLS="$dir/calls" XCRUN_X86SIM_BIN="$dir/x86sim" XCRUN_X86SIM_PHONE=ci-1 XCRUN_X86SIM_UDID=U-1 \
    bash "$here/xcrun_stub.sh" "$@" > "$dir/out" 2> "$dir/err" || status=$?
  [ "$status" = "$want" ] || { cat "$dir/err" >&2; fail "exit $status, expected $want for $*"; }
}
said() { grep -Fx -- "$1" "$dir/calls" > /dev/null || fail "x86sim was not called with '$1': $(cat "$dir/calls")"; }

run 0 simctl openurl U-1 "http://localhost:1/a?b=1&c=2"
said "--phone ci-1 openurl http://localhost:1/a?b=1&c=2"
run 0 simctl terminate booted com.apple.mobilesafari
said "--phone ci-1 terminate com.apple.mobilesafari"
run 0 simctl io ci-1 screenshot shot.png
said "--phone ci-1 screenshot shot.png"
run 0 simctl spawn U-1 log show --last 2m
said "--phone ci-1 spawn log show --last 2m"
run 0 simctl getenv U-1 SIMULATOR_RUNTIME_BUILD_VERSION
said "getenv ci-1 SIMULATOR_RUNTIME_BUILD_VERSION"
run 0 simctl get_app_container U-1 com.apple.mobilesafari
said "--phone ci-1 get_app_container com.apple.mobilesafari"
run 0 simctl bootstatus U-1 -b
said "--phone ci-1 wait home 600"
ok "each call our scripts make becomes x86Sim's own, on the row's phone"

run 0 simctl list devices booted -j
said "tool xcrun simctl list devices -j"
[ "$(jq -r '[.devices[][] | .udid] | join(",")' "$dir/out")" = U-1 ] || fail "the booted list holds more than the booted: $(cat "$dir/out")"
run 0 simctl list devices -j
[ "$(jq -r '[.devices[][] | .udid] | join(",")' "$dir/out")" = U-1,U-2 ] || fail "the whole list was cut: $(cat "$dir/out")"
run 0 simctl list runtimes
said "tool xcrun simctl list runtimes"
ok "the lists come from x86Sim, cut to the booted devices when asked"

run 64 simctl shutdown U-1
grep -F "no such call here: simctl shutdown U-1" "$dir/err" > /dev/null || fail "the refusal does not name the call"
run 64 xcodebuild -version
run 64 simctl
run 64 simctl io U-1 recordVideo out.mp4
run 64 simctl list devicetypes
run 64 simctl list devices --verbose
run 64 simctl openurl U-1
run 1 simctl openurl U-9 http://localhost/
grep -F "no such device: U-9" "$dir/err" > /dev/null || fail "the other device was not named"
[ ! -s "$dir/calls" ] || fail "x86sim was called for a device that is not the row's"
ok "any other call or device is refused, and x86Sim is not asked"

status=0
env XCRUN_X86SIM_BIN="$dir/x86sim" bash "$here/xcrun_stub.sh" simctl list devices > /dev/null 2>&1 || status=$?
[ "$status" != 0 ] || fail "a missing phone was accepted"
ok "a missing setting is refused"
echo "xcrun_stub_test: all cases pass"
