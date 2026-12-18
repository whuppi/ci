#!/usr/bin/env bash
# Tests: tool/check_changelog_shape.sh
# Proves the issue-credit rule of tool/check_changelog_shape.sh offline: each
# case is a one-bullet changelog in a throwaway clone of whuppi/demo, and the
# check must pass or fail it as the case says. Run by `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")/../.." && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/tool"
cp "$here/tool/check_changelog_shape.sh" "$dir/tool/"
git -C "$dir" init -q
git -C "$dir" remote add origin https://github.com/whuppi/demo.git

# expect <pass|fail> <name> <bullet>
expect() {
  printf '# Changelog\n\n## 1.0.0\n\n- %s\n' "$3" > "$dir/CHANGELOG.md"
  local got=pass
  (cd "$dir" && bash tool/check_changelog_shape.sh) > "$dir/out" 2>&1 || got=fail
  if [ "$got" = "$1" ]; then
    echo "ok: $2"
  else
    echo "FAIL: $2: wanted $1, got $got" >&2
    sed 's/^/     /' "$dir/out"
    exit 1
  fi
}

i=https://github.com/whuppi/demo/issues
expect pass "an issue someone else opened, credited" \
  "Fixed a crash ([#12]($i/12) reported by [@octo](https://github.com/octo))"
expect pass "an issue the maintainer opened, linked" \
  "Fixed a crash ([#12]($i/12))"
expect pass "another repository's issue, named and linked" \
  "Worked around a bug ([flutter/flutter#88234](https://github.com/flutter/flutter/issues/88234))"
expect pass "a contributor's pull request in another repository" \
  "Fixed the alignment ([PR whuppi/engine#1](https://github.com/whuppi/engine/pull/1), [@octo](https://github.com/octo))"
expect pass "a hash inside a code span" \
  "Fixed a MIME type written as \`text#232Fplain\`"
expect fail "a bare issue number" \
  "Fixed a crash (#12)"
expect fail "a bare issue of another repository" \
  "Worked around a bug (flutter/flutter#88234)"
expect fail "an issue link to the wrong number" \
  "Fixed a crash ([#12]($i/13))"
expect fail "another repository's issue under a bare number" \
  "Worked around a bug ([#88234](https://github.com/flutter/flutter/issues/88234))"
expect fail "a reporter without a link" \
  "Fixed a crash ([#12]($i/12) reported by octo)"
expect fail "a reporter linked to another profile" \
  "Fixed a crash ([#12]($i/12) reported by [@octo](https://github.com/someone))"

# directive <pass|fail> <name> <line>: the line under the heading of a one-bullet entry.
directive() {
  printf '# Changelog\n\n## 1.0.0\n%s\n\n- Added a thing\n' "$3" > "$dir/CHANGELOG.md"
  local got=pass
  (cd "$dir" && bash tool/check_changelog_shape.sh) > "$dir/out" 2>&1 || got=fail
  if [ "$got" = "$1" ]; then
    echo "ok: $2"
  else
    echo "FAIL: $2: wanted $1, got $got" >&2
    sed 's/^/     /' "$dir/out"
    exit 1
  fi
}
directive pass "a plain hold" '<!-- release: hold -->'
directive pass "a hold that gives its reason" '<!-- release: hold: the rest of the release joins it -->'
directive pass "the no-tag directive" '<!-- release: no-tag -->'
directive fail "a hold whose reason is in brackets, which the gate does not read" '<!-- release: hold (a reason) -->'
directive fail "a misspelt hold" '<!-- release: hodl -->'
directive fail "a hold with an empty reason" '<!-- release: hold: -->'

# A copy of the check held in another folder, as a package runs it from .ci-tool/:
# the changelog it reads is the one of the folder it is run in, never the one
# beside the script.
mkdir -p "$dir/ci/tool"
cp "$here/tool/check_changelog_shape.sh" "$dir/ci/tool/"
printf '# Changelog\n\n## 1.0.0\n\n- Fixed a crash (#12)\n' > "$dir/CHANGELOG.md"
got=pass
(cd "$dir" && bash "$dir/ci/tool/check_changelog_shape.sh") > "$dir/out" 2>&1 || got=fail
if [ "$got" = fail ]; then
  echo "ok: a package's changelog is checked from a copy of the check held elsewhere"
else
  echo "FAIL: the package's bad bullet passed when the check was held in another folder" >&2
  exit 1
fi

# A missing changelog is refused: the check never passes a folder it could not read.
mkdir -p "$dir/no-changelog"
status=0
(cd "$dir/no-changelog" && bash "$dir/tool/check_changelog_shape.sh") > "$dir/out" 2>&1 || status=$?
if [ "$status" = 2 ] && grep -F "CHANGELOG.md" "$dir/out" > /dev/null; then
  echo "ok: a folder with no changelog is refused with exit 2, naming CHANGELOG.md"
else
  echo "FAIL: a folder with no changelog: wanted exit 2 naming CHANGELOG.md, got $status: $(cat "$dir/out")" >&2
  exit 1
fi

echo "check_changelog_shape_test: all cases pass"