#!/usr/bin/env bash
# Proves check_stamped_gates.sh offline: the canonical and the workspace are
# two trees of text files built in a temporary folder. Covers: every copy
# matching passes; a drifted copy fails with an ::error naming the file; a
# consumer that does not carry a gate is skipped; a manifest that is not there
# skips the whole check with a printed note; blank and comment lines of the
# manifest are skipped; two drifted files are both named in one run. Run by
# `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# pair <name> <canonical text> <workspace text>
pair() {
  printf '%s\n' "$2" > "$dir/ci/tool/$1"
  printf '%s\n' "$3" > "$dir/w/tool/$1"
}

check() {  # runs from $dir/w; the exit status lands in $status
  status=0
  (cd "$dir/w" && STAMPED_CI_DIR="$dir/ci" bash "$here/check_stamped_gates.sh") > "$dir/out" 2>&1 || status=$?
}

mkdir -p "$dir/w/tool" "$dir/ci/tool"

printf 'lint_shell.sh\n# a comment\n\nwords_guard.sh\n' > "$dir/ci/tool/stamped-files.txt"
pair lint_shell.sh same same
pair words_guard.sh same same
check
[ "$status" = 0 ] || fail "matching copies exited $status: $(cat "$dir/out")"
grep -F "✓ stamped gates match whuppi/ci" "$dir/out" > /dev/null || fail "no pass line: $(cat "$dir/out")"
ok "every copy matching passes, and blank and comment lines are skipped"

pair words_guard.sh same edited
check
[ "$status" = 1 ] || fail "a drift exited $status: $(cat "$dir/out")"
grep -F "::error file=tool/words_guard.sh::tool/words_guard.sh drifted from whuppi/ci" "$dir/out" > /dev/null || fail "no drift line: $(cat "$dir/out")"
n=$(grep -c "::error file=" "$dir/out")
[ "$n" = 1 ] || fail "the matching file was named too ($n): $(cat "$dir/out")"
ok "a drifted copy fails with an ::error naming only that file"

printf 'lint_shell.sh\nnot-carried.sh\n' > "$dir/ci/tool/stamped-files.txt"
printf 'canonical only\n' > "$dir/ci/tool/not-carried.sh"
check
[ "$status" = 0 ] || fail "an uncarried gate exited $status: $(cat "$dir/out")"
ok "a consumer that does not carry a gate is skipped"

rm "$dir/ci/tool/stamped-files.txt"
check
[ "$status" = 0 ] || fail "a missing manifest exited $status: $(cat "$dir/out")"
grep -F "no stamped-files manifest — skipping" "$dir/out" > /dev/null || fail "no skip line: $(cat "$dir/out")"
ok "no manifest skips the whole check"

printf '# only comments\n\n' > "$dir/ci/tool/stamped-files.txt"
check
[ "$status" = 0 ] || fail "an empty manifest exited $status: $(cat "$dir/out")"
ok "a manifest of comments and blanks passes"

printf 'a.sh\nb.sh\n' > "$dir/ci/tool/stamped-files.txt"
pair a.sh one two
pair b.sh three four
check
[ "$status" = 1 ] || fail "two drifts exited $status: $(cat "$dir/out")"
n=$(grep -c "::error file=" "$dir/out")
[ "$n" = 2 ] || fail "both drifts not named ($n): $(cat "$dir/out")"
ok "two drifted files are both named in one run"

echo "check_stamped_gates_test: all cases pass"
