#!/usr/bin/env bash
# Proves lock_resolution.sh offline. Covers: two locks that differ only in their spec
# checksums and CocoaPods version print the same resolution; a different pod version, a
# different dependency or a different Podfile checksum prints a different one; a missing
# lock and a wrong call are usage errors. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# lock <file> <pod version> <dependency> <spec checksum> <podfile checksum> <cocoapods>
lock() {
  cat > "$1" <<EOF
PODS:
  - a ($2):
    - FlutterMacOS
  - FlutterMacOS (1.0.0)

DEPENDENCIES:
  - a (from \`$3\`)
  - FlutterMacOS (from \`Flutter/ephemeral\`)

SPEC CHECKSUMS:
  a: $4
  FlutterMacOS: c232990155153907050900a2e175c7773903ba4e

PODFILE CHECKSUM: $5

COCOAPODS: $6
EOF
}

same() { [ "$(bash "$here/lock_resolution.sh" "$1")" = "$(bash "$here/lock_resolution.sh" "$2")" ]; }

lock "$dir/committed" 0.0.1 plugins/a 3af0fddc podfile1 1.16.2

lock "$dir/other-machine" 0.0.1 plugins/a e9293194 podfile1 1.17.0
same "$dir/committed" "$dir/other-machine" || fail "locks that differ only in spec checksums and CocoaPods version resolve differently"
ok "spec checksums and the CocoaPods version are not part of the resolution"

lock "$dir/version" 0.0.2 plugins/a 3af0fddc podfile1 1.16.2
same "$dir/committed" "$dir/version" && fail "a different pod version resolves the same"
ok "a different pod version is a different resolution"

lock "$dir/dependency" 0.0.1 plugins/b 3af0fddc podfile1 1.16.2
same "$dir/committed" "$dir/dependency" && fail "a different dependency source resolves the same"
ok "a different dependency source is a different resolution"

lock "$dir/podfile" 0.0.1 plugins/a 3af0fddc podfile2 1.16.2
same "$dir/committed" "$dir/podfile" && fail "a different Podfile checksum resolves the same"
ok "a different Podfile is a different resolution"

bash "$here/lock_resolution.sh" "$dir/committed" | grep -F "SPEC CHECKSUMS" > /dev/null && fail "the spec checksums section is printed"
bash "$here/lock_resolution.sh" "$dir/committed" | grep -F "FlutterMacOS (1.0.0)" > /dev/null || fail "the pods are not printed"
ok "the pods are printed and the checksums are not"

status=0; bash "$here/lock_resolution.sh" "$dir/missing" 2> "$dir/err" || status=$?
[ "$status" = 2 ] || fail "a missing lock exited $status, expected 2"
status=0; bash "$here/lock_resolution.sh" 2> "$dir/err" || status=$?
[ "$status" = 2 ] || fail "no argument exited $status, expected 2"
ok "a missing lock and a wrong call are usage errors"

echo "lock_resolution_test: all cases pass"
