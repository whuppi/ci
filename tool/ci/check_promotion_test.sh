#!/usr/bin/env bash
# Proves check_promotion.sh offline. Each case is one BASE/HEAD pair and the
# expected exit. Covers: dev → prod passes; a hotfix branch → prod passes;
# another branch → prod fails; prod → dev fails; the two directions of an
# ordinary lane pass; a branch that only begins like a hotfix one
# (hotfixx) fails → prod; empty values are an ordinary pair and pass. Run by
# `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# check <base> <head> <expected status>
check() {
  status=0
  BASE="$1" HEAD="$2" bash "$here/check_promotion.sh" > "$dir/out" 2>&1 || status=$?
  [ "$status" = "$3" ] || fail "'$2 → $1' exited $status, expected $3: $(cat "$dir/out")"
}

check prod dev 0
grep -F "✓ Valid promotion path: dev → prod" "$dir/out" > /dev/null || fail "no success line: $(cat "$dir/out")"
check prod hotfix/crash 0
check prod release/2.0 1
grep -F "::error::prod only accepts PRs from dev or hotfix/* branches. Got: release/2.0 → prod" "$dir/out" > /dev/null || fail "no prod error: $(cat "$dir/out")"
check dev prod 1
grep -F "::error::dev does not accept PRs from prod. Got: prod → dev" "$dir/out" > /dev/null || fail "no dev error: $(cat "$dir/out")"
check dev feature 0
check main dev 0
check prod hotfixx 1
ok "dev and hotfix/* reach prod, prod never reaches dev, other pairs pass, and hotfixx is not a hotfix"

check "" "" 0
ok "empty values pass as an ordinary pair"

echo "check_promotion_test: all cases pass"
