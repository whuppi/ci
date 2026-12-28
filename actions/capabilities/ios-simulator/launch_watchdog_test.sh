#!/usr/bin/env bash
# Proves launch_watchdog.sh offline: a stub of xcrun stands on PATH and a stub
# command behaves as its mode says (a pass, a failure, a launch that stops at
# the VM-service line once or for ever, a slow launch, silence away from that
# line). Covers a command that ends by itself with any exit code and is never
# started again, a hang that is ended and started again with the app ended in
# the simulator, every start hanging, silence elsewhere that is not this hang,
# a log with no launch line, a simulator that never ends the app, and no command
# named. Run by `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
cleanup() {
  [ ! -f "$dir/pids" ] || while read -r p; do kill -KILL "$p" 2>/dev/null || true; done < "$dir/pids"  # passes: cleanup, with no process file when nothing was started
  rm -rf "$dir"
}
trap cleanup EXIT

mkdir -p "$dir/bin"
cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
[ -z "${XCRUN_HANG:-}" ] || sleep 30
exit 0
STUB
cat > "$dir/fake.sh" <<'STUB'
#!/usr/bin/env bash
# fake.sh <mode>: counts its starts in $COUNT and records the pid of its sleep in $PIDS.
mode="$1"
echo x >> "$COUNT"
n=$(grep -c x "$COUNT")
launch='[ +9 ms] executing: /usr/bin/arch -arm64e xcrun simctl launch UDID-1 dev.example.app --enable-dart-profiling'
wait_line='[ +1 ms] Waiting for VM Service port to be available...'
hang() { sleep 300 & echo $! >> "$PIDS"; wait; }
case "$mode" in
  pass) echo "line one"; echo "line two"; exit 0 ;;
  fail3) echo "a failing test"; exit 3 ;;
  hang-then-pass)
    echo "$launch"; echo "$wait_line"
    if [ "$n" = 1 ]; then hang; fi
    echo "VM Service URL on device: http://127.0.0.1:1/x=/"; echo "All tests passed!"; exit 0 ;;
  hang-always) echo "$launch"; echo "$wait_line"; hang ;;
  slow-then-pass)
    echo "$launch"; echo "$wait_line"; sleep 0.3
    echo "VM Service URL on device: http://127.0.0.1:1/x=/"; exit 0 ;;
  quiet-elsewhere)
    echo "test 0: Waiting for test harness or tests to finish"; sleep 0.8; echo "done"; exit 0 ;;
  hang-no-launch-line) echo "$wait_line"; hang ;;
  stubborn) echo "$launch"; echo "$wait_line"; trap '' TERM; hang ;;
esac
STUB
chmod +x "$dir/bin/xcrun" "$dir/fake.sh"

fail() { echo "FAIL: $1" >&2; exit 1; }
run() { # run <expected exit> <mode> [command...]; output in $dir/out, calls in $dir/calls
  local want="$1" mode="$2" got=0
  : > "$dir/calls"; : > "$dir/count"; : > "$dir/pids"
  # A case that waits for a hang sets WATCH_LIMIT, a short bound; every other case
  # runs with the script's own default.
  if [ -n "${WATCH_LIMIT:-}" ]; then export IOS_SIMULATOR_LAUNCH_LIMIT="$WATCH_LIMIT"; else unset IOS_SIMULATOR_LAUNCH_LIMIT; fi
  PATH="$dir/bin:$PATH" CALLS="$dir/calls" COUNT="$dir/count" PIDS="$dir/pids" \
    IOS_SIMULATOR_LAUNCH_PAUSE=0.1 \
    bash "$here/launch_watchdog.sh" "$dir/fake.sh" "$mode" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "$mode: exit $got, expected $want"; }
}
starts() { grep -c x "$dir/count" || true; }
has() { grep -q -- "$1" "$dir/out"; }
sleepers_gone() { # every sleep the fake started is gone
  local p
  while read -r p; do
    ! kill -0 "$p" 2>/dev/null || return 1
  done < "$dir/pids"
}

# 1. A command that passes: once, nothing said, xcrun untouched.
run 0 pass
has "line one" && has "line two" || fail "pass: the command's lines are missing"
! has "::warning::" || fail "pass: no warning expected"
[ "$(starts)" = 1 ] || fail "pass: one start expected"
[ ! -s "$dir/calls" ] || fail "pass: xcrun must not be called"

# 2. A real failure keeps its exit code and is not started again.
run 3 fail3
[ "$(starts)" = 1 ] || fail "fail3: one start expected"

# 3. A hang once: ended, the app ended, started again, passes.
WATCH_LIMIT=0.5 run 0 hang-then-pass
[ "$(starts)" = 2 ] || fail "hang-then-pass: two starts expected"
[ "$(grep -c '::warning::' "$dir/out")" = 1 ] || fail "hang-then-pass: one warning expected"
has "start 1 of 3" || fail "hang-then-pass: the warning must say start 1 of 3"
[ "$(cat "$dir/calls")" = "simctl terminate UDID-1 dev.example.app" ] || fail "hang-then-pass: xcrun call is wrong: $(cat "$dir/calls")"
has "All tests passed!" || fail "hang-then-pass: the second start's output is missing"
[ "$(grep -c . "$dir/pids")" = 1 ] || fail "hang-then-pass: one sleeper expected"
sleepers_gone || fail "hang-then-pass: the first start's sleep is still alive"

# 4. Every start hangs: exit 1 after the last one.
WATCH_LIMIT=0.5 IOS_LAUNCH_RESTARTS=1 run 1 hang-always
[ "$(starts)" = 2 ] || fail "hang-always: two starts expected"
has "::error::ios-simulator: .*2 starts" || fail "hang-always: the error line is missing"
sleepers_gone || fail "hang-always: a sleep is still alive"

# 5. A slow launch under the bound is left alone.
run 0 slow-then-pass
[ "$(starts)" = 1 ] || fail "slow: one start expected"
! has "::warning::" || fail "slow: no warning expected"

# 6. Silence away from the launch line is not this hang.
run 0 quiet-elsewhere
[ "$(starts)" = 1 ] || fail "quiet: one start expected"
! has "::warning::" || fail "quiet: no warning expected"

# 7. A hang whose log has no launch line: no xcrun call, and it says so.
WATCH_LIMIT=0.5 IOS_LAUNCH_RESTARTS=0 run 1 hang-no-launch-line
[ ! -s "$dir/calls" ] || fail "no launch line: xcrun must not be called"
has "no simctl launch line found" || fail "no launch line: the note is missing"
sleepers_gone || fail "no launch line: a sleep is still alive"

# 7b. A command that ignores TERM is killed when its stop limit runs out.
SECONDS=0
WATCH_LIMIT=0.5 IOS_SIMULATOR_LAUNCH_STOP_LIMIT=0.5 IOS_LAUNCH_RESTARTS=0 run 1 stubborn
[ "$SECONDS" -lt 15 ] || fail "stubborn: the command was not killed at its stop limit ($SECONDS s)"
sleepers_gone || fail "stubborn: a sleep is still alive"

# 7c. A simulator that never ends the app: the call ends at its limit, and the next start follows.
SECONDS=0
XCRUN_HANG=1 IOS_SIMULATOR_COMMAND_LIMIT=0.5 WATCH_LIMIT=0.5 run 0 hang-then-pass
[ "$SECONDS" -lt 15 ] || fail "terminate: the call was not ended at its limit ($SECONDS s)"
[ "$(starts)" = 2 ] || fail "terminate: two starts expected"

# 8. No command named.
got=0
bash "$here/launch_watchdog.sh" > /dev/null 2>&1 || got=$?
[ "$got" = 2 ] || fail "no arguments: exit $got, expected 2"

echo "launch_watchdog_test: all cases pass"
