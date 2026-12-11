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

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

printf '#!/usr/bin/env bash\necho "xvfb-run $*"\nexec "$@"\n' > "$dir/bin/xvfb-run"
printf '#!/usr/bin/env bash\necho "watchdog $*"\nexec "$@"\n' > "$dir/watchdog.sh"
printf '#!/usr/bin/env bash\necho "run $*"\nexit "${RUN_EXIT:-0}"\n' > "$dir/make-run.sh"
chmod +x "$dir/bin/xvfb-run" "$dir/watchdog.sh" "$dir/make-run.sh"

direct() { # direct <headless> <watchdog> [VAR=value...]: output in $dir/out
  local headless="$1" watchdog="$2" got=0
  shift 2
  env PATH="$dir/bin:$PATH" RUN_SCRIPT="$dir/make-run.sh" ROW_HEADLESS_DISPLAY="$headless" \
    INPUTS_LAUNCH_WATCHDOG="$watchdog" ROW_MAKE=test-x "$@" bash "$here/direct.sh" > "$dir/out" 2>&1 || got=$?
  echo "$got" > "$dir/code"
}
expect() { # expect <name> <expected output>
  local want="$dir/want"
  printf '%s\n' "$2" > "$want"
  cmp -s "$dir/out" "$want" || { diff "$want" "$dir/out" >&2 || true; fail "$1"; }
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

echo "direct_test: all cases pass"
