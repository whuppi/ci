#!/usr/bin/env bash
# Proves pods_cache.sh offline.
#
# check: each target with a Podfile.lock passes; a target with no lock fails and
# names what to change; a target that is not ios or macos fails, naming the two.
# hit: the answer of the cache step that ran becomes the result cache-hit, and no
# result is written when no cache step answered. Without RESULT_FILE nothing is
# written at all.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/proj/example/macos" "$dir/proj/example/ios"
printf 'PODS:\n  file_selector_macos (0.9.5+2)\n' > "$dir/proj/example/macos/Podfile.lock"
printf 'PODS:\n  file_selector_ios (0.5.3+5)\n' > "$dir/proj/example/ios/Podfile.lock"

# run <expected exit> <phase> [VAR=value...]: INPUTS_TARGET defaults to macos and
# the project folder to the tree above; INPUTS_* given here win.
run() {
  local want="$1" phase="$2" got=0
  shift 2
  : > "$dir/result"
  env -i PATH="$PATH" PODS_CACHE_PROJECTS="$dir/proj" RESULT_FILE="$dir/result" \
    INPUTS_TARGET=macos INPUTS_CACHE_HIT= "$@" \
    bash "$here/pods_cache.sh" "$phase" > "$dir/out" 2> "$dir/err" || got=$?
  [ "$got" = "$want" ] || { cat "$dir/err" >&2; fail "$phase: exit $got, expected $want"; }
}

run 0 check
grep -F "Podfile.lock is there" "$dir/out" > /dev/null || fail "no line naming the key: $(cat "$dir/out")"
ok "macos with a lock passes, and the line says the archive is keyed on it"

run 0 check INPUTS_TARGET=ios
grep -F "example/ios/Podfile.lock is there" "$dir/out" > /dev/null || fail "ios: $(cat "$dir/out")"
ok "each target with a lock of its own passes, and names its own folder"

mkdir -p "$dir/bare/example/macos"
run 1 check PODS_CACHE_PROJECTS="$dir/bare"
grep -F "::error::pods-cache: no Podfile.lock at example/macos" "$dir/err" > /dev/null ||
  fail "an app with no lock was not refused: $(cat "$dir/err")"
grep -F "flutter build macos" "$dir/err" > /dev/null || fail "the error does not name the command that makes the lock"
grep -F "take pods-cache off this row" "$dir/err" > /dev/null || fail "the error does not name the row to change"
ok "an app whose pods were never resolved is refused, with the command and the row"

for bad in '' windows MacOS; do
  run 1 check INPUTS_TARGET="$bad"
  grep -F "the targets are ios and macos" "$dir/err" > /dev/null || fail "target '$bad': $(cat "$dir/err")"
done
ok "a target that is not ios or macos is refused, naming the two"

run 0 hit INPUTS_CACHE_HIT=true
[ "$(cat "$dir/result")" = "cache-hit=true" ] || fail "the hit gave: $(cat "$dir/result")"
run 0 hit INPUTS_CACHE_HIT=false
[ "$(cat "$dir/result")" = "cache-hit=false" ] || fail "the miss gave: $(cat "$dir/result")"
run 0 hit INPUTS_CACHE_HIT=
[ ! -s "$dir/result" ] || fail "nothing answered, and a result was written: $(cat "$dir/result")"
ok "the cache step's answer becomes the cache-hit result, and an empty answer writes none"

run 0 hit RESULT_FILE= INPUTS_CACHE_HIT=true
[ ! -s "$dir/result" ] || fail "a result was written with RESULT_FILE empty: $(cat "$dir/result")"
ok "without RESULT_FILE nothing is written"

printf '%s\n' 'usage: pods_cache.sh check|hit' > "$dir/want"
run 2 no-such-phase
[ "$(cat "$dir/err")" = "$(cat "$dir/want")" ] || fail "the usage line: $(cat "$dir/err")"
ok "an unknown phase prints the usage and exits 2"

echo "pods_cache_test: all cases pass"
