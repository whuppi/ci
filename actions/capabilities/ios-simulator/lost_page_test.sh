#!/usr/bin/env bash
# Tests: lost_page.sh lost_page_case.sh
# Proves lost_page.sh offline: xcrun and log are stubs, and Safari's lines are real ones,
# recorded on iOS 27.2 with one page lost in each way (fixtures/lost-page). Covers:
#   case    each recorded loss gets its name, with the process and the reason; a page
#           that lived on is "not decided"; so is an empty log, which says nothing of the page, and one
#           whose texts are missing, unless a crash report of that time says it; a page
#           with no load is "opened, never loaded", and so is a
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
first() {
  [ "$(sed -n 1p "$dir/out")" != "$1" ] || return 0  # passes: the line asked for
  # The whole answer and what the stubs were asked for, which say why.
  { cut -c1-300 "$dir/out"; echo "--- the calls"; cut -c1-300 "$dir/calls"; } >&2
  fail "the first line is '$(sed -n 1p "$dir/out")', expected '$1'"
}

cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in
  "simctl spawn UDID-1 log show "*com.apple.WebKit*)
    [ -z "${LOG_HANG:-}" ] || sleep 30
    echo "Timestamp               Ty Process[PID:TID]"
    # LATE: the lines reach the log only for that reading.
    if [ -n "${LATE:-}" ] && [ "$(grep -c com.apple.WebKit "$CALLS")" -lt "$LATE" ]; then exit 0; fi
    cat $SAFARI ;;
  "simctl spawn UDID-1 log show "*MobileSafari*) if [ -n "${ANY:-}" ]; then cat "$ANY"; exit 0; fi; printf 'a line of Safari of another kind\n%.0s' $(seq 30) ;;
  "simctl spawn UDID-1 log show "*) echo "runningboardd: what the phone says" ;;
  "simctl io UDID-1 screenshot "*) echo picture > "$5" ;;
  "simctl list devices booted") echo "the booted devices of the stub" ;;
  *) echo "unexpected xcrun call: $*" >&2; exit 1 ;;
esac
STUB
printf '#!/usr/bin/env bash\necho "log $*" >> "$CALLS"\necho "kernel: what this Mac says"\n' > "$dir/bin/log"
chmod +x "$dir/bin/xcrun" "$dir/bin/log"

# clock <HH:MM:SS>: that time of the recordings' day, as the scripts' clock. The lines
# with no texts are of another day, before noon.
clock() { perl -MTime::Local=timegm -e '($h, $m, $s) = split /:/, $ARGV[0]; printf "%d.500\n", timegm($s, $m, $h, $h < 12 ? 30 : 28, 11, 2026)' "$1"; }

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
    IOS_SIMULATOR_LATE_LIMIT=1 IOS_SIMULATOR_LATE_PAUSE=0.1 IOS_SIMULATOR_REPORTS="$dir/reports" ${vars[@]+"${vars[@]}"} bash "$here/lost_page.sh" "$@" > "$dir/out" 2>&1 || got=$?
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

# Safari of iOS 15 does not say which frame is the main one. Recorded on a hosted Mac.
fresh; browser 1 16:32:31 16:32:33 16:32:43
lost page-ios15 -- report
first "ios-simulator: browser 1 (opened 16:32:31, closed 16:32:43): page process gone, reason Crash, process 33561, at 16:32:37"
sed 's/33561\(.*frameID=\)3/33561\14/' "$here/fixtures/lost-page/page-ios15.txt" | grep "LoadForFrame: frameID=4" > "$dir/subframe.txt"
[ -s "$dir/subframe.txt" ] || fail "no line of a second frame was made"
fresh; browser 1 16:32:31 16:32:33 16:32:43
{ sed -n 1,5p "$here/fixtures/lost-page/page-ios15.txt"; cat "$dir/subframe.txt"; } > "$dir/frames.txt"
lost "" SAFARI="$dir/frames.txt" -- report
first "ios-simulator: not decided: Safari and the page of each of the 1 browsers lived on until the close"
ok "on iOS 15 the first frame of a page is its main one, and a frame inside the page is no reload"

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
first "ios-simulator: browser 1 (opened 13:43:36, closed 13:43:56): not decided: Safari's log is empty"
has "the last of the 30 lines the phone's log has of Safari at all"
has "a line of Safari of another kind"
# On a hosted Mac the log tool did not find the texts of the simulator's lines: each has
# its time and its process, and no search for words finds one. Nothing is waited for
# then, and a crash report decides, by the time in it: the names of these four say
# 02:35:20 and later, after the browser was closed, and each ended before.
reports="$here/fixtures/lost-page/uncomposed-reports"
missing="Safari's log cannot be read on this Mac (its texts are missing)"
uncomposed() { lost "" ANY="$here/fixtures/lost-page/uncomposed.txt" IOS_SIMULATOR_LATE_LIMIT=60 -- report; }
fresh; browser 1 02:34:52 02:34:53 02:35:11; cp "$reports"/* "$dir/reports/"
SECONDS=0
uncomposed
[ "$SECONDS" -lt 15 ] || fail "lines without texts were waited for ($SECONDS s)"
first "ios-simulator: browser 1 (opened 02:34:52, closed 02:35:11): page process gone, process 13309, at 02:35:00, as the crash report com.apple.WebKit.WebContent-2026-12-30-023525.0002.ips says: $missing"
has "the last of the 20 lines the phone's log has of Safari at all"
# A page process that was not in front is one that Safari keeps ready.
fresh; browser 1 02:34:52 02:34:53 02:35:11; cp "$reports"/*023525.000.ips "$reports"/*023525.ips "$dir/reports/"
uncomposed
first "ios-simulator: browser 1 (opened 02:34:52, closed 02:35:11): not decided: $missing"
# A report whose process ended after the close, or before the browser was opened.
while read -r opening opened closing; do
  fresh; browser 1 "$opening" "$opened" "$closing"; cp "$reports"/* "$dir/reports/"
  uncomposed
  grep -E "^ios-simulator: browser 1 .*: not decided: Safari's log cannot be read on this Mac \(its texts are missing\)$" "$dir/out" > /dev/null || fail "a report of another time decided: $(sed -n 1p "$dir/out")"
done <<'CLOCKS'
02:34:52 02:34:53 02:34:58
02:35:05 02:35:06 02:35:11
CLOCKS
fresh; browser 1 02:34:52 02:34:53 02:35:11
uncomposed
first "ios-simulator: browser 1 (opened 02:34:52, closed 02:35:11): not decided: $missing"
fresh; browser 1 02:34:52 - 02:35:11; cp "$reports"/* "$dir/reports/"
uncomposed
first "ios-simulator: browser 1 (opened 02:34:52, closed 02:35:11): never opened"
fresh; browser 1 02:34:52 02:34:53 02:35:11 "104 00:20 com.apple.WebKit.GPU"
uncomposed
first "ios-simulator: browser 1 (opened 02:34:52, closed 02:35:11): Safari gone"
ok "lines whose texts are missing are a case of their own, and a crash report of the page's process names it by the time in the report"

fresh; browser 1 13:44:00 13:44:01 13:44:20
echo "the report" > "$dir/reports/com.apple.WebKit.WebContent-1.ips"
touch -t 202612281344.13 "$dir/reports/com.apple.WebKit.WebContent-1.ips"
lost "" -- report
first "ios-simulator: browser 1 (opened 13:44:00, closed 13:44:20): not decided: Safari's log is empty, and the crash report com.apple.WebKit.WebContent-1.ips says that a page process ended"
fresh; browser 1 13:43:36 13:43:38 13:43:56
printf '%s\n' "2026-12-28 13:43:40.100 Df MobileSafari[93267:1] [com.apple.WebKit:Process] 0x1 - [PID=93275] WebProcessProxy::didFinishLaunching:" > "$dir/idle.txt"
lost "" SAFARI="$dir/idle.txt" -- report
first "ios-simulator: browser 1 (opened 13:43:36, closed 13:43:56): opened, never loaded"
fresh; browser 1 13:44:00 13:44:01 13:44:20
# The wait is for lines that do come, so its limit is one that no load reaches.
lost page LATE=3 IOS_SIMULATOR_LATE_LIMIT=30 -- report
first "ios-simulator: browser 1 (opened 13:44:00, closed 13:44:20): page process gone, reason Crash, process 93275, at 13:44:12"
has "Safari's lines came at reading 3 of the log"
fresh; browser 1 13:43:36 - 13:43:56
echo "exit 124: no answer in 60 seconds" > "$ev/ios-simulator-open.log"
lost "" -- report
first "ios-simulator: browser 1 (opened 13:43:36, closed 13:43:56): never opened"
has "no answer in 60 seconds"
[ "$(grep -c com.apple.WebKit "$dir/calls")" = 1 ] || fail "the log of a Safari that never opened was waited for: $(cat "$dir/calls")"
fresh; browser 1 14:04:45 14:04:45 23:59:59
lost refused -- report
first "ios-simulator: browser 1 (opened 14:04:45, closed 23:59:59): opened, never loaded: the load failed, at 14:04:45"
ok "a page that lived on is not decided, nor is one of an empty log, which is waited for; one with no load never loaded, and a phone that never opened it says why"

fresh; browser 1 13:44:00 13:44:01 13:44:20; browser 2 13:45:37 13:45:38 13:45:44
lost "page reload" -- report
first "ios-simulator: browser 1 (opened 13:44:00, closed 13:44:20): page process gone, reason Crash, process 93275, at 13:44:12"
has "browser 2 (opened 13:45:37, closed 13:45:44): not decided"
has "browser 2, just before it was closed"
fresh; browser 1 13:43:36 13:43:38 13:43:56; browser 10 13:44:25 13:44:26 13:44:46
lost "lived network" -- report
first "ios-simulator: browser 10 (opened 13:44:25, closed 13:44:46): network process gone, at 13:44:36"
fresh; browser 1 13:44:00 13:44:01 13:44:20; browser 2 15:00:00 15:00:01 15:00:20
lost page -- report
has "browser 2 (opened 15:00:00, closed 15:00:20): not decided: Safari's log is empty for that time"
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
