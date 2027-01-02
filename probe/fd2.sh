#!/usr/bin/env bash
# Probe only: what descriptor 2 points at, on this bash, in a script that starts with it
# closed, after each step tool/ci/guard_lib.sh takes; then the real library, read so.
# fd2.sh <ci checkout>
set -uo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "probe: refusing to run outside a GitHub runner (GITHUB_ACTIONS)" >&2; exit 1; }
ci="$(cd "$1" && pwd)"
out="$(mktemp -d)"

cat > "$out/steps.sh" <<'STEPS'
# table <label>: every descriptor of this shell, written by a child to a file of its own.
table() {
  n=$((n + 1))
  ls -l "/proc/$$/fd" > "$OUT/table-$n" 2> /dev/null
  { echo "== $1"; sed -n 's/.* \([0-9]*\) -> /  \1 -> /p' "$OUT/table-$n"; } >> "$OUT/report"
}
n=0
[ -e /proc/$$/fd/2 ] && echo "at the first line 2 is open" >> "$OUT/report" || echo "at the first line 2 is closed" >> "$OUT/report"
table "at the start"
source "$OUT/empty.sh"
table "after reading a file"
exec 9>&1
table "after exec 9>&1"
exec 9>&-
{ exec 9>&1; } 2> /dev/null
table "after { exec 9>&1; } 2> /dev/null"
x="$(echo hi)"
table "after a command substitution"
x="$(stat -L -c %i /dev/fd/9 2> /dev/null || true)"
table "after a substitution with 2> /dev/null"
if { exec 9>&2; }; then echo "exec 9>&2 succeeded" >> "$OUT/report"; else echo "exec 9>&2 failed" >> "$OUT/report"; fi
table "after exec 9>&2"
STEPS
: > "$out/empty.sh"

cat > "$out/real.sh" <<'REAL'
[ -e /proc/$$/fd/2 ] && echo "real: at the first line 2 is open" >> "$OUT/report" || echo "real: at the first line 2 is closed" >> "$OUT/report"
source "$CI/tool/ci/guard_lib.sh"
ls -l "/proc/$$/fd" > "$OUT/table-real" 2> /dev/null
{ echo "== the library was read: _guard_out=$_guard_out _guard_err=$_guard_err"; sed -n 's/.* \([0-9]*\) -> /  \1 -> /p' "$OUT/table-real"; } >> "$OUT/report"
REAL

echo "bash $BASH_VERSION"
bash --version | sed -n 1p
: > "$out/report"
OUT="$out" bash "$out/steps.sh" 2>&-
echo "steps ended with $?"
OUT="$out" CI="$ci" bash "$out/real.sh" 2>&-
echo "the real library's script ended with $?"
cat "$out/report"
