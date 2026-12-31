#!/usr/bin/env bash
# Proves teardown_watchdog.sh offline. A stub reconciler stands in for
# tool/ci/reconcile_test_json.sh, and stubs of pgrep and ps report what the test
# says is running; the processes they name are sleeps the test started, so the
# watchdog's kill -9 touches nothing else. Covers:
#   the command   its output reaches the console and the log; the reconciler gets
#                 the reports; a quoted command runs as written
#   the verdict   red when a report is, with the real reconciler and real reports: tests
#                 that the console ticked and that never ran, a report that is missing
#                 or older than the command, one red of two; red when the command failed
#   adb teardown  an adb call is ended when it is there at two looks, and not at one, as in
#                 a run that installs its app anew; a process that is not adb is not
#   DDS           ended only when the report of its run is done, dartvm has no live child
#                 and the DDS is idle at two looks with no new output between them; never
#                 in a silent test, between two tests, in a second run or with no report
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
pids=""
cleanup() {
  local p
  for p in $pids; do kill -9 "$p" 2>/dev/null || true; done
  rm -rf "$dir"
}
trap cleanup EXIT
mkdir -p "$dir/bin" "$dir/stub" "$dir/ws"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

# pgrep -f <pattern> / pgrep -P <pid>: prints the file the test left for it.
cat > "$dir/bin/pgrep" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  -f) f="$STUB/pgrep.$2" ;;
  -P) f="$STUB/pgrep-P.$2" ;;
esac
if [ -f "${f:-}" ]; then cat "$f"; fi
exit 0
STUB
# ps -p <pid> -o <field>=: prints the file the test left for the pid and field.
cat > "$dir/bin/ps" <<'STUB'
#!/usr/bin/env bash
field="${4%=}"
f="$STUB/ps.$2.$field"
if [ -f "$f" ]; then cat "$f"; fi
exit 0
STUB
# reconcile.sh <report>...: logs the call, exits RECONCILE_EXIT.
cat > "$dir/reconcile.sh" <<'STUB'
#!/usr/bin/env bash
echo "reconcile $*" >> "$LOG"
exit "${RECONCILE_EXIT:-0}"
STUB
chmod +x "$dir/bin/pgrep" "$dir/bin/ps" "$dir/reconcile.sh"

sleeper() { # sleeper <name>: starts a sleep, its pid in $dir/<name>.pid and in $pids
  sleep 120 > /dev/null 2>&1 &
  echo $! > "$dir/$1.pid"
  pids="$pids $!"
  disown
}
alive() { kill -0 "$(cat "$dir/$1.pid")" 2>/dev/null; }

# run <expected exit> <command> [VAR=value...]: output in $dir/out, calls in $dir/log,
# the command's log in $dir/tmp/emulator-cmd.log.
run() {
  local want="$1" cmd="$2" got=0
  shift 2
  rm -rf "$dir/tmp" "$dir/log"; mkdir -p "$dir/tmp"; : > "$dir/log"
  env ANDROID_EMULATOR_TMP="$dir/tmp" ANDROID_EMULATOR_WATCHDOG_PAUSE=0.1 ANDROID_EMULATOR_RECONCILE="$dir/reconcile.sh" \
    INPUTS_REPORT_JSON=test-results/int-android.json GITHUB_WORKSPACE="$dir/ws" \
    STUB="$dir/stub" LOG="$dir/log" PATH="$dir/bin:$PATH" "$@" \
    bash "$here/teardown_watchdog.sh" "$cmd" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want for: $cmd"; }
}

# --- the command ---------------------------------------------------------

run 0 'echo hello; exit 0'
has "$dir/out" "the command's exit was 0; its reports are judged next, and both must be good"
has "$dir/tmp/emulator-cmd.log" hello
[ "$(cat "$dir/log")" = "reconcile $dir/ws/test-results/int-android.json" ] || { cat "$dir/log" >&2; fail "the reconciler's arguments differ"; }
[ ! -e "$dir/tmp/emulator-script-started" ] || fail "a started marker was written"
ok "a passing command: its output in the log, the report path handed to the reconciler, no marker file"

run 7 'echo failing; exit 7'
[ -s "$dir/log" ] || fail "the reports of a failing command were not judged"
run 3 'exit 7' RECONCILE_EXIT=3
ok "a failing command is red with green reports too, and a red report's status comes first"

run 3 'exit 0' RECONCILE_EXIT=3
ok "the reconciler's status is the script's status"

run 0 'printf "%s\n" "a b" '"'"'c d'"'"''
has "$dir/tmp/emulator-cmd.log" "a b"
has "$dir/tmp/emulator-cmd.log" "c d"
ok "the command string is parsed by bash -c, quotes included"

got=0
mkdir -p "$dir/tmp2"
env -u INPUTS_REPORT_JSON ANDROID_EMULATOR_TMP="$dir/tmp2" bash "$here/teardown_watchdog.sh" "touch '$dir/ran'; sleep 1" > "$dir/out" 2>&1 || got=$?
[ "$got" != 0 ] || fail "no report path: the script did not fail"
sleep 0.5
[ ! -e "$dir/ran" ] || fail "no report path: the command was started"
has "$dir/out" "INPUTS_REPORT_JSON is not set"
ok "a missing report path stops the script before the command starts"

# --- a command that is not a test run (reconcile off) ----------------------

run 0 'echo not-a-test; exit 0' INPUTS_RECONCILE=false
has "$dir/out" "command exit was 0 (reconcile is off: it is the result)"
has "$dir/tmp/emulator-cmd.log" not-a-test
[ ! -s "$dir/log" ] || fail "reconcile off: the reconciler was called"
ok "reconcile off, a passing command: exit 0 and the reconciler is not called"

run 7 'exit 7' INPUTS_RECONCILE=false RECONCILE_EXIT=0
[ ! -s "$dir/log" ] || fail "reconcile off: the reconciler was called after a failing command"
ok "reconcile off, a failing command: its own exit code is the result"

got=0
mkdir -p "$dir/tmp3"
env -u INPUTS_REPORT_JSON INPUTS_RECONCILE=false ANDROID_EMULATOR_TMP="$dir/tmp3" ANDROID_EMULATOR_WATCHDOG_PAUSE=1 PATH="$dir/bin:$PATH" \
  bash "$here/teardown_watchdog.sh" 'true' > "$dir/out" 2>&1 || got=$?
[ "$got" = 0 ] || { cat "$dir/out" >&2; fail "reconcile off, no report path: exit $got"; }
ok "reconcile off needs no report path"

run 3 'exit 0' INPUTS_RECONCILE=true RECONCILE_EXIT=3
ok "reconcile true is the default behaviour"

# The action's input defaults to true and reaches the script.
[ "$(sed -n "/^  reconcile:/,/^runs:/p" "$here/action.yml" | sed -n "s/^    default: '\(.*\)'$/\1/p")" = true ] || fail "action.yml: the reconcile input does not default to true"
grep -F 'INPUTS_RECONCILE: ${{ inputs.reconcile }}' "$here/action.yml" >/dev/null || fail "action.yml: the reconcile input does not reach the boot step"
ok "the reconcile input defaults to true and reaches the boot step"

# --- the verdict ----------------------------------------------------------

real="$here/../../../tool/ci/reconcile_test_json.sh"
fixtures="$here/../../../tool/ci/fixtures/test-reports"
report="$dir/ws/test-results/int-android.json"
mkdir -p "$dir/ws/test-results"
# The report of a run whose connection was lost, with what its console said: ticks and
# "1 test passed". The command's own exit was 1, and an exit of 0 does not help either.
for code in 1 0; do
  run 1 "cat '$fixtures/cut_one_file.console.txt'; cp '$fixtures/cut_one_file.jsonl' '$report'; echo 'WATCHDOG: a line'; exit $code" ANDROID_EMULATOR_RECONCILE="$real"
  has "$dir/out" "✅ writes"
  has "$dir/out" "3 cut off, with no result of their own"
done
# The same from a hosted phone, whose row was green: the console, the report and exit 2.
run 1 "cat '$fixtures/phone_cut.console.txt'; cp '$fixtures/phone_cut.jsonl' '$report'; exit 2" ANDROID_EMULATOR_RECONCILE="$real"
has "$dir/out" "🎉 58 tests passed, 1 skipped."
has "$dir/out" "6 cut off, with no result of their own"
ok "tests that were cut off are red, though the console ticks them and counts a pass"

run 0 "cp '$fixtures/whole.jsonl' '$report'" ANDROID_EMULATOR_RECONCILE="$real"
run 5 "cp '$fixtures/whole.jsonl' '$report'; exit 5" ANDROID_EMULATOR_RECONCILE="$real"
has "$dir/out" "the reports are green, and the command itself ended with 5"
ok "a whole run is green, and not when the command itself failed"

cp "$fixtures/whole.jsonl" "$report"
run 2 'true' ANDROID_EMULATOR_RECONCILE="$real"
has "$dir/out" "no test report at"
ok "a report from before the command never speaks for it"

two="test-results/int-android.json test-results/second.json"
run 0 "cp '$fixtures/whole.jsonl' '$report'; cp '$fixtures/flaky.jsonl' '$dir/ws/test-results/second.json'" INPUTS_REPORT_JSON="$two" ANDROID_EMULATOR_RECONCILE="$real"
run 2 "cp '$fixtures/whole.jsonl' '$report'" INPUTS_REPORT_JSON="$two" ANDROID_EMULATOR_RECONCILE="$real"
has "$dir/out" "second.json"
run 1 "cp '$fixtures/whole.jsonl' '$report'; cp '$fixtures/fail.jsonl' '$dir/ws/test-results/second.json'" INPUTS_REPORT_JSON="$two" ANDROID_EMULATOR_RECONCILE="$real"
ok "a row that names two reports is green with both, and red with one missing or red"

# --- adb teardown --------------------------------------------------------

sleeper adb
sleeper other
echo "$(cat "$dir/adb.pid")" > "$dir/stub/pgrep.force-stop"
echo "$(cat "$dir/other.pid")" > "$dir/stub/pgrep.uninstall"
echo "adb -s emulator-5554 shell am force-stop dev.example" > "$dir/stub/ps.$(cat "$dir/adb.pid").args"
echo "some-other-tool uninstall dev.example" > "$dir/stub/ps.$(cat "$dir/other.pid").args"
run 0 'sleep 0.8'
killed="=== WATCHDOG: adb force-stop (PID $(cat "$dir/adb.pid")) was there at two looks, 0.1 s apart: ending it to unblock the teardown ==="
has "$dir/tmp/emulator-cmd.log" "$killed"
has "$dir/out" "$killed"
[ "$(grep -c 'WATCHDOG' "$dir/out")" = "$(grep -c 'WATCHDOG' "$dir/tmp/emulator-cmd.log")" ] || fail "a WATCHDOG line of the log is not on the console"
hasnt "$dir/tmp/emulator-cmd.log" "adb uninstall"
if alive adb; then fail "the stuck adb force-stop is still alive"; fi
alive other || fail "a process that is not adb was killed"
ok "a stuck adb force-stop is ended and logged; a non-adb process that names uninstall is left alone"
rm -f "$dir/stub/"*

# An app that is installed anew before each test file: an uninstall at every look, each
# time another one.
sleeper first
sleeper second
cat "$dir/first.pid" > "$dir/stub/pgrep.uninstall"
for p in first second; do echo "adb -s emulator-5554 uninstall dev.example" > "$dir/stub/ps.$(cat "$dir/$p.pid").args"; done
run 0 "sleep 0.45; cp '$dir/second.pid' '$dir/stub/pgrep.uninstall'; sleep 0.45; rm '$dir/stub/pgrep.uninstall'" ANDROID_EMULATOR_WATCHDOG_PAUSE=0.4
hasnt "$dir/out" "WATCHDOG"
alive first && alive second || fail "an uninstall that a test file needs was ended"
ok "an adb uninstall seen at one look is left alone: a run that goes on installs its app anew"
rm -f "$dir/stub/"*

# --- DDS -----------------------------------------------------------------

# dds_stub <cpu> [<age>]: dartvm D with no child, DDS E an orphan at <cpu> percent that began
# <age> ago (min:sec). All of this is true in the middle of a long, silent test too.
dds_stub() {
  rm -f "$dir/stub/"*
  cp "$dir/dvm.pid" "$dir/stub/pgrep.dartvm"
  cp "$dir/dds.pid" "$dir/stub/pgrep.development-service"
  echo 1 > "$dir/stub/ps.$(cat "$dir/dds.pid").ppid"
  echo "$1" > "$dir/stub/ps.$(cat "$dir/dds.pid").%cpu"
  echo "${2:-20:00}" > "$dir/stub/ps.$(cat "$dir/dds.pid").etime"
}
over="cp '$fixtures/whole.jsonl' '$report'"
sleeper dvm
sleeper dds

# The report of a run in the middle of `is slow`: silent for many looks, then it goes on.
open="$(grep -n '"name":"is slow"' "$fixtures/cut_one_file.jsonl" | cut -d: -f1)"
dds_stub 0.0
run 0 "sed -n '1,${open}p' '$fixtures/cut_one_file.jsonl' > '$report'; sleep 1; echo 'the slow test ends'; $over"
has "$dir/out" "the slow test ends"
alive dds || fail "the DDS was ended in the middle of a silent test"
hasnt "$dir/out" "stuck DDS"
# The phone's: the watchdog ended the DDS here, 65 seconds into the first UI test.
ui="$(grep -n '"name":"UI: app boots' "$fixtures/phone_cut.jsonl" | cut -d: -f1)"
run 0 "sed -n '1,${ui}p' '$fixtures/phone_cut.jsonl' > '$report'; sleep 1; $over"
alive dds || fail "the DDS was ended in the first UI test"
run 0 "sed -n '1,$((open - 1))p' '$fixtures/cut_one_file.jsonl' > '$report'; sleep 1; $over"
alive dds || fail "the DDS was ended between two tests"
run 0 "sleep 1; $over"
alive dds || fail "the DDS was ended before the run wrote a report"
run 0 "$over; head -3 '$fixtures/whole.jsonl' > '$dir/ws/test-results/second.json'; sleep 1; cp '$report' '$dir/ws/test-results/second.json'" INPUTS_REPORT_JSON="$two"
alive dds || fail "the DDS of a second run was ended because the first one was over"
hasnt "$dir/out" "stuck DDS"
ok "a DDS is left alone while a test runs, between two tests, before there is a report, and in a second run, however silent"

run 0 "sleep 0.8" INPUTS_RECONCILE=false
alive dds || fail "the DDS was ended with no report to go by"
ok "with reconcile off a DDS is never ended"

dds_stub 0.0 00:00
run 0 "$over; sleep 0.8"
alive dds || fail "a DDS younger than the finished report was ended"
ok "a DDS that began after the report was finished is another run's, and is left alone"

dds_stub 0.0
run 0 "$over; sleep 0.8"
has "$dir/tmp/emulator-cmd.log" "=== WATCHDOG: stuck DDS at teardown (PID $(cat "$dir/dds.pid"), cpu=0.0%)."
has "$dir/tmp/emulator-cmd.log" "dartvm has no live child and DDS is idle. Ending it. ==="
if alive dds; then fail "the idle DDS of a finished run is still alive"; fi
alive dvm || fail "dartvm itself was killed"
ok "an idle DDS whose report is done is ended on the second quiet look, dartvm is not"

sleeper dds
dds_stub 0.0
run 0 "$over; for i in 1 2 3 4 5 6; do echo \"output \$i\"; sleep 0.2; done" ANDROID_EMULATOR_WATCHDOG_PAUSE=0.3
alive dds || fail "the DDS was killed while the log kept growing"
hasnt "$dir/tmp/emulator-cmd.log" "stuck DDS"
ok "a DDS is left alone while the log keeps growing"

dds_stub 5.0
run 0 "$over; sleep 0.8"
alive dds || fail "a busy DDS was killed"
hasnt "$dir/tmp/emulator-cmd.log" "stuck DDS"
ok "a DDS using CPU is left alone"

dds_stub 0.0
sleeper kid
echo "$(cat "$dir/kid.pid")" > "$dir/stub/pgrep-P.$(cat "$dir/dvm.pid")"
echo S > "$dir/stub/ps.$(cat "$dir/kid.pid").stat"
echo "adb -s emulator-5554 logcat" > "$dir/stub/ps.$(cat "$dir/kid.pid").args"
run 0 "$over; sleep 0.8"
alive dds || fail "the DDS was killed although dartvm has a live child"
hasnt "$dir/tmp/emulator-cmd.log" "stuck DDS"
ok "a DDS is left alone while dartvm has a live child"

echo "teardown_watchdog_test: all cases pass"
