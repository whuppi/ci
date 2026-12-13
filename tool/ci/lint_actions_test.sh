#!/usr/bin/env bash
# Proves lint_actions.sh offline. Each rule gets a small repository built
# in a temporary folder: one that passes, and one per way the rule can be
# broken, each of which must exit 1 and print the finding. Covers:
#   rule 1  nine command lines fail, eight (with blank and comment lines) pass;
#           each control word, a function and a GitHub expression fail; a
#           uses: step passes; the finding names the line of the run: key;
#           every workflow of .github/workflows is read, not only the self- ones
#   rule 2  a script with no test fails; a Tests: header covers a script; a
#           header that names another script does not
#   rule 3  a test with no script beside it and no Tests line fails; a Tests
#           line that names a missing file fails; a Tests line to a file passes;
#           a test with no closing line, or with another name's, fails
#   rule 4  a read key in no list fails, in two lists fails, a row field of
#           the first part needs no list
#   rule 5  a capability with no job and no line fails; a job by either path,
#           or a row key, or a line with a reason passes; a comment proves
#           nothing; an empty reason and a line for a proven capability fail
#   rule 6  a folder directly under actions/ or actions/capabilities/ without an
#           action.yml fails; a fixtures folder below an action passes
#   rule 7  a capability step whose if reads another key first fails; a key with
#           the default false that is no folder name fails
#   rule 8  two scripts of one name fail; a test of the same name is no script
#   rule 9  an input or an output with no description fails; an id with a capital
#           fails; described, lower-case ids pass
#   rule 10 a script over 300 lines with no line in the list fails, with a line
#           passes; a line with no reason, for a short script or for a missing
#           file fails
#   rule 11 an override that does not start with the folder's name fails, one
#           that does passes; a variable outside the Overrides block is not read
#   rule 12 GITHUB_OUTPUT, `>` and `>>` onto RESULT_FILE in a script fail;
#           write_result and a comment pass
#   rule 13 a path in backticks that does not exist fails; a file, a folder, a
#           glob and a path with a line in the elsewhere file pass
#   rule 15 a job name of a known kind and a generated row's own name pass, in
#           every self-*.yml; a name with no kind and one with another kind fail,
#           in a self- file other than self-check.yml too
#   rule 16 a hand-written row of a workflow whose matrix is generated fails at
#           its line; the same row inside the markers passes; a workflow with no
#           generated matrix takes no typed-row finding
#   rule 17 a capability or action job whose runner word is a runner label
#           passes, and one whose name reads ${{ matrix.key }} passes when every
#           row value of that key is a label; a bare runner word that is none, a
#           value that is none, and a matrix with no rows fail
#   rule 18 a job whose steps after the first two are all gated on an output
#           of one of the first two fails; a gate named by the first step's id
#           fails too; the row resolver's switch keys, a gate that is not among
#           the first two steps, and one ungated step pass
#   rule 19 max-parallel: 1 on a job with a one-at-a-time block passes; the key
#           on a plain job, its absence on a one-at-a-time job, and any other
#           value there fail
#   rule 20 a machine or capability word in a file of the generic scope fails
#           at its line — in the tool's lib and bin, the capability library,
#           the retry script, and the lint itself past its exempt list line;
#           words in a capability's own folder pass, and folder names read from
#           the tree at run time are known without being typed
#   rule 14 line 2 that is code, a directive or the file's own name fails; a
#           sentence passes
#   all     every finding of every rule is printed in one run; without yq the
#           lint refuses to run with exit 2
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
lint="$here/lint_actions.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the repository that passes every rule ------------------------------

# write_action <dir> <capability> <run lines...>: an action.yml with one
# run: step made of the given lines, and a uses: step before it.
write_action() {
  local dir="$1" cap="$2" f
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
    local line
    for line in "$@"; do
      printf '        %s\n' "$line"
    done
  } > "$f"
}

# build <dir>: capabilities cap (proven by a job), linux-vm (proven by a job)
# and other (excused), each with a script and its test.
build() {
  local dir="$1" cap sc
  mkdir -p "$dir"
  git -C "$dir" init -q
  for cap in cap linux-vm other; do
    sc="x_${cap//-/_}"
    write_action "$dir" "$cap" "bash \"\$GITHUB_ACTION_PATH/$sc.sh\""
    printf '#!/usr/bin/env bash\n# Does x.\necho x\n' > "$dir/actions/capabilities/$cap/$sc.sh"
    printf '#!/usr/bin/env bash\n# Proves x.\necho "%s_test: all cases pass"\n' "$sc" > "$dir/actions/capabilities/$cap/${sc}_test.sh"
  done
  printf '#!/usr/bin/env bash\n# Checks a row.\nfor key in java; do\n  :\ndone\nfor key in make; do\n  :\ndone\n' > "$dir/actions/capabilities/linux-vm/check_row_for_vm.sh"
  printf '#!/usr/bin/env bash\n# Proves it.\necho "check_row_for_vm_test: all cases pass"\n' > "$dir/actions/capabilities/linux-vm/check_row_for_vm_test.sh"
  mkdir -p "$dir/tool/ci" "$dir/.github/workflows" "$dir/tool/support_matrix/data"
  {
    printf '# Fixture labels.\n'
    printf 'ubuntu-24.04\tubuntu-x64\n'
    printf 'macos-15\tmacos-arm64\n'
    printf 'windows-2025-vs2026\twindows-x64\n'
  } > "$dir/tool/support_matrix/data/runner_labels.txt"
  {
    printf '# Fixture rule data.\n'
    printf 'row-check-script\tactions/capabilities/linux-vm/check_row_for_vm.sh\n'
    printf 'runner-labels\ttool/support_matrix/data/runner_labels.txt\n'
  } > "$dir/tool/ci/lint_data.txt"
  printf '# Keys.\n\n# Row fields: no capability reads them.\nname\n\n# Read keys: each is an input.\njava\nmake\n' > "$dir/tool/row_keys.txt"
  {
    printf 'jobs:\n  a:\n    steps:\n'
    printf '      - uses: ./actions/capabilities/cap\n'
    printf '      - uses: ./ci/actions/capabilities/linux-vm\n'
  } > "$dir/.github/workflows/self-check.yml"
  printf '# Excused.\nother\tneeds a device no hosted runner has\n' > "$dir/tool/ci/unproven_capabilities.txt"
}

# lint <dir>: runs the lint; the output is in $out, the exit status in $code.
lint() {
  code=0
  out=$(bash "$lint" "$1" 2>&1) || code=$?
}

# passes <name> <dir>: the lint exits 0 with no finding.
passes() {
  lint "$2"
  [ "$code" -eq 0 ] || fail "$1: expected exit 0, got $code: $out"
  case "$out" in *"Action rules passed."*) ;; *) fail "$1: no pass line: $out" ;; esac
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

# finds <name> <dir> <text>: the lint prints the text, which names the finding.
finds() {
  lint "$2"
  case "$out" in *"$3"*) ok "$1" ;; *) fail "$1: '$3' not printed: $out" ;; esac
}

# lacks <name> <dir> <text>: the lint does not print the text.
lacks() {
  lint "$2"
  case "$out" in *"$3"*) fail "$1: '$3' printed: $out" ;; *) ok "$1" ;; esac
}

n=0
fresh() { n=$((n + 1)); d="$work/r$n"; build "$d"; }

fresh
passes "a repository that follows every rule passes" "$d"

# --- rule 1: no logic in YAML --------------------------------------------

fresh
write_action "$d" cap 'echo 1' 'echo 2' 'echo 3' 'echo 4' 'echo 5' 'echo 6' 'echo 7' 'echo 8' '' '# a comment'
passes "rule 1: eight command lines, a blank and a comment pass" "$d"

fresh
write_action "$d" cap 'echo 1' 'echo 2' 'echo 3' 'echo 4' 'echo 5' 'echo 6' 'echo 7' 'echo 8' 'echo 9'
fails "rule 1: nine command lines fail, at the line of run:" "$d" "actions/capabilities/cap/action.yml:9: run: block has 9 lines of commands"

fresh
for body in 'if true; then' 'for i in 1; do' 'while false; do' 'until true; do' 'case x in' 'function f' '  if true; then'; do
  write_action "$d" cap 'echo 1' "$body"
  fails "rule 1: a line that begins with '${body#"${body%%[! ]*}"}' fails" "$d" "action.yml:9: run: block has control flow"
done

fresh
write_action "$d" cap 'echo 1' 'f() {'
fails "rule 1: a function definition fails" "$d" "action.yml:9: run: block defines a function"

fresh
write_action "$d" cap 'echo ${{ inputs.value }}'
fails "rule 1: a GitHub expression in the text fails" "$d" "action.yml:9: run: block has a GitHub expression"

fresh
write_action "$d" cap 'echo 1' 'ifconfig'
passes "rule 1: a command that merely starts with if passes" "$d"

fresh
printf 'name: x\nruns:\n  using: composite\n  steps:\n    - uses: ./a\n    - uses: ./b\n' > "$d/actions/capabilities/cap/action.yml"
passes "rule 1: an action of uses: steps only passes" "$d"

fresh
printf 'name: x\nruns: [\n' > "$d/actions/capabilities/cap/action.yml"
fails "rule 1: a YAML that does not parse fails" "$d" "action.yml:1: does not parse"

# every workflow of .github/workflows is checked, not only the self- ones
fresh
printf 'name: x\non:\n  workflow_call: {}\njobs:\n  a:\n    steps:\n      - run: |\n          echo ${{ inputs.value }}\n' > "$d/.github/workflows/consumer-facing.yml"
fails "rule 1: a GitHub expression in a non-self workflow fails too" "$d" ".github/workflows/consumer-facing.yml:7: run: block has a GitHub expression"

fresh
printf 'name: x\non:\n  workflow_call: {}\njobs:\n  a:\n    steps:\n      - run: |\n          for i in 1 2; do echo "$i"; done\n' > "$d/.github/workflows/consumer-facing.yml"
fails "rule 1: control flow in a non-self workflow fails too" "$d" ".github/workflows/consumer-facing.yml:7: run: block has control flow"

fresh
printf 'name: x\non:\n  workflow_call: {}\njobs:\n  a:\n    steps:\n      - name: call\n        shell: bash\n        run: bash .whuppi-ci/tool/ci/a_script.sh\n' > "$d/.github/workflows/consumer-facing.yml"
passes "rule 1: a non-self workflow of short script calls passes" "$d"

# --- rule 2: every script has a test -------------------------------------

fresh
printf '#!/usr/bin/env bash\n# Does y.\n' > "$d/actions/capabilities/cap/y.sh"
fails "rule 2: a script with no test fails" "$d" "actions/capabilities/cap/y.sh:1: no y_test.sh beside it"

fresh
printf '#!/usr/bin/env bash\n# Does y.\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Tests: y.sh\necho "x_cap_test: all cases pass"\n' > "$d/actions/capabilities/cap/x_cap_test.sh"
passes "rule 2: a Tests: header covers the script" "$d"

fresh
printf '#!/usr/bin/env bash\n# Does y.\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Tests: z.sh\necho "x_cap_test: all cases pass"\n' > "$d/actions/capabilities/cap/x_cap_test.sh"
fails "rule 2: a Tests: header that names another script covers nothing" "$d" "cap/y.sh:1: no y_test.sh beside it"

fresh
printf '#!/usr/bin/env bash\n# Does y.\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Tests: y.sh\necho "x_other_test: all cases pass"\n' > "$d/actions/capabilities/other/x_other_test.sh"
fails "rule 2: a Tests: header in another folder covers nothing" "$d" "cap/y.sh:1: no y_test.sh beside it"

# --- rule 3: every test is beside its script and closes -------------------

fresh
printf '#!/usr/bin/env bash\n# Proves it.\necho "lonely_test: all cases pass"\n' > "$d/tool/ci/lonely_test.sh"
finds "rule 3: a test with no script beside it and no Tests line fails" "$d" "tool/ci/lonely_test.sh:1: no lonely.sh beside it"

fresh
printf '#!/usr/bin/env bash\n# Tests: tool/ci/gone.sh\necho "lonely_test: all cases pass"\n' > "$d/tool/ci/lonely_test.sh"
finds "rule 3: a Tests line that names a missing file fails" "$d" "tool/ci/lonely_test.sh:2: its Tests line names tool/ci/gone.sh, which does not exist"

fresh
printf '#!/usr/bin/env bash\n# Tests: actions/capabilities/cap/x_cap.sh\necho "lonely_test: all cases pass"\n' > "$d/tool/ci/lonely_test.sh"
lacks "rule 3: a Tests line that names a file passes" "$d" "lonely_test.sh"

fresh
printf '#!/usr/bin/env bash\n# Proves x.\necho ok\n' > "$d/actions/capabilities/cap/x_cap_test.sh"
finds "rule 3: a test with no closing line fails" "$d" 'x_cap_test.sh:1: does not end with: echo "x_cap_test: all cases pass"'

fresh
printf '#!/usr/bin/env bash\n# Proves x.\necho "another_test: all cases pass"\n' > "$d/actions/capabilities/cap/x_cap_test.sh"
finds "rule 3: a closing line with another name fails" "$d" 'x_cap_test.sh:1: does not end with'

# --- rule 4: every row key is decided ------------------------------------

fresh
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\njava\nmake\nextra\n' > "$d/tool/row_keys.txt"
fails "rule 4: a read key in no list fails, at its line" "$d" "tool/row_keys.txt:9: key extra is in none of the lists"

fresh
printf '#!/usr/bin/env bash\nfor key in java make; do\n  :\ndone\nfor key in make; do\n  :\ndone\n' > "$d/actions/capabilities/linux-vm/check_row_for_vm.sh"
fails "rule 4: a key in two lists fails" "$d" "key make is in 2 lists"

fresh
printf '# Keys.\n\n# Row fields.\nname\nrunner\n\n# Read keys.\njava\nmake\n' > "$d/tool/row_keys.txt"
passes "rule 4: a row field of the first part needs no list" "$d"

fresh
printf '#!/usr/bin/env bash\nfor key in java; do\n  :\ndone\n' > "$d/actions/capabilities/linux-vm/check_row_for_vm.sh"
fails "rule 4: a script with one list leaves the other keys undecided" "$d" "key make is in none of the lists"

fresh
rm "$d/actions/capabilities/linux-vm/check_row_for_vm.sh"
fails "rule 4: a missing check_row_for_vm.sh fails" "$d" "actions/capabilities/linux-vm/check_row_for_vm.sh:1: missing"

# --- rule 5: every capability is proven or excused -----------------------

fresh
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "rule 5: a capability with no job and no line fails" "$d" "actions/capabilities/other:1: no job of .github/workflows/self-check.yml proves it"

fresh
printf '      - uses: ./ci/actions/capabilities/other\n' >> "$d/.github/workflows/self-check.yml"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
passes "rule 5: a job by the ./ci/ path proves a capability" "$d"

fresh
printf '      - uses: ./actions/capabilities/other-two\n' >> "$d/.github/workflows/self-check.yml"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "rule 5: a job of a longer name proves nothing" "$d" "actions/capabilities/other:1: no job"

fresh
printf '  r:\n    strategy:\n      matrix:\n        include:\n          - { name: "capability: Other (ubuntu)", runner: ubuntu-24.04, make: check-other, other: true, timeout: 10, class: base }\n' >> "$d/.github/workflows/self-check.yml"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
passes "rule 5: a generated row with the capability's key proves it" "$d"

fresh
printf '  r:\n    strategy:\n      matrix:\n        include:\n          - { name: "capability: Another (ubuntu)", runner: ubuntu-24.04, make: check-other, another: true, timeout: 10, class: base }\n' >> "$d/.github/workflows/self-check.yml"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "rule 5: a generated row with a longer key proves nothing" "$d" "actions/capabilities/other:1: no job"

fresh
printf '      # - uses: ./actions/capabilities/other\n' >> "$d/.github/workflows/self-check.yml"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "rule 5: a commented job proves nothing" "$d" "actions/capabilities/other:1: no job"

fresh
printf '      - uses: ./actions/make-target\n        with:\n          row: %s\n' "'{\"name\":\"p\",\"other\":\"x\"}'" >> "$d/.github/workflows/self-check.yml"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
passes "rule 5: a row key set in a row: value proves a capability" "$d"

fresh
printf '      - name: other\n        run: echo "other":\n' >> "$d/.github/workflows/self-check.yml"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "rule 5: the name outside a row: value proves nothing" "$d" "actions/capabilities/other:1: no job"

fresh
printf 'other\t\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "rule 5: a line with an empty reason fails" "$d" "tool/ci/unproven_capabilities.txt:1: other has no reason"

fresh
printf 'other\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "rule 5: a line with no tab fails" "$d" "tool/ci/unproven_capabilities.txt:1: other has no reason"

fresh
printf 'cap\tbecause\nother\tbecause\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "rule 5: a line for a proven capability fails" "$d" "tool/ci/unproven_capabilities.txt:1: cap is proven by a job"

fresh
rm "$d/tool/ci/unproven_capabilities.txt"
fails "rule 5: no excuses file leaves an unproven capability a finding" "$d" "actions/capabilities/other:1: no job"

# --- rule 6: every action folder has an action.yml ----------------------

fresh
mkdir -p "$d/actions/stray"
printf '#!/usr/bin/env bash\n# Does x.\n' > "$d/actions/stray/stray.sh"
printf '#!/usr/bin/env bash\n# Proves x.\n' > "$d/actions/stray/stray_test.sh"
fails "rule 6: a folder under actions/ with no action.yml fails" "$d" "actions/stray:1: no action.yml"

fresh
mkdir -p "$d/actions/capabilities/stray"
printf 'x\n' > "$d/actions/capabilities/stray/notes.txt"
fails "rule 6: a folder under actions/capabilities/ with no action.yml fails" "$d" "actions/capabilities/stray:1: no action.yml"

fresh
mkdir -p "$d/actions/make-target/fixtures/pkg" "$d/actions/capabilities/cap/fixtures/pkg"
printf 'name: make-target\ndescription: a fixture\nruns:\n  using: composite\n  steps: []\n' > "$d/actions/make-target/action.yml"
printf 'x\n' > "$d/actions/make-target/fixtures/pkg/Makefile"
printf 'x\n' > "$d/actions/capabilities/cap/fixtures/pkg/Makefile"
passes "rule 6: a folder below an action is not an action folder; actions/capabilities itself needs none" "$d"

# --- rule 7: a switch key is its capability's folder name -----------------

# write_setup <dir> <uses folder> <if expression>: an actions/setup/action.yml
# with one step that uses the capability folder under that if.
write_setup() {
  mkdir -p "$1/actions/setup"
  {
    echo "name: setup"
    echo "description: a fixture"
    echo "runs:"
    echo "  using: composite"
    echo "  steps:"
    echo "    - uses: whuppi/ci/actions/capabilities/$2@main"
    echo "      if: $3"
  } > "$1/actions/setup/action.yml"
}

fresh
write_setup "$d" cap "steps.row.outputs.other == 'true'"
finds "rule 7: a step whose if reads another key first fails" "$d" "actions/setup/action.yml:7: the if of a step that uses capabilities/cap reads steps.row.outputs.other first"

fresh
write_setup "$d" cap "steps.row.outputs.cap == 'true' && steps.row.outputs.other == ''"
lacks "rule 7: the folder's own key first passes, other keys after it" "$d" "reads steps.row.outputs"

fresh
write_setup "$d" cap "always()"
lacks "rule 7: an if with no row key is not checked" "$d" "reads steps.row.outputs"

fresh
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\njava\nmake\nemu\tfalse\n' > "$d/tool/row_keys.txt"
finds "rule 7: a key with the default false that is no folder fails, at its line" "$d" "tool/row_keys.txt:9: key emu has the default false"

fresh
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\ncap\tfalse\ncap-extra\tfalse\nmake\n' > "$d/tool/row_keys.txt"
lacks "rule 7: a false key that is a folder, or starts with a folder and a hyphen, passes" "$d" "has the default false"

fresh
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\ncap\ttrue\nsome\tx\nmake\n' > "$d/tool/row_keys.txt"
lacks "rule 7: a key whose default is not false is not checked" "$d" "has the default false"

# --- rule 8: no two scripts share a name ----------------------------------

fresh
printf '#!/usr/bin/env bash\n# Does it.\n' > "$d/actions/capabilities/cap/dup.sh"
printf '#!/usr/bin/env bash\n# Proves it.\necho "dup_test: all cases pass"\n' > "$d/actions/capabilities/cap/dup_test.sh"
printf '#!/usr/bin/env bash\n# Does it.\n' > "$d/tool/ci/dup.sh"
printf '#!/usr/bin/env bash\n# Proves it.\necho "dup_test: all cases pass"\n' > "$d/tool/ci/dup_test.sh"
finds "rule 8: two scripts of one name fail, the second names the first" "$d" "tool/ci/dup.sh:1: the name is also the name of actions/capabilities/cap/dup.sh"
lacks "rule 8: two tests of one name are no scripts of one name" "$d" "dup_test.sh:1: the name is also"

# --- rule 9: every input and output is described -----------------------------

# write_io <dir> <inputs and outputs text>: cap's action.yml with the text before runs:.
write_io() {
  {
    echo "name: cap"
    echo "description: a fixture"
    printf '%s\n' "$2"
    echo "runs:"
    echo "  using: composite"
    echo "  steps:"
    echo "    - uses: actions/checkout@0000000000000000000000000000000000000000"
  } > "$1/actions/capabilities/cap/action.yml"
}

fresh
write_io "$d" 'inputs:
  floor:
    required: false'
finds "rule 9: an input with no description fails, at its line" "$d" "actions/capabilities/cap/action.yml:4: inputs floor has no description"

fresh
write_io "$d" 'inputs:
  Floor:
    description: a floor'
finds "rule 9: an id with a capital fails" "$d" "inputs id Floor is not lower case"

fresh
write_io "$d" 'outputs:
  path:
    value: x'
finds "rule 9: an output with no description fails" "$d" "outputs path has no description"

fresh
write_io "$d" 'inputs:
  floor-version:
    description: a floor
  should_run:
    description: x
outputs:
  path:
    description: x
    value: y'
lacks "rule 9: described, lower-case ids (hyphens and underscores) pass" "$d" "has no description"

# --- rule 10: a long script has its reason -------------------------------------

# long_script <path> <lines>: a script of that many lines.
long_script() {
  { printf '#!/usr/bin/env bash\n# Does it.\n'; i=3; while [ "$i" -le "$2" ]; do echo ":"; i=$((i + 1)); done; } > "$1"
}

fresh
long_script "$d/tool/ci/big.sh" 301
printf '#!/usr/bin/env bash\n# Proves it.\necho "big_test: all cases pass"\n' > "$d/tool/ci/big_test.sh"
finds "rule 10: a script over 300 lines with no line in the list fails" "$d" "tool/ci/big.sh:1: has 301 lines, over 300, and tool/ci/long_scripts.txt has no line for it"

fresh
long_script "$d/tool/ci/big.sh" 301
printf '#!/usr/bin/env bash\n# Proves it.\necho "big_test: all cases pass"\n' > "$d/tool/ci/big_test.sh"
printf '# Long.\ntool/ci/big.sh\tone job, many modes\n' > "$d/tool/ci/long_scripts.txt"
lacks "rule 10: a script over 300 lines with a line passes" "$d" "lines, over 300"

fresh
long_script "$d/tool/ci/big.sh" 300
lacks "rule 10: a script of exactly 300 lines passes" "$d" "lines, over 300"

fresh
long_script "$d/tool/ci/big.sh" 301
printf '#!/usr/bin/env bash\n# Proves it.\necho "big_test: all cases pass"\n' > "$d/tool/ci/big_test.sh"
printf 'tool/ci/big.sh\t\n' > "$d/tool/ci/long_scripts.txt"
finds "rule 10: a line with no reason fails" "$d" "tool/ci/long_scripts.txt:1: tool/ci/big.sh has no reason"

fresh
long_script "$d/tool/ci/short.sh" 20
printf '#!/usr/bin/env bash\n# Proves it.\necho "short_test: all cases pass"\n' > "$d/tool/ci/short_test.sh"
printf 'tool/ci/short.sh\twhy\n' > "$d/tool/ci/long_scripts.txt"
finds "rule 10: a line for a script that is not over 300 lines fails" "$d" "tool/ci/short.sh is not over 300 lines; remove its line"

fresh
printf 'tool/ci/gone.sh\twhy\n' > "$d/tool/ci/long_scripts.txt"
finds "rule 10: a line for a missing file fails" "$d" "tool/ci/gone.sh does not exist"

# --- rule 11: an override is the capability's ------------------------------------

fresh
printf '#!/usr/bin/env bash\n# Does y.\n#\n# Overrides for the offline test (y_test.sh); each default is what a runner uses:\n#   OTHER_ROOT   a prefix\n#   CAP_FETCH    the download script\n#\nset -e\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Proves y.\necho "y_test: all cases pass"\n' > "$d/actions/capabilities/cap/y_test.sh"
finds "rule 11: an override that does not start with the folder's name fails, at its line" "$d" "actions/capabilities/cap/y.sh:5: override OTHER_ROOT does not start with CAP_"
lacks "rule 11: an override that starts with the folder's name passes" "$d" "CAP_FETCH does not"

fresh
printf '#!/usr/bin/env bash\n# Does y.\n#\n#   OTHER_ROOT   not under the Overrides heading\n#\nset -e\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Proves y.\necho "y_test: all cases pass"\n' > "$d/actions/capabilities/cap/y_test.sh"
lacks "rule 11: a variable outside the Overrides block is not read" "$d" "does not start with"

fresh
printf '#!/usr/bin/env bash\n# Does y.\n# Overrides for the offline test (y_test.sh):\n#   LINUX_VM_KVM   the device\nset -e\n' > "$d/actions/capabilities/linux-vm/y.sh"
printf '#!/usr/bin/env bash\n# Proves y.\necho "y_test: all cases pass"\n' > "$d/actions/capabilities/linux-vm/y_test.sh"
lacks "rule 11: a folder with a hyphen takes underscores" "$d" "does not start with"

# --- rule 12: a result goes through write_result ---------------------------------

# result_script <body line>: cap/y.sh holding the line, with its test.
result_script() {
  printf '#!/usr/bin/env bash\n# Does y.\n%s\n' "$2" > "$1/actions/capabilities/cap/y.sh"
  printf '#!/usr/bin/env bash\n# Proves y.\necho "y_test: all cases pass"\n' > "$1/actions/capabilities/cap/y_test.sh"
}

fresh
result_script "$d" 'echo "a=b" >> "$GITHUB_OUTPUT"'
finds "rule 12: GITHUB_OUTPUT in a script fails, at its line" "$d" "actions/capabilities/cap/y.sh:3: writes a result by hand"

fresh
result_script "$d" 'echo "a=b" >> "$RESULT_FILE"'
finds "rule 12: an append onto RESULT_FILE fails" "$d" "y.sh:3: writes a result by hand"

fresh
result_script "$d" 'echo "a=b" > "${RESULT_FILE}"'
finds "rule 12: a truncating write onto RESULT_FILE fails" "$d" "y.sh:3: writes a result by hand"

fresh
result_script "$d" 'write_result a b  # not GITHUB_OUTPUT by hand'
lacks "rule 12: write_result passes, a word in its trailing comment is no write" "$d" "y.sh:3: writes a result by hand"

fresh
result_script "$d" '# the action sets RESULT_FILE to GITHUB_OUTPUT'
lacks "rule 12: a comment line passes" "$d" "y.sh:3: writes a result by hand"

# --- rule 13: a doc names paths that exist -----------------------------------------

fresh
printf 'See `tool/ci/gone.sh` and `actions/capabilities/cap/x_cap.sh`.\n' > "$d/README.md"
finds "rule 13: a path that does not exist fails, at its line" "$d" "README.md:1: names tool/ci/gone.sh, which does not exist"
lacks "rule 13: a path that exists passes" "$d" "x_cap.sh, which does not"

fresh
printf 'The folder `actions/capabilities/` and the glob `tool/*.sh` and `tool/ci/<name>.sh`.\n' > "$d/CONTRIBUTING.md"
lacks "rule 13: a folder passes, a glob or a placeholder is not read" "$d" "which does not exist"

fresh
mkdir -p "$d/docs"
printf '`.github/labels.json` is each consumer'"'"'s.\n' > "$d/docs/UPDATING.md"
printf '.github/labels.json\tthe labels file of a consumer\n' > "$d/tool/ci/doc_paths_elsewhere.txt"
lacks "rule 13: a path with a line in the elsewhere file passes" "$d" "which does not exist"

# --- rule 14: a script says what it does on line 2 ------------------------------------

fresh
printf '#!/usr/bin/env bash\nset -e\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Proves y.\necho "y_test: all cases pass"\n' > "$d/actions/capabilities/cap/y_test.sh"
finds "rule 14: line 2 that is code fails" "$d" "actions/capabilities/cap/y.sh:2: line 2 is not a comment sentence"

fresh
printf '#!/usr/bin/env bash\n# y.sh: does y.\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Proves y.\necho "y_test: all cases pass"\n' > "$d/actions/capabilities/cap/y_test.sh"
finds "rule 14: line 2 that begins with the file's own name fails" "$d" "y.sh:2: line 2 begins with the file's own name"

fresh
printf '#!/usr/bin/env bash\n# y does y.\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Proves y.\necho "y_test: all cases pass"\n' > "$d/actions/capabilities/cap/y_test.sh"
finds "rule 14: line 2 that begins with the name without .sh fails" "$d" "y.sh:2: line 2 begins with the file's own name"

fresh
printf '# shellcheck shell=bash\n# shellcheck source=/dev/null\n' > "$d/tool/ci/lib.sh"
finds "rule 14: a directive on line 2 fails" "$d" "tool/ci/lib.sh:2: line 2 begins with the file's own name or a directive"

fresh
printf '# shellcheck shell=bash\n# The helpers every script shares.\n' > "$d/tool/ci/lib.sh"
lacks "rule 14: a sentence on line 2, after a directive on line 1, passes" "$d" "tool/ci/lib.sh:2"

# --- rule 19: max-parallel belongs to a one-at-a-time job ----------------

fresh
{
  printf '  j:\n'
  printf '    strategy:\n'
  printf '      max-parallel: 1\n'
  printf '      matrix:\n'
  printf '        include:\n'
  printf '          # support:begin matrix-base-one-at-a-time\n'
  printf '          # support:end matrix-base-one-at-a-time\n'
} >> "$d/.github/workflows/self-check.yml"
passes "rule 19: max-parallel: 1 on a one-at-a-time job passes" "$d"

fresh
{
  printf '  j:\n'
  printf '    strategy:\n'
  printf '      max-parallel: 1\n'
  printf '      matrix:\n'
  printf '        include:\n'
  printf '          # support:begin matrix-base\n'
  printf '          # support:end matrix-base\n'
} >> "$d/.github/workflows/self-check.yml"
fails "rule 19: max-parallel on a plain job fails" "$d" "max-parallel on a job that holds no one-at-a-time matrix block"

fresh
{
  printf '  j:\n'
  printf '    strategy:\n'
  printf '      matrix:\n'
  printf '        include:\n'
  printf '          # support:begin matrix-pair-wise-one-at-a-time\n'
  printf '          # support:end matrix-pair-wise-one-at-a-time\n'
} >> "$d/.github/workflows/self-check.yml"
fails "rule 19: a one-at-a-time block with no max-parallel fails" "$d" "a one-at-a-time block with no max-parallel: 1"

fresh
{
  printf '  j:\n'
  printf '    strategy:\n'
  printf '      max-parallel: 2\n'
  printf '      matrix:\n'
  printf '        include:\n'
  printf '          # support:begin matrix-base-one-at-a-time\n'
  printf '          # support:end matrix-base-one-at-a-time\n'
} >> "$d/.github/workflows/self-check.yml"
fails "rule 19: max-parallel: 2 on a one-at-a-time job fails at its line" "$d" "a one-at-a-time job holds max-parallel: 1, found 2"

# --- rule 20: generic code names no capability or system ------------------

# generic_word <path>: a file of the generic scope naming a capability and a
# system, with line 2 a proper sentence.
generic_word() {
  mkdir -p "$(dirname "$d/$1")"
  printf '#!/usr/bin/env bash\n# Does a thing on macos and uses xcrun.\n' > "$d/$1"
}

fresh
generic_word tool/ci/capability_lib.sh
fails "rule 20: a word in the capability library fails" "$d" "tool/ci/capability_lib.sh:2: names the word \"macos\""

fresh
mkdir -p "$d/tool/support_matrix/lib/src" "$d/tool/support_matrix/bin"
printf '/// Reads macos models.\nlibrary;\n' > "$d/tool/support_matrix/lib/src/a.dart"
printf '/// Runs an android gate.\nvoid main() {}\n' > "$d/tool/support_matrix/bin/a.dart"
lint "$d"
[ "$code" -eq 1 ] || fail "rule 20: words in lib and bin passed: $code"
case "$out" in *'tool/support_matrix/lib/src/a.dart:1: names the word "macos"'*) ;; *) fail "rule 20: the lib word missing: $out" ;; esac
case "$out" in *'tool/support_matrix/bin/a.dart:1: names the word "android"'*) ;; *) fail "rule 20: the bin word missing: $out" ;; esac
ok "rule 20: words in the tool's lib and bin fail at their lines"

fresh
generic_word tool/ci/retry_run.sh
lint "$d"
case "$out" in *'tool/ci/retry_run.sh:2: names the word'*) ;; *) fail "rule 20: the retry word missing: $out" ;; esac
ok "rule 20: a word in the retry script fails"

fresh
# The lint file itself: its own list line is exempt, a planted word is not.
mkdir -p "$d/tool/ci"
cp "$lint" "$d/tool/ci/lint_actions.sh"
printf 'tool/ci/lint_actions.sh\tone section for each rule, each independent of the others\n' > "$d/tool/ci/long_scripts.txt"
lacks "rule 20: the lint of itself, unplanted, names no word" "$d" "lint_actions.sh:1: names the word"
printf '# it runs macos jobs.\n' >> "$d/tool/ci/lint_actions.sh"
fails "rule 20: a word planted in the lint file fails, past its own list" "$d" "tool/ci/lint_actions.sh:$(wc -l < "$d/tool/ci/lint_actions.sh" | tr -d ' '): names the word \"macos\""

fresh
# The folder list is read at run time: a capability of the fixture's tree is
# known to the rule, and the same word in the capability's own folder is not a
# finding.
printf '#!/usr/bin/env bash\n# Does x. Talks about chrome and linux-vm.\necho x\n' > "$d/actions/capabilities/cap/x_cap.sh"
lacks "rule 20: words in a capability's own folder pass" "$d" "x_cap.sh:2: names the word"
printf '#!/usr/bin/env bash\n# Does a thing with cap and linux-vm.\n' > "$d/tool/ci/capability_lib.sh"
fails "rule 20: a folder word of the tree is known without being typed" "$d" "names the word \"cap\""

# --- all rules at once, and the tools ------------------------------------

fresh
write_action "$d" cap 'echo 1' 'if true; then'
printf '#!/usr/bin/env bash\n# Does y.\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Proves it.\necho "new_test: all cases pass"\n' > "$d/tool/ci/new_test.sh"
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\njava\nmake\nextra\n' > "$d/tool/row_keys.txt"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
printf '  b:\n    name: Other gate\n  c:\n    name: "capability: Round trip (ubuntu)"\n' >> "$d/.github/workflows/self-check.yml"
printf '  r:\n    strategy:\n      matrix:\n        include:\n          - { name: "x", runner: ubuntu-24.04 }\n          # support:begin matrix\n          # support:end matrix\n' >> "$d/.github/workflows/self-check.yml"
lint "$d"
[ "$code" -eq 1 ] || fail "all rules: expected exit 1, got $code"
for want in 'action.yml:9: run: block has control flow' 'cap/y.sh:1: no y_test.sh' 'new_test.sh:1: no new.sh beside it' 'key extra is in none' 'capabilities/other:1: no job' "the job name 'Other gate'" "the runner word 'ubuntu'" 'a row of this list is generated'; do
  case "$out" in *"$want"*) ;; *) fail "all rules: '$want' missing from the single run: $out" ;; esac
done
ok "every rule including 18 prints its findings in one run"

fresh
# --- rule 15: a job name has one form ------------------------------------

fresh
printf '  b:\n    name: "capability: Other, a round trip (ubuntu-x64)"\n  c:\n    name: ${{ matrix.name }}\n  d:\n    name: "static: Shell lint"\n' >> "$d/.github/workflows/self-check.yml"
passes "rule 15: names of a known kind and a generated row's own name pass" "$d"

fresh
printf 'jobs:\n  u:\n    name: "run: Pinned versions"\n' > "$d/.github/workflows/self-upgrade.yml"
passes "rule 15: the form holds in every self-*.yml" "$d"

fresh
printf 'jobs:\n  u:\n    name: Pinned versions\n' > "$d/.github/workflows/self-upgrade.yml"
fails "rule 15: a name with no kind fails in a self- file other than self-check.yml" "$d" ".github/workflows/self-upgrade.yml:3: the job name 'Pinned versions' is not <kind>: <what>"

fresh
printf '  b:\n    name: other, a round trip (ubuntu-24.04)\n' >> "$d/.github/workflows/self-check.yml"
fails "rule 15: a name with no kind fails" "$d" "the job name 'other, a round trip (ubuntu-24.04)' is not <kind>: <what>"

fresh
printf '  b:\n    name: "thing: Other"\n' >> "$d/.github/workflows/self-check.yml"
fails "rule 15: a kind that is not in the list fails" "$d" "the job name 'thing: Other' is not <kind>: <what>"

# --- rule 16: no typed row in a generated matrix --------------------------

fresh
{
  printf 'jobs:\n'
  printf '  r:\n'
  printf '    strategy:\n'
  printf '      matrix:\n'
  printf '        include:\n'
  printf '          - { name: "capability: Typed (ubuntu-x64)", runner: ubuntu-24.04 }\n'
  printf '          # support:begin matrix\n'
  printf '          - { name: "capability: Generated (macos-arm64)", runner: macos-15 }\n'
  printf '          # support:end matrix\n'
} > "$d/.github/workflows/self-upgrade.yml"
fails "rule 16: a name typed outside the markers fails at its line" "$d" ".github/workflows/self-upgrade.yml:6: a row of this list is generated; add it to tool/support.yaml"
lacks "rule 16: the row inside the markers prints no finding" "$d" "Generated"

fresh
{
  printf 'jobs:\n'
  printf '  r:\n'
  printf '    strategy:\n'
  printf '      matrix:\n'
  printf '        include:\n'
  printf '          # support:begin matrix\n'
  printf '          - { name: "capability: Generated (macos-arm64)", runner: macos-15 }\n'
  printf '          # support:end matrix\n'
} > "$d/.github/workflows/self-upgrade.yml"
passes "rule 16: rows only inside the markers pass" "$d"

fresh
printf 'jobs:\n  r:\n    strategy:\n      matrix:\n        include:\n          - { name: "capability: Plain (ubuntu-x64)", runner: ubuntu-24.04 }\n' > "$d/.github/workflows/consumer-facing.yml"
passes "rule 16: a workflow with no generated matrix takes no typed-row finding" "$d"

# --- rule 17: the runner word is a runner label ---------------------------

fresh
printf '  b:\n    name: "capability: Round trip (ubuntu-x64)"\n  c:\n    name: "action: One filter (macos-arm64)"\n' >> "$d/.github/workflows/self-check.yml"
passes "rule 17: a runner label as the word passes" "$d"

fresh
printf '  b:\n    name: "capability: Round trip (ubuntu)"\n' >> "$d/.github/workflows/self-check.yml"
fails "rule 17: a bare runner word that is not a label fails at the name" "$d" "the runner word 'ubuntu' of the job name is not a runner label"

fresh
{
  printf '  b:\n'
  printf '    name: "capability: A round trip (${{ matrix.label }})"\n'
  printf '    strategy:\n      matrix:\n        include:\n'
  printf '          - { os: ubuntu-24.04, label: ubuntu-x64 }\n'
  printf '          - { os: macos-15, label: macos-arm64 }\n'
} >> "$d/.github/workflows/self-check.yml"
passes "rule 17: a matrix word whose every value is a label passes" "$d"

fresh
{
  printf '  b:\n'
  printf '    name: "capability: A round trip (${{ matrix.label }})"\n'
  printf '    strategy:\n      matrix:\n        include:\n'
  printf '          - { os: macos-15, label: macos }\n'
} >> "$d/.github/workflows/self-check.yml"
fails "rule 17: a matrix value that is not a label fails at its row" "$d" "the row's label value 'macos' is not a runner label"

fresh
printf '  b:\n    name: "capability: A round trip (${{ matrix.label }})"\n' >> "$d/.github/workflows/self-check.yml"
fails "rule 17: a matrix word with no rows fails" "$d" "the name ends in a matrix value but the job's include list has no row"

# --- rule 18: a job that is given a machine has work -------------------

fresh
{
  printf '  g:\n'
  printf '    steps:\n'
  printf '      - uses: actions/checkout@0000000000000000000000000000000000000000\n'
  printf '      - id: gate\n'
  printf '        run: echo decide\n'
  printf '      - if: steps.gate.outputs.match == %s\n' "'true'"
  printf '        run: make a\n'
  printf '      - if: steps.gate.outputs.match == %s\n' "'true'"
  printf '        run: make b\n'
} >> "$d/.github/workflows/self-check.yml"
fails "rule 18: every step after the first two gated on the second step fails" "$d" "g: every step after the first two is gated on steps.gate.outputs — a job decides whether it runs before it is given a machine: gate it with a job-level if or give it a matrix from a job's output"

fresh
{
  printf '  g:\n'
  printf '    steps:\n'
  printf '      - id: first\n'
  printf '        uses: actions/checkout@0000000000000000000000000000000000000000\n'
  printf '      - run: echo x\n'
  printf '      - if: steps.first.outputs.ready == %s\n' "'true'"
  printf '        run: make a\n'
} >> "$d/.github/workflows/self-check.yml"
fails "rule 18: the first step's id gates too" "$d" "g: every step after the first two is gated on steps.first.outputs"

fresh
{
  printf '  g:\n'
  printf '    steps:\n'
  printf '      - id: row\n'
  printf '        run: echo resolve\n'
  printf '      - uses: actions/checkout@0000000000000000000000000000000000000000\n'
  printf '      - if: steps.row.outputs.java == %s\n' "'true'"
  printf '        run: make a\n'
  printf '      - if: steps.row.outputs.chrome == %s\n' "'true'"
  printf '        run: make b\n'
} >> "$d/.github/workflows/self-check.yml"
passes "rule 18: the row resolver's switch keys are work, not a gate" "$d"

fresh
{
  printf '  g:\n'
  printf '    steps:\n'
  printf '      - uses: actions/checkout@0000000000000000000000000000000000000000\n'
  printf '      - run: echo work\n'
  printf '      - id: moved\n'
  printf '        run: echo move\n'
  printf '      - if: steps.moved.outputs.changed == %s\n' "'true'"
  printf '        run: make a\n'
  printf '      - if: steps.moved.outputs.changed == %s\n' "'true'"
  printf '        run: make b\n'
} >> "$d/.github/workflows/self-check.yml"
passes "rule 18: the result of work the job did, from a step past the first two, is no gate" "$d"

fresh
{
  printf '  g:\n'
  printf '    steps:\n'
  printf '      - uses: actions/checkout@0000000000000000000000000000000000000000\n'
  printf '      - id: gate\n'
  printf '        run: echo decide\n'
  printf '      - if: steps.gate.outputs.match == %s\n' "'true'"
  printf '        run: make a\n'
  printf '      - run: make report\n'
} >> "$d/.github/workflows/self-check.yml"
passes "rule 18: one ungated step among the rest is work" "$d"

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
echo "lint_actions_test: all cases pass"
