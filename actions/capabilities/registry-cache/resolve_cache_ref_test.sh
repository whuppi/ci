#!/usr/bin/env bash
# Proves resolve_cache_ref.sh offline: the slot is the tag as it is written, the package is lower
# case, and a slot that breaks a rule is an error that writes nothing.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

run() {  # <expected exit> <package> <slot>
  local got=0
  rm -f "$dir/result"
  env INPUTS_REGISTRY=ghcr.io INPUTS_PACKAGE="$2" REPO="Whuppi/CI" INPUTS_SLOT="$3" RUNNER_TEMP=/tmp/rt \
    RESULT_FILE="$dir/result" bash "$here/resolve_cache_ref.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$1" ] || fail "slot '$3': exit $got, wanted $1: $(cat "$dir/out")"
}

run 0 "" avd-macos-x64-api37.0-google_apis
[ "$(cat "$dir/result")" = "ref=ghcr.io/whuppi/ci/cache:avd-macos-x64-api37.0-google_apis
package=whuppi/ci/cache
state=/tmp/rt/registry-cache/avd-macos-x64-api37.0-google_apis.state" ] || fail "the result is $(cat "$dir/result")"
run 0 Other/Pkg/Path gradle-linux-x64
grep -Fx 'ref=ghcr.io/other/pkg/path:gradle-linux-x64' "$dir/result" > /dev/null || fail "the package path: $(cat "$dir/result")"
ok "the tag is the slot, and the package is lower case"

long="$(printf 'k%.0s' $(seq 1 100))"
run 0 "" "$long"
for bad in "" Gradle-linux "a b" a/b "a:b" -a .a "${long}k"; do
  run 1 "" "$bad"
  grep -F "::error::registry-cache: slot '$bad'" "$dir/out" > /dev/null || fail "slot '$bad': $(cat "$dir/out")"
  [ ! -e "$dir/result" ] || fail "slot '$bad' wrote a result"
done
ok "100 characters pass; an empty slot, an upper-case letter, another character, a leading dot or dash and 101 characters are refused"

echo "resolve_cache_ref_test: all cases pass"
