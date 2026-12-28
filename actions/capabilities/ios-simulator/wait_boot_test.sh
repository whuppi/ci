#!/usr/bin/env bash
# Tests: wait_boot.sh mac_load.sh
# Proves wait_boot.sh offline, with a stub of xcrun that logs every call. Covers:
#   ready    the device is waited for with simctl bootstatus -b
#   refusal  the status of a bootstatus that fails is the script's own
#   hang     a device that never boots is ended at IOS_SIMULATOR_BOOT_LIMIT: what
#            bootstatus last said stays in the log, the limit is named, and the
#            booted devices and the load of the Mac follow
#   usage    no udid fails before any call
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$1" "$dir/out" > /dev/null || fail "the log lacks '$1': $(cat "$dir/out")"; }

cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in
  "simctl bootstatus "*)
    echo "Waiting on BackBoard"
    [ -z "${HANG:-}" ] || sleep 30
    exit "${BOOT_EXIT:-0}" ;;
  "simctl list devices booted") echo "the booted devices of the stub" ;;
  *) echo "unexpected xcrun call: $*" >&2; exit 1 ;;
esac
STUB
printf '#!/usr/bin/env bash\necho "the load of the stub"\n' > "$dir/bin/uptime"
chmod +x "$dir/bin"/*

# run <expected exit> [VAR=value...]: output in $dir/out, calls in $dir/calls.
run() {
  local want="$1" got=0
  shift
  : > "$dir/calls"
  env PATH="$dir/bin:$PATH" CALLS="$dir/calls" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || fail "exit $got, expected $want: $(cat "$dir/out")"
}

run 0 bash "$here/wait_boot.sh" UDID-1
[ "$(cat "$dir/calls")" = "simctl bootstatus UDID-1 -b" ] || fail "the calls were: $(cat "$dir/calls")"
ok "the device is waited for with bootstatus -b"

run 9 BOOT_EXIT=9 bash "$here/wait_boot.sh" UDID-1
ok "the status of a bootstatus that fails is the script's own"

SECONDS=0
run 124 HANG=1 IOS_SIMULATOR_BOOT_LIMIT=0.5 bash "$here/wait_boot.sh" UDID-1
[ "$SECONDS" -lt 15 ] || fail "a device that never boots was not ended at its limit ($SECONDS s)"
has "Waiting on BackBoard"
has "::error::ios-simulator: 'xcrun simctl bootstatus UDID-1 -b' did not end in 0.5 seconds"
has "the booted devices of the stub"
has "the load of the stub"
ok "a device that never boots is ended at IOS_SIMULATOR_BOOT_LIMIT, with what it waited on, the booted devices and the load"

run 1 bash "$here/wait_boot.sh"
[ ! -s "$dir/calls" ] || fail "xcrun was called with no udid: $(cat "$dir/calls")"
has "wait_boot.sh needs the device's udid"
ok "no udid fails before any call"

echo "wait_boot_test: all cases pass"
