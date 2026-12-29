#!/usr/bin/env bash
# Proves starts_release.sh offline, in a shallow checkout of a throwaway repository, as the
# plan job has one: a remote with a dev and a prod branch and its tags, and a merge
# commit on top of the base. Covers: a new heading, a held one, a hold that is taken
# off, bullets under an open heading, the lane of the base branch, a tag that
# exists, a changelog that is not touched, and a remote that cannot be reached.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

fail() { echo "FAIL: $1" >&2; exit 1; }

hold='<!-- release: hold -->'
old='## 1.0.0-dev.0\n\n- Added a thing\n'
# files <folder> <CHANGELOG.pre.md> <CHANGELOG.md>
files() {
  printf '# Changelog\n\n%b' "$2" > "$1/CHANGELOG.pre.md"
  printf '# Changelog\n\n%b' "$3" > "$1/CHANGELOG.md"
}

# case_of <name> <expected version, none or error> <base branch> <pre before> <stable before> <pre after> <stable after> [<tag>]
case_of() {
  local name="$1" want="$2" base="$3" status=0 got
  rm -rf "${dir:?}/remote" "${dir:?}/work"
  git init -q -b "$base" "$dir/remote"
  git -C "$dir/remote" config uploadpack.allowFilter true
  files "$dir/remote" "$4" "$5"
  git -C "$dir/remote" add -A
  git -C "$dir/remote" commit -qm before
  git -C "$dir/remote" tag v1.0.0-dev.0
  [ -z "${8:-}" ] || git -C "$dir/remote" tag "$8"
  git -C "$dir/remote" checkout -q -b merge
  files "$dir/remote" "$6" "$7"
  git -C "$dir/remote" add -A
  git -C "$dir/remote" commit -q --allow-empty -m after
  git clone -q --depth=1 --no-tags --branch merge "file://$dir/remote" "$dir/work"
  [ "$want" != error ] || git -C "$dir/work" remote set-url origin "file://$dir/nowhere"
  got="$(cd "$dir/work" && BASE_REF="$base" REPOSITORY=whuppi/demo bash "$here/starts_release.sh" 2> "$dir/err")" || status=$?
  if [ "$want" = error ]; then
    [ "$status" != 0 ] && [ -z "$got" ] || fail "$name: exit $status, said '$got'"
  else
    [ "$status" = 0 ] || fail "$name: exit $status: $(cat "$dir/err")"
    [ "${got:-none}" = "$want" ] || fail "$name: said '${got:-none}', expected '$want': $(cat "$dir/err")"
  fi
  echo "ok: $name"
}

next='## 1.1.0-dev.0\n\n- Added more\n\n'
held="## 1.1.0-dev.0\n$hold\n\n- Added more\n\n"
stable='## 1.0.0\n\n- Added a thing\n'
case_of "a new heading of the lane starts its release" 1.1.0-dev.0 dev "$old" "" "$next$old" ""
case_of "a held heading starts none" none dev "$old" "" "$held$old" ""
case_of "taking the hold off starts the release" 1.1.0-dev.0 dev "$held$old" "" "$next$old" ""
case_of "a bullet under a heading that is releasable already starts none" none dev "$next$old" "" "${next}- Fixed a word\n\n$old" ""
case_of "a heading whose tag exists starts none" none dev "$old" "" "$next$old" "" v1.1.0-dev.0
case_of "a stable heading starts none on the way into dev" none dev "$old" "" "$old" "$stable"
case_of "and starts its release on the way into prod" 1.0.0 prod "$old" "" "$old" "$stable"
case_of "a pull request that touches no changelog starts none" none dev "$old" "$stable" "$old" "$stable"
case_of "a remote that cannot be reached is an error, never a no" error dev "$old" "" "$next$old" ""

# A remote that never answers: git's ext transport runs a sleep in its place.
git -C "$dir/work" remote set-url origin "ext::sleep 30"
SECONDS=0
status=0
(cd "$dir/work" && GIT_ALLOW_PROTOCOL=ext PLAN_FETCH_LIMIT=0.5 BASE_REF=dev REPOSITORY=whuppi/demo bash "$here/starts_release.sh" > "$dir/out" 2> "$dir/err") || status=$?
[ "$status" != 0 ] && [ ! -s "$dir/out" ] || fail "a remote that never answers: exit $status, said '$(cat "$dir/out")'"
[ "$SECONDS" -lt 15 ] || fail "a remote that never answers was not left at PLAN_FETCH_LIMIT ($SECONDS s)"
echo "ok: a remote that never answers is left at PLAN_FETCH_LIMIT, and is never a no"

echo "starts_release_test: all cases pass"
