#!/usr/bin/env bash
# Prints the JSON of one repository ruleset that requires the checks
# required_checks.sh computes from a tree, on the branches named. Every
# protected branch gets the same checks, so one ruleset covers them all; what
# differs between dev and prod is the classes a run takes, never this list.
# The ruleset also carries `non_fast_forward` (no force push) and `deletion`
# (no delete) on each branch: check_required_checks.sh refuses a branch without
# them, since the classic branch protection is not the place for them. Its one
# pull_request rule (approvals, code owners, stale dismissal) comes from the
# repository's .github/reviews.yml, and it carries the repository admin's bypass.
# The merge rules and their reasons are in docs/ARCHITECTURE.md.
#
# Applying it stays a person's act, with an admin token, from the repository:
#   bash .ci-tool/tool/ci/print_ruleset.sh . dev prod > ruleset.json
#   gh api --method POST repos/OWNER/REPO/rulesets --input ruleset.json
# Printing needs no token. A tree with no computed check is refused.
#
# Usage: print_ruleset.sh <root> <branch>...
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "$#" -lt 2 ]; then
  echo "print_ruleset: usage: print_ruleset.sh <root> <branch>..." >&2
  exit 1
fi
root="$1"
shift

checks="$(bash "$here/required_checks.sh" "$root")"
if [ -z "$checks" ]; then
  echo "print_ruleset: $root computes no required check: no gate job and no pull request caller of pr-checks" >&2
  exit 1
fi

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
review=null
if [ -f "$reviews" ]; then
  command -v yq > /dev/null 2>&1 || { echo "print_ruleset: reading $reviews needs yq" >&2; exit 1; }
  json="$(yq -o=json '.' "$reviews")"
  if ! jq -e '
    type == "object"
    and ((keys - ["approvals", "code_owners", "dismiss_stale"]) | length) == 0
    and (.approvals | type == "number" and . == floor and . >= 0)
    and (.code_owners | type == "boolean")
    and (.dismiss_stale | type == "boolean")
  ' <<< "$json" > /dev/null; then
    echo "print_ruleset: $reviews must hold approvals (a whole number, 0 or more), code_owners and dismiss_stale (true or false), and no other key" >&2
    exit 1
  fi
  if [ "$(jq -r '.code_owners' <<< "$json")" = true ] && [ -z "$owners" ]; then
    echo "print_ruleset: $reviews sets code_owners: true, and $root has no CODEOWNERS file for it to read" >&2
    exit 1
  fi
  # The three that reviews.yml does not state are this repository's choices, not
  # GitHub defaults: GitHub's ruleset docs (docs.github.com/en/rest/repos/rules,
  # read 2026-12-15) mark every pull_request parameter required and give none.
  # They match what classic protection held: no last-push approval and no thread
  # resolution. All three merge methods are listed, so the ruleset narrows none;
  # the repository's own merge settings decide which are used.
  review="$(jq -c '{
    required_approving_review_count: .approvals,
    require_code_owner_review: .code_owners,
    dismiss_stale_reviews_on_push: .dismiss_stale,
    require_last_push_approval: false,
    required_review_thread_resolution: false,
    allowed_merge_methods: ["merge", "squash", "rebase"]
  }' <<< "$json")"
elif [ -n "$owners" ]; then
  echo "print_ruleset: $owners names code owners, and $reviews is missing: state the review rule there (approvals, code_owners, dismiss_stale)" >&2
  exit 1
fi

# The bypass is printed, not added by hand at apply time: the repository admin
# role (id 5) may bypass every rule of the ruleset, always. This is the ruleset
# form of classic protection's enforce_admins: false, so an admin can still push
# a repair that the rules would refuse.
jq -n --arg checks "$checks" --argjson review "$review" --args '
  ($checks | split("\n") | map(select(length > 0))) as $names
  | {
      name: "merge rules",
      target: "branch",
      enforcement: "active",
      bypass_actors: [{actor_id: 5, actor_type: "RepositoryRole", bypass_mode: "always"}],
      conditions: {ref_name: {include: ($ARGS.positional | map("refs/heads/" + .)), exclude: []}},
      rules: (
        [{type: "non_fast_forward"}, {type: "deletion"}]
        + (if $review == null then [] else [{type: "pull_request", parameters: $review}] end)
        + [{
          type: "required_status_checks",
          parameters: {
            strict_required_status_checks_policy: false,
            required_status_checks: ($names | map({context: .}))
          }
        }]
      )
    }
' "$@"
