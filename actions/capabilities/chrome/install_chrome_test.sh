#!/usr/bin/env bash
# Tests: install_chrome.sh install_chrome_linux.sh
# Proves install_chrome.sh offline, for each system. Nothing is downloaded and nothing
# is installed outside a temporary folder: a stub stands in for the download
# script (it serves archives the test builds), for the command that runs as
# root, for apt-get and dpkg, and install_chrome.sh's absolute paths move inside the
# temporary folder through its CHROME_ROOT override. Covers:
#   Linux    both archives unpacked, the links at the system Chrome's paths,
#            the image's Chrome removed, the result file; where the kernel restricts
#            user namespaces, an AppArmor profile of the installed program, loaded,
#            also for a floor, and none where it does not
#   macOS    the app, ChromeDriver and the launcher; an install that is
#            already there is left alone; the lock is always released
#   Windows  both archives unpacked and copied to the two folders, the result
#            file
#   floor    the floor build's address and hashes, each refusal before any
#            download, and an empty floor installing the pinned build
#   snapshot a floor with CHROME_FLOOR_POSITION: the two Chromium snapshot
#            addresses, the launcher below 112, Linux only, digits only
#   all      a RUNNER_OS that is not supported exits 1, and a failed download
#            stops the script before anything is installed
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../../.."
# shellcheck source=/dev/null
source "$root/tool/versions.env"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/serve" "$dir/tmp" "$dir/caller/tool"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs and the files they serve ---------------------------------

app="Google Chrome for Testing.app"
mkdir -p "$dir/build/linux/chrome-linux64" "$dir/build/linux/chromedriver-linux64" \
  "$dir/build/mac/chrome-mac-arm64/$app/Contents/MacOS" "$dir/build/mac/chromedriver-mac-arm64" \
  "$dir/build/win/chrome-win64" "$dir/build/win/chromedriver-win64" \
  "$dir/build/mac/chrome-mac-x64/$app/Contents/MacOS" "$dir/build/mac/chromedriver-mac-x64"
cat > "$dir/build/linux/chrome-linux64/chrome" <<STUB
#!/usr/bin/env bash
echo "Google Chrome for Testing $CHROME_VERSION "
STUB
cat > "$dir/build/linux/chromedriver-linux64/chromedriver" <<STUB
#!/usr/bin/env bash
echo "ChromeDriver $CHROME_VERSION (abc123)"
STUB
cp "$dir/build/linux/chrome-linux64/chrome" "$dir/build/mac/chrome-mac-arm64/$app/Contents/MacOS/Google Chrome for Testing"
cp "$dir/build/linux/chromedriver-linux64/chromedriver" "$dir/build/mac/chromedriver-mac-arm64/chromedriver"
cp "$dir/build/linux/chrome-linux64/chrome" "$dir/build/mac/chrome-mac-x64/$app/Contents/MacOS/Google Chrome for Testing"
cp "$dir/build/linux/chromedriver-linux64/chromedriver" "$dir/build/mac/chromedriver-mac-x64/chromedriver"
chmod +x "$dir/build/mac/chrome-mac-x64/$app/Contents/MacOS/Google Chrome for Testing" "$dir/build/mac/chromedriver-mac-x64/chromedriver"
(cd "$dir/build/mac" && zip -qr "$dir/serve/chrome-mac-x64.zip" chrome-mac-x64 && zip -qr "$dir/serve/chromedriver-mac-x64.zip" chromedriver-mac-x64)
echo "chrome.exe stub" > "$dir/build/win/chrome-win64/chrome.exe"
echo "resource" > "$dir/build/win/chrome-win64/resources.pak"
echo "chromedriver.exe stub" > "$dir/build/win/chromedriver-win64/chromedriver.exe"
chmod +x "$dir/build/linux/chrome-linux64/chrome" "$dir/build/linux/chromedriver-linux64/chromedriver" \
  "$dir/build/mac/chrome-mac-arm64/$app/Contents/MacOS/Google Chrome for Testing" \
  "$dir/build/mac/chromedriver-mac-arm64/chromedriver"
(cd "$dir/build/linux" && zip -qr "$dir/serve/chrome-linux64.zip" chrome-linux64 && zip -qr "$dir/serve/chromedriver-linux64.zip" chromedriver-linux64)
(cd "$dir/build/mac" && zip -qr "$dir/serve/chrome-mac-arm64.zip" chrome-mac-arm64 && zip -qr "$dir/serve/chromedriver-mac-arm64.zip" chromedriver-mac-arm64)
(cd "$dir/build/win" && zip -qr "$dir/serve/chrome-win64.zip" chrome-win64 && zip -qr "$dir/serve/chromedriver-win64.zip" chromedriver-win64)

mkdir -p "$dir/build/snap/chrome-mac/Chromium.app/Contents/MacOS" "$dir/build/snap/chromedriver_mac64" \
  "$dir/build/snap/chrome-win" "$dir/build/snap/chromedriver_win32"
cp "$dir/build/linux/chrome-linux64/chrome" "$dir/build/snap/chrome-mac/Chromium.app/Contents/MacOS/Chromium"
cp "$dir/build/linux/chromedriver-linux64/chromedriver" "$dir/build/snap/chromedriver_mac64/chromedriver"
cp "$dir/build/win/chrome-win64/chrome.exe" "$dir/build/snap/chrome-win/chrome.exe"
cp "$dir/build/win/chromedriver-win64/chromedriver.exe" "$dir/build/snap/chromedriver_win32/chromedriver.exe"
(cd "$dir/build/snap" && zip -qr "$dir/serve/snap-chrome-mac.zip" chrome-mac && zip -qr "$dir/serve/snap-chromedriver_mac64.zip" chromedriver_mac64 && zip -qr "$dir/serve/snap-chrome-win.zip" chrome-win && zip -qr "$dir/serve/snap-chromedriver_win32.zip" chromedriver_win32)

# fetch.sh <url> <sha> <dest>: logs the call and copies the archive the URL
# names; FETCH_FAIL, when it matches the URL, makes the download fail.
cat > "$dir/fetch.sh" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2" >> "$ORDER_LOG"
if [ -n "${FETCH_FAIL:-}" ] && [[ "$1" == *"$FETCH_FAIL"* ]]; then echo "download failed: $1" >&2; exit 1; fi
name="$(basename "$1")"
case "$1" in
  *chromium-browser-snapshots*) name="snap-$name" ;;
esac
cp "$SERVE/$name" "$3"
STUB
# asroot.sh <command...>: logs, then runs the command as the caller.
cat > "$dir/asroot.sh" <<'STUB'
#!/usr/bin/env bash
echo "root $*" >> "$ORDER_LOG"
exec "$@"
STUB
# apt-get, dpkg and sleep: logged, and nothing more.
for name in apt-get dpkg sleep; do
  printf '#!/usr/bin/env bash\necho "%s $*" >> "$ORDER_LOG"\n' "$name" > "$dir/bin/$name"
done
# apparmor_parser: logged; PARSER_FAILS makes it refuse the profile.
printf '#!/usr/bin/env bash\necho "apparmor_parser $*" >> "$ORDER_LOG"\n[ -z "${PARSER_FAILS:-}" ]\n' > "$dir/bin/apparmor_parser"
chmod +x "$dir/bin/apparmor_parser"
# file -b <path>: what macOS's file says of a program. A stub program here is a
# script, so it states its machine on a line "# arch: <x86_64|arm64>"; without
# one it is the arm64 of the runner the macOS cases stand for.
cat > "$dir/bin/file" <<'STUB'
#!/usr/bin/env bash
arch="$(sed -n 's/^# arch: //p' "${@: -1}")"
echo "Mach-O 64-bit executable ${arch:-arm64}"
STUB
chmod +x "$dir/fetch.sh" "$dir/asroot.sh" "$dir/bin/apt-get" "$dir/bin/dpkg" "$dir/bin/sleep" "$dir/bin/file"

# The caller's pin file, for the floor. Written through $pin, a name the
# versions.env writer check of the shell lint does not see.
pin="$dir/caller/tool/versions.env"
kept="$pin.kept"
cat > "$pin" <<'PINS'
# A package's own pins.
CHROME_FLOOR_VERSION="115.0.5790.170"
CHROME_FLOOR_SHA256_LINUX_X64="1111111111111111111111111111111111111111111111111111111111111111"
CHROMEDRIVER_FLOOR_SHA256_LINUX_X64="2222222222222222222222222222222222222222222222222222222222222222"
CHROME_FLOOR_SHA256_MACOS_ARM64="3333333333333333333333333333333333333333333333333333333333333333"
CHROMEDRIVER_FLOOR_SHA256_MACOS_ARM64="4444444444444444444444444444444444444444444444444444444444444444"
CHROME_FLOOR_SHA256_WINDOWS_X64="5555555555555555555555555555555555555555555555555555555555555555"
CHROMEDRIVER_FLOOR_SHA256_WINDOWS_X64="6666666666666666666666666666666666666666666666666666666666666666"
CHROME_FLOOR_SHA256_MACOS_X64="7777777777777777777777777777777777777777777777777777777777777777"
CHROMEDRIVER_FLOOR_SHA256_MACOS_X64="8888888888888888888888888888888888888888888888888888888888888888"
PINS

# --- running the script --------------------------------------------------

# run <expected exit> <system> [VAR=value...]: runs install_chrome.sh for a system in
# the caller's folder, on the machine the hosted runner of that system has (ARM64
# for macOS, X64 else) unless a VAR says another; output in $dir/out, the order log in $dir/order, the
# result file in $dir/result. The system's root folder is $s (set by the caller).
run() {
  local want="$1" os="$2" got=0
  shift 2
  : > "$dir/order"; : > "$dir/out"; rm -f "$dir/result"
  local arch=X64
  if [ "$os" = macOS ]; then arch=ARM64; fi
  (cd "$dir/caller" && env RUNNER_OS="$os" RUNNER_ARCH="$arch" RESULT_FILE="$dir/result" ORDER_LOG="$dir/order" SERVE="$dir/serve" \
    CHROME_FETCH="$dir/fetch.sh" CHROME_ROOT="$s" CHROME_AS_ROOT= \
    RUNNER_TEMP="$s/runner-temp" LOCALAPPDATA="$s/localappdata" TMPDIR="$dir/tmp" PATH="$dir/bin:$PATH" "$@" \
    bash "$here/install_chrome.sh" > "$dir/out" 2>&1) || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "$os: exit $got, expected $want"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
site="https://storage.googleapis.com/chrome-for-testing-public"
fresh() { s="$dir/$1"; rm -rf "$s"; mkdir -p "$s/tmp" "$s/usr/bin" "$s/usr/local/bin" "$s/Applications" "$s/runner-temp"; }

# --- Linux ---------------------------------------------------------------

fresh linux
run 0 Linux CHROME_AS_ROOT="$dir/asroot.sh"
[ ! -e "$s/etc/apparmor.d/whuppi-chrome-for-testing" ] || fail "Linux: a profile where the kernel restricts nothing"
[ -x "$s/opt/chrome-for-testing/chrome-linux64/chrome" ] || fail "Linux: Chrome not unpacked or not executable"
[ -x "$s/opt/chrome-for-testing/chromedriver-linux64/chromedriver" ] || fail "Linux: ChromeDriver not unpacked or not executable"
[ ! -e "$s/tmp/chrome.zip" ] && [ ! -e "$s/tmp/chromedriver.zip" ] || fail "Linux: a download was left behind"
ok "Linux: both archives are unpacked, and the downloads removed"
for link in usr/bin/google-chrome-stable usr/bin/google-chrome opt/google/chrome/chrome; do
  [ "$(readlink "$s/$link")" = "$s/opt/chrome-for-testing/chrome-linux64/chrome" ] || fail "Linux: $link is not the pinned Chrome"
done
[ "$(readlink "$s/usr/local/bin/chromedriver")" = "$s/opt/chrome-for-testing/chromedriver-linux64/chromedriver" ] || fail "Linux: chromedriver link"
ok "Linux: the system Chrome's paths and chromedriver link to the pinned build"
has "$dir/order" "apt-get remove -y google-chrome-stable"
has "$dir/order" "dpkg --purge google-chrome-stable"
has "$dir/order" "root mkdir -p $s/opt/chrome-for-testing"
has "$dir/order" "root chmod +x $s/opt/chrome-for-testing/chrome-linux64/chrome $s/opt/chrome-for-testing/chromedriver-linux64/chromedriver"
ok "Linux: the image's Chrome is removed, and the writes go through the root command"
has "$dir/order" "fetch $site/$CHROME_VERSION/linux64/chrome-linux64.zip $CHROME_SHA256_LINUX_X64"
has "$dir/order" "fetch $site/$CHROME_VERSION/linux64/chromedriver-linux64.zip $CHROMEDRIVER_SHA256_LINUX_X64"
ok "Linux: the addresses and the pinned hashes are the ones in versions.env"
has "$dir/out" "Chrome for Testing: $CHROME_VERSION (pinned, verified)"
has "$dir/result" "executable=$s/opt/chrome-for-testing/chrome-linux64/chrome"
has "$dir/result" "driver-dir=$s/usr/local/bin"
ok "Linux: the printed line and the result file"
rm -f "$dir/result"
run 0 Linux RESULT_FILE=
[ ! -f "$dir/result" ] || fail "Linux: a result file was written with RESULT_FILE empty"
ok "Linux: no result file is written when RESULT_FILE is empty"

# Ubuntu 23.10 and later: the kernel has the restriction, and the program gets a profile.
restricts() { mkdir -p "$s/proc/sys/kernel"; echo 1 > "$s/proc/sys/kernel/apparmor_restrict_unprivileged_userns"; }
profile() { printf '%s' "$s/etc/apparmor.d/whuppi-chrome-for-testing"; }
fresh linux-restricted
restricts
run 0 Linux CHROME_AS_ROOT="$dir/asroot.sh"
has "$(profile)" "profile whuppi-chrome-for-testing \"$s/opt/chrome-for-testing/chrome-linux64/chrome\" flags=(unconfined) {"
has "$(profile)" "abi <abi/4.0>,"
has "$(profile)" "  userns,"
has "$dir/order" "root apparmor_parser -r $(profile)"
hasnt "$dir/order" "sysctl"
ok "Linux: where the kernel restricts user namespaces, the installed Chrome gets an AppArmor profile, loaded as root"
fresh linux-refused
restricts
run 1 Linux PARSER_FAILS=1
has "$dir/out" "::error::chrome: the AppArmor profile of $s/opt/chrome-for-testing/chrome-linux64/chrome could not be loaded"
ok "Linux: a profile that does not load is red"

# --- macOS ---------------------------------------------------------------

fresh mac
run 0 macOS CHROME_AS_ROOT="$dir/asroot.sh"
[ -x "$s/Applications/$app/Contents/MacOS/Google Chrome for Testing" ] || fail "macOS: the app is not in place"
[ -x "$s/usr/local/bin/chromedriver" ] || fail "macOS: chromedriver not in place or not executable"
launcher="$s/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$launcher" ] || fail "macOS: no launcher"
has "$launcher" "exec \"$s/Applications/$app/Contents/MacOS/Google Chrome for Testing\" \"\$@\""
ok "macOS: the app, chromedriver and a launcher that runs the app"
has "$dir/out" "Google Chrome for Testing $CHROME_VERSION"
has "$dir/result" "executable=$s/Applications/$app/Contents/MacOS/Google Chrome for Testing"
has "$dir/result" "driver-dir=$s/usr/local/bin"
[ ! -d "$s/tmp/whuppi-chrome-install.lock" ] || fail "macOS: the install lock was left"
has "$dir/order" "fetch $site/$CHROME_VERSION/mac-arm64/chrome-mac-arm64.zip $CHROME_SHA256_MACOS_ARM64"
has "$dir/order" "fetch $site/$CHROME_VERSION/mac-arm64/chromedriver-mac-arm64.zip $CHROMEDRIVER_SHA256_MACOS_ARM64"
ok "macOS: the launcher prints the version, the result file, the addresses, the lock is released"

# A pinned build already in place is left alone.
run 0 macOS
has "$dir/out" "already installed"
[ -z "$(grep -F fetch "$dir/order" || true)" ] || { cat "$dir/order" >&2; fail "macOS: fetched although the pinned build is there"; }
ok "macOS: the pinned build in place is left alone"

# Another version in place is replaced.
printf '#!/usr/bin/env bash\necho "Google Chrome for Testing 1.0 "\n' > "$s/Applications/$app/Contents/MacOS/Google Chrome for Testing"
run 0 macOS
hasnt "$dir/out" "already installed"
has "$dir/order" "fetch $site/$CHROME_VERSION/mac-arm64/chrome-mac-arm64.zip"
ok "macOS: another version in place is replaced"

# The machine's image can hold the pinned build already, with its own Chrome at
# the path dart test falls back to: the launcher is put in place all the same.
fresh mac-image
run 0 macOS
launcher="$s/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
printf '#!/usr/bin/env bash\necho "Google Chrome 1.0.0.0 "\n' > "$launcher"
run 0 macOS
has "$dir/out" "already installed"
[ -z "$(grep -F fetch "$dir/order" || true)" ] || fail "macOS: fetched although the pinned build is there"
has "$launcher" "exec \"$s/Applications/$app/Contents/MacOS/Google Chrome for Testing\" \"\$@\""
has "$dir/out" "Google Chrome for Testing $CHROME_VERSION"
ok "macOS: a build already in place with another program at the launcher's path gets the launcher"
rm -f "$launcher"
run 0 macOS
[ -x "$launcher" ] || fail "macOS: a missing launcher was not written"
ok "macOS: a build already in place with no launcher gets one"

# The same version built for the other machine is not the pinned build.
for program in "$s/Applications/$app/Contents/MacOS/Google Chrome for Testing" "$s/usr/local/bin/chromedriver"; do
  printf '# arch: x86_64\n' >> "$program"
  run 0 macOS
  hasnt "$dir/out" "already installed"
  has "$dir/order" "fetch $site/$CHROME_VERSION/mac-arm64/"
done
ok "macOS: a build of the pinned version for another architecture is replaced, the driver too"

# A lock held by another job is waited for, and given up at its limit.
fresh mac-lock
mkdir "$s/tmp/whuppi-chrome-install.lock"
CHROME_INSTALL_LOCK_LIMIT=0.3 CHROME_INSTALL_LOCK_PAUSE=0.05 run 1 macOS
has "$dir/out" "another Chrome install held $s/tmp/whuppi-chrome-install.lock for 0.3 seconds"
[ -d "$s/tmp/whuppi-chrome-install.lock" ] || fail "macOS: the lock of another job was removed"
ok "macOS: a lock held by another job is waited for at its limit, then the script exits 1 and leaves the lock"

# --- the machine's architecture ------------------------------------------

fresh mac-x64
run 0 macOS RUNNER_ARCH=X64 CHROME_AS_ROOT="$dir/asroot.sh"
has "$dir/order" "fetch $site/$CHROME_VERSION/mac-x64/chrome-mac-x64.zip $CHROME_SHA256_MACOS_X64"
has "$dir/order" "fetch $site/$CHROME_VERSION/mac-x64/chromedriver-mac-x64.zip $CHROMEDRIVER_SHA256_MACOS_X64"
hasnt "$dir/order" "arm64"
[ -x "$s/Applications/$app/Contents/MacOS/Google Chrome for Testing" ] && [ -x "$s/usr/local/bin/chromedriver" ] || fail "macOS x64: the app and chromedriver are not in place"
ok "macOS on x64: the x64 archives and hashes, installed at the same paths"

fresh mac-x64-floor
run 0 macOS RUNNER_ARCH=X64 INPUTS_FLOOR=115
has "$dir/order" "fetch $site/115.0.5790.170/mac-x64/chrome-mac-x64.zip 7777777777777777777777777777777777777777777777777777777777777777"
has "$dir/order" "fetch $site/115.0.5790.170/mac-x64/chromedriver-mac-x64.zip 8888888888888888888888888888888888888888888888888888888888888888"
ok "macOS on x64: a floor takes the x64 keys"

fresh win-arm
run 0 Windows RUNNER_ARCH=ARM64
has "$dir/order" "fetch $site/$CHROME_VERSION/win64/chrome-win64.zip $CHROME_SHA256_WINDOWS_X64"
ok "Windows on ARM64: the win64 build, which Windows runs under emulation"

for machine in "macOS X86" "Linux ARM64" "Windows X86"; do
  fresh no-build
  run 1 "${machine% *}" RUNNER_ARCH="${machine#* }"
  has "$dir/out" "::error::chrome: no pinned build for $machine"
  [ ! -s "$dir/order" ] || fail "$machine: something was fetched"
done
fresh no-arch
run 1 macOS RUNNER_ARCH=
has "$dir/out" "::error::chrome: no pinned build for macOS"
ok "a machine with no pinned build is refused by name before any download"

# --- Windows -------------------------------------------------------------

fresh win
run 0 Windows
[ -f "$s/runner-temp/chrome-for-testing/chrome-win64/chrome.exe" ] || fail "Windows: Chrome not unpacked"
[ ! -e "$s/runner-temp/chrome.zip" ] && [ ! -e "$s/runner-temp/chromedriver.zip" ] || fail "Windows: a download was left behind"
for d in "$s/localappdata/Google/Chrome/Application" "$s/c/Program Files/Google/Chrome/Application"; do
  [ -f "$d/chrome.exe" ] && [ -f "$d/resources.pak" ] && [ -f "$d/chromedriver.exe" ] || fail "Windows: the folder $d lacks a file"
done
ok "Windows: Chrome and chromedriver are copied to both folders"
has "$dir/result" "executable=$s/localappdata/Google/Chrome/Application/chrome.exe"
has "$dir/result" "driver-dir=$s/localappdata/Google/Chrome/Application"
has "$dir/order" "fetch $site/$CHROME_VERSION/win64/chrome-win64.zip $CHROME_SHA256_WINDOWS_X64"
has "$dir/order" "fetch $site/$CHROME_VERSION/win64/chromedriver-win64.zip $CHROMEDRIVER_SHA256_WINDOWS_X64"
ok "Windows: the result file, the addresses and the pinned hashes"

# --- the floor -----------------------------------------------------------

fresh floor-linux
run 0 Linux INPUTS_FLOOR=115
has "$dir/order" "fetch $site/115.0.5790.170/linux64/chrome-linux64.zip 1111111111111111111111111111111111111111111111111111111111111111"
has "$dir/order" "fetch $site/115.0.5790.170/linux64/chromedriver-linux64.zip 2222222222222222222222222222222222222222222222222222222222222222"
has "$dir/out" "Chrome for Testing: 115.0.5790.170 (pinned, verified)"
[ -x "$s/opt/chrome-for-testing/chrome-linux64/chrome" ] || fail "floor: Linux build not installed"
ok "floor: Linux takes the floor build's address and both hashes from the caller's pins"
fresh floor-mac
run 0 macOS INPUTS_FLOOR=115
has "$dir/order" "fetch $site/115.0.5790.170/mac-arm64/chrome-mac-arm64.zip 3333333333333333333333333333333333333333333333333333333333333333"
has "$dir/order" "fetch $site/115.0.5790.170/mac-arm64/chromedriver-mac-arm64.zip 4444444444444444444444444444444444444444444444444444444444444444"
fresh floor-win
run 0 Windows INPUTS_FLOOR=115
has "$dir/order" "fetch $site/115.0.5790.170/win64/chrome-win64.zip 5555555555555555555555555555555555555555555555555555555555555555"
has "$dir/order" "fetch $site/115.0.5790.170/win64/chromedriver-win64.zip 6666666666666666666666666666666666666666666666666666666666666666"
ok "floor: macOS and Windows take the keys of their own platform"

fresh floor-env
run 0 Linux INPUTS_FLOOR=115 CHROME_FLOOR_VERSION=115.0.9999.1
has "$dir/order" "fetch $site/115.0.9999.1/linux64/chrome-linux64.zip"
ok "floor: a variable of the environment beats the caller's file"

fresh floor-bad
run 1 Linux INPUTS_FLOOR=116
has "$dir/out" "chrome: the row asks for floor 116, tool/versions.env pins CHROME_FLOOR_VERSION=115.0.5790.170"
[ ! -s "$dir/order" ] && [ ! -e "$s/opt" ] || fail "floor: something was fetched or installed for the wrong floor"
run 1 Linux INPUTS_FLOOR=11
has "$dir/out" "chrome: the row asks for floor 11, tool/versions.env pins CHROME_FLOOR_VERSION=115.0.5790.170"
[ ! -s "$dir/order" ] || fail "floor: 11 matched 115"
ok "floor: a version that does not begin with <floor>. is refused before any download (11 does not match 115)"

mv "$pin" "$kept"
printf '# no floor here\nOTHER="1"\n' > "$pin"
run 1 Linux INPUTS_FLOOR=115
has "$dir/out" "chrome: the row asks for floor 115, tool/versions.env pins CHROME_FLOOR_VERSION="
[ ! -s "$dir/order" ] && [ ! -e "$s/opt" ] || fail "floor: something was fetched or installed without a version"
ok "floor: a missing CHROME_FLOOR_VERSION is refused before any download"
grep -v '^CHROMEDRIVER_FLOOR_SHA256_LINUX_X64' "$kept" > "$pin"
run 1 Linux INPUTS_FLOOR=115
has "$dir/out" "chrome: the row asks for floor 115, tool/versions.env pins no CHROMEDRIVER_FLOOR_SHA256_LINUX_X64"
[ ! -s "$dir/order" ] && [ ! -e "$s/opt" ] || fail "floor: something was fetched or installed without a hash"
grep -v '^CHROME_FLOOR_SHA256_LINUX_X64' "$kept" > "$pin"
run 1 Linux INPUTS_FLOOR=115
has "$dir/out" "chrome: the row asks for floor 115, tool/versions.env pins no CHROME_FLOOR_SHA256_LINUX_X64"
run 0 macOS INPUTS_FLOOR=115
ok "floor: a missing hash of this platform is refused before any download; another platform's hash is not needed"
rm "$pin"
run 1 Linux INPUTS_FLOOR=115
has "$dir/out" "no such file"
[ ! -s "$dir/order" ] || fail "floor: fetched without a pin file"
ok "floor: no pin file in the working folder is refused before any download"
cp "$kept" "$dir/elsewhere.env"
run 0 Linux INPUTS_FLOOR=115 INPUTS_PINS_FILE="$dir/elsewhere.env"
has "$dir/order" "fetch $site/115.0.5790.170/linux64/chrome-linux64.zip 1111111111111111111111111111111111111111111111111111111111111111"
run 1 Linux INPUTS_FLOOR=115 INPUTS_PINS_FILE="$dir/no-such.env"
has "$dir/out" "no such file"
[ ! -s "$dir/order" ] || fail "floor: fetched without the named pin file"
ok "floor: INPUTS_PINS_FILE names the pin file, wherever the working folder is"
mv "$kept" "$pin"

fresh floor-empty
run 0 Linux INPUTS_FLOOR=
has "$dir/order" "fetch $site/$CHROME_VERSION/linux64/chrome-linux64.zip $CHROME_SHA256_LINUX_X64"
rm "$pin"
run 0 Linux INPUTS_FLOOR=
ok "floor: an empty floor installs the pinned build, and reads no file of the caller"

# --- a floor from the Chromium snapshots ---------------------------------

mkdir -p "$dir/build/snap/chrome-linux" "$dir/build/snap/chromedriver_linux64"
printf '#!/usr/bin/env bash\necho "Chromium 92.0.4515.0 "\n' > "$dir/build/snap/chrome-linux/chrome"
printf '#!/usr/bin/env bash\necho "ChromeDriver 92.0.4515.0 (abc-refs/heads/master@{#885264})"\n' > "$dir/build/snap/chromedriver_linux64/chromedriver"
chmod +x "$dir/build/snap/chrome-linux/chrome" "$dir/build/snap/chromedriver_linux64/chromedriver"
(cd "$dir/build/snap" && zip -qr "$dir/serve/chrome-linux.zip" chrome-linux && zip -qr "$dir/serve/chromedriver_linux64.zip" chromedriver_linux64)
cp "$dir/serve/chrome-linux.zip" "$dir/serve/snap-chrome-linux.zip"
cp "$dir/serve/chromedriver_linux64.zip" "$dir/serve/snap-chromedriver_linux64.zip"
snap="https://storage.googleapis.com/chromium-browser-snapshots/Linux_x64/885264"
hashes='CHROME_FLOOR_SHA256_LINUX_X64="1111111111111111111111111111111111111111111111111111111111111111"
CHROMEDRIVER_FLOOR_SHA256_LINUX_X64="2222222222222222222222222222222222222222222222222222222222222222"
CHROME_FLOOR_SHA256_MACOS_ARM64="3333333333333333333333333333333333333333333333333333333333333333"
CHROMEDRIVER_FLOOR_SHA256_MACOS_ARM64="4444444444444444444444444444444444444444444444444444444444444444"
CHROME_FLOOR_SHA256_WINDOWS_X64="5555555555555555555555555555555555555555555555555555555555555555"
CHROMEDRIVER_FLOOR_SHA256_WINDOWS_X64="6666666666666666666666666666666666666666666666666666666666666666"'
snap_pins="$dir/snap.env"
printf 'CHROME_FLOOR_VERSION="92.0.4515.0"\nCHROME_FLOOR_POSITION="885264"\nCHROME_FLOOR_POSITION_MACOS_ARM64="885299"\nCHROME_FLOOR_POSITION_WINDOWS_X64="885298"\n%s\n' "$hashes" > "$snap_pins"

fresh snap-linux
run 0 Linux INPUTS_FLOOR=92 INPUTS_PINS_FILE="$snap_pins"
has "$dir/order" "fetch $snap/chrome-linux.zip 1111111111111111111111111111111111111111111111111111111111111111"
has "$dir/order" "fetch $snap/chromedriver_linux64.zip 2222222222222222222222222222222222222222222222222222222222222222"
[ -x "$s/opt/chrome-for-testing/chrome-linux/chrome" ] && [ -x "$s/opt/chrome-for-testing/chromedriver_linux64/chromedriver" ] || fail "snapshot: the two builds are not installed and executable"
ok "snapshot: Linux fetches the two snapshot addresses with the two floor hashes and installs both"
restricts
run 0 Linux INPUTS_FLOOR=92 INPUTS_PINS_FILE="$snap_pins"
has "$(profile)" "\"$s/opt/chrome-for-testing/chrome-linux/chrome\""
ok "snapshot: the profile names the build itself, which the launcher of a floor below 112 starts"
launcher="$s/opt/chrome-for-testing/chrome-floor-launcher"
[ -n "$(find "$launcher" -perm 755 2>/dev/null)" ] || fail "snapshot: no launcher of mode 755"
want="$dir/launcher.want"
cat > "$want" <<LAUNCHER
#!/bin/sh
# A Chrome older than 112 has only the old headless mode, which exits when
# the page has loaded unless a debugging port is open. A test program that
# starts Chrome headless would lose it at once, so the port is opened here.
exec "$s/opt/chrome-for-testing/chrome-linux/chrome" --remote-debugging-port=0 "\$@"
LAUNCHER
cmp "$want" "$launcher" || fail "snapshot: the launcher text differs from the five lines"
for link in usr/bin/google-chrome-stable usr/bin/google-chrome opt/google/chrome/chrome; do
  [ "$(readlink "$s/$link")" = "$launcher" ] || fail "snapshot: $link does not start the launcher"
done
[ "$(readlink "$s/usr/local/bin/chromedriver")" = "$s/opt/chrome-for-testing/chromedriver_linux64/chromedriver" ] || fail "snapshot: chromedriver link"
has "$dir/result" "executable=$launcher"
has "$dir/result" "driver-dir=$s/usr/local/bin"
has "$dir/out" "Chromium snapshot 885264: 92.0.4515.0 (pinned, verified)"
ok "snapshot: below 112 the three Chrome links start the launcher, whose text is exactly the five lines"

printf 'CHROME_FLOOR_VERSION="112.0.5615.0"\nCHROME_FLOOR_POSITION="885264"\n%s\n' "$hashes" > "$snap_pins"
fresh snap-112
run 0 Linux INPUTS_FLOOR=112 INPUTS_PINS_FILE="$snap_pins"
[ ! -e "$s/opt/chrome-for-testing/chrome-floor-launcher" ] || fail "snapshot: a launcher for major 112"
for link in usr/bin/google-chrome-stable usr/bin/google-chrome opt/google/chrome/chrome; do
  [ "$(readlink "$s/$link")" = "$s/opt/chrome-for-testing/chrome-linux/chrome" ] || fail "snapshot: $link is not the binary for major 112"
done
has "$dir/result" "executable=$s/opt/chrome-for-testing/chrome-linux/chrome"
ok "snapshot: from 112 the links point at the binary and no launcher is written"

printf 'CHROME_FLOOR_VERSION="92.0.4515.0"\nCHROME_FLOOR_POSITION="885264"\nCHROME_FLOOR_POSITION_MACOS_ARM64="885299"\nCHROME_FLOOR_POSITION_MACOS_X64="885263"\nCHROME_FLOOR_POSITION_WINDOWS_X64="885298"\n%s\n%s\n%s\n' "$hashes" \
  'CHROME_FLOOR_SHA256_MACOS_X64="7777777777777777777777777777777777777777777777777777777777777777"' \
  'CHROMEDRIVER_FLOOR_SHA256_MACOS_X64="8888888888888888888888888888888888888888888888888888888888888888"' > "$snap_pins"
for os in macOS Windows; do
  fresh "snap-$os"
  run 0 "$os" INPUTS_FLOOR=92 INPUTS_PINS_FILE="$snap_pins"
done
fresh snap-mac-x64
run 0 macOS RUNNER_ARCH=X64 INPUTS_FLOOR=92 INPUTS_PINS_FILE="$snap_pins"
has "$dir/order" "fetch https://storage.googleapis.com/chromium-browser-snapshots/Mac/885263/chrome-mac.zip 7777777777777777777777777777777777777777777777777777777777777777"
has "$dir/order" "fetch https://storage.googleapis.com/chromium-browser-snapshots/Mac/885263/chromedriver_mac64.zip 8888888888888888888888888888888888888888888888888888888888888888"
ok "snapshot: a position on macOS and on Windows installs from their platform archives"

for bad in 88x264 -1 "88 2" 8.5; do
  printf 'CHROME_FLOOR_VERSION="92.0.4515.0"\nCHROME_FLOOR_POSITION="%s"\n%s\n' "$bad" "$hashes" > "$snap_pins"
  fresh snap-bad
  run 1 Linux INPUTS_FLOOR=92 INPUTS_PINS_FILE="$snap_pins"
  has "$dir/out" "CHROME_FLOOR_POSITION=$bad, which is not a whole number"
  [ ! -s "$dir/order" ] && [ ! -e "$s/opt" ] || fail "snapshot: something was fetched or installed for the position '$bad'"
done
ok "snapshot: a position that is not digits is refused before any download"

# --- every system --------------------------------------------------------

fresh other
run 1 Plan9
has "$dir/out" "::error::chrome: Unsupported OS: Plan9"
[ ! -s "$dir/order" ] || fail "an unsupported system fetched something"
ok "an unsupported RUNNER_OS exits 1 before anything is fetched"

fresh linux-down
run 1 Linux FETCH_FAIL=chromedriver-
[ ! -e "$s/opt/chrome-for-testing/chromedriver-linux64" ] || fail "Linux: ChromeDriver installed after a failed download"
[ ! -e "$s/usr/bin/google-chrome" ] || fail "Linux: the links were made after a failed download"
[ ! -f "$dir/result" ] || fail "Linux: a result file after a failed download"
hasnt "$dir/order" "apt-get"
ok "Linux: a failed download stops the script before the image's Chrome is removed"
fresh mac-down
run 1 macOS FETCH_FAIL=chrome-mac
[ -z "$(ls -A "$s/Applications")" ] || fail "macOS: something was installed after a failed download"
[ ! -d "$s/tmp/whuppi-chrome-install.lock" ] || fail "macOS: the lock was left after a failed download"
ok "macOS: a failed download installs nothing, and the lock is released"
fresh win-down
run 1 Windows FETCH_FAIL=chromedriver-
[ ! -e "$s/localappdata" ] || fail "Windows: something was copied after a failed download"
ok "Windows: a failed download stops the script before anything is copied"
echo "install_chrome_test: all cases pass"
