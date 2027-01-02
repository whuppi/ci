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
# shellcheck disable=SC2016  # an expression of GitHub's, not the shell's
printf 'inputs:\n  one:\n    description: d\nruns:\n  steps:\n    # inputs.comment is no reading\n    - run: echo ${{ inputs.one }}\n' > "$dir/act/action.yml"
python3 "$here/parse_yaml.py" "$dir/act/action.yml" > /dev/null || fail "a declared input was refused"
# shellcheck disable=SC2016  # an expression of GitHub's, not the shell's
printf '    - run: echo ${{ inputs.two }}\n' >> "$dir/act/action.yml"
if python3 "$here/parse_yaml.py" "$dir/act/action.yml" > "$dir/out" 2>&1; then fail "an input nobody declares passed"; fi
grep "reads inputs.two, which it does not declare" "$dir/out" > /dev/null || fail "the error names no input: $(cat "$dir/out")"
ok "an input that is read and not declared is red"
echo "parse_yaml_test: all cases pass"
