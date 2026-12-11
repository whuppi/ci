#!/usr/bin/env bash
# Tests: list_parts.sh
# Proves, offline, that list_parts.sh prints the distinct parts of the lines of
# one runner image as a JSON array of numbers in rising order (a part 10 after a
# part 9, not after a part 1), to standard output and as `parts=<json>` to
# RESULT_FILE; that other images' lines are not counted; that an image with no
# line prints []; that an image the capability does not know is refused; and
# that the real runtimes.txt gives the parts its own lines name.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/list_parts.sh"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

table="$dir/runtimes.txt"
{
  echo "# a test table"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 15.5 package macos-15 base 'iPhone 13' 10
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 16.0 download macos-15 pair-wise 'iPhone 14' 2
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 16.1 download macos-15 pair-wise 'iPhone 14' 2
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 17.0 download macos-15 pair-wise 'iPhone 15' 9
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 26.4 download macos-26 pair-wise 'iPhone 17' 4
} > "$table"

# run <image>: sets $status; standard output is in $dir/out, the result file in
# $dir/result.
run() {
  status=0
  : > "$dir/result"
  env IOS_SIMULATOR_TABLE="${TABLE:-$table}" INPUTS_IMAGE="$1" RESULT_FILE="$dir/result" \
    bash "$script" > "$dir/out" 2> "$dir/err" || status=$?
}

run macos-15
[ "$status" = 0 ] || { cat "$dir/err" >&2; fail "macos-15 exited $status"; }
[ "$(cat "$dir/out")" = "[2,9,10]" ] || fail "macos-15 printed '$(cat "$dir/out")', want [2,9,10]"
[ "$(cat "$dir/result")" = "parts=[2,9,10]" ] || fail "the result file holds '$(cat "$dir/result")', want parts=[2,9,10]"
ok "the parts of an image are printed once each, in number order, to standard output and the result file"

run macos-26
[ "$(cat "$dir/out")" = "[4]" ] && [ "$(cat "$dir/result")" = "parts=[4]" ] || fail "macos-26 printed '$(cat "$dir/out")'"
ok "another image's lines are not counted"

TABLE="$dir/empty.txt"
echo "# no lines" > "$TABLE"
run macos-15
[ "$status" = 0 ] && [ "$(cat "$dir/out")" = "[]" ] || fail "a table with no line printed '$(cat "$dir/out")', exit $status"
unset TABLE
ok "an image with no line prints []"

run macos-14
[ "$status" = 1 ] || fail "an unknown image exited $status, expected 1"
grep -F "expected macos-15 or macos-26" "$dir/err" > /dev/null || fail "the refusal does not say what is accepted: $(cat "$dir/err")"
ok "an image that is not macos-15 or macos-26 is refused"

status=0
env IOS_SIMULATOR_TABLE="$table" INPUTS_IMAGE=macos-15 bash "$script" > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 0 ] && [ "$(cat "$dir/out")" = "[2,9,10]" ] || fail "with RESULT_FILE unset: exit $status, '$(cat "$dir/out")'"
ok "with no RESULT_FILE only standard output is written"

want="$(awk -F'\t' '$0 !~ /^#/ && NF { print $6 }' "$here/runtimes.txt" | sort -n -u | paste -sd, -)"
status=0
env INPUTS_IMAGE=macos-15 bash "$script" > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 0 ] && [ "$(cat "$dir/out")" = "[$want]" ] || fail "the real table printed '$(cat "$dir/out")', want [$want]"
ok "the real runtimes.txt gives [$want]"

echo "list_parts_test: all cases pass"
