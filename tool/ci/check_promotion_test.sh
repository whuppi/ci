#!/usr/bin/env bash
# Proves check_promotion.sh offline. Each case is one BASE/HEAD pair and the
# expected exit. Covers: dev → prod passes; a hotfix branch → prod passes;
# another branch → prod fails; prod → dev fails; the two directions of an
# ordinary lane pass; a branch that only begins like a hotfix one
# (hotfixx) fails → prod; empty values are an ordinary pair and pass; the
# production, development and hotfix names can be set by INPUTS_PROD_BRANCH,
# INPUTS_DEV_BRANCH and INPUTS_HOTFIX_PREFIX; and the workflows and
# plan name them the same way (needs yq). Run by `make test-tools`.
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

# checkn <prod> <dev> <hotfix prefix> <base> <head> <expected status>: the same
# rule with the three names set by their inputs.
checkn() {
  status=0
  INPUTS_PROD_BRANCH="$1" INPUTS_DEV_BRANCH="$2" INPUTS_HOTFIX_PREFIX="$3" BASE="$4" HEAD="$5" \
    bash "$here/check_promotion.sh" > "$dir/out" 2>&1 || status=$?
  [ "$status" = "$6" ] || fail "'$5 → $4' with prod $1, dev $2, hotfix $3 exited $status, expected $6: $(cat "$dir/out")"
}

checkn release dev hotfix/ release dev 0
checkn release dev hotfix/ release hotfix/crash 0
checkn release dev hotfix/ release prod 1
checkn release dev hotfix/ release feature 1
grep -F "::error::release only accepts PRs from dev or hotfix/* branches. Got: feature → release" "$dir/out" > /dev/null \
  || fail "no release error: $(cat "$dir/out")"
checkn release dev hotfix/ dev release 1
grep -F "::error::dev does not accept PRs from release. Got: release → dev" "$dir/out" > /dev/null \
  || fail "no dev error for the named prod: $(cat "$dir/out")"
checkn release dev hotfix/ prod feature 0
ok "a named production branch takes its own rule, and prod is an ordinary branch then"

checkn prod develop fix/ prod develop 0
checkn prod develop fix/ prod fix/crash 0
checkn prod develop fix/ prod hotfix/crash 1
checkn prod develop fix/ develop prod 1
grep -F "::error::develop does not accept PRs from prod. Got: prod → develop" "$dir/out" > /dev/null \
  || fail "no develop error: $(cat "$dir/out")"
checkn prod develop fix/ prod dev 1
ok "a named development branch and hotfix prefix take their own rule, and the old names are ordinary"

# The names are one set for the workflows, plan and the promotion check.
root="$here/../.."
default_pr() { yq -r ".on.workflow_call.inputs[\"$1\"].default" "$root/.github/workflows/pull-request.yml"; }
[ "$(default_pr prod-branch)" = prod ] || fail "pull-request.yml's prod-branch default is not prod"
[ "$(default_pr dev-branch)" = dev ] || fail "pull-request.yml's dev-branch default is not dev"
[ "$(default_pr hotfix-prefix)" = hotfix/ ] || fail "pull-request.yml's hotfix-prefix default is not hotfix/"
[ "$(yq -r '.inputs["prod-branch"].default' "$root/actions/plan/action.yml")" = prod ] \
  || fail "plan' prod-branch default is not prod"
ok "the reusable workflow and plan default to the same production branch, and the workflow to dev and hotfix/"

for pair in INPUTS_PROD_BRANCH:prod-branch INPUTS_DEV_BRANCH:dev-branch INPUTS_HOTFIX_PREFIX:hotfix-prefix; do
  var="${pair%%:*}"
  input="${pair#*:}"
  [ "$(yq -r ".jobs[\"promotion-check\"].steps[] | select(.name == \"Validate promotion path\") | .env.$var" "$root/.github/workflows/pull-request.yml")" \
    = "\${{ inputs.$input }}" ] || fail "the promotion step does not hand $var its $input input"
done
ok "the promotion step is handed the three inputs"

grep -F 'INPUTS_PROD_BRANCH: ${{ inputs.prod-branch }}' "$root/actions/plan/action.yml" > /dev/null \
  || fail "plan does not read the prod-branch input"
ok "plan reads the prod-branch input"

renamed="release"
# An empty script says that the merge starts no release, so the branch alone decides.
classes="$(env -i PATH="$PATH" PLAN_STARTS_RELEASE=/dev/null EVENT=pull_request BASE_REF="$renamed" INPUTS_PROD_BRANCH="$renamed" \
  bash "$root/actions/plan/classes.sh")"
# Every class, read from the class list's one home, so a new class needs no edit here.
every="$(jq -c '[.classes[].name]' "$root/tool/labels_kinds.json")"
[ "$classes" = "$every" ] \
  || fail "a pull request to $renamed takes \"$classes\", not every class ($every)"
status=0
INPUTS_PROD_BRANCH="$renamed" BASE="$renamed" HEAD=feature bash "$here/check_promotion.sh" > "$dir/out" 2>&1 || status=$?
[ "$status" = 1 ] || fail "feature → $renamed exits $status, expected 1: $(cat "$dir/out")"
status=0
INPUTS_PROD_BRANCH="$renamed" BASE="$renamed" HEAD=dev bash "$here/check_promotion.sh" > "$dir/out" 2>&1 || status=$?
[ "$status" = 0 ] || fail "dev → $renamed exits $status, expected 0: $(cat "$dir/out")"
ok "a renamed production branch takes every class in plan, and only dev or a hotfix in the promotion check"

echo "check_promotion_test: all cases pass"
