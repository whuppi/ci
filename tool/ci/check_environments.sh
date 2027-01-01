#!/usr/bin/env bash
# Compares GitHub's environments with the `environments:` map of
# .github/reviews.yml, in both directions, one line a difference:
#   a stated environment that does not exist, or whose reviewers, branch limit,
#   self review or administrators' bypass differ from the file (the bypass is
#   always off);
#   an environment on GitHub that the file does not state;
#   on a public repository, a production environment that states no reviewer.
# The twin of check_required_checks.sh; print_environments.sh prints the calls
# that mend a difference.
#
# It reads with a token that may only read: GET repos/{owner}/{repo} for the
# visibility, the environments list and each branch policy list. On a public
# repository a token with no `actions` scope may read them; on a private one it
# needs `actions: read`. A thing that cannot be read is named and fails: no
# part of the comparison is passed over.
#
# What a private repository's environment holds is read from the live answer,
# never from the plan's name. A file that names reviewers which GitHub does not
# hold there is refused, with the ways out. A file that states `reviewers: none`
# there, the production environment too, passes: a notice says no person approves
# and prints the why; such an environment may also be missing, since GitHub
# makes none on some plans. Where the live setting does hold reviewers, it is
# compared like a public repository's.
#
# Options: --only <environment>  compare that environment alone, which must be
#                                stated (a release and the secrets store ask);
#          --exists              refuse a missing environment even in a private
#                                repository (the store asks before it sets).
#
# Env: REPOSITORY   owner/name (or the placeholder {owner}/{repo} in a checkout);
#      GH_TOKEN     for gh;
#      PROD_BRANCH  the production branch, whose environment is the production one
#                   (default prod), as print_ruleset.sh reads it.
# Usage: check_environments.sh [--only <environment>] [--exists] [root]
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$here/environments_lib.sh"

only=""
exists=false
root=.
while [ "$#" -gt 0 ]; do
  case "$1" in
    --only) only="${2:?check_environments: --only needs an environment name}"; shift 2 ;;
    --exists) exists=true; shift ;;
    -*) echo "check_environments: unknown option $1" >&2; exit 2 ;;
    *) root="$1"; shift ;;
  esac
done
: "${REPOSITORY:?check_environments: REPOSITORY must be set (owner/name)}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

stated="$(environments_stated "$root")"

# read_api <what> <file> <gh arguments…>: the answer into the file, or the thing
# that could not be read, named.
read_api() {
  local what="$1" out="$2"
  shift 2
  if ! gh api "$@" > "$out" 2> "$work/err"; then
    echo "::error::cannot read $what of $REPOSITORY: $(tr '\n' ' ' < "$work/err")" >&2
    exit 1
  fi
}

read_api "the visibility" "$work/repo.json" "repos/$REPOSITORY"
private="$(jq -r '.private' "$work/repo.json")"
case "$private" in
  true | false) ;;
  *) echo "::error::cannot read the visibility of $REPOSITORY: the answer holds no private flag" >&2; exit 1 ;;
esac

read_api "the environments" "$work/pages.json" --paginate --slurp "repos/$REPOSITORY/environments?per_page=100"
live="$(jq -c '
  [.[].environments[]] | map(
    . as $e
    | ([(.protection_rules // [])[] | select(.type == "required_reviewers")][0]) as $rule
    | {key: .name, value: {
        reviewers: (if $rule == null then "none" else
          [$rule.reviewers[] |
            if .type == "Team" then ((.reviewer.html_url | capture("orgs/(?<o>[^/]+)/teams/").o) + "/" + .reviewer.slug)
            else .reviewer.login end] end),
        self_review: (($rule.prevent_self_review // false) | not),
        bypass: ($e.can_admins_bypass),
        policy: ($e.deployment_branch_policy)
      }}) | from_entries
' "$work/pages.json")"

if [ -n "$only" ]; then
  stated="$(jq -c --arg only "$only" 'with_entries(select((.key | ascii_downcase) == ($only | ascii_downcase)))' <<< "$stated")"
  live="$(jq -c --arg only "$only" 'with_entries(select((.key | ascii_downcase) == ($only | ascii_downcase)))' <<< "$live")"
  if [ "$stated" = '{}' ]; then
    echo "::error::.github/reviews.yml states no environment \"$only\": state it under environments: before anything is put in it" >&2
    exit 1
  fi
fi

status=0
finding() { echo "::error::$1"; status=1; }

ways="make the repository public, or state reviewers: none with a why for it in .github/reviews.yml, or use a GitHub plan that holds reviewers in private repositories"

# The production environment needs a reviewer where GitHub can hold one.
production="${PROD_BRANCH:-prod}"
if [ "$private" = false ]; then
  open="$(jq -r --arg p "$production" 'to_entries[] | select((.key | ascii_downcase) == ($p | ascii_downcase) and .value.reviewers == "none") | .key' <<< "$stated")"
  [ -z "$open" ] || finding "environment \"$open\" is the production environment and .github/reviews.yml states no reviewer: a public repository's production environment needs one"
fi

while IFS= read -r name; do
  [ -n "$name" ] || continue
  want="$(jq -c --arg n "$name" '.[$n]' <<< "$stated")"
  have="$(jq -c --arg n "$name" 'to_entries[] | select((.key | ascii_downcase) == ($n | ascii_downcase)) | .value' <<< "$live")"
  file_reviewers="$(jq -c '.reviewers | if type == "array" then map(ascii_downcase) | sort else . end' <<< "$want")"
  if [ "$private" = true ] && [ "$file_reviewers" = '"none"' ]; then
    echo "::notice::no person approves environment \"$name\" of this private repository: $(jq -r '.why' <<< "$want")"
  fi
  if [ -z "$have" ]; then
    if [ "$private" = true ] && [ "$file_reviewers" != '"none"' ]; then
      finding "environment \"$name\" names reviewers and GitHub does not hold it in this private repository: $ways"
    elif [ "$private" = false ] || [ "$exists" = true ]; then
      finding "environment \"$name\" is stated in .github/reviews.yml and does not exist on GitHub: an admin applies the calls of tool/ci/print_environments.sh"
    fi
    continue
  fi

  branches=null
  policy="$(jq -c '.policy' <<< "$have")"
  if [ "$policy" != null ]; then
    if [ "$(jq -r '.protected_branches' <<< "$policy")" = true ]; then
      branches='["<the protected branches>"]'
    else
      live_name="$(jq -r --arg n "$name" 'keys[] | select(ascii_downcase == ($n | ascii_downcase))' <<< "$live")"
      read_api "the branch policies of environment $name" "$work/policies.json" --paginate --slurp "repos/$REPOSITORY/environments/$live_name/deployment-branch-policies?per_page=100"
      branches="$(jq -c '[.[].branch_policies[] | if (.type // "branch") == "branch" then .name else "\(.type):\(.name)" end]' "$work/policies.json")"
    fi
  fi

  if [ "$(jq -c '.branches | if . == null then null else sort end' <<< "$want")" != "$(jq -c 'if . == null then null else sort end' <<< "$branches")" ]; then
    finding "environment \"$name\" differs in its branches: live $branches, file $(jq -c '.branches' <<< "$want") (null is every branch)"
  fi

  live_reviewers="$(jq -c '.reviewers | if type == "array" then map(ascii_downcase) | sort else . end' <<< "$have")"
  if [ "$private" = true ] && [ "$live_reviewers" = '"none"' ] && [ "$file_reviewers" != '"none"' ]; then
    finding "environment \"$name\" names reviewers $file_reviewers and GitHub does not hold them in this private repository: $ways"
    continue
  fi
  if [ "$live_reviewers" != "$file_reviewers" ]; then
    finding "environment \"$name\" differs in its reviewers: live $live_reviewers, file $file_reviewers"
  elif [ "$file_reviewers" != '"none"' ] && [ "$(jq -r '.self_review' <<< "$have")" != "$(jq -r '.self_review' <<< "$want")" ]; then
    finding "environment \"$name\" differs in self_review: live $(jq -r '.self_review' <<< "$have"), file $(jq -r '.self_review' <<< "$want")"
  fi
  # A bypass passes nothing where nothing is held: a private repository with no reviewer.
  if [ "$private" = false ] || [ "$live_reviewers" != '"none"' ]; then
    case "$(jq -r '.bypass' <<< "$have")" in
      false) ;;
      true) finding "environment \"$name\" lets an administrator bypass its rules: an admin applies the calls of tool/ci/print_environments.sh" ;;
      *) finding "cannot read whether an administrator may bypass environment \"$name\": the answer holds no can_admins_bypass" ;;
    esac
  fi
done < <(jq -r 'keys[]' <<< "$stated")

while IFS= read -r name; do
  [ -n "$name" ] || continue
  if [ "$(jq -r --arg n "$name" '[keys[] | select(ascii_downcase == ($n | ascii_downcase))] | length' <<< "$stated")" = 0 ]; then
    finding "environment \"$name\" exists on GitHub and .github/reviews.yml does not state it: state it under environments:, or delete it on GitHub"
  fi
done < <(jq -r 'keys[]' <<< "$live")

if [ "$status" = 0 ]; then
  echo "environments of $REPOSITORY match the file: $(jq 'length' <<< "$stated") stated"
fi
exit "$status"
