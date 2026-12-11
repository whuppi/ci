#!/usr/bin/env bash
# Proves check_firefox.sh offline, with stubs for Firefox and geckodriver.
#
# The check decides one thing: the two programs a machine has are the pinned
# ones. Covers: both pinned passes and prints both versions; another Firefox
# fails and names the pin and what ran; another geckodriver fails the same way;
# no FIREFOX_EXECUTABLE fails with what to do.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

printf 'FIREFOX_VERSION="150.0"\nGECKODRIVER_VERSION="0.40.0"\n' > "$dir/pins.env"
stub() {  # <file> <text it prints>
  printf '#!/usr/bin/env bash\necho "%s"\n' "$2" > "$1"
  chmod +x "$1"
}

# run <firefox text> <geckodriver text>: sets $status; output in $dir/out, $dir/err.
run() {
  stub "$dir/firefox" "$1"
  stub "$dir/geckodriver" "$2"
  status=0
  FIREFOX_EXECUTABLE="$dir/firefox" FIREFOX_GECKODRIVER="$dir/geckodriver" FIREFOX_PINS="$dir/pins.env" \
    bash "$here/check_firefox.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

run "Mozilla Firefox 150.0" "geckodriver 0.40.0 (abc 2026)"
[ "$status" = 0 ] || fail "both pinned exited $status: $(cat "$dir/err")"
grep -F "Mozilla Firefox 150.0" "$dir/out" > /dev/null && grep -F "geckodriver 0.40.0" "$dir/out" > /dev/null || fail "the versions are not printed: $(cat "$dir/out")"
ok "the pinned Firefox and geckodriver pass, and both versions are printed"

run "Mozilla Firefox 149.0" "geckodriver 0.40.0 (abc 2026)"
[ "$status" = 1 ] || fail "another Firefox exited $status, expected 1"
grep -F "::error::firefox: Firefox is not the pinned 150.0: Mozilla Firefox 149.0" "$dir/err" > /dev/null || fail "the error does not name the pin and what ran: $(cat "$dir/err")"
ok "another Firefox fails, naming the pin and what ran"

run "Mozilla Firefox 150.0" "geckodriver 0.39.0 (abc 2026)"
[ "$status" = 1 ] || fail "another geckodriver exited $status, expected 1"
grep -F "::error::firefox: geckodriver is not the pinned 0.40.0: geckodriver 0.39.0" "$dir/err" > /dev/null || fail "the error does not name the pin and what ran: $(cat "$dir/err")"
ok "another geckodriver fails, naming the pin and what ran"

status=0
FIREFOX_PINS="$dir/pins.env" bash "$here/check_firefox.sh" > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 1 ] || fail "no FIREFOX_EXECUTABLE exited $status, expected 1"
grep -F "FIREFOX_EXECUTABLE is not set" "$dir/err" > /dev/null || fail "no word of the missing variable: $(cat "$dir/err")"
ok "no FIREFOX_EXECUTABLE fails with what to do"

echo "check_firefox_test: all cases pass"
