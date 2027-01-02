#!/usr/bin/env bash
# Tests: tool/ci/parse_yaml.py
# Proves parse_yaml.py: a good file passes, a key that stands twice is red with both lines,
# at any depth, and so is a file that does not parse and an action that reads an input it
# does not declare. Offline.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir:?}"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

printf 'runs:\n  steps:\n    - env:\n        A: 1\n        B: 2\n    - env:\n        A: 1\n' > "$dir/good.yml"
python3 "$here/parse_yaml.py" "$dir/good.yml" > /dev/null || fail "a good file was refused"
ok "one key in two mappings passes"

printf 'runs:\n  steps:\n    - env:\n        A: 1\n        B: 2\n        A: 3\n' > "$dir/twice.yml"
if python3 "$here/parse_yaml.py" "$dir/good.yml" "$dir/twice.yml" > "$dir/out" 2>&1; then fail "a key that stands twice passed"; fi
grep "twice.yml: .*'A' stands twice, first at line 4 .*line 6" "$dir/out" > /dev/null || fail "the error names no lines: $(cat "$dir/out")"
ok "a key that stands twice in one mapping is red, with both lines"

printf 'a: [1\nb: 2\n' > "$dir/broken.yml"
if python3 "$here/parse_yaml.py" "$dir/broken.yml" > /dev/null 2>&1; then fail "a file that does not parse passed"; fi
ok "a file that does not parse is red"
mkdir "$dir/act"
cat > "$dir/act/action.yml" <<'YAML'
inputs:
  one:
    description: d
runs:
  steps:
    # inputs.comment is no reading
    - run: echo ${{ inputs.one }}
YAML
python3 "$here/parse_yaml.py" "$dir/act/action.yml" > /dev/null || fail "a declared input was refused"
cat >> "$dir/act/action.yml" <<'YAML'
    - run: echo ${{ inputs.two }}
YAML
if python3 "$here/parse_yaml.py" "$dir/act/action.yml" > "$dir/out" 2>&1; then fail "an input nobody declares passed"; fi
grep "reads inputs.two, which it does not declare" "$dir/out" > /dev/null || fail "the error names no input: $(cat "$dir/out")"
ok "an input that is read and not declared is red"
# --- a composite action the runner would refuse, and references to nothing -----
mkdir -p "$dir/tree/actions/used" "$dir/tree/tool" "$dir/tree/actions/user"
printf '# Read keys\nmake\n+cache\tauto\n' > "$dir/tree/tool/row_keys.txt"
cat > "$dir/tree/actions/used/action.yml" <<'YAML'
outputs:
  made:
    value: x
runs:
  using: composite
  steps:
    - run: echo
      shell: bash
YAML
cat > "$dir/tree/actions/user/action.yml" <<'YAML'
description: d
outputs:
  out:
    value: ${{ steps.used.outputs.made }}${{ steps.row.outputs.cache }}
runs:
  using: composite
  steps:
    - id: used
      uses: whuppi/ci/actions/used@main
    - id: row
      run: bash tool/ci/resolve_row.sh
      shell: bash
YAML
python3="python3"
run() { (cd "$dir/tree" && "$python3" "$here/parse_yaml.py" actions/user/action.yml) > "$dir/out" 2>&1; }
run || fail "a good composite action was refused: $(cat "$dir/out")"
ok "a composite action whose references are declared passes"
cp "$dir/tree/actions/user/action.yml" "$dir/good-user.yml"
# broken <name> <wanted> <old> <new>: the good action with one change is red.
broken() {
  "$python3" - "$dir/good-user.yml" "$dir/tree/actions/user/action.yml" "$3" "$4" <<'PY'
import sys
text = open(sys.argv[1]).read()
assert sys.argv[3] in text
open(sys.argv[2], "w").write(text.replace(sys.argv[3], sys.argv[4], 1))
PY
  if run; then fail "$1 passed"; fi
  grep -F -- "$2" "$dir/out" > /dev/null || fail "$1: '$2' not in: $(cat "$dir/out")"
  ok "$1 is red"
}
broken "a run step with no shell" "runs a script and names no shell" "      shell: bash" ""
broken "a key a composite step does not take" "has the key timeout-minutes" "      shell: bash" "      shell: bash
      timeout-minutes: 5"
broken "an expression in a description" "holds an expression" "description: d" 'description: "see ${{ secrets.X }}"'
broken "the secrets context" "reads the secrets context" "bash tool/ci/resolve_row.sh" 'echo ${{ secrets.X }}'
broken "a step id that no step has" "no step has the id usd" "steps.used.outputs.made" "steps.usd.outputs.made"
broken "an output the used action does not declare" "does not declare" "steps.used.outputs.made" "steps.used.outputs.mad"
broken "a row key that is no key" "cach is no key of a row" "steps.row.outputs.cache" "steps.row.outputs.cach"
echo "parse_yaml_test: all cases pass"
