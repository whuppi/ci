#!/usr/bin/env bash
# Tests: x86sim_lost_page.sh
# Proves x86sim_lost_page.sh offline: a stub xcrun says whether the log has its texts, a
# launchd log of lines as x86Sim writes them stands in the cache, and a stub stands for
# lost_page.sh. Cases: with the texts there, nothing is written; without them, each page
# process a signal ended while a browser was open becomes a record that the reader of
# lost_page.sh itself names; a network process ended in that time, an exit and an end
# outside it give none; a log that cannot be read leaves lost_page.sh as it is.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT
export TZ=UTC

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }

mkdir -p "$dir/bin" "$dir/results" "$dir/cache/a64prefix-ci-1/private/var/tmp/com.apple.CoreSimulator.SimDevice.UDID-1"
launchd="$dir/cache/a64prefix-ci-1/private/var/tmp/com.apple.CoreSimulator.SimDevice.UDID-1/launchd.log"
cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
if [ -n "${TEXTS:-}" ]; then echo "MobileSafari: WebPageProxy::didCommitLoadForFrame"
else echo "MobileSafari: <compose failure [shared UUID]>"; fi
STUB
# Stands for lost_page.sh: says where it was told to look, and what is there.
cat > "$dir/lost" <<'STUB'
echo "lost $* from ${IOS_SIMULATOR_REPORTS:-no folder}"
if [ -n "${IOS_SIMULATOR_REPORTS:-}" ]; then
  ls "$IOS_SIMULATOR_REPORTS" > "$KEPT/names"
  cp -R "$IOS_SIMULATOR_REPORTS/." "$KEPT/"
fi
exit "${LOST_EXIT:-0}"
STUB
chmod +x "$dir/bin/xcrun"

# The clock of 2027-01-01 04:06:30, and the browser open from there to 04:06:40.
opening=1798776390
printf 'opening %s.000 x\nopened %s.500 x\nclosing %s.000 x\n' "$opening" "$opening" "$((opening + 10))" > "$dir/results/ios-simulator-close-1.txt"
printf 'export IOS_SIMULATOR_EVIDENCE=%q\n' "$dir/results" > "$dir/env.sh"
line() { printf '2027-01-01 %s (pid/4142/com.apple.WebKit.%s.1B24CFA6-8B4C [%s]) <Notice>: exited due to %s, ran for 4514ms\n' "$@"; }

# run <expected exit> [VAR=value...]
run() {
  local want="$1" status=0
  shift
  rm -rf "${dir:?}/kept"
  mkdir -p "$dir/kept"
  env KEPT="$dir/kept" PATH="$dir/bin:$PATH" XCRUN_X86SIM_UDID=UDID-1 X86SIM_CACHE="$dir/cache" X86SIM_AS_ROOT= \
    X86SIM_LOST_PAGE="$dir/lost" INPUTS_ENV_FILE="$dir/env.sh" ${@+"$@"} \
    bash "$here/x86sim_lost_page.sh" report > "$dir/out" 2>&1 || status=$?
  [ "$status" = "$want" ] || { cat "$dir/out" >&2; fail "exit $status, expected $want for $*"; }
}

{
  line 04:06:33.063229 WebContent 4536 SIGKILL
  line 04:06:34.000001 WebContent 4600 "exit(0)"
  line 04:06:45.000001 WebContent 4700 SIGKILL
  line 04:06:20.000001 WebContent 4800 SIGKILL
} > "$launchd"

run 0 TEXTS=1
has "$dir/out" "lost report from no folder"
ok "with the texts there, lost_page.sh runs as it is"

run 0
has "$dir/out" "x86Sim's own record of a signal, not a report of a Mac"
[ "$(cat "$dir/kept/names")" = com.apple.WebKit.WebContent-x86sim-launchd-record-4536.ips ] || fail "the records: $(cat "$dir/kept/names")"
record="$dir/kept/com.apple.WebKit.WebContent-x86sim-launchd-record-4536.ips"
has "$record" "x86Sim's record, not a crash report of a Mac"
has "$record" '"captureTime" : "2027-01-01 04:06:33.063229 +0000"'
has "$record" '"signal" : "SIGKILL"'
ok "a page process a signal ended while the browser was open becomes a record, no other"

# The reader of lost_page.sh itself names the record.
named="$(bash -c '
  source "$1/tool/ci/wait_lib.sh"
  source "$1/actions/capabilities/ios-simulator/lost_page_case.sh"
  at() { perl -MPOSIX=strftime -e "print strftime(\$ARGV[1], localtime \$ARGV[0]), \"\n\"" "$1" "${2:-%Y-%m-%d %H:%M:%S}"; }
  page_report "$3" "$4" <(printf "%s\n" "$2")' _ "$root" "$record" "$opening.000" "$((opening + 10)).000")"
[ "$named" = "process 4536, at 04:06:33, as the crash report ${record##*/} says" ] || fail "lost_page.sh reads: $named"
ok "the reader of lost_page.sh names the record"

line 04:06:35.000001 Networking 4900 SIGKILL >> "$launchd"
run 0
[ -z "$(cat "$dir/kept/names")" ] || fail "a browser whose network process was ended got records: $(cat "$dir/kept/names")"
ok "a network process ended in the browser's time gives no page record"

run 7 LOST_EXIT=7
ok "the status of lost_page.sh is passed on"

rm "$launchd"
run 0
has "$dir/out" "lost report from no folder"
run 0 INPUTS_ENV_FILE=
has "$dir/out" "lost report from no folder"
ok "with no launchd log or no folder of evidence, lost_page.sh runs as it is"
echo "x86sim_lost_page_test: all cases pass"
