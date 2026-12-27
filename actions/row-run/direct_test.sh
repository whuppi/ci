#!/usr/bin/env bash
# Proves direct.sh offline: it builds the same command words as the step did,
# for each combination of the virtual display and the launch watchdog, and
# passes the run script's exit code on. Stubs stand in for xvfb-run, the
# watchdog and the run script; each prints its own name and what it was given,
# then hands on to the command after it. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"
# A target ended at its limit shuts simulators down on a runner: no test reaches
# this machine's own.
mkdir -p "$dir/noxcrun"
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/noxcrun/xcrun"
chmod +x "$dir/noxcrun/xcrun"
export PATH="$dir/noxcrun:$PATH"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# setup_env <file> <seconds ago>: an env file holding setup's start clock, that long before now.
setup_env() {
  printf 'export SETUP_START_CLOCK=%s\n' "$(perl -MTime::HiRes=time -e 'printf "%.3f\n", time - shift' "$2")" > "$1"
}
setup_env "$dir/setup-env.sh" 0

printf '#!/usr/bin/env bash\necho "xvfb-run $*"\nexec "$@"\n' > "$dir/bin/xvfb-run"
printf '#!/usr/bin/env bash\necho "watchdog $*"\nexec "$@"\n' > "$dir/watchdog.sh"
printf '#!/usr/bin/env bash\necho "run $*"\nexit "${RUN_EXIT:-0}"\n' > "$dir/make-run.sh"
printf '#!/usr/bin/env bash\nsleep 30\n' > "$dir/hang.sh"
chmod +x "$dir/bin/xvfb-run" "$dir/watchdog.sh" "$dir/make-run.sh" "$dir/hang.sh"

# The row's time: five minutes, no reserve, setup's clock just now, unless a case says otherwise.
direct() { # direct <headless> <watchdog> [VAR=value...]: output in $dir/out
  local headless="$1" watchdog="$2" got=0
  shift 2
  env PATH="$dir/bin:$PATH" RUN_SCRIPT="$dir/make-run.sh" ROW_HEADLESS_DISPLAY="$headless" \
    INPUTS_LAUNCH_WATCHDOG="$watchdog" ROW_MAKE=test-x ROW_TIMEOUT=5 ROW_RUN_RESERVE_LIMIT=0 \
    INPUTS_ENV_FILE="$dir/setup-env.sh" "$@" bash "$here/direct.sh" > "$dir/out" 2>&1 || got=$?
  echo "$got" > "$dir/code"
}
expect() { # expect <name> <expected output>
  local want="$dir/want"
  printf '%s\n' "$2" > "$want"
  # row_limit.sh's line that says the target's time is its own test's matter.
  grep -v '^row: make ' "$dir/out" > "$dir/seen" || true
  cmp -s "$dir/seen" "$want" || { diff "$want" "$dir/seen" >&2 || true; fail "$1"; }
  ok "$1"
}

direct false ""
expect "neither: the run script and the target" "run test-x"
direct true ""
expect "headless display: xvfb-run in front" "xvfb-run $dir/make-run.sh test-x
run test-x"
direct false "$dir/watchdog.sh"
expect "launch watchdog: bash <watchdog> in front" "watchdog $dir/make-run.sh test-x
run test-x"
direct true "$dir/watchdog.sh"
expect "both: xvfb-run, then bash <watchdog>, then the run script" "xvfb-run bash $dir/watchdog.sh $dir/make-run.sh test-x
watchdog $dir/make-run.sh test-x
run test-x"
direct "" ""
expect "an empty display switch counts as off" "run test-x"

# A machine with no xvfb-run: the row is told what to change and nothing runs.
mkdir -p "$dir/bare"
for tool in bash env cat; do ln -s "$(command -v "$tool")" "$dir/bare/$tool"; done
direct true "" PATH="$dir/bare"
[ "$(cat "$dir/code")" = 1 ] || fail "a display on a machine with no xvfb-run exited $(cat "$dir/code"), expected 1"
grep -F "::error::run: the row asks for headless-display and this machine has no xvfb-run" "$dir/out" > /dev/null || fail "no message: $(cat "$dir/out")"
grep -F "run test-x" "$dir/out" > /dev/null && fail "the target ran without a display"
ok "a display on a machine with no xvfb-run fails with what to change, and nothing runs"

direct false "" RUN_EXIT=5
[ "$(cat "$dir/code")" = 5 ] || fail "the run script's exit code 5 was not passed on"
ok "the run script's exit code is passed on"

grep -F '"${RUN_SCRIPT:-/tmp/make-run.sh}"' "$here/direct.sh" >/dev/null || fail "the default run script is not /tmp/make-run.sh"
ok "the default run script is /tmp/make-run.sh"

# The row's time. A refusal happens before the target runs, and names what is missing.
refused() { # refused <name> <expected message>
  [ "$(cat "$dir/code")" = 1 ] || fail "$1: exited $(cat "$dir/code"), expected 1"
  grep -F "$2" "$dir/out" > /dev/null || fail "$1: no message '$2': $(cat "$dir/out")"
  grep -F "run test-x" "$dir/out" > /dev/null && fail "$1: the target ran"
  ok "$1"
}

direct false "" ROW_TIMEOUT=
refused "no timeout on the row: refused, and the key is named" "row: the row has no 'timeout_minutes' key"

setup_env "$dir/old-env.sh" 3600
direct false "" INPUTS_ENV_FILE="$dir/old-env.sh"
refused "setup used the whole limit: refused at once" "setup used the row's 5-minute timeout before the make target could start"

direct false "" INPUTS_ENV_FILE="$dir/no-clock.sh"
refused "no setup clock in the env file: refused" "setup's start clock is not in the run's env file"

# A target that never ends: a row of 0.02 minutes is 1.2 seconds, from a clock taken now.
setup_env "$dir/fresh-env.sh" 0
direct false "" RUN_SCRIPT="$dir/hang.sh" ROW_TIMEOUT=0.02 INPUTS_ENV_FILE="$dir/fresh-env.sh"
[ "$(cat "$dir/code")" = 124 ] || fail "a target that never ends exited $(cat "$dir/code"), expected 124"
grep -F "row make test-x: '$dir/hang.sh test-x' did not end in" "$dir/out" > /dev/null || fail "no line naming the hung target: $(cat "$dir/out")"
ok "a target that never ends is ended with 124 and a line that names it"

# The reserve comes off the row's time: five minutes less a reserve of 60 seconds is still a run.
direct false "" ROW_RUN_RESERVE_LIMIT=60
[ "$(cat "$dir/code")" = 0 ] || fail "a reserve inside the limit refused the run: $(cat "$dir/out")"
ok "a reserve inside the row's time leaves the target its run"

echo "direct_test: all cases pass"
