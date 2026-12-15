#!/usr/bin/env bash
# Proves tool/lint_workflows.sh offline: a job of a workflow with a gate job is one of the four kinds, a plan or static job has one shape, a workflow with a gate job or rows jobs has one gate job named gate: <workflow name>, always run, needing every other job, and a workflow that calls plan has exactly one weekly and one monthly schedule, and no other. Run by `make test-tools`.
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

# gate_section: the gate rule's section of a lint run.
gate_section() {
  awk '/^── a workflow with a gate job or rows jobs/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}

# kinds_section: the four-kinds rule's section of a lint run.
kinds_section() {
  awk '/^── every job with steps in a workflow with a gate job/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}

# shape_section: the plan and static job shape rule's section of a lint run.
shape_section() {
  awk '/^── a plan or static job of a workflow with a gate job/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}

# schedule_section: the plan rule's section of a lint run.
schedule_section() {
  awk '/^── a workflow that calls plan/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}

# flagged <section> <text> <message>: the section prints the text.
flagged() { grep -qF -- "$2" <<<"$1" || fail "$3: '$2' not printed: $1"; }

# clean <section> <message>: the section says it is clean.
clean() { grep -qF -- "  clean — " <<<"$1" || fail "$2: section is not clean: $1"; }

rows_base='  # support:begin rows
  rows-base:
    name: "Demo row"
    needs: classes
    if: contains(fromJSON(needs.classes.outputs.classes), '"'"'base'"'"')
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo row
  # support:end rows'

classes_job='  classes:
    name: "plan: Row classes"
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
clean "$(kinds_section "$out")" "the kinds of a gate workflow whose jobs are plan, static, gate and a row between the markers"
clean "$(shape_section "$out")" "the shape of a plan job on the gate's runner"
echo "ok: a gate that needs every job and is always run passes, and so do the kinds and the shape"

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

# --- the plan schedules ----------------------------------------------

# schedule_workflow <dir> <cron lines>: a workflow that calls plan, with the given schedule lines.
schedule_workflow() {
  {
    printf 'name: Demo\non:\n  pull_request:\n  schedule:\n%s\n  workflow_dispatch:\n' "$2"
    cat <<'YAML'
permissions: {}
jobs:
  classes:
    name: "plan: Row classes"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - uses: ./actions/plan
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

repo="$work/schedule-not-plan"
new_repo "$repo"
{
  printf 'name: Demo\non:\n  schedule:\n    - cron: '"'"'17 4 * * *'"'"'\njobs:\n  build:\n    name: "build: Demo"\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    steps:\n      - run: echo build\n'
} > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
clean "$(schedule_section "$out")" "a workflow that does not call plan"
echo "ok: a workflow that does not call plan is not held to the schedules"

# --- the four kinds of job, and the shape of a plan or static job ----------

# gate_wf <dir> <jobs>: a workflow named Demo, on pull_request, with the given jobs.
gate_wf() {
  printf 'name: Demo\non:\n  pull_request:\njobs:\n%s\n' "$2" > "$1/.github/workflows/demo.yml"
}

gate_over='  gate:
    name: "gate: Demo"
    needs: [classes, cap]
    if: always()
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo gate'

cap_job='  cap:
    name: "static: Demo check"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo cap'

typed_job='  cap:
    name: "capability: Demo"
    needs: classes
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo cap'

repo="$work/kinds-typed-job"
new_repo "$repo"
gate_wf "$repo" "$classes_job
$typed_job
$gate_over"
git -C "$repo" add -A
lint "$repo"
flagged "$(kinds_section "$out")" "job cap takes a machine but is no plan:, static: or gate: job" "a typed machine job outside the markers"
echo "ok: a typed machine job outside the markers is a finding"

repo="$work/kinds-typed-matrix"
new_repo "$repo"
gate_wf "$repo" "$classes_job
  rows-base:
    name: \${{ matrix.name }}
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    strategy:
      matrix:
        include:
          - { name: Demo row, runner: ubuntu-24.04 }
    steps:
      - run: echo row
$cap_job
$gate_over"
git -C "$repo" add -A
lint "$repo"
flagged "$(kinds_section "$out")" "job rows-base takes a machine but is no plan:, static: or gate: job" "a typed matrix outside the markers"
echo "ok: a typed matrix outside the markers is a finding"

repo="$work/kinds-plan-static-gate"
new_repo "$repo"
gate_wf "$repo" "$classes_job
$cap_job
$gate_over"
git -C "$repo" add -A
lint "$repo"
clean "$(kinds_section "$out")" "a plan, a static and a gate job"
clean "$(shape_section "$out")" "a plan and a static job on the gate's runner"
echo "ok: a plan job, a static job and a gate job on the gate's runner pass"

repo="$work/shape-other-runner"
new_repo "$repo"
gate_wf "$repo" "  classes:
    name: \"plan: Row classes\"
    runs-on: ubuntu-22.04
    timeout-minutes: 5
    steps:
      - run: echo classes
$cap_job
$gate_over"
git -C "$repo" add -A
lint "$repo"
flagged "$(shape_section "$out")" "job classes runs on 'ubuntu-22.04'" "a plan job on another runner"
echo "ok: a plan job on another runner than the gate is a finding"

repo="$work/shape-strategy"
new_repo "$repo"
gate_wf "$repo" "  classes:
    name: \"plan: Row classes\"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    strategy:
      matrix:
        include:
          - { name: one }
    steps:
      - run: echo classes
$cap_job
$gate_over"
git -C "$repo" add -A
lint "$repo"
flagged "$(shape_section "$out")" "job classes has a strategy" "a plan job with a matrix"
echo "ok: a plan job with a strategy is a finding"

repo="$work/shape-capability-step"
new_repo "$repo"
gate_wf "$repo" "$classes_job
  cap:
    name: \"static: Demo check\"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - uses: ./actions/capabilities/demo
$gate_over"
git -C "$repo" add -A
lint "$repo"
flagged "$(shape_section "$out")" "job cap uses a capability or the row action" "a static job that runs a capability"
echo "ok: a static job that uses a capability is a finding"

repo="$work/shape-gate-expression"
new_repo "$repo"
gate_wf "$repo" "$classes_job
$cap_job
  gate:
    name: \"gate: Demo\"
    needs: [classes, cap]
    if: always()
    runs-on: \${{ vars.RUNNER }}
    timeout-minutes: 5
    steps:
      - run: echo gate"
git -C "$repo" add -A
lint "$repo"
flagged "$(shape_section "$out")" "gate job gate has no literal runs-on" "a gate with an expression for its runner"
echo "ok: a gate whose runner is an expression is a finding"

repo="$work/gate-only-misses-a-job"
new_repo "$repo"
gate_wf "$repo" "$classes_job
$cap_job
  gate:
    name: \"gate: Demo\"
    needs: [classes]
    if: always()
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo gate"
git -C "$repo" add -A
lint "$repo"
flagged "$(gate_section "$out")" "gate job gate does not need job cap" "a gate-only workflow whose gate misses a job"
echo "ok: a workflow with a gate and no rows, whose gate misses a job, is a finding"

repo="$work/gate-only-clean"
new_repo "$repo"
gate_wf "$repo" "$classes_job
$cap_job
$gate_over"
git -C "$repo" add -A
lint "$repo"
clean "$(gate_section "$out")" "a gate-only workflow whose gate needs every job"
echo "ok: a workflow with a gate and no rows, whose gate needs every job, passes"

# --- a capability job is refused in every workflow ----------------------------

# capability_section: the capability rule's section of a lint run.
capability_section() {
  awk '/^── no job of any workflow is named capability/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}

capability_job='  cap:
    name: "capability: Demo"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo cap'

repo="$work/capability-no-gate"
new_repo "$repo"
printf 'name: Demo\non:\n  pull_request:\njobs:\n%s\n' "$capability_job" > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
flagged "$(capability_section "$out")" "job cap is named 'capability: Demo'" "a capability job in a workflow without a gate"
echo "ok: a capability job in a workflow without a gate is a finding"

repo="$work/capability-reusable"
new_repo "$repo"
printf 'name: Demo\non:\n  workflow_call:\njobs:\n%s\n' "$capability_job" > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
flagged "$(capability_section "$out")" "job cap is named 'capability: Demo'" "a capability job in a reusable workflow"
echo "ok: a capability job in a reusable workflow is a finding"

repo="$work/capability-clean"
new_repo "$repo"
gate_wf "$repo" "$classes_job
$cap_job
$gate_over"
git -C "$repo" add -A
lint "$repo"
clean "$(capability_section "$out")" "a workflow with no capability job"
echo "ok: a workflow with no capability job passes"

echo "lint_workflows_test: all cases pass"
