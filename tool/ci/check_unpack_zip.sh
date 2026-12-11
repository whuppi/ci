#!/usr/bin/env bash
# Checks that unpack_zip.sh unpacks a zip through Windows' own tar.exe.
#
# The check of the unzip-free path: it makes a zip of two files (with
# PowerShell's Compress-Archive on Windows, else with Python's zipfile), forces
# the tar path with UNPACK_ZIP_FORCE=tar, and demands that the whole zip comes
# out with both files right, that a single member comes out alone, and that the
# other member is not unpacked. `make check-unpack-zip` runs it. On a machine
# that is not Windows the forced path has no tar.exe to call and the check fails
# with unpack_zip.sh's own words; the offline test (unpack_zip_test.sh) proves
# the call with a fake Windows, and this check proves the real tar.exe.
# It fails with `::error::unpack-zip: <what was wanted and what was found>`.
#
# Overrides for the offline test (check_unpack_zip_test.sh); each default is what
# a runner uses, so nothing changes when they are unset:
#   CHECK_UNPACK_ZIP_SCRIPT   the unpacker to run (default unpack_zip.sh beside this file)
#
# Usage: check_unpack_zip.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="${CHECK_UNPACK_ZIP_SCRIPT:-$here/unpack_zip.sh}"

die() {
  echo "::error::unpack-zip: $*" >&2
  exit 1
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"

printf 'first\n' > one.txt
printf 'second\n' > two.txt
if command -v powershell > /dev/null 2>&1; then
  powershell -NoProfile -Command "Compress-Archive -Path one.txt,two.txt -DestinationPath a.zip"
else
  python3 -m zipfile -c a.zip one.txt two.txt
fi

UNPACK_ZIP_FORCE=tar bash "$script" a.zip out || die "unpacking the whole zip failed"
[ "$(cat out/one.txt 2> /dev/null)" = first ] || die "out/one.txt is not 'first'"
[ "$(cat out/two.txt 2> /dev/null)" = second ] || die "out/two.txt is not 'second'"

UNPACK_ZIP_FORCE=tar bash "$script" a.zip one-only one.txt || die "unpacking one member failed"
[ "$(cat one-only/one.txt 2> /dev/null)" = first ] || die "one-only/one.txt is not 'first'"
[ ! -e one-only/two.txt ] || die "one-only/two.txt was unpacked, only one.txt was asked for"
echo "tar.exe unpacked the whole zip and one member"
