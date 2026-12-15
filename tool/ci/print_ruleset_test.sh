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
mkdir -p "$repo/.github/workflows" "$repo/.ci-tool/.github/workflows"
cat > "$repo/.ci-tool/.github/workflows/pr-checks.yml" <<'EOF'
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
name: Checks
on:
  pull_request:
jobs:
  full:
    name: "gate: Platforms"
    steps:
      - run: echo full
  gate-ci:
    name: "gate: Checks"
    steps:
      - run: echo gate
  checks:
    uses: whuppi/ci/.github/workflows/pr-checks.yml@v9.0.3
EOF
export PR_CHECKS="$repo/.ci-tool/.github/workflows/pr-checks.yml"

out="$(bash "$here/print_ruleset.sh" "$repo" dev prod)" || fail "the printer exits non-zero"
jq -e . <<< "$out" > /dev/null || fail "the printer prints no JSON: $out"

[ "$(jq -r '.target' <<< "$out")" = branch ] || fail "target is not branch"
[ "$(jq -r '.enforcement' <<< "$out")" = active ] || fail "enforcement is not active"
[ "$(jq -c '.conditions.ref_name.include' <<< "$out")" = '["refs/heads/dev","refs/heads/prod"]' ] \
  || fail "the branches are not dev and prod: $(jq -c '.conditions' <<< "$out")"
ok "the ruleset names the two branches by ref, and is active on branches"

[ "$(jq -r '[.rules[] | select(.type == "required_status_checks")] | length' <<< "$out")" = 1 ] \
  || fail "the ruleset holds no single required_status_checks rule"
contexts="$(jq -r '.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context' <<< "$out")"
[ "$(LC_ALL=C sort <<< "$contexts")" = "$(bash "$here/required_checks.sh" "$repo")" ] \
  || fail "the contexts are not the computed names: $contexts"
ok "the required checks are the computed names, one context each"

[ "$(jq -r '[.rules[].type] | sort | join(",")' <<< "$out")" = "deletion,non_fast_forward,required_status_checks" ] \
  || fail "the rule types are not deletion, non_fast_forward and required_status_checks: $(jq -c '[.rules[].type]' <<< "$out")"
ok "the ruleset forbids deleting and force-pushing the branches, beside the required checks"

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

# The review rule: a repository with CODEOWNERS states it in .github/reviews.yml.
owned="$dir/owned"
cp -R "$repo" "$owned"
mkdir -p "$owned/.github"
printf '* @whuppi/ci-maintainers\n' > "$owned/.github/CODEOWNERS"
printf 'approvals: 2\ncode_owners: true\ndismiss_stale: true\n' > "$owned/.github/reviews.yml"
out="$(bash "$here/print_ruleset.sh" "$owned" dev prod)" || fail "a repository with CODEOWNERS and reviews.yml is refused"
review="$(jq -c '[.rules[] | select(.type == "pull_request")] | .[0].parameters' <<< "$out")"
[ "$review" = '{"required_approving_review_count":2,"require_code_owner_review":true,"dismiss_stale_reviews_on_push":true,"require_last_push_approval":false,"required_review_thread_resolution":false,"allowed_merge_methods":["merge","squash","rebase"]}' ] \
  || fail "the pull_request rule is not the one reviews.yml states: $review"
ok "reviews.yml prints the pull_request rule with its counts and the stated defaults"

[ "$(jq -c '.bypass_actors' <<< "$out")" = '[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}]' ] \
  || fail "the bypass is not the repository admin role, always: $(jq -c '.bypass_actors' <<< "$out")"
ok "the repository admin role bypasses the ruleset, always"

[ "$(jq -c '[.rules[] | select(.type == "pull_request")] | length' <<< "$(bash "$here/print_ruleset.sh" "$repo" dev)")" = 0 ] \
  || fail "a repository with neither CODEOWNERS nor reviews.yml prints a pull_request rule"
ok "neither CODEOWNERS nor reviews.yml: no pull_request rule"

# Refusals, each naming the file or the key at fault.
refuse() { # refuse <name> <root> <text the error must hold>
  local status=0
  bash "$here/print_ruleset.sh" "$2" dev > /dev/null 2> "$dir/err" || status=$?
  [ "$status" = 1 ] || fail "$1: exit $status, expected 1"
  grep -F -- "$3" "$dir/err" > /dev/null || fail "$1: no \"$3\" in: $(cat "$dir/err")"
  ok "$1"
}

noreview="$dir/noreview"
cp -R "$owned" "$noreview"
rm "$noreview/.github/reviews.yml"
refuse "CODEOWNERS with no reviews.yml is refused, naming the file" "$noreview" \
  "$noreview/.github/reviews.yml is missing: state the review rule there"

noowners="$dir/noowners"
cp -R "$owned" "$noowners"
rm "$noowners/.github/CODEOWNERS"
printf 'approvals: 2\ncode_owners: true\ndismiss_stale: true\n' > "$noowners/.github/reviews.yml"
refuse "code_owners: true with no CODEOWNERS is refused" "$noowners" \
  "sets code_owners: true, and $noowners has no CODEOWNERS file"

badkey="$dir/badkey"
cp -R "$owned" "$badkey"
printf 'approvals: 2\ncode_owners: true\ndismiss_stale: true\nextra: 1\n' > "$badkey/.github/reviews.yml"
refuse "an unknown key in reviews.yml is refused" "$badkey" \
  "must hold approvals (a whole number, 0 or more), code_owners and dismiss_stale (true or false), and no other key"

echo "print_ruleset_test: all cases pass"
