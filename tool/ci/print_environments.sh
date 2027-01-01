#!/usr/bin/env bash
# Prints the calls that make GitHub's environments what .github/reviews.yml
# states, one call a line: for each environment the PUT that sets its reviewers
# and its branch limit, and a POST for each branch pattern. The twin of
# print_ruleset.sh; check_environments.sh compares the result with the file.
#
# Applying them stays a person's act, with an admin token, from the repository:
#   bash .ci-tool/tool/ci/print_environments.sh . | bash
# Printing needs no token; the lines look the reviewers' ids up when they run.
# Where GitHub does not hold what the file states (reviewers in a private
# repository on some plans), the call fails with GitHub's answer. A second run
# of an unchanged file changes nothing: a branch pattern that is there is not
# added again. One that the file no longer states is deleted by hand, on the
# environment's settings page. The administrators' bypass is set off: GitHub's
# API description does not name the field can_admins_bypass, though the API
# takes and returns it (seen 02.01.2027).
#
# Usage: print_environments.sh [--only <environment>] <root>
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$here/environments_lib.sh"

only=""
if [ "${1:-}" = --only ]; then
  only="${2:?print_environments: --only needs an environment name}"
  shift 2
fi
if [ "$#" -ne 1 ]; then
  echo "print_environments: usage: print_environments.sh [--only <environment>] <root>" >&2
  exit 2
fi
stated="$(environments_stated "$1")"

if [ -n "$only" ]; then
  stated="$(jq -c --arg only "$only" 'with_entries(select((.key | ascii_downcase) == ($only | ascii_downcase)))' <<< "$stated")"
  if [ "$stated" = '{}' ]; then
    echo "print_environments: .github/reviews.yml states no environment \"$only\"" >&2
    exit 1
  fi
fi

jq -r '
  def lookup($i; $who):
    if ($who | contains("/")) then ($who | split("/")) as $p
      | "--argjson r\($i) \"$(gh api orgs/\($p[0])/teams/\($p[1]) --jq .id)\""
    else "--argjson r\($i) \"$(gh api users/\($who) --jq .id)\"" end;
  to_entries | sort_by(.key)[] | .key as $n | .value as $v
  | (if $v.branches == null then "null" else "{protected_branches: false, custom_branch_policies: true}" end) as $policy
  | "\u0027repos/{owner}/{repo}/environments/\($n)\u0027" as $path
  | "repos/{owner}/{repo}/environments/\($n)/deployment-branch-policies" as $policies
  | (if $v.reviewers == "none" then
       "body=\u0027\({prevent_self_review: false, can_admins_bypass: false, reviewers: null, deployment_branch_policy: (if $v.branches == null then null else {protected_branches: false, custom_branch_policies: true} end)} | tojson)\u0027"
     else
       ($v.reviewers | to_entries | map(lookup(.key; .value)) | join(" ")) as $ids
       | ($v.reviewers | to_entries | map("{type: \"\(if (.value | contains("/")) then "Team" else "User" end)\", id: $r\(.key)}") | join(", ")) as $list
       | "body=\"$(jq -cn \($ids) \u0027{prevent_self_review: \($v.self_review | not), can_admins_bypass: false, reviewers: [\($list)], deployment_branch_policy: \($policy)}\u0027)\""
     end) + " && gh api --method PUT \($path) --input - <<< \"$body\"",
    (($v.branches // [])[] | "names=\"$(gh api \u0027\($policies)\u0027 --jq \u0027.branch_policies[].name\u0027)\" && { grep -qxF -- \u0027\(.)\u0027 <<< \"$names\" || gh api --method POST \u0027\($policies)\u0027 -f name=\u0027\(.)\u0027 -f type=branch; }")
' <<< "$stated"
