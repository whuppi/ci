#!/usr/bin/env bash
# Proves bump_flutter_sdk.sh offline: the release index is a fixture file and
# the repository is a throwaway git repo with .fvmrc files at the root, in a
# subpackage, and under vendor/. Covers: a newer stable rewrites every
# .fvmrc outside vendor; the pin already current changes nothing and ends
# well; an index that cannot be read says current and ends well; a version
# that is not a plain number fails before any file is touched; a .fvmrc with
# no flutter key says current; the .bak files are gone afterwards. Run by
# `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# index <hash> <version>: a releases_linux.json shape
index() {
  jq -n --arg h "$1" --arg v "$2" \
    '{current_release: {stable: $h}, releases: [{hash: $h, version: $v}, {hash: "other", version: "0.0.1"}]}' \
    > "$dir/index.json"
}

repo=$(mktemp -d)
trap 'rm -rf "$dir" "$repo"' EXIT
mkdir -p "$repo/sub" "$repo/vendor/dep"
printf '{\n  "flutter": "3.24.0",\n  "dart": "3.5.0"\n}\n' > "$repo/.fvmrc"
printf '{\n  "flutter": "3.24.0"\n}\n' > "$repo/sub/.fvmrc"
printf '{\n  "flutter": "1.1.1"\n}\n' > "$repo/vendor/dep/.fvmrc"
(
  cd "$repo" && git init -q && git add -A &&
    git -c user.name=t -c user.email=t@example.invalid commit -q -m init
)

run() {  # status in $status, output in $dir/out
  status=0
  (cd "$repo" && RELEASES_FILE="$dir/index.json" bash "$here/bump_flutter_sdk.sh") > "$dir/out" 2>&1 || status=$?
}

index h1 3.35.0
run
[ "$status" = 0 ] || fail "a bump exited $status: $(cat "$dir/out")"
grep -F '"flutter": "3.35.0"' "$repo/.fvmrc" > /dev/null || fail "root not bumped: $(cat "$repo/.fvmrc")"
grep -F '"flutter": "3.35.0"' "$repo/sub/.fvmrc" > /dev/null || fail "sub not bumped: $(cat "$repo/sub/.fvmrc")"
grep -F '"flutter": "1.1.1"' "$repo/vendor/dep/.fvmrc" > /dev/null || fail "vendor was touched: $(cat "$repo/vendor/dep/.fvmrc")"
grep -F '"dart": "3.5.0"' "$repo/.fvmrc" > /dev/null || fail "the dart line moved: $(cat "$repo/.fvmrc")"
[ ! -e "$repo/.fvmrc.bak" ] || fail "a .bak file survived"
ok "a newer stable rewrites every .fvmrc outside vendor and keeps the other keys"

run
[ "$status" = 0 ] || fail "already-current exited $status"
grep -F "Flutter SDK already current (3.35.0)." "$dir/out" > /dev/null || fail "no word: $(cat "$dir/out")"
ok "the pin already current changes nothing and ends well"

status=0
(cd "$repo" && RELEASES_URL="file://$dir/none.json" bash "$here/bump_flutter_sdk.sh") > "$dir/out" 2>&1 || status=$?
[ "$status" = 0 ] || fail "an unreadable index exited $status"
grep -F "Flutter SDK already current" "$dir/out" > /dev/null || fail "no word: $(cat "$dir/out")"
ok "an index that cannot be read says current and ends well"

index h2 '3.36.0` rm -rf /'
run
[ "$status" = 1 ] || fail "a crafted version exited $status"
grep -F "implausible flutter version" "$dir/out" > /dev/null || fail "no message: $(cat "$dir/out")"
grep -F '"flutter": "3.35.0"' "$repo/.fvmrc" > /dev/null || fail "the crafted version reached a file: $(cat "$repo/.fvmrc")"
ok "a version that is not a plain number fails before any file is touched"

printf '{"dart": "3.5.0"}\n' > "$repo/.fvmrc"
index h3 3.36.0
run
[ "$status" = 0 ] || fail "no flutter key exited $status: $(cat "$dir/out")"
grep -F "Flutter SDK already current ()." "$dir/out" > /dev/null || fail "no word: $(cat "$dir/out")"
ok "a .fvmrc with no flutter key says current"

echo "bump_flutter_sdk_test: all cases pass"
