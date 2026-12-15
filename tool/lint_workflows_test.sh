#!/usr/bin/env bash
# Proves tool/lint_workflows.sh offline: a workflow with rows jobs has one gate job named gate: <workflow name>, always run, needing every other job; a workflow that calls run-classes has exactly one weekly and one monthly schedule, and no other. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
lint="$here/lint_workflows.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

# new_repo <dir>: an empty git repository with a workflows folder.
new_repo() {
  mkdir -p "$1/.github/workflows"
  git -C "$1" init -q
}

# lint <dir>: runs the workflow lint in the repository <dir>; its output is in $out.
lint() { out=$(cd "$1" && bash "$lint" 2>&1) || true; }

# gate_section: the rows-gate rule's section of a lint run.
gate_section() {
  awk '/^── a workflow with rows jobs/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}

# schedule_section: the run-classes rule's section of a lint run.
schedule_section() {
  awk '/^── a workflow that calls run-classes/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}

# flagged <section> <text> <message>: the section prints the text.
flagged() { grep -qF -- "$2" <<<"$1" || fail "$3: '$2' not printed: $1"; }

# clean <section> <message>: the section says it is clean.
clean() { grep -qF -- "  clean — " <<<"$1" || fail "$2: section is not clean: $1"; }

rows_base='  rows-base:
    name: "capability: Demo"
    needs: classes
    if: contains(fromJSON(needs.classes.outputs.classes), '"'"'base'"'"')
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo row'

classes_job='  classes:
    name: "run: Row classes"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo classes'

# --- the gate's shape -------------------------------------------------------

repo="$work/gate-good"
new_repo "$repo"
{
  printf 'name: Demo\non:\n  pull_request:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
  cat <<'YAML'
  gate:
    name: "gate: Demo"
    needs: [classes, rows-base]
    if: always()
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo gate
YAML
} > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
grep -q . <<<"$(gate_section "$out")" || fail "the gate rule printed no section: $out"
clean "$(gate_section "$out")" "a gate that needs every job, always run"
echo "ok: a gate that needs every job and is always run passes"

repo="$work/gate-not-always"
new_repo "$repo"
{
  printf 'name: Demo\non:\n  pull_request:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
  cat <<'YAML'
  gate:
    name: "gate: Demo"
    needs: [classes, rows-base]
    if: success()
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo gate
YAML
} > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
flagged "$(gate_section "$out")" "gate job gate must be if: always()" "a gate without if: always()"
echo "ok: a gate without if: always() is a finding"

repo="$work/gate-misses-a-job"
new_repo "$repo"
{
  printf 'name: Demo\non:\n  pull_request:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
  cat <<'YAML'
  gate:
    name: "gate: Demo"
    needs: [classes]
    if: always()
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo gate
YAML
} > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
flagged "$(gate_section "$out")" "gate job gate does not need job rows-base" "a gate that misses a rows job"
echo "ok: a gate that does not need a rows job is a finding"

repo="$work/gate-absent"
new_repo "$repo"
{
  printf 'name: Demo\non:\n  pull_request:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
} > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
flagged "$(gate_section "$out")" "has no job named 'gate: Demo'" "a workflow with rows jobs and no gate"
echo "ok: a workflow with rows jobs and no gate is a finding"

repo="$work/gate-two"
new_repo "$repo"
{
  printf 'name: Demo\non:\n  pull_request:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
  cat <<'YAML'
  gate:
    name: "gate: Demo"
    needs: [classes, rows-base]
    if: always()
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo gate
  second:
    name: "gate: Demo"
    needs: [classes, rows-base]
    if: always()
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo gate
YAML
} > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
flagged "$(gate_section "$out")" "two jobs are named 'gate: Demo'" "two gates"
echo "ok: two gate jobs are a finding"

repo="$work/gate-no-name"
new_repo "$repo"
{
  printf 'on:\n  pull_request:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
} > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
flagged "$(gate_section "$out")" "has no name; its gate is named gate: <workflow name>" "a workflow with rows jobs and no name"
echo "ok: a workflow with rows jobs and no name is a finding"

repo="$work/gate-no-rows"
new_repo "$repo"
{
  printf 'name: Demo\non:\n  pull_request:\njobs:\n%s\n' "$classes_job"
} > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
clean "$(gate_section "$out")" "a workflow without rows jobs"
echo "ok: a workflow without rows jobs needs no gate"

# --- the run-classes schedules ----------------------------------------------

# schedule_workflow <dir> <cron lines>: a workflow that calls run-classes, with the given schedule lines.
schedule_workflow() {
  {
    printf 'name: Demo\non:\n  pull_request:\n  schedule:\n%s\n  workflow_dispatch:\n' "$2"
    cat <<'YAML'
permissions: {}
jobs:
  classes:
    name: "run: Row classes"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - uses: ./actions/run-classes
YAML
  } > "$1/.github/workflows/demo.yml"
}

repo="$work/schedule-good"
new_repo "$repo"
schedule_workflow "$repo" "    - cron: '17 4 * * 1'
    - cron: '17 3 1 * *'"
git -C "$repo" add -A
lint "$repo"
clean "$(schedule_section "$out")" "one weekly and one monthly schedule"
echo "ok: one weekly and one monthly schedule passes"

repo="$work/schedule-three"
new_repo "$repo"
schedule_workflow "$repo" "    - cron: '17 4 * * 1'
    - cron: '17 3 1 * *'
    - cron: '0 0 * * 6'"
git -C "$repo" add -A
lint "$repo"
flagged "$(schedule_section "$out")" "has 3 schedule crons, 2 weekly and 1 monthly" "a third schedule"
echo "ok: a third schedule is a finding"

repo="$work/schedule-weekly-only"
new_repo "$repo"
schedule_workflow "$repo" "    - cron: '17 4 * * 1'"
git -C "$repo" add -A
lint "$repo"
flagged "$(schedule_section "$out")" "has 1 schedule crons, 1 weekly and 0 monthly" "no monthly schedule"
echo "ok: a missing monthly schedule is a finding"

repo="$work/schedule-two-weekly"
new_repo "$repo"
schedule_workflow "$repo" "    - cron: '17 4 * * 1'
    - cron: '17 4 * * 5'"
git -C "$repo" add -A
lint "$repo"
flagged "$(schedule_section "$out")" "has 2 schedule crons, 2 weekly and 0 monthly" "two weekly schedules"
echo "ok: two weekly schedules are a finding"

repo="$work/schedule-daily"
new_repo "$repo"
schedule_workflow "$repo" "    - cron: '17 4 * * *'
    - cron: '17 3 1 * *'"
git -C "$repo" add -A
lint "$repo"
flagged "$(schedule_section "$out")" "neither weekly (a weekday, no day of month) nor monthly (a day of month)" "a daily schedule"
echo "ok: a daily schedule is a finding"

repo="$work/schedule-not-run-classes"
new_repo "$repo"
{
  printf 'name: Demo\non:\n  schedule:\n    - cron: '"'"'17 4 * * *'"'"'\njobs:\n  build:\n    name: "build: Demo"\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    steps:\n      - run: echo build\n'
} > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
clean "$(schedule_section "$out")" "a workflow that does not call run-classes"
echo "ok: a workflow that does not call run-classes is not held to the schedules"

echo "lint_workflows_test: all cases pass"
