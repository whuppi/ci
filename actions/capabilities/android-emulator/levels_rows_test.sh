#!/usr/bin/env bash
# Tests: image_tag.sh
# Fails when the generated rows of tool/support.yaml do not boot exactly the Android
# levels of levels.txt, each in the run its class says, on the image the table's own
# rule gives it.
#
# levels.txt is the one list of the levels the android-emulator capability accepts,
# and its class column is the class of the run that boots each. The rows are now the
# only thing that boots them, so the two must not part ways: a level with no row is
# never booted and the table says it works, a row for a level the table lacks fails
# in image_tag.sh at run time, and a level in the wrong class runs on a plain pull
# request or on none at all. Each case is named with the file to edit.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
workflows="$root/.github/workflows/self-check.yml"
table="$here/levels.txt"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

[ -f "$workflows" ] || fail "no $workflows to read the rows from"

# The rows between the markers, one line each.
lines="$(sed -n '/# support:begin matrix/,/# support:end matrix/p' "$workflows" | grep -F 'make: check-android-emulator')"
[ -n "$lines" ] || fail "no row runs make check-android-emulator: no level is booting"
# One line per row: <level><TAB><class>.
rows="$(printf '%s\n' "$lines" | sed -E 's/.*api-level: "([^"]+)".*class: ([a-z-]+).*/\1\t\2/')"

# One line per level of the table: <level><TAB><class>.
want="$(awk -F'\t' '$0 !~ /^#/ && NF >= 3 { print $1 "\t" $3 }' "$table")"
[ -n "$want" ] || fail "$table lists no level"

for side in want rows; do
  dup="$(printf '%s\n' "${!side}" | cut -f1 | sort | uniq -d)"
  [ -z "$dup" ] || fail "$side: a level is listed twice: $dup"
done

levels="$(printf '%s\n' "$want" | cut -f1 | LC_ALL=C sort)"
booted="$(printf '%s\n' "$rows" | cut -f1 | LC_ALL=C sort)"
miss="$(comm -23 <(printf '%s\n' "$levels") <(printf '%s\n' "$booted"))"
extra="$(comm -13 <(printf '%s\n' "$levels") <(printf '%s\n' "$booted"))"
[ -z "$miss" ] || fail "levels.txt has $(tr '\n' ' ' <<< "$miss")that no row boots; add them to worlds.android.factors.level.values of tool/support.yaml and run 'make support-write'"
[ -z "$extra" ] || fail "a row boots $(tr '\n' ' ' <<< "$extra")that levels.txt has no line for; add the line to levels.txt, or take the row out of tool/support.yaml"

wrong=""
while IFS=$'\t' read -r level class; do
  had="$(printf '%s\n' "$rows" | awk -F'\t' -v l="$level" '$1 == l { print $2 }')"
  [ "$had" = "$class" ] || wrong="$wrong
  API $level: the table says $class, the row says ${had:-nothing}"
done <<< "$want"
[ -z "$wrong" ] || fail "the rows put these levels in the wrong runs;$wrong

edit the class: key of the row in tool/support.yaml (a level is base on a plain run;
pair-wise needs a run that names its class), then run 'make support-write'"

tagged="$(printf '%s\n' "$rows" | grep -c 'android-emulator-image:' || true)"
[ "$tagged" = 0 ] || fail "$tagged level row(s) name an image tag; levels.txt gives every level the one its own tag has"
ok "the rows boot exactly the levels of levels.txt, each in its class, on the image the rule picks"

echo "levels_rows_test: all cases pass"
