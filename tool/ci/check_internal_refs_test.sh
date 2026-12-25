#!/usr/bin/env bash
# Proves check_internal_refs.sh offline, on small trees made by hand.
#
# The check decides whether a tree keeps its internal references on main.
# Covers: a tree with @main refs, a commented @v1.2.3 example and a main
# checkout passes; a tagged `uses:` in a workflow fails, and so does one in an
# action, each printing the line; a checkout of this repository at another ref
# fails; a ref of another repository's checkout is left alone; this repository's
# own tree passes; too many arguments exit 2.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# tree <name>: a clean tree under $dir/<name>.
tree() {
  mkdir -p "$dir/$1/.github/workflows" "$dir/$1/actions/row"
  cat > "$dir/$1/.github/workflows/w.yml" <<'YAML'
jobs:
  a:
    steps:
      - uses: whuppi/ci/actions/row@main
      - uses: actions/checkout@abc # v7.0.1
        with:
          repository: whuppi/ci
          ref: main
          path: ci
      - uses: actions/checkout@abc # v7.0.1
        with:
          repository: someone/else
          ref: v1.0.0
YAML
  cat > "$dir/$1/actions/row/action.yml" <<'YAML'
# A repository pins it like this:
#   uses: whuppi/ci/actions/row@v1.2.3
runs:
  steps:
    - uses: whuppi/ci/actions/row-setup@main
YAML
}

# run <root>: sets $status; output in $dir/out, $dir/err.
run() {
  status=0
  bash "$here/check_internal_refs.sh" "$1" > "$dir/out" 2> "$dir/err" || status=$?
}

tree clean
run "$dir/clean"
[ "$status" = 0 ] || fail "a clean tree exited $status: $(cat "$dir/out" "$dir/err")"
ok "a tree with @main refs, a commented tag and a main checkout passes"

tree tagged-workflow
printf '      - uses: whuppi/ci/actions/row-setup@v1.2.3\n' >> "$dir/tagged-workflow/.github/workflows/w.yml"
run "$dir/tagged-workflow"
[ "$status" = 1 ] || fail "a tagged workflow ref exited $status, expected 1"
grep -F "whuppi/ci/actions/row-setup@v1.2.3" "$dir/out" > /dev/null || fail "the line is not printed: $(cat "$dir/out")"
grep -F "::error::internal whuppi/ci refs on main must be @main" "$dir/err" > /dev/null || fail "no error line: $(cat "$dir/err")"
ok "a tagged uses: in a workflow fails and prints the line"

tree tagged-action
printf '    - uses: whuppi/ci/actions/row-run@v1.2.3\n' >> "$dir/tagged-action/actions/row/action.yml"
run "$dir/tagged-action"
[ "$status" = 1 ] || fail "a tagged action ref exited $status, expected 1"
grep -F "actions/row-run@v1.2.3" "$dir/out" > /dev/null || fail "the line is not printed: $(cat "$dir/out")"
ok "a tagged uses: in an action fails and prints the line"

tree other-ref
printf '      - uses: actions/checkout@abc\n        with:\n          repository: whuppi/ci\n          ref: v1.2.3\n' >> "$dir/other-ref/.github/workflows/w.yml"
run "$dir/other-ref"
[ "$status" = 1 ] || fail "a checkout at a tag exited $status, expected 1"
grep -F "ref: v1.2.3" "$dir/out" > /dev/null || fail "the ref line is not printed: $(cat "$dir/out")"
grep -F "::error::checkout of whuppi/ci on main must use ref: main" "$dir/err" > /dev/null || fail "no error line: $(cat "$dir/err")"
ok "a checkout of this repository at another ref fails"

run "$here/../.."
[ "$status" = 0 ] || fail "this repository's own tree exited $status: $(cat "$dir/out" "$dir/err")"
ok "this repository's own tree passes"

status=0
bash "$here/check_internal_refs.sh" a b > /dev/null 2>&1 || status=$?
[ "$status" = 2 ] || fail "two arguments exited $status, expected 2"
ok "two arguments exit 2"

missing="$dir/no-such-root"
status=0
bash "$here/check_internal_refs.sh" "$missing" > "$dir/out" 2> "$dir/err" || status=$?
if [ "$status" = 2 ] && grep -F "$missing" "$dir/err" > /dev/null; then
  ok "a missing root is refused with exit 2, naming it"
else
  fail "a missing root: wanted exit 2 naming $missing, got $status: $(cat "$dir/err")"
fi

echo "check_internal_refs_test: all cases pass"
