#!/usr/bin/env bash
# Compares the required status checks of a branch with the names the tree
# computes (required_checks.sh), in both directions, every name, one line each:
#   a required name with no job: the pull requests to the branch wait on it forever;
#   a computed name with no rule: no rule makes anybody pass it.
# A branch with no required status checks fails and names the ruleset to
# apply (print_ruleset.sh).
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
# Env: REPOSITORY  owner/name;  BASE  the target branch;  GH_TOKEN  for gh.
# Usage: check_required_checks.sh [root]    (default root: the current directory)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="${1:-.}"
: "${REPOSITORY:?check_required_checks: REPOSITORY must be set (owner/name)}"
: "${BASE:?check_required_checks: BASE must be set (the target branch)}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

bash "$here/required_checks.sh" "$root" > "$work/expected"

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
while IFS= read -r name; do
  [ -n "$name" ] || continue
  echo "::error::required check \"$name\" has no job in this repository: pull requests to $BASE would wait forever"
  status=1
done < <(LC_ALL=C comm -23 "$work/required" "$work/expected")
while IFS= read -r name; do
  [ -n "$name" ] || continue
  echo "::error::check \"$name\" has no rule on $BASE: nobody must pass it"
  status=1
done < <(LC_ALL=C comm -13 "$work/required" "$work/expected")

if [ "$status" = 0 ]; then
  echo "required checks of $BASE match the tree: $(grep -c . "$work/required") names"
fi
exit "$status"
