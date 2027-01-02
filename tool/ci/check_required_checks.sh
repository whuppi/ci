#!/usr/bin/env bash
# Compares the required status checks of a branch with the names the tree
# computes for a pull request into it (required_checks.sh), in both
# directions, every name, one line each:
#   a required name with no job: the pull requests to the branch wait on it forever;
#   a computed name with no rule: no rule makes anybody pass it. One exception, with
#   a notice: the gate of a pull_request_target workflow that the branch does not
#   have yet, which cannot run before the merge.
# A branch with no required status checks fails and names the ruleset to
# apply (print_ruleset.sh). So does a branch whose active rules lack
# `non_fast_forward` (no force push) or `deletion` (no delete), or whose
# pull_request rule differs from the one the tree prints: the review rule of
# .github/reviews.yml, and the branch's merge method (merge commits into the
# production branch, squash merges into every other).
# The bypass is not compared: the rules endpoint does not return it.
#
# The rules come from GitHub's "Get rules for a branch" endpoint,
# GET /repos/{owner}/{repo}/rules/branches/{branch}, from
# docs.github.com/en/rest/repos/rules (read 2026-12-15): "Returns all active
# rules that apply to the specified branch." and "Rules in rulesets with
# "evaluate" or "disabled" enforcement statuses are not returned." Its
# fine-grained token needs "Metadata" repository permissions (read), so the
# pull request's own token can read it. The endpoint pages (30 rules by
# default, at most 100 a page): every page is read with --paginate --slurp, and
# a page that fails stops the run, so no rule is ever cut off unread.
#
# Env: REPOSITORY  owner/name;  BASE  the target branch;  GH_TOKEN  for gh;
#      PROD_BRANCH  the production branch (default prod), as print_ruleset.sh reads it.
# Usage: check_required_checks.sh [root]    (default root: the current directory)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="${1:-.}"
: "${REPOSITORY:?check_required_checks: REPOSITORY must be set (owner/name)}"
: "${BASE:?check_required_checks: BASE must be set (the target branch)}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

bash "$here/required_checks.sh" "$root" "$BASE" > "$work/expected"

# --slurp wraps the pages in one array of arrays; flatten joins them.
gh api --paginate --slurp "repos/$REPOSITORY/rules/branches/$BASE?per_page=100" > "$work/pages.json"
jq 'flatten' "$work/pages.json" > "$work/rules.json"

if [ "$(jq 'length' "$work/rules.json")" = 0 ]; then
  echo "::error::no active rules reach $BASE: apply the ruleset that tool/ci/print_ruleset.sh prints" >&2
  exit 1
fi
jq -r '.[] | select(.type == "required_status_checks") | .parameters.required_status_checks[]?.context' "$work/rules.json" \
  | LC_ALL=C sort -u > "$work/required"
if [ ! -s "$work/required" ]; then
  echo "::error::the rules of $BASE require no status check: apply the ruleset that tool/ci/print_ruleset.sh prints" >&2
  exit 1
fi

status=0
for type in non_fast_forward deletion; do
  if [ "$(jq --arg type "$type" '[.[] | select(.type == $type)] | length' "$work/rules.json")" = 0 ]; then
    echo "::error::the rules of $BASE lack $type: a branch must refuse it; apply the ruleset that tool/ci/print_ruleset.sh prints"
    status=1
  fi
done

# The one pull_request rule: the tree prints it for this branch, and the live
# rule must hold every parameter the printed one states.
printed="$(bash "$here/print_ruleset.sh" "$root" "$BASE")"
expected_rule="$(jq -c '[.rules[] | select(.type == "pull_request")][0] // null' <<< "$printed")"
live="$(jq -c '[.[] | select(.type == "pull_request")]' "$work/rules.json")"
if [ "$(jq 'length' <<< "$live")" != 1 ]; then
  echo "::error::the rules of $BASE carry $(jq 'length' <<< "$live") pull_request rules; the tree prints exactly one"
  status=1
else
  while IFS= read -r key; do
    want="$(jq -c --arg key "$key" '.parameters[$key]' <<< "$expected_rule")"
    got="$(jq -c --arg key "$key" '.[0].parameters[$key]' <<< "$live")"
    if [ "$got" != "$want" ]; then
      echo "::error::the pull_request rule on $BASE differs from the tree in $key: live $got, tree $want"
      status=1
    fi
  done < <(jq -r '.parameters | keys[]' <<< "$expected_rule")
fi
while IFS= read -r name; do
  [ -n "$name" ] || continue
  echo "::error::required check \"$name\" has no job in this repository: pull requests to $BASE would wait forever"
  status=1
done < <(LC_ALL=C comm -23 "$work/required" "$work/expected")
LC_ALL=C comm -13 "$work/required" "$work/expected" > "$work/unruled"
# A gate on pull_request_target runs from the base branch, so one whose workflow
# is not on $BASE yet cannot run on this pull request: a rule for it now would
# hold the pull request forever. Its rule is applied right after the merge, and
# until then every pull request is red here. Every other gate needs its rule now.
: > "$work/later"
if [ -s "$work/unruled" ]; then
  gh api "repos/$REPOSITORY/contents/.github/workflows?ref=$BASE" --jq '.[].name' > "$work/on-base"
  mkdir -p "$work/new/.github/workflows"
  for wf in "$root"/.github/workflows/*.yml; do
    [ -f "$wf" ] || continue  # passes: a pattern that matched no workflow
    if grep -qxF -- "$(basename "$wf")" "$work/on-base"; then continue; fi
    keys="$(yq -o=json '.on' "$wf" | jq -r 'if type == "object" then keys[] elif type == "array" then .[] else . end')"
    if ! grep -qx pull_request_target <<< "$keys"; then continue; fi
    if grep -qx pull_request <<< "$keys"; then continue; fi
    cp "$wf" "$work/new/.github/workflows/"
  done
  bash "$here/required_checks.sh" "$work/new" "$BASE" > "$work/later"
fi
while IFS= read -r name; do
  [ -n "$name" ] || continue
  if grep -qxF -- "$name" "$work/later"; then
    echo "::notice::check \"$name\" comes with a workflow that $BASE does not have yet: apply the ruleset (tool/ci/print_ruleset.sh) right after the merge"
    continue
  fi
  echo "::error::check \"$name\" has no rule on $BASE: nobody must pass it"
  status=1
done < "$work/unruled"

if [ "$status" = 0 ]; then
  echo "required checks of $BASE match the tree: $(grep -c . "$work/required") names"
fi
exit "$status"
