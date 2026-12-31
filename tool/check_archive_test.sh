#!/usr/bin/env bash
# Tests: tool/check_archive.sh
# Offline: a stub `dart` packs a prepared folder where pub would write the archive.
# Covers: a clean archive; an entry no table holds; a missing file of a source build; the size
# and its writer; a stale row, a row two tables hold, a row that is no row; pub's own
# refusal; an SDK without the option; and the archive that is kept for the upload.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }

cat > "$dir/dart" <<'STUB'
#!/usr/bin/env bash
[ "$1 $2" = "pub publish" ] || { echo "stub: $*" >&2; exit 64; }
case "${PUB:-ok}" in
  old) echo 'Could not find an option named "--to-archive".' >&2; exit 64 ;;
  refuses) echo "You must have a LICENSE file in the root directory." >&2; exit 65 ;;
  silent) exit 0 ;;
esac
echo "* Please add a homepage."
tar -czf "${3#--to-archive=}" -C "$FILES" $(cd "$FILES" && echo *)
STUB
chmod +x "$dir/dart"

# package <extra files...>: a package whose archive holds the usual files and these.
package() {
  rm -rf "${dir:?}/files" "${dir:?}/pkg"
  mkdir -p "$dir/files" "$dir/pkg/tool"
  local f
  for f in pubspec.yaml README.md CHANGELOG.md LICENSE lib/a.dart "$@"; do
    mkdir -p "$dir/files/$(dirname "$f")"
    echo "$f" > "$dir/files/$f"
  done
  table "$(row size 100000 "1 bytes measured, times 1.3")"
}
row() { printf '%s\t%s\t%s' "$1" "$2" "$3"; }
table() { printf '# the table\n' > "$dir/pkg/tool/archive.tsv"; printf '%s\n' "$@" >> "$dir/pkg/tool/archive.tsv"; }
# check <name> <expected exit> <expected text, or -> [VAR=value...] [-- <arguments>]
check() {
  local name="$1" want="$2" text="$3" got=0
  shift 3
  local -a vars=() args=()
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do vars+=("$1"); shift; done
  [ "$#" -eq 0 ] || { shift; args=("$@"); }
  (cd "$dir/pkg" && env DART="$dir/dart" FILES="$dir/files" ${vars[@]+"${vars[@]}"} bash "$here/check_archive.sh" ${args[@]+"${args[@]}"}) > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || fail "$name: exit $got, expected $want: $(cat "$dir/out")"
  [ "$text" = - ] || grep -F -- "$text" "$dir/out" > /dev/null || fail "$name: no '$text' in: $(cat "$dir/out")"
  echo "ok: $name"
}
big="$(row size 100000 why)"

package
check "a clean archive passes, and pub's warnings decide nothing" 0 "check_archive: OK, 5 files"
check "and the check says what share of the size it takes" 0 "of 100000 bytes"

package tool/secret.txt CONTRIBUTING.md
check "an entry that no table holds" 1 "::error::check_archive: CONTRIBUTING.md is in the archive and in no table: add it to .pubignore, or to tool/archive.tsv with its reason"
grep -F "tool/ is in the archive and in no table" "$dir/out" > /dev/null || fail "the second one is not named too, as the folder it is: $(cat "$dir/out")"
table "$big" "$(row may tool/ "the build reads it")" "$(row may CONTRIBUTING.md "a reader wants it")"
check "each with its reason passes" 0 -

# A row for one file lets no other file of its folder through.
package assets/banner.webp assets/raw/banner.psd assets/raw/draft.psd assets/secret.txt
for kind in may must; do
  table "$big" "$(row "$kind" assets/banner.webp "the banner")"
  check "a file beside the one a $kind row names" 1 "::error::check_archive: assets/secret.txt is in the archive and in no table"
  grep -F "check_archive: assets/raw/ is in the archive and in no table" "$dir/out" > /dev/null || fail "a folder in which no file is allowed is not named once, as a folder: $(cat "$dir/out")"
  if grep -F "draft.psd" "$dir/out" > /dev/null; then fail "each file of that folder is named: $(cat "$dir/out")"; fi
done
table "$big" "$(row may assets/banner.webp "the banner")" "$(row may assets/raw/ "the sources")" "$(row may assets/secret.txt "no secret")"
check "a file, a folder below the root and another file, each with its row" 0 -
table "$big" "$(row may assets/ "the pictures")"
check "a row that names the folder allows all of it" 0 -
table "$big" "$(row may assets "the pictures")"
check "a folder is named with its slash, so that a row says how much it allows" 1 "::error::check_archive: tool/archive.tsv: assets is a folder: write assets/ to allow all of it, or name its files"
table "$big" "$(row may assets/ "the pictures")" "$(row may assets/banner.webp "the banner")"
check "a row for what a folder's row allows already" 1 "tool/archive.tsv: assets/banner.webp is allowed by assets/ already: take the row out"
table "$big" "$(row may assets/ "the pictures")" "$(row must assets/banner.webp "the page shows it")"
check "a file that must be there is no such row" 0 -

package vendor/engine/Cargo.toml vendor/engine/lib.rs
sources="$(row may vendor/ "the engine is built from it")"
table "$big" "$sources" "$(row must vendor/engine/Cargo.toml "the hook builds it")"
check "a file at any depth that must be there" 0 -
table "$big" "$sources" "$(row must vendor/engine/Cargo.toml "the hook builds it")" "$(row must vendor/engine/build.rs "the hook builds it")"
check "and is not" 1 "::error::check_archive: vendor/engine/build.rs is not in the archive: the hook builds it"
for path in vendor/engine vendor/engine/; do
  table "$big" "$sources" "$(row must "$path" "a folder")"
  check "a folder is no file that must be there ($path)" 1 "$path is not in the archive"
done
package
rm "$dir/files/LICENSE"
check "the shared table's own files must be there" 1 "LICENSE is not in the archive"

package
table "$(row size 10 "too small")"
check "an archive over its size" 1 "more than the 10 of tool/archive.tsv"
check "the writer measures it, times 1.3" 0 "tool/archive.tsv: size" -- --write-size
measured="$(sed -n 's/^size\t[0-9]*\t\([0-9]*\) bytes measured, times 1.3; too small$/\1/p' "$dir/pkg/tool/archive.tsv")"
[ -n "$measured" ] || fail "the reason a person wrote is not kept: $(cat "$dir/pkg/tool/archive.tsv")"
grep -F "$(printf 'size\t%s\t' $(((measured * 13 + 9) / 10)))" "$dir/pkg/tool/archive.tsv" > /dev/null || fail "not times 1.3: $(cat "$dir/pkg/tool/archive.tsv")"
grep -Fx '# the table' "$dir/pkg/tool/archive.tsv" > /dev/null || fail "the writer lost a comment"
cp "$dir/pkg/tool/archive.tsv" "$dir/once"
check "and passes from then on" 0 -
check "a second write changes nothing" 0 - -- --write-size
cmp -s "$dir/once" "$dir/pkg/tool/archive.tsv" || fail "the second write changed the table: $(diff "$dir/once" "$dir/pkg/tool/archive.tsv")"
rm -r "$dir/pkg/tool"
check "a package with no table is told to write one" 1 "no size row in tool/archive.tsv"
check "which the writer does" 0 - -- --write-size
check "and it passes" 0 -
table "$big" "$big"
check "two sizes" 1 "2 size rows"
table "$(row size 1.5MB why)"
check "a size that is no whole number" 1 "a size is a whole number of bytes, not '1.5MB'"

package
for path in assets/ assets assets/banner.webp; do
  table "$big" "$(row may "$path" "the banner")"
  check "a row that names nothing in the archive ($path)" 1 "tool/archive.tsv: $path names nothing in the archive: take the row out"
done
table "$big" "$(row may lib/ "the library")"
check "a row that whuppi/ci's table holds too" 1 "tool/archive.tsv: lib/ is in whuppi/ci's own table too: take the row out"
table "$big" "$(row may lib/a.dart why)"
check "a row for what whuppi/ci's table allows already" 1 "tool/archive.tsv: lib/a.dart is allowed by lib/ already: take the row out"
table "$big" "$(row allow x why)"
check "a kind that does not exist" 1 "the kind is may, must or size, not 'allow'"
table "$big" "$(printf 'may\ttool')"
check "a row without its reason" 1 "'tool' has no reason"

package
check "what pub refuses is refused, in pub's words" 1 "You must have a LICENSE file" PUB=refuses
check "an SDK without the option is named" 1 "does not know --to-archive" PUB=old
check "a pub that writes nothing is no pass" 1 "wrote no archive" PUB=silent
check "no SDK named" 1 "DART must be set" DART=

check "the archive is kept where the release wants it, from the package root" 0 - ARCHIVE_OUT=build/pub/archive.tar.gz
tar -tzf "$dir/pkg/build/pub/archive.tar.gz" > /dev/null || fail "no archive was kept"
package stray.txt
check "a refused archive is not kept" 1 stray.txt ARCHIVE_OUT=kept.tar.gz
[ ! -e "$dir/pkg/kept.tar.gz" ] || fail "a refused archive was left for the upload"
check "an unknown argument" 2 "usage:" -- --fix

echo "check_archive_test: all cases pass"
