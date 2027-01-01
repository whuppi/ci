#!/usr/bin/env bash
# Checks that a Mac is the system the row claims, on a hosted or own Mac and inside the
# macOS machine.
#
# A row names the label of its runner on macOS (`label`), and the table of places
# (tool/support_matrix/data/places.json) says which macOS major, Xcode major and processor
# that label is. A row that runs on another system than it claims would judge the wrong
# one, so it is red before anything else runs, naming both. That catches a wrong line of
# the table, a wrong image, an own Mac on another macOS and a label GitHub moves. Only
# macOS is compared, and a label the table does not know is not. A machine of the table
# whose `xcode` is empty has no Xcode, so its Xcode is not compared.
#
# Input by environment:
#   ROW_LABEL      the label the row claims; empty for a row on another system
#   ROW_VIRTUAL_MAC   the machine of the table that runs the row in place of the label, or empty
# Overrides for the offline test (check_label_test.sh): PLACES_FILE, and stubs of uname,
# sw_vers and xcodebuild on PATH.
#
# Usage: check_label.sh
: "${ROW_SETUP_XCODE_LIMIT:=600}"   # seconds xcodebuild may take to say its version; its first call on a fresh machine is slow
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"

die() {
  echo "::error::row: $*" >&2
  exit 1
}

label="${ROW_LABEL:-}"
[ -n "$label" ] || exit 0  # passes: a row on another system claims no label to compare
[ "$(uname -s)" = Darwin ] || exit 0  # passes: only a Mac is compared; the machine's guest is one
places="${PLACES_FILE:-$here/../../tool/support_matrix/data/places.json}"
[ -f "$places" ] || die "the table of places $places is missing"
[ "$(jq -r --arg l "$label" '.claimed_os as $os | .labels[$l].os == $os' "$places")" = true ] || exit 0  # passes: a label the table does not know, or not of macOS

want_macos="$(jq -r --arg l "$label" '.labels[$l].version // ""' "$places")"
want_xcode="$(jq -r --arg l "$label" '.labels[$l].xcode // ""' "$places")"
want_cpu="$(jq -r --arg l "$label" '.labels[$l].cpu // ""' "$places")"

machine="${ROW_VIRTUAL_MAC:-}"
has_xcode=true
if [ -n "$machine" ] && [ "$(jq -r --arg m "$machine" '.machines[$m].xcode // "missing"' "$places")" = "" ]; then
  has_xcode=false
fi

found_macos="$(sw_vers -productVersion)"
found_macos="${found_macos%%.*}"
case "$(uname -m)" in
  arm64) found_cpu=arm64 ;;
  x86_64) found_cpu=x64 ;;
  *) found_cpu="$(uname -m)" ;;
esac
found_xcode=""
if [ "$has_xcode" = true ]; then
  said="$(bounded_out "$ROW_SETUP_XCODE_LIMIT" xcodebuild -version 2>&1)" || die "the row claims $label with Xcode $want_xcode, and this machine gives no Xcode: $said"
  found_xcode="$(sed -n 's/^Xcode \([0-9][0-9]*\).*/\1/p' <<< "$said")"
fi

claim="macOS $want_macos, Xcode $want_xcode, $want_cpu"
here_is="macOS $found_macos, Xcode ${found_xcode:-none}, $found_cpu"
where="this machine"
[ -z "$machine" ] || where="the machine $machine"
[ "$has_xcode" = true ] || claim="macOS $want_macos, $want_cpu"
[ "$has_xcode" = true ] || here_is="macOS $found_macos, $found_cpu; it has no Xcode"

if [ "$found_macos" != "$want_macos" ] || [ "$found_cpu" != "$want_cpu" ] ||
  { [ "$has_xcode" = true ] && [ "$found_xcode" != "$want_xcode" ]; }; then
  die "the row claims the system of $label ($claim), and $where is $here_is"
fi
echo "row: $where is the system of $label ($here_is)"
