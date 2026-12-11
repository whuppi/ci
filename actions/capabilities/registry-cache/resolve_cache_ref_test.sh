#!/usr/bin/env bash
# Proves resolve_cache_ref.sh offline. Every expected value below is written out in full:
# a tag is the cache's identity on the registry, and a character that moves
# makes every existing archive unreachable, so the test pins each one against
# the value the capability produced before its logic became a script. Covers:
#   the default package (<repo>/cache, lowercased) and an explicit one
#   the tag format prefix and the replacement of characters outside
#   [A-Za-z0-9_.-], with the warning that names the input
#   a fallback tag, and none
#   the 128-character limit and a leading dot or dash
#   the state file name, under RUNNER_TEMP
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# run <package> <name> <key> <fallback>: runs resolve_cache_ref.sh; result in $dir/result,
# printed lines in $dir/out.
run() {
  rm -f "$dir/result"
  env INPUTS_REGISTRY=ghcr.io INPUTS_PACKAGE="$1" REPO="Whuppi/CI" INPUTS_NAME="$2" INPUTS_KEY="$3" INPUTS_FALLBACK="$4" \
    RUNNER_TEMP=/tmp/rt RESULT_FILE="$dir/result" \
    bash "$here/resolve_cache_ref.sh" > "$dir/out" 2>&1 || { cat "$dir/out" >&2; fail "exit status for $2/$3"; }
}

# same <file> <expected text>: the file holds exactly the text.
same() {
  if [ "$(cat "$1")" != "$2" ]; then
    echo "--- expected" >&2; printf '%s\n' "$2" >&2; echo "--- got" >&2; cat "$1" >&2
    fail "$1 differs"
  fi
}

run "" gradle Linux-X64-abc123 Linux-X64-latest
same "$dir/result" "ref=ghcr.io/whuppi/ci/cache:v2-gradle-Linux-X64-abc123
fallback_ref=ghcr.io/whuppi/ci/cache:v2-gradle-Linux-X64-latest
state=/tmp/rt/registry-cache/gradle.hit"
same "$dir/out" "ref: ghcr.io/whuppi/ci/cache:v2-gradle-Linux-X64-abc123"
ok "default package is the lowercased <repo>/cache; the tag carries the format 2, the family and the key"

run "" "fvm sdk" "-weird/key:1" ""
same "$dir/result" "ref=ghcr.io/whuppi/ci/cache:v2-fvm-sdk--weird-key-1
fallback_ref=
state=/tmp/rt/registry-cache/fvm_sdk.hit"
same "$dir/out" "::warning::registry-cache: INPUTS_NAME contains characters outside [A-Za-z0-9_.-]; they become '-'
::warning::registry-cache: INPUTS_KEY contains characters outside [A-Za-z0-9_.-]; they become '-'
ref: ghcr.io/whuppi/ci/cache:v2-fvm-sdk--weird-key-1"
ok "characters outside the tag set become '-', each input that held one is named, no fallback leaves the line empty, the state name keeps only letters and digits"

run "Other/Pkg/Path" avd "API 34/x86_64.1" "fb key"
same "$dir/result" "ref=ghcr.io/other/pkg/path:v2-avd-API-34-x86_64.1
fallback_ref=ghcr.io/other/pkg/path:v2-avd-fb-key
state=/tmp/rt/registry-cache/avd.hit"
same "$dir/out" "::warning::registry-cache: INPUTS_KEY contains characters outside [A-Za-z0-9_.-]; they become '-'
::warning::registry-cache: INPUTS_FALLBACK contains characters outside [A-Za-z0-9_.-]; they become '-'
ref: ghcr.io/other/pkg/path:v2-avd-API-34-x86_64.1"
ok "an explicit package path is lowercased and used as given"

run "" rust-target-v3 engine-Linux-X64-aaaa-bbbb-ffff engine-Linux-X64-latest
same "$dir/result" "ref=ghcr.io/whuppi/ci/cache:v2-rust-target-v3-engine-Linux-X64-aaaa-bbbb-ffff
fallback_ref=ghcr.io/whuppi/ci/cache:v2-rust-target-v3-engine-Linux-X64-latest
state=/tmp/rt/registry-cache/rust_target_v3.hit"
ok "the rust capability's archive name and key give the tags they gave before"

long=$(printf 'k%.0s' $(seq 1 200))
run "" gradle "$long" ""
tag=$(sed -n 1p "$dir/result")
tag="${tag#ref=ghcr.io/whuppi/ci/cache:}"
[ "${#tag}" = 128 ] || fail "a long key's tag has ${#tag} characters, expected 128"
ok "a tag is cut at 128 characters"

run "" ".x" "-y" ""
same "$dir/result" "ref=ghcr.io/whuppi/ci/cache:v2-.x--y
fallback_ref=
state=/tmp/rt/registry-cache/_x.hit"
ok "the format prefix keeps a leading dot or dash of the family or key from starting the tag"

env INPUTS_REGISTRY=ghcr.io INPUTS_PACKAGE="" REPO="Whuppi/CI" INPUTS_NAME=n INPUTS_KEY=k INPUTS_FALLBACK="" RUNNER_TEMP=/tmp/rt bash "$here/resolve_cache_ref.sh" > "$dir/out" 2>&1 || fail "run without a result file"
ok "without RESULT_FILE the script still prints and exits 0"
echo "resolve_cache_ref_test: all cases pass"
