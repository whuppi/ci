#!/usr/bin/env bash
# Proves lost_page.sh offline: xcrun and log are stubs, and Safari's lines are real ones,
# recorded on iOS 27.2 with one page lost in each way (fixtures/lost-page). Covers:
#   case    each recorded loss gets its name, with the process and the reason; a page
#           that lived on is "not decided"; an empty log is "opened, never loaded", and so is a
#           load that failed, which Safari covers with a page of its own; a browser
#           that never opened, and a Safari that is gone
#   many    of two browsers the lost one is named, and each has its line
#   parts   a page process that ended brings the lines on its pid, and a new crash
#           report is printed whole; an old one is not
#   limits  a log that never answers is ended and said, and the exit is 0; a job with
#           no time left is said; the file that save wrote is what report prints
#   cost    the seconds each closed browser's evidence took
#   none    a row with no simulator, and one that opened no page
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"
# The recorded lines carry a local time; the clocks below are made from it as UTC.
export TZ=UTC

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$1" "$dir/out" > /dev/null || fail "the output lacks '$1': $(cut -c1-300 "$dir/out")"; }
hasnt() { if grep -F -- "$1" "$dir/out" > /dev/null; then fail "the output has '$1': $(cut -c1-300 "$dir/out")"; fi; }
first() { [ "$(sed -n 1p "$dir/out")" = "$1" ] || fail "the first line is '$(sed -n 1p "$dir/out")', expected '$1'"; }

cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in
  "simctl spawn UDID-1 log show "*MobileSafari*) [ -z "${LOG_HANG:-}" ] || sleep 30; cat $SAFARI ;;
  "simctl spawn UDID-1 log show "*) echo "runningboardd: what the phone says" ;;
  "simctl io UDID-1 screenshot "*) echo picture > "$5" ;;
  "simctl list devices booted") echo "the booted devices of the stub" ;;
  *) echo "unexpected xcrun call: $*" >&2; exit 1 ;;
esac
STUB
printf '#!/usr/bin/env bash\necho "log $*" >> "$CALLS"\necho "kernel: what this Mac says"\n' > "$dir/bin/log"
chmod +x "$dir/bin/xcrun" "$dir/bin/log"

# clock <HH:MM:SS>: that time of the recordings' day, as the scripts' clock.
clock() { perl -MTime::Local=timegm -e '($h, $m, $s) = split /:/, $ARGV[0]; printf "%d.500\n", timegm($s, $m, $h, 28, 11, 2026)' "$1"; }

# browser <number> <opening> <opened or -> <closing or -> [<processes>]: what
# tool/phone_browser.sh leaves of one browser.
browser() {
  local file="$ev/ios-simulator-close-$1.txt"
  mkdir -p "$ev"
  echo "opening $(clock "$2") x" > "$file"
  [ "$3" = - ] || echo "opened $(clock "$3") x" >> "$file"
  [ "$4" = - ] || printf 'closing %s x\n%s\n13:44  up 1 day, load averages: 9.00 9.00 9.00\ntook 1.5 seconds\n' "$(clock "$4")" "${5:-101 00:20 MobileSafari}" >> "$file"
}

ev="$dir/ws/test-results"
now() { perl -MTime::HiRes=time -e 'printf "%.3f\n", time - shift' "${1:-0}"; }
env_file() {  # seconds since setup began
  printf 'export IOS_SIMULATOR_UDID=UDID-1\nexport IOS_SIMULATOR_EVIDENCE=%q\nexport SETUP_START_CLOCK=%s\n' "$ev" "$(now "$1")" > "$dir/run-env.sh"
}
fresh() { rm -rf "${dir:?}/ws" "${dir:?}/reports"; mkdir -p "$dir/reports"; env_file 60; : > "$dir/calls"; }

# lost <recordings> [VAR=value...] -- <arguments>: lost_page.sh always exits 0.
lost() {
  local logs="" name got=0 vars=()
  for name in $1; do logs="$logs $here/fixtures/lost-page/$name.txt"; done
  shift
  while [ "$1" != -- ]; do vars+=("$1"); shift; done
  shift
  env PATH="$dir/bin:$PATH" CALLS="$dir/calls" SAFARI="${logs:-/dev/null}" INPUTS_ENV_FILE="$dir/run-env.sh" ROW_TIMEOUT=30 \
    IOS_SIMULATOR_REPORTS="$dir/reports" ${vars[@]+"${vars[@]}"} bash "$here/lost_page.sh" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = 0 ] || fail "exit $got, expected 0: $(cut -c1-300 "$dir/out")"
}

fresh; browser 1 13:44:00 13:44:01 13:44:20
lost page -- report
first "ios-simulator: browser 1 (opened 13:44:00, closed 13:44:20): page process gone, reason Crash, process 93275, at 13:44:12"
has "runningboardd: what the phone says"
has "kernel: what this Mac says"
grep -F 'eventMessage CONTAINS "93275"' "$dir/calls" > /dev/null || fail "the logs were not asked for the page's process: $(cat "$dir/calls")"
has "0 new crash reports"
ok "a page whose process ended is named, with the reason, and not the reload that Safari does after it"

fresh; browser 1 13:44:25 13:44:26 13:44:46
lost network -- report
first "ios-simulator: browser 1 (opened 13:44:25, closed 13:44:46): network process gone, at 13:44:36"
fresh; browser 1 13:45:37 13:45:38 13:45:56
lost reload -- report
first "ios-simulator: browser 1 (opened 13:45:37, closed 13:45:56): page reloaded or left, at 13:45:49"
fresh; browser 1 13:45:59 13:46:01 13:46:17
lost away -- report
first "ios-simulator: browser 1 (opened 13:45:59, closed 13:46:17): page reloaded or left, at 13:46:11"
fresh; browser 1 13:44:49 13:44:51 13:45:10 "104 00:20 com.apple.WebKit.GPU"
lost safari -- report
first "ios-simulator: browser 1 (opened 13:44:49, closed 13:45:10): Safari gone"
ok "a network process that ended, a page that was reloaded, one that was left, and a Safari that is gone get their names"

fresh; browser 1 13:43:36 13:43:38 13:43:56
lost lived -- report
first "ios-simulator: not decided: Safari and the page of each of the 1 browsers lived on until the close"
fresh; browser 1 13:43:36 13:43:38 13:43:56
lost "" -- report
first "ios-simulator: browser 1 (opened 13:43:36, closed 13:43:56): opened, never loaded"
fresh; browser 1 13:43:36 - 13:43:56
echo "exit 124: no answer in 60 seconds" > "$ev/ios-simulator-open.log"
lost "" -- report
first "ios-simulator: browser 1 (opened 13:43:36, closed 13:43:56): never opened"
has "no answer in 60 seconds"
fresh; browser 1 14:04:45 14:04:45 23:59:59
lost refused -- report
first "ios-simulator: browser 1 (opened 14:04:45, closed 23:59:59): opened, never loaded: the load failed, at 14:04:45"
ok "a page that lived on is not decided, an empty log is a page that never loaded, and a phone that never opened it says why"

fresh; browser 1 13:44:00 13:44:01 13:44:20; browser 2 13:45:37 13:45:38 13:45:44
lost "page reload" -- report
first "ios-simulator: browser 1 (opened 13:44:00, closed 13:44:20): page process gone, reason Crash, process 93275, at 13:44:12"
has "browser 2 (opened 13:45:37, closed 13:45:44): not decided"
has "browser 2, just before it was closed"
fresh; browser 1 13:43:36 13:43:38 13:43:56; browser 10 13:44:25 13:44:26 13:44:46
lost "lived network" -- report
first "ios-simulator: browser 10 (opened 13:44:25, closed 13:44:46): network process gone, at 13:44:36"
ok "of two browsers the lost one is named, first or last, and each has its line"

fresh; browser 1 13:44:00 13:44:01 13:44:20
echo "the report of the page process, whole" > "$dir/reports/com.apple.WebKit.WebContent-2026-12-28-134412.ips"
echo "the report of an earlier day" > "$dir/reports/com.apple.WebKit.WebContent-2026-12-27.ips"
touch -t 202612281344.13 "$dir/reports/com.apple.WebKit.WebContent-2026-12-28-134412.ips"
touch -t 202612270000.00 "$dir/reports/com.apple.WebKit.WebContent-2026-12-27.ips"
lost page -- report
has "1 new crash reports"
has "the report of the page process, whole"
hasnt "an earlier day"
hasnt "writes no more"
for n in $(seq 24); do touch -t 202612270000.00 "$dir/reports/com.apple.WebKit.WebContent-old-$n.ips"; done
rm "$ev/ios-simulator-lost.txt"
lost page -- report
has "holds 25 of the page process, and macOS writes no more"
ok "a new crash report is printed whole, an old one is not, and a full folder is said"

fresh; browser 1 13:44:00 13:44:01 13:44:20
SECONDS=0
lost page LOG_HANG=1 IOS_SIMULATOR_LOG_LIMIT=0.5 -- report
[ "$SECONDS" -lt 15 ] || fail "a log that never answers was not ended ($SECONDS s)"
has "(no answer in 0.5 seconds)"
has "browser 1 (opened 13:44:00, closed 13:44:20): not decided: Safari's log could not be read"
fresh; browser 1 13:44:00 13:44:01 13:44:20
SECONDS=0
lost page LOG_HANG=1 IOS_SIMULATOR_LOST_LIMIT=1 -- report
[ "$SECONDS" -lt 15 ] || fail "the evidence was not ended at IOS_SIMULATOR_LOST_LIMIT ($SECONDS s)"
ok "a log that never answers is ended at its limit, or at the limit of the whole, and said; the exit stays 0"

fresh; browser 1 13:44:00 13:44:01 13:44:20; env_file 1700
lost page -- report
has "the job has no time left"
[ ! -s "$dir/calls" ] || fail "a job with no time left was asked for its logs: $(cat "$dir/calls")"
lost page ROW_JOB_TIMEOUT=34 -- report
has "page process gone"
lost page ROW_JOB_TIMEOUT=34 IOS_SIMULATOR_KEPT_LIMIT=600 -- report
has "page process gone"
ok "the last IOS_SIMULATOR_KEPT_LIMIT seconds of the job are left alone, counted from the job's own limit, and a file that is there is printed all the same"

fresh; browser 1 13:44:00 13:44:01 13:44:20
printf 'export IOS_SIMULATOR_UDID=UDID-1\nexport IOS_SIMULATOR_EVIDENCE=%q\n' "$ev" > "$dir/run-env.sh"
lost page -- report
has "page process gone"
ok "an env file with no start clock gives the evidence its whole time"

# The row's limit: the browser was never closed.
fresh; browser 1 13:44:25 13:44:26 -
lost network -- save 20
[ "$(cat "$dir/out")" = "ios-simulator: browser 1 (opened 13:44:25, never closed): network process gone, at 13:44:36" ] || fail "save printed: $(cat "$dir/out")"
[ -s "$ev/ios-simulator-limit.png" ] || fail "save kept no screen"
: > "$dir/calls"
lost page -- report
first "ios-simulator: browser 1 (opened 13:44:25, never closed): network process gone, at 13:44:36"
has "the booted devices of the stub"
[ ! -s "$dir/calls" ] || fail "report asked again for what save had kept: $(cat "$dir/calls")"
ok "save keeps the evidence at the row's limit with the phone's screen, and report prints that"

fresh; browser 1 13:44:00 13:44:01 13:44:20; browser 2 13:44:25 13:44:26 13:44:46
lost page -- cost
[ "$(cat "$dir/out")" = "ios-simulator: the evidence of 2 closed browsers took 1.5, 1.5 seconds" ] || fail "cost printed: $(cat "$dir/out")"
[ ! -s "$dir/calls" ] || fail "cost asked the phone: $(cat "$dir/calls")"
fresh
lost page -- cost
[ ! -s "$dir/out" ] || fail "a row that closed no browser has a cost: $(cat "$dir/out")"
lost page -- report
first "ios-simulator: the row opened no page in the simulator's browser, so none was lost"
rm "$dir/run-env.sh"
lost page -- report
has "the row has no booted simulator"
ok "the seconds of each closed browser are printed; a row that opened no page, and one with no simulator, say so"

: > "$dir/result"
env RESULT_FILE="$dir/result" GITHUB_WORKSPACE="$dir/ws" RUNNER_TEMP="$dir" bash "$here/lost_page.sh" arm
[ "$(cat "$dir/result")" = "evidence=$ev" ] || fail "arm wrote: $(cat "$dir/result")"
[ "$(cat "$dir/run-env.sh")" = "export IOS_SIMULATOR_EVIDENCE=$ev" ] || fail "the row does not get the folder: $(cat "$dir/run-env.sh")"
got=0
bash "$here/lost_page.sh" > /dev/null 2>&1 || got=$?
[ "$got" = 2 ] || fail "no mode: exit $got, expected 2"
ok "arm hands the folder to the row's target, and no mode is a usage error"

echo "lost_page_test: all cases pass"
