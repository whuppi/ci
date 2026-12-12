#!/usr/bin/env bash
# Tests: list_parts.sh
# Fails when the parts of the iOS runtime table that list_parts.sh prints for
# macos-15 are not the parts the generated rows of tool/support.yaml boot.
#
# The rows are the machine's list of what runs: a part added to runtimes.txt
# without a row is a part no Mac boots, and a row for a part the table has no line
# for is a job that finds nothing to boot and ends green. Both are named here, with
# the file to edit. The base choice of the model's `part` factor carries no PART
# argument and boots part 1, so it is counted as part 1.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
workflows="$root/.github/workflows/self-check.yml"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

[ -f "$workflows" ] || fail "no $workflows to read the rows from"

printed="$(INPUTS_IMAGE=macos-15 bash "$here/list_parts.sh")"
case "$printed" in
  \[*\]) ;;
  *) fail "list_parts.sh printed '$printed', not a JSON array" ;;
esac
# The array's parts, one per line, in the order comm reads them.
want="$(tr -d '[]' <<< "$printed" | tr ',' '\n' | grep -v '^$' | LC_ALL=C sort -u)"
[ -n "$want" ] || fail "list_parts.sh printed no part for macos-15"

# The rows between the markers whose make target boots one part of the table. The
# base part names no argument, so a row without one is part 1.
rows="$(sed -n '/# support:begin matrix/,/# support:end matrix/p' "$workflows" | grep -F 'make: check-ios-parts')"
[ -n "$rows" ] || fail "no row runs make check-ios-parts: the parts of the table are booting nowhere"
got="$(printf '%s\n' "$rows" | sed -n 's/.*args: "PART=\([0-9][0-9]*\).*/\1/p')"
if grep -qvF 'args: "PART=' <<< "$rows"; then
  got="$(printf '1\n%s' "$got")"
fi
got="$(printf '%s\n' "$got" | grep -v '^$' | LC_ALL=C sort -u)"

missing="$(comm -23 <(printf '%s\n' "$want") <(printf '%s\n' "$got"))"
extra="$(comm -13 <(printf '%s\n' "$want") <(printf '%s\n' "$got"))"
[ -z "$missing" ] || fail "runtimes.txt has part(s)$(tr '\n' ' ' <<< "$missing")that no row boots; add them to worlds.parts.factors.part.values of tool/support.yaml and run 'make support-write'"
[ -z "$extra" ] || fail "a row boots part(s)$(tr '\n' ' ' <<< "$extra")that macos-15's table has no line for; take them out of tool/support.yaml, or add the lines to actions/capabilities/ios-simulator/runtimes.txt"

# One Mac walks several gigabytes of runtimes for a part, which is not a plain pull
# request's work: every part row belongs to a pair-wise run.
loose="$(printf '%s\n' "$rows" | grep -v 'class: pair-wise' || true)"
[ -z "$loose" ] || fail "a part row is not pair-wise: $loose"
ok "the rows boot exactly the parts list_parts.sh prints for macos-15, each in a pair-wise run"

echo "parts_rows_test: all cases pass"
