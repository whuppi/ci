#!/usr/bin/env bash
# shellcheck shell=bash
# ────────────────────────────────────────────────────────────────────
# check_archive.sh — looks at the archive that pub would upload.
#
# pub writes the archive in place of the upload (--to-archive) and validates the
# package: an error of pub fails the check in pub's words, and its warnings are printed
# and decide nothing. The list of the files is then read from the archive itself.
#
# A package runs it as `make archive`, on a machine and in a row alike, through
# tool/ci_tool.sh at the release its workflows pin. The shared release.yml runs the
# same target on the stamped tree and uploads the very file it leaves in ARCHIVE_OUT.
#
# Two tables say what the archive holds: whuppi/ci's own (tool/archive.tsv beside this
# file) and the package's tool/archive.tsv. A row is kind<TAB>path<TAB>why; # starts a
# comment.
#   may   a file              the archive may hold that file, and no other of its folder
#   may   a folder, with its  the archive may hold all that is in it: the slash says that
#         slash (lib/)        the row allows more than one thing
#   must  a file              the archive holds it, such as a source a build hook
#                             compiles; it allows that file alone
#   size  a number of bytes   the compressed archive is no larger. One row, in the
#                             package's table, written by --write-size.
# A file that no row allows fails, by its name, or by its folder when nothing in there is
# allowed: that is how a new folder, or a draft beside a picture, leaks. A may row of the
# package that names nothing in the archive fails, and so does one that another row
# allows already. A default may row may match nothing.
#
# Env: DART         the SDK command (required), such as "fvm dart"
#      ARCHIVE_OUT  where to keep the archive once it passed; empty keeps none
#
# Usage: check_archive.sh [--write-size]    from the package root
#   --write-size  writes the size row: the measured bytes times 1.3. The reason a person
#                 wrote behind the measurement stays.
# ────────────────────────────────────────────────────────────────────
set -euo pipefail

: "${DART:?check_archive: DART must be set by the caller, e.g. fvm dart}"
write=false
case "$#:${1:-}" in
  0:) ;;
  1:--write-size) write=true ;;
  *) echo "usage: check_archive.sh [--write-size]" >&2; exit 2 ;;
esac

here="$(cd "$(dirname "$0")" && pwd)"
shared="$here/archive.tsv"
own=tool/archive.tsv
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
archive="$work/archive.tar.gz"
status=0

problem() {
  echo "::error::check_archive: $*" >&2
  status=1
}

read -r -a dart <<< "$DART"
if ! "${dart[@]}" pub publish --to-archive="$archive" > "$work/pub" 2>&1; then
  cat "$work/pub" >&2
  if grep -F 'option named "--to-archive"' "$work/pub" > /dev/null; then
    echo "::error::check_archive: the pub of '$DART' does not know --to-archive, which writes the archive to look at" >&2
  else
    echo "::error::check_archive: pub refuses the package" >&2
  fi
  exit 1
fi
cat "$work/pub"
[ -s "$archive" ] || { echo "::error::check_archive: pub wrote no archive" >&2; exit 1; }

# The files alone: a folder may be an entry of its own, with or without a slash.
tar -tzf "$archive" | awk '
  { sub(/^\.\//, ""); sub(/\/$/, ""); if ($0 != "") entry[$0] = 1 }
  END {
    for (e in entry) { n = split(e, part, "/"); at = ""; for (i = 1; i < n; i++) { at = at (i > 1 ? "/" : "") part[i]; folder[at] = 1 } }
    for (e in entry) if (!(e in folder)) print e
  }' | LC_ALL=C sort > "$work/files"
size="$(($(wc -c < "$archive")))"

if [ "$write" = true ]; then
  mkdir -p tool
  touch "$own"
  limit=$(((size * 13 + 9) / 10))
  awk -F '\t' -v OFS='\t' -v size="$size" -v limit="$limit" '
    $1 == "size" && !done {
      why = $3
      sub(/^[0-9]+ bytes measured, times 1[.]3(; )?/, "", why)
      print "size", limit, size " bytes measured, times 1.3" (why == "" ? "" : "; " why)
      done = 1
      next
    }
    { print }
    END { if (!done) print "size", limit, size " bytes measured, times 1.3" }
  ' "$own" > "$work/table"
  cp "$work/table" "$own"
  echo "check_archive: $own: size $limit, $size measured"
fi

# rows <table> <kind>: the paths of that kind.
rows() { awk -F '\t' -v kind="$2" '!/^#/ && $1 == kind { print $2 }' "$1"; }
# holds <file> <line>: whether the file has exactly that line.
holds() { grep -Fx -- "$2" "$1" > /dev/null; }
# inside <folder with its slash>: whether the archive has a file in it.
inside() { awk -v f="$1" 'index($0, f) == 1 { found = 1 } END { exit !found }' "$work/files"; }
# wider <path>: the folder of a may row that allows the path already, or nothing.
wider() {
  { rows "$shared" may; rows "$table" may; } | awk -v p="$1" '/\/$/ && $0 != p && index(p, $0) == 1 && !done { print; done = 1 }'
}

table="$own"
if [ ! -f "$own" ]; then
  table="$work/none"
  : > "$table"
fi

while IFS=$'\t' read -r kind path why; do
  case "$kind" in
    '' | '#'*) continue ;;
    may)
      by="$(wider "$path")"
      if holds <(rows "$shared" may) "$path"; then
        :  # said below: the shared table has it
      elif [ -n "$by" ]; then
        problem "$own: $path is allowed by $by already: take the row out"
      elif [ "$path" = "${path%/}" ] && inside "$path/"; then
        problem "$own: $path is a folder: write $path/ to allow all of it, or name its files"
      elif [ "$path" = "${path%/}" ]; then
        holds "$work/files" "$path" || problem "$own: $path names nothing in the archive: take the row out"
      else
        inside "$path" || problem "$own: $path names nothing in the archive: take the row out"
      fi
      ;;
    must) ;;  # judged with the shared table's own below
    size)
      case "$path" in '' | *[!0-9]*) problem "$own: a size is a whole number of bytes, not '$path'" ;; esac
      ;;
    *) problem "$own: the kind is may, must or size, not '$kind'"; continue ;;
  esac
  [ -n "$why" ] || problem "$own: '$path' has no reason"
  if [ "$kind" != size ] && holds <(rows "$shared" may; rows "$shared" must) "$path"; then
    problem "$own: $path is in whuppi/ci's own table too: take the row out"
  fi
done < "$table"

while IFS=$'\t' read -r kind path why; do
  [ "$kind" = must ] || continue
  holds "$work/files" "$path" || problem "$path is not in the archive: $why"
done < <(cat "$shared" "$table")

# Every file that no row allows, by its highest folder in which no file is allowed.
{ rows "$shared" may; rows "$table" may; rows "$shared" must; rows "$table" must; } > "$work/allowed"
while IFS= read -r entry; do
  problem "$entry is in the archive and in no table: add it to .pubignore, or to $own with its reason"
done < <(awk '
  NR == FNR { if (/\/$/) folder[$0] = 1; else file[$0] = 1; next }
  {
    ok = ($0 in file); n = split($0, part, "/"); at = ""
    for (i = 1; i < n; i++) { at = at part[i] "/"; if (at in folder) ok = 1 }
    if (!ok) { bad[++count] = $0; next }
    at = ""
    for (i = 1; i < n; i++) { at = at part[i] "/"; some[at] = 1 }
  }
  END {
    for (b = 1; b <= count; b++) {
      n = split(bad[b], part, "/"); at = ""; say = bad[b]
      for (i = 1; i < n; i++) { at = at part[i] "/"; if (!(at in some)) { say = at; break } }
      if (!(say in said)) print say
      said[say] = 1
    }
  }' "$work/allowed" "$work/files")

sizes="$(rows "$table" size)"
case "$(grep -c . <<< "$sizes" || true)" in
  0) problem "no size row in $own: run this check with --write-size" ;;
  1)
    case "$sizes" in
      *[!0-9]*) ;;  # refused above
      *)
        [ "$size" -le "$sizes" ] || problem "the archive has $size bytes, more than the $sizes of $own; find what grew, or run this check with --write-size"
        echo "check_archive: $size of $sizes bytes ($((size * 100 / (sizes > 0 ? sizes : 1)))%)"
        ;;
    esac
    ;;
  *) problem "$(grep -c . <<< "$sizes") size rows in $own; one says it" ;;
esac

[ "$status" -eq 0 ] || exit 1
if [ -n "${ARCHIVE_OUT:-}" ]; then
  mkdir -p "$(dirname "$ARCHIVE_OUT")"
  cp "$archive" "$ARCHIVE_OUT"
fi
echo "check_archive: OK, $(($(wc -l < "$work/files"))) files"
