#!/usr/bin/env bash
# Tests: tool/lint_workflows.sh
# Proves lint_workflows.sh offline. Each rule gets a small repository built
# in a temporary folder: one that passes, and one per way the rule can be
# broken, each of which must exit 1 and print the finding. Covers:
#   no logic in YAML  a run: block of any length passes; control flow, a
#                     function or a GitHub expression fails in a composite
#                     action at any path and in a workflow of any trigger
#   job names         a job with steps has a name of one form; a workflow
#                     with only workflow_call is not read
#   typed rows        a row outside any marker block fails, whatever its keys
#   runner words      a tail that no generated row carries fails
#   job gates         a job gated on its own first steps fails
#   max-parallel      one-at-a-time jobs hold 1, and no other job holds it
#   job timeouts      a job with steps states its time; a job-level uses:
#                     states none; a matrix.<key> row holds the key
#   one home          lint_actions.sh passes a repository whose only fault is
#                     a workflow fault, which this script finds
#   the wall          pr-checks runs the script with no if; stamped-files
#                     lists it and the support tool's files
#   no yq             exits 2, and so does a root that is not a folder
# Run by `make test-tools`.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
lint="$here/../lint_workflows.sh"
repo="$here/../.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the repository that passes every rule ------------------------------

# build <dir>: a package-shaped repository: a caller stub with a job-level
# uses:, and a rows job whose one marker block holds two generated rows.
build() {
  local dir="$1"
  mkdir -p "$dir/.github/workflows"
  git -C "$dir" init -q
  printf 'name: caller\non:\n  pull_request:\njobs:\n  checks:\n    uses: whuppi/ci/.github/workflows/pr-checks.yml@main\n' > "$dir/.github/workflows/caller.yml"
  {
    printf 'name: rows\non:\n  workflow_dispatch:\njobs:\n'
    printf '  rows:\n    name: ${{ matrix.name }}\n    runs-on: ${{ matrix.runner }}\n    timeout-minutes: ${{ matrix.timeout }}\n'
    printf '    strategy:\n      fail-fast: false\n      matrix:\n        include:\n'
    printf '          # support:begin matrix-base\n'
    printf '          - { name: "capability: Firefox (ubuntu-x64)", runner: ubuntu-24.04, timeout: 10 }\n'
    printf '          - { name: "capability: Safari (macos-arm64)", runner: macos-15, timeout: 20 }\n'
    printf '          # support:end matrix-base\n'
    printf '    steps:\n      - run: echo ok\n'
  } > "$dir/.github/workflows/rows.yml"
}

# write_action <dir> <capability> <run lines...>: an action.yml with one
# run: step made of the given lines (its run: key is line 9), and a uses:
# step before it.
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

n=0
fresh() { n=$((n + 1)); d="$work/r$n"; build "$d"; }

# lint <dir>: runs the lint; the output is in $out, the exit status in $code.
lint() {
  code=0
  out=$(bash "$lint" "$1" 2>&1) || code=$?
}

# passes <name> <dir>: the lint exits 0 with no finding.
passes() {
  lint "$2"
  [ "$code" -eq 0 ] || fail "$1: expected exit 0, got $code: $out"
  case "$out" in *"Workflow rules passed."*) ;; *) fail "$1: no pass line: $out" ;; esac
  ok "$1"
}

# fails <name> <dir> <finding>: the lint exits 1 and prints the finding.
fails() {
  lint "$2"
  [ "$code" -eq 1 ] || fail "$1: expected exit 1, got $code: $out"
  case "$out" in
    *"$3"*) ;;
    *) fail "$1: finding '$3' not printed: $out" ;;
  esac
  ok "$1"
}

# lacks <name> <dir> <text>: the lint does not print the text.
lacks() {
  lint "$2"
  case "$out" in *"$3"*) fail "$1: '$3' printed: $out" ;; *) ok "$1" ;; esac
}

fresh
passes "a repository that follows every rule passes" "$d"

# --- no logic in YAML ----------------------------------------------------

fresh
write_action "$d" cap 'echo 1' 'echo 2' 'echo 3' 'echo 4' 'echo 5' 'echo 6' 'echo 7' 'echo 8' 'echo 9'
passes "no logic: nine command lines pass, since no count is a rule" "$d"

fresh
for body in 'if true; then' 'for i in 1; do' 'while false; do' 'until true; do' 'case x in' 'function f' '  if true; then'; do
  write_action "$d" cap 'echo 1' "$body"
  fails "no logic: a line that begins with '${body#"${body%%[! ]*}"}' fails" "$d" "action.yml:11: run: block has control flow"
done

fresh
write_action "$d" cap 'echo 1' 'f() {'
fails "no logic: a function definition fails" "$d" "action.yml:11: run: block defines a function"

fresh
write_action "$d" cap 'echo ${{ inputs.value }}'
fails "no logic: a GitHub expression in the text fails" "$d" "action.yml:10: run: block has a GitHub expression"

fresh
write_action "$d" cap 'echo 1' 'ifconfig'
passes "no logic: a command that merely starts with if passes" "$d"

fresh
mkdir -p "$d/actions/capabilities/cap"
printf 'name: x\nruns: [\n' > "$d/actions/capabilities/cap/action.yml"
fails "no logic: a YAML that does not parse fails" "$d" "action.yml:1: does not parse"

fresh
mkdir -p "$d/.github/actions/x"
printf 'name: x\ndescription: a fixture\nruns:\n  using: composite\n  steps:\n    - name: Step\n      shell: bash\n      run: |\n        if true; then\n' > "$d/.github/actions/x/action.yml"
fails "no logic: control flow in a local composite action at any path fails" "$d" ".github/actions/x/action.yml:9: run: block has control flow"

fresh
printf 'name: x\non:\n  workflow_call: {}\njobs:\n  a:\n    steps:\n      - run: |\n          for i in 1 2; do echo "$i"; done\n' > "$d/.github/workflows/consumer-facing.yml"
fails "no logic: control flow in a workflow of any trigger fails" "$d" ".github/workflows/consumer-facing.yml:8: run: block has control flow"

fresh
printf 'name: x\non:\n  workflow_call: {}\njobs:\n  a:\n    steps:\n      - run: |\n          echo ${{ inputs.value }}\n' > "$d/.github/workflows/consumer-facing.yml"
fails "no logic: a GitHub expression in a run block of a workflow fails" "$d" ".github/workflows/consumer-facing.yml:8: run: block has a GitHub expression"

fresh
mkdir -p "$d/actions/capabilities/cap"
printf 'name: x\nruns:\n  using: composite\n  steps:\n    - uses: ./a\n    - uses: ./b\n' > "$d/actions/capabilities/cap/action.yml"
passes "no logic: an action of uses: steps only passes" "$d"

# --- a job with steps has one name form ----------------------------------

fresh
printf '  b:\n    name: "capability: Round trip (ubuntu-x64)"\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n' >> "$d/.github/workflows/rows.yml"
passes "names: a job with steps named by a known kind passes" "$d"

fresh
printf '  b:\n    steps:\n      - run: echo x\n' >> "$d/.github/workflows/rows.yml"
fails "names: a job with steps and no name fails" "$d" "job b has steps and no name"

fresh
printf '  b:\n    name: Other gate\n    steps:\n      - run: echo x\n' >> "$d/.github/workflows/rows.yml"
fails "names: a name with no kind fails" "$d" "job b is named 'Other gate'"

fresh
printf '  b:\n    name: "Capability: Other"\n    steps:\n      - run: echo x\n' >> "$d/.github/workflows/rows.yml"
fails "names: a kind with a capital letter fails" "$d" "job b is named 'Capability: Other'"

fresh
printf 'name: other\non: push\njobs:\n  b:\n    name: Other gate\n    steps:\n      - run: echo x\n' > "$d/.github/workflows/other.yml"
fails "names: a workflow with a push trigger is read" "$d" "job b is named 'Other gate'"

fresh
printf 'name: consumer\non:\n  workflow_call:\njobs:\n  b:\n    name: Other gate\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n' > "$d/.github/workflows/consumer.yml"
lacks "names: a workflow with only workflow_call is not read" "$d" "job b"

# --- finding lines: a header before the keys does not move them ----------

fresh
{
  printf '# one\n# two\n# three\n# four\n# five\n# six\n\n'
  printf 'name: commented\non:\n  workflow_dispatch:\njobs:\n  b:\n    name: Other gate\n    steps:\n      - run: echo x\n'
} > "$d/.github/workflows/commented.yml"
fails "lines: a name after a six-line header is reported on the name's own line" "$d" "commented.yml:13: job b is named 'Other gate'"

fresh
{
  printf '# one\n# two\n# three\n# four\n# five\n# six\n\n'
  printf 'name: commented\non:\n  workflow_dispatch:\njobs:\n  b:\n    name: "run: Gate"\n    steps:\n      - run: |\n          for i in 1 2; do echo "$i"; done\n'
} > "$d/.github/workflows/commented.yml"
fails "lines: control flow after a six-line header is reported on its own line" "$d" "commented.yml:16: run: block has control flow"

# --- no typed row -------------------------------------------------

fresh
printf 'name: typed\non:\n  workflow_dispatch:\njobs:\n  r:\n    strategy:\n      matrix:\n        include:\n          - { name: "capability: Typed (ubuntu-x64)", runner: ubuntu-24.04 }\n          # support:begin matrix\n          - { name: "capability: Generated (macos-arm64)", runner: macos-15 }\n          # support:end matrix\n' > "$d/.github/workflows/typed.yml"
fails "typed rows: a named row outside the markers fails at its line" "$d" ".github/workflows/typed.yml:9: a row is typed outside the markers"

fresh
printf 'name: typed\non:\n  workflow_dispatch:\njobs:\n  r:\n    strategy:\n      matrix:\n        include:\n          - { os: ubuntu-24.04, label: ubuntu-x64 }\n' > "$d/.github/workflows/typed.yml"
fails "typed rows: a row with no name key outside any marker fails" "$d" "a row is typed outside the markers"

fresh
printf 'name: typed\non:\n  workflow_dispatch:\njobs:\n  r:\n    strategy:\n      matrix:\n        include:\n          # support:begin fast\n          - { name: "capability: Fast (ubuntu-x64)", runner: ubuntu-24.04 }\n          # support:end fast\n          - { name: "capability: Beside (macos-arm64)", runner: macos-15 }\n' > "$d/.github/workflows/typed.yml"
fails "typed rows: a row beside a block named fast fails" "$d" "a row is typed outside the markers"

fresh
passes "typed rows: rows only inside the markers pass" "$d"

fresh
printf 'name: plain\non:\n  pull_request:\njobs:\n  r:\n    strategy:\n      matrix:\n        include:\n          - { name: "capability: Plain (ubuntu-x64)", runner: ubuntu-24.04 }\n' > "$d/.github/workflows/plain.yml"
fails "typed rows: a workflow with no marker block takes no typed row either" "$d" "a row is typed outside the markers"

# --- a runner word is a generated row's ----------------------------------

fresh
printf '  b:\n    name: "capability: Round trip (ubuntu-x64)"\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n' >> "$d/.github/workflows/rows.yml"
passes "runner word: a tail that a generated row carries passes" "$d"

fresh
printf '  b:\n    name: "capability: Round trip (ubuntu)"\n    steps:\n      - run: echo x\n' >> "$d/.github/workflows/rows.yml"
fails "runner word: a bare word that no generated row carries fails" "$d" "the runner word 'ubuntu' is the tail of no generated row name"

fresh
printf 'name: other\non:\n  pull_request:\njobs:\n  b:\n    name: "capability: Round trip (ubuntu-x64)"\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n' > "$d/.github/workflows/other.yml"
passes "runner word: a tail of a generated row in another workflow passes" "$d"

fresh
rm -f "$d/.github/workflows/rows.yml"
printf 'name: plain\non:\n  pull_request:\njobs:\n  b:\n    name: "capability: Round trip (ubuntu-x64)"\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n' > "$d/.github/workflows/plain.yml"
fails "runner word: a tail in a repository with no generated row fails" "$d" "the runner word 'ubuntu-x64' is the tail of no generated row name"

fresh
printf '  b:\n    name: "capability: A round trip (${{ matrix.label }})"\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n' >> "$d/.github/workflows/rows.yml"
fails "runner word: a matrix tail whose key no generated row gives fails" "$d" "no generated row gives label"

fresh
printf 'name: label\non:\n  workflow_dispatch:\njobs:\n  b:\n    name: "capability: A round trip (${{ matrix.label }})"\n    strategy:\n      matrix:\n        include:\n          # support:begin matrix-label\n          - { name: "capability: Round (ubuntu-x64)", label: ubuntu-x64 }\n          # support:end matrix-label\n    timeout-minutes: 5\n    steps:\n      - run: echo x\n' > "$d/.github/workflows/label.yml"
passes "runner word: a matrix tail whose generated values are tails passes" "$d"

# --- a job gated on its own first steps ----------------------------------

fresh
{
  printf '  g:\n    name: "run: Gate"\n    timeout-minutes: 5\n    steps:\n'
  printf '      - uses: actions/checkout@0000000000000000000000000000000000000000\n'
  printf '      - id: gate\n'
  printf '        run: echo decide\n'
  printf '      - if: steps.gate.outputs.match == %s\n' "'true'"
  printf '        run: make a\n'
  printf '      - if: steps.gate.outputs.match == %s\n' "'true'"
  printf '        run: make b\n'
} >> "$d/.github/workflows/rows.yml"
fails "job gate: every step after the first two gated on the second step fails" "$d" "g: every step after the first two is gated on steps.gate.outputs"

fresh
{
  printf '  g:\n    name: "run: Gate"\n    timeout-minutes: 5\n    steps:\n'
  printf '      - id: first\n'
  printf '        uses: actions/checkout@0000000000000000000000000000000000000000\n'
  printf '      - run: echo x\n'
  printf '      - if: steps.first.outputs.ready == %s\n' "'true'"
  printf '        run: make a\n'
} >> "$d/.github/workflows/rows.yml"
fails "job gate: the first step's id gates too" "$d" "g: every step after the first two is gated on steps.first.outputs"

fresh
{
  printf '  g:\n    name: "run: Gate"\n    timeout-minutes: 5\n    steps:\n'
  printf '      - id: row\n'
  printf '        run: echo resolve\n'
  printf '      - uses: actions/checkout@0000000000000000000000000000000000000000\n'
  printf '      - if: steps.row.outputs.java == %s\n' "'true'"
  printf '        run: make a\n'
  printf '      - if: steps.row.outputs.chrome == %s\n' "'true'"
  printf '        run: make b\n'
} >> "$d/.github/workflows/rows.yml"
passes "job gate: the row resolver's switch keys are work, not a gate" "$d"

fresh
{
  printf '  g:\n    name: "run: Gate"\n    timeout-minutes: 5\n    steps:\n'
  printf '      - uses: actions/checkout@0000000000000000000000000000000000000000\n'
  printf '      - run: echo work\n'
  printf '      - id: moved\n'
  printf '        run: echo move\n'
  printf '      - if: steps.moved.outputs.changed == %s\n' "'true'"
  printf '        run: make a\n'
  printf '      - if: steps.moved.outputs.changed == %s\n' "'true'"
  printf '        run: make b\n'
} >> "$d/.github/workflows/rows.yml"
passes "job gate: the result of work from a step past the first two is no gate" "$d"

fresh
{
  printf '  g:\n    name: "run: Gate"\n    timeout-minutes: 5\n    steps:\n'
  printf '      - uses: actions/checkout@0000000000000000000000000000000000000000\n'
  printf '      - id: gate\n'
  printf '        run: echo decide\n'
  printf '      - if: steps.gate.outputs.match == %s\n' "'true'"
  printf '        run: make a\n'
  printf '      - run: make report\n'
} >> "$d/.github/workflows/rows.yml"
passes "job gate: one ungated step among the rest is work" "$d"

# --- max-parallel belongs to a one-at-a-time job -------------------------

fresh
{
  printf '  j:\n    strategy:\n      max-parallel: 1\n      matrix:\n        include:\n'
  printf '          # support:begin matrix-base-one-at-a-time\n'
  printf '          # support:end matrix-base-one-at-a-time\n'
} >> "$d/.github/workflows/rows.yml"
passes "max-parallel: 1 on a one-at-a-time job passes" "$d"

fresh
{
  printf '  j:\n    strategy:\n      max-parallel: 1\n      matrix:\n        include:\n'
  printf '          # support:begin matrix-base\n'
  printf '          # support:end matrix-base\n'
} >> "$d/.github/workflows/rows.yml"
fails "max-parallel: a plain job that holds max-parallel fails" "$d" "max-parallel on a job that holds no one-at-a-time matrix block"

fresh
{
  printf '  j:\n    strategy:\n      matrix:\n        include:\n'
  printf '          # support:begin matrix-pair-wise-one-at-a-time\n'
  printf '          # support:end matrix-pair-wise-one-at-a-time\n'
} >> "$d/.github/workflows/rows.yml"
fails "max-parallel: a one-at-a-time block with no max-parallel fails" "$d" "a one-at-a-time block with no max-parallel: 1"

fresh
{
  printf '  j:\n    strategy:\n      max-parallel: 2\n      matrix:\n        include:\n'
  printf '          # support:begin matrix-base-one-at-a-time\n'
  printf '          # support:end matrix-base-one-at-a-time\n'
} >> "$d/.github/workflows/rows.yml"
fails "max-parallel: max-parallel: 2 on a one-at-a-time job fails" "$d" "a one-at-a-time job holds max-parallel: 1, found 2"

# --- every job with steps states its time --------------------------------

fresh
printf '  z:\n    name: "static: Untimed"\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo x\n' >> "$d/.github/workflows/rows.yml"
fails "timeouts: a job with steps and no timeout-minutes fails" "$d" "job z has steps and states no timeout-minutes"

fresh
printf '  u:\n    uses: whuppi/ci/.github/workflows/x.yml@main\n    timeout-minutes: 5\n' >> "$d/.github/workflows/rows.yml"
fails "timeouts: a job-level uses: that states timeout-minutes fails" "$d" "job u is a job-level uses: and states timeout-minutes"

fresh
{
  printf '  m:\n    name: ${{ matrix.name }}\n    timeout-minutes: ${{ matrix.timeout }}\n'
  printf '    strategy:\n      matrix:\n        include:\n'
  printf '          # support:begin matrix-base-one-at-a-time\n'
  printf '          - { name: "capability: Solo (ubuntu-x64)", runner: ubuntu-24.04 }\n'
  printf '          # support:end matrix-base-one-at-a-time\n'
  printf '    steps:\n      - run: echo x\n'
} >> "$d/.github/workflows/rows.yml"
fails "timeouts: a matrix.timeout job whose row holds no timeout fails" "$d" "its row \"capability: Solo (ubuntu-x64)\" holds no timeout"

fresh
printf '  e:\n    name: "static: Expression"\n    timeout-minutes: ${{ fromJSON(vars.T) }}\n    steps:\n      - run: echo x\n' >> "$d/.github/workflows/rows.yml"
passes "timeouts: an expression that is not matrix.<key> passes" "$d"

fresh
{
  printf '  b:\n    name: Other gate\n    steps:\n      - run: echo x\n'
  printf '  c:\n    name: "capability: Round trip (ubuntu)"\n    steps:\n      - run: echo x\n'
} >> "$d/.github/workflows/rows.yml"
write_action "$d" cap 'if true; then'
lint "$d"
[ "$code" -eq 1 ] || fail "all rules: expected exit 1, got $code"
for want in 'action.yml:10: run: block has control flow' "job b is named 'Other gate'" "the runner word 'ubuntu' is the tail of no generated row name"; do
  case "$out" in *"$want"*) ;; *) fail "all rules: '$want' missing from the single run: $out" ;; esac
done
ok "every rule prints its findings in one run"

# --- the one home: a copy of the tracked tree with one workflow fault -----

n=$((n + 1))
d="$work/r$n"
mkdir -p "$d"
(cd "$repo" && git ls-files --cached --others --exclude-standard -z | xargs -0 tar -cf -) | (cd "$d" && tar -xf -)
git -C "$d" init -q
printf '\n  zz:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo x\n' >> "$d/.github/workflows/mac-runner-selftest.yml"
code=0
out=$(bash "$here/lint_actions.sh" "$d" 2>&1) || code=$?
[ "$code" -eq 0 ] || fail "one home: lint_actions.sh fails a workflow-only fault, exit $code: $out"
ok "one home: lint_actions.sh passes a repository whose only fault is a workflow fault"
lint "$d"
[ "$code" -eq 1 ] || fail "one home: lint_workflows.sh expected exit 1, got $code"
case "$out" in *"job zz has steps and no name"*) ;; *) fail "one home: the finding is missing: $out" ;; esac
ok "one home: lint_workflows.sh finds the fault"

# --- the wall: pr-checks runs the script with no switch ------------------

wall_if="$(yq '.jobs.workflow-lint.steps[] | select(.run == "bash .whuppi-ci/tool/lint_workflows.sh") | has("if")' "$repo/.github/workflows/pr-checks.yml")"
[ "$wall_if" = false ] || fail "the wall: the step that runs lint_workflows.sh is missing or has an if: '$wall_if'"
ok "the wall: pr-checks runs lint_workflows.sh in workflow-lint with no if"

for f in lint_workflows.sh support_matrix/lib/src/names.dart support_matrix/lib/src/tables.dart support_matrix/lib/src/runner_labels.dart; do
  grep -qx "$f" "$repo/tool/stamped-files.txt" || fail "the wall: stamped-files.txt does not list $f"
done
ok "the wall: stamped-files.txt lists the script and the support tool files it imports"

# --- no yq, and a root that is not a folder -----------------------------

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

echo "lint_workflows_test: all cases pass"
