#!/usr/bin/env bash
# Prints the repository rulesets that require the checks required_checks.sh
# computes from a tree, one compact JSON ruleset a line, one for each branch
# named. Every protected branch requires the same gates, each under the name it
# carries on a pull request into that branch (tool/ci/gate_name_lib.sh), so a
# gate judged for one branch never answers for another. The branches differ in
# the merge method too: the production branch (PROD_BRANCH, default prod) takes
# merge commits only, so a promotion keeps the branch it came from in its
# history, and every other branch takes squash merges only.
# The ruleset also carries `non_fast_forward` (no force push) and `deletion`
# (no delete) on each branch: check_required_checks.sh refuses a branch without
# them, since the classic branch protection is not the place for them. Its one
# pull_request rule (approvals, code owners, stale dismissal) comes from the
# repository's .github/reviews.yml (no review is required when the file is
# absent), and it carries the repository admin's bypass.
# The merge rules and their reasons are in docs/ARCHITECTURE.md.
#
# Applying them stays a person's act, with an admin token, from the repository:
#   bash .ci-tool/tool/ci/print_ruleset.sh . dev prod | while read -r ruleset; do
#     gh api --method POST repos/OWNER/REPO/rulesets --input - <<< "$ruleset"; done
# Printing needs no token. A tree with no computed check is refused.
#
# --brake prints instead the two rulesets of the branch `brake` of the
# repository that holds the brake of the virtual Macs (docs/BRAKE.md), one a
# line: only the repository admin pushes there, and nobody, the admin included,
# force-pushes or deletes it. Two, since a bypass lifts every rule of its
# ruleset. They need no tree, and no check is computed.
#
# Usage: print_ruleset.sh <root> <branch>...
#        print_ruleset.sh --brake
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "${1:-}" = --brake ]; then
  [ "$#" -eq 1 ] || { echo "print_ruleset: --brake takes no other word" >&2; exit 1; }
  # brake_ruleset <name> <bypass actors JSON> <rule type>...
  brake_ruleset() {
    local name="$1" bypass="$2"
    shift 2
    jq -cn --arg name "$name" --argjson bypass "$bypass" --args '
      { name: $name, target: "branch", enforcement: "active", bypass_actors: $bypass,
        conditions: {ref_name: {include: ["refs/heads/brake"], exclude: []}},
        rules: ($ARGS.positional | map({type: .})) }' "$@"
  }
  brake_ruleset "brake: only an admin pushes" '[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}]' creation update
  brake_ruleset "brake: its history stays" '[]' non_fast_forward deletion
  exit 0  # passes: the two rulesets are printed
fi
if [ "$#" -lt 2 ]; then
  echo "print_ruleset: usage: print_ruleset.sh <root> <branch>..." >&2
  exit 1
fi
root="$1"
shift

# checks_of <branch>: the required checks of a pull request into the branch.
# A tree that computes none is refused.
checks_of() {
  local names
  names="$(bash "$here/required_checks.sh" "$root" "$1")"
  if [ -z "$names" ]; then
    echo "print_ruleset: $root computes no required check: no workflow that runs on pull_request has a gate job" >&2
    return 1
  fi
  printf '%s\n' "$names"
}

# The review rule is the repository's own, in .github/reviews.yml: no default
# stands in for it. CODEOWNERS is read where GitHub reads it.
reviews="$root/.github/reviews.yml"
owners=""
for f in "$root/.github/CODEOWNERS" "$root/CODEOWNERS" "$root/docs/CODEOWNERS"; do
  if [ -f "$f" ]; then
    owners="$f"
    break
  fi
done
# The review rule: .github/reviews.yml when the repository states one, else no
# required review. A pull_request rule is printed either way, since it carries
# the merge method.
review_json='{"approvals":0,"code_owners":false,"dismiss_stale":false}'
if [ -f "$reviews" ]; then
  command -v yq > /dev/null 2>&1 || { echo "print_ruleset: reading $reviews needs yq" >&2; exit 1; }
  review_json="$(yq -o=json '.' "$reviews")"
  if ! jq -e '
    type == "object"
    and ((keys - ["approvals", "code_owners", "dismiss_stale", "environments"]) | length) == 0
    and (.approvals | type == "number" and . == floor and . >= 0)
    and (.code_owners | type == "boolean")
    and (.dismiss_stale | type == "boolean")
  ' <<< "$review_json" > /dev/null; then
    echo "print_ruleset: $reviews must hold approvals (a whole number, 0 or more), code_owners and dismiss_stale (true or false), may hold environments, and no other key" >&2
    exit 1
  fi
  if [ "$(jq -r '.code_owners' <<< "$review_json")" = true ] && [ -z "$owners" ]; then
    echo "print_ruleset: $reviews sets code_owners: true, and $root has no CODEOWNERS file for it to read" >&2
    exit 1
  fi
elif [ -n "$owners" ]; then
  echo "print_ruleset: $owners names code owners, and $reviews is missing: state the review rule there (approvals, code_owners, dismiss_stale)" >&2
  exit 1
fi

# The bypass is printed, not added by hand at apply time: the repository admin
# role (id 5) may bypass every rule of the ruleset, always. This is the ruleset
# form of classic protection's enforce_admins: false, so an admin can still push
# a repair that the rules would refuse.
#
# The pull_request parameters that reviews.yml does not state are this
# repository's choices, not GitHub defaults: GitHub's ruleset docs
# (docs.github.com/en/rest/repos/rules) mark every pull_request parameter
# required and give none. They match what classic protection held: no last-push
# approval and no thread resolution. The merge method is the branch's: merge
# commits into the production branch, squash merges into every other.
prod="${PROD_BRANCH:-prod}"
ruleset() { # ruleset <merge method> <branch>
  local method="$1" branch="$2" checks
  checks="$(checks_of "$branch")"
  jq -cn --arg checks "$checks" --argjson review "$review_json" --arg name "merge rules: $branch" --arg method "$method" --args '
    ($checks | split("\n") | map(select(length > 0))) as $names
    | {
        name: $name,
        target: "branch",
        enforcement: "active",
        bypass_actors: [{actor_id: 5, actor_type: "RepositoryRole", bypass_mode: "always"}],
        conditions: {ref_name: {include: ($ARGS.positional | map("refs/heads/" + .)), exclude: []}},
        rules: [
          {type: "non_fast_forward"},
          {type: "deletion"},
          {type: "pull_request", parameters: {
            required_approving_review_count: $review.approvals,
            require_code_owner_review: $review.code_owners,
            dismiss_stale_reviews_on_push: $review.dismiss_stale,
            require_last_push_approval: false,
            required_review_thread_resolution: false,
            allowed_merge_methods: [$method]
          }},
          {
            type: "required_status_checks",
            parameters: {
              strict_required_status_checks_policy: false,
              required_status_checks: ($names | map({context: .}))
            }
          }
        ]
      }
  ' "$branch"
}
for branch in "$@"; do
  if [ "$branch" = "$prod" ]; then ruleset merge "$branch"; else ruleset squash "$branch"; fi
done
