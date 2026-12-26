#!/usr/bin/env bash
# Proves drop_unread.sh offline in temporary git repositories: the listed files
# go, the others stay, a leading ! keeps a file, a name with a space goes, no
# list does nothing, and a folder that is no repository fails.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/drop_unread.sh"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# repo <name>: a new repository with the files of its folder, all added.
repo() {
  mkdir -p "$dir/$1"
  (cd "$dir/$1" && git init -q && git add -A)
}

# Files for the main case.
mkdir -p "$dir/main/docs" "$dir/main/lib" "$dir/main/tool"
echo a > "$dir/main/README.md"
echo a > "$dir/main/docs/a.md"
echo a > "$dir/main/lib/x.dart"
printf '# list\n*.md\ndocs/\n' > "$dir/main/tool/unread.txt"
(cd "$dir/main" && git init -q && git add -A)
out="$(cd "$dir/main" && bash "$script")"
[ ! -e "$dir/main/README.md" ] || fail "README.md was not removed"
[ ! -e "$dir/main/docs/a.md" ] || fail "docs/a.md was not removed"
[ -f "$dir/main/lib/x.dart" ] || fail "lib/x.dart was removed"
[ -f "$dir/main/tool/unread.txt" ] || fail "tool/unread.txt was removed"
grep -F "::notice::unread: removed 2 files no row reads" <<< "$out" > /dev/null || fail "no count notice: $out"
grep -F "::group::unread files" <<< "$out" > /dev/null || fail "no group: $out"
ok "the listed files go, the rest stay, and the notice counts them"

# No list: nothing is removed and nothing is printed.
repo none
echo a > "$dir/none/README.md"
(cd "$dir/none" && git add -A)
out="$(cd "$dir/none" && bash "$script")"
[ -f "$dir/none/README.md" ] || fail "a file was removed with no list"
[ -z "$out" ] || fail "a line was printed with no list: $out"
ok "no list removes nothing and prints nothing"

# A ! pattern re-includes a file the pattern above it removes.
mkdir -p "$dir/keep/tool"
echo a > "$dir/keep/keep.md"
echo a > "$dir/keep/other.md"
printf '*.md\n!keep.md\n' > "$dir/keep/tool/unread.txt"
(cd "$dir/keep" && git init -q && git add -A)
(cd "$dir/keep" && bash "$script" > /dev/null)
[ -f "$dir/keep/keep.md" ] || fail "a ! pattern did not keep keep.md"
[ ! -e "$dir/keep/other.md" ] || fail "other.md was not removed"
ok "a leading ! keeps the file the pattern above it removes"

# A name with a space is removed.
mkdir -p "$dir/space/tool"
echo a > "$dir/space/my notes.md"
printf '*.md\n' > "$dir/space/tool/unread.txt"
(cd "$dir/space" && git init -q && git add -A)
(cd "$dir/space" && bash "$script" > /dev/null)
[ ! -e "$dir/space/my notes.md" ] || fail "a name with a space was not removed"
ok "a name with a space is removed"

# A directory argument names the repository, whatever the working folder is.
mkdir -p "$dir/arg/tool"
echo a > "$dir/arg/README.md"
printf '*.md\n' > "$dir/arg/tool/unread.txt"
(cd "$dir/arg" && git init -q && git add -A)
(cd "$dir" && bash "$script" "$dir/arg" > /dev/null)
[ ! -e "$dir/arg/README.md" ] || fail "the directory argument was not used"
ok "a directory argument names the repository"

# A folder with a list that is no repository fails the step, and names it.
mkdir -p "$dir/plain/tool"
printf '*.md\n' > "$dir/plain/tool/unread.txt"
status=0
err="$(cd "$dir" && bash "$script" "$dir/plain" 2>&1 > /dev/null)" || status=$?
[ "$status" != 0 ] || fail "a folder that is no repository did not fail"
grep -F "::error::unread: $dir/plain holds tool/unread.txt but is not a git work tree" <<< "$err" > /dev/null || fail "no message naming the folder: $err"
ok "a folder with a list that is no repository fails the step, and is named"

# A row that reads the whole tree says unread: keep: nothing is removed, and it says so.
mkdir -p "$dir/keep/tool"
echo a > "$dir/keep/README.md"
printf '*.md\n' > "$dir/keep/tool/unread.txt"
(cd "$dir/keep" && git init -q && git add -A)
out="$(cd "$dir/keep" && ROW_UNREAD=keep bash "$script")"
[ -f "$dir/keep/README.md" ] || fail "a row that reads the whole tree lost README.md"
grep -F "::notice::unread: kept, this row reads the whole tree" <<< "$out" > /dev/null || fail "no kept notice: $out"
ok "unread: keep removes nothing and says so"

# An unknown value fails before anything is removed.
status=0
err="$(cd "$dir/keep" && ROW_UNREAD=maybe bash "$script" 2>&1 >/dev/null)" || status=$?
[ "$status" != 0 ] || fail "an unknown unread value did not fail"
[ -f "$dir/keep/README.md" ] || fail "an unknown value removed a file"
grep -F "not drop or keep" <<< "$err" > /dev/null || fail "no message for the unknown value: $err"
ok "an unknown unread value fails and removes nothing"

echo "drop_unread_test: all cases pass"
