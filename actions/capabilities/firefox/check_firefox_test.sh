#!/usr/bin/env bash
# Proves check_firefox.sh offline, with stubs for Firefox and geckodriver.
#
# The check decides one thing: the two programs a machine has are the ones the
# row asked for, the pinned ones or a package's floor build. Covers: both
# pinned passes and prints both versions; another Firefox fails and names the
# pin and what ran; another geckodriver fails the same way; no
# FIREFOX_EXECUTABLE fails with what to do; a floor row passes on the floor's
# Firefox and geckodriver, fails on the pinned Firefox, takes the pinned
# geckodriver when the package pins none for its floor, and fails when the
# floor's pin is not the major asked for or its pin file is missing.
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

# run_floor <major> <pins text or "none"> <firefox text> <geckodriver text>: a floor row;
# the package's pin file holds the text. Sets $status; output in $dir/out, $dir/err.
run_floor() {
  stub "$dir/firefox" "$3"
  stub "$dir/geckodriver" "$4"
  if [ "$2" = none ]; then rm -f "$dir/floor-pins.env"; else printf '%s\n' "$2" > "$dir/floor-pins.env"; fi
  status=0
  FIREFOX_EXECUTABLE="$dir/firefox" FIREFOX_GECKODRIVER="$dir/geckodriver" FIREFOX_PINS="$dir/pins.env" \
    FIREFOX_FLOOR="$1" FIREFOX_FLOOR_PINS="$dir/floor-pins.env" \
    bash "$here/check_firefox.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

floor_pins='FIREFOX_FLOOR_VERSION="126.0"
GECKODRIVER_FLOOR_VERSION="0.35.0"'

run_floor 126 "$floor_pins" "Mozilla Firefox 126.0" "geckodriver 0.35.0 (abc 2024)"
[ "$status" = 0 ] || fail "the floor's Firefox and geckodriver exited $status: $(cat "$dir/err")"
ok "a floor row passes on the floor's Firefox and geckodriver"

run_floor 126 "$floor_pins" "Mozilla Firefox 150.0" "geckodriver 0.35.0 (abc 2024)"
[ "$status" = 1 ] || fail "the pinned Firefox on a floor row exited $status, expected 1"
grep -F "::error::firefox: Firefox is not the floor 126.0: Mozilla Firefox 150.0" "$dir/err" > /dev/null || fail "the error does not name the floor and what ran: $(cat "$dir/err")"
ok "a floor row fails when the pinned Firefox runs"

run_floor 126 "$floor_pins" "Mozilla Firefox 126.0" "geckodriver 0.40.0 (abc 2026)"
[ "$status" = 1 ] || fail "the pinned geckodriver beside a floor geckodriver pin exited $status, expected 1"
grep -F "::error::firefox: geckodriver is not the floor 0.35.0: geckodriver 0.40.0" "$dir/err" > /dev/null || fail "the error does not name the floor and what ran: $(cat "$dir/err")"
ok "a floor row fails when the pinned geckodriver runs although the package pins one for its floor"

run_floor 126 'FIREFOX_FLOOR_VERSION="126.0"' "Mozilla Firefox 126.0" "geckodriver 0.40.0 (abc 2026)"
[ "$status" = 0 ] || fail "a floor with no geckodriver pin exited $status: $(cat "$dir/err")"
ok "a floor with no geckodriver pin of its own takes the pinned geckodriver"

run_floor 126 'FIREFOX_FLOOR_VERSION="127.0"' "Mozilla Firefox 127.0" "geckodriver 0.40.0 (abc 2026)"
[ "$status" = 1 ] || fail "a floor pin of another major exited $status, expected 1"
grep -F "the row asks for floor 126, $dir/floor-pins.env pins FIREFOX_FLOOR_VERSION=127.0" "$dir/err" > /dev/null || fail "the error does not name the floor and the pin: $(cat "$dir/err")"
ok "a floor pin that is not the major asked for fails"

run_floor 126 none "Mozilla Firefox 126.0" "geckodriver 0.40.0 (abc 2026)"
[ "$status" = 1 ] || fail "a missing pin file exited $status, expected 1"
grep -F "the floor's pin file $dir/floor-pins.env cannot be read" "$dir/err" > /dev/null || fail "the error does not name the pin file: $(cat "$dir/err")"
ok "a missing floor pin file fails"

echo "check_firefox_test: all cases pass"
