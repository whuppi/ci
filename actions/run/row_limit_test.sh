#!/usr/bin/env bash
# Proves row_limit.sh offline: a command runs and its status is its own; a row with
# no timeout, a run with no setup clock, and a row whose setup used all its time are
# refused before the command runs; a command that outlasts the row's time ends with
# 124 and a line naming the target. Run by `make test-tools`.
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

# run <expected exit> [VAR=value...] -- <command>: output in $dir/out.
run() {
  local want="$1" got=0
  shift
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  env -i PATH="$PATH" ROW_MAKE=test-x ROW_TIMEOUT=5 RUN_RESERVE_LIMIT=0 INPUTS_ENV_FILE="$dir/fresh.sh" \
    ${envs[@]+"${envs[@]}"} bash "$here/row_limit.sh" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want"; }
}

run 0 -- true
ok "a command that succeeds passes 0 through"

run 4 STATUS=4 -- "$dir/cmd.sh"
ok "a command's own status is passed through"

run 1 ROW_TIMEOUT= -- true
grep -F "row: the row has no 'timeout' key" "$dir/out" >/dev/null || fail "no timeout: no message"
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

echo "row_limit_test: all cases pass"
