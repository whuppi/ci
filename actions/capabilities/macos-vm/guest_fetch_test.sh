#!/usr/bin/env bash
# Tests of guest_fetch.sh: a fixture repository with a submodule, reached at the
# address of github.com through git's url rewrite, is fetched by a commit that is
# not its newest; the unread files go, the words after the folder run in the
# package folder, and a commit that is not there is red. Offline; needs git.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL="$dir/gitconfig"
git config --global user.name fixture
git config --global user.email fixture@example.invalid
git config --global protocol.file.allow always
git config --global uploadpack.allowReachableSHA1InWant true
git config --global url."file://$dir/hub/".insteadOf https://github.com/

# repository <name>: an empty repository under the hub.
repository() { git init -q "$dir/hub/$1"; }
commit() { git -C "$dir/hub/$1" add -A && git -C "$dir/hub/$1" commit -q -m "$2"; }

repository sub/lib
echo inside > "$dir/hub/sub/lib/inside.txt"
commit sub/lib one

repository owner/pkg
mkdir -p "$dir/hub/owner/pkg/tool"
echo 'notes.md' > "$dir/hub/owner/pkg/tool/unread.txt"
echo first > "$dir/hub/owner/pkg/code.txt"
echo words > "$dir/hub/owner/pkg/notes.md"
git -C "$dir/hub/owner/pkg" submodule add -q "file://$dir/hub/sub/lib" vendor/lib
commit owner/pkg one
wanted="$(git -C "$dir/hub/owner/pkg" rev-parse HEAD)"
echo second > "$dir/hub/owner/pkg/code.txt"
commit owner/pkg two

mkdir -p "$dir/package"
echo stale > "$dir/package/stale.txt"
bash "$here/guest_fetch.sh" owner/pkg "$wanted" "$dir/package" ci touch prepared > "$dir/out" 2>&1 ||
  fail "the fetch failed: $(cat "$dir/out")"
[ "$(cat "$dir/package/ci/code.txt")" = first ] || fail "not the commit asked for"
[ "$(cat "$dir/package/ci/vendor/lib/inside.txt")" = inside ] || fail "the submodule is not there"
[ ! -e "$dir/package/ci/notes.md" ] || fail "an unread file is still there"
[ -e "$dir/package/prepared" ] || fail "the words after the folder did not run in the package folder"
[ ! -e "$dir/package/stale.txt" ] || fail "the package folder kept what was in it"
grep -F "fetched: owner/pkg at $wanted in " "$dir/out" > /dev/null || fail "no line of the time: $(cat "$dir/out")"
ok "a commit is fetched with its submodule, the unread files go and the words run in the package folder"

bash "$here/guest_fetch.sh" owner/pkg "$wanted" "$dir/root" . > "$dir/out" 2>&1 || fail "the folder '.': $(cat "$dir/out")"
[ "$(cat "$dir/root/code.txt")" = first ] || fail "the folder '.' does not hold the tree"
ok "the folder '.' is the package folder itself"

if bash "$here/guest_fetch.sh" owner/pkg 0000000000000000000000000000000000000000 "$dir/none" . > "$dir/out" 2>&1; then
  fail "a commit that is not there passed"
fi
ok "a commit that is not there is red"

echo "guest_fetch_test: all cases pass"
