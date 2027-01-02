#!/usr/bin/env bash
# Proves row_limit.sh offline: a command runs and its status is its own; a row with
# no timeout, a run with no setup clock, and a row whose setup used all its time are
# refused before the command runs; a command that outlasts the row's time ends with
# 124 and a line naming the target; at the limit a process left behind ends too and
# the row's simulator is shut down, after a row with an iOS simulator has saved what a lost page
# left, in the time the job has for it. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

clock() { perl -MTime::HiRes=time -e 'printf "%.3f\n", time - shift' "${1:-0}"; }
printf 'export SETUP_START_CLOCK=%s\n' "$(clock)" > "$dir/fresh.sh"
printf 'export SETUP_START_CLOCK=%s\n' "$(clock 3600)" > "$dir/old.sh"
printf '#!/usr/bin/env bash\nexit "${STATUS:-0}"\n' > "$dir/cmd.sh"
printf '#!/usr/bin/env bash\nsleep 30\n' > "$dir/hang.sh"
chmod +x "$dir/cmd.sh" "$dir/hang.sh"
# No simulator of this machine is ever touched: xcrun is a stub that logs.
mkdir -p "$dir/bin"
printf '#!/usr/bin/env bash\necho "xcrun $*" >> "%s/xcrun.log"\n' "$dir" > "$dir/bin/xcrun"
chmod +x "$dir/bin/xcrun"

# run <expected exit> [VAR=value...] -- <command>: output in $dir/out.
run() {
  local want="$1" got=0
  shift
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  env -i PATH="$dir/bin:$PATH" GITHUB_ACTIONS=true ROW_MAKE=test-x ROW_TIMEOUT=5 ROW_RUN_RESERVE_LIMIT=0 INPUTS_ENV_FILE="$dir/fresh.sh" \
    ${envs[@]+"${envs[@]}"} bash "$here/row_limit.sh" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want"; }
}

run 0 -- true
ok "a command that succeeds passes 0 through"

run 4 STATUS=4 -- "$dir/cmd.sh"
ok "a command's own status is passed through"

run 1 ROW_TIMEOUT= -- true
grep -F "row: the row has no 'timeout_minutes' key" "$dir/out" >/dev/null || fail "no timeout: no message"
ok "a row with no timeout is refused, and the key is named"

run 1 INPUTS_ENV_FILE="$dir/none.sh" -- true
grep -F "setup's start clock is not in the run's env file" "$dir/out" >/dev/null || fail "no clock: no message"
ok "a run with no setup clock is refused"

run 1 INPUTS_ENV_FILE="$dir/old.sh" -- true
grep -F "setup used the row's 5-minute timeout" "$dir/out" >/dev/null || fail "all used: no message"
ok "a row whose setup used all its time is refused at once"

printf 'export SETUP_START_CLOCK=%s\n' "$(clock)" > "$dir/short.sh"
run 124 ROW_TIMEOUT=0.02 INPUTS_ENV_FILE="$dir/short.sh" -- "$dir/hang.sh"
grep -F "row make test-x: '$dir/hang.sh' did not end in" "$dir/out" >/dev/null || { cat "$dir/out" >&2; fail "no line naming the target"; }
ok "a command that outlasts the row's time ends with 124 and a line naming the target"

# target.sh logs its arguments, and hangs only when its last one names the row's
# target (test-x, bare or quoted), never the hung target (test-hung).
printf '#!/usr/bin/env bash\necho "$*" >> "%s/calls"\ncase "${!#}" in *test-x*) sleep 30 ;; esac\n' "$dir" > "$dir/target.sh"
chmod +x "$dir/target.sh"

rm -f "$dir/calls"
run 124 ROW_HUNG=test-hung ROW_TIMEOUT=0.1 ROW_RUN_HUNG_LIMIT=1 INPUTS_ENV_FILE="$dir/fresh.sh" -- "$dir/target.sh" test-x
[ "$(cat "$dir/calls")" = "$(printf 'test-x\ntest-hung')" ] || { cat "$dir/calls" >&2; fail "the hung run did not take the target's place"; }
grep -F "::group::row hung test-hung" "$dir/out" >/dev/null || fail "no hung group"
ok "a command that outlasts its limit runs the hung target once, with the target swapped, and ends 124"

rm -f "$dir/calls"
printf 'export SETUP_START_CLOCK=%s\n' "$(clock)" > "$dir/fresh.sh"
run 124 ROW_HUNG=test-hung ROW_TIMEOUT=0.1 ROW_RUN_HUNG_LIMIT=1 INPUTS_ENV_FILE="$dir/fresh.sh" -- "$dir/target.sh" 'make-run.sh "test-x"'
[ "$(cat "$dir/calls")" = "$(printf 'make-run.sh "test-x"\nmake-run.sh "test-hung"')" ] || { cat "$dir/calls" >&2; fail "the quoted hung run did not take the target's place"; }
ok "a quoted target ending is swapped for the quoted hung target, in the same form"

printf 'export SETUP_START_CLOCK=%s\n' "$(clock)" > "$dir/short.sh"
rm -f "$dir/calls"
run 124 ROW_TIMEOUT=0.02 INPUTS_ENV_FILE="$dir/short.sh" -- "$dir/target.sh" test-x
[ "$(wc -l < "$dir/calls")" -eq 1 ] || fail "without ROW_HUNG more than the target ran"
ok "without ROW_HUNG nothing runs after the target"

rm -f "$dir/calls"
run 1 ROW_HUNG=test-hung -- "$dir/target.sh" other
grep -F "does not end with the row's target test-x" "$dir/out" >/dev/null || { cat "$dir/out" >&2; fail "no wrong-target message"; }
[ ! -e "$dir/calls" ] || fail "the command ran with the wrong last argument"
run 1 ROW_HUNG=test-hung -- "$dir/target.sh" 'make-run.sh "other"'
grep -F "(make-run.sh \"other\")" "$dir/out" >/dev/null || { cat "$dir/out" >&2; fail "no message naming the quoted argument"; }
run 1 ROW_HUNG=test-hung -- "$dir/target.sh" 'prefixtest-x'
[ ! -e "$dir/calls" ] || fail "the command ran with a target not after a space"
ok "a last argument that does not end with the row's target, bare or quoted, is refused before it runs, naming it"

rm -f "$dir/calls"
run 1 ROW_HUNG=test-hung ROW_TIMEOUT=0.02 INPUTS_ENV_FILE="$dir/short.sh" -- "$dir/target.sh" test-x
grep -F "the hung target's 120-second reserve is kept back" "$dir/out" >/dev/null || { cat "$dir/out" >&2; fail "no reserve message"; }
[ ! -e "$dir/calls" ] || fail "the command ran with no time left"
ok "the hung reserve comes off the row's time, and no time left is refused, naming it"

printf 'export SETUP_START_CLOCK=%s\n' "$(clock)" > "$dir/fresh.sh"
start=$SECONDS
run 124 ROW_HUNG=test-hung ROW_TIMEOUT=0.1 ROW_RUN_HUNG_LIMIT=1 INPUTS_ENV_FILE="$dir/fresh.sh" -- "$dir/hang.sh" test-x
[ $((SECONDS - start)) -lt 15 ] || fail "a hung command that hangs ran past ROW_RUN_HUNG_LIMIT"
ok "a hung command that hangs too ends at ROW_RUN_HUNG_LIMIT"

printf 'export SETUP_START_CLOCK=%s\n' "$(clock)" > "$dir/short.sh"
printf '#!/usr/bin/env bash\n( sleep 30 & echo $! > "%s/orphan" )\nsleep 30\n' "$dir" > "$dir/orphaning.sh"
chmod +x "$dir/orphaning.sh"
echo 'export IOS_SIMULATOR_UDID=ROW-DEVICE' >> "$dir/short.sh"
: > "$dir/xcrun.log"
run 124 ROW_TIMEOUT=0.02 INPUTS_ENV_FILE="$dir/short.sh" -- "$dir/orphaning.sh"
orphan="$(cat "$dir/orphan")"
kill -0 "$orphan" 2>/dev/null && { kill "$orphan" || true; fail "a process the target left behind, no child of it any more, still runs"; }
ok "at the limit a process the target left behind ends with it"
[ "$(cat "$dir/xcrun.log")" = "xcrun simctl shutdown ROW-DEVICE" ] || fail "not the row's simulator alone was shut down: $(cat "$dir/xcrun.log")"
: > "$dir/xcrun.log"
run 0 -- true
[ ! -s "$dir/xcrun.log" ] || fail "a row that ended in time touched the simulators: $(cat "$dir/xcrun.log")"
printf 'export SETUP_START_CLOCK=%s\n' "$(clock)" > "$dir/none.sh"
run 124 ROW_TIMEOUT=0.02 IOS_SIMULATOR_UDID=A-DESK-DEVICE INPUTS_ENV_FILE="$dir/none.sh" -- "$dir/hang.sh"
[ ! -s "$dir/xcrun.log" ] || fail "a row that booted no simulator touched one: $(cat "$dir/xcrun.log")"
printf 'export SETUP_START_CLOCK=%s\nexport IOS_SIMULATOR_UDID=ROW-DEVICE\n' "$(clock)" > "$dir/short.sh"
run 124 GITHUB_ACTIONS= ROW_TIMEOUT=0.02 INPUTS_ENV_FILE="$dir/short.sh" -- "$dir/hang.sh"
[ ! -s "$dir/xcrun.log" ] || fail "off a runner a simulator was shut down: $(cat "$dir/xcrun.log")"
ok "at the limit the simulator the row booted is shut down and no other, and a row that ends in time leaves it"

printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$dir/bin/xcrun"
printf 'export SETUP_START_CLOCK=%s\nexport IOS_SIMULATOR_UDID=ROW-DEVICE\n' "$(clock)" > "$dir/short.sh"
start=$SECONDS
run 124 ROW_TIMEOUT=0.02 ROW_RUN_SHUTDOWN_LIMIT=1 INPUTS_ENV_FILE="$dir/short.sh" -- "$dir/hang.sh"
[ $((SECONDS - start)) -lt 15 ] || fail "a shutdown that hangs ran past ROW_RUN_SHUTDOWN_LIMIT"
grep -F "the simulator ROW-DEVICE could not be shut down" "$dir/out" > /dev/null || fail "a failed shutdown is not named: $(cat "$dir/out")"
ok "a shutdown that hangs ends at ROW_RUN_SHUTDOWN_LIMIT, is named, and the status stays 124"
printf '#!/usr/bin/env bash\necho "xcrun $*" >> "%s/xcrun.log"\n' "$dir" > "$dir/bin/xcrun"  # the one that answers, again

printf 'export SETUP_START_CLOCK=%s\n' "$(clock)" > "$dir/short.sh"
: > "$dir/ghenv"
run 124 GITHUB_ENV="$dir/ghenv" ROW_TIMEOUT=0.02 INPUTS_ENV_FILE="$dir/short.sh" -- "$dir/hang.sh"
grep -E '^row: make test-x was ended at [0-9:]{8} UTC$' "$dir/out" > /dev/null || fail "the end of the target is not said: $(cat "$dir/out")"
grep -E '^ROW_TARGET_ENDED=[0-9]+$' "$dir/ghenv" > /dev/null || fail "the later steps get no end time: $(cat "$dir/ghenv")"
: > "$dir/ghenv"
run 0 GITHUB_ENV="$dir/ghenv" -- true
[ ! -s "$dir/ghenv" ] || fail "a row that ended in time set an end time: $(cat "$dir/ghenv")"
ok "a target ended at its limit says when and hands the time to the later steps; one that ended in time does not"

# The evidence of a lost page: the stub logs beside xcrun's calls, so the order shows.
printf '#!/usr/bin/env bash\necho "xcrun $*" >> "%s/xcrun.log"\n' "$dir" > "$dir/bin/xcrun"
printf '#!/usr/bin/env bash\necho "lost_page $*" >> "%s/xcrun.log"\n[ -z "${LOST_HANG:-}" ] || sleep 30\nexit "${LOST_EXIT:-0}"\n' "$dir" > "$dir/lost.sh"
simulator_row() {  # a row that began now, with a simulator
  printf 'export SETUP_START_CLOCK=%s\nexport IOS_SIMULATOR_EVIDENCE=/w/test-results\n' "$(clock)" > "$dir/sim.sh"
  : > "$dir/xcrun.log"
  echo 'export IOS_SIMULATOR_UDID=ROW-DEVICE' >> "$dir/sim.sh"
}
simulator_row
run 124 ROW_TIMEOUT=0.02 ROW_JOB_TIMEOUT=10 ROW_RUN_LOST_PAGE="$dir/lost.sh" INPUTS_ENV_FILE="$dir/sim.sh" -- "$dir/hang.sh"
[ "$(cat "$dir/xcrun.log")" = "lost_page save 108.000
xcrun simctl shutdown ROW-DEVICE" ] || fail "the evidence is not saved before the shutdown: $(cat "$dir/xcrun.log")"
simulator_row
run 124 ROW_TIMEOUT=0.02 ROW_JOB_TIMEOUT=4 ROW_RUN_LOST_PAGE="$dir/lost.sh" INPUTS_ENV_FILE="$dir/sim.sh" -- "$dir/hang.sh"
grep -E '^lost_page save 5[0-9][.][0-9]+$' "$dir/xcrun.log" > /dev/null || fail "the time of the evidence is not what the job has left: $(cat "$dir/xcrun.log")"
simulator_row
run 124 ROW_TIMEOUT=0.02 ROW_JOB_TIMEOUT=4 ROW_RUN_AFTER_LIMIT=150 ROW_RUN_LOST_PAGE="$dir/lost.sh" INPUTS_ENV_FILE="$dir/sim.sh" -- "$dir/hang.sh"
grep -E '^lost_page save 2[0-9][.][0-9]+$' "$dir/xcrun.log" > /dev/null || fail "ROW_RUN_AFTER_LIMIT is not kept back: $(cat "$dir/xcrun.log")"
ok "at the limit a row with a simulator saves the evidence before the shutdown, in the time the job has left"

simulator_row
start=$SECONDS
run 124 LOST_HANG=1 ROW_RUN_EVIDENCE_LIMIT=1 ROW_TIMEOUT=0.02 ROW_JOB_TIMEOUT=10 ROW_RUN_LOST_PAGE="$dir/lost.sh" INPUTS_ENV_FILE="$dir/sim.sh" -- "$dir/hang.sh"
[ $((SECONDS - start)) -lt 15 ] || fail "evidence that never ends ran past ROW_RUN_EVIDENCE_LIMIT"
grep -F 'xcrun simctl shutdown ROW-DEVICE' "$dir/xcrun.log" > /dev/null || fail "evidence that never ends kept the simulator up: $(cat "$dir/xcrun.log")"
simulator_row
run 124 LOST_EXIT=3 ROW_TIMEOUT=0.02 ROW_JOB_TIMEOUT=10 ROW_RUN_LOST_PAGE="$dir/lost.sh" INPUTS_ENV_FILE="$dir/sim.sh" -- "$dir/hang.sh"
grep -F 'xcrun simctl shutdown ROW-DEVICE' "$dir/xcrun.log" > /dev/null || fail "evidence that failed kept the simulator up: $(cat "$dir/xcrun.log")"
ok "the shutdown runs and the status stays 124 when the evidence never ends or fails"

simulator_row
run 124 ROW_TIMEOUT=0.02 ROW_RUN_LOST_PAGE="$dir/lost.sh" INPUTS_ENV_FILE="$dir/sim.sh" -- "$dir/hang.sh"
[ "$(cat "$dir/xcrun.log")" = "xcrun simctl shutdown ROW-DEVICE" ] || fail "a job with no time past its row took it for the evidence: $(cat "$dir/xcrun.log")"
grep -F "give it job_timeout_minutes" "$dir/out" > /dev/null || fail "a job with no time for the evidence does not say so: $(cat "$dir/out")"
simulator_row
run 0 ROW_RUN_LOST_PAGE="$dir/lost.sh" INPUTS_ENV_FILE="$dir/sim.sh" -- true
[ ! -s "$dir/xcrun.log" ] || fail "a row that ended in time saved evidence: $(cat "$dir/xcrun.log")"
printf 'export SETUP_START_CLOCK=%s\n' "$(clock)" > "$dir/short.sh"
run 124 ROW_TIMEOUT=0.02 ROW_JOB_TIMEOUT=10 ROW_RUN_LOST_PAGE="$dir/lost.sh" INPUTS_ENV_FILE="$dir/short.sh" -- "$dir/hang.sh"
if grep -F lost_page "$dir/xcrun.log" > /dev/null; then fail "a row with no iOS simulator saved evidence: $(cat "$dir/xcrun.log")"; fi
ok "a job with no time past its row says so, and a row that ended in time or has no simulator saves nothing"

echo "row_limit_test: all cases pass"
