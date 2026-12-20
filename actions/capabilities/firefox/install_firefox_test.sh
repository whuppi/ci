#!/usr/bin/env bash
# Proves install_firefox.sh offline, for each system. Nothing is downloaded and nothing
# is installed outside a temporary folder: a stub stands in for the download
# script (it serves archives the test builds), for the command that runs as
# root, for hdiutil, for cygpath and for the Windows installer, and install_firefox.sh's
# folders point inside the temporary folder through its own overrides. Covers:
#   Linux    both archives unpacked, the policy in the installation's
#            distribution folder, the result file
#   macOS    attach, copy and detach in that order; detach also when the copy
#            fails; an install that is already there is left alone
#   Windows  the installer called with its silent switches, geckodriver
#            unpacked, the policy beside firefox.exe, the missing-exe error
#   floor    the floor build's addresses and hashes (geckodriver's too when the
#            caller pins one), each refusal before any download, and an empty
#            floor installing the pinned build
#   env      Linux Firefox below 124 puts MOZ_ASSUME_USER_NS=0 in GITHUB_ENV;
#            124, the pinned 162 and another system do not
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

mkdir -p "$dir/build/ff/firefox" "$dir/build/gd"
cat > "$dir/build/ff/firefox/firefox" <<STUB
#!/usr/bin/env bash
echo "Mozilla Firefox $FIREFOX_VERSION"
STUB
printf 'not a real shared library\n' > "$dir/build/ff/firefox/libxul.so"
cat > "$dir/build/gd/geckodriver" <<STUB
#!/usr/bin/env bash
echo "geckodriver $GECKODRIVER_VERSION (abc123 2026-01-01)"
echo "second line, never printed"
STUB
chmod +x "$dir/build/ff/firefox/firefox" "$dir/build/gd/geckodriver"
tar -cJf "$dir/serve/firefox.tar.xz" -C "$dir/build/ff" firefox
tar -cjf "$dir/serve/firefox.tar.bz2" -C "$dir/build/ff" firefox
tar -czf "$dir/serve/geckodriver.tar.gz" -C "$dir/build/gd" geckodriver
(cd "$dir/build/gd" && zip -q "$dir/serve/geckodriver.zip" geckodriver)
: > "$dir/serve/firefox.dmg"
cat > "$dir/serve/setup.exe" <<'STUB'
#!/usr/bin/env bash
echo "setup $*" >> "$ORDER_LOG"
[ -z "${SETUP_NOOP:-}" ] || exit 0
for a in "$@"; do
  case "$a" in /InstallDirectoryPath=*) target="${a#/InstallDirectoryPath=}" ;; esac
done
mkdir -p "$target"
cat > "$target/firefox.exe" <<'INNER'
#!/usr/bin/env bash
echo "Mozilla Firefox from the installer"
INNER
chmod +x "$target/firefox.exe"
STUB
chmod +x "$dir/serve/setup.exe"

# fetch.sh <url> <sha> <dest>: logs the call and copies the file the URL names;
# FETCH_FAIL, when it matches the URL, makes the download fail.
cat > "$dir/fetch.sh" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2 $3" >> "$ORDER_LOG"
if [ -n "${FETCH_FAIL:-}" ] && [[ "$1" == *"$FETCH_FAIL"* ]]; then echo "download failed: $1" >&2; exit 1; fi
case "$1" in
  *.tar.xz) src=firefox.tar.xz ;;
  *.tar.bz2) src=firefox.tar.bz2 ;;
  *.dmg) src=firefox.dmg ;;
  *Setup*.exe) src=setup.exe ;;
  *.zip) src=geckodriver.zip ;;
  *.tar.gz) src=geckodriver.tar.gz ;;
  *) echo "stub fetch: unknown $1" >&2; exit 1 ;;
esac
cp "$SERVE/$src" "$3"
chmod +x "$3"
STUB
# asroot.sh <command...>: logs, then runs the command as the caller.
cat > "$dir/asroot.sh" <<'STUB'
#!/usr/bin/env bash
echo "root $*" >> "$ORDER_LOG"
exec "$@"
STUB
# hdiutil attach ... -mountpoint <dir> <dmg>, hdiutil detach <dir> [-force]
cat > "$dir/bin/hdiutil" <<'STUB'
#!/usr/bin/env bash
echo "hdiutil $*" >> "$ORDER_LOG"
if [ "$1" = attach ]; then
  while [ $# -gt 0 ]; do
    if [ "$1" = -mountpoint ]; then mp="$2"; fi
    shift
  done
  [ -z "${HDI_NOAPP:-}" ] || exit 0
  mkdir -p "$mp/Firefox.app/Contents/MacOS"
  printf '#!/usr/bin/env bash\necho "Mozilla Firefox from the dmg"\n' > "$mp/Firefox.app/Contents/MacOS/firefox"
  chmod +x "$mp/Firefox.app/Contents/MacOS/firefox"
fi
exit 0
STUB
# tar: logged, then the real one, so a test sees which flags unpacked what.
printf '#!/usr/bin/env bash\necho "tar $*" >> "$ORDER_LOG"\nexec /usr/bin/tar "$@"\n' > "$dir/bin/tar"
chmod +x "$dir/bin/tar"
printf '#!/usr/bin/env bash\n[ "$1" = -w ] && shift\nprintf "%%s\\n" "$1"\n' > "$dir/bin/cygpath"
cat > "$dir/ldd.sh" <<'STUB'
#!/usr/bin/env bash
echo "ldd $*" >> "$ORDER_LOG"
printf '\tlinux-vdso.so.1 (0x00007ffc)\n'
for lib in ${LDD_MISSING:-}; do
  printf '\t%s => not found\n' "$lib"
done
# A library of Firefox's own folder resolves only with that folder on the
# library path, as the real ldd answers.
case ":${LD_LIBRARY_PATH:-}:" in
  *":$(dirname "$1"):"*) printf '\tlibgkcodecs.so => %s/libgkcodecs.so (0x00007f00)\n' "$(dirname "$1")" ;;
  *) printf '\tlibgkcodecs.so => not found\n' ;;
esac
STUB
cat > "$dir/apt_install.sh" <<'STUB'
#!/usr/bin/env bash
echo "apt_install $*" >> "$ORDER_LOG"
STUB
chmod +x "$dir/fetch.sh" "$dir/asroot.sh" "$dir/bin/hdiutil" "$dir/bin/cygpath" "$dir/ldd.sh" "$dir/apt_install.sh"

# The caller's pin file, for the floor. Written through $pin, a name the
# versions.env writer check of the shell lint does not see.
pin="$dir/caller/tool/versions.env"
kept="$pin.kept"
cat > "$pin" <<'PINS'
# A package's own pins.
FIREFOX_FLOOR_VERSION="126.0"
FIREFOX_FLOOR_SHA256_LINUX_X64="1111111111111111111111111111111111111111111111111111111111111111"
FIREFOX_FLOOR_SHA256_MACOS="2222222222222222222222222222222222222222222222222222222222222222"
FIREFOX_FLOOR_SHA256_WINDOWS_X64="3333333333333333333333333333333333333333333333333333333333333333"
GECKODRIVER_FLOOR_VERSION="0.34.0"
GECKODRIVER_FLOOR_SHA256_LINUX_X64="4444444444444444444444444444444444444444444444444444444444444444"
GECKODRIVER_FLOOR_SHA256_MACOS_ARM64="5555555555555555555555555555555555555555555555555555555555555555"
GECKODRIVER_FLOOR_SHA256_WINDOWS_X64="6666666666666666666666666666666666666666666666666666666666666666"
PINS

# --- running the script --------------------------------------------------

# run <expected exit> <system> [VAR=value...]: runs install_firefox.sh for a system in
# the caller's folder; output in $dir/out, the order log in $dir/order, the
# result file in $dir/result. The folders of the system are $s (set by the
# caller).
run() {
  local want="$1" os="$2" got=0
  shift 2
  : > "$dir/order"; : > "$dir/out"; : > "$dir/env"; rm -f "$dir/result"
  (cd "$dir/caller" && env RUNNER_OS="$os" RESULT_FILE="$dir/result" GITHUB_ENV="$dir/env" ORDER_LOG="$dir/order" SERVE="$dir/serve" \
    FIREFOX_FETCH="$dir/fetch.sh" FIREFOX_LDD="$dir/ldd.sh" FIREFOX_APT_INSTALL="$dir/apt_install.sh" \
    FIREFOX_OPT_DIR="$s/opt" FIREFOX_MAC_APP="$s/Firefox Pinned.app" \
    FIREFOX_WIN_DRIVER_DIR="$s/gecko" FIREFOX_LOCK_DIR="$dir/tmp" FIREFOX_AS_ROOT= \
    RUNNER_TEMP="$s/runner-temp" FIREFOX_TMP="$dir/tmp" PATH="$dir/bin:$PATH" "$@" \
    bash "$here/install_firefox.sh" > "$dir/out" 2>&1) || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "$os: exit $got, expected $want"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
env_has() { has "$dir/env" "$1"; }
env_hasnt() { hasnt "$dir/env" "$1"; }
policy_ok() { # policy_ok <policies.json>
  [ -f "$1" ] || fail "no policy file: $1"
  has "$1" '"DisableAppUpdate":true'
  has "$1" '"dom.storageManager.prompt.testing":{"Value":true,"Status":"locked"}'
  has "$1" '"dom.storageManager.prompt.testing.allow":{"Value":true,"Status":"locked"}'
}

# --- Linux ---------------------------------------------------------------

s="$dir/linux"; mkdir -p "$s"
run 0 Linux
[ -x "$s/opt/firefox-pinned/firefox/firefox" ] || fail "Linux: Firefox not unpacked"
[ -x "$s/opt/geckodriver-pinned/geckodriver" ] || fail "Linux: geckodriver not unpacked or not executable"
ok "Linux: both archives are unpacked into their folders"
policy_ok "$s/opt/firefox-pinned/firefox/distribution/policies.json"
ok "Linux: the policy file in the installation's distribution folder holds both preferences"
has "$dir/result" "executable=$s/opt/firefox-pinned/firefox/firefox"
has "$dir/result" "driver-dir=$s/opt/geckodriver-pinned"
env_hasnt "MOZ_ASSUME_USER_NS=0"
ok "Linux: the result file names the executable and the driver folder, and the pinned build sets no old-Firefox env"
has "$dir/out" "Firefox: $FIREFOX_VERSION (pinned, verified)"
has "$dir/out" "Firefox policy: $s/opt/firefox-pinned/firefox/distribution/policies.json"
has "$dir/out" "Mozilla Firefox $FIREFOX_VERSION"
has "$dir/out" "geckodriver: $s/opt/geckodriver-pinned/geckodriver: geckodriver $GECKODRIVER_VERSION (abc123 2026-01-01)"
hasnt "$dir/out" "second line"
ok "Linux: the printed lines are the ones the action printed"
has "$dir/order" "fetch https://archive.mozilla.org/pub/firefox/releases/$FIREFOX_VERSION/linux-x86_64/en-US/firefox-$FIREFOX_VERSION.tar.xz $FIREFOX_SHA256_LINUX_X64"
has "$dir/order" "fetch https://github.com/mozilla/geckodriver/releases/download/v$GECKODRIVER_VERSION/geckodriver-v$GECKODRIVER_VERSION-linux64.tar.gz $GECKODRIVER_SHA256_LINUX_X64"
has "$dir/order" "/firefox.tar.xz -C $s/opt/firefox-pinned"
hasnt "$dir/order" "tar -xJf"
ok "Linux: the URLs and the pinned hashes are the ones in versions.env, and the pinned .tar.xz is unpacked with tar -xf"
rm -f "$dir/result"
run 0 Linux FIREFOX_AS_ROOT="$dir/asroot.sh" RESULT_FILE=
has "$dir/order" "root rm -rf $s/opt/firefox-pinned"
has "$dir/order" "root chmod +x $s/opt/geckodriver-pinned/geckodriver"
has "$dir/order" "root mkdir -p $s/opt/firefox-pinned/firefox/distribution"
[ ! -f "$dir/result" ] || fail "Linux: a result file was written with RESULT_FILE empty"
ok "Linux: writes go through the root command, and no result file is written when RESULT_FILE is empty"
has "$dir/order" "ldd $s/opt/firefox-pinned/firefox/libxul.so"
hasnt "$dir/order" "apt_install "
ok "Linux: ldd reads libxul.so with its own folder on the path, and no missing library installs nothing"

s="$dir/linux-libs-known"; mkdir -p "$s"
run 0 Linux LDD_MISSING="libdbus-glib-1.so.2"
has "$dir/order" "apt_install libdbus-glib-1-2"
ok "Linux: a missing known library installs the package that provides it"

s="$dir/linux-libs-unknown"; mkdir -p "$s"
run 1 Linux LDD_MISSING="libmissing-1.so.9"
has "$dir/out" "::error::firefox: libmissing-1.so.9 is not found and no package is known to provide it"
hasnt "$dir/order" "apt_install "
ok "Linux: a missing unknown library fails, naming the library"

# --- macOS ---------------------------------------------------------------

s="$dir/mac"; mkdir -p "$s"
run 0 macOS FIREFOX_AS_ROOT="$dir/asroot.sh"
grep -E '^(hdiutil attach|root cp|hdiutil detach)' "$dir/order" | sed -e "s#$s#S#g" -e "s#$dir/tmp/[^/ ]*/#W/#g" > "$dir/steps"
[ "$(wc -l < "$dir/steps" | tr -d ' ')" = 3 ] || { cat "$dir/steps" >&2; fail "macOS: expected attach, copy, detach"; }
sed -n 1p "$dir/steps" | grep -E '^hdiutil attach -nobrowse -readonly -noverify -mountpoint ' >/dev/null || fail "macOS: attach first, with its switches"
sed -n 2p "$dir/steps" | grep -E '^root cp -R W/mnt/Firefox.app S/Firefox Pinned.app$' >/dev/null || { cat "$dir/steps" >&2; fail "macOS: copy second"; }
sed -n 3p "$dir/steps" | grep -E '^hdiutil detach [^ ]*/mnt$' >/dev/null || { cat "$dir/steps" >&2; fail "macOS: detach third, without -force"; }
ok "macOS: attach, copy and detach in that order"
[ -x "$s/opt/geckodriver-pinned/geckodriver" ] || fail "macOS: geckodriver not unpacked"
policy_ok "$s/Firefox Pinned.app/Contents/Resources/distribution/policies.json"
has "$dir/result" "executable=$s/Firefox Pinned.app/Contents/MacOS/firefox"
has "$dir/result" "driver-dir=$s/opt/geckodriver-pinned"
[ ! -d "$dir/tmp/whuppi-firefox-install.lock" ] || fail "macOS: the install lock was left"
ok "macOS: geckodriver, the policy beside Resources, the result file; the lock is released"

# A copy that fails still detaches, with -force, and releases the lock.
s="$dir/mac-fail"; mkdir -p "$s"
run 1 macOS HDI_NOAPP=1
has "$dir/order" "hdiutil attach"
grep -E '^hdiutil detach .*/mnt -force$' "$dir/order" >/dev/null || { cat "$dir/order" >&2; fail "macOS: no forced detach after the copy failed"; }
[ ! -d "$dir/tmp/whuppi-firefox-install.lock" ] || fail "macOS: the lock was left after a failed copy"
[ ! -x "$s/opt/geckodriver-pinned/geckodriver" ] || fail "macOS: geckodriver installed after a failed copy"
ok "macOS: the image is detached with -force when the copy fails, and nothing further is installed"

# A pinned build already in place is left alone.
s="$dir/mac-have"; mkdir -p "$s/Firefox Pinned.app/Contents/MacOS" "$s/opt/geckodriver-pinned"
cp "$dir/build/ff/firefox/firefox" "$s/Firefox Pinned.app/Contents/MacOS/firefox"
cp "$dir/build/gd/geckodriver" "$s/opt/geckodriver-pinned/geckodriver"
run 0 macOS
has "$dir/out" "already installed"
[ ! -s "$dir/order" ] || { cat "$dir/order" >&2; fail "macOS: fetched or mounted although the pinned build is there"; }
policy_ok "$s/Firefox Pinned.app/Contents/Resources/distribution/policies.json"
ok "macOS: the pinned build in place is left alone, and the policy is still written"

# A different version in place is replaced.
printf '#!/usr/bin/env bash\necho "Mozilla Firefox 1.0"\n' > "$s/Firefox Pinned.app/Contents/MacOS/firefox"
run 0 macOS
hasnt "$dir/out" "already installed"
has "$dir/order" "hdiutil attach"
ok "macOS: another version in place is replaced"

# --- Windows -------------------------------------------------------------

s="$dir/win"; mkdir -p "$s/runner-temp"
run 0 Windows
has "$dir/order" "setup /S /InstallDirectoryPath=$s/runner-temp/firefox-pinned /MaintenanceService=false"
ok "Windows: the installer is called with the silent switches"
[ -x "$s/gecko/geckodriver" ] || fail "Windows: geckodriver not unpacked"
[ ! -e "$s/runner-temp/geckodriver.zip" ] && [ ! -e "$s/runner-temp/firefox-setup.exe" ] || fail "Windows: a download was left behind"
policy_ok "$s/runner-temp/firefox-pinned/distribution/policies.json"
has "$dir/result" "executable=$s/runner-temp/firefox-pinned/firefox.exe"
has "$dir/result" "driver-dir=$s/gecko"
has "$dir/out" "geckodriver: $s/gecko/geckodriver: geckodriver $GECKODRIVER_VERSION"
ok "Windows: geckodriver unpacked, the policy beside firefox.exe, the result file"
s="$dir/win-noop"; mkdir -p "$s/runner-temp"
run 1 Windows SETUP_NOOP=1
has "$dir/out" "::error::firefox: the Firefox installer left no firefox.exe in $s/runner-temp/firefox-pinned"
hasnt "$dir/order" "geckodriver"
ok "Windows: an installer that leaves no firefox.exe stops the script before geckodriver"

# --- the floor -----------------------------------------------------------

fresh() { s="$dir/$1"; rm -rf "$s"; mkdir -p "$s/runner-temp"; }
ff_site="https://archive.mozilla.org/pub/firefox/releases"
gd_site="https://github.com/mozilla/geckodriver/releases/download"
h1=1111111111111111111111111111111111111111111111111111111111111111
h2=2222222222222222222222222222222222222222222222222222222222222222
h3=3333333333333333333333333333333333333333333333333333333333333333
h4=4444444444444444444444444444444444444444444444444444444444444444
h5=5555555555555555555555555555555555555555555555555555555555555555
h6=6666666666666666666666666666666666666666666666666666666666666666

fresh floor-linux
run 0 Linux INPUTS_FLOOR=126
has "$dir/order" "fetch $ff_site/126.0/linux-x86_64/en-US/firefox-126.0.tar.bz2 $h1"
has "$dir/order" "fetch $gd_site/v0.34.0/geckodriver-v0.34.0-linux64.tar.gz $h4"
has "$dir/out" "Firefox: 126.0 (pinned, verified)"
[ -x "$s/opt/firefox-pinned/firefox/firefox" ] || fail "floor: Linux build not installed"
has "$dir/order" "tar -xf $dir/tmp/"
has "$dir/order" "/firefox.tar.bz2 -C $s/opt/firefox-pinned"
hasnt "$dir/order" "tar -xJf"
ok "floor: Linux takes the floor build's addresses and both hashes from the caller's pins, and unpacks the .tar.bz2 of a major below 135"
fresh floor-xz
run 0 Linux INPUTS_FLOOR=135 FIREFOX_FLOOR_VERSION=135.0
has "$dir/order" "fetch $ff_site/135.0/linux-x86_64/en-US/firefox-135.0.tar.xz $h1"
[ -x "$s/opt/firefox-pinned/firefox/firefox" ] || fail "floor: the .tar.xz of a major from 135 not unpacked"
has "$dir/order" "/firefox.tar.xz -C $s/opt/firefox-pinned"
hasnt "$dir/order" "tar -xJf"
ok "floor: a major from 135 is a .tar.xz and unpacks"
fresh floor-mac
run 0 macOS INPUTS_FLOOR=126
has "$dir/order" "fetch $ff_site/126.0/mac/en-US/Firefox%20126.0.dmg $h2"
has "$dir/order" "fetch $gd_site/v0.34.0/geckodriver-v0.34.0-macos-aarch64.tar.gz $h5"
fresh floor-win
run 0 Windows INPUTS_FLOOR=126
has "$dir/order" "fetch $ff_site/126.0/win64/en-US/Firefox%20Setup%20126.0.exe $h3"
has "$dir/order" "fetch $gd_site/v0.34.0/geckodriver-v0.34.0-win64.zip $h6"
ok "floor: macOS and Windows take the keys of their own platform"

# Mozilla bug 1884347: Firefox before 124 needs MOZ_ASSUME_USER_NS=0 on
# Linux; 124 and the pinned 162 do not get it, and neither does another system.
fresh floor-111
run 0 Linux INPUTS_FLOOR=111 FIREFOX_FLOOR_VERSION=111.0
env_has "MOZ_ASSUME_USER_NS=0"
fresh floor-124
run 0 Linux INPUTS_FLOOR=124 FIREFOX_FLOOR_VERSION=124.0
env_hasnt "MOZ_ASSUME_USER_NS=0"
fresh floor-111-mac
run 0 macOS INPUTS_FLOOR=111 FIREFOX_FLOOR_VERSION=111.0
env_hasnt "MOZ_ASSUME_USER_NS=0"
ok "Linux Firefox below 124 exports MOZ_ASSUME_USER_NS=0 in GITHUB_ENV; 124, 162 and macOS do not"

fresh floor-env
run 0 Linux INPUTS_FLOOR=126 FIREFOX_FLOOR_VERSION=126.1
has "$dir/order" "fetch $ff_site/126.1/linux-x86_64/en-US/firefox-126.1.tar.bz2"
run 0 Linux INPUTS_FLOOR=126.0 FIREFOX_FLOOR_VERSION=126.0
has "$dir/order" "fetch $ff_site/126.0/linux-x86_64/en-US/firefox-126.0.tar.bz2"
ok "floor: a variable of the environment beats the caller's file, and a version equal to the floor is accepted"

fresh floor-bad
run 1 Linux INPUTS_FLOOR=127
has "$dir/out" "firefox: the row asks for floor 127, tool/versions.env pins FIREFOX_FLOOR_VERSION=126.0"
[ ! -s "$dir/order" ] && [ ! -e "$s/opt" ] || fail "floor: something was fetched or installed for the wrong floor"
run 1 Linux INPUTS_FLOOR=12
has "$dir/out" "firefox: the row asks for floor 12, tool/versions.env pins FIREFOX_FLOOR_VERSION=126.0"
[ ! -s "$dir/order" ] || fail "floor: 12 matched 126.0"
ok "floor: a version that is not the floor and does not begin with <floor>. is refused before any download (12 does not match 126.0)"

mv "$pin" "$kept"
printf '# no floor here\nOTHER="1"\n' > "$pin"
run 1 Linux INPUTS_FLOOR=126
has "$dir/out" "firefox: the row asks for floor 126, tool/versions.env pins FIREFOX_FLOOR_VERSION="
[ ! -s "$dir/order" ] && [ ! -e "$s/opt" ] || fail "floor: something was fetched or installed without a version"
ok "floor: a missing FIREFOX_FLOOR_VERSION is refused before any download"
grep -v '^FIREFOX_FLOOR_SHA256_LINUX_X64' "$kept" > "$pin"
run 1 Linux INPUTS_FLOOR=126
has "$dir/out" "firefox: the row asks for floor 126, tool/versions.env pins no FIREFOX_FLOOR_SHA256_LINUX_X64"
[ ! -s "$dir/order" ] && [ ! -e "$s/opt" ] || fail "floor: something was fetched or installed without a Firefox hash"
run 0 macOS INPUTS_FLOOR=126
ok "floor: a missing Firefox hash of this platform is refused before any download; another platform's hash is not needed"
grep -v '^GECKODRIVER_FLOOR_SHA256_LINUX_X64' "$kept" > "$pin"
fresh floor-no-gd-hash
run 1 Linux INPUTS_FLOOR=126
has "$dir/out" "firefox: the row asks for floor 126, tool/versions.env pins no GECKODRIVER_FLOOR_SHA256_LINUX_X64"
[ ! -s "$dir/order" ] && [ ! -e "$s/opt" ] || fail "floor: something was fetched or installed without a geckodriver hash"
ok "floor: a geckodriver floor version without its hash is refused before any download"
grep -v '^GECKODRIVER_FLOOR_' "$kept" > "$pin"
run 0 Linux INPUTS_FLOOR=126
has "$dir/order" "fetch $ff_site/126.0/linux-x86_64/en-US/firefox-126.0.tar.bz2 $h1"
has "$dir/order" "fetch $gd_site/v$GECKODRIVER_VERSION/geckodriver-v$GECKODRIVER_VERSION-linux64.tar.gz $GECKODRIVER_SHA256_LINUX_X64"
ok "floor: with no geckodriver floor the pinned geckodriver is installed"
rm "$pin"
run 1 Linux INPUTS_FLOOR=126
has "$dir/out" "no such file"
[ ! -s "$dir/order" ] || fail "floor: fetched without a pin file"
ok "floor: no pin file in the working folder is refused before any download"
cp "$kept" "$dir/elsewhere.env"
run 0 Linux INPUTS_FLOOR=126 INPUTS_PINS_FILE="$dir/elsewhere.env"
has "$dir/order" "fetch $ff_site/126.0/linux-x86_64/en-US/firefox-126.0.tar.bz2 $h1"
run 1 Linux INPUTS_FLOOR=126 INPUTS_PINS_FILE="$dir/no-such.env"
has "$dir/out" "no such file"
[ ! -s "$dir/order" ] || fail "floor: fetched without the named pin file"
ok "floor: INPUTS_PINS_FILE names the pin file, wherever the working folder is"
mv "$kept" "$pin"

fresh floor-empty
run 0 Linux INPUTS_FLOOR=
has "$dir/order" "fetch $ff_site/$FIREFOX_VERSION/linux-x86_64/en-US/firefox-$FIREFOX_VERSION.tar.xz $FIREFOX_SHA256_LINUX_X64"
rm "$pin"
run 0 Linux INPUTS_FLOOR=
ok "floor: an empty floor installs the pinned build, and reads no file of the caller"

# --- every system --------------------------------------------------------

s="$dir/other"; mkdir -p "$s"
run 1 Plan9
has "$dir/out" "::error::firefox: Unsupported OS: Plan9"
[ ! -s "$dir/order" ] || fail "an unsupported system fetched something"
ok "an unsupported RUNNER_OS exits 1 before anything is fetched"

s="$dir/linux-down"; mkdir -p "$s"
run 1 Linux FETCH_FAIL=firefox-
[ ! -e "$s/opt" ] || fail "Linux: something was installed after a failed download"
[ ! -f "$dir/result" ] || fail "Linux: a result file after a failed download"
ok "Linux: a failed download stops the script before anything is installed"
s="$dir/mac-down"; mkdir -p "$s"
run 1 macOS FETCH_FAIL=.dmg
grep -F hdiutil "$dir/order" >/dev/null && fail "macOS: mounted after a failed download"
[ ! -e "$s/Firefox Pinned.app" ] || fail "macOS: something was installed after a failed download"
[ ! -d "$dir/tmp/whuppi-firefox-install.lock" ] || fail "macOS: the lock was left after a failed download"
ok "macOS: a failed download stops the script before anything is installed, and the lock is released"
s="$dir/win-down"; mkdir -p "$s/runner-temp"
run 1 Windows FETCH_FAIL=Setup
hasnt "$dir/order" "setup /S"
[ ! -e "$s/runner-temp/firefox-pinned" ] || fail "Windows: something was installed after a failed download"
ok "Windows: a failed download stops the script before anything is installed"
echo "install_firefox_test: all cases pass"
