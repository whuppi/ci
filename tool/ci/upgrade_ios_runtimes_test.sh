#!/usr/bin/env bash
# Tests: tool/ci/upgrade.sh
# Proves, offline, `upgrade.sh check-ios-runtimes`: a copy of the script reads a
# small fake of Apple's index (a file:// address) against the real runtimes.txt.
#   in the table    every released iOS version of the index is a line: exit 0
#   not in it       a released version the table lacks is named, exit 1, in the
#                   words `ios-runtime <version> is in Apple's index and not in
#                   runtimes.txt`; a beta, a release candidate, a version below
#                   15, another platform and an excluded major are never named
#   withdrawn       a line of the table whose version the index no longer
#                   holds is named, exit 1
#   the index       one that cannot be fetched warns and exits 0; one with no
#                   iOS version in it fails
#   writes          nothing in the repository changes
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
table="$root/actions/capabilities/ios-simulator/runtimes.txt"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
repo="$dir/repo"
mkdir -p "$repo/tool/ci" "$repo/actions/capabilities/ios-simulator"
cp "$root/tool/versions.env" "$repo/tool/"
cp "$here/upgrade.sh" "$here/upgrade_lib.sh" "$here/lib.sh" "$repo/tool/ci/"
cp "$table" "$repo/actions/capabilities/ios-simulator/"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# index <file> <name|version>...: a fake index in Apple's layout, one tag to a
# line: each entry has its name, then simulatorVersion with the version, then
# the entry's own longer version.
index() {
  local file="$1" spec name version
  shift
  {
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0">\n<dict>\n\t<key>downloadables</key>\n\t<array>\n'
    for spec in "$@"; do
      name="${spec%%|*}"
      version="${spec#*|}"
      printf '\t\t<dict>\n\t\t\t<key>name</key>\n\t\t\t<string>%s</string>\n' "$name"
      printf '\t\t\t<key>simulatorVersion</key>\n\t\t\t<dict>\n\t\t\t\t<key>buildUpdate</key>\n\t\t\t\t<string>1A1</string>\n'
      printf '\t\t\t\t<key>version</key>\n\t\t\t\t<string>%s</string>\n\t\t\t</dict>\n' "$version"
      printf '\t\t\t<key>version</key>\n\t\t\t<string>%s.0.0</string>\n\t\t</dict>\n' "$version"
    done
    printf '\t</array>\n</dict>\n</plist>\n'
  } > "$file"
}

# run <index file>: sets $status; the output is in $dir/out and $dir/err.
run() {
  status=0
  env IOS_RUNTIME_INDEX_URL="file://$1" bash "$repo/tool/ci/upgrade.sh" check-ios-runtimes > "$dir/out" 2> "$dir/err" || status=$?
}

before="$(cd "$repo" && find . -type f -exec cksum {} + | sort)"

# --- every version is a line -------------------------------------------------

versions="$(awk -F'\t' '$0 !~ /^#/ && NF >= 3 { print $1 }' "$table")"
specs=()
for v in $versions; do specs+=("iOS $v Simulator Runtime|$v"); done
index "$dir/full.plist" ${specs[@]+"${specs[@]}"}
run "$dir/full.plist"
[ "$status" = 0 ] || { cat "$dir/err" >&2; fail "an index with only the table's versions exited $status"; }
[ ! -s "$dir/err" ] || fail "something was reported for a complete table: $(cat "$dir/err")"
ok "an index whose iOS versions are all lines of the table exits 0"

# --- a new version, and what is never named -----------------------------------

index "$dir/new.plist" ${specs[@]+"${specs[@]}"} \
  "iOS 99.1 Simulator Runtime|99.1" \
  "iOS 99.2 beta Simulator Runtime|99.2" \
  "iOS 99.3 Release Candidate Simulator Runtime|99.3" \
  "iOS 98.0 Simulator Runtime|98.0" \
  "iOS 15.0 Simulator Runtime|15.0" \
  "iOS 14.5 Simulator|14.5" \
  "tvOS 99.4 Simulator Runtime|99.4" \
  "iOS 99.1 Simulator Runtime|99.1"
# The table's own copy with a major no hosted Xcode runs.
{ cat "$table"; echo '# excluded major: 98'; } > "$repo/actions/capabilities/ios-simulator/runtimes.txt"
run "$dir/new.plist"
[ "$status" = 1 ] || fail "an index with a new iOS exited $status, expected 1"
grep -F -x "::error::ios-runtime 99.1 is in Apple's index and not in runtimes.txt" "$dir/err" > /dev/null || fail "the new version is not named: $(cat "$dir/err")"
[ "$(grep -c 'ios-runtime' "$dir/err")" = 1 ] || fail "something else was named, or the version twice: $(cat "$dir/err")"
ok "a released version the table lacks is named once and fails the run; a beta, a release candidate, iOS 14, tvOS, an excluded major and the excluded version 15.0 are not named"

# The excluded major is the table's own line: without it 98.0 is a finding.
cp "$table" "$repo/actions/capabilities/ios-simulator/runtimes.txt"
run "$dir/new.plist"
grep -F "ios-runtime 98.0 is in Apple's index and not in runtimes.txt" "$dir/err" > /dev/null || fail "98.0 is skipped without the excluded line: $(cat "$dir/err")"
ok "the excluded major comes from the table's '# excluded major:' line"

# The excluded version is the table's own line too: without it 15.0 is a finding.
grep -v '^# excluded version: 15.0$' "$table" > "$repo/actions/capabilities/ios-simulator/runtimes.txt"
run "$dir/new.plist"
grep -F "ios-runtime 15.0 is in Apple's index and not in runtimes.txt" "$dir/err" > /dev/null || fail "15.0 is skipped without the excluded line: $(cat "$dir/err")"
cp "$table" "$repo/actions/capabilities/ios-simulator/runtimes.txt"
ok "the excluded version comes from the table's '# excluded version:' line"

# --- a version Apple withdrew ---------------------------------------------------

first="$(sed -n 1p <<< "$versions")"
kept=()
for v in $versions; do [ "$v" = "$first" ] || kept+=("iOS $v Simulator Runtime|$v"); done
index "$dir/withdrawn.plist" "${kept[@]}"
run "$dir/withdrawn.plist"
[ "$status" = 1 ] || fail "an index without the table's $first exited $status, expected 1"
grep -F -x "::error::ios-runtime $first is in runtimes.txt and no longer in Apple's index" "$dir/err" > /dev/null || fail "the withdrawn version is not named: $(cat "$dir/err")"
[ "$(grep -c 'ios-runtime' "$dir/err")" = 1 ] || fail "something else was named: $(cat "$dir/err")"
ok "a line of the table whose version the index no longer holds is named once and fails the run"

# --- the index itself ---------------------------------------------------------

run "$dir/missing.plist"
[ "$status" = 1 ] || fail "an index that cannot be fetched exited $status, expected 1"
grep -F "::error::ios-runtime: Apple's index could not be fetched" "$dir/err" > /dev/null || fail "no error for an unreachable index: $(cat "$dir/err")"
index "$dir/none.plist" "tvOS 99.4 Simulator Runtime|99.4"
run "$dir/none.plist"
[ "$status" = 1 ] || fail "an index with no iOS version exited $status, expected 1"
grep -F "no iOS version could be read" "$dir/err" > /dev/null || fail "no error for an unreadable index: $(cat "$dir/err")"
ok "an index that cannot be fetched fails, and so does one with no iOS version"

after="$(cd "$repo" && find . -type f -exec cksum {} + | sort)"
[ "$before" = "$after" ] || fail "a file of the repository changed"
ok "nothing in the repository is written"

echo "upgrade_ios_runtimes_test: all cases pass"
