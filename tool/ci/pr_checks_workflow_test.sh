#!/usr/bin/env bash
# Tests: .github/workflows/pr-checks.yml .github/workflows/pull-request.yml
# Holds which reusable workflow each job is in. A job that reads the tree alone
# is pr-checks.yml's: its caller also runs on a push and on a schedule, so no
# job there may depend on an event. A job that reads the pull request itself
# (its title, its branches, the rules of its base) is pull-request.yml's, whose
# caller every edit starts: such a job runs on every run, since a skipped job
# would pass under a gate. A new job is put in one of the two lists, or this
# test fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
tree_wf="$here/../../.github/workflows/pr-checks.yml"
pull_wf="$here/../../.github/workflows/pull-request.yml"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

command -v yq >/dev/null 2>&1 || fail "yq is required to read the workflows"

read_pull="conventional-commit promotion-check required-checks"
read_tree="tracked-files changelog-check workflow-lint"

# holds <file> <jobs>: the workflow has exactly these jobs.
holds() {
  local listed jobs
  listed="$(tr ' ' '\n' <<< "$2" | LC_ALL=C sort)"
  jobs="$(yq -r '.jobs | keys | .[]' "$1" | LC_ALL=C sort)"
  [ "$listed" = "$jobs" ] || fail "${1##*/} has $(tr '\n' ' ' <<< "$jobs"), the list holds $2"
  ok "every job of ${1##*/} is in its list"
}
holds "$tree_wf" "$read_tree"
holds "$pull_wf" "$read_pull"

for job in $read_tree; do
  got="$(yq -r ".jobs[\"$job\"].if // \"\"" "$tree_wf")"
  case "$got" in
    *github.event*) fail "$job reads the tree alone, so no event skips it: its if is '$got'" ;;
  esac
  ok "$job runs on every event"
done

for job in $read_pull; do
  got="$(yq -r ".jobs[\"$job\"].if // \"\"" "$pull_wf")"
  [ -z "$got" ] || fail "$job is judged on every run of its caller, so it has no if: '$got'"
  ok "$job runs on every run"
done

[ "$(yq -r '.on | keys | .[]' "$pull_wf")" = workflow_call ] || fail "pull-request.yml is started by a call alone"
ok "pull-request.yml is started by a call alone"

echo "pr_checks_workflow_test: all cases pass"
