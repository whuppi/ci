#!/usr/bin/env bash
# The required status checks a repository's pull requests must pass, computed
# from its tree, one name a line, sorted, each printed once:
#   every job named `gate: …` in a workflow that runs on pull_request;
#   every job of the reusable pr-checks.yml that such a workflow calls, named
#   `<caller job name> / <job name>`, the caller's name being its `name:` or,
#   without one, its key.
#
# The form `<caller> / <job>` is not stated on GitHub's reuse-workflows page
# (docs.github.com/en/actions/how-tos/reuse-automations/reuse-workflows, read
# 2026-12-15, which says nothing of check names). It is what a called
# workflow's jobs show as, per kalonji-tools/purba#918, whose search snippet
# reads "Its jobs belong to the caller's run. Each job is named <caller job
# name> / <called job ...", and github community discussion 170628. Confirm it
# on a pull request's check list when the first run of a consumer shows it.
#
# The reusable workflow is the pr-checks.yml beside this script's own checkout
# of whuppi/ci, so the names come from the version that runs the script. PR_CHECKS
# names another file (the tests do).
#
# Usage: required_checks.sh [root]   (default root: the current directory)
# Needs yq and jq; exits 1 when a caller finds no reusable file to read.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="${1:-.}"
pr_checks="${PR_CHECKS:-$here/../../.github/workflows/pr-checks.yml}"
command -v yq > /dev/null 2>&1 || { echo "required_checks: yq is required to read the workflows" >&2; exit 1; }

expected=""
callers=""
for wf in "$root"/.github/workflows/*.yml; do
  [ -f "$wf" ] || continue
  json="$(yq -o=json '.' "$wf")"
  if ! jq -e '(.on // {}) | if type == "object" then has("pull_request") elif type == "array" then index("pull_request") != null else . == "pull_request" end' <<< "$json" > /dev/null; then
    continue
  fi
  expected="$expected$(jq -r '(.jobs // {}) | to_entries[] | (.value.name // .key) | select(startswith("gate: "))' <<< "$json")"$'\n'
  callers="$callers$(jq -r '(.jobs // {}) | to_entries[] | select((.value.uses // "") | test("pr-checks[.]yml(@|$)")) | (.value.name // .key)' <<< "$json")"$'\n'
done

if [ -n "$(printf '%s' "$callers" | sed '/^$/d')" ]; then
  if [ ! -f "$pr_checks" ]; then
    echo "required_checks: a workflow calls pr-checks.yml but $pr_checks is not there" >&2
    exit 1
  fi
  jobs="$(yq -r '(.jobs // {}) | to_entries[] | (.value.name // .key)' "$pr_checks")"
  while IFS= read -r caller; do
    [ -n "$caller" ] || continue
    while IFS= read -r job; do
      [ -n "$job" ] || continue
      expected="$expected$caller / $job"$'\n'
    done <<< "$jobs"
  done <<< "$callers"
fi

printf '%s' "$expected" | sed '/^$/d' | LC_ALL=C sort -u
