#!/usr/bin/env bash
# Proves teardown_watchdog.sh offline. A stub reconciler stands in for
# tool/ci/reconcile_test_json.sh, and stubs of pgrep and ps report what the test
# says is running; the processes they name are sleeps the test started, so the
# watchdog's kill -9 touches nothing else. Covers:
#   the command   its output reaches the console and the log; any exit code is
#                 ignored; the reconciler gets the report path and the log, and
#                 its status is the script's; a quoted command runs as written
#   adb teardown  a stuck adb force-stop is killed, and a process that names
#                 uninstall but is not adb is not
#   DDS           killed only when dartvm has no live child, the DDS is idle,
#                 and both held on two ticks with no new output between them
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
# reconcile.sh <report> <console>: logs the call and the console, exits RECONCILE_EXIT.
cat > "$dir/reconcile.sh" <<'STUB'
#!/usr/bin/env bash
echo "reconcile $1 $2" >> "$LOG"
cp "$2" "$LOG.console"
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
  rm -rf "$dir/tmp" "$dir/log" "$dir/log.console"; mkdir -p "$dir/tmp"; : > "$dir/log"
  env ANDROID_EMULATOR_TMP="$dir/tmp" ANDROID_EMULATOR_WATCHDOG_PAUSE=0.1 ANDROID_EMULATOR_RECONCILE="$dir/reconcile.sh" \
    INPUTS_REPORT_JSON=test-results/int-android.json GITHUB_WORKSPACE="$dir/ws" \
    STUB="$dir/stub" LOG="$dir/log" PATH="$dir/bin:$PATH" "$@" \
    bash "$here/teardown_watchdog.sh" "$cmd" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want for: $cmd"; }
}

# --- the command ---------------------------------------------------------

run 0 'echo hello; exit 0'
has "$dir/out" "raw command exit was 0 (ignored — reconciling from the JSON report)"
has "$dir/tmp/emulator-cmd.log" hello
has "$dir/log.console" hello
[ "$(cat "$dir/log")" = "reconcile $dir/ws/test-results/int-android.json $dir/tmp/emulator-cmd.log" ] || { cat "$dir/log" >&2; fail "the reconciler's arguments differ"; }
[ ! -e "$dir/tmp/emulator-script-started" ] || fail "a started marker was written"
ok "a passing command: its output in the log, the report path and the log handed to the reconciler, no marker file"

run 0 'echo failing; exit 7'
has "$dir/out" "raw command exit was 7 (ignored — reconciling from the JSON report)"
ok "a failing command's exit code is ignored"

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

# --- adb teardown --------------------------------------------------------

sleeper adb
sleeper other
echo "$(cat "$dir/adb.pid")" > "$dir/stub/pgrep.force-stop"
echo "$(cat "$dir/other.pid")" > "$dir/stub/pgrep.uninstall"
echo "adb -s emulator-5554 shell am force-stop dev.example" > "$dir/stub/ps.$(cat "$dir/adb.pid").args"
echo "some-other-tool uninstall dev.example" > "$dir/stub/ps.$(cat "$dir/other.pid").args"
run 0 'sleep 0.8'
has "$dir/tmp/emulator-cmd.log" "=== WATCHDOG: killing stuck force-stop (PID $(cat "$dir/adb.pid")) to unblock teardown ==="
has "$dir/out" "=== WATCHDOG: killing stuck force-stop (PID $(cat "$dir/adb.pid")) to unblock teardown ==="
[ "$(grep -c 'WATCHDOG' "$dir/out")" = "$(grep -c 'WATCHDOG' "$dir/tmp/emulator-cmd.log")" ] || fail "a WATCHDOG line of the log is not on the console"
hasnt "$dir/tmp/emulator-cmd.log" "killing stuck uninstall"
if alive adb; then fail "the stuck adb force-stop is still alive"; fi
alive other || fail "a process that is not adb was killed"
ok "a stuck adb force-stop is killed and logged; a non-adb process that names uninstall is left alone"
rm -f "$dir/stub/"*

# --- DDS -----------------------------------------------------------------

dds_stub() { # dds_stub <cpu>: dartvm D with no child, DDS E an orphan at <cpu> percent
  rm -f "$dir/stub/"*
  cp "$dir/dvm.pid" "$dir/stub/pgrep.dartvm"
  cp "$dir/dds.pid" "$dir/stub/pgrep.development-service"
  echo 1 > "$dir/stub/ps.$(cat "$dir/dds.pid").ppid"
  echo "$1" > "$dir/stub/ps.$(cat "$dir/dds.pid").%cpu"
}
sleeper dvm
sleeper dds

dds_stub 0.0
run 0 'sleep 0.8'
has "$dir/tmp/emulator-cmd.log" "=== WATCHDOG: stuck DDS at teardown (PID $(cat "$dir/dds.pid"), cpu=0.0%)."
has "$dir/tmp/emulator-cmd.log" "dartvm has no live child and DDS is idle = dispose() hung on DDS. Killing. ==="
if alive dds; then fail "the idle DDS of a childless dartvm is still alive"; fi
alive dvm || fail "dartvm itself was killed"
ok "an idle DDS under a dartvm with no live child is killed on the second quiet tick, dartvm is not"

sleeper dds
dds_stub 0.0
run 0 'for i in 1 2 3 4 5 6; do echo "output $i"; sleep 0.2; done'
alive dds || fail "the DDS was killed while the log kept growing"
hasnt "$dir/tmp/emulator-cmd.log" "stuck DDS"
ok "a DDS is left alone while the log keeps growing"

dds_stub 5.0
run 0 'sleep 0.8'
alive dds || fail "a busy DDS was killed"
hasnt "$dir/tmp/emulator-cmd.log" "stuck DDS"
ok "a DDS using CPU is left alone"

dds_stub 0.0
sleeper kid
echo "$(cat "$dir/kid.pid")" > "$dir/stub/pgrep-P.$(cat "$dir/dvm.pid")"
echo S > "$dir/stub/ps.$(cat "$dir/kid.pid").stat"
echo "adb -s emulator-5554 logcat" > "$dir/stub/ps.$(cat "$dir/kid.pid").args"
run 0 'sleep 0.8'
alive dds || fail "the DDS was killed although dartvm has a live child"
hasnt "$dir/tmp/emulator-cmd.log" "stuck DDS"
ok "a DDS is left alone while dartvm has a live child"

echo "teardown_watchdog_test: all cases pass"
