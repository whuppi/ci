#!/usr/bin/env bash
# Proves check_chrome.sh offline, with stubs for Chrome, ChromeDriver and PowerShell.
#
# The check decides one thing: the two programs a machine has are the ones the
# row asked for, the pinned ones or a package's floor build. Covers: both
# pinned passes and prints both versions; the runner image's own Chrome fails;
# another Chrome fails and names the pin and what ran; another ChromeDriver
# fails the same way; Linux finds google-chrome on the path when no
# CHROME_EXECUTABLE is set and macOS fails with what to do; Windows reads the
# version of the file; a floor row passes on the floor's two programs, fails on
# the pinned Chrome, and fails when the floor's pin is not the major asked for
# or its pin file is missing; a floor with CHROME_FLOOR_POSITION expects
# Chromium's name in place of Chrome for Testing's.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

printf 'CHROME_VERSION="158.0.8127.107"\n' > "$dir/pins.env"
stub() {  # <file> <text it prints>
  printf '#!/usr/bin/env bash\necho "%s"\n' "$2" > "$1"
  chmod +x "$1"
}
# The Windows stubs: cygpath hands the path back; PowerShell prints the file's
# product name and version with the carriage return it prints on Windows.
printf '#!/usr/bin/env bash\necho "${@: -1}"\n' > "$dir/bin/cygpath"
cat > "$dir/powershell" <<'STUB'
#!/usr/bin/env bash
case "$CHROME_FILE" in
  */dart-chrome) printf '%s\r\n' "$STUB_DART_VERSION" ;;
  *) printf '%s\r\n' "$STUB_FILE_VERSION" ;;
esac
STUB
chmod +x "$dir/bin/cygpath" "$dir/powershell"

# run <system> <chrome text> <chromedriver text> [floor major]: sets $status; output in
# $dir/out, $dir/err. Chrome is the stub at CHROME_EXECUTABLE; STUB_FILE_VERSION is
# the product name and version a Windows Chrome's file carries.
run() {
  stub "$dir/chrome" "$2"
  stub "$dir/dart-chrome" "${DART_CHROME:-$2}"
  stub "$dir/chromedriver" "$3"
  STUB_FILE_VERSION="${2% }"
  status=0
  PATH="$dir/bin:$PATH" CHROME_SYSTEM="$1" CHROME_EXECUTABLE="$dir/chrome" CHROME_DART_PATH="$dir/dart-chrome" CHROME_DRIVER="$dir/chromedriver" \
    CHROME_PINS="$dir/pins.env" CHROME_POWERSHELL="$dir/powershell" CHROME_FLOOR="${4:-}" \
    CHROME_FLOOR_PINS="$dir/floor-pins.env" STUB_FILE_VERSION="$STUB_FILE_VERSION" STUB_DART_VERSION="${DART_CHROME:-$2}" \
    bash "$here/check_chrome.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

pinned_chrome="Google Chrome for Testing 158.0.8127.107 "
pinned_driver="ChromeDriver 158.0.8127.107 (abc123)"

run linux "$pinned_chrome" "$pinned_driver"
[ "$status" = 0 ] || fail "both pinned exited $status: $(cat "$dir/err")"
grep -F "Google Chrome for Testing 158.0.8127.107" "$dir/out" > /dev/null && grep -F "ChromeDriver 158.0.8127.107" "$dir/out" > /dev/null || fail "the versions are not printed: $(cat "$dir/out")"
ok "the pinned Chrome and ChromeDriver pass, and both versions are printed"

for system in linux macos windows; do
  DART_CHROME="Google Chrome 130.0.6723.58 " run "$system" "$pinned_chrome" "$pinned_driver"
  [ "$status" = 1 ] || fail "$system: the machine's own Chrome at dart test's path exited $status, expected 1"
  grep -F "Chrome at $dir/dart-chrome is not the pinned Chrome for Testing 158.0.8127.107: Google Chrome 130.0.6723.58" "$dir/err" > /dev/null || fail "$system: the error does not name the path: $(cat "$dir/err")"
done
ok "another Chrome at the path dart test falls back to fails, on each system, naming the path"

run linux "Google Chrome 130.0.6723.58 " "$pinned_driver"
[ "$status" = 1 ] || fail "the image's own Chrome exited $status, expected 1"
grep -F "::error::chrome: Chrome is not the pinned Chrome for Testing 158.0.8127.107: Google Chrome 130.0.6723.58" "$dir/err" > /dev/null || fail "the error does not name the pin and what ran: $(cat "$dir/err")"
ok "the runner image's own Chrome fails"

run linux "Google Chrome for Testing 157.0.8100.1 " "$pinned_driver"
[ "$status" = 1 ] || fail "another Chrome exited $status, expected 1"
grep -F "Chrome is not the pinned Chrome for Testing 158.0.8127.107: Google Chrome for Testing 157.0.8100.1" "$dir/err" > /dev/null || fail "the error does not name the pin and what ran: $(cat "$dir/err")"
ok "another Chrome for Testing fails, naming the pin and what ran"

run linux "$pinned_chrome" "ChromeDriver 157.0.8100.1 (abc123)"
[ "$status" = 1 ] || fail "another ChromeDriver exited $status, expected 1"
grep -F "::error::chrome: ChromeDriver is not the pinned 158.0.8127.107: ChromeDriver 157.0.8100.1" "$dir/err" > /dev/null || fail "the error does not name the pin and what ran: $(cat "$dir/err")"
ok "another ChromeDriver fails, naming the pin and what ran"

run macos "$pinned_chrome" "$pinned_driver"
[ "$status" = 0 ] || fail "macOS pinned exited $status: $(cat "$dir/err")"
status=0
CHROME_SYSTEM=macos CHROME_PINS="$dir/pins.env" bash "$here/check_chrome.sh" > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 1 ] || fail "macOS with no CHROME_EXECUTABLE exited $status, expected 1"
grep -F "CHROME_EXECUTABLE is not set" "$dir/err" > /dev/null || fail "no word of the missing variable: $(cat "$dir/err")"
ok "macOS passes, and fails with what to do when CHROME_EXECUTABLE is not set"

stub "$dir/bin/google-chrome" "$pinned_chrome"
stub "$dir/bin/chromedriver" "$pinned_driver"
status=0
PATH="$dir/bin:$PATH" CHROME_SYSTEM=linux CHROME_PINS="$dir/pins.env" bash "$here/check_chrome.sh" > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 0 ] || fail "Linux with no CHROME_EXECUTABLE exited $status: $(cat "$dir/err")"
ok "Linux with no CHROME_EXECUTABLE asks google-chrome and chromedriver on the path"

run windows "Google Chrome for Testing 158.0.8127.107" "$pinned_driver"
[ "$status" = 0 ] || fail "Windows pinned exited $status: $(cat "$dir/err")"
grep -F "Google Chrome for Testing 158.0.8127.107" "$dir/out" > /dev/null || fail "the file's version is not printed: $(cat "$dir/out")"
run windows "Google Chrome for Testing 157.0.8100.1" "$pinned_driver"
[ "$status" = 1 ] || fail "Windows with another file version exited $status, expected 1"
grep -F "Chrome is not the pinned Chrome for Testing 158.0.8127.107" "$dir/err" > /dev/null || fail "the error does not name the pin: $(cat "$dir/err")"
ok "Windows reads the version of the file, and another version fails"

printf 'CHROME_FLOOR_VERSION="115.0.5790.170"\n' > "$dir/floor-pins.env"
run linux "Google Chrome for Testing 115.0.5790.170 " "ChromeDriver 115.0.5790.170 (abc123)" 115
[ "$status" = 0 ] || fail "the floor's programs exited $status: $(cat "$dir/err")"
ok "a floor row passes on the floor's Chrome and ChromeDriver"

run linux "$pinned_chrome" "ChromeDriver 115.0.5790.170 (abc123)" 115
[ "$status" = 1 ] || fail "the pinned Chrome on a floor row exited $status, expected 1"
grep -F "::error::chrome: Chrome is not the floor Chrome for Testing 115.0.5790.170: Google Chrome for Testing 158.0.8127.107" "$dir/err" > /dev/null || fail "the error does not name the floor and what ran: $(cat "$dir/err")"
run linux "Google Chrome for Testing 115.0.5790.170 " "$pinned_driver" 115
[ "$status" = 1 ] || fail "the pinned ChromeDriver on a floor row exited $status, expected 1"
grep -F "ChromeDriver is not the floor 115.0.5790.170: ChromeDriver 158.0.8127.107" "$dir/err" > /dev/null || fail "the error does not name the floor and what ran: $(cat "$dir/err")"
ok "a floor row fails when the pinned Chrome or the pinned ChromeDriver runs"

printf 'CHROME_FLOOR_VERSION="116.0.5845.96"\n' > "$dir/floor-pins.env"
run linux "Google Chrome for Testing 116.0.5845.96 " "ChromeDriver 116.0.5845.96 (abc123)" 115
[ "$status" = 1 ] || fail "a floor pin of another major exited $status, expected 1"
grep -F "the row asks for floor 115, $dir/floor-pins.env pins CHROME_FLOOR_VERSION=116.0.5845.96" "$dir/err" > /dev/null || fail "the error does not name the floor and the pin: $(cat "$dir/err")"
ok "a floor pin that is not the major asked for fails"

printf 'CHROME_FLOOR_VERSION="92.0.4515.0"\nCHROME_FLOOR_POSITION="885264"\n' > "$dir/floor-pins.env"
snap_driver="ChromeDriver 92.0.4515.0 (abc-refs/heads/master@{#885264})"
run linux "Chromium 92.0.4515.0 " "$snap_driver" 92
[ "$status" = 0 ] || fail "the snapshot floor's programs exited $status: $(cat "$dir/err")"
ok "a floor with a position passes on Chromium and its ChromeDriver"

run windows "Chromium 92.0.4515.0" "$snap_driver" 92
[ "$status" = 0 ] || fail "a Windows snapshot floor exited $status: $(cat "$dir/err")"
run windows "Google Chrome for Testing 92.0.4515.0" "$snap_driver" 92
[ "$status" = 1 ] || fail "a Windows file named Chrome for Testing on a snapshot floor exited $status, expected 1"
ok "Windows reads the file's product name: Chromium passes a snapshot floor, Chrome for Testing does not"

run linux "Google Chrome for Testing 92.0.4515.0 " "$snap_driver" 92
[ "$status" = 1 ] || fail "Chrome for Testing on a snapshot floor exited $status, expected 1"
grep -F "::error::chrome: Chrome is not the floor Chromium 92.0.4515.0: Google Chrome for Testing 92.0.4515.0" "$dir/err" > /dev/null || fail "the error does not name what ran: $(cat "$dir/err")"
run linux "Chromium 91.0.4472.0 " "$snap_driver" 92
[ "$status" = 1 ] || fail "another Chromium exited $status, expected 1"
grep -F "Chrome is not the floor Chromium 92.0.4515.0: Chromium 91.0.4472.0" "$dir/err" > /dev/null || fail "the error does not name what ran: $(cat "$dir/err")"
run linux "Chromium 92.0.4515.0 " "ChromeDriver 91.0.4472.0 (abc)" 92
[ "$status" = 1 ] || fail "another driver on a snapshot floor exited $status, expected 1"
ok "a floor with a position fails on Chrome for Testing, on another version and on another driver, naming what ran"

rm -f "$dir/floor-pins.env"
run linux "$pinned_chrome" "$pinned_driver" 115
[ "$status" = 1 ] || fail "a missing pin file exited $status, expected 1"
grep -F "the floor's pin file $dir/floor-pins.env cannot be read" "$dir/err" > /dev/null || fail "the error does not name the pin file: $(cat "$dir/err")"
ok "a missing floor pin file fails"

echo "check_chrome_test: all cases pass"
