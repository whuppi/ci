#!/usr/bin/env bash
# Proves lint_actions.sh offline. Each rule gets a small repository built
# in a temporary folder: one that passes, and one per way the rule can be
# broken, each of which must exit 1 and print the finding. Covers:
#   every script has a test   a script with no test fails; a Tests: header covers
#           a script; a header that names another script does not
#   every test is beside its script   a test with no script beside it and no
#           Tests line fails; a Tests line that names a missing file fails; a
#           Tests line to a file passes; a test with no closing line, or with
#           another name's, fails
#   every row key is decided   a read key in no list fails, in two lists fails,
#           a row field of the first part needs no list
#   every capability is proven   a capability with no job and no line fails; a
#           job by either path, or a row key, or a line with a reason passes; a
#           comment proves nothing; an empty reason and a line for a proven
#           capability fail
#   every action folder has an action.yml   a folder directly under actions/ or
#           actions/capabilities/ without an action.yml fails; a fixtures folder
#           below an action passes
#   a switch key is its capability's folder name   a capability step whose if
#           reads another key first fails; a key with the default false that is
#           no folder name fails
#   no two scripts share a name   two scripts of one name fail; a test of the
#           same name is no script
#   every input and output is described   an input or an output with no
#           description fails; an id with a capital fails; described, lower-case
#           ids pass
#   a long script has its reason   a script over 300 lines with no line in the
#           list fails, with a line passes; a line with no reason, for a short
#           script or for a missing file fails
#   a limit is declared in its block   a read with no block, a default with a
#           number outside the block, a block with no reason, a name without the
#           folder's prefix, a name declared twice, a name no script reads, and
#           bounded or wait_until with a literal or a lower-case first argument
#           fail; a block in the script or in <folder>_limits.sh beside it passes; a
#           block in a sibling script is not read by this one
#   a command is ended by bounded   alarm and a bare timeout command, sudo
#           included, fail; a comment that names them passes
#   every declared limit is set by a test   a declared _LIMIT name that no
#           *_test.sh beside it sets fails
#   a result goes through write_result   GITHUB_OUTPUT, `>` and `>>` onto
#           RESULT_FILE in a script fail; write_result and a comment pass
#   a doc names paths that exist   a path in backticks that does not exist fails;
#           a file, a folder and a glob pass
#   a script says what it does on line 2   line 2 that is code, a directive or
#           the file's own name fails; a sentence passes
#   generic code names no capability or system   a machine or capability word in
#           a file of the generic scope fails at its line; words in a capability's
#           own folder pass, and folder names read from the tree at run time are
#           known without being typed
#   host verification is never off   StrictHostKeyChecking set to no, off or
#           accept-new, and UserKnownHostsFile set to /dev/null, in a script or
#           a doc, fail at their line, in any case and with spaces; a verified
#           connection, a real known_hosts file, a word that starts with no, and
#           a test that names them pass
#   a post-bearing action's input names no composite input   a with: value that
#           reads inputs. on an action of the data line's post-actions fails at
#           its line; env. from GITHUB_ENV passes; a restore-only action and an
#           unlisted action pass; the list is read from the data file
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
    printf 'post-actions\tactions/cache\n'
    # The commands that reach a phone, as this repository names them.
    grep '^phone-command' "$here/lint_data.txt"
  } > "$dir/tool/ci/lint_data.txt"
  printf '# Keys.\n\n# Row fields: no capability reads them.\nname\n\n# Read keys: each is an input.\njava\nmake\n' > "$dir/tool/row_keys.txt"
  {
    printf 'jobs:\n  a:\n    steps:\n'
    printf '      - uses: ./actions/capabilities/cap\n'
    printf '      - uses: ./ci/actions/capabilities/linux-vm\n'
  } > "$dir/.github/workflows/checks.yml"
  printf '# Excused.\nother\tneeds a device no hosted runner has\n' > "$dir/tool/ci/unproven_capabilities.txt"
  # The model names the capabilities a check runs: cap by its key, linux-vm by a world's value.
  {
    printf 'checks:\n  check-cap:\n    keys: { cap: true }\n'
    printf 'worlds:\n  w:\n    factors:\n      where:\n        values:\n          host: { keys: { linux-vm: ubuntu } }\n'
  } > "$dir/tool/support.yaml"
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

# --- script test: every script has a test -------------------------------------

fresh
printf '#!/usr/bin/env bash\n# Does y.\n' > "$d/actions/capabilities/cap/y.sh"
fails "script test: a script with no test fails" "$d" "actions/capabilities/cap/y.sh:1: no y_test.sh beside it"

fresh
printf '#!/usr/bin/env bash\n# Does y.\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Tests: y.sh\necho "x_cap_test: all cases pass"\n' > "$d/actions/capabilities/cap/x_cap_test.sh"
passes "script test: a Tests: header covers the script" "$d"

fresh
printf '#!/usr/bin/env bash\n# Does y.\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Tests: z.sh\necho "x_cap_test: all cases pass"\n' > "$d/actions/capabilities/cap/x_cap_test.sh"
fails "script test: a Tests: header that names another script covers nothing" "$d" "cap/y.sh:1: no y_test.sh beside it"

fresh
printf '#!/usr/bin/env bash\n# Does y.\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Tests: y.sh\necho "x_other_test: all cases pass"\n' > "$d/actions/capabilities/other/x_other_test.sh"
fails "script test: a Tests: header in another folder covers nothing" "$d" "cap/y.sh:1: no y_test.sh beside it"

# --- test beside: every test is beside its script and closes -------------------

fresh
printf '#!/usr/bin/env bash\n# Proves it.\necho "lonely_test: all cases pass"\n' > "$d/tool/ci/lonely_test.sh"
finds "test beside: a test with no script beside it and no Tests line fails" "$d" "tool/ci/lonely_test.sh:1: no lonely.sh beside it"

fresh
printf '#!/usr/bin/env bash\n# Tests: tool/ci/gone.sh\necho "lonely_test: all cases pass"\n' > "$d/tool/ci/lonely_test.sh"
finds "test beside: a Tests line that names a missing file fails" "$d" "tool/ci/lonely_test.sh:2: its Tests line names tool/ci/gone.sh, which does not exist"

fresh
printf '#!/usr/bin/env bash\n# Tests: actions/capabilities/cap/x_cap.sh\necho "lonely_test: all cases pass"\n' > "$d/tool/ci/lonely_test.sh"
lacks "test beside: a Tests line that names a file passes" "$d" "lonely_test.sh"

fresh
printf '#!/usr/bin/env bash\n# Proves x.\necho ok\n' > "$d/actions/capabilities/cap/x_cap_test.sh"
finds "test beside: a test with no closing line fails" "$d" 'x_cap_test.sh:1: does not end with: echo "x_cap_test: all cases pass"'

fresh
printf '#!/usr/bin/env bash\n# Proves x.\necho "another_test: all cases pass"\n' > "$d/actions/capabilities/cap/x_cap_test.sh"
finds "test beside: a closing line with another name fails" "$d" 'x_cap_test.sh:1: does not end with'

# --- row key: every row key is decided ------------------------------------

fresh
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\njava\nmake\nextra\n' > "$d/tool/row_keys.txt"
fails "row key: a read key in no list fails, at its line" "$d" "tool/row_keys.txt:9: key extra is in none of the lists"

fresh
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\n+java\nmake\n' > "$d/tool/row_keys.txt"
passes "row key: the + mark of a key is not part of its name" "$d"

fresh
printf '#!/usr/bin/env bash\nfor key in java make; do\n  :\ndone\nfor key in make; do\n  :\ndone\n' > "$d/actions/capabilities/linux-vm/check_row_for_vm.sh"
fails "row key: a key in two lists fails" "$d" "key make is in 2 lists"

fresh
printf '# Keys.\n\n# Row fields.\nname\nrunner\n\n# Read keys.\njava\nmake\n' > "$d/tool/row_keys.txt"
passes "row key: a row field of the first part needs no list" "$d"

fresh
printf '#!/usr/bin/env bash\nfor key in java; do\n  :\ndone\n' > "$d/actions/capabilities/linux-vm/check_row_for_vm.sh"
fails "row key: a script with one list leaves the other keys undecided" "$d" "key make is in none of the lists"

fresh
rm "$d/actions/capabilities/linux-vm/check_row_for_vm.sh"
fails "row key: a missing check_row_for_vm.sh fails" "$d" "actions/capabilities/linux-vm/check_row_for_vm.sh:1: missing"

# --- capability verdict: every capability is proven or excused -----------------------

fresh
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "capability verdict: a capability no check names and no line excuses fails" "$d" "actions/capabilities/other:1: no check of tool/support.yaml names it"

fresh
printf '      - uses: ./actions/capabilities/other\n' >> "$d/.github/workflows/checks.yml"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "capability verdict: a workflow job that calls a capability proves nothing" "$d" "actions/capabilities/other:1: no check"

fresh
printf 'checks:\n  check-cap:\n    keys: { cap: true, linux-vm: true }\n  check-other:\n    keys: { other: true }\n' > "$d/tool/support.yaml"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
passes "capability verdict: a check that names a capability proves it" "$d"

fresh
printf 'checks:\n  check-cap:\n    keys: { cap: true, linux-vm: true }\n  check-other:\n    keys: { other-floor: "92" }\n' > "$d/tool/support.yaml"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
passes "capability verdict: a check's key that starts with the capability's name and a dash proves it" "$d"

fresh
printf 'checks:\n  check-cap:\n    keys: { cap: true, linux-vm: true }\n  check-other:\n    keys: { otherwise: true }\n' > "$d/tool/support.yaml"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "capability verdict: a key that only starts with the capability's name proves nothing" "$d" "actions/capabilities/other:1: no check"

fresh
printf 'other\t\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "capability verdict: a line with an empty reason fails" "$d" "tool/ci/unproven_capabilities.txt:1: other has no reason"

fresh
printf 'other\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "capability verdict: a line with no tab fails" "$d" "tool/ci/unproven_capabilities.txt:1: other has no reason"

fresh
printf 'cap\tbecause\nother\tbecause\n' > "$d/tool/ci/unproven_capabilities.txt"
fails "capability verdict: a line for a proven capability fails" "$d" "tool/ci/unproven_capabilities.txt:1: cap is proven by a check"

fresh
rm "$d/tool/ci/unproven_capabilities.txt"
fails "capability verdict: no excuses file leaves an unproven capability a finding" "$d" "actions/capabilities/other:1: no check"

# --- action folder: every action folder has an action.yml ----------------------

fresh
mkdir -p "$d/actions/stray"
printf '#!/usr/bin/env bash\n# Does x.\n' > "$d/actions/stray/stray.sh"
printf '#!/usr/bin/env bash\n# Proves x.\n' > "$d/actions/stray/stray_test.sh"
fails "action folder: a folder under actions/ with no action.yml fails" "$d" "actions/stray:1: no action.yml"

fresh
mkdir -p "$d/actions/capabilities/stray"
printf 'x\n' > "$d/actions/capabilities/stray/notes.txt"
fails "action folder: a folder under actions/capabilities/ with no action.yml fails" "$d" "actions/capabilities/stray:1: no action.yml"

fresh
mkdir -p "$d/actions/row/fixtures/pkg" "$d/actions/capabilities/cap/fixtures/pkg"
printf 'name: row\ndescription: a fixture\nruns:\n  using: composite\n  steps: []\n' > "$d/actions/row/action.yml"
printf 'x\n' > "$d/actions/row/fixtures/pkg/Makefile"
printf 'x\n' > "$d/actions/capabilities/cap/fixtures/pkg/Makefile"
passes "action folder: a folder below an action is not an action folder; actions/capabilities itself needs none" "$d"

# --- switch key: a switch key is its capability's folder name -----------------

# write_setup <dir> <uses folder> <if expression>: an actions/row-setup/action.yml
# with one step that uses the capability folder under that if.
write_setup() {
  mkdir -p "$1/actions/row-setup"
  {
    echo "name: setup"
    echo "description: a fixture"
    echo "runs:"
    echo "  using: composite"
    echo "  steps:"
    echo "    - uses: whuppi/ci/actions/capabilities/$2@main"
    echo "      if: $3"
  } > "$1/actions/row-setup/action.yml"
}

fresh
write_setup "$d" cap "steps.row.outputs.other == 'true'"
finds "switch key: a step whose if reads another key first fails" "$d" "actions/row-setup/action.yml:7: the if of a step that uses capabilities/cap reads steps.row.outputs.other first"

fresh
write_setup "$d" cap "steps.row.outputs.cap == 'true' && steps.row.outputs.other == ''"
lacks "switch key: the folder's own key first passes, other keys after it" "$d" "reads steps.row.outputs"

fresh
write_setup "$d" cap "always()"
lacks "switch key: an if with no row key is not checked" "$d" "reads steps.row.outputs"

fresh
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\njava\nmake\nemu\tfalse\n' > "$d/tool/row_keys.txt"
finds "switch key: a key with the default false that is no folder fails, at its line" "$d" "tool/row_keys.txt:9: key emu has the default false"

fresh
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\njava\nmake\n+emu\tfalse\n' > "$d/tool/row_keys.txt"
finds "switch key: a marked key with the default false is checked under its own name" "$d" "tool/row_keys.txt:9: key emu has the default false"

fresh
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\ncap\tfalse\ncap-extra\tfalse\nmake\n' > "$d/tool/row_keys.txt"
lacks "switch key: a false key that is a folder, or starts with a folder and a hyphen, passes" "$d" "has the default false"

fresh
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\ncap\ttrue\nsome\tx\nmake\n' > "$d/tool/row_keys.txt"
lacks "switch key: a key whose default is not false is not checked" "$d" "has the default false"

# --- script name: no two scripts share a name ----------------------------------

fresh
printf '#!/usr/bin/env bash\n# Does it.\n' > "$d/actions/capabilities/cap/dup.sh"
printf '#!/usr/bin/env bash\n# Proves it.\necho "dup_test: all cases pass"\n' > "$d/actions/capabilities/cap/dup_test.sh"
printf '#!/usr/bin/env bash\n# Does it.\n' > "$d/tool/ci/dup.sh"
printf '#!/usr/bin/env bash\n# Proves it.\necho "dup_test: all cases pass"\n' > "$d/tool/ci/dup_test.sh"
finds "script name: two scripts of one name fail, the second names the first" "$d" "tool/ci/dup.sh:1: the name is also the name of actions/capabilities/cap/dup.sh"
lacks "script name: two tests of one name are no scripts of one name" "$d" "dup_test.sh:1: the name is also"

# --- io description: every input and output is described -----------------------------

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
finds "io description: an input with no description fails, at its line" "$d" "actions/capabilities/cap/action.yml:4: inputs floor has no description"

fresh
write_io "$d" 'inputs:
  Floor:
    description: a floor'
finds "io description: an id with a capital fails" "$d" "inputs id Floor is not lower case"

fresh
write_io "$d" 'outputs:
  path:
    value: x'
finds "io description: an output with no description fails" "$d" "outputs path has no description"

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
lacks "io description: described, lower-case ids (hyphens and underscores) pass" "$d" "has no description"

# --- long script: a long script has its reason -------------------------------------

# long_script <path> <lines>: a script of that many lines.
long_script() {
  { printf '#!/usr/bin/env bash\n# Does it.\n'; i=3; while [ "$i" -le "$2" ]; do echo ":"; i=$((i + 1)); done; } > "$1"
}

fresh
long_script "$d/tool/ci/big.sh" 301
printf '#!/usr/bin/env bash\n# Proves it.\necho "big_test: all cases pass"\n' > "$d/tool/ci/big_test.sh"
finds "long script: a script over 300 lines with no line in the list fails" "$d" "tool/ci/big.sh:1: has 301 lines, over 300, and tool/ci/long_scripts.txt has no line for it"

fresh
long_script "$d/tool/ci/big.sh" 301
printf '#!/usr/bin/env bash\n# Proves it.\necho "big_test: all cases pass"\n' > "$d/tool/ci/big_test.sh"
printf '# Long.\ntool/ci/big.sh\tone job, many modes\n' > "$d/tool/ci/long_scripts.txt"
lacks "long script: a script over 300 lines with a line passes" "$d" "lines, over 300"

fresh
long_script "$d/tool/ci/big.sh" 300
lacks "long script: a script of exactly 300 lines passes" "$d" "lines, over 300"

fresh
long_script "$d/tool/ci/big.sh" 301
printf '#!/usr/bin/env bash\n# Proves it.\necho "big_test: all cases pass"\n' > "$d/tool/ci/big_test.sh"
printf 'tool/ci/big.sh\t\n' > "$d/tool/ci/long_scripts.txt"
finds "long script: a line with no reason fails" "$d" "tool/ci/long_scripts.txt:1: tool/ci/big.sh has no reason"

fresh
long_script "$d/tool/ci/short.sh" 20
printf '#!/usr/bin/env bash\n# Proves it.\necho "short_test: all cases pass"\n' > "$d/tool/ci/short_test.sh"
printf 'tool/ci/short.sh\twhy\n' > "$d/tool/ci/long_scripts.txt"
finds "long script: a line for a script that is not over 300 lines fails" "$d" "tool/ci/short.sh is not over 300 lines; remove its line"

fresh
printf 'tool/ci/gone.sh\twhy\n' > "$d/tool/ci/long_scripts.txt"
finds "long script: a line for a missing file fails" "$d" "tool/ci/gone.sh does not exist"

# --- limits: a limit is declared in its block, once, read, and set by a test -----

# limit_script <dir> <path> <body line>...: the script at <path> under <dir>
# with a header and the body lines, and its own test, which sets CAP_FETCH_LIMIT.
limit_script() {
  local d="$1" f="$2" line
  shift 2
  mkdir -p "$d/$(dirname "$f")"
  {
    printf '#!/usr/bin/env bash\n# Does y.\n'
    for line in "$@"; do printf '%s\n' "$line"; done
  } > "$d/$f"
  printf '#!/usr/bin/env bash\n# Proves y.\nCAP_FETCH_LIMIT=0.3\necho "%s_test: all cases pass"\n' "$(basename "$f" .sh)" > "$d/$(dirname "$f")/$(basename "$f" .sh)_test.sh"
}

BLOCK=': "${CAP_FETCH_LIMIT:=30}"   # the fetch waits this long'

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'bounded "$CAP_FETCH_LIMIT" echo y'
passes "limit: a block line in the script, read by it, passes" "$d"

fresh
limit_script "$d" actions/capabilities/cap/cap_limits.sh "$BLOCK"
limit_script "$d" actions/capabilities/cap/y.sh 'bounded "$CAP_FETCH_LIMIT" echo y'
passes "limit: a block in cap_limits.sh beside the script that reads it passes" "$d"

fresh
limit_script "$d" actions/capabilities/cap/y.sh 'CAP_FETCH_LIMIT="${CAP_FETCH_LIMIT:-30}"'
finds "limit: a numeric default outside the block fails, at its line" "$d" "actions/capabilities/cap/y.sh:3: CAP_FETCH_LIMIT has a default outside the block form"

fresh
limit_script "$d" actions/capabilities/cap/y.sh ': "${CAP_FETCH_LIMIT:=30}"' 'bounded "$CAP_FETCH_LIMIT" echo y'
finds "limit: a block line with no reason fails" "$d" "actions/capabilities/cap/y.sh:3: CAP_FETCH_LIMIT has a default outside the block form"

fresh
limit_script "$d" actions/capabilities/cap/y.sh 'bounded "$CAP_FETCH_LIMIT" echo y'
finds "limit: a read with no block fails, at its line" "$d" "actions/capabilities/cap/y.sh:3: reads CAP_FETCH_LIMIT, which no block in this file or in cap_limits.sh beside it declares"

fresh
limit_script "$d" actions/capabilities/cap/y.sh 'f() {' '  local _cap_limit="$1"' '  bounded "$_cap_limit" echo y' '}'
passes "limit: a local limit assigned only from a positional parameter passes" "$d"

fresh
limit_script "$d" actions/capabilities/cap/y.sh 'f() {' '  local limit="$1"' '  bounded "$limit" echo y' '}'
passes "limit: a local named limit, assigned from a positional parameter, passes" "$d"

fresh
limit_script "$d" actions/capabilities/cap/y.sh 'f() {' '  local _cap_limit="$1"' '  _cap_limit="$CAP_OTHER"' '  bounded "$_cap_limit" echo y' '}'
finds "limit: a local limit also assigned from the environment fails, at the bounded line" "$d" "actions/capabilities/cap/y.sh:6: bounded's first argument is not a limit variable"

fresh
limit_script "$d" actions/capabilities/cap/y.sh 'f() {' '  bounded "$_cap_limit" echo y' '}'
finds "limit: a local limit that is never assigned fails" "$d" "actions/capabilities/cap/y.sh:4: bounded's first argument is not a limit variable"

fresh
limit_script "$d" actions/capabilities/cap/z.sh "$BLOCK"
limit_script "$d" actions/capabilities/cap/y.sh 'bounded "$CAP_FETCH_LIMIT" echo y'
finds "limit: a block in a sibling script is not read by another script of the folder" "$d" "actions/capabilities/cap/y.sh:3: reads CAP_FETCH_LIMIT, which no block in this file"

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'bounded "$CAP_FETCH_LIMIT" echo y'
limit_script "$d" actions/capabilities/cap/cap_limits.sh "$BLOCK"
finds "limit: a name declared in two files fails at the script's declaration" "$d" "actions/capabilities/cap/y.sh:3: CAP_FETCH_LIMIT is declared 2 times; declare it once, in one file"
finds "limit: a name declared in two files fails at cap_limits.sh's declaration" "$d" "actions/capabilities/cap/cap_limits.sh:3: CAP_FETCH_LIMIT is declared 2 times"

fresh
limit_script "$d" actions/capabilities/cap/y.sh ': "${OTHER_FETCH_LIMIT:=30}"   # the fetch waits this long' 'bounded "$OTHER_FETCH_LIMIT" echo y'
finds "limit: a name without the folder's prefix fails, at its line" "$d" "actions/capabilities/cap/y.sh:3: OTHER_FETCH_LIMIT does not start with CAP_, the folder's name in upper case"

fresh
limit_script "$d" actions/capabilities/linux-vm/y.sh ': "${LINUX_VM_SSH_LIMIT:=30}"   # the ssh wait' 'bounded "$LINUX_VM_SSH_LIMIT" echo y'
printf '#!/usr/bin/env bash\n# Proves y.\nLINUX_VM_SSH_LIMIT=0.3\necho "y_test: all cases pass"\n' > "$d/actions/capabilities/linux-vm/y_test.sh"
lacks "limit: a folder with a hyphen takes underscores in its prefix" "$d" "does not start with"

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'x="$(bounded "$CAP_FETCH_LIMIT" echo y)"'
finds "limit: a captured bounded call fails, at its line" "$d" "a captured bounded call waits for every process"

# --- phone call: a call to a phone ends with its limit, captured or not ---------

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'x="$(CAP_SUBJECT=cap bounded "$CAP_FETCH_LIMIT" echo y)"'
finds "phone call: a captured bounded call with a variable in front fails, at its line" "$d" "actions/capabilities/cap/y.sh:4: a captured bounded call waits for every process"

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'ask_() { bounded "$CAP_FETCH_LIMIT" adb -s one "$@"; }' 'x="$(ask_ shell getprop | tr -d x)"'
finds "phone call: a captured call of a function that calls bounded fails, at its line" "$d" "actions/capabilities/cap/y.sh:5: a captured call of ask_, which calls bounded, waits for every process"

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'ask_() {' '  bounded "$CAP_FETCH_LIMIT" adb "$@"' '}' 'echo y'
limit_script "$d" actions/capabilities/cap/z.sh 'x="$(ask_ get-state)"'
finds "phone call: the function is known in the other scripts of its folder" "$d" "actions/capabilities/cap/z.sh:3: a captured call of ask_, which calls bounded, waits for every process"

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'save() {' '  bounded "$CAP_FETCH_LIMIT" echo y > "$1"' '  echo saved' '}' 'x="$(save file)"'
passes "phone call: a captured function whose bounded call writes to a file passes" "$d"

fresh
limit_script "$d" actions/capabilities/cap/y.sh 'x="$("$xcrun" simctl list devices -j)"'
finds "phone call: a captured simctl call with no limit fails, at its line" "$d" "actions/capabilities/cap/y.sh:3: a call to a phone has no limit"

fresh
limit_script "$d" actions/capabilities/cap/y.sh 'x="$("$adb" -s one shell getprop | tr -d x)"' 'y="$($ADB shell id)"' 'z="$("${adb[@]}" shell id)"'
finds "phone call: a captured adb call with no limit fails" "$d" "actions/capabilities/cap/y.sh:3: a call to a phone has no limit"
finds "phone call: a captured adb call named by an unquoted variable fails" "$d" "actions/capabilities/cap/y.sh:4: a call to a phone has no limit"
finds "phone call: a captured adb call named by an array fails" "$d" "actions/capabilities/cap/y.sh:5: a call to a phone has no limit"

fresh
limit_script "$d" actions/capabilities/cap/y.sh '"$SDK/platform-tools/adb" kill-server || true' 'if ready; then xcrun simctl boot one; fi' '"${CAP_XCRUN:-xcrun}" simctl shutdown one'
finds "phone call: an adb call by its path, not captured, with no limit fails" "$d" "actions/capabilities/cap/y.sh:3: a call to a phone has no limit"
finds "phone call: a simctl call after then fails" "$d" "actions/capabilities/cap/y.sh:4: a call to a phone has no limit"
finds "phone call: a simctl call named by a variable with a default fails" "$d" "actions/capabilities/cap/y.sh:5: a call to a phone has no limit"

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'x="$(CAP_SUBJECT=cap bounded "$CAP_FETCH_LIMIT" \' '  "$adb" shell id)"' 'echo z' 'y="$( \' '  "$adb" shell id)"'
finds "phone call: a captured bounded call split over two lines fails, at its first line" "$d" "actions/capabilities/cap/y.sh:4: a captured bounded call waits for every process"
finds "phone call: a call with no limit split over two lines fails, at its first line" "$d" "actions/capabilities/cap/y.sh:7: a call to a phone has no limit"

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'ask_() { bounded "$CAP_FETCH_LIMIT" "$adb" "$@"; }' 'ask_out() { bounded_out "$CAP_FETCH_LIMIT" "$adb" "$@"; }' 'x="$(ask_out shell id | tr -d x)"' 'ask_ shell id' 'x="$(bounded_out "$CAP_FETCH_LIMIT" \' '  xcrun simctl list devices -j)"' '[ -x "$adb" ] || die "adb shell getprop failed, wanted xcrun simctl"' '# x="$("$adb" shell id)"'
passes "phone call: bounded_out, a function that calls it, a wrapper that is not captured, a message and a comment pass" "$d"

fresh
mkdir -p "$d/tool"
printf '#!/usr/bin/env bash\n# Opens a page.\nx="$("${adb[@]}" shell id)"\n' > "$d/tool/opener.sh"
finds "phone call: a script directly under tool/ is read too" "$d" "tool/opener.sh:3: a call to a phone has no limit"

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'bounded 5 echo y'
finds "limit: bounded with a literal first argument fails, at its line" "$d" "actions/capabilities/cap/y.sh:4: bounded's first argument is not a limit variable"

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'bounded "$limit" echo y'
finds "limit: bounded with a lower-case variable fails" "$d" "bounded's first argument is not a limit variable"

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'wait_until 5 1 probe'
finds "limit: wait_until with a literal first argument fails" "$d" "wait_until's first argument is not a limit variable"

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'echo y'
finds "limit: a declared name that no script reads fails" "$d" "actions/capabilities/cap/y.sh:3: CAP_FETCH_LIMIT is declared, and no script reads it"

fresh
limit_script "$d" actions/capabilities/cap/y.sh "$BLOCK" 'bounded "$CAP_FETCH_LIMIT" echo y'
printf '#!/usr/bin/env bash\n# Proves y.\necho "y_test: all cases pass"\n' > "$d/actions/capabilities/cap/y_test.sh"
finds "limit: a declared name that no test beside it sets fails" "$d" "actions/capabilities/cap/y.sh:3: CAP_FETCH_LIMIT is declared, and no *_test.sh beside it sets it"

# --- one way to end a command: bounded is the way ------------------------------

fresh
limit_script "$d" actions/capabilities/cap/y.sh "perl -e 'alarm shift; exec @ARGV' 5 echo y"
finds "one way: alarm ends a command, a finding at its line" "$d" "actions/capabilities/cap/y.sh:3: alarm ends a command; bounded is the one way"

fresh
limit_script "$d" actions/capabilities/cap/y.sh 'sudo timeout -k 10 5 echo y'
finds "one way: a bare timeout command, sudo included, is a finding" "$d" "actions/capabilities/cap/y.sh:3: a bare timeout command ends a command; bounded is the one way"

fresh
limit_script "$d" actions/capabilities/cap/y.sh 'bounded 5 echo y' '# alarm and timeout are not used here'
lacks "one way: a comment that names alarm and timeout passes" "$d" "ends a command"

# --- result: a result goes through write_result ---------------------------------

# result_script <body line>: cap/y.sh holding the line, with its test.
result_script() {
  printf '#!/usr/bin/env bash\n# Does y.\n%s\n' "$2" > "$1/actions/capabilities/cap/y.sh"
  printf '#!/usr/bin/env bash\n# Proves y.\necho "y_test: all cases pass"\n' > "$1/actions/capabilities/cap/y_test.sh"
}

fresh
result_script "$d" 'echo "a=b" >> "$GITHUB_OUTPUT"'
finds "result: GITHUB_OUTPUT in a script fails, at its line" "$d" "actions/capabilities/cap/y.sh:3: writes a result by hand"

fresh
result_script "$d" 'echo "a=b" >> "$RESULT_FILE"'
finds "result: an append onto RESULT_FILE fails" "$d" "y.sh:3: writes a result by hand"

fresh
result_script "$d" 'echo "a=b" > "${RESULT_FILE}"'
finds "result: a truncating write onto RESULT_FILE fails" "$d" "y.sh:3: writes a result by hand"

fresh
result_script "$d" 'write_result a b  # not GITHUB_OUTPUT by hand'
lacks "result: write_result passes, a word in its trailing comment is no write" "$d" "y.sh:3: writes a result by hand"

fresh
result_script "$d" '# the action sets RESULT_FILE to GITHUB_OUTPUT'
lacks "result: a comment line passes" "$d" "y.sh:3: writes a result by hand"

# --- doc path: a doc names paths that exist -----------------------------------------

fresh
printf 'See `tool/ci/gone.sh` and `actions/capabilities/cap/x_cap.sh`.\n' > "$d/README.md"
finds "doc path: a path that does not exist fails, at its line" "$d" "README.md:1: names tool/ci/gone.sh, which does not exist"
lacks "doc path: a path that exists passes" "$d" "x_cap.sh, which does not"

fresh
printf 'The folder `actions/capabilities/` and the glob `tool/*.sh` and `tool/ci/<name>.sh`.\n' > "$d/CONTRIBUTING.md"
lacks "doc path: a folder passes, a glob or a placeholder is not read" "$d" "which does not exist"

fresh
mkdir -p "$d/docs"
printf 'Each repository keeps `.github/labels.json` of its own.\n' > "$d/docs/UPDATING.md"
finds "doc path: a path that exists nowhere in this repository fails, with no exception" "$d" "UPDATING.md:1: names .github/labels.json, which does not exist"

# --- line 2: a script says what it does on line 2 ------------------------------------

fresh
printf '#!/usr/bin/env bash\nset -e\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Proves y.\necho "y_test: all cases pass"\n' > "$d/actions/capabilities/cap/y_test.sh"
finds "line 2: line 2 that is code fails" "$d" "actions/capabilities/cap/y.sh:2: line 2 is not a comment sentence"

fresh
printf '#!/usr/bin/env bash\n# y.sh: does y.\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Proves y.\necho "y_test: all cases pass"\n' > "$d/actions/capabilities/cap/y_test.sh"
finds "line 2: line 2 that begins with the file's own name fails" "$d" "y.sh:2: line 2 begins with the file's own name"

fresh
printf '#!/usr/bin/env bash\n# y does y.\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Proves y.\necho "y_test: all cases pass"\n' > "$d/actions/capabilities/cap/y_test.sh"
finds "line 2: line 2 that begins with the name without .sh fails" "$d" "y.sh:2: line 2 begins with the file's own name"

fresh
printf '# shellcheck shell=bash\n# shellcheck source=/dev/null\n' > "$d/tool/ci/lib.sh"
finds "line 2: a directive on line 2 fails" "$d" "tool/ci/lib.sh:2: line 2 begins with the file's own name or a directive"

fresh
printf '# shellcheck shell=bash\n# The helpers every script shares.\n' > "$d/tool/ci/lib.sh"
lacks "line 2: a sentence on line 2, after a directive on line 1, passes" "$d" "tool/ci/lib.sh:2"

# --- generic code: generic code names no capability or system ------------------

# generic_word <path>: a file of the generic scope naming a capability and a
# system, with line 2 a proper sentence.
generic_word() {
  mkdir -p "$(dirname "$d/$1")"
  printf '#!/usr/bin/env bash\n# Does a thing on macos and uses xcrun.\n' > "$d/$1"
}

fresh
generic_word tool/ci/capability_lib.sh
fails "generic code: a word in the capability library fails" "$d" "tool/ci/capability_lib.sh:2: names the word \"macos\""

fresh
mkdir -p "$d/tool/support_matrix/lib/src" "$d/tool/support_matrix/bin"
printf '/// Reads macos models.\nlibrary;\n' > "$d/tool/support_matrix/lib/src/a.dart"
printf '/// Runs an android gate.\nvoid main() {}\n' > "$d/tool/support_matrix/bin/a.dart"
lint "$d"
[ "$code" -eq 1 ] || fail "generic code: words in lib and bin passed: $code"
case "$out" in *'tool/support_matrix/lib/src/a.dart:1: names the word "macos"'*) ;; *) fail "generic code: the lib word missing: $out" ;; esac
case "$out" in *'tool/support_matrix/bin/a.dart:1: names the word "android"'*) ;; *) fail "generic code: the bin word missing: $out" ;; esac
ok "generic code: words in the tool's lib and bin fail at their lines"

fresh
generic_word tool/ci/retry_run.sh
lint "$d"
case "$out" in *'tool/ci/retry_run.sh:2: names the word'*) ;; *) fail "generic code: the retry word missing: $out" ;; esac
ok "generic code: a word in the retry script fails"

fresh
generic_word tool/deploy/engine.sh
fails "generic code: a word in the deploy engine fails" "$d" "tool/deploy/engine.sh:2: names the word \"macos\""

fresh
generic_word tool/secrets/vault.sh
fails "generic code: a word in the secrets tool fails" "$d" "tool/secrets/vault.sh:2: names the word \"macos\""

fresh
mkdir -p "$d/tool/deploy"
printf '# The image platform of each architecture: macos.\nx86_64\tlinux/amd64\n' > "$d/tool/deploy/platforms.txt"
lacks "generic code: a data file beside the deploy scripts is read, not checked" "$d" "platforms.txt:"

fresh
# The lint file itself: its own list line is exempt, a planted word is not.
mkdir -p "$d/tool/ci"
cp "$lint" "$d/tool/ci/lint_actions.sh"
printf 'tool/ci/lint_actions.sh\tone section for each rule, each independent of the others\n' > "$d/tool/ci/long_scripts.txt"
lacks "generic code: the lint of itself, unplanted, names no word" "$d" "lint_actions.sh:1: names the word"
printf '# it runs macos jobs.\n' >> "$d/tool/ci/lint_actions.sh"
fails "generic code: a word planted in the lint file fails, past its own list" "$d" "tool/ci/lint_actions.sh:$(wc -l < "$d/tool/ci/lint_actions.sh" | tr -d ' '): names the word \"macos\""

fresh
# The folder list is read at run time: a capability of the fixture's tree is
# known to the rule, and the same word in the capability's own folder is not a
# finding.
printf '#!/usr/bin/env bash\n# Does x. Talks about chrome and linux-vm.\necho x\n' > "$d/actions/capabilities/cap/x_cap.sh"
lacks "generic code: words in a capability's own folder pass" "$d" "x_cap.sh:2: names the word"
printf '#!/usr/bin/env bash\n# Does a thing with cap and linux-vm.\n' > "$d/tool/ci/capability_lib.sh"
fails "generic code: a folder word of the tree is known without being typed" "$d" "names the word \"cap\""

# --- post-bearing action: no input names a composite input ------------------

# post_action <dir> <uses> <path value>: cap's action.yml with one step that
# uses the action and gives it a path.
post_action() {
  local dir="$1" uses="$2" path="$3"
  mkdir -p "$dir/actions/capabilities/cap"
  printf 'name: cap\n' > "$dir/actions/capabilities/cap/action.yml"
  printf 'description: a fixture\n' >> "$dir/actions/capabilities/cap/action.yml"
  printf 'runs:\n  using: composite\n  steps:\n' >> "$dir/actions/capabilities/cap/action.yml"
  printf '    - uses: %s\n      with:\n        path: %s\n' "$uses" "$path" >> "$dir/actions/capabilities/cap/action.yml"
}

fresh
post_action "$d" "actions/cache@0000000000000000000000000000000000000000" 'example/${{ inputs.target }}/Pods'
fails "post input: inputs. in a listed action's with: fails at its line" "$d" "actions/capabilities/cap/action.yml:8: with.path of the post-bearing action actions/cache is computed from inputs."

fresh
post_action "$d" "actions/cache@0000000000000000000000000000000000000000" '${{ env.CAP_CACHE_PATH }}'
passes "post input: a value from GITHUB_ENV passes" "$d"

fresh
post_action "$d" "actions/cache/restore@0000000000000000000000000000000000000000" 'example/${{ inputs.target }}/Pods'
passes "post input: a restore-only action is not a post-bearing action" "$d"

fresh
post_action "$d" "example/other@0000000000000000000000000000000000000000" 'example/${{ inputs.target }}/Pods'
passes "post input: an action not on the data line passes" "$d"

fresh
post_action "$d" "example/action@0000000000000000000000000000000000000000" 'example/${{ inputs.target }}/Pods'
{
  printf '# Fixture rule data.\n'
  printf 'row-check-script\tactions/capabilities/linux-vm/check_row_for_vm.sh\n'
  printf 'runner-labels\ttool/support_matrix/data/runner_labels.txt\n'
  printf 'post-actions\texample/action\n'
} > "$d/tool/ci/lint_data.txt"
fails "post input: the list is read from the data file" "$d" "actions/capabilities/cap/action.yml:8: with.path of the post-bearing action example/action is computed from inputs."

fresh
printf '# Fixture rule data.\n' > "$d/tool/ci/lint_data.txt"
fails "post input: a missing post-actions line fails" "$d" "tool/ci/lint_data.txt:1: no post-actions line"

# --- host verification: no connection turns it off ---------------------------

fresh
printf '#!/usr/bin/env bash\n# Connects.\nssh -o StrictHostKeyChecking=yes -o UserKnownHostsFile=known host true\n' > "$d/tool/ci/connect.sh"
lacks "host checking: a verified connection is no finding" "$d" "tool/ci/connect.sh:"

fresh
printf '#!/usr/bin/env bash\n# Connects.\nssh -o StrictHostKeyChecking=no host true\n' > "$d/tool/ci/connect.sh"
fails "host checking: StrictHostKeyChecking=no in a script fails, at its line" "$d" "tool/ci/connect.sh:3: turns host verification off"

fresh
printf '# Setting\n\nstricthostkeychecking  =  No\n' > "$d/notes.md"
fails "host checking: the option in a doc fails, in any case and with spaces" "$d" "notes.md:3: turns host verification off"

fresh
printf '#!/usr/bin/env bash\n# Connects.\nssh -o StrictHostKeyChecking=accept-new host true\n' > "$d/tool/ci/connect.sh"
fails "host verification: StrictHostKeyChecking=accept-new fails, at its line" "$d" "tool/ci/connect.sh:3: turns host verification off"

fresh
printf '#!/usr/bin/env bash\n# Connects.\nssh -o StrictHostKeyChecking=off host true\n' > "$d/tool/ci/connect.sh"
fails "host verification: StrictHostKeyChecking=off fails, at its line" "$d" "tool/ci/connect.sh:3: turns host verification off"

fresh
printf '#!/usr/bin/env bash\n# Connects.\nssh -o UserKnownHostsFile=/dev/null host true\n' > "$d/tool/ci/connect.sh"
fails "host verification: UserKnownHostsFile=/dev/null fails, at its line" "$d" "tool/ci/connect.sh:3: turns host verification off"

fresh
printf '# Setting\n\nUserKnownHostsFile /dev/null\n' > "$d/notes.md"
fails "host verification: the space form in a doc fails" "$d" "notes.md:3: turns host verification off"

fresh
printf '#!/usr/bin/env bash\n# Connects.\nssh -o UserKnownHostsFile=$HOME/known_hosts -o GlobalKnownHostsFile=/dev/null host true\n' > "$d/tool/ci/connect.sh"
lacks "host verification: a real known_hosts file and the global file are no finding" "$d" "tool/ci/connect.sh:"

fresh
printf '#!/usr/bin/env bash\n# Proves a host check is absent.\nprintf "StrictHostKeyChecking=no" > "$d/x"\n' > "$d/tool/ci/absent_test.sh"
printf 'echo "absent_test: all cases pass"\n' >> "$d/tool/ci/absent_test.sh"
printf '#!/usr/bin/env bash\n# Does nothing.\n' > "$d/tool/ci/absent.sh"
lacks "host checking: a test may name the option to prove it is absent" "$d" "tool/ci/absent_test.sh:"

fresh
printf '#!/usr/bin/env bash\n# Connects.\nssh -o StrictHostKeyChecking=none host true\n' > "$d/tool/ci/connect.sh"
lacks "host checking: a word that only starts with no is no finding" "$d" "tool/ci/connect.sh:"

# --- all rules at once, and the tools ------------------------------------

fresh
printf '#!/usr/bin/env bash\n# Does y.\n' > "$d/actions/capabilities/cap/y.sh"
printf '#!/usr/bin/env bash\n# Proves it.\necho "new_test: all cases pass"\n' > "$d/tool/ci/new_test.sh"
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\njava\nmake\nextra\n' > "$d/tool/row_keys.txt"
printf '# Excused.\n' > "$d/tool/ci/unproven_capabilities.txt"
lint "$d"
[ "$code" -eq 1 ] || fail "all rules: expected exit 1, got $code"
for want in 'cap/y.sh:1: no y_test.sh' 'new_test.sh:1: no new.sh beside it' 'key extra is in none' 'capabilities/other:1: no check'; do
  case "$out" in *"$want"*) ;; *) fail "all rules: '$want' missing from the single run: $out" ;; esac
done
ok "every rule prints its findings in one run"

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
echo "lint_actions_test: all cases pass"
