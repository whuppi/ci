#!/usr/bin/env bash
# Proves tool/lint_workflows.sh offline: a job of a workflow with a gate job is one of the four kinds, a plan or static job has one shape, a workflow with a gate job or rows jobs has one gate job named gate: <workflow name>, always run, needing every other job; on a pull request the gate's name ends with the base branch, an edit starts the workflow that calls pull-request.yml, and no other workflow with a gate, and a workflow that calls plan has exactly one weekly and one monthly schedule, and no other. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
lint="$here/lint_workflows.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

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
  awk '/^── a workflow with generated rows, whose plan/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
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
  printf 'name: Demo\non:\n  push:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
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
  printf 'name: Demo\non:\n  push:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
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
  printf 'name: Demo\non:\n  push:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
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
  printf 'name: Demo\non:\n  push:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
} > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
flagged "$(gate_section "$out")" "has no job named 'gate: Demo'" "a workflow with rows jobs and no gate"
echo "ok: a workflow with rows jobs and no gate is a finding"

repo="$work/gate-two"
new_repo "$repo"
{
  printf 'name: Demo\non:\n  push:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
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
  printf 'on:\n  push:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
} > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
flagged "$(gate_section "$out")" "has no name; its gate is named gate: <workflow name>" "a workflow with rows jobs and no name"
echo "ok: a workflow with rows jobs and no name is a finding"

repo="$work/gate-no-rows"
new_repo "$repo"
{
  printf 'name: Demo\non:\n  push:\njobs:\n%s\n' "$classes_job"
} > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
clean "$(gate_section "$out")" "a workflow without rows jobs"
echo "ok: a workflow without rows jobs needs no gate"

# --- the plan schedules ----------------------------------------------

# schedule_workflow <dir> <cron lines>: a workflow that calls plan, with the given schedule lines.
schedule_workflow() {
  {
    printf 'name: Demo\non:\n  push:\n  schedule:\n%s\n  workflow_dispatch:\n' "$2"
    cat <<'YAML'
permissions: {}
jobs:
  classes:
    name: "plan: Row classes"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - uses: ./actions/plan
  rows-base:
    name: "row: Demo"
    needs: classes
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo rows
YAML
  } > "$1/.github/workflows/demo.yml"
}

# A manual runner pick: a workflow that calls plan and has no rows states no schedule.
repo="$work/schedule-pick-only"
new_repo "$repo"
cat > "$repo/.github/workflows/demo.yml" <<'YAML'
name: Demo
on:
  workflow_dispatch:
permissions: {}
jobs:
  pick:
    name: "plan: Pick a runner"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - uses: ./actions/plan
YAML
lint "$repo"
clean "$(schedule_section "$out")" "a workflow with no rows needs no schedule"
echo "ok: a workflow that calls plan and has no rows needs no schedule"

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

# gate_wf <dir> <jobs>: a workflow named Demo, on push, with the given jobs.
gate_wf() {
  printf 'name: Demo\non:\n  push:\njobs:\n%s\n' "$2" > "$1/.github/workflows/demo.yml"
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

# A job with a job-level uses: has no runs-on to check, whether the workflow it
# calls is this repository's or a package's pinned release of whuppi/ci. The
# package shape is the one a package's pull-request gate has.
reusable_gate='  gate:
    name: "gate: Demo"
    needs: [classes, pull-request-checks]
    if: always()
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo gate'

repo="$work/shape-package-reusable-call"
new_repo "$repo"
gate_wf "$repo" "$classes_job
  pull-request-checks:
    name: \"static: Pull request checks\"
    permissions:
      contents: read
    uses: whuppi/ci/.github/workflows/pr-checks.yml@v11.0.0
$reusable_gate"
git -C "$repo" add -A
lint "$repo"
clean "$(shape_section "$out")" "a package's job-level uses of whuppi/ci's pr-checks"
echo "ok: a package's job-level uses of whuppi/ci's pr-checks passes the shape rule"

repo="$work/shape-local-reusable-call"
new_repo "$repo"
gate_wf "$repo" "$classes_job
  pull-request-checks:
    name: \"static: Pull request checks\"
    uses: ./.github/workflows/pr-checks.yml
$reusable_gate"
git -C "$repo" add -A
lint "$repo"
clean "$(shape_section "$out")" "this repository's job-level uses of its own pr-checks"
echo "ok: a job-level uses of a workflow of this repository passes the shape rule"

repo="$work/shape-static-steps-no-runs-on"
new_repo "$repo"
gate_wf "$repo" "$classes_job
  cap:
    name: \"static: Demo check\"
    steps:
      - run: echo cap
$reusable_gate"
git -C "$repo" add -A
lint "$repo"
flagged "$(shape_section "$out")" "job cap runs on '-'" "a static job with steps and no runs-on"
echo "ok: a static job with steps and no runs-on is still a finding"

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
printf 'name: Demo\non:\n  push:\njobs:\n%s\n' "$capability_job" > "$repo/.github/workflows/demo.yml"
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

# --- rows in a workflow of one's own wait for a ready pull request -----------
draft_section() { awk '/^── a job that takes rows of a check runs on no draft/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"; }
# own <dir> <on: block> <if line of the job, or empty>
own() {
  new_repo "$1"
  printf 'name: Sizes\non:\n%s\njobs:\n  measure:\n    name: ${{ matrix.name }}\n%s    strategy:\n      matrix:\n        include:\n          # support:begin rows-of-sizes\n          - { name: a, runner: ubuntu-24.04 }\n          # support:end rows-of-sizes\n    runs-on: ${{ matrix.runner }}\n    timeout-minutes: 5\n    steps:\n      - run: echo size\n' "$2" "$3" > "$1/.github/workflows/sizes.yml"
  git -C "$1" add -A
}
on_pr=$'  pull_request:\n    types: [opened, synchronize, reopened, ready_for_review, converted_to_draft]\n  schedule:\n    - cron: \'0 1 * * 1\'\n  workflow_dispatch:'
clause='github.event.pull_request.draft != true'
own "$work/own-ok" "$on_pr" "    if: $clause"$'\n'
lint "$work/own-ok"
clean "$(draft_section "$out")" "rows that wait for a ready pull request"
own "$work/own-joined" "$on_pr" "    if: \${{ needs.changes.outputs.run == 'true' && $clause }}"$'\n'
lint "$work/own-joined"
clean "$(draft_section "$out")" "the clause joined to another condition"
for bad in '' "    if: needs.changes.outputs.run == 'true'"$'\n' "    if: $clause || github.actor == 'a'"$'\n' "    if: always() && (x == 'y' || $clause)"$'\n'; do
  own "$work/own-bad" "$on_pr" "$bad"
  lint "$work/own-bad"
  flagged "$(draft_section "$out")" "job measure runs its rows on a draft pull request; write if: $clause" "condition '$bad'"
  rm -rf "${work:?}/own-bad"
done
ok "a job with a rows-of block has to wait for a ready pull request, outside every ||"
own "$work/own-types" $'  pull_request:' "    if: $clause"$'\n'
lint "$work/own-types"
flagged "$(draft_section "$out")" "does not run on ready_for_review" "a workflow whose rows never run once the pull request is ready"
own "$work/own-timed" $'  schedule:\n    - cron: \'0 1 * * 1\'\n  workflow_dispatch:' ""
lint "$work/own-timed"
clean "$(draft_section "$out")" "rows on a schedule and by hand alone"
ok "the types are held too, and a workflow no pull request starts is left alone"

repo="$work/capability-generated"
new_repo "$repo"
printf 'name: Demo\non:\n  workflow_dispatch:\njobs:\n  # support:begin rows\n%s\n  # support:end rows\n' "$capability_job" > "$repo/.github/workflows/demo.yml"
git -C "$repo" add -A
lint "$repo"
case "$(capability_section "$out")" in *"job cap is named"*) fail "a job the support tool wrote was refused by its name: $(capability_section "$out")" ;; esac
echo "ok: a job inside a support block may be named capability: <what>"

repo="$work/capability-clean"
new_repo "$repo"
gate_wf "$repo" "$classes_job
$cap_job
$gate_over"
git -C "$repo" add -A
lint "$repo"
clean "$(capability_section "$out")" "a workflow with no capability job"
echo "ok: a workflow with no capability job passes"

# --- the rules that are still here, each on a four-kind fixture or its own file ---

# lint_code <dir>: the lint's output in $out, its exit status in $code.
lint_code() { code=0; out=$(cd "$1" && bash "$lint" 2>&1) || code=$?; }

# passes_all <name> <dir>: exit 0 and the pass line.
passes_all() {
  lint_code "$2"
  [ "$code" -eq 0 ] || fail "$1: expected exit 0, got $code: $out"
  case "$out" in *"Workflow rules passed."*) ;; *) fail "$1: no pass line: $out" ;; esac
  ok "$1"
}

# fails_with <name> <dir> <finding>: exit 1 and the finding printed.
fails_with() {
  lint_code "$2"
  [ "$code" -eq 1 ] || fail "$1: expected exit 1, got $code: $out"
  case "$out" in *"$3"*) ;; *) fail "$1: finding '$3' not printed: $out" ;; esac
  ok "$1"
}

# lacks_text <name> <dir> <text>: the text is not printed.
lacks_text() {
  lint_code "$2"
  case "$out" in *"$3"*) fail "$1: '$3' printed: $out" ;; *) ok "$1" ;; esac
}

# fresh_repo: a new folder $d with a workflows folder, in a git repository.
n2=0
fresh_repo() { n2=$((n2 + 1)); d="$work/k$n2"; mkdir -p "$d/.github/workflows"; git -C "$d" init -q; }

# write_action <dir> <capability> <run lines...>: a composite action with one run: step of the lines
# (its run: key is line 11 when the lines start at line 10, as the rule's findings name it).
write_action() {
  local dir="$1" cap="$2" f line
  shift 2
  f="$dir/actions/capabilities/$cap/action.yml"
  mkdir -p "$dir/actions/capabilities/$cap"
  {
    echo "name: $cap"
    echo "description: a fixture"
    echo "runs:"
    echo "  using: composite"
    echo "  steps:"
    echo "    - uses: actions/checkout@0000000000000000000000000000000000000000"
    echo "    - name: Step"
    echo "      shell: bash"
    echo "      run: |"
    for line in "$@"; do
      printf '        %s\n' "$line"
    done
  } > "$f"
}

# four <dir> <extra jobs> <extra gate needs>: a four-kind workflow named Demo: the plan job, the
# static job cap, one rows block of two generated rows (rows-base), the extra jobs, and the gate,
# which needs the plan, cap, rows-base and the extra needs given (", name" each).
four() {
  {
    printf 'name: Demo\non:\n  push:\njobs:\n'
    printf '%s\n' "$classes_job" "$cap_job"
    printf '# support:begin rows\n'
    printf '%s\n' '  rows-base:' '    name: ${{ matrix.name }}' '    needs: classes' \
      '    runs-on: ${{ matrix.runner }}' '    timeout-minutes: ${{ matrix.timeout_minutes }}' \
      '    strategy:' '      fail-fast: false' '      matrix:' '        include:' \
      '          - { name: "capability: Firefox (ubuntu-x64)", runner: ubuntu-24.04, timeout_minutes: 10 }' \
      '          - { name: "capability: Safari (macos-arm64)", runner: macos-15, timeout_minutes: 20 }' \
      '    steps:' '      - run: echo row'
    printf '# support:end rows\n'
    [ -z "$2" ] || printf '%s\n' "$2"
    printf '%s\n' '  gate:' '    name: "gate: Demo"' "    needs: [classes, cap, rows-base$3]" \
      '    if: always()' '    runs-on: ubuntu-24.04' '    timeout-minutes: 5' '    steps:' '      - run: echo gate'
  } > "$1/.github/workflows/demo.yml"
}

# --- no logic in YAML ----------------------------------------------------------

fresh_repo
write_action "$d" cap 'echo 1' 'echo 2' 'echo 3' 'echo 4' 'echo 5' 'echo 6' 'echo 7' 'echo 8' 'echo 9'
passes_all "no logic: nine command lines pass, since no count is a rule" "$d"

fresh_repo
for body in 'if true; then' 'for i in 1; do' 'while false; do' 'until true; do' 'case x in' 'function f' '  if true; then'; do
  write_action "$d" cap 'echo 1' "$body"
  fails_with "no logic: a line that begins with '${body#"${body%%[! ]*}"}' fails" "$d" "action.yml:11: run: block has control flow"
done

fresh_repo
write_action "$d" cap 'echo 1' 'f() {'
fails_with "no logic: a function definition fails" "$d" "action.yml:11: run: block defines a function"

fresh_repo
write_action "$d" cap 'echo ${{ inputs.value }}'
fails_with "no logic: a GitHub expression in the text fails" "$d" "action.yml:10: run: block has a GitHub expression"

fresh_repo
write_action "$d" cap 'echo 1' 'ifconfig'
passes_all "no logic: a command that merely starts with if passes" "$d"

fresh_repo
mkdir -p "$d/actions/capabilities/cap"
printf 'name: x\nruns: [\n' > "$d/actions/capabilities/cap/action.yml"
fails_with "no logic: a YAML that does not parse fails" "$d" "action.yml:1: does not parse"

fresh_repo
mkdir -p "$d/.github/actions/x"
printf 'name: x\ndescription: a fixture\nruns:\n  using: composite\n  steps:\n    - name: Step\n      shell: bash\n      run: |\n        if true; then\n' > "$d/.github/actions/x/action.yml"
fails_with "no logic: control flow in a local composite action at any path fails" "$d" ".github/actions/x/action.yml:9: run: block has control flow"

fresh_repo
printf 'name: x\non:\n  workflow_call: {}\njobs:\n  a:\n    timeout-minutes: 5\n    steps:\n      - run: |\n          for i in 1 2; do echo "$i"; done\n' > "$d/.github/workflows/repository-facing.yml"
fails_with "no logic: control flow in a workflow of any trigger fails" "$d" ".github/workflows/repository-facing.yml:9: run: block has control flow"

fresh_repo
printf 'name: x\non:\n  workflow_call: {}\njobs:\n  a:\n    timeout-minutes: 5\n    steps:\n      - run: |\n          echo ${{ inputs.value }}\n' > "$d/.github/workflows/repository-facing.yml"
fails_with "no logic: a GitHub expression in a run block of a workflow fails" "$d" ".github/workflows/repository-facing.yml:9: run: block has a GitHub expression"

fresh_repo
mkdir -p "$d/actions/capabilities/cap"
printf 'name: x\nruns:\n  using: composite\n  steps:\n    - uses: ./a\n    - uses: ./b\n' > "$d/actions/capabilities/cap/action.yml"
passes_all "no logic: an action of uses: steps only passes" "$d"

# --- a job with steps has one name form (a workflow without a gate) ---------

# names.yml: the plan job and one more job b, in a workflow with no gate.
names_repo() {
  fresh_repo
  printf 'name: names\non:\n  push:\njobs:\n%s\n  b:\n%s\n' "$classes_job" "$1" > "$d/.github/workflows/names.yml"
}

names_repo '    name: "static: Round trip"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo x'
passes_all "names: a job with steps named by a known kind passes" "$d"

names_repo '    timeout-minutes: 5
    steps:
      - run: echo x'
fails_with "names: a job with steps and no name fails" "$d" "job b has steps and no name"

names_repo '    name: Other gate
    timeout-minutes: 5
    steps:
      - run: echo x'
fails_with "names: a name with no kind fails" "$d" "job b is named 'Other gate'"

names_repo '    name: "Static: Other"
    timeout-minutes: 5
    steps:
      - run: echo x'
fails_with "names: a kind with a capital letter fails" "$d" "job b is named 'Static: Other'"

fresh_repo
printf 'name: other\non: push\njobs:\n  b:\n    name: Other gate\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n' > "$d/.github/workflows/other.yml"
fails_with "names: a workflow with a push trigger is read" "$d" "job b is named 'Other gate'"

fresh_repo
printf 'name: repository\non:\n  workflow_call:\njobs:\n  b:\n    name: Other gate\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n' > "$d/.github/workflows/repository.yml"
lacks_text "names: a workflow with only workflow_call is not read" "$d" "job b"

# --- finding lines: a header before the keys does not move them ------------

fresh_repo
{
  printf '# one\n# two\n# three\n# four\n# five\n# six\n\n'
  printf 'name: commented\non:\n  workflow_dispatch:\njobs:\n  b:\n    name: Other gate\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n'
} > "$d/.github/workflows/commented.yml"
fails_with "lines: a name after a six-line header is reported on the name's own line" "$d" "commented.yml:13: job b is named 'Other gate'"

fresh_repo
{
  printf '# one\n# two\n# three\n# four\n# five\n# six\n\n'
  printf 'name: commented\non:\n  workflow_dispatch:\njobs:\n  b:\n    name: "static: Gate"\n    timeout-minutes: 5\n    steps:\n      - run: |\n          for i in 1 2; do echo "$i"; done\n'
} > "$d/.github/workflows/commented.yml"
fails_with "lines: control flow after a six-line header is reported on its own line" "$d" "commented.yml:17: run: block has control flow"

# The old file's typed-rows cases (a row typed outside the markers) are dropped: that rule is gone,
# and the four-kind rule of this file refuses a typed machine job and a typed matrix outside the markers.

# --- a runner word is a generated row's tail ------------------------------

four_repo() {
  fresh_repo
  four "$d" "$1" "$2"
}

four_repo '  b:
    name: "static: Round trip (ubuntu-x64)"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo x' ', b'
passes_all "runner word: a tail that a generated row carries passes" "$d"

four_repo '  b:
    name: "static: Round trip (ubuntu)"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo x' ', b'
fails_with "runner word: a bare word that no generated row carries fails" "$d" "the runner word 'ubuntu' is the tail of no generated row name"

fresh_repo
four "$d" "" ""
printf 'name: other\non:\n  pull_request:\njobs:\n  b:\n    name: "static: Round trip (ubuntu-x64)"\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n' > "$d/.github/workflows/other.yml"
passes_all "runner word: a tail of a generated row in another workflow passes" "$d"

fresh_repo
printf 'name: plain\non:\n  pull_request:\njobs:\n  b:\n    name: "static: Round trip (ubuntu-x64)"\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n' > "$d/.github/workflows/plain.yml"
fails_with "runner word: a tail in a repository with no generated row fails" "$d" "the runner word 'ubuntu-x64' is the tail of no generated row name"

four_repo '  b:
    name: "static: A round trip (${{ matrix.label }})"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo x' ', b'
fails_with "runner word: a matrix tail whose key no generated row gives fails" "$d" "no generated row gives label"

fresh_repo
printf 'name: label\non:\n  workflow_dispatch:\njobs:\n  b:\n    name: "static: A round trip (${{ matrix.label }})"\n    strategy:\n      matrix:\n        include:\n# support:begin rows\n          - { name: "static: Round (ubuntu-x64)", label: ubuntu-x64 }\n# support:end rows\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n' > "$d/.github/workflows/label.yml"
passes_all "runner word: a matrix tail whose generated values are tails passes" "$d"

# --- a job gated on its own first steps ----------------------------------

gate_job() {  # gate_job <step lines...>: a static job g with those steps, held to the gate
  printf '  g:\n    name: "static: Gate"\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    steps:\n'
  printf '%s\n' "$@"
}

four_repo "$(gate_job \
  '      - uses: actions/checkout@0000000000000000000000000000000000000000' \
  '      - id: gate' '        run: echo decide' \
  "      - if: steps.gate.outputs.match == 'true'" '        run: make a' \
  "      - if: steps.gate.outputs.match == 'true'" '        run: make b')" ', g'
fails_with "job gate: every step after the first two gated on the second step fails" "$d" "g: every step after the first two is gated on steps.gate.outputs"

fresh_repo
four "$d" "$(gate_job \
  '      - id: first' '        uses: actions/checkout@0000000000000000000000000000000000000000' \
  '      - run: echo x' \
  "      - if: steps.first.outputs.ready == 'true'" '        run: make a')" ', g'
fails_with "job gate: the first step's id gates too" "$d" "g: every step after the first two is gated on steps.first.outputs"

fresh_repo
four "$d" "$(gate_job \
  '      - id: row' '        run: echo resolve' \
  '      - uses: actions/checkout@0000000000000000000000000000000000000000' \
  "      - if: steps.row.outputs.java == 'true'" '        run: make a' \
  "      - if: steps.row.outputs.chrome == 'true'" '        run: make b')" ', g'
passes_all "job gate: the row resolver's switch keys are work, not a gate" "$d"

fresh_repo
four "$d" "$(gate_job \
  '      - uses: actions/checkout@0000000000000000000000000000000000000000' \
  '      - run: echo work' \
  '      - id: moved' '        run: echo move' \
  "      - if: steps.moved.outputs.changed == 'true'" '        run: make a' \
  "      - if: steps.moved.outputs.changed == 'true'" '        run: make b')" ', g'
passes_all "job gate: the result of work from a step past the first two is no gate" "$d"

fresh_repo
four "$d" "$(gate_job \
  '      - uses: actions/checkout@0000000000000000000000000000000000000000' \
  '      - id: gate' '        run: echo decide' \
  "      - if: steps.gate.outputs.match == 'true'" '        run: make a' \
  '      - run: make report')" ', g'
passes_all "job gate: one ungated step among the rest is work" "$d"

# --- every job with steps states its time ----------------------------------

four_repo '  z:
    name: "static: Untimed"
    runs-on: ubuntu-24.04
    steps:
      - run: echo x' ', z'
fails_with "timeouts: a job with steps and no timeout-minutes fails" "$d" "job z has steps and states no timeout-minutes"

four_repo '  u:
    uses: whuppi/ci/.github/workflows/x.yml@main
    timeout-minutes: 5' ', u'
fails_with "timeouts: a job-level uses: that states timeout-minutes fails" "$d" "job u is a job-level uses: and states timeout-minutes"

four_repo '  e:
    name: "static: Expression"
    runs-on: ubuntu-24.04
    timeout-minutes: ${{ fromJSON(vars.T) }}
    steps:
      - run: echo x' ', e'
passes_all "timeouts: an expression that is not matrix.<key> passes" "$d"

# The max-parallel cases and the matrix timeout case are dropped: the support tool writes
# max-parallel and each job's timeout into the generated rows, and the lint no longer reads a matrix of typed rows.

# --- all rules in one run ---------------------------------------------------

fresh_repo
four "$d" '  b:
    name: Other gate
    steps:
      - run: echo x' ', b'
write_action "$d" cap 'if true; then'
lint_code "$d"
[ "$code" -eq 1 ] || fail "all rules: expected exit 1, got $code"
for want in 'action.yml:10: run: block has control flow' 'job b takes a machine but is no plan:, static: or gate: job' 'job b has steps and states no timeout-minutes'; do
  case "$out" in *"$want"*) ;; *) fail "all rules: '$want' missing from the single run: $out" ;; esac
done
ok "every rule prints its findings in one run"

# --- a workflow named by name exists -----------------------------------------

# names_section: the rule's section of a lint run.
names_section() {
  awk '/^── every workflow named by a workflow_run/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}

# names_fixture <dir> <workflow_run names> <uses> <workflows input>: a workflow named Checks, a retry
# workflow whose workflow_run names the given workflows, and a watch job that calls with the given uses and input.
names_fixture() {
  new_repo "$1"
  cat > "$1/.github/workflows/checks.yml" <<'YAML'
name: Checks
on:
  pull_request:
jobs:
  demo:
    name: "static: Demo"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo ok
YAML
  cat > "$1/.github/workflows/retry.yml" <<YAML
name: Retry
on:
  workflow_run:
    workflows: [$2]
    types: [completed]
jobs:
  retry:
    name: "static: Retry"
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: echo retry
YAML
  cat > "$1/.github/workflows/watch.yml" <<YAML
name: Watch
on:
  schedule:
    - cron: '17 4 * * 1'
jobs:
  watch:
    uses: $3
    with:
      workflows: $4
YAML
  git -C "$1" add -A
}

names_fixture "$work/names-good" "Checks" "./.github/workflows/unattended-failures.yml" "Checks"
lint "$work/names-good"
clean "$(names_section "$out")" "a workflow_run and a failure watch that name a workflow file that exists"
echo "ok: names of workflow files that exist pass"

names_fixture "$work/names-stale-run" "CI, Checks" "./.github/workflows/unattended-failures.yml" "Checks"
lint "$work/names-stale-run"
flagged "$(names_section "$out")" ".github/workflows/retry.yml:" "a stale workflow_run name is reported with its file"
flagged "$(names_section "$out")" "workflow_run names 'CI'" "a stale workflow_run name is reported with its name"
echo "ok: a workflow_run that names a missing workflow is a finding, with its file and name"

names_fixture "$work/names-stale-call" "Checks" "./.github/workflows/absorbed-failures.yml" "CI, Full Test"
lint "$work/names-stale-call"
flagged "$(names_section "$out")" "the workflows: input of job watch names 'CI'" "a stale name in a local failure watch call"
flagged "$(names_section "$out")" "the workflows: input of job watch names 'Full Test'" "a second stale name in the same call"
echo "ok: a failure watch call that names a missing workflow is a finding, per name"

names_fixture "$work/names-pinned" "Checks" "whuppi/ci/.github/workflows/unattended-failures.yml@v11.0.3" "Full Test"
lint "$work/names-pinned"
flagged "$(names_section "$out")" "the workflows: input of job watch names 'Full Test'" "a stale name in a call at a pinned ref"
echo "ok: a failure watch call at a pinned ref is read too"

names_fixture "$work/names-expression" "Checks" "./.github/workflows/unattended-failures.yml" '${{ vars.WATCH }}'
lint "$work/names-expression"
flagged "$(names_section "$out")" "the workflows: input of job watch is an expression" "an expression for the names of a failure watch"
echo "ok: an expression for the names of a failure watch is a finding"

names_fixture "$work/names-other-call" "Checks" "./.github/workflows/triage.yml" "CI"
lint "$work/names-other-call"
clean "$(names_section "$out")" "a call of a workflow that is no failure watch is not read"
echo "ok: a call of another workflow is not held to the names"

# --- the one home: a copy of the tracked tree with one workflow fault -----

root_repo="$here/.."
n2=$((n2 + 1))
d="$work/k$n2"
mkdir -p "$d"
(cd "$root_repo" && git ls-files -co --exclude-standard -z) | while IFS= read -r -d '' f; do
  [ -e "$root_repo/$f" ] || continue  # passes: a deleted file git still lists
  mkdir -p "$d/$(dirname "$f")"
  cp -p "$root_repo/$f" "$d/$f"
done
git -C "$d" init -q
printf '\n  zz:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo x\n' >> "$d/.github/workflows/mac-runner-selftest.yml"
code=0
out=$(bash "$root_repo/tool/ci/lint_actions.sh" "$d" 2>&1) || code=$?
[ "$code" -eq 0 ] || fail "one home: lint_actions.sh fails a workflow-only fault, exit $code: $out"
ok "one home: lint_actions.sh passes a repository whose only fault is a workflow fault"
lint_code "$d"
[ "$code" -eq 1 ] || fail "one home: lint_workflows.sh expected exit 1, got $code"
case "$out" in *"job zz has steps and no name"*) ;; *) fail "one home: the finding is missing: $out" ;; esac
ok "one home: lint_workflows.sh finds the fault"

# --- the wall: pr-checks runs the script with no switch ---------------------

wall_if="$(yq '.jobs.workflow-lint.steps[] | select(.run == "bash .ci-tool/tool/lint_workflows.sh") | has("if")' "$root_repo/.github/workflows/pr-checks.yml")"
[ "$wall_if" = false ] || fail "the wall: the step that runs lint_workflows.sh is missing or has an if: '$wall_if'"
ok "the wall: pr-checks runs lint_workflows.sh in workflow-lint with no if"

# --- a caller grants what the called workflow asks for ----------------------

grant_section() {
  awk '/^── every job that calls a reusable workflow grants/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}

# caller <dir> <workflow-level permissions or empty> <job permissions or empty> <uses>
caller() {
  new_repo "$1"
  {
    printf 'name: Caller\non: push\n'
    [ -z "$2" ] || printf 'permissions: %s\n' "$2"
    printf 'jobs:\n  call:\n'
    [ -z "$3" ] || printf '    permissions: %s\n' "$3"
    printf '    uses: %s\n' "$4"
  } > "$1/.github/workflows/caller.yml"
  printf 'name: Called\non: workflow_call\njobs:\n  one:\n    permissions:\n      contents: read\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    steps:\n      - run: echo one\n  two:\n    permissions:\n      issues: write\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    steps:\n      - run: echo two\n' > "$1/.github/workflows/called.yml"
  git -C "$1" add -A
  lint "$1"
}
local_call=./.github/workflows/called.yml
shared_call=whuppi/ci/.github/workflows/auto-close.yml@v11.0.0

caller "$work/grant-short" '{}' '{ issues: write }' "$local_call"
flagged "$(grant_section "$out")" 'job call does not grant contents: read, which job one of' "a grant that lacks a scope"
ok "a caller that lacks a scope of one called job is flagged"

caller "$work/grant-low" '{}' '{ contents: read, issues: read }' "$local_call"
flagged "$(grant_section "$out")" 'job call does not grant issues: write' "a grant at a lower level"
ok "a caller that grants read where a called job asks for write is flagged"

caller "$work/grant-full" '{}' '{ contents: write, issues: write }' "$local_call"
clean "$(grant_section "$out")" "a grant at or above every level"
ok "a caller that grants every scope at least at its level passes"

caller "$work/grant-workflow-level" '{ contents: read, issues: write }' '' "$local_call"
clean "$(grant_section "$out")" "the workflow's permissions when the job states none"
ok "the workflow's own permissions count for a job that states none"

caller "$work/grant-job-overrides" '{ contents: read, issues: write }' '{ issues: write }' "$local_call"
flagged "$(grant_section "$out")" 'does not grant contents: read' "a job's permissions replace the workflow's"
ok "a job's own permissions replace the workflow's"

caller "$work/grant-words" '{}' 'write-all' "$local_call"
clean "$(grant_section "$out")" "write-all"
caller "$work/grant-read-all" '{}' 'read-all' "$local_call"
flagged "$(grant_section "$out")" 'does not grant issues: write' "read-all"
ok "write-all grants every scope, read-all only reads"

caller "$work/grant-unstated" '' '' "$local_call"
clean "$(grant_section "$out")" "no permissions stated"
ok "a caller that states none takes the repository's default, which no file shows"

caller "$work/grant-shared" '{}' '{ issues: write }' "$shared_call"
flagged "$(grant_section "$out")" 'does not grant contents: read' "a call of a workflow of the tool's own tree"
ok "a call of whuppi/ci's workflow is read from the tool's tree"

caller "$work/grant-shared-missing" '{}' '{}' 'whuppi/ci/.github/workflows/no-such.yml@v11.0.0'
flagged "$(grant_section "$out")" 'no-such.yml, which the release of this tool does not have' "a called workflow that is not there"
ok "a called workflow that the tool's tree lacks is flagged"

caller "$work/grant-other" '{}' '{}' 'someone/else/.github/workflows/x.yml@v1'
clean "$(grant_section "$out")" "a call of another repository"
ok "another repository's workflow is not read"

# --- a gate's name on a pull request, and what an edit starts ---------------

# edit_section: the section of the rule on what an edit starts.
edit_section() {
  awk '/^── the workflow that calls pull-request.yml/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}

# pr_repo <dir> <types of checks.yml> <gate name of checks.yml> <types line of
# pull-request.yml, or - for none> <the workflow it calls> <its gate job, yes or no>:
# a repository with a checks workflow that has a row, and a workflow that calls
# pull-request.yml. BASE in a name stands for the base branch's expression.
pr_repo() {
  new_repo "$1"
  {
    printf 'name: Checks\non:\n  pull_request:\n    types: [%s]\njobs:\n%s\n%s\n' "$2" "$classes_job" "$rows_base"
    printf '  gate:\n    name: "%s"\n    needs: [classes, rows-base]\n    if: always()\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    steps:\n      - run: echo gate\n' "$3"
  } > "$1/.github/workflows/checks.yml"
  {
    printf 'name: Pull request\non:\n  pull_request:\n'
    if [ "$4" != - ]; then printf '    types: [%s]\n' "$4"; fi
    printf 'jobs:\n  pull-request:\n    name: "static: Pull request"\n    permissions:\n      contents: read\n      actions: read\n    uses: %s\n' "$5"
    if [ "$6" = yes ]; then
      printf '  gate:\n    name: "gate: Pull requestBASE"\n    needs: [pull-request]\n    if: always()\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    steps:\n      - run: echo gate\n'
    fi
  } > "$1/.github/workflows/pull-request.yml"
  sed -i.bak 's/BASE"$/${{ github.event.pull_request.draft \&\& '"'"', a draft: no row ran'"'"' || (github.base_ref \&\& format('"'"' into {0}'"'"', github.base_ref) || '"''"') }}"/' \
    "$1/.github/workflows/checks.yml" "$1/.github/workflows/pull-request.yml"
  rm "$1"/.github/workflows/*.bak
  git -C "$1" add -A
}
pushes='opened, synchronize, reopened, ready_for_review, converted_to_draft'
edits='opened, synchronize, reopened, edited, ready_for_review, converted_to_draft'
remote='whuppi/ci/.github/workflows/pull-request.yml@v16.0.0'

pr_repo "$work/pr-good" "$pushes" 'gate: ChecksBASE' "$edits" "$remote" yes
passes_all "a checks workflow that no edit starts, and a pull request workflow that every edit starts" "$work/pr-good"
lint "$work/pr-good"
clean "$(gate_section "$out")" "two gates named with the base branch"
clean "$(edit_section "$out")" "one caller of pull-request.yml, with edited"

for gone in ready_for_review converted_to_draft; do
  pr_repo "$work/pr-no-$gone" "${pushes/, $gone/}" 'gate: ChecksBASE' "$edits" "$remote" yes
  lint "$work/pr-no-$gone"
  flagged "$(edit_section "$out")" "a workflow with a gate does not run on $gone" "a checks workflow without $gone"
done
ok "a gate's workflow that does not run when a pull request becomes ready, or a draft again, is a finding"
pr_repo "$work/pr-no-ready-caller" "$pushes" 'gate: ChecksBASE' 'opened, synchronize, reopened, edited' "$remote" yes
lint "$work/pr-no-ready-caller"
flagged "$(edit_section "$out")" "a workflow with a gate does not run on ready_for_review" "the pull request workflow without ready_for_review"
ok "the pull request workflow is held to it too"

pr_repo "$work/pr-local" "$pushes" 'gate: ChecksBASE' "$edits" './.github/workflows/pull-request.yml' yes
lint "$work/pr-local"
clean "$(edit_section "$out")" "a caller of the repository's own pull-request.yml"
ok "a call of the repository's own pull-request.yml counts as the call"

pr_repo "$work/pr-plain-name" "$pushes" 'gate: Checks' "$edits" "$remote" yes
lint "$work/pr-plain-name"
flagged "$(gate_section "$out")" "has no job named 'gate: Checks\${{ github.event.pull_request.draft" "a gate of a pull request workflow with no base branch in its name"
ok "a gate of a pull request workflow whose name does not end with the base branch is a finding"

repo="$work/push-based-name"
new_repo "$repo"
{
  printf 'name: Demo\non:\n  push:\njobs:\n%s\n%s\n' "$classes_job" "$rows_base"
  cat <<'YAML'
  gate:
    name: "gate: Demo${{ github.event.pull_request.draft && ', a draft: no row ran' || (github.base_ref && format(' into {0}', github.base_ref) || '') }}"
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
flagged "$(gate_section "$out")" "has no job named 'gate: Demo'" "a gate that names a base branch where no pull request starts the workflow"
ok "a workflow that no pull request starts names its gate plainly"

pr_repo "$work/pr-checks-edited" "$pushes, edited" 'gate: ChecksBASE' "$edits" "$remote" yes
lint "$work/pr-checks-edited"
flagged "$(edit_section "$out")" "checks.yml:4: a workflow with a gate runs on edited" "a checks workflow that an edit starts"
ok "a workflow with a gate that an edit starts is a finding, unless it is the caller of pull-request.yml"

for label in labeled unlabeled; do
  pr_repo "$work/pr-checks-$label" "$pushes, $label" 'gate: ChecksBASE' "$edits" "$remote" yes
  lint "$work/pr-checks-$label"
  flagged "$(edit_section "$out")" "checks.yml:4: a workflow with a gate runs on $label" "a checks workflow that a label starts ($label)"
  ok "a workflow with a gate that runs on $label is a finding"
done

pr_repo "$work/pr-no-edit" "$pushes" 'gate: ChecksBASE' 'opened, synchronize, reopened' "$remote" yes
lint "$work/pr-no-edit"
flagged "$(edit_section "$out")" "the workflow calls pull-request.yml and does not run on edited" "a caller that no edit starts"
ok "a caller of pull-request.yml that no edit starts is a finding"

pr_repo "$work/pr-default-types" "$pushes" 'gate: ChecksBASE' - "$remote" yes
lint "$work/pr-default-types"
flagged "$(edit_section "$out")" "the workflow calls pull-request.yml and does not run on edited" "a caller with GitHub's own three types"
ok "a caller that states no types runs on GitHub's three, and is a finding"

pr_repo "$work/pr-only-edit" "$pushes" 'gate: ChecksBASE' 'edited' "$remote" yes
lint "$work/pr-only-edit"
flagged "$(edit_section "$out")" "does not run on synchronize" "a caller that a push does not start"
ok "a caller of pull-request.yml that a push does not start is a finding"

pr_repo "$work/pr-no-gate" "$pushes" 'gate: ChecksBASE' "$edits" "$remote" no
lint "$work/pr-no-gate"
flagged "$(edit_section "$out")" "the workflow calls pull-request.yml and has no gate job" "a caller with no gate"
ok "a caller of pull-request.yml with no gate is a finding"

pr_repo "$work/pr-none" "$pushes" 'gate: ChecksBASE' "$edits" "$remote" yes
git -C "$work/pr-none" rm -q --cached .github/workflows/pull-request.yml
rm "$work/pr-none/.github/workflows/pull-request.yml"
lint "$work/pr-none"
flagged "$(edit_section "$out")" "checks.yml:1: the repository has a gate on pull_request and no workflow that calls pull-request.yml" "a repository with no caller"
ok "a gate on pull_request with no caller of pull-request.yml in the repository is a finding"

pr_repo "$work/pr-two" "$pushes" 'gate: ChecksBASE' "$edits" "$remote" yes
sed 's/^name: Pull request$/name: Second/; s/"gate: Pull request/"gate: Second/' "$work/pr-two/.github/workflows/pull-request.yml" > "$work/pr-two/.github/workflows/second.yml"
git -C "$work/pr-two" add -A
lint "$work/pr-two"
flagged "$(edit_section "$out")" "second.yml:1: 2 workflows call pull-request.yml; exactly one does" "two callers"
ok "two callers of pull-request.yml are a finding on each"

pr_repo "$work/pr-rows" "$pushes" 'gate: ChecksBASE' "$edits" "$remote" yes
{
  printf 'name: Pull request\non:\n  pull_request:\n    types: [%s]\njobs:\n%s\n%s\n' "$edits" "$classes_job" "$rows_base"
  printf '  pull-request:\n    name: "static: Pull request"\n    permissions:\n      contents: read\n    uses: %s\n' "$remote"
} > "$work/pr-rows/.github/workflows/pull-request.yml"
git -C "$work/pr-rows" add -A
lint "$work/pr-rows"
flagged "$(edit_section "$out")" "the workflow calls pull-request.yml, which every edit starts, and has rows jobs" "a caller with rows"
ok "a caller of pull-request.yml with rows jobs is a finding"

# --- a package's upload and its archive -------------------------------------

archive_section() { sed -n '/^── an upload to pub.dev/,/^── /p' <<<"$1"; }
publisher() { # <folder> <run line>
  new_repo "$1"
  printf 'name: Ship\non:\n  push:\njobs:\n  ship:\n    name: "release: Ship"\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    steps:\n      - run: %s\n' "$2" > "$1/.github/workflows/ship.yml"
  git -C "$1" add -A
}
n=0
for words in 'fvm dart pub publish --force' 'dart pub publish' 'flutter pub publish -f'; do
  n=$((n + 1))
  publisher "$work/upload-$n" "$words"
  lint "$work/upload-$n"
  flagged "$(archive_section "$out")" "uploads an archive that nothing looked at" "$words"
done
ok "an upload that packs the tree itself is a finding"
for words in 'fvm dart pub publish --from-archive=a.tar.gz --force' 'dart pub publish --to-archive=a.tar.gz' 'dart pub publish --dry-run' 'dart pub publish -n' 'echo pub publisher'; do
  n=$((n + 1))
  publisher "$work/upload-$n" "$words"
  lint "$work/upload-$n"
  clean "$(archive_section "$out")" "$words"
done
ok "an upload of a checked archive, a pack and a dry run are none"

releaser() { # <folder> <uses>
  new_repo "$1"
  printf 'name: Release\non:\n  push:\njobs:\n  release:\n    permissions: write-all\n    uses: %s\n' "$2" > "$1/.github/workflows/release.yml"
  git -C "$1" add -A
}
shared='whuppi/ci/.github/workflows/release.yml@v17.0.0'
releaser "$work/no-archive" "$shared"
lint "$work/no-archive"
flagged "$(archive_section "$out")" "release.yml:7: the shared release runs make archive, which this repository's Makefile does not have" "a caller of the shared release with no archive target"
releaser "$work/with-archive" "$shared"
printf 'archive:\n\t@false\n' > "$work/with-archive/Makefile"
lint "$work/with-archive"
clean "$(archive_section "$out")" "a caller with the target, which the lint does not run"
ok "a repository that calls the shared release has the make target it runs"

# --- a row written by hand ---------------------------------------------------

hand_section() { sed -n '/^── a row written by hand/,/^── /p' <<<"$1"; }
hand() { # <folder> <the job's minutes> <the row's minutes> <uses>
  new_repo "$1"
  cat > "$1/.github/workflows/hand.yml" <<YAML
name: Hand
on:
  push:
jobs:
  hand:
    name: "release: Hand"
    runs-on: ubuntu-24.04
    timeout-minutes: $2
    steps:
      - uses: $4
        with:
          row: '{"name":"\${{ matrix.name }}","make":"t","timeout_minutes":$3}'
YAML
  git -C "$1" add -A
}
hand "$work/hand-short" 10 10 whuppi/ci/actions/row@v17.0.0
lint "$work/hand-short"
flagged "$(hand_section "$out")" "hand.yml:8: the job ends after 10 minutes and its row after 10; the job needs 14, so that a hung target is a failed step with its log" "a job no longer than its row"
hand "$work/hand-run" 13 10 whuppi/ci/actions/row-run@v17.0.0
lint "$work/hand-run"
flagged "$(hand_section "$out")" "the job needs 14" "row-run by itself"
hand "$work/hand-good" 14 10 whuppi/ci/actions/row@v17.0.0
lint "$work/hand-good"
clean "$(hand_section "$out")" "a job with the four minutes of a generated one"
ok "a job that runs a row written by hand outlives the row by the minutes a generated one has"

# --- nothing writes the Actions cache ----------------------------------------

outside_section() {
  awk '/^── every outside action has a line/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}
# outside <dir> <uses> [<with line>]: a repository with one action.yml that uses it.
outside() {
  mkdir -p "$1/actions/demo"
  git -C "$1" init -q
  printf 'runs:\n  using: composite\n  steps:\n    - uses: %s@v1\n' "$2" > "$1/actions/demo/action.yml"
  [ -z "${3:-}" ] || printf '      with:\n        %s\n' "$3" >> "$1/actions/demo/action.yml"
  git -C "$1" add -A
  lint "$1"
}
outside "$work/outside-cache" actions/cache/restore
flagged "$(outside_section "$out")" "actions/demo/action.yml:4: actions/cache/restore writes the GitHub Actions cache" "a refused action"
outside "$work/outside-new" someone/new-action
flagged "$(outside_section "$out")" "someone/new-action has no line in tool/outside_actions.txt" "an action with no line"
outside "$work/outside-uv" astral-sh/setup-uv
flagged "$(outside_section "$out")" "give it the input enable-cache: false" "an action that caches by default"
outside "$work/outside-uv-off" astral-sh/setup-uv "enable-cache: false"
clean "$(outside_section "$out")" "an action whose cache is off"
outside "$work/outside-java" actions/setup-java "cache: gradle"
flagged "$(outside_section "$out")" "the input cache of actions/setup-java" "an input that switches a cache on"
outside "$work/outside-java-off" actions/setup-java "java-version: 17"
clean "$(outside_section "$out")" "the same action without it"
ok "an outside action that writes the Actions cache, or that has no line in the table, is a finding"

# --- one switch in whuppi ---------------------------------------

switch_section() {
  awk '/^── in a repository of whuppi, the virtual Macs have one switch/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}
# planned <dir> <with lines>: a repository whose plan job passes them to whuppi/ci's plan.
planned() {
  new_repo "$1"
  {
    printf 'name: Demo\non:\n  push:\njobs:\n  plan:\n    name: "plan: The run"\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    steps:\n      - uses: whuppi/ci/actions/plan@v18.0.0\n        with:\n'
    printf '          %s\n' "${@:2}"
  } > "$1/.github/workflows/demo.yml"
  git -C "$1" add -A
}
planned "$work/switch-macs" 'virtual-macs: "on"'
GITHUB_REPOSITORY_OWNER=whuppi lint "$work/switch-macs"
flagged "$(switch_section "$out")" "it passes virtual-macs" "another switch in whuppi"
planned "$work/switch-none" 'token: x'
GITHUB_REPOSITORY_OWNER=whuppi lint "$work/switch-none"
clean "$(switch_section "$out")" "a plan step with no switch of its own"
GITHUB_REPOSITORY_OWNER=someone lint "$work/switch-macs"
clean "$(switch_section "$out")" "a repository outside whuppi with a switch of its own"
git -C "$work/switch-macs" remote add origin https://github.com/whuppi/demo.git
GITHUB_REPOSITORY_OWNER='' lint "$work/switch-macs"
flagged "$(switch_section "$out")" "it passes virtual-macs" "the owner taken from the origin"
ok "in whuppi a plan step passes no other switch"

# --- no yq, and a root that is not a folder ---------------------------------

mkdir "$work/nobin"
code=0
out=$(PATH="$work/nobin" "$BASH" "$lint" "$d" 2>&1) || code=$?
[ "$code" -eq 2 ] || fail "no yq: expected exit 2, got $code: $out"
case "$out" in *"yq is required"*) ;; *) fail "no yq: no message: $out" ;; esac
ok "without yq the lint refuses to run, exit 2"

code=0
out=$(bash "$lint" "$work/does-not-exist" 2>&1) || code=$?
[ "$code" -eq 2 ] || fail "a root that is not a folder: expected exit 2, got $code"
ok "a root that is not a folder exits 2"

# --- environments, and a release that waits for a person ---------------------

stated_section() {
  awk '/^── every environment a job names/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}
waits_section() {
  awk '/^── every job that releases or deploys/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}
# states <dir> <environments block>: .github/reviews.yml of the repository.
states() {
  printf 'approvals: 0\ncode_owners: false\ndismiss_stale: false\nenvironments:\n%s\n' "$2" > "$1/.github/reviews.yml"
}
# workflow <dir> <file> <on> <jobs>
workflow() { printf 'name: W\n%s\njobs:\n%s\n' "$3" "$4" > "$1/.github/workflows/$2"; }
job() { # job <key> <body lines, indented by four>
  printf '  %s:\n    name: "plan: %s"\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n%s\n' "$1" "$1" "$2"
}
steps='    steps:
      - run: echo a'
push='on:
  push:
    branches: [dev, prod]'

repo="$work/env-literal"
new_repo "$repo"
workflow "$repo" ci.yml "$push" "$(job a "    environment: staging
$steps")"
lint "$repo"
flagged "$(stated_section "$out")" "job a names the environment staging, which .github/reviews.yml does not state" "an unstated environment"
states "$repo" '  staging: { reviewers: [ann] }'
lint "$repo"
clean "$(stated_section "$out")" "a stated environment"
states "$repo" '  staging: { reviewers: none }'
lint "$repo"
flagged "$(stated_section "$out")" "needs a one-line why" "a fault in reviews.yml"
ok "an environment a job names must be stated, and a fault in the file is a finding"

repo="$work/env-expression"
new_repo "$repo"
workflow "$repo" x.yml "$push" "$(job a "    environment: \${{ inputs.branch || github.ref_name }}
$steps")"
states "$repo" '  prod: { reviewers: [ann] }'
lint "$repo"
flagged "$(stated_section "$out")" "job a names the environment dev" "a branch's environment that is unstated"
states "$repo" '  prod: { reviewers: [ann] }
  dev: { reviewers: none, why: prerelease }'
lint "$repo"
clean "$(stated_section "$out")" "every branch stated"
workflow "$repo" x.yml "$push" "$(job a "    environment: \${{ matrix.where }}
$steps")"
lint "$repo"
flagged "$(stated_section "$out")" "an expression the lint cannot read" "an unreadable expression"
workflow "$repo" x.yml 'on:
  workflow_call:
    inputs:
      branch: { type: string }' "$(job a "    environment: \${{ inputs.branch }}
$steps")"
lint "$repo"
clean "$(stated_section "$out")" "a workflow_call workflow is judged at its caller"
byhand='on:
  workflow_dispatch:'
rm "$repo/.github/reviews.yml"
workflow "$repo" x.yml "$byhand" "$(job a "    environment: \${{ github.ref_name }}
$steps")"
lint "$repo"
flagged "$(stated_section "$out")" "the branch a person picks, and .github/reviews.yml states no environment" "no environment stated"
states "$repo" '  dev: { reviewers: [ann] }'
lint "$repo"
clean "$(stated_section "$out")" "any stated environment, for a run a person starts"
workflow "$repo" x.yml "$push" "$(job a "    environment: \${{ github.ref_name }}
$steps")"
lint "$repo"
flagged "$(stated_section "$out")" "job a names the environment prod" "a push still names its branches"
rm "$repo/.github/workflows/x.yml"
states "$repo" '  prod: { reviewers: [ann] }'
workflow "$repo" release.yml "$push" '  release:
    permissions:
      contents: write
    uses: whuppi/ci/.github/workflows/release.yml@v18.0.0
    with:
      branch: ${{ inputs.branch || github.ref_name }}'
lint "$repo"
flagged "$(stated_section "$out")" "job release names the environment dev" "the caller of release.yml"
ok "an expression takes its names from the branches, and a caller of release.yml is judged"

repo="$work/waits"
new_repo "$repo"
states "$repo" '  prod: { reviewers: [ann] }
  dev: { reviewers: none, why: prerelease }'
# runs <key> <command>: a job whose one step runs the command.
runs() { job "$1" "    steps:
      - run: $2"; }
# A job that does what a release or a deploy does, in a file of any name.
for command in 'bash tool/ci/release.sh --discover' 'gh release upload v1 f' 'fvm dart pub publish --force' \
    'deploy/deploy.sh' 'docker push ghcr.io/a/b' 'make deploy' 'make -j2 X=1 release'; do
  workflow "$repo" ship.yml "$push" "$(runs tag "$command")"
  lint "$repo"
  flagged "$(waits_section "$out")" "job tag releases or deploys ($command)" "a job that runs $command"
done
workflow "$repo" ship.yml "$push" "$(job tag "    steps:
      - uses: whuppi/ci/actions/release-tool@v18.0.0
        with:
          mode: --discover")"
lint "$repo"
flagged "$(waits_section "$out")" "job tag releases or deploys (the release tool in mode --discover)" "the release tool in a mode that writes"
for command in 'make check-release' 'fvm dart pub publish --dry-run' 'bash tool/ci/release.sh --gate' 'echo a'; do
  workflow "$repo" release.yml "$push" "$(runs tag "$command")"
  rm -f "$repo/.github/workflows/ship.yml"
  lint "$repo"
  clean "$(waits_section "$out")" "a job that runs $command"
done
rm "$repo/.github/workflows/release.yml"
workflow "$repo" ship.yml "$push" "$(job approve "    environment: prod
$steps")
$(job tag "    needs: [approve]
    steps:
      - run: make deploy")
$(job note "    needs: tag
    steps:
      - run: gh release edit v1")"
lint "$repo"
clean "$(waits_section "$out")" "jobs that wait for a stated one"
workflow "$repo" ship.yml "$push" "$(job approve "    environment: prod
$steps")
$(job tag "    needs: [approve]
    if: always()
    steps:
      - run: make deploy")"
lint "$repo"
flagged "$(waits_section "$out")" "job tag releases or deploys" "a job that runs after a refusal"
workflow "$repo" ship.yml "$push" "$(job tag "    environment: dev
    steps:
      - run: make deploy")"
lint "$repo"
clean "$(waits_section "$out")" "a stated environment with no reviewer, as a private app states it"
ok "a job that releases or deploys runs in a stated environment, whatever its file is called"

# --- a Mac job is a row the model writes --------------------------------------

mac_section() {
  awk '/^── no Mac label is written by hand/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}
repo="$work/mac"
new_repo "$repo"
workflow "$repo" x.yml "$push" '  a:
    runs-on: macos-15
    steps:
      - run: echo a'
lint "$repo"
flagged "$(mac_section "$out")" "macos-15 is a Mac label written by hand" "a literal runs-on"
workflow "$repo" x.yml "$push" '  a:
    strategy:
      matrix:
        runner: [ubuntu-24.04, macos-26]
    runs-on: ${{ matrix.runner }}
    steps:
      - run: echo a'
lint "$repo"
flagged "$(mac_section "$out")" "macos-26 is a Mac label written by hand" "a matrix runner list"
workflow "$repo" x.yml "$push" '  a:
    strategy:
      matrix:
        include:
          - { name: a, runner: macos-15-intel }
    runs-on: ${{ matrix.runner }}
    steps:
      - run: echo a'
lint "$repo"
flagged "$(mac_section "$out")" "macos-15-intel is a Mac label written by hand" "a matrix include runner"
workflow "$repo" x.yml 'on:
  workflow_dispatch:
    inputs:
      runner:
        type: choice
        options: [ubuntu-24.04, macos-15]
        default: ubuntu-24.04' '  a:
    runs-on: ${{ inputs.runner }}
    steps:
      - run: echo a'
lint "$repo"
flagged "$(mac_section "$out")" "macos-15 is a Mac label written by hand" "a choice of a runner input"
workflow "$repo" x.yml "$push" "  a:
    runs-on: \${{ inputs.runner || 'xcode-27' }}
    steps:
      - run: echo a"
lint "$repo"
flagged "$(mac_section "$out")" "xcode-27 is a Mac label written by hand" "a label inside an expression"
workflow "$repo" x.yml "$push" "  a:
    runs-on: \${{ fromJSON(needs.pick.outputs.runners)['macos-15'] }}
    steps:
      - run: echo a
  b:
    strategy:
      matrix:
        include:
          # support:begin release-t
          - { name: b, runner: macos-15 }
          # support:end release-t
          - { name: c, runner: ubuntu-24.04 }
    runs-on: \${{ matrix.runner }}
    steps:
      - run: echo b"
lint "$repo"
clean "$(mac_section "$out")" "the plan's answer and the model's rows"
ok "a Mac label written by hand is refused, and the model's rows and the plan's answers are not"

# --- the strangers' road ------------------------------------------------------
road_section() {
  awk '/^── a workflow on pull_request_target with rows holds nothing/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}
road_on='permissions: {}
on:
  pull_request_target:
    branches: [main]'
sha=0123456789abcdef0123456789abcdef01234567
road_job="  rows:
    environment: strangers
    permissions:
      contents: read
    runs-on: ubuntu-24.04
    steps:
      - uses: whuppi/ci/actions/row@main
        with:
          row: '{}'
          image-key: \${{ secrets.MACOS_VM_IMAGE_KEY }}
          source-commit: \${{ github.event.pull_request.head.sha }}"
repo="$work/road"
new_repo "$repo"
mkdir -p "$repo/.github"
printf 'environments:\n  strangers: { reviewers: [someone] }\n  open: { reviewers: none, why: x }\n' > "$repo/.github/reviews.yml"
workflow "$repo" x.yml "$road_on" "$road_job"
lint "$repo"
clean "$(road_section "$out")" "a road that holds nothing"
ok "a strangers' road that holds the key alone passes"

# road <message> <wanted> <sed words>: the good job changed one way is refused.
road() {
  workflow "$repo" x.yml "$road_on" "$(sed "$3" <<<"$road_job")"
  lint "$repo"
  flagged "$(road_section "$out")" "$2" "$1"
  ok "$1"
}
road "a checkout on the runner is refused" "checks a tree out on the runner" \
  's|    steps:|    steps:\n      - uses: actions/checkout@'"$sha"'|'
road "a command that brings a tree is refused" "brings a tree onto the runner" \
  's|    steps:|    steps:\n      - run: git clone https://example.invalid/x|'
road "another secret is refused" "reads the secret DEPLOY_TOKEN" \
  's|image-key: .*|image-key: ${{ secrets.DEPLOY_TOKEN }}|'
road "a write permission is refused" "grants contents: write" 's|contents: read|contents: write|'
road "an action that is not pinned is refused" "neither whuppi/ci's nor pinned" \
  's|    steps:|    steps:\n      - uses: someone/thing@v1|'
road "rows with no environment are refused" "names no environment" '/environment:/d'
road "a row with no source is refused" "is not the pull request" '/source-commit:/d'
road "a typed commit is refused" "is not the pull request" 's|source-commit: .*|source-commit: ${{ github.sha }}|'
road "a rows job with no permissions map is refused" "states no permissions map" '/permissions:/,+1d'
road "a job that reads the key and names no environment is refused" "reads the secret MACOS_VM_IMAGE_KEY and names no environment" '/environment:/d'
road "an environment with no reviewers is refused" "states with no list of reviewers" 's|environment: strangers|environment: open|'
road "an environment that the file does not state is refused" "states with no list of reviewers" 's|environment: strangers|environment: other|'
workflow "$repo" x.yml "${road_on#permissions: \{\}
}" "$road_job"
lint "$repo"
flagged "$(road_section "$out")" "states no permissions: {} at its top" "no permissions at the top"
ok "a road with no permissions: {} at its top is refused"
workflow "$repo" x.yml "$road_on" "$road_job
    secrets: inherit"
lint "$repo"
flagged "$(road_section "$out")" "hands every secret on" "secrets: inherit"
ok "secrets: inherit is refused"

# --- a call gives an action what it declares ---------------------------------
call_section() {
  awk '/^── every call of an action passes inputs/ { on = 1; next } /^(── |Workflow rules)/ { on = 0 } on' <<<"$1"
}
repo="$work/calls"
new_repo "$repo"
mkdir -p "$repo/tool/act"
printf 'name: a\ndescription: d\ninputs:\n  one:\n    description: d\n    required: true\n  two:\n    description: d\nruns:\n  using: composite\n  steps:\n    - run: echo a\n      shell: bash\n' > "$repo/tool/act/action.yml"
workflow "$repo" x.yml "$push" '  a:
    runs-on: ubuntu-24.04
    steps:
      - uses: ./tool/act
        with:
          one: x
          two: y'
lint "$repo"
clean "$(call_section "$out")" "a call with declared inputs"
ok "a call that gives what the action declares passes"
workflow "$repo" x.yml "$push" '  a:
    runs-on: ubuntu-24.04
    steps:
      - uses: ./tool/act
        with:
          tow: y
      - uses: whuppi/ci/actions/plan@main
        with:
          outside-only: true
      - uses: whuppi/ci/actions/nothing@main'
lint "$repo"
flagged "$(call_section "$out")" "is given the input tow, which it does not declare" "an unknown input of a local action"
flagged "$(call_section "$out")" "is not given the input one, which it requires" "a required input"
flagged "$(call_section "$out")" "is given the input outside-only, which it does not declare" "an old input of a whuppi/ci action"
flagged "$(call_section "$out")" "names no action of the pinned whuppi/ci" "an action that is not there"
ok "an input an action does not declare, one it requires and an action that is not there are refused"

echo "lint_workflows_test: all cases pass"
