#!/usr/bin/env bash
# Tests: tool/ci/release.sh
# Proves the --gate mode of tool/ci/release.sh offline: each case is a push
# to a throwaway repository, from one changelog to another, and the gate must
# name the version that push releases, or none. Run by `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")/../.." && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
git -C "$dir" init -q
git -C "$dir" config user.email test@example.invalid
git -C "$dir" config user.name test

hold='<!-- release: hold -->'

# commit <changelog text>: writes CHANGELOG.pre.md, commits, prints the sha.
commit() {
  printf '# Changelog\n\n%b' "$1" > "$dir/CHANGELOG.pre.md"
  git -C "$dir" add CHANGELOG.pre.md
  git -C "$dir" commit -q --allow-empty -m change
  git -C "$dir" rev-parse HEAD
}

# gate <before sha, or empty for a run by hand>: prints the version, or none.
gate() {
  local out="$dir/out"
  : > "$out"
  (cd "$dir" && BRANCH=dev BEFORE="$1" AFTER=HEAD GITHUB_OUTPUT="$out" \
    GITHUB_REPOSITORY=whuppi/demo \
    bash "$here/tool/ci/release.sh" --gate > "$dir/log" 2>&1)
  local version
  version=$(sed -n 's/^version=//p' "$out" | tail -1)
  echo "${version:-none}"
}

# expect <name> <before text> <after text> <version or none>
expect() {
  local before got
  before=$(commit "$2")
  commit "$3" > /dev/null
  got=$(gate "$before")
  if [ "$got" = "$4" ]; then
    echo "ok: $1"
  else
    echo "FAIL: $1: wanted $4, got $got" >&2
    sed 's/^/     /' "$dir/log"
    exit 1
  fi
}

old='## 1.0.0-dev.0\n\n- Added a thing\n'

expect "a new heading releases" \
  "$old" \
  "## 2.0.0-dev.0\n\n- Added more\n\n$old" \
  2.0.0-dev.0
expect "bullets under an open heading release nothing" \
  "## 2.0.0-dev.0\n\n- Added more\n\n$old" \
  "## 2.0.0-dev.0\n\n- Added more\n- Fixed a crash\n\n$old" \
  none
expect "a new heading that is held releases nothing" \
  "$old" \
  "## 2.0.0-dev.0\n$hold\n\n- Added more\n\n$old" \
  none
expect "bullets under a held heading release nothing" \
  "## 2.0.0-dev.0\n$hold\n\n- Added more\n\n$old" \
  "## 2.0.0-dev.0\n$hold\n\n- Added more\n- Fixed a crash\n\n$old" \
  none
expect "a hold that gives its reason releases nothing" \
  "$old" \
  "## 2.0.0-dev.0\n<!-- release: hold: the rest joins it -->\n\n- Added more\n\n$old" \
  none
expect "removing the hold releases the heading" \
  "## 2.0.0-dev.0\n$hold\n\n- Added more\n\n$old" \
  "## 2.0.0-dev.0\n\n- Added more\n\n$old" \
  2.0.0-dev.0
expect "a hold placed after the lead paragraph still holds" \
  "$old" \
  "## 2.0.0-dev.0\n\nA lead paragraph.\n\n$hold\n\n- Added more\n\n$old" \
  none
expect "a hold put on a heading that was open releases nothing" \
  "## 2.0.0-dev.0\n\n- Added more\n\n$old" \
  "## 2.0.0-dev.0\n$hold\n\n- Added more\n\n$old" \
  none
expect "a hold with other spacing still holds" \
  "$old" \
  "## 2.0.0-dev.0\n<!--release:hold-->\n\n- Added more\n\n$old" \
  none
expect "a bullet that mentions the hold line holds nothing" \
  "$old" \
  "## 2.0.0-dev.0\n\n- Added the line \`$hold\` to hold a heading\n\n$old" \
  2.0.0-dev.0
expect "a hold in an older entry does not hold the new heading" \
  "## 1.0.0-dev.0\n$hold\n\n- Added a thing\n" \
  "## 2.0.0-dev.0\n\n- Added more\n\n## 1.0.0-dev.0\n$hold\n\n- Added a thing\n" \
  2.0.0-dev.0

# A run by hand has no before-sha: the top heading releases unless it is
# tagged or held.
by_hand() {
  commit "$2" > /dev/null
  local got
  got=$(gate "")
  if [ "$got" = "$3" ]; then
    echo "ok: $1"
  else
    echo "FAIL: $1: wanted $3, got $got" >&2
    sed 's/^/     /' "$dir/log"
    exit 1
  fi
}

by_hand "by hand, an open heading releases" \
  "## 2.0.0-dev.0\n\n- Added more\n\n$old" 2.0.0-dev.0
by_hand "by hand, a held heading releases nothing" \
  "## 2.0.0-dev.0\n$hold\n\n- Added more\n\n$old" none
git -C "$dir" tag v2.0.0-dev.0
by_hand "by hand, a tagged heading releases nothing" \
  "## 2.0.0-dev.0\n\n- Added more\n\n$old" none

# expect_tagged <name> <before text> <after text> <tagged version> <version or none>
# The pushed commit carries the tag of its new heading, as a release leaves it.
expect_tagged() {
  local before got
  before=$(commit "$2")
  git -C "$dir" tag "v$4" "$(commit "$3")"
  got=$(gate "$before")
  if [ "$got" = "$5" ]; then
    echo "ok: $1"
  else
    echo "FAIL: $1: wanted $5, got $got" >&2
    sed 's/^/     /' "$dir/log"
    exit 1
  fi
}

expect_tagged "a tagged heading added below the top starts nothing" \
  "## 4.0.0-dev.0

- Added more

$old" \
  "## 4.0.0-dev.0

- Added more

## 3.0.0-dev.0

- Added a thing

$old" \
  3.0.0-dev.0 none
expect "an untagged heading added below the top still releases" \
  "## 4.0.0-dev.0

- Added more

$old" \
  "## 4.0.0-dev.0

- Added more

## 8.0.0-dev.0

- Added a thing

$old" \
  8.0.0-dev.0
expect_tagged "a tagged heading added with an untagged one releases the untagged one" \
  "## 4.0.0-dev.0

- Added more

$old" \
  "## 4.0.0-dev.0

- Added more

## 6.0.0-dev.0

- Added a thing

## 5.0.0-dev.0

- Added a second thing

$old" \
  6.0.0-dev.0 5.0.0-dev.0

echo "release_gate_test: all cases pass"