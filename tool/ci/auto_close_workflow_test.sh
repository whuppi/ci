#!/usr/bin/env bash
# Tests: .github/workflows/auto-close.yml
# Proves the rules of .github/workflows/auto-close.yml that a text check can
# hold: the window is two inputs with defaults 4 and 3 and no literal day count
# in the sweep or in a notice; the label is fix-released everywhere and resolved
# nowhere; the keep-open job does not drop a closed issue; the arm job runs the
# checked script. The behaviour of the scripts is proved by their own tests.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
wf="$here/../../.github/workflows/auto-close.yml"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

grep -E 'DAYS_(BEFORE|AFTER)_REMINDER: *[0-9]' "$wf" > "$dir/literal" || true
[ ! -s "$dir/literal" ] || fail "a literal day count in the sweep: $(cat "$dir/literal")"
ok "the sweep takes its days from the inputs, not a literal"

grep -A7 '^      days-before-reminder:' "$wf" | grep -F 'default: 4' > /dev/null || fail "days-before-reminder is not an input with default 4"
grep -A7 '^      days-after-reminder:' "$wf" | grep -F 'default: 3' > /dev/null || fail "days-after-reminder is not an input with default 3"
ok "the window is two inputs, 4 and 3 by default"

grep -Ei 'closes after [0-9]' "$wf" > "$dir/literal" || true
[ ! -s "$dir/literal" ] || fail "a notice with a literal count: $(cat "$dir/literal")"
grep -F 'Closes after $DAYS_AFTER_REMINDER days without a reply.' "$here/sweep_fixed_issues.sh" > /dev/null || fail "the sweep's reminder does not state its window"
grep -F 'DAYS_BEFORE_REMINDER: ${{ inputs.days-before-reminder }}' "$wf" > /dev/null || fail "the arm job does not get the first input"
grep -F 'DAYS_AFTER_REMINDER: ${{ inputs.days-after-reminder }}' "$wf" > /dev/null || fail "the arm job does not get the second input"
ok "every notice is written from the inputs"

grep -nw 'resolved' "$wf" > "$dir/resolved" || true
[ ! -s "$dir/resolved" ] || fail "the old label is still named: $(cat "$dir/resolved")"
ok "the old label is named nowhere in the workflow"

grep -F "github.event.issue.state == 'open'" "$wf" > /dev/null && fail "the keep-open job still drops closed issues"
ok "the keep-open job runs on a closed issue too"

grep -F 'bash .ci-tool/tool/ci/fix_released_arm.sh' "$wf" > /dev/null || fail "the arm job does not run its checked script"
grep -F 'bash .ci-tool/tool/ci/keep_open_issue.sh' "$wf" > /dev/null || fail "the keep-open job does not run its checked script"
grep -F 'bash .ci-tool/tool/ci/sweep_fixed_issues.sh' "$wf" > /dev/null || fail "the sweep job does not run its script"
ok "each job runs the script their test proves"

grep -F 'bash .ci-tool/tool/ci/lifecycle_names.sh >> "$GITHUB_OUTPUT"' "$wf" > /dev/null || fail "the names job does not read the table by role"
grep -F 'needs.names.outputs.fixed' "$wf" > /dev/null || fail "no job takes the fixed-stage label from the names job"
ok "the label names come from the table, read once by the names job"

echo "auto_close_workflow_test: all cases pass"
