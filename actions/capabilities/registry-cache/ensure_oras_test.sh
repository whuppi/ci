#!/usr/bin/env bash
# Proves ensure_oras.sh offline: an install that works says so, and one that fails is a warning with
# status 0 and no error annotation.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

run() {  # <the installer's text>
  printf '%s\n' "$1" > "$dir/install.sh"
  rm -f "$dir/result"
  RUNNER_TEMP="$dir" RESULT_FILE="$dir/result" REGISTRY_CACHE_INSTALL="$dir/install.sh" \
    bash "$here/ensure_oras.sh" > "$dir/out" 2>&1 || fail "exit $?: $(cat "$dir/out")"
}

run 'echo "oras is here"'
[ "$(cat "$dir/result")" = "available=true" ] || fail "the result is $(cat "$dir/result")"
ok "an install that works makes oras available"

run 'echo "::error::registry-cache: no download" >&2; exit 1'
[ "$(cat "$dir/result")" = "available=false" ] || fail "the result is $(cat "$dir/result")"
grep -F '::warning::registry-cache: oras could not be installed' "$dir/out" > /dev/null || fail "no warning: $(cat "$dir/out")"
grep -F 'no download' "$dir/out" > /dev/null || fail "the reason is lost"
if grep '^::error::' "$dir/out" > /dev/null; then fail "a green step has an error annotation"; fi
ok "an install that fails is a warning, and the step goes on"

echo "ensure_oras_test: all cases pass"
