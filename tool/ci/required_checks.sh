#!/usr/bin/env bash
# The required status checks a pull request into a branch must pass, computed
# from a repository's tree, one name a line, sorted, each printed once: every
# job named `gate: …` in a workflow that runs on pull_request or pull_request_target, under the name
# it carries on a pull request into that branch. A gate's name ends with the
# base branch, written as the expression of gate_name_lib.sh, so a gate judged for
# one branch never answers for another. The jobs a gate judges, a reusable
# workflow's among them, are its needs, so a failure in any of them fails the
# gate and no caller's job name is required.
#
# A gate name with any other expression is refused: its name on a pull request
# cannot be computed from the tree.
#
# Usage: required_checks.sh <root> <base branch>
# Needs yq and jq.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$here/gate_name_lib.sh"

if [ "$#" -ne 2 ] || [ -z "$2" ]; then
  echo "required_checks: usage: required_checks.sh <root> <base branch>" >&2
  exit 2
fi
root="$1"
base="$2"
[ -d "$root" ] && [ -r "$root" ] || { echo "required_checks: no such folder: $root" >&2; exit 2; }
command -v yq > /dev/null 2>&1 || { echo "required_checks: yq is required to read the workflows" >&2; exit 1; }

expected=""
for wf in "$root"/.github/workflows/*.yml; do
  [ -f "$wf" ] || continue  # passes: a pattern that matched no workflow
  json="$(yq -o=json '.' "$wf")"
  # pull_request_target is the strangers' workflow: its gate answers for the same
  # pull request, beside the others.
  if ! jq -e '(.on // {}) as $on | ["pull_request", "pull_request_target"] | any(. as $e | $on | if type == "object" then has($e) elif type == "array" then index($e) != null else . == $e end)' <<< "$json" > /dev/null; then
    continue
  fi
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    name="$(gate_name_into "$name" "$base")"
    case "$name" in
      *'${{'*)
        echo "required_checks: $wf: the gate name '$name' holds an expression other than the base branch's, so its name on a pull request cannot be computed" >&2
        exit 1
        ;;
    esac
    expected="$expected$name"$'\n'
  done < <(jq -r '(.jobs // {}) | to_entries[] | (.value.name // .key) | select(startswith("gate: "))' <<< "$json")
done

printf '%s' "$expected" | sed '/^$/d' | LC_ALL=C sort -u
