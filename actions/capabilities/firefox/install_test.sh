#!/usr/bin/env bash
# Proves install.sh offline, for each system. Nothing is downloaded and nothing
# is installed outside a temporary folder: a stub stands in for the download
# script (it serves archives the test builds), for the command that runs as
# root, for hdiutil, for cygpath and for the Windows installer, and install.sh's
# folders point inside the temporary folder through its own seams. Covers:
#   Linux    both archives unpacked, the policy in the installation's
#            distribution folder, the result file
#   macOS    attach, copy and detach in that order; detach also when the copy
#            fails; an install that is already there is left alone
#   Windows  the installer called with its silent switches, geckodriver
#            unpacked, the policy beside firefox.exe, the missing-exe error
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
mkdir -p "$dir/bin" "$dir/serve" "$dir/tmp"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs and the files they serve ---------------------------------

mkdir -p "$dir/build/ff/firefox" "$dir/build/gd"
cat > "$dir/build/ff/firefox/firefox" <<STUB
#!/usr/bin/env bash
echo "Mozilla Firefox $FIREFOX_VERSION"
STUB
cat > "$dir/build/gd/geckodriver" <<STUB
#!/usr/bin/env bash
echo "geckodriver $GECKODRIVER_VERSION (abc123 2026-01-01)"
echo "second line, never printed"
STUB
chmod +x "$dir/build/ff/firefox/firefox" "$dir/build/gd/geckodriver"
tar -cJf "$dir/serve/firefox.tar.xz" -C "$dir/build/ff" firefox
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
echo "fetch $1 $2" >> "$ORDER_LOG"
if [ -n "${FETCH_FAIL:-}" ] && [[ "$1" == *"$FETCH_FAIL"* ]]; then echo "download failed: $1" >&2; exit 1; fi
case "$1" in
  *.tar.xz) src=firefox.tar.xz ;;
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
printf '#!/usr/bin/env bash\n[ "$1" = -w ] && shift\nprintf "%%s\\n" "$1"\n' > "$dir/bin/cygpath"
chmod +x "$dir/fetch.sh" "$dir/asroot.sh" "$dir/bin/hdiutil" "$dir/bin/cygpath"

# --- running the script --------------------------------------------------

# run <expected exit> <system> [VAR=value...]: runs install.sh for a system in a
# folder of its own; output in $dir/out, the order log in $dir/order, the result
# file in $dir/result. The folders of the system are $s (set by the caller).
run() {
  local want="$1" os="$2" got=0
  shift 2
  : > "$dir/order"; : > "$dir/out"; rm -f "$dir/result"
  env RUNNER_OS="$os" INSTALL_RESULT="$dir/result" ORDER_LOG="$dir/order" SERVE="$dir/serve" \
    FIREFOX_FETCH="$dir/fetch.sh" FIREFOX_OPT_DIR="$s/opt" FIREFOX_MAC_APP="$s/Firefox Pinned.app" \
    FIREFOX_WIN_DRIVER_DIR="$s/gecko" FIREFOX_LOCK_DIR="$dir/tmp" FIREFOX_AS_ROOT= \
    RUNNER_TEMP="$s/runner-temp" FIREFOX_TMP="$dir/tmp" PATH="$dir/bin:$PATH" "$@" \
    bash "$here/install.sh" > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "$os: exit $got, expected $want"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
policy_ok() { # policy_ok <policies.json>
  [ -f "$1" ] || fail "no policy file: $1"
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
ok "Linux: the result file names the executable and the driver folder"
has "$dir/out" "Firefox: $FIREFOX_VERSION (pinned, verified)"
has "$dir/out" "Firefox policy: $s/opt/firefox-pinned/firefox/distribution/policies.json"
has "$dir/out" "Mozilla Firefox $FIREFOX_VERSION"
has "$dir/out" "geckodriver: $s/opt/geckodriver-pinned/geckodriver: geckodriver $GECKODRIVER_VERSION (abc123 2026-01-01)"
hasnt "$dir/out" "second line"
ok "Linux: the printed lines are the ones the action printed"
has "$dir/order" "fetch https://archive.mozilla.org/pub/firefox/releases/$FIREFOX_VERSION/linux-x86_64/en-US/firefox-$FIREFOX_VERSION.tar.xz $FIREFOX_SHA256_LINUX_X64"
has "$dir/order" "fetch https://github.com/mozilla/geckodriver/releases/download/v$GECKODRIVER_VERSION/geckodriver-v$GECKODRIVER_VERSION-linux64.tar.gz $GECKODRIVER_SHA256_LINUX_X64"
ok "Linux: the URLs and the pinned hashes are the ones in versions.env"
rm -f "$dir/result"
run 0 Linux FIREFOX_AS_ROOT="$dir/asroot.sh" INSTALL_RESULT=
has "$dir/order" "root rm -rf $s/opt/firefox-pinned"
has "$dir/order" "root chmod +x $s/opt/geckodriver-pinned/geckodriver"
has "$dir/order" "root mkdir -p $s/opt/firefox-pinned/firefox/distribution"
[ ! -f "$dir/result" ] || fail "Linux: a result file was written with INSTALL_RESULT empty"
ok "Linux: writes go through the root command, and no result file is written when INSTALL_RESULT is empty"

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
has "$dir/out" "::error::the Firefox installer left no firefox.exe in $s/runner-temp/firefox-pinned"
hasnt "$dir/order" "geckodriver"
ok "Windows: an installer that leaves no firefox.exe stops the script before geckodriver"

# --- every system --------------------------------------------------------

s="$dir/other"; mkdir -p "$s"
run 1 Plan9
has "$dir/out" "::error::Unsupported OS: Plan9"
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
