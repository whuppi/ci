#!/usr/bin/env bash
# Tests: tool/ci/release.sh
# Proves the number rule of --check-versions offline, in a throwaway repository whose
# tags are the published versions. Covers: a dev and a stable heading take their
# numbers by the bullets from the last published version of either lane, also before
# 1.0; the suffix is always -dev.0; a stable release has the numbers of the newest dev
# release; a repository with one lane; a heading that is held, one that is published
# already, a first release, and a tag that is no release of the package.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")/../.." && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

fail() { echo "FAIL: $1" >&2; exit 1; }

breaking='- **Breaking:** a is gone → use b\n'
added='- Added a thing\n'
changed='- Changed a thing\n'
fixed='- Fixed a crash — it is caught\n'

# repo <tags>: a new repository with those tags and no changelog.
repo() {
  rm -rf "${dir:?}/r"
  git init -q "$dir/r"
  git -C "$dir/r" commit -q --allow-empty -m start
  local tag
  for tag in $1; do git -C "$dir/r" tag "$tag"; done
}
# heading <file> <version> <bullets> [<directive>]
heading() { printf '# Changelog\n\n## %s\n%b\n%b' "$2" "${4:-}" "$3" > "$dir/r/$1"; }
# judge <name> <branch> <expected text of the refusal, or ok>
judge() {
  local status=0
  (cd "$dir/r" && BRANCH="$2" GITHUB_REPOSITORY=whuppi/demo bash "$here/tool/ci/release.sh" --check-versions) > "$dir/out" 2>&1 || status=$?
  if [ "$3" = ok ]; then
    [ "$status" = 0 ] || fail "$1: refused: $(cat "$dir/out")"
  else
    [ "$status" != 0 ] || fail "$1: passed, expected a refusal: $(cat "$dir/out")"
    grep -F -- "$3" "$dir/out" > /dev/null || fail "$1: the refusal lacks '$3': $(cat "$dir/out")"
  fi
  echo "ok: $1"
}
# dev <name> <published tags> <version> <bullets> <ok or refusal>
dev() { repo "$2"; heading CHANGELOG.pre.md "$3" "$4"; judge "$1" dev "$5"; }

dev "a fix after a stable release" "v1.2.3" 1.2.4-dev.0 "$fixed" ok
dev "a fix after a dev release counts from the dev release" "v1.2.3 v2.0.0-dev.0" 2.0.1-dev.0 "$fixed" ok
dev "a feature after a dev release" "v1.2.3 v2.0.0-dev.0" 2.1.0-dev.0 "$added$fixed" ok
dev "a second dev release of one number does not exist" "v1.2.3 v2.0.0-dev.0" 2.0.0-dev.1 "$fixed" "a dev release ends in -dev.0"
dev "another word than dev is refused" "v1.2.3" 2.0.0-beta.0 "$breaking" "a dev release ends in -dev.0"
dev "a published heading keeps its number" "v2.0.0-dev.0 v2.0.0" 2.0.0-dev.0 "$fixed" ok
dev "a feature under a fix's number" "v1.2.3" 1.2.4-dev.0 "$added" "its bullets ask for 1.3.0 or higher after 1.2.3"
dev "a change is a feature" "v1.2.3" 1.2.4-dev.0 "$changed" "its bullets ask for 1.3.0 or higher after 1.2.3"
dev "a breaking change under a feature's number" "v1.2.3 v1.3.0-dev.0" 1.4.0-dev.0 "$breaking$added" "its bullets ask for 2.0.0 or higher after 1.3.0-dev.0"
dev "a higher number than the bullets ask for is a free choice" "v1.2.3" 2.0.0-dev.0 "$fixed" ok
dev "numbers are compared as numbers" "v1.9.0 v1.10.0" 1.10.1-dev.0 "$fixed" ok
dev "and a lower one is refused" "v1.9.0 v1.10.0" 1.9.1-dev.0 "$fixed" "its bullets ask for 1.10.1 or higher after 1.10.0"
dev "before 1.0 a breaking change bumps the minor" "v0.3.4" 0.4.0-dev.0 "$breaking" ok
dev "before 1.0 a feature bumps the patch" "v0.3.4" 0.3.5-dev.0 "$added" ok
dev "before 1.0 a breaking change under a patch's number" "v0.3.4" 0.3.5-dev.0 "$breaking" "its bullets ask for 0.4.0 or higher after 0.3.4"
dev "a first release takes any number" "" 1.0.0-dev.0 "$added" ok
dev "a tag that is no version of the package counts for nothing" "v1.2.3 v9.0.0-try.1 nightly" 1.2.4-dev.0 "$fixed" ok

repo "v1.2.3"
heading CHANGELOG.pre.md 1.2.4-dev.0 "$added" '<!-- release: hold -->\n'
judge "a held heading is judged too, before its release" dev "its bullets ask for 1.3.0"

# stable <name> <published tags> <stable version> <bullets> <newest dev heading> <ok or refusal>
stable() { repo "$2"; heading CHANGELOG.pre.md "$5" "$added"; heading CHANGELOG.md "$3" "$4"; judge "$1" prod "$6"; }
stable "a stable release takes the numbers of the newest dev release" "v1.2.3 v1.3.0-dev.0 v2.0.0-dev.0" 2.0.0 "$breaking" 2.0.0-dev.0 ok
stable "whatever its own bullets are" "v1.2.3 v2.0.0-dev.0 v2.0.1-dev.0" 2.0.1 "$breaking" 2.0.1-dev.0 ok
stable "an older dev release's numbers" "v1.2.3 v2.0.0-dev.0 v2.0.1-dev.0" 2.0.0 "$breaking" 2.0.1-dev.0 "takes the numbers of the newest dev release, 2.0.1-dev.0"
stable "numbers no dev release had" "v1.2.3 v2.0.0-dev.0" 1.2.4 "$fixed" 2.0.0-dev.0 "takes the numbers of the newest dev release, 2.0.0-dev.0"
stable "both headings of one pull request, before either is released" "v1.2.3" 2.0.0 "$breaking" 2.0.0-dev.0 ok

# A repository with one lane has no CHANGELOG.pre.md.
one() { repo "$2"; heading CHANGELOG.md "$3" "$4"; judge "$1" main "$5"; }
one "one lane: a fix" "v16.1.1" 16.1.2 "$fixed" ok
one "one lane: a breaking change" "v16.1.1" 17.0.0 "$breaking$fixed" ok
one "one lane: a breaking change under a feature's number" "v16.1.1" 16.2.0 "$breaking" "its bullets ask for 17.0.0 or higher after 16.1.1"
one "one lane: a trial tag counts for nothing" "v16.1.1 v17.0.0-dev.0" 17.0.0 "$breaking" ok

echo "release_versions_test: all cases pass"
