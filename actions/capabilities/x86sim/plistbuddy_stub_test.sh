#!/usr/bin/env bash
# Tests: plistbuddy_stub.sh
# Proves plistbuddy_stub.sh offline, on property lists python3 writes in both forms.
# Cases: a key's value is printed from a binary and an XML list; a missing key, a key that
# holds a list and a file that is no list are errors; any other call is refused.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

python3 -I - "$dir" <<'EOF'
import plistlib, sys
values = {"CFBundleShortVersionString": "27.2", "Number": 7, "Flag": True, "List": [1]}
for name, form in (("binary", plistlib.FMT_BINARY), ("xml", plistlib.FMT_XML)):
    with open("%s/%s.plist" % (sys.argv[1], name), "wb") as out:
        plistlib.dump(values, out, fmt=form)
EOF
echo "not a list" > "$dir/other"

# run <expected exit> <args...>
run() {
  local want="$1" status=0
  shift
  bash "$here/plistbuddy_stub.sh" "$@" > "$dir/out" 2> "$dir/err" || status=$?
  [ "$status" = "$want" ] || { cat "$dir/err" >&2; fail "exit $status, expected $want for $*"; }
}

for form in binary xml; do
  run 0 -c "Print :CFBundleShortVersionString" "$dir/$form.plist"
  [ "$(cat "$dir/out")" = 27.2 ] || fail "$form: printed $(cat "$dir/out")"
done
run 0 -c "Print :Number" "$dir/xml.plist"
[ "$(cat "$dir/out")" = 7 ] || fail "a number"
run 0 -c "Print :Flag" "$dir/xml.plist"
[ "$(cat "$dir/out")" = true ] || fail "a flag"
ok "a key's value is printed, from a binary and an XML list"

run 1 -c "Print :Nothing" "$dir/xml.plist"
grep -F 'Does Not Exist' "$dir/err" > /dev/null || fail "the missing key is not named"
run 1 -c "Print :List" "$dir/xml.plist"
run 1 -c "Print :Number" "$dir/other"
run 1 -c "Print :Number" "$dir/none.plist"
ok "a missing key, a list and a file that is no list are errors"

run 64 -c "Set :Number 8" "$dir/xml.plist"
run 64 -c "Print :a:b" "$dir/xml.plist"
run 64 -c "Print" "$dir/xml.plist"
run 64 -x "$dir/xml.plist"
run 64 -c "Print :Number"
grep -F "no such call here" "$dir/err" > /dev/null || fail "the refusal does not name itself"
ok "any other call is refused"
echo "plistbuddy_stub_test: all cases pass"
