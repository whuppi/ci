#!/usr/bin/env bash
# Proves start_clock.sh offline: the run's env file gets one export line with
# setup's start clock, a number near the clock now, appended after what a
# capability wrote earlier; a missing RUNNER_TEMP fails. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/temp"
printf 'export FAT_VOLUME_PATH=%q\n' '/tmp/a' > "$dir/temp/run-env.sh"
before="$(perl -MTime::HiRes=time -e 'printf "%.3f\n", time')"
RUNNER_TEMP="$dir/temp" bash "$here/start_clock.sh"
after="$(perl -MTime::HiRes=time -e 'printf "%.3f\n", time')"

[ "$(wc -l < "$dir/temp/run-env.sh" | tr -d ' ')" = 2 ] || fail "not two lines: $(cat "$dir/temp/run-env.sh")"
ok "the line is appended after the capability's line"

grep -Fx 'export FAT_VOLUME_PATH=/tmp/a' "$dir/temp/run-env.sh" > /dev/null || fail "the capability's line was lost"
ok "a line a capability wrote stays in the file"

clock="$(sed -n 's/^export SETUP_START_CLOCK=//p' "$dir/temp/run-env.sh")"
case "$clock" in
  ''|*[!0-9.]*) fail "the clock is not a number: '$clock'" ;;
esac
awk -v c="$clock" -v b="$before" -v a="$after" 'BEGIN { exit !(c >= b && c <= a) }' || fail "the clock $clock is not between $before and $after"
ok "the clock is the time the step ran"

rm -rf "$dir/temp"; mkdir -p "$dir/temp"
RUNNER_TEMP="$dir/temp" bash "$here/start_clock.sh"
[ -s "$dir/temp/run-env.sh" ] || fail "a new file was not made"
ok "a missing file is made"

if env -u RUNNER_TEMP bash "$here/start_clock.sh" 2>/dev/null; then fail "no RUNNER_TEMP: the script did not fail"; fi
ok "a missing RUNNER_TEMP fails"
echo "start_clock_test: all cases pass"
