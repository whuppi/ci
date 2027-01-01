#!/usr/bin/env bash
# Tests of print_ruleset.sh offline: a fixture repository, the rulesets it
# prints read field by field, the merge method of each branch, and its
# refusals. Needs yq and jq.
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
    name: "gate: Checks${{ github.base_ref && format(' into {0}', github.base_ref) || '' }}"
    steps:
      - run: echo gate
  checks:
    uses: whuppi/ci/.github/workflows/pr-checks.yml@v9.0.3
EOF
export PR_CHECKS="$repo/.ci-tool/.github/workflows/pr-checks.yml"

all="$(bash "$here/print_ruleset.sh" "$repo" dev staging prod)" || fail "the printer exits non-zero"
[ "$(wc -l <<< "$all" | tr -d ' ')" = 3 ] || fail "three branches do not print three rulesets: $all"
jq -e . <<< "$all" > /dev/null || fail "the printer prints no JSON: $all"
method() { jq -c '.rules[] | select(.type == "pull_request") | .parameters.allowed_merge_methods' <<< "$1"; }
contexts_of() { jq -c '[.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context]' <<< "$1"; }
line=0
for want in "dev squash" "staging squash" "prod merge"; do
  line=$((line + 1))
  one="$(sed -n "${line}p" <<< "$all")"
  branch="${want% *}"
  [ "$(jq -c '.conditions.ref_name.include' <<< "$one")" = "[\"refs/heads/$branch\"]" ] \
    || fail "ruleset $line is not of $branch alone: $(jq -c '.conditions' <<< "$one")"
  [ "$(jq -r '.name' <<< "$one")" = "merge rules: $branch" ] || fail "ruleset $line is not named for $branch"
  [ "$(method "$one")" = "[\"${want#* }\"]" ] || fail "$branch does not take ${want#* } merges only: $(method "$one")"
  [ "$(contexts_of "$one")" = "[\"gate: Checks into $branch\",\"gate: Platforms\"]" ] \
    || fail "$branch does not require its own gates: $(contexts_of "$one")"
done
ok "each branch has a ruleset of its own: the production branch takes merge commits only, the others squash merges only"
ok "a gate whose name ends with the base branch is required under that branch's name, and a plain name as it is"
strip='del(.name, .conditions, .rules[] | select(.type == "pull_request") | .parameters.allowed_merge_methods, .rules[] | select(.type == "required_status_checks"))'
[ "$(jq -c "$strip" <<< "$(sed -n 1p <<< "$all")")" = "$(jq -c "$strip" <<< "$(sed -n 3p <<< "$all")")" ] \
  || fail "two rulesets differ in more than their branch, name, merge method and the names of the gates"
ok "the rulesets are the same but for their branch, name, merge method and the names of the gates"

other="$(PROD_BRANCH=main bash "$here/print_ruleset.sh" "$repo" dev main)"
[ "$(method "$(sed -n 2p <<< "$other")")" = '["merge"]' ] || fail "PROD_BRANCH=main does not give main merge commits"
[ "$(jq -c '.conditions.ref_name.include' <<< "$(sed -n 2p <<< "$other")")" = '["refs/heads/main"]' ] \
  || fail "PROD_BRANCH=main does not make main the production branch"
ok "PROD_BRANCH names the production branch"

out="$(bash "$here/print_ruleset.sh" "$repo" dev)" || fail "the printer exits non-zero"
[ "$(wc -l <<< "$out" | tr -d ' ')" = 1 ] || fail "one branch prints more than one ruleset"
[ "$(jq -r '.target' <<< "$out")" = branch ] || fail "target is not branch"
[ "$(jq -r '.enforcement' <<< "$out")" = active ] || fail "enforcement is not active"
[ "$(jq -c '.conditions.ref_name.include' <<< "$out")" = '["refs/heads/dev"]' ] \
  || fail "the branch is not dev: $(jq -c '.conditions' <<< "$out")"
ok "the ruleset names its branch by ref, and is active on branches"

[ "$(jq -r '[.rules[] | select(.type == "required_status_checks")] | length' <<< "$out")" = 1 ] \
  || fail "the ruleset holds no single required_status_checks rule"
contexts="$(jq -r '.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context' <<< "$out")"
[ "$(LC_ALL=C sort <<< "$contexts")" = "$(bash "$here/required_checks.sh" "$repo" dev)" ] \
  || fail "the contexts are not the computed names: $contexts"
ok "the required checks are the computed names, one context each"

[ "$(jq -r '[.rules[].type] | sort | join(",")' <<< "$out")" = "deletion,non_fast_forward,pull_request,required_status_checks" ] \
  || fail "the rule types are not deletion, non_fast_forward, pull_request and required_status_checks: $(jq -c '[.rules[].type]' <<< "$out")"
ok "the ruleset forbids deleting and force-pushing the branch, beside the merge rule and the required checks"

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
out="$(bash "$here/print_ruleset.sh" "$owned" dev)" || fail "a repository with CODEOWNERS and reviews.yml is refused"
review="$(jq -c '[.rules[] | select(.type == "pull_request")] | .[0].parameters' <<< "$out")"
[ "$review" = '{"required_approving_review_count":2,"require_code_owner_review":true,"dismiss_stale_reviews_on_push":true,"require_last_push_approval":false,"required_review_thread_resolution":false,"allowed_merge_methods":["squash"]}' ] \
  || fail "the pull_request rule is not the one reviews.yml states: $review"
ok "reviews.yml prints the pull_request rule with its counts and the stated defaults"

[ "$(jq -c '.bypass_actors' <<< "$out")" = '[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}]' ] \
  || fail "the bypass is not the repository admin role, always: $(jq -c '.bypass_actors' <<< "$out")"
ok "the repository admin role bypasses the ruleset, always"

[ "$(jq -c '[.rules[] | select(.type == "pull_request")] | .[0].parameters | [.required_approving_review_count, .require_code_owner_review, .dismiss_stale_reviews_on_push]' <<< "$(bash "$here/print_ruleset.sh" "$repo" dev)")" = '[0,false,false]' ] \
  || fail "a repository with neither CODEOWNERS nor reviews.yml does not print a pull_request rule with no review"
ok "neither CODEOWNERS nor reviews.yml: a pull_request rule that requires no review, for the merge method"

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
  "must hold approvals (a whole number, 0 or more), code_owners and dismiss_stale (true or false), may hold environments, and no other key"

brake="$(bash "$here/print_ruleset.sh" --brake)" || fail "--brake: exit $?"
[ "$(wc -l <<< "$brake" | tr -d ' ')" = 2 ] || fail "--brake: two rulesets expected, got: $brake"
jq -es '
  (.[0] | .conditions.ref_name.include == ["refs/heads/brake"]
    and .bypass_actors == [{actor_id: 5, actor_type: "RepositoryRole", bypass_mode: "always"}]
    and ([.rules[].type] == ["creation", "update"]))
  and (.[1] | .conditions.ref_name.include == ["refs/heads/brake"] and .bypass_actors == []
    and ([.rules[].type] == ["non_fast_forward", "deletion"]))' <<< "$brake" > /dev/null ||
  fail "--brake: the rulesets are not the brake's: $brake"
ok "the brake's branch: the admin alone pushes, and nobody force-pushes or deletes it"
refused_brake=0
bash "$here/print_ruleset.sh" --brake more > /dev/null 2>&1 || refused_brake=$?
[ "$refused_brake" = 1 ] || fail "--brake with another word: exit $refused_brake, expected 1"
ok "--brake takes no other word"

echo "print_ruleset_test: all cases pass"
