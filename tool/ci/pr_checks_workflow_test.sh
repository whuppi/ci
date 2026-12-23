#!/usr/bin/env bash
# Tests: .github/workflows/pr-checks.yml
# Holds which jobs of pr-checks.yml need a pull request. A caller's workflow
# also runs on a push and on a schedule, where no pull request is: a job that
# reads one carries the condition and is skipped there, so it cannot turn the
# caller's gate red. A job that reads the tree alone carries no such condition
# and runs everywhere, so no run loses it. A new job is put in one of the two
# lists, or this test fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
wf="$here/../../.github/workflows/pr-checks.yml"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

command -v yq >/dev/null 2>&1 || fail "yq is required to read the workflow"

need_pr="conventional-commit promotion-check required-checks"
read_tree="tracked-files changelog-check workflow-lint"
condition='github.event.pull_request'

listed="$(printf '%s\n' $need_pr $read_tree | LC_ALL=C sort)"
jobs="$(yq -r '.jobs | keys | .[]' "$wf" | LC_ALL=C sort)"
[ "$listed" = "$jobs" ] || fail "every job is decided here: the workflow has $(echo $jobs), the lists hold $(echo $listed)"
ok "every job of the workflow is in one of the two lists"

for job in $need_pr; do
  got="$(yq -r ".jobs[\"$job\"].if // \"\"" "$wf")"
  [ "$got" = "$condition" ] || fail "$job reads the pull request, so its if is '$condition', not '$got'"
  ok "$job runs only on a pull request"
done

for job in $read_tree; do
  got="$(yq -r ".jobs[\"$job\"].if // \"\"" "$wf")"
  case "$got" in
    *github.event*) fail "$job reads the tree alone, so no event skips it: its if is '$got'" ;;
  esac
  ok "$job runs on every event"
done

echo "pr_checks_workflow_test: all cases pass"
