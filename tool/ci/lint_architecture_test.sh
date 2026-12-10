#!/usr/bin/env bash
# Proves lint_architecture.sh offline. Each rule gets a small repository built
# in a temporary folder: one that passes, and one per way the rule can be
# broken, each of which must exit 1 and print the finding. Covers:
#   rule 1  nine command lines fail, eight (with blank and comment lines) pass;
#           each control word, a function and a GitHub expression fail; a
#           uses: step passes; the finding names the line of the run: key
#   rule 2  a script with no test fails; a Tests: header covers a script; a
#           header that names another script does not
#   rule 3  a test missing from the Makefile fails; a name in the Makefile
#           with no file fails; a missing target fails; a test on a line with
#           other commands passes
#   rule 4  a read key in no list fails, in two lists fails, a row field of
#           the first part needs no list
#   rule 5  a capability with no job and no line fails; a job by either path,
#           or a row key, or a line with a reason passes; a comment proves
#           nothing; an empty reason and a line for a proven capability fail
#   rule 6  a folder directly under actions/ or actions/capabilities/ without an
#           action.yml fails; a fixtures folder below an action passes
#   rule 7  a capability step whose if reads another key first fails; a key with
#           the default false that is no folder name fails
#   all     every finding of every rule is printed in one run; without yq the
#           lint refuses to run with exit 2
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
lint="$here/lint_architecture.sh"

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
  local dir="$1" cap
  mkdir -p "$dir"
  git -C "$dir" init -q
  for cap in cap linux-vm other; do
    write_action "$dir" "$cap" 'bash "$GITHUB_ACTION_PATH/x.sh"'
    printf '#!/usr/bin/env bash\necho x\n' > "$dir/actions/capabilities/$cap/x.sh"
    printf '#!/usr/bin/env bash\necho ok\n' > "$dir/actions/capabilities/$cap/x_test.sh"
  done
  printf '#!/usr/bin/env bash\nfor key in java; do\n  :\ndone\nfor key in make; do\n  :\ndone\n' > "$dir/actions/capabilities/linux-vm/check_row_for_vm.sh"
  printf '#!/usr/bin/env bash\necho ok\n' > "$dir/actions/capabilities/linux-vm/check_row_for_vm_test.sh"
  mkdir -p "$dir/tool/ci" "$dir/.github/workflows"
  printf '# Keys.\n\n# Row fields: no capability reads them.\nname\n\n# Read keys: each is an input.\njava\nmake\n' > "$dir/tool/row_keys.txt"
  {
    printf 'test-tools:\n'
    printf '\tbash actions/capabilities/cap/x_test.sh\n'
    printf '\tbash actions/capabilities/linux-vm/x_test.sh\n'
    printf '\tbash actions/capabilities/linux-vm/check_row_for_vm_test.sh\n'
    printf '\tbash actions/capabilities/other/x_test.sh\n'
    printf '\t@if true; then bash tool/ci/lint_architecture_test.sh; fi\n'
    printf '\nother:\n\ttrue\n'
  } > "$dir/Makefile"
  printf '#!/usr/bin/env bash\necho ok\n' > "$dir/tool/ci/lint_architecture_test.sh"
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
  case "$out" in *"Architecture lint passed."*) ;; *) fail "$1: no pass line: $out" ;; esac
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

# --- rule 2: every script has a test -------------------------------------

fresh
printf '#!/usr/bin/env bash\n' > "$d/actions/capabilities/cap/y.sh"
fails "rule 2: a script with no test fails" "$d" "actions/capabilities/cap/y.sh:1: no y_test.sh beside it"

fresh
printf '#!/usr/bin/env bash\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Tests: y.sh\necho ok\n' > "$d/actions/capabilities/cap/x_test.sh"
passes "rule 2: a Tests: header covers the script" "$d"

fresh
printf '#!/usr/bin/env bash\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Tests: z.sh\necho ok\n' > "$d/actions/capabilities/cap/x_test.sh"
fails "rule 2: a Tests: header that names another script covers nothing" "$d" "cap/y.sh:1: no y_test.sh beside it"

fresh
printf '#!/usr/bin/env bash\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Tests: y.sh\necho ok\n' > "$d/actions/capabilities/other/x_test.sh"
fails "rule 2: a Tests: header in another folder covers nothing" "$d" "cap/y.sh:1: no y_test.sh beside it"

# --- rule 3: every test runs ---------------------------------------------

fresh
printf '#!/usr/bin/env bash\n' > "$d/tool/ci/new_test.sh"
fails "rule 3: a test the Makefile does not run fails" "$d" "tool/ci/new_test.sh:1: not run by the test-tools target"

fresh
printf 'test-tools:\n\tbash actions/capabilities/cap/x_test.sh\n\tbash tool/ci/gone_test.sh\n' > "$d/Makefile"
fails "rule 3: a name in the Makefile with no file fails" "$d" "Makefile:3: test-tools names tool/ci/gone_test.sh, which does not exist"

fresh
printf 'check:\n\ttrue\n' > "$d/Makefile"
fails "rule 3: a Makefile with no test-tools target fails" "$d" "Makefile:1: no test-tools target"

fresh
rm "$d/Makefile"
fails "rule 3: no Makefile fails" "$d" "Makefile:1: no Makefile"

fresh
printf 'other:\n\tbash tool/ci/new_test.sh\ntest-tools:\n\tbash actions/capabilities/cap/x_test.sh\n' > "$d/Makefile"
printf '#!/usr/bin/env bash\n' > "$d/tool/ci/new_test.sh"
fails "rule 3: a test named under another target is not run by test-tools" "$d" "tool/ci/new_test.sh:1: not run by the test-tools target"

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
printf '#!/usr/bin/env bash\n' > "$d/actions/stray/x.sh"
printf '#!/usr/bin/env bash\n' > "$d/actions/stray/x_test.sh"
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

# --- all rules at once, and the tools ------------------------------------

fresh
write_action "$d" cap 'echo 1' 'if true; then'
printf '#!/usr/bin/env bash\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n' > "$d/tool/ci/new_test.sh"
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\njava\nmake\nextra\n' > "$d/tool/row_keys.txt"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
lint "$d"
[ "$code" -eq 1 ] || fail "all rules: expected exit 1, got $code"
for want in 'action.yml:9: run: block has control flow' 'cap/y.sh:1: no y_test.sh' 'new_test.sh:1: not run by' 'key extra is in none' 'capabilities/other:1: no job'; do
  case "$out" in *"$want"*) ;; *) fail "all rules: '$want' missing from the single run: $out" ;; esac
done
ok "all seven rules print their findings in one run"

fresh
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
echo "lint_architecture_test: all cases pass"
