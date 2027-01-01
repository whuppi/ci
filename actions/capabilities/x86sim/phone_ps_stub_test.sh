#!/usr/bin/env bash
# Tests: phone_ps_stub.sh
# Proves phone_ps_stub.sh offline: a stub x86sim answers with two processes. Cases:
# each of the two forms gives a line a process, with the Linux pid, the age in the form of
# `ps` and the program's path under /CoreSimulator, as the filters of the scripts that
# call it expect; another call is refused; an x86Sim that does not answer fails.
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
[ -z "${MUTE:-}" ] || exit 1
echo '{"processes":[{"host_pid":101,"pid":7,"uptime_ms":65400,"path":"/Applications/MobileSafari.app/MobileSafari"},{"host_pid":202,"pid":9,"uptime_ms":3725000,"path":"/System/Library/Frameworks/WebKit.framework/XPCServices/com.apple.WebKit.WebContent.xpc/com.apple.WebKit.WebContent"}]}'
STUB
chmod +x "$dir/x86sim"

# run <expected exit> <args...>
run() {
  local want="$1" status=0
  shift
  : > "$dir/calls"
  env CALLS="$dir/calls" XCRUN_X86SIM_BIN="$dir/x86sim" XCRUN_X86SIM_PHONE=ci-1 \
    bash "$here/phone_ps_stub.sh" "$@" > "$dir/out" 2> "$dir/err" || status=$?
  [ "$status" = "$want" ] || { cat "$dir/err" >&2; fail "exit $status, expected $want for $*"; }
}

run 0 -Ao pid,args
grep -Fx -- "--phone ci-1 ps --json" "$dir/calls" > /dev/null || fail "x86sim was not asked for the phone's processes"
[ "$(sed -n 1p "$dir/out")" = "101 /CoreSimulator/Applications/MobileSafari.app/MobileSafari" ] || fail "the line: $(sed -n 1p "$dir/out")"
# The filter of check_lost_page.sh.
[ "$(awk -v p=com.apple.WebKit.WebContent '/CoreSimulator/ && index($0, p) { print $1 }' "$dir/out")" = 202 ] || fail "the lost-page filter: $(cat "$dir/out")"
ok "pid and path, as the lost-page check reads them"

run 0 -Ao pid,etime,args
# The filter of phone_browser.sh.
got="$(awk '/CoreSimulator/ && /MobileSafari|com[.]apple[.]WebKit/ { pid = $1; age = $2; sub(/ -.*/, ""); n = split($0, part, "/"); print pid, age, part[n] }' "$dir/out")"
[ "$got" = "101 01:05 MobileSafari
202 01:02:05 com.apple.WebKit.WebContent" ] || fail "the evidence filter: $got"
ok "pid, age and program, as the evidence of a browser reads them"

run 64 -ef
grep -F "no such call here" "$dir/err" > /dev/null || fail "the refusal does not name itself"
[ ! -s "$dir/calls" ] || fail "x86sim was asked for a refused call"
run 64 -Ao pid,comm
status=0
env CALLS="$dir/calls" MUTE=1 XCRUN_X86SIM_BIN="$dir/x86sim" XCRUN_X86SIM_PHONE=ci-1 bash "$here/phone_ps_stub.sh" -Ao pid,args > /dev/null 2>&1 || status=$?
[ "$status" != 0 ] || fail "an x86Sim that does not answer passed"
ok "another call is refused and a silent x86Sim fails"
echo "phone_ps_stub_test: all cases pass"
