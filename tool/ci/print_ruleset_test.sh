#!/usr/bin/env bash
# Tests of print_ruleset.sh offline: a fixture repository, the JSON it prints
# for two branches read field by field, and its refusals. Needs yq and jq.
# Run by `make test-tools`.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

repo="$dir/repo"
mkdir -p "$repo/.github/workflows" "$repo/.whuppi-ci/.github/workflows"
cat > "$repo/.whuppi-ci/.github/workflows/pr-checks.yml" <<'EOF'
name: PR Checks
on:
  workflow_call:
jobs:
  conventional-commit:
    name: Conventional Commit
    steps:
      - run: echo one
EOF
cat > "$repo/.github/workflows/ci.yml" <<'EOF'
name: CI
on:
  pull_request:
jobs:
  full:
    name: "gate: Full Test"
    steps:
      - run: echo full
  gate-ci:
    name: "gate: CI"
    steps:
      - run: echo gate
  checks:
    uses: whuppi/ci/.github/workflows/pr-checks.yml@v9.0.3
EOF
export PR_CHECKS="$repo/.whuppi-ci/.github/workflows/pr-checks.yml"

out="$(bash "$here/print_ruleset.sh" "$repo" dev prod)" || fail "the printer exits non-zero"
jq -e . <<< "$out" > /dev/null || fail "the printer prints no JSON: $out"

[ "$(jq -r '.target' <<< "$out")" = branch ] || fail "target is not branch"
[ "$(jq -r '.enforcement' <<< "$out")" = active ] || fail "enforcement is not active"
[ "$(jq -c '.conditions.ref_name.include' <<< "$out")" = '["refs/heads/dev","refs/heads/prod"]' ] \
  || fail "the branches are not dev and prod: $(jq -c '.conditions' <<< "$out")"
ok "the ruleset names the two branches by ref, and is active on branches"

[ "$(jq -r '[.rules[] | select(.type == "required_status_checks")] | length' <<< "$out")" = 1 ] \
  || fail "the ruleset holds no single required_status_checks rule"
contexts="$(jq -r '.rules[0].parameters.required_status_checks[].context' <<< "$out")"
[ "$(LC_ALL=C sort <<< "$contexts")" = "$(bash "$here/required_checks.sh" "$repo")" ] \
  || fail "the contexts are not the computed names: $contexts"
ok "the required checks are the computed names, one context each"

status=0
bash "$here/print_ruleset.sh" "$repo" > /dev/null 2> "$dir/err" || status=$?
[ "$status" = 1 ] || fail "no branch exits $status, expected 1"
grep -F "usage: print_ruleset.sh" "$dir/err" > /dev/null || fail "no usage line: $(cat "$dir/err")"
ok "no branch is refused with the usage line"

empty="$dir/empty"
mkdir -p "$empty/.github/workflows"
status=0
bash "$here/print_ruleset.sh" "$empty" dev > /dev/null 2> "$dir/err" || status=$?
[ "$status" = 1 ] || fail "a tree with no check exits $status, expected 1"
grep -F "computes no required check" "$dir/err" > /dev/null || fail "no refusal line: $(cat "$dir/err")"
ok "a tree with no computed check is refused"

echo "print_ruleset_test: all cases pass"
