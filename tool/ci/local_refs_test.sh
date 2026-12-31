#!/usr/bin/env bash
# Proves local_refs.sh offline on a fixture tree: refs to this repository on
# @main become local paths (a step of a list, a plain key, a trailing comment);
# a ref with another owner or another tag, a local ref and a plain mention in a
# description are left alone; a second run, and a tree with no such ref,
# change nothing and exit 1; a usage error exits 2.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/co/actions/a" "$dir/co/actions/capabilities/b" "$dir/co/actions/c"
cat > "$dir/co/actions/a/action.yml" <<'YML'
name: A
description: >
  Internal refs say whuppi/ci/actions/x@main here and are stamped.
runs:
  using: composite
  steps:
    - uses: whuppi/ci/actions/capabilities/fvm@main
      with:
        key: whuppi/ci/actions/not-a-ref@main
    - id: two
      uses: whuppi/ci/actions/capabilities/java@main # the JDK
    - uses: whuppi/ci/actions/capabilities/chrome@v1.2.3
    - uses: other/ci/actions/capabilities/firefox@main
    - uses: ./actions/capabilities/safari
    - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
YML
cat > "$dir/co/actions/capabilities/b/action.yml" <<'YML'
runs:
  using: composite
  steps:
    - name: Save
      uses: whuppi/ci/actions/capabilities/registry-cache@main
      if: always()
YML
cat > "$dir/co/actions/c/action.yml" <<'YML'
runs:
  using: composite
  steps:
    - run: echo hello
YML
printf 'untouched\n' > "$dir/co/actions/c/other.yml"

run() { got=0; bash "$here/local_refs.sh" "$@" > "$dir/out" 2>&1 || got=$?; }

run "$dir/co" ci
[ "$got" = 0 ] || { cat "$dir/out" >&2; fail "first run exit $got"; }
grep -Fx "local_refs: 3 refs changed" "$dir/out" >/dev/null || { cat "$dir/out" >&2; fail "wrong count"; }
ok "three refs are changed and counted"

a="$dir/co/actions/a/action.yml"
grep -Fx "    - uses: ./ci/actions/capabilities/fvm" "$a" >/dev/null || fail "list ref not rewritten"
grep -Fx "      uses: ./ci/actions/capabilities/java # the JDK" "$a" >/dev/null || fail "ref with a comment not rewritten"
grep -Fx "      uses: ./ci/actions/capabilities/registry-cache" "$dir/co/actions/capabilities/b/action.yml" >/dev/null || fail "plain key not rewritten"
ok "a list step, a ref with a comment and a plain key are rewritten, in nested folders"

grep -Fx "    - uses: whuppi/ci/actions/capabilities/chrome@v1.2.3" "$a" >/dev/null || fail "another tag was changed"
grep -Fx "    - uses: other/ci/actions/capabilities/firefox@main" "$a" >/dev/null || fail "another owner was changed"
grep -Fx "    - uses: ./actions/capabilities/safari" "$a" >/dev/null || fail "a local ref was changed"
grep -F "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1" "$a" >/dev/null || fail "a pinned action was changed"
grep -Fx "        key: whuppi/ci/actions/not-a-ref@main" "$a" >/dev/null || fail "a value that is not a uses line was changed"
grep -F "Internal refs say whuppi/ci/actions/x@main here" "$a" >/dev/null || fail "a description was changed"
ok "another tag, another owner, a local ref, a pinned action, a value and a description are left alone"

[ "$(cat "$dir/co/actions/c/other.yml")" = untouched ] || fail "a file that is not action.yml changed"
ok "only action.yml files are touched"

cp "$a" "$dir/a.after"
run "$dir/co" ci
[ "$got" = 1 ] || { cat "$dir/out" >&2; fail "second run exit $got, expected 1"; }
grep -Fx "local_refs: 0 refs changed" "$dir/out" >/dev/null || fail "second run did not say 0"
cmp "$a" "$dir/a.after" >/dev/null || fail "second run changed a file"
for left in "$dir/co/actions/a"/action.yml.*; do
  [ -e "$left" ] && fail "a temporary file was left behind"
done
ok "a second run changes nothing and exits 1"

# A checkout that is the workspace root: the prefix `.` gives ./<path>.
mkdir -p "$dir/rootco/actions/r"
printf 'runs:\n  steps:\n    - uses: whuppi/ci/actions/capabilities/x@main\n' > "$dir/rootco/actions/r/action.yml"
run "$dir/rootco" .
[ "$got" = 0 ] || { cat "$dir/out" >&2; fail "the prefix . exited $got"; }
grep -Fx "    - uses: ./actions/capabilities/x" "$dir/rootco/actions/r/action.yml" > /dev/null || fail "the prefix . gave: $(cat "$dir/rootco/actions/r/action.yml")"
ok "the prefix . gives a path from the workspace root"

run "$dir/co" ci extra
[ "$got" = 2 ] || fail "extra argument: exit $got"
run "$dir/nowhere" ci
[ "$got" = 2 ] || fail "no actions folder: exit $got"
ok "a usage error exits 2"
echo "local_refs_test: all cases pass"
