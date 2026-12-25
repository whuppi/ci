#!/usr/bin/env bash
# Moves the README's link to the support page from one version's tag to another's.
#
# The support tool ends the README's support table with a link to
# docs/SUPPORT.md at the tag of the pubspec's version (`doc_link` of
# tool/support.yaml), so a README published at a version points at the page of
# that version. A release changes the pubspec's version in its tag's tree; this
# changes the link with it, to what the tool writes for the new version.
#
# Only a link of the form /blob/v<from>/ is changed, and a README with no such
# link is left as it is.
#
# Usage: stamp_doc_link.sh <from version> <to version> [README path]
set -euo pipefail

[ $# -eq 2 ] || [ $# -eq 3 ] || { echo "usage: $0 <from version> <to version> [README path]" >&2; exit 2; }
from="$1"
to="$2"
readme="${3:-README.md}"
[ -n "$from" ] && [ -n "$to" ] || { echo "stamp_doc_link: a version is empty" >&2; exit 2; }
[ -f "$readme" ] || exit 0  # passes: a repository with no README has no link to stamp

# The version is matched as plain text: a dot in it is a dot.
from_plain=$(printf '%s' "$from" | sed 's/[.[\*^$|]/\\&/g')
to_plain=$(printf '%s' "$to" | sed 's/[&|\\]/\\&/g')
sed "s|/blob/v${from_plain}/|/blob/v${to_plain}/|g" "$readme" > "$readme.link.tmp"
mv "$readme.link.tmp" "$readme"
