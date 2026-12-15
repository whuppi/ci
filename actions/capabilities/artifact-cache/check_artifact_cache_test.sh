#!/usr/bin/env bash
# Proves check_artifact_cache.sh offline, on files made by hand.
#
# The check decides one thing: the artifact was built by the target and not
# restored. Covers: built (no hit, or an empty cache-hit) with the right words
# passes; a hit fails even with the right words; another content fails and
# names both; a missing artifact fails; a missing variable fails with what to do.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

echo built > "$dir/artifact.txt"

# run <VAR=value>...: sets $status; output in $dir/out, $dir/err.
run() {
  status=0
  env -i PATH="$PATH" ARTIFACT_CACHE_FILE="$dir/artifact.txt" ARTIFACT_CACHE_CONTENT=built "$@" \
    bash "$here/check_artifact_cache.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

expect_error() {  # <case> <words the error must hold>
  [ "$status" = 1 ] || fail "$1 exited $status, expected 1"
  grep -F "::error::artifact-cache: $2" "$dir/err" > /dev/null || fail "$1: the error lacks '$2': $(cat "$dir/err")"
}

run ARTIFACT_CACHE_CACHE_HIT=false
[ "$status" = 0 ] || fail "a built artifact exited $status: $(cat "$dir/err")"
ok "an artifact built by the target passes"

run ARTIFACT_CACHE_CACHE_HIT=
[ "$status" = 0 ] || fail "an empty cache-hit exited $status: $(cat "$dir/err")"
ok "an empty cache-hit (a read-only restore that missed) passes"

run ARTIFACT_CACHE_CACHE_HIT=true
expect_error "a restored artifact" "the artifact was restored (cache-hit true)"
ok "a restored artifact fails"

run ARTIFACT_CACHE_CACHE_HIT=false ARTIFACT_CACHE_CONTENT=rebuilt
expect_error "other content" "$dir/artifact.txt holds 'built', the make target writes 'rebuilt'"
ok "other content fails, naming both"

run ARTIFACT_CACHE_CACHE_HIT=false ARTIFACT_CACHE_FILE="$dir/none.txt"
expect_error "a missing artifact" "$dir/none.txt does not exist"
ok "a missing artifact fails"

run ARTIFACT_CACHE_CACHE_HIT=false ARTIFACT_CACHE_FILE=
expect_error "no file named" "ARTIFACT_CACHE_FILE is not set"
ok "no ARTIFACT_CACHE_FILE fails with what to do"

echo "check_artifact_cache_test: all cases pass"
