#!/usr/bin/env bash
# Proves check_registry_cache.sh offline, on folders made by hand.
#
# The check decides one thing per phase of the round trip. Exact: a hit with
# the marker and the recorded bytes passes and removes the folder; a miss, a
# missing marker or other bytes fail, each with its own words. Fallback: a miss
# with the marker passes; a hit or a missing marker fails. A mode that does not
# exist fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# fresh: a restored folder that matches its recorded SHA-256.
fresh() {
  rm -rf "$dir/cache"
  bash "$here/make_cache_fixture.sh" "$dir/cache" "$dir/expected.sha" > /dev/null
}

# run <mode> <hit>: sets $status; output in $dir/out, $dir/err.
run() {
  status=0
  REGISTRY_CACHE_HIT="$2" REGISTRY_CACHE_DIR="$dir/cache" REGISTRY_CACHE_SHA_FILE="$dir/expected.sha" \
    bash "$here/check_registry_cache.sh" "$1" > "$dir/out" 2> "$dir/err" || status=$?
}

expect_error() {  # <case> <words the error must hold>
  [ "$status" = 1 ] || fail "$1 exited $status, expected 1"
  grep -F "::error::registry-cache: $2" "$dir/err" > /dev/null || fail "$1: the error lacks '$2': $(cat "$dir/err")"
}

fresh
run exact true
[ "$status" = 0 ] || fail "a good exact restore exited $status: $(cat "$dir/err")"
grep -F "exact round-trip OK" "$dir/out" > /dev/null || fail "no success line: $(cat "$dir/out")"
[ ! -e "$dir/cache" ] || fail "the folder was not removed after the exact check"
ok "an exact hit with the recorded bytes passes and removes the folder"

fresh
run exact false
expect_error "an exact miss" "the exact restore must report cache-hit true, it reported 'false'"
ok "an exact restore that reports a miss fails"

fresh
rm "$dir/cache/marker.txt"
run exact true
expect_error "no marker" "marker.txt did not come back"
ok "an exact restore without the marker fails"

fresh
printf 'x' >> "$dir/cache/nested/blob.bin"
run exact true
expect_error "other bytes" "nested/blob.bin came back with SHA-256"
ok "an exact restore with other bytes fails, naming both sums"

fresh
run fallback false
[ "$status" = 0 ] || fail "a good fallback exited $status: $(cat "$dir/err")"
[ -d "$dir/cache" ] || fail "the fallback check removed the folder"
ok "a fallback that is not an exact hit, with the marker, passes"

fresh
run fallback true
expect_error "a fallback hit" "the fallback restore must not report an exact hit, it reported 'true'"
ok "a fallback that reports an exact hit fails"

fresh
rm "$dir/cache/marker.txt"
run fallback false
expect_error "fallback no marker" "marker.txt did not come back"
ok "a fallback without the marker fails"

run sideways false
expect_error "an unknown mode" "unknown mode 'sideways'"
ok "an unknown mode fails"

echo "check_registry_cache_test: all cases pass"
