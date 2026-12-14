#!/usr/bin/env bash
# Prints the JSON of one repository ruleset that requires the checks
# required_checks.sh computes from a tree, on the branches named. Every
# protected branch gets the same checks, so one ruleset covers them all; what
# differs between dev and prod is the classes a run takes, never this list.
#
# Applying it stays a person's act, with an admin token, from the repository:
#   bash .whuppi-ci/tool/ci/print_ruleset.sh . dev prod > ruleset.json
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

jq -n --arg checks "$checks" --args '
  ($checks | split("\n") | map(select(length > 0))) as $names
  | {
      name: "required checks",
      target: "branch",
      enforcement: "active",
      conditions: {ref_name: {include: ($ARGS.positional | map("refs/heads/" + .)), exclude: []}},
      rules: [{
        type: "required_status_checks",
        parameters: {
          strict_required_status_checks_policy: false,
          required_status_checks: ($names | map({context: .}))
        }
      }]
    }
' "$@"
